# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "notices_report" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): the notice dialogs and the report flow.
# Prints "UI name=ok|FAIL detail" and "UI done failed=N". COOP_PORTAL_CFG must point to a scratch cfg: the checks write settings.
extends "res://tests/ui/ui_base.gd"

func notices_dialogs() -> void:
	var host := Control.new()
	root.add_child(host)
	var ids: Array = Notices.IDS
	ok("notices_cover_the_audit", ids.size() == 60 and ids.has("D58") and ids.has("D57") and ids.has("D56") and ids.has("D55") and ids.has("D54") and ids.has("D53") and ids.has("D52") and ids.has("D50") and ids.has("D45") and ids.has("D46") and ids.has("D49") and not ids.has("D44") and ids.has("D41") and ids.has("D42") and ids.has("D43") and ids.has("D1") and ids.has("D39") and ids.has("D40") and ids.has("N3"), str(ids.size()))
	for id: String in ids:
		var sp := Notices.spec(id, {})
		var strong: int = sp.actions.filter(func(a): return a.kind == "primary" or a.kind == "danger").size()
		var cancels: int = sp.actions.filter(func(a): return a.cancel).size()
		ok("notice_%s_shape" % id, sp.title != "" and (sp.body != "" or ["N3", "D35", "D56"].has(id)) and not sp.actions.is_empty() and strong <= 1 and cancels <= 1,
			"%s %s %d %d" % [sp.title, sp.actions.size(), strong, cancels])
		var acted := true
		var texts := {}
		for a: Dictionary in sp.actions:
			texts[a.text] = true
			var hit: Array = []
			var hs := {}
			for b: Dictionary in sp.actions:
				hs[b.key] = func(): hit.append(b.key)
			var d := Notices.open(id, host, {}, hs)
			await process_frame
			var btn := button(d, a.text)
			if btn == null:
				acted = false
				clear_dialogs()
				await process_frame
				continue
			btn.pressed.emit()
			await process_frame
			if hit != [a.key]:
				acted = false
			clear_dialogs()
			await process_frame
		ok("notice_%s_buttons_act" % id, acted and texts.size() == sp.actions.size(), str(sp.actions.map(func(a): return a.text)))
		# Back, Esc and B press the cancel action (the first button when none is marked)
		var want: String = sp.actions[0].key
		for a: Dictionary in sp.actions:
			if a.cancel:
				want = a.key
		var seen: Array = []
		var hs2 := {}
		for b: Dictionary in sp.actions:
			hs2[b.key] = func(): seen.append(b.key)
		var d2 := Notices.open(id, host, {}, hs2)
		await process_frame
		var closed := ChoiceDialog.back()
		await process_frame
		ok("notice_%s_back_cancels" % id, closed and seen == [want] and open_dialogs().is_empty(), "%s %s" % [seen, want])
		clear_dialogs()
		await process_frame
	# details: the one button that copies them is on every dialog that carries them, and only then
	var withd := Notices.open("D2", host, {"details": "log line"}, {})
	await process_frame
	ok("notice_details_copy_button", button(withd, "Copy the details") != null)
	ok("notice_details_button_as_wide_as_a_stack", withd == null or (button(withd, "Copy the details").size_flags_horizontal == Control.SIZE_EXPAND_FILL) == withd._stacked)
	clear_dialogs()
	await process_frame
	var without := Notices.open("D2", host, {}, {})
	await process_frame
	ok("notice_no_details_no_copy_button", button(without, "Copy the details") == null)
	clear_dialogs()
	await process_frame
	host.queue_free()
	await process_frame

# The portal side of the plugin contract: the codes the Android plugin emits and the events the client will log (the Lua change is
# UI3b-lua), checked with fake codes.
func notices_contract() -> void:
	for code in Notices.REASONS:
		ok("reason_code_%s" % code, Notices.reason_code(code) == code and Notices.reason_code(code + "|what Android said") == code
			and Notices.reason_raw(code + "|what Android said") == "what Android said")
	ok("reason_code_unknown_is_other", Notices.reason_code("a sentence the old plugin sent") == "other" and Notices.reason_code("") == "other")
	ok("reason_raw_empty_without_bar", Notices.reason_raw("declined") == "")
	for code in ["permission", "incompatible", "no_activity", "other", "timeout"]:
		ok("hotspot_body_%s" % code, Notices.hotspot_body(code) != "" and Notices.join_body(code) != "")
	ok("hotspot_bodies_differ", Notices.hotspot_body("permission") != Notices.hotspot_body("incompatible"))
	# events
	var line := '@@coop-event {"code":"no_room","room":"AB12","junk":"x"}'
	ok("event_parsed", Portal.parse_event(line) == {"code": "no_room", "room": "AB12"}, str(Portal.parse_event(line)))
	ok("event_unknown_code_ignored", Portal.parse_event('@@coop-event {"code":"new_thing"}').is_empty())
	ok("event_bad_json_ignored", Portal.parse_event("@@coop-event {nope").is_empty() and Portal.parse_event("a plain line").is_empty())
	ok("event_long_text_is_cut", str(Portal.parse_event('@@coop-event {"code":"no_room","room":"%s"}' % "x".repeat(300)).room).length() == 80)
	ok("event_no_room", Notices.from_event({"code": "no_room", "room": "AB12"}) == {"id": "D14", "p": {"room": "AB12"}})
	var samples := {"no_room": {"room": "AB12"}, "room_full": {"room": "AB12"}, "server_full": {}, "server_refused": {"reason": "x"}, "lost_server": {},
		"peer_busy": {"slot": 2}, "load_failed": {"why": "x", "id": "s1"}, "lost_no_save": {"fail": true}, "saves_differ": {"mine": 3, "theirs": 4},
		"load_asked": {"who": "Ana", "label": "Slot 1"}, "not_possible": {"op": "load", "why": "no_save"}, "refused": {"why": "host_only", "name": "Capture"}}
	for code in Portal.EVENT_CODES:
		var ev := Portal.parse_event("@@coop-event " + JSON.stringify(merge({"code": code}, samples.get(code, {}))))
		var m := Notices.from_event(ev)
		ok("event_%s_maps" % code, ev.get("code", "") == code and (m.has("id") or m.has("note")) and (not m.has("id") or Notices.spec(m.id, m.p).title != ""), str(m))
	var said := {}
	for reason in ["too_many_attempts", "too_many_connections", "too_many_rooms", "queue_full", "room_idle", "rate_limited", "a_new_one"]:
		said[str(Notices.from_event({"code": "server_refused", "reason": reason}).get("note", ""))] = true
	ok("event_refusals_have_their_own_text", said.size() == 7 and not said.has(""), str(said.keys()))
	ok("leaving_does_not_say_the_partner_waits", not Notices.spec("D34", {}).body.contains("waits") and Notices.spec("D34", {"menu": true}).body.contains("waits"))
	ok("quitting_with_a_partner_names_what_may_be_lost", Notices.spec("D34", {"menu": true}).body.contains("START > SAVE") and not Notices.spec("D34", {}).body.contains("START > SAVE"))
	var menu := Notices.spec("D34", {"menu": true, "local": true}) # a Local game has no code to type to come back
	ok("local_quit_sends_back_through_continue", menu.body.contains("Continue") and not menu.body.contains("same code") and menu.body.contains("START > SAVE"), menu.body)
	var left_room := Notices.spec("D34", {"local": true})
	ok("local_leave_sends_back_through_continue", left_room.body.contains("quit to the menu") and left_room.body.contains("Continue") and not left_room.body.contains("same code"), left_room.body)
	var local_drop := Notices.spec("D17", {"local": true})
	ok("local_drop_names_the_partner_not_a_server", local_drop.title == "Lost the connection to your partner" and not local_drop.body.contains("server") and local_drop.body.contains("Continue"), local_drop.body)
	ok("online_drop_keeps_the_server_words", Notices.spec("D17").title == "Lost the connection to the server")
	for id: String in ["D17", "D33"]: # both offer to quit with one press, and quitting saves nothing in the game
		var drop: String = Notices.spec(id, {"code": "other"}).body
		ok("a_lost_connection_never_promises_saved_progress_" + id, drop.contains("START > SAVE") and not drop.contains("is saved"), drop)
	ok("event_full_room_does_not_count_players", not Notices.spec("D15", {"room": "AB12"}).title.contains("two"))
	ok("event_samples_cover_every_code", samples.size() == Portal.EVENT_CODES.size())
	ok("event_refused_texts", Notices.refused_text("host_only", "Capture") == "Only the host can change Capture." and Notices.refused_text("rnd_fixed", "x") != ""
		and Notices.refused_text("reunite_first", "x") != "" and Notices.refused_text("a code from the future", "x") == "")
	ok("event_not_possible_texts", Notices.not_possible("load", "no_save") != Notices.not_possible("save", "no_save") and Notices.not_possible("load", "busy") == "That is not possible right now.")
	# the room field cannot hold a bad code (audit row 6, removed), and the server field says what is wrong inline
	ok("room_filter", Portal.filter_room(" ab-12!x ") == "AB12X" and Portal.filter_room("abcdefghijkl") == "ABCDEFGH" and Portal.room_ready("ab12") and not Portal.room_ready("") and not Portal.room_ready("ab-1"), Portal.filter_room(" ab-12!x "))
	# the library reasons that drive the dialogs
	var hl = HackLibrary.new()
	hl.index_dir = "user://check_ui_no_hacks"
	var gone: Dictionary = hl.image(RomLibrary.new(), "0".repeat(40))
	ok("hack_gone_reason", gone.has("error") and gone.get("reason", "") == "gone") # audit row 17: a hack that vanished is handled silently by the list refresh

func merge(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := a.duplicate()
	out.merge(b)
	return out

# A controller's A: pressed and let go through the real input path
func press_accept(g: Node) -> void:
	var a := (g.bindings_for(g.active_guid())["A"] as String).split(":") # the button that is A in the game is "yes" in the menus
	for down in [true, false]:
		var e := InputEventJoypadButton.new()
		e.button_index = int(a[1])
		e.pressed = down
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		await process_frame

func notices_in_the_app() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	ok("lobby_has_no_error_label", not ("error_label" in main) and main.info_label != null and not main.info_label.visible) # audit rows 7 and 12, removed
	for t in [["unsupported", "D4"], ["save_failed", "D6"], ["unreadable", "D5"]]:
		main._rom_problem({"error": "x", "reason": t[0]}, "user://a.gba")
		await process_frame
		ok("rom_problem_%s" % t[0], dlg_named(t[1]) != null, str(open_dialogs().map(func(d): return d.name)))
		clear_dialogs()
		await process_frame
	for t in [["unreadable", "D5"], ["save_failed", "D6"], ["no_rom", "D8"], ["other_rom", "D9"], ["unsupported_hack", "N1"], ["bad_patch", "D7"]]:
		main._patch_problem({"error": "x", "reason": t[0]}, "user://a.ips")
		await process_frame
		ok("patch_problem_%s" % t[0], dlg_named(t[1]) != null, str(open_dialogs().map(func(d): return d.name)))
		clear_dialogs()
		await process_frame
	# what add_patch found out about the file reaches the dialog
	for t in [["other_rom", "needs", "XYZ Version"], ["other_rom", "why", "Only another patch helps."], ["bad_patch", "why", "That patch did not finish."]]:
		main._patch_problem({"error": "x", "reason": t[0], t[1]: t[2]}, "user://a.ips")
		await process_frame
		var said := dlg_text(dlg_named("D9" if t[0] == "other_rom" else "D7"))
		ok("patch_problem_says_%s_%s" % [t[0], t[1]], said.contains(t[2]), said)
		clear_dialogs()
		await process_frame
	var core := FakeCore.new()
	main.core = core
	main.touch = true
	main._game_screen()
	await process_frame
	main.status = {"partner": false}
	main._ask_leave()
	await process_frame
	ok("leave_alone_does_not_ask", open_dialogs().is_empty() and core.lua.has("coop.leave()"), str(core.lua))
	core.lua.clear()
	main.status = {"partner": true}
	main._ask_leave()
	await process_frame
	ok("leave_with_a_partner_asks", dlg_named("D34") != null and core.lua.is_empty())
	button(dlg_named("D34"), "Stay").pressed.emit()
	await process_frame
	ok("leave_stay_keeps_the_game", core.lua.is_empty() and open_dialogs().is_empty())
	main._ask_leave()
	await process_frame
	button(dlg_named("D34"), "Leave").pressed.emit()
	await process_frame
	ok("leave_confirmed_leaves", core.lua.has("coop.leave()"))
	main.playing_local = true
	for asking: Callable in [main._ask_leave, main.flow_ctl._ask_quit]:
		asking.call()
		await process_frame
		ok("a_local_game_asks_with_its_own_words", dlg_named("D34") != null and dlg_text(dlg_named("D34")).contains("Continue"), "" if dlg_named("D34") == null else dlg_text(dlg_named("D34")))
		clear_dialogs()
		await process_frame
	main.playing_local = false
	main._on_event({"code": "load_asked", "who": "Ana", "label": "Slot 2"})
	await process_frame
	ok("load_asked_opens_d22", dlg_named("D22") != null and dlg_text(dlg_named("D22")).contains("Slot 2"), dlg_text(dlg_named("D22")))
	# the player was pressing A for the game: neither that press nor the ones right after it may load the partner's save
	ok("load_asked_starts_on_not_now", root.gui_get_focus_owner() == button(dlg_named("D22"), "Not now"), str(root.gui_get_focus_owner()))
	var saves_before := core.lua.size()
	for i in 4:
		await press_accept(main.gamepad)
	ok("load_asked_ignores_the_game_s_presses", dlg_named("D22") != null and core.lua.size() == saves_before, str(core.lua))
	main.gamepad.mask = 1 # A held on the controller
	await process_frame
	await process_frame
	ok("a_question_keeps_the_buttons_from_the_game", core.frames > 0 and core.keys == 0, "frames %d keys %d" % [core.frames, core.keys])
	main.gamepad.mask = 0
	await create_timer(1.2).timeout
	button(dlg_named("D22"), "Load it").grab_focus()
	await press_accept(main.gamepad)
	ok("load_asked_answers_after_a_moment", dlg_named("D22") == null and core.lua.has("coop.cp_answer(true)"), "%s focus %s %s" % [dlg_named("D22"), root.gui_get_focus_owner(), core.lua])
	main._on_event({"code": "load_asked", "who": "Ana", "label": "Slot 2"})
	await process_frame
	main.gamepad.mask = 1 # the press that answers is still down when the question has gone
	await process_frame
	button(dlg_named("D22"), "Load it").pressed.emit()
	await process_frame
	await process_frame
	ok("the_answering_press_is_not_for_the_game", core.keys == 0, str(core.keys))
	main.gamepad.mask = 0
	await process_frame
	await process_frame
	main.gamepad.mask = 1
	await process_frame
	await process_frame
	ok("the_next_press_is_for_the_game", core.keys == 1, str(core.keys))
	main.gamepad.mask = 0
	main._on_event({"code": "load_asked", "who": "Ana", "label": "Slot 2"})
	await process_frame
	ChoiceDialog.back()
	await process_frame
	ok("load_asked_back_is_not_now", open_dialogs().is_empty())
	main._on_event({"code": "no_room", "room": "ZZ99"})
	await process_frame
	ok("event_no_room_opens_d14", dlg_named("D14") != null and dlg_text(dlg_named("D14")).contains("ZZ99"))
	main._on_event({"code": "no_room", "room": "YY88"}) # asked again: the newer one takes its place, nothing piles up
	await process_frame
	ok("event_refusal_replaces_never_stacks", ChoiceDialog.pending().size() == 1 and dlg_text(ChoiceDialog.current()).contains("YY88"), str(ChoiceDialog.pending().size()))
	clear_dialogs()
	main.queue_free()
	await process_frame


# ---- Version, report, restore, .sav import, prefs in the export ---------------------------------------------------------------------

# A 128 KiB flash image that holds a saved game (the signature in a sector), the rest a pattern
func fake_sav(seed: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(131072)
	for i in b.size():
		b[i] = (i * 5 + seed) & 0xFF
	b.encode_u32(0xFF8, 0x08012025)
	return b

func text_bytes(s: String) -> PackedByteArray:
	return s.to_utf8_buffer()

func report_checks() -> void:
	var root_dir := "user://check_bt3"
	wipe_tree(root_dir)
	DirAccess.make_dir_recursive_absolute(root_dir)

	# -- the version: build.txt, no build.txt, no git ----------------------------------------------------------------------------------
	put(root_dir + "/in/build.txt", text_bytes("812 abc1234\n"))
	var with_file := BuildInfo.read(root_dir + "/in/build.txt", "")
	ok("version_from_build_txt", with_file.build == 812 and with_file.hash == "abc1234" and not with_file.dev, str(with_file))
	ok("version_label_with_build_txt", BuildInfo.text(with_file) == Lang.t("Version %d (%s)") % [812, "abc1234"] and BuildInfo.line(with_file) == "Build: 812 (abc1234)", BuildInfo.text(with_file))
	put(root_dir + "/in/build_nohash.txt", text_bytes("7"))
	ok("version_without_a_hash", BuildInfo.text(BuildInfo.read(root_dir + "/in/build_nohash.txt", "")) == Lang.t("Version %d") % 7)
	put(root_dir + "/in/build_junk.txt", text_bytes("hello world"))
	var none := BuildInfo.read(root_dir + "/in/missing.txt", "")
	ok("version_dev_without_git", none.dev and none.build == 0 and BuildInfo.text(none) == "dev" and BuildInfo.line(none) == "Build: dev", str(none))
	ok("version_junk_file_is_dev", BuildInfo.read(root_dir + "/in/build_junk.txt", "").dev)
	var from_git := BuildInfo.read(root_dir + "/in/missing.txt", ProjectSettings.globalize_path("res://"))
	ok("version_dev_with_git", from_git.dev and (from_git.hash == "" or BuildInfo.text(from_git) == "dev (%s)" % from_git.hash), str(from_git))
	ok("crash_report_starts_with_the_build", CrashLog.report("").begins_with(BuildInfo.line()), CrashLog.report("").left(60))
	var foot := ReportBundle.footer(UI.label("affiliation", "DimLabel"))
	var vl: Label = foot.find_child("version_label", true, false)
	ok("lobby_footer_shows_the_version", foot.name == "lobby_footer" and vl != null and vl.text == BuildInfo.text() and foot.get_child(0).text == "affiliation")
	foot.free()

	# -- a scratch library with one game, a save and checkpoints -----------------------------------------------------------------------
	var lib := RomLibrary.new()
	lib.dir = root_dir + "/roms"
	lib.saves_dir = root_dir + "/saves"
	lib.checkpoints_dir = root_dir + "/cps"
	var hl := HackLibrary.new()
	hl.index_dir = root_dir + "/hacks"
	hl.patches_dir = root_dir + "/patches"
	var rom_bytes := PackedByteArray()
	rom_bytes.resize(2000)
	for i in rom_bytes.size():
		rom_bytes[i] = (i * 3 + 1) & 0xFF
	var sha := RomLibrary.sha1_of(rom_bytes)
	put(lib.rom_path(sha), rom_bytes)
	var sav := fake_sav(3)
	put(lib.save_path(sha), sav)
	var other_sha := "1".repeat(40)
	put(lib.save_path(other_sha), fake_sav(9)) # another game's save travels too
	var cp := lib.checkpoints_path(sha)
	put(cp + "/index.json", text_bytes('{"slots":[1,2]}'))
	put(cp + "/one.ss", PackedByteArray([1, 2, 3, 4]))
	put(cp + "/two.ss", PackedByteArray([5, 6, 7]))
	var alone_sav := fake_sav(5) # The player's own slot (Alone) travels beside the pair's
	put(lib.save_path(sha, 2), alone_sav)
	var cp2 := lib.checkpoints_path(sha, 2)
	put(cp2 + "/index.json", text_bytes('{"solo":[1]}'))
	put(cp2 + "/solo-1.ss", PackedByteArray([8, 8, 8]))
	var cfg_path := root_dir + "/portal.cfg"
	var c0 := ConfigFile.new()
	c0.set_value("portal", "last_slot", 2)
	c0.set_value("settings", "capture", "one")
	c0.set_value("portal", "lang", "es")
	c0.save(cfg_path)
	var cfg_bytes := FileAccess.get_file_as_bytes(cfg_path)
	var clock_t := [1761912000]
	var b := ReportBundle.new(lib, hl)
	b.config_path = cfg_path
	b.selected = sha
	b.reports_dir = root_dir + "/reports"
	b.backups_dir = root_dir + "/backups"
	b.platform = "linux"
	b.clock = func(): return clock_t[0]

	# -- the bundle: what is in it, and what never is ----------------------------------------------------------------------------------
	var built := b.build()
	ok("report_built", built.has("path") and FileAccess.file_exists(built.path) and built.name.begins_with("tetherwalk-report-") and built.name.ends_with(".zip"), str(built))
	var rd := b.read_zip(built.path)
	var names: Array = rd.files.keys() if rd.has("files") else []
	ok("report_holds_the_files", names.has("manifest.json") and names.has("saves/%s.sav" % sha) and names.has("saves/%s.sav" % other_sha) and names.has("portal.cfg") and names.has("crash.txt")
		and names.has("checkpoints/%s/index.json" % sha) and names.has("checkpoints/%s/one.ss" % sha) and names.has("checkpoints/%s/two.ss" % sha)
		and names.has("saves/%s.solo.sav" % sha) and names.has("checkpoints/%s.solo/index.json" % sha) and names.has("checkpoints/%s.solo/solo-1.ss" % sha), str(names))
	ok("report_never_holds_a_rom", not names.any(func(n): return n.ends_with(".gba") or n.ends_with(".ips") or n.ends_with(".ups") or n.ends_with(".bps") or n.ends_with(".png")), str(names))
	var man: Dictionary = rd.manifest
	ok("report_manifest", man.format == 3 and man.slot == 2 and man.platform == "linux" and man.rom.sha1 == sha and man.rom.base_sha1 == sha and man.rom.hack == null and man.has("partner")
		and man.files.size() == names.size() - 1 and man.build_hash is String and man.time == "2025-10-31T12:00:00Z", str(man).left(300))
	var crash_txt: String = rd.files["crash.txt"].get_string_from_utf8()
	ok("report_crash_text_starts_with_the_build", crash_txt.begins_with(BuildInfo.line()), crash_txt.left(50))
	ok("report_saves_are_the_bytes", rd.files["saves/%s.sav" % sha] == sav and rd.files["portal.cfg"] == cfg_bytes and rd.files["saves/%s.solo.sav" % sha] == alone_sav)
	var slots_named := {}
	for e in man.files:
		slots_named[e.path] = e.get("slot", 0)
	ok("report_manifest_names_each_files_slot", slots_named["saves/%s.sav" % sha] == 1 and slots_named["saves/%s.solo.sav" % sha] == 2 and slots_named["checkpoints/%s/one.ss" % sha] == 1
		and slots_named["checkpoints/%s.solo/solo-1.ss" % sha] == 2 and slots_named["portal.cfg"] == 0 and slots_named["crash.txt"] == 0, str(slots_named))
	# a damaged or hostile zip is refused with a plain line
	put(root_dir + "/in/junk.zip", text_bytes("not a zip at all"))
	ok("report_junk_is_refused", b.plan_restore(root_dir + "/in/junk.zip").has("error"))
	var hostile := ZIPPacker.new()
	hostile.open(ProjectSettings.globalize_path(root_dir + "/in/hostile.zip"))
	hostile.start_file("../evil.txt")
	hostile.write_file(text_bytes("x"))
	hostile.close_file()
	hostile.close()
	ok("report_hostile_path_is_refused", b.read_zip(root_dir + "/in/hostile.zip").has("error"))
	# a bundle made by a newer format
	var newer := ZIPPacker.new()
	newer.open(ProjectSettings.globalize_path(root_dir + "/in/newer.zip"))
	newer.start_file("manifest.json")
	newer.write_file(text_bytes(JSON.stringify({"format": 4, "rom": {}, "files": []})))
	newer.close_file()
	newer.close()
	var nr := b.read_zip(root_dir + "/in/newer.zip")
	ok("report_newer_format_is_refused", nr.has("error") and nr.error.contains("newer"), str(nr))

	# -- restore: the round trip, byte for byte, then the undo -------------------------------------------------------------------------
	var plan := b.plan_restore(built.path)
	ok("restore_plan", plan.get("ok", false) == true and plan.has_save and plan.checkpoints == 2 and plan.has_cfg and plan.sha1 == sha
		and plan.has_save_alone and plan.checkpoints_alone == 1, str(plan.keys()))
	ok("restore_lines_name_what_is_replaced", b.restore_lines(plan).size() == 5 and b.restore_lines(plan)[1] == Lang.t("Together: checkpoints of %s: %d.") % [plan.name, 2]
		and b.restore_lines(plan)[2] == Lang.t("Alone: the save of %s.") % plan.name, str(b.restore_lines(plan)))
	var snapshot := {"sav": FileAccess.get_file_as_bytes(lib.save_path(sha)), "one": FileAccess.get_file_as_bytes(cp + "/one.ss"), "idx": FileAccess.get_file_as_bytes(cp + "/index.json"), "cfg": cfg_bytes}
	# wipe: the save and the checkpoints are gone, the settings differ, a stale checkpoint is there
	DirAccess.remove_absolute(lib.save_path(sha))
	DirAccess.remove_absolute(lib.save_path(sha, 2))
	for f in DirAccess.get_files_at(cp):
		DirAccess.remove_absolute(cp + "/" + f)
	for f in DirAccess.get_files_at(cp2):
		DirAccess.remove_absolute(cp2 + "/" + f)
	put(cp2 + "/stale-alone.ss", PackedByteArray([7]))
	put(cfg_path, text_bytes('[portal]\nlang="fr"\n'))
	put(cp + "/stale.ss", PackedByteArray([9]))
	var wiped_cfg := FileAccess.get_file_as_bytes(cfg_path)
	clock_t[0] += 60
	var done := b.apply_restore(plan)
	ok("restore_round_trip_bytes_identical", done.has("backup") and FileAccess.get_file_as_bytes(lib.save_path(sha)) == snapshot.sav and FileAccess.get_file_as_bytes(cp + "/one.ss") == snapshot.one
		and FileAccess.get_file_as_bytes(cp + "/index.json") == snapshot.idx and FileAccess.get_file_as_bytes(cfg_path) == snapshot.cfg and not FileAccess.file_exists(cp + "/stale.ss"), str(done))
	ok("restore_writes_the_alone_slot_too", FileAccess.get_file_as_bytes(lib.save_path(sha, 2)) == alone_sav and FileAccess.get_file_as_bytes(cp2 + "/solo-1.ss") == PackedByteArray([8, 8, 8])
		and not FileAccess.file_exists(cp2 + "/stale-alone.ss"))
	ok("restore_keeps_a_backup", done.has("backup") and DirAccess.dir_exists_absolute(b.backups_dir + "/" + done.backup) and b.latest_backup() == done.backup and FileAccess.file_exists(b.backups_dir + "/" + done.backup + "/undo.json"))
	var undone := b.undo_last()
	ok("restore_undo_puts_it_back", undone.get("cfg", false) == true and FileAccess.get_file_as_bytes(cfg_path) == wiped_cfg and not FileAccess.file_exists(lib.save_path(sha)) and not FileAccess.file_exists(lib.save_path(sha, 2)) and FileAccess.file_exists(cp2 + "/stale-alone.ss") and not FileAccess.file_exists(cp2 + "/solo-1.ss")
		and FileAccess.file_exists(cp + "/stale.ss") and not FileAccess.file_exists(cp + "/one.ss") and b.latest_backup() == "", str(undone))
	ok("restore_undo_twice_says_nothing_to_undo", b.undo_last().has("error"))

	# -- a bundle of a game this app does not have -------------------------------------------------------------------------------------
	var gone := ReportBundle.new(lib, hl)
	gone.config_path = cfg_path
	gone.reports_dir = root_dir + "/reports_gone"
	gone.backups_dir = b.backups_dir
	gone.selected = "2".repeat(40)
	gone.clock = b.clock
	clock_t[0] += 60
	put(lib.save_path(gone.selected), fake_sav(4))
	var gone_built := gone.build()
	var refused := b.plan_restore(gone_built.path)
	ok("restore_refuses_a_missing_rom", refused.has("error") and refused.has("missing"), str(refused))
	ok("restore_refusal_changes_nothing", FileAccess.get_file_as_bytes(cfg_path) == wiped_cfg and b.latest_backup() == "")
	# a hack's report: refused until its index is in the library, and it names the hack
	var hk: Dictionary = preload("res://rom_hacks.gd").HACKS[0]
	var hman := {"format": 1, "build": 1, "build_hash": "x", "platform": "linux", "lang": "es", "time": "2025-10-31T12:00:00Z",
		"rom": {"id": hk.id, "sha1": hk.sha1, "base_sha1": "4".repeat(40), "hack": hk.id, "patch_sha1": "5".repeat(40)}, "partner": {"build": null}, "files": []}
	var hz := ZIPPacker.new()
	hz.open(ProjectSettings.globalize_path(root_dir + "/in/hack.zip"))
	hz.start_file("manifest.json")
	hz.write_file(text_bytes(JSON.stringify(hman)))
	hz.close_file()
	hz.close()
	var hrefused := b.plan_restore(root_dir + "/in/hack.zip")
	ok("restore_refuses_a_missing_hack_and_names_it", hrefused.has("error") and hrefused.error.contains(hk.name), str(hrefused))

	# -- importing a .sav --------------------------------------------------------------------------------------------------------------
	put(lib.save_path(sha), snapshot.sav)
	var new_sav := fake_sav(77)
	put(root_dir + "/in/other.sav", new_sav)
	var sp := b.plan_sav(root_dir + "/in/other.sav")
	ok("sav_plan", sp.get("ok", false) == true and sp.had_save and sp.sha1 == sha, str(sp.keys()))
	put(root_dir + "/in/clock.sav", new_sav + PackedByteArray([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]))
	ok("sav_16_bytes_of_clock_accepted", b.plan_sav(root_dir + "/in/clock.sav").get("ok", false) == true)
	put(root_dir + "/in/small.sav", PackedByteArray([1, 2, 3]))
	var blank := PackedByteArray()
	blank.resize(131072)
	put(root_dir + "/in/blank.sav", blank)
	ok("sav_wrong_size_is_refused", b.plan_sav(root_dir + "/in/small.sav").has("error") and b.plan_sav(root_dir + "/in/small.sav").error.contains("128"))
	ok("sav_without_a_game_is_refused", b.plan_sav(root_dir + "/in/blank.sav").has("error"))
	var nogame := ReportBundle.new(lib, hl)
	ok("sav_needs_a_picked_game", nogame.plan_sav(root_dir + "/in/other.sav").has("error"))
	clock_t[0] += 60
	var applied := b.apply_sav(sp)
	ok("sav_import_writes_the_bytes", applied.has("backup") and FileAccess.get_file_as_bytes(lib.save_path(sha)) == new_sav)
	ok("sav_import_undo", b.undo_last().has("cfg") and FileAccess.get_file_as_bytes(lib.save_path(sha)) == snapshot.sav)

	# -- the screens: Send, Restore, Import, with their dialogs --------------------------------------------------------------------------
	BetaScope.active = false # the zip report is hidden by the release scope; these screens cover what the code keeps
	clear_dialogs()
	var share := FakeShare.new()
	var sc := SettingsScreen.new()
	root.add_child(sc)
	sc.bundle = b
	sc.share_plugin = share
	sc.save_picker = func(file_name: String, on_path: Callable): on_path.call(root_dir + "/in/picked-" + file_name)
	var picks := []
	sc.open_picker = func(_filter: String, on_path: Callable): on_path.call(picks[0])
	sc.setup(Settings.new(), ConfigFile.new(), cfg_path, {}, false)
	await process_frame
	var about: Node = sc.about_box
	ok("about_shows_the_version", about != null and about.find_child("about_version", true, false) != null and about.find_child("about_version", true, false).text == BuildInfo.text())
	ok("about_credits_pokelink", about != null and about.find_child("about_who", true, false) != null and about.find_child("about_who", true, false).text.ends_with("Pokélink themes: pokelink.app. Not affiliated."))
	ok("about_shows_the_radical_red_credit", about != null and about.find_child("about_radical_red_credit", true, false) != null and about.find_child("about_radical_red_credit", true, false).text == Tutorial.DISCLAIMER_AFFILIATION + " Radical Red is made by Soupercell and the Radical Red team. They are not affiliated with Tetherwalk; they only gave permission for Tetherwalk to support the hack. Tetherwalk does not include, host or link to Radical Red or its patch.")
	ok("about_offers_the_report_buttons", about.find_child("report_send", true, false) != null and about.find_child("report_restore", true, false) != null and about.find_child("sav_import", true, false) != null
		and about.find_child("restore_undo", true, false) == null)
	# Send: first says what goes, never the ROM
	about.find_child("report_send", true, false).pressed.emit()
	await process_frame
	var sd := dlg_named("report_send_dialog")
	ok("send_says_what_goes", sd != null and dlg_text(sd).contains(ReportBundle.contents_text()) and ReportBundle.contents_text().contains("never the ROM"), dlg_text(sd) if sd != null else "no dialog")
	sd.confirm()
	await process_frame
	ok("send_opens_the_share_sheet", share.calls.size() == 1 and share.calls[0][1] == "application/zip" and share.calls[0][0].ends_with(".zip") and dlg_named("report_shared_dialog") != null, str(share.calls))
	clear_dialogs()
	# the plugin says it cannot: the save dialog is offered with a plain line, and the file is written where picked
	share.answer = "old_android"
	sc.send_report()
	await process_frame
	dlg_named("report_send_dialog").confirm()
	await process_frame
	var fb := dlg_named("report_fallback_dialog")
	ok("send_falls_back_when_the_share_fails", share.calls.size() == 2 and fb != null and dlg_text(fb).contains(Lang.t("The share menu could not open. Save the file in your Downloads and send it from there.")), dlg_text(fb) if fb != null else "no dialog")
	fb.confirm()
	await process_frame
	var picked: Array = []
	for f in DirAccess.get_files_at(root_dir + "/in"):
		if f.begins_with("picked-tetherwalk-report-"):
			picked.append(f)
	ok("fallback_saves_the_zip_where_picked", picked.size() == 1 and dlg_named("report_saved_dialog") != null and b.read_zip(root_dir + "/in/" + picked[0]).has("manifest"), str(picked))
	clear_dialogs()
	# no plugin at all (an old build, or a PC): the static call says so, and on a PC the save dialog opens at once
	ok("share_without_a_plugin_says_so", ReportBundle.share(built.path, null) == "no_plugin" and ReportBundle.share(built.path, RefCounted.new()) == "no_plugin")
	for f in picked:
		DirAccess.remove_absolute(root_dir + "/in/" + f)
	sc.share_plugin = null
	sc.send_report()
	await process_frame
	dlg_named("report_send_dialog").confirm()
	await process_frame
	var pc_saved := 0
	for f in DirAccess.get_files_at(root_dir + "/in"):
		if f.begins_with("picked-tetherwalk-report-"):
			pc_saved += 1
	ok("send_on_pc_goes_to_the_save_dialog", pc_saved == 1 and dlg_named("report_saved_dialog") != null and dlg_named("report_fallback_dialog") == null, str(pc_saved))
	clear_dialogs()
	# Restore through the screen: the confirmation names what is replaced; nothing changes before OK
	var restored_flags := []
	sc.restored.connect(func(cfg_changed: bool): restored_flags.append(cfg_changed))
	picks.append(built.path)
	put(cfg_path, text_bytes('[portal]\nlang="fr"\n'))
	DirAccess.remove_absolute(lib.save_path(sha))
	for f in DirAccess.get_files_at(cp): # none here before the restore: the undo takes the restored ones away
		DirAccess.remove_absolute(cp.path_join(f))
	DirAccess.remove_absolute(cp)
	about.find_child("report_restore", true, false).pressed.emit()
	await process_frame
	var rp := dlg_named("restore_plan_dialog")
	ok("restore_asks_first", rp != null and dlg_text(rp).contains(Lang.t("Together: the save of %s.") % plan.name) and dlg_text(rp).contains(Lang.t("Your settings.")) and dlg_text(rp).contains(Lang.t("Together: checkpoints of %s: %d.") % [plan.name, 2])
		and dlg_text(rp).contains(Lang.t("Alone: the save of %s.") % plan.name)
		and not FileAccess.file_exists(lib.save_path(sha)), dlg_text(rp) if rp != null else "no dialog")
	clock_t[0] += 60
	rp.confirm()
	await process_frame
	ok("restore_through_the_screen", FileAccess.get_file_as_bytes(lib.save_path(sha)) == snapshot.sav and FileAccess.get_file_as_bytes(cfg_path) == snapshot.cfg and restored_flags == [true] and dlg_named("restore_done_dialog") != null, str(restored_flags))
	ok("restore_offers_the_undo", sc.about_box.find_child("restore_undo", true, false) != null)
	dlg_named("restore_done_dialog").confirm() # OK
	await process_frame
	# an undo that cannot take a restored checkpoint away has put the settings back by then: they are loaded, or the next change would
	# write the ones in memory over them
	FileAccess.set_unix_permissions(cp, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_EXECUTE_OWNER)
	sc.about_box.find_child("restore_undo", true, false).pressed.emit()
	await process_frame
	FileAccess.set_unix_permissions(cp, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER | FileAccess.UNIX_EXECUTE_OWNER)
	ok("undo_stopped_partway_loads_the_settings_it_put_back", dlg_named("restore_error_dialog") != null and restored_flags == [true, true]
		and FileAccess.get_file_as_string(cfg_path).contains("fr") and sc.about_box.find_child("restore_undo", true, false) != null, str(restored_flags))
	clear_dialogs()
	restored_flags.resize(1)
	sc.about_box.find_child("restore_undo", true, false).pressed.emit()
	await process_frame
	ok("undo_through_the_screen", dlg_named("restore_undone_dialog") != null and not FileAccess.file_exists(lib.save_path(sha)) and restored_flags == [true, true], str(restored_flags))
	clear_dialogs()
	# Restore refuses a bundle for a game the app lacks, naming it
	picks[0] = root_dir + "/in/hack.zip"
	about.find_child("report_restore", true, false).pressed.emit()
	await process_frame
	var rr := dlg_named("restore_refused_dialog")
	ok("restore_refusal_dialog_names_the_game", rr != null and dlg_text(rr).contains(hk.name), dlg_text(rr) if rr != null else "no dialog")
	clear_dialogs()
	# Import a .sav through the screen, with the pair warning
	put(lib.save_path(sha), snapshot.sav)
	picks[0] = root_dir + "/in/other.sav"
	about.find_child("sav_import", true, false).pressed.emit()
	await process_frame
	var pick_dlg := dlg_named("sav_slot_dialog")
	ok("sav_import_asks_which_slot", pick_dlg != null and button(pick_dlg, Lang.t("Save file %d · Together") % 1) != null and button(pick_dlg, Lang.t("Save file %d · Alone") % 2) != null
		and button(pick_dlg, Lang.t("New game %d · Together") % 3) != null and button(pick_dlg, Lang.t("New game %d · Alone") % 3) != null, dlg_text(pick_dlg) if pick_dlg != null else "no dialog")
	button(pick_dlg, Lang.t("Save file %d · Together") % 1).pressed.emit()
	await process_frame
	var svd := dlg_named("sav_plan_dialog")
	ok("sav_confirmation_names_the_slot", svd != null and dlg_text(svd).contains(Lang.t("Together: the save of %s.") % plan.name))
	ok("sav_asks_first_and_warns_about_the_partner", svd != null and dlg_text(svd).contains(Lang.t("If you play with a partner, your partner must import their save too, or the two stories will not match."))
		and FileAccess.get_file_as_bytes(lib.save_path(sha)) == snapshot.sav, dlg_text(svd) if svd != null else "no dialog")
	clock_t[0] += 60
	svd.confirm()
	await process_frame
	ok("sav_import_through_the_screen", FileAccess.get_file_as_bytes(lib.save_path(sha)) == new_sav and dlg_named("restore_done_dialog") != null)
	clear_dialogs()
	# the same flow into the own slot: slot 2 takes the file, the pair's slot 1 keeps its bytes
	var third_sav := fake_sav(55)
	put(root_dir + "/in/third.sav", third_sav)
	put(lib.save_path(sha, 2), alone_sav)
	picks[0] = root_dir + "/in/third.sav"
	about.find_child("sav_import", true, false).pressed.emit()
	await process_frame
	button(dlg_named("sav_slot_dialog"), Lang.t("Save file %d · Alone") % 2).pressed.emit()
	await process_frame
	var svd2 := dlg_named("sav_plan_dialog")
	ok("sav_alone_confirmation_names_the_slot", svd2 != null and dlg_text(svd2).contains(Lang.t("Alone: the save of %s.") % plan.name) and not dlg_text(svd2).contains(Lang.t("If you play with a partner")), dlg_text(svd2) if svd2 != null else "no dialog")
	clock_t[0] += 60
	svd2.confirm()
	await process_frame
	ok("sav_import_into_alone_leaves_the_pairs_slot", FileAccess.get_file_as_bytes(lib.save_path(sha, 2)) == third_sav and FileAccess.get_file_as_bytes(lib.save_path(sha)) == new_sav)
	var undo_alone := b.undo_last()
	ok("sav_import_into_alone_undo", FileAccess.get_file_as_bytes(lib.save_path(sha, 2)) == alone_sav and FileAccess.get_file_as_bytes(lib.save_path(sha)) == new_sav and undo_alone.has("cfg"))
	# a new game of a kind takes the first free place and records the kind there: Alone lands in place 3, not place 2 (which is taken)
	clear_dialogs()
	var fourth_sav := fake_sav(66)
	put(root_dir + "/in/fourth.sav", fourth_sav)
	picks[0] = root_dir + "/in/fourth.sav"
	about.find_child("sav_import", true, false).pressed.emit()
	await process_frame
	var new_dlg := dlg_named("sav_slot_dialog")
	ok("sav_import_offers_a_new_game_in_the_first_free_place", new_dlg != null and button(new_dlg, Lang.t("New game %d · Alone") % 3) != null and button(new_dlg, Lang.t("New game %d · Together") % 3) != null, dlg_text(new_dlg) if new_dlg != null else "no dialog")
	button(new_dlg, Lang.t("New game %d · Alone") % 3).pressed.emit()
	await process_frame
	var svd3 := dlg_named("sav_plan_dialog")
	ok("sav_new_alone_confirmation_says_alone", svd3 != null and dlg_text(svd3).contains(Lang.t("Alone: the save of %s.") % plan.name) and not dlg_text(svd3).contains(Lang.t("If you play with a partner")), dlg_text(svd3) if svd3 != null else "no dialog")
	var slots_here := preload("res://slot_store.gd").new(lib)
	ok("sav_new_alone_nothing_written_before_confirming", slots_here.get_slot(sha, 3).is_empty() and not FileAccess.file_exists(lib.save_path(sha, 3)))
	clock_t[0] += 60
	svd3.confirm()
	await process_frame
	ok("sav_new_alone_records_the_kind_in_place_3", FileAccess.get_file_as_bytes(lib.save_path(sha, 3)) == fourth_sav and slots_here.get_slot(sha, 3).get("kind", "") == "alone"
		and FileAccess.get_file_as_bytes(lib.save_path(sha, 2)) == alone_sav, str(slots_here.get_slot(sha, 3)))
	b.undo_last()
	ok("sav_new_alone_undo_takes_save_and_record_away", not FileAccess.file_exists(lib.save_path(sha, 3)) and slots_here.get_slot(sha, 3).is_empty())
	clear_dialogs()
	await other_game_through_settings(sc, b, lib, picks, root_dir)
	b.selected = sha
	clear_dialogs()
	# a restore that stops partway offers the Undo in its own dialog, and the page is drawn again
	var cfg_blocker: String = cfg_path + preload("res://seats.gd").tmp_suffix()
	put(lib.save_path(sha), fourth_sav)
	var before_half := FileAccess.get_file_as_bytes(cfg_path)
	DirAccess.make_dir_recursive_absolute(cfg_blocker)
	clock_t[0] += 60
	restored_flags.clear()
	picks[0] = built.path
	sc.about_box.find_child("report_restore", true, false).pressed.emit()
	await process_frame
	dlg_named("restore_plan_dialog").confirm()
	await process_frame
	var failed_dialog := dlg_named("restore_error_dialog")
	ok("restore_stopped_partway_offers_the_undo", failed_dialog != null and button(failed_dialog, Lang.t("Undo")) != null and restored_flags == [false]
		and FileAccess.get_file_as_bytes(lib.save_path(sha)) == snapshot.sav and sc.about_box.find_child("restore_undo", true, false) != null, str(restored_flags))
	DirAccess.remove_absolute(cfg_blocker)
	if failed_dialog != null and button(failed_dialog, Lang.t("Undo")) != null:
		button(failed_dialog, Lang.t("Undo")).pressed.emit()
		await process_frame
	ok("restore_stopped_partway_undone", FileAccess.get_file_as_bytes(lib.save_path(sha)) == fourth_sav and FileAccess.get_file_as_bytes(cfg_path) == before_half and dlg_named("restore_undone_dialog") != null)
	clear_dialogs()
	# in a game the restore and import are not offered
	var in_game_sc := SettingsScreen.new()
	root.add_child(in_game_sc)
	in_game_sc.bundle = b
	in_game_sc.setup(Settings.new(), ConfigFile.new(), cfg_path, {}, true)
	await process_frame
	ok("in_game_only_send_is_offered", in_game_sc.about_box.find_child("report_send", true, false) != null and in_game_sc.about_box.find_child("report_restore", true, false) == null and in_game_sc.about_box.find_child("sav_import", true, false) == null)
	in_game_sc.queue_free()
	sc.queue_free()
	await process_frame

	# -- the configuration string carries the device preferences ---------------------------------------------------------------------
	var tp := TouchPrefs.new()
	var op := OverlayPrefs.new()
	var pp := PartnerPrefs.new()
	var xp := ExtrasPrefs.new()
	tp.set_value("floating", true)
	op.set_value("opacity", 60)
	pp.set_value("arrow", false)
	xp.set_value("party_hp", true)
	var src := Settings.new()
	src.set_value("capture", "one", "t")
	var msc := SettingsScreen.new()
	root.add_child(msc)
	msc.setup(src, ConfigFile.new(), root_dir + "/mj1.cfg", {}, false, tp, null, pp, op, xp)
	await process_frame
	var mj: String = msc.export_string("Mine")
	var decoded := Profiles.decode(mj)
	ok("mj1_carries_the_prefs", decoded.has("config") and decoded.config.has("prefs") and decoded.config.prefs.touch.floating == true and decoded.config.prefs.overlay.opacity == 60
		and decoded.config.prefs.partner.arrow == false and decoded.config.prefs.extras.party_hp == true, str(decoded).left(300))
	msc.queue_free()
	await process_frame
	var dtp := TouchPrefs.new()
	var dop := OverlayPrefs.new()
	var dpp := PartnerPrefs.new()
	var dxp := ExtrasPrefs.new()
	dtp.set_value("haptic", true) # a value the string does not name: the import puts the default back
	var dst := Settings.new()
	var dsc := SettingsScreen.new()
	root.add_child(dsc)
	dsc.setup(dst, ConfigFile.new(), root_dir + "/mj1b.cfg", {}, false, dtp, null, dpp, dop, dxp)
	await process_frame
	dsc.import_text(mj)
	await process_frame
	var ip := dlg_named("import_plan_dialog")
	ok("mj1_import_names_the_prefs", ip != null and dlg_text(ip).contains(Lang.t("Also replaces: %s.") % Profiles.prefs_names(["touch", "overlay", "partner", "extras"])), dlg_text(ip) if ip != null else "no dialog")
	ok("mj1_import_changes_nothing_before_ok", dtp.value("floating") == false and dop.value("opacity") == 90)
	ip.confirm()
	await process_frame
	ok("mj1_import_applies_the_prefs", dst.values.capture == "one" and dtp.value("floating") == true and dtp.value("haptic") == false and dop.value("opacity") == 60 and dpp.value("arrow") == false and dxp.value("party_hp") == true)
	ok("mj1_import_saves_the_prefs", FileAccess.file_exists(root_dir + "/mj1b.cfg") and ConfigFile.new().load(root_dir + "/mj1b.cfg") == OK)
	dsc.queue_free()
	await process_frame
	clear_dialogs()
	# an old string, made before the preferences travelled, still imports and leaves the preferences alone
	var old_cfg := signed_config({"capture": "free"}, {})
	ok("mj1_old_string_has_no_prefs", not old_cfg.has("prefs") and Profiles.prefs_in(old_cfg).is_empty() and Profiles.decode(Profiles.encode(old_cfg)).has("config"))
	var keep_tp := TouchPrefs.new()
	keep_tp.set_value("floating", true)
	ok("mj1_old_string_leaves_the_prefs", Profiles.apply_prefs({"touch": keep_tp}, old_cfg).is_empty() and keep_tp.value("floating") == true)
	ok("mj1_prefs_survive_a_tamper_check", Profiles.digest(decoded.config) == decoded.config.integrity.sha256)
	wipe_tree(root_dir)


# A portal.cfg that cannot be read is kept as portal.cfg.bad and the lobby says so, once
func damaged_cfg_checks() -> void:
	var path := OS.get_environment("COOP_PORTAL_CFG")
	if path == "":
		ok("damaged_cfg_needs_a_scratch_cfg", false, "COOP_PORTAL_CFG is not set")
		return
	var had := FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()
	var bad := path + ".bad"
	var damaged := "[portal]\nlanguage=\"en\"\na={\n".to_utf8_buffer()
	Portal.write_atomic(path, damaged)
	DirAccess.remove_absolute(bad)
	var seen: Array = []
	for run in 2:
		var main = load("res://main.tscn").instantiate()
		root.add_child(main)
		await process_frame
		var banner: Node = main.lobby.find_child("cfg_damaged_banner", true, false)
		seen.append(banner != null and banner.visible)
		Portal.save_cfg(main.cfg, main.config_path)
		main.queue_free()
		await process_frame
	ok("damaged_cfg_is_kept_aside", FileAccess.get_file_as_bytes(bad) == damaged)
	ok("damaged_cfg_is_told_once", seen == [true, false], str(seen))
	DirAccess.remove_absolute(bad)
	DirAccess.remove_absolute(path)
	if not had.is_empty():
		Portal.write_atomic(path, had)

func _initialize() -> void:
	if not start_run():
		return
	await process_frame # the main loop is running before the first test builds nodes
	await notices_dialogs()
	notices_contract()
	await notices_in_the_app()
	await report_checks()
	await damaged_cfg_checks()
	finish_run()


# A FireRed save brought into Emerald through the About page: one question before any other, and each of its three answers
func other_game_through_settings(sc: Node, b: ReportBundle, lib: RomLibrary, picks: Array, root_dir: String) -> void:
	var made := preload("res://tests/check_save_peek.gd")
	var em := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
	b.selected = em
	var mine: PackedByteArray = made.of_game("emerald")
	var theirs: PackedByteArray = made.of_game("frlg")
	var store := preload("res://slot_store.gd").new(lib)
	put(lib.save_path(em), mine)
	put(root_dir + "/in/firered.sav", theirs)
	var asked := [0]
	var was: Callable = sc.open_picker
	sc.open_picker = func(_filter: String, on_path: Callable):
		asked[0] += 1
		if asked[0] != 2: # the second opening is cancelled
			on_path.call(root_dir + "/in/firered.sav")
	var import_button: Button = sc.about_box.find_child("sav_import", true, false)
	import_button.pressed.emit()
	await process_frame
	var d := dlg_named("sav_other_dialog")
	ok("sav_other_game_is_asked_first", d != null and dlg_named("sav_slot_dialog") == null and dlg_text(d).contains("FireRed or LeafGreen") and dlg_text(d).contains(b.game_name()),
		dlg_text(d))
	if d != null:
		d.cancel()
		await process_frame
		ok("sav_other_game_cancel_changes_nothing", FileAccess.get_file_as_bytes(lib.save_path(em)) == mine and ChoiceDialog.pending().is_empty())
		asked[0] = 0
		sc.about_box.find_child("sav_import", true, false).pressed.emit()
		await process_frame
		dlg_named("sav_other_dialog").find_child("other_file", true, false).pressed.emit()
		await process_frame
		ok("sav_other_game_choose_another_opens_the_picker", asked[0] == 2 and ChoiceDialog.pending().is_empty() and FileAccess.get_file_as_bytes(lib.save_path(em)) == mine, str(asked))
		sc.about_box.find_child("sav_import", true, false).pressed.emit()
		await process_frame
		dlg_named("sav_other_dialog").find_child("anyway", true, false).pressed.emit()
		await process_frame
		var pick_dlg := dlg_named("sav_slot_dialog")
		ok("sav_other_game_anyway_goes_on", pick_dlg != null and dlg_named("sav_other_dialog") == null)
		button(pick_dlg, Lang.t("Save file %d · Together") % 1).pressed.emit()
		await process_frame
		var plan := dlg_named("sav_plan_dialog")
		ok("sav_confirmation_says_what_is_in_the_file", plan != null and dlg_named("sav_other_dialog") == null and dlg_text(plan).contains("12 h 40")
			and dlg_text(plan).contains("2 badges · RALTS Lv. 9") and not dlg_text(plan).contains("may be damaged"), dlg_text(plan))
		plan.confirm()
		await process_frame
		ok("sav_other_game_anyway_imports_and_keeps_the_old_one", FileAccess.get_file_as_bytes(lib.save_path(em)) == theirs and dlg_named("restore_done_dialog") != null)
		clear_dialogs()
		b.undo_last()
		ok("sav_other_game_old_one_comes_back", FileAccess.get_file_as_bytes(lib.save_path(em)) == mine)
	clear_dialogs()
	# a file with no complete saved game in it: the confirmation says so, also for a new place
	put(root_dir + "/in/firered.sav", fake_sav(5))
	asked[0] = 0
	sc.about_box.find_child("sav_import", true, false).pressed.emit()
	await process_frame
	button(dlg_named("sav_slot_dialog"), Lang.t("New game %d · Alone") % 2).pressed.emit()
	await process_frame
	var unsure := dlg_named("sav_plan_dialog")
	ok("sav_unsure_file_says_it_may_be_damaged", unsure != null and dlg_text(unsure).contains("may be damaged"), dlg_text(unsure))
	clear_dialogs()
	DirAccess.remove_absolute(lib.save_path(em))
	store.delete(em, 1, null)
	sc.open_picker = was
