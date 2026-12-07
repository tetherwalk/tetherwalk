# SPDX-License-Identifier: GPL-3.0-or-later

## The streamer panel: the teams drawn by the portal itself over the game, for a
## phone that streams its own screen (no OBS on the phone). It reads the OBS feed (ObsControl.feed, obs_state.gd), so the same privacy
## filter holds: the room code and the real names never show unless the streamer turned them on on the OBS page. Per side: the party
## icons read from the player's own ROM, the level, an HP bar, a fainted Pokémon dimmed, then the badges, the fallen and the lives.
## main.gd places it (_place_stream_panel) by the extras box's rules and picks the form the room allows; this only draws.
extends PanelContainer

const OverlayPrefs := preload("res://overlay_prefs.gd")
const StreamPrefs := preload("res://stream_prefs.gd")
const Lang := preload("res://lang.gd")
const ObsPrefs := preload("res://obs_prefs.gd")
const UITheme := preload("res://ui_theme.gd")
const Tokens := preload("res://theme_tokens.gd")

const SLOTS := 6
const LABEL_W := 104.0 # full form: the column of a side's name and counters (unit = the overlay size factor)
const CELL := 44.0 # full form: one Pokémon's column
const ICON := 32.0 # the ROM icon's own size
const C_ICON := 24.0 # compact form: an icon
const C_LABEL := 56.0 # compact form: the room of a side's name in front of its icons
const MIN_FULL := 0.75 # the full form is not squeezed below this: the compact one is taken instead
const DIM := 0.35 # a fainted Pokémon (or an empty slot's outline)
const NAME_CONTRAST := 3.0 # a side's name is drawn in its team colour only when that reads this well on the panel; else in the text colour


# The custom-drawn rows: one per side. Full: [name / counters] then six columns (icon with its level, HP bar under it). Compact: the
# name cut short, six small icons, the counters. The counters are drawn marks (a badge, a headstone for the fallen, a heart for the
# lives) and a number, so they read the same in every language and fit a phone's strip.
class Body extends Control:
	var rows: Array = []
	var compact := false
	var unit := 1.0
	var scale_k := 1.0 # < 1 when the room is narrower or lower than the natural size
	var width := 0.0
	var tint := Color.WHITE # the text colour of the look: counters, outlines, the empty slots
	var ground := Color.BLACK # the panel colour: what a level's outline melts into
	var hp: Array = [Color.GREEN, Color.YELLOW, Color.RED] # the look's HP bar colours: ok, mid, low
	var font: Font # the look's font (pixel: the portal's pixel font); null: the theme's
	var font_px := 16
	var textures := {}

	func get_font() -> Font:
		return font if font != null else get_theme_font("font", "Label")

	# The bar's colour by the share left, with the page's thresholds (obs.js: 20 % and 50 %)
	func hp_color(frac: float) -> Color:
		return hp[0] if frac > 0.5 else (hp[1] if frac > 0.2 else hp[2])

	func k() -> float:
		return unit * scale_k

	func fs() -> int:
		return maxi(8, int(roundf(font_px * scale_k)))

	func small_fs() -> int:
		return maxi(8, int(roundf(font_px * 0.75 * scale_k)))

	func row_h() -> float:
		if compact:
			return maxf(C_ICON * k(), fs()) + 4.0 * k()
		return maxf(2.0 * fs() + 4.0 * k(), ICON * k() + 7.0 * k()) + 4.0 * k()

	func _get_minimum_size() -> Vector2:
		return Vector2(width, rows.size() * row_h())

	func _draw() -> void:
		var font := get_font()
		var y := 0.0
		for r: Dictionary in rows:
			if compact:
				_draw_compact(font, r, y)
			else:
				_draw_full(font, r, y)
			y += row_h()

	# A side's name: its font size steps down (to the small size at most) before the name is cut, so "Compañero" or a long plate fits
	func name_px(font: Font, t: String, w: float) -> int:
		var px := fs()
		while px > small_fs() and font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > w:
			px -= 1
		return px

	func _text(font: Font, at: Vector2, t: String, w: float, px: int, c: Color) -> void:
		draw_string_outline(font, at, t, HORIZONTAL_ALIGNMENT_LEFT, w, px, maxi(2, int(roundf(3.0 * k()))), Color(ground, c.a * 0.8))
		draw_string(font, at, t, HORIZONTAL_ALIGNMENT_LEFT, w, px, c)

	# The badges, the fallen and (with the lives rule) the lives, from x; returns the x after them
	func _counters(font: Font, r: Dictionary, x: float, mid: float) -> float:
		var g := 10.0 * k()
		var items := [["badge", str(r.badges)], ["fallen", str(r.deaths)]]
		if r.has("lives"):
			items.append(["heart", "%d/%d" % [r.lives, r.lives_max]])
		for it in items:
			_glyph(it[0], Rect2(x, mid - g / 2.0, g, g))
			x += g + 2.0 * k()
			draw_string(font, Vector2(x, mid - font.get_height(fs()) / 2.0 + font.get_ascent(fs())), it[1], HORIZONTAL_ALIGNMENT_LEFT, -1, fs(), tint)
			x += font.get_string_size(it[1], HORIZONTAL_ALIGNMENT_LEFT, -1, fs()).x + 6.0 * k()
		return x

	func _draw_full(font: Font, r: Dictionary, y: float) -> void:
		var lw := LABEL_W * k()
		var npx := name_px(font, r.label, lw - 4.0 * k())
		draw_string(font, Vector2(0, y + font.get_ascent(fs())), r.label, HORIZONTAL_ALIGNMENT_LEFT, lw - 4.0 * k(), npx, r.color)
		_counters(font, r, 0.0, y + fs() + 4.0 * k() + fs() / 2.0)
		var cell := (size.x - lw) / SLOTS
		var icon := minf(ICON * k(), cell - 2.0)
		for i in SLOTS:
			var x := lw + i * cell
			var rect := Rect2(x + (cell - icon) / 2.0, y + 1.0, icon, icon)
			if i >= r.slots.size():
				draw_rect(rect.grow(-4.0 * k()), Color(tint, 0.2), false, 1.0)
				continue
			var s: Dictionary = r.slots[i]
			var a := DIM if s.fainted else 1.0
			_icon(s.species, rect, a)
			if s.egg:
				continue
			var lv := str(s.level)
			var lw2 := font.get_string_size(lv, HORIZONTAL_ALIGNMENT_LEFT, -1, small_fs()).x
			_text(font, Vector2(rect.end.x - lw2, rect.end.y - font.get_descent(small_fs())), lv, -1, small_fs(), Color(tint, a))
			var bar := Rect2(x + 3.0 * k(), rect.end.y + 2.0 * k(), cell - 6.0 * k(), 4.0 * k())
			draw_rect(bar, Color(tint, 0.22))
			if s.frac > 0.0:
				draw_rect(Rect2(bar.position, Vector2(bar.size.x * s.frac, bar.size.y)), hp_color(s.frac))
			draw_rect(bar, Color(tint, a), false, 1.0)

	func _draw_compact(font: Font, r: Dictionary, y: float) -> void:
		var mid := y + row_h() / 2.0
		var npx := name_px(font, r.label, C_LABEL * k() - 4.0 * k())
		draw_string(font, Vector2(0, mid - font.get_height(npx) / 2.0 + font.get_ascent(npx)), r.label, HORIZONTAL_ALIGNMENT_LEFT, C_LABEL * k() - 4.0 * k(), npx, r.color)
		var x := C_LABEL * k()
		var icon := C_ICON * k()
		for i in SLOTS:
			var rect := Rect2(x, mid - icon / 2.0, icon, icon)
			if i < r.slots.size():
				var s: Dictionary = r.slots[i]
				_icon(s.species, rect, DIM if s.fainted else 1.0)
			else:
				draw_rect(rect.grow(-3.0 * k()), Color(tint, 0.2), false, 1.0)
			x += icon + 2.0 * k()
		_counters(font, r, x + 4.0 * k(), mid)

	# The compact form's small marks, drawn (no font glyph needed): a badge (diamond), the fallen (a headstone), lives (a heart)
	func _glyph(kind: String, r: Rect2) -> void:
		var c := r.get_center()
		var h := r.size.x / 2.0
		match kind:
			"badge":
				draw_colored_polygon(PackedVector2Array([c + Vector2(0, -h), c + Vector2(h, 0), c + Vector2(0, h), c + Vector2(-h, 0)]), hp[1])
			"fallen":
				draw_rect(Rect2(r.position.x + h * 0.3, r.position.y + h * 0.6, h * 1.4, h * 1.4), Color(tint, 0.7))
				draw_circle(Vector2(c.x, r.position.y + h * 0.7), h * 0.7, Color(tint, 0.7))
			_:
				draw_circle(c + Vector2(-h * 0.45, -h * 0.2), h * 0.5, hp[2])
				draw_circle(c + Vector2(h * 0.45, -h * 0.2), h * 0.5, hp[2])
				draw_colored_polygon(PackedVector2Array([c + Vector2(-h * 0.95, 0), c + Vector2(h * 0.95, 0), c + Vector2(0, h)]), hp[2])

	func _icon(sp: int, rect: Rect2, alpha: float) -> void:
		var t: Texture2D = textures.get(sp)
		if t != null:
			draw_texture_rect(t, rect, false, Color(1, 1, 1, alpha))
		else:
			draw_rect(rect.grow(-4.0 * k()), Color(tint, 0.35 * alpha))


var title_label: Label
var cta_label: Label
var body: Body
var form := "full" # what is drawn now; main.gd picks it from the room (StreamPrefs "form" is the most it may take)
var last_rows: Array = []
var last_key := ""
var textures := {} # species -> ImageTexture, built once from ObsControl.icons (the ROM's own icons); emptied with them
var tint := Color.WHITE
var ov := OverlayPrefs.new() # the overlay size and opacity last applied (the colours and the font come from the OBS look, set_look)
var colours := {} # the look's colour table (ObsPrefs SKIN_COLOUR_KEYS) as Colors
var pixel := false # the pixel look: square stepped box, the portal's pixel font
var look_key := ""


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 2)
	title_label = _label(col)
	body = Body.new()
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.textures = textures
	col.add_child(body)
	cta_label = _label(col)
	add_child(col)
	set_look(ObsPrefs.new())
	hide()


func _label(col: VBoxContainer) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.clip_text = true
	l.hide()
	col.add_child(l)
	return l


## The size and opacity of the overlays (the player's Overlays page). The look itself (colours, box, font) is the OBS page's: set_look
func apply(p: OverlayPrefs) -> void:
	ov = p
	_style()


## The OBS page's choices make the panel's look: the same colour table the page is checked against (ObsPrefs.panel_colours:
## the skin's own colours, else the chosen palette's), and the pixel look draws a stepped square box in the portal's pixel font. The
## shapes differ from the page's; the colours do not. Called with every status line, so it only restyles when the look changed.
func set_look(op: ObsPrefs) -> void:
	var px: bool = op.value("look") == "pixel" or op.value("style") == "pixel"
	var table := op.panel_look()
	var key := var_to_str([table, px])
	if key == look_key:
		return
	look_key = key
	pixel = px
	colours = {}
	for k in table:
		colours[k] = Color(table[k])
	_style()


func _style() -> void:
	var f := ov.factor()
	var ink: Color = colours.text
	var ground: Color = colours.panel
	var sb := StyleBoxFlat.new()
	sb.bg_color = ground
	sb.border_color = Color(ink, 0.9 if pixel else 0.25)
	sb.set_border_width_all(maxi(2, int(roundf(2.0 * f))) if pixel else 1)
	sb.set_corner_radius_all(3 if pixel else int(roundf(float(Tokens.RADIUS_DIALOG) * f)))
	sb.corner_detail = 1 if pixel else 8 # the pixel box's corners are cut square, not round
	sb.content_margin_left = 10.0 * f
	sb.content_margin_right = 10.0 * f
	sb.content_margin_top = 5.0 * f
	sb.content_margin_bottom = 5.0 * f
	add_theme_stylebox_override("panel", sb)
	modulate.a = ov.opacity()
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if pixel else CanvasItem.TEXTURE_FILTER_LINEAR
	tint = ink
	var fnt: Font = UITheme.pixel_font() if pixel else ThemeDB.fallback_font
	var shadow := Color(0, 0, 0, 0.0 if ground.get_luminance() > 0.5 else 0.6)
	for l in [title_label, cta_label]:
		l.add_theme_font_override("font", fnt)
		l.add_theme_font_size_override("font_size", ov.font_px())
		l.add_theme_color_override("font_color", ink)
		l.add_theme_color_override("font_shadow_color", shadow)
		l.add_theme_constant_override("shadow_offset_x", 2 if pixel else 1)
		l.add_theme_constant_override("shadow_offset_y", 2 if pixel else 1)
	# the call-to-action band is a bar in the first team's colour, its text in whichever of the panel and the text colour reads better on it
	var band := StyleBoxFlat.new()
	band.bg_color = colours.team1
	band.set_corner_radius_all(0 if pixel else Tokens.RADIUS)
	band.content_margin_left = 6.0 * f
	band.content_margin_right = 6.0 * f
	cta_label.add_theme_stylebox_override("normal", band)
	var on_band: Color = ground if _contrast(ground, colours.team1) >= _contrast(ink, colours.team1) else ink
	cta_label.add_theme_color_override("font_color", on_band)
	cta_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0))
	body.font = fnt
	body.unit = f
	body.font_px = ov.font_px()
	body.tint = ink
	body.ground = ground
	body.hp = [colours.hp_ok, colours.hp_mid, colours.hp_low]
	if not last_rows.is_empty():
		body.rows = _coloured(last_rows)
	body.update_minimum_size()
	body.queue_redraw()
	reset_size()


# The WCAG contrast ratio of two colours (1 to 21)
static func _contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


static func _lum(c: Color) -> float:
	var ch := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * ch.call(c.r) + 0.7152 * ch.call(c.g) + 0.0722 * ch.call(c.b)


## What the panel draws, from the OBS feed and the panel's preferences: [{who, label, slots: [{species, level, frac, fainted, egg}],
## badges, deaths, lives?, lives_max?, badges_label, fallen_label, lives_label}]. Pure, so the checks read it without drawing. The plate
## the streamer typed replaces the feed's own label of his side ("You", or his name when the OBS page shows names).
static func rows(feed: Dictionary, sp: StreamPrefs) -> Array:
	var out: Array = []
	if feed.get("live") != true:
		return out
	var labels: Dictionary = feed.get("labels", {}) if feed.get("labels") is Dictionary else {}
	var side: String = sp.value("side")
	for who in ["me", "partner"]:
		if side != "both" and side != who:
			continue
		var s: Variant = feed.get(who)
		if not s is Dictionary or s.is_empty():
			continue
		var label: String = s.get("label", "")
		if who == "me" and sp.value("plate") != "":
			label = sp.value("plate")
		var slots: Array = []
		for m in (s.get("party") if s.get("party") is Array else []):
			if not m is Dictionary or slots.size() >= SLOTS:
				continue
			var mx := maxi(int(m.get("max", 0)), 1)
			var hp := int(m.get("hp", 0))
			var egg: bool = m.get("egg", false) == true
			slots.append({"species": int(m.get("species", 0)), "level": int(m.get("level", 0)), "frac": clampf(float(hp) / mx, 0.0, 1.0),
				"fainted": hp <= 0 and not egg, "egg": egg})
		var r := {"who": who, "label": label, "slots": slots, "badges": int(s.get("badges", 0)), "deaths": int(s.get("deaths", 0)),
			"badges_label": str(labels.get("badges", "Badges")), "fallen_label": str(labels.get("fallen", "Fallen")),
			"lives_label": str(labels.get("lives", "Lives"))}
		if s.has("lives") and s.has("lives_max"):
			r["lives"] = int(s.lives)
			r["lives_max"] = int(s.lives_max)
		out.append(r)
	return out


## Every text the panel would put on the screen (the privacy check reads this)
static func texts(rs: Array, sp: StreamPrefs) -> PackedStringArray:
	var out: PackedStringArray = []
	for t in [sp.value("title"), sp.value("cta")]:
		if t != "":
			out.append(t)
	for r: Dictionary in rs:
		out.append(r.label)
		out.append("%s %d" % [r.badges_label, r.badges])
		out.append("%s %d" % [r.fallen_label, r.deaths])
		if r.has("lives"):
			out.append("%s %d/%d" % [r.lives_label, r.lives, r.lives_max])
	return out


## Takes the feed and the ROM icons (species -> PNG bytes). Returns whether there is anything to show. Redraws only when what is drawn changed.
func show_feed(feed: Dictionary, icons: Dictionary, sp: StreamPrefs) -> bool:
	if icons.is_empty() and not textures.is_empty():
		textures.clear() # the game left: the next one may be another ROM
	for s in icons:
		if not textures.has(s):
			var img := Image.new()
			if img.load_png_from_buffer(icons[s]) == OK:
				textures[s] = ImageTexture.create_from_image(img)
	var rs := rows(feed, sp)
	var key := var_to_str([rs, textures.size(), sp.value("title"), sp.value("cta")])
	if key != last_key:
		last_key = key
		last_rows = rs
		title_label.text = sp.value("title")
		title_label.visible = title_label.text != ""
		cta_label.text = sp.value("cta")
		cta_label.visible = cta_label.text != ""
		body.rows = _coloured(rs)
		body.update_minimum_size()
		body.queue_redraw()
	return not rs.is_empty()


func _coloured(rs: Array) -> Array:
	var out: Array = []
	for r: Dictionary in rs:
		var c := r.duplicate()
		var team: Color = colours.team1 if r.who == "me" else colours.team2
		c["color"] = team if _contrast(colours.panel, team) >= NAME_CONTRAST else tint
		out.append(c)
	return out


## The natural width of a form at scale 1 (unit = the overlay size)
func natural_width(compact: bool) -> float:
	var u := body.unit
	var font := body.get_font()
	var digits := 0.0
	for t in ["8", "00", "0/0"]: # the counters' numbers
		digits += font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, body.font_px).x
	if compact:
		return (C_LABEL + SLOTS * (C_ICON + 2.0) + 4.0 + 3.0 * (12.0 + 6.0)) * u + digits + _chrome().x
	return maxf(LABEL_W * u, 3.0 * (12.0 + 6.0) * u + digits) + SLOTS * CELL * u + _chrome().x


func _chrome() -> Vector2:
	var sb := get_theme_stylebox("panel")
	return sb.get_minimum_size() if sb != null else Vector2.ZERO


## Lays the panel out in a form inside `width` x `height` (the room its place leaves): a larger form scales down (never below half).
## Returns whether it fits; the full form does not count as fitting below MIN_FULL (main.gd then takes the compact one).
func fit(compact: bool, width: float, height: float) -> bool:
	form = "compact" if compact else "full"
	body.compact = compact
	var nat := natural_width(compact)
	var w := minf(width, nat if compact else nat * 1.25) # the full form stretches a little over a wide strip
	var k := clampf(w / nat, 0.5, 1.0)
	for _try in 12:
		_scale(k, w)
		if size.y <= height + 0.5 or k <= 0.5:
			break
		k = maxf(0.5, minf(k - 0.05, k * height / size.y))
	return size.y <= height + 0.5 and (compact or k >= MIN_FULL)


func _scale(k: float, w: float) -> void:
	body.scale_k = k
	body.width = maxf(w - _chrome().x, 1.0)
	for l in [title_label, cta_label]:
		l.add_theme_font_size_override("font_size", maxi(8, int(roundf(body.font_px * k))))
		l.custom_minimum_size.x = 0.0
	body.update_minimum_size()
	body.queue_redraw()
	reset_size()
	size.x = w
