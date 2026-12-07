# SPDX-License-Identifier: GPL-3.0-or-later

## LAN discovery for the Local game, the joining side.
## The host's relay is not always at the Wi-Fi's gateway: on the host phone's own hotspot it is, on a home router it is one more
## device and the gateway is the router. So the joiner asks the whole network once a second (a UDP datagram {"t":"find"} to
## Portal.FIND_PORT, broadcast) and the host's beacon (lan_beacon.gd) answers {"t":"here","port":<its relay's TCP port>}; the
## answer's source address is the host. Nothing here blocks: poll from a _process. The static helpers decide what the plugin's
## network info means (phone_gateway) and where an ask goes (targets).
extends RefCounted

const LanBeacon := preload("res://lan_beacon.gd")

const EVERY_MS := 1000 # between two asks

var _udp := PacketPeerUDP.new()
var _find_port := 0
var _to: PackedStringArray = []
var _next_ms := 0
var want := 0 # the relay port asked for: only a beacon of a relay on that port counts (another app's or check's relay does not)
var found := "" # the first host that answered for `want`, "" while none has
var room := "" # The room code typed (upper case): the ask names it and only the host that holds it counts; "" = any host
var pair := "" # The pair id asked for (Continue): only the host that holds the room of that pair counts; "" = not a pair ask
var found_room := "" # The room that host holds for the pair
var found_game := "" # What that host said of its game (the ROM's sha1 or the hack's id) and of itself, when it answered for a room
var found_name := ""
var found_key := "" # the join secret of the room it named (docs/protocol.md "Local game join secret"); "" when it sent none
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
	_udp.set_broadcast_enabled(true)
	_udp.bind(0, "0.0.0.0") # IPv4 only: an IPv6 socket neither sends nor hears an IPv4 broadcast everywhere


## Asks again when it is time and reads the answers. Returns `found`.
func poll(now := Time.get_ticks_msec()) -> String:
	if not _udp.is_bound():
		return found
	if now >= _next_ms:
		_next_ms = now + EVERY_MS
		var pair_ask := {"t": "find", "pair": pair}
		if alone:
			pair_ask["alone"] = 1
		var ask := JSON.stringify(pair_ask if pair != "" else ({"t": "find", "room": room} if room != "" else {"t": "find"})).to_utf8_buffer()
		for a in _to:
			_udp.set_dest_address(a, _find_port)
			_udp.put_packet(ask) # a network that is not there (no default route) is an error here, and nothing to act on
	var n := 0
	while _udp.get_available_packet_count() > 0 and n < 64:
		n += 1
		var msg := LanBeacon.parse(_udp.get_packet())
		var ip := _udp.get_packet_ip()
		if found == "" and msg.get("t") == "here" and _int(msg.get("port")) == want and ip != "" and not LanBeacon.ours(str(msg.get("id", ""))) \
				and (pair == "" or str(msg.get("pair", "")) == pair) and (room == "" or str(msg.get("room", "")).to_upper() == room):
			found = ip
			found_room = str(msg.get("room", "")).to_upper()
			found_game = str(msg.get("game", ""))
			found_name = str(msg.get("name", ""))
			found_key = str(msg.get("key", "")).to_upper()
			found_pair = str(msg.get("pair", ""))
			found_gname = str(msg.get("gname", ""))
	return found


func close() -> void:
	_udp.close()


## Where one ask goes: the limited broadcast (the link of the network the system routes it to) and, for every private IPv4 address
## of this device, the directed broadcast of its /24, which reaches that link even when the default network is another one (mobile
## data next to a Wi-Fi without internet). A /24 is a guess (home routers and Android's hotspots use one); on a wider subnet that
## address is one more host and only the limited broadcast reaches the link.
static func targets(addrs: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray(["255.255.255.255"])
	for a in addrs:
		var p := a.split(".")
		if p.size() == 4:
			var b := "%s.%s.%s.255" % [p[0], p[1], p[2]]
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
