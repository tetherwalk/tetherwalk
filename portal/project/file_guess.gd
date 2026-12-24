# SPDX-License-Identifier: GPL-3.0-or-later

extends RefCounted
## What a file the player picked as a game really is, when it is not one the app plays, so that the notice can say what to do next
## instead of only "no". Reads the first bytes only.

const Lang := preload("res://lang.gd")
const RomLibrary := preload("res://rom_library.gd")

const HEAD := 0x120000 # enough for a whole Gen 3 save; a ROM's header is in the first 192 bytes
const ARCHIVES := ["504b0304", "377abcaf", "52617221"] # zip, 7z, rar
const PATCHES := ["PATCH", "UPS1", "BPS1"]
const FAMILY := ["BPE", "BPR", "BPG"] # Emerald, FireRed, LeafGreen: the fourth letter is the language
const LOGO_END := 0xB2 # every GBA cartridge has 0x96 here


## "archive", "patch", "save", "language", "other_game" or "" (nothing known)
static func kind(data: PackedByteArray) -> String:
	if data.size() < 4:
		return ""
	if ARCHIVES.has(data.slice(0, 4).hex_encode()):
		return "archive"
	for p in PATCHES:
		if data.slice(0, p.length()) == p.to_ascii_buffer():
			return "patch"
	if RomLibrary.looks_like_save(data):
		return "save"
	if data.size() > LOGO_END and data[LOGO_END] == 0x96:
		return "language" if FAMILY.has(RomLibrary.header(data).code.left(3)) else "other_game"
	return ""


static func of_file(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return "" if f == null else kind(f.get_buffer(HEAD))


## The sentence for the notice; "" keeps the general one.
static func sentence(what: String) -> String:
	match what:
		"archive":
			return Lang.t("It is a compressed file (.zip, .7z or .rar). Extract it on this device and choose the .gba file inside.")
		"patch":
			return Lang.t("It is a ROM hack patch, not a game. Add the original game first, then the patch with \"Add a ROM hack patch...\".")
		"save":
			return Lang.t("It is a saved game, not the game itself. Add your game first; the save goes in from its card, under \"Save files\".")
		"language":
			return Lang.t("It is the right game, but in a language or version this app does not play.")
		"other_game":
			return Lang.t("It is a different GBA game. Tetherwalk works with Pokémon Emerald, FireRed and LeafGreen.")
	return ""
