# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/ui/ui_base.gd"
# Settings > My game > Game language (game_language.gd), headless on a scratch library with invented images and saves (no ROM, no
# emulation): who gets the row, the copy into a free save file, everything that must change nothing, and the screens.
# Run: node --test portal/game-language.test.mjs

const GameLanguage := preload("res://game_language.gd")
const SlotStore := preload("res://slot_store.gd")
const SaveBuilder := preload("res://tests/check_save_peek.gd")
const ROMS := "user://check_game_language_roms"

var en := "a".repeat(40)     # Emerald, English
var es := "b".repeat(40)     # Emerald, Spanish: the proven pair
var de := "c".repeat(40)     # Emerald, German, a revision no pair was proved with
var ja := "d".repeat(40)     # Emerald, Japanese: never offered
var fr_red := "e".repeat(40) # FireRed, English: another game
var other := "f".repeat(40)  # a changed copy (modified game): its hash is in no list


func _initialize() -> void:
	BetaScope.active = false
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_game_language: set COOP_PORTAL_CFG to a scratch file (portal/game-language.test.mjs does)")
		quit(2)
		return
	OS.set_environment("COOP_PORTAL_ROMS", ROMS)
	wipe(ROMS)
	GameLanguage.records = [{"code": "BPEE", "revision": 0, "sha1": en}, {"code": "BPES", "revision": 0, "sha1": es},
		{"code": "BPED", "revision": 1, "sha1": de}, {"code": "BPEJ", "revision": 0, "sha1": ja}, {"code": "BPRE", "revision": 0, "sha1": fr_red}]
	real_list()
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	Tutorial.mark_seen(main.cfg)
	var lib: RomLibrary = main.library
	wipe(lib.saves_dir)
	who(lib)
	copies(lib)
	refusals(lib)
	await the_screens(main)
	wipe(lib.saves_dir)
	wipe(ROMS)
	print("UI done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func real_list() -> void:
	var kept: Array = GameLanguage.records
	GameLanguage.records = RomLibrary.SUPPORTED
	ok("original_every_supported_dump", RomLibrary.SUPPORTED.all(func(r: Dictionary) -> bool: return not GameLanguage.original(r.sha1).is_empty()))
	ok("original_no_hack", RomHacks.HACKS.all(func(h: Dictionary) -> bool: return GameLanguage.original(h.sha1).is_empty()))
	var by := func(code: String, rev: int) -> Dictionary:
		return RomLibrary.SUPPORTED.filter(func(r: Dictionary) -> bool: return r.code == code and r.revision == rev)[0]
	ok("proven_emerald_and_firered", GameLanguage.proven(by.call("BPEE", 0), by.call("BPES", 0)) and GameLanguage.proven(by.call("BPRS", 0), by.call("BPRE", 0)))
	ok("untested_others", not GameLanguage.proven(by.call("BPEF", 0), by.call("BPED", 0)) and not GameLanguage.proven(by.call("BPRE", 1), by.call("BPRS", 0))
		and not GameLanguage.proven(by.call("BPGE", 0), by.call("BPGS", 0)))
	GameLanguage.records = kept


func add_rom(lib: RomLibrary, sha1: String, code: String) -> void:
	var data := PackedByteArray()
	data.resize(0x200)
	for i in code.length():
		data[0xAC + i] = code.unicode_at(i)
	DirAccess.make_dir_recursive_absolute(lib.dir)
	write(lib.rom_path(sha1), data)


func write(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


func good_save() -> PackedByteArray:
	return SaveBuilder.save("bpee", [{"counter": 1, "badges": 2, "minutes": 75, "party": [SaveBuilder.mon("MUDKIP", 12)]}])


# every file of the saves folder whose name starts with `prefix`, with its content
func files(lib: RomLibrary, prefix := "") -> Dictionary:
	var out := {}
	if DirAccess.dir_exists_absolute(lib.saves_dir):
		for name in DirAccess.get_files_at(lib.saves_dir):
			if name.begins_with(prefix):
				out[name] = FileAccess.get_file_as_bytes(lib.saves_dir.path_join(name)).hex_encode().md5_text()
	return out


func who(lib: RomLibrary) -> void:
	add_rom(lib, en, "BPEE")
	ok("one_copy_no_target", GameLanguage.options(lib, en).targets.is_empty())
	add_rom(lib, fr_red, "BPRE")
	add_rom(lib, ja, "BPEJ")
	add_rom(lib, other, "BPES")
	ok("other_games_japanese_and_modified_are_no_target", GameLanguage.options(lib, en).targets.is_empty())
	ok("japanese_and_modified_get_nothing", GameLanguage.options(lib, ja).is_empty() and GameLanguage.options(lib, other).is_empty())
	add_rom(lib, es, "BPES")
	add_rom(lib, de, "BPED")
	var t: Array = GameLanguage.options(lib, en).targets
	ok("one_target_per_language", t.map(func(x: Dictionary) -> String: return x.sha1) == [es, de], str(t))
	ok("proven_and_untested", t[0].proven and not t[1].proven, str(t))


func copies(lib: RomLibrary) -> void:
	var store := SlotStore.new(lib)
	store.create(en, SlotStore.KIND_ALONE, 2, {}, {"name": "My run"})
	write(lib.save_path(en, 2), good_save())
	write(lib.diary_path(en, 2), "{}".to_utf8_buffer())
	write(lib.save_path(es, 2), good_save()) # the other copy already plays in that number
	var theirs := FileAccess.get_file_as_bytes(lib.save_path(es, 2))
	var before := files(lib, en)
	var r := GameLanguage.apply(lib, en, 2, es)
	ok("copy_done_in_a_free_slot", r.get("ok", false) and r.get("slot", 0) != 2 and r.get("slot", 0) != 0, str(r))
	ok("copy_is_the_save", FileAccess.get_file_as_bytes(lib.save_path(es, int(r.get("slot", 0)))) == good_save())
	ok("copy_leaves_the_first_alone", files(lib, en) == before, str(files(lib, en)))
	ok("copy_leaves_their_save", FileAccess.get_file_as_bytes(lib.save_path(es, 2)) == theirs)
	var rec: Dictionary = store.get_slot(es, int(r.get("slot", 0)))
	ok("copy_brings_the_record", rec.get("name", "") == "My run" and rec.get("kind", "") == SlotStore.KIND_ALONE and rec.get("slot", 0) == r.get("slot", -1), str(rec))
	ok("copy_is_the_one_played_last", int(rec.get("played", 0)) > 0)
	ok("copy_brings_the_diary", FileAccess.file_exists(lib.diary_path(es, int(r.get("slot", 0)))))


func refusals(lib: RomLibrary) -> void:
	var before := files(lib)
	ok("no_save", GameLanguage.apply(lib, en, 3, es).get("error", "") == "nothing")
	ok("not_a_target", GameLanguage.apply(lib, en, 2, ja).get("error", "") == "bad_request" and GameLanguage.apply(lib, en, 2, fr_red).get("error", "") == "bad_request")
	ok("nothing_changed_without_save", files(lib) == before)
	var blank := PackedByteArray()
	blank.resize(0x20000)
	blank.fill(0xFF)
	var broken := good_save()
	broken[0x10] = 9 # the checksum no longer matches: no complete copy
	for c in [["blank_save", blank, "nothing"], ["short_save", good_save().slice(0, 5000), "unreadable"], ["damaged_save", broken, "unreadable"]]:
		write(lib.save_path(en, 3), c[1])
		before = files(lib)
		var why: String = GameLanguage.apply(lib, en, 3, es).get("error", "")
		ok(c[0], why == c[2], why)
		var after := files(lib)
		after.erase(en + ".slots.json") # reading a slot with a file adopts it, as the slot list does
		before.erase(en + ".slots.json")
		ok(c[0] + "_changes_nothing", after == before, str(after.keys()))
	DirAccess.remove_absolute(lib.save_path(en, 3))
	for n in range(1, RomLibrary.MAX_SLOTS + 1):
		if not FileAccess.file_exists(lib.save_path(es, n)):
			write(lib.save_path(es, n), blank)
	SlotStore.new(lib).load_store(es) # adopts them
	before = files(lib)
	var full := GameLanguage.apply(lib, en, 2, es)
	ok("full_slots", full.get("error", "") == "full", str(full))
	ok("full_slots_change_nothing", files(lib) == before)


func settings_of(main: Node) -> Node:
	for c in main.get_children():
		if c is SettingsScreen and not c.is_queued_for_deletion():
			return c
	return null


func dialog(name: String) -> Control:
	for d in ChoiceDialog.pending():
		if d.name == name and not d.is_queued_for_deletion():
			return d
	return null


func texts(n: Node) -> String:
	if n == null:
		return ""
	return "\n".join(n.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text))


func open(main: Node, sha1: String) -> Node:
	clear_dialogs()
	var old := settings_of(main)
	if old != null:
		old.closed.emit()
		await process_frame
	main._select_rom(sha1)
	main._open_settings("My game")
	await process_frame
	return settings_of(main)


func button(n: Node, name: String) -> Button:
	return n.find_child(name, true, false) if n != null else null


func press(n: Node, name: String) -> void:
	var b := button(n, name)
	if b != null:
		b.pressed.emit()
	await process_frame
	await process_frame


func the_screens(main: Node) -> void:
	var lib: RomLibrary = main.library
	wipe(lib.saves_dir)
	var to_es := "language_%s" % es.left(8)
	var to_de := "language_%s" % de.left(8)
	for sha1 in [ja, other]:
		var s: Node = await open(main, sha1)
		ok("no_row_%s" % sha1.left(1), s != null and s.find_child("game_language", true, false) == null and s.find_child("game_language_one", true, false) == null)
	var red: Node = await open(main, fr_red)
	ok("one_language_one_quiet_line", red.find_child("game_language", true, false) == null and red.find_child("game_language_one", true, false) != null)

	var scr: Node = await open(main, en)
	var card: Node = scr.find_child("game_language", true, false)
	ok("row_with_two_languages", card != null and button(card, to_es) != null and not button(card, to_es).disabled)
	await press(scr, to_es)
	ok("no_save_says_so", "no saved game" in texts(dialog("language_problem")), texts(dialog("language_problem")))

	main.core = SaveCore.new()
	scr = await open(main, en)
	ok("disabled_while_a_game_runs", button(scr, to_es) != null and button(scr, to_es).disabled and scr.find_child("game_language_busy", true, false) != null)
	main.core = null

	write(lib.save_path(en, 2), good_save())
	scr = await open(main, en)
	await press(scr, to_de)
	ok("untested_pair_says_so", "has not been tested" in texts(dialog("language_confirm")), texts(dialog("language_confirm")))
	clear_dialogs()
	await process_frame
	await press(scr, to_es)
	var said := texts(dialog("language_confirm"))
	ok("proven_pair_has_no_caution", "Deutsch" not in said and "original stays" in said and "has not been tested" not in said, said)
	await press(dialog("language_confirm"), "language_no")
	ok("cancel_changes_nothing", files(lib, es).is_empty() and main.selected_rom == en)

	write(lib.save_path(en, 4), good_save())
	scr = await open(main, en)
	await press(scr, to_es)
	ok("two_saves_ask_which", button(dialog("language_which"), "language_slot_2") != null and button(dialog("language_which"), "language_slot_4") != null)
	await press(dialog("language_which"), "language_slot_4")
	var sav := FileAccess.get_file_as_bytes(lib.save_path(en, 4))
	await press(dialog("language_confirm"), "language_yes")
	ok("switched", main.selected_rom == es and settings_of(main) == null and dialog("language_switched") != null, main.selected_rom)
	ok("switched_save_there", files(lib, es).keys().any(func(n: String) -> bool: return n.ends_with(".sav")))
	ok("switched_original_identical", FileAccess.get_file_as_bytes(lib.save_path(en, 4)) == sav)
	clear_dialogs()
