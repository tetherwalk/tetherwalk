# SPDX-License-Identifier: GPL-3.0-or-later

# The in-game menu: its room, requests and voice pages, the menu button, badge and placement, the layout editor, and
# the pick, watch, reserve-command and trio cards it hosts.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control, and the state it works on is
# read and written as `shell.<member>`.

extends RefCounted

const CodeCover := preload("res://code_cover.gd")
const SavesScreen := preload("res://saves_screen.gd")
const CommandCard := preload("res://command_card.gd")
const ExtrasPrefs := preload("res://extras_prefs.gd")
const Gamepad := preload("res://gamepad.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const StuckPage := preload("res://screens/stuck_page.gd")
const Lang := preload("res://lang.gd")
const VideoPrefs := preload("res://video_prefs.gd")
const LayoutEditor := preload("res://touch_layout_editor.gd")
const Notices := preload("res://notices.gd")
const PhoneControl := preload("res://phone_control.gd")
const Seats := preload("res://seats.gd")
const PartnerSafety := preload("res://partner_safety.gd")
const PickCard := preload("res://pick_card.gd")
const Portal := preload("res://portal.gd")
const QR := preload("res://qr.gd")
const ReserveCmd := preload("res://reserve_cmd.gd")
const RouteGuideData := preload("res://route_guide_data.gd")
const SafeFrame := preload("res://safe_frame.gd")
const TrioCard := preload("res://trio_card.gd")
const TrioRoom := preload("res://trio_room.gd")
const UI := preload("res://ui.gd")
const UIScale := preload("res://ui_scale.gd")
const VoiceChat := preload("res://voice_chat.gd")
const VoiceFallback := preload("res://voice_fallback.gd")
const VoicePerm := preload("res://voice_perm.gd")
const VoicePrefs := preload("res://voice_prefs.gd")
const VoiceTalk := preload("res://voice_talk.gd")
const WatchPanel := preload("res://watch_panel.gd")
const InviteLink := preload("res://invite_link.gd")
const WatchState := preload("res://watch_state.gd")
const TouchPad := preload("res://touch_pad.gd")

var shell # main.gd: owns this controller and holds the state it works on
var cover := CodeCover.new() # the menu's codes: Show holds through its rebuilds, not once the page or the menu is left
var line_label: Label # the connection line of the open page; null when the page has none


var _watch_took := Rect2() # what the watch card takes of the screen
var _watch_end: SceneTreeTimer = null # the running count before the card of an ended battle closes


func _init(main) -> void:
	shell = main


func _open_layout_editor() -> void:
	shell.layout_editor = LayoutEditor.new()
	shell.layout_editor.setup(shell.touch_prefs, shell.cfg, shell.config_path)
	shell.layout_editor.closed.connect(func():
		shell.layout_editor.queue_free()
		shell.layout_editor = null
		if shell.pad != null:
			shell.pad.apply())
	shell.add_child(shell.layout_editor)

func _toggle_menu() -> void:
	if shell.ach_screen != null: # first: it opens over the Saves screen and over the settings
		shell.panels_ctl._close_achievements()
		shell.panels_ctl._back_to_menu()
	elif shell.game_settings != null: # Esc or Back inside the settings: back to the game
		shell.panels_ctl._close_game_settings()
		shell.panels_ctl._back_to_menu()
	elif shell.saves_screen != null:
		shell.panels_ctl._close_saves()
		shell.panels_ctl._back_to_menu()
	elif shell.route_guide != null:
		shell.panels_ctl._close_guide()
		shell.panels_ctl._back_to_menu()
	elif shell.menu.visible:
		if shell.menu_page != "menu": # Esc or Back inside the room's sheet: back to the menu
			_open_menu_page()
		else:
			shell.menu.hide()
	else:
		shell.menu_page = "menu"
		if shell.notice.visible and shell.notice_until < 0: # a notice that stays until tapped: the menu is another way to put it away
			shell.panels_ctl._dismiss_notice()
		_fill_menu()
		shell.menu.show()
		shell.gamepad.focus(shell.menu_box)

# The delay changed: only the text of the line. Building the page again would swallow a tap in progress.
func _refresh_line() -> void:
	if is_instance_valid(line_label):
		CodeCover.rewrite(line_label, _line_text(cover))


# The menu in sections, top to bottom: the Resume bar; the partner's requests as one notification row with a count badge (it opens
# its own sheet, menu_page "requests": never a card and a dialog at once); the room's status; a grid of tiles (Room, Saves, Achievements,
# Route guide, Settings, the Convenience entries; one column on a phone upright, two elsewhere); the exit, a red ghost, last.
func _fill_menu() -> void:
	line_label = null
	var kept = Gamepad.focus_key(shell.menu_box) # the list is rebuilt on every status line: a controller must not lose its place
	for c in shell.menu_box.get_children():
		shell.menu_box.remove_child(c)
		c.queue_free()
	shell.menu_grid = null
	if shell.menu_page == "requests" and _requests_count() == 0:
		shell.menu_page = "menu" # all answered: back to the Menu
	if shell.menu_page == "room":
		_fill_room_page()
	elif shell.menu_page == "requests":
		_fill_requests_page()
	elif shell.menu_page == "stuck":
		StuckPage.fill(self)
	else:
		_fill_main_page()
	_place_menu()
	if shell.menu.visible:
		shell.gamepad.focus(shell.menu_box, kept)

# How many requests wait for this player: the story invitation, the shared-setting requests and the host's save request
func _requests_count() -> int:
	var sq: Variant = shell.saves_view.get("req")
	var save_asked: bool = sq is Dictionary and shell.status.get("host", false) == true # the host decides: the guest asks to load a joint checkpoint
	return _requests().size() + (0 if shell.flow_ctl._invite_asked().is_empty() else 1) + (1 if save_asked else 0) + (1 if shell.saves_view.get("who") is Dictionary else 0)

func _fill_main_page() -> void:
	shell.menu_box.add_child(UI.button(Lang.t("Resume"), func(): shell.menu.hide(), "primary")) # no key hint in a label: the controller legend shows it
	var n := _requests_count()
	if n > 0:
		var row := UI.list_row(Lang.t("Requests from your partner"), "", _open_requests_page, UI.badge(str(n), "warning"))
		row.name = "requests_row"
		shell.menu_box.add_child(row)
	if shell.flow_ctl._menu_status_text() != "": # playing alone: there is no connection to report
		_add_status_line("DimLabel")
	shell.menu_grid = GridContainer.new()
	shell.menu_grid.columns = 2
	shell.menu_grid.add_theme_constant_override("h_separation", 8)
	shell.menu_grid.add_theme_constant_override("v_separation", 8)
	shell.menu_box.add_child(shell.menu_grid)
	_tile(Lang.t("Room"), func():
		shell.menu_page = "room"
		cover.reset()
		_fill_menu())
	_tile(StuckPage.title(shell), _open_stuck_page).name = "stuck_tile"
	if not shell.saves_view.is_empty():
		_tile(Lang.t("Saves"), shell.panels_ctl._open_saves)
	_tile(Lang.t("Achievements"), shell.panels_ctl._open_achievements)
	_tile(Lang.t(RouteGuideData.LABELS.menu), shell.panels_ctl._open_guide)
	_tile(Lang.t("Settings"), shell.panels_ctl._open_game_settings)
	_tile(Lang.t("Save a picture"), func():
		shell.menu.hide() # the notice that says where it went is under the sheet
		shell.save_picture())
	if VideoPrefs.clip_seconds() > 0:
		_tile(Lang.t("Save a clip"), func():
			shell.menu.hide()
			shell.save_clip())
	if shell.watch_state.active: # WB: with a controller the small card has no key of its own
		_tile(Lang.t("Stop watching"), func():
			shell.menu.hide()
			_watch_close())
	if shell.watch_state.watched_by != "": # the sign's button, for a controller
		_tile(Lang.t("Stop showing my screen"), func():
			shell.menu.hide()
			_screen_stop())
	var leash: Variant = shell.status.get("leash") # the leash stretched for a while, a warp to the partner's tile
	if leash is Dictionary and leash.get("far", false) == true:
		_tile(Lang.t("Go to my partner"), func():
			shell.menu.hide()
			shell.core.run_lua("coop.go_partner()"))
	var conv: Dictionary = shell.settings.for_client().options.get("convenience", {}) # the Menu entries of Settings > Convenience
	if conv.get("heal", false) == true:
		_tile(Lang.t("Heal the party"), func(): _convenience("heal"))
	if conv.get("pc", false) == true:
		_tile(Lang.t("Pokémon PC"), func(): _convenience("pc"))
		_tile(Lang.t("Item PC"), func(): _convenience("items"))
	var muted: bool = shell.sound_prefs.value("mute")
	if SoundPrefs.on_phone(): # no window there: the mute silences the whole app (game, alerts and voice)
		_tile(Lang.t("Unmute the sound") if muted else Lang.t("Mute the sound"), _toggle_mute)
	else:
		_tile(Lang.t("Unmute this window") if muted else Lang.t("Mute this window"), _toggle_mute)
	_tile(Lang.t("Hide performance") if shell.show_perf else Lang.t("Show performance"), shell.panels_ctl._toggle_perf)
	shell.menu_box.add_child(shell.roms_ctl._button(Lang.t("Quit to menu"), shell.flow_ctl._ask_quit, "danger_ghost"))

func _open_requests_page() -> void:
	shell.menu_page = "requests"
	_fill_menu()

func _open_stuck_page() -> void:
	shell.menu_page = "stuck"
	_fill_menu()

# Back from a sheet of its own: the focus is on what opened it again (for a keyboard or a pad in use)
func _open_menu_page() -> void:
	var from: String = shell.menu_page
	shell.menu_page = "menu"
	cover.reset()
	_fill_menu()
	if not (shell._by_keys or shell.gamepad.in_use):
		return
	var room := Lang.t("Room")
	for b in shell.menu_box.find_children("*", "Button", true, false):
		if (from == "requests" and b.name == "requests_row") or (from == "room" and b.text == room) or (from == "stuck" and b.name == "stuck_tile"):
			b.grab_focus()

# One tile of the Menu's grid: a plain button (the checks and a controller find it by its text)
func _tile(text: String, on_press: Callable) -> Button:
	var b = shell.roms_ctl._button(text, on_press)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shell.menu_grid.add_child(b)
	return b

func _line_text(c: RefCounted) -> String:
	var line: String = shell.flow_ctl._menu_status_text(c)
	return line if line != "" else shell.flow_ctl._status_text(true, c)

# The status line, with Show beside it when it names a room
func _add_status_line(variation: String) -> void:
	cover.watch(shell.menu)
	line_label = UI.label("", variation)
	cover.text(line_label, _line_text)
	shell.menu_box.add_child(line_label)
	if CodeCover.on() and shell.status.get("in_room", false) and shell.menu_page != "room":
		shell.menu_box.add_child(cover.button()) # no node at all with the switch off: the menu reads as before

# The requests' own sheet (menu_page "requests"): what the card held, with a way back
func _fill_requests_page() -> void:
	shell.menu_box.add_child(shell.roms_ctl._button(Lang.t("Back"), _open_menu_page, "ghost"))
	shell.menu_box.add_child(UI.label(Lang.t("Requests from your partner (%d)") % _requests_count(), "HeadingLabel"))
	add_answers()

# The questions waiting for this player, each with its two answers (the Requests page and "We are stuck")
func add_answers() -> void:
	var iv = shell.flow_ctl._invite_asked()
	var reqs := _requests()
	var sq: Variant = shell.saves_view.get("req")
	var save_asked: bool = sq is Dictionary and shell.status.get("host", false) == true
	var box = shell.menu_box
	if not iv.is_empty(): # the story invitation, for a keyboard or a controller (the overlay's buttons take no focus)
		box.add_child(UI.label(shell.flow_ctl._invite_text(iv)))
		var row := HBoxContainer.new()
		row.add_child(shell.roms_ctl._button(Lang.t("Go"), func(): shell.flow_ctl._answer_invite(true), "primary"))
		row.add_child(shell.roms_ctl._button(Lang.t("Later"), func(): shell.flow_ctl._answer_invite(false)))
		box.add_child(row)
	var who: Variant = shell.saves_view.get("who")
	if who is Dictionary:
		var back: bool = who.get("back", false) == true
		box.add_child(UI.label(Notices.who_title(shell.flow_ctl.who_name(who), back)))
		box.add_child(UI.label(Notices.who_body(who.get("risk", false) == true, back), "DimLabel"))
		var row := HBoxContainer.new()
		row.name = "WhoRow"
		row.add_child(shell.roms_ctl._button(Notices.who_answers(back)[0], func(): shell.panels_ctl._answer_who(true), "primary"))
		row.add_child(shell.roms_ctl._button(Notices.who_answers(back)[1], shell.panels_ctl._refuse_who))
		box.add_child(row)
	for q in reqs: # the host decides the shared settings (docs/settings.md)
		var items: Variant = q.get("items")
		if items is Array and items.size() > 1: # a profile: one request that lists the rules (NIGHT-avisos)
			box.add_child(UI.label(shell.settings.request_batch_text(items, shell.settings_view.get("shared", {}))))
		else:
			box.add_child(UI.label(shell.settings.request_text(str(q.k), shell.settings_view.get("shared", {}).get(q.k), q.v)))
		var row := HBoxContainer.new()
		row.add_child(shell.roms_ctl._button(Lang.t("Accept"), func(): _answer_request(q, true), "primary"))
		row.add_child(shell.roms_ctl._button(Lang.t("Reject"), func(): _answer_request(q, false)))
		box.add_child(row)
	if save_asked:
		var what: String = SavesScreen.source_text(sq.get("label"))
		box.add_child(UI.label(Lang.t("Your partner asks to load %s") % what))
		box.add_child(UI.label(Lang.t("If you load %s, both games, yours too, go back to that point. What you did after it is undone.") % what, "DimLabel"))
		var row := HBoxContainer.new()
		row.add_child(shell.roms_ctl._button(Lang.t("Accept"), func(): shell.panels_ctl._answer_save(true), "primary"))
		row.add_child(shell.roms_ctl._button(Lang.t("Reject"), func(): shell.panels_ctl._answer_save(false)))
		box.add_child(row)

# The Menu's quick mute (the same setting as Settings > Picture and sound): saved for this window, the Menu is drawn again with the new label
func _toggle_mute() -> void:
	shell.sound_prefs.toggle_mute()
	shell.sound_prefs.save_to(shell.cfg)
	Portal.save_cfg(shell.cfg, shell.config_path)
	_fill_menu()

# A Menu entry of Settings > Convenience: the client heals the party or opens the PC once the player is free in the overworld
func _convenience(what: String) -> void:
	shell.menu.hide()
	shell.core.run_lua("coop.client:convenience_act(%s)" % Portal.to_lua(what))

# "Go on without <name>". The signal is the contract; the reserve flow hands the dropped reserve's Pokemon to the beaten fighter behind it.
func _trio_go_on(seat: int) -> void:
	shell.trio_go_on_asked.emit(seat)
	if shell.core != null:
		shell.core.run_lua("coop.reserve_go_on(%s)" % Portal.to_lua(seat)) # the beaten fighter takes command

# the split play switch. The state is the card's until the engine reads it; the signal says it changed.
# one pick message (docs/protocol.md bq bj bl bg bx br, plus `vs`) folded into the card; the pick flow calls it for each one that arrives on echo
func pick_event(ev: Dictionary) -> void:
	shell.trio_pick.apply(ev)
	_pick_changed()

func _pick_changed() -> void:
	shell.trio_pick.set_you(shell.trio_room.you)
	for i in TrioRoom.SEATS:
		shell.trio_pick.set_name(i, shell.trio_room.seats[i].name)
	if shell.pick_overlay == null or not is_instance_valid(shell.pick_overlay):
		return
	var kept = Gamepad.focus_key(shell.pick_overlay)
	for c in shell.pick_overlay.get_children():
		shell.pick_overlay.remove_child(c)
		c.queue_free()
	shell.pick_overlay.visible = shell.trio_pick.is_active()
	if not shell.trio_pick.is_active():
		return
	var h = PickCard.hints(str(shell.gamepad.values.get("layout", "position")), shell.gamepad.active_family())
	shell.pick_overlay.add_child(PickCard.build(shell.trio_pick, h, _pick_join, _pick_leave))
	if shell.trio_pick.can_join():
		shell.gamepad.focus(shell.pick_overlay, kept if kept != "" else "pick_join") # a player who can join has the accept button on it; a queued one on nothing, so a second X never leaves
	var msg = shell.trio_pick.bg_message()
	if not msg.is_empty():
		shell.trio_pick.bg_sent = true
		shell.trio_pick_ready.emit(msg)
	var off = shell.trio_pick.handoff()
	if not off.is_empty():
		shell.trio_pick_revealed.emit(off)

# WB: the watch card, rebuilt when what it shows changed or the room it has did (_watch_relayout)
func _watch_changed() -> void:
	if shell.watch_overlay == null or not is_instance_valid(shell.watch_overlay):
		return
	for c in shell.watch_overlay.get_children():
		shell.watch_overlay.remove_child(c)
		c.queue_free()
	shell.watch_overlay.visible = shell.watch_state.active
	_watch_took = Rect2()
	if shell.watch_state.active:
		var room := _watch_room()
		if shell.share_sign.rect.has_area(): # the sign that this game is being seen stays where it is
			room.blocks.append(shell.share_sign.rect)
		_watch_took = WatchPanel.place(shell.watch_overlay, shell.watch_state, room, _watch_close, _watch_toggle)
	if shell.pad != null:
		shell.pad.card_rect = _watch_took # a tap on the card is not a tap on the picture
	_watch_timer()

func _watch_relayout() -> void:
	if is_instance_valid(shell.share_sign) and (shell.watch_state.active or shell.share_sign.visible):
		shell._as_seat()
		shell.share_sign.relayout()
		_watch_changed()

# the sign's room: also clear of the small watch card
func _sign_room() -> Dictionary:
	var room := _watch_room()
	if _watch_took.has_area() and not shell.watch_state.full:
		room.blocks.append(_watch_took)
	return room

func _sign_moved(r: Rect2) -> void:
	if shell.pad != null:
		shell.pad.sign_rect = r

# One frame of the sign. `covered`: a panel is over the game. A phone that plays this seat shows the game without the sign, a list or a file
# window of the system is drawn over every layer, and a minimized window shows nothing: no picture leaves then either.
func _share_tick(now: int, covered: bool) -> void:
	var who: String = shell.watch_state.watched_by
	if not is_instance_valid(shell.share_sign) or (who == "" and not shell.share_sign.visible):
		return
	var away: bool = shell.get_window().mode == Window.MODE_MINIMIZED and DisplayServer.get_name() != "headless" # with no display every window says so
	var hidden: bool = covered or shell.layout_editor != null or shell.overlay_editor != null or shell.help_screen != null \
			or not shell.screens.top().is_empty() or away \
			or shell.get_viewport().get_embedded_subwindows().any(func(w: Window): return w.visible)
	if not hidden and is_instance_valid(PhoneControl.instance):
		var phone: Variant = PhoneControl.instance.servers.get(Seats.cur())
		hidden = phone != null and phone.connected()
	shell.share_sign.tick(now, who, hidden, shell.battle_link.last_sent_ms, shell.battle_link.refused())

# the picture, the safe frame, and what the card must not cover (the touch controls) or had better not (lines and boxes)
func _watch_room() -> Dictionary:
	var blocks: Array = []
	var soft: Array = []
	var origin: Vector2 = shell.watch_overlay.global_position
	if shell.pad != null and shell.pad.visible:
		for c: Control in shell.pad.controls.values():
			if c.visible:
				blocks.append(Rect2(c.global_position - origin, c.size).grow(TouchPad.GROW))
		if shell.pad.prefs.value("menu_handle") != "never":
			var safe: Rect2 = shell.pad.safe_rect()
			blocks.append(Rect2(Vector2(safe.get_center().x - TouchPad.HANDLE.x / 2.0, safe.position.y), TouchPad.HANDLE))
	for c: Control in [shell.hud, shell.notice, shell.invite_box, shell.partner_hint, shell.extras_box, shell.menu_badge]:
		if c != null and is_instance_valid(c) and c.visible and c.size.x > 0.0 and c.size.y > 0.0 and not (c is Label and c.text == ""):
			soft.append(Rect2(c.global_position - origin, c.size))
	return {"view": shell.watch_overlay.size, "safe": shell.game_ctl._safe(), "picture": Rect2(shell.screen.position, shell.screen.size),
		"blocks": blocks, "soft": soft}

func _watch_toggle() -> void:
	shell.watch_state.full = not shell.watch_state.full
	_watch_changed.call_deferred() # the card that was tapped is still handling the tap

# at the end the result stays a few seconds, then the card closes by itself
func _watch_timer() -> void:
	if not (shell.watch_state.active and shell.watch_state.state == WatchState.ENDED):
		_watch_end = null
		return
	if _watch_end != null:
		return
	var t: SceneTreeTimer = shell.get_tree().create_timer(WatchPanel.result_seconds)
	_watch_end = t
	t.timeout.connect(func():
		if _watch_end == t:
			shell._as_seat()
			_watch_close())

# "Stop": nothing more leaves from this moment; the script is told, so the partner is told too
func _screen_stop() -> void:
	if shell.core != null:
		shell.core.run_lua("coop.screen_stop()")
	if shell.battle_link != null:
		shell.battle_link.stop_screen()
	shell.watch_state.stop_sharing()
	if is_instance_valid(shell.share_sign):
		shell.share_sign.dismiss()

func _watch_close() -> void:
	if shell.core != null:
		shell.core.run_lua("coop.watch_stop()")
	shell.watch_state.take_status({}) # gone at once; the next status confirms it
	_watch_changed()

# the reserve's command card, rebuilt into the battle picture's command slot only when its state moved (a rebuild on every status
# tick would take the pad's focus away). The reserve also sees the battle picture there. The two others get the "is choosing" line.
func _cmd_changed(force := false) -> void:
	if not force and shell._cmd_rev == shell.reserve_cmd.rev:
		return
	shell._cmd_rev = shell.reserve_cmd.rev
	var line = shell.reserve_cmd.notice()
	if shell.cmd_notice != null and is_instance_valid(shell.cmd_notice):
		shell.cmd_notice.text = line
		shell.cmd_notice.visible = line != ""
	if shell.battle_link == null or not is_instance_valid(shell.battle_link.pic):
		return
	var slot: Control = shell.battle_link.pic.command_slot
	var kept := Gamepad.focus_key(slot)
	for c in slot.get_children():
		slot.remove_child(c)
		c.queue_free()
	if not shell.reserve_cmd.open or shell.reserve_cmd.answered:
		shell.battle_link.pic.set_command_height(0.0)
		return
	var h := {"move": _cmd_move, "target": _cmd_target, "switch": _cmd_switch, "back": _cmd_back, "bag": _cmd_bag, "item": _cmd_item, "item_mon": _cmd_item_mon}
	var card = CommandCard.build(shell.reserve_cmd, h)
	var scroll := ScrollContainer.new()
	scroll.name = "cmd_scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.add_child(card)
	UI.touch_scroll(scroll)
	slot.add_child(scroll)
	shell.battle_link.pic.set_command_height(card.get_combined_minimum_size().y)
	shell.battle_link.pic.show() # the status line hides the picture for a seat that is not watching; the card needs it
	var want := kept
	if want == "" or slot.find_child(want, true, false) == null:
		want = _cmd_bag_focus() if shell.reserve_cmd.stage in [ReserveCmd.STAGE_ITEMS, ReserveCmd.STAGE_ITEM_MON] else "cmd_target_%d" % int(shell.reserve_cmd.targets()[0].b) if shell.reserve_cmd.stage == ReserveCmd.STAGE_TARGET else ("cmd_move_%d" % int(shell.reserve_cmd.moves().filter(func(m): return m.ok)[0].m) if not shell.reserve_cmd.moves().filter(func(m): return m.ok).is_empty() else "cmd_switch_%d" % int(shell.reserve_cmd.bench()[0].slot) if not shell.reserve_cmd.bench().is_empty() else "")
	shell.gamepad.focus(slot, want)

func _cmd_answer(c: Dictionary) -> void:
	if not c.is_empty() and shell.core != null:
		shell.core.run_lua("coop.reserve_choose(%s)" % Portal.to_lua(c)) # Lua sends `bk {s, q, to, c}`
	_cmd_changed()

func _cmd_move(slot: int) -> void:
	_cmd_answer(shell.reserve_cmd.choose_move(slot))

func _cmd_target(b: int) -> void:
	_cmd_answer(shell.reserve_cmd.choose_target(b))

func _cmd_switch(p: int) -> void:
	_cmd_answer(shell.reserve_cmd.choose_switch(p))

func _cmd_bag_focus() -> String:
	if shell.reserve_cmd.stage == ReserveCmd.STAGE_ITEMS and not shell.reserve_cmd.bag().is_empty():
		return "cmd_item_%d" % int(shell.reserve_cmd.bag()[0].i)
	if shell.reserve_cmd.stage == ReserveCmd.STAGE_ITEM_MON and not shell.reserve_cmd.item_targets().is_empty():
		return "cmd_item_mon_%d" % int(shell.reserve_cmd.item_targets()[0].slot)
	return "cmd_back"

func _cmd_bag() -> void:
	shell.reserve_cmd.open_bag()
	_cmd_changed()

func _cmd_item(id: int) -> void:
	shell.reserve_cmd.choose_item(id)
	_cmd_changed()

func _cmd_item_mon(p: int) -> void:
	_cmd_answer(shell.reserve_cmd.choose_item_mon(p))

func _cmd_back() -> void:
	shell.reserve_cmd.back()
	_cmd_changed()

func _pick_join() -> void:
	if shell.trio_pick.can_join():
		shell.trio_pick_join_asked.emit()
		shell.core.run_lua("coop.pick_join()") # the Lua side sends `bj`

func _pick_leave() -> void:
	if shell.trio_pick.can_leave():
		shell.trio_pick_leave_asked.emit()
		shell.core.run_lua("coop.pick_leave()") # the Lua side sends `bl`

func _trio_split(on: bool) -> void:
	shell.trio_room.split = on
	shell.trio_split_changed.emit(on)
	if shell.core == null:
		return
	if shell.settings_view.get("guest", false) == true:
		shell.panels_ctl._ask_host("free_mode", on) # a guest asks the host: the shared rule is the host's
		return
	shell.settings.set_value("free_mode", on, Time.get_datetime_string_from_system()) # split play is the shared rule free_mode (off by default)
	shell.roms_ctl._save_cfg()
	shell.panels_ctl._apply_change("free_mode", on)

# The invitation to this online room: copy the link, share it (Android), or let the partner scan it (invite_link.gd)
func _fill_invite() -> void:
	if not shell.online_rooms or shell.playing_local:
		return
	var link := InviteLink.make({"room": shell.flow_ctl._code_of(str(shell.status.room)), "relay": shell.server_text, "game": shell.play_ctl._game_identity(shell.selected_rom),
		"players": 3 if shell.trio_room.active or shell.room_seats == 3 else 2, "own": shell.games_ctl._own_language()})
	if link == "":
		return
	var copy := _copy_button(Lang.t("Copy invite link"), link)
	copy.name = "CopyInvite"
	shell.menu_box.add_child(copy)
	if UI.share_plugin() != null: # a phone: straight to a chat app
		var share := UI.shares(shell.roms_ctl._button(Lang.t("Share invite"), func(): pass), func(): return link)
		share.name = "ShareInvite"
		shell.menu_box.add_child(share)
	var qr := TextureRect.new()
	qr.name = "InviteQr"
	qr.texture = ImageTexture.create_from_image(QR.image(link, 3))
	qr.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	shell.menu_box.add_child(qr)
	cover.qr(qr)
	shell.menu_box.add_child(UI.label(Lang.t("Your partner can scan this or open the link."), "DimLabel"))

const SIGNAL_EVERY_MS := 1000
var _signal_ms := -SIGNAL_EVERY_MS

# Quick signal n (1-based, ExtrasPrefs.SIGNALS), from the Room page's buttons or a bound key or button: only with a partner and
# the option on, at most one a second. The game client says it was sent (or why not).
func send_signal(n: int) -> void:
	if shell.core == null or shell.status.get("partner", false) != true or not shell.extras_prefs.value("signals"):
		return
	if Time.get_ticks_msec() - _signal_ms < SIGNAL_EVERY_MS:
		return
	_signal_ms = Time.get_ticks_msec()
	shell.core.run_lua("coop.signal(%d)" % n)

# The host can take a player out and keep them out (docs/protocol.md "Removing a player"): a Local game through its own relay
# (relay.gd remove_seat), an online room through the mod's connection. One button per guest seat somebody holds.
func _fill_remove() -> void:
	var online: bool = not shell.playing_local and shell.online_rooms # block and report: a partner over the internet may be a stranger
	var room := str(shell.status.room)
	if shell.status.get("host", false) != true:
		if online and (shell.status.get("partner", false) == true or shell.had_partner):
			_fill_safety(room, -1)
		return
	for seat: int in _guest_seats(room):
		var who := _seat_name(seat)
		var b: Button = shell.roms_ctl._button(Lang.t("Remove %s from the game") % who, _ask_remove.bind(room, seat, who))
		b.name = "Remove%d" % seat
		shell.menu_box.add_child(b)
		if online:
			_fill_safety(room, seat)

# "Block %s" and "Report this player": a host blocks the guest of that seat, a guest (seat -1) blocks the host and leaves
func _fill_safety(room: String, seat: int) -> void:
	var i: int = shell.friends.find(shell.server_text, room)
	var who: String = str(shell.friends.list[i].name) if i >= 0 and not shell.trio_room.active else (_seat_name(seat) if seat >= 0 else str(shell.boxes_ctl._partner_name()))
	var host := seat >= 0
	var block: Button = shell.roms_ctl._button(Lang.t("Block %s") % who, func():
		PartnerSafety.ask_block(shell, who, host, shell.flow_ctl._block_partner.bind(room, seat, who)))
	block.name = "Block%d" % maxi(seat, 0)
	shell.menu_box.add_child(block)
	var report: Button = shell.roms_ctl._button(Lang.t("Report this player"), func(): PartnerSafety.report(shell))
	report.name = "Report%d" % maxi(seat, 0)
	shell.menu_box.add_child(report)

func _guest_seats(room: String) -> Array:
	var relay: Variant = shell.get("relay")
	if relay != null:
		return relay.guest_seats(room)
	if shell.playing_local or not shell.online_rooms:
		return []
	if shell.trio_room.active:
		return [1, 2].filter(func(s: int) -> bool: return str(shell.trio_room.seats[s].state) != TrioRoom.EMPTY)
	return [1] if shell.status.get("partner", false) == true else []

func _seat_name(seat: int) -> String:
	if not shell.trio_room.active:
		return shell.boxes_ctl._partner_name()
	var n := str(shell.trio_room.seats[seat].name)
	return n if n != "" else Lang.t("Player %d") % (seat + 1)

func _ask_remove(room: String, seat: int, who: String) -> void:
	UI.choice(Lang.t("Remove %s?") % who, Lang.t("They leave the game and cannot come back with the old code. Your saves stay as they are. To invite someone again, share the new code."), [
		{"text": Lang.t("Remove"), "kind": "danger", "name": "remove_player", "on": shell.flow_ctl._remove_player.bind(room, seat)},
		{"text": Lang.t("Cancel"), "cancel": true},
	], {"name": "remove_player_dialog", "owner": shell})

# The room's own sheet: its status and code, joining or creating another room, the quick signals and the pair statistics
func _fill_room_page() -> void:
	shell.menu_box.add_child(shell.roms_ctl._button(Lang.t("Back"), _open_menu_page))
	shell.menu_box.add_child(UI.label(Lang.t("Room"), "HeadingLabel"))
	_add_status_line("")
	if shell.trio_room.active: # a trio room: its card of three players (a duo room keeps the partner line above and nothing more)
		shell.menu_box.add_child(TrioCard.build(shell.trio_room, _trio_go_on, _trio_split))
	if shell.status.get("in_room", false):
		var code = UI.label("", "CodeLabel")
		var room: String = shell.flow_ctl._code_of(str(shell.status.room))
		cover.text(code, func(c: RefCounted) -> String: return c.mask(room))
		code.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		shell.menu_box.add_child(code)
		shell.menu_box.add_child(cover.button())
		shell.menu_box.add_child(UI.label(Lang.t("Share this code with your partner."), "DimLabel"))
		var copy_code := _copy_button(Lang.t("Copy code"), room)
		copy_code.name = "CopyCode" # its text changes: the focus is kept by this name
		shell.menu_box.add_child(copy_code)
		_fill_invite()
		_fill_remove()
		shell.menu_box.add_child(shell.roms_ctl._button(Lang.t("Leave room"), shell.flow_ctl._ask_leave))
		if VoicePerm.available(): # a build that cannot record shows nothing about voice
			_fill_voice_room()
	if not shell.local_info.is_empty(): # this device hosts a Local game: how the other one joins
		var local = UI.label("", "DimLabel")
		var info: Dictionary = shell.local_info
		cover.text(local, func(c: RefCounted) -> String:
			if info.ssid != "":
				return Lang.t("Local game: server %s, Wi-Fi %s, password %s") % [c.mask(info.server), c.mask(info.ssid), c.mask(info.password)]
			return Lang.t("Local game: server %s") % c.mask(info.server))
		if shell.local_info.ssid != "":
			var qr := TextureRect.new()
			qr.texture = ImageTexture.create_from_image(QR.image(QR.wifi_text(shell.local_info.ssid, shell.local_info.password), 3))
			qr.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
			shell.menu_box.add_child(qr)
			cover.qr(qr)
		shell.menu_box.add_child(local)
		if not shell.status.get("in_room", false):
			shell.menu_box.add_child(cover.button())
		if shell.local_info.ssid != "":
			shell.menu_box.add_child(UI.label(Lang.t("The QR code above only joins the Wi-Fi."), "DimLabel"))
	elif shell.online_rooms: # the online room entry is hidden in this alpha (BetaScope.ONLINE_ROOMS_OFFERED)
		var join := HBoxContainer.new()
		var edit := UI.edit(Lang.t("Room code"))
		UI.speak(edit, Lang.t("Room code"))
		edit.max_length = 8
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		join.add_child(edit)
		join.add_child(shell.roms_ctl._button(Lang.t("Join"), func(): shell.flow_ctl._join_from_menu(edit.text)))
		shell.menu_box.add_child(join)
		cover.secret(edit)
		if not shell.status.get("in_room", false):
			shell.menu_box.add_child(cover.button())
		shell.menu_box.add_child(shell.roms_ctl._button(Lang.t("Create a room"), func(): shell.flow_ctl._join_from_menu("")))
	if shell.status.get("partner", false) == true and shell.extras_prefs.value("signals"): # quick signals
		shell.menu_box.add_child(UI.label(Lang.t("Quick signals"), "HeadingLabel"))
		shell.menu_box.add_child(UI.label(Lang.t("Your partner sees them only with Quick signals on in their Settings."), "DimLabel"))
		var sigs := HFlowContainer.new()
		for si in ExtrasPrefs.SIGNALS.size():
			sigs.add_child(shell.roms_ctl._button(Lang.t(ExtrasPrefs.SIGNALS[si]), func():
				send_signal(si + 1)
				shell.menu.hide()))
		shell.menu_box.add_child(sigs)
	if shell.extras_prefs.value("stats") and shell.status.get("in_room", false): # the pair statistics (the client keeps them next to the checkpoints)
		shell.menu_box.add_child(UI.label(Lang.t("Together"), "HeadingLabel"))
		var x: Variant = shell.status.get("x")
		for line in ExtrasPrefs.stat_lines(x.get("st") if x is Dictionary else null, _stats_partner()):
			shell.menu_box.add_child(UI.label(line, "DimLabel"))

# Who the other figures of the pair statistics are. A room of three keeps one figure for both others, so it names neither
func _stats_partner() -> String:
	return Lang.t("Partner") if shell.trio_room.active else shell.boxes_ctl._partner_name()

# A button that puts `value` on the clipboard and says so on itself (nothing else on screen would)
func _copy_button(text: String, value: String) -> Button:
	return UI.copies(shell.roms_ctl._button(text, func(): pass), func(): return value)

# the voice chat on the room page: where it stands, the Talk button of push to talk, and (voice off or failed) the outside apps
func _fill_voice_room() -> void:
	# the same rooms as the Voice section of the settings: an online one, or a Local game across two devices
	var local: bool = shell.playing_local and shell.flow_ctl._voice_remote(str(shell.status.get("room", "")))
	if not (local or (shell.online_rooms and not shell.playing_local)):
		return
	shell.menu_box.add_child(UI.label(Lang.t("Voice chat"), "HeadingLabel"))
	var on: bool = shell.voice != null and shell.voice.state == VoiceChat.State.ON
	var line := ""
	if shell.voice_failed in ["idle", "input_idle"]:
		line = Lang.t("Voice chat stopped.")
	elif shell.voice_failed != "":
		line = Lang.t("Voice chat could not connect.")
	elif on:
		line = Lang.t("Voice chat is on.")
	elif shell.voice != null and shell.voice.state != VoiceChat.State.OFF:
		line = Lang.t("Voice chat is connecting...")
	else:
		line = Lang.t("Voice chat is off. Turn it on in Settings, under Network.")
	var status_label := UI.label(line, "DimLabel")
	status_label.name = "VoiceStatus"
	shell.menu_box.add_child(status_label)
	if shell.voice_failed != "":
		var why := UI.label(_voice_why(shell.voice_failed), "DimLabel")
		why.name = "VoiceWhy"
		why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		shell.menu_box.add_child(why)
	if on:
		for s: int in shell.flow_ctl._voice_others():
			shell.menu_box.add_child(VoiceTalk.Line.new(shell.voice, s, shell.flow_ctl._voice_name(s)))
	if on and not VoicePrefs.open_mic():
		var talk = shell.roms_ctl._button(Lang.t("Stop talking") if shell.voice_ptt else Lang.t("Talk"), func():
			shell.voice_ptt = not shell.voice_ptt
			shell.voice.ptt_down = shell.voice_ptt
			_fill_menu())
		talk.name = "VoiceTalk"
		shell.menu_box.add_child(talk)
	if not on:
		var outside = shell.roms_ctl._button(Lang.t("Talk on Discord / WhatsApp"), _voice_outside)
		outside.name = "VoiceOutside"
		shell.menu_box.add_child(outside)

# Why the chat is not running, and what to do about it (`why`: the codes of game_flow._voice_fail)
static func _voice_why(why: String) -> String:
	match why:
		"blocked": return Lang.t("This network blocks voice. Try another Wi-Fi or mobile data, then turn voice chat off and on in Settings, under Network")
		"no_voice": return Lang.t("This server has no voice chat. You can talk on another app with the button below")
		"same_device": return Lang.t("Voice chat is only for players on different devices")
		"idle": return Lang.t("Nobody spoke for a long time. To talk again, turn voice chat off and on in Settings, under Network")
		"input_idle": return Lang.t("Nobody played for a long time. To talk again, turn voice chat off and on in Settings, under Network")
	return Lang.t("To try again, turn voice chat off and on in Settings, under Network")

func _voice_outside() -> void:
	var code: String = shell.flow_ctl._code_of(str(shell.status.get("room", "")))
	UI.choice(Lang.t("Talk on another app"), Lang.t("WhatsApp opens with the invitation written; otherwise it is copied, for you to paste. You send it yourself."), [
		{"text": Lang.t("WhatsApp"), "kind": "primary", "name": "voice_outside_whatsapp", "on": func(): VoiceFallback.open("whatsapp", code)},
		{"text": Lang.t("Discord"), "name": "voice_outside_discord", "on": func(): VoiceFallback.open("discord", code)},
		{"text": Lang.t("Cancel"), "cancel": true},
	], {"name": "voice_outside", "owner": shell})

func _place_menu() -> void:
	if shell.menu == null or shell.menu_scroll == null or shell.menu_box == null:
		return
	# wrapping lines report their true height only once laid out at the panel's width: place it again then
	if not shell.menu_box.minimum_size_changed.is_connected(_place_menu):
		shell.menu_box.minimum_size_changed.connect(_place_menu, CONNECT_DEFERRED)
	var view = shell.get_viewport_rect().size
	var cls := UIScale.size_class(view)
	var safe := SafeFrame.rect(view) # the pad's safe rect, worked out from the view (the pad lags a resize)
	var frame: Vector2 = shell.menu.get_theme_stylebox("panel").get_minimum_size()
	if shell.menu_grid != null and is_instance_valid(shell.menu_grid):
		shell.menu_grid.columns = 1 if (cls.width == UIScale.COMPACT and not cls.short) else 2
	var content = shell.menu_box.get_combined_minimum_size().y + 2 * UI.RING_ROOM
	shell.menu.grow_horizontal = Control.GROW_DIRECTION_BOTH
	shell.menu.grow_vertical = Control.GROW_DIRECTION_BOTH
	if cls.width == UIScale.COMPACT and not cls.short:
		var w := safe.size.x - 16.0
		shell.menu.anchor_left = 0.0
		shell.menu.anchor_right = 1.0
		shell.menu.anchor_top = 1.0
		shell.menu.anchor_bottom = 1.0
		shell.menu.offset_left = safe.position.x + 8.0
		shell.menu.offset_right = -(view.x - safe.end.x) - 8.0
		shell.menu.offset_bottom = -(view.y - safe.end.y) - 8.0
		var h = minf(content + frame.y, minf(view.y * shell.MENU_SHEET_SHARE, safe.size.y - 16.0))
		shell.menu.offset_top = shell.menu.offset_bottom - h
		shell.menu_scroll.custom_minimum_size = Vector2(w - frame.x, h - frame.y)
	else:
		# centred on every screen that is not a phone upright, a phone sideways too (it was a panel on the right): on a short
		# view it takes the whole height the phone leaves and scrolls
		var w = minf(shell.MENU_CENTRE_MAX, minf(view.x - 24.0 - frame.x, safe.size.x - 16.0 - frame.x))
		var max_h = (safe.size.y - 16.0 - frame.y) if cls.short else (view.y - 96.0)
		shell.menu_scroll.custom_minimum_size = Vector2(w, minf(content, max_h))
		shell.menu.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)

# ---- who decides the shared settings (docs/settings.md) ---------------------------------------------------------------------

# The requests waiting for this player: [{id, k, v}]. The host answers a guest's; a guest answers the host's change of a locked
# Challenge rule once the game has started (lock = true)
func _requests() -> Array:
	var all: Array = shell.settings_view.get("reqs", [])
	if shell.status.get("host", false):
		return all
	return all.filter(func(q): return q is Dictionary and q.get("lock", false) == true)

# On a touch screen the count is a small translucent number at the top for a few seconds after a new request arrives, and while the
# menu handle shows; with a keyboard it stays on ("Menu (Esc): 2 requests").
func _update_badge() -> void:
	var n = _requests().size() + (1 if shell.saves_view.get("req") is Dictionary and shell.status.get("host", false) else 0) + (1 if shell.saves_view.get("who") is Dictionary else 0)
	if n > shell.badge_n:
		shell.badge_until = Time.get_ticks_msec() + shell.BADGE_MS
	shell.badge_n = n
	_show_badge(Time.get_ticks_msec())

func _show_badge(now: int) -> void:
	var t = ("%d" % shell.badge_n) if shell.touch else (Lang.t("Menu: %d request") % shell.badge_n if shell.badge_n == 1 else Lang.t("Menu: %d requests") % shell.badge_n)
	if shell.menu_badge.text != t:
		shell.menu_badge.text = t
	shell.menu_badge.visible = shell.badge_n > 0 and not (shell.touch and shell.menu.visible) and ( # over the open menu it would sit on its first button, and the menu counts them itself
		not shell.touch or now < shell.badge_until or (shell.pad != null and shell.pad.handle_shown()))

# Accept: the setting is applied in both games and kept in this player's own settings; Reject: nothing changes. The guest is told.
func _answer_request(q: Dictionary, accept: bool) -> void:
	var items: Variant = q.get("items")
	if accept:
		var changed := false
		for it in (items if items is Array else [{"k": q.k, "v": q.v}]): # a batch (a profile) is accepted as a whole
			if shell.settings.is_shared(str(it.k)):
				shell.settings.set_value(str(it.k), it.v, Time.get_datetime_string_from_system(false, true))
				changed = true
		if changed:
			shell.roms_ctl._save_cfg()
	shell.core.run_lua("coop.client:answer_request(%d, %s)" % [int(q.id), "true" if accept else "false"])
	shell.settings_view["reqs"] = _requests().filter(func(r): return int(r.id) != int(q.id))
	_update_badge()
	_fill_menu()
