# SPDX-License-Identifier: GPL-3.0-or-later

## Small builders shared by every screen, so buttons, labels and cards look and size the same everywhere (the look itself is in
## ui_theme.gd). Kinds of button: "" secondary, "primary" the one main action of a screen, "danger" for deleting.
extends RefCounted

const UITheme := preload("res://ui_theme.gd")
const SafeFrame := preload("res://safe_frame.gd")
const TouchScroll := preload("res://touch_scroll.gd")
const UIScale := preload("res://ui_scale.gd")


static func label(text: String, variation := "", wrap := true) -> Label:
	var l := Label.new()
	l.text = text
	if variation != "":
		l.theme_type_variation = variation
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


## A drop-down that takes the room it is given and clips the picked text, instead of growing to its longest item (which pushed a phone's page wider than the view)
static func fit_option(o: OptionButton) -> void:
	o.fit_to_longest_item = false
	o.clip_text = true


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
	var run := func():
		if not is_instance_valid(c) or not c.is_inside_tree():
			return
		var cls := UIScale.size_class(c.get_viewport_rect().size)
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
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.custom_minimum_size.x = 0.0
	head.add_child(title)
	var balance := Control.new() # keeps the title centred opposite the Back button
	head.add_child(balance)
	var fit_balance := func():
		if not is_instance_valid(head) or not head.is_inside_tree():
			return
		# The empty block opposite Back keeps the title centred; where the title (48 units, its longest word) would not fit with it, it
		# goes (the title grew from 40 to 48 and a long word in German or Italian filled a 720-unit window)
		var need := 0.0
		var font: Font = title.get_theme_font("font")
		var fs := title.get_theme_font_size("font_size")
		for word in title.text.split(" ", false):
			need = maxf(need, font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
		var view := head.get_viewport_rect().size
		var wide := not is_bar(UIScale.size_class(view))
		var full := font.get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var room := SafeFrame.rect(view).size.x - back.get_combined_minimum_size().x - 16.0
		title.autowrap_mode = TextServer.AUTOWRAP_OFF if wide and full + 120.0 <= room else TextServer.AUTOWRAP_WORD_SMART
		if not wide: # On a bar the title takes what Back leaves; a word that does not fit steps down a size (24, then 20) instead of breaking mid-word
			var row_w := minf(SafeFrame.rect(view).size.x, head.size.x) if head.size.x > 1.0 else SafeFrame.rect(view).size.x # the row as laid out: a page can be narrower than the safe frame
			var avail := row_w - back.get_combined_minimum_size().x - 24.0 # the separation twice (the empty balance block counts as a child) and a little slack
			var full_need := need * float(title.get_theme_font_size("font_size", "HeadingLabel")) / maxf(1.0, float(fs)) # the longest word at the bar's own size
			var pick := 0
			if full_need > avail:
				pick = 20
				for px in [24, 20]:
					if full_need * float(px) / 32.0 <= avail:
						pick = px
						break
			var want := "HeadingLabel" if pick == 0 else "HeadingLabel%d" % pick
			if title.theme_type_variation != want:
				title.theme_type_variation = "HeadingLabel"
				if pick != 0:
					UITheme.sized(title, pick)
		balance.custom_minimum_size.x = 120.0 if wide and need + back.get_combined_minimum_size().x + 120.0 + 16.0 <= SafeFrame.rect(view).size.x else 0.0
	on_class(head, func(cls: Dictionary):
		var bar := is_bar(cls)
		title.theme_type_variation = "HeadingLabel" if bar else "TitleLabel"
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if bar else HORIZONTAL_ALIGNMENT_CENTER
		title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		head.add_theme_constant_override("separation", 12 if bar else 8)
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
## and the wrap broke it mid-word. Call it again when the text or the look changes (UITheme.bind does the second).
static func keep_words_whole(b: Button, base_x := 0.0) -> void:
	var font: Font = b.get_theme_font("font")
	var fs := b.get_theme_font_size("font_size")
	var widest := 0.0
	for word in b.text.replace("\n", " ").split(" ", false):
		widest = maxf(widest, font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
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


## A block of text (or any control) that never grows past max_width: it keeps the left edge and leaves the rest empty.
static func capped(c: Control, max_width: float) -> Control:
	var m := MarginContainer.new()
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.add_child(c)
	m.resized.connect(func(): m.add_theme_constant_override("margin_right", int(maxf(0.0, m.size.x - max_width))))
	return m


## A field whose placeholder only repeats what a label near it says (or whose example is not worth a line of its own): the placeholder
## shows while the field is wide enough for all of it, and none shows when it would be cut.
static func placeholder_or_nothing(e: LineEdit) -> void:
	var full := e.placeholder_text
	e.resized.connect(func():
		var w := e.get_theme_font("font").get_string_size(full, HORIZONTAL_ALIGNMENT_LEFT, -1, e.get_theme_font_size("font_size")).x
		var fits := w <= e.size.x - e.get_theme_stylebox("normal").get_minimum_size().x
		if e.placeholder_text != (full if fits else ""):
			e.placeholder_text = full if fits else "")


# Components. Every one reads tokens through its type variation in ui_theme.gd.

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
static func list_row(title: String, caption := "", on_press := Callable(), trailing: Control = null) -> Button:
	var b := Button.new()
	b.theme_type_variation = "ListRowButton"
	b.custom_minimum_size.y = UITheme.MIN_BUTTON
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	if on_press.is_valid():
		b.pressed.connect(on_press)
	var hb := HBoxContainer.new()
	hb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_theme_constant_override("separation", 12)
	b.add_child(hb)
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


## The portal's "i" button. It opens the one dialog with
## the explanation; the button is a touch target of the same floor as every other (UITheme.MIN_BUTTON).
static func info_button(title: String, text: String) -> Button:
	var b := button("i", func(): choice(title, text, [{"text": load("res://lang.gd").t("OK"), "kind": "primary", "cancel": true}], {"name": "info_dialog"}))
	b.name = "info_button"
	b.custom_minimum_size.x = UITheme.MIN_BUTTON
	b.tooltip_text = text
	b.size_flags_horizontal = Control.SIZE_SHRINK_END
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


## A screen: the safe frame around a scrolling page of a limited width, centred. Returns [frame, page]; the page is a VBox. The page
## is the scroll's width less `inset` (24 units; compact_inset on a compact width, where every unit counts) and at most max_width: a
## screen that changes its cap per size class calls set_page_width.
static func page(max_width := 1040, compact_inset := 24) -> Array:
	var frame := SafeFrame.new()
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true # a controller moves the focus: the page scrolls to it
	frame.add_child(scroll)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(center)
	var box := VBoxContainer.new()
	center.add_child(box)
	box.set_meta("max_width", max_width)
	box.set_meta("compact_inset", compact_inset)
	scroll.resized.connect(func(): fit_page(box))
	# Shrinking: the scroll cannot get narrower than the page's own minimum, so on a view change the minimum is let go first and
	# the width is taken again once the layout has settled
	var refit := func():
		box.custom_minimum_size.x = 0.0
		for i in 2:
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
