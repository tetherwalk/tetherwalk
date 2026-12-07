# SPDX-License-Identifier: GPL-3.0-or-later

## The drop-down list of an OptionButton on a touch screen. Godot's own PopupMenu cannot be scrolled with a finger: touching
## an option highlights it and lifting the finger picks it, even after the finger slid. So on a touch the OptionButton does not open
## its popup: it opens this sheet, a dialog like choice_dialog.gd (scrim, panel in the safe frame) whose options are buttons in a
## ScrollContainer with UI.touch_scroll. That gives the same rule as every other list of the portal: a finger that moves more than
## TouchScroll.DEADZONE scrolls the list and picks nothing, a tap picks. A tap on the scrim, the Cancel button, Esc, B and Android's
## back close it without picking.
## Entry: UI.scroll_popup(opt) (every OptionButton of the portal calls it) connects `on_input`. A mouse, a keyboard and a game pad
## still open the real popup: only the mouse events a touch makes (device DEVICE_ID_EMULATION) are taken here.
extends Control

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const SafeFrame := preload("res://safe_frame.gd")
const Lang := preload("res://lang.gd")
const TouchScroll := preload("res://touch_scroll.gd")
const UIScale := preload("res://ui_scale.gd")
const Motion := preload("res://motion.gd")
const Seats := preload("res://seats.gd")

const MAX_WIDTH := 560.0
const MIN_WIDTH := 280.0

static var _sheets := {} # window id -> the sheet showing in that window (one per window: a seat's nested window has its own)

var opt: OptionButton
var panel: PanelContainer
var scroll: ScrollContainer
var items: Array = [] # [option index, Button] per entry
var cancel_button: Button
var _done := false
var _dock: VBoxContainer
var _handle: Panel
var _sheet := false
var _seat := Seats.cur() # The seat that opened it: the deferred entrance reads that seat's reduce_motion


## Entry, once per OptionButton (UI.scroll_popup): a tap on it opens the sheet instead of the popup. The press that a touch makes (the
## mouse event with device DEVICE_ID_EMULATION) is taken in _input, before any control sees it, so the button never opens its popup (a
## gui_input handler cannot stop BaseButton from opening it). A finger that goes up again within TouchScroll.DEADZONE of where it came
## down, still over the button, is a tap and opens the sheet. A finger that slid further is a drag (of the page behind, which
## TouchScroll scrolls) and opens nothing. A mouse, a keyboard and a game pad never come through here: they open the popup as before.
static func attach(button: OptionButton) -> void:
	var w := TapWatch.new()
	w.name = "TapWatch"
	w.button = button
	button.add_child(w)


class TapWatch extends Node:
	var button: OptionButton
	var armed := false
	var lift_pending := false # the mouse lift opened the sheet: the touch lift that follows it is taken too
	var start := Vector2.ZERO

	# The press is on this button and on nothing over it: it is visible, enabled, inside every clipping parent and no dialog or sheet shows
	func _hit(p: Vector2) -> bool:
		if not is_instance_valid(button) or not button.is_visible_in_tree() or button.disabled or button.item_count == 0:
			return false
		if load("res://option_sheet.gd").current(button) != null or load("res://choice_dialog.gd").current(button) != null:
			return false
		if not Rect2(Vector2.ZERO, button.size).has_point(button.get_global_transform_with_canvas().affine_inverse() * p):
			return false
		var n := button.get_parent()
		while n is Control:
			if (n as Control).clip_contents and not (n as Control).get_global_rect().has_point(p):
				return false
			n = n.get_parent()
		return true

	func _input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.device == InputEvent.DEVICE_ID_EMULATION:
			if event.pressed:
				lift_pending = false
				_press(event.position)
			elif armed:
				_lift(event.position, false)
				lift_pending = true # the touch lift of this same tap comes after the mouse one: not for the sheet that has just opened
		elif event is InputEventScreenTouch and event.index == 0:
			if event.pressed:
				_press(event.position)
			elif armed:
				_lift(event.position, event.canceled)
			elif lift_pending:
				lift_pending = false
				get_viewport().set_input_as_handled()
		elif armed and event is InputEventScreenDrag and event.index == 0:
			if event.position.distance_to(start) >= TouchScroll.DEADZONE:
				armed = false

	func _press(p: Vector2) -> void:
		armed = false
		if _hit(p):
			start = p
			armed = true
			get_viewport().set_input_as_handled()

	func _lift(p: Vector2, canceled: bool) -> void:
		armed = false
		if not canceled and p.distance_to(start) < TouchScroll.DEADZONE and _hit(p):
			load("res://option_sheet.gd").open(button)
		get_viewport().set_input_as_handled()


static func _key(node: Node) -> int:
	var w: Node = node if node is Window else node.get_window()
	return w.get_instance_id() if w != null else 0


static func _showing(key: int) -> Control:
	var c: Variant = _sheets.get(key)
	return c if is_instance_valid(c) and (c as Node).is_inside_tree() else null


static func open(button: OptionButton) -> Control:
	var key := _key(button)
	if is_instance_valid(_sheets.get(key)):
		return _sheets[key]
	var s: Control = load("res://option_sheet.gd").new()
	s.opt = button
	s.set_meta("host_key", key)
	_sheets[key] = s
	button.get_viewport().add_child(s)
	return s


## Back, Esc, B or Android's back button: closes the sheet showing (in `window`, else the first). True when there was one.
static func back(window: Node = null) -> bool:
	var c := current(window)
	if c == null:
		return false
	c.call("close")
	return true


static func current(window: Node = null) -> Control:
	if window != null:
		return _showing(_key(window))
	for k in _sheets:
		var c := _showing(k)
		if c != null:
			return c
	return null


func _ready() -> void:
	name = "option_sheet"
	add_to_group("touch_modal") # the lists behind it do not scroll under a finger
	theme = UITheme.build()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	var scrim := ColorRect.new()
	scrim.name = "scrim"
	UITheme.bind(scrim, func(n: ColorRect): n.color = UITheme.scrim())
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	scrim.gui_input.connect(_scrim_input)
	add_child(scrim)
	var frame := SafeFrame.new()
	frame.name = "frame"
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(frame)
	_dock = VBoxContainer.new() # centres the panel; a compact view docks it to the bottom edge as a sheet
	_dock.name = "dock"
	_dock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dock.alignment = BoxContainer.ALIGNMENT_CENTER
	frame.add_child(_dock)
	panel = PanelContainer.new()
	panel.name = "panel"
	panel.theme_type_variation = "DialogPanel"
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_dock.add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	panel.add_child(col)
	_handle = Panel.new()
	_handle.name = "handle"
	_handle.theme_type_variation = "SheetHandle"
	_handle.custom_minimum_size = Vector2(40, 4)
	_handle.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_handle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_handle.visible = false
	col.add_child(_handle)
	scroll = ScrollContainer.new()
	scroll.name = "scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(scroll)
	var list := VBoxContainer.new()
	list.name = "list"
	list.add_theme_constant_override("separation", 8)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	var pm := opt.get_popup()
	for i in opt.item_count:
		if pm.is_item_separator(i):
			list.add_child(HSeparator.new())
			continue
		var b := UI.button(opt.get_item_text(i), _pick.bind(i), "primary" if i == opt.selected else "")
		b.name = "item_%d" % i
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.disabled = opt.is_item_disabled(i)
		var icon := opt.get_item_icon(i)
		if icon != null:
			b.icon = icon
		list.add_child(b)
		items.append([i, b])
	UI.touch_scroll(scroll)
	cancel_button = UI.button(Lang.t("Cancel"), close)
	cancel_button.name = "cancel"
	cancel_button.custom_minimum_size.y = UITheme.MIN_BUTTON
	col.add_child(cancel_button)
	get_viewport().size_changed.connect(_fit)
	list.minimum_size_changed.connect(_fit)
	opt.tree_exiting.connect(_owner_left)
	_fit()
	_focus_start.call_deferred()
	_animate_in.call_deferred()


# Opening: a compact sheet slides up (160 ms), a dialog fades and scales in (120 ms); neither runs with reduce_motion on (motion.gd)
func _animate_in() -> void:
	if panel == null or not is_inside_tree():
		return
	var keep := Seats.current
	Seats.current = _seat
	if _sheet:
		Motion.sheet_in(_dock, panel.size.y)
	else:
		Motion.dialog_in(panel)
	Seats.current = keep


# The panel is as wide as the button it replaces (at least 280 units, at most 560), the list takes the height that is left inside the
# safe frame and scrolls when it is taller.
func _fit() -> void:
	if panel == null or not is_inside_tree() or not is_instance_valid(opt):
		return
	var view := get_viewport_rect().size
	var m := SafeFrame.current(view)
	var avail_w := view.x - float(m[0]) - float(m[2])
	var avail_h := view.y - float(m[1]) - float(m[3])
	_sheet = UIScale.size_class(view).width == UIScale.COMPACT
	panel.theme_type_variation = "SheetPanel" if _sheet else "DialogPanel"
	_handle.visible = _sheet
	_dock.alignment = BoxContainer.ALIGNMENT_END if _sheet else BoxContainer.ALIGNMENT_CENTER
	panel.size_flags_horizontal = Control.SIZE_FILL if _sheet else Control.SIZE_SHRINK_CENTER
	panel.custom_minimum_size.x = avail_w if _sheet else minf(clampf(opt.size.x, MIN_WIDTH, MAX_WIDTH), avail_w)
	var chrome := panel.get_theme_stylebox("panel").get_minimum_size().y + cancel_button.get_combined_minimum_size().y + 12.0 + (20.0 if _sheet else 0.0)
	var content := (scroll.get_child(0) as Control).get_combined_minimum_size().y
	var want := minf(content, maxf(avail_h - chrome, UITheme.MIN_BUTTON))
	if not is_equal_approx(scroll.custom_minimum_size.y, want):
		scroll.custom_minimum_size.y = want


func _focus_start() -> void:
	if _done or not is_inside_tree():
		return
	for it in items:
		if it[0] == opt.selected and not (it[1] as Button).disabled:
			(it[1] as Button).grab_focus()
			scroll.ensure_control_visible(it[1])
			return
	cancel_button.grab_focus()


func _input(event: InputEvent) -> void:
	if not _done and event.is_action_pressed("ui_cancel") and not event.is_echo():
		var vp := get_viewport()
		close()
		if vp != null:
			vp.set_input_as_handled()


# A tap on the dimmed area closes the sheet; the lists behind do not scroll (touch_modal), so a drag there is only a drag
func _scrim_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		close()


func _owner_left() -> void:
	if not _done:
		_end()


# What picking an option does in Godot: the popup tells its OptionButton, which selects it and emits item_selected
func _pick(i: int) -> void:
	if _done:
		return
	var o := opt
	_end()
	if is_instance_valid(o):
		var pm := o.get_popup()
		pm.id_pressed.emit(pm.get_item_id(i))
		pm.index_pressed.emit(i)
		if o.is_inside_tree() and o.focus_mode != Control.FOCUS_NONE:
			o.grab_focus()


func close() -> void:
	if _done:
		return
	var o := opt
	_end()
	if is_instance_valid(o) and o.is_inside_tree() and o.focus_mode != Control.FOCUS_NONE:
		o.grab_focus()


func _end() -> void:
	_done = true
	var key := int(get_meta("host_key", 0))
	if _sheets.get(key) == self:
		_sheets.erase(key)
	remove_from_group("touch_modal")
	hide()
	if get_parent() != null:
		get_parent().remove_child(self)
	queue_free()
