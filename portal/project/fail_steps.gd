# SPDX-License-Identifier: GPL-3.0-or-later

## What to do after a join or a Continue that failed: two to four short numbered steps, left aligned, one action each. The title (what
## happened) is the card's or the dialog's own. On a screen it takes the place of the status line (`note`) and takes only the height the
## screen (`page`, the whole of whose height is `body`'s) has left, so the buttons under it stay in sight: the steps scroll, and a pad or
## the arrow keys scroll them once they are focused; the card's `title` is written as a dialog's meanwhile and its empty last line (`tail`)
## goes, so more steps show. In a dialog (no `page`) it is as tall as its text: the dialog scrolls.
extends ScrollContainer

const MIN_H := 96.0 # never squeezed below about two steps
const PAD_STEP := 48

var note: Control # the line these steps stand in for, hidden while they show
var title: Label # the card's own: small while the steps show, as it was after
var tail: Label # a line under the buttons, out of the way while it says nothing
var page: Control # the screen's own view
var body: Control # what the page holds: its minimum height says how much everything else takes

var _list := VBoxContainer.new()
var _title_was := [] # the title's own look, [variation, alignment], while the steps show


func _init() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 10)
	add_child(_list)
	_list.minimum_size_changed.connect(fit)


func _ready() -> void:
	if page != null:
		page.resized.connect(fit)
		body.minimum_size_changed.connect(fit)


## `steps` in the order that solves it most often; empty puts the status line back
func show_steps(steps: Array) -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	for i in steps.size():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var number := Label.new()
		number.text = "%d." % (i + 1)
		number.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(number)
		var what := Label.new()
		what.text = str(steps[i])
		what.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		what.accessibility_live = AccessibilityServer.LIVE_POLITE
		row.add_child(what)
		_list.add_child(row)
	visible = not steps.is_empty()
	scroll_vertical = 0
	if note != null:
		note.visible = steps.is_empty()
	if title != null and visible != not _title_was.is_empty():
		var look: Array = ["DialogTitle", HORIZONTAL_ALIGNMENT_LEFT] if visible else _title_was
		_title_was = [title.theme_type_variation, title.horizontal_alignment] if visible else []
		title.theme_type_variation = look[0]
		title.horizontal_alignment = look[1]
	if tail != null:
		tail.visible = not visible or tail.text != ""
	fit()


func clear() -> void:
	show_steps([])


## The label of each step, in order
func labels() -> Array[Label]:
	var out: Array[Label] = []
	for row in _list.get_children():
		out.append(row.get_child(1) as Label)
	return out


## The steps as one text, one per line: "" while there is none
func text() -> String:
	var out := PackedStringArray()
	for row in _list.get_children():
		out.append((row.get_child(1) as Label).text)
	return "\n".join(out)


func fit() -> void:
	if not visible:
		return
	var want := _list.get_combined_minimum_size().y
	var h := want
	if page != null and page.size.y > 0.0:
		var others := body.get_combined_minimum_size().y - get_combined_minimum_size().y
		h = minf(want, maxf(MIN_H, page.size.y - others))
		if h + 0.5 < want:
			h = maxf(MIN_H, _peek(h))
	if not is_equal_approx(custom_minimum_size.y, h):
		custom_minimum_size.y = h
	focus_mode = Control.FOCUS_ALL if h + 0.5 < want else Control.FOCUS_NONE


## The tallest height up to `room` that ends halfway through a line: steps that end on a whole line look like all there are
func _peek(room: float) -> float:
	var best := room
	var top := 0.0
	for what in labels():
		var tall := what.get_combined_minimum_size().y
		var gap := float(what.get_theme_constant("line_spacing"))
		var line := (tall + gap) / maxi(1, what.get_line_count())
		for i in what.get_line_count():
			var half := top + line * i + (line - gap) * 0.5
			if half > room:
				return best
			best = half
		top += (what.get_parent() as Control).get_combined_minimum_size().y + _list.get_theme_constant("separation")
	return best


func _gui_input(event: InputEvent) -> void:
	var way := -1 if event.is_action_pressed("ui_up", true) else (1 if event.is_action_pressed("ui_down", true) else 0)
	if way == 0:
		return
	var was := scroll_vertical
	scroll_vertical += way * PAD_STEP
	if scroll_vertical != was: # at an end the press moves the focus on
		accept_event()
