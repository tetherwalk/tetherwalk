# SPDX-License-Identifier: GPL-3.0-or-later

## The layout editor for the on-screen controls: the pad shown over a dark screen with the game picture
## outlined. Drag a control to move it, select it and press - / + to resize it, "Reset to default" puts the layout of the orientation
## on screen back. Rotate the phone to edit the other orientation. Every change is saved at once, as fractions of the safe frame.
extends Control

signal closed

const UI := preload("res://ui.gd")
const TouchPad := preload("res://touch_pad.gd")
const TouchPrefs := preload("res://touch_prefs.gd")
const Lang := preload("res://lang.gd")
const UITheme := preload("res://ui_theme.gd")
const SafeFrame := preload("res://safe_frame.gd")
const GameLayout := preload("res://game_layout.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")

const STEP := 0.1 # one press of - / +


## For an editor laid over a settings screen: the pad and the keys are the editor's. The focus starts on Done and does not wander
## to the covered screen (where A would open a second editor), and the pad's Back closes the editor, not what is under it.
## Only the editor opened last holds the focus: two that both took it back would do it to each other for ever, within one frame,
## until the app closed.
static var _open: Array = [] # weak references, the last one on top

static func keep_pad(editor: Control) -> void:
	_open = _open.filter(func(r: WeakRef) -> bool: return r.get_ref() != null)
	_open.append(weakref(editor))
	var done: Button = editor.find_child("done", true, false)
	done.grab_focus.call_deferred()
	var vp := editor.get_viewport()
	var held := vp.gui_get_focus_owner()
	var back: WeakRef = weakref(held) if held != null else null # the button that opened the editor gets the focus again
	var guard := func(c: Control) -> void:
		if not editor.is_ancestor_of(c) and ChoiceDialog.current(editor) == null and _open.back().get_ref() == editor:
			done.grab_focus.call_deferred()
	vp.gui_focus_changed.connect(guard)
	editor.tree_exiting.connect(func():
		vp.gui_focus_changed.disconnect(guard)
		_open = _open.filter(func(r: WeakRef) -> bool: return r.get_ref() != null and r.get_ref() != editor)
		var b: Control = back.get_ref() if back != null else null
		if b != null and b.is_visible_in_tree():
			b.grab_focus.call_deferred())


## Whether `event` is a pad button the editor keeps for itself: Back closes it, the shoulders turn no page underneath
static func pad_input(editor: Control, event: InputEvent) -> bool:
	if not event is InputEventJoypadButton or not event.pressed or ChoiceDialog.current(editor) != null:
		return false
	if event.is_action("ui_cancel"):
		editor.closed.emit()
		return true
	return event.button_index == JOY_BUTTON_LEFT_SHOULDER or event.button_index == JOY_BUTTON_RIGHT_SHOULDER

var prefs: TouchPrefs
var cfg: ConfigFile
var config_path: String
var pad: TouchPad
var panel: PanelContainer
var selected := ""
var orient := ""
var _drag := ""
var _grab := Vector2()
var _picture: ColorRect
var _outline: Control
var _title: Label
var _which: Label


func setup(p: TouchPrefs, c: ConfigFile, path: String) -> void:
	prefs = p
	cfg = c
	config_path = path


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = UITheme.picture("stage", 0.94)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	_picture = ColorRect.new() # where the game picture will be: the area to keep clear
	_picture.color = UITheme.picture("stage_picture")
	_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_picture)
	pad = TouchPad.new()
	pad.editing = true
	pad.prefs = prefs
	pad.follow_picture = true # the keys start where the game puts them: in the bands beside the picture, or under it
	add_child(pad)
	_outline = Control.new()
	_outline.set_anchors_preset(Control.PRESET_FULL_RECT)
	_outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_outline.draw.connect(func():
		if selected != "":
			_outline.draw_rect(Rect2(pad.controls[selected].position, pad.controls[selected].size).grow(5), UITheme.color("highlight"), false, 3.0))
	add_child(_outline)
	var card := UI.card("")
	panel = card[0]
	var box: VBoxContainer = card[1]
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT) # placed by _place_panel: a bar that never covers a control
	var head := HBoxContainer.new() # the title, and the help behind an (i): no explanation sits in the bar
	_title = UI.label("", "HeadingLabel")
	UITheme.sized(_title, 20) # one long word (Spanish, Italian) at a larger size ran under the (i) on a phone
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	head.add_child(UI.info_button(Lang.t("Touch layout"), Lang.t("Drag a control to move it. Rotate the phone to edit the other layout.")))
	box.add_child(head)
	_which = UI.label("", "DimLabel")
	box.add_child(_which)
	var row := HFlowContainer.new() # one row when it fits, two on a narrow phone
	row.name = "bar_buttons"
	for step in [["-", -STEP], ["+", STEP]]:
		var b := UI.button(step[0], resize.bind(step[1]))
		b.custom_minimum_size.x = UITheme.MIN_BUTTON # one character is narrower than a thumb: as wide as it is tall
		UI.speak(b, Lang.t("Make the control smaller") if step[1] < 0 else Lang.t("Make the control bigger"))
		row.add_child(b)
	row.add_child(UI.button(Lang.t("Reset to default"), _ask_reset, "ghost"))
	var done := UI.button(Lang.t("Done"), func(): closed.emit(), "primary")
	done.name = "done"
	row.add_child(done)
	box.add_child(row)
	add_child(panel)
	resized.connect(_refresh)
	resized.connect(_place_panel_later)
	panel.resized.connect(_place_panel_later)
	pad.laid_out.connect(_refresh)
	pad.apply()
	_place_panel_later()
	keep_pad(self)


func _place_panel_later() -> void:
	_place_panel.call_deferred()


# The panel sits in the middle of the screen unless a key is there: then it moves up or down to the nearest spot that covers none (upright
# on a phone the keys fill the bottom third and the panel used to hide the Select, Start and Speed keys behind its "Done" button).
func _place_panel() -> void:
	if panel == null or not is_inside_tree():
		return
	var safe := SafeFrame.rect(size)
	panel.custom_minimum_size.x = minf(safe.size.x - 16.0, 520.0) if size.y > size.x else minf(safe.size.x - 16.0, 440.0) # the bar: the width of a phone upright, a side bar sideways
	panel.reset_size()
	var keys: Array[Rect2] = []
	for k: Control in pad.controls.values():
		if k.visible:
			keys.append(Rect2(k.get_global_position() - get_global_position(), k.size))
	panel.position = GameLayout.bar_spot(size, safe, panel.size, keys, pad.picture)


## Where a panel of `box` size goes on a view: centred, or the nearest spot (moving up or down) that covers the fewest key pixels.
static func panel_spot(view: Vector2, safe: Rect2, box: Vector2, keys: Array[Rect2]) -> Vector2:
	var x := (view.x - box.x) / 2.0
	var centred := (view.y - box.y) / 2.0
	var lo := safe.position.y
	var hi := maxf(lo, safe.end.y - box.y)
	var cands: Array[float] = [centred, lo, hi]
	for k in keys:
		cands.append(k.position.y - box.y - 8.0)
		cands.append(k.end.y + 8.0)
	var best := centred
	var best_area := INF
	for cand in cands:
		var y := clampf(cand, lo, hi)
		var r := Rect2(x, y, box.x, box.y)
		var area := 0.0
		for k in keys:
			var c := r.intersection(k)
			area += c.size.x * c.size.y
		if area < best_area - 0.5 or (absf(area - best_area) <= 0.5 and absf(y - centred) < absf(best - centred)):
			best_area = area
			best = y
	return Vector2(x, best)


func _refresh() -> void:
	orient = TouchPrefs.orientation(size)
	_title.text = Lang.t("Layout: %s") % Lang.t(orient.capitalize())
	var pic := GameLayout.placed(size, SafeFrame.rect(size), true, true, GameLayout.px_per_unit(get_viewport())) # the game picture, where the game puts it ([video] scale and position)
	_picture.position = pic.position
	_picture.size = pic.size
	pad.picture = pic
	_which.text = Lang.t("Selected: %s (size %d%%)") % [selected, roundi(float(pad.place_of(selected).s) * 100.0)] if selected != "" else Lang.t("Touch a control to select it.")
	_outline.queue_redraw()


func _input(event: InputEvent) -> void:
	var vp := get_viewport() # closing frees the editor
	if pad_input(self, event):
		vp.set_input_as_handled()
		return
	if ChoiceDialog.current(self) != null: # a touch on a question never moves a control underneath
		release()
		return
	var p := Vector2.ZERO
	if event is InputEventScreenTouch:
		p = event.position
		if event.pressed and not panel.get_global_rect().has_point(p):
			grab(p)
		elif not event.pressed:
			release()
	elif event is InputEventScreenDrag:
		drag_to(event.position)
	elif not DisplayServer.is_touchscreen_available(): # a desktop: the mouse (a phone's emulated mouse would repeat the touch)
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed and not panel.get_global_rect().has_point(event.position):
				grab(event.position)
			elif not event.pressed:
				release()
		elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			drag_to(event.position)


func grab(p: Vector2) -> void:
	var n := pad.control_at(p)
	if n == "":
		return
	_drag = n
	selected = n
	_grab = p - pad.controls[n].position
	_refresh()


## The control follows the finger, held inside the safe frame
func drag_to(p: Vector2) -> void:
	if _drag == "":
		return
	var c: Control = pad.controls[_drag]
	var f := TouchPad.frac_of(p - _grab, c.size, pad.safe_rect())
	prefs.set_place(orient, _drag, f.x, f.y, float(pad.place_of(_drag).s))
	pad.layout()


func release() -> void:
	if _drag != "":
		_drag = ""
		_save()


## Bigger or smaller by one step, around the control's centre
func resize(delta: float) -> void:
	if selected == "":
		return
	var c: Control = pad.controls[selected]
	var centre := c.position + c.size / 2.0
	var s := clampf(float(pad.place_of(selected).s) + delta, TouchPrefs.MIN_S, TouchPrefs.MAX_S)
	var sz := TouchPad.base_size(selected) * prefs.scale() * s
	var f := TouchPad.frac_of(centre - sz / 2.0, sz, pad.safe_rect())
	prefs.set_place(orient, selected, f.x, f.y, s)
	pad.layout()
	_save()


# Reset is a ghost that asks first: it throws the player's layout away
func _ask_reset() -> void:
	UI.choice(Lang.t("Reset the layout?"), Lang.t("The controls of this orientation go back to where the game puts them."), [
		{"text": Lang.t("Cancel"), "cancel": true},
		{"text": Lang.t("Reset to default"), "kind": "danger", "on": reset, "name": "confirm_reset"},
	], {"name": "reset_dialog"})


func reset() -> void:
	prefs.reset_layout(orient)
	pad.layout()
	_save()


func _save() -> void:
	prefs.save_to(cfg)
	preload("res://portal.gd").save_cfg(cfg, config_path) # atomic: a crash never leaves it half-written
	_refresh()
