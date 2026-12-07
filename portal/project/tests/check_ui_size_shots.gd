# SPDX-License-Identifier: GPL-3.0-or-later

# UI4's picture taker (run by `node portal/ui-size-shots.mjs`, never by hand): reuses check_shots.gd's helpers to photograph, for one device
# profile, the lobby and the Settings page at the three UI sizes, the profiles drop-down open (and scrolled), and the story panel over a
# real game frame. Nothing here is shipped; the pictures may hold the game's own picture, so they stay outside the repository.
extends "res://tests/check_shots.gd"

const SIZES := ["small", "normal", "large"]


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	if out_dir == "" or not parsed is Dictionary:
		printerr("check_ui_size_shots: run it through node portal/ui-size-shots.mjs")
		quit(2)
		return
	info = parsed
	DirAccess.make_dir_recursive_absolute(out_dir)
	ppi = sqrt(float(info.w) * float(info.w) + float(info.h) * float(info.h)) / float(info.inches)
	for i in 10:
		await process_frame
	window_px = Vector2(DisplayServer.window_get_size())
	picture = game_picture()
	var part := OS.get_environment("COOP_UI4_PART")
	if part in ["all", "sizes"]:
		await sizes()
	if part in ["all", "popup"]:
		await popup()
	if part in ["all", "panel"]:
		await panel()
	print("UI4 done %d png in %s" % [count, out_dir])
	quit(0)


func shot(name: String) -> void:
	for i in SETTLE_FRAMES:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out_dir.path_join(name + ".png"))
	count += 1


func set_size(main: Node, id: String) -> void:
	Settings.set_ui_size(main.cfg, id)
	main._fit_scale()
	await process_frame


func sizes() -> void:
	for id in SIZES:
		var main = await new_main()
		await set_size(main, id)
		print("UI4 size %s px_per_unit %.3f view %s" % [id, px_per_unit(), view()])
		await shot("size-%s-lobby" % id)
		main._open_slot_settings()
		await process_frame
		var s = settings_screen_of(main)
		s.show_page("Common")
		await shot("size-%s-settings" % id)
		await drop(main)


func popup() -> void:
	var main = await new_main()
	await set_size(main, "large")
	main._open_slot_settings()
	await process_frame
	var s = settings_screen_of(main)
	s.show_page("Common")
	await process_frame
	var pick: OptionButton = s.find_child("profile_pick", true, false)
	pick.show_popup()
	await shot("popup-large-open")
	var pm := pick.get_popup()
	print("UI4 popup size %s max_size %s items %d view %s" % [pm.size, pm.max_size, pm.item_count, view()])
	for i in 6:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_WHEEL_DOWN
		ev.pressed = true
		ev.position = Vector2(pm.size.x / 2.0, pm.size.y / 2.0)
		pm.push_input(ev)
		await process_frame
	await shot("popup-large-scrolled")
	pm.hide()
	await drop(main)


func panel() -> void:
	var main = await game_main()
	var st := status_line(true, true)
	st["x"] = {"me": {"g": 40, "m": "Rustboro"}, "peer": {"g": 55, "m": "Rustboro", "hp": [20, 40]}}
	main._on_status(st)
	main._update_partner(false)
	main.extras_prefs.set_value("progress", OS.get_environment("COOP_UI4_PROGRESS") if OS.get_environment("COOP_UI4_PROGRESS") != "" else "both")
	main.extras_prefs.set_value("party_hp", true)
	main._refresh_extras()
	main._update_partner(false)
	await shot("panel-%s" % OS.get_environment("COOP_UI4_TAG"))
	var r: Rect2 = main.extras_box.get_global_rect()
	print("UI4 panel rect %s view %s pic %s" % [r, view(), main._picture_rect()])
	await drop(main)
