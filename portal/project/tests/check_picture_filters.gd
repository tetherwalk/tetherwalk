# SPDX-License-Identifier: GPL-3.0-or-later

## The screen filters as they are really drawn, on made-up pixel art (no game art in the repository). Needs a screen: run under a
## virtual one (portal/library.test.mjs). No ROM needed.
## `-- shots <dir> [frame.png]` also writes every filter at a phone's sizes and at 1080p, and prints what each costs; a frame of
## one's own (240 x 160) replaces the made-up art in those pictures only.
extends SceneTree

const PictureFilter := preload("res://picture_filter.gd")

const INK := Color8(24, 24, 40)
const PAPER := Color8(232, 224, 200)
# the sizes the picture takes: a small phone, a 1080-wide phone held upright, a 1080p window
const SIZES := {"small_phone": Vector2i(720, 480), "phone": Vector2i(1080, 720), "1080p": Vector2i(1620, 1080)}


func ok(name: String, cond: bool, detail: Variant = "") -> void:
	print("PIC %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else str(detail).substr(0, 300)])


## Slopes, rings, a little figure with an outline, letters, a dither and flat blocks: what the filters have to get right
static func art() -> Image:
	var img := Image.create_empty(240, 160, false, Image.FORMAT_RGBA8)
	img.fill(PAPER)
	img.fill_rect(Rect2i(0, 112, 240, 48), Color8(88, 160, 80))
	for i in 48: # 45 degrees, 2 across for 1 down, 1 across for 2 down
		img.set_pixel(8 + i, 8 + i, INK)
		img.set_pixel(64 + i, 8 + i / 2, INK)
		img.set_pixel(64 + i, 9 + i / 2, INK)
		img.set_pixel(120 + i / 2, 8 + i, INK)
	for y in range(-26, 27): # a filled disc and a ring one pixel wide
		for x in range(-26, 27):
			var r := Vector2(x, y).length()
			if r <= 24.0:
				img.set_pixel(180 + x, 34 + y, Color8(216, 72, 56) if y < 0 else Color8(248, 248, 248))
			if roundf(r) == 25.0 or (absi(y) <= 1 and r <= 25.0) or roundf(r) == 7.0:
				img.set_pixel(180 + x, 34 + y, INK)
			if roundf(r) == 18.0:
				img.set_pixel(36 + x, 86 + y, Color8(56, 80, 184))
	var figure := ["....kkkk....", "..kkrrrrkk..", ".krrrwwrrrk.", ".krrwwwwrrk.", "kkkkkkkkkkkk", "kssksssskssk", "kssksssskssk", ".kssssssssk.",
		"..kkkkkkkk..", ".kbbkbbkbbk.", "kskbbbbbbksk", ".kkbbkkbbkk.", "..kkk..kkk.."]
	var letters := ["#...#.###.#....#.....###", "#...#.#...#....#....#...#", "#####.##..#....#....#...#", "#...#.#...#....#....#...#",
		"#...#.###.####.####..###"]
	var tones := {"k": INK, "r": Color8(216, 72, 56), "w": Color8(248, 248, 248), "s": Color8(248, 184, 136), "b": Color8(56, 80, 184), "#": INK}
	for part in [[figure, Vector2i(84, 82), 2], [figure, Vector2i(116, 96), 1], [letters, Vector2i(140, 76), 2], [letters, Vector2i(140, 96), 1]]:
		var rows: Array = part[0]
		for y in rows.size():
			for x in (rows[y] as String).length():
				if tones.has(rows[y][x]):
					img.fill_rect(Rect2i(part[1] + Vector2i(x, y) * part[2], Vector2i(part[2], part[2])), tones[rows[y][x]])
	for y in 24: # a checkerboard dither
		for x in 48:
			img.set_pixel(8 + x, 128 + y, Color8(40, 104, 56) if (x + y) % 2 == 0 else Color8(128, 200, 96))
	for i in 6: # tiles with hard square corners
		img.fill_rect(Rect2i(72 + i * 18, 128, 16, 16), Color8(160, 112, 64) if i % 2 == 0 else Color8(200, 160, 96))
	return img


var view: SubViewport
var node: TextureRect


func stage(picture: Image, size: Vector2i) -> void:
	if view != null:
		view.queue_free()
	view = SubViewport.new()
	view.size = size
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	node = TextureRect.new()
	node.texture = ImageTexture.create_from_image(picture)
	node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	node.size = Vector2(size)
	view.add_child(node)
	root.add_child(view)


func draw(filter: String, strength: int) -> Image:
	PictureFilter.apply(node, filter, strength, false)
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return view.get_texture().get_image()


static func changed(a: Image, b: Image) -> int:
	var n := 0
	for y in a.get_height():
		for x in a.get_width():
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			if absf(p.r - q.r) + absf(p.g - q.g) + absf(p.b - q.b) > 0.05:
				n += 1
	return n


static func amount(a: Image, b: Image) -> float:
	var n := 0.0
	for y in a.get_height():
		for x in a.get_width():
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			n += absf(p.r - q.r) + absf(p.g - q.g) + absf(p.b - q.b)
	return n


func _initialize() -> void:
	await process_frame
	if DisplayServer.get_name() == "headless":
		print("PIC skipped: no screen")
		quit(1)
		return
	var filters: Array = PictureFilter.MODES.keys() + PictureFilter.REDRAWN.keys()
	var flat := Image.create_empty(240, 160, false, Image.FORMAT_RGBA8)
	flat.fill(Color8(120, 80, 200))
	stage(flat, Vector2i(486, 324))
	for f in ["soft"] + PictureFilter.REDRAWN.keys():
		var got := (await draw(f, 100)).get_pixel(243, 162)
		ok("flat_stays_" + f, absf(got.r8 - 120) <= 2 and absf(got.g8 - 80) <= 2 and absf(got.b8 - 200) <= 2, got)
	stage(art(), Vector2i(720, 480))
	var plain := await draw("none", 100)
	for f in filters:
		var full := await draw(f, 100)
		ok("drawn_" + f, node.material != null and changed(plain, full) > 200, changed(plain, full))
		if PictureFilter.REDRAWN.has(f):
			var light := await draw(f, 10)
			ok("strength_" + f, amount(plain, light) < amount(plain, full) * 0.4, [amount(plain, light), amount(plain, full)])
			# a whole-multiple size at strength 0 is the plain picture: the blend starts from the game's own pixels
			ok("zero_is_plain_" + f, changed(plain, await draw(f, 0)) == 0)
	ok("off_is_the_same_picture", changed(plain, await draw("none", 100)) == 0 and node.material == null)
	await _fallback()
	var args := OS.get_cmdline_user_args()
	if args.size() >= 2 and args[0] == "shots":
		await _shots(args[1], args[2] if args.size() > 2 else "")
	print("PIC done")
	quit(0)


## A filter this device cannot run leaves the picture as without one
func _fallback() -> void:
	var empty := Shader.new()
	empty.code = "shader_type canvas_item;"
	ok("uncompiled_is_left_out", not PictureFilter.usable(empty) and not PictureFilter.usable(null))
	var mute := Shader.new() # compiles, draws nothing: what a driver that refuses a shader looks like
	mute.code = "shader_type canvas_item;\nuniform float strength = 1.0;\nvoid fragment() { discard; }"
	var m := ShaderMaterial.new()
	m.shader = mute
	node.material = m
	node.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR # what "Softer pixels" asks for
	var passed: bool = await PictureFilter.try_out(node, m, CanvasItem.TEXTURE_FILTER_NEAREST)
	ok("refused_is_dropped", not passed and node.material == null and not PictureFilter.usable(mute))
	ok("refused_keeps_the_edges", node.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST, node.texture_filter)
	for f in PictureFilter.MODES.keys() + PictureFilter.REDRAWN.keys():
		ok("kept_" + f, PictureFilter.usable(PictureFilter.shader_for(f)))


func _shots(dir: String, frame: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	var picture := art()
	if frame != "":
		picture = Image.load_from_file(frame)
		picture.convert(Image.FORMAT_RGBA8)
	print("PIC adapter=%s driver=%s method=%s" % [RenderingServer.get_video_adapter_name(), RenderingServer.get_current_rendering_driver_name(),
		RenderingServer.get_current_rendering_method()])
	for size_name in SIZES:
		stage(picture, SIZES[size_name])
		var rid := view.get_viewport_rid()
		RenderingServer.viewport_set_measure_render_time(rid, true)
		for f in ["none"] + PictureFilter.MODES.keys() + PictureFilter.REDRAWN.keys():
			(await draw(f, 60)).save_png(dir.path_join("%s_%s_60.png" % [size_name, f]))
			if PictureFilter.REDRAWN.has(f):
				(await draw(f, 100)).save_png(dir.path_join("%s_%s_100.png" % [size_name, f]))
			PictureFilter.apply(node, f, 100, false)
			for i in 10:
				await RenderingServer.frame_post_draw
			var gpu := 0.0
			var start := Time.get_ticks_usec()
			const FRAMES := 120
			for i in FRAMES:
				await RenderingServer.frame_post_draw
				gpu += RenderingServer.viewport_get_measured_render_time_gpu(rid)
			print("PIC cost %s %s gpu_ms=%.4f frame_ms=%.3f" % [size_name, f, gpu / FRAMES, (Time.get_ticks_usec() - start) / 1000.0 / FRAMES])
