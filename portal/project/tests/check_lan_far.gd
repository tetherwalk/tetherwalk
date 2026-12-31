# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Portal := preload("res://portal.gd")
const LocalGame := preload("res://local_game.gd")
const InviteLink := preload("res://invite_link.gd")
const Lang := preload("res://lang.gd")
const Lan := preload("res://tests/check_lan_join.gd")

const HOME := {"name": "wlan0", "addresses": ["192.168.0.27"]}
const VPN := {"name": "tailscale0", "addresses": ["100.90.1.2"]}
const PAIR := "0a1b2c3d"
const QR := preload("res://qr.gd")
const LanFind := preload("res://lan_find.gd")
const NEW_CODE := "A new game, or reopening the app, makes a new code"

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("LANFAR %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	Lang.set_code("en")
	await _run()
	print("LANFAR done failed=%d" % failed)
	quit(failed)


func _run() -> void:
	await tcp_answer()
	await udp_blocked()
	await udp_blocked_local_page()
	await wrong_code()
	await refused()
	await older_app()
	await silent()
	await slow_line()
	await code_alone()
	await pasted_link()
	await ipv6_join()
	await continue_udp_blocked()
	await continue_new_address()
	await continue_slow_line()
	await newcomer_pastes()
	await newcomer_old_code()
	await newcomer_network()


func pump(hosts: Array, until: Callable, ms := 9000) -> bool:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		for h in hosts:
			h.poll()
		if until.call():
			return true
		await process_frame
	return until.call()


# A UDP port with no beacon behind it: what a firewall that drops discovery looks like to the joiner
func deaf_port() -> int:
	var u := PacketPeerUDP.new()
	u.bind(0, "127.0.0.1")
	var p := u.get_local_port()
	u.close()
	return p


func a_host(at := "127.0.0.1") -> Lan.Host:
	var host := Lan.Host.new("127.0.0.1", at)
	await pump([host], func(): return host.game.room != "")
	host.beacon.lookup = func(code: String) -> Dictionary:
		return {"key": host.relay.room_key(code), "name": "Ana", "game": ""} if code == host.game.room else {}
	host.beacon.pair_lookup = func(pair: String) -> Dictionary:
		return {"room": host.game.room, "key": host.relay.room_key(host.game.room), "name": "Ana", "game": ""} if pair == PAIR else {}
	return host


func joiner(host: Lan.Host, udp: int, join_only := true) -> LocalGame:
	var s := LocalGame.new()
	s.poll_s = 0.1
	s.reach_timeout_ms = 1500
	s.find_limit_s = 6.0
	s.far_limit_s = 7.0
	s.join_only = join_only
	s.join_port = host.relay.port()
	s.find_port = udp
	s.find_to = PackedStringArray(["127.0.0.1"])
	s.setup(func(): return "", func(_i): pass, "", null)
	root.add_child(s)
	return s


func drop(s: Node, host: Lan.Host) -> void:
	s.queue_free()
	if host != null:
		host.stop()
	await process_frame


# One line over TCP and what came back before the relay closed: {closed, reply}
func ask(host: Lan.Host, line: String) -> Dictionary:
	var peer := StreamPeerTCP.new()
	peer.connect_to_host("127.0.0.1", host.relay.port())
	var got := {"closed": false, "reply": "", "sent": false}
	await pump([host], func():
		peer.poll()
		var st := peer.get_status()
		if st == StreamPeerTCP.STATUS_CONNECTED:
			if not got.sent:
				got.sent = true
				peer.put_data((line + "\n").to_utf8_buffer())
			if peer.get_available_bytes() > 0:
				got.reply += peer.get_utf8_string(peer.get_available_bytes())
		elif st != StreamPeerTCP.STATUS_CONNECTING:
			got.closed = true
		return got.closed, 3000)
	return got


func tcp_answer() -> void:
	var host: Lan.Host = await a_host()
	var r := await ask(host, JSON.stringify({"t": "find", "room": host.game.room}))
	var j: Variant = JSON.parse_string(str(r.reply).strip_edges()) if r.reply != "" else null
	ok("tcp_right_code_answered", j is Dictionary and j.get("t") == "here" and j.get("key") == host.relay.room_key(host.game.room), str(r))
	ok("tcp_answer_closes_the_line", r.closed, str(r))
	r = await ask(host, '{"t":"find"}')
	ok("tcp_bare_find_gets_nothing", r.reply == "" and r.closed, str(r))
	for i in 4:
		r = await ask(host, '{"t":"find","room":"ZZZZ"}')
		ok("tcp_wrong_code_gets_nothing_%d" % i, r.reply == "" and r.closed, str(r))
	r = await ask(host, JSON.stringify({"t": "find", "room": host.game.room}))
	ok("tcp_guesser_backs_off", r.reply == "" and r.closed, str(r))
	r = await ask(host, JSON.stringify({"t": "find", "room": "ZZZZ"}) + "\n" + JSON.stringify({"t": "find", "pair": PAIR}))
	ok("tcp_one_question_a_line", r.reply == "" and r.closed, str(r))
	host.stop()
	await process_frame


# The player opens "Playing from another home?" and types the host's address
func far(s: LocalGame, addr: String) -> void:
	(s.find_child("far_box", true, false) as Control).show()
	s.far_edit.text = addr


func udp_blocked() -> void:
	var host: Lan.Host = await a_host()
	var s := joiner(host, deaf_port())
	await process_frame
	far(s, "127.0.0.1:%d" % host.relay.port())
	s.room_edit.text = host.game.room
	s._join_typed()
	ok("udp_blocked_join_by_code", await pump([host], func(): return s.host_ready), "%s | %s" % [s.wait_title.text, s.wait_note.text])
	await drop(s, host)


func udp_blocked_local_page() -> void:
	var host: Lan.Host = await a_host()
	host.relay.loopback_is_local = false # the joiner is another device: it needs the room's secret
	host.game.drop() # the game's own seat is loopback too; the room stays
	var s := joiner(host, deaf_port(), false)
	await process_frame
	s.server_edit.text = "127.0.0.1:%d" % host.relay.port()
	s.room_edit.text = host.game.room
	s._join_typed()
	ok("local_page_gets_the_secret", await pump([host], func(): return str(s._look_host.get("key", "")) == host.relay.room_key(host.game.room)), str(s._look_host))
	await drop(s, host)


func wrong_code() -> void:
	var host: Lan.Host = await a_host()
	var s := joiner(host, deaf_port())
	await process_frame
	far(s, "127.0.0.1:%d" % host.relay.port())
	s.room_edit.text = "ZZZZ"
	s._join_typed()
	ok("wrong_code_is_said", await pump([host], func(): return s.fail.text().contains("not with this code")), s.fail.text())
	await drop(s, host)


func refused() -> void:
	var host: Lan.Host = await a_host()
	var s := joiner(host, deaf_port())
	await process_frame
	far(s, "127.0.0.1:%d" % deaf_port()) # nothing listens: the device answers, no game is open
	s.room_edit.text = "ABCD"
	s._join_typed()
	ok("no_game_open_is_said", await pump([host], func(): return s.wait_title.text.contains("No game is open")), s.fail.text())
	await drop(s, host)


# The partner still has the published 0.1.0-alpha.1, whose relay knows no `find`: it answers this and keeps the line open
func older_app() -> void:
	var host: Lan.Host = await a_host()
	var s := joiner(host, deaf_port())
	var old := TCPServer.new()
	old.listen(0, "127.0.0.1")
	var lines: Array[StreamPeerTCP] = []
	await process_frame
	far(s, "127.0.0.1:%d" % old.get_local_port())
	s.room_edit.text = "ABCD"
	s._join_typed()
	ok("an_older_app_is_said", await pump([host], func():
		if old.is_connection_available():
			lines.append(old.take_connection())
			lines[-1].put_data('{"t":"error","code":"not_in_room","msg":"join a room first"}\n'.to_utf8_buffer())
		return s.wait_title.text.contains("older version"), 12000), s.fail.text())
	old.stop()
	await drop(s, host)


func silent() -> void:
	# NetBird shares Tailscale's range: the sentence names the one this device runs
	var line := str(Portal.far_fail("100.92.0.9", "silent", [HOME, {"name": "wt0", "addresses": ["100.92.0.1"]}]))
	ok("silent_names_netbird", line.contains("NetBird") and not line.contains("Tailscale"), line)
	var host: Lan.Host = await a_host()
	var s := joiner(host, deaf_port())
	s.ifaces_of = func() -> Array: return [HOME, VPN]
	await process_frame
	far(s, "100.64.0.9")
	s.room_edit.text = "ABCD"
	s._join_typed()
	ok("silent_names_the_program", await pump([host], func(): return s.wait_title.text.begins_with("No answer from 100.64.0.9") and s.fail.text().contains("Tailscale") and s.fail.text().contains("Private and Public"), 10000), s.fail.text())
	s._cancel_wait()
	s.ifaces_of = func() -> Array: return [HOME]
	far(s, "100.64.0.9")
	s._join_typed()
	ok("no_virtual_network_here_is_said", await pump([host], func(): return s.fail.text().begins_with("Turn on Tailscale on this device"), 10000), s.fail.text())
	await drop(s, host)


# A long line: opening the connection takes 2 of the ask's 3 seconds and the answer 1.5 s more (a relayed virtual network on mobile
# data). Each half is in time, so the host is found. The slow opening is made by dating the attempt 2 s back.
func slow_line() -> void:
	var server := TCPServer.new()
	server.listen(0, "127.0.0.1")
	var port := server.get_local_port()
	var find := LanFind.new(deaf_port(), port, PackedStringArray(), "ABCD")
	find.direct = "127.0.0.1"
	find._tcp_next = 0
	find.poll()
	find._tcp_since -= 2000
	var seen := {"peer": null, "asked": 0}
	await pump([], func():
		if seen.peer == null and server.is_connection_available():
			seen.peer = server.take_connection()
		var peer: StreamPeerTCP = seen.peer
		if peer != null and peer.poll() == OK and peer.get_available_bytes() > 0:
			peer.get_utf8_string(peer.get_available_bytes())
			seen.asked = Time.get_ticks_msec()
		if peer != null and seen.asked > 0 and Time.get_ticks_msec() - int(seen.asked) > 1500:
			peer.put_data((JSON.stringify({"t": "here", "port": port, "room": "ABCD"}) + "\n").to_utf8_buffer())
			seen.asked = -1
		find.poll()
		return find.found != "", 4500)
	ok("slow_line_still_found", find.found == "127.0.0.1", "%s %s" % [find.found, find.tcp_state])
	find.close()
	server.stop()


# A code alone that nobody answers: only a device on a virtual network is told to ask for the address
func code_alone() -> void:
	for on in [true, false]:
		var host: Lan.Host = await a_host()
		var s := joiner(host, deaf_port())
		s.find_limit_s = 0.5
		s.ifaces_of = func() -> Array: return [HOME, VPN] if on else [HOME]
		await process_frame
		s.room_edit.text = "ABCD"
		s._join_typed()
		var ended := await pump([host], func(): return s.wait_title.text.contains("No game with the code"))
		ok("code_alone_%s" % ("names_the_network" if on else "says_nothing_more"), ended and s.fail.text().contains("Playing over Tailscale?") == on and s.fail.text().contains("same Wi-Fi"), s.fail.text())
		await drop(s, host)


func pasted_link() -> void:
	var host: Lan.Host = await a_host()
	var link := InviteLink.make_far("127.0.0.1:%d" % host.relay.port(), host.game.room, "")
	ok("far_link_made", link.begins_with(InviteLink.WEB_PREFIX), link)
	ok("far_link_read", InviteLink.parse_far(link) == {"addr": "127.0.0.1:%d" % host.relay.port(), "room": host.game.room}, str(InviteLink.parse_far(link)))
	ok("far_link_is_not_an_online_room", InviteLink.parse(link).has("error"), str(InviteLink.parse(link)))
	ok("far_link_hostile", InviteLink.parse_far(InviteLink.WEB_PREFIX + "v=1&r=ABCD&a=a)os.exit(").is_empty() and InviteLink.make_far("x\"y", "ABCD", "").is_empty())
	var s := joiner(host, deaf_port())
	await process_frame
	s.room_edit.text = link
	s._room_edited()
	ok("pasted_link_fills_both", s.room_edit.text == host.game.room and s.far_edit.text == "127.0.0.1:%d" % host.relay.port() and (s.find_child("far_box", true, false) as Control).visible, "%s / %s" % [s.room_edit.text, s.far_edit.text])
	s._join_typed()
	ok("pasted_link_joins", await pump([host], func(): return s.host_ready), s.wait_note.text)
	await drop(s, host)


# What a newcomer pastes: the link with the words of a message around it, or in the address field, or what a phone's camera read off the QR
func newcomer_pastes() -> void:
	var host: Lan.Host = await a_host()
	var addr := "127.0.0.1:%d" % host.relay.port()
	var said := "Here it is: %s. See you!" % InviteLink.make_far(addr, host.game.room, "")
	var qr := QR.join_text({"ssid": "", "server": "100.90.1.7:7777", "room": "ABCD", "key": "K", "pair": PAIR, "name": "Ana"})
	for c: Array in [["link_with_words", "room_edit", said, addr, host.game.room], ["link_in_the_address_field", "far_edit", said, addr, host.game.room],
			["qr_text_from_the_camera", "room_edit", qr, "100.90.1.7:7777", "ABCD"]]:
		var s := joiner(host, deaf_port())
		await process_frame
		var edit: LineEdit = s.get(c[1])
		edit.text = c[2]
		edit.text_changed.emit(edit.text)
		ok(str(c[0]), s.room_edit.text == c[4] and s.far_edit.text == c[3] and (s.find_child("far_box", true, false) as Control).visible, "%s / %s" % [s.room_edit.text, s.far_edit.text])
		s.queue_free()
		await process_frame
	var cont := _continuer(host, "100.64.0.9:%d" % host.relay.port())
	var field := func() -> LineEdit: return cont.find_child("new_address", true, false) as LineEdit
	await pump([host], func(): return field.call() != null and field.call().is_visible_in_tree(), 10000)
	field.call().text = said
	field.call().text_submitted.emit(said)
	ok("continue_takes_the_pasted_link", await pump([host], func(): return cont.host_ready), "%s | %s" % [cont.wait_title.text, cont.wait_note.text])
	await drop(cont, host)


# What the page says when it fails: the title, the line under it and the numbered steps in its place
func told(s: Control) -> String:
	var out: String = s.wait_title.text
	if s.wait_note.visible:
		out += " | " + s.wait_note.text
	if s.fail.visible:
		for row in s.fail._list.get_children():
			out += " | " + (row.get_child(1) as Label).text
	return out


# The code of an earlier game: every way it fails says that codes change
func newcomer_old_code() -> void:
	var host: Lan.Host = await a_host()
	var s := joiner(host, deaf_port()) # at the typed address: the code is not accepted
	s.ifaces_of = func() -> Array: return [HOME]
	await process_frame
	(s.find_child("far_box", true, false) as Control).show() # a folded box is not in use
	s.far_edit.text = "127.0.0.1:%d" % host.relay.port()
	s.room_edit.text = "ZZZZ"
	s._join_typed()
	var ended := await pump([host], func(): return s.fail.text().contains("not with this code"))
	ok("far_old_code_says_codes_change", ended and s.fail.text().contains(NEW_CODE), s.fail.text())
	s._cancel_wait()
	s.far_edit.text = ""
	s.find_limit_s = 0.5
	s._join_typed() # on the same Wi-Fi: nobody holds it
	ended = await pump([host], func(): return s.wait_title.text.contains("No game with the code"))
	ok("wifi_old_code_says_codes_change", ended and s.fail.text().contains("it may have changed"), s.fail.text())
	ok("no_network_here_points_to_the_other_home", s.homes_hint.visible and s.fail.text().contains("Windows Firewall"), s.fail.text())
	s._cancel_wait()
	s.wait_limit_s = 1.0
	s.join_only = false # the Local game page: the old room is still there, with nobody playing in it
	s._join("127.0.0.1:%d" % host.relay.port(), "ZZZZ")
	ended = await pump([host], func(): return s.wait_title.text.contains("not in the game yet"))
	ok("waiting_on_a_typed_code_says_codes_change", ended and s.fail.text().contains(NEW_CODE), "%s | %s" % [s.wait_title.text, s.fail.text()])
	await drop(s, host)


# Another VPN instead of the program, or another network of the same program
func newcomer_network() -> void:
	var host: Lan.Host = await a_host()
	var s := joiner(host, deaf_port())
	s.ifaces_of = func() -> Array: return [HOME, {"name": "tun0", "addresses": ["10.8.0.2"]}]
	await process_frame
	(s.find_child("far_box", true, false) as Control).show() # a folded box is not in use
	s.far_edit.text = "100.64.0.9"
	s.room_edit.text = "ABCD"
	s._join_typed()
	var ended := await pump([host], func(): return s.wait_title.text == "This device is not on the virtual network", 10000)
	ok("another_vpn_is_not_the_network", ended and s.fail.text().contains("Turn off any other VPN"), "%s | %s" % [s.wait_title.text, s.fail.text()])
	s._cancel_wait()
	s.ifaces_of = func() -> Array: return [HOME, VPN]
	s._join_typed()
	ended = await pump([host], func(): return s.wait_title.text.begins_with("No answer"), 10000)
	ok("no_answer_asks_about_the_same_network", ended and s.fail.text().contains("same network"), s.fail.text())
	await drop(s, host)


func _continuer(host: Lan.Host, addr: String) -> LocalGame:
	var s := LocalGame.new()
	s.poll_s = 0.1
	s.reach_timeout_ms = 1500
	s.find_limit_s = 6.0
	s.join_port = host.relay.port()
	s.find_port = deaf_port()
	s.find_to = PackedStringArray()
	s.ifaces_of = func() -> Array: return [HOME, VPN]
	s.join_only = true
	s.continue_guest = true
	s.continue_plan = {"pair": PAIR, "partner": "Ana", "addr": addr, "game": ""}
	s.setup(func(): return "", func(_i): pass, "", null)
	root.add_child(s)
	return s


# A virtual network that has only IPv6: the relay takes it, the UDP asks (IPv4) do not, and the question goes over TCP
func ipv6_join() -> void:
	var host: Lan.Host = await a_host("::1")
	var addr := "[::1]:%d" % host.relay.port()
	ok("ipv6_host_has_its_room", host.game.room != "")
	var s := joiner(host, deaf_port())
	await process_frame
	s.room_edit.text = InviteLink.make_far(addr, host.game.room, "")
	s._room_edited()
	ok("ipv6_link_fills_both", s.room_edit.text == host.game.room and s.far_edit.text == addr, "%s / %s" % [s.room_edit.text, s.far_edit.text])
	s._join_typed()
	ok("ipv6_joins", await pump([host], func(): return s.host_ready), "%s | %s" % [s.wait_title.text, told(s)])
	await drop(s, host)


func continue_udp_blocked() -> void:
	var host: Lan.Host = await a_host()
	var s := _continuer(host, "127.0.0.1:%d" % host.relay.port())
	s.continue_plan.addr = "127.0.0.1:%d" % host.relay.port()
	ok("continue_udp_blocked_finds_the_host", await pump([host], func(): return s.host_ready), "%s | %s" % [s.wait_title.text, told(s)])
	await drop(s, host)


func continue_new_address() -> void:
	var host: Lan.Host = await a_host()
	var s := _continuer(host, "100.64.0.9:%d" % host.relay.port())
	var field := func() -> LineEdit: return s.find_child("new_address", true, false) as LineEdit
	ok("continue_asks_for_the_new_address", await pump([host], func(): return field.call() != null and field.call().is_visible_in_tree(), 10000) and s.fail.text().contains("address has changed"), s.fail.text())
	if field.call() != null:
		await process_frame
		await process_frame
		var row: Control = s.wait_box.find_child("address_row", true, false)
		var below_note: bool = row.get_global_rect().position.y >= s.fail.get_global_rect().end.y
		var above_retry: bool = row.get_global_rect().end.y <= s.look_again.get_global_rect().position.y
		ok("continue_address_under_the_note_over_the_retry", below_note and above_retry, "row %s note %s retry %s" % [row.get_global_rect(), s.fail.get_global_rect(), s.look_again.get_global_rect()])
		field.call().text = "127.0.0.1:%d" % host.relay.port()
		field.call().text_submitted.emit(field.call().text)
		ok("continue_at_the_new_address", await pump([host], func(): return s.host_ready), "%s | %s" % [s.wait_title.text, told(s)])
	await drop(s, host)


# Continue over a long line: the direct ask starts 3 s into the search and its answer comes 2 s later, past the 4 s this search lasts
# here. A question already out on an open line is waited for. An address nobody answers is given up no later than before.
func continue_slow_line() -> void:
	var host: Lan.Host = await a_host()
	var server := TCPServer.new()
	server.listen(0, "127.0.0.1")
	var s := _continuer(host, "127.0.0.1:%d" % server.get_local_port())
	s.find_limit_s = 4.0
	var seen := {"peer": null, "asked": 0}
	var found := await pump([host], func():
		if seen.peer == null and server.is_connection_available():
			seen.peer = server.take_connection()
		var peer: StreamPeerTCP = seen.peer
		if peer != null and peer.poll() == OK and peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			if peer.get_available_bytes() > 0:
				peer.get_utf8_string(peer.get_available_bytes())
				seen.asked = Time.get_ticks_msec()
			if seen.asked > 0 and Time.get_ticks_msec() - int(seen.asked) > 2000:
				peer.put_data((JSON.stringify({"t": "here", "port": host.relay.port(), "pair": PAIR, "room": host.game.room,
					"key": host.relay.room_key(host.game.room)}) + "\n").to_utf8_buffer())
				seen.asked = -1
		return s.host_ready)
	ok("continue_slow_line_finds_the_host", found, "%s | %s" % [s.wait_title.text, told(s)])
	await drop(s, null)
	server.stop()
	s = _continuer(host, "100.64.0.9:%d" % host.relay.port()) # nobody there at all
	s.find_limit_s = 4.0
	var from := Time.get_ticks_msec()
	ok("continue_nobody_is_given_up_in_time", await pump([host], func(): return s.look_again.visible, 6000) and Time.get_ticks_msec() - from < 4600, str(Time.get_ticks_msec() - from))
	await drop(s, host)
