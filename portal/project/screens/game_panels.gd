# SPDX-License-Identifier: GPL-3.0-or-later

# Panels opened over the game: game settings, saves, achievements, the route guide, notices and the performance readout,
# plus the host-setting answers and the textbox call they send to the client.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control, and the state it works on is
# read and written as `shell.<member>`.

extends RefCounted

const AchScreen := preload("res://achievements_screen.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const Gamepad := preload("res://gamepad.gd")
const Lang := preload("res://lang.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const RouteGuideData := preload("res://route_guide_data.gd")
const NoticeFilter := preload("res://notice_filter.gd")
const Portal := preload("res://portal.gd")
const Profiles := preload("res://profiles.gd")
const RomLibrary := preload("res://rom_library.gd")
const RouteGuide := preload("res://route_guide.gd")
const Notices := preload("res://notices.gd")
const SavesScreen := preload("res://saves_screen.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const SetupAssistant := preload("res://setup.gd")
const SlotStore := preload("res://slot_store.gd")
const TouchPad := preload("res://touch_pad.gd")
const Tutorial := preload("res://tutorial.gd")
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
	shell.game_settings.game_lib = shell.library # Game language is shown, disabled: a game runs
	shell.game_settings.game_sha1 = shell.selected_rom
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

# "Report a problem" (We are stuck, the lost connection notice): the public report in Settings > About, whatever panel is up
func _report_problem() -> void:
	if shell.core == null:
		return # a dialog that outlived its game
	_close_achievements()
	_close_saves()
	_close_guide()
	if shell.game_settings == null:
		_open_game_settings()
	shell.game_settings.show_page(SettingsScreen.PAGE_ABOUT)
	var make := shell.game_settings.find_child("report_public", true, false) as Button
	make.pressed.emit()
	make.grab_focus.call_deferred()

# ---- the joint checkpoints ------------------------------------------------------------------

# A dialog's "Saves" button can ask for it with a panel already up: that panel goes, and a second Saves screen is never built over the first
func _open_saves() -> void:
	if shell.core == null:
		return # a dialog that outlived its game has nothing to open
	_close_achievements()
	_close_game_settings()
	_close_guide()
	if shell.saves_screen != null:
		shell.menu.hide()
		shell.gamepad.focus(shell.saves_screen)
		return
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
	shell.saves_screen.back_pressed.connect(func(pair: String): shell.core.run_lua("coop.cp_back(%s)" % Portal.to_lua(pair)))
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
	if shell.game_settings != null:
		shell.game_settings.set_process_input(false) # covered: its B and shoulder buttons must not act under this screen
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
		if shell.game_settings != null:
			shell.game_settings.set_process_input(true)
		if shell.saves_screen != null:
			shell.gamepad.focus(shell.saves_screen)

const ACH_ONE_BY_ONE := 3 # more unlocks than this in one status line are told in a single notice

# The unlocks the status line carries (x.ach) go into the store, once each; a new one is told in a notice and the screens look again
func _ach_status(st: Dictionary) -> void:
	var reconnecting: bool = st.get("reconnecting", false) == true
	if shell.ach_was_reconnecting and not reconnecting and shell.ach_on:
		shell.flow_ctl._send_extras() # the room is back: the game is told again that the achievements are on (it keeps its own copy, this is a belt)
	shell.ach_was_reconnecting = reconnecting
	if not shell.ach_on:
		return
	var view: Variant = shell.dict_of(st.get("x")).get("ach")
	var fresh = shell.ach_store.take_view(view, int(Time.get_unix_time_from_system()))
	var counted: bool = shell.ach_store.take_progress(view)
	if fresh.is_empty() and not counted:
		return
	shell.ach_store.save()
	if fresh.is_empty(): # only the counts moved: the rows are touched in place (the page keeps its focus and scroll)
		if shell.ach_screen != null:
			shell.ach_screen.show_counts()
		return
	if fresh.size() > ACH_ONE_BY_ONE: # an advanced save met for the first time: one notice, not dozens that hide each other
		if UiPrefs.achievement_toasts():
			_notice(Lang.t("Achievements unlocked: %d") % fresh.size())
		_ach_changed()
		return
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

func _refuse_who() -> void:
	var who: Variant = shell.saves_view.get("who")
	if who is Dictionary and who.get("back", false) != true:
		Notices.open("D58", shell, {"interrupts": shell.core != null}, {"no": _answer_who.bind(false), "cancel": func():
			var now: Variant = shell.saves_view.get("who")
			if now is Dictionary: # still asked: the question comes back
				shell.flow_ctl.ask_who(now)})
	else:
		_answer_who(false)

func _answer_who(yes: bool) -> void:
	var q: Variant = shell.saves_view.get("who", {}).get("q") # which question, so that a later one is not answered for it
	shell.core.run_lua("coop.cp_who(%s%s)" % ["true" if yes else "false", "" if q == null else ", %d" % int(q)])
	shell.saves_view = shell.saves_view.duplicate() # the status line's own dictionary stays as it came
	shell.saves_view.erase("who")
	shell.menu_ctl._update_badge()
	shell.menu_ctl._fill_menu()

# The applied named challenge's honor checklist goes to the client, for the OBS feed
func _push_honor() -> void:
	if shell.core != null:
		shell.core.run_lua(Portal.honor_call(Profiles.honor_of(shell.settings.preset)))
		_push_preset(true)

var _preset_sent := "" # what the client in play was last told

# The named challenge in force goes to the client, which records it until the first battle. A guest's shared values are the host's
# (they arrive by status line), so this runs often and sends only a value that changed; `fresh`: a new client knows nothing yet.
func _push_preset(fresh := false) -> void:
	if shell.core == null:
		return
	var view: Dictionary = shell.settings_view
	var shown := func(e: Dictionary) -> Variant:
		var host: Variant = view.get("shared")
		if view.get("guest") == true and e.get("shared", false) and host is Dictionary and host.has(e.id):
			return host[e.id]
		return shell.settings.values.get(e.id, e.default)
	var held := Profiles.held_preset(shell.settings, shell.settings.preset, shown)
	if fresh or held != _preset_sent:
		_preset_sent = held
		shell.core.run_lua(Portal.preset_call(held))

# A guest changed a shared setting: it goes to the host as a request and shows as pending
func _ask_host(id: String, v: Variant) -> void:
	v = shell.settings.level_gets(id, v) # as for_client: a limited opponent level goes out as the level the game plays
	shell.core.run_lua("coop.client:request_rule(%s, %s)" % [Portal.to_lua(id), Portal.to_lua(v)])

# The host (or a player alone) changed a setting inside the game: a shared one goes to the rules now, and so does a personal rule
# (own_text_speed, own_text_auto, ...: group "rules" but not shared; it must also reach the options table, which does not
# carry it, so a change made during the game did nothing until the next load); the rest go through the options table
func _apply_change(id: String, v: Variant) -> void:
	if id == "own_language": # not a rule nor an option of the client's table
		shell.core.run_lua(Portal.own_language_call(v == true))
		return
	var e: Dictionary = shell.settings.entry(id) if id != "" else {}
	if id != "" and (shell.settings.is_shared(id) or (e.get("group", "") == "rules" and e.get("live", false))):
		shell.core.run_lua("coop.client:set_rule(%s, %s)" % [Portal.to_lua(id), Portal.to_lua(shell.settings.level_gets(id, v))])
	else:
		shell.core.run_lua(Portal.options_call(shell.settings.for_client().options))
	_push_preset() # after the change itself: a locked rule must still find the preset to mark it broken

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

const HELD_MAX := 6 # notices waiting behind one that is under a panel; the oldest goes first

# The notice panel over the game
func _panel_notice(text: String) -> void:
	var shown := NoticeFilter.clean(text) # the bubble's own setter cleans too; this one keeps an empty or refused text from opening it
	if shown == "":
		if text.strip_edges() != "":
			print("[notice refused] " + text.substr(0, 300))
		return
	if not shell.notice_held.is_empty() or (shell.notice_unseen and shell.notice.visible):
		# nobody has seen what is on the bubble: this one waits its turn instead of taking its place
		if shown != NoticeFilter.clean(shell.notice.text) and not shell.notice_held.has(shown):
			shell.notice_held.append(shown)
			if shell.notice_held.size() > HELD_MAX:
				shell.notice_held.pop_front()
		return
	_show_notice(shown)

func _show_notice(shown: String) -> void:
	shell.notice.text = shown
	shell.notice.show()
	shell.notice_unseen = _panel_over()
	var secs: int = shell.overlay_prefs.value("notice_secs")
	shell.notice_until = Time.get_ticks_msec() + secs * 1000 if secs > 0 else -1

# A page that is drawn over the notices
func _panel_over() -> bool:
	return shell.game_settings != null or shell.saves_screen != null or shell.ach_screen != null or shell.route_guide != null or shell.shortcuts_page != null

const KEYS_TOLD := "keys_told" # [portal]: the keys were said once on this device
const KEYS_WAIT_MS := 4000 # after the game's first picture, so the notices of a start come first
const KEYS_MS := 14000 # a list of keys is looked at while trying them, longer than a notice is read
var keys_at := 0 # msec at which the keys are said; 0: not this game

# The keys are shown by the setup. An invitation closes it, so the friend who comes in by one never sees them: the first game on a PC says
# them once, also after a skip. On a phone the buttons are on the screen, so it says how the menu opens instead: its handle fades (a TV has no screen to tap).
# Not with a controller connected, which has its own way to the menu.
func keys_due(mobile := OS.has_feature("mobile")) -> bool:
	return (not mobile or (shell.touch and shell.touch_prefs.value("menu_double_tap"))) and not shell.gamepad.present() and SetupAssistant.state(shell.cfg) != SetupAssistant.DONE \
		and not is_same(shell.cfg.get_value("portal", KEYS_TOLD, false), true)

func _tell_keys(mobile := OS.has_feature("mobile")) -> void:
	keys_at = 0
	if not keys_due(mobile):
		return
	shell.cfg.set_value("portal", KEYS_TOLD, true)
	shell.roms_ctl._save_cfg()
	var text := Lang.t("Double tap on the game picture opens the menu") + "." if mobile else Tutorial.key_line(shell.gamepad.key_masks(), true)
	_say_keys(text, not mobile)

func _say_keys(text: String, list_of_keys: bool) -> void:
	_show_notice(NoticeFilter.clean(text))
	if list_of_keys and shell.notice_until > 0:
		shell.notice_until = maxi(shell.notice_until, Time.get_ticks_msec() + KEYS_MS)

const LOOP_PRESSES := 3 # presses of L or R ...
const LOOP_MS := 15000 # ... within this time, with no press of A between them
var keys_again_said := false # the one reminder of this run of the app
var _loop: Array[int] = [] # msec of those presses
var _loop_held := 0

# A keyboard player who takes the A key (the L button) for the A button presses it over and over, and in FireRed L opens and closes Help:
# the keys are said once more. Not while the first game's line is still to come and never over a notice, so they are not said twice in a row.
# `held` is the keyboard's mask (never a controller's or the touch keys'); only keys are read, never the game.
func watch_keys(held: int, blocked: bool, now := Time.get_ticks_msec()) -> void:
	var pressed := held & ~_loop_held
	_loop_held = held
	if keys_again_said or blocked or keys_at > 0 or shell.notice.text != "" or shell.gamepad.present() or pressed & Gamepad.BITS["A"]:
		_loop.clear()
		return
	if pressed & (Gamepad.BITS["L"] | Gamepad.BITS["R"]) == 0:
		return
	_loop.append(now)
	while now - _loop[0] > LOOP_MS:
		_loop.pop_front()
	if _loop.size() >= LOOP_PRESSES:
		keys_again_said = true
		_say_keys(Tutorial.key_line(shell.gamepad.key_masks(), true), true)

# Every frame: a notice does not run out under a panel, its time starts when the panel closes
func _tick_notice() -> void:
	var over := _panel_over()
	if keys_at > 0 and not over and shell.notice.text == "" and not shell.menu.visible and Time.get_ticks_msec() >= keys_at \
			and ChoiceDialog.current(shell) == null: # said once: not under a question
		_tell_keys()
	if not over:
		shell.notice_unseen = false
	if shell.notice.text == "" or shell.notice_until < 0:
		return
	if over:
		var secs: int = shell.overlay_prefs.value("notice_secs")
		shell.notice_until = maxi(shell.notice_until, Time.get_ticks_msec() + secs * 1000)
	elif Time.get_ticks_msec() > shell.notice_until:
		_dismiss_notice()

# A tap on a notice puts it away (the way out of one that "stays until tapped"); opening the menu does the same for it
func _dismiss_notice() -> void:
	shell.notice.text = ""
	shell.notice.hide()
	shell.notice_unseen = false
	if not shell.notice_held.is_empty():
		_show_notice(shell.notice_held.pop_front())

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
