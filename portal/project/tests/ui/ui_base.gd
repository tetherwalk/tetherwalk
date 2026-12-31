# SPDX-License-Identifier: GPL-3.0-or-later

# Shared base of the portal UI checks in this folder (check_ui_*.gd): the preloaded scripts, the stand-ins for the emulator and the Android plugin,
# the pass/fail counter and the helpers more than one check group uses. Each group file extends it and runs its own checks.
extends SceneTree

const Portal := preload("res://portal.gd")

const Settings := preload("res://settings.gd")

const Friends := preload("res://friends.gd")

const QR := preload("res://qr.gd")

const TouchPad := preload("res://touch_pad.gd")

const GameLayout := preload("res://game_layout.gd")

const TouchPrefs := preload("res://touch_prefs.gd")

const LayoutEditor := preload("res://touch_layout_editor.gd")

const OverlayEditor := preload("res://overlay_editor.gd")

const VideoPrefs := preload("res://video_prefs.gd")

const LocalGame := preload("res://local_game.gd")

const Notices := preload("res://notices.gd")

const SavesScreen := preload("res://saves_screen.gd")

const SlotScreenForLang := preload("res://slot_screen.gd")

const UITheme := preload("res://ui_theme.gd")

const UiPrefs := preload("res://ui_prefs.gd")

const SafeFrame := preload("res://safe_frame.gd")

const VoiceChat := preload("res://voice_chat.gd")

const VoicePrefs := preload("res://voice_prefs.gd")

const VoicePerm := preload("res://voice_perm.gd")

const VoiceFallback := preload("res://voice_fallback.gd")

const Perf := preload("res://perf.gd")

const Relay := preload("res://relay.gd")

const Gamepad := preload("res://gamepad.gd")

const Seats := preload("res://seats.gd")

const PartnerPrefs := preload("res://partner_prefs.gd")

const OverlayPrefs := preload("res://overlay_prefs.gd")

const OverlayStyle := preload("res://overlay_style.gd")

const SpoilerLog := preload("res://spoiler_log.gd")

const PixelFont := preload("res://pixel_font.gd")

const CrashLog := preload("res://crash_log.gd")

const UI := preload("res://ui.gd")

const SettingsScreen := preload("res://settings_screen.gd")

const UIScale := preload("res://ui_scale.gd")

const Tutorial := preload("res://tutorial.gd")

const HelpPage := preload("res://help_page.gd")

const ReachProbe := preload("res://reach_probe.gd")

const Profiles := preload("res://profiles.gd")

const RomHacks := preload("res://rom_hacks.gd")

const BetaScope := preload("res://beta_scope.gd")

const BuildInfo := preload("res://build_info.gd")

const ReportBundle := preload("res://report_bundle.gd")

const ExtrasPrefs := preload("res://extras_prefs.gd")

const ExtrasOverlay := preload("res://extras_overlay.gd")

const ExtrasEvents := preload("res://extras_events.gd")

const Alerts := preload("res://alerts.gd")

const SoundPrefs := preload("res://sound_prefs.gd")

const RouteGuideData := preload("res://route_guide_data.gd")

const ChoiceDialog := preload("res://choice_dialog.gd")

const AchStore := preload("res://achievements_store.gd")

const AchScreen := preload("res://achievements_screen.gd")

const AchCatalog := preload("res://achievements_catalog.gd")

const ObsState := preload("res://obs_state.gd")

# Stands in for the emulator: counts the frames it is asked to run (the real one needs a ROM)
class FakeCore extends RefCounted:
	var frames := 0
	var keys := 0
	var lua: Array[String] = []

	func get_audio_rate() -> int:
		return 44100

	func set_keys(m: int) -> void:
		keys = m

	func run_frame() -> void:
		frames += 1

	func get_image() -> Image:
		return Image.create(240, 160, false, Image.FORMAT_RGBA8)

	func take_audio() -> PackedVector2Array:
		var a := PackedVector2Array()
		a.resize(738)
		return a

	func take_logs() -> PackedStringArray:
		return PackedStringArray(['@@coop-perf {"rtt":2}'])

	func run_lua(code: String) -> bool:
		if code != "coop.perf()": # main.gd asks it by the clock, whatever the check just pressed
			lua.append(code)
		return true

	func unload() -> void:
		pass

# Stands in for the Android plugin (scanner and Wi-Fi cannot run headless): same signals, records the calls
class FakePlugin extends RefCounted:
	signal started(ssid: String, password: String)
	signal failed(reason: String)
	signal stopped
	signal scanned(text: String)
	signal scan_failed(reason: String)
	signal wifi_joined(gateway: String)
	signal wifi_failed(reason: String)
	var calls := []
	var released := 0

	func scan() -> void:
		calls.append("scan")

	func join_wifi(ssid: String, password: String, security: String) -> void:
		calls.append(["join_wifi", ssid, password, security])

	func gateway() -> String:
		return ""

	func start() -> void:
		calls.append("start")

	func release_wifi() -> void:
		released += 1

const RomLibrary := preload("res://rom_library.gd")

const HackLibrary := preload("res://hack_library.gd")

# Stands in for MgbaCore where only the save handling is looked at: counts the calls (the real one needs a ROM)
class SaveCore extends RefCounted:
	var flushes := 0
	var unloads := 0

	func flush() -> void:
		flushes += 1

	func unload() -> void:
		unloads += 1

# An older extension build: no flush() (the portal must not call what is not there)
class OldCore extends RefCounted:
	var unloads := 0

	func unload() -> void:
		unloads += 1

var failed := 0

func ok(name: String, cond: bool, detail: String = "") -> void:
	print("UI %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1

# The choice dialogs showing or waiting (UI3a: they live over the whole window, not inside the screen that asked)
func open_dialogs() -> Array:
	return ChoiceDialog.pending()

# The choice dialog with this node name that is showing, else null
func dlg_named(n: String) -> Control:
	for d in ChoiceDialog.pending():
		if d.name == n and d.is_inside_tree():
			return d
	return null

# Every label of a dialog, one per line
func dlg_text(d: Node) -> String:
	var t := ""
	if d == null:
		return t
	for l in find_all(d, "Label", []):
		t += l.text + "\n"
	return t

# Drop every dialog showing or waiting (a check that looked at one and moves on)
func clear_dialogs() -> void:
	ChoiceDialog.reset()

func find_all(n: Node, cls: String, out: Array) -> Array:
	if n.get_class() == cls:
		out.append(n)
	for c in n.get_children():
		find_all(c, cls, out)
	return out

func button(n: Node, text: String) -> Button:
	for b in find_all(n, "Button", []):
		if b.text == text:
			return b
	return null

# The control of an option on a catalog page of the settings screen (named ctl_<id>)
func ctl(n: Node, id: String) -> Node:
	return n.find_child("ctl_" + id, true, false)

# The Common page's choices in the order they had before the sections: capture, exp, legendaries, free_mode, dialogue, answer_conflict, story_follow
func common_opts(n: Node) -> Array:
	return ["capture", "exp", "legendaries", "free_mode", "dialogue", "answer_conflict", "story_follow"].map(func(id): return ctl(n, id))

func settings_screen_of(main: Node) -> Node:
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			return ch
	return null

# The games the explaining rows are checked on: [name, code, hack id, lacks as main._lacks_of gives them]. The vanilla families and every playable hack.
func why_games() -> Array:
	var out: Array = []
	out.append(["emerald", "BPEE", "", []])
	out.append(["frlg", "BPRE", "", RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPRE")[0].get("lacks", [])])
	for h in preload("res://rom_hacks.gd").HACKS:
		if h.get("playable", false) != true:
			continue
		out.append([str(h.id), str(h.code), str(h.id), h.get("lacks", []).duplicate()])
	return out

# A Settings as the portal sets it for a game in a slot (main._unavailable_of)
func why_settings(g: Array, slot := 1) -> Settings:
	var s := Settings.new()
	s.slot = slot
	s.lacks = g[3]
	s.scopes = Settings.scope_of(g[1], g[2])
	s.game_name = "Check game"
	s.unavailable = s.with_slot_limits({})
	return s

# What the client receives for an option, wherever it sits in the message
func why_sent(s: Settings, id: String) -> Variant:
	var fc := s.for_client()
	if fc.rules.has(id):
		return fc.rules[id]
	if fc.options.convenience.has(id):
		return fc.options.convenience[id]
	return fc.options.get(id)

func screens() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	ok("lobby_buttons", main.lobby != null and button(main.lobby, "New game") != null and button(main.lobby, "Settings") != null)
	# the solo/together selector is gone: no "Play alone" and no "Local game" button, and the online room entry is built but hidden by the flag
	ok("lobby_no_solo_together_selector", button(main.lobby, "Play alone (your own save)") == null and button(main.lobby, "Local game, without internet...") == null)
	ok("lobby_online_entry_hidden_by_the_flag", not main.online_rooms and BetaScope.ONLINE_ROOMS_OFFERED == false and main.play_online.size() == 2
		and button(main.lobby, "Create a room") != null and button(main.lobby, "Join") != null and not button(main.lobby, "Create a room").is_visible_in_tree() and not button(main.lobby, "Join").is_visible_in_tree())
	# the list starts empty whatever the scratch cfg holds: a cfg an earlier run saved partners into (the run that wrote friends at the end) is not a clean start
	main.friends.list = []
	main._fill_friends()
	ok("lobby_empty_friends", main.friends_box.get_child_count() == 1)
	main.friends.remember("127.0.0.1:7777", "ZZ99", "now")
	main._fill_friends()
	await process_frame
	# an online partner is not listed while the online rooms are hidden; a local partner is
	ok("lobby_online_friend_hidden_by_the_flag", button(main.friends_box, "Play again") == null and main.friends_box.get_child_count() == 1)
	main.online_rooms = true
	main._fill_friends()
	await process_frame
	ok("lobby_friend_row", button(main.friends_box, "Play again") != null and main.friends_box.find_child("Overflow", true, false) != null)
	main.online_rooms = BetaScope.ONLINE_ROOMS_OFFERED
	main.friends.remember("", "", "now", true)
	main._fill_friends()
	await process_frame
	ok("lobby_local_friend_row_stays", button(main.friends_box, "Play again") != null and main.friends_box.find_child("Overflow", true, false) != null)
	# without a ROM a game does not start and says why
	main._play("")
	ok("lobby_no_rom", dlg_named("D1" if ClassDB.class_exists("MgbaCore") else "N2") != null and main.core == null)
	clear_dialogs()
	await rom_screen(main)

	main._open_slot_settings()
	await process_frame
	var screen: Node = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			screen = ch
	ok("settings_opens", screen != null and not main.lobby.visible)
	if screen == null:
		return
	var tabs: TabContainer = screen.tabs
	ok("settings_three_pages", tabs.get_child_count() == 15 and tabs.get_child(0).name == "Common settings" and tabs.get_child(1).name == "Convenience" and tabs.get_child(2).name == "Cheats" and tabs.get_child(3).name == "Touch controls" and tabs.get_child(4).name == "Controller" and tabs.get_child(5).name == "Partner" and tabs.get_child(6).name == "Overlays" and tabs.get_child(7).name == "Extras" and tabs.get_child(8).name == "Sound and window" and tabs.get_child(9).name == "OBS view" and tabs.get_child(10).name == "About" and tabs.get_child(11).name == "My game" and tabs.get_child(12).name == "General" and tabs.get_child(13).name == "Network" and tabs.get_child(14).name == "Search results")
	# PL-A: on Android the OBS page is not offered and the server never starts, even with the switch saved on (the config is left as it was)
	var ObsControlC := preload("res://obs_control.gd")
	ObsControlC.force_android = true
	var droid: Node = SettingsScreen.new()
	droid.set_anchors_preset(Control.PRESET_FULL_RECT)
	droid.setup(main.settings, main.cfg, main.config_path, {}, false, main.touch_prefs, main.gamepad, main.partner_prefs, main.overlay_prefs, main.extras_prefs)
	main.add_child(droid)
	await process_frame
	var obs_why: Node = droid.find_child("why_obs", true, false) # One dim line says why the rail has no OBS page
	ok("why_android_rail_says_obs_is_desktop_only", obs_why != null and obs_why.text == Lang.t(Settings.WHY["android/obs"]) and obs_why.get_parent() == droid.rail and not droid.page_buttons.get_children().any(func(c): return c.name == "why_obs"))
	var droid_names: Array = []
	for pg in droid.tabs.get_children():
		droid_names.append(str(pg.name))
	var droid_pick_obs := false
	for i in droid.page_pick.item_count:
		droid_pick_obs = droid_pick_obs or droid.page_pick.get_item_text(i) == "OBS view"
	ok("settings_android_has_no_obs_page", droid_names.size() == 14 and not droid_names.has("OBS view") and not droid_pick_obs and droid_names[9] == "About", str(droid_names))
	droid.queue_free()
	var kept_ctl: Node = ObsControlC.instance
	var droid_cfg := ConfigFile.new()
	droid_cfg.set_value("obs", "enabled", true)
	var droid_obs: Node = ObsControlC.new()
	droid_obs.setup(droid_cfg, "")
	var droid_idle: bool = not droid_obs.is_on() and not droid_obs.wants_data() and not droid_obs.server.running()
	droid_obs.set_enabled(true) # the switch is not reachable on Android; even called, it starts nothing
	ok("android_never_starts_the_obs_server", droid_idle and not droid_obs.server.running() and droid_cfg.get_value("obs", "enabled", false) == true)
	droid_obs.server.stop()
	droid_obs.free()
	ObsControlC.instance = kept_ctl
	ObsControlC.force_android = false
	# Common: three live choices enabled, the others disabled with a reason
	var opts := common_opts(tabs.get_child(0))
	ok("common_choices_enabled", opts.size() == 7 and not opts[0].disabled)
	var dialogue_items: Array = []
	for i in opts[4].item_count:
		dialogue_items.append(opts[4].get_item_text(i))
	ok("dialogue_on_the_common_page_shared", dialogue_items.size() == 2 and dialogue_items[0].begins_with("Either player skips")
		and dialogue_items[1].begins_with("Wait for both") and not opts[4].disabled and main.settings.is_shared("dialogue")
		and main.settings.entry("dialogue").page == main.settings.PAGE_COMMON and main.settings.for_client().rules.dialogue == "both", str(dialogue_items))
	# the answer conflict: shared too, "you must answer the same" by default
	var conflict_items: Array = []
	for i in opts[5].item_count:
		conflict_items.append(opts[5].get_item_text(i))
	ok("answer_conflict_on_the_common_page_shared", conflict_items.size() == 2 and conflict_items[0].begins_with("You must answer the same")
		and conflict_items[1].begins_with("The host's answer") and not opts[5].disabled and main.settings.is_shared("answer_conflict")
		and main.settings.entry("answer_conflict").page == main.settings.PAGE_COMMON and main.settings.for_client().rules.answer_conflict == "agree", str(conflict_items))
	var follow_items: Array = []
	for i in opts[6].item_count:
		follow_items.append(opts[6].get_item_text(i))
	ok("story_follow_on_the_common_page_shared", follow_items.size() == 2 and follow_items[0].begins_with("Either player goes on")
		and follow_items[1].begins_with("Ask first") and not opts[6].disabled and main.settings.is_shared("story_follow")
		and main.settings.entry("story_follow").page == main.settings.PAGE_COMMON and main.settings.for_client().rules.story_follow == "auto", str(follow_items))
	opts[0].select(1)
	opts[0].item_selected.emit(1)
	ok("common_choice_saved", main.settings.values.capture == "one" and ConfigFile.new().load(main.config_path) == OK)
	var cbs := find_all(tabs.get_child(1), "CheckBox", [])
	ok("convenience_enabled", cbs.size() == 4 and cbs.all(func(b): return not b.disabled))
	# Story mode is a normal shared setting now: on the Common page, not on the Cheats page
	var story_items: Array = []
	for i in opts[3].item_count:
		story_items.append(opts[3].get_item_text(i))
	ok("story_on_the_common_page", story_items.size() == 2 and story_items[0].begins_with("Together") and story_items[1].begins_with("Individual"), str(story_items))
	var cheats := tabs.get_child(2)
	ok("story_not_on_the_cheats_page", find_all(cheats, "OptionButton", []).is_empty() and find_all(cheats, "CheckBox", []).is_empty()
		and not find_all(cheats, "Label", []).any(func(l): return l.text.contains("Story") or l.text.contains("Free mode")))
	opts[3].select(1)
	opts[3].item_selected.emit(1)
	ok("story_individual_saved_and_never_flags", main.settings.values.free_mode == true and not main.settings.cheats_activated and main.settings.for_client().options.free_mode == true)
	ok("story_key_kept_in_the_cfg", ConfigFile.new().load(main.config_path) == OK and main.settings.entry("free_mode").group == "root")
	main.settings.values.free_mode = false
	# Cheats: typed phrase, then the warning
	var go := button(cheats, "Enable cheat mode...")
	var edit: LineEdit = find_all(cheats, "LineEdit", [])[0]
	ok("cheats_button_off", go != null and go.disabled)
	edit.text = "enable cheat mod"
	edit.text_changed.emit(edit.text)
	ok("cheats_button_off_partial", go.disabled)
	edit.text = "enable cheat mode"
	edit.text_changed.emit(edit.text)
	ok("cheats_button_on", not go.disabled)
	go.pressed.emit()
	await process_frame
	var dlgs := open_dialogs()
	ok("cheats_warning_shown", dlgs.size() == 1 and dlgs[0].body_text == Settings.CHEAT_WARNING and not main.settings.cheats_activated, dlgs[0].body_text if dlgs.size() else "no dialog")
	dlgs[0].cancel()
	await process_frame
	ok("cheats_cancel_keeps_off", not main.settings.cheats_activated)
	go.pressed.emit()
	await process_frame
	dlgs = open_dialogs()
	dlgs[0].confirm()
	await process_frame
	ok("cheats_accept_activates", main.settings.cheats_activated and main.settings.cheats_log.size() == 1)
	var saved := ConfigFile.new()
	saved.load(main.config_path)
	ok("cheats_saved_to_cfg", saved.get_value(Settings.SECTION, "cheats_activated", false) == true)
	main.queue_free()
	await process_frame


# ---- the ROM library -------------------------------------------------------------------------------------------------------

func wipe(dir: String) -> void:
	if DirAccess.dir_exists_absolute(dir):
		for f in DirAccess.get_files_at(dir):
			DirAccess.remove_absolute(dir.path_join(f))
		DirAccess.remove_absolute(dir)

# A stand-in for a ROM (never a real one): n bytes of a pattern, with an Emerald-looking header when asked.
func dummy(path: String, n: int, seed: int, header: bool = false) -> PackedByteArray:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var b := PackedByteArray()
	b.resize(n)
	for i in n:
		b[i] = (i * 7 + seed) & 0xFF
	if header:
		for i in 12:
			b[0xA0 + i] = "POKEMON EMER".unicode_at(i)
		for i in 4:
			b[0xAC + i] = "BPEE".unicode_at(i)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(b)
	f.close()
	return b

func beta_scope_checks() -> void:
	BetaScope.active = true
	var offered: Array = RomLibrary.offered().map(func(r): return "%s:%d" % [r.code, r.revision])
	offered.sort()
	ok("beta_offers_every_supported_dump", offered == ["BPED:0", "BPEE:0", "BPEF:0", "BPEI:0", "BPES:0", "BPGD:0", "BPGE:0", "BPGE:1", "BPGF:0", "BPGI:0", "BPGS:0", "BPRD:0", "BPRE:0", "BPRE:1", "BPRF:0", "BPRI:0", "BPRS:0"] and offered.size() == RomLibrary.SUPPORTED.size(), str(offered))
	var bpes := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPES")
	ok("beta_offers_spanish_emerald", bpes.size() == 1 and BetaScope.rom_offered(bpes[0]) and BetaScope.rom_offered(RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPRS")[0]))
	ok("beta_refuses_an_unknown_dump", not BetaScope.rom_offered({"code": "AXVE", "revision": 0}))
	var hacks: Array = RomHacks.HACKS.filter(func(h): return BetaScope.hack_offered(h)).map(func(h): return h.id)
	ok("beta_offers_radical_red_only", hacks == ["rr41"], str(hacks))
	var s := Settings.new()
	var g_em: Array = why_games().filter(func(x): return x[0] == "emerald")[0]
	var g_rr: Array = why_games().filter(func(x): return x[0] == "rr41")[0]
	var em_b := why_settings(g_em)
	var em_lacks := why_settings(g_em)
	em_lacks.lacks = ["ai_plus"]
	var rr_b := why_settings(g_rr)
	ok("beta_offers_extreme_plus_where_the_game_has_it", not BetaScope.hides_option("ai_plus") and not s.is_hidden("ai_plus") and em_b.is_listed("ai_plus") and em_b.plus_scope("ai_level") == "extreme_plus"
		and em_b.level_gets("ai_level", "extreme") == "extreme" and not em_lacks.is_listed("ai_plus") and em_lacks.plus_scope("ai_level") == "" and rr_b.is_listed("ai_plus") and rr_b.plus_scope("ai_level") == "extreme_plus_cfru" and rr_b.level_gets("ai_level", "extreme") == "extreme" and rr_b.level_gets("ai_cat_gym", "extreme") == "original",
		"%s %s" % [em_b.plus_scope("ai_level"), rr_b.plus_scope("ai_level")])
	# The mod's own randomizer is offered on the original games and on Radical Red (automated end to end), and hidden on any other ROM
	# hack. On Radical Red, which has one of its own, "Our randomizer" comes off and only the options its data runs are offered
	var g_fr: Array = why_games().filter(func(x): return x[0] == "frlg")[0]
	var fr_b := why_settings(g_fr)
	var rnd_ids: Array = s.catalog.filter(func(e): return Settings.is_rnd(e.id)).map(func(e): return e.id)
	var rr_runs: Array = rnd_ids.filter(func(id): return not rr_b.lacks.has(id))
	ok("beta_offers_the_randomizer_on_radical_red", rr_runs.size() > 10 and rr_runs.all(func(id): return not rr_b.is_hidden(id) and rr_b.is_listed(id))
		and rnd_ids.filter(func(id): return rr_b.lacks.has(id)).all(func(id): return rr_b.is_hidden(id)) and rr_b.on_hack() and rr_b.ours_offered() and rr_b.randomizer_stand_in()
		and rr_b.values.rnd_ours == "off" and rr_b.for_client().rules.get("rnd_ours") == "off", str(rr_runs.size()))
	ok("beta_hides_the_randomizer_on_other_hacks", BetaScope.hides_option("rnd_ours", true) and BetaScope.hides_option("rnd_wild", true, "no_such_hack")
		and not BetaScope.hides_option("rnd_wild", true, "rr41"))
	# the new-game wizard: the slot starts with the mod's randomizer off, so no randomizer-only profile is listed there
	var wizard = SlotScreenForLang.new()
	wizard.settings = rr_b
	var rr_templates: Array = wizard._templates().map(func(p): return p.id)
	wizard.settings = fr_b
	var fr_templates: Array = wizard._templates().map(func(p): return p.id)
	wizard.free()
	ok("beta_wizard_lists_randomizer_profiles_only_where_they_act", not rr_templates.has("randomlocke") and not rr_templates.has("soul_link_random") and fr_templates.has("randomlocke") and fr_templates.has("soul_link_random")
		and rr_templates.has("nuzlocke"), "%s | %s" % [rr_templates, fr_templates])
	var originals_show := true
	for t in [em_b, fr_b]:
		for id: String in rnd_ids:
			if id != "rnd_ours" and t.lacks.has(id) == false:
				originals_show = originals_show and not t.is_hidden(id) and t.is_listed(id)
	ok("beta_shows_the_randomizer_on_the_original_games", originals_show and not em_b.on_hack() and not fr_b.on_hack() and not BetaScope.hides_option("rnd_wild") and not BetaScope.hides_option("rnd_wild", false)
		and em_b.is_listed("rnd_seed") and fr_b.is_listed("rnd_starters") and not em_b.is_listed("rnd_ours") and not fr_b.randomizer_stand_in(), "")
	ok("beta_offers_pokelink_switch", BetaScope.pokelink_offered())
	ok("beta_offers_three_players_not_the_report_zip", BetaScope.three_players_offered() and not BetaScope.report_bundle_offered())
	BetaScope.active = false
	ok("beta_off_gives_the_report_zip_back", BetaScope.report_bundle_offered())
	BetaScope.active = false
	ok("beta_off_gives_everything_back", RomLibrary.offered().size() == RomLibrary.SUPPORTED.size() and BetaScope.hack_offered({"id": "no_such_hack"}) and BetaScope.pokelink_offered() and not rr_b.is_hidden("rnd_wild"))

func rom_screen(main: Node) -> void:
	main.library.validator = func(_d): return ""
	dummy("user://check_ui_pick/a.gba", 2000, 3, true)
	dummy("user://check_ui_pick/b.gba", 2500, 4, true)
	var a := RomLibrary.sha1_of(FileAccess.get_file_as_bytes("user://check_ui_pick/a.gba"))
	var b := RomLibrary.sha1_of(FileAccess.get_file_as_bytes("user://check_ui_pick/b.gba"))
	ok("rom_card_empty", main.roms_box.get_child_count() == 0)
	main._picked_rom("user://check_ui_pick/a.gba")
	await process_frame
	var saved := ConfigFile.new()
	saved.load(main.config_path)
	ok("rom_import_selects_and_remembers", main.selected_rom == a and saved.get_value("portal", "rom_sha1") == a and FileAccess.file_exists("user://check_ui_roms/%s.gba" % a))
	# UI2d: the selected game reads "Selected" in a label (it was a disabled button, grey on grey), not as a button
	ok("rom_card_shown", button(main.roms_box, "Selected") == null and find_all(main.roms_box, "Label", []).any(func(l): return l.text == "Selected") and main.roms_box.find_child("Rom_" + a.left(8), true, false) != null and main.roms_box.find_child("Overflow", true, false) != null) # the Delete lives in the row's overflow
	main._picked_rom("user://check_ui_pick/b.gba")
	await process_frame
	ok("rom_two_cards", main.library.list().size() == 2 and main.selected_rom == b and main.roms_box.get_child_count() == 2)
	main.roms_box.find_child("Rom_" + a.left(8), true, false).pressed.emit()
	await process_frame
	saved.load(main.config_path)
	ok("rom_select_remembered", main.selected_rom == a and saved.get_value("portal", "rom_sha1") == a)
	# the lobby of a new launch finds the saved choice by itself
	var second = load("res://main.tscn").instantiate()
	root.add_child(second)
	await process_frame
	ok("rom_restart_remembers", second.selected_rom == a and find_all(second.roms_box, "Label", []).any(func(l): return l.text == "Selected"))
	second.queue_free()
	# every card has a Delete button; it asks first, and cancel keeps everything
	ok("rom_overflow_per_row", main.roms_box.find_children("Overflow", "Button", true, false).size() == 2)
	main._ask_delete(a, "Test ROM")
	await process_frame
	var dlgs := open_dialogs()
	ok("rom_delete_asks", dlgs.size() == 1 and main.library.list().size() == 2, str(dlgs.size()))
	dlgs[0].cancel()
	await process_frame
	ok("rom_delete_cancel_keeps", main.library.list().size() == 2 and main.selected_rom == a and open_dialogs().is_empty())
	main._ask_delete(a, "Test ROM")
	await process_frame
	dlgs = open_dialogs()
	dlgs[0].confirm()
	await process_frame
	saved.load(main.config_path)
	var left: Array = main.library.list()
	ok("rom_delete_removes_copy_and_cover", left.size() == 1 and left[0].sha1 == b and not FileAccess.file_exists("user://check_ui_roms/%s.gba" % a) and not FileAccess.file_exists("user://check_ui_roms/%s.png" % a))
	ok("rom_delete_clears_selection", main.selected_rom == "" and str(saved.get_value("portal", "rom_sha1", "x")) == "", "%s %s" % [main.selected_rom, saved.get_value("portal", "rom_sha1", "x")])

# A stand-in for a player's game talking to the relay: connects, sends one message and keeps what came back.
class RelayClient extends RefCounted:
	var peer := StreamPeerTCP.new()
	var first := ""
	var sent := false
	var buf := ""
	var msgs: Array = []
	var ping_every_ms := 0 # > 0: pings like the Lua client, so the relay keeps hearing it
	var _pinged := 0

	func _init(port: int, message: Dictionary) -> void:
		first = JSON.stringify(message) + "\n"
		peer.connect_to_host("127.0.0.1", port)

	func poll() -> void:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		if not sent:
			peer.put_data(first.to_utf8_buffer())
			sent = true
		if ping_every_ms > 0 and Time.get_ticks_msec() - _pinged > ping_every_ms:
			_pinged = Time.get_ticks_msec()
			peer.put_data('{"t":"ping"}\n'.to_utf8_buffer())
		var n := peer.get_available_bytes()
		if n > 0:
			buf += peer.get_utf8_string(n)
		while buf.find("\n") >= 0:
			var j := JSON.new()
			if j.parse(buf.substr(0, buf.find("\n"))) == OK:
				msgs.append(j.data)
			buf = buf.substr(buf.find("\n") + 1)

	func drop() -> void:
		peer.disconnect_from_host()

# Runs the relay and its stand-in clients, frame by frame, until cond is true (a few seconds at most); true when it became so.
func pump(relay: Relay, clients: Array, cond: Callable) -> bool:
	var until := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < until:
		relay.poll()
		for c: RelayClient in clients:
			c.poll()
		if cond.call():
			return true
		await process_frame
	return false

# Runs the relay for a while (a few looks of the waiting screen).
func pump_for(relay: Relay, clients: Array, ms: int) -> void:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		relay.poll()
		for c: RelayClient in clients:
			c.poll()
		await process_frame

# Waits (a few seconds at most) until cond is true.
func wait_for(cond: Callable) -> void:
	var until := Time.get_ticks_msec() + 5000
	while not cond.call() and Time.get_ticks_msec() < until:
		await process_frame

func wait_for_true(cond: Callable) -> bool:
	await wait_for(cond)
	return cond.call()

# The performance overlay: its numbers, and the menu toggle on a game screen with a stand-in emulator.
func perf_screen() -> void:
	TouchPrefs.key_comp = 1.0
	var p := Perf.new()
	ok("perf_before_a_window", p.text() == "Performance: measuring..." and not p.roll(1000, 50.0, 60))
	for i in 60:
		p.add_frame(4.0 if i != 7 else 12.5)
	p.add_dry()
	ok("perf_window_closes_after_a_second", not p.roll(1500, 62.0, 60) and p.roll(2000, 62.0, 60))
	ok("perf_numbers", is_equal_approx(p.fps, 60.0) and roundi(p.speed) == 100 and absf(p.avg_ms - 4.14) < 0.01 and p.worst_ms == 12.5 and p.dry == 1,
		"fps %f avg %f worst %f dry %d" % [p.fps, p.avg_ms, p.worst_ms, p.dry])
	ok("perf_text", p.text().contains("Speed 100%") and p.text().contains("12.5 ms worst") and p.text().contains("Audio buffer 62%") and p.text().contains("ran dry 1") and p.text().contains("round trip -"), p.text())
	p.rtt = 3
	ok("perf_rtt", p.text().contains("3 frames (50 ms)"), p.text())
	var was := Lang.code
	Lang.set_code("es")
	ok("perf_rtt_translated", p.text().contains("3 fotogramas (50 ms)"), p.text())
	Lang.set_code(was)
	for i in 30:
		p.add_frame(30.0)
	p.roll(3000, 10.0, 30)
	ok("perf_slow_device", roundi(p.speed) == 50 and p.text().contains("Speed 50%"), p.text())
	ok("perf_line_parse", Portal.parse_perf('@@coop-perf {"rtt":4}').get("rtt") == 4 and Portal.parse_perf("Room X").is_empty() and Portal.parse_perf("@@coop-perf {oops").is_empty())

	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var core := FakeCore.new()
	main.core = core
	main.local_info = {}
	main._game_screen()
	main._fill_menu()
	var show := button(main.menu_box, "Show performance")
	ok("menu_has_show_performance", show != null and not main.perf_label.visible)
	show.pressed.emit()
	await process_frame
	ok("menu_toggles_performance", main.perf_label.visible and button(main.menu_box, "Hide performance") != null and main.perf_label.text == "Performance: measuring...")
	# the first tick on an empty audio queue runs the catch-up cap (main's own _process has run by now, so at least that),
	# and the answer to coop.perf() reaches the overlay
	main.menu.hide()
	main._process(0.016)
	ok("tick_runs_the_catch_up_cap", core.frames >= Portal.MAX_CATCHUP, str(core.frames))
	ok("tick_reads_the_round_trip", main.perf.rtt == 2, str(main.perf.rtt))
	# the room status line touches no key when the pad is shown: it sits in a band along the top, even with the longest text
	main.game.queue_free()
	main.touch = true
	main._game_screen()
	await process_frame
	var view: Vector2 = root.get_visible_rect().size
	var worst := ""
	for text in ["Room HVW5 (you host). Partner: connected", "Room HVW5 (you host). Partner: disconnected (game paused)", "This device lost the connection. Reconnecting by itself...",
			"No connection to your partner's device. Trying again by itself..."]:
		main.hud.text = text
		await process_frame
		await process_frame
		var r: Rect2 = main.hud.get_global_rect()
		if not Rect2(Vector2.ZERO, view).encloses(r):
			worst = "%s outside the screen %s" % [r, view]
		for k in main.pad.controls.values():
			if r.intersects(k.get_global_rect().grow(8)): # the key's touch area, not only what is drawn
				worst = "%s over %s %s" % [r, k.name, k.get_global_rect()]
	ok("status_clears_every_touch_key", main.pad != null and worst == "", worst)
	var band: Rect2 = main.pad.status_rect()
	ok("status_clear_of_the_corners", main.hud.get_global_rect().position.x >= 100.0 and main.hud.get_global_rect().end.x <= view.x - 100.0 and band.position.y > 36.0, str(band))
	main.game.queue_free()
	main.core = null
	main.queue_free()
	await process_frame

func fake_save(path: String, signed: Array) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var b := PackedByteArray()
	b.resize(0x20000)
	b.fill(0xFF)
	for sector in signed:
		b.encode_u32(sector * 0x1000 + 0xFF8, 0x08012025)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(b)
	f.close()

func look() -> void:
	var t := UITheme.build()
	var font := t.default_font
	var pixel: FontFile = UITheme.pixel_font()
	ok("look_font_ascii", range(32, 127).all(func(c): return font.has_char(c) and pixel.has_char(c)) and font.has_char(0xE9) and pixel.has_char(0xE9), "a font misses a printable ASCII character")
	ok("look_font_crisp", pixel.get_string_size("Hello", HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x == 60.0 and pixel.get_height(16) == 18.0, "6 px per letter at 2x")
	var bold := t.get_font("font", "Button")
	ok("look_font_is_atkinson", UITheme.clean() and font.get_font_name() == "Atkinson Hyperlegible Next" and bold != font and bold.get_font_style() & TextServer.FONT_BOLD != 0
		and t.get_font("font", "TitleLabel") == pixel and t.get_font("font", "HeadingLabel") == pixel and t.get_font_size("font_size", "TitleLabel") == 48, str(font.get_font_name()))
	ok("look_nothing_under_floor", ["DimLabel", "ErrorLabel", "TagLabel", "HighlightLabel", "WarnLabel", "BadgeLabel", "CodeLabel"].all(func(v): return t.get_font_size("font_size", v) >= UITheme.MIN_TEXT) and t.default_font_size >= UITheme.MIN_TEXT)
	var kept_cfg := UiPrefs.cfg
	UiPrefs.cfg = ConfigFile.new() # a scratch cfg with no path: nothing is saved
	UiPrefs.set_value("style", "full")
	UITheme.rebuild()
	ok("look_font_pixel_option", not UITheme.clean() and t.default_font == pixel and t.get_font("font", "Button") == pixel and t.get_font_size("font_size", "CodeLabel") == 48
		and ["DimLabel", "TagLabel", "BadgeLabel"].all(func(v): return t.get_font_size("font_size", v) % 8 == 0))
	UiPrefs.set_value("style", "modern")
	UITheme.rebuild()
	ok("look_style_modern", UITheme.clean() and t.get_font("font", "TitleLabel") != pixel and t.get_font("font", "HeadingLabel") != pixel and t.get_font("font", "TitleLabel").get_font_style() & TextServer.FONT_BOLD != 0)
	UiPrefs.set_value("style", "pixel")
	UITheme.rebuild()
	UiPrefs.cfg = kept_cfg
	ok("look_font_clean_again", UITheme.clean() and t.default_font != pixel and font != null)
	var states := ["normal", "hover", "pressed", "disabled", "focus"]
	ok("look_button_states", ["Button", "PrimaryButton", "DangerButton"].all(func(k): return states.all(func(st): return t.get_stylebox(st, k) is StyleBoxFlat)))
	ok("look_primary_differs", (t.get_stylebox("normal", "PrimaryButton") as StyleBoxFlat).bg_color != (t.get_stylebox("normal", "Button") as StyleBoxFlat).bg_color)
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	ok("look_theme_on_main", main.theme == t)
	var create := button(main.lobby, "New game")
	var home_empty: bool = main.games_box.find_child("GamesEmpty", true, false) != null
	var want_variation := "PrimaryButton" if home_empty else ""
	ok("look_create_is_primary", create.theme_type_variation == want_variation and create.get_theme_stylebox("normal") is StyleBoxFlat and create.get_theme_font("font") == t.get_font("font", "Button"),
		"empty %s variation '%s'" % [home_empty, create.theme_type_variation])
	var join: Button = main.lobby.find_child("AddRom", true, false)
	ok("look_secondary_uses_theme", join.get_theme_stylebox("normal") == t.get_stylebox("normal", "Button") and join.get_theme_font("font") == t.get_font("font", "Button"))
	ok("look_touch_size", find_all(main.lobby, "Button", []).all(func(b): return b.custom_minimum_size.y >= 56))
	ok("look_backdrop_runs", main.backdrop != null and main.backdrop.visible and main.backdrop.is_processing())
	main.backdrop.set_active(false)
	ok("look_backdrop_stops_for_the_game", not main.backdrop.visible and not main.backdrop.is_processing())
	main.queue_free()
	await process_frame
	# the safe area: nothing off a desktop window; on a phone the notch side grows by the cut-out in UI units, never more than a quarter
	ok("look_safe_desktop", SafeFrame.margins(Rect2i(0, 0, 1920, 1080), Vector2i(1920, 1080), Vector2(720, 480), Vector2(720, 480), false) == [16, 16, 16, 16])
	ok("look_safe_phone", SafeFrame.margins(Rect2i(96, 0, 2208, 1080), Vector2i(2400, 1080), Vector2(2400, 1080), Vector2(1066.7, 480), true) == [58, 16, 58, 16],
		str(SafeFrame.margins(Rect2i(96, 0, 2208, 1080), Vector2i(2400, 1080), Vector2(2400, 1080), Vector2(1066.7, 480), true)))
	ok("look_safe_capped", SafeFrame.margins(Rect2i(1200, 0, 1200, 1080), Vector2i(2400, 1080), Vector2(2400, 1080), Vector2(1066.7, 480), true)[0] <= 16 + 267)
	# the touch keys light up when pressed
	var pad := TouchPad.new()
	root.add_child(pad)
	await process_frame
	var a_key: Control = null
	for k in pad._keys:
		if k.name == "A":
			a_key = k
	var before := a_key.get_theme_stylebox("normal")
	var e := InputEventScreenTouch.new()
	e.index = 0
	e.position = a_key.get_global_rect().get_center()
	e.pressed = true
	pad._input(e)
	ok("look_pad_pressed_state", a_key.get_theme_stylebox("normal") != before and pad.mask == 1)
	pad.queue_free()


# ---- who decides the shared settings (docs/settings.md): the host's badge and answers, the guest's requests -------------------------

# Devices as [name, window in pixels, densityDpi, kind]
const DEVICES := [
	["phone_landscape", Vector2(2400, 1080), 420.0, "phone"],
	["phone_portrait", Vector2(1080, 2400), 420.0, "phone"],
	["small_phone_landscape", Vector2(1600, 720), 280.0, "phone"],
	["small_phone_portrait", Vector2(720, 1600), 280.0, "phone"],
	["tablet_landscape", Vector2(2880, 1800), 320.0, "tablet"],
	["tablet_portrait", Vector2(1800, 2880), 320.0, "tablet"],
	["tablet_landscape_low_density", Vector2(2880, 1800), 240.0, "tablet"],
]

const SCALE_EXPECTED := {
	"phone_landscape": [2.5, Vector2(960, 432)], "phone_portrait": [2.5, Vector2(432, 960)],
	"small_phone_landscape": [2.0, Vector2(800, 360)], "small_phone_portrait": [2.0, Vector2(360, 800)],
	"tablet_landscape": [2.0, Vector2(1440, 900)], "tablet_portrait": [2.0, Vector2(900, 1440)],
	"tablet_landscape_low_density": [1.5, Vector2(1920, 1200)],
}

# A SubViewport of the given UI size with the portal's theme: a screen put in it lays out as it would on that device.
func probe_view(logical: Vector2) -> Array:
	var vp := SubViewport.new()
	vp.size = Vector2i(logical)
	root.add_child(vp)
	var host := Control.new()
	host.theme = UITheme.build()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	vp.add_child(host)
	return [vp, host]

func settle_layout() -> void:
	for i in 5:
		await process_frame

# Everything that wraps (and every field) of a screen, as [kind, width, text] rows for the ones wider than the cap, and any control
# that sticks out sideways of the view.
func too_wide(n: Node, view_w: float, text_cap: float, field_cap: float) -> Array:
	var bad := []
	for c in find_all(n, "Label", []) + find_all(n, "LineEdit", []) + find_all(n, "Button", []):
		if not c.is_visible_in_tree():
			continue
		var in_strip := false
		var sp: Node = c.get_parent()
		while sp != null and sp != n:
			in_strip = in_strip or (sp is ScrollContainer and sp.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED and sp.name.begins_with("profile_"))
			sp = sp.get_parent()
		var r: Rect2 = c.get_global_rect()
		if not in_strip and (r.position.x < -0.5 or r.end.x > view_w + 0.5):
			bad.append(["outside the view", r.size.x, c.get("text")])
		var is_bar_title: bool = c is Label and c.get_parent() is HBoxContainer and c.get_parent().get_child(0) is Button and c.theme_type_variation.begins_with("HeadingLabel") # a bar header's title takes the row (UI2d: it was counted as body text)
		var one_line_title: bool = c is Label and (c.theme_type_variation.begins_with("HeadingLabel") or c.theme_type_variation.begins_with("TitleLabel")) and c.get_line_count() == 1 # the cap keeps paragraphs readable; a title in one line has nothing to wrap
		if c is Label and c.autowrap_mode != TextServer.AUTOWRAP_OFF and r.size.x > text_cap + 0.5 and not is_bar_title and not one_line_title:
			bad.append(["text", r.size.x, c.text])
		if c is LineEdit and r.size.x > field_cap + 0.5:
			bad.append(["field", r.size.x, c.placeholder_text])
	return bad

func layouts() -> void:
	for d in DEVICES:
		var logical := UIScale.logical_size(d[1], d[2] / 160.0)
		var wide: bool = [UIScale.EXPANDED, UIScale.LARGE, UIScale.XLARGE].has(UIScale.size_class(logical).width) # two cards from the expanded class (was: 56 + 896 units across)
		var pv := probe_view(logical)
		var s := LocalGame.new()
		s.setup(func(): return "", func(_i): pass, "", FakePlugin.new())
		pv[1].add_child(s)
		await settle_layout()
		var tag: String = d[0]
		var hc: Control = s.cards.get_child(0)
		var jc: Control = s.cards.get_child(1)
		var hr: Rect2 = hc.get_global_rect()
		var jr: Rect2 = jc.get_global_rect()
		if wide:
			ok("local_%s_two_columns" % tag, s.cards.columns == 2 and absf(hr.position.y - jr.position.y) < 1.0 and jr.position.x >= hr.end.x, "%s %s" % [hr, jr])
			ok("local_%s_cards_capped" % tag, hr.size.x <= 540 and jr.size.x <= 540 and hr.size.x >= 300, "%s %s" % [hr.size, jr.size])
		else:
			ok("local_%s_one_column" % tag, s.cards.columns == 1 and jr.position.y >= hr.end.y and is_equal_approx(jr.position.x, hr.position.x), "%s %s" % [hr, jr])
			ok("local_%s_card_fits" % tag, hr.size.x <= LocalGame.NARROW_MAX and hr.end.x <= logical.x, str(hr))
		ok("local_%s_page_capped" % tag, s.page_box.size.x <= (LocalGame.WIDE_MAX if wide else LocalGame.NARROW_MAX) + 0.5, str(s.page_box.size))
		var bad := too_wide(s, logical.x, LocalGame.TEXT_MAX, 560.0 if wide else float(LocalGame.NARROW_MAX))
		ok("local_%s_nothing_too_wide" % tag, bad.is_empty(), str(bad))
		# the hosting side open: the QR code and the steps stay inside their card
		s._show_host(QR.image(QR.wifi_text("AndroidShare_4821", "not-a-secret"), 6), ["1. A long step that must wrap inside the card and not run over its edge into the next column of the screen.", "2. Another one."])
		await settle_layout()
		hr = hc.get_global_rect()
		var inside := true
		for c in s.host_box.get_children():
			var r: Rect2 = c.get_global_rect()
			inside = inside and r.position.x >= hr.position.x - 0.5 and r.end.x <= hr.end.x + 0.5
		ok("local_%s_host_open_inside_card" % tag, inside and button(s.host_box, "Start the game") != null, str(hr))
		bad = too_wide(s, logical.x, LocalGame.TEXT_MAX, 560.0 if wide else float(LocalGame.NARROW_MAX))
		ok("local_%s_host_open_nothing_too_wide" % tag, bad.is_empty(), str(bad))
		# the waiting screen: one centred card, capped
		s.main_box.hide()
		s.wait_title.text = "Waiting for your partner to enter the game"
		s.wait_box.show()
		await settle_layout()
		var wr: Rect2 = s.wait_box.get_global_rect()
		ok("local_%s_wait_card" % tag, wr.size.x <= LocalGame.WAIT_MAX + 0.5 and absf(wr.get_center().x - logical.x / 2) < 40.0, str(wr))
		bad = too_wide(s, logical.x, LocalGame.TEXT_MAX, 560.0 if wide else float(LocalGame.NARROW_MAX))
		ok("local_%s_wait_nothing_too_wide" % tag, bad.is_empty(), str(bad))
		pv[0].queue_free()
		await process_frame

	for tc in [["cutout", [58, 16, 58, 16]], ["cutout_one_side", [58, 16, 16, 16]]]:
		var logical := UIScale.logical_size(Vector2(2400, 1080), 420.0 / 160.0)
		var pv := probe_view(logical)
		var s := LocalGame.new()
		s.margins_override = tc[1]
		s.setup(func(): return "", func(_i): pass, "", FakePlugin.new(), Callable(),
			{"ssid": "AndroidShare_8488_a_very_long_network_name_without_spaces", "password": "not-a-secret", "server": "192.168.49.1:7777"})
		pv[1].add_child(s)
		await settle_layout()
		var m: Array = tc[1]
		var pr: Rect2 = s.page_box.get_global_rect()
		var room: float = logical.x - m[0] - m[2]
		ok("local_phone_%s_page_inside" % tc[0], pr.position.x >= m[0] - 0.5 and pr.end.x <= logical.x - m[2] + 0.5, "%s in %s" % [pr, logical])
		ok("local_phone_%s_page_centred" % tc[0], absf(pr.get_center().x - (m[0] + room / 2.0)) < 8.0, "%s centre %.1f" % [pr, m[0] + room / 2.0])
		var cols_ok: bool = s.cards.columns == 1 or s.cards.get_child(0).size.x >= 300.0 # was: CARD_MIN 440
		ok("local_phone_%s_columns" % tc[0], cols_ok, "%d columns, card %s" % [s.cards.columns, s.cards.get_child(0).size])
		var bad := too_wide(s, logical.x - m[2], LocalGame.TEXT_MAX, float(LocalGame.WIDE_MAX))
		ok("local_phone_%s_nothing_too_wide" % tc[0], bad.is_empty() and button(s, "Rejoin your last game") != null, str(bad))
		pv[0].queue_free()
		await process_frame

	# the settings' pages on every device (UI2c): a compact width has the drop-down in a 56-unit bar, anything wider the rail; either
	# way every page is one tap away, on screen, and the page has the height below the bar (a short view: the whole height)
	for d in DEVICES:
		var logical := UIScale.logical_size(d[1], d[2] / 160.0)
		var pv := probe_view(logical)
		var main = load("res://main.tscn").instantiate()
		pv[1].add_child(main)
		await settle_layout()
		main._open_slot_settings()
		await settle_layout()
		var screen: Control = null
		for ch in main.get_children():
			if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
				screen = ch
		var cls := UIScale.size_class(logical)
		var compact: bool = cls.width == UIScale.COMPACT
		var out := []
		var pickers: Array = screen.cat_list.get_children() if compact else screen.cat_buttons.get_children()
		for b: Control in pickers:
			var r := b.get_global_rect()
			if not b.is_visible_in_tree() or r.position.x < -0.5 or r.end.x > logical.x + 0.5 or (compact and (r.position.y < -0.5 or r.end.y > logical.y + 0.5)):
				out.append("%s %s" % [b.name, r])
		var tag: String = d[0]
		var cat_count: int = screen.cat_buttons.get_child_count()
		ok("settings_%s_every_page_reachable" % tag, screen.page_buttons.get_child_count() == 15 and cat_count == screen.cat_list.get_child_count() and cat_count >= 8 and out.is_empty(), "%d categories, %s" % [cat_count, out])
		var tools_h: float = screen.tools.get_global_rect().size.y + 8.0 # the search row and the drop-downs above the page, and the gap under them
		ok("settings_%s_drop_down_or_rail" % tag, screen.cat_scroll.is_visible_in_tree() == compact and screen.page_pick.is_visible_in_tree() == (cls.short and not compact) and screen.rail.is_visible_in_tree() == not compact,
			"pick %s rail %s" % [screen.page_pick.is_visible_in_tree(), screen.rail.is_visible_in_tree()])
		var room: float = screen.tabs.get_global_rect().size.y
		if compact:
			var bar: Rect2 = screen.head.get_global_rect()
			ok("settings_%s_bar_is_one_row" % tag, bar.size.y <= 56.5 and screen.back_button.get_parent() == screen.head and screen.title_label.get_parent() == screen.head, str(bar))
			ok("settings_%s_first_screen_is_the_category_list" % tag, screen.cat_scroll.is_visible_in_tree() and not screen.tabs.is_visible_in_tree() and not screen.page_pick.is_visible_in_tree() and screen.title_label.text == Lang.t("Settings"))
		else:
			var rr: Rect2 = screen.rail.get_global_rect()
			ok("settings_%s_rail_width" % tag, absf(rr.size.x - 220.0) < 1.0, str(rr))
			ok("settings_%s_page_named" % tag, screen.page_title.visible == not cls.short and (cls.short or screen.page_title.text == screen.page_buttons.get_child(0).text), screen.page_title.text)
			ok("settings_%s_current_category_in_the_accent" % tag, screen.cat_buttons.get_child(0).theme_type_variation == "RailButtonOn" and screen.cat_buttons.get_child(1).theme_type_variation == "RailButton", screen.cat_buttons.get_child(0).name)
			ok("settings_%s_current_page_in_the_accent" % tag, screen.page_buttons.get_child(0).theme_type_variation == "RailButtonOn" and screen.page_buttons.get_child(1).theme_type_variation == "RailButton", "%s %s" % [screen.page_buttons.get_child(0).theme_type_variation, screen.page_buttons.get_child(1).theme_type_variation])
			if cls.short: # the whole height: no bar, Back at the top of the rail
				ok("settings_%s_short_back_in_the_rail" % tag, not screen.head.visible and screen.back_button.get_parent() == screen.back_slot and room >= logical.y - 32.0 - tools_h - 1.0, "bar %s page %.0f of %.0f" % [screen.head.visible, room, logical.y])
			else:
				ok("settings_%s_page_has_the_height" % tag, room >= logical.y - 32.0 - 56.0 - 12.0 - 40.0 - 12.0 - tools_h - 1.0, "%.0f of %.0f units" % [room, logical.y])
		# About by its entry (the drop-down or the rail)
		if compact:
			screen.cat_list.get_node("row_Help and about").pressed.emit()
		else:
			screen.cat_buttons.get_node("cat_Help and about").pressed.emit()
		ok("settings_%s_about_opens" % tag, screen.tabs.current_tab == 10 and screen.page_buttons.get_child(10).button_pressed
			and not screen.page_buttons.get_child(0).button_pressed and not screen.at_home, str(screen.tabs.current_tab))
		screen.show_page("General")
		ok("settings_%s_language_in_general" % tag, screen.find_child("LanguagePick", true, false) != null and screen.tabs.get_child(12).is_ancestor_of(screen.find_child("LanguagePick", true, false)))
		pv[0].queue_free()
		await process_frame

	# the home screen and the settings keep their caps on the widest device
	UIScale.handheld_forced = 1 # built as a tablet's. Since UI2a the layout follows the width class, not the device: a tablet held
	# sideways shows 1440 units, the "large" class of a PC window, and gets the PC's lobby page (1400; was the tablet's 1040)
	var logical := UIScale.logical_size(Vector2(2880, 1800), 2.0)
	var pv := probe_view(logical)
	var main = load("res://main.tscn").instantiate()
	pv[1].add_child(main)
	await settle_layout()
	var bad := too_wide(main.lobby, logical.x, 1400.0, 1400.0)
	ok("lobby_tablet_nothing_too_wide", bad.is_empty(), str(bad))
	main._open_slot_settings()
	await settle_layout()
	var screen: Control = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			screen = ch
	ok("settings_tablet_fills_the_width", screen != null and screen.size.x >= minf(logical.x, screen.MAX_WIDTH) - 40.0, str(screen.size if screen else "none"))
	bad = too_wide(screen, logical.x, logical.x, logical.x)
	ok("settings_tablet_nothing_too_wide", bad.is_empty(), str(bad))
	pv[0].queue_free()
	await process_frame
	UIScale.handheld_forced = -1

func status_line(host: bool, view: Dictionary) -> Dictionary:
	return {"in_room": true, "host": host, "partner": true, "room": "ABCD", "settings": view}

func buttons_named(n: Node, text: String) -> Array:
	return find_all(n, "Button", []).filter(func(b): return b.text == text)

func profile_screen(s: Settings, in_game: bool, view: Dictionary) -> Node:
	var sc := SettingsScreen.new()
	root.add_child(sc)
	sc.setup(s, ConfigFile.new(), "user://check_profiles.cfg", view, in_game)
	sc.set_level("advanced")
	await process_frame
	return sc

# A configuration as the portal writes it, signed
func signed_config(common: Dictionary, cheats: Dictionary, schema := 1) -> Dictionary:
	var d := {"schema": schema, "catalog": "x", "game": "emerald", "name": "check", "common": common, "cheats": cheats}
	d["integrity"] = {"sha256": Profiles.digest(d)}
	return d

const RND_PRESETS := ["rnd_classic", "rnd_chaos", "rnd_nuzlocke", "rnd_scaled"]

# The route guide's status (lib/guide.lua x.rg) of a made-up map: a collected ball, a hidden item, grass and an old rod. The names
# are invented: nothing here is read from a ROM.
func guide_status(spent: Variant = null, g7b := false) -> Dictionary:
	var rg := {"g": 0, "m": 16, "sec": 16, "a": "Test Road", "it": [
		{"k": RouteGuideData.BALL, "i": 13, "q": 2, "n": "Item A", "c": 1},
		{"k": RouteGuideData.HIDDEN, "i": 4, "q": 1, "n": "Item B", "c": 0}],
		"en": [{"m": "land", "r": 20, "s": [{"s": 261, "n": "Mon A", "lo": 2, "hi": 4, "p": 55}, {"s": 265, "n": "Mon B", "lo": 3, "hi": 3, "p": 45}]},
			{"m": "old", "r": 30, "s": [{"s": 129, "n": "Mon C", "lo": 5, "hi": 10, "p": 100}]}, {"m": "bogus", "r": 1, "s": []}]}
	if spent != null:
		rg["sp"] = spent
	if g7b:
		rg["sh"] = [[{"i": 4, "p": 200, "n": "Item S"}, {"i": 13, "p": 1500, "n": "Item T"}]]
		rg["gf"] = [{"k": 1, "i": 13, "q": 3, "n": "Item G", "c": 1}, {"k": 2, "i": 25, "q": 5, "n": "Mon G", "m": 1}, {"k": 3, "i": 129, "q": 0, "n": "Mon E"}]
	var st := status_line(true, {})
	st["x"] = {"rg": rg}
	return st

const StreamPrefs := preload("res://stream_prefs.gd")

const StreamPanel := preload("res://stream_panel.gd")

# The exact call the portal sends with only the panel on (OBS server off, default extras, achievements on): harness/scenarios/streamer-panel-data.mjs
# sends the same string, so the scenario tests what the portal really asks for
const MS1_CALL := "coop.extras({hp=false,pr=false,st=false,ff=1,ob=true,ac=true})"

# A 32x32 icon as the game sends it (lib/obs.lua O:icon): one frame of 4bpp tiles and its 16 colours
func ms1_icon() -> String:
	return "21" + "00".repeat(511) + "0000" + "1f00" + "007c" + "0000".repeat(13)

# A status line with both snapshots (lib/obs.lua O:snapshot): my second Pokémon fainted, one fallen in my graveyard, the lives rule on
func ms1_status() -> Dictionary:
	var nm := {"12": "Butterfree", "25": "Pikachu", "4": "Charmander"}
	var me := {"p": [{"s": 12, "l": 14, "h": 30, "m": 40, "n": "Wing"}, {"s": 25, "l": 9, "h": 0, "m": 22, "n": "Zap"}, {"s": 4, "l": 11, "h": 8, "m": 31}],
		"b": 7, "t": 90, "a": 16, "d": [[25, 4, 18, "Sparky", 77, 0, 0]], "nm": nm, "am": {}, "lives": 2, "lives_max": 3}
	var peer := {"p": [{"s": 25, "l": 7, "h": 12, "m": 22}, {"s": 4, "l": 6, "h": 20, "m": 20}], "b": 1, "t": 80, "a": 17, "d": [], "nm": nm, "am": {}}
	return {"room": "ABCD1234", "in_room": true, "host": true, "partner": true, "settings": {},
		"x": {"ob": {"me": me, "peer": peer, "ic": {"12": ms1_icon(), "25": ms1_icon(), "4": ms1_icon()}}}}

# A pad with these preferences inside a holder of this size (a phone held upright or on its side): [holder, pad]
func make_pad(prefs: TouchPrefs, view: Vector2) -> Array:
	var holder := Control.new()
	holder.size = view
	root.add_child(holder)
	var pad := TouchPad.new()
	pad.prefs = prefs
	holder.add_child(pad)
	await process_frame
	return [holder, pad]

# A synthetic finger: goes through Input (it makes the mouse events from the touch, as Android does) in the window's own pixels
func finger(index: int, p: Vector2, kind: String) -> void:
	var at: Vector2 = root.get_final_transform() * p
	if kind == "drag":
		var d := InputEventScreenDrag.new()
		d.index = index
		d.position = at
		d.relative = at - finger_at.get(index, at)
		finger_at[index] = at
		Input.parse_input_event(d)
	else:
		var t := InputEventScreenTouch.new()
		t.index = index
		t.position = at
		t.pressed = kind == "down"
		finger_at[index] = at
		Input.parse_input_event(t)
	Input.flush_buffered_events()
	await process_frame

var finger_at := {}

func jb(device: int, button: int, pressed := true) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.device = device
	e.button_index = button
	e.pressed = pressed
	return e

# The pad button the menus use for "back" right now (the pad's GBA B)
func ui_cancel_button() -> int:
	for e in InputMap.action_get_events("ui_cancel"):
		if e is InputEventJoypadButton:
			return e.button_index
	return -1

func kk(code: int, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = pressed
	return e

class OrderCore extends RefCounted: # the quit order: unload (the client's socket closes) before the Wi-Fi is given back
	var order: Array

	func unload() -> void:
		order.append("unload")

class OrderPlugin extends Object:
	var order: Array

	func release_wifi() -> void:
		order.append("release_wifi")

func menu_text(main: Node) -> String:
	var out := PackedStringArray()
	for l in find_all(main.menu_box, "Label", []):
		out.append(l.text)
	return "\n".join(out)

const Lang := preload("res://lang.gd")

const ObsPrefs := preload("res://obs_prefs.gd")

const PLACEHOLDER := "%[-+ 0#]*\\d*(?:\\.\\d+)?[sdfxXc%]"

# The structural address of a control (classes and child indexes: the same in every language, unlike node names)
func shape_of(c: Node, top: Node) -> String:
	var parts := PackedStringArray()
	var n := c
	while n != top and n != null:
		parts.append("%s%d" % [n.get_class(), n.get_index()])
		n = n.get_parent()
	return "/".join(parts)

# The visible controls whose text is wider than the room inside them: {shape: text}. A label that wraps cannot overflow sideways;
# a button, check box, option or field whose text is wider than itself can.
func clipped(top: Node) -> Dictionary:
	var out := {}
	var all: Array = find_all(top, "Label", []) + find_all(top, "LineEdit", []) + find_all(top, "Button", []) + find_all(top, "CheckBox", []) + find_all(top, "OptionButton", []) + find_all(top, "CheckButton", [])
	for c in all:
		if not c.is_visible_in_tree():
			continue
		var text := ""
		var room: float = c.size.x
		if c is Label:
			if c.autowrap_mode != TextServer.AUTOWRAP_OFF:
				continue
			text = c.text
		elif c is LineEdit:
			text = c.placeholder_text if c.text == "" else c.text
			room -= 16.0
		else:
			if c.autowrap_mode != TextServer.AUTOWRAP_OFF:
				continue # a button that wraps its text cannot clip it sideways
			text = c.text
			room -= c.get_theme_stylebox("normal").get_minimum_size().x + (40.0 if c is CheckBox or c is CheckButton or c is OptionButton else 0.0)
		if text == "":
			continue
		var font: Font = c.get_theme_font("font")
		var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, c.get_theme_font_size("font_size")).x
		if width > room + 0.5:
			out[shape_of(c, top)] = text
	return out

# The two sizes the portal must work at: the window it opens in on a desktop, and the narrowest phone (a small one upright)
func min_views() -> Array:
	var narrow: Vector2 = UIScale.logical_size(DEVICES[3][1], DEVICES[3][2] / 160.0)
	return [["window_720x480", Vector2(720, 480)], ["phone_%dx%d" % [narrow.x, narrow.y], narrow]]

# [window name, pixels]; each is tried at 96, 144 and 192 dpi
const DESKTOP_WINDOWS := [["1366x768", Vector2(1366, 768)], ["1920x1080", Vector2(1920, 1080)], ["2560x1440", Vector2(2560, 1440)], ["3840x2160", Vector2(3840, 2160)]]

const DESKTOP_DPIS := [96, 144, 192]

# Stands in for the Android plugin's share call (the real one cannot run here)
class FakeShare:
	extends RefCounted
	var calls: Array = []
	var answer := ""

	func share_file(path: String, mime: String) -> String:
		calls.append([path, mime])
		return answer

func put(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()

# Removes a folder and everything under it
func wipe_tree(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir + "/" + f)
	for sd in DirAccess.get_directories_at(dir):
		wipe_tree(dir + "/" + sd)
	DirAccess.remove_absolute(dir)

# Common start of every group: refuses to run against the real settings, points the portal at scratch folders and seeds the Advanced level.
func start_run() -> bool:
	if OS.get_environment("COOP_PORTAL_CFG") == "": # run by hand without it, the check would overwrite the real user://portal.cfg
		printerr("ui check: set COOP_PORTAL_CFG to a scratch file (node portal/check.mjs ui does): refusing to touch user://portal.cfg")
		quit(2)
		return false
	if OS.get_environment("COOP_PORTAL_LANG") == "": # the checks find controls by their English text, whatever the system speaks
		OS.set_environment("COOP_PORTAL_LANG", "en")
	OS.set_environment("COOP_PORTAL_ROMS", "user://check_ui_roms") # main.gd reads it: the real library is never touched
	BetaScope.active = false # these checks cover every game and option the code keeps; the public release's own offer is checked in beta_scope_checks
	wipe("user://check_ui_roms")
	wipe("user://check_ui_pick")
	# a new device starts at the Basic level, which hides options these rows count and reach; they run at Advanced (check_reach.gd checks the levels)
	var seed_cfg := ConfigFile.new()
	var seed_path := OS.get_environment("COOP_PORTAL_CFG")
	# the last run's breadcrumb (crash_log.gd) would add its notice to Settings > About, which then no longer fits the heights measured here
	DirAccess.remove_absolute(seed_path.get_base_dir().path_join("last_session.json"))
	seed_cfg.load(seed_path)
	seed_cfg.set_value("ui", "settings_level", "advanced")
	seed_cfg.save(seed_path)
	return true


# Common end of every group: clears the scratch folders, prints the verdict line the runner reads and quits.
func finish_run() -> void:
	for sub in ["saves", "hacks", "patches", "checkpoints"]:
		wipe("user://check_ui_roms/" + sub)
	wipe("user://check_ui_roms")
	wipe("user://check_ui_pick")
	print("UI done failed=%d" % failed)
	quit(1 if failed else 0)
