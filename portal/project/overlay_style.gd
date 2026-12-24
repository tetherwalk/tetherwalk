# SPDX-License-Identifier: GPL-3.0-or-later

## How the portal's in-game overlays look and where they sit. ORIGINAL work: the frames are drawn pixel by
## pixel here (a chamfered outline, a coloured line, a light inner edge, then the fill; nothing is copied from any game's art), in the
## project's own pixel font. Two styles: "pixel" (a frame like a GBA text box) and "modern" (flat translucent boxes). The values come
## from overlay_prefs.gd. place is pure, so the checks can try every position at every screen size.
extends RefCounted

const OverlayPrefs := preload("res://overlay_prefs.gd")

const PX := 2 # screen pixels per art pixel
const ART := 12 # a frame is 12x12 art pixels; 4 of them on each side are the fixed 9-slice margins
const GAP := 4.0 # between stacked overlays and from an edge

# fill: the box; text/shade: its text and the drop shadow; edge/line/hi: the outline, the coloured line and the light inner edge;
# accent/btext: buttons; mfill/mtext: the modern style's dark box and its text
const PALETTES := {
	"textbox": {"fill": "f7f7f2", "text": "30343c", "shade": "c0c4cc", "edge": "20242c", "line": "5870a8", "hi": "dfe6f4", "accent": "5870a8", "btext": "ffffff", "mfill": "1c2230", "mtext": "f4f6ff"},
	"emerald": {"fill": "0f2a22", "text": "ebfff4", "shade": "04100b", "edge": "04100b", "line": "2fd37a", "hi": "1e5a45", "accent": "27c070", "btext": "03210f", "mfill": "07130f", "mtext": "ebfff4"},
	"night": {"fill": "141a3a", "text": "eef0ff", "shade": "05071a", "edge": "05071a", "line": "8a94f0", "hi": "2c3670", "accent": "6a74e0", "btext": "ffffff", "mfill": "0a0d22", "mtext": "eef0ff"},
	"sky": {"fill": "eaf5ff", "text": "1a3050", "shade": "b6cde6", "edge": "14283e", "line": "3a84d4", "hi": "cfe6fb", "accent": "3a84d4", "btext": "ffffff", "mfill": "0c2036", "mtext": "eaf5ff"},
	"rose": {"fill": "fff0f4", "text": "4a1e2c", "shade": "e6bccb", "edge": "3a1420", "line": "d4587a", "hi": "fbd6e0", "accent": "d4587a", "btext": "ffffff", "mfill": "2c0f1a", "mtext": "fff0f4"},
	"amber": {"fill": "fff6dc", "text": "4a3410", "shade": "e6d3a0", "edge": "3a280a", "line": "d49a22", "hi": "fbe6b0", "accent": "c88410", "btext": "ffffff", "mfill": "2a1c06", "mtext": "fff6dc"},
}

static var _cache := {} # [palette, part] -> StyleBoxTexture (textures are built once)


static func color(p: OverlayPrefs, part: String) -> Color:
	return Color(PALETTES[p.value("palette")][part])


static func modern(p: OverlayPrefs) -> bool:
	return p.value("style") == "modern"


## The colour of the text on this box (the arrow of the partner indicator takes it too)
static func text_color(p: OverlayPrefs) -> Color:
	return color(p, "mtext" if modern(p) else "text")


# ---- looks ------------------------------------------------------------------------------------------------------------------

## The box behind an overlay. pad_y: the room above and below the text (a strip over the game takes a little less)
static func panel_box(p: OverlayPrefs, pad_y := 8.0) -> StyleBox:
	var f := p.factor()
	if modern(p):
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(color(p, "mfill"), 0.82)
		sb.border_color = color(p, "line")
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(8)
		_margins(sb, 12.0 * f, pad_y * f)
		return sb
	var t := _frame(p.value("palette"), "box").duplicate() as StyleBoxTexture
	_margins(t, 14.0 * f, maxf(pad_y, 7.0) * f)
	return t


## A button of the overlay: state "normal" / "hover" / "pressed"; primary is the filled one (Go)
static func button_box(p: OverlayPrefs, state: String, primary: bool) -> StyleBox:
	var f := p.factor()
	var shade := 0.0 if state == "normal" else (0.12 if state == "hover" else -0.14)
	if modern(p):
		var sb := StyleBoxFlat.new()
		var base := color(p, "accent") if primary else color(p, "mfill").lightened(0.25)
		sb.bg_color = base.lightened(shade) if shade >= 0.0 else base.darkened(-shade)
		sb.border_color = color(p, "line")
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(6)
		_margins(sb, 14.0 * f, 8.0 * f)
		return sb
	var t := _frame(p.value("palette"), "%s_%s" % ["primary" if primary else "plain", state]).duplicate() as StyleBoxTexture
	_margins(t, 14.0 * f, 8.0 * f)
	if state == "pressed":
		t.content_margin_top += 2.0
		t.content_margin_bottom -= 2.0
	return t


static func skin_panel(panel: Control, p: OverlayPrefs, pad_y := 8.0) -> void:
	var sb := panel_box(p, pad_y)
	if panel is PanelContainer:
		panel.add_theme_stylebox_override("panel", sb)
	else:
		panel.add_theme_stylebox_override("normal", sb) # a Label used as a strip
	panel.modulate.a = p.opacity()
	panel.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR if modern(p) else CanvasItem.TEXTURE_FILTER_NEAREST


## The size one overlay label draws at: the player's own, or a smaller one for a long notice that would not fit
static func font_size(l: Label, px: int) -> void:
	l.add_theme_font_size_override("font_size", px)


static func skin_label(l: Label, p: OverlayPrefs) -> void:
	l.add_theme_font_size_override("font_size", p.font_px())
	l.add_theme_color_override("font_color", text_color(p))
	var shade := Color(0, 0, 0, 0.75) if modern(p) else color(p, "shade")
	l.add_theme_color_override("font_shadow_color", shade)
	l.add_theme_constant_override("shadow_offset_x", PX)
	l.add_theme_constant_override("shadow_offset_y", PX)


static func skin_button(b: Button, p: OverlayPrefs, primary: bool) -> void:
	for s in ["normal", "hover", "pressed", "disabled", "focus"]:
		b.add_theme_stylebox_override(s, button_box(p, s if s in ["hover", "pressed"] else "normal", primary))
	var txt := color(p, "btext") if primary else (color(p, "mtext") if modern(p) else color(p, "text"))
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(c, txt)
	b.add_theme_font_size_override("font_size", p.font_px())
	b.custom_minimum_size.y = maxf(56.0, 40.0 * p.factor()) # a thumb's size at every text size
	b.custom_minimum_size.x = b.custom_minimum_size.y # and never narrower than it is tall (a two-letter "Go" in some languages)
	b.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR if modern(p) else CanvasItem.TEXTURE_FILTER_NEAREST


## A label that is its own strip (the status band, the "..." of a shared box, the request count)
static func skin_strip(l: Label, p: OverlayPrefs) -> void:
	skin_panel(l, p, 5.0)
	skin_label(l, p)


static func _margins(sb: StyleBox, x: float, y: float) -> void:
	sb.content_margin_left = x
	sb.content_margin_right = x
	sb.content_margin_top = y
	sb.content_margin_bottom = y


# The 9-slice frame of a palette: part "box", or "plain_*" / "primary_*" + normal / hover / pressed for the buttons
static func _frame(palette: String, part: String) -> StyleBoxTexture:
	var key := [palette, part]
	if _cache.has(key):
		return _cache[key]
	var pal: Dictionary = PALETTES[palette]
	var fill := Color(pal.fill)
	var line := Color(pal.line)
	var hi := Color(pal.hi)
	if part != "box":
		var bits := part.split("_")
		fill = Color(pal.accent) if bits[0] == "primary" else Color(pal.fill).lerp(Color(pal.line), 0.18)
		hi = fill.lightened(0.3)
		line = fill.darkened(0.3)
		if bits[1] == "hover":
			fill = fill.lightened(0.14)
		elif bits[1] == "pressed":
			fill = fill.darkened(0.14)
			hi = line
	var img := Image.create_empty(ART, ART, false, Image.FORMAT_RGBA8)
	for y in ART:
		for x in ART:
			var cx := mini(x, ART - 1 - x)
			var cy := mini(y, ART - 1 - y)
			var c := fill
			if cx + cy <= 1:
				c = Color(0, 0, 0, 0) # the chamfered corner
			elif mini(cx, cy) == 0 or (cx == 1 and cy == 1):
				c = Color(pal.edge)
			elif mini(cx, cy) == 1:
				c = line
			elif mini(cx, cy) == 2:
				c = hi
			img.set_pixel(x, y, c)
	img.resize(ART * PX, ART * PX, Image.INTERPOLATE_NEAREST)
	var sb := StyleBoxTexture.new()
	sb.texture = ImageTexture.create_from_image(img)
	sb.set_texture_margin_all(4 * PX)
	_cache[key] = sb
	return sb


# ---- places -----------------------------------------------------------------------------------------------------------------

## The top-left of a box of this size. slot: where it sits (overlay_prefs.gd SLOTS); pic: the game picture; safe: the room the phone leaves
## (notch, corners, bars) the box stays inside; cursors: slot -> the next free y of that slot, kept by the caller so that boxes of the
## same slot stack (down from the top, the corner and the centre, up from the bottom); custom: the player's own spot as fractions of the
## room the box has inside the picture. Always inside safe.
static func place(slot: String, size: Vector2, pic: Rect2, safe: Rect2, cursors: Dictionary, custom := Vector2(0.5, 0.0)) -> Vector2:
	var at := Vector2()
	match slot:
		"custom":
			var room := (pic.size - size).max(Vector2.ZERO)
			at = pic.position + Vector2(room.x * custom.x, room.y * custom.y)
		"corner":
			at = Vector2(pic.end.x - size.x - GAP, cursors.get("corner", pic.position.y + GAP))
			cursors["corner"] = at.y + size.y + GAP
		"center":
			at = Vector2(pic.get_center().x - size.x / 2.0, cursors.get("center", pic.get_center().y - size.y / 2.0))
			cursors["center"] = at.y + size.y + GAP
		"bottom":
			var bottom: float = cursors.get("bottom", pic.end.y - GAP)
			at = Vector2(pic.get_center().x - size.x / 2.0, bottom - size.y)
			cursors["bottom"] = at.y - GAP
		_:
			at = Vector2(pic.get_center().x - size.x / 2.0, cursors.get("top", pic.position.y + GAP))
			cursors["top"] = at.y + size.y + GAP
	var most := (safe.end - size).max(safe.position)
	return at.clamp(safe.position, most)


## Moves a box clear of the blockers it overlaps (the touch keys). Each step tries, for every blocker, going below it (above it for the
## bottom slot), the other way, left of it and right of it, and takes the move that leaves the fewest overlaps; it stops at none. Stays
## inside safe. When that gets stuck, the nearest line clear of every key above or below any key. A crowded landscape phone may
## still leave an overlap: the keys are drawn over the boxes, so a key is never covered.
static func clear_of(r: Rect2, blockers: Array, safe: Rect2, up: bool) -> Vector2:
	var most := (safe.end - r.size).max(safe.position)
	r.position = r.position.clamp(safe.position, most)
	var hits := _hits(r, blockers)
	for _i in 4:
		if hits == 0:
			break
		var best := r.position
		var best_hits := hits
		for b: Rect2 in blockers:
			if not r.intersects(b.grow(GAP)):
				continue
			var below := Vector2(r.position.x, b.end.y + GAP)
			var above := Vector2(r.position.x, b.position.y - r.size.y - GAP)
			for c: Vector2 in [above if up else below, below if up else above, Vector2(b.position.x - r.size.x - GAP, r.position.y), Vector2(b.end.x + GAP, r.position.y)]:
				var moved := Rect2(c.clamp(safe.position, most), r.size)
				var n := _hits(moved, blockers)
				if n < best_hits:
					best = moved.position
					best_hits = n
		if best_hits == hits:
			break
		r.position = best
		hits = best_hits
	if hits > 0: # stuck between keys (a phone held upright: the boxes are as big as the picture): the nearest free line above or below any key
		var start := r.position
		var best_hits := hits
		for b: Rect2 in blockers:
			for y: float in [b.position.y - r.size.y - GAP, b.end.y + GAP]:
				var moved := Rect2(Vector2(start.x, y).clamp(safe.position, most), r.size)
				var n := _hits(moved, blockers)
				if n < best_hits or (n == best_hits and n < hits and absf(moved.position.y - start.y) < absf(r.position.y - start.y)):
					r.position = moved.position
					best_hits = n
	return r.position


static func _hits(r: Rect2, blockers: Array) -> int:
	var n := 0
	for b: Rect2 in blockers:
		if r.intersects(b.grow(GAP)):
			n += 1
	return n


## The width a one-line text needs in a box (so a short notice is a small box), at most cap
static func fit_width(l: Label, text: String, p: OverlayPrefs, extra: float, cap: float) -> float:
	var font := l.get_theme_font("font")
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, p.font_px()).x + PX
	return minf(w + extra * p.factor(), cap)