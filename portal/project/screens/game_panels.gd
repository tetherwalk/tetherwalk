# SPDX-License-Identifier: GPL-3.0-or-later

# Panels opened over the game: game settings, saves, achievements, the route guide, notices and the performance readout,
# plus the host-setting answers and the textbox call they send to the client.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control, and the state it works on is
# read and written as `shell.<member>`.

extends RefCounted

const AchScreen := preload("res://achievements_screen.gd")
const Lang := preload("res://lang.gd")
const RouteGuideData := preload("res://route_guide_data.gd")
const NoticeFilter := preload("res://notice_filter.gd")
const Portal := preload("res://portal.gd")
const Profiles := preload("res://profiles.gd")
const RomLibrary := preload("res://rom_library.gd")
const RouteGuide := preload("res://route_guide.gd")
const SavesScreen := preload("res://saves_screen.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const SlotStore := preload("res://slot_store.gd")
const TouchPad := preload("res://touch_pad.gd")
const UITheme := preload("res://ui_theme.gd")

var shell # main.gd: owns this controller and holds the state it works on


func _init(main) -> void:
	shell = main

var _from_menu := "" # the Menu tile a keyboard or a pad opened a panel with: Back returns there

func _leaving_menu(tile: String) -> void:
	if shell.menu.visible:
		_from_menu = tile if shell._by_keys or shell.gamepad.in_use else ""
	shell.menu.hide()

# After Back or a panel's own close: with a keyboard or a pad the Menu comes back, the focus on the tile that opened the panel
func _back_to_menu() -> void:
	var tile := _from_menu
	if tile == "" or shell.game_settings != null or shell.saves_screen != null or shell.ach_screen != null or shell.route_guide != null or shell.core == null:
		return
	_from_menu = ""
	if not shell.menu.visible:
		shell.menu_ctl._toggle_menu()
	for b in shell.menu_box.find_children("*", "Button", true, false):
		if b.text == tile:
			b.grab_focus()


func _open_game_settings() -> void:
	_leaving_menu(Lang.t("Settings"))
	shell.game_settings_bg = ColorRect.new()
	UITheme.ground(shell.game_settings_bg, 0.94)
	shell.game_settings_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	shell.game.add_child(shell.game_settings_bg)
	shell.settings.lacks = shell.roms_ctl._lacks_of(shell.selected_rom)
	shell.settings.unavailable = shell.roms_ctl._unavailable_of(shell.selected_rom)
	shell.game_settings = SettingsScreen.new()
	shell.game_settings.set_anchors_preset(Control.PRESET_FULL_RECT)
	shell.game_settings.scope = SettingsScreen.SCOPE_GAME
	shell.screens.watch(shell.game_settings)
	shell.game_settings.perf_on = shell.show_perf
	shell.flow_ctl._voice_wire(shell.game_settings) # before setup(): setup builds the pages, and the Voice section reads voice_offered
	shell.game_settings.setup(shell.settings, shell.cfg, shell.config_path, shell.settings_view, true, shell.touch_prefs, shell.gamepad, shell.partner_prefs, shell.overlay_prefs, shell.extras_prefs, shell.sound_prefs)
	shell.game_settings.bundle = shell.play_ctl._report_bundle()
	shell.game_settings.extras_changed.connect(func():
		shell.flow_ctl._send_extras()
		shell.boxes_ctl._refresh_extras())
	shell.game_settings.closed.connect(func():
		_close_game_settings()
		_back_to_menu())
	shell.game_settings.requested.connect(_ask_host)
	shell.game_settings.changed.connect(_apply_change)
	shell.game_settings.preset_changed.connect(_push_honor)
	shell.game_settings.edit_layout.connect(shell.menu_ctl._open_layout_editor)
	shell.game_settings.edit_overlays.connect(shell.boxes_ctl._open_overlay_editor)
	shell.game_settings.overlay_changed.connect(shell.boxes_ctl._stream_changed)
	shell.game_settings.overlay_changed.connect(shell.boxes_ctl._restyle_overlays)
	shell.game_settings.overlay_changed.connect(_send_textbox) # the game_box row
	shell.game_settings.ui_size_changed.connect(shell._fit_scale)
	shell.game_settings.tutorial_requested.connect(func(): shell.lobby_ctl._show_tutorial(Callable(), shell.game_settings))
	shell.game_settings.shortcuts_requested.connect(shell._open_shortcuts)
	shell.game_settings.achievements_changed.connect(func(on: bool):
		shell.ach_on = on
		shell.roms_ctl._save_cfg()
		shell.flow_ctl._send_extras())
	shell.game_settings.achievements_requested.connect(_open_achievements)
	shell.game_settings.perf_toggled.connect(_toggle_perf)
	shell.game_settings.language_changed.connect(func():
		var here = shell.game_settings.current_page()
		_close_game_settings()
		_open_game_settings()
		shell.game_settings.show_page(here))
	shell.game_settings.touch_changed.connect(func():
		if shell.pad != null:
			shell.pad.apply())
	shell.game_settings.partner_changed.connect(func(): shell.core.run_lua(shell.partner_prefs.lua_call()))
	shell.game.add_child(shell.game_settings)

func _close_game_settings() -> void:
	if shell.game_settings != null:
		shell.game_settings.queue_free()
		shell.game_settings_bg.queue_free()
		shell.game_settings = null
		shell.game_settings_bg = null

# ---- the joint checkpoints ------------------------------------------------------------------

func _open_saves() -> void:
	_leaving_menu(Lang.t("Saves"))
	shell.saves_screen = SavesScreen.new()
	var played = int(shell.cfg.get_value("portal", "last_slot", RomLibrary.SLOT_TOGETHER))
	shell.saves_screen.alone = str(shell.roms_ctl._slot_store().get_slot(shell.selected_rom, played, shell.cfg).get("kind", SlotStore.legacy_kind(played))) == SlotStore.KIND_ALONE
	shell.saves_screen.setup(shell.saves_view, false, "", played) # it tells which slot this game saves into
	shell.saves_screen.save_solo_pressed.connect(func(): shell.core.run_lua("coop.cp_save_solo()"))
	shell.saves_screen.closed.connect(func():
		_close_saves()
		_back_to_menu())
	shell.saves_screen.load_pressed.connect(func(id: String): shell.core.run_lua("coop.cp_load(%s)" % Portal.to_lua(id)))
	shell.saves_screen.save_pressed.connect(func(k: int): shell.core.run_lua("coop.cp_save(%d)" % k))
	shell.saves_screen.answered.connect(_answer_save)
	shell.saves_screen.achievements_pressed.connect(_open_achievements)
	shell.screens.watch(shell.saves_screen)
	shell.game.add_child(shell.saves_screen)
	shell.gamepad.focus(shell.saves_screen)

func _close_saves() -> void:
	if shell.saves_screen != null:
		shell.saves_screen.queue_free()
		shell.saves_screen = null

# ---- the achievements -----------------------------------------------------------

# The Achievements screen, over the Saves screen it was opened from (which stays below and is back when this one closes)
func _open_achievements() -> void:
	if shell.ach_screen != null:
		return
	_leaving_menu(Lang.t("Achievements"))
	shell.ach_screen = AchScreen.new()
	shell.ach_screen.setup(shell.ach_store, str(shell.dict_of(shell.dict_of(shell.status.get("x")).get("ach")).get("fam", "")), shell.ach_on)
	shell.ach_screen.closed.connect(func():
		_close_achievements()
		_back_to_menu())
	shell.ach_screen.tracking_changed.connect(func(on: bool):
		shell.ach_on = on
		shell.roms_ctl._save_cfg()
		shell.flow_ctl._send_extras())
	shell.ach_screen.imported.connect(_ach_changed)
	shell.screens.watch(shell.ach_screen)
	shell.game.add_child(shell.ach_screen)
	shell.gamepad.focus(shell.ach_screen)

func _close_achievements() -> void:
	if shell.ach_screen != null:
		shell.ach_screen.queue_free()
		shell.ach_screen = null
		if shell.saves_screen != null:
			shell.gamepad.focus(shell.saves_screen)

# The unlocks the status line carries (x.ach) go into the store, once each; a new one is told in a notice and the screens look again
func _ach_status(st: Dictionary) -> void:
	var reconnecting: bool = st.get("reconnecting", false) == true
	if shell.ach_was_reconnecting and not reconnecting and shell.ach_on:
		shell.flow_ctl._send_extras() # the room is back: the game is told again that the achievements are on (it keeps its own copy, this is a belt)
	shell.ach_was_reconnecting = reconnecting
	if not shell.ach_on:
		return
	var fresh = shell.ach_store.take_view(shell.dict_of(st.get("x")).get("ach"), int(Time.get_unix_time_from_system()))
	if fresh.is_empty():
		return
	shell.ach_store.save()
	for e: Dictionary in fresh:
		shell.flow_ctl._on_event({"code": "achievement", "id": e.id, "assisted": e.get("as", false) == true})
	_ach_changed()

func _ach_changed() -> void:
	shell.obs_ctl.last_ach = shell.ach_store.last_entry()
	if shell.ach_screen != null:
		shell.ach_screen.refresh()

# ---- the route guide -------------------------------------------------------------------------------

func _open_guide() -> void:
	_leaving_menu(Lang.t(RouteGuideData.LABELS.menu))
	shell.route_guide = RouteGuide.new()
	shell.route_guide.setup(shell.status, shell.guide_revealed)
	shell.route_guide.closed.connect(func():
		_close_guide()
		_back_to_menu())
	shell.screens.watch(shell.route_guide)
	shell.game.add_child(shell.route_guide)
	shell.gamepad.focus(shell.route_guide)
	shell.flow_ctl._send_extras() # the game starts reading the guide (it is not read while nobody looks)

func _close_guide() -> void:
	if shell.route_guide != null:
		shell.route_guide.queue_free()
		shell.route_guide = null
		shell.flow_ctl._send_extras()

# The host's answer to the guest's request to load a joint checkpoint (from the menu or the Saves screen)
func _answer_save(accept: bool) -> void:
	shell.core.run_lua("coop.cp_answer(%s)" % ("true" if accept else "false"))
	shell.saves_view = shell.saves_view.duplicate() # the status line's own dictionary stays as it came
	shell.saves_view.erase("req")
	shell.menu_ctl._update_badge()
	if shell.saves_screen != null:
		shell.saves_screen.refresh(shell.saves_view)
	shell.menu_ctl._fill_menu()

# The applied named challenge's honor checklist goes to the client, for the OBS feed
func _push_honor() -> void:
	if shell.core != null:
		shell.core.run_lua(Portal.honor_call(Profiles.honor_of(shell.settings.preset)))

# A guest changed a shared setting: it goes to the host as a request and shows as pending
func _ask_host(id: String, v: Variant) -> void:
	shell.core.run_lua("coop.client:request_rule(%s, %s)" % [Portal.to_lua(id), Portal.to_lua(v)])

# The host (or a player alone) changed a setting inside the game: a shared one goes to the rules now, and so does a personal rule
# (own_text_speed, own_text_auto, ...: group "rules" but not shared; it must also reach the options table, which does not
# carry it, so a change made during the game did nothing until the next load); the rest go through the options table
func _apply_change(id: String, v: Variant) -> void:
	var e: Dictionary = shell.settings.entry(id) if id != "" else {}
	if id != "" and (shell.settings.is_shared(id) or (e.get("group", "") == "rules" and e.get("live", false))):
		shell.core.run_lua("coop.client:set_rule(%s, %s)" % [Portal.to_lua(id), Portal.to_lua(v)])
	else:
		shell.core.run_lua(Portal.options_call(shell.settings.for_client().options))

func _notice(text: String) -> void:
	var shown := NoticeFilter.clean(text) # one filter for both places a notice can be drawn: the game's box and the panel
	if shown == "":
		if text.strip_edges() != "":
			print("[notice refused] " + text.substr(0, 300))
		return
	if _game_box():
		shell.core.run_lua("coop.box(%s)" % Portal.to_lua(shown)) # back as a notice line (the client's notify -> _on_core_line) when the box cannot be had soon
		return
	_panel_notice(shown)

# the player chose the game's own text box for the notices (overlay_prefs.gd game_box)
func _game_box() -> bool:
	return shell.core != null and shell.overlay_prefs.value("game_box")

func _send_textbox() -> void:
	var on: bool = shell.overlay_prefs.value("game_box")
	if shell.core != null and on != shell.textbox_sent:
		shell.textbox_sent = on
		shell.core.run_lua("coop.textbox(%s)" % ("true" if on else "false"))

# The notice panel over the game
func _panel_notice(text: String) -> void:
	var shown := NoticeFilter.clean(text) # the bubble's own setter cleans too; this one keeps an empty or refused text from opening it
	if shown == "":
		if text.strip_edges() != "":
			print("[notice refused] " + text.substr(0, 300))
		return
	shell.notice.text = shown
	shell.notice.show()
	var secs: int = shell.overlay_prefs.value("notice_secs")
	shell.notice_until = Time.get_ticks_msec() + secs * 1000 if secs > 0 else -1

# A tap on a notice puts it away (the way out of one that "stays until tapped"); opening the menu does the same for it
func _dismiss_notice() -> void:
	shell.notice.text = ""
	shell.notice.hide()

# Beside the top row of a keyboard screen; on a touch screen in the picture's top-left corner; always inside the safe frame
func _place_perf() -> void:
	if shell.perf_label == null:
		return
	shell.perf_label.reset_size()
	var safe = shell.game_ctl._safe()
	var at := Vector2(110.0, 8.0) # beside the top row on a keyboard screen
	if shell.pad != null: # touch: in the picture's top-left corner, under the menu handle's line
		var pic = shell.boxes_ctl._picture_rect()
		at = Vector2(maxf(pic.position.x, safe.position.x) + 4.0, safe.position.y + TouchPad.HANDLE.y + 8.0)
	var most = (safe.end - shell.perf_label.size).max(safe.position)
	at = at.clamp(safe.position, most)
	if shell.pad != null and shell.pad.visible: # sideways the keys float over the picture's corners: the reading steps aside to the right of any key it would cover
		for _n in 4:
			var r = Rect2(at, shell.perf_label.size)
			var moved := false
			for k: Control in shell.pad.controls.values():
				if k.visible and r.intersects(k.get_global_rect()):
					at.x = k.get_global_rect().end.x + 4.0
					moved = true
					break
			if not moved:
				break
		at = at.clamp(safe.position, most)
	shell.perf_label.position = at

func _toggle_perf() -> void:
	shell.show_perf = not shell.show_perf
	shell.perf.reset()
	shell.perf_label.visible = shell.show_perf
	shell.perf_label.text = shell.perf.text()
	_place_perf()
	shell.menu_ctl._fill_menu()

# A notice over the game, if the game screen is still there.
func _game_notice(text: String) -> void:
	if is_instance_valid(shell.notice):
		_notice(text)
