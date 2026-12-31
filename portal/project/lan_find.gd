# SPDX-License-Identifier: GPL-3.0-or-later

## LAN discovery for the Local game, the joining side.
## The host's relay is not always at the Wi-Fi's gateway: on the host phone's own hotspot it is, on a home router it is one more
## device and the gateway is the router. So the joiner asks the whole network once a second (a UDP datagram {"t":"find"} to
## Portal.FIND_PORT, broadcast) and the host's beacon (lan_beacon.gd) answers {"t":"here","port":<its relay's TCP port>}; the
## answer's source address is the host. Nothing here blocks: poll from a _process. The static helpers decide what the plugin's
## network info means (phone_gateway) and where an ask goes (targets).
## An address the player gave (`direct`) is asked over TCP too, on the relay's port, when UDP stays quiet: a firewall may drop one
## and let the other through. What that line did is `tcp_state`, which says why a join failed.
extends RefCounted

const LanBeacon := preload("res://lan_beacon.gd")
const Portal := preload("res://portal.gd")

const EVERY_MS := 1000 # between two asks
const TCP_AFTER_MS := 3000 # UDP alone for this long, then TCP too
const TCP_WAIT_MS := 3000 # each half of one TCP ask: opening the line, then the answer
const TCP_REFUSED_MS := 2800 # an error sooner than this is the device saying no; a later one is nobody there
const BACK_AFTER_MS := 3500 # a beacon quiet for longer than this was away (more than three asks unanswered)

# A wait that goes on after a code found nobody: asking for the code every second would count as guessing on an awake host (lan_beacon.gd
# stops answering that address, for minutes). So only the bare ask goes out, which never counts, and the code is asked of a host that
# appears or comes back.
var gentle := false
var _heard := {} # beacon id -> {at: msec of its last answer, asks: code asks still to send it}

var _udp := PacketPeerUDP.new()
var _find_port := 0
var _to: PackedStringArray = []
var _next_ms := 0
var direct := "" # the address the player gave or the last host's; "" = no TCP ask
var direct_port := 0 # its relay port, 0 = `want`
var tcp_state := "" # "refused" = the device answers but no game is open; "denied" = a relay answers, not for this code or pair;
	# "old" = the relay of an app from before `find` (0.1.0-alpha.1), which takes the line for a player outside a room; "quiet" = the line
	# opened and nothing came back, not even its end (an app that is paused); "" = nothing heard
var _tcp: StreamPeerTCP = null
var _tcp_since := 0
var _tcp_next := 0
var _tcp_sent := false
var _tcp_buf := ""
var want := 0 # the relay port asked for: only a beacon of a relay on a port a host may use counts (_host_port)
var found_port := 0 # the TCP port of the relay at `found`: what the caller dials, which is not always `want`
var found := "" # the first host that answered for `want`, "" while none has
var room := "" # The room code typed (upper case): the ask names it and only the host that holds it counts; "" = any host
var pair := "" # The pair id asked for (Continue): only the host that holds the room of that pair counts; "" = not a pair ask
var find_word := "" # The host's find word, sent with a pair ask when the save file has one (docs/protocol.md "Removing a player")
var found_find := "" # the find word the host that answered said, "" when it has none
var found_room := "" # The room that host holds for the pair
var found_game := "" # What that host said of its game (the ROM's sha1 or the hack's id) and of itself, when it answered for a room
var found_name := ""
var found_key := "" # the join secret of the room it named (docs/protocol.md "Local game join secret"); "" when it sent none
var found_own := false # the host that answered has Each player in their own language on
var found_gname := "" # the host's name for the game (docs/protocol.md "The game's name")
var alone := false # a guest playing its game alone asks: the host that answers tells its player (docs/protocol.md "find")
var found_pair := "" # the host game pair id, when it said one (docs/protocol.md "The pair id")


# find_port: the beacons' UDP port; relay_port: the TCP port of the relay looked for; to: where the asks go (targets)
func _init(find_port: int, relay_port: int, to: PackedStringArray, p_room := "", p_pair := "") -> void:
	pair = p_pair.strip_edges()
	room = p_room.strip_edges().to_upper()
	_find_port = find_port
	want = relay_port
	_to = to
	_tcp_next = Time.get_ticks_msec() + TCP_AFTER_MS
	_udp.set_broadcast_enabled(true)
	_udp.bind(0, "0.0.0.0") # IPv4 only: an IPv6 socket neither sends nor hears an IPv4 broadcast everywhere


## Asks again when it is time and reads the answers. Returns `found`.
func poll(now := Time.get_ticks_msec()) -> String:
	if not _udp.is_bound():
		return found
	if now >= _next_ms:
		_next_ms = now + EVERY_MS
		var ask := ('{"t":"find"}' if gentle else _ask()).to_utf8_buffer()
		for a in _to:
			if ":" in a: # this socket is IPv4 (below): an IPv6 host is asked over TCP (`direct`)
				continue
			_udp.set_dest_address(a, _find_port)
			_udp.put_packet(ask) # a network that is not there (no default route) is an error here, and nothing to act on
	var n := 0
	while _udp.get_available_packet_count() > 0 and n < 64:
		n += 1
		var msg := LanBeacon.parse(_udp.get_packet())
		var ip := _udp.get_packet_ip()
		_take(msg, ip)
	if found == "" and direct != "" and (room != "" or pair != ""):
		_poll_tcp(now)
	return found


func _ask() -> String:
	var pair_ask := {"t": "find", "pair": pair}
	if alone:
		pair_ask["alone"] = 1
	if find_word != "":
		pair_ask["find"] = find_word
	return JSON.stringify(pair_ask if pair != "" else ({"t": "find", "room": room} if room != "" else {"t": "find"}))


# An answer to the bare ask: two code asks to a host that was not heard until now (two, in case one is lost)
func _hear(id: String, ip: String) -> void:
	var now := Time.get_ticks_msec()
	var h: Dictionary = _heard.get(id, {"at": -BACK_AFTER_MS - 1, "asks": 0})
	if now - int(h.at) > BACK_AFTER_MS:
		h.asks = 2
	h.at = now
	if int(h.asks) > 0:
		h.asks = int(h.asks) - 1
		_udp.set_dest_address(ip, _find_port)
		_udp.put_packet(_ask().to_utf8_buffer())
	_heard[id] = h


func _take(msg: Dictionary, ip: String) -> void:
	if gentle and str(msg.get("t")) == "here" and not msg.has("room") and ip != "" and _host_port(_int(msg.get("port"))) and not LanBeacon.ours(str(msg.get("id", ""))):
		_hear(str(msg.get("id", ip)), ip)
	if found == "" and str(msg.get("t")) == "here" and _host_port(_int(msg.get("port"))) and ip != "" and not LanBeacon.ours(str(msg.get("id", ""))) \
			and (pair == "" or str(msg.get("pair", "")) == pair) and (room == "" or str(msg.get("room", "")).to_upper() == room):
		found = ip
		found_port = _int(msg.get("port"))
		found_room = str(msg.get("room", "")).to_upper()
		found_game = str(msg.get("game", ""))
		found_name = str(msg.get("name", ""))
		found_key = str(msg.get("key", "")).to_upper()
		found_pair = str(msg.get("pair", ""))
		found_gname = str(msg.get("gname", ""))
		found_find = str(msg.get("find", ""))
		found_own = is_same(msg.get("own"), true)


# One TCP ask at a time. A denied one waits longer before the next: every wrong code counts towards the host's backoff.
func _poll_tcp(now: int) -> void:
	if _tcp == null:
		if now < _tcp_next:
			return
		_tcp = StreamPeerTCP.new()
		_tcp_since = now
		_tcp_sent = false
		_tcp_buf = ""
		if _tcp.connect_to_host(direct, direct_port if direct_port > 0 else want) != OK:
			_end_tcp(now, "")
		return
	_tcp.poll()
	var st := _tcp.get_status()
	if st == StreamPeerTCP.STATUS_CONNECTED:
		if not _tcp_sent:
			_tcp_sent = true
			_tcp_since = now # the answer has its own time: opening a long line can take most of the first
			_tcp.put_data((_ask() + "\n").to_utf8_buffer())
		var n := _tcp.get_available_bytes()
		if n > 0:
			_tcp_buf += _tcp.get_utf8_string(mini(n, LanBeacon.MAX_PACKET))
		if _tcp_buf.contains("\n") or _tcp_buf.length() > LanBeacon.MAX_PACKET:
			var msg := LanBeacon.parse(_tcp_buf.get_slice("\n", 0).to_utf8_buffer())
			_take(msg, direct)
			_end_tcp(now, "old" if msg.get("t") == "error" and msg.get("code") == "not_in_room" else "")
			return
	elif st != StreamPeerTCP.STATUS_CONNECTING:
		if _tcp_sent:
			_end_tcp(now, "denied")
		else:
			_end_tcp(now, "refused" if now - _tcp_since < TCP_REFUSED_MS else "")
		return
	if now - _tcp_since > TCP_WAIT_MS:
		_end_tcp(now, "quiet" if _tcp_sent and st == StreamPeerTCP.STATUS_CONNECTED else "")


func _end_tcp(now: int, state: String) -> void:
	_tcp.disconnect_from_host()
	_tcp = null
	_tcp_next = now + (5000 if state == "denied" else 2000)
	if state != "":
		tcp_state = state


## A direct ask whose question is out on an open line: its answer may still come (TCP_WAIT_MS from the question at most)
func answer_pending() -> bool:
	return _tcp != null and _tcp_sent


# The port asked for, or one a host's relay may have taken instead (portal.gd LOCAL_PORTS_MORE). Another app's or check's relay does not
# count; under COOP_LOCAL_PORT the list is empty and only `want` does.
func _host_port(p: int) -> bool:
	return p == want or (not Portal.LOCAL_PORTS_MORE.is_empty() and (p == Portal.LOCAL_PORT or p in Portal.LOCAL_PORTS_MORE))


func close() -> void:
	_udp.close()
	if _tcp != null:
		_tcp.disconnect_from_host()
		_tcp = null


## Where one ask goes: the limited broadcast (the link of the network the system routes it to) and, for every private IPv4 address
## of this device, the directed broadcast of its /24, which reaches that link even when the default network is another one (mobile
## data next to a Wi-Fi without internet). A /24 is a guess (home routers and Android's hotspots use one); on a wider subnet that
## address is one more host and only the limited broadcast reaches the link.
static func targets(addrs: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray(["255.255.255.255"])
	for a in addrs:
		var p := a.split(".")
		if p.size() == 4 and not a.begins_with("100."): # Tailscale carries no broadcast
			# Hamachi and Radmin VPN are one /8 that carries broadcasts
			var b := "%s.255.255.255" % p[0] if Portal.is_virtual_ipv4(a) else "%s.%s.%s.255" % [p[0], p[1], p[2]]
			if not b in out:
				out.append(b)
	return out


## The host phone's address from the plugin's Wi-Fi networks ([{gateway, internet}], LocalHotspot.wifi_links): the gateway of a
## Wi-Fi WITHOUT internet. A LocalOnlyHotspot never has internet and its gateway is the phone that opened it; a home router that
## gives internet is the router, never the host. "" when no network qualifies (the join then finds the host by asking).
static func phone_gateway(links: Array) -> String:
	for l in links:
		if l is Dictionary and l.get("internet") == false and str(l.get("gateway", "")) != "":
			return str(l.gateway)
	return ""


static func _int(v: Variant) -> int:
	return int(v) if (v is int or v is float) and float(v) == floorf(float(v)) else -1
