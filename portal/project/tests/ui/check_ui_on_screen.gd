# SPDX-License-Identifier: GPL-3.0-or-later

# Every page, dialog, card, menu and overlay the portal can open without a ROM or a phone is really on the screen. It walks the openings of
# tests/check_shots.gd (and the few more below) at four window sizes, in English and German, one headless process per pair, and fails when
# a page's root is under 1 unit in a side, a button or field lies outside the window where no scroll box can bring it in, the focused control
# is outside the window, a button's text is wider than the button, or two buttons of one page cover each other.
# Run: godot --headless --path portal/project --script res://tests/ui/check_ui_on_screen.gd
extends "res://tests/check_shots.gd"

const SIZES: Array = [
	{"name": "640x480", "w": 640, "h": 480, "inches": 3.5, "dpi": 96, "os_scale": 1.0, "touch": false, "handheld": false},
	# the same window with the UI size a handheld console is to have by default: 640x480 units
	{"name": "640x480units", "w": 640, "h": 480, "inches": 3.5, "dpi": 96, "os_scale": 1.0, "touch": false, "handheld": false, "units": Vector2(640, 480)},
	{"name": "720x1600", "w": 720, "h": 1600, "inches": 6.1, "dpi": 320, "touch": true, "handheld": true},
	{"name": "2400x1080", "w": 2400, "h": 1080, "inches": 6.5, "dpi": 420, "touch": true, "handheld": true},
	{"name": "1280x800", "w": 1280, "h": 800, "inches": 7.0, "dpi": 96, "os_scale": 1.0, "touch": true, "handheld": false},
]
const LANGS: Array = ["en", "de"]
const VoiceChat := preload("res://voice_chat.gd")
const CASE_VAR := "COOP_ONSCREEN_CASE"
const SLACK := 0.5
const KNOWN: Array = [] # ["the shot's name", "part of the problem"]: a fault seen and left for later

var problems := {} # "shot: what" -> true
var seen_scripts := {} # res:// path of every script met in the tree at a shot
var checked := 0


func _initialize() -> void:
	var case := OS.get_environment(CASE_VAR)
	if case == "":
		run_all()
		return
	var parts := case.split(":")
	for s: Dictionary in SIZES:
		if s.name == parts[0]:
			info = s.duplicate()
	info["lang"] = parts[1]
	headless = true
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	ppi = sqrt(float(info.w) * float(info.w) + float(info.h) * float(info.h)) / float(info.inches)
	window_px = Vector2(float(info.w), float(info.h))
	# a headless root window stays 64x64 whatever it is told, and "expand" would then lay every screen out in a square: give the root the
	# size the device's window has in the project's 720x480 canvas instead
	var base := minf(window_px.x / UIScale.DESIGN.x, window_px.y / UIScale.DESIGN.y)
	root.content_scale_size = Vector2i((window_px / base).round())
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_IGNORE
	for i in 3:
		await process_frame
	picture = game_picture()
	await first_start()
	await library()
	await library_hacks()
	await local_game()
	await online_room()
	await in_game()
	await settings_pages()
	await settings_dialogs()
	await notices_sheet()
	await more_openings()
	for p: String in problems:
		print("BAD ", p)
	for p: String in seen_scripts:
		print("SEEN ", p)
	print("ONSCREEN done %d states, %d problems" % [checked, problems.size()])
	quit(0 if problems.is_empty() else 1)


# One child process per size and language: each starts from an empty data folder and its own faked device
func run_all() -> void:
	var base := OS.get_environment("COOP_PORTAL_CFG").get_base_dir()
	if base == "":
		base = OS.get_user_data_dir()
	var only := OS.get_environment("COOP_ONSCREEN_ONLY") # "640x480:de" while working on one pair
	var started := Time.get_ticks_msec()
	var failed := 0
	var states := 0
	var seen := {}
	var used := {} # indexes of KNOWN that happened
	for s: Dictionary in SIZES:
		for lang: String in LANGS:
			var case := "%s:%s" % [s.name, lang]
			if only != "" and only != case:
				continue
			var dir := base.path_join("onscreen-%s-%s-%d" % [s.name, lang, OS.get_process_id()])
			DirAccess.make_dir_recursive_absolute(dir.path_join("data"))
			DirAccess.make_dir_recursive_absolute(dir.path_join("out"))
			var fake_text := "w=%d,h=%d,dpi=%d,handheld=%d" % [s.w, s.h, s.dpi, 1 if s.handheld else 0]
			if s.has("os_scale"):
				fake_text += ",os_scale=%s" % s.os_scale
			for pair in [[CASE_VAR, case], ["XDG_DATA_HOME", dir.path_join("data")], ["APPDATA", dir.path_join("data")], ["COOP_PORTAL_CFG", dir.path_join("portal.cfg")],
					["COOP_PORTAL_ROMS", dir.path_join("roms")], ["COOP_PORTAL_LANG", lang], ["COOP_UI_FAKE", fake_text], ["COOP_SHOTS_OUT", dir.path_join("out")], ["COOP_SHOTS_ROM", ""]]:
				OS.set_environment(pair[0], pair[1])
			var output: Array = []
			var code := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", "res://tests/ui/check_ui_on_screen.gd"], output, true)
			var bad := 0
			var done := false
			var errors: Array = []
			var lines: PackedStringArray = "".join(output).split("\n")
			for i in lines.size():
				var line := lines[i]
				if line.begins_with("BAD ") and known(line.substr(4)) >= 0:
					used[known(line.substr(4))] = true
				elif line.begins_with("BAD "):
					bad += 1
					print("UI FAIL %s %s" % [case, line.substr(4)])
				elif line.begins_with("SEEN "):
					seen[line.substr(5)] = true
				elif line.begins_with("ONSCREEN done "):
					done = true
					states += int(line.split(" ")[2])
				elif line.contains("SCRIPT ERROR"):
					errors.append(line + (" " + lines[i + 1].strip_edges() if i + 1 < lines.size() else ""))
			for e: String in errors.slice(0, 5):
				print("UI FAIL %s %s" % [case, e])
			var good := done and bad == 0 and errors.is_empty() and code <= 1 # 1: the child's own "something is listed", known or not
			if not good:
				failed += 1
			print("UI %s=%s (%d problems, exit %d, %d s)" % [case, "PASS" if good else "FAIL", bad, code, (Time.get_ticks_msec() - started) / 1000])
			remove_tree(dir)
	if only == "":
		for p: String in ui_scripts():
			if not seen.has(p):
				print("not opened: ", p)
	for i in KNOWN.size():
		if only == "" and not used.has(i):
			print("no longer happens, remove from KNOWN: ", KNOWN[i])
	print("== %d states, %d s" % [states, (Time.get_ticks_msec() - started) / 1000])
	print("UI done failed=%d" % failed) # the line portal/check.mjs waits for
	quit(1 if failed > 0 else 0)


func known(problem: String) -> int:
	for i in KNOWN.size():
		if problem.begins_with(KNOWN[i][0]) and problem.contains(KNOWN[i][1]):
			return i
	return -1


func remove_tree(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	d.include_hidden = true
	for sub in d.get_directories():
		remove_tree(path.path_join(sub))
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(path)


# The project's scripts that draw: the ones that extend a Control, a CanvasLayer or a Window
func ui_scripts(folder := "res://") -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(folder):
		if not f.ends_with(".gd"):
			continue
		var path := folder.path_join(f)
		var script = load(path)
		if script == null:
			continue
		var native: StringName = script.get_instance_base_type()
		if ClassDB.is_parent_class(native, "Control") or ClassDB.is_parent_class(native, "CanvasLayer") or ClassDB.is_parent_class(native, "Window"):
			out.append(path)
	for sub in DirAccess.get_directories_at(folder):
		if folder != "res://" or sub in ["screens", "local"] or sub.begins_with("settings"):
			out.append_array(ui_scripts(folder.path_join(sub)))
	return out


# ---- the assertions ---------------------------------------------------------------------------------------------------------

func snap(name: String, focus: Node = null, extra := Callable()) -> void:
	if info.has("units"): # the app sets its own scale factor; the canvas is sized so that the view is these units whatever it is
		root.content_scale_size = Vector2i(((info.units as Vector2) * root.content_scale_factor).round())
	for i in SETTLE_FRAMES:
		await process_frame
	examine(name, focus)
	records.append({"name": name}) # local_game() and in_game() add their measures to the last record
	if ChoiceDialog.current() != null and not name.begins_with("dialog-"):
		ChoiceDialog.reset()
		await process_frame


func settings_pages() -> void:
	var main = await new_main()
	main._open_slot_settings()
	await process_frame
	var s = settings_screen_of(main)
	for i in s.tabs.get_child_count():
		var page: String = s.tabs.get_child(i).name
		s.show_page(page)
		if i == s.search_page:
			s.search_field.text = Lang.t("Sound")
			s.search_field.text_changed.emit(s.search_field.text)
		await snap("settings " + page, s)
	await drop(main)


func bad(name: String, what: String) -> void:
	problems["%s: %s" % [name, what]] = true


func label_of(c: Node) -> String:
	var text := str(c.get("text")).strip_edges().left(40) if c.get("text") != null else ""
	if text == "":
		text = str(c.name).left(40)
	return "%s '%s'" % [c.get_class(), text.replace("\n", " ")]


func examine(name: String, focus: Node) -> void:
	checked += 1
	var dialog = ChoiceDialog.current()
	var top: Node = dialog if dialog != null else focus
	var window := Rect2(Vector2.ZERO, view()).grow(SLACK)
	note_scripts(name, root)
	if top == null or not is_instance_valid(top):
		bad(name, "nothing opened")
		return
	if top is Control:
		var c := top as Control
		if not c.is_visible_in_tree():
			bad(name, "the page is not visible: " + label_of(c))
		elif c.size.x < 1.0 or c.size.y < 1.0:
			bad(name, "the page is %.0fx%.0f: %s" % [c.size.x, c.size.y, label_of(c)])
	var buttons: Array = []
	for l: Label in top.find_children("*", "Label", true, false):
		var word := wide_word(l)
		if word != "":
			bad(name, "a word is wider than its label: " + word)
	for c: Node in top.find_children("*", "Control", true, false):
		if not (c is BaseButton or c is LineEdit or c is TextEdit or c is Slider) or not (c as Control).is_visible_in_tree():
			continue
		var control := c as Control
		var why := unreachable(control, window)
		if why != "":
			bad(name, "%s %s %s in %s" % [label_of(control), why, control.get_global_rect(), view()])
		if control is Button:
			var cut := cut_text(control as Button)
			if cut != "":
				bad(name, "%s text is wider than the button (%s)" % [label_of(control), cut])
		if control is BaseButton:
			var r := seen_rect(control)
			if r.size.x > 2.0 and r.size.y > 2.0:
				buttons.append([control, r])
	for i in buttons.size():
		for j in range(i + 1, buttons.size()):
			var a: Control = buttons[i][0]
			var b: Control = buttons[j][0]
			if a.is_ancestor_of(b) or b.is_ancestor_of(a):
				continue
			var x: Rect2 = (buttons[i][1] as Rect2).intersection(buttons[j][1])
			if x.size.x > 2.0 and x.size.y > 2.0:
				bad(name, "%s covers %s" % [label_of(a), label_of(b)])
	var owner := root.gui_get_focus_owner()
	if owner != null and owner.is_visible_in_tree():
		var r := owner.get_global_rect()
		if r.size.x <= view().x and r.size.y <= view().y and not window.encloses(r):
			bad(name, "the focused %s is outside the window %s" % [label_of(owner), r])


# "" when the control is in the window or a scroll box can bring it there
func unreachable(c: Control, window: Rect2) -> String:
	var r := c.get_global_rect()
	if r.size.x < 1.0 or r.size.y < 1.0:
		return "has no size"
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer:
			var s := p as ScrollContainer
			var box := s.get_global_rect()
			if s.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
				r.position.x = clampf(r.position.x, box.position.x, maxf(box.position.x, box.end.x - r.size.x))
			if s.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
				r.position.y = clampf(r.position.y, box.position.y, maxf(box.position.y, box.end.y - r.size.y))
		elif p is Control and (p as Control).clip_contents and not (p as Control).get_global_rect().grow(SLACK).encloses(r):
			return "is cut off by " + label_of(p)
		p = p.get_parent()
	return "" if window.encloses(r) else "is outside the window"


# A wrapped label takes any width its column has: a longer word is drawn past the edge, and no box of the page shows it
func wide_word(l: Label) -> String:
	if not l.is_visible_in_tree() or l.autowrap_mode != TextServer.AUTOWRAP_WORD or l.size.x < 1.0:
		return ""
	var font: Font = l.get_theme_font("font")
	for word in l.text.replace("\n", " ").split(" ", false):
		var w := 0.0
		for part in word.split("-"): # a line may break after a hyphen
			w = maxf(w, font.get_string_size(part, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x)
		if w > l.size.x + SLACK:
			return "'%s' (%.0f of %.0f units)" % [word.left(40), w, l.size.x]
	return ""


func cut_text(b: Button) -> String:
	if b.text == "" or b.autowrap_mode != TextServer.AUTOWRAP_OFF:
		return ""
	var font: Font = b.get_theme_font("font")
	var need := 0.0
	for line in b.text.split("\n"):
		need = maxf(need, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x)
	return "%.0f of %.0f units" % [need, b.size.x] if need > b.size.x - 4.0 else ""


# Notes which scripts are on screen; a drawn one of ours with no size is a page that is not there
func note_scripts(name: String, n: Node) -> void:
	var script: Script = n.get_script()
	if script != null and ((n is CanvasItem and (n as CanvasItem).is_visible_in_tree()) or n is CanvasLayer or n is Window):
		seen_scripts[script.resource_path] = true
		if n is ColorRect and ((n as Control).size.x < 1.0 or (n as Control).size.y < 1.0):
			bad(name, "%s is %.0fx%.0f" % [script.resource_path, (n as Control).size.x, (n as Control).size.y])
	for c in n.get_children():
		note_scripts(name, c)


# ---- the openings check_shots has not -----------------------------------------------------------------------------------------

class FakeVoice extends RefCounted:
	var state := VoiceChat.State.ON

	func is_sending() -> bool:
		return true

	func is_talking(_seat: int) -> bool:
		return true


func more_openings() -> void:
	var main = await new_main()
	main.lobby.hide()
	var ach: Control = load("res://achievements_screen.gd").new()
	ach.setup(load("res://achievements_store.gd").new("user://onscreen_achievements.json"), "em", true)
	main.add_child(ach)
	await snap("achievements", ach)
	ach.queue_free()
	var step: Control = load("res://name_step.gd").new()
	step.setup(true, "Pokemon Emerald", "Ana")
	main.add_child(step)
	await snap("name-step", step)
	step.queue_free()
	load("res://name_step.gd").rename_dialog(main, Lang.t("Rename"), "Our run", func(_t: String): pass)
	await snap("dialog-rename", main)
	await close_dialogs(main)
	var spoiler: Control = load("res://spoiler_log.gd").new()
	spoiler.setup("Line one\nLine two")
	main.add_child(spoiler)
	await snap("spoiler-log", spoiler)
	spoiler.queue_free()
	main._open_shortcuts()
	await snap("shortcuts", main.shortcuts_page)
	main.shortcuts_page.closed.emit()
	await process_frame
	main._open_slot_settings()
	await process_frame
	var settings = settings_screen_of(main)
	var sheet: OptionButton = null
	for i in settings.tabs.get_child_count():
		settings.show_page(settings.tabs.get_child(i).name)
		await process_frame
		for o: Node in settings.tabs.get_child(i).find_children("*", "OptionButton", true, false):
			if sheet == null and (o as OptionButton).is_visible_in_tree():
				sheet = o
		if sheet != null:
			break
	if sheet != null:
		var list: Control = load("res://option_sheet.gd").open(sheet)
		await snap("option-sheet", list)
		list.queue_free()
		await process_frame
	var library: Control = load("res://library_screen.gd").open(settings)
	await snap("library", library)
	await drop(main)
	# what is drawn over the game
	main = await game_main()
	var panel: Control = load("res://stream_panel.gd").new()
	main.add_child(panel)
	var team := {"party": [{"species": 25, "level": 14, "hp": 30, "max": 40}], "badges": 7, "deaths": 1, "label": "Wwwwwwwwww"}
	panel.show_feed({"live": true, "me": team, "partner": team}, {}, load("res://stream_prefs.gd").new())
	panel.fit(view().x < 600.0, view().x, minf(view().y, 240.0))
	panel.show() # the game screen shows it (main.gd places it); the panel itself only draws
	await snap("stream-panel", panel)
	panel.queue_free()
	var hint: Control = load("res://partner_hint.gd").new()
	main.add_child(hint)
	hint.show_hint({"who": "Ana", "zone": "Route 104", "dir": 2}, true, true)
	hint.fit_to(view().x)
	await snap("partner-hint", hint)
	hint.queue_free()
	var talk: Control = load("res://voice_talk.gd").new()
	talk.voice = FakeVoice.new()
	talk.name_of = func(seat: int) -> String: return "Player %d" % (seat + 1)
	main.add_child(talk)
	for i in 30:
		await process_frame
	await create_timer(0.3).timeout
	await snap("voice-talking", talk)
	await drop(main)
	await requests_fit()
	await stuck_page()


# The "We are stuck" page of the game menu with everything it can offer at once, in this case's size and language
func stuck_page() -> void:
	var main = await game_main()
	var st := status_line(true, true)
	st["settings"] = {"guest": false, "shared": {"story_follow": "ask"}, "reqs": [], "mine": []}
	st["leash"] = {"n": 4, "far": true}
	st["invite"] = {"out": false, "who": "Ana", "zone": "Route 103", "go": false}
	st["saves"] = {"host": true, "together": true, "auto": [], "slots": [false, false, false], "solo": false}
	main._on_status(st)
	ChoiceDialog.reset()
	if not main.menu.visible:
		main._toggle_menu()
	main.menu_ctl._open_stuck_page()
	await snap("menu-stuck", main.menu)
	await drop(main)


# The requests page of the game menu is as tall as what it holds (its wrapping lines first report the height they need at no width),
# and the page keeps a focused control
func requests_fit() -> void:
	for units: Vector2 in [Vector2(900, 1440), Vector2(432, 960)]:
		var main = await game_main()
		root.content_scale_size = Vector2i((units * root.content_scale_factor).round())
		var st := status_line(true, true)
		st["settings"] = {"guest": false, "shared": {}, "reqs": [], "mine": []}
		st["saves"] = {"host": true, "together": true, "req": {"id": "0a1b2c3d-3", "label": "slot:1"}, "auto": [], "slots": [false, false, false], "solo": false}
		main._on_status(st)
		ChoiceDialog.reset() # a dialog left by an earlier opening would keep the focus
		await process_frame
		main._toggle_menu()
		for i in SETTLE_FRAMES:
			await process_frame
		main._open_requests_page()
		var back: Control = main.menu_box.find_children("*", "Button", true, false)[0]
		back.grab_focus()
		for i in SETTLE_FRAMES:
			await process_frame
		var want: float = main.menu_box.get_combined_minimum_size().y + 2 * UI.RING_ROOM + main.menu.get_theme_stylebox("panel").get_minimum_size().y
		var tag := "requests-fit %dx%d" % [units.x, units.y]
		if absf(main.menu.size.y - want) > 6.0:
			problems["%s: the panel is %d tall for %d of content" % [tag, main.menu.size.y, want]] = true
		if root.gui_get_focus_owner() != back:
			problems["%s: the menu lost the focus" % tag] = true
		await drop(main)
