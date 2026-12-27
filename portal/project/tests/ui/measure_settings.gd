# SPDX-License-Identifier: GPL-3.0-or-later

# A measure, not a check: every option the Settings screen offers, where it is and what it costs to reach it (taps from the moment
# Settings opens, and screens to scroll). One JSON line per card. Run by hand: `godot --headless --path . --script
# res://tests/ui/measure_settings.gd`; MEASURE_OUT is the file it writes.
extends "res://tests/ui/ui_base.gd"

const OptionMeta := preload("res://option_meta.gd")
const VIEWS := [["phone", Vector2(360, 740)], ["pc", Vector2(1366, 768)]]


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	OS.set_environment("COOP_PORTAL_LANG", "en")
	Lang.set_code("en")
	var out := FileAccess.open(OS.get_environment("MEASURE_OUT"), FileAccess.WRITE)
	for v in VIEWS:
		for scope in ["lobby", "save"]:
			await measure(v, scope, out)
	out.close()
	ok("measured", true)
	finish_run()


func measure(v: Array, scope: String, out: FileAccess) -> void:
	var pv := probe_view(v[1])
	var main = load("res://main.tscn").instantiate()
	pv[1].add_child(main)
	await settle_layout()
	if scope == "lobby":
		main._open_settings()
	else:
		main._open_slot_settings()
	await settle_layout()
	var s: Node = settings_screen_of(main)
	if s == null:
		ok("%s_%s_opens" % [v[0], scope], false)
		pv[0].queue_free()
		return
	var first: String = s._nav._page_at(s.tabs.current_tab)
	var compact: bool = s._compact
	s.set_level("basic")
	var taps := {}
	for c in s._nav._cards():
		var cat: String = s._nav._cat_of(str(c.page))
		var pages: Array = s.CAT_PAGES.get(cat, [])
		var n := 0
		if compact or s._nav._cat_of(first) != cat:
			n += 1
		if pages.find(str(c.page)) > 0:
			n += 2 if compact else 1
		var sec: String = s._nav._section_of(c.key)
		if sec != "" and s._collapsed(c.page, sec):
			n += 1
		if not s._nav._level_ok(c.key):
			n += 2
		taps[c.key] = n
	s.set_level("advanced")
	for was_card in s._nav._cards():
		var c: Dictionary = was_card
		var sec: String = s._nav._section_of(c.key)
		s.show_page(str(c.page))
		var was: bool = sec != "" and s._collapsed(c.page, sec)
		if was:
			s._toggle_section(c.page, sec)
		await process_frame
		await process_frame
		if not is_instance_valid(c.node): # the page was drawn again when it opened
			c = s._nav._cards().filter(func(x): return x.key == was_card.key)[0]
		var sc: ScrollContainer = s.tabs.get_node(NodePath(str(c.page)))
		var y: float = c.node.get_global_rect().position.y - sc.get_global_rect().position.y + sc.scroll_vertical
		var row := {"view": v[0], "scope": scope, "page": str(c.page), "cat": s._nav._cat_of(str(c.page)), "section": sec, "key": c.key, "label": c.label,
			"desc": str(c.get("desc", "")), "level": OptionMeta.level_of(c.key) if OptionMeta.has(c.key) else "basic", "taps": taps.get(c.key, -1),
			"screens": snappedf(y / maxf(sc.size.y, 1.0), 0.1), "said": texts_of(c.node)}
		out.store_line(JSON.stringify(row))
		if was:
			s._toggle_section(c.page, sec)
	pv[0].queue_free()
	await process_frame


func texts_of(n: Node) -> Array:
	var out: Array = []
	for l: Label in find_all(n, "Label", []):
		if l.text != "":
			out.append(l.text)
	return out
