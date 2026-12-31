# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "core" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): logic, library, slots, hacks in the lobby, saves and checkpoints.
# Prints "UI name=ok|FAIL detail" and "UI done failed=N". COOP_PORTAL_CFG must point to a scratch cfg: the checks write settings.
extends "res://tests/ui/ui_base.gd"

func slot_del(main: Node, sha: String, slot: int) -> Button:
	for l in main._slot_lines(sha):
		if l.size() > 3 and int(l[3]) == slot:
			var b := Button.new()
			b.text = "Delete game"
			b.pressed.connect(l[2])
			return b
	return null

func logic() -> void:
	# the status channel
	var line := '@@coop-status {"in_room":true,"partner":true,"paused":false,"room":"AB12","silent":false,"v":1}'
	var st := Portal.parse_status(line)
	ok("status_parse", st.get("room") == "AB12" and st.get("partner") == true)
	ok("status_notice_is_not_status", Portal.parse_status("Room AB12: waiting").is_empty() and Portal.parse_status("@@coop-status {bad").is_empty())
	Portal.rnd_log_reset()
	var big := ""
	while big.length() < 130000:
		big += "Wild Route %d slot: Wooper (was Pidgey), levels 3-5\n" % big.length()
	var chunks: Array = []
	var pos := 0
	while pos < big.length():
		var cut := mini(pos + 3000, big.length())
		chunks.append(big.substr(pos, cut - pos))
		pos = cut
	var chunk_lines: Array = []
	var longest := 0
	for ci in chunks.size():
		var cl: String = Portal.RNDLOG_PREFIX + JSON.stringify({"sig": "7:130k", "i": ci + 1, "n": chunks.size(), "t": chunks[ci]})
		chunk_lines.append(cl)
		longest = maxi(longest, cl.to_utf8_buffer().size())
	var sline := '@@coop-status {"v":1,"settings":{"rnd_log_sig":"7:130k"}}'
	var before: Dictionary = Portal.parse_status(sline)
	ok("rnd_log_absent_until_its_chunks_arrive", not before.get("settings", {}).has("rnd_log"))
	var chunk_ok := true
	for ci in range(chunk_lines.size() - 1, -1, -1): # any order: the last piece completes it
		chunk_ok = chunk_ok and Portal.parse_status(chunk_lines[ci]).is_empty()
	var after: Dictionary = Portal.parse_status(sline)
	ok("rnd_log_chunks_are_not_a_status", chunk_ok)
	ok("rnd_log_chunk_lines_fit_the_cores_cut", longest < 4095 and chunks.size() > 30, "%d lines, longest %d bytes" % [chunk_lines.size(), longest])
	ok("rnd_log_comes_back_into_the_status_that_names_it", after.get("settings", {}).get("rnd_log", "") == big)
	var other: Dictionary = Portal.parse_status('@@coop-status {"v":1,"settings":{"rnd_log_sig":"8:130k"}}')
	ok("rnd_log_not_given_to_another_signature", not other.get("settings", {}).has("rnd_log"))
	Portal.parse_status(Portal.RNDLOG_PREFIX + '{"sig":"9:1","i":2,"n":3,"t":"b"}')
	ok("rnd_log_incomplete_never_shows", not Portal.parse_status('@@coop-status {"v":1,"settings":{"rnd_log_sig":"9:1"}}').get("settings", {}).has("rnd_log"))
	ok("rnd_log_junk_chunks_are_ignored", Portal.parse_status(Portal.RNDLOG_PREFIX + "{bad").is_empty() and Portal.parse_status(Portal.RNDLOG_PREFIX + '{"sig":"x","i":9,"n":2,"t":"a"}').is_empty())
	# the line router (Portal.route_line, used by main.gd's _on_core_line): a chunk line is neither printed nor a notice
	ok("rnd_log_chunk_line_is_not_printed_nor_a_notice", str(Portal.route_line(Portal.RNDLOG_PREFIX + '{"sig":"9:1","i":1,"n":3,"t":"b"}').kind) == "chunk")
	Portal.rnd_log_reset()
	ok("partner_connected", Portal.partner_state(st, false) == "connected")
	var ovs: Dictionary = Portal.own_view({"ov": {"me": "busy", "seats": {"0": "map", "x": "busy"}}})
	ok("own_view_reads_reason_and_seats", ovs["me"] == "busy" and ovs["seats"] == {0: "map"}, str(ovs))
	ok("own_view_absent_is_covered", Portal.own_view({"in_room": true}) == {"me": "", "seats": {}} and Portal.panel_lua(true) == "coop.panel(true)")
	ok("one_view_lua_builds_the_call", Portal.one_view_lua(true) == "coop.one_view(true)" and Portal.one_view_lua(false) == "coop.one_view(false)")
	ok("shown_lua_builds_the_call", Portal.shown_lua(false) == "coop.shown(false)" and Portal.shown_lua(true) == "coop.shown(true)")
	ok("partner_paused",Portal.partner_state({"in_room": true, "partner": true, "paused": true}, true) == "paused")
	ok("partner_silent", Portal.partner_state({"in_room": true, "partner": true, "silent": true}, true) == "not responding")
	ok("partner_away", Portal.partner_state({"in_room": true, "partner": true, "away": true, "silent": true}, true) == "away")
	ok("partner_waiting", Portal.partner_state({"in_room": true, "partner": false}, false) == "waiting")
	ok("partner_disconnected", Portal.partner_state({"in_room": true, "partner": false}, true) == "disconnected")
	ok("partner_offline", Portal.partner_state({"in_room": false}, true) == "offline")

	# the Lua the portal sends: only catalog-shaped values, and nothing typed can break out of a string
	ok("rules_call", Portal.rules_call({"exp": "half", "friendly_fire": true}) == 'coop.client.pair.rules = { exp = "half", friendly_fire = true }')
	var evil := Portal.to_lua({"a": 'x"); os.execute("calc"); --', "bad key": 1})
	ok("lua_sanitised", evil == '{ a = "x\\"); os.execute(\\"calc\\"); --" }', evil) # the quotes are escaped, so the text stays inside the literal; the bad key is dropped
	ok("lua_keeps_spaces_and_punctuation", Portal.to_lua("Hello, world! It's 5 o'clock.") == '"Hello, world! It\'s 5 o\'clock."', Portal.to_lua("Hello, world! It's 5 o'clock.")) # the game's text box (coop.box)

	# settings: defaults, what the client gets, the typed phrase, storage
	var s := Settings.new()
	var c := s.for_client()
	ok("defaults_rules", c.rules == {"starter_1": 0, "starter_2": 0, "starter_3": 0, "capture": "free", "second_catch": false, "leader_tm_late": false, "exp": "original", "legendaries": "each", "siblings": "mixed", "dialogue": "both", "answer_conflict": "agree", "story_follow": "auto",
		"friendly_fire": true, "per_player": 3, "last_mon_turns": false, "items": "yes", "pair_flee": "anyone", "together_tiles": 6, "leash_tiles": 0, "leash_shape": "radius", "prize_split": 50,
		"wild_pairs": 100, "shiny": "gen3", "encounter_rate": 100, "wild_even": false, "catch_mult": 100, "catch_min": "off", "wild_level": 0, "exp_share": "held",
		"exp_mult": 100, "level_cap": "off", "level_cap_margin": 0, "level_cap_effect": "half", "exp_pair": 175, "exp_p1": 100, "exp_p2": 100,
		"evs": "original", "trade_evo": "trade", "traded_bonus": true, "money_mult": 100, "money_loss": 50, "shop_price": 100, "seen": "viewer",
		"wild_scaled": "off", "tm_reusable": false, "hm_forget": false, "hm_bag": false, "both_bikes": false, "trades": "both",
		"held_restore": false, "national_dex": false, "trainer_level": 0, "level_scale": "off", "trainer_ai": "original",
		"ai_level": "original", "ai_cat_route": "original", "ai_cat_gym": "original", "ai_cat_leader": "original", "ai_cat_rival": "original",
		"ai_cat_evil": "original", "ai_cat_elite": "original", "ai_cat_post": "original", "ai_plus": true,
		"battle_style": "option", "clause_ohko": false, "clause_evasion": false,
		"own_indoors": "original", "own_text_speed": "option", "own_text_auto": 0, "own_battle_anim": "option", "own_skin": "game", "own_clothes": "game", "own_hair": "game", "own_autorun": false, "final_duel": true, "final_duel_first_double": true, "final_duel_crown": true, "conv_heal_cooldown": 300,
		"own_repel_renew": false, "own_watchable": true, "own_screen": false, "egg_hatch": 100, "egg_rate": 100, "safari_steps": 500, "safari_balls": 30, "permadeath": false,
		"first_encounter": false, "dupes_clause": false, "shiny_clause": false, "nickname": false, "wipe": "whiteout", "soul_link": false,
		"mono_p1": "any", "mono_p2": "any", "species_clause": false, "centers": "unlimited",
		"centers_max": 10, "gifts_count": false, "unique_type": false, "lives": 0, "lives_badge": 0, "no_held_items": false, "cage_match": false,
		"rnd_wild": "off", "rnd_starters": "off", "rnd_trainers": "off", "rnd_abilities": "off", "rnd_types": "off", "rnd_moves": "off",
		"rnd_tms": "off", "rnd_evos": "off", "rnd_stats": "off", "rnd_items": "off", "rnd_seed": 0,
		"rnd_wild_style": "off", "rnd_legend": "off", "rnd_leaders": "off", "rnd_held": "off", "rnd_evo_type": "off", "rnd_evo_stages": "off",
		"rnd_evo_change": "off", "rnd_evolved": "off", "rnd_ours": "off", "hack_config": "portal", "hack_mode": "ask", "hack_rnd": -1}, str(c.rules))
	ok("cheats_not_sent_before_activation", c.options.cheats.is_empty())
	ok("phrase_exact", Settings.phrase_ok("enable cheat mode") and not Settings.phrase_ok("Enable cheat mode") and not Settings.phrase_ok(" enable cheat mode") and not Settings.phrase_ok("enable cheat mode "))
	s.set_value("exp", "half", "t0")
	s.activate_cheats("t1")
	s.set_value("money", true, "t2")
	c = s.for_client()
	ok("cheats_sent_after_activation", c.options.cheats.get("money") == true and c.rules.exp == "half")
	ok("cheats_log", s.cheats_log.size() == 2 and s.cheats_log[0].what == "cheat mode enabled")
	var cfg := ConfigFile.new()
	s.save_to(cfg)
	cfg.set_value(Settings.SECTION, "capture", "nonsense") # a hand-edited cfg
	var s2 := Settings.new()
	s2.load_from(cfg)
	ok("settings_roundtrip", s2.values.exp == "half" and s2.cheats_activated and s2.values.money == true and s2.cheats_log.size() == 2)
	ok("settings_bad_value_defaults", s2.values.capture == "free")

	# friends
	var f := Friends.new()
	f.remember("a:1", "AAAA", "d1")
	f.remember("a:1", "BBBB", "d2")
	f.rename(0, "  Ana  ")
	f.remember("a:1", "AAAA", "d3")
	ok("friends_order_and_name", f.list.size() == 2 and f.list[0].room == "AAAA" and f.list[0].name == "Partner 1" and f.list[1].room == "BBBB", str(f.list))
	f.rename(0, "Ana")
	f.forget(1)
	var fc := ConfigFile.new()
	f.save_to(fc)
	var f2 := Friends.new()
	f2.load_from(fc)
	ok("friends_roundtrip", f2.list.size() == 1 and f2.list[0].name == "Ana" and f2.list[0].last == "d3")
	for i in 30:
		f2.remember("s", "R%d" % i, "d")
	ok("friends_cap", f2.list.size() == Friends.MAX)
	var f3 := Friends.new()
	for room in ["A", "B", "C"]:
		f3.remember("s", room, "d")
	f3.forget(2) # "Partner 1"
	f3.remember("s", "D", "d")
	f3.remember("s", "E", "d")
	ok("friends_no_name_twice", f3.list.map(func(e: Dictionary) -> String: return e.name) == ["Partner 4", "Partner 1", "Partner 3", "Partner 2"], str(f3.list))

	friends_of_a_pair()


# What a stranger may and may not take in the friends list (friends.gd settled, new_key): room "R" is the one Ana's saves are played in
func ana(local := false) -> Friends:
	var f := Friends.new()
	f.remember("" if local else "a:1", "" if local else "R", "d1", local, "aaaaaaaa")
	f.list[0].name = "Ana"
	f.list[0]["pair"] = "aaaaaaaa"
	if not local:
		f.list[0]["secret"] = "ab".repeat(32)
	return f


func friends_of_a_pair() -> void:
	var k2 := "cd".repeat(32)
	# a stranger in her room, who could not prove to be her: an entry of their own, with the new key and seat; hers as it was
	var f := ana()
	var hers: Dictionary = f.list[0].duplicate()
	f.set_seat("a:1", "R", 0, "vk1")
	hers["seat"] = 0
	hers["vk"] = "vk1"
	f.remember("a:1", "R", "d2")
	ok("friends_new_key_waits_for_the_proof", not f.new_key("a:1", "R", k2, false) and f.list[0].secret == "ab".repeat(32) and f.have_of("a:1", "R") == k2.sha256_text(), str(f.list))
	ok("friends_a_stranger_gets_an_entry", f.settled("a:1", "R", "bbbbbbbb", true) and f.list.size() == 2 and f.list[0].pair == "bbbbbbbb" and f.list[0].name != "Ana"
		and f.list[0].secret == k2 and f.list[0].vk == "vk1" and f.list[0].room == "R", str(f.list))
	ok("friends_the_friend_stays_as_it_was", f.list[1] == hers, "%s / %s" % [f.list[1], hers])
	ok("friends_settled_twice_is_nothing", not f.settled("a:1", "R", "bbbbbbbb", true) and not f.set_pair("a:1", "R", "bbbbbbbb") and f.list.size() == 2)
	# the same stranger another day, then Ana: each comes to the top with their own
	f.nobody()
	f.remember("a:1", "R", "d3")
	ok("friends_ana_comes_back", f.settled("a:1", "R", "aaaaaaaa", false) and f.list.size() == 2 and f.list[0].name == "Ana" and f.list[0].secret == "ab".repeat(32) and f.list[1].secret == k2, str(f.list))
	f.lead(f.list[1])
	ok("friends_lead", f.list[0].pair == "bbbbbbbb" and f.find("a:1", "R") == 0 and f.list[1].name == "Ana")
	# Ana with a new key (the server forgot the old one): it is hers once the game has shown who she is
	f = ana()
	f.remember("a:1", "R", "d2")
	f.new_key("a:1", "R", k2, false)
	ok("friends_her_new_key", f.settled("a:1", "R", "aaaaaaaa", false) and f.list.size() == 1 and f.list[0].secret == k2 and f.list[0].name == "Ana", str(f.list))
	# a key that waited and was never settled is dropped with the partner
	f = ana()
	f.new_key("a:1", "R", k2, false)
	f.nobody()
	ok("friends_an_unsettled_key_is_dropped", not f.settled("a:1", "R", "aaaaaaaa", false) and f.list[0].secret == "ab".repeat(32))
	# with no shared saves in the game nothing will settle it
	ok("friends_key_with_the_saves_off", f.new_key("a:1", "R", k2, true) and f.list[0].secret == k2)
	# a new game with her: the relay says that both hold the same key, so the entry goes on with the new pair
	f = ana()
	f.same_key("a:1", "R")
	ok("friends_new_game_same_key", not f.settled("a:1", "R", "cccccccc", false) and f.set_pair("a:1", "R", "cccccccc") and f.list.size() == 1 and f.list[0].name == "Ana" and f.list[0].pair == "cccccccc", str(f.list))
	f = ana()
	f.remember("a:1", "R", "d2")
	ok("friends_new_game_without_it", f.settled("a:1", "R", "cccccccc", false) and f.list.size() == 2 and f.list[1].name == "Ana" and f.list[1].pair == "aaaaaaaa" and f.list[1].last == "d1", str(f.list))
	# a first meeting, and a known partner of another room met through a new code: as before
	f = ana()
	f.remember("a:1", "S", "d2")
	ok("friends_first_meeting", not f.settled("a:1", "S", "dddddddd", true) and f.set_pair("a:1", "S", "dddddddd") and f.list.size() == 2, str(f.list))
	f = ana()
	f.remember("a:1", "S", "d2")
	ok("friends_met_through_another_code", not f.settled("a:1", "S", "aaaaaaaa", false) and f.set_pair("a:1", "S", "aaaaaaaa") and f.list.size() == 1 and f.list[0].name == "Ana" and f.list[0].room == "S", str(f.list))
	# a Local game
	f = ana(true)
	f.remember("", "", "d2", true, "aaaaaaaa")
	ok("friends_local_stranger", f.settled("", "", "bbbbbbbb", true, true) and f.list.size() == 2 and f.list[0].local and f.list[0].pair == "bbbbbbbb" and f.list[1].name == "Ana" and f.list[1].last == "d1", str(f.list))
	f = ana(true)
	f.remember("", "", "d2", true, "aaaaaaaa")
	ok("friends_local_friend", not f.settled("", "", "aaaaaaaa", false, true) and f.list.size() == 1 and f.list[0].last == "d2", str(f.list))


func library_logic() -> void:
	var lib := RomLibrary.new()
	lib.dir = "user://check_ui_roms_logic"
	wipe(lib.dir)
	lib.validator = func(_d): return "" # the real check needs the real ROM; it is tested on its own below
	var data := dummy("user://check_ui_pick/one.gba", 3000, 1, true)
	ok("lib_sha1_known_vector", RomLibrary.sha1_of("abc".to_utf8_buffer()) == "a9993e364706816aba3e25717850c26c9cd0d89d")
	var want := RomLibrary.sha1_of(FileAccess.get_file_as_bytes("user://check_ui_pick/one.gba"))
	var r := lib.import_file("user://check_ui_pick/one.gba")
	ok("lib_import_copies", r.get("sha1") == want and r.get("new") == true and FileAccess.get_file_as_bytes(lib.rom_path(want)) == data and FileAccess.file_exists("user://check_ui_pick/one.gba"), str(r))
	ok("lib_import_twice_is_one", lib.import_file("user://check_ui_pick/one.gba").get("new") == false and lib.list().size() == 1)
	var entry: Dictionary = lib.list()[0]
	ok("lib_list_header", entry.sha1 == want and entry.title == "POKEMON EMER" and entry.code == "BPEE" and entry.cover == "" and entry.path.ends_with(want + ".gba"), str(entry))
	ok("lib_import_missing_file", lib.import_file("user://check_ui_pick/nope.gba").has("error"))
	# a cover is a png next to the ROM
	Image.create_empty(4, 4, false, Image.FORMAT_RGBA8).save_png(lib.cover_path(want))
	ok("lib_cover_listed", lib.has_cover(want) and lib.list()[0].cover == lib.cover_path(want))
	# the selection is remembered in the cfg, and only while the ROM exists
	var cfg := ConfigFile.new()
	ok("lib_nothing_selected", lib.selected(cfg) == "")
	lib.select(cfg, want)
	cfg.save("user://check_ui_pick/sel.cfg")
	var again := ConfigFile.new()
	again.load("user://check_ui_pick/sel.cfg")
	ok("lib_selection_remembered", lib.selected(again) == want)
	lib.forget(cfg, "0".repeat(40))
	ok("lib_forget_other_keeps", lib.selected(cfg) == want)
	# delete: both files gone, the selection cleared, the picked original untouched, a malformed id deletes nothing
	lib.delete("../x")
	ok("lib_delete_bad_id", lib.list().size() == 1)
	lib.delete(want)
	lib.forget(cfg, want)
	ok("lib_delete", not FileAccess.file_exists(lib.rom_path(want)) and not lib.has_cover(want) and lib.list().is_empty() and lib.selected(cfg) == "" and FileAccess.file_exists("user://check_ui_pick/one.gba"))
	# the real validation: the right size and header are not enough, the hash decides; a dummy never passes
	ok("lib_check_rejects_dummy", RomLibrary.check_emerald(data).contains("not a supported ROM") and RomLibrary.check_emerald(data).contains("BPEE"))
	var big := dummy("user://check_ui_pick/big.gba", RomLibrary.SIZE, 2, true)
	ok("lib_check_rejects_wrong_hash", RomLibrary.check_emerald(big) != "" and RomLibrary.match_record(big, RomLibrary.SUPPORTED).is_empty())
	# a record list: BPEE accepted (header + revision byte + hash), a fake record accepted when the list is swapped, a wrong hash refused
	var emerald_like := big.duplicate()
	emerald_like.encode_u8(0xBC, 7)
	for i in 4:
		emerald_like[0xAC + i] = "ZZZZ".unicode_at(i)
	var fake := [{"code": "ZZZZ", "revision": 7, "sha1": RomLibrary.sha1_of(emerald_like), "name": "Fake Game"}]
	var bpee_rec: Dictionary = RomLibrary.SUPPORTED[0]
	ok("lib_record_bpee_listed", bpee_rec.code == "BPEE" and bpee_rec.revision == 0 and bpee_rec.sha1.length() == 40)
	ok("lib_record_fake_accepted", RomLibrary.check_emerald(emerald_like, fake) == "" and RomLibrary.match_record(emerald_like, fake).name == "Fake Game")
	ok("lib_record_fake_not_in_real_list", RomLibrary.check_emerald(emerald_like) != "")
	fake[0].sha1 = "0".repeat(40)
	var refusal := RomLibrary.check_emerald(emerald_like, fake)
	ok("lib_record_wrong_hash_refused", refusal.contains("Fake Game") and refusal.contains("ZZZZ"), refusal)
	var roms_lua := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../../lua/data/roms.lua").simplify_path())
	var bpes_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPES")
	ok("lib_record_bpes_listed", bpes_rec.size() == 1 and bpes_rec[0].revision == 0 and roms_lua.contains(bpes_rec[0].sha1), str(bpes_rec))
	ok("lib_record_bpee_sha_in_roms_lua", roms_lua.contains(bpee_rec.sha1))
	var bpre_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPRE" and r.revision == 0)
	ok("lib_record_bpre_listed", bpre_rec.size() == 1 and bpre_rec[0].revision == 0 and roms_lua.contains(bpre_rec[0].sha1) and bpre_rec[0].sha1 == "41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc", str(bpre_rec))
	var bpge_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPGE" and r.revision == 0)
	ok("lib_record_bpge_listed", bpge_rec.size() == 1 and bpge_rec[0].revision == 0 and roms_lua.contains(bpge_rec[0].sha1) and bpge_rec[0].sha1 == "574fa542ffebb14be69902d1d36f1ec0a4afd71e", str(bpge_rec))
	var bpre1_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPRE" and r.revision == 1)
	ok("lib_record_bpre_rev1_listed", bpre1_rec.size() == 1 and roms_lua.contains(bpre1_rec[0].sha1) and bpre1_rec[0].sha1 == "dd5945db9b930750cb39d00c84da8571feebf417", str(bpre1_rec))
	var bpri_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPRI")
	ok("lib_record_bpri_listed", bpri_rec.size() == 1 and bpri_rec[0].revision == 0 and roms_lua.contains(bpri_rec[0].sha1) and bpri_rec[0].sha1 == "66a9d415205321376b4318534c0dce5f69d28362", str(bpri_rec))
	var bprd_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPRD")
	ok("lib_record_bprd_listed", bprd_rec.size() == 1 and bprd_rec[0].revision == 0 and roms_lua.contains(bprd_rec[0].sha1) and bprd_rec[0].sha1 == "18a3758ceeef2c77b315144be2c3910d6f1f69fe", str(bprd_rec))
	var bprf_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPRF")
	ok("lib_record_bprf_listed", bprf_rec.size() == 1 and bprf_rec[0].revision == 0 and roms_lua.contains(bprf_rec[0].sha1) and bprf_rec[0].sha1 == "fc663907256f06a3a09e2d6b967bc9af4919f111", str(bprf_rec))
	var bprs_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPRS")
	ok("lib_record_bprs_listed", bprs_rec.size() == 1 and bprs_rec[0].revision == 0 and roms_lua.contains(bprs_rec[0].sha1) and bprs_rec[0].sha1 == "ab8f6bfe0ccdaf41188cd015c8c74c314d02296a", str(bprs_rec))
	var bpge1_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPGE" and r.revision == 1)
	ok("lib_record_bpge1_listed", bpge1_rec.size() == 1 and bpge1_rec[0].revision == 1 and roms_lua.contains(bpge1_rec[0].sha1) and bpge1_rec[0].sha1 == "7862c67bdecbe21d1d69ce082ce34327e1c6ed5e", str(bpge1_rec))
	var bpgs_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPGS")
	ok("lib_record_bpgs_listed", bpgs_rec.size() == 1 and bpgs_rec[0].revision == 0 and roms_lua.contains(bpgs_rec[0].sha1) and bpgs_rec[0].sha1 == "f9ebee5d228cb695f18ef2ced41630a09fa9eb05", str(bpgs_rec))
	var bpgf_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPGF")
	ok("lib_record_bpgf_listed", bpgf_rec.size() == 1 and bpgf_rec[0].revision == 0 and roms_lua.contains(bpgf_rec[0].sha1) and bpgf_rec[0].sha1 == "4b5758c14d0a07b70ef3ef0bd7fa5e7ce6978672", str(bpgf_rec))
	var bpgd_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPGD")
	ok("lib_record_bpgd_listed", bpgd_rec.size() == 1 and bpgd_rec[0].revision == 0 and roms_lua.contains(bpgd_rec[0].sha1) and bpgd_rec[0].sha1 == "0802d1fb185ee3ed48d9a22afb25e66424076dac", str(bpgd_rec))
	var bpgi_rec := RomLibrary.SUPPORTED.filter(func(r): return r.code == "BPGI")
	ok("lib_record_bpgi_listed", bpgi_rec.size() == 1 and bpgi_rec[0].revision == 0 and roms_lua.contains(bpgi_rec[0].sha1) and bpgi_rec[0].sha1 == "a1dfea1493d26d1f024be8ba1de3d193fcfc651e", str(bpgi_rec))
	# 5a: the options a ROM has no mechanic for (record "lacks", mirrored from roms.lua) are not offered, driven by the record
	for rec in [bpre_rec[0], bpge_rec[0]]:
		ok("lib_record_lacks_both_bikes_" + rec.code, rec.get("lacks", []).has("both_bikes") and roms_lua.contains("lacks = { \"both_bikes\" }"))
	var lacking := Settings.new()
	var all_live := lacking.live_entries(Settings.PAGE_COMMON).size()
	lacking.lacks = bpre_rec[0].lacks
	ok("settings_lacks_hides_the_option", lacking.live_entries(Settings.PAGE_COMMON).size() == all_live - 1 and lacking.live_entries(Settings.PAGE_COMMON).filter(func(e): return e.id == "both_bikes").is_empty())
	ok("settings_lacks_keeps_emerald_whole", RomLibrary.SUPPORTED[0].get("lacks", []).is_empty() and RomLibrary.SUPPORTED[1].get("lacks", []).is_empty())
	ok("lib_record_not_supported_names_both", RomLibrary.not_supported(RomLibrary.SUPPORTED).contains("BPRE") and RomLibrary.not_supported(RomLibrary.SUPPORTED).contains("BPGE"))
	var leafgreen_like := big.duplicate()
	for i in 4:
		leafgreen_like[0xAC + i] = "BPGE".unicode_at(i)
	ok("lib_bpge_wrong_hash_refused", RomLibrary.check_emerald(leafgreen_like) != "")
	var firered_like := big.duplicate()
	for i in 4:
		firered_like[0xAC + i] = "BPRE".unicode_at(i)
	ok("lib_bpre_wrong_hash_refused", RomLibrary.check_emerald(firered_like) != "")
	var spanish_like := big.duplicate()
	for i in 4:
		spanish_like[0xAC + i] = "BPES".unicode_at(i)
	ok("lib_bpes_wrong_hash_refused", RomLibrary.check_emerald(spanish_like) != "")
	# real dumps, only when the environment names them (COOP_ROM_BPES / COOP_ROM_BPRE / COOP_ROM_BPGE): both accepted
	for pair in [["COOP_ROM_BPES", true], ["COOP_ROM_BPRE", true], ["COOP_ROM_BPGE", true]]:
		var rom_path := OS.get_environment(pair[0])
		if rom_path != "" and FileAccess.file_exists(rom_path):
			var rom_bytes := FileAccess.get_file_as_bytes(rom_path)
			ok("lib_real_%s" % pair[0].to_lower(), (RomLibrary.check_emerald(rom_bytes) == "") == pair[1], RomLibrary.check_emerald(rom_bytes))
	var real := RomLibrary.new()
	real.dir = lib.dir
	var refused := real.import_file("user://check_ui_pick/big.gba")
	ok("lib_import_refuses_other_files", refused.has("error") and refused.error.contains("BPEE") and real.list().is_empty(), str(refused))
	wipe(lib.dir)

# ---- The five hacks in the lobby ------------------------------------------------------------------------------------
# An IPS patch writing four bytes at `at`: the stand-in for a hack's patch (the shipped records' hashes need the real patches).
func ips_patch(at: int, value: int) -> PackedByteArray:
	var p := "PATCH".to_ascii_buffer()
	p.append_array(PackedByteArray([(at >> 16) & 0xFF, (at >> 8) & 0xFF, at & 0xFF, 0, 4, value, value ^ 1, value ^ 2, value ^ 3]))
	p.append_array("EOF".to_ascii_buffer())
	return p

# A 16 MiB stand-in original with a header of the given game code (zeros elsewhere: fast to build, hash and patch)
func blank_base(code: String) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(RomLibrary.SIZE)
	for i in 12:
		b[0xA0 + i] = "POKEMON TEST".unicode_at(i)
	for i in 4:
		b[0xAC + i] = code.unicode_at(i)
	return b

func write_bytes(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()

func has_label(n: Node, text: String) -> bool:
	return find_all(n, "Label", []).any(func(l): return l.text == text)

func has_label_containing(n: Node, part: String) -> bool:
	return find_all(n, "Label", []).any(func(l): return l.text.contains(part))

func save_slots() -> void:
	# slot mapping: rooms, the Local game and joining are slot 1; "Play alone" is slot 2
	ok("slot_mapping", RomLibrary.slot_of(false) == RomLibrary.SLOT_TOGETHER and RomLibrary.slot_of(true) == RomLibrary.SLOT_ALONE
		and RomLibrary.SLOT_TOGETHER == 1 and RomLibrary.SLOT_ALONE == 2)
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.library.validator = func(_d): return ""
	Tutorial.mark_seen(main.cfg)
	wipe("user://check_ui_roms/saves")
	wipe("user://check_ui_roms")
	var lib: RomLibrary = main.library
	var sha := "5" .repeat(40)
	ok("slot_files_are_apart", lib.save_path(sha) == lib.save_path(sha, 1) and lib.save_path(sha, 2) != lib.save_path(sha, 1)
		and lib.save_path(sha, 2).ends_with("%s.solo.sav" % sha) and lib.checkpoints_path(sha, 2) != lib.checkpoints_path(sha, 1)
		and lib.checkpoints_path(sha, 2).ends_with("%s.solo" % sha), lib.save_path(sha, 2))
	ok("slot_1_names_are_unchanged", lib.save_path(sha).ends_with("/%s.sav" % sha) and lib.checkpoints_path(sha).ends_with("/%s" % sha))
	# the first solo start: slot 2 has no file, slot 1 has a game -> asks once; with a game in slot 2, or nothing in slot 1, never
	main.selected_rom = sha
	ok("first_alone_nothing_in_either", not main._first_alone())
	fake_save(lib.save_path(sha, 1), [3])
	ok("first_alone_when_the_pair_has_a_game", main._first_alone())
	# copying: slot 2 gets the bytes, slot 1 is read only
	var pair_bytes := FileAccess.get_file_as_bytes(lib.save_path(sha, 1))
	ok("copy_to_alone_ok", lib.copy_together_to_alone(sha) == "")
	ok("copy_to_alone_bytes", FileAccess.get_file_as_bytes(lib.save_path(sha, 2)) == pair_bytes and FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == pair_bytes)
	ok("no_first_alone_after_the_copy", not main._first_alone())
	ok("card_shows_both_slots", lib.save_info(sha, 1).saved and lib.save_info(sha, 2).saved)
	DirAccess.remove_absolute(lib.save_path(sha, 2))
	ok("no_game_in_slot_2_reads_empty", not lib.save_info(sha, 2).saved)
	var sig_save := PackedByteArray()
	sig_save.resize(0x20000)
	sig_save.fill(0xFF)
	ok("holds_game_blank_is_empty", not RomLibrary.holds_game(sig_save) and not ReportBundle.has_saved_game(sig_save))
	sig_save.encode_u32(3 * 0x1000 + 0xFF8, 0x01121999)
	ok("holds_game_with_signature", RomLibrary.holds_game(sig_save) and ReportBundle.has_saved_game(sig_save))
	var asked := []
	Notices.open("D41", main, {}, {"fresh": func(): asked.append("fresh"), "copy": func(): asked.append("copy")})
	await process_frame
	var d := dlg_named("D41")
	ok("d41_opens", d != null and dlg_text(d).contains("Your own game is empty"), dlg_text(d) if d else "")
	if d:
		d.confirm()
		await process_frame
	ok("d41_primary_is_fresh", asked == ["fresh"], str(asked))
	clear_dialogs()

	# settings of each slot are kept apart, in both directions; the shared ones are not
	var cfg := ConfigFile.new()
	var s := Settings.new()
	s.load_from(cfg)
	s.set_value("friendly_fire", true, "t")
	s.save_to(cfg)
	ok("slot_2_starts_from_the_defaults", s.use_slot(cfg, 2) and s.slot == 2 and s.values.friendly_fire == s.entry("friendly_fire").default)
	s.set_value("friendly_fire", false, "t")
	s.set_value("prize_split", 70, "t")
	s.save_to(cfg)
	ok("slot_2_has_its_own_section", cfg.has_section("settings_solo") and cfg.get_value("settings_solo", "prize_split", 0) == 70
		and cfg.get_value("settings", "friendly_fire", false) == true)
	ok("slot_1_untouched_by_slot_2", s.use_slot(cfg, 1) and s.values.friendly_fire == true and s.values.prize_split == s.entry("prize_split").default)
	s.set_value("friendly_fire", false, "t")
	s.save_to(cfg)
	s.use_slot(cfg, 2)
	ok("slot_2_untouched_by_slot_1", s.values.prize_split == 70 and s.values.friendly_fire == false)
	ok("soul_link_is_pair_only", s.with_slot_limits({}).has("soul_link") and s.unavailable.has("soul_link") and s.for_client().rules.get("soul_link", false) == false)
	ok("cage_match_is_pair_only", s.with_slot_limits({}).has("cage_match") and s.unavailable.has("cage_match") and s.for_client().rules.get("cage_match", false) == false)
	ok("no_held_items_is_also_for_one", not s.with_slot_limits({}).has("no_held_items") and not s.unavailable.has("no_held_items"))
	s.use_slot(cfg, 1)
	ok("soul_link_back_in_slot_1", not s.with_slot_limits({}).has("soul_link") and not s.unavailable.has("soul_link") and not s.unavailable.has("cage_match"))
	ok("use_slot_same_slot_is_a_noop", not s.use_slot(cfg, 1) and not s.use_slot(cfg, 3))
	# "copy the pair's game" brings the rules along
	var cfg2 := ConfigFile.new()
	cfg2.set_value("settings", "prize_split", 30)
	Settings.copy_together_to_alone(cfg2)
	ok("copy_brings_the_settings", cfg2.get_value("settings_solo", "prize_split", 0) == 30 and cfg2.get_value("settings", "prize_split", 0) == 30)

	var from := "6".repeat(40)
	var to := "7".repeat(40)
	fake_save(lib.save_path(from, 1), [3])
	fake_save(lib.save_path(from, 2), [5])
	var b1 := FileAccess.get_file_as_bytes(lib.save_path(from, 1))
	var b2 := FileAccess.get_file_as_bytes(lib.save_path(from, 2))
	var r: Dictionary = main.hacks.carry_save(lib, from, to)
	ok("carry_both_slots", r.get("ok", false) and r.get("slots", 0) == 2 and FileAccess.get_file_as_bytes(lib.save_path(to, 1)) == b1
		and FileAccess.get_file_as_bytes(lib.save_path(to, 2)) == b2, str(r))
	ok("carry_leaves_a_backup_per_slot", FileAccess.file_exists(lib.save_path(from, 1) + ".bak") and FileAccess.file_exists(lib.save_path(from, 2) + ".bak"))
	var only2 := "8".repeat(40)
	var to2 := "9".repeat(40)
	fake_save(lib.save_path(only2, 2), [5])
	r = main.hacks.carry_save(lib, only2, to2)
	ok("carry_only_the_alone_slot", r.get("ok", false) and r.get("slots", 0) == 1 and not FileAccess.file_exists(lib.save_path(to2, 1)) and lib.save_info(to2, 2).saved, str(r))
	r = main.hacks.carry_save(lib, "a".repeat(40), "b".repeat(40))
	ok("carry_nothing_is_an_error", r.has("error"))
	# My games has a "Save files" button that opens the six-slot screen of the selected game (and none while no game is selected)
	main.selected_rom = ""
	main.games_ctl._fill_games()
	ok("save_slots_button_hidden_without_a_game", main.games_box.find_child("SaveSlots", true, false) == null)
	main.selected_rom = sha
	main.games_ctl._fill_games()
	ok("save_slots_button_hidden_with_no_games", main.games_box.find_child("SaveSlots", true, false) == null)
	DirAccess.make_dir_recursive_absolute(lib.dir) # the ROM in the library and a game in its save file 1: the list has a card, and the button under it
	var rom := FileAccess.open(lib.rom_path(sha), FileAccess.WRITE)
	rom.store_buffer(PackedByteArray([0]))
	rom.close()
	fake_save(lib.save_path(sha, 1), [5])
	main.roms_ctl._slot_store().create(sha, "alone", 1, {}, {}, main.cfg)
	main.games_ctl._fill_games()
	var slots_btn: Button = main.games_box.find_child("SaveSlots", true, false)
	ok("save_slots_button_in_my_games", slots_btn != null and slots_btn.text == "Save files")
	if slots_btn:
		slots_btn.pressed.emit()
		await process_frame
		ok("save_slots_button_opens_the_slot_screen", main.slots_screen != null and is_instance_valid(main.slots_screen))
	main.queue_free()
	await process_frame
	wipe("user://check_ui_roms/saves")
	wipe("user://check_ui_roms")

# The one-tap speed button. The cycle, the pill on the pad, the badge, the same preference the Extras page edits, and the fallback
# to x1 in a shared scene (shown by the badge).
func speed_button() -> void:
	ok("speed_cycle", [1, 2, 3, 4, 8].map(func(n): return Portal.next_speed(n)) == [2, 3, 4, 8, 1] and Portal.next_speed(0) == 1 and Portal.next_speed(5) == 1 and Portal.next_speed(9) == 1)
	var free := {"ff": true}
	ok("speed_x8_runs_and_only_the_factors_there_are", Portal.fast_factor(8, free, false) == 8 and Portal.fast_factor(7, free, false) == 4 and Portal.fast_factor(9, free, false) == 4
		and Portal.fast_factor(8, {"ff": true, "fm": 4.0}, false) == 4 and Portal.fast_factor(8, {"ff": true, "fm": 8.0}, false) == 8 and Portal.fast_factor(8, {"ff": true, "fm": 6.0}, false) == 4)
	ok("speed_x8_held_by_the_partner", Portal.speed_held(8, {"ff": true, "fm": 4.0}, false) and not Portal.speed_held(8, free, false) and not Portal.speed_held(4, {"ff": true, "fm": 8.0}, false))
	speed_brake_logic()
	var prefs := TouchPrefs.new()
	var made: Array = await make_pad(prefs, Vector2(800, 480))
	var pad: TouchPad = made[1]
	var taps := [0]
	pad.speed_pressed.connect(func(): taps[0] += 1)
	var pill: Control = pad.controls["Speed"]
	var c := pill.get_global_rect().get_center()
	ok("speed_pill_is_a_touch_control", TouchPrefs.NAMES.has("Speed") and pad.control_at(c) == "Speed")
	pad.press(0, c, 0)
	ok("speed_tap_emits_once", taps[0] == 1 and pad.mask == 0, str(taps[0]))
	pad.lift(0)
	pad.press(0, c, 100)
	pad.lift(0)
	ok("speed_second_tap", taps[0] == 2)
	pad.show_speed(3)
	ok("speed_pill_shows_the_factor", (pill as Label).text == "x3")
	made[0].queue_free()
	# main: the button writes the Extras preference, and the badge shows what runs
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.core = FakeCore.new()
	main.local_info = {}
	main.touch = true
	main._game_screen()
	await process_frame
	ok("speed_starts_off", main.extras_prefs.value("fast_forward") == 1 and not main.speed_badge.visible)
	main.pad.press(0, main.pad.controls["Speed"].get_global_rect().get_center(), 0)
	main.pad.lift(0)
	ok("speed_button_writes_the_extras_pref", main.extras_prefs.value("fast_forward") == 2 and main.cfg.get_value("extras", "fast_forward", 0) == 2)
	var before: int = main.extras_prefs.value("fast_forward")
	main._input(kk(KEY_TAB))
	var after_tab: int = main.extras_prefs.value("fast_forward")
	main.gamepad.speed_key = "Q"
	main._input(kk(KEY_TAB))
	var after_old: int = main.extras_prefs.value("fast_forward")
	main._input(kk(KEY_Q))
	var after_new: int = main.extras_prefs.value("fast_forward")
	main.gamepad.speed_key = "Tab"
	ok("speed_key_follows_the_binding", after_tab != before and after_old == after_tab and after_new != after_old, "%d %d %d %d" % [before, after_tab, after_old, after_new])
	main._cycle_speed() # x4 -> x8 -> x1 -> x2, where the next checks expect it
	main._cycle_speed()
	main._cycle_speed()
	ok("speed_badge_appears", main.speed_badge.visible and main.speed_badge.text == "x1" and main.speed_badge.modulate.a < 1.0, main.speed_badge.text)
	main.status["x"] = {"ff": true}
	main._process(0.016)
	ok("speed_badge_shows_the_running_factor", main.speed_badge.text == "x2" and main.speed_badge.modulate.a == 1.0, main.speed_badge.text)
	main._cycle_speed()
	main._cycle_speed()
	ok("speed_reaches_x4", main.extras_prefs.value("fast_forward") == 4)
	main._cycle_speed()
	main.status["x"] = {"ff": true}
	main._process(0.016)
	ok("speed_x8_on_the_pill_and_the_badge", main.extras_prefs.value("fast_forward") == 8 and main.pad.controls["Speed"].text == "x8" and main.speed_badge.text == "x8", "%s %s" % [main.pad.controls["Speed"].text, main.speed_badge.text])
	ok("speed_x8_fits_the_pill", main.pad.controls["Speed"].get_minimum_size().x <= main.pad.controls["Speed"].size.x)
	main._cycle_speed()
	ok("speed_x8_then_off", main.extras_prefs.value("fast_forward") == 1)
	main._process(0.016)
	ok("speed_badge_hidden_at_x1", not main.speed_badge.visible)
	main.status["x"] = {"ff": false}
	main._cycle_speed()
	main._process(0.016)
	ok("speed_held_at_x1_in_a_shared_scene_and_shown", main.speed_badge.visible and main.speed_badge.text == "x1" and Portal.fast_factor(2, main.status.get("x"), false) == 1)
	# the drop to x1 is said once, only after the chosen speed had run and never for a panel over the game
	var said := "normal speed"
	main.flow_ctl._speed_ran = false
	main.flow_ctl._speed_scene_told = false
	main.notice.text = ""
	main._process(0.016)
	ok("speed_drop_silent_before_it_ever_ran", not main.notice.text.contains(said), main.notice.text)
	main.status["x"] = {"ff": true}
	main._process(0.016)
	main.flow_ctl._tell_speed_held(2, true)
	ok("speed_drop_silent_while_fast_or_covered", not main.notice.text.contains(said), main.notice.text)
	main.status["x"] = {"ff": false}
	main._process(0.016)
	ok("speed_drop_says_why", main.notice.text.contains(said), main.notice.text)
	main.notice.text = ""
	main.status["x"] = {"ff": true}
	main._process(0.016)
	main.status["x"] = {"ff": false}
	main._process(0.016)
	ok("speed_drop_said_once", not main.notice.text.contains(said), main.notice.text)
	# with shared scenes sped up, they are no longer named as running at normal speed whatever the partner does
	main.extras_prefs.values.fast_scenes = true
	main.flow_ctl._speed_scene_told = false
	main.notice.text = ""
	main._process(0.016)
	ok("speed_drop_with_fast_scenes_says_the_partner_decides", main.notice.text.contains("shared scenes unless your partner"), main.notice.text)
	main.extras_prefs.values.fast_scenes = false
	await speed_hold(main)
	speed_brake(main)
	await quick_signals(main)
	main.queue_free()
	await process_frame

# The pure brake: a window of continuous x8 judged as a whole
func speed_brake_logic() -> void:
	var run := func(ticks: Array, fast: int) -> int:
		var win := {}
		var slow := 0
		for t in ticks:
			win = Portal.speed_window(win, fast, t[0], t[1])
			slow += int(win.slow)
		return slow
	var good := [] # 30 ticks a second, all 16 frames due are run
	good.resize(100)
	good.fill([1.0 / 30.0, 16])
	var half := []
	half.resize(100)
	half.fill([1.0 / 30.0, 8])
	ok("brake_leaves_a_device_that_holds_x8", run.call(good, 8) == 0)
	ok("brake_fires_on_a_device_that_does_not", run.call(half, 8) == 1)
	ok("brake_needs_three_seconds", run.call(half.slice(0, 80), 8) == 0)
	ok("brake_forgives_one_hiccup", run.call(good.slice(0, 40) + [[1.5, 32]] + good.slice(0, 60), 8) == 0)
	ok("brake_only_at_x8", run.call(half, 4) == 0 and run.call(half, 1) == 0)
	var win := {}
	for t in half.slice(0, 80):
		win = Portal.speed_window(win, 8, t[0], t[1])
	win = Portal.speed_window(win, 4, 1.0 / 30.0, 4) # the partner, or a scene
	ok("brake_starts_over_after_a_hold", win.s == 0.0 and win.ran == 0)

# The brake in the game: ticks of 0.1 s can run 32 of their 48 frames at x8
func speed_brake(main: Node) -> void:
	var slow := func(ticks: int):
		for i in ticks:
			main._process(0.1)
	main.extras_prefs.values.fast_forward = 8
	main.notice.text = ""
	main.status["x"] = {"ff": true, "fm": 4}
	slow.call(45)
	ok("brake_never_for_a_partner_holding", main.extras_prefs.value("fast_forward") == 8)
	main.status["x"] = {"ff": false}
	slow.call(45)
	ok("brake_never_in_a_shared_scene", main.extras_prefs.value("fast_forward") == 8)
	main.status["x"] = {"ff": true}
	for i in 240:
		main._process(1.0 / 60.0)
	ok("brake_not_on_a_device_that_holds_it", main.extras_prefs.value("fast_forward") == 8)
	main.core.lua.clear()
	main.notice.text = ""
	slow.call(45)
	ok("brake_goes_back_to_x4_and_saves", main.extras_prefs.value("fast_forward") == 4 and main.cfg.get_value("extras", "fast_forward", 0) == 4)
	ok("brake_tells_the_client", main.core.lua.any(func(l): return l.contains("ff=4")))
	ok("brake_says_so", main.notice.text.contains("x8"), main.notice.text)
	main.notice.text = ""
	main.extras_prefs.values.fast_forward = 8
	slow.call(45)
	ok("brake_again_without_a_second_notice", main.extras_prefs.value("fast_forward") == 4 and not main.notice.text.contains("x8"), main.notice.text)
	main.extras_prefs.values.fast_forward = 2

# Hold to fast-forward: the top factor the state allows while the key or button is down, the chosen speed back on release, never written
func speed_hold(main: Node) -> void:
	main.extras_prefs.values.fast_forward = 2
	main.status["x"] = {"ff": true}
	var saved: Variant = main.cfg.get_value("extras", "fast_forward", 1)
	var hold := func(down: bool):
		var e := kk(KEY_SPACE, down)
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		main._process(0.016)
	main.core.lua.clear()
	hold.call(true)
	ok("hold_key_runs_at_the_top_factor", main.speed_badge.text == "x4", main.speed_badge.text)
	ok("hold_tells_the_client_the_top_factor", main.core.lua.any(func(l): return l.contains("ff=4")))
	ok("hold_leaves_the_preference_alone", main.extras_prefs.value("fast_forward") == 2 and main.cfg.get_value("extras", "fast_forward", 1) == saved)
	main.status["x"] = {"ff": true, "fm": 3}
	main._process(0.016)
	ok("hold_keeps_to_the_slower_partner", main.speed_badge.text == "x3", main.speed_badge.text)
	main.status["x"] = {"ff": true}
	main.core.lua.clear()
	hold.call(false)
	ok("hold_release_restores_the_chosen_speed", main.speed_badge.text == "x2" and main.core.lua.any(func(l): return l.contains("ff=2")), main.speed_badge.text)
	main.gamepad.add_device(7, "Test pad", "guid-hold", false)
	var trigger := InputEventJoypadMotion.new()
	trigger.device = 7
	trigger.axis = JOY_AXIS_TRIGGER_RIGHT
	trigger.axis_value = 1.0
	main.gamepad.handle(trigger)
	main._process(0.016)
	ok("hold_right_trigger_by_default", main.speed_badge.text == "x4", main.speed_badge.text)
	trigger.axis_value = 0.0
	main.gamepad.handle(trigger)
	main._process(0.016)
	ok("hold_trigger_release", main.speed_badge.text == "x2", main.speed_badge.text)
	main.extras_prefs.values.fast_forward = 8
	main.core.lua.clear()
	hold.call(true)
	ok("hold_never_slows_x8_down", main.speed_badge.text == "x8" and main.core.lua.any(func(l): return l.contains("ff=8")), main.speed_badge.text)
	hold.call(false)
	main.extras_prefs.values.fast_forward = 2
	var mine := Gamepad.new()
	var cfg := ConfigFile.new()
	cfg.set_value("keyboard", "map", {"A": "k:%d" % KEY_SPACE})
	cfg.set_value("gamepad", "maps", {"g": {"R": "a:5:+"}})
	mine.load_from(cfg)
	ok("hold_default_never_takes_a_key_or_button_in_use", mine.hold_key == "" and mine.key_code("A") == KEY_SPACE and mine.bindings_for("g").HoldSpeed == "" and mine.bindings_for("g").R == "a:5:+")
	mine.free()

# The two quick signals on a key and a button: one per press, only with the game up, a partner and the option on
func quick_signals(main: Node) -> void:
	var sent := func() -> Array: return main.core.lua.filter(func(l): return l.begins_with("coop.signal("))
	# one press of the key, the second of rate limit over unless `soon`
	var press := func(code: int, soon := false) -> Array:
		if not soon:
			main.menu_ctl._signal_ms = -100000
		main.core.lua.clear()
		main._input(kk(code))
		main._input(kk(code, false))
		return sent.call()
	main.menu.hide()
	main.status["partner"] = false
	main.extras_prefs.values.signals = true
	ok("signal_needs_a_partner", press.call(KEY_1) == [])
	main.status["partner"] = true
	main.extras_prefs.values.signals = false
	ok("signal_needs_the_option", press.call(KEY_1) == [])
	main.extras_prefs.values.signals = true
	var come: Array = press.call(KEY_1)
	var again: Array = press.call(KEY_2, true)
	ok("signal_key_come_here_once", come == ["coop.signal(1)"], str(come))
	ok("signal_at_most_one_a_second", again == [], str(again))
	ok("signal_key_wait", press.call(KEY_2) == ["coop.signal(2)"])
	main.menu.show()
	ok("signal_not_with_the_menu_open", press.call(KEY_1) == [])
	main.menu.hide()
	var field := LineEdit.new()
	main.add_child(field)
	field.grab_focus()
	ok("signal_not_while_typing", press.call(KEY_1) == [])
	field.free()
	main.gamepad.add_device(8, "Signal pad", "guid-signal", false)
	ok("signal_button_unassigned_by_default", main.gamepad.bindings_for("guid-signal").SignalCome == "" and main.gamepad.bindings_for("guid-signal").SignalWait == "")
	main.gamepad.maps[main.gamepad.guid_key("guid-signal")] = {"SignalCome": "b:15", "SignalWait": "a:4:+"}
	main.menu_ctl._signal_ms = -100000
	main.core.lua.clear()
	main.gamepad.handle(jb(8, 15))
	main.gamepad.handle(jb(8, 15, false))
	ok("signal_button_come_here_once", sent.call() == ["coop.signal(1)"], str(sent.call()))
	main.menu_ctl._signal_ms = -100000
	main.core.lua.clear()
	for v in [1.0, 1.0, 0.0]:
		var push := InputEventJoypadMotion.new()
		push.device = 8
		push.axis = JOY_AXIS_TRIGGER_LEFT
		push.axis_value = v
		main.gamepad.handle(push)
		main.menu_ctl._signal_ms = -100000
	ok("signal_trigger_wait_once_per_push", sent.call() == ["coop.signal(2)"], str(sent.call()))
	main.menu.show()
	main.core.lua.clear()
	main.gamepad.handle(jb(8, 15))
	main.gamepad.handle(jb(8, 15, false))
	ok("signal_button_not_with_the_menu_open", sent.call() == [], str(sent.call()))
	main.menu.hide()
	main.gamepad.devices.erase(8)
	var mine := Gamepad.new()
	var cfg := ConfigFile.new()
	cfg.set_value("keyboard", "map", {"A": "k:%d" % KEY_1})
	mine.load_from(cfg)
	ok("signal_default_never_takes_a_key_in_use", mine.signal_keys == ["", "2"], str(mine.signal_keys))
	mine.set_game_key("B", KEY_2)
	ok("signal_key_gives_way_to_a_new_job", mine.signal_keys == ["", ""], str(mine.signal_keys))
	mine.reset_keys()
	mine.listen_key("SignalCome")
	mine._handle_key(kk(KEY_J))
	mine.save_to(cfg)
	mine.load_from(cfg)
	ok("signal_key_is_bindable_and_kept", mine.signal_keys[0] == "J" and mine.signal_of_key(kk(KEY_J)) == 1, str(mine.signal_keys))
	mine.free()

func hack_update_carries_the_save() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.library.validator = func(_d): return ""
	Tutorial.mark_seen(main.cfg)
	wipe("user://check_ui_roms/saves")
	wipe("user://check_ui_roms/hacks")
	wipe("user://check_ui_roms/patches")
	wipe("user://check_ui_roms")
	main.selected_rom = ""
	var base_bytes := blank_base("BPEE")
	var base_sha := RomLibrary.sha1_of(base_bytes)
	var base_rec := {"code": "BPEE", "revision": 0, "sha1": base_sha, "name": "Stand-in Emerald"}
	var recs: Array = []
	var shas: Array = []
	for v in 3:
		var patched := base_bytes.duplicate()
		for i in 4:
			patched[0x100200 + i] = (0x50 + v) ^ i
		var sha := RomLibrary.sha1_of(patched)
		shas.append(sha)
		write_bytes("user://check_ui_pick/up%d.ips" % v, ips_patch(0x100200, 0x50 + v))
		# versions 0 and 1 are one family (the same id); version 2 is a game with another id
		recs.append({"id": "uptest" if v < 2 else "othertest", "name": "Update test %d" % v, "code": "BPEE", "revision": 0, "sha1": sha, "base": base_sha, "format": "ips", "playable": true})
	main.hacks.hacks = recs
	main.hacks.bases = [base_rec]
	write_bytes("user://check_ui_pick/up_base.gba", base_bytes)
	main._picked_rom("user://check_ui_pick/up_base.gba")
	main._picked_patch("user://check_ui_pick/up0.ips")
	await process_frame
	ok("update_first_version_asks_nothing", dlg_named("D40") == null and main.hacks.carry_candidates(main.library, shas[0]).is_empty())
	# the old version has a game; checkpoints and a stray file next to the save
	fake_save(main.library.save_path(shas[0]), [3])
	write_bytes(main.library.checkpoints_path(shas[0]) + "/index.json", "{}".to_utf8_buffer())
	var old_save := FileAccess.get_file_as_bytes(main.library.save_path(shas[0]))
	main._picked_patch("user://check_ui_pick/up1.ips")
	await process_frame
	var d := dlg_named("D40")
	ok("update_offers_to_carry_the_save", d != null and dlg_text(d).contains("Update test 0") and dlg_text(d).contains("Update test 1"), dlg_text(d))
	ok("update_nothing_moves_before_the_answer", not FileAccess.file_exists(main.library.save_path(shas[1])))
	d.confirm() # the primary button: carry it over
	await process_frame
	ok("update_save_carried", FileAccess.get_file_as_bytes(main.library.save_path(shas[1])) == old_save and main.library.save_info(shas[1]).saved)
	ok("update_old_save_stays_and_has_a_backup", FileAccess.get_file_as_bytes(main.library.save_path(shas[0])) == old_save
		and FileAccess.get_file_as_bytes(main.library.save_path(shas[0]) + ".bak") == old_save)
	ok("update_checkpoints_stay_behind", FileAccess.file_exists(main.library.checkpoints_path(shas[0]) + "/index.json") and not DirAccess.dir_exists_absolute(main.library.checkpoints_path(shas[1])))
	clear_dialogs()
	# the new version already has its game: nothing to offer. Another family or another original: nothing either
	ok("update_no_offer_when_the_new_one_has_a_game", main.hacks.carry_candidates(main.library, shas[1]).is_empty())
	main._picked_patch("user://check_ui_pick/up2.ips")
	await process_frame
	ok("update_no_offer_for_another_hack", dlg_named("D40") == null and main.hacks.carry_candidates(main.library, shas[2]).is_empty())
	# "Start fresh" answers nothing and writes nothing
	DirAccess.remove_absolute(main.library.save_path(shas[1]))
	main.hacks.delete(shas[1])
	main._picked_patch("user://check_ui_pick/up1.ips")
	await process_frame
	d = dlg_named("D40")
	ok("update_offered_again", d != null)
	d.cancel()
	await process_frame
	ok("update_fresh_writes_nothing", not FileAccess.file_exists(main.library.save_path(shas[1])))
	clear_dialogs()
	# a family field also joins versions with different ids
	recs[2]["family"] = "uptest"
	ok("update_family_field_joins_ids", main.hacks.carry_candidates(main.library, shas[2]).size() == 1 and main.hacks.carry_candidates(main.library, shas[2])[0].sha1 == shas[0])
	main.queue_free()
	await process_frame
	wipe("user://check_ui_roms/saves")
	wipe("user://check_ui_roms/hacks")
	wipe("user://check_ui_roms/patches")
	wipe("user://check_ui_roms")
	wipe("user://check_ui_pick")

# What the rest of the app reads of a stored hack: its name to the partner, where its saves are, its saved games, what it lacks and its title
func hack_way(main: Node, sha: String) -> Array:
	var games: int = range(1, RomLibrary.MAX_SLOTS + 1).filter(func(slot): return main.library.slot_has_game(sha, slot)).size()
	return [main.play_ctl._game_identity(sha), main.library.save_path(sha), main.library.checkpoints_path(sha), games, main._lacks_of(sha),
		main.hacks.list().filter(func(x): return x.sha1 == sha).map(func(x): return x.name)]


# Each of the shipped records, rebuilt from synthetic files: its name, lacks and original keep the record's own, its hashes are the
# stand-ins'. The card, the missing pieces, the refusals at the start, the settings and the delete.
func hacks_in_the_lobby() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.library.validator = func(_d): return ""
	Tutorial.mark_seen(main.cfg)
	var real: Array = preload("res://rom_hacks.gd").HACKS
	# only Radical Red ships
	var blocked: Array = real.filter(func(h): return not h.get("playable", true)).map(func(h): return h.id)
	ok("hacks_one_record", real.size() == 1 and real[0].id == "rr41" and blocked.is_empty(), "%d %s" % [real.size(), str(blocked)])
	real = real.filter(func(h): return h.get("playable", true))
	var bases := {}
	for code in ["BPEE", "BPRE"]:
		bases[code] = blank_base(code)
	main.roms_ctl._show_supported()
	await process_frame
	ok("supported_list_names_the_hack", dlg_named("supported_dumps") != null and dlg_text(dlg_named("supported_dumps")).contains(str(real[0].name)), dlg_text(dlg_named("supported_dumps")))
	clear_dialogs()
	var hack_ways := {} # what a hack added with its patch is to the app, to compare with the same hack brought already patched
	var n := 0
	for h in real:
		n += 1
		var tag: String = h.id
		wipe("user://check_ui_roms/saves")
		wipe("user://check_ui_roms/hacks")
		wipe("user://check_ui_roms/patches")
		wipe("user://check_ui_roms")
		main.selected_rom = ""
		main.cover_failed.clear()
		var base_bytes: PackedByteArray = bases[h.code]
		var base_sha := RomLibrary.sha1_of(base_bytes)
		var real_base: Array = RomLibrary.SUPPORTED.filter(func(b): return b.sha1 == h.base)
		var base_rec := {"code": h.code, "revision": 0, "sha1": base_sha, "name": real_base[0].name}
		var patch := ips_patch(0x100000 + n * 16, 0x40 + n)
		var patched := base_bytes.duplicate()
		for i in 4:
			patched[0x100000 + n * 16 + i] = (0x40 + n) ^ i
		var out_sha := RomLibrary.sha1_of(patched)
		var rec: Dictionary = h.duplicate()
		rec.sha1 = out_sha
		rec.base = base_sha
		rec.format = "ips"
		rec.erase("patch_sha1")
		main.hacks.hacks = [rec]
		main.hacks.bases = [base_rec]
		write_bytes("user://check_ui_pick/%s_base.gba" % tag, base_bytes)
		write_bytes("user://check_ui_pick/%s.ips" % tag, patch)
		main._picked_rom("user://check_ui_pick/%s_base.gba" % tag)
		# patch first? no: the base is in, the patch comes next. Before it, the hack has no card
		ok("hack_%s_no_card_before_its_patch" % tag, main.hacks.list().is_empty() and not has_label(main.roms_box, h.name))
		main._picked_patch("user://check_ui_pick/%s.ips" % tag)
		await process_frame
		# 1. the card: its own, with the record's name, selected, next to the original's
		ok("hack_%s_card" % tag, main.selected_rom == out_sha and has_label(main.roms_box, h.name) and has_label(main.roms_box, "Selected")
			and main.roms_box.get_child_count() == 2, "%s %s" % [main.selected_rom, str(main.hacks.list())])
		ok("hack_%s_ready" % tag, main._missing_of(out_sha) == "" and main._has_rom() and main.hacks.status(main.library, out_sha).ok)
		var built: Dictionary = main.hacks.image(main.library, out_sha)
		ok("hack_%s_image_is_the_patched_game" % tag, built.has("data") and RomLibrary.sha1_of(built.data) == out_sha and built.data == patched, str(built.get("error", "")))
		# The patched image is cached beside the index, checked by its hash, rebuilt when wrong, and not left behind by a delete
		ok("hack_%s_image_cached" % tag, main.hacks.cache_bytes(out_sha) == patched.size() and main.hacks.image(main.library, out_sha).get("cached", false) == true)
		var cache_file: String = main.hacks.cache_path(out_sha)
		var junk := patched.duplicate()
		junk[0x3000] = junk[0x3000] ^ 0xFF
		write_bytes(cache_file, junk)
		var rebuilt: Dictionary = main.hacks.image(main.library, out_sha)
		ok("hack_%s_wrong_cache_rebuilt" % tag, rebuilt.get("data", PackedByteArray()) == patched and not rebuilt.has("cached")
			and RomLibrary.sha1_of(FileAccess.get_file_as_bytes(cache_file)) == out_sha)
		DirAccess.remove_absolute(cache_file)
		ok("hack_%s_missing_cache_rebuilt" % tag, main.hacks.image(main.library, out_sha).get("data", PackedByteArray()) == patched and FileAccess.file_exists(cache_file))
		ok("hack_%s_cache_not_a_hack_entry" % tag, main.hacks.list().size() == 1)
		# the lobby of a new launch finds the hack as the remembered game
		var again = load("res://main.tscn").instantiate()
		root.add_child(again)
		await process_frame
		ok("hack_%s_restart_remembers" % tag, again.selected_rom == out_sha and again._has_rom())
		again.queue_free()
		# 3. saves and checkpoints are keyed by the patched hash
		ok("hack_%s_save_keys" % tag, main.library.save_path(out_sha) == "%s/%s.sav" % [main.library.saves_dir, out_sha]
			and main.library.checkpoints_path(out_sha) == "%s/%s" % [main.library.checkpoints_dir, out_sha] and out_sha != base_sha)
		fake_save(main.library.save_path(out_sha), [4])
		main._fill_roms()
		ok("hack_%s_card_shows_its_save" % tag, has_label(main.roms_box, "1 save file"))
		hack_ways[tag] = hack_way(main, out_sha)
		# 3. the settings use the record's lacks
		var want: Array = h.get("lacks", []).duplicate()
		ok("hack_%s_lacks" % tag, main._lacks_of(out_sha) == want, str(main._lacks_of(out_sha)))
		main._open_slot_settings()
		await process_frame
		var shown: Array = (main.settings.live_entries(Settings.PAGE_COMMON) + main.settings.live_entries(Settings.PAGE_MYGAME)).map(func(e): return e.id) # the player's own options are on My game
		# A lacked option stays on the page, explained, when the WHY table has its text; the mod's rnd_* rows give way to the one stand-in row
		var odd: Array = want.filter(func(id): return shown.has(id) != (main.settings.entry(id).get("live", false) and (main.settings.why(id) != "" or (main.settings.show_unsupported and not Settings.is_rnd(id))) and (not Settings.is_rnd(id) or (Settings.OURS_OFFERED.has(str(h.get("id", ""))) and Settings.WHY.has("%s/%s" % [h.id, id])))))
		ok("hack_%s_settings_lacks" % tag, main.settings.lacks == want and want.all(func(id): return shown.has(id) == (main.settings.entry(id).get("live", false) and (main.settings.why(id) != "" or (main.settings.show_unsupported and not Settings.is_rnd(id))) and (not Settings.is_rnd(id) or (Settings.OURS_OFFERED.has(str(h.get("id", ""))) and Settings.WHY.has("%s/%s" % [h.id, id]))))), str(odd) + str(main.settings.lacks == want))
		var sc := settings_screen_of(main)
		if sc != null:
			sc.closed.emit()
		await process_frame
		# 2. the start: the original gone, then the patch gone, then a patch copy that no longer gives the game
		var base_file: String = main.library.rom_path(base_sha)
		var base_copy := FileAccess.get_file_as_bytes(base_file)
		main.library.delete(base_sha)
		main._fill_roms()
		ok("hack_%s_missing_base" % tag, main._missing_of(out_sha) == "no_base" and not main._has_rom()
			and has_label(main.roms_box, "Missing the original ROM: %s" % real_base[0].name) and button(main.roms_box, "Use this hack") == null
			and main.roms_box.find_child("Rom_" + out_sha.left(8), true, false) != null, str(main._missing_of(out_sha)))
		if ClassDB.class_exists("MgbaCore"):
			main._play("", "127.0.0.1:7777")
		else:
			main._cannot_play("no_base")
		await process_frame
		ok("hack_%s_start_without_base_asks_d10" % tag, dlg_named("D10") != null and dlg_text(dlg_named("D10")).contains(real_base[0].name) and main.core == null, dlg_text(dlg_named("D10")))
		clear_dialogs()
		write_bytes(base_file, base_copy) # the original is back
		main._fill_roms()
		var patch_file: String = main.hacks.patch_path(RomLibrary.sha1_of(patch), "ips")
		DirAccess.remove_absolute(patch_file)
		main._fill_roms()
		ok("hack_%s_missing_patch" % tag, main._missing_of(out_sha) == "no_patch" and has_label(main.roms_box, "Missing the patch file. Add it again.")
			and button(main.roms_box, "Use this hack") == null)
		if ClassDB.class_exists("MgbaCore"):
			main._play("", "127.0.0.1:7777")
		else:
			main._cannot_play("no_patch")
		await process_frame
		ok("hack_%s_start_without_patch_asks_d11" % tag, dlg_named("D11") != null and main.core == null)
		clear_dialogs()
		DirAccess.remove_absolute(main.hacks.cache_path(out_sha))
		write_bytes(patch_file, ips_patch(0x100000 + n * 16, 0x7F))
		var bad: Dictionary = main.hacks.image(main.library, out_sha)
		ok("hack_%s_wrong_patch_refused" % tag, bad.has("error") and bad.get("reason", "") == "corrupt", str(bad.get("reason", "")))
		if ClassDB.class_exists("MgbaCore"):
			main._play("", "127.0.0.1:7777")
		else:
			main._hack_problem(bad, out_sha)
		await process_frame
		ok("hack_%s_start_with_wrong_patch_asks_d39" % tag, dlg_named("D39") != null and main.core == null)
		clear_dialogs()
		main._picked_patch("user://check_ui_pick/%s.ips" % tag)
		await process_frame
		ok("hack_%s_adding_the_patch_again_repairs_it" % tag, main.hacks.image(main.library, out_sha).has("data"))
		# a full disk, or a folder that cannot be written: told before a core opens the save (the emulator would end the app)
		if ClassDB.class_exists("MgbaCore"):
			var saves: String = main.library.saves_dir
			ok("hack_%s_saves_folder_can_be_written" % tag, Portal.can_write(saves) and not FileAccess.file_exists(saves.path_join(".room.tmp")))
			main.library.saves_dir = base_file.path_join("saves") # inside a file: no folder can exist there
			main._play("", "127.0.0.1:7777")
			await process_frame
			ok("hack_%s_no_room_to_save_asks_d53" % tag, dlg_named("D53") != null and main.core == null)
			main.library.saves_dir = saves
			clear_dialogs()
		# a damaged copy of the original: refused the same way, and adding the original again repairs it
		var damaged := base_copy.duplicate()
		damaged[0x2000] = 0x99
		write_bytes(base_file, damaged)
		DirAccess.remove_absolute(main.hacks.cache_path(out_sha)) # With the cache a damaged original is not read at all
		ok("hack_%s_wrong_base_refused" % tag, main.hacks.image(main.library, out_sha).get("reason", "") == "corrupt")
		main._picked_rom("user://check_ui_pick/%s_base.gba" % tag)
		await process_frame
		ok("hack_%s_adding_the_original_again_repairs_it" % tag, main.hacks.image(main.library, out_sha).has("data"))
		# delete: the hack, its patch copy and its cover go; the original and the saves stay
		main.selected_rom = out_sha
		main._ask_delete(out_sha, h.name, true)
		await process_frame
		ok("hack_%s_delete_asks_about_the_patch" % tag, dlg_named("D12") != null and dlg_text(dlg_named("D12")).contains("patch"), dlg_text(dlg_named("D12")))
		dlg_named("D12").confirm()
		await process_frame
		ok("hack_%s_delete_drops_the_cache" % tag, not FileAccess.file_exists(main.hacks.cache_path(out_sha)))
		ok("hack_%s_delete_keeps_the_original" % tag, main.hacks.list().is_empty() and not FileAccess.file_exists(patch_file) and main.selected_rom == ""
			and FileAccess.file_exists(base_file) and FileAccess.file_exists(main.library.save_path(out_sha)))
		# the file of the game already patched is taken as it is: neither the original nor the patch is asked for
		main.library.delete(base_sha)
		main.library.validator = func(d): return "" if RomLibrary.sha1_of(d) == base_sha else "not an original" # as the real one does
		write_bytes("user://check_ui_pick/%s_whole.gba" % tag, patched)
		# the same file where a join asks for the game: "Add it" takes it from there too, and the patch button does as well
		var by_patch: Array = hack_ways[tag]
		var picked_from := [Callable(main.roms_ctl, "_picked_patch"), Callable(main.roms_ctl, "_picked_game")]
		for i in picked_from.size():
			clear_dialogs()
			ok("hack_%s_picker_%d_exists" % [tag, i], picked_from[i].is_valid())
			if picked_from[i].is_valid():
				picked_from[i].call("user://check_ui_pick/%s_whole.gba" % tag)
			await process_frame
			ok("hack_%s_patched_file_from_picker_%d" % [tag, i], main.hacks.exists(out_sha) and dlg_named("D7") == null and main._missing_of(out_sha) == "")
			main.roms_ctl._delete_rom(out_sha)
		# what neither of them takes is still refused as before
		main.roms_ctl._picked_patch("user://check_ui_pick/%s_base.gba" % tag)
		await process_frame
		ok("hack_%s_other_game_as_a_patch_is_refused" % tag, main.hacks.list().is_empty() and (dlg_named("D7") != null or dlg_named("D8") != null))
		clear_dialogs()
		main._picked_rom("user://check_ui_pick/%s_whole.gba" % tag)
		await process_frame
		ok("hack_%s_patched_file_is_taken" % tag, main.selected_rom == out_sha and main._missing_of(out_sha) == "" and main._has_rom()
			and has_label(main.roms_box, h.name) and dlg_named("D4") == null and main.library.list().is_empty(), "%s %s" % [main.selected_rom, main._missing_of(out_sha)])
		ok("hack_%s_patched_file_starts" % tag, main.hacks.image(main.library, out_sha).get("data", PackedByteArray()) == patched)
		# both ways are one game: the same saves (the one played before is there), the same name to the partner, the same settings
		ok("hack_%s_both_ways_are_one_game" % tag, hack_way(main, out_sha) == by_patch and by_patch[0] == str(h.id) and int(by_patch[3]) > 0, "%s / %s" % [hack_way(main, out_sha), by_patch])
		ok("hack_%s_patched_file_is_named_in_the_setup" % tag, main.lobby_ctl._setup_rom_name() == h.name)
		clear_dialogs()
		# its own copy damaged: said so, asking for the file and not for a patch nobody added; the file again repairs it
		write_bytes(main.hacks.cache_path(out_sha), base_bytes)
		var spoilt: Dictionary = main.hacks.image(main.library, out_sha)
		ok("hack_%s_damaged_patched_file" % tag, spoilt.get("reason", "") == "no_image" and main._missing_of(out_sha) == "no_image", str(spoilt.get("reason", "")))
		main._hack_problem(spoilt, out_sha)
		await process_frame
		ok("hack_%s_damaged_patched_file_asks_d2" % tag, dlg_named("D2") != null)
		clear_dialogs()
		main._picked_rom("user://check_ui_pick/%s_whole.gba" % tag)
		await process_frame
		ok("hack_%s_patched_file_again_repairs_it" % tag, main.hacks.image(main.library, out_sha).has("data"))
		# the original and the patch added later join it; without them it still plays
		main._picked_rom("user://check_ui_pick/%s_base.gba" % tag)
		main.roms_ctl._picked_game("user://check_ui_pick/%s.ips" % tag)
		await process_frame
		ok("hack_%s_pieces_added_later" % tag, main.hacks.list().size() == 1 and main.hacks.status(main.library, out_sha).has_patch)
		main.library.delete(base_sha)
		ok("hack_%s_plays_without_the_pieces" % tag, main._missing_of(out_sha) == "" and main.hacks.image(main.library, out_sha).has("data"))
		main.roms_ctl._delete_rom(out_sha)
		ok("hack_%s_patched_file_deleted" % tag, main.hacks.list().is_empty() and not FileAccess.file_exists(main.hacks.cache_path(out_sha))
			and FileAccess.file_exists(main.library.save_path(out_sha)))
		main.library.validator = func(_d): return ""
		clear_dialogs()
	# the two originals the shipped hacks use are named for the player; any other is named by its record
	var hl := HackLibrary.new()
	ok("hack_base_labels", hl.base_label("f3ae088181bf583e55daf962a92bb46f4f1d07b7").contains("Emerald") and hl.base_label("41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc").contains("FireRed")
		and hl.base_label("574fa542ffebb14be69902d1d36f1ec0a4afd71e") == "Pokémon LeafGreen (USA, Europe) rev 0")
	# the Local game asks main for the dialog of a hack's missing piece
	var lg := LocalGame.new()
	root.add_child(lg)
	var asked: Array = []
	lg.cannot_play = func(code: String, owner: Node): asked.append([code, owner])
	lg.play_check = func(): return "no_patch"
	ok("hack_local_blocked_by_a_missing_patch", lg._blocked() and asked == [["no_patch", lg]], str(asked))
	lg.queue_free()
	main.queue_free()
	await process_frame


# The opponent levels each game has (a level the study did not find stays on the
# row, is explained, and the game plays another), a saved Extreme, the partner's consent (a guest's pick is a request to the host; the
# host's goes through the rule-lock in the client), the run card of the Saves screen and the badge on the library card and its cover.
func extreme_run() -> void:
	var Cover := preload("res://rom_cover.gd")
	# each game's ladder: the levels it limits (with a why) and what the game plays for every level (a level not named here is played as chosen)
	var by_name := {}
	for g in why_games():
		by_name[g[0]] = g
	var limited := {
		"emerald": ["extreme"],
		"frlg": ["easy", "extreme"],
		"rr41": ["hard", "extreme"],
	}
	var plays := {
		"emerald": {"very_easy": "very_easy", "easy": "easy", "original": "original", "hard": "hard", "extreme": "extreme"},
		"frlg": {"very_easy": "very_easy", "easy": "original", "original": "original", "hard": "hard", "extreme": "extreme"},
		"rr41": {"very_easy": "very_easy", "easy": "easy", "original": "original", "hard": "original", "extreme": "extreme"}, # X-RR5: Extreme is the switch for Extreme+ in pair battles
	}
	var plays_cat := plays.duplicate(true)
	plays_cat.emerald.extreme = "hard"
	plays_cat.frlg.extreme = "hard"
	plays_cat.rr41.extreme = "original"
	var ladder_bad: Array = []
	var sent_bad: Array = []
	var custom_bad: Array = []
	var kept_bad: Array = []
	for gname: String in limited:
		var gs: Array = by_name[gname]
		var s := why_settings(gs)
		var got: Array = s.limited_values("ai_level").map(func(p): return p[0])
		if got != limited[gname]:
			ladder_bad.append("%s %s" % [gname, got])
		var cgot: Array = s.limited_values("ai_cat_gym").map(func(p): return p[0])
		# the Custom rows say the same as the level row, except Extreme on a game that has Extreme+ (its own text: the categories never reach Extreme+)
		var lrows: Array = s.limited_values("ai_level")
		var crows: Array = s.limited_values("ai_cat_gym")
		var texts_differ := false
		for i in mini(lrows.size(), crows.size()):
			if lrows[i][1] != crows[i][1] and not (lrows[i][0] == "extreme" and s.plus_scope("ai_level") != ""):
				texts_differ = true
		if cgot != limited[gname] or lrows.size() != crows.size() or texts_differ:
			custom_bad.append("%s custom rows %s" % [gname, cgot])
		for lvl: String in plays[gname]:
			s.values.ai_level = lvl
			if why_sent(s, "ai_level") != plays[gname][lvl]:
				sent_bad.append("%s %s sent %s" % [gname, lvl, str(why_sent(s, "ai_level"))])
			if s.values.ai_level != lvl:
				kept_bad.append("%s %s" % [gname, lvl])
		# Custom: a trainer class set to a limited level gets the same level the game plays
		s.values.ai_level = "custom"
		for lvl: String in plays[gname]:
			s.values.ai_cat_gym = lvl
			if why_sent(s, "ai_cat_gym") != plays_cat[gname][lvl] or s.values.ai_cat_gym != lvl:
				custom_bad.append("%s custom %s sent %s" % [gname, lvl, str(why_sent(s, "ai_cat_gym"))])
	ok("ladder_each_game_limits_its_levels", ladder_bad.is_empty(), str(ladder_bad))
	ok("ladder_custom_rows_say_the_same", custom_bad.is_empty(), str(custom_bad))
	ok("ladder_game_gets_the_level_it_plays", sent_bad.is_empty(), str(sent_bad))
	ok("ladder_pick_stays_as_chosen", kept_bad.is_empty(), str(kept_bad))
	var em := why_settings(by_name["emerald"])
	var fr := why_settings(by_name["frlg"])
	var rr := why_settings(by_name["rr41"])
	var em_old := why_settings(by_name["emerald"])
	em_old.lacks = ["ai_plus"]
	var fr_old := why_settings(by_name["frlg"])
	fr_old.lacks = ["ai_plus"]
	ok("ladder_extreme_plus_texts_replace_them", em.plus_scope("ai_level") == "extreme_plus" and fr.plus_scope("ai_level") == "extreme_plus" and em.plus_scope("ai_cat_gym") == "extreme_plus_cat"
		and em_old.plus_scope("ai_level") == "" and rr.plus_scope("ai_level") == "extreme_plus_cfru" and rr.plus_scope("ai_cat_gym") == "extreme_plus_cfru_cat"
		and rr.why("ai_level", "extreme").contains("Extreme+") and not rr.why("ai_level", "extreme").contains("No AI level above") and rr.why("ai_level", "hard").contains("Original")
		and em.why("ai_level", "extreme").contains("Extreme+") and not em.why("ai_level", "extreme").contains("54.5 %") and em.why("ai_cat_gym", "extreme").contains("Custom")
		and em_old.why("ai_level", "extreme").contains("54.5 %") and em_old.level_gets("ai_level", "extreme") == "hard" and em.level_gets("ai_level", "extreme") == "extreme" and em.level_gets("ai_cat_gym", "extreme") == "hard")
	em_old.values.ai_plus = true
	em.values.ai_plus = true
	ok("extreme_plus_row_is_live_where_the_game_has_it", em.is_listed("ai_plus") and fr.is_listed("ai_plus") and why_sent(em, "ai_plus") == true and Settings.new().entry("ai_plus").default == true
		and not em_old.is_listed("ai_plus") and rr.is_listed("ai_plus")
		and why_sent(em_old, "ai_plus") == false and why_sent(rr, "ai_plus") == true)
	em.values.ai_plus = false
	ok("extreme_plus_off_is_sent_off", why_sent(em, "ai_plus") == false)
	ok("ladder_extreme_texts_carry_the_numbers", em_old.why("ai_level", "extreme").contains("54.5 %") and fr_old.why("ai_level", "extreme").contains("50.1 %") and fr.why("ai_level", "easy").contains("85 of 742") and em_old.why("ai_level", "extreme").contains("earns the Hard badge") and not rr.why("ai_level", "hard").contains("badge") and not rr.why("ai_level", "extreme").contains("badge") and not em_old.why("ai_level", "extreme").contains("Extreme badge"))
	ok("ladder_no_extreme_text_is_a_warning", not em.why("ai_level", "extreme").contains("badge will") and Notices.IDS.has("D44") == false and Notices.IDS.has("D45"))
	# a save made with Extreme chosen: the pick stays Extreme, the game gets the top real level of its game
	var saved_bad: Array = []
	for gname: String in limited:
		var s := why_settings(by_name[gname])
		s.values.ai_level = "extreme"
		if s.values.ai_level != "extreme" or why_sent(s, "ai_level") != "extreme":
			saved_bad.append("%s sent %s" % [gname, str(why_sent(s, "ai_level"))])
	ok("saved_extreme_stays_and_the_game_gets_the_top_real_level", saved_bad.is_empty(), str(saved_bad))
	# the Common page: picking a limited level explains and keeps the pick; nothing waits, nothing is red
	var idx := func(o: OptionButton, v: String) -> int:
		for i in o.item_count:
			if o.get_item_text(i) == v:
				return i
		return -1
	var es := why_settings(by_name["emerald"])
	var sc = await profile_screen(es, true, {"guest": false})
	var opt: OptionButton = ctl(sc, "ai_level")
	var ext: int = idx.call(opt, "Extreme")
	ok("extreme_row_is_still_there", ext >= 0 and idx.call(opt, "Custom") >= 0)
	opt.select(ext)
	opt.item_selected.emit(ext)
	await process_frame
	var d := dlg_named("D45")
	ok("extreme_pick_explains_and_keeps_the_pick", d != null and dlg_text(d).contains(es.why("ai_level", "extreme")) and es.values.ai_level == "extreme" and why_sent(es, "ai_level") == "extreme", dlg_text(d) if d != null else "no D45")
	ok("extreme_pick_has_no_red_warning_and_no_wait", d != null and dlg_named("D44") == null and not (d.find_child("use", true, false) is Button))
	clear_dialogs()
	await process_frame
	# picking a level the game does not limit says nothing
	var hard: int = idx.call(opt, "Hard")
	opt.select(hard)
	opt.item_selected.emit(hard)
	await process_frame
	ok("hard_on_emerald_is_plain", open_dialogs().is_empty() and es.values.ai_level == "hard" and why_sent(es, "ai_level") == "hard", str(es.values.ai_level))
	# "Opponent AI" away from the original replaces the opponent level: its rows say so at once, and stop saying it on the way back
	var quiet: Label = sc.rows["ai_level"].silent
	var quiet_before := quiet.visible
	var ai: OptionButton = ctl(sc, "trainer_ai")
	ai.select(1)
	ai.item_selected.emit(1)
	await process_frame
	ok("opponent_level_says_when_it_does_nothing", not quiet_before and quiet.visible and quiet.text.contains("Opponent AI") and quiet.text.contains("Smart")
		and sc.rows["ai_cat_gym"].silent.visible and sc.rows["ai_plus"].silent.visible and not sc.rows["battle_style"].silent.visible, "%s: %s" % [es.values.trainer_ai, quiet.text])
	ai.select(0)
	ai.item_selected.emit(0)
	await process_frame
	ok("opponent_level_note_goes_away", es.values.trainer_ai == "original" and not quiet.visible and not sc.rows["ai_cat_gym"].silent.visible)
	sc.queue_free()
	var gset := why_settings(by_name["emerald"])
	var gsc = await profile_screen(gset, true, {"guest": true, "shared": {"ai_level": "original"}, "reqs": [], "mine": []})
	var asked: Array = []
	gsc.requested.connect(func(id, v): asked.append([id, v]))
	var gopt: OptionButton = ctl(gsc, "ai_level")
	gopt.select(ext)
	gopt.item_selected.emit(ext)
	await process_frame
	ok("guest_extreme_is_a_request_to_the_host", asked == [["ai_level", "extreme"]] and gset.values.ai_level == "original", str(asked))
	clear_dialogs()
	gsc.queue_free()
	var hs := why_settings(by_name["emerald"])
	var hsc = await profile_screen(hs, true, {"guest": false})
	var told: Array = []
	hsc.changed.connect(func(id, v): told.append([id, v]))
	var hopt: OptionButton = ctl(hsc, "ai_level")
	hopt.select(ext)
	hopt.item_selected.emit(ext)
	await process_frame
	ok("host_extreme_reaches_the_client_as_picked", told == [["ai_level", "extreme"]] and hs.values.ai_level == "extreme" and why_sent(hs, "ai_level") == "extreme", str(told))
	clear_dialogs()
	hsc.queue_free()

	# the Saves screen: the run card
	var ss: Node = load("res://saves_screen.gd").new()
	root.add_child(ss)
	ss.setup({"together": true, "auto": [], "slots": [false, false, false], "run": {"badge": "extreme", "loads": 0, "ai": 4}})
	await process_frame
	var rc: Node = ss.find_child("run_card", true, false)
	var line: Node = ss.find_child("run_badge_line", true, false)
	ok("saves_run_card_shows_the_badge", rc != null and line != null and line.text == "Badge: Hard", line.text if line != null else "no card")
	ss.refresh({"together": true, "auto": [], "slots": [false, false, false], "run": {"badge": "extreme*", "loads": 0, "ai": 4, "lowered": true}})
	await process_frame
	ok("saves_run_card_shows_the_star", ss.find_child("run_badge_line", true, false).text == "Badge: Hard*")
	# A run whose status line still says "extreme" (an old record, the id never changed) shows under the new name everywhere
	ok("old_extreme_record_shows_under_the_new_name", Cover.badge_text("extreme") == "Hard" and Cover.badge_text("extreme*") == "Hard*" and Cover.badge_text("") == ""
		and not ss.find_child("run_card", true, false).find_children("*", "Label", true, false).any(func(l): return l.text.contains("Extreme")))
	ss.refresh({"together": true, "auto": [], "slots": [false, false, false], "run": {"loads": 2, "ai": 4}})
	await process_frame
	var all := ""
	for l in find_all(ss.find_child("run_card", true, false), "Label", []):
		all += l.text + "\n"
	ok("saves_run_card_tells_a_manual_load_took_it", all.contains("No badge yet") and all.contains("loaded by hand 2 time(s)"), all)
	ss.refresh({"together": true, "auto": [], "slots": [false, false, false]})
	await process_frame
	ok("saves_run_card_absent_without_a_run", ss.find_child("run_card", true, false) == null)
	ss.queue_free()

	# the badge on the cover and on the slot's line of the library card
	var tr := TextureRect.new()
	root.add_child(tr)
	Cover.add_badge(tr, "extreme*")
	var tag: Node = tr.find_child("run_badge", true, false)
	ok("cover_badge_tag", tag != null and find_all(tag, "Label", [])[0].text == "Hard*")
	var none := TextureRect.new()
	Cover.add_badge(none, "")
	ok("cover_without_a_badge_has_no_tag", none.get_child_count() == 0)
	none.free()
	tr.queue_free()
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.library.validator = func(_d): return ""
	Tutorial.mark_seen(main.cfg)
	var lib: RomLibrary = main.library
	var sha := "e".repeat(40)
	dummy(lib.rom_path(sha), 0x200, 7)
	fake_save(lib.save_path(sha, 1), [3])
	main.selected_rom = sha
	main.core = RefCounted.new() # a stand-in (a game runs), taken away before any frame
	main.cfg.set_value("portal", "last_slot", 1)
	main._keep_run_badge({"x": {"run": {"badge": "extreme"}}})
	ok("badge_kept_per_rom_and_slot", main.cfg.get_value("run_badge", Cover.badge_key(sha, 1), "") == "extreme")
	main.core = null
	main._fill_roms()
	await process_frame
	var lines := ""
	for l in find_all(main.roms_box, "Label", []):
		lines += l.text + "\n"
	ok("library_card_shows_the_badge_on_its_line", lines.contains("Hard") and not lines.contains("Extreme"), lines)
	main.core = RefCounted.new()
	main._keep_run_badge({"x": {"run": {"loads": 1}}}) # a manual load took it away
	main.core = null
	ok("badge_forgotten_when_the_run_has_none", main.cfg.get_value("run_badge", Cover.badge_key(sha, 1), "") == "")
	main._fill_roms()
	await process_frame
	ok("library_card_without_a_badge_has_no_tag", not has_label_containing(main.roms_box, "Hard") and has_label(main.roms_box, "1 save file"))
	DirAccess.remove_absolute(lib.rom_path(sha)) # the fixture goes: the desktop-size lobby check counts the ROMs the library holds
	DirAccess.remove_absolute(lib.save_path(sha, 1))
	main.queue_free()
	await process_frame


# ---- the way back into a game: saves and the Local game's partner, "The joiner's way back") ----------

func delete_slot_game() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.library.validator = func(_d): return ""
	Tutorial.mark_seen(main.cfg)
	var lib: RomLibrary = main.library
	var sha := "c".repeat(40)
	var other := "d".repeat(40)
	dummy(lib.rom_path(sha), 0x200, 7)
	for k in [sha, other]:
		fake_save(lib.save_path(k, 1), [3])
		fake_save(lib.save_path(k, 2), [5])
		for slot in [1, 2]:
			var cp := lib.checkpoints_path(k, slot)
			DirAccess.make_dir_recursive_absolute(cp.path_join("sub"))
			FileAccess.open(cp.path_join("index.json"), FileAccess.WRITE).store_string("{}")
			FileAccess.open(cp.path_join("sub").path_join("x.ss"), FileAccess.WRITE).store_string("state")
	var keep2 := FileAccess.get_file_as_bytes(lib.save_path(sha, 2))
	var keep_other := FileAccess.get_file_as_bytes(lib.save_path(other, 1))
	main.selected_rom = sha
	main._fill_roms()
	await process_frame
	var b1: Button = slot_del(main, sha, 1)
	var b2: Button = slot_del(main, sha, 2)
	ok("delete_game_button_per_slot", b1 != null and b2 != null and lib.slot_has_game(sha, 1) and lib.slot_has_game(sha, 2))
	# follow-up: the card lists every slot that holds a game or a record, in slot order; 1 and 2 always, empty 3 to 6 never.
	# A game in slot 4 and a configured but unplayed alone place 5: "Game 4 · ..." (with its own Delete game) and "Game 5 · Alone: empty"
	fake_save(lib.save_path(sha, 4), [3])
	var slot5: Dictionary = main._slot_store().create(sha, "alone", 5, {}, {}, main.cfg)
	main._fill_roms()
	await process_frame
	var texts: Array = main._slot_lines(sha).map(func(l): return l[0]).filter(func(t): return str(t).contains(": empty") or str(t).contains(": saved game ("))
	ok("card_lists_slot_4_and_5", slot5.get("slot", 0) == 5 and texts.size() == 4 and str(texts[0]).begins_with("Together: saved game (") and str(texts[1]).begins_with("Alone: saved game (")
		and str(texts[2]).begins_with("Game 4 · Together: saved game (") and texts[3] == "Game 5 · Alone: empty", str(texts))
	ok("card_slot_4_has_its_delete_game", slot_del(main, sha, 4) != null and slot_del(main, sha, 5) == null
		and slot_del(main, sha, 3) == null and slot_del(main, sha, 6) == null)
	ok("card_empty_slots_3_and_6_not_listed", not texts.any(func(t): return str(t).begins_with("Game 3") or str(t).begins_with("Game 6")), str(texts))
	main._slot_store().delete(sha, 4, main.cfg)
	main._slot_store().delete(sha, 5, main.cfg)
	main._fill_roms()
	await process_frame
	ok("card_back_to_two_lines", main._slot_lines(sha).filter(func(l): return str(l[0]).begins_with("Game ")).is_empty() and not lib.slot_has_game(sha, 4))
	b1 = slot_del(main, sha, 1) # the card was drawn again: the old buttons are gone
	b2 = slot_del(main, sha, 2)
	# refused while a game runs, or while this device's relay holds a room
	main.core = RefCounted.new() # a stand-in, taken away before any frame runs (main's frame would drive it)
	b1.pressed.emit()
	var busy_game: String = main.delete_slot_game(sha, 1)
	main.core = null
	await process_frame
	ok("delete_game_refused_in_a_game", dlg_named("D43") != null and dlg_named("D42") == null and busy_game == "busy"
		and FileAccess.file_exists(lib.save_path(sha, 1)))
	clear_dialogs()
	await process_frame
	main.relay = Relay.new() # a room on this device's relay; taken away before main's frame polls (and sweeps) it
	main.relay.rooms["AB12"] = {}
	b1.pressed.emit()
	var busy_room: String = main.delete_slot_game(sha, 1)
	main.relay = null
	await process_frame
	ok("delete_game_refused_with_a_room_open", dlg_named("D43") != null and busy_room == "busy" and lib.slot_has_game(sha, 1), busy_room)
	clear_dialogs()
	# asked with a danger dialog; Cancel keeps everything
	b1.pressed.emit()
	await process_frame
	var d := dlg_named("D42")
	ok("delete_game_asks_d42_together", d != null and dlg_text(d).contains("Delete your Together save file?") and button(d, "Delete game") != null
		and button(d, "Delete game").theme_type_variation == "DangerButton", dlg_text(d) if d else "")
	if d:
		button(d, "Cancel").pressed.emit()
		await process_frame
	ok("delete_game_cancel_keeps_it", lib.save_info(sha, 1).saved and DirAccess.dir_exists_absolute(lib.checkpoints_path(sha, 1)))
	clear_dialogs()
	# Delete: slot 1 of this record goes; slot 2 and the other record stay byte for byte
	b1 = slot_del(main, sha, 1)
	b1.pressed.emit()
	await process_frame
	d = dlg_named("D42")
	if d:
		button(d, "Delete game").pressed.emit()
		await process_frame
	clear_dialogs()
	ok("delete_game_slot_1_files_gone", not FileAccess.file_exists(lib.save_path(sha, 1)) and not DirAccess.dir_exists_absolute(lib.checkpoints_path(sha, 1)))
	ok("delete_game_slot_2_untouched", FileAccess.get_file_as_bytes(lib.save_path(sha, 2)) == keep2 and FileAccess.file_exists(lib.checkpoints_path(sha, 2).path_join("sub/x.ss")))
	ok("delete_game_other_record_untouched", FileAccess.get_file_as_bytes(lib.save_path(other, 1)) == keep_other
		and FileAccess.file_exists(lib.checkpoints_path(other, 1).path_join("index.json")) and FileAccess.file_exists(lib.checkpoints_path(other, 2).path_join("index.json")))
	ok("delete_game_rom_stays", FileAccess.file_exists(lib.rom_path(sha)))
	await process_frame
	ok("delete_game_card_redrawn", slot_del(main, sha, 1) == null and slot_del(main, sha, 2) != null
		and slot_del(main, sha, 2) != null)
	ok("delete_game_next_start_is_new", not lib.save_info(sha, 1).saved and not lib.slot_has_game(sha, 1) and not main._first_alone())
	# slot 2 through its own dialog
	slot_del(main, sha, 2).pressed.emit()
	await process_frame
	d = dlg_named("D42")
	ok("delete_game_asks_d42_alone", d != null and dlg_text(d).contains("Delete your own game?"), dlg_text(d) if d else "")
	if d:
		button(d, "Delete game").pressed.emit()
		await process_frame
	clear_dialogs()
	ok("delete_game_slot_2_files_gone", not FileAccess.file_exists(lib.save_path(sha, 2)) and not DirAccess.dir_exists_absolute(lib.checkpoints_path(sha, 2))
		and lib.slot_has_game(other, 2))
	# a slot holding only joint checkpoints (a new game before its first in-game save) still offers it: a rejoin would load them
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_path(sha, 1))
	FileAccess.open(lib.checkpoints_path(sha, 1).path_join("index.json"), FileAccess.WRITE).store_string("{}")
	ok("delete_game_counts_checkpoints_only", lib.slot_has_game(sha, 1) and not lib.save_info(sha, 1).saved)
	ok("delete_game_refuses_bad_requests", lib.delete_slot_game("../" + "c".repeat(37), 1) == "bad_request" and lib.delete_slot_game(sha, RomLibrary.MAX_SLOTS + 1) == "bad_request" and lib.delete_slot_game(sha, 0) == "bad_request"
		and lib.delete_slot_game("z".repeat(40), 1) == "bad_request")
	main.queue_free()
	await process_frame
	for k in [sha, other]:
		lib.delete_slot_game(k, 1)
		lib.delete_slot_game(k, 2)
	DirAccess.remove_absolute(lib.rom_path(sha))

func saves_and_return() -> void:
	# the save is named after the ROM's hash only: the same file whatever way the ROM came in
	var lib := RomLibrary.new()
	lib.dir = "user://check_ui_roms_saves"
	lib.saves_dir = lib.dir + "/saves"
	wipe(lib.saves_dir)
	wipe(lib.dir)
	lib.validator = func(_d): return ""
	dummy("user://check_ui_pick/via_path.gba", 3000, 9, true)
	DirAccess.copy_absolute("user://check_ui_pick/via_path.gba", "user://check_ui_pick/Other Name (copy).gba") # a content:// pick has another name
	var one := lib.import_file("user://check_ui_pick/via_path.gba")
	var two := lib.import_file("user://check_ui_pick/Other Name (copy).gba")
	ok("save_path_by_hash", one.sha1 == two.sha1 and lib.save_path(one.sha1) == "%s/%s.sav" % [lib.saves_dir, one.sha1] and two.new == false)
	ok("save_path_same_every_session", RomLibrary.new().save_path(one.sha1) == "user://saves/%s.sav" % one.sha1) # the real default
	# what the lobby can tell about a save
	ok("save_info_missing", lib.save_info(one.sha1) == {"saved": false, "time": 0})
	fake_save(lib.save_path(one.sha1), [])
	ok("save_info_blank_flash", lib.save_info(one.sha1).saved == false, "a created-but-unplayed file is not a game")
	fake_save(lib.save_path(one.sha1), [5])
	var info := lib.save_info(one.sha1)
	ok("save_info_played", info.saved == true and info.time > 0, str(info))
	fake_save(lib.save_path(one.sha1), [30])
	ok("save_info_hall_of_fame_only_is_not_a_game", lib.save_info(one.sha1).saved == false)

	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.library.validator = func(_d): return ""
	main._picked_rom("user://check_ui_pick/via_path.gba")
	await process_frame
	var sha: String = main.selected_rom
	wipe(main.library.saves_dir)
	main._fill_roms()
	ok("card_no_save", has_label(main.roms_box, "No save files"))
	fake_save(main.library.save_path(sha), [3])
	main._fill_roms()
	ok("card_saved", has_label(main.roms_box, "1 save file"))

	# the save goes to the disk when the app is paused, loses focus or closes, and an older extension without flush() is fine
	var fake := SaveCore.new()
	main.core = fake
	main._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	main._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	ok("flush_on_pause", fake.flushes == 2 and fake.unloads == 0, str(fake.flushes))
	main._notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	ok("unload_on_close", fake.unloads == 1)
	var old := OldCore.new()
	main.core = old
	main._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	ok("pause_with_old_extension", old.unloads == 0)
	main._flush_save()
	main.core = null
	main._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	ok("pause_in_the_lobby", true)
	# the partner is told when the app goes to the background and when it is back, once each
	var told := FakeCore.new()
	main.core = told
	main._set_paused(false) # whatever the lines above left
	told.lua.clear()
	main._set_paused(true)
	main._set_paused(true)
	main._set_paused(false)
	ok("pause_tells_the_partner", told.lua == ["coop.away(true)", "coop.away(false)"], str(told.lua))
	# a finger that was on a key when the app was put down holds nothing when it comes back
	var was_pad = main.pad
	main.pad = load("res://touch_pad.gd").new()
	root.add_child(main.pad)
	main.pad._touches[0] = null
	main._set_paused(true)
	ok("pause_lets_the_touch_keys_go", main.pad._touches.is_empty(), str(main.pad._touches))
	main._set_paused(false)
	main.pad.queue_free()
	main.pad = was_pad
	# a Local host: its own relay runs no frame while the app is paused, so the message is passed on as it is sent
	var host_relay = load("res://relay.gd").new()
	var port := 0
	for p in range(47911, 47931):
		if host_relay.listen(p, "127.0.0.1") == OK:
			port = p
			break
	var peers: Array[StreamPeerTCP] = [StreamPeerTCP.new(), StreamPeerTCP.new()] # the guest first: the worst order for one poll
	for peer in peers:
		peer.connect_to_host("127.0.0.1", port)
		OS.delay_msec(20)
		host_relay.poll()
		peer.poll()
	var say := func(i: int, line: String) -> String: # one line from client i, and what the other has after the pumps
		peers[i].put_data((line + "\n").to_utf8_buffer())
		var got := ""
		for _n in 5:
			OS.delay_msec(10)
			host_relay.poll()
			for peer in peers:
				peer.poll()
				if peer.get_available_bytes() > 0:
					got += peer.get_utf8_string(peer.get_available_bytes())
		return got
	var created: String = say.call(1, '{"t":"create","v":4}')
	var at := created.find('"room":"')
	say.call(0, '{"t":"join","room":"%s","v":4}' % created.substr(at + 8, 4))
	var sender := SocketCore.new()
	sender.peer = peers[1]
	main.core = sender
	main.relay = host_relay
	main._set_paused(true)
	OS.delay_msec(50) # nothing polls the relay from here: what the guest has is what left at the pause
	peers[0].poll()
	var arrived := peers[0].get_utf8_string(peers[0].get_available_bytes()) if peers[0].get_available_bytes() > 0 else ""
	ok("pause_of_a_local_host_reaches_the_guest", arrived.contains('"away"'), arrived)
	main.core = null
	main._set_paused(false)
	main.relay = null
	host_relay.stop()

	# a Local game: the joiner remembers it like the host, as one entry that opens the Local game screen
	main.hud = Label.new()
	main.menu = PanelContainer.new()
	main.menu.hide()
	main.server_text = "192.168.49.1:7777"
	main.playing_local = true
	main._on_status({"in_room": true, "room": "QX7K", "partner": true})
	main._on_status({"in_room": true, "room": "QX7K", "partner": true})
	var cfgfile := ConfigFile.new()
	cfgfile.load(main.config_path)
	var kept := Friends.new()
	kept.load_from(cfgfile)
	ok("local_partner_remembered", kept.list.size() >= 1 and kept.list[0].local == true and kept.list[0].room == "" and kept.list[0].server == "", str(kept.list))
	ok("local_partner_one_entry", kept.list.filter(func(e): return e.local).size() == 1)
	# online games keep the room and the address, apart from Local entries
	main.tracked_room = ""
	main.had_partner = false
	main.server_text = "relay.example:7777"
	main.playing_local = false
	main._on_status({"in_room": true, "room": "ABCD", "partner": true})
	ok("online_partner_keeps_room", main.friends.list[0].local == false and main.friends.list[0].room == "ABCD" and main.friends.list[0].server == "relay.example:7777")
	ok("local_entry_stays_apart", main.friends.list.filter(func(e): return e.local).size() == 1)
	# the lobby shows the Local entry and "Play again" opens the Local game screen instead of joining a room that no longer exists
	main.hud.queue_free()
	main.menu.queue_free()
	main._fill_friends()
	await process_frame
	var local_at := -1
	for i in main.friends.list.size():
		if main.friends.list[i].local:
			local_at = i
	ok("local_row_text", find_all(main.friends_box, "Label", []).any(func(l): return l.text.begins_with("Local game, no internet")))
	main._play_again(local_at)
	await process_frame
	var pick: Node = main.slots_screen
	ok("local_play_again_picks_the_game_first", pick != null and pick.for_play == "together")
	if pick != null:
		var go: Button = pick.find_child("slot_play_%d" % pick.chosen, true, false)
		if go == null:
			go = pick.find_child("slot_new_%d" % pick.chosen, true, false)
			if go != null:
				go.pressed.emit()
				await process_frame
				go = pick.find_child("slot_create_ok", true, false)
				if go != null:
					go.pressed.emit()
					await process_frame
				go = pick.find_child("slot_play_%d" % pick.chosen, true, false)
		if go != null:
			go.pressed.emit()
	await process_frame
	var screen: Node = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("local_game.gd"):
			screen = ch
	ok("local_play_again_opens_local_screen", screen != null and not main.lobby.visible and main.core == null)
	# the lobby's online server stays what the player had; the Local screen remembers the joiner's gateway apart
	main._remember_server("my.server:7777", false)
	main._remember_server("192.168.49.1:7777", true)
	main._remember_server("127.0.0.1:7777", true)
	ok("local_server_apart", str(main.cfg.get_value("portal", "server")) == "my.server:7777" and str(main.cfg.get_value("portal", "local_server")) == "192.168.49.1:7777")
	# older entries (before the flag) load as online ones
	var legacy := ConfigFile.new()
	legacy.set_value("friends", "list", [{"name": "Old", "server": "a:1", "room": "OLD1", "last": "d"}])
	var lf := Friends.new()
	lf.load_from(legacy)
	ok("friends_legacy_entry_is_online", lf.list.size() == 1 and lf.list[0].local == false)
	main.queue_free()
	await process_frame
	wipe(lib.saves_dir)
	wipe(lib.dir)


func joint_checkpoints() -> void:
	ok("cp_call", Portal.checkpoints_call("C:\\Users\\x\\AppData\\Roaming\\Godot\\app_userdata\\p\\checkpoints\\abc", false)
		== "coop.checkpoints([==[C:/Users/x/AppData/Roaming/Godot/app_userdata/p/checkpoints/abc/]==], { solo = false })")
	ok("cp_call_solo", Portal.checkpoints_call("/data/user/0/p/files/checkpoints/abc/", true) == "coop.checkpoints([==[/data/user/0/p/files/checkpoints/abc/]==], { solo = true })")
	ok("cp_call_says_saved", Portal.checkpoints_call("/x/cp", false, 1) == "coop.checkpoints([==[/x/cp/]==], { solo = false, saved = true })"
		and Portal.checkpoints_call("/x/cp", false, 0).ends_with("{ solo = false, saved = false })"))
	ok("cp_call_proof", Portal.checkpoints_call("/x/cp", false, 1, "ABCDEF01", {"known": {"abcdef01": "A\"b"}, "same": true, "rand": "ab12"})
		== "coop.checkpoints([==[/x/cp/]==], { solo = false, saved = true, pair = \"abcdef01\", known = { [%s] = %s }, same = true, rand = \"ab12\" })" % [Portal.lua_string("abcdef01"), Portal.lua_string("A\"b")])
	ok("cp_call_refuses_what_a_long_string_cannot_carry", Portal.checkpoints_call("/a]==]b", false) == "" and Portal.checkpoints_call("/a\nb", false) == "")
	ok("cp_dates", SavesScreen.date_text(0) == "unknown date" and SavesScreen.date_text(1791636740).length() >= 11, SavesScreen.date_text(1791636740))

	# the files on this device: the pair with the newest entry, only entries whose state file is there, ids that name nothing else
	var dir := OS.get_environment("COOP_PORTAL_CFG").get_base_dir().path_join("cp-check")
	wipe(dir)
	DirAccess.make_dir_recursive_absolute(dir)
	ok("cp_disk_view_empty", SavesScreen.disk_view(dir).is_empty())
	var idx := {"v": 1, "pairs": {
		"0a1b2c3d": {"seq": 5, "auto": [{"id": "0a1b2c3d-5", "t": 1791636000, "zone": "Route 101"}, {"id": "0a1b2c3d-4", "t": 1791635000, "zone": "Littleroot Town", "pre": true},
			{"id": "0a1b2c3d-2", "t": 1791634000, "zone": "Littleroot Town"}], "slots": {"1": {"id": "0a1b2c3d-3", "t": 1791634500, "zone": "Oldale Town"}, "2": {"id": "../evil-1", "t": 9}}},
		"99999999": {"seq": 1, "auto": [{"id": "99999999-1", "t": 1700000000, "zone": "Petalburg City"}], "slots": {}}}, "solo": []}
	var f := FileAccess.open(dir.path_join("index.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(idx))
	f.close()
	for id in ["0a1b2c3d-5", "0a1b2c3d-4", "0a1b2c3d-3", "99999999-1"]: # 0a1b2c3d-2's file is gone
		var s := FileAccess.open(dir.path_join(id + ".ss"), FileAccess.WRITE)
		s.store_string("x")
		s.close()
	var dv := SavesScreen.disk_view(dir)
	ok("cp_disk_view_newest_pair", dv.get("auto", []).map(func(e): return e.id) == ["0a1b2c3d-5", "0a1b2c3d-4"], str(dv))
	ok("cp_disk_view_slots", dv.get("slots", []).size() == 3 and dv.slots[0] is Dictionary and dv.slots[0].id == "0a1b2c3d-3" and dv.slots[1] is bool and dv.slots[2] is bool, str(dv.get("slots")))

	for k in [0, -1]: # a focus given while the page opens, first and last button: Back stays in view, the last one is brought into it
		var opened := SavesScreen.new()
		opened.setup({"host": true, "together": true, "auto": dv.auto, "slots": dv.slots}, false, "", 1)
		root.add_child(opened)
		var bs: Array = find_all(opened, "Button", []).filter(func(b): return not b.disabled)
		(bs[k] as Button).grab_focus()
		for i in 6:
			await process_frame
		var r: Rect2 = (bs[k] as Button).get_global_rect()
		ok("cp_saves_opens_on_its_focus_%d" % k, r.position.y >= 0.0 and r.end.y <= opened.size.y + 1.0, "%s in %s" % [r, opened.size])
		opened.free()

	# the host in a game together: a request from the guest, the Saves screen, Load and Save
	var view := {"host": true, "together": true, "req": {"id": "0a1b2c3d-3", "label": "slot:1"},
		"auto": [{"id": "0a1b2c3d-6", "t": 1791636740, "zone": "Littleroot Town", "from": "slot:1", "both": true},
			{"id": "0a1b2c3d-5", "t": 1791636000, "zone": "Route 101", "pre": true, "both": true},
			{"id": "0a1b2c3d-2", "t": 1791634000, "zone": "Littleroot Town", "both": false}],
		"slots": [{"id": "0a1b2c3d-3", "t": 1791634500, "zone": "Oldale Town", "both": true}, false, false], "solo": false}
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var core := FakeCore.new()
	main.core = core
	main.touch = true
	main._game_screen()
	var st := status_line(true, {"guest": false, "shared": {}, "reqs": [], "mine": []})
	st["saves"] = view
	main._on_status(st)
	ok("cp_badge_counts_the_load_request", main.menu_badge.visible and main.menu_badge.text == "1", main.menu_badge.text)
	main.menu.show()
	main.menu_ctl._show_badge(Time.get_ticks_msec())
	ok("cp_badge_never_over_the_open_menu", not main.menu_badge.visible)
	main.menu.hide()
	main.menu_ctl._show_badge(Time.get_ticks_msec())
	ok("cp_badge_back_with_the_game", main.menu_badge.visible)
	main._fill_menu()
	ok("u2d_menu_has_the_achievements_entry", button(main.menu_box, "Achievements") != null)
	ok("cp_menu_has_saves", button(main.menu_box, "Saves") != null)
	main._open_requests_page()
	ok("cp_menu_has_saves_and_the_request", buttons_named(main.menu_box, "Accept").size() == 1
		and find_all(main.menu_box, "Label", []).any(func(l): return l.text == "Your partner asks to load checkpoint 1"))
	main.menu.show()
	await process_frame
	await process_frame
	ok("menu_leaves_room_for_the_focus_ring", main.menu_box.position.x >= 5.0 and main.menu_box.position.y >= 5.0
		and main.menu_box.get_parent().size.x - main.menu_box.position.x - main.menu_box.size.x >= 5.0, str(main.menu_box.position))
	var src := preload("res://saves_screen.gd")
	ok("cp_labels_are_said_by_the_app", src.source_text("slot 3") == "checkpoint 3" and src.source_text("own") == "your own autosave"
		and src.source_text("auto:1791636740").begins_with("the autosave of ") and src.source_text(null) == "a save"
		and src.source_text("slot:x") == "slot:x" and src.source_text("la ranura 2") == "la ranura 2")
	buttons_named(main.menu_box, "Reject")[0].pressed.emit()
	ok("cp_reject_tells_the_client", core.lua.back() == "coop.cp_answer(false)" and not main.menu_badge.visible, str(core.lua.back()))
	main._on_status(st) # asked again
	button(main.menu_box, "Saves").pressed.emit()
	await process_frame
	var ss: Node = main.saves_screen
	ok("cp_saves_opens", ss != null and not main.menu.visible)
	ok("cp_saves_lists", buttons_named(ss, "Load").size() == 4 and buttons_named(ss, "Save").size() == 3 and buttons_named(ss, "Accept").size() == 1,
		"%d load, %d save" % [buttons_named(ss, "Load").size(), buttons_named(ss, "Save").size()])
	var texts: Array = find_all(ss, "Label", []).map(func(l): return l.text)
	ok("cp_saves_texts", texts.any(func(t): return t.begins_with("Newest autosave · ")) and texts.any(func(t): return t.begins_with("Autosave of "))
		and texts.has("Checkpoint 2 · empty") and texts.any(func(t): return t.begins_with("Checkpoint 1 · ")) and texts.has("Littleroot Town · goes on from checkpoint 1")
		and texts.any(func(t): return t.ends_with("Your partner's game does not have it.")), str(texts))
	var not_both: Button = ss.find_child("Load 0a1b2c3d-2", true, false)
	ok("cp_one_partner_lacks_cannot_load", not_both != null and not_both.disabled)
	(ss.find_child("Load 0a1b2c3d-5", true, false) as Button).pressed.emit()
	ok("cp_load_tells_the_client", core.lua.back() == 'coop.cp_load("0a1b2c3d-5")', core.lua.back())
	(ss.find_child("Save 2", true, false) as Button).pressed.emit()
	ok("cp_save_tells_the_client", core.lua.back() == "coop.cp_save(2)", core.lua.back())
	buttons_named(ss, "Accept")[0].pressed.emit()
	await process_frame
	ok("cp_accept_on_the_screen", core.lua.back() == "coop.cp_answer(true)" and buttons_named(main.saves_screen, "Accept").is_empty())
	main._toggle_menu() # Esc: back to the game
	await process_frame
	ok("cp_esc_closes_saves", main.saves_screen == null and not main.menu.visible)
	# the guest with a request waiting: nothing loads until the host answers; alone: only the own autosave
	var gv := view.duplicate(true)
	gv.erase("req")
	gv["host"] = false
	gv["mine"] = "0a1b2c3d-3"
	var gst := status_line(false, {"guest": true, "shared": {}, "reqs": [], "mine": []})
	gst["saves"] = gv
	main._on_status(gst)
	main._open_saves()
	await process_frame
	ok("cp_guest_waits", not main.menu_badge.visible and buttons_named(main.saves_screen, "Load").all(func(b): return b.disabled)
		and find_all(main.saves_screen, "Label", []).any(func(l): return l.text.begins_with("Waiting for Player 1")))
	var av := {"host": true, "together": false, "auto": view.auto, "slots": view.slots, "solo": {"id": "solo-4", "t": 1791636000, "zone": "Route 102"}}
	var ast := status_line(true, {"guest": false, "shared": {}, "reqs": [], "mine": []})
	ast["saves"] = av
	main._on_status(ast)
	await process_frame
	var loads := buttons_named(main.saves_screen, "Load").filter(func(b): return not b.disabled)
	ok("cp_alone_loads_only_its_own", loads.size() == 1 and loads[0].name == "Load solo-4" and buttons_named(main.saves_screen, "Save").is_empty())
	var all_texts: Callable = func(n: Node) -> Array: return find_all(n, "Label", []).map(func(l): return l.text)
	main._close_saves()
	main.cfg.set_value("portal", "last_slot", 2)
	var av2 := av.duplicate(true)
	av2["can_solo"] = true
	var ast2 := status_line(true, {"guest": false, "shared": {}, "reqs": [], "mine": []})
	ast2["saves"] = av2
	main._on_status(ast2)
	main._open_saves()
	await process_frame
	var t2: Array = all_texts.call(main.saves_screen)
	ok("saves_tells_the_slot_alone", t2.has("This game saves into save file 2: your own game alone.") and not t2.has("This game saves into save file 1: your game together."), str(t2))
	var how_info: Button = main.saves_screen.find_child("how_saving", true, false).find_child("info_button", true, false)
	ok("saves_tells_where_to_save", how_info.tooltip_text.contains("Save from the game's own menu (START > SAVE): it goes into that save file."), how_info.tooltip_text)
	var now: Button = main.saves_screen.find_child("SaveNow", true, false)
	ok("saves_alone_has_save_now", now != null and now.text == "Save now" and not now.disabled and main.saves_screen.find_child("how_saving", true, false).is_ancestor_of(now))
	now.pressed.emit()
	ok("saves_save_now_tells_the_client", core.lua.back() == "coop.cp_save_solo()", core.lua.back())
	main._close_saves()
	main.cfg.set_value("portal", "last_slot", 1)
	main._on_status(st)
	main._open_saves()
	await process_frame
	var t1: Array = all_texts.call(main.saves_screen)
	ok("saves_tells_the_slot_together", t1.has("This game saves into save file 1: your game together.") and main.saves_screen.find_child("SaveNow", true, false) == null, str(t1))
	main._close_saves()
	clear_dialogs() # the partner's load request above opened its notice
	main.queue_free()
	await process_frame

	# on the phones: everything inside the view
	for d in DEVICES:
		if d[3] != "phone":
			continue
		var logical := UIScale.logical_size(d[1], d[2] / 160.0)
		var pv := probe_view(logical)
		var s := SavesScreen.new()
		pv[1].add_child(s)
		s.setup(view)
		await settle_layout()
		var bad := too_wide(s, logical.x, 720.0, 720.0)
		ok("cp_saves_%s_inside" % d[0], bad.is_empty() and buttons_named(s, "Save").size() == 3, str(bad))
		pv[0].queue_free()
		await process_frame

	# the Local game screen: Saves... before entering, a pick is the save the game starts from
	var lg := LocalGame.new()
	lg.saves_dir = dir
	var holder := Control.new()
	root.add_child(holder)
	lg.setup(func(): return "", func(_i): pass, "", FakePlugin.new(), Callable())
	holder.add_child(lg)
	await process_frame
	ok("cp_local_has_saves", button(lg, "Saves") != null)
	button(lg, "Saves").pressed.emit()
	await process_frame
	var pick: Node = lg.saves_screen
	ok("cp_local_saves_open", pick != null and not lg.visible and buttons_named(pick, "Pick").size() == 3 and buttons_named(pick, "Save").is_empty())
	ok("cp_local_saves_tells_both_slots", find_all(pick, "Label", []).any(func(l): return l.text == Lang.t("Each save file keeps its own save and the kind it was created with, together or alone.") and not l.text.contains("file 1") and not l.text.contains("file 2")) and pick.find_child("SaveNow", true, false) == null)
	(pick.find_child("Load 0a1b2c3d-3", true, false) as Button).pressed.emit()
	await process_frame
	ok("cp_local_pick", lg.prefer == "0a1b2c3d-3" and lg.saves_screen == null and lg.visible and lg.prefer_label.text.begins_with("Starts from the save of "), lg.prefer_label.text)
	holder.queue_free()
	await process_frame
	var empty := LocalGame.new()
	empty.saves_dir = dir.path_join("none")
	empty.setup(func(): return "", func(_i): pass, "", FakePlugin.new(), Callable())
	ok("cp_local_without_saves", button(empty, "Saves") == null)
	empty.free()
	wipe(dir)

func own_saves() -> void:
	clear_dialogs()
	var s := SavesScreen.new()
	root.add_child(s)
	var sent: Array = []
	s.load_pressed.connect(func(id): sent.append(id))
	s.setup({"together": false, "can_solo": true, "auto": [], "slots": [false, false, false],
		"solo": {"id": "solo-2", "t": 1791636000}, "hand": {"id": "solo-4", "t": 1791635000},
		"before": [{"id": "solo-7", "t": 1791634000, "apart": true}, {"id": "solo-6", "t": 1791633000}]})
	await process_frame
	var heads: Array = find_all(s, "Label", []).map(func(l): return l.text).filter(func(t): return t.begins_with("Your ") and t.contains(" · "))
	ok("own_saves_rows", heads.map(func(t): return t.get_slice(" · ", 0)) == ["Your own save", "Your own autosave", "Your game while your partner was away", "Your game before a load"], str(heads))
	var load_of := func(id): return s.find_child("Load " + id, true, false) as Button
	ok("own_saves_load_alone", ["solo-2", "solo-4", "solo-7", "solo-6"].all(func(id): return load_of.call(id) != null and not load_of.call(id).disabled))
	for answer in ["cancel", "confirm"]:
		if load_of.call("solo-7") != null:
			load_of.call("solo-7").pressed.emit()
		await process_frame
		var ask: Node = dlg_named("load_own_ask")
		ok("own_saves_asks_" + answer, ask != null and sent.is_empty()
			and find_all(ask, "Label", []).any(func(l): return l.text == "Load this save?")
			and find_all(ask, "Label", []).any(func(l): return l.text == "Your game goes back to %s. The game as it is now stays in this list if you are walking around freely." % SavesScreen.date_text(1791634000)), str(sent))
		if ask != null:
			(ask.find_child(answer, true, false) as Button).pressed.emit()
		for i in 30:
			await process_frame
		ok("own_saves_" + answer, sent == ([] if answer == "cancel" else ["solo-7"]), str(sent))
	s.refresh({"together": true, "auto": [], "slots": [false, false, false], "solo": false, "hand": false, "before": [{"id": "solo-7", "t": 1791634000}]})
	ok("own_saves_wait_with_a_partner", load_of.call("solo-7") != null and load_of.call("solo-7").disabled)
	s.queue_free()
	clear_dialogs()
	await process_frame

# A page's title is sized against its own row: one line beside Back where it fits at 48, 40 or 32, and Back keeps its height
func page_headers() -> void:
	for w: int in [560, 640, 760, 1200]:
		var pv := probe_view(Vector2(1366, 768))
		var page := VBoxContainer.new()
		page.size = Vector2(w, 700)
		pv[1].add_child(page)
		var title := UI.label("Partidas guardadas", "TitleLabel", false)
		var back := UI.button("Back", func(): pass)
		page.add_child(UI.sub_header(back, title))
		await settle_layout()
		ok("header_%d_one_line_beside_back" % w, title.get_line_count() == 1 and page.size.x <= w + 0.5 and title.position.x >= back.size.x + 11.0,
			str([title.get_line_count(), page.size.x, title.position.x]))
		ok("header_%d_back_keeps_its_height" % w, back.size.y <= back.get_combined_minimum_size().y + 0.5, str(back.size.y))
		pv[0].queue_free()


func _initialize() -> void:
	if not start_run():
		return
	await process_frame # the main loop is running before the first test builds nodes
	logic()
	library_logic()
	beta_scope_checks()
	await screens()
	await hacks_in_the_lobby()
	await hack_update_carries_the_save()
	await save_slots()
	await delete_slot_game()
	await extreme_run()
	await speed_button()
	await page_headers()
	await saves_and_return()
	await joint_checkpoints()
	await own_saves()
	finish_run()


# A stand-in core whose coop.away() writes to a real socket, as the client's does
class SocketCore extends FakeCore:
	var peer: StreamPeerTCP

	func run_lua(code: String) -> bool:
		if code.begins_with("coop.away("):
			peer.put_data(('{"t":"away","on":%s}\n' % str(code.contains("true"))).to_utf8_buffer())
		return true
