# SPDX-License-Identifier: GPL-3.0-or-later

extends ColorRect
## The New game wizard. Which game (skipped when one is playable), then "How will you play?" with two
## big mandatory choices and nothing preselected, then a line with the rules ("Rules: Original" and Change), then Create. The save file is the
## first free one of the game and is named after it (slot_store.gd); when all six are full it asks which one to replace first, with the usual
## delete confirmation. Alone and Together are told to main.gd, which starts the game or opens the host screen (local_game.gd host_only).

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const Lang := preload("res://lang.gd")
const SlotStore := preload("res://slot_store.gd")
const SlotScreen := preload("res://slot_screen.gd")
const Settings := preload("res://settings.gd")
const NameStep := preload("res://name_step.gd")

const SHORT_VIEW := 480.0 # units of height under which the view is short: a phone lying down

signal closed
signal started(sha1: String, slot: int, kind: String) # the save file is made: play it (kind "alone" or "together")
signal two_here # both players on this PC, in one window: the wizard closes and makes nothing (two_players.gd takes it from there)
signal open_rules(slot: int) # Change: the rules page of the new save file

var store: SlotStore
var cfg: ConfigFile
var settings: Settings
var games: Array = [] # [{sha1, name}] the games that can be played now
var prepare: Callable # main.gd's: (sha1) -> {name, hack_id}; selects the game and readies the rules for it
var busy: Callable = func() -> bool: return false
var sha1 := ""
var game_name := ""
var kind := "" # SlotStore.KIND_TOGETHER / KIND_ALONE; "" until the player chooses
var step := "" # "game", "full" or "how"
var slot := 0 # the save file this wizard made (for Change), 0 = none yet
var message := ""
var one_window := false # this PC can put both players in one window now (TwoPlayers.offered)
var join_mode := false # A first join needs a free save file of one game: no questions, `started` (kind together, slot 0) comes as soon as there is one
var _helper: SlotScreen
var _box: VBoxContainer
var _kinds: BoxContainer # the two ways to play
var _snapshot := ""
var _done := false
var _names: NameStep # the naming step of a together game, over the wizard
var _made_by_create := false # the save file under the naming step was made by Create, not by Change


func setup(p_store: SlotStore, p_cfg: ConfigFile, p_settings: Settings, p_games: Array, p_prepare: Callable) -> void:
	store = p_store
	cfg = p_cfg
	settings = p_settings
	games = p_games
	prepare = p_prepare
	UITheme.ground(self)
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var p := UI.page(720, 8)
	add_child(p[0])
	_box = p[1]
	resized.connect(_turn_kinds) # the phone turned over
	visibility_changed.connect(func(): if visible: refresh()) # back from the rules page
	if games.size() == 1:
		_pick_game(str(games[0].sha1))
	else:
		_go("game")


## The lowest save file that is neither configured nor holds a game, 0 when all are taken (rows: SlotStore.list)
static func first_free(rows: Array) -> int:
	for r in rows:
		if not r.configured and not r.has_game:
			return int(r.slot)
	return 0


static func is_full(rows: Array) -> bool:
	return first_free(rows) == 0


func _rows() -> Array:
	return store.list(sha1, cfg)


func _go(s: String) -> void:
	step = s
	message = ""
	_draw()


func _pick_game(p_sha1: String) -> void:
	sha1 = p_sha1
	var info: Dictionary = prepare.call(sha1)
	for g in games:
		if str(g.sha1) == sha1:
			game_name = str(g.name)
	if game_name == "":
		game_name = str(info.get("name", ""))
	if is_instance_valid(_helper):
		_helper.queue_free()
	_helper = SlotScreen.new()
	_helper.busy = busy
	_helper.visible = false
	_helper.setup(store, sha1, game_name, settings, cfg, str(info.get("hack_id", "")))
	_helper.changed.connect(func(): if step == "full": _recheck())
	add_child(_helper)
	kind = ""
	slot = 0
	if join_mode and not is_full(_rows()):
		started.emit.call_deferred(sha1, 0, SlotStore.KIND_TOGETHER)
		return
	_go("full" if is_full(_rows()) else "how")


# After a replace: the first free place exists now, so the questions come
func _recheck() -> void:
	if not is_full(_rows()):
		if join_mode:
			_done = true
			started.emit(sha1, 0, SlotStore.KIND_TOGETHER)
			return
		_go("how")
	else:
		_draw()


func _draw() -> void:
	for c in _box.get_children():
		_box.remove_child(c)
		c.queue_free()
	var back := UI.button(Lang.t("Back"), request_back)
	back.name = "ng_back"
	_box.add_child(UI.sub_header(back, UI.label(Lang.t("Join with a code") if join_mode else Lang.t("New game"), "TitleLabel", false)))
	match step:
		"game":
			_draw_games()
		"full":
			_draw_full()
		"how":
			_draw_how()


func _draw_games() -> void:
	var head := UI.label(Lang.t("Which game?"), "HeadingLabel")
	head.name = "ng_heading"
	_box.add_child(head)
	for i in games.size():
		var g: Dictionary = games[i]
		var row := UI.button(str(g.name), func(): _pick_game(str(g.sha1)))
		row.custom_minimum_size.y = 72.0
		row.name = "ng_game_%d" % i
		_box.add_child(row)


# All six save files of the game hold something: pick the one to replace (the delete is confirmed by the usual dialog)
func _draw_full() -> void:
	var head := UI.label(Lang.t("All six save files of %s are full") % game_name, "HeadingLabel")
	head.name = "ng_heading"
	_box.add_child(head)
	_box.add_child(UI.label(Lang.t("Pick the one to replace. Its game and saved progress are deleted after you confirm."), "DimLabel"))
	for r in _rows():
		var n := int(r.slot)
		var caption := Lang.t("Together with a partner") if str(r.kind) == SlotStore.KIND_TOGETHER else Lang.t("Alone")
		var row := UI.list_row(SlotStore.display_name(str(r.name), game_name, n), caption, func(): _helper.replace_slot(n),
			UI.label(Lang.t("Replace"), "ErrorLabel", false)) # the colour of what deletes
		row.name = "ng_full_%d" % n
		_box.add_child(row)


func _draw_how() -> void:
	var head := UI.label(Lang.t("How will you play?"), "HeadingLabel")
	head.name = "ng_heading"
	_box.add_child(head)
	_kinds = BoxContainer.new()
	_kinds.name = "ng_kinds"
	_kinds.add_theme_constant_override("separation", 12)
	_box.add_child(_kinds)
	var locked := slot > 0 # the save file exists (Change made it) and a save file's kind never changes
	for k in [SlotStore.KIND_TOGETHER, SlotStore.KIND_ALONE]:
		var b := UI.button(Lang.t("Together with a partner") if k == SlotStore.KIND_TOGETHER else Lang.t("Alone"), _choose.bind(k),
			"chosen" if kind == k else "") # The chosen way is not a second primary: Create is the screen's one
		b.name = "ng_kind_" + str(k)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.disabled = locked and kind != k
		_kinds.add_child(b)
	_turn_kinds()
	# With a game together already saved, "Play together on this PC" goes on with that one: it would not be a new game
	if one_window and not locked and not _rows().any(func(r: Dictionary) -> bool: return r.get("kind", "") == SlotStore.KIND_TOGETHER):
		var here := UI.button(Lang.t("Two players in one window"), func(): two_here.emit())
		here.name = "ng_two_here"
		_box.add_child(here)
	var rules := HBoxContainer.new()
	rules.add_theme_constant_override("separation", 12)
	var rl := UI.label(Lang.t("Rules: %s") % _rules_text(), "DimLabel")
	rl.name = "ng_rules"
	rl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rules.add_child(rl)
	var change := UI.button(Lang.t("Change"), _change_rules)
	change.name = "ng_rules_change"
	change.disabled = kind == ""
	rules.add_child(change)
	_box.add_child(rules)
	var hint_text := message
	if hint_text == "" and kind == "":
		hint_text = Lang.t("Choose how you will play first.")
	elif hint_text == "" and kind == SlotStore.KIND_TOGETHER: # two copies that differ cannot play together: said before the other device is out
		hint_text = Lang.t("Your partner needs this same game, in the same language.")
	var hint := UI.label(hint_text, "DimLabel")
	hint.name = "ng_hint"
	hint.visible = hint_text != ""
	_box.add_child(hint)
	var create := UI.button(Lang.t("Create"), _create, "primary" if kind != "" else "")
	create.name = "ng_create"
	create.disabled = kind == ""
	_box.add_child(create)


# On a short view (a phone lying down) the two ways stand side by side: one under the other they pushed Create off the screen
func _turn_kinds() -> void:
	if not is_instance_valid(_kinds) or not is_inside_tree():
		return
	var tall := get_viewport_rect().size.y >= SHORT_VIEW
	_kinds.vertical = tall
	for b: Control in _kinds.get_children():
		b.custom_minimum_size = Vector2(0.0, 96.0 if tall else 56.0)


func _choose(k: String) -> void:
	if slot > 0:
		return
	kind = k
	message = ""
	_draw()


# The rules line: the profile it will start with, or "Custom" once the rules page changed the new save file
func _rules_text() -> String:
	if slot > 0 and _snapshot != "" and _snapshot != _slot_json():
		return Lang.t("Custom")
	return _helper.rules_name() if is_instance_valid(_helper) else Lang.t("Original")


func _slot_json() -> String:
	var rec: Dictionary = store.get_slot(sha1, slot, cfg).duplicate(true)
	rec.erase("updated")
	return JSON.stringify(rec, "", true)


# Makes the save file now (the rules page edits a record, so it must exist): the first free place, the chosen kind
func _make_slot() -> bool:
	if slot > 0:
		return true
	var n := first_free(_rows())
	if n == 0:
		_go("full")
		return false
	var why := _helper.create_game(n, kind)
	if why != "":
		message = why
		_draw()
		return false
	slot = n
	_snapshot = _slot_json()
	return true


func _change_rules() -> void:
	if kind == "" or not _make_slot():
		return
	_draw() # the kind is fixed from now on
	open_rules.emit(slot)


## Back from the rules page: the line says what the rules are now
func refresh() -> void:
	if _box != null and step == "how":
		_draw()


func _create() -> void:
	if kind == "":
		message = Lang.t("Choose how you will play first.")
		_draw()
		return
	var fresh := slot == 0
	if not _make_slot():
		return
	_made_by_create = fresh
	if kind == SlotStore.KIND_TOGETHER: # a co-op game is named, with its partner, before its first start
		_open_names()
		return
	_done = true
	started.emit(sha1, slot, kind)


# The naming step: the game's name (suggested from the game's title) and the partner's; Start stores both and the game starts
func _open_names() -> void:
	if is_instance_valid(_names):
		return
	_names = NameStep.new()
	_names.setup(true, game_name, "")
	_names.back.connect(_close_names)
	_names.done.connect(func(g: String, w: String):
		if store.update(sha1, slot, {"name": g, "partner": w}, cfg) != "":
			_names.hint.text = Lang.t("The change could not be saved on this device.") # a full disk: the names would be lost silently
			return
		_done = true
		started.emit(sha1, slot, kind))
	add_child(_names)


func _close_names() -> void:
	if is_instance_valid(_names):
		_names.queue_free()
		_names = null
		if _made_by_create: # nobody saw that file: it goes again, or the other way would stay locked
			store.delete(sha1, slot, cfg)
			slot = 0
			_draw()


## Back: a save file this wizard made and nobody played goes again; then one step up (the game list when there is one) or out
func request_back() -> void:
	if is_instance_valid(_names):
		_close_names()
		return
	_discard()
	if step != "game" and games.size() > 1:
		sha1 = ""
		_go("game")
	else:
		closed.emit()


func _discard() -> void:
	if slot > 0 and not _done and sha1 != "":
		var rows := _rows()
		if slot <= rows.size() and not rows[slot - 1].has_game:
			store.delete(sha1, slot, cfg)
		slot = 0
		kind = ""
