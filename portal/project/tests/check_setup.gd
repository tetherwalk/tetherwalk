# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/check_first_run_setup.gd"

func _initialize() -> void:
	BetaScope.active = false
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_setup: set COOP_PORTAL_CFG to a scratch file (portal/check.mjs does)")
		quit(2)
		return
	OS.set_environment("COOP_PORTAL_ROMS", "user://check_setup_roms")
	wipe_tree("user://check_setup_roms")
	await matrix_checks()
	await banner_checks()
	await guest_checks_u1c()
	wipe_tree("user://check_setup_roms") # the guest check left a dummy game in the library
	await picker_checks()
	await skip_width_checks()
	await help_checks()
	await migrate_checks()
	SetupAssistant.force_headless = false
	Lang.set_code("en")
	wipe_tree("user://check_setup_roms")
	print("UI done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func to_step(a: Node, step: int) -> void:
	for i in step:
		a.next_button.pressed.emit()
		await settle_layout()


# One way to leave: "skip" (the button), "esc", "android" (main._back(), the stack's back) or "pad" (a controller's B)
func leave(main: Node, how: String) -> void:
	var a = main.setup_screen
	match how:
		"skip":
			a.skip_button.pressed.emit()
		"esc":
			a._unhandled_key_input(key(KEY_ESCAPE))
		"android":
			main._back()
		"pad":
			var jb := InputEventJoypadButton.new()
			jb.button_index = ui_cancel_button()
			jb.pressed = true
			a._input(jb)
	await settle_layout()


func matrix_checks() -> void:
	for step in 3:
		for how in ["skip", "esc", "android", "pad"]:
			var tag := "u1c_step%d_%s" % [step + 1, how]
			var main = await boot()
			var a = main.setup_screen
			await to_step(a, step)
			ok(tag + "_starts_on_the_step", a != null and a.index == step and a.skip_button.is_visible_in_tree(), str(a.index))
			await leave(main, how)
			var closes: bool = how == "skip" or step == 0
			if closes:
				var saved := saved_cfg(main)
				ok(tag + "_closes_as_a_skip", main.setup_screen == null and main.lobby.visible and saved.get_value("portal", "setup", "") == "skipped", str(saved.get_value("portal", "setup", "")))
				ok(tag + "_writes_no_starting_settings", not saved.has_section_key("portal", "default_profile"))
				ok(tag + "_banner_shown_once", main.setup_banner.visible and saved.get_value("portal", "setup_banner", "") == "seen")
				await drop(main)
				var next = await boot(FileAccess.get_file_as_string(OS.get_environment("COOP_PORTAL_CFG")))
				ok(tag + "_not_shown_on_the_next_launch", next.setup_screen == null and next.lobby.visible and not next.setup_banner.visible)
				await drop(next)
			else:
				ok(tag + "_steps_back", main.setup_screen == a and a.index == step - 1 and SetupAssistant.state(main.cfg) == "", str(a.index))
				await drop(main)


# "Einrichtung überspringen": one line where the window is wide, two rather than a wider page on a phone
func skip_width_checks() -> void:
	var was := root.size
	for c in [[Vector2i(1280, 800), false], [Vector2i(360, 800), true]]:
		root.size = c[0]
		var main = await boot()
		if c[1]: # the scratch config starts at the size of a computer: ask for a phone's units
			root.content_scale_size = c[0]
			root.content_scale_factor = 1.0
		Lang.set_code("de")
		var b: Button = main.setup_screen.skip_button
		b.text = Lang.t("Skip setup")
		await settle_layout()
		await settle_layout()
		var one_line: float = b.get_theme_font("font").get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x + b.get_theme_stylebox("normal").get_minimum_size().x
		ok("skip_setup_lines_%dx%d" % [c[0].x, c[0].y], (UIScale.size_class(b.get_viewport_rect().size).width == UIScale.COMPACT) == c[1] and (b.size.x < one_line - 0.5) == c[1], "%s of %s, view %s" % [b.size, one_line, b.get_viewport_rect().size])
		Lang.set_code("en")
		await drop(main)
	root.size = was


func banner_checks() -> void:
	var main = await boot()
	ok("u1c_banner_hidden_while_setting_up", not main.setup_banner.visible)
	await leave(main, "skip")
	ok("u1c_banner_after_skip", main.setup_banner.visible and (main.setup_banner.find_child("setup_banner_now", true, false) as Button).is_visible_in_tree())
	await press(main, "setup_banner_later")
	ok("u1c_banner_not_now_hides_it", not main.setup_banner.visible and SetupAssistant.state(main.cfg) == "skipped")
	await drop(main)
	main = await boot("[portal]\nsetup=\"skipped\"\n", false)
	ok("u1c_banner_due_on_an_old_skip", main.setup_screen == null and main.setup_banner.visible and saved_cfg(main).get_value("portal", "setup_banner", "") == "seen")
	await press(main, "setup_banner_now")
	ok("u1c_banner_finish_setup_reopens_it", main.setup_screen != null and main.setup_screen.index == 0)
	main.setup_screen.next_button.pressed.emit()
	await to_step(main.setup_screen, 1)
	main.setup_screen.next_button.pressed.emit() # Done
	await settle_layout()
	ok("u1c_banner_gone_after_done", main.setup_screen == null and SetupAssistant.state(main.cfg) == "done" and not main.setup_banner.visible)
	await drop(main)
	main = await boot("[portal]\nsetup=\"skipped\"\nsetup_banner=\"seen\"\n", false)
	ok("u1c_banner_never_again", not main.setup_banner.visible)
	await drop(main)
	main = await boot("[portal]\nsetup=\"done\"\n", false)
	ok("u1c_banner_never_after_done", not main.setup_banner.visible and not SetupAssistant.banner_due(main.cfg))
	await drop(main)


func guest_checks_u1c() -> void:
	var main = await boot("", false)
	dummy(main.library.rom_path(SHA), 0x200, 7)
	main.selected_rom = SHA
	main._fill_roms()
	SetupAssistant.force_headless = true
	clear_dialogs()
	main._play("ABCD")
	await settle_layout()
	var saved := saved_cfg(main)
	ok("u1c_guest_join_shows_no_setup_and_marks_nothing", main.setup_screen == null and not main.setup_banner.visible and SetupAssistant.state(main.cfg) == ""
		and saved.get_value("portal", "setup", "") == "")
	await drop(main)


func picker_checks() -> void:
	var main = await boot()
	var a = main.setup_screen
	var lang: OptionButton = a.find_child("setup_language", true, false)
	var theme: OptionButton = a.find_child("setup_theme", true, false)
	ok("u1c_welcome_has_language_and_theme", lang != null and theme != null)
	a.set_language("es")
	await settle_layout()
	ok("u1c_language_is_stored_and_applied", Lang.stored(main.cfg) == "es" and saved_cfg(main).get_value("portal", "language", "") != "" and a.skip_button.text == Lang.t("Skip setup"))
	a.set_language("en")
	await settle_layout()
	var other: String = UiPrefs.THEMES[1] if UiPrefs.THEMES[1] != UiPrefs.theme() else UiPrefs.THEMES[0]
	a.choose_theme(other)
	ok("u1c_theme_is_applied", UiPrefs.theme() == other, UiPrefs.theme())
	await to_step(a, 1)
	var rom_label: Label = a.find_child("setup_rom_name", true, false)
	var add: Button = a.find_child("setup_add_rom", true, false)
	ok("u1c_rom_step_has_the_picker", rom_label != null and add != null and rom_label.text == "No ROM added yet", "%s idx %d %s" % [rom_label, a.index, rom_label.text if rom_label != null else ""])
	var asked := [0]
	a.browse_requested.connect(func(): asked[0] += 1)
	add.pressed.emit()
	ok("u1c_add_game_asks_for_the_file_picker", asked[0] == 1)
	a.set("advance_s", 0.2)
	a.set_rom("My game")
	ok("u1c_rom_name_shows", rom_label.text == "My game" and a.index == 1)
	await create_timer(0.5).timeout
	await settle_layout()
	ok("u1c_first_rom_moves_on_by_itself", a.index == 2, str(a.index))
	a.back_button.pressed.emit()
	await settle_layout()
	a.set_rom("Other game") # a second ROM, and the step come back to: nothing jumps
	await create_timer(0.5).timeout
	ok("u1c_back_does_not_jump_again", a.index == 1, str(a.index))
	a.set("rom_name", "") # a first ROM again, but the player leaves the step before the time is up
	a.set_rom("My game")
	a.back_button.pressed.emit()
	await create_timer(0.5).timeout
	await settle_layout()
	ok("u1c_leaving_the_step_drops_the_move", a.index == 0, str(a.index))
	await to_step(a, 2)
	var size_pick: OptionButton = a.find_child("setup_ui_size", true, false)
	ok("u1c_controls_step_has_the_ui_size", size_pick != null and a.find_child("setup_ui_size", true, false) != null)
	var changed := [0]
	a.ui_size_changed.connect(func(): changed[0] += 1)
	var id: String = Settings.UI_SIZES[Settings.UI_SIZES.size() - 1][0]
	a.set_ui_size(id)
	ok("u1c_ui_size_is_stored_and_refits", Settings.ui_size(main.cfg) == id and changed[0] == 1 and saved_cfg(main).get_value("portal", "ui_size", "") != "")
	await leave(main, "skip")
	ok("u1c_skip_keeps_the_picks", SetupAssistant.state(main.cfg) == "skipped" and Settings.ui_size(main.cfg) == id and Lang.stored(main.cfg) == "en")
	await drop(main)
	UiPrefs.choose_theme(UiPrefs.THEMES[0])


func help_checks() -> void:
	var main = await boot("[portal]\nsetup=\"done\"\n", false)
	main._show_tutorial()
	await settle_layout()
	var h = main.help_screen
	ok("u1c_help_lists_eight_topics", h != null and h.cards.size() == 8 and h.is_visible_in_tree(), str(h.cards.size() if h != null else -1))
	h._unhandled_key_input(key(KEY_ESCAPE))
	await settle_layout()
	ok("u1c_help_esc_closes", main.help_screen == null and main.lobby.visible)
	main._show_tutorial()
	await settle_layout()
	main._back()
	await settle_layout()
	ok("u1c_help_android_back_closes", main.help_screen == null and main.lobby.visible)
	main._show_tutorial()
	await settle_layout()
	var jb := InputEventJoypadButton.new()
	jb.button_index = ui_cancel_button()
	jb.pressed = true
	main.help_screen._input(jb)
	await settle_layout()
	ok("u1c_help_controller_b_closes", main.help_screen == null and main.lobby.visible)
	main._show_tutorial()
	await settle_layout()
	await press(main, "help_back")
	ok("u1c_help_back_button_closes", main.help_screen == null and main.lobby.visible)
	await drop(main)


func migrate_checks() -> void:
	for old in ["tutorial_seen", "first_run_seen"]:
		var main = await boot("[portal]\n%s=true\n" % old)
		ok("u1c_migrate_%s_is_done" % old, main.setup_screen == null and SetupAssistant.state(main.cfg) == "done" and not main.setup_banner.visible)
		await drop(main)
	var fresh = await boot()
	ok("u1c_fresh_profile_shows_it_once", fresh.setup_screen != null and fresh.setup_screen.index == 0)
	await drop(fresh)
