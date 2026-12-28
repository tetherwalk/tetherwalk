# SPDX-License-Identifier: GPL-3.0-or-later

## Small builders shared by every screen, so buttons, labels and cards look and size the same everywhere (the look itself is in
## ui_theme.gd). Kinds of button: "" secondary, "primary" the one main action of a screen, "danger" for deleting.
extends RefCounted

const AndroidPlugin := preload("res://android_plugin.gd")
const UITheme := preload("res://ui_theme.gd")
const SafeFrame := preload("res://safe_frame.gd")
const TouchScroll := preload("res://touch_scroll.gd")
const UIScale := preload("res://ui_scale.gd")
const Lang := preload("res://lang.gd")


const COPIED_S := 2.0 # how long a Copy button says it copied
const HEADING_LONG := 24 # characters
const HEADING_STEP := 24 # font size, the smaller step of a long heading


static func label(text: String, variation := "", wrap := true) -> Label:
	var l := Label.new()
	l.text = text
	if variation != "":
		l.theme_type_variation = variation
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if variation == "HeadingLabel" and text.length() > HEADING_LONG: # a sentence in the large pixel size took three or four lines on a phone
		UITheme.sized(l, HEADING_STEP)
	if variation == "HeadingLabel" and wrap:
		var id := l.get_instance_id() # by id: the label may be gone when the deferred call runs, and a freed one cannot be an argument
		var refit := func(): fit_words_of.call_deferred(id)
		l.resized.connect(refit)
		l.minimum_size_changed.connect(refit) # the text changed
	return l


## The widest piece a wrapped text cannot break (a word, or its part up to a hyphen) at a font size
static func widest_word(text: String, font: Font, px: int) -> float:
	var w := 0.0
	for word in text.replace("\n", " ").replace("-", " ").split(" ", false):
		w = maxf(w, font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x)
	return w


## A wrapped heading whose longest word is wider than its column drew that word past the edge: it steps down until the word fits. For
## one window and one text it only goes down: a size that brings or takes a scroll bar changes the column it was picked for.
static func fit_words(l: Label) -> void:
	if not l.is_inside_tree() or l.size.x < 1.0 or l.has_meta("own_fit"):
		return
	var start: String = l.get_meta("fit_start", str(l.theme_type_variation))
	if l.theme_type_variation not in [start, l.get_meta("fit_now", start)]:
		return # its page draws it in another role now
	l.set_meta("fit_start", start)
	var now := "%s %s" % [l.get_viewport_rect().size, l.text]
	var step: int = l.get_meta("fit_step", 0) if l.get_meta("fit_for", "") == now else 0
	l.set_meta("fit_for", now)
	var font: Font = l.get_theme_font("font", start)
	var full: int = l.get_theme_font_size("font_size", start)
	var sizes := [full, UITheme.sized_px("HeadingLabel", HEADING_STEP), UITheme.sized_px("HeadingLabel", UITheme.MIN_TEXT)]
	while step < 2 and (sizes[step] > full or widest_word(l.text, font, sizes[step]) > l.size.x):
		step += 1
	l.set_meta("fit_step", step)
	if step == 0:
		l.theme_type_variation = start
	else:
		UITheme.sized(l, [0, HEADING_STEP, UITheme.MIN_TEXT][step])
	l.set_meta("fit_now", str(l.theme_type_variation))


static func fit_words_of(id: int) -> void:
	var l := instance_from_id(id) as Label
	if l != null:
		fit_words(l)


## Gives `c` the focus once this frame's layout is done; a screen built again meanwhile took it out of the tree, and it is left alone
static func focus_soon(c: Control) -> void:
	_focus_by_id.call_deferred(c.get_instance_id())


static func _focus_by_id(id: int) -> void:
	var c := instance_from_id(id) as Control
	if c != null and c.is_inside_tree():
		c.grab_focus()


## A drop-down that takes the room it is given and clips the picked text, instead of growing to its longest item (which pushed a phone's page wider than the view)
static func fit_option(o: OptionButton) -> void:
	o.fit_to_longest_item = false
	o.clip_text = true


# Screen reader (Godot's AccessKit): a control with words of its own is read as it is; the others get a name here.

## The spoken name of a control that shows no words of its own (`what`, already translated). A SpinBox's focus goes to the field inside it,
## which takes the same name.
static func speak(c: Control, what: String) -> void:
	c.accessibility_name = what
	if c is SpinBox:
		c.get_line_edit().accessibility_name = what


## A drop-down's own text is its value: it is read as "what it chooses: value". The name follows the value however it is set (select()
## has no signal, but every change of the shown text redraws).
static func speak_option(o: OptionButton, what: String) -> void:
	var say := func():
		var now := what if o.text == "" else "%s: %s" % [what, o.text]
		if o.accessibility_name != now:
			o.accessibility_name = now
	o.draw.connect(say)
	o.item_selected.connect(func(_i: int): say.call())
	say.call()


## Text that appears or changes by itself (a notice, a connection state) is announced when the reader is free. Never for counters.
static func live(c: Control) -> void:
	c.accessibility_live = AccessibilityServer.LIVE_POLITE


## The last text a Copy button put on the clipboard, and the checks' stand-in for Android's plugin: a headless run has neither
static var copied := ""
static var share_stand_in: Object = null


## Android's plugin where it can share a text (null on a desktop, or with an older plugin): a Share button exists only then
static func share_plugin() -> Object:
	var p := share_stand_in
	if p == null and Engine.has_singleton("LocalHotspot"):
		p = Engine.get_singleton("LocalHotspot")
	return p if AndroidPlugin.has(p, "share_text") else null


## A Share button: hands what `value` returns to Android's share sheet; where the sheet does not open, copies it as a Copy button does.
## "Hide codes on screen" copies too: the sheet shows the text it was handed, and a stream would show the sheet.
static func shares(b: Button, value: Callable) -> Button:
	return copies(b, value, func(text: String) -> bool:
		if load("res://ui_prefs.gd").hide_codes(): # load, not preload: nearly every file preloads this one
			return false
		var p := share_plugin()
		return p != null and str(p.call("share_text", text)) == "")


## Every Copy button: puts what `value` returns (asked at the press) on the clipboard and says "Copied" on the button for two seconds,
## announced like a status line. The clipboard is written nowhere else (lang.test.mjs).
static func copies(b: Button, value: Callable, instead := Callable()) -> Button:
	live(b)
	var was := {}
	var timer := Timer.new()
	timer.one_shot = true
	timer.wait_time = COPIED_S
	b.add_child(timer)
	timer.timeout.connect(func():
		b.custom_minimum_size.x = was.width
		b.accessibility_name = was.name
		if b.text == Lang.t("Copied"): # another text set meanwhile stays
			b.text = was.text
		was.clear())
	b.pressed.connect(func():
		var text := str(value.call())
		if instead.is_valid() and instead.call(text):
			return
		copied = text
		DisplayServer.clipboard_set(text)
		if was.is_empty():
			was.merge({"text": b.text, "name": b.accessibility_name, "width": b.custom_minimum_size.x})
			b.custom_minimum_size.x = maxf(b.custom_minimum_size.x, b.size.x) # a shorter word must not move its neighbours
		b.text = Lang.t("Copied")
		if was.name != "":
			b.accessibility_name = b.text
		timer.start())
	return b


static func button(text: String, on_press: Callable, kind := "") -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size.y = UITheme.MIN_BUTTON
	b.pressed.connect(on_press)
	match kind:
		"primary":
			b.theme_type_variation = "PrimaryButton"
		"danger":
			b.theme_type_variation = "DangerButton"
		"chosen":
			b.theme_type_variation = "ChosenButton"
		"ghost":
			b.theme_type_variation = "GhostButton"
		"danger_ghost":
			b.theme_type_variation = "DangerGhostButton"
	on_class(b, func(cls: Dictionary): # in a column of a compact view (or of a page marked by wrap_buttons_in) a button wraps its text; anywhere else it is as wide as its text
		if cls.width == UIScale.COMPACT or _in_wrapping_page(b):
			wrap_in_column(b)
		else:
			unwrap_column(b))
	return b


## Marks a container whose buttons wrap their text in a column whatever the size class (Settings: its page is only 380-450 units wide
## beside the rail on a medium view)
static func wrap_buttons_in(c: Control) -> void:
	c.set_meta("wrap_buttons", true)


static func _in_wrapping_page(b: Control) -> bool:
	var n: Node = b.get_parent()
	while n != null:
		if n.has_meta("wrap_buttons"):
			return true
		n = n.get_parent()
	return false


## Calls fn(cls) once c is in a tree and again whenever its view changes size class (UIScale.size_class: the width class or short): a
## phone turned over, a window dragged across an edge. cls is the size_class dictionary. The layout it builds is a function of cls only,
## so what the player typed or chose stays where it is.
static func on_class(c: Control, fn: Callable) -> void:
	var state := {"key": ""}
	var id := c.get_instance_id() # not c itself: a deferred call that captured a control freed meanwhile is an error in the log
	var run := func():
		var live := instance_from_id(id) as Control
		if live == null or not live.is_inside_tree():
			return
		var cls := UIScale.size_class(live.get_viewport_rect().size)
		var key := "%s/%s" % [cls.width, cls.short]
		if key != state.key:
			state.key = key
			fn.call(cls)
	var hook := func():
		var vp := c.get_viewport()
		if not vp.size_changed.is_connected(run):
			vp.size_changed.connect(run)
		run.call_deferred()
	c.resized.connect(run)
	c.tree_exiting.connect(func():
		var vp := c.get_viewport()
		if vp != null and vp.size_changed.is_connected(run):
			vp.size_changed.disconnect(run))
	if c.is_inside_tree():
		hook.call()
	else:
		c.tree_entered.connect(hook)


## The size class of the view c is in (empty width class names: compact, medium, expanded, large, xlarge)
static func class_of(c: Control) -> Dictionary:
	return UIScale.size_class(c.get_viewport_rect().size)


## A compact or a short view (a phone upright or sideways) draws the small title bar : Back and the title in one
## 56-unit bar.
static func is_bar(cls: Dictionary) -> bool:
	return cls.width == UIScale.COMPACT or cls.short


## The header of a screen that opens over another (Saves, Route guide): Back and the title. A bar on a phone (the title in the heading
## size, left, wrapping to a second line rather than widening the page); on a wider screen the title centred at 40 units opposite Back.
static func sub_header(back: Button, title: Label) -> Control:
	var head := HBoxContainer.new()
	head.add_child(back)
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER # its own height beside a title in two lines
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.custom_minimum_size.x = 0.0
	title.set_meta("own_fit", true) # sized here, beside Back
	head.add_child(title)
	var balance := Control.new() # keeps the title centred opposite the Back button
	head.add_child(balance)
	var last := {"for": "", "steps": 0}
	var restyle := func(kind: String, px: int): # px 0 = the kind's own size
		var want := kind if px == 0 else "%s%d" % [kind, px]
		if title.theme_type_variation == want:
			return
		# A size may change the row it was picked for (a title in two lines brings a scroll bar, which narrows the page): the same view
		# and title that keep changing it stay as they are: going round for ever fills the message queue and takes the app down
		var now := "%s %s" % [head.get_viewport_rect().size, title.text]
		last.steps = int(last.steps) + 1 if last["for"] == now else 0
		last["for"] = now
		if int(last.steps) > 12:
			return
		title.remove_meta("ui_size_base")
		title.theme_type_variation = kind
		if px != 0:
			UITheme.sized(title, px)
	var fit_balance := func():
		if not is_instance_valid(head) or not head.is_inside_tree():
			return
		# The empty block opposite Back keeps the title centred; where the title (48 units, its longest word) would not fit with it, it
		# goes (the title grew from 40 to 48 and a long word in German or Italian filled a 720-unit window)
		var view := head.get_viewport_rect().size
		var wide := not is_bar(UIScale.size_class(view))
		var row_w := minf(SafeFrame.rect(view).size.x, head.size.x) if head.size.x > 1.0 else SafeFrame.rect(view).size.x # the row as laid out: a page can be narrower than the safe frame
		var room := row_w - back.get_combined_minimum_size().x - 24.0 # the separation twice: the empty balance block counts as a child
		title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # never off: the title's own width would then widen the row it is measured against
		var kind := "TitleLabel" if wide else "HeadingLabel"
		var font: Font = title.get_theme_font("font", kind)
		var full := 0.0
		if wide: # a title that does not fit beside Back steps down (48, 40, 32) before it wraps
			var base := title.get_theme_font_size("font_size", "TitleLabel")
			var px := base
			for step: int in [base, base * 5 / 6, base * 2 / 3]:
				px = step
				full = font.get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, step).x
				if full + 4.0 <= room:
					break
			restyle.call(kind, 0 if px == base else px)
		if not wide: # On a bar the title takes what Back leaves; a word that does not fit steps down a size (24, then 20) instead of breaking mid-word
			# Each step is measured at the size it draws at, never scaled from the one in force: a font need not scale evenly, and a word that
			# fits when measured small and does not when measured large would alternate between the two without end
			var pick := 20
			for px: int in [0, 24, 20]:
				var fs: int = title.get_theme_font_size("font_size", kind) if px == 0 else UITheme.sized_px(kind, px)
				var lines := font.get_multiline_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, room, fs).y / font.get_height(fs)
				if widest_word(title.text, font, fs) <= room and (px == 20 or lines < 2.5): # and in two lines: five of them took a third of a phone
					pick = px
					break
			restyle.call(kind, pick)
		balance.custom_minimum_size.x = 120.0 if wide and full + 120.0 <= room else 0.0 # else the title is centred in what Back leaves
	on_class(head, func(cls: Dictionary):
		var bar := is_bar(cls)
		title.theme_type_variation = "HeadingLabel" if bar else "TitleLabel"
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if bar else HORIZONTAL_ALIGNMENT_CENTER
		title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		head.add_theme_constant_override("separation", 12) # a long title keeps off Back and its focus ring
		fit_balance.call())
	head.resized.connect(fit_balance)
	return head


## A button that fills the width of a column wraps its text instead of widening the column; never narrower than its longest word.
static func wrap_in_column(b: Button) -> void:
	var in_column: bool = b.get_parent() is VBoxContainer or (b.get_parent() is BoxContainer and (b.get_parent() as BoxContainer).vertical) # a row's buttons set one under the other (lobby_layout.gd) are a column too
	if not in_column or (b.size_flags_horizontal & Control.SIZE_FILL) == 0 or b.autowrap_mode != TextServer.AUTOWRAP_OFF:
		return
	var font: Font = b.get_theme_font("font")
	var fs := b.get_theme_font_size("font_size")
	var widest := 0.0
	for word in b.text.split(" ", false):
		widest = maxf(widest, font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	b.set_meta("unwrapped_min_x", b.custom_minimum_size.x)
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.custom_minimum_size.x = maxf(b.custom_minimum_size.x, widest + b.get_theme_stylebox("normal").get_minimum_size().x)


## A button that wraps its text keeps every word whole: its minimum width is the longest word (in the font it draws with now) plus its
## box, never below base_x. Full pixel draws the wide pixel face, where "Recommended" is wider than the 150-unit card it used to sit in
## and the wrap broke it mid-word. An icon beside the text counts too. Call it again when the text changes; the look is followed
## alone: a button measured before the app's theme reached it had the least width of Godot's own narrower font and box.
static func keep_words_whole(b: Button, base_x := 0.0) -> void:
	var first := not b.has_meta("whole_words")
	b.set_meta("whole_words", base_x)
	if first:
		var id := b.get_instance_id() # not b itself: it may be freed before the deferred call
		var again := func():
			var live := instance_from_id(id) as Button
			if live != null and live.autowrap_mode != TextServer.AUTOWRAP_OFF: # off again when a phone is turned sideways
				keep_words_whole(live, live.get_meta("whole_words"))
		b.theme_changed.connect(func(): again.call_deferred()) # the signal comes before the button drops its old font and box
	var font: Font = b.get_theme_font("font")
	var fs := b.get_theme_font_size("font_size")
	var widest := 0.0
	for word in b.text.replace("\n", " ").split(" ", false):
		widest = maxf(widest, font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	if b.icon != null:
		widest += b.icon.get_width() + b.get_theme_constant("h_separation")
	b.custom_minimum_size.x = maxf(base_x, ceilf(widest + b.get_theme_stylebox("normal").get_minimum_size().x))


## Undoes wrap_in_column when the view stops being compact (a phone turned sideways)
static func unwrap_column(b: Button) -> void:
	if b.has_meta("unwrapped_min_x"):
		b.autowrap_mode = TextServer.AUTOWRAP_OFF
		b.custom_minimum_size.x = b.get_meta("unwrapped_min_x")
		b.remove_meta("unwrapped_min_x")


static func edit(placeholder := "", text := "") -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.text = text
	e.custom_minimum_size.y = UITheme.MIN_BUTTON
	return e


## What a scrolling list leaves free around its controls: a scroll cuts whatever is outside it, and the focus ring (at most 5 units, in
## high contrast) is drawn outside its control
const RING_ROOM := 6


static func margin(c: Control, units: int) -> MarginContainer:
	var m := MarginContainer.new()
	for side in ["left", "top", "right", "bottom"]:
		m.add_theme_constant_override("margin_" + side, units)
	m.add_child(c)
	return m


## A block of text (or any control) that never grows past max_width: it keeps the left edge and leaves the rest empty.
static func capped(c: Control, max_width: float) -> Control:
	var m := MarginContainer.new()
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.add_child(c)
	m.resized.connect(func(): m.add_theme_constant_override("margin_right", int(maxf(0.0, m.size.x - max_width))))
	return m


## A bar that never grows past max_width and stays in the middle of what holds it, over or under a page of that width.
static func centred(c: Control, max_width: float) -> Control:
	var m := MarginContainer.new()
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.add_child(c)
	m.resized.connect(func():
		var side := int(maxf(0.0, m.size.x - max_width) / 2.0)
		m.add_theme_constant_override("margin_left", side)
		m.add_theme_constant_override("margin_right", side))
	return m


## A field whose placeholder only repeats what a label near it says (or whose example is not worth a line of its own): the placeholder
## shows while the field is wide enough for all of it; when it would be cut, `short` takes its place if that one fits, else none shows.
static func placeholder_or_nothing(e: LineEdit, short := "") -> void:
	var texts := [e.placeholder_text, short]
	e.resized.connect(func():
		var room := e.size.x - e.get_theme_stylebox("normal").get_minimum_size().x
		var font := e.get_theme_font("font")
		var px := e.get_theme_font_size("font_size")
		var shown := ""
		for t: String in texts:
			if font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x <= room:
				shown = t
				break
		if e.placeholder_text != shown:
			e.placeholder_text = shown)


# Components. Every one reads tokens through its type variation in ui_theme.gd.

## Makes `b` one pick of a group of toggles (give it a ButtonGroup): the chosen one has an accent border and a tick, so it does not rely
## on colour alone. Returns b.
static func choice_toggle(b: Button) -> Button:
	b.toggle_mode = true
	b.theme_type_variation = "ChoiceButton"
	var mark := func(_x: Variant = null): b.icon = UITheme.tick(b.button_pressed)
	b.toggled.connect(mark)
	b.theme_changed.connect(mark) # another theme, another tick colour (not UITheme.bind: a caller may bind the button itself)
	mark.call()
	return b


## A switch: a 44x24 track and thumb. Pass the text for a labelled row (the row is the touch target), or "" for the bare control.
static func switch(text := "", on := false, on_toggle := Callable()) -> CheckButton:
	var s := CheckButton.new()
	s.theme_type_variation = "SwitchButton"
	s.text = text
	s.button_pressed = on
	s.custom_minimum_size.y = UITheme.MIN_BUTTON
	if on_toggle.is_valid():
		s.toggled.connect(on_toggle)
	return s


## A slider with its value: returns the row [HBox] (children: slider named "slider", value chip named "value"). The chip shows
## fmt.call(value) when fmt is valid, else the value as a number. The slider's track is 4 units, its thumb 20, its row 56 tall.
static func slider(min_v: float, max_v: float, value: float, step := 1.0, on_change := Callable(), fmt := Callable()) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.custom_minimum_size.y = UITheme.MIN_BUTTON
	var sl := HSlider.new()
	sl.name = "slider"
	sl.min_value = min_v
	sl.max_value = max_v
	sl.step = step
	sl.value = value
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sl.custom_minimum_size.y = 28
	var chip := label("", "ValueChip", false)
	chip.name = "value"
	chip.custom_minimum_size.x = 48
	chip.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var show := func(v: float):
		chip.text = str(fmt.call(v)) if fmt.is_valid() else (str(int(snappedf(v, step))) if is_equal_approx(step, roundf(step)) else str(snappedf(v, step)))
	show.call(value)
	sl.value_changed.connect(func(v: float):
		show.call(v)
		if on_change.is_valid():
			on_change.call(v))
	row.add_child(sl)
	row.add_child(chip)
	return row


## A badge: a short word in a 1-unit edge, no fill. tone: "" text, "success", "warning", "danger" or "info" (the status token colours
## the text and the badge also carries the word, so the colour is never the only signal).
static func badge(text: String, tone := "") -> PanelContainer:
	var b := PanelContainer.new()
	b.theme_type_variation = "BadgePanel"
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var kind := "BadgeText" if tone == "" else "Badge" + tone.capitalize()
	b.add_child(label(text, kind, false))
	return b


## A list row: one 56-unit tall touch target holding a title, an optional caption under it and an optional trailing control (a badge,
## a chevron). Returns the Button; its parts are named "title", "caption" and "trailing". Selecting calls on_press.
static func list_row(title: String, caption := "", on_press := Callable(), trailing: Control = null, footer := "") -> Button:
	var b := Button.new()
	b.theme_type_variation = "ListRowButton"
	b.custom_minimum_size.y = UITheme.MIN_BUTTON
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	speak(b, title) # the row's words are labels inside it
	b.accessibility_description = "\n".join([caption, footer].filter(func(s): return s != ""))
	if on_press.is_valid():
		b.pressed.connect(on_press)
	var hb := BoxContainer.new() # a line; SavesScreen.stack_row turns it into a column where the buttons leave the words no room
	hb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_theme_constant_override("separation", 12)
	if footer == "":
		b.add_child(hb)
	else: # a line under the whole row, as wide as it: under the title it would share the width with the buttons
		var stack := VBoxContainer.new()
		stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		stack.alignment = BoxContainer.ALIGNMENT_CENTER
		stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stack.add_theme_constant_override("separation", 4)
		b.add_child(stack)
		stack.add_child(hb)
		var line := label(footer, "CaptionLabel", false)
		line.name = "footer"
		line.clip_text = true
		line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stack.add_child(line)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.add_theme_constant_override("separation", 0)
	hb.add_child(col)
	var t := label(title, "RowTitleLabel", false)
	t.name = "title"
	t.clip_text = true
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS # a name that does not fit ends in "…", not in half a letter
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(t)
	if caption != "":
		var c := label(caption, "CaptionLabel", false)
		c.name = "caption"
		c.clip_text = true
		c.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(c)
	if trailing != null:
		trailing.name = "trailing"
		trailing.mouse_filter = Control.MOUSE_FILTER_IGNORE if trailing is Label or trailing is PanelContainer else trailing.mouse_filter
		trailing.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hb.add_child(trailing)
		# The buttons inside the row (an overflow "...", Play again) lie within the row's own rectangle, where the engine's geometric
		# focus search does not look: the d-pad's right and left are chained by hand, row -> first button -> next, and back.
		var chain: Array = [b]
		chain.append_array([trailing] if trailing is BaseButton else trailing.get_children().filter(func(c): return c is BaseButton and c.focus_mode != Control.FOCUS_NONE))
		for c in chain.slice(1): # "Load", "...": the same words on every row, so each one says whose it is
			if c is Button:
				speak(c, "%s: %s" % [c.tooltip_text if c.tooltip_text != "" else c.text, title])
		for i in range(1, chain.size()):
			chain[i - 1].focus_neighbor_right = chain[i - 1].get_path_to(chain[i])
			chain[i].focus_neighbor_left = chain[i].get_path_to(chain[i - 1])
	return b


## An empty state: an icon, a title, one line of help and at most one action (a primary button), centred. Parts: "icon", "title",
## "help", "action".
static func empty_state(title: String, help := "", action_text := "", on_action := Callable()) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 8)
	var icon := TextureRect.new()
	icon.name = "icon"
	icon.texture = UITheme.empty_icon()
	icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	icon.custom_minimum_size = Vector2(0, 40)
	box.add_child(icon)
	var t := label(title, "RowTitleLabel")
	t.name = "title"
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(t)
	if help != "":
		var h := label(help, "CaptionLabel")
		h.name = "help"
		h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(h)
	if action_text != "":
		var a := button(action_text, on_action if on_action.is_valid() else func(): pass, "primary")
		a.name = "action"
		a.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		box.add_child(a)
	return box


## A titled panel: returns [panel, box]. Put the content in box.
static func card(title: String, variation := "") -> Array:
	var panel := PanelContainer.new()
	if variation != "":
		panel.theme_type_variation = variation
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var box := VBoxContainer.new()
	panel.add_child(box)
	if title != "":
		box.add_child(label(title, "HeadingLabel"))
	return [panel, box]


## One option of the Settings in its own box (ui_theme.gd OptionBox): returns the column that holds its name and its controls; the
## box itself is that column's parent, and is what is added to the page. A card of several controls of one thing is one box.
static func option_box(parent: Node = null) -> VBoxContainer:
	var box := PanelContainer.new()
	box.theme_type_variation = "OptionBox"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	box.add_child(col)
	if parent != null:
		parent.add_child(box)
	return col


## The name of an option (the bold face)
static func option_name(text: String, wrap := true) -> Label:
	return label(text, "OptionName", wrap)


## The portal's "i" button. It opens the one dialog with
## the explanation; the button is a touch target of the same floor as every other (UITheme.MIN_BUTTON).
static func info_button(title: String, text: String) -> Button:
	var b := button("i", func(): choice(title, text, [{"text": load("res://lang.gd").t("OK"), "kind": "primary", "cancel": true}], {"name": "info_dialog"}))
	b.name = "info_button"
	speak(b, load("res://lang.gd").t("About %s") % title)
	b.accessibility_description = text
	b.custom_minimum_size = Vector2(UITheme.MIN_BUTTON, UITheme.MIN_BUTTON)
	b.tooltip_text = text
	b.size_flags_horizontal = Control.SIZE_SHRINK_END
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER # square in a tall row too
	return b


## The mark of a part of the release that is still experimental (achievements, controllers, the OBS view and the streamer panel): the
## short word "Experimental" and an "i" button that says what it means for that feature (no inline explanation). `what` is the explanation,
## already translated by the caller (a literal Lang.t, so lang.mjs finds it). One row, never wider than its two small parts.
static func experimental_tag(what: String) -> HBoxContainer:
	var Lang := load("res://lang.gd")
	var row := HBoxContainer.new()
	row.name = "experimental_tag"
	row.add_theme_constant_override("separation", 8)
	var l := label(Lang.t("Experimental"), "TagLabel", false)
	l.name = "experimental_label"
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(l)
	row.add_child(info_button(Lang.t("Experimental"), what))
	return row


## The mark of a machine-made translation (French, German, Italian): the words "Machine translation" and an "i" button that says what it
## means and how to report a wrong text. Same shape as experimental_tag. `what` is the explanation, already translated by the caller.
static func machine_tag(what: String) -> HBoxContainer:
	var Lang := load("res://lang.gd")
	var row := HBoxContainer.new()
	row.name = "machine_tag"
	row.add_theme_constant_override("separation", 8)
	var l := label(Lang.t("Machine translation"), "TagLabel") # wraps: German is long on a phone
	l.name = "machine_label"
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(l)
	row.add_child(info_button(Lang.t("Machine translation"), what))
	return row


## Makes a ScrollContainer scroll by dragging from anywhere in it, buttons and sliders included (touch_scroll.gd). Every scrolling
## list in the portal goes through this; call it once, after the container's contents are added (it becomes the last child).
static func touch_scroll(scroll: ScrollContainer) -> void:
	scroll.add_child(TouchScroll.new())


## The page scrolls to the control that takes the focus, from its first layout on. Before it the scroll is 0 high: a focus given while
## a screen opens (gamepad.gd focus) scrolled a control at the very top out of view, and the page opened with its title and Back cut.
static func follow_focus(scroll: ScrollContainer) -> void:
	scroll.resized.connect(func():
		await scroll.get_tree().process_frame # the page's own controls take their places in this frame
		if not is_instance_valid(scroll) or not scroll.is_inside_tree():
			return
		scroll.follow_focus = true
		var f := scroll.get_viewport().gui_get_focus_owner()
		if f != null and scroll.is_ancestor_of(f):
			scroll.ensure_control_visible(f), CONNECT_ONE_SHOT)


## A screen: the safe frame around a scrolling page of a limited width, centred. Returns [frame, page]; the page is a VBox. The page
## is the scroll's width less `inset` (24 units; compact_inset on a compact width, where every unit counts) and at most max_width: a
## screen that changes its cap per size class calls set_page_width.
static func page(max_width := 1040, compact_inset := 24) -> Array:
	var frame := SafeFrame.new()
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	follow_focus(scroll) # a controller moves the focus: the page scrolls to it
	frame.add_child(scroll)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(center)
	var box := VBoxContainer.new()
	center.add_child(box)
	# A page first laid out narrow is tall (its texts wrap); once it widens, the scroll may keep that height and the page would sit in
	# the middle of it, with a gap on top. So the scroll sorts again whenever the page's own minimum changes.
	center.minimum_size_changed.connect(func(): scroll.queue_sort.call_deferred())
	box.set_meta("max_width", max_width)
	box.set_meta("compact_inset", compact_inset)
	scroll.resized.connect(func(): fit_page(box))
	# Shrinking: the scroll cannot get narrower than the page's own minimum, so on a view change the minimum is let go first and
	# the width is taken again once the layout has settled
	var refit := func():
		box.custom_minimum_size.x = 0.0
		for i in 2:
			if not is_instance_valid(scroll) or not scroll.is_inside_tree(): # the page closed meanwhile
				return
			await scroll.get_tree().process_frame
		if is_instance_valid(box):
			fit_page(box)
	scroll.tree_entered.connect(func(): scroll.get_viewport().size_changed.connect(refit))
	scroll.tree_exiting.connect(func(): scroll.get_viewport().size_changed.disconnect(refit))
	box.add_theme_constant_override("separation", 16)
	touch_scroll(scroll)
	return [frame, box]


static func fit_page(box: VBoxContainer) -> void:
	var scroll := box.get_parent().get_parent() as ScrollContainer
	if scroll == null or not scroll.is_inside_tree():
		return
	var compact: bool = UIScale.size_class(scroll.get_viewport_rect().size).width == UIScale.COMPACT
	var inset: float = box.get_meta("compact_inset") if compact else 24.0
	box.custom_minimum_size.x = clampf(scroll.size.x - inset, 280, box.get_meta("max_width"))


## A page whose cap depends on the size class (the lobby: 640 on a tablet upright, 1040 with two columns, 1400 with three)
static func set_page_width(box: VBoxContainer, max_width: float) -> void:
	box.set_meta("max_width", max_width)
	fit_page(box)


static func choice(title: String, body: String, actions: Array, opts := {}) -> Control:
	return load("res://choice_dialog.gd").open(title, body, actions, opts)


## The system's "open a file" dialog (on Android, the document picker), added under `parent`. `filter_text` is "*.ext ; Name"; a
## cancelled dialog calls nothing.
static func native_open(parent: Node, filter_text: String, on_path: Callable) -> void:
	var d := FileDialog.new()
	d.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	d.access = FileDialog.ACCESS_FILESYSTEM
	if not OS.has_feature("android"): # Android's picker filters by MIME type, and these files have none
		d.filters = PackedStringArray([filter_text])
	d.use_native_dialog = true
	_show_file_dialog(parent, d, on_path)


## The system's "save a file" dialog (on Android, the document picker), as native_open
static func native_save(parent: Node, file_name: String, on_path: Callable) -> void:
	var d := FileDialog.new()
	d.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	d.access = FileDialog.ACCESS_FILESYSTEM
	d.current_file = file_name
	d.use_native_dialog = true
	_show_file_dialog(parent, d, on_path)


# The ones closed before leave the tree here: they stayed there hidden, one more each time a file was asked for. The last one stays
# until the next, so whoever just closed it can still look at it.
static func _show_file_dialog(parent: Node, d: FileDialog, on_path: Callable) -> void:
	for old in parent.get_children():
		if old is FileDialog and not old.visible:
			old.queue_free()
	d.file_selected.connect(on_path)
	parent.add_child(d)
	d.popup_centered_ratio(0.7)


## Back, Esc, B or the Android back button: the cancel action of the dialog showing (a notice's only button). True when there was one.
## window: the seat's own window (a node inside it); omitted, the first one showing
static func dialog_back(window: Node = null) -> bool:
	if load("res://option_sheet.gd").back(window): # a drop-down's list opened by a touch
		return true
	return load("res://choice_dialog.gd").back(window)


# A drop-down whose list can outgrow the screen scrolls instead of running off it. Godot's PopupMenu scrolls only when its
# window has a maximum size, so each time it opens the maximum becomes the view's height (less a margin) and its width.
const POPUP_MARGIN := 16.0


## And on a touch screen the popup is not used at all: a tap opens option_sheet.gd (a scrolling list that a drag scrolls and a
## tap picks from); a mouse, a keyboard and a game pad keep the popup. Every OptionButton of the portal goes through here.
static func scroll_popup(opt: OptionButton) -> void:
	load("res://option_sheet.gd").attach(opt) # load, not preload: option_sheet.gd uses UI too
	var pm := opt.get_popup()
	pm.about_to_popup.connect(func() -> void:
		var view := opt.get_viewport().get_visible_rect().size
		pm.max_size = Vector2i(int(view.x - POPUP_MARGIN), int(view.y - POPUP_MARGIN)))
