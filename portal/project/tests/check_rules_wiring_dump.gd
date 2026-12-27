# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Portal := preload("res://portal.gd")
const Settings := preload("res://settings.gd")
const RomHacks := preload("res://rom_hacks.gd")


func _init() -> void:
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	var secs: PackedStringArray = str(a.get("sections", "I,J")).split(",")
	var s := Settings.new()
	var want := {}
	for e in s.catalog:
		if e.group != "rules" or not e.live or not secs.has(e.get("section", "")):
			continue
		var v: Variant
		match Settings.kind_of(e):
			"bool":
				v = not e.default
			"choice":
				v = e.default
				for pair in e.values:
					if pair[0] != e.default:
						v = pair[0]
						break
			_:
				v = Settings.clamp_number(e, e.max if e.max != e.default else e.min)
		s.values[e.id] = v
		want[e.id] = v
	var cfg := ConfigFile.new()
	s.save_to(cfg)
	var s2 := Settings.new()
	s2.load_from(cfg)
	var rows := {}
	for id in want:
		var one: Dictionary = {}
		one[id] = s2.for_client().rules[id]
		rows[id] = {"want": want[id], "got": s2.values[id], "lua": Portal.rules_call(one)}
	var hidden := {}
	var page := {}
	for h in RomHacks.HACKS:
		if h.id in ["rr41"]:
			hidden[h.id] = h.get("lacks", [])
			s2.lacks = h.get("lacks", [])
			var ids := []
			for p in [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_MYGAME]:
				for e in s2.live_entries(p):
					ids.append(e.id)
			page[h.id] = ids
	var f := FileAccess.open(str(a.get("out", OS.get_temp_dir().path_join("aud-wiring.json"))), FileAccess.WRITE)
	f.store_string(JSON.stringify({"rows": rows, "all_lua": Portal.rules_call(s2.for_client().rules), "hidden": hidden, "page": page}))
	f.close()
	quit(0)
