# SPDX-License-Identifier: GPL-3.0-or-later

## The report bundle: one zip with everything a maintainer needs to reproduce a tester's problem, written by the "Send a report"
## button and read back by "Restore a report" and by the maintainer tool (tools/report-load.mjs). The format is the contract in
## ; a change to it is a `format` bump there. It holds the battery saves (all six game slots of every game),
## the slot sidecars (saves/<sha1>.slots.json: each slot's kind and configuration), the checkpoints of every slot of the game played last,
## portal.cfg (with its [personal] section) and the crash report, each file with its sha1 in manifest.json. NEVER a ROM, a patch or a
## patched image.
## 
## Also here: the restore (a bundle, or one .sav from another emulator, replaces the save, the checkpoints, the slot records and the settings,
## after a backup in user://backups/<time>/ that one more tap puts back; a slot the bundle does not carry is never touched) and the Android
## share (the plugin's share_file, else a save dialog).
extends RefCounted

const AndroidPlugin := preload("res://android_plugin.gd")
const Lang := preload("res://lang.gd")
const CpIndex := preload("res://cp_index.gd")
const BuildInfo := preload("res://build_info.gd")
const CrashLog := preload("res://crash_log.gd")
const RomLibrary := preload("res://rom_library.gd")
const RomHacks := preload("res://rom_hacks.gd")
const SavePeek := preload("res://save_peek.gd")
const PlayTime := preload("res://play_time.gd")
const Portal := preload("res://portal.gd")
const SlotStore := preload("res://slot_store.gd")

const FORMAT := 3 # 2 adds the second save slot ("Alone": saves/<sha1>.solo.sav, checkpoints/<sha1>.solo/) and each file's "slot"; 3 carries all six game slots (.sN.sav, <sha1>.sN/) and the sidecar saves/<sha1>.slots.json; formats 1 and 2 still load
const MIME := "application/zip"
const KEEP_REPORTS := 3
const KEEP_BACKUPS := 5
const MAX_FILE := 67108864 # 64 MiB: a checkpoint is well under 1 MiB; nothing in a report comes close
const MAX_TOTAL := 268435456
const SAV_SIZES: Array[int] = [131072, 131088] # a 128 KiB flash save, with or without the 16 bytes of clock mGBA appends
const SHA_RE := "^[0-9a-f]{40}$"
const ID_RE := "^[0-9A-Za-z_-]{1,64}$"
const SAV_RE := "^[0-9a-f]{40}(\\.solo|\\.s[3-6])?\\.sav$" # a battery save in the saves folder: slot 1, slot 2 with the ".solo" tag, slots 3 to 6 with ".sN"
const SIDECAR_RE := "^[0-9a-f]{40}\\.slots\\.json$" # a game's slot records (SlotStore)
const ALONE := ".solo"
const SLOT_LINE := "Slot %d · %s" # the Saves screen's key (saves_screen.gd): a slot 3 to 6 line says which slot it is; a const so this file adds no key of its own

var library # RomLibrary
var hacks # HackLibrary
var config_path := "user://portal.cfg"
var selected := "" # sha1 of the game played last (a ROM, or a hack's patched image)
var reports_dir := "user://reports"
var backups_dir := "user://backups"
var exits := "" # Android's own exit reasons for the crash text ("" elsewhere)
var partner_build: Variant = null # the partner's build, the last one the partner's hi told (saves.pb in the status line); null when never known
var platform := ""
var clock: Callable = Callable() # tests: returns a unix time; the real one is the system clock


func _init(lib = null, hack_lib = null) -> void:
	library = lib if lib != null else RomLibrary.new()
	hacks = hack_lib if hack_lib != null else preload("res://hack_library.gd").new()


# ---- what the bundle says about the game -------------------------------------------------------------------------------------------

## The manifest's "rom" record for `selected`: {id, sha1, base_sha1, hack, patch_sha1}; empty strings when no game is picked
func rom_record() -> Dictionary:
	var out := {"id": "", "sha1": selected, "base_sha1": "", "hack": null, "patch_sha1": null}
	if selected == "":
		return out
	if hacks.exists(selected):
		var cfg := ConfigFile.new()
		cfg.load("%s/%s.cfg" % [hacks.index_dir, selected])
		out.id = str(cfg.get_value("hack", "id", ""))
		out.hack = out.id
		out.base_sha1 = str(cfg.get_value("hack", "base", ""))
		out.patch_sha1 = str(cfg.get_value("hack", "patch", ""))
		return out
	out.base_sha1 = selected
	for r in RomLibrary.SUPPORTED:
		if r.sha1 == selected:
			out.id = r.code
	return out


## The name the player knows the picked game by (for the dialogs)
func game_name(sha1 := "") -> String:
	var s := sha1 if sha1 != "" else selected
	for h in RomHacks.HACKS:
		if h.sha1 == s:
			return h.name
	for r in RomLibrary.SUPPORTED:
		if r.sha1 == s:
			return r.name
	return Lang.t("this game")


func platform_name() -> String:
	if platform != "":
		return platform
	match OS.get_name():
		"Android":
			return "android"
		"Windows":
			return "windows"
	return "linux"


func _now() -> int:
	return int(clock.call()) if clock.is_valid() else int(Time.get_unix_time_from_system())


func _stamp(t: int, utc: bool) -> Dictionary:
	return Time.get_datetime_dict_from_unix_time(t) if utc else Time.get_datetime_dict_from_unix_time(t + int(Time.get_time_zone_from_system().bias) * 60)


# ---- the files that go in ----------------------------------------------------------------------------------------------------------

## path inside the zip -> bytes, for everything a report carries (not the manifest)
func gather() -> Dictionary:
	var files := {}
	if DirAccess.dir_exists_absolute(library.saves_dir):
		var re := RegEx.create_from_string(SAV_RE)
		var side := RegEx.create_from_string(SIDECAR_RE)
		for f in DirAccess.get_files_at(library.saves_dir):
			if re.search(f) != null or side.search(f) != null:
				_add(files, "saves/" + f, library.saves_dir.path_join(f))
	if selected != "":
		for slot in range(1, RomLibrary.MAX_SLOTS + 1): # every slot's checkpoints: a few hundred KB each, and a maintainer may need any to reproduce the problem
			var dir: String = library.checkpoints_path(selected, slot)
			if DirAccess.dir_exists_absolute(dir):
				for f in DirAccess.get_files_at(dir):
					if f == "index.json" or (f.ends_with(".ss") and f.get_basename().length() > 0):
						_add(files, "checkpoints/%s%s/%s" % [selected, RomLibrary.slot_tag(slot), f], dir.path_join(f))
				var index := CpIndex.file(dir) # after a cut write the report carries the copy the game would load, under the index's name
				if index != "":
					_add(files, "checkpoints/%s%s/index.json" % [selected, RomLibrary.slot_tag(slot)], index)
	var cfg: Variant = _read(config_path) if FileAccess.file_exists(config_path) else PackedByteArray()
	if cfg != null: # as _add: one that cannot be read stays out
		files["portal.cfg"] = without_secrets(cfg)
	files["crash.txt"] = CrashLog.report(exits).to_utf8_buffer()
	return files


# A file that cannot be read stays out: packed as empty, a restore would write that empty file over the player's own
static func _add(files: Dictionary, name: String, path: String) -> void:
	var data: Variant = _read(path)
	if data != null:
		files[name] = without_keys(data) if name.begins_with("checkpoints/") and name.ends_with("/index.json") else data


## The list of saves without the pairs' secrets (lua/lib/checkpoint.lua Store:keys): whoever holds one can pass for that partner. Done on
## the text, so a cut file loses them too and one without any travels byte for byte.
static func without_keys(index: PackedByteArray) -> PackedByteArray:
	var text := index.get_string_from_utf8()
	var re := RegEx.create_from_string("(\"n?keys\"\\s*:\\s*)\\[[^\\]]*\\]?")
	return re.sub(text, "$1[]", true).to_utf8_buffer() if re.search(text) != null else index


## A report's list of saves with this device's own secrets put back, pair by pair: a report carries none, and without them the player would be
## asked who each partner is
func _keeping_keys(bytes: PackedByteArray, dir: String) -> PackedByteArray:
	var mine: Variant = CpIndex.read(dir).get("pairs")
	var j := JSON.new()
	if not mine is Dictionary or j.parse(bytes.get_string_from_utf8()) != OK or not j.data is Dictionary or not j.data.get("pairs") is Dictionary:
		return bytes
	var changed := false
	for p: String in mine:
		if not mine[p] is Dictionary or not (mine[p].get("keys") is Array and not mine[p].keys.is_empty()):
			continue
		var d: Variant = j.data.pairs.get(p, {}) # a pair the report has no saves of keeps its secret too
		if d is Dictionary and (not d.get("keys") is Array or d.keys.is_empty()):
			d["keys"] = mine[p].keys
			if mine[p].has("kt"):
				d["kt"] = mine[p].kt
			j.data.pairs[p] = d
			changed = true
	return JSON.stringify(_whole(j.data)).to_utf8_buffer() if changed else bytes


# JSON's numbers as they were written: Godot reads 3 as 3.0, and the game makes names out of these ("<pair>-<n>")
static func _whole(v: Variant) -> Variant:
	if v is float and v == floorf(v) and absf(v) < 9e15:
		return int(v)
	if v is Array:
		return v.map(_whole)
	if v is Dictionary:
		for k: Variant in v:
			v[k] = _whole(v[k])
	return v


## The settings file without the partners' secrets (friends.gd): whoever holds one can enter that pair's room. Nor the find words
## (join_game.gd): a removed player who read one in a report could find the host again. Done on the text, not on parsed values, so a
## damaged file loses them too and one without any travels byte for byte.
static func without_secrets(cfg: PackedByteArray) -> PackedByteArray:
	var re := RegEx.create_from_string("(\"(?:secret|vk)\"\\s*:\\s*)\"[^\"]*\"?")
	var words := RegEx.create_from_string("(?m)^(find_words\\s*=\\s*)\\{[^}]+\\}?")
	var text := cfg.get_string_from_utf8()
	if re.search(text) == null and words.search(text) == null:
		return cfg
	return words.sub(re.sub(text, "$1\"\"", true), "$1{}", true).to_utf8_buffer()


## The bundle's settings file with this device's own partner secrets put back (a bundle carries none): matched by server and room. Its find
## words too, all of them: without its word, a player removed from a game would find the host again
func _keeping_secrets(bytes: PackedByteArray) -> PackedByteArray:
	var mine := ConfigFile.new()
	var theirs := ConfigFile.new()
	if mine.load(config_path) != OK or theirs.parse(bytes.get_string_from_utf8()) != OK:
		return bytes
	var own: Variant = mine.get_value("friends", "list", [])
	var list: Variant = theirs.get_value("friends", "list", [])
	if not own is Array or not list is Array:
		return bytes
	var changed := false
	var words: Variant = mine.get_value("portal", "find_words", {})
	if words is Dictionary and not words.is_empty():
		theirs.set_value("portal", "find_words", words)
		changed = true
	for e: Variant in list:
		for o: Variant in own:
			if e is Dictionary and o is Dictionary and e.get("server") == o.get("server") and e.get("room") == o.get("room"):
				for k in ["secret", "vk"]:
					if str(e.get(k, "")) == "" and str(o.get(k, "")) != "":
						e[k] = o[k]
						changed = true
	if not changed:
		return bytes
	if not list.is_empty() or theirs.has_section_key("friends", "list"):
		theirs.set_value("friends", "list", list)
	return theirs.encode_to_text().to_utf8_buffer()


## The game slot a bundle path belongs to: 1 to 6 for a save or a checkpoint file (1 Together's names, 2 ".solo", 3 to 6 ".sN"), 0 for what is
## not one slot's (the settings, the crash text, a game's sidecar)
static func slot_of_path(p: String) -> int:
	var parts := p.split("/")
	if parts.size() >= 2 and parts[0] == "saves":
		return 0 if parts[1].ends_with(SlotStore.SUFFIX) else slot_of_name(parts[1].trim_suffix(".sav"))
	if parts.size() >= 2 and parts[0] == "checkpoints":
		return slot_of_name(parts[1])
	return 0


## "<sha1>" -> 1, "<sha1>.solo" -> 2, "<sha1>.s4" -> 4; 0 for a name that is none of those
static func slot_of_name(name: String) -> int:
	var tag := name.substr(40)
	if tag == "":
		return RomLibrary.SLOT_TOGETHER
	if tag == ALONE:
		return RomLibrary.SLOT_ALONE
	if tag.length() == 3 and tag.begins_with(".s") and tag[2].is_valid_int():
		var n := int(tag[2])
		return n if n > RomLibrary.SLOT_ALONE and RomLibrary.slot_ok(n) else 0
	return 0


## The slot played last on this device (portal.cfg [portal] last_slot, written when a game starts); 1 when never known
func last_slot() -> int:
	var c := ConfigFile.new()
	if c.load(config_path) != OK:
		return 1
	var n := int(c.get_value("portal", "last_slot", 1))
	return n if RomLibrary.slot_ok(n) else 1


func manifest_for(files: Dictionary, t: int) -> Dictionary:
	var info := BuildInfo.info()
	var list: Array = []
	var paths: Array = files.keys()
	paths.sort()
	for p: String in paths:
		var b: PackedByteArray = files[p]
		var e := {"path": p, "sha1": RomLibrary.sha1_of(b), "bytes": b.size()}
		var sl := slot_of_path(p)
		if sl > 0:
			e["slot"] = sl
		list.append(e)
	var d := _stamp(t, true)
	return {"format": FORMAT, "build": int(info.build), "build_hash": info.hash if info.hash != "" else "dev", "platform": platform_name(), "lang": Lang.code,
		"time": "%04d-%02d-%02dT%02d:%02d:%02dZ" % [d.year, d.month, d.day, d.hour, d.minute, d.second], "rom": rom_record(), "slot": last_slot(),
		"partner": {"build": partner_build}, "files": list}


## The zip's file name: tetherwalk-report-<build>-<yyyymmdd-hhmm>.zip (build 0 = a dev run)
func zip_name(t: int) -> String:
	var d := _stamp(t, false)
	return "tetherwalk-report-%d-%04d%02d%02d-%02d%02d.zip" % [BuildInfo.info().build, d.year, d.month, d.day, d.hour, d.minute]


## Builds the zip in the reports folder: {"path", "name", "manifest", "bytes"} or {"error"}. Older reports beyond the last few are removed.
func build() -> Dictionary:
	var t := _now()
	var files := gather()
	var manifest := manifest_for(files, t)
	DirAccess.make_dir_recursive_absolute(reports_dir)
	var name := zip_name(t)
	var path := reports_dir.path_join(name)
	var z := ZIPPacker.new()
	if z.open(path) != OK:
		return {"error": Lang.t("Could not prepare the report inside the app.")}
	var ok: bool = z.start_file("manifest.json") == OK and z.write_file(JSON.stringify(manifest, " ").to_utf8_buffer()) == OK and z.close_file() == OK
	var paths: Array = files.keys()
	paths.sort()
	for p: String in paths:
		if not ok:
			break
		ok = z.start_file(p) == OK and z.write_file(files[p]) == OK and z.close_file() == OK
	z.close()
	if not ok:
		DirAccess.remove_absolute(path)
		return {"error": Lang.t("Could not prepare the report inside the app.")}
	_prune(reports_dir, KEEP_REPORTS, ".zip", name)
	return {"path": path, "name": name, "manifest": manifest, "bytes": FileAccess.get_file_as_bytes(path).size()}


# Keeps the newest `keep` files of `dir` ending in `ext` (by name: they carry their date), never `spare`
func _prune(dir: String, keep: int, ext: String, spare := "") -> void:
	var names: Array = []
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(ext):
			names.append(f)
	names.sort()
	while names.size() > keep:
		var f: String = names.pop_front()
		if f != spare:
			DirAccess.remove_absolute(dir.path_join(f))


## What the confirmation promises, in one sentence
static func contents_text() -> String:
	return Lang.t("It sends your saves, the checkpoints, your settings and the error report; never the ROM.")


# ---- sending it --------------------------------------------------------------------------------------------------------------------

## Hands the zip to Android's share sheet through the plugin. "" = the sheet is open; otherwise a code: "no_plugin" (this build has no
## share call), or what the plugin said. The caller falls back to a save dialog on anything but "".
static func share(path: String, plugin: Object = null) -> String:
	var p: Object = plugin
	if p == null and Engine.has_singleton("LocalHotspot"):
		p = Engine.get_singleton("LocalHotspot")
	if not AndroidPlugin.has(p, "share_file"):
		return "no_plugin"
	return str(p.call("share_file", ProjectSettings.globalize_path(path), MIME))


## Copies the built zip to the place the player picked in a save dialog (a path, or a content:// URI on Android): "" or the reason
static func copy_to(from: String, to: String) -> String:
	var data := FileAccess.get_file_as_bytes(from)
	if data.is_empty():
		return "unreadable"
	return "" if Portal.write_whole(to, data) == OK else "cannot_write"


# ---- reading a bundle --------------------------------------------------------------------------------------------------------------

static func safe_path(p: String) -> bool:
	return p != "" and not p.begins_with("/") and not p.contains("..") and not p.contains("\\") and not p.contains(":") and not p.ends_with("/")


## {"manifest", "files" (path -> bytes)} or {"error", "raw"}: the zip is read whole (size-capped), the manifest checked, every listed
## file compared with its size and sha1. A bundle comes from a stranger's phone: hostile paths are refused.
func read_zip(path: String) -> Dictionary:
	var z := ZIPReader.new()
	if z.open(path) != OK:
		return _bad("not a zip")
	var files := {}
	var total := 0
	for n in z.get_files():
		if n.ends_with("/"):
			continue
		if not safe_path(n):
			z.close()
			return _bad("unsafe path " + n)
		var b := z.read_file(n)
		total += b.size()
		if b.size() > MAX_FILE or total > MAX_TOTAL:
			z.close()
			return _bad("too big")
		files[n] = b
	z.close()
	if not files.has("manifest.json"):
		return _bad("no manifest")
	var m: Variant = JSON.parse_string(files["manifest.json"].get_string_from_utf8())
	if not m is Dictionary or not m.get("rom") is Dictionary:
		return _bad("bad manifest")
	if not (m.get("format") is float or m.get("format") is int) or int(m.format) < 1:
		return _bad("no format")
	if int(m.format) > FORMAT:
		return {"error": Lang.t("This report was made by a newer Tetherwalk. Update the app first."), "raw": "format %d" % int(m.format)}
	for e in m.get("files", []):
		if not e is Dictionary or not files.has(str(e.get("path", ""))):
			return _bad("missing file " + str(e))
		var b: PackedByteArray = files[e.path]
		if b.size() != int(e.get("bytes", -1)) or RomLibrary.sha1_of(b) != str(e.get("sha1", "")):
			return _bad("damaged " + str(e.path))
	return {"manifest": m, "files": files}


func _bad(raw: String) -> Dictionary:
	return {"error": Lang.t("That file is not a Tetherwalk report, or it is damaged."), "raw": raw}


# ---- restoring a bundle ------------------------------------------------------------------------------------------------------------

## True when the game the report ran is in this app: a ROM by its file, a hack by its index
func has_game(rom: Dictionary) -> bool:
	var sha := str(rom.get("sha1", ""))
	if sha.length() != 40:
		return false
	if rom.get("hack") != null:
		return hacks.exists(sha)
	return FileAccess.file_exists(library.rom_path(sha))


## The undo file's key suffix of a slot: "" (1), "_alone" (2), "_s3" ... (3 to 6)
static func undo_suffix(slot: int) -> String:
	if slot == RomLibrary.SLOT_TOGETHER:
		return ""
	return "_alone" if slot == RomLibrary.SLOT_ALONE else "_s%d" % slot


## A bundle's sidecar for game `sha` (saves/<sha1>.slots.json) as a dictionary with a "slots" dictionary, {} when there is none or it is damaged
static func sidecar_of(files: Dictionary, sha: String) -> Dictionary:
	var path := "saves/%s%s" % [sha, SlotStore.SUFFIX]
	if not files.has(path):
		return {}
	var v: Variant = JSON.parse_string(files[path].get_string_from_utf8())
	return v if v is Dictionary and v.get("slots") is Dictionary else {}


## What restoring a bundle would do: {"ok", "sha1", "name", "format", "has_save", "checkpoints" (count), "has_save_alone", "checkpoints_alone", "has_cfg",
## "has_personal", "has_sidecar", "slots", "conflicts", "files", "manifest"} or {"error"}. Refuses a bundle whose game is not in the library and names the
## missing dump. Nothing changes.
##   slots      slot number -> {"has_save", "checkpoints", "record" (the bundle has its record), "kind", "on_device" (a game is there now),
##              "differs" (that game is not the bundle's), "restore" (it will be written)}; only the slots the bundle holds something of.
##              has_save / checkpoints and their _alone twins (slots 1 and 2) count only slots that will be written.
##   conflicts  the slots the bundle would replace a different game in (the confirmation names them; nothing is replaced silently)
## opts (all optional): "slots": [n, ...] restores only those; "keep_existing": true leaves every slot that already holds a different game alone
## (the rest still restores); a slot the bundle does not hold is never touched either way.
func plan_restore(path: String, opts := {}) -> Dictionary:
	var r := read_zip(path)
	if r.has("error"):
		return r
	var rom: Dictionary = r.manifest.rom
	var sha := str(rom.get("sha1", ""))
	if not RegEx.create_from_string(SHA_RE).search(sha):
		return {"error": Lang.t("This report has no game in it, so there is nothing to restore."), "raw": "no rom sha1"}
	if not has_game(rom):
		var base := str(rom.get("base_sha1", ""))
		var missing := game_name(sha) if rom.get("hack") != null else game_name(base if base != "" else sha)
		if missing == Lang.t("this game"):
			missing = str(rom.get("id", "?"))
		return {"error": Lang.t("This report is from %s, which is not in this app. Add it first, then try again.") % missing, "raw": "missing " + sha, "missing": missing}
	var cfg_bytes: PackedByteArray = r.files.get("portal.cfg", PackedByteArray())
	var out := {"ok": true, "sha1": sha, "name": game_name(sha), "format": int(r.manifest.format), "has_cfg": not cfg_bytes.is_empty(), "has_personal": false,
		"files": r.files, "manifest": r.manifest, "conflicts": [], "slots": {}}
	if not cfg_bytes.is_empty():
		var c := ConfigFile.new()
		out.has_personal = c.parse(cfg_bytes.get_string_from_utf8()) == OK and c.has_section("personal")
	var side := sidecar_of(r.files, sha)
	out["has_sidecar"] = not side.is_empty()
	var only: Variant = opts.get("slots")
	var keep: bool = opts.get("keep_existing", false) == true
	for n in range(1, RomLibrary.MAX_SLOTS + 1): # The pair's game (slot 1) and the player's own (2); slots 3 to 6 too
		var tag := RomLibrary.slot_tag(n)
		var cps := 0
		var has_cp_index := false
		for p: String in r.files:
			if p.begins_with("checkpoints/%s%s/" % [sha, tag]) and p.ends_with(".ss"):
				cps += 1
			if p == "checkpoints/%s%s/index.json" % [sha, tag]:
				has_cp_index = true
		var save_path := "saves/%s%s.sav" % [sha, tag]
		var has_save: bool = r.files.has(save_path)
		var rec: Variant = side.get("slots", {}).get(str(n))
		var record: bool = rec is Dictionary
		var checkpoints := cps if has_cp_index else 0
		if not has_save and checkpoints == 0 and not record:
			continue
		var on_device: bool = library.slot_has_game(sha, n)
		var differs: bool = on_device and not (has_save and FileAccess.get_file_as_bytes(library.save_path(sha, n)) == r.files[save_path])
		var files_held := has_save or checkpoints > 0
		var go := true
		if only is Array and not only.has(n):
			go = false
		if on_device and not files_held: # a record with no game would sit on a started run's slot: the run keeps its own
			go = false
		if keep and differs:
			go = false
		if differs and files_held:
			out.conflicts.append(n)
		out.slots[n] = {"has_save": has_save, "checkpoints": checkpoints, "record": record, "kind": str(rec.get("kind", "")) if record else "", "on_device": on_device,
			"differs": differs, "restore": go}
	for n in [RomLibrary.SLOT_TOGETHER, RomLibrary.SLOT_ALONE]:
		var si: Dictionary = out.slots.get(n, {})
		var suffix := "_alone" if n == RomLibrary.SLOT_ALONE else ""
		out["has_save" + suffix] = si.get("restore", false) and si.get("has_save", false)
		out["checkpoints" + suffix] = si.checkpoints if si.get("restore", false) else 0
	return out


## The lines the confirmation shows for a plan_restore result: each one names the slot it goes to. Slots 1 and 2 keep the original wording; slots 3 to 6
## say "Slot N · " (an existing string) before the same line, by the kind the bundle's record gave the slot.
func restore_lines(p: Dictionary) -> Array:
	var lines: Array = []
	var slots: Dictionary = p.get("slots", {})
	var nums: Array = slots.keys()
	nums.sort()
	for n: int in nums:
		var si: Dictionary = slots[n]
		if not si.restore:
			continue
		var alone: bool = str(si.kind if si.kind != "" else SlotStore.legacy_kind(n)) == SlotStore.KIND_ALONE # the record's kind; no record: the place's old kind
		# the literals stay in this order (Together, then Alone): lang/en.json lists the keys by first appearance
		var save_line: String = Lang.t("Together: the save of %s.") % p.name
		var cp_line: String = Lang.t("Together: checkpoints of %s: %d.") % [p.name, si.checkpoints]
		if alone:
			save_line = Lang.t("Alone: the save of %s.") % p.name
			cp_line = Lang.t("Alone: checkpoints of %s: %d.") % [p.name, si.checkpoints]
		if n > RomLibrary.SLOT_ALONE:
			save_line = Lang.t(SLOT_LINE) % [n, save_line]
			cp_line = Lang.t(SLOT_LINE) % [n, cp_line]
		if si.has_save:
			lines.append(save_line)
		if si.checkpoints > 0:
			lines.append(cp_line)
	if p.has_cfg:
		lines.append(Lang.t("Your settings."))
	return lines


## Writes what a plan holds; what it replaces is copied first into backups/<time>/. {"backup": name, "cfg": bool} or {"error"}.
## Only the slots the plan marks "restore" are touched: their save, checkpoints and record. The device's records of every other slot stay, as do
## its files. A bundle with a sidecar (format 3) merges its records into the device's; one without (formats 1 and 2) drops the device's records
## of the slots it replaces, so the lazy migration (slot_store.gd) rebuilds them from the restored portal.cfg sections.
func apply_restore(p: Dictionary) -> Dictionary:
	var sha: String = p.sha1
	var undo := {"sha1": sha, "cfg": null, "sidecar": null}
	var b := _new_backup()
	if b == "":
		return {"error": Lang.t("Could not keep a backup, so nothing was changed. Free some space and try again.")}
	var todo: Array = []
	for n in range(1, RomLibrary.MAX_SLOTS + 1):
		if not p.slots.has(n) or not p.slots[n].restore:
			continue
		todo.append(n)
		var sfx := undo_suffix(n)
		if p.slots[n].has_save:
			undo["save" + sfx] = _backup_file(library.save_path(sha, n), b.path_join("save%s.sav" % sfx))
			if undo["save" + sfx] == null:
				return _abort_backup(b)
		if p.slots[n].checkpoints > 0:
			undo["checkpoints" + sfx] = _backup_checkpoints(library.checkpoints_path(sha, n), b.path_join("checkpoints" + sfx))
			if undo["checkpoints" + sfx] == null:
				return _abort_backup(b)
	var side_path: String = library.saves_dir.path_join(sha + SlotStore.SUFFIX)
	var side := _merged_sidecar(p, todo, side_path)
	if side.action != "none":
		undo.sidecar = _backup_file(side_path, b.path_join("slots.json"))
		if undo.sidecar == null:
			return _abort_backup(b)
	if p.has_cfg:
		undo.cfg = _backup_file(config_path, b.path_join("portal.cfg"))
		if undo.cfg == null:
			return _abort_backup(b)
	if _write_undo(b, undo) != OK:
		return _abort_backup(b)
	for n: int in todo:
		var tag := RomLibrary.slot_tag(n)
		var save_dest: String = library.save_path(sha, n)
		var cp_dir: String = library.checkpoints_path(sha, n)
		if p.slots[n].has_save:
			DirAccess.make_dir_recursive_absolute(save_dest.get_base_dir())
			if Portal.write_atomic(save_dest, p.files["saves/%s%s.sav" % [sha, tag]]) != OK:
				return {"error": Lang.t("Could not write the restored files. Free some space and try again."), "backup": b.get_file()}
		if p.slots[n].checkpoints > 0:
			var index_name := "checkpoints/%s%s/index.json" % [sha, tag]
			var index: PackedByteArray = _keeping_keys(p.files.get(index_name, PackedByteArray()), cp_dir)
			_clear_checkpoints(cp_dir)
			DirAccess.make_dir_recursive_absolute(cp_dir)
			for path: String in p.files:
				if path.begins_with("checkpoints/%s%s/" % [sha, tag]) and (path.ends_with(".ss") or path.ends_with("/index.json")) and path.count("/") == 2:
					if _id_ok(path.get_file()) and Portal.write_atomic(cp_dir.path_join(path.get_file()), index if path == index_name else p.files[path]) != OK:
						return {"error": Lang.t("Could not write the restored files. Free some space and try again."), "backup": b.get_file()}
	if side.action == "write":
		DirAccess.make_dir_recursive_absolute(side_path.get_base_dir())
		if Portal.write_atomic(side_path, side.bytes) != OK:
			return {"error": Lang.t("Could not write the restored files. Free some space and try again."), "backup": b.get_file()}
	elif side.action == "delete":
		if not _remove_file(side_path):
			return {"error": Lang.t("Could not write the restored files. Free some space and try again."), "backup": b.get_file()}
	if p.has_cfg:
		if Portal.write_atomic(config_path, _keeping_secrets(p.files["portal.cfg"])) != OK:
			return {"error": Lang.t("Could not write the restored files. Free some space and try again."), "backup": b.get_file()}
	_prune_backups(b.get_file())
	return {"backup": b.get_file(), "cfg": p.has_cfg, "slots": todo}


# What the device's sidecar becomes when the slots in `todo` are restored: {"action": "none" | "write" | "delete", "bytes"}.
# Bundle with a sidecar: the device's records, with each restored slot's replaced by the bundle's (or dropped when the bundle has none for it);
# if that comes out equal to the bundle's own sidecar its bytes are written as they came. Bundle without: the restored slots' records are dropped.
func _merged_sidecar(p: Dictionary, todo: Array, path: String) -> Dictionary:
	if todo.is_empty():
		return {"action": "none"}
	var theirs := sidecar_of(p.files, p.sha1)
	var mine: Dictionary = {}
	if FileAccess.file_exists(path):
		var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		mine = v if v is Dictionary and v.get("slots") is Dictionary else {}
	if theirs.is_empty():
		if mine.is_empty():
			return {"action": "none"}
		for n: int in todo:
			mine.slots.erase(str(n))
		if mine.slots.is_empty():
			return {"action": "delete"}
		return {"action": "write", "bytes": JSON.stringify(mine, "\t", true).to_utf8_buffer()}
	var merged: Dictionary = mine
	if mine.is_empty():
		merged = theirs.duplicate(true) # the bundle's own fields (format, unknown ones); its records come back one by one below
		merged["slots"] = {}
	for n: int in todo:
		if theirs.slots.get(str(n)) is Dictionary:
			merged.slots[str(n)] = theirs.slots[str(n)]
		else:
			merged.slots.erase(str(n))
	if merged == theirs:
		return {"action": "write", "bytes": p.files["saves/%s%s" % [p.sha1, SlotStore.SUFFIX]]}
	return {"action": "write", "bytes": JSON.stringify(merged, "\t", true).to_utf8_buffer()}


func _id_ok(file: String) -> bool:
	return file == "index.json" or RegEx.create_from_string(ID_RE).search(file.get_basename()) != null


# ---- a .sav from another emulator --------------------------------------------------------------------------------------------------

## Does this 128 KiB flash image hold a saved Gen 3 game? (a sector marked with a signature at offset 0xFF8: RomLibrary.holds_game)
static func has_saved_game(data: PackedByteArray) -> bool:
	return RomLibrary.holds_game(data)


## What importing the file would do for the picked game, into `slot` (1 to 6; any place takes either kind):
## {"ok", "sha1", "name", "slot", "kind", "new_record", "data", "had_save", "other_game", "unsure", "about"} or {"error"}. Nothing changes.
## "other_game" is SavePeek.family of a file from other games than the picked one ("" = the same, or one of the two is not known), "unsure"
## says the file holds no complete saved game, "about" is what it says of itself (play time, badges, team); none of the three refuses. `kind` is the kind of the slot's record;
## a slot with no record yet gets `kind` as given ("together" or "alone", the player's choice for a new game; empty or unknown = the number's old
## kind, SlotStore.legacy_kind, the fallback for callers that name no kind) and `new_record` is true: apply_sav creates the record, so the kind is
## written down, never implied by the slot number. A slot that has a record keeps its own kind whatever is asked.
func plan_sav(path: String, slot := 1, kind := "") -> Dictionary:
	if selected == "":
		return {"error": Lang.t("Pick a ROM first, then import its save."), "raw": "no game"}
	if not RomLibrary.slot_ok(slot):
		return {"error": Lang.t("Could not read that file."), "raw": "bad slot %d" % slot}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"error": Lang.t("Could not read that file."), "raw": "unreadable"}
	var data := f.get_buffer(SAV_SIZES[-1] + 1)
	f.close()
	if not SAV_SIZES.has(data.size()):
		return {"error": Lang.t("This file cannot be brought in. It should be a .sav (or .srm) of 128 KB, made by saving in the game's own menu. A save state does not work."), "raw": "size %d" % data.size()}
	if not has_saved_game(data):
		return {"error": Lang.t("That file holds no saved game."), "raw": "no signature"}
	var rec: Dictionary = _slot_store().get_slot(selected, slot, _config())
	var k := str(rec.get("kind", kind))
	if not SlotStore.KINDS.has(k):
		k = SlotStore.legacy_kind(slot)
	var hack_id := ""
	for h in RomHacks.HACKS:
		if h.sha1 == selected:
			hack_id = h.id
	var game := SavePeek.game_of(selected, hack_id)
	var mine := SavePeek.family_of(game)
	var theirs := SavePeek.family(data)
	var other := theirs if mine != "" and theirs != "" and theirs != mine else ""
	if other != "": # read with its own game's layout; Ruby and Sapphire have none here, so only their play time is said
		game = {"frlg": "bpre", "emerald": "bpee"}.get(other, "")
	var seen := SavePeek.peek(data, game)
	var about := PackedStringArray()
	if seen.minutes >= 0:
		about.append(PlayTime.text(seen.minutes))
	if SavePeek.text(seen) != "":
		about.append(SavePeek.text(seen))
	return {"ok": true, "sha1": selected, "name": game_name(), "slot": slot, "kind": k, "new_record": rec.is_empty(), "data": data,
		"had_save": FileAccess.file_exists(library.save_path(selected, slot)), "other_game": other, "unsure": not SavePeek.whole(data),
		"about": " · ".join(about)}


## The question for a file from another game (plan_sav's "other_game")
static func other_game_text(p: Dictionary) -> String:
	match str(p.other_game):
		"frlg":
			return Lang.t("This save looks like one from Pokémon FireRed or LeafGreen, and this game is %s. The game would not read it well: add FireRed or LeafGreen and import it there.") % p.name
		"emerald":
			return Lang.t("This save looks like one from Pokémon Emerald, and this game is %s. The game would not read it well: add Emerald and import it there.") % p.name
	return Lang.t("This save looks like one from Pokémon Ruby or Sapphire, and this game is %s. The game would not read it well. Ruby and Sapphire are not supported.") % p.name


## The confirmation's lines about the file itself
static func file_lines(p: Dictionary) -> Array:
	var out: Array = []
	if p.about != "":
		out.append(Lang.t("In the file: %s") % p.about)
	if p.unsure:
		out.append(Lang.t("The app could not find a complete saved game in this file, so it may be damaged."))
	return out


## The picked game's six places for the import dialog (SlotStore.list rows), [] with no game picked
func slot_rows() -> Array:
	return _slot_store().list(selected, _config()) if selected != "" else []


## The first free place a new game of `kind` takes (SlotStore.free_slot: the kind's usual number first), 0 when all six are taken
func free_slot(kind: String) -> int:
	return _slot_store().free_slot(selected, kind, _config()) if selected != "" else 0


func _slot_store() -> SlotStore:
	return SlotStore.new(library)


# portal.cfg as it is on disk (the legacy sections a record is adopted from), null when there is none
func _config() -> ConfigFile:
	var c := ConfigFile.new()
	return c if c.load(config_path) == OK else null


func apply_sav(p: Dictionary) -> Dictionary:
	var slot := int(p.get("slot", 1))
	var suffix := undo_suffix(slot)
	var undo := {"sha1": p.sha1, "save": null, "checkpoints": null, "cfg": null, "save_alone": null, "checkpoints_alone": null}
	var b := _new_backup()
	if b == "":
		return {"error": Lang.t("Could not keep a backup, so nothing was changed. Free some space and try again.")}
	var dest: String = library.save_path(p.sha1, slot)
	undo["save" + suffix] = _backup_file(dest, b.path_join("save%s.sav" % suffix))
	if undo["save" + suffix] == null:
		return _abort_backup(b)
	var side_path: String = library.saves_dir.path_join(p.sha1 + SlotStore.SUFFIX)
	var new_record: bool = p.get("new_record", false) == true
	if new_record: # the slot's record goes in with the save, and an undo takes both away
		undo["sidecar"] = _backup_file(side_path, b.path_join("slots.json"))
		if undo.sidecar == null:
			return _abort_backup(b)
	if _write_undo(b, undo) != OK:
		return _abort_backup(b)
	if new_record:
		# the record first: create refuses a place that already holds files, and the save is about to be one
		var made := _slot_store().create(p.sha1, str(p.get("kind", SlotStore.legacy_kind(slot))), slot, {}, {"origin": "imported"}, _config())
		if made.has("error"):
			return {"error": Lang.t("Could not write the restored files. Free some space and try again."), "backup": b.get_file()}
	DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
	if Portal.write_atomic(dest, p.data) != OK:
		if new_record: # nothing came of it: the sidecar goes back as it was
			if undo.sidecar == true:
				Portal.write_atomic(side_path, FileAccess.get_file_as_bytes(b.path_join("slots.json")))
			else:
				DirAccess.remove_absolute(side_path)
		return {"error": Lang.t("Could not write the restored files. Free some space and try again."), "backup": b.get_file()}
	_prune_backups(b.get_file())
	return {"backup": b.get_file(), "cfg": false}


# ---- backups and the undo ----------------------------------------------------------------------------------------------------------

func _new_backup() -> String:
	var d := _stamp(_now(), false)
	var base := backups_dir.path_join("%04d%02d%02d-%02d%02d%02d" % [d.year, d.month, d.day, d.hour, d.minute, d.second])
	var path := base
	var k := 1
	while DirAccess.dir_exists_absolute(path):
		path = "%s-%d" % [base, k]
		k += 1
	return path if DirAccess.make_dir_recursive_absolute(path) == OK else ""


# Copies `from` to `to`: true = it existed and was kept, false = there was nothing there, null = the copy failed
func _backup_file(from: String, to: String) -> Variant:
	if not FileAccess.file_exists(from):
		return false
	var data: Variant = _read(from)
	return true if data != null and Portal.write_atomic(to, data) == OK else null


# The same for a folder's files: true / false (no folder) / null (any one of them was not kept)
func _backup_checkpoints(dir: String, to: String) -> Variant:
	if not DirAccess.dir_exists_absolute(dir):
		return false
	if DirAccess.open(dir) == null or DirAccess.make_dir_recursive_absolute(to) != OK:
		return null
	for f in DirAccess.get_files_at(dir):
		if _backup_file(dir.path_join(f), to.path_join(f)) != true:
			return null
	return true


# The whole file, null when it cannot be read to its end
static func _read(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var length := f.get_length()
	var data := f.get_buffer(length)
	return data if data.size() == length else null


static func _remove_file(path: String) -> bool:
	return not FileAccess.file_exists(path) or DirAccess.remove_absolute(path) == OK


# A backup that could not be completed: it is removed (it must not count as one of the kept ones) and nothing has been touched
func _abort_backup(backup: String) -> Dictionary:
	_remove_tree(backup)
	return {"error": Lang.t("Could not keep a backup, so nothing was changed. Free some space and try again.")}


# A restore replaces the checkpoint store: the index and the states go, anything else (pair statistics) stays
func _clear_checkpoints(dir: String) -> void:
	for f in _checkpoint_files(dir):
		DirAccess.remove_absolute(dir.path_join(f))


func _checkpoint_files(dir: String) -> Array:
	if not DirAccess.dir_exists_absolute(dir):
		return []
	return Array(DirAccess.get_files_at(dir)).filter(func(f: String): return CpIndex.NAMES.has(f) or f.ends_with(".ss") or f.ends_with(".ss.tmp"))


func _write_undo(backup: String, undo: Dictionary) -> Error:
	return Portal.write_atomic(backup.path_join("undo.json"), JSON.stringify(undo).to_utf8_buffer())


func _prune_backups(spare: String) -> void:
	var names: Array = []
	for d in DirAccess.get_directories_at(backups_dir):
		names.append(d)
	names.sort()
	while names.size() > KEEP_BACKUPS:
		var d: String = names.pop_front()
		if d != spare:
			_remove_tree(backups_dir.path_join(d))


func _remove_tree(dir: String) -> void:
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_remove_tree(dir.path_join(d))
	DirAccess.remove_absolute(dir)


## The newest backup's folder name, "" when there is none
func latest_backup() -> String:
	if not DirAccess.dir_exists_absolute(backups_dir):
		return ""
	var names: Array = []
	for d in DirAccess.get_directories_at(backups_dir):
		if FileAccess.file_exists(backups_dir.path_join(d).path_join("undo.json")):
			names.append(d)
	names.sort()
	return names[-1] if not names.is_empty() else ""


## Puts the newest backup back (what did not exist before is removed) and drops it. {"cfg": bool} or {"error"}
## The backup is dropped only when everything went back: all of it is read first, then written, and only then is anything removed.
func undo_last() -> Dictionary:
	var name := latest_backup()
	if name == "":
		return {"error": Lang.t("There is nothing to undo.")}
	var b := backups_dir.path_join(name)
	var undo: Variant = JSON.parse_string(FileAccess.get_file_as_string(b.path_join("undo.json")))
	if not undo is Dictionary or not RegEx.create_from_string(SHA_RE).search(str(undo.get("sha1", ""))):
		return {"error": Lang.t("There is nothing to undo.")}
	var failed := {"error": Lang.t("Could not write the restored files. Free some space and try again."), "backup": name}
	var sha: String = undo.sha1
	var writes := {} # destination -> the backup file that goes there
	var removes: Array = []
	for slot in range(1, RomLibrary.MAX_SLOTS + 1):
		var suffix := undo_suffix(slot)
		if undo.get("save" + suffix) != null:
			var dest: String = library.save_path(sha, slot)
			if undo["save" + suffix] == true:
				writes[dest] = b.path_join("save%s.sav" % suffix)
			else:
				removes.append(dest)
		if undo.get("checkpoints" + suffix) != null:
			var cp: String = library.checkpoints_path(sha, slot)
			var kept := b.path_join("checkpoints" + suffix)
			var held := PackedStringArray()
			if undo["checkpoints" + suffix] == true:
				if DirAccess.open(kept) == null:
					return failed
				held = DirAccess.get_files_at(kept)
				for f in held:
					writes[cp.path_join(f)] = kept.path_join(f)
			for f in _checkpoint_files(cp):
				if not held.has(f):
					removes.append(cp.path_join(f))
	if undo.get("sidecar") != null: # The slot records go back too
		var side_path: String = library.saves_dir.path_join(sha + SlotStore.SUFFIX)
		if undo.sidecar == true:
			writes[side_path] = b.path_join("slots.json")
		else:
			removes.append(side_path)
	var cfg_back := false
	if undo.get("cfg") != null:
		cfg_back = true
		if undo.cfg == true:
			writes[config_path] = b.path_join("portal.cfg")
		else:
			removes.append(config_path)
	var data := {}
	for dest: String in writes:
		data[dest] = _read(writes[dest])
		if data[dest] == null:
			return failed
	for dest: String in data:
		DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
		if Portal.write_atomic(dest, data[dest]) != OK:
			return failed
		if dest == config_path:
			failed["cfg"] = true # back already, also if a file further on cannot be removed: the screen loads it
	for path: String in removes:
		if not _remove_file(path):
			return failed
	_remove_tree(b)
	return {"cfg": cfg_back}


# ---- the lobby footer --------------------------------------------------------------------------------------------------------------

## The affiliation line with the version under it, small
static func footer(disclaimer: Control) -> Control:
	var box := VBoxContainer.new()
	box.name = "lobby_footer"
	box.add_child(disclaimer)
	var v: Label = preload("res://ui.gd").label(BuildInfo.text(), "DimLabel")
	v.name = "version_label"
	box.add_child(v)
	return box
