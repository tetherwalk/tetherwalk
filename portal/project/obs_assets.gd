# SPDX-License-Identifier: GPL-3.0-or-later

## The pixel styles' assets: the Gen 3 Normal font, the trainer card's badges and the Gym Leaders' pictures,
## as the game read them from the player's own ROM (lib/obs.lua O:assets, the status line's x.ob.as). Held in memory only and served
## to the OBS page as PNGs; nothing is written to disk, nothing is shipped. Every piece is validated: a wrong length, a bad hex string
## or one piece too many is dropped, and the store has hard limits so a bad status line cannot grow it without bound.
extends RefCounted

const CELL := 16 # a glyph is a 16x16 cell of four 8x8 tiles of 2 bits a pixel
const GLYPH_BYTES := 64
const ATLAS_COLS := 16
const MAX_GLYPHS := 256 # an atlas of 16 x 16 cells
const MAX_WIDTH := 16
const BADGE_BYTES := 1024 # 128x16 pixels, 4bpp
const PAL_BYTES := 32 # 16 colours of BGR555
const PIC_BYTES := 2048 # 64x64 pixels, 4bpp
const LEADERS := 8
const MAX_NAME := 16

var glyphs := {} # char -> {i: index in the atlas, w: advance in pixels}
var _cells: Array[PackedByteArray] = [] # the 64 bytes of each glyph, by index
var badge_set := -1 # 0 Hoenn, 1 Kanto; -1 until the badges came
var _badges := PackedByteArray() # PNG, 128x16
var leaders := {} # n (1-8) -> {name: String, png: PackedByteArray}
var version := 0 # bumps with every accepted piece: the page puts it in the picture's address so it never shows an old atlas
var _png := {} # "ink1", "shadow3"...: the atlas PNGs by kind and whole-pixel scale, built on demand and dropped when a piece arrives
var _img := {} # "ink" / "shadow": the 1x atlas Images, the source of the scaled ones


## The pieces a status line carries (x.ob.as: { f = glyphs } or { b = badges } or { l = a leader }) -> into the store. Returns true when
## something was accepted.
func take(status: Dictionary) -> bool:
	var x: Variant = status.get("x")
	var ob: Variant = x.get("ob") if x is Dictionary else null
	var piece: Variant = ob.get("as") if ob is Dictionary else null
	if not piece is Dictionary:
		return false
	var ok := false
	if piece.get("f") is Array:
		ok = _take_glyphs(piece.f) or ok
	if piece.get("b") is Dictionary:
		ok = _take_badges(piece.b) or ok
	if piece.get("l") is Dictionary:
		ok = _take_leader(piece.l) or ok
	if ok:
		version += 1
		_png.clear()
		_img.clear()
	return ok


func clear() -> void:
	glyphs.clear()
	_cells.clear()
	badge_set = -1
	_badges = PackedByteArray()
	leaders.clear()
	_png.clear()
	_img.clear()
	version += 1


func has_font() -> bool:
	return not glyphs.is_empty()


## What the feed says about the assets (obs_state.gd): the page needs this to place each character on the atlas
func info() -> Dictionary:
	var g := {}
	for ch in glyphs:
		g[ch] = [glyphs[ch].i, glyphs[ch].w]
	var lead: Array = []
	for n in range(1, LEADERS + 1):
		if leaders.has(n):
			lead.append({"n": n, "name": leaders[n].name})
	return {"v": version, "cols": ATLAS_COLS, "cell": CELL, "glyphs": g, "badges": badge_set, "leaders": lead}


## The font atlas as a PNG: white where the glyph has ink (ink = true) or its shadow (false), transparent elsewhere, every pixel drawn as a
## scale x scale square (1-4), so the page needs no image smoothing control. The page paints it through a CSS mask in the theme's colours.
func font_png(ink: bool, scale := 1) -> PackedByteArray:
	if _cells.is_empty():
		return PackedByteArray() # no font yet: nothing to serve
	scale = clampi(scale, 1, 4)
	var key := ("ink" if ink else "shadow") + str(scale)
	if not _png.has(key):
		var base := _atlas(ink)
		if scale > 1:
			base = base.duplicate()
			base.resize(base.get_width() * scale, base.get_height() * scale, Image.INTERPOLATE_NEAREST)
		_png[key] = base.save_png_to_buffer()
	return _png[key]


func badges_png() -> PackedByteArray:
	return _badges


func leader_png(n: int) -> PackedByteArray:
	return leaders[n].png if leaders.has(n) else PackedByteArray()


func _take_glyphs(list: Array) -> bool:
	var ok := false
	for g in list:
		if not (g is Array and g.size() == 3 and g[0] is String and g[0].length() == 1 and g[2] is String):
			continue
		var w := int(g[1]) if (g[1] is float or g[1] is int) else -1
		var hex: String = g[2]
		if w < 0 or w > MAX_WIDTH or hex.length() != 2 * GLYPH_BYTES or not hex.is_valid_hex_number(false):
			continue
		var ch: String = g[0]
		if glyphs.has(ch):
			continue
		if glyphs.size() >= MAX_GLYPHS:
			break
		glyphs[ch] = {"i": _cells.size(), "w": w}
		_cells.append(hex.hex_decode())
		ok = true
	return ok


func _take_badges(b: Dictionary) -> bool:
	var set := int(b.get("s")) if (b.get("s") is float or b.get("s") is int) else -1
	var hex: Variant = b.get("h")
	if set < 0 or set > 1 or not hex is String or hex.length() != 2 * (BADGE_BYTES + PAL_BYTES) or not hex.is_valid_hex_number(false):
		return false
	var png := _tiles_png(hex.hex_decode(), 128, 16, BADGE_BYTES, 16)
	if png.is_empty():
		return false
	badge_set = set
	_badges = png
	return true


func _take_leader(l: Dictionary) -> bool:
	var n := int(l.get("i")) if (l.get("i") is float or l.get("i") is int) else 0
	var hex: Variant = l.get("h")
	var name: Variant = l.get("n")
	if n < 1 or n > LEADERS or not name is String or not hex is String or leaders.has(n):
		return false
	if hex.length() != 2 * (PIC_BYTES + PAL_BYTES) or not hex.is_valid_hex_number(false):
		return false
	var png := _tiles_png(hex.hex_decode(), 64, 64, PIC_BYTES, 8)
	if png.is_empty():
		return false
	leaders[n] = {"name": _clean(name), "png": png}
	return true


# A name the page may print: letters, digits, space and a few marks, short
static func _clean(s: String) -> String:
	var out := ""
	for i in s.length():
		var c := s[i]
		if c.unicode_at(0) >= 32 and c.unicode_at(0) != 127 and c.unicode_at(0) < 0x250:
			out += c
	return out.strip_edges().substr(0, MAX_NAME)


# 4bpp tiles then a palette -> RGBA PNG. `per_row` tiles make a row of the picture; colour 0 is transparent, like on the GBA.
static func _tiles_png(b: PackedByteArray, w: int, h: int, data_len: int, per_row: int) -> PackedByteArray:
	var cols: Array[Color] = []
	for i in 16:
		var c := b[data_len + 2 * i] | (b[data_len + 2 * i + 1] << 8)
		cols.append(Color8((c & 31) * 255 / 31, ((c >> 5) & 31) * 255 / 31, ((c >> 10) & 31) * 255 / 31, 0 if i == 0 else 255))
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for t in data_len / 32:
		for i in 32:
			var v := b[t * 32 + i]
			var x := (t % per_row) * 8 + (i % 4) * 2
			var y := (t / per_row) * 8 + i / 4
			if x + 1 < w and y < h:
				img.set_pixel(x, y, cols[v & 15])
				img.set_pixel(x + 1, y, cols[v >> 4])
	return img.save_png_to_buffer()


## One pixel of a glyph (0 clear, 1 ink, 2 shadow, 3 clear): tiles TL +0, TR +16, BL +32, BR +48, each 8 rows of a u16 whose top bits are
## the leftmost pixel
static func glyph_pixel(cell: PackedByteArray, x: int, y: int) -> int:
	var tile := (y / 8) * 2 + (x / 8)
	var row := y % 8
	var v := cell[tile * 16 + row * 2] | (cell[tile * 16 + row * 2 + 1] << 8)
	return (v >> (14 - 2 * (x % 8))) & 3


# The 1x atlas of the ink (or the shadow) pixels
func _atlas(ink: bool) -> Image:
	var kind := "ink" if ink else "shadow"
	if _img.has(kind):
		return _img[kind]
	var want := 1 if ink else 2
	var rows := maxi(1, (_cells.size() + ATLAS_COLS - 1) / ATLAS_COLS)
	var img := Image.create_empty(ATLAS_COLS * CELL, rows * CELL, false, Image.FORMAT_RGBA8)
	for k in _cells.size():
		var ox := (k % ATLAS_COLS) * CELL
		var oy := (k / ATLAS_COLS) * CELL
		for y in CELL:
			for x in CELL:
				if glyph_pixel(_cells[k], x, y) == want:
					img.set_pixel(ox + x, oy + y, Color.WHITE)
	_img[kind] = img
	return img
