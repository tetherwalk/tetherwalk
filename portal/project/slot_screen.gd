# SPDX-License-Identifier: GPL-3.0-or-later

## The game slots of one game.
## Up to six slots per game. Each shows its kind (together or alone, fixed when it is created), when it was last played and whether it holds a
## game. An empty place creates a slot: the kind and a profile as its starting template (and, on the two hacks that have systems of their own,
## the portal's or the hack's configuration). A slot can be deleted, restarted with the same settings, or have its settings copied into
## another empty slot; each of those goes through the slot store (slot_store.gd) and asks first where something is lost.
## The screen holds no rule values: "Settings" hands the slot to main.gd, which opens the settings page on it.
## The same screen is the step before every way to play (Create a room, Join, Play alone, the Local game): `for_play` names the kind the
## lobby's button plays, only the slots of that kind (and the free places that can take it) are listed, and `chosen` is marked and focused
## (main.gd passes the slot this partner's pair id is in, else the one played last: preselect).
extends ColorRect

# The lobby's one play entry lists every game of the selected ROM, together and alone: the game picked decides how it is played (the alone one by
# the player on their own, the together one with the partner). The kinds of `for_play` are "together" and "alone" (a way of playing that is
# only one of them: Create a room, Join, the old buttons) and FOR_ANY.
const FOR_ANY := "any"

const UI := preload("res://ui.gd")
const Lang := preload("res://lang.gd")
const NameStep := preload("res://name_step.gd")
const Settings := preload("res://settings.gd")
const SlotStore := preload("res://slot_store.gd")
const RomLibrary := preload("res://rom_library.gd")
const Profiles := preload("res://profiles.gd")
const HackCfg := preload("res://hack_cfg.gd")
const Notices := preload("res://notices.gd")
const SavesScreen := preload("res://saves_screen.gd")
const UITheme := preload("res://ui_theme.gd")

signal closed
signal play_slot(slot: int, kind: String) # "Play" on a slot (a new game when it holds none)
signal open_settings(slot: int)
signal changed # a slot was created, deleted, reset or copied: the library card redraws

var store: SlotStore
var lib: RomLibrary
var sha1 := ""
var game_name := ""
var settings: Settings # for the profile templates; the caller has set its lacks, scopes and game_name for this game
var cfg: ConfigFile
var hack_id := ""
var busy: Callable = func() -> bool: return false # a game or a room is open on this device: nothing can be deleted

var box: VBoxContainer
var creating := 0 # the slot a "New game" card is open for (0 = none)
var pick_kind := "" # "" until the player says who plays it
var pick_template := ""
var pick_config := HackCfg.CONFIG_PORTAL
var pick_mode := HackCfg.MODE_ASK
var create_options := false # The create card shows Create and a summary; the four questions are behind "Options"
var message := "" # the last thing refused, said at the top
var for_play := "" # "together" / "alone" / FOR_ANY while the player picks the game the lobby's button plays; "" = the "Games..." list
var extra_acts: Array = [] # Actions a caller adds to a save file's menu (the lobby's partner rename)
var chosen := 0 # The slot marked as the one to play (preselect)


func setup(p_store: SlotStore, p_sha1: String, p_name: String, p_settings: Settings, p_cfg: ConfigFile, p_hack_id := "") -> void:
	store = p_store
	lib = p_store.lib
	sha1 = p_sha1
	game_name = p_name
	settings = p_settings
	cfg = p_cfg
	hack_id = p_hack_id
	UITheme.ground(self) # The page ground token, like every other full screen
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var p := UI.page(720, 8)
	add_child(p[0])
	box = p[1]
	refresh()
	_focus_chosen.call_deferred()


## The slot a returning player most likely wants, among the slots of `kind` (`rows` = SlotStore.list): `pair_slot` (the one whose
## checkpoints hold this partner's pair id) when it is of that kind; else the one a game was last started from; else the newest saved game;
## else the first configured one; else a free place (the kind's usual number, together 1 and alone 2, if free; else the first one); 0 = none.
static func preselect(rows: Array, kind: String, pair_slot := 0) -> int:
	var mine := rows.filter(func(r: Dictionary) -> bool: return r.configured and (kind == FOR_ANY or str(r.kind) == kind))
	for r: Dictionary in mine:
		if int(r.slot) == pair_slot:
			return pair_slot
	var best := 0
	var top := 0
	for r: Dictionary in mine:
		if int(r.get("played", 0)) > top:
			top = int(r.get("played", 0))
			best = int(r.slot)
	if best != 0:
		return best
	top = -1
	for r: Dictionary in mine:
		if r.has_game and int(r.time) > top:
			top = int(r.time)
			best = int(r.slot)
	if best != 0:
		return best
	if not mine.is_empty():
		return int(mine[0].slot)
	var usual := RomLibrary.SLOT_ALONE if kind == SlotStore.KIND_ALONE else RomLibrary.SLOT_TOGETHER # any free place takes any kind; this one first, as free_slot does
	var first := 0
	for r: Dictionary in rows:
		if not r.configured and not r.has_game and takes(int(r.slot), kind):
			if int(r.slot) == usual:
				return usual
			if first == 0:
				first = int(r.slot)
	return first


## A free place `n` can become a slot of `kind`. Every place takes either kind (places 1 and 2 were once fixed, together
## and alone; the kind is now chosen for a new game in any place and stays fixed once created). Kept as a function so callers state what they ask.
static func takes(_n: int, kind: String) -> bool:
	return kind == FOR_ANY or SlotStore.KINDS.has(kind)


## The slot's title, in the glossary's noun: "Save file 3 · Together"
static func title_of(n: int, kind: String) -> String:
	if kind == SlotStore.KIND_ALONE:
		return Lang.t("Save file %d · Alone") % n
	if kind == SlotStore.KIND_TOGETHER:
		return Lang.t("Save file %d · Together") % n
	return Lang.t("Save file %d") % n


func refresh() -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	var back := UI.button(Lang.t("Back"), func(): closed.emit())
	back.name = "Back"
	box.add_child(UI.sub_header(back, UI.label(Lang.t("Save files") if for_play == "" else Lang.t("Which save file?"), "TitleLabel", false)))
	var head := HBoxContainer.new() # the ROM's name, one caption and the ⓘ that holds the rest
	head.add_theme_constant_override("separation", 8)
	var name_col := VBoxContainer.new()
	name_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_col.add_child(UI.label(game_name, "HeadingLabel"))
	var cap := UI.label(_caption(), "CaptionLabel")
	cap.name = "slot_caption"
	name_col.add_child(cap)
	head.add_child(name_col)
	head.add_child(UI.info_button(Lang.t("Save files"), _help()))
	box.add_child(head)
	if message != "":
		var m := UI.label(message, "DimLabel")
		m.name = "slot_message"
		box.add_child(m)
	var rows := store.list(sha1, cfg)
	var shown := 0
	for r: Dictionary in rows:
		if not _listed(r):
			continue
		shown += 1
		if creating == int(r.slot):
			box.add_child(_create_card(int(r.slot)))
		else:
			box.add_child(_slot_card(r, rows))
	if shown == 0: # picking: every place holds a save file of the other kind
		var none := UI.empty_state(Lang.t("No save file is free for this kind"), Lang.t("Delete one in Save files first."))
		none.name = "slot_none"
		box.add_child(none)


# The one line of help under the ROM's name; the full explanation is behind the ⓘ
func _caption() -> String:
	if for_play == "":
		return Lang.t("Up to six save files for this ROM. Each keeps its own rules.")
	return Lang.t("The one you played last is selected.")


func _help() -> String:
	if for_play == SlotStore.KIND_ALONE:
		return Lang.t("Pick the save file you play alone, or start a new one. The one you played last is selected.")
	if for_play == FOR_ANY:
		return Lang.t("Pick the save file to play, or start a new one. A save file played together is played with your partner; one played alone, by yourself. The one you played last is selected.")
	if for_play != "":
		return Lang.t("Pick the save file you play with your partner, or start a new one. The one you played last is selected.")
	return Lang.t("Up to six save files for this ROM. Each keeps its own rules and its own saved game. Together or alone is chosen when the save file is created and stays.")


# Picking a game to play lists the slots of that kind and the free places that can take it; the "Games..." list shows all six
func _listed(r: Dictionary) -> bool:
	if for_play == "":
		return true
	if r.configured:
		return for_play == FOR_ANY or str(r.kind) == for_play
	return not r.has_game and takes(int(r.slot), for_play)


func _focus_chosen() -> void:
	if for_play == "" or chosen == 0:
		return
	var b := find_child("slot_play_%d" % chosen, true, false) as Button
	if b == null:
		b = find_child("slot_new_%d" % chosen, true, false) as Button
	if b != null and b.is_visible_in_tree():
		b.grab_focus()


# One save file = one list row: its title, when it was last played, and the action it is for (Continue / Start, or New save file for a
# free place) at the end. In the "Save files" list the overflow (⋯) holds the rest: Rules..., Copy rules..., New game with the same
# rules, Delete. Picking a save file to play keeps to the action and Rules....
func _slot_card(r: Dictionary, rows: Array) -> Control:
	var n := int(r.slot)
	var marked := for_play != "" and n == chosen
	var lead := "primary" if for_play == "" or marked else ""
	var caption: String
	if r.has_game:
		var when: String = SavesScreen.date_text(int(r.time)) if int(r.time) > 0 else Lang.t("unknown date")
		caption = Lang.t("Has a save · last played %s") % when
	elif r.configured:
		caption = Lang.t("Empty: no game started yet. Every rule can still be changed.")
	else:
		caption = Lang.t("Free save file")
	var title := title_of(n, str(r.kind)) if r.configured else Lang.t("Save file %d") % n
	if r.configured and str(r.get("name", "")) != "": # The slot's own name leads; its number and kind move to the caption
		caption = title + " · " + caption
		title = str(r.name)
	var tail := HBoxContainer.new()
	tail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tail.add_theme_constant_override("separation", 8)
	var act: Callable
	if marked:
		var sel := UI.badge(Lang.t("Selected"), "info")
		sel.name = "slot_chosen_%d" % n
		tail.add_child(sel)
	if not r.configured:
		act = func(): _open_create(n)
		var new_game := UI.button(Lang.t("New save file..."), act, lead)
		new_game.name = "slot_new_%d" % n
		tail.add_child(new_game)
	else:
		act = func(): play_slot.emit(n, str(r.kind))
		var play := UI.button(Lang.t("Continue") if r.has_game else Lang.t("Start"), act, lead)
		play.name = "slot_play_%d" % n
		tail.add_child(play)
		if for_play != "": # Picking keeps to play and its rules; the rest stays in Save files
			var rules := UI.button(Lang.t("Rules"), func(): open_settings.emit(n), "ghost")
			rules.name = "slot_settings_%d" % n
			tail.add_child(rules)
		else:
			var more := UI.button("⋯", func(): _open_menu(n, r, rows), "ghost")
			more.name = "slot_more_%d" % n
			more.tooltip_text = Lang.t("More")
			tail.add_child(more)
	var row := SavesScreen.fit_row(UI.list_row(title, caption, act, tail))
	row.name = "slot_%d" % n
	row.focus_mode = Control.FOCUS_NONE # the buttons at its end take the focus
	row.find_child("title", true, false).name = "slot_title_%d" % n
	row.find_child("caption", true, false).name = "slot_state_%d" % n
	return row


# The overflow of a save file in the Save files list (a bottom sheet on a compact view)
func _open_menu(n: int, r: Dictionary, rows: Array) -> void:
	var acts: Array = []
	var rename := {"text": Lang.t("Rename..."), "kind": "", "cancel": false, "name": "slot_rename_%d" % n, "on": func(): _rename_dialog(n, r)}
	var guest := is_guest_game(store.get_slot(sha1, n, cfg))
	if guest:
		rename["disabled"] = true # the game's name is the host's: it reaches this device by itself
	acts.append(rename)
	acts.append({"text": Lang.t("Rules"), "kind": "", "cancel": false, "name": "slot_settings_%d" % n, "on": func(): open_settings.emit(n)})
	var copy := {"text": Lang.t("Copy rules..."), "kind": "", "cancel": false, "name": "slot_copy_%d" % n, "on": func(): _ask_copy(n, rows)}
	if _targets(n, rows).is_empty():
		copy["disabled"] = true
	acts.append(copy)
	if r.has_game:
		acts.append({"text": Lang.t("New game with the same rules"), "kind": "", "cancel": false, "name": "slot_reset_%d" % n, "on": func(): _ask_reset(n, str(r.kind))})
	acts.append({"text": Lang.t("Delete save file") if r.has_game else Lang.t("Delete this save file"), "kind": "danger", "cancel": false, "name": "slot_delete_%d" % n, "on": func(): _ask_delete(n, str(r.kind), r.has_game)})
	for extra: Dictionary in extra_acts:
		acts.append(extra)
	acts.append({"text": Lang.t("Cancel"), "kind": "", "cancel": true, "name": "cancel"})
	UI.choice(str(r.name) if str(r.get("name", "")) != "" else title_of(n, str(r.kind)), Lang.t("Only the host can rename this game. Its name reaches this device when you are connected.") if guest else "", acts,
		{"name": "slot_menu", "owner": self})


## The same menu for a save file listed outside this screen (the lobby's My games cards): a screen set up for that game, never shown
func open_menu(n: int) -> void:
	var rows := store.list(sha1, cfg)
	if n >= 1 and n <= rows.size():
		_open_menu(n, rows[n - 1], rows)


## A together game this device joined: the host owns its name (docs/protocol.md "The game's name")
static func is_guest_game(rec: Dictionary) -> bool:
	return str(rec.get("kind", "")) == SlotStore.KIND_TOGETHER and str(rec.get("role", "")) == "guest"


# Rename: a field in a dialog. A name the rules refuse is not saved: the line under the field says why.
func _rename_dialog(n: int, r: Dictionary) -> void:
	var current := str(r.get("name", "")) if str(r.get("name", "")) != "" else game_name
	NameStep.rename_dialog(self, Lang.t("Rename"), SlotStore.clean_name(current), func(text: String): rename_to(n, text),
		{"dialog": "slot_rename_dialog", "field": "slot_rename_field", "save": "slot_rename_save"})


## Stores a new name for the slot and redraws; says why when it cannot
func rename_to(n: int, text: String) -> void:
	var why := store.rename(sha1, n, text, cfg)
	if why == "empty_name":
		message = Lang.t("The name cannot be empty.")
	elif why != "":
		message = _why(why)
	else:
		message = ""
		changed.emit()
	refresh()


# ---- a new game ---------------------------------------------------------------------------------------------------------------

func _open_create(n: int) -> void:
	creating = n
	pick_kind = "" # Nothing is preselected: the player says who plays it, and Create waits for it
	if for_play != "" and for_play != FOR_ANY:
		pick_kind = for_play # The lobby's button already said who plays it (FOR_ANY: the player says it here)
	pick_template = _default_template() # The profile the first-run assistant picked (an empty or unavailable one: the default settings)
	pick_config = HackCfg.CONFIG_PORTAL
	pick_mode = HackCfg.MODE_ASK
	create_options = false
	message = ""
	refresh()


# The starting settings a new game begins with: [portal] default_profile (the assistant's last step), when this game offers it
func _default_template() -> String:
	var id := str(cfg.get_value("portal", "default_profile", "")) if cfg != null else ""
	if id == "":
		return ""
	for p in Profiles.available(false, settings.lacks):
		if str(p.id) == id:
			return id
	return ""


func _create_card(n: int) -> Control:
	var c := UI.card(Lang.t("New save file %d") % n)
	c[0].name = "slot_create"
	var b: VBoxContainer = c[1]
	var summary := UI.label(_summary(), "DimLabel")
	summary.name = "slot_create_summary"
	b.add_child(summary)
	var kind_fixed := for_play != "" and for_play != FOR_ANY # a way of playing that is only one kind already said it
	if not kind_fixed: # Who plays it is asked out in the open, with nothing preselected
		b.add_child(UI.label(Lang.t("How will you play?"), "DimLabel"))
		var kind := OptionButton.new()
		kind.name = "ctl_kind"
		UI.fit_option(kind)
		kind.add_item(Lang.t("Together with a partner"))
		kind.add_item(Lang.t("Alone"))
		kind.selected = -1 if pick_kind == "" else (1 if pick_kind == SlotStore.KIND_ALONE else 0)
		kind.item_selected.connect(func(i: int):
			pick_kind = SlotStore.KIND_ALONE if i == 1 else SlotStore.KIND_TOGETHER
			refresh())
		b.add_child(kind)
	var row := HBoxContainer.new()
	var ok := UI.button(Lang.t("Create"), _create, "primary")
	ok.name = "slot_create_ok"
	ok.disabled = pick_kind == ""
	row.add_child(ok)
	var cancel := UI.button(Lang.t("Cancel"), func():
		creating = 0
		refresh())
	cancel.name = "slot_create_cancel"
	row.add_child(cancel)
	var more := UI.button(Lang.t("Options"), func():
		create_options = not create_options
		refresh())
	more.name = "slot_create_options"
	more.toggle_mode = true
	more.button_pressed = create_options
	b.add_child(row)
	b.add_child(more)
	var opts := VBoxContainer.new() # kept in the tree while closed, hidden: the controls keep their state across a redraw
	opts.name = "slot_create_fields"
	opts.visible = create_options
	b.add_child(opts)
	b = opts
	b.add_child(UI.label(Lang.t("Starting settings"), "DimLabel"))
	var tpl := OptionButton.new()
	tpl.name = "ctl_template"
	UI.fit_option(tpl)
	tpl.add_item(Lang.t("The default settings"))
	var ids: Array = [""]
	for p in Profiles.available(false, settings.lacks):
		tpl.add_item(Lang.t(str(p.name)))
		ids.append(str(p.id))
	tpl.selected = maxi(0, ids.find(pick_template))
	tpl.item_selected.connect(func(i: int):
		pick_template = str(ids[i])
		summary.text = _summary())
	b.add_child(tpl)
	if hack_id != "":
		b.add_child(UI.label(Lang.t("Configuration"), "DimLabel"))
		var conf := OptionButton.new()
		conf.name = "ctl_hack_config"
		UI.fit_option(conf)
		conf.add_item(Lang.t("Portal configuration"))
		conf.add_item(Lang.t("Hack configuration"))
		conf.selected = 1 if pick_config == HackCfg.CONFIG_HACK else 0
		conf.item_selected.connect(func(i: int):
			pick_config = HackCfg.CONFIG_HACK if i == 1 else HackCfg.CONFIG_PORTAL
			refresh())
		b.add_child(conf)
		if pick_config == HackCfg.CONFIG_PORTAL:
			b.add_child(UI.label(Lang.t("Hack difficulty mode"), "DimLabel"))
			var mode := OptionButton.new()
			mode.name = "ctl_hack_mode"
			UI.fit_option(mode)
			mode.add_item(Lang.t("Ask in the game"))
			var mids: Array = [HackCfg.MODE_ASK]
			for m in HackCfg.modes(hack_id):
				mode.add_item(str(m[1]))
				mids.append(str(m[0]))
			mode.selected = maxi(0, mids.find(pick_mode))
			mode.item_selected.connect(func(i: int):
				pick_mode = str(mids[i])
				summary.text = _summary())
			b.add_child(mode)
		else:
			b.add_child(UI.label(Lang.t("The hack decides what overlaps with the mod: difficulty, randomizer, level caps and experience. Those options are greyed below; the pair and challenge rules stay the mod's."), "DimLabel"))
	return c[0]


## The name of the rules a new game starts with: the first-run profile ("Easy"), or "Original" for the default settings
func rules_name() -> String:
	for p in Profiles.available(false, settings.lacks):
		if str(p.id) == pick_template:
			return Lang.t(str(p.name))
	return Lang.t("Original")


# The one line the card shows while the questions are folded: the answers it would create with ("Together · Original · Hack: Ask in the game")
func _summary() -> String:
	var parts: Array = []
	if pick_kind != "":
		parts.append(Lang.t("Alone") if pick_kind == SlotStore.KIND_ALONE else Lang.t("Together"))
	parts.append(rules_name())
	if hack_id != "":
		if pick_config == HackCfg.CONFIG_HACK:
			parts.append(Lang.t("Hack: %s") % Lang.t("Hack configuration"))
		else:
			var mode := Lang.t("Ask in the game")
			for m in HackCfg.modes(hack_id):
				if str(m[0]) == pick_mode:
					mode = str(m[1])
			parts.append(Lang.t("Hack: %s") % mode)
	return " · ".join(parts)


## Esc, B and Android back while the create card is open close the card, not the screen (main.gd's screen stack asks first); true when it did
func close_card() -> bool:
	if creating == 0:
		return false
	creating = 0
	refresh()
	return true


func _create() -> void:
	if pick_kind == "":
		return
	var n := creating
	var extra := {}
	if hack_id != "":
		extra = {"hack_config": pick_config, "hack_mode": pick_mode if pick_config == HackCfg.CONFIG_PORTAL else HackCfg.MODE_ASK}
	var out: Dictionary
	if pick_template != "":
		out = Profiles.seed_slot(store, settings, sha1, n, pick_kind, pick_template, cfg)
	else:
		out = store.create(sha1, pick_kind, n, {}, {}, cfg)
	if out.has("error"):
		message = _why(str(out.error))
	else:
		message = ""
		store.update(sha1, n, {"name": SlotStore.clean_name(game_name)}, cfg) # Named after the game; the player renames it from the card
		if not extra.is_empty():
			var why := store.update(sha1, n, {"settings": extra}, cfg)
			if why != "":
				message = _why(why)
		changed.emit()
		chosen = n # The new game is the one to start
	creating = 0
	refresh()
	_focus_chosen.call_deferred()


## The New game wizard creates its save file through the same code as the "New save file" card: the free place `n`, `kind`, the first-run
## profile and the hack's default configuration, named after the game. Returns "" or the sentence the card would show.
func create_game(n: int, kind: String) -> String:
	creating = n
	pick_kind = kind
	pick_template = _default_template()
	pick_config = HackCfg.CONFIG_PORTAL
	pick_mode = HackCfg.MODE_ASK
	message = ""
	_create()
	if message == "":
		store.update(sha1, n, {"provisional": true}, cfg) # a wizard's or a join's file: freed again if its game never runs (SlotStore.free_if_unplayed)
	return message


## The usual delete confirmation (or the in-game variant while a game runs) for a save file, from the wizard that offers to replace one
func replace_slot(n: int) -> void:
	var rows := store.list(sha1, cfg)
	if n >= 1 and n <= rows.size():
		_ask_delete(n, str(rows[n - 1].kind), rows[n - 1].has_game)


# ---- delete, reset, copy ------------------------------------------------------------------------------------------------------

func _ask_delete(n: int, kind: String, has_game: bool) -> void:
	if busy.call():
		Notices.open("D43", self)
		return
	Notices.open("D46", self, {"slot": n, "kind": kind, "name": game_name, "game": has_game}, {"delete": func(): _delete(n)})


func _delete(n: int) -> void:
	var why := store.delete(sha1, n, cfg)
	message = _why(why) if why != "" else ""
	if why == "":
		changed.emit()
	refresh()


func _ask_reset(n: int, kind: String) -> void:
	if busy.call():
		Notices.open("D43", self)
		return
	Notices.open("D47", self, {"slot": n, "kind": kind, "name": game_name}, {"reset": func(): _reset(n)})


func _reset(n: int) -> void:
	var why := store.reset(sha1, n, cfg)
	message = _why(why) if why != "" else ""
	if why == "":
		changed.emit()
	refresh()


# The places that can take a copy of slot `from`'s settings: any other slot with no game
func _targets(from: int, rows: Array) -> Array:
	var out: Array = []
	for r: Dictionary in rows:
		if int(r.slot) != from and r.empty:
			out.append(r)
	return out


# "Copy settings...": asks which empty place gets them (a button each), then confirms when that place already has settings of its own
func _ask_copy(from: int, rows: Array) -> void:
	var acts: Array = []
	for r: Dictionary in _targets(from, rows):
		var to := int(r.slot)
		var label: String = Lang.t("Save file %d") % to if not r.configured else title_of(to, str(r.kind))
		acts.append({"text": label, "kind": "", "cancel": false, "name": "copy_to_%d" % to, "on": func(): _copy(from, to, r.configured)})
	acts.append({"text": Lang.t("Cancel"), "kind": "", "cancel": true, "name": "cancel"})
	UI.choice(Lang.t("Copy the rules to which save file?"), Lang.t("Only empty save files can take them. The save and the cheat log do not travel."), acts, {"name": "D48", "owner": self})


func _copy(from: int, to: int, configured: bool) -> void:
	if not configured:
		_do_copy(from, to)
		return
	Notices.open("D49", self, {"slot": to}, {"replace": func(): _do_copy(from, to)})


func _do_copy(from: int, to: int) -> void:
	var why := store.copy_settings(sha1, from, to, cfg)
	message = _why(why) if why != "" else ""
	if why == "":
		changed.emit()
	refresh()


func _why(code: String) -> String:
	match code:
		"has_game":
			return Lang.t("That save file holds a save: delete it first.")
		"slot_taken":
			return Lang.t("That save file is already in use.")
		"cannot_write", "cannot_delete":
			return Lang.t("The change could not be saved on this device.")
		"unknown_profile":
			return Lang.t("That profile does not exist.")
	return Lang.t("Nothing was changed.")
