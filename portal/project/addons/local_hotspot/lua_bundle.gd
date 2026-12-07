# SPDX-License-Identifier: GPL-3.0-or-later

extends RefCounted

const RomHacks := preload("res://rom_hacks.gd")


static func skipped_dirs() -> PackedStringArray:
	var out := PackedStringArray(["test"])
	for h: Dictionary in RomHacks.HACKS:
		if h.get("playable", true) == false:
			out.append("data/" + str(h["id"]))
	return out


# Every .lua file of lua_root that ships, as paths relative to lua_root ("coop_main.lua", "lib/coop.lua", ...).
static func files(lua_root: String) -> PackedStringArray:
	var out := PackedStringArray()
	_collect(lua_root, "", skipped_dirs(), out)
	return out


static func _collect(root: String, rel: String, skip: PackedStringArray, out: PackedStringArray) -> void:
	var dir := root.path_join(rel) if rel != "" else root
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".lua"):
			out.append(rel.path_join(f) if rel != "" else f)
	for d in DirAccess.get_directories_at(dir):
		var sub := rel.path_join(d) if rel != "" else d
		if not sub in skip:
			_collect(root, sub, skip, out)
