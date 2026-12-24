# SPDX-License-Identifier: GPL-3.0-or-later

## ("Copy the pair's game" on the first "Play alone") by slot KIND instead of slot number. The dialog looks at slot 1 and
## slot 2 only; with six game slots (slot_store.gd) the pair's game is any slot of kind "together" that holds a saved game, and the player's own
## game goes to a slot of kind "alone". This file decides which two slots and does the copy; main.gd only asks and plays.
## 
##   offer  {} when there is nothing to offer, else {"from": n, "to": m}
##              - nothing to offer when an alone slot has been started (its battery file exists: mGBA makes it the first time it runs);
##              - from = the together slot with a saved game, the most recently saved first (a tie: the lower number);
##              - to   = an alone slot with no file yet (a configured, empty one first), else the free number SlotStore.free_slot(alone) gives
##                       (2 first, so an older build reads it too); 0 = the slots are full, nothing is offered.
##   offer(..., target)  the player picked the alone slot `target` (the slot list before "Play alone"): {"from", "to": target} when that slot
##            holds no game and is not a together slot, and a together slot has a saved game; {} otherwise. Other alone slots do not matter.
##   apply  the save of `from` is copied into `to` (atomic write, `from` only read) and `to` gets a record of kind alone from `from`'s:
##            values (pair-only options dropped), preset, profile, cheat switch and seed flag; not the cheat log or run data. "" or a reason.
extends RefCounted

const Portal := preload("res://portal.gd")
const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")


static func offer(store: SlotStore, lib: RomLibrary, sha1: String, cfg: ConfigFile = null, target := 0) -> Dictionary:
	if not SlotStore.sha_ok(sha1):
		return {}
	var rec: Dictionary = store.load_store(sha1, cfg).slots
	if target != 0:
		return _offer_to(rec, lib, sha1, target)
	var from := 0
	var newest := -1
	var empty_alone := 0
	for n in range(1, RomLibrary.MAX_SLOTS + 1):
		var r: Dictionary = rec.get(str(n), {})
		var kind: String = r.get("kind", SlotStore.legacy_kind(n)) if not r.is_empty() else ""
		if kind == SlotStore.KIND_ALONE:
			if FileAccess.file_exists(lib.save_path(sha1, n)) or lib.slot_has_game(sha1, n):
				return {} # the player's own game has been started: nothing to start from
			if empty_alone == 0:
				empty_alone = n
		elif kind == SlotStore.KIND_TOGETHER:
			var info := lib.save_info(sha1, n)
			if info.saved and int(info.time) > newest:
				newest = int(info.time)
				from = n
	if from == 0:
		return {}
	var to := empty_alone if empty_alone != 0 else store.free_slot(sha1, SlotStore.KIND_ALONE, cfg)
	return {} if to == 0 else {"from": from, "to": to}


# The copy into the alone slot the player picked
static func _offer_to(rec: Dictionary, lib: RomLibrary, sha1: String, target: int) -> Dictionary:
	if not RomLibrary.slot_ok(target):
		return {}
	var t: Dictionary = rec.get(str(target), {})
	if str(t.get("kind", SlotStore.KIND_ALONE)) != SlotStore.KIND_ALONE or FileAccess.file_exists(lib.save_path(sha1, target)) or lib.slot_has_game(sha1, target):
		return {}
	var from := 0
	var newest := -1
	for n in range(1, RomLibrary.MAX_SLOTS + 1):
		var r: Dictionary = rec.get(str(n), {})
		if n == target or r.is_empty() or str(r.get("kind", SlotStore.legacy_kind(n))) != SlotStore.KIND_TOGETHER:
			continue
		var info := lib.save_info(sha1, n)
		if info.saved and int(info.time) > newest:
			newest = int(info.time)
			from = n
	return {} if from == 0 else {"from": from, "to": target}


static func apply(store: SlotStore, lib: RomLibrary, sha1: String, plan: Dictionary, cfg: ConfigFile = null) -> String:
	var from := int(plan.get("from", 0))
	var to := int(plan.get("to", 0))
	if not SlotStore.sha_ok(sha1) or not RomLibrary.slot_ok(from) or not RomLibrary.slot_ok(to) or from == to:
		return "bad_request"
	var data := FileAccess.get_file_as_bytes(lib.save_path(sha1, from))
	if data.is_empty():
		return "nothing"
	if lib.slot_has_game(sha1, to):
		return "has_game"
	# the record first (a slot with files and no record would only be adopted from the old cfg section), then the file
	var src: Dictionary = store.get_slot(sha1, from, cfg)
	if store.exists(sha1, to, cfg):
		var why := store.copy_settings(sha1, from, to, cfg) # keeps the slot's own kind, drops pair-only options when it is alone
		if why != "":
			return why
	elif not src.is_empty():
		var made := store.create(sha1, SlotStore.KIND_ALONE, to, src.get("settings", {}), {"preset": src.get("preset", ""), "profile": src.get("profile", ""),
			"cheats_activated": src.get("cheats_activated", false), "seed_random": src.get("seed_random", true)}, cfg)
		if made.has("error"):
			return made.error
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	if Portal.write_atomic(lib.save_path(sha1, to), data) != OK:
		return "cannot_write"
	lib.copy_diary(lib.diary_path(sha1, from), lib.diary_path(sha1, to))
	return ""
