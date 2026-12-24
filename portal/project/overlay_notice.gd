# SPDX-License-Identifier: GPL-3.0-or-later

## A notice over the game ("Together story mode is on...", recovery messages): a box with a text. A tap on it dismisses it
## (`dismissed`), which is how a notice that "stays until dismissed" goes away (overlay_prefs.gd). Looks and place: main.gd.
## EVERY text of this box goes through NoticeFilter.clean: the setter below is the one sink, so no call
## site can put a raw line, a long text or the room code on the screen. the UI checks (tests/ui/) and portal/notice-sink.test.mjs keep it that way.
extends PanelContainer

const NoticeFilter := preload("res://notice_filter.gd")

signal dismissed

var label: Label
var text: String:
	get:
		return label.text
	set(v):
		label.text = NoticeFilter.clean(v)


func _init() -> void:
	label = Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.accessibility_live = AccessibilityServer.LIVE_POLITE
	add_child(label)
	mouse_filter = Control.MOUSE_FILTER_STOP
	hide()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		dismissed.emit()
		accept_event()
