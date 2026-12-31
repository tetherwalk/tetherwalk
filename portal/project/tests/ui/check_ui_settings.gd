# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "settings" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): the settings pages, their reasons, profiles, dialogs and volume rows.
# Prints "UI name=ok|FAIL detail" and "UI done failed=N". COOP_PORTAL_CFG must point to a scratch cfg: the checks write settings.
extends "res://tests/ui/ui_base.gd"

# Options the sections checks add to a Settings: numbers, a choice, a switch in other sections, a dead one, and fillers so that the
# Common page holds more than the OPEN_MAX options (its sections start collapsed)
func add_test_options(s: Settings, fillers := 12) -> void:
	s.add_entry({"id": "t_mult", "page": Settings.PAGE_COMMON, "section": "D", "kind": "number", "group": "rules", "live": true, "shared": true,
		"default": 1.0, "min": 0.25, "max": 2.0, "step": 0.25, "prefix": "x", "label": "Experience multiplier", "desc": "Scales the experience of every battle."})
	s.add_entry({"id": "t_cap", "page": Settings.PAGE_COMMON, "section": "D", "kind": "number", "group": "rules", "live": true, "shared": true,
		"default": 100, "min": 1, "max": 100, "step": 1, "unit": " levels", "zero": "None", "label": "Level cap"})
	s.add_entry({"id": "t_nuz", "page": Settings.PAGE_COMMON, "section": "J", "kind": "bool", "group": "rules", "live": true, "shared": true,
		"default": false, "label": "Nuzlocke rules for the pair", "desc": "One encounter per area."})
	s.add_entry({"id": "t_ai", "page": Settings.PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "original",
		"label": "Opponent AI", "values": [["original", "Original: each trainer's own flags"], ["smart", "Smart: every trainer plays well"]]})
	s.add_entry({"id": "t_dead", "page": Settings.PAGE_COMMON, "section": "K", "kind": "bool", "group": "rules", "live": false, "shared": true,
		"default": false, "label": "Dead option that does not work"})
	for i in fillers:
		s.add_entry({"id": "t_fill%d" % i, "page": Settings.PAGE_COMMON, "section": ["E", "G", "H", "J"][i % 4], "kind": "bool", "group": "rules", "live": true, "shared": true,
			"default": false, "label": "Filler option number %d with a rather long label that has to wrap on a narrow phone screen" % i, "desc": "A description of the filler option, long enough to wrap onto a second line on a phone."})

func settings_model() -> void:
	var s := Settings.new()
	ok("catalog_sections_are_known", Settings.CATALOG.all(func(e): return Settings.SECTIONS.any(func(x): return x[0] == e.get("section", ""))))
	ok("catalog_kinds_are_known", Settings.CATALOG.all(func(e): return Settings.kind_of(e) in ["bool", "choice", "number"] and (Settings.kind_of(e) != "choice" or e.values.size() > 0)))
	ok("kind_defaults", Settings.kind_of({"values": [[1, "a"]]}) == "choice" and Settings.kind_of({"values": []}) == "bool" and Settings.kind_of({"kind": "number"}) == "number")
	var made := ["friendly_fire", "per_player", "last_mon_turns", "items", "pair_flee", "together_tiles", "prize_split", "seen"]
	ok("rules_options_are_live_and_shared", made.all(func(id): return s.entry(id).live and s.entry(id).shared and s.live_entries(Settings.PAGE_COMMON).any(func(e): return e.id == id)))
	ok("rules_options_numbers", s.value_text("together_tiles", 0) == "Same map" and s.value_text("together_tiles", 6) == "6 tiles"
		and s.value_text("prize_split", 70) == "70%" and Settings.clamp_number(s.entry("prize_split"), 64.0) == 60 and Settings.clamp_number(s.entry("per_player"), 9.0) == 3)
	ok("live_catalog_unchanged", s.live_entries(Settings.PAGE_COMMON).size() == 111 and s.live_entries(Settings.PAGE_MYGAME).size() == 12 and s.live_entries(Settings.PAGE_CONVENIENCE).size() == 5 and s.live_entries(Settings.PAGE_CHEATS).size() == 3, str([Settings.PAGE_COMMON, Settings.PAGE_MYGAME, Settings.PAGE_CONVENIENCE, Settings.PAGE_CHEATS].map(func(p): return s.live_entries(p).size())))
	ok("sections_in_order_without_empty_ones", s.sections_of(Settings.PAGE_COMMON).map(func(x): return x.id) == ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L"], str(s.sections_of(Settings.PAGE_COMMON).map(func(x): return x.id)))
	add_test_options(s, 0)
	ok("non_live_is_not_listed", not s.live_entries(Settings.PAGE_COMMON).any(func(e): return e.id == "t_dead")
		and s.sections_of(Settings.PAGE_COMMON).filter(func(x): return x.id == "K")[0].entries.all(func(e): return e.id != "t_dead"))
	ok("number_defaults", s.values.t_mult == 1.0 and s.values.t_cap == 100)
	var cfg := ConfigFile.new()
	cfg.set_value(Settings.SECTION, "t_mult", 5.0) # out of range
	cfg.set_value(Settings.SECTION, "t_cap", 0) # out of range (below)
	s.load_from(cfg)
	ok("number_out_of_range_is_the_default", s.values.t_mult == 1.0 and s.values.t_cap == 100, str(s.values.t_mult))
	cfg.set_value(Settings.SECTION, "t_mult", 1.4) # in range, off the grid
	cfg.set_value(Settings.SECTION, "t_cap", 50.4)
	s.load_from(cfg)
	ok("number_in_range_lands_on_its_grid", is_equal_approx(s.values.t_mult, 1.5) and s.values.t_cap == 50 and typeof(s.values.t_cap) == TYPE_INT, "%s %s" % [s.values.t_mult, s.values.t_cap])
	cfg.set_value(Settings.SECTION, "t_mult", "lots")
	cfg.set_value(Settings.SECTION, "t_cap", true)
	cfg.set_value(Settings.SECTION, "t_nuz", 1)
	s.load_from(cfg)
	ok("number_and_switch_reject_other_types", s.values.t_mult == 1.0 and s.values.t_cap == 100 and s.values.t_nuz == false)
	ok("number_clamp", Settings.clamp_number(s.entry("t_mult"), 9.0) == 2.0 and Settings.clamp_number(s.entry("t_mult"), -3.0) == 0.25 and Settings.clamp_number(s.entry("t_cap"), 0.2) == 1)
	ok("number_text", s.value_text("t_mult", 1.5) == "x1.5" and s.value_text("t_cap", 30) == "30 levels" and s.value_text("t_cap", 0) == "None")
	ok("request_text_for_a_number", s.request_text("t_mult", 1.0, 1.25) == "Experience multiplier: from x1 to x1.25", s.request_text("t_mult", 1.0, 1.25))
	ok("existing_values_load_unchanged", Settings.new().values.capture == "free" and Settings.new().values.free_mode == false and Settings.new().values.rare_candies == false)
	ok("live_number_reaches_the_client", s.for_client().rules.get("t_mult") == 1.0 and s.for_client().rules.has("t_cap") and not s.for_client().rules.has("t_dead"))

# Whose the option is, as the page says it: on its own row, or once for its whole section or page
func badge_of(page: Node, id: String) -> String:
	var own: Label = page.find_child("shared_" + id, true, false)
	if own != null:
		return own.text
	var n: Node = page.find_child("opt_" + id, true, false)
	while n != null and n != page.get_parent():
		for c in n.get_children():
			if c is Label and (str(c.name).begins_with("badge_section_") or c.name == "badge_page"):
				return c.text
		n = n.get_parent()
	return ""


func settings_sections() -> void:
	settings_model()
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.cfg.erase_section("settings_ui")
	main.settings.cheats_activated = false # an earlier check turned it on in the scratch cfg
	add_test_options(main.settings)
	main._open_slot_settings()
	await process_frame
	var screen: Node = settings_screen_of(main)
	var common: Node = screen.tabs.get_child(0)
	# only live options are drawn; no "not implemented" path, no read-only list
	var texts: Array = find_all(screen, "Label", []).map(func(l): return l.text) + find_all(screen, "CheckBox", []).map(func(c): return c.text)
	ok("non_live_option_is_not_shown", common.find_child("opt_t_dead", true, false) == null and not texts.any(func(t): return t.contains("Dead option")))
	ok("no_not_implemented_or_fixed_list", not texts.any(func(t): return t.contains("Not implemented") or t.contains("Fixed by the engine")))
	# a section with no live option is not drawn: A-L here (the one dead option sits in K beside live ones)
	var letters: Array = []
	for letter in "ABCDEFGHIJKL":
		if common.find_child("section_" + letter, true, false) != null:
			letters.append(letter)
	ok("empty_sections_are_hidden", letters == ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L"], str(letters))
	var conv: Node = screen.tabs.get_child(1)
	ok("convenience_has_only_its_section", conv.find_child("section_I", true, false) != null and conv.find_child("section_A", true, false) == null)
	# more than OPEN_MAX options: every section starts collapsed; the header says so and counts
	ok("many_options_start_collapsed", letters.all(func(l): return not common.find_child("body_" + l, true, false).visible), "")
	ok("header_has_title_and_count", common.find_child("head_A", true, false).text == "Story and progress (8)" and not common.find_child("head_A", true, false).get_meta("open"), common.find_child("head_A", true, false).text)
	# a tap on a header opens the section and the choice is remembered (this device): in the cfg, and in a new screen
	common.find_child("head_A", true, false).pressed.emit()
	ok("tap_opens_the_section", common.find_child("body_A", true, false).visible and common.find_child("head_A", true, false).get_meta("open"))
	var saved := ConfigFile.new()
	saved.load(main.config_path)
	ok("collapse_state_is_saved", saved.get_value("settings_ui", "common_settings_A", true) == false)
	screen.closed.emit()
	await process_frame
	main._open_slot_settings()
	await process_frame
	screen = settings_screen_of(main)
	common = screen.tabs.get_child(0)
	conv = screen.tabs.get_child(1)
	ok("collapse_state_is_remembered", common.find_child("body_A", true, false).visible and not common.find_child("body_C", true, false).visible)
	common.find_child("head_A", true, false).pressed.emit()
	ok("tap_closes_it_again", not common.find_child("body_A", true, false).visible and common.find_child("head_A", true, false).get_meta("open") == false)
	# search (global, in the screen's tool row): hits are listed on the results page; no match says so; clearing returns to the pages
	var field: LineEdit = screen.search_field
	var results: Node = screen.tabs.get_child(screen.search_page)
	field.text = "MULTIPLIER"
	field.text_changed.emit(field.text)
	ok("search_shows_only_matches", results.find_child("hit_t_mult", true, false) != null and results.find_child("hit_t_cap", true, false) == null)
	field.text = "story"
	field.text_changed.emit(field.text) # a name ("Story") also matches
	ok("search_matches_the_name", results.find_child("hit_free_mode", true, false) != null and results.find_child("hit_t_mult", true, false) == null)
	field.text = "zzzz"
	field.text_changed.emit(field.text)
	ok("search_with_no_match_says_so", results.find_child("no_match", true, false) != null)
	field.text = ""
	field.text_changed.emit(field.text)
	ok("clearing_the_search_restores", screen.tabs.current_tab != screen.search_page and common.find_child("opt_t_cap", true, false).visible)
	# the number kind: the stepper buttons, saved at once, clamped at the ends, Default brings it back
	var slider: HSlider = ctl(common, "t_mult")
	var reset: Button = common.find_child("reset_t_mult", true, false)
	ok("number_row_starts_at_the_default", slider.value == 1.0 and not reset.visible and common.find_child("label_t_mult", true, false).text == "Experience multiplier" and common.find_child("chip_t_mult", true, false).text == "x1")
	common.find_child("plus_t_mult", true, false).pressed.emit()
	ok("stepper_plus_applies_and_saves", main.settings.values.t_mult == 1.25 and reset.visible and common.find_child("chip_t_mult", true, false).text == "x1.25")
	saved = ConfigFile.new()
	saved.load(main.config_path)
	ok("stepper_value_is_in_the_cfg", saved.get_value(Settings.SECTION, "t_mult", 0) == 1.25)
	for i in 8:
		common.find_child("plus_t_mult", true, false).pressed.emit()
	ok("stepper_stops_at_max", main.settings.values.t_mult == 2.0 and slider.value == 2.0)
	reset.pressed.emit()
	ok("default_button_resets_one_option", main.settings.values.t_mult == 1.0 and slider.value == 1.0 and not reset.visible)
	for i in 9:
		common.find_child("minus_t_cap", true, false).pressed.emit()
	ok("whole_number_stays_an_int", main.settings.values.t_cap == 91 and typeof(main.settings.values.t_cap) == TYPE_INT, str(main.settings.values.t_cap))
	# a drag over a slider commits once, when it ends
	var cap: HSlider = ctl(common, "t_cap")
	var changes: Array = []
	screen.changed.connect(func(id, v): changes.append([id, v]))
	cap.drag_started.emit()
	cap.value = 70
	cap.value = 60
	ok("a_drag_does_not_commit_each_tick", changes.is_empty() and main.settings.values.t_cap == 91)
	cap.drag_ended.emit(true)
	ok("a_drag_commits_when_it_ends", changes == [["t_cap", 60]] and main.settings.values.t_cap == 60, str(changes))
	# choice and switch rows reset too
	ctl(common, "t_ai").select(1)
	ctl(common, "t_ai").item_selected.emit(1)
	ctl(common, "t_nuz").button_pressed = true
	ok("choice_and_switch_apply", main.settings.values.t_ai == "smart" and main.settings.values.t_nuz == true and common.find_child("reset_t_ai", true, false).visible)
	common.find_child("reset_t_ai", true, false).pressed.emit()
	ok("choice_resets_to_its_default", main.settings.values.t_ai == "original" and ctl(common, "t_ai").selected == 0 and not common.find_child("reset_t_ai", true, false).visible)
	# the shared marker and the description
	ok("shared_marker_and_description", badge_of(common, "t_mult") == "Host decides" and badge_of(common, "t_nuz") == "Host decides"
		and badge_of(conv, "repel") != "Host decides" and common.find_child("info_t_mult", true, false).tooltip_text.begins_with("Scales"),
		str([badge_of(common, "t_mult"), badge_of(common, "t_nuz"), badge_of(conv, "repel")]))
	# Reset this page: asks first, then every changed option of the page goes back (the other pages are left alone)
	main.settings.values.repel = true
	common.find_child("reset_page", true, false).pressed.emit()
	await process_frame
	var dlgs := open_dialogs()
	ok("reset_page_asks_first", dlgs.size() == 1 and main.settings.values.t_cap == 60 and main.settings.values.t_nuz == true)
	dlgs[0].cancel()
	await process_frame
	ok("reset_page_cancel_changes_nothing", main.settings.values.t_cap == 60 and main.settings.values.t_nuz == true)
	common.find_child("reset_page", true, false).pressed.emit()
	await process_frame
	open_dialogs()[0].confirm()
	await process_frame
	ok("reset_page_restores_the_defaults", main.settings.values.t_cap == 100 and main.settings.values.t_nuz == false and ctl(common, "t_nuz").button_pressed == false
		and not common.find_child("reset_t_cap", true, false).visible and main.settings.values.repel == true)
	main.settings.values.repel = false
	ok("search_field_is_not_the_cheat_field", find_all(screen.tabs.get_child(2), "LineEdit", []).size() == 1 and screen.tabs.get_child(2).find_child("search", true, false) == null)
	main.cfg.erase_section("settings_ui")
	main.queue_free()
	await process_frame

	# a guest asks for a number: nothing changes here, the row keeps the host's value, then shows the request as pending
	var m2 = load("res://main.tscn").instantiate()
	root.add_child(m2)
	await process_frame
	add_test_options(m2.settings, 0)
	var asked: Array = []
	var sc := SettingsScreen.new()
	var host_view := {"guest": true, "shared": {"t_mult": 1.5}, "reqs": [], "mine": []}
	sc.setup(m2.settings, m2.cfg, m2.config_path, host_view, true)
	sc.requested.connect(func(id, v): asked.append([id, v]))
	m2.add_child(sc)
	await process_frame
	var page: Node = sc.tabs.get_child(0)
	ok("guest_number_shows_the_hosts_value", ctl(page, "t_mult").value == 1.5 and page.find_child("reset_t_mult", true, false).visible)
	page.find_child("plus_t_mult", true, false).pressed.emit()
	ok("guest_number_is_a_request", asked == [["t_mult", 1.75]] and m2.settings.values.t_mult == 1.0 and ctl(page, "t_mult").value == 1.5, str(asked))
	sc.refresh({"guest": true, "shared": {"t_mult": 1.5}, "reqs": [], "mine": [{"id": 1, "k": "t_mult", "v": 1.75}]})
	var pend: Label = page.find_child("pending_t_mult", true, false)
	ok("guest_number_pending_line", pend.visible and pend.text.contains("x1.75") and pend.text.begins_with("Pending"), pend.text)
	sc.refresh({"guest": true, "shared": {"t_mult": 1.5}, "reqs": [], "mine": []})
	ok("guest_number_pending_goes_away", not pend.visible and pend.text == "")
	page.find_child("reset_page", true, false).pressed.emit()
	await process_frame
	open_dialogs()[0].confirm()
	ok("guest_reset_page_sends_requests", asked.back() == ["t_mult", 1.0] and m2.settings.values.t_mult == 1.0, str(asked))
	# the search text and a refresh: the rows are updated in place, the typed text stays
	var f2: LineEdit = sc.search_field
	f2.text = "multi"
	f2.text_changed.emit(f2.text)
	sc.refresh({"guest": true, "shared": {"t_mult": 1.75}, "reqs": [], "mine": []})
	ok("refresh_keeps_the_search", sc.search_field == f2 and f2.text == "multi" and ctl(page, "t_mult").value == 1.75)
	m2.cfg.erase_section("settings_ui")
	m2.queue_free()
	await process_frame

	await settings_sections_layout()


# True when the row's node and the cards above it, up to its section, are shown
func row_shown(sc: Node, id: String) -> bool:
	var n: Node = sc.find_child(id, true, false)
	while n != null and not str(n.name).begins_with("body_"): # up to the section's body: a collapsed section is not what is asked
		if n is CanvasItem and not n.visible:
			return false
		n = n.get_parent()
	return n != null

func ours_rows() -> void:
	var games := why_games()
	var rr: Array = games.filter(func(g): return g[2] == "rr41")[0]
	var em: Array = games[0]
	var ten := ["rnd_moves", "rnd_tms", "rnd_start_moves", "rnd_ban_moves", "rnd_metronome", "rnd_tm_moves", "rnd_statics", "rnd_shops", "rnd_trades", "rnd_evolved"]
	var roms_lua := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../../lua/data/roms.lua").simplify_path())
	for pair in [[rr, "rr41"]]:
		var rnd_lacks: Array = pair[0][3].filter(func(id): return str(id).begins_with("rnd_"))
		var lua_line := ""
		for line in roms_lua.split("\n"):
			if line.contains("id = \"%s\"" % pair[1]):
				lua_line = line
		var lua_rnd: Array = []
		for id in ten:
			if lua_line.contains("\"%s\"" % id):
				lua_rnd.append(id)
		ok("%s_lacks_only_the_ten_randomizer_options" % pair[1], rnd_lacks.size() == ten.size() and ten.all(func(id): return rnd_lacks.has(id)) and lua_rnd.size() == ten.size()
			and (lua_line.count("\"rnd_") == ten.size()), "%s / lua %s" % [str(rnd_lacks), str(lua_rnd)])
	# off: the game's own note and the choice show, no rnd_* row of the mod; the choice is enabled
	var s := why_settings(rr)
	var sc: Node = await profile_screen(s, false, {})
	var mod_rows := ["opt_rnd_wild", "opt_rnd_starters", "opt_rnd_trainers", "opt_rnd_abilities", "opt_rnd_types", "opt_rnd_evos", "opt_rnd_stats", "opt_rnd_items",
		"opt_rnd_seed", "opt_rnd_wild_style", "opt_rnd_legend", "opt_rnd_leaders", "opt_rnd_held", "opt_rnd_evo_type", "opt_rnd_evo_stages", "opt_rnd_evo_change", "opt_rnd_moves", "opt_rnd_tms"]
	var choice: Node = ctl(sc, "rnd_ours")
	ok("ours_off_shows_the_games_own_and_the_choice", row_shown(sc, "opt_randomizer") and row_shown(sc, "opt_rnd_ours") and choice != null and choice.get("disabled") != true
		and mod_rows.all(func(r): return not row_shown(sc, r)), str(mod_rows.filter(func(r): return row_shown(sc, r))))
	# the choice comes first in section L, the game's own note after it
	var sec: Node = sc.find_child("body_L", true, false)
	ok("ours_choice_comes_first_in_its_section", sec != null and sec.get_child(0).name == "opt_rnd_ours" and sec.get_child(1).name == "opt_randomizer", str(sec.get_children().slice(0, 3).map(func(n): return n.name)) if sec != null else "no section")
	# on: the game's own note is gone and the mod's rows show (enabled), the ten lacked ones explained; never both in one render
	sc._commit(sc.rows["rnd_ours"], "on")
	await process_frame
	var on_shown: Array = mod_rows.filter(func(r): return row_shown(sc, r))
	var on_ctls_ok := true
	for id in ["rnd_wild", "rnd_starters", "rnd_trainers", "rnd_abilities", "rnd_types", "rnd_evos", "rnd_stats", "rnd_items", "rnd_seed", "rnd_wild_style", "rnd_legend", "rnd_leaders", "rnd_held", "rnd_evo_type", "rnd_evo_stages", "rnd_evo_change"]:
		var c: Node = ctl(sc, id)
		on_ctls_ok = on_ctls_ok and c != null and c.get("disabled") != true
	ok("ours_on_shows_the_mods_rows_and_hides_the_games_own", not row_shown(sc, "opt_randomizer") and not row_shown(sc, "why_randomizer") and row_shown(sc, "opt_rnd_ours")
		and on_shown.size() == mod_rows.size() and on_ctls_ok, str(on_shown))
	ok("ours_on_explains_the_two_it_lacks", row_shown(sc, "why_rnd_moves") and row_shown(sc, "why_rnd_tms") and s.values.rnd_ours == "on"
		and s.why("rnd_moves") != "" and s.why("rnd_moves") != s.why("rnd_seed") and not row_shown(sc, "opt_rnd_start_moves"), s.why("rnd_moves"))
	ok("ours_never_both_randomizers_at_once", not (row_shown(sc, "opt_randomizer") and (row_shown(sc, "opt_rnd_wild") or row_shown(sc, "opt_rnd_seed"))), "both shown")
	# a lacked mod option keeps its value out of the game: the ten go out as their default whatever was stored
	s.values.rnd_moves = "type"
	ok("ours_lacked_key_is_sent_as_default", why_sent(s, "rnd_moves") == "off" and why_sent(s, "rnd_ours") == "on", str(why_sent(s, "rnd_moves")))
	s.values.rnd_moves = "off"
	# back off: the swap goes back, and nothing of the mod shows again
	sc._commit(sc.rows["rnd_ours"], "off")
	await process_frame
	ok("ours_off_again_swaps_back", row_shown(sc, "opt_randomizer") and mod_rows.all(func(r): return not row_shown(sc, r)), str(mod_rows.filter(func(r): return row_shown(sc, r))))
	sc.queue_free()
	await process_frame
	# the profiles keep using the game's own: with ours off a randomizer-only profile is not offered, and with it on it is
	var hid_off := Profiles.available(false, rr[3], true).map(func(p): return p.id)
	var hid_on := Profiles.available(false, rr[3], false).map(func(p): return p.id)
	ok("ours_profiles_follow_the_choice", not hid_off.has("rnd_classic") and not hid_off.has("randomlocke") and hid_on.has("rnd_classic") and hid_on.has("randomlocke") and hid_off.has("nuzlocke"), str(hid_off))
	var ps := why_settings(rr)
	var pshown := func(e): return ps.values[e.id]
	var closed := Profiles.plan(ps, Profiles.values_of(ps, "rnd_classic"), pshown, false, false)
	ps.values.rnd_ours = "on"
	var opened := Profiles.plan(ps, Profiles.values_of(ps, "rnd_classic"), pshown, false, false)
	ok("ours_profile_applies_only_while_on", closed.changes.all(func(c): return c.id == "hm_bag") and closed.skipped.any(func(k): return k.id == "rnd_wild" and k.why == "turn on the mod's randomizer first")
		and opened.changes.any(func(c): return c.id == "rnd_wild" and c.to == "similar") and not opened.skipped.any(func(k): return k.id == "rnd_wild"), str(closed.skipped.size()))
	var es := why_settings(em)
	var esc: Node = await profile_screen(es, false, {})
	ok("ours_emerald_has_no_choice", not row_shown(esc, "opt_rnd_ours") and not row_shown(esc, "opt_randomizer") and row_shown(esc, "opt_rnd_wild") and row_shown(esc, "opt_rnd_leaders")
		and why_sent(es, "rnd_ours") == "off", "")
	esc.queue_free()
	await process_frame


# The ids of a Settings that the game limits and that have no reason: a live lacked option or a NEEDS parent, an unavailable option
func why_missing(s: Settings) -> Array:
	var bad: Array = []
	for id in s.lacks:
		var e := s.entry(id)
		if (e.get("live", false) or Settings.NEEDS.values().has(id)) and s.why(id) == "" and not Settings.HIDDEN_AS.has(id):
			bad.append(id)
	for id in s.unavailable:
		if s.why(id) == "":
			bad.append(id)
	return bad

func why_rows() -> void:
	var games := why_games()
	var missing := {}
	for g in games:
		for slot in [1, 2]:
			var bad := why_missing(why_settings(g, slot))
			if not bad.is_empty():
				missing["%s/%d" % [g[0], slot]] = bad
	ok("why_every_lack_has_a_reason", missing.is_empty(), str(missing))
	var un_missing := {}
	for g in games:
		for slot in [1, 2]:
			var s := why_settings(g, slot)
			for id in s.unavailable:
				if s.why(id) == "":
					un_missing["%s/%d/%s" % [g[0], slot, id]] = true
	ok("why_every_unavailable_has_a_reason", un_missing.is_empty() and why_settings(games[0], 2).unavailable.has("soul_link"), str(un_missing))
	# every key of WHY names a real option (or a group, or the site a row needs) in a known scope
	var strays: Array = []
	var probe := Settings.new()
	for key: String in Settings.WHY:
		var parts := key.split("/", true, 1)
		var id := parts[1].split("=")[0]
		var real: bool = probe.entry(id).get("live", false) or Settings.NEEDS.values().has(id) or Settings.WHY_GROUPS.has(id) or probe.entry(id).has("id")
		if not Settings.WHY_SCOPES.has(parts[0]) or not real:
			strays.append(key)
	ok("why_keys_name_real_options", strays.is_empty(), str(strays))
	# a planted case: a fake lacked option with no reason is reported, so the guard bites
	var planted := why_settings(games[2], 1)
	planted.lacks = planted.lacks + ["both_bikes_planted"]
	planted.catalog.append({"id": "both_bikes_planted", "live": true, "page": Settings.PAGE_COMMON, "group": "rules", "default": false, "label": "Planted", "section": "A"})
	ok("why_guard_catches_a_missing_reason", why_missing(planted) == ["both_bikes_planted"], str(why_missing(planted)))
	# every WHY text is an English key of en.json
	var en: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://lang/en.json"))
	var untranslated: Array = []
	for key: String in Settings.WHY:
		if not en.has(Settings.WHY[key]):
			untranslated.append(key)
	ok("why_texts_are_in_en_json", untranslated.is_empty(), str(untranslated))
	await why_screens(games)
	await why_phones()

func why_screens(games: Array) -> void:
	var not_visible: Array = []
	var not_tagged: Array = []
	var not_opened: Array = []
	var not_kept: Array = []
	var not_default: Array = []
	var noisy: Array = []
	var value_closed: Array = []
	var stand_in_bad: Array = []
	var tested := 0
	var values_tested := 0
	for g in games:
		var s := why_settings(g)
		var sc: Node = await profile_screen(s, false, {})
		for e in s.catalog:
			var id: String = e.id
			if not e.live or Settings.is_rnd(id) or not s.is_listed(id):
				continue
			var whole: bool = s.is_hidden(id) or s.unavailable.has(id)
			if whole:
				var c := ctl(sc, id)
				if c == null or c.get("disabled") == true:
					not_visible.append("%s/%s" % [g[0], id])
					continue
				if sc.find_child("why_" + id, true, false) == null:
					not_tagged.append("%s/%s" % [g[0], id])
				var v: Variant = null
				if Settings.kind_of(e) == "bool":
					v = not e.default
				elif Settings.kind_of(e) == "choice":
					for pair in e.values:
						if pair[0] != e.default:
							v = pair[0]
							break
				if v == null:
					continue
				var before: Variant = s.values[id]
				sc._commit(sc.rows[id], v)
				await process_frame
				tested += 1
				var d := dlg_named("D45")
				if d == null or not dlg_text(d).contains(s.why(id)):
					not_opened.append("%s/%s" % [g[0], id])
				clear_dialogs()
				await process_frame
				if s.values[id] != v:
					not_kept.append("%s/%s" % [g[0], id])
				if why_sent(s, id) != e.default:
					not_default.append("%s/%s" % [g[0], id])
				sc._commit(sc.rows[id], e.default) # the default: nothing opens
				await process_frame
				if not open_dialogs().is_empty():
					noisy.append("%s/%s" % [g[0], id])
					clear_dialogs()
				s.values[id] = before
			else:
				for pair in s.limited_values(id):
					sc._commit(sc.rows[id], pair[0])
					await process_frame
					values_tested += 1
					var d2 := dlg_named("D45")
					if d2 == null or not dlg_text(d2).contains(pair[1]):
						value_closed.append("%s/%s=%s" % [g[0], id, str(pair[0])])
					clear_dialogs()
					await process_frame
					sc._commit(sc.rows[id], e.default)
					await process_frame
					clear_dialogs()
		# the randomizer: one stand-in row where the game has its own, the mod's rows where it has not
		var has_stand_in: bool = sc.find_child("why_randomizer", true, false) != null
		var seed_row: Node = sc.find_child("opt_rnd_seed", true, false)
		var rnd_rows: bool = seed_row != null and seed_row.visible
		if has_stand_in != s.randomizer_stand_in() or (has_stand_in and rnd_rows and not s.ours_offered()):
			stand_in_bad.append(g[0])
		if has_stand_in:
			sc.find_child("why_randomizer", true, false).pressed.emit()
			await process_frame
			var rd := dlg_named("D45")
			if rd == null or not dlg_text(rd).contains(s.why("rnd_seed")) or s.why("rnd_seed") == "":
				stand_in_bad.append(str(g[0]) + " (popup)")
			clear_dialogs()
			await process_frame
		sc.queue_free()
		await process_frame
	ok("why_hidden_rows_visible_and_sent_as_default", tested > 10 and not_visible.is_empty() and not_tagged.is_empty() and not_kept.is_empty() and not_default.is_empty(), "%d tried, not visible %s, not tagged %s, not kept %s, not default %s" % [tested, not_visible, not_tagged, not_kept, not_default])
	ok("why_limited_pick_opens_d45", not_opened.is_empty() and noisy.is_empty(), "opened nothing %s, opened on the default %s" % [not_opened, noisy])
	ok("why_value_limits_open_the_popup", values_tested >= 1 and value_closed.is_empty(), "%d tried: %s" % [values_tested, value_closed])
	ok("why_randomizer_stand_in_row", stand_in_bad.is_empty() and games.any(func(g): return g[2] == "rr41"), str(stand_in_bad))
	# a game with no limit (Emerald: siblings included) has no tag; then the tag's own popup and the Back button, on a row Radical Red limits
	var plain: Node = await profile_screen(why_settings(games[0]), false, {})
	ok("why_emerald_has_no_limit_tag", plain.find_child("why_siblings", true, false) == null and plain.find_child("why_both_bikes", true, false) == null)
	plain.queue_free()
	await process_frame
	var em := why_settings(games.filter(func(x): return x[0] == "rr41")[0])
	var ems: Node = await profile_screen(em, false, {})
	ems.find_child("why_safari_balls", true, false).pressed.emit()
	await process_frame
	var dl := dlg_named("D45")
	ok("why_tag_opens_the_reason", dl != null and dlg_text(dl).contains(em.why("safari_balls")) and dlg_text(dl).contains("Check game"), dlg_text(dl))
	ok("why_popup_back_closes_it", ChoiceDialog.back() and open_dialogs().is_empty())
	clear_dialogs()
	ems.queue_free()
	await process_frame
	# the Alone slot: the pair's rules are one page note, soul_link is tagged
	var al := why_settings(games[0], 2)
	var als: Node = await profile_screen(al, false, {})
	var hidden_rows: Array = Settings.ALONE_HIDDEN.filter(func(id): return als.find_child("opt_" + id, true, false) != null)
	ok("why_alone_slot_hides_the_partner_rules", hidden_rows.is_empty() and als.find_child("why_partner_rules", true, false) != null and als.find_child("why_soul_link", true, false) != null, str(hidden_rows))
	als.queue_free()
	await process_frame

func why_phones() -> void:
	var longest := ""
	for key: String in Settings.WHY:
		if Settings.WHY[key].length() > longest.length():
			longest = Settings.WHY[key]
	var g: Array = why_games().filter(func(x): return x[0] == "rr41")[0]
	for d in DEVICES:
		if d[3] != "phone":
			continue
		var logical := UIScale.logical_size(d[1], d[2] / 160.0)
		var pv := probe_view(logical)
		var s := why_settings(g)
		var sc := SettingsScreen.new()
		pv[1].add_child(sc)
		sc.setup(s, ConfigFile.new(), "user://check_profiles.cfg", {}, false)
		sc.set_level("advanced")
		sc.show_page(Settings.PAGE_COMMON)
		await settle_layout()
		var common: Node = sc.tabs.get_child(0)
		for letter in "ABCDEFGHIJL":
			var hd: Node = common.find_child("head_" + letter, true, false)
			if hd != null and hd.get_meta("open") == false:
				hd.pressed.emit()
		await settle_layout()
		var tags := find_all(common, "Button", []).filter(func(b): return b.name.begins_with("why_") and b.is_visible_in_tree())
		var out: Array = []
		for t in tags:
			var r: Rect2 = t.get_global_rect()
			if r.position.x < -0.5 or r.end.x > logical.x + 0.5:
				out.append(t.name)
			else:
				var card: Node = t.get_parent()
				while card != null and not str(card.name).begins_with("opt_"):
					card = card.get_parent()
				if card != null and not (card as Control).get_global_rect().grow(1.0).encloses(r):
					out.append(str(t.name) + " (row)")
		var stand: Node = common.find_child("opt_randomizer", true, false) # the label and the tag of the stand-in row never overlap
		var parts: Control = stand.get_child(0) if stand != null else null
		if parts == null or parts.get_child_count() != 2 or (parts.get_child(0) as Control).get_global_rect().intersects((parts.get_child(1) as Control).get_global_rect()):
			out.append("opt_randomizer")
		var dlg := Notices.open("D45", pv[1], {"title": "Option on Radical Red 4.1", "body": longest}, {})
		await settle_layout()
		var safe: Rect2 = SafeFrame.rect(logical)
		var pr: Rect2 = dlg.panel.get_global_rect()
		ok("why_tag_and_popup_fit_%s" % d[0], tags.size() >= 5 and out.is_empty() and safe.grow(0.5).encloses(pr), "%d tags, outside %s, popup %s in %s" % [tags.size(), out, pr, safe])
		clear_dialogs()
		pv[0].queue_free()
		await process_frame

# The sections inside the viewport on every device: nothing sticks out sideways, one column on a narrow page, two on a wide one,
# the cards of a section do not overlap
func settings_sections_layout() -> void:
	for d in DEVICES:
		var logical := UIScale.logical_size(d[1], d[2] / 160.0)
		var pv := probe_view(logical)
		var main = load("res://main.tscn").instantiate()
		pv[1].add_child(main)
		await settle_layout()
		main.cfg.erase_section("settings_ui")
		add_test_options(main.settings, 24)
		main._open_slot_settings()
		await settle_layout()
		var screen: Node = settings_screen_of(main)
		screen.show_page(Settings.PAGE_COMMON)
		var common: Node = screen.tabs.get_child(0)
		for letter in "ACDEFGHJ":
			if common.find_child("head_" + letter, true, false).get_meta("open") == false:
				common.find_child("head_" + letter, true, false).pressed.emit()
		await settle_layout()
		var cap: float = screen.MAX_WIDTH
		var bad := too_wide(screen, logical.x, cap, cap)
		ok("sections_%s_nothing_too_wide" % d[0], bad.is_empty(), str(bad))
		var sr: Rect2 = screen.get_global_rect()
		ok("sections_%s_screen_inside_the_viewport" % d[0], sr.position.x >= -0.5 and sr.end.x <= logical.x + 0.5 and sr.end.y <= logical.y + 0.5, "%s in %s" % [sr, logical])
		var body: GridContainer = common.find_child("body_E", true, false)
		var want := 2 if screen.pages[Settings.PAGE_COMMON].scroll.size.x >= screen.COLUMN_MIN * 2.0 else 1
		ok("sections_%s_columns" % d[0], body.columns == want, "%d columns, page %.0f wide" % [body.columns, screen.pages[Settings.PAGE_COMMON].scroll.size.x])
		var cards := body.get_children().filter(func(c): return c.visible)
		var overlap := false
		var outside := false
		for i in cards.size():
			var r: Rect2 = cards[i].get_global_rect()
			outside = outside or r.position.x < body.get_global_rect().position.x - 0.5 or r.end.x > body.get_global_rect().end.x + 0.5
			for j in range(i + 1, cards.size()):
				overlap = overlap or r.intersects(cards[j].get_global_rect().grow(-1.0))
		ok("sections_%s_cards_fit_and_do_not_overlap" % d[0], not overlap and not outside and cards.size() == 10, "%d cards" % cards.size())
		if d[3] == "tablet" and logical.x > logical.y:
			ok("sections_%s_two_columns_on_a_wide_tablet" % d[0], body.columns == 2, "%s screen %s scroll %s" % [logical, screen.size, screen.pages[Settings.PAGE_COMMON].scroll.size])
		ok("sections_%s_portrait_phone_one_column" % d[0], d[0] != "phone_portrait" and d[0] != "small_phone_portrait" or body.columns == 1)
		main.cfg.erase_section("settings_ui")
		pv[0].queue_free()
		await process_frame

# Every new key stores what it is given, reads it back from the cfg file, and clamps or refuses an out-of-range value
func u1f_device_options() -> void:
	var VideoPrefs := preload("res://video_prefs.gd")
	var AudioPrefs := preload("res://audio_prefs.gd")
	var kept_cfg := UiPrefs.cfg
	var kept_path := UiPrefs.path
	var path := "user://check_u1f.cfg"
	UiPrefs.cfg = ConfigFile.new()
	UiPrefs.path = path
	var rules := Settings.new()
	# [ui] and its neighbours: a value written is read back after a reload of the file
	UiPrefs.set_value("density", "compact")
	UiPrefs.set_value("date_format", "iso")
	UiPrefs.set_value("reduce_motion", true)
	UiPrefs.set_value("toast_secs", 6)
	UiPrefs.set_value("confirm_quit", false)
	ok("u1f_online_rooms_start_off", not UiPrefs.online_rooms())
	UiPrefs.set_value("online_rooms", true)
	UiPrefs.set_value("clipboard_code", false)
	UiPrefs.set_value("achievement_toasts", false)
	UiPrefs.set_value("default_profile", "relaxed")
	var back := ConfigFile.new()
	ok("u1f_ui_file_written", back.load(path) == OK)
	UiPrefs.cfg = back
	ok("u1f_ui_round_trip", UiPrefs.density() == "compact" and UiPrefs.date_format() == "iso" and UiPrefs.reduce_motion() and UiPrefs.toast_secs() == 6
		and not UiPrefs.confirm_quit() and not UiPrefs.clipboard_code() and UiPrefs.online_rooms() and not UiPrefs.achievement_toasts() and UiPrefs.default_profile() == "relaxed")
	ok("u1f_ui_sections", back.has_section_key("portal", "confirm_quit") and back.has_section_key("portal", "clipboard_code") and back.has_section_key("achievements", "toasts")
		and back.get_value("portal", "default_profile") == "relaxed")
	UiPrefs.set_value("toast_secs", 99)
	ok("u1f_toast_clamps_high", UiPrefs.toast_secs() == UiPrefs.TOAST_MAX)
	UiPrefs.set_value("toast_secs", -4)
	ok("u1f_toast_clamps_low", UiPrefs.toast_secs() == UiPrefs.TOAST_MIN)
	UiPrefs.set_value("density", "huge")
	UiPrefs.set_value("date_format", "klingon")
	UiPrefs.set_value("default_profile", "no_such_profile")
	ok("u1f_ui_choices_refuse_unknown", UiPrefs.density() == "comfortable" and UiPrefs.date_format() == "locale" and UiPrefs.default_profile() == "")
	ok("u1f_ui_rows_cover_ids", UiPrefs.rows(["density", "date_format", "reduce_motion", "toast_secs", "confirm_quit", "online_rooms", "clipboard_code", "achievement_toasts", "default_profile"]).size() == 9
		and UiPrefs.get_value("nope") == null)
	# the date as the lists write it
	var zone := int(Time.get_time_zone_from_system().get("bias", 0)) * 60 # the lists show the clock of the player's own place
	var stamp := 1794398400 - zone
	UiPrefs.set_value("date_format", "iso")
	ok("u1f_date_iso", UiPrefs.format_date(stamp) == "2026-11-11 12:00", UiPrefs.format_date(stamp))
	UiPrefs.set_value("date_format", "locale")
	var lang_was: String = Lang.code
	var may := 1779364800 - zone
	Lang.set_code("en")
	var en := UiPrefs.format_date(may)
	Lang.set_code("de")
	var de := UiPrefs.format_date(may)
	Lang.set_code(lang_was)
	ok("u1f_date_locale_order", en == "05/21/2026 12:00" and de == "21/05/2026 12:00", en + " / " + de)
	# [video]
	VideoPrefs.on_change = Callable()
	for e in VideoPrefs.catalog():
		ok("u1f_video_default_" + e.id, VideoPrefs.value(e.id) == e.default)
	VideoPrefs.set_value("scale", "fit")
	VideoPrefs.set_value("filter", "smooth")
	VideoPrefs.set_value("position", "centre")
	VideoPrefs.set_value("keep_screen_on", false)
	back = ConfigFile.new()
	back.load(path)
	UiPrefs.cfg = back
	ok("u1f_video_round_trip", VideoPrefs.value("scale") == "fit" and VideoPrefs.value("filter") == "smooth" and VideoPrefs.value("position") == "centre"
		and VideoPrefs.value("keep_screen_on") == false and back.get_value("video", "scale") == "fit")
	VideoPrefs.set_value("scale", "stretched")
	VideoPrefs.set_value("filter", 7)
	VideoPrefs.set_value("position", "")
	VideoPrefs.set_value("keep_screen_on", "yes")
	ok("u1f_video_refuses_out_of_range", VideoPrefs.value("scale") == VideoPrefs.default_scale() and VideoPrefs.value("filter") == "sharp" and VideoPrefs.value("position") == "top"
		and VideoPrefs.value("keep_screen_on") == true)
	var fired := [0]
	VideoPrefs.on_change = func(): fired[0] += 1
	VideoPrefs.set_value("filter", "smooth")
	ok("u1f_video_change_reaches_the_screen", fired[0] == 1)
	VideoPrefs.on_change = Callable()
	# [audio]
	ok("u1f_audio_defaults", AudioPrefs.value("mute_background") == true and AudioPrefs.value("mute_fast") == false)
	AudioPrefs.set_value("mute_background", false)
	AudioPrefs.set_value("mute_fast", true)
	back = ConfigFile.new()
	back.load(path)
	UiPrefs.cfg = back
	ok("u1f_audio_round_trip", AudioPrefs.value("mute_background") == false and AudioPrefs.value("mute_fast") == true and back.get_value("audio", "mute_fast") == true)
	AudioPrefs.set_value("mute_background", "maybe")
	ok("u1f_audio_refuses_non_bool", AudioPrefs.value("mute_background") == true)
	ok("u1f_audio_gate", AudioPrefs.gated(false, true) and not AudioPrefs.gated(false, false) and AudioPrefs.gated(true, false))
	ok("u1f_no_second_volume_or_fullscreen", AudioPrefs.catalog().all(func(e): return e.id != "volume") and VideoPrefs.catalog().all(func(e): return e.id != "fullscreen"))
	# touch and pad: round trip and clamps
	var tp := TouchPrefs.new()
	ok("u1f_haptic_ms_default", tp.value("haptic_ms") == TouchPad.HAPTIC_MS)
	tp.set_value("haptic_ms", 40)
	ok("u1f_haptic_ms_set", tp.value("haptic_ms") == 40)
	tp.set_value("haptic_ms", 5000)
	ok("u1f_haptic_ms_clamps_high", tp.value("haptic_ms") == 60)
	tp.set_value("haptic_ms", -3)
	ok("u1f_haptic_ms_clamps_low", tp.value("haptic_ms") == 5)
	var pad := Gamepad.new()
	pad.setup(ConfigFile.new(), "user://check_u1f_pad.cfg")
	ok("u1f_pad_defaults_are_the_old_constants", is_equal_approx(float(pad.value("menu_hold_s")), Gamepad.MENU_HOLD_S) and int(pad.value("listen_s")) == int(Gamepad.LISTEN_S)
		and is_equal_approx(float(pad.value("axis_on")) / 100.0, Gamepad.AXIS_ON) and is_equal_approx(float(pad.value("axis_assign")) / 100.0, Gamepad.AXIS_ASSIGN),
		"%s %s %s %s" % [pad.value("menu_hold_s"), pad.value("listen_s"), pad.value("axis_on"), pad.value("axis_assign")])
	for pair in [["menu_hold_s", 1.5, 1.5, 99.0, 2.0, 0.0, 0.4], ["listen_s", 10, 10, 500, 15, 0, 4], ["axis_on", 70, 70, 500, 90, 0, 30], ["axis_assign", 80, 80, 500, 90, 0, 40]]:
		pad.set_value(pair[0], pair[1])
		var good: bool = is_equal_approx(float(pad.value(pair[0])), float(pair[2]))
		pad.set_value(pair[0], pair[3])
		var high: bool = is_equal_approx(float(pad.value(pair[0])), float(pair[4]))
		pad.set_value(pair[0], pair[5])
		var low: bool = is_equal_approx(float(pad.value(pair[0])), float(pair[6]))
		ok("u1f_pad_" + pair[0] + "_stores_and_clamps", good and high and low, "%s %s %s" % [good, high, low])
	# the three rules: catalog entries with the ranges and defaults of lua/lib/rules.lua
	var fd := rules.entry("final_duel")
	var fd1 := rules.entry("final_duel_first_double")
	var hc := rules.entry("conv_heal_cooldown")
	ok("u1f_rules_defaults_match_lua", fd.default == true and fd1.default == true and rules.entry("final_duel_crown").default == true and int(hc.default) == 300 and int(hc.min) == 0 and int(hc.max) == 900 and int(hc.step) == 5)
	var hi: int = int(Settings.clamp_number(hc, 5000.0))
	var lo: int = int(Settings.clamp_number(hc, -50.0))
	ok("u1f_rules_clamp", hi == 900 and lo == 0, "%d %d" % [hi, lo])
	UiPrefs.cfg = kept_cfg
	UiPrefs.path = kept_path
	for p in [path, "user://check_u1f_pad.cfg"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(p))

# The new rows on their pages: drawn at Advanced, hidden below their level, and readable in the states they change (the compact spacing,
# a narrow phone width, a long translation): every row has a real size and none is wider than the screen
func u1f_rows_on_screens() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var pages := {"General": ["ui/density", "ui/date_format", "ui/reduce_motion", "ui/background", "ui/toast_secs", "ui/confirm_quit"], "Network": ["ui/clipboard_code"], "My game": ["ui/achievement_toasts"],
		"Sound and window": ["video/scale", "video/filter", "video/position", "video/keep_screen_on", "video/clips", "audio/mute_background", "audio/mute_fast"],
		"Controller": ["pad/menu_hold_s", "pad/listen_s", "pad/axis_on", "pad/axis_assign"], "Touch controls": ["touch/haptic_ms"]}
	var states := [["wide_comfortable", Vector2(1280, 720), "comfortable", "en"], ["wide_compact", Vector2(1280, 720), "compact", "en"], ["phone_comfortable", Vector2(390, 760), "comfortable", "en"],
		["phone_compact_german", Vector2(390, 760), "compact", "de"]]
	var lang_was: String = Lang.code
	for s in states:
		UiPrefs.set_value("density", s[2])
		Lang.set_code(s[3])
		var sc := SettingsScreen.new()
		sc.scope = SettingsScreen.SCOPE_GAME
		sc.setup(main.settings, ConfigFile.new(), "user://check_u1f_screen.cfg", {}, true, main.touch_prefs, main.gamepad, main.partner_prefs, main.overlay_prefs, main.extras_prefs, main.sound_prefs)
		sc.set_anchors_preset(Control.PRESET_TOP_LEFT)
		sc.size = s[1]
		main.add_child(sc)
		sc.set_level("advanced")
		await process_frame
		await process_frame
		var missing := []
		var odd := []
		for page in pages:
			sc.show_page(page)
			await process_frame
			await process_frame
			if page == "Network": # these screens are the ones opened inside a game
				ok("u1f_online_rooms_not_offered_in_a_game_" + s[0], _u1f_find_opt(sc, "ui/online_rooms") == null)
			for id in pages[page]:
				var n: Node = _u1f_find_opt(sc, id)
				if n == null or not n.visible:
					missing.append(id)
					continue
				var r: Rect2 = n.get_global_rect()
				if r.size.x < 40 or r.size.y < 20 or r.end.x > sc.get_global_rect().end.x + 1:
					odd.append("%s %s S: %s" % [id, r, sc.get_global_rect()])
		ok("u1f_rows_drawn_" + s[0], missing.is_empty(), "missing " + str(missing))
		ok("u1f_rows_readable_" + s[0], odd.is_empty(), "odd size " + str(odd))
		sc.set_level("basic")
		await process_frame
		sc.show_page("Sound and window")
		await process_frame
		var scale_row: Node = _u1f_find_opt(sc, "video/scale")
		var mute_fast: Node = _u1f_find_opt(sc, "audio/mute_fast")
		ok("u1f_levels_" + s[0], scale_row != null and scale_row.visible and (mute_fast == null or not mute_fast.visible))
		sc.show_page(sc.PAGE_EXTRAS)
		await process_frame
		var none: Control = sc.find_child("none_here", true, false)
		var hp: Node = _u1f_find_opt(sc, "extras/party_hp")
		var stats: Node = _u1f_find_opt(sc, "extras/stats")
		ok("u1f_extras_are_not_empty_at_the_first_level_" + s[0], hp != null and hp.is_visible_in_tree() and not stats.visible and not none.visible)
		none.find_child("show_advanced", true, false).pressed.emit()
		ok("u1f_extras_button_shows_them_" + s[0], sc.level == "advanced" and sc.level_pick.has_focus())
		await process_frame
		ok("u1f_extras_all_show_at_advanced_" + s[0], stats.visible and not none.visible)
		sc.queue_free()
		await process_frame
	Lang.set_code(lang_was)
	var out := SettingsScreen.new() # opened from the lobby: there the online rooms can be switched on, at the first level
	out.setup(main.settings, ConfigFile.new(), "user://check_u1f_screen.cfg", {}, false, main.touch_prefs, main.gamepad, main.partner_prefs, main.overlay_prefs, main.extras_prefs, main.sound_prefs)
	out.set_anchors_preset(Control.PRESET_TOP_LEFT)
	out.size = Vector2(1280, 720)
	main.add_child(out)
	out.show_page("Network")
	await process_frame
	await process_frame
	var rooms_row: Node = _u1f_find_opt(out, "ui/online_rooms")
	ok("u1f_online_rooms_offered_from_the_lobby", rooms_row != null and rooms_row.is_visible_in_tree())
	out.queue_free()
	await process_frame
	UiPrefs.set_value("density", "comfortable")
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://check_u1f_screen.cfg"))
	main.queue_free()
	await process_frame

# The three category volumes on the real Sound and window page (sound_prefs.gd): each slider moves its own bus and none of the other two or
# Master, the value is saved in [sound] of the cfg the screen was given, the game's player sends through the game bus, and the three rows read
# well in the five languages at the smallest window and the narrowest phone (no row clipped, none wider than the screen)
func sound_volumes_on_screen() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var ids := ["volume_game", "volume_ui", "volume_voice"]
	var buses := {"volume_game": "GameVol", "volume_ui": "UiVol", "volume_voice": "VoiceVol"}
	var names := ["Master", "GameVol", "UiVol", "VoiceVol"]
	var lang_was: String = Lang.code
	var first := true
	for code in Lang.CODES:
		Lang.set_code(code)
		for v in min_views():
			var cfg := ConfigFile.new()
			var sp := SoundPrefs.new()
			var sc := SettingsScreen.new()
			sc.scope = SettingsScreen.SCOPE_GAME
			sc.setup(main.settings, cfg, "user://check_sndvol_screen.cfg", {}, true, main.touch_prefs, main.gamepad, main.partner_prefs, main.overlay_prefs, main.extras_prefs, sp)
			sc.set_anchors_preset(Control.PRESET_TOP_LEFT)
			sc.size = v[1]
			main.add_child(sc)
			await process_frame
			await process_frame
			sc.show_page("Sound and window")
			await process_frame
			await process_frame
			var tag := "sndvol_%s_%s_" % [code, v[0]]
			var missing := []
			var bad := []
			for id in ids:
				var row: Node = _u1f_find_opt(sc, "sound/" + id)
				if row == null or not row.visible:
					missing.append(id)
					continue
				var r: Rect2 = row.get_global_rect()
				if r.size.x < 40 or r.size.y < 20 or r.end.x > sc.get_global_rect().end.x + 1 or not clipped(row).is_empty():
					bad.append("%s %s %s" % [id, r, str(clipped(row))])
			ok(tag + "rows_drawn_at_basic", missing.is_empty(), "missing " + str(missing))
			ok(tag + "rows_fit", bad.is_empty(), str(bad))
			if first:
				first = false
				sp.apply() # from these prefs, not from whatever level an earlier check left on Master
				for id in ids:
					var row: Node = _u1f_find_opt(sc, "sound/" + id)
					var slider: HSlider = row.find_child("ctl_" + id, true, false) if row != null else null
					var factory := 20 if id == "volume_game" else 100 # the game starts at 20 % (sound_prefs.gd)
					ok("sndvol_slider_exists_" + id, slider != null and slider.min_value == 0 and slider.max_value == 100 and slider.step == 5 and slider.value == factory)
					if slider == null:
						continue
					var before := {}
					for n in names:
						before[n] = AudioServer.get_bus_volume_db(AudioServer.get_bus_index(n))
					slider.value = 35
					await process_frame
					for n in names:
						var moved: bool = not is_equal_approx(before[n], AudioServer.get_bus_volume_db(AudioServer.get_bus_index(n)))
						ok("sndvol_%s_%s_%s" % [id, "moves" if n == buses[id] else "leaves", n], moved == (n == buses[id]), "%s %s" % [n, before[n]])
					ok("sndvol_%s_level" % id, absf(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(buses[id])) - SoundPrefs.volume_db(35)) < 0.01)
					ok("sndvol_%s_stored" % id, sp.value(id) == 35 and cfg.get_value("sound", id, -1) == 35, str(cfg.get_value("sound", id, -1)))
					for other in ids:
						if other != id:
							ok("sndvol_%s_keeps_%s" % [id, other], sp.value(other) == 100 and cfg.get_value("sound", other, 100) == 100)
					slider.value = 100
					await process_frame
					ok("sndvol_%s_back_to_100" % id, sp.value(id) == 100 and is_zero_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(buses[id]))))
			sc.queue_free()
			await process_frame
	Lang.set_code(lang_was)
	# the game's own player goes through the game bus, directly or behind a shell's seat bus
	main.set_audio_bus("")
	var chain := _bus_chain(main._player_bus())
	ok("sndvol_game_player_goes_through_game_bus", "GameVol" in chain and chain[-1] == "Master", str(chain))
	main.set_audio_bus("P1") # a shell's seat: P1 (made here as the shell makes it) sends to the game bus, the player's bus sends on to P1
	SoundPrefs.ensure_buses()
	AudioServer.add_bus()
	AudioServer.set_bus_name(AudioServer.bus_count - 1, "P1")
	AudioServer.set_bus_send(AudioServer.bus_count - 1, "GameVol")
	chain = _bus_chain(main._player_bus())
	ok("sndvol_shell_seat_goes_through_game_bus", "P1" in chain and "GameVol" in chain and chain[-1] == "Master", str(chain))
	AudioServer.remove_bus(AudioServer.get_bus_index("P1"))
	main.set_audio_bus("")
	# a phone added while the game already plays: the player moves to the seat's own bus, the one the phone mutes; a modified
	# game's sound never goes to the phone, so its player stays off that bus
	var phones: Node = preload("res://phone_control.gd").instance
	var seat_was: AudioStreamPlayer = main.audio_player
	var fake := AudioStreamPlayer.new()
	main.add_child(fake)
	main.audio_player = fake
	phones.servers.erase(preload("res://seats.gd").cur()) # the phone page's own rows leave one
	main.set_audio_bus("")
	ok("sndvol_no_phone_no_seat_bus", not str(fake.bus).begins_with("Seat"), str(fake.bus))
	phones.server(preload("res://seats.gd").cur())
	main._phone_bus()
	ok("sndvol_phone_mid_game_takes_the_seat_bus", str(fake.bus) == "Seat%d" % preload("res://seats.gd").cur(), str(fake.bus))
	ok("sndvol_modified_game_stays_on_this_device", not str(main._player_bus(false)).begins_with("Seat"), main._player_bus(false))
	phones.servers.erase(preload("res://seats.gd").cur())
	main.audio_player = seat_was
	fake.queue_free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://check_sndvol_screen.cfg"))
	main.queue_free()
	await process_frame

# The buses a sound passes from `bus` to the end, by name (a send that does not exist ends the chain at "<lost>")
func _bus_chain(bus: String) -> Array:
	var out := []
	var n := bus
	while n != "Master" and out.size() < 8:
		var i := AudioServer.get_bus_index(n)
		if i < 0:
			out.append("<lost>")
			return out
		out.append(n)
		n = str(AudioServer.get_bus_send(i))
	out.append("Master")
	return out

func _u1f_find_opt(node: Node, id: String) -> Node:
	if node.has_meta("opt_id") and node.get_meta("opt_id") == id:
		return node
	for c in node.get_children():
		var f := _u1f_find_opt(c, id)
		if f != null:
			return f
	return null


# ---- the portal's look (ui_theme.gd, pixel_font.gd, backdrop.gd, safe_frame.gd) ---------------------------------------------

func choice_dialog_checks() -> void:
	Gamepad.ensure_ui_events()
	ChoiceDialog.reset()
	for v in [["compact", Vector2(412, 892)], ["medium", Vector2(700, 900)], ["expanded", Vector2(900, 700)], ["large", Vector2(1280, 800)], ["sideways", Vector2(900, 400)]]:
		var tag: String = v[0]
		var view: Vector2 = v[1]
		var pv := probe_view(view)
		var owner_node := Control.new()
		pv[1].add_child(owner_node)
		var log := []
		var d = UI.choice("Delete it?", "It cannot be undone.", [
			{"text": "Delete", "kind": "danger", "name": "ok", "on": func(): log.append("ok")},
			{"text": "Cancel", "cancel": true, "name": "cancel", "on": func(): log.append("cancel")},
		], {"name": "t_dialog", "owner": owner_node})
		await settle_layout()
		var safe: Rect2 = SafeFrame.rect(view)
		var panel: Control = d.panel
		var pr := panel.get_global_rect()
		ok("dialog_%s_is_showing" % tag, dlg_named("t_dialog") == d and d.get_viewport() == pv[0])
		ok("dialog_%s_scrim_covers_and_eats_input" % tag, d.scrim.get_global_rect().size.is_equal_approx(view) and d.scrim.mouse_filter == Control.MOUSE_FILTER_STOP and d.mouse_filter == Control.MOUSE_FILTER_STOP
			and d.scrim.color.a > 0.5 and d.scrim.color.a < 0.7)
		var want_w := minf(560.0, safe.size.x)
		ok("dialog_%s_panel_width" % tag, pr.size.x <= 560.5 and absf(pr.size.x - want_w) < 1.0, "%.1f want %.1f" % [pr.size.x, want_w])
		ok("dialog_%s_inside_the_safe_frame" % tag, safe.grow(0.5).encloses(pr), "%s in %s" % [pr, safe])
		var bo: Button = d.buttons[0]
		var bc: Button = d.buttons[1]
		ok("dialog_%s_buttons_are_56_units" % tag, bo.size.y >= 55.5 and bc.size.y >= 55.5, "%.1f %.1f" % [bo.size.y, bc.size.y])
		if tag == "compact":
			ok("dialog_%s_buttons_stacked_primary_on_top" % tag, absf(bo.global_position.x - bc.global_position.x) < 0.5 and bo.global_position.y < bc.global_position.y
				and bo.size.x > pr.size.x * 0.7)
		else:
			ok("dialog_%s_buttons_in_a_row_primary_right" % tag, absf(bo.global_position.y - bc.global_position.y) < 0.5 and bo.global_position.x > bc.global_position.x
				and bo.get_global_rect().end.x > pr.end.x - 40.0)
		ok("dialog_%s_danger_focus_starts_on_cancel" % tag, d.start_index() == 1 and bc.has_focus() and not bo.has_focus())
		# back, Esc and B do the cancel action
		var esc := InputEventAction.new()
		esc.action = "ui_cancel"
		esc.pressed = true
		d._input(esc)
		await process_frame
		ok("dialog_%s_esc_cancels" % tag, log == ["cancel"] and dlg_named("t_dialog") == null)
		var b_ev := InputEventJoypadButton.new()
		Gamepad.apply_ui_buttons(Gamepad.default_map("position"))
		b_ev.button_index = int(Gamepad.default_map("position").B.split(":")[1]) # the menus' back is the pad's GBA B
		b_ev.pressed = true
		ok("dialog_pad_b_is_ui_cancel", b_ev.is_action("ui_cancel"))
		d = UI.choice("Apply?", "", [
			{"text": "Apply", "kind": "primary", "name": "ok", "on": func(): log.append("apply")},
			{"text": "No", "cancel": true, "name": "cancel"},
		], {"name": "t_dialog", "owner": owner_node})
		await settle_layout()
		ok("dialog_%s_primary_focus_starts_on_the_primary" % tag, d.start_index() == 0 and (d.buttons[0] as Button).has_focus())
		ok("dialog_%s_back_cancels" % tag, UI.dialog_back() and dlg_named("t_dialog") == null and log == ["cancel"])
		pv[0].queue_free()
		await process_frame
	# one primary or danger only
	var pv2 := probe_view(Vector2(900, 700))
	var o2 := Control.new()
	pv2[1].add_child(o2)
	var d2 = UI.choice("Two mains", "x", [{"text": "A", "kind": "primary"}, {"text": "B", "kind": "danger"}, {"text": "C", "cancel": true}], {"owner": o2})
	await settle_layout()
	var kinds: Array = d2.buttons.map(func(b): return b.theme_type_variation)
	ok("dialog_one_main_action_only", kinds == [&"PrimaryButton", &"", &""] or kinds == ["PrimaryButton", "", ""], str(kinds))
	d2.cancel()
	# a "..." menu: the danger action goes after the others, before Cancel, stacked or in a row; a question keeps it as the main answer
	for size in [Vector2(400, 860), Vector2(1400, 800)]:
		var pvm := probe_view(size)
		var om := Control.new()
		pvm[1].add_child(om)
		for menu in [true, false]:
			var dm = UI.choice("Menu", "", [{"text": "Open"}, {"text": "Delete", "kind": "danger"}, {"text": "Copy"}, {"text": "Cancel", "cancel": true}], {"owner": om, "menu": menu})
			await settle_layout()
			var order: Array = dm.buttons[0].get_parent().get_children().map(func(b): return b.text)
			if menu:
				ok("dialog_menu_danger_is_last_%d" % size.x, order == ["Open", "Copy", "Delete", "Cancel"] and dm.start_index() == 3, str(order))
			else:
				ok("dialog_question_danger_is_the_answer_%d" % size.x, order[0 if dm._stacked else -1] == "Delete", str(order))
			dm.cancel()
			await settle_layout()
		pvm[0].queue_free()
		await process_frame
	# a long menu on a wide screen: two columns of one width, delete and Cancel on the last row; the panel grows for a longer text, and texts too long for that go in rows
	for n in [4, 5]:
		var pvl := probe_view(Vector2(1400, 800))
		var ol := Control.new()
		pvl[1].add_child(ol)
		for tail: String in ["", " with a text of some length", " with a text much longer than half of the widest one"]:
			var long := tail.length() > 40
			var acts: Array = range(n).map(func(i): return {"text": "Thing %d%s" % [i, tail]})
			acts.append_array([{"text": "Delete", "kind": "danger"}, {"text": "Cancel", "cancel": true}])
			var dl = UI.choice("Menu", "", acts, {"owner": ol, "menu": true})
			await settle_layout()
			var bs: Array = dl.buttons
			var pan: Rect2 = dl.panel.get_global_rect()
			if long:
				ok("dialog_long_menu_%d_long_texts_stay_inside" % n, pan.size.x <= 560.5 and bs.all(func(b): return pan.encloses(b.get_global_rect())), str(pan))
			else:
				ok("dialog_long_menu_%d_%d_two_even_columns" % [n, tail.length()], bs.all(func(b): return absf(b.size.x - bs[0].size.x) < 1.0) and absf(bs[0].global_position.y - bs[1].global_position.y) < 0.5 and pan.size.x <= (560.5 if tail == "" else 760.5) and bs.all(func(b): return pan.encloses(b.get_global_rect())), str(pan) + str(bs.map(func(b): return b.get_global_rect())))
				ok("dialog_long_menu_%d_%d_delete_and_cancel_close_it" % [n, tail.length()], absf(bs[n].global_position.y - bs[n + 1].global_position.y) < 0.5 and bs[n].global_position.x < bs[n + 1].global_position.x and bs[n].global_position.y > bs[n - 1].global_position.y, str(bs.map(func(b): return b.get_global_rect())))
			dl.cancel()
			await settle_layout()
		pvl[0].queue_free()
		await process_frame
	# eight answers with texts too long for two columns, on a television: a list, never one row across the screen
	var pvt := probe_view(Vector2(1920, 1080))
	var ot := Control.new()
	pvt[1].add_child(ot)
	var many: Array = range(7).map(func(i): return {"text": "Thing %d with a text much longer than half of it" % i if i == 0 else "Thing %d" % i})
	many.append({"text": "Cancel", "cancel": true})
	for menu in [true, false]:
		var dt = UI.choice("Menu", "", many, {"owner": ot, "menu": menu})
		await settle_layout()
		var w: float = dt.panel.size.x
		ok("dialog_many_answers_never_one_row_menu_%s" % menu, w <= 760.5 and absf(dt.buttons[0].global_position.y - dt.buttons[7].global_position.y) > 40.0, "%.0f wide" % w)
		dt.cancel()
		await settle_layout()
	pvt[0].queue_free()
	await process_frame
	# a notice: one button, back presses it
	var seen := []
	var d3 = UI.choice("", "Something happened.", [{"text": "Accept", "kind": "primary", "on": func(): seen.append("seen")}], {"name": "notice", "owner": o2})
	await settle_layout()
	ok("dialog_notice_has_no_title_row", d3.title_label == null and d3.buttons.size() == 1 and (d3.buttons[0] as Button).has_focus())
	ok("dialog_notice_back_presses_ok", UI.dialog_back() and seen == ["seen"] and dlg_named("notice") == null)
	var d3b = UI.choice("", "Something else happened.", [], {"name": "notice_default", "owner": o2}) # no action given: the one button says OK (UI3c, was Accept)
	await settle_layout()
	ok("dialog_notice_default_button_says_ok", d3b.buttons.size() == 1 and (d3b.buttons[0] as Button).text == Lang.t("OK"), str(d3b.buttons.map(func(b): return b.text)))
	d3b.cancel()
	await settle_layout()
	# the queue: the second waits for the first
	var q1 = UI.choice("First", "", [{"text": "One", "kind": "primary", "name": "ok"}], {"name": "q1", "owner": o2})
	var q2 = UI.choice("Second", "", [{"text": "Two", "kind": "primary", "name": "ok"}], {"name": "q2", "owner": o2})
	await settle_layout()
	ok("dialog_queue_second_waits", dlg_named("q1") != null and dlg_named("q2") == null and not q2.is_inside_tree() and ChoiceDialog.pending().size() == 2)
	q1.confirm()
	await settle_layout()
	ok("dialog_queue_second_shows_after_the_first", dlg_named("q1") == null and dlg_named("q2") != null and q2.is_inside_tree())
	q2.confirm()
	await settle_layout()
	ok("dialog_queue_empties", ChoiceDialog.pending().is_empty())
	# an action may open the next dialog
	var chain := []
	UI.choice("A", "", [{"text": "Go", "kind": "primary", "on": func():
		chain.append("a")
		UI.choice("B", "", [{"text": "Done", "kind": "primary"}], {"name": "chained", "owner": o2})}], {"name": "first", "owner": o2})
	await settle_layout()
	dlg_named("first").confirm()
	await settle_layout()
	ok("dialog_action_can_open_the_next", chain == ["a"] and dlg_named("chained") != null)
	dlg_named("chained").confirm()
	await settle_layout()
	# details: the extra button copies the raw reason
	var d4 = UI.choice("Failed", "It did not work.", [{"text": "Close", "kind": "primary", "cancel": true}], {"name": "det", "details": "reason=42", "owner": o2})
	await settle_layout()
	ok("dialog_details_button", d4.details_button != null and d4.details_button.is_visible_in_tree() and d4.details_button.size.y >= 55.5)
	d4.details_button.pressed.emit()
	ok("dialog_details_copies_the_reason", not DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD) or DisplayServer.clipboard_get() == "reason=42")
	d4.cancel()
	# a long body scrolls inside half the window's height
	var long_body := "line of text that wraps. ".repeat(120)
	var d5 = UI.choice("Long", long_body, [{"text": "Close", "kind": "primary", "cancel": true}], {"name": "long", "owner": o2})
	await settle_layout()
	await settle_layout()
	ok("dialog_long_body_scrolls_in_half_the_window", d5._scroll.size.y <= 700.0 * 0.5 + 1.0 and d5._scroll.size.y > 100.0 and d5.panel.get_global_rect().size.y < 700.0, str(d5._scroll.size.y))
	d5.cancel()
	var gone := []
	var o3 := Control.new()
	pv2[1].add_child(o3)
	UI.choice("Bye", "", [{"text": "Go", "kind": "primary", "on": func(): gone.append(1)}], {"name": "orphan", "owner": o3})
	await settle_layout()
	o3.free()
	await settle_layout()
	ok("dialog_owner_leaving_dismisses_it", dlg_named("orphan") == null and gone.is_empty() and ChoiceDialog.pending().is_empty())
	# a cutout: the panel stays inside the safe frame
	SafeFrame.probe = [60, 40, 80, 50]
	var d6 = UI.choice("Cut", "A body.", [{"text": "Go", "kind": "primary"}, {"text": "No", "cancel": true}], {"name": "cut", "owner": o2})
	await settle_layout()
	var sr: Rect2 = SafeFrame.rect(Vector2(900, 700))
	ok("dialog_inside_a_cutout", sr.grow(0.5).encloses(d6.panel.get_global_rect()), "%s %s" % [d6.panel.get_global_rect(), sr])
	d6.cancel()
	SafeFrame.probe = []
	pv2[0].queue_free()
	await process_frame
	# no stock dialog is left in the portal's scripts (UI3a moved them all)
	var stock := []
	for f in DirAccess.get_files_at("res://"):
		if f.ends_with(".gd"):
			var txt := FileAccess.get_file_as_string("res://" + f)
			if txt.contains("ConfirmationDialog.new") or txt.contains("AcceptDialog.new"):
				stock.append(f)
	ok("no_stock_dialog_left", stock.is_empty(), str(stock))
	ChoiceDialog.reset()

# UI3a: the controller toast has the toast style, is at most 560 units wide and sits inside the safe frame, on a phone and on a
# tablet, with and without a cutout, and its long text wraps.
func controller_toast_checks() -> void:
	for v in [["compact", Vector2(360, 800)], ["large", Vector2(1280, 800)], ["sideways", Vector2(800, 360)]]:
		for cut in [[], [60, 40, 80, 50]]:
			SafeFrame.probe = cut
			var tag := "%s%s" % [v[0], "_cutout" if cut.size() == 4 else ""]
			var pv := probe_view(v[1])
			var g := Gamepad.new()
			pv[1].add_child(g)
			await process_frame
			g.add_device(3, "A controller with a rather long name to make the toast wrap onto more lines", "guid-toast")
			await settle_layout()
			var tp: PanelContainer = g.toast_panel
			var r := tp.get_global_rect()
			var safe := SafeFrame.rect(v[1])
			var sb := tp.get_theme_stylebox("panel") as StyleBoxFlat
			ok("toast_%s_style" % tag, sb != null and sb.get_corner_radius(CORNER_TOP_LEFT) == UITheme.Tokens.RADIUS and sb.bg_color.a > 0.9 and sb.get_border_width(SIDE_LEFT) >= 1)
			ok("toast_%s_at_most_560_wide" % tag, r.size.x <= 560.5, str(r))
			ok("toast_%s_inside_the_safe_frame" % tag, safe.grow(0.5).encloses(r), "%s in %s" % [r, safe])
			ok("toast_%s_wraps_and_is_centred" % tag, r.size.y > 50.0 and absf((r.position.x + r.end.x) * 0.5 - (safe.position.x + safe.end.x) * 0.5) < 1.0, str(r))
			ok("toast_%s_lets_input_through" % tag, tp.mouse_filter == Control.MOUSE_FILTER_IGNORE and g._toast.mouse_filter == Control.MOUSE_FILTER_IGNORE)
			g.remove_device(3)
			pv[0].queue_free()
			await process_frame
	SafeFrame.probe = []

func look_ui3a() -> void:
	var th := UITheme.build()
	ok("type_heading_is_32", th.get_font_size("font_size", "HeadingLabel") == 32)
	ok("type_title_is_48", th.get_font_size("font_size", "TitleLabel") == 48)
	ok("type_body_stays_16", th.get_font_size("font_size", "DimLabel") == 16 and th.default_font_size == 16)
	for pair in [["Button", "focus"], ["PrimaryButton", "focus"], ["DangerButton", "focus"], ["CheckBox", "focus"], ["CheckButton", "focus"], ["LineEdit", "focus"], ["TextEdit", "focus"], ["TabContainer", "tab_focus"]]:
		var sb := th.get_stylebox(pair[1], pair[0]) as StyleBoxFlat
		var w := UITheme.focus_width()
		var ring_ok := not sb.draw_center and sb.border_width_left == w and sb.border_width_top == w and sb.border_color.a > 0.99
		var gap_ok := sb.expand_margin_left == w + 2 and sb.expand_margin_top == w + 2 and sb.expand_margin_right == w + 2 and sb.expand_margin_bottom == w + 2
		ok("focus_%s_is_a_ring_outside_with_a_gap" % pair[0], ring_ok and gap_ok, "%s %s" % [sb.border_width_left, sb.expand_margin_left])
	var pv := probe_view(Vector2(412, 892))
	var cb := CheckBox.new()
	cb.text = "An option"
	var cb2 := CheckBox.new()
	cb2.text = "An option with a longer name than the other"
	pv[1].add_child(cb)
	pv[1].add_child(cb2)
	await settle_layout()
	ok("checkbox_row_is_at_least_52_units", cb.get_combined_minimum_size().y >= 52.0 and cb.size.y >= 52.0 and cb2.size.y >= 52.0, "%.1f %.1f" % [cb.size.y, cb2.size.y])
	var fb := th.get_stylebox("focus", "CheckBox")
	ok("checkbox_focus_covers_the_row", cb.get_theme_stylebox("focus") == fb)
	var open_t := UITheme.chevron(true)
	var shut_t := UITheme.chevron(false)
	ok("chevron_open_points_down_closed_points_right", open_t.get_width() > open_t.get_height() and shut_t.get_height() > shut_t.get_width()
		and open_t != shut_t and UITheme.chevron(true) == open_t)
	pv[0].queue_free()
	await process_frame

func settings_authority() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var core := FakeCore.new()
	main.core = core
	main.touch = true
	main._game_screen()
	var shared := {"capture": "free", "exp": "original", "legendaries": "each", "free_mode": false}

	# the host: a badge with the number of requests, each one in the Menu with Accept and Reject
	ok("badge_hidden_without_requests", not main.menu_badge.visible)
	main._on_status(status_line(true, {"guest": false, "shared": shared, "reqs": [{"id": 3, "k": "capture", "v": "one"}], "mine": []}))
	ok("badge_counts_the_requests", main.menu_badge.visible and main.menu_badge.text == "1", main.menu_badge.text)
	main._on_status(status_line(true, {"guest": false, "shared": shared, "reqs": [{"id": 3, "k": "capture", "v": "one"}, {"id": 4, "k": "free_mode", "v": true}], "mine": []}))
	ok("badge_counts_two", main.menu_badge.text == "2")
	main._fill_menu()
	ok("u2f_menu_has_one_requests_row_with_the_count", main.menu_box.find_child("requests_row", true, false) != null and find_all(main.menu_box.find_child("requests_row", true, false), "Label", []).any(func(l): return l.text == "2")
		and buttons_named(main.menu_box, "Accept").is_empty(), "no card and no buttons on the first page")
	main._open_requests_page()
	var texts: Array = find_all(main.menu_box, "Label", []).map(func(l): return l.text)
	ok("menu_lists_each_request", texts.has("Capture with two wild Pokémon: from Free to 4th-generation rule") and texts.has("Story: from Together to Individual")
		and texts.has("Requests from your partner (2)"), str(texts))
	ok("menu_has_accept_and_reject", buttons_named(main.menu_box, "Accept").size() == 2 and buttons_named(main.menu_box, "Reject").size() == 2)
	buttons_named(main.menu_box, "Accept")[0].pressed.emit()
	ok("accept_applies_and_tells_the_client", core.lua.back() == "coop.client:answer_request(3, true)" and main.settings.values.capture == "one", str(core.lua))
	ok("accept_is_kept_in_the_hosts_settings", ConfigFile.new().load(main.config_path) == OK and main.menu_badge.text == "1")
	buttons_named(main.menu_box, "Reject")[0].pressed.emit()
	ok("reject_changes_nothing", core.lua.back() == "coop.client:answer_request(4, false)" and main.settings.values.free_mode == false and not main.menu_badge.visible, str(core.lua))
	main._on_status(status_line(false, {"guest": true, "shared": shared, "reqs": [{"id": 9, "k": "exp", "v": "half"}], "mine": []}))
	ok("a_guest_has_no_badge", not main.menu_badge.visible)
	# the "wait for both" dialogue mode: "..." over the game while this player waits for the partner's press
	var st_wait := status_line(false, {"guest": true, "shared": shared, "reqs": [], "mine": []})
	st_wait["waiting"] = true
	main._on_status(st_wait)
	main._update_wait_dots()
	ok("waiting_shows_the_dots", main.wait_dots.visible and main.wait_dots.text.begins_with("."), main.wait_dots.text)
	st_wait["waiting"] = false
	main._on_status(st_wait)
	main._update_wait_dots()
	ok("the_dots_go_with_the_partners_press", not main.wait_dots.visible)

	# the guest: the host's real values, a change is only a request, pending until answered
	main.settings.values.capture = "free" # the guest's own preference: not what the screen shows
	var host_view := {"guest": true, "shared": {"capture": "one", "exp": "original", "legendaries": "each", "free_mode": false}, "reqs": [], "mine": []}
	main._on_status(status_line(false, host_view))
	main._fill_menu()
	ok("menu_has_settings_button", button(main.menu_box, "Settings") != null)
	button(main.menu_box, "Settings").pressed.emit()
	await process_frame
	var gs: Node = main.game_settings
	ok("game_settings_opens", gs != null and gs.in_game and gs.is_guest() and not main.menu.visible)
	var opts := common_opts(gs.tabs.get_child(0))
	ok("guest_sees_the_hosts_values", opts[0].selected == 1 and main.settings.values.capture == "free", "selected %d" % opts[0].selected)
	opts[1].select(1)
	opts[1].item_selected.emit(1)
	ok("guest_change_is_a_request", core.lua.back() == 'coop.client:request_rule("exp", "half")' and main.settings.values.exp == "original", str(core.lua.back()))
	ok("guest_change_is_not_saved", ConfigFile.new().load(main.config_path) == OK and main.settings.for_client().rules.exp == "original")
	var pending := {"guest": true, "shared": host_view.shared, "reqs": [], "mine": [{"id": 1, "k": "exp", "v": "half"}]}
	main._on_status(status_line(false, pending))
	await process_frame
	opts = common_opts(gs.tabs.get_child(0))
	var notes: Array = find_all(gs.tabs.get_child(0), "Label", []).map(func(l): return l.text)
	ok("guest_sees_pending", notes.any(func(t): return t.contains("Pending") and t.contains("Half")) and opts[1].selected == 0, str(notes))
	var answered := {"guest": true, "shared": host_view.shared, "reqs": [], "mine": [], "answer": {"n": 1, "k": "exp", "v": "half", "ok": false}}
	main._on_status(status_line(false, answered))
	await process_frame
	notes = find_all(gs.tabs.get_child(0), "Label", []).map(func(l): return l.text)
	ok("guest_told_of_a_rejection", main.notice.text == "The host rejected: Experience (Half)" and not notes.any(func(t): return t.contains("Pending")), main.notice.text)
	answered = {"guest": true, "shared": host_view.shared, "reqs": [], "mine": [], "answer": {"n": 2, "k": "capture", "v": "free", "ok": true}}
	main._on_status(status_line(false, answered))
	# the settings page is over the bubble: the second notice waits for the first one to go
	ok("the_acceptance_waits_behind_the_rejection", main.notice.text.begins_with("The host rejected"), main.notice.text)
	main.panels_ctl._dismiss_notice()
	ok("guest_told_of_an_acceptance", main.notice.text.begins_with("The host accepted"), main.notice.text)
	var locked_view := {"guest": true, "shared": host_view.shared, "mine": [], "modified": 2,
		"reqs": [{"id": 7, "k": "permadeath", "v": true, "lock": true}, {"id": 8, "k": "exp", "v": "half"}]}
	main._on_status(status_line(false, locked_view))
	ok("guest_answers_the_hosts_locked_rule", main._requests().size() == 1 and main._requests()[0].k == "permadeath")
	ok("modified_mark_in_the_common_note", gs._common_note().contains("MODIFIED (2 Challenge rule changes"), gs._common_note())
	# NIGHT-avisos: a profile applied mid-game by the host is ONE request that lists the rules: one row, one Accept, answered as a whole
	var batch_items := [{"k": "permadeath", "v": true}, {"k": "first_encounter", "v": true}, {"k": "dupes_clause", "v": true}]
	var batch_view := {"guest": true, "shared": host_view.shared, "mine": [], "reqs": [{"id": 11, "k": "permadeath", "v": true, "lock": true, "items": batch_items}]}
	for k in ["permadeath", "first_encounter", "dupes_clause"]:
		main.settings.values[k] = false
	main._on_status(status_line(false, batch_view))
	main._fill_menu()
	main._open_requests_page()
	var batch_texts: Array = find_all(main.menu_box, "Label", []).map(func(l): return l.text)
	ok("batch_request_is_one_row", main._requests().size() == 1 and buttons_named(main.menu_box, "Accept").size() == 1
		and batch_texts.any(func(t): return t.begins_with("Your partner asks to change 3 rules together:") and t.contains("Permadeath")), str(batch_texts))
	buttons_named(main.menu_box, "Accept")[0].pressed.emit()
	ok("batch_accept_applies_every_rule_with_one_answer", core.lua.back() == "coop.client:answer_request(11, true)" and main.settings.values.permadeath == true
		and main.settings.values.first_encounter == true and main.settings.values.dupes_clause == true, str(core.lua.back()))
	for k in ["permadeath", "first_encounter", "dupes_clause"]:
		main.settings.values[k] = false
	main._on_status(status_line(false, answered))
	main.settings.values.free_mode = false
	var refused := {"guest": false, "shared": host_view.shared, "reqs": [], "mine": [], "refused": {"n": 1, "k": "free_mode", "v": true, "why": "Reunite first: your stories differ"}}
	main.notice_held.clear()
	main.panels_ctl._dismiss_notice()
	main._on_status(status_line(true, refused))
	ok("refused_change_goes_back", main.settings.values.free_mode == true and main.notice.text == "Reunite first: your stories differ", main.notice.text)
	main.settings.values.free_mode = false
	main._on_status(status_line(true, refused))
	ok("refused_change_undone_once", main.settings.values.free_mode == false)
	for k in ["permadeath", "first_encounter", "dupes_clause"]:
		main.settings.values[k] = true
	var batch := {"guest": false, "shared": host_view.shared, "reqs": [], "mine": [], "refused": {"n": 4, "k": "dupes_clause", "v": false, "why": "Asked",
		"log": [{"n": 1, "k": "free_mode", "v": true}, {"n": 2, "k": "permadeath", "v": false}, {"n": 3, "k": "first_encounter", "v": false}, {"n": 4, "k": "dupes_clause", "v": false}]}}
	main._on_status(status_line(true, batch))
	ok("refused_batch_each_goes_back", not main.settings.values.permadeath and not main.settings.values.first_encounter and not main.settings.values.dupes_clause
		and main.settings.values.free_mode == false, "%s %s %s" % [main.settings.values.permadeath, main.settings.values.first_encounter, main.settings.values.dupes_clause])
	# a personal setting stays personal: the guest changes their own at once and nobody is asked
	var cbs := find_all(gs.tabs.get_child(1), "CheckBox", [])
	cbs[0].button_pressed = true
	cbs[0].toggled.emit(true)
	ok("personal_setting_applies_to_the_guest_at_once", main.settings.values.repel == true and core.lua.back().begins_with("coop.client.options ="), str(core.lua.back()))
	ok("personal_setting_asks_nobody", not core.lua.back().contains("request_rule"))
	main._toggle_menu() # Esc inside the settings: back to the game
	await process_frame
	ok("game_settings_close_on_esc", main.game_settings == null)

	# alone (or the host): the shared setting is applied straight away
	main._on_status({"in_room": false, "settings": {"guest": false, "shared": shared, "reqs": [], "mine": []}})
	main._open_game_settings()
	await process_frame
	opts = common_opts(main.game_settings.tabs.get_child(0))
	ok("alone_shows_own_values", not main.game_settings.is_guest() and opts[0].selected == 0)
	opts[0].select(1)
	opts[0].item_selected.emit(1)
	ok("alone_applies_at_once", core.lua.back() == 'coop.client:set_rule("capture", "one")' and main.settings.values.capture == "one", str(core.lua.back()))
	main.game_settings._change("own_text_speed", "fast")
	ok("personal_rule_applies_at_once", core.lua.back() == 'coop.client:set_rule("own_text_speed", "fast")' and main.settings.values.own_text_speed == "fast", str(core.lua.back()))
	main.game_settings._change("own_text_auto", 3)
	ok("personal_number_rule_applies_at_once", core.lua.back() == 'coop.client:set_rule("own_text_auto", 3)', str(core.lua.back()))
	main.game_settings._change("repel", true)
	ok("convenience_still_goes_by_options", core.lua.back().begins_with("coop.client.options ="), str(core.lua.back()))
	# a level this game limits goes out as the level it plays, as at the game's start (Settings.for_client): FireRed's Easy is Original
	var scoped: Array = main.settings.scopes
	main.settings.scopes = Settings.scope_of("BPRE", "")
	main.panels_ctl._apply_change("ai_level", "easy")
	ok("limited_level_applies_as_played", core.lua.has('coop.client:set_rule("ai_level", "original")') and not core.lua.has('coop.client:set_rule("ai_level", "easy")'), str(core.lua))
	main.panels_ctl._ask_host("ai_level", "easy")
	ok("limited_level_asked_as_played", core.lua.back() == 'coop.client:request_rule("ai_level", "original")', str(core.lua.back()))
	main.settings.scopes = scoped
	main._close_game_settings()
	main.game.queue_free()
	main.core = null
	main.queue_free()
	await process_frame


# A settings screen over a Settings of its own, in the tree and drawn
# Every label's, button's and text field's words under a node, joined (does the scene say a given thing)
func scene_text(n: Node) -> String:
	var out := ""
	if n is Label or n is Button:
		out += n.text + "\n"
	elif n is TextEdit:
		out += n.text + "\n"
	for c in n.get_children():
		out += scene_text(c)
	return out

func profiles_logic() -> void:
	var s := Settings.new()
	var shown := func(e): return s.values[e.id]
	ok("profiles_listed", Profiles.available(false).map(func(p): return p.id) == ["original", "recommended", "relaxed", "challenge", "nuzlocke", "hardcore_nuzlocke", "soul_link", "soul_link_random", "soul_link_encounters", "randomlocke", "monolocke",
		"super_nuzlocke", "cagelocke", "ironmon_standard", "ironmon_ultimate", "ironmon_kaizo", "ironmon_survival", "rnd_classic", "rnd_chaos", "rnd_nuzlocke", "rnd_scaled", "easy", "hard"],
		str(Profiles.available(false).map(func(p): return p.id)))
	ok("profiles_cheat_ones_only_with_cheat_mode", Profiles.available(true).size() == 25 and Profiles.available(true).filter(func(p): return p.get("cheats", false)).size() == 2)
	for hid in ["rr41"]:
		var hl: Array = preload("res://rom_hacks.gd").HACKS.filter(func(h): return h.id == hid)[0].get("lacks", [])
		var ids := Profiles.available(false, hl, true).map(func(p): return p.id)
		ok("profiles_randomizer_hidden_" + hid, not ids.has("randomlocke") and not ids.has("soul_link_random") and RND_PRESETS.all(func(id): return not ids.has(id)) and ids.has("nuzlocke") and ids.has("soul_link") and not ids.has("soul_link_encounters") and ids.size() == 16, str(ids))
		var hs := Settings.new()
		hs.lacks = hl
		hs.scopes = Settings.scope_of("BPRE", hid)
		var hshown := func(e): return hs.values[e.id]
		var sn := Profiles.plan(hs, Profiles.values_of(hs, "super_nuzlocke"), hshown, false, false)
		var want_why: String = "turn on the mod's randomizer first"
		ok("profile_skips_lacked_" + hid, not sn.changes.any(func(c): return str(c.id).begins_with("rnd_")) and sn.skipped.any(func(k): return k.id == "rnd_wild" and k.why == want_why) and sn.changes.any(func(c): return c.id == "lives"),
			"changes %s skipped %s" % [str(sn.changes.map(func(c): return c.id)), str(sn.skipped)])
	var rec := Profiles.plan(s, Profiles.values_of(s, "recommended"), shown, false, false)
	ok("profile_applies_live_keys", rec.changes.size() == 6 and rec.changes.any(func(c): return c.id == "tm_reusable" and c.to == true), str(rec.changes.size()))
	ok("profile_lists_what_it_skips", rec.skipped.size() == 1 and rec.skipped[0].id == "autosave_min" and Profiles.skipped_lines(rec) == ["autosave_min: not an option yet"], str(rec.skipped))
	var rel := Profiles.plan(s, Profiles.values_of(s, "relaxed"), shown, false, false)
	ok("profile_extends_another", rel.changes.size() == 15 and rel.changes.any(func(c): return c.id == "tm_reusable") and rel.changes.any(func(c): return c.id == "friendly_fire"), str(rel.changes.size()))
	ok("global_difficulty_profiles", Profiles.plan(s, Profiles.values_of(s, "easy"), shown, false, false).changes.size() == 3 and Profiles.plan(s, Profiles.values_of(s, "hard"), shown, false, false).changes.size() == 3)
	ok("profile_lines_name_each_change", Profiles.change_lines(s, rec).size() == 6 and Profiles.change_lines(s, rec).all(func(t): return t.contains(": from ") and t.contains(" to ")))
	# cheat profiles: never turn cheat mode on, skipped without it
	var off := Profiles.plan(s, Profiles.values_of(s, "cheat_sandbox"), shown, false, false)
	ok("cheat_profile_skipped_without_cheat_mode", off.changes.is_empty() and off.skipped.size() == 3 and off.skipped.all(func(k): return k.why == "cheat mode is off"))
	ok("cheat_profile_with_cheat_mode", Profiles.plan(s, Profiles.values_of(s, "cheat_sandbox"), shown, false, true).changes.size() == 3)
	# the randomizer ("at creation") is closed once the game has started
	var open_plan := Profiles.plan(s, Profiles.values_of(s, "soul_link_random"), shown, false, false)
	var locked_plan := Profiles.plan(s, Profiles.values_of(s, "soul_link_random"), shown, true, false)
	ok("randomizer_keys_wait_for_creation", open_plan.changes.size() == 21 and locked_plan.skipped.size() == 10 and locked_plan.skipped.all(func(k): return k.id.begins_with("rnd_"))
		and locked_plan.changes.size() == 12, "%d %d" % [open_plan.changes.size(), locked_plan.skipped.size()])
	# the named randomizer presets apply exactly the values they name; the keys of the later phases (not live yet) are the only ones
	# skipped, and once the game has started every randomizer key is; they are not offered where the whole randomizer is lacked
	var n_presets := 0
	for id: String in RND_PRESETS:
		var pv: Dictionary = Profiles.values_of(s, id)
		var rpl := Profiles.plan(s, pv, shown, false, false)
		var bad_value: Array = pv.keys().filter(func(k): return s.entry(k).is_empty() or not Settings.valid(s.entry(k), pv[k]))
		var want_skip: Array = pv.keys().filter(func(k): return not s.entry(k).live)
		var got_skip: Array = rpl.skipped.map(func(k): return k.id)
		got_skip.sort()
		want_skip.sort()
		ok("rnd_preset_values_valid_" + id, bad_value.is_empty() and not Profiles.find(id).get("desc", "").is_empty(), str(bad_value))
		ok("rnd_preset_applies_" + id, got_skip == want_skip and rpl.skipped.all(func(k): return k.why == "not an option yet")
			and rpl.changes.size() + rpl.same == pv.size() - want_skip.size() and rpl.changes.all(func(c): return c.to == pv[c.id]) and rpl.changes.any(func(c): return str(c.id).begins_with("rnd_")),
			"%s %s" % [str(got_skip), str(rpl.changes.size())])
		var lk := Profiles.plan(s, pv, shown, true, false)
		ok("rnd_preset_fixed_once_started_" + id, lk.changes.all(func(c): return not str(c.id).begins_with("rnd_")) and lk.skipped.any(func(k): return k.id == "rnd_wild"))
		n_presets += 1
	ok("rnd_preset_listed_with_the_challenges", n_presets == 4 and Profiles.find("rnd_nuzlocke").extends == "nuzlocke" and Profiles.values_of(s, "rnd_nuzlocke").has("permadeath")
		and Profiles.values_of(s, "rnd_nuzlocke").rnd_wild == "scaled" and Profiles.values_of(s, "rnd_classic").rnd_wild == "similar" and Profiles.values_of(s, "rnd_chaos").rnd_wild == "total"
		and Profiles.values_of(s, "rnd_scaled").rnd_trainers == "similar")
	ok("rnd_presets_hms_from_the_bag", ["soul_link_random", "soul_link_encounters", "randomlocke", "super_nuzlocke", "rnd_classic", "rnd_chaos", "rnd_nuzlocke", "rnd_scaled"].all(
		func(id: String) -> bool: return Profiles.values_of(s, id).get("hm_bag", false) == true) and not Profiles.values_of(s, "nuzlocke").get("hm_bag", false))
	# "random encounters": Soul Link with the wild and the trainers' Pokémon drawn, and nothing else of the randomizer (discussion 5)
	var enc := Profiles.values_of(s, "soul_link_encounters")
	var plain := Profiles.values_of(s, "soul_link")
	var added := {"rnd_wild": "total", "rnd_trainers": "total", "rnd_starters": "off", "rnd_abilities": "off", "rnd_types": "off", "rnd_moves": "off",
		"rnd_tms": "off", "rnd_evos": "off", "rnd_stats": "off", "rnd_items": "off", "hm_bag": true, "rnd_seed": 0}
	ok("soul_link_encounters_values", enc.size() == plain.size() + added.size() and added.keys().all(func(k): return enc.get(k) == added[k]) and plain.keys().all(func(k): return enc.get(k) == plain[k]), str(enc))
	ok("soul_link_encounters_values_valid", enc.keys().all(func(k): return not s.entry(k).is_empty() and s.entry(k).live and Settings.valid(s.entry(k), enc[k])))
	var enc_plan := Profiles.plan(s, enc, shown, false, false)
	ok("soul_link_encounters_applies", enc_plan.skipped.is_empty() and enc_plan.changes.filter(func(c): return str(c.id).begins_with("rnd_")).map(func(c): return c.id) == ["rnd_wild", "rnd_trainers"], str(enc_plan.changes.map(func(c): return c.id)))
	ok("soul_link_encounters_card", Profiles.text_of("soul_link_encounters").contains("starters") and Profiles.honor_of("soul_link_encounters") == Profiles.honor_of("soul_link"))
	ok("rnd_preset_old_id_still_found", Profiles.find("rnd_er_" + "scaled").get("id", "") == "rnd_scaled" and Profiles.canon_id("rnd_chaos") == "rnd_chaos")
	ok("rnd_preset_card_text", Profiles.text_of("rnd_nuzlocke").contains("Nick Franco") and Profiles.text_of("rnd_scaled").contains("held items") and not Profiles.text_of("rnd_chaos").contains("Honor"))
	var rnd_keys := ["rnd_wild", "rnd_starters", "rnd_trainers", "rnd_abilities", "rnd_types", "rnd_moves", "rnd_tms", "rnd_evos", "rnd_stats", "rnd_seed"]
	var nuz := ["permadeath", "first_encounter", "dupes_clause", "shiny_clause", "nickname"]
	var ironmon := ["permadeath", "first_encounter", "rnd_items"] + rnd_keys
	var want_keys := {
		"nuzlocke": nuz, "hardcore_nuzlocke": nuz + ["items", "battle_style", "level_cap", "level_cap_effect", "level_cap_margin"],
		"randomlocke": nuz + rnd_keys + ["hm_bag"], "monolocke": nuz, "super_nuzlocke": ["lives", "first_encounter", "hm_bag"] + rnd_keys, "cagelocke": nuz + ["cage_match"],
		"ironmon_standard": ironmon, "ironmon_ultimate": ironmon + ["battle_style"], "ironmon_kaizo": ironmon + ["battle_style"],
		"ironmon_survival": ironmon + ["battle_style", "centers", "centers_max"]}
	for id: String in want_keys:
		var got: Array = Profiles.values_of(s, id).keys()
		got.sort()
		var want: Array = want_keys[id].duplicate()
		want.sort()
		var pl := Profiles.plan(s, Profiles.values_of(s, id), shown, false, false)
		ok("preset_sets_exactly_its_options_" + id, got == want and pl.skipped.is_empty() and Profiles.find(id).get("credit", "") != "", "%s %s" % [str(got), str(pl.skipped)])
	ok("preset_card_text", Profiles.text_of("nuzlocke").contains("Nick Franco") and Profiles.text_of("nuzlocke").contains("Honor rules") and not Profiles.text_of("easy").contains("Honor"))
	ok("preset_values_super_nuzlocke", Profiles.values_of(s, "super_nuzlocke").lives == 20 and Profiles.values_of(s, "ironmon_survival").centers_max == 10)
	ok("preset_honor_list_extends", Profiles.honor_of("ironmon_survival").size() == 8 + 5 + 8 + 5 and Profiles.honor_of("ironmon_survival")[0] == Profiles.honor_of("ironmon_standard")[0]
		and Profiles.honor_of("easy").is_empty())
	var hc: String = Portal.honor_call(["Never use a fallen one; \"quote\" \\ back", "Second"])
	ok("honor_call_is_plain_strings", hc == 'coop.client:set_honor({ "Never use a fallen one; quote  back", "Second" })', hc)
	ok("honor_call_empty", Portal.honor_call([]) == "coop.client:set_honor({  })")
	ok("preset_call", Portal.preset_call("nuzlocke") == 'coop.client:set_preset("nuzlocke")' and Portal.preset_call("") == 'coop.client:set_preset("")', Portal.preset_call("nuzlocke"))
	var hs := Settings.new()
	var applied := Profiles.values_of(hs, "nuzlocke")
	var held := func(e: Dictionary) -> Variant: return applied.get(e.id, e.default)
	var edited := func(e: Dictionary) -> Variant: return e.default
	ok("preset_held_only_as_applied", Profiles.held_preset(hs, "nuzlocke", held) == "nuzlocke" and Profiles.held_preset(hs, "nuzlocke", edited) == ""
		and Profiles.held_preset(hs, "easy", held) == "" and Profiles.held_preset(hs, "", held) == "")
	var pcfg := ConfigFile.new()
	s.preset = "nuzlocke"
	s.save_to(pcfg)
	s.preset = ""
	s.load_from(pcfg)
	ok("preset_is_stored_with_the_settings", s.preset == "nuzlocke")
	pcfg.set_value(Settings.SECTION, "preset", "bad value; os.exit()")
	s.load_from(pcfg)
	ok("preset_bad_value_is_dropped", s.preset == "")
	# a number out of range is clamped and the plan remembers what was asked
	var big := Profiles.plan(s, {"exp_pair": 99999}, shown, false, false)
	ok("profile_number_is_clamped", big.changes.size() == 1 and big.changes[0].clamped == 99999 and big.changes[0].to == Settings.clamp_number(s.entry("exp_pair"), 99999), str(big))
	ok("profile_bad_value_is_skipped", Profiles.plan(s, {"capture": "nonsense", "no_such": 1}, shown, false, false).skipped.size() == 2)
	# "Original" puts every live key of the Common and Convenience pages back
	for c: Dictionary in rec.changes:
		s.set_value(c.id, c.to, "t")
	var back_plan := Profiles.plan(s, Profiles.values_of(s, "original"), shown, false, false)
	ok("original_undoes_a_profile", back_plan.changes.size() == 6 and back_plan.skipped.is_empty() and Profiles.values_of(s, "original").size() == 127, "%d changes, %d settings" % [back_plan.changes.size(), Profiles.values_of(s, "original").size()])
	var was_shared: Variant = s.values["own_screen"]
	s.set_value("own_screen", true, "t")
	ok("original_stops_sharing_the_screen", Profiles.plan(s, Profiles.values_of(s, "original"), shown, false, false).changes.any(func(c): return c.id == "own_screen" and c.to == false))
	s.set_value("own_screen", was_shared, "t")

	# export and import
	s = Settings.new()
	shown = func(e): return s.values[e.id]
	s.set_value("capture", "one", "t")
	s.set_value("exp_pair", 150, "t")
	s.set_value("own_text_speed", "fast", "t")
	var d := Profiles.export_config(s, shown, "Mine", false)
	ok("export_holds_only_what_differs", d.common.size() == 3 and d.cheats.is_empty() and d.schema == 1 and d.game == "emerald" and d.name == "Mine" and d.integrity.sha256 == Profiles.digest(d), str(d.common))
	var text := Profiles.encode(d)
	ok("export_string_form", text.begins_with("MJ1:") and not text.contains("=") and not text.contains("+") and not text.contains("/") and not text.contains(" "), text.left(30))
	var back := Profiles.decode(text)
	var t := Settings.new()
	var shown_t := func(e): return t.values[e.id]
	var pi := Profiles.plan_import(t, back.config, shown_t, false, false)
	for c: Dictionary in pi.changes:
		t.set_value(c.id, c.to, "t")
	ok("import_round_trip", back.has("config") and t.values.capture == "one" and t.values.exp_pair == 150 and t.values.own_text_speed == "fast" and pi.changes.size() == 3 and pi.notices.is_empty(), str(back))
	ok("import_replaces_what_the_file_does_not_name", Profiles.plan_import(t, signed_config({}, {}), shown_t, false, false).changes.size() == 3)
	ok("export_of_the_defaults_is_empty", Profiles.export_config(Settings.new(), func(e): return e.default, "", false).common.is_empty())
	# unknown keys are ignored with a notice, a number out of range is clamped with one
	var odd := Profiles.plan_import(Settings.new(), signed_config({"exp_pair": 99999, "no_such_key": true, "money": true}, {"zzz": 1}), func(e): return e.default, false, false)
	ok("import_ignores_unknown_keys", odd.notices.has("Ignored an unknown setting: no_such_key") and odd.notices.has("Ignored an unknown setting: money") and odd.notices.has("Ignored an unknown cheat: zzz"), str(odd.notices))
	ok("import_clamps_with_a_notice", odd.notices.any(func(n): return n.contains("out of range")) and odd.changes.size() == 1 and odd.changes[0].to == Settings.clamp_number(Settings.new().entry("exp_pair"), 99999))
	# a newer schema, a damaged string, a stale check, garbage
	var newer := Profiles.decode(Profiles.encode(signed_config({}, {}, 2)))
	ok("newer_schema_is_rejected", newer.has("error") and newer.error.contains("newer"), str(newer))
	var stale := signed_config({"exp_pair": 125}, {})
	stale.common.exp_pair = 100
	ok("edited_configuration_is_rejected", Profiles.decode(Profiles.encode(stale)).has("error"))
	var wrapped := "  " + text.left(2) + "\n" + text.substr(2, 20) + " \r\n\t" + text.substr(22, 30) + "\u00a0\u200b" + text.substr(52) + "\n"
	ok("a_string_a_chat_wrapped_is_read", Profiles.decode(wrapped).has("config") and Profiles.decode(wrapped).config == back.config, str(Profiles.decode(wrapped).get("raw", "")))
	ok("a_wrapped_cut_string_is_still_rejected", Profiles.decode(wrapped.left(wrapped.length() - 8)).has("error"))
	ok("garbage_is_rejected", Profiles.decode("hello").has("error") and Profiles.decode("MJ1:").has("error") and Profiles.decode("MJ1:!!!!").has("error")
		and Profiles.decode("MJ1:" + "A".repeat(30000)).has("error") and Profiles.decode(text.left(text.length() - 6)).has("error"))
	ok("schema_zero_or_missing_is_rejected", Profiles.check({"common": {}, "cheats": {}}).has("error") and Profiles.check(signed_config({}, {}, 0)).has("error"))
	# the cheats block is never applied by the plan itself, and not at all without cheat mode
	var cheaty := signed_config({}, {"money": true})
	var no_mode := Profiles.plan_import(Settings.new(), cheaty, func(e): return e.default, false, false)
	var with_mode := Profiles.plan_import(Settings.new(), cheaty, func(e): return e.default, false, true)
	ok("cheats_block_refused_without_cheat_mode", no_mode.cheats == ["money"] and no_mode.cheat_changes.is_empty() and no_mode.changes.is_empty(), str(no_mode))
	ok("cheats_block_listed_with_cheat_mode", with_mode.cheats == ["money"] and with_mode.cheat_changes.size() == 1 and with_mode.changes.is_empty())
	var money_on := func(e): return true if e.id == "money" else e.default
	ok("export_keeps_cheats_out_without_cheat_mode", Profiles.export_config(Settings.new(), money_on, "", false).cheats.is_empty()
		and Profiles.export_config(Settings.new(), money_on, "", true).cheats == {"money": true})

func profiles_screens() -> void:
	# the card is on the Common page, the cheat profiles show only with cheat mode already on
	var host := Settings.new()
	var sc = await profile_screen(host, false, {})
	var pick: OptionButton = sc.find_child("profile_pick", true, false)
	ok("profiles_card_on_the_common_page", pick != null and sc.tabs.get_child(0).is_ancestor_of(pick) and sc.find_child("profile_apply", true, false) != null
		and sc.find_child("config_export", true, false) != null and sc.find_child("config_import", true, false) != null)
	ok("profile_pick_hides_cheat_profiles", pick.item_count == 23)
	var cheater := Settings.new()
	cheater.cheats_activated = true
	var csc = await profile_screen(cheater, false, {})
	ok("profile_pick_shows_cheat_profiles_with_cheat_mode", csc.find_child("profile_pick", true, false).item_count == 25)
	csc.queue_free()
	# a host applies directly, after a confirmation that lists what changes
	pick.select(1)
	sc.find_child("profile_apply", true, false).pressed.emit()
	await process_frame
	var d37 = dlg_named("D37")
	ok("profile_asks_first", d37 != null and host.values.tm_reusable == false and host.values.exp_pair == 175, str(d37))
	button(d37, "See the changes").pressed.emit()
	await process_frame
	var dlg = dlg_named("profile_dialog")
	var shown_text := dlg_text(dlg)
	ok("profile_dialog_lists_changes_and_skips", dlg != null and shown_text.contains(": from ") and shown_text.contains("autosave_min: not an option yet"), shown_text)
	dlg.confirm()
	await process_frame
	ok("profile_applied_by_the_host", host.values.tm_reusable == true and host.values.exp_pair == 175 and host.values.own_text_speed == "fast", str(host.values.exp_pair))
	ok("profile_applied_leaves_no_dialog", dlg_named("profile_dialog") == null)
	# nothing to change: it says so
	sc.find_child("profile_apply", true, false).pressed.emit()
	await process_frame
	# was a "nothing to change" notice; now silent, and the picker greys the applied profile out (row 70)
	ok("profile_that_changes_nothing_says_so", open_dialogs().is_empty())
	ok("profile_picker_greys_the_applied_one", pick.is_item_disabled(1) and not pick.is_item_disabled(2), str(pick.is_item_disabled(1)))
	# a guest: the shared keys go to the host as requests, its own are its own
	var guest := Settings.new()
	var gsc = await profile_screen(guest, true, {"guest": true, "shared": {}, "reqs": [], "mine": []})
	var asked: Array = []
	var own: Array = []
	gsc.requested.connect(func(id, _v): asked.append(id))
	gsc.changed.connect(func(id, _v): own.append(id))
	var gplan: Dictionary = gsc.profile_plan("recommended")
	gsc.apply_changes(gplan.changes)
	var want_shared: Array = gplan.changes.filter(func(c): return guest.is_shared(c.id)).map(func(c): return c.id)
	ok("guest_profile_requests_the_shared_keys", not asked.is_empty() and asked == want_shared and guest.values.exp_pair == 175, str(asked))
	ok("guest_profile_applies_its_own_keys", not own.is_empty() and own.size() + asked.size() == 6 and guest.values.own_text_speed == "fast", str(own))
	gsc._ask_profile("nuzlocke")
	await process_frame
	var gd37 = dlg_named("D37")
	ok("guest_profile_d37_says_the_host_decides", gd37 != null and dlg_text(gd37).contains("as a guest you send the host a request for each"), dlg_text(gd37) if gd37 != null else "no D37")
	clear_dialogs()
	# the randomizer after the game started (the client says so in the settings view)
	var fixed = await profile_screen(Settings.new(), true, {"guest": false, "rnd_fixed": true})
	var open = await profile_screen(Settings.new(), true, {"guest": false})
	ok("profile_creation_lock_follows_the_client", fixed.profile_plan("soul_link_random").skipped.size() == 10 and open.profile_plan("soul_link_random").skipped.is_empty())
	# "random encounters" is a Soul Link: the run counts as one (its achievement, the honor list on the stream), and the screen still
	# names the profile that was picked
	var es := Settings.new()
	var esc = await profile_screen(es, false, {"guest": false})
	esc._ask_profile("soul_link_encounters")
	await process_frame
	var ed37 = dlg_named("D37")
	if ed37 != null:
		button(ed37, "Apply").pressed.emit()
	await process_frame
	ok("soul_link_encounters_counts_as_soul_link", es.preset == "soul_link" and es.values.rnd_wild == "total" and es.values.soul_link == true
		and Profiles.held_preset(es, es.preset, func(e): return es.values[e.id]) == "soul_link", es.preset)
	ok("soul_link_encounters_named_in_force", esc.profile_now_text() == "In force: Soul Link, random encounters" and esc._cheats.profile_applied("soul_link_encounters"), esc.profile_now_text())
	clear_dialogs()
	# a preset through the screen (the picker lists it, the plan applies it) changes the live randomizer keys of the host
	var rs := Settings.new()
	var rsc = await profile_screen(rs, false, {"guest": false})
	var rpick: OptionButton = rsc.find_child("profile_pick", true, false)
	var listed := 0
	for i in rpick.item_count:
		listed += 1 if RND_PRESETS.has(str(rpick.get_item_metadata(i))) or RND_PRESETS.any(func(id): return rpick.get_item_text(i).contains(Profiles.find(id).name)) else 0
	rsc.apply_changes(rsc.profile_plan("rnd_classic").changes)
	ok("rnd_preset_applied_through_the_screen", listed >= 4 and rs.values.rnd_wild == "similar" and rs.values.rnd_starters == "types" and rs.values.rnd_trainers == "similar"
		and rs.values.rnd_abilities == "family" and rs.values.rnd_moves == "type" and rs.values.rnd_types == "off", str(rs.values.rnd_wild))
	rsc.queue_free()
	# The spoiler log. No log in the view (a game with the randomizer off, a hack without one): no button. With one: the button, the
	# warning first (the log is nowhere in the scene), the log only after the player confirms, Back closes it.
	var log_text := "Randomizer spoiler log\nSeed 7\n\nTrades\nTrade 1: gives Wooper (was Seedot), wants Zigzagoon (was Ralts)\n"
	var nolog = await profile_screen(Settings.new(), true, {"guest": false})
	ok("spoiler_log_no_button_without_a_log", nolog.find_child("spoiler_open", true, false) == null)
	nolog.queue_free()
	var withlog = await profile_screen(Settings.new(), true, {"guest": false, "rnd_log": log_text})
	var sp_btn: Button = withlog.find_child("spoiler_open", true, false)
	ok("spoiler_log_button_with_a_log", sp_btn != null and sp_btn.text == "Spoiler log")
	if sp_btn != null:
		sp_btn.pressed.emit()
		await process_frame
		var sp = root.find_child("spoiler_log", true, false)
		ok("spoiler_log_warning_first", sp != null and sp.find_child("spoiler_warning", true, false) != null and sp.find_child("spoiler_show", true, false) != null
			and sp.find_child("spoiler_text", true, false) == null and sp.confirmed == false and not scene_text(sp).contains("Wooper"), scene_text(sp) if sp != null else "no screen")
		var show_btn: Button = sp.find_child("spoiler_show", true, false) if sp != null else null
		if show_btn != null:
			show_btn.pressed.emit()
			await process_frame
			var tv: TextEdit = sp.find_child("spoiler_text", true, false)
			ok("spoiler_log_shown_after_confirming", tv != null and tv.text == log_text and not tv.editable and sp.confirmed and sp.find_child("spoiler_warning", true, false) == null)
			(sp.find_child("spoiler_back", true, false) as Button).pressed.emit()
			await process_frame
			await process_frame
			ok("spoiler_log_back_closes", root.find_child("spoiler_log", true, false) == null)
	var big_text := ""
	while big_text.length() < 135000:
		big_text += "Wild Route 1 slot %d: Wooper (was Pidgey), levels 3-5, a line as long as the real ones are, with the species named twice\n" % big_text.length()
	var big_screen: ColorRect = SpoilerLog.new()
	big_screen.name = "spoiler_log_big"
	big_screen.setup(big_text)
	root.add_child(big_screen)
	await process_frame
	big_screen._confirm()
	await process_frame
	var big_view: TextEdit = big_screen.find_child("spoiler_text", true, false)
	ok("spoiler_log_holds_a_130_kb_log", big_view != null and big_view.text.length() == big_text.length() and not big_view.editable and big_text.length() > 130000, str(big_view.text.length()) if big_view != null else "no view")
	big_screen.queue_free()
	withlog.queue_free()
	fixed.queue_free()
	open.queue_free()
	gsc.queue_free()

	# export through the screen, import through the screen
	var src := Settings.new()
	src.set_value("capture", "one", "t")
	src.set_value("exp_pair", 150, "t")
	var ssc = await profile_screen(src, false, {})
	var exported: String = ssc.export_string("Mine")
	ssc._export_dialog()
	await process_frame
	var edlg = dlg_named("export_dialog")
	var etext: TextEdit = edlg.find_child("export_text", true, false)
	ok("export_dialog_shows_the_string", edlg != null and etext.text == ssc.export_string("My configuration") and etext.text.begins_with("MJ1:"))
	ok("export_dialog_offers_a_code_when_it_fits", edlg.find_child("export_qr", true, false).visible == (QR.image(etext.text, 3) != null))
	edlg.confirm()
	await process_frame
	var dst := Settings.new()
	var dsc = await profile_screen(dst, false, {})
	dsc.import_text(exported)
	await process_frame
	var idlg = dlg_named("import_plan_dialog")
	ok("import_asks_first", idlg != null and dst.values.capture != "one" and dst.values.exp_pair == 175)
	idlg.confirm()
	await process_frame
	ok("import_applies_after_the_confirmation", dst.values.capture == "one" and dst.values.exp_pair == 150)
	dsc.import_text(Profiles.encode(signed_config({"capture": "free"}, {}, 2)))
	await process_frame
	ok("import_of_a_newer_schema_changes_nothing", dlg_named("D38") != null and dlg_named("import_plan_dialog") == null and dst.values.capture == "one")
	dlg_named("D38").confirm()
	await process_frame
	dsc.import_text("MJ1:junk")
	await process_frame
	# was say_dialog; now the import field re-opens with its text and one message under it
	ok("import_of_junk_says_so", dlg_named("import_dialog") != null and dlg_named("import_dialog").find_child("import_message", true, false) != null)
	dlg_named("import_dialog").cancel()
	await process_frame
	# plain JSON is accepted too
	dsc.import_text(JSON.stringify(signed_config({"capture": "free"}, {})))
	await process_frame
	ok("import_accepts_plain_json", dlg_named("import_plan_dialog") != null)
	dlg_named("import_plan_dialog").cancel()
	await process_frame
	# a cheats block: refused without cheat mode, asked twice with it
	dsc.import_text(Profiles.encode(signed_config({}, {"money": true})))
	await process_frame
	idlg = dlg_named("import_plan_dialog")
	ok("import_with_cheats_offers_common_only", idlg != null and idlg.buttons[0].text == "Import without the cheats")
	idlg.confirm()
	await process_frame
	ok("import_cheats_refused_without_cheat_mode", dlg_named("import_cheats_dialog") == null and dst.values.money == false)
	dst.cheats_activated = true
	dsc.import_text(Profiles.encode(signed_config({}, {"money": true})))
	await process_frame
	dlg_named("import_plan_dialog").confirm()
	await process_frame
	var cdlg = dlg_named("import_cheats_dialog")
	ok("import_cheats_asks_again_with_cheat_mode", cdlg != null and dst.values.money == false)
	cdlg.confirm()
	await process_frame
	ok("import_cheats_applied_after_the_second_yes", dst.values.money == true)
	var gdst := Settings.new()
	var gimp = await profile_screen(gdst, true, {"guest": true, "shared": {}, "reqs": [], "mine": []})
	gimp.import_text(Profiles.encode(signed_config({"capture": "one"}, {})))
	await process_frame
	idlg = dlg_named("import_plan_dialog")
	ok("guest_import_says_it_only_asks", idlg != null and idlg.body_text.contains("(1 of them are shared: as a guest you send the host a request for each)"), idlg.body_text if idlg != null else "no dialog")
	clear_dialogs()
	gimp.queue_free()
	for n in [sc, gsc, ssc, dsc]:
		if is_instance_valid(n):
			n.queue_free()

# The Controller page (the phone rows) is easy to find on a desktop: at each common window size the rail names the category's pages
# apart from the categories (a separator), both page buttons are on screen, the page holds "Add a phone player" within reach, and the
# search finds the rows by the words a player types, in English and Spanish. A compact width gets the drop-down of pages under a label.
func controller_page_reachable() -> void:
	var lang_was := Lang.code
	for lc in ["es", "en"]:
		OS.set_environment("COOP_PORTAL_LANG", lc) # main.gd takes its language from the system's unless a preference is stored
		Lang.set_code(lc)
		for sz in [Vector2(1280, 720), Vector2(1366, 768), Vector2(1920, 1080), Vector2(640, 720), Vector2(480, 800)]:
			var tag := "controller_page_%s_%dx%d" % [lc, sz.x, sz.y]
			var pv := probe_view(sz)
			var main = load("res://main.tscn").instantiate()
			pv[1].add_child(main)
			await settle_layout()
			main._open_slot_settings()
			await settle_layout()
			var s: Node = settings_screen_of(main)
			if s == null:
				ok(tag + "_opens", false)
				pv[0].queue_free()
				continue
			s.back_button.grab_focus()
			s._nav._pick_category("Controls")
			await settle_layout()
			var compact: bool = sz.x < 600
			var touch_b: Button = s.page_buttons.get_node(NodePath(SettingsScreen.PAGE_TOUCH))
			var pad_b: Button = s.page_buttons.get_node(NodePath(SettingsScreen.PAGE_CONTROLLER))
			if compact:
				ok(tag + "_pages_in_a_labelled_drop_down", s.page_pick.is_visible_in_tree() and s.page_label.is_visible_in_tree() and s.page_label.text == Lang.t("Pages") and s.page_pick.item_count == 2, str(s.page_pick.item_count))
				ok(tag + "_page_head_leaves_room", not s.search_field.visible and s.tools.size.y <= 2 * 56 + 8 + 4, "%.0f units" % s.tools.size.y)
				s.page_pick.select(1)
				s.page_pick.item_selected.emit(1)
			else:
				var view := Rect2(Vector2.ZERO, sz)
				ok(tag + "_rail_separates_pages_from_categories", s.rail_sep.is_visible_in_tree() and s.rail_sep.get_global_rect().position.y > s.cat_buttons.get_child(s.cat_buttons.get_child_count() - 1).get_global_rect().position.y and s.rail_sep.get_global_rect().end.y <= touch_b.get_global_rect().position.y, str(s.rail_sep.get_global_rect()))
				ok(tag + "_both_page_buttons_are_on_screen", touch_b.is_visible_in_tree() and pad_b.is_visible_in_tree() and _in_scroll(pad_b) != null and view.encloses(_in_scroll(pad_b).get_global_rect().grow(-1)) and pad_b.text == Lang.t("Controller"), str(pad_b.get_global_rect()))
				pad_b.pressed.emit()
			await settle_layout()
			ok(tag + "_opens_the_controller_page", s.current_page() == SettingsScreen.PAGE_CONTROLLER)
			var add: Button = s.find_child("PhoneAdd", true, false)
			ok(tag + "_has_add_a_phone_player", add != null and add.text == Lang.t("Add a phone player"))
			if add != null:
				var sc: ScrollContainer = s.tabs.get_node(NodePath(SettingsScreen.PAGE_CONTROLLER))
				sc.ensure_control_visible(add)
				await settle_layout()
				ok(tag + "_add_a_phone_player_is_reachable", add.is_visible_in_tree() and sc.get_global_rect().encloses(add.get_global_rect().grow(-1)), "%s in %s" % [add.get_global_rect(), sc.get_global_rect()])
			for word in (["phone", "mobile", "controller"] if lc == "en" else ["móvil", "teléfono", "mando"]):
				s.search_field.text = word
				s.search_field.text_changed.emit(word)
				await settle_layout()
				ok(tag + "_search_%s_finds_the_phone_rows" % word, s.find_child("hit_phone_add", true, false) != null and s.find_child("hit_phone_controller", true, false) != null, word)
			var search := func(t: String) -> Array:
				s.search_field.text = t
				s.search_field.text_changed.emit(t)
				return s.tabs.get_child(s.search_page).get_child(0).get_children().map(func(c): return str(c.name))
			if lc == "es":
				ok(tag + "_search_needs_no_accents", "hit_phone_add" in search.call("telefono") and "hit_phone_add" in search.call("TELÉFONO"))
			var two: String = s.find_child("hit_phone_add", true, false).text.get_slice(" · ", 0) if "hit_phone_add" in search.call("phone/add") else ""
			var turned := two.split(" ", false)
			turned.reverse()
			ok(tag + "_search_words_in_any_order", two != "" and "hit_phone_add" in search.call(" ".join(turned)), two)
			s.set_level("basic")
			var low: Array = search.call("dialogue")
			ok(tag + "_search_tells_of_advanced_matches", "more_in_advanced" in low and not ("hit_dialogue" in low) and not ("no_match" in low), str(low))
			s.find_child("more_in_advanced", true, false).pressed.emit()
			await settle_layout()
			ok(tag + "_search_shows_the_advanced_matches", s.level == "advanced" and s.find_child("hit_dialogue", true, false) != null and s.find_child("more_in_advanced", true, false) == null and s.search_field.has_focus())
			search.call("own_skin") # a hit whose section is closed: it opens and the whole row is in view, not only its first line
			await settle_layout()
			var jump: Button = s.find_child("hit_own_skin", true, false)
			ok(tag + "_search_finds_the_skin_tone", jump != null)
			if jump != null:
				jump.pressed.emit()
				await settle_layout()
				await settle_layout()
				var row: Control = s.rows.own_skin.node
				var list: ScrollContainer = s.tabs.get_node(NodePath(Settings.PAGE_COMMON))
				ok(tag + "_search_jump_shows_the_whole_row", row.is_visible_in_tree() and list.get_global_rect().encloses(row.get_global_rect().grow(-1)), "%s in %s" % [row.get_global_rect(), list.get_global_rect()])
			s.search_field.text = ""
			s.search_field.text_changed.emit("")
			pv[0].queue_free()
			await process_frame
	OS.set_environment("COOP_PORTAL_LANG", "en")
	Lang.set_code(lang_was)


# The lobby's Settings on a phone: the list of categories comes first, with My game chosen behind it. The screen is set up before it
# enters the tree, as lobby_play does (the tab change the TabContainer then reports must not count as a page the player opened).
func lobby_phone_start() -> void:
	var pv := probe_view(Vector2(360, 800))
	var sc := SettingsScreen.new()
	sc.scope = SettingsScreen.SCOPE_LOBBY
	sc.set_anchors_preset(Control.PRESET_FULL_RECT)
	sc.setup(Settings.new(), ConfigFile.new(), "user://check_profiles.cfg", {}, false)
	pv[1].add_child(sc)
	await settle_layout()
	ok("lobby_phone_opens_on_the_category_list", sc.at_home and sc.cat_scroll.is_visible_in_tree() and not sc.tabs.is_visible_in_tree())
	ok("lobby_phone_has_my_game_behind_the_list", sc.tabs.get_current_tab_control().name == SettingsScreen.PAGE_MYGAME)
	sc.show_page(Settings.PAGE_COMMON)
	await settle_layout()
	ok("lobby_phone_named_page_opens", not sc.at_home and sc.tabs.is_visible_in_tree())
	pv[0].queue_free()
	await process_frame


func _initialize() -> void:
	if not start_run():
		return
	await process_frame # the main loop is running before the first test builds nodes
	await settings_sections()
	await controller_page_reachable()
	await why_rows()
	await ours_rows()
	await choice_dialog_checks()
	await controller_toast_checks()
	await look_ui3a()
	await settings_authority()
	profiles_logic()
	await profiles_screens()
	await look()
	u1f_device_options()
	await u1f_rows_on_screens()
	await sound_volumes_on_screen()
	await lobby_phone_start()
	finish_run()


# The scroll container holding a control (the rail scrolls, so a page button below the fold is still reachable).
func _in_scroll(c: Control) -> ScrollContainer:
	var n: Node = c.get_parent()
	while n != null:
		if n is ScrollContainer:
			return n
		n = n.get_parent()
	return null
