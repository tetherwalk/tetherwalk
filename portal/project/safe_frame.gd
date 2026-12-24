# SPDX-License-Identifier: GPL-3.0-or-later

## Full-screen frame that keeps its content out of the notch, the rounded corners and the system bars of a phone
## (DisplayServer.get_display_safe_area), plus a gutter everywhere. On a desktop only the gutter applies.
extends MarginContainer

const GUTTER := 16


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_window().size_changed.connect(_update)
	_update()


var override: Array = [] # [left, top, right, bottom] in place of the device's (the checks: a phone's cutout on a PC)

# The same, for every screen at once: while it holds four numbers, `current` answers with them instead of the device's cut-outs. A
# check sets it to simulate a phone's cutout on a PC (the screenshot tool cannot); nothing in the app ever does.
static var probe: Array = []


# Out of the tree there is no view to measure; the window may have changed meanwhile, so it is measured again on the way back
func _notification(what: int) -> void:
	if what == NOTIFICATION_ENTER_TREE and is_node_ready():
		_update()


func _update() -> void:
	if not is_inside_tree():
		return
	var m := override if override.size() == 4 else current(get_viewport_rect().size)
	add_theme_constant_override("margin_left", m[0])
	add_theme_constant_override("margin_top", m[1])
	add_theme_constant_override("margin_right", m[2])
	add_theme_constant_override("margin_bottom", m[3])


## The margins of the device now for a view of this size: what every overlay, key and panel of the game keeps inside
static func current(view: Vector2) -> Array:
	if probe.size() == 4:
		return probe.duplicate()
	return margins(DisplayServer.get_display_safe_area(), DisplayServer.screen_get_size(), Vector2(DisplayServer.window_get_size()), view, OS.has_feature("mobile"))


## The room those margins leave, as a rectangle of the view
static func rect(view: Vector2) -> Rect2:
	var m := current(view)
	return Rect2(m[0], m[1], view.x - m[0] - m[2], view.y - m[1] - m[3])


## Margins [left, top, right, bottom] in the UI's own units. safe and screen are in screen pixels, window is the window's size in
## pixels and view the UI's size: the ratio converts. Nothing is taken off a desktop window (safe area = the screen, not the window)
## and no side loses more than a quarter of the view.
static func margins(safe: Rect2i, screen: Vector2i, window: Vector2, view: Vector2, mobile: bool) -> Array:
	var out := [GUTTER, GUTTER, GUTTER, GUTTER]
	if not mobile or safe.size.x <= 0 or safe.size.y <= 0 or window.x <= 0 or window.y <= 0 or view.x <= 0:
		return out
	var kx := view.x / window.x
	var ky := view.y / window.y
	var cut := [safe.position.x, safe.position.y, screen.x - safe.end.x, screen.y - safe.end.y]
	var cap := [view.x * 0.25, view.y * 0.25, view.x * 0.25, view.y * 0.25]
	for i in 4:
		out[i] += int(minf(maxf(cut[i], 0) * (kx if i % 2 == 0 else ky), cap[i]))
	return out
