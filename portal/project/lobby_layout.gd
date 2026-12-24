# SPDX-License-Identifier: GPL-3.0-or-later

## The lobby page laid out per size class. The three cards (the ROM library, Play,
## Recent partners) are built once by main.gd; this container puts them where the class says and puts them somewhere else when the class
## changes (a phone turned over, a window dragged across an edge), without rebuilding them, so what is typed or selected stays:
##   compact (< 600 units, a phone upright): one column, Play first, the library, partners; the page scrolls (full width, at most 720);
##   medium (600-839) and a short view (a phone sideways): the same one column, at most 640 / 720;
##   expanded, large and xlarge (840 and more, and TWO_ROOM free): two columns, Play and the partners on the left, the library on the right, centred,
##   at most 1200 units; the library's list takes the height of its rows, and past the room of the view it scrolls inside its card.
## The legal block and the build line are not here any more: they live in Help and about.
extends VBoxContainer

const UI := preload("res://ui.gd")
const UIScale := preload("res://ui_scale.gd")
const UITheme := preload("res://ui_theme.gd")
const Lang := preload("res://lang.gd")
const SafeFrame := preload("res://safe_frame.gd")

const ONE := "one"
const TWO := "two"

const COLUMNS_MAX := 1200.0
const TWO_ROOM := 840.0 # two columns in less than this leave a game's name and its date a strip two words wide beside Continue: one column instead
const LIBRARY_ROOM := 400.0 # the title bar, the page's gaps, the frame and the library card's own title and buttons, in units: the list gets the rest of the view

var game: Control
var play: Control
var partners: Control
var mine: Control # The My games card (optional: set before setup); the first card of the page, above Play
var page_box: VBoxContainer # the lobby page (ui.gd page): its width follows the plan
var mine_last := false # with no game yet My games has nothing to continue: the ways to start come first (set_mine_last)
var plan := ""
var need := {} # plan -> the narrowest the columns of that plan can be in this language (measured when they were built)
var _row: HBoxContainer


static func plan_of(cls: Dictionary) -> String:
	match cls.width:
		UIScale.COMPACT, UIScale.MEDIUM:
			return ONE
		UIScale.EXPANDED:
			# A phone sideways (840-1199 units wide, under 480 high) cannot hold two columns: one scrolling column instead.
			return ONE if cls.short else TWO
	return TWO


## The widest the page gets in each plan
static func page_max(cls: Dictionary) -> float:
	return page_cap(plan_of(cls), cls)


static func page_cap(which: String, cls: Dictionary) -> float:
	if which == ONE:
		return 640.0 if cls.width == UIScale.MEDIUM else 720.0
	return COLUMNS_MAX


func setup(game_card: Control, play_card: Control, partners_card: Control, page: VBoxContainer, cls: Dictionary) -> void:
	game = game_card
	play = play_card
	partners = partners_card
	page_box = page
	add_theme_constant_override("separation", 16)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	arrange(cls)
	UI.on_class(self, arrange)
	if is_inside_tree():
		_watch_view()
	else:
		tree_entered.connect(_watch_view, CONNECT_ONE_SHOT)


## The room the columns have in this view: the view less the frame's margins and the page's own padding
func room() -> float:
	var view := get_viewport_rect().size
	var m := SafeFrame.current(view)
	return view.x - m[0] - m[2] - 4.0


## The plan to show: the class's, unless its columns were measured and are wider than the view (a long text in some language, a big
## font): then one column, which only ever needs the widest card. No language can push the lobby past the screen.
func target(cls: Dictionary) -> String:
	var want := plan_of(cls)
	if want != ONE and is_inside_tree() and room() < TWO_ROOM:
		return ONE
	if want != ONE and need.has(want) and need[want] > room():
		return ONE
	return want


# The columns' narrowest width is only known once they stand in the tree with the theme: measured then, and the page re-laid if too wide
func _measure() -> void:
	if plan == ONE or not is_inside_tree() or get_child_count() == 0:
		return
	var cols := get_child(0) as Control
	need[plan] = cols.get_combined_minimum_size().x
	if need[plan] > room():
		arrange(UIScale.size_class(get_viewport_rect().size))


# A window dragged within a class: the plan is tried again against the room there is now
func _watch_view() -> void:
	var vp := get_viewport()
	if not vp.size_changed.is_connected(_view_changed):
		vp.size_changed.connect(_view_changed)
	_measure.call_deferred()


func _view_changed() -> void:
	if is_inside_tree():
		arrange(UIScale.size_class(get_viewport_rect().size))


## The cards in the places of the class's plan. Safe to call again for the same class (nothing moves).
func arrange(cls: Dictionary) -> void:
	var want := target(cls)
	if page_box != null and is_instance_valid(page_box):
		UI.set_page_width(page_box, page_cap(want, cls))
	_fit_library(want)
	if want == plan:
		refresh()
		return
	plan = want
	var focus: Control = get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if focus != null and not is_ancestor_of(focus):
		focus = null
	var caret: int = (focus as LineEdit).caret_column if focus is LineEdit else 0
	for card: Control in _cards():
		if card.get_parent() != null:
			card.get_parent().remove_child(card)
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_row = null
	if plan == ONE:
		for card: Control in _cards([play, game, partners]):
			add_child(card)
	else:
		_columns([_cards([play, partners]), [game]])
		_measure.call_deferred()
	refresh()
	if focus != null and is_instance_valid(focus):
		focus.grab_focus.call_deferred()
		if focus is LineEdit:
			focus.set_caret_column.call_deferred(caret)


## My games ahead of Play, or (nothing played yet) after it
func set_mine_last(on: bool) -> void:
	if on == mine_last:
		return
	mine_last = on
	plan = "" # lay the cards again
	arrange(UIScale.size_class(get_viewport_rect().size))


# Every card, or the ones given with My games ahead of them (after Play while mine_last)
func _cards(list: Array = []) -> Array:
	if list.is_empty():
		list = [game, play, partners]
	var out: Array = []
	if mine != null and is_instance_valid(mine):
		out.append(mine)
	out.append_array(list)
	if mine_last and mine in out and play in out:
		out.erase(mine)
		out.insert(out.find(play) + 1, mine)
	return out


# The library's list: one column lets the page scroll (the list takes the height of its rows); with two columns the list takes the height
# of its rows too, up to the room of the view, and scrolls inside its card past that
func _fit_library(which: String) -> void:
	var scroll := _library_scroll()
	if scroll == null:
		return
	if which == ONE:
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.custom_minimum_size.y = 0.0
	else:
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		var view := get_viewport_rect().size if is_inside_tree() else Vector2(1920, 1080)
		var rows := _rows(scroll)
		var most := maxf(160.0, view.y - LIBRARY_ROOM)
		scroll.custom_minimum_size.y = minf(rows.get_combined_minimum_size().y, most) if rows != null else most


# The rows inside the library's scroll. A game added or removed, or a longer name, changes the height the card needs.
func _rows(scroll: ScrollContainer) -> Control:
	for n in scroll.get_children():
		if n is Control:
			if not (n as Control).minimum_size_changed.is_connected(_rows_changed):
				(n as Control).minimum_size_changed.connect(_rows_changed)
			return n
	return null


func _rows_changed() -> void:
	if plan != "":
		_fit_library(plan)


func _library_scroll() -> ScrollContainer:
	if game == null or not is_instance_valid(game):
		return null
	for n in game.find_children("*", "ScrollContainer", true, false):
		return n as ScrollContainer
	return null


## A column with nothing showing (the library card while it is empty) is hidden, so the other one uses the whole width
func refresh() -> void:
	if _row == null or not is_instance_valid(_row):
		return
	for col in _row.get_children():
		var any := false
		for card in col.get_children():
			any = any or (card as Control).visible
		col.visible = any


func _columns(cols: Array) -> void:
	_row = HBoxContainer.new()
	_row.add_theme_constant_override("separation", 16)
	_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_row.minimum_size_changed.connect(_measure.call_deferred) # a ROM added, a text longer than the first: measured again
	add_child(_row)
	for cards: Array in cols:
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 16)
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		col.custom_minimum_size.x = 0.0
		_row.add_child(col)
		for card: Control in cards:
			col.add_child(card)


# ---- the title bar ----------------------------------------------------------------------------------------------------------------

## The lobby's title bar. Wide: the mark (64), the name (40) and the tagline, Settings at the right. A phone (compact, or short): one
## 56-unit bar, no tagline: the mark when it fits, the name at the largest size of 32/24/16 that fits beside the button.
static func header(title: String, subtitle: String, settings: Button, help: Button) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var emblem := TextureRect.new()
	emblem.texture = UITheme.emblem()
	emblem.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	emblem.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	emblem.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	row.add_child(emblem)
	var names := VBoxContainer.new()
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.alignment = BoxContainer.ALIGNMENT_CENTER
	names.add_theme_constant_override("separation", 0)
	var name_label := UI.label(title, "TitleLabel", false)
	name_label.custom_minimum_size.x = 0.0
	name_label.clip_text = true
	names.add_child(name_label)
	var tagline := UI.label(subtitle, "DimLabel")
	names.add_child(tagline)
	row.add_child(names)
	row.add_child(help)
	row.add_child(settings)
	var font: Font = UITheme.pixel_font() # the title is TitleLabel: always the pixel font
	var name_room := func(gap: int) -> float: # what the mark and the name share
		return row.size.x - help.get_combined_minimum_size().x - settings.get_combined_minimum_size().x - 2.0 * gap
	var fit := func():
		var cls := UI.class_of(row)
		var bar := UI.is_bar(cls)
		tagline.visible = not bar and subtitle != ""
		var short_text := Lang.t("Settings")
		if settings.text != short_text:
			settings.text = short_text
		# Help says its word where the name fits beside it, and is a "?" where it does not (a phone upright in most languages)
		var help_text := Lang.t("Help")
		UI.speak(help, help_text)
		help.text = help_text
		var gap := 12
		var least := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		if bar and least > name_room.call(12):
			help.text = "?"
			if least > name_room.call(12): # the longest word for Settings (Portuguese) on the narrowest phone: the gaps give way, not the name
				gap = 8
		if row.get_theme_constant("separation") != gap: # only on a change: setting it comes back here
			row.add_theme_constant_override("separation", gap)
		if not bar:
			emblem.visible = true
			emblem.custom_minimum_size = Vector2(64, 64)
			UITheme.sized(name_label, 40)
			return
		var room: float = name_room.call(gap)
		var mark := 44.0 # 32 and its gap (32 and 64 are whole multiples of the mark's 32 art pixels: sharp)
		for opt in [[true, 32], [true, 24], [false, 24], [false, 16]]:
			var need: float = (mark if opt[0] else 0.0) + font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, opt[1]).x
			if need <= room or opt == [false, 16]:
				emblem.visible = opt[0]
				emblem.custom_minimum_size = Vector2(32, 32)
				UITheme.sized(name_label, opt[1])
				return
	row.resized.connect(fit)
	UI.on_class(row, func(_cls): fit.call())
	return row
