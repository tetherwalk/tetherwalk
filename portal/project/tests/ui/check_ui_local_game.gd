# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "local_game" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): the Local game: join, pairing, scan, the solo start and the performance screen.
# Prints "UI name=ok|FAIL detail" and "UI done failed=N". COOP_PORTAL_CFG must point to a scratch cfg: the checks write settings.
extends "res://tests/ui/ui_base.gd"

const LanFind := preload("res://lan_find.gd")

const LanBeacon := preload("res://lan_beacon.gd")

const NewGame := preload("res://new_game.gd")

const SlotStore := preload("res://slot_store.gd")

const STAY := "Leave this screen open: with another app in front, your partner cannot find the game."

# A phone's host page says to leave it open, and the line pushes neither the QR nor Start the game off: each page is measured without it
# (a computer) and with it, in English and in the language where it is longest, upright and lying down
func host_told_to_stay() -> void:
	var before := root.size
	var forced := UIScale.handheld_forced
	var factor := root.content_scale_factor
	UIScale.handheld_forced = 1
	var code_before := Lang.code
	var longest := "en"
	var length := STAY.length()
	for code: String in Lang.CODES:
		var said := str(Lang.load_table(code).get(STAY, ""))
		if said.length() > length:
			longest = code
			length = said.length()
	var home := {"name": "wlan0", "addresses": ["192.168.0.27"]}
	var vpn := {"name": "tailscale0", "addresses": ["100.90.1.2"]}
	for code: String in ["en", longest]:
		Lang.set_code(code)
		for view: Vector2i in [Vector2i(360, 640), Vector2i(640, 360)]:
			for new_game: bool in [false, true]:
				for nets: Array in [[home], [home, vpn]]:
					var tag := "%s_%dx%d_%s_%d_networks" % [code, view.x, view.y, "new_game" if new_game else "local", nets.size()]
					var seen := []
					for phone: bool in [false, true]:
						root.size = view * 3
						UIScale.apply(root, Vector2(root.size), 3.0)
						var s := LocalGame.new()
						s.net_file = "user://check_ui_stay_net.cfg"
						s.theme = UITheme.build()
						s.on_phone = phone
						if new_game:
							s.host_only = true
							s.host_info = {"game": "f3ae088181bf583e55daf962a92bb46f4f1d07b7", "name": "Bea"}
							s.reserve_room = func() -> String: return "ROOM42"
							s.release_room = func(_c: String): pass
						s.setup(func(): return "", func(_i): pass, "", FakePlugin.new())
						s._host.ifaces = func() -> Array: return nets
						root.add_child(s)
						await process_frame
						s._on_hotspot_started("AndroidShare_4821", "not-a-secret")
						for i in 8:
							await process_frame
						var qr: Control = s.host_box.find_children("*", "TextureRect", true, false)[0]
						var start := button(s.host_box, Lang.t("Start the game"))
						var line := s.find_child("host_stay", true, false) as Label
						var inside := func(c: Control) -> bool: return c != null and s.get_global_rect().encloses(c.get_global_rect())
						seen.append([inside.call(qr), inside.call(start)])
						if not phone:
							ok("stay_line_not_on_a_computer_" + tag, line == null)
						else:
							ok("stay_line_said_" + tag, line != null and line.text == Lang.t(STAY) and line.is_visible_in_tree()
								and line.get_global_rect().position.y >= start.get_global_rect().end.y - 1.0,
								"line %s button %s" % [line.get_global_rect() if line != null else Rect2(), start.get_global_rect()])
							if nets.size() == 1 and (new_game or view.y > view.x): # elsewhere the choice or the QR fills the first screen
								ok("stay_line_in_view_" + tag, inside.call(line), "line %s view %s" % [line.get_global_rect() if line != null else Rect2(), s.get_global_rect()])
							ok("stay_line_pushes_nothing_" + tag, (seen[1][0] or not seen[0][0]) and (seen[1][1] or not seen[0][1]), "[qr, start] without %s with %s" % [seen[0], seen[1]])
						s.queue_free()
						await process_frame
	Lang.set_code(code_before)
	UIScale.handheld_forced = forced
	root.size = before
	root.content_scale_factor = factor

func local_logic() -> void:
	# the QR: this matrix is pinned by hash (the first version of this text was decoded by zxing-cpp); any change to the encoder shows here
	var wifi := QR.wifi_text("AndroidShare_4821", "not-a-secret")
	ok("qr_wifi_text", wifi == "WIFI:T:WPA;S:AndroidShare_4821;P:not-a-secret;;", wifi)
	var odd := QR.wifi_text('a;b,c:d"e\\f', "") # each of \ ; , : " gets a backslash
	ok("qr_wifi_escapes", odd == 'WIFI:T:nopass;S:a\\;b\\,c\\:d\\"e\\\\f;;', odd)
	ok("qr_matrix", str(QR.encode(wifi)).sha256_text() == "8eb636d41ae86c995310d3edb0b74dab0ede08e4b52df65b20a77d41d4e9c885")
	ok("qr_sizes", QR.encode("hi").size() == 21 and QR.encode("z".repeat(213)).size() == 57 and QR.encode("z".repeat(214)).is_empty())
	var img := QR.image(wifi, 2)
	ok("qr_image", img != null and img.get_width() == (33 + 8) * 2 and img.get_pixel(0, 0) == Color.WHITE and img.get_pixel(8, 8) == Color.BLACK)
	# the help text follows the device
	ok("help_android", Portal.local_help("Android").begins_with("You create the game"))
	ok("help_iphone", Portal.local_help("iOS").contains("Multipeer") and Portal.local_help("iOS").contains("Camera"))
	ok("help_pc", Portal.local_help("Windows").contains("Same Wi-Fi") and not Portal.local_help("Windows").contains("Laptop") and Portal.local_help("Windows").length() < 90)
	# UI3c: "this device" instead of "this phone"; the other devices' lines sit behind the fold, and a PC shows them as its help
	ok("help_android_says_this_device", Portal.local_help("Android").contains("This device") and not Portal.local_help("Android").contains("This phone"))
	ok("help_more_android_has_laptop_and_desktop", Portal.local_help_more("Android").contains("Laptop") and Portal.local_help_more("Android").contains("Desktop PC"))
	ok("help_more_iphone_has_windows", Portal.local_help_more("iOS").contains("Windows") and not Portal.local_help("iOS").contains("Windows"))
	ok("help_more_pc_has_the_rest", Portal.local_help_more("Windows").contains("Laptop") and Portal.local_help_more("Windows").contains("Desktop PC") and Portal.local_help_more("Windows").contains("two homes"))
	ok("help_two_homes_in_sight_on_phones_only", Portal.local_help_two_homes("Android").contains("two homes") and Portal.local_help_two_homes("iOS") != "" and Portal.local_help_two_homes("Windows") == "")
	# Android copies the client out of the package: the same copy, here from the repository's lua/ to a scratch folder
	var lua := ProjectSettings.globalize_path("res://").path_join("../../lua").simplify_path()
	var main_lua := Portal.install_lua(lua, "user://check_lua")
	ok("install_lua", FileAccess.file_exists(main_lua) and FileAccess.file_exists("user://check_lua/lib/coop.lua") and FileAccess.get_file_as_bytes(main_lua) == FileAccess.get_file_as_bytes(lua.path_join("coop_main.lua")))
	ok("lan_addresses", Portal.lan_addresses().size() >= 0)
	# scan to join: the scanned Wi-Fi text read back (the reverse of wifi_text)
	var w := QR.wifi_parse(wifi)
	ok("wifi_parse", w == {"ssid": "AndroidShare_4821", "password": "not-a-secret", "security": "wpa2"}, str(w))
	w = QR.wifi_parse(odd)
	ok("wifi_parse_escapes_open", w == {"ssid": 'a;b,c:d"e\\f', "password": "", "security": "open"}, str(w))
	w = QR.wifi_parse(QR.wifi_text("we;ird", 'p:w;d"x\\'))
	ok("wifi_parse_roundtrip", w.get("ssid") == "we;ird" and w.get("password") == 'p:w;d"x\\', str(w))
	w = QR.wifi_parse("WIFI:S:Cafe Net;T:WPA2;P:hunter22;H:true;X:ignored;;")
	ok("wifi_parse_order_and_unknown_fields", w == {"ssid": "Cafe Net", "password": "hunter22", "security": "wpa2"}, str(w))
	w = QR.wifi_parse("wifi:T:SAE;S:Home;P:pw;;")
	ok("wifi_parse_wpa3_and_case", w == {"ssid": "Home", "password": "pw", "security": "wpa3"}, str(w))
	ok("wifi_parse_missing_final_semicolons", QR.wifi_parse("WIFI:T:WPA;S:x;P:y").get("ssid") == "x")
	ok("wifi_parse_rejects", QR.wifi_parse("https://example.com").has("error") and QR.wifi_parse("WIFI:T:WEP;S:x;P:y;;").has("error")
		and QR.wifi_parse("WIFI:T:WPA;P:y;;").has("error") and QR.wifi_parse("WIFI:T:WPA;S:x;;").has("error") and QR.wifi_parse("").has("error"))
	# joining without a code: "*" is the portal's word for it, and the client gets a join with an empty room
	ok("any_room_valid", Portal.valid_room("*") and Portal.valid_room("") and Portal.valid_room("AB12") and not Portal.valid_room("**") and not Portal.valid_room("A*"))
	ok("connect_call_any_room", Portal.connect_call("192.168.49.1", 7777, Portal.ANY_ROOM) == 'coop.join("", "192.168.49.1", 7777)')
	ok("connect_call_code_and_create", Portal.connect_call("h", 1, "ab12") == 'coop.join("AB12", "h", 1)' and Portal.connect_call("h", 1, "") == 'coop.host("h", 1)')

# The Local screen's join side with a stand-in for the Android plugin and a real relay: scan, join the Wi-Fi, WAIT for the host to
# be in its game, then Join game. The host entering late, early, or leaving and coming back never makes it fail.
func local_join() -> void:
	var fake := FakePlugin.new()
	var s := LocalGame.new()
	var got := []
	var paired := []
	s.play.connect(func(server: String, room: String): got.append([server, room]))
	s.poll_s = 0.1
	s.setup(func(): return "", func(_i): pass, "", fake, Callable(), {}, func(p: Dictionary): paired.append(p))
	var relay := Relay.new() # the host's relay: single-room, as the Local game starts it
	relay.single_room_join = true
	relay.listen(0, "127.0.0.1")
	s.join_port = relay.port()
	root.add_child(s)
	await process_frame
	ok("join_scan_button", button(s, "Scan to join") != null and button(s, "Create a local game (opens this phone's Wi-Fi)") != null)
	ok("join_no_rejoin_without_a_pairing", button(s, "Rejoin your last game") == null)
	button(s, "Scan to join").pressed.emit()
	ok("join_scan_called", fake.calls == ["scan"], str(fake.calls))
	fake.scanned.emit("https://example.com")
	ok("join_not_wifi_qr", dlg_named("D27") != null and fake.calls.size() == 1, str(fake.calls))
	clear_dialogs()
	fake.scanned.emit("WIFI:T:WPA;S:AndroidShare_4821;P:not-a-secret;;")
	ok("join_wifi_requested", fake.calls[1] == ["join_wifi", "AndroidShare_4821", "not-a-secret", "wpa2"] and got.is_empty(), str(fake.calls))
	fake.wifi_failed.emit("declined")
	ok("join_wifi_failed_shown", dlg_named("D28") != null and got.is_empty() and not dlg_text(dlg_named("D28")).contains("new code"))
	clear_dialogs()
	fake.scan_failed.emit("cancelled")
	ok("join_scan_cancelled_is_quiet", s.join_status.text == "" and open_dialogs().is_empty())
	fake.scan_failed.emit("no Play services")
	ok("join_scan_failed_shown", dlg_named("D26") != null)
	clear_dialogs()

	# the QR was scanned before the host is in its game: a waiting screen, not a failure and not the game
	fake.wifi_joined.emit("127.0.0.1")
	ok("wait_screen_opens", s.waiting and s.wait_box.visible and not s.main_box.visible and got.is_empty(), s.join_status.text)
	ok("wait_says_what_it_waits_for", s.wait_title.text == "Waiting for your partner to enter the game" and not s.join_game.visible)
	ok("wait_has_cancel", button(s.wait_box, "Cancel") != null)
	var texts := {}
	var t_end := Time.get_ticks_msec() + 1000
	while Time.get_ticks_msec() < t_end:
		relay.poll()
		texts[s.wait_dots.text] = true
		await process_frame
	ok("wait_dots_move", texts.size() >= 2 and texts.keys().all(func(t: String) -> bool: return t in [".", "..", "..."]), str(texts))
	ok("wait_dots_cycle", LocalGame.dots(0) == "." and LocalGame.dots(400) == ".." and LocalGame.dots(800) == "..." and LocalGame.dots(1200) == ".")
	ok("wait_still_waiting_without_a_host", s.waiting and not s.host_ready and not s.join_game.visible and relay.rooms.is_empty() and got.is_empty() and paired.is_empty())

	# Cancel: back to the screen, the Wi-Fi given back, no more looking, no game
	button(s.wait_box, "Cancel").pressed.emit()
	ok("cancel_returns", not s.waiting and s.main_box.visible and not s.wait_box.visible and fake.released == 1 and not s.is_processing() and got.is_empty())
	await pump_for(relay, [], 300)
	ok("cancel_stops_looking", s._probe == null and got.is_empty() and relay.rooms.is_empty())

	# scanned again: the host enters its game later; the screen offers Join game by itself, and nothing started before
	fake.scanned.emit("WIFI:T:WPA;S:AndroidShare_4821;P:not-a-secret;;")
	fake.wifi_joined.emit("127.0.0.1")
	await pump_for(relay, [], 400)
	var host_game := RelayClient.new(relay.port(), {"t": "create"})
	var code := ""
	ok("join_button_after_host_enters", await pump(relay, [host_game], func(): return s.host_ready), s.wait_note.text)
	code = str(host_game.msgs[0].room) if host_game.msgs.size() > 0 else ""
	ok("ready_shows_join_game", s.join_game.visible and s.join_game.is_visible_in_tree() and s.wait_title.text == "Your partner is in the game" and not s.wait_dots.visible and got.is_empty())
	ok("ready_looked_without_taking_the_seat", await pump(relay, [host_game], func(): return relay.rooms.has(code) and relay.rooms[code].seats[1] == null and relay.rooms[code].seats[0] != null))
	# the pairing is kept from the first successful join
	var host := "127.0.0.1:%d" % relay.port()
	ok("pairing_kept_on_first_join", paired.size() == 1 and paired[0] == {"server": host, "room": "*", "ssid": "AndroidShare_4821", "password": "not-a-secret", "security": "wpa2", "pair": ""}, str(paired))
	ok("pairing_valid", LocalGame.valid_pairing(paired[0]) and not LocalGame.valid_pairing({"server": "bad host!"}) and not LocalGame.valid_pairing("x") and not LocalGame.valid_pairing({"server": "a:1", "ssid": 5}))
	s.join_game.pressed.emit()
	await pump(relay, [host_game], func(): return not got.is_empty()) # the button looks at the host once more first
	ok("join_only_room_after_wifi", got == [[host, "*"]], str(got))
	ok("join_game_seat_is_free_for_the_game", relay.rooms[code].seats[1] == null)
	s.queue_free()

	# the typed path: no code is "the only room", a code is that room; both wait for the host
	var s2 := LocalGame.new()
	var got2 := []
	s2.play.connect(func(server: String, room: String): got2.append([server, room]))
	s2.poll_s = 0.1
	s2.setup(func(): return "", func(_i): pass, "", null)
	s2.join_port = relay.port()
	root.add_child(s2)
	await process_frame
	s2.server_edit.text = host
	s2.room_edit.text = "ab12"
	button(s2, "Join").pressed.emit()
	await pump_for(relay, [host_game], 500)
	ok("typed_wrong_code_keeps_waiting", s2.waiting and not s2.host_ready and got2.is_empty())
	button(s2.wait_box, "Cancel").pressed.emit()
	s2.room_edit.text = " " + code.to_lower() + " "
	button(s2, "Join").pressed.emit()
	ok("typed_code_ready", await pump(relay, [host_game], func(): return s2.host_ready))
	s2.join_game.pressed.emit()
	await pump(relay, [host_game], func(): return not got2.is_empty())
	ok("join_typed_code", got2 == [[host, code.to_upper()]], str(got2)) # UI3b: the room field upper-cases what is typed
	# was an error line after Join; now the field cannot hold a bad code (row 6, removed)
	s2.room_edit.text = "no!"
	s2.room_edit.text_changed.emit("no!")
	ok("typed_bad_code_says_so", s2.room_edit.text == "NO" and not s2.waiting and open_dialogs().is_empty(), s2.room_edit.text)

	# the host leaves its game (the room stays empty for it) and the joiner starts waiting: an empty room is not a game
	var s3 := LocalGame.new()
	var got3 := []
	s3.play.connect(func(server: String, room: String): got3.append([server, room]))
	s3.poll_s = 0.1
	s3.setup(func(): return "", func(_i): pass, "", null)
	s3.join_port = relay.port()
	root.add_child(s3)
	await process_frame
	host_game.drop()
	await pump_for(relay, [], 300)
	s3.server_edit.text = host
	button(s3, "Join").pressed.emit()
	await pump_for(relay, [], 600)
	ok("empty_room_is_not_a_game", s3.waiting and not s3.host_ready and got3.is_empty())
	var host_again := RelayClient.new(relay.port(), {"t": "create"})
	ok("ready_when_the_host_comes_back", await pump(relay, [host_again], func(): return s3.host_ready))
	button(s3.wait_box, "Cancel").pressed.emit()
	# a game that already has two players says so, and goes on when one leaves
	var intruder := RelayClient.new(relay.port(), {"t": "join", "room": ""})
	await pump_for(relay, [host_again, intruder], 300)
	button(s3, "Join").pressed.emit()
	ok("full_game_says_so", await pump(relay, [host_again, intruder], func(): return s3.wait_note.text.contains("two players")), s3.wait_note.text)
	intruder.drop()
	ok("full_game_goes_on_when_one_leaves", await pump(relay, [host_again], func(): return s3.host_ready))
	button(s3.wait_box, "Cancel").pressed.emit()

	# a host that is not there at all (nothing listens on the port): it keeps looking and says what to check, never a failure
	s3.server_edit.text = "127.0.0.1:1"
	s3.reach_timeout_ms = 1500
	button(s3, "Join").pressed.emit()
	ok("unreachable_waits_and_says_so", await wait_for_true(func(): return s3.wait_note.text.contains("same Wi-Fi")) and s3.waiting and got3.is_empty(), s3.wait_note.text)
	button(s3.wait_box, "Cancel").pressed.emit()
	s3.server_edit.text = "bad host!"
	button(s3, "Join").pressed.emit()
	ok("join_bad_address_says_so", not s3.waiting and dlg_named("N3") != null and button(dlg_named("N3"), "Open Settings") == null, str(open_dialogs().map(func(d): return d.name)))
	clear_dialogs()
	s3.queue_free()

	# the saved pairing: the next time is one button, no scanning (the Wi-Fi again, then the same waiting screen)
	var pair := {"server": host, "room": "*", "ssid": "AndroidShare_4821", "password": "not-a-secret", "security": "wpa2"}
	var fake4 := FakePlugin.new()
	var s4 := LocalGame.new()
	var got4 := []
	s4.play.connect(func(server: String, room: String): got4.append([server, room]))
	s4.poll_s = 0.1
	s4.setup(func(): return "", func(_i): pass, "", fake4, Callable(), pair)
	s4.join_port = relay.port()
	root.add_child(s4)
	await process_frame
	ok("rejoin_button", button(s4, "Rejoin your last game") != null and find_all(s4, "Label", []).any(func(l): return l.text == "Your last game: Wi-Fi AndroidShare_4821"))
	button(s4, "Rejoin your last game").pressed.emit()
	ok("rejoin_joins_the_saved_wifi", fake4.calls == [["join_wifi", "AndroidShare_4821", "not-a-secret", "wpa2"]] and not s4.waiting, str(fake4.calls))
	# Rejoin is Continue's search: a saved game with no pair id has nothing to look up, so the card asks for the scan (or the code) and sends no key
	ok("rejoin_without_pair_asks_for_the_scan", await wait_for_true(func(): return s4.scan_button.visible) and not s4.waiting and s4._look_host.is_empty(), s4.wait_title.text)
	s4.queue_free()
	# a pairing made by typing the server has no Wi-Fi: Rejoin offers the code step, which is this page's own fields
	var s5 := LocalGame.new()
	s5.poll_s = 0.1
	s5.setup(func(): return "", func(_i): pass, "", null, Callable(), {"server": host, "room": "*"})
	s5.join_port = relay.port()
	root.add_child(s5)
	await process_frame
	ok("rejoin_typed_pairing", find_all(s5, "Label", []).any(func(l): return l.text == "Your last game: server " + host))
	button(s5, "Rejoin your last game").pressed.emit()
	ok("rejoin_typed_asks_for_the_code", await wait_for_true(func(): return s5.code_button.visible) and not s5.waiting and s5._look_host.is_empty())
	s5.code_button.pressed.emit()
	ok("rejoin_code_step_is_the_page", s5.main_box.visible and not s5.wait_box.visible and not s5.continue_guest)
	s5.queue_free()
	# a pairing that makes no sense is ignored
	var s6 := LocalGame.new()
	s6.setup(func(): return "", func(_i): pass, "", null, Callable(), {"server": "bad host!"})
	root.add_child(s6)
	await process_frame
	ok("rejoin_ignores_a_bad_pairing", button(s6, "Rejoin your last game") == null)
	s6.queue_free()
	host_again.drop()
	relay.stop()
	# no plugin (a PC): no scan button, and the join status is there to speak
	var pc := LocalGame.new()
	pc.setup(func(): return "", func(_i): pass, "")
	root.add_child(pc)
	await process_frame
	ok("join_no_scan_without_plugin", button(pc, "Scan to join") == null and button(pc, "Join") != null and pc.join_status.is_inside_tree())
	pc.queue_free()

# Scanning or joining before a game can start (no ROM chosen) says what is missing instead of joining a Wi-Fi first, and a
# scanner that never answers is reported.
func local_join_guards() -> void:
	var fake := FakePlugin.new()
	var s := LocalGame.new()
	var got := []
	s.play.connect(func(server: String, room: String): got.append([server, room]))
	s.setup(func(): return "", func(_i): pass, "", fake, func(): return "no_rom")
	root.add_child(s)
	await process_frame
	button(s, "Scan to join").pressed.emit()
	ok("scan_needs_a_rom", fake.calls.is_empty() and dlg_named("D1") != null, str(fake.calls))
	clear_dialogs()
	await process_frame # the freed dialog leaves the tree, else the next one of that name is renamed
	s.server_edit.text = "127.0.0.1:7777"
	button(s, "Join").pressed.emit()
	ok("join_needs_a_rom", got.is_empty() and not s.waiting and dlg_named("D1") != null)
	clear_dialogs()
	s.play_check = Callable() # ready now
	s.scan_patience_s = 0.2
	button(s, "Scan to join").pressed.emit()
	ok("scan_opens_when_ready", fake.calls == ["scan"] and s.join_status.text == "Opening the scanner...")
	await create_timer(0.5).timeout
	ok("scan_that_never_answers_is_reported", dlg_named("D26") != null and s.join_status.text == "", s.join_status.text)
	clear_dialogs()
	button(s, "Scan to join").pressed.emit()
	fake.scanned.emit("https://example.com")
	await create_timer(0.5).timeout
	ok("scan_answer_cancels_the_watchdog", dlg_named("D27") != null and dlg_named("D26") == null, str(open_dialogs().map(func(d): return d.name)))
	clear_dialogs()
	await process_frame
	# a scanner that fails offers Try again and Type the code, and Type the code puts the cursor in the address field
	button(s, "Scan to join").pressed.emit()
	fake.scan_failed.emit("other|what Android said")
	var d := dlg_named("D26")
	ok("scan_failed_is_worded", d != null and dlg_text(d).contains("may use the camera") and button(d, "Try again") != null and button(d, "Copy the details") != null, dlg_text(d))
	button(d, "Type the code").pressed.emit()
	await process_frame
	ok("scan_failed_type_the_code_focuses_the_field", s.server_edit.has_focus())
	clear_dialogs()
	s.queue_free()

# The portal keeps the pairing a join made and hands it to the next Local game screen, which offers it as one button.
func local_pairing_in_the_portal() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var pair := {"server": "192.168.49.1:7777", "room": "*", "ssid": "AndroidShare_4821", "password": "not-a-secret", "security": "wpa2"}
	main._open_local()
	await process_frame
	var screen: Node = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("local_game.gd"):
			screen = ch
	ok("pairing_none_before_a_join", screen != null and button(screen, "Rejoin your last game") == null)
	screen.on_pair.call(pair) # what the screen does when the host is found
	var saved_cfg := ConfigFile.new()
	saved_cfg.load(main.config_path)
	ok("pairing_saved_to_the_config", saved_cfg.get_value("portal", "local_pair", {}) == pair, str(saved_cfg.get_value("portal", "local_pair", {})))
	button(screen, "Back").pressed.emit()
	await process_frame
	# the next time (even after the app restarted: the config is read again) the screen offers it
	var again = load("res://main.tscn").instantiate()
	root.add_child(again)
	await process_frame
	again._open_local()
	await process_frame
	var screen2: Node = null
	for ch in again.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("local_game.gd"):
			screen2 = ch
	ok("pairing_offered_next_time", screen2 != null and button(screen2, "Rejoin your last game") != null and screen2.pairing == pair, str(screen2.pairing if screen2 else null))
	again.queue_free()
	main.queue_free()
	await process_frame

# Player 2 (or 1) alone: "Play alone" starts the device's own game on its own relay, whatever the pairing says and with no host
# around: nothing to wait for, no network, the device's own save.
func solo_start() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.cfg.set_value("portal", "local_pair", {"server": "192.168.49.1:7777", "room": "*", "ssid": "Gone", "password": "p", "security": "wpa2"})
	main.selected_rom = ""
	ok("solo_has_no_button_of_its_own", button(main.lobby, "Play alone (your own save)") == null and button(main.lobby, "New game") != null)
	main._play_alone() # what the one play entry runs for a game of an alone slot
	await process_frame
	if main.relay == null: # every candidate port taken on this machine: the lobby says so
		ok("solo_relay_busy_reported", dlg_named("D3") != null and dlg_text(dlg_named("D3")).contains("restart this device"), dlg_text(dlg_named("D3")))
		clear_dialogs()
	else:
		ok("solo_without_a_game_says_so", (dlg_named("D1") != null or dlg_named("N2") != null) and main.core == null, str(open_dialogs().map(func(d): return d.name)))
		clear_dialogs()
		# the room the game asks its own relay for: a host seat, nobody else (the story gate stays closed)
		var game := RelayClient.new(Portal.own_port, {"t": "create"})
		var until := Time.get_ticks_msec() + 5000
		while game.msgs.is_empty() and Time.get_ticks_msec() < until:
			game.poll()
			await process_frame
		var j: Dictionary = game.msgs[0] if game.msgs.size() > 0 else {}
		ok("solo_room_has_only_the_host", j.get("t") == "joined" and j.get("host") == true and j.get("peer") == false, str(j))
		game.drop()
		main.relay.stop()
	ok("solo_keeps_the_local_server_setting", str(main.cfg.get_value("portal", "local_server", "")) == "")
	main.queue_free()
	await process_frame

# The emulator follows the audio queue; the wall clock only stands in when the audio device does not run.
func pacing_logic() -> void:
	var rate := 44100
	ok("pacing_empty_queue_catches_up_to_the_cap", Portal.frames_due(0, rate) == Portal.MAX_CATCHUP)
	ok("pacing_full_queue_waits", Portal.frames_due(int(rate * Portal.AUDIO_TARGET_S), rate) == 0 and Portal.frames_due(rate, rate) == 0)
	var per := rate / Portal.GBA_FPS # 738.3 samples
	var target := int(rate * Portal.AUDIO_TARGET_S)
	ok("pacing_one_frame_short", Portal.frames_due(target - int(per) + 5, rate) == 1 and Portal.frames_due(target - 10, rate) == 1)
	ok("pacing_two_frames_short", Portal.frames_due(target - int(per) - 10, rate) == 2)
	ok("pacing_respects_the_cap", Portal.frames_due(0, rate, Portal.AUDIO_TARGET_S, 2) == 2)
	# a steady consumer: one tick every 1/120 s eats rate/120 samples; over ten simulated seconds the emulator runs 59.73 fps
	for speed in [1.0, 1.3]: # an audio clock that runs 30% fast must not make the game run fast: the wall clock limits it
		var queued := 0.0
		var clock := Portal.CREDIT_S
		var frames := 0
		for i in 1200:
			queued = maxf(queued - speed * rate / 120.0, 0.0)
			var p := Portal.paced(clock, 1.0 / 120.0, int(queued), rate, true)
			clock = p.clock
			frames += p.frames
			queued += p.frames * per
		var want := Portal.GBA_FPS * minf(speed, Portal.SPEED_CEILING)
		ok("pacing_speed_%d" % int(speed * 100), absf(frames / 10.0 - want) < 1.5, "%.2f fps, wanted %.2f" % [frames / 10.0, want])
		if speed == 1.0:
			ok("pacing_queue_stays_near_target", queued > target * 0.9 and queued < target + 2 * per, str(queued))
	var idle := Portal.paced(0.0, 0.016, 0, rate, false) # no audio device: the wall clock
	ok("pacing_without_audio_uses_the_clock", idle.frames == 0 and Portal.paced(0.0, 0.034, 0, rate, false).frames == 2)
	ok("pacing_full_queue_runs_nothing", Portal.paced(Portal.CREDIT_S, 0.016, rate, rate, true).frames == 0)
	# the wall-clock fallback: whole frames due, the rest kept, a long stall capped
	var c := Portal.clock_due(0.0, 1.0 / Portal.GBA_FPS * 2.5)
	ok("clock_due_whole_frames", c.frames == 2 and absf(c.clock - 0.5 / Portal.GBA_FPS) < 1e-6, str(c))
	c = Portal.clock_due(0.0, 5.0)
	ok("clock_due_caps_a_stall", c.frames == Portal.MAX_CATCHUP, str(c))
	ok("clock_due_nothing_yet", Portal.clock_due(0.0, 0.001).frames == 0)

# The room code's field says what goes in it at every width: the whole text, or the short one where that would be cut.
func short_placeholder() -> void:
	var e := UI.edit("Room code (optional)")
	e.theme = UITheme.build()
	root.add_child(e)
	UI.placeholder_or_nothing(e, "Code")
	var shown := []
	for w in [600.0, 110.0, 600.0]:
		e.custom_minimum_size.x = 0.0
		e.size.x = w
		await process_frame
		shown.append(e.placeholder_text)
	ok("room_code_placeholder_short_when_cut", shown == ["Room code (optional)", "Code", "Room code (optional)"], "%s size %s" % [shown, e.size])
	e.queue_free()
	await process_frame


# Start the game is on a phone's first screen, upright and lying down, without scrolling, and before the numbered steps. The networks
# are made up: with a second one (a VPN on the machine that runs this) the choice and its caption are above the button on purpose.
func start_in_view() -> void:
	var before := root.size
	var forced := UIScale.handheld_forced
	var factor := root.content_scale_factor
	UIScale.handheld_forced = 1
	var home := {"name": "wlan0", "addresses": ["192.168.0.27"]}
	var vpn := {"name": "tailscale0", "addresses": ["100.90.1.2"]}
	for view: Vector2i in [Vector2i(390, 844), Vector2i(844, 390)]:
		for nets: Array in [[home], [home, vpn]]:
			var tag := "%dx%d_%d_networks" % [view.x, view.y, nets.size()]
			root.size = view * 3 # a phone: {view} in dp, three pixels each, scaled as main.gd does it
			UIScale.apply(root, Vector2(root.size), 3.0)
			var s := LocalGame.new()
			s.net_file = "user://check_ui_start_net.cfg"
			s.theme = UITheme.build()
			s.setup(func(): return "", func(_i): pass, "", FakePlugin.new())
			s._host.ifaces = func() -> Array: return nets
			root.add_child(s)
			await process_frame
			s._on_hotspot_started("AndroidShare_4821", "not-a-secret")
			for i in 8:
				await process_frame
			var start := button(s.host_box, "Start the game")
			var rect := start.get_global_rect() if start != null else Rect2()
			ok("local_start_in_view_" + tag, start != null and s.scroll_vertical == 0 and s.get_global_rect().encloses(rect),
				"button %s view %s scrolled %d" % [rect, s.get_global_rect(), s.scroll_vertical])
			var steps := find_all(s.host_box, "Label", []).filter(func(l): return l.text.begins_with("1. ") or l.text.begins_with("2. "))
			ok("local_start_before_the_steps_" + tag, start != null and steps.size() == 2 and steps.all(func(l): return l.get_global_rect().position.y >= rect.end.y),
				str(steps.map(func(l): return l.get_global_rect().position.y)))
			root.size = Vector2i(view.y, view.x) * 3 # turned over while hosting
			UIScale.apply(root, Vector2(root.size), 3.0)
			for i in 8:
				await process_frame
			start = button(s.host_box, "Start the game")
			rect = start.get_global_rect() if start != null else Rect2()
			ok("local_start_in_view_turned_from_" + tag, start != null and s.get_global_rect().encloses(rect),
				"button %s view %s" % [rect, s.get_global_rect()])
			s.queue_free()
			await process_frame
	# The page of a new game (the QR, the room code and the button): the same, and turning the phone over keeps it.
	# Two networks add the choice, which may not push the QR off.
	for view: Vector2i in [Vector2i(390, 844), Vector2i(844, 390)]:
		for nets: Array in [[home], [home, vpn]]:
			root.size = view * 3
			UIScale.apply(root, Vector2(root.size), 3.0)
			var s := LocalGame.new()
			s.net_file = "user://check_ui_start_net.cfg"
			s.theme = UITheme.build()
			s.host_only = true
			s.host_info = {"game": "f3ae088181bf583e55daf962a92bb46f4f1d07b7", "name": "Bea"}
			s.reserve_room = func() -> String: return "ROOM42"
			s.release_room = func(_c: String): pass
			s.setup(func(): return "", func(_i): pass, "", FakePlugin.new())
			s._host.ifaces = func() -> Array: return nets
			root.add_child(s)
			await process_frame
			s._on_hotspot_started("AndroidShare_4821", "not-a-secret")
			for turn in 2:
				for i in 8:
					await process_frame
				var tag := "%dx%d%s" % [root.size.x / 3, root.size.y / 3, ("_turned" if turn == 1 else "") + ("_2_networks" if nets.size() == 2 else "")]
				for part in ["host_qr", "host_code", "host_start"]:
					var c := s.find_child(part, true, false) as Control
					ok("new_game_%s_in_view_%s" % [part, tag], c != null and s.get_global_rect().encloses(c.get_global_rect()),
						"%s view %s" % [c.get_global_rect() if c != null else Rect2(), s.get_global_rect()])
				root.size = Vector2i(view.y, view.x) * 3
				UIScale.apply(root, Vector2(root.size), 3.0)
			s.queue_free()
			await process_frame
	# New game, how will you play: Create is on the first screen, lying down too
	var lib := RomLibrary.new()
	lib.dir = "user://check_ui_new_game/roms"
	lib.saves_dir = "user://check_ui_new_game/saves"
	lib.checkpoints_dir = "user://check_ui_new_game/cps"
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	for view: Vector2i in [Vector2i(390, 844), Vector2i(844, 390)]:
		root.size = view * 3
		UIScale.apply(root, Vector2(root.size), 3.0)
		var ng := NewGame.new()
		ng.theme = UITheme.build()
		ng.setup(SlotStore.new(lib), ConfigFile.new(), Settings.new(), [{"sha1": "f3ae088181bf583e55daf962a92bb46f4f1d07b7", "name": "Emerald"}],
			func(_s: String) -> Dictionary: return {"name": "Emerald", "hack_id": ""})
		root.add_child(ng)
		ng._choose(SlotStore.KIND_TOGETHER)
		for turn in 2:
			for i in 8:
				await process_frame
			var tag := "%dx%d%s" % [root.size.x / 3, root.size.y / 3, "_turned" if turn == 1 else ""]
			for part in ["ng_kind_together", "ng_kind_alone", "ng_create"]:
				var c := ng.find_child(part, true, false) as Control
				ok("%s_in_view_%s" % [part, tag], c != null and ng.get_global_rect().encloses(c.get_global_rect()),
					"%s view %s" % [c.get_global_rect() if c != null else Rect2(), ng.get_global_rect()])
			root.size = Vector2i(view.y, view.x) * 3
			UIScale.apply(root, Vector2(root.size), 3.0)
		ng.queue_free()
		await process_frame
	DirAccess.remove_absolute("user://check_ui_start_net.cfg")
	UIScale.handheld_forced = forced
	root.content_scale_factor = factor
	root.size = before


func local_screen() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	ok("local_button", button(main.lobby, "New game") != null and button(main.lobby, "Join with a code") != null)
	main._open_local()
	await process_frame
	var screen: Node = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("local_game.gd"):
			screen = ch
	ok("local_opens", screen != null and not main.lobby.visible)
	var labels := find_all(screen, "Label", []).map(func(l): return l.text)
	ok("local_help_shown", labels.has(Portal.local_help(OS.get_name())))
	var host := button(screen, "Host a game on this network (same Wi-Fi or router)")
	ok("local_host_button_on_pc", host != null and button(screen, "Join") != null)
	host.pressed.emit()
	await process_frame
	if main.relay == null: # every candidate port taken on this machine: the screen must say so
		ok("local_relay_busy_reported", dlg_named("D3") != null and dlg_text(dlg_named("D3")).contains("restart this device"), dlg_text(dlg_named("D3")))
	else:
		var peer := StreamPeerTCP.new()
		peer.connect_to_host("127.0.0.1", Portal.own_port)
		var got := ""
		for i in 200:
			await process_frame
			peer.poll()
			if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED and got == "":
				peer.put_data('{"t":"ping"}\n'.to_utf8_buffer())
				got = "sent"
			if peer.get_available_bytes() > 0:
				got = peer.get_utf8_string(peer.get_available_bytes())
				break
		ok("local_relay_answers", got.strip_edges() == '{"t":"pong"}', got)
		ok("local_start_button", button(screen, "Start the game") != null and main.local_info.server.ends_with(":%d" % Portal.own_port), str(main.local_info))
		main.relay.stop()
	button(screen, "Back").pressed.emit() # hosting: UI2c asks first (old: left at once), the answer leaves
	await process_frame
	for d in open_dialogs():
		d.confirm()
	await process_frame
	ok("local_back", main.lobby.visible)
	main.queue_free()
	# the touch buttons: one finger on A, slides to B, lifts; a second finger on Up meanwhile
	var pad := TouchPad.new()
	root.add_child(pad)
	await process_frame
	var at := func(name: String) -> Vector2:
		return pad.controls[name].get_global_rect().get_center()
	var touch := func(i: int, p: Vector2, down: bool) -> void:
		var e := InputEventScreenTouch.new()
		e.index = i
		e.position = p
		e.pressed = down
		pad._input(e)
	touch.call(0, at.call("A"), true)
	var m_a: int = pad.mask
	touch.call(1, at.call("Dpad") + Vector2(0, -70), true) # the D-pad: a thumb above its centre is Up
	var m_up: int = pad.mask
	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = at.call("B")
	pad._input(drag)
	var m_b: int = pad.mask
	touch.call(0, at.call("B"), false)
	touch.call(1, at.call("Dpad") + Vector2(0, -70), false)
	var view: Vector2 = root.get_visible_rect().size
	var a: Vector2 = at.call("A")
	var l: Vector2 = at.call("L")
	ok("touch_pad_layout", pad.size == view and a.x > view.x / 2 and a.y > view.y / 2 and l.x < view.x / 2 and l.x > 16 and l.y > 16,
		"pad %s view %s A %s L %s" % [pad.size, view, a, l])
	ok("touch_pad", m_a == 1 and m_up == 65 and m_b == 66 and pad.mask == 0, "%d %d %d %d" % [m_a, m_up, m_b, pad.mask])
	pad.queue_free()

# Continue as the host (host_only + continue_plan): nothing empty above the QR: no blank status line, no Saves row (the latest checkpoint loads by default)
func host_only_continue() -> void:
	var dir := OS.get_environment("COOP_PORTAL_CFG").get_base_dir().path_join("cp-host-only")
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir.path_join("index.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"v": 1, "pairs": {"0a1b2c3d": {"seq": 1, "auto": [{"id": "0a1b2c3d-1", "t": 1791636000, "zone": "Route 101"}], "slots": {}}}, "solo": []}))
	f.close()
	var s := FileAccess.open(dir.path_join("0a1b2c3d-1.ss"), FileAccess.WRITE)
	s.store_string("x")
	s.close()
	ok("host_only_fixture_has_checkpoints", not SavesScreen.disk_view(dir).is_empty())
	var lg := LocalGame.new()
	lg.host_only = true
	lg.saves_dir = dir
	lg.continue_plan = {"role": "host", "partner": "Ana", "pair": "p1", "game": "f3ae088181bf583e55daf962a92bb46f4f1d07b7"}
	lg.host_info = {"game": "f3ae088181bf583e55daf962a92bb46f4f1d07b7", "name": "Bea"}
	lg.reserve_room = func() -> String: return "ROOM42"
	lg.release_room = func(_c: String): pass
	lg.setup(func() -> String: return "", func(_i): pass, "", FakePlugin.new(), Callable())
	root.add_child(lg)
	await process_frame
	await process_frame
	lg._on_hotspot_started_for_check("Net", "pw")
	await process_frame
	ok("host_only_has_the_qr", lg.find_child("host_qr", true, false) != null and lg.find_child("host_code", true, false) != null)
	ok("host_only_no_saves_row", button(lg, "Saves") == null and lg.prefer_label == null)
	ok("host_only_empty_status_is_hidden", lg.status.text == "" and not lg.status.visible)
	var shown := false
	for l in find_all(lg, "Label", []):
		if l.is_visible_in_tree() and l.text == "":
			shown = true
	ok("host_only_no_visible_empty_label", not shown)
	lg.set_status("Could not make a room")
	ok("host_only_status_shows_a_message", lg.status.visible)
	lg.queue_free()
	await process_frame


# A TCP port nothing listens on right now, not one of `taken`
func _free_port(taken: Array) -> int:
	while true:
		var s := TCPServer.new()
		if s.listen(0) == OK and not taken.has(s.get_local_port()):
			return s.get_local_port() # s is freed on return, which closes it
	return 0

func local_port_taken() -> void:
	var was := [Portal.LOCAL_PORT, Portal.LOCAL_PORTS_MORE, Portal.FIND_PORT, Portal.own_port]
	var usual := _free_port([])
	var find := _free_port([usual])
	var other := _free_port([usual, find])
	Portal.LOCAL_PORT = usual
	Portal.FIND_PORT = find
	Portal.LOCAL_PORTS_MORE = [find, other]
	var holder := TCPServer.new()
	holder.listen(usual)
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.selected_rom = ""
	main._open_local()
	await process_frame
	var screen: Node = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("local_game.gd"):
			screen = ch
	var dialled := []
	screen.play.connect(func(server: String, _room: String): dialled.append(server))
	button(screen, "Host a game on this network (same Wi-Fi or router)").pressed.emit()
	await process_frame
	ok("port_taken_hosts_on_another", main.relay != null and main.relay.port() == other and Portal.own_port == other, str([usual, find, other, Portal.own_port]))
	if main.relay != null:
		var shown := str(main.local_info.get("server", ""))
		ok("port_taken_shows_the_port", shown.ends_with(":%d" % other) and find_all(screen.host_box, "Label", []).any(func(l): return l.text.contains(":%d" % other)), shown)
		ok("port_taken_beacon_tells_the_port", main.beacon.relay_port == other, str(main.beacon.relay_port))
		var peer := StreamPeerTCP.new()
		peer.connect_to_host("127.0.0.1", other)
		var got := ""
		for i in 200:
			await process_frame
			peer.poll()
			if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED and got == "":
				peer.put_data('{"t":"ping"}\n'.to_utf8_buffer())
				got = "sent"
			if peer.get_available_bytes() > 0:
				got = peer.get_utf8_string(peer.get_available_bytes())
				break
		ok("port_taken_relay_answers", got.strip_edges() == '{"t":"pong"}', got)
		peer.disconnect_from_host()
		screen.join_only = true # no game chosen here: without this Start only says so
		button(screen, "Start the game").pressed.emit()
		ok("port_taken_game_dials_it", dialled == ["127.0.0.1:%d" % other], str(dialled))
		clear_dialogs()
		main.relay.stop()
		main.beacon.stop()
	main.queue_free()
	await process_frame
	# every candidate held: the notice, as before
	var holder2 := TCPServer.new()
	holder2.listen(other)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.selected_rom = ""
	main._play_alone()
	await process_frame
	ok("port_all_taken_says_so", main.relay == null and dlg_named("D3") != null and Portal.own_port == usual, str(open_dialogs().map(func(d): return d.name)))
	clear_dialogs()
	main.queue_free()
	await process_frame
	holder.stop()
	holder2.stop()
	await _port_discovery(usual, other, find)
	Portal.LOCAL_PORT = was[0]
	Portal.LOCAL_PORTS_MORE = was[1]
	Portal.FIND_PORT = was[2]
	Portal.own_port = was[3]

# Six save files taken: the refusal is a join that failed, never "the server address is not valid"
func join_refused_is_not_an_address() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var sha := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
	main.selected_rom = sha
	var store = main.roms_ctl._slot_store()
	var make := func(n: int, kind: String) -> String: return str(store.create(sha, kind, n, {}).get("error", ""))
	for i in 6:
		preload("res://join_game.gd").join(store, main.cfg, sha, "Emerald", {"name": "P%d" % i, "pair": "0000000%d" % (i + 1)}, make)
	var made: Dictionary = main.games_ctl._join_slot({"game": sha, "name": "Zed"}, "10.0.0.2:7777")
	var d := dlg_named("D56")
	ok("join_refused_is_not_an_address", made.is_empty() and dlg_named("N3") == null and d != null and dlg_text(d).contains("Delete one"), str(open_dialogs().map(func(x): return x.name)))
	clear_dialogs()
	main.queue_free()
	await process_frame


# The joining side of a host on another port: its beacon is accepted and the dialled address carries its port; a port no host uses is not.
func _port_discovery(usual: int, other: int, find: int) -> void:
	Portal.LOCAL_PORTS_MORE = [find, other]
	var beacon := LanBeacon.new()
	ok("port_found_beacon_listens", beacon.listen(0, other, "127.0.0.1", false) == OK)
	beacon.lookup = func(room: String) -> Dictionary: return {"game": "g", "name": "n"} if room == "ABCD" else {}
	# by code
	var by_code := LocalGame.new()
	by_code.join_only = true
	var got := []
	by_code.prepare_join = func(info: Dictionary, _then: Callable): got.append(info.server)
	by_code.setup(func(): return "", func(_i): pass, "")
	by_code.find_port = beacon.port()
	by_code.find_to = PackedStringArray(["127.0.0.1"])
	root.add_child(by_code)
	await process_frame
	by_code._search_code("ABCD")
	await wait_for_true(func():
		beacon.poll()
		return not got.is_empty())
	ok("port_found_by_code", got == ["127.0.0.1:%d" % other], str(got))
	by_code.queue_free()
	# the typed or prefilled address has the usual port, which there is nothing (or another program) on
	var typed := LocalGame.new()
	typed.setup(func(): return "", func(_i): pass, "")
	typed.cannot_play = func(_code: String, _owner: Node): pass
	typed.join_only = true # no game chosen here: without this Join only says so
	typed.find_port = beacon.port()
	typed.find_to = PackedStringArray(["127.0.0.1"])
	root.add_child(typed)
	await process_frame
	typed._join("127.0.0.1:%d" % usual, Portal.ANY_ROOM)
	await wait_for_true(func():
		beacon.poll()
		return typed._pair.server.ends_with(":%d" % other))
	ok("port_found_replaces_the_typed_one", typed._pair.server == "127.0.0.1:%d" % other and typed._look_host.port == other, typed._pair.server)
	# the usual port answers: another program there is left for the beacon's port, a relay there is not (two copies of the app on one PC)
	for foreign in [true, false]:
		typed._stop_finding()
		typed._look_host = {"host": "127.0.0.1", "port": usual, "room": "*", "key": "KEY"} # a room whose key is known
		var speaker := TCPServer.new()
		speaker.listen(usual, "127.0.0.1")
		var look := LocalGame.Probe.new("127.0.0.1", usual, "", 3000)
		var clients: Array = [] # a lambda keeps no local variable it sets
		await wait_for_true(func():
			look.poll()
			if clients.is_empty() and speaker.is_connection_available():
				clients.append(speaker.take_connection())
				clients[0].put_data(("HTTP/1.1 400 Bad Request\r\n" if foreign else "{\"t\":\"error\",\"code\":\"no_such_room\"}\n").to_utf8_buffer())
			return not look.result.is_empty())
		speaker.stop()
		typed._last_look = look.result
		typed._found("127.0.0.1", other)
		ok("port_found_%s" % ("leaves_another_program" if foreign else "keeps_a_host_that_answers"), clients.size() == 1 and typed._look_host.port == (other if foreign else usual), "%s %s" % [look.result, typed._look_host])
	typed.queue_free()
	# a port no host takes: another app's relay
	beacon.relay_port = _free_port([usual, find, other])
	var f := LanFind.new(beacon.port(), usual, PackedStringArray(["127.0.0.1"]), "ABCD")
	for i in 30:
		f.poll(i * LanFind.EVERY_MS)
		beacon.poll()
		await process_frame
	ok("port_outside_the_list_is_ignored", f.found == "", "%s:%d" % [f.found, f.found_port])
	f.close()
	beacon.stop()

func _initialize() -> void:
	if not start_run():
		return
	await process_frame # the main loop is running before the first test builds nodes
	local_logic()
	await local_screen()
	await short_placeholder()
	await start_in_view()
	await host_told_to_stay()
	await host_only_continue()
	await local_pairing_in_the_portal()
	await solo_start()
	await local_port_taken()
	await join_refused_is_not_an_address()
	await local_join()
	await local_join_guards()
	pacing_logic()
	await perf_screen()
	finish_run()
