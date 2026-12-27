# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const BetaScope := preload("res://beta_scope.gd")
const RomLibrary := preload("res://rom_library.gd")
const RomHacks := preload("res://rom_hacks.gd")
const SlotStore := preload("res://slot_store.gd")
const Settings := preload("res://settings.gd")
const QR := preload("res://qr.gd")
const LocalGame := preload("res://local_game.gd")
const LanBeacon := preload("res://lan_beacon.gd")
const Relay := preload("res://relay.gd")
const JoinGame := preload("res://join_game.gd")
const Lang := preload("res://lang.gd")
const SlotScreen := preload("res://slot_screen.gd")

const ROOT := "user://f3_join_game_check"
const SHA_A := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("F3 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


# Stands in for the Android plugin: it records the Wi-Fi it was asked to join
class FakePlugin extends RefCounted:
	signal started(ssid: String, password: String)
	signal failed(reason: String)
	signal stopped
	signal scanned(text: String)
	signal scan_failed(reason: String)
	signal wifi_joined(gateway: String)
	signal wifi_failed(reason: String)
	var joined: Array = []

	func gateway() -> String:
		return ""

	func scan() -> void:
		pass

	func join_wifi(ssid: String, password: String, security: String) -> void:
		joined.append([ssid, password, security])

	func start() -> void:
		pass

	func release_wifi() -> void:
		pass


func _initialize() -> void:
	BetaScope.active = false
	Lang.set_code("en")
	_wipe(ROOT)
	await _run()
	_wipe(ROOT)
	print("F3 done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func screen(plugin: Object = null) -> LocalGame:
	var lg := LocalGame.new()
	lg.join_only = true
	lg.margins_override = [0, 0, 0, 0]
	lg.setup(func() -> String: return "", func(_i): pass, "", plugin)
	root.add_child(lg)
	return lg


func _run() -> void:
	logic()
	await keyboard()
	await code_focus()
	await qr_join()
	await wifi_after_cancel()
	await code_search()
	await code_auto()
	await straight_in()
	await wide_and_words()
	give_up_names_its_button()
	await missing_game()
	await slots()
	slot_reuse()
	name_rules()
	game_name_sync()
	await relay_name()


func logic() -> void:
	ok("shift_none_without_keyboard", JoinGame.keyboard_shift(Rect2(0, 500, 300, 40), 640, 0) == 0.0)
	ok("shift_field_already_clear", JoinGame.keyboard_shift(Rect2(0, 40, 300, 40), 640, 300) == 0.0)
	var sh := JoinGame.keyboard_shift(Rect2(0, 500, 300, 40), 640, 300)
	ok("shift_field_under_keyboard", sh > 0.0 and 500 + 40 - sh <= 640 - 300, str(sh))
	ok("find_game_by_sha_or_id", JoinGame.find_game(SHA_A, [{"sha1": SHA_A, "name": "E"}]).get("name") == "E" and JoinGame.find_game("rr", [{"sha1": "x", "id": "rr"}]).get("sha1") == "x"
		and JoinGame.find_game("none", [{"sha1": SHA_A}]).is_empty() and JoinGame.find_game("", [{"sha1": ""}]).is_empty())
	var rom: Dictionary = RomLibrary.SUPPORTED[0]
	ok("missing_rom_names_the_game", "\n".join(PackedStringArray(JoinGame.missing_steps(str(rom.sha1)))).contains(str(rom.name)), str(JoinGame.missing_steps(str(rom.sha1))))
	var hack: Dictionary = RomHacks.HACKS[0]
	var base: String = JoinGame.catalog(str(hack.id)).get("base", "")
	var htext := "\n".join(PackedStringArray(JoinGame.missing_steps(str(hack.id))))
	ok("missing_hack_names_hack_and_base", htext.contains(str(hack.name)) and base != "" and htext.contains(str(base)) and JoinGame.base_sha1(str(hack.id)) != "", htext)
	ok("missing_hack_takes_the_patched_file", htext.contains("If your %s file is already patched, choose that file: nothing else is needed." % str(hack.name)), htext)
	ok("missing_unknown_game", "\n".join(PackedStringArray(JoinGame.missing_steps("deadbeef"))).contains("Update the app"))
	var pc := {"mine": "a", "theirs": "b"}
	ok("no_d50_on_first_join", JoinGame.peer_notice_key(true, pc) == "" and JoinGame.peer_notice_key(false, pc) == "a|b" and JoinGame.peer_notice_key(false, null) == "")


# The code field is the first thing on the page, Scan the QR is right under it, and a faked keyboard leaves the field above it
func keyboard() -> void:
	var lg := screen(FakePlugin.new())
	lg.kb_height_override = 0.0
	await process_frame
	await process_frame
	var field: Control = lg.code_row
	var scan := _button_named(lg, "Scan the QR")
	ok("code_field_on_top", lg.main_box.get_child(0) == lg.code_box and (lg.code_box.get_child(0) == field or lg.code_box.get_child(0).is_ancestor_of(field)) and not lg.cards.visible)
	ok("scan_right_under_the_field", scan != null and scan.get_global_rect().position.y >= field.get_global_rect().end.y - 0.5 and scan.get_global_rect().position.y - field.get_global_rect().end.y < 80,
		str(scan.get_global_rect() if scan != null else null))
	var view_h := lg.get_viewport_rect().size.y
	ok("field_in_view", field.get_global_rect().position.y >= 0 and field.get_global_rect().end.y <= view_h)
	var hint := _labels(lg)
	ok("hotspot_needs_the_qr_said", hint.contains("hotspot") and hint.contains("scan"), hint)
	for kb in [300.0, view_h * 0.6, view_h * 0.85]:
		lg.kb_height_override = kb
		for i in 6:
			await process_frame
		ok("field_above_keyboard_%d" % int(kb), field.get_global_rect().end.y <= view_h - kb + 0.5 and field.get_global_rect().position.y >= -0.5,
			"%s view %s kb %s" % [field.get_global_rect(), view_h, kb])
	lg.kb_height_override = 0.0
	for i in 4:
		await process_frame
	ok("keyboard_gone_spacer_gone", lg.kb_spacer.custom_minimum_size.y == 0.0)
	lg.queue_free()


# Scanning the join QR: one go; a plain WIFI: QR: the old way
func qr_join() -> void:
	var plugin := FakePlugin.new()
	var lg := screen(plugin)
	var prepared: Array = []
	lg.prepare_join = func(info: Dictionary, then: Callable): # main.gd's stand-in: the game is there, go on
		prepared.append(info)
		then.call()
	var text := QR.join_text({"ssid": "Net", "password": "pw", "security": "WPA", "server": "192.168.49.1:7777", "room": "ABCD", "game": SHA_A, "name": "Ana"})
	lg._on_scanned(text)
	ok("qr_prepares_the_game", prepared.size() == 1 and prepared[0].game == SHA_A and prepared[0].room == "ABCD" and prepared[0].name == "Ana" and prepared[0].server == "192.168.49.1:7777", str(prepared))
	ok("qr_joins_its_wifi", plugin.joined.size() == 1 and plugin.joined[0][0] == "Net" and plugin.joined[0][1] == "pw", str(plugin.joined))
	plugin.wifi_joined.emit("192.168.49.1")
	ok("qr_joins_its_room_on_its_server", lg.waiting and lg._look_host.host == "192.168.49.1" and lg._look_host.room == "ABCD" and lg._play_room == "ABCD", str(lg._look_host))
	ok("qr_names_the_host_while_waiting", lg.wait_title.text == "Waiting for Ana to enter the game", lg.wait_title.text)
	lg._cancel_wait()
	# the COOP: variant (no Wi-Fi): straight to the server
	prepared.clear()
	lg._on_scanned(QR.join_text({"server": "10.0.0.5:7777", "room": "WXYZ", "game": SHA_A, "name": "Ben"}))
	ok("coop_qr_joins_without_wifi", prepared.size() == 1 and lg.waiting and lg._look_host.host == "10.0.0.5" and lg._look_host.room == "WXYZ" and plugin.joined.size() == 1, str(prepared))
	lg._cancel_wait()
	# plain WIFI: QR (today's behaviour): no game asked, the gateway's only room
	prepared.clear()
	lg._on_scanned("WIFI:S:Plain;T:WPA;P:secret;;")
	ok("plain_wifi_qr_keeps_old_way", prepared.is_empty() and plugin.joined.size() == 2 and plugin.joined[1][0] == "Plain", str(plugin.joined))
	plugin.wifi_joined.emit("192.168.49.1")
	ok("plain_wifi_qr_joins_the_only_room", lg.waiting and lg._play_room == "ANY" or lg.waiting and lg._look_host.room == "", str(lg._look_host))
	lg._cancel_wait()
	lg._on_scanned("not a qr")
	ok("bad_qr_does_not_join", not lg.waiting and prepared.is_empty())
	lg.queue_free()


# The page opens with the code field ready to type, unless a controller is in use
class PadHolder extends Control:
	var gamepad := {"in_use": true}


func wifi_after_cancel() -> void:
	var plugin := FakePlugin.new()
	var lg := screen(plugin)
	lg._on_scanned("WIFI:S:Plain;T:WPA;P:secret;;")
	lg._cancel_wait() # Android had already sent its answer
	plugin.wifi_joined.emit("192.168.49.1")
	ok("wifi_answer_after_cancel_is_ignored", not lg._wifi_held and not lg.waiting, str([lg._wifi_held, lg.waiting]))
	lg.queue_free()
	await process_frame


func code_focus() -> void:
	var lg := screen()
	await process_frame
	await process_frame
	ok("code_field_has_the_keyboard_on_open", lg.room_edit.has_focus() and lg.room_edit.is_editing())
	lg.queue_free()
	await process_frame
	var holder := PadHolder.new()
	root.add_child(holder)
	lg = LocalGame.new()
	lg.join_only = true
	lg.margins_override = [0, 0, 0, 0]
	lg.setup(func() -> String: return "", func(_i): pass, "", null)
	holder.add_child(lg)
	await process_frame
	await process_frame
	ok("a_controller_in_use_keeps_the_focus_off_the_field", not lg.room_edit.has_focus())
	holder.queue_free()


# A typed code: the device that holds it answers over the Wi-Fi (a fake beacon here); a wrong one is said, after a bounded search
func code_search() -> void:
	var beacon := LanBeacon.new()
	beacon.listen(0, 45999, "127.0.0.1", false)
	beacon.lookup = func(code: String) -> Dictionary: return {"game": SHA_A, "name": "Ana", "key": "KEYKEYKEY23456"} if code == "ROOM42" else {}
	var lg := screen()
	lg.find_port = beacon.port()
	lg.join_port = 45999
	lg.find_to = PackedStringArray(["127.0.0.1"])
	lg.find_limit_s = 1.5
	var prepared: Array = []
	lg.prepare_join = func(info: Dictionary, _then: Callable): prepared.append(info)
	lg.room_edit.text = "room42"
	lg._room_edited()
	lg._join_typed()
	ok("search_shows_it_searches", lg.searching and lg.wait_box.visible and lg.wait_title.text.contains("ROOM42"), lg.wait_title.text)
	var t_end := Time.get_ticks_msec() + 4000
	while prepared.is_empty() and Time.get_ticks_msec() < t_end:
		beacon.poll()
		await process_frame
	ok("code_found_by_the_beacon", prepared.size() == 1 and prepared[0].game == SHA_A and prepared[0].name == "Ana" and prepared[0].server == "127.0.0.1:45999" and prepared[0].room == "ROOM42", str(prepared))
	ok("typed_code_gets_the_join_secret_from_the_beacon", prepared.size() == 1 and str(prepared[0].get("key", "")) == "KEYKEYKEY23456", str(prepared))
	ok("search_ends_when_found", not lg.searching and lg._find == null)
	# a code nobody holds
	lg.queue_free()
	lg = screen()
	lg.find_port = beacon.port()
	lg.join_port = 45999
	lg.find_to = PackedStringArray(["127.0.0.1"])
	lg.find_limit_s = 1.0
	lg.room_edit.text = "NOPE9"
	lg._join_typed()
	ok("wrong_code_searches_first", lg.searching)
	var t0 := Time.get_ticks_msec()
	while lg.searching and Time.get_ticks_msec() < t0 + 5000:
		beacon.poll()
		await process_frame
	var took := Time.get_ticks_msec() - t0
	ok("wrong_code_search_is_bounded", not lg.searching and took < 3000, str(took))
	ok("wrong_code_message", lg.wait_title.text == "No game with the code NOPE9" and lg.look_again.visible and lg.fail.text().contains("hotspot") and lg.fail.text().contains("same Wi-Fi"), lg.wait_title.text + " / " + lg.fail.text())
	lg.request_back()
	ok("back_returns_to_the_field", lg.main_box.visible and not lg.wait_box.visible and not lg.searching)
	lg.room_edit.text = ""
	lg._join_typed()
	ok("empty_code_asks_for_one", not lg.searching and lg.join_status.text.contains("Type the code"), lg.join_status.text)
	# no discovery at all (find_port 0): the answer is immediate, not a hang
	lg.find_port = 0
	lg.room_edit.text = "ABCD"
	lg._join_typed()
	for i in 4:
		await process_frame
	ok("no_discovery_says_not_found", not lg.searching and lg.wait_title.text.begins_with("No game"), lg.wait_title.text)
	lg.queue_free()
	beacon.stop()


# A whole code starts the search by itself, once per code; not with the address of another home open
func code_auto() -> void:
	var lg := screen()
	lg.find_port = 0 # nothing answers: a search fails at once
	var type := func(text: String):
		lg.room_edit.text = text
		lg.room_edit.text_changed.emit(text)
	type.call("abc")
	ok("a_short_code_waits", not lg.searching and not lg.wait_box.visible)
	type.call("abcd")
	ok("a_whole_code_searches_by_itself", lg.wait_box.visible and lg._code == "ABCD", lg._code)
	for i in 4:
		await process_frame
	lg.request_back()
	type.call("abcd")
	ok("the_same_code_is_not_retried_by_itself", lg.main_box.visible and not lg.wait_box.visible)
	lg._join_typed()
	ok("join_still_retries_it", lg.wait_box.visible)
	for i in 4:
		await process_frame
	lg.request_back()
	type.call("abc")
	type.call("abce")
	ok("an_edited_code_searches_again", lg.wait_box.visible and lg._code == "ABCE", lg._code)
	for i in 4:
		await process_frame
	lg.request_back()
	(lg.code_box.find_child("far_box", true, false) as Control).show()
	type.call("wxyz")
	ok("with_the_address_open_nothing_starts", not lg.wait_box.visible and not lg.searching)
	var made: String = load("res://relay.gd").new()._new_code()
	ok("local_codes_have_the_length_looked_for", made.length() == 4, made)
	lg.queue_free()


# The host is ready: a code typed or scanned here goes in with no Join game tap; every other way in keeps the button
func straight_in() -> void:
	for how in ["typed", "scanned", "resumed", "no_game", "plain_wifi"]:
		var plugin := FakePlugin.new()
		var lg := screen(plugin)
		lg.find_port = 0
		lg.prepare_join = func(_info: Dictionary, then: Callable): then.call()
		var played: Array = []
		lg.play.connect(func(server: String, room: String): played.append([server, room]))
		var info := {"server": "10.0.0.5:7777", "room": "ABCD", "game": SHA_A, "name": "Ana", "ssid": ""}
		match how:
			"typed":
				lg._search_code("ABCD")
				lg.searching = false
				lg._proceed(info)
			"scanned":
				lg._on_scanned(QR.join_text(info))
			"resumed":
				lg.resume(info)
				await process_frame
			"no_game":
				lg._on_scanned(QR.join_text({"server": "10.0.0.5:7777", "room": "ABCD", "name": "Ana"}))
			"plain_wifi":
				lg._on_scanned("WIFI:S:Plain;T:WPA;P:secret;;")
				plugin.wifi_joined.emit("192.168.49.1")
		var waiting := lg.waiting
		lg._on_look({"state": "ready"})
		await process_frame
		await process_frame
		if how == "typed" or how == "scanned":
			ok(how + "_code_goes_in_with_no_tap", waiting and played.size() == 1 and not lg.join_game.visible, str([waiting, played]))
		else:
			ok(how + "_keeps_the_button", waiting and played.is_empty() and lg.join_game.visible, str([waiting, played]))
		lg.queue_free()


# On a wide view the column sits in the middle; the wait speaks of the partner, not of a seat number
func wide_and_words() -> void:
	var before := root.size
	root.size = Vector2i(1920, 1080)
	var lg := screen()
	lg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for i in 8:
		await process_frame
	var middle := lg.get_global_rect().get_center().x
	for c: Control in [lg.code_row, _button_named(lg, "Scan the QR") if _button_named(lg, "Scan the QR") != null else lg.code_row, _button_named(lg, "Playing from another home?")]:
		var r := c.get_global_rect()
		ok("column_centred_" + str(c.name if c.name != "" else "row").validate_node_name(), absf(r.get_center().x - middle) < 24.0 and r.size.x <= LocalGame.TEXT_MAX + 1.0, "%s middle %f" % [r, middle])
	lg.find_port = 0
	lg._join("10.0.0.5:7777", "ABCD")
	var said := lg.wait_title.text
	lg._on_look({"state": "ready"})
	said += " / " + lg.wait_title.text + " / " + str(LocalGame.give_up("waiting", false).title)
	ok("the_wait_speaks_of_your_partner", said.count("our partner") == 3 and not said.to_lower().contains("player 1"), said)
	lg.queue_free()
	root.size = before


# The wait that ends by itself names its button: a "Try again" left by an earlier failure goes back to "Look again"
func give_up_names_its_button() -> void:
	var lg := screen()
	lg.find_port = 0
	lg._join("10.0.0.5:7777", "ABCD")
	lg.look_again.text = Lang.t("Try again")
	lg._last_look = {"state": "waiting"}
	lg._give_up()
	ok("give_up_names_look_again", lg.look_again.visible and lg.look_again.text == Lang.t("Look again"), lg.look_again.text)
	lg.queue_free()


# The missing game: main.gd's prepare_join holds the join (then never runs) and the screen stays put; resume goes on from the top
func missing_game() -> void:
	var lg := screen()
	var asked: Array = []
	var ready := [false]
	lg.prepare_join = func(info: Dictionary, then: Callable):
		asked.append(info)
		if ready[0]:
			then.call()
	var info := {"server": "10.0.0.5:7777", "room": "ABCD", "game": SHA_A, "name": "Ana", "ssid": ""}
	lg._proceed(info)
	ok("missing_keeps_the_screen_on_the_field", asked.size() == 1 and not lg.waiting and lg.main_box.visible)
	ready[0] = true
	lg.resume(info)
	await process_frame
	await process_frame
	ok("resume_goes_on_after_the_add", asked.size() == 2 and lg.waiting and lg._look_host.room == "ABCD", str(asked.size()))
	lg.queue_free()


# Joining the same game again (hotspot, same Wi-Fi, code, QR) lands on the same save file: by the pair id, else by the only matching partner
func slot_reuse() -> void:
	var lib := RomLibrary.new()
	lib.dir = ROOT.path_join("roms_r")
	lib.saves_dir = ROOT.path_join("saves_r")
	lib.checkpoints_dir = ROOT.path_join("cps_r")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	var st := SlotStore.new(lib)
	var cfg := ConfigFile.new()
	var create := func(n: int, kind: String) -> String: return str(st.create(SHA_A, kind, n, {}).get("error", ""))
	# the first join knows the pair (QR or beacon): the slot keeps it at once
	var a := JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("10.0.0.2:7777", "", "", "0a1b2c3d", "Ana", SHA_A), create)
	ok("reuse_first_join_stores_the_pair", a.slot == 1 and not a.reused and st.get_slot(SHA_A, 1, cfg).get("pair") == "0a1b2c3d", str(a))
	# by code, QR or hotspot: the same pair is the same slot, the address of the latest route is kept
	var b := JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("192.168.49.1:7777", "", "", "0a1b2c3d", "Ana", SHA_A, "Phone"), create)
	ok("reuse_same_pair_same_slot", b.slot == 1 and b.reused and st.get_slot(SHA_A, 1, cfg).get("addr") == "192.168.49.1:7777", str(b))
	ok("reuse_makes_no_second_slot", not st.exists(SHA_A, 2, cfg))
	# every route ends in the same function with the same pair: the beacon, a typed code, a scanned QR and Continue all pick slot 1
	var by_beacon := JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("10.0.0.2:7777", "ROOM1", "K1", "0a1b2c3d", "Ana", SHA_A), create)
	var by_code := JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("10.0.0.2:7777", "ROOM1", "K1", "0A1B2C3D", "Ana", SHA_A), create)
	var by_qr := JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("192.168.49.1:7777", "ROOM1", "K1", "0a1b2c3d", "Ana", SHA_A, "Phone"), create)
	var by_continue := JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("10.0.0.2:7777", "ROOM1", "K2", "0a1b2c3d", "Ana", SHA_A), create)
	ok("routes_pick_the_same_slot", [by_beacon.slot, by_code.slot, by_qr.slot, by_continue.slot] == [1, 1, 1, 1] and by_beacon.reused and by_code.reused and by_qr.reused and by_continue.reused, str([by_beacon, by_code, by_qr, by_continue]))
	ok("routes_make_no_other_slot", not st.exists(SHA_A, 2, cfg))
	# another game of the same partner is another slot
	var c := JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("10.0.0.2:7777", "", "", "99887766", "Ana", SHA_A), create)
	ok("reuse_other_pair_other_slot", c.slot == 2 and not c.reused, str(c))
	# an older slot that never learnt its pair: the only guest slot with that partner, once
	var old := st.create(SHA_A, "together", 3, {})
	ok("reuse_old_slot_made", not old.has("error"), str(old))
	st.update(SHA_A, 3, {"role": "guest", "partner": "Bo", "addr": "10.0.0.9:7777"}, cfg)
	var d := JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("10.0.0.9:7777", "", "", "55443322", "Bo", SHA_A), create)
	ok("reuse_old_slot_by_partner", d.slot == 3 and d.reused and st.get_slot(SHA_A, 3, cfg).get("pair") == "55443322", str(d))
	# two older slots of one partner: never guessed
	st.create(SHA_A, "together", 4, {})
	st.update(SHA_A, 4, {"role": "guest", "partner": "Cy", "addr": "10.0.0.8:7777"}, cfg)
	st.create(SHA_A, "together", 5, {})
	st.update(SHA_A, 5, {"role": "guest", "partner": "Cy", "addr": "10.0.0.8:7777"}, cfg)
	ok("reuse_ambiguous_partner_is_not_guessed", JoinGame.resolve_slot(st, cfg, SHA_A, {"name": "Cy"}) == 0)
	# the host's own slot is never taken by a join
	st.create(SHA_A, "together", 6, {})
	st.update(SHA_A, 6, {"role": "host", "partner": "Di", "pair": "11112222"}, cfg)
	ok("reuse_never_the_host_slot", JoinGame.resolve_slot(st, cfg, SHA_A, {"name": "Di", "pair": "11112222"}) == 0)
	# the host makes the pair when the game exists, once
	var hp := JoinGame.host_pair(st, cfg, SHA_A, 4, false)
	ok("host_pair_made_and_stored", JoinGame.clean_pair(hp) == hp and hp != "" and st.get_slot(SHA_A, 4, cfg).get("pair") == hp, hp)
	ok("host_pair_kept", JoinGame.host_pair(st, cfg, SHA_A, 4, false) == hp and JoinGame.host_pair(st, cfg, SHA_A, 6, true) == "11112222")
	ok("host_pair_not_invented_over_checkpoints", JoinGame.host_pair(st, cfg, SHA_A, 5, true) == "")
	# the QR carries the pair, a junk one is dropped
	var w: Dictionary = QR.join_parse(QR.join_text({"ssid": "Phone", "password": "pw", "server": "192.168.49.1:7777", "room": "ABC", "pair": "0a1b2c3d", "game": SHA_A, "name": "Ana"}))
	ok("qr_carries_the_pair_and_the_wifi", w.pair == "0a1b2c3d" and w.password == "pw" and w.room == "ABC" and w.game == SHA_A, str(w))
	ok("qr_without_pair_reads_empty", QR.join_parse(QR.join_text({"server": "a:1", "room": "ABC"})).pair == "")
	ok("qr_junk_pair_dropped", QR.join_parse("COOP:V:1;A:a:1;R:ABC;I:zzzz;;").pair == "")


# The rules of a name, in one place (slot_store.gd), for what is typed and for what arrives
func name_rules() -> void:
	ok("name_accepts_accents_and_scripts", SlotStore.name_problem("Zoë Müller") == "" and SlotStore.name_problem("Nuño") == "" and SlotStore.name_problem("日本語の名前") == ""
		and SlotStore.name_problem("Привет мир") == "" and SlotStore.name_problem("مرحبا") == "" and SlotStore.name_problem("हिन्दी") == "" and SlotStore.name_problem("e\u0301cole") == "")
	ok("name_accepts_digits_and_punctuation", SlotStore.name_problem("R2: A & Bo's (x)!-_?,.") == "")
	ok("name_rejects_emoji", SlotStore.name_problem("Ana 😀") == "chars" and SlotStore.name_problem("🎮") == "chars" and SlotStore.name_problem("a\u200db") == "chars")
	ok("name_rejects_symbols", SlotStore.name_problem("Ana ♥") == "chars" and SlotStore.name_problem("a<b") == "chars" and SlotStore.name_problem("a™") == "chars"
		and SlotStore.name_problem("a@b") == "chars" and SlotStore.name_problem("a#1") == "chars")
	ok("name_rejects_over_24", SlotStore.name_problem("x".repeat(25)) == "long" and SlotStore.name_problem("x".repeat(24)) == "")
	ok("name_rejects_empty", SlotStore.name_problem("") == "empty" and SlotStore.name_problem("   ") == "empty")
	ok("name_problem_says_why", SlotStore.name_problem_text("empty") != "" and SlotStore.name_problem_text("long").contains("24") and SlotStore.name_problem_text("chars") != "" and SlotStore.name_problem_text("") == "")
	ok("clean_drops_emoji_and_symbols", SlotStore.clean_name("Ana 😀 ♥ Bo") == "Ana Bo" and SlotStore.clean_name("😀") == "" and SlotStore.clean_name("Zoë ™") == "Zoë")
	ok("clean_trims_collapses_and_cuts", SlotStore.clean_name("  a \t\n  b  ") == "a b" and SlotStore.clean_name("x".repeat(40)) == "x".repeat(24) and SlotStore.clean_name("日".repeat(30)).length() == 24)
	ok("clean_cut_leaves_no_trailing_space", not SlotStore.clean_name("a".repeat(23) + " bbb").ends_with(" "))
	# the store applies them on every write; a name with nothing left keeps the stored one
	var lib := RomLibrary.new()
	lib.dir = ROOT.path_join("roms_n")
	lib.saves_dir = ROOT.path_join("saves_n")
	lib.checkpoints_dir = ROOT.path_join("cps_n")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	var st := SlotStore.new(lib)
	var cfg := ConfigFile.new()
	st.create(SHA_A, "together", 1, {}, {"name": "Our 😀 run"})
	ok("create_cleans_the_name", st.get_slot(SHA_A, 1, cfg).get("name") == "Our run", str(st.get_slot(SHA_A, 1, cfg)))
	st.update(SHA_A, 1, {"name": "😀😀", "partner": "x".repeat(40)}, cfg)
	var r := st.get_slot(SHA_A, 1, cfg)
	ok("update_keeps_the_name_when_nothing_is_left", r.get("name") == "Our run" and r.get("partner") == "x".repeat(24), str(r))
	ok("rename_refuses_nothing_left", st.rename(SHA_A, 1, "🎮") == "empty_name" and st.get_slot(SHA_A, 1, cfg).get("name") == "Our run")
	# a name that arrives (the beacon, the QR) is cleaned before it is used
	var f := JoinGame.found("a:1", "R", "K", "0a1b2c3d", "Ana 😀", SHA_A, "", " Our   run 🎮 ")
	ok("found_cleans_what_arrives", f.name == "Ana" and f.gname == "Our run", str(f))


# The host owns the game's name: it reaches the guest's slot by the beacon or the QR, on a rejoin it asks nothing, a new pair asks for the partner's name
func game_name_sync() -> void:
	var lib := RomLibrary.new()
	lib.dir = ROOT.path_join("roms_g")
	lib.saves_dir = ROOT.path_join("saves_g")
	lib.checkpoints_dir = ROOT.path_join("cps_g")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	var st := SlotStore.new(lib)
	var cfg := ConfigFile.new()
	var create := func(n: int, kind: String) -> String: return str(st.create(SHA_A, kind, n, {}).get("error", ""))
	# the host's slot gives the name the beacon and the QR carry
	st.create(SHA_A, "together", 1, {}, {"name": "Our run"})
	ok("host_label_is_the_slots_name", JoinGame.host_label(st, cfg, SHA_A, 1) == "Our run")
	ok("qr_carries_the_game_name", QR.join_parse(QR.join_text({"server": "a:1", "room": "ABC", "gname": "Our run"})).gname == "Our run")
	var big := QR.join_parse(QR.join_text({"ssid": "Phone", "password": "pw", "server": "192.168.49.1:7777", "room": "ABC", "key": "KEYKEYKEYKEY12", "pair": "0a1b2c3d", "game": SHA_A, "name": "A".repeat(24), "gname": "G".repeat(24)}))
	ok("qr_still_fits_and_keeps_the_game", big.version == 1 and big.game == SHA_A and big.room == "ABC", str(big))
	# a first join of a pair: a new slot, not reused (the guest is asked for the partner's name), named as the host named it
	var first := JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("10.0.0.2:7777", "ROOM1", "K1", "0a1b2c3d", "Ana", SHA_A, "", "Our run"), create)
	var rec := st.get_slot(SHA_A, int(first.slot), cfg)
	ok("first_join_is_new_and_takes_the_hosts_name", not first.reused and rec.get("name") == "Our run" and rec.get("partner") == "Ana", str(first))
	# the guest chose its own name for the partner
	st.update(SHA_A, int(first.slot), {"partner": "Mum"}, cfg)
	# a rejoin of the known pair is reused (asks nothing) and keeps the partner name this device gave
	var again := JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("10.0.0.2:7777", "ROOM1", "K2", "0a1b2c3d", "Ana", SHA_A, "", "Our run"), create)
	ok("rejoin_asks_nothing", again.reused and again.slot == first.slot and st.get_slot(SHA_A, int(first.slot), cfg).get("partner") == "Mum", str(again))
	# the host renamed the game: the next connection (any route) brings it
	var renamed := JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("10.0.0.2:7777", "ROOM1", "K3", "0a1b2c3d", "Ana", SHA_A, "", "Better name"), create)
	ok("host_rename_reaches_the_guest", renamed.reused and st.get_slot(SHA_A, int(first.slot), cfg).get("name") == "Better name", str(st.get_slot(SHA_A, int(first.slot), cfg)))
	# a host that sends no name (older build) or one that is all symbols changes nothing
	JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("10.0.0.2:7777", "", "", "0a1b2c3d", "Ana", SHA_A), create)
	JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("10.0.0.2:7777", "", "", "0a1b2c3d", "Ana", SHA_A, "", "🎮🎮"), create)
	ok("no_name_keeps_the_stored_one", st.get_slot(SHA_A, int(first.slot), cfg).get("name") == "Better name")
	# the card menu: Rename is the host's
	ok("guest_game_is_not_renamable_here", SlotScreen.is_guest_game(st.get_slot(SHA_A, int(first.slot), cfg)) and not SlotScreen.is_guest_game(st.get_slot(SHA_A, 1, cfg)))
	# the beacon answer carries the name for a room code and for a pair
	var beacon := LanBeacon.new()
	beacon.lookup = func(_code: String) -> Dictionary: return {"game": SHA_A, "name": "Host", "pair": "0a1b2c3d", "key": "K", "gname": "Better name"}
	ok("beacon_has_the_gname_field", beacon.lookup.call("R").gname == "Better name")


# The first join's save file, the rules it takes, the host's file, and what is left alone
func slots() -> void:
	var lib := RomLibrary.new()
	lib.dir = ROOT.path_join("roms")
	lib.saves_dir = ROOT.path_join("saves")
	lib.checkpoints_dir = ROOT.path_join("cps")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	var st := SlotStore.new(lib)
	var cfg := ConfigFile.new()
	var made := JoinGame.join(st, cfg, SHA_A, "Emerald", {"name": "Ana", "server": "192.168.49.1:7777", "pair": ""},
		func(n: int, kind: String) -> String: return str(st.create(SHA_A, kind, n, {}).get("error", "")))
	var rec := st.get_slot(SHA_A, 1, cfg)
	ok("join_slot_made_first_free", made.get("slot") == 1 and rec.get("kind") == "together", str(made))
	ok("join_slot_named_after_the_game", rec.get("name") == "Emerald", str(rec.get("name")))
	ok("join_slot_partner_role_address", rec.get("partner") == "Ana" and rec.get("role") == "guest" and rec.get("addr") == "192.168.49.1:7777" and not rec.has("pair"), str(rec))
	var made2 := JoinGame.join(st, cfg, SHA_A, "Emerald", {"name": "Bo", "server": "x:1", "pair": "0000aa01"}, func(n: int, kind: String) -> String: return str(st.create(SHA_A, kind, n, {}).get("error", "")))
	ok("second_join_takes_the_next_free", made2.get("slot") == 2 and st.get_slot(SHA_A, 2, cfg).get("pair") == "0000aa01")
	# all six taken: no slot is made, the sentence says so (main.gd shows the replace prompt first)
	for n in range(3, 7):
		st.create(SHA_A, "alone", n, {})
	var full := JoinGame.join(st, cfg, SHA_A, "Emerald", {"name": "Zed"}, func(_n: int, _k: String) -> String: return "")
	ok("full_slots_make_nothing", full.has("error") and full.error.contains("full"), str(full))
	# the host's file
	JoinGame.note_guest(st, cfg, SHA_A, 3, "Bea")
	var h := st.get_slot(SHA_A, 3, cfg)
	ok("host_slot_learns_guest", h.get("partner") == "Bea" and h.get("role") == "host" and not h.has("name"), str(h))
	st.rename(SHA_A, 4, "Our run")
	st.update(SHA_A, 4, {"partner": "Mum"}, cfg)
	JoinGame.note_guest(st, cfg, SHA_A, 4, "Cy", "pp")
	var h4 := st.get_slot(SHA_A, 4, cfg)
	ok("host_slot_keeps_the_names_it_was_given", h4.get("name") == "Our run" and h4.get("partner") == "Mum" and h4.get("pair") == "pp", str(h4))
	JoinGame.note_pair(st, cfg, SHA_A, 3, "q9")
	ok("pair_noted_for_continue", st.get_slot(SHA_A, 3, cfg).get("pair") == "q9")
	# shared rules are copied as the guest takes them from the host; personal settings stay (settings.take_shared)
	var settings := Settings.new()
	settings.bind_slot(st, SHA_A, 1, "together", cfg)
	var shared_key := ""
	var personal_key := "own_text_speed"
	for k in settings.values:
		var e := settings.entry(str(k))
		if shared_key == "" and not e.is_empty() and Settings.owner_of_entry(e) == Settings.OWNER_SLOT and not str(k).begins_with("own_") and typeof(settings.values[k]) == TYPE_BOOL:
			shared_key = str(k)
	var before_personal: Variant = settings.values.get(personal_key)
	var host_rules := {personal_key: "zzz"}
	if shared_key != "":
		host_rules[shared_key] = not bool(settings.values[shared_key])
	var changed := settings.take_shared(host_rules)
	ok("shared_rules_copied", shared_key != "" and changed.has(shared_key) and settings.values[shared_key] == host_rules[shared_key], "%s %s" % [shared_key, changed])
	ok("personal_settings_untouched", not changed.has(personal_key) and settings.values.get(personal_key) == before_personal, str(changed))
	settings.unbind(cfg)


# The joiner's name travels with its look at the host's relay, which keeps it for its save file once that device takes a seat
func relay_name() -> void:
	var relay := Relay.new()
	relay.single_room_join = true
	relay.listen(0, "127.0.0.1")
	var code := relay.reserve_room()
	ok("relay_holds_the_room", relay.has_room(code) and relay.guest_name(code) == "")
	var probe := LocalGame.Probe.new("127.0.0.1", relay.port(), code, 2000, "Bea")
	var t_end := Time.get_ticks_msec() + 4000
	while probe.result.is_empty() and Time.get_ticks_msec() < t_end:
		relay.poll()
		probe.poll()
		await process_frame
	for i in 5:
		relay.poll()
		await process_frame
	ok("a_look_alone_is_no_guest", relay.guest_name(code) == "", str(probe.result))
	# The game then takes its seat from the same device, without a name of its own
	var game := StreamPeerTCP.new()
	game.connect_to_host("127.0.0.1", relay.port())
	var sent := false
	t_end = Time.get_ticks_msec() + 4000
	while relay.guest_name(code) == "" and Time.get_ticks_msec() < t_end:
		game.poll()
		if not sent and game.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			game.put_data((JSON.stringify({"t": "join", "room": "%s~%s" % [code, relay.room_key(code)]}) + "\n").to_utf8_buffer())
			sent = true
		relay.poll()
		await process_frame
	game.disconnect_from_host()
	ok("relay_keeps_the_guest_name", relay.guest_name(code) == "Bea", str(probe.result))
	ok("relay_unknown_room", not relay.has_room("NOPE") and relay.guest_name("NOPE") == "")
	relay.stop()


func _button_named(n: Node, text: String) -> Button:
	for c in n.find_children("*", "Button", true, false):
		if (c as Button).text == text and c.is_visible_in_tree():
			return c
	return null


func _labels(n: Node) -> String:
	var out := ""
	for c in n.find_children("*", "Label", true, false):
		if c.is_visible_in_tree():
			out += (c as Label).text + "\n"
	return out


func _wipe(path_: String) -> void:
	if not DirAccess.dir_exists_absolute(path_):
		return
	for d in DirAccess.get_directories_at(path_):
		_wipe(path_.path_join(d))
	for f in DirAccess.get_files_at(path_):
		DirAccess.remove_absolute(path_.path_join(f))
	DirAccess.remove_absolute(path_)
