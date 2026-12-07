# SPDX-License-Identifier: GPL-3.0-or-later

## Drag-to-scroll for a ScrollContainer, started anywhere in it: on a button, a toggle, a slider, not only on empty space. Added by
## UI.touch_scroll(scroll), once per list. Godot's own touch scrolling is switched off (scroll_deadzone) because it needs the drag
## to reach the container, and a button swallows it; this one watches the touches from _input instead, before any control sees them.
##   - A touch that moves less than DEADZONE is a tap: it is left alone and the control under it presses (on release).
##   - A touch that moves more is a scroll: the press the control already saw is cancelled, the list follows the finger, and it keeps
##     going after the finger lifts (a fling that slows down by itself).
##   - On a slider, a drag that is mostly horizontal is the slider's own; a mostly vertical one scrolls and the slider keeps its value.
##   - Touching a list that is still flying stops it and presses nothing.
##   - A text field (LineEdit) takes focus, and so opens the keyboard, on the press, which would make a scroll that starts on it
##     impossible. So the press that a touch makes on a field is held back: a tap hands it to the field on release (the press and
##     the release are replayed, so the caret lands where the finger was), a drag scrolls and the field never sees it. A real mouse
##     is not touched: its events are not the emulated ones.
##   - Nothing lights up under a finger that scrolls. The mouse events the engine makes from a touch used to
##     reach the controls: the row under the finger drew itself pressed the moment it was touched, the rows passing under the finger
##     drew themselves hovered during the drag, and the last one stayed hovered after the finger lifted (a finger leaves no mouse
##     behind to move away). So the press a touch makes on any control of the list is held back for HOLD_MS: a finger that starts
##     moving within that time scrolls and the control never sees it; one that stays gets the press then (the row shows it is held)
##     and one that lifts first is a tap (press and release are replayed). The touch event itself is held back with it: Godot 4.7
##     presses a button from the touch event as well, whatever happens to the mouse press. The emulated mouse moves of a held or scrolling finger
##     are swallowed, and when the last finger lifts the mouse is sent far away, so nothing stays hovered. A slider keeps its press
##     at once (its drag has to start under the finger).
##   - The mouse is sent away in a deferred call, never from inside the dispatch of the event: a push_input nested in an _input
##     rewrites the viewport's "handled" mark of the event being dispatched. The list that first saw a finger lift sent the mouse away
##     there, the touch came out marked handled, and the list that owned the finger never saw it lift: the next taps were dead.
## Android makes the mouse events from a touch itself; the press arrives as a mouse event and as a touch event, mouse first.
extends Node

const DEADZONE := 10.0 # px, in the screen's own units: less than this is a tap
const FRICTION := 4.0 # a fling loses 1 - e^-4 of its speed each second
const MIN_FLING := 40.0 # px/s below which it stops
const MAX_FLING := 6000.0
const SAMPLE_MS := 100 # the fling speed is the finger's speed over the last 100 ms
const HOLD_MS := 80 # a touch that has not moved for this long is shown as a press; sooner, it may still become a scroll

static var all: Array = [] # every list that has one (all windows): of those under a finger in the same window, the topmost answers
static var _replaying := {} # window id -> true while a held press is being handed to its field there: no list of that window may look at those two events (per window)
static var _fingers := {} # window id -> {touch index: true}: the fingers down in that window, whichever list saw them

var scroll: ScrollContainer
var finger := -1
var start := Vector2.ZERO
var anchor := Vector2.ZERO
var anchor_value := 0
var target: Control # what the finger went down on
var target_value := 0.0 # ... and that control's value before it got the press, if it is a slider
var held_field: Control # the control whose press is held back: a text field until the finger lifts, anything else for HOLD_MS
var held_press: InputEventMouseButton
var held_token := 0 # tells a hold from the one before it when its HOLD_MS timer fires
var hold_ms := HOLD_MS # the checks set it (0: at once, huge: never) so they do not depend on how long a frame takes
var touch_held := false # the touch event of the finger that is down was kept from the controls, like its mouse press
var noted_frame := -1
var scrolling := false
var horizontal := false # a slider's own drag
var samples: Array = [] # [msec, y] of the last moves
var fling := 0.0 # scroll units per second
var fine := 0.0


func _ready() -> void:
	scroll = get_parent() as ScrollContainer
	scroll.scroll_deadzone = 1 << 20
	all.append(self)
	set_process(false)
	_release_mode(scroll)
	get_tree().node_added.connect(_node_added)


func _exit_tree() -> void:
	all.erase(self)
	if get_tree() != null and get_tree().node_added.is_connected(_node_added):
		get_tree().node_added.disconnect(_node_added)


# A button that presses on touch-down cannot be taken back; one that presses on release can.
func _release_mode(n: Node) -> void:
	if n is BaseButton:
		n.action_mode = BaseButton.ACTION_MODE_BUTTON_RELEASE
	for c in n.get_children():
		_release_mode(c)


func _node_added(n: Node) -> void:
	if n is BaseButton and scroll != null and scroll.is_ancestor_of(n):
		n.action_mode = BaseButton.ACTION_MODE_BUTTON_RELEASE


func _input(event: InputEvent) -> void:
	if _replaying.has(get_window().get_instance_id()):
		return
	if event is InputEventScreenTouch:
		_count_finger(event)
		if event.index == finger and (event.pressed or not scroll.is_visible_in_tree()): # its lift was missed, or the tap has just hidden this list
			_forget()
	if scroll == null or not scroll.is_visible_in_tree():
		return
	if event is InputEventMouseMotion:
		if event.device == InputEvent.DEVICE_ID_EMULATION and (scrolling or held_field != null): # no hover under a finger that scrolls or may yet
			_swallow_mouse()
	elif event is InputEventMouseButton:
		if event.button_index != MOUSE_BUTTON_LEFT:
			return
		if event.pressed and event.device == InputEvent.DEVICE_ID_EMULATION and finger != -1:
			_forget() # the engine only makes a mouse press from a touch when no finger is down: the lift of the one this list kept was lost
		if event.pressed and finger == -1:
			_note(event.position)
			if event.device == InputEvent.DEVICE_ID_EMULATION and _holds(target): # a touch on a control of the list: held back
				held_field = target
				held_press = event.duplicate()
				held_token += 1
				_swallow_mouse()
				if not target is LineEdit:
					get_tree().create_timer(hold_ms / 1000.0).timeout.connect(_deliver_held.bind(held_token))
		elif not event.pressed and held_field != null:
			_release_field(event)
		elif not event.pressed and scrolling and event.device == InputEvent.DEVICE_ID_EMULATION: # the control already got its release, far away (_cancel_press)
			_swallow_mouse()
	elif event is InputEventScreenTouch:
		if event.pressed:
			if finger == -1:
				_begin(event.index, event.position)
		elif event.index == finger:
			_end()
	elif event is InputEventScreenDrag and event.index == finger:
		_move(event.position)
		if touch_held: # the control never saw this finger go down: it does not see it move either
			get_viewport().set_input_as_handled()


# A mouse event the controls must not see. The viewport has already moved its hover to the control under it by the time _input
# runs, whether the event is then handled or not, so the mouse is sent away again before the frame is drawn.
func _swallow_mouse() -> void:
	get_viewport().set_input_as_handled()
	_mouse_away.call_deferred(false)


# A press is held back on everything but what has to follow the finger from the first pixel (a slider) and what scrolls by itself
func _holds(c: Control) -> bool:
	return c != null and not (c is Slider or c is TextEdit or c is ItemList or c is Tree)


# The finger stayed where it went down for HOLD_MS: the control gets its press now and shows it. If the finger then starts to
# scroll, _move takes the press back (_cancel_press).
func _deliver_held(token: int) -> void:
	if token != held_token or held_field == null or held_field is LineEdit or scrolling or not is_inside_tree():
		return
	var field := held_field
	var press := held_press
	held_field = null
	if not is_instance_valid(field) or not field.is_visible_in_tree():
		return
	var wid := get_window().get_instance_id()
	_replaying[wid] = true
	get_viewport().push_input(press, true)
	_replaying.erase(wid)


# Counts the fingers down in this window (every list sees every touch; the first one to see it counts it). When the last one lifts,
# the mouse the engine moved with it is sent far away: a finger that is gone hovers over nothing.
func _count_finger(event: InputEventScreenTouch) -> void:
	var wid := get_window().get_instance_id()
	var down: Dictionary = _fingers.get(wid, {})
	if event.pressed:
		down[event.index] = true
		_fingers[wid] = down
	elif down.erase(event.index) and down.is_empty():
		_fingers.erase(wid)
		_mouse_gone.call_deferred()


func _mouse_gone() -> void:
	if is_inside_tree() and not _fingers.has(get_window().get_instance_id()): # a finger that came down meanwhile keeps its press
		_mouse_away(false)


# The finger is gone and this list did not see it lift: nothing of it may reach the next one
func _forget() -> void:
	finger = -1
	scrolling = false
	horizontal = false
	touch_held = false
	held_field = null


# The finger is on this list and on no other that is shown above it (later in the tree is drawn later).
func _inside(p: Vector2) -> bool:
	for m in scroll.get_tree().get_nodes_in_group("touch_modal"): # a sheet over the screen (option_sheet.gd): only its own lists answer
		if m.is_visible_in_tree() and not m.is_ancestor_of(scroll):
			return false
	if not scroll.get_global_rect().has_point(p):
		return false
	for o in all:
		if o != self and o.get_window() == get_window() and o.scroll.is_visible_in_tree() and o.scroll.get_global_rect().has_point(p) and o.scroll.is_greater_than(scroll):
			return false
	return true


# What is under the finger, before the control sees the press (the first of the mouse and touch events to arrive does this).
func _note(p: Vector2) -> void:
	if noted_frame == Engine.get_process_frames():
		return
	noted_frame = Engine.get_process_frames()
	target = _control_at(scroll, p) if _inside(p) else null
	target_value = target.value if target is Slider else 0.0


func _control_at(n: Node, p: Vector2) -> Control:
	for i in range(n.get_child_count() - 1, -1, -1):
		var c := n.get_child(i) as Control
		if c == null or not c.visible or not c.get_global_rect().has_point(p):
			continue
		var deeper := _control_at(c, p)
		if deeper != null:
			return deeper
		if c.mouse_filter != Control.MOUSE_FILTER_IGNORE:
			return c
	return null


func _begin(index: int, p: Vector2) -> void:
	if not _inside(p):
		return
	_note(p)
	if target is TextEdit or target is ItemList or target is Tree: # they scroll themselves
		return
	finger = index
	start = p
	touch_held = held_field != null
	if touch_held: # the engine presses a button from the touch event too, not only from the mouse press made from it
		get_viewport().set_input_as_handled()
	scrolling = false
	horizontal = false
	samples.clear()
	if fling != 0.0: # touched while flying: that stops it and presses nothing
		held_field = null
		fling = 0.0
		set_process(false)
		_cancel_press()
		get_viewport().set_input_as_handled() # the nested events of _cancel_press rewrote the mark


func _move(p: Vector2) -> void:
	if horizontal:
		return
	if not scrolling:
		var d := p - start
		if d.length() < DEADZONE:
			return
		if target is Slider and absf(d.x) >= absf(d.y):
			horizontal = true
			return
		scrolling = true
		anchor = p
		anchor_value = scroll.scroll_vertical
		if held_field == null: # a held press was never delivered: nothing to cancel
			_cancel_press()
		if target is Slider:
			target.value = target_value
	scroll.scroll_vertical = anchor_value - int(p.y - anchor.y)
	var now := Time.get_ticks_msec()
	samples.append([now, p.y])
	while samples.size() > 1 and now - samples[0][0] > SAMPLE_MS:
		samples.pop_front()
	get_viewport().set_input_as_handled()


# The finger lifted: on a tap the field gets its press and release now (focus, keyboard, caret); after a scroll it gets nothing.
func _release_field(release: InputEventMouseButton) -> void:
	var field := held_field
	var press := held_press
	held_field = null
	var vp := get_viewport()
	vp.set_input_as_handled()
	if scrolling or not is_instance_valid(field) or not field.is_visible_in_tree():
		return
	var wid := get_window().get_instance_id()
	_replaying[wid] = true
	vp.push_input(press, true)
	vp.push_input(release.duplicate(), true)
	_replaying.erase(wid)
	vp.set_input_as_handled() # the replayed events rewrote the mark


func _end() -> void:
	finger = -1
	if touch_held:
		touch_held = false
		get_viewport().set_input_as_handled()
	if not scrolling:
		return
	held_field = null
	scrolling = false
	get_viewport().set_input_as_handled()
	var now := Time.get_ticks_msec()
	if samples.size() >= 2 and now - samples[-1][0] <= SAMPLE_MS:
		var dt: float = (samples[-1][0] - samples[0][0]) / 1000.0
		if dt > 0.0:
			fling = clampf(-(samples[-1][1] - samples[0][1]) / dt, -MAX_FLING, MAX_FLING)
	if absf(fling) >= MIN_FLING:
		fine = scroll.scroll_vertical
		set_process(true)
	else:
		fling = 0.0


func _process(delta: float) -> void:
	fine += fling * delta
	scroll.scroll_vertical = int(fine)
	fling *= exp(-FRICTION * delta)
	if absf(fling) < MIN_FLING or scroll.scroll_vertical != int(fine): # slowed down, or hit an end
		fling = 0.0
		set_process(false)


# The control the finger went down on is told its finger slid far away and let go there: a button then does not press (it only
# presses when the mouse comes up inside it), and a slider lets go.
func _cancel_press() -> void:
	_mouse_away(true)


# The mouse leaves the window: with `release`, holding the button and letting go out there. No list looks at these events.
func _mouse_away(release: bool) -> void:
	if not is_inside_tree(): # deferred, and the list is gone
		return
	var wid := get_window().get_instance_id()
	var was := _replaying.has(wid)
	_replaying[wid] = true
	var far := Vector2(-1.0e6, -1.0e6)
	var m := InputEventMouseMotion.new()
	m.position = far
	m.global_position = far
	m.button_mask = MOUSE_BUTTON_MASK_LEFT if release else 0
	get_viewport().push_input(m, true)
	if release:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = false
		e.position = far
		e.global_position = far
		get_viewport().push_input(e, true)
	if not was:
		_replaying.erase(wid)
