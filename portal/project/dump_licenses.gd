# SPDX-License-Identifier: GPL-3.0-or-later

## Used by portal/export.sh: writes Godot's own licence text (and the licences of what Godot bundles) to a file.
## Usage: godot --headless --path portal/project --script res://dump_licenses.gd -- OUT_FILE
extends SceneTree


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("usage: -- OUT_FILE")
		quit(1)
		return
	var f := FileAccess.open(args[0], FileAccess.WRITE)
	if f == null:
		push_error("cannot write " + args[0])
		quit(1)
		return
	f.store_string(Engine.get_license_text() + "\n\n")
	for part in Engine.get_license_info().keys():
		f.store_string("---- %s ----\n%s\n\n" % [part, Engine.get_license_info()[part]])
	quit(0)
