# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/ui/ui_base.gd"

const SlotScreen := preload("res://slot_screen.gd")
const HackCfg := preload("res://hack_cfg.gd")
const SlotStore := preload("res://slot_store.gd")
const SHA := "cccccccccccccccccccccccccccccccccccccccc"


func _initialize() -> void:
	BetaScope.active = false # this check covers what the code keeps, not the public release's offer (BetaScope; the offer is pinned in ui/check_ui_core.gd beta_scope_checks)
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_game_slots_settings: set COOP_PORTAL_CFG to a scratch file (a private test does)")
		quit(2)
		return
	OS.set_environment("COOP_PORTAL_ROMS", "user://check_g4_roms")
	wipe("user://check_g4_roms")
	dump_mirror()
	await slot_list_and_actions()
	await settings_pages()
	for id in ["rr41"]:
		await hack_pages(id)
	await no_hack_card()
	wipe("user://check_g4_roms")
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


func record_of(main: Node, slot: int) -> Dictionary:
	return main._slot_store().get_slot(main.selected_rom, slot, main.cfg)


func press(n: Node, node_name: String) -> void:
	var b: Button = n.find_child(node_name, true, false)
	if b == null:
		for pre in ["slot_settings_", "slot_copy_", "slot_reset_", "slot_delete_"]:
			if node_name.begins_with(pre):
				var more: Button = n.find_child("slot_more_" + node_name.trim_prefix(pre), true, false)
				if more != null:
					more.pressed.emit()
					await process_frame
					var menu: Control = null
					for d in ChoiceDialog.pending(): # the newest overflow still open (a closed one waits for the frame's end)
						if d.name == "slot_menu" and d.is_inside_tree() and not d.is_queued_for_deletion():
							menu = d
					b = (menu if menu != null else n).find_child(node_name, true, false)
	if b != null:
		b.pressed.emit()
	await process_frame


func pick_text(o: OptionButton, text: String) -> void:
	for i in o.item_count:
		if o.get_item_text(i) == text:
			o.select(i)
			o.item_selected.emit(i)
			return


func state_text(s: Node, n: int) -> String:
	var l: Label = s.find_child("slot_state_%d" % n, true, false)
	return l.text if l != null else "(none)"


# ---- the list, create, delete, reset, copy --------------------------------------------------------------------------------------

func slot_list_and_actions() -> void:
	var main = await boot()
	var lib: RomLibrary = main.library
	dummy(lib.rom_path(SHA), 0x200, 7)
	fake_save(lib.save_path(SHA, 1), [3]) # the pair's game, played before slots existed
	main.selected_rom = SHA
	main._fill_roms()
	await process_frame
	var more: Button = main.roms_box.find_child("Overflow", true, false)
	more.pressed.emit()
	await process_frame
	var menu := root.find_child("rom_menu", true, false)
	ok("g4_card_has_games_button", menu != null and menu.find_child("OpenSlots", true, false) != null)
	menu.find_child("OpenSlots", true, false).pressed.emit()
	await process_frame
	await process_frame
	var s: Control = main.slots_screen
	ok("g4_list_opens", s != null and is_instance_valid(s))
	if s == null:
		main.queue_free()
		return
	var plays := []
	s.play_slot.connect(func(n: int, k: String): plays.append([n, k]))
	var cards := range(1, 7).filter(func(n): return s.find_child("slot_%d" % n, true, false) != null)
	ok("g4_list_has_six_places", cards.size() == 6, str(cards))
	ok("g4_list_slot1_holds_a_game_together", s.find_child("slot_title_1", true, false).text == "Save file 1 · Together" and state_text(s, 1).begins_with("Has a save"), state_text(s, 1))
	ok("g4_list_slot1_has_play_and_settings", button_named(s, "slot_play_1").text == "Continue" and s.find_child("slot_more_1", true, false) != null)
	ok("g4_list_free_places_offer_a_new_game", [2, 3, 4, 5, 6].all(func(n): return s.find_child("slot_new_%d" % n, true, false) != null and state_text(s, n) == "Free save file"))
	await press(s, "slot_play_1") # the lobby takes it from here (the dummy ROM is refused); the list is opened again
	ok("g4_play_emits_slot_and_kind", plays == [[1, "together"]], str(plays))
	clear_dialogs()
	main._open_slots()
	await process_frame
	s = main.slots_screen
	# create: a place chooses its kind and a profile as the template
	await press(s, "slot_new_3")
	ok("g4_create_card_opens", s.find_child("slot_create", true, false) != null)
	var kind: OptionButton = s.find_child("ctl_kind", true, false)
	var tpl: OptionButton = s.find_child("ctl_template", true, false)
	ok("g4_create_offers_kind_and_template", kind != null and tpl != null and not kind.disabled and tpl.item_count > 2 and s.find_child("ctl_hack_config", true, false) == null)
	var fields: Control = s.find_child("slot_create_fields", true, false)
	var summary: Label = s.find_child("slot_create_summary", true, false)
	ok("u1c_create_questions_are_folded", fields != null and not fields.visible and summary != null and kind.selected == -1 and summary.text == "Original", summary.text if summary != null else "")
	await press(s, "slot_create_options") # the card is drawn again: find its nodes again
	fields = s.find_child("slot_create_fields", true, false)
	ok("u1c_options_unfolds_the_questions", fields.visible)
	tpl = s.find_child("ctl_template", true, false)
	pick_text(tpl, "Easy")
	summary = s.find_child("slot_create_summary", true, false)
	ok("u1c_summary_follows_the_answers", summary.text.contains("Easy"), summary.text)
	await press(s, "slot_create_options")
	ok("u1c_options_folds_again", not s.find_child("slot_create_fields", true, false).visible)
	main._back(true)
	await process_frame
	ok("u1c_esc_closes_the_card_only", s.find_child("slot_create", true, false) == null and main.slots_screen == s and is_instance_valid(s))
	await press(s, "slot_new_3")
	kind = s.find_child("ctl_kind", true, false)
	tpl = s.find_child("ctl_template", true, false)
	ok("u1c_card_reopens_folded", not s.find_child("slot_create_fields", true, false).visible)
	pick_text(kind, "Alone")
	pick_text(tpl, "Easy")
	await press(s, "slot_create_ok")
	var r3 := record_of(main, 3)
	ok("g4_create_kind_and_template", r3.get("kind", "") == "alone" and r3.get("profile", "") == "easy" and int(r3.get("settings", {}).get("trainer_level", 0)) == -3, str(r3))
	ok("g4_create_slot_listed", s.find_child("slot_title_3", true, false).text == "Save file 3 · Alone" and state_text(s, 3).begins_with("Empty"), state_text(s, 3))
	ok("g4_slot2_kind_is_free", await create_kind_enabled(s, 2))
	# a create with the selector set to together; then the kind sticks
	await press(s, "slot_new_4")
	pick_text(s.find_child("ctl_kind", true, false), "Together with a partner")
	await press(s, "slot_create_ok")
	var r4 := record_of(main, 4)
	ok("g4_create_defaults", r4.get("kind", "") == "together" and r4.get("profile", "") == "" and r4.get("settings", {}).is_empty(), str(r4))
	# copy settings: the target is picked among the places with no game; a place with settings of its own asks again
	await press(s, "slot_copy_3")
	var d48 := dlg_named("D48")
	ok("g4_copy_asks_the_target", d48 != null and button(d48, "Save file 5") != null and button(d48, "Save file 2") != null and button(d48, "Save file 1") == null and button(d48, "Cancel") != null)
	button(d48, "Save file 5").pressed.emit()
	await process_frame
	var r5 := record_of(main, 5)
	ok("g4_copy_into_a_free_place", r5.get("kind", "") == "alone" and int(r5.get("settings", {}).get("trainer_level", 0)) == -3 and r5.get("profile", "") == "easy", str(r5))
	await press(s, "slot_copy_3")
	button(dlg_named("D48"), "Save file 4 · Together").pressed.emit()
	await process_frame
	var d49 := dlg_named("D49")
	ok("g4_copy_onto_settings_asks_to_replace", d49 != null and button(d49, "Replace the settings") != null)
	button(d49, "Cancel").pressed.emit()
	await process_frame
	ok("g4_copy_cancel_keeps", int(record_of(main, 4).get("settings", {}).get("trainer_level", 0)) == 0)
	await press(s, "slot_copy_3")
	button(dlg_named("D48"), "Save file 4 · Together").pressed.emit()
	await process_frame
	button(dlg_named("D49"), "Replace the settings").pressed.emit()
	await process_frame
	ok("g4_copy_replace_works", int(record_of(main, 4).get("settings", {}).get("trainer_level", 0)) == -3 and record_of(main, 4).get("kind", "") == "together")
	ok("g4_copy_never_into_a_started_slot", main._slot_store().copy_settings(SHA, 3, 1, main.cfg) == "has_game")
	# new game with the same settings: only a slot with a game has it; it asks first
	s.find_child("slot_more_3", true, false).pressed.emit()
	await process_frame
	var no_reset := dlg_named("slot_menu") != null and dlg_named("slot_menu").find_child("slot_reset_3", true, false) == null
	clear_dialogs()
	await process_frame
	await process_frame
	s.find_child("slot_more_1", true, false).pressed.emit()
	await process_frame
	var has_reset := dlg_named("slot_menu") != null and dlg_named("slot_menu").find_child("slot_reset_1", true, false) != null
	clear_dialogs()
	await process_frame
	await process_frame
	ok("g4_reset_only_with_a_game", no_reset and has_reset)
	await press(s, "slot_reset_1")
	var d47 := dlg_named("D47")
	ok("g4_reset_asks_first", d47 != null and button(d47, "New game with the same settings") != null)
	button(d47, "Cancel").pressed.emit()
	await process_frame
	ok("g4_reset_cancel_keeps", lib.slot_has_game(SHA, 1))
	await press(s, "slot_reset_1")
	button(dlg_named("D47"), "New game with the same settings").pressed.emit()
	await process_frame
	ok("g4_reset_clears_the_game_keeps_the_slot", not lib.slot_has_game(SHA, 1) and not record_of(main, 1).is_empty() and state_text(s, 1).begins_with("Empty"))
	# delete: refused while a game runs, asked with a danger dialog, then the place is free again
	fake_save(lib.save_path(SHA, 6), [4])
	main._slot_store().create(SHA, "together", 6, {}, {}, main.cfg)
	s.refresh()
	await process_frame
	main.core = RefCounted.new()
	await press(s, "slot_delete_6")
	main.core = null
	await process_frame
	ok("g4_delete_refused_in_a_game", dlg_named("D43") != null and dlg_named("D46") == null and lib.slot_has_game(SHA, 6))
	clear_dialogs()
	await process_frame
	await press(s, "slot_delete_6")
	var d46 := dlg_named("D46")
	ok("g4_delete_asks_first", d46 != null and button(d46, "Delete game") != null and lib.slot_has_game(SHA, 6))
	button(d46, "Cancel").pressed.emit()
	await process_frame
	ok("g4_delete_cancel_keeps", lib.slot_has_game(SHA, 6))
	await press(s, "slot_delete_6")
	button(dlg_named("D46"), "Delete game").pressed.emit()
	await process_frame
	ok("g4_delete_frees_the_place", not lib.slot_has_game(SHA, 6) and record_of(main, 6).is_empty() and state_text(s, 6) == "Free save file")
	await press(s, "slot_delete_5")
	ok("g4_delete_empty_place_says_so", dlg_named("D46") != null and button(dlg_named("D46"), "Delete this save file") != null)
	clear_dialogs()
	main.queue_free()
	await process_frame


func button_named(n: Node, node_name: String) -> Button:
	return n.find_child(node_name, true, false)


func create_kind_enabled(s: Control, n: int) -> bool:
	await press(s, "slot_new_%d" % n)
	var kind: OptionButton = s.find_child("ctl_kind", true, false)
	var yes: bool = kind != null and not kind.disabled and kind.selected == -1
	await press(s, "slot_create_cancel")
	return yes


# ---- the settings page: home, empty slot, started slot ---------------------------------------------------------------------------

func settings_pages() -> void:
	var main = await boot()
	var lib: RomLibrary = main.library
	var sha := "e".repeat(40)
	dummy(lib.rom_path(sha), 0x200, 9)
	fake_save(lib.save_path(sha, 1), [3])
	main.selected_rom = sha
	var store: SlotStore = main._slot_store()
	store.create(sha, "alone", 3, {}, {}, main.cfg)
	store.create(sha, "together", 4, {}, {}, main.cfg)
	# the portal home: the device's own values only
	main._open_settings()
	await process_frame
	var home := settings_screen_of(main)
	var texts: Array = find_all(home, "Label", []).map(func(l): return l.text)
	ok("g4_home_scope", home != null and home.scope == SettingsScreen.SCOPE_LOBBY)
	ok("g4_home_has_no_rules", ctl(home, "exp") == null and ctl(home, "capture") == null and ctl(home, "hack_config") == null and ctl(home, "rnd_ours") == null)
	ok("g4_home_has_the_device_values", ctl(home, "own_text_speed") != null or ctl(home, "own_indoors") != null or ctl(home, "own_autorun") != null)
	ok("g4_home_says_where_the_rules_are", home.rules_head != null and home.save_choices.size() > 0)
	home.closed.emit()
	await process_frame
	# an empty slot: everything editable, saved into that slot only
	main._open_slot_settings(3)
	await process_frame
	var sc := settings_screen_of(main)
	ok("g4_slot_scope", sc != null and sc.scope == SettingsScreen.SCOPE_SAVE and not sc.read_only and sc.slot_title == "Save file 3 · Alone")
	var exp_pick: OptionButton = ctl(sc, "exp")
	ok("g4_empty_slot_rule_editable", exp_pick != null and not exp_pick.disabled)
	var exp_before: Variant = main.settings.values.get("exp")
	var other := 0
	for i in exp_pick.item_count:
		if i != exp_pick.selected:
			other = i
			break
	exp_pick.select(other)
	exp_pick.item_selected.emit(other)
	await process_frame
	var saved: Variant = record_of(main, 3).get("settings", {}).get("exp")
	ok("g4_slot_edit_autosaved_into_the_slot", saved != null and saved != exp_before and saved == main.settings.values.get("exp") and record_of(main, 4).get("settings", {}).get("exp") == null, str(saved))
	ok("g4_slot_edit_leaves_the_old_sections", not main.cfg.has_section_key("settings", "exp") or main.cfg.get_value("settings", "exp") != saved)
	ok("g4_alone_slot_hides_pair_options", ctl(sc, "per_player") == null, "an alone slot 3 follows its kind")
	sc.closed.emit()
	await process_frame
	ok("g4_slot_closed_unbinds", main.settings.sha1 == "" and not main.settings.show_unsupported)
	# a slot that holds a game: shown, not editable
	main._open_slot_settings(1)
	await process_frame
	var st := settings_screen_of(main)
	var locked: OptionButton = ctl(st, "exp")
	ok("g4_started_slot_read_only", st.read_only and locked != null and locked.disabled)
	ok("g4_started_slot_says_so", find_all(st, "Label", []).any(func(l): return l.text.begins_with("This save file already holds a save")))
	st.closed.emit()
	await process_frame
	# the together slot shows the pair's options, the alone one does not
	main._open_slot_settings(4)
	await process_frame
	var sg := settings_screen_of(main)
	ok("g4_together_slot_shows_pair_options", ctl(sg, "per_player") != null)
	sg.closed.emit()
	await process_frame
	ok("g4_slot_values_apart", record_of(main, 4).get("settings", {}).get("exp") != record_of(main, 3).get("settings", {}).get("exp") and record_of(main, 4).get("settings", {}).get("exp") == exp_before)
	main.queue_free()
	await process_frame



func hack_main(id: String) -> Array:
	var main = await boot()
	var real: Array = preload("res://rom_hacks.gd").HACKS.filter(func(h): return h.id == id)
	var rec: Dictionary = real[0].duplicate()
	rec.sha1 = ("a" if id == "rr41" else "b").repeat(40)
	main.hacks.hacks = [rec]
	main.selected_rom = rec.sha1
	return [main, rec]


func hack_pages(id: String) -> void:
	var made: Array = await hack_main(id)
	var main: Node = made[0]
	var rec: Dictionary = made[1]
	var store: SlotStore = main._slot_store()
	var sha: String = rec.sha1
	store.create(sha, "together", 1, {}, {}, main.cfg)
	# 1. the slot page shows what the hack cannot take, greyed, with the hack's name
	main._open_slot_settings(1)
	await process_frame
	var sc := settings_screen_of(main)
	var lacked: Array = main.settings.unsupported_ids().filter(func(i): return not Settings.is_rnd(i) and main.settings.entry(i).get("live", false) and main.settings.owner_of(i) == "slot")
	var seen := 0
	var wrong: Array = []
	for lid: String in lacked:
		var tag: Label = sc.find_child("unsupported_" + lid, true, false)
		if tag == null:
			continue
		seen += 1
		var c: Node = ctl(sc, lid)
		if tag.text != "Not supported by %s" % rec.name or (c != null and "disabled" in c and not c.disabled):
			wrong.append(lid)
	ok("g4_%s_greyed_rows_name_the_hack" % id, seen > 0 and wrong.is_empty(), "%d rows, wrong %s" % [seen, str(wrong)])
	var missing: Array = lacked.filter(func(i): return sc.find_child("unsupported_" + i, true, false) == null and main.settings.is_listed(i))
	ok("g4_%s_unsupported_not_hidden" % id, missing.is_empty(), str(missing.map(func(i): return [i, main.settings.support_of(i), ctl(sc, i) != null])))
	# 2. the configuration choice and the mode picker
	var conf: OptionButton = ctl(sc, "hack_config")
	var mode: OptionButton = ctl(sc, "hack_mode")
	ok("g4_%s_config_choice" % id, conf != null and conf.item_count == 2 and conf.get_item_text(0) == "Portal configuration" and conf.get_item_text(1) == "Hack configuration" and not conf.disabled)
	var want_modes: Array = HackCfg.modes(id)
	ok("g4_%s_mode_picker" % id, mode != null and mode.item_count == want_modes.size() + 1 and mode.get_item_text(0) == "Ask in the game"
		and range(want_modes.size()).all(func(i): return mode.get_item_text(i + 1) == want_modes[i][1]), str(mode.item_count if mode != null else -1))
	pick_text(mode, want_modes[want_modes.size() - 1][1])
	await process_frame
	ok("g4_%s_mode_saved_in_the_slot" % id, record_of(main, 1).get("settings", {}).get("hack_mode") == want_modes[want_modes.size() - 1][0])
	var rnd: OptionButton = ctl(sc, "hack_rnd")
	pick_text(rnd, "Choose the switches")
	await process_frame
	var bit0: CheckBox = sc.find_child("rnd_bit_0", true, false)
	ok("g4_%s_rnd_switches" % id, bit0 != null and bit0.text == "Species" and sc.find_child("rnd_bit_%d" % (HackCfg.rnd_names(id).size() - 1), true, false) != null)
	if bit0 != null:
		bit0.button_pressed = true
		bit0.toggled.emit(true)
		await process_frame
	ok("g4_%s_rnd_mask_saved" % id, int(record_of(main, 1).get("settings", {}).get("hack_rnd", -1)) == 1, str(record_of(main, 1).get("settings", {})))
	if id == "rr41": # Species and Scaled species are one question's two answers
		var bit1: CheckBox = sc.find_child("rnd_bit_1", true, false)
		bit1.button_pressed = true
		bit1.toggled.emit(true)
		await process_frame
		ok("g4_rr41_species_exclusive", int(record_of(main, 1).get("settings", {}).get("hack_rnd", -1)) == 2)
	# 3. hack configuration: the keys the hack owns grey out with the reason
	var before_ai: Variant = main.settings.values.get("ai_level")
	pick_text(ctl(sc, "hack_config"), "Hack configuration")
	await process_frame
	await process_frame
	sc = settings_screen_of(main)
	ok("g4_%s_hack_config_saved" % id, record_of(main, 1).get("settings", {}).get("hack_config") == "hack" and main.settings.hack_config_on())
	var owned: Array = main.settings.owned_ids().filter(func(i): return main.settings.entry(i).get("live", false) and not main.settings.entry(i).get("custom", false))
	var shown_owned: Array = owned.filter(func(i): return sc.find_child("owned_" + i, true, false) != null)
	ok("g4_%s_owned_rows_shown_with_reason" % id, shown_owned.size() > 5 and sc.find_child("owned_ai_level", true, false).text.begins_with("Set by "), "%d of %d" % [shown_owned.size(), owned.size()])
	var enabled: Array = shown_owned.filter(func(i): return ctl(sc, i) != null and "disabled" in ctl(sc, i) and not ctl(sc, i).disabled)
	ok("g4_%s_owned_rows_greyed" % id, enabled.is_empty(), str(enabled))
	ok("g4_%s_owned_rows_go_out_as_defaults" % id, main.settings.for_client().rules.get("ai_level") == main.settings.entry("ai_level").default and before_ai != null)
	ok("g4_%s_mode_picker_gone_under_hack_config" % id, ctl(sc, "hack_mode") == null)
	ok("g4_%s_pair_rules_stay_ours" % id, main.settings.is_owned("pair_flee") == false and main.settings.is_owned("exp_mult") == true)
	sc.closed.emit()
	await process_frame
	# 4. the same hack's list: a new game asks for the configuration first
	main._open_slots()
	await process_frame
	var s: Control = main.slots_screen
	await press(s, "slot_new_3")
	var conf2: OptionButton = s.find_child("ctl_hack_config", true, false)
	ok("g4_%s_create_offers_configuration" % id, conf2 != null and conf2.item_count == 2 and s.find_child("ctl_hack_mode", true, false) != null)
	pick_text(s.find_child("ctl_hack_mode", true, false), want_modes[0][1])
	pick_text(s.find_child("ctl_kind", true, false), "Alone")
	await press(s, "slot_create_ok")
	var r3: Dictionary = record_of(main, 3).get("settings", {})
	ok("g4_%s_create_portal_mode" % id, r3.get("hack_config") == "portal" and r3.get("hack_mode") == want_modes[0][0], str(r3))
	await press(s, "slot_new_4")
	pick_text(s.find_child("ctl_hack_config", true, false), "Hack configuration")
	await process_frame
	ok("g4_%s_create_hack_hides_mode" % id, s.find_child("ctl_hack_mode", true, false) == null)
	pick_text(s.find_child("ctl_kind", true, false), "Alone")
	await press(s, "slot_create_ok")
	var r4: Dictionary = record_of(main, 4).get("settings", {})
	ok("g4_%s_create_hack_configuration" % id, r4.get("hack_config") == "hack" and r4.get("hack_mode") == "ask", str(r4))
	# 5. the configuration is fixed once the run has started
	fake_save(main.library.save_path(sha, 4), [2])
	main._open_slot_settings(4, "", s)
	await process_frame
	var started := settings_screen_of(main)
	var c4: OptionButton = ctl(started, "hack_config")
	ok("g4_%s_config_locked_once_started" % id, c4 != null and c4.disabled and started.find_child("hack_card_fixed", true, false) != null)
	started.closed.emit()
	await process_frame
	main.queue_free()
	await process_frame


func no_hack_card() -> void:
	var main = await boot()
	var sha := "f".repeat(40)
	dummy(main.library.rom_path(sha), 0x200, 3)
	main.selected_rom = sha
	main._slot_store().create(sha, "together", 1, {}, {}, main.cfg)
	main._open_slot_settings(1)
	await process_frame
	var sc := settings_screen_of(main)
	ok("g4_plain_game_has_no_hack_card", sc != null and sc.find_child("hack_card", true, false) == null and ctl(sc, "hack_config") == null)
	sc.closed.emit()
	await process_frame
	main._open_slots()
	await process_frame
	await press(main.slots_screen, "slot_new_2")
	ok("g4_plain_game_create_has_no_configuration", main.slots_screen.find_child("ctl_hack_config", true, false) == null)
	main.queue_free()
	await process_frame


# One line per record for a private test, which compares them with lua/data/hackcfg.lua and lua/lib/rules.lua. The owned keys are
# the catalog's rule keys plus the rnd_* keys the Lua defaults hold (the same list: the catalog has every Lua rule key)
func dump_mirror() -> void:
	var st := Settings.new()
	var keys: Array = st.catalog.filter(func(e): return e.get("owner", "") == "slot" and not e.get("custom", false)).map(func(e): return e.id)
	for k in HackCfg.KEYS:
		keys.append(k)
	for id in HackCfg.ids():
		print("G4HC %s %s" % [id, JSON.stringify({"name": HackCfg.name_of(id), "modes": HackCfg.modes(id), "rnd": HackCfg.rnd_names(id),
			"exclusive": HackCfg.RECORDS[id].exclusive, "owned": HackCfg.owned(id, keys)})])
