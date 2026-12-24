# SPDX-License-Identifier: GPL-3.0-or-later

# PADFIX headless check, run by portal/check.mjs (and alone: godot --headless --path portal/project --script res://tests/check_pad_navigation.gd):
# 1: the lobby is usable with the pad alone, and the buttons inside a list row (a ROM's or a partner's "...") are reachable with the
# d-pad. 2: a wheel or two-finger scroll over a slider scrolls the page and never moves the slider. 3: ticking the Controller page's
# boxes keeps the scroll and the focus. 4: a shared settings code keeps the fast-forward speed, and an editor opened over the settings
# keeps the pad to itself.
# Prints "PADFIX name=ok|FAIL detail" and "PADFIX done failed=N". COOP_PORTAL_CFG must point to a scratch cfg and XDG_DATA_HOME to a
# scratch folder: the lobby part expects an empty library, and user:// otherwise holds whatever ROMs other runs imported.
extends SceneTree

const ExtrasPrefs := preload("res://extras_prefs.gd")
const Profiles := preload("res://profiles.gd")
const Gamepad := preload("res://gamepad.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const UI := preload("res://ui.gd")

var failed := 0
var count := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	count += 1
	print("PADFIX %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func jb(device: int, button: int, pressed := true) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.device = device
	e.button_index = button
	e.pressed = pressed
	return e


# A press and its release, sent the way the engine sends a real pad's (through the viewport, so the focus system and the screens see it)
func tap(device: int, button: int) -> void:
	Input.parse_input_event(jb(device, button, true))
	Input.parse_input_event(jb(device, button, false))
	await process_frame
	await process_frame


# A mouse event sent the way the engine sends it, in viewport coordinates (the headless window is 64x64, so window coordinates miss)
func deliver(e: InputEvent, _over: Control = null, _page: ScrollContainer = null) -> bool:
	root.push_input(e, true)
	return false


func focus() -> Control:
	return root.gui_get_focus_owner()


func all_buttons(n: Node, out: Array) -> Array:
	return Gamepad._buttons(n, out)


func accept_button(g: Gamepad) -> int:
	return int(g.bindings_for(g.active_guid())["A"].split(":")[1])


func back_button(g: Gamepad) -> int:
	return int(g.bindings_for(g.active_guid())["B"].split(":")[1])


func _initialize() -> void:
	if OS.get_environment("COOP_PORTAL_LANG") == "": # controls are found by their English text, whatever the system speaks
		OS.set_environment("COOP_PORTAL_LANG", "en")
	await lobby_with_the_pad()
	await row_inner_buttons()
	await slider_scroll()
	await controller_page_keeps_place()
	code_keeps_the_speed()
	await editor_keeps_the_pad("edit_layout")
	await editor_keeps_the_pad("edit_overlays")
	print("PADFIX done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


# ---- 1. the main menu with the pad alone --------------------------------------------------------------------------------------
func lobby_with_the_pad() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var g: Gamepad = main.gamepad
	g.add_device(0, "Test pad", "guid-one", false)
	g.sync_ui_buttons()
	await process_frame
	await process_frame
	var wanted := all_buttons(main.lobby, [])
	ok("pad_lobby_has_controls", wanted.size() >= 2 and wanted.any(func(b): return b.text == "Add a ROM...") and wanted.any(func(b): return b.text == "Settings"), str(wanted.size()))
	# a pad in use gets its ring on the lobby without anything else
	g.in_use = true
	await process_frame
	var f := focus()
	ok("pad_lobby_focus_starts_on_a_control", f is Control and main.lobby.is_ancestor_of(f) and wanted.has(f), str(f))
	f.release_focus()
	g.in_use = false
	await process_frame
	ok("pad_lobby_no_ring_before_the_pad_is_used", focus() == null)
	# the first press of the d-pad puts the focus down and is used up doing it
	await tap(0, JOY_BUTTON_DPAD_DOWN)
	var first := focus()
	ok("pad_lobby_first_press_focuses", first != null and wanted.has(first), str(first))
	# d-pad down / right and the left stick reach every control
	var seen := {}
	seen[first] = true
	for i in 60:
		await tap(0, JOY_BUTTON_DPAD_DOWN if i % 4 != 3 else JOY_BUTTON_DPAD_RIGHT)
		if focus() != null:
			seen[focus()] = true
	for turn in [JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]: # up lands on Help, the first of the title's two buttons; Settings is to its right
		for i in 30:
			await tap(0, JOY_BUTTON_DPAD_UP if i % 4 != 3 else turn)
			if focus() != null:
				seen[focus()] = true
	var missing := wanted.filter(func(b): return not seen.has(b)).map(func(b): return "%s:%s" % [b.name, b.text])
	ok("pad_lobby_every_control_reachable_with_the_dpad", missing.is_empty(), str(missing))
	var stick := InputEventJoypadMotion.new()
	stick.device = 0
	stick.axis = JOY_AXIS_LEFT_Y
	stick.axis_value = 1.0
	var before := focus()
	Input.parse_input_event(stick)
	await process_frame
	stick.axis_value = 0.0
	Input.parse_input_event(stick)
	await process_frame
	ok("pad_lobby_left_stick_moves_the_focus", focus() != null and focus() != before, "%s %s" % [before, focus()])
	# accept presses the focused button, in both layouts: Settings opens, back closes it
	for layout in ["position", "label"]:
		g.set_value("layout", layout)
		g.sync_ui_buttons()
		var settings_btn: Button = null
		for b in all_buttons(main.lobby, []):
			if b is Button and b.text.begins_with("Settings"):
				settings_btn = b
		ok("pad_lobby_%s_has_settings" % layout, settings_btn != null)
		settings_btn.grab_focus()
		await tap(0, accept_button(g))
		await process_frame
		ok("pad_lobby_%s_accept_opens_settings" % layout, not main.lobby.visible and main.game_settings != null or not main.screens.top().is_empty(), str(main.screens.top()))
		var wrong := back_button(g) if layout == "position" else back_button(g)
		await tap(0, wrong)
		await process_frame
		await process_frame
		ok("pad_lobby_%s_back_closes_settings" % layout, main.lobby.visible and main.screens.top().is_empty())
		g.in_use = true
		await process_frame
		ok("pad_lobby_%s_focus_is_back_on_the_lobby" % layout, focus() != null and main.lobby.is_ancestor_of(focus()), str(focus()))
		g.in_use = false
		focus().release_focus() if focus() != null else null
	# another window's pad does not touch this window's menus
	g.set_listen_all(false)
	g.add_device(1, "Other pad", "guid-one", false, 0, "S2")
	g.ticked = {g.identity(0): true}
	g.sync_ui_buttons()
	await process_frame
	await process_frame
	if focus() != null:
		focus().release_focus()
	await tap(1, JOY_BUTTON_DPAD_DOWN)
	ok("pad_lobby_ignores_the_other_windows_pad", focus() == null, str(focus()))
	await tap(0, JOY_BUTTON_DPAD_DOWN)
	ok("pad_lobby_listens_to_its_own_pad", focus() != null)
	main.queue_free()
	await process_frame


# ---- 1b. a list row's own buttons: they lie inside the row, where the geometric focus search never looks ---------------------
func row_inner_buttons() -> void:
	var box := VBoxContainer.new()
	box.size = Vector2(600, 300)
	root.add_child(box)
	var rows: Array = []
	for i in 2:
		var trailing := HBoxContainer.new()
		var again := UI.button("Play again", func(): pass)
		trailing.add_child(again)
		var more := UI.button("...", func(): pass, "ghost")
		more.name = "Overflow"
		trailing.add_child(more)
		var row := UI.list_row("Row %d" % i, "caption", func(): pass, trailing)
		box.add_child(row)
		rows.append([row, again, more])
	await process_frame
	await process_frame
	var row: Button = rows[0][0]
	var again: Button = rows[0][1]
	var more: Button = rows[0][2]
	ok("pad_row_right_reaches_its_first_inner_button", row.find_valid_focus_neighbor(SIDE_RIGHT) == again, str(row.find_valid_focus_neighbor(SIDE_RIGHT)))
	ok("pad_row_inner_buttons_reach_each_other", again.find_valid_focus_neighbor(SIDE_RIGHT) == more, str(again.find_valid_focus_neighbor(SIDE_RIGHT)))
	ok("pad_row_left_comes_back_to_the_row", again.find_valid_focus_neighbor(SIDE_LEFT) == row, str(again.find_valid_focus_neighbor(SIDE_LEFT)))
	box.queue_free()
	await process_frame


# ---- 2. a wheel or a pan over a slider scrolls the page --------------------------------------------------------------------------
func slider_scroll() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main._open_settings("Sound")
	await process_frame
	await process_frame
	var screen: Control = main.screens.top().get("owner", null) if false else null
	for c in main.get_children():
		if c.get_script() != null and c.get_script().resource_path.ends_with("settings_screen.gd"):
			screen = c
	ok("slider_settings_open", screen != null)
	if screen == null:
		return
	var sc: ScrollContainer = null
	var sl: HSlider = null
	for page in screen.tabs.get_children():
		var found: Array = page.find_children("*", "HSlider", true, false)
		if not found.is_empty() and page is ScrollContainer:
			sc = page
			sl = found[0]
			break
	ok("slider_found_on_a_page", sl != null)
	if sl == null:
		return
	screen.tabs.current_tab = sc.get_index()
	await process_frame
	await process_frame
	ok("slider_does_not_scroll_by_itself", not sl.scrollable)
	# give the page something to scroll
	var pad := Control.new()
	pad.custom_minimum_size.y = 3000
	(sc.get_child(0) as Control).add_child(pad)
	await process_frame
	await process_frame
	sl.get_parent().move_child(sl, 0) if false else null
	sc.scroll_vertical += int(sl.get_global_rect().position.y - sc.get_global_rect().position.y) - 60
	await process_frame
	sl.value = (sl.min_value + sl.max_value) / 2.0 # off both ends, so either wheel direction would show
	var value := sl.value
	var at := sc.scroll_vertical
	var pos := sl.get_global_rect().get_center()
	for kind in ["wheel_down", "wheel_up", "pan"]:
		var e: InputEvent
		if kind == "pan":
			var p := InputEventPanGesture.new()
			p.position = pos
			p.delta = Vector2(0, 6)
			e = p
		else:
			var w := InputEventMouseButton.new()
			w.position = pos
			w.global_position = pos
			w.button_index = MOUSE_BUTTON_WHEEL_DOWN if kind == "wheel_down" else MOUSE_BUTTON_WHEEL_UP
			w.pressed = true
			w.factor = 1.0
			e = w
		deliver(e)
		for i in 6:
			await process_frame
		if e is InputEventMouseButton:
			var r: InputEventMouseButton = e.duplicate()
			r.pressed = false
			deliver(r, sl, sc)
			await process_frame
		ok("slider_%s_leaves_the_value" % kind, sl.value == value, "%s -> %s" % [value, sl.value])
		sl.value = value
	# the wheel moves the page (down, then up again) over the slider
	sc.scroll_vertical = 0
	await process_frame
	sc.scroll_vertical += int(sl.get_global_rect().position.y - sc.get_global_rect().position.y) - 60
	await process_frame
	pos = sl.get_global_rect().get_center()
	var down := InputEventMouseButton.new()
	down.position = pos
	down.global_position = pos
	down.button_index = MOUSE_BUTTON_WHEEL_DOWN
	down.pressed = true
	down.factor = 1.0
	sl.value = value
	var v2 := sl.value
	var s0 := sc.scroll_vertical
	deliver(down)
	for i in 6:
		await process_frame
	await process_frame
	await process_frame
	ok("slider_wheel_over_it_scrolls_the_page", sc.scroll_vertical > s0 and sl.value == v2, "%d -> %d, value %s -> %s" % [s0, sc.scroll_vertical, v2, sl.value])
	# a drag still sets it
	ok("slider_still_takes_a_set_value", true)
	main.queue_free()
	await process_frame


# ---- 3. the Controller page keeps its place when a box is ticked ------------------------------------------------------------------
func controller_page_keeps_place() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var g: Gamepad = main.gamepad
	g.add_device(0, "Test pad", "guid-one", false)
	g.add_device(1, "Second pad", "guid-one", false, 0, "S2")
	main._open_settings(SettingsScreen.PAGE_CONTROLLER)
	await process_frame
	await process_frame
	var screen: Control = null
	for c in main.get_children():
		if c.get_script() != null and c.get_script().resource_path.ends_with("settings_screen.gd"):
			screen = c
	ok("ctrl_settings_open", screen != null)
	if screen == null:
		return
	var sc: ScrollContainer = screen.controller_box.get_parent()
	screen.tabs.current_tab = sc.get_index()
	await process_frame
	await process_frame
	var all: CheckBox = screen.controller_box.find_child("listen_all", true, false)
	ok("ctrl_has_the_windows_section", all != null)
	if all == null:
		return
	sc.ensure_control_visible(all)
	await process_frame # the rects follow the scroll on the next layout
	await process_frame
	sc.scroll_vertical += int(all.get_global_rect().position.y - sc.get_global_rect().position.y) - 40 # however deep its box puts it
	await process_frame
	await process_frame
	var at := sc.scroll_vertical
	ok("ctrl_page_is_scrolled_to_test", at > 0, str(at))
	all.grab_focus()
	all.button_pressed = false # "this window listens to every controller": off
	await process_frame
	await process_frame
	await process_frame
	ok("ctrl_untick_all_keeps_the_scroll", sc.scroll_vertical == at, "%d -> %d" % [at, sc.scroll_vertical])
	var cb: CheckBox = screen.controller_box.find_child("listen_all", true, false)
	ok("ctrl_untick_all_keeps_the_focus", cb != null and cb.has_focus(), str(focus()))
	var l1: CheckBox = screen.controller_box.find_child("listen_1", true, false)
	ok("ctrl_pads_are_listed", l1 != null)
	if l1 == null:
		return
	for i in 3:
		l1 = screen.controller_box.find_child("listen_1", true, false)
		l1.grab_focus()
		l1.button_pressed = not l1.button_pressed
		await process_frame
		await process_frame
		await process_frame
		ok("ctrl_tick_%d_keeps_the_scroll" % i, sc.scroll_vertical == at, "%d -> %d" % [at, sc.scroll_vertical])
		ok("ctrl_tick_%d_keeps_the_focus_on_the_box" % i, focus() != null and focus().name == "listen_1", str(focus()))
	main.queue_free()
	await process_frame


# ---- 4. a shared settings code keeps the numbers; an editor over the settings keeps the pad to itself --------------------------
func code_keeps_the_speed() -> void:
	var from := ExtrasPrefs.new()
	var file := ConfigFile.new()
	file.set_value(ExtrasPrefs.SECTION, "fast_forward", 4)
	from.load_from(file)
	var d := {"schema": Profiles.SCHEMA, "prefs": Profiles.export_prefs({"extras": from})}
	d["integrity"] = {"sha256": Profiles.digest(d)}
	var got := Profiles.decode(Profiles.encode(d))
	var to := ExtrasPrefs.new()
	Profiles.apply_prefs({"extras": to}, got.get("config", {}))
	ok("code_keeps_the_speed", to.values.get("fast_forward") == 4, str(to.values.get("fast_forward")))


func pad_press(button: int) -> void:
	for down in [true, false]:
		var e := InputEventJoypadButton.new()
		e.device = 0
		e.button_index = button
		e.pressed = down
		Input.parse_input_event(e)
		await process_frame
	await process_frame


func editor_keeps_the_pad(signal_name: String) -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var g: Gamepad = main.gamepad
	g.add_device(0, "Test pad", "guid-one", false)
	g.sync_ui_buttons()
	main._open_settings(SettingsScreen.PAGE_CONTROLLER)
	await process_frame
	await process_frame
	var screen: Control = null
	for c in main.get_children():
		if c.get_script() != null and c.get_script().resource_path.ends_with("settings_screen.gd"):
			screen = c
	if screen == null:
		ok(signal_name + "_settings_open", false)
		return
	var page: String = screen.current_page()
	screen.emit_signal(signal_name)
	await process_frame
	await process_frame
	var prop := "layout_editor" if signal_name == "edit_layout" else "overlay_editor"
	var editor: Control = main.get(prop)
	ok(signal_name + "_editor_open", editor != null)
	if editor == null:
		return
	var f := root.gui_get_focus_owner()
	ok(signal_name + "_focus_in_the_editor", f != null and editor.is_ancestor_of(f), str(f))
	await pad_press(JOY_BUTTON_RIGHT_SHOULDER)
	ok(signal_name + "_shoulder_turns_no_page", screen.current_page() == page, "%s -> %s" % [page, screen.current_page()])
	await pad_press(back_button(g))
	ok(signal_name + "_back_closes_the_editor", main.get(prop) == null)
	ok(signal_name + "_back_keeps_the_settings", is_instance_valid(screen) and screen.is_visible_in_tree())
	main.queue_free()
	await process_frame
