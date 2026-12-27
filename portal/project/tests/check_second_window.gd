# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree
# "Open another window" for real: this window is put on the monitor --on=N, opens another one, and the other one's place is read from
# the X server. Run under Xvfb with one or two monitors declared (portal/second-window.test.mjs). Prints "SW key=value".
# Args after "--": --on=N. COOP_SHOTS_OUT set: a picture of each monitor is saved there, with both windows open.

const Seats := preload("res://seats.gd")
const BetaScope := preload("res://beta_scope.gd")


func _initialize() -> void:
	BetaScope.active = false
	run()


func wait(ms: int) -> void:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		await process_frame


## The other window as the X server has it: Rect2i, empty while it is not there
func other_window() -> Rect2i:
	var out := []
	OS.execute("xwininfo", ["-root", "-tree"], out) # a source run adds " (DEBUG)" to the title: found by its start
	var id := ""
	for line in str(out[0]).split("\n"):
		if line.contains("\"Tetherwalk, window 2"):
			id = line.strip_edges().get_slice(" ", 0)
			break
	out = []
	if id == "" or OS.execute("xwininfo", ["-id", id], out) != 0:
		return Rect2i()
	var v := {}
	for line in str(out[0]).split("\n"):
		var kv := line.strip_edges().split(":", true, 1)
		if kv.size() == 2:
			v[kv[0]] = kv[1].strip_edges()
	return Rect2i(int(v.get("Absolute upper-left X", "0")), int(v.get("Absolute upper-left Y", "0")), int(v.get("Width", "0")), int(v.get("Height", "0")))


func run() -> void:
	var on := 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--on="):
			on = int(a.trim_prefix("--on="))
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await wait(500)
	print("SW monitors=%d" % DisplayServer.get_screen_count())
	var at := DisplayServer.screen_get_position(mini(on, DisplayServer.get_screen_count() - 1))
	DisplayServer.window_set_size(Vector2i(800, 500))
	DisplayServer.window_set_position(at + Vector2i(100, 80))
	await wait(800)
	print("SW opener_on=%d" % DisplayServer.window_get_current_screen())
	print("SW opened=%s" % first.open_window())
	var rect := Rect2i()
	var same := 0
	var end := Time.get_ticks_msec() + 60000
	while same < 6 and Time.get_ticks_msec() < end: # the window appears, then takes its place: wait until it stays
		await wait(500)
		var now := other_window()
		same = same + 1 if now == rect and now.has_area() else 0
		rect = now
	print("SW other=%d,%d,%d,%d" % [rect.position.x, rect.position.y, rect.size.x, rect.size.y])
	var dir := OS.get_environment("COOP_SHOTS_OUT")
	if dir != "":
		for i in DisplayServer.get_screen_count(): # the X screen as it is, one monitor at a time (Godot reads none here)
			var s := Rect2i(DisplayServer.screen_get_position(i), DisplayServer.screen_get_size(i))
			OS.execute("python3", ["-I", "-c", "import sys; from PIL import ImageGrab; ImageGrab.grab(bbox=tuple(map(int, sys.argv[2:6]))).save(sys.argv[1])",
				dir.path_join("monitor%d-of-%d-opener%d.png" % [i + 1, DisplayServer.get_screen_count(), on + 1]), str(s.position.x), str(s.position.y), str(s.end.x), str(s.end.y)])
	var pid := int(Seats.holder(2).get("pid", 0)) # the window this check started, and no other
	print("SW pid=%d" % pid)
	if pid > 0 and pid != OS.get_process_id():
		OS.kill(pid)
	Seats.release()
	quit()
