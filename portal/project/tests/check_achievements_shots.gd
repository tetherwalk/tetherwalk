# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/check_shots.gd"

const AchStore := preload("res://achievements_store.gd")

# id, time, assisted, seat: a plausible Emerald save a few hours in, one pair win and one trade done with the cheat mode on
const SAMPLE := [["story_starter", 1791600000, false, 1], ["story_rival_first", 1791601000, false, 1], ["story_badge_1", 1791603000, false, 1],
	["story_badge_2", 1791606000, false, 1], ["dex_owned_25", 1791607000, false, 1], ["col_full_party", 1791608000, false, 1],
	["bat_first_win", 1791600500, false, 1], ["bat_trainers_50", 1791609000, true, 1], ["coop_first_pair_win", 1791610000, false, 1],
	["coop_first_trade", 1791611000, true, 1], ["chal_nuzlocke", 1791612000, false, 1], ["fun_play_10h", 1791613000, false, 1]]


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	if out_dir == "" or not parsed is Dictionary:
		printerr("check_achievements_shots: run it through node portal/achievements-shots.mjs")
		quit(2)
		return
	info = parsed
	DirAccess.make_dir_recursive_absolute(out_dir)
	ppi = sqrt(float(info.w) * float(info.w) + float(info.h) * float(info.h)) / float(info.inches)
	for i in 10:
		await process_frame
	window_px = Vector2(DisplayServer.window_get_size())
	picture = game_picture() # the pattern: no ROM is given
	for id in ["small", "normal"]:
		await ach(id)
	print("ACH3S done %d png in %s" % [count, out_dir])
	quit(0)


func shot(name: String) -> void:
	for i in SETTLE_FRAMES:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out_dir.path_join(name + ".png"))
	count += 1


func scroller(n: Node) -> ScrollContainer:
	var sc := n.get_parent()
	while sc != null and not sc is ScrollContainer:
		sc = sc.get_parent()
	return sc as ScrollContainer


func ach(id: String) -> void:
	var main = await game_main()
	Settings.set_ui_size(main.cfg, id)
	main._fit_scale()
	await process_frame
	main.ach_store = AchStore.new(out_dir.path_join(".scratch").path_join("achievements.json"))
	for e: Array in SAMPLE:
		main.ach_store.add("em", e[0], e[1], e[2], e[3])
	main._on_status(status_line(true, true))
	# the notice of a new unlock, with and without the mark
	var st := status_line(true, true)
	st["x"] = {"ach": {"seq": 1, "fam": "em", "ev": [{"id": "bat_catch_100", "n": 1, "as": 0, "seat": 1}]}}
	main._on_status(st)
	await shot("ach-%s-1-notice" % id)
	main._dismiss_notice()
	# the Saves screen and its entry point
	main._open_saves()
	for i in 4:
		await process_frame
	await shot("ach-%s-2-saves-entry" % id)
	var entry: Button = main.saves_screen.find_child("Achievements", true, false)
	print("ACH3S %s entry %s" % [id, "found" if entry != null else "MISSING"])
	entry.pressed.emit()
	for i in 6:
		await process_frame
	var sc := scroller(main.ach_screen.box)
	await shot("ach-%s-3-top" % id)
	var grid: Node = main.ach_screen.find_child("grid_Fun", true, false)
	sc.ensure_control_visible(grid.get_child(grid.get_child_count() - 1))
	for i in 4:
		await process_frame
	await shot("ach-%s-4-middle" % id)
	sc.scroll_vertical = int(sc.get_v_scroll_bar().max_value)
	for i in 4:
		await process_frame
	await shot("ach-%s-5-backup" % id)
	main.ach_screen.show_family("rr41")
	for i in 4:
		await process_frame
	sc.scroll_vertical = 0
	await shot("ach-%s-6-other-game" % id)
	await drop(main)
