# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "reach" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): the whole
# portal with only a keyboard or only a game pad. On every main screen: something has the focus when it opens, every enabled control is
# reached by Tab and the arrows, the focused one is scrolled into view, Esc / B leaves and the focus returns to the control that opened it,
# a dialog keeps the focus. Run at a desktop size and a phone size, with real input events (check_ui_gamepad_robustness.gd covers the
# pad's own logic: masks, bindings, assignment).
extends "res://tests/ui/ui_base.gd"

const SlotStore := preload("res://slot_store.gd")
const SIZES := {"desktop": Vector2i(1280, 720), "phone": Vector2i(412, 892)}

var words := RegEx.create_from_string("\\p{L}.*\\p{L}")
var main: Node
var tag := ""
var pad := false # drive with a game pad instead of the keyboard


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	for s in SIZES:
		for p in [false, true]:
			await audit_at(s, p)
	UIScale.handheld_forced = -1
	finish_run()


func frames(n := 4) -> void:
	for i in n:
		await process_frame


func key(code: Key) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = pressed
		root.push_input(e)


func button_press(b: int) -> void:
	for pressed in [true, false]:
		var e := InputEventJoypadButton.new()
		e.device = 0
		e.button_index = b
		e.pressed = pressed
		root.push_input(e)


func accept() -> void:
	if pad:
		button_press(JOY_BUTTON_B) # the default layout: the right button is the GBA's A, "yes" in the menus
	else:
		key(KEY_ENTER)


func back() -> void:
	if pad:
		button_press(JOY_BUTTON_A)
	else:
		key(KEY_ESCAPE)


func down() -> void:
	if pad:
		button_press(JOY_BUTTON_DPAD_DOWN)
	else:
		key(KEY_DOWN)


func focused() -> Control:
	return root.gui_get_focus_owner()


func named(c: Variant) -> String:
	if c == null or not is_instance_valid(c):
		return "nothing"
	var t := ""
	if c is Button:
		t = c.text
	return "%s '%s' <%s>" % [c.get_class(), t, str(c.name)]


# The controls a player must be able to reach inside `n`: visible, usable
func wanted(n: Node, out: Array) -> Array:
	if n is Control and not (n as Control).is_visible_in_tree():
		return out
	var usable := false
	if n is BaseButton:
		usable = not n.disabled
	elif n is LineEdit or n is TextEdit:
		usable = n.editable
	elif n is Slider:
		usable = n.editable
	if usable and n is Button and n.focus_mode == Control.FOCUS_NONE:
		# a list row: the buttons at its end take the focus and do what a press on it does (saves_screen.gd, slot_screen.gd)
		usable = not n.find_children("*", "BaseButton", true, false).any(func(c): return c.focus_mode != Control.FOCUS_NONE)
	if usable:
		out.append(n)
	for c in n.get_children(n is SpinBox):
		wanted(c, out)
	return out


# Whether a screen reader has something to say for `c`: the words of a button (a sign like "i" or "+" is not one; a drop-down's own
# text is its value), else a name. A button at the end of a list row needs a name that says which row.
func spoken(c: Control) -> bool:
	if c.accessibility_name != "" or not c.accessibility_labeled_by_nodes.is_empty():
		return not (c is OptionButton and c.accessibility_name == c.text)
	if not c is Button or c is OptionButton or words.search(c.text) == null:
		return false
	var p := c.get_parent()
	while p != null:
		if p is Button:
			return false
		p = p.get_parent()
	return true


# Everything Tab, Shift+Tab and the four arrows lead to from `from`
func closure(from: Control) -> Dictionary:
	var seen := {from: true}
	var todo: Array = [from]
	while not todo.is_empty():
		var c: Control = todo.pop_back()
		var nexts: Array = [c.find_next_valid_focus(), c.find_prev_valid_focus()]
		for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
			nexts.append(c.find_valid_focus_neighbor(side))
		for n in nexts:
			if n != null and not seen.has(n):
				seen[n] = true
				todo.append(n)
	return seen


# The screen `scr` as it stands: a focus inside it, everything reachable, every scroll following the focus
func audit(what: String, scr: Node) -> void:
	var f := focused()
	var inside := f != null and (scr == f or scr.is_ancestor_of(f))
	ok("%s_%s_has_focus" % [tag, what], inside, named(f))
	var all := wanted(scr, [])
	if all.is_empty():
		return
	var mute: Array = all.filter(func(c): return not spoken(c))
	ok("%s_%s_all_named" % [tag, what], mute.is_empty(), ", ".join(mute.map(func(c): return "%s %s" % [named(c), c.get_path()])))
	var seen := closure(f if inside else all[0])
	var out: Array = seen.keys().filter(func(c): return c != scr and not scr.is_ancestor_of(c))
	if scr is ChoiceDialog: # it takes the focus back by itself: dialog() presses on and looks
		pass
	elif what == "shortcuts": # it reads the presses itself
		for i in 3:
			down()
		key(KEY_TAB)
		key(KEY_RIGHT)
		ok("%s_%s_focus_stays" % [tag, what], focused() == f, named(focused()))
	else:
		ok("%s_%s_focus_stays" % [tag, what], out.is_empty(), ", ".join(out.map(named)))
	var missing: Array = all.filter(func(c): return c.focus_mode == Control.FOCUS_NONE or not seen.has(c))
	ok("%s_%s_all_reachable" % [tag, what], missing.is_empty(), ", ".join(missing.map(named)))
	var stuck: Array = []
	for c: Control in all:
		var p := c.get_parent()
		while p != null and p != scr.get_parent():
			if p is ScrollContainer and not (p as ScrollContainer).follow_focus and not stuck.has(str(p.name)):
				stuck.append(str(p.name))
			p = p.get_parent()
	ok("%s_%s_scrolls_follow_the_focus" % [tag, what], stuck.is_empty(), str(stuck))


# Presses `opener` as a player does (focus on it, accept), audits the screen `get_screen` returns, backs out and looks at the focus
func visit(what: String, opener: Callable, get_screen: Callable, deeper := Callable()) -> void:
	var b: Control = opener.call()
	if b == null:
		ok("%s_%s_has_an_opener" % [tag, what], false)
		return
	b.grab_focus()
	var was := named(b)
	accept()
	await frames()
	var scr: Node = get_screen.call()
	ok("%s_%s_opens" % [tag, what], scr != null, was)
	if scr == null:
		return
	audit(what, scr)
	if deeper.is_valid():
		await deeper.call(scr)
	back()
	await frames()
	ok("%s_%s_back_leaves" % [tag, what], get_screen.call() == null)
	var now: Control = opener.call()
	ok("%s_%s_focus_returns" % [tag, what], now != null and focused() == now, "%s, not %s" % [named(focused()), was])


# The newest child of main that runs `script_file`
func child_of(parent: Node, script_file: String) -> Node:
	if parent == null:
		return null
	var kids := parent.get_children()
	kids.reverse()
	for c in kids:
		var s: Script = c.get_script()
		if s != null and s.resource_path.ends_with(script_file) and not c.is_queued_for_deletion():
			return c
	return null


func audit_at(size: String, with_pad: bool) -> void:
	pad = with_pad
	tag = "%s_%s" % [size, "pad" if pad else "keys"]
	wipe("user://check_ui_roms")
	UIScale.handheld_forced = 1 if size == "phone" else 0
	root.size = SIZES[size]
	clear_dialogs()
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await frames()
	main.library.validator = func(_d): return ""
	dummy("user://check_ui_pick/a.gba", 2000, 3, true)
	main._picked_rom("user://check_ui_pick/a.gba")
	main.roms_ctl._slot_store().create(main.selected_rom, SlotStore.KIND_ALONE, 1, {}, {}, main.cfg)
	DirAccess.remove_absolute(main.library.save_path(main.selected_rom, 1)) # the run before this one left its game
	main.lobby_ctl._rebuild_lobby()
	main.gamepad.devices.clear()
	if pad:
		main.gamepad.add_device(0, "Test pad", "guid-reach", false, 0)
	await frames()
	clear_dialogs()
	root.gui_release_focus()
	await saves_with_no_game()
	fake_save(main.library.save_path(main.selected_rom, 1), [5]) # a game in save file 1: the home lists it, with "Save files" under it
	main.lobby_ctl._rebuild_lobby()
	await frames()
	clear_dialogs()
	root.gui_release_focus()
	await home()
	await lobby_screens()
	await in_game()
	main.queue_free()
	await frames()


# The lobby: the first press gives the focus, everything on it is reached
func home() -> void:
	down()
	await frames()
	audit("home", main.lobby)


func lobby_button(node_name: String) -> Callable:
	return func(): return main.lobby.find_child(node_name, true, false)


# A ROM and no game: the home has no "Save files" button, and the ROM row's "⋯" menu still opens the save files
func saves_with_no_game() -> void:
	ok("%s_no_game_no_save_files_button" % tag, main.lobby.find_child("SaveSlots", true, false) == null)
	down()
	await frames()
	var row: Control = main.roms_box.find_child("Rom_" + main.selected_rom.left(8), true, false)
	var more: Array = row.find_children("*", "Button", true, false) if row != null else []
	if more.is_empty() or not (more[-1] as Control).is_visible_in_tree():
		ok("%s_no_game_rom_menu_shown" % tag, false, str(row))
		return
	var walked := closure(focused() if focused() != null else more[-1])
	ok("%s_no_game_rom_menu_reached" % tag, walked.has(more[-1]))
	(more[-1] as Control).grab_focus()
	accept()
	await frames()
	var open := ChoiceDialog.pending()
	var item: Control = open[0].find_child("OpenSlots", true, false) if open.size() == 1 else null
	ok("%s_no_game_rom_menu_offers_save_files" % tag, item != null)
	if item == null:
		return
	item.grab_focus()
	accept()
	await frames()
	var slots := child_of(main, "slot_screen.gd")
	ok("%s_no_game_save_files_open" % tag, slots != null)
	if slots != null:
		back()
		await frames()


func lobby_screens() -> void:
	await visit("settings", func(): return button(main.lobby, "Settings"), func(): return child_of(main, "settings_screen.gd"), settings_pages)
	await visit("new_game", lobby_button("NewGame"), func(): return child_of(main, "new_game.gd"))
	await visit("join_with_code", lobby_button("JoinWithCode"), func(): return child_of(main, "local_game.gd"))
	await visit("slot_list", func(): return button(main.lobby, "Save files"), func(): return child_of(main, "slot_screen.gd"), slot_settings)


# The save file's own menu (a dialog), and Rules from it: back from the settings, the focus is on the menu's button again
func slot_settings(slots: Node) -> void:
	var more: Control = slots.find_child("slot_more_1", true, false)
	if more == null:
		ok("%s_slot_menu_has_an_opener" % tag, false, str(wanted(slots, []).map(named)))
		return
	ok("%s_slot_menu_opener_is_a_touch_target" % tag, more.size.x >= UITheme.MIN_BUTTON and more.size.y >= UITheme.MIN_BUTTON, str(more.size))
	more.grab_focus()
	accept()
	await frames()
	var open := ChoiceDialog.pending()
	ok("%s_slot_menu_opens" % tag, open.size() == 1)
	if open.size() != 1:
		return
	audit("slot_menu", open[0])
	var rules := func(): return open[0].find_child("slot_settings_1", true, false)
	rules.call().grab_focus()
	accept()
	await frames()
	var scr := child_of(main, "settings_screen.gd")
	ok("%s_slot_settings_opens" % tag, scr != null)
	if scr == null:
		return
	audit("slot_settings", scr)
	back()
	await frames()
	ok("%s_slot_settings_back_leaves" % tag, child_of(main, "settings_screen.gd") == null)
	more = slots.find_child("slot_more_1", true, false)
	ok("%s_slot_settings_focus_returns" % tag, more != null and focused() == more, named(focused()))


# Every page of the settings
func settings_pages(screen: Node) -> void:
	for cat in screen.CAT_PAGES:
		for page in screen.CAT_PAGES[cat]:
			if cat == "Streaming" and not screen.ObsControl.available():
				continue
			screen.show_page(page)
			await frames()
			root.gui_release_focus()
			down()
			await frames()
			audit("page_" + str(page).to_lower().replace(" ", "_"), screen)
			if page == screen.PAGE_CONTROLLER:
				await visit("shortcuts", func(): return screen.find_child("shortcuts_button", true, false), func(): return main.shortcuts_page)
			var help := button(screen, "Show the tutorial again")
			if help != null and help.is_visible_in_tree():
				await visit("help", func(): return button(screen, "Show the tutorial again"), func(): return child_of(main, "help_page.gd"), help_scrolls)


# The Help page has only its Back button: the arrows scroll the text under it
func help_scrolls(help: Node) -> void:
	var scroll: ScrollContainer = help.find_children("*", "ScrollContainer", true, false)[0]
	down()
	await frames()
	ok("%s_help_arrows_scroll" % tag, scroll.scroll_vertical > 0 or scroll.get_v_scroll_bar().max_value <= scroll.size.y + 1.0, str(scroll.scroll_vertical))


func in_game() -> void:
	var core := FakeCore.new()
	main.core = core
	main.touch = true
	main.lobby.hide() # as a game's start does
	main._game_screen()
	await frames()
	root.gui_release_focus()
	if pad:
		button_press(JOY_BUTTON_GUIDE)
	else:
		key(KEY_ESCAPE)
	await frames()
	ok("%s_menu_opens" % tag, main.menu.visible)
	if not pad:
		down()
		await frames()
	audit("menu", main.menu)
	main.saves_view = {"together": false}
	main._fill_menu()
	await frames()
	await room_page()
	await panel("game_settings", "Settings", func(): return main.game_settings)
	await panel("saves", "Saves", func(): return main.saves_screen)
	await panel("achievements", "Achievements", func(): return main.ach_screen)
	await panel("guide", "Route guide", func(): return main.route_guide)
	if main.menu.visible:
		main.menu.hide()
	await dialog()
	main.core = null


# The menu's Room sheet: a page of its own, back from it the focus is on its tile again
func room_page() -> void:
	button(main.menu, "Room").grab_focus()
	accept()
	await frames()
	ok("%s_room_opens" % tag, main.menu_page == "room")
	audit("room", main.menu)
	back()
	await frames()
	ok("%s_room_back_leaves" % tag, main.menu_page == "menu" and main.menu.visible)
	ok("%s_room_focus_returns" % tag, focused() == button(main.menu, "Room"), named(focused()))


# A panel opened from the menu: focus, reach, back closes it
func panel(what: String, tile: String, get_screen: Callable) -> void:
	if not main.menu.visible:
		main._toggle_menu()
		await frames()
	var b := button(main.menu, tile)
	if b == null:
		ok("%s_%s_has_an_opener" % [tag, what], false, tile)
		return
	b.grab_focus()
	accept()
	await frames()
	var scr: Node = get_screen.call()
	ok("%s_%s_opens" % [tag, what], scr != null)
	if scr == null:
		return
	if focused() == null:
		down()
		await frames()
	audit(what, scr)
	back()
	await frames()
	ok("%s_%s_back_leaves" % [tag, what], get_screen.call() == null)
	ok("%s_%s_focus_returns" % [tag, what], main.menu.visible and focused() == button(main.menu, tile), named(focused()))


# A dialog keeps the focus, B / Esc cancels it and the focus goes back where it was
func dialog() -> void:
	main.status = {"partner": true} # leaving with a partner asks first
	main._toggle_menu()
	await frames()
	var quit_button := button(main.menu, "Quit to menu")
	quit_button.grab_focus()
	accept()
	await frames()
	var open := ChoiceDialog.pending()
	ok("%s_dialog_opens" % tag, open.size() == 1)
	if open.size() != 1:
		return
	var d: Control = open[0]
	audit("dialog", d)
	var escaped: Array = closure(focused()).keys().filter(func(c): return not d.is_ancestor_of(c))
	for i in 6:
		down()
		await frames(1)
	ok("%s_dialog_traps_focus" % tag, focused() != null and d.is_ancestor_of(focused()), named(focused()) + " " + str(escaped.map(named)))
	back()
	await frames()
	ok("%s_dialog_back_cancels" % tag, ChoiceDialog.pending().is_empty())
	ok("%s_dialog_focus_returns" % tag, focused() == quit_button, named(focused()))
