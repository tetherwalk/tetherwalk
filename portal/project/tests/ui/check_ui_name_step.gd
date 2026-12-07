# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "name_step": the naming step of a co-op game's first start, the guest's read-only game name, the Rename dialogs under the name rules,
# and the card menu's Rename that a guest's game does not have (the host owns the name). Headless, no ROM.
# Prints "UI name=ok|FAIL detail" and "UI done failed=N". COOP_PORTAL_CFG must point to a scratch cfg.
extends "res://tests/ui/ui_base.gd"

const NameStep := preload("res://name_step.gd")
const SlotStoreN := preload("res://slot_store.gd")
const SHA := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"


func guest_step() -> void:
	var step := NameStep.new()
	step.setup(false, "Our run", "Ana")
	root.add_child(step)
	await process_frame
	var got: Array = []
	step.done.connect(func(g: String, w: String): got.append([g, w]))
	ok("guest_step_game_name_read_only", step.find_child("ns_game", true, false) == null and (step.find_child("ns_game_shown", true, false) as Label).text == "Our run")
	ok("guest_step_partner_prefilled_with_the_profile_name", step.partner_edit.text == "Ana" and not step.save.disabled)
	step.partner_edit.text = ""
	step.partner_edit.text_changed.emit("")
	ok("guest_step_empty_partner_blocks", step.save.disabled and step.hint.text.contains("Enter a name"), step.hint.text)
	step.save.pressed.emit()
	ok("guest_step_blocked_does_not_continue", got.is_empty())
	step.partner_edit.text = "Mamá 😀"
	step.partner_edit.text_changed.emit("x")
	ok("guest_step_emoji_blocks", step.save.disabled and step.hint.text != "")
	step.partner_edit.text = "Zoë  Ñandú"
	step.partner_edit.text_changed.emit("x")
	ok("guest_step_accented_name_is_valid", not step.save.disabled and step.hint.text == "")
	step.save.pressed.emit()
	ok("guest_step_returns_the_hosts_game_and_the_cleaned_partner", got == [["Our run", "Zoë Ñandú"]], str(got))
	var backed := [false]
	step.back.connect(func(): backed[0] = true)
	(step.find_child("ns_back", true, false) as Button).pressed.emit()
	ok("guest_step_back_leaves", backed[0])
	step.queue_free()
	await process_frame


func host_step() -> void:
	var step := NameStep.new()
	step.setup(true, "Emerald", "")
	root.add_child(step)
	await process_frame
	ok("host_step_has_two_fields_start_blocked", step.game_edit != null and step.game_edit.text == "Emerald" and step.save.disabled and step.save.text == "Start")
	step.queue_free()
	await process_frame


func rename_dialogs() -> void:
	var got: Array = []
	NameStep.rename_dialog(root, "Rename", "Our run", func(t: String): got.append(t), {"dialog": "t_dialog", "field": "t_field", "save": "t_save"})
	await process_frame
	var d: Array = open_dialogs()
	var field := root.find_child("t_field", true, false) as LineEdit
	var save := root.find_child("t_save", true, false) as Button
	ok("rename_dialog_opens_valid", d.size() == 1 and field != null and save != null and not save.disabled)
	field.text = "🎮"
	field.text_changed.emit("🎮")
	ok("rename_dialog_emoji_disables_save_and_says_why", save.disabled and (root.find_child("rename_why", true, false) as Label).text != "")
	field.text = "y".repeat(25)
	field.text_changed.emit(field.text)
	ok("rename_dialog_over_24_disables_save", save.disabled and (root.find_child("rename_why", true, false) as Label).text.contains("24"))
	field.text = "Nuevo nombre"
	field.text_changed.emit(field.text)
	ok("rename_dialog_valid_enables_save", not save.disabled and (root.find_child("rename_why", true, false) as Label).text == "")
	for dlg in open_dialogs():
		dlg.queue_free()
	await process_frame


func guest_menu() -> void:
	var lib := RomLibrary.new()
	lib.dir = "user://check_ui_name/roms"
	lib.saves_dir = "user://check_ui_name/saves"
	lib.checkpoints_dir = "user://check_ui_name/cps"
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	var st := SlotStoreN.new(lib)
	var cfg := ConfigFile.new()
	st.create(SHA, "together", 1, {}, {"name": "Host game", "role": "host", "partner": "Ana"})
	st.create(SHA, "together", 2, {}, {"name": "Guest game", "role": "guest", "partner": "Bo", "pair": "0a1b2c3d"})
	ok("guest_game_is_recognised", SlotScreenForLang.is_guest_game(st.get_slot(SHA, 2, cfg)) and not SlotScreenForLang.is_guest_game(st.get_slot(SHA, 1, cfg)))
	var s := SlotScreenForLang.new()
	s.setup(st, SHA, "Emerald", Settings.new(), cfg, "")
	root.add_child(s)
	await process_frame
	var rec := {"name": "Guest game", "kind": "together", "has_game": false}
	s._open_menu(2, rec, [])
	await process_frame
	var rn := root.find_child("slot_rename_2", true, false) as Button
	ok("guest_menu_rename_is_disabled_with_a_reason", rn != null and rn.disabled and dlg_text(dlg_named("slot_menu")).contains("Only the host"))
	clear_dialogs()
	await process_frame
	s._open_menu(1, {"name": "Host game", "kind": "together", "has_game": false}, [])
	await process_frame
	var rh := root.find_child("slot_rename_1", true, false) as Button
	ok("host_menu_rename_is_enabled", rh != null and not rh.disabled)
	clear_dialogs()
	s.queue_free()
	await process_frame


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	await guest_step()
	await host_step()
	await rename_dialogs()
	await guest_menu()
	DirAccess.remove_absolute("user://check_ui_name")
	finish_run()
