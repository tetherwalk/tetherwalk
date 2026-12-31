# SPDX-License-Identifier: GPL-3.0-or-later

# The lobby's My games list: the game cards, the continue, new game and join-with-a-code flows, and the checks that a
# game's ROM and slot are present.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control, and the state it works on is
# read and written as `shell.<member>`.

extends RefCounted

const GameLanguage := preload("res://game_language.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const CrashLog := preload("res://crash_log.gd")
const HackCfg := preload("res://hack_cfg.gd")
const FailSteps := preload("res://fail_steps.gd")
const JoinGame := preload("res://join_game.gd")
const Lang := preload("res://lang.gd")
const LocalGame := preload("res://local_game.gd")
const MyGames := preload("res://my_games.gd")
const NameStep := preload("res://name_step.gd")
const SoloPlay := preload("res://screens/solo_play.gd")
const NewGame := preload("res://new_game.gd")
const Notices := preload("res://notices.gd")
const DiaryPage := preload("res://diary_page.gd")
const PlayTime := preload("res://play_time.gd")
const SavesScreen := preload("res://saves_screen.gd")
const Settings := preload("res://settings.gd")
const SlotScreen := preload("res://slot_screen.gd")
const SlotStore := preload("res://slot_store.gd")
const TwoPlayers := preload("res://two_players.gd")
const UI := preload("res://ui.gd")
const UIScale := preload("res://ui_scale.gd")

var shell # main.gd: owns this controller and holds the state it works on
var uninstall_erases := OS.get_name() == "Android" # the saves live inside the app there: a card says when none was copied out


func _init(main) -> void:
	shell = main


# ---- My games ----------------------------------------------------------------------------------------------------------------

# The games of the library and the stored hacks, as MyGames.collect wants them
func _game_list() -> Array:
	var out: Array = []
	for r in shell.library.list():
		out.append({"sha1": r.sha1, "name": shell.roms_ctl._rom_name(r)})
	for h in shell.hacks.list():
		out.append({"sha1": h.sha1, "name": h.name})
	for e in shell.roms_ctl.modified.lib.together(): # the modified games the check accepts
		out.append({"sha1": e.sha1, "name": e.name})
	return out

# One card per save slot that holds a game, newest played first; with none, the one line that tells what the two buttons below do
func _fill_games() -> void:
	if not is_instance_valid(shell.games_box):
		return
	for c in shell.games_box.get_children():
		shell.games_box.remove_child(c)
		c.queue_free()
	var entries = MyGames.collect(shell.roms_ctl._slot_store(), _game_list(), shell.cfg, shell.friends.list)
	_set_primary(shell.new_game_btn, entries.is_empty())
	if is_instance_valid(shell.lobby_cards) and shell.lobby_cards.is_inside_tree():
		shell.lobby_cards.set_mine_last(entries.is_empty())
	if entries.is_empty():
		var none := UI.label(Lang.t("No games yet. New game starts one, alone or with a partner. Join with a code enters a game your partner started."), "DimLabel")
		none.name = "GamesEmpty"
		shell.games_box.add_child(none)
		return
	for i in entries.size():
		shell.games_box.add_child(_game_card(entries[i], i == 0)) # only the newest card's Continue is the screen's primary action
	_add_slots_button()

# "Save files" under the list: the six-slot screen of the selected game, also reachable from Library, the "..." menu, Saved games
func _add_slots_button() -> void:
	if shell.selected_rom == "":
		return
	var b := UI.button(Lang.t("Save files"), shell.play_ctl._open_slots)
	b.name = "SaveSlots"
	shell.games_box.add_child(b)

# The home's one primary action (brand study section 6): the newest game's Continue; with no game yet, New game
func _set_primary(b: Button, on: bool) -> void:
	if is_instance_valid(b):
		b.theme_type_variation = "PrimaryButton" if on else ""

# A card: the slot's name, the game, together or alone (with whom), when it was last played, and Continue with the "..." menu. A phone held
# upright has no room beside the text, so the buttons sit under it; wider or landscape views make the card a row (text left, Continue right:
# about half the height, so three cards fit at 844x390).
func _game_card(e: Dictionary, primary := false) -> Control:
	var when := Lang.t("Last played %s") % SavesScreen.date_text(int(e.last)) if int(e.last) > 0 else Lang.t("Last played: unknown")
	var gave := DiaryPage.last_session(shell.library.diary_path(str(e.sha1), int(e.slot)), shell.library.save_path(str(e.sha1), int(e.slot)), int(e.last))
	if gave != "":
		when += " · " + gave
	var c := UI.card("", "CardPanel")
	c[0].name = "Game_%s_%d" % [str(e.sha1).left(8), int(e.slot)]
	c[0].set_meta("sha1", e.sha1)
	c[0].set_meta("slot", e.slot)
	var box: VBoxContainer = c[1]
	var row := BoxContainer.new() # vertical on a phone held upright (text, then buttons), horizontal otherwise
	row.name = "GameRow"
	row.add_theme_constant_override("separation", 12)
	box.add_child(row)
	var text := VBoxContainer.new()
	text.name = "GameText"
	text.add_theme_constant_override("separation", 4)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(text)
	var title := UI.label(str(e.title), "RowTitleLabel")
	title.name = "title"
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_child(title)
	var what := UI.label("%s · %s" % [e.game, MyGames.kind_text(e)], "CaptionLabel")
	what.name = "caption"
	what.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_child(what)
	var last := UI.label(when, "CaptionLabel")
	last.name = "last_played"
	last.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_child(last)
	var buttons := HBoxContainer.new()
	buttons.name = "GameButtons"
	buttons.add_theme_constant_override("separation", 8)
	var cont := UI.button(Lang.t("Continue"), func(): _continue_game(e), "primary" if primary else "")
	cont.name = "Continue"
	cont.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(cont)
	if SoloPlay.unlocked(shell.roms_ctl._slot_store().get_slot(str(e.sha1), int(e.slot), shell.cfg)): # the guest's game, past the starter and the first battle
		var alone := UI.button(Lang.t("Play alone"), func():
			_select_game_of(e)
			shell.solo_ctl.play_alone(int(e.slot)))
		alone.name = "PlayAlone"
		buttons.add_child(alone)
	buttons.add_child(shell.play_ctl._overflow_button(Lang.t("More"), func(): _games_menu(e)))
	for b: Button in buttons.get_children(): # every card has these: each one says which game it is for
		UI.speak(b, "%s: %s" % [b.tooltip_text if b.tooltip_text != "" else b.text, e.title])
	row.add_child(buttons)
	UI.on_class(row, func(cls: Dictionary):
		var side: bool = cls.width != UIScale.COMPACT or cls.short # a row (text left, buttons right) unless a phone is held upright
		row.vertical = not side
		buttons.custom_minimum_size.x = 0.0 if not side else 232.0
		buttons.size_flags_vertical = Control.SIZE_SHRINK_CENTER if side else Control.SIZE_FILL)
	var left: int = shell.roms_ctl._slot_store().uncopied(str(e.sha1), int(e.slot), shell.cfg) if uninstall_erases else 0
	if left > 0:
		box.add_child(_copy_line(e, left))
	return c[0]

# Under a card whose play is nowhere but in the app: how much, and the button that writes the .sav where the player chooses
func _copy_line(e: Dictionary, minutes: int) -> Control:
	var v := VBoxContainer.new()
	v.name = "CopyLine"
	v.add_theme_constant_override("separation", 4)
	v.add_child(UI.label(Lang.t("%s of this game exist only inside the app. Uninstalling it erases them.") % PlayTime.text(minutes), "CaptionLabel"))
	v.get_child(0).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var b := UI.button(Lang.t("Keep a copy"), func(): _slot_helper(e).export_save(int(e.slot)))
	b.name = "KeepCopy"
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	UI.speak(b, "%s: %s" % [b.text, e.title])
	v.add_child(b)
	return v

# Continue: the existing way into that save file (the game is selected first: everything after it reads the selected game)
# `straight`: from Play again, which names the partner: a guest goes in as soon as the host's game is found, with no more taps
func _continue_game(e: Dictionary, straight := false) -> void:
	_select_game_of(e)
	shell.settings.lacks = shell.roms_ctl._lacks_of(shell.selected_rom)
	shell.settings.unavailable = shell.roms_ctl._unavailable_of(shell.selected_rom)
	shell.slot_pick = int(e.slot)
	if JoinGame.route(str(e.kind), {}) == "start":
		shell.play_ctl._play_alone()
	else:
		var i := int(e.get("partner_index", -1))
		var f: Dictionary = shell.friends.list[i] if i >= 0 and i < shell.friends.list.size() else {}
		if shell.online_rooms and not f.is_empty() and not f.local: # last played in an online room: back to that room, not to a Local game
			shell.play_ctl.play_room_again(f)
		else:
			_continue_together(str(e.sha1), int(e.slot), straight)

# Continue on a together game: the roles stay as stored. The host opens its room again (the host screen with the QR and the code, and
# a beacon that answers its partner by the pair id); the guest looks for that host (local_game.gd continue_guest).
func _continue_together(sha1: String, slot: int, straight := false) -> void:
	var plan = JoinGame.continue_plan(shell.roms_ctl._slot_store().get_slot(sha1, slot, shell.cfg))
	plan["game"] = shell.play_ctl._game_identity(sha1)
	if straight:
		plan["straight"] = true
	shell.slot_pick = slot
	if JoinGame.route(SlotStore.KIND_TOGETHER, {"role": plan.role}) == "host":
		shell.play_ctl._open_local(true, plan)
	else:
		_open_join({}, plan) # the same way in as a code or a QR: the host is found, then its pair id picks this very save file

# The together save file slot_pick names, when it holds a game: the old Local game screen is only for a slot with none yet
func _picked_together_slot() -> bool:
	if shell.slot_pick <= 0 or shell.selected_rom == "" or not shell.library.slot_has_game(shell.selected_rom, shell.slot_pick):
		return false
	var rec = shell.roms_ctl._slot_store().get_slot(shell.selected_rom, shell.slot_pick, shell.cfg)
	var kind := str(rec.get("kind", ""))
	return kind == SlotStore.KIND_TOGETHER or (kind == "" and SlotStore.legacy_kind(shell.slot_pick) == SlotStore.KIND_TOGETHER)

func _select_game_of(e: Dictionary) -> void:
	if str(e.sha1) != shell.selected_rom:
		shell.roms_ctl._select_rom(str(e.sha1))
		shell.roms_ctl._fill_roms()

# The "..." menu of a card: Rename, Rules, Copy rules, New game with the same rules, Delete (slot_screen.gd's menu, on a screen that is never
# shown) and, on a game with a known partner, Rename partner
func _games_menu(e: Dictionary) -> void:
	_slot_helper(e).open_menu(int(e.slot))

# The save files screen of a card's game, never shown: its menu and its export work from the lobby
func _slot_helper(e: Dictionary) -> SlotScreen:
	_select_game_of(e)
	shell.roms_ctl._unavailable_of(shell.selected_rom)
	if is_instance_valid(shell.games_helper):
		shell.games_helper.queue_free()
	var s := SlotScreen.new()
	s.busy = shell.roms_ctl._slot_busy
	s.visible = false
	if str(e.kind) == SlotStore.KIND_TOGETHER: # the partner's name is this device's own, whoever hosts
		s.extra_acts = [{"text": Lang.t("Rename partner..."), "kind": "", "cancel": false, "name": "slot_rename_partner", "on": func(): _rename_partner(e)}]
	s.setup(shell.roms_ctl._slot_store(), shell.selected_rom, str(e.game), shell.settings, shell.cfg, HackCfg.id_of_scopes(shell.settings.scopes))
	var held: Control = shell.get_viewport().gui_get_focus_owner()
	var at := _card_buttons().find(held) # where a controller was among the cards, to go back there (-1: it was not on them)
	var ring: bool = at >= 0 and held.has_focus(true)
	s.changed.connect(shell.roms_ctl._fill_roms)
	if at >= 0:
		s.changed.connect(func(): _back_to_cards.call_deferred(at, ring))
	s.open_settings.connect(func(n: int): shell.play_ctl._open_slot_settings(n))
	shell.games_helper = s
	shell.add_child(s)
	return s

func _card_buttons() -> Array:
	return shell.games_box.find_children("*", "BaseButton", true, false) if is_instance_valid(shell.games_box) else []

# The cards were built again and the button that opened all this is gone: once nothing is asked, the one now in its place
# takes the focus ("Saved as" opens after the rebuild and has nothing of its own to give it back to)
func _back_to_cards(at: int, ring: bool) -> void:
	var asked = ChoiceDialog.current(shell)
	if asked != null:
		asked.closed.connect(func(_i): _back_to_cards.call_deferred(at, ring), CONNECT_ONE_SHOT)
		return
	var all := _card_buttons()
	if not all.is_empty() and shell.games_box.is_visible_in_tree() and shell.get_viewport().gui_get_focus_owner() == null:
		(all[mini(at, all.size() - 1)] as Control).grab_focus(not ring)

# Rename partner: the name this device gives the other player (the slot's, and the recent partner's it is listed under). Never sent to the other device.
func _rename_partner(e: Dictionary) -> void:
	var store: SlotStore = shell.roms_ctl._slot_store()
	var current := str(e.partner) if str(e.partner) != "" else str(store.get_slot(str(e.sha1), int(e.slot), shell.cfg).get("partner", ""))
	NameStep.rename_dialog(shell, Lang.t("Rename partner"), SlotStore.clean_name(current), func(text: String):
		var name := SlotStore.clean_name(text)
		if name == "":
			return
		store.update(str(e.sha1), int(e.slot), {"partner": name}, shell.cfg)
		if int(e.partner_index) >= 0:
			shell.friends.rename(int(e.partner_index), name)
			shell.roms_ctl._save_cfg()
		shell.roms_ctl._fill_roms(),
		{"dialog": "rename_partner_dialog", "field": "rename_partner_field", "save": "rename_partner_save"})

# the games that can start now: the library's ROMs and the stored hacks that are complete (BetaScope's rules apply in _game_list)
func _playable_games() -> Array:
	return _game_list().filter(func(g: Dictionary) -> bool: return shell.lobby_ctl._missing_of(str(g.sha1)) == "")

# New game: which game (skipped when one), How will you play?, the rules line, Create (new_game.gd). With no game that can start it says why,
# or goes to adding a ROM.
func _new_game() -> void:
	var playable := _playable_games()
	if playable.is_empty():
		if shell.play_ctl._play_missing() == "no_core" or shell.selected_rom != "":
			shell.play_ctl._cannot_play(shell.play_ctl._play_missing())
		else:
			shell.roms_ctl._browse()
		return
	if not ClassDB.class_exists("MgbaCore"):
		shell.play_ctl._cannot_play("no_core")
		return
	CrashLog.note("new game")
	shell.lobby.hide()
	var ng := NewGame.new()
	ng.busy = shell.roms_ctl._slot_busy
	ng.setup(shell.roms_ctl._slot_store(), shell.cfg, shell.settings, playable, _prepare_new_game)
	ng.closed.connect(func():
		ng.queue_free()
		shell.lobby.show())
	ng.one_window = TwoPlayers.offered()
	ng.two_here.connect(func():
		ng.queue_free()
		shell.lobby.show()
		shell.open_two_players.call_deferred()) # it moves this whole screen: not under the button's own press
	ng.open_rules.connect(func(n: int): shell.play_ctl._open_slot_settings(n, "", ng))
	ng.started.connect(func(sha1: String, n: int, kind: String):
		ng.queue_free()
		shell.lobby.show()
		shell.slot_pick = n
		if kind == SlotStore.KIND_ALONE:
			shell.play_ctl._play_alone(false, n)
		else:
			shell.roms_ctl._slot_store().update(sha1, n, {"role": JoinGame.ROLE_HOST}, shell.cfg) # Continue reopens this device's room
			shell.play_ctl._open_local(true))
	shell.screens.push(ng, ng.request_back)
	shell.add_child(ng)

# What the wizard needs of a game before it asks anything: the game selected, its rules readied; its name and hack id
func _prepare_new_game(sha1: String) -> Dictionary:
	_select_game_of({"sha1": sha1})
	shell.settings.lacks = shell.roms_ctl._lacks_of(sha1)
	shell.settings.unavailable = shell.roms_ctl._unavailable_of(sha1)
	return {"name": shell.settings.game_name, "hack_id": HackCfg.id_of_scopes(shell.settings.scopes)}

# Join with a code: the code field first; the game it names is picked (or its ROM asked for) and the save file made once the code is found
func _join_with_code() -> void:
	_open_join()

# `plan`: a Continue's (JoinGame.continue_plan with the game), whose search finds the host by the pair id instead of a typed code.
func _open_join(resume := {}, plan := {}) -> void:
	CrashLog.note("continue" if not plan.is_empty() else "join with a code")
	var under: Array = shell.play_ctl.cover_pages() # none unless a link opened this
	shell.lobby.hide()
	var s := LocalGame.new()
	s.join_only = true
	var card_slot: int = shell.slot_pick # a Continue's card
	if not plan.is_empty():
		s.continue_guest = true
		s.continue_plan = plan
	shell.join_screen = s
	s.my_name = shell.play_ctl._host_name()
	s.cannot_play = shell.play_ctl._cannot_play
	shell.play_ctl._wire_join(s)
	s.prepare_join = _prepare_join
	s.language_pick = func(info: Dictionary, have: Array) -> Dictionary: return _language_pick(info, have)
	var pair: Variant = shell.cfg.get_value("portal", "local_pair", {})
	s.setup(shell.play_ctl.start_relay, func(info: Dictionary): shell.local_info = info, str(shell.cfg.get_value("portal", "local_server", Settings.server(shell.cfg))), null, Callable(),
		pair if pair is Dictionary else {}, shell.play_ctl._remember_pairing)
	s.closed.connect(func():
		s.queue_free()
		shell.play_ctl.uncover_pages(under))
	s.play.connect(func(server: String, room: String):
		var info: Dictionary = s.join_target
		s.queue_free()
		shell.play_ctl.close_pages(under)
		shell.lobby.show()
		var wifi := s.game_wifi()
		var made := {"slot": card_slot, "reused": true} if (not plan.is_empty() and str(info.get("game", "")) == "") else _join_slot(info, server)
		if made.is_empty():
			return
		var go := func():
			shell.play_ctl._play(room, server, true, false, "", func():
				shell.first_join_run = str(info.get("game", "")) != "" and shell.playing_slot > 0 and not bool(made.get("reused", false))
				shell.game_wifi = wifi
				shell.game_hotspot = false)
		if str(info.get("game", "")) != "" and not bool(made.get("reused", false)): # a pair this device has no save file for: its partner is named first
			_name_guest(shell.selected_rom, int(made.slot), go)
		else:
			go.call())
	shell.screens.push(s, s.request_back)
	shell.add_child(s)
	if not resume.is_empty():
		s.resume(resume)

# The guest's naming step: the host's game name read-only, the partner's name (the host's profile name suggested). `go` starts the game once both
# are valid; Back gives the save file the join made up again.
func _name_guest(sha1: String, slot: int, go: Callable) -> void:
	var store: SlotStore = shell.roms_ctl._slot_store()
	var rec: Dictionary = store.get_slot(sha1, slot, shell.cfg)
	var step := NameStep.new()
	step.setup(false, str(rec.get("name", "")), str(rec.get("partner", "")))
	step.back.connect(func():
		step.queue_free()
		store.free_if_unplayed(sha1, slot, shell.cfg)
		shell.roms_ctl._fill_roms())
	step.done.connect(func(_game: String, partner: String):
		store.update(sha1, slot, {"partner": partner}, shell.cfg)
		step.queue_free()
		shell.roms_ctl._fill_roms()
		go.call())
	shell.screens.push(step, func(): step.back.emit())
	shell.add_child(step)

# the game a code or a QR names is ready to join, or the player is asked for what lacks. `then` runs when it is.
func _prepare_join(info: Dictionary, then: Callable) -> void:
	var game := str(info.get("game", ""))
	if game == "": # an older QR or a host that did not say which game: the game chosen here, as before
		then.call()
		return
	var sha1 := _sha1_of_game(game)
	var pick := {} if info.get("card", false) == true else _language_pick(info, _playable()) # a Continue's copy is its card's
	if pick.has("sha1"): # the same game in this player's language: the join goes on as a join of that copy
		sha1 = str(pick.sha1)
		info["game"] = sha1
		game = sha1
	var mods = shell.roms_ctl.modified
	if sha1 == "" and mods.lib.on_trial(game): # here, but not yet accepted to play together
		mods._ask_trial(game, func(_s): _prepare_join(info, then))
		return
	if sha1 == "" or shell.lobby_ctl._missing_of(sha1) != "":
		_ask_missing_game(game, info)
		return
	if not ClassDB.class_exists("MgbaCore"):
		shell.play_ctl._cannot_play("no_core")
		return
	if JoinGame.resolve_slot(shell.roms_ctl._slot_store(), shell.cfg, sha1, info) > 0:
		_prepare_new_game(sha1) # selects the game
		then.call() # this game was joined before: its save file is used again, whatever the other five hold
		return
	var ng := NewGame.new() # the free save file the join will take, or the replace prompt when all six are taken
	ng.join_mode = true
	ng.busy = shell.roms_ctl._slot_busy
	ng.setup(shell.roms_ctl._slot_store(), shell.cfg, shell.settings, [{"sha1": sha1, "name": _name_of_game(sha1)}], _prepare_new_game)
	ng.closed.connect(ng.queue_free)
	ng.started.connect(func(_sha1: String, _n: int, _kind: String):
		ng.queue_free()
		then.call())
	shell.screens.push(ng, ng.request_back)
	shell.add_child(ng)

## Settings > My game > Each player in their own language
func _own_language() -> bool:
	return shell.settings.values.get("own_language", false) == true

## The games of the library that can be played as they are
func _playable() -> Array:
	return shell.library.list().map(func(r: Dictionary) -> String: return str(r.sha1)).filter(func(s: String) -> bool: return shell.lobby_ctl._missing_of(s) == "")

## GameLanguage.join_copy for what a code, a QR, a beacon or an invitation said of the host (`info`: game, own, pair, name). Tried
## first: the copies that hold this pair's save file, then the game chosen here.
func _language_pick(info: Dictionary, have: Array) -> Dictionary:
	var mine := _own_language()
	var theirs: bool = info.get("own", false) == true
	var prefer: Array = _holders(info, have) if mine and theirs else [] # join_copy reads the order only with both on
	prefer.append(shell.selected_rom)
	return GameLanguage.join_copy(str(info.get("game", "")), have, mine, theirs, prefer)

## The copies of `have` whose save file a join of this host resolves (join_game.gd resolve_slot), the one the player means first: a
## save file with the pair id before one only the partner's name knows (older than pair ids), then the game chosen here, then the one
## last played.
func _holders(info: Dictionary, have: Array) -> Array:
	var store: SlotStore = shell.roms_ctl._slot_store()
	var pair := JoinGame.clean_pair(str(info.get("pair", "")))
	var rank := {}
	for s: String in have:
		var n := JoinGame.resolve_slot(store, shell.cfg, s, info)
		if n > 0:
			var rec := store.get_slot(s, n, shell.cfg)
			rank[s] = [int(pair != "" and str(rec.get("pair", "")) == pair), int(s == shell.selected_rom), int(rec.get("played", 0))]
	var out: Array = rank.keys()
	out.sort_custom(func(a: String, b: String) -> bool: return rank[a] > rank[b])
	return out

# The library ROM or stored hack a game identity names (qr.gd join_text: the hack's id, else the ROM's sha1); "" when it is not there
func _sha1_of_game(game: String) -> String:
	for r in shell.library.list():
		if str(r.sha1) == game:
			return game
	for h in shell.hacks.list():
		if str(h.sha1) == game or str(h.get("id", "")) == game:
			return str(h.sha1)
	return game if shell.roms_ctl.modified.lib.full_coop(game) else ""

func _name_of_game(sha1: String) -> String:
	for g: Dictionary in _game_list():
		if str(g.sha1) == sha1:
			return str(g.name)
	return ""

# The game is not here: the exact game and version (and the original ROM of a hack) and the button that adds it; the join resumes after
func _ask_missing_game(game: String, info: Dictionary) -> void:
	var mods = shell.roms_ctl.modified
	if mods.lib.exists(game) and not mods.lib.full_coop(game): # here, but it cannot be played together: say why
		shell.join_resume = info # the join goes on if the check under way accepts it
		mods.say_not_together(game, Callable(), func(): shell.join_resume = {})
		if not mods.lib.checking(game):
			shell.join_resume = {}
		return
	CrashLog.note("join with a code", "game missing")
	shell.join_resume = info
	var add: Callable = shell.roms_ctl._browse_game if bool(JoinGame.catalog(game).get("hack", false)) else shell.roms_ctl._browse
	var steps := FailSteps.new()
	steps.show_steps(JoinGame.missing_steps(game))
	UI.choice(Lang.t("You do not have this game"), GameLanguage.why_text(str(_language_pick(info, _playable()).get("why", ""))), [
		{"text": Lang.t("Add it"), "kind": "primary", "name": "join_add", "on": add},
		{"text": Lang.t("Cancel"), "cancel": true, "on": func(): shell.join_resume = {}}], {"content": steps, "name": "JoinMissing"})

# After a ROM or patch was added: the join that waited for it goes on from the top, once the game is whole
func _resume_join_if_ready() -> void:
	if shell.join_resume.is_empty():
		return
	var game = str(shell.join_resume.get("game", ""))
	var sha1 := _sha1_of_game(game)
	if shell.join_resume.get("card", false) != true:
		sha1 = str(_language_pick(shell.join_resume, _playable()).get("sha1", sha1)) # the copy added may be this player's language
	var mods = shell.roms_ctl.modified
	if sha1 == "" and mods.lib.on_trial(game): # the file it waited for is here, on trial: asked, then the join goes on
		var waiting: Dictionary = shell.join_resume
		shell.join_resume = {}
		mods._ask_trial(game, func(_s):
			shell.join_resume = waiting
			_resume_join_if_ready())
		return
	if sha1 != "" and shell.lobby_ctl._missing_of(sha1) == "":
		var info = shell.join_resume
		shell.join_resume = {}
		if is_instance_valid(shell.join_screen):
			shell.join_screen.resume(info)
		else:
			_open_join(info)
	elif sha1 == "" and mods.lib.exists(game) and not mods.lib.checking(game): # its check is over and it cannot be played together: say why
		_ask_missing_game(game, shell.join_resume)
	elif sha1 != "" or FileAccess.file_exists(shell.library.rom_path(JoinGame.base_sha1(game))): # a hack's base is here now: its patch is next
		_ask_missing_game(game, shell.join_resume)

# the save file a join resolves or makes (join_game.gd join), the same for every route; {"slot": n, "reused": bool} when slot_pick is the one to play,
# {} when the player was told why not. A join without a game in its QR keeps the old way: the slot of the game chosen here.
func _join_slot(info: Dictionary, server: String) -> Dictionary:
	if str(info.get("game", "")) == "" or shell.selected_rom == "":
		shell.slot_pick = shell.play_ctl._kind_slot(SlotStore.KIND_TOGETHER)
		return {"slot": shell.slot_pick}
	var helper := SlotScreen.new()
	helper.busy = shell.roms_ctl._slot_busy
	helper.visible = false
	helper.setup(shell.roms_ctl._slot_store(), shell.selected_rom, shell.settings.game_name, shell.settings, shell.cfg, HackCfg.id_of_scopes(shell.settings.scopes))
	shell.add_child(helper)
	var found := info.duplicate()
	found["server"] = server
	var made = JoinGame.join(shell.roms_ctl._slot_store(), shell.cfg, shell.selected_rom, shell.settings.game_name, found, helper.create_game)
	helper.queue_free()
	if made.has("error"):
		Notices.open("D56", shell, {"text": str(made.error)})
		return {}
	shell.slot_pick = int(made.slot)
	shell.roms_ctl._fill_roms()
	return made
