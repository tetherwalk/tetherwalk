# SPDX-License-Identifier: GPL-3.0-or-later

# A ROM hack brought already patched but trimmed, with its header changed or with changes on top, run by portal/rr-copies.test.mjs.
# No ROM of any game: the "official image" is a small made-up one with its own record. Prints "RRC name=ok|FAIL detail" and
# "RRC done failed=N".
extends SceneTree

const RomLibrary := preload("res://rom_library.gd")
const HackLibrary := preload("res://hack_library.gd")
const RomHacks := preload("res://rom_hacks.gd")
const ModCheck := preload("res://mod_check.gd")
const ModifiedLibrary := preload("res://modified_library.gd")
const FileGuess := preload("res://file_guess.gd")

const BASE := "user://check_rr_copies"
const SIZE := 0x8000 # the made-up image
const USED := 0x6000 # past this it is all 0xFF, as the free space at the end of a real one

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("RRC %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _init() -> void:
	recognised()
	as_the_hack()
	the_notice()
	print("RRC done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


func official() -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(SIZE)
	b.fill(0xFF)
	for i in USED:
		b[i] = (i * 7 + i / 251) % 251
	for i in range(0xA0, 0xC0):
		b[i] = 0
	put(b, 0xA0, "TEST GAME")
	put(b, 0xAC, "TEST")
	put(b, 0xB0, "01")
	b[0xB2] = 0x96
	var sum := 0x19
	for i in range(0xA0, 0xBD):
		sum += b[i]
	b[0xBD] = -sum & 0xFF
	return b


func put(b: PackedByteArray, at: int, text: String) -> void:
	var bytes := text.to_ascii_buffer()
	for i in bytes.size():
		b[at + i] = bytes[i]


func write(path: String, data: PackedByteArray) -> String:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()
	return path


func recognised() -> void:
	var dir := ProjectSettings.globalize_path(BASE)
	OS.move_to_trash(dir) if DirAccess.dir_exists_absolute(dir) else OK
	DirAccess.make_dir_recursive_absolute(dir)
	var good := official()
	var sha1 := RomLibrary.sha1_of(good)
	# the id the release offers (beta_scope.gd HACKS_OFFERED)
	var rec := {"id": "rr41", "name": "Made Up 1.0", "code": "TEST", "revision": 0, "sha1": sha1, "base": "0".repeat(40), "format": "ups",
		"size": SIZE, "title": "TEST GAME", "maker": "01"}
	var lib := RomLibrary.new()
	lib.dir = dir.path_join("roms")
	DirAccess.make_dir_recursive_absolute(lib.dir)

	var trimmed := good.slice(0, USED)
	var renamed := good.duplicate()
	put(renamed, 0xA0, "OTHER NAME")
	put(renamed, 0xAC, "ZZZE")
	renamed[0xBD] = renamed[0xBD] ^ 0x5A
	var checksum := good.duplicate()
	checksum[0xBD] = 0
	var both := renamed.slice(0, USED)
	var cases := {"official": good, "trimmed": trimmed, "title_and_code_changed": renamed, "checksum_changed": checksum, "trimmed_and_changed": both}
	for name in cases:
		var hl := library(dir.path_join(name), rec)
		var file := write(dir.path_join(name + ".gba"), cases[name])
		var got := hl.add_image(file, lib)
		ok("%s_is_the_official_game" % name, got.get("sha1", "") == sha1 and got.get("new", false), str(got))
		ok("%s_keeps_the_official_image" % name, hl.cached_image(sha1) == good)
		ok("%s_leaves_the_file_as_it_was" % name, FileAccess.get_file_as_bytes(file) == cases[name])

	# outside the cartridge fields only the original's header can give the bytes back
	var logo := good.duplicate()
	logo[0x10] ^= 1
	var logo_file := write(dir.path_join("logo.gba"), logo)
	ok("a_changed_logo_is_refused_without_the_original", library(dir.path_join("logo"), rec).add_image(logo_file, lib).is_empty())
	write(lib.rom_path(rec.base), good.slice(0, 0x200))
	ok("a_changed_logo_comes_back_from_the_original", library(dir.path_join("logo2"), rec).add_image(logo_file, lib).get("sha1", "") == sha1)

	var one := good.duplicate()
	one[0x3000] ^= 1
	var cut := good.slice(0, USED - 1) # trimmed too far: the last byte was not 0xFF
	var long := good.duplicate()
	long.append(0xFF)
	var half := good.slice(0, SIZE / 2)
	var refused := {"one_changed_byte": one, "one_changed_byte_trimmed": one.slice(0, USED), "cut_into_the_data": cut, "longer": long, "half": half}
	for name in refused:
		var hl := library(dir.path_join(name), rec)
		var got := hl.add_image(write(dir.path_join(name + ".gba"), refused[name]), lib)
		ok("%s_is_not_the_official_game" % name, got.is_empty() and not DirAccess.dir_exists_absolute(hl.index_dir), str(got))

	var shipped: Dictionary = RomHacks.HACKS[0]
	ok("radical_red_has_what_the_restore_needs", shipped.size == 33554432 and shipped.title == "POKEMON FIRE" and shipped.maker == "01")


# A changed copy the comparison accepted is played as the hack it is a copy of, under its own name
func as_the_hack() -> void:
	var lib := RomLibrary.new()
	lib.dir = ProjectSettings.globalize_path(BASE).path_join("lib/roms")
	lib.modified_saves = true
	DirAccess.make_dir_recursive_absolute(lib.mods_root())
	var sha1 := "a".repeat(40)
	for level in ["A", "S"]:
		var cfg := ConfigFile.new()
		cfg.set_value("game", "name", "My copy")
		cfg.set_value("coop", "level", level)
		cfg.set_value("coop", "record", "rr41")
		cfg.set_value("coop", "manifest", ModCheck.stamp("rr41"))
		cfg.save(lib.mods_root().path_join(sha1 + ".cfg"))
		var got: Dictionary = lib._record_of(sha1)
		if level == "A":
			ok("accepted_copy_is_played_as_radical_red", got.get("id", "") == "rr41" and got.get("hack", false) and got.name == "My copy", str(got))
		else:
			ok("a_copy_to_play_alone_is_no_known_game", got.is_empty(), str(got))
	ok("the_games_verdict_is_asked_again_when_the_hack_manifest_changes", ModCheck.stamp("bpre").ends_with("+" + ModCheck._manifest_sum("rr41")))


# A Radical Red file that is not accepted says what to do, as the refusal and on the entry of a modified game
func the_notice() -> void:
	var big := PackedByteArray()
	big.resize(0x1000100) # larger than any clean game
	big.fill(0xFF)
	var says := FileGuess.sentence("radical_red")
	ok("the_notice_names_the_original_and_the_patch", says.contains("original English") and says.contains("patch"))
	ok("a_big_image_without_the_name_is_not_it", not FileGuess.radical_red(big))
	for i in FileGuess.RR_TEXT.size():
		big[0x900000 + i] = FileGuess.RR_TEXT[i]
	ok("the_name_in_the_games_letters_is_it", FileGuess.radical_red(big))
	ok("a_clean_games_size_is_never_it", not FileGuess.radical_red(big.slice(0, 0x1000000)))
	var dir := ProjectSettings.globalize_path(BASE).path_join("notice")
	DirAccess.make_dir_recursive_absolute(dir)
	ok("the_refusal_says_it", FileGuess.why(write(dir.path_join("rr.gba"), big)) == says)

	var lib := RomLibrary.new()
	lib.dir = dir.path_join("roms")
	lib.modified_saves = true
	var mods := ModifiedLibrary.new(lib)
	var kept := mods.keep(big, "Red", "bpre")
	ok("the_copy_is_kept", kept.has("sha1"), str(kept))
	ok("the_copy_is_marked", mods.is_radical(kept.get("sha1", "")))
	ok("a_copy_to_play_alone_says_it", mods.coop_line(kept.sha1).ends_with(says), mods.coop_line(kept.sha1))
	var cfg := ConfigFile.new()
	cfg.load(lib.mods_root().path_join(kept.sha1 + ".cfg"))
	cfg.set_value("coop", "level", "A")
	cfg.set_value("coop", "record", "rr41")
	cfg.set_value("coop", "manifest", ModCheck.stamp("rr41"))
	cfg.save(lib.mods_root().path_join(kept.sha1 + ".cfg"))
	ok("an_accepted_copy_does_not", not mods.coop_line(kept.sha1).contains(says), mods.coop_line(kept.sha1))


func library(dir: String, rec: Dictionary) -> HackLibrary:
	var hl := HackLibrary.new()
	hl.patches_dir = dir.path_join("patches")
	hl.index_dir = dir.path_join("hacks")
	hl.hacks = [rec]
	return hl
