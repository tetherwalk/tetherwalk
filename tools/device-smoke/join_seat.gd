# SPDX-License-Identifier: GPL-3.0-or-later

# Device smoke: a headless Linux seat that joins a Local game by its relay address (the join path of the Local game screen with no code).
# Run: godot --headless --path portal/project --script <this file> -- --rom=PATH --server=127.0.0.1:7777 [--secs=40]
# For the Android test the emulator's relay port is reached with `adb forward`. Prints "JS name=ok|FAIL" lines and "JS done failed=N".
extends SceneTree

const Portal := preload("res://portal.gd")
const BetaScope := preload("res://beta_scope.gd")

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("JS %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _init() -> void:
	BetaScope.active = false
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	run(a)


func run(a: Dictionary) -> void:
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var imported: Dictionary = main.library.import_file(a.get("rom", ""))
	ok("rom_imported", imported.has("sha1"), str(imported))
	if not imported.has("sha1"):
		print("JS done failed=%d" % failed)
		quit(1)
		return
	main.selected_rom = imported.sha1
	main._play(Portal.ANY_ROOM, a.get("server", "127.0.0.1:7777"), true)
	ok("core_started", main.core != null)
	var secs := int(a.get("secs", "40"))
	var end := Time.get_ticks_msec() + secs * 1000
	var joined := false
	while Time.get_ticks_msec() < end:
		await process_frame
		OS.delay_msec(5)
		if main.status.get("in_room", false):
			joined = true
			break
	ok("joined_the_room", joined, str(main.status).substr(0, 200))
	# frames: the engine keeps running the core while in the room; hold it for a few seconds and see it is still in the room
	var hold := Time.get_ticks_msec() + int(a.get("hold", "8")) * 1000
	var still := true
	while Time.get_ticks_msec() < hold:
		await process_frame
		OS.delay_msec(5)
		if not main.status.get("in_room", false):
			still = false
	ok("still_in_room_after_hold", still, str(main.status).substr(0, 200))
	print("JS status %s" % JSON.stringify(main.status).substr(0, 400))
	print("JS done failed=%d" % failed)
	quit(1 if failed > 0 else 0)
