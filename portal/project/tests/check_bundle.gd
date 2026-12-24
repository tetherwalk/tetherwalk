# SPDX-License-Identifier: GPL-3.0-or-later

# Builds a report bundle through the portal's own code (report_bundle.gd), headless, for portal/report-bundle.test.mjs, which then opens
# it with tools/report-load.mjs. Not part of check.mjs.
# Args after "--": --src=DIR (holds sav.bin, index.json and solo-1.ss to place in a scratch library) --sha=GAME_SHA1 --out=ZIP_PATH.
# Prints "BUNDLE key=value" lines; exit 0 when the zip was written. Uses only user:// (the test points XDG_DATA_HOME at a scratch folder).
extends SceneTree

const BetaScope := preload("res://beta_scope.gd")

const ReportBundle := preload("res://report_bundle.gd")
const RomLibrary := preload("res://rom_library.gd")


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
	if src == "" or sha.length() != 40 or out == "":
		say("error", "usage: --src=DIR --sha=SHA1 --out=ZIP")
		quit(2)
		return
	var lib := RomLibrary.new()
	lib.dir = "user://bt3_roms"
	lib.saves_dir = "user://bt3_saves"
	lib.checkpoints_dir = "user://bt3_cps"
	put(lib.save_path(sha), FileAccess.get_file_as_bytes(src.path_join("sav.bin")))
	put(lib.checkpoints_path(sha).path_join("index.json"), FileAccess.get_file_as_bytes(src.path_join("index.json")))
	put(lib.checkpoints_path(sha).path_join("solo-1.ss"), FileAccess.get_file_as_bytes(src.path_join("solo-1.ss")))
	put("user://bt3_portal.cfg", ("[net]\nname=\"tester\"\n[friends]\nlist=[{\n\"name\": \"Ana\",\n\"secret\": \"%s\",\n\"server\": \"tls://x:443\"\n}]\n" % "ab".repeat(32)).to_utf8_buffer())
	var b := ReportBundle.new(lib)
	b.config_path = "user://bt3_portal.cfg"
	b.selected = sha
	b.partner_build = 41 # The partner build the status line told
	b.reports_dir = "user://bt3_reports"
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
