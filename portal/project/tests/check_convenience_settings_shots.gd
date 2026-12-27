# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Settings := preload("res://settings.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const Lang := preload("res://lang.gd")

const SETTLE_FRAMES := 5

class FakePlugin extends RefCounted:
	signal started(ssid: String, password: String)
	signal failed(reason: String)
	signal stopped
	signal scanned(text: String)
	signal scan_failed(reason: String)
	signal wifi_joined(gateway: String)
	signal wifi_failed(reason: String)

	func scan() -> void:
		pass

	func join_wifi(_ssid: String, _password: String, _security: String) -> void:
		pass

	func gateway() -> String:
		return ""

	func start() -> void:
		pass

	func release_wifi() -> void:
		pass


var out_dir := ""
var hack_id := ""
var info := {}
var tag := ""
var rows := {}
var count := 0
var mode := "together"


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	hack_id = OS.get_environment("COOP_C5_HACK")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	if out_dir == "" or hack_id == "" or not parsed is Dictionary:
		printerr("check_convenience_settings_shots: run it through node portal/convenience-settings-shots.mjs")
		quit(2)
		return
	info = parsed
	tag = "%s-%s" % [hack_id, info.get("tag", "profile")]
	DirAccess.make_dir_recursive_absolute(out_dir)
	for i in 10:
		await process_frame
	await together_pages()
	await alone_page()
	await cheat_dialogs()
	var f := FileAccess.open(out_dir.path_join("rows-%s.json" % tag), FileAccess.WRITE)
	f.store_string(JSON.stringify(rows, "  "))
	f.close()
	print("C5SHOTS done %d png in %s" % [count, out_dir])
	quit(0)


func new_main() -> Node:
	var main = load("res://main.tscn").instantiate()
	main.hotspot = FakePlugin.new()
	root.add_child(main)
	await process_frame
	main.touch = true
	var sha := ""
	for h in main.hacks.hacks:
		if h.id == hack_id:
			sha = h.sha1
	main.selected_rom = sha
	return main


func screen_of(main: Node) -> Node:
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			return ch
	return null


func shot(name: String) -> void:
	for i in SETTLE_FRAMES:
		await process_frame
	await RenderingServer.frame_post_draw
	count += 1
	root.get_texture().get_image().save_png(out_dir.path_join("%s-%s-%02d.png" % [name, tag, count]))


func ids_of(s: Node, page: String) -> Array:
	var ids := []
	for e in s.settings.live_entries(page):
		ids.append(e.id)
	return ids


# One page, one screenful at a time from the top to the end
func page_shots(s: Node, page: String, prefix: String) -> void:
	s.show_page(page)
	for k in SETTLE_FRAMES:
		await process_frame
	rows["%s|%s" % [prefix, page]] = ids_of(s, page)
	var sc: ScrollContainer = s.tabs.get_node(page)
	sc.scroll_vertical = 0
	await shot("%s-%s" % [prefix, page.to_lower().replace(" ", "-")])
	var guard := 0
	while guard < 40:
		guard += 1
		var bar := sc.get_v_scroll_bar()
		var before := sc.scroll_vertical
		if before >= int(bar.max_value - bar.page) - 1:
			break
		sc.scroll_vertical = before + int(sc.size.y * 0.85)
		for k in 3:
			await process_frame
		if sc.scroll_vertical == before:
			break
		await shot("%s-%s" % [prefix, page.to_lower().replace(" ", "-")])


# One section of the Common page open, the others collapsed, from its header to its end, a screenful at a time
func section_shots(s: Node, sec: String) -> void:
	var page := Settings.PAGE_COMMON
	s.show_page(page)
	for id in ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "L"]:
		if s.secs.has("%s|%s" % [page, id]):
			s.cfg.set_value(s.UI_SECTION, s._ui_key(page, id), id != sec)
	s._apply_filter(page)
	for k in SETTLE_FRAMES:
		await process_frame
	var node: Control = s.secs["%s|%s" % [page, sec]].node
	var sc: ScrollContainer = s.tabs.get_node(page)
	var guard := 0
	var start := int(node.global_position.y - sc.global_position.y) + sc.scroll_vertical - 6
	sc.scroll_vertical = maxi(0, start)
	for k in 3:
		await process_frame
	var end_y := start + int(node.size.y)
	while guard < 12:
		guard += 1
		await shot("%s-section-%s" % [mode, sec])
		if sc.scroll_vertical + sc.size.y >= end_y + 6:
			break
		var before := sc.scroll_vertical
		sc.scroll_vertical = before + int(sc.size.y * 0.85)
		for k in 3:
			await process_frame
		if sc.scroll_vertical == before:
			break


func together_pages() -> void:
	var main = await new_main()
	main._open_slot_settings()
	await process_frame
	var s = screen_of(main)
	rows["lacks"] = s.settings.lacks
	for page in [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_CHEATS, Settings.PAGE_MYGAME]:
		await page_shots(s, page, "together")
	for sec in ["F", "G", "H", "I", "J", "L"]:
		await section_shots(s, sec)
	await drop(main)


# The player's own game (save slot 2): the pair-only rows are locked, with the reason said
func alone_page() -> void:
	var main = await new_main()
	main._open_slot_settings()
	await process_frame
	var s = screen_of(main)
	s.set_slot(2)
	for k in SETTLE_FRAMES:
		await process_frame
	rows["alone|unavailable"] = s.settings.unavailable.keys() if "unavailable" in s.settings else []
	s.show_page(Settings.PAGE_COMMON)
	var sc: ScrollContainer = s.tabs.get_node(Settings.PAGE_COMMON)
	sc.scroll_vertical = 0
	mode = "alone"
	await section_shots(s, "J")
	await section_shots(s, "A")
	await drop(main)


func cheat_dialogs() -> void:
	var main = await new_main()
	main._open_slot_settings(0, Settings.PAGE_CHEATS)
	await process_frame
	var s = screen_of(main)
	var edit: LineEdit = find_all(s.tabs.get_child(2), "LineEdit", [])[0]
	edit.text = "enable cheat mode"
	edit.text_changed.emit(edit.text)
	var go: Button = null
	for b in find_all(s.tabs.get_child(2), "Button", []):
		if b.text == Lang.t("Enable cheat mode..."):
			go = b
	if go != null:
		go.pressed.emit()
		await shot("dialog-cheat-warning")
	await drop(main)


func find_all(n: Node, cls: String, out: Array) -> Array:
	if n.is_class(cls):
		out.append(n)
	for c in n.get_children():
		find_all(c, cls, out)
	return out


func drop(main: Node) -> void:
	ChoiceDialog.reset()
	if main.relay != null:
		main.relay.stop()
	main.queue_free()
	await process_frame
	await process_frame
