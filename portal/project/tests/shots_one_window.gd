# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree
# Pictures of "Two players in one window" at many window sizes, one process, the window resized between them as a player would: two real
# cores in the same room. Rendered under Xvfb (portal/one-window-shots.mjs): nothing shows on a display. Besides the pictures it writes
# measures.json: the game picture in window pixels against the seat's share of the window, and the height in pixels of the smallest text.
# Args after "--": --rom=PATH [--only=1920x1080,...]. COOP_SHOTS_OUT is the folder written to.

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const UIScale := preload("res://ui_scale.gd")
const SetupAssistant := preload("res://setup.gd")

# [window width, height, OS scale in percent]
const CASES := [
	[1280, 720, 100], [1920, 1080, 100], [1920, 1080, 150], [1920, 1080, 200], [2560, 1440, 100], [2560, 1440, 150], [3840, 2160, 100],
	[3840, 2160, 150], [3840, 2160, 200], [3440, 1440, 100], [1280, 720, 150], [800, 500, 100], [720, 480, 150], [390, 844, 100],
]

var out_dir := ""
var records := []
var shell: Control = null


func _initialize() -> void:
	BetaScope.active = false
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	DirAccess.make_dir_recursive_absolute(out_dir)
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	run(a)


func frames(n: int) -> void:
	for i in n:
		await process_frame


func resize(w: int, h: int, scale: int) -> void:
	UIScale.fake = {"dpi": 96.0 * scale / 100.0, "os_scale": scale / 100.0, "handheld": 0}
	root.position = Vector2i.ZERO
	if root.size == Vector2i(w, h): # only the scale changes: the OS resizes the window with it, and the portal reads the scale on a resize
		root.size = Vector2i(w, h - 2)
		await frames(4)
	root.size = Vector2i(w, h)
	await frames(4)
	var until := Time.get_ticks_msec() + 700 # the X server answers in its own time
	while Time.get_ticks_msec() < until:
		await process_frame
	shell.relayout()
	await frames(8)


# The smallest text on screen in window pixels: every visible label and button of the seats and of the shell, its font size times the
# pixels one unit of its window takes.
func smallest_text() -> Dictionary:
	var best := {"px": 1e9, "text": ""}
	var roots := [[shell._panel, shell._panel.scale.x]]
	if not shell._panel.visible:
		roots = []
	for i in shell.mains.size():
		if not shell.views[i].visible:
			continue
		var win: Window = shell.ports[i]
		var ppu := float(win.size.x) / maxf(win.get_visible_rect().size.x, 1.0)
		roots.append([shell.mains[i], ppu])
	for r in roots:
		for n in (r[0] as Node).find_children("*", "Control", true, false):
			if not (n is Label or n is Button) or not (n as Control).is_visible_in_tree() or str(n.get("text")).strip_edges() == "":
				continue
			var px: float = (n as Control).get_theme_font_size("font_size") * r[1]
			if px < best.px:
				best = {"px": px, "text": str(n.get("text")).substr(0, 40)}
	return best


func measure(name: String, w: int, h: int, scale: int) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out_dir.path_join(name + ".png"))
	var seats := []
	for i in shell.mains.size():
		var m: Node = shell.mains[i]
		var win: Window = shell.ports[i]
		var ppu := float(win.size.x) / maxf(win.get_visible_rect().size.x, 1.0)
		var rec := {"rect": str(shell.rects[i]), "px_per_unit": snappedf(ppu, 0.001)}
		if shell.views[i].visible and m.screen != null and is_instance_valid(m.screen):
			var pic: Vector2 = m.screen.size * ppu
			var k := minf(pic.x / 240.0, pic.y / 160.0)
			rec["picture_px"] = [roundi(pic.x), roundi(pic.y)]
			rec["gba_scale"] = snappedf(k, 0.01)
			rec["of_seat"] = snappedf(pic.x * pic.y / maxf(float(win.size.x * win.size.y), 1.0), 0.001)
		seats.append(rec)
	var t := smallest_text()
	var actual := DisplayServer.window_get_size()
	var drawn := root.get_texture().get_size()
	var rec := {"name": name, "asked": [w, h, scale], "window": [actual.x, actual.y], "drawn": [int(drawn.x), int(drawn.y)], "kind": shell.mode, "seats": seats,
		"smallest_text_px": snappedf(t.px, 0.1) if t.px < 1e9 else -1.0, "smallest_text": t.text}
	records.append(rec)
	print("SHOT ", JSON.stringify(rec))


func run(a: Dictionary) -> void:
	var scratch := ProjectSettings.globalize_path("user://w5shots-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	UIScale.fake = {"dpi": 96.0, "os_scale": 1.0, "handheld": 0}
	DisplayServer.window_set_size(Vector2i(1280, 720))
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await frames(4)
	if first.setup_screen != null:
		first.setup_screen.finished.emit(SetupAssistant.DONE)
		await frames(2)
	var imported: Dictionary = first.library.import_file(a.get("rom", ""))
	if not imported.has("sha1"):
		printerr("shots_one_window: the ROM did not import: ", imported)
		quit(2)
		return
	first.selected_rom = imported.sha1
	if TwoPlayers.enter(first) != "":
		printerr("shots_one_window: the shell did not start")
		quit(2)
		return
	shell = TwoPlayers.active
	await frames(8)
	var only: PackedStringArray = a.get("only", "").split(",", false)
	var cases := CASES.filter(func(c): return only.is_empty() or only.has("%dx%d" % [c[0], c[1]]))
	for c in cases:
		await resize(c[0], c[1], c[2])
		await measure("setup-%dx%d-%d" % [c[0], c[1], c[2]], c[0], c[1], c[2])
	await resize(1280, 720, 100)
	var why: String = shell.play_together()
	var end := Time.get_ticks_msec() + 120000
	while why == "" and Time.get_ticks_msec() < end and not shell.together():
		await process_frame
	if not shell.together():
		printerr("shots_one_window: not together: ", why, " ", shell.stage)
		quit(1)
		return
	shell._panel.visible = false
	var until := Time.get_ticks_msec() + 25000 # past the intro, to a picture with text
	while Time.get_ticks_msec() < until:
		await process_frame
	for c in cases:
		await resize(c[0], c[1], c[2])
		await measure("game-%dx%d-%d" % [c[0], c[1], c[2]], c[0], c[1], c[2])
	await resize(1920, 1080, 100)
	shell._panel.visible = true
	await frames(6)
	await measure("game-panel-1920x1080-100", 1920, 1080, 100)
	shell._panel.visible = false
	shell.mains[0]._toggle_menu()
	await frames(10)
	for c in cases:
		await resize(c[0], c[1], c[2])
		await measure("menu-%dx%d-%d" % [c[0], c[1], c[2]], c[0], c[1], c[2])
	shell.mains[0]._toggle_menu()
	var f := FileAccess.open(out_dir.path_join("measures.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(records, "  "))
	f.close()
	print("SHOTS done %d in %s" % [records.size(), out_dir])
	for m in shell.mains:
		if m.relay != null:
			m.relay.stop()
	shell.quit_both()
	quit(0)
