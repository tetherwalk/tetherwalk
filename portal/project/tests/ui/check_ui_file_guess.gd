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
	other_shapes()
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
	for k in ["archive", "patch", "save", "japanese", "revision", "changed", "language", "other_game", "not_game"]:
		ok("sentence_%s" % k, Guess.sentence(k) != "")
	# every refusal ends with what to do next
	for t in [["japanese", "It needs an English"], ["revision", "See the supported dumps"], ["changed", "Dump your cartridge again"],
			["language", "It needs an English"], ["other_game", "Choose the file"], ["not_game", "Choose the .gba file"]]:
		ok("next_step_%s" % t[0], Guess.sentence(t[0]).contains(t[1]), Guess.sentence(t[0]))
	for t in [["empty", "rom", "holds your game"], ["empty", "patch", "holds your patch"], ["too_large", "rom", "holds your game"],
			["other", "rom", "holds your game"], ["other", "patch", "holds your patch"]]:
		ok("zip_next_step_%s_%s" % [t[0], t[1]], Guess.zip_sentence(t[0], t[1]).contains(t[2]), Guess.zip_sentence(t[0], t[1]))
	# the notices that have no sentence from the file
	const Notices := preload("res://notices.gd")
	ok("notice_unreadable_says_what_to_do", str(Notices.spec("D5").body).contains("choose it again"), str(Notices.spec("D5").body))
	ok("notice_bad_patch_says_what_to_do", str(Notices.spec("D7").body).contains("did not finish"), str(Notices.spec("D7").body))
	var other := str(Notices.spec("D9").body)
	ok("notice_other_rom_names_the_original", other.contains("Radical Red") and other.contains("Pokémon FireRed (English, USA, rev 0)"), other)
	ok("notice_other_rom_keeps_a_given_name", str(Notices.spec("D9", {"needs": "XYZ"}).body).contains("It needs XYZ"))
	var said := Notices.spec("D9", {"why": "Only another patch helps."})
	ok("notice_other_rom_with_nothing_to_add_offers_no_add", str(said.body) == "Only another patch helps."
		and said.actions.map(func(a): return a.key) == ["other", "cancel"], str(said))


# An xdelta patch and a dump with a copier's 512-byte header are not "not a GBA game"
func other_shapes() -> void:
	var xdelta := PackedByteArray([0xD6, 0xC3, 0xC4, 0, 0])
	ok("xdelta", Guess.kind(xdelta) == "xdelta" and Guess.sentence("xdelta").contains("xdelta"), Guess.kind(xdelta))
	var headed := PackedByteArray()
	headed.resize(512)
	var game := cartridge("BPGJ")
	game.resize(0x100000)
	headed.append_array(game)
	var f := FileAccess.open("user://headed.gba", FileAccess.WRITE)
	f.store_buffer(headed)
	f.close()
	var why := Guess.why("user://headed.gba")
	ok("copier_header_says_the_real_reason", why == Guess.sentence("japanese", Guess.game_name("BPGJ")), why)
	DirAccess.remove_absolute("user://headed.gba")
	# cut short or damaged inside its header: its name or what is left of the header says it was a GBA dump
	var cut := cartridge("BPEE").slice(0, 0xB4)
	var logo_only := PackedByteArray([0, 0, 0, 0, 0x24, 0xFF, 0xAE, 0x51, 1, 2])
	var broken := cartridge("BPRE")
	broken[0xB2] = 0
	for t in [["name", "user://cut.gba", "hello there".to_ascii_buffer(), "damaged"], ["cut", "user://cut2.GBA", cut, "damaged"],
			["logo", "user://cut.bin", logo_only, "damaged"], ["code", "user://cut2.bin", broken, "damaged"],
			["nothing", "user://cut3.bin", "hello there".to_ascii_buffer(), "not_game"]]:
		var cf := FileAccess.open(t[1], FileAccess.WRITE)
		cf.store_buffer(t[2])
		cf.close()
		ok("gba_signs_%s" % t[0], Guess.why(t[1]) == Guess.sentence(t[3]) and Guess.sentence(t[3]) != "", Guess.why(t[1]))
		DirAccess.remove_absolute(t[1])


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
			["user://guess2.txt", "hello there".to_ascii_buffer(), Guess.sentence("not_game")],
			["user://guess3.gba", cartridge("BPEE").slice(0, 0xB4), Guess.sentence("damaged")]]:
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
