# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree
# Closing the app: once main.gd _close() ran (the core is unloaded, so get_image() is null) the frames that still come before the
# process ends must neither touch the core nor hand a null picture to the phone server (that printed "Invalid image" and a script
# error at every quit with a phone connected). Headless, no ROM: a stub stands in for the core.
# Prints "EXIT name=ok|FAIL detail" and "EXIT done failed=N". COOP_PORTAL_CFG must point at a scratch cfg.

const Seats := preload("res://seats.gd")
const BetaScope := preload("res://beta_scope.gd")
const PhoneServer := preload("res://phone_server.gd")

var failed := 0


class StubCore extends RefCounted:
	var calls := 0
	func set_keys(_m) -> void:
		calls += 1
	func get_image():
		calls += 1
		return null
	func unload() -> void:
		pass
	func run_lua(_s) -> void:
		pass


func ok(name: String, cond: bool, detail := "") -> void:
	print("EXIT %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _init() -> void:
	BetaScope.active = false
	var scratch := ProjectSettings.globalize_path("user://exit-close-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	var srv := PhoneServer.new(41)
	ok("push_null_picture_is_dropped", srv.push_picture(null) == false)
	ok("push_empty_picture_is_dropped", srv.push_picture(Image.new()) == false)
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	var stub := StubCore.new()
	first.core = stub
	first._close()
	ok("close_marks_the_shell_closed", first.closed)
	first._process(0.016)
	ok("frame_after_close_leaves_the_core_alone", stub.calls == 0, str(stub.calls))
	first.core = null
	# The two-player shell takes the first window out of the tree and puts it back: it must keep running frames
	var moved: Node = load("res://main.tscn").instantiate()
	root.add_child(moved)
	await process_frame
	root.remove_child(moved)
	root.add_child(moved)
	ok("moved_window_is_not_closed", not moved.closed)
	print("EXIT done failed=%d" % failed)
	quit(1 if failed else 0)
