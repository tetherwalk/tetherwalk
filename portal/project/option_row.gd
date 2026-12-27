# SPDX-License-Identifier: GPL-3.0-or-later

## The one option row "option row"): every Settings page builds its rows here, whether the option is a save-file
## rule (settings.gd), a preference of this device (touch, controller, partner, overlays, extras, sound, streamer panel) or a [ui] key.
## 
##   label (body) · scope badge · info button (the description: no inline explanations) · Reset (only while the value differs)
##   the control: check box, drop-down, or - [slider] + with a value chip
##   one reason line at full text contrast when the row cannot be changed (never dimmed with modulate)
## 
## build(spec) takes a plain Dictionary and returns the handle {node, show, reset, ctl, ...}; it knows nothing about where the value is
## stored: spec.commit(value) is called when the person changes it (a slider commits when the finger lifts), handle.show.call(value)
## puts a value on show without committing it.
## 
## spec keys (strings already translated by the caller, so lang.mjs finds the literals there):
##   id, kind ("bool" | "choice" | "number" | "pick"), label, default
##   desc        the description behind the info button ("" for none)
##   scope       the badge text ("" for none); scope_name = the node name of the badge (default "badge_<id>")
##   values      choice: [[value, shown text], ...]
##   icon_of     choice, optional: Callable(value) -> Texture2D, the sample drawn beside each choice and on the closed control
##   min, max, step, fmt (Callable value -> text of the chip), clamp (Callable value -> value, default identity), on_min
##               number; on_min is a number that is "off" at min and otherwise at least on_min (settings.gd leash_tiles): the minus
##               button from the lowest "on" step goes to min, never through the values in between
##               pick: a button that shows fmt(value) and runs open() (the caller's list; it commits the choice itself)
##   commit      Callable(value)
extends RefCounted

const UI := preload("res://ui.gd")
const Lang := preload("res://lang.gd")
const UITheme := preload("res://ui_theme.gd")

const CHIP_WIDTH := 88.0


static func build(spec: Dictionary) -> Dictionary:
	var id: String = spec.id
	var kind: String = spec.kind
	var default: Variant = spec.get("default")
	var commit: Callable = spec.commit
	var card := UI.option_box()
	var node: Control = card.get_parent()
	node.name = "opt_" + id
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	card.add_child(top)
	var h := {"node": node, "body": card, "busy": false, "locked": false, "ctl": null, "controls": [], "spec": spec}
	var title: Label = null
	if kind == "bool":
		var cb := CheckBox.new()
		cb.name = "ctl_" + id
		cb.theme_type_variation = "OptionCheck"
		cb.text = spec.label
		cb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.toggled.connect(func(on: bool): commit.call(on))
		top.add_child(cb)
		cb.accessibility_description = spec.get("desc", "")
		h.ctl = cb
		h.controls.append(cb)
	else:
		title = UI.option_name(spec.label)
		title.name = "label_" + id
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top.add_child(title)
	var desc: String = spec.get("desc", "")
	if desc != "":
		var info := UI.info_button(spec.label, desc)
		info.name = "info_" + id
		info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		top.add_child(info)
	var reset := UI.button(Lang.t("Reset"), func(): commit.call(default))
	reset.name = "reset_" + id
	UI.speak(reset, "%s: %s" % [Lang.t("Reset"), spec.label])
	reset.hide()
	top.add_child(reset)
	var scope: String = spec.get("scope", "")
	if scope != "": # on its own line: a badge beside the label and two buttons does not fit a small phone
		var badge := UI.label(scope, "DimLabel", true)
		badge.name = spec.get("scope_name", "badge_" + id)
		card.add_child(badge)
	h.reset = reset
	var differs := func(v: Variant) -> bool:
		if kind == "number" or kind == "pick":
			return not is_equal_approx(float(v), float(default))
		return v != default
	h.differs = differs
	if kind == "choice":
		var opt := OptionButton.new()
		UI.scroll_popup(opt)
		opt.name = "ctl_" + id
		opt.custom_minimum_size.y = UITheme.MIN_BUTTON
		opt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # a long choice wraps: otherwise it widens the whole page past the screen
		opt.clip_text = true
		opt.fit_to_longest_item = false
		var values: Array = spec.values
		for i in values.size():
			opt.add_item(values[i][1], i)
			if spec.has("icon_of"):
				opt.set_item_icon(i, spec.icon_of.call(values[i][0]))
		opt.item_selected.connect(func(i: int): commit.call(values[i][0]))
		UI.speak_option(opt, spec.label)
		opt.accessibility_description = desc
		card.add_child(opt)
		h.ctl = opt
		h.controls.append(opt)
		h.show = func(v: Variant):
			for i in values.size():
				if values[i][0] == v:
					opt.select(i)
			reset.visible = differs.call(v) and not h.locked
	elif kind == "pick":
		var pick := UI.button("", func(): spec.open.call())
		pick.name = "ctl_" + id
		pick.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		pick.accessibility_description = desc
		card.add_child(pick)
		h.ctl = pick
		h.controls.append(pick)
		var shown: Callable = spec.fmt
		h.show = func(v: Variant):
			pick.text = shown.call(v)
			UI.speak(pick, "%s: %s" % [title.text, pick.text])
			reset.visible = differs.call(v) and not h.locked
	elif kind == "number":
		var clamp_fn: Callable = spec.get("clamp", func(v): return v)
		var fmt: Callable = spec.get("fmt", func(v): return str(v))
		var step: float = float(spec.step)
		var lo: float = float(spec.min)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var minus := UI.button("-", func(): pass)
		var plus := UI.button("+", func(): pass)
		minus.name = "minus_" + id
		plus.name = "plus_" + id
		minus.custom_minimum_size.x = UITheme.MIN_BUTTON
		plus.custom_minimum_size.x = UITheme.MIN_BUTTON
		var slider := HSlider.new()
		slider.name = "ctl_" + id
		slider.scrollable = false # a wheel or two-finger scroll over it scrolls the page, never the value
		slider.min_value = spec.min
		slider.max_value = spec.max
		slider.step = spec.step
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		slider.custom_minimum_size.y = 40
		UI.speak(minus, Lang.t("Decrease %s") % spec.label)
		UI.speak(plus, Lang.t("Increase %s") % spec.label)
		UI.speak(slider, spec.label)
		slider.accessibility_description = desc
		var chip := UI.label("", "", false)
		chip.name = "chip_" + id
		chip.custom_minimum_size.x = CHIP_WIDTH
		chip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # a long chip ("stays until answered or dismissed") wraps in its column: it never widens the page
		chip.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		chip.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(minus)
		row.add_child(slider)
		row.add_child(plus)
		row.add_child(chip)
		card.add_child(row)
		var say := func(v: float): chip.text = fmt.call(clamp_fn.call(v))
		# a drag commits when the finger lifts (every tick would save the cfg and tell the game); the buttons and a key commit at once
		slider.drag_started.connect(func(): h.busy = true)
		slider.drag_ended.connect(func(moved: bool):
			h.busy = false
			if moved:
				commit.call(clamp_fn.call(slider.value)))
		slider.value_changed.connect(func(v: float):
			say.call(v)
			if not h.busy:
				commit.call(clamp_fn.call(v)))
		minus.pressed.connect(func(): slider.value = step_target(spec, slider.value, -step))
		plus.pressed.connect(func(): slider.value = step_target(spec, slider.value, step))
		h.ctl = slider
		h.controls.append_array([minus, slider, plus])
		h.chip = chip
		h.show = func(v: Variant):
			slider.set_value_no_signal(float(v))
			say.call(float(v))
			reset.visible = differs.call(v) and not h.locked
	if kind == "bool":
		h.show = func(v: Variant):
			h.ctl.set_pressed_no_signal(v == true)
			reset.visible = differs.call(v) and not h.locked
	# h holds closures that capture h (and spec.commit reaches it through the caller): a reference cycle that outlives the node and
	# is reported as leaked resources at exit. Erasing the closure and the spec when the card leaves the tree breaks it; the rest of h
	# (page, entry, node...) stays, because a page rebuild still reads the old rows while it removes the old cards.
	node.tree_exited.connect(func():
		h.erase("show")
		h.erase("spec"))
	return h


## Where a step button sends the slider from `value`. A number with on_min is off at min and otherwise at least on_min: stepping down
## from the lowest "on" value goes to min (off), not to a value in between, which the clamp would push back up (the leash's minus from
## 2 went to 6 before this).
static func step_target(spec: Dictionary, value: float, delta: float) -> float:
	var target := value + delta
	if spec.has("on_min") and delta < 0.0 and target > float(spec.min) and target < float(spec.on_min):
		return float(spec.min)
	return target


## The one reason line of a row that cannot be changed (or that the person should know about): full text contrast, never modulate
static func add_reason(h: Dictionary, text: String, node_name: String) -> Label:
	var l := UI.label(text)
	l.name = node_name
	h.body.add_child(l)
	return l


## The row stops answering: its controls are disabled and the Reset button hides. Nothing is dimmed; the reason line says why.
static func lock(h: Dictionary) -> void:
	h.locked = true
	h.reset.hide()
	for c in h.controls:
		if c is BaseButton:
			c.disabled = true
		elif c is Slider:
			c.editable = false
