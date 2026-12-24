# SPDX-License-Identifier: GPL-3.0-or-later

# Run by portal/cp-index.test.mjs: the checkpoint index after a cut write (lua/lib/checkpoint.lua leaves index.json, .tmp and .bak) as the
# app's own screens, its report and its restore read it. Prints "CPI name=ok|FAIL".
extends SceneTree

const RomLibrary := preload("res://rom_library.gd")
const HackLibrary := preload("res://hack_library.gd")
const ReportBundle := preload("res://report_bundle.gd")
const SavesScreen := preload("res://saves_screen.gd")
const MyGames := preload("res://my_games.gd")

const SHA := "00112233445566778899aabbccddeeff00112233"
const ID := "0a1b2c3d-1"
const ID2 := "0a1b2c3d-2"
var base := "user://check_cp_index"
var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("CPI %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func put(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func index(id: String) -> String:
	return JSON.stringify({"v": 1, "pairs": {"pairA": {"seq": 1, "auto": [{"id": id, "t": 100}], "slots": {}}}})


func wipe(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		wipe(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)


func _initialize() -> void:
	wipe(base)
	var lib := RomLibrary.new()
	lib.dir = base.path_join("roms")
	lib.saves_dir = base.path_join("saves")
	lib.backups_dir = base.path_join("slot_backups")
	lib.checkpoints_dir = base.path_join("checkpoints")
	var cp: String = lib.checkpoints_path(SHA)
	put(cp.path_join(ID + ".ss"), "one")
	put(cp.path_join(ID2 + ".ss"), "two")

	var shown := func() -> String:
		var v := SavesScreen.disk_view(cp)
		return "" if v.is_empty() or v.auto.is_empty() else str(v.auto[0].id)
	var pairs := func() -> bool: return MyGames.pairs_of(lib, SHA, 1).has("pairA")

	put(cp.path_join("index.json"), '{"v":1,"pai')
	put(cp.path_join("index.json.bak"), index(ID))
	ok("cut_index_shows_the_bak", shown.call() == ID, shown.call())
	ok("cut_index_keeps_the_pair", pairs.call())
	put(cp.path_join("index.json.tmp"), index(ID2))
	ok("the_tmp_is_newer_than_the_bak", shown.call() == ID2, shown.call())
	DirAccess.remove_absolute(cp.path_join("index.json"))
	DirAccess.remove_absolute(cp.path_join("index.json.tmp"))
	ok("no_index_shows_the_bak", shown.call() == ID and pairs.call(), shown.call())

	var b := ReportBundle.new(lib, HackLibrary.new())
	b.config_path = base.path_join("portal.cfg")
	b.selected = SHA
	var files: Dictionary = b.gather()
	var key := "checkpoints/%s/index.json" % SHA
	ok("report_carries_the_readable_index", files.has(key) and files[key].get_string_from_utf8() == index(ID))
	put(cp.path_join("index.json"), '{"v":1,"pai')
	files = b.gather()
	ok("report_replaces_a_cut_index", files.has(key) and files[key].get_string_from_utf8() == index(ID))

	put(cp.path_join("index.json.tmp"), index(ID2))
	b._clear_checkpoints(cp)
	ok("a_restore_leaves_no_old_copy_of_the_index", Array(DirAccess.get_files_at(cp)).is_empty(), str(DirAccess.get_files_at(cp)))
	wipe(base)
	print("CPI done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)
