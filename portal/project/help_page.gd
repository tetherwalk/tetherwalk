# SPDX-License-Identifier: GPL-3.0-or-later

## The Help page: everything the old tutorial slideshow said, as one scrolling page of short cards, opened from Settings >
## About ("Show the tutorial again") and from the options menu's Help. The text comes from tutorial.gd (build_screens), the same lines the
## setup assistant uses, so a control is never typed twice. A Back button closes it; Esc, B and the Android back button do the same.
extends Control

signal closed

const Lang := preload("res://lang.gd")
const UI := preload("res://ui.gd")
const Tutorial := preload("res://tutorial.gd")

const WIDTH := 720

var back_button: Button
var cards: Array = []


func setup(device_kinds: Array, key_map: Dictionary) -> void:
	name = "help_page"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var pg := UI.page(WIDTH + 40, 8)
	var scroll: Node = pg[0].get_child(0)
	pg[0].remove_child(scroll)
	var frame := VBoxContainer.new()
	frame.add_theme_constant_override("separation", 12)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	back_button = UI.button(Lang.t("Back"), back)
	back_button.name = "help_back"
	top.add_child(back_button)
	var title := UI.label(Lang.t("Help"), "HeadingLabel")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	top.add_child(title)
	frame.add_child(top)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.add_child(scroll)
	pg[0].add_child(frame)
	add_child(pg[0])
	for s: Dictionary in Tutorial.build_screens(device_kinds, key_map):
		var card := UI.card(s.title)
		card[0].name = "help_%s" % s.id
		for line in s.lines:
			card[1].add_child(UI.label(line))
		pg[1].add_child(card[0])
		cards.append(card[0])


func back() -> void:
	closed.emit()


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE and is_visible_in_tree():
		back()
		get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton and event.pressed and event.is_action("ui_cancel") and is_visible_in_tree():
		back()
		get_viewport().set_input_as_handled()
