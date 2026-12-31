# SPDX-License-Identifier: GPL-3.0-or-later

## The slot store. A game (one ROM or patched hack image, named by
## its sha1) has up to RomLibrary.MAX_SLOTS (6) game slots. Each slot is one run: a battery save, its checkpoints and its own configuration.
## The configuration lives in one sidecar per game, saves/<sha1>.slots.json, written atomically; the saves and checkpoints keep the names
## rom_library.gd gives them (slot 1 ".sav", slot 2 ".solo.sav", 3 and up ".sN.sav").
## 
## A slot's kind ("together" or "alone") is fixed when the slot is created. It decides whether the pair-only options are offered; the slot
## number does not: any place takes either kind. Only a slot with NO record (files from a build before kinds existed) is read
## by number, through legacy_kind: an older build reads slot 1 as together and slot 2 as alone.
## 
## Migration is lazy and non-destructive. The first time a game's store is loaded without a sidecar, the slots that have files (a save or
## checkpoints) are created from the device's [settings] (slot 1, together) and [settings_solo] (slot 2, alone) sections of portal.cfg.
## portal.cfg, those sections, the saves and the checkpoints are only read, never changed: an older build keeps working on them.
## A slot with files and no record (saves put back by hand, a downgrade that played a new slot, a damaged sidecar) is adopted the same way.
## 
## This file knows nothing of the catalog: a slot record keeps the values as the cfg section held them. Reading them into Settings is done by settings.gd.
## Whole numbers come back from JSON as ints (JSON does not tell 3 from 3.0): a reader coerces to its catalog entry's type.
extends RefCounted

const Portal := preload("res://portal.gd")
const Settings := preload("res://settings.gd")
const RomLibrary := preload("res://rom_library.gd")
const Lang := preload("res://lang.gd")
const PlayTime := preload("res://play_time.gd")

const FORMAT := 1 # bumps stay additive: unknown fields of a record or of the file are kept as they are on every write
const SUFFIX := ".slots.json"
const KIND_TOGETHER := "together"
const KIND_ALONE := "alone"
const KINDS: Array = [KIND_TOGETHER, KIND_ALONE]
# What update never changes: who the record is
const IDENTITY: Array = ["slot", "kind", "created"]
# The record fields a cfg section keeps beside the catalog values (settings.gd load_from / save_to)
const SECTION_FIELDS: Array = ["preset", "profile", "cheats_activated", "cheats_log"]
# Keys in a slot's settings that belong to one room, not to the configuration: dropped when a configuration is copied or restarted
const ROOM_KEYS: Array = ["rnd_room"]
# The type of each field this version reads. One of another type (a damaged or hand-edited file) is dropped, and its reader takes the default.
const FIELD_TYPES := {"created": TYPE_INT, "updated": TYPE_INT, "played": TYPE_INT, "origin": TYPE_STRING, "preset": TYPE_STRING, "profile": TYPE_STRING,
	"name": TYPE_STRING, "partner": TYPE_STRING, "role": TYPE_STRING, "pair": TYPE_STRING, "find": TYPE_STRING, "hack_config": TYPE_STRING, "hack_mode": TYPE_STRING,
	"cheats_activated": TYPE_BOOL, "seed_random": TYPE_BOOL, "alone_ok": TYPE_BOOL, "addr": TYPE_STRING, "hotspot": TYPE_BOOL,
	"repaired": TYPE_BOOL, "recovered": TYPE_BOOL, "provisional": TYPE_BOOL, "reset": TYPE_INT, "copied": TYPE_INT, "cheats_log": TYPE_ARRAY, "settings": TYPE_DICTIONARY}
# A name (a slot's "name", its "partner") is at most NAME_MAX characters: letters of any language, digits, spaces and NAME_PUNCT. clean_name and
# name_problem are the one place the rules live, for what the player types and for what the other device sends.
const NAME_MAX := 24
const UNCOPIED_MIN := 120 # minutes of play with no exported copy before a card says so
const NAME_PUNCT := ".,'-_!?&():"
const MARK_RANGES: Array = [[0x0300, 0x036F], [0x0591, 0x05C7], [0x064B, 0x065F], [0x0900, 0x0DFF], [0x0E31, 0x0E3A], [0x0E47, 0x0E4E], [0x3099, 0x309A],
	[0x1AB0, 0x1AFF], [0x1DC0, 0x1DFF]] # the accents and vowel signs that follow a letter; never the emoji joiners or selectors
const DIGIT_STARTS: Array = [0x30, 0x660, 0x6F0, 0x966, 0xFF10] # the first digit of ASCII, Arabic-Indic, Persian, Devanagari and full-width digits

var lib: RomLibrary


func _init(library: RomLibrary) -> void:
	lib = library


## The games whose record file could not be read since the app opened: slot_screen.gd says it until the player dismisses it
static var damaged := {}


static func sha_ok(sha1: String) -> bool:
	return sha1.length() == 40 and sha1.is_valid_hex_number(false) # never build a path from anything but a hash


func sidecar_path(sha1: String) -> String:
	return lib.saves_dir.path_join(sha1 + SUFFIX)


## The kind a slot number had before kinds existed: 1 together, 2 alone. The fallback for a slot with no record (or a record with no valid
## kind) ONLY: a record's own kind always wins.
static func legacy_kind(slot: int) -> String:
	return KIND_ALONE if slot == RomLibrary.SLOT_ALONE else KIND_TOGETHER


# ---------------------------------------------------------------------------------------------------------------------------------
# Reading

## The whole store of a game: {"format", "sha1", "slots": {"1": record, ...}}. Migrates or adopts what has files and no record (see the
## header; `cfg` is portal.cfg as loaded, null for "no legacy settings": adopted slots then start from the defaults). Writes the sidecar
## only when it changed something; when it cannot, the store is still returned (and tried again next time).
func load_store(sha1: String, cfg: ConfigFile = null) -> Dictionary:
	var store := _empty(sha1)
	if not sha_ok(sha1):
		return store
	var path := sidecar_path(sha1)
	var fresh := true
	if FileAccess.file_exists(path) and FileAccess.open(path, FileAccess.READ) != null: # one that cannot be opened is not a damaged one: it stays
		var read := _read(path)
		if read.is_empty():
			DirAccess.rename_absolute(path, path + ".bad") # kept for support, never read again; the slots are rebuilt from their files
			damaged[sha1] = true
		else:
			store = read
			fresh = false
	var changed := false
	if not store.has(Settings.SIBLINGS_MARK): # once: a "same" stored by the old default goes (settings.gd migrate_siblings)
		for rec in store.slots.values():
			if str(rec.settings.get("siblings", "")) == "same":
				rec.settings.erase("siblings")
		store[Settings.SIBLINGS_MARK] = true
		changed = true
	for n in range(1, RomLibrary.MAX_SLOTS + 1):
		if store.slots.has(str(n)) or not _has_files(sha1, n):
			continue
		store.slots[str(n)] = _legacy_record(n, cfg, "migrated" if fresh else "adopted")
		changed = true
	if changed:
		_write(sha1, store)
	return store


func get_slot(sha1: String, slot: int, cfg: ConfigFile = null) -> Dictionary:
	return load_store(sha1, cfg).slots.get(str(slot), {})


func exists(sha1: String, slot: int, cfg: ConfigFile = null) -> bool:
	return not get_slot(sha1, slot, cfg).is_empty()


## One entry per slot number, 1 to MAX_SLOTS, for the slot list: only the sidecar and the files are read.
##   slot, kind ("" when never configured), configured (a record exists), has_game (a saved game or any checkpoint: RomLibrary.slot_has_game),
##   empty (= not has_game: a configured slot nobody started is still empty, every value of it editable), saved, time (last save write),
##   created, updated, origin, preset, profile, cheats_activated, played (when a game was last started from this slot, 0 = never), role, pair
func list(sha1: String, cfg: ConfigFile = null) -> Array:
	var store := load_store(sha1, cfg)
	var out: Array = []
	for n in range(1, RomLibrary.MAX_SLOTS + 1):
		var rec: Dictionary = store.slots.get(str(n), {})
		var info := lib.save_info(sha1, n) if sha_ok(sha1) else {"saved": false, "time": 0}
		var game := sha_ok(sha1) and lib.slot_has_game(sha1, n)
		out.append({"slot": n, "kind": rec.get("kind", ""), "configured": not rec.is_empty(), "has_game": game, "empty": not game,
			"saved": info.saved, "time": info.time, "created": rec.get("created", 0), "updated": rec.get("updated", 0), "origin": rec.get("origin", ""),
			"preset": rec.get("preset", ""), "profile": rec.get("profile", ""), "cheats_activated": rec.get("cheats_activated", false),
			"played": int(rec.get("played", 0)), "name": str(rec.get("name", "")), "partner": str(rec.get("partner", "")),
			"role": str(rec.get("role", "")), "pair": str(rec.get("pair", ""))})
	return out


## The slot a new game of this kind would take when the caller names none (0 when all are taken; a game started with no place
## picked): the kind's usual number first (together 1, alone 2, so an older build that reads the places by number reads it as before), then 3
## and up, then the other number. It is only a preference: create with a number takes any free place for either kind.
func free_slot(sha1: String, kind: String, cfg: ConfigFile = null) -> int:
	var store := load_store(sha1, cfg)
	var order: Array = [RomLibrary.SLOT_ALONE if kind == KIND_ALONE else RomLibrary.SLOT_TOGETHER]
	for n in range(3, RomLibrary.MAX_SLOTS + 1):
		order.append(n)
	order.append(RomLibrary.SLOT_TOGETHER if kind == KIND_ALONE else RomLibrary.SLOT_ALONE)
	for n in order:
		if not store.slots.has(str(n)) and not _has_files(sha1, n):
			return n
	return 0


## The name a slot shows: its own when it has one, else (a slot made before names existed) "<game name> · Save file N"
static func display_name(rec_name: String, game_name: String, slot: int) -> String:
	var n := clean_name(rec_name)
	if n != "":
		return n
	return Lang.t("%s · Save file %d") % [game_name, slot]


## True for a character a name may hold (a space included): a letter of any language, a digit, an accent or vowel sign, or NAME_PUNCT
static func name_char_ok(c: int) -> bool:
	if c == 32 or (c < 128 and c > 32 and NAME_PUNCT.contains(char(c))):
		return true
	for d: int in DIGIT_STARTS:
		if c >= d and c < d + 10:
			return true
	if TextServerManager.get_primary_interface().is_valid_letter(c):
		return true
	for r: Array in MARK_RANGES:
		if c >= int(r[0]) and c <= int(r[1]):
			return true
	return false


## A name as it is stored: the characters a name may not hold are dropped (control characters count as spaces), inner whitespace is collapsed to
## one space, the ends are trimmed, at most NAME_MAX characters. "" is not a name. Used on what the player types and on what arrives.
static func clean_name(raw: String) -> String:
	var out := ""
	for i in raw.length():
		var c := raw.unicode_at(i)
		if c < 32 or c == 127 or c == 0xA0 or c == 0x2028 or c == 0x2029 or (c >= 0x2000 and c <= 0x200A) or c == 0x3000:
			c = 32
		if not name_char_ok(c):
			continue
		if c == 32 and (out == "" or out.ends_with(" ")):
			continue
		out += char(c)
	return out.left(NAME_MAX).strip_edges()


## Why a typed name cannot be saved, "" when it can: "empty", "long" (over NAME_MAX once its ends are trimmed) or "chars" (holds a character a name
## may not). The text the field shows is name_problem_text.
static func name_problem(raw: String) -> String:
	var t := raw.strip_edges()
	if t == "":
		return "empty"
	if t.length() > NAME_MAX:
		return "long"
	for i in t.length():
		var c := t.unicode_at(i)
		if not name_char_ok(c) and not (c < 32 or c == 127):
			return "chars"
	return "" if clean_name(t) != "" else "chars"


static func name_problem_text(problem: String) -> String:
	match problem:
		"empty":
			return Lang.t("Enter a name.")
		"long":
			return Lang.t("At most %d characters.") % NAME_MAX
		"chars":
			return Lang.t("Use letters, digits, spaces and . , ' - _ ! ? & ( ) : only.")
	return ""


## Renames a slot. "" when it worked, "empty_name" for a name with nothing in it (the old name stays), or the update reasons.
func rename(sha1: String, slot: int, new_name: String, cfg: ConfigFile = null) -> String:
	var n := clean_name(new_name)
	if n == "":
		return "empty_name"
	return update(sha1, slot, {"name": n}, cfg)


# ---------------------------------------------------------------------------------------------------------------------------------
# Writing. Every mutator returns "" when it worked, else a reason: "bad_request", "unknown_slot", "slot_taken", "has_game", "cannot_delete",
# "cannot_write".

## A new slot of `kind` ("together" or "alone", fixed from now on). `slot` 0 picks free_slot; a number picks that one. `values` are the
## starting configuration (a profile used as a template, or a copy); `extra` is merged into the record (hack choice, badge...).
## {"slot": n} or {"error": reason}.
func create(sha1: String, kind: String, slot := 0, values := {}, extra := {}, cfg: ConfigFile = null) -> Dictionary:
	if not sha_ok(sha1) or not KINDS.has(kind) or slot < 0 or slot > RomLibrary.MAX_SLOTS:
		return {"error": "bad_request"}
	var store := load_store(sha1, cfg)
	var n := slot if slot != 0 else free_slot(sha1, kind, cfg)
	if n == 0:
		return {"error": "slot_taken"}
	if store.slots.has(str(n)) or _has_files(sha1, n):
		return {"error": "slot_taken"}
	var now := _now()
	var rec := {"slot": n, "kind": kind, "created": now, "updated": now, "origin": "created", "settings": {}, "preset": "", "profile": "",
		"cheats_activated": false, "cheats_log": [], "seed_random": true}
	for k in extra:
		if not IDENTITY.has(k) and k != "settings" and _jsonable(extra[k]):
			rec[k] = clean_name(str(extra[k])) if (k == "name" or k == "partner") else _plain(extra[k])
	rec.settings = _fit(values, kind)
	store.slots[str(n)] = rec
	if _write(sha1, store) != OK:
		return {"error": "cannot_write"}
	return {"slot": n}


## Changes a record: `patch`'s "settings" are merged key by key into the slot's, any other field replaces the field; slot, kind and created
## never change (a slot's kind is fixed). Fields the store does not know are kept, so later versions can add their own.
func update(sha1: String, slot: int, patch: Dictionary, cfg: ConfigFile = null) -> String:
	if not sha_ok(sha1) or not RomLibrary.slot_ok(slot):
		return "bad_request"
	var store := load_store(sha1, cfg)
	var rec: Dictionary = store.slots.get(str(slot), {})
	if rec.is_empty():
		return "unknown_slot"
	for k in patch:
		if IDENTITY.has(k) or not _jsonable(patch[k]):
			continue
		if k == "name" or k == "partner": # the rules of a name hold wherever it comes from; nothing left of it keeps the stored one
			var clean := clean_name(str(patch[k]))
			if clean == "":
				continue
			rec[k] = clean
			continue
		if k == "settings":
			for id in patch.settings:
				rec.settings[id] = _plain(patch.settings[id])
			rec.settings = _fit(rec.settings, rec.kind)
		else:
			rec[k] = _plain(patch[k])
	rec.updated = _now()
	return "" if _write(sha1, store) == OK else "cannot_write"


## The minutes of play in this save that no exported copy holds, 0 while they are fewer than UNCOPIED_MIN or the save does not say.
## "copied" is the play time the save had when it was last exported; more than it has now means another game took the place since.
func uncopied(sha1: String, slot: int, cfg: ConfigFile = null) -> int:
	var now := PlayTime.of_file(lib.save_path(sha1, slot))
	var copied := int(get_slot(sha1, slot, cfg).get("copied", 0))
	var left := now - (copied if copied <= now else 0)
	return left if left >= UNCOPIED_MIN else 0


## Delete: the slot's battery save, checkpoints and record all go; the slot is free again. The ROM or patch, its cover, the backups
## and the other slots stay. A slot that was never configured and has no files is nothing to delete ("unknown_slot").
func delete(sha1: String, slot: int, cfg: ConfigFile = null) -> String:
	if not sha_ok(sha1) or not RomLibrary.slot_ok(slot):
		return "bad_request"
	var store := load_store(sha1, cfg)
	if not store.slots.has(str(slot)) and not _has_files(sha1, slot):
		return "unknown_slot"
	var why := lib.delete_slot_game(sha1, slot) # files first: if one cannot go, the record stays and nothing is half-done
	if why != "":
		return why
	store.slots.erase(str(slot))
	return "" if _write(sha1, store) == OK else "cannot_write"


## A save file the New game wizard or a join made is "provisional" until its game actually runs (lobby_play.gd _play clears the flag once the
## core is loaded). Frees the slot when that never happened: the record is provisional AND no save or checkpoint file exists for it. A slot the
## player made on purpose in the slot screen has no flag, and a slot with any file is a played game: both stay. True when it was freed.
func free_if_unplayed(sha1: String, slot: int, cfg: ConfigFile = null) -> bool:
	if not sha_ok(sha1) or not RomLibrary.slot_ok(slot):
		return false
	var rec := get_slot(sha1, slot, cfg)
	if rec.is_empty() or not bool(rec.get("provisional", false)) or _has_files(sha1, slot):
		return false
	return delete(sha1, slot, cfg) == ""


## "New game with the same settings": the slot's save and checkpoints go, its record stays (kind, values, preset, profile, cheat flags).
## A random seed (seed_random, true unless the player typed one) is cleared to "random from the room" again, and no room's number is kept.
func reset(sha1: String, slot: int, cfg: ConfigFile = null) -> String:
	if not sha_ok(sha1) or not RomLibrary.slot_ok(slot):
		return "bad_request"
	var store := load_store(sha1, cfg)
	var rec: Dictionary = store.slots.get(str(slot), {})
	if rec.is_empty():
		return "unknown_slot"
	var why := lib.delete_slot_game(sha1, slot)
	if why != "":
		return why
	rec.settings = _unseed(rec.settings, rec.get("seed_random", true) == true)
	rec.erase("copied") # the exported copy was of the game that goes
	rec.updated = _now()
	rec.reset = int(rec.get("reset", 0)) + 1
	return "" if _write(sha1, store) == OK else "cannot_write"


## "Copy settings": the configuration of `from` into `to`, which must be empty (no game: files of a started run are never touched).
## `to` not configured yet becomes a new slot of the same kind as `from`; configured, it keeps its own kind, and a together configuration
## copied into an alone slot loses the pair-only options. Copied: the values, preset, profile and the cheat switch (the values need it);
## not copied: the cheat log (it describes one save), the run badge and anything about the run. A seed that was random stays random.
func copy_settings(sha1: String, from: int, to: int, cfg: ConfigFile = null) -> String:
	if not sha_ok(sha1) or not RomLibrary.slot_ok(from) or not RomLibrary.slot_ok(to) or from == to:
		return "bad_request"
	var store := load_store(sha1, cfg)
	var src: Dictionary = store.slots.get(str(from), {})
	if src.is_empty():
		return "unknown_slot"
	if lib.slot_has_game(sha1, to):
		return "has_game"
	var dst: Dictionary = store.slots.get(str(to), {})
	var now := _now()
	if dst.is_empty():
		dst = {"slot": to, "kind": src.kind, "created": now, "origin": "copied", "cheats_log": []}
		store.slots[str(to)] = dst
	dst.settings = _fit(_unseed(src.settings, src.get("seed_random", true) == true), dst.kind)
	dst.preset = src.get("preset", "")
	dst.profile = src.get("profile", "")
	dst.cheats_activated = src.get("cheats_activated", false)
	dst.seed_random = src.get("seed_random", true)
	dst.updated = now
	return "" if _write(sha1, store) == OK else "cannot_write"


## The record of `from`'s slot `slot` goes under game `to`, same slot
## number unless `to_slot` names another (game_language.gd), so the configuration moves with its save. `from` is only read (its sidecar and files stay: they are the backup); `to` takes the
## record whole (kind, values, preset, profile, cheats, seed flag, hack fields, unknown fields), keeps the record's own `origin` (so the
## repair of a migrated run is still owed) and gains `carried_from`. A record `to` already had for that slot (a configured, empty slot) is
## replaced; a slot of `to` that holds a game is never touched ("has_game"). The caller moves the .sav (HackLibrary.carry_save does both, the
## record first, so a slot that refuses is not copied). "" or "bad_request", "unknown_slot" (`from` has no such slot), "has_game", "cannot_write".
func carry(from: String, to: String, slot: int, cfg: ConfigFile = null, to_slot := 0) -> String:
	var at := to_slot if to_slot != 0 else slot
	if not sha_ok(from) or not sha_ok(to) or from == to or not RomLibrary.slot_ok(slot) or not RomLibrary.slot_ok(at):
		return "bad_request"
	var rec: Dictionary = load_store(from, cfg).slots.get(str(slot), {})
	if rec.is_empty():
		return "unknown_slot"
	if lib.slot_has_game(to, at):
		return "has_game"
	var store := load_store(to, cfg)
	var moved: Dictionary = _plain(rec.duplicate(true))
	moved["slot"] = at
	moved["updated"] = _now()
	moved["carried_from"] = from
	store.slots[str(at)] = moved
	return "" if _write(to, store) == OK else "cannot_write"


## Whether restoring into this slot must first ask who plays it: it has no record and none comes back with the game (`name` = a deleted
## game's folder, "" = a rotating copy)
func restore_needs_kind(sha1: String, slot: int, name := "", cfg: ConfigFile = null) -> bool:
	return not exists(sha1, slot, cfg) and (name == "" or lib.deleted_record(sha1, slot, name).is_empty())


## A rotating copy back into the slot (rom_library.gd restore_backup). A free place becomes a slot of `kind` (the number's legacy kind when
## none is given); a configured one keeps its record. "" or a reason; on a failure the slot is as it was.
func restore_backup(sha1: String, slot: int, name: String, kind := "", cfg: ConfigFile = null) -> String:
	if not sha_ok(sha1) or not RomLibrary.slot_ok(slot):
		return "bad_request"
	var store := load_store(sha1, cfg) # before the files move: afterwards it would adopt them as a record of its own
	var commit := Callable()
	if not store.slots.has(str(slot)):
		store.slots[str(slot)] = _restored_record(slot, kind)
		commit = func() -> bool: return _write(sha1, store) == OK
	return _restored(sha1, slot, lib.restore_backup(sha1, slot, name, commit), cfg)


## A deleted game back into the slot, with its checkpoints and the record it was deleted with. Without one (an older build deleted it) the
## slot keeps its record, or becomes one of `kind`. "" or a reason; on a failure the slot is as it was.
func restore_deleted(sha1: String, slot: int, name: String, kind := "", cfg: ConfigFile = null) -> String:
	if not sha_ok(sha1) or not RomLibrary.slot_ok(slot):
		return "bad_request"
	var store := load_store(sha1, cfg)
	var rec := lib.deleted_record(sha1, slot, name)
	if not rec.is_empty():
		rec = _plain(rec)
		rec.erase("provisional")
		rec.slot = slot
		if not (rec.get("settings") is Dictionary):
			rec.settings = {}
		if not KINDS.has(rec.get("kind", "")):
			rec.kind = legacy_kind(slot)
	elif not store.slots.has(str(slot)):
		rec = _restored_record(slot, kind)
	var commit := Callable()
	if not rec.is_empty():
		rec.updated = _now()
		store.slots[str(slot)] = rec
		commit = func() -> bool: return _write(sha1, store) == OK
	return _restored(sha1, slot, lib.restore_deleted(sha1, slot, name, commit), cfg)


# A save that is older than the last exported copy was put back: that copy holds nothing of what is played from here on, so
# "copied" must not be counted against it once the play time passes it again (uncopied)
func _restored(sha1: String, slot: int, why: String, cfg: ConfigFile) -> String:
	if why == "" and int(get_slot(sha1, slot, cfg).get("copied", 0)) > PlayTime.of_file(lib.save_path(sha1, slot)):
		update(sha1, slot, {"copied": 0}, cfg)
	return why


## A save file from outside into the slot (rom_library.gd import_save). A free place becomes a slot of `kind` with origin "imported"; a
## configured one keeps its record. "" or a reason; on a failure the slot is as it was.
func import_save(sha1: String, slot: int, data: PackedByteArray, kind := "", cfg: ConfigFile = null) -> String:
	if not sha_ok(sha1) or not RomLibrary.slot_ok(slot):
		return "bad_request"
	var store := load_store(sha1, cfg) # before the files move, as restore_backup does
	var commit := Callable()
	if not store.slots.has(str(slot)):
		var rec := _restored_record(slot, kind)
		rec.origin = "imported"
		store.slots[str(slot)] = rec
		commit = func() -> bool: return _write(sha1, store) == OK
	var why := lib.import_save(sha1, slot, data, commit)
	if why == "": # the player has this save as a file already (uncopied)
		update(sha1, slot, {"copied": maxi(0, PlayTime.minutes(data))}, cfg)
	return why


func _restored_record(slot: int, kind: String) -> Dictionary:
	var rec := _legacy_record(slot, null, "restored")
	rec.erase("recovered")
	if KINDS.has(kind):
		rec.kind = kind
	return rec


# ---------------------------------------------------------------------------------------------------------------------------------
# Internals

static func _now() -> int:
	return int(Time.get_unix_time_from_system())


static func _empty(sha1: String) -> Dictionary:
	return {"format": FORMAT, "sha1": sha1, "slots": {}, Settings.SIBLINGS_MARK: true}


# Is there anything of a game in this slot's files, saved or not (a blank battery file, which mGBA makes as soon as the game starts, counts)?
func _has_files(sha1: String, slot: int) -> bool:
	if FileAccess.file_exists(lib.save_path(sha1, slot)):
		return true
	var cp := lib.checkpoints_path(sha1, slot)
	return DirAccess.dir_exists_absolute(cp) and (not DirAccess.get_files_at(cp).is_empty() or not DirAccess.get_directories_at(cp).is_empty())


# The record of a slot that has files and none yet: slots 1 and 2 take their device sections of portal.cfg (read only), the others the defaults
func _legacy_record(slot: int, cfg: ConfigFile, origin: String) -> Dictionary:
	var now := _now()
	var rec := {"slot": slot, "kind": legacy_kind(slot), "created": now, "updated": now, "origin": origin, "settings": {}, "preset": "",
		"profile": "", "cheats_activated": false, "cheats_log": [], "seed_random": true}
	if slot > RomLibrary.SLOT_ALONE:
		rec.recovered = true # kind unknown: together is the safe guess (nothing is hidden)
	var sec := Settings.section_of(slot)
	if slot > RomLibrary.SLOT_ALONE or cfg == null or not cfg.has_section(sec):
		return rec
	for key in cfg.get_section_keys(sec):
		var v: Variant = cfg.get_value(sec, key)
		if not _jsonable(v):
			continue
		if not SECTION_FIELDS.has(key):
			rec.settings[key] = _plain(v)
		elif key == "cheats_log":
			rec.cheats_log = _plain(v) if v is Array else []
		elif key == "cheats_activated":
			rec.cheats_activated = v == true
		elif v is String:
			rec[key] = v
	return rec


# `values` as a slot keeps them: JSON-able only, the room's number out, and for an alone slot the pair-only options out
func _fit(values: Dictionary, kind: String) -> Dictionary:
	var out := {}
	for id in values:
		if not (id is String) or ROOM_KEYS.has(id) or (kind == KIND_ALONE and Settings.PAIR_ONLY.has(id)) or not _jsonable(values[id]):
			continue
		out[id] = _plain(values[id])
	return out


static func _unseed(values: Dictionary, random: bool) -> Dictionary:
	var out := values.duplicate(true)
	for k in ROOM_KEYS:
		out.erase(k)
	if random and out.has("rnd_seed"):
		out["rnd_seed"] = 0
	return out


# JSON round trip. {} when the file is missing, unreadable or not a store.
static func _read(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path)
	var json := JSON.new() # parse instead of parse_string: a damaged file is answered here, not with an engine error line
	var v: Variant = json.data if text != "" and json.parse(text) == OK else null
	if not (v is Dictionary) or not (v.get("slots") is Dictionary) or not (v.get("format") is float or v.get("format") is int):
		return {}
	var store: Dictionary = _plain(v)
	for k in store.slots.keys():
		if not (store.slots[k] is Dictionary) or not str(k).is_valid_int() or not RomLibrary.slot_ok(int(k)):
			store.slots.erase(k)
			continue
		var rec: Dictionary = store.slots[k]
		for f in FIELD_TYPES:
			if rec.has(f) and typeof(rec[f]) != FIELD_TYPES[f]:
				rec.erase(f)
		if not rec.has("settings"):
			rec["settings"] = {}
		if not KINDS.has(rec.get("kind", "")):
			rec["kind"] = legacy_kind(int(k))
		rec["slot"] = int(k)
	return store


func _write(sha1: String, store: Dictionary) -> Error:
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	if FileAccess.file_exists(sidecar_path(sha1)) and FileAccess.open(sidecar_path(sha1), FileAccess.READ) == null:
		return ERR_CANT_OPEN # what it holds was never read: not written over
	return Portal.write_atomic(sidecar_path(sha1), JSON.stringify(store, "\t", true).to_utf8_buffer())


static func _jsonable(v: Variant) -> bool:
	match typeof(v):
		TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return true
		TYPE_FLOAT:
			return not (is_nan(v) or is_inf(v))
		TYPE_ARRAY:
			return v.all(func(x): return _jsonable(x))
		TYPE_DICTIONARY:
			return v.keys().all(func(k): return k is String) and v.values().all(func(x): return _jsonable(x))
	return false


# A deep copy where a whole-number float (what JSON hands back for 3) is an int
static func _plain(v: Variant) -> Variant:
	if v is float:
		return int(v) if v == floorf(v) and absf(v) < 9007199254740992.0 else v
	if v is Array:
		return v.map(func(x): return _plain(x))
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = _plain(v[k])
		return out
	return v
