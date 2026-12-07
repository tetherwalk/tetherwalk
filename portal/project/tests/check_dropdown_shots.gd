# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/check_shots.gd"

const Sheet := preload("res://option_sheet.gd")
const TouchScroll := preload("res://touch_scroll.gd")

var finger_at := Vector2.ZERO


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	if out_dir == "" or not parsed is Dictionary:
		printerr("check_dropdown_shots: run it through node portal/dropdown-shots.mjs")
		quit(2)
		return
	info = parsed
	DirAccess.make_dir_recursive_absolute(out_dir)
	ppi = sqrt(float(info.w) * float(info.w) + float(info.h) * float(info.h)) / float(info.inches)
	for i in 10:
		await process_frame
	window_px = Vector2(DisplayServer.window_get_size())
	for id in ["small", "normal"]:
		await one(id)
	print("DDS done %d png in %s" % [count, out_dir])
	quit(0)


func shot(name: String) -> void:
	for i in SETTLE_FRAMES:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out_dir.path_join(name + ".png"))
	count += 1


func finger(p: Vector2, kind: String) -> void:
	var at: Vector2 = root.get_final_transform() * p
	if kind == "drag":
		var d := InputEventScreenDrag.new()
		d.position = at
		d.relative = at - finger_at
		Input.parse_input_event(d)
	else:
		var t := InputEventScreenTouch.new()
		t.position = at
		t.pressed = kind == "down"
		Input.parse_input_event(t)
	finger_at = at
	Input.flush_buffered_events()
	await process_frame


func one(id: String) -> void:
	var main = await new_main()
	Settings.set_ui_size(main.cfg, id)
	main._fit_scale()
	await process_frame
	main._open_slot_settings()
	await process_frame
	var s = settings_screen_of(main)
	s.show_page("Common")
	for i in 4:
		await process_frame
	var pick: OptionButton = s.find_child("profile_pick", true, false)
	var sc := pick.get_parent()
	while sc != null and not sc is ScrollContainer:
		sc = sc.get_parent()
	if sc != null:
		(sc as ScrollContainer).ensure_control_visible(pick)
	await process_frame
	await process_frame
	print("DDS %s view %s px_per_unit %.3f pick %s" % [id, view(), px_per_unit(), pick.get_global_rect()])
	var c := pick.get_global_rect().get_center()
	await finger(c, "down")
	await finger(c + Vector2(1, 1), "up")
	for i in 4:
		await process_frame
	var sheet := Sheet.current()
	print("DDS %s sheet %s" % [id, "open" if sheet != null else "NOT OPEN"])
	if sheet != null:
		await shot("profiles-%s-open" % id)
		var box: Rect2 = sheet.scroll.get_global_rect()
		print("DDS %s panel %s list %s items %d" % [id, sheet.panel.get_global_rect(), box, sheet.items.size()])
		var from := box.get_center()
		await finger(from, "down")
		for k in range(1, 9):
			await finger(from + Vector2(0, -float(k) * 14.0), "drag")
		await finger(from + Vector2(0, -112), "up")
		for i in 60:
			await process_frame
		print("DDS %s after drag selected=%d scroll=%d open=%s" % [id, pick.selected, sheet.scroll.scroll_vertical, Sheet.current() != null])
		await shot("profiles-%s-scrolled-by-drag" % id)
		Sheet.back()
	await drop(main)
