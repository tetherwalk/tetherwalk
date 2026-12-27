# SPDX-License-Identifier: GPL-3.0-or-later

## Settings > My game > Game language: go on with a saved game on the player's own copy of the same original game in another language.
## The battery save of one save file (and its record and diary) is copied into a FREE save file of the other copy; nothing of the first
## copy is changed or deleted. Saves are filed by the ROM file's sha1, so without this the other copy shows no game. Checkpoints and
## autosaves belong to one exact file and stay behind.
extends RefCounted

const Lang := preload("res://lang.gd")
const Portal := preload("res://portal.gd")
const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")
const SavePeek := preload("res://save_peek.gd")
const ReportBundle := preload("res://report_bundle.gd")

const PROVEN := [["BPEE0", "BPES0"], ["BPRE0", "BPRS0"]]
## The fourth letter of the game code. Japanese ("J") has another text encoding and save layout: it is never offered.
const LANGUAGES := {"E": "en", "S": "es", "F": "fr", "D": "de", "I": "it"}
const FAMILIES := ["BPE", "BPR", "BPG"] # Emerald, FireRed, LeafGreen: three different games

## The original dumps (a check swaps in invented ones)
static var records: Array = RomLibrary.SUPPORTED


## The record of an original: the file IS one of the dumps. A modified game or a hack borrows a record but not its hash.
static func original(sha1: String) -> Dictionary:
	for r: Dictionary in records:
		if r.sha1 == sha1 and FAMILIES.has(str(r.code).substr(0, 3)) and LANGUAGES.has(str(r.code).substr(3, 1)):
			return r
	return {}


static func name_of(record: Dictionary) -> String:
	return Lang.NAMES[LANGUAGES[str(record.code).substr(3, 1)]]


static func proven(a: Dictionary, b: Dictionary) -> bool:
	var x := str(a.code) + str(a.revision)
	var y := str(b.code) + str(b.revision)
	return PROVEN.any(func(p: Array) -> bool: return p.has(x) and p.has(y) and x != y)


## {} when the game gets no row; else {"name": its language, "targets": [{"sha1", "name", "proven"}]} with one copy per other language
## in the library (a proven one first, else the lowest revision). "targets" is empty when the library holds no other language.
static func options(lib: RomLibrary, sha1: String) -> Dictionary:
	var mine := original(sha1)
	if mine.is_empty():
		return {}
	var best := {}
	for row: Dictionary in lib.list():
		var r := original(row.sha1)
		if r.is_empty() or str(r.code).substr(0, 3) != str(mine.code).substr(0, 3) or str(r.code).substr(3) == str(mine.code).substr(3):
			continue
		var lang := str(r.code).substr(3)
		var held: Dictionary = best.get(lang, {})
		if held.is_empty() or (proven(mine, r) and not proven(mine, held)) or (proven(mine, r) == proven(mine, held) and int(r.revision) < int(held.revision)):
			best[lang] = r
	var targets: Array = []
	for lang in LANGUAGES:
		if best.has(lang):
			targets.append({"sha1": best[lang].sha1, "name": name_of(best[lang]), "proven": proven(mine, best[lang])})
	return {"name": name_of(mine), "targets": targets}


## The save files of `sha1` that hold a saved game (or a battery file that cannot be read now, so that apply can say so)
static func saved_slots(lib: RomLibrary, sha1: String) -> Array:
	return range(1, RomLibrary.MAX_SLOTS + 1).filter(func(n: int) -> bool: return lib.save_info(sha1, n).saved or lib.save_busy(sha1, n))


## Copies save file `slot` of `from` into a free one of `to`: {"ok", "slot"} or {"error": "bad_request" | "nothing" | "unreadable" |
## "full" | "cannot_write"}. On an error nothing has changed; `from` is only read.
static func apply(lib: RomLibrary, from: String, slot: int, to: String, cfg: ConfigFile = null) -> Dictionary:
	if not options(lib, from).get("targets", []).any(func(t: Dictionary) -> bool: return t.sha1 == to) or not RomLibrary.slot_ok(slot):
		return {"error": "bad_request"}
	var path := lib.save_path(from, slot)
	if not FileAccess.file_exists(path):
		return {"error": "nothing"}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"error": "unreadable"}
	var data := f.get_buffer(ReportBundle.SAV_SIZES[-1] + 1)
	f.close()
	if not ReportBundle.SAV_SIZES.has(data.size()):
		return {"error": "unreadable"}
	if not RomLibrary.holds_game(data):
		return {"error": "nothing"}
	if not SavePeek.whole(data):
		return {"error": "unreadable"}
	var store := SlotStore.new(lib)
	var source: Dictionary = store.get_slot(from, slot, cfg)
	var kind := str(source.get("kind", SlotStore.legacy_kind(slot)))
	var free := store.free_slot(to, kind, cfg) # no record and no files: nothing is ever written over
	if free == 0:
		return {"error": "full"}
	var side := store.sidecar_path(to)
	var had_side := FileAccess.file_exists(side)
	var side_was := FileAccess.get_file_as_bytes(side) if had_side else PackedByteArray()
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	if store.carry(from, to, slot, cfg, free) != "" or Portal.write_atomic(lib.save_path(to, free), data) != OK: # the record first, as HackLibrary.carry_save
		if not had_side:
			DirAccess.remove_absolute(side)
		elif not side_was.is_empty():
			Portal.write_atomic(side, side_was)
		return {"error": "cannot_write"}
	lib.copy_diary(lib.diary_path(from, slot), lib.diary_path(to, free))
	store.update(to, free, {"played": int(Time.get_unix_time_from_system())}, cfg) # the slot list opens on the game played last
	return {"ok": true, "slot": free}


static func error_text(why: String, language: String) -> String:
	match why:
		"nothing":
			return Lang.t("There is no saved game to take yet. Save in the game's own menu, then try again.")
		"full":
			return Lang.t("Your copy in %s has no free save file, so nothing was changed. Delete one there that you do not need, then try again.") % language
		"cannot_write":
			return Lang.t("The copy could not be written, so nothing was changed. Free some space on this device and try again.")
	return Lang.t("The saved game could not be read, so nothing was changed. Play it in this copy, save again, then try once more.")
