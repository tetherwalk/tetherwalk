# SPDX-License-Identifier: GPL-3.0-or-later

## The app's keyboard for a game pad: a handheld or a PC on a TV has no system keyboard a pad can type on. gamepad.gd opens it when the
## pad's "yes" is pressed on a text field. It writes into the field as keys do (text_changed, and text_submitted on Done), so no screen
## knows about it. B closes it, Start is Done; the arrows wrap around and never leave it.
extends Control

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const Lang := preload("res://lang.gd")

const GROUP := "pad_keyboard" # choice_dialog.gd lets the focus come here from its field
const COLUMNS := 10
const ROWS := ["1234567890", "qwertyuiop", "asdfghjkl.", "zxcvbnm-:_"]
const LAYER_Z := 100

var field: Control # the LineEdit or TextEdit being written
var shift := false
var _preview: Label
var _letters: Array[Button] = []
var _grid: Array = [] # rows of buttons, top to bottom


static func is_field(c: Control) -> bool:
	return (c is LineEdit and (c as LineEdit).editable) or (c is TextEdit and (c as TextEdit).editable)


## Opens it over the window `for_field` is in. It is the last child there, so it hears the pad before the screens do.
static func open(for_field: Control) -> Control:
	var k: Control = load("res://pad_keyboard.gd").new()
	k.field = for_field
	for_field.get_tree().root.add_child(k)
	return k


func _ready() -> void:
	add_to_group(GROUP)
	z_index = LAYER_Z
	theme = UITheme.build()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT) # already in the tree: the anchors alone would keep the size of now, 0 x 0
	var scrim := ColorRect.new()
	scrim.color = UITheme.scrim()
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(scrim)
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 4)
	panel.add_child(column)
	_preview = UI.label("", "HeadingLabel")
	_preview.name = "kb_text"
	_preview.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_preview)
	# a code is capitals: an empty field starts there
	shift = _text() == ""
	for chars in ROWS:
		var row: Array = []
		for ch in chars:
			var b := _key(ch, Callable())
			b.pressed.connect(func(): _type(b.text))
			if ch.to_upper() != ch:
				_letters.append(b)
			row.append(b)
		_row(column, row)
	var last: Array = [_key(Lang.t("Shift"), _turn_shift), _key(Lang.t("Space"), _type.bind(" ")), _key(Lang.t("Erase"), _erase),
		_key(Lang.t("Done"), done)]
	for i in last.size():
		last[i].name = ["kb_shift", "kb_space", "kb_erase", "kb_done"][i]
	for b: Button in last:
		b.clip_text = false # the words keep their room ("Leerzeichen", "Umschalt"); the four still share the row's rest
	_row(column, last)
	_wrap_focus()
	_case()
	_show_text()
	field.tree_exiting.connect(close)
	(_grid[1][0] as Button).grab_focus.call_deferred()


func _key(text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.clip_text = true
	b.custom_minimum_size = Vector2(0, UITheme.MIN_BUTTON)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for state in ["normal", "hover", "pressed", "hover_pressed"]: # ten keys in a row must fit a phone held upright (360 units)
		var box: StyleBox = theme.get_stylebox(state, "Button").duplicate()
		box.content_margin_left = 2.0
		box.content_margin_right = 2.0
		b.add_theme_stylebox_override(state, box)
	if on_press.is_valid():
		b.pressed.connect(on_press)
	return b


func _row(column: VBoxContainer, buttons: Array) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	for b in buttons:
		row.add_child(b)
	column.add_child(row)
	_grid.append(buttons)


# Each arrow leads to a key of this keyboard, around the edges: the focus never leaves
func _wrap_focus() -> void:
	for y in _grid.size():
		var row: Array = _grid[y]
		for x in row.size():
			var b: Button = row[x]
			var at := (x + 0.5) / row.size() # the same place across a row of another length
			var up: Array = _grid[posmod(y - 1, _grid.size())]
			var down: Array = _grid[posmod(y + 1, _grid.size())]
			b.focus_neighbor_left = b.get_path_to(row[posmod(x - 1, row.size())])
			b.focus_neighbor_right = b.get_path_to(row[posmod(x + 1, row.size())])
			b.focus_neighbor_top = b.get_path_to(up[int(at * up.size())])
			b.focus_neighbor_bottom = b.get_path_to(down[int(at * down.size())])
			b.focus_next = b.focus_neighbor_right
			b.focus_previous = b.focus_neighbor_left


func _text() -> String:
	return field.get("text")


func _turn_shift() -> void:
	shift = not shift
	_case()


func _case() -> void:
	for b in _letters:
		b.text = b.text.to_upper() if shift else b.text.to_lower()


func _type(ch: String) -> void:
	var limit: int = field.max_length if field is LineEdit else 0
	if limit > 0 and _text().length() >= limit:
		return
	_write(_text() + ch)


func _erase() -> void:
	_write(_text().left(-1))


func _write(text: String) -> void:
	field.set("text", text)
	if field is LineEdit:
		(field as LineEdit).caret_column = text.length()
		(field as LineEdit).text_changed.emit(text) # the screen may rewrite it (a code keeps only letters and digits)
	else:
		(field as TextEdit).text_changed.emit()
	_show_text()


func _show_text() -> void:
	if not is_instance_valid(field):
		return
	var t := _text()
	if field is LineEdit and (field as LineEdit).secret:
		t = "*".repeat(t.length())
	_preview.text = t.right(40) + "_"


func done() -> void:
	var f := field
	close()
	if f is LineEdit:
		(f as LineEdit).text_submitted.emit((f as LineEdit).text)


func close() -> void:
	if is_queued_for_deletion():
		return
	remove_from_group(GROUP)
	hide()
	queue_free()
	if is_instance_valid(field) and field.is_inside_tree() and field.is_visible_in_tree() and not field.is_queued_for_deletion():
		field.grab_focus()


func _process(_delta: float) -> void:
	if not is_instance_valid(field) or not field.is_visible_in_tree():
		close() # the screen moved on by itself (a whole code starts the search)


func _input(event: InputEvent) -> void:
	if not visible:
		return
	var start: bool = event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_START
	if start:
		done()
	elif event.is_action_pressed("ui_cancel"):
		close()
	else:
		return
	get_viewport().set_input_as_handled()
