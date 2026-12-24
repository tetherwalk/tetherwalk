# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree
# A save that cannot be read stays out of the report (report_bundle.gd): packed as an empty file, restoring the report would write
# that empty file over the player's save. Run: node --test portal/report-unreadable.test.mjs

const ReportBundle := preload("res://report_bundle.gd")
const RomLibrary := preload("res://rom_library.gd")


func _initialize() -> void:
	var scratch := ProjectSettings.globalize_path("user://ru-" + str(OS.get_process_id()))
	var lib := RomLibrary.new()
	lib.saves_dir = scratch.path_join("saves")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	var good: String = lib.saves_dir.path_join("a".repeat(40) + ".sav")
	var bad: String = lib.saves_dir.path_join("b".repeat(40) + ".sav")
	for p in [good, bad]:
		var f := FileAccess.open(p, FileAccess.WRITE)
		f.store_string("saved game")
		f.close()
	FileAccess.set_unix_permissions(bad, 0)
	if FileAccess.open(bad, FileAccess.READ) != null:
		print("RU skip=ok a file cannot be made unreadable here")
		quit(0)
		return
	var b := ReportBundle.new(lib)
	b.config_path = scratch.path_join("portal.cfg")
	var cfg := FileAccess.open(b.config_path, FileAccess.WRITE)
	cfg.store_string("[rom]\nsha1=\"x\"\n")
	cfg.close()
	FileAccess.set_unix_permissions(b.config_path, 0)
	var files := b.gather()
	var cfg_left: bool = not files.has("portal.cfg") # packed empty, a restore would write that over the settings
	print("RU unreadable_settings_left_out=%s" % ("ok" if cfg_left else "FAIL"))
	var kept: bool = files.has("saves/" + good.get_file())
	var left: bool = not files.has("saves/" + bad.get_file())
	print("RU readable_save_kept=%s" % ("ok" if kept else "FAIL"))
	print("RU unreadable_save_left_out=%s" % ("ok" if left else "FAIL"))
	FileAccess.set_unix_permissions(bad, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	quit(0 if kept and left and cfg_left else 1)
