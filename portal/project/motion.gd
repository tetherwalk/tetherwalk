# SPDX-License-Identifier: GPL-3.0-or-later

extends RefCounted

const UiPrefs := preload("res://ui_prefs.gd")

const PUSH_MS := 160
const DIALOG_MS := 120
const SHEET_MS := 160
const TOAST_MS := 120
const BAR_MS := 120
const MAX_MS := 200
const PUSH_SHIFT := 24.0
const DIALOG_FROM := 0.98


static func enabled() -> bool:
	return not UiPrefs.reduce_motion()


# A tween on the node with the portal's curve, or null when motion is off (the caller sets the end state itself)
static func _tween(n: Node) -> Tween:
	if not enabled() or n == null or not n.is_inside_tree():
		return null
	var tw := n.create_tween()
	tw.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.set_parallel(true)
	return tw


static func seconds(ms: int) -> float:
	return minf(float(ms), float(MAX_MS)) / 1000.0


## Fade from clear to opaque (the toast)
static func fade_in(n: CanvasItem, ms := TOAST_MS) -> void:
	var tw := _tween(n)
	if tw == null:
		n.modulate.a = 1.0
		return
	n.modulate.a = 0.0
	tw.tween_property(n, "modulate:a", 1.0, seconds(ms))


## A dialog's panel: fade and scale 0.98 to 1 about its centre. Call after the panel has its size (deferred from _ready).
static func dialog_in(panel: Control) -> void:
	var tw := _tween(panel)
	if tw == null:
		panel.modulate.a = 1.0
		panel.scale = Vector2.ONE
		return
	panel.pivot_offset = panel.size / 2.0
	panel.modulate.a = 0.0
	panel.scale = Vector2(DIALOG_FROM, DIALOG_FROM)
	tw.tween_property(panel, "modulate:a", 1.0, seconds(DIALOG_MS))
	tw.tween_property(panel, "scale", Vector2.ONE, seconds(DIALOG_MS))


## A node that slides in from `shift` away from where it sits, fading in (the screen push: shift (24, 0); the sheet: (0, height))
static func slide_in(n: Control, shift: Vector2, ms := PUSH_MS, fade := true) -> void:
	var tw := _tween(n)
	if tw == null:
		n.modulate.a = 1.0
		return
	var home := n.position
	n.position = home + shift
	tw.tween_property(n, "position", home, seconds(ms))
	if fade:
		n.modulate.a = 0.0
		tw.tween_property(n, "modulate:a", 1.0, seconds(ms))


static func push_in(screen: Control) -> void:
	slide_in(screen, Vector2(PUSH_SHIFT, 0.0), PUSH_MS)


## A bottom sheet's frame slides up from below the window
static func sheet_in(frame: Control, height: float) -> void:
	slide_in(frame, Vector2(0.0, minf(height, 400.0)), SHEET_MS, false)


## Any property to a value in ms (the rail's selection bar sliding to the selected row); straight to the value when motion is off
static func to(n: Node, property: String, value: Variant, ms := BAR_MS) -> void:
	var tw := _tween(n)
	if tw == null:
		n.set_indexed(NodePath(property), value)
		return
	tw.tween_property(n, property, value, seconds(ms))
