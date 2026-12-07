# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const BetaScope := preload("res://beta_scope.gd")
const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")
const MyGames := preload("res://my_games.gd")

const ROOT := "user://f1_my_games_check"
const SHA_A := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
const SHA_B := "964f951a0fdaf209e4ea1344883ef0d557bb3a80"
const PAIR := "0a1b2c3d"

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("F1 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	BetaScope.active = false
	_wipe(ROOT)
	var lib := RomLibrary.new()
	lib.dir = ROOT.path_join("roms")
	lib.saves_dir = ROOT.path_join("saves")
	lib.checkpoints_dir = ROOT.path_join("cps")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	var st := SlotStore.new(lib)
	var games := [{"sha1": SHA_A, "name": "Emerald"}, {"sha1": SHA_B, "name": "Radical Red"}]

	# A: slot 1 together (played 1000), slot 3 alone (played 3000), slot 4 together never started (no game). B: slot 2 alone (played 2000)
	ok("create_a1", st.create(SHA_A, "together", 1, {}, {"name": "Emerald"}).get("slot", 0) == 1)
	ok("create_a3", st.create(SHA_A, "alone", 3).get("slot", 0) == 3)
	ok("create_a4", st.create(SHA_A, "together", 4).get("slot", 0) == 4)
	ok("create_b2", st.create(SHA_B, "alone", 2).get("slot", 0) == 2)
	for pair: Array in [[SHA_A, 1], [SHA_A, 3], [SHA_B, 2]]:
		_put(lib.checkpoints_path(pair[0], pair[1]).path_join("cp1.bin"), "x")
	_put(lib.checkpoints_path(SHA_A, 1).path_join("index.json"), JSON.stringify({"pairs": {PAIR: {"name": "x"}}}))
	st.update(SHA_A, 1, {"played": 1000})
	st.update(SHA_A, 3, {"played": 3000})
	st.update(SHA_B, 2, {"played": 2000})
	var friends := [{"name": "Nobody", "pair": "ffffffff"}, {"name": "Ana", "pair": PAIR}]

	var list := MyGames.collect(st, games, null, friends)
	ok("order_count", list.size() == 3, str(list.size()))
	ok("order_newest_first", list.map(func(e): return "%s:%d" % [e.sha1.left(4), e.slot]) == ["f3ae:3", "964f:2", "f3ae:1"], str(list.map(func(e): return e.last)))
	ok("order_skips_unstarted", not list.any(func(e): return e.slot == 4))

	# fields
	var a1: Dictionary = list[2]
	ok("fields_game", a1.game == "Emerald" and a1.kind == "together")
	ok("fields_partner_from_pair", a1.partner == "Ana" and a1.partner_index == 1, str(a1))
	ok("fields_last", a1.last == 1000 and list[0].last == 3000)
	ok("fields_alone_has_no_partner", list[0].partner == "" and list[0].partner_index == -1 and MyGames.kind_text(list[0]) == "Alone")
	ok("fields_kind_text", MyGames.kind_text(a1) == "Together with Ana")
	var lone := a1.duplicate()
	lone.partner = ""
	ok("fields_kind_text_no_partner", MyGames.kind_text(lone) == "Together")

	# auto name: a slot made with the game's name keeps it; the card shows it
	ok("auto_name_stored", st.get_slot(SHA_A, 1).get("name", "") == "Emerald")
	ok("auto_name_title", a1.title == "Emerald")

	# fallback for a slot with no name
	ok("fallback_no_name", list[0].name == "" and list[0].title == "Emerald · Save file 3", str(list[0].title))
	ok("fallback_other_game", list[1].title == "Radical Red · Save file 2", str(list[1].title))
	ok("fallback_static", SlotStore.display_name("", "Emerald", 5) == "Emerald · Save file 5" and SlotStore.display_name("  ", "Emerald", 5) == "Emerald · Save file 5")

	# rename: stored, trimmed, capped, refused when empty, kept across a reload (a new store over the same folders)
	ok("rename_ok", st.rename(SHA_A, 3, "  Our run  ") == "")
	ok("rename_trimmed", st.get_slot(SHA_A, 3).name == "Our run")
	ok("rename_empty_refused", st.rename(SHA_A, 3, "   ") == "empty_name" and st.rename(SHA_A, 3, "") == "empty_name")
	ok("rename_empty_keeps_old", st.get_slot(SHA_A, 3).name == "Our run")
	ok("rename_unknown_slot", st.rename(SHA_A, 5, "x") == "unknown_slot")
	ok("rename_capped", st.rename(SHA_A, 3, "x".repeat(100)) == "" and st.get_slot(SHA_A, 3).name.length() == SlotStore.NAME_MAX)
	ok("rename_control_chars", st.rename(SHA_A, 3, "A\nB\tC") == "" and st.get_slot(SHA_A, 3).name == "A B C")
	st.rename(SHA_A, 3, "Our run")
	var again := SlotStore.new(lib)
	ok("rename_persists", again.get_slot(SHA_A, 3).name == "Our run")
	var re := MyGames.collect(again, games, null, friends)
	ok("rename_on_card", re[0].title == "Our run" and re[0].slot == 3, str(re[0]))
	ok("rename_keeps_rules", again.get_slot(SHA_A, 3).kind == "alone" and again.get_slot(SHA_A, 3).played == 3000)
	ok("list_row_has_name", again.list(SHA_A)[2].name == "Our run")

	# a played slot moves to the top of the list
	st.update(SHA_B, 2, {"played": 9000})
	ok("order_follows_played", MyGames.collect(st, games, null, friends)[0].sha1 == SHA_B)

	# an old slot: a record with no name field at all, written by an older build
	var path := lib.saves_dir.path_join(SHA_A + ".slots.json")
	var j: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	for k in j.slots:
		j.slots[k].erase("name")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(j))
	f.close()
	var old := MyGames.collect(SlotStore.new(lib), games, null, friends)
	ok("old_slots_fallback", old.filter(func(e): return e.sha1 == SHA_A).all(func(e): return e.title == "Emerald · Save file %d" % e.slot))

	# a guest that joined and played, before the host's first joint save: a card with no file and no checkpoint; a never-played one is not listed
	st.create(SHA_B, "together", 5)
	st.update(SHA_B, 5, {"role": "guest", "partner": "Ana", "addr": "10.0.0.2:7777", "pair": PAIR})
	var none_yet := MyGames.collect(SlotStore.new(lib), games, null, friends).filter(func(e): return e.sha1 == SHA_B and e.slot == 5)
	ok("guest_never_played_not_listed", none_yet.is_empty())
	st.update(SHA_B, 5, {"played": 4000})
	var guest_card := MyGames.collect(SlotStore.new(lib), games, null, friends).filter(func(e): return e.sha1 == SHA_B and e.slot == 5)
	ok("guest_card_without_a_checkpoint", guest_card.size() == 1 and guest_card[0].kind == "together" and guest_card[0].partner == "Ana" and guest_card[0].last == 4000, str(guest_card))
	st.create(SHA_B, "together", 6)
	st.update(SHA_B, 6, {"role": "host", "played": 4100})
	ok("host_slot_without_a_game_still_not_listed", MyGames.collect(SlotStore.new(lib), games, null, friends).filter(func(e): return e.sha1 == SHA_B and e.slot == 6).is_empty())

	_wipe(ROOT)
	print("F1 done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func _put(path_: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path_.get_base_dir())
	var f := FileAccess.open(path_, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _wipe(path_: String) -> void:
	if not DirAccess.dir_exists_absolute(path_):
		return
	for d in DirAccess.get_directories_at(path_):
		_wipe(path_.path_join(d))
	for f in DirAccess.get_files_at(path_):
		DirAccess.remove_absolute(path_.path_join(f))
	DirAccess.remove_absolute(path_)
