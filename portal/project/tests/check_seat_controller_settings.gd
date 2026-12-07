# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const PhoneSeat := preload("res://phone_seat.gd")
const Lang := preload("res://lang.gd")
const BetaScope := preload("res://beta_scope.gd")
const UITheme := preload("res://ui_theme.gd")
const WINDOW_NOTE := "This is window %d. Each player can have a window of their own, with their own controller, settings and saves."

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("N10 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	BetaScope.active = false
	OS.set_environment("COOP_PORTAL_LANG", "en") # the checks read English texts
	run()


func screen_in(n: Node) -> Control:
	for ch in n.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			return ch
	return null


func texts(n: Node, out: Array) -> Array:
	if "text" in n and n.text is String:
		out.append(n.text)
	for ch in n.get_children():
		texts(ch, out)
	return out


func cfg_value(path: String, section: String, key: String) -> Variant:
	var c := ConfigFile.new()
	if c.load(path) != OK:
		return "<no file>"
	return c.get_value(section, key, "<unset>")


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://n10-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	PhoneSeat.lan_ip = "127.0.0.1"

	# ---- #12: the rail, in a seat-sized view and a wide one ----
	for d in [["seat_720x480", Vector2i(720, 480)], ["wide_1280x720", Vector2i(1280, 720)]]:
		var vp := SubViewport.new()
		vp.size = d[1]
		root.add_child(vp)
		var host := Control.new()
		host.theme = UITheme.build()
		host.set_anchors_preset(Control.PRESET_FULL_RECT)
		vp.add_child(host)
		var m: Node = load("res://main.tscn").instantiate()
		host.add_child(m)
		for i in 5:
			await process_frame
		m._open_settings()
		for i in 6:
			await process_frame
		var s := screen_in(m)
		var cats: Array = s.cat_buttons.get_children().filter(func(b): return b is Button and b.is_visible_in_tree())
		if cats.is_empty() or not s.search_field.is_visible_in_tree():
			ok("n10_12_rail_present_" + d[0], false, "no rail or no search box")
		else:
			s.search_field.grab_focus()
			var down: Control = s.search_field.find_valid_focus_neighbor(SIDE_BOTTOM)
			ok("n10_12_down_from_search_still_reaches_categories_" + d[0], down == cats[0], "down goes to %s" % (down.name if down != null else "null"))
			var f: Control = cats[0] # walk down the way a pad does, then back up
			for i in cats.size() + 2:
				f.grab_focus()
				await process_frame
				await process_frame
				var nx: Control = f.find_valid_focus_neighbor(SIDE_BOTTOM)
				if nx == null or nx == f:
					break
				f = nx
			cats[0].grab_focus() # no frame in between: the rail has scrolled the first category out of view, as it is when a pad presses up
			var up: Control = cats[0].find_valid_focus_neighbor(SIDE_TOP)
			ok("n10_12_up_from_first_category_reaches_search_" + d[0], up == s.search_field, "up goes to %s" % (up.name if up != null else "null"))
		vp.queue_free()
		await process_frame

	# ---- the shell: seat 1 and seat 2 in one process ----
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	var p1_path: String = first.config_path
	var lang1: String = Lang.code
	var why := TwoPlayers.enter(first)
	var shell: Control = TwoPlayers.active
	await process_frame
	await process_frame
	ok("n10_shell_started", why == "" and shell != null, "enter=%s" % why)
	var second: Node = shell.mains[1]
	var p2_path: String = second.config_path

	# ---- #9: each seat names its own window, and cannot open another one ----
	for pair in [[first, 1], [second, 2]]:
		var m: Node = pair[0]
		m._as_seat()
		m._open_settings()
		for i in 4:
			await process_frame
		var s := screen_in(m)
		var all := texts(s, [])
		# compared in the seat's own language: a seat's cfg may hold any language, this checks the number it names
		m._as_seat()
		var named: Array = [1, 2, 3].filter(func(n: int): return all.has(Lang.t(WINDOW_NOTE) % n))
		ok("n10_9_seat%d_names_its_own_window" % pair[1], named == [pair[1]], "names windows %s (language %s)" % [named, Lang.code])
		var open: Button = s.find_child("open_window", true, false)
		ok("n10_9_seat%d_cannot_open_another_window" % pair[1], open == null or open.disabled or not open.visible, "open_window is offered")
		s.queue_free()
		await process_frame
	Seats.current = 0

	# ---- #10: the language is the seat's ----
	second._as_seat()
	var other := "de" if lang1 != "de" else "fr"
	var stored2 := str(cfg_value(p2_path, "portal", "language")) # put back at the end: seat 2's file keeps no language from this check
	if not stored2 in Lang.CODES:
		stored2 = Lang.AUTO
	var s2: Control = null
	second._open_settings()
	for i in 4:
		await process_frame
	s2 = screen_in(second)
	second._as_seat() # a frame in between may have handed the process back to seat 1
	s2.set_language(other)
	Seats.current = 0
	first._as_seat()
	ok("n10_10_seat1_keeps_its_language", Lang.code == lang1, "seat 1 reads %s, was %s" % [Lang.code, lang1])
	var l1 := Lang.code
	second._as_seat()
	ok("n10_10_seat2_has_the_new_language", Lang.code == other, "seat 2 reads %s, wanted %s" % [Lang.code, other])
	Seats.current = 0
	ok("n10_10_seat2_cfg_stores_it", str(cfg_value(p2_path, "portal", "language")) == other, str(cfg_value(p2_path, "portal", "language")))
	ok("n10_10_seat1_cfg_untouched", str(cfg_value(p1_path, "portal", "language")) != other, str(cfg_value(p1_path, "portal", "language")))
	first._as_seat()
	ok("n10_10_seat1_still_reads_its_language_after", Lang.code == l1 and l1 == lang1)
	second._as_seat()
	s2.set_language(stored2)
	Seats.current = 0
	for m in shell.mains:
		m.core = null
	print("N10 done failed=%d" % failed)
	Seats.release()
	quit(1 if failed > 0 else 0)
