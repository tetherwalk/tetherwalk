# SPDX-License-Identifier: GPL-3.0-or-later

## Modified games: a version of a supported game whose content the app does not know (a ROM with a known game code, or a patch over
## a supported original whose result matches nothing). The player plays them alone on the plain core: no script is ever loaded into
## them (screens/modified_play.gd). One whose image the check accepts (mod_check.gd: level A) may also be played together, through the
## clean games' own screens. On disk:
##   user://mods/<sha1>.gba   the app's copy of the image (the patched result, for a patch); the player's files are only read
##   user://mods/<sha1>.cfg   the entry: name, game code, the original it was patched from ("" for a ROM), the check's verdict
##   <saves>/modified/<sha1>/<sha1>.sav   its own save, in a folder of its own, so it never meets a known game's (the other save
##                                        places of a game played together lie beside it, and before-coop*/ hold the copies made then)
## The image's sha1 is the entry's identity: the same file added twice is one entry.
extends RefCounted

const RomLibrary := preload("res://rom_library.gd")
const RomHacks := preload("res://rom_hacks.gd")
const Apply := preload("res://patch_apply.gd")
const Portal := preload("res://portal.gd")
const SlotStore := preload("res://slot_store.gd")
const PlayTime := preload("res://play_time.gd")
const SavePeek := preload("res://save_peek.gd")
const Lang := preload("res://lang.gd")
const ModCheck := preload("res://mod_check.gd")
const FileGuess := preload("res://file_guess.gd")
const BuildInfo := preload("res://build_info.gd")
const Self := preload("res://modified_library.gd")

const MAX_ROM := 33554432 # 32 MiB, the largest GBA cartridge
const MAX_PATCH := 67108864
const HEADER := 0xC0

var lib # RomLibrary: its folders decide ours
var offered: Array = RomLibrary.offered() # the originals whose game codes are accepted (tests swap it)
var checker: Callable = ModCheck.check_image # what judges an image; runs on a worker thread (tests swap it)
var running := Callable() # true while a game or a room is open on this device (the screen sets it)

signal checked(sha1: String) # a verdict asked for with check_later is in (or could not be had)

var _jobs := {} # sha1 -> the worker's task id
var _failed := {} # sha1 -> true: not asked again in this run


func _init(library) -> void:
	lib = library


# ---- the check: whether a modified game may be played together --------------------------------

## The stored verdict of an entry, {level, why, record}; {} when it has none yet or its manifest changed since
func verdict(sha1: String) -> Dictionary:
	return ModCheck.stored(_cfg_path(sha1)) if exists(sha1) else {}


func full_coop(sha1: String) -> bool:
	return lib.modified_record(sha1) != ""


## A version that may be played together only on trial (level B): the player is asked once before it starts
func on_trial(sha1: String) -> bool:
	var v := verdict(sha1)
	return str(v.get("level", "")) == "B" and ModCheck.RECORDS.has(v.get("record", ""))


## Keeps the player's yes to a trial in the entry; a new verdict drops it. "" or the sentence why it could not be kept
func accept_trial(sha1: String) -> String:
	var cfg := ConfigFile.new()
	if on_trial(sha1) and cfg.load(_cfg_path(sha1)) == OK:
		cfg.set_value("coop", "trial", true)
		if cfg.has_section_key("coop", "kept"): # the question promises a copy: one from an earlier trial may be weeks old
			cfg.set_value("coop", "copies", _copies(cfg))
			cfg.erase_section_key("coop", "kept")
		if Portal.save_cfg(cfg, _cfg_path(sha1)) == OK:
			DirAccess.make_dir_recursive_absolute(saves(sha1).saves_dir)
			return ""
	return Lang.t("Your answer could not be saved, so playing together did not start.")


## The last try at playing together ended on the client's self-test (lua/lib/selftest.lua). Kept with the app's version, so another
## version forgets it; so does a new verdict (_finish)
func try_failed(sha1: String) -> bool:
	var cfg := ConfigFile.new()
	return not verdict(sha1).is_empty() and cfg.load(_cfg_path(sha1)) == OK and str(cfg.get_value("coop", "failed", "")) == _app_version()


## What the client's status says about that test, "failed" or "passed". True when the entry changed.
func note_selftest(sha1: String, state: String) -> bool:
	var cfg := ConfigFile.new()
	var failed := state == "failed"
	if not (failed or state == "passed") or failed == try_failed(sha1) or not exists(sha1) or cfg.load(_cfg_path(sha1)) != OK:
		return false
	if failed:
		cfg.set_value("coop", "failed", _app_version())
	else:
		cfg.erase_section_key("coop", "failed") # there: try_failed said so
	return Portal.save_cfg(cfg, _cfg_path(sha1)) == OK


static func _app_version() -> String:
	var b := BuildInfo.info()
	return "%d %s" % [b.build, b.hash]


func checking(sha1: String) -> bool:
	return _jobs.has(sha1)


## THE place that says whether a modified game may be played together. "" opens co-op; anything else is the one sentence the
## player reads.
func coop_block(sha1: String) -> String:
	return "" if full_coop(sha1) else coop_line(sha1)


## The sentence under an entry, whatever it may do
func coop_line(sha1: String) -> String:
	var line := _coop_line(sha1)
	# a Radical Red that will not play together: how to get the one that does
	if is_radical(sha1) and not full_coop(sha1) and not on_trial(sha1) and not checking(sha1):
		line += "\n\n" + FileGuess.sentence("radical_red")
	return line


## The player's file is a Radical Red that is not the official one (the official one is never an entry here)
func is_radical(sha1: String) -> bool:
	var cfg := ConfigFile.new()
	return cfg.load(_cfg_path(sha1)) == OK and cfg.get_value("game", "radical", false) == true


func _coop_line(sha1: String) -> String:
	if full_coop(sha1) or on_trial(sha1):
		if try_failed(sha1):
			return Lang.t("The last try at playing together stopped because this game behaved differently. You can try again.")
	if on_trial(sha1):
		return Lang.t("This version changes how the game works inside. You can try playing it together; both players need the same file.")
	if full_coop(sha1):
		return Lang.t("You can play this game together. Both players need the same file.")
	match str(verdict(sha1).get("level", "")):
		"C":
			return Lang.t("This version changes parts of the game that playing together needs.")
		"S":
			return Lang.t("This version changes too much of the game to play it together.")
		"R":
			return Lang.t("Playing together does not work with the game this version is made from.")
	if checking(sha1):
		return Lang.t("Checking whether you can play it together...")
	return Lang.t("The app could not check this version, so you play it alone.")


## The entries that may be played together: [{sha1, name, ...}]
func together() -> Array:
	return list().filter(func(e): return full_coop(e.sha1))


## Runs on a worker thread: reads the app's copy, checks it is still that image and asks the checker. {} when it could not be judged.
static func judge(path: String, sha1: String, how: Callable) -> Dictionary:
	var data := FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()
	if data.is_empty() or RomLibrary.sha1_of(data) != sha1:
		return {}
	var got: Variant = how.call(data)
	if not (got is Dictionary) or not got.has("level"):
		return {}
	# the checker names the record it judged against (a hack's, not the header's, for a changed hack)
	var record := str(got.get("record", ""))
	return {"level": str(got.level), "why": str(got.get("why", "")), "record": record if record != "" else ModCheck.record_of(data)}


## Asks for the verdict of an entry that has none (or a stale one), off the main thread; `checked` answers
func check_later(sha1: String) -> void:
	if _jobs.has(sha1) or _failed.has(sha1) or not exists(sha1) or not verdict(sha1).is_empty():
		return
	var path := image_path(sha1)
	var how := checker
	var out := {}
	_jobs[sha1] = WorkerThreadPool.add_task(func():
		out.merge(Self.judge(path, sha1, how))
		_finish.call_deferred(sha1, out))


func _finish(sha1: String, answer: Dictionary) -> void:
	WorkerThreadPool.wait_for_task_completion(_jobs[sha1])
	_jobs.erase(sha1)
	var cfg := ConfigFile.new()
	if answer.is_empty() or not exists(sha1) or cfg.load(_cfg_path(sha1)) != OK:
		_failed[sha1] = true
	else:
		if cfg.has_section_key("coop", "trial"): # asked again about a new verdict
			cfg.erase_section_key("coop", "trial")
		if cfg.has_section_key("coop", "failed"): # a new check: the last try says nothing about it
			cfg.erase_section_key("coop", "failed")
		for k in ["level", "why", "record"]:
			cfg.set_value("coop", k, answer[k])
		cfg.set_value("coop", "manifest", ModCheck.stamp(answer.record))
		if Portal.save_cfg(cfg, _cfg_path(sha1)) != OK:
			_failed[sha1] = true
		elif full_coop(sha1):
			DirAccess.make_dir_recursive_absolute(saves(sha1).saves_dir) # the clean games' screens write here without making it
	checked.emit(sha1)


# How many copies before-coop/, before-coop-2/... hold (an entry from before they were counted has the first one)
static func _copies(cfg: ConfigFile) -> int:
	return int(cfg.get_value("coop", "copies", 1 if cfg.get_value("coop", "kept", false) == true else 0))


## Before the client starts on a modified game: its copy is whole, and the first such start with a saved game (again after each yes to
## a trial) keeps a copy of every saved place in before-coop/, the next in before-coop-2/, never pruned or written over.
## {"copied": bool} or {"error": sentence}.
func before_coop(sha1: String) -> Dictionary:
	var got := image(sha1)
	if got.has("error"):
		return got
	var own := saves(sha1)
	DirAccess.make_dir_recursive_absolute(own.saves_dir)
	var cfg := ConfigFile.new()
	if cfg.load(_cfg_path(sha1)) != OK:
		return {"error": Lang.t("Could not keep a copy of your saved game, so playing together did not start. Your saved game is as it was. Free some space and try again.")}
	if cfg.get_value("coop", "kept", false) == true:
		return {"copied": false}
	var copied := false
	var n := _copies(cfg)
	var to := ""
	while to == "" or DirAccess.dir_exists_absolute(to): # deleted and added again, it counts from the start: a folder left is kept
		n += 1
		to = str(own.saves_dir).path_join("before-coop" if n == 1 else "before-coop-%d" % n)
	for slot in range(1, RomLibrary.MAX_SLOTS + 1):
		var busy: bool = own.save_busy(sha1, slot) # there, but it cannot be read now: not "no saved game"
		if not busy and not own.save_info(sha1, slot).saved:
			continue
		DirAccess.make_dir_recursive_absolute(to)
		var from: String = own.save_path(sha1, slot)
		var data := PackedByteArray() if busy else FileAccess.get_file_as_bytes(from)
		if data.is_empty() or Portal.write_atomic(to.path_join(from.get_file()), data) != OK: # an unreadable save is no copy
			_drop_copy(to)
			return {"error": Lang.t("Could not keep a copy of your saved game, so playing together did not start. Your saved game is as it was. Free some space and try again.")}
		copied = true
	if copied:
		cfg.set_value("coop", "kept", true)
		cfg.set_value("coop", "copies", n)
		if Portal.save_cfg(cfg, _cfg_path(sha1)) != OK:
			_drop_copy(to)
			return {"error": Lang.t("Could not keep a copy of your saved game, so playing together did not start. Your saved game is as it was. Free some space and try again.")}
	return {"copied": copied}


# A copy that could not be finished: the folder this try made goes, so trying again does not leave one more each time
func _drop_copy(folder: String) -> void:
	for f in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(f))
	DirAccess.remove_absolute(folder)


## The copies of the saved places (before_coop's, and those restore_copy keeps), the newest first:
## [{"name": folder, "time": unix, "places": [{"slot": int, "file": path, "minutes": played or -1, "team": sentence or ""}]}]
func copies(sha1: String) -> Array:
	var found: Array = []
	var dir := str(saves(sha1).saves_dir)
	if not DirAccess.dir_exists_absolute(dir):
		return found
	var game: String = lib.modified_record(sha1)
	for folder in DirAccess.get_directories_at(dir):
		if folder != "before-coop" and not (folder.begins_with("before-coop-") and folder.trim_prefix("before-coop-").is_valid_int()):
			continue
		var places: Array = []
		var time := 0
		for slot in range(1, RomLibrary.MAX_SLOTS + 1):
			var file := dir.path_join(folder).path_join(str(lib.save_path(sha1, slot)).get_file())
			if not FileAccess.file_exists(file):
				continue
			time = maxi(time, FileAccess.get_modified_time(file))
			places.append({"slot": slot, "file": file, "minutes": PlayTime.of_file(file), "team": SavePeek.text(SavePeek.of_file(file, game))})
		if not places.is_empty():
			found.append({"name": folder, "time": time, "places": places})
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.time != b.time:
			return a.time > b.time
		return str(a.name).naturalnocasecmp_to(str(b.name)) > 0)
	return found


## Puts every saved place of one copy back. The saves of now go to a new before-coop-N folder first (so this can be undone from the
## same list), and each place's checkpoints and records to the app's backups, as for an imported save (rom_library.gd import_save).
## All places change together or none does; no copy is ever removed. "" or the sentence to show.
func restore_copy(sha1: String, name: String) -> String:
	if running.is_valid() and running.call() == true:
		return Lang.t("A save cannot be put back while a game or a room is open on this device.")
	var cannot := Lang.t("This copy could not be read or written. Your saved games are as they were.")
	var picked := {}
	for c: Dictionary in copies(sha1):
		if c.name == name:
			picked = c
	if picked.is_empty():
		return cannot
	var wanted := {} # slot -> the copy's bytes
	var now := {} # slot -> the present save, when it holds a game
	for place: Dictionary in picked.places:
		var slot: int = place.slot
		var data := FileAccess.get_file_as_bytes(place.file)
		if not RomLibrary.holds_game(data) or lib.save_busy(sha1, slot):
			return cannot
		wanted[slot] = data
		var present := FileAccess.get_file_as_bytes(lib.save_path(sha1, slot))
		if RomLibrary.holds_game(present):
			now[slot] = present
	var moves: Array = []
	var good := true
	for slot: int in wanted:
		var save: String = lib.save_path(sha1, slot)
		var staged := save + RomLibrary.RESTORING
		if Portal.write_atomic(staged, wanted[slot]) != OK:
			good = false
			break
		moves.append([staged, save])
		moves.append(["", lib.checkpoints_path(sha1, slot)])
	var kept := "" # the new copy of the saves of now
	if good and not now.is_empty():
		var dir := str(saves(sha1).saves_dir)
		var n := 1
		kept = dir.path_join("before-coop")
		while DirAccess.dir_exists_absolute(kept):
			n += 1
			kept = dir.path_join("before-coop-%d" % n)
		good = DirAccess.make_dir_recursive_absolute(kept) == OK
		for slot: int in now:
			good = good and Portal.write_atomic(kept.path_join(str(lib.save_path(sha1, slot)).get_file()), now[slot]) == OK
	var trashed: Array = []
	for slot: int in wanted:
		if not good:
			break
		lib._last_trash = ""
		good = lib._trash_game(sha1, slot, false)
		if lib._last_trash != "":
			trashed.append(lib._last_trash)
	if good:
		good = lib._swap_in(moves, Callable())
	if not good:
		for move: Array in moves:
			if move[0] != "":
				DirAccess.remove_absolute(move[0])
		for folder: String in trashed: # the places still hold those games
			RomLibrary._remove_tree(folder)
		if kept != "":
			_drop_copy(kept)
		return cannot
	var store := SlotStore.new(lib)
	for slot: int in wanted:
		lib._prune_names(lib.slot_backups_dir(sha1, slot), "", true)
		store._restored(sha1, slot, "", null) # played time noted as copied elsewhere cannot be above the save's own
	return ""


func root() -> String:
	return str(lib.dir).get_base_dir().path_join("mods")


func image_path(sha1: String) -> String:
	return root().path_join(sha1 + ".gba")


func _cfg_path(sha1: String) -> String:
	return root().path_join(sha1 + ".cfg")


func exists(sha1: String) -> bool:
	return sha1.length() == 40 and sha1.is_valid_hex_number() and FileAccess.file_exists(_cfg_path(sha1))


func _codes() -> Array:
	return offered.map(func(r): return r.code)


# A hash the app already knows (a dump or a hack of its lists) keeps today's answer: it is not a modification of unknown content
static func _known(sha1: String) -> bool:
	return RomLibrary.SUPPORTED.any(func(r): return r.sha1 == sha1) or RomHacks.HACKS.any(func(h): return h.sha1 == sha1)


## What an image is: "" a modified game, "other" another cartridge, "too_large", "damaged", or "known".
func check(data: PackedByteArray) -> String:
	if data.size() < HEADER or not _codes().has(RomLibrary.header(data).code):
		return "other"
	if data.size() > MAX_ROM:
		return "too_large"
	if data.size() < RomLibrary.SIZE or data[0xB2] != 0x96: # 0x96 is the fixed byte of every GBA header
		return "damaged"
	return "known" if _known(RomLibrary.sha1_of(data)) else ""


## Takes a picked ROM file. {"sha1", "new"} or {"reason": "other" | "known" | "too_large" | "damaged" | "unreadable" | "save_failed"}.
## Nothing is written unless the file is a modified game.
func import_rom(path: String, name: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"reason": "unreadable"}
	var length := f.get_length()
	var head := f.get_buffer(HEADER)
	if head.size() < HEADER or not _codes().has(RomLibrary.header(head).code):
		return {"reason": "other"}
	if length > MAX_ROM: # never read a huge file into memory
		return {"reason": "too_large"}
	f.seek(0)
	var data := f.get_buffer(MAX_ROM)
	f.close()
	var why := check(data)
	return {"reason": why} if why != "" else keep(data, name, "")


## The modified games a patch gives over the originals in the library: [{"base" (sha1), "base_name", "data"}]. Writes nothing. A UPS or
## BPS patch fits one original only (its checksums); an IPS patch carries none and may fit several, so the player is asked.
func patch_candidates(path: String) -> Array:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() > MAX_PATCH:
		return []
	var patch := f.get_buffer(MAX_PATCH)
	f.close()
	var out: Array = []
	for r in lib.list():
		var record := offered.filter(func(o): return o.sha1 == r.sha1)
		if record.is_empty():
			continue
		var rf := FileAccess.open(lib.rom_path(r.sha1), FileAccess.READ)
		if rf == null:
			continue
		var rom := rf.get_buffer(RomLibrary.SIZE + 1)
		rf.close()
		if RomLibrary.sha1_of(rom) != r.sha1:
			continue
		var made := Apply.apply(rom, patch)
		if made.has("data") and check(made.data) == "":
			out.append({"base": r.sha1, "base_name": str(record[0].name), "data": made.data})
	return out


## Stores a modified image. An entry that is already there keeps its name; a damaged copy is written again.
func keep(data: PackedByteArray, name: String, base: String) -> Dictionary:
	var sha1 := RomLibrary.sha1_of(data)
	var fresh: bool = str(entry(sha1).get("name", "")) == "" # none yet, or one that can no longer be read: written again
	DirAccess.make_dir_recursive_absolute(root())
	var path := image_path(sha1)
	var whole := FileAccess.file_exists(path) and RomLibrary.sha1_of(FileAccess.get_file_as_bytes(path)) == sha1
	if not whole and Portal.write_atomic(path, data) != OK:
		return {"reason": "save_failed"}
	if fresh:
		var cfg := ConfigFile.new()
		var clean := SlotStore.clean_name(name)
		cfg.set_value("game", "name", _own_name(clean if clean != "" else Lang.t("Modified game"), sha1))
		cfg.set_value("game", "code", RomLibrary.header(data).code)
		cfg.set_value("game", "base", base)
		if FileGuess.radical_red(data):
			cfg.set_value("game", "radical", true)
		if Portal.save_cfg(cfg, _cfg_path(sha1)) != OK:
			if not exists(sha1):
				DirAccess.remove_absolute(path)
			return {"reason": "save_failed"}
	_failed.erase(sha1) # added again: a check that got no answer is asked again
	return {"sha1": sha1, "new": fresh}


## The name for a new entry: two versions of one mod often come as files with the same name, and the list must tell them apart.
func _own_name(name: String, sha1: String) -> String:
	var taken := {}
	for e in list():
		if e.sha1 != sha1:
			taken[str(e.name).to_lower()] = true
	var out := name
	var n := 2
	while taken.has(out.to_lower()):
		var tail := " (%d)" % n
		out = name.left(SlotStore.NAME_MAX - tail.length()).strip_edges() + tail
		n += 1
	return out


## Every entry, newest first: {sha1, name, code, base, time}.
func list() -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(root()):
		return out
	for file in DirAccess.get_files_at(root()):
		if file.length() != 44 or not file.ends_with(".cfg"):
			continue
		var e := entry(file.get_basename())
		if not e.is_empty():
			out.append(e)
	out.sort_custom(func(a, b): return a.time > b.time)
	return out


func entry(sha1: String) -> Dictionary:
	var cfg := ConfigFile.new()
	if not exists(sha1) or cfg.load(_cfg_path(sha1)) != OK:
		return {}
	return {"sha1": sha1, "name": str(cfg.get_value("game", "name", "")), "code": str(cfg.get_value("game", "code", "")),
		"base": str(cfg.get_value("game", "base", "")), "time": FileAccess.get_modified_time(image_path(sha1)) if FileAccess.file_exists(image_path(sha1)) else 0}


## The image to run, checked against its identity: {"data"} or {"error"}.
func image(sha1: String) -> Dictionary:
	var data := FileAccess.get_file_as_bytes(image_path(sha1)) if exists(sha1) and FileAccess.file_exists(image_path(sha1)) else PackedByteArray()
	if data.is_empty() or RomLibrary.sha1_of(data) != sha1:
		return {"error": Lang.t("The app's copy of this game is damaged. Add the file again.")}
	return {"data": data}


func rename(sha1: String, name: String) -> bool:
	var cfg := ConfigFile.new()
	var clean := SlotStore.clean_name(name)
	if clean == "" or not exists(sha1) or cfg.load(_cfg_path(sha1)) != OK:
		return false
	cfg.set_value("game", "name", clean)
	return Portal.save_cfg(cfg, _cfg_path(sha1)) == OK


## Removes the entry, the app's copy and the picture. The save stays, as with any game.
func delete(sha1: String) -> void:
	if not exists(sha1):
		return
	DirAccess.remove_absolute(_cfg_path(sha1))
	DirAccess.remove_absolute(image_path(sha1))
	DirAccess.remove_absolute(lib.cover_path(sha1))


## The library logic (save path, rotating copies) over this entry's own folders
func saves(sha1: String) -> RomLibrary:
	var own := RomLibrary.new()
	own.modified_saves = false
	own.saves_dir = str(lib.saves_dir).path_join("modified").path_join(sha1)
	own.backups_dir = str(lib.backups_dir).path_join("modified")
	return own


func save_path(sha1: String) -> String:
	return saves(sha1).save_path(sha1)


func has_game(sha1: String) -> bool:
	return saves(sha1).save_info(sha1).saved


## The other entries of the same game whose save could follow to `sha1` (a new version of a modification), newest first; none once
## `sha1` has a game of its own.
func carry_candidates(sha1: String) -> Array:
	var me := entry(sha1)
	if me.is_empty() or has_game(sha1):
		return []
	return list().filter(func(e): return e.sha1 != sha1 and e.code == me.code and has_game(e.sha1))


## Copies `from`'s save to `to` after keeping a copy beside the old one (.bak). "" or a reason.
func carry_save(from: String, to: String) -> String:
	var failed := Lang.t("Could not carry the saved game over. The old saved game is still there.")
	if not exists(to) or not has_game(from) or has_game(to):
		return failed
	var data := FileAccess.get_file_as_bytes(save_path(from))
	if Portal.write_atomic(save_path(from) + ".bak", data) != OK:
		return failed
	DirAccess.make_dir_recursive_absolute(save_path(to).get_base_dir())
	return "" if Portal.write_atomic(save_path(to), data) == OK else failed
