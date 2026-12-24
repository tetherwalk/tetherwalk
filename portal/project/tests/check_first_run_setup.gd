# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/ui/ui_base.gd"

const SetupAssistant := preload("res://setup.gd")
const SlotScreen := preload("res://slot_screen.gd")
const SHA := "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
const PHONE := "dpi=420,handheld=1,w=1080,h=2400"


func _initialize() -> void:
	BetaScope.active = false # this check covers what the code keeps, not the public release's offer (BetaScope)
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_first_run_setup: set COOP_PORTAL_CFG to a scratch file (portal/first-run-setup.test.mjs does)")
		quit(2)
		return
	OS.set_environment("COOP_PORTAL_ROMS", "user://check_b3_roms")
	wipe_tree("user://check_b3_roms")
	flag_checks()
	await launch_checks()
	await skip_checks()
	await back_checks()
	await profile_checks()
	await play_checks()
	await guest_checks()
	await reopen_checks()
	size_default_checks()
	await phone_floor_checks()
	SetupAssistant.force_headless = false
	wipe_tree("user://check_b3_roms")
	print("UI done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


# A fresh portal on a cfg file with this text (the scratch cfg is the file main.gd reads and writes)
func boot(cfg_text := "", show_setup := true) -> Node:
	clear_dialogs()
	SetupAssistant.force_headless = show_setup
	var f := FileAccess.open(OS.get_environment("COOP_PORTAL_CFG"), FileAccess.WRITE)
	f.store_string(cfg_text)
	f.close()
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await settle_layout()
	main.library.validator = func(_d): return ""
	return main


func drop(main: Node) -> void:
	clear_dialogs()
	main.queue_free()
	await process_frame


func saved_cfg(main: Node) -> ConfigFile:
	var c := ConfigFile.new()
	c.load(main.config_path)
	return c


func press(n: Node, node_name: String) -> void:
	var b: Button = n.find_child(node_name, true, false)
	if b != null:
		b.pressed.emit()
	await settle_layout()


func key(code: int) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	return e


# ---- the flag ----------------------------------------------------------------------------------------------------------------

func flag_checks() -> void:
	var cfg := ConfigFile.new()
	ok("b3_flag_unseen_by_default", SetupAssistant.state(cfg) == "")
	SetupAssistant.mark(cfg, SetupAssistant.SKIPPED)
	ok("b3_flag_skipped_stored", SetupAssistant.state(cfg) == "skipped" and cfg.get_value("portal", "setup", "") == "skipped")
	SetupAssistant.mark(cfg, SetupAssistant.DONE)
	ok("b3_flag_done_stored", SetupAssistant.state(cfg) == "done")
	SetupAssistant.mark(cfg, "nonsense")
	ok("b3_flag_unknown_is_unseen", SetupAssistant.state(cfg) == "")
	SetupAssistant.reset(cfg)
	ok("b3_flag_reset", SetupAssistant.state(cfg) == "" and not cfg.has_section_key("portal", "setup"))
	# an existing player (the old tutorial or the old first-run dialog seen) is not set up again
	var old := ConfigFile.new()
	old.set_value("portal", "tutorial_seen", true)
	ok("b3_migrate_tutorial_seen", SetupAssistant.migrate(old) and SetupAssistant.state(old) == "done")
	var old2 := ConfigFile.new()
	old2.set_value("portal", "first_run_seen", true)
	ok("b3_migrate_first_run_seen", SetupAssistant.migrate(old2) and SetupAssistant.state(old2) == "done")
	var fresh := ConfigFile.new()
	ok("b3_migrate_leaves_a_new_player", not SetupAssistant.migrate(fresh) and SetupAssistant.state(fresh) == "")
	var skipped := ConfigFile.new()
	skipped.set_value("portal", "tutorial_seen", true)
	SetupAssistant.mark(skipped, SetupAssistant.SKIPPED)
	ok("b3_migrate_never_overwrites", not SetupAssistant.migrate(skipped) and SetupAssistant.state(skipped) == "skipped")
	# when to show it
	SetupAssistant.force_headless = true
	ok("b3_due_when_unseen", SetupAssistant.due(fresh))
	ok("b3_not_due_for_a_guest", not SetupAssistant.due(fresh, true))
	ok("b3_not_due_inside_a_game", not SetupAssistant.due(fresh, false, true))
	ok("b3_not_due_once_set_up", not SetupAssistant.due(old) and not SetupAssistant.due(skipped))
	SetupAssistant.force_headless = false
	ok("b3_headless_shows_nothing_unless_asked", not SetupAssistant.due(fresh) or OS.get_environment("COOP_SETUP") != "")


# ---- first launch ------------------------------------------------------------------------------------------------------------

func launch_checks() -> void:
	var main = await boot()
	var a = main.setup_screen
	ok("b3_launch_shows_the_assistant", a != null and a.is_visible_in_tree() and not main.lobby.visible and main.core == null)
	ok("b3_launch_step_one", a != null and a.index == 0 and a.step_label.text == "Step 1 of 3" and a.title_label.text == "Welcome" and not a.back_button.visible)
	if a != null: # on a wide window the way on stays under the card, not across the whole window
		await settle_layout()
		var nav: Rect2 = a.next_button.get_parent().get_global_rect()
		var over: Rect2 = a.page_box.get_global_rect()
		ok("b3_launch_buttons_under_the_card", nav.size.x <= a.WIDTH + 41 and absf(nav.get_center().x - over.get_center().x) < 12.0, "%s %s" % [nav, over])
	ok("b3_launch_does_not_mark_it", SetupAssistant.state(main.cfg) == "")
	await drop(main)
	for text in ["[portal]\nsetup=\"done\"\n", "[portal]\nsetup=\"skipped\"\n", "[portal]\ntutorial_seen=true\n", "[portal]\nfirst_run_seen=true\n"]:
		main = await boot(text)
		ok("b3_launch_not_for_%s" % text.get_slice("\n", 1).get_slice("=", 0), main.setup_screen == null and main.lobby.visible, text)
		if text.begins_with("[portal]\ntutorial_seen"):
			ok("b3_launch_migrates_the_old_flag", SetupAssistant.state(main.cfg) == "done")
		await drop(main)
	main = await boot("", false) # a headless run that does not ask: the lobby, as every other check expects it
	ok("b3_launch_headless_default_shows_the_lobby", main.setup_screen == null and main.lobby.visible)
	await drop(main)


# ---- Skip setup on every step ------------------------------------------------------------------------------------------------

func skip_checks() -> void:
	for step in 3:
		var main = await boot()
		var a = main.setup_screen
		for i in step:
			a.next_button.pressed.emit()
			await settle_layout()
		ok("b3_skip_visible_on_step_%d" % (step + 1), a.index == step and a.skip_button.is_visible_in_tree() and not a.skip_button.disabled and a.skip_button.text == "Skip setup")
		var focusable: bool = a.skip_button.focus_mode == Control.FOCUS_ALL
		ok("b3_skip_focusable_on_step_%d" % (step + 1), focusable)
		a.skip_button.pressed.emit()
		await settle_layout()
		var saved := saved_cfg(main)
		ok("b3_skip_ends_it_on_step_%d" % (step + 1), main.setup_screen == null and main.lobby.visible and SetupAssistant.state(main.cfg) == "skipped"
			and saved.get_value("portal", "setup", "") == "skipped", str(SetupAssistant.state(main.cfg)))
		await drop(main)
	# a skip leaves the starting settings alone: nothing written when there were none, the stored ones kept
	var m = await boot()
	await press(m.setup_screen, "setup_skip")
	ok("b3_skip_writes_no_starting_settings", not saved_cfg(m).has_section_key("portal", "default_profile"))
	await drop(m)
	m = await boot("[portal]\ndefault_profile=\"relaxed\"\n")
	await press(m.setup_screen, "setup_skip")
	ok("b3_skip_keeps_the_stored_settings", saved_cfg(m).get_value("portal", "default_profile", "") == "relaxed")
	await drop(m)


func back_checks() -> void:
	var main = await boot()
	var a = main.setup_screen
	a.next_button.pressed.emit()
	a.next_button.pressed.emit()
	await settle_layout()
	ok("b3_back_last_step", a.index == 2 and a.next_button.text == "Done" and a.back_button.visible)
	a._unhandled_key_input(key(KEY_ESCAPE))
	ok("b3_esc_goes_back_a_step", a.index == 1)
	var jb := InputEventJoypadButton.new()
	jb.button_index = ui_cancel_button()
	jb.pressed = true
	a._input(jb)
	ok("b3_controller_b_goes_back_a_step", a.index == 0 and main.setup_screen == a)
	a.back_button.pressed.emit()
	a.back_button.pressed.emit() # hidden on step 1, but the call is harmless
	a.next_button.pressed.emit()
	a.back_button.pressed.emit()
	ok("b3_back_button", a.index == 0)
	a.back() # the Android back button, on the first step: skip
	await settle_layout()
	ok("b3_back_on_step_one_skips", main.setup_screen == null and SetupAssistant.state(main.cfg) == "skipped")
	await drop(main)
	main = await boot()
	main.setup_screen._unhandled_key_input(key(KEY_RIGHT))
	ok("b3_right_key_next", main.setup_screen.index == 1)
	main.setup_screen._unhandled_key_input(key(KEY_LEFT))
	ok("b3_left_key_back", main.setup_screen.index == 0)
	main.setup_screen._unhandled_key_input(key(KEY_ESCAPE))
	await settle_layout()
	ok("b3_esc_on_step_one_skips", main.setup_screen == null and SetupAssistant.state(main.cfg) == "skipped")
	await drop(main)


# ---- the profile reaches the slot that is created -----------------------------------------------------------------------------

func profile_checks() -> void:
	var main = await boot("[portal]\ndefault_profile=\"relaxed\"\n")
	var a = main.setup_screen
	a.next_button.pressed.emit()
	a.next_button.pressed.emit()
	await settle_layout()
	ok("b3_last_step_is_the_controls", a.index == 2 and a.next_button.text == "Done" and a.find_child("setup_ui_size", true, false) != null)
	a.next_button.pressed.emit() # Done
	await settle_layout()
	var saved := saved_cfg(main)
	ok("b3_done_stores_the_flag_and_keeps_the_settings", main.setup_screen == null and main.lobby.visible and saved.get_value("portal", "setup", "") == "done"
		and saved.get_value("portal", "default_profile", "") == "relaxed")
	# the next new game starts with it
	var lib: RomLibrary = main.library
	dummy(lib.rom_path(SHA), 0x200, 7)
	main.selected_rom = SHA
	main._fill_roms()
	main._open_slots()
	await settle_layout()
	var s = main.slots_screen
	ok("b3_slot_screen_opens", s != null and is_instance_valid(s))
	if s == null:
		await drop(main)
		return
	await press(s, "slot_new_1")
	var tpl: OptionButton = s.find_child("ctl_template", true, false)
	ok("b3_create_card_preselects_the_profile", tpl != null and tpl.get_item_text(tpl.selected) == "Relaxed" and s.pick_template == "relaxed", tpl.get_item_text(tpl.selected) if tpl != null else "")
	_pick_alone(s)
	await press(s, "slot_create_ok")
	var r: Dictionary = main._slot_store().get_slot(SHA, 1, main.cfg)
	ok("b3_created_slot_is_seeded_with_it", r.get("profile", "") == "relaxed" and r.get("settings", {}).get("friendly_fire", true) == false and int(r.get("settings", {}).get("exp_mult", 0)) == 150, str(r))
	# another start changes it back; the slot already made keeps its own
	main.cfg.set_value("portal", "default_profile", "")
	await press(s, "slot_new_2")
	var tpl2: OptionButton = s.find_child("ctl_template", true, false)
	ok("b3_no_profile_is_the_default_settings", tpl2 != null and tpl2.selected == 0 and s.pick_template == "")
	_pick_alone(s)
	await press(s, "slot_create_ok")
	var r2: Dictionary = main._slot_store().get_slot(SHA, 2, main.cfg)
	ok("b3_default_settings_slot_has_no_profile", r2.get("profile", "") == "" and r2.get("settings", {}).is_empty(), str(r2))
	ok("b3_the_first_slot_keeps_its_profile", main._slot_store().get_slot(SHA, 1, main.cfg).get("profile", "") == "relaxed")
	# a profile this game cannot offer falls back to the default settings (the drop-down and the pick agree)
	main.cfg.set_value("portal", "default_profile", "no_such_profile")
	await press(s, "slot_new_3")
	ok("b3_unknown_profile_falls_back", s.pick_template == "" and (s.find_child("ctl_template", true, false) as OptionButton).selected == 0)
	await drop(main)


# ---- Play never opens it -----------------------------------------------------------------------------------------------------

func play_checks() -> void:
	var main = await boot("", false) # not set up, and the launch did not show it (a headless run): Play must not either
	var lib: RomLibrary = main.library
	dummy(lib.rom_path(SHA), 0x200, 7)
	main.selected_rom = SHA
	main._fill_roms()
	SetupAssistant.force_headless = true
	for how in [["host", [""]], ["alone", ["", "127.0.0.1:7777", true, true]], ["local", ["", "127.0.0.1:7777", true, false]]]:
		clear_dialogs()
		main.callv("_play", how[1])
		await settle_layout()
		ok("b3_play_%s_opens_no_assistant" % how[0], main.setup_screen == null and main.help_screen == null and dlg_named("first_run_dialog") == null
			and SetupAssistant.state(main.cfg) == "", how[0])
	await drop(main)


func guest_checks() -> void:
	var main = await boot("", false)
	var lib: RomLibrary = main.library
	dummy(lib.rom_path(SHA), 0x200, 7)
	main.selected_rom = SHA
	main._fill_roms()
	SetupAssistant.force_headless = true
	ok("b3_guest_is_never_due", not SetupAssistant.due(main.cfg, true))
	clear_dialogs()
	main._play("ABCD") # joining a room: the host's rules apply, nothing to set up
	await settle_layout()
	ok("b3_guest_join_opens_nothing", main.setup_screen == null and main.help_screen == null and dlg_named("first_run_dialog") == null and SetupAssistant.state(main.cfg) == "")
	await drop(main)
	# a join that comes while the assistant is up (an invite): no second assistant, nothing marked, the join is not blocked by it
	main = await boot()
	var a = main.setup_screen
	dummy(main.library.rom_path(SHA), 0x200, 7)
	main.selected_rom = SHA
	main._play("ABCD")
	await settle_layout()
	ok("b3_join_during_setup_keeps_one_assistant_and_marks_nothing", main.setup_screen == a and SetupAssistant.state(main.cfg) == "")
	await drop(main)


# ---- reopening it from Settings ----------------------------------------------------------------------------------------------

func reopen_checks() -> void:
	var main = await boot("[portal]\nsetup=\"done\"\n")
	ok("b3_reopen_not_shown_when_done", main.setup_screen == null)
	main._open_settings(SettingsScreen.PAGE_ABOUT)
	await settle_layout()
	var sc = settings_screen_of(main)
	var again: Button = sc.find_child("about_setup_again", true, false)
	ok("b3_reopen_button_in_about", again != null and again.text == "Run setup again")
	again.pressed.emit()
	await settle_layout()
	ok("b3_reopen_opens_over_settings", main.setup_screen != null and not sc.visible and main.setup_screen.is_visible_in_tree())
	main.setup_screen.skip_button.pressed.emit()
	await settle_layout()
	ok("b3_reopen_skip_returns_to_settings_and_keeps_done", main.setup_screen == null and sc.visible and SetupAssistant.state(main.cfg) == "done")
	again.pressed.emit()
	await settle_layout()
	for i in 3:
		main.setup_screen.next_button.pressed.emit()
		await settle_layout()
	ok("b3_reopen_done_returns_to_settings", main.setup_screen == null and sc.visible and SetupAssistant.state(main.cfg) == "done")
	# a reopened run leaves the stored starting settings as they are
	main.cfg.set_value("portal", "default_profile", "challenge")
	again.pressed.emit()
	await settle_layout()
	main.setup_screen.skip_button.pressed.emit()
	await settle_layout()
	ok("b3_reopen_keeps_the_stored_settings", saved_cfg(main).get_value("portal", "default_profile", "") == "challenge")
	sc.closed.emit()
	await settle_layout()
	# a save file or in-game page (no lobby scope) offers no such button
	main._open_slot_settings(0, "", null)
	await settle_layout()
	var legacy = settings_screen_of(main)
	ok("b3_reopen_only_in_the_portal_scope", legacy != null and legacy.scope != SettingsScreen.SCOPE_LOBBY and legacy.find_child("about_setup_again", true, false) == null)
	await drop(main)


# ---- The handheld default, the migration marker -------------------------------------------------------------------------

func size_default_checks() -> void:
	var saved_fake := UIScale.fake
	UIScale.fake = UIScale.parse_fake(PHONE)
	var cfg := ConfigFile.new()
	ok("b3_size_handheld_default_is_normal", Settings.ui_size(cfg) == "normal" and Settings.ui_size_factor(cfg) == 1.0 and Settings.ui_size_default() == "normal")
	cfg.set_value("portal", "ui_size", "nonsense")
	ok("b3_size_unknown_is_the_real_default", Settings.ui_size(cfg) == "normal" and Settings.ui_size_factor(cfg) == 1.0)
	# a player who picked Small before the marker keeps it
	var picked := ConfigFile.new()
	picked.set_value("portal", "ui_size", "small")
	ok("b3_size_marker_is_written_once", Settings.migrate_ui_size(picked) and not Settings.migrate_ui_size(picked) and picked.get_value("portal", Settings.UI_SIZE_MARK, false) == true)
	ok("b3_size_explicit_small_is_kept", Settings.ui_size(picked) == "small" and Settings.ui_size_factor(picked) == 0.75)
	var big := ConfigFile.new()
	big.set_value("portal", "ui_size", "large")
	Settings.migrate_ui_size(big)
	ok("b3_size_explicit_large_is_kept", Settings.ui_size(big) == "large")
	# a pick from the Settings row writes the marker too, and is kept whatever the default
	var row := ConfigFile.new()
	Settings.set_ui_size(row, "small")
	ok("b3_size_a_pick_is_a_choice", Settings.ui_size(row) == "small" and row.get_value("portal", Settings.UI_SIZE_MARK, false) == true)
	Settings.set_ui_size(row, "nonsense")
	ok("b3_size_a_bad_pick_is_the_default", Settings.ui_size(row) == "normal")
	# the extras panel on the game picture and the ROM badge: no text under the 14-unit floor, at every overlay size
	var ov := ExtrasOverlay.new()
	root.add_child(ov)
	var smallest := 99
	for size_id in OverlayPrefs.SIZES:
		var p := OverlayPrefs.new()
		p.values.size = size_id
		ov.apply(p)
		smallest = mini(smallest, ov.story_label.get_theme_font_size("font_size"))
	ov.queue_free()
	ok("b3_text_floor_extras_overlay", smallest >= UITheme.MIN_TEXT, str(smallest))
	ok("b3_text_floor_constant", UITheme.MIN_TEXT == 16)
	# a PC window keeps Small
	UIScale.fake = UIScale.parse_fake("dpi=96,handheld=0")
	ok("b3_size_pc_default_stays_small", Settings.ui_size(ConfigFile.new()) == "small" and Settings.ui_size_factor(ConfigFile.new()) == 0.75)
	# a PC played like a console starts at Normal: Small there is letters of 1.2 mm
	UIScale.fake = UIScale.parse_fake("dpi=96,handheld=0,console=1")
	ok("b3_size_console_default_is_normal", Settings.ui_size(ConfigFile.new()) == "normal")
	var own := ConfigFile.new()
	own.set_value("portal", "ui_size", "small")
	ok("b3_size_console_keeps_a_pick", Settings.ui_size(own) == "small")
	# a television in Steam's big picture mode is read from the sofa: Large, and as many pixels per unit as its resolution asks for
	for tv in [Vector2(1920, 1080), Vector2(3840, 2160), Vector2(1280, 720)]:
		UIScale.fake = UIScale.parse_fake("dpi=96,handheld=0,console=1,w=%d,h=%d" % [tv.x, tv.y])
		var fresh := ConfigFile.new()
		var small_tv: bool = tv.y <= 800.0
		ok("b3_size_tv_default_%d" % tv.y, Settings.ui_size(fresh) == ("normal" if small_tv else "large"), Settings.ui_size(fresh))
		var ppu := UIScale.desktop_px_per_unit(tv, UIScale.desktop_density_now(), Settings.ui_size_factor(fresh))
		ok("b3_size_tv_text_%d" % tv.y, small_tv or 16.0 * ppu / tv.y >= 0.02, "%.4f of the height" % (16.0 * ppu / tv.y))
	UIScale.fake = UIScale.parse_fake("dpi=96,handheld=0,w=3840,h=2160")
	ok("b3_size_big_monitor_keeps_its_density", UIScale.desktop_density_now() == 1.0 and Settings.ui_size(ConfigFile.new()) == "small")
	UIScale.fake = {}
	for mark in ["SteamDeck", "SteamGamepadUI", "SteamTenfoot"]:
		OS.set_environment(mark, "1")
		ok("b3_console_by_%s" % mark, UIScale.is_console())
		OS.unset_environment(mark)
	ok("b3_console_by_screen", UIScale.small_screen(Vector2(1280, 800)) and UIScale.small_screen(Vector2(640, 480)) and UIScale.small_screen(Vector2(800, 1280))
		and not UIScale.small_screen(Vector2(1366, 768)) and not UIScale.small_screen(Vector2(1920, 1080)) and not UIScale.small_screen(Vector2.ZERO))
	UIScale.fake = saved_fake


# ---- The floors, measured as the audit measured them ---------------------------------------------------------------------

# Buttons under 48 dp (the smaller side, in dp at the device's density) and text under 14 units, of everything visible in `n`
func floors(n: Node, dpu: float) -> Dictionary:
	var small: Array = []
	var tiny: Array = []
	var min_dp := 1e9
	var v := root.get_visible_rect().size
	for b in find_all_of(n, "BaseButton"):
		if not b.is_visible_in_tree() or not b.get_global_rect().intersects(Rect2(Vector2.ZERO, v)):
			continue
		var r: Rect2 = b.get_global_rect()
		var h := minf(r.size.x, r.size.y) * dpu
		min_dp = minf(min_dp, h)
		if h < 47.5:
			small.append("%s (%.1f dp)" % [str(b.get("text")).left(30) if str(b.get("text")) != "" else str(b.name), h])
	for c in find_all_of(n, "Control"):
		if not c.is_visible_in_tree() or not (c is Label or c is Button or c is LineEdit):
			continue
		if str(c.get("text")).strip_edges() == "":
			continue
		var fs: int = c.get_theme_font_size("font_size")
		if fs < UITheme.MIN_TEXT:
			tiny.append("%s '%s' (%d)" % [c.get_class(), str(c.get("text")).left(30), fs])
	return {"small": small, "tiny": tiny, "min_dp": min_dp}


func find_all_of(n: Node, cls: String, out := []) -> Array:
	if n.is_class(cls):
		out.append(n)
	for c in n.get_children():
		find_all_of(c, cls, out)
	return out


func phone_floor_checks() -> void:
	var saved_fake := UIScale.fake
	var saved_size := root.size
	UIScale.fake = UIScale.parse_fake(PHONE)
	root.size = Vector2i(1080, 2400)
	var main = await boot() # a new player on the audit's phone: no stored size, so the device's default
	ok("b3_phone_starts_at_normal", Settings.ui_size(main.cfg) == "normal" and main.cfg.get_value("portal", Settings.UI_SIZE_MARK, false) == true)
	var ppi := 420.0
	var dpu := (1080.0 / root.get_visible_rect().size.x) * 160.0 / ppi
	ok("b3_phone_body_text_is_at_least_14_dp", 16.0 * dpu >= 14.0, "%.1f dp" % (16.0 * dpu))
	var a = main.setup_screen
	ok("b3_phone_assistant_is_up", a != null)
	if a != null:
		for i in SetupAssistant.STEPS:
			a._go(i)
			await settle_layout()
			var m := floors(a, dpu)
			ok("b3_phone_assistant_step_%d_targets_48dp" % (i + 1), m.small.is_empty(), str(m.small))
			ok("b3_phone_assistant_step_%d_text_14" % (i + 1), m.tiny.is_empty(), str(m.tiny))
		a.skip_button.pressed.emit()
		await settle_layout()
	var lob := floors(main.lobby, dpu)
	ok("b3_phone_lobby_targets_48dp", lob.small.is_empty(), str(lob.small))
	ok("b3_phone_lobby_text_14", lob.tiny.is_empty(), str(lob.tiny))
	main._open_settings(SettingsScreen.PAGE_ABOUT)
	await settle_layout()
	var st := floors(settings_screen_of(main), dpu)
	ok("b3_phone_settings_targets_48dp", st.small.is_empty(), str(st.small))
	ok("b3_phone_settings_text_14", st.tiny.is_empty(), str(st.tiny))
	await drop(main)
	# a player who picked Small keeps it: the migration marker never overrides a stored pick
	main = await boot("[portal]\nui_size=\"small\"\n", false)
	ok("b3_phone_stored_small_is_kept", Settings.ui_size(main.cfg) == "small" and Settings.ui_size_factor(main.cfg) == 0.75)
	var smaller := (1080.0 / root.get_visible_rect().size.x) * 160.0 / ppi
	ok("b3_phone_small_is_smaller_than_normal", smaller < dpu, "%.3f vs %.3f dp per unit" % [smaller, dpu])
	await drop(main)
	UIScale.fake = saved_fake
	root.size = saved_size


func _pick_alone(s: Node) -> void:
	var o: OptionButton = s.find_child("ctl_kind", true, false)
	for i in o.item_count:
		if o.get_item_text(i) == "Alone":
			o.select(i)
			o.item_selected.emit(i)
			return
