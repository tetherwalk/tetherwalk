# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Settings := preload("res://settings.gd")
const RomHacks := preload("res://rom_hacks.gd")

const SETTLE_FRAMES := 4

var out_dir := ""
var tag := ""
var info := {}


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	if OS.get_environment("COOP_PORTAL_CFG") == "" or out_dir == "" or not parsed is Dictionary:
		printerr("check_hack_settings_shots: run it through node portal/common-settings-shots.mjs")
		quit(2)
		return
	info = parsed
	tag = str(info.get("tag", "rr41"))
	DirAccess.make_dir_recursive_absolute(out_dir)
	for i in 10:
		await process_frame
	await run()
	quit(0)


func hack_of(id: String) -> Dictionary:
	for h in RomHacks.HACKS:
		if h.id == id:
			return h
	return {}


func shot(file: String) -> void:
	for i in SETTLE_FRAMES:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out_dir.path_join(file))


func run() -> void:
	var h := hack_of(tag)
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.touch = info.get("touch", false)
	main.selected_rom = h.sha1
	main._open_slot_settings(0, Settings.PAGE_COMMON)
	for i in 6:
		await process_frame
	var st = main.settings
	var shown: Array = st.live_entries(Settings.PAGE_COMMON).map(func(e): return e.id)
	var rows := []
	for e in st.catalog:
		if e.page != Settings.PAGE_COMMON or not str(e.get("section", "")) in ["A", "B", "C", "D", "E"]:
			continue
		rows.append({"id": e.id, "section": e.section, "label": e.label, "live": e.live, "shown": shown.has(e.id), "lacks": st.lacks.has(e.id),
			"unavailable": st.unavailable.get(e.id, ""), "default": str(e.default)})
	# what goes out for a row that is hidden or unavailable: its default, even if a stored value says otherwise
	var leak := []
	for e in st.catalog:
		if e.group != "rules" and e.group != "root":
			continue
		if not (st.lacks.has(e.id) or st.unavailable.has(e.id)):
			continue
		var saved: Variant = st.values[e.id]
		var alt: Variant = null
		if e.has("values") and e.values.size() > 1:
			alt = e.values[1][0] if str(e.values[0][0]) == str(e.default) else e.values[0][0]
		if alt == null:
			continue
		st.values[e.id] = alt
		var fc: Dictionary = st.for_client()
		var sent: Variant = fc.rules.get(e.id, fc.options.get(e.id))
		if str(sent) != str(e.default):
			leak.append({"id": e.id, "stored": str(alt), "sent": str(sent)})
		st.values[e.id] = saved
	var f := FileAccess.open(out_dir.path_join("rows-%s.json" % tag), FileAccess.WRITE)
	f.store_string(JSON.stringify({"tag": tag, "lacks": st.lacks, "unavailable": st.unavailable.keys(), "rows": rows, "leaks": leak}, "  "))
	f.close()
	var s: Node = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			s = ch
	var scroll: ScrollContainer = s.tabs.get_node(Settings.PAGE_COMMON)
	# the page starts with every section collapsed (more than OPEN_MAX rows): open A to E, the ones this lane audits, and close the rest
	for sid in ["A", "B", "C", "D", "E"]:
		if s._collapsed(Settings.PAGE_COMMON, sid):
			s._toggle_section(Settings.PAGE_COMMON, sid)
	for i in 6:
		await process_frame
	var n := 0
	var seen := FileAccess.open(out_dir.path_join("visible-%s.txt" % tag), FileAccess.WRITE)
	while true:
		n += 1
		await shot("settings-%s-%02d.png" % [tag, n])
		seen.store_line("settings-%s-%02d.png | %s" % [tag, n, " ; ".join(visible_texts(scroll))])
		var before := scroll.scroll_vertical
		scroll.scroll_vertical = before + int(scroll.size.y * 0.85)
		for i in 3:
			await process_frame
		if scroll.scroll_vertical == before or n >= 40:
			break
	seen.close()
	print("C4SHOTS %s %d png, rows %d, leaks %d" % [tag, n, rows.size(), leak.size()])


# the labels, buttons and check boxes whose rectangle lies inside the scroll viewport (shortened), so the index of the PNGs says what each shows
func visible_texts(scroll: ScrollContainer) -> Array:
	var out := []
	var view := scroll.get_global_rect()
	var stack: Array = [scroll]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if not (n is Label or n is Button) or not n.is_visible_in_tree():
			continue
		var t := str(n.text).strip_edges().replace("\n", " ")
		var r: Rect2 = n.get_global_rect()
		if t == "" or r.position.y < view.position.y or r.end.y > view.end.y:
			continue
		out.append([r.position.y, t.substr(0, 48)])
	out.sort_custom(func(a, b): return a[0] < b[0])
	return out.map(func(x): return x[1])
