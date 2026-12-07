# SPDX-License-Identifier: GPL-3.0-or-later

# Builds a report bundle of a ROM hack through the portal's own code (report_bundle.gd), headless: check_bundle.gd for a game that is
# a hack's patched image. Used by portal/report-hacks.test.mjs. Not part of check.mjs.
# Args after "--": --src=DIR (holds sav.bin, index.json and solo-1.ss) --sha=IMAGE_SHA1 --id=HACK_ID --base=BASE_SHA1 --patch=PATCH_SHA1 --out=ZIP_PATH.
# Prints "BUNDLE key=value" lines; exit 0 when the zip was written. Uses only user:// (the test points XDG_DATA_HOME at a scratch folder).
extends SceneTree

const BetaScope := preload("res://beta_scope.gd")

const ReportBundle := preload("res://report_bundle.gd")
const RomLibrary := preload("res://rom_library.gd")
const HackLibrary := preload("res://hack_library.gd")


func say(k: String, v) -> void:
	print("BUNDLE %s=%s" % [k, str(v)])


func put(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


func _initialize() -> void:
	BetaScope.active = false # this check covers what the code keeps, not the public release's offer (BetaScope; the offer is pinned in ui/check_ui_core.gd beta_scope_checks)
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	var src: String = a.get("src", "")
	var sha: String = a.get("sha", "")
	var out: String = a.get("out", "")
	if src == "" or sha.length() != 40 or out == "" or a.get("id", "") == "":
		say("error", "usage: --src=DIR --sha=IMAGE_SHA1 --id=HACK --base=SHA1 --patch=SHA1 --out=ZIP")
		quit(2)
		return
	var lib := RomLibrary.new()
	lib.dir = "user://bt6a_roms"
	lib.saves_dir = "user://bt6a_saves"
	lib.checkpoints_dir = "user://bt6a_cps"
	var hacks := HackLibrary.new()
	hacks.index_dir = "user://bt6a_hacks"
	var cfg := ConfigFile.new()
	cfg.set_value("hack", "id", a.id)
	cfg.set_value("hack", "base", a.get("base", ""))
	cfg.set_value("hack", "patch", a.get("patch", ""))
	DirAccess.make_dir_recursive_absolute(hacks.index_dir)
	preload("res://portal.gd").save_cfg(cfg, "%s/%s.cfg" % [hacks.index_dir, sha])
	put(lib.save_path(sha), FileAccess.get_file_as_bytes(src.path_join("sav.bin")))
	put(lib.checkpoints_path(sha).path_join("index.json"), FileAccess.get_file_as_bytes(src.path_join("index.json")))
	put(lib.checkpoints_path(sha).path_join("solo-1.ss"), FileAccess.get_file_as_bytes(src.path_join("solo-1.ss")))
	put("user://bt6a_portal.cfg", "[net]\nname=\"tester\"\n".to_utf8_buffer())
	var b := ReportBundle.new(lib, hacks)
	b.config_path = "user://bt6a_portal.cfg"
	b.selected = sha
	b.partner_build = 41
	b.reports_dir = "user://bt6a_reports"
	var r := b.build()
	if r.has("error"):
		say("error", r.error)
		quit(1)
		return
	put(out, FileAccess.get_file_as_bytes(r.path))
	say("name", r.name)
	say("bytes", r.bytes)
	say("written", true)
	quit(0)
