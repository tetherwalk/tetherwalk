# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "extras_achievements" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): extras, achievements, the route guide and the story invite.
# Prints "UI name=ok|FAIL detail" and "UI done failed=N". COOP_PORTAL_CFG must point to a scratch cfg: the checks write settings.
extends "res://tests/ui/ui_base.gd"

func rtext(b: Button) -> String:
	var t: Variant = b.find_child("title", true, false)
	return (t as Label).text if t is Label else b.text

func extras_logic() -> void:
	var ep := ExtrasPrefs.new()
	ok("extras_all_off_by_default", not ep.any_on() and ep.lua_call() == "coop.extras({hp=false,pr=false,st=false,ff=1})" and ep.value("progress") == "off" and ep.value("alerts") == "off"
		and ep.value("fast_forward") == 1, ep.lua_call())
	ep.set_value("alerts", "vibration")
	ok("extras_alerts_ask_for_the_partners_hp", ep.alerts_on() and ep.lua_call().contains("hp=true"))
	ep.set_value("progress", "bogus")
	ok("extras_unknown_value_is_the_default", ep.value("progress") == "off")
	ep.set_value("progress", "both")
	ep.set_value("fast_forward", 3)
	ok("extras_lua_call", ep.value("progress") == "both" and ep.lua_call() == "coop.extras({hp=true,pr=true,st=false,ff=3})", ep.lua_call())
	var cfg := ConfigFile.new()
	ep.save_to(cfg)
	var again := ExtrasPrefs.new()
	again.load_from(cfg)
	ok("extras_kept_in_their_section", again.values == ep.values and cfg.has_section("extras"))
	cfg.set_value("extras", "fast_forward", 8)
	again.load_from(cfg)
	ok("extras_x8_is_kept", again.value("fast_forward") == 8 and again.lua_call().contains("ff=8"))
	cfg.set_value("extras", "fast_forward", 5)
	again.load_from(cfg)
	ok("extras_x5_is_not_a_factor", again.value("fast_forward") == 1)
	# shared scenes faster: off until chosen, said to the client only when on, kept like the rest
	ok("fast_scenes_off_by_default", ExtrasPrefs.new().value("fast_scenes") == false and not ExtrasPrefs.new().lua_call().contains("fs="))
	var scenes := ExtrasPrefs.new()
	scenes.set_value("fast_scenes", true)
	ok("fast_scenes_reaches_the_call", scenes.lua_call() == "coop.extras({hp=false,pr=false,st=false,ff=1,fs=true})" and not scenes.any_on(), scenes.lua_call())
	var scenes_cfg := ConfigFile.new()
	scenes.save_to(scenes_cfg)
	var scenes_again := ExtrasPrefs.new()
	scenes_again.load_from(scenes_cfg)
	ok("fast_scenes_is_kept", scenes_again.value("fast_scenes") == true)
	scenes_cfg.set_value("extras", "fast_scenes", "yes")
	scenes_again.load_from(scenes_cfg)
	ok("fast_scenes_of_a_bad_cfg_is_off", scenes_again.value("fast_scenes") == false)
	cfg.set_value("extras", "fast_forward", 9)
	cfg.set_value("extras", "alerts", "loud")
	cfg.set_value("extras", "stats", "yes")
	again.load_from(cfg)
	ok("extras_clean_a_bad_cfg", again.value("fast_forward") == 1 and again.value("alerts") == "off" and again.value("stats") == false)
	# the signals are the client's (lua/lib/hud.lua), in the same order
	var f := FileAccess.open(ProjectSettings.globalize_path("res://") + "../../lua/lib/hud.lua", FileAccess.READ)
	var lua_text := f.get_as_text() if f != null else ""
	var re := RegEx.create_from_string("M\\.SIGNALS\\s*=\\s*\\{([^}]*)\\}")
	var m := re.search(lua_text)
	var names: Array = []
	if m != null:
		for part in m.get_string(1).split(","):
			var q := part.strip_edges().trim_prefix('"').trim_suffix('"')
			if q != "":
				names.append(q)
	ok("quick_signals_match_the_client", names == Array(ExtrasPrefs.SIGNALS), str(names))
	# the pair statistics
	var lines := ExtrasPrefs.stat_lines({"steps": 1234, "won": 3, "caught": 2, "pcaught": 5, "secs": 3725, "faints": 1, "pfaints": 4}, "Player 2")
	ok("pair_statistics_lines", lines == ["Steps together: 1234", "Pair battles won: 3", "Pokémon caught: you 2, Player 2 5", "Time together: 1h 02m", "Faints: you 1, Player 2 4"], str(lines))
	ok("pair_statistics_without_data", ExtrasPrefs.stat_lines(null, "Player 2") == ["No statistics yet."])
	# the progress bar: what is drawn from a status line's x
	var x := {"me": {"g": 40, "m": "Rustboro"}, "peer": {"g": 55, "m": "Petalburg", "hp": [20, 40, 0, 30, 35, 35]}}
	var l := ExtrasOverlay.lines(x, "both", true, "Player 2")
	ok("progress_both", l.story == [["You", 40], ["Player 2", 55]] and l.next == [["Next", "Rustboro"], ["Player 2", "Petalburg"]] and l.hp == [0.5, 0.0, 1.0], str(l))
	ok("progress_story_only", ExtrasOverlay.lines(x, "story", false, "Player 2").next.is_empty() and ExtrasOverlay.lines(x, "story", false, "Player 2").hp.is_empty())
	ok("progress_next_only_merges_a_shared_milestone", ExtrasOverlay.lines({"me": {"g": 1, "m": "A"}, "peer": {"g": 2, "m": "A"}}, "next", false, "P").next == [["Next", "A"]])
	# the next milestone in the app's language, around the names the game's own ROM gave
	var code_was := Lang.code
	Lang.set_code("es")
	var said := ["Badge 2: Misty in Celeste", "Badge 3: Lt. Surge", "Badge 4", "Choose a starter", "The Elite Four", "The story is done"].map(func(m): return ExtrasOverlay.milestone(m))
	Lang.set_code(code_was)
	ok("the_next_milestone_is_translated", said == ["Medalla 2: Misty en Celeste", "Medalla 3: Lt. Surge", "Medalla 4", "Elige un Pokémon inicial",
		"El Alto Mando", "La historia está completa"], str(said))
	ok("one_line_for_the_same_badge_in_two_languages", ExtrasOverlay.lines({"me": {"g": 15, "m": "Badge 2: Misty in Cerulean City"},
		"peer": {"g": 15, "m": "Badge 2: Misty in Ciudad Celeste"}}, "next", false, "P").next == [["Next", "Badge 2: Misty in Cerulean City"]])
	var none := ExtrasOverlay.lines(x, "off", false, "Player 2")
	ok("progress_off_draws_nothing", none.story.is_empty() and none.next.is_empty() and none.hp.is_empty() and ExtrasOverlay.lines(null, "both", true, "P").story.is_empty())
	var box := ExtrasOverlay.new()
	var shown_some := box.show_lines(l, "Player 2")
	var vis_some := box.visible
	var shown_none := box.show_lines(none, "Player 2")
	ok("progress_box_shows_only_with_something", shown_some and vis_some and not shown_none and not box.visible)
	box.free()
	ok("hp_colours", ExtrasOverlay.hp_color(0.9) != ExtrasOverlay.hp_color(0.4) and ExtrasOverlay.hp_color(0.4) != ExtrasOverlay.hp_color(0.1))
	# the alerts: the choice, the tone
	ok("alert_choice", Alerts.wants_sound("sound") and Alerts.wants_sound("both") and not Alerts.wants_sound("vibration") and not Alerts.wants_sound("off")
		and Alerts.wants_vibration("vibration") and Alerts.wants_vibration("both") and not Alerts.wants_vibration("sound") and not Alerts.wants_vibration("off"))
	var tone := Alerts.tone()
	ok("alert_tone_is_generated", tone.format == AudioStreamWAV.FORMAT_16_BITS and tone.data.size() == int(Alerts.RATE * 0.16) * 2 and Alerts.tone(Alerts.LOW).data != tone.data)
	# the fast-forward factor
	ok("fast_factor", Portal.fast_factor(1, {"ff": true}, false) == 1 and Portal.fast_factor(3, {"ff": true}, false) == 3 and Portal.fast_factor(9, {"ff": true}, false) == 4
		and Portal.fast_factor(3, {"ff": false}, false) == 1 and Portal.fast_factor(3, {"ff": true}, true) == 1 and Portal.fast_factor(3, null, false) == 1 and Portal.fast_factor(3, {}, false) == 1)
	ok("fast_factor_held_by_the_slower_player", Portal.fast_factor(4, {"ff": true, "fm": 1.0}, false) == 1 and Portal.fast_factor(4, {"ff": true, "fm": 2}, false) == 2
		and Portal.fast_factor(2, {"ff": true, "fm": 3}, false) == 2 and Portal.fast_factor(3, {"ff": true, "fm": 9}, false) == 3 and Portal.fast_factor(3, {"ff": true, "fm": "1"}, false) == 3)
	ok("speed_held_says_only_the_partners_limit", Portal.speed_held(4, {"ff": true, "fm": 2}, false) and not Portal.speed_held(4, {"ff": true}, false)
		and not Portal.speed_held(4, {"ff": false, "fm": 1}, false) and not Portal.speed_held(4, {"ff": true, "fm": 1}, true) and not Portal.speed_held(1, {"ff": true, "fm": 1}, false))
	# the events: what a status line brings
	var pr := ExtrasPrefs.new()
	pr.set_value("alerts", "sound")
	pr.set_value("signals", true)
	var ev := ExtrasEvents.new()
	ok("events_quiet_at_first", ev.step({"partner": false}, pr, "Player 2", "").is_empty())
	var arrived := ev.step({"partner": true}, pr, "Player 2", "")
	ok("event_partner_arrives", arrived.size() == 1 and arrived[0].alert and not arrived[0].low)
	ok("event_partner_leaves", ev.step({"partner": false}, pr, "Player 2", "")[0].low)
	var asked_first := ev.step({"partner": false}, pr, "Player 2", "Go there?")
	ok("event_invitation", asked_first.size() == 1 and asked_first[0].alert and ev.step({"partner": false}, pr, "Player 2", "Go there?").is_empty())
	ev.step({"partner": true, "x": {"peer": {"f": 0}}}, pr, "Player 2", "")
	var fell := ev.step({"partner": true, "x": {"peer": {"f": 1}}}, pr, "Player 2", "")
	ok("event_partner_faint", fell.size() == 1 and fell[0].notice == "Player 2's Pokémon fainted" and fell[0].alert, str(fell))
	var sig := ev.step({"partner": true, "x": {"peer": {"f": 1}, "sig": {"n": 1, "k": 2}}}, pr, "Player 2", "")
	ok("event_quick_signal", sig.size() == 1 and sig[0].notice == "Player 2: Wait" and sig[0].alert, str(sig))
	ok("event_signal_once", ev.step({"partner": true, "x": {"peer": {"f": 1}, "sig": {"n": 1, "k": 2}}}, pr, "Player 2", "").is_empty())
	ok("event_signal_out_of_range_is_ignored", ev.step({"partner": true, "x": {"sig": {"n": 2, "k": 9}}}, pr, "Player 2", "").is_empty())
	# a room of three: the numbers shown change hands as the players walk, and each notice names its own player
	var three := ExtrasEvents.new()
	var seat_name := func(s: int) -> String: return ["Ana", "Bea", "Eva"][s]
	three.step({"partner": true, "x": {"peer": {"f": 1, "s": 1}, "fs": {"1": 1, "2": 4}}}, pr, "Player 1", "", seat_name)
	ok("trio_the_shown_partner_changes_and_nobody_fainted", three.step({"partner": true, "x": {"peer": {"f": 4, "s": 2}, "fs": {"1": 1, "2": 4}}}, pr, "Player 1", "", seat_name).is_empty())
	var bea := three.step({"partner": true, "x": {"peer": {"f": 4, "s": 2}, "fs": {"1": 2, "2": 4}}}, pr, "Player 1", "", seat_name)
	ok("trio_a_faint_names_its_player_also_when_not_the_shown_one", bea.size() == 1 and bea[0].notice == "Bea's Pokémon fainted", str(bea))
	var eva := three.step({"partner": true, "x": {"peer": {"f": 4, "s": 1}, "fs": {"1": 2, "2": 4}, "sig": {"n": 1, "k": 1, "s": 2}}}, pr, "Player 1", "", seat_name)
	ok("trio_a_signal_names_who_sent_it", eva.size() == 1 and eva[0].notice == "Eva: Come here", str(eva))
	var quiet := ExtrasEvents.new()
	var defaults := ExtrasPrefs.new()
	var seen := []
	for st in [{"partner": false}, {"partner": true, "x": {"peer": {"f": 0}}}, {"partner": true, "x": {"peer": {"f": 3}, "sig": {"n": 1, "k": 1}}}, {"partner": false}]:
		seen.append_array(quiet.step(st, defaults, "Player 2", "Go?"))
	ok("events_do_nothing_by_default", seen.is_empty(), str(seen))
	pr.set_value("signals", false)
	ok("signal_notice_needs_the_option", ExtrasEvents.new().step({"x": {"sig": {"n": 1, "k": 1}}}, pr, "P", "").is_empty())

# A room of three: the status line's `trio` as lua/lib/coop_trio.lua trio_view writes it, this player in seat `you`
func trio_st(you: int, states: Array) -> Dictionary:
	var rows: Array = []
	for state: String in states:
		rows.append({"state": state, "place": "", "name": "", "bb": false})
	return {"partner": states.filter(func(x: String) -> bool: return x != "empty").size() > 1, "trio": {"you": float(you), "seats": rows, "split": false}}

func trio_arrivals() -> void:
	var pr := ExtrasPrefs.new()
	pr.set_value("alerts", "sound")
	for you in 3:
		var ev := ExtrasEvents.new()
		var all: Array = ["here", "here", "here"]
		ev.step(trio_st(you, all), pr, "Player 1", "")
		var one: Array = all.duplicate()
		var gone: int = (you + 1) % 3
		one[gone] = "empty"
		var left := ev.step(trio_st(you, one), pr, "Player 1", "")
		ok("trio_%d_one_of_the_others_leaves" % you, left.size() == 1 and left[0].low, str(left))
		var back := ev.step(trio_st(you, all), pr, "Player 1", "")
		ok("trio_%d_and_comes_back" % you, back.size() == 1 and not back[0].low, str(back))
		one[gone] = "away" # silent or in the background: still in the room
		ok("trio_%d_away_is_not_leaving" % you, ev.step(trio_st(you, one), pr, "Player 1", "").is_empty())

func extras_in_the_game() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var core := FakeCore.new()
	main.core = core
	main.touch = true
	main._game_screen()
	await process_frame
	var st := status_line(true, {})
	st["x"] = {"me": {"g": 40, "m": "Rustboro"}, "peer": {"g": 55, "m": "Rustboro", "hp": [20, 40]}, "st": {"steps": 1234, "won": 3, "caught": 2, "pcaught": 5, "secs": 3725, "faints": 1, "pfaints": 4}}
	main._on_status(st)
	main._update_partner(false)
	main._fill_menu()
	var menu_texts := menu_text(main)
	ok("extras_off_draw_nothing", not main.extras_box.visible and not menu_texts.contains("Quick signals") and not menu_texts.contains("Together"), menu_texts)
	main.extras_prefs.set_value("progress", "story")
	main.extras_prefs.set_value("party_hp", true)
	main._refresh_extras()
	main._update_partner(false)
	ok("progress_bar_is_drawn", main.extras_box.visible and main.extras_box.story_label.text.contains("40%") and main.extras_box.story_label.text.contains("55%") and main.extras_box.hp_bars.rows.size() == 1)
	main._update_partner(true)
	ok("progress_bar_hides_under_a_panel", not main.extras_box.visible)
	main.extras_prefs.set_value("progress", "off")
	main.extras_prefs.set_value("party_hp", false)
	main._refresh_extras()
	main._update_partner(false)
	ok("progress_bar_goes_when_turned_off", not main.extras_box.visible)
	main.extras_prefs.set_value("stats", true)
	main.trio_room.active = true # a room of three: the figures are both others', so no one player's name is on them
	ok("statistics_of_three_name_no_single_partner", main.menu_ctl._stats_partner() == "Partner", main.menu_ctl._stats_partner())
	main.trio_room.active = false
	main.extras_prefs.set_value("signals", true)
	main.menu_page = "room" # UI2e: the statistics and the signals sit on the Room sheet, not the menu's first page
	main._fill_menu()
	menu_texts = menu_text(main)
	ok("menu_shows_the_statistics", menu_texts.contains("Steps together: 1234") and menu_texts.contains("Faints: you 1, Player 2 4"), menu_texts)
	ok("menu_offers_the_signals", ExtrasPrefs.SIGNALS.all(func(n): return button(main.menu_box, n) != null))
	main.menu_page = "menu"
	button(main.menu_box, "Wait").pressed.emit()
	ok("a_signal_goes_to_the_client", core.lua.back() == "coop.signal(2)" and not main.menu.visible, str(core.lua.back()))
	var got := status_line(true, {})
	got["x"] = {"sig": {"n": 1, "k": 4}}
	main._on_status(got)
	ok("a_signal_arrives_as_a_notice", main.notice.text.begins_with("Player 2: Look!"), main.notice.text)
	# the page, and what a change on it tells the client
	main._open_game_settings()
	await process_frame
	var page: Node = main.game_settings.tabs.get_child(7)
	ok("extras_page", page.name == "Extras" and find_all(page, "CheckBox", []).size() == 3 and find_all(page, "OptionButton", []).size() == 2)
	ok("game_speed_is_on_my_game", main.game_settings.tabs.get_node(NodePath(Settings.PAGE_MYGAME)).find_child("opt_fast_forward", true, false) != null
		and page.find_child("opt_fast_forward", true, false) == null)
	ok("fast_scenes_is_beside_game_speed", main.game_settings.tabs.get_node(NodePath(Settings.PAGE_MYGAME)).find_child("opt_fast_scenes", true, false) != null
		and page.find_child("opt_fast_scenes", true, false) == null)
	main.game_settings._change_extras("fast_scenes", true)
	ok("fast_scenes_change_reaches_the_client", core.lua.back() == main._extras_call() and core.lua.back().contains("fs=true"), core.lua.back())
	main.game_settings._change_extras("fast_scenes", false)
	ok("fast_scenes_off_leaves_the_call_as_it_was", core.lua.back() == main._extras_call() and not core.lua.back().contains("fs="), core.lua.back())
	main.game_settings._change_extras("alerts", "both")
	ok("extras_change_reaches_the_client", core.lua.back() == main._extras_call() and core.lua.back().contains("hp=true"), core.lua.back())
	main.queue_free()
	await process_frame

func route_guide_logic() -> void:
	ok("guide_none_without_a_status", RouteGuideData.from_status({}).is_empty() and RouteGuideData.from_status({"x": []}).is_empty()
		and RouteGuideData.obs({"x": {"rg": []}}, {}).is_empty())
	var v := RouteGuideData.from_status(guide_status())
	ok("guide_reads_the_status", v.key == "0:16" and v.area == "Test Road" and not v.has("spent") and v.items.size() == 2
		and v.items[0].got and v.items[0].qty == 2 and not v.items[0].hidden and v.items[1].hidden and not v.items[1].got
		and v.wild.size() == 2 and v.wild[0].label == RouteGuideData.LABELS.land and v.wild[1].mons[0].id == "old-129", str(v))
	ok("guide_spent_only_when_the_rule_sends_it", RouteGuideData.from_status(guide_status(true)).spent == true
		and RouteGuideData.from_status(guide_status(false)).spent == false)
	ok("guide_levels", RouteGuideData.level_text(3, 3) == "Lv. 3" and RouteGuideData.level_text(2, 4) == "Lv. 2-4")
	var rev := {}
	var o := RouteGuideData.obs(guide_status(true), rev)
	ok("guide_obs_hides_everything_by_default", o.area == "Test Road" and o.spent == true and o.items_n == 2 and o.items_got == 1
		and o.items.is_empty() and o.wild.size() == 2 and o.wild[0].n == 2 and o.wild[0].mons.is_empty(), str(o))
	RouteGuideData.reveal(rev, "0:16", ["i1", "land-265"])
	o = RouteGuideData.obs(guide_status(), rev)
	ok("guide_obs_shows_only_the_revealed", o.items.size() == 1 and o.items[0].name == "Item B" and o.items[0].hidden
		and o.wild[0].mons.size() == 1 and o.wild[0].mons[0].name == "Mon B" and o.wild[0].mons[0].lv == "Lv. 3" and o.wild[1].mons.is_empty()
		and not o.has("spent"), str(o))
	ok("guide_reveals_are_per_map", not RouteGuideData.is_revealed(rev, "0:17", "i1") and RouteGuideData.is_revealed(rev, "0:16", "i1"))
	ok("guide_without_shops_or_gifts", v.shops.is_empty() and v.gifts.is_empty() and o.shops_n == 0 and o.gifts_n == 0 and o.shops.is_empty() and o.gifts.is_empty())
	var v2 := RouteGuideData.from_status(guide_status(null, true))
	ok("guide_reads_shops_and_gifts", v2.shops.size() == 1 and v2.shops[0].items.size() == 2 and v2.shops[0].items[1].price == 1500 and v2.shops[0].items[1].id == "s0-1"
		and v2.gifts.size() == 3 and v2.gifts[0].mark and v2.gifts[0].got and not v2.gifts[0].may and v2.gifts[1].may and not v2.gifts[1].mark
		and v2.gifts[2].kind == RouteGuideData.GIFT_EGG and RouteGuideData.shop_items_n(v2) == 2 and RouteGuideData.gifts_got(v2) == 1, str(v2))
	ok("guide_gift_texts", RouteGuideData.gift_text(v2.gifts[0]) == "Item G x3" and RouteGuideData.gift_text(v2.gifts[1]) == "Mon G · Lv. 5"
		and RouteGuideData.gift_text(v2.gifts[2]) == "Mon E (Egg)")
	var bad := guide_status(null, true)
	bad.x.rg.gf.append({"k": 9, "n": "Junk"})
	bad.x.rg.sh.append("junk")
	ok("guide_ignores_a_bad_gift_kind", RouteGuideData.from_status(bad).gifts.size() == 3 and RouteGuideData.from_status(bad).shops.size() == 2)
	var rev2 := {}
	var o2 := RouteGuideData.obs(guide_status(null, true), rev2)
	ok("guide_obs_hides_shops_and_gifts_by_default", o2.shops_n == 2 and o2.gifts_n == 3 and o2.gifts_got == 1 and o2.shops.is_empty() and o2.gifts.is_empty(), str(o2))
	RouteGuideData.reveal(rev2, "0:16", ["s0-1", "g1", "g2", "g0"])
	o2 = RouteGuideData.obs(guide_status(null, true), rev2)
	ok("guide_obs_shows_the_revealed_shops_and_gifts", o2.shops.size() == 1 and o2.shops[0].name == "Item T" and o2.shops[0].price == 1500
		and o2.gifts.size() == 3 and o2.gifts[0].qty == 3 and o2.gifts[0].got == true and o2.gifts[0].may == false and o2.gifts[1].lv == "Lv. 5" and o2.gifts[1].may == true
		and not o2.gifts[1].has("got") and o2.gifts[2].name == "Mon E (Egg)" and not o2.gifts[2].has("qty"), str(o2))

func route_guide_in_the_game() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var core := FakeCore.new()
	main.core = core
	main.touch = true
	main._game_screen()
	await process_frame
	main._on_status(guide_status(false))
	main._fill_menu()
	ok("guide_in_the_menu", button(main.menu_box, RouteGuideData.LABELS.menu) != null)
	ok("guide_not_read_while_closed", core.lua.all(func(c): return not c.contains("rg=true")), str(core.lua))
	main.menu.show()
	button(main.menu_box, RouteGuideData.LABELS.menu).pressed.emit()
	await process_frame
	var g: Node = main.route_guide
	ok("guide_opens", g != null and not main.menu.visible and core.lua.back().contains("rg=true"), str(core.lua.back()))
	var labels := find_all(g, "Label", []).map(func(l): return l.text)
	var taps := find_all(g, "Button", []).filter(func(b): return rtext(b) == RouteGuideData.LABELS.tap)
	ok("guide_header_shows", labels.has("Test Road") and g.find_child("Fresh", true, false) != null and g.find_child("Spent", true, false) == null, str(labels))
	ok("guide_says_what_the_wild_list_leaves_out", labels.has(RouteGuideData.LABELS.wild_not_listed), str(labels))
	ok("guide_entries_hidden_by_default", taps.size() == 4 and g.find_child("Reveal i0", true, false) != null and not labels.any(func(t): return t.contains("Item A") or t.contains("Mon A"))
		and find_all(g, "Button", []).all(func(b): return not rtext(b).contains("Item") and not rtext(b).contains("Mon")), str(taps.size()))
	var titles := taps.map(func(b): return b.find_child("title", true, false)) # a label both wrapped and clipped is one pixel high: the row looked empty
	ok("guide_hidden_rows_can_be_read", titles.all(func(l): return l != null and l.size.y >= l.get_line_height()), str(titles.map(func(l): return l.size)))
	var ball: Button = g.find_child("Reveal i0", true, false)
	ok("guide_collected_mark_on_a_hidden_row", ball != null and rtext(ball).begins_with("✓ ") and rtext(ball).ends_with(RouteGuideData.LABELS.collected)
		and not rtext(ball).contains("Item A"), rtext(ball) if ball else "")
	ok("guide_counts_in_the_titles", labels.has(RouteGuideData.LABELS.items % [2, 1]) and labels.has(RouteGuideData.LABELS.species % [RouteGuideData.LABELS.land, 2]), str(labels))
	await settle_layout()
	var all_items: Button = g.find_child("Reveal all items", true, false)
	var row_i0: Button = g.find_child("Reveal i0", true, false)
	ok("guide_reveal_all_shares_the_headings_line", all_items.get_parent().get_child(0) is Label and not all_items.get_parent().vertical, str(all_items.get_parent().size))
	ok("guide_a_short_row_takes_one_line", row_i0.size.y <= UITheme.MIN_BUTTON + 0.5, str(row_i0.size.y))
	g.find_child("Reveal i1", true, false).pressed.emit()
	await process_frame
	var shown: Label = g.find_child("Shown i1", true, false)
	ok("guide_tap_reveals_one", shown != null and shown.text.contains("Item B") and shown.text.contains(RouteGuideData.LABELS.hidden)
		and g.find_child("Reveal i0", true, false) != null and main.guide_revealed.get("0:16", {}).has("i1"), shown.text if shown else "")
	g.find_child("Reveal all land", true, false).pressed.emit()
	await process_frame
	var mon_a: Label = g.find_child("Shown land-261", true, false)
	ok("guide_reveal_all_reveals_a_section", mon_a != null and mon_a.text.contains("Mon A") and mon_a.text.contains("Lv. 2-4") and mon_a.text.contains("55%")
		and g.find_child("Shown land-265", true, false) != null and g.find_child("Reveal old-129", true, false) != null
		and not g.find_child("Reveal all land", true, false).visible, mon_a.text if mon_a else "")
	main._on_status(guide_status(null, true))
	await process_frame
	ok("guide_gift_and_shop_sections", g.find_child("Gifts", true, false) != null and g.find_child("Shops", true, false) != null
		and find_all(g, "Label", []).any(func(l): return l.text == RouteGuideData.LABELS.gifts % [3, 1])
		and find_all(g, "Label", []).any(func(l): return l.text == RouteGuideData.LABELS.shops % 1)
		and not find_all(g, "Label", []).any(func(l): return l.text.contains("Item G") or l.text.contains("Item S") or l.text.contains("Mon G")))
	var got_gift: Button = g.find_child("Reveal g0", true, false)
	ok("guide_received_mark_on_a_hidden_gift", got_gift != null and rtext(got_gift).begins_with("✓ ") and rtext(got_gift).ends_with(RouteGuideData.LABELS.received)
		and not rtext(got_gift).contains("Item G") and rtext(g.find_child("Reveal g1", true, false)) == RouteGuideData.LABELS.tap, rtext(got_gift) if got_gift else "")
	g.find_child("Reveal all gifts", true, false).pressed.emit()
	await process_frame
	var gl: Label = g.find_child("Shown g1", true, false)
	ok("guide_reveal_all_gifts", gl != null and gl.text.contains("Mon G") and gl.text.contains("Lv. 5") and gl.text.ends_with(RouteGuideData.LABELS.may)
		and g.find_child("Shown g0", true, false).text.contains("Item G x3") and g.find_child("Shown g2", true, false).text == "Mon E (Egg)"
		and not g.find_child("Reveal all gifts", true, false).visible, gl.text if gl else "")
	g.find_child("Reveal s0-1", true, false).pressed.emit()
	await process_frame
	var sl: Label = g.find_child("Shown s0-1", true, false)
	ok("guide_tap_reveals_one_shop_item", sl != null and sl.text == "Item T · $1500" and g.find_child("Reveal s0-0", true, false) != null
		and g.find_child("Reveal all s0", true, false).visible)
	g.find_child("Reveal all s0", true, false).pressed.emit()
	await process_frame
	ok("guide_reveal_all_a_shop", g.find_child("Shown s0-0", true, false).text == "Item S · $200" and not g.find_child("Reveal all s0", true, false).visible)
	main._on_status(guide_status(true))
	await process_frame
	ok("guide_spent_mark", g.find_child("Spent", true, false) != null and g.find_child("Fresh", true, false) == null and g.find_child("Shown i1", true, false) != null)
	var other := guide_status()
	other.x.rg.m = 17
	main._on_status(other)
	await process_frame
	ok("guide_another_map_starts_hidden", g.find_child("Shown i1", true, false) == null and g.find_child("Spent", true, false) == null
		and g.find_child("Fresh", true, false) == null)
	main._on_status(status_line(true, {}))
	await process_frame
	ok("guide_without_a_map_says_so", find_all(g, "Label", []).any(func(l): return l.text == RouteGuideData.LABELS.none))
	main._toggle_menu() # Esc: back to the game
	await process_frame
	ok("guide_esc_closes", main.route_guide == null and not main.menu.visible and not core.lua.back().contains("rg=true"), str(core.lua.back()))
	ok("guide_reveals_kept_for_the_run", main.guide_revealed.get("0:16", {}).has("land-261"))
	main.queue_free()
	await process_frame

func story_invite() -> void:
	# the preferences: defaults, a hand-edited cfg cleaned, kept in [partner], and what goes to this player's client
	var pp := PartnerPrefs.new()
	ok("partner_prefs_defaults", pp.value("show") == "invite" and pp.value("arrow") == true and pp.value("zone") == true)
	var c := ConfigFile.new()
	c.set_value("partner", "show", "sometimes")
	c.set_value("partner", "arrow", "yes")
	c.set_value("partner", "zone", false)
	pp.load_from(c)
	ok("partner_prefs_clean_a_bad_cfg", pp.value("show") == "invite" and pp.value("arrow") == true and pp.value("zone") == false)
	pp.set_value("show", "always")
	pp.save_to(c)
	ok("partner_prefs_saved_in_their_section", c.get_value("partner", "show") == "always" and pp.lua_call() == 'coop.client:set_hint_mode("always")')
	ok("pixel_font_has_the_middle_dot", PixelFont.GLYPHS.has("·"))

	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var core := FakeCore.new()
	main.core = core
	main.touch = true
	main._game_screen()
	await process_frame
	var st := {"in_room": true, "host": false, "partner": true, "room": "ABCD", "settings": {}}
	# invited: the question with Go and Later, under the status band
	st["invite"] = {"out": false, "who": "Player 1", "zone": "Route 103", "go": false}
	main._on_status(st)
	main._update_partner(false)
	ok("invitation_asks", main.invite_box.visible and main.invite_label.text == "Player 1 has reached a story moment (Route 103). Walk over there?"
		and main.invite_buttons.visible, main.invite_label.text)
	ok("invitation_under_the_status_band", main.invite_box.position.y >= main.hud.get_global_rect().end.y, "%s %s" % [main.invite_box.position, main.hud.get_global_rect()])
	await process_frame
	await process_frame
	main._update_partner(false) # placed again with nothing new to say: the same box, so nothing else asks for a new layout
	await process_frame
	await process_frame
	var row: Control = main.invite_buttons # placing the box shrinks its row of buttons, which stayed small at the left
	ok("invitation_buttons_fill_the_box", row.size.x >= row.get_parent().size.x - 1.0, "%s of %s" % [row.size, row.get_parent().size])
	ok("invitation_buttons_take_no_focus", main.invite_buttons.get_children().all(func(b): return b.focus_mode == Control.FOCUS_NONE))
	main._fill_menu()
	main._open_requests_page()
	ok("menu_offers_go_and_later", button(main.menu_box, "Go") != null and button(main.menu_box, "Later") != null)
	button(main.invite_buttons, "Go").pressed.emit()
	ok("go_tells_the_client", core.lua.back() == "coop.client:invite_answer(true)" and not main.invite_box.visible and button(main.menu_box, "Go") == null, str(core.lua.back()))
	# after Go: the indicator, with the arrow (2 = up and to the right) and the zone
	st["invite"] = {"out": false, "who": "Player 1", "zone": "Route 103", "go": true}
	st["hint"] = {"who": "Player 1", "zone": "Route 103", "dir": 2}
	main._on_status(st)
	main._update_partner(false)
	var h: Node = main.partner_hint
	ok("hint_shows_who_and_where", h.visible and h.label.text == "Player 1 · Route 103" and h.arrow.visible and h.arrow.dir == 2, h.label.text)
	ok("hint_is_subtle", h.modulate.a < 1.0 and h.mouse_filter == Control.MOUSE_FILTER_IGNORE)
	ok("hint_under_the_status_band", h.position.y >= main.hud.get_global_rect().end.y)
	main.partner_prefs.set_value("zone", false)
	main._update_partner(false)
	ok("hint_without_the_zone", h.visible and h.label.text == "Player 1" and h.arrow.visible)
	main.partner_prefs.set_value("zone", true)
	main.partner_prefs.set_value("arrow", false)
	main._update_partner(false)
	ok("hint_without_the_arrow", h.visible and not h.arrow.visible and h.label.text == "Player 1 · Route 103")
	main.partner_prefs.set_value("zone", false)
	main._update_partner(false)
	ok("hint_with_nothing_to_show_hides", not h.visible)
	main.partner_prefs.set_value("arrow", true)
	main.partner_prefs.set_value("zone", true)
	main._update_partner(true)
	ok("hint_hides_under_a_panel", not h.visible)
	st.erase("hint")
	main._on_status(st)
	main._update_partner(false)
	ok("hint_goes_with_the_status", not h.visible)
	# Later, from the menu: the client clears it on both sides
	st["invite"] = {"out": false, "who": "Player 1", "zone": "", "go": false}
	main._on_status(st)
	main._fill_menu()
	main._open_requests_page()
	ok("invitation_without_a_zone", main._invite_text(st.invite) == "Player 1 has reached a story moment. Walk over there?")
	button(main.menu_box, "Later").pressed.emit()
	main._update_partner(false)
	ok("later_tells_the_client", core.lua.back() == "coop.client:invite_answer(false)" and not main.invite_box.visible, str(core.lua.back()))
	# the inviter: a discreet line, no buttons
	st["invite"] = {"out": true, "who": "Player 2"}
	main._on_status(st)
	main._update_partner(false)
	ok("inviter_waits", main.invite_box.visible and main.invite_label.text == "Waiting for Player 2..." and not main.invite_buttons.visible, main.invite_label.text)
	st.erase("invite")
	main._on_status(st)
	main._update_partner(false)
	ok("cleared_invitation_hides", not main.invite_box.visible)
	# the Partner page of the settings: changed at once, saved, and the client told
	main._open_game_settings()
	await process_frame
	var page: Node = main.game_settings.tabs.get_child(5)
	ok("partner_page", page.name == "Partner" and find_all(page, "OptionButton", []).size() == 1 and find_all(page, "CheckBox", []).size() == 2)
	var opt: OptionButton = find_all(page, "OptionButton", [])[0]
	opt.select(2)
	opt.item_selected.emit(2)
	var saved := ConfigFile.new()
	saved.load(main.config_path)
	ok("partner_option_applies_and_is_saved", main.partner_prefs.value("show") == "never" and saved.get_value("partner", "show", "") == "never"
		and core.lua.back() == 'coop.client:set_hint_mode("never")', str(core.lua.back()))
	find_all(page, "CheckBox", [])[0].toggled.emit(false)
	ok("partner_arrow_option", main.partner_prefs.value("arrow") == false)
	main.partner_prefs.set_value("show", "invite")
	main.partner_prefs.set_value("arrow", true)
	main._save_cfg()
	main._close_game_settings()
	main.game.queue_free()
	main.core = null
	main.queue_free()
	await process_frame


func ach_text(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

func achievements_logic() -> void:
	var path := "user://check_ach_store.json"
	for p in [path, path + ".bad", path + ".tmp"]:
		DirAccess.remove_absolute(p)
	var s := AchStore.new(path)
	ok("ach_store_starts_empty", s.load_file() == "" and s.count() == 0 and s.last_entry().is_empty())
	ok("ach_store_adds_once", s.add("em", "story_starter", 100, false, 1) and not s.add("em", "story_starter", 900, true, 2) and s.count() == 1
		and s.get_entry("em", "story_starter").t == 100 and s.get_entry("em", "story_starter").get("as") == false)
	ok("ach_store_per_family", s.add("fr", "story_starter", 200) and s.count("em") == 1 and s.count("fr") == 1 and s.count() == 2)
	# the client's status line: the last 16 events again on every line, and the counters restart in the next session
	var view := {"seq": 2, "ev": [{"id": "bat_first_win", "n": 1, "as": 1, "seat": 2}, {"id": "story_starter", "n": 2, "as": 0, "seat": 1}], "fam": "em"}
	var fresh := s.take_view(view, 300)
	ok("ach_view_stores_new_events_only", fresh.size() == 1 and fresh[0].id == "bat_first_win" and fresh[0].get("as") == true and fresh[0].seat == 2 and fresh[0].t == 300
		and s.take_view(view, 400).is_empty() and s.get_entry("em", "story_starter").t == 100)
	var next_session := {"seq": 1, "ev": [{"id": "bat_first_win", "n": 1, "as": 0, "seat": 0}], "fam": "em"}
	ok("ach_view_repeat_event_changes_nothing", s.take_view(next_session, 999).is_empty() and s.get_entry("em", "bat_first_win").get("as") == true and s.count() == 3)
	ok("ach_view_garbage_is_ignored", s.take_view(null, 1).is_empty() and s.take_view({"ev": 5, "fam": "em"}, 1).is_empty() and s.take_view({"ev": [7, {"id": "BAD ID"}, {"id": ""}], "fam": "em"}, 1).is_empty()
		and s.take_view({"ev": [{"id": "x_y"}], "fam": "../em"}, 1).is_empty() and s.count() == 3)
	ok("ach_last_entry", s.last_entry().id == "bat_first_win" and s.last_entry("fr").id == "story_starter")
	# the file
	ok("ach_store_saves_atomically", s.save() and FileAccess.file_exists(path) and not FileAccess.file_exists(path + ".tmp"))
	var back := AchStore.new(path)
	ok("ach_store_reloads", back.load_file() == "" and back.count() == 3 and back.get_entry("em", "bat_first_win").seat == 2 and back.get_entry("em", "bat_first_win").get("as") == true)
	# an import adds and never drops: the earlier time of a collision stays, ids this build does not know are kept
	var other := AchStore.new("user://check_ach_other.json")
	other.add("em", "story_starter", 50) # earlier than ours (100)
	other.add("em", "bat_first_win", 5000, false) # later than ours (300)
	other.add("rr41", "coop_first_trade", 700, true, 1, "hardest")
	other.add("em", "from_a_newer_build", 800)
	var got := s.import_text(other.to_text())
	ok("ach_import_merges", got.added == 2 and got.total == 5 and s.get_entry("em", "story_starter").t == 50 and s.get_entry("em", "bat_first_win").t == 300
		and s.get_entry("em", "bat_first_win").get("as") == true and s.get_entry("rr41", "coop_first_trade").mode == "hardest" and s.has("em", "from_a_newer_build"), str(got))
	var empty := AchStore.new("user://check_ach_empty.json")
	var none := s.import_text(empty.to_text())
	ok("ach_import_of_nothing_drops_nothing", none.added == 0 and s.count() == 5 and s.has("fr", "story_starter"))
	ok("ach_import_twice_adds_nothing", s.import_text(other.to_text()).added == 0 and s.count() == 5)
	var junk := s.import_text("not json at all")
	ok("ach_import_refuses_a_non_file", junk.has("error") and s.import_text("{\"v\":1,\"entries\":3}").has("error") and s.import_text("{\"v\":99,\"entries\":[]}").has("error") and s.count() == 5)
	var mixed := s.import_text(JSON.stringify({"v": 1, "entries": [{"id": "ok_one", "fam": "em", "t": 10}, {"id": "Bad", "fam": "em", "t": 10}, {"id": "neg", "fam": "em", "t": -4},
		{"id": "no_time", "fam": "em"}, 5, {"id": "seat_big", "fam": "em", "t": 1, "seat": 9}]}))
	ok("ach_import_skips_bad_entries_only", mixed.added == 2 and mixed.skipped == 4 and s.get_entry("em", "seat_big").seat == 2 and s.count() == 7, str(mixed))
	# a corrupt file: kept aside, the store starts empty and a save does not touch the copy
	ach_text(path, "{ this is not json")
	var broken := AchStore.new(path)
	ok("ach_corrupt_file_is_kept_aside", broken.load_file() == "corrupt" and broken.count() == 0 and broken.corrupt and not FileAccess.file_exists(path)
		and FileAccess.get_file_as_string(path + ".bad") == "{ this is not json")
	broken.add("em", "story_starter", 1)
	ok("ach_corrupt_then_save_keeps_the_copy", broken.save() and FileAccess.get_file_as_string(path + ".bad") == "{ this is not json" and AchStore.new(path).load_file() == "")
	ach_text(path, "[1,2,3]")
	ok("ach_wrong_shape_counts_as_corrupt", AchStore.new(path).load_file() == "corrupt")
	for p in [path, path + ".bad", "user://check_ach_other.json", "user://check_ach_empty.json"]:
		DirAccess.remove_absolute(p)
	# the catalogue the screen draws: the counts of the design, every id worded, the hidden ones are the story and fun ones
	var counts := {"em": 60, "fr": 60, "rr41": 58}
	var worded := true
	var groups_ok := true
	for fam: String in AchCatalog.FAMILIES:
		for id: String in AchCatalog.ids(fam):
			worded = worded and AchCatalog.title(id) != id and AchCatalog.title(id) != "" and AchCatalog.desc(id) != ""
			groups_ok = groups_ok and AchCatalog.group_of(id) != ""
	ok("ach_catalogue_counts", AchCatalog.FAMILIES.all(func(f): return AchCatalog.ids(f).size() == counts[f]), str(AchCatalog.FAMILIES.map(func(f): return AchCatalog.ids(f).size())))
	ok("ach_catalogue_is_worded", worded and groups_ok)
	ok("ach_catalogue_hidden", AchCatalog.is_hidden("story_starter") and AchCatalog.is_hidden("fun_play_10h") and not AchCatalog.is_hidden("bat_first_win") and not AchCatalog.is_hidden("chal_nuzlocke"))
	ok("ach_catalogue_templates", AchCatalog.title("story_badge_3") != AchCatalog.title("story_badge_4") and AchCatalog.desc("dex_owned_100").contains("100")
		and AchCatalog.title("chal_nuzlocke") == Lang.t("Nuzlocke") and AchCatalog.desc("chal_nuzlocke").contains(Lang.t("Nuzlocke")))
	# the unlock notice
	var n1 := Notices.from_event({"code": "achievement", "id": "story_starter", "assisted": false})
	var n2 := Notices.from_event({"code": "achievement", "id": "story_starter", "assisted": true})
	ok("ach_notice_text", n1.get("note") == Lang.t("Achievement unlocked: %s") % AchCatalog.title("story_starter") and n2.get("note") == n1.note + " (" + Lang.t("Assisted") + ")", str(n1))
	# the OBS field: absent unless the streamer asks
	var pr := ObsPrefs.new()
	var last := {"id": "bat_first_win", "fam": "em", "t": 300, "as": true, "seat": 1}
	ok("ach_obs_field_off_by_default", pr.value("show_achievement") == false and not ObsState.build({}, pr, [], {}, [], {}, {}, last).has("achievement"))
	pr.set_value("show_achievement", true)
	var feed := ObsState.build({}, pr, [], {}, [], {}, {}, last)
	ok("ach_obs_field_when_on", feed.get("achievement") == {"id": "bat_first_win", "title": AchCatalog.title("bat_first_win"), "assisted": true, "t": 300}
		and not ObsState.build({}, pr).has("achievement"), str(feed.get("achievement")))

func u2d_fixture_states() -> void:
	var kept_cfg := UiPrefs.cfg
	UiPrefs.cfg = ConfigFile.new() # a scratch cfg with no path: nothing is saved
	var empty_saves := {"host": true, "together": false, "auto": [], "slots": [false, false, false], "solo": false}
	var some_saves := {"host": true, "together": true, "mine": "0a1b2c3d-3",
		"auto": [{"id": "0a1b2c3d-6", "t": 1791636740, "zone": "Littleroot Town", "from": "slot:1", "both": true},
			{"id": "0a1b2c3d-2", "t": 1791634000, "zone": "Littleroot Town", "both": false}],
		"slots": [{"id": "0a1b2c3d-3", "t": 1791634500, "zone": "Oldale Town", "both": true}, false, false], "solo": false}
	var none := AchStore.new("user://check_u2d_none.json")
	var some := AchStore.new("user://check_u2d_some.json")
	some.add("em", "bat_first_win", 1791636000, true, 1)
	some.add("em", "story_starter", 1791636100, false, 2)
	for theme in ["dark", "light"]:
		UiPrefs.choose_theme(theme)
		UITheme.rebuild()
		for d in [["phone_360", Vector2(360, 800)], ["wide_1920", Vector2(1920, 1080)]]:
			var view: Vector2 = d[1]
			var screens := {}
			var made := {}
			for k in ["saves_empty", "saves_some", "ach_none", "ach_some", "guide", "spoiler"]:
				var pv := probe_view(view)
				var scr: Control
				match k:
					"saves_empty", "saves_some":
						scr = SavesScreen.new()
						scr.setup(empty_saves if k == "saves_empty" else some_saves)
					"ach_none", "ach_some":
						scr = AchScreen.new()
						scr.setup(none if k == "ach_none" else some, "em", true)
					"guide":
						scr = load("res://route_guide.gd").new()
						scr.setup(guide_status(null, true), {})
					_:
						scr = SpoilerLog.new()
						scr.setup("Line one\nLine two")
				pv[1].add_child(scr)
				screens[k] = scr
				made[k] = pv
			await settle_layout()
			for k in screens:
				var bad := too_wide(screens[k], view.x, 1.0e9, 1.0e9)
				var clip := clipped(screens[k])
				ok("u2d_%s_%s_%s_inside_the_view" % [k, d[0], theme], bad.is_empty() and clip.is_empty(), "%s %s" % [str(bad), str(clip)])
			var emp: Control = screens["saves_empty"]
			ok("u2d_saves_empty_says_so_%s_%s" % [d[0], theme], emp.find_child("saves_empty", true, false) != null)
			ok("u2d_ach_none_says_so_%s_%s" % [d[0], theme], screens["ach_none"].find_child("ach_none", true, false) != null and screens["ach_some"].find_child("ach_none", true, false) == null)
			for k in made:
				made[k][0].queue_free()
	UiPrefs.choose_theme("dark")
	UITheme.rebuild()
	UiPrefs.cfg = kept_cfg
	UITheme.rebuild()
	for p in ["user://check_u2d_none.json", "user://check_u2d_some.json"]:
		DirAccess.remove_absolute(p)

# Visible controls (not under a horizontally scrolling strip, which scrolls by design) that stick out sideways of the view
func u2e_outside(top: Node, view_w: float) -> Array:
	var bad := []
	for c in find_all(top, "Control", []):
		if not c.is_visible_in_tree() or c is ScrollContainer or c.get_global_rect().size.x < 1.0:
			continue
		var in_strip := false
		var p: Node = c.get_parent()
		while p != null and p != top:
			if p is ScrollContainer and p.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED and p.name.begins_with("profile_"):
				in_strip = true
			p = p.get_parent()
		if in_strip:
			continue
		var r: Rect2 = c.get_global_rect()
		if r.position.x < -0.5 or r.end.x > view_w + 0.5:
			bad.append([str(c.name), r])
	return bad

# Sibling rows of every visible box that overlap each other (a row drawn over the next one)
func u2e_overlaps(top: Node) -> Array:
	var bad := []
	for b in find_all(top, "BoxContainer", []):
		if not b.is_visible_in_tree():
			continue
		var kids: Array = b.get_children().filter(func(k): return k is Control and k.visible and k.get_global_rect().size.x > 1.0 and k.get_global_rect().size.y > 1.0)
		for i in kids.size():
			for j in range(i + 1, kids.size()):
				var inter: Rect2 = kids[i].get_global_rect().intersection(kids[j].get_global_rect())
				if inter.size.x > 1.0 and inter.size.y > 1.0:
					bad.append([str(b.name), str(kids[i].name), str(kids[j].name)])
	return bad

func u2e_fixture_states() -> void:
	var kept_cfg := UiPrefs.cfg
	UiPrefs.cfg = ConfigFile.new()
	var ctl = load("res://obs_control.gd").new()
	ctl.setup(ConfigFile.new(), "user://check_u2e_obs.cfg")
	ctl.set_panel(true)
	ctl.on_status(ms1_status())
	for theme in ["dark", "light"]:
		UiPrefs.choose_theme(theme)
		UITheme.rebuild()
		for d in [["phone_360", Vector2(360, 800)], ["wide_1920", Vector2(1920, 1080)]]:
			var view: Vector2 = d[1]
			var compact: bool = view.x < 600.0
			var tag := "%s_%s" % [d[0], theme]
			var screens := {}
			var made := []
			for k in ["home", "page", "search", "none", "rules"]:
				var pv := probe_view(view)
				var sc := SettingsScreen.new()
				if k == "rules":
					sc.scope = SettingsScreen.SCOPE_SAVE
					sc.save_slot = 1
					sc.slot_started = false
					sc.save_choices = [{"slot": 1, "title": "Game 1"}, {"slot": 2, "title": "Game 2"}]
				sc.setup(Settings.new(), ConfigFile.new(), "user://check_u2e.cfg", {}, false)
				sc.set_anchors_preset(Control.PRESET_FULL_RECT)
				pv[1].add_child(sc)
				screens[k] = sc
				made.append(pv)
			await settle_layout()
			screens.page._pick_category("General")
			screens.rules._pick_category("Rules")
			screens.search.set_level("advanced")
			screens.search.search_field.text = "leash"
			screens.search.search_field.text_changed.emit("leash")
			screens.none.search_field.text = "zzzqqq"
			screens.none.search_field.text_changed.emit("zzzqqq")
			await settle_layout()
			for k in screens:
				var sc: Control = screens[k]
				var bad := u2e_outside(sc, view.x)
				var lap := u2e_overlaps(sc)
				var clip := clipped(sc)
				ok("u2e_settings_%s_%s_inside_no_overlap_no_cut" % [k, tag], bad.is_empty() and lap.is_empty() and clip.is_empty(), "%s %s %s" % [str(bad.slice(0, 3)), str(lap.slice(0, 3)), str(clip)])
				ok("u2e_settings_%s_%s_fits" % [k, tag], sc.get_combined_minimum_size().x <= view.x + 0.5, str(sc.get_combined_minimum_size()))
			var home: Control = screens.home
			var page: Control = screens.page
			var rules: Control = screens.rules
			if compact:
				ok("u2e_settings_home_%s_is_the_category_list" % tag, home.cat_scroll.is_visible_in_tree() and not home.tabs.is_visible_in_tree() and not home.rail.is_visible_in_tree()
					and home.find_child("row_Rules", true, false) != null and home.title_label.text == Lang.t("Settings"))
				ok("u2e_settings_page_%s_is_a_page_under_the_bar" % tag, page.tabs.is_visible_in_tree() and not page.cat_scroll.is_visible_in_tree() and page.title_label.text == Lang.t("General"), page.title_label.text)
			else:
				ok("u2e_settings_home_%s_has_the_rail_with_the_search" % tag, home.rail.is_visible_in_tree() and home.rail.is_ancestor_of(home.search_field) and not home.cat_scroll.is_visible_in_tree()
					and home.find_child("cat_Rules", true, false) != null)
				ok("u2e_settings_home_%s_frame_up_to_1200" % tag, home.body.size.x <= 1200.5 and home.body.size.x >= 1000.0, str(home.body.size))
				ok("u2e_settings_page_%s_one_title" % tag, not (page.title_label.is_visible_in_tree() and page.page_title.is_visible_in_tree() and page.title_label.text == page.page_title.text), "%s / %s" % [page.title_label.text, page.page_title.text])
			ok("u2e_settings_search_%s_lists_hits" % tag, screens.search.tabs.get_child(screens.search.search_page).get_child(0).get_children().any(func(c): return str(c.name).begins_with("hit_")))
			ok("u2e_settings_none_%s_says_so" % tag, screens.none.tabs.get_child(screens.none.search_page).get_child(0).find_child("no_match", true, false) != null)
			var cards: Control = rules.find_child("profile_cards", true, false)
			ok("u2e_settings_rules_%s_header_and_profile_cards" % tag, rules.rules_head.is_visible_in_tree() and cards != null and cards.is_visible_in_tree() and cards.get_child(0).get_child_count() >= 3
				and rules.find_child("profile_pick", true, false) != null and not rules.find_child("profile_pick", true, false).visible and rules.find_child("profiles_info", true, false) != null)
			if cards != null:
				var cr: Rect2 = cards.get_global_rect()
				ok("u2e_settings_rules_%s_profile_strip_inside" % tag, cr.position.x >= -0.5 and cr.end.x <= view.x + 0.5 and cr.size.y >= 70.0, str(cr))
			for pv in made:
				pv[0].queue_free()
			await process_frame
			# the stream panel
			var spv := probe_view(view)
			var panel = StreamPanel.new()
			spv[1].add_child(panel)
			panel.show_feed(ctl.feed(), ctl.icons, StreamPrefs.new())
			panel.fit(compact, view.x, minf(view.y, 240.0))
			await settle_layout()
			var pr: Rect2 = panel.get_global_rect()
			ok("u2e_stream_panel_%s_inside_the_view" % tag, pr.position.x >= -0.5 and pr.end.x <= view.x + 0.5 and pr.size.x > 40.0 and pr.size.y > 20.0 and u2e_outside(panel, view.x).is_empty() and clipped(panel).is_empty(), str(pr))
			spv[0].queue_free()
			await process_frame
			# a 2-action dialog and a 3-action one (a bottom sheet on a compact view)
			for n in [2, 3]:
				var dv := probe_view(view)
				var host := Control.new()
				dv[1].add_child(host)
				var acts := [{"text": "Keep the games on this device", "kind": "primary", "name": "act_a"}, {"text": "Save the file", "name": "act_b"}]
				if n == 3:
					acts.insert(1, {"text": "Open the folder", "name": "act_c"})
				acts[acts.size() - 1]["cancel"] = true
				var dlg: Control = ChoiceDialog.open("Export the games", "Pick one of the ways to keep them.", acts, {"owner": host, "name": "u2e_dialog_%d" % n})
				await settle_layout()
				var r: Rect2 = dlg.panel.get_global_rect()
				var sheet: bool = compact and n == 3
				ok("u2e_dialog_%d_%s_variation" % [n, tag], dlg.panel.theme_type_variation == ("SheetPanel" if sheet else "DialogPanel") and dlg._sheet == sheet, dlg.panel.theme_type_variation)
				ok("u2e_dialog_%d_%s_inside_no_cut" % [n, tag], r.position.x >= -0.5 and r.end.x <= view.x + 0.5 and r.position.y >= -0.5 and r.end.y <= view.y + 0.5 and u2e_outside(dlg.panel, view.x).is_empty()
					and u2e_overlaps(dlg.panel).is_empty() and clipped(dlg.panel).is_empty(), "%s %s %s" % [str(r), str(u2e_overlaps(dlg.panel).slice(0, 3)), str(clipped(dlg.panel))])
				if sheet:
					ok("u2e_dialog_3_%s_sheet_sits_at_the_bottom" % tag, r.size.x >= view.x - 56.0 and r.end.y >= view.y - 40.0, str(r))
				ChoiceDialog.reset()
				dv[0].queue_free()
				await process_frame
	UiPrefs.choose_theme("dark")
	UITheme.rebuild()
	UiPrefs.cfg = kept_cfg
	UITheme.rebuild()
	DirAccess.remove_absolute("user://check_u2e_obs.cfg")

func achievements_screen_checks() -> void:
	var s := AchStore.new("user://check_ach_screen.json")
	s.add("em", "bat_first_win", 1791636000, true, 1)
	var sc := AchScreen.new()
	sc.setup(s, "em", true)
	root.add_child(sc)
	await process_frame
	await process_frame
	var tile := sc.find_child("ach_story_starter", true, false)
	var title: Label = tile.find_child("title", true, false)
	var desc: Label = tile.find_child("desc", true, false)
	ok("ach_screen_hides_a_story_entry", title.text == "???" and desc.text == Lang.t("Hidden achievement: keep playing to find it.") and tile.find_child("when", true, false) == null)
	var open_tile := sc.find_child("ach_bat_first_win", true, false)
	ok("ach_screen_marks_an_assisted_unlock", open_tile.find_child("assisted_tag", true, false) != null and (open_tile.find_child("title", true, false) as Label).text == AchCatalog.title("bat_first_win")
		and (open_tile.find_child("assisted_tag", true, false) as Label).text == Lang.t("Assisted"))
	var locked := sc.find_child("ach_bat_trainers_50", true, false)
	ok("ach_screen_shows_a_locked_visible_entry", (locked.find_child("title", true, false) as Label).text == AchCatalog.title("bat_trainers_50") and locked.find_child("assisted_tag", true, false) == null)
	ok("ach_screen_counts", (sc.find_child("progress", true, false) as Label).text == Lang.t("Unlocked %d of %d") % [1, 60])
	s.add("em", "story_starter", 1791636500, false, 0)
	sc.refresh()
	await process_frame
	var shown := sc.find_child("ach_story_starter", true, false)
	ok("ach_screen_reveals_an_unlocked_story_entry", (shown.find_child("title", true, false) as Label).text == AchCatalog.title("story_starter") and shown.find_child("assisted_tag", true, false) == null
		and shown.find_child("when", true, false) != null, (shown.find_child("title", true, false) as Label).text)
	(sc.find_child("fam_rr41", true, false) as Button).pressed.emit()
	await process_frame
	ok("ach_screen_changes_family", sc.fam == "rr41" and (sc.find_child("progress", true, false) as Label).text == Lang.t("Unlocked %d of %d") % [0, 58]
		and sc.find_child("ach_dex_owned_500", true, false) != null and sc.find_child("ach_dex_owned_200", true, false) == null)
	# The Hard badge and its two achievements are earned on Radical Red by a run played with Extreme+ (no family in
	# NO_BADGE_FAMILIES), so no row there shows a why; a tile already unlocked shows no why; the titles carry the new name
	(sc.find_child("fam_rr41", true, false) as Button).pressed.emit()
	await process_frame
	var rr_bad := []
	for id in ["dif_extreme_badges_4", "dif_extreme_clear"]:
		var t2 := sc.find_child("ach_" + id, true, false)
		if t2 == null or t2.find_child("why", true, false) != null:
			rr_bad.append(id)
	ok("ach_rr41_badge_and_its_two_achievements_have_no_why", rr_bad.is_empty() and AchCatalog.unavailable_why("rr41", "dif_extreme_clear") == "", str(rr_bad))
	ok("ach_rr41_other_difficulty_rows_have_no_why", sc.find_child("ach_dif_extreme_hack_hardest", true, false).find_child("why", true, false) == null
		and sc.find_child("ach_bat_first_win", true, false).find_child("why", true, false) == null)
	var plus_why: Label = sc.find_child("ach_dif_extreme_plus_clear", true, false).find_child("why", true, false)
	ok("ach_rr41_extreme_plus_has_no_why", plus_why == null, str(plus_why))
	ok("ach_catalog_extreme_plus_why_by_family", AchCatalog.unavailable_why("em", "dif_extreme_plus_clear") == "" and AchCatalog.unavailable_why("fr", "dif_extreme_plus_clear") == "" and AchCatalog.unavailable_why("rr41", "dif_extreme_plus_clear") == ""
		and AchCatalog.NO_BADGE_FAMILIES.is_empty())
	var s3 := AchStore.new("user://check_ach_screen3.json")
	s3.add("rr41", "dif_extreme_clear", 1791637000, false, 0)
	var sc3 := AchScreen.new()
	sc3.setup(s3, "rr41", true)
	root.add_child(sc3)
	await process_frame
	ok("ach_rr41_earned_badge_achievement_shows_when_and_no_why", sc3.find_child("ach_dif_extreme_clear", true, false).find_child("why", true, false) == null
		and sc3.find_child("ach_dif_extreme_clear", true, false).find_child("when", true, false) != null
		and sc3.find_child("ach_dif_extreme_badges_4", true, false).find_child("why", true, false) == null)
	sc3.queue_free()
	DirAccess.remove_absolute("user://check_ach_screen3.json")
	var all_why := true
	for fam in ["em", "fr"]:
		for id in ["dif_extreme_badges_4", "dif_extreme_clear", "dif_extreme_hack_hardest"]:
			all_why = all_why and AchCatalog.unavailable_why(fam, id) == ""
	ok("ach_no_game_lists_the_badge_as_unavailable", all_why and AchCatalog.unavailable_why("rr41", "dif_extreme_clear") == "" and AchCatalog.unavailable_why("rr41", "dif_extreme_hack_hardest") == "")
	var named_ok: bool = AchCatalog.title("dif_extreme_clear") == "Hard" and AchCatalog.title("dif_extreme_hack_hardest") == "Hard, hardest mode" and AchCatalog.desc("dif_extreme_badges_4").contains("Hard")
	for id in ["dif_extreme_badges_4", "dif_extreme_clear", "dif_extreme_hack_hardest"]:
		named_ok = named_ok and not AchCatalog.full(id).contains("Extreme")
	ok("ach_badge_achievements_carry_the_new_name", named_ok, AchCatalog.full("dif_extreme_clear"))
	(sc.find_child("fam_em", true, false) as Button).pressed.emit()
	await process_frame
	# one grid per group, the hidden ones not told apart from their count
	var grids := find_all(sc, "GridContainer", [])
	ok("ach_screen_one_grid_per_group", grids.size() == 7 and grids.all(func(g): return g.columns >= 1), str(grids.size()))
	# the switch and the file
	var toggled := []
	sc.tracking_changed.connect(func(on: bool): toggled.append(on))
	(sc.find_child("tracking", true, false) as BaseButton).button_pressed = false
	ok("ach_screen_tracking_switch", toggled == [false] and not sc.tracking)
	var export_path := "user://check_ach_export.json"
	DirAccess.remove_absolute(export_path)
	sc.save_picker = func(file_name: String, on_path: Callable): on_path.call(export_path if file_name == "achievements.json" else "")
	(sc.find_child("export", true, false) as Button).pressed.emit()
	await process_frame
	ok("ach_screen_exports", FileAccess.file_exists(export_path) and AchStore.parse(FileAccess.get_file_as_string(export_path)).entries.size() == 2 and dlg_named("export_done_dialog") != null)
	clear_dialogs()
	var s2 := AchStore.new("user://check_ach_screen2.json")
	s2.add("fr", "col_rods", 5)
	var sc2 := AchScreen.new()
	sc2.setup(s2, "fr", true)
	root.add_child(sc2)
	await process_frame
	var told := []
	sc2.imported.connect(func(): told.append(true))
	sc2.open_picker = func(_filter: String, on_path: Callable): on_path.call(export_path)
	(sc2.find_child("import", true, false) as Button).pressed.emit()
	await process_frame
	ok("ach_screen_imports", s2.count() == 3 and s2.has("fr", "col_rods") and s2.has("em", "bat_first_win") and told == [true] and dlg_named("import_done_dialog") != null
		and FileAccess.file_exists("user://check_ach_screen2.json"))
	clear_dialogs()
	ach_text("user://check_ach_junk.json", "this is not an achievements file")
	sc2.open_picker = func(_filter: String, on_path: Callable): on_path.call("user://check_ach_junk.json")
	(sc2.find_child("import", true, false) as Button).pressed.emit()
	await process_frame
	ok("ach_screen_refuses_a_junk_file", s2.count() == 3 and dlg_named("import_error_dialog") != null)
	clear_dialogs()
	sc.queue_free()
	sc2.queue_free()
	for p in ["user://check_ach_screen.json", "user://check_ach_screen2.json", "user://check_ach_junk.json", export_path]:
		DirAccess.remove_absolute(p)
	await process_frame

# The portal in a game: the flag that makes the client look (extras.ac), the status line's unlocks, the notice, the entry point
func achievements_in_the_game() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var core := FakeCore.new()
	main.core = core
	main.touch = true
	main.ach_store = AchStore.new("user://check_ach_main.json")
	main._game_screen()
	await process_frame
	main._send_extras()
	ok("ach_flag_reaches_the_client", main.ach_on and core.lua.back().contains(",ac=true}") and core.lua.back() == main._extras_call(), core.lua.back())
	ok("ach_flag_is_not_in_the_bare_call", not main.extras_prefs.lua_call().contains("ac=") and main.extras_prefs.lua_call(false, false, true).ends_with(",ac=true})"))
	# a reconnect: the client is told again once it is back
	var st := status_line(true, {})
	st["reconnecting"] = true
	main._on_status(st)
	core.lua.clear()
	main._on_status(status_line(true, {}))
	ok("ach_flag_is_kept_on_a_reconnect", core.lua.size() >= 1 and core.lua.any(func(l): return l.contains(",ac=true}")), str(core.lua))
	# the status line's unlocks
	var a := status_line(true, {})
	a["x"] = {"ach": {"seq": 2, "fam": "em", "ev": [{"id": "story_starter", "n": 1, "as": 0, "seat": 1}, {"id": "bat_first_win", "n": 2, "as": 1, "seat": 1}]}}
	main._on_status(a)
	ok("ach_unlocks_are_stored", main.ach_store.has("em", "story_starter") and main.ach_store.get_entry("em", "bat_first_win").get("as") == true and FileAccess.file_exists("user://check_ach_main.json"))
	ok("ach_unlock_is_told", main.notice.text.begins_with(Lang.t("Achievement unlocked: %s") % AchCatalog.title("bat_first_win")) and main.notice.text.ends_with("(" + Lang.t("Assisted") + ")"), main.notice.text)
	main._dismiss_notice()
	main._on_status(a)
	ok("ach_repeat_status_is_quiet", main.notice.text == "" and main.ach_store.count() == 2)
	ok("ach_obs_gets_the_newest", main.obs_ctl.last_ach.get("id") == main.ach_store.last_entry().id)
	# off: the flag goes, the status line is not kept, what was unlocked stays
	main.ach_on = false
	main._send_extras()
	ok("ach_off_drops_the_flag", not core.lua.back().contains("ac=true"), core.lua.back())
	var b := status_line(true, {})
	b["x"] = {"ach": {"seq": 3, "fam": "em", "ev": [{"id": "story_champion", "n": 3, "as": 0, "seat": 1}]}}
	main._on_status(b)
	ok("ach_off_keeps_the_old_and_ignores_the_new", main.ach_store.count() == 2 and not main.ach_store.has("em", "story_champion"))
	main.ach_on = true
	# the counts of the locked counting achievements (x.ach.p): kept per game, never past the goal, never on a hidden one
	var c := status_line(true, {})
	c["x"] = {"ach": {"fam": "em", "p": {"who": "RED", "tid": 7, "n": {"tr": 31, "st": 25000, "pm": 190, "pc": 4}}}}
	main._on_status(c)
	ok("ach_counts_are_stored", main.ach_store.count_for("em", "bat_trainers_50") == [31, 50] and main.ach_store.count_for("em", "bat_steps_20k") == [20000, 20000],
		str(main.ach_store.progress))
	ok("ach_counts_nothing_for_others", main.ach_store.count_for("em", "bat_catch_100").is_empty() and main.ach_store.count_for("em", "fun_play_10h").is_empty()
		and main.ach_store.count_for("em", "bat_first_win").is_empty() and main.ach_store.count_for("fr", "bat_trainers_50").is_empty())
	c["x"] = {"ach": {"fam": "em", "p": {"who": "RED", "tid": 7, "n": {"tr": 33}}}}
	main._on_status(c)
	ok("ach_counts_apart_keep_the_pair_ones", main.ach_store.count_for("em", "bat_trainers_50") == [33, 50] and main.ach_store.count_for("em", "coop_caught_25") == [4, 25])
	var reread := AchStore.new(main.ach_store.path)
	ok("ach_counts_are_in_the_file_not_in_the_export", reread.load_file() == "" and reread.progress == main.ach_store.progress and not main.ach_store.to_text().contains("progress"))
	c["x"] = {"ach": {"fam": "em", "p": {"who": "MAY", "tid": 8, "n": {"tr": 2}}}}
	main._on_status(c)
	ok("ach_counts_of_another_save_start_over", main.ach_store.count_for("em", "bat_trainers_50") == [2, 50] and main.ach_store.count_for("em", "coop_caught_25").is_empty())
	c["x"] = {"ach": {"fam": "em", "p": {"who": "MAY", "tid": 8, "n": {"tr": 31, "pm": 190}}}}
	main._on_status(c)
	# the entry point, from the Saves screen
	main._open_saves()
	await process_frame
	var entry: Button = main.saves_screen.find_child("Achievements", true, false)
	ok("ach_entry_in_the_saves_screen", entry != null and main.ach_screen == null)
	entry.pressed.emit()
	await process_frame
	ok("ach_entry_opens_the_screen", main.ach_screen != null and main.ach_screen.fam == "em" and main.ach_screen.find_child("ach_story_starter", true, false) != null)
	var tr_row: Control = main.ach_screen.find_child("ach_bat_trainers_50", true, false)
	var tr_bar: ProgressBar = tr_row.find_child("bar", true, false)
	ok("ach_row_says_how_far", tr_bar != null and tr_bar.value == 31 and tr_bar.max_value == 50 and (tr_row.find_child("value", true, false) as Label).text == Lang.t("%d of %d") % [31, 50])
	var hours: Label = main.ach_screen.find_child("ach_coop_hours_10", true, false).find_child("value", true, false)
	ok("ach_row_minutes_are_hours", hours != null and hours.text == Lang.t("%d of %d") % [3, 10])
	var rows_without := ["ach_fun_play_10h", "ach_bat_catch_100", "ach_col_shiny"]
	ok("ach_rows_without_a_count", rows_without.all(func(n: String) -> bool: return main.ach_screen.find_child(n, true, false).find_child("count", true, false) == null))
	ok("ach_counts_use_the_language_separator", main.ach_screen.number(12408) == "12,408" and main.ach_screen.number(50) == "50" and main.ach_screen.number(1000000) == "1,000,000")
	var open_first := true
	for grid: Node in main.ach_screen.find_children("grid_*", "GridContainer", true, false):
		var seen_secret := false
		for row: Node in grid.get_children():
			var id := String(row.name).trim_prefix("ach_")
			var secret: bool = AchCatalog.is_hidden(id) and not main.ach_store.has(main.ach_screen.fam, id)
			open_first = open_first and (secret or not seen_secret)
			seen_secret = seen_secret or secret
	ok("ach_hidden_rows_come_last_in_their_group", open_first)
	var whose: Label = main.ach_screen.find_child("counts_of", true, false)
	ok("ach_says_whose_counts", whose.visible and whose.text == Lang.t("Counts from %s's game (ID %05d).") % ["MAY", 8], whose.text)
	c["x"] = {"ach": {"fam": "em", "p": {"who": "MAY", "tid": 8, "n": {"tr": 40}}}}
	main._on_status(c)
	ok("ach_row_is_touched_in_place", main.ach_screen.find_child("ach_bat_trainers_50", true, false) == tr_row and tr_bar.value == 40)
	main.ach_screen.show_family("fr")
	await process_frame
	ok("ach_no_game_no_counts", main.ach_screen.find_children("count", "", true, false).is_empty() and not main.ach_screen.find_child("counts_of", true, false).visible)
	main.ach_screen.show_family("em")
	await process_frame
	var tracking_box: BaseButton = main.ach_screen.find_child("tracking", true, false)
	tracking_box.button_pressed = false
	ok("ach_screen_switch_reaches_the_client", not main.ach_on and not core.lua.back().contains("ac=true") and main.cfg.get_value("achievements", "on", true) == false, core.lua.back())
	tracking_box.button_pressed = true
	ok("ach_screen_switch_back_on", main.ach_on and core.lua.back().contains(",ac=true}"))
	main._toggle_menu() # Esc: the Achievements screen first, then Saves
	await process_frame
	ok("ach_esc_closes_one_screen_at_a_time", main.ach_screen == null and main.saves_screen != null)
	main._toggle_menu()
	await process_frame
	ok("ach_esc_then_saves", main.saves_screen == null)
	main.queue_free()
	DirAccess.remove_absolute("user://check_ach_main.json")
	await process_frame

# Every visible Control under `top` (any class) that sticks out of the view, as [name, rect]
func u2f_outside(top: Node, view: Vector2) -> Array:
	var bad := []
	var walk := func(n: Node, me: Callable) -> void:
		if n is Control and n.is_visible_in_tree() and not n is ScrollContainer and n.get_global_rect().size.x > 1.0:
			var r: Rect2 = n.get_global_rect()
			if r.position.x < -0.5 or r.end.x > view.x + 0.5 or r.position.y < -0.5 or r.end.y > view.y + 0.5:
				bad.append([str(n.name), r])
		for c in n.get_children():
			me.call(c, me)
	walk.call(top, walk)
	return bad

# The top of the touch keys on an upright game screen (the strip above it is the room for the band and the partner indicator)
func u2f_keys_top(main: Node, view: Vector2) -> float:
	var top := view.y
	for k: Control in main.pad.controls.values():
		if k.visible:
			top = minf(top, k.get_global_rect().position.y)
	return top

func u2f_fixture_states() -> void:
	var kept_cfg := UiPrefs.cfg
	var kept_path := UiPrefs.path
	UiPrefs.cfg = ConfigFile.new()
	UiPrefs.path = "" # the choices stay in memory
	var shared := {"capture": "free", "exp": "original", "legendaries": "each", "free_mode": false}
	for theme in ["dark", "light"]:
		UiPrefs.choose_theme(theme)
		UITheme.rebuild()
		for d in [["phone_360", Vector2(360, 800)], ["wide_1920", Vector2(1920, 1080)]]:
			var view: Vector2 = d[1]
			var compact: bool = view.x < 600.0
			var tag := "%s_%s" % [d[0], theme]
			# ---- the Menu: the grid (a list on a phone upright), the requests row, the requests sheet
			var pv := probe_view(view)
			var main = load("res://main.tscn").instantiate()
			pv[1].add_child(main)
			await settle_layout()
			main.core = FakeCore.new()
			main.local_info = {}
			main.touch = compact
			main._game_screen()
			main._on_status(status_line(false, {"guest": true, "shared": shared, "reqs": [], "mine": []}))
			main._fill_menu()
			main.menu.show()
			await settle_layout()
			var resume_text := "Resume"
			var tiles: Array = main.menu_grid.get_children()
			var mr: Rect2 = main.menu.get_global_rect()
			ok("u2f_menu_%s_grid_inside_no_overlap_no_cut" % tag, Rect2(Vector2.ZERO, view).grow(0.5).encloses(mr) and u2e_outside(main.menu, view.x).is_empty() and u2e_overlaps(main.menu).is_empty() and clipped(main.menu).is_empty(),
				"%s %s %s %s" % [mr, str(u2e_outside(main.menu, view.x).slice(0, 3)), str(u2e_overlaps(main.menu).slice(0, 3)), str(clipped(main.menu))])
			ok("u2f_menu_%s_has_the_tiles" % tag, tiles.size() >= 4 and button(main.menu_box, resume_text) != null and button(main.menu_box, "Quit to menu") != null
				and main.menu_box.find_child("requests_row", true, false) == null and button(main.menu_box, "Room") != null and button(main.menu_box, "Achievements") != null)
			if compact:
				ok("u2f_menu_%s_is_one_column_of_rows" % tag, main.menu_grid.columns == 1 and absf(tiles[0].get_global_rect().position.x - tiles[1].get_global_rect().position.x) < 1.0, str(main.menu_grid.columns))
			else:
				ok("u2f_menu_%s_is_a_two_column_grid" % tag, main.menu_grid.columns == 2 and absf(tiles[0].get_global_rect().position.y - tiles[1].get_global_rect().position.y) < 1.0
					and tiles[1].get_global_rect().position.x > tiles[0].get_global_rect().end.x - 1.0, str(main.menu_grid.columns))
			var quit: Button = button(main.menu_box, "Quit to menu")
			ok("u2f_menu_%s_quit_is_a_danger_ghost_at_the_bottom" % tag, quit.theme_type_variation == "DangerGhostButton" and quit.get_index() == main.menu_box.get_child_count() - 1
				and button(main.menu_box, resume_text).theme_type_variation == "PrimaryButton" and button(main.menu_box, resume_text).get_index() == 0)
			# a request: one row with the count; the sheet is its own page, never a card and a dialog at once
			main._on_status(status_line(true, {"guest": false, "shared": shared, "reqs": [{"id": 3, "k": "capture", "v": "one"}, {"id": 4, "k": "free_mode", "v": true}], "mine": []}))
			main._fill_menu()
			await settle_layout()
			var row: Control = main.menu_box.find_child("requests_row", true, false)
			ok("u2f_menu_%s_requests_row_at_the_top_with_a_badge" % tag, row != null and row.get_index() == 1 and find_all(row, "Label", []).any(func(l): return l.text == "2")
				and buttons_named(main.menu_box, "Accept").is_empty() and open_dialogs().is_empty())
			ok("u2f_menu_%s_with_the_row_inside_no_overlap_no_cut" % tag, Rect2(Vector2.ZERO, view).grow(0.5).encloses(main.menu.get_global_rect()) and u2e_outside(main.menu, view.x).is_empty() and u2e_overlaps(main.menu).is_empty() and clipped(main.menu).is_empty(),
				"%s %s %s" % [str(u2e_outside(main.menu, view.x).slice(0, 3)), str(u2e_overlaps(main.menu).slice(0, 3)), str(clipped(main.menu))])
			row.pressed.emit()
			await settle_layout()
			ok("u2f_requests_%s_sheet" % tag, main.menu_page == "requests" and buttons_named(main.menu_box, "Accept").size() == 2 and buttons_named(main.menu_box, "Reject").size() == 2 and button(main.menu_box, "Back") != null
				and main.menu_grid == null and button(main.menu_box, "Quit to menu") == null and open_dialogs().is_empty())
			ok("u2f_requests_%s_inside_no_overlap_no_cut" % tag, Rect2(Vector2.ZERO, view).grow(0.5).encloses(main.menu.get_global_rect()) and u2e_outside(main.menu, view.x).is_empty() and u2e_overlaps(main.menu).is_empty() and clipped(main.menu).is_empty(),
				"%s %s %s" % [str(u2e_outside(main.menu, view.x).slice(0, 3)), str(u2e_overlaps(main.menu).slice(0, 3)), str(clipped(main.menu))])
			main._toggle_menu() # Esc on the sheet: the Menu again, still open
			ok("u2f_requests_%s_back_returns_to_the_menu" % tag, main.menu_page == "menu" and main.menu.visible and main.menu_box.find_child("requests_row", true, false) != null)
			main.menu.hide()
			# ---- the game screen at each [video] scale and position, with the status band and the partner indicator on and off
			main._on_status(status_line(false, {"guest": true, "shared": shared, "reqs": [], "mine": []}))
			var safe := SafeFrame.rect(view)
			for scale in ["integer", "fit"]:
				for pos in ["default", "top", "centre"]:
					for band in [false, true]:
						for hint in [false, true]:
							VideoPrefs.set_value("scale", scale)
							if UiPrefs.cfg.has_section_key("video", "position"):
								UiPrefs.cfg.erase_section_key("video", "position")
							if pos != "default":
								VideoPrefs.set_value("position", pos)
							main.overlay_prefs.set_value("show_band", band)
							main.overlay_prefs.set_value("show_hint", hint)
							main._update_boxes(false)
							main._place_screen()
							await settle_layout()
							var gtag := "%s_%s_%s_band%s_hint%s" % [tag, scale, pos, band, hint]
							var pic: Rect2 = main.screen.get_global_rect()
							var bad := []
							if not Rect2(Vector2.ZERO, view).grow(0.5).encloses(pic):
								bad.append("picture %s outside %s" % [pic, view])
							var raw := GameLayout.picture(view, safe, compact)
							if scale == "integer" and (pic.size.x < raw.size.x - 0.5 and absf(fmod(pic.size.x, 240.0)) > 0.01):
								bad.append("integer picture %s is not a multiple of 240" % pic.size)
							if scale == "fit" and absf(pic.size.x - raw.size.x) > 0.5:
								bad.append("fit picture %s is not the room's %s" % [pic.size, raw.size])
							if compact:
								var keys_top := u2f_keys_top(main, view)
								var above := pic.position.y - safe.position.y
								var below := keys_top - pic.end.y
								var used: bool = band or hint
								if used:
									if pos == "centre": # the player's choice: centred in the room, the strip is what is left of it
										if absf(above - maxf((view.y - safe.position.y - GameLayout.KEYS_ROOM - pic.size.y) / 2.0, 0.0)) > 1.0:
											bad.append("centre: gap above %.1f" % above)
									elif absf(above) > 1.0:
										bad.append("top: picture %.1f from the top edge" % above)
									if band and main.hud.visible:
										var h: Rect2 = main.hud.get_global_rect()
										if h.position.y < pic.end.y - 1.0 or h.end.y > keys_top + 1.0:
											bad.append("status band %s outside the strip %s..%s" % [h, pic.end.y, keys_top])
								else:
									if pos == "top":
										if absf(above) > 1.0: # the player's own choice stays at the top edge
											bad.append("explicit top moved: %.1f" % above)
									elif absf(above - maxf((view.y - safe.position.y - GameLayout.KEYS_ROOM - pic.size.y) / 2.0, 0.0)) > 1.0: # no band, no indicator: the free room is split, not one dead block under the picture
										bad.append("dead band: %.1f above, %.1f below" % [above, below])
								if keys_top < pic.end.y - 0.5 and not (scale == "fit"):
									bad.append("keys %s over the picture %s" % [keys_top, pic.end.y])
							else:
								if absf(pic.get_center().x - view.x / 2.0) > 1.0:
									bad.append("desktop picture not centred: %s" % pic)
							bad.append_array(u2f_outside(main.game, view).map(func(b): return "outside %s" % str(b)))
							ok("u2f_game_%s_geometry" % gtag, bad.is_empty(), "\n".join(bad.slice(0, 4)))
			# the defaults of a fresh profile: sharp whole multiples on a desktop, the picture at the top
			UiPrefs.cfg.erase_section_key("video", "scale")
			if UiPrefs.cfg.has_section_key("video", "position"):
								UiPrefs.cfg.erase_section_key("video", "position")
			ok("u2f_game_%s_defaults" % tag, VideoPrefs.value("scale") == VideoPrefs.default_scale() and VideoPrefs.value("position") == "top" and (VideoPrefs.default_scale() == "integer") == OS.has_feature("pc"))
			main.core = null
			main.queue_free()
			pv[0].queue_free()
			await process_frame
	# ---- the two editors, each with its bar: upright, a desktop and a phone sideways
	for theme in ["dark", "light"]:
		UiPrefs.choose_theme(theme)
		UITheme.rebuild()
		for d in [["phone_360", Vector2(360, 800)], ["wide_1920", Vector2(1920, 1080)], ["phone_land", Vector2(800, 360)]]:
			var view: Vector2 = d[1]
			var tag := "%s_%s" % [d[0], theme]
			var safe := SafeFrame.rect(view)
			for scale in ["integer", "fit"]:
				VideoPrefs.set_value("scale", scale)
				var epv := probe_view(view)
				var ed := LayoutEditor.new()
				ed.setup(TouchPrefs.new(), ConfigFile.new(), "user://check_u2f_layout.cfg")
				epv[1].add_child(ed)
				var opv := probe_view(view)
				var oed := OverlayEditor.new()
				oed.setup(OverlayPrefs.new(), ConfigFile.new(), "user://check_u2f_overlay.cfg")
				oed.touch = true
				opv[1].add_child(oed)
				await settle_layout()
				await settle_layout()
				for e in [["touch", ed, ed.panel], ["overlay", oed, oed._panel]]:
					var panel: PanelContainer = e[2]
					var br: Rect2 = panel.get_global_rect()
					var keys: Array[Rect2] = []
					if e[0] == "touch":
						for k: Control in ed.pad.controls.values():
							if k.visible:
								keys.append(k.get_global_rect())
					else:
						for r: Rect2 in preload("res://touch_pad.gd").default_rects(safe, GameLayout.placed(view, safe, true, oed._strip_used()), 1.0, view.y > view.x).values():
							keys.append(r)
					var hit := keys.filter(func(k): return br.intersects(k.grow(-1.0)))
					var etag := "%s_%s_%s" % [e[0], tag, scale]
					ok("u2f_editor_%s_bar_never_covers_a_key" % etag, hit.is_empty() and Rect2(Vector2.ZERO, view).grow(0.5).encloses(br), "%s over %s in %s" % [br, str(hit.slice(0, 2)), view])
					ok("u2f_editor_%s_inside_no_overlap_no_cut" % etag, u2e_outside(panel, view.x).is_empty() and u2e_overlaps(panel).is_empty() and clipped(panel).is_empty(),
						"%s %s %s" % [str(u2e_outside(panel, view.x).slice(0, 3)), str(u2e_overlaps(panel).slice(0, 3)), str(clipped(panel))])
					var done: Button = button(panel, "Done")
					var reset: Button = button(panel, "Reset to default") if e[0] == "touch" else button(panel, "Reset places")
					ok("u2f_editor_%s_done_primary_reset_ghost_help_behind_an_i" % etag, done != null and done.theme_type_variation == "PrimaryButton" and reset != null and reset.theme_type_variation == "GhostButton"
						and panel.find_child("info_button", true, false) != null and find_all(panel, "Label", []).filter(func(l): return l.theme_type_variation == "DimLabel" and l.text.contains("Drag")).is_empty())
					if e[0] == "touch":
						ok("u2f_editor_%s_picture_honours_the_scale" % etag, (scale == "fit") == (absf(fmod(ed._picture.size.x, 240.0)) > 0.01 or ed._picture.size.x >= GameLayout.picture(view, safe, true).size.x - 0.5), "%s %s" % [scale, ed._picture.size])
				# Reset asks first, then resets; Done closes
				var ck: String = ed.pad.controls.keys()[0]
				ed.prefs.set_place(ed.orient, ck, 0.5, 0.5, 1.5)
				var before: Variant = ed.pad.place_of(ck)
				button(ed.panel, "Reset to default").pressed.emit()
				await settle_layout()
				var dlg := dlg_named("reset_dialog")
				ok("u2f_editor_touch_%s_reset_confirms_first" % tag, dlg != null and ed.pad.place_of(ck) == before, str(open_dialogs().map(func(x): return x.name)))
				if dlg != null:
					button(dlg, "Reset to default").pressed.emit()
					await settle_layout()
					ok("u2f_editor_touch_%s_reset_after_the_confirm" % tag, ed.pad.place_of(ck) != before)
				clear_dialogs()
				oed.prefs.set_custom("hint", 0.2, 0.2)
				button(oed._panel, "Reset places").pressed.emit()
				await settle_layout()
				var odlg := dlg_named("reset_dialog")
				ok("u2f_editor_overlay_%s_reset_confirms_first" % tag, odlg != null and not oed.prefs.custom.is_empty(), str(open_dialogs().map(func(x): return x.name)))
				if odlg != null:
					button(odlg, "Reset places").pressed.emit()
					await settle_layout()
					ok("u2f_editor_overlay_%s_reset_after_the_confirm" % tag, oed.prefs.custom.is_empty())
				clear_dialogs()
				var closed_n := [0]
				ed.closed.connect(func(): closed_n[0] += 1)
				oed.closed.connect(func(): closed_n[0] += 1)
				button(ed.panel, "Done").pressed.emit()
				button(oed._panel, "Done").pressed.emit()
				ok("u2f_editor_%s_done_closes" % tag, closed_n[0] == 2)
				epv[0].queue_free()
				opv[0].queue_free()
				await process_frame
	VideoPrefs.set_value("scale", VideoPrefs.default_scale())
	UiPrefs.choose_theme("dark")
	UITheme.rebuild()
	UiPrefs.cfg = kept_cfg
	UiPrefs.path = kept_path
	UITheme.rebuild()
	for p in ["user://check_u2f_layout.cfg", "user://check_u2f_overlay.cfg"]:
		DirAccess.remove_absolute(p)

func _initialize() -> void:
	if not start_run():
		return
	await process_frame # the main loop is running before the first test builds nodes
	extras_logic()
	trio_arrivals()
	await extras_in_the_game()
	achievements_logic()
	await achievements_screen_checks()
	await u2d_fixture_states()
	await u2e_fixture_states()
	await u2f_fixture_states()
	await achievements_in_the_game()
	route_guide_logic()
	await route_guide_in_the_game()
	await story_invite()
	finish_run()
