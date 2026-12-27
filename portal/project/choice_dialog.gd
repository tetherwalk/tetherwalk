# SPDX-License-Identifier: GPL-3.0-or-later

extends Control

signal confirmed # the primary / danger action was pressed (or the only button of a notice)
signal canceled  # the cancel action was pressed (or back, Esc, B)
signal closed(index: int) # any action was pressed; -1 when the owning node left the tree

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const UIScale := preload("res://ui_scale.gd")
const Motion := preload("res://motion.gd")
const SafeFrame := preload("res://safe_frame.gd")
const Lang := preload("res://lang.gd")
const Seats := preload("res://seats.gd")
const ScreenStack := preload("res://screen_stack.gd")

const MAX_WIDTH := 560.0 # the panel is never wider than this, in units
const ROW_MAX := 4         # more answers than this are a list, one under the other: on a television eight of them made one row across the screen
const MENU_WIDTH := 760.0 # ... but a long menu in two columns may grow up to this for its longest text
const BUTTON_H := 56.0   # UITheme.MIN_BUTTON
const GRACE_MS := 700    # opts.interrupts: a press this soon after it shows was for the game
const GRACE_MORE_MS := 350 # ... and each of those presses keeps the wait going, for someone tapping A through a text
const GRACE_MAX_MS := 2500 # ... never longer than this
const SCROLL_SHARE := 0.5 # a long body scrolls inside this share of the window's height


# One queue and one dialog showing per window: a seat's nested window keeps its own, so two seats in one process never share
# the line. Key: the window's instance id (the root window's when nothing says otherwise). One window = the single queue it always was.
static var _hosts := {} # window id -> {"q": Array, "cur": dialog or null}

var title_text := ""
var body_text := ""
var actions: Array = []
var opts: Dictionary = {}
var details := ""

var panel: PanelContainer
var title_label: Label
var body_label: Label
var buttons: Array = []   # Button per action, in the order of `actions`
var details_button: Button
var scrim: ColorRect

var _scroll: ScrollContainer
var _seat := Seats.cur() # The seat that opened it: the deferred entrance reads that seat's reduce_motion
var _scroll_box: VBoxContainer
var _row: Control          # the container that holds the buttons now (a VBox when compact, two columns for a long menu, a flow row otherwise)
var _row_holder: Control
var _button_scroll: ScrollContainer
var _stick := 0            # the way the left stick is held over a long text (-1 up, 1 down): one push is one step
var _primary := -1
var _cancel := -1
var _done := false
var _shown_ms := 0         # when it showed
var _deaf_until := 0       # opts.interrupts: presses before this time are swallowed
var _opener: WeakRef = null # what had the focus when the dialog showed: it gets it back
var _opener_ring := false
var _stacked := true


# ---- the queue ---------------------------------------------------------------------------------------------------------------

static func _key_of(owner_node: Variant) -> int:
	if owner_node != null and is_instance_valid(owner_node) and (owner_node as Node).is_inside_tree():
		var w := (owner_node as Node).get_window()
		if w != null:
			return w.get_instance_id()
	var loop := Engine.get_main_loop() as SceneTree
	return loop.root.get_instance_id() if loop != null else 0


static func _state(key: int) -> Dictionary:
	if not _hosts.has(key):
		_hosts[key] = {"q": [], "cur": null}
	return _hosts[key]


## Builds a dialog and shows it now, or when the one showing in its window has closed
static func open(title: String, body: String, acts: Array, options := {}) -> Control:
	var d: Control = load("res://choice_dialog.gd").new()
	d.setup(title, body, acts, options)
	var key := _key_of(options.get("owner"))
	d.set_meta("host_key", key)
	_state(key)["q"].append(d)
	_show_next(key)
	return d


static func _live(d: Variant) -> bool:
	return is_instance_valid(d) and (d as Node).is_inside_tree()


static func _show_next(key: int) -> void:
	var st := _state(key)
	if _live(st["cur"]):
		return
	st["cur"] = null
	var q: Array = st["q"]
	while not q.is_empty():
		var d: Variant = q.pop_front() # untyped: one freed while it waited cannot be put in a typed variable
		if not is_instance_valid(d):
			continue
		var owner_node: Variant = d.opts.get("owner")
		# typeof, not != null: a freed screen compares equal to null and its question would be shown, with nobody to answer to
		if typeof(owner_node) == TYPE_OBJECT and (not is_instance_valid(owner_node) or not (owner_node as Node).is_inside_tree()):
			d.free() # its screen is gone: it never showed
			continue
		var host: Node = null # the viewport of its screen (the window; a check's probe view), else the window
		if owner_node != null:
			host = (owner_node as Node).get_viewport()
		if host == null:
			var loop := Engine.get_main_loop() as SceneTree
			host = loop.root if loop != null else null
		if host == null:
			d.free()
			continue
		st["cur"] = d
		var held: Control = (host as Viewport).gui_get_focus_owner() if host is Viewport else null
		if held != null:
			d._opener = weakref(held)
			d._opener_ring = held.has_focus(true)
		host.add_child(d)
		return


## The dialog showing now (null when none). window: the one of that window (a node inside it, or the Window); omitted, the first showing
static func current(window: Node = null) -> Control:
	if window != null:
		var w: Node = window if window is Window else window.get_window()
		var st: Variant = _hosts.get(w.get_instance_id() if w != null else 0)
		return st["cur"] as Control if st != null and _live(st["cur"]) else null
	for k in _hosts:
		if _live(_hosts[k]["cur"]):
			return _hosts[k]["cur"] as Control
	return null


## Every dialog showing or waiting (the checks)
static func pending() -> Array:
	var out: Array = []
	for k in _hosts:
		if _live(_hosts[k]["cur"]):
			out.append(_hosts[k]["cur"])
		for d in _hosts[k]["q"]:
			if is_instance_valid(d):
				out.append(d)
	return out


## Back, Esc, B: the cancel action of the dialog showing (in `window`, else the first), true when there was one
static func back(window: Node = null) -> bool:
	var d := current(window)
	if d == null:
		return false
	d.cancel()
	return true


## Forgets every dialog (a check starting clean)
static func reset() -> void:
	for d in pending():
		if is_instance_valid(d):
			if d.is_inside_tree():
				d.queue_free()
			else:
				d.free()
	_hosts.clear()


# ---- building --------------------------------------------------------------------------------------------------------------------

func setup(title: String, body: String, acts: Array, options: Dictionary) -> void:
	title_text = title
	body_text = body
	opts = options
	details = str(options.get("details", ""))
	name = str(options.get("name", "choice_dialog"))
	actions = []
	var main_seen := false
	for a: Dictionary in acts:
		var act := a.duplicate()
		var kind := str(act.get("kind", ""))
		if kind == "primary" or kind == "danger":
			if main_seen:
				kind = "" # one main action only
			main_seen = true
		act["kind"] = kind
		actions.append(act)
	if actions.is_empty():
		actions.append({"text": Lang.t("OK"), "kind": "primary", "cancel": false})
	for i in actions.size():
		if _primary < 0 and actions[i].kind != "":
			_primary = i
		if _cancel < 0 and actions[i].get("cancel", false):
			_cancel = i


var _dock: VBoxContainer
var _handle: Panel
var _sheet := false


func _ready() -> void:
	theme = UITheme.build()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	add_to_group("touch_modal") # a drag on the dark backdrop does not scroll the page behind (touch_scroll.gd); the dialog's own scroll answers
	scrim = ColorRect.new()
	scrim.name = "scrim"
	UITheme.bind(scrim, func(n: ColorRect): n.color = UITheme.scrim())
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP # a tap outside the panel does nothing: the choice is made with a button
	add_child(scrim)
	var frame := SafeFrame.new()
	frame.name = "frame"
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(frame)
	_dock = VBoxContainer.new() # centres the panel; a compact dialog with three or more actions docks it to the bottom as a sheet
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
	col.add_theme_constant_override("separation", 16)
	panel.add_child(col)
	_handle = Panel.new()
	_handle.name = "handle"
	_handle.theme_type_variation = "SheetHandle"
	_handle.custom_minimum_size = Vector2(40, 4)
	_handle.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_handle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_handle.visible = false
	col.add_child(_handle)
	if title_text != "":
		title_label = UI.label(title_text, "DialogTitle")
		title_label.name = "title"
		col.add_child(title_label)
	if opts.get("head") is Control:
		col.add_child(opts.head)
	_scroll = ScrollContainer.new()
	_scroll.name = "scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true # a list in the body (a zip's games): the pad's focus stays in view
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(_scroll)
	_scroll_box = VBoxContainer.new()
	_scroll_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_scroll_box)
	if body_text != "":
		body_label = UI.label(body_text)
		body_label.name = "body"
		_scroll_box.add_child(body_label)
	var content: Variant = opts.get("content")
	if content is Control:
		_scroll_box.add_child(content)
	UI.touch_scroll(_scroll)
	_scroll.gui_input.connect(_read_on)
	_scroll.focus_entered.connect(_scroll.queue_redraw)
	_scroll.focus_exited.connect(_scroll.queue_redraw)
	_scroll.draw.connect(_ring_text)
	_scroll.visible = body_text != "" or content is Control
	_scroll_box.minimum_size_changed.connect(_fit_scroll)
	if details != "":
		details_button = UI.copies(UI.button(Lang.t("Copy the details"), func(): pass), func(): return details)
		details_button.name = "details"
		details_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN # a secondary button, not a loose line of text
		col.add_child(details_button)
	_button_scroll = ScrollContainer.new() # a long stack of buttons on a low window scrolls; the focused one is kept in view
	_button_scroll.name = "button_scroll"
	_button_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_button_scroll.follow_focus = true
	_button_scroll.clip_contents = false
	col.add_child(_button_scroll)
	UI.touch_scroll(_button_scroll)
	_row_holder = MarginContainer.new() # a plain slot: the container inside it follows the size class
	_row_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button_scroll.add_child(_row_holder)
	_row_holder.minimum_size_changed.connect(_fit_scroll)
	for i in actions.size():
		var a: Dictionary = actions[i]
		var b := UI.button(str(a.get("text", "")), _press.bind(i), a.kind)
		b.custom_minimum_size.y = BUTTON_H
		b.disabled = bool(a.get("disabled", false)) # An action that cannot be taken now (Copy rules with no empty save file)
		if a.has("name"):
			b.name = str(a.name)
		buttons.append(b)
	UI.on_class(self, func(_cls: Dictionary): _layout_buttons())
	resized.connect(_fit)
	get_viewport().gui_focus_changed.connect(_on_focus)
	var o: Variant = opts.get("owner")
	if o is Node:
		(o as Node).tree_exiting.connect(_owner_left)
	_fit()
	_layout_buttons()
	_shown_ms = Time.get_ticks_msec()
	if bool(opts.get("interrupts", false)):
		_deaf_until = _shown_ms + GRACE_MS
	_focus_start.call_deferred()
	_animate_in.call_deferred()


# Opening: a dialog fades and scales in (120 ms), a sheet slides up (160 ms); neither runs with reduce_motion on (motion.gd)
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


# Sheet mode: a compact view and three or more actions. The panel docks to the bottom edge, full width, with a handle on top.
func _apply_mode() -> void:
	var compact: bool = UIScale.size_class(get_viewport_rect().size).width == UIScale.COMPACT
	_sheet = compact and buttons.size() >= 3
	panel.theme_type_variation = "SheetPanel" if _sheet else "DialogPanel"
	_handle.visible = _sheet
	_dock.alignment = BoxContainer.ALIGNMENT_END if _sheet else BoxContainer.ALIGNMENT_CENTER
	panel.size_flags_horizontal = Control.SIZE_FILL if _sheet else Control.SIZE_SHRINK_CENTER


# Panel width: the safe frame's inside, at most 560 units. The scroll takes the body's height up to half of the window's.
func _fit() -> void:
	if panel == null or not is_inside_tree():
		return
	var m := SafeFrame.current(get_viewport_rect().size)
	var avail := get_viewport_rect().size.x - float(m[0]) - float(m[2])
	_apply_mode()
	var columns := _columns_width(avail)
	var row := _row_width()
	var stacked := _must_stack(avail)
	panel.custom_minimum_size.x = avail if _sheet else maxf(columns, minf(maxf(MAX_WIDTH, 0.0 if stacked or columns > 0.0 else row), avail)) # the row's width counts only when the buttons are one row
	_fit_scroll()
	if stacked != _stacked or (not stacked and (columns > 0.0) != (_row is GridContainer)):
		_layout_buttons()


func _fit_scroll() -> void:
	if _scroll == null or not is_inside_tree():
		return
	var view := get_viewport_rect().size
	var cap := view.y * SCROLL_SHARE
	var want := minf(_scroll_box.get_combined_minimum_size().y, cap)
	# a text that does not fit takes the focus, so that a keyboard or a pad can read it (a content's own controls do that otherwise)
	var content: Variant = opts.get("content")
	var long: bool = (content == null or content is Label) and _scroll_box.get_combined_minimum_size().y > cap + 0.5
	_scroll.focus_mode = Control.FOCUS_ALL if long else Control.FOCUS_NONE
	if not is_equal_approx(_scroll.custom_minimum_size.y, want):
		_scroll.custom_minimum_size.y = want
	if _button_scroll == null:
		return
	# the buttons take their own height, or what the window leaves them under the rest of the panel
	var m := SafeFrame.current(view)
	var need := _row_holder.get_combined_minimum_size().y
	var rest := panel.get_combined_minimum_size().y - _button_scroll.get_combined_minimum_size().y
	var height := minf(need, maxf(view.y - float(m[1]) - float(m[3]) - rest, BUTTON_H))
	_button_scroll.clip_contents = height < need - 0.5 # clipping would also cut the focus ring, so only when it scrolls
	if not is_equal_approx(_button_scroll.custom_minimum_size.y, height):
		_button_scroll.custom_minimum_size.y = height
	if _button_scroll.clip_contents:
		_show_focused()


# Up and down on a long text that has the focus: a step of it. At either end the press moves the focus on, as anywhere else.
func _read_on(event: InputEvent) -> void:
	if event is InputEventJoypadMotion and event.axis == JOY_AXIS_LEFT_Y and absf(event.axis_value) < 0.5:
		_stick = 0
	for way: int in [-1, 1]:
		if not event.is_action_pressed("ui_up" if way < 0 else "ui_down", true):
			continue
		if event is InputEventJoypadMotion: # a stick reports the same push many times
			if _stick == way:
				_scroll.accept_event()
				return
			_stick = way
		var bar := _scroll.get_v_scroll_bar()
		var to := clampi(_scroll.scroll_vertical + way * int(maxf(_scroll.size.y * 0.6, 40.0)), 0, maxi(0, int(ceilf(bar.max_value - bar.page))))
		if to != _scroll.scroll_vertical:
			_scroll.scroll_vertical = to
			_scroll.accept_event()


# The focus ring of the text, inside its edge (the scroll clips what is outside)
func _ring_text() -> void:
	if not _scroll.has_focus(true):
		return
	var ring := UITheme.focus_box()
	_scroll.draw_style_box(ring, Rect2(Vector2.ZERO, _scroll.size).grow(-ring.expand_margin_left))


# The focus was given before the scroll had its height: once it is laid out, bring the focused button into it
func _show_focused() -> void:
	var tree := get_tree()
	for i in 2:
		await tree.process_frame
	if not is_instance_valid(self) or not is_inside_tree():
		return
	var held := get_viewport().gui_get_focus_owner()
	if held != null and _button_scroll.is_ancestor_of(held):
		_button_scroll.ensure_control_visible(held)


# The panel's width that holds every button in one row
func _row_width() -> float:
	if panel == null or buttons.is_empty():
		return 0.0
	var font := panel.get_theme_font("font", "Button")
	var size := panel.get_theme_font_size("font_size", "Button")
	var frame := panel.get_theme_stylebox("normal", "Button").get_minimum_size().x
	var sum := 12.0 * (buttons.size() - 1)
	for b: Button in buttons:
		sum += maxf(140.0, font.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x + frame)
	return ceilf(sum + panel.get_theme_stylebox("panel").get_minimum_size().x) + 2.0


# Stacked on a compact view, and whenever one row would not fit the window: never a second row with one button alone
func _must_stack(avail: float) -> bool:
	if avail < MAX_WIDTH or UIScale.size_class(get_viewport_rect().size).width == UIScale.COMPACT:
		return true
	return _columns_width(avail) == 0.0 and (_row_width() > avail or buttons.size() > ROW_MAX)


# Buttons: stacked full width with the primary on top (compact), else in a row, right-aligned, with the primary on the right
func _layout_buttons() -> void:
	if _row_holder == null:
		return
	var view := get_viewport_rect().size
	var m := SafeFrame.current(view)
	var avail := view.x - float(m[0]) - float(m[2])
	_stacked = _must_stack(avail)
	if details_button != null: # over a stack of full-width buttons it is as wide as they are
		details_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL if _stacked else Control.SIZE_SHRINK_BEGIN
	var had_focus := false
	for b: Button in buttons:
		had_focus = had_focus or b.has_focus()
		if b.get_parent() != null:
			b.get_parent().remove_child(b)
	if _row != null:
		_row.queue_free()
	var order: Array = range(buttons.size())
	if _stacked:
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 12)
		_row = v
		if _danger_in_menu():
			_danger_last(order)
		elif _primary >= 0:
			order.erase(_primary)
			order.push_front(_primary)
		for i in order:
			(buttons[i] as Button).size_flags_horizontal = Control.SIZE_EXPAND_FILL
			(buttons[i] as Button).custom_minimum_size.x = 0.0
			v.add_child(buttons[i])
	elif _columns_width(avail) > 0.0:
		var g := GridContainer.new()
		g.columns = 2
		g.add_theme_constant_override("h_separation", 12)
		g.add_theme_constant_override("v_separation", 12)
		_row = g
		_danger_last(order)
		var closing := 2 if _danger_in_menu() else 1 # the danger action and Cancel share the last row; Cancel alone takes its right half
		for i in order:
			if g.get_child_count() == buttons.size() - closing and (g.get_child_count() + closing) % 2 == 1:
				g.add_child(Control.new())
			(buttons[i] as Button).size_flags_horizontal = Control.SIZE_EXPAND_FILL
			(buttons[i] as Button).custom_minimum_size.x = 0.0
			g.add_child(buttons[i])
	else:
		var h := HFlowContainer.new()
		h.alignment = FlowContainer.ALIGNMENT_END
		h.add_theme_constant_override("h_separation", 12)
		h.add_theme_constant_override("v_separation", 12)
		_row = h
		if _danger_in_menu():
			_danger_last(order)
		elif _primary >= 0:
			order.erase(_primary)
			order.push_back(_primary)
		for i in order:
			(buttons[i] as Button).size_flags_horizontal = Control.SIZE_SHRINK_END
			(buttons[i] as Button).custom_minimum_size.x = 140.0
			h.add_child(buttons[i])
	_row.name = "buttons"
	_row_holder.add_child(_row)
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if had_focus:
		_focus_start.call_deferred()


## The panel's width for a menu of five actions or more in two columns of one width, or 0: not such a menu, or its longest text
## needs more than the window (or MENU_WIDTH) gives
func _columns_width(avail: float) -> float:
	if not bool(opts.get("menu", false)) or buttons.size() < 5 or panel == null:
		return 0.0
	var widest := 0.0
	for b: Button in buttons:
		widest = maxf(widest, panel.get_theme_font("font", "Button").get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, panel.get_theme_font_size("font_size", "Button")).x)
	var need := ceilf((widest + panel.get_theme_stylebox("normal", "Button").get_minimum_size().x) * 2.0 + 12.0 + panel.get_theme_stylebox("panel").get_minimum_size().x) + 2.0
	return minf(maxf(need, MAX_WIDTH), avail) if need <= minf(MENU_WIDTH, avail) else 0.0


## A menu (opts.menu) lists things to do, it is not a question about deleting: its danger action goes after the others, before Cancel
func _danger_in_menu() -> bool:
	return _primary >= 0 and actions[_primary].kind == "danger" and bool(opts.get("menu", false))


func _danger_last(order: Array) -> void:
	order.erase(_primary)
	if _cancel >= 0:
		order.erase(_cancel)
	if _primary >= 0:
		order.push_back(_primary)
	if _cancel >= 0:
		order.push_back(_cancel)


# ---- focus -------------------------------------------------------------------------------------------------------------------------

## Where the focus starts: on the primary action, but on the cancel action when the primary is a danger action
func start_index() -> int:
	var start := str(opts.get("start", ""))
	for i in actions.size():
		if start != "cancel" and start != "" and str(actions[i].get("name", "")) == start:
			return i
	if _cancel >= 0 and str(opts.get("start", "")) == "cancel":
		return _cancel
	if _primary >= 0 and actions[_primary].kind == "danger" and _cancel >= 0:
		return _cancel
	if _primary >= 0:
		return _primary
	return 0 if _cancel < 0 else _cancel


func _focus_start() -> void:
	if _done or not is_inside_tree() or buttons.is_empty():
		return
	(buttons[start_index()] as Button).grab_focus()


# The focus never leaves the dialog (a controller's D-pad would otherwise walk to the page behind the scrim)
func _on_focus(c: Control) -> void:
	if _done or not is_inside_tree() or c == null or self.is_ancestor_of(c) or not _is_current():
		return
	if get_tree().get_first_node_in_group("pad_keyboard") != null: # the pad's keyboard, typing into this dialog's field
		return
	_take_focus_back.call_deferred()


# After the control outside has its focus, never while it is taking it: a text field that loses it in that moment asks for it again,
# the dialog takes it again, and so on until the stack is full and the app closes.
func _take_focus_back() -> void:
	if _done or not is_inside_tree() or not _is_current():
		return
	var c := get_viewport().gui_get_focus_owner()
	if c == null or not self.is_ancestor_of(c):
		_focus_start()


func _is_current() -> bool:
	var st: Variant = _hosts.get(get_meta("host_key", 0))
	return st != null and st["cur"] == self


# ---- answers ---------------------------------------------------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if _done or not _is_current():
		return
	if _meant_for_the_game(event):
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_cancel") and not event.is_echo():
		var vp := get_viewport() # the dialog leaves the tree when it answers
		cancel()
		if vp != null:
			vp.set_input_as_handled()
		return
	var way := _jump_way(event) if opts.has("jump") else 0
	if way != 0:
		_jump(way * int(opts.jump))
		get_viewport().set_input_as_handled()


func _jump_way(event: InputEvent) -> int:
	if not event.is_pressed():
		return 0
	if event is InputEventJoypadButton:
		return int(event.button_index == JOY_BUTTON_RIGHT_SHOULDER) - int(event.button_index == JOY_BUTTON_LEFT_SHOULDER)
	return int(event.is_action("ui_page_down")) - int(event.is_action("ui_page_up"))


func _jump(by: int) -> void:
	var rows: Array = opts.content.find_children("*", "Button", true, false).filter(func(b): return b.is_visible_in_tree() and not b.disabled)
	if rows.is_empty():
		return
	var at := rows.find(get_viewport().gui_get_focus_owner())
	if at < 0: # from the search field or Close: into the list
		at = -by if by > 0 else rows.size() - 1 - by
	rows[clampi(at + by, 0, rows.size() - 1)].grab_focus()


# A press that was already on its way to the game when the dialog came up (opts.interrupts). Releases always pass: a button only
# answers to a press it saw.
func _meant_for_the_game(event: InputEvent) -> bool:
	var now := Time.get_ticks_msec()
	if now >= _deaf_until or not event.is_pressed():
		return false
	if event is InputEventJoypadMotion: # the stick that was walking: it neither moves the focus nor makes the wait longer
		return true
	if not (event is InputEventKey or event is InputEventJoypadButton or event is InputEventMouseButton or event is InputEventScreenTouch or event is InputEventAction):
		return false
	_deaf_until = mini(maxi(_deaf_until, now + GRACE_MORE_MS), _shown_ms + GRACE_MAX_MS)
	return true


func _owner_left() -> void:
	if _done:
		return
	_done = true
	closed.emit(-1)
	if is_inside_tree():
		queue_free()
	# deferred: this runs while the screen is being removed, when its viewport takes no new child (the next question was lost)
	var key := int(get_meta("host_key", 0))
	if _state(key)["cur"] == self: # it stays in the tree until the frame ends: the turn is given up now
		_state(key)["cur"] = null
	_show_next.bind(key).call_deferred()


func _press(i: int) -> void:
	if _done:
		return
	_done = true
	var a: Dictionary = actions[i]
	var back_to := _opener
	var ring := _opener_ring
	hide()
	if get_parent() != null:
		get_parent().remove_child(self)
	if back_to != null: # after the action ran: only if it opened nothing that took the focus
		(func():
			var held: Variant = back_to.get_ref()
			if held != null and held.is_inside_tree() and held.get_viewport().gui_get_focus_owner() == null:
				ScreenStack.give_back(back_to, ring)).call_deferred()
	var on: Variant = a.get("on")
	if on is Callable and (on as Callable).is_valid():
		(on as Callable).call()
	closed.emit(i)
	if i == _cancel:
		canceled.emit()
	elif i == _primary or (_primary < 0 and _cancel < 0):
		confirmed.emit()
	queue_free()
	_after_close()
	_hand_on(back_to, ring)


func _after_close() -> void:
	_show_next(int(get_meta("host_key", 0)))


# A question asked by this one's answer (a row's menu, then "are you sure") opened while nothing had the focus: it gives it back to
# what this one would have
func _hand_on(back_to: WeakRef, ring: bool) -> void:
	var next: Variant = _state(int(get_meta("host_key", 0)))["cur"]
	if _live(next) and next._opener == null:
		next._opener = back_to
		next._opener_ring = ring


## Takes it away unanswered, showing or waiting: no action runs (newer news replaces it). The next one in line shows.
func dismiss() -> void:
	if _done:
		return
	_done = true
	var key := int(get_meta("host_key", 0))
	_state(key)["q"].erase(self)
	closed.emit(-1)
	if not is_inside_tree():
		queue_free() # never a bare free(): a release template does not compile it
		return
	hide()
	get_parent().remove_child(self)
	queue_free()
	_show_next(key)


## Presses the cancel action (back, Esc, B). A notice with one button presses that button.
func cancel() -> void:
	if _cancel >= 0:
		_press(_cancel)
	elif not buttons.is_empty():
		_press(0)


## Presses the primary action (the checks, and a keyboard's Enter does it through the focus)
func confirm() -> void:
	if _primary >= 0:
		_press(_primary)
	elif not buttons.is_empty():
		_press(0)


func is_open() -> bool:
	return not _done
