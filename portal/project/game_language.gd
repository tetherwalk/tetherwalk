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

const PROVEN := [
	["BPEE0", "BPES0"], ["BPEE0", "BPEF0"], ["BPEE0", "BPED0"], ["BPEE0", "BPEI0"],
	["BPRE0", "BPRS0"], ["BPRE0", "BPRF0"], ["BPRE0", "BPRD0"], ["BPRE0", "BPRI0"],
	["BPGE0", "BPGF0"], ["BPGE0", "BPGD0"], ["BPGE0", "BPGI0"],
]
## The fourth letter of the game code. Japanese ("J") has another text encoding and save layout: it is never offered.
const LANGUAGES := {"E": "en", "S": "es", "F": "fr", "D": "de", "I": "it"}
const FAMILIES := ["BPE", "BPR", "BPG"] # Emerald, FireRed, LeafGreen: three different games

## Settings > My game > Each player in their own language: the two play TOGETHER, each on their own copy. A scene of two languages needs
## the script tables (lua/data/<id>/), which only FireRed and LeafGreen have.
const MIX_FAMILIES := ["BPR", "BPG"]
## Pairs of languages that two games played together on the test bench, both ways round (who hosts), as code and revision. Written from
## the bench's table of runs, never by hand: a test holds the two together. The bench plays stretches of the story, not a whole game, so the
## option still says it is on trial. A pair that can mix and is not listed is let through too. (PROVEN above is for a saved game carried
## over and says nothing about playing together.)
const PROVEN_TOGETHER: Array = [
	["BPRE0", "BPRS0"], ["BPRE0", "BPRF0"], ["BPRE0", "BPRD0"], ["BPRE0", "BPRI0"], ["BPRS0", "BPRF0"],
	["BPRS0", "BPRD0"], ["BPRS0", "BPRI0"], ["BPRF0", "BPRD0"], ["BPRF0", "BPRI0"], ["BPRD0", "BPRI0"],
	["BPGE0", "BPGS0"], ["BPGE0", "BPGF0"], ["BPGE0", "BPGD0"], ["BPGE0", "BPGI0"], ["BPGS0", "BPGF0"],
	["BPGS0", "BPGD0"], ["BPGS0", "BPGI0"], ["BPGF0", "BPGD0"], ["BPGF0", "BPGI0"], ["BPGD0", "BPGI0"],
]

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


## Two originals that are the same game in two languages
static func two_languages(a: Dictionary, b: Dictionary) -> bool:
	return not a.is_empty() and not b.is_empty() and str(a.code).substr(0, 3) == str(b.code).substr(0, 3) and str(a.code).substr(3) != str(b.code).substr(3)


## Which copy a join of the host's game `game` (a sha1) plays when the answer is not simply "the same file":
## {"sha1": this device's copy} when both have the option and the two languages can play together,
## {"why": "off_here" | "off_there" | "pair"} when one side has it on and something keeps them apart (why_text says it; it matters only
## when this device lacks the host's exact file), {} for everything the app already does (both off, another game or revision, a hack).
## `have`: the games this device can play; `mine` / `theirs`: the option here and on the host; `prefer`: the copies tried first.
static func join_copy(game: String, have: Array, mine: bool, theirs: bool, prefer: Array) -> Dictionary:
	var host := original(game)
	var others := have.filter(func(s: String) -> bool: return two_languages(host, original(s)))
	if others.is_empty() or not (mine or theirs):
		return {}
	if not MIX_FAMILIES.has(str(host.code).substr(0, 3)):
		return {"why": "pair"}
	if not (mine and theirs):
		return {"why": "off_here" if theirs else "off_there"}
	for s: String in prefer + [game]:
		if others.has(s):
			return {"sha1": s}
		if s == game and have.has(game):
			return {} # the host's own file, held here: the join as it always was
	var key := func(s: String) -> String:
		var r := original(s)
		return "%d%d%02d" % [0 if proven_together(host, r) else 1, LANGUAGES.keys().find(str(r.code).substr(3)), int(r.revision)]
	others.sort_custom(func(a: String, b: String) -> bool: return key.call(a) < key.call(b))
	return {"sha1": others[0]}


static func proven_together(a: Dictionary, b: Dictionary) -> bool:
	var x := str(a.code) + str(a.revision)
	var y := str(b.code) + str(b.revision)
	return PROVEN_TOGETHER.any(func(p: Array) -> bool: return p.has(x) and p.has(y) and x != y)


## What the player does about join_copy's {"why"}; "" for none
static func why_text(why: String) -> String:
	match why:
		"off_here":
			return Lang.t("Your partner's game is in another language. Turn on \"Each player in their own language\" on this device (Settings > My game), then join again.")
		"off_there":
			return Lang.t("Your partner's game is in another language. Your partner has to turn on \"Each player in their own language\" on their device (Settings > My game). If it is not there, they need to update Tetherwalk.")
		"pair":
			return Lang.t("These two languages can't play together yet. Use the same game language on both devices.")
	return ""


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
