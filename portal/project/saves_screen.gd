# SPDX-License-Identifier: GPL-3.0-or-later

## The Saves screen: the joint autosaves of both games (the newest and two older ones, dated), the
## slots 1-3 (date and place) with Load and Save, and this device's own autosave of "Play alone". In a game it shows the client's
## view (the status line's "saves"); before a game (the Local game screen) it shows the files on this device (disk_view) and a Load
## only picks the save the game together starts from. Both games load together: the host decides, a guest's Load is a request.
extends ColorRect

const CpIndex := preload("res://cp_index.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const Lang := preload("res://lang.gd")
const UIScale := preload("res://ui_scale.gd")
const UiPrefs := preload("res://ui_prefs.gd")

signal load_pressed(id: String)
signal save_pressed(k: int)
signal save_solo_pressed # "Save now" in "Play alone": the rolling own autosave, on demand (lua cp_save_solo)
signal answered(accept: bool)
signal achievements_pressed # The entry point of the Achievements screen (achievements_screen.gd)
signal closed

const SLOTS := 3
const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

var view := {}
var before := false # opened before a game: nothing saves, a Load picks
var picked := "" # before a game: the id picked ("" = the newest both have, as always)
var alone := false # The game slot played is an alone one (any place can be either kind; the caller reads it from the slot's record)
var game_slot := 1 # the game's own save file this game uses: 1 together, 2 alone (rom_library.gd SLOT_*); the screen tells the player
var box: VBoxContainer # the page, rebuilt by refresh


func setup(v: Dictionary, before_game := false, picked_id := "", slot := 1) -> void:
	before = before_game
	picked = picked_id
	game_slot = slot
	UITheme.ground(self, 0.96)
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var p := UI.page(720, 8)
	add_child(p[0])
	box = p[1]
	refresh(v)


func refresh(v: Dictionary) -> void:
	if v == view and box.get_child_count() > 0:
		return # the same view: the page keeps its scroll and focus
	view = v.duplicate(true)
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	box.add_child(UI.sub_header(UI.button(Lang.t("Back"), func(): closed.emit()), UI.label(Lang.t("Saves"), "TitleLabel", false))) # Back and the title: a bar on a phone, centred on a wide screen (ui.gd)
	var run: Variant = view.get("run") # The run record of the game as it is (lua/lib/runrec.lua), only for a run that began on Extreme; first, so a phone shows it without scrolling
	if run is Dictionary and not before:
		box.add_child(_run_card(run))
	box.add_child(_how_card())
	if not before: # The achievements of the game being played; before a game there is none to show (the Menu has its own entry)
		var ach := UI.list_row(Lang.t("Achievements"), "", func(): achievements_pressed.emit(), UI.label("›", "DimLabel", false))
		ach.name = "Achievements"
		box.add_child(ach)
		box.add_child(UI.experimental_tag(Lang.t("Achievements are experimental in this alpha. They are detected while you play, but they have not been checked in a long real game yet, so one may unlock late or not at all. Your ROM and your saves are not affected.")))
	var together := together()
	var busy: bool = view.get("busy", false) == true
	var mine := str(view.get("mine", "")) if view.get("mine") is String else ""
	var req: Variant = view.get("req")
	if req is Dictionary and not before: # the host decides: the guest's load request
		var rc := UI.card("") # a sentence reads in the text font: as a card's pixel-font heading it took four lines of a phone
		rc[1].add_child(UI.label(Lang.t("Your partner asks to load %s") % source_text(req.get("label")), "RowTitleLabel"))
		var row := HBoxContainer.new()
		row.add_child(UI.button(Lang.t("Accept"), func(): answered.emit(true), "primary"))
		row.add_child(UI.button(Lang.t("Reject"), func(): answered.emit(false)))
		rc[1].add_child(row)
		box.add_child(rc[0])
	if mine != "":
		box.add_child(UI.label(Lang.t("Waiting for Player 1 to answer your request."), "DimLabel"))
	if busy:
		box.add_child(UI.label(Lang.t("Saving or loading..."), "DimLabel"))
	var can_load := (before or together) and not busy and mine == ""

	var auto := _list(view.get("auto"))
	var slots := _list(view.get("slots"))
	var solo: Variant = view.get("solo")
	var can_save := together and not before and not busy
	var any_slot := slots.any(func(e: Variant) -> bool: return e is Dictionary)
	if auto.is_empty() and not any_slot and not (solo is Dictionary and not before) and not can_save:
		var none := UI.empty_state(Lang.t("No saves yet"), Lang.t("The first autosave is taken once both of you are in the game."))
		none.name = "saves_empty"
		box.add_child(none)
		return
	box.add_child(UI.label(Lang.t("Autosaves"), "HeadingLabel"))
	if auto.is_empty():
		box.add_child(UI.label(Lang.t("None yet: the first one is taken once both of you are in the game."), "CaptionLabel"))
	for i in auto.size():
		var e: Dictionary = auto[i]
		var head_text := Lang.t("Autosave of %s") % date_text(int(e.get("t", 0))) if e.get("pre", false) == true else \
			((Lang.t("Newest autosave · %s") if i == 0 else Lang.t("Older autosave · %s")) % date_text(int(e.get("t", 0))))
		var note := str(e.get("zone", ""))
		if e.get("from") is String:
			note += (" · " if note != "" else "") + Lang.t("goes on from %s") % source_text(e.from)
		box.add_child(_row(head_text, note, e, can_load, -1))

	box.add_child(UI.label(Lang.t("Checkpoints"), "HeadingLabel"))
	for k in range(1, SLOTS + 1):
		var e: Variant = slots[k - 1] if k - 1 < slots.size() else false
		if e is Dictionary:
			box.add_child(_row(Lang.t("Checkpoint %d · %s") % [k, date_text(int(e.get("t", 0)))], str(e.get("zone", "")), e, can_load, k if can_save else -1))
		else:
			box.add_child(_row(Lang.t("Checkpoint %d · empty") % k, "", {}, false, k if can_save else -1))
	if not together and not before:
		box.add_child(UI.label(Lang.t("Checkpoints save both games: play with your partner."), "CaptionLabel"))

	if solo is Dictionary and not before:
		box.add_child(UI.label(Lang.t("On your own"), "HeadingLabel"))
		box.add_child(_row(Lang.t("Your own autosave · %s") % date_text(int(solo.get("t", 0))), str(solo.get("zone", "")), solo, not together and not busy, -1))


# Where and how this game saves, at the top of the screen: which of the game's own slots it uses (its number and kind) and
# that START > SAVE is the real save, the lists below being checkpoints. Before a game (the Local screen) it says what every game keeps.
func _how_card() -> Control:
	var c := VBoxContainer.new()
	c.name = "how_saving"
	c.add_theme_constant_override("separation", 8)
	var line := HBoxContainer.new() # one caption and the ⓘ that holds the rest
	line.add_theme_constant_override("separation", 8)
	var cap: String
	if before:
		cap = Lang.t("Each save file keeps its own save and the kind it was created with, together or alone.")
	elif alone:
		cap = Lang.t("This game saves into save file %d: your own game alone.") % game_slot
	else:
		cap = Lang.t("This game saves into save file %d: your game together.") % game_slot
	var l := UI.label(cap, "CaptionLabel")
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(l)
	line.add_child(UI.info_button(Lang.t("Saves"), _help()))
	c.add_child(line)
	if view.get("can_solo", false) == true and not before: # "Play alone" has no slot to press: a save on demand, at the top where it is found
		var now := UI.button(Lang.t("Save now"), func(): save_solo_pressed.emit(), "primary")
		now.name = "SaveNow"
		now.disabled = view.get("busy", false) == true
		c.add_child(now)
	return c


# What the ⓘ says: how saving works, the rules of loading, what Save now does
func _help() -> String:
	var parts: Array = []
	if before:
		parts.append(Lang.t("Pick the save your game together starts from. Your partner's game must have it too, and the host decides. Without a pick, both games go on from the newest save both have."))
	elif together():
		parts.append(Lang.t("Both games save together: after a story moment, at a story door, every 5 minutes and after a save in the game. A load loads both games; the game as it was stays in the list as \"Autosave of <date>\"."))
	else:
		parts.append(Lang.t("Your saves together load when your partner is in the game. Alone, your own autosave loads."))
	parts.append(Lang.t("Save from the game's own menu (START > SAVE): it goes into that save file. Autosave also keeps checkpoints here."))
	parts.append(Lang.t("The checkpoints below are extra saves of both games, not the game's own save."))
	if view.get("can_solo", false) == true and not before:
		parts.append(Lang.t("Save now keeps a checkpoint of your game, to load later. The game's own save is still START > SAVE."))
	return "\n\n".join(parts)


# What the run record says: the badge, and why it is not there (or is starred). A load by hand takes it away for good.
func _run_card(run: Dictionary) -> Control:
	var c := UI.card(Lang.t("Hard run"))
	c[0].name = "run_card"
	var badge := str(run.get("badge", ""))
	var head := UI.label(Lang.t("Badge: %s") % preload("res://rom_cover.gd").badge_text(badge) if badge != "" else Lang.t("No badge yet: it is earned at the credits."))
	head.name = "run_badge_line"
	c[1].add_child(head)
	var loads := int(run.get("loads", 0))
	if loads > 0:
		c[1].add_child(UI.label(Lang.t("This game was loaded by hand %d time(s): it can no longer earn the badge.") % loads, "DimLabel"))
	elif run.get("lowered", false) == true or run.get("easier", false) == true:
		c[1].add_child(UI.label(Lang.t("The level was lowered or an easier option was on: the badge is starred (Hard*)."), "DimLabel"))
	elif badge == "":
		c[1].add_child(UI.label(Lang.t("Keep the opponent level on Hard and load no save by hand."), "DimLabel"))
	return c[0]


## Together with the partner in the game (the client's view says so)
func together() -> bool:
	return view.get("together", false) == true


# One save: a list row with its name and place; at its end Load (when it may load: in a game together only one both games have)
# and Save (slot k >= 1). Pressing the row loads.
func _row(head_text: String, note: String, e: Dictionary, may_load: bool, k: int) -> Control:
	var id := str(e.get("id", ""))
	var tail := HBoxContainer.new()
	tail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tail.add_theme_constant_override("separation", 8)
	var load_cb := Callable()
	var caption := note
	if not before and together() and id != "" and e.get("both", true) == false:
		caption += (" · " if caption != "" else "") + Lang.t("Your partner's game does not have it.")
	if id != "":
		load_cb = func(): load_pressed.emit(id)
		var b := UI.button(Lang.t("Pick") if before else Lang.t("Load"), load_cb)
		b.name = "Load " + id
		b.disabled = not may_load or (not before and together() and e.get("both", true) == false)
		tail.add_child(b)
	if k >= 1:
		var s := UI.button(Lang.t("Save"), func(): save_pressed.emit(k))
		s.name = "Save %d" % k
		tail.add_child(s)
	var title := head_text + (Lang.t("  (picked)") if before and id != "" and id == picked else "")
	var row := fit_row(UI.list_row(title, caption, load_cb, tail if tail.get_child_count() > 0 else null))
	if tail.get_child_count() > 0:
		row.focus_mode = Control.FOCUS_NONE # the buttons at its end take the focus
		if id != "" and (tail.get_child(0) as Button).disabled:
			row.disabled = true
	else:
		tail.queue_free()
		row.focus_mode = Control.FOCUS_NONE
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return row


static func _list(v: Variant) -> Array:
	return v if v is Array else []


## A checkpoint's time (seconds since 1970, UTC, as Lua's os.time) in this device's local time: "10 Oct 14:52"
## A list row that shows all of its words: the name and the place wrap, and the row grows with them (never under its 56 units). The
## labels used to clip and wrap with one visible line at once, which asks for no height at all: the rows drew no text, only the buttons
## at their end (UI review,.
static func fit_row(row: Control) -> Control:
	var tail := row.find_child("trailing", true, false)
	for l in row.find_children("*", "Label", true, false):
		if tail != null and (l == tail or tail.is_ancestor_of(l)):
			continue
		wrap_label(l)
	var inner: Control = row.get_child(0) # the row is a Button: its own minimum does not follow what it holds
	var fit := func():
		if is_instance_valid(row) and is_instance_valid(inner):
			row.custom_minimum_size.y = maxf(UITheme.MIN_BUTTON, inner.get_combined_minimum_size().y + 12.0)
	inner.minimum_size_changed.connect(fit)
	fit.call_deferred()
	return row


## A row whose buttons would leave its words less than a short title's room (a phone upright) puts them under the words, where they flow
## to a second line when they do not fit side by side. Only the row's width decides, and it never follows what the row holds.
## A flow, not a column: buttons in a column wrap their own text on a phone (UI.wrap_in_column).
static func stack_row(row: Control, tail: HFlowContainer) -> void:
	var line: BoxContainer = tail.get_parent()
	tail.add_theme_constant_override("h_separation", 8)
	tail.add_theme_constant_override("v_separation", 4)
	var caption: Label = row.find_child("caption", true, false)
	var words := 220.0 if caption != null and caption.text.length() > 48 else 140.0 # a sentence in a title's room took seven lines
	var fit := func():
		if not is_instance_valid(row) or not is_instance_valid(tail) or row.size.x <= 0.0:
			return
		var flat := -7.0 # one gap less than buttons, and a unit for the rounding
		for c in tail.get_children():
			flat += c.get_combined_minimum_size().x + 8.0
		line.vertical = row.size.x < flat + words
		tail.custom_minimum_size.x = 0.0 if line.vertical else flat
	row.resized.connect(fit)
	fit.call_deferred()


static func wrap_label(l: Label) -> void:
	l.clip_text = false
	l.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.max_lines_visible = -1


## The words for a save another one came from, or that the partner asks for: the client's label key (lua/lib/coop/checkpoint.lua:
## "slot:3", "auto:<time>", "own", "some"), the English words an old index holds for the same, or any other text as it is.
static func source_text(label: Variant) -> String:
	var l: String = label if label is String else "some"
	var cut := l.get_slice(":", 1) if l.contains(":") else l.trim_prefix("slot ")
	if (l.begins_with("slot:") or l.begins_with("slot ")) and cut.is_valid_int():
		return Lang.t("checkpoint %d") % int(cut)
	if l.begins_with("auto:") and cut.is_valid_int():
		return Lang.t("the autosave of %s") % date_text(int(cut))
	if l == "own" or l == "your own autosave":
		return Lang.t("your own autosave")
	return Lang.t("a save") if l == "some" or l == "a save" or l == "" else l


static func date_text(t: int) -> String:
	if t <= 0:
		return Lang.t("unknown date")
	var d := Time.get_datetime_dict_from_unix_time(t + int(Time.get_time_zone_from_system().get("bias", 0)) * 60)
	if UiPrefs.date_format() == "iso":
		return "%04d-%02d-%02d %02d:%02d" % [d.year, d.month, d.day, d.hour, d.minute]
	var month := Lang.t(MONTHS[clampi(int(d.month) - 1, 0, 11)])
	if Lang.code == "en": # the short form as English reads it: month first
		return "%s %d %02d:%02d" % [month, d.day, d.hour, d.minute]
	return "%d %s %02d:%02d" % [d.day, month, d.hour, d.minute]


## The saves on this device of the pair it last played with (lua/lib/checkpoint.lua's index.json in dir): { auto, slots, solo } as
## the client's view gives them, only entries whose file is there. {} when there are none.
static func disk_view(dir: String) -> Dictionary:
	var idx := CpIndex.read(dir) # a cut write leaves the .tmp or the .bak
	if not idx.get("pairs") is Dictionary:
		return {}
	var id_re := RegEx.create_from_string("^[0-9a-f]{8}-[0-9]+$")
	var entry := func(e: Variant) -> Variant:
		if e is Dictionary and e.get("id") is String and id_re.search(e.id) != null and FileAccess.file_exists(dir.path_join(e.id + ".ss")):
			return e
		return false
	var best := ""
	var best_t := 0
	for p: String in idx.pairs:
		var d: Variant = idx.pairs[p]
		if not d is Dictionary:
			continue
		var t := 0
		for e in _list(d.get("auto")):
			if entry.call(e) is Dictionary:
				t = maxi(t, int(e.get("t", 0)))
		var slots: Variant = d.get("slots")
		if slots is Dictionary:
			for e in slots.values():
				if entry.call(e) is Dictionary:
					t = maxi(t, int(e.get("t", 0)))
		if t > best_t or (t == best_t and t > 0 and p < best):
			best = p
			best_t = t
	if best == "":
		return {}
	var d: Dictionary = idx.pairs[best]
	var v := { "auto": [], "slots": [] }
	for e in _list(d.get("auto")):
		if entry.call(e) is Dictionary:
			v.auto.append(e)
	var slots: Variant = d.get("slots")
	for k in range(1, SLOTS + 1):
		v.slots.append(entry.call(slots.get(str(k))) if slots is Dictionary else false)
	return v
