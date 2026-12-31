# SPDX-License-Identifier: GPL-3.0-or-later

## The samples of the setting "Skin tone" (settings.gd own_skin): one round swatch a tone, half lit and half in shade, coloured the way
## lib/skin.lua colours the character. The numbers are that file's (tests/check_skin_tones.gd compares them).
extends RefCounted

const TONES := {"game": [32, 32, 32, 0], "light": [32, 32, 32, 10], "tan": [29, 26, 23, 0], "brown": [24, 19, 16, 0], "dark": [18, 14, 13, 0]}
const LIT := [31, 24, 19]   # a skin colour of this app's own, 0 to 31 as the games count, for the sample only
const SHADE := [27, 18, 13]
const SIZE := 28

## The samples of "Clothes color" (own_clothes): the hues of lib/skin.lua M.CLOTHES, red, green and blue of 32.
const CLOTHES := {"game": [32, 32, 32], "red": [32, 3, 2], "blue": [3, 12, 32], "green": [4, 32, 6], "yellow": [32, 27, 0], "purple": [22, 3, 32],
	"orange": [32, 16, 0], "pink": [32, 8, 20], "teal": [2, 28, 25]}
## The samples of "Hair color" (own_hair): the colours of lib/skin.lua M.HAIRS, red, green and blue 0 to 31; "game" is a brown of this app's own.
const HAIRS := {"game": [17, 11, 7], "black": [8, 8, 10], "blond": [31, 26, 11], "red": [29, 11, 4], "blue": [9, 14, 30], "silver": [27, 28, 30]}

static var _made := {}
static var _dyed := {}
static var _haired := {}


## A round swatch of a hair colour.
static func hair_swatch(id: String) -> Texture2D:
	if not _haired.has(id):
		var h: Array = HAIRS.get(id, HAIRS.game)
		var lit := Color(h[0] / 31.0, h[1] / 31.0, h[2] / 31.0)
		_haired[id] = _round(lit, lit.darkened(0.3))
	return _haired[id]


## A round swatch of a clothes colour; "game" is a plain grey one.
static func clothes_swatch(id: String) -> Texture2D:
	if not _dyed.has(id):
		var h: Array = CLOTHES.get(id, CLOTHES.game)
		var lit := Color(0.6, 0.6, 0.6) if id == "game" else Color(h[0] / 32.0 * 0.85, h[1] / 32.0 * 0.85, h[2] / 32.0 * 0.85)
		_dyed[id] = _round(lit, lit.darkened(0.25))
	return _dyed[id]


## A colour (red, green and blue, 0 to 31) in a tone; an unknown tone leaves it as it is.
static func toned(rgb: Array, tone: String) -> Color:
	var t: Array = TONES.get(tone, TONES.game)
	var out: Array = []
	for i in 3:
		var v: int = (int(rgb[i]) * int(t[i])) >> 5
		out.append((v + (((31 - v) * int(t[3])) >> 5)) / 31.0)
	return Color(out[0], out[1], out[2])


static func swatch(tone: String) -> Texture2D:
	if not _made.has(tone):
		_made[tone] = _round(toned(LIT, tone), toned(SHADE, tone))
	return _made[tone]


static func _round(lit: Color, shade: Color) -> Texture2D:
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var edge := shade.darkened(0.45)
	var mid := (SIZE - 1) / 2.0
	for y in SIZE:
		for x in SIZE:
			var d := Vector2(x - mid, y - mid).length()
			var c := edge if d > mid - 2.0 else (lit if x + y < SIZE else shade)
			c.a = clampf(mid + 0.5 - d, 0.0, 1.0)
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)
