# SPDX-License-Identifier: GPL-3.0-or-later

# Dev picture of Settings > Controls on a desktop window (run under Xvfb by hand, never by the gate): opens Settings the way the lobby does
# on a fresh device, picks the Controls category and saves a PNG plus a line of what is visible (COOP_SHOTS_OUT = the folder, COOP_SHOTS_TAG
# = the file name part). Nothing here is shipped (export_presets.cfg leaves tests/ out).
extends SceneTree

const Lang := preload("res://lang.gd")


func _initialize() -> void:
	var out_dir := OS.get_environment("COOP_SHOTS_OUT")
	var tag := OS.get_environment("COOP_SHOTS_TAG")
	if out_dir == "" or tag == "":
		printerr("check_controller_page_shots: set COOP_SHOTS_OUT and COOP_SHOTS_TAG")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	for i in 10:
		await process_frame
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 8:
		await process_frame
	main._open_slot_settings()
	for i in 8:
		await process_frame
	var s: Node = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			s = ch
	s._nav._pick_category("Controls")
	for i in 8:
		await process_frame
	var seen := []
	for b: Button in s.page_buttons.get_children():
		seen.append("%s:%s" % [b.name, b.visible])
	var add: Node = s.find_child("PhoneAdd", true, false)
	print("CTRL %s window=%s level=%s page=%s pick_visible=%s buttons=%s add_visible=%s add_rect=%s tabs_rect=%s" % [tag, root.size, s.level, s.current_page(),
		s.page_pick.visible, seen, add != null and add.is_visible_in_tree(), add.get_global_rect() if add else "-", s.tabs.get_global_rect()])
	if OS.get_environment("COOP_CYCLE") != "": # every page in turn, to read the engine's log lines on the way
		for b: Button in s.page_buttons.get_children():
			s.show_page(b.name)
			for i in 4:
				await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out_dir.path_join("%s.png" % tag))
	quit(0)
