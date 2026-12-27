# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree
# What "Two players in one window" really puts on screen, in pixels. The headless check (check_two_players.gd) reads rectangles, and
# the rectangles can be right while the renderer draws each half with an old scale: only the rendered image shows it. A flat colour is
# painted over the middle of each half and measured in the window's image after every change of size, then over the game picture.
# Run under Xvfb: node --test portal/two-players-render.test.mjs   Prints "TR name=ok|FAIL detail" and "TR done".
# Where two game pictures touch there is a line between them, and none where there is room.
# Args after "--": --rom=PATH (without it the game picture is not measured), --seats=3 (three players: only the pictures and the lines).
# COOP_SHOTS_OUT set: the pictures with their lines are saved there.

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const UIScale := preload("res://ui_scale.gd")
const UITheme := preload("res://ui_theme.gd")
const SetupAssistant := preload("res://setup.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(3440, 1440), Vector2i(800, 500), Vector2i(1280, 720)]
const PAINT := Color(1, 0, 1)
const TEXT_PX := 12.0 # the smallest text in a window of 1280x720 or more: 16 units at 0.75 px a unit (UI size "Small")

var checks := 0
var failed := 0
var shell: Control = null


func _initialize() -> void:
	BetaScope.active = false
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	run(a)


func ok(name: String, cond: bool, detail := "") -> void:
	checks += 1
	print("TR %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func settle() -> void:
	var until := Time.get_ticks_msec() + 700 # the X server answers in its own time
	while Time.get_ticks_msec() < until:
		await process_frame
	await RenderingServer.frame_post_draw


func resize(size: Vector2i) -> void:
	root.position = Vector2i.ZERO
	root.size = size
	await process_frame
	await process_frame
	shell.relayout()
	await settle()


## The box of the painted pixels inside `area` of the window's image
func painted(area: Rect2i) -> Rect2i:
	var img := root.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	var data := img.get_data()
	var w := img.get_width()
	var lo := Vector2i(1 << 30, 1 << 30)
	var hi := Vector2i(-1, -1)
	area = area.intersection(Rect2i(0, 0, w, img.get_height()))
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var i := (y * w + x) * 3
			if data[i] > 240 and data[i + 1] < 16 and data[i + 2] > 240:
				lo = Vector2i(mini(lo.x, x), mini(lo.y, y))
				hi = Vector2i(maxi(hi.x, x), maxi(hi.y, y))
	return Rect2i() if hi.x < 0 else Rect2i(lo, hi - lo + Vector2i.ONE)


func close(a: Rect2i, b: Rect2i) -> bool:
	return absi(a.position.x - b.position.x) <= 2 and absi(a.position.y - b.position.y) <= 2 and absi(a.end.x - b.end.x) <= 2 and absi(a.end.y - b.end.y) <= 2


func paint(parent: Node) -> ColorRect:
	var c := ColorRect.new()
	c.color = PAINT
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(c)
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return c


## The smallest text of seat i in window pixels, with `ppu` the pixels a unit of the seat is drawn with
func smallest_text(i: int, ppu: float) -> float:
	var best := 1e9
	for n in shell.mains[i].find_children("*", "Control", true, false):
		if (n is Label or n is Button) and (n as Control).is_visible_in_tree() and str(n.get("text")).strip_edges() != "":
			best = minf(best, (n as Control).get_theme_font_size("font_size") * ppu)
	return best


## The box in the middle of `rect`, half its size
func middle(rect: Rect2i) -> Rect2i:
	return Rect2i(rect.position + rect.size / 4, rect.size / 2)


## Every half drawn at its own scale, and its text no smaller than TEXT_PX. The paint covers the middle of the half: a half drawn too
## large would fill its whole rectangle too, being cut there.
func halves(tag: String) -> void:
	for i in shell.mains.size():
		var rect := Rect2i(shell.rects[i])
		var fill := paint(shell.ports[i])
		fill.anchor_left = 0.25
		fill.anchor_top = 0.25
		fill.anchor_right = 0.75
		fill.anchor_bottom = 0.75
		await settle()
		var box := painted(rect)
		var units: Vector2 = shell.seat_units(i)
		ok("%s_seat%d_is_drawn_at_its_scale" % [tag, i + 1], close(box, middle(rect)), "want %s, drawn %s, %s units" % [middle(rect), box, units])
		if mini(root.size.x, root.size.y) >= 720:
			var t := smallest_text(i, box.size.x * 2.0 / maxf(units.x, 1.0))
			if t < 1e9:
				ok("%s_seat%d_text_is_readable" % [tag, i + 1], t >= TEXT_PX - 0.1, "%.1f px" % t)
		fill.free()


## The game picture at the largest whole multiple of 240x160 its half allows (the PC default, "Picture size: Sharp"), in the middle
func pictures(tag: String) -> void:
	for i in shell.mains.size():
		var rect := Rect2i(shell.rects[i])
		var fill := paint(shell.mains[i].screen)
		await settle()
		var box := painted(rect)
		var k := maxf(floorf(minf(rect.size.x / 240.0, rect.size.y / 160.0) + 0.001), 1.0)
		var want := Vector2i((Vector2(240, 160) * k).round())
		var at := rect.position + (rect.size - want) / 2
		ok("%s_seat%d_picture_fills_and_is_centred" % [tag, i + 1], close(box, Rect2i(at, want)), "want %s, drawn %s" % [Rect2i(at, want), box])
		fill.free()


func is_line(c: Color) -> bool:
	var want := UITheme.color("border_strong")
	return absf(c.r - want.r) < 0.02 and absf(c.g - want.g) < 0.02 and absf(c.b - want.b) < 0.02


## Every edge two seats share: the line in the middle of what both pictures cover of it when they touch, no line when there is room
## between them. The pictures are painted, so "touching" is read from the image and not from the code that places the line.
func lines(tag: String) -> void:
	var fills := []
	for m in shell.mains:
		fills.append(paint(m.screen))
	await settle()
	var img := root.get_texture().get_image()
	var boxes := []
	for i in shell.mains.size():
		boxes.append(painted(Rect2i(shell.rects[i])))
	var width := maxf(roundf(root.size.y / 540.0), 2.0)
	var edges := 0
	for i in shell.mains.size():
		for j in shell.mains.size():
			var a := Rect2i(shell.rects[i])
			var b := Rect2i(shell.rects[j])
			for axis in 2:
				var other := 1 - axis
				if i == j or absi(a.end[axis] - b.position[axis]) > 1:
					continue
				var one: Rect2i = boxes[i]
				var two: Rect2i = boxes[j]
				var from := maxi(one.position[other], two.position[other])
				var to := mini(one.end[other], two.end[other])
				if to - from < 8:
					continue
				edges += 1
				var at := Vector2i()
				at[axis] = a.end[axis]
				at[other] = (from + to) / 2
				var touching: bool = two.position[axis] - one.end[axis] <= width + 1.5 # the line itself covers that much
				var drawn := is_line(img.get_pixelv(at)) or is_line(img.get_pixelv(at - (Vector2i.RIGHT if axis == 0 else Vector2i.DOWN)))
				ok("%s_line_%d_%d_%s" % [tag, i + 1, j + 1, "where_they_touch" if touching else "none_with_room"], drawn == touching,
					"at %s: line %s, pictures %s %s" % [at, drawn, one, two])
	ok("%s_has_shared_edges" % tag, edges >= shell.mains.size() - 1, str(edges))
	for f in fills:
		f.free()
	var out := OS.get_environment("COOP_SHOTS_OUT")
	if out != "":
		await settle()
		root.get_texture().get_image().save_png(out.path_join("%s-%dp.png" % [tag, shell.mains.size()]))


## Three players: the pictures of three columns and of the grid touch at these sizes, and do not at 1280x720
func three(rom: String) -> void:
	ok("third_seat_joins", shell.add_third_seat() == "")
	await settle()
	var why: String = shell.play_together()
	var end := Time.get_ticks_msec() + 120000
	while why == "" and Time.get_ticks_msec() < end and not shell.together():
		await process_frame
	ok("play_together", rom != "" and shell.together(), "%s %s" % [why, shell.stage])
	if not shell.together():
		return
	for size in [Vector2i(2880, 960), Vector2i(1920, 1280), Vector2i(1280, 720)]:
		await resize(size)
		shell._panel.visible = false
		await lines("three_%dx%d" % [size.x, size.y])


func run(a: Dictionary) -> void:
	var scratch := ProjectSettings.globalize_path("user://w4render-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	UIScale.fake = {"dpi": 96.0, "os_scale": 1.0, "handheld": 0}
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	for i in 4:
		await process_frame
	if first.setup_screen != null:
		first.setup_screen.finished.emit(SetupAssistant.DONE)
		await process_frame
	var rom: String = a.get("rom", "")
	if rom != "":
		var imported: Dictionary = first.library.import_file(rom)
		ok("rom_imported", imported.has("sha1"), str(imported))
		first.selected_rom = imported.get("sha1", "")
	ok("enter_starts", TwoPlayers.enter(first) == "")
	shell = TwoPlayers.active
	if shell == null:
		print("TR done (%d checks, %d failed)" % [checks, failed])
		quit(1)
		return
	await settle()
	shell._panel.visible = false
	if a.get("seats", "") == "3":
		await three(rom)
		finish()
		return
	await halves("opening")
	for n in SIZES.size():
		var size: Vector2i = SIZES[n]
		await resize(size)
		shell._panel.visible = false
		await halves("%dx%d_%d" % [size.x, size.y, n])
	for i in shell.mains.size(): # "UI size" changes a half's scale and not its size
		shell.size_mult[i] = 1.5
	shell.relayout()
	await settle()
	shell._panel.visible = false
	await halves("large_ui")
	for i in shell.mains.size():
		shell.size_mult[i] = 1.0
	shell.relayout()
	await settle()
	# the window dragged to a monitor of twice the scale: its size changes with it, and each half follows the new scale
	UIScale.fake = {"dpi": 192.0, "os_scale": 2.0, "handheld": 0}
	await resize(Vector2i(1920, 1080))
	shell._panel.visible = false
	var ppu: float = (shell.ports[0] as Window).size.x / maxf(shell.seat_units(0).x, 1.0)
	ok("another_monitor_scale_is_followed", ppu > 0.95, "%.3f px a unit" % ppu) # 0.75 at the first monitor's scale, 1.0 at this one
	await halves("scale_200")
	ok("another_monitor_scale_reaches_the_panel", shell._panel.scale.x > 1.2, "%.3f" % shell._panel.scale.x)
	shell.relayout() # a layout choice on the panel, with no change of size: the halves keep the new scale
	await settle()
	shell._panel.visible = false
	ppu = (shell.ports[0] as Window).size.x / maxf(shell.seat_units(0).x, 1.0)
	ok("another_monitor_scale_stays_after_a_relayout", ppu > 0.95, "%.3f px a unit" % ppu)
	UIScale.fake = {"dpi": 96.0, "os_scale": 1.0, "handheld": 0}
	await resize(Vector2i(1280, 720))
	if rom != "":
		var why: String = shell.play_together()
		var end := Time.get_ticks_msec() + 90000
		while why == "" and Time.get_ticks_msec() < end and not shell.together():
			await process_frame
		ok("play_together", shell.together(), "%s %s" % [why, shell.stage])
		if shell.together():
			shell._panel.visible = false
			await pictures("game_1280x720")
			await lines("game_1280x720")
			for size in [Vector2i(1920, 1080), Vector2i(3440, 1440), Vector2i(800, 500)]:
				await resize(size)
				shell._panel.visible = false
				await halves("game_%dx%d" % [size.x, size.y])
				await pictures("game_%dx%d" % [size.x, size.y])
				await lines("game_%dx%d" % [size.x, size.y])
	finish()


func finish() -> void:
	print("TR done (%d checks, %d failed)" % [checks, failed])
	var code := 1 if failed > 0 else 0
	for m in shell.mains:
		if m.relay != null:
			m.relay.stop()
	shell.quit_both()
	quit(code)
