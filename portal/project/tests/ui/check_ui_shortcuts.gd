# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/ui/ui_base.gd"

const FAKE_PAD := 15 # the last of Godot's 0-15: a real device 0 on the test machine would pass its "silent" state to the fake pad

var main: Node


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	await desktop()
	await phone()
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


func fresh(handheld: bool) -> void:
	UIScale.handheld_forced = 1 if handheld else 0
	root.size = Vector2i(412, 892) if handheld else Vector2i(1280, 720)
	clear_dialogs()
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await frames()
	clear_dialogs()
	main.gamepad.devices.clear()


func done() -> void:
	main.core = null
	main.queue_free()
	await frames()


# What the list says for `what` in `section` ("" when it has no such row)
func shown(section: String, what: String) -> String:
	for r: Array in main.shortcuts_page.rows:
		if r[0] == section and r[1] == what:
			return r[2]
	return ""


func has_section(section: String) -> bool:
	return main.shortcuts_page.rows.any(func(r): return r[0] == section)


func reopen() -> void:
	if main.shortcuts_page != null:
		key(KEY_F1)
		await frames()
	key(KEY_F1)
	await frames()


func desktop() -> void:
	await fresh(false)
	key(KEY_F1)
	await frames()
	ok("f1_opens", main.shortcuts_page != null)
	if main.shortcuts_page == null:
		return
	ok("keys_default", shown("keyboard", "A") == "X" and shown("keyboard", "Speed") == "Tab", shown("keyboard", "A"))
	ok("fixed_keys", shown("keyboard", "This list") == "F1" and shown("keyboard", "Full screen") == "F11" and shown("keyboard", "Save a picture (in a game)") == "F12")
	ok("pad_listed_without_a_pad", has_section("controller"))
	ok("no_touch_on_a_desktop", not has_section("touch"))
	var scroll: ScrollContainer = main.shortcuts_page.find_children("*", "ScrollContainer", true, false)[0]
	key(KEY_DOWN)
	key(KEY_DOWN)
	await frames()
	ok("arrows_scroll", scroll.scroll_vertical > 0, str(scroll.scroll_vertical))
	key(KEY_F1)
	await frames()
	ok("f1_closes", main.shortcuts_page == null)

	main.gamepad.set_game_key("A", KEY_J)
	main.gamepad.speed_key = "F"
	main.gamepad.add_device(FAKE_PAD, "Test pad", "guid-list", false, 0)
	main.gamepad.maps[main.gamepad.guid_key("guid-list")] = {"Speed": "b:3"}
	await reopen()
	ok("remapped_keys", shown("keyboard", "A") == "J" and shown("keyboard", "Speed") == "F", "%s %s" % [shown("keyboard", "A"), shown("keyboard", "Speed")])
	var want: String = main.gamepad.token_text("b:3", main.gamepad.active_family())
	ok("remapped_button", shown("controller", "Speed") == want, "%s, not %s" % [shown("controller", "Speed"), want])
	key(KEY_ESCAPE)
	await frames()
	ok("esc_closes", main.shortcuts_page == null)

	main.gamepad.set_game_key("A", KEY_F1)
	key(KEY_F1)
	await frames()
	ok("f1_as_a_game_key_opens_nothing", main.shortcuts_page == null)
	main.gamepad.reset_keys()

	main.core = FakeCore.new()
	main._game_screen()
	await frames()
	key(KEY_F1)
	await frames()
	ok("f1_in_a_game", main.shortcuts_page != null and main.panel_covered)
	main._back(false) # Android's back, a pad's B
	await frames()
	ok("back_closes_it_in_a_game", main.shortcuts_page == null and not main.menu.visible)
	await done()


func phone() -> void:
	await fresh(true)
	key(KEY_F1)
	await frames()
	ok("no_f1_on_a_phone", main.shortcuts_page == null)
	main._open_shortcuts()
	await frames()
	var ground: ColorRect = main.shortcuts_page.get_node_or_null("ground")
	ok("covers_what_is_behind", ground != null and ground.color.a == 1.0 and ground.get_global_rect().encloses(main.get_viewport_rect()))
	ok("phone_touch_only", has_section("touch") and not has_section("keyboard") and not has_section("controller"))
	ok("phone_double_tap", main.shortcuts_page.rows.any(func(r): return r[2] == "Double tap on the game picture"))
	main.shortcuts_page.back()
	await frames()
	main.touch_prefs.values.menu_double_tap = false
	main.gamepad.add_device(FAKE_PAD, "Test pad", "guid-list", false, 0)
	main._open_shortcuts()
	await frames()
	ok("phone_option_off", not main.shortcuts_page.rows.any(func(r): return r[2] == "Double tap on the game picture"))
	ok("phone_with_a_pad", has_section("controller") and not has_section("keyboard"))
	await done()
