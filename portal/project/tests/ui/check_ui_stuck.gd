# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "stuck" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): the
# Menu's "We are stuck" page (screens/stuck_page.gd): each state says its line and offers only its steps, each button calls what it
# says, the arrows of a pad reach every button, and nothing is cut in German or Russian with the largest text on the two small views.
extends "res://tests/ui/ui_base.gd"

const StuckPage := preload("res://screens/stuck_page.gd")

const NOTHING := "As far as the app can tell, the game is not waiting for anything."

var core: FakeCore


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	await entry()
	await states()
	await buttons()
	await arrows()
	await alone_page()
	await fits()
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
	return main


func drop_game(main: Node) -> void:
	ChoiceDialog.reset()
	main.queue_free()
	await process_frame
	await process_frame


func status(extra := {}) -> Dictionary:
	var st := {"in_room": true, "host": true, "partner": true, "room": "QK7P", "settings": {"guest": false, "shared": {"story_follow": "auto"}, "reqs": [], "mine": []}}
	st.merge(extra, true)
	return st


# The page as it shows for a status
func page(main: Node, st: Dictionary) -> void:
	main._on_status(st)
	if not main.menu.visible:
		main._toggle_menu()
	main.menu_ctl._open_stuck_page()
	await process_frame


func line(main: Node) -> String:
	var l := main.menu_box.find_child("stuck_line", true, false) as Label
	return l.text if l != null else "<no line>"


func named(main: Node, id: String) -> Button:
	return main.menu_box.find_child(id, true, false) as Button


func steps_text(main: Node) -> String:
	var out := PackedStringArray()
	for c: Label in main.menu_box.find_children("stuck_step_*", "Label", true, false):
		out.append(c.text)
	return "\n".join(out)


func entry() -> void:
	var main = await game()
	main._on_status(status())
	main._toggle_menu()
	await process_frame
	var tile := main.menu_box.find_child("stuck_tile", true, false) as Button
	ok("stuck_tile_in_the_menu", tile != null and tile.text == "We are stuck", "" if tile == null else tile.text)
	if tile != null:
		tile.pressed.emit()
		await process_frame
		ok("stuck_tile_opens_the_page", main.menu_page == "stuck" and button(main.menu_box, "Back") != null, main.menu_page)
		main._on_status(status({"waiting": true}))
		await process_frame
		ok("stuck_page_stays_and_follows_the_status", main.menu_page == "stuck" and line(main) == "Your game is waiting for your partner.", line(main))
		main._toggle_menu() # Esc or Back
		ok("stuck_back_goes_to_the_menu", main.menu.visible and main.menu_page == "menu", main.menu_page)
	await drop_game(main)


func states() -> void:
	var main = await game()
	var together := "Both of you stand at the spot"
	var last := "close the game and choose Continue"
	await page(main, status({"partner": false}))
	ok("stuck_no_partner_yet", line(main) == "Waiting for your partner..." and not steps_text(main).contains(together) and steps_text(main).contains(last), line(main) + "\n" + steps_text(main))
	await page(main, status())
	ok("stuck_nothing_known", line(main) == NOTHING, line(main))
	ok("stuck_nothing_known_steps", steps_text(main).contains(together) and steps_text(main).contains(last) and named(main, "stuck_go") == null
		and named(main, "stuck_story") == null and named(main, "stuck_saves") == null and named(main, "stuck_quit") != null and named(main, "stuck_report") != null
		and main.menu_box.find_children("stuck_step_*", "Label", true, false).size() == 2, steps_text(main))
	await page(main, status({"partner": false}))
	ok("stuck_partner_gone", line(main) == "Partner: disconnected", line(main))
	await page(main, status({"away": true}))
	ok("stuck_partner_away", line(main) == "Partner: away", line(main))
	await page(main, status({"quiet": true}))
	ok("stuck_partner_quiet", line(main) == "Partner: not responding", line(main))
	await page(main, status({"in_room": false, "partner": false, "reconnecting": true}))
	ok("stuck_connection_lost", line(main) == "This device lost the connection. Reconnecting by itself..." and not steps_text(main).contains(together), line(main) + steps_text(main))
	await page(main, status({"invite": {"out": false, "who": "Ana", "zone": "Route 103", "go": false}}))
	ok("stuck_invitation_in", line(main) == "Your partner is waiting for your answer." and button(main.menu_box, "Go") != null and button(main.menu_box, "Later") != null
		and steps_text(main).contains("Answer the invitation above."), line(main) + steps_text(main))
	await page(main, status({"invite": {"out": true, "who": "Ana"}}))
	ok("stuck_invitation_out", line(main) == "Waiting for Ana..." and button(main.menu_box, "Go") == null and steps_text(main).contains("hold B for a second"), line(main) + steps_text(main))
	await page(main, status({"invite": {"out": true, "who": "Ana", "text": "Waiting for Ana to accept..."}}))
	ok("stuck_story_moment_uses_the_client_words", line(main) == "Waiting for Ana to accept...", line(main))
	var asked := status({"host": false})
	asked.settings = {"guest": true, "shared": {}, "reqs": [], "mine": [{"id": 1, "k": "story_follow", "v": "ask"}]}
	await page(main, asked)
	ok("stuck_own_request_pending", line(main).begins_with("Pending: you asked for") and line(main).contains("Waiting for the host"), line(main))
	await page(main, status({"saves": {"host": false, "together": false, "auto": [], "slots": [false, false, false]}}))
	ok("stuck_no_saves_step_without_a_joint_save", named(main, "stuck_saves") == null)
	await drop_game(main)


func buttons() -> void:
	var main = await game()
	await page(main, status({"invite": {"out": false, "who": "Ana", "zone": "", "go": false}}))
	button(main.menu_box, "Go").pressed.emit()
	await process_frame
	ok("stuck_go_answers_the_invitation", core.lua.has("coop.client:invite_answer(true)") and main.menu_page == "stuck", str(core.lua))
	var st := status()
	st.settings.reqs = [{"id": 3, "k": "story_follow", "v": "ask"}]
	await page(main, st)
	ok("stuck_request_has_its_answers", button(main.menu_box, "Accept") != null and button(main.menu_box, "Reject") != null)
	button(main.menu_box, "Reject").pressed.emit()
	await process_frame
	ok("stuck_reject_answers_the_request", core.lua.has("coop.client:answer_request(3, false)"), str(core.lua))

	await page(main, status({"leash": {"n": 4, "far": true}}))
	var go := named(main, "stuck_go")
	ok("stuck_go_to_my_partner_offered", go != null and go.text == "Go to my partner")
	if go != null:
		go.pressed.emit()
		ok("stuck_go_to_my_partner_calls", core.lua.has("coop.go_partner()") and not main.menu.visible, str(core.lua))

	var ask := status()
	ask.settings.shared = {"story_follow": "ask"}
	await page(main, ask)
	var story := named(main, "stuck_story")
	ok("stuck_ask_first_step", story != null and steps_text(main).contains("Ask first"), steps_text(main))
	if story != null:
		core.lua.clear()
		story.pressed.emit()
		await settle_layout()
		var s = main.game_settings
		ok("stuck_ask_first_opens_the_setting", s != null and s.rows.has("story_follow") and s.rows["story_follow"].node.is_visible_in_tree(),
			"%s rows=%s vis=%s page=%s" % [s != null, s != null and s.rows.has("story_follow"), s != null and s.rows.has("story_follow") and s.rows["story_follow"].node.is_visible_in_tree(), "" if s == null else str(s.tabs.current_tab)])
		ok("stuck_ask_first_writes_nothing", core.lua.filter(func(c: String): return c.contains("set_rule") or c.contains("request_rule")).is_empty(), str(core.lua))
		main.panels_ctl._close_game_settings()

	var joint := {"host": true, "together": true, "auto": [], "slots": [{"id": "0a1b2c3d-3", "t": 1791634500, "zone": "Oldale Town", "both": true}, false, false], "solo": false}
	await page(main, status({"saves": joint}))
	var saves := named(main, "stuck_saves")
	ok("stuck_joint_save_step", saves != null and steps_text(main).contains("Both games go back"), steps_text(main))
	if saves != null:
		core.lua.clear()
		saves.pressed.emit()
		await settle_layout()
		ok("stuck_joint_save_opens_saves_and_loads_nothing", main.saves_screen != null and core.lua.filter(func(c: String): return c.contains("cp_load")).is_empty(), str(core.lua))
		main.panels_ctl._close_saves()

	await page(main, status())
	named(main, "stuck_quit").pressed.emit()
	await process_frame
	ok("stuck_quit_asks_first", not open_dialogs().is_empty())
	clear_dialogs()
	await process_frame
	var tell := named(main, "stuck_report")
	ok("stuck_report_button", tell != null and tell.text == "Tell us what happened")
	if tell != null:
		tell.pressed.emit()
		await settle_layout()
		ok("stuck_report_opens_the_report_and_sends_nothing", main.game_settings != null and dlg_named("report_send_dialog") != null)
	await drop_game(main)


# A pad moves by the engine's focus neighbours: from Back they must reach every button of the page
func arrows() -> void:
	var main = await game()
	var ask := status({"leash": {"n": 4, "far": true}, "invite": {"out": false, "who": "Ana", "zone": "", "go": false}})
	ask.settings.shared = {"story_follow": "ask"}
	ask["saves"] = {"host": true, "together": true, "auto": [], "slots": [false, false, false], "solo": false}
	root.content_scale_size = Vector2i(640, 360)
	await page(main, ask)
	await settle_layout()
	var all: Array = main.menu_box.find_children("*", "Button", true, false)
	var seen := {all[0]: true}
	var todo: Array = [all[0]]
	while not todo.is_empty():
		var c: Control = todo.pop_back()
		for side in [SIDE_TOP, SIDE_BOTTOM, SIDE_LEFT, SIDE_RIGHT]:
			var n := c.find_valid_focus_neighbor(side)
			if n != null and not seen.has(n):
				seen[n] = true
				todo.append(n)
	var lost := all.filter(func(b): return not seen.has(b)).map(func(b): return b.text)
	ok("stuck_arrows_reach_every_button", all.size() >= 8 and lost.is_empty(), "%d %s" % [all.size(), lost])
	await drop_game(main)


func alone_page() -> void:
	var main = await game()
	main.solo_quiet = true
	var st := status({"partner": false, "saves": {"host": true, "together": false, "can_solo": true, "auto": [], "slots": [false, false, false], "solo": false}})
	st.settings.shared = {"story_follow": "ask"}
	await page(main, st)
	ok("stuck_alone_title", button(main.menu_box, "Back") != null and find_all(main.menu_box, "Label", []).any(func(l): return l.text == "I am stuck"))
	ok("stuck_alone_line_and_steps", line(main) == NOTHING and named(main, "stuck_story") == null and named(main, "stuck_saves") != null
		and not steps_text(main).contains("Both") and main.menu_box.find_children("stuck_step_*", "Label", true, false).size() == 2, steps_text(main))
	await drop_game(main)


func fits() -> void:
	var cfg := ConfigFile.new()
	cfg.load(OS.get_environment("COOP_PORTAL_CFG"))
	cfg.set_value("ui", "text_scale", 130)
	cfg.save(OS.get_environment("COOP_PORTAL_CFG"))
	var ask := status({"leash": {"n": 4, "far": true}, "invite": {"out": false, "who": "Ana", "zone": "Route 103", "go": false}})
	ask.settings.shared = {"story_follow": "ask"}
	ask.settings.reqs = [{"id": 3, "k": "story_follow", "v": "auto"}]
	ask["saves"] = {"host": true, "together": true, "auto": [], "slots": [false, false, false], "solo": false}
	for units: Vector2 in [UIScale.logical_size(Vector2(720, 1600), 2.0), Vector2(640, 360)]:
		for code in ["de", "ru"]:
			Lang.set_code(code)
			var main = await game()
			Lang.set_code(code)
			root.content_scale_size = Vector2i((units * root.content_scale_factor).round())
			await page(main, ask)
			await settle_layout()
			var view: Vector2 = main.get_viewport_rect().size
			var cut := clipped(main.menu)
			var wide := too_wide(main.menu, view.x, view.x, view.x)
			var tag := "stuck_fits_%s_%dx%d" % [code, units.x, units.y]
			ok(tag, cut.is_empty() and wide.is_empty() and main.menu_box.size.x <= main.menu_scroll.size.x + 0.5 and UiPrefs.text_scale() == 130,
				"%s %s %s %s scale %d" % [cut, wide, main.menu_box.size, main.menu_scroll.size, UiPrefs.text_scale()])
			var r: Rect2 = main.menu.get_global_rect()
			ok(tag + "_panel_on_screen", r.position.x >= -0.5 and r.position.y >= -0.5 and r.end.x <= view.x + 0.5 and r.end.y <= view.y + 0.5, "%s in %s" % [r, view])
			await drop_game(main)
	Lang.set_code("en")
	cfg.set_value("ui", "text_scale", 100)
	cfg.save(OS.get_environment("COOP_PORTAL_CFG"))
