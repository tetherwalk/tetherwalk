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
	names()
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
	ok("japanese", Guess.kind(cartridge("BPGJ")) == "japanese")
	ok("changed", Guess.kind(cartridge("BPGE")) == "changed")
	ok("language", Guess.kind(cartridge("BPGK")) == "language")
	ok("other_game", Guess.kind(cartridge("AXVE")) == "other_game")
	# cut right after the header's fixed byte: there is no revision byte to read
	ok("cut_short", Guess.kind(cartridge("BPEE").slice(0, 0xB4)) == "")
	ok("nothing_known", Guess.kind("hello there".to_ascii_buffer()) == "" and Guess.kind(PackedByteArray()) == "")
	ok("no_file", Guess.of_file("user://not_here.gba") == "")
	for k in ["archive", "patch", "save", "japanese", "revision", "changed", "language", "other_game"]:
		ok("sentence_%s" % k, Guess.sentence(k) != "")


# A game is named as it was sold in the player's language, never in English inside a sentence of another one
func names() -> void:
	const Lang := preload("res://lang.gd")
	const JoinGame := preload("res://join_game.gd")
	const RomHacks := preload("res://hack_library.gd")
	for t in [["es", "Pokémon Verde Hoja", "Pokémon Rojo Fuego"], ["de", "Pokémon Blattgrün", "Pokémon Feuerrot"], ["en", "Pokémon LeafGreen", "Pokémon FireRed"]]:
		Lang.set_code(t[0])
		var said := Guess.sentence("changed", Guess.game_name("BPGE"))
		ok("name_in_a_sentence_%s" % t[0], said.contains(t[1]), said)
		var steps := "\n".join(PackedStringArray(JoinGame.missing_steps("rr41")))
		ok("name_of_the_missing_original_%s" % t[0], steps.contains(t[2]), steps)
		var lib: RefCounted = RomHacks.new()
		ok("name_label_agrees_%s" % t[0], steps.contains(lib.base_label("41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc")), steps)
	Lang.set_code("en")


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
	for t in [["user://guess.gba", PackedByteArray([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]), Guess.sentence("archive")],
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
