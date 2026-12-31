# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Chat := preload("res://voice_chat.gd")
const Host := preload("res://voice_host.gd")
const Relay := preload("res://relay.gd")

var fails := 0
var sent: Array = []


func _row(name: String, ok: bool, detail := "") -> void:
	print("VL %s=%s %s" % [name, "PASS" if ok else "FAIL", detail])
	if not ok:
		fails += 1


func _say(msg: Dictionary) -> void:
	sent.append(msg)


func _init() -> void:
	_main()


func _main() -> void:
	_row("rule_same_computer_never_wants_voice", not Host.wanted(true, true) and not Host.wanted(false, true))
	_row("rule_wifi_local_game_wants_voice", Host.wanted(true, true, true) and not Host.wanted(false, true, true))
	_row("rule_online_room_wants_the_node", Host.wanted(true, false) and not Host.wanted(false, false))

	# A Local game: the node is told so, and join() sends nothing
	var c := Chat.new()
	c.local_game = true
	c.send_line = _say
	root.add_child(c)
	_row("local_chat_starts_off", c.state == Chat.State.OFF)
	_row("local_join_is_refused", c.join() == false and c.state == Chat.State.OFF)
	c.on_line({"t": "voice", "token": "00112233445566778899aabbccddeeff", "port": 1, "seat": 0})
	c.on_line({"t": "voice_peer", "seat": 1, "on": true})
	c.on_line({"t": "vc", "k": "pk", "seat": 1, "pk": "00".repeat(32)})
	c.note_input()
	c.leave()
	_row("local_chat_sent_no_message_at_all", sent.is_empty(), str(sent))
	_row("local_chat_ignores_a_token", c.state == Chat.State.OFF and c.token.is_empty())
	c.queue_free()

	# An online room: voice is off when the room opens (nothing sent, state OFF) and joining asks for exactly one token
	sent.clear()
	var o := Chat.new()
	o.send_line = _say
	o.use_microphone = false
	root.add_child(o)
	_row("online_chat_is_off_when_the_room_opens", o.state == Chat.State.OFF and sent.is_empty())
	_row("online_join_asks_for_a_token", o.join() and sent == [{"t": "voice"}], str(sent))
	o.leave()
	_row("online_leave_tells_the_relay", sent == [{"t": "voice"}, {"t": "voice", "off": true}], str(sent))
	_row("online_chat_is_off_again", o.state == Chat.State.OFF)
	o.queue_free()
	_rebind_rows()
	_relay_rows()
	_ipv6_rows()
	print("VL DONE fails=%d" % fails)
	quit(1 if fails > 0 else 0)


# One lost hello answer on a long-running chat asks for a new token; the give-up time starts again there, not at the first join
func _rebind_rows() -> void:
	sent.clear()
	var o := Chat.new()
	o.send_line = _say
	o.use_microphone = false
	o.encrypt = false
	o.host = "127.0.0.1"
	root.add_child(o)
	o.join()
	o.on_line({"t": "voice", "token": "00112233445566778899aabbccddeeff", "port": 1, "seat": 0})
	sent.clear()
	var blocks: Array = []
	o.udp_blocked.connect(func(): blocks.append(1))
	var now := Time.get_ticks_msec() + 60000
	o.udp_ok = true
	o._hello_pending = now - Chat.ACK_TIMEOUT_MS - 1
	o._net_tick(now)
	o._net_tick(now + 16)
	_row("lost_hello_asks_one_new_token", sent == [{"t": "voice"}], str(sent))
	_row("lost_hello_does_not_give_up_at_once", blocks.is_empty() and not o.blocked, "blocked=%d" % blocks.size())
	o._net_tick(now + Chat.GIVE_UP_MS + 1)
	o._net_tick(now + Chat.GIVE_UP_MS + 17)
	_row("no_answer_after_the_new_token_gives_up_once", blocks.size() == 1, "blocked=%d" % blocks.size())
	o.queue_free()


# ---- the in-app relay's forwarder ----------------------------------------------------------------------------------------------------

var relay: Relay


class Conn extends RefCounted: # a raw seat: a TCP line and a UDP socket, as voice_chat.gd uses them
	var tcp := StreamPeerTCP.new()
	var udp := PacketPeerUDP.new()
	var buf := ""
	var lines: Array = []
	var token := PackedByteArray()
	var port := 0

	func pull() -> void:
		tcp.poll()
		var n := tcp.get_available_bytes()
		if n > 0:
			buf += tcp.get_data(n)[1].get_string_from_utf8()
		var nl := buf.find("\n")
		while nl >= 0:
			lines.append(JSON.parse_string(buf.substr(0, nl)))
			buf = buf.substr(nl + 1)
			nl = buf.find("\n")

	func say(msg: Dictionary) -> void:
		tcp.put_data((JSON.stringify(msg) + "\n").to_utf8_buffer())

	func packet(kind: int, seq: int, payload: PackedByteArray, tok := PackedByteArray()) -> PackedByteArray:
		var p := PackedByteArray([1, kind])
		p.append_array(token if tok.is_empty() else tok)
		p.append_array(PackedByteArray([seq >> 8, seq & 0xff]))
		p.append_array(payload)
		return p

	func take(t: String) -> Variant: # the first line of type t, removed
		for i in lines.size():
			if lines[i] is Dictionary and lines[i].get("t") == t:
				return lines.pop_at(i)
		return null


func _pump(conns: Array, ms := 150) -> void:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		relay.poll()
		for c: Conn in conns:
			c.pull()
		OS.delay_msec(4)


func _dial(extra: Array) -> Conn:
	var c := Conn.new()
	c.tcp.connect_to_host("127.0.0.1", relay.port())
	extra.append(c)
	for _i in 100:
		_pump(extra, 10)
		if c.tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			break
	return c


func _udp_to(c: Conn) -> void:
	c.udp.close()
	c.udp.connect_to_host("127.0.0.1", c.port)


func _grab_token(c: Conn, all: Array) -> bool:
	c.say({"t": "voice"})
	_pump(all)
	var v = c.take("voice")
	if v == null or not v.has("token"):
		return false
	c.token = String(v.token).hex_decode()
	c.port = int(v.port)
	_udp_to(c)
	return true


func _room_pair(remote: bool, bind := "127.0.0.1") -> Array: # a relay of a Local game and two seats in one room; remote = the seats stand for other devices
	relay = Relay.new()
	relay.single_room_join = true
	relay.loopback_is_local = not remote
	relay.listen(0, bind)
	var all: Array = []
	var a := _dial(all)
	a.say({"t": "create"})
	_pump(all)
	var joined = a.take("joined")
	var code := str(joined.room) if joined != null else ""
	var b := _dial(all)
	b.say({"t": "join", "room": "%s~%s" % [code, relay.room_key(code)]})
	_pump(all)
	b.take("joined")
	a.take("peer_joined")
	return [a, b, all, code]


# The relay listens on "*": a seat that comes by IPv6 (a virtual network with nothing else) has voice with one that comes by IPv4
func _ipv6_rows() -> void:
	var pair := _room_pair(true, "*")
	var a: Conn = pair[0]
	var b: Conn = pair[1]
	var all: Array = pair[2]
	var granted := _grab_token(a, all) and _grab_token(b, all)
	b.udp.close()
	b.udp = PacketPeerUDP.new()
	b.udp.connect_to_host("::1", b.port)
	b.udp.put_packet(b.packet(2, 1, PackedByteArray()))
	_pump(all)
	_row("ipv6_voice_hello_answered", granted and b.udp.get_available_packet_count() == 1 and b.udp.get_packet()[1] == 0x82)
	a.udp.put_packet(a.packet(1, 2, PackedByteArray([6])))
	_pump(all)
	_row("ipv6_voice_reaches_the_partner", b.udp.get_available_packet_count() == 1 and b.udp.get_packet()[1] == 0x81)
	relay.stop()


func _relay_rows() -> void:
	# Two windows of one computer: the relay refuses voice itself and nothing reaches the partner
	var same := _room_pair(false)
	var sa: Conn = same[0]
	var sb: Conn = same[1]
	sa.say({"t": "voice"})
	_pump(same[2])
	var refused = sa.take("voice")
	_row("same_computer_voice_refused", refused != null and refused.get("off") == true and refused.get("why") == "same_device" and not refused.has("token"), str(refused))
	_row("same_computer_partner_hears_nothing", sb.take("voice") == null and sb.take("voice_peer") == null)
	relay.stop()

	# Two devices: the token is granted, the partner is told, a packet crosses the relay
	var pair := _room_pair(true)
	var a: Conn = pair[0]
	var b: Conn = pair[1]
	var all: Array = pair[2]
	_row("wifi_relay_has_a_voice_port", relay.voice_port() > 0)
	_row("wifi_token_granted", _grab_token(a, all) and a.token.size() == 16 and a.port == relay.voice_port())
	var peer = b.take("voice_peer")
	_row("wifi_partner_told", peer != null and peer.get("on") == true and int(peer.seat) == 0, str(peer))
	_row("wifi_second_token_granted", _grab_token(b, all))
	var payload := PackedByteArray([9, 8, 7, 6, 5])
	b.udp.put_packet(b.packet(2, 1, PackedByteArray())) # hello: binds b's address
	_pump(all)
	_row("wifi_hello_answered", b.udp.get_available_packet_count() == 1 and b.udp.get_packet()[1] == 0x82)
	a.udp.put_packet(a.packet(1, 7, payload))
	_pump(all)
	var got := b.udp.get_packet() if b.udp.get_available_packet_count() > 0 else PackedByteArray()
	_row("wifi_packet_reaches_the_partner", got.size() == 5 + payload.size() and got[1] == 0x81 and got[2] == 0 and got[4] == 7 and got.slice(5) == payload, str(got))
	_row("wifi_sender_does_not_hear_itself", a.udp.get_available_packet_count() == 0)

	# a packet needs a live token
	var stranger := Conn.new()
	stranger.token = PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16])
	stranger.udp.connect_to_host("127.0.0.1", relay.voice_port())
	stranger.udp.put_packet(stranger.packet(1, 1, payload))
	_pump(all)
	_row("token_required", b.udp.get_available_packet_count() == 0 and relay.voice_stats.drop_unknown >= 1)

	# the right token from another address is dropped
	var thief := PacketPeerUDP.new()
	thief.connect_to_host("127.0.0.1", relay.voice_port())
	thief.put_packet(a.packet(1, 2, payload))
	_pump(all)
	_row("wrong_address_dropped", b.udp.get_available_packet_count() == 0 and relay.voice_stats.drop_addr >= 1)
	thief.close()

	# an oversized packet is dropped
	var big := PackedByteArray()
	big.resize(Relay.V_MAX_PACKET)
	a.udp.put_packet(a.packet(1, 3, big))
	_pump(all)
	_row("size_cap", b.udp.get_available_packet_count() == 0 and relay.voice_stats.drop_size >= 1)

	# the rate cap: a flood is cut at the burst allowance
	for i in 200:
		a.udp.put_packet(a.packet(1, 10 + i, PackedByteArray([1])))
	_pump(all, 300)
	var n := 0
	while b.udp.get_available_packet_count() > 0:
		b.udp.get_packet()
		n += 1
	_row("rate_cap", n > 0 and n < 80 and relay.voice_stats.drop_rate > 100, "%d forwarded, %d dropped" % [n, relay.voice_stats.drop_rate])

	# who only listens keeps the voice while the partner talks or plays; with neither, both are released
	relay.voice_idle_ms = 1500
	for i in 24:
		a.udp.put_packet(a.packet(1, 300 + i, payload))
		_pump(all, 150)
	_row("listener_keeps_the_voice", b.take("voice") == null and relay._v_by_client.size() == 2)
	for i in 24:
		b.say({"t": "pos", "x": i})
		_pump(all, 150)
	_row("playing_keeps_the_voice", a.take("voice") == null and relay._v_by_client.size() == 2)
	_pump(all, 3200)
	var idle = b.take("voice")
	_row("silent_room_is_released", idle != null and idle.get("why") == "idle" and relay._v_by_client.is_empty(), str(idle))
	relay.voice_idle_ms = Relay.V_IDLE_MS
	for c: Conn in all: # back in the chat, for the rows below
		c.take("voice")
		_grab_token(c, all)
		c.udp.put_packet(c.packet(2, 0, PackedByteArray()))
	_pump(all)
	while b.udp.get_available_packet_count() > 0:
		b.udp.get_packet()
	b.lines.clear()

	# leaving the chat revokes the token and tells the partner
	a.say({"t": "voice", "off": true})
	_pump(all)
	_row("voice_off_tells_the_partner", b.take("voice_peer") != null)
	var dropped: int = relay.voice_stats.drop_unknown
	a.udp.put_packet(a.packet(1, 99, payload))
	_pump(all)
	_row("token_revoked_after_off", relay.voice_stats.drop_unknown == dropped + 1 and b.udp.get_available_packet_count() == 0)
	relay.stop()

	# another room is never reached
	var r1 := _room_pair(true)
	var other_relay := relay
	var x: Conn = r1[0]
	var xall: Array = r1[2]
	_grab_token(x, xall)
	_grab_token(r1[1], xall)
	# a second room on the same relay, with its own two seats
	var c2 := _dial(xall)
	c2.say({"t": "create"})
	_pump(xall)
	var j2 = c2.take("joined")
	var d2 := _dial(xall)
	d2.say({"t": "join", "room": "%s~%s" % [str(j2.room), other_relay.room_key(str(j2.room))]})
	_pump(xall)
	_grab_token(c2, xall)
	_grab_token(d2, xall)
	d2.udp.put_packet(d2.packet(2, 1, PackedByteArray()))
	_pump(xall)
	d2.udp.get_packet()
	x.udp.put_packet(x.packet(1, 1, PackedByteArray([4, 4])))
	_pump(xall)
	var y: Conn = r1[1]
	y.udp.put_packet(y.packet(2, 1, PackedByteArray()))
	_pump(xall)
	var heard_own := 0
	while y.udp.get_available_packet_count() > 0:
		y.udp.get_packet()
		heard_own += 1
	_row("other_room_never_reached", d2.udp.get_available_packet_count() == 0 and c2.udp.get_available_packet_count() == 0 and heard_own >= 1)
	relay.stop()

	# a relay that is not a Local game's has no voice
	var plain := Relay.new()
	plain.listen(0, "127.0.0.1")
	_row("plain_relay_has_no_voice_port", plain.voice_port() == 0)
	plain.stop()
