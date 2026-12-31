# SPDX-License-Identifier: GPL-3.0-or-later

## The Saves screen: the joint autosaves of both games (the newest and two older ones, dated), the
## slots 1-3 (date and place) with Load and Save, and this device's own saves ("Save now" and the autosave of "Play alone", and the
## game as it was before a load; a Load of one of these asks first). In a game it shows the client's
## view (the status line's "saves"); before a game (the Local game screen) it shows the files on this device (disk_view) and a Load
## only picks the save the game together starts from. Both games load together: the host decides, a guest's Load is a request.
extends ColorRect

const CpIndex := preload("res://cp_index.gd")
const UI := preload("res://ui.gd")
const Gamepad := preload("res://gamepad.gd")
const UITheme := preload("res://ui_theme.gd")
const Lang := preload("res://lang.gd")
const UIScale := preload("res://ui_scale.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const NoticeFilter := preload("res://notice_filter.gd")
const Notices := preload("res://notices.gd")

signal load_pressed(id: String)
signal save_pressed(k: int)
signal save_solo_pressed # "Save now" in "Play alone": the rolling own autosave, on demand (lua cp_save_solo)
signal answered(accept: bool)
signal back_pressed(pair: String) # "Go back to these": the saves of an older pair of the same players (lua cp_back)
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
	var focus_back := Gamepad.keep_focus(box)
	_fill()
	focus_back.call()


func _fill() -> void:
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
		rc[1].add_child(UI.label(Lang.t("If you load %s, both games, yours too, go back to that point. What you did after it is undone.") % source_text(req.get("label")), "DimLabel"))
		var row := HBoxContainer.new()
		row.add_child(UI.button(Lang.t("Accept"), func(): answered.emit(true), "primary"))
		row.add_child(UI.button(Lang.t("Reject"), func(): answered.emit(false)))
		rc[1].add_child(row)
		box.add_child(rc[0])
	if mine != "":
		box.add_child(UI.label(Lang.t("Waiting for Player 1 to answer your request."), "DimLabel"))
	var back := str(view.get("back", "")) if not before else "" # the way back to older saves is under way
	if back != "":
		var wait := UI.label(Lang.t("Waiting for your partner to answer. Nothing is saved together until then.") if back == "asked" else \
			Lang.t("Everybody said yes. The older save loads as soon as all of you stand still in the field."), "RowTitleLabel")
		wait.name = "saves_back_waits"
		box.add_child(wait)
	elif busy:
		box.add_child(UI.label(Lang.t("Saving or loading..."), "DimLabel"))
	var other: bool = together and not before and view.get("other", false) == true # the partner has another version of the app (lua Coop:saves_view)
	var can_load: bool = (before or together) and not busy and mine == "" and not other

	var auto := _list(view.get("auto"))
	var slots := _list(view.get("slots"))
	var own := _own_saves()
	var can_save: bool = together and not before and not busy and not other
	var any_slot := slots.any(func(e: Variant) -> bool: return e is Dictionary)
	if other: # said here too: the notice of the game goes away, and a list where nothing answers looked broken
		var why := UI.label(Lang.t("Your partner has another version of the app. Saving and loading together works again once both devices are updated. The saves you share are kept."), "RowTitleLabel")
		why.name = "saves_other_version"
		box.add_child(why)
	var none_shared: bool = other and auto.is_empty() and not any_slot
	if none_shared and own.is_empty():
		return
	if auto.is_empty() and not any_slot and not before: # where the player looks for them: before the lists that say there is nothing yet
		_back_rows()
	if auto.is_empty() and not any_slot and (own.is_empty() or before) and not can_save:
		var none := UI.empty_state(Lang.t("No saves yet"), Lang.t("The first autosave is taken once both of you are in the game."))
		none.name = "saves_empty"
		box.add_child(none)
		return
	if not none_shared:
		_shared_rows(auto, slots, can_load, can_save, together)
	if not (auto.is_empty() and not any_slot) and not before:
		_back_rows()

	if not own.is_empty() and not before:
		box.add_child(UI.label(Lang.t("On your own"), "HeadingLabel"))
		for o in own:
			var date := date_text(int(o[1].get("t", 0)))
			box.add_child(_row(str(o[0]) % date, str(o[1].get("zone", "")), o[1], not together and not busy, -1, date))


# The saves the same players share from before (a "No" to "Is this <name>?", a new game): both have to want them back
func _back_rows() -> void:
	var older := _list(view.get("backs"))
	if older.is_empty():
		return
	box.add_child(UI.label(Lang.t("Older saves"), "HeadingLabel"))
	for o: Variant in older:
		if not o is Dictionary:
			continue
		var who := NoticeFilter.name_for(str(o.get("name", "")))
		var date := date_text(int(o.get("t", 0)))
		var ask := func(): _ask_back(str(o.get("p", "")), who)
		var b := UI.button(Lang.t("Go back to these"), ask)
		b.name = "Back " + str(o.get("p", ""))
		b.disabled = view.get("busy", false) == true or str(view.get("back", "")) != "" or str(view.get("mine", "")) != ""
		var tail := HBoxContainer.new()
		tail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tail.add_child(b)
		var row := fit_row(UI.list_row(Lang.t("With %s · %s") % [who, date] if who != "" else Lang.t("With your partner · %s") % date, str(o.get("zone", "")), ask, tail))
		row.focus_mode = Control.FOCUS_NONE # the button at its end takes the focus
		row.disabled = b.disabled
		box.add_child(row)


func _ask_back(pair: String, who: String) -> void:
	UI.choice(Notices.who_title(who, true), Lang.t("Your partner is asked too.") + " " + Notices.back_body(),
		[{"text": Lang.t("Ask your partner"), "kind": "primary", "name": "confirm", "on": func(): back_pressed.emit(pair)},
		{"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"}], {"owner": self, "name": "back_ask"})


# The saves of both: the history and the three checkpoints
func _shared_rows(auto: Array, slots: Array, can_load: bool, can_save: bool, with_partner: bool) -> void:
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
	if not with_partner and not before:
		box.add_child(UI.label(apart_text(str(view.get("apart", ""))), "CaptionLabel"))


## Why the two games cannot be saved together now (lua Coop:_cp_apart; "" = no partner in the room)
static func apart_text(apart: String) -> String:
	match apart:
		"silent":
			return Lang.t("Your partner's game is not answering. Saving together works again when it does.")
		"other":
			return Lang.t("Your partner has another version of the app. Saving and loading together works again once both devices are updated. The saves you share are kept.")
		"unproved":
			return Lang.t("Saving together waits until the games have confirmed who is playing. If a question about that is open on any device, answer it first.")
	return Lang.t("Checkpoints save both games: play with your partner.")


# This device's own saves as [title with %s for the date, entry]: the "Save now" one, the autosave, the copies from before a load
# (newest first, as the client lists them)
func _own_saves() -> Array:
	var out: Array = []
	if view.get("hand") is Dictionary:
		out.append([Lang.t("Your own save · %s"), view.hand])
	if view.get("solo") is Dictionary:
		out.append([Lang.t("Your own autosave · %s"), view.solo])
	for e in _list(view.get("before")):
		if e is Dictionary:
			out.append([Lang.t("Your game while your partner was away · %s") if e.get("apart") == true else Lang.t("Your game before a load · %s"), e])
	return out


# A load of one of this device's own saves replaces the game at once: ask first
func _ask_load(id: String, date: String) -> void:
	UI.choice(Lang.t("Load this save?"), Lang.t("Your game goes back to %s. The game as it is now stays in this list if you are walking around freely.") % date,
		[{"text": Lang.t("Load"), "kind": "primary", "name": "confirm", "on": func(): load_pressed.emit(id)},
		{"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"}], {"owner": self, "name": "load_own_ask"})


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
		parts.append(Lang.t("Both games save together: after a story moment, at a story door, every 5 minutes and after a save in the game. A load loads both games. The game as it was stays in this list if you are walking around freely."))
	else:
		parts.append(Lang.t("Your saves together load when your partner is in the game. Alone, the saves under \"On your own\" load."))
	parts.append(Lang.t("Save from the game's own menu (START > SAVE): it goes into that save file. Autosave also keeps checkpoints here."))
	parts.append(Lang.t("The checkpoints are extra saves of both games, not the game's own save."))
	if view.get("can_solo", false) == true and not before:
		parts.append(Lang.t("Save now keeps your game as it is, to load later, until you press Save now again. The game's own save is still START > SAVE."))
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
func _row(head_text: String, note: String, e: Dictionary, may_load: bool, k: int, ask := "") -> Control:
	var id := str(e.get("id", ""))
	var tail := HBoxContainer.new()
	tail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tail.add_theme_constant_override("separation", 8)
	var load_cb := Callable()
	var caption := note
	if not before and together() and id != "" and e.get("both", true) == false and view.get("other", false) != true:
		caption += (" · " if caption != "" else "") + Lang.t("Your partner's game does not have it.")
	if id != "":
		load_cb = func(): load_pressed.emit(id)
		if ask != "": # ask: the date of one of this device's own saves
			load_cb = func(): _ask_load(id, ask)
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
	if Lang.code == "ko": # Korean reads the month before the day ("12월 27일")
		return "%s %d일 %02d:%02d" % [month, d.day, d.hour, d.minute]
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
