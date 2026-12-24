# SPDX-License-Identifier: GPL-3.0-or-later

# The lobby: builds the screen (ROM, games, friends and settings entries), runs the first-run setup and tutorial entry
# points, and refreshes the play buttons and banners as the state changes.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control, and the state it works on is
# read and written as `shell.<member>`.

extends RefCounted

const CodeCover := preload("res://code_cover.gd")
var cover: RefCounted # the Join row's and the invitation's
const BetaNotice := preload("res://beta_notice.gd")
const WhatsNew := preload("res://whats_new.gd")
const CrashLog := preload("res://crash_log.gd")
const HelpPage := preload("res://help_page.gd")
const Lang := preload("res://lang.gd")
const LobbyLayout := preload("res://lobby_layout.gd")
const Portal := preload("res://portal.gd")
const RomLibrary := preload("res://rom_library.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const SetupAssistant := preload("res://setup.gd")
const SlotStore := preload("res://slot_store.gd")
const Tutorial := preload("res://tutorial.gd")
const UI := preload("res://ui.gd")
const UIScale := preload("res://ui_scale.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const InviteLink := preload("res://invite_link.gd")
const JoinGame := preload("res://join_game.gd")

var shell # main.gd: owns this controller and holds the state it works on


func _init(main) -> void:
	shell = main


# the Help page (help_page.gd, the topics), also reached from Settings > About: over the screen that asked,
# which waits hidden. Back closes it and shows that screen again; `then` (if valid) runs after. `topic`: the one it opens at.
func _show_tutorial(then := Callable(), over: Control = null, topic := "") -> void:
	if shell.help_screen != null:
		return
	var host: Control = over if over != null else shell.lobby
	var t := HelpPage.new()
	t.setup(Tutorial.detect_kinds(shell.gamepad.present()), shell.gamepad.key_masks(), over != null and over == shell.game_settings) # the Settings of a game being played
	t.start_topic = topic
	t.closed.connect(func():
		t.queue_free()
		shell.help_screen = null
		host.show()
		if then.is_valid():
			then.call())
	shell.help_screen = t
	shell.screens.push(t, t.back, true, true) # Esc, B and Android back close it, read by the page
	host.hide()
	host.get_parent().add_child(t)
	shell.gamepad.focus(t)

# The same page at one topic, from a notice or a button that has to come back: `back` runs once the page is gone and the focus behind is given back
func _show_topic(topic: String, over: Control, back: Callable) -> void:
	_show_tutorial(Callable(), over, topic)
	var page: Control = shell.help_screen
	if page != null and back.is_valid():
		page.closed.connect(func(): page.tree_exited.connect(func():
			if back.is_valid(): # who asked may have gone with its screen
				back.call_deferred(), CONNECT_ONE_SHOT))

func _help_button() -> Button:
	var b := UI.button(Lang.t("Help"), func(): _show_tutorial(), "ghost")
	b.name = "lobby_help"
	return b

# the setup assistant (setup.gd), over the lobby at the first launch, or over Settings when "Run setup again" asks. Done and
# Skip setup both store the flag (a reopened run never turns "done" into "skipped").
func _show_setup(over: Control = null) -> void:
	if shell.setup_screen != null:
		return
	var host: Control = over if over != null else shell.lobby
	var t := SetupAssistant.new()
	t.setup(Tutorial.detect_kinds(shell.gamepad.present()), shell.gamepad.key_masks(), 0, shell.cfg, shell.config_path, _setup_rom_name())
	t.browse_requested.connect(shell.roms_ctl._browse)
	t.ui_size_changed.connect(shell._fit_scale)
	t.finished.connect(func(outcome: String):
		t.queue_free()
		shell.setup_screen = null
		if outcome == SetupAssistant.DONE or SetupAssistant.state(shell.cfg) == "":
			SetupAssistant.mark(shell.cfg, outcome)
		shell.roms_ctl._save_cfg()
		var was_lobby = host == shell.lobby
		if t.language_touched:
			_rebuild_lobby() # the lobby speaks the language picked in the assistant
			if not was_lobby:
				shell.lobby.hide() # Settings is the screen that waits; the lobby stays behind it
		if was_lobby:
			host.show()
			_refresh_play()
		elif is_instance_valid(host):
			host.show()
		_refresh_setup_banner()
		if was_lobby:
			_maybe_beta_notice())
	shell.setup_screen = t
	shell.screens.push(t, t.back, true, true) # Esc and B go back a step (skip on the first), read by the assistant; Android back is the same
	host.hide()
	host.get_parent().add_child(t)
	shell.gamepad.focus(t)

# the release notice, once (stored as soon as it shows), over the lobby; "Back up my games" (a build that offers the report zip) opens Settings > About, where Send the report is
func _maybe_beta_notice() -> void:
	if WhatsNew.offer(shell.cfg, shell, shell.core != null): # who updated gets the news once; a newcomer is only marked
		shell.roms_ctl._save_cfg()
	if not BetaNotice.due(shell.cfg, false, shell.core != null):
		return
	BetaNotice.mark(shell.cfg)
	shell.roms_ctl._save_cfg()
	BetaNotice.open(shell, func(): shell.play_ctl._open_settings(SettingsScreen.PAGE_ABOUT, true))

# The name of the selected game for the assistant's ROM step ("" = none in the library yet)
func _setup_rom_name() -> String:
	for r in shell.library.list():
		if r.sha1 == shell.selected_rom:
			return shell.roms_ctl._rom_name(r)
	for h in shell.hacks.list():
		if h.sha1 == shell.selected_rom:
			return h.name
	return ""

# The deferred banner: after a skipped setup the lobby says so, once (stored the first time it shows)
func _refresh_setup_banner() -> void:
	if not is_instance_valid(shell.setup_banner):
		return
	if SetupAssistant.banner_due(shell.cfg) and shell.setup_screen == null:
		SetupAssistant.mark_banner(shell.cfg)
		shell.roms_ctl._save_cfg()
		shell.setup_banner_shown = true
	shell.setup_banner.visible = shell.setup_banner_shown and SetupAssistant.state(shell.cfg) == SetupAssistant.SKIPPED and shell.setup_screen == null

# ---- lobby ---------------------------------------------------------------------------------------------------------

func _show_lobby() -> void:
	CrashLog.note("lobby")
	if shell.updater != null:
		shell.updater.offer.call_deferred() # a new version found while a game ran is offered now, back in the lobby
	shell.backdrop.set_active(true)
	shell.lobby = _lobby_screen()
	shell.add_child(shell.lobby)

# The lobby drawn again (the language changed); what was typed in it is kept
func _rebuild_lobby() -> void:
	var room = shell.room_edit.text
	if is_instance_valid(shell.games_helper):
		shell.games_helper.queue_free()
	shell.lobby.queue_free()
	shell.lobby = _lobby_screen()
	shell.room_edit.text = room
	_room_edited()
	shell.add_child(shell.lobby)
	_refresh_setup_banner()

func _lobby_screen() -> Control:
	var cls = UIScale.size_class(shell.get_viewport_rect().size)
	var pg := UI.page(LobbyLayout.page_max(cls), 8) # lobby_layout.gd gives the page its width and the cards their places, per size class
	var box: VBoxContainer = pg[1]
	box.add_child(LobbyLayout.header(Lang.t("Tetherwalk"), Lang.t("Co-op for two. Bring your own ROM."), UI.button(Lang.t("Settings"), shell.play_ctl._open_settings, "ghost"), _help_button()))

	# the library. List rows in a scroll (it scrolls inside its card when the lobby has two columns), then the one "Add a ROM"
	var game_card := UI.card(Lang.t("ROM library"))
	var g: VBoxContainer = game_card[1]
	shell.roms_scroll = ScrollContainer.new()
	shell.roms_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	shell.roms_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	shell.roms_scroll.follow_focus = true
	UI.touch_scroll(shell.roms_scroll)
	shell.roms_box = VBoxContainer.new()
	shell.roms_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shell.roms_box.add_theme_constant_override("separation", 8)
	shell.roms_scroll.add_child(shell.roms_box)
	g.add_child(shell.roms_scroll)
	var add_rom = UI.button(Lang.t("Add a ROM..."), shell.roms_ctl._browse)
	add_rom.name = "AddRom"
	g.add_child(add_rom)
	var add_patch = UI.button(Lang.t("Add a ROM hack patch..."), shell.roms_ctl._browse_patch, "ghost")
	add_patch.name = "AddPatch"
	g.add_child(add_patch)
	shell.info_label = UI.label("", "DimLabel")
	shell.info_label.hide()
	UI.live(shell.info_label)
	g.add_child(shell.info_label)
	game_card[0].name = "LibraryCard"
	shell.library_card = game_card[0]
	shell.roms_ctl._fill_roms()

	var games_card := UI.card(Lang.t("My games"))
	games_card[0].name = "GamesCard"
	shell.games_card_ctrl = games_card[0]
	shell.games_box = VBoxContainer.new()
	shell.games_box.name = "GamesBox"
	shell.games_box.add_theme_constant_override("separation", 8)
	games_card[1].add_child(shell.games_box)

	var play_card := UI.card(Lang.t("Play"))
	var p: VBoxContainer = play_card[1]
	# no ROM at all: the Play card's empty state is the only "Add a ROM" (the library card is hidden then)
	var no_rom_state = UI.empty_state(Lang.t("Add a ROM to start"), "", Lang.t("Add a ROM..."), shell.roms_ctl._browse)
	p.add_child(no_rom_state)
	shell.play_no_rom = [no_rom_state]
	shell.play_pick = UI.label(Lang.t("Pick a ROM from the library"), "DimLabel")
	p.add_child(shell.play_pick)
	var play_row := VBoxContainer.new() # the two ways to start; the My games list above holds every way back in
	play_row.add_theme_constant_override("separation", 8)
	var new_game = UI.button(Lang.t("New game"), shell.games_ctl._new_game, "primary") # replaces what it opens; _fill_games keeps it primary only while My games is empty
	shell.new_game_btn = new_game
	new_game.name = "NewGame"
	new_game.custom_minimum_size.y = 64.0
	new_game.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	play_row.add_child(new_game)
	var join_code = UI.button(Lang.t("Join with a code"), shell.games_ctl._join_with_code) # replaces what it opens
	join_code.name = "JoinWithCode"
	join_code.custom_minimum_size.y = 64.0
	join_code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	play_row.add_child(join_code)
	var create = UI.button(Lang.t("Create a room"), func(): shell.play_ctl._choose_slot(SlotStore.KIND_TOGETHER, func(): shell.play_ctl._play("")), "") # the game first
	create.name = "CreateRoom"
	p.add_child(create)
	var join := HBoxContainer.new() # the code and Join side by side at every width
	join.add_theme_constant_override("separation", 8)
	shell.room_edit = UI.edit(Lang.t("Room code"))
	UI.speak(shell.room_edit, Lang.t("Room code"))
	shell.room_edit.max_length = InviteLink.MAX_LEN + 1 # room for a pasted invitation (one too long is refused, not cut); a code is cut to 8 by _room_edited
	shell.room_edit.custom_minimum_size.x = 0.0
	shell.room_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shell.room_edit.text_changed.connect(func(_t): _room_edited())
	shell.room_edit.text_submitted.connect(func(_t):
		if Portal.room_ready(shell.room_edit.text):
			shell.play_ctl._join_code(shell.room_edit.text))
	UI.placeholder_or_nothing(shell.room_edit)
	join.add_child(shell.room_edit)
	cover = CodeCover.new()
	cover.secret(shell.room_edit)
	cover.watch(shell.room_edit)
	join.add_child(cover.button())
	shell.join_button = UI.button(Lang.t("Join"), func(): shell.play_ctl._join_code(shell.room_edit.text))
	shell.join_button.disabled = true
	join.add_child(shell.join_button)
	join.add_child(UI.info_button(Lang.t("Join"), Lang.t("or join your partner's room with its code")))
	p.add_child(join)
	shell.link_invite_label = UI.label("", "DimLabel")
	shell.link_invite_label.name = "InviteNote"
	shell.link_invite_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	shell.link_invite_label.hide()
	p.add_child(shell.link_invite_label)
	p.add_child(play_row)
	shell.play_ready = [play_row]
	shell.play_online = [create, join]
	var cc := VBoxContainer.new() # the crash banner: what happened, and two plain ways out
	cc.add_theme_constant_override("separation", 8)
	cc.add_child(UI.label(Lang.t("The app closed unexpectedly last time."), "DimLabel"))
	shell.crash_button = UI.button(Lang.t("See what happened"), func(): shell.play_ctl._open_settings(SettingsScreen.PAGE_ABOUT)) # not the primary: that one is the way into a game
	shell.crash_dismiss = UI.button(Lang.t("Dismiss"), func():
		shell.crash_dismissed = true
		_refresh_crash())
	cc.add_child(shell.crash_button)
	var crash_send = UI.button(Lang.t("Send the report"), func(): shell.play_ctl._open_settings(SettingsScreen.PAGE_ABOUT, true)) # the same one button
	crash_send.name = "crash_send"
	cc.add_child(crash_send)
	cc.add_child(shell.crash_dismiss)
	cc.hide()
	shell.crash_card = cc
	p.add_child(cc)
	var sb := VBoxContainer.new() # after a skipped setup, once: finish it now or leave it
	sb.name = "setup_banner"
	sb.add_theme_constant_override("separation", 8)
	sb.add_child(UI.label(Lang.t("Setup was skipped."), "DimLabel"))
	var sb_now := UI.button(Lang.t("Finish setup"), func():
		shell.setup_banner_shown = false
		_show_setup())
	sb_now.name = "setup_banner_now"
	sb.add_child(sb_now)
	var sb_later := UI.button(Lang.t("Not now"), func():
		shell.setup_banner_shown = false
		_refresh_setup_banner())
	sb_later.name = "setup_banner_later"
	sb.add_child(sb_later)
	sb.hide()
	shell.setup_banner = sb
	p.add_child(sb)

	if shell.cfg_damaged:
		var bad := VBoxContainer.new()
		bad.name = "cfg_damaged_banner"
		bad.add_theme_constant_override("separation", 8)
		bad.add_child(UI.label(Lang.t("Your settings file was damaged, so the default settings are in use. The old one is kept aside. Your saved games are not affected."), "DimLabel"))
		bad.add_child(UI.button(Lang.t("Dismiss"), func():
			shell.cfg_damaged = false
			bad.hide()))
		p.add_child(bad)

	var friends_card := UI.card(Lang.t("Recent partners"))
	shell.friends_card_ctrl = friends_card[0]
	shell.friends_box = VBoxContainer.new()
	friends_card[1].add_child(shell.friends_box)
	shell.play_ctl._fill_friends()

	var cards := LobbyLayout.new()
	shell.lobby_cards = cards
	box.add_child(cards)
	cards.mine = games_card[0]
	cards.setup(game_card[0], play_card[0], friends_card[0], box, cls)
	_refresh_play()
	return pg[0]

# The ROM the lobby plays with exists: the Play card offers the ways to play; without one it offers adding a ROM and nothing that would fail
func _has_rom() -> bool:
	return _missing_of(shell.selected_rom) == ""

# The remembered game: a ROM of the library or a stored hack (its patched hash, hack_library.gd), "" when it is gone
func _stored_selection() -> String:
	var s = shell.library.selected(shell.cfg)
	if s == "":
		var h = str(shell.cfg.get_value(RomLibrary.SECTION, RomLibrary.KEY, ""))
		if shell.hacks.exists(h):
			s = h
	return s

func _missing_of(sha1: String) -> String:
	if sha1 == "":
		return "no_rom"
	if shell.hacks.exists(sha1):
		var st = shell.hacks.status(shell.library, sha1)
		if st.ok:
			return ""
		if st.whole:
			return "no_image"
		if not st.has_base:
			return "no_base"
		return "" if st.has_patch else "no_patch"
	return "" if FileAccess.file_exists(shell.library.rom_path(sha1)) else "no_rom"

func _refresh_crash() -> void:
	if is_instance_valid(shell.crash_card):
		shell.crash_card.visible = CrashLog.unclean() and not shell.crash_dismissed

# The room code field keeps only what a code can hold, and Join waits for one
func _room_edited() -> void:
	if not is_instance_valid(shell.room_edit):
		return
	var raw: String = shell.room_edit.text
	if shell.online_rooms and "://" in raw: # a pasted link, not a code
		shell.room_edit.text = ""
		shell.play_ctl.open_invite(raw)
		return
	var f = Portal.filter_room(raw)
	if f != shell.room_edit.text:
		var at = shell.room_edit.caret_column
		shell.room_edit.text = f
		shell.room_edit.caret_column = mini(at, f.length())
	if is_instance_valid(shell.join_button):
		shell.join_button.disabled = not Portal.room_ready(f)
	if f != str(shell.link_invite.get("room", "")):
		shell.link_invite = {}
	_refresh_invite()

# What the opened invitation brings, above the Join button: the game, the players and, when it is not the usual one, the server
func _refresh_invite() -> void:
	if not is_instance_valid(shell.link_invite_label):
		return
	var inv: Dictionary = shell.link_invite
	shell.link_invite_label.visible = shell.online_rooms and not inv.is_empty()
	if not shell.link_invite_label.visible:
		return
	var game := str(JoinGame.catalog(str(inv.game)).get("name", inv.game))
	var make := func(c: RefCounted) -> String:
		var text := Lang.t("Invitation to room %s for %d players, game: %s. Press Join.") % [c.mask(inv.room), inv.players, game]
		if inv.relay != "":
			text += "\n" + Lang.t("This invitation uses its own server: %s. Join only if you trust who sent it.") % c.mask(str(inv.relay).trim_prefix("tls://"))
		return text
	cover.text(shell.link_invite_label, make)

# a room code on the clipboard is offered in the empty Join field (the player still presses Join)
func _offer_clipboard_code() -> void:
	if not UiPrefs.clipboard_code() or not is_instance_valid(shell.room_edit) or shell.room_edit.text != "" or not shell.room_edit.is_visible_in_tree():
		return
	var raw := DisplayServer.clipboard_get().strip_edges()
	var c := Portal.filter_room(raw)
	if c.length() == raw.length() and Portal.room_ready(c): # the whole clipboard is a code, not a sentence that contains letters
		shell.room_edit.text = c
		_room_edited()

func _refresh_play() -> void:
	_offer_clipboard_code()
	var ready := _has_rom()
	var anything = not shell.library.list().is_empty() or not shell.hacks.list().is_empty() or not shell.roms_ctl.modified.lib.together().is_empty()
	for c in shell.play_ready: # (untyped: after a rebuild the old lobby's controls may be gone)
		if is_instance_valid(c):
			c.visible = ready
	for c in shell.play_online:
		if is_instance_valid(c):
			c.visible = ready and shell.online_rooms
	for c in shell.play_no_rom:
		if is_instance_valid(c):
			c.visible = not ready and not anything
	if is_instance_valid(shell.play_pick):
		shell.play_pick.visible = not ready and anything
	if is_instance_valid(shell.games_card_ctrl):
		shell.games_card_ctrl.visible = anything
		shell.games_ctl._fill_games()
	if is_instance_valid(shell.friends_card_ctrl):
		shell.friends_card_ctrl.visible = shell.online_rooms
	if is_instance_valid(shell.library_card):
		shell.library_card.visible = anything or shell.roms_ctl.modified.any()
		if is_instance_valid(shell.lobby_cards):
			shell.lobby_cards.refresh()
