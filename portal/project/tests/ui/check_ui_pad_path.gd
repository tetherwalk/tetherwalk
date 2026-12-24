# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "pad path" (run by `node portal/check.mjs ui`; no ROM, no emulation): from the first start to a game made,
# hosted and joined, and back, with a game pad only and then with the keyboard only. Every step goes through Input.parse_input_event: no
# control is pressed or given the focus by hand. What it keeps: the way exists, the focus is on a control of the screen showing, B / Esc goes
# one step back, and no list, slider or field holds the focus.
extends "res://tests/ui/ui_base.gd"

const SetupAssistant := preload("res://setup.gd")
const SlotStore := preload("res://slot_store.gd")
const SIDES := [[SIDE_BOTTOM, JOY_BUTTON_DPAD_DOWN, KEY_DOWN], [SIDE_TOP, JOY_BUTTON_DPAD_UP, KEY_UP],
	[SIDE_RIGHT, JOY_BUTTON_DPAD_RIGHT, KEY_RIGHT], [SIDE_LEFT, JOY_BUTTON_DPAD_LEFT, KEY_LEFT]]

var main: Node
var pad := true
var tag := "pad"


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	for p in [true, false]:
		await walk(p)
	finish_run()


func frames(n := 4) -> void:
	for i in n:
		await process_frame


func send(e: InputEvent) -> void:
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func tap(button_index: int) -> void:
	for down in [true, false]:
		send(jb(0, button_index, down))
		await process_frame
	await frames(2)


func key(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		send(e)
		await process_frame
	await frames(2)


func action_button(action: String) -> int:
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadButton:
			return e.button_index
	return -1


func accept() -> void:
	if pad:
		await tap(action_button("ui_accept"))
	else:
		await key(KEY_ENTER)


func back() -> void:
	if pad:
		await tap(ui_cancel_button())
	else:
		await key(KEY_ESCAPE)


func step(s: Array) -> void:
	if pad:
		await tap(s[1])
	else:
		await key(s[2])


func focused() -> Control:
	return root.gui_get_focus_owner()


func named(c: Variant) -> String:
	if c == null or not is_instance_valid(c):
		return "nothing"
	var t: String = c.text if c is Button or c is LineEdit else ""
	return "%s '%s' <%s>" % [c.get_class(), t, str(c.name)]


# The arrows that lead from `from` to `to`: indices into SIDES, null when the arrows never get there
func path(from: Control, to: Control) -> Variant:
	var seen := {from: []}
	var todo: Array = [from]
	while not todo.is_empty():
		var c: Control = todo.pop_front()
		if c == to:
			return seen[c]
		for i in SIDES.size():
			# a slider takes left and right for its value, a field for its caret: they are no way out of one
			if i >= 2 and (c is Slider or c is LineEdit or c is TextEdit):
				continue
			var n := c.find_valid_focus_neighbor(SIDES[i][0])
			if n != null and not seen.has(n):
				seen[n] = seen[c] + [i]
				todo.append(n)
	return null


# Moves the focus to `to` with the arrows alone
func go(what: String, to: Control) -> bool:
	if to == null or not is_instance_valid(to) or not to.is_visible_in_tree():
		ok("%s_%s_is_shown" % [tag, what], false, named(to))
		return false
	if focused() == null:
		await step(SIDES[0])
	for i in 80:
		var f := focused()
		if f == to:
			return true
		if f == null:
			break
		var p: Variant = path(f, to)
		if p == null or p.is_empty():
			break
		await step(SIDES[p[0]])
		if focused() == f:
			break
	ok("%s_%s_is_reached" % [tag, what], false, "at " + named(focused()) + ", wanted " + named(to))
	return false


func press(what: String, to: Control) -> bool:
	if not await go(what, to):
		return false
	await accept()
	await frames()
	return true


func in_screen(what: String, scr: Node) -> bool:
	var f := focused()
	var inside: bool = scr != null and f != null and (scr == f or scr.is_ancestor_of(f))
	ok("%s_%s_has_the_focus" % [tag, what], inside, named(f))
	return inside


func child_of(parent: Node, script_file: String) -> Node:
	var kids := parent.get_children()
	kids.reverse()
	for c in kids:
		var s: Script = c.get_script()
		if s != null and s.resource_path.ends_with(script_file) and not c.is_queued_for_deletion():
			return c
	return null


func find(n: Node, node_name: String) -> Control:
	return n.find_child(node_name, true, false) as Control if n != null else null


func dialog() -> Control:
	for d in ChoiceDialog.pending():
		if d.is_inside_tree():
			return d
	return null


func walk(with_pad: bool) -> void:
	pad = with_pad
	tag = "pad" if pad else "keys"
	wipe("user://check_ui_roms")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(OS.get_environment("COOP_PORTAL_CFG")))
	UIScale.handheld_forced = 0
	root.size = Vector2i(1280, 720)
	clear_dialogs()
	SetupAssistant.force_headless = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await frames()
	main.library.validator = func(_d): return ""
	main.gamepad.devices.clear()
	if pad:
		main.gamepad.add_device(0, "Test pad", "guid-path", false, 0)
		await tap(JOY_BUTTON_DPAD_DOWN) # a player's first touch of the pad
	await frames()
	await first_start()
	await lobby()
	SetupAssistant.force_headless = false
	main.queue_free()
	await frames()
	clear_dialogs()


func first_start() -> void:
	var s: Control = main.setup_screen
	ok("%s_first_start_shows_setup" % tag, s != null)
	if s == null:
		return
	s.advance_s = 0.05
	in_screen("welcome", s)
	for id in ["setup_language", "setup_theme"]:
		var list := find(s, id) as OptionButton
		if await press(id, list):
			ok("%s_%s_opens" % [tag, id], list.get_popup().visible)
			await back()
			ok("%s_%s_back_closes_the_list_only" % [tag, id], not list.get_popup().visible and main.setup_screen == s and s.index == 0, "step %d" % s.index)
			ok("%s_%s_focus_returns" % [tag, id], focused() == list, named(focused()))
	await press("welcome_next", find(s, "setup_next"))
	ok("%s_rom_step" % tag, s.index == 1, str(s.index))
	in_screen("rom_step", s)
	await back()
	ok("%s_rom_step_back_goes_to_welcome" % tag, main.setup_screen == s and s.index == 0, str(s.index))
	await press("welcome_next_again", find(s, "setup_next"))
	await press("add_rom", find(s, "setup_add_rom"))
	var files := main.find_children("*", "FileDialog", false, false)
	ok("%s_add_rom_opens_the_file_window" % tag, files.size() == 1 and (files[0] as FileDialog).visible)
	if files.size() == 1:
		var d := files[0] as FileDialog
		ok("%s_file_window_has_the_focus" % tag, d.gui_get_focus_owner() != null)
		for i in 6:
			await step(SIDES[0])
		ok("%s_file_window_keeps_a_focus" % tag, d.gui_get_focus_owner() != null, named(d.gui_get_focus_owner()))
		print("INFO %s file window focus: %s" % [tag, named(d.gui_get_focus_owner())])
	await back()
	ok("%s_file_window_closes_on_back" % tag, files.size() == 1 and not (files[0] as FileDialog).visible)
	ok("%s_file_window_back_stays_on_the_step" % tag, main.setup_screen == s and s.index == 1, str(s.index))
	in_screen("after_file_window", s)
	# the system's picker is the operating system's: its answer is handed over
	dummy("user://check_ui_pick/a.gba", 2000, 3, true)
	main._picked_rom("user://check_ui_pick/a.gba")
	await create_timer(0.3).timeout
	await frames()
	ok("%s_controls_step" % tag, s.index == 2, str(s.index))
	in_screen("controls_step", s)
	await press("ui_size_done", find(s, "setup_next"))
	ok("%s_setup_ends" % tag, main.setup_screen == null)


func lobby() -> void:
	for i in 3: # the release notice and whatever else greets a new player
		var d := dialog()
		if d == null:
			break
		in_screen("notice_%d" % i, d)
		await accept()
		await frames()
	if focused() == null:
		await step(SIDES[0])
	in_screen("lobby", main.lobby)
	for n in ["NewGame", "JoinWithCode", "AddRom", "AddPatch"]:
		await go("lobby_" + n, find(main.lobby, n))
	await new_game()
	await join_with_code()
	await continue_as("host")
	await continue_as("guest")
	await games_menu()
	await settings_controls()
	await long_texts()


func dump(what: String, n: Node) -> void:
	var out := []
	for c in n.find_children("*", "Control", true, false):
		var k := c as Control
		if k.is_visible_in_tree() and k.focus_mode == Control.FOCUS_ALL:
			out.append(named(k))
	print("INFO %s %s focus=%s all=%s" % [tag, what, named(focused()), out])


func new_game() -> void:
	await press("NewGame", find(main.lobby, "NewGame"))
	var ng := child_of(main, "new_game.gd")
	ok("%s_new_game_opens" % tag, ng != null)
	in_screen("new_game", ng)
	dump("new_game", ng)
	await back()
	ok("%s_new_game_back_leaves" % tag, child_of(main, "new_game.gd") == null)
	ok("%s_new_game_focus_returns" % tag, focused() == find(main.lobby, "NewGame"), named(focused()))
	await press("NewGame_again", find(main.lobby, "NewGame"))
	ng = child_of(main, "new_game.gd")
	await press("together", find(ng, "ng_kind_together"))
	in_screen("together", ng)
	await press("create", find(ng, "ng_create"))
	in_screen("names", ng)
	dump("names", ng)
	var partner := find(ng, "ns_partner") as LineEdit
	ok("%s_names_focus_on_the_partner_field" % tag, focused() == partner, named(focused()))
	if pad:
		await type_by_pad("partner", partner, "Ana")
	else:
		await type_by_keys("Ana")
	ok("%s_partner_name_typed" % tag, partner.text == "Ana", partner.text)
	if not pad:
		await key(KEY_TAB) # a field being typed in keeps the arrows for its caret
		ok("keys_tab_leaves_the_field", focused() != partner, named(focused()))
	await go("names_start", find(ng, "ns_save"))
	await back()
	ok("%s_names_back_is_one_step" % tag, child_of(main, "new_game.gd") == ng and find(ng, "ns_partner") == null)
	in_screen("after_names", ng)
	await back()
	await frames()
	ok("%s_new_game_left" % tag, child_of(main, "new_game.gd") == null)


func type_by_keys(text: String) -> void:
	for ch in text:
		for down in [true, false]:
			var e := InputEventKey.new()
			e.keycode = OS.find_keycode_from_string(ch.to_upper())
			e.unicode = ch.unicode_at(0)
			e.pressed = down
			send(e)
			await process_frame
	await frames()


func keyboard() -> Control:
	return get_first_node_in_group("pad_keyboard") as Control


# Writes `text` with the pad on the app's keyboard, from the field to Done; counts the presses
func type_by_pad(what: String, field: LineEdit, text: String) -> void:
	ok("%s_%s_starts_on_the_field" % [tag, what], focused() == field, named(focused()))
	await accept()
	var kb := keyboard()
	ok("%s_%s_yes_opens_the_keyboard" % [tag, what], kb != null)
	if kb == null:
		return
	in_screen(what + "_keyboard", kb)
	# seen, not only used: the focus moves just as well over a keyboard that is drawn outside the window
	var view := Rect2(Vector2.ZERO, root.get_visible_rect().size)
	var keys: Array = kb.find_children("*", "Button", true, false) if kb != null else []
	var unseen := keys.filter(func(b: Button) -> bool: return b.is_visible_in_tree() and not view.encloses(b.get_global_rect()))
	ok("%s_%s_keyboard_is_on_screen" % [tag, what], not keys.is_empty() and unseen.is_empty() and kb.size.is_equal_approx(view.size), "%d keys, %d outside %s" % [keys.size(), unseen.size(), view])
	for s in SIDES:
		for i in 12:
			await step(s)
		ok("%s_%s_keyboard_keeps_the_focus" % [tag, what], focused() != null and kb.is_ancestor_of(focused()), named(focused()))
	for ch in text:
		var shift := find(kb, "kb_shift")
		if (ch != ch.to_lower()) != kb.shift and ch.to_upper() != ch.to_lower():
			await press(what + "_shift", shift)
		var found: Button = null
		for b: Button in kb.find_children("*", "Button", true, false):
			if b.text == ch:
				found = b
		await press(what + "_key_" + ch, found)
		if keyboard() == null: # a whole code is looked for by itself: the field goes, and the keyboard with it
			return
	await press(what + "_done", find(kb, "kb_done"))
	ok("%s_%s_done_closes" % [tag, what], keyboard() == null)


func page_button(n: Node, text: String) -> Button:
	for b: Button in n.find_children("*", "Button", true, false):
		if b.text == text and b.is_visible_in_tree():
			return b
	return null


func join_screen() -> Node:
	return child_of(main, "local_game.gd")


func join_with_code() -> void:
	await press("JoinWithCode", find(main.lobby, "JoinWithCode"))
	var s := join_screen()
	ok("%s_join_opens" % tag, s != null)
	if s == null:
		return
	s.find_limit_s = 0.3
	if focused() == null:
		await step(SIDES[0])
	in_screen("join", s)
	dump("join", s)
	if not await go("code_field", s.room_edit):
		return
	if pad:
		await type_by_pad("code", s.room_edit, "ZZZZ")
	else:
		if not s.room_edit.is_editing():
			await key(KEY_ENTER) # a field reached with the arrows: Enter starts typing
		await type_by_keys("ZZZZ")
	ok("%s_a_whole_code_starts_the_search" % tag, s.searching or s.waiting)
	await frames()
	ok("%s_the_keyboard_is_gone_while_looking" % tag, keyboard() == null)
	if s.searching: # the field is hidden now: the focus is on the way out of the wait, not on Back
		ok("%s_the_wait_focuses_cancel" % tag, focused() == find(s, "wait_cancel"), named(focused()))
	dump("waiting", s)
	var cancel := find(s, "wait_cancel")
	if await press("wait_cancel", cancel):
		ok("%s_cancel_goes_back_to_the_code" % tag, join_screen() == s and not s.waiting and not s.searching and s.room_edit.is_visible_in_tree())
		dump("after_cancel", s)
	# the card that says nobody has it
	await go("join_again", page_button(s, "Join"))
	await accept()
	await create_timer(1.0).timeout
	await frames()
	dump("not_found", s)
	await back()
	ok("%s_not_found_back_is_one_step" % tag, join_screen() == s)
	dump("after_not_found", s)
	if await press("far_fold", find(s, "far_fold")):
		ok("%s_address_field_shows" % tag, s.far_edit.is_visible_in_tree())
		if await go("address_field", s.far_edit):
			if pad:
				await type_by_pad("address", s.far_edit, "10.0.0.1")
				ok("%s_address_typed" % tag, s.far_edit.text == "10.0.0.1", s.far_edit.text)
	if s.searching or s.waiting: # Done on the address joins, as Enter does: B stops the search first
		await back()
		ok("%s_back_stops_the_search_first" % tag, join_screen() == s and not s.searching and not s.waiting)
	await back()
	ok("%s_join_back_leaves" % tag, join_screen() == null)
	ok("%s_join_focus_returns" % tag, focused() == find(main.lobby, "JoinWithCode"), named(focused()))


func together_game(role: String) -> void:
	var store: SlotStore = main.roms_ctl._slot_store()
	var sha1: String = main.selected_rom
	for n in [1, 2, 3, 4, 5, 6]:
		store.delete(sha1, n, main.cfg)
	store.create(sha1, SlotStore.KIND_TOGETHER, 1, {}, {}, main.cfg)
	store.update(sha1, 1, {"name": "Ours", "partner": "Ana", "role": role}, main.cfg)
	fake_save(main.library.save_path(sha1, 1), [5])
	main.lobby_ctl._rebuild_lobby()
	await frames()


func continue_as(role: String) -> void:
	await together_game(role)
	var cont := find(main.lobby, "Continue")
	if not await press("continue_" + role, cont):
		return
	var s := join_screen()
	ok("%s_continue_%s_opens" % [tag, role], s != null)
	if s == null:
		dump("continue_" + role, main)
		return
	await create_timer(1.0).timeout
	if focused() == null:
		await step(SIDES[0])
	in_screen("continue_" + role, s)
	dump("continue_" + role, s)
	await back()
	await frames()
	var d := dialog()
	if d != null:
		print("INFO %s leaving %s asks: %s" % [tag, role, dlg_text(d)])
		await back()
		ok("%s_%s_question_back_stays" % [tag, role], dialog() == null and join_screen() == s)
	else:
		ok("%s_continue_%s_back_leaves" % [tag, role], join_screen() == null)
		ok("%s_continue_%s_focus_returns" % [tag, role], focused() == find(main.lobby, "Continue"), named(focused()))
	if join_screen() != null:
		join_screen().closed.emit()
		await frames()
	clear_dialogs()


func games_menu() -> void:
	await together_game("host")
	var row := find(main.lobby, "GameButtons")
	var more: Control = row.find_children("*", "Button", true, false)[-1] if row != null else null
	if not await press("more", more):
		return
	var d := dialog()
	ok("%s_games_menu_opens" % tag, d != null)
	if d == null:
		return
	in_screen("games_menu", d)
	dump("games_menu", d)
	await back()
	ok("%s_games_menu_back_closes" % tag, dialog() == null)
	ok("%s_games_menu_focus_returns" % tag, focused() == more, named(focused()))
	await press("more_for_rename", more)
	d = dialog()
	var rename: Control = find(d, "slot_rename_1")
	if rename != null and await press("rename", rename):
		var r := dialog()
		dump("rename", r)
		var field := r.find_children("*", "LineEdit", true, false)[0] as LineEdit
		if await go("rename_field", field) and pad:
			await type_by_pad("rename", field, "1")
			ok("%s_rename_typed" % tag, field.text == "Ours1", field.text)
		await back()
		if dialog() != null and not pad: # Esc first stops the typing, then closes
			await back()
		ok("%s_rename_back_closes" % tag, dialog() == null)
	await press("more_for_delete", more)
	d = dialog()
	var delete: Control = find(d, "slot_delete_1")
	if delete != null and await press("delete", delete):
		var q := dialog()
		ok("%s_delete_asks" % tag, q != null)
		if q != null:
			ok("%s_delete_starts_on_cancel" % tag, focused() is Button and (focused() as Button).text == "Cancel", named(focused()))
			await back()
			ok("%s_delete_back_keeps_the_game" % tag, dialog() == null and find(main.lobby, "Continue") != null)


func first_of(n: Node, type: String) -> Control:
	for c: Control in n.find_children("*", type, true, false):
		if c.is_visible_in_tree():
			return c
	return null


func settings_controls() -> void:
	var open := page_button(main.lobby, "Settings")
	if not await press("settings", open):
		return
	var s := child_of(main, "settings_screen.gd")
	ok("%s_settings_opens" % tag, s != null)
	if s == null:
		return
	in_screen("settings", s)
	if await go("level_list", s.level_pick):
		await accept()
		ok("%s_list_opens" % tag, s.level_pick.get_popup().visible)
		await back()
		ok("%s_list_back_closes_only_it" % tag, not s.level_pick.get_popup().visible and child_of(main, "settings_screen.gd") == s)
		ok("%s_list_focus_returns" % tag, focused() == s.level_pick, named(focused()))
	if await go("search", s.search_field):
		if pad:
			await type_by_pad("search", s.search_field, "vol")
		else:
			if not s.search_field.is_editing():
				await key(KEY_ENTER)
			await type_by_keys("vol")
			await key(KEY_TAB)
		ok("%s_search_finds" % tag, s.search_field.text == "vol" and s.tabs.current_tab == s.search_page)
		var slider := first_of(s, "HSlider")
		var hit: Array = s.tabs.get_child(s.search_page).find_children("*", "Button", true, false)
		if slider == null and not hit.is_empty():
			await press("search_hit", hit[0])
			slider = first_of(s, "HSlider")
		if slider != null and await go("slider", slider):
			var before: float = (slider as Slider).value
			var side: int = 3 if before >= (slider as Slider).max_value else 2
			await step(SIDES[side])
			ok("%s_slider_moves" % tag, (slider as Slider).value != before, "%s %s..%s step %s side %d focus %s row %s" % [before, slider.min_value, slider.max_value, slider.step, side, named(focused()), str(slider.get_parent().get_parent().name)])
			await step(SIDES[0])
			ok("%s_slider_is_no_trap" % tag, focused() != slider, named(focused()))
		else:
			print("INFO %s no slider found by search, hits %d" % [tag, hit.size()])
	for i in 4:
		if child_of(main, "settings_screen.gd") == null:
			break
		await back()
		await frames()
		if dialog() != null:
			dump("settings_leave_question", dialog())
			break
	ok("%s_settings_left_with_back" % tag, child_of(main, "settings_screen.gd") == null)
	clear_dialogs()


# A text longer than the screen with nothing in it to focus: the arrows scroll it
func scrolls(what: String, page: Node) -> void:
	var sc: ScrollContainer = null
	for c: ScrollContainer in page.find_children("*", "ScrollContainer", true, false):
		if c.is_visible_in_tree():
			sc = c
	if sc == null:
		ok("%s_%s_has_a_scroll" % [tag, what], false)
		return
	var bar := sc.get_v_scroll_bar()
	if bar.max_value <= bar.page:
		print("INFO %s %s fits the screen" % [tag, what])
		return
	for i in 60:
		await step(SIDES[0])
		await frames(1)
	ok("%s_%s_scrolls_to_the_end" % [tag, what], sc.scroll_vertical >= int(bar.max_value - bar.page) - 8, "%d of %d, focus %s" % [sc.scroll_vertical, int(bar.max_value - bar.page), named(focused())])


func long_texts() -> void:
	root.size = Vector2i(960, 540)
	await frames()
	main.lobby_ctl._show_tutorial()
	await frames()
	var h: Node = main.help_screen
	if focused() == null:
		await step(SIDES[0])
	await scrolls("help", h)
	await back()
	await frames()
	ok("%s_help_back_leaves" % tag, main.help_screen == null)
	var save: String = main.library.save_path(main.selected_rom, 1)
	var path: String = main.library.diary_path(main.selected_rom, 1)
	var now := int(Time.get_unix_time_from_system())
	for i in 12:
		load("res://session_diary.gd").append(path, {"t": now - i * 4000, "min": 20, "together": true, "badges": i, "caught": [], "evolved": []})
	var d: Control = load("res://diary_page.gd").open(main.lobby, path, save, "Ours")
	await frames(6)
	await scrolls("diary", d)
	await back()
	await frames()
	ok("%s_diary_back_leaves" % tag, not is_instance_valid(d) or d.is_queued_for_deletion())
	root.size = Vector2i(1280, 720)
