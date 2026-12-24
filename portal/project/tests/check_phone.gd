# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const PhoneServer := preload("res://phone_server.gd")
const PhoneControl := preload("res://phone_control.gd")
const PhoneRow := preload("res://phone_row.gd")
const WsFraming := preload("res://ws_framing.gd")
const QR := preload("res://qr.gd")
const ObsServer := preload("res://obs_server.gd")
const Gamepad := preload("res://gamepad.gd")
const Seats := preload("res://seats.gd")

const SEAT := 40 # port PORT_BASE + 40 (8805 by default): far from the OBS view's default
const KEY := "dGhlIHNhbXBsZSBub25jZQ=="

var failed := 0
var srv: PhoneServer = null


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("PHONE %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _init() -> void:
	if OS.get_environment("PHONE_SERVE_SECONDS") != "":
		await _serve(float(OS.get_environment("PHONE_SERVE_SECONDS")))
		return
	_pure()
	_framing()
	await _sockets()
	await _pad()
	await _av()
	await _ui()
	print("PHONE done failed=%d" % failed)
	quit(1 if failed else 0)


# The seat's port follows COOP_PHONE_PORT_BASE (the test gives each run its own): P() turns the literal 8805 / 8806 of a request text into it
func P(t: String) -> String:
	return t.replace("8805", str(PhoneServer.PORT_BASE + SEAT)).replace("8806", str(PhoneServer.PORT_BASE + SEAT + 1))


func req(path := "/", host := "", extra := "") -> String:
	host = host if host != "" else P("192.168.1.5:8805")
	return "GET %s HTTP/1.1\r\nHost: %s\r\n%s\r\n" % [path, host, extra]


func ws_req(host := "", origin := "\u0001", key := KEY) -> String:
	host = host if host != "" else P("192.168.1.5:8805")
	origin = P("http://192.168.1.5:8805") if origin == "\u0001" else origin
	var o := "Origin: %s\r\n" % origin if origin != "" else ""
	return "GET /ws HTTP/1.1\r\nHost: %s\r\n%sUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n" % [host, o, key]


func code_of(r: Dictionary) -> int:
	return int(r.code)


func _pure() -> void:
	var s := PhoneServer.new(SEAT)
	s.ip = "192.168.1.5"
	var dir := OS.get_cache_dir().path_join("check-phone-page")
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir.path_join("index.html"), FileAccess.WRITE)
	f.store_string("<!doctype html><title>pad</title>")
	f.close()
	s.page_dir = dir
	ok("port_per_seat", s.port == PhoneServer.PORT_BASE + SEAT and PhoneServer.new(0).port == PhoneServer.PORT_BASE and PhoneServer.new(1).port != PhoneServer.new(2).port, str(s.port))
	ok("token_is_128_bits_of_hex", s.token.length() == 32 and s.token.is_valid_hex_number(false), s.token)
	ok("code_is_4_chars_from_the_alphabet", s.code.length() == 4 and not s.code.contains("0") and not s.code.contains("O") and not s.code.contains("1") and not s.code.contains("I"), s.code)
	ok("link_has_the_token_in_the_fragment", s.link() == P("http://192.168.1.5:8805/#t=") + s.token and not s.plain_link().contains("#") and not s.plain_link().contains(s.token), s.link())
	ok("private_v4_ranges", PhoneServer.private_v4("192.168.0.9") and PhoneServer.private_v4("10.1.2.3") and PhoneServer.private_v4("172.16.0.1") and PhoneServer.private_v4("172.31.255.1")
		and not PhoneServer.private_v4("172.32.0.1") and not PhoneServer.private_v4("8.8.8.8") and not PhoneServer.private_v4("192.169.0.1") and not PhoneServer.private_v4("::1"))
	ok("private_peer_filter", PhoneServer.private_peer("127.0.0.1") and PhoneServer.private_peer("192.168.1.20") and PhoneServer.private_peer("fe80::1") and PhoneServer.private_peer("fd12::5")
		and PhoneServer.private_peer("::ffff:192.168.1.20") and not PhoneServer.private_peer("8.8.8.8") and not PhoneServer.private_peer("2001:db8::1") and not PhoneServer.private_peer("::ffff:8.8.8.8") and not PhoneServer.private_peer(""))
	ok("pick_ip_prefers_home_routers", PhoneServer.pick_ip(PackedStringArray(["10.0.0.4", "192.168.1.5"])) == "192.168.1.5" and PhoneServer.pick_ip(PackedStringArray(["172.17.0.1", "10.0.0.4"])) == "10.0.0.4"
		and PhoneServer.pick_ip(PackedStringArray(["172.17.0.1", "172.18.0.1"])) == "" and PhoneServer.pick_ip(PackedStringArray()) == "")
	var r := s.handle(req("/"), "192.168.1.20")
	ok("handle_serves_the_page", code_of(r) == 200 and not r.upgrade and r.bytes.get_string_from_ascii().contains("<title>pad</title>") and r.bytes.get_string_from_ascii().contains("Cache-Control: no-store"), str(r.code))
	var txt: String = r.bytes.get_string_from_ascii()
	ok("handle_csp_names_only_its_own_ws_address", txt.contains(P("connect-src 'self' ws://192.168.1.5:8805;")) and txt.contains("frame-ancestors 'none'") and txt.contains("Referrer-Policy: no-referrer") and txt.contains("nosniff"), txt.left(400))
	ok("handle_head_has_no_body", s.handle(P("HEAD / HTTP/1.1\r\nHost: 192.168.1.5:8805\r\n\r\n"), "192.168.1.20").bytes.get_string_from_ascii().ends_with("\r\n\r\n"))
	ok("handle_missing_file_is_404", code_of(s.handle(req("/phone.js"), "192.168.1.20")) == 404 and code_of(s.handle(req("/nope"), "192.168.1.20")) == 404 and code_of(s.handle(req("/../project.godot"), "192.168.1.20")) == 404)
	ok("handle_query_string_ignored", code_of(s.handle(req("/?a=1"), "192.168.1.20")) == 200)
	ok("handle_public_peer_refused", code_of(s.handle(req("/"), "8.8.8.8")) == 403 and code_of(s.handle(req("/"), "2001:db8::1")) == 403 and code_of(s.handle(ws_req(), "8.8.8.8")) == 403)
	ok("handle_host_must_be_exactly_ip_port", code_of(s.handle(req("/", P("evil.example:8805")), "192.168.1.20")) == 403 and code_of(s.handle(req("/", "192.168.1.5"), "192.168.1.20")) == 403
		and code_of(s.handle(req("/", P("192.168.1.5:8806")), "192.168.1.20")) == 403 and code_of(s.handle(req("/", P("localhost:8805")), "192.168.1.20")) == 403 and code_of(s.handle("GET / HTTP/1.1\r\n\r\n", "192.168.1.20")) == 403)
	ok("handle_duplicate_host_refused", code_of(s.handle(P("GET / HTTP/1.1\r\nHost: 192.168.1.5:8805\r\nHost: evil.example\r\n\r\n"), "192.168.1.20")) == 400)
	ok("handle_malformed_request", code_of(s.handle("GARBAGE\r\n\r\n", "192.168.1.20")) == 400 and code_of(s.handle(P("POST / HTTP/1.1\r\nHost: 192.168.1.5:8805\r\n\r\n"), "192.168.1.20")) == 405)
	var u := s.handle(ws_req(), "192.168.1.20")
	ok("upgrade_101_with_the_rfc_accept_key", code_of(u) == 101 and u.upgrade and u.bytes.get_string_from_ascii().contains("Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo="), str(u.code))
	ok("upgrade_needs_the_exact_origin", code_of(s.handle(ws_req(P("192.168.1.5:8805"), "https://evil.example"), "192.168.1.20")) == 403 and code_of(s.handle(ws_req(P("192.168.1.5:8805"), ""), "192.168.1.20")) == 403
		and code_of(s.handle(ws_req(P("192.168.1.5:8805"), "null"), "192.168.1.20")) == 403 and code_of(s.handle(ws_req(P("192.168.1.5:8805"), P("http://192.168.1.5:8806")), "192.168.1.20")) == 403)
	ok("upgrade_host_checked_too", code_of(s.handle(ws_req(P("evil.example:8805"), P("http://evil.example:8805")), "192.168.1.20")) == 403)
	ok("upgrade_bad_key_refused", code_of(s.handle(ws_req(P("192.168.1.5:8805"), P("http://192.168.1.5:8805"), "short"), "192.168.1.20")) == 400)
	ok("upgrade_other_path_is_not_a_socket", not s.handle(ws_req().replace("/ws", "/x"), "192.168.1.20").upgrade)
	s.new_code()
	var good_code := s.code
	ok("hello_token", s.hello_ok({"t": "hello", "token": s.token}) and not s.hello_ok({"t": "hello", "token": "0".repeat(32)}) and not s.hello_ok({"t": "hello"}))
	ok("hello_code_any_case", s.hello_ok({"code": good_code.to_lower()}) and s.hello_ok({"code": good_code}))
	s.new_code()
	var before := s.code
	var wrong_code := "AAAA" if before != "AAAA" else "BBBB"
	var refused := not s.hello_ok({"code": wrong_code}) and not s.hello_ok({"code": wrong_code})
	ok("hello_two_wrong_codes_keep_the_code", refused and s.code == before and s.wrong == 2, "%s %d" % [s.code, s.wrong])
	s.hello_ok({"code": wrong_code})
	ok("hello_third_wrong_code_renews_it", s.wrong == 0 and s.last_event.contains("renewed"), "%s %d %s" % [s.code, s.wrong, s.last_event])
	ok("parse_keys", PhoneServer.parse_keys(PackedByteArray([1, 0x05, 0x02, 0x34, 0x12])) == {"mask": 0x205, "seq": 0x1234} and PhoneServer.parse_keys(PackedByteArray([1, 0xFF, 0xFF, 0, 0])).mask == 0x3FF
		and PhoneServer.parse_keys(PackedByteArray([2, 0, 0, 0, 0])).is_empty() and PhoneServer.parse_keys(PackedByteArray([1, 0])).is_empty())
	ok("no_phone_no_mask", s.current_mask() == 0)


func _framing() -> void:
	ok("ws_accept_vector", WsFraming.accept(KEY) == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=" and ObsServer.ws_accept(KEY) == WsFraming.accept(KEY))
	ok("obs_wrappers_delegate", ObsServer.ws_frame(1, "hi".to_utf8_buffer()) == WsFraming.frame(1, "hi".to_utf8_buffer()) and ObsServer.ws_close_frame(1000, "x") == WsFraming.close_frame(1000, "x"))
	var p := PackedByteArray([1, 2, 3])
	var m := PackedByteArray([9, 8, 7, 6])
	var fr := masked(2, p, m)
	var n := WsFraming.next_frame(fr, 4096)
	ok("next_frame_unmasks", n.get("op") == 2 and n.get("payload") == p and n.get("fin") == true and n.get("used") == fr.size(), str(n))
	ok("next_frame_needs_more", WsFraming.next_frame(fr.slice(0, fr.size() - 1), 4096).has("need") and WsFraming.next_frame(PackedByteArray([0x82]), 4096).has("need"))
	ok("next_frame_refuses_unmasked", WsFraming.next_frame(PackedByteArray([0x82, 3, 1, 2, 3]), 4096).get("error") == 1002)
	ok("next_frame_refuses_reserved_bits", WsFraming.next_frame(PackedByteArray([0xC2, 0x80, 0, 0, 0, 0]), 4096).get("error") == 1002)
	ok("next_frame_limit", WsFraming.next_frame(masked(2, PackedByteArray([0, 0]), m), 1).get("error") == 1009 and WsFraming.next_frame(PackedByteArray([0x82, 0xFF, 0, 0, 0, 0, 0, 1, 0, 0, 1, 2, 3, 4]), 4096).get("error") == 1009)
	var big := PackedByteArray()
	big.resize(300)
	var nb := WsFraming.next_frame(masked(2, big, m), 4096)
	ok("next_frame_16_bit_length", nb.get("payload", PackedByteArray()).size() == 300, str(nb.keys()))
	ok("response_has_length_and_reason", WsFraming.response(404, "text/plain", "x".to_utf8_buffer(), "default-src 'none'").get_string_from_ascii().begins_with("HTTP/1.1 404 Not Found\r\n"))


func masked(op: int, payload: PackedByteArray, m: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray([0x80 | op])
	var n := payload.size()
	if n < 126:
		out.append(0x80 | n)
	else:
		out.append_array(PackedByteArray([0x80 | 126, n >> 8, n & 0xFF]))
	out.append_array(m)
	for i in n:
		out.append(payload[i] ^ m[i % 4])
	return out


func text_frame(d: Dictionary) -> PackedByteArray:
	return masked(1, JSON.stringify(d).to_utf8_buffer(), PackedByteArray([1, 2, 3, 4]))


# A raw client on the loopback address; pumps the server while it waits
func pump(c: StreamPeerTCP, ms := 150) -> PackedByteArray:
	var got := PackedByteArray()
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		srv.poll()
		c.poll()
		if c.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			var a := c.get_available_bytes()
			if a > 0:
				got.append_array(c.get_data(a)[1])
		OS.delay_msec(5)
	return got


func connect_client() -> StreamPeerTCP:
	var c := StreamPeerTCP.new()
	c.connect_to_host("127.0.0.1", srv.port)
	pump(c, 60)
	return c


func upgrade_client(origin := "") -> Array:
	var c := connect_client()
	var o := origin if origin != "" else "http://127.0.0.1:%d" % srv.port
	c.put_data(ws_req("127.0.0.1:%d" % srv.port, o).to_utf8_buffer())
	var got := pump(c)
	return [c, got.get_string_from_ascii()]


func _sockets() -> void:
	srv = PhoneServer.new(SEAT)
	var events := []
	srv.phone_connected.connect(func(from: String, agent: String): events.append(["in", from, agent]))
	srv.phone_disconnected.connect(func(why: String): events.append(["out", why]))
	srv.page_dir = OS.get_cache_dir().path_join("check-phone-page")
	ok("start_loopback", srv.start("127.0.0.1") == OK and srv.running())
	var tok := srv.token
	var c := connect_client()
	c.put_data(req("/", "127.0.0.1:%d" % srv.port).to_utf8_buffer())
	var page := pump(c).get_string_from_ascii()
	ok("socket_serves_the_page", page.begins_with("HTTP/1.1 200") and page.contains("<title>pad</title>"), page.left(80))
	c = connect_client()
	c.put_data(req("/", "evil.example:%d" % srv.port).to_utf8_buffer())
	ok("socket_wrong_host_403", pump(c).get_string_from_ascii().begins_with("HTTP/1.1 403"))
	var bad := upgrade_client("https://evil.example")
	ok("socket_wrong_origin_403", (bad[1] as String).begins_with("HTTP/1.1 403") and not srv.connected())
	var a := upgrade_client()
	var pa: StreamPeerTCP = a[0]
	ok("socket_upgrade_101", (a[1] as String).begins_with("HTTP/1.1 101"), a[1])
	ok("socket_not_live_before_hello", not srv.connected())
	pa.put_data(text_frame({"t": "hello", "token": "f".repeat(32)}))
	var refused := pump(pa).get_string_from_ascii()
	ok("socket_wrong_token_refused_and_not_live", refused.contains("refused") and not srv.connected(), refused)
	# three wrong codes: the page is told to wait, with the same words for the right code and a wrong one
	var told_wait := ""
	for i in 3:
		pa.put_data(text_frame({"t": "hello", "code": "0000"}))
		told_wait = pump(pa).get_string_from_ascii()
	ok("socket_third_wrong_code_says_wait", told_wait.contains("\"wait\":1") and not srv.connected(), told_wait)
	pa.put_data(text_frame({"t": "hello", "code": srv.code}))
	var right := pump(pa).get_string_from_ascii()
	pa.put_data(text_frame({"t": "hello", "code": "0000"}))
	ok("socket_lockout_answer_hides_whether_the_code_was_right", right.contains("\"wait\":") and right == pump(pa).get_string_from_ascii() and not srv.connected(), right)
	pa.put_data(text_frame({"t": "hello", "token": tok, "ua": "Check Phone"}))
	var welcome := pump(pa).get_string_from_ascii()
	ok("socket_good_token_connects", srv.connected() and welcome.contains("welcome") and events.size() == 1 and events[0][0] == "in" and events[0][2] == "Check Phone", str(events))
	ok("socket_auto_detects_the_phone", srv.phone_from() == "127.0.0.1" and srv.last_event == "Phone connected")
	var b := upgrade_client()
	ok("socket_second_phone_503", (b[1] as String).begins_with("HTTP/1.1 503") and srv.connected(), b[1])
	# the page cannot read the 503: it asks, and is told the seat is taken (with the Host check of every other page request)
	var asked := "GET /seat HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n\r\n" % srv.port
	var told: Dictionary = srv.handle(asked, "127.0.0.1")
	ok("seat_busy_is_said", told.code == 200 and (told.bytes as PackedByteArray).get_string_from_ascii().ends_with("busy"), str(told.code))
	ok("seat_question_needs_the_host", srv.handle("GET /seat HTTP/1.1\r\nHost: evil.example\r\n\r\n", "127.0.0.1").code == 403)
	pa.put_data(masked(2, PackedByteArray([1, 0x09, 0x00, 0x07, 0x00]), PackedByteArray([5, 6, 7, 8])))
	pump(pa, 60)
	ok("socket_keys_set_the_mask", srv.current_mask() == 0x09 and srv.input_seq == 7, str(srv.current_mask()))
	OS.delay_msec(PhoneServer.RELEASE_MS + 60)
	srv.poll()
	ok("socket_silence_releases_every_key", srv.current_mask() == 0)
	pa.put_data(text_frame({"t": "ping", "c": 5}))
	ok("socket_ping_pong", pump(pa).get_string_from_ascii().contains("pong"))
	var js := JSON.stringify({"t": "ping", "c": 6}).to_utf8_buffer()
	var m := PackedByteArray([1, 2, 3, 4])
	var f1 := masked(1, js.slice(0, 5), m)
	f1[0] = 0x01 # no FIN
	var f2 := masked(0, js.slice(5), m)
	pa.put_data(f1)
	pa.put_data(f2)
	ok("socket_fragmented_message", pump(pa).get_string_from_ascii().contains("\"c\":6"))
	var stray := masked(0, js, m) # a continuation frame with no started message: a protocol error (1002), never read as a message
	pa.put_data(stray)
	var answer := pump(pa)
	ok("socket_stray_continuation_is_a_protocol_error", not answer.get_string_from_ascii().contains("pong") and not srv.connected(), str(answer.slice(0, 4)))
	var again := upgrade_client()
	pa = again[0]
	pa.put_data(text_frame({"t": "hello", "token": srv.token}))
	pump(pa)
	events.resize(1)
	srv.disconnect_phone()
	ok("disconnect_drops_and_renews", not srv.connected() and srv.token != tok and events.size() == 2 and events[1][0] == "out", str(events))
	ok("disconnect_old_token_dead", not srv.hello_ok({"token": tok}) and srv.code != "")
	pump(pa, 60)
	ok("disconnect_closes_the_socket", pa.get_status() != StreamPeerTCP.STATUS_CONNECTED)
	var d := upgrade_client()
	var pd: StreamPeerTCP = d[0]
	pd.put_data(text_frame({"t": "hello", "code": srv.code.to_lower()}))
	pump(pd)
	ok("socket_code_connects", srv.connected(), srv.code)
	pd.disconnect_from_host()
	pump(pd, 120)
	ok("closing_the_socket_frees_the_seat", not srv.connected() and events.size() > 0 and events[events.size() - 1][0] == "out", str(events))
	# a client that never says hello is dropped after HELLO_MS (the clock is moved back rather than waited for)
	var e := upgrade_client()
	ok("an_unsaid_hello_holds_the_seat_for_now", (e[1] as String).begins_with("HTTP/1.1 101"))
	srv._adopted = Time.get_ticks_msec() - PhoneServer.HELLO_MS - 1
	srv._seen = srv._adopted
	(e[0] as StreamPeerTCP).put_data(text_frame({"t": "ping", "c": 1})) # pings do not keep it: the hello is timed from the adoption
	pump(e[0], 60)
	var f3 := upgrade_client()
	ok("no_hello_drops_the_socket_and_frees_the_seat", (f3[1] as String).begins_with("HTTP/1.1 101"), f3[1])
	srv.stop()
	ok("stop_closes_the_listener", not srv.running())
	_slow_page()
	var ctl := PhoneControl.new()
	root.add_child(ctl)
	await process_frame # _enter_tree runs once the main loop is up
	ok("control_instance_and_seats", PhoneControl.instance == ctl and ctl.server(1).port != ctl.server(2).port and not ctl.is_on(1))
	ok("control_open_loopback_and_close", ctl.open(SEAT, "127.0.0.1") == OK and ctl.is_on(SEAT) and ctl.open(SEAT, "127.0.0.1") == OK)
	ctl.close(SEAT)
	ok("control_close", not ctl.is_on(SEAT))
	root.remove_child(ctl)
	ctl.free()
	ok("control_instance_cleared", PhoneControl.instance == null)


# A device that asks for a page file and does not read it must not stop the server (a thread reads after 3 s, so a blocking write fails
# the row instead of hanging it); what it reads later is the whole answer.
func _slow_page() -> void:
	var page := PhoneServer.new(SEAT)
	page.page_dir = OS.get_cache_dir().path_join("check-phone-big")
	DirAccess.make_dir_recursive_absolute(page.page_dir)
	var size := 24 * 1024 * 1024
	var big := PackedByteArray()
	big.resize(size)
	var f := FileAccess.open(page.page_dir.path_join("phone.js"), FileAccess.WRITE)
	f.store_buffer(big)
	f.close()
	ok("slow_page_server_starts", page.start("127.0.0.1") == OK)
	var c := StreamPeerTCP.new()
	c.connect_to_host("127.0.0.1", page.port)
	var until := Time.get_ticks_msec() + 2000
	while c.get_status() != StreamPeerTCP.STATUS_CONNECTED and Time.get_ticks_msec() < until:
		c.poll()
		OS.delay_msec(5)
	c.put_data(req("/phone.js", "127.0.0.1:%d" % page.port).to_utf8_buffer())
	var done := [false]
	var got := [0]
	var thread := Thread.new()
	thread.start(func():
		var wait := Time.get_ticks_msec() + 3000
		while not done[0] and Time.get_ticks_msec() < wait:
			OS.delay_msec(10)
		while not done[0]:
			var n := c.get_available_bytes()
			if n > 0:
				got[0] += (c.get_data(n)[1] as PackedByteArray).size()
			OS.delay_msec(1))
	var t0 := Time.get_ticks_msec()
	for i in 20:
		page.poll()
		OS.delay_msec(5)
	var took := Time.get_ticks_msec() - t0
	done[0] = true
	thread.wait_to_finish()
	ok("unread_page_never_blocks", took < 2000, "%d ms" % took)
	until = Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < until:
		page.poll()
		c.poll()
		var n := c.get_available_bytes() if c.get_status() == StreamPeerTCP.STATUS_CONNECTED else 0
		if n > 0:
			got[0] += (c.get_data(n)[1] as PackedByteArray).size()
		elif c.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			break
		else:
			OS.delay_msec(1)
	ok("page_arrives_whole", got[0] > size, "%d of more than %d" % [got[0], size])
	page.stop()
	DirAccess.remove_absolute(page.page_dir.path_join("phone.js"))


func _pad() -> void:
	var s := PhoneServer.new(SEAT)
	s.ip = "192.168.1.5"
	var host := "192.168.1.5:%d" % s.port
	var want := {"/": "text/html", "/phone.js": "text/javascript", "/pad.js": "text/javascript", "/av.js": "text/javascript", "/phone.css": "text/css", "/manifest.webmanifest": "application/manifest+json",
		"/wake.webm": "video/webm", "/apple-touch-icon.png": "image/png", "/icon-192.png": "image/png", "/icon-512.png": "image/png"}
	var bad := []
	for path in want:
		var r := s.handle(req(path, host), "192.168.1.9")
		var head := (r.bytes as PackedByteArray).slice(0, 400).get_string_from_ascii()
		if code_of(r) != 200 or not head.contains("Content-Type: " + str(want[path])):
			bad.append(path)
	ok("page_every_file_is_served_from_res_phone", bad.is_empty(), str(bad))
	var png := s.handle(req("/icon-192.png", host), "192.168.1.9").bytes as PackedByteArray
	ok("page_icon_is_a_png", png.size() > 100 and "PNG" in png.slice(0, 400).get_string_from_ascii(), str(png.size()))
	var html := FileAccess.get_file_as_string("res://phone/index.html")
	ok("page_html_loads_only_its_own_files", html.contains("/phone.js") and html.contains("manifest") and html.contains("apple-touch-icon") and not html.contains("http://") and not html.contains("https://") and not html.contains(" style=\""), html.left(80))
	ok("page_manifest_is_json_fullscreen", (JSON.parse_string(FileAccess.get_file_as_string("res://phone/manifest.webmanifest")) as Dictionary).get("display", "") in ["fullscreen", "standalone"])
	ok("page_no_secret_in_the_files", not FileAccess.get_file_as_string("res://phone/phone.js").contains(s.token))
	# a phone remembered: the welcome carries a key, the key rejoins, Disconnect forgets it
	ok("key_unknown_is_refused", not s.hello_ok({"key": "nope"}) and not s.hello_ok({"key": ""}))
	s._keys["abc"] = Time.get_ticks_msec() + 1000
	ok("key_known_rejoins", s.hello_ok({"key": "abc"}))
	s._keys["old"] = Time.get_ticks_msec() - 1
	ok("key_expires", not s.hello_ok({"key": "old"}))
	s.renew()
	ok("key_survives_a_new_qr", s.hello_ok({"key": "abc"}))
	s.disconnect_phone()
	ok("key_dies_with_disconnect", not s.hello_ok({"key": "abc"}))
	# the same phone back after its Wi-Fi dropped: the old socket was silent, so it is replaced rather than answered 503
	var srv2 := PhoneServer.new(SEAT)
	ok("start_loopback_again", srv2.start("127.0.0.1") == OK)
	srv2.page_dir = OS.get_cache_dir().path_join("check-phone-page")
	srv = srv2 # the helpers pump this one
	var a := _join(srv2)
	ok("rejoin_first_phone_in", srv2.connected())
	var b := upgrade_client()
	ok("rejoin_while_alive_is_503", (b[1] as String).begins_with("HTTP/1.1 503"))
	srv2._seen = Time.get_ticks_msec() - PhoneServer.STALE_MS - 1
	var c := upgrade_client()
	ok("rejoin_after_silence_replaces_the_dead_socket", (c[1] as String).begins_with("HTTP/1.1 101"), c[1])
	(a as StreamPeerTCP).disconnect_from_host()
	srv2.stop()
	# the seat ORs the phone's keys into its own
	var ctl := PhoneControl.new()
	root.add_child(ctl)
	await process_frame
	var ps := ctl.server(Seats.seat)
	var g := Gamepad.new()
	g.mask = 2
	ok("seat_without_phone_keeps_its_mask", g.mask == 2)
	ps._live = true
	ps._last_keys_ms = Time.get_ticks_msec()
	ps.mask = 0x09
	ok("seat_ors_the_phone_keys_in", g.mask == 0x0B and ctl.mask_of(Seats.seat) == 0x09 and ctl.mask_of(Seats.seat + 7) == 0, str(g.mask))
	ps.mask = 0x0C
	g.mask = 0
	ok("seat_phone_start_select_reach_the_menu_combo", (g.mask & 12) == 12)
	ps._last_keys_ms = Time.get_ticks_msec() - PhoneServer.RELEASE_MS - 5
	ok("seat_silent_phone_holds_nothing", g.mask == 0)
	g.free()
	root.remove_child(ctl)
	ctl.free()


func _join(server: PhoneServer) -> StreamPeerTCP:
	var a := upgrade_client()
	var p: StreamPeerTCP = a[0]
	p.put_data(text_frame({"t": "hello", "token": server.token}))
	pump(p)
	return p


func _ui() -> void:
	var ctl := PhoneControl.new()
	root.add_child(ctl)
	await process_frame
	var box := VBoxContainer.new()
	root.add_child(box)
	PhoneRow.build(box, 1, func(): pass)
	var info := box.find_child("*", true, false)
	ok("row_has_the_info_button", info != null and _has_info(box), str(box.get_child_count()))
	ok("row_has_connect_and_status", box.find_child("PhoneConnect", true, false) != null and box.find_child("PhoneStatus", true, false) != null, str(box.get_child_count()) + " " + str(PhoneControl.instance))
	var tex := QR.texture(P("http://192.168.1.5:8805/#t=") + "a".repeat(32), 4)
	ok("qr_texture_of_the_link", tex != null and tex.get_width() > 0 and tex.get_width() == tex.get_height(), str(tex))
	ctl.server(1).ip = "192.168.1.5"
	var qr := PhoneRow.qr_content(ctl.server(1))
	root.add_child(qr)
	var code := qr.find_child("PhoneCode", true, false) as Label
	ok("qr_screen_shows_image_and_code", qr.find_child("PhoneQrImage", true, false) != null and code != null and code.text.contains(ctl.server(1).code) and qr.find_child("PhoneUrl", true, false) != null)
	var src := FileAccess.get_file_as_string("res://phone_row.gd") + FileAccess.get_file_as_string("res://phone_server.gd") + FileAccess.get_file_as_string("res://phone_control.gd")
	ok("no_color_literal_or_font_size_override", not src.contains("Color(") and not src.contains("font_size") and not src.contains("add_theme_font_size"))
	root.remove_child(qr)
	qr.free()
	root.remove_child(box)
	box.free()
	root.remove_child(ctl)
	ctl.free()


# The ⓘ button of UI.info_button: a Button anywhere under the row's heading
func _has_info(n: Node) -> bool:
	var head := n.find_child("PhoneHead", true, false)
	if head == null:
		return false
	for k in head.get_children():
		if k is Button:
			return true
	return false


# The frames the server sent: [[op, payload], ...] (server frames are never masked)
func frames_of(b: PackedByteArray) -> Array:
	var out := []
	var i := 0
	while i + 2 <= b.size():
		var op := b[i] & 0x0F
		var n := b[i + 1] & 0x7F
		var o := i + 2
		if n == 126:
			n = (b[o] << 8) | b[o + 1]
			o += 2
		elif n == 127:
			n = int(b.decode_u64(o))
			o += 8
		if o + n > b.size():
			break
		out.append([op, b.slice(o, o + n)])
		i = o + n
	return out


# A GBA-like picture: flat tiles of a few colours with a moving sprite, so the compressed size is that of a real screen
func gba_image(t: int) -> Image:
	var img := Image.create(240, 160, false, Image.FORMAT_RGB8)
	var pal := [Color8(24, 80, 40), Color8(48, 136, 72), Color8(200, 184, 120), Color8(64, 96, 200), Color8(232, 232, 232)]
	for ty in 20:
		for tx in 30:
			var c: Color = pal[(tx * 7 + ty * 3 + (tx / 4) * ty) % 3]
			img.fill_rect(Rect2i(tx * 8, ty * 8, 8, 8), c)
	for y in 60: # textured scenery (grass, water, a dithered shadow): about what a real screen costs
		for x in 80:
			var h := (x * 73856093 ^ y * 19349663) & 0xFFFF
			if h % 5 < 3:
				img.set_pixel(120 + x, 90 + y % 60 if y < 55 else 100, Color8(40 + (h >> 4) % 8 * 24, 60 + (h >> 7) % 6 * 30, 80 + (h >> 9) % 4 * 50))
	img.fill_rect(Rect2i(100 + (t % 40), 60, 16, 16), pal[4])
	img.fill_rect(Rect2i(104 + (t % 40), 64, 8, 8), pal[3])
	return img


func _av() -> void:
	var s := PhoneServer.new(SEAT + 1)
	ok("av_frame_path_has_no_put_data", _frame_path_clean(), "")
	var c := PhoneControl.new()
	ok("av_seat_bus_name_and_idle", not c.sound_to_phone(7) and c.bus_of(7) == "Seat7", c.bus_of(7))
	c.free()
	s.page_dir = OS.get_cache_dir().path_join("check-phone-page")
	ok("av_start", s.start("127.0.0.1") == OK)
	var a := PackedByteArray()
	var cl := StreamPeerTCP.new()
	cl.connect_to_host("127.0.0.1", s.port)
	var until := Time.get_ticks_msec() + 80
	while Time.get_ticks_msec() < until:
		s.poll()
		cl.poll()
		OS.delay_msec(5)
	var o := "http://127.0.0.1:%d" % s.port
	cl.put_data(ws_req("127.0.0.1:%d" % s.port, o).to_utf8_buffer())
	var drain := func(ms: int) -> PackedByteArray:
		var got := PackedByteArray()
		var end := Time.get_ticks_msec() + ms
		while Time.get_ticks_msec() < end:
			s.poll()
			cl.poll()
			var n := cl.get_available_bytes()
			if n > 0:
				got.append_array(cl.get_data(n)[1])
			OS.delay_msec(2)
		return got
	drain.call(150)
	cl.put_data(text_frame({"t": "hello", "token": s.token}))
	var wel := frames_of(drain.call(200))
	var welcome := {}
	for f in wel:
		if f[0] == 1:
			var d = JSON.parse_string((f[1] as PackedByteArray).get_string_from_utf8())
			if d is Dictionary and d.get("t") == "welcome":
				welcome = d
	ok("av_welcome_has_rate_and_fps", int(welcome.get("rate", 0)) == 44100 and int(welcome.get("fps", 0)) == 60, str(welcome))
	# pictures: at most 2 in flight, then dropped
	var sent := 0
	for t in 6:
		s.input_seq = t
		if s.push_picture(gba_image(t)):
			sent += 1
	ok("av_in_flight_capped_at_2", sent == 2 and s.stats.skipped == 4, "%d %s" % [sent, str(s.stats)])
	var fr := frames_of(drain.call(200))
	var pics := fr.filter(func(f): return f[0] == 2 and f[1][0] == 1)
	ok("av_two_binary_pictures_arrive", pics.size() == 2, str(pics.size()))
	var p: PackedByteArray = pics[0][1]
	var raw := p.slice(8).decompress(240 * 160 * 3, FileAccess.COMPRESSION_DEFLATE)
	ok("av_picture_header_and_roundtrip", p[1] == 1 and p.decode_u16(2) == 0 and p.decode_u32(4) == 0 and raw == gba_image(0).get_data() and p[8] == 0x78 and p[9] == 0x9c, "%d" % raw.size())
	# an ack frees slots; an ack covers older frames
	var ack := PackedByteArray([2, 1, 0, 0, 0])
	cl.put_data(masked(2, ack, PackedByteArray([5, 6, 7, 8])))
	drain.call(100)
	ok("av_ack_covers_older_frames", s._unacked.is_empty(), str(s._unacked))
	# an unchanged picture with the same keys is not sent again
	s.input_seq = 9
	var first := s.push_picture(gba_image(9))
	ack = PackedByteArray([2, 2, 0, 0, 0])
	cl.put_data(masked(2, ack, PackedByteArray([5, 6, 7, 8])))
	drain.call(100)
	var again := s.push_picture(gba_image(9))
	ok("av_unchanged_picture_not_resent", first and not again and s.stats.same == 1, str(s.stats))
	# bytes per frame and the time the frame path takes
	var before_b: int = s.stats.bytes
	var before_n: int = s.stats.sent
	var mx := 0
	var total_us := 0
	var snd := PackedVector2Array()
	snd.resize(735)
	for i in 735:
		snd[i] = Vector2(sin(i * 0.1) * 0.5, cos(i * 0.1) * 0.5)
	var ack_no := 3
	for t in 60:
		s.input_seq = 100 + t
		var t0 := Time.get_ticks_usec()
		var img := gba_image(10 + t)
		var t1 := Time.get_ticks_usec()
		var q := s.push_picture(img)
		s.push_sound(snd)
		total_us += Time.get_ticks_usec() - t1
		if q:
			mx = maxi(mx, 1)
		cl.put_data(masked(2, PackedByteArray([2, s._frame_no & 0xFF, (s._frame_no >> 8) & 0xFF, 0, 0]), PackedByteArray([5, 6, 7, 8])))
		drain.call(12)
	var nsent: int = s.stats.sent - before_n
	var avg: float = float(s.stats.bytes - before_b) / maxf(nsent, 1)
	print("PHONE info frames=%d avg_bytes=%.0f frame_path_ms_avg=%.2f picture_ms_max=%.2f" % [nsent, avg, total_us / 60000.0, float(s.stats.ms_max)])
	ok("av_bytes_per_frame_under_ph0_budget", nsent >= 40 and avg < 8200.0, "%d frames avg %.0f" % [nsent, avg])
	ok("av_frame_loop_budget", total_us / 60000.0 < 8.0, "%.2f ms per frame (picture + 735 samples)" % [total_us / 60000.0])
	ok("av_sound_chunks_s16", s.stats.audio_bytes >= 60 * (1 + 735 * 4) * 0.5, str(s.stats.audio_bytes))
	# 30 fps: every second frame
	cl.put_data(text_frame({"t": "cfg", "fps": 30}))
	drain.call(100)
	ok("av_cfg_30_fps", s.fps == 30, str(s.fps))
	cl.put_data(text_frame({"t": "cfg", "fps": 17}))
	drain.call(100)
	ok("av_cfg_refuses_other_rates", s.fps == 30, str(s.fps))
	var n30 := 0
	for t in 20:
		s.input_seq = 500 + t
		if s.push_picture(gba_image(200 + t)):
			n30 += 1
		cl.put_data(masked(2, PackedByteArray([2, s._frame_no & 0xFF, (s._frame_no >> 8) & 0xFF, 0, 0]), PackedByteArray([5, 6, 7, 8])))
		drain.call(10)
	ok("av_30_fps_sends_half", n30 == 10, str(n30))
	# the page unlocked sound: the seat's bus is muted on this computer
	cl.put_data(text_frame({"t": "audio", "on": true}))
	drain.call(100)
	ok("av_audio_on_sets_sound_to_phone", s.sound_on, "")
	cl.put_data(text_frame({"t": "stats", "shown": 5, "skipped": 1, "underruns": 0, "dropped": 0, "latency_ms": 12.5}))
	drain.call(100)
	ok("av_page_stats_kept", int(s.page_stats.get("shown", -1)) == 5, str(s.page_stats))
	# a stalled link: nothing is queued without bound
	var queued := 0
	for t in 400:
		s.input_seq = 900 + t
		s.push_picture(gba_image(300 + t))
		s.push_sound(snd)
		queued = maxi(queued, s._out.size())
	ok("av_stalled_link_keeps_out_buffer_bounded", queued < PhoneServer.AUDIO_CAP + 40000, str(queued))
	var ctl := PhoneControl.new()
	root.add_child(ctl)
	await process_frame
	var srv2 := ctl.server(3)
	srv2.sound_on = false
	ok("av_not_muted_without_phone", not ctl.sound_to_phone(3), "")
	root.remove_child(ctl)
	ctl.free()
	cl.disconnect_from_host()
	s.stop()


func _frame_path_clean() -> bool:
	var src := FileAccess.get_file_as_string("res://phone_server.gd")
	var a := src.find("# FRAME PATH BEGIN")
	var b := src.find("# FRAME PATH END")
	if a < 0 or b < a:
		return false
	return not src.substr(a, b - a).contains("put_data(")


# The browser test's host (portal/phone_av_browser.test.mjs): the real page served by a real PhoneServer, one synthetic picture and one chunk
# of sound per 1/60 s, until the time is up or the page has been gone for a while. Prints the address for the test to open.
func _serve(seconds: float) -> void:
	var s := PhoneServer.new(SEAT + 2)
	if s.start("127.0.0.1") != OK:
		print("PHONE serve failed")
		quit(1)
		return
	print("PHONE serve url=http://127.0.0.1:%d/#t=%s" % [s.port, s.token])
	var snd := PackedVector2Array()
	snd.resize(735)
	var t := 0
	var phase := 0.0
	var end := Time.get_ticks_msec() + int(seconds * 1000.0)
	var next := Time.get_ticks_msec()
	var last_report := 0
	while Time.get_ticks_msec() < end:
		s.poll()
		var now := Time.get_ticks_msec()
		if now >= next:
			next += 16 # 60 per second, caught up in a burst after a stall
			if next < now - 100:
				next = now
			if s.connected():
				for i in 735:
					snd[i] = Vector2(sin(phase) * 0.4, sin(phase) * 0.4)
					phase += TAU * 440.0 / 44100.0
				if s.push_picture(gba_image(t)):
					pass
				s.push_sound(snd)
				t += 1
		if now - last_report >= 1000:
			last_report = now
			print("PHONE serve stats %s page=%s fps=%d sound=%s" % [JSON.stringify(s.stats), JSON.stringify(s.page_stats), s.fps, str(s.sound_on)])
		OS.delay_msec(2)
	s.stop()
	quit(0)
