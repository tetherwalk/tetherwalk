# SPDX-License-Identifier: GPL-3.0-or-later

## The ROM library: the player's own Emerald dump, copied into the app's storage (user://roms/<sha1>.gba) when picked and
## never used in place afterwards. The selection lives in user://portal.cfg ("portal", "rom_sha1"), so once a ROM is
## imported nobody picks a file again. Each ROM has an optional cover, user://roms/<sha1>.png, made at runtime from the ROM
## itself (rom_cover.gd): no game art ships with the portal. Deleting a ROM removes both files; that is the only way to
## delete it. Validation is a separate function (check_emerald) so the library logic can be tested with a dummy file.
extends RefCounted

const Lang := preload("res://lang.gd")
const BetaScope := preload("res://beta_scope.gd")

const SIZE := 16777216 # 16 MiB, the Emerald cartridge
# The supported dumps (mirrors lua/data/roms.lua; check.sh does not compare them, so change both together).
const SUPPORTED := [
	{"code": "BPEE", "revision": 0, "sha1": "f3ae088181bf583e55daf962a92bb46f4f1d07b7", "name": "Pokémon Emerald (USA, Europe) rev 0"},
	{"code": "BPES", "revision": 0, "sha1": "fe1558a3dcb0360ab558969e09b690888b846dd9", "name": "Pokémon Emerald (Spanish) rev 0"},
	#  French, German and Italian Emerald (same hashes as and lua/data/roms.lua)
	{"code": "BPEF", "revision": 0, "sha1": "ca666651374d89ca439007bed54d839eb7bd14d0", "name": "Pokémon Emerald (French) rev 0"},
	{"code": "BPED", "revision": 0, "sha1": "61c2eb2b380b1a75f0c94b767a2d4c26cd7ce4e3", "name": "Pokémon Emerald (German) rev 0"},
	{"code": "BPEI", "revision": 0, "sha1": "1692db322400c3141c5de2db38469913ceb1f4d4", "name": "Pokémon Emerald (Italian) rev 0"},
	#  FireRed (English) rev 0, the same hash as and lua/data/roms.lua. LeafGreen (BPGE) rev 0 follows.
	{"code": "BPRE", "revision": 0, "sha1": "41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc", "name": "Pokémon FireRed (USA, Europe) rev 0", "lacks": ["both_bikes"]},
	{"code": "BPGE", "revision": 0, "sha1": "574fa542ffebb14be69902d1d36f1ec0a4afd71e", "name": "Pokémon LeafGreen (USA, Europe) rev 0", "lacks": ["both_bikes"]},
	#  FireRed (English) rev 1 and the language ports
	{"code": "BPRE", "revision": 1, "sha1": "dd5945db9b930750cb39d00c84da8571feebf417", "name": "Pokémon FireRed (USA, Europe) rev 1", "lacks": ["both_bikes"]},
	{"code": "BPRI", "revision": 0, "sha1": "66a9d415205321376b4318534c0dce5f69d28362", "name": "Pokémon FireRed (Italian) rev 0", "lacks": ["both_bikes"]},
	{"code": "BPRD", "revision": 0, "sha1": "18a3758ceeef2c77b315144be2c3910d6f1f69fe", "name": "Pokémon FireRed (German) rev 0", "lacks": ["both_bikes"]},
	{"code": "BPRF", "revision": 0, "sha1": "fc663907256f06a3a09e2d6b967bc9af4919f111", "name": "Pokémon FireRed (French) rev 0", "lacks": ["both_bikes"]},
	{"code": "BPRS", "revision": 0, "sha1": "ab8f6bfe0ccdaf41188cd015c8c74c314d02296a", "name": "Pokémon FireRed (Spanish) rev 0", "lacks": ["both_bikes"]},
	{"code": "BPGE", "revision": 1, "sha1": "7862c67bdecbe21d1d69ce082ce34327e1c6ed5e", "name": "Pokémon LeafGreen (USA, Europe) rev 1", "lacks": ["both_bikes"]},
	{"code": "BPGS", "revision": 0, "sha1": "f9ebee5d228cb695f18ef2ced41630a09fa9eb05", "name": "Pokémon LeafGreen (Spanish) rev 0", "lacks": ["both_bikes"]},
	{"code": "BPGF", "revision": 0, "sha1": "4b5758c14d0a07b70ef3ef0bd7fa5e7ce6978672", "name": "Pokémon LeafGreen (French) rev 0", "lacks": ["both_bikes"]},
	{"code": "BPGD", "revision": 0, "sha1": "0802d1fb185ee3ed48d9a22afb25e66424076dac", "name": "Pokémon LeafGreen (German) rev 0", "lacks": ["both_bikes"]},
	{"code": "BPGI", "revision": 0, "sha1": "a1dfea1493d26d1f024be8ba1de3d193fcfc651e", "name": "Pokémon LeafGreen (Italian) rev 0", "lacks": ["both_bikes"]},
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
	return "%s/%s.gba" % [dir, sha1]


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
	return "%s/%s%s.sav" % [saves_dir, sha1, slot_tag(slot)]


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
## Reads at most SIZE + 1 bytes, so a huge file picked by mistake is refused without being loaded.
func import_file(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"error": Lang.t("Could not read that file."), "reason": "unreadable"}
	var data := f.get_buffer(SIZE + 1)
	f.close()
	if data.is_empty():
		return {"error": Lang.t("Could not read that file."), "reason": "unreadable"}
	var bad: String = validator.call(data)
	if bad != "":
		return {"error": bad, "reason": "unsupported"} # not a ROM the app plays
	var sha1 := sha1_of(data)
	var fresh := not (FileAccess.file_exists(rom_path(sha1)) and sha1_of(FileAccess.get_file_as_bytes(rom_path(sha1))) == sha1) # a damaged copy is written again
	if fresh:
		DirAccess.make_dir_recursive_absolute(dir)
		# atomic: a copy cut short by a crash would otherwise stay as a broken ROM that is never copied again (it "exists")
		if preload("res://portal.gd").write_atomic(rom_path(sha1), data) != OK:
			return {"error": Lang.t("Could not save the ROM inside the app."), "reason": "save_failed"}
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
	if save_info(sha1, slot).saved:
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
	return ""


# ---- save safety --------------------------------------------------------------------------------

func slot_backups_dir(sha1: String, slot: int) -> String:
	return "%s/%s%s" % [backups_dir, sha1, slot_tag(slot)]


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
func backup_save(sha1: String, slot: int) -> String:
	if sha1.length() != 40 or not sha1.is_valid_hex_number() or not slot_ok(slot):
		return "bad_request"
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


## Puts a kept copy back as the slot's save (the save it replaces is copied first). "" or a reason.
func restore_backup(sha1: String, slot: int, name: String) -> String:
	if sha1.length() != 40 or not sha1.is_valid_hex_number() or not slot_ok(slot) or not list_backups(sha1, slot).has(name):
		return "bad_request"
	var data := FileAccess.get_file_as_bytes(slot_backups_dir(sha1, slot).path_join(name))
	if data.is_empty():
		return "nothing"
	if FileAccess.file_exists(save_path(sha1, slot)):
		var why := backup_save(sha1, slot)
		if why != "":
			return why
	DirAccess.make_dir_recursive_absolute(saves_dir)
	return "" if preload("res://portal.gd").write_atomic(save_path(sha1, slot), data) == OK else "cannot_write"


# The "trash": a slot's game (its save and checkpoint folder) moves to <backups>/<sha1><tag>/deleted-<time>/ before a delete or a
# new game removes it; the newest `backup_keep` stay. True when nothing needed keeping or it is kept.
func _trash_game(sha1: String, slot: int) -> bool:
	var save := save_path(sha1, slot)
	var cp := checkpoints_path(sha1, slot)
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
	if has_cp and not _copy_tree(cp, dir.path_join("checkpoints")):
		return false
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


# Keeps the newest `backup_keep` files ending in `ext` (or, with `folders`, the folders named deleted-*) of `dir`; names sort by time
func _prune_names(dir: String, ext: String, folders: bool) -> void:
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
	while names.size() > maxi(backup_keep, 1):
		var n: String = names.pop_front()
		if folders:
			_remove_tree(dir.path_join(n))
		else:
			DirAccess.remove_absolute(dir.path_join(n))


# Removes a folder and everything in it ("true" when it is gone)
static func _remove_tree(path: String) -> bool:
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
	return "" if preload("res://portal.gd").write_atomic(save_path(sha1, SLOT_ALONE), data) == OK else "cannot_write"
