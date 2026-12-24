# SPDX-License-Identifier: GPL-3.0-or-later

## A damaged or hand-edited portal.cfg: every section and every setting id the code names gets values of any type, the app starts and
## Settings opens. The caller (settings-junk.test.mjs) fails on any script error in the output. Args: <seed>.
extends SceneTree

const ROUNDS := 2


func _initialize() -> void:
	await process_frame
	var path := OS.get_environment("COOP_PORTAL_CFG")
	seed(int(OS.get_cmdline_user_args()[0]))
	var odd := ["zzz", -7, 999999999, 3.5, NAN, true, [], [1, "a", null], {}, {"a": 1}, "", Color.RED, Vector2(1, 2), "../../x", "é".repeat(300)]
	var sections := {}
	var ids := {}
	var in_section := RegEx.create_from_string("SECTION[A-Z_]*\\s*:?=\\s*\"([a-z_0-9]+)\"")
	var in_id := RegEx.create_from_string("(?:\"id\":\\s*|_KEY[A-Z_]*\\s*:?=\\s*|get_value\\([^,()]+,\\s*)\"([a-z_0-9]+)\"")
	for file in _sources("res://"):
		var text := FileAccess.get_file_as_string(file)
		for m in in_section.search_all(text):
			sections[m.get_string(1)] = true
		for m in in_id.search_all(text):
			ids[m.get_string(1)] = true
	print("JUNK names=%s" % ("ok" if sections.size() >= 15 and ids.size() >= 200 else "FAIL"), " %d sections, %d ids" % [sections.size(), ids.size()])
	for round_n in ROUNDS:
		var cfg := ConfigFile.new()
		for s: String in sections:
			for id: String in ids:
				if randf() < 0.5:
					cfg.set_value(s, id, odd.pick_random())
		cfg.save(path)
		await _start("junk_values_%d" % round_n)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("[portal]\nlang=\"es\"\n[touch\n\u0001\u0002 = = {{{\n")
	f.close()
	await _start("broken_file")
	print("JUNK done")
	quit(0)


func _start(label: String) -> void:
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 6:
		await process_frame
	main.call("_open_settings")
	for i in 4:
		await process_frame
	print("JUNK %s=%s" % [label, "ok" if not main.lobby.visible else "FAIL"])
	main.queue_free()
	for i in 2:
		await process_frame


func _sources(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		if d not in ["tests", "bin"] and not d.begins_with("."):
			out.append_array(_sources(dir.path_join(d)))
	return out
