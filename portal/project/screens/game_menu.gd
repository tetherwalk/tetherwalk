# SPDX-License-Identifier: GPL-3.0-or-later

# The in-game menu: its room, requests and voice pages, the menu button, badge and placement, the layout editor, and
# the pick, watch, reserve-command and trio cards it hosts.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control, and the state it works on is
# read and written as `shell.<member>`.

extends RefCounted

const CommandCard := preload("res://command_card.gd")
const ExtrasPrefs := preload("res://extras_prefs.gd")
const Gamepad := preload("res://gamepad.gd")
const Lang := preload("res://lang.gd")
const LayoutEditor := preload("res://touch_layout_editor.gd")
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
const WatchPanel := preload("res://watch_panel.gd")

var shell # main.gd: owns this controller and holds the state it works on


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
	if shell.game_settings != null: # Esc or Back inside the settings: back to the game
		shell.panels_ctl._close_game_settings()
	elif shell.ach_screen != null:
		shell.panels_ctl._close_achievements()
	elif shell.saves_screen != null:
		shell.panels_ctl._close_saves()
	elif shell.route_guide != null:
		shell.panels_ctl._close_guide()
	elif shell.menu.visible:
		if shell.menu_page != "menu": # Esc or Back inside the room's sheet: back to the menu
			shell.menu_page = "menu"
			_fill_menu()
		else:
			shell.menu.hide()
	else:
		shell.menu_page = "menu"
		if shell.notice.visible and shell.notice_until < 0: # a notice that stays until tapped: the menu is another way to put it away
			shell.panels_ctl._dismiss_notice()
		_fill_menu()
		shell.menu.show()
		shell.gamepad.focus(shell.menu_box)

# The menu in sections, top to bottom: the Resume bar; the partner's requests as one notification row with a count badge (it opens
# its own sheet, menu_page "requests": never a card and a dialog at once); the room's status; a grid of tiles (Room, Saves, Achievements,
# Route guide, Settings, the Convenience entries; one column on a phone upright, two elsewhere); the exit, a red ghost, last.
func _fill_menu() -> void:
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
	else:
		_fill_main_page()
	_place_menu()
	if shell.menu.visible:
		shell.gamepad.focus(shell.menu_box, kept)

# How many requests wait for this player: the story invitation, the shared-setting requests and the host's save request
func _requests_count() -> int:
	var sq: Variant = shell.saves_view.get("req")
	var save_asked: bool = sq is Dictionary and shell.status.get("host", false) == true # the host decides: the guest asks to load a joint checkpoint
	return _requests().size() + (0 if shell.flow_ctl._invite_asked().is_empty() else 1) + (1 if save_asked else 0)

func _fill_main_page() -> void:
	shell.menu_box.add_child(UI.button(Lang.t("Resume"), func(): shell.menu.hide(), "primary")) # no key hint in a label: the controller legend shows it
	var n := _requests_count()
	if n > 0:
		var row := UI.list_row(Lang.t("Requests from your partner"), "", _open_requests_page, UI.badge(str(n), "warning"))
		row.name = "requests_row"
		shell.menu_box.add_child(row)
	shell.menu_box.add_child(UI.label(shell.flow_ctl._status_text(), "DimLabel"))
	shell.menu_grid = GridContainer.new()
	shell.menu_grid.columns = 2
	shell.menu_grid.add_theme_constant_override("h_separation", 8)
	shell.menu_grid.add_theme_constant_override("v_separation", 8)
	shell.menu_box.add_child(shell.menu_grid)
	_tile(Lang.t("Room"), func():
		shell.menu_page = "room"
		_fill_menu())
	if not shell.saves_view.is_empty():
		_tile(Lang.t("Saves"), shell.panels_ctl._open_saves)
	_tile(Lang.t("Achievements"), shell.panels_ctl._open_achievements)
	_tile(Lang.t(RouteGuideData.LABELS.menu), shell.panels_ctl._open_guide)
	_tile(Lang.t("Settings"), shell.panels_ctl._open_game_settings)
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
	_tile(Lang.t("Unmute this window") if shell.sound_prefs.value("mute") else Lang.t("Mute this window"), _toggle_mute)
	_tile(Lang.t("Hide performance") if shell.show_perf else Lang.t("Show performance"), shell.panels_ctl._toggle_perf)
	shell.menu_box.add_child(shell.roms_ctl._button(Lang.t("Quit to menu"), shell.flow_ctl._ask_quit, "danger_ghost"))

func _open_requests_page() -> void:
	shell.menu_page = "requests"
	_fill_menu()

func _open_menu_page() -> void:
	shell.menu_page = "menu"
	_fill_menu()

# One tile of the Menu's grid: a plain button (the checks and a controller find it by its text)
func _tile(text: String, on_press: Callable) -> Button:
	var b = shell.roms_ctl._button(text, on_press)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shell.menu_grid.add_child(b)
	return b

# The requests' own sheet (menu_page "requests"): what the card held, with a way back
func _fill_requests_page() -> void:
	shell.menu_box.add_child(shell.roms_ctl._button(Lang.t("Back"), _open_menu_page, "ghost"))
	shell.menu_box.add_child(UI.label(Lang.t("Requests from your partner (%d)") % _requests_count(), "HeadingLabel"))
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
		box.add_child(UI.label(Lang.t("Your partner asks to load %s") % str(sq.get("label", Lang.t("a save")))))
		var row := HBoxContainer.new()
		row.add_child(shell.roms_ctl._button(Lang.t("Accept"), func(): shell.panels_ctl._answer_save(true), "primary"))
		row.add_child(shell.roms_ctl._button(Lang.t("Reject"), func(): shell.panels_ctl._answer_save(false)))
		box.add_child(row)

# The Menu's quick mute (the same setting as Settings > Sound and window): saved for this window, the Menu is drawn again with the new label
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

# WB: the watch panel, rebuilt only when what it shows changed
func _watch_changed() -> void:
	if shell.watch_overlay == null or not is_instance_valid(shell.watch_overlay):
		return
	for c in shell.watch_overlay.get_children():
		shell.watch_overlay.remove_child(c)
		c.queue_free()
	shell.watch_overlay.visible = shell.watch_state.active
	if shell.watch_state.active:
		shell.watch_overlay.add_child(WatchPanel.build(shell.watch_state, _watch_close))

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

# The room's own sheet: its status and code, joining or creating another room, the quick signals and the pair statistics
func _fill_room_page() -> void:
	shell.menu_box.add_child(shell.roms_ctl._button(Lang.t("Back"), func():
		shell.menu_page = "menu"
		_fill_menu()))
	shell.menu_box.add_child(UI.label(Lang.t("Room"), "HeadingLabel"))
	shell.menu_box.add_child(UI.label(shell.flow_ctl._status_text()))
	if shell.trio_room.active: # a trio room: its card of three players (a duo room keeps the partner line above and nothing more)
		shell.menu_box.add_child(TrioCard.build(shell.trio_room, _trio_go_on, _trio_split))
	if shell.status.get("in_room", false):
		var code = UI.label(str(shell.status.room), "CodeLabel")
		code.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		shell.menu_box.add_child(code)
		shell.menu_box.add_child(UI.label(Lang.t("Share this code with your partner."), "DimLabel"))
		shell.menu_box.add_child(shell.roms_ctl._button(Lang.t("Copy code"), func(): DisplayServer.clipboard_set(str(shell.status.room))))
		shell.menu_box.add_child(shell.roms_ctl._button(Lang.t("Leave room"), shell.flow_ctl._ask_leave))
		if VoicePerm.available(): # a build that cannot record shows nothing about voice
			_fill_voice_room()
	if not shell.local_info.is_empty(): # this device hosts a Local game: how the other one joins
		var local = UI.label(Lang.t("Local game: server %s") % shell.local_info.server, "DimLabel")
		if shell.local_info.ssid != "":
			local.text = Lang.t("Local game: server %s, Wi-Fi %s, password %s") % [shell.local_info.server, shell.local_info.ssid, shell.local_info.password]
			var qr := TextureRect.new()
			qr.texture = ImageTexture.create_from_image(QR.image(QR.wifi_text(shell.local_info.ssid, shell.local_info.password), 3))
			qr.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
			shell.menu_box.add_child(qr)
		shell.menu_box.add_child(local)
	elif shell.online_rooms: # the online room entry is hidden in this alpha (BetaScope.ONLINE_ROOMS_OFFERED)
		var join := HBoxContainer.new()
		var edit := UI.edit(Lang.t("Room code"))
		edit.max_length = 8
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		join.add_child(edit)
		join.add_child(shell.roms_ctl._button(Lang.t("Join"), func(): shell.flow_ctl._join_from_menu(edit.text)))
		shell.menu_box.add_child(join)
		shell.menu_box.add_child(shell.roms_ctl._button(Lang.t("Create a room"), func(): shell.flow_ctl._join_from_menu("")))
	if shell.status.get("partner", false) == true and shell.extras_prefs.value("signals"): # quick signals
		shell.menu_box.add_child(UI.label(Lang.t("Quick signals"), "HeadingLabel"))
		var sigs := HFlowContainer.new()
		for si in ExtrasPrefs.SIGNALS.size():
			sigs.add_child(shell.roms_ctl._button(Lang.t(ExtrasPrefs.SIGNALS[si]), func():
				shell.core.run_lua("coop.signal(%d)" % (si + 1))
				shell.menu.hide()))
		shell.menu_box.add_child(sigs)
	if shell.extras_prefs.value("stats") and shell.status.get("in_room", false): # the pair statistics (the client keeps them next to the checkpoints)
		shell.menu_box.add_child(UI.label(Lang.t("Together"), "HeadingLabel"))
		var x: Variant = shell.status.get("x")
		for line in ExtrasPrefs.stat_lines(x.get("st") if x is Dictionary else null, shell.boxes_ctl._partner_name()):
			shell.menu_box.add_child(UI.label(line, "DimLabel"))

# the voice chat on the room page: where it stands, the Talk button of push to talk, and (voice off or failed) the outside apps
func _fill_voice_room() -> void:
	if not shell.online_rooms or shell.playing_local:
		return
	shell.menu_box.add_child(UI.label(Lang.t("Voice chat"), "HeadingLabel"))
	var on: bool = shell.voice != null and shell.voice.state == VoiceChat.State.ON
	var line := ""
	if shell.voice_failed != "":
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

func _voice_outside() -> void:
	var code = str(shell.status.get("room", ""))
	UI.choice(Lang.t("Talk on another app"), Lang.t("Opens the app's own share screen. Nothing is sent from here: you send the invitation yourself."), [
		{"text": Lang.t("WhatsApp"), "kind": "primary", "name": "voice_outside_whatsapp", "on": func(): VoiceFallback.open("whatsapp", code)},
		{"text": Lang.t("Discord"), "name": "voice_outside_discord", "on": func(): VoiceFallback.open("discord", code)},
		{"text": Lang.t("Cancel"), "cancel": true},
	], {"name": "voice_outside", "owner": shell})

func _place_menu() -> void:
	if shell.menu == null or shell.menu_scroll == null or shell.menu_box == null:
		return
	var view = shell.get_viewport_rect().size
	var cls := UIScale.size_class(view)
	var safe := SafeFrame.rect(view) # the pad's safe rect, worked out from the view (the pad lags a resize)
	var frame: Vector2 = shell.menu.get_theme_stylebox("panel").get_minimum_size()
	if shell.menu_grid != null and is_instance_valid(shell.menu_grid):
		shell.menu_grid.columns = 1 if (cls.width == UIScale.COMPACT and not cls.short) else 2
	var content = shell.menu_box.get_combined_minimum_size().y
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
	var n = _requests().size() + (1 if shell.saves_view.get("req") is Dictionary and shell.status.get("host", false) else 0)
	if n > shell.badge_n:
		shell.badge_until = Time.get_ticks_msec() + shell.BADGE_MS
	shell.badge_n = n
	_show_badge(Time.get_ticks_msec())

func _show_badge(now: int) -> void:
	var t = ("%d" % shell.badge_n) if shell.touch else (Lang.t("Menu: %d request") % shell.badge_n if shell.badge_n == 1 else Lang.t("Menu: %d requests") % shell.badge_n)
	if shell.menu_badge.text != t:
		shell.menu_badge.text = t
	shell.menu_badge.visible = shell.badge_n > 0 and (not shell.touch or now < shell.badge_until or (shell.pad != null and shell.pad.handle_shown()))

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
