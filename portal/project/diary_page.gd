# SPDX-License-Identifier: GPL-3.0-or-later

## The adventure diary of one save file (session_diary.gd): the totals, then one card per session, newest first. Opened from the
## save file's menu (slot_screen.gd); Back, Esc, B and the Android back button close it.
extends ColorRect

signal closed

const Lang := preload("res://lang.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const SessionDiary := preload("res://session_diary.gd")
const PlayTime := preload("res://play_time.gd")
const NBSP := "\u00a0"
const SavesScreen := preload("res://saves_screen.gd")
const DiaryCard := preload("res://diary_card.gd")

const WIDTH := 720
const LATER_S := SessionDiary.KEEP_MS / 1000 + 60 # an app closed at once may have saved the game this long after its entry was last written

var back_button: Button
var cards: Array = []
var _hidden: Array = [] # what the page covers, hidden so the focus stays here


## Over `from`'s shell (its parent): the slot list may be an invisible helper, so the page is not its child
static func open(from: Control, path: String, save: String, game_name: String) -> Control:
	var shell := from.get_parent()
	var page: ColorRect = load("res://diary_page.gd").new()
	page.setup(path, save, game_name)
	page.closed.connect(page._leave)
	var screens: Variant = shell.get("screens")
	if screens != null:
		screens.push(page, page.back, true, true) # Esc, B and Android back are read by the page
	shell.add_child(page)
	for under: Variant in [shell.get("lobby"), from]:
		if is_instance_valid(under) and under.visible:
			under.visible = false
			page._hidden.append(under)
	page.back_button.grab_focus.call_deferred()
	return page


func setup(path: String, save: String, game_name: String) -> void:
	name = "diary_page"
	UITheme.ground(self)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var pg := UI.page(WIDTH + 40, 8)
	add_child(pg[0])
	var box: VBoxContainer = pg[1]
	var top := HFlowContainer.new() # the two buttons of a written diary go to a second line where the page is narrow
	top.add_theme_constant_override("h_separation", 12)
	top.add_theme_constant_override("v_separation", 8)
	back_button = UI.button(Lang.t("Back"), back)
	back_button.name = "diary_back"
	top.add_child(back_button)
	var title := UI.label(Lang.t("Diary"), "HeadingLabel", false)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	top.add_child(title)
	box.add_child(top)
	box.add_child(UI.label(game_name, "CaptionLabel"))
	var entries := SessionDiary.read_of(path, save)
	if entries.is_empty():
		var empty := UI.empty_state(Lang.t("Nothing written yet"), Lang.t("After each time you play this game, the session is written here."))
		empty.name = "diary_empty"
		box.add_child(empty)
		return
	var total := 0
	var together := 0
	for e: Dictionary in entries:
		total += e.min
		together += e.min if e.together else 0
	var sum := UI.label(Lang.t("Sessions: %d · Played: %s · Together: %s") % [entries.size(), PlayTime.text(total), PlayTime.text(together)])
	sum.name = "diary_totals"
	box.add_child(sum)
	for i in range(entries.size() - 1, -1, -1):
		var card := _card(entries[i])
		card.name = "diary_entry_%d" % cards.size()
		box.add_child(card)
		cards.append(card)
	var copy := UI.button(Lang.t("Copy"), func(): pass)
	copy.name = "diary_copy"
	copy.pressed.connect(func():
		DisplayServer.clipboard_set(as_text(entries, game_name))
		copy.text = Lang.t("Copied"))
	top.add_child(copy)
	var picture := UI.button(Lang.t("Save as picture"), func(): DiaryCard.save(get_parent(), entries, game_name))
	picture.name = "diary_picture"
	top.add_child(picture)
	cards[0].focus_neighbor_top = cards[0].get_path_to(back_button) # up from the list goes to Back, not to the button nearest
	var row: Array[Button] = [back_button, copy, picture] # named neighbours: by place alone, right of Back would be the first card
	for i in row.size() - 1:
		row[i].focus_neighbor_right = row[i].get_path_to(row[i + 1])
		row[i + 1].focus_neighbor_left = row[i + 1].get_path_to(row[i])


## The whole diary as text, newest first, to paste in a chat
static func as_text(entries: Array, game_name: String) -> String:
	var out := PackedStringArray([game_name])
	for i in range(entries.size() - 1, -1, -1):
		out.append("\n%s\n%s" % [_title(entries[i]), "\n".join(lines(entries[i]))])
	return "\n".join(out)


static func _title(e: Dictionary) -> String:
	return "%s · %s" % [SavesScreen.date_text(e.t), PlayTime.text(e.min)]


# The same words on the card: the date and the time played each stay whole, so a narrow phone breaks the line between them
static func _heading(e: Dictionary) -> String:
	return "%s · %s" % [SavesScreen.date_text(e.t).replace(" ", NBSP), PlayTime.text(e.min).replace(" ", NBSP)]


static func lines(e: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	if not e.together:
		out.append(Lang.t("Alone"))
	elif e["with"] != "":
		out.append(Lang.t("Together with %s") % e["with"])
	else:
		out.append(Lang.t("With a partner"))
	if e.new_badges > 0:
		out.append(Lang.t("New badges: %d") % e.new_badges)
	if e.get("caught", 0) > 0:
		out.append(Lang.t("New species caught: %d") % e.caught)
	if e.get("lv1", 0) > 0:
		var lv0: int = e.get("lv0", 0)
		out.append(Lang.t("Highest level in the team: %d, before %d") % [e.lv1, lv0] if lv0 > 0 and lv0 != e.lv1 else Lang.t("Highest level in the team: %d") % e.lv1)
	var team := PackedStringArray()
	for m: Dictionary in e.team:
		team.append(Lang.t("Egg") if m.egg else Lang.t("%s Lv. %d") % [m.name, m.level])
	if not team.is_empty():
		out.append(Lang.t("Team: %s") % ", ".join(team))
	return out


## What the last session gave, for the save file's card in My games: "58 min · New badges: 1 · New species caught: 4". "" without a
## diary, or when the save was played after the last entry (a visit too short to be written, more than some minutes later): `last` is when it was played.
static func last_session(path: String, save: String, last: int) -> String:
	var entries := SessionDiary.read_of(path, save)
	if entries.is_empty():
		return ""
	var e: Dictionary = entries[-1]
	if last < e.t - 60 or last > maxi(e.end, e.t + e.min * 60) + LATER_S:
		return ""
	var out := PackedStringArray([PlayTime.text(e.min)])
	if e.new_badges > 0:
		out.append(Lang.t("New badges: %d") % e.new_badges)
	if e.get("caught", 0) > 0:
		out.append(Lang.t("New species caught: %d") % e.caught)
	return " · ".join(out)


# A card takes the focus, so a keyboard or a pad walks the diary and the page scrolls with it
func _card(e: Dictionary) -> PanelContainer:
	var card := UI.card(_heading(e))
	var panel: PanelContainer = card[0]
	for line in lines(e):
		card[1].add_child(UI.label(line))
	panel.focus_mode = Control.FOCUS_ALL
	panel.draw.connect(func():
		if panel.has_focus():
			panel.draw_style_box(panel.get_theme_stylebox("focus", "Button"), Rect2(Vector2.ZERO, panel.size)))
	panel.focus_entered.connect(panel.queue_redraw)
	panel.focus_exited.connect(panel.queue_redraw)
	return panel


func back() -> void:
	closed.emit()


func _leave() -> void:
	for under: Control in _hidden:
		if is_instance_valid(under):
			under.visible = true
	queue_free()


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE and is_visible_in_tree():
		back()
		get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton and event.pressed and event.is_action("ui_cancel") and is_visible_in_tree():
		back()
		get_viewport().set_input_as_handled()
