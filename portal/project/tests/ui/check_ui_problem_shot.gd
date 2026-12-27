# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "problem shot" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no
# emulation): what was on screen, for the public report (problem_shot.gd). The game's own picture is kept in memory when a panel
# covers the game or the link drops; About shows it with a tick; it is written to disk only when the player opens the bug form with
# the tick on; the app sends nothing by itself. A release build (no report zip) reaches it from "We are stuck".
extends "res://tests/ui/ui_base.gd"

const ProblemShot := preload("res://problem_shot.gd")
const ReportLink := preload("res://report_link.gd")

var core: FakeCore
var opened: Array = [] # the addresses the app handed to the browser


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	ReportLink.shell_open = func(u: String) -> int:
		opened.append(u)
		return OK
	ProblemShot.dir = ProjectSettings.globalize_path("user://check_problem_shot")
	wipe("user://check_problem_shot")
	await keeps()
	await report()
	await stuck()
	await dropped()
	wipe("user://check_problem_shot")
	ReportLink.shell_open = Callable() # a lambda left in a static variable aborts Godot when it quits
	finish_run()


func game() -> Node:
	ChoiceDialog.reset()
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	core = FakeCore.new()
	main.core = core
	main.local_info = {}
	main._game_screen()
	await process_frame
	await process_frame
	return main


func drop_game(main: Node) -> void:
	ChoiceDialog.reset()
	main.queue_free()
	await process_frame
	await process_frame


func saved() -> PackedStringArray:
	return DirAccess.get_files_at(ProblemShot.dir) if DirAccess.dir_exists_absolute(ProblemShot.dir) else PackedStringArray()


func keeps() -> void:
	var main = await game()
	ok("shot_nothing_kept_while_playing", ProblemShot.image(main.config_path) == null and ProblemShot.said(main.config_path) == "")
	main._toggle_menu()
	await settle_layout()
	var img: Image = ProblemShot.image(main.config_path)
	ok("shot_kept_when_the_menu_covers_the_game", img != null and img.get_size() == Vector2i(240, 160))
	ProblemShot.clear(main.config_path)
	main._toggle_menu()
	await settle_layout()
	main._on_event({"code": "lost_server"})
	await process_frame
	ok("shot_kept_when_the_link_drops", ProblemShot.image(main.config_path) != null and ProblemShot.said(main.config_path) == "Lost the connection to the server", ProblemShot.said(main.config_path))
	ChoiceDialog.reset()
	main.playing_local = true
	main._on_event({"code": "lost_server"})
	await process_frame
	ok("shot_says_the_partner_in_a_local_game", ProblemShot.said(main.config_path) == "Lost the connection to your partner", ProblemShot.said(main.config_path))
	ChoiceDialog.reset()
	# the game is closed: the report made from the lobby still has it; the next game starts clean
	main.core = null
	await settle_layout()
	ok("shot_stays_after_the_game_is_closed", ProblemShot.image(main.config_path) != null)
	core = FakeCore.new()
	main.core = core
	await settle_layout()
	ok("shot_forgotten_by_the_next_game", ProblemShot.image(main.config_path) == null and ProblemShot.said(main.config_path) == "")
	ok("shot_keeping_writes_nothing", saved().is_empty(), str(saved()))
	await drop_game(main)


func about(main: Node) -> Node:
	main._toggle_menu()
	await process_frame
	main.panels_ctl._open_game_settings()
	main.game_settings.show_page(SettingsScreen.PAGE_ABOUT)
	await settle_layout()
	(named(main.game_settings, "report_public") as Button).pressed.emit()
	await settle_layout()
	return main.game_settings


func report() -> void:
	var main = await game()
	var screen: Node = await about(main)
	ProblemShot.clear(main.config_path)
	(named(screen, "report_public") as Button).pressed.emit()
	await process_frame
	var tick := named(screen, "report_picture") as CheckButton
	ok("shot_no_tick_without_a_picture", tick == null or not tick.is_visible_in_tree())
	var red := Image.create(240, 160, false, Image.FORMAT_RGBA8)
	red.fill(Color.RED)
	ProblemShot.keep(main.config_path, red)
	ProblemShot.say(main.config_path, "Lost the connection to the server")
	(named(screen, "report_public") as Button).pressed.emit()
	await settle_layout()
	tick = named(screen, "report_picture") as CheckButton
	var view := named(screen, "report_picture_preview") as TextureRect
	ok("shot_tick_is_on_and_shows_the_picture", tick != null and tick.is_visible_in_tree() and tick.button_pressed and view != null and view.is_visible_in_tree()
		and view.texture != null and view.texture.get_size() == Vector2(240, 160))
	var text := (named(screen, "report_text") as TextEdit).text
	ok("shot_report_says_what_the_app_said", text.contains("On screen: Lost the connection to the server"), text.right(300))
	ok("shot_nothing_written_or_opened_before_the_button", saved().is_empty() and opened.is_empty())
	(named(screen, "report_open_bug") as Button).pressed.emit()
	await settle_layout()
	var dialog := dlg_named("report_picture_dialog")
	var files := saved()
	ok("shot_saved_with_the_tick_on", files.size() == 1 and files[0].ends_with(".png") and Image.load_from_file(ProblemShot.dir.path_join(files[0])).get_size() == Vector2i(960, 640), str(files))
	ok("shot_says_where_before_the_browser_takes_over", dialog != null and opened.is_empty() and dlg_text(dialog).contains("check_problem_shot"), dlg_text(dialog) if dialog != null else "no dialog")
	if dialog != null:
		(named(dialog, "ok") as Button).pressed.emit()
	await process_frame
	ok("shot_then_the_form_opens", opened.size() == 1 and str(opened[0]).contains("bug_report.yml") and not str(opened[0]).contains(".png"), str(opened))
	clear_dialogs()
	# a newer picture kept while the page stays open (the link drops): the one saved is the one the player looked at
	var blue := Image.create(240, 160, false, Image.FORMAT_RGBA8)
	blue.fill(Color.BLUE)
	ProblemShot.keep(main.config_path, blue)
	wipe("user://check_problem_shot")
	(named(screen, "report_open_bug") as Button).pressed.emit()
	await settle_layout()
	files = saved()
	ok("shot_saves_the_picture_shown", files.size() == 1 and Image.load_from_file(ProblemShot.dir.path_join(files[0])).get_pixel(0, 0) == Color.RED, str(files))
	if dlg_named("report_picture_dialog") != null:
		(named(dlg_named("report_picture_dialog"), "cancel") as Button).pressed.emit()
	await process_frame
	clear_dialogs()
	ok("shot_cancel_opens_nothing", opened.size() == 1)
	tick.button_pressed = false
	(named(screen, "report_open_bug") as Button).pressed.emit()
	await settle_layout()
	ok("shot_unticked_saves_nothing", saved().size() == 1 and opened.size() == 2 and dlg_named("report_picture_dialog") == null, str(saved()))
	opened.clear()
	await drop_game(main)


# A release build offers no report zip: "We are stuck" leads to the public report
func stuck() -> void:
	BetaScope.active = true
	var main = await game()
	main._on_status({"in_room": true, "host": true, "partner": true, "room": "QK7P"})
	main._toggle_menu()
	main.menu_ctl._open_stuck_page()
	await settle_layout()
	var tell := named(main, "stuck_problem") as Button
	ok("shot_stuck_offers_to_report", tell != null and tell.text == "Report a problem")
	if tell != null:
		tell.pressed.emit()
		await settle_layout()
		var said := named(main.game_settings, "report_text") as TextEdit if main.game_settings != null else null
		var tick := named(main.game_settings, "report_picture") as CheckButton if main.game_settings != null else null
		ok("shot_stuck_opens_the_report_with_the_picture", said != null and said.is_visible_in_tree() and said.text != "" and tick != null and tick.is_visible_in_tree() and tick.button_pressed)
		ok("shot_stuck_sends_nothing", opened.is_empty())
	BetaScope.active = false
	await drop_game(main)


# The "lost connection" notice offers the report itself
func dropped() -> void:
	var main = await game()
	main._on_status({"in_room": true, "host": true, "partner": true, "room": "QK7P"})
	main._on_event({"code": "lost_server"})
	await settle_layout()
	var dialog := dlg_named("D17")
	var say := named(dialog, "report") as Button if dialog != null else null
	ok("shot_lost_connection_offers_to_report", say != null and say.text == "Report a problem" and named(dialog, "quit") != null)
	if say != null:
		say.pressed.emit()
		await settle_layout()
		var said := named(main.game_settings, "report_text") as TextEdit if main.game_settings != null else null
		var tick := named(main.game_settings, "report_picture") as CheckButton if main.game_settings != null else null
		ok("shot_lost_connection_opens_the_report", said != null and said.is_visible_in_tree() and said.text.contains("On screen: Lost the connection to the server")
			and tick != null and tick.is_visible_in_tree() and dlg_named("D17") == null)
		ok("shot_lost_connection_sends_nothing", opened.is_empty())
	await drop_game(main)


func named(s: Node, id: String) -> Node:
	return s.find_child(id, true, false) if s != null else null
