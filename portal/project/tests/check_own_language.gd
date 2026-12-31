# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/ui/ui_base.gd"
# Settings > My game > Each player in their own language, the app's part, headless on a scratch library with invented images (no ROM,
# no window): the option, which copy a join plays, what each refusal says, what the codes carry and what the game is told.
# Run: node --test portal/own-language.test.mjs

const GameLanguage := preload("res://game_language.gd")
const JoinGame := preload("res://join_game.gd")
const InviteLink := preload("res://invite_link.gd")
const LanBeacon := preload("res://lan_beacon.gd")
const LanFind := preload("res://lan_find.gd")
const SlotStore := preload("res://slot_store.gd")
const ROMS := "user://check_own_language_roms"

var en := "a".repeat(40)    # FireRed, English
var es := "b".repeat(40)    # FireRed, Spanish
var fr := "c".repeat(40)    # FireRed, French
var en1 := "1".repeat(40)   # FireRed, English, revision 1
var leaf := "d".repeat(40)  # LeafGreen, Spanish
var em := "e".repeat(40)    # Emerald, English
var ems := "f".repeat(40)   # Emerald, Spanish
var both := {"mine": true, "theirs": true}


func _initialize() -> void:
	BetaScope.active = false
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_own_language: set COOP_PORTAL_CFG to a scratch file (portal/own-language.test.mjs does)")
		quit(2)
		return
	OS.set_environment("COOP_PORTAL_ROMS", ROMS)
	wipe(ROMS)
	GameLanguage.records = [{"code": "BPRE", "revision": 0, "sha1": en}, {"code": "BPRS", "revision": 0, "sha1": es},
		{"code": "BPRF", "revision": 0, "sha1": fr}, {"code": "BPRE", "revision": 1, "sha1": en1}, {"code": "BPGS", "revision": 0, "sha1": leaf},
		{"code": "BPEE", "revision": 0, "sha1": em}, {"code": "BPES", "revision": 0, "sha1": ems}]
	which_copy()
	option()
	codes()
	await the_app()
	wipe(ROMS)
	print("UI done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func pick(game: String, have: Array, mine: bool, theirs: bool, prefer: Array = []) -> Dictionary:
	return GameLanguage.join_copy(game, have, mine, theirs, prefer)


func which_copy() -> void:
	var mixes := func(p: Array) -> bool:
		var family := str(p[0]).substr(0, 3)
		return p.size() == 2 and p[0] != p[1] and str(p[1]).substr(0, 3) == family and GameLanguage.MIX_FAMILIES.has(family)
	ok("every_proven_pair_can_mix", GameLanguage.PROVEN_TOGETHER.all(mixes))
	ok("both_on_takes_the_other_copy", pick(en, [es], true, true) == {"sha1": es})
	ok("both_off_is_today", pick(en, [es], false, false) == {} and pick(em, [ems], false, false) == {})
	ok("host_on_only_is_turn_on_here", pick(en, [es], false, true) == {"why": "off_here"})
	ok("join_on_only_is_turn_on_there", pick(en, [es], true, false) == {"why": "off_there"})
	ok("emerald_cannot_mix", pick(em, [ems], true, true) == {"why": "pair"} and pick(em, [ems], true, false) == {"why": "pair"}
		and pick(em, [ems], false, true) == {"why": "pair"})
	ok("another_game_is_today", pick(en, [leaf], true, true) == {} and pick(en, [em], true, false) == {})
	ok("same_language_other_revision_is_today", pick(en, [en1], true, true) == {})
	ok("revision_1_mixes_with_another_language", pick(en1, [es], true, true) == {"sha1": es} and pick(es, [en1], true, true) == {"sha1": en1})
	ok("changed_copy_is_today", pick("9".repeat(40), [es], true, true) == {} and pick(en, ["9".repeat(40)], true, true) == {}
		and pick("radicalred", [es], true, true) == {} and pick("", [es], true, true) == {})
	ok("the_hosts_own_file_stays", pick(en, [en, es], true, true) == {})
	ok("the_chosen_game_wins_over_it", pick(en, [en, es], true, true, [es]) == {"sha1": es} and pick(en, [es, en], true, true, [en]) == {})
	ok("first_preferred_wins", pick(en, [es, fr], true, true, [fr, es]) == {"sha1": fr} and pick(en, [es, fr], true, true, [leaf, es]) == {"sha1": es})
	ok("without_a_preference_one_is_taken", pick(en, [fr, es], true, true) == {"sha1": es})
	var said := ["off_here", "off_there", "pair"].map(func(w: String) -> String: return GameLanguage.why_text(w))
	ok("each_reason_has_its_words", said.all(func(t: String) -> bool: return t != "") and GameLanguage.why_text("") == ""
		and said[0].contains("on this device") and said[1].contains("on their device") and said[2].contains("same game language"), str(said))
	ok("no_promise_of_story_or_hack", said.all(func(t: String) -> bool: return not t.to_lower().contains("story") and not t.contains("Radical")))


func option() -> void:
	var s := Settings.new()
	var e: Dictionary = s.entry("own_language")
	ok("off_by_default", e.get("default") == false and s.values.get("own_language") == false)
	ok("personal", e.get("owner", "") == Settings.OWNER_PORTAL and s.portal_ids().has("own_language"))
	ok("on_the_my_game_page", s.live_entries(Settings.PAGE_MYGAME).any(func(x: Dictionary) -> bool: return x.id == "own_language"))
	var before: Dictionary = s.for_client()
	s.set_value("own_language", true, "now")
	ok("rules_and_options_stay_the_same", s.for_client() == before and not before.rules.has("own_language"))
	var cfg := ConfigFile.new()
	s.save_personal(cfg)
	var t := Settings.new()
	t.load_personal(cfg)
	ok("kept_on_the_device", t.values.get("own_language") == true)
	var told := str(e.get("desc", "")) + str(e.get("label", ""))
	ok("the_text_promises_no_story_no_hack", told != "" and not told.to_lower().contains("story") and not told.contains("Radical"), told)
	s.set_value("own_autorun", true, "now")
	var shown := func(x: Dictionary) -> Variant: return s.values.get(x.id)
	var code := Profiles.export_config(s, shown, "mine", false)
	ok("no_settings_code_carries_it", not code.common.has("own_language") and code.common.get("own_autorun") == true, str(code.common))
	var moved := func(p: Dictionary) -> Array: return p.changes.map(func(c: Dictionary) -> String: return c.id)
	var none := Profiles.export_config(t, func(x: Dictionary) -> Variant: return x.default, "theirs", false)
	var taken := Profiles.plan_import(s, none, shown, false, false)
	ok("a_code_without_it_leaves_it_on", not moved.call(taken).has("own_language") and moved.call(taken).has("own_autorun"), str(taken.changes))
	var off := Settings.new()
	var asked := Profiles.plan_import(off, {"common": {"own_language": true}}, func(x: Dictionary) -> Variant: return off.values.get(x.id), false, false)
	ok("a_code_never_turns_it_on", not moved.call(asked).has("own_language") and asked.notices.is_empty(), str(asked.changes) + str(asked.notices))
	var original := Profiles.values_of(s, "original")
	ok("a_profile_never_turns_it_off", not original.has("own_language") and original.has("own_autorun"), str(original.keys()))
	ok("told_to_the_game", Portal.own_language_call(true) == "coop.own_language(true)" and Portal.own_language_call(false) == "coop.own_language(false)")


func codes() -> void:
	var info := {"server": "10.0.0.5:7777", "room": "ABCD", "game": en, "name": "Ana", "pair": "0a1b2c3d"}
	var plain := QR.join_text(info)
	ok("qr_off_is_unchanged", QR.join_text(info.merged({"own": false})) == plain and not QR.join_parse(plain).has("own"))
	var on := QR.join_parse(QR.join_text(info.merged({"own": true})))
	ok("qr_says_it", on.get("own") == true and on.game == en and on.room == "ABCD" and on.server == info.server and on.pair == info.pair, str(on))
	var long := info.merged({"name": "Ana", "gname": "Our long adventure", "ssid": "AndroidShare_1234", "password": "p"})
	long["password"] = "p".repeat(1 + QR.MAX_BYTES - QR.join_text(long).to_utf8_buffer().size()) # the text fills the code to the last byte
	var full := QR.join_text(long)
	var full_on := QR.join_text(long.merged({"own": true}))
	ok("qr_full_keeps_every_name", full.to_utf8_buffer().size() == QR.MAX_BYTES and full_on == full
		and QR.join_parse(full_on).gname == "Our long adventure" and not QR.join_parse(full_on).has("own"), "%d %s" % [full.length(), full_on])
	long["password"] = str(long.password).substr(4) # four bytes free: the switch is said
	var room := QR.join_text(long.merged({"own": true}))
	ok("qr_with_room_says_it", room.to_utf8_buffer().size() == QR.MAX_BYTES and QR.join_parse(room).get("own") == true
		and QR.join_parse(room).gname == "Our long adventure", "%d %s" % [room.length(), room])
	var link := {"room": "AB23CD", "relay": "", "game": en, "players": 3}
	var bare := InviteLink.make(link)
	ok("link_off_is_unchanged", InviteLink.make(link.merged({"own": false})) == bare and not InviteLink.parse(bare).has("own"))
	ok("link_says_it", InviteLink.parse(InviteLink.make(link.merged({"own": true}))).get("own") == true)
	ok("found_says_it_only_when_on", JoinGame.found("s", "R", "", "", "", en, "", "", null, true).get("own") == true
		and not JoinGame.found("s", "R", "", "", "", en).has("own"))
	for on_host: bool in [true, false]:
		var f := LanFind.new(0, 7777, PackedStringArray(), "ABCD")
		var msg := {"t": "here", "port": 7777, "id": "other", "room": "ABCD", "game": en}
		if on_host:
			msg["own"] = true
		f._take(JSON.parse_string(JSON.stringify(msg)), "10.0.0.5")
		ok("beacon_heard_%s" % on_host, f.found == "10.0.0.5" and f.found_own == on_host)


func add_rom(lib: RomLibrary, sha1: String, code: String) -> void:
	var data := PackedByteArray()
	data.resize(0x200)
	for i in code.length():
		data[0xAC + i] = code.unicode_at(i)
	DirAccess.make_dir_recursive_absolute(lib.dir)
	var f := FileAccess.open(lib.rom_path(sha1), FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


func only(main: Node, held: Dictionary, chosen: String) -> void:
	var lib: RomLibrary = main.library
	wipe(lib.dir)
	wipe(lib.saves_dir)
	for sha1: String in held:
		add_rom(lib, sha1, held[sha1])
	main.selected_rom = chosen
	main.roms_ctl._fill_roms()


func own(main: Node, on: bool) -> void:
	main.settings.set_value("own_language", on, "now")


## What a join by code, QR or Wi-Fi does: the dialog's words when it stops, and whether it went on and with which copy
func join(main: Node, host: String, theirs: bool, extra := {}) -> Dictionary:
	clear_dialogs()
	await process_frame
	var info := {"server": "10.0.0.5:7777", "room": "ABCD", "game": host, "name": "Ana", "pair": "0a1b2c3d"}
	if theirs:
		info["own"] = true
	info.merge(extra, true)
	var went: Array = []
	main.games_ctl._prepare_join(info, func() -> void: went.append(true))
	await process_frame
	var d: Node = dlg_named("JoinMissing")
	var out := {"went": went.size() == 1, "game": info.game, "asked": d != null, "text": dlg_text(d) if d != null else ""}
	clear_dialogs()
	return out


func the_app() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	Tutorial.mark_seen(main.cfg)
	only(main, {es: "BPRS"}, es)
	var why := func(w: String) -> String: return GameLanguage.why_text(w)
	var says := func(r: Dictionary, w: String) -> bool: return r.asked and not r.went and r.text.contains(why.call(w))
	var today := func(r: Dictionary) -> bool: return r.asked and not r.went and ["off_here", "off_there", "pair"].all(func(w: String) -> bool: return not r.text.contains(why.call(w)))

	own(main, false)
	var r: Dictionary = await join(main, en, false)
	ok("join_both_off_as_today", today.call(r), str(r))
	r = await join(main, en, true)
	ok("join_host_on_says_turn_on_here", says.call(r, "off_here"), str(r))
	own(main, true)
	r = await join(main, en, false)
	ok("join_older_or_off_host_says_turn_on_there", says.call(r, "off_there"), str(r))
	r = await join(main, en, true)
	ok("join_both_on_goes_on_with_own_copy", r.went and not r.asked and r.game == es and main.selected_rom == es, str(r))
	r = await join(main, leaf, true)
	ok("join_another_game_as_today", today.call(r), str(r))
	only(main, {en1: "BPRE"}, en1) # a third device with another revision of the host's language: refused as ever
	r = await join(main, en, true)
	ok("join_same_language_other_revision_as_today", today.call(r), str(r))
	only(main, {ems: "BPES"}, ems)
	r = await join(main, em, true)
	ok("join_emerald_says_pair", says.call(r, "pair"), str(r))
	only(main, {fr: "BPRF"}, fr) # a third seat in a third language: the same rule, seat by seat
	r = await join(main, en, true)
	ok("join_third_language", r.went and r.game == fr, str(r))

	only(main, {es: "BPRS", fr: "BPRF"}, es)
	var store := SlotStore.new(main.library)
	ok("saved_game_made", store.create(fr, SlotStore.KIND_TOGETHER, 2, {}, {"role": "guest", "pair": "0a1b2c3d"}, main.cfg) == {"slot": 2})
	r = await join(main, en, true)
	ok("join_goes_back_to_the_copy_that_holds_the_game", r.went and r.game == fr and main.selected_rom == fr, str(r))

	await two_copies(main)

	only(main, {es: "BPRS"}, es)
	own(main, false)
	var lg_off: Dictionary = await invite(main, en, true)
	ok("invite_host_on_says_turn_on_here", lg_off.asked and lg_off.text.contains(why.call("off_here")), str(lg_off))
	lg_off = await invite(main, en, false)
	ok("invite_both_off_as_today", lg_off.asked and not lg_off.text.contains(why.call("off_here")), str(lg_off))
	own(main, true)
	lg_off = await invite(main, en, true)
	ok("invite_both_on_selects_own_copy", lg_off.ready and not lg_off.asked and main.selected_rom == es, str(lg_off))

	await waiting_screen(main)
	hosted(main)
	wipe(main.library.saves_dir)
	main.queue_free()
	await process_frame
	await started()


## One game carried to the other language's copy ("Game language"), so two copies hold the pair: the copy chosen here, else the one
## last played with it; a Continue keeps its card's. Then a save file older than pair ids, known by the partner's name. All through the
## real prepare_join.
func two_copies(main: Node) -> void:
	only(main, {en: "BPRE", es: "BPRS", fr: "BPRF"}, es)
	own(main, true)
	var store := SlotStore.new(main.library)
	var guest := {"role": "guest", "pair": "0a1b2c3d", "partner": "Ana", "addr": "10.0.0.5:7777"}
	ok("two_copies_made", store.create(en, SlotStore.KIND_TOGETHER, 2, {}, guest, main.cfg) == {"slot": 2} and store.carry(en, es, 2, main.cfg, 1) == "")
	for chosen: String in [en, es]:
		for host: String in [en, es]:
			main.selected_rom = chosen
			var r: Dictionary = await join(main, host, true)
			ok("two_copies_join_chosen_%s_host_%s" % [chosen[0], host[0]], r.went and main.selected_rom == chosen, "went %s opens %s" % [r.went, main.selected_rom[0]])
	for last: String in [en, es]:
		store.update(en, 2, {"played": 2000 if last == en else 1000}, main.cfg)
		store.update(es, 1, {"played": 2000 if last == es else 1000}, main.cfg)
		main.selected_rom = fr
		var r: Dictionary = await join(main, en, true)
		ok("two_copies_join_last_played_%s" % last[0], r.went and main.selected_rom == last, "went %s opens %s" % [r.went, main.selected_rom[0]])
	for card: String in [en, es]:
		for host: String in [en, es]:
			for chosen: String in [en, es]:
				main.selected_rom = chosen
				var went: bool = await continue_card(main, card, host)
				ok("two_copies_continue_card_%s_host_%s_chosen_%s" % [card[0], host[0], chosen[0]], went and main.selected_rom == card,
					"went %s opens %s" % [went, main.selected_rom[0]])

	for on: bool in [false, true]: # a save file with no pair id: the partner's name knows it, the option on or off
		only(main, {en: "BPRE", es: "BPRS"}, es)
		own(main, on)
		store.create(en, SlotStore.KIND_TOGETHER, 2, {}, {"role": "guest", "partner": "Ana", "addr": "10.0.0.5:7777"}, main.cfg)
		var r: Dictionary = await join(main, en, on)
		ok("old_save_with_no_pair_id_%s" % on, r.went and main.selected_rom == en, "went %s opens %s" % [r.went, main.selected_rom[0]])
	store.create(es, SlotStore.KIND_TOGETHER, 2, {}, guest, main.cfg)
	main.selected_rom = en
	var exact: Dictionary = await join(main, en, true)
	ok("the_pair_id_counts_before_a_name", exact.went and main.selected_rom == es, "went %s opens %s" % [exact.went, main.selected_rom[0]])
	wipe(main.library.saves_dir)


## Continue on the guest's card of copy `card`, the host playing `host`, on through the real prepare_join: whether the join went on
func continue_card(main: Node, card: String, host: String) -> bool:
	clear_dialogs()
	var lg := LocalGame.new()
	lg.join_only = true
	lg.continue_guest = true
	lg.continue_plan = {"role": "guest", "game": card, "pair": "0a1b2c3d", "partner": "Ana"}
	lg.margins_override = [0, 0, 0, 0]
	lg.find_port = 0
	lg.setup(func() -> String: return "", func(_i): pass, "", null)
	root.add_child(lg)
	await process_frame
	var went: Array = []
	lg.language_pick = func(info: Dictionary, have: Array) -> Dictionary: return main.games_ctl._language_pick(info, have)
	lg.prepare_join = func(info: Dictionary, _then: Callable) -> void: main.games_ctl._prepare_join(info, func() -> void: went.append(true))
	lg._proceed({"server": "10.0.0.5:7777", "room": "ABCD", "game": host, "name": "Ana", "pair": "0a1b2c3d", "ssid": "", "own": true})
	await process_frame
	lg.queue_free()
	clear_dialogs()
	await process_frame
	return went.size() == 1


func invite(main: Node, host: String, theirs: bool) -> Dictionary:
	clear_dialogs()
	await process_frame
	var inv := {"room": "AB23CD", "game": host, "players": 2, "relay": ""}
	if theirs:
		inv["own"] = true
	var ready: bool = main.play_ctl._invite_game(inv)
	await process_frame
	var d: Node = dlg_named("JoinMissing")
	var out := {"ready": ready, "asked": d != null, "text": dlg_text(d) if d != null else ""}
	clear_dialogs()
	return out


## Continue on the guest's card, the host's code scanned: the host's game is its own language's file
func waiting_screen(main: Node) -> void:
	for on: bool in [false, true]:
		own(main, on)
		var lg := LocalGame.new()
		lg.join_only = true
		lg.continue_guest = true
		lg.continue_plan = {"role": "guest", "game": es, "pair": "0a1b2c3d", "partner": "Ana"}
		lg.margins_override = [0, 0, 0, 0]
		lg.find_port = 0
		lg.setup(func() -> String: return "", func(_i): pass, "", null)
		root.add_child(lg)
		await process_frame
		lg.language_pick = func(info: Dictionary, have: Array) -> Dictionary: return main.games_ctl._language_pick(info, have)
		var prepared: Array = []
		lg.prepare_join = func(info: Dictionary, _then: Callable) -> void: prepared.append(info.duplicate())
		lg._proceed({"server": "10.0.0.5:7777", "room": "ABCD", "game": en, "name": "Ana", "pair": "0a1b2c3d", "ssid": "", "own": true})
		if on:
			ok("continue_goes_on_with_own_copy", prepared.size() == 1 and prepared[0].game == es, str(prepared))
		else:
			ok("continue_off_says_turn_on_here", prepared.is_empty() and dlg_text(lg.wait_box).contains(GameLanguage.why_text("off_here")), dlg_text(lg.wait_box))
		lg.queue_free()
		await process_frame


## The host's beacon answers for a room it made earlier: what it says is what the option says now
func hosted(main: Node) -> void:
	main.hosted["ABCD"] = {"game": en, "name": "Ana", "pair": "0a1b2c3d", "gname": ""}
	own(main, false)
	ok("beacon_off_is_unchanged", not main.play_ctl._hosted_answer("ABCD").has("own"))
	own(main, true)
	ok("beacon_says_it_for_a_room_made_before", main.play_ctl._hosted_answer("ABCD").get("own") == true)
	for on: bool in [false, true]: # what goes on the wire, asked by the code and by the saved game's pair id
		own(main, on)
		var b := LanBeacon.new()
		b.lookup = func(code: String) -> Dictionary: return main.play_ctl._hosted_answer(code)
		b.pair_lookup = func(_pair: String) -> Dictionary: return main.play_ctl._hosted_answer("ABCD")
		var by_code: Dictionary = b.answer({"t": "find", "room": "ABCD"}, "10.0.0.9")
		var by_pair: Dictionary = b.answer({"t": "find", "pair": "0a1b2c3d"}, "10.0.0.9")
		ok("beacon_reply_%s" % on, by_code.get("game") == en and by_pair.get("game") == en and by_code.has("own") == on and by_pair.has("own") == on, "%s %s" % [by_code, by_pair])
	var lg := LocalGame.new()
	lg.host_info = main.hosted["ABCD"]
	lg.own_of = main.games_ctl._own_language
	main.add_child(lg)
	ok("host_qr_says_it", lg.join_info("", "", "10.0.0.5:7777").get("own") == true)
	own(main, false)
	ok("host_qr_off_is_unchanged", not lg.join_info("", "", "10.0.0.5:7777").has("own"))
	lg.queue_free()
	main.hosted.clear()


## A stand-in for the client's entry script: an invented image is not a ROM the client runs for. It keeps, in order, what the app says
## about own_language, host and join; any other call is taken and dropped.
const STAND_IN := """
said = {}
local kept = { own_language = true, host = true, join = true }
local function any(name)
  return setmetatable({}, {
    __call = function(_, first) if kept[name] then said[#said + 1] = name == "own_language" and tostring(first) or name end end,
    __index = function(_, k) return any(k) end })
end
coop = setmetatable({}, { __index = function(_, k) return any(k) end })
"""


## The game is told before it hosts or joins, and at once when the option changes during it
func started() -> void:
	var script := "user://check_own_language_stand_in.lua"
	var stand_in := FileAccess.open(script, FileAccess.WRITE)
	stand_in.store_string(STAND_IN)
	stand_in.close()
	OS.set_environment("COOP_LUA", ProjectSettings.globalize_path(script))
	for on: bool in [false, true]:
		var main = load("res://main.tscn").instantiate() # a fresh one: a started game has no lobby to start another from
		root.add_child(main)
		await process_frame
		main.library.validator = func(_d) -> String: return ""
		Tutorial.mark_seen(main.cfg)
		only(main, {es: "BPRS"}, es)
		var rom := PackedByteArray()
		rom.resize(0x1000000)
		rom.encode_u32(0, 0xEA00002E)
		rom[0xB2] = 0x96
		rom.encode_u32(0xC0, 0xEAFFFFFE)
		for i in 4:
			rom[0xAC + i] = "BPRS".unicode_at(i)
		var file := FileAccess.open(main.library.rom_path(es), FileAccess.WRITE)
		file.store_buffer(rom)
		file.close()
		own(main, on)
		main.roms_ctl._save_cfg()
		main.settings.save_to(main.cfg)
		main._play("ABCD")
		await process_frame
		if main.core == null:
			ok("game_started_%s" % on, false, "no core")
			main.queue_free()
			continue
		told(main, "game_told_at_start_%s" % on, str(on)) # first, before any host or join
		if not on:
			main.panels_ctl._apply_change("own_language", true)
			told(main, "game_told_a_change_on", "false,true")
			main.panels_ctl._apply_change("own_language", false)
			told(main, "game_told_a_change_off", "false,true,false")
		main.core = null
		clear_dialogs()
		wipe(main.library.saves_dir)
		main.queue_free()
		await process_frame
	OS.set_environment("COOP_LUA", "")
	DirAccess.remove_absolute(script)


## `want`: the start of what the stand-in heard, "," between
func told(main: Node, label: String, want: String) -> void:
	main.core.take_logs()
	# at the start the option comes before any host or join; a change comes after them, whenever the game got to them
	var from := "said" if not want.contains(",") else "(function() local o = {} for _, w in ipairs(said) do if w ~= 'join' and w ~= 'host' then o[#o + 1] = w end end return o end)()"
	var good: bool = main.core.run_lua("local s = table.concat(" + from + ", ',') assert(s:sub(1, %d) == '%s', 'heard ' .. s)" % [want.length(), want])
	ok(label, good, "" if good else "\n".join(main.core.take_logs()).right(300).replace("\n", " | "))
