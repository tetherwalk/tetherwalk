# SPDX-License-Identifier: GPL-3.0-or-later

## LAN discovery for the Local game, the hosting side:
## a UDP socket on Portal.FIND_PORT, beside the relay, that answers every {"t":"find"} with {"t":"here","port":<the relay's TCP
## port>,"id":<this beacon>} to whoever asked. It listens on every IPv4 interface, so a joiner finds the host on the host phone's
## own hotspot and on a home router alike. main.gd starts it with the relay and polls it every frame; nothing here blocks.
## The relay asks the same answer() for a `find` that came over TCP (a firewall that drops UDP): one rule, one backoff, two ways in.
extends RefCounted

const MAX_PACKET := 512 # a discovery datagram is a few dozen bytes; anything bigger is not ours
const MAX_PER_POLL := 32 # a flood of datagrams cannot hold a frame

# The beacons of this process: a joiner that hosted earlier in the same run hears its own beacon answer its broadcast, and must not
# take itself for the host (lan_find.gd skips these ids).
static var _ours := {}
static var _by_port := {} # relay TCP port -> WeakRef of its beacon (relay.gd answers a `find` over TCP with it)

## A partner's ask for the room of `pair` that said it plays alone ("alone": 1) was answered: the host tells its player once (docs/protocol.md "find")
signal alone_asked(pair: String)

var _udp := PacketPeerUDP.new()
var relay_port := 0
var id := ""
var pair_lookup := Callable() # (pair id) -> Dictionary {room, game, name, find} of the room this device holds for that pair, or {}; empty = answer no pair asks
# Asking for a room code or a pair is how a joiner gets the room's join secret, so a wrong guess costs time: after BACKOFF_FREE misses an
# address is not answered for 2^n seconds (at most BACKOFF_MAX_S), and one right answer clears it.
const BACKOFF_FREE := 3
const BACKOFF_MAX_S := 300
# A pair id is 8 random hex digits and the partner of a saved game asks for its own every second until the host holds the room, so a miss on
# a pair is counted apart from the room-code misses: a long free run (a partner waits a few minutes for its host) and a short lock afterwards,
# which a real partner outlasts at once and which still caps a guesser at one try per PAIR_MAX_S.
const PAIR_BACKOFF_FREE := 240
const PAIR_BACKOFF_MAX_S := 30
var _misses := {} # ip -> {n: misses in a row, until: msec before which it is not answered}
var _pair_misses := {} # the same for pair asks
var lookup := Callable() # (room code) -> Dictionary {game, name} of a room this device holds, or {} when it holds none; empty = answer no room asks


## port: the UDP port to answer on; tcp_port: the relay's; this_device false = a beacon that stands for another device (the checks).
func listen(port: int, tcp_port: int, bind := "0.0.0.0", this_device := true) -> Error:
	relay_port = tcp_port
	var b := Crypto.new().generate_random_bytes(4)
	id = "%02x%02x%02x%02x" % [b[0] & 0x7f, b[1], b[2], b[3]]
	if this_device:
		_ours[id] = true
	_by_port[tcp_port] = weakref(self) # before the bind: TCP still answers when the UDP port is taken
	_udp.set_broadcast_enabled(true) # on Android this also holds Wi-Fi's multicast lock, without which some drivers drop broadcasts
	return _udp.bind(port, bind) # IPv4 only: an IPv6 socket does not hear an IPv4 broadcast everywhere


func port() -> int:
	return _udp.get_local_port() if _udp.is_bound() else 0


func poll() -> void:
	if not _udp.is_bound():
		return
	var n := 0
	while _udp.get_available_packet_count() > 0 and n < MAX_PER_POLL:
		n += 1
		var msg := parse(_udp.get_packet())
		var ip := _udp.get_packet_ip()
		var from := _udp.get_packet_port()
		if str(msg.get("t")) == "find" and ip != "" and from > 0:
			var reply := answer(msg, ip)
			if not reply.is_empty():
				_udp.set_dest_address(ip, from)
				_udp.put_packet(JSON.stringify(reply).to_utf8_buffer())


## What a `find` from `ip` is told, {} = nothing
func answer(msg: Dictionary, ip: String) -> Dictionary:
	var reply := {"t": "here", "port": relay_port, "id": id}
	var asks_pair := str(msg.get("pair", "")).strip_edges() != ""
	var asks_for_one := str(msg.get("room", "")).strip_edges() != "" or asks_pair
	var book: Dictionary = _pair_misses if asks_pair else _misses
	if asks_for_one and Time.get_ticks_msec() < int(book.get(ip, {}).get("until", 0)):
		return {}
	var room := str(msg.get("room", "")).strip_edges().to_upper()
	var pair := str(msg.get("pair", "")).strip_edges()
	if pair != "": # Continue: the partner of a saved game asks for the host of that pair; only the device that holds its room answers
		var mine: Variant = pair_lookup.call(pair) if pair_lookup.is_valid() else null
		# A host that removed somebody from that game has a find word, and the pair id alone is then a miss like an unknown pair
		var word := str(mine.get("find", "")) if mine is Dictionary else ""
		if not (mine is Dictionary) or mine.is_empty() or (word != "" and str(msg.get("find", "")) != word):
			_miss(ip, _pair_misses, PAIR_BACKOFF_FREE, PAIR_BACKOFF_MAX_S) # counted, but generously: the partner retries every second until the host is in its room
			return {}
		_pair_misses.erase(ip)
		reply["pair"] = pair
		reply["key"] = str(mine.get("key", ""))
		reply["room"] = str(mine.get("room", ""))
		reply["game"] = str(mine.get("game", ""))
		reply["name"] = str(mine.get("name", ""))
		reply["gname"] = str(mine.get("gname", ""))
		if word != "":
			reply["find"] = word
		if mine.get("own", false) == true: # Each player in their own language
			reply["own"] = true
		var alone: Variant = msg.get("alone") # from the network: any JSON type
		if (alone is float or alone is int) and int(alone) == 1:
			alone_asked.emit(pair)
	elif room != "": # A joiner that types a room code: only the host that holds it answers, and says whose game it is
		var held: Variant = lookup.call(room) if lookup.is_valid() else null
		if not (held is Dictionary) or held.is_empty():
			_miss(ip, _misses, BACKOFF_FREE, BACKOFF_MAX_S)
			return {}
		_misses.erase(ip)
		reply["room"] = room
		reply["key"] = str(held.get("key", ""))
		reply["game"] = str(held.get("game", ""))
		reply["name"] = str(held.get("name", ""))
		reply["pair"] = str(held.get("pair", ""))
		reply["gname"] = str(held.get("gname", ""))
		if str(held.get("find", "")) != "":
			reply["find"] = str(held.find)
		if held.get("own", false) == true:
			reply["own"] = true
	return reply


## The beacon that stands for the relay on this TCP port, null when none does
static func for_relay(tcp_port: int) -> RefCounted:
	var ref: WeakRef = _by_port.get(tcp_port)
	return ref.get_ref() if ref != null else null


# One wrong room code or pair from this address
func _miss(ip: String, book: Dictionary, free: int, max_s: int) -> void:
	var m: Dictionary = book.get(ip, {"n": 0, "until": 0})
	m.n = int(m.n) + 1
	if int(m.n) > free:
		m.until = Time.get_ticks_msec() + 1000 * mini(max_s, 1 << mini(int(m.n) - free, 9))
	book[ip] = m
	if book.size() > 256:
		book.erase(book.keys()[0])


func stop() -> void:
	_ours.erase(id)
	if for_relay(relay_port) == self:
		_by_port.erase(relay_port)
	_udp.close()


static func ours(beacon_id: String) -> bool:
	return _ours.has(beacon_id)


## A discovery datagram as a Dictionary, {} when it is not one
static func parse(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() > MAX_PACKET:
		return {}
	var j := JSON.new() # not JSON.parse_string: a stray datagram is a normal outcome, not an engine error
	if j.parse(bytes.get_string_from_utf8()) != OK or not j.data is Dictionary:
		return {}
	return j.data
