# SPDX-License-Identifier: GPL-3.0-or-later

## The pixel-art background behind the lobby screens (the data of the five looks
## is bg_themes.gd). One look per game, chosen with set_theme_id; the portal shows `brand` when no game is chosen. Four layers: a
## dithered ground ramp, a scrolling motif tile with lit nodes, pixel particles and the dark veil that keeps text readable. No game
## art is used anywhere: every pixel comes from a rule.
## 
## Crisp pixels, smooth motion: the look sits on a 4-screen-pixel art grid (PX), the motion is in whole SCREEN pixels. The ground and
## the veil are small textures stretched with nearest filtering, the motif is one repeating texture (each art pixel pre-scaled to a
## PX x PX block) scrolled by a whole-pixel region offset, and every particle is placed at a screen pixel as PX x PX blocks. The
## scene is a pure function of (theme, size, time), so a still frame is reproducible.
## 
## Modes (UiPrefs.background): animated, still (one frame, nothing moves) and off (a flat ground). Reduce motion and high contrast turn
## animated into still. The node draws nothing and runs no _process while the game is on screen (set_active), behind an opaque screen
## (set_covered), when the window is not in front, and after 60 s without input (it keeps the frame it had). The frame rate is capped
## (max_fps: about 60, also on a faster display, and 30 on a phone), and between two of its frames nothing else is drawn either: the
## lobby runs in Godot's low-processor mode (VideoPrefs.sync_power).
extends Control

const Themes := preload("res://bg_themes.gd")
const UITheme := preload("res://ui_theme.gd")
const UiPrefs := preload("res://ui_prefs.gd")

const PX := 4 # screen pixels per art pixel
const FADE := 0.3 # seconds: a look change cross-fades, ease-out (150 ms under Reduce motion)
const FADE_STILL := 0.15
const STILL_TIME := 20.0 # the scene time of a still frame
const IDLE_STILL := 60.0 # seconds without input before the animation settles on its frame
const REF_AREA := 320.0 * 180.0 # particle counts are written for a 1280x720 view
const MARGIN := 8 # art pixels a particle may leave the view by before it wraps
const BAYER: Array[int] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
const PAIR_LINK := Color("c9d4ff")

# The veil: alpha at a height (0 top .. 1 foot), as [height, alpha] stops. In the dark theme it is drawn in the look's deepest colour; the
# header band is the lightest (the picture shows there) and it closes towards the foot, where the rows are. In the light theme it is the
# palette's page colour, so dark text stands on a light page with the picture faint behind it. High contrast puts a flat 0.92 over the
# still frame.
const VEIL_DARK := [[0.0, 0.64], [0.2, 0.45], [0.65, 0.45], [0.9, 0.8], [1.0, 0.8]]
const VEIL_LIGHT := [[0.0, 0.9], [0.2, 0.9], [0.65, 0.9], [0.9, 0.92], [1.0, 0.92]]
const VEIL_HIGH := [[0.0, 0.92], [1.0, 0.92]]

var max_fps := 30 if OS.has_feature("mobile") else 60

var _theme_id := Themes.DEFAULT
var _mode := "animated" # what is drawn now: animated, still or off
var _t := 0.0 # scene time while animating
var _active := true # false while the game is on screen
var _covered := false # true behind an opaque screen (Settings)
var _focused := true
var _idle := 0.0
var _accum := 0.0
var _layer: Dictionary = {} # the look in force, built for the current size
var _prev: Dictionary = {} # the look being faded out, frozen at _prev_t
var _prev_t := 0.0
var _fade_left := 0.0
var _fade_len := FADE


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	resized.connect(_rebuild)
	UITheme.bind(self, func(n): n._rebuild()) # the veil follows the theme and the contrast
	refresh()


## The look to wear (a bg_themes.gd id); the old one fades out. Changes nothing while the node is not drawing.
func set_theme_id(id: String) -> void:
	if not Themes.THEMES.has(id):
		id = Themes.DEFAULT
	if id == _theme_id:
		return
	_theme_id = id
	if _layer.is_empty() or not visible or _mode == "off":
		_layer = {}
		_prev = {}
		_fade_left = 0.0
		queue_redraw()
		return
	_prev = _layer
	_prev_t = _scene_time()
	_layer = _make_layer(id)
	_fade_len = FADE if _mode == "animated" else FADE_STILL
	_fade_left = _fade_len
	_sync()


func theme_id() -> String:
	return _theme_id


## False while the game covers the screen: the node hides and stops (the emulator needs the time).
func set_active(on: bool) -> void:
	_active = on
	_sync()


## True behind an opaque full screen (Settings): nothing to draw for it.
func set_covered(on: bool) -> void:
	_covered = on
	if not on:
		refresh()
	else:
		_sync()


## Reads the background setting again (the player may have changed it, or Reduce motion).
func refresh() -> void:
	var was := _mode
	_mode = _effective_mode()
	if was != _mode:
		_prev = {}
		_fade_left = 0.0
	_sync()


func mode() -> String:
	return _mode


static func _effective_mode() -> String:
	var m := UiPrefs.background()
	if m == "animated" and (UiPrefs.reduce_motion() or UiPrefs.high_contrast()):
		return "still"
	return m


func _animating() -> bool:
	return visible and _mode == "animated" and _focused and _idle < IDLE_STILL


func _sync() -> void:
	visible = _active and not _covered
	set_process(visible and _focused and (_animating() or _fade_left > 0.0))
	queue_redraw()


func _scene_time() -> float:
	return STILL_TIME if _mode == "still" else _t


func _rebuild() -> void:
	_layer = {}
	_prev = {}
	_fade_left = 0.0
	_mode = _effective_mode()
	_sync()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_focused = false
			_sync()
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_WM_WINDOW_FOCUS_IN:
			_focused = true
			_sync()


func _input(_event: InputEvent) -> void:
	var asleep := _idle >= IDLE_STILL
	_idle = 0.0
	if asleep:
		_sync()


func _process(delta: float) -> void:
	_accum += delta
	if _fade_left > 0.0:
		_fade_left = maxf(0.0, _fade_left - delta)
		if _fade_left == 0.0:
			_prev = {}
	if _mode == "animated":
		_t += delta
		_idle += delta
	if _fade_left <= 0.0 and not _animating():
		_sync() # the fade is over and nothing moves: stop running
		return
	if _fade_left <= 0.0 and _accum < 1.0 / max_fps - 0.0035: # every frame at 60 Hz, one in two at 120 or 144: an even step
		return
	_accum = 0.0
	queue_redraw()


# ---- drawing --------------------------------------------------------------------------------------------------------------------

func _draw() -> void:
	var view := Rect2(Vector2.ZERO, size)
	if _mode == "off" or size.x < 1.0 or size.y < 1.0:
		draw_rect(view, UITheme.palette().bg)
		return
	if _layer.is_empty():
		_layer = _make_layer(_theme_id)
	if _fade_left > 0.0 and not _prev.is_empty():
		var k := clampf(1.0 - _fade_left / _fade_len, 0.0, 1.0)
		_draw_scene(_prev, _prev_t, 1.0)
		_draw_scene(_layer, _scene_time(), 1.0 - pow(1.0 - k, 4.0)) # ease-out
	else:
		_draw_scene(_layer, _scene_time(), 1.0)


func _draw_scene(L: Dictionary, t: float, k: float) -> void:
	var th: Dictionary = L.th
	var w: int = L.w
	var h: int = L.h
	var area := Rect2(0, 0, w * PX, h * PX)
	var tint := Color(1, 1, 1, k)
	draw_texture_rect_region(L.ground, area, Rect2(0, 0, w, h), tint)
	# the motif: one repeating texture shifted by whole screen pixels
	var off := motif_offset(th, t)
	var tile_px: Vector2i = L.tile_px
	draw_texture_rect_region(L.tile, area, Rect2(posmod(-off.x, tile_px.x), posmod(-off.y, tile_px.y), area.size.x, area.size.y), tint)
	var emitters: Array = th.emitters
	var pair_color: Color = L.pair_color
	for e in emitters.size():
		var em: Dictionary = emitters[e]
		var colors: PackedColorArray = L.colors[e]
		for i in int(L.counts[e]):
			var q := particle(L, e, i, t)
			if q.is_empty():
				continue
			var a: float = q[0] * k
			var x: int = q[3]
			var y: int = q[4]
			var rows: Array = Themes.SHAPES[q[2]]
			var col := Color(colors[q[1]], a)
			for r in rows.size():
				var row: String = rows[r]
				for c in row.length():
					var ch := row.unicode_at(c)
					if ch == 35: # "#"
						draw_rect(Rect2(x + c * PX, y + r * PX, PX, PX), col)
					elif ch == 43: # "+": a brighter core
						draw_rect(Rect2(x + c * PX, y + r * PX, PX, PX), Color(1, 1, 1, a))
			if em.has("pair"): # the tether: a second dot in the partner colour, joined by a dotted link
				var dy := roundi(2.0 * sin(t * 0.5 + float(q[5])))
				draw_rect(Rect2(x + 6 * PX, y + dy * PX, PX, PX), Color(pair_color, a))
				draw_rect(Rect2(x + 2 * PX, y + roundi(dy / 3.0) * PX, PX, PX), Color(PAIR_LINK, a * 0.45))
				draw_rect(Rect2(x + 4 * PX, y + roundi(dy * 2.0 / 3.0) * PX, PX, PX), Color(PAIR_LINK, a * 0.45))
	draw_texture_rect(L.veil, area, false, tint)


# ---- the scene as functions of time (public: check_backdrop.gd measures them) ---------------------------------------------------

## The motif's offset in whole screen pixels: the lattice glides one screen pixel at a time.
static func motif_offset(th: Dictionary, t: float) -> Vector2i:
	var s: Array = th.scroll
	return Vector2i(roundi(t * float(s[0]) * PX), roundi(t * float(s[1]) * PX))


static func _frac(v: float) -> float:
	return v - floorf(v)


static func _hash(i: float, k: float) -> float:
	return _frac(sin(i * 127.1 + k * 311.7) * 43758.5453)


## One particle: [alpha, colour index, shape, X, Y (screen pixels, the origin of its shape), seed], or [] when it is invisible.
static func particle(L: Dictionary, e: int, i: int, t: float) -> Array:
	var em: Dictionary = L.th.emitters[e]
	var span_x: float = L.w + 2 * MARGIN
	var span_y: float = L.h + 2 * MARGIN
	var s := float(e * 97 + i + 1)
	var vx: float = em.vx[0] + _hash(s, 1) * (em.vx[1] - em.vx[0])
	var vy: float = em.vy[0] + _hash(s, 2) * (em.vy[1] - em.vy[0])
	var sway := 0.0
	if float(em.sway[0]) != 0.0:
		sway = float(em.sway[0]) * sin(t * TAU * float(em.sway[1]) * (0.7 + _hash(s, 3) * 0.6) + s)
	var x := fposmod(_hash(s, 4) * span_x + t * vx + sway, span_x) - MARGIN
	var y_raw := fposmod(_hash(s, 5) * span_y + t * vy, span_y)
	var y := y_raw - MARGIN
	var cool: bool = em.get("cool", false)
	var life := 1.0 - y_raw / span_y if cool else 0.0 # 0 at the bottom edge, 1 at the top
	var a: float
	if em.has("blink"): # a glint: dark most of the time, a short flash
		var ph := _frac(t * float(em.blink) * (0.6 + _hash(s, 6) * 0.8) + _hash(s, 7))
		a = float(em.alpha[1]) * sin(ph / 0.18 * PI) if ph < 0.18 else float(em.alpha[0])
	else:
		a = float(em.alpha[0]) + (float(em.alpha[1]) - float(em.alpha[0])) * (0.5 + 0.5 * sin(t * (0.6 + _hash(s, 6)) + s))
	if cool:
		a *= 1.0 - life * life * life # embers die out as they climb
	if a < 0.03:
		return []
	var n: int = L.colors[e].size()
	var ci: int
	if cool:
		ci = mini(n - 1, floori(life * 1.15 * n))
	else:
		ci = floori(_hash(s, 8) * n)
	var shape: String = em.shape
	if shape == "leaf":
		shape = "leaf1" if _frac(t * float(em.flutter) * (0.6 + _hash(s, 9) * 0.8) + _hash(s, 10)) < 0.5 else "leaf2"
	return [a, ci, shape, roundi(x * PX), roundi(y * PX), s]


# ---- building a look for the current size ---------------------------------------------------------------------------------------

func _make_layer(id: String) -> Dictionary:
	var th := Themes.theme(id)
	var p: Dictionary = th.palette
	var w := maxi(8, ceili(size.x / PX))
	var h := maxi(8, ceili(size.y / PX))
	var deep := Color(p.deep)
	var mid := Color(p.mid)
	# ground: a five-step ramp from deep to mid, ordered-dithered at the band edges only. A row repeats every 4 columns, so the
	# texture is 4 wide and the draw repeats it.
	var steps := 5
	var ramp: Array[Color] = []
	for i in steps:
		ramp.append(deep.lerp(mid, float(i) / (steps - 1)))
	var gimg := Image.create_empty(4, h, false, Image.FORMAT_RGBA8)
	var glow: float = th.glow
	for y in h:
		var d := absf(float(y) / maxf(1.0, h - 1.0) - glow) / maxf(glow, 1.0 - glow)
		var v := (1.0 - d) * (1.0 - d) * (steps - 1)
		var base := floori(v)
		var f := clampf((v - base - 0.3) * 2.5, 0.0, 1.0)
		for x in 4:
			var up := 1 if f > (BAYER[(y & 3) * 4 + x] + 0.5) / 16.0 else 0
			gimg.set_pixel(x, y, ramp[mini(steps - 1, base + up)])
	# the motif tile: lines are the motif colour mixed into the mid tone, never full strength (text must win); each art pixel a block
	var tile_name: String = th.tile
	var ts := Themes.tile_size(tile_name)
	var line: Array = th.line
	var nm: float = th.node_mix
	var levels: Array[Color] = [Color(0, 0, 0, 0), mid.lerp(Color(p.motif), line[0]), mid.lerp(Color(p.motif), line[1]),
		mid.lerp(Color(p.node), nm), mid.lerp(Color(p.node2), nm)]
	var timg := Image.create_empty(ts.x * PX, ts.y * PX, false, Image.FORMAT_RGBA8)
	for ty in ts.y:
		for tx in ts.x:
			var lv := Themes.tile_at(tile_name, tx, ty)
			if lv > 0:
				timg.fill_rect(Rect2i(tx * PX, ty * PX, PX, PX), levels[lv])
	# the veil: the look's deepest colour (dark theme) or the light page's, its alpha by height
	var veil_colour: Color = deep if UiPrefs.is_dark() else UITheme.palette().bg
	var stops := VEIL_HIGH if UiPrefs.high_contrast() else (VEIL_DARK if UiPrefs.is_dark() else VEIL_LIGHT)
	var vimg := Image.create_empty(1, h, false, Image.FORMAT_RGBA8)
	for y in h:
		vimg.set_pixel(0, y, Color(veil_colour, veil_alpha(stops, float(y) / maxf(1.0, h - 1.0))))
	# the particle counts follow the square root of the area, so a phone keeps enough of them to read
	var density := 0.6 if minf(size.x, size.y) < 500.0 else 1.0
	var amount := density * clampf(sqrt(w * h / REF_AREA), 0.3, 2.0)
	var counts: Array[int] = []
	var colors: Array[PackedColorArray] = []
	for em in th.emitters:
		counts.append(maxi(1, roundi(float(em.n) * amount)))
		var pc := PackedColorArray()
		for c in em.colors:
			pc.append(Color(c))
		colors.append(pc)
	var pair := Color(p.node2)
	for em in th.emitters:
		if em.has("pair"):
			pair = Color(em.pair)
	return {"id": id, "th": th, "w": w, "h": h, "ground": ImageTexture.create_from_image(gimg), "tile": ImageTexture.create_from_image(timg),
		"tile_px": Vector2i(ts.x * PX, ts.y * PX), "veil": ImageTexture.create_from_image(vimg), "counts": counts, "colors": colors, "pair_color": pair}


## The veil's alpha at `y` (0 top .. 1 foot) between the two stops that hold it.
static func veil_alpha(stops: Array, y: float) -> float:
	for i in range(1, stops.size()):
		var a: Array = stops[i - 1]
		var b: Array = stops[i]
		if y <= float(b[0]):
			var span := float(b[0]) - float(a[0])
			return float(b[1]) if span <= 0.0 else lerpf(float(a[1]), float(b[1]), clampf((y - float(a[0])) / span, 0.0, 1.0))
	return float(stops[stops.size() - 1][1])
