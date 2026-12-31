# SPDX-License-Identifier: GPL-3.0-or-later

## TLS for the online relay without touching the Lua side. mGBA's Lua only has a plain TCP socket, so the portal listens on
## 127.0.0.1 and carries each local connection to the real server over its own TLS connection; the game is pointed at the
## loopback address. The bytes are not read or changed, so the protocol is the relay's (docs/protocol.md).
## Run like relay.gd: call start once, then poll often (every frame); nothing here blocks.
## The server's certificate is always checked, against its host name, with the system's (or the engine's bundled) roots. Nothing
## turns that off; `trusted_roots` of start() replaces the roots and exists for checks, which pass their own test authority.
## Both directions are bounded: a side that does not take what is for it stops the other from being read.
## A half-close by either end ends the whole connection, after what was already received has been passed on.
extends RefCounted

const Lang := preload("res://lang.gd")

const TLS_PREFIX := "tls://"
const DEFAULT_TLS_PORT := 443
const DEFAULT_PORT := 7777 # a plain "host" address, as before
const LOOPBACK := "127.0.0.1"
const BUFFER_CAP := 256 * 1024 # bytes waiting in one direction of one connection
const CHUNK := 16384 # one TLS record
const MAX_PASSES := 32 # chunks moved per direction in one poll
const MAX_LINKS := 8 # the game's link and the viewer channel are two; the rest is room for reconnects

## Why a connection ended (the `reason` of link_closed and of last_failure), for the screens to put into words.
const DNS_FAILED := "dns_failed" # the server's name did not resolve
const CONNECT_FAILED := "connect_failed" # nobody answers at that address and port
const CONNECT_TIMEOUT := "connect_timeout"
# One reason for every refused handshake: Godot does not tell a wrong name from an untrusted or expired certificate (its
# "hostname mismatch" status shows up for a server that does not speak TLS at all, so it is not read).
const TLS_FAILED := "tls_failed" # certificate for another name, not trusted or expired, or no TLS at that port
const TLS_TIMEOUT := "tls_timeout" # the server took the connection and never finished the handshake
const SERVER_CLOSED := "server_closed" # the server closed it, or went away
const LOCAL_CLOSED := "local_closed" # the game closed it (normal)
const TOO_MANY := "too_many" # more local connections than MAX_LINKS

signal link_closed(reason: String)

var resolve_ms := 10000
var connect_ms := 10000
var handshake_ms := 10000
var drain_ms := 3000 # after one side ended, how long the other has to take what is left

## The last reason a connection ended that was not the game's own doing ("" since the last handshake that worked).
var last_failure := ""
var peak_buffered := 0 # the most bytes ever waiting in one direction (checks)

var _server := TCPServer.new()
var _links: Array[Link] = []
var _host := ""
var _port := 0
var _roots: X509Certificate = null


class Link: # compared by reference
	var local: StreamPeerTCP
	var tcp: StreamPeerTCP
	var tls: StreamPeerTLS
	var stage := "resolve" # resolve, connect, handshake, open, closing
	var since := 0
	var query := IP.RESOLVER_INVALID_ID
	var addresses: Array = [] # still to try
	var up := PackedByteArray() # game -> server
	var down := PackedByteArray() # server -> game
	var chunk := PackedByteArray() # the TLS write in progress
	var why := "" # set in "closing"


## An IPv6 address written out: hex groups, at most one "::", no zone. String.is_valid_ip_address takes "1:2:3" too.
static func is_ipv6(text: String) -> bool:
	var halves := text.split("::")
	if halves.size() > 2:
		return false
	var groups := 0
	var group := RegEx.create_from_string("^[0-9A-Fa-f]{1,4}$")
	for half in halves:
		if half == "":
			continue
		for g in half.split(":"):
			if group.search(g) == null:
				return false
			groups += 1
	return groups == 8 if halves.size() == 1 else groups <= 7


## "tls://host[:port]" (port 443) says the server is reached over TLS; "host[:port]" (port 7777) is plain TCP, as before.
## -> {host, port, tls}, or {error}. The same characters and messages as Portal.parse_server.
static func parse_address(text: String) -> Dictionary:
	var rest := text.strip_edges()
	var secure := rest.to_lower().begins_with(TLS_PREFIX)
	if secure:
		rest = rest.substr(TLS_PREFIX.length())
	var parts := rest.split(":")
	var v6 := false
	# IPv6: "[address]" or "[address]:port" (the port's colon must not be one of the address's), or the address alone
	if rest.begins_with("["):
		var end := rest.find("]")
		var tail := rest.substr(end + 1)
		v6 = end > 0 and is_ipv6(rest.substr(1, end - 1)) and (tail == "" or tail.begins_with(":"))
		parts = PackedStringArray([rest.substr(1, end - 1)])
		if tail != "":
			parts.append(tail.substr(1))
	elif is_ipv6(rest):
		v6 = true
		parts = PackedStringArray([rest])
	var host := parts[0]
	var port := DEFAULT_TLS_PORT if secure else DEFAULT_PORT
	if parts.size() > 2 or not (v6 or (not rest.begins_with("[") and RegEx.create_from_string("^[A-Za-z0-9.-]+$").search(host))):
		return {"error": Lang.t("That is not an address. It looks like 192.168.1.20:7777.")}
	if parts.size() == 2:
		if not parts[1].is_valid_int() or int(parts[1]) < 1 or int(parts[1]) > 65535:
			return {"error": Lang.t("The port must be a number from 1 to 65535.")}
		port = int(parts[1])
	return {"host": host, "port": port, "tls": secure}


## Opens the loopback side of a bridge to `host`:`port`; local_port() is where the game connects.
func start(host: String, port: int, trusted_roots: X509Certificate = null) -> Error:
	stop()
	_host = host
	_port = port
	_roots = trusted_roots
	last_failure = ""
	return _server.listen(0, LOOPBACK)


func local_port() -> int:
	return _server.get_local_port() if _server.is_listening() else 0


## True when this bridge is open towards that server: the launch path reuses it.
func serves(host: String, port: int) -> bool:
	return _server.is_listening() and host == _host and port == _port


func links() -> int:
	return _links.size()


func stop() -> void:
	for link: Link in _links.duplicate():
		_end(link, LOCAL_CLOSED)
	_server.stop()


func poll() -> void:
	while _server.is_connection_available():
		var peer := _server.take_connection()
		if _links.size() >= MAX_LINKS:
			peer.disconnect_from_host()
			_report(TOO_MANY)
			continue
		peer.set_no_delay(true)
		var link := Link.new()
		link.local = peer
		_links.append(link)
		_resolve(link)
	for link: Link in _links.duplicate():
		_step(link)


func _step(link: Link) -> void:
	link.local.poll()
	var local_up := link.local.get_status() == StreamPeerTCP.STATUS_CONNECTED
	if local_up and link.stage != "closing":
		_read_local(link)
	if link.stage == "open":
		_pump(link, local_up)
		return
	if link.stage == "closing":
		_drain(link, local_up)
		return
	if not local_up:
		_end(link, LOCAL_CLOSED)
		return
	var waited := Time.get_ticks_msec() - link.since
	match link.stage:
		"resolve":
			var status := IP.get_resolve_item_status(link.query)
			if status == IP.RESOLVER_STATUS_DONE:
				var found := IP.get_resolve_item_addresses(link.query)
				_forget_query(link)
				# IPv4 first: a network without IPv6 still resolves AAAA records
				link.addresses = found.filter(func(a) -> bool: return not str(a).contains(":")) \
						+ found.filter(func(a) -> bool: return str(a).contains(":"))
				_dial(link, DNS_FAILED)
			elif status != IP.RESOLVER_STATUS_WAITING or waited > resolve_ms:
				IP.clear_cache(_host)
				_end(link, DNS_FAILED)
		"connect":
			link.tcp.poll()
			match link.tcp.get_status():
				StreamPeerTCP.STATUS_CONNECTED:
					_handshake(link)
				StreamPeerTCP.STATUS_CONNECTING:
					if waited > connect_ms:
						_end(link, CONNECT_TIMEOUT)
				_:
					_dial(link, CONNECT_FAILED)
		"handshake":
			link.tls.poll()
			match link.tls.get_status():
				StreamPeerTLS.STATUS_CONNECTED:
					link.stage = "open"
					last_failure = ""
					_pump(link, true)
				StreamPeerTLS.STATUS_HANDSHAKING:
					if waited > handshake_ms:
						_end(link, TLS_TIMEOUT)
				_:
					_end(link, TLS_FAILED)


func _resolve(link: Link) -> void:
	link.since = Time.get_ticks_msec()
	if _host.is_valid_ip_address():
		link.addresses = [_host]
		_dial(link, CONNECT_FAILED)
		return
	link.query = IP.resolve_hostname_queue_item(_host)
	if link.query == IP.RESOLVER_INVALID_ID:
		_end(link, DNS_FAILED)


func _forget_query(link: Link) -> void:
	if link.query != IP.RESOLVER_INVALID_ID:
		IP.erase_resolve_item(link.query)
		link.query = IP.RESOLVER_INVALID_ID


## Connects to the next address; with none left the link ends with `none_left`.
func _dial(link: Link, none_left: String) -> void:
	while not link.addresses.is_empty():
		var ip := str(link.addresses.pop_front())
		link.tcp = StreamPeerTCP.new()
		if link.tcp.connect_to_host(ip, _port) == OK:
			link.stage = "connect"
			link.since = Time.get_ticks_msec()
			return
	_end(link, none_left)


func _handshake(link: Link) -> void:
	link.tcp.set_no_delay(true)
	link.tls = StreamPeerTLS.new()
	# the server's NAME (not the address it resolved to) is what the certificate has to be for
	if link.tls.connect_to_stream(link.tcp, _host, TLSOptions.client(_roots)) != OK:
		_end(link, TLS_FAILED) # the handshake can already fail in there
		return
	link.stage = "handshake"
	link.since = Time.get_ticks_msec()


func _read_local(link: Link) -> void:
	var n := mini(link.local.get_available_bytes(), BUFFER_CAP - link.up.size())
	if n <= 0:
		return
	var got := link.local.get_partial_data(n)
	if got[0] == OK:
		link.up.append_array(got[1])
		peak_buffered = maxi(peak_buffered, link.up.size())


## Moves what can be moved now, both ways. TLS is read with get_partial_data alone, never tls.poll(): poll() notices the server's
## end of stream while the last record it decrypted is still waiting, and drops it.
func _pump(link: Link, local_up: bool) -> void:
	var server_up := true
	for pass_i in MAX_PASSES:
		var moved := false
		if server_up and link.down.size() + CHUNK <= BUFFER_CAP:
			var got := link.tls.get_partial_data(CHUNK)
			if got[0] != OK:
				server_up = false
			elif not got[1].is_empty():
				link.down.append_array(got[1])
				peak_buffered = maxi(peak_buffered, link.down.size())
				moved = true
		if local_up and _write_local(link):
			moved = true
		if server_up and link.tls.get_status() == StreamPeerTLS.STATUS_CONNECTED:
			var sent := _write_server(link)
			if sent < 0:
				server_up = false
			elif sent > 0:
				moved = true
				if local_up:
					_read_local(link) # room again
		else:
			server_up = false
		if not moved:
			break
	if not server_up:
		_close_after(link, SERVER_CLOSED)
	elif not local_up:
		_close_after(link, LOCAL_CLOSED)


func _write_local(link: Link) -> bool:
	if link.down.is_empty():
		return false
	var put := link.local.put_partial_data(link.down.slice(0, CHUNK * 4))
	if put[0] != OK or int(put[1]) == 0:
		return false # a dead socket shows in the next poll
	link.down = link.down.slice(int(put[1]))
	return true


## -> bytes the TLS layer took, 0 when it cannot yet, -1 when the connection is gone. A write it could not finish has to be asked
## again with the same bytes (mbedTLS), so the chunk is kept apart from the queue until it has been taken.
func _write_server(link: Link) -> int:
	if link.chunk.is_empty():
		if link.up.is_empty():
			return 0
		link.chunk = link.up.slice(0, CHUNK)
		link.up = link.up.slice(link.chunk.size())
	var put := link.tls.put_partial_data(link.chunk)
	if put[0] != OK:
		return -1
	link.chunk = link.chunk.slice(int(put[1]))
	return int(put[1])


func _close_after(link: Link, why: String) -> void:
	link.stage = "closing"
	link.why = why
	link.since = Time.get_ticks_msec()
	if why == SERVER_CLOSED:
		link.tls.disconnect_from_stream()
		link.tcp.disconnect_from_host()
	link.local.poll()
	_drain(link, link.local.get_status() == StreamPeerTCP.STATUS_CONNECTED)


## One side has ended: what it sent goes to the other, then both are closed.
func _drain(link: Link, local_up: bool) -> void:
	var done := Time.get_ticks_msec() - link.since > drain_ms
	if link.why == SERVER_CLOSED:
		while local_up and _write_local(link):
			pass
		done = done or not local_up or link.down.is_empty()
	else:
		for pass_i in MAX_PASSES:
			if link.tls.get_status() != StreamPeerTLS.STATUS_CONNECTED or _write_server(link) <= 0:
				break
		done = done or link.tls.get_status() != StreamPeerTLS.STATUS_CONNECTED or (link.chunk.is_empty() and link.up.is_empty())
	if done:
		_end(link, link.why)


func _end(link: Link, reason: String) -> void:
	_forget_query(link)
	if link.tls != null:
		link.tls.disconnect_from_stream()
	if link.tcp != null:
		link.tcp.disconnect_from_host()
	link.local.disconnect_from_host()
	_links.erase(link)
	_report(reason)


func _report(reason: String) -> void:
	if reason != LOCAL_CLOSED:
		last_failure = reason
	link_closed.emit(reason)
