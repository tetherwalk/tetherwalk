# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Settings := preload("res://settings.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const RomLibrary := preload("res://rom_library.gd")

var out_dir := ""
var game := ""
var size_id := "small"
var tag := ""
var count := 0


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	game = OS.get_environment("COOP_WHY_GAME")
	size_id = OS.get_environment("COOP_WHY_SIZE")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	if out_dir == "" or game == "" or not parsed is Dictionary:
		printerr("check_why_shots: run it through node portal/why-shots.mjs")
		quit(2)
		return
	tag = "%s-%s-%s" % [game, parsed.get("tag", "profile"), size_id]
	DirAccess.make_dir_recursive_absolute(out_dir)
	for i in 10:
		await process_frame
	await together()
	await alone()
	print("WHYSHOTS done %d png in %s" % [count, out_dir])
	quit(0)


func new_main() -> Node:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	if main.cfg.has_section("settings_ui"):
		main.cfg.erase_section("settings_ui")
	Settings.set_ui_size(main.cfg, size_id)
	main.touch = true
	var sha := ""
	if game == "bpee":
		sha = RomLibrary.SUPPORTED[0].sha1
	else:
		for h in main.hacks.hacks:
			if h.id == game:
				sha = h.sha1
	main.selected_rom = sha
	main._fit_scale()
	return main


func screen_of(main: Node) -> Node:
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			return ch
	return null


func shot(name: String) -> void:
	for i in 6:
		await process_frame
	await RenderingServer.frame_post_draw
	count += 1
	root.get_texture().get_image().save_png(out_dir.path_join("why-%s-%s.png" % [name, tag]))


# Section `sec` of the Common page open (the others closed), scrolled to its header; `id` (a row inside it) is brought into view
func open_section(s: Node, sec: String, id := "") -> void:
	var page := Settings.PAGE_COMMON
	s.show_page(page)
	for l in "ABCDEFGHIJ":
		if s.secs.has("%s|%s" % [page, l]):
			s.cfg.set_value(s.UI_SECTION, s._ui_key(page, l), l != sec)
	s._apply_filter(page)
	for k in 6:
		await process_frame
	var sc: ScrollContainer = s.tabs.get_node(page)
	var node: Control = s.secs["%s|%s" % [page, sec]].node
	var target: Control = node
	if id != "" and s.rows.has(id):
		target = s.rows[id].node
	sc.scroll_vertical = maxi(0, int(target.global_position.y - sc.global_position.y) + sc.scroll_vertical - 12)
	for k in 4:
		await process_frame


func together() -> void:
	var main = await new_main()
	main._open_slot_settings()
	await process_frame
	var s = screen_of(main)
	var st: Settings = s.settings
	await open_section(s, "A", "siblings")
	await shot("A-siblings")
	var pick := "siblings"
	if game == "rr41":
		pick = "own_text_speed"
		await open_section(s, "I", pick)
		await shot("I-text-speed")
	var e := st.entry(pick)
	var v: Variant = null
	for pair in e.get("values", []):
		if pair[0] != e.default and st.why(pick, pair[0]) != "" or (pair[0] != e.default and st.is_hidden(pick)) or (pair[0] != e.default and st.unavailable.has(pick)):
			v = pair[0]
			break
	if v != null:
		s._commit(s.rows[pick], v)
		await shot("popup-" + pick)
		ChoiceDialog.reset()
		s._commit(s.rows[pick], e.default)
		ChoiceDialog.reset()
	await open_section(s, "J", "randomizer" if game != "bpee" else "rnd_seed")
	await shot("J-challenges")
	var tagb: Node = s.find_child("why_randomizer", true, false)
	if tagb != null:
		tagb.pressed.emit()
		await shot("popup-randomizer")
		ChoiceDialog.reset()
	await drop(main)


func alone() -> void:
	var main = await new_main()
	main._open_slot_settings()
	await process_frame
	var s = screen_of(main)
	s.set_slot(2)
	for k in 6:
		await process_frame
	await open_section(s, "J", "soul_link")
	await shot("alone-J")
	await open_section(s, "A")
	await shot("alone-A")
	await drop(main)


func drop(main: Node) -> void:
	ChoiceDialog.reset()
	if main.relay != null:
		main.relay.stop()
	main.queue_free()
	await process_frame
	await process_frame
