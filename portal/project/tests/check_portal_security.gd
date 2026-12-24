# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Relay := preload("res://relay.gd")
const Portal := preload("res://portal.gd")
const QR := preload("res://qr.gd")
const LanBeacon := preload("res://lan_beacon.gd")
const LanFind := preload("res://lan_find.gd")
const PhoneServer := preload("res://phone_server.gd")
const NoticesText := preload("res://notices_text.gd")

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("SECP %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


# A client of the relay: sends its first message, keeps what came back
class Cl extends RefCounted:
	var peer := StreamPeerTCP.new()
	var first := ""
	var sent := false
	var buf := ""
	var msgs: Array = []

	func _init(port: int, message: Dictionary) -> void:
		first = JSON.stringify(message) + "\n"
		peer.connect_to_host("127.0.0.1", port)

	func poll() -> void:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		if not sent:
			peer.put_data(first.to_utf8_buffer())
			sent = true
		var n := peer.get_available_bytes()
		if n > 0:
			buf += peer.get_utf8_string(n)
		while buf.find("\n") >= 0:
			var j := JSON.new()
			if j.parse(buf.substr(0, buf.find("\n"))) == OK:
				msgs.append(j.data)
			buf = buf.substr(buf.find("\n") + 1)

	func say(m: Dictionary) -> void:
		peer.put_data((JSON.stringify(m) + "\n").to_utf8_buffer())

	func last_t() -> String:
		return str(msgs[-1].get("t", "")) if not msgs.is_empty() else ""

	func last_code() -> String:
		return str(msgs[-1].get("code", "")) if not msgs.is_empty() else ""


func spin(relay: RefCounted, clients: Array, ms := 250) -> void:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		relay.poll()
		for c: Cl in clients:
			c.poll()
		OS.delay_msec(5)


func _initialize() -> void:
	_relay_rows()
	_stall_rows()
	_qr_rows()
	_beacon_rows()
	_phone_rows()
	_notices_rows()
	print("SECP done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


func _relay_rows() -> void:
	var relay := Relay.new()
	relay.single_room_join = true
	relay.loopback_is_local = false # these clients dial from 127.0.0.1 and stand for other phones on the Wi-Fi
	relay.stale_ms = 50 # a silent seat would be given away at once without the secret
	ok("relay_listens", relay.listen(0, "127.0.0.1") == OK)
	var code := relay.reserve_room()
	var key := relay.room_key(code)
	ok("secret_is_at_least_64_bits", key.length() >= 13 and key.length() * 5 >= 64, str(key.length()))
	# the host (a device of its own here) holds seat 0 and goes silent
	relay.loopback_is_local = true
	var host := Cl.new(relay.port(), {"t": "join", "room": code})
	spin(relay, [host])
	relay.loopback_is_local = false
	ok("host_is_in_its_room", host.last_t() == "joined", str(host.msgs))
	var partner := Cl.new(relay.port(), {"t": "join", "room": "~" + key, "name": "P"})
	spin(relay, [host, partner])
	ok("join_with_only_the_secret", partner.last_t() == "joined" and str(partner.msgs[-1].get("room")) == code, str(partner.msgs))
	# both seats silent for longer than stale_ms: a client without the secret must get nothing
	OS.delay_msec(120)
	relay.rooms[code].trusted = {} # every test client shares 127.0.0.1, and the partner's valid key trusted it: forget that to test a stranger
	var empty := Cl.new(relay.port(), {"t": "join", "room": ""})
	var typed := Cl.new(relay.port(), {"t": "join", "room": code})
	var wrong := Cl.new(relay.port(), {"t": "join", "room": code + "~" + "A".repeat(key.length())})
	var short := Cl.new(relay.port(), {"t": "join", "room": code + "~" + key.left(5)})
	spin(relay, [empty, typed, wrong, short, host, partner])
	ok("empty_code_without_secret_is_refused", empty.last_t() == "error" and empty.last_code() == "bad_key", str(empty.msgs))
	ok("typed_code_without_secret_is_refused", typed.last_t() == "error" and typed.last_code() == "bad_key", str(typed.msgs))
	ok("wrong_secret_is_refused", wrong.last_t() == "error" and wrong.last_code() == "bad_key", str(wrong.msgs))
	ok("short_secret_is_refused", short.last_t() == "error" and short.last_code() == "bad_key", str(short.msgs))
	ok("held_seats_were_not_given_away", relay.rooms[code].seats[0] != null and relay.rooms[code].seats[1] == partner_client(relay, code), "seats")
	# reconnecting: the partner's socket drops; with the secret it comes back to its seat, and so does its own client (no secret, same address)
	partner.peer.disconnect_from_host()
	spin(relay, [host], 150)
	var back := Cl.new(relay.port(), {"t": "join", "room": code + "~" + key, "seat": 1})
	spin(relay, [host, back])
	ok("reconnect_with_the_secret", back.last_t() == "joined", str(back.msgs))
	back.peer.disconnect_from_host()
	spin(relay, [host], 150)
	var back2 := Cl.new(relay.port(), {"t": "join", "room": code, "seat": 1})
	spin(relay, [host, back2])
	ok("reconnect_from_a_trusted_address_without_it", back2.last_t() == "joined", str(back2.msgs))
	# this device's own game (loopback, as the host's Lua client dials) still joins by an empty code
	relay.loopback_is_local = true
	var own := Cl.new(relay.port(), {"t": "join", "room": ""})
	spin(relay, [own, host, back2])
	ok("this_device_joins_without_a_secret", own.last_t() == "joined" or own.last_code() == "room_full", str(own.msgs))
	# the online relay is untouched: it has no secrets and a join without a code is "no such room"
	var online := Relay.new()
	online.listen(0, "127.0.0.1")
	var o := Cl.new(online.port(), {"t": "join", "room": ""})
	spin(online, [o])
	ok("online_relay_unchanged", o.last_code() == "no_such_room", str(o.msgs))
	relay.stop()
	online.stop()


# A guest that stops reading must not stop the host's app: the relay never waits for a socket. Its backlog is capped (the client is
# closed, the seat kept), the order of what it takes later is kept, and what was queued before a refusal still arrives.
func _stall_rows() -> void:
	var relay := Relay.new()
	relay.listen(0, "127.0.0.1")
	var pad := "x".repeat(50000)
	var guest := _raw(relay)
	var c: RefCounted = relay._clients[0]
	# a reader that stalls: queuing for it never blocks. A thread reads after 3 s, so that a blocking write fails the row, not hangs it
	var thread := Thread.new()
	var queued := [false]
	thread.start(func():
		var until := Time.get_ticks_msec() + 3000
		while not queued[0] and Time.get_ticks_msec() < until:
			OS.delay_msec(10)
		while not queued[0]:
			var n := guest.get_available_bytes()
			if n > 0:
				guest.get_data(n)
			OS.delay_msec(1))
	var t0 := Time.get_ticks_msec()
	for i in 500:
		relay._send_line(c, pad)
	var took := Time.get_ticks_msec() - t0
	queued[0] = true
	thread.wait_to_finish()
	ok("stalled_guest_never_blocks", took < 2000, "%d ms" % took)
	ok("stalled_guest_backlog_is_capped", c.closing and c.out.size() <= Relay.MAX_BACKLOG + 50001, "%d bytes waiting" % c.out.size())
	relay.poll()
	ok("stalled_guest_is_dropped", relay._clients.is_empty())
	guest.disconnect_from_host()
	guest = _raw(relay)
	c = relay._clients[0]
	# a slow reader: everything arrives, in order
	for i in 60:
		relay._send_line(c, "%04d%s" % [i, pad])
	var got := _read_all(relay, guest, 60 * 50005)
	var lines := got.get_string_from_utf8().split("\n", false)
	var ordered := lines.size() == 60
	for i in mini(lines.size(), 60):
		ordered = ordered and lines[i].begins_with("%04d" % i) and lines[i].length() == 50004
	ok("slow_reader_gets_everything_in_order", ordered, "%d lines, %d bytes" % [lines.size(), got.size()])
	guest.disconnect_from_host()
	relay.poll()
	# refused with a backlog in front: the reason still arrives, then the line closes
	var bad := _raw(relay)
	var r: RefCounted = relay._clients[0]
	for i in 60:
		relay._send_line(r, pad)
	bad.put_data("y".repeat(relay.max_line + 10).to_utf8_buffer())
	var tail := _read_all(relay, bad, 1 << 30).get_string_from_utf8()
	ok("refusal_arrives_before_the_close", tail.strip_edges().get_slice("\n", tail.strip_edges().count("\n")).contains("line_too_long") and relay._clients.is_empty(), tail.right(120))
	relay.stop()


func _raw(relay: RefCounted) -> StreamPeerTCP:
	var p := StreamPeerTCP.new()
	p.connect_to_host("127.0.0.1", relay.port())
	var until := Time.get_ticks_msec() + 3000
	while (relay._clients.is_empty() or p.get_status() != StreamPeerTCP.STATUS_CONNECTED) and Time.get_ticks_msec() < until:
		p.poll()
		relay.poll()
		OS.delay_msec(5)
	return p


# Polls both ends until `want` bytes came or the line closed
func _read_all(relay: RefCounted, p: StreamPeerTCP, want: int) -> PackedByteArray:
	var got := PackedByteArray()
	var until := Time.get_ticks_msec() + 5000
	while got.size() < want and Time.get_ticks_msec() < until:
		relay.poll()
		p.poll()
		var n := p.get_available_bytes() if p.get_status() == StreamPeerTCP.STATUS_CONNECTED else 0
		if n > 0:
			got.append_array(p.get_data(n)[1])
		elif p.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			break
		else:
			OS.delay_msec(1)
	return got


func partner_client(relay: RefCounted, code: String) -> Variant:
	return relay.rooms[code].seats[1]


func _qr_rows() -> void:
	var info := {"ssid": "", "password": "", "server": "192.168.1.20:7777", "room": "ABCD", "key": "K3Y4K3Y4K3Y4K3", "game": "g", "name": "n"}
	var back := QR.join_parse(QR.join_text(info))
	ok("qr_carries_the_secret", back.get("key") == "K3Y4K3Y4K3Y4K3" and back.room == "ABCD" and back.server == "192.168.1.20:7777", str(back))
	var wifi := QR.join_parse(QR.join_text({"ssid": "Net", "password": "pw", "server": "192.168.43.1:7777", "room": "ABCD", "key": "K3Y4K3Y4K3Y4K3", "game": "x".repeat(40), "name": "y".repeat(40)}))
	ok("qr_with_wifi_keeps_the_secret", wifi.get("key") == "K3Y4K3Y4K3Y4K3" and wifi.ssid == "Net", str(wifi))
	ok("keyed_room_helpers", Portal.with_key("ABCD", "KK") == "ABCD~KK" and Portal.with_key("", "KK") == "*~KK" and Portal.with_key("ABCD", "") == "ABCD"
		and Portal.room_code("ABCD~KK") == "ABCD" and Portal.room_key("ABCD~KK") == "KK" and Portal.valid_room("*~KK") and Portal.valid_room("ABCD~KK") and not Portal.valid_room("AB CD~KK"))
	ok("connect_call_carries_the_secret", Portal.connect_call("10.0.0.2", 7777, "*~KK") == 'coop.join("~KK", "10.0.0.2", 7777)'
		and Portal.connect_call("10.0.0.2", 7777, "abcd~kk") == 'coop.join("ABCD~KK", "10.0.0.2", 7777)'
		and Portal.connect_call("10.0.0.2", 7777, "*") == 'coop.join("", "10.0.0.2", 7777)', Portal.connect_call("10.0.0.2", 7777, "*~KK"))


func _beacon_rows() -> void:
	var b := LanBeacon.new()
	ok("beacon_listens", b.listen(0, 7777, "127.0.0.1", false) == OK)
	b.lookup = func(room: String) -> Dictionary: return {"game": "g", "name": "n", "key": "SECRETKEY"} if room == "ABCD" else {}
	var u := PacketPeerUDP.new()
	u.bind(0, "127.0.0.1")
	u.set_dest_address("127.0.0.1", b.port())
	var ask := func(room: String) -> Dictionary:
		u.put_packet(JSON.stringify({"t": "find", "room": room}).to_utf8_buffer())
		var until := Time.get_ticks_msec() + 150
		while Time.get_ticks_msec() < until:
			b.poll()
			if u.get_available_packet_count() > 0:
				return LanBeacon.parse(u.get_packet())
			OS.delay_msec(5)
		return {}
	ok("beacon_gives_the_secret_for_the_right_code", ask.call("ABCD").get("key") == "SECRETKEY")
	for i in 6:
		ask.call("ZZZ%d" % i)
	ok("beacon_backs_off_after_wrong_codes", ask.call("ABCD").is_empty(), "the right code was answered at once after six wrong ones")
	b.stop()
	var f := LanFind.new(1, 7777, PackedStringArray(), "ABCD")
	ok("find_keeps_the_secret", f.found_key == "")
	f.close()


func _phone_rows() -> void:
	var s := PhoneServer.new(3)
	s.new_code()
	var wrong := "AAAA" if s.code != "AAAA" else "BBBB"
	ok("pad_wrong_code_refused", not s.hello_ok({"code": wrong}, "192.168.1.30"))
	ok("pad_first_mistake_is_free", s._misses["192.168.1.30"].until <= Time.get_ticks_msec() and s.hello_ok({"code": s.code}, "192.168.1.30") and not s._misses.has("192.168.1.30"))
	# past the free mistakes the address waits, and the wait doubles
	var first := 0
	for n in range(1, 6):
		s.hello_ok({"code": wrong if wrong != s.code else "CCCC"}, "192.168.1.30")
		var m: Dictionary = s._misses["192.168.1.30"]
		var wait: int = m.until - Time.get_ticks_msec()
		if n == PhoneServer.BACKOFF_FREE + 1:
			first = wait
			ok("pad_right_code_waits_after_the_free_ones", not s.hello_ok({"code": s.code}, "192.168.1.30"))
		elif n > PhoneServer.BACKOFF_FREE + 1:
			ok("pad_backoff_grows_%d" % n, int(m.n) == n and wait > first * (1 << (n - PhoneServer.BACKOFF_FREE - 1)) - 200, "n=%s wait=%d first=%d" % [m.n, wait, first])
		s._misses["192.168.1.30"].until = 0
	ok("pad_other_address_not_delayed", s.hello_ok({"code": s.code}, "192.168.1.31"))
	s._misses["192.168.1.30"].until = 0
	ok("pad_right_code_works_once_the_delay_passed", s.hello_ok({"code": s.code}, "192.168.1.30") and not s._misses.has("192.168.1.30"))


func _notices_rows() -> void:
	var dir := "user://secp_notices"
	DirAccess.make_dir_recursive_absolute(dir + "/licenses")
	var f := FileAccess.open(dir + "/NOTICE.txt", FileAccess.WRITE)
	f.store_string("NOTICE BODY")
	f.close()
	f = FileAccess.open(dir + "/licenses/B-LICENSE.txt", FileAccess.WRITE)
	f.store_string("LICENSE B")
	f.close()
	f = FileAccess.open(dir + "/licenses/A-LICENSE.txt", FileAccess.WRITE)
	f.store_string("LICENSE A")
	f.close()
	var t := NoticesText.read(dir)
	ok("notices_text_has_notice_then_licenses_sorted", t.begins_with("NOTICE BODY") and t.find("LICENSE A") > 0 and t.find("LICENSE A") < t.find("LICENSE B"), t)
	ok("notices_text_empty_when_missing", NoticesText.read("user://secp_nothing_here") == "")
	DirAccess.remove_absolute(dir + "/licenses/A-LICENSE.txt")
	DirAccess.remove_absolute(dir + "/licenses/B-LICENSE.txt")
	DirAccess.remove_absolute(dir + "/licenses")
	DirAccess.remove_absolute(dir + "/NOTICE.txt")
	DirAccess.remove_absolute(dir)
