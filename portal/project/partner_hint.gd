# SPDX-License-Identifier: GPL-3.0-or-later

## The partner indicator: a small pill, "Player 2 · Route 103" and an arrow towards the partner. The client
## works out when it shows, the direction and the zone (the status line's `hint`, from the player's own ROM); the player's preferences
## (partner_prefs.gd) can leave out the arrow or the zone, and the overlay preferences (overlay_prefs.gd) give it its look, place and
## timing (main.gd). Drawn over the game, never into it.
extends PanelContainer

const OverlayPrefs := preload("res://overlay_prefs.gd")
const OverlayStyle := preload("res://overlay_style.gd")
const NoticeFilter := preload("res://notice_filter.gd")
const UITheme := preload("res://ui_theme.gd")


# The arrow: one of 16 directions, 0 = up and clockwise (22.5 degrees each)
class Arrow extends Control:
	var dir := -1
	var tint: Color = UITheme.picture("ink")

	func _draw() -> void:
		if dir < 0:
			return
		var r := minf(size.x, size.y) / 2.0
		var pts := PackedVector2Array([Vector2(0, -r), Vector2(r * 0.75, r * 0.8), Vector2(0, r * 0.35), Vector2(-r * 0.75, r * 0.8)])
		for i in pts.size():
			pts[i] = size / 2.0 + pts[i].rotated(dir * PI / 8.0)
		draw_colored_polygon(pts, tint)


var label: Label
var arrow: Arrow


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label = Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(label)
	arrow = Arrow.new()
	arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(arrow)
	add_child(row)
	apply(OverlayPrefs.new())
	hide()


## The look of the player's overlay preferences: the frame, the text, the arrow's colour and size
func apply(p: OverlayPrefs) -> void:
	OverlayStyle.skin_panel(self, p, 4.0)
	OverlayStyle.skin_label(label, p)
	arrow.custom_minimum_size = Vector2(14, 14) * p.factor()
	arrow.tint = OverlayStyle.text_color(p)
	arrow.queue_redraw()
	reset_size()


## hint: the status line's {who, zone, dir} (dir missing = no direction), or null when it does not show. Both the arrow and the zone
## turned off: nothing to show.
func show_hint(hint: Variant, with_arrow: bool, with_zone: bool) -> void:
	var dir: int = int(hint.get("dir", -1)) if hint is Dictionary and with_arrow else -1
	var zone: String = str(hint.get("zone", "")) if hint is Dictionary and with_zone else ""
	visible = hint is Dictionary and (with_arrow or with_zone)
	if not visible:
		return
	var text := str(hint.get("who", ""))
	if zone != "":
		text += " · " + zone
	text = NoticeFilter.clean(text) # the partner's name and zone come over the network: only a short sentence is drawn, never a raw value
	if label.text != text:
		label.text = text
	arrow.visible = dir >= 0
	if arrow.dir != dir:
		arrow.dir = dir
		arrow.queue_redraw()
	reset_size()


## The partner's line on one line, or wrapped when it is wider than `room` (a phone held upright: 360-430 units across)
func fit_to(room: float) -> void:
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.custom_minimum_size.x = 0.0
	reset_size()
	var over := size.x - room
	if over > 0.0:
		var one_line := label.get_minimum_size().x
		label.autowrap_mode = TextServer.AUTOWRAP_WORD
		label.custom_minimum_size.x = maxf(one_line - over, 40.0)
