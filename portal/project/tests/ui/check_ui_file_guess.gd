# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "file guess" (run by `node portal/check.mjs ui`, no ROM): a file that is not a game the app plays is told
# apart (compressed, patch, saved game, another language, another game), and the notice says so.
extends "res://tests/ui/ui_base.gd"

const Guess := preload("res://file_guess.gd")


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	kinds()
	await notice()
	finish_run()


func cartridge(code: String) -> PackedByteArray:
	var d := PackedByteArray()
	d.resize(0x200)
	for i in 4:
		d[0xAC + i] = code.unicode_at(i)
	d[0xB2] = 0x96
	return d


func kinds() -> void:
	var save := PackedByteArray()
	save.resize(131072)
	save.encode_u32(0xFF8, 0x08012025)
	ok("zip", Guess.kind(PackedByteArray([0x50, 0x4B, 3, 4, 0, 0])) == "archive")
	ok("7z", Guess.kind(PackedByteArray([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])) == "archive")
	ok("rar", Guess.kind("Rar!....".to_ascii_buffer()) == "archive")
	for p in ["PATCH", "UPS1", "BPS1"]:
		ok("patch_%s" % p, Guess.kind((p + "....").to_ascii_buffer()) == "patch")
	ok("save", Guess.kind(save) == "save")
	ok("language", Guess.kind(cartridge("BPGJ")) == "language")
	ok("other_game", Guess.kind(cartridge("AXVE")) == "other_game")
	ok("nothing_known", Guess.kind("hello there".to_ascii_buffer()) == "" and Guess.kind(PackedByteArray()) == "")
	ok("no_file", Guess.of_file("user://not_here.gba") == "")
	for k in ["archive", "patch", "save", "language", "other_game"]:
		ok("sentence_%s" % k, Guess.sentence(k) != "")


func says(text: String) -> bool:
	for d in open_dialogs():
		for l in d.find_children("*", "Label", true, false):
			if (l as Label).text == text:
				return true
	return false


func notice() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	clear_dialogs()
	for t in [["user://guess.gba", PackedByteArray([0x50, 0x4B, 3, 4, 0, 0]), Guess.sentence("archive")],
			["user://guess2.gba", "hello there".to_ascii_buffer(), "It needs Pokémon Emerald, FireRed or LeafGreen, from your own cartridge."]]:
		var f := FileAccess.open(t[0], FileAccess.WRITE)
		f.store_buffer(t[1])
		f.close()
		main.roms_ctl._picked_rom(t[0])
		await process_frame
		ok("notice_%s" % t[0].get_file(), says(t[2]), str(open_dialogs().size()))
		clear_dialogs()
		await process_frame
		DirAccess.remove_absolute(ProjectSettings.globalize_path(t[0]))
	main.queue_free()
	await process_frame
