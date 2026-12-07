# SPDX-License-Identifier: GPL-3.0-or-later

# NIGHT-apk: writes the Lua client exactly as the Android export packs it (addons/local_hotspot/lua_bundle.gd, the same list plugin.gd
# adds as res://lua_bundle/) into a scratch folder, for a private test, which then checks the list and runs the client's ROM
# selection (lua/lib/romselect.lua) on that folder. Not part of check.mjs.
# Args after "--": --out=DIR (created; must not exist yet). Prints "LUABUNDLE key=value" lines; exit 0 when the folder was written.
extends SceneTree

const BetaScope := preload("res://beta_scope.gd")

const LuaBundle := preload("res://addons/local_hotspot/lua_bundle.gd")


func _initialize() -> void:
	BetaScope.active = false # this check covers what the code keeps, not the public release's offer (BetaScope; the offer is pinned in ui/check_ui_core.gd beta_scope_checks)
	var out := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	if out == "" or DirAccess.dir_exists_absolute(out):
		printerr("LUABUNDLE usage: --out=DIR (a folder that does not exist yet)")
		quit(2)
		return
	var lua := ProjectSettings.globalize_path("res://").path_join("../../lua").simplify_path()
	var files := LuaBundle.files(lua)
	for rel in files:
		var to := out.path_join(rel)
		DirAccess.make_dir_recursive_absolute(to.get_base_dir())
		var f := FileAccess.open(to, FileAccess.WRITE)
		if f == null:
			printerr("LUABUNDLE cannot write %s" % to)
			quit(1)
			return
		f.store_buffer(FileAccess.get_file_as_bytes(lua.path_join(rel)))
		f.close()
	print("LUABUNDLE skipped=%s" % ",".join(LuaBundle.skipped_dirs()))
	print("LUABUNDLE files=%d" % files.size())
	quit(0)
