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
	await get_back_and_export()
	await import_save()
	await import_other_game()
	await damaged_save()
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
	ok("g4_delete_asks_first", d46 != null and button(d46, "Delete this save file") != null and lib.slot_has_game(SHA, 6))
	button(d46, "Cancel").pressed.emit()
	await process_frame
	ok("g4_delete_cancel_keeps", lib.slot_has_game(SHA, 6))
	await press(s, "slot_delete_6")
	button(dlg_named("D46"), "Delete this save file").pressed.emit()
	await process_frame
	ok("g4_delete_frees_the_place", not lib.slot_has_game(SHA, 6) and record_of(main, 6).is_empty() and state_text(s, 6) == "Free save file")
	await press(s, "slot_delete_5")
	ok("g4_delete_empty_place_says_so", dlg_named("D46") != null and button(dlg_named("D46"), "Delete this save file") != null)
	clear_dialogs()
	main.queue_free()
	await process_frame


# A battery save whose one good copy says this play time (save_peek.gd reads it): 14 sectors with their footer and checksum
func played_save(path: String, minutes: int) -> void:
	var data := PackedByteArray()
	data.resize(0x20000)
	for i in 14:
		var at := i * 0x1000
		if i == 0:
			data.encode_u16(at + 0x0E, minutes / 60)
			data.encode_u8(at + 0x10, minutes % 60)
		var sum := 0
		for o in range(0, 0xF2C, 4):
			sum = (sum + data.decode_u32(at + o)) & 0xFFFFFFFF
		data.encode_u16(at + 0xFF4, i)
		data.encode_u16(at + 0xFF6, ((sum >> 16) + sum) & 0xFFFF)
		data.encode_u32(at + 0xFF8, 0x08012025)
		data.encode_u32(at + 0xFFC, 1)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


# ---- get a save back, export ----------------------------------------------------------------------------------------------------

func get_back_and_export() -> void:
	var main = await boot()
	var lib: RomLibrary = main.library
	var sha := "d".repeat(40)
	dummy(lib.rom_path(sha), 0x200, 8)
	main.selected_rom = sha
	wipe_tree(lib.slot_backups_dir(sha, 1))
	var store: SlotStore = main._slot_store()
	store.create(sha, "alone", 1, {}, {"name": "Mine"}, main.cfg)
	fake_save(lib.save_path(sha, 1), [3])
	var bytes := FileAccess.get_file_as_bytes(lib.save_path(sha, 1))
	var s := SlotScreen.new()
	var state := {"busy": false}
	s.busy = func() -> bool: return state.busy
	s.setup(store, sha, "A game", main.settings, main.cfg)
	main.add_child(s)
	await process_frame
	var out := "user://exported.sav"
	s.save_picker = func(_name: String, on_path: Callable): on_path.call(out)
	s.find_child("slot_more_1", true, false).pressed.emit()
	await process_frame
	var menu := dlg_named("slot_menu")
	ok("g4_nothing_to_get_back_yet", menu.find_child("slot_restore_1", true, false) == null)
	menu.find_child("slot_export_1", true, false).pressed.emit()
	await process_frame
	ok("g4_export_is_the_save_byte_for_byte", FileAccess.get_file_as_bytes(out) == bytes and FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == bytes
		and dlg_named("export_done_dialog") != null)
	ok("g4_export_says_the_folder", dlg_text(dlg_named("export_done_dialog")).contains(ProjectSettings.globalize_path(out).get_base_dir().get_file()), dlg_text(dlg_named("export_done_dialog")))
	clear_dialogs()
	await process_frame
	# two hours of play that no copy holds: the card says so where an uninstall erases the saves, until the save is exported
	played_save(lib.save_path(sha, 1), 119)
	ok("copy_short_game_is_quiet", store.uncopied(sha, 1, main.cfg) == 0)
	played_save(lib.save_path(sha, 1), 200)
	ok("copy_long_game_counts", store.uncopied(sha, 1, main.cfg) == 200, str(store.uncopied(sha, 1, main.cfg)))
	main.games_ctl.uninstall_erases = false
	main.games_ctl._fill_games()
	ok("copy_computer_card_is_quiet", main.games_box.find_child("Game_*", true, false) != null and main.games_box.find_child("CopyLine", true, false) == null)
	main.games_ctl.uninstall_erases = true
	main.games_ctl._fill_games()
	var line: Node = main.games_box.find_child("CopyLine", true, false)
	ok("copy_phone_card_says_it", line != null and line.get_child(0).text.contains("3 h 20 min") and line.find_child("KeepCopy", true, false) is Button)
	s.changed.connect(main.games_ctl._fill_games)
	s.write_save(1, out)
	ok("copy_exported_and_quiet", store.uncopied(sha, 1, main.cfg) == 0 and main.games_box.find_child("CopyLine", true, false) == null)
	# a controller's focus after "Saved as": the card was built again under the dialog
	main.gamepad.add_device(0, "Test pad", "guid-m", false, 0)
	var picker := func(_name: String, on_path: Callable): on_path.call(out)
	for way in ["keep", "menu"]:
		clear_dialogs() # the "Saved as" of an earlier export must not answer for this one
		await process_frame
		played_save(lib.save_path(sha, 1), 320)
		main.games_ctl._fill_games()
		await process_frame
		var card: Node = main.games_box.find_child("Game_*", true, false)
		var from: Button = card.find_child("KeepCopy", true, false) if way == "keep" else card.find_child("GameButtons", true, false).get_child(card.find_child("GameButtons", true, false).get_child_count() - 1)
		from.grab_focus()
		var helper: SlotScreen = main.games_ctl._slot_helper({"sha1": sha, "slot": 1, "game": "A game", "kind": "alone"})
		helper.save_picker = picker
		if way == "keep":
			helper.export_save(1)
		else:
			from.pressed.emit()
			await process_frame
			main.games_helper.save_picker = picker
			dlg_named("slot_menu").find_child("slot_export_1", true, false).pressed.emit()
		await process_frame
		await process_frame
		dlg_named("export_done_dialog").find_child("ok", true, false).pressed.emit()
		for i in 4:
			await process_frame
		var held: Control = root.gui_get_focus_owner()
		ok("copy_%s_focus_stays_on_the_games" % way, held != null and main.games_box.is_ancestor_of(held), str(held))
		clear_dialogs()
		await process_frame
	played_save(lib.save_path(sha, 1), 200)
	s.write_save(1, out) # the copy the checks below count from
	clear_dialogs()
	await process_frame
	played_save(lib.save_path(sha, 1), 330)
	ok("copy_asked_again_later", store.uncopied(sha, 1, main.cfg) == 130)
	played_save(lib.save_path(sha, 1), 150) # another game in the same place: the old copy is not of this one
	ok("copy_new_game_starts_over", store.uncopied(sha, 1, main.cfg) == 150)
	played_save(lib.save_path(sha, 1), 200)
	s.write_save(1, out)
	store.reset(sha, 1, main.cfg) # New game with the same settings: the copy made before is of the game that went
	played_save(lib.save_path(sha, 1), 330)
	ok("copy_after_new_game_counts_it_all", store.uncopied(sha, 1, main.cfg) == 330, str(store.uncopied(sha, 1, main.cfg)))
	played_save(out, 500)
	ok("copy_import_works", store.import_save(sha, 1, FileAccess.get_file_as_bytes(out), "", main.cfg) == "")
	ok("copy_imported_save_is_a_copy", store.uncopied(sha, 1, main.cfg) == 0, str(store.uncopied(sha, 1, main.cfg))) # the player has that file
	clear_dialogs()
	await process_frame
	fake_save(lib.save_path(sha, 1), [3])
	# an export that cannot be finished leaves the previous export of that name whole
	var kept := "user://kept.sav"
	dummy(kept, 64, 9)
	var before := FileAccess.get_file_as_bytes(kept)
	DirAccess.make_dir_recursive_absolute(kept + ".tmp/x")
	s.write_save(1, kept)
	ok("g4_failed_export_keeps_the_old_one", FileAccess.get_file_as_bytes(kept) == before and dlg_named("export_error_dialog") != null)
	wipe_tree(kept + ".tmp")
	DirAccess.remove_absolute(kept)
	clear_dialogs()
	await process_frame
	# the picker shows .srm too, the name other emulators give the same file
	var filters: Array = []
	s.open_picker = func(filter_text: String, _on_path: Callable): filters.append(filter_text)
	s.import_save(1)
	ok("g4_import_shows_srm", filters.size() == 1 and "*.sav" in str(filters[0]) and "*.srm" in str(filters[0]), str(filters))
	s.open_picker = Callable()
	# a damaged record file: the games are kept, their names are not, and the screen says so
	var records := FileAccess.get_file_as_bytes(store.sidecar_path(sha))
	var side := FileAccess.open(store.sidecar_path(sha), FileAccess.WRITE)
	side.store_string("{ broken")
	side.close()
	s.refresh()
	var told: Node = s.find_child("slots_damaged", true, false)
	ok("g4_damaged_records_are_told", told != null and FileAccess.file_exists(store.sidecar_path(sha) + ".bad"))
	if told != null:
		told.find_child("slots_damaged_dismiss", true, false).pressed.emit()
		await process_frame
	ok("g4_damaged_records_told_until_dismissed", s.find_child("slots_damaged", true, false) == null)
	side = FileAccess.open(store.sidecar_path(sha), FileAccess.WRITE)
	side.store_buffer(records)
	side.close()
	DirAccess.remove_absolute(store.sidecar_path(sha) + ".bad")
	s.refresh()
	s.write_save(1, lib.save_path(sha, 1))
	ok("g4_export_never_onto_the_save_itself", FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == bytes and dlg_named("export_error_dialog") != null)
	clear_dialogs()
	await process_frame
	await press(s, "slot_delete_1")
	ok("g4_delete_says_a_copy_is_kept", dlg_text(dlg_named("D46")).contains("Get a save back") and not dlg_text(dlg_named("D46")).contains("cannot be undone"))
	button(dlg_named("D46"), "Delete this save file").pressed.emit()
	await process_frame
	var get_back: Button = s.find_child("slot_restore_1", true, false)
	ok("g4_empty_place_offers_the_deleted_game", get_back != null and not lib.slot_has_game(sha, 1))
	state.busy = true
	get_back.pressed.emit()
	await process_frame
	ok("g4_restore_refused_in_a_game", dlg_named("restore_busy_dialog") != null and dlg_named("restore_list") == null)
	clear_dialogs()
	await process_frame
	state.busy = false
	get_back.pressed.emit()
	await process_frame
	var list := dlg_named("restore_list")
	ok("g4_restore_list_names_the_game", list != null and dlg_text(list) != "" and list.find_child("restore_0", true, false).text.ends_with("Deleted game"))
	list.find_child("restore_0", true, false).pressed.emit()
	await process_frame
	ok("g4_restore_asks_first", dlg_named("D52") != null and not lib.slot_has_game(sha, 1))
	state.busy = true # a room opened while the question was up
	button(dlg_named("D52"), "Get it back").pressed.emit()
	await process_frame
	ok("g4_restore_refused_at_the_last_step", not lib.slot_has_game(sha, 1) and dlg_named("restore_busy_dialog") != null)
	clear_dialogs()
	await process_frame
	state.busy = false
	s.find_child("slot_restore_1", true, false).pressed.emit()
	await process_frame
	dlg_named("restore_list").find_child("restore_0", true, false).pressed.emit()
	await process_frame
	button(dlg_named("D52"), "Get it back").pressed.emit()
	await process_frame
	ok("g4_restore_brings_the_game_and_its_name", FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == bytes and store.get_slot(sha, 1, main.cfg).get("name") == "Mine"
		and s.find_child("slot_title_1", true, false).text == "Mine" and dlg_named("restore_done_dialog") != null)
	clear_dialogs()
	await process_frame
	# a kept copy of a game played together: the saves the partners have in common win over it when they meet, and the question says so
	store.create(sha, "together", 4, {}, {}, main.cfg)
	fake_save(lib.save_path(sha, 4), [5])
	var copies := lib.slot_backups_dir(sha, 4)
	DirAccess.make_dir_recursive_absolute(copies)
	fake_save(copies.path_join("1700000000-9.sav"), [7])
	var copy: Dictionary = s._restorable(4).filter(func(i: Dictionary) -> bool: return not i.deleted)[0]
	s._confirm_restore(4, copy)
	ok("g4_restore_nothing_shared_no_warning", dlg_named("D52") != null and not dlg_text(dlg_named("D52")).contains("in common"))
	clear_dialogs()
	await process_frame
	var cps := lib.checkpoints_path(sha, 4)
	DirAccess.make_dir_recursive_absolute(cps)
	dummy(cps.path_join("0a1b2c3d-5.ss"), 16, 1)
	var index := FileAccess.open(cps.path_join("index.json"), FileAccess.WRITE)
	index.store_string(JSON.stringify({"pairs": {"0a1b2c3d": {"auto": [{"id": "0a1b2c3d-5", "t": 1700000100}], "slots": {}}}}))
	index.close()
	s._confirm_restore(4, copy)
	ok("g4_restore_says_the_shared_saves_win", dlg_text(dlg_named("D52")).contains("in common"))
	clear_dialogs()
	await process_frame
	s._confirm_restore(4, {"name": "x", "deleted": true, "time": 1700000000})
	ok("g4_restore_deleted_game_brings_its_own", not dlg_text(dlg_named("D52")).contains("in common"))
	clear_dialogs()
	await process_frame
	# an older kept copy put back: no exported copy holds what is played from here on
	played_save(lib.save_path(sha, 1), 101)
	wipe_tree(lib.slot_backups_dir(sha, 1))
	ok("copy_old_copy_kept", lib.backup_save(sha, 1, false) == "" and lib.list_backups(sha, 1).size() == 1)
	played_save(lib.save_path(sha, 1), 300)
	s.write_save(1, out)
	clear_dialogs()
	ok("copy_old_copy_restored", store.restore_backup(sha, 1, lib.list_backups(sha, 1).back(), "", main.cfg) == "")
	played_save(lib.save_path(sha, 1), 340)
	ok("copy_after_restore_counts_it_all", store.uncopied(sha, 1, main.cfg) == 340, str(store.uncopied(sha, 1, main.cfg)))
	main.queue_free()
	await process_frame


# ---- import a save (.sav) -----------------------------------------------------------------------------------------------------
func import_save() -> void:
	var main = await boot()
	var lib: RomLibrary = main.library
	var sha := "e".repeat(40)
	dummy(lib.rom_path(sha), 0x200, 9)
	main.selected_rom = sha
	for n in [1, 2]:
		wipe_tree(lib.slot_backups_dir(sha, n))
		wipe_tree(lib.checkpoints_path(sha, n))
		DirAccess.remove_absolute(lib.save_path(sha, n))
	DirAccess.remove_absolute(lib.saves_dir.path_join(sha + ".slots.json"))
	var store: SlotStore = main._slot_store()
	store.create(sha, "alone", 1, {}, {"name": "Mine"}, main.cfg)
	fake_save(lib.save_path(sha, 1), [3])
	var bytes := FileAccess.get_file_as_bytes(lib.save_path(sha, 1))
	var s := SlotScreen.new()
	var state := {"busy": false, "pick": "user://imp_out.sav", "asked": 0}
	s.busy = func() -> bool: return state.busy
	s.setup(store, sha, "A game", main.settings, main.cfg)
	main.add_child(s)
	await process_frame
	s.save_picker = func(_name: String, on_path: Callable): on_path.call("user://imp_out.sav")
	s.open_picker = func(_filter: String, on_path: Callable):
		state.asked += 1
		if state.pick != "": # "" = the dialog was cancelled
			on_path.call(state.pick)
	s.export_save(1)
	clear_dialogs()
	await process_frame
	store.delete(sha, 1, main.cfg)
	s.refresh()
	await process_frame
	var free_btn: Button = s.find_child("slot_import_1", true, false)
	ok("imp_a_free_place_offers_it", free_btn != null and free_btn.focus_mode == Control.FOCUS_ALL and not free_btn.disabled)
	state.busy = true
	free_btn.pressed.emit()
	await process_frame
	ok("imp_refused_in_a_game", state.asked == 0 and dlg_named("restore_busy_dialog") != null)
	clear_dialogs()
	await process_frame
	state.busy = false
	state.pick = ""
	free_btn.pressed.emit()
	await process_frame
	ok("imp_a_cancelled_picker_changes_nothing", state.asked == 1 and not lib.slot_has_game(sha, 1) and not store.exists(sha, 1, main.cfg))
	dummy("user://imp_small.sav", 1000, 1)
	fake_save("user://imp_blank.sav", [])
	for bad: Array in [["user://imp_small.sav", "size"], ["user://imp_blank.sav", "no_game"], ["user://imp_missing.sav", "unreadable"]]:
		state.pick = bad[0]
		free_btn.pressed.emit()
		await process_frame
		ok("imp_refused_%s" % bad[1], dlg_named("import_refused_dialog") != null and dlg_named("import_kind") == null and not lib.slot_has_game(sha, 1) and not store.exists(sha, 1, main.cfg))
		clear_dialogs()
		await process_frame
	state.pick = "user://imp_out.sav"
	free_btn.pressed.emit()
	await process_frame
	ok("imp_a_new_place_asks_who_plays", dlg_named("import_kind") != null and not lib.slot_has_game(sha, 1))
	dlg_named("import_kind").find_child("import_alone", true, false).pressed.emit()
	await process_frame
	# fake_save's file holds no complete copy: a free place to play alone is asked about it too
	var asked_first := dlg_named("import_plan_dialog")
	ok("imp_an_unsure_file_is_asked_about", asked_first != null and dlg_text(asked_first).contains("may be damaged") and not lib.slot_has_game(sha, 1))
	if asked_first != null:
		button(asked_first, "Import").pressed.emit()
		await process_frame
	var rec := store.get_slot(sha, 1, main.cfg)
	ok("imp_export_delete_import_gives_the_same_bytes", FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == bytes and rec.get("kind") == "alone" and rec.get("origin") == "imported"
		and dlg_named("import_done_dialog") != null and not dlg_text(dlg_named("import_done_dialog")).contains("Get a save back"))
	clear_dialogs()
	await process_frame

	# over a game: the save, the checkpoints and the record are kept first, and nothing old is left to be loaded over the import
	store.update(sha, 1, {"name": "Kept"}, main.cfg)
	var cps := lib.checkpoints_path(sha, 1)
	DirAccess.make_dir_recursive_absolute(cps)
	dummy(cps.path_join("0a1b2c3d-5.ss"), 16, 1)
	dummy(cps.path_join("autosave.ss"), 16, 2)
	fake_save("user://imp_other.sav", [7])
	var other := FileAccess.get_file_as_bytes("user://imp_other.sav")
	state.pick = "user://imp_other.sav"
	await press(s, "slot_more_1")
	var menu := dlg_named("slot_menu")
	var item: Button = menu.find_child("slot_import_1", true, false)
	ok("imp_the_menu_offers_it_beside_export", item != null and item.focus_mode == Control.FOCUS_ALL and item.get_index() == menu.find_child("slot_export_1", true, false).get_index() + 1)
	item.pressed.emit()
	await process_frame
	var plan := dlg_named("import_plan_dialog")
	ok("imp_asks_before_replacing", plan != null and dlg_text(plan).contains("Kept") and dlg_text(plan).contains("kept in a copy") and not dlg_text(plan).contains("your partner")
		and FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == bytes)
	button(plan, "Cancel").pressed.emit()
	await process_frame
	ok("imp_cancel_changes_nothing", FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == bytes and FileAccess.file_exists(cps.path_join("autosave.ss")) and lib.list_deleted(sha, 1).size() == 1)
	clear_dialogs()
	await process_frame

	# the copy cannot be written (a file where the backups folder goes): nothing changes
	var good_backups := lib.backups_dir
	dummy("user://imp_blocked", 1, 1)
	lib.backups_dir = "user://imp_blocked"
	s.import_from(1, "user://imp_other.sav")
	button(dlg_named("import_plan_dialog"), "Import").pressed.emit()
	await process_frame
	ok("imp_a_failed_copy_changes_nothing", FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == bytes and FileAccess.file_exists(cps.path_join("autosave.ss"))
		and FileAccess.file_exists(cps.path_join("0a1b2c3d-5.ss")) and dlg_text(dlg_named("import_error_dialog")).contains("nothing was changed")
		and not FileAccess.file_exists(lib.save_path(sha, 1) + RomLibrary.RESTORING))
	lib.backups_dir = good_backups
	clear_dialogs()
	await process_frame

	s.import_from(1, "user://imp_other.sav")
	state.busy = true # a room opened while the question was up
	button(dlg_named("import_plan_dialog"), "Import").pressed.emit()
	await process_frame
	ok("imp_refused_at_the_last_step", FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == bytes and dlg_named("restore_busy_dialog") != null)
	clear_dialogs()
	await process_frame
	state.busy = false
	s.import_from(1, "user://imp_other.sav")
	button(dlg_named("import_plan_dialog"), "Import").pressed.emit()
	await process_frame
	ok("imp_over_a_game_leaves_only_the_imported_save", FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == other and not DirAccess.dir_exists_absolute(cps)
		and store.get_slot(sha, 1, main.cfg).get("name") == "Kept" and dlg_text(dlg_named("import_done_dialog")).contains("Get a save back"))
	clear_dialogs()
	await process_frame
	await press(s, "slot_more_1")
	dlg_named("slot_menu").find_child("slot_restore_1", true, false).pressed.emit()
	await process_frame
	var first: Button = dlg_named("restore_list").find_child("restore_0", true, false)
	ok("imp_what_was_there_is_listed", first != null and first.text.ends_with("Deleted game"))
	first.pressed.emit()
	await process_frame
	button(dlg_named("D52"), "Get it back").pressed.emit()
	await process_frame
	ok("imp_what_was_there_comes_back", FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == bytes and FileAccess.file_exists(cps.path_join("autosave.ss"))
		and FileAccess.file_exists(cps.path_join("0a1b2c3d-5.ss")))
	clear_dialogs()
	await process_frame

	# together: the partner has to do the same, also for a new place, and for the guest of a game
	state.pick = "user://imp_other.sav"
	s.import_save(2)
	await process_frame
	dlg_named("import_kind").find_child("import_together", true, false).pressed.emit()
	await process_frame
	ok("imp_together_new_place_says_the_partner_sentence", dlg_text(dlg_named("import_plan_dialog")).contains("your partner must import") and not lib.slot_has_game(sha, 2))
	button(dlg_named("import_plan_dialog"), "Import").pressed.emit()
	await process_frame
	ok("imp_together_written", FileAccess.get_file_as_bytes(lib.save_path(sha, 2)) == other and store.get_slot(sha, 2, main.cfg).get("kind") == "together")
	clear_dialogs()
	await process_frame
	store.update(sha, 2, {"role": "guest"}, main.cfg)
	s.refresh()
	await process_frame
	await press(s, "slot_more_2")
	ok("imp_a_guest_may_import", not dlg_named("slot_menu").find_child("slot_import_2", true, false).disabled)
	clear_dialogs()
	main.queue_free()
	await process_frame


# A save of another game into Emerald through the save list: asked before anything else, and each of the three answers
func import_other_game() -> void:
	var made := preload("res://tests/check_save_peek.gd")
	var main = await boot()
	var lib: RomLibrary = main.library
	var em := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
	dummy(lib.rom_path(em), 0x200, 9)
	main.selected_rom = em
	for n in [1, 2]:
		wipe_tree(lib.slot_backups_dir(em, n))
		wipe_tree(lib.checkpoints_path(em, n))
		DirAccess.remove_absolute(lib.save_path(em, n))
	DirAccess.remove_absolute(lib.saves_dir.path_join(em + ".slots.json"))
	var store: SlotStore = main._slot_store()
	var theirs: PackedByteArray = made.of_game("frlg")
	var f := FileAccess.open("user://imp_firered.sav", FileAccess.WRITE)
	f.store_buffer(theirs)
	f.close()
	var s := SlotScreen.new()
	var asked := [0]
	s.busy = func() -> bool: return false
	s.setup(store, em, "Emerald", main.settings, main.cfg)
	main.add_child(s)
	await process_frame
	s.open_picker = func(_filter: String, on_path: Callable):
		asked[0] += 1
		if asked[0] != 2: # the second opening is cancelled
			on_path.call("user://imp_firered.sav")
	s.import_save(1)
	await process_frame
	var d := dlg_named("import_other_dialog")
	ok("imp_other_game_is_asked_before_who_plays", d != null and dlg_named("import_kind") == null and dlg_text(d).contains("FireRed or LeafGreen") and dlg_text(d).contains("Emerald"), dlg_text(d))
	if d != null:
		d.cancel()
		await process_frame
		ok("imp_other_game_cancel_changes_nothing", not lib.slot_has_game(em, 1) and not store.exists(em, 1, main.cfg) and ChoiceDialog.pending().is_empty())
		asked[0] = 0
		s.import_save(1)
		await process_frame
		dlg_named("import_other_dialog").find_child("other_file", true, false).pressed.emit()
		await process_frame
		ok("imp_other_game_choose_another_opens_the_picker", asked[0] == 2 and not lib.slot_has_game(em, 1) and ChoiceDialog.pending().is_empty(), str(asked))
		fake_save(lib.save_path(em, 1), [3])
		var mine := FileAccess.get_file_as_bytes(lib.save_path(em, 1))
		s.refresh()
		s.import_save(1)
		await process_frame
		dlg_named("import_other_dialog").find_child("anyway", true, false).pressed.emit()
		await process_frame
		var plan := dlg_named("import_plan_dialog")
		ok("imp_confirmation_says_what_is_in_the_file", plan != null and dlg_text(plan).contains("12 h 40") and dlg_text(plan).contains("2 badges · RALTS Lv. 9")
			and FileAccess.get_file_as_bytes(lib.save_path(em, 1)) == mine, dlg_text(plan))
		button(plan, "Import").pressed.emit()
		await process_frame
		ok("imp_other_game_anyway_imports_and_keeps_the_old_one", FileAccess.get_file_as_bytes(lib.save_path(em, 1)) == theirs and lib.list_deleted(em, 1).size() == 1)
	clear_dialogs()
	s.queue_free()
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


func whole_save(seed_: int) -> PackedByteArray:
	var d := PackedByteArray()
	d.resize(0x20000)
	for id in 14:
		var at: int = id * 0x1000
		d.encode_u32(at, seed_)
		d.encode_u16(at + 0xFF4, id)
		d.encode_u16(at + 0xFF6, seed_)
		d.encode_u32(at + 0xFF8, 0x08012025)
		d.encode_u32(at + 0xFFC, 7)
	return d


func put(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


# An image the core runs (a header and a loop), so that "the game starts" is a running core and not a refused load
func loop_rom(path: String) -> void:
	var b := PackedByteArray()
	b.resize(0x1000000)
	b.encode_u32(0, 0xEA00002E)
	b[0xB2] = 0x96
	b.encode_u32(0xC0, 0xEAFFFFFE)
	put(path, b)


func kept(lib: RomLibrary, sha: String) -> Array:
	return lib.list_backups(sha, 1).map(func(n): return FileAccess.get_file_as_bytes(lib.slot_backups_dir(sha, 1).path_join(n)))


# A fresh device whose slot 1 holds `save` with `copies` kept, started as Play would; returns [main, what ran]
func start_damaged(sha: String, save: PackedByteArray, copies: Array) -> Array:
	var main = await boot()
	var lib: RomLibrary = main.library
	wipe(lib.slot_backups_dir(sha, 1))
	loop_rom(lib.rom_path(sha))
	put(lib.save_path(sha, 1), save)
	for i in copies.size():
		put(lib.slot_backups_dir(sha, 1).path_join("%d-0.sav" % (1000 + i)), copies[i])
	main.selected_rom = sha
	var ran := []
	main.slot_pick = 1
	main.play_ctl._play("", "127.0.0.1:7999", false, true, "", func(): ran.append(1))
	await process_frame
	return [main, ran]


func drop(main: Node) -> void:
	main.core = null
	clear_dialogs()
	main.queue_free()
	await process_frame


func damaged_save() -> void:
	if not ClassDB.class_exists("MgbaCore"):
		print("UI g4_damaged_save=skip (no mGBA core)")
		return
	var sha := "d".repeat(40)
	var good := whole_save(5)
	var bad := good.duplicate()
	for i in range(0x3000, 0x20000):
		bad[i] = 0
	var r: Array = await start_damaged(sha, bad, [good])
	var main = r[0]
	var lib: RomLibrary = main.library
	var d: Node = dlg_named("D55")
	ok("g4_damaged_asks_before_starting", d != null and main.core == null and r[1].is_empty() and FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == bad and kept(lib, sha) == [good])
	var was_asked := d != null
	if was_asked:
		button(d, "Cancel").pressed.emit()
		await process_frame
	ok("g4_damaged_cancel_changes_nothing", was_asked and main.core == null and FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == bad and kept(lib, sha) == [good])
	await drop(main)
	r = await start_damaged(sha, bad, [good])
	main = r[0]
	d = dlg_named("D55")
	if d != null:
		button(d, "Use the copy").pressed.emit()
	var restored := FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) if d != null else PackedByteArray()
	ok("g4_damaged_copy_restored_and_game_starts", restored == good and r[1] == [1] and main.core != null)
	ok("g4_damaged_bytes_are_kept", kept(main.library, sha).has(bad) and kept(main.library, sha).has(good))
	await drop(main)
	r = await start_damaged(sha, bad, [good])
	main = r[0]
	d = dlg_named("D55")
	if d != null:
		button(d, "Start anyway").pressed.emit()
	ok("g4_damaged_start_anyway_starts", d != null and r[1] == [1] and main.core != null and kept(main.library, sha).has(bad) and kept(main.library, sha).has(good))
	await drop(main)
	r = await start_damaged(sha, bad, [])
	ok("g4_damaged_without_a_copy_starts", dlg_named("D55") == null and r[1] == [1] and r[0].core != null)
	await drop(r[0])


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
	ok("g4_%s_config_choice" % id, conf != null and conf.item_count == 2 and conf.get_item_text(0) == "App configuration" and conf.get_item_text(1) == "Hack configuration" and not conf.disabled)
	var want_modes: Array = HackCfg.modes(id)
	ok("g4_%s_mode_picker" % id, mode != null and mode.item_count == want_modes.size() + 1 and mode.get_item_text(0) == "Ask in the game"
		and range(want_modes.size()).all(func(i): return mode.get_item_text(i + 1) == want_modes[i][1]), str(mode.item_count if mode != null else -1))
	pick_text(mode, want_modes[want_modes.size() - 1][1])
	await process_frame
	ok("g4_%s_mode_saved_in_the_slot" % id, record_of(main, 1).get("settings", {}).get("hack_mode") == want_modes[want_modes.size() - 1][0])
	var rnd: OptionButton = ctl(sc, "hack_rnd")
	rnd.grab_focus() # a pad or the keyboard: the focus is on the control being used
	pick_text(rnd, "Choose the switches")
	await process_frame
	ok("g4_%s_rnd_pick_keeps_focus" % id, sc.get_viewport().gui_get_focus_owner() == ctl(sc, "hack_rnd"))
	var bit0: CheckBox = sc.find_child("rnd_bit_0", true, false)
	ok("g4_%s_rnd_switches" % id, bit0 != null and bit0.text == "Species" and sc.find_child("rnd_bit_%d" % (HackCfg.rnd_names(id).size() - 1), true, false) != null)
	if bit0 != null:
		bit0.grab_focus()
		bit0.button_pressed = true
		bit0.toggled.emit(true)
		await process_frame
		ok("g4_%s_rnd_switch_keeps_focus" % id, sc.get_viewport().gui_get_focus_owner() == sc.find_child("rnd_bit_0", true, false))
	ok("g4_%s_rnd_mask_saved" % id, int(record_of(main, 1).get("settings", {}).get("hack_rnd", -1)) == 1, str(record_of(main, 1).get("settings", {})))
	if id == "rr41": # Species and Scaled species are one question's two answers
		var bit1: CheckBox = sc.find_child("rnd_bit_1", true, false)
		bit1.button_pressed = true
		bit1.toggled.emit(true)
		await process_frame
		ok("g4_rr41_species_exclusive", int(record_of(main, 1).get("settings", {}).get("hack_rnd", -1)) == 2)
	# 3. hack configuration: the keys the hack owns grey out with the reason
	var before_ai: Variant = main.settings.values.get("ai_level")
	ctl(sc, "hack_config").grab_focus()
	pick_text(ctl(sc, "hack_config"), "Hack configuration")
	await process_frame
	await process_frame
	sc = settings_screen_of(main)
	ok("g4_%s_config_pick_keeps_focus" % id, sc.get_viewport().gui_get_focus_owner() == ctl(sc, "hack_config"))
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
