# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const Motion := preload("res://motion.gd")

const TEXT := 4.5
const NON_TEXT := 3.0

var failed := 0
var checks := 0
var stage: Control
var pal: Dictionary
var scale_noted := false


func ok(name: String, cond: bool, info := "") -> void:
	checks += 1
	if not cond:
		failed += 1
	print("THEME %s %s %s" % ["ok" if cond else "FAIL", name, info])


static func lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)


static func ratio(a: Color, b: Color) -> float:
	var la := lum(a)
	var lb := lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


func _initialize() -> void:
	for i in 6:
		await process_frame
	# the project stretches its canvas to the window; switch that off so canvas units are pixels and the readback lines up
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.content_scale_factor = 1.0
	pal = UITheme.palette()
	print("THEME look dark=%s contrast=%s" % [UiPrefs.is_dark(), UiPrefs.contrast()])
	await text_states()
	await boundaries()
	await real_components()
	await motion_off()
	print("THEME done %d checks, %d failed" % [checks, failed])
	quit(0 if failed == 0 else 1)


# A fresh stage: a ground of a token's colour with the shared Theme, in the top left of the window
func fresh(ground: Color) -> Control:
	if stage != null:
		stage.queue_free()
	stage = ColorRect.new()
	(stage as ColorRect).color = ground
	stage.theme = UITheme.build()
	stage.position = Vector2.ZERO
	stage.size = Vector2(root.size)
	root.add_child(stage)
	return stage


func grab() -> Image:
	for i in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	# the image can be larger than the canvas (a scaled window): bring it back to canvas units so coordinates match
	if img.get_size() != Vector2i(root.size):
		if not scale_noted:
			scale_noted = true
			print("THEME note image %s window %s root %s" % [img.get_size(), DisplayServer.window_get_size(), root.size])
		img.resize(root.size.x, root.size.y, Image.INTERPOLATE_NEAREST)
	return img


# The pixel of `rect` that differs most from `ref`: for text, the fully covered pixel of a glyph
func extreme(img: Image, rect: Rect2i, ref: Color) -> Color:
	var best := ref
	var best_r := 1.0
	for y in range(maxi(rect.position.y, 0), mini(rect.end.y, img.get_height())):
		for x in range(maxi(rect.position.x, 0), mini(rect.end.x, img.get_width())):
			var c := img.get_pixel(x, y)
			var r := ratio(c, ref)
			if r > best_r:
				best_r = r
				best = c
	return best


func close_to(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.03 and absf(a.g - b.g) < 0.03 and absf(a.b - b.b) < 0.03


# ---- text: every button variation x state, the text pixels against the fill pixels --------------------------------------------------

func text_states() -> void:
	var types := ["Button", "PrimaryButton", "DangerButton", "GhostButton", "DangerGhostButton", "ListRowButton"]
	var states := {"normal": "font_color", "hover": "font_hover_color", "pressed": "font_pressed_color"}
	var th := UITheme.build()
	for type in types:
		for state in states:
			var ground: Color = pal.bg
			fresh(ground)
			var box := th.get_stylebox(state, type) as StyleBoxFlat
			var p := Panel.new()
			p.add_theme_stylebox_override("panel", box)
			p.position = Vector2(40, 40)
			p.size = Vector2(240, 56)
			stage.add_child(p)
			var l := Label.new()
			l.text = "Mmmm Hxe"
			var fc: String = states[state]
			var from: String = type if th.has_color(fc, type) else "Button"
			l.add_theme_color_override("font_color", th.get_color(fc, from))
			l.add_theme_font_override("font", th.get_font("font", "Button"))
			l.add_theme_font_size_override("font_size", 20)
			l.position = Vector2(56, 52)
			stage.add_child(l)
			var img: Image = await grab()
			var fill: Color = img.get_pixel(48, 48) if box.bg_color.a > 0.0 else ground
			var glyph := extreme(img, Rect2i(56, 52, 160, 32), fill)
			var r := ratio(glyph, fill)
			ok("text_%s_%s" % [type, state], r >= TEXT, "%.2f:1 (needs %.1f)" % [r, TEXT])
		# the declared fill of the state, read back from the rendered pixel
	fresh(pal.bg)
	for pair in [["PrimaryButton", "accent"], ["DangerButton", "danger_fill"], ["Button", "surface_3"]]:
		var p2 := Panel.new()
		p2.add_theme_stylebox_override("panel", th.get_stylebox("normal", pair[0]))
		p2.position = Vector2(40, 40)
		p2.size = Vector2(100, 56)
		stage.add_child(p2)
		var img2: Image = await grab()
		ok("fill_%s_is_%s" % [pair[0], pair[1]], close_to(img2.get_pixel(90, 68), pal[pair[1]]), str(img2.get_pixel(90, 68)))
		p2.queue_free()
	# the status and body text of the labels, on the ground they sit on
	for spec in [["RowTitleLabel", "surface_1"], ["CaptionLabel", "surface_1"], ["DialogTitle", "surface_2"], ["ValueChip", "bg"],
			["BadgeText", "bg"], ["BadgeSuccess", "bg"], ["BadgeWarning", "bg"], ["BadgeDanger", "bg"], ["BadgeInfo", "bg"]]:
		fresh(pal[spec[1]])
		var l2 := Label.new()
		l2.text = "Mmmm Hxe 123"
		l2.theme_type_variation = spec[0]
		l2.position = Vector2(40, 40)
		stage.add_child(l2)
		var img3: Image = await grab()
		var glyph3 := extreme(img3, Rect2i(40, 40, 220, 40), pal[spec[1]])
		var r3 := ratio(glyph3, pal[spec[1]])
		ok("label_%s" % spec[0], r3 >= TEXT, "%.2f:1" % r3)
	# disabled is exempt: the fill is surface-3 and no border shows
	fresh(pal.bg)
	var b := Button.new()
	b.text = "Off"
	b.disabled = true
	b.position = Vector2(40, 40)
	b.size = Vector2(120, 56)
	stage.add_child(b)
	var img4: Image = await grab()
	ok("disabled_fill_surface3_no_border", close_to(img4.get_pixel(41, 68), pal.surface_3) and close_to(img4.get_pixel(100, 41), pal.surface_3),
			"%s %s" % [img4.get_pixel(41, 68), img4.get_pixel(100, 41)])


# ---- boundaries: an edge or a glyph that identifies a component, against what is around it -------------------------------------------

func boundaries() -> void:
	var th := UITheme.build()
	# badge: the 1-unit edge against its ground
	fresh(pal.bg)
	var badge := UI.badge("Beta")
	badge.position = Vector2(40, 40)
	stage.add_child(badge)
	var img: Image = await grab()
	var mid := Vector2i(40, 40 + int(badge.size.y / 2.0))
	var edge := img.get_pixel(mid.x, mid.y)
	var ground := img.get_pixel(mid.x - 6, mid.y)
	ok("badge_edge_is_border_strong", close_to(edge, pal.border_strong), str(edge))
	ok("badge_edge_3to1", ratio(edge, ground) >= NON_TEXT, "%.2f:1" % ratio(edge, ground))
	# the ring: 2 units drawn outside the control, against the ground around it
	var ring := th.get_stylebox("focus", "Button") as StyleBoxFlat
	var w := UITheme.focus_width()
	var out := ring.expand_margin_left
	fresh(pal.bg)
	var f := Panel.new()
	f.add_theme_stylebox_override("panel", ring)
	f.position = Vector2(60, 60)
	f.size = Vector2(120, 56)
	stage.add_child(f)
	var img2: Image = await grab()
	var ring_px := img2.get_pixel(60 - int(out) + 1, 88)
	ok("focus_ring_color", close_to(ring_px, pal.focus), str(ring_px))
	ok("focus_ring_3to1", ratio(ring_px, pal.bg) >= NON_TEXT and ratio(ring_px, pal.surface_1) >= NON_TEXT,
			"%.2f:1 on bg, %.2f:1 on surface-1 (width %d)" % [ratio(ring_px, pal.bg), ratio(ring_px, pal.surface_1), w])
	# the sheet handle against the sheet
	fresh(pal.surface_2)
	var h := Panel.new()
	h.theme_type_variation = "SheetHandle"
	h.position = Vector2(40, 40)
	h.size = Vector2(40, 4)
	stage.add_child(h)
	var img3: Image = await grab()
	var hp := img3.get_pixel(60, 42)
	ok("sheet_handle_3to1", ratio(hp, pal.surface_2) >= NON_TEXT, "%.2f:1" % ratio(hp, pal.surface_2))
	# the empty-state icon against the ground
	fresh(pal.bg)
	var icon := TextureRect.new()
	icon.texture = UITheme.empty_icon()
	icon.position = Vector2(40, 40)
	stage.add_child(icon)
	var img4: Image = await grab()
	var ip := extreme(img4, Rect2i(40, 40, 32, 32), pal.bg)
	ok("empty_icon_3to1", ratio(ip, pal.bg) >= NON_TEXT, "%.2f:1" % ratio(ip, pal.bg))


# ---- real controls: switch, slider, list row, empty state, in their normal and disabled states ---------------------------------------

func real_components() -> void:
	# switch: off = outline in border-strong, on = accent fill with an on-accent thumb
	for on in [false, true]:
		fresh(pal.surface_1)
		var s := UI.switch("", on)
		s.position = Vector2(40, 40)
		stage.add_child(s)
		var img: Image = await grab()
		var area := Rect2i(int(s.position.x), int(s.position.y), int(s.size.x), int(s.size.y))
		var track := extreme(img, area, pal.surface_1)
		if on: # the on thumb (on-accent) is darker than the fill on paper: the track is the farthest pixel that is not the thumb
			track = pal.surface_1
			var far := 1.0
			for yy in range(area.position.y, area.end.y):
				for xx in range(area.position.x, area.end.x):
					var c := img.get_pixel(xx, yy)
					if close_to(c, pal.on_accent) or ratio(c, pal.surface_1) <= far:
						continue
					far = ratio(c, pal.surface_1)
					track = c
		var tag := "on" if on else "off"
		ok("switch_%s_track_3to1" % tag, ratio(track, pal.surface_1) >= NON_TEXT, "%.2f:1" % ratio(track, pal.surface_1))
		if on:
			ok("switch_on_is_accent", close_to(track, pal.accent), str(track))
			ok("switch_on_accent_vs_surface_3to1", ratio(pal.accent, pal.surface_1) >= NON_TEXT, "%.2f:1" % ratio(pal.accent, pal.surface_1))
			ok("switch_on_thumb_vs_accent_3to1", ratio(pal.on_accent, pal.accent) >= NON_TEXT, "%.2f:1" % ratio(pal.on_accent, pal.accent))
		else:
			ok("switch_off_is_border_strong", close_to(track, pal.border_strong), str(track))
	# a disabled switch draws at 0.38 opacity on the control only: it is lighter than the enabled one, and exempt from the ratio
	fresh(pal.surface_1)
	var sd := UI.switch("", true)
	sd.disabled = true
	sd.position = Vector2(40, 40)
	stage.add_child(sd)
	var img_d: Image = await grab()
	var dis := extreme(img_d, Rect2i(40, 40, int(sd.size.x), int(sd.size.y)), pal.surface_1)
	ok("switch_disabled_dimmer", ratio(dis, pal.surface_1) < ratio(pal.accent, pal.surface_1), "%.2f:1" % ratio(dis, pal.surface_1))
	# slider: track border-strong 4 units, fill accent, thumb text colour with a bg edge
	fresh(pal.surface_1)
	var row := UI.slider(0, 10, 5, 1)
	row.position = Vector2(40, 40)
	row.size = Vector2(300, 56)
	stage.add_child(row)
	var sl := row.get_node("slider") as HSlider
	var img2: Image = await grab()
	var gr := sl.get_global_rect()
	var y := int(gr.position.y + gr.size.y / 2.0)
	var track_px := img2.get_pixel(int(gr.position.x + gr.size.x * 0.9), y)
	var fill_px := img2.get_pixel(int(gr.position.x + gr.size.x * 0.1), y)
	ok("slider_track_is_border_strong", close_to(track_px, pal.border_strong), str(track_px))
	ok("slider_track_3to1", ratio(track_px, pal.surface_1) >= NON_TEXT, "%.2f:1" % ratio(track_px, pal.surface_1))
	ok("slider_fill_is_accent", close_to(fill_px, pal.accent), str(fill_px))
	ok("slider_fill_3to1", ratio(fill_px, pal.surface_1) >= NON_TEXT, "%.2f:1" % ratio(fill_px, pal.surface_1))
	var thumb := extreme(img2, Rect2i(int(gr.position.x + gr.size.x * 0.5) - 10, y - 10, 20, 20), pal.surface_1)
	ok("slider_thumb_3to1", ratio(thumb, pal.surface_1) >= NON_TEXT, "%.2f:1" % ratio(thumb, pal.surface_1))
	ok("slider_value_chip", (row.get_node("value") as Label).text == "5", (row.get_node("value") as Label).text)
	# list row: 56 units min, title and caption inside, hover/pressed exist
	fresh(pal.bg)
	var lr := UI.list_row("Emerald", "Pokemon Emerald, 16 MB", func(): pass, UI.badge("Ready", "success"))
	lr.position = Vector2(40, 40)
	lr.size = Vector2(400, 56)
	stage.add_child(lr)
	var img3: Image = await grab()
	ok("list_row_min_56", lr.size.y >= 56.0, str(lr.size))
	ok("list_row_parts", lr.has_node("HBoxContainer/VBoxContainer/title") or lr.find_child("title", true, false) != null)
	var lt := extreme(img3, Rect2i(48, 44, 200, 22), pal.bg)
	ok("list_row_title_4_5", ratio(lt, pal.bg) >= TEXT, "%.2f:1" % ratio(lt, pal.bg))
	# empty state: icon, title, help, one action
	fresh(pal.bg)
	var es := UI.empty_state("Nothing here", "Add a game to start.", "Add a game", func(): pass)
	es.position = Vector2(40, 40)
	es.size = Vector2(360, 240)
	stage.add_child(es)
	await grab()
	ok("empty_state_parts", es.has_node("icon") and es.has_node("title") and es.has_node("help") and es.has_node("action"))
	ok("empty_state_one_action", es.get_children().filter(func(c): return c is Button).size() == 1)


# ---- motion: off with reduce_motion, and every duration within 200 ms -----------------------------------------------------------------

func motion_off() -> void:
	for ms in [Motion.PUSH_MS, Motion.DIALOG_MS, Motion.SHEET_MS, Motion.TOAST_MS, Motion.BAR_MS]:
		ok("motion_duration_%d_within_200" % ms, ms <= Motion.MAX_MS)
	var cfg := ConfigFile.new()
	UiPrefs.load_from(cfg)
	ok("motion_on_by_default", Motion.enabled())
	var p := Panel.new()
	p.size = Vector2(100, 100)
	root.add_child(p)
	Motion.dialog_in(p)
	ok("motion_on_animates", p.modulate.a == 0.0 and p.scale.x < 1.0, "alpha %.2f scale %.2f" % [p.modulate.a, p.scale.x])
	cfg.set_value("ui", "reduce_motion", true)
	ok("motion_off_with_reduce_motion", not Motion.enabled())
	var q := Panel.new()
	q.size = Vector2(100, 100)
	q.position = Vector2(10, 10)
	root.add_child(q)
	Motion.dialog_in(q)
	Motion.slide_in(q, Vector2(24, 0))
	Motion.fade_in(q)
	ok("motion_off_goes_straight_to_end", q.modulate.a == 1.0 and q.scale == Vector2.ONE and q.position == Vector2(10, 10),
			"alpha %.2f scale %s pos %s" % [q.modulate.a, q.scale, q.position])
	var n := Panel.new()
	root.add_child(n)
	Motion.to(n, "modulate:a", 0.5)
	ok("motion_off_to_is_immediate", is_equal_approx(n.modulate.a, 0.5), str(n.modulate.a))
	p.queue_free()
	q.queue_free()
	n.queue_free()
