# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "gamepad_robustness" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): pads and keys, the portal driven by a pad, robustness, pause and socket closing.
# Prints "UI name=ok|FAIL detail" and "UI done failed=N". COOP_PORTAL_CFG must point to a scratch cfg: the checks write settings.
extends "res://tests/ui/ui_base.gd"

func jm(device: int, axis: int, value: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.device = device
	e.axis = axis
	e.axis_value = value
	return e

# The mask while one button is held on the pad, then let go
func held_mask(g: Gamepad, device: int, button: int) -> int:
	g.handle(jb(device, button))
	var m := g.mask
	g.handle(jb(device, button, false))
	return m

func stick_mask(g: Gamepad, x: float, y: float) -> int:
	g.handle(jm(0, JOY_AXIS_LEFT_X, x))
	g.handle(jm(0, JOY_AXIS_LEFT_Y, y))
	return g.mask

# The pad button an action's pad event sits on now (-1 when none)
func ui_button(action: String) -> int:
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadButton:
			return e.button_index
	return -1

# A key event the way a keyboard sends it: logical and physical code
func kp(code: int, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = pressed
	return e

func mandos_logic() -> void:
	var cfg := ConfigFile.new()
	var g := Gamepad.new()
	g.setup(cfg, "user://check_ui_mandos.cfg")
	g.add_device(0, "Test pad", "guid-m", false, 0)

	Gamepad.force_android = false
	ok("g1_desktop_does_not_touch_the_mapping", not Gamepad.permissive_android())
	Gamepad.force_android = true
	ok("g1_android_removes_the_fallback_mapping", Gamepad.permissive_android())
	var all_extra := true
	var all_press := true
	for b in [15, 16, 17, 18, 20, 27, 35]:
		g.listen("L")
		g.handle(jb(0, b))
		all_extra = all_extra and g.maps["guid-m"]["L"] == "b:%d" % b and g.mask == 0 # an extra button is taken, and does not press anything while assigned
		g.handle(jb(0, b, false))
		all_press = all_press and held_mask(g, 0, b) == 512
	ok("g1_extra_buttons_can_be_assigned", all_extra)
	ok("g1_extra_buttons_press_the_assigned_key", all_press)
	g.listen("R")
	g.handle(jm(0, 6, 0.9))
	ok("g1_axis_6_assigned_and_held", g.maps["guid-m"]["R"] == "a:6:+" and held_axis(g, 6, 0.9) == 256 and held_axis(g, 6, 0.1) == 0)
	g.listen("R")
	g.handle(jm(0, 9, -0.9))
	ok("g1_axis_9_negative_assigned", g.maps["guid-m"]["R"] == "a:9:-")
	g.handle(jm(0, 9, 0.0))
	ok("g1_android_names", Gamepad.token_text("b:15") == "L2" and Gamepad.token_text("b:16") == "R2" and Gamepad.token_text("b:17") == "C" and Gamepad.token_text("b:18") == "Z"
		and Gamepad.token_text("b:20") == "Button 1" and Gamepad.token_text("b:35") == "Button 16" and Gamepad.token_text("a:6:+") == "Axis 6 +", Gamepad.token_text("b:20"))
	g.add_device(3, "Mystery pad", "guid-x", false, 0)
	ok("g2_android_pad_is_never_unknown", g.devices[3].known)
	Gamepad.force_android = false
	ok("g1_after_android_names_go_back", Gamepad.token_text("b:20") == "Touchpad" and Gamepad.token_text("b:21") == "Button 21" and Gamepad.token_text("b:15") == "Misc", Gamepad.token_text("b:20") + "|" + Gamepad.token_text("b:15"))
	g.add_device(4, "Mystery pad", "guid-y", false, 0)
	ok("g2_desktop_raw_joystick_keeps_the_warning", not g.devices[4].known)
	g.remove_device(3)
	g.remove_device(4)

	ok("g3_menu_is_an_action_with_a_default", Gamepad.MENU in Gamepad.ACTIONS and Gamepad.default_map("position")[Gamepad.MENU] == "b:5" and Gamepad.default_map("label")[Gamepad.MENU] == "b:5")
	var menus := [0]
	g.menu_requested.connect(func(): menus[0] += 1)
	g.handle(jb(0, JOY_BUTTON_GUIDE))
	g.handle(jb(0, JOY_BUTTON_GUIDE, false))
	ok("g3_guide_opens_the_menu_by_default", menus[0] == 1, str(menus))
	g.listen(Gamepad.MENU)
	g.handle(jb(0, JOY_BUTTON_LEFT_STICK))
	ok("g3_menu_assigned", g.maps["guid-m"][Gamepad.MENU] == "b:7" and g.mask == 0 and menus[0] == 1, str(g.maps))
	g.handle(jb(0, JOY_BUTTON_LEFT_STICK, false))
	g.handle(jb(0, JOY_BUTTON_GUIDE))
	g.handle(jb(0, JOY_BUTTON_GUIDE, false))
	ok("g3_old_guide_is_free_after_reassign", menus[0] == 1)
	g.handle(jb(0, JOY_BUTTON_LEFT_STICK))
	g.handle(jb(0, JOY_BUTTON_LEFT_STICK, false))
	ok("g3_new_button_opens_the_menu", menus[0] == 2 and g.mask == 0)
	g.listen(Gamepad.MENU)
	g.handle(jm(0, 7, 0.9))
	var before: int = menus[0]
	g.handle(jm(0, 7, 0.95))
	g.handle(jm(0, 7, 0.0))
	g.handle(jm(0, 7, 0.9))
	ok("g3_menu_on_an_axis_once_per_push", g.maps["guid-m"][Gamepad.MENU] == "a:7:+" and menus[0] == before + 1, "%d %d" % [before, menus[0]])
	g.handle(jm(0, 7, 0.0))
	g.reset_map("guid-m")
	ok("g3_reset_restores_guide", g.bindings_for("guid-m")[Gamepad.MENU] == "b:5")
	g.handle(jb(0, JOY_BUTTON_BACK))
	g.handle(jb(0, JOY_BUTTON_START))
	g.tick(Gamepad.MENU_HOLD_S - 0.1)
	var held_before: int = menus[0]
	g.tick(0.2)
	g.tick(1.0)
	ok("g3_select_start_held_still_opens_it", menus[0] == held_before + 1, "%d %d" % [held_before, menus[0]])
	g.release_all()
	# a hand-edited cfg may hold Menu on any token or none
	var old := ConfigFile.new()
	old.set_value("gamepad", "maps", {"guid-m": {"A": "b:3"}})
	var g_old := Gamepad.new()
	g_old.load_from(old)
	ok("g3_old_cfg_gets_guide", g_old.bindings_for("guid-m")[Gamepad.MENU] == "b:5" and g_old.bindings_for("guid-m").A == "b:3")
	g_old.free()

	ok("g4_menus_follow_gba_switch_is_on", Gamepad.MENUS_FOLLOW_GBA)
	Gamepad.apply_ui_buttons(Gamepad.default_map("position"))
	ok("g4_position_layout_right_button_accepts", ui_button("ui_accept") == 1 and ui_button("ui_cancel") == 0)
	Gamepad.apply_ui_buttons(Gamepad.default_map("label"))
	ok("g4_label_layout_bottom_button_accepts", ui_button("ui_accept") == 0 and ui_button("ui_cancel") == 1)
	var reassigned := Gamepad.default_map("position")
	reassigned["A"] = "b:3"
	reassigned["B"] = "a:5:+"
	Gamepad.apply_ui_buttons(reassigned)
	var cancel_axis := InputMap.action_get_events("ui_cancel").any(func(e): return e is InputEventJoypadMotion and e.axis == 5)
	ok("g4_reassignment_moves_the_menu_buttons", ui_button("ui_accept") == 3 and cancel_axis and ui_button("ui_cancel") == -1)
	Gamepad.apply_ui_buttons(Gamepad.default_map("position"))
	var stick_kept := InputMap.action_get_events("ui_up").any(func(e): return e is InputEventJoypadMotion) and ui_button("ui_up") == JOY_BUTTON_DPAD_UP
	ok("g4_d_pad_and_stick_stay_on_the_menus", stick_kept)
	g.free()

	ok("g8_family_from_vendor", Gamepad.family_of(0x045e, "") == "xbox" and Gamepad.family_of(0x054c, "") == "sony" and Gamepad.family_of(0x057e, "") == "nintendo"
		and Gamepad.family_of(0x2dc8, "8BitDo Pro 2") == "nintendo" and Gamepad.family_of(0x2dc8, "8BitDo Ultimate") == "xbox" and Gamepad.family_of(0x1234, "Generic pad") == "")
	ok("g8_family_from_name_for_android", Gamepad.family_of(0, "Xbox Wireless Controller") == "xbox" and Gamepad.family_of(0, "Wireless Controller") == "sony"
		and Gamepad.family_of(0, "DualSense Wireless Controller") == "sony" and Gamepad.family_of(0, "Pro Controller") == "nintendo" and Gamepad.family_of(0, "Joy-Con (L)") == "nintendo")
	ok("g8_xbox_names", Gamepad.token_text("b:0", "xbox") == "A (bottom)" and Gamepad.token_text("b:1", "xbox") == "B (right)" and Gamepad.token_text("b:9", "xbox") == "LB" and Gamepad.token_text("a:5:+", "xbox") == "RT")
	ok("g8_sony_names", Gamepad.token_text("b:0", "sony") == "Cross (bottom)" and Gamepad.token_text("b:3", "sony") == "Triangle (top)" and Gamepad.token_text("b:10", "sony") == "R1" and Gamepad.token_text("a:4:+", "sony") == "L2")
	ok("g8_nintendo_names", Gamepad.token_text("b:0", "nintendo") == "B (bottom)" and Gamepad.token_text("b:1", "nintendo") == "A (right)" and Gamepad.token_text("b:3", "nintendo") == "X (top)" and Gamepad.token_text("a:5:+", "nintendo") == "ZR")
	ok("g8_unknown_family_keeps_the_generic_names", Gamepad.token_text("b:0") == "A / Cross (bottom)" and Gamepad.token_text("b:0", "") == Gamepad.token_text("b:0"))
	var gf := Gamepad.new()
	gf.add_device(0, "Pad", "guid-f", false, 0x054c)
	gf.add_device(1, "Pad", "guid-g", false, 0x057e)
	gf.last_device = 0
	ok("g8_device_family_follows_the_active_pad", gf.active_family() == "sony")
	gf.last_device = 1
	ok("g8_device_family_changes_with_the_pad", gf.active_family() == "nintendo")
	gf.free()

	var gl := Gamepad.new()
	gl.add_device(0, "Pad", "guid-l", false, 0)
	var changes := [0]
	gl.last_input_changed.connect(func(): changes[0] += 1)
	ok("g9_nothing_yet", gl.last_input == "")
	gl.handle(jb(0, 17))
	ok("g9_button", gl.last_input == "Button 17" and changes[0] == 1, gl.last_input)
	gl.handle(jb(0, 17, false))
	gl.handle(jb(0, 17))
	ok("g9_same_text_is_not_a_change", changes[0] == 1)
	gl.handle(jm(0, 6, 0.9))
	ok("g9_axis", gl.last_input == "Axis 6 +", gl.last_input)
	gl.handle(jm(0, 6, 0.0))
	gl.handle(jm(0, 6, -0.9))
	ok("g9_axis_negative", gl.last_input == "Axis 6 -", gl.last_input)
	gl.handle(jm(0, 2, 0.1))
	ok("g9_small_axis_noise_is_not_reported", gl.last_input == "Axis 6 -")
	gl.handle(kp(KEY_F))
	ok("g9_key", gl.last_input == "Key F", gl.last_input)
	gl.free()

	keyboard_map_logic()

func keyboard_map_logic() -> void:
	var path := "user://check_ui_keys.cfg"
	DirAccess.remove_absolute(path)
	var cfg := ConfigFile.new()
	var g := Gamepad.new()
	g.setup(cfg, path)
	# an old cfg without [keyboard] keeps today's keys
	var main_keys: Dictionary = load("res://main.gd").KEYS
	ok("g5_default_map_is_todays_keys", g.keys.is_empty() and g.key_masks() == main_keys, str(g.key_masks()))
	var old := ConfigFile.new()
	old.set_value("gamepad", "layout", "label")
	var g_old := Gamepad.new()
	g_old.load_from(old)
	ok("g5_old_cfg_keeps_todays_keys", g_old.key_masks() == main_keys)
	g_old.free()
	ok("g5_label_is_the_name_on_this_layout", Gamepad.key_label(KEY_X) != "" and Gamepad.key_label(KEY_ESCAPE) == "Escape")
	# reassign by hand
	ok("g5_set_a_game_key", g.set_game_key("A", KEY_C) and g.key_code("A") == KEY_C and g.key_masks().get(KEY_C, 0) == 1 and not g.key_masks().has(KEY_X))
	ok("g5_refuses_esc", not g.set_game_key("B", KEY_ESCAPE) and g.key_code("B") == KEY_Z)
	ok("g5_refuses_a_modifier", not g.set_game_key("B", KEY_Z | KEY_MASK_SHIFT))
	ok("g5_refuses_the_speed_key", not g.set_game_key("B", KEY_TAB) and not g.speed_key_ok(KEY_C))
	ok("g5_not_a_game_action", not g.set_game_key("Speed", KEY_V) and not g.set_game_key("Menu", KEY_V))
	ok("g5_back_to_the_default_is_not_stored", g.set_game_key("A", KEY_X) and g.keys.is_empty())
	g.set_game_key("A", KEY_C)
	g.set_game_key("L", KEY_Q)
	var saved := ConfigFile.new()
	saved.load(path)
	var tokens: Dictionary = saved.get_value("keyboard", "map", {})
	ok("g5_saved_as_tokens_for_what_differs", tokens == {"A": "k:%d" % KEY_C, "L": "k:%d" % KEY_Q}, str(tokens))
	var g2 := Gamepad.new()
	g2.load_from(saved)
	ok("g5_reload_keeps_the_map", g2.key_code("A") == KEY_C and g2.key_code("L") == KEY_Q and g2.key_code("B") == KEY_Z)
	g2.free()
	# a hand-edited cfg is cleaned
	var junk := ConfigFile.new()
	junk.set_value("keyboard", "map", {"A": "k:nonsense", "B": "b:3", "Nope": "k:%d" % KEY_C, "L": "k:%d" % KEY_ESCAPE, "R": 12, "Start": "k:%d" % KEY_X, "Up": "k:%d" % KEY_W})
	var gj := Gamepad.new()
	gj.load_from(junk)
	ok("g5_junk_cfg_cleaned", gj.keys == {"Start": KEY_X, "Up": KEY_W}, str(gj.keys))
	gj.free()
	var junk2 := ConfigFile.new()
	junk2.set_value("keyboard", "map", "not a dictionary")
	var gj2 := Gamepad.new()
	gj2.load_from(junk2)
	ok("g5_cfg_with_a_bad_section_keeps_the_defaults", gj2.key_masks() == main_keys)
	gj2.free()
	# the Speed key and a game key never share
	var gs := Gamepad.new()
	var clash := ConfigFile.new()
	clash.set_value("gamepad", "speed_key", "Q")
	clash.set_value("keyboard", "map", {"L": "k:%d" % KEY_Q})
	gs.load_from(clash)
	ok("g5_a_clash_in_the_cfg_leaves_no_shared_key", not gs.is_game_key(gs.speed_keycode()), "%s %s" % [gs.speed_key, gs.keys])
	clash.set_value("gamepad", "speed_key", "Tab")
	clash.set_value("keyboard", "map", {"L": "k:%d" % KEY_TAB})
	gs.load_from(clash)
	ok("g5_a_game_key_on_the_default_speed_key_goes_back", gs.speed_key == "Tab" and not gs.keys.has("L"), "%s %s" % [gs.speed_key, gs.keys])
	gs.free()
	# the held mask reads the map (a real key event through the engine)
	Input.parse_input_event(kp(KEY_C))
	Input.flush_buffered_events()
	var down_new := g.keyboard_mask()
	Input.parse_input_event(kp(KEY_C, false))
	Input.parse_input_event(kp(KEY_X))
	Input.flush_buffered_events()
	var down_old := g.keyboard_mask()
	Input.parse_input_event(kp(KEY_X, false))
	Input.flush_buffered_events()
	ok("g5_mask_follows_the_map", down_new == 1 and down_old == 0 and g.keyboard_mask() == 0, "%d %d" % [down_new, down_old])
	# assign by pressing
	g.listen_key("B")
	ok("g5_listening_for_a_key", g.key_listening and g.key_target == "B")
	ok("g5_listening_swallows_keys", g.handle(kp(KEY_V, false)) and g.key_listening)
	g.handle(kp(KEY_V))
	ok("g5_key_assigned_by_pressing", not g.key_listening and g.key_code("B") == KEY_V and g.key_masks().get(KEY_V, 0) == 2)
	g.listen_key("B")
	g.handle(kp(KEY_C))
	ok("g5_a_key_may_press_two_buttons", g.key_code("B") == KEY_C and g.key_masks().get(KEY_C, 0) == 3, str(g.key_masks()))
	g.listen_key("B")
	g.handle(kp(KEY_TAB))
	ok("g5_pressing_the_speed_key_is_refused", g.key_code("B") == KEY_C and g.toast_text != "")
	g.listen_key("B")
	g.handle(kp(KEY_ESCAPE))
	ok("g5_esc_cancels", not g.key_listening and g.key_code("B") == KEY_C)
	g.listen_key("B")
	g.tick(Gamepad.LISTEN_S + 0.1)
	ok("g5_listening_times_out", not g.key_listening)
	# a pad row also takes a key (a pad that acts as a keyboard)
	g.listen("R")
	ok("g5_pad_row_takes_a_key", g.handle(kp(KEY_W)) and g.listening == "" and g.key_code("R") == KEY_W)
	g.listen(Gamepad.MENU)
	g.handle(kp(KEY_W))
	ok("g5_menu_has_no_key", g.listening == "" and not g.keys.has("Menu"))
	g.listen("L")
	g.handle(jb(0, 3))
	ok("g5_a_pad_press_still_assigns_the_pad", g.listening == "" and g.maps.has("guid-none") == false and g.key_code("L") == KEY_Q)
	# the Speed key may not take a game key
	g.listen_key()
	g.handle(kp(KEY_C))
	ok("g5_speed_refuses_a_live_game_key", g.speed_key == "Tab")
	# reset
	g.reset_keys()
	var after := ConfigFile.new()
	after.load(path)
	ok("g5_reset_keys", g.keys.is_empty() and g.key_masks() == main_keys and after.get_value("keyboard", "map", {"x": 1}) == {})
	# the tutorial reads the live map
	ok("g5_tutorial_line_default", Tutorial.key_line(g.key_masks()) == "Keyboard: arrow keys move, X is A, Z is B, Backspace is Select, Enter is Start, S is R, A is L.", Tutorial.key_line(g.key_masks()))
	g.set_game_key("A", KEY_C)
	g.set_game_key("Up", KEY_W)
	var line: String = Tutorial.key_line(g.key_masks())
	ok("g5_tutorial_line_follows_the_map", line.contains("C is A") and not line.contains("X is A") and not line.contains("arrow keys move") and line.contains("W is Up") and line.contains("Right is Right"), line)
	g.reset_keys()

	var gk := Gamepad.new()
	gk.setup(ConfigFile.new(), "user://check_ui_keys2.cfg")
	gk.handle(kp(KEY_X))
	ok("g6_a_game_key_counts_as_use", gk.in_use and gk.hides_touch())
	gk.handle(InputEventScreenTouch.new().duplicate()) # a touch event with pressed false does nothing
	var touch := InputEventScreenTouch.new()
	touch.pressed = true
	gk.handle(touch)
	ok("g6_a_touch_brings_the_touch_keys_back", not gk.in_use)
	gk.handle(kp(KEY_X, false))
	ok("g6_a_release_is_not_use", not gk.in_use)
	var echo := kp(KEY_X)
	echo.echo = true
	gk.handle(echo)
	ok("g6_a_repeat_is_not_use", not gk.in_use)
	gk.handle(kp(KEY_P))
	ok("g6_a_key_that_is_no_game_key_is_not_use", not gk.in_use)
	gk.set_value("hide_touch", false)
	gk.handle(kp(KEY_X))
	ok("g6_the_option_still_wins", gk.in_use and not gk.hides_touch())
	gk.free()
	ok("g6_tutorial_lists_the_keyboard_on_a_phone_with_one", Tutorial.detect_kinds(false, true, true).has("keyboard") and not Tutorial.detect_kinds(false, true, false).has("keyboard"))
	ok("g6_tutorial_phone_with_keyboard_and_touch", Tutorial.detect_kinds(false, true, true) == ["keyboard", "touch"] and Tutorial.detect_kinds(true, true, true) == ["keyboard", "gamepad", "touch"])
	ok("g6_tutorial_pc_always_has_the_keyboard", Tutorial.detect_kinds(false, false, false).has("keyboard"))
	g.free()
	Gamepad.apply_ui_buttons(Gamepad.default_map("position"))

# The mask while an axis sits at a value (then left at 0)
func held_axis(g: Gamepad, axis: int, value: float) -> int:
	g.handle(jm(0, axis, value))
	var m := g.mask
	g.handle(jm(0, axis, 0.0))
	return m

func gamepad_logic() -> void:
	var path := "user://check_ui_pad.cfg"
	var cfg := ConfigFile.new()
	var g := Gamepad.new()
	g.setup(cfg, path)
	g.add_device(0, "Test pad", "guid-one", false)
	# the default layout, by position: the bottom button is B, the right one is A (Godot's JOY_BUTTON_A is the bottom one)
	var want := {JOY_BUTTON_B: 1, JOY_BUTTON_A: 2, JOY_BUTTON_LEFT_SHOULDER: 512, JOY_BUTTON_RIGHT_SHOULDER: 256, JOY_BUTTON_BACK: 4, JOY_BUTTON_START: 8,
		JOY_BUTTON_DPAD_RIGHT: 16, JOY_BUTTON_DPAD_LEFT: 32, JOY_BUTTON_DPAD_UP: 64, JOY_BUTTON_DPAD_DOWN: 128}
	var wrong := []
	for b in want:
		var m := held_mask(g, 0, b)
		if m != want[b]:
			wrong.append("%d -> %d" % [b, m])
	ok("pad_default_mapping_by_position", wrong.is_empty() and g.mask == 0, str(wrong))
	g.handle(jb(0, JOY_BUTTON_B))
	g.handle(jb(0, JOY_BUTTON_A))
	g.handle(jb(0, JOY_BUTTON_DPAD_UP))
	ok("pad_buttons_combine", g.mask == (1 | 2 | 64), str(g.mask))
	g.handle(jb(0, JOY_BUTTON_B, false))
	ok("pad_release_lets_go", g.mask == (2 | 64), str(g.mask))
	g.release_all()
	# by label: the A button is A and the B button is B
	g.set_value("layout", "label")
	ok("pad_mapping_by_label", held_mask(g, 0, JOY_BUTTON_A) == 1 and held_mask(g, 0, JOY_BUTTON_B) == 2 and held_mask(g, 0, JOY_BUTTON_LEFT_SHOULDER) == 512)
	g.set_value("layout", "nonsense")
	ok("pad_bad_layout_defaults", g.value("layout") == "position")
	# the left stick: a dead zone, eight directions
	ok("pad_stick_inside_the_dead_zone", stick_mask(g, 0.3, 0.2) == 0)
	ok("pad_stick_right", stick_mask(g, 0.9, 0.1) == 16)
	ok("pad_stick_left_and_up", stick_mask(g, -0.1, -0.9) == 64 and stick_mask(g, -0.9, 0.0) == 32)
	ok("pad_stick_diagonals", stick_mask(g, 0.7, 0.7) == (16 | 128) and stick_mask(g, -0.7, -0.7) == (32 | 64) and stick_mask(g, 0.7, -0.7) == (16 | 64))
	ok("pad_stick_back_to_centre", stick_mask(g, 0.0, 0.0) == 0)
	g.set_value("deadzone", 80)
	ok("pad_stick_dead_zone_option", stick_mask(g, 0.7, 0.0) == 0 and stick_mask(g, 0.95, 0.0) == 16)
	stick_mask(g, 0.0, 0.0)
	g.set_value("deadzone", 50)
	# two controllers: their keys add up; one leaving lets go of its own
	g.add_device(1, "Second pad", "guid-two", false)
	g.handle(jb(0, JOY_BUTTON_B))
	g.handle(jb(1, JOY_BUTTON_LEFT_SHOULDER))
	ok("pad_two_controllers_add_up", g.mask == (1 | 512), str(g.mask))
	g.remove_device(1)
	ok("pad_a_controller_leaving_lets_go", g.mask == 1 and not g.devices.has(1) and g.toast_text == "Controller disconnected: Second pad", str(g.mask))
	g.release_all()
	g.add_device(2, "Pro pad", "guid-three", true)
	ok("pad_connected_notice", g.toast_text == "Controller connected: Pro pad")
	g.remove_device(2)
	g.add_device(5, "", "x", false)
	ok("pad_unnamed_controller_gets_a_name", g.devices[5].name == "Controller 5")
	g.remove_device(5)
	# the menu: the Guide button, or Select + Start held
	var opened := [0]
	g.menu_requested.connect(func(): opened[0] += 1)
	g.handle(jb(0, JOY_BUTTON_GUIDE))
	ok("pad_guide_opens_the_menu", opened[0] == 1)
	g.handle(jb(0, JOY_BUTTON_GUIDE, false))
	g.handle(jb(0, JOY_BUTTON_BACK))
	g.handle(jb(0, JOY_BUTTON_START))
	g.tick(0.5)
	ok("pad_select_start_not_yet", opened[0] == 1)
	g.tick(0.4)
	g.tick(2.0)
	ok("pad_select_start_held_opens_the_menu_once", opened[0] == 2, str(opened[0]))
	g.handle(jb(0, JOY_BUTTON_START, false))
	g.tick(0.1)
	g.handle(jb(0, JOY_BUTTON_START))
	g.tick(1.0)
	ok("pad_select_start_again_after_letting_go", opened[0] == 3, str(opened[0]))
	g.release_all()
	g.tick(0.1)
	# in use, and the touch keys
	g.in_use = false
	g.handle(jm(0, JOY_AXIS_LEFT_X, 0.2))
	ok("pad_stick_drift_is_not_use", not g.in_use)
	g.handle(jm(0, JOY_AXIS_LEFT_X, 0.0))
	g.handle(jb(0, JOY_BUTTON_A))
	ok("pad_press_is_use", g.in_use and g.hides_touch())
	var tap := InputEventScreenTouch.new()
	tap.pressed = true
	g.handle(tap)
	ok("pad_touch_shows_the_touch_keys_again", not g.in_use and not g.hides_touch())
	g.set_value("hide_touch", false)
	g.handle(jb(0, JOY_BUTTON_A))
	ok("pad_hide_option_off", g.in_use and not g.hides_touch())
	g.set_value("hide_touch", true)
	g.release_all()

	# remap: the next press is assigned, kept per GUID in the cfg, read back, and reset
	g.listen("A")
	ok("pad_listening", g.listening == "A")
	g.handle(jm(0, JOY_AXIS_LEFT_X, 1.0))
	ok("pad_left_stick_is_not_assignable", g.listening == "A" and g.maps.is_empty())
	g.handle(jm(0, JOY_AXIS_LEFT_X, 0.0))
	var taken := g.handle(jb(0, JOY_BUTTON_X))
	ok("pad_press_is_assigned_and_taken", taken and g.listening == "" and g.maps["guid-one"]["A"] == "b:2", str(g.maps))
	g.handle(jb(0, JOY_BUTTON_X, false))
	ok("pad_remapped_button", held_mask(g, 0, JOY_BUTTON_X) == 1 and held_mask(g, 0, JOY_BUTTON_B) == 0 and held_mask(g, 0, JOY_BUTTON_A) == 2)
	g.listen("L") # a trigger is an axis
	g.handle(jm(0, JOY_AXIS_TRIGGER_LEFT, 1.0))
	g.handle(jm(0, JOY_AXIS_TRIGGER_LEFT, 0.0))
	ok("pad_trigger_assigned_as_an_axis", g.maps["guid-one"]["L"] == "a:4:+", str(g.maps))
	g.handle(jm(0, JOY_AXIS_TRIGGER_LEFT, 0.3))
	var half := g.mask
	g.handle(jm(0, JOY_AXIS_TRIGGER_LEFT, 0.9))
	ok("pad_trigger_presses_the_key", half == 0 and g.mask == 512, "%d %d" % [half, g.mask])
	g.handle(jm(0, JOY_AXIS_TRIGGER_LEFT, 0.0))
	ok("pad_assignment_only_for_that_guid", held_mask(g, 0, JOY_BUTTON_B) == 0 and g.bindings_for("guid-other").A == "b:1" and g.bindings_for("guid-other").L == "b:9")
	g.listen("R")
	g.tick(Gamepad.LISTEN_S + 0.1)
	ok("pad_assignment_times_out", g.listening == "" and g.maps["guid-one"].get("R") == null)
	g.listen("R")
	g.cancel_listen()
	ok("pad_assignment_cancels", g.listening == "")
	var saved := ConfigFile.new()
	saved.load(path)
	ok("pad_assignment_is_saved_per_guid", saved.get_value("gamepad", "maps", {}).get("guid-one", {}).get("A") == "b:2" and saved.get_value("gamepad", "layout") == "position")
	var g2 := Gamepad.new()
	g2.setup(saved, path)
	g2.add_device(0, "Test pad", "guid-one", false)
	ok("pad_assignment_survives_a_reload", held_mask(g2, 0, JOY_BUTTON_X) == 1 and g2.bindings_for("guid-one").L == "a:4:+")
	g2.reset_map("guid-one")
	var again := ConfigFile.new()
	again.load(path)
	ok("pad_reset_restores_the_defaults", held_mask(g2, 0, JOY_BUTTON_B) == 1 and held_mask(g2, 0, JOY_BUTTON_X) == 0 and not again.get_value("gamepad", "maps", {}).has("guid-one"))
	speed_logic("user://check_ui_speed.cfg")
	# a hand-edited cfg
	var bad := ConfigFile.new()
	bad.set_value("gamepad", "layout", "sideways")
	bad.set_value("gamepad", "deadzone", 9999)
	bad.set_value("gamepad", "hide_touch", "yes")
	bad.set_value("gamepad", "maps", {"g": {"A": "b:3", "B": "rm -rf", "Turbo": "b:4", "L": "a:99:+"}, "h": 5})
	var g3 := Gamepad.new()
	g3.load_from(bad)
	ok("pad_bad_cfg_is_cleaned", g3.value("layout") == "position" and g3.value("deadzone") == 80 and g3.value("hide_touch") == true
		and g3.maps == {"g": {"A": "b:3"}}, str(g3.maps))
	ok("pad_token_names", Gamepad.token_text("b:1").begins_with("B / Circle") and Gamepad.token_text("a:5:+") == "RT / R2" and Gamepad.token_text("b:30") == "Button 30")
	g.free()
	g2.free()
	g3.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func speed_logic(path: String) -> void:
	var cfg := ConfigFile.new()
	var g := Gamepad.new()
	g.setup(cfg, path)
	g.add_device(0, "Test pad", "guid-speed", false)
	var steps := [0]
	g.speed_requested.connect(func(): steps[0] += 1)
	g.handle(jb(0, JOY_BUTTON_RIGHT_STICK))
	ok("speed_default_pad_button_is_r3", steps[0] == 1 and g.bindings_for("guid-speed")[Gamepad.SPEED] == "b:8", str(steps))
	g.handle(jb(0, JOY_BUTTON_RIGHT_STICK, false))
	g.handle(jb(0, JOY_BUTTON_X))
	ok("speed_other_button_does_nothing", steps[0] == 1)
	g.listen(Gamepad.SPEED)
	g.handle(jb(0, JOY_BUTTON_X))
	ok("speed_pad_assignment", g.listening == "" and g.maps["guid-speed"][Gamepad.SPEED] == "b:2" and g.mask == 0, str(g.maps))
	g.handle(jb(0, JOY_BUTTON_X, false))
	g.handle(jb(0, JOY_BUTTON_RIGHT_STICK))
	ok("speed_old_button_is_free_after_reassign", steps[0] == 1)
	g.handle(jb(0, JOY_BUTTON_RIGHT_STICK, false))
	g.handle(jb(0, JOY_BUTTON_X))
	ok("speed_new_button_steps", steps[0] == 2)
	g.handle(jb(0, JOY_BUTTON_X, false))
	# a duplicate is allowed, as for the GBA keys: the button does both
	g.listen("A")
	g.handle(jb(0, JOY_BUTTON_X))
	g.handle(jb(0, JOY_BUTTON_X, false))
	ok("speed_duplicate_follows_the_gba_rule", g.bindings_for("guid-speed").A == "b:2" and g.bindings_for("guid-speed")[Gamepad.SPEED] == "b:2")
	# a trigger as the Speed button: one step per push
	g.listen(Gamepad.SPEED)
	g.handle(jm(0, JOY_AXIS_TRIGGER_RIGHT, 0.9))
	var base: int = steps[0]
	g.handle(jm(0, JOY_AXIS_TRIGGER_RIGHT, 0.95))
	g.handle(jm(0, JOY_AXIS_TRIGGER_RIGHT, 0.0))
	g.handle(jm(0, JOY_AXIS_TRIGGER_RIGHT, 0.9))
	ok("speed_trigger_steps_once_per_push", g.maps["guid-speed"][Gamepad.SPEED] == "a:5:+" and steps[0] == base + 1, "%d %d" % [base, steps[0]])
	g.handle(jm(0, JOY_AXIS_TRIGGER_RIGHT, 0.0))
	# the keyboard key
	ok("speed_default_key_is_tab", g.speed_key == "Tab" and g.is_speed_key(kk(KEY_TAB)) and not g.is_speed_key(kk(KEY_TAB, false)))
	g.listen_key()
	ok("speed_key_listen_swallows_keys", g.key_listening and g.handle(kk(KEY_Q, false)) and g.key_listening)
	g.handle(kk(KEY_X))
	ok("speed_key_refuses_a_game_key", not g.key_listening and g.speed_key == "Tab" and g.toast_text != "", g.speed_key)
	g.listen_key()
	g.handle(kk(KEY_ESCAPE))
	ok("speed_key_esc_cancels", not g.key_listening and g.speed_key == "Tab")
	g.listen_key()
	g.tick(Gamepad.LISTEN_S + 0.1)
	ok("speed_key_listen_times_out", not g.key_listening and g.speed_key == "Tab")
	g.listen_key()
	g.handle(kk(KEY_Q))
	ok("speed_key_assigned", g.speed_key == "Q" and g.is_speed_key(kk(KEY_Q)) and not g.is_speed_key(kk(KEY_TAB)) and not g.key_listening, g.speed_key)
	var saved := ConfigFile.new()
	saved.load(path)
	var g2 := Gamepad.new()
	g2.setup(saved, path)
	g2.add_device(0, "Test pad", "guid-speed", false)
	ok("speed_bindings_survive_a_reload", g2.speed_key == "Q" and g2.bindings_for("guid-speed")[Gamepad.SPEED] == "a:5:+" and g2.bindings_for("guid-speed").A == "b:2")
	g2.reset_speed_key()
	g2.reset_map("guid-speed")
	ok("speed_reset_restores_tab_and_r3", g2.speed_key == "Tab" and g2.bindings_for("guid-speed")[Gamepad.SPEED] == "b:8")
	# one key never does two jobs after a reset: the game's defaults come first
	g2.set_game_key("A", KEY_C)
	g2.speed_key = "X"
	g2.hold_key = "Z"
	g2.set_game_key("B", KEY_V)
	g2.reset_keys()
	ok("reset_keys_frees_speed_and_hold", g2.speed_key == "Tab" and g2.hold_key == "" and g2.is_game_key(KEY_X), "%s / %s" % [g2.speed_key, g2.hold_key])
	g2.speed_key = "Q"
	g2.set_game_key("A", KEY_TAB)
	g2.reset_speed_key()
	ok("reset_speed_gives_the_game_key_its_place", g2.speed_key == "Tab" and g2.key_code("A") == KEY_Q and not g2.is_game_key(KEY_TAB), "%s / %d" % [g2.speed_key, g2.key_code("A")])
	g2.reset_keys()
	g2.reset_hold_key()
	# a cfg written: no speed_key, a map with no Speed entry; the defaults appear and the other bindings stay
	var old := ConfigFile.new()
	old.set_value("gamepad", "layout", "label")
	old.set_value("gamepad", "maps", {"guid-speed": {"A": "b:3"}})
	var g3 := Gamepad.new()
	g3.load_from(old)
	ok("speed_old_cfg_loads_the_defaults", g3.speed_key == "Tab" and g3.bindings_for("guid-speed")[Gamepad.SPEED] == "b:8" and g3.bindings_for("guid-speed").A == "b:3" and g3.value("layout") == "label", str(g3.maps))
	var junk := ConfigFile.new()
	junk.set_value("gamepad", "speed_key", "Nonsense Key")
	var g4 := Gamepad.new()
	g4.load_from(junk)
	junk.set_value("gamepad", "speed_key", "X")
	var g5 := Gamepad.new()
	g5.load_from(junk)
	ok("speed_bad_key_in_cfg_falls_back", g4.speed_key == "Tab" and g5.speed_key == "Tab", g4.speed_key + " " + g5.speed_key)
	# the keyboard map's defaults are main.gd's KEYS table (a cfg without [keyboard] keeps today's keys), and only Esc is reserved
	var main_keys: Dictionary = load("res://main.gd").KEYS
	ok("speed_reserved_keys_cover_the_keyboard_map", Gamepad.RESERVED_KEYS == [KEY_ESCAPE] and g3.key_masks() == main_keys, str(g3.key_masks()))
	g.free()
	g2.free()
	g3.free()
	g4.free()
	g5.free()

# A keyboard's receiver that calls itself a controller (gamepad.gd maybe_none): Settings lists it, nothing else counts it until it is played with
func silent_logic() -> void:
	var g := Gamepad.new()
	g.setup(ConfigFile.new(), "user://check_ui_silent.cfg")
	g.add_device(0, "Wireless Receiver", "guid-rx", false, 0)
	g.devices[0].silent = true
	ok("silent_is_listed_but_not_present", g.attached() and not g.present())
	g.add_device(1, "Plain pad", "guid-pl", false, 0)
	ok("silent_leaves_the_real_pad_active", g.present() and g.active_device() == 1, str(g.active_device()))
	g.remove_device(1)
	var told := [0]
	g.changed.connect(func(): told[0] += 1)
	g.handle(jm(0, JOY_AXIS_LEFT_X, 0.2))
	g.handle(jb(0, 1, false))
	ok("silent_stays_so_by_drift_or_a_release", not g.present())
	g.handle(jb(0, 1))
	ok("silent_counts_from_its_first_button", g.present() and g.active_device() == 0 and told[0] >= 1, str(told))
	g.free()


func g7_logic() -> void:
	silent_logic()
	var g := Gamepad.new()
	g.setup(ConfigFile.new(), "user://check_ui_g7.cfg")
	g.add_device(0, "8BitDo A", "guid-8bd", false, 0, "SN1")
	g.add_device(1, "8BitDo B", "guid-8bd", false, 0, "SN2")
	g.add_device(2, "Plain pad", "guid-pl", false, 0)
	g.add_device(3, "Plain pad", "guid-pl", false, 0)
	var a := 1 # the GBA A key's button by default (b:1)
	ok("g7_identity_by_serial_else_by_order", g.identity(0) == "guid-8bd/s:SN1" and g.identity(1) == "guid-8bd/s:SN2" and g.identity(2) == "guid-pl/n:0"
		and g.identity(3) == "guid-pl/n:1", "%s %s %s %s" % [g.identity(0), g.identity(1), g.identity(2), g.identity(3)])
	# The first (or only) window listens to every controller; a later window starts with none (check_window_pads.gd runs the two-window states)
	ok("g7_first_window_listens_to_every_controller_by_default", g.listen_all and not g.has_no_pad() and held_mask(g, 1, a) == 1 and held_mask(g, 3, a) == 1)
	g.handle(jb(0, a))
	g.handle(jb(0, a, false))
	g.handle(jb(1, a)) # held while the filter changes: it lets go
	g.set_listen_all(true)
	g.last_device = 0
	g.set_listen_all(false)
	ok("g7_only_ticks_the_pad_in_hand_first", g.ticked.keys() == ["guid-8bd/s:SN1"] and g.listens_to(0) and not g.listens_to(1), str(g.ticked))
	ok("g7_a_pad_dropped_by_the_filter_lets_go", g.mask == 0, str(g.mask))
	g.handle(jb(1, a, false))
	ok("g7_unticked_pad_presses_nothing", held_mask(g, 1, a) == 0 and held_mask(g, 0, a) == 1)
	g.handle(jb(1, 17))
	g.handle(jb(1, 17, false))
	ok("g7_unticked_pad_still_shows_on_last_input", g.last_input == "Button 17" and g.last_input_device == 1)
	g.handle(jm(1, JOY_AXIS_LEFT_X, -1.0))
	ok("g7_unticked_pad_stick_presses_nothing", g.mask == 0)
	g.handle(jm(1, JOY_AXIS_LEFT_X, 0.0))
	g.set_listens(3, true)
	ok("g7_tick_by_order_without_a_serial", g.listens_to(3) and not g.listens_to(2) and held_mask(g, 3, a) == 1 and held_mask(g, 2, a) == 0)
	g.set_listens(1, true)
	g.remove_device(1) # the same pad back with another device number keeps its tick (its serial)
	g.add_device(5, "8BitDo B", "guid-8bd", false, 0, "SN2")
	ok("g7_reconnected_pad_keeps_its_tick", g.listens_to(5) and held_mask(g, 5, a) == 1)
	g.add_device(6, "8BitDo C", "guid-8bd", false, 0, "SN3")
	ok("g7_new_pad_is_not_ticked", not g.listens_to(6) and held_mask(g, 6, a) == 0)
	ok("g7_ui_devices", g.ui_devices().size() == 3 and 0 in g.ui_devices() and 3 in g.ui_devices() and 5 in g.ui_devices(), str(g.ui_devices()))
	# losing the focus: a window that listens to its own pads keeps them held (the window beside it took the focus); "all" lets go as before
	g.handle(jb(0, a))
	g._notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	ok("g7_focus_out_keeps_a_filtered_window_playing", g.mask == 1)
	g._notification(NOTIFICATION_APPLICATION_PAUSED)
	ok("g7_pause_still_lets_go", g.mask == 0)
	g.handle(jb(0, a))
	g.set_listen_all(true)
	g._notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	ok("g7_focus_out_lets_go_with_every_controller", g.mask == 0)
	ok("g7_back_to_all_listens_to_all", g.listens_to(6) and g.ui_devices().is_empty())
	g.free()
	var acc := ui_button("ui_accept")
	Gamepad.scope_ui_events([], false)
	ok("g7_every_pad_drives_the_menus_by_default", acc >= 0 and jb(0, acc).is_action("ui_accept") and jb(2, acc).is_action("ui_accept")
		and InputMap.action_get_events("ui_accept").filter(func(e): return e is InputEventJoypadButton and e.device != -1).is_empty())
	Gamepad.scope_ui_events([2], true)
	ok("g7_only_the_listened_pad_drives_the_menus", jb(2, acc).is_action("ui_accept") and not jb(0, acc).is_action("ui_accept")
		and jb(2, ui_button("ui_cancel")).is_action("ui_cancel") and not jb(0, ui_button("ui_cancel")).is_action("ui_cancel"))
	Gamepad.scope_ui_events([], true)
	ok("g7_no_pad_ticked_no_pad_in_the_menus", not jb(0, acc).is_action("ui_accept") and not jb(2, acc).is_action("ui_accept"))
	Gamepad.scope_ui_events([], false)
	ok("g7_scope_back_to_every_pad_keeps_one_event_each", jb(0, acc).is_action("ui_accept")
		and InputMap.action_get_events("ui_accept").filter(func(e): return e is InputEventJoypadButton and e.button_index == acc).size() == 1)

	# seats: seat 1 keeps every path; seats 2 and 3 their own; the temporary names differ
	ok("g7_seat1_paths_unchanged", Seats.user("user://portal.cfg", 1) == "user://portal.cfg" and Seats.user("user://saves", 1) == "user://saves" and Seats.tmp_suffix(1) == ".tmp")
	ok("g7_seat_paths_apart", Seats.user("user://portal.cfg", 2) == "user://seat2/portal.cfg" and Seats.user("user://saves", 3) == "user://seat3/saves"
		and Seats.tmp_suffix(2) == ".seat2.tmp" and Seats.tmp_suffix(3) == ".seat3.tmp")
	ok("g7_seat_leaves_outside_paths", Seats.user("/tmp/check.cfg", 2) == "/tmp/check.cfg")
	ok("g7_asked_seat", Seats.asked_seat(PackedStringArray(["--seat=2"])) == 2 and Seats.asked_seat(PackedStringArray(["--seat=9"])) == 0 and Seats.asked_seat(PackedStringArray([])) == 0)
	var child := Seats.child_args(2)
	ok("g7_child_args_name_the_seat_and_its_log", child[child.size() - 1] == "--seat=2" and child[child.size() - 2] == "--"
		and child[child.find("--log-file") + 1].ends_with("seat2/logs/godot.log"), str(child))
	# the count of windows: a lock per seat; a live one holds it, a dead or stale one frees it, at most Seats.MAX
	Seats.base = "user://check_ui_seats"
	wipe_tree(Seats.base)
	ok("g7_first_window_is_seat_1", Seats.claim(0, false) == 1 and Seats.seat == 1 and Seats.holder(1).pid == OS.get_process_id())
	fake_lock(2, 1) # pid 1 is always alive
	fake_lock(3, 1)
	ok("g7_three_windows_at_most", Seats.open_count() == 3 and Seats.free_seat() == 0 and Seats.claim(0, false) == 0)
	fake_lock(3, 999999999)
	age_locks_without_proc([1, 2]) # no /proc (Windows): a dead pid only frees its seat once its lock is stale
	ok("g7_a_dead_window_frees_its_seat", not Seats.taken(3) and Seats.free_seat() == 3 and Seats.open_count() == 2)
	fake_lock(3, 1)
	if DirAccess.dir_exists_absolute(Seats.proc_dir):
		OS.execute("touch", ["-d", "2000-01-01", ProjectSettings.globalize_path(Seats.lock_path(3))])
	else:
		age_locks_without_proc([1, 2]) # no touch -d on Windows: let the lock go unwritten for STALE_S, keeping seats 1 and 2 fresh
	ok("g7_a_lock_not_rewritten_is_stale", not Seats.taken(3))
	fake_lock(2, 999999999)
	ok("g7_the_asked_seat_first", Seats.claim(3, false) == 3 and Seats.seat == 3 and Seats.holder(3).pid == OS.get_process_id())
	Seats.release()
	ok("g7_closing_frees_the_seat", not FileAccess.file_exists(Seats.lock_path(3)) and not Seats.claimed)
	Seats.claimed = false
	Seats.seat = 1
	wipe_tree(Seats.base)
	Seats.base = "user://"
	# a new seat's settings start from seat 1's language and UI size, nothing else; an existing one is left alone
	var first := ConfigFile.new()
	first.set_value("portal", "language", "es")
	first.set_value("portal", "ui_size", "large")
	first.set_value("portal", "rom_sha1", "abc")
	Portal.save_cfg(first, "user://check_ui_seed_first.cfg")
	DirAccess.remove_absolute("user://check_ui_seed/portal.cfg")
	Seats.seed_cfg("user://check_ui_seed/portal.cfg", "user://check_ui_seed_first.cfg")
	var seeded := ConfigFile.new()
	seeded.load("user://check_ui_seed/portal.cfg")
	ok("g7_new_seat_takes_language_and_size_only", seeded.get_value("portal", "language", "") == "es" and seeded.get_value("portal", "ui_size", "") == "large"
		and not seeded.has_section_key("portal", "rom_sha1"))
	first.set_value("portal", "language", "fr")
	Portal.save_cfg(first, "user://check_ui_seed_first.cfg")
	Seats.seed_cfg("user://check_ui_seed/portal.cfg", "user://check_ui_seed_first.cfg")
	seeded.load("user://check_ui_seed/portal.cfg")
	ok("g7_existing_seat_settings_kept", seeded.get_value("portal", "language", "") == "es")
	wipe_tree("user://check_ui_seed")
	DirAccess.remove_absolute("user://check_ui_seed_first.cfg")
	Seats.force_mobile = true
	ok("g7_phones_have_no_seats", not Seats.supported() and Seats.claim(2, false) == 1 and Seats.seat == 1)
	Seats.force_mobile = false

# Where the system does not list its processes (Windows) a lock is only stale after Seats.STALE_S seconds: wait that long, then
# rewrite the locks of the seats that must stay alive (seat 1 is this process, seat 2 a fake live pid)
func age_locks_without_proc(keep: Array) -> void:
	if DirAccess.dir_exists_absolute(Seats.proc_dir):
		return
	OS.delay_msec((Seats.STALE_S + 1) * 1000)
	for n in keep:
		fake_lock(n, OS.get_process_id() if n == 1 else 1)

func fake_lock(n: int, pid: int) -> void:
	DirAccess.make_dir_recursive_absolute(Seats.base.path_join(Seats.DIR))
	var f := FileAccess.open(Seats.lock_path(n), FileAccess.WRITE)
	f.store_string("%d fake-%d\n" % [pid, n])
	f.close()

func gamepad_in_the_portal() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var core := FakeCore.new()
	main.core = core
	main.touch = true
	main._game_screen()
	await process_frame
	var g: Gamepad = main.gamepad
	var pad: TouchPad = main.pad
	g.add_device(0, "Test pad", "guid-one", false)
	# the controller's keys reach the core, with the keyboard's and the touch keys'
	g.handle(jb(0, JOY_BUTTON_B))
	g.handle(jb(0, JOY_BUTTON_DPAD_LEFT))
	main._process(0.016)
	ok("pad_keys_reach_the_core", core.keys == (1 | 32), str(core.keys))
	g.release_all()
	main._process(0.016)
	ok("pad_keys_let_go", core.keys == 0)
	# the touch keys step aside while a controller is in use, and come back with a touch
	g.in_use = false
	main._process(0.016)
	ok("touch_keys_shown_before_any_pad_use", pad.visible)
	g.handle(jb(0, JOY_BUTTON_A))
	main._process(0.016)
	ok("touch_keys_hidden_while_a_pad_is_in_use", not pad.visible and pad.covered)
	var tap := InputEventScreenTouch.new()
	tap.pressed = true
	g.handle(tap)
	main._process(0.016)
	ok("touch_keys_back_after_a_touch", pad.visible and not pad.covered)
	g.set_value("hide_touch", false)
	g.handle(jb(0, JOY_BUTTON_A))
	main._process(0.016)
	ok("touch_keys_stay_with_the_option_off", pad.visible)
	g.set_value("hide_touch", true)
	g.release_all()
	# the menu: Guide opens it, the first button has the focus, B closes it
	g.handle(jb(0, JOY_BUTTON_GUIDE))
	await process_frame
	ok("pad_guide_opens_the_game_menu", main.menu.visible)
	var holder: Control = main.get_viewport().gui_get_focus_owner()
	ok("pad_menu_has_a_focus", holder is Button and holder.text.begins_with("Resume") and main.menu.is_ancestor_of(holder), str(holder))
	main._fill_menu() # a status line rebuilds the list: the focus stays on the same button
	await process_frame
	var kept: Control = main.get_viewport().gui_get_focus_owner()
	ok("pad_menu_focus_survives_a_rebuild", kept is Button and kept.text.begins_with("Resume") and main.menu.is_ancestor_of(kept))
	var nxt: Control = kept.find_next_valid_focus() if kept != null else null
	ok("pad_menu_has_somewhere_to_go", nxt != null and nxt != kept and main.menu.is_ancestor_of(nxt))
	g.handle(jb(0, JOY_BUTTON_GUIDE, false))
	var back := jb(0, JOY_BUTTON_A)
	ok("pad_b_is_ui_cancel_and_a_is_ui_accept", back.is_action("ui_cancel") and jb(0, JOY_BUTTON_B).is_action("ui_accept") and not jb(0, JOY_BUTTON_A).is_action("ui_accept"))
	main._input(back)
	ok("pad_b_closes_the_menu", not main.menu.visible)
	main._input(back)
	ok("pad_b_does_nothing_in_the_game", not main.menu.visible)
	# the settings opened from the menu: focus on Back, B goes back, the shoulders turn the pages
	main._toggle_menu()
	main._open_game_settings()
	await process_frame
	await process_frame
	var screen = main.game_settings
	var f2: Control = main.get_viewport().gui_get_focus_owner()
	ok("pad_settings_start_on_back", f2 is Button and f2.text == "Back" and screen.is_ancestor_of(f2), str(f2))
	var page0: int = screen.tabs.current_tab
	screen._input(jb(0, JOY_BUTTON_RIGHT_SHOULDER))
	var page1: int = screen.tabs.current_tab
	screen._input(jb(0, JOY_BUTTON_LEFT_SHOULDER))
	screen._input(jb(0, JOY_BUTTON_LEFT_SHOULDER))
	ok("pad_shoulders_turn_the_settings_pages", page1 == page0 + 1 and screen.tabs.current_tab == 0, "%d %d %d" % [page0, page1, screen.tabs.current_tab])
	screen.tabs.current_tab = 4
	await process_frame
	var page: Node = screen.tabs.get_child(4)
	ok("pad_page_lists_the_controller", find_all(page, "Label", []).any(func(l): return l.text.begins_with("Connected: Test pad")))
	var rows := find_all(page, "Button", []).filter(func(b): return String(b.name).begins_with("assign_"))
	ok("pad_page_has_a_row_per_gba_key", rows.size() == 29, str(rows.size())) # ten GBA keys + Speed + hold + two signals + Menu on the pad, ten keyboard keys, the keyboard's Speed, hold and signal keys
	ok("pad_page_speed_rows", page.find_child("assign_Speed", true, false) != null and page.find_child("assign_speed_key", true, false) != null and page.find_child("reset_speed_key", true, false) != null)
	ok("pad_page_option_rows", find_all(page, "CheckBox", []).filter(func(c): return not String(c.name).begins_with("listen_")).size() == 1 and find_all(page, "OptionButton", []).size() == 1 and find_all(page, "HSlider", []).size() == 5)
	# remap from the page
	page.find_child("assign_A", true, false).pressed.emit()
	await process_frame
	ok("pad_page_assign_starts_listening", g.listening == "A")
	screen._input(jb(0, JOY_BUTTON_A)) # while assigning, the pad's back button is not "back"
	ok("pad_page_b_is_not_back_while_assigning", main.game_settings == screen)
	g._input(jb(0, JOY_BUTTON_Y))
	await process_frame
	ok("pad_page_assign_done", g.listening == "" and g.maps["guid-one"]["A"] == "b:3", str(g.maps))
	ok("menus_follow_the_page_assignment", ui_button("ui_accept") == 3 and ui_button("ui_cancel") == 0, "%d %d" % [ui_button("ui_accept"), ui_button("ui_cancel")])
	page = screen.tabs.get_child(4)
	ok("pad_page_shows_the_assignment", find_all(page, "Label", []).any(func(l): return l.text.begins_with("Y / Triangle")))
	var saved := ConfigFile.new()
	saved.load(main.config_path)
	ok("pad_page_assignment_saved_in_the_portal_cfg", saved.get_value("gamepad", "maps", {}).get("guid-one", {}).get("A") == "b:3")
	page.find_child("reset_map", true, false).pressed.emit()
	await process_frame
	ok("pad_page_reset", not g.maps.has("guid-one") and g.bindings_for("guid-one").A == "b:1")
	ok("menus_back_to_the_default_after_reset", ui_button("ui_accept") == 1 and ui_button("ui_cancel") == 0)
	# one button for two jobs is allowed, and both rows name the other one
	page = screen.tabs.get_child(4)
	ok("pad_page_no_note_without_a_shared_button", page.find_child("also_A", true, false) == null and page.find_child("also_Speed", true, false) == null)
	page.find_child("assign_A", true, false).pressed.emit()
	await process_frame
	g._input(jb(0, JOY_BUTTON_RIGHT_STICK))
	g._input(jb(0, JOY_BUTTON_RIGHT_STICK, false))
	await process_frame
	page = screen.tabs.get_child(4)
	var on_a: Label = page.find_child("also_A", true, false)
	var on_speed: Label = page.find_child("also_Speed", true, false)
	ok("pad_page_row_names_the_other_job", on_a != null and on_a.text.ends_with(": Speed") and on_speed != null and on_speed.text.ends_with(": A"),
		"%s / %s" % [on_a.text if on_a else "none", on_speed.text if on_speed else "none"])
	page.find_child("reset_map", true, false).pressed.emit()
	await process_frame
	# the keyboard's Speed key from the page
	page = screen.tabs.get_child(4)
	page.find_child("assign_speed_key", true, false).pressed.emit()
	await process_frame
	ok("speed_page_key_listening", g.key_listening)
	g._input(kk(KEY_V))
	await process_frame
	page = screen.tabs.get_child(4)
	ok("speed_page_key_assigned", g.speed_key == "V" and find_all(page, "Label", []).any(func(l): return l.text == "V"))
	page.find_child("reset_speed_key", true, false).pressed.emit()
	await process_frame
	ok("speed_page_key_reset", g.speed_key == "Tab")
	page = screen.tabs.get_child(4)
	var li: Label = page.find_child("last_input", true, false)
	ok("page_last_input_line", li != null and li.text == "Last input: " + g.last_input, str(li.text) if li != null else "missing")
	g.handle(jb(0, 17))
	g.handle(jb(0, 17, false))
	ok("page_last_input_updates_in_place", is_instance_valid(li) and li.text == "Last input: Button 17" and page.find_child("last_input", true, false) == li, li.text)
	var krows := find_all(page, "Button", []).filter(func(b): return String(b.name).begins_with("assign_key_"))
	ok("page_keyboard_has_a_row_per_gba_key", krows.size() == 10 and page.find_child("reset_keys", true, false) != null, str(krows.size()))
	page.find_child("assign_key_A", true, false).pressed.emit()
	await process_frame
	ok("page_keyboard_row_listens", g.key_listening and g.key_target == "A")
	g._input(kp(KEY_C))
	await process_frame
	page = screen.tabs.get_child(4)
	ok("page_keyboard_row_assigned", g.key_code("A") == KEY_C and not g.key_listening and find_all(page, "Label", []).any(func(l): return l.text == "C"))
	var saved_keys := ConfigFile.new()
	saved_keys.load(main.config_path)
	ok("page_keyboard_assignment_saved_in_the_portal_cfg", saved_keys.get_value("keyboard", "map", {}) == {"A": "k:%d" % KEY_C}, str(saved_keys.get_value("keyboard", "map", {})))
	main._process(0.016)
	page.find_child("reset_keys", true, false).pressed.emit()
	await process_frame
	page = screen.tabs.get_child(4)
	ok("page_keyboard_reset", g.keys.is_empty() and find_all(page, "Label", []).any(func(l): return l.text == "X"))
	var opt: OptionButton = find_all(page, "OptionButton", [])[0]
	opt.select(1)
	opt.item_selected.emit(1)
	await process_frame
	page = screen.tabs.get_child(4)
	ok("pad_page_layout_option_applies", g.value("layout") == "label" and find_all(page, "Label", []).any(func(l): return l.text.begins_with("A / Cross")))
	ok("menus_follow_the_layout_option", ui_button("ui_accept") == 0 and ui_button("ui_cancel") == 1, "%d %d" % [ui_button("ui_accept"), ui_button("ui_cancel")])
	g.set_value("layout", "position")
	page = screen.tabs.get_child(4)
	var la: CheckBox = page.find_child("listen_all", true, false)
	var ow: Button = page.find_child("open_window", true, false)
	ok("g7_page_listens_to_all_by_default", la != null and la.button_pressed and page.find_child("listen_0", true, false) == null)
	ok("g7_page_offers_another_window", ow != null and not ow.disabled and Seats.opener.is_valid())
	g.add_device(1, "Second pad", "guid-one", false, 0, "S2")
	g.last_device = 0
	# isolation: earlier checks leave loose screens (own Gamepad, listening to all) in the tree; only this portal's pad counts here
	for k in Gamepad._scopes.keys():
		if k != g.get_instance_id():
			Gamepad._scopes.erase(k)
	la.button_pressed = false
	await process_frame
	page = screen.tabs.get_child(4)
	var l0: CheckBox = page.find_child("listen_0", true, false)
	var l1: CheckBox = page.find_child("listen_1", true, false)
	ok("g7_page_lists_each_controller", l0 != null and l1 != null and l0.button_pressed and not l1.button_pressed and l1.text == "Controller 2: Second pad",
		"%s %s" % [l0, l1.text if l1 != null else "missing"])
	var bk := ui_button("ui_cancel")
	ok("g7_page_unticked_pad_leaves_the_menus", not jb(1, bk).is_action("ui_cancel") and jb(0, bk).is_action("ui_cancel"), "dev1 %s dev0 %s bk %d" % [jb(1, bk).is_action("ui_cancel"), jb(0, bk).is_action("ui_cancel"), bk])
	var tab_before: int = screen.tabs.current_tab
	screen._input(jb(1, JOY_BUTTON_RIGHT_SHOULDER))
	screen._input(jb(1, bk))
	ok("g7_page_unticked_pad_does_not_turn_or_close", screen.tabs.current_tab == tab_before and main.game_settings == screen)
	g.handle(jb(1, 17))
	g.handle(jb(1, 17, false))
	var li2: Label = screen.tabs.get_child(4).find_child("last_input", true, false)
	ok("g7_page_last_input_names_the_controller", li2 != null and li2.text == "Last input: Button 17 (controller 2)", li2.text if li2 != null else "missing")
	l1.button_pressed = true
	await process_frame
	ok("g7_page_tick_adds_the_controller", g.listens_to(1) and jb(1, bk).is_action("ui_cancel"))
	page = screen.tabs.get_child(4)
	ow = page.find_child("open_window", true, false)
	var real_opener: Callable = Seats.opener
	Seats.opener = func() -> String: return ""
	ow.pressed.emit()
	ok("g7_open_window_says_it_opens", g.toast_text == "Opening another window...", g.toast_text)
	Seats.opener = func() -> String: return "full"
	ow.pressed.emit()
	ok("g7_open_window_when_full_says_so", g.toast_text == "3 windows are open, the most allowed.", g.toast_text)
	Seats.opener = func() -> String: return "failed"
	ow.pressed.emit()
	ok("g7_open_window_failed_says_so", g.toast_text == "The other window could not be opened.", g.toast_text)
	Seats.opener = real_opener
	Seats.base = "user://check_ui_seats_page" # three windows open: the button is off and the note says why
	wipe_tree(Seats.base)
	for n in [1, 2, 3]:
		fake_lock(n, 1)
	g.changed.emit()
	await process_frame
	page = screen.tabs.get_child(4)
	ow = page.find_child("open_window", true, false)
	ok("g7_page_full_turns_the_button_off", ow != null and ow.disabled and find_all(page, "Label", []).any(func(l): return l.text == "3 windows are open, the most allowed."))
	wipe_tree(Seats.base)
	Seats.base = "user://"
	Seats.force_mobile = true
	g.changed.emit()
	await process_frame
	page = screen.tabs.get_child(4)
	ok("g7_page_phone_has_no_windows_section", page.find_child("listen_all", true, false) == null and page.find_child("open_window", true, false) == null)
	Seats.force_mobile = false
	g.set_listen_all(true)
	g.ticked.clear()
	g.remove_device(1)
	await process_frame
	ok("g7_page_back_to_all", screen.tabs.get_child(4).find_child("listen_1", true, false) == null and jb(1, bk).is_action("ui_cancel"))
	# main's own paths per seat: seat 1 as always, seat 2 under user://seat2 (the real processes: portal/seats.test.mjs)
	var keep_cfg: String = main.config_path
	var keep_saves: String = main.library.saves_dir
	var keep_cp: String = main.library.checkpoints_dir
	main.config_path = "user://portal.cfg"
	main.apply_seat()
	var p1: Dictionary = main.seat_paths()
	Seats.seat = 2
	main.apply_seat()
	var p2: Dictionary = main.seat_paths()
	Seats.seat = 1
	main.config_path = keep_cfg
	main.library.saves_dir = keep_saves
	main.library.checkpoints_dir = keep_cp
	ok("g7_seat1_main_paths_as_always", p1.config == "user://portal.cfg" and p1.crash == "user://last_session.json" and p1.saves == "user://saves" and p1.reports == "user://reports"
		and p1.logs == "user://logs" and p1.tmp == ".tmp", str(p1))
	var apart := true
	for k in p2:
		if k != "tmp":
			for k1 in p1:
				if k1 != "tmp":
					apart = apart and p2[k] != p1[k1] and not String(p2[k]).begins_with(String(p1[k1]) + "/") and not String(p1[k1]).begins_with(String(p2[k]) + "/")
	ok("g7_seat2_main_paths_apart", apart and p2.config == "user://seat2/portal.cfg" and p2.tmp == ".seat2.tmp", str(p2))
	DirAccess.remove_absolute("user://seat2")
	screen._input(jb(0, JOY_BUTTON_A)) # B (the bottom button, by position) goes back from the settings
	await process_frame
	ok("pad_b_closes_the_settings", main.game_settings == null)
	# hot-plug: Godot's own signal
	Input.joy_connection_changed.emit(7, true)
	ok("pad_hotplug_connected", g.devices.has(7) and g.toast_text == "Controller connected: Controller 7", g.toast_text)
	Input.joy_connection_changed.emit(7, false)
	ok("pad_hotplug_disconnected", not g.devices.has(7) and g.toast_text == "Controller disconnected: Controller 7")
	main.game.queue_free()
	main.core = null
	main.queue_free()
	await process_frame


func robustness() -> void:
	# portal.cfg (pairing, ROM choice, settings) is written to a temporary file and renamed: never half a file
	var p := "user://check_ui_atomic.cfg"
	DirAccess.remove_absolute(p)
	var c := ConfigFile.new()
	c.set_value("portal", "local_pair", {"server": "192.168.49.1:7777", "room": "*"})
	ok("atomic_write_new", Portal.save_cfg(c, p) == OK)
	c.set_value("portal", "rom_sha1", "abc")
	var err := Portal.save_cfg(c, p)
	var back := ConfigFile.new()
	ok("atomic_write_replaces", err == OK and back.load(p) == OK and back.get_value("portal", "rom_sha1") == "abc"
		and back.get_value("portal", "local_pair") == {"server": "192.168.49.1:7777", "room": "*"} and not FileAccess.file_exists(p + ".tmp"))
	DirAccess.make_dir_absolute(p + ".tmp") # the temporary file cannot be written: the old file stays whole
	c.set_value("portal", "rom_sha1", "zzz")
	err = Portal.save_cfg(c, p)
	back = ConfigFile.new()
	ok("atomic_write_failure_keeps_the_old", err != OK and back.load(p) == OK and back.get_value("portal", "rom_sha1") == "abc")
	DirAccess.remove_absolute(p + ".tmp")
	DirAccess.remove_absolute(p)
	var direct := []
	var plain_save := RegEx.create_from_string("cfg\\.save\\(")
	for f in DirAccess.get_files_at("res://"):
		if f.ends_with(".gd") and plain_save.search(FileAccess.get_file_as_string("res://" + f)) != null:
			direct.append(f)
	ok("atomic_write_everywhere", direct.is_empty(), str(direct))
	# the ROM copy too: the copy whole, no temporary file left
	var lib := RomLibrary.new()
	lib.dir = "user://check_ui_roms_atomic"
	wipe(lib.dir)
	lib.validator = func(_d): return ""
	var bytes := dummy("user://check_ui_pick/atomic.gba", 5000, 4, true)
	var got := lib.import_file("user://check_ui_pick/atomic.gba")
	ok("atomic_rom_import", got.get("new") == true and FileAccess.get_file_as_bytes(lib.rom_path(got.sha1)) == bytes
		and not DirAccess.get_files_at(lib.dir).has(got.sha1 + ".gba.tmp"))
	wipe(lib.dir)

	# the pairing kept across restarts: written by one run of the portal, offered by the next
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var pair := {"server": "192.168.49.1:7777", "room": "*", "ssid": "AndroidShare_77", "password": "pw123456", "security": "wpa2"}
	main.cfg.set_value("portal", "local_pair", pair)
	main._save_cfg()
	ok("pairing_written_atomically", not FileAccess.file_exists(main.config_path + ".tmp"))
	main.queue_free()
	await process_frame
	var again = load("res://main.tscn").instantiate()
	root.add_child(again)
	await process_frame
	ok("pairing_kept_across_restarts", again.cfg.get_value("portal", "local_pair", {}) == pair)

	# the save is flushed when the app goes to the background, and written when the portal ends (the node leaves the tree)
	var sc := SaveCore.new()
	again.core = sc
	again._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	ok("flush_on_pause_breadcrumb", sc.flushes == 1 and CrashLog._now.get("state") == "paused", str(CrashLog._now))
	again._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	ok("resume_breadcrumb", CrashLog._now.get("state") == "running")
	# an invitation link brings the open app back: the notification comes down the tree, and no node can be added until it is over
	again.core = null
	again.play_ctl.intent_of = func(): return load("res://invite_link.gd").make_far("100.101.1.2:7777", "AB23", "")
	again.propagate_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	await process_frame
	ok("a_link_opens_the_join_page_in_the_open_app", is_instance_valid(again.join_screen) and again.join_screen.is_inside_tree()
		and again.join_screen.room_edit.text == "AB23" and again.join_screen.far_edit.text == "100.101.1.2:7777")
	again.play_ctl.intent_of = func(): return ""
	if is_instance_valid(again.join_screen):
		again.join_screen.closed.emit()
	ok("the_lobby_is_back_after_the_link", again.lobby.visible)
	# a link while a question is up: the code field asks for the focus and the question keeps it. Taken back at once, the field asked
	# again without end and the app closed (a full stack)
	var answers := []
	var question = load("res://ui.gd").choice("T", "B", [{"text": "Yes", "kind": "primary", "on": func(): answers.append("yes")}, {"text": "No", "cancel": true}], {"owner": again})
	await process_frame
	await process_frame
	again.play_ctl.intent_of = func(): return load("res://invite_link.gd").make_far("100.101.1.2:7777", "AB23", "")
	again.propagate_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	await process_frame
	again.join_screen.room_edit.grab_focus()
	await process_frame
	await process_frame
	ok("a_link_under_a_question_fills_the_join_page", again.join_screen.room_edit.text == "AB23")
	ok("the_question_keeps_the_focus", question.is_ancestor_of(root.gui_get_focus_owner()), str(root.gui_get_focus_owner()))
	question.cancel()
	await process_frame
	await process_frame
	ok("the_question_closes_as_always", answers.is_empty() and not is_instance_valid(question))
	again.join_screen.closed.emit()
	await process_frame
	# a link while a page is open over the lobby: the page waits, unseen, and is the one Back finds; the lobby never shows with it on top
	again.play_ctl._open_settings()
	await process_frame
	var page: Control = again.screens.top().screen
	again.propagate_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	await process_frame
	ok("a_link_covers_the_open_page", is_instance_valid(again.join_screen) and not page.visible and not again.lobby.visible)
	again.join_screen.closed.emit()
	await process_frame
	ok("the_covered_page_is_back", page.visible and not again.lobby.visible and again.screens.top().screen == page)
	# Join pressed there: the page is closed, never left over the game
	again.propagate_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	await process_frame
	again.join_screen.play.emit("127.0.0.1:1", "AB23")
	await process_frame
	await process_frame
	ok("joining_closes_the_covered_page", not is_instance_valid(page) and again.lobby.visible, str(again.screens.entries))
	for d in root.find_children("*", "", true, false).filter(func(n): return n.has_method("cancel") and n.has_method("_is_current")):
		d.cancel()
	await process_frame
	# this device is hosting: the link asks to leave first and the open room stays as it is
	again.play_ctl._open_local(true)
	await process_frame
	var host_page: Control = again.screens.top().screen
	again.propagate_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	await process_frame
	ok("a_link_while_hosting_asks_to_leave_first", not is_instance_valid(again.join_screen) and host_page.visible
		and root.find_child("InviteRefused", true, false) != null)
	if root.find_child("InviteRefused", true, false) != null:
		root.find_child("InviteRefused", true, false).cancel()
	host_page.closed.emit()
	await process_frame
	# the host page never got to host (the phone's Wi-Fi did not open): no game to leave, so the link opens under the question
	for with_link in [true, false]:
		var tag := "link" if with_link else "no_link"
		again.play_ctl._open_local(true)
		await process_frame
		await process_frame
		host_page = again.screens.top().screen
		host_page._host._end_hosting()
		host_page._on_hotspot_failed("permission denied")
		await process_frame
		if with_link:
			again.propagate_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
			await process_frame
			ok("a_link_over_a_failed_host_page_is_taken", is_instance_valid(again.join_screen) and again.join_screen.room_edit.text == "AB23"
				and root.find_child("InviteRefused", true, false) == null)
		var failed := root.find_child("D23", true, false)
		ok("the_failed_host_page_asks_" + tag, failed != null)
		if failed != null:
			failed.cancel()
		await process_frame
		await process_frame
		if with_link and is_instance_valid(again.join_screen):
			ok("cancel_leaves_the_join_page_alone", again.join_screen.visible and not again.lobby.visible)
			again.join_screen.closed.emit()
			await process_frame
			await process_frame
		ok("no_empty_host_page_stays_" + tag, not is_instance_valid(host_page) and again.lobby.visible and again.screens.entries.is_empty(), str(again.screens.entries))
		if is_instance_valid(host_page):
			host_page.closed.emit()
			await process_frame
	again.play_ctl.intent_of = func(): return ""
	again.core = sc
	root.remove_child(again)
	ok("unload_on_exit_tree", sc.unloads == 1 and CrashLog._now.get("state") == "closed", str(CrashLog._now))
	again.core = null
	again.free()
	CrashLog.mark("running")

	# quitting a Local game: the core unloads (its socket closes while the host can still hear it), THEN the Wi-Fi is given back
	var order := []
	var plug := OrderPlugin.new()
	plug.order = order
	Engine.register_singleton("LocalHotspot", plug)
	var m2 = load("res://main.tscn").instantiate()
	root.add_child(m2)
	await process_frame
	var oc := OrderCore.new()
	oc.order = order
	m2.lobby.queue_free()
	m2.core = oc
	m2.game = Control.new()
	m2.add_child(m2.game)
	m2._quit_to_lobby()
	ok("quit_unloads_before_releasing_wifi", order == ["unload", "release_wifi"] and m2.core == null, str(order))
	Engine.unregister_singleton("LocalHotspot")
	plug.free()
	# the game's sound stream outlives the game screen: the audio thread may still mix its playback (freeing it crashed this check
	# about 4 runs in 5, on the audio thread, and can crash the app when a game is left)
	m2.core = FakeCore.new()
	m2._game_screen()
	await process_frame
	var stream: AudioStreamGenerator = load("res://main.gd")._audio_stream
	m2.game.queue_free()
	m2.core = null
	await process_frame
	await process_frame
	ok("audio_stream_outlives_the_game", stream != null and is_instance_valid(stream) and load("res://main.gd")._audio_stream == stream)
	m2.queue_free()
	await process_frame

	await rejoin_after_leave()
	await waiting_gives_up()
	await crash_log_flow()

# The joiner left (or its app died) on a Wi-Fi it gave back: the host never heard it go and its seat looked taken. The relay frees a
# seat that has been silent, and a room nobody is heard in is not "the game", so the joiner gets back in.
func rejoin_after_leave() -> void:
	var relay := Relay.new()
	relay.single_room_join = true
	relay.stale_ms = 300
	var lines := []
	relay.log_line = func(m: String) -> void: lines.append(m)
	relay.listen(0, "127.0.0.1")
	var host := RelayClient.new(relay.port(), {"t": "create"})
	host.ping_every_ms = 100
	ok("stale_host_in", await pump(relay, [host], func(): return host.msgs.size() > 0), str(host.msgs))
	var gone := RelayClient.new(relay.port(), {"t": "join", "room": ""})
	ok("stale_setup_full", await pump(relay, [host, gone], func(): return gone.msgs.size() > 0 and str(gone.msgs[0].get("t")) == "joined"), str(gone.msgs))
	var code := str(host.msgs[0].get("room"))
	await pump_for(relay, [host], 500) # "gone" says nothing more and never closes: the network it was on is gone
	var s := LocalGame.new()
	s.poll_s = 0.1
	s.setup(func(): return "", func(_i): pass, "", null)
	s.join_port = relay.port()
	root.add_child(s)
	await process_frame
	s.server_edit.text = "127.0.0.1:%d" % relay.port()
	button(s, "Join").pressed.emit()
	var ready: bool = await pump(relay, [host], func(): return s.host_ready) # the page only looks, which takes no seat
	var back := RelayClient.new(relay.port(), {"t": "join", "room": ""}) # what Join game then does in the game
	ok("rejoin_frees_a_silent_seat", ready and await pump(relay, [host, back], func(): return back.msgs.size() > 0 and str(back.msgs[0].get("t")) == "joined") and lines.any(func(l: String) -> bool: return l.contains("silent: freed")), str(lines) + " " + str(back.msgs) + " " + s.wait_note.text)
	ok("rejoin_keeps_the_host", relay.rooms.has(code) and relay.rooms[code].seats[0] != null)
	s.queue_free()
	gone.drop()
	host.drop()
	relay.stop()

	# the host re-created its game (a new room) while the old one still holds a phone nobody hears: the new room is the game
	var r2 := Relay.new()
	r2.single_room_join = true
	r2.alive_ms = 400
	r2.listen(0, "127.0.0.1")
	var old := RelayClient.new(r2.port(), {"t": "create"})
	ok("old_room_made", await pump(r2, [old], func(): return old.msgs.size() > 0))
	await pump_for(r2, [], 600) # the old room's phone is silent from now on
	var fresh := RelayClient.new(r2.port(), {"t": "create"})
	fresh.ping_every_ms = 100
	ok("new_room_made", await pump(r2, [fresh], func(): return fresh.msgs.size() > 0) and r2.rooms.size() == 2)
	var s2 := LocalGame.new()
	s2.poll_s = 0.1
	s2.setup(func(): return "", func(_i): pass, "", null)
	s2.join_port = r2.port()
	root.add_child(s2)
	await process_frame
	s2.server_edit.text = "127.0.0.1:%d" % r2.port()
	button(s2, "Join").pressed.emit()
	ok("rejoin_ignores_a_dead_old_room", await pump(r2, [fresh], func(): return s2.host_ready), s2.wait_note.text)
	s2.queue_free()
	old.drop()
	fresh.drop()
	r2.stop()

	# Back while Android is still joining the host's Wi-Fi gives that request back (it would bind the app to it later)
	var fake := FakePlugin.new()
	var s3 := LocalGame.new()
	s3.setup(func(): return "", func(_i): pass, "", fake)
	root.add_child(s3)
	await process_frame
	button(s3, "Scan to join").pressed.emit()
	fake.scanned.emit("WIFI:T:WPA;S:AndroidShare_4821;P:not-a-secret;;")
	button(s3, "Back").pressed.emit()
	ok("back_releases_a_pending_wifi_join", fake.released == 1, str(fake.released))
	s3.queue_free()
	await process_frame

# The waiting screen stops after a while, says why from what it last saw, and Look again starts over.
func waiting_gives_up() -> void:
	var fake := FakePlugin.new()
	var s := LocalGame.new()
	s.poll_s = 0.1
	s.reach_timeout_ms = 200
	s.wait_limit_s = 0.6
	s.setup(func(): return "", func(_i): pass, "", fake)
	s.join_port = 1 # nothing listens there
	s.find_port = 0 # and no search on the network: another game on this machine would answer it
	root.add_child(s)
	await process_frame
	fake.scanned.emit("WIFI:T:WPA;S:AndroidShare_4821;P:not-a-secret;;")
	fake.wifi_joined.emit("127.0.0.1")
	ok("wait_gives_up", await wait_for_true(func(): return s.fail.visible and s.look_again.visible), s.wait_title.text)
	ok("wait_gives_up_says_why", s.wait_title.text.contains("did not answer") and s.fail.text().contains("scan its new code") and s.look_again.visible
		and not s.wait_dots.visible and not s.is_processing() and s.waiting, s.fail.text())
	s.look_again.pressed.emit()
	ok("look_again_starts_over", s.wait_title.text == "Waiting for your partner to enter the game" and not s.look_again.visible and s.is_processing() and s.wait_note.text == "")
	ok("give_up_texts", str(LocalGame.give_up("waiting", false)).contains("Start the game") and str(LocalGame.give_up("full", true)).contains("game is full")
		and not str(LocalGame.give_up("unreachable", false)).contains("new code"))
	button(s.wait_box, "Cancel").pressed.emit()
	ok("give_up_cancel_releases", fake.released == 1 and not s.waiting)
	s.queue_free()
	await process_frame

# The crash breadcrumb: a session that ended while in use is told at the next start, with the previous log, in Settings > About.
func crash_log_flow() -> void:
	ok("file_logging_on", ProjectSettings.get_setting("debug/file_logging/enable_file_logging") == true
		and ProjectSettings.get_setting("application/run/flush_stdout_on_print") == true)
	var kept := [CrashLog.path, CrashLog.previous, CrashLog.previous_log, CrashLog._now]
	var dir := "user://check_ui_crash"
	var logs := dir + "/logs"
	wipe(logs)
	wipe(dir)
	DirAccess.make_dir_recursive_absolute(logs)
	CrashLog.start(dir, logs)
	ok("crash_first_start", not CrashLog.unclean() and CrashLog.summary().begins_with("No earlier") and CrashLog.previous_log == "")
	CrashLog.note("game", "load (local, room new)")
	# the app dies here; Godot rotates that session's log at the next start
	var lines := PackedStringArray()
	for i in 200:
		lines.append("line %d" % i)
	var f := FileAccess.open(logs + "/godot2026-10-10T10.00.00.log", FileAccess.WRITE)
	f.store_string("\n".join(lines))
	f.close()
	f = FileAccess.open(logs + "/godot.log", FileAccess.WRITE) # this session's own
	f.store_string("now")
	f.close()
	CrashLog.start(dir, logs)
	ok("crash_detected", CrashLog.unclean() and CrashLog.summary().contains("closed unexpectedly") and CrashLog.summary().contains("game screen")
		and CrashLog.summary().contains("load (local, room new)"), CrashLog.summary())
	var rep := CrashLog.report("Fri Oct 10: crash (native) (status 11)")
	ok("crash_report", rep.contains("line 199") and rep.contains("line 50\n") and not rep.contains("line 49\n") and rep.contains("crash (native)")
		and rep.contains("godot2026-10-10T10.00.00.log"), rep.substr(0, 300))
	ok("crash_report_starts_with_the_build_in_the_log", rep.begins_with("Build: "), rep.left(40))
	ok("crash_report_trail", rep.contains("Last events (seconds since the app started):") and rep.contains(" game: load (local, room new)")
		and not rep.contains('"trail"'), rep.substr(0, 400))
	# the lobby says so, and Settings > About shows the report
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	# was one button with the sentence on it; now a card with the sentence and See what happened / Dismiss
	ok("crash_told_in_the_lobby", main.crash_card.visible and main.crash_button.visible and main.crash_button.text == "See what happened"
		and find_all(main.crash_card, "Label", []).any(func(l): return l.text.contains("closed unexpectedly")), main.crash_button.text)
	var csend: Node = main.crash_card.find_child("crash_send", true, false)
	ok("crash_notice_offers_to_send_the_report", csend != null and csend.visible, "no crash_send button")
	main.crash_button.pressed.emit() # the notice itself opens Settings on About
	await process_frame
	var screen: Node = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			screen = ch
	ok("crash_notice_opens_about", screen != null and screen.tabs.current_tab == 10 and screen.page_buttons.get_child(10).button_pressed,
		"%s" % [screen.tabs.current_tab if screen != null else "no screen"])
	var about: Node = screen.tabs.get_child(10) if screen != null else null
	var show: Button = button(about, "Show crash log") if about != null else null
	ok("about_offers_the_log", show != null and button(about, "Copy the report") != null)
	if show != null:
		show.pressed.emit()
		var te: Array = find_all(about, "TextEdit", [])
		ok("about_shows_the_log", te.size() == 1 and te[0].visible and te[0].text.contains("line 199") and te[0].editable == false)
	main.queue_free()
	await process_frame
	# a session that went to the background (Android may end it there) or closed normally is not a crash
	CrashLog.mark("paused")
	CrashLog.start(dir, logs)
	ok("paused_is_not_a_crash", not CrashLog.unclean() and CrashLog.summary().contains("background"), CrashLog.summary())
	CrashLog.mark("closed")
	CrashLog.start(dir, logs)
	ok("closed_is_not_a_crash", not CrashLog.unclean() and CrashLog.summary().begins_with("The last session ended normally"), CrashLog.summary())
	CrashLog.path = kept[0]
	CrashLog.previous = kept[1]
	CrashLog.previous_log = kept[2]
	CrashLog._now = kept[3]
	wipe(logs)
	wipe(dir)

func pause_and_resume() -> void:
	var plug := FakePlugin.new()
	var main = load("res://main.tscn").instantiate()
	main.hotspot = plug
	root.add_child(main)
	await process_frame
	ok("resume_plugin_signals_by_method", plug.wifi_failed.is_connected(main._on_wifi_failed) and plug.stopped.is_connected(main._on_hotspot_stopped)
		and plug.started.is_connected(main._on_hotspot_started) and plug.failed.is_connected(main._on_hotspot_failed)
		and plug.wifi_joined.is_connected(main._on_wifi_joined))
	# not in a game: the Local game screen's signals are none of the game's business
	plug.wifi_failed.emit("x")
	plug.stopped.emit()
	ok("resume_lobby_ignores_network_signals", plug.calls.is_empty() and not main.wifi_lost and not main.hotspot_lost, str(plug.calls))

	# the joiner, in a game on the host's Wi-Fi
	var core := FakeCore.new()
	main.lobby.queue_free()
	main.core = core
	main.playing_local = true
	main.game_wifi = {"ssid": "AndroidShare_77", "password": "pw123456", "security": "wpa2"}
	main._game_screen()
	await process_frame
	main._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	var f := core.frames
	await process_frame
	await process_frame
	ok("pause_stops_frames_and_sound", main.app_paused and main.audio_player.stream_paused and core.frames == f, "%d %d" % [f, core.frames])
	plug.wifi_failed.emit("the Wi-Fi connection was lost") # Android took it while the phone slept: asking needs the app in front
	ok("joiner_loss_while_paused_waits", main.wifi_lost and plug.calls.is_empty() and main._status_text().begins_with("Waiting for your partner..."),
		main._status_text())
	main._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	ok("joiner_resume_asks_the_wifi_again", plug.calls == [["join_wifi", "AndroidShare_77", "pw123456", "wpa2"]] and main.wifi_asked
		and not main.audio_player.stream_paused and not main.app_paused, str(plug.calls))
	ok("resume_runs_frames_again", await wait_for_true(func(): return core.frames > f))
	plug.wifi_joined.emit("192.168.49.1")
	ok("joiner_wifi_back", not main.wifi_lost and not main.wifi_asked and main.notice.text.contains("Back on the host's Wi-Fi")
		and not main._status_text().contains("Wi-Fi again"), main.notice.text)
	plug.calls.clear()
	plug.wifi_joined.emit("192.168.49.1") # Android says it again: nothing to do
	plug.wifi_failed.emit("the Wi-Fi connection was lost") # lost with the app in front: asked at once
	ok("joiner_loss_in_front_asks_at_once", plug.calls.size() == 1 and main.wifi_asked, str(plug.calls))
	plug.wifi_failed.emit("that Wi-Fi was not joined (declined, out of range or wrong password)")
	ok("joiner_failed_ask_no_loop", plug.calls.size() == 1 and main.wifi_lost and not main.wifi_asked and dlg_named("D32") != null,
		str(open_dialogs().map(func(d): return d.name)))
	clear_dialogs()
	main._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	main._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	ok("joiner_next_resume_tries_once_more", plug.calls.size() == 2, str(plug.calls))
	var trail := "\n".join(PackedStringArray(CrashLog._now.get("trail", [])))
	ok("breadcrumb_trail_pause_resume_network", trail.contains("app paused") and trail.contains("app running") and trail.contains("game: Wi-Fi lost")
		and trail.contains("game: join the host's Wi-Fi again") and trail.contains("game: Wi-Fi back"), trail)
	ok("breadcrumb_trail_capped", CrashLog._now.get("trail", []).size() <= CrashLog.TRAIL)
	main._quit_to_lobby()
	await process_frame
	plug.calls.clear()
	plug.wifi_failed.emit("x")
	main._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	main._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	ok("no_asks_after_the_game", plug.calls.is_empty() and main.game_wifi.is_empty(), str(plug.calls))

	# the host, its own hotspot carrying the game
	main.lobby.queue_free()
	main.core = FakeCore.new()
	main.playing_local = true
	main.local_info = {"ssid": "AndroidShare_77", "password": "pw123456", "server": "192.168.49.1:7777"}
	main.game_hotspot = true
	main._game_screen()
	await process_frame
	main._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	plug.stopped.emit()
	ok("host_stop_while_paused_waits", main.hotspot_lost and plug.calls.is_empty() and main._status_text().begins_with("Waiting for your partner..."))
	main._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	ok("host_resume_opens_the_hotspot_again", plug.calls == ["start"] and main.hotspot_asked, str(plug.calls))
	plug.started.emit("AndroidShare_77", "pw123456")
	ok("host_same_name_back", not main.hotspot_lost and not main.hotspot_asked and main.notice.text.contains("reconnects by itself")
		and not main.menu.visible, main.notice.text)
	plug.calls.clear()
	plug.started.emit("AndroidShare_77", "pw123456") # not asked by the game (a Local game screen's start): not the game's
	plug.stopped.emit()
	ok("host_stop_in_front_restarts_at_once", plug.calls == ["start"], str(plug.calls))
	plug.started.emit("AndroidShare_99", "newpass99")
	main.menu_page = "room" # UI2e: the Wi-Fi name and password are on the Room sheet
	main._fill_menu()
	ok("host_new_name_shows_the_new_code", main.local_info.ssid == "AndroidShare_99" and main.local_info.password == "newpass99" and main.menu.visible
		and menu_text(main).contains("AndroidShare_99") and main.notice.text.contains("new name"), menu_text(main))
	main.menu.hide()
	plug.stopped.emit()
	plug.failed.emit("no free Wi-Fi channel")
	ok("host_failed_restart_no_loop", plug.calls == ["start", "start"] and main.hotspot_lost and not main.hotspot_asked
		and dlg_named("D33") != null, "%s %s" % [plug.calls, open_dialogs().map(func(d): return d.name)])
	clear_dialogs()
	main._quit_to_lobby()
	await process_frame

	# the Local game screen lets go of the plugin when it goes: no lambda of a freed screen is left on it
	var s := LocalGame.new()
	s.setup(func(): return "", func(_i): pass, "", plug)
	root.add_child(s)
	await process_frame
	s._wifi_held = true
	s._pair = {"server": "192.168.49.1:7777", "room": "*", "ssid": "AndroidShare_77", "password": "pw123456", "security": "wpa2"}
	ok("local_screen_names_the_game_wifi", s.game_wifi() == {"ssid": "AndroidShare_77", "password": "pw123456", "security": "wpa2"}, str(s.game_wifi()))
	s._pair = {"server": "10.0.0.5:7777", "room": "*", "ssid": "", "password": "", "security": ""}
	ok("local_screen_typed_server_no_wifi", s.game_wifi().is_empty())
	s.queue_free()
	await process_frame
	var others := []
	for sig in plug.get_signal_list():
		for c in plug.get_signal_connection_list(sig.name):
			if c.callable.get_object() != main:
				others.append("%s -> %s" % [sig.name, c.callable])
	ok("local_screen_leaves_no_connections", others.is_empty(), str(others))
	main.queue_free()
	await process_frame

# mGBA 0.10.5 closes a script socket's number again when the script context goes (core.unload()): a number another socket of the
# app may hold by then. Portal.SOCKET_CLOSE_FIX makes it forget the number. Needs the extension (skipped without it).
func socket_close_fix() -> void:
	ok("socket_fix_sent_after_the_script", load("res://tests/main_source.gd").main_source().contains("core.run_lua(Portal.SOCKET_CLOSE_FIX)"))
	if not ClassDB.class_exists("MgbaCore"):
		print("UI socket_close_fix=skipped (no MgbaCore extension in this build)")
		return
	var dir := "user://check_ui_socket"
	wipe(dir)
	DirAccess.make_dir_recursive_absolute(dir)
	var rom := PackedByteArray()
	rom.resize(1024)
	rom[3] = 0xEA # an ARM branch: enough for mGBA to take it as a GBA image
	var fa := FileAccess.open(dir + "/blank.gba", FileAccess.WRITE)
	fa.store_buffer(rom)
	fa.close()
	var srv := TCPServer.new()
	srv.listen(0, "127.0.0.1")
	var port := srv.get_local_port()
	var broken := {}
	var peer_saw_close := false
	for use_fix in [false, true]:
		var core = ClassDB.instantiate("MgbaCore")
		core.load_rom(ProjectSettings.globalize_path(dir + "/blank.gba"), ProjectSettings.globalize_path(dir + "/blank.sav"))
		if use_fix:
			core.run_lua(Portal.SOCKET_CLOSE_FIX)
		core.run_lua("local a = socket.connect('127.0.0.1', %d); a:close(); a = nil" % port)
		var mine: Array[StreamPeerTCP] = [] # made after the script closed its socket: one may get its number
		for i in 4:
			var t := StreamPeerTCP.new()
			t.connect_to_host("127.0.0.1", port)
			mine.append(t)
		for i in 10:
			await process_frame
			for t in mine:
				t.poll()
		var first: StreamPeerTCP = srv.take_connection() if srv.is_connection_available() else null # the script's, closed by the script
		if use_fix and first != null:
			first.get_partial_data(1)
			first.poll()
			peer_saw_close = first.get_status() != StreamPeerTCP.STATUS_CONNECTED
		core.unload()
		var n := 0
		for t in mine:
			t.poll()
			if t.get_status() != StreamPeerTCP.STATUS_CONNECTED or t.put_data(PackedByteArray([1])) != OK:
				n += 1
		broken[use_fix] = n
		while srv.is_connection_available():
			srv.take_connection()
	srv.stop()
	ok("socket_close_reaches_the_peer", peer_saw_close)
	ok("socket_close_fix", broken[true] == 0, "broken by the unload: without the fix %d of 4, with it %d of 4" % [broken[false], broken[true]])
	wipe(dir)


func _initialize() -> void:
	if not start_run():
		return
	await process_frame # the main loop is running before the first test builds nodes
	gamepad_logic()
	mandos_logic()
	g7_logic()
	await gamepad_in_the_portal()
	await robustness()
	await pause_and_resume()
	await socket_close_fix()
	finish_run()
