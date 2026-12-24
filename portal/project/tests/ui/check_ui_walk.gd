# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "walk" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): a person
# who presses anything. main.tscn is opened and random visible buttons are clicked (also Esc, Back, the arrows and Enter), short texts are
# typed, notices closed, the view turned, the plugin and the status line answer, and after every step the invariants must hold:
#   - no SCRIPT ERROR;
#   - never two notices of the same name, and none appearing while nothing is pressed;
#   - a keyboard or a gamepad always has a focused control, and keeps it while nothing is pressed;
#   - an enabled button is on screen (not in a running game with its menu closed);
#   - Back, at most 12 times, comes back to the lobby or the setup assistant (in a game: to the game);
#   - the lobby does not keep growing in nodes.
# Seeded: a failure prints the seed and the last presses. Replay with WALK_SEED=<n> (and WALK_STEPS=<n>); WALK_SEEDS=<n> walks n seeds.
extends "res://tests/ui/ui_base.gd"

const STEPS := 25
const LONG_STEPS := 60
const SEEDS := 6
const DEFAULT_BUDGET_MS := 7000 # the default run stops starting new seeds after this; a long walk (WALK_SEEDS) has no budget
const BACK_TRIES := 12
const IDLE_FRAMES := 30
const NODE_MARGIN := 40
const VIEWS := [Vector2i(360, 800), Vector2i(800, 360), Vector2i(1280, 720)]
const TEXTS := ["", "AB23", "ZZZZ", "192.168.1.9", "127.0.0.1:1", "Player", "a b\"<>%s", "0000000000000000000000000000000000000000"]

# What leaves the app or touches the world, by the button's node name or its English text. As a second net PATH is emptied (no browser,
# file manager or second copy of the program can start), the shell_open seams are stubbed and file dialogs are cancelled at once.
const NEVER := {
	"quit": "ends the process, and the check with it",
	"exit": "ends the process",
	"another window": "starts a second copy of the program",
	"two players": "starts the two-seat shell, which quits the tree when closed",
	"update": "asks a server and downloads the new version",
	"download": "downloads from the network",
	"send": "sends a report outside",
	"share": "hands a file to another program",
	"open the folder": "opens the system's file manager",
	"full list": "opens a web page",
}
# Only skipped while another program holds the relay's port
const HOSTS := {"create": 1, "start the game": 1, "host": 1}


class Errors extends Logger:
	var found: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _notify: bool, type: int, backtraces: Array) -> void:
		if type != ERROR_TYPE_SCRIPT:
			return
		var where := "%s:%d %s" % [file, line, function]
		for t in backtraces:
			if t.get_frame_count() > 0:
				where = "%s:%d %s" % [t.get_frame_file(0), t.get_frame_line(0), t.get_frame_function(0)]
		found.append("SCRIPT ERROR %s %s (%s)" % [code, rationale, where])


var errors := Errors.new()
var rng := RandomNumberGenerator.new()
var trail: Array[String] = []
var main: Node = null
var plugin: FakePlugin = null
var in_game := false
var port_free := true
var fault := ""
var seen_faults := {}


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	OS.add_logger(errors)
	stay_inside()
	var one := OS.get_environment("WALK_SEED")
	var steps := int(OS.get_environment("WALK_STEPS")) if OS.get_environment("WALK_STEPS") != "" else 0
	var many := OS.get_environment("WALK_SEEDS")
	if steps == 0:
		steps = LONG_STEPS if many != "" else STEPS
	var seeds: Array = []
	if one != "":
		seeds = [int(one)]
	else:
		for i in (int(many) if many != "" else SEEDS):
			seeds.append(i + 1)
	await join_wait_is_said_once()
	await file_dialogs_do_not_pile_up()
	var began := Time.get_ticks_msec()
	var walked := 0
	for s: int in seeds:
		if one == "" and many == "" and Time.get_ticks_msec() - began > DEFAULT_BUDGET_MS:
			break
		var at := Time.get_ticks_msec()
		await walk(s, steps)
		walked += 1
		print("UI walk seed %d: %d ms %s" % [s, Time.get_ticks_msec() - at, fault])
	print("UI walk_seeds=ok %d of %d seeds, %d ms" % [walked, seeds.size(), Time.get_ticks_msec() - began])
	OS.remove_logger(errors)
	leave_outside()
	finish_run()


func stay_inside() -> void:
	OS.set_environment("PATH", ProjectSettings.globalize_path("user://walk_no_programs"))
	var ReportLink: GDScript = load("res://report_link.gd")
	ReportLink.shell_open = func(_u: String) -> int: return OK
	var server := TCPServer.new()
	port_free = server.listen(Portal.LOCAL_PORT) == OK
	server.stop()


# The stubs are static: a lambda left in one crashes the engine when it quits
func leave_outside() -> void:
	load("res://report_link.gd").shell_open = Callable()
	load("res://two_players.gd").opener = Callable()
	Seats.opener = Callable()


# The fault this check was written for, reached without luck: the host never answers, the wait runs out, one notice and no more
func join_wait_is_said_once() -> void:
	await open_app(false, false)
	main.games_ctl._join_with_code()
	await frames(3)
	var s: Control = main.join_screen
	if s == null:
		ok("walk_join_screen_opens", false)
		return
	tame()
	s._pair = {"server": "127.0.0.1:1", "room": "AB23", "key": "", "ssid": "", "password": "", "security": ""}
	s._look_host = {"host": "127.0.0.1", "port": 1, "room": "AB23", "key": ""}
	s.main_box.hide()
	s.wait_box.show()
	s._start_looking()
	await wait_ms(900)
	var notices := ChoiceDialog.pending().size()
	ok("walk_join_wait_gives_up_once", notices <= 1, "%d notices after the wait ran out" % notices)
	await close_app()


# Found by the walk: a file dialog closed without a file stayed in the tree, one more at every press of "Add a ROM..."
func file_dialogs_do_not_pile_up() -> void:
	await open_app(false, false)
	for i in 3:
		for open: Callable in [main.roms_ctl._browse, main.roms_ctl._browse_patch, func(): UI.native_save(main, "a.sav", func(_p: String): pass)]:
			open.call()
			await frames(2)
			for d: Node in find_all(main, "FileDialog", []):
				d.canceled.emit()
				d.hide()
			await frames(2)
	var left := find_all(main, "FileDialog", []).size()
	ok("walk_closed_file_dialogs_do_not_pile_up", left == 1, "%d in the tree after nine" % left)
	await close_app()


# Every node but the file dialogs: the last closed one stays until the next is opened (ui.gd), its own check is above
func app_nodes() -> int:
	var n := get_node_count()
	for d: Node in find_all(root, "FileDialog", []):
		n -= d.find_children("*", "", true, false).size() + 1
	return n


func open_app(android: bool, setup: bool) -> void:
	ChoiceDialog.reset()
	wipe_tree("user://check_ui_roms")
	main = load("res://main.tscn").instantiate()
	plugin = null
	if android:
		plugin = FakePlugin.new()
		main.hotspot = plugin
	root.add_child(main)
	await settle_layout()
	Seats.opener = func(_n = 0) -> String: return "failed"
	load("res://two_players.gd").opener = func(_a = null) -> String: return "failed"
	if main.obs_ctl != null:
		main.obs_ctl.shell_open = func(_p: String) -> int: return OK
	if not setup and main.setup_screen != null:
		main.setup_screen.finished.emit("skipped")
	ChoiceDialog.reset()
	await settle_layout()


func close_app() -> void:
	ChoiceDialog.reset()
	main.queue_free()
	main = null
	await process_frame
	await process_frame


func walk(s: int, steps: int) -> void:
	rng.seed = s
	trail = []
	fault = ""
	errors.found.clear()
	var kind := s % 4 # 0 the lobby, 1 Android (the plugin), 2 a running game, 3 a first launch with the assistant
	root.content_scale_size = VIEWS[s % VIEWS.size()]
	root.size = VIEWS[s % VIEWS.size()]
	await open_app(kind == 1, kind == 3)
	in_game = false
	if kind == 2:
		await start_game()
	await back_home()
	await check("start")
	var nodes_before := app_nodes() if not in_game else 0
	for i in steps:
		if fault != "":
			break
		await step()
		await check("step %d" % i)
		if fault == "" and i % 20 == 19:
			await back_home()
	if fault == "":
		await back_home()
		await check("end")
		if nodes_before > 0 and fault == "" and main.core == null:
			var now := app_nodes()
			if now > nodes_before + NODE_MARGIN:
				fail("the lobby grew from %d to %d nodes" % [nodes_before, now])
	if fault != "":
		var key := fault.get_slice(" (", 0)
		if not seen_faults.has(key):
			seen_faults[key] = true
			ok("walk_seed_%d" % s, false, "%s | WALK_SEED=%d | %s" % [fault, s, " > ".join(trail.slice(-15))])
		else:
			ok("walk_seed_%d" % s, false, "repeats %s" % key)
	await close_app()


func start_game() -> void:
	main.core = FakeCore.new()
	main.touch = rng.randi() % 2 == 0
	main._game_screen()
	await process_frame
	main._on_status(status_line(rng.randi() % 2 == 0, {}))
	in_game = true
	await frames(3)


# ---- one step -------------------------------------------------------------------------------------------------------------------

func step() -> void:
	tame()
	var roll := rng.randi_range(0, 99)
	if roll < 62:
		var list := pressable()
		if list.is_empty():
			await key(KEY_DOWN)
		else:
			await click(list[rng.randi() % list.size()])
	elif roll < 68:
		await key(KEY_ESCAPE)
	elif roll < 71:
		trail.append("Back")
		if not at_home():
			main._back(true)
		await frames(3)
	elif roll < 79:
		await key([KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_TAB][rng.randi() % 5])
	elif roll < 84:
		await key(KEY_ENTER)
	elif roll < 90:
		await type_something()
	elif roll < 93:
		var v: Vector2i = VIEWS[rng.randi() % VIEWS.size()]
		trail.append("view %dx%d" % [v.x, v.y])
		root.content_scale_size = v
		root.size = v
		await frames(3)
	elif roll < 97:
		trail.append("wait")
		await wait_ms(350)
	else:
		await world_event()
	tame()
	close_file_dialogs()
	await frames(2)


# The join page is pointed at nothing: no broadcast on the real network, and its waits run out within the walk
func tame() -> void:
	var s: Variant = main.get("join_screen")
	if is_instance_valid(s):
		s.find_port = 0
		s.reach_timeout_ms = 100
		s.wait_limit_s = 0.3
		s.poll_s = 0.05
		s.ifaces_of = func() -> Array: return []


func world_event() -> void:
	if plugin != null:
		var which := rng.randi() % 6
		trail.append("plugin %d" % which)
		match which:
			0: plugin.started.emit("AndroidShare_1", "not-a-secret")
			1: plugin.failed.emit("no_permission")
			2: plugin.stopped.emit()
			3: plugin.scanned.emit(TEXTS[rng.randi() % TEXTS.size()])
			4: plugin.wifi_joined.emit("192.168.49.1")
			5: plugin.wifi_failed.emit("timeout")
	elif in_game and main.core != null:
		trail.append("status")
		main._on_status(status_line(rng.randi() % 2 == 0, {}))
	await frames(3)


func pressable() -> Array:
	var out: Array = []
	for b: BaseButton in all_buttons(root, []):
		if not b.is_visible_in_tree() or b.disabled or skipped(b):
			continue
		out.append(b)
	var d := ChoiceDialog.current()
	if d != null and rng.randi() % 4 != 0:
		var inside := out.filter(func(b): return d.is_ancestor_of(b))
		if not inside.is_empty():
			return inside
	return out


func all_buttons(n: Node, out: Array) -> Array:
	if n is BaseButton:
		out.append(n)
	for c in n.get_children():
		if not (c is Window and not (c as Window).visible):
			all_buttons(c, out)
	return out


func skipped(b: BaseButton) -> bool:
	var words := str(b.name).to_lower().replace("_", " ")
	if b is Button:
		words += " | " + (b as Button).text.to_lower()
	for w: String in NEVER:
		if words.contains(w):
			return true
	if not port_free and b is Button and HOSTS.has((b as Button).text.to_lower()):
		return true
	return false


func describe(c: Control) -> String:
	var t := str(c.get("text")) if c.get("text") != null else ""
	return "%s \"%s\"" % [c.name, t.left(30)] if t != "" else str(c.name)


# A click where the button is, so what lies over it gets the click as it would from a person
func click(c: Control) -> void:
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(c)
		p = p.get_parent()
	await process_frame
	if not is_instance_valid(c) or not c.is_inside_tree():
		return
	trail.append(describe(c))
	var vp := c.get_viewport()
	var at := c.get_global_rect().get_center()
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.position = at
		ev.global_position = at
		vp.push_input(ev, true)
		await process_frame


func key(code: Key, note := true) -> void:
	if note:
		trail.append(OS.get_keycode_string(code))
	var focus := root.gui_get_focus_owner()
	if code == KEY_ENTER and focus is BaseButton and skipped(focus):
		return
	for pressed in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = code
		ev.physical_keycode = code
		ev.pressed = pressed
		root.push_input(ev)
		await process_frame


func type_something() -> void:
	var fields := find_all(root, "LineEdit", []).filter(func(e): return e.is_visible_in_tree() and e.editable)
	if fields.is_empty():
		return
	var e: LineEdit = fields[rng.randi() % fields.size()]
	var t: String = TEXTS[rng.randi() % TEXTS.size()]
	await click(e)
	if not is_instance_valid(e) or not e.is_inside_tree():
		return
	trail.append("type \"%s\"" % t.left(20))
	e.clear()
	e.insert_text_at_caret(t)
	if rng.randi() % 3 == 0:
		e.text_submitted.emit(e.text)
	await frames(2)


func close_file_dialogs() -> void:
	for d: Node in find_all(root, "FileDialog", []):
		if (d as Window).visible:
			trail.append("(cancel file dialog)")
			d.canceled.emit()
			(d as Window).hide()


func frames(n: int) -> void:
	for i in n:
		await process_frame


func wait_ms(ms: int) -> void:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		await process_frame


# ---- the invariants -------------------------------------------------------------------------------------------------------------

func fail(what: String) -> void:
	if fault == "":
		fault = what


func playing() -> bool:
	return in_game and main.core != null and not main.menu.visible and main.game_settings == null and main.saves_screen == null \
		and main.ach_screen == null and main.route_guide == null and main.shortcuts_page == null and main.screens.is_empty()


func at_home() -> bool:
	if ChoiceDialog.current() != null:
		return false
	if main.setup_screen != null and main.setup_screen.visible:
		return true
	if in_game and main.core != null:
		return playing()
	return main.core == null and main.lobby != null and main.lobby.visible and main.screens.is_empty()


func back_home() -> void:
	for i in BACK_TRIES:
		tame()
		close_file_dialogs()
		if at_home():
			return
		trail.append("Back")
		main._back(true)
		await frames(4)
	if not at_home():
		var d := ChoiceDialog.current()
		var top: Variant = main.screens.top().get("screen")
		fail("Back %d times does not reach the lobby (%s)" % [BACK_TRIES, d.name if d != null else str(top)])


func notice_names() -> Array:
	return ChoiceDialog.pending().map(func(d): return str(d.name) + "|" + str(d.title_text))


func focus_ok() -> bool:
	var f := root.gui_get_focus_owner()
	return f != null and f.is_visible_in_tree()


func check(at: String) -> void:
	if not errors.found.is_empty():
		fail(errors.found[0])
		return
	var names := notice_names()
	for n in names:
		if names.count(n) > 1:
			fail("two notices of %s (%d waiting)" % [n, names.size()])
			return
	if not playing():
		if not pressable_exists():
			fail("no enabled button on screen (%s)" % at)
			return
		if not focus_ok():
			await key(KEY_DOWN, false) # what a keyboard player does first
			await frames(3)
			if not focus_ok() and not playing():
				fail("no visible control has the focus, even after an arrow key (%s)" % at)
				return
	names = notice_names()
	await frames(IDLE_FRAMES)
	if not errors.found.is_empty():
		fail(errors.found[0])
		return
	var later := notice_names()
	# one more may arrive by itself (a wait running out); a second one, or the same again, may not
	if later.size() > names.size() + 1:
		fail("notices pile up while nothing is pressed: %s" % str(later))
		return
	for n in later:
		if later.count(n) > 1:
			fail("two notices of %s while nothing is pressed" % n)
			return
	if not playing() and not focus_ok():
		await frames(IDLE_FRAMES) # a screen changing by itself has one more moment to focus
		if not focus_ok():
			fail("the focus is lost while nothing is pressed (%s)" % at)


func pressable_exists() -> bool:
	return all_buttons(root, []).any(func(b): return b.is_visible_in_tree() and not b.disabled)
