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
# "Radical Red" in the games' own character set, which it writes in its menus: looked for past the first 8 MiB, where no clean game
# has it (a file that says so and is not the official 4.1 gets told how to make that one)
const RR_TEXT := [0xCC, 0xD5, 0xD8, 0xDD, 0xD7, 0xD5, 0xE0, 0x00, 0xCC, 0xD9, 0xD8]
const RR_FROM := 0x800000
const RR_SIZES := [0x1000001, 0x2000400] # larger than any clean game, a copier header allowed


## "archive", "patch", "save", "japanese", "revision", "changed", "language", "other_game" or "" (nothing known)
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
	if data.size() > 0xBC and data[LOGO_END] == 0x96:
		var code: String = RomLibrary.header(data).code
		return _version(code, data[0xBC]) if FAMILY.has(code.left(3)) else "other_game"
	return ""


# Which version of a game the app plays this is, for a file the app did not take
static func _version(code: String, revision: int) -> String:
	if code.ends_with("J"):
		return "japanese"
	var same := RomLibrary.SUPPORTED.filter(func(r): return r.code == code)
	if same.is_empty():
		return "language"
	var exact := same.filter(func(r): return r.revision == revision)
	if exact.is_empty():
		return "revision"
	return "changed" if not RomLibrary.offered(exact).is_empty() else "language" # a version this build leaves out


static func game_name(code: String) -> String:
	match code.left(3):
		"BPE":
			return Lang.t("Pokémon Emerald")
		"BPR":
			return Lang.t("Pokémon FireRed")
		"BPG":
			return Lang.t("Pokémon LeafGreen")
	return ""


## A Radical Red image, whatever was done to it
static func radical_red(data: PackedByteArray) -> bool:
	if data.size() < RR_SIZES[0] or data.size() > RR_SIZES[1]:
		return false
	var want := PackedByteArray(RR_TEXT)
	var at := data.find(want[0], RR_FROM)
	while at >= 0:
		if data.slice(at, at + want.size()) == want:
			return true
		at = data.find(want[0], at + 1)
	return false


## The sentence for a file the app did not take, "" for the general one
static func why(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	if f.get_length() >= RR_SIZES[0] and f.get_length() <= RR_SIZES[1] and radical_red(f.get_buffer(f.get_length())):
		return sentence("radical_red")
	f.seek(0)
	var data := f.get_buffer(HEAD)
	var what := kind(data)
	var header := RomLibrary.header(data)
	return sentence(what, game_name(header.code), data[0xBC] if data.size() > 0xBC else 0)


static func of_file(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return "" if f == null else kind(f.get_buffer(HEAD))


## The sentence for the notice; "" keeps the general one.
static func sentence(what: String, game := "", revision := 0) -> String:
	match what:
		"radical_red":
			return Lang.t("This is Radical Red, but not the official 4.1 file. Add the original English Pokémon FireRed first, and then the Radical Red 4.1 patch with \"Add a ROM hack patch...\".")
		"archive":
			return Lang.t("It is a compressed file (.zip, .7z or .rar). Extract it on this device and choose the .gba file inside.")
		"patch":
			return Lang.t("It is a ROM hack patch, not a game. Add the original game first, then the patch with \"Add a ROM hack patch...\".")
		"save":
			return Lang.t("It is a saved game, not the game itself. Add your game first; the save goes in from its card, under \"Save files\".")
		"japanese":
			return Lang.t("It is %s in Japanese, which this app does not play. It needs an English, Spanish, French, German or Italian one.") % game
		"revision":
			return Lang.t("It is %s, but a revision this app does not play (revision %d).") % [game, revision]
		"changed":
			return Lang.t("It says it is %s, but it matches no copy the app knows: it was changed, cut short or damaged.") % game
		"language":
			return Lang.t("It is the right game, but in a language or version this app does not play.")
		"other_game":
			return Lang.t("It is a different GBA game. Tetherwalk works with Pokémon Emerald, FireRed and LeafGreen.")
	return ""


## The sentence for a zip the app could not take a file from: `what` is game_file.gd's extract() reason or holds() answer
static func zip_sentence(what: String, want := "rom", names := "") -> String:
	match what:
		"locked":
			return Lang.t("This zip file is protected by a password, so the app cannot open it. Extract it on this device and choose the file inside.")
		"damaged":
			return Lang.t("This zip file is damaged or incomplete. Copy it to this device again.")
		"too_large":
			return Lang.t("The file inside this zip is too large to be a GBA game or patch.")
		"method":
			return Lang.t("This zip file is packed in a way the app cannot open. Extract it on this device and choose the file inside.")
		"empty":
			return Lang.t("This zip file is empty.")
		"patch":
			return sentence("patch")
		"save":
			return sentence("save")
		"archive":
			return Lang.t("This zip file holds another compressed file. Extract it on this device and choose the file inside.")
	if want == "patch":
		return Lang.t("There is no patch in this zip file. It holds: %s") % names
	return Lang.t("There is no game in this zip file. It holds: %s") % names
