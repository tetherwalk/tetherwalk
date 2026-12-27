# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "panels_play" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): the
# panels over a running game as a player with a pad meets them: what Back closes, where the focus goes, what a new game starts with.
# Prints "UI name=ok|FAIL detail" and "UI done failed=N". COOP_PORTAL_CFG must point to a scratch cfg: the checks write settings.
extends "res://tests/ui/ui_base.gd"

const Saves := preload("res://saves_screen.gd")
const Watch := preload("res://watch_panel.gd")

const ENDED := {"who": "Ana", "state": "ended", "o": "won", "m": [{"b": 0, "n": "A", "l": 5, "h": 3, "x": 9}]}


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	await many_unlocks()
	await panels_over_panels()
	await focus_after_a_rebuild()
	await the_next_game()
	await notices_under_panels()
	await the_partner_leaves_with_a_question_up()
	await who_is_this()
	await the_saves_of_before()
	await a_question_over_the_settings()
	await the_full_watch_card_fits()
	finish_run()


func game() -> Node:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.core = FakeCore.new()
	main.touch = true
	main.ach_store = AchStore.new("user://check_panels_ach.json")
	main._game_screen()
	await process_frame
	return main


func gone(main: Node) -> void:
	main.core = null
	main.queue_free()
	await process_frame
	DirAccess.remove_absolute("user://check_panels_ach.json")


func unlocks(n: int) -> Dictionary:
	var ev: Array = []
	for i in n:
		ev.append({"id": AchCatalog.ids("em")[i], "n": i + 1, "as": 0, "seat": 1})
	var st := status_line(true, {})
	st["x"] = {"ach": {"seq": n, "fam": "em", "ev": ev}}
	return st


func many_unlocks() -> void:
	var main = await game()
	main._on_status(unlocks(3))
	ok("three_unlocks_are_told_one_by_one", main.notice.text == Lang.t("Achievement unlocked: %s") % AchCatalog.title(AchCatalog.ids("em")[2]), main.notice.text)
	await gone(main)
	main = await game()
	var core: FakeCore = main.core
	main.overlay_prefs.set_value("game_box", true) # the game's own box queues them: every one would be shown in turn
	core.lua.clear()
	main._on_status(unlocks(12))
	var boxes: Array = core.lua.filter(func(l): return l.begins_with("coop.box("))
	ok("many_unlocks_are_one_notice", boxes.size() == 1 and boxes[0].contains(Lang.t("Achievements unlocked: %d") % 12), str(boxes.size()) + " " + str(boxes.slice(0, 2)))
	ok("many_unlocks_are_all_stored", main.ach_store.count() == 12 and main.obs_ctl.last_ach.get("id") == main.ach_store.last_entry().id)
	main.overlay_prefs.set_value("game_box", false)
	await gone(main)


func saves_screens(main: Node) -> int:
	return main.game.get_children().filter(func(c): return c.get_script() == Saves and not c.is_queued_for_deletion()).size()


func panels_over_panels() -> void:
	var main = await game()
	main._open_saves()
	main._open_saves() # a failed load's dialog has a "Saves" button, with the Saves screen still up
	await process_frame
	ok("one_saves_screen_only", saves_screens(main) == 1, str(saves_screens(main)))
	main._toggle_menu()
	await process_frame
	ok("back_leaves_no_saves_screen", main.saves_screen == null and saves_screens(main) == 0, str(saves_screens(main)))

	main._open_game_settings()
	main._open_saves()
	await process_frame
	ok("saves_replace_the_settings", main.game_settings == null and main.saves_screen != null)
	main._close_saves()
	main.menu.hide()

	main._open_game_settings()
	await process_frame
	main._open_achievements() # Settings > My game > Open achievements
	await process_frame
	ok("pad_focus_screen_is_the_top_one", main.game_ctl._pad_screen() == main.ach_screen)
	main._toggle_menu() # Esc or Back
	await process_frame
	ok("esc_closes_the_achievements_over_the_settings", main.ach_screen == null and main.game_settings != null)
	main._open_achievements()
	await process_frame
	var page: Variant = main.game_settings.current_page()
	root.push_input(jb(0, ui_cancel_button()))
	await process_frame
	ok("b_closes_the_achievements_over_the_settings", main.ach_screen == null and main.game_settings != null and main.game_settings.current_page() == page, "%s %s" % [main.ach_screen, main.game_settings])
	ok("settings_read_the_pad_again", main.game_settings != null and main.game_settings.is_processing_input())
	await gone(main)


func focused() -> String:
	var f := root.gui_get_focus_owner()
	return "" if f == null else String(f.name)


func focus_after_a_rebuild() -> void:
	var main = await game()
	main._on_status(guide_status(false))
	main._open_guide()
	await settle_layout()
	var ball: Button = main.route_guide.find_child("Reveal i0", true, false)
	ball.grab_focus()
	ball.pressed.emit()
	await settle_layout()
	ok("guide_focus_moves_to_the_next_entry", focused() == "Reveal i1", focused())
	var far: Button = main.route_guide.find_child("Reveal old-129", true, false)
	far.grab_focus()
	await settle_layout()
	var scroll: ScrollContainer = main.route_guide.find_children("*", "ScrollContainer", true, false)[0]
	var at := scroll.scroll_vertical
	main.route_guide.refresh(guide_status(true)) # the status line changed while the page was up
	for i in 30:
		await process_frame
	ok("guide_keeps_focus_and_scroll_on_a_new_status", focused() == "Reveal old-129" and at > 0 and absi(scroll.scroll_vertical - at) < 80, "%s %d %d" % [focused(), at, scroll.scroll_vertical])
	main.panels_ctl._close_guide()

	main._open_achievements()
	await settle_layout()
	var row: Button = main.ach_screen.find_child("ach_" + AchCatalog.ids("em")[20], true, false)
	row.grab_focus()
	await settle_layout()
	scroll = main.ach_screen.find_children("*", "ScrollContainer", true, false)[0]
	at = scroll.scroll_vertical
	var name_before := focused()
	main._on_status(unlocks(1)) # an unlock builds the page again
	await settle_layout()
	for i in 30: # the page settles, then the scroll is put back
		await process_frame
	ok("achievements_keep_focus_and_scroll_on_an_unlock", focused() == name_before and at > 0 and absi(scroll.scroll_vertical - at) < 80, "%s %d %d" % [focused(), at, scroll.scroll_vertical])
	await gone(main)

	main = await game()
	var view := {"host": true, "together": true, "mine": "", "auto": [{"id": "a-1", "t": 100}, {"id": "a-2", "t": 90}, {"id": "a-3", "t": 80}], "slots": []}
	main._on_status(status_line(true, {}).merged({"saves": view}))
	main._open_saves()
	await settle_layout()
	var third: Button = load_buttons(main)[2]
	third.grab_focus()
	main.saves_screen.refresh(view.merged({"busy": false, "auto": view.auto + [{"id": "a-4", "t": 70}]}, true)) # a new autosave
	await settle_layout()
	ok("saves_keep_the_focus_on_a_new_view", load_buttons(main).find(root.gui_get_focus_owner()) == 2, focused())
	# the partner has another version of the app: the copies stay in the list, none loads, and the screen says why
	main.saves_screen.refresh(view.merged({"other": true, "auto": [{"id": "a-1", "t": 100, "both": false}]}, true))
	await settle_layout()
	ok("saves_other_version_lists_them", load_buttons(main).size() == 1 and load_buttons(main)[0].disabled)
	ok("saves_other_version_says_why", main.saves_screen.find_child("saves_other_version", true, false) != null)
	ok("saves_other_version_no_save", main.saves_screen.find_child("Save 1", true, false) == null or main.saves_screen.find_child("Save 1", true, false).is_queued_for_deletion())
	main.saves_screen.refresh(view.merged({"other": true, "auto": [], "slots": [false, false, false]}, true))
	await settle_layout()
	var none: Node = main.saves_screen.find_child("saves_empty", true, false)
	ok("saves_other_version_never_says_there_are_none", none == null or none.is_queued_for_deletion())
	await gone(main)


func load_buttons(main: Node) -> Array:
	return main.saves_screen.find_children("*", "Button", true, false).filter(func(b): return b.text == Lang.t("Load") and not b.is_queued_for_deletion())


func the_next_game() -> void:
	var secs: float = Watch.result_seconds
	Watch.result_seconds = 0.3
	var main = await game()
	main._on_status(status_line(true, {}).merged({"watch": ENDED}))
	ok("the_result_card_shows", main.watch_state.active and main.watch_overlay.visible)
	main.flow_ctl._quit_to_lobby() # left while the result still showed
	ok("quit_drops_the_watch_card", not main.watch_state.active)
	await create_timer(0.5).timeout
	main.core = FakeCore.new()
	main._game_screen()
	await process_frame
	main._on_status(status_line(true, {}).merged({"watch": ENDED}))
	await create_timer(0.8).timeout
	ok("the_next_result_card_closes_by_itself", not main.watch_state.active)
	Watch.result_seconds = secs
	main.flow_ctl._quit_to_lobby()
	await process_frame
	main._open_saves() # "Saves" on a dialog that was still up when the game ended
	ok("no_saves_screen_without_a_game", main.saves_screen == null)
	await gone(main)


func frames(n: int) -> void:
	for i in n:
		await process_frame


func notices_under_panels() -> void:
	for panel: String in ["_open_guide", "_open_game_settings", "_open_saves", "_open_achievements"]:
		var main = await game()
		main.overlay_prefs.set_value("game_box", false)
		main.call(panel)
		await frames(2)
		main._notice("Your partner lost the connection. The game waits for them.")
		main.notice_until = 1 # its time ran out while the panel was still up
		await frames(3)
		main._notice("Achievement unlocked: something")
		ok("a_notice%s_outlives_the_panel" % panel, main.notice.visible and main.notice.text.begins_with("Your partner lost"), main.notice.text)
		main.panels_ctl._close_guide()
		main.panels_ctl._close_game_settings()
		main.panels_ctl._close_saves()
		main.panels_ctl._close_achievements()
		await frames(2)
		ok("the_held_notice%s_shows_after_closing" % panel, main.notice.visible and main.notice.text.begins_with("Your partner lost"), main.notice.text)
		main.panels_ctl._dismiss_notice()
		ok("then_the_next_one%s" % panel, main.notice.visible and main.notice.text.begins_with("Achievement"), main.notice.text)
		main.panels_ctl._dismiss_notice()
		ok("then_none%s" % panel, not main.notice.visible, main.notice.text)
		await gone(main)


func load_questions() -> int:
	return ChoiceDialog.pending().filter(func(d): return str(d.opts.get("name", "")) == "D22").size()


func the_partner_leaves_with_a_question_up() -> void:
	ChoiceDialog.reset()
	var main = await game()
	main.overlay_prefs.set_value("game_box", false)
	var st := status_line(true, {}).merged({"saves": {"host": true, "together": true, "req": {"id": "a-1", "label": "slot:1"}, "auto": [], "slots": []}})
	main._on_status(st)
	await frames(2)
	ok("the_load_question_shows", load_questions() == 1, str(load_questions()))
	main._on_status(st.merged({"partner": false}, true)) # the client keeps the request after the partner went
	await frames(2)
	ok("the_load_question_leaves_with_the_partner", load_questions() == 0 and not main.saves_view.has("req"), str(load_questions()))
	main._on_status(st)
	await frames(2)
	ok("the_load_question_is_asked_again_when_they_are_back", load_questions() == 1, str(load_questions()))
	ChoiceDialog.reset()
	await gone(main)


func who_is_this() -> void:
	ChoiceDialog.reset()
	var main = await game()
	main.overlay_prefs.set_value("game_box", false)
	var up := func() -> Array: return ChoiceDialog.pending().filter(func(d): return str(d.opts.get("name", "")) == "D57")
	var sv := {"host": true, "together": false, "who": {"p": "aaaaaaaa", "name": "Ana", "seat": 1}, "auto": [], "slots": []}
	var st := status_line(true, {}).merged({"saves": sv})
	main._on_status(st)
	await frames(2)
	ok("who_asked", up.call().size() == 1 and button(up.call()[0], "Yes, it is them") != null, str(up.call().size()))
	ok("who_named", root.find_children("*", "Label", true, false).any(func(l): return l.text == "Is this Ana?"))
	ChoiceDialog.back()
	await frames(2)
	main._on_status(st)
	await frames(2)
	ok("who_asked_once", up.call().is_empty() and main.saves_view.has("who") and main.menu_ctl._requests_count() == 1)
	main.menu_ctl._toggle_menu()
	main.menu_ctl._open_requests_page()
	await frames(2)
	var row: Array = main.find_children("WhoRow", "", true, false)
	ok("who_waits_in_the_menu", row.size() == 1 and row[0].get_child_count() == 2, str(row.size()))
	if row.size() == 1:
		row[0].get_child(1).pressed.emit()
	await frames(2)
	# a No is asked once more, with what it costs; "Back" there leaves the question as it was
	var sure := func() -> Array: return ChoiceDialog.pending().filter(func(d): return str(d.opts.get("name", "")) == "D58")
	ok("no_is_asked_once_more", sure.call().size() == 1 and main.saves_view.has("who") and not main.core.lua.has("coop.cp_who(false)"), str(main.core.lua))
	ok("no_starts_on_back", root.gui_get_focus_owner() == button(sure.call()[0], "Back"), str(root.gui_get_focus_owner()))
	button(sure.call()[0], "Back").pressed.emit()
	await frames(2)
	ok("the_question_comes_back", sure.call().is_empty() and up.call().size() == 1 and not main.core.lua.has("coop.cp_who(false)"))
	button(up.call()[0], "No, somebody else").pressed.emit()
	await frames(2)
	button(sure.call()[0], "Start new saves").pressed.emit()
	await frames(2)
	ok("no_after_it_is_a_no", main.core.lua.count("coop.cp_who(false)") == 1 and sure.call().is_empty(), str(main.core.lua))
	ok("who_answered", not main.saves_view.has("who") and main.menu_ctl._requests_count() == 0 and main.find_children("WhoRow", "", true, false).filter(func(r): return not r.is_queued_for_deletion()).is_empty())
	main._on_status(status_line(true, {}).merged({"saves": sv.merged({"who": {"p": "aaaaaaaa", "name": "", "seat": 2}}, true)}))
	await frames(2)
	ok("who_asked_again_for_another", up.call().size() == 1)
	button(up.call()[0], "No, somebody else").pressed.emit()
	await frames(2)
	ok("no_waits_for_its_word", sure.call().size() == 1)
	sv.erase("who")
	main._on_status(status_line(true, {}).merged({"saves": sv}))
	await frames(2)
	ok("who_goes_with_its_question", up.call().is_empty() and sure.call().is_empty())
	# the forms: the other device could not show the proof; the way back, whose No costs nothing
	main._on_status(status_line(true, {}).merged({"saves": sv.merged({"who": {"p": "aaaaaaaa", "name": "Ana", "seat": 1, "risk": true}}, true)}))
	await frames(2)
	ok("who_warns_of_the_proof", dlg_text(dlg_named("D57")).contains("could not show the proof") and dlg_text(dlg_named("D57")).contains("voice or chat"), dlg_text(dlg_named("D57")))
	main._on_status(status_line(true, {}).merged({"saves": sv.merged({"who": {"p": "aaaaaaaa", "name": "Ana", "seat": 1, "back": true}}, true)}))
	await frames(2)
	ok("back_is_another_question", up.call().size() == 1 and dlg_text(dlg_named("D57")).contains("older saves with Ana") and not dlg_text(dlg_named("D57")).contains("could not show"), dlg_text(dlg_named("D57")))
	button(up.call()[0], "No, stay here").pressed.emit()
	await frames(2)
	ok("back_no_costs_nothing", sure.call().is_empty() and main.core.lua.count("coop.cp_who(false)") == 2 and not main.saves_view.has("who"))
	# the game numbers its questions: the same player asked about again is a new one, and the answer names the one on screen
	for q in [7, 8]:
		main._on_status(status_line(true, {}).merged({"saves": sv.merged({"who": {"p": "aaaaaaaa", "name": "Ana", "seat": 1, "q": q}}, true)}))
		await frames(2)
	ok("who_next_question_is_asked_anew", up.call().size() == 1, str(up.call().size()))
	button(up.call()[0], "Yes, it is them").pressed.emit()
	await frames(2)
	ok("who_answer_names_its_question", main.core.lua.has("coop.cp_who(true, 8)") and not main.core.lua.has("coop.cp_who(true, 7)"), str(main.core.lua))
	main._on_status(status_line(true, {}).merged({"saves": sv}))
	# "Block" before the answer takes nothing from the friend whose place is claimed
	main.tracked_room = "R"
	main.friends.remember(main.server_text, "R", "d1")
	main.friends.list[0].name = "Ana"
	main.friends.list[0]["pair"] = "aaaaaaaa"
	main.saves_view = {"who": {"p": "aaaaaaaa", "name": "Ana", "seat": 1}}
	main.flow_ctl._block_partner("R", 1, "Player 2")
	ok("who_blocked_by_a_host", main.friends.blocked.size() == 1 and main.friends.list[0].name == "Ana" and main.friends.list[0].get("pair") == "aaaaaaaa" and not main.friends.list[0].has("gone"), str(main.friends.list))
	main.saves_view = {"who": {"p": "aaaaaaaa", "name": "Ana", "seat": 0}}
	main.flow_ctl._leave_blocked("Player 1")
	ok("who_blocked_by_a_guest", main.friends.blocked.size() == 2 and not main.friends.blocked[0].has("pair") and main.friends.list.size() >= 1 and main.friends.list[0].name == "Ana", "%s %s" % [main.friends.blocked, main.friends.list])
	ChoiceDialog.reset()
	await gone(main)


# The saves of before (docs/protocol.md "The way back"): on the Saves screen, also where there is nothing else; a word first, then the partner
func the_saves_of_before() -> void:
	ChoiceDialog.reset()
	var main = await game()
	var older := [{"p": "aaaaaaaa", "name": "Ana", "t": 1791636740, "zone": "Route 101"}]
	for lists: Array in [[], [{"id": "bbbbbbbb-1", "t": 1791636750, "zone": "Route 102", "both": true}]]:
		main.core.lua.clear()
		var sv := {"host": true, "together": true, "auto": lists, "slots": [false, false, false], "backs": older}
		main._on_status(status_line(true, {}).merged({"saves": sv}))
		main._open_saves()
		await frames(2)
		var b: Button = main.saves_screen.find_child("Back aaaaaaaa", true, false)
		ok("before_offered", b != null and not b.disabled and main.saves_screen.find_children("*", "Label", true, false).any(func(l): return l.text.begins_with("With Ana · ")))
		b.pressed.emit()
		await frames(2)
		ok("before_says_what_it_is", dlg_named("back_ask") != null and dlg_text(dlg_named("back_ask")).contains("Your partner is asked too.") and not main.core.lua.has("coop.cp_back(\"aaaaaaaa\")"), dlg_text(dlg_named("back_ask")))
		button(dlg_named("back_ask"), "Ask your partner").pressed.emit()
		await frames(2)
		ok("before_asks", main.core.lua.has('coop.cp_back("aaaaaaaa")'), str(main.core.lua))
		main._on_status(status_line(true, {}).merged({"saves": sv.merged({"together": false, "back": "asked", "backs": older}, true)}))
		await frames(2)
		b = main.saves_screen.find_children("Back aaaaaaaa", "Button", true, false).filter(func(x): return not x.is_queued_for_deletion())[0]
		ok("before_waits", main.saves_screen.find_child("saves_back_waits", true, false) != null and b.disabled)
		main._close_saves()
		await frames(2)
	# a "Local screen" list, before any game, has no partner to ask
	var s := SavesScreen.new()
	root.add_child(s)
	s.setup({"auto": [], "slots": [], "backs": older}, true)
	ok("before_not_without_a_partner", s.find_child("Back aaaaaaaa", true, false) == null)
	s.queue_free()
	await gone(main)


func a_question_over_the_settings() -> void:
	ChoiceDialog.reset()
	for scope: String in ["game", "lobby"]:
		var main = await game()
		if scope == "lobby":
			main.flow_ctl._quit_to_lobby()
			await frames(2)
			main._open_settings("controller")
		else:
			main._open_game_settings()
			main.game_settings.show_page("controller")
		await settle_layout()
		var found: Array = main.find_children("*", "Control", true, false).filter(func(c): return c.get_script() == SettingsScreen and not c.is_queued_for_deletion())
		var page: Variant = found[0].current_page()
		UI.choice("Title", "Body", [{"text": "No", "cancel": true}], {"name": "Probe", "owner": main})
		await frames(3)
		root.push_input(jb(0, JOY_BUTTON_RIGHT_SHOULDER))
		await frames(2)
		ok("%s_shoulder_turns_no_page_under_a_question" % scope, is_instance_valid(found[0]) and found[0].current_page() == page, str(page))
		root.push_input(jb(0, ui_cancel_button()))
		await frames(3)
		ok("%s_b_answers_the_question_not_the_settings" % scope, ChoiceDialog.current() == null and is_instance_valid(found[0]) and not found[0].is_queued_for_deletion() and found[0].current_page() == page, "%s %s" % [ChoiceDialog.current(), page])
		ChoiceDialog.reset()
		await gone(main)


const BUSY := {"who": "Maximiliano", "state": "ended", "o": "won", "m": [{"b": 0, "n": "Gardevoir", "l": 55, "h": 30, "x": 190, "t": "tox"}, {"b": 1, "n": "Salamence", "l": 58, "h": 3, "x": 210, "t": "par"}]}


# The whole card on a phone upright, sideways and on a small one, in the longer languages: both buttons in the view
func the_full_watch_card_fits() -> void:
	var size_before := root.content_scale_size
	var aspect_before := root.content_scale_aspect
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_IGNORE # the view is the size asked for, not the headless window's shape
	var lang_before := Lang.code
	for units: Vector2 in [Vector2(720, 1600), Vector2(1280, 720), Vector2(640, 360), Vector2(360, 640)]:
		for lang: String in ["de", "ru", "es", "fr"]:
			Lang.set_code(lang)
			var main = await game()
			root.content_scale_size = Vector2i((units * root.content_scale_factor).round())
			main._on_status(status_line(true, {}).merged({"watch": BUSY}))
			main.watch_state.lines = ["Gardevoir used Psychic! It's super effective!", "The opposing Salamence fainted, and the battle is over."]
			main.menu_ctl._watch_toggle()
			await settle_layout()
			var view := Rect2(Vector2.ZERO, main.get_viewport_rect().size).grow(0.5)
			var bad: Array = []
			for n: String in ["watch_close", "watch_smaller", "watch_card"]:
				var found: Array = main.watch_overlay.find_children(n, "", true, false)
				if found.is_empty() or not view.encloses(found[0].get_global_rect()):
					bad.append("%s %s" % [n, "missing" if found.is_empty() else str(found[0].get_global_rect())])
			ok("watch_card_fits_%dx%d_%s" % [units.x, units.y, lang], bad.is_empty(), "%s view %s" % [bad, view.size])
			await gone(main)
	root.content_scale_size = size_before
	root.content_scale_aspect = aspect_before
	Lang.set_code(lang_before)
