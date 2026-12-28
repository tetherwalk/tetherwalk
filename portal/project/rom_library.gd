# SPDX-License-Identifier: GPL-3.0-or-later

## The ROM library: the player's own Emerald dump, copied into the app's storage (user://roms/<sha1>.gba) when picked and
## never used in place afterwards. The selection lives in user://portal.cfg ("portal", "rom_sha1"), so once a ROM is
## imported nobody picks a file again. Each ROM has an optional cover, user://roms/<sha1>.png, made at runtime from the ROM
## itself (rom_cover.gd): no game art ships with the portal. Deleting a ROM removes both files; that is the only way to
## delete it. Validation is a separate function (check_emerald) so the library logic can be tested with a dummy file.
extends RefCounted

const Lang := preload("res://lang.gd")
const BetaScope := preload("res://beta_scope.gd")
const ModCheck := preload("res://mod_check.gd")
const RomHacks := preload("res://rom_hacks.gd")

const SIZE := 16777216 # 16 MiB, the Emerald cartridge
# The supported dumps (mirrors lua/data/roms.lua; check.sh does not compare them, so change both together).
# "crc": the dump's CRC-32, what a UPS or BPS patch names its original by (hack_library.gd).
const SUPPORTED := [
	{"code": "BPEE", "revision": 0, "sha1": "f3ae088181bf583e55daf962a92bb46f4f1d07b7", "name": "Pokémon Emerald (USA, Europe) rev 0", "crc": 0x1F1C08FB},
	{"code": "BPES", "revision": 0, "sha1": "fe1558a3dcb0360ab558969e09b690888b846dd9", "name": "Pokémon Emerald (Spanish) rev 0", "crc": 0x8C4D3108},
	#  French, German and Italian Emerald (same hashes as and lua/data/roms.lua)
	{"code": "BPEF", "revision": 0, "sha1": "ca666651374d89ca439007bed54d839eb7bd14d0", "name": "Pokémon Emerald (French) rev 0", "crc": 0xA3FDCCB1},
	{"code": "BPED", "revision": 0, "sha1": "61c2eb2b380b1a75f0c94b767a2d4c26cd7ce4e3", "name": "Pokémon Emerald (German) rev 0", "crc": 0x34C9DF89},
	{"code": "BPEI", "revision": 0, "sha1": "1692db322400c3141c5de2db38469913ceb1f4d4", "name": "Pokémon Emerald (Italian) rev 0", "crc": 0xA0AEC80A},
	#  FireRed (English) rev 0, the same hash as and lua/data/roms.lua. LeafGreen (BPGE) rev 0 follows.
	{"code": "BPRE", "revision": 0, "sha1": "41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc", "name": "Pokémon FireRed (USA, Europe) rev 0", "crc": 0xDD88761C, "lacks": ["both_bikes"]},
	{"code": "BPGE", "revision": 0, "sha1": "574fa542ffebb14be69902d1d36f1ec0a4afd71e", "name": "Pokémon LeafGreen (USA, Europe) rev 0", "crc": 0xD69C96CC, "lacks": ["both_bikes"]},
	#  FireRed (English) rev 1 and the language ports
	{"code": "BPRE", "revision": 1, "sha1": "dd5945db9b930750cb39d00c84da8571feebf417", "name": "Pokémon FireRed (USA, Europe) rev 1", "crc": 0x84EE4776, "lacks": ["both_bikes"]},
	{"code": "BPRI", "revision": 0, "sha1": "66a9d415205321376b4318534c0dce5f69d28362", "name": "Pokémon FireRed (Italian) rev 0", "crc": 0x73A72167, "lacks": ["both_bikes"]},
	{"code": "BPRD", "revision": 0, "sha1": "18a3758ceeef2c77b315144be2c3910d6f1f69fe", "name": "Pokémon FireRed (German) rev 0", "crc": 0x1A81EEDF, "lacks": ["both_bikes"]},
	{"code": "BPRF", "revision": 0, "sha1": "fc663907256f06a3a09e2d6b967bc9af4919f111", "name": "Pokémon FireRed (French) rev 0", "crc": 0x5DC668F6, "lacks": ["both_bikes"]},
	{"code": "BPRS", "revision": 0, "sha1": "ab8f6bfe0ccdaf41188cd015c8c74c314d02296a", "name": "Pokémon FireRed (Spanish) rev 0", "crc": 0x9F08064E, "lacks": ["both_bikes"]},
	{"code": "BPGE", "revision": 1, "sha1": "7862c67bdecbe21d1d69ce082ce34327e1c6ed5e", "name": "Pokémon LeafGreen (USA, Europe) rev 1", "crc": 0xDAFFECEC, "lacks": ["both_bikes"]},
	{"code": "BPGS", "revision": 0, "sha1": "f9ebee5d228cb695f18ef2ced41630a09fa9eb05", "name": "Pokémon LeafGreen (Spanish) rev 0", "crc": 0x2CA11D59, "lacks": ["both_bikes"]},
	{"code": "BPGF", "revision": 0, "sha1": "4b5758c14d0a07b70ef3ef0bd7fa5e7ce6978672", "name": "Pokémon LeafGreen (French) rev 0", "crc": 0xBA3285E3, "lacks": ["both_bikes"]},
	{"code": "BPGD", "revision": 0, "sha1": "0802d1fb185ee3ed48d9a22afb25e66424076dac", "name": "Pokémon LeafGreen (German) rev 0", "crc": 0xD12F1FDD, "lacks": ["both_bikes"]},
	{"code": "BPGI", "revision": 0, "sha1": "a1dfea1493d26d1f024be8ba1de3d193fcfc651e", "name": "Pokémon LeafGreen (Italian) rev 0", "crc": 0x16974506, "lacks": ["both_bikes"]},
]
# "lacks": option ids (settings.gd) that ROM has no mechanic for; the settings screen leaves them out. Mirrors roms.lua `lacks`.
const SECTION := "portal"
const KEY := "rom_sha1"

var dir := "user://roms"
var saves_dir := "user://saves"
var backups_dir := "user://save_backups" # save safety: rotating copies of each battery save and the games a delete or a new game removed (docs/guide.md, "Getting a save back")
var backup_keep := 5 # how many copies (and how many removed games) are kept per slot; the oldest go first
var checkpoints_dir := "user://checkpoints" # the joint checkpoints, one folder per ROM
var validator: Callable = check_emerald # tests swap it; the real one needs the real ROM
var repair_list: Array = [] # the dumps a file of another length is completed or cut to (game_file.gd); empty: offered()


## The dumps the portal offers: SUPPORTED without what the public release hides (beta_scope.gd; every record stays in SUPPORTED, in the bench and
## in lua/data/roms.lua). check_emerald, not_supported and the hack library's bases take this list unless a test passes its own.
static func offered(list: Array = SUPPORTED) -> Array:
	return BetaScope.roms(list)


## "" when the bytes are an offered ROM, else the reason. Cheap checks first, the hash last. `list` is the offered dumps unless given.
static func check_emerald(data: PackedByteArray, list: Array = []) -> String:
	var use: Array = list if not list.is_empty() else offered()
	return "" if match_record(data, use).size() > 0 else not_supported(use)


## The record of `list` the bytes match ({} when none): size, then code + revision byte, then the hash.
static func match_record(data: PackedByteArray, list: Array) -> Dictionary:
	if data.size() != SIZE:
		return {}
	var code: String = header(data).code
	var cands := list.filter(func(r): return r.code == code and r.revision == data[0xBC])
	if cands.is_empty():
		return {}
	var sha1 := sha1_of(data)
	for r in cands:
		if r.sha1 == sha1:
			return r
	return {}


static func not_supported(list: Array = []) -> String:
	if list.is_empty():
		list = offered()
	var names := PackedStringArray()
	for r in list:
		names.append("%s (%s)" % [r.name, r.code])
	return Lang.t("That file is not a supported ROM. Supported: %s.") % ", ".join(names)


static func sha1_of(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA1)
	if not data.is_empty(): # the engine refuses an empty update; the hash of nothing is what finish() gives
		ctx.update(data)
	return ctx.finish().hex_encode()


## The cartridge header: internal title (0xA0-0xAB) and game code (0xAC-0xAF), printable ASCII only.
static func header(data: PackedByteArray) -> Dictionary:
	if data.size() < 0xB0:
		return {"title": "", "code": ""}
	return {"title": _ascii(data.slice(0xA0, 0xAC)), "code": _ascii(data.slice(0xAC, 0xB0))}


static func _ascii(b: PackedByteArray) -> String:
	var s := ""
	for c in b:
		if c >= 0x20 and c < 0x7F:
			s += char(c)
	return s.strip_edges()


func rom_path(sha1: String) -> String:
	var own := "%s/%s.gba" % [dir, sha1]
	if not FileAccess.file_exists(own) and modified_record(sha1) != "": # a modified game played together runs from its own copy
		return mods_root().path_join(sha1 + ".gba")
	return own


# ---- modified games (modified_library.gd) -----------------------------------------------------

var modified_saves := true # false in the object modified_library.saves() makes, whose folders are already the entry's own


## Where the entries of modified games live
func mods_root() -> String:
	return str(dir).get_base_dir().path_join("mods")


func _is_modified(sha1: String) -> bool:
	return modified_saves and sha1.length() == 40 and sha1.is_valid_hex_number() and not SUPPORTED.any(func(r): return r.sha1 == sha1) \
		and FileAccess.file_exists(mods_root().path_join(sha1 + ".cfg"))


## The clean game's record id of a modified game that may be played together, "" for everything else: the check accepts it, or it may
# only be tried and the player said yes (modified_library.gd)
func modified_record(sha1: String) -> String:
	if not _is_modified(sha1):
		return ""
	var v := ModCheck.stored(mods_root().path_join(sha1 + ".cfg"))
	if v.is_empty() or not ModCheck.RECORDS.has(v.record) or not (v.level == "A" or (v.level == "B" and trial_accepted(sha1))):
		return ""
	return str(v.record)


func trial_accepted(sha1: String) -> bool:
	var cfg := ConfigFile.new()
	return cfg.load(mods_root().path_join(sha1 + ".cfg")) == OK and cfg.get_value("coop", "trial", false) == true


# A modified game keeps its saves in a folder of its own, alone or together, so they never meet a known game's
func _saves_of(sha1: String) -> String:
	return str(saves_dir).path_join("modified").path_join(sha1) if _is_modified(sha1) else str(saves_dir)


func cover_path(sha1: String) -> String:
	return "%s/%s.png" % [dir, sha1]


# The battery save of a ROM: named after the ROM's hash and nothing else, so it is the same file in every session whatever the way
# the ROM came in (a path, an Android content:// URI) and on both devices of a pair. A joint save lives inside it.
# Two slots per game: slot 1 ("Together", SLOT_TOGETHER) is the pair's game and keeps the names every save made so far has;
# slot 2 ("Alone", SLOT_ALONE) is the player's own game, in files of its own beside them (docs/protocol.md "Save slots").
const SLOT_TOGETHER := 1
const SLOT_ALONE := 2
const ALONE_TAG := ".solo"
# Game slots per game. Slots 1 and 2 keep the names every save made so far has
# (".sav", ".solo.sav", checkpoints "<sha1>", "<sha1>.solo"); slots 3 to 6 are ".s3.sav" ... ".s6.sav" and "<sha1>.s3" ... "<sha1>.s6".
# Whether a slot is played together or alone is its kind (slot_store.gd), not its number.
const MAX_SLOTS := 6


static func slot_ok(slot: int) -> bool:
	return slot >= 1 and slot <= MAX_SLOTS


## The file-name tag of a slot: "" (1), ".solo" (2), ".s3" ... (3 and up)
static func slot_tag(slot: int) -> String:
	if slot == SLOT_TOGETHER:
		return ""
	return ALONE_TAG if slot == SLOT_ALONE else ".s%d" % slot


## The slot a way of starting the game uses: only "Play alone" is slot 2; rooms, the Local game and joining are the pair's
static func slot_of(solo: bool) -> int:
	return SLOT_ALONE if solo else SLOT_TOGETHER


func checkpoints_path(sha1: String, slot := SLOT_TOGETHER) -> String:
	return "%s/%s%s" % [checkpoints_dir, sha1, slot_tag(slot)]


func save_path(sha1: String, slot := SLOT_TOGETHER) -> String:
	return "%s/%s%s.sav" % [_saves_of(sha1), sha1, slot_tag(slot)]


## The slot's adventure diary (session_diary.gd), beside its save; it goes where the save goes (delete, restore, copy)
func diary_path(sha1: String, slot := SLOT_TOGETHER) -> String:
	return "%s/%s%s.diary.json" % [_saves_of(sha1), sha1, slot_tag(slot)]


## The diary of `from` becomes `to`'s; a `to` left from another game goes when `from` has none. A diary that cannot be copied is no
## reason to fail what moves the game.
func copy_diary(from: String, to: String) -> void:
	if not FileAccess.file_exists(from):
		DirAccess.remove_absolute(to)
		return
	preload("res://portal.gd").write_atomic(to, FileAccess.get_file_as_bytes(from))


# Does this ROM's save hold a game that was saved? {"saved": bool, "time": unix time of the last write, 0 when none}. mGBA creates the
# 128 KiB flash file (all 0xFF) as soon as the game starts, so the file existing proves nothing: Emerald marks every sector it
# wrote with the signature 0x08012025 at offset 0xFF8 of the 4 KiB sector.
# Some ROM hacks (CFRU-based) sign their sectors with 0x01121999 instead. This one helper is the only place that knows both signatures.
const SAVE_SIGNATURES := [0x08012025, 0x01121999]


## Does this flash image hold a saved game (a sector signed at 0xFF8, either signature)?
static func holds_game(data: PackedByteArray) -> bool:
	for sector in 28: # the two save slots (14 sectors each); the Hall of Fame and the rest are not a game in progress
		if data.size() >= sector * 0x1000 + 0xFFC and SAVE_SIGNATURES.has(data.decode_u32(sector * 0x1000 + 0xFF8)):
			return true
	return false


## Is this a Gen 3 battery save (128 KiB flash, with or without mGBA's clock bytes, holding a saved game)? Used before a file found
## beside the library is taken as a game's save.
static func looks_like_save(data: PackedByteArray) -> bool:
	return (data.size() == 131072 or data.size() == 131088) and holds_game(data)


func save_info(sha1: String, slot := SLOT_TOGETHER) -> Dictionary:
	var f := FileAccess.open(save_path(sha1, slot), FileAccess.READ)
	if f == null:
		return {"saved": false, "time": 0}
	var data := f.get_buffer(0x20000)
	f.close()
	if holds_game(data):
		return {"saved": true, "time": FileAccess.get_modified_time(save_path(sha1, slot))}
	return {"saved": false, "time": 0}


func has_cover(sha1: String) -> bool:
	return FileAccess.file_exists(cover_path(sha1))


## Copies the picked file (a plain path, or an Android content:// URI) into the library. Returns {"sha1", "new"} or {"error"}.
## Reads at most game_file.gd's MAX_BYTES, so a huge file picked by mistake is refused without being loaded.
func import_file(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"error": Lang.t("Could not read that file."), "reason": "unreadable"}
	var data := f.get_buffer(SIZE + 1)
	var game := load("res://game_file.gd") # loaded here: it preloads this script
	if data.size() > SIZE and f.get_length() <= game.MAX_BYTES + game.COPIER:
		data.append_array(f.get_buffer(game.MAX_BYTES + game.COPIER - data.size()))
	f.close()
	if data.is_empty():
		return {"error": Lang.t("Could not read that file."), "reason": "unreadable"}
	var bad: String = validator.call(data)
	if bad != "": # the right game with another length: the exact dump goes into the library, the player's file stays as it is
		var whole: PackedByteArray = game.unpad(data, repair_list if not repair_list.is_empty() else offered())
		if not whole.is_empty() and validator.call(whole) == "":
			data = whole
			bad = ""
	if bad != "":
		return {"error": bad, "reason": "unsupported"} # not a ROM the app plays
	var sha1 := sha1_of(data)
	var fresh := not (FileAccess.file_exists(rom_path(sha1)) and sha1_of(FileAccess.get_file_as_bytes(rom_path(sha1))) == sha1) # a damaged copy is written again
	if fresh:
		DirAccess.make_dir_recursive_absolute(dir)
		# atomic: a copy cut short by a crash would otherwise stay as a broken ROM that is never copied again (it "exists")
		if preload("res://portal.gd").write_atomic(rom_path(sha1), data) != OK:
			return {"error": Lang.t("Could not save the ROM inside the app. Free some space and try again."), "reason": "save_failed"}
	return {"sha1": sha1, "new": fresh}


## Every saved ROM, newest import first: {sha1, title, code, path (absolute), cover (user:// path or "")}.
func list() -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for name in DirAccess.get_files_at(dir):
		if name.length() != 44 or not name.ends_with(".gba"):
			continue
		var sha1 := name.get_basename()
		var f := FileAccess.open(rom_path(sha1), FileAccess.READ)
		if f == null:
			continue
		var h := header(f.get_buffer(0xB0))
		out.append({"sha1": sha1, "title": h.title, "code": h.code, "record": _record_of(sha1), "path": ProjectSettings.globalize_path(rom_path(sha1)),
			"cover": cover_path(sha1) if has_cover(sha1) else "", "time": FileAccess.get_modified_time(rom_path(sha1))})
	out.sort_custom(func(a, b): return a.time > b.time)
	return out


# The supported record whose hash this is ("" name when it is no longer in the list).
func _record_of(sha1: String) -> Dictionary:
	for r in SUPPORTED:
		if r.sha1 == sha1:
			return r
	var record := modified_record(sha1) # a modified game behaves as its clean game does, under its own name
	if ModCheck.HACK_RECORDS.has(record): # or as the shipped hack it is a changed copy of ("hack" says so)
		for r in RomHacks.HACKS:
			if r.id == record:
				var as_hack: Dictionary = r.duplicate()
				var entry := ConfigFile.new()
				if entry.load(mods_root().path_join(sha1 + ".cfg")) == OK:
					as_hack.name = str(entry.get_value("game", "name", r.name))
				as_hack.hack = true
				return as_hack
	if record != "":
		for r in SUPPORTED:
			if str(r.code).to_lower() + ("" if int(r.revision) == 0 else str(r.revision)) == record:
				var as_base: Dictionary = r.duplicate()
				var cfg := ConfigFile.new()
				if cfg.load(mods_root().path_join(sha1 + ".cfg")) == OK:
					as_base.name = str(cfg.get_value("game", "name", r.name))
				return as_base
	return {}


func delete(sha1: String) -> void:
	if sha1.length() != 40: # never build a path from anything but a hash
		return
	DirAccess.remove_absolute(rom_path(sha1))
	DirAccess.remove_absolute(cover_path(sha1))


func selected(cfg: ConfigFile) -> String:
	var s := str(cfg.get_value(SECTION, KEY, ""))
	return s if FileAccess.file_exists(rom_path(s)) else ""


func select(cfg: ConfigFile, sha1: String) -> void:
	cfg.set_value(SECTION, KEY, sha1)


## After a delete: forget the selection when it pointed at that ROM.
func forget(cfg: ConfigFile, sha1: String) -> void:
	if str(cfg.get_value(SECTION, KEY, "")) == sha1:
		cfg.set_value(SECTION, KEY, "")


## Is there anything of a game in this slot (a saved game in the battery save, or any checkpoint file)? A new game with joint
## checkpoints and no in-game save yet counts: a rejoin would load them.
func slot_has_game(sha1: String, slot: int) -> bool:
	if save_info(sha1, slot).saved or save_busy(sha1, slot): # a save that cannot be read now is not a free place
		return true
	var cp := checkpoints_path(sha1, slot)
	return DirAccess.dir_exists_absolute(cp) and (not DirAccess.get_files_at(cp).is_empty() or not DirAccess.get_directories_at(cp).is_empty())


## "Delete game": removes the game kept in one slot of one game record: its battery save and its checkpoint folder (slot 1: the
## joint checkpoints; slot 2: the solo autosave; 3 and up: their own). The other slots, the ROM or patch, the cover, the backups and the settings stay.
## The next start of that slot is a new game (mGBA makes a blank save; nothing is left to load). "" when done, else a reason.
func delete_slot_game(sha1: String, slot: int) -> String:
	if sha1.length() != 40 or not sha1.is_valid_hex_number() or not slot_ok(slot): # never build a path from anything but a hash
		return "bad_request"
	var save := save_path(sha1, slot)
	var cp := checkpoints_path(sha1, slot)
	if not _trash_game(sha1, slot): # what is about to go is kept first; if that fails nothing is removed
		return "cannot_delete"
	if FileAccess.file_exists(save) and DirAccess.remove_absolute(save) != OK:
		return "cannot_delete"
	if DirAccess.dir_exists_absolute(cp) and not _remove_tree(cp):
		return "cannot_delete"
	DirAccess.remove_absolute(diary_path(sha1, slot))
	DirAccess.remove_absolute(diary_path(sha1, slot) + ".damaged") # session_diary.gd's
	return ""


# ---- save safety --------------------------------------------------------------------------------

func slot_backups_dir(sha1: String, slot: int) -> String:
	return "%s/%s%s" % [str(backups_dir).path_join("modified") if _is_modified(sha1) else str(backups_dir), sha1, slot_tag(slot)]


# Is this save worth keeping a copy of: not empty and not the blank 0xFF file mGBA makes when a game starts?
static func _worth_keeping(data: PackedByteArray) -> bool:
	if data.is_empty():
		return false
	for b in data:
		if b != 0xFF:
			return true
	return false


## A rotating copy of the slot's battery save before something overwrites or removes it (a game start: mGBA writes the file in place; a
## restore; a copy). The newest `backup_keep` copies stay. Nothing is written when the save equals the newest copy or holds nothing.
## "" when nothing was needed or the copy is kept, else a reason.
func backup_save(sha1: String, slot: int, prune := true) -> String:
	if sha1.length() != 40 or not sha1.is_valid_hex_number() or not slot_ok(slot):
		return "bad_request"
	if _unreadable(save_path(sha1, slot)): # it would pass for "nothing to keep", and the caller overwrites it
		return "cannot_write"
	var data := FileAccess.get_file_as_bytes(save_path(sha1, slot))
	if not _worth_keeping(data):
		return ""
	var names := list_backups(sha1, slot)
	if not names.is_empty() and FileAccess.get_file_as_bytes(slot_backups_dir(sha1, slot).path_join(names[0])) == data:
		return ""
	var dir := slot_backups_dir(sha1, slot)
	DirAccess.make_dir_recursive_absolute(dir)
	var stamp := "%010d" % int(Time.get_unix_time_from_system())
	var name := "%s-%02d.sav" % [stamp, _next_counter(names, stamp)] # the counter keeps two copies of one second in order
	if preload("res://portal.gd").write_atomic(dir.path_join(name), data) != OK:
		return "cannot_write"
	if prune:
		_prune_names(dir, ".sav", false)
	return ""


# The counter after the highest one already used in this second (names start with the stamp: "<stamp>-<n>[.sav]"); a pruned low one is never reused
static func _next_counter(names: Array, stamp: String) -> int:
	var top := -1
	for x in names:
		var t: String = str(x).get_basename() if str(x).ends_with(".sav") else str(x)
		if t.begins_with(stamp + "-"):
			top = maxi(top, int(t.substr(stamp.length() + 1)))
	return top + 1


## The slot's kept copies, newest first (file names; the name starts with the unix time)
func list_backups(sha1: String, slot: int) -> Array:
	var out: Array = []
	var dir := slot_backups_dir(sha1, slot)
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".sav"):
			out.append(f)
	out.sort()
	out.reverse()
	return out


## The kept copy to offer before a game starts on a save that no longer reads (power cut mid-write, full disk), "" when there is nothing to
## ask: no save, one complete copy of its two, or no complete kept copy. That last one also covers a game whose save format SavePeek does
## not read: it is never called damaged. A blank save (all 0xFF) is what a new game starts with, so only a copy made after the slot's last
## New game or Delete counts: the file was wiped under a game that was never put away.
func damaged_save_offer(sha1: String, slot: int) -> String:
	var save := save_path(sha1, slot)
	if not FileAccess.file_exists(save) or _unreadable(save): # cannot be read now: not damaged (save_busy)
		return ""
	var data := FileAccess.get_file_as_bytes(save)
	var peek := preload("res://save_peek.gd")
	if peek.whole(data):
		return ""
	var blank := not data.is_empty() and not _worth_keeping(data)
	var put_away := 0 # the time of the slot's last New game or Delete
	var dir := slot_backups_dir(sha1, slot)
	if blank and DirAccess.dir_exists_absolute(dir):
		for d in DirAccess.get_directories_at(dir):
			if d.begins_with("deleted-"):
				put_away = maxi(put_away, int(d.get_slice("-", 1)))
	for name: String in list_backups(sha1, slot):
		if (not blank or int(name.get_slice("-", 0)) > put_away) and peek.whole(FileAccess.get_file_as_bytes(dir.path_join(name))):
			return name
	if not blank:
		preload("res://crash_log.gd").note("game", "save does not read and no complete copy is kept")
	return ""


## Puts a kept copy back as the slot's save (the save it replaces is copied first). `commit` runs once the save is in place (the caller's slot
## record): when it fails, the slot is put back as it was. "" or a reason.
func restore_backup(sha1: String, slot: int, name: String, commit := Callable()) -> String:
	if sha1.length() != 40 or not sha1.is_valid_hex_number() or not slot_ok(slot) or not list_backups(sha1, slot).has(name):
		return "bad_request"
	var data := FileAccess.get_file_as_bytes(slot_backups_dir(sha1, slot).path_join(name))
	if data.is_empty():
		return "nothing"
	var save := save_path(sha1, slot)
	if FileAccess.file_exists(save):
		var why := backup_save(sha1, slot, false) # pruned only once the restore worked: the copy being restored may be the oldest one
		if why != "":
			return why
	DirAccess.make_dir_recursive_absolute(saves_dir)
	var staged := save + RESTORING
	if preload("res://portal.gd").write_atomic(staged, data) != OK or not _swap_in(_with_record([[staged, save]], sha1, commit), commit):
		DirAccess.remove_absolute(staged)
		return "cannot_write"
	_prune_names(slot_backups_dir(sha1, slot), ".sav", false)
	return ""


## The slot's deleted games that hold something, newest first (folder names "deleted-<time>-<n>")
func list_deleted(sha1: String, slot: int) -> Array:
	var out: Array = []
	var base := slot_backups_dir(sha1, slot)
	if not DirAccess.dir_exists_absolute(base):
		return out
	for d in DirAccess.get_directories_at(base):
		var dir := base.path_join(d)
		if d.begins_with("deleted-") and (FileAccess.file_exists(dir.path_join("game.sav")) or _has_content(dir.path_join("checkpoints"))):
			out.append(d)
	out.sort()
	out.reverse()
	return out


## The slot record kept with a deleted game (slot.json), {} when it has none (a game deleted by an older build) or it cannot be read
func deleted_record(sha1: String, slot: int, name: String) -> Dictionary:
	if not list_deleted(sha1, slot).has(name):
		return {}
	return _json_dictionary(slot_backups_dir(sha1, slot).path_join(name).path_join("slot.json"))


## Puts a deleted game back in its slot: its save and its checkpoints. What the slot holds goes to the trash first; `commit` runs once the
## files are in place (the caller's slot record). When anything fails the slot is left as it was. The trash folder itself stays. "" or a reason.
func restore_deleted(sha1: String, slot: int, name: String, commit := Callable()) -> String:
	if sha1.length() != 40 or not sha1.is_valid_hex_number() or not slot_ok(slot) or not list_deleted(sha1, slot).has(name):
		return "bad_request"
	var from := slot_backups_dir(sha1, slot).path_join(name)
	var save := save_path(sha1, slot)
	var cp := checkpoints_path(sha1, slot)
	var staged_save := save + RESTORING
	var staged_cp := cp + RESTORING
	var diary := diary_path(sha1, slot)
	var staged_diary := diary + RESTORING
	if DirAccess.dir_exists_absolute(staged_cp) and not _remove_tree(staged_cp):
		return "cannot_write"
	var moves: Array = []
	var kept := ""
	var why := ""
	# staged before anything of the slot moves
	if FileAccess.file_exists(from.path_join("game.sav")):
		var data := FileAccess.get_file_as_bytes(from.path_join("game.sav"))
		DirAccess.make_dir_recursive_absolute(saves_dir)
		if data.is_empty() or preload("res://portal.gd").write_atomic(staged_save, data) != OK:
			why = "cannot_write"
		moves.append([staged_save, save])
	else:
		moves.append(["", save])
	if why == "" and _has_content(from.path_join("checkpoints")):
		if not _copy_tree(from.path_join("checkpoints"), staged_cp):
			why = "cannot_write"
		moves.append([staged_cp, cp])
	else:
		moves.append(["", cp])
	if why == "": # the diary comes back with its game; one that cannot be staged is left out
		copy_diary(from.path_join("diary.json"), staged_diary)
		moves.append([staged_diary if FileAccess.file_exists(staged_diary) else "", diary])
	if why == "":
		_last_trash = ""
		if not _trash_game(sha1, slot, false):
			why = "cannot_write"
		kept = _last_trash
	if why == "" and not _swap_in(_with_record(moves, sha1, commit), commit):
		why = "cannot_write"
	if FileAccess.file_exists(staged_save):
		DirAccess.remove_absolute(staged_save)
	DirAccess.remove_absolute(staged_diary)
	if DirAccess.dir_exists_absolute(staged_cp):
		_remove_tree(staged_cp)
	if why != "":
		if kept != "": # the slot still holds that game: its copy would only be a duplicate (or a half-written one)
			_remove_tree(kept)
		return why
	_prune_names(slot_backups_dir(sha1, slot), "", true)
	return ""


## A save file picked by the player becomes the slot's save. What the slot holds (save, checkpoints, record) goes to the trash first, as a
## deleted game does, and the checkpoint folder leaves with it: an autosave or a joint checkpoint left there would be loaded over the
## imported save. The diary stays, as with a kept copy put back (session_diary.gd read_of hides another game's entries). `commit` as in
## restore_backup. "" or a reason ("cannot_keep": the copy could not be written, nothing changed).
func import_save(sha1: String, slot: int, data: PackedByteArray, commit := Callable()) -> String:
	if sha1.length() != 40 or not sha1.is_valid_hex_number() or not slot_ok(slot) or data.is_empty():
		return "bad_request"
	var save := save_path(sha1, slot)
	if FileAccess.file_exists(save) and FileAccess.open(save, FileAccess.READ) == null: # unreadable would pass for "nothing to keep"
		return "cannot_keep"
	DirAccess.make_dir_recursive_absolute(saves_dir)
	var staged := save + RESTORING
	if preload("res://portal.gd").write_atomic(staged, data) != OK:
		DirAccess.remove_absolute(staged)
		return "cannot_write"
	_last_trash = ""
	var why := "" if _trash_game(sha1, slot, false) else "cannot_keep"
	var kept := _last_trash
	if why == "" and not _swap_in(_with_record([[staged, save], ["", checkpoints_path(sha1, slot)]], sha1, commit), commit):
		why = "cannot_write"
	if why != "":
		DirAccess.remove_absolute(staged)
		if kept != "": # the slot still holds that game: its copy would only be a duplicate (or a half-written one)
			_remove_tree(kept)
		return why
	_prune_names(slot_backups_dir(sha1, slot), "", true)
	return ""


const RESTORING := ".restoring"
const REPLACED := ".replaced"

var _last_trash := "" # the folder the last _trash_game made


const JOURNAL := ".swap" # beside the save while _swap_in works: what finish_swaps() needs to undo a swap the app did not live to end


# Each move [from, to]: what is at `to` (a file or a folder) is set aside and `from` takes its place ("" = `to` ends up empty). Renames
# only, so all of it is undone when one of them, or `commit`, fails; what was set aside is removed only at the end. A journal written
# first says what was going to move, so a kill in the middle is undone at the next start. The first move is always the slot's save. A move
# with a third element is a file `commit` rewrites in place: a copy of it is set aside and `to` stays where it is.
func _swap_in(moves: Array, commit: Callable) -> bool:
	var journal := str(moves[0][1]) + JOURNAL
	var plan: Array = moves.map(func(m): return {"from": str(m[0]), "to": str(m[1]), "had": _exists(str(m[1])), "keep": m.size() > 2})
	for m: Dictionary in plan: # an older leftover would be taken for what this swap sets aside
		_remove_path(m.to + REPLACED)
	if preload("res://portal.gd").write_atomic(journal, JSON.stringify(plan).to_utf8_buffer()) != OK:
		DirAccess.remove_absolute(journal)
		return false
	var good := true
	for m: Dictionary in plan:
		if (m.had and _set_aside(m) != OK) or (m.from != "" and _move(m.from, m.to) != OK):
			good = false
			break
	if good and commit.is_valid():
		good = commit.call() == true
	if good:
		DirAccess.remove_absolute(journal) # from here on the new game is the slot's
		for m: Dictionary in plan:
			_remove_path(m.to + REPLACED)
		return true
	if _undo_swap(plan):
		DirAccess.remove_absolute(journal)
	return false


func _move(from: String, to: String) -> int: # the test looks at the files before each one
	return DirAccess.rename_absolute(from, to)


func _set_aside(m: Dictionary) -> int:
	if m.keep:
		return preload("res://portal.gd").write_atomic(m.to + REPLACED, FileAccess.get_file_as_bytes(m.to))
	return _move(m.to, m.to + REPLACED)


# The slot records' file (slot_store.gd), which the caller's `commit` rewrites: undone with the game it describes
func _with_record(moves: Array, sha1: String, commit: Callable) -> Array:
	return moves + [["", saves_dir.path_join(sha1 + ".slots.json"), true]] if commit.is_valid() else moves


# Puts every `to` back as it was before the swap, whatever point it reached; done twice it changes nothing more. What a swap brings in is
# always a copy (of a kept save, the trash or the player's file), so removing it loses nothing.
func _undo_swap(plan: Array) -> bool:
	var good := true
	for i in range(plan.size() - 1, -1, -1):
		var m: Dictionary = plan[i]
		var aside: String = m.to + REPLACED
		if m.had and _exists(aside):
			_remove_path(m.to)
			good = _move(aside, m.to) == OK and good
		elif not m.had and (m.get("keep", false) or (m.from != "" and not _exists(m.from))):
			_remove_path(m.to)
	return good


## At the start of the app: a swap the app was closed in the middle of (a kill, a flat battery) is undone, so the slot holds the game it
## had. Without it the slot looked empty, or held one game's save with another's checkpoints. How many slots were put right.
func finish_swaps() -> int:
	var fixed := 0
	var dirs := [str(saves_dir)]
	var mods := str(saves_dir).path_join("modified")
	if DirAccess.dir_exists_absolute(mods):
		for d in DirAccess.get_directories_at(mods):
			dirs.append(mods.path_join(d))
	for dir: String in dirs:
		if not DirAccess.dir_exists_absolute(dir):
			continue
		for name in DirAccess.get_files_at(dir):
			var path := dir.path_join(name)
			if name.ends_with(".sav" + JOURNAL):
				if _unreadable(path): # the only note of what moved: kept for a start that can read it
					continue
				var plan := _read_journal(path)
				# saved after the swap began: an undo that failed, and the player went on. The older game is in the trash, this one nowhere else
				if not plan.is_empty() and FileAccess.get_modified_time(plan[0].to) > FileAccess.get_modified_time(path) + 1:
					DirAccess.remove_absolute(path)
					continue
				if plan.is_empty() or _undo_swap(plan):
					for m: Dictionary in plan:
						if m.from != "":
							_remove_path(m.from)
					DirAccess.remove_absolute(path)
					fixed += 1 if not plan.is_empty() else 0
			elif name.ends_with(".sav" + REPLACED): # a version without the journal, closed between the save's two renames
				var save := path.trim_suffix(REPLACED)
				if not _exists(save + JOURNAL) and not _exists(save) and _exists(save + RESTORING) and _move(path, save) == OK:
					DirAccess.remove_absolute(save + RESTORING)
					fixed += 1
	return fixed


# The plan _swap_in wrote, [] when it does not read (written whole before the first rename: then nothing had moved) or names a path that is
# not this library's
func _read_journal(path: String) -> Array:
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Array:
		return []
	var ours := func(p: String) -> bool: return not p.contains("..") and (p.begins_with(str(saves_dir) + "/") or p.begins_with(str(checkpoints_dir) + "/"))
	for m in json.data:
		if not (m is Dictionary and m.get("from") is String and m.get("to") is String and m.get("had") is bool):
			return []
		if not ours.call(m.to) or (m.from != "" and not (ours.call(m.from) and m.from.ends_with(RESTORING))):
			return []
	return json.data


static func _exists(path: String) -> bool:
	return FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path)


static func _remove_path(path: String) -> void:
	if DirAccess.dir_exists_absolute(path):
		_remove_tree(path)
	elif FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


static func _unreadable(path: String) -> bool:
	return FileAccess.file_exists(path) and FileAccess.open(path, FileAccess.READ) == null


## The slot has a save this app cannot open now (another program holds it, or its permissions changed): no game starts on it
func save_busy(sha1: String, slot: int) -> bool:
	return _unreadable(save_path(sha1, slot))


static func _has_content(dir: String) -> bool:
	return DirAccess.dir_exists_absolute(dir) and (not DirAccess.get_files_at(dir).is_empty() or not DirAccess.get_directories_at(dir).is_empty())


static func _json_dictionary(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
	var json := JSON.new()
	return json.data if text != "" and json.parse(text) == OK and json.data is Dictionary else {}


# The "trash": a slot's game (its save and checkpoint folder) moves to <backups>/<sha1><tag>/deleted-<time>/ before a delete or a
# new game removes it; the newest `backup_keep` stay. The slot's record goes along as slot.json, so that a restore brings back its kind, name
# and rules. True when nothing needed keeping or it is kept.
func _trash_game(sha1: String, slot: int, prune := true) -> bool:
	var save := save_path(sha1, slot)
	var cp := checkpoints_path(sha1, slot)
	if _unreadable(save): # not empty, just not readable now: nothing is removed without its copy
		return false
	var has_save := _worth_keeping(FileAccess.get_file_as_bytes(save))
	var has_cp := DirAccess.dir_exists_absolute(cp) and (not DirAccess.get_files_at(cp).is_empty() or not DirAccess.get_directories_at(cp).is_empty())
	if not has_save and not has_cp:
		return true
	var base := slot_backups_dir(sha1, slot)
	var stamp := "%010d" % int(Time.get_unix_time_from_system())
	var dirs: Array = Array(DirAccess.get_directories_at(base)) if DirAccess.dir_exists_absolute(base) else []
	var dir := "%s/deleted-%s-%02d" % [base, stamp, _next_counter(dirs.map(func(x): return str(x).trim_prefix("deleted-")), stamp)]
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return false
	if has_save and preload("res://portal.gd").write_atomic(dir.path_join("game.sav"), FileAccess.get_file_as_bytes(save)) != OK:
		return false
	_last_trash = dir
	if has_cp and not _copy_tree(cp, dir.path_join("checkpoints")):
		return false
	if FileAccess.file_exists(diary_path(sha1, slot)):
		copy_diary(diary_path(sha1, slot), dir.path_join("diary.json"))
	var slots: Variant = _json_dictionary(saves_dir.path_join(sha1 + ".slots.json")).get("slots") # slot_store.gd's sidecar, read only
	if slots is Dictionary and slots.get(str(slot)) is Dictionary:
		if preload("res://portal.gd").write_atomic(dir.path_join("slot.json"), JSON.stringify(slots[str(slot)], "\t").to_utf8_buffer()) != OK:
			return false
	if prune:
		_prune_names(base, "", true)
	return true


static func _copy_tree(from: String, to: String) -> bool:
	if DirAccess.make_dir_recursive_absolute(to) != OK:
		return false
	for f in DirAccess.get_files_at(from):
		if DirAccess.copy_absolute(from.path_join(f), to.path_join(f)) != OK:
			return false
	for d in DirAccess.get_directories_at(from):
		if not _copy_tree(from.path_join(d), to.path_join(d)):
			return false
	return true


# Takes the newest complete copy out of `names` (oldest first) when the rotation is about to drop it with no complete one newer: a damaged save
# started a few times would otherwise push out the last good copy. It keeps its file and uses up one place.
func _spare_last_whole(dir: String, names: Array) -> void:
	var keep := maxi(backup_keep, 1)
	for i in range(names.size() - 1, -1, -1):
		if preload("res://save_peek.gd").whole(FileAccess.get_file_as_bytes(dir.path_join(names[i]))):
			if i < names.size() - keep and keep > 1:
				names.append(names.pop_at(i))
			return


# Keeps the newest `backup_keep` files ending in `ext` (or, with `folders`, the folders named deleted-*) of `dir`; names sort by time
func _prune_names(dir: String, ext: String, folders: bool) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	var names: Array = []
	if folders:
		for d in DirAccess.get_directories_at(dir):
			if d.begins_with("deleted-"):
				names.append(d)
	else:
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(ext):
				names.append(f)
	names.sort()
	if not folders and names.size() > maxi(backup_keep, 1):
		_spare_last_whole(dir, names)
	while names.size() > maxi(backup_keep, 1):
		var n: String = names.pop_front()
		if folders:
			_remove_tree(dir.path_join(n))
		else:
			DirAccess.remove_absolute(dir.path_join(n))


# Removes a folder and everything in it ("true" when it is gone)
static func _remove_tree(path: String) -> bool:
	if not DirAccess.dir_exists_absolute(path) and not FileAccess.file_exists(path):
		return true
	for d in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)
	return not DirAccess.dir_exists_absolute(path)


## Copies the pair's game into the player's own slot (the first "Play alone" that chooses to start from it): the save, the settings
## are copied by the caller. Slot 1 is only read. "" when it worked, else a reason.
func copy_together_to_alone(sha1: String) -> String:
	var data := FileAccess.get_file_as_bytes(save_path(sha1))
	if data.is_empty():
		return "nothing"
	DirAccess.make_dir_recursive_absolute(saves_dir)
	if backup_save(sha1, SLOT_ALONE) == "cannot_write": # a game already in slot 2 is kept before it is overwritten
		return "cannot_write"
	if preload("res://portal.gd").write_atomic(save_path(sha1, SLOT_ALONE), data) != OK:
		return "cannot_write"
	copy_diary(diary_path(sha1), diary_path(sha1, SLOT_ALONE))
	return ""
