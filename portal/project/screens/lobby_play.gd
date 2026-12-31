# SPDX-License-Identifier: GPL-3.0-or-later

# The lobby's friends list and the flows that start play: partner menus, settings and slot pages, local and hosted games,
# the relay, connecting to a room, and the Wi-Fi and hotspot callbacks of the local game.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control, and the state it works on is
# read and written as `shell.<member>`.

extends RefCounted

const GameLanguage := preload("res://game_language.gd")
const BetaScope := preload("res://beta_scope.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const CodeCover := preload("res://code_cover.gd")
const SavePeek := preload("res://save_peek.gd")
const SavesScreen := preload("res://saves_screen.gd")
const SessionDiary := preload("res://session_diary.gd")
const CrashLog := preload("res://crash_log.gd")
const ExtrasEvents := preload("res://extras_events.gd")
const HackCfg := preload("res://hack_cfg.gd")
const FailSteps := preload("res://fail_steps.gd")
const JoinGame := preload("res://join_game.gd")
const LanBeacon := preload("res://lan_beacon.gd")
const Lang := preload("res://lang.gd")
const NameStep := preload("res://name_step.gd")
const TwoPlayers := preload("res://two_players.gd")
const LocalGame := preload("res://local_game.gd")
const ModCheck := preload("res://mod_check.gd")
const MyGames := preload("res://my_games.gd")
const NoticeFilter := preload("res://notice_filter.gd")
const OnlineBridge := preload("res://online_bridge.gd")
const InviteLink := preload("res://invite_link.gd")
const ReachProbe := preload("res://reach_probe.gd")
const Notices := preload("res://notices.gd")
const PartnerSafety := preload("res://partner_safety.gd")
const Portal := preload("res://portal.gd")
const Relay := preload("res://relay.gd")
const ReportBundle := preload("res://report_bundle.gd")
const RomLibrary := preload("res://rom_library.gd")
const Seats := preload("res://seats.gd")
const Settings := preload("res://settings.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const SlotCopy := preload("res://slot_copy.gd")
const SlotScreen := preload("res://slot_screen.gd")
const SlotStore := preload("res://slot_store.gd")
const UI := preload("res://ui.gd")
const UIScale := preload("res://ui_scale.gd")
const UITheme := preload("res://ui_theme.gd")

var shell # main.gd: owns this controller and holds the state it works on


func _init(main) -> void:
	shell = main


func _fill_friends() -> void:
	if not is_instance_valid(shell.friends_box): # a game is running: the lobby is gone, and a call on its freed list crashes the engine
		return
	for c in shell.friends_box.get_children():
		shell.friends_box.remove_child(c)
		c.queue_free()
	var shown = shell.friends.list.filter(func(f: Dictionary) -> bool: return (shell.online_rooms or f.local) and not f.get("gone", false))
	if shown.is_empty():
		shell.friends_box.add_child(UI.label(Lang.t("Nobody yet: partners you play with appear here."), "DimLabel"))
	var several: bool = shell.friends.list.filter(func(f: Dictionary) -> bool: return f.local).size() > 1
	for i in shell.friends.list.size():
		var f: Dictionary = shell.friends.list[i]
		if not (shell.online_rooms or f.local) or f.get("gone", false): # the online rooms are hidden: only the local partners can be played again
			continue
		var detail: String = Lang.t("Local game, no internet (%s)") % f.last if f.local else Lang.t("room %s on %s (%s)") % [f.room, f.server, f.last]
		if f.local and several: # the same friend may have a row for each game played together
			var card := _continue_card_of(i)
			if not card.is_empty():
				detail = "%s \u00b7 %s" % [card.title, detail]
		var trailing := HBoxContainer.new() # Play again at the end of the row; Rename and Forget behind the overflow
		trailing.add_theme_constant_override("separation", 4)
		var again := UI.button(Lang.t("Play again"), func(): _play_again(i))
		trailing.add_child(again)
		UI.on_class(again, func(cls: Dictionary): again.visible = cls.width != UIScale.COMPACT) # a phone upright: the row itself plays again (pressing it), so the name keeps the room
		trailing.add_child(_overflow_button(Lang.t("More"), func(): _partner_menu(i)))
		var row := UI.list_row(f.name, detail, func(): _play_again(i), trailing)
		row.name = "Partner%d" % i
		shell.friends_box.add_child(row)
	if shell.online_rooms and not shell.friends.blocked.is_empty():
		var b := UI.button(Lang.t("Blocked players"), _blocked_list, "ghost")
		b.name = "BlockedPlayers"
		shell.friends_box.add_child(b)

func _blocked_list() -> void:
	PartnerSafety.blocked_list(shell, shell.friends.blocked, func(i: int):
		shell.friends.unblock(i)
		shell.roms_ctl._save_cfg()
		_fill_friends())

# "Block" from the partner's row, away from their room: the code is not joined again, nor, for a guest, the saved game of theirs
func _block_friend(i: int) -> void:
	if i >= shell.friends.list.size():
		return
	var f: Dictionary = shell.friends.list[i]
	var guest: bool = f.get("seat", 0) == 1
	shell.friends.block(f.name, f.server, [f.room, str(f.get("door", ""))], str(f.get("pair", "")) if guest else "")
	_forget_friend(i)

# The "..." button of a row: a ghost button as wide as a touch target, named for what it opens
func _overflow_button(tip: String, on_press: Callable) -> Button:
	var b := UI.button("...", on_press, "ghost")
	b.name = "Overflow"
	b.tooltip_text = tip
	UI.speak(b, tip)
	b.custom_minimum_size.x = UITheme.MIN_BUTTON
	return b

# A partner's overflow: Rename (a field in a dialog) and Forget (after a confirmation)
func _partner_menu(i: int) -> void:
	if i >= shell.friends.list.size():
		return
	var who: String = shell.friends.list[i].name
	var actions: Array = [
		{"text": Lang.t("Play again"), "name": "PlayAgainPartner", "on": func(): _play_again(i)},
		{"text": Lang.t("Rename..."), "name": "RenamePartner", "on": func(): _rename_dialog(i)},
		{"text": Lang.t("Forget"), "kind": "danger", "name": "ForgetPartner", "on": func(): _confirm_forget(i)}]
	if not shell.friends.list[i].local: # a partner over the internet may be a stranger
		actions.append({"text": Lang.t("Block %s") % who, "kind": "danger", "name": "BlockPartner", "on": func():
			PartnerSafety.ask_block(shell, who, false, func(): _block_friend(i))})
		actions.append({"text": Lang.t("Report this player"), "name": "ReportPartner", "on": func(): PartnerSafety.report(shell)})
	actions.append({"text": Lang.t("Cancel"), "cancel": true})
	UI.choice(who, "", actions, {"name": "partner_menu", "menu": true, "owner": shell.lobby}) # a game may start under it

func _rename_dialog(i: int) -> void:
	if i >= shell.friends.list.size():
		return
	NameStep.rename_dialog(shell, Lang.t("Rename"), SlotStore.clean_name(str(shell.friends.list[i].name)), func(text: String): _rename_friend(i, text),
		{"dialog": "rename_dialog", "field": "rename_field", "save": "RenameSave"})

func _confirm_forget(i: int) -> void:
	if i >= shell.friends.list.size():
		return
	UI.choice(Lang.t("Forget"), Lang.t("Forget %s? You can always play together again.") % shell.friends.list[i].name, [
		{"text": Lang.t("Forget"), "kind": "danger", "name": "ForgetConfirm", "on": func(): _forget_friend(i)},
		{"text": Lang.t("Cancel"), "cancel": true}], {"name": "forget_dialog", "owner": shell.lobby})

func _rename_friend(i: int, text: String) -> void:
	if i < shell.friends.list.size() and SlotStore.clean_name(text) != "" and shell.friends.list[i].name != SlotStore.clean_name(text):
		shell.friends.rename(i, text)
		shell.roms_ctl._save_cfg()

func _forget_friend(i: int) -> void:
	shell.friends.forget(i)
	shell.roms_ctl._save_cfg()
	_fill_friends()

func _play_again(i: int) -> void:
	var f: Dictionary = shell.friends.list[i]
	var pair := str(f.get("pair", "")) # the game this partner shared is selected
	if f.local: # the game card of this partner continues, a guest's straight into the room; without one, host or join again
		var card := _continue_card_of(i)
		if not card.is_empty():
			shell.games_ctl._continue_game(card, true)
			return
		_choose_slot(SlotStore.KIND_TOGETHER, _open_local, pair)
		return
	_choose_slot(SlotStore.KIND_TOGETHER, func(): play_room_again(f), pair)

## Into the room of an online partner `f`, with the slot already picked
func play_room_again(f: Dictionary) -> void:
	if f.has("secret") or f.has("door"): # no code needed: the pair's key finds the room, or the seat's secret opens it (_meet_call)
		shell.friends.lead(f)
		shell.friends.meeting = {"server": _server_text(f.server), "room": f.room}
	_play(f.room, f.server)

# The My games card of the partner in friends row `i` ({} when no card holds that pair)
func _continue_card_of(i: int) -> Dictionary:
	for e: Dictionary in MyGames.collect(shell.roms_ctl._slot_store(), shell.games_ctl._game_list(), shell.cfg, shell.friends.list):
		if int(e.partner_index) == i and str(e.kind) == SlotStore.KIND_TOGETHER:
			return e
	return {}

# Join (the button or Enter in the code field): the game to play first, the one this room's partner shared selected
func _join_code(code: String) -> void:
	var server := ""
	var inv: Dictionary = shell.link_invite
	if not inv.is_empty() and code.to_upper() == inv.room:
		if not _invite_game(inv):
			return
		server = _invite_server(inv)
	var i = shell.friends.find(_server_text(server), Portal.filter_room(code) if code != "" else code, false)
	_choose_slot(SlotStore.KIND_TOGETHER, func(): _play(code, server), str(shell.friends.list[i].get("pair", "")) if i >= 0 else "")

# ---- an invitation to an online room (invite_link.gd): it fills the join step in, the player presses Join --------------

## A pasted, scanned or received link: the join page or the join step, and for one this app cannot open a dialog that says why.
## Never silent: an https link has taken the player away from the web page that explains it.
func open_invite(text: String) -> bool:
	if not InviteLink.parse_far(text).is_empty():
		return _open_far(text)
	if shell.online_rooms and shell.core != null:
		_refuse_link()
		return true
	var inv := InviteLink.parse(text)
	var why := str(inv.get("error", ""))
	if why == "" and not shell.online_rooms:
		why = Lang.t("This invitation is for an online room, and this version of Tetherwalk has none.")
	CrashLog.note("invite", "opened" if why == "" else "refused") # never the code or the server
	if why != "":
		_refuse_link(why)
		return true
	NoticeFilter.remember_room(inv.room)
	shell.link_invite = inv
	shell.room_edit.text = inv.room
	shell.lobby_ctl._room_edited()
	_invite_game(inv)
	return true

# A game on a virtual network: "Join with a code" with the address and the code filled in. Join stays the player's: a link opens no connection.
func _open_far(text: String) -> bool:
	if shell.core != null:
		_refuse_link()
		return true
	if _busy_page():
		_refuse_link()
		return true
	CrashLog.note("invite", "virtual network") # never the code or the address
	if not is_instance_valid(shell.join_screen):
		shell.games_ctl._join_with_code()
	return shell.join_screen._take_far_link(text)

# A link that is not opened is answered by a dialog: during a game a notice would be under the route guide, the menu or the game's
# pages. In a running game, presses meant for it do not answer the dialog. `said` "" = it has to wait until the game is left.
func _refuse_link(said := "") -> void:
	if said == "":
		said = Lang.t("Leave the game first, then open the invitation again.")
	# a second link while the answer is still unread adds nothing
	if load("res://choice_dialog.gd").pending().any(func(d: Control) -> bool: return d.opts.get("owner") == shell and d.body_text == said):
		return
	UI.choice(Lang.t("Invitation"), said, [{"text": Lang.t("OK"), "cancel": true}],
		{"name": "InviteRefused", "owner": shell, "interrupts": shell.core != null})

# Whether a page over the lobby is a game of its own: a room this device hosts, or a modified game being played
func _busy_page() -> bool:
	return shell.screens.entries.any(func(e: Dictionary) -> bool:
		var p: Control = e.screen
		if p is LocalGame:
			return p.hosting()
		return is_instance_of(p, load("res://screens/modified_play.gd")))

## A link opens the join page over whatever is open. The pages in sight wait hidden: uncover_pages when it closes, close_pages when it plays
func cover_pages() -> Array:
	var pages: Array = shell.screens.entries.map(func(e: Dictionary) -> Control: return e.screen).filter(func(p: Control) -> bool: return p.visible)
	for p: Control in pages:
		p.hide()
	return pages

func uncover_pages(pages: Array) -> void:
	var left := pages.filter(func(p: Variant) -> bool: return is_instance_valid(p) and not p.is_queued_for_deletion())
	shell.lobby.visible = left.is_empty()
	for p: Control in left:
		p.show()
		if p is LocalGame:
			p._host._give_up() # its hosting had failed under the link: the lobby, not an empty page

func close_pages(pages: Array) -> void:
	for i in range(pages.size() - 1, -1, -1): # the topmost first
		var p: Variant = pages[i]
		if not is_instance_valid(p) or p.is_queued_for_deletion():
			continue
		if p == shell.setup_screen: # not finished: it is offered again at the next start
			shell.setup_screen = null
			p.queue_free()
		elif p.has_signal("closed") or p.has_signal("back"):
			p.emit_signal("closed" if p.has_signal("closed") else "back")
		else:
			p.queue_free()

# The invitation's game selected; when it is not here, the Local join's words and its button that adds it
func _invite_game(inv: Dictionary) -> bool:
	var game := str(inv.game)
	var sha1: String = shell.games_ctl._sha1_of_game(game)
	var pick: Dictionary = shell.games_ctl._language_pick(inv, shell.games_ctl._playable())
	sha1 = str(pick.get("sha1", sha1))
	var mods = shell.roms_ctl.modified
	if sha1 == "" and mods.lib.on_trial(game): # here, but not yet accepted to play together
		mods._ask_trial(game, func(_s): _invite_game(inv))
		return false
	if sha1 != "" and shell.lobby_ctl._missing_of(sha1) == "":
		shell.games_ctl._select_game_of({"sha1": sha1})
		shell._refresh_play()
		return true
	if mods.lib.exists(game) and not mods.lib.full_coop(game): # here, but it cannot be played together: say why
		mods.say_not_together(game, func(): _invite_game(inv))
		return false
	var add: Callable = shell.roms_ctl._browse_game if bool(JoinGame.catalog(game).get("hack", false)) else shell.roms_ctl._browse
	var steps := FailSteps.new()
	steps.show_steps(JoinGame.missing_steps(game))
	UI.choice(Lang.t("You do not have this game"), GameLanguage.why_text(str(pick.get("why", ""))), [
		{"text": Lang.t("Add it"), "kind": "primary", "name": "join_add", "on": add},
		{"text": Lang.t("Cancel"), "cancel": true}], {"content": steps, "name": "JoinMissing", "owner": shell})
	return false

# The relay an invitation means: the one it names, else the default one (not whatever this device has typed in Settings)
func _invite_server(inv: Dictionary) -> String:
	return str(inv.relay) if inv.relay != "" else Portal.DEFAULT_SERVER

## What a join screen asks of the app. Help over it, at the topic of a friend who is not found; and a link scanned or pasted there: the
## screen closes and the lobby's join step takes it
func _wire_join(s: Control) -> void:
	s.open_help = func(back: Callable): shell.lobby_ctl._show_topic("not_found", s, back)
	if shell.online_rooms:
		s.open_invite = func(text: String):
			s.closed.emit()
			open_invite(text)

var intent_of: Callable = _intent_link # a check names the link here

# The link the app was started with (the command line, or Android's intent), and on Android the one that brought it back
func _open_launch_invite(starting: bool) -> void:
	var link := InviteLink.from_args(OS.get_cmdline_args() + OS.get_cmdline_user_args()) if starting else ""
	if link == "":
		link = intent_of.call()
	if link != "":
		open_invite(link)

# Android: the link of the intent that opened the app, taken once. "" elsewhere and for a plain start
func _intent_link() -> String:
	if not Engine.has_singleton("AndroidRuntime"):
		return ""
	var activity: Variant = Engine.get_singleton("AndroidRuntime").getActivity()
	var intent: Variant = activity.getIntent() if activity != null else null
	var data: Variant = intent.getDataString() if intent != null else null
	if data == null or not InviteLink.is_invite(str(data)):
		return ""
	intent.setData(null)
	return str(data)

# the pair id of the newest Local game partner ("" when none)
func _local_pair() -> String:
	for f: Dictionary in shell.friends.list:
		if f.local:
			return str(f.get("pair", ""))
	return ""

# every way to play from the lobby
# opens the slot list of the selected game first, picking mode (slot_screen.gd for_play): the slots of `kind` and the free places that can
# take it, the one this partner's pair id is in (else the one played last) selected. Its Play sets slot_pick and runs `then`; Back returns.
# No game selected, or one that cannot start: `then` as before (it says why).
func _choose_slot(kind: String, then: Callable, pair := "") -> void:
	if shell.selected_rom == "" or not SlotStore.sha_ok(shell.selected_rom) or _play_missing() != "":
		then.call()
		return
	CrashLog.note("slots", "pick " + kind)
	shell.lobby.hide()
	shell.settings.lacks = shell.roms_ctl._lacks_of(shell.selected_rom)
	shell.settings.unavailable = shell.roms_ctl._unavailable_of(shell.selected_rom)
	var store = shell.roms_ctl._slot_store()
	var s := SlotScreen.new()
	s.busy = shell.roms_ctl._slot_busy
	s.for_play = kind
	s.chosen = SlotScreen.preselect(store.list(shell.selected_rom, shell.cfg), kind, _pair_slot(pair))
	s.setup(store, shell.selected_rom, shell.settings.game_name, shell.settings, shell.cfg, HackCfg.id_of_scopes(shell.settings.scopes))
	s.closed.connect(func():
		shell.slots_screen = null
		s.queue_free()
		shell.lobby.show())
	s.changed.connect(shell.roms_ctl._fill_roms)
	s.open_settings.connect(func(n: int): _open_slot_settings(n, "", s))
	s.play_slot.connect(func(n: int, k: String):
		shell.slots_screen = null
		s.queue_free()
		shell.lobby.show()
		shell.slot_pick = n
		_named_first(n, k, func():
			if kind == SlotScreen.FOR_ANY: # the one play entry: the game picked decides how it is played
				(_play_alone if k == SlotStore.KIND_ALONE else _open_local).call()
			else:
				then.call()))
	shell.slots_screen = s
	shell.screens.push(s, func(): if not s.close_card(): s.closed.emit())
	shell.add_child(s)

# The lobby's one play entry (the local game; the online rooms are behind online_rooms): the list of every game of the selected ROM, and the
# game picked decides how it is played. An alone game starts on the device's own relay with nobody in it and its story is individual (nothing
# waits for a partner); a together game opens the local pairing (QR, Wi-Fi) as before. `_choose_slot` dispatches on the kind of the slot picked.
func _play_menu() -> void:
	_choose_slot(SlotScreen.FOR_ANY, _open_local, _local_pair())

# the slot of the selected game whose joint checkpoints hold pair id `pair` (checkpoints/<sha1><tag>/index.json "pairs"), 0 = none
func _pair_slot(pair: String) -> int:
	if pair == "" or shell.selected_rom == "":
		return 0
	for n in range(1, RomLibrary.MAX_SLOTS + 1):
		var f = shell.library.checkpoints_path(shell.selected_rom, n).path_join("index.json")
		if not FileAccess.file_exists(f):
			continue
		var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(f))
		if j is Dictionary and j.get("pairs") is Dictionary and (j.pairs as Dictionary).has(pair):
			return n
	return 0

# one Settings tree with three entry points (settings_screen.gd's SCOPE_*): the lobby's (this device's own values; a game's rules wait
# behind the save-file picker), a save file's (its rules, bound to its record while the page is open) and the game's own (_open_game_settings).
func _open_settings(page := "", send := false) -> void:
	_show_settings(page, send, SettingsScreen.SCOPE_LOBBY, 0, null)

# The save-file entry: slot 0 or no game selected has no record to bind, so the tree opens as it does inside a game (every option, no binding)
func _open_slot_settings(slot := 0, page := "", from: Control = null) -> void:
	_show_settings(page, false, SettingsScreen.SCOPE_SAVE if slot > 0 and shell.selected_rom != "" else SettingsScreen.SCOPE_GAME, slot, from)

# The save files the Rules header's picker offers: the selected game's configured ones
func _save_choices() -> Array:
	var out: Array = []
	if shell.selected_rom == "":
		return out
	for r in shell.roms_ctl._slot_store().list(shell.selected_rom, shell.cfg):
		if r.configured or r.has_game:
			out.append({"slot": r.slot, "title": SlotScreen.title_of(int(r.slot), str(r.kind if r.kind != "" else SlotStore.legacy_kind(int(r.slot))))})
	return out

func _show_settings(page: String, send: bool, scope: String, slot: int, from: Control) -> void:
	CrashLog.note("settings")
	var hidden: Control = from if from != null else shell.lobby
	hidden.hide()
	shell.backdrop.set_covered(true) # Settings is an opaque screen: the background stops behind it
	shell.settings.lacks = shell.roms_ctl._lacks_of(shell.selected_rom)
	shell.settings.unavailable = shell.roms_ctl._unavailable_of(shell.selected_rom)
	var bound := false
	var title := ""
	if scope == SettingsScreen.SCOPE_SAVE:
		var rec = shell.roms_ctl._slot_store().get_slot(shell.selected_rom, slot, shell.cfg)
		var kind := str(rec.get("kind", SlotStore.legacy_kind(slot)))
		title = SlotScreen.title_of(slot, kind)
		bound = shell.settings.bind_slot(shell.roms_ctl._slot_store(), shell.selected_rom, slot, kind, shell.cfg) == ""
		shell.settings.show_unsupported = true
	var s := SettingsScreen.new()
	s.set_anchors_preset(Control.PRESET_FULL_RECT)
	s.scope = scope
	s.slot_title = title
	s.slot_started = scope == SettingsScreen.SCOPE_SAVE and shell.library.slot_has_game(shell.selected_rom, slot)
	s.save_choices = _save_choices()
	s.save_slot = slot if scope == SettingsScreen.SCOPE_SAVE else 0
	s.game_lib = shell.library
	s.game_sha1 = shell.selected_rom
	s.game_busy = shell.roms_ctl._slot_busy()
	s.allow_update_check = true # the lobby's Settings only: a check is never started from inside a game
	shell.flow_ctl._voice_wire(s) # before setup(): setup builds the pages, and the Voice section reads voice_offered
	s.setup(shell.settings, shell.cfg, shell.config_path, {}, false, shell.touch_prefs, shell.gamepad, shell.partner_prefs, shell.overlay_prefs, shell.extras_prefs, shell.sound_prefs)
	s.bundle = _report_bundle()
	s.restored.connect(_on_restored)
	if page != "":
		s.show_page(page)
	if send:
		s.send_report.call_deferred()
	s.edit_layout.connect(shell.menu_ctl._open_layout_editor)
	s.edit_overlays.connect(shell.boxes_ctl._open_overlay_editor)
	s.overlay_changed.connect(shell.boxes_ctl._stream_changed) # first: the restyle below draws the panel with the new values
	s.overlay_changed.connect(shell.boxes_ctl._restyle_overlays)
	s.ui_size_changed.connect(shell._fit_scale)
	s.tutorial_requested.connect(func(): shell.lobby_ctl._show_tutorial(Callable(), s))
	s.shortcuts_requested.connect(shell._open_shortcuts)
	s.update_check_requested.connect(func(): shell.updater.manual())
	s.setup_requested.connect(func(): shell.lobby_ctl._show_setup(s))
	s.achievements_changed.connect(func(on: bool):
		shell.ach_on = on
		shell.roms_ctl._save_cfg()
		shell.flow_ctl._send_extras())
	var rooms_were := UiPrefs.online_rooms()
	var leave := func():
		if UiPrefs.online_rooms() != rooms_were: # Settings > Network > Play over the internet
			shell.online_rooms = BetaScope.ONLINE_ROOMS_OFFERED or UiPrefs.online_rooms()
			shell.lobby_ctl._refresh_play()
		if bound:
			shell.settings.unbind(shell.cfg)
			shell.roms_ctl._save_cfg()
		shell.settings.show_unsupported = false
		shell.backdrop.set_covered(false) # reads the Background setting again
		s.queue_free()
	s.language_changed.connect(func():
		var here := s.current_page()
		leave.call()
		shell.lobby_ctl._rebuild_lobby()
		if from != null and is_instance_valid(from):
			from.queue_free()
			shell.slots_screen = null
		hidden.hide()
		if scope == SettingsScreen.SCOPE_SAVE:
			_open_slots()
			_open_slot_settings(slot, here, shell.slots_screen)
		else:
			_show_settings(here, false, scope, slot, null))
	s.save_chosen.connect(func(n: int): # the Rules header's picker: this tree again, on that save file (its record bound, this one's written)
		var here := s.current_page()
		leave.call()
		hidden.hide()
		_show_settings(here, false, SettingsScreen.SCOPE_SAVE, n, from))
	s.closed.connect(func():
		leave.call()
		if from != null and is_instance_valid(from):
			from.show()
		else:
			shell.lobby.show())
	s.game_switched.connect(func(sha1: String):
		leave.call()
		if from != null and is_instance_valid(from): # the slot list of the copy left behind
			from.queue_free()
			shell.slots_screen = null
		shell.roms_ctl._select_rom(sha1)
		shell.roms_ctl._fill_roms()
		shell.lobby.show())
	s.two_players_requested.connect(func():
		s.closed.emit()
		shell.open_two_players.call_deferred())
	shell.screens.push(s, func(): s.closed.emit(), false, true) # B is read by the screen itself (a button being assigned owns it)
	shell.add_child(s)

# A together game this device hosts that never started and has no partner yet is named first, whatever list made it (the New game wizard
# names its own; a guest's join names its partner). `go` runs once both names are stored; Back leaves the game as it was.
func _named_first(n: int, kind: String, go: Callable) -> void:
	var store: SlotStore = shell.roms_ctl._slot_store()
	var rec: Dictionary = store.get_slot(shell.selected_rom, n, shell.cfg)
	var started := store.list(shell.selected_rom, shell.cfg).any(func(r: Dictionary) -> bool: return int(r.slot) == n and bool(r.has_game))
	# the seats of one screen (two or three players at one device, a phone as a seat) play side by side: nobody is named there
	if kind != SlotStore.KIND_TOGETHER or TwoPlayers.active != null or started or str(rec.get("partner", "")) != "" or str(rec.get("role", "")) == JoinGame.ROLE_GUEST:
		go.call()
		return
	var step := NameStep.new()
	var game := str(rec.get("name", ""))
	step.setup(true, game if game != "" else shell.settings.game_name, "")
	step.back.connect(func(): step.queue_free())
	step.done.connect(func(g: String, w: String):
		store.update(shell.selected_rom, n, {"name": g, "partner": w}, shell.cfg)
		step.queue_free()
		shell.roms_ctl._fill_roms()
		go.call())
	shell.screens.push(step, func(): step.back.emit())
	shell.add_child(step)

# the slot list of the selected game (Games), opened from its library card
func _open_slots() -> void:
	if shell.selected_rom == "":
		return
	CrashLog.note("slots")
	shell.lobby.hide()
	shell.settings.lacks = shell.roms_ctl._lacks_of(shell.selected_rom)
	shell.settings.unavailable = shell.roms_ctl._unavailable_of(shell.selected_rom)
	var s := SlotScreen.new()
	s.busy = shell.roms_ctl._slot_busy
	s.config_path = shell.config_path
	s.ach_store = shell.ach_store
	s.setup(shell.roms_ctl._slot_store(), shell.selected_rom, shell.settings.game_name, shell.settings, shell.cfg, HackCfg.id_of_scopes(shell.settings.scopes))
	s.closed.connect(func():
		shell.slots_screen = null
		s.queue_free()
		shell.lobby.show())
	s.changed.connect(shell.roms_ctl._fill_roms)
	s.open_settings.connect(func(n: int): _open_slot_settings(n, "", s))
	s.play_slot.connect(func(n: int, kind: String):
		shell.slots_screen = null
		s.queue_free()
		shell.lobby.show()
		shell.slot_pick = n
		_named_first(n, kind, func():
			if kind == SlotStore.KIND_ALONE:
				_play_alone()
			elif shell.online_rooms:
				_play("")
			else:
				_open_local())) # the online rooms are hidden: a together game is played through the local pairing
	shell.slots_screen = s
	shell.screens.push(s, func(): if not s.close_card(): s.closed.emit())
	shell.add_child(s)

# the report and restore logic over this app's library and the game picked
func _report_bundle() -> ReportBundle:
	var b = ReportBundle.new(shell.library, shell.hacks)
	b.config_path = shell.config_path
	b.reports_dir = Seats.user(b.reports_dir, shell.seat_no()) # a seat's reports and restore backups are its own (seats.gd)
	b.backups_dir = Seats.user(b.backups_dir, shell.seat_no())
	b.selected = shell.selected_rom
	b.partner_build = shell.partner_build
	return b

# A report or a save was restored (or undone) from Settings: what the app holds in memory is read again from portal.cfg, or the next change
# would write the old values back over it
func _on_restored(cfg_changed: bool) -> void:
	if cfg_changed:
		shell.cfg.load(shell.config_path)
		Lang.load_from(shell.cfg)
		shell.settings.load_from(shell.cfg)
		shell.touch_prefs.load_from(shell.cfg)
		shell.partner_prefs.load_from(shell.cfg)
		shell.overlay_prefs.load_from(shell.cfg)
		shell.extras_prefs.load_from(shell.cfg)
		shell.sound_prefs.load_from(shell.cfg)
		shell.sound_prefs.apply()
		shell.stream_prefs.load_from(shell.cfg)
		shell.obs_ctl.set_panel(shell.stream_prefs.value("on"))
		shell.ach_on = not is_same(shell.cfg.get_value("achievements", "on", true), false)
		shell.gamepad.load_from(shell.cfg)
		shell.friends.load_from(shell.cfg)
		shell.selected_rom = shell.lobby_ctl._stored_selection()
	shell.roms_ctl._fill_roms()

func _open_local(host := false, cont := {}) -> void:
	if not host and shell.games_ctl._picked_together_slot(): # a together game with a save is continued, never set up again on the old screen
		shell.games_ctl._continue_together(shell.selected_rom, shell.slot_pick)
		return
	CrashLog.note("local game")
	shell.lobby.hide()
	var s := LocalGame.new()
	var slot = shell.slot_pick if shell.slot_pick > 0 else _kind_slot(SlotStore.KIND_TOGETHER) # the slot picked before it (_choose_slot); else the together game played last; its checkpoints
	shell.slot_pick = 0
	if host: # New game's host screen: the QR and the room code only; Continue's too, waiting for its partner
		s.host_only = true
		s.continue_plan = cont
		var pair_id := str(cont.get("pair", "")) # the game's identity: the slot's, made now when the game has none (join_game.gd host_pair)
		if pair_id == "" and shell.selected_rom != "":
			pair_id = JoinGame.host_pair(shell.roms_ctl._slot_store(), shell.cfg, shell.selected_rom, slot, _has_checkpoints(shell.selected_rom, slot))
		var gname := JoinGame.host_label(shell.roms_ctl._slot_store(), shell.cfg, shell.selected_rom, slot) # the game's name as the host gave it, for the guest's copy
		s.host_info = {"game": _game_identity(shell.selected_rom), "name": _host_name(), "pair": pair_id, "gname": gname, "find": JoinGame.find_word(shell.cfg, pair_id)}
		s.own_of = shell.games_ctl._own_language # the join QR says it, so the other device can use its own language's copy
		s.room_key_of = func(code: String) -> String: return shell.relay.room_key(code) if shell.relay != null else "" # the join QR's secret
		s.looker_of = func(code: String) -> Dictionary: return shell.relay.looker(code) if shell.relay != null else {} # who is ready
		s.reserve_room = func() -> String:
			if shell.relay == null:
				return ""
			var info := {"game": _game_identity(shell.selected_rom), "name": _host_name(), "pair": pair_id, "gname": gname}
			return JoinGame.host_room(shell.hosted, pair_id, info, shell.relay.keep_room, shell.relay.reserve_room)
		s.release_room = func(code: String):
			if shell.relay != null:
				shell.relay.release_room(code)
			if shell.relay == null or not shell.relay.has_room(code): # a room that stays is still found by its pair
				shell.hosted.erase(code)
		s.two_here_offered = TwoPlayers.can_start_from(shell)
		s.two_here.connect(func():
			s.queue_free() # not closed: the save file stays for the game about to start
			shell.lobby.show()
			shell.slot_pick = slot
			_two_here.call_deferred()) # the window moves this whole screen: not under the button's own press
	s.saves_dir = shell.library.checkpoints_path(shell.selected_rom, slot) if shell.selected_rom != "" else ""
	var pair: Variant = shell.cfg.get_value("portal", "local_pair", {})
	s.cannot_play = _cannot_play
	_wire_join(s)
	s.setup(start_relay, func(info: Dictionary): shell.local_info = info, str(shell.cfg.get_value("portal", "local_server", Settings.server(shell.cfg))), null, _play_missing,
		pair if pair is Dictionary else {}, _remember_pairing)
	s.closed.connect(func():
		s.queue_free()
		shell.lobby.show()
		if host and _free_unplayed(slot): # the host left before the game began: the save file the wizard made goes again
			shell.roms_ctl._fill_roms())
	s.add_rom.connect(func():
		s.queue_free()
		shell.lobby.show()
		shell.roms_ctl._browse())
	s.play.connect(func(server: String, room: String):
		s.queue_free()
		shell.lobby.show()
		var wifi := s.game_wifi()
		var hotspot: bool = server.begins_with("127.") and str(shell.local_info.get("ssid", "")) != ""
		shell.slot_pick = slot
		_play(room, server, true, false, s.prefer, func(): # the online server in the lobby is left as it was
			shell.game_wifi = wifi # what Android may take away while the app sleeps, and what the game asks for again on resume
			shell.game_hotspot = hotspot))
	shell.screens.push(s, s.request_back) # one level up inside it first (the saves, the waiting card), and a host is asked before leaving
	shell.add_child(s)

# The host screen's "Two players in one window": share the window if it is not yet, and play together
func _two_here() -> void:
	if TwoPlayers.active == null:
		shell.open_two_players()
	if TwoPlayers.active != null:
		TwoPlayers.active._play_pressed()

# Whether the slot's checkpoint folder already holds a pair (its joint saves)
func _has_checkpoints(sha1: String, slot: int) -> bool:
	return not MyGames.pairs_of(shell.library, sha1, slot).is_empty()

# What the join QR says about the game: the hack's id for a hack, else the ROM's sha1 (qr.gd join_text)
func _game_identity(sha1: String) -> String:
	if shell.hacks.exists(sha1):
		for h in shell.hacks.hacks:
			if h.sha1 == sha1:
				return str(h.get("id", sha1))
	return sha1

# The host's name on the QR and on the partner's card: [portal] host_name, else this device's model, else "Player 1"
func _host_name() -> String:
	var n = SlotStore.clean_name(str(shell.cfg.get_value("portal", "host_name", "")))
	if n == "":
		n = SlotStore.clean_name(OS.get_model_name())
	if n == "" or n == "GenericDevice":
		n = Lang.t("Player 1")
	return n

# The last successful join of this device as the joining side: the host's Wi-Fi and server, so the next time is one button.
func _remember_pairing(pair: Dictionary) -> void:
	shell.cfg.set_value("portal", "local_pair", pair)
	shell.roms_ctl._save_cfg()

func _play_alone(asked := false, target := 0) -> void:
	if target == 0:
		target = shell.slot_pick
	shell.slot_pick = 0
	if shell.selected_rom != "" and not asked:
		var plan := _d41_plan(target)
		if not plan.is_empty():
			# the first time in the player's own slot while the pair's has a game: start from nothing, or from a copy of it.
			# in the slot picked
			Notices.open("D41", shell, {}, {"fresh": _play_alone.bind(true, int(plan.to)), "copy": _copy_to_alone.bind(plan)})
			return
	if start_relay() != "":
		_port_busy(_play_alone.bind(true, target))
		return
	shell.slot_pick = target if target > 0 else _kind_slot(SlotStore.KIND_ALONE)
	_play("", "127.0.0.1:%d" % Portal.own_port, true, true)

# The place a game of `kind` starts in when none was picked (slot_pick 0): the game of that kind played last, else the newest saved or first
# configured one, else a free place (SlotScreen.preselect, the same choice the slot list marks: the kind's usual number first, then the first
# free one). Only when the store gives none (no game picked, or all six places hold games of the other kind) the old number of the kind.
func _kind_slot(kind: String) -> int:
	var n = SlotScreen.preselect(shell.roms_ctl._slot_store().list(shell.selected_rom, shell.cfg), kind) if shell.selected_rom != "" else 0
	return n if n > 0 else (RomLibrary.SLOT_ALONE if kind == SlotStore.KIND_ALONE else RomLibrary.SLOT_TOGETHER)

# The own slot has never been started (no file: mGBA makes one the first time it runs) and a together slot has a saved game (by kind;
# `target` is the alone slot picked, 0 = the one offered)
func _first_alone(target := 0) -> bool:
	return not _d41_plan(target).is_empty()

func _d41_plan(target := 0) -> Dictionary:
	return SlotCopy.offer(shell.roms_ctl._slot_store(), shell.library, shell.selected_rom, shell.cfg, target) if shell.selected_rom != "" else {}

func _copy_to_alone(plan := {}) -> void:
	shell.roms_ctl._save_cfg()
	if plan.is_empty():
		plan = _d41_plan()
	var why: String = SlotCopy.apply(shell.roms_ctl._slot_store(), shell.library, shell.selected_rom, plan, shell.cfg) if not plan.is_empty() else "nothing"
	if why != "":
		CrashLog.note("game", "copy to the own slot failed: " + why)
		UI.choice(Lang.t("Copy the pair's game"), Lang.t("Could not copy the pair's game. It is still where it was."),
			[{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok"}], {"name": "copy_failed_dialog", "owner": shell})
		return
	if int(plan.from) == RomLibrary.SLOT_TOGETHER and int(plan.to) == RomLibrary.SLOT_ALONE:
		Settings.copy_together_to_alone(shell.cfg) # the legacy sections, for older builds (they read only slots 1 and 2)
	shell.roms_ctl._save_cfg()
	shell.roms_ctl._fill_roms()
	_play_alone(true, int(plan.to))

func _play_missing() -> String:
	if not ClassDB.class_exists("MgbaCore"):
		return "no_core"
	return shell.lobby_ctl._missing_of(shell.selected_rom)

# What the beacon says of a room it holds: the game, the host's name and the room's join secret (the beacon only answers a joiner
# that already named the room's code or its saved pair, see lan_beacon.gd)
func _hosted_answer(code: String) -> Dictionary:
	var h: Dictionary = shell.hosted.get(code, {})
	var a := {"find": JoinGame.find_word(shell.cfg, str(h.get("pair", ""))), "game": str(h.get("game", "")), "name": str(h.get("name", "")), "pair": str(h.get("pair", "")), "gname": str(h.get("gname", "")), "key": shell.relay.room_key(code) if shell.relay != null else ""}
	if shell.games_ctl._own_language(): # read now: a room made before the option changed says what holds today
		a["own"] = true
	return a

func start_relay() -> String:
	if shell.relay:
		return ""
	var r := Relay.new()
	r.single_room_join = true # the other phone joins by scanning the QR: no room code to type, but the QR's secret (docs/protocol.md)
	Portal.own_port = Portal.LOCAL_PORT
	if r.listen(Portal.LOCAL_PORT) != OK:
		var free := 0
		for p in Portal.LOCAL_PORTS_MORE:
			# never discovery's number: the relay's voice socket takes the same number on UDP (relay.gd _voice_open)
			if p != Portal.FIND_PORT and r.listen(p) == OK:
				free = p
				break
		if free == 0:
			return "port_busy"
		Portal.own_port = free
		CrashLog.note("local game", "port %d is taken: using %d" % [Portal.LOCAL_PORT, free])
	shell.relay = r
	shell.beacon = LanBeacon.new() # a joiner on the same home Wi-Fi finds this relay by asking
	shell.beacon.lookup = func(code: String) -> Dictionary: # a joiner typed a room code: only the device that holds it answers
		var room: String = shell.relay.door(code.to_upper()) if shell.relay != null else "" # after a removal only the new code leads in
		return _hosted_answer(room) if room != "" and shell.hosted.has(room) else {}
	shell.beacon.pair_lookup = func(pair: String) -> Dictionary: # the partner of a saved game asks for its host by the pair id
		if shell.relay == null or pair == "":
			return {}
		var code := JoinGame.room_of_pair(shell.hosted, pair, func(c: String) -> bool: return shell.relay.has_room(c) and shell.relay.door(c) == c)
		if code == "": # none is open: the one somebody was removed from
			code = JoinGame.room_of_pair(shell.hosted, pair, shell.relay.has_room)
		if code == "":
			return {}
		var a := _hosted_answer(code)
		var closed: bool = shell.relay.door(code) != code # a closed room is entered by its new code only
		if closed and a.find == "": # and only by whoever says the pair's word
			return {}
		a["room"] = shell.relay.invite_code(code) if closed else code
		return a
	shell.beacon.alone_asked.connect(func(_pair: String): shell.solo_ctl.partner_alone_asked()) # an alone guest asked for this host's pair
	if shell.beacon.listen(Portal.FIND_PORT, Portal.own_port) != OK: # not fatal: the joiner can still type the server
		CrashLog.note("local game", "LAN discovery off: UDP port %d is taken" % Portal.FIND_PORT)
	return ""

func _port_busy(again: Callable) -> void:
	Notices.open("D3", shell, {"port": Portal.LOCAL_PORT}, {"retry": again})

func _cannot_play(code: String, owner: Node = null) -> void:
	var over: Node = owner if owner != null else shell
	var sha1 = shell.selected_rom
	match code:
		"no_core":
			Notices.open("N2", over)
		"no_image":
			Notices.open("D2", over, {}, {"again": shell.roms_ctl._browse})
		"no_base":
			Notices.open("D10", over, {"base": shell.hacks.base_label(shell.hacks.status(shell.library, sha1).base)}, {"add": shell.roms_ctl._browse, "delete": func(): shell.roms_ctl._delete_rom(sha1)})
		"no_patch":
			Notices.open("D11", over, {}, {"add": shell.roms_ctl._browse_patch, "delete": func(): shell.roms_ctl._delete_rom(sha1)})
		_:
			Notices.open("D1", over, {}, {"add": shell.roms_ctl._browse})

func _hack_problem(r: Dictionary, sha1: String) -> void:
	match str(r.get("reason", "")):
		"no_base":
			_cannot_play("no_base")
		"no_patch":
			_cannot_play("no_patch")
		"no_image":
			_cannot_play("no_image")
		"gone":
			if shell.selected_rom == sha1:
				shell.selected_rom = ""
			shell.roms_ctl._fill_roms()
		_:
			Notices.open("D39", shell, {"details": str(r.get("error", ""))}, {"add": shell.roms_ctl._browse_patch, "delete": func(): shell.roms_ctl._delete_rom(sha1)})

# The relay address of an online game: the one given (a partner's, the Local game's), else the one set in Settings > Common settings
func _server_text(server := "") -> String:
	return server if server != "" else Settings.server(shell.cfg).strip_edges()

func ask_damaged_save(library: RomLibrary, sha1: String, slot: int, offer: String, shared: bool, start: Callable, cancel := func(): pass) -> void:
	Notices.open("D55", shell, {"when": SavesScreen.date_text(int(offer.get_slice("-", 0))), "shared": shared}, {
		"use": func():
			var why := library.restore_backup(sha1, slot, offer)
			if why == "":
				start.call(false)
			else:
				CrashLog.note("game", "save copy not restored: " + why)
				Notices.open("D53", shell, {}, {"retry": func(): start.call(false), "cancel": cancel}),
		"anyway": func(): start.call(true),
		"cancel": cancel})

# Start the game and connect: room "" creates a room, a code joins that room. solo: "Play alone" (its own rolling autosave);
# prefer: the joint checkpoint picked on the Local game screen ("" = the newest both games have).
# `after` runs once the game is running (at once, or after a question was answered); `anyway`: the damaged save was accepted.
func _play(room: String, server := "", local := false, solo := false, prefer := "", after := Callable(), anyway := false) -> void:
	var picked: int = shell.slot_pick # the place a wizard or a join made for this start: freed again if the game never runs
	var text := _server_text(server)
	var srv := Portal.parse_server(text)
	var modded = shell.roms_ctl.modified.lib # a modified game starts only while the check says it may (modified_library.gd)
	var is_modded: bool = modded.exists(shell.selected_rom)
	if is_modded and not modded.full_coop(shell.selected_rom):
		shell.slot_pick = 0
		_free_unplayed(picked)
		shell.roms_ctl.modified._problem(modded.coop_line(shell.selected_rom))
		return
	var missing := _play_missing()
	if missing != "":
		shell.slot_pick = 0
		_free_unplayed(picked)
		_cannot_play(missing)
		return
	if srv.has("error"):
		shell.slot_pick = 0
		_free_unplayed(picked)
		Notices.open("N3", shell, {"text": str(srv.error)}, {"settings": _open_settings})
		return
	if not Portal.valid_room(room):
		_free_unplayed(picked)
		return # the code field only holds letters and digits (Portal.filter_room): nothing the player typed gets here
	NoticeFilter.remember_room(Portal.room_code(room)) # never the join secret that may follow the code
	if not local and not solo and shell.friends.blocked_room(text, Portal.room_code(room)) >= 0:
		shell.slot_pick = 0
		_free_unplayed(picked)
		PartnerSafety.refused(shell)
		return
	# Play never opens the tutorial or the first-run assistant (setup_assistant.gd is shown at the first launch, once)
	_remember_server(text, local)

	DirAccess.make_dir_recursive_absolute(shell.library.saves_dir)
	if not Portal.can_write(shell.library.saves_dir):
		CrashLog.note("game", "no room to save")
		shell.slot_pick = 0
		if local:
			_release_wifi()
		Notices.open("D53", shell, {}, {
			"retry": func(): # the game that was picked, never the one played last; a new one keeps its place until the notice is answered
				shell.slot_pick = picked
				_play(room, server, local, solo, prefer, after, anyway),
			"cancel": func(): _free_unplayed(picked)})
		return
	var slot = shell.slot_pick if shell.slot_pick > 0 else _kind_slot(SlotStore.KIND_ALONE if solo else SlotStore.KIND_TOGETHER) # a slot picked in the list; else the game of this kind played last, else a free place (any place takes either kind)
	shell.slot_pick = 0
	if shell.library.save_busy(shell.selected_rom, slot): # the emulator would refuse it and the ROM would get the blame
		CrashLog.note("game", "save cannot be read")
		_free_unplayed(picked)
		if local:
			_release_wifi()
		Notices.open("D53", shell, {"why": "busy"}, {"retry": func():
			shell.slot_pick = slot
			_play(room, server, local, solo, prefer, after, anyway)})
		return
	var offer: String = "" if anyway else shell.library.damaged_save_offer(shell.selected_rom, slot)
	if offer != "": # asked before anything of this start is written
		var again := func(skip: bool):
			shell.slot_pick = slot
			_play(room, server, local, solo, prefer, after, skip)
		var view := SavesScreen.disk_view(shell.library.checkpoints_path(shell.selected_rom, slot))
		var shared: bool = not solo and [view.get("auto", []), view.get("slots", [])].any(func(l: Array) -> bool: return l.any(func(e: Variant) -> bool: return e is Dictionary))
		ask_damaged_save(shell.library, shell.selected_rom, slot, offer, shared, again, func():
			_free_unplayed(picked)
			if local:
				_release_wifi())
		return
	var copied := false
	if is_modded:
		var ready: Dictionary = modded.before_coop(shell.selected_rom) # the first start with a saved game keeps a copy of it
		if ready.has("error"):
			_free_unplayed(slot)
			if local:
				_release_wifi()
			shell.roms_ctl.modified._problem(str(ready.error))
			return
		copied = ready.copied
	var bound = shell.settings.bind_slot(shell.roms_ctl._slot_store(), shell.selected_rom, slot, "alone" if solo else "together", shell.cfg) # the slot's values come from its record
	if bound != "":
		CrashLog.note("game", "slot store: " + bound)
	elif shell.roms_ctl._slot_store().update(shell.selected_rom, slot, {"played": int(Time.get_unix_time_from_system())}, shell.cfg) != "": # the slot picker selects it next time
		CrashLog.note("game", "slot store: played not kept")
	shell.playing_slot = slot
	shell.host_cfg_n = -1
	shell.peer_cfg_key = ""
	shell.first_join_run = false
	shell.noted_pair = ""
	shell.settings.show_unsupported = true # the rows the game cannot take stay in the in-game Settings, greyed, with the hack's name
	shell.roms_ctl._save_cfg()
	shell.cfg.set_value("portal", "last_slot", slot) # the report bundle names the slot played last
	var save = ProjectSettings.globalize_path(shell.library.save_path(shell.selected_rom, slot)) # a hack's save is named after its patched hash, like a ROM's
	var image := PackedByteArray() # a hack: the patched image, rebuilt in memory from the original and the patch, never written
	var is_hack = shell.hacks.exists(shell.selected_rom)
	if is_hack:
		var built = shell.hacks.image(shell.library, shell.selected_rom)
		if built.has("error"):
			CrashLog.note("game", "hack not rebuilt: " + str(built.get("reason", "")))
			_free_unplayed(slot)
			_hack_problem(built, shell.selected_rom)
			return
		image = built.data
	shell.roms_ctl._cancel_cover() # one core at a time
	var kept = shell.library.backup_save(shell.selected_rom, slot) # mGBA writes the save in place: the last good copy is kept first (a failure is noted, never blocks the start)
	if kept != "":
		CrashLog.note("game", "save backup: " + kept)
	shell.core = ClassDB.instantiate("MgbaCore")
	CrashLog.note("game", "load (%s, room %s)" % ["local" if local else "online", "given" if room != "" else "new"]) # never the code or its secret: the crash report is pasted to others
	var loaded: bool = shell.core.load_rom_bytes(image, save) if is_hack else shell.core.load_rom(ProjectSettings.globalize_path(shell.library.rom_path(shell.selected_rom)), save)
	image = PackedByteArray()
	if loaded: # before the entry point: a modified game's clean game, cleared for every other
		shell.core.run_lua(ModCheck.base_lua(shell.library.modified_record(shell.selected_rom)))
	if not loaded or not shell.core.load_script(Portal.lua_main()):
		var why = "\n".join(shell.core.take_logs())
		shell.core = null
		if local:
			_release_wifi() # no game uses the host's Wi-Fi the Local screen joined
		CrashLog.note("game", "load failed: " + why.substr(0, 300))
		_free_unplayed(slot)
		Notices.open("D2", shell, {"details": why}, {"again": shell.roms_ctl._browse})
		return
	shell.core.run_lua(Portal.GATE_CALL) # a reconnect waits for this portal's verdict on the host (reach_probe.gd)
	shell.core.run_lua(Portal.SOCKET_CLOSE_FIX) # before any socket: a closed one must not be closed again at unload
	shell.settings.lacks = shell.roms_ctl._lacks_of(shell.selected_rom) # the game being started, not the one Settings was last opened for
	shell.settings.unavailable = shell.roms_ctl._unavailable_of(shell.selected_rom)
	var sent: Dictionary = shell.settings.for_client() # before the game starts: the rules and the options table
	shell.core.run_lua(Portal.rules_call(sent.rules))
	shell.core.run_lua(Portal.screen_for_call(shell.settings.screen_for))
	shell.core.run_lua(Portal.options_call(sent.options))
	shell.core.run_lua(Portal.build_call(Portal.build_number(), shell.selected_rom)) # who this is, for the partner
	shell.core.run_lua(Portal.own_language_call(shell.games_ctl._own_language())) # every seat, before it hosts or joins
	shell.panels_ctl._push_honor()
	shell.core.run_lua(shell.partner_prefs.lua_call())
	shell.core.run_lua(shell.flow_ctl._extras_call())
	shell.textbox_sent = false # a new client starts with it off (Coop:textbox); told only when the player turned it on
	shell.panels_ctl._send_textbox()
	shell.extras_events = ExtrasEvents.new()
	shell.extras_shown = false
	shell.ff_clock = 0.0
	var cp_dir = shell.library.checkpoints_path(shell.selected_rom, slot) # the joint checkpoints of this ROM (the own slot's folder for "Play alone")
	DirAccess.make_dir_recursive_absolute(cp_dir)
	var rec_now: Dictionary = shell.roms_ctl._slot_store().get_slot(shell.selected_rom, slot, shell.cfg)
	var game_pair := ""
	if not solo and JoinGame.continue_plan(rec_now).role == JoinGame.ROLE_HOST: # the host starts the joint game from the pair its slot holds
		game_pair = JoinGame.host_pair(shell.roms_ctl._slot_store(), shell.cfg, shell.selected_rom, slot, _has_checkpoints(shell.selected_rom, slot))
	var cp_call = Portal.checkpoints_call(ProjectSettings.globalize_path(cp_dir), solo, 1 if shell.library.save_info(shell.selected_rom, slot).saved else 0, game_pair, # has a save
		{"rand": Crypto.new().generate_random_bytes(32).hex_encode(), "known": _known_pairs(rec_now),
		"same": local and TwoPlayers.active != null and TwoPlayers.active.mains.size() == shell.room_seats})
	if cp_call != "":
		shell.core.run_lua(cp_call)
		if prefer != "":
			shell.core.run_lua("coop.cp_prefer(%s)" % Portal.to_lua(prefer))
	shell.saves_view = {}
	shell.solo_quiet = solo
	shell.server_text = text
	shell.playing_local = local
	shell.status = {}
	shell.obs_ctl.game_left()
	shell.settings_view = {}
	shell.last_answer_n = 0
	shell.last_refused_n = 0
	shell.last_req_key = ""
	shell.last_who_key = ""
	shell.had_partner = false
	shell.link_quality.clear()
	shell.link_quality.told = false
	shell.tracked_room = ""
	shell.game_wifi = {}
	shell.game_hotspot = false
	shell.wifi_lost = false
	shell.wifi_asked = false
	shell.hotspot_lost = false
	shell.hotspot_asked = false
	shell.roms_ctl._slot_store().update(shell.selected_rom, slot, {"provisional": false}, shell.cfg) # the game ran: the save file is kept from now on
	var store = shell.roms_ctl._slot_store()
	var sha: String = shell.selected_rom
	shell.diary.begin(shell.library.diary_path(sha, slot), save, SavePeek.game_of(sha, HackCfg.id_of_scopes(shell.settings.scopes)),
		func() -> String: return SessionDiary.partner_name(store, sha, slot, shell.cfg, shell.friends.list))
	_connect(room)
	shell.lobby.queue_free()
	shell.game_ctl._game_screen()
	shell.panels_ctl.keys_at = Time.get_ticks_msec() + shell.panels_ctl.KEYS_WAIT_MS if DisplayServer.get_name() != "headless" else 0 # a headless run counts the notices
	if after.is_valid():
		after.call()
	if copied:
		shell._game_notice(Lang.t("A copy of your saved game was kept before playing together."))

# Frees the save file a New game wizard or a join made when its game never ran (SlotStore.free_if_unplayed); true when it did
func _free_unplayed(slot: int) -> bool:
	if slot <= 0 or shell.selected_rom == "":
		return false
	var freed: bool = shell.roms_ctl._slot_store().free_if_unplayed(shell.selected_rom, slot, shell.cfg)
	if freed:
		shell.roms_ctl._fill_roms()
	return freed

# The relay address of this game. An online one is the lobby's server; a Local game's is kept apart (the lobby's must not turn into
# 192.168.49.1 or 127.0.0.1), and only a joiner's gateway is worth keeping: the host's own relay is "this device".
func _remember_server(text: String, local: bool) -> void:
	if not local:
		if shell.link_invite.is_empty() or text != _invite_server(shell.link_invite): # an invitation's server is for that room only
			shell.cfg.set_value("portal", "server", text)
	elif not text.begins_with("127."):
		shell.cfg.set_value("portal", "local_server", text)
	shell.roms_ctl._save_cfg()

# Where the game dials: the server itself, or for tls:// this device's end of the bridge. The reach probes stay on the real
# address (the bridge accepts at once even when the server is down).
func dial(srv: Dictionary) -> Dictionary:
	if not srv.get("tls", false):
		return srv
	if shell.bridge == null or not shell.bridge.serves(srv.host, srv.port):
		if shell.bridge != null:
			shell.bridge.stop()
		shell.bridge = OnlineBridge.new()
		shell.bridge.link_closed.connect(_bridge_closed)
		shell.bridge.start(srv.host, srv.port, shell.bridge_roots) # on failure local_port() is 0: the connect fails, nothing goes out in clear
	return {"host": "127.0.0.1", "port": shell.bridge.local_port()}

# The server answers but the secure channel to it fails: said once per bridge, the client goes on trying by itself
func _bridge_closed(reason: String) -> void:
	var m := Notices.bridge_notice(reason)
	if m.is_empty() or shell.core == null or shell.bridge.get_meta("told", false):
		return
	shell.bridge.set_meta("told", true)
	var p: Dictionary = m.p
	if ReachProbe.offline(IP.get_local_addresses()):
		p["why"] = "offline"
	p["hide"] = ["retry"] # the client tries again by itself: a second connect by hand would ask for another room
	Notices.open(m.id, shell, p, {"quit": shell.flow_ctl._quit_to_lobby, "change": shell.flow_ctl._change_address})

# The client's socket:connect blocks the app until the host answers, so the host is probed first (reach_probe.gd, a frame at a time)
# and the client is only told to connect once its port accepted a connection (_poll_reach).
func _connect(room: String) -> void:
	NoticeFilter.remember_room(room) # the code of a room this device joins never shows in a notice
	var meeting: Dictionary = shell.friends.meeting
	if not meeting.is_empty() and (meeting.room != room or meeting.server != shell.server_text):
		shell.friends.meeting = {} # another room was asked for
	if shell.bridge != null:
		shell.bridge.set_meta("told", false) # a new attempt says it again
	var srv = Portal.parse_server(shell.server_text)
	if srv.has("error"): # no server set: nothing to connect to (a join without a server set has nothing to connect to)
		return
	shell.probe_kind = "first"
	shell.probe_room = room
	shell.probe.start(srv.host, srv.port)
	shell.connect_started = Time.get_ticks_msec()

# Live join of a guest playing alone: the host's port is probed, then the running client is switched into its room (solo_play.gd)
func start_switch() -> void:
	var srv = Portal.parse_server(str(shell.solo_ctl.joining.get("server", "")))
	if srv.has("error") or shell.core == null:
		return
	shell.probe_kind = "switch"
	shell.probe.start(srv.host, srv.port)

func _poll_reach() -> void:
	if shell.core == null:
		if shell.probe_kind != "":
			shell.probe.cancel()
			shell.probe_kind = ""
		return
	var now := Time.get_ticks_msec()
	if shell.probe_kind == "":
		if shell.status.get("reconnecting", false) and now >= shell.again_at: # the client waits for a verdict before it dials again
			var srv = Portal.parse_server(shell.server_text)
			if not srv.has("error"):
				shell.probe_kind = "again"
				shell.probe.start(srv.host, srv.port)
		return
	var verdict = shell.probe.poll()
	if verdict == "":
		return
	var kind = shell.probe_kind
	shell.probe_kind = ""
	if kind == "switch":
		var sw = Portal.parse_server(str(shell.solo_ctl.joining.get("server", "")))
		if sw.has("error"): # the game was left meanwhile
			return
		if verdict == "yes":
			shell.solo_ctl.reached()
			var sd := dial(sw)
			_pair_have(shell.probe_room)
			shell.core.run_lua(Portal.switch_call(sd.host, sd.port, shell.probe_room))
		else:
			CrashLog.note("game", "live join: no answer from %s:%d" % [sw.host, sw.port])
			shell.solo_ctl.later()
			shell.panels_ctl._game_notice(Lang.t("Could not reach your partner. Try again later."))
		return
	if kind == "first":
		var srv = Portal.parse_server(shell.server_text)
		if verdict == "yes":
			var d := dial(srv)
			_pair_have(shell.probe_room)
			var meet := _meet_call(d.host, d.port, shell.probe_room)
			shell.core.run_lua(meet if meet != "" else Portal.connect_call(d.host, d.port, shell.probe_room, shell.room_seats, shell.trio_room.seat_in(shell.cfg, shell.probe_room)))
		else:
			CrashLog.note("game", "no answer from %s:%d" % [srv.host, srv.port])
			if shell.notice != null:
				var why: String = "offline" if ReachProbe.offline(IP.get_local_addresses()) else shell.probe.why
				var online: bool = srv.get("tls", false) or (shell.online_rooms and not shell.playing_local)
				var p := {"where": CodeCover.plain("%s:%d" % [srv.host, srv.port]), "online": online, "why": why}
				if online and Portal.is_no_server(shell.server_text): # nothing was written in Settings and this build names no server
					p.merge({"why": "no_server", "hide": ["retry"]}, true)
				Notices.open("D13", shell, p, {
					"retry": shell.flow_ctl._retry_connect, "change": shell.flow_ctl._change_address})
	else:
		shell.core.run_lua(Portal.reach_call(verdict == "yes"))
		shell.again_at = now + shell.REACH_EVERY_MS

# The pairs this device has a partner for, with the name the player gave them: those of the friends list, and the save file's own
func _known_pairs(rec: Dictionary) -> Dictionary:
	var out := {}
	var own := str(rec.get("pair", ""))
	if own != "" and str(rec.get("partner", "")) != "":
		out[own] = str(rec.partner)
	for f: Dictionary in shell.friends.list:
		if str(f.get("pair", "")) != "":
			out[f.pair] = f.name
	return out

# An online room: the client is told what this device holds for its partner, and pairs keys from then on (a Local game never does)
func _pair_have(room: String) -> void:
	if shell.online_rooms and not shell.playing_local:
		shell.core.run_lua("coop.client:pair_have(%s)" % Portal.to_lua(shell.friends.have_of(shell.server_text, room)))

# The client's "meet" call for the partner "Play again" goes back to, "" for any other connection
func _meet_call(host: String, port: int, room: String) -> String:
	var meeting: Dictionary = shell.friends.meeting
	if shell.playing_local or meeting.is_empty() or meeting.room != room or meeting.server != shell.server_text:
		return ""
	var i: int = shell.friends.find(meeting.server, room)
	var m: Dictionary = shell.friends.meet_request(i, 0)
	if m.is_empty(): # no pair key since somebody was removed: the room's own code, with the secret of the seat held there
		var f: Dictionary = shell.friends.list[i] if i >= 0 else {}
		if not (f.has("door") and f.has("vk")):
			return ""
		var was: int = shell.trio_room.seat_in(shell.cfg, room)
		return "coop.join(%s, %s, %d, %s, %s)" % [Portal.to_lua(room), Portal.to_lua(host), port, str(was) if was >= 0 else "nil",
			Portal.to_lua(f.vk)]
	return "coop.client:meet(%s, %s, %s, %s, %s, %d)" % [Portal.to_lua(m.k), str(int(m.seat)) if m.has("seat") else "nil",
		Portal.to_lua(m.sk) if m.has("sk") else "nil", Portal.to_lua(room), Portal.to_lua(host), port]

# The joiner's Wi-Fi to the host went (the plugin already let it go). The client reconnects by itself once it is back.
func _on_wifi_failed(why: String) -> void:
	if shell.core == null or shell.game_wifi.is_empty():
		return # not in a game on the host's Wi-Fi: the Local game screen handles its own joins
	var code := Notices.reason_code(why) # the plugin sends a code (and Android's own words after a "|"): the words go to the log only
	var raw := Notices.reason_raw(why)
	CrashLog.note("game", "Wi-Fi lost: %s %s" % [code, raw])
	var was_asked = shell.wifi_asked
	shell.wifi_lost = true
	shell.wifi_asked = false
	if was_asked: # the ask itself failed: no loop, the next resume tries once more
		Notices.open("D32", shell, {"code": code, "details": raw}, {"retry": _ask_wifi, "quit": shell.flow_ctl._quit_to_lobby})
	elif not shell.app_paused:
		_ask_wifi()
	shell.flow_ctl._refresh_hud()

func _ask_wifi() -> void:
	if shell.hotspot == null or shell.game_wifi.is_empty():
		return
	shell.wifi_asked = true
	CrashLog.note("game", "join the host's Wi-Fi again")
	shell.hotspot.join_wifi(str(shell.game_wifi.get("ssid", "")), str(shell.game_wifi.get("password", "")), str(shell.game_wifi.get("security", "")))
	shell.flow_ctl._refresh_hud()

func _on_wifi_joined(gateway: String) -> void:
	if shell.core == null or shell.game_wifi.is_empty() or not shell.wifi_lost:
		return
	shell.wifi_lost = false
	shell.wifi_asked = false
	CrashLog.note("game", "Wi-Fi back (gateway %s)" % gateway)
	shell.panels_ctl._game_notice(Lang.t("Back on the host's Wi-Fi. Waiting for your partner..."))
	shell.flow_ctl._refresh_hud()

# The host's hotspot went (Android may stop it while the phone sleeps): opened again with the same name if Android gives it back.
func _on_hotspot_stopped() -> void:
	if shell.core == null or not shell.game_hotspot:
		return
	CrashLog.note("game", "the hotspot stopped")
	shell.hotspot_lost = true
	if not shell.app_paused and not shell.hotspot_asked:
		_ask_hotspot()
	shell.flow_ctl._refresh_hud()

func _retry_hotspot() -> void:
	if shell.core != null and not shell.hotspot_asked:
		_ask_hotspot()

func _ask_hotspot() -> void:
	if shell.hotspot == null:
		return
	shell.hotspot_asked = true
	CrashLog.note("game", "open the hotspot again")
	shell.hotspot.start()
	shell.flow_ctl._refresh_hud()

func _on_hotspot_started(ssid: String, password: String) -> void:
	if shell.core == null or not shell.game_hotspot or not shell.hotspot_asked:
		return
	shell.hotspot_lost = false
	shell.hotspot_asked = false
	if ssid == str(shell.local_info.get("ssid", "")) and password == str(shell.local_info.get("password", "")):
		CrashLog.note("game", "the hotspot is back")
		shell.panels_ctl._game_notice(Lang.t("Your Wi-Fi is back. Your partner reconnects by itself."))
	else: # Android chose a new name: the partner needs the new code (the menu shows it)
		CrashLog.note("game", "the hotspot is back with a new name")
		shell.local_info = shell.local_info.merged({"ssid": ssid, "password": password}, true)
		shell.panels_ctl._game_notice(Lang.t("Your Wi-Fi came back with a new name: your partner must scan the new code."))
		if is_instance_valid(shell.menu) and not shell.menu.visible:
			shell.menu_ctl._toggle_menu()
	shell.flow_ctl._refresh_hud()

func _on_hotspot_failed(why: String) -> void:
	if shell.core == null or not shell.game_hotspot or not shell.hotspot_asked:
		return
	shell.hotspot_asked = false # hotspot_lost stays: the next resume tries once more
	var code := Notices.reason_code(why)
	var raw := Notices.reason_raw(why)
	CrashLog.note("game", "the hotspot did not open again: %s %s" % [code, raw])
	Notices.open("D33", shell, {"code": code, "details": raw}, {"retry": _retry_hotspot, "quit": shell.flow_ctl._quit_to_lobby})
	shell.flow_ctl._refresh_hud()

# Back to the phone's own network (no-op when this app joined none).
func _release_wifi() -> void:
	if Engine.has_singleton("LocalHotspot"):
		Engine.get_singleton("LocalHotspot").release_wifi()
