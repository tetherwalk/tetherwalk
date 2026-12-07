# SPDX-License-Identifier: GPL-3.0-or-later

## Where the game picture goes on a touch screen: a phone held upright puts it at the top safe edge,
## full width, with the keys under it; a phone held sideways (or a tablet) puts it full height in the middle, with the side bands left
## to the controller, wide enough for a D-pad whose arms are real touch targets. A screen with no touch keys keeps the picture centred
## and as large as it can be. a tablet held sideways (the expanded width class and wider, not short) has room
## to spare, so the picture takes back nearly the whole width and the keys float over its sides, semi-transparent (touch_pad.gd).
## One place, read by main.gd (the picture), touch_pad.gd (the keys) and the layout editor.
extends RefCounted

const UIScale := preload("res://ui_scale.gd")
const SafeFrame := preload("res://safe_frame.gd")
const VideoPrefs := preload("res://video_prefs.gd")

const MIN_KEY := 52.0           # a key's smallest side in units: 48 dp on the 420 dpi phone (1 unit = 0.95 dp)
const DPAD_MIN := 3.0 * MIN_KEY # the D-pad is a 3x3 grid: each arm is a key
const BAND_GAP := 4.0           # between a band's keys and the picture
const KEYS_ROOM := 300.0        # upright: the height the keys keep under the picture whatever the window's shape
const RATIO := 1.5              # the GBA picture, 240 x 160


## Sideways, the picture is always as tall as the screen (: the UI size scales the portal's text and buttons,
## never the game). The keys sit in the bands beside it when those are wide enough for the D-pad (a wide phone at Small); else they
## float over the picture's sides, semi-transparent (touch_pad.gd), as on a tablet. So the keys go over the picture: sideways, with
## touch keys, on the expanded width class or wider and not short (a tablet), or when a full-height picture leaves the bands too narrow.
static func overlaps(view: Vector2, touch: bool) -> bool:
	if not touch or view.x < view.y: # a square view counts as sideways, as in picture
		return false
	var cls := UIScale.size_class(view)
	if cls.width != UIScale.COMPACT and cls.width != UIScale.MEDIUM and not cls.short:
		return true
	return not bands_fit(view, SafeFrame.rect(view))


## Sideways: a full-height picture leaves each side a band wide enough for the keys (the safe margin, the D-pad's least width, the gap)
static func bands_fit(view: Vector2, safe: Rect2) -> bool:
	var band := maxf(safe.position.x, view.x - safe.end.x) + DPAD_MIN + BAND_GAP
	return view.x - 2.0 * band >= tall(view, safe) * RATIO - 0.5


## The height a sideways picture may take: the whole screen, less only what the phone itself cuts off at the top and bottom (a cutout,
## a system bar), not the portal's own gutter
static func tall(view: Vector2, safe: Rect2) -> float:
	return maxf(view.y - maxf(safe.position.y - SafeFrame.GUTTER, 0.0) - maxf(view.y - safe.end.y - SafeFrame.GUTTER, 0.0), 1.0)


## The picture's rectangle. view: the UI's size; safe: the room the phone leaves (SafeFrame.rect); touch: the on-screen keys are shown.
static func picture(view: Vector2, safe: Rect2, touch: bool) -> Rect2:
	if not touch:
		var k := minf(view.x / 240.0, view.y / 160.0)
		var sz := Vector2(240, 160) * k
		return Rect2((view - sz) / 2.0, sz)
	if view.y > view.x: # upright: at the top safe edge, the full width, never so tall that the keys lose their room
		var w := minf(view.x, (view.y - safe.position.y - KEYS_ROOM) * RATIO)
		w = maxf(w, 1.0)
		return Rect2(Vector2((view.x - w) / 2.0, safe.position.y), Vector2(w, w / RATIO))
	# sideways: as tall as the screen allows. The keys either have their bands beside it or float over its sides (overlaps)
	var edge := maxf(safe.position.x, view.x - safe.end.x)
	var ow := maxf(minf(tall(view, safe) * RATIO, view.x - 2.0 * edge), 1.0)
	var osz := Vector2(ow, ow / RATIO)
	var top := maxf(safe.position.y - SafeFrame.GUTTER, 0.0)
	var room := tall(view, safe)
	return Rect2(Vector2((view.x - osz.x) / 2.0, top + (room - osz.y) / 2.0), osz)


## The picture rectangle after the player's choices. scale "integer" snaps the size down to a whole multiple
## of 240 x 160 (never below x1), centred in the rectangle it replaces; position "centre" on an upright touch screen puts the picture in the
## middle of the room between the top safe edge and the keys instead of against the edge. `ppu` is the screen pixels one unit of `view` is
## drawn with (a shell seat or a 125 % UI scale does not show a unit as one pixel); the snap counts the game's own pixels on screen,
## so a x2 picture is 480 real pixels wide. 1.0 (the default) counts units.
static func adjust(pic: Rect2, view: Vector2, safe: Rect2, touch: bool, scale_mode: String, position_mode: String, ppu := 1.0) -> Rect2:
	var out := pic
	if scale_mode == "integer":
		var k := maxf(ppu, 0.01)
		var f := maxf(floorf(pic.size.x * k / 240.0 + 0.001), 1.0)
		var sz := Vector2(240, 160) * f / k
		if sz.x < pic.size.x or sz.y < pic.size.y:
			var upright := touch and view.y > view.x
			var y := pic.position.y if upright else pic.position.y + (pic.size.y - sz.y) / 2.0 # upright keeps the top edge
			out = Rect2(Vector2(pic.position.x + (pic.size.x - sz.x) / 2.0, y), sz)
	if touch and view.y > view.x and position_mode == "centre":
		var room := view.y - safe.position.y - KEYS_ROOM
		out.position.y = safe.position.y + maxf((room - out.size.y) / 2.0, 0.0)
	return out


## The room the notices and the partner card use. Upright with touch keys: the strip between the picture and the keys; else the
## picture itself. A strip too short to hold a notice falls back to the picture.
static func overlay_room(view: Vector2, safe: Rect2, pic: Rect2, keys_top: float, touch: bool) -> Rect2:
	if touch and view.y > view.x:
		var room := Rect2(safe.position.x, pic.end.y, safe.size.x, keys_top - pic.end.y)
		if room.size.y >= 72.0:
			return room
	return pic


## Where the story panel (extras_overlay.gd) goes. In the strip between the picture and the keys (a phone upright) it keeps the
## slot the player chose for the partner indicator; over the picture the default "top" (centre, where the Menu handle and the
## game's own banners are) becomes the top-right corner, a narrow card that leaves the middle of the picture free. A slot the player
## picked on purpose (centre, bottom, a spot of his own) is respected.
static func extras_slot(slot: String, in_strip: bool) -> String:
	return slot if in_strip or slot != "top" else "corner"


## The screen pixels one UI unit takes in `win` (a shell seat or a scaled desktop does not show a unit as one pixel)
static func px_per_unit(vp: Viewport) -> float:
	var win := vp as Window
	if win == null: # a plain SubViewport (the checks' probes): one unit is one pixel there
		return 1.0
	var px := UIScale.window_px(win)
	return maxf(minf(px.x / UIScale.DESIGN.x, px.y / UIScale.DESIGN.y) * win.content_scale_factor, 0.01)


## The picture as the game draws it after the [video] choices. Upright on a touch screen the strip between the picture
## and the keys is for the status band and the partner indicator; when both are off (strip_used false) and the player never picked a
## position, the picture sits in the middle of the room instead of leaving one empty block under it. A position the player picked is kept.
## One place for the game, the touch layout editor and the overlay editor, so they all show the same picture.
static func placed(view: Vector2, safe: Rect2, touch: bool, strip_used := true, ppu := 1.0) -> Rect2:
	return adjust(picture(view, safe, touch), view, safe, touch, str(VideoPrefs.value("scale")), VideoPrefs.effective_position(strip_used), ppu)


## Where an editor's bar of `box` size goes: upright it is the strip under the picture, landscape the bottom of the safe frame, and
## either way it never covers a control being edited: the nearest of a few candidate spots that covers the fewest key pixels wins (the
## picture is only outlined, a bar over it costs little). `keys`: the visible controls in the editor's own coordinates.
static func bar_spot(view: Vector2, safe: Rect2, box: Vector2, keys: Array[Rect2], pic: Rect2) -> Vector2:
	var upright := view.y > view.x
	var want := Vector2((view.x - box.x) / 2.0, pic.end.y + 4.0 if upright else safe.end.y - box.y - 8.0)
	var lo := safe.position.y
	var hi := maxf(lo, safe.end.y - box.y)
	var xs: Array[float] = [want.x, safe.position.x + 8.0, safe.end.x - box.x - 8.0]
	var ys: Array[float] = [want.y, lo, hi]
	for k in keys:
		ys.append(k.position.y - box.y - 8.0)
		ys.append(k.end.y + 8.0)
	var best := want
	var best_cost := INF
	for x in xs:
		for y0 in ys:
			var y := clampf(y0, lo, hi)
			var r := Rect2(clampf(x, safe.position.x, maxf(safe.position.x, safe.end.x - box.x)), y, box.x, box.y)
			var cost := 0.0
			for k in keys:
				var c := r.intersection(k)
				cost += c.size.x * c.size.y * 1000.0
			if upright:
				var c := r.intersection(pic)
				cost += c.size.x * c.size.y
			cost += r.position.distance_to(want)
			if cost < best_cost - 0.01:
				best_cost = cost
				best = r.position
	return best

