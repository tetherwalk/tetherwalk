# SPDX-License-Identifier: GPL-3.0-or-later

extends Control

signal closed

const Lang := preload("res://lang.gd")
const UI := preload("res://ui.gd")
const UIScale := preload("res://ui_scale.gd")
const UITheme := preload("res://ui_theme.gd")
const Gamepad := preload("res://gamepad.gd")
const VoicePrefs := preload("res://voice_prefs.gd")
const Seats := preload("res://seats.gd")

const WIDTH := 720
const SCROLL_STEP := 96

var back_button: Button
var rows: Array = [] # [section id, what it does, the key or button] as shown (the checks read it)
var _box: VBoxContainer
var _scroll: ScrollContainer
var _card: VBoxContainer
var _section := ""


func setup(pad: Gamepad, touch: RefCounted, talk_key: bool) -> void:
	name = "shortcuts_page"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new() # it opens over the lobby, Settings or a game, all still drawn behind it
	bg.name = "ground"
	UITheme.ground(bg, 1.0)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var pg := UI.page(WIDTH + 40, 8)
	var scroll: Node = pg[0].get_child(0)
	pg[0].remove_child(scroll)
	var frame := VBoxContainer.new()
	frame.add_theme_constant_override("separation", 12)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	back_button = UI.button(Lang.t("Back"), back)
	back_button.name = "shortcuts_back"
	top.add_child(back_button)
	var title := UI.label(Lang.t("Keys and buttons"), "HeadingLabel")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	top.add_child(title)
	frame.add_child(top)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.add_child(scroll)
	pg[0].add_child(frame)
	add_child(pg[0])
	_box = pg[1]
	_scroll = scroll
	var handheld := UIScale.is_handheld()
	if handheld:
		_touch(touch)
	else:
		_keyboard(pad, talk_key)
	if not handheld or pad.present():
		_controller(pad)


func _keyboard(pad: Gamepad, talk_key: bool) -> void:
	_open("keyboard", Lang.t("Keyboard"))
	for k in Gamepad.GBA:
		_row(_button_name(k), Gamepad.key_label(pad.key_code(k)))
	_row(Lang.t("Speed"), Gamepad.key_label(pad.speed_keycode()))
	_row(Gamepad.action_name(Gamepad.HOLD), Gamepad.key_label(pad.hold_keycode()) if pad.hold_key != "" else Lang.t("Not assigned"))
	for i in Gamepad.SIGNAL_ACTIONS.size():
		_row(Gamepad.action_name(Gamepad.SIGNAL_ACTIONS[i]), Gamepad.key_label(pad.signal_keycode(i)) if pad.signal_keys[i] != "" else Lang.t("Not assigned"))
	_row(Lang.t("Menu in a game, one step back elsewhere"), "Esc")
	_row(Lang.t("Move in the menus"), Lang.t("Arrows, Tab, Shift+Tab"))
	_row(Lang.t("Choose"), Lang.t("Enter or Space"))
	if pad.is_free_key(KEY_F1):
		_row(Lang.t("This list"), "F1")
	if pad.is_free_key(KEY_F11) and DisplayServer.get_name() != "Android" and not OS.has_feature("web"):
		_row(Lang.t("Full screen"), "F11")
	if pad.is_free_key(KEY_F12):
		_row(Lang.t("Save a picture (in a game)"), "F12")
		_row(Lang.t("Save a clip of the last seconds (in a game)"), "Shift+F12")
	if talk_key:
		_row(Lang.t("Hold to talk"), Gamepad.key_label(VoicePrefs.PTT_KEY))
	if Seats.supported():
		_row(Lang.t("Two players in one window: its controls"), "F9")


func _controller(pad: Gamepad) -> void:
	_open("controller", Lang.t("Controller"))
	if not pad.present():
		_card.add_child(UI.label(Lang.t("No controller connected: these are the buttons one starts with."), "DimLabel"))
	var map: Dictionary = pad.bindings_for(pad.active_guid())
	var family: String = pad.active_family()
	var text := func(k: String) -> String: return Gamepad.token_text(map[k], family)
	for k in Gamepad.ACTIONS:
		_row(Gamepad.action_name(k) if k in Gamepad.SIGNAL_ACTIONS else _button_name(k), text.call(k))
	_row(Lang.t("Move (always)"), Lang.t("Left stick"))
	_row(Lang.t("Menu"), Lang.t("Hold %s + %s for %s s") % [text.call("Select"), text.call("Start"), String.num(float(pad.values.menu_hold_s), 1)])
	_row(Lang.t("Choose"), text.call("A"))
	_row(Lang.t("Go back"), text.call("B"))
	_row(Lang.t("Previous or next settings page"), "%s / %s" % [Gamepad.token_text("b:9", family), Gamepad.token_text("b:10", family)])


func _touch(touch: RefCounted) -> void:
	_open("touch", Lang.t("Touch"))
	var ways := 0
	if touch.values.menu_double_tap == true:
		_row(Lang.t("Menu"), Lang.t("Double tap on the game picture"))
		ways += 1
	if touch.values.menu_handle != "off":
		_row(Lang.t("Menu"), Lang.t("The Menu handle at the top"))
		ways += 1
	if touch.back_opens_menu():
		_row(Lang.t("Menu"), Lang.t("Android back button or gesture"))
		ways += 1
	_row(Lang.t("One step back"), Lang.t("Android back button or gesture"))


# The GBA's own button names stay; the directions, Speed and Menu are words (written out for portal/lang.mjs to find)
static func _button_name(k: String) -> String:
	match k:
		"Up": return Lang.t("Up")
		"Down": return Lang.t("Down")
		"Left": return Lang.t("Left")
		"Right": return Lang.t("Right")
		"Speed": return Lang.t("Speed")
		"HoldSpeed": return Lang.t("Fast-forward (hold)")
		"Menu": return Lang.t("Menu")
	return k


func _open(section: String, title: String) -> void:
	_section = section
	var card := UI.card(title)
	card[0].name = "shortcuts_%s" % section
	_card = card[1]
	_box.add_child(card[0])


func _row(what: String, key: String) -> void:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 12)
	var left := UI.label(what)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(left)
	var right := UI.label(key, "DimLabel")
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	line.add_child(right)
	_card.add_child(line)
	rows.append([_section, what, key])


func back() -> void:
	closed.emit()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not event.is_pressed() or (event.is_echo() and not event.is_action("ui_up") and not event.is_action("ui_down")):
		return
	var key: int = event.keycode if event is InputEventKey else KEY_NONE
	if key == KEY_ESCAPE or key == KEY_F1 or (event is InputEventJoypadButton and event.is_action("ui_cancel")):
		back()
		get_viewport().set_input_as_handled()
		return
	# Back is the only control: the arrows and Tab scroll the list and never leave for the screen underneath
	for action in ["ui_up", "ui_down", "ui_left", "ui_right", "ui_focus_next", "ui_focus_prev"]:
		if event.is_action_pressed(action, true):
			_scroll.scroll_vertical += SCROLL_STEP * (1 if action == "ui_down" else (-1 if action == "ui_up" else 0))
			get_viewport().set_input_as_handled()
			return
