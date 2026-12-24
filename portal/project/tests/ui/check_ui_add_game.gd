# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "add a game" (run by `node portal/check.mjs ui`): a game in a zip, a dump with its padding cut off or
# added, and the sentence for a file that still cannot be taken. The dumps here are made up at run time; with COOP_ROM set the same
# cases also run on that real dump.
extends "res://tests/ui/ui_base.gd"

const Guess := preload("res://file_guess.gd")
const Library := preload("res://rom_library.gd")
const DIR := "user://addgame"

var records: Array = []
var game: PackedByteArray # a made-up 16 MB "dump" whose end is 0xFF padding
var main: Node


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	DirAccess.make_dir_recursive_absolute(DIR)
	make_game()
	lengths()
	two_copies()
	versions()
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	clear_dialogs()
	main.library.validator = check_made
	main.library.set("repair_list", records)
	await zips()
	await refusals()
	await patches()
	main.queue_free()
	await process_frame
	real()
	wipe(DIR)
	finish_run()


func wipe(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		wipe(dir.path_join(d))
	DirAccess.remove_absolute(dir)


func make_game() -> void:
	game = PackedByteArray()
	game.resize(Library.SIZE)
	game.fill(0xFF)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in range(0, 4 * 1048576, 4): # something that does not pack to nothing
		game.encode_u32(i, rng.randi())
	for i in 4:
		game[0xAC + i] = "BPEE".unicode_at(i)
	game[0xB2] = 0x96
	game[0xBC] = 0
	records = [{"code": "BPEE", "revision": 0, "sha1": Library.sha1_of(game), "name": "Made-up game"}]


func check_made(data: PackedByteArray) -> String:
	return "" if not Library.match_record(data, records).is_empty() else "not this one"


func write(path: String, data: PackedByteArray) -> String:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()
	return path


func library(name: String, list: Array) -> RefCounted:
	var lib := Library.new()
	wipe(DIR.path_join(name))
	lib.dir = DIR.path_join(name)
	lib.validator = func(d): return "" if not Library.match_record(d, list).is_empty() else "no"
	lib.set("repair_list", list)
	return lib


func filled(size: int, byte: int) -> PackedByteArray:
	var d := PackedByteArray()
	d.resize(size)
	d.fill(byte)
	return d


func joined(a: PackedByteArray, b: PackedByteArray) -> PackedByteArray:
	var d := a.duplicate()
	d.append_array(b)
	return d


# The lengths the same game comes in; each is taken, stored whole, and the picked file stays as it was
func variants(whole: PackedByteArray) -> Dictionary:
	var cut := whole.size()
	while whole[cut - 1] == whole[whole.size() - 1]:
		cut -= 1
	return {"trimmed": whole.slice(0, cut), "padded_ff": joined(whole, filled(1048576, 0xFF)),
		"padded_00": joined(whole, filled(Library.SIZE, 0)), "copier_header": joined(filled(512, 0), whole)}


func takes(lib: RefCounted, label: String, data: PackedByteArray, sha1: String) -> void:
	var path := write(DIR.path_join("picked.gba"), data)
	var r: Dictionary = lib.import_file(path)
	ok("%s_taken" % label, r.get("sha1", "") == sha1, str(r.get("error", "")))
	ok("%s_stored_whole" % label, FileAccess.get_file_as_bytes(lib.rom_path(sha1)).size() == Library.SIZE and Library.sha1_of(FileAccess.get_file_as_bytes(lib.rom_path(sha1))) == sha1)
	ok("%s_file_untouched" % label, FileAccess.get_file_as_bytes(path) == data)


func refuses(lib: RefCounted, label: String, data: PackedByteArray) -> void:
	var path := write(DIR.path_join("picked.gba"), data)
	var r: Dictionary = lib.import_file(path)
	ok(label, r.get("reason", "") == "unsupported" and lib.list().is_empty())


func lengths() -> void:
	var v := variants(game)
	for k in v:
		takes(library(k, records), k, v[k], records[0].sha1)
	var lib := library("refused", records)
	var changed := game.duplicate()
	changed[0x1000] = changed[0x1000] ^ 1
	refuses(lib, "changed_and_trimmed_refused", changed.slice(0, 5 * 1048576))
	refuses(lib, "cut_into_the_game_refused", game.slice(0, 1048576))
	refuses(lib, "extra_that_is_not_padding_refused", joined(game, "more".to_ascii_buffer()))


# One player with the clean file and one with the trimmed one send the same identity and hold the same bytes
func two_copies() -> void:
	var a := library("clean", records)
	var b := library("trim", records)
	var first: Dictionary = a.import_file(write(DIR.path_join("a.gba"), game))
	var second: Dictionary = b.import_file(write(DIR.path_join("b.gba"), variants(game).trimmed))
	ok("same_identity", first.get("sha1", "a") == second.get("sha1", "b"))
	ok("same_bytes", FileAccess.get_file_as_bytes(a.rom_path(records[0].sha1)) == FileAccess.get_file_as_bytes(b.rom_path(records[0].sha1)))


func cartridge(code: String, revision := 0) -> PackedByteArray:
	var d := filled(0x200, 0)
	for i in 4:
		d[0xAC + i] = code.unicode_at(i)
	d[0xB2] = 0x96
	d[0xBC] = revision
	return d


func versions() -> void:
	for t in [["japanese", cartridge("BPGJ"), "It is Pokémon LeafGreen in Japanese"],
			["revision", cartridge("BPEE", 3), "It is Pokémon Emerald, but a revision this app does not play (revision 3)."],
			["changed", cartridge("BPRE"), "It says it is Pokémon FireRed, but it matches no copy"]]:
		var path := write(DIR.path_join("v.gba"), t[1])
		var script: Object = Guess # by name: the older file has no why()
		var said: String = script.call("why", path) if script.get_script_method_list().any(func(m): return m.name == "why") else Guess.sentence(Guess.of_file(path))
		ok("says_%s" % t[0], said.begins_with(t[2]), said)


# ---- zips -------------------------------------------------------------------------------------


func zip(name: String, files: Array) -> String:
	var path := DIR.path_join(name)
	var z := ZIPPacker.new()
	z.open(path)
	for f in files:
		z.start_file(f[0])
		z.write_file(f[1])
		z.close_file()
	z.close()
	return path


# The zip with a field of its first entry's table-of-contents row overwritten
func patched_zip(source: String, name: String, field: int, value: int, width := 4) -> String:
	var d := FileAccess.get_file_as_bytes(source)
	for i in range(d.size() - 46, -1, -1):
		if d.decode_u32(i) == 0x02014B50:
			if width == 2:
				d.encode_u16(i + field, value)
			else:
				d.encode_u32(i + field, value)
			break
	return write(DIR.path_join(name), d)


func says(text: String) -> bool:
	for d in open_dialogs():
		for l in d.find_children("*", "Label", true, false):
			if (l as Label).text.contains(text):
				return true
	return false


func wait_unzip() -> void:
	for i in 600:
		await process_frame
		if not open_dialogs().any(func(d): return d.name == "zip_opening"):
			break
	await process_frame


func has_game() -> bool:
	return FileAccess.file_exists(main.library.rom_path(records[0].sha1))


func pick(path: String) -> void:
	main.library.delete(records[0].sha1)
	clear_dialogs()
	await process_frame
	main.roms_ctl._picked_rom(path)
	await wait_unzip()


func no_leftovers() -> bool:
	return not Array(DirAccess.get_directories_at("user://")).any(func(d): return d.begins_with("unzip"))


func zips() -> void:
	var one := zip("one.zip", [["readme.txt", "hi".to_ascii_buffer()], ["Some Game.gba", game]])
	main.library.delete(records[0].sha1)
	clear_dialogs()
	var frames := Engine.get_process_frames()
	var from := Time.get_ticks_msec()
	main.roms_ctl._picked_rom(one)
	var held := Time.get_ticks_msec() - from
	await wait_unzip()
	ok("zip_one_game", has_game() and main.selected_rom == records[0].sha1, str(open_dialogs().size()))
	ok("zip_does_not_hold_the_screen", held < 250 and Engine.get_process_frames() > frames + 1, "%d ms" % held)
	ok("zip_leaves_nothing", no_leftovers())
	await pick(zip("trim.zip", [["folder/x.gba", variants(game).trimmed]]))
	ok("zip_with_trimmed_game", has_game())
	await pick(zip("evil.zip", [["../../evil.gba", game]]))
	ok("zip_name_is_never_a_path", has_game() and not FileAccess.file_exists("user://evil.gba") and not FileAccess.file_exists("user://../evil.gba"))

	await pick(zip("two.zip", [["first.gba", cartridge("BPGJ")], ["second.gba", game]]))
	ok("zip_several_listed", says("This zip file holds several games. Which one?"))
	for d in open_dialogs():
		var b := d.find_child("entry_1", true, false) as Button
		if b != null:
			ok("zip_entry_named", b.text == "second.gba", b.text)
			b.pressed.emit()
	await wait_unzip()
	ok("zip_several_chosen_is_added", has_game())

	# cancelled: nothing is added, and a new pick of the same zip is not disturbed by the old one finishing late
	main.library.delete(records[0].sha1)
	clear_dialogs()
	await process_frame
	main.roms_ctl._picked_rom(one)
	for d in open_dialogs():
		var c := d.find_child("cancel", true, false) as Button
		if d.name == "zip_opening" and c != null:
			c.pressed.emit()
	main.roms_ctl._picked_rom(one)
	await wait_unzip()
	for i in 30:
		await process_frame
	ok("zip_cancel_then_again", has_game() and no_leftovers() and not says("could not be read"), str(open_dialogs().map(func(d): return d.title_text)))


func refusals() -> void:
	var good := zip("good.zip", [["g.gba", game]])
	var bytes := FileAccess.get_file_as_bytes(good)
	var flipped := bytes.duplicate()
	flipped[200000] = flipped[200000] ^ 0xFF
	for t in [["empty", zip("empty.zip", []), "This zip file is empty."],
			["nothing", zip("none.zip", [["a.txt", "a".to_ascii_buffer()], ["b.png", "b".to_ascii_buffer()]]), "There is no game in this zip file. It holds: a.txt, b.png"],
			["only_patch", zip("patch.zip", [["h.ips", "PATCHEOF".to_ascii_buffer()]]), "It is a ROM hack patch, not a game."],
			["only_save", zip("save.zip", [["h.sav", "x".to_ascii_buffer()]]), "It is a saved game, not the game itself."],
			["nested", zip("nested.zip", [["h.7z", "x".to_ascii_buffer()]]), "This zip file holds another compressed file."],
			["locked", patched_zip(good, "locked.zip", 8, 1, 2), "protected by a password"],
			["too_large", patched_zip(good, "large.zip", 24, 100 * 1048576), "too large to be a GBA game"],
			["method", patched_zip(good, "method.zip", 10, 14, 2), "packed in a way the app cannot open"],
			["cut_short", write(DIR.path_join("short.zip"), bytes.slice(0, bytes.size() / 2)), "This zip file is damaged or incomplete."],
			["flipped", write(DIR.path_join("flip.zip"), flipped), "This zip file is damaged or incomplete."],
			["japanese_inside", zip("jp.zip", [["j.gba", joined(cartridge("BPGJ"), filled(1048576, 0))]]), "It is Pokémon LeafGreen in Japanese"]]:
		await pick(t[1])
		ok("zip_%s" % t[0], says(t[2]) and not has_game() and no_leftovers(), str(open_dialogs().map(func(d): return d.title_text)))


func patches() -> void:
	clear_dialogs()
	await process_frame
	main.roms_ctl._picked_patch(zip("p0.zip", [["a.txt", "a".to_ascii_buffer()]]))
	await wait_unzip()
	ok("zip_patch_none", says("There is no patch in this zip file. It holds: a.txt"))
	clear_dialogs()
	await process_frame
	# unpacked and handed to the patch picker's usual path: with no game in the library it asks for the original first
	main.library.delete(records[0].sha1)
	main.roms_ctl._picked_patch(zip("p1.zip", [["hack.ips", "PATCHEOF".to_ascii_buffer()]]))
	await wait_unzip()
	ok("zip_patch_taken_out", not says("That file is not a ROM hack patch") and not open_dialogs().is_empty(), str(open_dialogs().map(func(d): return d.title_text)))
	clear_dialogs()


# The same lengths on the player's own dump, when this machine has one: nothing of it stays behind
func real() -> void:
	var path := OS.get_environment("COOP_ROM")
	if path == "" or not FileAccess.file_exists(path):
		print("SKIP add_game_real: no COOP_ROM dump")
		return
	var data := FileAccess.get_file_as_bytes(path)
	var sha1 := Library.sha1_of(data)
	if not Library.SUPPORTED.any(func(r): return r.sha1 == sha1):
		print("SKIP add_game_real: COOP_ROM is not a supported dump")
		return
	var v := variants(data)
	for k in v:
		var lib := Library.new()
		wipe(DIR.path_join("real"))
		lib.dir = DIR.path_join("real")
		takes(lib, "real_%s" % k, v[k], sha1)
