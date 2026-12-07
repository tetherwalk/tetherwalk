# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/check_shots.gd"

const TouchPrefs := preload("res://touch_prefs.gd")

const LAND := Vector2i(1920, 1080)
const PORT := Vector2i(1080, 1920)

var fails := 0


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	if out_dir == "" or not parsed is Dictionary or OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_rotate: run it through node portal/rotate.mjs")
		quit(2)
		return
	info = parsed
	DirAccess.make_dir_recursive_absolute(out_dir)
	ppi = sqrt(float(info.w) * float(info.w) + float(info.h) * float(info.h)) / float(info.inches)
	for i in 10:
		await process_frame
	window_px = Vector2(DisplayServer.window_get_size())
	picture = game_picture()
	await lobby_case()
	await settings_case()
	await dialog_case()
	await game_case()
	await editor_case()
	await invite_case()
	print("ROTATE done fails=%d png=%d" % [fails, count])
	quit(0 if fails == 0 else 1)


func check(ok: bool, what: String) -> void:
	print("ROTATE %s %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		fails += 1


func set_window(sz: Vector2i) -> void:
	root.size = sz
	for i in 60:
		await process_frame
		if DisplayServer.window_get_size() == sz and Vector2i(root.size) == sz:
			break
	window_px = Vector2(DisplayServer.window_get_size())
	for i in SETTLE_FRAMES * 2: # on_class lays out deferred, containers a frame later
		await process_frame
	await RenderingServer.frame_post_draw


func every_node(n: Node, out: Array) -> Array:
	out.append([weakref(n), "%s:%s '%s'" % [n.get_class(), n.name, str(n.get("text")).left(30) if n.get("text") != null else ""], n is Container and not n is ScrollContainer])
	for c in n.get_children():
		every_node(c, out)
	return out


# Turns the window landscape -> portrait -> landscape with the screen `focus.call()` returns showing; `extra.call(orientation)` adds
# the screen's own assertions (an Array of failure texts)
func turn(name: String, owner_node: Node, focus: Callable, extra := Callable()) -> void:
	await set_window(LAND)
	var before := every_node(owner_node, [])
	for step in [["1-landscape", LAND], ["2-portrait", PORT], ["3-landscape", LAND]]:
		await set_window(step[1])
		var n: Node = focus.call()
		var got := DisplayServer.window_get_size()
		check(got == step[1], "%s %s window %s" % [name, step[0], got])
		var m := measure(n)
		await RenderingServer.frame_post_draw
		count += 1
		root.get_texture().get_image().save_png(out_dir.path_join("%02d-rotate-%s-%s.png" % [count, name, step[0]]))
		check(m.outside_view == 0, "%s %s outside_view=%d %s" % [name, step[0], m.outside_view, m.outside])
		check(m.overlaps == 0, "%s %s overlaps=%d %s" % [name, step[0], m.overlaps, m.overlap])
		print("ROTATE info %s %s view=%s targets_under_48dp=%d %s cut=%s" % [name, step[0], view(), m.targets_under_48dp, m.small, m.cut_buttons])
		if extra.is_valid():
			for f in extra.call(TouchPrefs.orientation(view())):
				check(false, "%s %s %s" % [name, step[0], f])
	var freed: Array = []
	var boxes: Array = []
	for w: Array in before:
		if (w[0] as WeakRef).get_ref() == null:
			(boxes if w[2] else freed).append(w[1])
	# a row of buttons may be rebuilt in a new box (lobby_layout.gd apply_row, the dialog's button row): the box goes, its buttons stay
	check(freed.is_empty(), "%s no control freed (%d of %d freed) %s" % [name, freed.size(), before.size(), freed.slice(0, 6)])
	print("ROTATE info %s layout boxes rebuilt: %d %s" % [name, boxes.size(), boxes.slice(0, 4)])


func lobby_case() -> void:
	var main = await new_main()
	main.room_edit.text = "QK7P"
	main.room_edit.text_changed.emit(main.room_edit.text)
	await turn("lobby", main.lobby, func(): return main.lobby,
		func(_o): return [] if main.room_edit.text == "QK7P" else ["the room code typed was lost: '%s'" % main.room_edit.text])
	await drop(main)


func settings_case() -> void:
	var main = await new_main()
	main._open_slot_settings()
	await process_frame
	var s = settings_screen_of(main)
	s.show_page("Common")
	await turn("settings", s, func(): return s)
	await drop(main)


func dialog_case() -> void:
	var main = await new_main()
	main._open_slot_settings()
	await process_frame
	var s = settings_screen_of(main)
	s.show_page(Settings.PAGE_COMMON)
	s._ask_reset_page(Settings.PAGE_COMMON)
	await process_frame
	var d = ChoiceDialog.current()
	check(d != null, "dialog shown")
	await turn("dialog", d, func(): return d,
		func(_o):
			var bad: Array = []
			if ChoiceDialog.current() != d:
				bad.append("the dialog is gone")
			elif not SafeFrame.rect(view()).grow(0.5).encloses(d.panel.get_global_rect()):
				bad.append("the dialog panel %s is outside the safe frame" % d.panel.get_global_rect())
			return bad)
	await close_dialogs(s)
	await drop(main)


# Sideways the keys sit beside the picture, upright under it; every key inside the view
func pad_check(o: String, main: Node) -> Array:
	var bad: Array = []
	if main.pad == null:
		return ["no touch pad"]
	var pic: Rect2 = main._picture_rect()
	var v := view()
	if TouchPrefs.orientation(main.pad.size) != o:
		bad.append("the pad's orientation is %s, the view's %s" % [TouchPrefs.orientation(main.pad.size), o])
	for k in ["Dpad", "A", "B"]:
		var c: Control = main.pad.controls[k]
		var r := Rect2(c.global_position, c.size)
		if not Rect2(Vector2.ZERO, v).grow(0.5).encloses(r):
			bad.append("key %s %s outside the view %s" % [k, r, v])
		if o == "portrait" and r.position.y < pic.end.y - 0.5:
			bad.append("upright: key %s at y %.0f is not under the picture (ends at %.0f)" % [k, r.position.y, pic.end.y])
		if o == "landscape" and r.intersection(pic).get_area() > 0.5 and not main.pad.overlapping():
			bad.append("sideways: key %s covers the picture %s" % [k, pic])
	return bad


func game_case() -> void:
	var main = await game_main()
	var st := status_line(true, true)
	st["x"] = {"me": {"g": 40, "m": "Rustboro"}, "peer": {"g": 55, "m": "Rustboro", "hp": [20, 40]}}
	main._on_status(st)
	main._update_partner(false)
	await turn("game", main.game, func(): return main.game, pad_check.bind(main))
	await drop(main)


func editor_case() -> void:
	var main = await game_main()
	main._on_status(status_line(true, true))
	main._toggle_menu()
	main._open_layout_editor()
	await process_frame
	var e = main.layout_editor
	await turn("layout-editor", e, func(): return e,
		func(o):
			var bad: Array = []
			if not is_instance_valid(e) or not e.is_inside_tree():
				bad.append("the editor is gone")
			elif TouchPrefs.orientation(e.size) != o:
				bad.append("the editor edits the %s layout in a %s view" % [TouchPrefs.orientation(e.size), o])
			return bad)
	main.layout_editor.closed.emit()
	await drop(main)


func invite_case() -> void:
	var main = await game_main()
	var inv := status_line(false, true)
	inv["invite"] = {"out": false, "who": "Player 1", "zone": "Route 103", "go": false}
	main._on_status(inv)
	main._update_partner(false)
	await turn("invitation", main.game, func(): return main.game,
		func(_o):
			var bad: Array = []
			if not main.invite_box.is_visible_in_tree():
				bad.append("the invitation box is hidden")
			elif not Rect2(Vector2.ZERO, view()).grow(0.5).encloses(main.invite_box.get_global_rect()):
				bad.append("the invitation box %s leaves the view %s" % [main.invite_box.get_global_rect(), view()])
			for b in find_all(main.invite_buttons, "Button", []):
				if b.is_visible_in_tree() and b.size.y < 55.5: # the theme's button height (56 units), as every other button
					bad.append("invitation button '%s' is %.0f units high" % [b.text, b.size.y])
			return bad)
	await drop(main)
