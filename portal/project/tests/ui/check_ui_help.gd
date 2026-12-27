# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "help" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): the Help
# page (help_page.gd): the topics, each named once, their order from the lobby and from a game, the focus, unfolding, Back / Esc / B, every
# button a step names exists with that text, nothing cut at the small and TV views in four languages, and the page freed on closing.
extends "res://tests/ui/ui_base.gd"


const BetaNotice := preload("res://beta_notice.gd")
const LobbyLayout := preload("res://lobby_layout.gd")
const Setup := preload("res://setup.gd")

const LOBBY_ORDER := ["friend", "not_found", "waits", "saves", "file", "controls", "rules", "about"]
const GAME_ORDER := ["waits", "friend", "not_found", "saves", "file", "controls", "rules", "about"]
const VIEWS := {"phone": Vector2(360, 800), "lying": Vector2(800, 360), "small": Vector2(640, 480), "tv": Vector2(960, 540)}
const KINDS := ["keyboard", "gamepad", "touch"]
# Each button a step names, and the screen that draws it with that very string
const NAMED := {"New game": "screens/lobby_screen.gd", "Together with a partner": "new_game.gd", "Create": "new_game.gd",
	"Start the game": "local/local_host.gd", "Join with a code": "screens/lobby_screen.gd", "Join": "local/local_pages.gd",
	"Join game": "local/local_pages.gd", "Look again": "local/local_pages.gd", "We are stuck": "screens/stuck_page.gd",
	"Go to my partner": "screens/game_menu.gd", "Requests from your partner": "screens/game_menu.gd", "Save files": "screens/rom_screen.gd",
	"More": "slot_screen.gd", "Get a save back": "slot_screen.gd", "Export this save (.sav)": "slot_screen.gd",
	"Import a save (.sav)...": "slot_screen.gd", "See the supported dumps": "notices.gd", "Back up my games": "beta_notice.gd"}

var keys: Dictionary


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	keys = load("res://main.gd").KEYS
	await order()
	await behaviour()
	await named()
	await fits()
	await from_main()
	await header_fits()
	await doors()
	finish_run()


func open_page(view: Vector2, in_game := false) -> Array:
	var pv := probe_view(view)
	var h = HelpPage.new()
	h.setup(KINDS, keys, in_game)
	pv[1].add_child(h)
	await settle_layout()
	return [pv[0], h]


func drop(pv: Array) -> void:
	pv[0].queue_free()
	await process_frame


func ids(h: Node) -> Array:
	return h.cards.map(func(c: Node) -> String: return String(c.name).trim_prefix("help_"))


func all_text(h: Node) -> String:
	var out := ""
	for l: Label in find_all(h, "Label", []):
		out += l.text + "\n"
	return out


func order() -> void:
	for in_game in [false, true]:
		var pv := await open_page(VIEWS.small, in_game)
		var h: Node = pv[1]
		var tag := "game" if in_game else "lobby"
		var want: Array = GAME_ORDER if in_game else LOBBY_ORDER
		ok(tag + "_topics_in_order", ids(h) == want, str(ids(h)))
		var said: Array = find_all(h, "Button", []).map(func(b: Button) -> String: return b.text)
		ok(tag + "_names_each_topic_once", said.size() == want.size() + 1 and said.all(func(t): return said.count(t) == 1), str(said)) # and Back
		await drop(pv)


func behaviour() -> void:
	var pv := await open_page(VIEWS.lying)
	var h: Control = pv[1]
	var vp: SubViewport = pv[0]
	var scroll: ScrollContainer = h.find_children("*", "ScrollContainer", true, false)[0]
	var focus := vp.gui_get_focus_owner()
	ok("opens_on_the_first_topic", focus != null and focus.name == "topic_friend", str(focus.name if focus != null else "none"))
	var over := (h.find_child("topic_friend", true, false) as Control).get_global_rect().position.y - scroll.get_global_rect().position.y
	ok("first_focus_ring_is_whole", over >= 5.0, "%.1f units over the first button" % over) # 5: the ring in high contrast
	var body := func(id: String) -> String:
		var t := ""
		for l: Label in find_all(h.find_child("help_" + id, true, false), "Label", []):
			if l.is_visible_in_tree():
				t += l.text + "\n"
		return t
	ok("topics_start_folded", LOBBY_ORDER.all(func(id): return body.call(id) == ""))
	var head: Button = h.find_child("topic_saves", true, false)
	head.pressed.emit()
	for i in 8:
		await process_frame
	ok("a_topic_opens_alone", body.call("saves") != "" and body.call("file") == "")
	ok("opened_topic_has_the_focus", vp.gui_get_focus_owner() == head)
	var top := head.get_global_rect().position.y - scroll.get_global_rect().position.y
	ok("opened_topic_scrolls_to_the_top", scroll.scroll_vertical > 0 and top >= -1.0 and top < 48.0, str(top))
	var first: Label = null
	for l: Label in find_all(h.find_child("help_saves", true, false), "Label", []):
		if first == null and l.focus_mode == Control.FOCUS_ALL:
			first = l
	ok("a_step_can_take_the_focus", first != null)
	head.pressed.emit()
	await settle_layout()
	ok("card_button_folds_it_again", body.call("saves") == "")
	var closed := [0]
	h.closed.connect(func(): closed[0] += 1)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	h._unhandled_key_input(esc)
	var b := InputEventJoypadButton.new()
	b.button_index = JOY_BUTTON_B
	b.pressed = true
	if not InputMap.action_has_event("ui_cancel", b): # the app adds the pad's B at start (gamepad.gd), this view has no app
		InputMap.action_add_event("ui_cancel", b)
	h._input(b)
	(h.find_child("help_back", true, false) as Button).pressed.emit()
	ok("esc_b_and_back_close", closed[0] == 3, str(closed[0]))
	await drop(pv)


func named() -> void:
	var pv := await open_page(VIEWS.small)
	var text := all_text(pv[1])
	ok("says_which_key_is_start", text.contains("Keyboard: Enter is START."))
	var phone: Array = HelpPage.topics(["touch"], keys, true).filter(func(t: Dictionary) -> bool: return t.id == "saves")
	ok("a_phone_names_no_key", not phone[0].items.any(func(i: Array) -> bool: return i[1].begins_with("Keyboard")))
	for name: String in NAMED:
		var source := FileAccess.get_file_as_string("res://" + NAMED[name])
		var said := name.trim_suffix("...")
		ok("names_" + said.to_snake_case(), text.contains(said) and source.contains("Lang.t(\"%s\")" % name), NAMED[name])
	ok("names_story_moments", text.contains("Story moments > Ask first"))
	ok("says_what_removing_the_app_deletes", text.contains(BetaNotice.body().get_slice("\n\n", 1)))
	ok("says_who_is_player_1", text.count("Player 1 is the one who starts the game") == 1)
	var Tutorial := load("res://tutorial.gd")
	var lost: Array = []
	for s: Dictionary in Tutorial.build_screens(KINDS, keys):
		for line: String in s.lines:
			if not text.contains(line):
				lost.append(line)
	ok("keeps_every_old_line", lost.is_empty(), str(lost))
	await drop(pv)


func fits() -> void:
	for code in ["en", "de", "ru", "pl"]:
		Lang.set_code(code)
		for v: String in VIEWS:
			var view: Vector2 = VIEWS[v]
			var pv := await open_page(view)
			var h: Node = pv[1]
			for id: String in LOBBY_ORDER:
				if h.has_method("toggle"):
					h.toggle(id)
			await settle_layout()
			var cut := clipped(h)
			var wide := too_wide(h, view.x, view.x, view.x)
			ok("fits_%s_%s" % [v, code], cut.is_empty() and wide.is_empty(), str(cut) + str(wide))
			await drop(pv)
	Lang.set_code("en")


# Through the app: from the lobby and from the Settings of a game, and nothing left behind after closing
func from_main() -> void:
	ChoiceDialog.reset()
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await settle_layout()
	main._show_tutorial()
	await settle_layout()
	ok("from_the_lobby_friend_is_first", ids(main.help_screen)[0] == "friend")
	main.help_screen.back()
	await settle_layout()
	var before := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var page: WeakRef
	for i in 3:
		main._show_tutorial()
		await settle_layout()
		page = weakref(main.help_screen)
		main.help_screen.back()
		await settle_layout()
	var after := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	ok("closing_gives_the_memory_back", page.get_ref() == null and after <= before, "%d -> %d" % [before, after])
	main.core = FakeCore.new()
	main.local_info = {}
	main._game_screen()
	await settle_layout()
	main.panels_ctl._open_game_settings()
	await settle_layout()
	main._show_tutorial(Callable(), main.game_settings)
	await settle_layout()
	ok("from_a_game_waiting_is_first", main.help_screen != null and ids(main.help_screen)[0] == "waits")
	if main.help_screen != null:
		main.help_screen.back()
	await settle_layout()
	main.panels_ctl._close_game_settings()
	await the_first_game_says_the_keys(main)
	main.queue_free()
	await process_frame


# The setup shows the keys; a friend who came in by an invitation never saw it, so their first game says them, once
func the_first_game_says_the_keys(main: Control) -> void:
	var c = main.panels_ctl
	main.cfg = ConfigFile.new()
	main.gamepad.devices.clear() # whatever is plugged into the machine that runs this: a controller has its own way to the menu
	main.touch = false
	ok("a_tv_is_told_nothing", not c.keys_due(true))
	main.touch = true
	ok("keys_due_without_the_setup", c.keys_due(false) and c.keys_due(true))
	main.touch_prefs.set_value("menu_double_tap", false)
	ok("no_double_tap_is_told_when_it_is_off", c.keys_due(false) and not c.keys_due(true))
	main.touch_prefs.set_value("menu_double_tap", true)
	Setup.mark(main.cfg, "done")
	ok("the_setup_has_said_them", not c.keys_due(false))
	Setup.mark(main.cfg, "skipped")
	main._dismiss_notice()
	main.menu.hide()
	c.keys_at = Time.get_ticks_msec() + 60000
	c._tick_notice()
	ok("the_keys_wait_for_the_start", main.notice.text == "")
	c.keys_at = 1
	main.notice.text = "x"
	main.notice_until = -1
	c._tick_notice()
	ok("the_keys_take_no_notices_place", main.notice.text == "x")
	main._dismiss_notice()
	var card: Control = UI.choice("a card", "", [{"text": "OK", "cancel": true}], {"owner": main})
	await process_frame
	c._tick_notice()
	ok("the_keys_wait_for_a_card", main.notice.text == "" and c.keys_due(false), main.notice.text)
	card.cancel()
	await process_frame
	await process_frame
	c._tick_notice()
	var said: String = main.notice.text
	ok("the_first_game_says_the_keys", said.contains("Enter is Start") and said.ends_with("Esc opens the menu.") and main.notice.visible, said)
	ok("long_enough_to_try_them", main.notice_until - Time.get_ticks_msec() > 12000)
	main._dismiss_notice()
	c.keys_at = 1
	c._tick_notice()
	ok("only_once", main.notice.text == "" and not c.keys_due(false))
	main.cfg = ConfigFile.new()
	c._tell_keys(true)
	ok("a_phone_says_how_the_menu_opens", main.notice.text == "Double tap on the game picture opens the menu.", main.notice.text)
	main._dismiss_notice()
	l_and_r_over_and_over_say_the_keys_again(main)


# A player who takes the A key (L) for the A button: L or R three times with no A says the keys once more, and never right after the first time
func l_and_r_over_and_over_say_the_keys_again(main: Control) -> void:
	var c = main.panels_ctl
	var press := func(button: String, at: int, blocked := false) -> void:
		c.watch_keys(0, blocked, at)
		c.watch_keys(Gamepad.BITS[button], blocked, at)
	c.keys_at = Time.get_ticks_msec() + 60000
	for i in 3:
		press.call("L", 100 * i)
	ok("no_reminder_before_the_first_time", main.notice.text == "" and not c.keys_again_said, main.notice.text)
	c.keys_at = 0
	c._show_notice("x")
	for i in 3:
		press.call("L", 1000 + 100 * i)
	ok("no_reminder_over_a_notice", main.notice.text == "x", main.notice.text)
	main._dismiss_notice()
	press.call("L", 2000)
	press.call("R", 2100)
	press.call("A", 2200)
	press.call("L", 2300)
	press.call("L", 2400)
	press.call("L", 2500, true)
	press.call("L", 2600)
	press.call("L", 2700)
	press.call("L", 2700 + c.LOOP_MS + 1)
	ok("an_a_press_a_question_or_time_start_over", main.notice.text == "", main.notice.text)
	press.call("L", 40000)
	press.call("R", 40100)
	press.call("L", 40200)
	ok("l_and_r_say_the_keys_again", main.notice.text.ends_with("Esc opens the menu.") and main.notice.visible, main.notice.text)
	main._dismiss_notice()
	for i in 3:
		press.call("L", 50000 + 100 * i)
	ok("the_reminder_comes_once", main.notice.text == "", main.notice.text)


# The lobby's title bar on a phone upright: the app's name whole in every language, and the Help button always named for the reader
func header_fits() -> void:
	for code in Lang.CODES:
		Lang.set_code(code)
		for width in [360.0, 412.0]:
			var pv := probe_view(Vector2(width, 800.0))
			var frame := MarginContainer.new()
			frame.set_anchors_preset(Control.PRESET_FULL_RECT)
			for side in ["left", "right"]:
				frame.add_theme_constant_override("margin_" + side, 20) # what the lobby's page leaves on a phone
			pv[1].add_child(frame)
			var help := UI.button(Lang.t("Help"), func(): pass, "ghost")
			var row := LobbyLayout.header(Lang.t("Tetherwalk"), "", UI.button(Lang.t("Settings"), func(): pass, "ghost"), help)
			frame.add_child(row)
			await settle_layout()
			var tag := "header_%s_%d" % [code, width]
			var cut := clipped(row)
			ok(tag + "_shows_the_whole_name", cut.is_empty() and row.size.x <= width - 40.0, "%s, %d wide" % [cut.values(), row.size.x])
			ok(tag + "_help_is_named", help.accessibility_name == Lang.t("Help") and help.text in [Lang.t("Help"), "?"], "%s / %s" % [help.text, help.accessibility_name])
			print("UI info %s help=%s" % [tag, help.text])
			pv[0].queue_free()
			await process_frame
	Lang.set_code("en")


# Every door to Help, pressed in the app: the right topic open and in view, and Back on the button that was used
func doors() -> void:
	ChoiceDialog.reset()
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await settle_layout()
	if main.setup_screen != null:
		main.setup_screen.finished.emit("skipped")
	ChoiceDialog.reset()
	await settle_layout()
	var lobby_help: Button = main.lobby.find_child("lobby_help", true, false)
	ok("lobby_has_a_help_button", lobby_help != null and lobby_help.is_visible_in_tree() and lobby_help.text == "Help")
	await door(main, "lobby", lobby_help, "", func(): return main.lobby.find_child("lobby_help", true, false))
	var junk := PackedByteArray()
	junk.resize(4096)
	for t in [["rom", "junk.gba", "D4"], ["patch", "junk.ips", "D8"], ["unreadable", "gone.gba", "D5"]]:
		var path: String = "user://" + t[1]
		if t[0] != "unreadable":
			FileAccess.open(path, FileAccess.WRITE).store_buffer(junk)
		if t[0] == "patch":
			main.roms_ctl._picked_patch(path)
		else:
			main.roms_ctl._picked_rom(path)
		await door(main, "refused_" + t[0], dlg_help(t[2]), "file", dlg_help.bind(t[2]))
		ChoiceDialog.reset()
		await settle_layout()
	main.roms_ctl.modified._problem("x")
	await door(main, "refused_modified", dlg_help("modified_problem"), "file", dlg_help.bind("modified_problem"))
	ChoiceDialog.reset()
	main.play_ctl._open_settings("About")
	await settle_layout()
	var about := func() -> Button:
		for b: Button in find_all(main, "Button", []):
			if b.text == "Help" and b.is_visible_in_tree() and b.name != "lobby_help":
				return b
		return null
	await door(main, "about", about.call(), "", about)
	ChoiceDialog.reset()
	main.queue_free()
	await process_frame
	# a file refused while the setup assistant is up: Back shows the assistant again, not the lobby under it
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await settle_layout()
	ChoiceDialog.reset()
	main._show_setup()
	await settle_layout()
	main.roms_ctl._picked_rom("user://junk.gba")
	await door(main, "refused_in_setup", dlg_help("D4"), "file", dlg_help.bind("D4"))
	ok("refused_in_setup_back_to_the_assistant", main.setup_screen != null and main.setup_screen.visible and not main.lobby.visible)
	ChoiceDialog.reset()
	main.setup_screen.finished.emit("skipped")
	ChoiceDialog.reset()
	await settle_layout()
	await friend_not_found(main)
	ChoiceDialog.reset()
	main.queue_free()
	await process_frame


# Joining, as the lobby opens it: a host that does not answer (the notice, then the waiting card behind it) and a code nobody has
func friend_not_found(main: Node) -> void:
	main.games_ctl._join_with_code()
	await settle_layout()
	var s: Control = main.join_screen
	ok("join_screen_is_there", s != null)
	if s == null:
		return
	s.ifaces_of = func() -> Array: return [] # no virtual network, whatever this computer has
	var card := func() -> Button: return s.find_child("wait_help", true, false)
	s._pair = {"server": "", "room": "", "key": "", "ssid": "", "password": "", "security": ""}
	s._look_host = {"host": "192.168.1.9", "port": 1, "room": "AB23", "key": ""}
	s.main_box.hide()
	s.wait_box.show()
	s._last_look = {"state": "waiting"}
	s._give_up()
	ok("no_help_while_the_partner_is_there", not card.call().visible)
	s._last_look = {"state": "unreachable"}
	s._give_up()
	await door(main, "no_answer", dlg_help("D29"), "not_found", dlg_help.bind("D29"))
	ChoiceDialog.reset()
	await settle_layout()
	ok("card_has_help_behind_the_notice", card.call().is_visible_in_tree())
	await door(main, "card", card.call(), "not_found", card)
	ok("a_new_wait_has_none", (func() -> bool:
		s._start_looking()
		return not card.call().visible).call())
	s._cancel_wait()
	s._code = "AB23"
	s.main_box.hide()
	s.wait_box.show()
	s._search_failed()
	await door(main, "code", card.call(), "not_found", card)
	# Continue looks for the last host by itself; nobody there leaves the same card
	s.continue_plan = {"partner": "ANA", "pair": "p1", "addr": "192.168.1.9:7777"}
	s._cont._begin_continue()
	ok("continue_looking_has_none", not card.call().visible)
	s._continue_failed()
	await door(main, "continue", card.call(), "not_found", card)
	s._cont._begin_continue()
	ok("continue_again_has_none", not card.call().visible)
	s.continuing = false
	s._stop_finding()


func dlg_help(id: String) -> Button:
	var d := ChoiceDialog.current()
	return d.find_child("help", true, false) if d != null and d.name == id else null


func door(main: Node, tag: String, button: Button, topic: String, again: Callable) -> void:
	await settle_layout()
	if button == null:
		ok(tag + "_door_is_there", false, "no button")
		return
	button.grab_focus()
	button.pressed.emit()
	for i in 10:
		await process_frame
	var h: Control = main.help_screen
	ok(tag + "_opens_help", h != null and h.is_visible_in_tree())
	if h == null:
		return
	if topic != "":
		var head: Button = h.find_child("topic_" + topic, true, false)
		var scroll: ScrollContainer = h.find_children("*", "ScrollContainer", true, false)[0]
		var top := head.get_global_rect().position.y - scroll.get_global_rect().position.y
		ok(tag + "_topic_open_focused_in_view", h.is_open(topic) and h.get_viewport().gui_get_focus_owner() == head and top >= -1.0 and top < 48.0, "%s %s" % [h.is_open(topic), top])
	h.back()
	for i in 10:
		await process_frame
	var used: Button = again.call()
	var focus: Control = main.get_viewport().gui_get_focus_owner()
	ok(tag + "_back_on_the_button_used", main.help_screen == null and used != null and focus == used, str(focus.name if focus != null else "none"))
