# SPDX-License-Identifier: GPL-3.0-or-later

# The adventure diary (session_diary.gd), run by portal/diary.test.mjs: saves built here byte by byte (check_save_peek.gd's builder; no
# ROM, no save file) for every layout, the diary file, and what delete, restore and copy of a save file do with it. Prints
# "DIARY name=ok|FAIL detail" and "DIARY done failed=N".
extends SceneTree

const Builder := preload("res://tests/check_save_peek.gd")
const SavePeek := preload("res://save_peek.gd")
const DiaryPage := preload("res://diary_page.gd")
const DiaryCard := preload("res://diary_card.gd")
const GamePicture := preload("res://game_picture.gd")
const Lang := preload("res://lang.gd")
const SessionDiary := preload("res://session_diary.gd")
const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")
const SlotCopy := preload("res://slot_copy.gd")

const ROOT := "user://check_diary"
const SHA := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("DIARY %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	for game in ["bpee", "bpre", "bpge", "rr41"]:
		_sessions(game)
	_file()
	_slots()
	_last_session()
	_other_game()
	_card_facts()
	await _card_layout()
	await _card_saved()
	print("DIARY done failed=%d" % failed)
	quit(1 if failed else 0)


# A built save with these caught national numbers (their bits), its checksums made good again
static func save(game: String, state: Dictionary, caught := []) -> PackedByteArray:
	var data: PackedByteArray = Builder.save(game, [state])
	var at: Dictionary = SavePeek.GAMES[game]
	var id := 1 if at.dex_in_sb1 else 0
	var size: int = at.piece if id > 0 else SavePeek.DATA
	var sector := data.slice(id * 0x1000, (id + 1) * 0x1000)
	for b in at.dex_bytes:
		sector[at.dex + b] = 0
	for n: int in caught:
		sector[at.dex + ((n - 1) >> 3)] |= 1 << ((n - 1) & 7)
	Builder._sum(sector, size)
	for b in 0x1000:
		data[id * 0x1000 + b] = sector[b]
	return data


func _put(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


# One whole session: the save as it was (null = none), then as it is; returns the diary
func _run(game: String, before: Variant, after: Variant, who := Callable(), minutes := 0) -> Array:
	var dir := ROOT.path_join("run")
	var path := dir.path_join("d.json")
	var sav := dir.path_join("g.sav")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(sav)
	if before != null:
		_put(sav, before)
	var d := SessionDiary.new()
	d.begin(path, sav, game, who)
	if who.is_valid():
		d.partner_seen()
	if after != null:
		_put(sav, after)
	if d.running():
		d.session.ticks -= minutes * 60000
	d.end()
	d.end() # a second one writes nothing
	return SessionDiary.read(path)


func _sessions(game: String) -> void:
	var tag := game + "_"
	var a := save(game, {"badges": 0, "party": [Builder.mon("TREECKO", 5)], "minutes": 10}, [252])
	var top := 386 if game == "rr41" else 151
	var b := save(game, {"badges": 1, "party": [Builder.mon("TREECKO", 14), Builder.mon("RALTS", 9)], "minutes": 52}, [252, 1, top])
	var got := _run(game, a, b, func() -> String: return "Ana", 42)
	ok(tag + "session", got.size() == 1 and got[0].min == 42 and got[0].together and got[0]["with"] == "Ana" and got[0].new_badges == 1 and got[0].badges == 1
		and got[0].get("caught") == 2 and got[0].get("lv0") == 5 and got[0].get("lv1") == 14 and got[0].team.size() == 2 and got[0].team[1].name == "RALTS", str(got))
	ok(tag + "nothing_changed", _run(game, a, a).is_empty())
	var long := _run(game, a, a, Callable(), 3)
	ok(tag + "long_without_change", long.size() == 1 and not long[0].together and long[0]["with"] == "" and long[0].new_badges == 0 and long[0].get("caught") == 0, str(long))
	var back := _run(game, b, a)
	ok(tag + "backwards", back.size() == 1 and back[0].new_badges == 0 and back[0].get("caught") == 0 and back[0].badges == 0, str(back))
	var fresh := _run(game, null, b, Callable(), 2)
	ok(tag + "new_game", fresh.size() == 1 and fresh[0].new_badges == 1 and fresh[0].get("caught") == 3 and fresh[0].get("lv0") == 0, str(fresh))
	var blank := PackedByteArray()
	blank.resize(0x20000)
	blank.fill(0xFF)
	ok(tag + "blank_save_is_new", _run(game, blank, b, Callable(), 2)[0].get("caught") == 3)
	var junk := blank.duplicate()
	junk.fill(0x5A)
	var unsure := _run(game, junk, b, Callable(), 2)
	ok(tag + "unreadable_start_no_gains", unsure.size() == 1 and unsure[0].new_badges == 0 and not unsure[0].has("caught") and not unsure[0].has("lv0") and unsure[0].badges == 1, str(unsure))
	# Android: paused, killed (no end), or back in and closed: one line either way
	var path := ROOT.path_join("run/p.json")
	var sav := ROOT.path_join("run/p.sav")
	DirAccess.remove_absolute(path)
	_put(sav, a)
	var d := SessionDiary.new()
	d.begin(path, sav, game)
	d.session.ticks -= 7 * 60000
	d.set_paused(true)
	var kept := SessionDiary.read(path)
	ok(tag + "a_pause_keeps_the_session", kept.size() == 1 and kept[0].min == 7 and kept[0].new_badges == 0, str(kept))
	d.set_paused(false)
	_put(sav, b)
	d.session.ticks -= 5 * 60000
	d.end()
	kept = SessionDiary.read(path)
	ok(tag + "the_close_replaces_it", kept.size() == 1 and kept[0].min == 12 and kept[0].new_badges == 1, str(kept))
	# A computer that goes off (no end at all): the ten-minute copy stays, and the next session is a line of its own
	DirAccess.remove_absolute(path)
	_put(sav, a)
	d = SessionDiary.new()
	d.begin(path, sav, game)
	d.session.ticks -= 9 * 60000
	d.tick()
	ok(tag + "not_yet", not FileAccess.file_exists(path))
	d.session.ticks -= 60000
	d.session.kept -= SessionDiary.KEEP_MS
	d.tick()
	kept = SessionDiary.read(path)
	ok(tag + "kept_while_playing", kept.size() == 1 and kept[0].min == 10, str(kept))
	d.session.ticks -= 10 * 60000
	d.session.kept -= SessionDiary.KEEP_MS
	d.tick()
	kept = SessionDiary.read(path)
	ok(tag + "kept_again_in_its_place", kept.size() == 1 and kept[0].min == 20, str(kept))
	d = SessionDiary.new()
	d.begin(path, sav, game)
	d.session.ticks -= 3 * 60000
	d.end()
	kept = SessionDiary.read(path)
	ok(tag + "after_a_crash_a_new_line", kept.size() == 2 and kept[1].min == 3, str(kept))
	ok(tag + "no_save_at_all", _run(game, null, null).is_empty())


func _file() -> void:
	var path := ROOT.path_join("file/d.json")
	DirAccess.remove_absolute(path)
	ok("no_file", SessionDiary.read(path).is_empty())
	for bad in ["", "not json {", "[1,2]", "3", "{\"entries\":3}", "{\"entries\":[1,\"a\",null,[]]}"]:
		_put(path, bad.to_utf8_buffer())
		ok("damaged_%d" % bad.length(), SessionDiary.read(path).is_empty(), bad)
	_put(path, JSON.stringify({"entries": [{"t": "x", "min": null, "together": "yes", "with": 3, "badges": [], "new_badges": {}, "caught": "3", "lv0": true,
		"team": ["a", {"name": 4}, {"name": "A", "level": "9", "egg": null}]}, {"min": 1e300, "team": 7}]}).to_utf8_buffer())
	var got := SessionDiary.read(path)
	ok("odd_types", got.size() == 2 and got[0].t == 0 and got[0].min == 0 and not got[0].together and got[0]["with"] == "" and not got[0].has("caught")
		and got[0].team.size() == 1 and got[0].team[0].level == 0 and not got[0].team[0].egg and got[1].team.is_empty(), str(got))
	ok("append_over_damage", SessionDiary.append(path, {"t": 1, "min": 2}) == OK and SessionDiary.read(path).size() == 3)
	_put(path, "{\"entries\":[{\"t\":5".to_utf8_buffer())
	ok("damage_is_set_aside", SessionDiary.append(path, {"t": 1, "min": 2}) == OK and SessionDiary.read(path).size() == 1
		and FileAccess.get_file_as_string(path + SessionDiary.DAMAGED).ends_with("5"))
	var kept := JSON.stringify({"entries": [{"t": 9, "min": 4}]})
	_put(path, kept.to_utf8_buffer())
	_put(path + SessionDiary.DAMAGED, "older".to_utf8_buffer())
	FileAccess.set_unix_permissions(path, 0) # held by another program or closed to this one: not damaged
	if FileAccess.file_exists(path) and FileAccess.open(path, FileAccess.READ) == null:
		var err := SessionDiary.append(path, {"t": 10, "min": 1})
		FileAccess.set_unix_permissions(path, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
		ok("an_unreadable_diary_is_left_alone", err != OK and FileAccess.get_file_as_string(path) == kept
			and FileAccess.get_file_as_string(path + SessionDiary.DAMAGED) == "older", "%d %s" % [err, FileAccess.get_file_as_string(path)])
	FileAccess.set_unix_permissions(path, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	DirAccess.remove_absolute(path + SessionDiary.DAMAGED)
	_put(path, JSON.stringify({"entries": [{"t": 9, "min": 4, "lv1": 12}]}).to_utf8_buffer())
	ok("a_level_without_its_before", "\n".join(DiaryPage.lines(SessionDiary.read(path)[0])).contains("12"))
	DirAccess.remove_absolute(path)
	for i in SessionDiary.MAX + 5:
		SessionDiary.append(path, {"t": i, "min": 1})
	var all := SessionDiary.read(path)
	ok("cap", all.size() == SessionDiary.MAX and all[0].t == 5 and all[-1].t == SessionDiary.MAX + 4, str(all.size()))


func _times(lib: RomLibrary, slot: int) -> Array:
	return SessionDiary.read(lib.diary_path(SHA, slot)).map(func(e: Dictionary) -> int: return e.t)


# The save file's card in My games says what the last session gave
func _last_session() -> void:
	var path := ROOT.path_join("last_%d.diary.json" % Time.get_ticks_usec())
	ok("last_session_no_diary", DiaryPage.last_session(path, "", 5000) == "")
	SessionDiary.append(path, {"t": 1000, "min": 5, "new_badges": 3})
	SessionDiary.append(path, {"t": 100000, "min": 58, "new_badges": 1, "caught": 4})
	var full := DiaryPage.last_session(path, "", 100000 + 58 * 60)
	ok("last_session_newest", full.contains("58") and full.contains("New badges: 1") and full.contains("New species caught: 4"), full)
	ok("last_session_saved_after_its_entry", DiaryPage.last_session(path, "", 100000 + 65 * 60) == full)
	ok("last_session_a_short_visit_later", DiaryPage.last_session(path, "", 100000 + 100 * 60) == "")
	SessionDiary.append(path, {"t": 100000, "min": 58, "end": 110000, "new_badges": 1, "caught": 4}, true)
	ok("last_session_closed_after_a_long_pause", DiaryPage.last_session(path, "", 110000) == full and DiaryPage.last_session(path, "", 110000 + DiaryPage.LATER_S + 1) == "")
	ok("last_session_played_since", DiaryPage.last_session(path, "", 200000) == "")
	SessionDiary.append(path, {"t": 300000, "min": 12})
	ok("last_session_nothing_new", not DiaryPage.last_session(path, "", 300000).contains(":") and DiaryPage.last_session(path, "", 300000).contains("12"), DiaryPage.last_session(path, "", 300000))
	_put(path, "{\"entries\":[{\"t\":\"x\",\"min\":null,\"caught\":[]}]}".to_utf8_buffer())
	ok("last_session_damaged", DiaryPage.last_session(path, "", 9999999) == "")


# A slot's save replaced by another game's, by whatever way (a backup, a bundle, a .sav): each game shows its own sessions only
func _other_game() -> void:
	var path := ROOT.path_join("other/d.json")
	var sav := ROOT.path_join("other/g.sav")
	for f in [path, sav]:
		DirAccess.remove_absolute(f)
	var mine := save("bpee", {"party": [Builder.mon("TREECKO", 5)], "trainer": 0x1234ABCD})
	var theirs := save("bpee", {"badges": 2, "party": [Builder.mon("MUDKIP", 20)], "trainer": 0x99})
	for data: PackedByteArray in [mine, theirs]:
		_put(sav, data)
		var d := SessionDiary.new()
		d.begin(path, sav, "bpee")
		d.session.ticks -= (5 if data == mine else 8) * 60000
		d.end()
	var minutes := func(list: Array) -> Array: return list.map(func(e: Dictionary) -> int: return e.min)
	ok("both_games_are_kept", minutes.call(SessionDiary.read(path)) == [5, 8], str(SessionDiary.read(path)))
	ok("their_game_shows_theirs", minutes.call(SessionDiary.read_of(path, sav)) == [8])
	_put(sav, mine)
	ok("my_game_shows_mine", minutes.call(SessionDiary.read_of(path, sav)) == [5])
	ok("last_session_of_another_game", DiaryPage.last_session(path, sav, int(Time.get_unix_time_from_system())).contains("5"))
	_put(sav, PackedByteArray([1, 2, 3]))
	ok("a_save_that_does_not_say_shows_all", SessionDiary.read_of(path, sav).size() == 2)
	# a new game started inside the game and saved over the old one: nothing is compared with the old one
	_put(sav, theirs)
	var over := SessionDiary.new()
	over.begin(path, sav, "bpee")
	over.session.ticks -= 12 * 60000
	_put(sav, mine)
	over.end()
	var e: Dictionary = SessionDiary.read(path)[-1]
	ok("a_new_game_saved_over_counts_from_nothing", e.min == 12 and e.new_badges == 0 and e.lv0 == 0 and e.lv1 == 5, str(e))
	ok("no_save_shows_all", SessionDiary.read_of(path, sav + ".none").size() == 3)


func _slots() -> void:
	var lib := RomLibrary.new()
	var root := ROOT.path_join("slots_%d" % Time.get_ticks_usec())
	lib.saves_dir = root.path_join("saves")
	lib.checkpoints_dir = root.path_join("checkpoints")
	lib.backups_dir = root.path_join("save_backups")
	var store := SlotStore.new(lib)
	var cfg := ConfigFile.new()
	var game := save("bpee", {"party": [Builder.mon("TREECKO", 5)]})
	_put(lib.save_path(SHA, 1), game)
	store.create(SHA, SlotStore.KIND_TOGETHER, 1, {}, {}, cfg)
	SessionDiary.append(lib.diary_path(SHA, 1), {"t": 11, "min": 1})
	_put(lib.diary_path(SHA, 3), "{\"entries\":[{\"t\":99}]}".to_utf8_buffer()) # left over in an empty place
	var why := SlotCopy.apply(store, lib, SHA, {"from": 1, "to": 3}, cfg)
	ok("copy", why == "" and _times(lib, 3) == [11] and _times(lib, 1) == [11], why + str(_times(lib, 3)))
	why = store.delete(SHA, 1, cfg)
	var trash: Array = lib.list_deleted(SHA, 1)
	ok("delete", why == "" and not FileAccess.file_exists(lib.diary_path(SHA, 1)) and trash.size() == 1 and _times(lib, 3) == [11], why + str(trash))
	_put(lib.save_path(SHA, 1), game)
	store.create(SHA, SlotStore.KIND_TOGETHER, 1, {}, {}, cfg)
	SessionDiary.append(lib.diary_path(SHA, 1), {"t": 22, "min": 1})
	why = store.restore_deleted(SHA, 1, trash[0] if not trash.is_empty() else "", "", cfg)
	ok("restore_deleted", why == "" and _times(lib, 1) == [11], why + str(_times(lib, 1)))


# The diary as a picture (diary_card.gd): what it says
func _card_facts() -> void:
	var blank := DiaryCard.facts([_told({"t": 0, "min": 0})])
	ok("card_unknown_is_nothing", blank.first == 0 and blank.minutes == 0 and blank.badges == 0 and blank.level == 0 and blank.team.is_empty() and blank.names.is_empty(), str(blank))
	var bare := DiaryCard.build([_told({"t": 0, "min": 0})], "Game")
	ok("card_no_line_for_the_unknown", bare.find_child("card_dates", true, false) == null and bare.find_child("card_partner", true, false) == null
		and bare.find_child("card_team", true, false) == null and bare.find_child("card_tile_1", true, false) == null)
	bare.free()
	var two := [_told({"t": 100000, "min": 20, "together": true, "with": "Ana", "badges": 1, "caught": 2, "lv1": 30, "team": [{"name": "A", "level": 12, "egg": false}]}),
		_told({"t": 900000, "min": 45, "with": "Bea", "caught": 1})]
	var f := DiaryCard.facts(two)
	ok("card_totals", f.sessions == 2 and f.minutes == 65 and f.together == 20 and Array(f.names) == ["Ana"] and f.badges == 1 and f.caught == 3 and f.level == 30
		and f.team.size() == 1 and f.first == 100000 and f.last == 900000, str(f))


# An entry as SessionDiary.read gives it
func _told(some: Dictionary) -> Dictionary:
	var e := {"t": 1790000000, "min": 1, "together": false, "with": "", "badges": 0, "new_badges": 0, "team": [], "end": 0, "id": ""}
	e.merge(some, true)
	return e


# The fullest card there is, in every language: every control stays inside the picture, and no two blocks overlap
func _card_layout() -> void:
	var team := []
	for i in 6:
		team.append({"name": "WWWWWWWWWW" if i < 5 else "W".repeat(200), "level": 100, "egg": i == 4})
	var entries := []
	for i in SessionDiary.MAX:
		entries.append(_told({"t": 1600000000 + i * 90000, "min": 599, "together": true, "with": "Maximiliano %d %s" % [i, "W".repeat(60)],
			"badges": 8, "caught": 9, "lv1": 100, "team": team}))
	for code: String in Lang.CODES:
		Lang.set_code(code)
		var card := DiaryCard.build(entries, "Pokémon Emerald: la aventura muy larga de los dos " + "W".repeat(200))
		root.add_child(card)
		await process_frame
		await process_frame
		var outside := PackedStringArray()
		for c: Control in card.find_children("*", "Control", true, false):
			if not Rect2(Vector2.ZERO, Vector2(DiaryCard.SIZE)).grow(0.5).encloses(c.get_global_rect()):
				outside.append("%s %s" % [c.name, c.get_global_rect()])
		var column: Control = card.get_child(0)
		ok("card_keeps_its_margin_" + code, column.get_combined_minimum_size().y <= DiaryCard.SIZE.y - DiaryCard.MARGIN * 2.0, str(column.get_combined_minimum_size()))
		ok("card_inside_" + code, card.size == Vector2(DiaryCard.SIZE) and outside.is_empty(), str(outside))
		var words := "\n".join(card.find_children("*", "Label", true, false).map(func(l): return l.text))
		ok("card_words_" + code, words.contains(str(SessionDiary.MAX)) and words.contains("Maximiliano 0") and words.contains(Lang.t("Egg"))
			and words.contains(Lang.t("Time together")) and words.contains(Lang.t("Lv. %d") % 100), words)
		card.free()
	Lang.set_code("en")


# Without a renderer it says so; with an image it writes a PNG of that size, and a folder it cannot write is not announced as saved
func _card_saved() -> void:
	var got: Dictionary = DiaryCard.keep(await DiaryCard.draw(root, [_told({})], "Game"), false, ROOT.path_join("pictures"))
	ok("card_no_renderer", got.get("error", "") == "no_picture" or got.get("saved", "") == "folder", str(got))
	var img := Image.create_empty(DiaryCard.SIZE.x, DiaryCard.SIZE.y, false, Image.FORMAT_RGB8)
	got = DiaryCard.keep(img, false, ROOT.path_join("pictures"))
	var back := Image.load_from_file(ProjectSettings.globalize_path(got.get("path", ""))) if got.get("saved", "") == "folder" else null
	ok("card_written", back != null and back.get_size() == DiaryCard.SIZE and DiaryCard.said(got).contains("pictures"), str(got))
	_put(ROOT.path_join("a_file"), PackedByteArray([1]))
	got = DiaryCard.keep(img, false, ROOT.path_join("a_file/no"))
	ok("card_not_written", got.get("error", "") == "cannot_write" and DiaryCard.said(got).begins_with("The picture was not saved"), str(got))
