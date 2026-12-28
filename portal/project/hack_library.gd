# SPDX-License-Identifier: GPL-3.0-or-later

## The ROM hack library. A hack is the player's original ROM (already in the ROM library) plus the
## hack's patch file. The patched image is handed to the emulator as bytes (MgbaCore.load_rom_bytes). On disk there are
##   user://patches/<sha1 of the patch>.<ips|ups|bps>   a copy of the file the player picked
##   user://hacks/<sha1 of the patched image>.cfg       the index: which ROM, which patch, the record's id and name
##   user://hacks/<sha1 of the patched image>.gba the patched image itself, a cache so a start does not patch again
##                                                      (1.6-5 s of GDScript on a PC, more on a phone). It is derived from the player's ROM,
##                                                      so it lives only here: never in the repository, never in a report bundle. It is
##                                                      checked by its sha1 on every use and rebuilt when missing or wrong; deleting the
##                                                      hack deletes it.
## The player may also bring the game already patched (add_image), trimmed or with its header changed included. It is kept as the official image, and the index says "whole": neither
## the original nor the patch is needed.
## The patched image's sha1 is the hack's identity: its saves, checkpoints and selection use it exactly like a ROM's sha1.
extends RefCounted

const RomLibrary := preload("res://rom_library.gd")
const RomHacks := preload("res://rom_hacks.gd")
const BetaScope := preload("res://beta_scope.gd")
const Apply := preload("res://patch_apply.gd")
const Util := preload("res://patch_util.gd")
const Lang := preload("res://lang.gd")
const HEADER := 0xC0
const MAX_IMAGE := 33554432 # 32 MiB, the largest GBA cartridge
const MAX_PATCH := 67108864 # 64 MiB: no patch is bigger than the ROM it patches

var patches_dir := "user://patches"
var index_dir := "user://hacks"
var hacks: Array = RomHacks.HACKS # tests swap it
var bases: Array = RomLibrary.offered() # the original ROMs a patch may be applied to (the dumps the portal offers)


## Pure: original ROM + patch + known hacks -> {"record", "data", "sha1", "base", "format"} or {"error", "code"}. Writes nothing.
static func identify(rom: PackedByteArray, patch: PackedByteArray, known: Array, bases: Array = RomLibrary.offered()) -> Dictionary:
	var base := RomLibrary.match_record(rom, bases)
	if base.is_empty():
		return Util.fail("base", Lang.t("That ROM is not a supported original game, so no patch can be applied to it."))
	var r := Apply.apply(rom, patch)
	if r.has("error"):
		return r
	var sha1 := RomLibrary.sha1_of(r.data)
	for h in known:
		if h.sha1 == sha1:
			if h.base != base.sha1:
				var wrong_base := Util.fail("base", Lang.t("%s needs %s.") % [h.name, label_of(h.base, bases)])
				wrong_base["needs"] = label_of(h.base, bases)
				return wrong_base
			if not h.get("playable", true) or not BetaScope.hack_offered(h):
				return Util.fail("not_playable", Lang.t("%s is recognized, but the mod cannot play it yet.") % h.name) # blocked, or not in the public release (beta_scope.gd)
			return {"record": h, "data": r.data, "sha1": sha1, "base": base.sha1, "format": r.format}
	return Util.fail("unknown_hack", Lang.t("This hack or version is not supported. Choose a patch of a hack the app lists."))


static func _base_name(sha1: String, bases: Array) -> String:
	for b in bases:
		if b.sha1 == sha1:
			return b.name
	return Lang.t("another original ROM")


## Reads the picked patch file, tries it on every original ROM in the library and, when one yields a known and playable hack, keeps the
## patch and the index entry. Returns {"sha1", "record", "new"} or {"error", "reason"}; a refusal may add "why" (what is wrong with the
## file and what to do) or "needs" (the original it was made for), both for the notice. The ROM files are only read.
func add_patch(lib, patch_path: String) -> Dictionary:
	var f := FileAccess.open(patch_path, FileAccess.READ)
	if f == null:
		return {"error": Lang.t("Could not read that file."), "reason": "unreadable"}
	var patch := f.get_buffer(MAX_PATCH + 1)
	f.close()
	if patch.is_empty() or patch.size() > MAX_PATCH:
		var unusable := Lang.t("That file is not a usable patch.")
		return {"error": unusable, "reason": "bad_patch", "why": unusable + " " + _choose_patch_step()}
	var stored: Array = lib.list()
	if stored.is_empty():
		return {"error": Lang.t("Add the original ROM first (Add a ROM...), then add the patch."), "reason": "no_rom"}
	var worst := {}
	for b in stored:
		var rf := FileAccess.open(lib.rom_path(b.sha1), FileAccess.READ)
		if rf == null:
			continue
		var rom := rf.get_buffer(RomLibrary.SIZE + 1)
		rf.close()
		var r := identify(rom, patch, hacks, bases)
		if r.has("data"):
			return _keep(r, patch)
		# keep the most useful refusal: a mismatch with one ROM is the least informative
		if worst.is_empty() or worst.code in ["source_checksum", "source_size", "base"]:
			worst = r
	if worst.is_empty(): # every stored ROM failed to open
		return {"error": Lang.t("Could not read that file."), "reason": "unreadable"}
	if worst.code in ["source_checksum", "source_size"]:
		var refused := {"error": Lang.t("This patch was not made for the ROM(s) you added. Use the exact original it asks for."), "reason": "other_rom"}
		var patch_sha1 := RomLibrary.sha1_of(patch) # a hack's own distributed patch: the original it needs is known
		# never a game the player already has: adding it again would change nothing
		for h in hacks:
			if str(h.get("patch_sha1", "")) == patch_sha1 and not _is_in(stored, h.base):
				refused["needs"] = label_of(h.base, bases)
		# a UPS or BPS says which original it was made for: when the app supports it, adding it does help
		var crc := Apply.source_crc(patch)
		if not refused.has("needs"):
			for b in bases:
				if b.has("crc") and b.crc == crc and not _is_in(stored, b.sha1):
					refused["needs"] = label_of(b.sha1, bases)
		if not refused.has("needs") and (crc >= 0 or _every_original_is_in(stored)): # adding a ROM would not help: only another patch can
			refused["why"] = "%s %s" % [Lang.t("It was not made for any ROM you added."), _choose_patch_step()]
		return refused
	# The reason the dialog is chosen by (notices.gd): the patch's own base is the other ROM, a known hack the mod cannot play
	# yet is its own message, anything else (a damaged or unknown patch file) is "not a usable patch"
	var reason := "bad_patch"
	if worst.code == "base":
		reason = "other_rom"
	elif worst.code in ["not_playable", "unknown_hack"]:
		reason = "unsupported_hack"
	var out := {"error": worst.error, "reason": reason}
	if worst.has("needs"):
		out["needs"] = worst.needs
	if reason == "other_rom" and _every_original_is_in(stored): # whatever failed, no ROM is left to name or to add
		out.erase("needs")
		out["why"] = "%s %s" % [Lang.t("It was not made for any ROM you added."), _choose_patch_step()]
	if reason == "unsupported_hack":
		out.error = "%s %s" % [worst.error, Lang.t("The app plays: %s.") % ", ".join(_played_names())]
	elif reason == "bad_patch":
		var step := ""
		if worst.code in ["truncated", "corrupt", "patch_checksum", "target_checksum"]:
			step = Lang.t("Copy or download the patch again, then choose it.")
		elif Apply.detect(patch) != "xdelta": # that sentence already says which patch to use
			step = _choose_patch_step()
		out["why"] = worst.error if step == "" else "%s %s" % [worst.error, step]
	return out


func _every_original_is_in(stored: Array) -> bool:
	return hacks.all(func(h): return not (h.get("playable", true) and BetaScope.hack_offered(h)) or _is_in(stored, h.base))


static func _is_in(stored: Array, sha1: String) -> bool:
	return stored.any(func(b): return b.sha1 == sha1)


static func _choose_patch_step() -> String:
	return Lang.t("Choose the hack's own IPS, UPS or BPS patch file.")


func _played_names() -> PackedStringArray:
	var names := PackedStringArray()
	for h in hacks:
		if h.get("playable", true) and BetaScope.hack_offered(h):
			names.append(str(h.name))
	return names


## Takes a picked file that is already the patched game: the exact image of a known and playable hack, told by its sha1, or a copy of
## it that was only trimmed or had its header changed (restored). Returns {"sha1", "record", "new"}, {} when it is not one (nothing is
## written), or {"error", "reason"}. The picked file is only read; `lib` (the ROM library) lends the original's header.
func add_image(path: String, lib = null) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var length := f.get_length()
	var head := f.get_buffer(HEADER)
	if head.size() < HEADER or length > MAX_IMAGE:
		return {}
	var code: String = RomLibrary.header(head).code
	if not hacks.any(func(h): return h.code == code or _may_restore(h, length)):
		return {}
	f.seek(0)
	var data := f.get_buffer(MAX_IMAGE)
	f.close()
	var sha1 := RomLibrary.sha1_of(data)
	for h in hacks:
		if not h.get("playable", true) or not BetaScope.hack_offered(h):
			continue
		if h.sha1 == sha1:
			return _keep_image(h, data)
		var whole := restore(data, h, _original_header(lib, h))
		if not whole.is_empty():
			return _keep_image(h, whole)
	return {}


# A trimmed copy still holds more than half of the image; anything shorter is another game, not worth hashing
static func _may_restore(h: Dictionary, length: int) -> bool:
	var size := int(h.get("size", 0))
	return length <= size and length * 2 > size


## The official image of hack `h` out of a copy that lost its trailing 0xFF, had its cartridge header changed, or both; empty when
## the result does not have exactly the official sha1, so no other change can pass. `original` is the header of the hack's original
## ROM (empty without it): the header is taken from there, else only its fields are written again from the record.
static func restore(data: PackedByteArray, h: Dictionary, original := PackedByteArray()) -> PackedByteArray:
	if data.size() < HEADER or not _may_restore(h, data.size()):
		return PackedByteArray()
	var full := data.duplicate()
	if full.size() < int(h.size):
		var tail := PackedByteArray()
		tail.resize(int(h.size) - full.size())
		tail.fill(0xFF)
		full.append_array(tail)
	if RomLibrary.sha1_of(full) == h.sha1:
		return full
	for header in [original, _written_header(h, full)]:
		if header.size() != HEADER:
			continue
		var fixed := full.duplicate()
		for i in HEADER:
			fixed[i] = header[i]
		if RomLibrary.sha1_of(fixed) == h.sha1:
			return fixed
	return PackedByteArray()


# `image`'s header with its cartridge fields (0xA0 to 0xBF) written from the record: title, game code, maker, the fixed byte,
# revision and the checksum over them
static func _written_header(h: Dictionary, image: PackedByteArray) -> PackedByteArray:
	if not h.has("title"):
		return PackedByteArray()
	var out := image.slice(0, HEADER)
	for i in range(0xA0, HEADER):
		out[i] = 0
	var text := {0xA0: str(h.title).left(12), 0xAC: str(h.code), 0xB0: str(h.get("maker", ""))}
	for at in text:
		var bytes: PackedByteArray = str(text[at]).to_ascii_buffer()
		for i in bytes.size():
			out[at + i] = bytes[i]
	out[0xB2] = 0x96
	out[0xBC] = int(h.get("revision", 0))
	var sum := 0x19
	for i in range(0xA0, 0xBD):
		sum += out[i]
	out[0xBD] = -sum & 0xFF
	return out


func _original_header(lib, h: Dictionary) -> PackedByteArray:
	if lib == null or not FileAccess.file_exists(lib.rom_path(str(h.base))):
		return PackedByteArray()
	var f := FileAccess.open(lib.rom_path(str(h.base)), FileAccess.READ)
	return PackedByteArray() if f == null else f.get_buffer(HEADER)


# Keeps a whole image of hack `h`, whose sha1 it has
func _keep_image(h: Dictionary, data: PackedByteArray) -> Dictionary:
	var sha1 := str(h.sha1)
	var fresh := not exists(sha1)
	DirAccess.make_dir_recursive_absolute(index_dir)
	var cfg := ConfigFile.new()
	if fresh or cfg.load(_index_path(sha1)) != OK: # with the original and the patch already here, both stay as they are
		cfg.set_value("hack", "id", h.id)
		cfg.set_value("hack", "name", h.name)
		cfg.set_value("hack", "base", h.base)
		cfg.set_value("hack", "patch", str(h.get("patch_sha1", "")))
		cfg.set_value("hack", "format", h.format)
	cfg.set_value("hack", "whole", true)
	var portal := preload("res://portal.gd")
	if portal.write_atomic(cache_path(sha1), data) != OK or portal.save_cfg(cfg, _index_path(sha1)) != OK:
		return {"error": Lang.t("Could not save the ROM inside the app. Free some space and try again."), "reason": "save_failed"}
	return {"sha1": sha1, "record": h, "new": fresh}


func _keep(r: Dictionary, patch: PackedByteArray) -> Dictionary:
	var fresh := not FileAccess.file_exists(_index_path(r.sha1))
	var patch_sha1 := RomLibrary.sha1_of(patch)
	DirAccess.make_dir_recursive_absolute(patches_dir)
	DirAccess.make_dir_recursive_absolute(index_dir)
	var p := patch_path(patch_sha1, r.format)
	# a stored copy that is not the file (damaged) is written again: adding the patch again is how the player repairs a hack
	var have := FileAccess.file_exists(p) and RomLibrary.sha1_of(FileAccess.get_file_as_bytes(p)) == patch_sha1
	if not have and preload("res://portal.gd").write_atomic(p, patch) != OK:
		return {"error": Lang.t("Could not save the patch inside the app."), "reason": "save_failed"}
	var cfg := ConfigFile.new()
	if not fresh:
		cfg.load(_index_path(r.sha1)) # an image the player brought whole stays marked
	cfg.set_value("hack", "id", r.record.id)
	cfg.set_value("hack", "name", r.record.name)
	cfg.set_value("hack", "base", r.base)
	cfg.set_value("hack", "patch", patch_sha1)
	cfg.set_value("hack", "format", r.format)
	if preload("res://portal.gd").save_cfg(cfg, _index_path(r.sha1)) != OK:
		return {"error": Lang.t("Could not save the hack inside the app."), "reason": "save_failed"}
	if cached_image(r.sha1).is_empty(): # The image was just built, so the first start does not patch again
		_store_image(r.sha1, r.data)
	return {"sha1": r.sha1, "record": r.record, "new": fresh}


func patch_path(patch_sha1: String, format: String) -> String:
	return "%s/%s.%s" % [patches_dir, patch_sha1, format]


func _index_path(sha1: String) -> String:
	return "%s/%s.cfg" % [index_dir, sha1]


func exists(sha1: String) -> bool:
	return sha1.length() == 40 and FileAccess.file_exists(_index_path(sha1))


## The patched image for a stored hack, rebuilt in memory and checked against its identity: {"data"} or {"error"}.
func image(lib, sha1: String) -> Dictionary:
	var cfg := ConfigFile.new()
	if not exists(sha1) or cfg.load(_index_path(sha1)) != OK:
		return {"error": Lang.t("That hack is not in this app any more."), "reason": "gone"}
	if cfg.get_value("hack", "whole", false) == true:
		var kept := cached_image(sha1)
		if not kept.is_empty():
			return {"data": kept, "cached": true}
		if not status(lib, sha1).ok: # nothing to build it from again
			return {"error": Lang.t("The game could not be started. The file may be damaged: add it again."), "reason": "no_image"}
	var base_path: String = lib.rom_path(str(cfg.get_value("hack", "base", "")))
	if not FileAccess.file_exists(base_path):
		return {"error": Lang.t("The original ROM this hack needs is not in this app any more. Add it again."), "reason": "no_base"}
	var patch_file := patch_path(str(cfg.get_value("hack", "patch", "")), str(cfg.get_value("hack", "format", "")))
	if not FileAccess.file_exists(patch_file):
		return {"error": Lang.t("The patch file is missing. Add the patch again."), "reason": "no_patch"}
	var cached := cached_image(sha1) # Both pieces are there; the image they gave before is used when it is whole
	if not cached.is_empty():
		return {"data": cached, "cached": true}
	var rf := FileAccess.open(base_path, FileAccess.READ)
	if rf == null:
		return {"error": Lang.t("The original ROM this hack needs is not in this app any more. Add it again."), "reason": "no_base"}
	var rom := rf.get_buffer(RomLibrary.SIZE + 1)
	rf.close()
	var pf := FileAccess.open(patch_file, FileAccess.READ)
	if pf == null:
		return {"error": Lang.t("The patch file is missing. Add the patch again."), "reason": "no_patch"}
	var patch := pf.get_buffer(MAX_PATCH + 1)
	pf.close()
	var r := Apply.apply(rom, patch)
	if r.has("error"):
		r["reason"] = "corrupt"
		return r
	if RomLibrary.sha1_of(r.data) != sha1:
		var bad := Util.fail("corrupt", Lang.t("The patched game no longer matches what was added. Add the patch again."))
		bad["reason"] = "corrupt"
		return bad
	_store_image(sha1, r.data)
	return r


func cache_path(sha1: String) -> String:
	return "%s/%s.gba" % [index_dir, sha1]


## The cached patched image when it exists and its sha1 is the hack's identity; else an empty array (a wrong file is deleted)
func cached_image(sha1: String) -> PackedByteArray:
	var p := cache_path(sha1)
	if not FileAccess.file_exists(p):
		return PackedByteArray()
	var data := FileAccess.get_file_as_bytes(p)
	if RomLibrary.sha1_of(data) == sha1:
		return data
	if not data.is_empty(): # read, and wrong; a read that failed deletes nothing (it may be the only copy of an image added whole)
		DirAccess.remove_absolute(p)
	return PackedByteArray()


# Keeps the patched image next to the index (written whole, then renamed). A failure only means the next start patches again.
func _store_image(sha1: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(index_dir)
	preload("res://portal.gd").write_atomic(cache_path(sha1), data)


## What the cache holds, in bytes (0 when none), for the notes and the checks
func cache_bytes(sha1: String) -> int:
	var f := FileAccess.open(cache_path(sha1), FileAccess.READ)
	if f == null:
		return 0
	var n := f.get_length()
	f.close()
	return n


## What a stored hack still has, for its card and its start: {"base" (sha1), "has_base", "has_patch", "whole", "ok"}; whole = the
## player brought it already patched, so its image is enough. Only existence is checked
## here; the hash of the rebuilt image is checked when the game starts (image).
func status(lib, sha1: String) -> Dictionary:
	var cfg := ConfigFile.new()
	if not exists(sha1) or cfg.load(_index_path(sha1)) != OK:
		return {"base": "", "has_base": false, "has_patch": false, "whole": false, "ok": false}
	var base := str(cfg.get_value("hack", "base", ""))
	var has_base: bool = base.length() == 40 and FileAccess.file_exists(lib.rom_path(base))
	var has_patch := FileAccess.file_exists(patch_path(str(cfg.get_value("hack", "patch", "")), str(cfg.get_value("hack", "format", ""))))
	var whole: bool = cfg.get_value("hack", "whole", false) == true
	return {"base": base, "has_base": has_base, "has_patch": has_patch, "whole": whole,
		"ok": (has_base and has_patch) or (whole and FileAccess.file_exists(cache_path(sha1)))}


## The original ROM a hack needs, named for the player: the dump's plain description (the two originals the shipped hacks use are
## translated), else the record's own name.
func base_label(sha1: String) -> String:
	return label_of(sha1, bases)


static func label_of(sha1: String, bases: Array = RomLibrary.SUPPORTED) -> String:
	match sha1:
		"f3ae088181bf583e55daf962a92bb46f4f1d07b7":
			return Lang.t("Pokémon Emerald (English, USA)")
		"41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc":
			return Lang.t("Pokémon FireRed (English, USA, rev 0)")
	return _base_name(sha1, bases)


## Every stored hack, newest first: {sha1, name, id, base (sha1), time}.
func list() -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(index_dir):
		return out
	for name in DirAccess.get_files_at(index_dir):
		if name.length() != 44 or not name.ends_with(".cfg"):
			continue
		var cfg := ConfigFile.new()
		if cfg.load("%s/%s" % [index_dir, name]) != OK:
			continue
		out.append({"sha1": name.get_basename(), "name": str(cfg.get_value("hack", "name", "")), "id": str(cfg.get_value("hack", "id", "")),
			"base": str(cfg.get_value("hack", "base", "")), "time": FileAccess.get_modified_time("%s/%s" % [index_dir, name])})
	out.sort_custom(func(a, b): return a.time > b.time)
	return out


## The stored hacks whose battery save can follow a new patch version of the same hack to `sha1` (the one just added): same original
## ROM, same family (the record's "family", else its id), a game saved on them and none yet on the new one. Newest save first:
## [{sha1, name, time}]. Checkpoints never follow: another patch is another build, so they would be refused anyway.
func carry_candidates(lib, sha1: String) -> Array:
	var out: Array = []
	if not exists(sha1):
		return out
	for n in range(1, RomLibrary.MAX_SLOTS + 1): # A game in any of the six slots of the new one ends the offer
		if lib.save_info(sha1, n).saved:
			return out
	var cfg := ConfigFile.new()
	if cfg.load(_index_path(sha1)) != OK:
		return out
	var base := str(cfg.get_value("hack", "base", ""))
	var family := _family_of(sha1, str(cfg.get_value("hack", "id", "")))
	for h in list():
		if h.sha1 == sha1 or h.base != base or _family_of(h.sha1, h.id) != family:
			continue
		var newest := 0
		var any := false
		for n in range(1, RomLibrary.MAX_SLOTS + 1): # Every slot with a game follows
			var info: Dictionary = lib.save_info(h.sha1, n)
			if info.saved:
				any = true
				newest = maxi(newest, int(info.time))
		if any:
			out.append({"sha1": h.sha1, "name": h.name, "time": newest})
	out.sort_custom(func(a, b): return a.time > b.time)
	return out


func _family_of(sha1: String, id: String) -> String:
	for h in hacks:
		if h.sha1 == sha1:
			return str(h.get("family", h.id))
	return id


## Copies the battery saves of `from` to `to` (both hack hashes), every slot (1 to 6) that has a game, and keeps a
## backup of each old one beside it (<from>.sav.bak, <from>.solo.sav.bak, <from>.s3.sav.bak ...: not a .sav, so no tool takes it for a game).
## The slot's record (saves/<sha1>.slots.json: kind, configuration, preset, cheats, hack fields) moves with its save through
## SlotStore.carry, made before the file is written; a slot `to` already holds a game in is skipped whole. The old saves and records stay where
## they are. `cfg` (portal.cfg as loaded) is only for a record that does not exist yet (the lazy migration of a game never looked at).
## {"ok", "backup", "slots" (how many came), "carried" (the slot numbers), "records" (how many records came)} or {"error"}.
func carry_save(lib, from: String, to: String, cfg: ConfigFile = null) -> Dictionary:
	var Portal := preload("res://portal.gd")
	var store = preload("res://slot_store.gd").new(lib)
	var carried: Array = []
	var records := 0
	var first_backup := ""
	var side: String = store.sidecar_path(to)
	var had_side := FileAccess.file_exists(side)
	var side_was := FileAccess.get_file_as_bytes(side) if had_side else PackedByteArray()
	var failed := false
	for slot in range(1, RomLibrary.MAX_SLOTS + 1):
		var src: String = lib.save_path(from, slot)
		if not FileAccess.file_exists(src):
			continue
		if FileAccess.open(src, FileAccess.READ) == null: # not "no game": it may be one
			failed = true
			break
		var data := FileAccess.get_file_as_bytes(src)
		if data.is_empty() or not lib.save_info(from, slot).saved:
			continue
		DirAccess.make_dir_recursive_absolute(lib.saves_dir)
		var backup: String = src + ".bak"
		if Portal.write_atomic(backup, data) != OK:
			failed = true
			break
		var why: String = store.carry(from, to, slot, cfg)
		if why == "has_game":
			continue
		if why == "cannot_write" or Portal.write_atomic(lib.save_path(to, slot), data) != OK:
			failed = true
			break
		if why == "":
			records += 1
		lib.copy_diary(lib.diary_path(from, slot), lib.diary_path(to, slot))
		carried.append(slot)
		if first_backup == "":
			first_backup = backup
	if failed: # all or nothing: one slot carried would end the offer (carry_candidates) with the others left behind
		for slot: int in carried: # copies of `from`'s, in slots that held no game
			DirAccess.remove_absolute(lib.save_path(to, slot))
			DirAccess.remove_absolute(lib.diary_path(to, slot))
		if had_side and not side_was.is_empty():
			Portal.write_atomic(side, side_was)
		elif not had_side:
			DirAccess.remove_absolute(side)
	if failed or carried.is_empty():
		return {"error": Lang.t("Could not carry the saved game over. The old saved game is still there.")}
	return {"ok": true, "backup": first_backup, "slots": carried.size(), "carried": carried, "records": records}


## Removes the hack and its patch copy (unless another stored hack uses the same patch). The ROM and the saves stay.
func delete(sha1: String) -> void:
	if not exists(sha1):
		return
	var cfg := ConfigFile.new()
	cfg.load(_index_path(sha1))
	var patch_sha1 := str(cfg.get_value("hack", "patch", ""))
	var format := str(cfg.get_value("hack", "format", ""))
	DirAccess.remove_absolute(_index_path(sha1))
	DirAccess.remove_absolute(cache_path(sha1))
	if patch_sha1 == "":
		return
	for h in list():
		var c2 := ConfigFile.new()
		if c2.load(_index_path(h.sha1)) == OK and str(c2.get_value("hack", "patch", "")) == patch_sha1:
			return
	DirAccess.remove_absolute(patch_path(patch_sha1, format))
