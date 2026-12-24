# SPDX-License-Identifier: GPL-3.0-or-later

## Watching the partner's battle: the read-only panel (state in watch_state.gd). A small card that leaves the watcher's game in view and
## playable: the two Pokemon on the field (the partner's name is the tag of theirs) with their HP bars and status, the last line of battle
## text and the result at the end. It never covers the game's text box nor a touch control, and nothing in it takes the focus. A tap on it
## opens the full card over the game, and another brings the small one back.
## What it shows is only what the fighter's game sent: the two Pokemon on the field, never a trainer's party.
extends RefCounted

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const Lang := preload("res://lang.gd")
const State := preload("res://watch_state.gd")
const Extras := preload("res://extras_overlay.gd")

const GAP := 4.0
const TEXT_BOX := 0.32 # the bottom share of the picture that the game's own text box takes (48 of its 160 lines, and a margin)
const WANT_W := 250.0 # the width the small card takes when there is room: a battle line reads whole more often
const NOTE_W := 290.0 # the same for a card with no Pokemon (waiting, refused)
const MIN_NOTE_W := 140.0
const LINE_ROWS: Array[int] = [4, 2, 1, 0] # the battle line takes what height is free: cut only when it does not fit, then dropped
const SHAPES: Array[String] = ["pair", "stack", "narrow"] # side by side, one under the other, the same with the level on its own line

static var result_seconds := 6.0 # how long the result stays before the card closes by itself (the checks shorten it)


static func status_text(code: String) -> String:
	match code:
		"slp": return Lang.t("Asleep")
		"psn": return Lang.t("Poisoned")
		"tox": return Lang.t("Badly poisoned")
		"brn": return Lang.t("Burned")
		"frz": return Lang.t("Frozen")
		"par": return Lang.t("Paralyzed")
	return ""


static func outcome_text(o: String) -> String:
	match o:
		"won": return Lang.t("Won the battle")
		"lost": return Lang.t("Lost the battle")
		"draw": return Lang.t("The battle was a draw")
		"ran": return Lang.t("Ran away from the battle")
		"foe_ran": return Lang.t("The foe ran away")
		"caught": return Lang.t("Caught the Pokémon")
	return ""


## The line under the heading for the panel's state
static func headline(s: State) -> String:
	match s.state:
		State.REFUSED: return Lang.t("%s does not want to be watched.") % s.who
		State.WAITING: return Lang.t("Waiting for the battle...")
		State.ENDED: return Lang.t("The battle is over.")
	return ""


# ---- the parts both cards share ---------------------------------------------------------------------------------------------------

static func _bar(m: Dictionary, width: float, height: float) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.name = "watch_hp_%d" % int(m.b)
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(width, height)
	bar.max_value = maxf(float(m.x), 1.0)
	bar.value = float(m.h)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Extras.hp_color(State.frac(m))
	bar.add_theme_stylebox_override("fill", fill)
	return bar


static func _tag(s: State, m: Dictionary) -> String:
	return s.who if int(m.b) == 0 else Lang.t("Foe")


static func _named(text: String, nm: String, variation := "", wrap := false) -> Label:
	var l := UI.label(text, variation, wrap)
	l.name = nm
	return l


static func _no_focus(b: Button) -> Button:
	b.focus_mode = Control.FOCUS_NONE # the card never takes the focus from the game: a pad's A must not press it
	return b


## A tap anywhere on the card but its buttons calls `on_tap`; nothing inside takes the pointer away from it
static func _tappable(panel: Control, on_tap: Callable) -> void:
	for c in panel.find_children("*", "Control", true, false):
		if not c is Button:
			(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			panel.accept_event()
			on_tap.call())


static func _width_of(l: Label, text: String) -> float:
	return l.get_theme_font("font").get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x


## `text` in at most `rows` lines of `width` units, the last one ending in "..." when it does not fit. The label is in the tree
## (its font is the theme's).
static func wrapped(l: Label, text: String, width: float, rows: int) -> String:
	var words := text.replace("\n", " ").split(" ", false)
	var out: Array[String] = []
	var i := 0
	while i < words.size() and out.size() < rows:
		var line := words[i]
		i += 1
		while i < words.size() and _width_of(l, line + " " + words[i]) <= width:
			line += " " + words[i]
			i += 1
		if _width_of(l, line) > width or (out.size() == rows - 1 and i < words.size()):
			while line.length() > 1 and _width_of(l, line + "...") > width:
				line = line.left(-1)
			line = line.strip_edges() + "..."
		out.append(line)
	return "\n".join(out)


# ---- the small card ------------------------------------------------------------------------------------------------------------

static func _small_mon(s: State, m: Dictionary, shape: String) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.name = "watch_mon_%d" % int(m.b)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 0)
	var tag := _named(_tag(s, m), "watch_tag_%d" % int(m.b), "DimLabel")
	v.add_child(tag)
	tag.clip_text = true # a long name is cut with "...", never wider than the card
	tag.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var level := Lang.t("Lv %d") % int(m.l)
	if shape == "narrow":
		v.add_child(_named(str(m.n), "watch_name_%d" % int(m.b)))
		v.add_child(_named(level, "watch_level_%d" % int(m.b)))
	else:
		v.add_child(_named("%s  %s" % [m.n, level], "watch_name_%d" % int(m.b)))
	v.add_child(_bar(m, 90.0, 8.0))
	var row := BoxContainer.new()
	row.vertical = shape == "narrow"
	row.add_theme_constant_override("separation", 8)
	v.add_child(row)
	row.add_child(_named(Lang.t("HP %d / %d") % [int(m.h), int(m.x)], "watch_hptext_%d" % int(m.b)))
	var st := status_text(str(m.t))
	if st != "":
		row.add_child(_named(st, "watch_status_%d" % int(m.b), "TagLabel"))
	return v


## The small card at one shape, with no words yet that depend on its width (`_words` adds them)
static func _small(s: State, on_close: Callable, shape: String) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.name = "watch_card"
	panel.theme_type_variation = "CardPanel"
	panel.accessibility_name = Lang.t("Show the full card")
	var box := VBoxContainer.new()
	box.name = "watch_card_box"
	box.add_theme_constant_override("separation", 2)
	panel.add_child(box)
	var top := BoxContainer.new()
	top.name = "watch_top"
	top.vertical = shape == "narrow"
	top.add_theme_constant_override("separation", 8)
	box.add_child(top)
	var close := _no_focus(UI.button("X", func(): on_close.call()))
	close.name = "watch_close"
	close.accessibility_name = Lang.t("Close")
	close.custom_minimum_size = Vector2(44, 44)
	close.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	close.size_flags_horizontal = Control.SIZE_SHRINK_END
	var mons := BoxContainer.new()
	mons.name = "watch_mons"
	mons.vertical = shape != "pair"
	mons.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mons.add_theme_constant_override("separation", 12 if shape == "pair" else 4)
	if s.state != State.REFUSED:
		for m: Dictionary in s.mons:
			mons.add_child(_small_mon(s, m, shape))
	if shape == "narrow":
		top.add_child(close)
		top.add_child(mons)
	else:
		top.add_child(mons)
		top.add_child(close)
	return panel


## The words that wrap to the card's width: the state (waiting, refused), the result, the last line of battle text
static func _words(panel: PanelContainer, s: State, width: float, level: int) -> void:
	var box: VBoxContainer = panel.get_child(0)
	var inner := width - panel.get_theme_stylebox("panel").get_minimum_size().x
	var head := headline(s)
	var res := outcome_text(s.outcome) if s.state == State.ENDED else ""
	if res != "":
		head = res
	if head != "":
		var h := _named("", "watch_result" if res != "" else "watch_headline")
		var at: Node = box
		if s.mons.is_empty() or s.state == State.REFUSED: # nothing but the words: they sit beside the X
			at = panel.find_child("watch_mons", true, false)
		at.add_child(h)
		var w := inner
		if at != box:
			var close: Control = panel.find_child("watch_close", true, false)
			w = inner - close.get_combined_minimum_size().x - 8.0 if not (panel.find_child("watch_top", true, false) as BoxContainer).vertical else inner
		h.text = wrapped(h, head, w, 6) # a narrow band: the refusal reads whole
	if s.state != State.REFUSED and not s.lines.is_empty() and LINE_ROWS[level] > 0:
		var i := s.lines.size() - 1
		var l := _named("", "watch_line_%d" % i)
		box.add_child(l)
		l.text = wrapped(l, s.lines[i], inner, LINE_ROWS[level])


## A free spot of `box` size inside `region`: the highest, then the one nearest `x`. Vector2.INF when there is none.
static func _spot(region: Rect2, box: Vector2, x: float, blocks: Array) -> Vector2:
	if box.x > region.size.x + 0.5 or box.y > region.size.y + 0.5:
		return Vector2.INF
	var last := region.end - box
	var xs: Array[float] = [x, region.position.x, last.x]
	var ys: Array[float] = [region.position.y]
	for b: Rect2 in blocks:
		xs.append_array([b.end.x + GAP, b.position.x - GAP - box.x])
		ys.append(b.end.y + GAP)
	var best := Vector2.INF
	var best_cost := INF
	for y in ys:
		if y < region.position.y - 0.5 or y > last.y + 0.5:
			continue
		for x0 in xs:
			var p := Vector2(clampf(x0, region.position.x, maxf(last.x, region.position.x)), y)
			var cost := y * 10000.0 + absf(p.x - x)
			if cost < best_cost and not blocks.any(func(b: Rect2): return b.intersects(Rect2(p, box))):
				best = p
				best_cost = cost
	return best


## Where the card may go, best first: [{r, x}]. A wide window: the bands beside the picture; an upright one: under it, then above it.
## Last, the top of the picture down to the game's text box.
static func regions(view: Vector2, safe: Rect2, pic: Rect2) -> Array:
	var out: Array = []
	var add := func(r: Rect2, x_of: int):
		if r.size.x <= 0.0 or r.size.y <= 0.0: # no band, or a safe frame narrower than the picture
			return
		var c := r.intersection(safe)
		if c.size.x > 0.0 and c.size.y > 0.0:
			out.append({"r": c, "side": x_of})
	if view.x >= view.y:
		add.call(Rect2(pic.end.x + GAP, safe.position.y, safe.end.x - pic.end.x - GAP, safe.size.y), -1)
		add.call(Rect2(safe.position.x, safe.position.y, pic.position.x - GAP - safe.position.x, safe.size.y), 1)
	else:
		add.call(Rect2(safe.position.x, pic.end.y + GAP, safe.size.x, safe.end.y - pic.end.y - GAP), 0)
		add.call(Rect2(safe.position.x, safe.position.y, safe.size.x, pic.position.y - GAP - safe.position.y), 0)
	add.call(Rect2(pic.position.x, pic.position.y, pic.size.x, pic.size.y * (1.0 - TEXT_BOX)), 0)
	return out


static func _x_for(region: Dictionary, w: float) -> float:
	var r: Rect2 = region.r
	match int(region.side):
		-1: return r.position.x
		1: return r.end.x - w
	return r.position.x + (r.size.x - w) / 2.0


## Builds the card into `overlay` and places it. ctx = {view, safe, picture, blocks: [Rect2] never covered (the touch controls),
## soft: [Rect2] covered only when nothing else is free (the status line, a notice)}. Returns the rectangle the card takes.
static func place(overlay: Control, s: State, ctx: Dictionary, on_close: Callable, on_toggle: Callable) -> Rect2:
	if s.full:
		var whole := build(s, on_close, on_toggle)
		overlay.add_child(whole)
		return Rect2(Vector2.ZERO, ctx.view)
	var note := s.state == State.REFUSED or s.mons.is_empty()
	var areas := regions(ctx.view, ctx.safe, ctx.picture)
	for region: Dictionary in areas:
		var r: Rect2 = region.r
		for blocks: Array in [ctx.blocks + ctx.soft, ctx.blocks]:
			for level in LINE_ROWS.size():
				for shape: String in SHAPES:
					if note and shape != "narrow" and r.size.x < NOTE_W * 0.7:
						continue # a thin band: the X goes above, so the words get the whole width and no word is cut
					var card := _small(s, on_close, shape)
					overlay.add_child(card)
					var least := MIN_NOTE_W if note else card.get_combined_minimum_size().x
					var want := NOTE_W if note else WANT_W # the narrow shape takes the whole band too: its words wrap less
					var w := clampf(want, least, maxf(least, r.size.x))
					var at := Vector2.INF
					if least <= r.size.x + 0.5:
						_words(card, s, w, level)
						var size := card.get_combined_minimum_size().max(Vector2(w, 0.0))
						at = _spot(r, size, _x_for(region, size.x), blocks)
						if at == Vector2.INF and w > least: # a narrower one may fit between two controls
							_drop(overlay, card)
							card = _small(s, on_close, shape)
							overlay.add_child(card)
							_words(card, s, least, level)
							size = card.get_combined_minimum_size().max(Vector2(least, 0.0))
							at = _spot(r, size, _x_for(region, size.x), blocks)
						if at != Vector2.INF:
							return _put(card, at, size, on_toggle)
					_drop(overlay, card)
	# no place is free: the top of the picture, at its smallest, inside the safe frame
	var card := _small(s, on_close, "pair")
	overlay.add_child(card)
	var w := maxf(card.get_combined_minimum_size().x, minf(NOTE_W, ctx.safe.size.x))
	_words(card, s, w, LINE_ROWS.size() - 1)
	var size := card.get_combined_minimum_size().max(Vector2(w, 0.0))
	var pic: Rect2 = ctx.picture
	var at := Vector2(pic.position.x + (pic.size.x - size.x) / 2.0, maxf(pic.position.y, (ctx.safe as Rect2).position.y))
	return _put(card, at, size, on_toggle)


static func _drop(overlay: Control, card: Control) -> void:
	overlay.remove_child(card)
	card.queue_free()


static func _put(card: PanelContainer, at: Vector2, size: Vector2, on_toggle: Callable) -> Rect2:
	card.position = at.floor()
	card.size = size
	_tappable(card, on_toggle)
	return Rect2(card.position, card.size)


# ---- the full card -----------------------------------------------------------------------------------------------------------------

static func _mon_box(s: State, m: Dictionary) -> PanelContainer:
	var p := PanelContainer.new()
	p.name = "watch_mon_%d" % int(m.b)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.theme_type_variation = "CardPanel"
	var v := VBoxContainer.new()
	p.add_child(v)
	v.add_child(_named(_tag(s, m), "watch_tag_%d" % int(m.b), "DimLabel", true))
	v.add_child(_named("%s  %s" % [m.n, Lang.t("Lv %d") % int(m.l)], "watch_name_%d" % int(m.b), "HeadingLabel", true))
	v.add_child(_bar(m, 0.0, 14.0))
	v.add_child(_named(Lang.t("HP %d / %d") % [int(m.h), int(m.x)], "watch_hptext_%d" % int(m.b)))
	var st := status_text(str(m.t))
	if st != "":
		v.add_child(_named(st, "watch_status_%d" % int(m.b), "TagLabel"))
	return p


## The whole card, over the game. `on_close` is called by Close, `on_toggle` by "Small card" or a tap on the card.
static func build(s: State, on_close: Callable, on_toggle := Callable()) -> Control:
	var card := UI.card("")
	var panel: PanelContainer = card[0]
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.name = "watch_card"
	var box: VBoxContainer = card[1]
	box.name = "watch_card_box"
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var scroll := ScrollContainer.new() # a short view or a long language: what does not fit scrolls, the buttons stay in sight
	scroll.name = "watch_scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(scroll)
	var body := VBoxContainer.new()
	body.name = "watch_body"
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)
	var title := UI.label(Lang.t("Watching %s's battle") % s.who, "HeadingLabel")
	title.name = "watch_title"
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(title)
	var head := headline(s)
	if head != "":
		var h := UI.label(head, "DimLabel" if s.state == State.WAITING else "TagLabel")
		h.name = "watch_headline"
		body.add_child(h)
	if s.state != State.REFUSED and not s.mons.is_empty():
		var row := BoxContainer.new() # side by side when wide, stacked when the card is narrow
		row.name = "watch_mons"
		row.add_theme_constant_override("separation", 10)
		row.resized.connect(func(): row.vertical = row.size.x < 760.0) # a narrow card (a phone upright): one under the other
		for m: Dictionary in s.mons:
			row.add_child(_mon_box(s, m))
		body.add_child(row)
	if s.state != State.REFUSED and not s.lines.is_empty():
		var tp := PanelContainer.new()
		tp.name = "watch_text"
		tp.theme_type_variation = "CardPanel"
		var tv := VBoxContainer.new()
		tp.add_child(tv)
		var i := 0
		for l: String in s.lines:
			var ll := UI.label(l, "" if i == s.lines.size() - 1 else "DimLabel")
			ll.name = "watch_line_%d" % i
			tv.add_child(ll)
			i += 1
		body.add_child(tp)
	var res := outcome_text(s.outcome)
	if s.state == State.ENDED and res != "":
		var r := UI.label(res, "HeadingLabel")
		r.name = "watch_result"
		body.add_child(r)
	var bar := BoxContainer.new() # side by side on a short view (a phone sideways), where two rows of buttons leave the card little room
	bar.name = "watch_buttons"
	bar.vertical = true
	panel.resized.connect(func(): bar.vertical = panel.size.y >= 480.0)
	box.add_child(bar)
	var smaller := _no_focus(UI.button(Lang.t("Small card"), func(): on_toggle.call()))
	smaller.name = "watch_smaller"
	smaller.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(smaller)
	var close := _no_focus(UI.button(Lang.t("Close"), func(): on_close.call(), "primary"))
	close.name = "watch_close"
	close.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(close)
	_tappable(panel, on_toggle)
	# taps pass through to the card (they make it small) unless there is something to drag
	var fit := func():
		scroll.mouse_filter = Control.MOUSE_FILTER_STOP if body.get_combined_minimum_size().y > scroll.size.y + 0.5 else Control.MOUSE_FILTER_IGNORE
	scroll.resized.connect(fit)
	body.resized.connect(fit)
	return panel
