# SPDX-License-Identifier: GPL-3.0-or-later

# The running game's session flow: leaving and quitting, the speed button, the status line and HUD text, the client's
# events and core log lines, the voice chat wiring, status updates from the relay, and partner invitations.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control, and the state it works on is
# read and written as `shell.<member>`.

extends RefCounted

const CodeCover := preload("res://code_cover.gd")
const SavesScreen := preload("res://saves_screen.gd")
const BetaScope := preload("res://beta_scope.gd")
const CrashLog := preload("res://crash_log.gd")
const JoinGame := preload("res://join_game.gd")
const Lang := preload("res://lang.gd")
const NoticeFilter := preload("res://notice_filter.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const Notices := preload("res://notices.gd")
const PartnerSafety := preload("res://partner_safety.gd")
const Portal := preload("res://portal.gd")
const Settings := preload("res://settings.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const SlotStore := preload("res://slot_store.gd")
const TrioRoom := preload("res://trio_room.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const VoiceBridge := preload("res://voice_bridge.gd")
const VoiceChat := preload("res://voice_chat.gd")
const VoiceHost := preload("res://voice_host.gd")
const VoicePerm := preload("res://voice_perm.gd")
const VoicePrefs := preload("res://voice_prefs.gd")
const VoiceTalk := preload("res://voice_talk.gd")
const TouchPad := preload("res://touch_pad.gd")
const UI := preload("res://ui.gd")

var shell # main.gd: owns this controller and holds the state it works on
var voice_talk: Node = null # the box that says who is talking (voice_talk.gd), while there is a voice node


func _init(main) -> void:
	shell = main


func _join_from_menu(room: String) -> void:
	if not Portal.valid_room(room):
		return
	if shell.solo_quiet: # going to find a partner: the room and the partner boxes show as in any other game
		shell.solo_quiet = false
		shell.core.run_lua("coop.client:unquiet()")
		shell.boxes_ctl._update_partner(false)
	shell.play_ctl._connect(room)
	shell.had_partner = false
	shell.menu.hide()

func _retry_connect() -> void:
	if shell.core != null:
		shell.play_ctl._connect(shell.probe_room)

func _change_address() -> void:
	var local = shell.playing_local
	var was = shell.playing_slot
	if shell.core != null:
		_quit_to_lobby()
	if local:
		shell.slot_pick = was # the Local screen of the game that was running
		shell.play_ctl._open_local()
	else:
		shell.play_ctl._open_settings(SettingsScreen.PAGE_NETWORK)

func _ask_leave() -> void:
	if shell.status.get("partner", false) == true and UiPrefs.confirm_quit(): # [portal] confirm_quit off: it just goes
		Notices.open("D34", shell, {"local": shell.playing_local}, {"leave": _leave_room})
	else:
		_leave_room()

## The code that leads to the room the game is in: the room keeps its own after the host removed somebody (relay.gd remove_seat)
func _code_of(room: String) -> String:
	var relay: Variant = shell.get("relay")
	if relay != null:
		return relay.invite_code(room)
	var friends: Variant = shell.get("friends") # an online room: what the server's "removed" answer said, kept with the partner
	var door: String = friends.door_of(shell.server_text, room) if friends != null and shell.get("playing_local") != true else ""
	return door if door != "" else room

## Takes a guest out of this device's Local game. The pair id of the saved game cannot change and the removed player knows it, so it gets
## a new find word: from now on, today or after the app is started again, discovery leads to the host only by that word (lobby_play.gd
## pair_lookup, lan_beacon.gd answer), which only those who join with the new code learn.
func _remove_player(room: String, seat: int) -> void:
	if shell.relay == null and not shell.playing_local: # an online room: only the mod talks to that relay, and its answer is _on_pair's
		shell.core.run_lua("coop.remove(%d)" % seat)
		shell.menu.hide()
		return
	if shell.relay == null or shell.relay.remove_seat(room, seat).is_empty():
		return
	var pair := str(shell.hosted.get(room, {}).get("pair", ""))
	if pair != "":
		var words: Variant = shell.cfg.get_value("portal", "find_words", {})
		words = words.duplicate() if words is Dictionary else {}
		words[pair] = JoinGame.new_pair()
		shell.cfg.set_value("portal", "find_words", words)
		shell.roms_ctl._save_cfg()
	shell.menu.hide()
	shell.panels_ctl._notice(Lang.t("Removed. Share the new code to invite someone."))

# "Block" on the Room page. A host takes them out (the relay keeps them out of the room) and plays on; a guest leaves their game and
# from now on joins neither that room nor that saved game of theirs (friends.gd block).
func _block_partner(room: String, seat: int, who: String) -> void:
	if seat >= 0:
		var trio: bool = shell.trio_room.active
		_remove_player(room, seat)
		shell.friends.block(who, shell.server_text, [])
		if not trio and not shell.saves_view.has("who"): # in a room of three the others stay, and so does its row
			shell.friends.hide(shell.server_text, room)
		shell.roms_ctl._save_cfg()
		return
	_leave_blocked(who)
	shell.panels_ctl._notice(Lang.t("Blocked. You left their game."))

# This device is a guest in the game of a blocked player: out, and nothing kept leads back
func _leave_blocked(who: String) -> void:
	var room := str(shell.tracked_room)
	var i: int = shell.friends.find(shell.server_text, room)
	var pair: String = shell.pair_of_view(shell.saves_view)
	if shell.saves_view.has("who"): # not known to be the friend whose entry this is: that one stays, and their pair is not blocked
		i = -1
	if pair == "" and i >= 0:
		pair = str(shell.friends.list[i].get("pair", ""))
	shell.friends.block(who, shell.server_text, [room, shell.friends.door_of(shell.server_text, room)], pair)
	if i >= 0:
		shell.friends.forget(i)
	shell.friends.meeting = {}
	shell.roms_ctl._save_cfg()
	_leave_room()

# A guest met a blocked host again by a way the join could not tell (a new code, the same saved game): out again. True when it left.
func _refuse_blocked(room: String) -> bool:
	if shell.playing_local or not shell.online_rooms:
		return false
	var i: int = shell.friends.blocked_pair(shell.pair_of_view(shell.saves_view))
	if i < 0:
		i = shell.friends.blocked_room(shell.server_text, room)
	if i < 0:
		return false
	var was: Dictionary = shell.friends.blocked[i]
	var k: int = shell.friends.find(shell.server_text, room)
	if k >= 0 and ["", str(was.get("pair", ""))].has(str(shell.friends.list[k].get("pair", ""))): # not a friend met in the same room
		shell.friends.forget(k)
	if not was.rooms.has(room): # the block follows the new code, so that typing it again is refused at once
		was.rooms.append(room)
	shell.friends.meeting = {}
	shell.roms_ctl._save_cfg()
	_leave_room()
	PartnerSafety.refused(shell)
	return true

# The server's operator closed the room (docs/protocol.md "room_closed"): the mod leaves, or it would knock again
func _room_closed() -> void:
	var room := str(shell.tracked_room)
	if not shell.playing_local:
		shell.friends.shut_out(shell.server_text, room)
		shell.friends.meeting = {}
		shell.roms_ctl._save_cfg()
	_leave_room()
	UI.choice(Lang.t("This game was closed"), Lang.t("The server's operator closed this room. Your own save stays as it is."), [
		{"text": Lang.t("Quit to menu"), "name": "closed_quit", "on": _quit_to_lobby},
		{"text": Lang.t("OK"), "cancel": true},
	], {"name": "closed_dialog", "owner": shell})

# The other side: the host removed this player. The mod is told to leave (it would try again otherwise) and nothing is retried.
func _removed_by_host() -> void:
	if not shell.playing_local: # an online room: the pair's key and this seat's secret are not used again
		var room := str(shell.status.get("room", ""))
		shell.friends.shut_out(shell.server_text, room if room != "" else str(shell.tracked_room))
		shell.friends.meeting = {}
		shell.roms_ctl._save_cfg()
	shell.core.run_lua("coop.leave()")
	shell.connect_started = 0
	UI.choice(Lang.t("You are no longer in this game"), Lang.t("The host closed this game for you. Your own save stays as it is."), [
		{"text": Lang.t("Quit to menu"), "name": "removed_quit", "on": _quit_to_lobby},
		{"text": Lang.t("OK"), "cancel": true},
	], {"name": "removed_dialog", "owner": shell})

func _ask_quit() -> void:
	if not UiPrefs.confirm_quit():
		_quit_to_lobby()
	elif shell.status.get("partner", false) == true:
		Notices.open("D34", shell, {"menu": true, "local": shell.playing_local}, {"leave": _quit_to_lobby})
	else: # alone nobody else is told, but the game itself is not saved by leaving
		UI.choice(Lang.t("Quit to the menu?"), Lang.t("What you have not saved in the game (START > SAVE) may be lost."), [
			{"text": Lang.t("Quit to menu"), "kind": "danger", "name": "quit_alone", "on": _quit_to_lobby},
			{"text": Lang.t("Stay"), "cancel": true},
		], {"name": "quit_alone_dialog", "owner": shell})

func _leave_room() -> void:
	shell.core.run_lua("coop.leave()")
	shell.connect_started = 0
	shell.menu.hide()

# The extras choices (and whether the OBS view wants the game's snapshot) go to the running client
# the one-tap speed button (touch pad, Tab): x1 -> x2 -> x3 -> x4 -> x8 -> x1. It writes the same fast_forward preference the Extras
# page shows, so both stay in step; the client is told at once.
func _cycle_speed() -> void:
	_choose_speed(Portal.next_speed(int(shell.extras_prefs.value("fast_forward"))))

# The chosen factor changes: saved, told to the client (so the partner's limit follows) and shown
func _choose_speed(factor: int) -> void:
	shell.extras_prefs.values.fast_forward = factor
	shell.extras_prefs.save_to(shell.cfg)
	shell.roms_ctl._save_cfg()
	_send_extras()
	_show_speed(shell.extras_prefs.value("fast_forward"), Portal.fast_factor(shell.extras_prefs.value("fast_forward"), shell.status.get("x"), false))

var _speed_window := {} # Portal.speed_window: how x8 is doing
var _speed_braked_told := false # said once per session

# Every tick: a device that does not keep up with x8 goes back to x4 by itself
func _watch_speed(fast: int, delta: float, ran: int) -> void:
	_speed_window = Portal.speed_window(_speed_window, fast, delta, ran)
	if not _speed_window.slow:
		return
	_choose_speed(4)
	if not _speed_braked_told:
		_speed_braked_told = true
		shell.panels_ctl._notice(Lang.t("This device cannot keep up with x8: back to x4"))

var _speed_held_told := false # said once per session

var speed_hold := false # the hold-to-fast-forward key or button is down (main.gd _process)

# The speed of the held key: x4, or the chosen one when that is faster (holding never slows the game down)
func _held_speed() -> int:
	return maxi(4, int(shell.extras_prefs.value("fast_forward")))

# Held: the client is told that speed, so it works out what the current state and the partner allow; the preference stays as it is
func _set_speed_hold(on: bool) -> void:
	if on != speed_hold:
		speed_hold = on
		_send_extras()

var _speed_ran := false # the chosen speed has run faster than x1 once
var _speed_scene_told := false # said once per session

# The first time the chosen speed drops to x1 by itself (a menu, a shared scene, a pair battle the partner does not speed up: x.ff false), one notice
# says so; with "Speed up shared scenes" on, a scene is one of the things that wait for the partner, not one that never runs faster
func _tell_speed_scene(want: int, covered: bool) -> void:
	var x: Variant = shell.status.get("x")
	if _speed_scene_told or covered or want <= 1 or not x is Dictionary:
		return
	if x.get("ff") == true:
		_speed_ran = true
	elif x.get("ff") == false and _speed_ran:
		_speed_scene_told = true
		shell.panels_ctl._notice(Lang.t("Menus run at normal speed, and so do pair battles and shared scenes unless your partner speeds them up too. Your chosen speed comes back afterwards")
			if shell.extras_prefs.value("fast_scenes")
			else Lang.t("Menus and shared scenes run at normal speed, and so do pair battles unless your partner fast-forwards too. Your chosen speed comes back afterwards"))

# The first time the slower player holds this one back, one notice says why the chosen speed does not run
func _tell_speed_held(want: int, covered: bool) -> void:
	_tell_speed_scene(want, covered)
	if _speed_held_told or not Portal.speed_held(want, shell.status.get("x"), covered):
		return
	_speed_held_told = true
	shell.panels_ctl._notice(Lang.t("Your partner plays slower: you both play at the same speed while you can see each other"))

# The badge and the pad's pill: `want` is the chosen factor, `got` what runs (1 in a shared scene, a battle with the partner, ...)
func _show_speed(want: int, got: int) -> void:
	if shell.pad != null:
		shell.pad.show_speed(want)
	if shell.speed_badge == null:
		return
	shell.speed_badge.visible = want > 1
	if want > 1:
		var t := "x%d" % got
		if shell.speed_badge.text != t:
			shell.speed_badge.text = t
		shell.speed_badge.modulate.a = 1.0 if got == want else 0.55
		var r = shell.screen.get_global_rect()
		shell.speed_badge.reset_size()
		shell.speed_badge.position = Vector2(r.end.x - shell.speed_badge.size.x - 8.0, r.position.y + 6.0)

func _send_extras() -> void:
	if shell.core != null:
		shell.core.run_lua(_extras_call())

# The game reads the route guide while its page is open or the OBS view runs (the OBS card shows what the player revealed). The
# streamer panel alone asks for the snapshot only (it draws no route guide: a phone does not read it for nothing).
func _extras_call() -> String:
	var call: String = shell.extras_prefs.lua_call(shell.obs_ctl.wants_data(), shell.route_guide != null or shell.obs_ctl.is_on(), shell.ach_on)
	return call.replace("ff=%d" % int(shell.extras_prefs.value("fast_forward")), "ff=%d" % _held_speed()) if speed_hold else call

func _quit_to_lobby() -> void:
	CrashLog.note("game", "quit to menu")
	shell.settings.show_unsupported = false
	shell.slot_pick = 0
	shell.playing_slot = 0
	shell.host_cfg_n = -1
	shell.peer_cfg_key = ""
	shell.first_join_run = false
	shell.settings.unbind(shell.cfg) # the run's values stay in its slot; the device's Settings go back to their own view
	shell.roms_ctl._save_cfg()
	shell.obs_ctl.game_left()
	shell.reserve_cmd.left()
	shell.core.unload() # runs the client's shutdown callbacks and flushes the battery save
	shell.core = null
	shell.diary.end()
	shell.play_ctl._release_wifi() # only now: the client's socket was closed while the host could still hear it (else its seat stays taken)
	shell.game_wifi = {}
	shell.game_hotspot = false
	shell.audio_player = null
	shell.game.queue_free()
	shell.game_ctl._sync_keep_on()
	shell.pad = null
	shell.game_settings = null
	shell.game_settings_bg = null
	shell.saves_screen = null
	shell.ach_screen = null
	shell.route_guide = null
	shell.guide_revealed.clear() # the next game may be another ROM (the dictionary itself stays shared with the OBS feed)
	shell.saves_view = {}
	shell.watch_state.take_status({}) # the partner's battle card belongs to the game that ends
	shell.menu_ctl._watch_end = null # its closing count too: a timer left here would keep the next game's result up for good
	shell.panels_ctl._from_menu = ""
	shell.menu_badge = null
	shell.settings_view = {}
	shell.lobby_ctl._show_lobby()

# What the room and the partner are doing, in words.
# in_menu: a silent partner is said at once. cover: the menu page's, so its Show uncovers the room code too; the band has none
func _status_text(in_menu := false, cover: RefCounted = null) -> String:
	if shell.wifi_lost:
		return Lang.t("Waiting for your partner... (joining the host's Wi-Fi again)")
	if shell.hotspot_lost:
		return Lang.t("Waiting for your partner... (opening your Wi-Fi again)")
	if shell.status.get("in_room", false):
		if shell.status.get("host", false):
			return _slow_line(Lang.t("Room %s (you host). Partner: %s") % [_room_shown(cover), Portal.partner_state(shell.status, shell.had_partner, in_menu)])
		return _slow_line(Lang.t("Room %s. Partner: %s") % [_room_shown(cover), Portal.partner_state(shell.status, shell.had_partner, in_menu)])
	# The client says it only while this device is out of its room (lua/test/netretry_test.lua): it is this device's connection,
	# never a partner who takes long over a move. A join that never got in has lost nothing: it says "Connecting..." below
	if shell.status.get("reconnecting", false) and not (shell.connect_started > 0 and shell.tracked_room == ""):
		if shell.playing_local: # the relay is in the host's app: it is gone too when the host closes it, with this device's network whole
			return Lang.t("No connection to your partner's device. Trying again by itself...")
		return Lang.t("This device lost the connection. Reconnecting by itself...")
	if shell.connect_started > 0:
		if Time.get_ticks_msec() - shell.connect_started < shell.CONNECT_PATIENCE_MS:
			return Lang.t("Connecting...")
		if shell.playing_local: # the Room page has no code field then: the way on is the lobby
			return Lang.t("Could not enter the room. Quit to the menu and join again.")
		return Lang.t("Could not enter a room: check the code and the server.")
	if shell.playing_local:
		return Lang.t("Not in a room. To play together again, quit to the menu and choose Continue.")
	return Lang.t("Not in a room.")

## The Menu's line: the status line, with a silent partner said at once and the delay when it is known. "" when there is no
## connection to report (playing alone); a Local game that is out of its room still says how to play together again.
func _menu_status_text(cover: RefCounted = null) -> String:
	var st: Dictionary = shell.status
	if not (shell.playing_local or st.get("in_room", false) or st.get("reconnecting", false) or shell.connect_started > 0 or shell.wifi_lost or shell.hotspot_lost):
		return ""
	var line := _status_text(true, cover)
	var delay: String = "" if shell.wifi_lost or shell.hotspot_lost else shell.link_quality.delay_text(st)
	return line if delay == "" else "%s - %s" % [line, delay]

func _slow_line(line: String) -> String:
	return "%s - %s" % [line, Lang.t("Slow connection")] if shell.link_quality.slow else line

func _room_shown(cover: RefCounted) -> String:
	var room := _code_of(str(shell.status.room))
	return CodeCover.plain(room) if cover == null else cover.mask(room)

# The status band's text: the status line, without the room code when the player left it out (overlay_prefs.gd band_room). The menu always
# shows the whole line.
func _band_text() -> String:
	if not shell.overlay_prefs.value("band_room") and shell.status.get("in_room", false) and not shell.wifi_lost and not shell.hotspot_lost:
		return _slow_line(Lang.t("Partner: %s") % Portal.partner_state(shell.status, shell.had_partner, shell.menu.visible))
	return _status_text(shell.menu.visible) # with the Menu open the band says what the Menu says

func _refresh_hud() -> void:
	if not is_instance_valid(shell.hud) or not is_instance_valid(shell.menu): # a network signal after the game screen went
		return
	shell.hud.text = _band_text()
	if shell.menu.visible:
		shell.menu_ctl._fill_menu()

var met_again := false # tried already: a relay without "meet" refuses the code again at once, and that second refusal is told

## The server no longer has the room this game was playing in (it was away for long, or came back without its rooms): both players go back
## with the key they share, as "Play again" does, and the server makes the room again for the first one. False when there is no such partner.
func _meet_again(room: String) -> bool:
	var with_partner: bool = shell.had_partner or shell.friends.meeting.get("room", "") == room # or made again a moment ago, the partner still on the way
	if met_again or shell.core == null or shell.playing_local or not with_partner or room != shell.tracked_room:
		return false
	var i: int = shell.friends.find(shell.server_text, room)
	if i < 0 or shell.friends.meet_request(i, 0).is_empty():
		return false
	met_again = true
	CrashLog.note("game", "the server has no such room any more: back by the pair key")
	shell.friends.meeting = {"server": shell.server_text, "room": room}
	shell.play_ctl._connect(room)
	return true

# an event the client reported (portal.gd parse_event, notices.gd from_event): a dialog with the way on, or a one-line notice
func _on_event(ev: Dictionary) -> void:
	var code := str(ev.get("code", ""))
	if code == "vs" or code == "bx" or code == "br": # the pick's own events close the card (the status line's `pick` opens it)
		var pe := ev.duplicate()
		pe["t"] = code
		shell.menu_ctl.pick_event(pe)
		return
	if code == "achievement" and not UiPrefs.achievement_toasts():
		return # [achievements] toasts off: the unlock is recorded all the same, only the notice is left out
	if code == "server_refused" and str(ev.get("reason", "")) == "removed":
		_removed_by_host()
		return
	if code == "server_refused" and str(ev.get("reason", "")) == "room_closed":
		_room_closed()
		return
	if code == "no_room" and _meet_again(str(ev.get("room", ""))):
		return
	var m := Notices.from_event(ev)
	if m.has("note"):
		shell.panels_ctl._notice(str(m.note))
		return
	if not m.has("id"):
		return
	var p: Dictionary = m.p
	var h := {}
	match str(m.id):
		"D14":
			h = {"retype": _retype_code.bind(str(p.get("room", ""))), "create": _create_room}
		"D15":
			h = {"create": _create_room}
		"D16":
			h = {"retry": _retry_connect, "local": _go_local}
		"D17", "D54":
			p["local"] = shell.playing_local
			p["report"] = shell.core != null
			h = {"quit": _quit_to_lobby, "report": shell.panels_ctl._report_problem}
		"D18":
			h = {"retry": _repeat_save.bind(int(p.get("slot", 0)))}
		"D19":
			h = {"retry": _repeat_load.bind(str(p.get("save", ""))), "saves": shell.panels_ctl._open_saves}
		"D20", "D21":
			h = {"saves": shell.panels_ctl._open_saves}
		"D22":
			if shell.panels_ctl._game_box():
				return # the client asks it in the game's own yes/no box (Coop:_cp_ask); the menu keeps Accept and Reject
			p["who"] = Lang.t("Your partner")
			h = {"load": shell.panels_ctl._answer_save.bind(true)}
		"D57":
			h = {"yes": shell.panels_ctl._answer_who.bind(true), "no": shell.panels_ctl._refuse_who}
	p["interrupts"] = shell.core != null # nobody pressed anything to get here
	Notices.open(str(m.id), shell, p, h)

func _create_room() -> void:
	_join_from_menu("")

func _retype_code(room: String) -> void:
	if shell.core != null:
		_quit_to_lobby()
	shell.room_edit.text = room
	shell.lobby_ctl._room_edited()
	shell.room_edit.grab_focus()
	shell.room_edit.caret_column = room.length()

func _go_local() -> void:
	var was = shell.playing_slot
	if shell.core != null:
		_quit_to_lobby()
	shell.slot_pick = was # the Local screen of the game that was running
	shell.play_ctl._open_local()

func _repeat_save(slot: int) -> void:
	if shell.core != null and slot > 0:
		shell.core.run_lua("coop.cp_save(%d)" % slot)

func _repeat_load(id: String) -> void:
	if shell.core != null and id != "":
		shell.core.run_lua("coop.cp_load(%s)" % Portal.to_lua(id))

# the voice chat node follows the room: made when an online room is joined (off, nothing sent), dropped in a Local game or without a room.
# its line to the relay is the Lua client's (voice_bridge.gd); it joins only when the player turned voice on in the settings
# (VoicePrefs, permission granted) and leaves when they turn it off. A refusal or a blocked network is remembered in `voice_failed` (the room
# page then offers the outside apps) and the chat is not asked for again until the player flips the switch.
func _voice_status(st: Dictionary) -> void:
	var want = VoicePerm.available() and VoiceHost.wanted(st.get("in_room", false) == true, shell.playing_local, _voice_remote(str(st.get("room", ""))))
	if want and shell.voice == null:
		shell.voice = VoiceChat.new()
		shell.voice.host = str(Portal.parse_server(shell.server_text).get("host", ""))
		shell.voice.bus_prefix = "Voice%d" % (shell.seat + 1) # one process may hold several seats (the shell): each its own buses
		shell.voice.use_microphone = shell.voice_mic and shell.seat == 0
		shell.voice.capture_output = shell.voice_capture
		shell.voice.send_line = VoiceBridge.sender(func(): return shell.core)
		shell.voice.udp_blocked.connect(func(): _voice_fail("blocked"))
		shell.voice.released.connect(func(why: String):
			if why != "off" and why != "left" and why != "failed":
				_voice_fail(why))
		shell.add_child(shell.voice)
		VoiceBridge.install(shell.core)
		shell.voice_failed = ""
	elif not want and shell.voice != null:
		_voice_let_go() # the next room starts with nobody pressing Talk
		shell.voice.queue_free()
		shell.voice = null
	_voice_talk_sync()
	_voice_sync()

# Push to talk is let go: nothing is sent until the player presses the key or the Talk button again
func _voice_let_go() -> void:
	shell.voice_key = false
	shell.voice_ptt = false
	if shell.voice != null:
		shell.voice.ptt_down = false

func _voice_fail(why: String) -> void:
	shell.voice_failed = why
	if shell.voice != null and shell.voice.state != VoiceChat.State.OFF:
		shell.voice.leave("failed")
	if shell.menu_page == "room" and shell.menu != null and shell.menu.visible:
		shell.menu_ctl._fill_menu()

# A Local game whose players are on different devices (Wi-Fi or hotspot): this device joined a host elsewhere, or this is the host and its
# relay holds a seat that dials from another device. Two windows on one computer are never "remote" (voice stays off there).
func _voice_remote(room: String) -> bool:
	if not shell.playing_local or not BetaScope.voice_lan_offered():
		return false
	var h = str(Portal.parse_server(shell.server_text).get("host", ""))
	if h != "" and h != "localhost" and not h.begins_with("127.") and h != "::1" and not IP.get_local_addresses().has(h):
		return true # a joiner: its host is another device
	return shell.relay != null and shell.relay.has_remote_seat(room)

# The player's choices applied to the node (every status line, and when a setting changes)
func _voice_sync() -> void:
	var on := VoicePrefs.is_on()
	if on != shell._voice_pref_was:
		shell._voice_pref_was = on
		shell.voice_failed = "" # flipping the switch is a fresh start
	if shell.voice == null:
		return
	if is_instance_valid(voice_talk):
		voice_talk.set_on(VoicePrefs.value("show_talking"))
	shell.voice.local_game = shell.playing_local and not _voice_remote(shell.tracked_room)
	shell.voice.open_mic = VoicePrefs.open_mic()
	if not on:
		_voice_let_go()
	shell.voice.ptt_down = shell.voice_ptt
	for sn in 3:
		shell.voice.set_volume(sn, VoicePrefs.volume(sn))
	if on and VoicePerm.granted() and shell.voice_failed == "" and shell.voice.state == VoiceChat.State.OFF:
		VoiceBridge.install(shell.core)
		shell.voice.join()
	elif not on and shell.voice.state != VoiceChat.State.OFF:
		shell.voice.leave("off")

# The box that says who is talking (voice_talk.gd): there with the voice node, over the game and under the menu and the keys
func _voice_talk_sync() -> void:
	if shell.voice == null:
		if is_instance_valid(voice_talk):
			voice_talk.queue_free()
		voice_talk = null
		return
	if is_instance_valid(voice_talk):
		voice_talk.voice = shell.voice
		return
	if not is_instance_valid(shell.game) or not is_instance_valid(shell.menu):
		return
	voice_talk = VoiceTalk.new()
	voice_talk.voice = shell.voice
	voice_talk.name_of = _voice_name
	voice_talk.keys = _voice_talk_keys
	voice_talk.others = _voice_talk_others
	voice_talk.area = func(): return shell.screen.get_global_rect()
	voice_talk.set_on(VoicePrefs.value("show_talking"))
	shell.game.add_child(voice_talk)
	shell.game.move_child(voice_talk, shell.menu.get_index())
	for box: Control in [shell.notice, shell.invite_box, shell.partner_hint, shell.extras_box]:
		box.visibility_changed.connect(voice_talk.replace, CONNECT_DEFERRED)
	shell.screen.item_rect_changed.connect(voice_talk.replace, CONNECT_DEFERRED)
	if shell.pad != null:
		shell.pad.laid_out.connect(voice_talk.replace, CONNECT_DEFERRED)

func _voice_talk_keys() -> Array:
	var out := []
	if shell.pad != null:
		for c: Control in shell.pad.controls.values():
			if c.is_visible_in_tree():
				out.append(c.get_global_rect().grow(VoiceTalk.GROW))
	return out

# The menu handle and the request count are along the top; the status band and the boxes over the game are where the player put them
func _voice_talk_others() -> Array:
	var out := []
	for c: Variant in [shell.hud, shell.menu_badge, shell.notice, shell.invite_box, shell.partner_hint, shell.extras_box]:
		if is_instance_valid(c) and c.is_visible_in_tree():
			out.append(c.get_global_rect())
	if shell.pad != null:
		var safe: Rect2 = shell.pad.safe_rect()
		out.append(Rect2(safe.get_center().x - TouchPad.HANDLE.x / 2.0, safe.position.y, TouchPad.HANDLE.x, TouchPad.HANDLE.y))
	return out

## The name of the player in a seat of the room: a trio room's own, the slot's partner in a room of two, else "Player N"
func _voice_name(seat: int) -> String:
	var n := ""
	if shell.trio_room.active:
		n = SlotStore.clean_name(str(shell.trio_room.seats[seat].name))
	elif shell.playing_slot > 0 and shell.settings.sha1 != "":
		n = SlotStore.clean_name(str(shell.roms_ctl._slot_store().get_slot(shell.settings.sha1, shell.playing_slot, shell.cfg).get("partner", "")))
	return n if n != "" else Lang.t("Player %d") % (seat + 1)

## The seats of the other players who are in the room now
func _voice_others() -> Array:
	var own: int = shell.voice.seat if shell.voice != null and shell.voice.seat >= 0 else -1
	if shell.trio_room.active:
		own = own if own >= 0 else shell.trio_room.you
		return range(TrioRoom.SEATS).filter(func(s: int): return s != own and shell.trio_room.seats[s].state == TrioRoom.HERE)
	if shell.status.get("partner", false) != true:
		return []
	own = own if own >= 0 else (0 if shell.status.get("host", false) else 1)
	return [1 if own == 0 else 0]

# Gives a settings screen what the Voice section needs
func _voice_wire(s: SettingsScreen) -> void:
	s.voice_offered = VoicePerm.available() and ((shell.online_rooms and not shell.playing_local) or (shell.playing_local and _voice_remote(shell.tracked_room)))
	s.voice_level = func():
		return shell.voice.input_level_db if shell.voice != null and shell.voice.state == VoiceChat.State.ON else null
	s.voice_changed.connect(_voice_sync)

func _on_status(st: Dictionary) -> void:
	var test: Variant = st.get("selftest") # a modified game only; kept when it changes (start() empties the status)
	if test is String and test != shell.status.get("selftest") and shell.roms_ctl.modified.lib.note_selftest(shell.selected_rom, test):
		shell.roms_ctl._fill_roms() # its row says it
	shell.status = st
	if shell.watch_state.take_status(st):
		shell.menu_ctl._watch_changed()
	shell.trio_room.take_status(st)
	if st.get("in_room", false) == true and shell.trio_room.remember(shell.cfg, str(st.get("room", "")), st.get("host")):
		shell.roms_ctl._save_cfg()
	shell.reserve_cmd.set_you(shell.trio_room.you)
	for i in TrioRoom.SEATS:
		shell.reserve_cmd.set_name(i, shell.trio_room.seats[i].name)
	shell.reserve_cmd.take_status(st)
	if st.has("pick") or shell.trio_pick.is_active():
		shell.trio_pick.take_status(st)
		shell.menu_ctl._pick_changed()
	NoticeFilter.remember_room(str(st.get("room", ""))) # a notice never prints the room code (notice_filter.gd)
	shell.obs_ctl.on_status(st)
	if shell.battle_link != null:
		var bsrv = Portal.parse_server(shell.server_text)
		shell.battle_link.set_server(bsrv) # before any local bridge: the partner's screen travels slower when the server is away
		if not bsrv.has("error"):
			bsrv = shell.play_ctl.dial(bsrv)
		shell.battle_link.on_status(st, str(bsrv.get("host", "")), int(bsrv.get("port", 0)))
		var b = st.get("battle")
		var watched: int = int(b.get("watch", -1)) if b is Dictionary and b.get("watch") != null else -1
		shell.battle_link.pic.set_who(shell.trio_room.name_of(watched) if shell.trio_room.active else "")
	shell.menu_ctl._cmd_changed()
	if shell.battle_link != null and shell.reserve_cmd.can_answer():
		shell.battle_link.pic.show() # the status line hides the picture of a seat that is not watching; the open card needs it
	var sv: Variant = st.get("settings", {})
	shell.settings_view = sv if sv is Dictionary else {}
	if shell.settings_view.get("guest") == true:
		shell.panels_ctl._push_preset() # the host's rules arrive by status, after the game started
	var sav: Variant = st.get("saves")
	shell.saves_view = sav if sav is Dictionary else {}
	shell.roms_ctl._keep_run_badge(st)
	var refused_run: bool = shell.settings_view.get("peer_cfg") is Dictionary # the partner's game is another run; nothing goes into the slot then
	if shell.settings.sha1 != "" and not shell.settings.repaired and not refused_run: # a migrated run that already started takes its randomizer and hack mode from its save
		var run_report := Settings.run_report_of(st)
		if not run_report.is_empty():
			shell.settings.repair_from_run(run_report, shell.cfg)
	if not refused_run:
		_take_host_cfg()
	_peer_cfg_notice()
	if shell.saves_view.get("pb") is int or shell.saves_view.get("pb") is float:
		shell.partner_build = int(shell.saves_view["pb"])
	if st.get("partner", true) != true and shell.saves_view.has("req"): # whoever asked has left: there is nobody to answer
		shell.saves_view = shell.saves_view.duplicate()
		shell.saves_view.erase("req")
	if shell.saves_screen != null:
		shell.saves_screen.refresh(shell.saves_view)
	var rq: Variant = shell.saves_view.get("req")
	var rkey := (str(rq.get("id", "")) + "|" + str(rq.get("label", ""))) if rq is Dictionary else ""
	if rkey != "" and rkey != shell.last_req_key:
		_on_event({"code": "load_asked", "label": SavesScreen.source_text(rq.get("label"))})
	elif rkey == "": # the request is gone (the partner left, or it was answered elsewhere): so is its question
		for d in ChoiceDialog.pending():
			if str(d.opts.get("name", "")) == "D22":
				d.dismiss()
	shell.last_req_key = rkey
	var wq: Variant = shell.saves_view.get("who")
	var wkey := "%s|%s|%s|%s|%s" % [wq.get("p", ""), wq.get("seat", ""), wq.get("risk", false), wq.get("back", false), wq.get("q", "")] if wq is Dictionary else ""
	if wkey != shell.last_who_key:
		for d in ChoiceDialog.pending():
			if ["D57", "D58"].has(str(d.opts.get("name", ""))):
				d.dismiss()
		if wkey != "":
			ask_who(wq)
	shell.last_who_key = wkey
	if shell.route_guide != null:
		shell.route_guide.refresh(st)
	var ref: Variant = shell.settings_view.get("refused", {})
	if ref is Dictionary and ref.has("n") and int(ref.n) != shell.last_refused_n: # e.g. "together" while the stories differ
		# every refusal since the last one undone here (the client's log), not only the last: a profile sends its locked
		# rules in one frame, and each one the partner must accept first was left showing (and saved) as if it were in force
		var back: Array = []
		var log: Variant = ref.get("log")
		if log is Array:
			back = log.filter(func(r): return r is Dictionary and int(r.get("n", 0)) > shell.last_refused_n)
		if back.is_empty():
			back = [ref]
		for r: Dictionary in back:
			if r.get("v") != null:
				shell.settings.set_value(str(r.k), r.v, Time.get_datetime_string_from_system(false, true))
		shell.last_refused_n = int(ref.n)
		shell.roms_ctl._save_cfg()
		if shell.game_settings != null and shell.game_settings.profile_grey.is_valid():
			shell.game_settings.profile_grey.call() # the card's "In force" line follows what was put back
		var said = Notices.refused_text(str(ref.get("code", "")), shell.settings.title(str(ref.k)))
		shell.panels_ctl._notice(said if said != "" else str(ref.get("why", ""))) # a client that sends no code still gets its own sentence
	if not shell.settings_view.is_empty() and shell.settings.note_screen_for(shell.settings_view.get("screen_for")):
		shell.roms_ctl._save_cfg()
	if shell.menu_badge != null:
		shell.menu_ctl._update_badge()
	if shell.game_settings != null:
		shell.game_settings.refresh(shell.settings_view)
	var ans: Variant = shell.settings_view.get("answer", {})
	if ans is Dictionary and ans.has("n") and int(ans.n) != shell.last_answer_n: # the host answered a request of this player
		shell.last_answer_n = int(ans.n)
		shell.panels_ctl._notice((Lang.t("The host accepted: %s (%s)") if ans.get("ok", false) else Lang.t("The host rejected: %s (%s)")) % [shell.settings.title(str(ans.k)), shell.settings.value_text(str(ans.k), ans.v)])
	shell.boxes_ctl._extras_status(st)
	if shell.solo_ctl.note_status(st, shell.playing_slot) and shell.settings.sha1 != "": # the starter is chosen and a battle is over: the guest may play this game alone
		shell.roms_ctl._slot_store().update(shell.settings.sha1, shell.playing_slot, {"alone_ok": true}, shell.cfg)
		shell.games_ctl._fill_games()
	_voice_status(st)
	shell.panels_ctl._ach_status(st)
	if st.get("in_room", false):
		shell.connect_started = 0
		met_again = false
		var room := str(st.room)
		if room != shell.tracked_room:
			shell.tracked_room = room
			shell.had_partner = false
		if st.get("partner", false) and st.get("host", false) != true and _refuse_blocked(room):
			pass
		elif st.get("partner", false):
			shell.solo_quiet = false # somebody joined this room after all: the partner boxes show
			if not shell.had_partner:
				var rec: Dictionary = shell.roms_ctl._slot_store().get_slot(shell.settings.sha1, shell.playing_slot, shell.cfg) if shell.playing_local and shell.playing_slot > 0 and shell.settings.sha1 != "" else {}
				var known: String = shell.pair_of_view(shell.saves_view) # "" before the first joint save: the save file was told the pair when it joined
				shell.friends.remember(shell.server_text, room, Time.get_datetime_string_from_system(false, true), shell.playing_local,
					known if known != "" else str(rec.get("pair", "")), str(rec.get("partner", "")))
				shell.roms_ctl._save_cfg()
				_note_guest(room)
			_settle_friend(room)
			shell.had_partner = true
			shell.diary.partner_seen()
			if shell.friends.set_pair(shell.server_text, room, shell.pair_of_view(shell.saves_view), shell.playing_local): # the slot picker selects this game next time
				shell.roms_ctl._save_cfg()
			var pr = shell.pair_of_view(shell.saves_view)
			if shell.saves_view.get("nw") == true: # somebody else than this game's partner: the slot goes on being the friend's
				pr = ""
			if pr != "" and pr != shell.noted_pair and shell.playing_slot > 0 and shell.settings.sha1 != "": # the slot record keeps it for Continue
				shell.noted_pair = pr
				JoinGame.note_pair(shell.roms_ctl._slot_store(), shell.cfg, shell.settings.sha1, shell.playing_slot, pr)
			if pr != "" and shell.relay != null and shell.relay.has_room(room): # the live room answers the guest's Continue by this pair
				JoinGame.adopt_pair(shell.hosted, room, pr)
		else:
			shell.friends.nobody()
	_refresh_hud()

# Whose saves the two play is known: the friend's entry stays theirs, whoever is here now (friends.gd settled)
func _settle_friend(room: String) -> void:
	var v: Dictionary = shell.saves_view
	var pair := str(v.get("p", ""))
	if v.get("together") == true and pair != "" and shell.friends.settled(shell.server_text, room, pair, v.get("nw") == true, shell.playing_local):
		shell.roms_ctl._save_cfg()

func ask_who(who: Dictionary) -> void:
	_on_event({"code": "who_asked", "who": who_name(who), "risk": who.get("risk", false), "back": who.get("back", false)})

# The name "Is this <name>?" asks about, cleaned as every name that is shown ("" = none)
func who_name(who: Dictionary) -> String:
	return NoticeFilter.name_for(str(who.get("name", "")))

# the first partner joined the room this device holds: its slot records who (the guest told its name when it looked for the game)
func _note_guest(room: String) -> void:
	if shell.relay == null or not shell.relay.has_room(room) or shell.playing_slot <= 0 or shell.settings.sha1 == "":
		return
	JoinGame.note_guest(shell.roms_ctl._slot_store(), shell.cfg, shell.settings.sha1, shell.playing_slot, shell.relay.guest_name(room))
	shell.games_ctl._fill_games()

# a guest's game slot takes the host's rules every time the guest takes a new "ru" (host_cfg.n moves), so the
# slot keeps playing as the pair's game; an empty slot (fresh) gets the host's whole configuration that way
func _take_host_cfg() -> void:
	var hc: Variant = shell.settings_view.get("host_cfg")
	var shared: Variant = shell.settings_view.get("shared")
	if shell.settings.sha1 == "" or not (hc is Dictionary) or not (shared is Dictionary) or int(hc.get("n", 0)) == shell.host_cfg_n:
		return
	shell.host_cfg_n = int(hc.get("n", 0))
	if not shell.settings.take_shared(shared).is_empty():
		shell.roms_ctl._save_cfg()

func _peer_cfg_notice() -> void:
	var pc: Variant = shell.settings_view.get("peer_cfg")
	var key = JoinGame.peer_notice_key(shell.first_join_run, pc)
	if key == shell.peer_cfg_key:
		return
	shell.peer_cfg_key = key
	if key != "":
		Notices.open("D50", shell, {"details": "mine %s, theirs %s" % [pc.get("mine", ""), pc.get("theirs", "")]}, {"games": _choose_other_game})

func _choose_other_game() -> void:
	var local = shell.playing_local
	var room = shell.tracked_room
	var srv = shell.server_text
	if shell.core != null:
		_quit_to_lobby()
	if local:
		shell.play_ctl._choose_slot(SlotStore.KIND_TOGETHER, shell.play_ctl._open_local)
	elif room != "":
		shell.play_ctl._choose_slot(SlotStore.KIND_TOGETHER, func(): shell.play_ctl._play(room, srv))
	else:
		shell.play_ctl._choose_slot(SlotStore.KIND_TOGETHER, func(): shell.play_ctl._play(""))

# One console line of the client: Portal.route_line says what it is, and ONLY a "notice" or an "error" can open the bubble (through
# _panel_notice, whose text NoticeFilter.clean checks once more). Everything else is printed to the log file and shown nowhere.
func _on_core_line(raw: String) -> void:
	shell._as_seat()
	if raw.contains(Portal.PAIR_PREFIX.strip_edges()): # it carries secrets: taken here, never logged
		_on_pair(raw)
		return
	if raw.contains(VoiceBridge.LINE_PREFIX): # a voice message the relay sent (voice_bridge.gd)
		var vm := VoiceBridge.parse(raw)
		if str(vm.get("t", "")) == "error":
			_voice_fail(str(vm.get("code", "no_voice")))
		elif shell.voice != null:
			shell.voice.on_line(vm)
		return
	if raw.begins_with("SMK-"): # a smoke action's own Lua line (smoke.gd)
		shell._smoke_line = raw
	var r = Portal.route_line(raw, shell._lines)
	match str(r.kind):
		"status":
			_on_status(r.status)
		"event":
			_on_event(r.event)
		"perf":
			shell.perf.rtt = int(r.rtt)
			var was_ms: int = shell.link_quality.ms
			if shell.link_quality.add(int(r.rtt)):
				_refresh_hud()
				if shell.link_quality.slow and not shell.link_quality.told: # said once a game; the status line keeps saying it
					shell.link_quality.told = true
					shell.panels_ctl._notice(Lang.t("Slow connection: your partner may move a little late."))
			elif shell.link_quality.ms != was_ms and is_instance_valid(shell.menu) and shell.menu.visible:
				shell.menu_ctl._refresh_line() # the open Menu shows the delay
		"chunk":
			pass # a piece of a longer line (the spoiler log, a long status line): taken by route_line; no print, no notice
		"debug":
			_log_game_line(str(r.text)) # debug detail: the log only, never a notice
		"notice":
			_log_game_line(str(r.text)) # the client's notice (a string-table text) also goes to the log (crash_log.gd shows it)
			shell.panels_ctl._panel_notice(str(r.text)) # the client already offered it to the game's box (Coop:notify) when the player wants that
		"error":
			_log_game_line(str(r.text))
			shell.panels_ctl._panel_notice(NoticeFilter.friendly_error(Time.get_ticks_msec())) # one short sentence, once a minute; the details stay in the log
		_:
			_log_game_line(str(r.text)) # any other line: the log file only

# The pair key of an online room of two (docs/protocol.md "Pair key and meet"), from the client's two events:
# "pair_seat" {room, seat, vk, peer} after each "joined", "pair_key" {room, k} when the relay hands out a new key.
func _on_pair(raw: String) -> void:
	var j := JSON.new()
	if not raw.begins_with(Portal.PAIR_PREFIX) or j.parse(raw.substr(Portal.PAIR_PREFIX.length())) != OK or not j.data is Dictionary:
		return
	var ev: Dictionary = j.data
	var room := str(ev.get("room", ""))
	if shell.playing_local or room == "":
		return
	var friends: RefCounted = shell.friends
	var server: String = shell.server_text
	if ev.get("code") == "removed": # the server's answer to _remove_player
		var door := str(ev.get("invite", ""))
		if not friends.door_ok(door):
			return
		if friends.find(server, room) < 0:
			friends.remember(server, room, Time.get_datetime_string_from_system(false, true))
		friends.removed_from(server, room, door)
		NoticeFilter.remember_room(door) # nor is this code ever shown in a notice
		shell.roms_ctl._save_cfg()
		shell.panels_ctl._notice(Lang.t("Removed. Share the new code to invite someone."))
		if shell.core != null:
			shell.core.run_lua("coop.portal_status()") # the screen, the stream view and the cover read the new code
		return
	if ev.get("code") == "pair_same":
		friends.same_key(server, room)
		return
	if ev.get("code") == "pair_key":
		var key := str(ev.get("k", ""))
		if friends.find(server, room) < 0:
			friends.remember(server, room, Time.get_datetime_string_from_system(false, true))
		if friends.new_key(server, room, key, shell.saves_view.is_empty()): # no shared saves in this game: nothing will settle it
			shell.roms_ctl._save_cfg()
		if shell.core != null:
			shell.core.run_lua("coop.client:pair_have(%s)" % Portal.to_lua(friends.have_of(server, room)))
		return
	var meeting: Dictionary = friends.meeting
	var met: bool = not meeting.is_empty() and meeting.server == server
	if met:
		friends.move(server, meeting.room, room)
		friends.meeting = {"server": server, "room": room}
	var seat: Variant = ev.get("seat")
	friends.nobody()
	friends.set_seat(server, room, int(seat) if seat is float else -1, str(ev.get("vk", "")))
	if friends.find(server, room) >= 0:
		shell.roms_ctl._save_cfg()
		if met and ev.get("peer") != true:
			var who := NoticeFilter.name_for(str(friends.list[friends.find(server, room)].name)) # "_" or a name like "Ann.gd" would cost the sentence
			shell.panels_ctl._game_notice(Lang.t("Waiting for %s. You will be together when they press Play again.") % (who if who != "" else Lang.t("your partner")))

# The one place the client's lines reach the log (crash_log.gd shows it): debug detail, notices and errors are logged
# here and never shown as a notice by themselves; the caller decides what the player sees.
func _log_game_line(text: String) -> void:
	print("[game] " + text)

# The animated "..." at the bottom-right of the game's text box (GBA pixel 226,148 of 240x160) while the client says `waiting`.
# Drawn over the game, never written into its text.
func _update_wait_dots() -> void:
	var on: bool = shell.status.get("waiting", false) == true
	shell.wait_dots.visible = on
	if not on:
		return
	shell.wait_dots.text = ".".repeat(1 + (Time.get_ticks_msec() / 300) % 3).rpad(3)
	var pic = shell.boxes_ctl._picture_rect()
	shell.wait_dots.position = pic.position + Vector2(226, 148) * (pic.size.x / 240.0) - shell.wait_dots.size

# ---- the story invitation and the partner indicator ------------------------------------------

# The partner's invitation waiting for an answer (the status line's `invite`, not yet answered with Go), else {}
func _invite_asked() -> Dictionary:
	var i: Variant = shell.status.get("invite")
	return i if i is Dictionary and i.get("out") == false and i.get("go") != true else {}

func _invite_text(i: Dictionary) -> String:
	var own: String = NoticeFilter.clean(str(i.get("text"))) if i.get("text") is String else "" # the client's own wording, never raw
	if own != "":
		return own
	var zone := str(i.get("zone", ""))
	var who: String = i.get("who", Lang.t("Your partner"))
	var text := Lang.t("%s has reached a story moment. Walk over there?") % who
	if zone != "":
		text = Lang.t("%s has reached a story moment (%s). Walk over there?") % [who, zone]
	return NoticeFilter.clean(text) # a partner name or zone that is no sentence leaves the box empty, not raw

# Go turns this player's indicator on (the client's invite mode); Later clears the invitation on both sides
func _answer_invite(go: bool) -> void:
	shell.core.run_lua("coop.client:invite_answer(%s)" % ("true" if go else "false"))
	var i: Variant = shell.status.get("invite")
	if i is Dictionary:
		if go:
			i["go"] = true
		else:
			shell.status.erase("invite")
	shell.menu_ctl._fill_menu()
	shell.boxes_ctl._update_partner(shell.menu.visible or shell.game_settings != null or shell.saves_screen != null or shell.ach_screen != null or shell.route_guide != null)
