# SPDX-License-Identifier: GPL-3.0-or-later

# Visual self-review of the in-app brand mark (run under Xvfb, never shipped): saves into COOP_SHOTS_OUT the lobby title bar at wide and
# phone width and the emblem alone at 64 and 40 units, on the theme chosen by COOP_UI_THEME (dark or light). The emblem is also checked
# pixel for pixel against the SVG's own grid (the reference grid is read from tools/launcher-icons/mark-links.svg).
extends SceneTree

const UITheme := preload("res://ui_theme.gd")
const Layout := preload("res://lobby_layout.gd")

var out_dir := OS.get_environment("COOP_SHOTS_OUT")


func _initialize() -> void:
	for i in 4:
		await process_frame
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	var tag := OS.get_environment("COOP_UI_THEME")
	var tex := UITheme.emblem()
	var img := tex.get_image()
	var bad := _compare(img, OS.get_environment("COOP_SVG"))
	print("BRAND emblem %dx%d mismatching pixels vs SVG: %d" % [img.get_width(), img.get_height(), bad])
	await _shot("bar-wide-%s" % tag, Vector2i(1200, 300), 0)
	await _shot("bar-phone-%s" % tag, Vector2i(360, 80), 1)
	await _shot("emblem-%s" % tag, Vector2i(220, 100), 2)
	quit(1 if bad > 0 else 0)


func _shot(name: String, size: Vector2i, kind: int) -> void:
	var stage := ColorRect.new()
	stage.color = UITheme.palette().bg
	stage.theme = UITheme.build()
	stage.size = Vector2(size)
	root.size = size
	root.add_child(stage)
	if kind == 2:
		for pair in [[64, 20], [32, 120], [40, 180]]:
			var r := TextureRect.new()
			r.texture = UITheme.emblem()
			r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			r.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			r.position = Vector2(pair[1], 18)
			r.size = Vector2(pair[0], pair[0])
			stage.add_child(r)
	else:
		var settings := Button.new()
		settings.text = "Settings"
		var help := Button.new()
		help.text = "Help"
		var bar: Control = Layout.header("Tetherwalk", "Play Pokemon together", settings, help)
		bar.position = Vector2(12, 12)
		bar.size = Vector2(size.x - 24, size.y - 24)
		stage.add_child(bar)
	for i in 6:
		await process_frame
	root.get_texture().get_image().save_png(out_dir.path_join(name + ".png"))
	stage.queue_free()


func _compare(img: Image, svg_path: String) -> int:
	var svg := FileAccess.get_file_as_string(svg_path)
	var want := Image.create_empty(32, 32, false, Image.FORMAT_RGBA8)
	var re := RegEx.create_from_string('<rect x="(\\d+)" y="(\\d+)" width="(\\d+)" height="(\\d+)" fill="#([0-9A-Fa-f]{6})"/>')
	for m in re.search_all(svg):
		for y in int(m.get_string(4)):
			for x in int(m.get_string(3)):
				want.set_pixel(int(m.get_string(1)) + x, int(m.get_string(2)) + y, Color.html(m.get_string(5)))
	var bad := 0
	for y in 32:
		for x in 32:
			if want.get_pixel(x, y).a > 0.0 and img.get_pixel(x, y) != want.get_pixel(x, y):
				bad += 1
	return bad
