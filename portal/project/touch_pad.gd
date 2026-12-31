# SPDX-License-Identifier: GPL-3.0-or-later

## On-screen GBA controls for touch screens, customizable: a D-pad or an analog stick
## (8 directions, dead zone, fixed or floating), A/B, L/R, Select/Start, in the pixel-art or a modern flat style, with opacity, colour,
## size and an optional vibration. Where each control sits is the player's (touch_prefs.gd, per orientation, as a fraction of the room
## inside the safe frame). There is no Menu key: the menu opens by a double tap on the game picture, a small handle that fades, the
## back button or Esc (main.gd). Multi-touch: each finger presses the key under it and slides between keys; one finger holds the
## direction control. main.gd ORs `mask` (mGBA's key mask) with the keyboard's.
extends Control

signal menu_requested
signal speed_pressed # the Speed pill was tapped: main.gd cycles the fast-forward factor
signal laid_out # the controls moved or resized (main.gd keeps the status line clear of them)

const UITheme := preload("res://ui_theme.gd")
const SafeFrame := preload("res://safe_frame.gd")
const GameLayout := preload("res://game_layout.gd")
const UIScale := preload("res://ui_scale.gd")
const TouchPrefs := preload("res://touch_prefs.gd")
const Lang := preload("res://lang.gd")

const SIZE := 64.0
const PILL_H := 52.0 # every key is at least 52 units on its short side (48 dp on the 420 dpi phone)
const WIDE := 104.0 # Select and Start: the 6 letters of "Select" at the 16-unit font are 96 units wide
const CORNER := 24.0 # L and R keep this far from the safe frame's corner: a phone's rounded corner is inside it
const ROW_GAP := 12.0
const DPAD_FLOOR := 120.0 # upright, on a very narrow screen: the D-pad does not shrink below this
const CROSS := 192.0 # the D-pad / stick area
const GROW := 8.0 # a key's touch area is this much wider than what is drawn
const HANDLE := Vector2(76, 28)
const HANDLE_MS := 4000 # how long the handle stays before it fades
const FADE_MS := 600
const DOUBLE_TAP_MS := 350
const DOUBLE_TAP_PX := 48.0
const HAPTIC_MS := 20 # the default of the haptic_ms preference (touch_prefs.gd)
const STATUS_SIDE := 96.0 # the status line starts this far from the safe frame's side: clear of the default L and R
# name, mGBA key bit
const KEYS := [["A", 1], ["B", 2], ["L", 512], ["R", 256], ["Select", 4], ["Start", 8], ["Speed", 0]] # Speed has no GBA bit: a tap cycles the fast-forward factor
const PILLS := ["L", "R", "Select", "Start", "Speed"]
# the D-pad's arms: mGBA bit, cell in the 3x3 grid, arrow rotation
const ARMS := [[64, Vector2i(1, 0), 0.0], [128, Vector2i(1, 2), PI], [32, Vector2i(0, 1), -PI / 2.0], [16, Vector2i(2, 1), PI / 2.0]]
const RIGHT := 16
const LEFT := 32
const UP := 64
const DOWN := 128

var prefs := TouchPrefs.new() # set before the pad enters the tree
var editing := false          # the layout editor shows the pad: nothing is pressed, the handle stays hidden
var mask := 0
var picture := Rect2():       # where the game picture is (main.gd): a double tap there opens the menu
	set(v):
		var moved := picture != v
		picture = v
		if moved and follow_picture and _layer != null:
			layout() # the default keys sit in the bands this leaves
var follow_picture := false   # the default layout is worked out from the picture's rectangle: bands beside it, keys under it (main.gd, the editor)
var covered := false:         # a panel is over the game: the controls let go and ignore touches
	set(v):
		var changed := covered != v
		covered = v
		if v:
			release_all()
		if changed and _layer != null:
			_tint_layer() # a panel is over the game: the keys step back
var buzzes := 0               # vibrations asked for since the start
var controls := {}            # name -> Control: "Dpad" and the six keys

var _layer: Control
var _defaults := {}           # name -> Rect2: where the default layout puts each control (follow_picture), refreshed by layout
var _cross: Control
var sign_rect := Rect2() # the sign that this screen is being seen (share_sign.gd): as card_rect
var card_rect := Rect2() # a card over the picture that takes its own taps (the watch card): a tap there opens no menu
var _handle: Label
var _handle_until := 0
var _keys := {}               # Label -> key bit
var _down := {}               # Label -> true while it is drawn pressed
var _look := {}               # [style, kind, pressed] -> StyleBox
var _touches := {}            # finger -> the Label under it, _cross for the direction finger, null for none
var _dpad_finger := -1
var _anchor := Vector2()      # the stick's centre while held (global)
var _base := Vector2()        # the same, in the cross's own coordinates
var _knob := Vector2()        # the thumb's offset from the centre, capped
var _dir := 0                 # mGBA direction bits held by the direction finger
var _last_tap_t := -100000
var _last_tap_pos := Vector2()


func _ready() -> void:
	# inside the tree, set_anchors_preset would keep the current (empty) rect: every control would pile up in the top-left corner
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer = Control.new() # the opacity and the colour apply to this layer, not to the handle
	_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_layer)
	for b in KEYS:
		var key := Label.new()
		key.name = b[0]
		key.text = b[0] if b[0] != "Speed" else "x1" # as show_speed says it: the other keys carry the console's own names, in every language
		key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		key.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		key.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_layer.add_child(key)
		_keys[key] = b[1]
		controls[b[0]] = key
	_cross = Control.new()
	_cross.name = "Dpad"
	_cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cross.draw.connect(_draw_cross)
	_layer.add_child(_cross)
	controls["Dpad"] = _cross
	_handle = Label.new()
	_handle.text = Lang.t("Menu")
	_handle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_handle.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_handle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.sized(_handle, 16)
	_handle.add_theme_color_override("font_color", UITheme.picture("ink", 0.9))
	var hb := StyleBoxFlat.new()
	hb.bg_color = UITheme.picture("shade", 0.42)
	hb.set_corner_radius_all(14)
	_handle.add_theme_stylebox_override("normal", hb)
	_handle.hide()
	add_child(_handle)
	resized.connect(layout)
	apply()
	wake()


func _process(_delta: float) -> void:
	tick(Time.get_ticks_msec())


# The keys' colour and opacity; dimmed to a quarter while a panel (the menu, Settings, Saves) covers the game, so a key never reads as
# part of the panel. main.gd also draws the panel after the pad.
const COVERED_FADE := 0.25
var _layer_color: Color = UITheme.picture("ink")


# The keys of a tablet held sideways float over the picture's sides, so they are drawn at this share of the player's opacity
# (the setting still applies on top of it)
const OVERLAP_ALPHA := 0.6

## The default keys float over the picture (game_layout.gd): a tablet sideways
func overlapping() -> bool:
	# the pad's own size (the layout editor's pad is not the whole window), else the window's
	return follow_picture and picture.size.x > 0.0 and GameLayout.overlaps(size if size.x > 0.0 and size.y > 0.0 else get_viewport_rect().size, true)


func _tint_layer() -> void:
	var a := _layer_color.a * (COVERED_FADE if covered and not editing else 1.0)
	if overlapping() and not editing:
		a *= OVERLAP_ALPHA
	var tinted := _layer_color
	tinted.a = a
	_layer.modulate = tinted


# ---- the look and the layout ---------------------------------------------------------------------------------------------------

## Reads the preferences again (the settings screen or the layout editor changed one)
func apply() -> void:
	var tint: Color = TouchPrefs.PALETTE.get(prefs.value("color"), UITheme.picture("ink"))
	var alpha: float = prefs.value("opacity") / 100.0
	_layer_color = tint
	_layer_color.a = maxf(alpha, 0.7) if editing else alpha
	_tint_layer()
	_look.clear()
	for key: Label in _keys:
		_restyle(key)
	layout()


## The Speed pill shows the factor now in use ("x1" when off)
func show_speed(factor: int) -> void:
	var key: Label = controls.get("Speed")
	if key != null:
		key.text = "x%d" % factor


func _restyle(key: Label) -> void:
	var modern: bool = prefs.value("style") == "modern"
	key.add_theme_stylebox_override("normal", _style(1 if String(key.name) in PILLS else 0, _down.has(key)))
	key.add_theme_color_override("font_color", UITheme.picture("ink") if modern else UITheme.picture("ink_dark"))
	key.add_theme_color_override("font_outline_color", UITheme.picture("shade", 0.55))
	key.add_theme_constant_override("outline_size", 3 if modern else 0)


# kind: 0 a round key, 1 a pill, 2 an arm of the D-pad (modern only: the pixel arms are round keys)
func _style(kind: int, pressed: bool) -> StyleBox:
	var id := [prefs.value("style"), kind, pressed]
	if not _look.has(id):
		if prefs.value("style") == "modern":
			var sb := StyleBoxFlat.new()
			sb.bg_color = UITheme.picture("ink", 0.55 if pressed else 0.22)
			sb.set_border_width_all(2)
			sb.border_color = UITheme.picture("ink", 0.65)
			sb.set_corner_radius_all(18 if kind == 1 else (12 if kind == 2 else 100))
			_look[id] = sb
		else:
			var sb := UITheme.pad_style(kind == 1, pressed)
			sb.set_content_margin_all(0) # the art's 9-slice margins would make a pill taller than it is drawn
			_look[id] = sb
	return _look[id]


static func base_size(control: String) -> Vector2:
	match control:
		"Dpad":
			return Vector2(CROSS, CROSS)
		"L", "R", "Speed":
			return Vector2(SIZE, PILL_H)
		"Select", "Start":
			return Vector2(WIDE, PILL_H)
	return Vector2(SIZE, SIZE)


## The rectangle a control with these fractions (0..1 of the room it has) takes inside the safe frame: always inside it
static func rect_in(x: float, y: float, size: Vector2, safe: Rect2) -> Rect2:
	var free := (safe.size - size).max(Vector2.ZERO)
	return Rect2(safe.position + Vector2(clampf(x, 0.0, 1.0), clampf(y, 0.0, 1.0)) * free, size)


## The inverse: the fractions of a control whose top-left corner is here (clamped: dragged outside the frame it stays at the edge)
static func frac_of(top_left: Vector2, size: Vector2, safe: Rect2) -> Vector2:
	var free := (safe.size - size).max(Vector2.ZERO)
	var d := top_left - safe.position
	return Vector2(clampf(d.x / free.x, 0.0, 1.0) if free.x > 0.0 else 0.0, clampf(d.y / free.y, 0.0, 1.0) if free.y > 0.0 else 0.0)


## The phone's safe area (notch, rounded corners, bars) plus the gutter, the same frame as every screen (safe_frame.gd)
func safe_rect() -> Rect2:
	var m := SafeFrame.current(get_viewport_rect().size)
	return Rect2(m[0], m[1], size.x - m[0] - m[2], size.y - m[1] - m[3])


## Where the room status line goes so it touches no control of the default layout. Following the picture: upright, the line under the
## picture (between it and the keys); sideways, along the picture's top under the menu handle. Else a band along the top under the
## handle and between the L and R keys (a custom layout may put a key under it: the keys are drawn over the text).
func status_rect() -> Rect2:
	var safe := safe_rect()
	if follow_picture and picture.size.x > 0.0:
		if TouchPrefs.orientation(size) == "portrait":
			return Rect2(safe.position.x, picture.end.y + 4.0, safe.size.x, 0.0)
		if overlapping(): # between the two strips of keys
			var strip := strip_width(safe, prefs.scale()) + 4.0
			return Rect2(safe.position.x + strip, safe.position.y + HANDLE.y + 8.0, safe.size.x - 2.0 * strip, 0.0)
		return Rect2(picture.position.x + 4.0, safe.position.y + HANDLE.y + 8.0, picture.size.x - 8.0, 0.0)
	return Rect2(safe.position.x + STATUS_SIDE, safe.position.y + HANDLE.y + 8.0, safe.size.x - 2.0 * STATUS_SIDE, 0.0)


## The Menu handle's place on screen, whether it is drawn now or faded out
func handle_rect() -> Rect2:
	return _handle.get_global_rect()


## The top of the keys, for the room between the picture and the keys (upright)
func keys_top() -> float:
	var top := size.y
	for n in controls:
		if (controls[n] as Control).visible:
			top = minf(top, (controls[n] as Control).position.y)
	return top


## Where each control is: {x, y, s} as touch_prefs.gd keeps it (fractions of the room inside the safe frame, size multiplier). What the
## player moved or resized comes from the preferences; the rest from the default layout (which follows the picture when asked to).
func place_of(control: String) -> Dictionary:
	var orient := TouchPrefs.orientation(size)
	if follow_picture and _defaults.has(control) and not (prefs.layouts.get(orient, {}).get(control) is Dictionary):
		var r: Rect2 = _defaults[control]
		var safe := safe_rect()
		var k: float = prefs.scale()
		var f := frac_of(r.position, r.size, safe)
		return {"x": f.x, "y": f.y, "s": r.size.x / (base_size(control).x * k)}
	return prefs.place(orient, control)


func layout() -> void:
	if _layer == null:
		return
	var safe := safe_rect()
	var orient := TouchPrefs.orientation(size)
	var k: float = prefs.scale()
	_defaults = default_rects(safe, picture, k, orient == "portrait", overlapping()) if follow_picture and picture.size.x > 0.0 else {}
	_tint_layer()
	for n in controls:
		var c: Control = controls[n]
		var p := place_of(n)
		var sz := base_size(n) * k * float(p.s)
		var r := rect_in(p.x, p.y, sz, safe)
		if c is Label: # the font first: a Label never gets smaller than its text needs at the font it has
			var fs := 32.0 if n in ["A", "B"] else 16.0
			UITheme.sized(c, maxi(roundi(fs * k * float(p.s)), roundi(float(UITheme.MIN_TEXT) * TouchPrefs.comp())))
		c.position = r.position
		c.size = r.size
	_cross.queue_redraw()
	_handle.position = Vector2(safe.position.x + (safe.size.x - HANDLE.x) / 2.0, safe.position.y)
	_handle.size = HANDLE
	laid_out.emit()


## The width of a strip of keys that floats over the picture: a tablet's D-pad area; on a short screen (a phone sideways) the D-pad's
## least width, so that the keys cover as little of the full-height picture as they can
static func strip_width(safe: Rect2, scale: float) -> float:
	var base := GameLayout.DPAD_MIN if safe.size.y < UIScale.SHORT_BELOW else CROSS
	return minf(base * scale, safe.size.x / 2.0)


## The default layout from the picture : name -> Rect2. scale is the player's "size of all the controls".
## Sideways: the bands beside the picture hold the controller; the D-pad fills the left band (no wider than it) above Select, L at the
## top, away from the corner; A and B side by side in the right band at the D-pad's height, R at the top, Start at the bottom. Upright:
## the keys keep the bottom: the D-pad at the left, A and B at the right, the shoulders above them and Select / Start between or above.
static func default_rects(safe: Rect2, pic: Rect2, scale: float, upright: bool, overlay := false) -> Dictionary:
	var out := {}
	var pill_h := PILL_H * scale
	var wide := Vector2(WIDE * scale, pill_h)
	var shoulder := Vector2(SIZE * scale, pill_h)
	if upright:
		var ab := SIZE * scale
		var d := clampf(minf(CROSS * scale, safe.size.x - 2.0 * ab - 16.0), DPAD_FLOOR, CROSS * scale)
		var dpad := Rect2(safe.position.x, safe.end.y - d, d, d)
		out["Dpad"] = dpad
		var cy := dpad.get_center().y
		out["A"] = Rect2(safe.end.x - ab, cy - ab * 0.9, ab, ab)
		out["B"] = Rect2(safe.end.x - 2.0 * ab - 8.0, cy - ab * 0.9 + ab * 0.6, ab, ab)
		var row := dpad.position.y - ROW_GAP - pill_h
		out["L"] = Rect2(safe.position.x, row, shoulder.x, pill_h)
		out["R"] = Rect2(safe.end.x - shoulder.x, row, shoulder.x, pill_h)
		var pair := wide.x * 2.0 + 8.0
		var between := safe.size.x - 2.0 * shoulder.x - 16.0
		var srow := row if between >= pair else row - ROW_GAP - pill_h # the words fit between the shoulders, else a row above
		var x0 := safe.get_center().x - pair / 2.0
		out["Select"] = Rect2(x0, srow, wide.x, pill_h)
		out["Start"] = Rect2(x0 + wide.x + 8.0, srow, wide.x, pill_h)
		# The speed pill beside Start when the row has room, in the free middle of the shoulder row when the words went up, else a row above
		if safe.size.x >= pair + 4.0 * shoulder.x + 32.0: # the pair is centred, so Speed (to its right) must clear R: 4 shoulders, not 3 (it touched R on a 360-wide phone)
			out["Speed"] = Rect2(x0 + pair + 8.0, srow, shoulder.x, pill_h)
		elif srow != row:
			out["Speed"] = Rect2(safe.get_center().x - shoulder.x / 2.0, row, shoulder.x, pill_h)
		else:
			out["Speed"] = Rect2(safe.get_center().x - shoulder.x / 2.0, row - ROW_GAP - pill_h, shoulder.x, pill_h)
		return out
	var gap := GameLayout.BAND_GAP
	var lb := Rect2(safe.position.x, safe.position.y, maxf(pic.position.x - gap - safe.position.x, 0.0), safe.size.y)
	var rb := Rect2(pic.end.x + gap, safe.position.y, maxf(safe.end.x - pic.end.x - gap, 0.0), safe.size.y)
	if overlay: # the strips lie over the picture's sides, as wide as the D-pad area (a phone: its least width)
		var strip := strip_width(safe, scale)
		lb = Rect2(safe.position.x, safe.position.y, strip, safe.size.y)
		rb = Rect2(safe.end.x - strip, safe.position.y, strip, safe.size.y)
	var d := minf(CROSS * scale, lb.size.x)
	var ab := minf(SIZE * scale, maxf((rb.size.x - 16.0) / 2.0, 0.0))
	var sh := Vector2(minf(shoulder.x, minf(lb.size.x, rb.size.x)), pill_h)
	var wd := Vector2(minf(wide.x, minf(lb.size.x, rb.size.x)), pill_h)
	var dy := maxf(safe.end.y - pill_h - ROW_GAP - d, safe.position.y + CORNER + pill_h + ROW_GAP)
	out["Dpad"] = Rect2(lb.position.x, dy, d, d)
	var cy := dy + d / 2.0
	out["A"] = Rect2(rb.end.x - ab, cy - ab * 0.9, ab, ab)
	out["B"] = Rect2(rb.end.x - 2.0 * ab - 8.0, cy - ab * 0.9 + ab * 0.6, ab, ab)
	out["L"] = Rect2(lb.position.x + minf(CORNER, lb.size.x - sh.x), safe.position.y + CORNER, sh.x, pill_h)
	out["R"] = Rect2(rb.end.x - sh.x - minf(CORNER, rb.size.x - sh.x), safe.position.y + CORNER, sh.x, pill_h)
	out["Select"] = Rect2(lb.end.x - wd.x, safe.end.y - pill_h, wd.x, pill_h)
	out["Start"] = Rect2(rb.position.x, safe.end.y - pill_h, wd.x, pill_h)
	# The speed pill under R (closer to R when A has come up high, on a short phone), else beside R
	var sx := rb.end.x - sh.x - minf(CORNER, rb.size.x - sh.x)
	var speed := Rect2(sx, safe.position.y + CORNER + pill_h + ROW_GAP, sh.x, pill_h)
	if speed.end.y + 8.0 > out["A"].position.y:
		speed.position.y = safe.position.y + CORNER + pill_h + 5.0
	if speed.end.y + 5.0 > out["A"].position.y: # still no room: beside R, as near as the picture allows
		var r: Rect2 = out["R"]
		speed = Rect2(r.position.x - sh.x - 6.0 if overlay else maxf(r.position.x - sh.x - 6.0, pic.end.x + 1.0), r.position.y, sh.x, pill_h) # over the picture's side when the keys float
	out["Speed"] = speed
	return out


## The control under this point ("" for none): the keys first, then the direction control
func control_at(p: Vector2) -> String:
	for k: Label in _keys:
		if k.get_global_rect().has_point(p):
			return String(k.name)
	return "Dpad" if _cross.get_global_rect().has_point(p) else ""


# ---- the menu handle -----------------------------------------------------------------------------------------------------------

## Shows the handle again for a few seconds (the "fades" mode)
func wake(now := -1) -> void:
	_handle_until = (Time.get_ticks_msec() if now < 0 else now) + HANDLE_MS


func tick(now: int) -> void:
	var a := 0.0
	if not editing:
		match prefs.value("menu_handle"):
			"always":
				a = 1.0
			"fades":
				a = clampf(1.0 - float(now - _handle_until) / FADE_MS, 0.0, 1.0)
	_handle.modulate.a = a
	_handle.visible = a > 0.0


func handle_shown() -> bool:
	return _handle.visible


# ---- touches -------------------------------------------------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or editing or covered:
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			press(event.index, event.position, Time.get_ticks_msec())
		else:
			lift(event.index)
	elif event is InputEventScreenDrag:
		drag(event.index, event.position)


func press(finger: int, p: Vector2, now: int) -> void:
	var key := _key_at(p)
	if key != null:
		_touches[finger] = key
	elif _dpad_finger < 0 and _in_dpad_area(p):
		_dpad_finger = finger
		_touches[finger] = _cross
		_anchor = p if (prefs.value("kind") == "stick" and prefs.value("floating")) else _cross.get_global_rect().get_center()
		_base = _anchor - _cross.get_global_rect().position
		_aim(p)
	else:
		_touches[finger] = null
		if _handle.visible and _handle.modulate.a > 0.3 and _handle.get_global_rect().has_point(p):
			menu_requested.emit()
		elif picture.has_point(p) and not card_rect.has_point(p) and not sign_rect.has_point(p):
			_tap(p, now)
	_recompute()


func drag(finger: int, p: Vector2) -> void:
	if not _touches.has(finger):
		return
	if _touches[finger] == _cross:
		_aim(p)
	else:
		_touches[finger] = _key_at(p) # sliding from key to key
	_recompute()


func lift(finger: int) -> void:
	if finger == _dpad_finger:
		_dpad_finger = -1
		_dir = 0
		_knob = Vector2.ZERO
		_cross.queue_redraw()
	_touches.erase(finger)
	_recompute()


func release_all() -> void:
	_touches.clear()
	_dpad_finger = -1
	_dir = 0
	_knob = Vector2.ZERO
	if _cross != null:
		_cross.queue_redraw()
		_recompute()


# A tap on the game picture (no control there): it brings the handle back, and a second one close by and soon after opens the menu
func _tap(p: Vector2, now: int) -> void:
	wake(now)
	if prefs.value("menu_double_tap") and now - _last_tap_t <= DOUBLE_TAP_MS and p.distance_to(_last_tap_pos) <= DOUBLE_TAP_PX:
		_last_tap_t = -100000 # a third tap starts over
		menu_requested.emit()
	else:
		_last_tap_t = now
		_last_tap_pos = p


## The 8 GBA directions of a thumb offset v (1.0 = the control's radius): nothing inside the dead zone, else the 45-degree sector the
## angle falls in (diagonals press two bits); without diagonals the longer axis wins. The D-pad and the stick share it.
static func dir_mask(v: Vector2, dead: float, diagonals := true) -> int:
	if v.length() < dead:
		return 0
	if not diagonals:
		if absf(v.x) >= absf(v.y):
			return RIGHT if v.x > 0.0 else LEFT
		return DOWN if v.y > 0.0 else UP
	var sector := int(roundf(fposmod(v.angle(), TAU) / (PI / 4.0))) % 8
	return [RIGHT, RIGHT | DOWN, DOWN, DOWN | LEFT, LEFT, LEFT | UP, UP, UP | RIGHT][sector]


func _aim(p: Vector2) -> void:
	var radius := _cross.size.x / 2.0
	var v := p - _anchor
	_dir = dir_mask(v / radius, prefs.value("deadzone") / 100.0, prefs.value("diagonals"))
	_knob = v.limit_length(radius * 0.55)
	_cross.queue_redraw()


func _in_dpad_area(p: Vector2) -> bool:
	var r := _cross.get_global_rect()
	if prefs.value("kind") == "stick" and prefs.value("floating"):
		return r.grow(r.size.x * 0.25).has_point(p) # the thumb may land a little outside the drawn rest position
	return r.grow(GROW).has_point(p)


func _key_at(p: Vector2) -> Label:
	for k: Label in _keys:
		if k.get_global_rect().grow(GROW).has_point(p):
			return k
	return null


func _recompute() -> void:
	var old := mask
	mask = _dir
	for k in _touches.values():
		if _keys.has(k):
			mask |= _keys[k]
	if prefs.value("haptic") and (mask & ~old) != 0:
		buzzes += 1
		if OS.has_feature("mobile"): # a desktop has nothing to vibrate (the call only warns there)
			Input.vibrate_handheld(int(prefs.value("haptic_ms")))
	for k: Label in _keys:
		var on: bool = _touches.values().has(k)
		if on != _down.has(k):
			if on:
				_down[k] = true
				if String(k.name) == "Speed":
					speed_pressed.emit()
			else:
				_down.erase(k)
			_restyle(k)


# ---- drawing the D-pad / stick -------------------------------------------------------------------------------------------------

func _draw_cross() -> void:
	var c := _cross
	var radius := c.size.x / 2.0
	var modern: bool = prefs.value("style") == "modern"
	if prefs.value("kind") == "stick":
		var centre := _base if _dpad_finger >= 0 else c.size / 2.0
		var r := radius * 0.45
		if modern:
			c.draw_circle(centre, radius, UITheme.picture("ink", 0.18))
			c.draw_arc(centre, radius, 0.0, TAU, 48, UITheme.picture("ink", 0.55), 2.0)
			c.draw_circle(centre + _knob, r, UITheme.picture("ink", 0.6 if _dir != 0 else 0.4))
		else:
			c.draw_style_box(_style(0, false), Rect2(centre - Vector2(radius, radius), Vector2(radius, radius) * 2.0))
			c.draw_style_box(_style(0, _dir != 0), Rect2(centre + _knob - Vector2(r, r), Vector2(r, r) * 2.0))
		return
	var cell := c.size / 3.0
	if modern:
		c.draw_style_box(_style(2, false), Rect2(cell, cell))
	for a in ARMS:
		var on: bool = (_dir & int(a[0])) != 0
		var at := Vector2(float(a[1].x) * cell.x, float(a[1].y) * cell.y)
		c.draw_style_box(_style(2 if modern else 0, on), Rect2(at, cell))
		var m := cell.x * 0.22
		var tri := PackedVector2Array([Vector2(0, -m), Vector2(-m, m * 0.7), Vector2(m, m * 0.7)])
		for i in 3:
			tri[i] = tri[i].rotated(float(a[2])) + at + cell / 2.0
		c.draw_colored_polygon(tri, UITheme.picture("ink", 0.9) if modern else UITheme.picture("ink_dark"))
