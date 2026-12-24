# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/ui/ui_base.gd"

const SlotScreen := preload("res://slot_screen.gd")
const SlotStore := preload("res://slot_store.gd")
const RelayScript := preload("res://relay.gd")
const SHA := "dddddddddddddddddddddddddddddddddddddddd"
const PAIR := "0a1b2c3d"


func _initialize() -> void:
	BetaScope.active = false # this check covers what the code keeps, not the public release's offer (BetaScope; the offer is pinned in ui/check_ui_core.gd beta_scope_checks)
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_slots_integration: set COOP_PORTAL_CFG to a scratch file (a private test does)")
		quit(2)
		return
	OS.set_environment("COOP_PORTAL_ROMS", "user://check_g7_roms")
	wipe_tree("user://check_g7_roms")
	preselect_rules()
	await pick_before_play()
	await any_kind_everywhere()
	await kind_fallback()
	await guest_and_report()
	await restore_conflicts()
	wipe_tree("user://check_g7_roms")
	print("UI done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func boot() -> Node:
	clear_dialogs()
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.library.validator = func(_d): return ""
	Tutorial.mark_seen(main.cfg)
	return main


func press(n: Node, node_name: String) -> void:
	var b: Button = n.find_child(node_name, true, false)
	if b != null:
		b.pressed.emit()
	await process_frame


func rec(main: Node, n: int) -> Dictionary:
	return main._slot_store().get_slot(SHA, n, main.cfg)


func listed(s: Node) -> Array:
	return range(1, 7).filter(func(n): return s.find_child("slot_%d" % n, true, false) != null)


func row(n: int, configured: bool, kind: String, has_game := false, time := 0, played := 0) -> Dictionary:
	return {"slot": n, "configured": configured, "kind": kind, "has_game": has_game, "time": time, "played": played}


# ---- preselect --------------------------------------------------------------------------------------------------------------------

func preselect_rules() -> void:
	var T := SlotStore.KIND_TOGETHER
	var A := SlotStore.KIND_ALONE
	var rows := [row(1, true, T, true, 500, 10), row(2, true, A, true, 900), row(3, true, T, true, 800, 20), row(4, true, T, false, 0, 0),
		row(5, false, "", false), row(6, false, "", false)]
	ok("g7_pre_pair_slot_first", SlotScreen.preselect(rows, T, 4) == 4)
	ok("g7_pre_pair_of_other_kind_ignored", SlotScreen.preselect(rows, T, 2) == 3)
	ok("g7_pre_last_played", SlotScreen.preselect(rows, T) == 3)
	rows[0].played = 0
	rows[2].played = 0
	ok("g7_pre_newest_save_when_none_played", SlotScreen.preselect(rows, T) == 3)
	ok("g7_pre_alone_kind", SlotScreen.preselect(rows, A) == 2)
	var empty := [row(1, false, "", false), row(2, false, "", false), row(3, false, "", false)]
	ok("g7_pre_free_place_for_the_kind", SlotScreen.preselect(empty, T) == 1 and SlotScreen.preselect(empty, A) == 2)
	var full := [row(1, true, T), row(2, true, T)]
	ok("g7_pre_first_configured", SlotScreen.preselect(full, T) == 1)
	ok("g7_pre_none", SlotScreen.preselect(full, A) == 0)
	ok("g7_pre_any_kind", SlotScreen.preselect(rows, SlotScreen.FOR_ANY) == 2 and SlotScreen.preselect(empty, SlotScreen.FOR_ANY) == 1
		and SlotScreen.takes(1, SlotScreen.FOR_ANY) and SlotScreen.takes(2, SlotScreen.FOR_ANY), str(SlotScreen.preselect(rows, SlotScreen.FOR_ANY)))
	ok("g7_takes", SlotScreen.takes(1, T) and SlotScreen.takes(1, A) and SlotScreen.takes(2, A) and SlotScreen.takes(2, T) and SlotScreen.takes(5, A))
	var two_free := [row(1, true, A, true), row(2, false, "", false), row(3, false, "", false)] # the own game in place 1: a free place takes either kind
	ok("g7_pre_free_place_any_kind", SlotScreen.preselect([row(1, false, "", false), row(2, true, T, false)], A) == 1 and SlotScreen.preselect(two_free, T) == 2 and SlotScreen.preselect([row(1, true, A), row(2, false, "", false)], T) == 2,
		str([SlotScreen.preselect(two_free, T)]))


# ---- the lobby's buttons open the slot list first ---------------------------------------------------------------------------------

func pick_before_play() -> void:
	var main = await boot()
	var lib: RomLibrary = main.library
	dummy(lib.rom_path(SHA), 0x200, 9)
	fake_save(lib.save_path(SHA, 1), [3]) # the pair's game
	main.selected_rom = SHA
	main._fill_roms()
	await process_frame
	var store: SlotStore = main._slot_store()
	ok("g7_store_ready", store.create(SHA, SlotStore.KIND_ALONE, 3, {}, {}, main.cfg).get("slot", 0) == 3
		and store.create(SHA, SlotStore.KIND_TOGETHER, 4, {}, {}, main.cfg).get("slot", 0) == 4, str(rec(main, 3)))
	# Create a room: the together slots and the free places that take one
	button(main.lobby, "Create a room").pressed.emit()
	await process_frame
	var s: Control = main.slots_screen
	ok("g7_create_opens_the_list", s != null and is_instance_valid(s) and s.for_play == SlotStore.KIND_TOGETHER and not main.lobby.visible)
	if s == null:
		main.queue_free()
		return
	ok("g7_pick_title", button(s, "Back") != null and find_all(s, "Label", []).any(func(l): return l.text == "Which save file?"))
	ok("g7_pick_lists_the_kind", listed(s) == [1, 2, 4, 5, 6], str(listed(s))) # place 2 is free and takes a together game now
	ok("g7_pick_selects_the_saved_game", s.chosen == 1 and s.find_child("slot_chosen_1", true, false) != null, str(s.chosen))
	ok("g7_pick_hides_the_managing", s.find_child("slot_delete_1", true, false) == null and s.find_child("slot_copy_1", true, false) == null
		and s.find_child("slot_settings_1", true, false) != null)
	ok("g7_pick_selected_is_primary", (s.find_child("slot_play_1", true, false) as Button).theme_type_variation == "PrimaryButton"
		and (s.find_child("slot_play_4", true, false) as Button).theme_type_variation != "PrimaryButton")
	# a new game from the list: its kind is the button's, and it becomes the selected one
	await press(s, "slot_new_5")
	var kind: OptionButton = s.find_child("ctl_kind", true, false)
	ok("g7_pick_create_kind_fixed", kind == null and not (s.find_child("slot_create_ok", true, false) as Button).disabled)
	await press(s, "slot_create_ok")
	ok("g7_pick_create_selects_it", rec(main, 5).get("kind", "") == "together" and s.chosen == 5 and s.find_child("slot_chosen_5", true, false) != null, str(rec(main, 5)))
	# Back: the lobby again, nothing started
	await press(s, "Back")
	ok("g7_back_to_lobby", main.slots_screen == null and main.lobby.visible and main.slot_pick == 0)
	# Play on slot 4: it is bound, marked played and selected the next time
	button(main.lobby, "Create a room").pressed.emit()
	await process_frame
	s = main.slots_screen
	await press(s, "slot_play_4")
	# a together game that never started and has no partner is named first, whatever list made it
	var partner_field: LineEdit = main.find_child("ns_partner", true, false)
	ok("g7_unnamed_together_asks_the_names", partner_field != null and (main.find_child("ns_save", true, false) as Button).disabled)
	if partner_field != null:
		var game_field: LineEdit = main.find_child("ns_game", true, false)
		game_field.text = "Kanto run"
		game_field.text_changed.emit("Kanto run")
		partner_field.text = "Ana"
		partner_field.text_changed.emit("Ana")
		await press(main, "ns_save")
	ok("g7_names_stored", str(rec(main, 4).get("partner", "")) == "Ana" and str(rec(main, 4).get("name", "")) == "Kanto run", str(rec(main, 4)))
	ok("g7_play_starts_the_picked_slot", main.slots_screen == null and main.settings.slot == 4 and main.slot_pick == 0 and int(rec(main, 4).get("played", 0)) > 0, str(rec(main, 4)))
	ok("g7_list_has_played", store.list(SHA, main.cfg).any(func(r): return int(r.slot) == 4 and int(r.played) > 0))
	clear_dialogs()
	main.settings.unbind(main.cfg)
	button(main.lobby, "Create a room").pressed.emit()
	await process_frame
	s = main.slots_screen
	ok("g7_last_played_selected", s != null and s.chosen == 4, str(s.chosen if s != null else -1))
	await press(s, "Back")
	main.relay = RelayScript.new() # an alone game needs the local relay: a stand-in, so no port is opened by the check
	main._play_menu()
	await process_frame
	s = main.slots_screen
	ok("g7_entry_opens_the_list_of_every_game", s != null and s.for_play == SlotScreen.FOR_ANY and listed(s) == [1, 2, 3, 4, 5, 6], str(listed(s) if s != null else []))
	ok("g7_entry_has_no_kind_switch", not find_all(s, "Button", []).any(func(b): return b.text == "Play alone (your own save)" or b.text == "Local game, without internet..."))
	ok("g7_entry_selects_the_last_played", s.chosen == 4, str(s.chosen))
	ok("g7_alone_plan_for_the_pick", main._d41_plan(3) == {"from": 1, "to": 3} and main._d41_plan(5).is_empty(), str(main._d41_plan(3)))
	await press(s, "slot_play_3")
	var d41 := dlg_named("D41")
	ok("g7_alone_d41_for_the_pick", d41 != null)
	if d41 != null:
		button(d41, "Copy the pair's game").pressed.emit()
		await process_frame
	ok("g7_alone_copy_into_the_pick", FileAccess.get_file_as_bytes(lib.save_path(SHA, 3)) == FileAccess.get_file_as_bytes(lib.save_path(SHA, 1))
		and not FileAccess.file_exists(lib.save_path(SHA, 2)) and main.settings.slot == 3 and int(rec(main, 3).get("played", 0)) > 0, str(rec(main, 3)))
	clear_dialogs()
	main.settings.unbind(main.cfg)
	# a started alone slot asks nothing
	ok("g7_alone_no_d41_once_started", not main._first_alone(3))
	# the copy cannot be made (the own slot holds a game by now): said, and nothing starts
	main.play_ctl._copy_to_alone({"from": 4, "to": 3})
	await process_frame
	ok("g7_failed_copy_is_said", dlg_named("copy_failed_dialog") != null and main.core == null)
	clear_dialogs()
	await process_frame
	# the pair: a friend's entry keeps the pair id; Join selects the slot whose checkpoints hold it
	var idx := lib.checkpoints_path(SHA, 5).path_join("index.json")
	DirAccess.make_dir_recursive_absolute(idx.get_base_dir())
	var f := FileAccess.open(idx, FileAccess.WRITE)
	f.store_string(JSON.stringify({"v": 1, "pairs": {PAIR: {"auto": [], "slots": {}}}, "solo": []}))
	f.close()
	ok("g7_pair_slot", main._pair_slot(PAIR) == 5 and main._pair_slot("ffffffff") == 0)
	var srv: String = main._server_text("")
	main.friends.remember(srv, "ROOM7", "2026-11-03 10:00", false)
	ok("g7_friend_pair_set", main.friends.set_pair(srv, "ROOM7", PAIR, false) and not main.friends.set_pair(srv, "ROOM7", PAIR, false)
		and not main.friends.set_pair(srv, "ROOM7", "not hex!", false))
	var c := ConfigFile.new()
	main.friends.save_to(c)
	var back := Friends.new()
	back.load_from(c)
	ok("g7_friend_pair_kept", back.list[0].get("pair", "") == PAIR)
	ok("g7_pair_of_view", main.pair_of_view({"together": true, "auto": [{"id": PAIR + "-3"}], "slots": [false]}) == PAIR
		and main.pair_of_view({"together": false, "auto": [{"id": PAIR + "-3"}]}) == "" and main.pair_of_view({}) == "")
	main.room_edit.text = "ROOM7"
	main._room_edited()
	main.join_button.pressed.emit()
	await process_frame
	s = main.slots_screen
	ok("g7_join_selects_the_pair_slot", s != null and s.chosen == 5 and s.for_play == SlotStore.KIND_TOGETHER, str(s.chosen if s != null else -1))
	await press(s, "Back")
	main._play_again(0)
	await process_frame
	s = main.slots_screen
	ok("g7_play_again_selects_the_pair_slot", s != null and s.chosen == 5, str(s.chosen if s != null else -1))
	await press(s, "Back")
	# a together game picked in the one entry: the Local game, its screen reads the checkpoints of the slot picked
	main._play_menu()
	await process_frame
	s = main.slots_screen
	ok("g7_local_opens_the_list", s != null and s.for_play == SlotScreen.FOR_ANY)
	if s != null:
		await press(s, "slot_play_4")
	var local: Node = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("local_game.gd"):
			local = ch
	ok("g7_local_uses_the_pick", local != null and local.saves_dir == lib.checkpoints_path(SHA, 4), str(local.saves_dir if local != null else "none"))
	if local != null:
		local.queue_free()
	main.relay = null
	main.queue_free()
	await process_frame


func guest_and_report() -> void:
	var main = await boot()
	var lib: RomLibrary = main.library
	dummy(lib.rom_path(SHA), 0x200, 9)
	main.selected_rom = SHA
	var store: SlotStore = main._slot_store()
	store.create(SHA, SlotStore.KIND_TOGETHER, 6, {"rnd_seed": 5}, {}, main.cfg)
	ok("g7_guest_bound", main.settings.bind_slot(store, SHA, 6, "together", main.cfg) == "")
	main.settings_view = {"guest": true, "host_cfg": {"n": 2, "fresh": true}, "shared": {"rnd_seed": 77, "no_such_key": 1}}
	main._take_host_cfg()
	ok("g7_guest_takes_the_host_values", int(rec(main, 6).settings.get("rnd_seed", 0)) == 77 and not rec(main, 6).settings.has("no_such_key"), str(rec(main, 6).settings))
	main.settings_view = {"guest": true, "host_cfg": {"n": 2, "fresh": true}, "shared": {"rnd_seed": 12}}
	main._take_host_cfg()
	ok("g7_guest_same_n_writes_nothing", int(rec(main, 6).settings.get("rnd_seed", 0)) == 77)
	var refused := {"settings": {"guest": true, "host_cfg": {"n": 3, "fresh": false}, "shared": {"rnd_seed": 13}, "peer_cfg": {"mine": "11111111", "theirs": "22222222"}}}
	main._on_status(refused)
	await process_frame
	var d50 := dlg_named("D50")
	ok("g7_refused_writes_nothing", int(rec(main, 6).settings.get("rnd_seed", 0)) == 77)
	ok("g7_d50_opens", d50 != null and button(d50, "Choose another game") != null and dlg_text(d50).contains("another run"))
	clear_dialogs()
	main._on_status(refused)
	await process_frame
	ok("g7_d50_once", dlg_named("D50") == null)
	main._choose_other_game()
	await process_frame
	ok("g7_d50_leads_to_the_list", main.slots_screen != null and main.slots_screen.for_play == SlotStore.KIND_TOGETHER)
	if main.slots_screen != null:
		await press(main.slots_screen, "Back")
	# the run report comes from settings.run_hack
	var st := {"settings": {"rnd_fixed": true, "rnd_cfg": {"rnd_seed": 4}, "run_hack": {"digest": "0a0b0c0d", "late": false, "hack_config": "hack", "hack_mode": "x"}}}
	var rep := Settings.run_report_of(st)
	ok("g7_report_reads_run_hack", rep.get("hack", {}).get("digest", "") == "0a0b0c0d" and rep.hack.hack_config == "hack")
	main.queue_free()
	await process_frame


# ---- the restore dialog names the games it would replace --------------------------------------------------------------------------

func restore_conflicts() -> void:
	var main = await boot()
	var lib: RomLibrary = main.library
	dummy(lib.rom_path(SHA), 0x200, 9)
	main.selected_rom = SHA
	var store: SlotStore = main._slot_store()
	store.create(SHA, SlotStore.KIND_TOGETHER, 4, {}, {}, main.cfg)
	fake_save(lib.save_path(SHA, 1), [3])
	fake_save(lib.save_path(SHA, 4), [4])
	main._save_cfg()
	var b: ReportBundle = main._report_bundle()
	var built: Dictionary = b.build()
	ok("g7_bundle_built", not built.has("error") and str(built.get("path", "")) != "", str(built.get("error", "")))
	fake_save(lib.save_path(SHA, 4), [5, 6]) # this device now holds another game in slot 4
	var mine := FileAccess.get_file_as_bytes(lib.save_path(SHA, 4))
	var sc := SettingsScreen.new()
	sc.setup(main.settings, main.cfg, main.config_path, {}, false)
	sc.bundle = main._report_bundle()
	main.add_child(sc)
	await process_frame
	sc.restore_from(str(built.get("path", "")))
	await process_frame
	var d := dlg_named("restore_plan_dialog")
	ok("g7_restore_names_the_conflict", d != null and dlg_text(d).contains("different and would be replaced: 4."), dlg_text(d))
	ok("g7_restore_offers_keep", d != null and button(d, "Keep the games on this device") != null and button(d, "Restore") != null and button(d, "Cancel") != null)
	if d != null and button(d, "Keep the games on this device") != null:
		button(d, "Keep the games on this device").pressed.emit()
		await process_frame
	ok("g7_restore_kept_slot_4", FileAccess.get_file_as_bytes(lib.save_path(SHA, 4)) == mine and FileAccess.file_exists(lib.save_path(SHA, 1)))
	clear_dialogs()
	sc.queue_free()
	main.queue_free()
	await process_frame


const RomCover := preload("res://rom_cover.gd")
const SHA_K := "cccccccccccccccccccccccccccccccccccccccc"

func any_kind_everywhere() -> void:
	var main = await boot()
	var lib: RomLibrary = main.library
	var store: SlotStore = main._slot_store()
	dummy(lib.rom_path(SHA_K), 0x200, 5)
	main.selected_rom = SHA_K
	main._fill_roms()
	await process_frame
	var s := SlotScreen.new()
	s.for_play = SlotScreen.FOR_ANY
	main.add_child(s)
	s.setup(store, SHA_K, "Any kind", main.settings, main.cfg)
	await process_frame
	# (b) the six places are listed and each takes a new game of either kind
	ok("anyk_six_free_places", listed(s) == [1, 2, 3, 4, 5, 6], str(listed(s)))
	# (d) the first game of a ROM with no together game: together is the default, in place 1 and in any place; the selector is free everywhere
	for n in [1, 2, 6]:
		await press(s, "slot_new_%d" % n)
		var k: OptionButton = s.find_child("ctl_kind", true, false)
		ok("anyk_no_kind_preselected_place_%d" % n, k != null and not k.disabled and k.selected == -1, "place %d" % n)
		await press(s, "slot_create_cancel")
	# (a) an alone game in place 1: chosen on the selector
	await press(s, "slot_new_1")
	var k1: OptionButton = s.find_child("ctl_kind", true, false)
	k1.select(1)
	k1.item_selected.emit(1)
	await press(s, "slot_create_ok")
	ok("anyk_alone_game_in_place_1", rec_of(main, 1).get("kind", "") == "alone" and s.chosen == 1 and s.find_child("slot_title_1", true, false).text == "Any kind", s.find_child("slot_title_1", true, false).text)
	# with no together game yet the default is still together, in place 2 as well: a together game in place 2 created with no click
	await press(s, "slot_new_2")
	var k2: OptionButton = s.find_child("ctl_kind", true, false)
	ok("anyk_no_kind_preselected_while_none", k2 != null and not k2.disabled and k2.selected == -1)
	ok("anyk_create_waits_for_a_kind", (s.find_child("slot_create_ok", true, false) as Button).disabled)
	k2.select(0)
	k2.item_selected.emit(0)
	await press(s, "slot_create_ok")
	ok("anyk_together_game_in_place_2", rec_of(main, 2).get("kind", "") == "together" and s.find_child("slot_title_2", true, false).text == "Any kind", s.find_child("slot_title_2", true, false).text)
	# a together game exists now: the default is alone, in any free place, and still changeable
	await press(s, "slot_new_3")
	var k3: OptionButton = s.find_child("ctl_kind", true, false)
	ok("anyk_no_kind_preselected_once_together_exists", k3 != null and not k3.disabled and k3.selected == -1)
	k3.select(0)
	k3.item_selected.emit(0)
	await press(s, "slot_create_ok")
	ok("anyk_default_overridden_to_together", rec_of(main, 3).get("kind", "") == "together", str(rec_of(main, 3)))
	await press(s, "slot_new_4")
	var k4: OptionButton = s.find_child("ctl_kind", true, false)
	k4.select(1)
	k4.item_selected.emit(1)
	await press(s, "slot_create_ok")
	ok("anyk_default_alone_creates_alone", rec_of(main, 4).get("kind", "") == "alone", str(rec_of(main, 4)))
	# the kind stays fixed once created: Play reports the record's kind, whatever the number
	var plays := []
	s.play_slot.connect(func(n: int, kind: String): plays.append([n, kind]))
	await press(s, "slot_play_1")
	await press(s, "slot_play_2")
	ok("anyk_play_reports_the_record_kind", plays == [[1, "alone"], [2, "together"]], str(plays))
	# (c) the alone game in place 1: the pair-only options out of its record and its settings page, solo checkpoints for an alone start; the
	# together game in place 2 keeps them
	store.update(SHA_K, 1, {"settings": {"soul_link": true, "trainer_level": -3}}, main.cfg)
	ok("anyk_alone_record_in_place_1_has_no_pair_option", not rec_of(main, 1).settings.has("soul_link") and int(rec_of(main, 1).settings.trainer_level) == -3, str(rec_of(main, 1).settings))
	store.update(SHA_K, 2, {"settings": {"soul_link": true}}, main.cfg)
	ok("anyk_together_record_in_place_2_keeps_it", rec_of(main, 2).settings.get("soul_link", false) == true)
	ok("anyk_bind_alone_in_place_1", main.settings.bind_slot(store, SHA_K, 1, "alone", main.cfg) == "" and main.settings.is_alone() and main.settings.slot == 1)
	ok("anyk_alone_place_1_hides_the_pair_rules", Settings.ALONE_HIDDEN.all(func(id): return not main.settings.is_listed(id)) and main.settings.unavailable.has("soul_link"))
	ok("anyk_alone_place_1_start_is_solo", Portal.checkpoints_call("/x/cp", true).ends_with("{ solo = true })"))
	main.settings.unbind(main.cfg)
	ok("anyk_bind_together_in_place_2", main.settings.bind_slot(store, SHA_K, 2, "together", main.cfg) == "" and not main.settings.is_alone() and main.settings.slot == 2)
	ok("anyk_together_place_2_shows_the_pair_rules", Settings.ALONE_HIDDEN.any(func(id): return main.settings.is_listed(id)) and not main.settings.unavailable.has("soul_link"))
	main.settings.unbind(main.cfg)
	# the card lines and the Saves screen follow the record, not the number
	fake_save(lib.save_path(SHA_K, 1), [3])
	var lines: Array = main._slot_lines(SHA_K, "Any kind")
	ok("anyk_card_line_place_1_says_alone", str(lines[0][0]).begins_with("Alone: saved game"), str(lines[0][0]))
	ok("anyk_card_line_place_2_says_together", str(lines[1][0]) == "Together: empty", str(lines[1][0]))
	DirAccess.remove_absolute(lib.save_path(SHA_K, 1))
	fake_save(lib.save_path(SHA_K, 3), [3])
	ok("anyk_d41_plan_from_place_3_to_place_1", main._d41_plan(1) == {"from": 3, "to": 1}, str(main._d41_plan(1)))
	ok("anyk_d41_plan_none_for_a_together_target", main._d41_plan(2).is_empty())
	main.relay = RelayScript.new()
	main._play_alone(false, 1)
	await process_frame
	var d41 := dlg_named("D41")
	ok("anyk_d41_opens_for_the_alone_game_in_place_1", d41 != null)
	if d41 != null:
		button(d41, "Copy the pair's game").pressed.emit()
		await process_frame
	ok("anyk_d41_copy_into_place_1", FileAccess.get_file_as_bytes(lib.save_path(SHA_K, 1)) == FileAccess.get_file_as_bytes(lib.save_path(SHA_K, 3))
		and rec_of(main, 1).get("kind", "") == "alone" and rec_of(main, 3).get("kind", "") == "together", str(rec_of(main, 1)))
	clear_dialogs()
	main.settings.unbind(main.cfg)
	# the cover badge: the most recently played game's, whatever its place or kind
	main.cfg.set_value(RomCover.BADGE_SECTION, RomCover.badge_key(SHA_K, 1), "extreme")
	main.cfg.set_value(RomCover.BADGE_SECTION, RomCover.badge_key(SHA_K, 3), "hard")
	fake_save(lib.save_path(SHA_K, 3), [3])
	store.update(SHA_K, 1, {"played": 2000}, main.cfg)
	store.update(SHA_K, 3, {"played": 1000}, main.cfg)
	ok("anyk_cover_badge_most_recent", main._cover_badge(SHA_K) == "extreme", main._cover_badge(SHA_K))
	store.update(SHA_K, 3, {"played": 3000}, main.cfg)
	ok("anyk_cover_badge_follows_the_last_played", main._cover_badge(SHA_K) == "hard", main._cover_badge(SHA_K))
	DirAccess.remove_absolute(lib.save_path(SHA_K, 3))
	ok("anyk_cover_badge_of_the_game_present", main._cover_badge(SHA_K) == "extreme", main._cover_badge(SHA_K))
	main.queue_free()
	await process_frame
	wipe_tree("user://check_g7_roms")


# slot-leftovers: with no place picked (slot_pick 0) _open_local and _play fall back to the store, by kind: the game of that kind played last,
# else the newest saved or first configured one, else a free place; the numbers 1 and 2 only when the store gives nothing
func kind_fallback() -> void:
	var main = await boot()
	var lib: RomLibrary = main.library
	var store: SlotStore = main._slot_store()
	dummy(lib.rom_path(SHA_K), 0x200, 5)
	main.selected_rom = SHA_K
	main._fill_roms()
	await process_frame
	# nothing configured: the kind's usual free place, as before
	ok("fb_empty_together_1_alone_2", main._kind_slot("together") == 1 and main._kind_slot("alone") == 2)
	# alone games in places 2 and 4, together games in places 3 and 5; places 4 and 3 were played last
	store.create(SHA_K, "alone", 2)
	store.create(SHA_K, "alone", 4)
	store.create(SHA_K, "together", 3)
	store.create(SHA_K, "together", 5)
	store.update(SHA_K, 2, {"played": 100}, main.cfg)
	store.update(SHA_K, 4, {"played": 400}, main.cfg)
	store.update(SHA_K, 3, {"played": 500}, main.cfg)
	store.update(SHA_K, 5, {"played": 300}, main.cfg)
	ok("fb_alone_is_the_one_played_last", main._kind_slot("alone") == 4, str(main._kind_slot("alone")))
	ok("fb_together_is_not_place_1", main._kind_slot("together") == 3, str(main._kind_slot("together")))
	# _open_local with no place picked: the Local game's checkpoints are the together game's played last
	main.slot_pick = 0
	main._open_local()
	await process_frame
	var local_game: Node = null
	for c in main.get_children():
		if "saves_dir" in c and c.get("saves_dir") != null:
			local_game = c
	ok("fb_open_local_uses_the_recorded_slot", local_game != null and local_game.saves_dir == lib.checkpoints_path(SHA_K, 3), str(local_game.saves_dir if local_game != null else "no screen"))
	ok("fb_open_local_leaves_no_slot_picked", main.slot_pick == 0)
	if local_game != null:
		local_game.queue_free()
	await process_frame
	# a kind with no game: the first free place (the kind's usual number if free), here place 1 for together once the together games are gone
	store.delete(SHA_K, 3)
	store.delete(SHA_K, 5)
	ok("fb_no_game_of_the_kind_takes_a_free_place", main._kind_slot("together") == 1, str(main._kind_slot("together")))
	store.create(SHA_K, "alone", 1)
	store.create(SHA_K, "alone", 3)
	store.create(SHA_K, "alone", 5)
	store.create(SHA_K, "alone", 6)
	ok("fb_all_places_taken_by_the_other_kind_keeps_the_old_number", main._kind_slot("together") == 1, str(main._kind_slot("together")))
	main.selected_rom = ""
	ok("fb_no_game_picked_keeps_the_old_numbers", main._kind_slot("together") == 1 and main._kind_slot("alone") == 2)
	main.queue_free()
	await process_frame
	wipe_tree("user://check_g7_roms")


func rec_of(main: Node, n: int) -> Dictionary:
	return main._slot_store().get_slot(SHA_K, n, main.cfg)
