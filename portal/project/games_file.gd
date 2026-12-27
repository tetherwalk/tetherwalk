# SPDX-License-Identifier: GPL-3.0-or-later

## Moving to another phone or PC: ONE zip with every game of this device, and the way back in (Save files > "Copy all my games to a
## file..." and "Bring my games from a file..."). In it: every battery save, adventure diary, slot record and checkpoint folder of every game,
## the achievements, the host's find words of the pairs that move (join_game.gd) and the player's name; manifest.json says
## {"kind": KIND, "format": FORMAT} and every file's size and sha1. NEVER a ROM, a patch, a modified game's file, portal.cfg, a key of
## the portal or a seat secret, a crash report. The checkpoint index does carry the secret of each pair (docs/protocol.md, "Pair proof"): on
## the new device it is what shows the partner who this is, so the file is for the player alone and not to be given to anybody.
##
## The way in only ever writes into places that are free: nothing on the device is replaced. A game goes to its own save file number when
## that one is free, else to the next free one, else it is left out and said; one that is here already is skipped. Each game is all or
## nothing: a journal (saves/.moving.json) lists what is about to be written, and recover() (app start, and before every import) takes a
## half-written game away again. The rotating copies, deleted games and before-coop copies stay on the old device.
extends RefCounted

const Lang := preload("res://lang.gd")
const RomLibrary := preload("res://rom_library.gd")
const RomHacks := preload("res://rom_hacks.gd")
const SlotStore := preload("res://slot_store.gd")
const Portal := preload("res://portal.gd")
const BuildInfo := preload("res://build_info.gd")
const PlayTime := preload("res://play_time.gd")
const AchStore := preload("res://achievements_store.gd")
const Seats := preload("res://seats.gd")

const KIND := "tetherwalk-games"
const FORMAT := 1
const BIG := 52428800 # over this the size is said before the file is written
const MAX_FILE := 67108864 # one entry, unpacked
const MAX_ALL := 1073741824 # all entries unpacked, and the zip itself
const MAX_ENTRIES := 20000
const MAX_SAV := 1048576
const JOURNAL := ".moving.json"
const SHA := "[0-9a-f]{40}"
const TAG := "(\\.solo|\\.s[3-6])?"

var lib: RomLibrary
var hacks # HackLibrary
var store: SlotStore
var config_path := "user://portal.cfg"
var cfg := ConfigFile.new() # the app's live portal.cfg object
var achievements: AchStore # the app's live store; null = read the one beside portal.cfg


func _init(library: RomLibrary, hack_lib = null) -> void:
	lib = library
	hacks = hack_lib if hack_lib != null else preload("res://hack_library.gd").new()
	store = SlotStore.new(library)


# ---- where things are -------------------------------------------------------------------------------------------------------------

# A modified game's saves live in a folder of their own, whether or not this device holds its file yet
func _saves_dir(sha: String, modified: bool) -> String:
	return str(lib.saves_dir).path_join("modified").path_join(sha) if modified else str(lib.saves_dir)


func _save(sha: String, n: int, modified: bool) -> String:
	return _saves_dir(sha, modified).path_join("%s%s.sav" % [sha, RomLibrary.slot_tag(n)])


func _diary(sha: String, n: int, modified: bool) -> String:
	return _saves_dir(sha, modified).path_join("%s%s.diary.json" % [sha, RomLibrary.slot_tag(n)])


func _achievements_path() -> String:
	return config_path.get_base_dir().path_join("achievements.json")


func have_game(sha: String) -> bool:
	return FileAccess.file_exists(lib.rom_path(sha)) or hacks.exists(sha) or FileAccess.file_exists(lib.mods_root().path_join(sha + ".cfg"))


func _name_of(sha: String, fallback: String) -> String:
	for h in RomHacks.HACKS:
		if h.sha1 == sha:
			return h.name
	for r in RomLibrary.SUPPORTED:
		if r.sha1 == sha:
			return r.name
	var c := ConfigFile.new()
	if c.load(lib.mods_root().path_join(sha + ".cfg")) == OK:
		fallback = str(c.get_value("game", "name", fallback))
	var clean := SlotStore.clean_name(fallback)
	return clean if clean != "" else Lang.t("this game")


# The records of a game. A clean game adopts files that have none, as everywhere in the app; a modified game's are only read
func _records(sha: String, modified: bool) -> Dictionary:
	if not modified:
		return store.load_store(sha, cfg)
	var path := store.sidecar_path(sha)
	var got: Dictionary = SlotStore._read(path) if FileAccess.file_exists(path) else {}
	return got if not got.is_empty() else SlotStore._empty(sha)


# ---- the way out ------------------------------------------------------------------------------------------------------------------

## Every game that has something on this device: sha1 -> true when it is a modified one
func games_on_device() -> Dictionary:
	var out := {}
	var file := RegEx.create_from_string("^(" + SHA + ")(\\.solo|\\.s[3-6])?(\\.sav|\\.diary\\.json|\\.slots\\.json)?$")
	for dir: String in [str(lib.saves_dir), str(lib.checkpoints_dir)]:
		if not DirAccess.dir_exists_absolute(dir):
			continue
		for f in Array(DirAccess.get_files_at(dir)) + Array(DirAccess.get_directories_at(dir)):
			var m := file.search(f)
			if m != null:
				out[m.get_string(1)] = false
	var mods := str(lib.saves_dir).path_join("modified")
	if DirAccess.dir_exists_absolute(mods):
		for d in DirAccess.get_directories_at(mods):
			if d.length() == 40 and SlotStore.sha_ok(d):
				out[d] = true
	return out


## What the copy will hold, read now: {"files": {zip path: bytes}, "games": [{sha1, name, modified, slots}], "find_words", "copied":
## [[sha1, slot, minutes]], "unreadable": [line], "bytes"}. A save file of which anything cannot be read stays out whole and is named.
func collect() -> Dictionary:
	var out := {"files": {}, "games": [], "find_words": {}, "copied": [], "unreadable": [], "bytes": 0}
	var games := games_on_device()
	var words: Variant = cfg.get_value("portal", "find_words", {})
	var shas := games.keys()
	shas.sort()
	for sha: String in shas:
		var modified: bool = games[sha]
		var side := store.sidecar_path(sha)
		if FileAccess.file_exists(side) and FileAccess.open(side, FileAccess.READ) == null:
			out.unreadable.append(_name_of(sha, "")) # its names and pairs: the game stays out whole
			continue
		var records: Dictionary = _records(sha, modified).slots
		var kept := {}
		var slots: Array = []
		for n in range(1, RomLibrary.MAX_SLOTS + 1):
			var sources := {} # zip path -> device path
			var prefix := "saves/modified/%s/" % sha if modified else "saves/"
			for path: String in [_save(sha, n, modified), _diary(sha, n, modified)]:
				if FileAccess.file_exists(path):
					sources[prefix + path.get_file()] = path
			var cp := lib.checkpoints_path(sha, n)
			var listed := true
			if DirAccess.dir_exists_absolute(cp):
				listed = DirAccess.open(cp) != null
				for f in DirAccess.get_files_at(cp):
					if _cp_name_ok(f):
						sources["checkpoints/%s%s/%s" % [sha, RomLibrary.slot_tag(n), f]] = cp.path_join(f)
			var rec: Dictionary = records.get(str(n), {})
			if listed and sources.is_empty() and (rec.is_empty() or rec.get("provisional", false) == true):
				continue
			var read := {}
			for z: String in sources:
				var data: Variant = _read_whole(sources[z])
				if data == null:
					listed = false
					break
				read[z] = data
			if not listed:
				out.unreadable.append(SlotStore.display_name(str(rec.get("name", "")), _name_of(sha, ""), n))
				continue
			out.files.merge(read)
			slots.append(n)
			if not rec.is_empty():
				kept[str(n)] = rec.duplicate(true)
				var save: String = prefix + _save(sha, n, modified).get_file()
				if read.has(save):
					var minutes := maxi(0, PlayTime.minutes(read[save]))
					kept[str(n)]["copied"] = minutes # the file it arrives in IS its copy
					out.copied.append([sha, n, minutes])
				var pair := str(rec.get("pair", ""))
				if words is Dictionary and pair != "" and str(words.get(pair, "")) != "":
					out.find_words[pair] = str(words[pair])
		if slots.is_empty():
			continue
		if not kept.is_empty():
			out.files["saves/%s%s" % [sha, SlotStore.SUFFIX]] = JSON.stringify({"format": SlotStore.FORMAT, "sha1": sha, "slots": kept}, "\t", true).to_utf8_buffer()
		out.games.append({"sha1": sha, "name": _name_of(sha, ""), "modified": modified, "slots": slots})
	if not out.games.is_empty() and FileAccess.file_exists(_achievements_path()):
		var ach: Variant = _read_whole(_achievements_path())
		if ach == null:
			out.unreadable.append(Lang.t("Achievements"))
		else:
			out.files["achievements.json"] = ach
	for p: String in out.files:
		out.bytes += out.files[p].size()
	return out


## The zip of a collect() result, built in `work` and returned whole; empty when it could not be made
func pack(c: Dictionary, work: String) -> PackedByteArray:
	var list: Array = []
	var paths: Array = c.files.keys()
	paths.sort()
	for p: String in paths:
		list.append({"path": p, "sha1": RomLibrary.sha1_of(c.files[p]), "bytes": c.files[p].size()})
	var manifest := {"kind": KIND, "format": FORMAT, "build": int(BuildInfo.info().build), "time": int(Time.get_unix_time_from_system()),
		"games": c.games, "find_words": c.find_words, "host_name": str(cfg.get_value("portal", "host_name", "")), "files": list}
	DirAccess.make_dir_recursive_absolute(work)
	var tmp := work.path_join("out.zip")
	var z := ZIPPacker.new()
	if z.open(tmp) != OK:
		return PackedByteArray()
	var good := _zip_add(z, "manifest.json", JSON.stringify(manifest, "\t").to_utf8_buffer())
	for p: String in paths:
		good = good and _zip_add(z, p, c.files[p])
	good = z.close() == OK and good
	var data := FileAccess.get_file_as_bytes(tmp) if good else PackedByteArray()
	DirAccess.remove_absolute(tmp)
	# read back before it counts as a copy: a full disk can leave a zip that lost its end
	return data if not data.is_empty() and data.size() >= 22 and data.decode_u32(data.size() - 22) == 0x06054B50 else PackedByteArray()


static func _zip_add(z: ZIPPacker, name: String, data: PackedByteArray) -> bool:
	if z.start_file(name) != OK:
		return false
	var good := data.is_empty() or z.write_file(data) == OK
	return z.close_file() == OK and good


## After a copy that reached its place: the cards stop asking for one
func mark_copied(c: Dictionary) -> void:
	for e: Array in c.copied:
		if FileAccess.file_exists(store.sidecar_path(e[0])):
			store.update(e[0], e[1], {"copied": e[2]}, cfg)


static func _read_whole(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var length := f.get_length()
	var data := f.get_buffer(length)
	return data if data.size() == length else null


static func _cp_name_ok(name: String) -> bool:
	return RegEx.create_from_string("^[0-9A-Za-z_-]{1,64}(\\.[0-9a-z]{1,8}){1,3}$").search(name) != null


# ---- reading a file from outside --------------------------------------------------------------------------------------------------

## The unpacked sizes the zip itself declares, read before anything is unpacked (the reader allocates what is declared): "" when the
## whole list is within the limits, "nozip", "big" or "bad"
static func check_sizes(path: String, max_file := MAX_FILE, max_all := MAX_ALL) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return "nozip"
	var length := f.get_length()
	if length > max_all:
		return "big"
	var back := mini(length, 65557)
	f.seek(length - back)
	var tail := f.get_buffer(back)
	var end := -1
	for i in range(tail.size() - 22, -1, -1):
		if tail[i] == 0x50 and tail[i + 1] == 0x4B and tail[i + 2] == 5 and tail[i + 3] == 6:
			end = i
			break
	if end < 0:
		return "nozip"
	var count := tail.decode_u16(end + 10)
	var size := tail.decode_u32(end + 12)
	var start := length - back + end - size
	if count > MAX_ENTRIES or size > 8388608 or start < 0:
		return "big"
	f.seek(start)
	var dir := f.get_buffer(size)
	var at := 0
	var total := 0
	var seen := {}
	for i in count:
		if at + 46 > dir.size() or dir.decode_u32(at) != 0x02014B50:
			return "bad"
		var unpacked := dir.decode_u32(at + 24)
		var name_len := dir.decode_u16(at + 28)
		var name := dir.slice(at + 46, at + 46 + name_len).get_string_from_utf8()
		total += unpacked
		if unpacked > max_file or total > max_all:
			return "big"
		if seen.has(name):
			return "bad"
		seen[name] = true
		at += 46 + name_len + dir.decode_u16(at + 30) + dir.decode_u16(at + 32)
	return "" if at == dir.size() else "bad"


# The picked file (a path or a content:// URI) as a local file in `work`, so it is read once and cannot change under us; "" when it cannot
static func _take(path: String, work: String) -> String:
	var from := FileAccess.open(path, FileAccess.READ)
	DirAccess.make_dir_recursive_absolute(work)
	var local := work.path_join("in.zip")
	var to := FileAccess.open(local, FileAccess.WRITE)
	if from == null or to == null:
		return ""
	var total := 0
	while total <= MAX_ALL:
		var chunk := from.get_buffer(1048576)
		if chunk.is_empty():
			break
		total += chunk.size()
		if not to.store_buffer(chunk):
			return ""
	to.close()
	return local


static func _refused(text: String, raw: String) -> Dictionary:
	return {"error": text, "raw": raw}


static func _damaged(raw: String) -> Dictionary:
	return _refused(Lang.t("That file is not a copy of your games, or it is damaged. Nothing was changed."), raw)


static func _no_room(raw: String) -> Dictionary:
	return _refused(Lang.t("Could not write the restored files. Free some space and try again."), raw)


## What bringing `path` in would do, nothing changed: {"zip" (the local copy), "games": [{sha1, name, modified, have, slots: [{n, to,
## state ("new" | "same" | "full"), title, kind, role, pair, clash, files {zip path: sha1}, record}]}], "find_words", "host_name",
## "achievements" (bool)} or {"error", "raw"}. Every file is unpacked once and compared with its size and sha1.
func plan(path: String, work: String) -> Dictionary:
	var local := _take(path, work)
	if local == "":
		return _refused(Lang.t("Could not read that file."), "unreadable")
	var sizes := check_sizes(local)
	if sizes == "nozip":
		var f := FileAccess.open(local, FileAccess.READ)
		var length := f.get_length() if f != null else 0
		if length == 131072 or length == 131088:
			return _refused(Lang.t("That is a single save. Use \"Import a save (.sav)...\" on the save file it belongs to."), "a bare save")
		return _damaged("not a zip")
	if sizes != "":
		return _damaged(sizes)
	var z := ZIPReader.new()
	if z.open(local) != OK:
		return _damaged("not a zip")
	var out := _read_plan(z, work)
	z.close()
	if not out.has("error"):
		out["zip"] = local
		_place(out)
	return out


func _read_plan(z: ZIPReader, work: String) -> Dictionary:
	var names := Array(z.get_files()).filter(func(n: String) -> bool: return not n.ends_with("/")) # the packer adds folder entries of its own
	if not names.has("manifest.json"):
		return _damaged("no manifest")
	var json := JSON.new()
	if json.parse(z.read_file("manifest.json").get_string_from_utf8()) != OK or not json.data is Dictionary:
		return _damaged("bad manifest")
	var m: Dictionary = json.data
	if not m.has("kind") and m.get("rom") is Dictionary:
		return _refused(Lang.t("That is a problem report, not a copy of your games. Choose the file made with \"Copy all my games to a file...\"."), "a report")
	if str(m.get("kind", "")) != KIND or not (m.get("format") is float or m.get("format") is int) or int(m.format) < 1:
		return _damaged("kind")
	if int(m.format) > FORMAT:
		return _refused(Lang.t("This file was made by a newer Tetherwalk. Update the app first."), "format %d" % int(m.format))
	if not m.get("files") is Array or not m.get("games") is Array:
		return _damaged("lists")
	var allowed := RegEx.create_from_string("^(achievements\\.json|saves/%s%s(\\.sav|\\.diary\\.json)|saves/%s\\.slots\\.json|saves/modified/(?<m>%s)/\\k<m>%s(\\.sav|\\.diary\\.json)|checkpoints/%s%s/[0-9A-Za-z_-]{1,64}(\\.[0-9a-z]{1,8}){1,3})$" % [SHA, TAG, SHA, SHA, TAG, SHA, TAG])
	var files := {} # zip path -> sha1
	for e: Variant in m.files:
		if not e is Dictionary:
			return _damaged("entry")
		var p := str(e.get("path", ""))
		if allowed.search(p) == null or not names.has(p):
			return _damaged("path " + p)
		var b := z.read_file(p)
		if b.size() != int(e.get("bytes", -1)) or RomLibrary.sha1_of(b) != str(e.get("sha1", "")) or (p.ends_with(".sav") and b.size() > MAX_SAV):
			return _damaged("file " + p)
		files[p] = str(e.sha1)
	if names.size() != files.size() + 1:
		return _damaged("unlisted files")
	var out := {"games": [], "find_words": {}, "host_name": SlotStore.clean_name(str(m.get("host_name", ""))), "achievements": files.has("achievements.json")}
	var id := RegEx.create_from_string("^[0-9a-f]{8}$")
	if m.get("find_words") is Dictionary:
		for pair: Variant in m.find_words:
			var word := str(m.find_words[pair])
			if id.search(str(pair)) != null and id.search(word) != null:
				out.find_words[str(pair)] = word
	var done := {}
	var sha_re := RegEx.create_from_string("^" + SHA + "$")
	for g: Variant in m.games:
		if not g is Dictionary or sha_re.search(str(g.get("sha1", ""))) == null or done.has(g.sha1):
			return _damaged("game")
		var sha := str(g.sha1)
		done[sha] = true
		var modified: bool = g.get("modified", false) == true
		var records := {}
		var side := "saves/%s%s" % [sha, SlotStore.SUFFIX]
		if files.has(side):
			var tmp := work.path_join("record.json") # read with the store's own rules for a record
			if Portal.write_atomic(tmp, z.read_file(side)) != OK:
				return _no_room("record")
			records = SlotStore._read(tmp).get("slots", {})
			DirAccess.remove_absolute(tmp)
		var slots: Array = []
		for n in range(1, RomLibrary.MAX_SLOTS + 1):
			var tag := RomLibrary.slot_tag(n)
			var mine := {}
			var stem := ("saves/modified/%s/" % sha if modified else "saves/") + sha + tag
			for p: String in files:
				if p == stem + ".sav" or p == stem + ".diary.json" or p.begins_with("checkpoints/%s%s/" % [sha, tag]):
					mine[p] = files[p]
			var rec: Dictionary = records.get(str(n), {})
			if mine.is_empty() and rec.is_empty():
				continue
			for k in ["name", "partner"]:
				if rec.has(k):
					rec[k] = SlotStore.clean_name(rec[k])
			slots.append({"n": n, "files": mine, "record": rec})
		out.games.append({"sha1": sha, "name": _name_of(sha, str(g.get("name", ""))), "modified": modified, "have": have_game(sha), "slots": slots})
	return out


# ---- where each game goes ---------------------------------------------------------------------------------------------------------

# What makes two save files the same one: the save, the checkpoints the game would load from, and who it is played with
static func _print_of(save: String, checkpoints: Dictionary, rec: Dictionary, has_record: bool) -> Dictionary:
	var out := {"save": save, "cp": checkpoints}
	if save == "" and checkpoints.is_empty(): # nothing played yet: the record is all there is
		for k in ["kind", "pair", "role", "name", "partner", "created"]:
			out[k] = str(rec.get(k, ""))
	elif has_record:
		for k in ["kind", "pair", "role"]:
			out[k] = str(rec.get(k, ""))
	return out


static func _state_file(name: String) -> bool:
	return name == "index.json" or name.ends_with(".ss")


# The place `n` of this device: {} when free, else {save, cp, rec}
func _place_at(sha: String, n: int, modified: bool, records: Dictionary) -> Dictionary:
	var rec: Dictionary = records.get(str(n), {})
	var save := _save(sha, n, modified)
	var cp := lib.checkpoints_path(sha, n)
	var states := {}
	var any := FileAccess.file_exists(save)
	if DirAccess.dir_exists_absolute(cp):
		for f in DirAccess.get_files_at(cp):
			any = true
			if _state_file(f):
				states[f] = RomLibrary.sha1_of(FileAccess.get_file_as_bytes(cp.path_join(f)))
	if not any and (rec.is_empty() or rec.get("provisional", false) == true):
		return {}
	return {"save": RomLibrary.sha1_of(FileAccess.get_file_as_bytes(save)) if FileAccess.file_exists(save) else "", "cp": states, "rec": rec}


func _place(p: Dictionary) -> void:
	for g: Dictionary in p.games:
		var records: Dictionary = _records(g.sha1, g.modified).slots
		var here := {} # n -> what is there
		for n in range(1, RomLibrary.MAX_SLOTS + 1):
			here[n] = _place_at(g.sha1, n, g.modified, records)
		var used := {}
		var waiting: Array = []
		for s: Dictionary in g.slots:
			var rec: Dictionary = s.record
			var save := ""
			var states := {}
			for path: String in s.files:
				if path.begins_with("saves/") and path.ends_with(".sav"):
					save = s.files[path]
				elif path.begins_with("checkpoints/") and _state_file(path.get_file()):
					states[path.get_file()] = s.files[path]
			s["kind"] = str(rec.get("kind", SlotStore.legacy_kind(s.n)))
			s["role"] = str(rec.get("role", ""))
			s["pair"] = str(rec.get("pair", ""))
			s["title"] = SlotStore.display_name(str(rec.get("name", "")), g.name, s.n)
			s["clash"] = 0
			s["state"] = ""
			s["to"] = 0
			for n: int in here:
				var there: Dictionary = here[n]
				if not there.is_empty() and _print_of(there.save, there.cp, there.rec, not there.rec.is_empty()) == _print_of(save, states, rec, not there.rec.is_empty()):
					s.state = "same"
					s.to = n
					break
			if s.state == "":
				for n: int in here: # the same pair's story, further on or behind: said, and both are kept
					if s.pair != "" and not here[n].is_empty() and str(here[n].rec.get("pair", "")) == s.pair:
						s.clash = n
				if here[s.n].is_empty():
					s.state = "new"
					s.to = s.n
					used[s.n] = true
				else:
					waiting.append(s)
		for s: Dictionary in waiting: # after every game that keeps its number
			var usual := RomLibrary.SLOT_ALONE if s.kind == SlotStore.KIND_ALONE else RomLibrary.SLOT_TOGETHER
			var other := RomLibrary.SLOT_TOGETHER if s.kind == SlotStore.KIND_ALONE else RomLibrary.SLOT_ALONE
			s.state = "full"
			for n: int in [usual, 3, 4, 5, 6, other]:
				if here[n].is_empty() and not used.has(n):
					s.state = "new"
					s.to = n
					used[n] = true
					break


# ---- the way in -------------------------------------------------------------------------------------------------------------------

## Carries a plan() out. {"in": [[game, slot]], "failed": [game name], "cfg_failed": bool}. Game by game, all or nothing.
func apply(p: Dictionary) -> Dictionary:
	var out := {"in": [], "failed": [], "cfg_failed": false}
	recover(lib)
	var z := ZIPReader.new()
	# an earlier half that could not be taken away stays listed: nothing new is written over that list
	if FileAccess.file_exists(str(lib.saves_dir).path_join(JOURNAL)) or z.open(p.zip) != OK:
		for g: Dictionary in p.games:
			out.failed.append(g.name)
		return out
	var words := {}
	for g: Dictionary in p.games:
		var coming: Array = g.slots.filter(func(s): return s.state == "new")
		if not coming.is_empty() and not _bring(z, g, coming):
			out.failed.append(g.name)
			continue
		for s: Dictionary in g.slots:
			if s.state == "new":
				out["in"].append([g, s])
			if s.state != "full" and p.find_words.has(s.pair):
				words[s.pair] = p.find_words[s.pair]
	if p.achievements and not _join_achievements(z.read_file("achievements.json")):
		out.failed.append(Lang.t("Achievements"))
	z.close()
	out.cfg_failed = not _join_cfg(words, p.host_name)
	DirAccess.remove_absolute(p.zip)
	return out


func _bring(z: ZIPReader, g: Dictionary, coming: Array) -> bool:
	if FileAccess.file_exists(str(lib.saves_dir).path_join(JOURNAL)):
		return false
	var records := _records(g.sha1, g.modified) # before the files are there: afterwards they would be adopted with records of their own
	var writes := {} # destination -> zip path
	var journal := {"sha1": g.sha1, "files": {}, "slots": []}
	for s: Dictionary in coming:
		if not _place_at(g.sha1, s.to, g.modified, records.slots).is_empty():
			return false # taken since the plan was made
		for path: String in s.files:
			var dest := lib.checkpoints_path(g.sha1, s.to).path_join(path.get_file())
			if path.begins_with("saves/"):
				dest = _save(g.sha1, s.to, g.modified) if path.ends_with(".sav") else _diary(g.sha1, s.to, g.modified)
			if FileAccess.file_exists(dest) and path.begins_with("saves/") and path.ends_with(".sav"):
				return false
			writes[dest] = path
			# relative, so the journal still reads if the app's folder has another address next time
			journal.files[("s:" + dest.trim_prefix(str(lib.saves_dir) + "/")) if path.begins_with("saves/") else "c:" + dest.trim_prefix(str(lib.checkpoints_dir) + "/")] = s.files[path]
		journal.slots.append(s.to)
	var note := str(lib.saves_dir).path_join(JOURNAL)
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	if Portal.write_atomic(note, JSON.stringify(journal).to_utf8_buffer()) != OK:
		return false
	for dest: String in writes:
		DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
		var data := z.read_file(writes[dest])
		if not _write(dest, data):
			recover(lib)
			return false
	var recorded := false
	for s: Dictionary in coming:
		if s.record.is_empty():
			continue
		var rec: Dictionary = s.record.duplicate(true)
		rec["slot"] = s.to
		rec.erase("provisional")
		records.slots[str(s.to)] = rec
		recorded = true
	if recorded and not _write_records(g.sha1, records):
		recover(lib)
		return false
	DirAccess.remove_absolute(note)
	return true


# The two writes a check can make fail
func _write(path: String, data: PackedByteArray) -> bool:
	return Portal.write_atomic(path, data) == OK


func _write_records(sha: String, records: Dictionary) -> bool:
	return store._write(sha, records) == OK


## A game that was being written when the app was killed (or a write failed) is taken away again, unless all of it arrived. Only files
## that are still exactly what was being written go; a place somebody has touched since is left as it is.
static func recover(library: RomLibrary) -> void:
	var note := str(library.saves_dir).path_join(JOURNAL)
	if not FileAccess.file_exists(note):
		return
	var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(note))
	if not j is Dictionary or not SlotStore.sha_ok(str(j.get("sha1", ""))) or not j.get("files") is Dictionary or not j.get("slots") is Array:
		DirAccess.remove_absolute(note)
		return
	var side := str(library.saves_dir).path_join(str(j.sha1) + SlotStore.SUFFIX)
	var records: Dictionary = SlotStore._read(side) if FileAccess.file_exists(side) else {}
	var whole := true
	var touched := false
	var paths: Array = [] # only inside the saves and checkpoints folders
	for key: String in j.files:
		if key.contains("..") or not (key.begins_with("s:") or key.begins_with("c:")):
			continue
		var path := str(library.saves_dir if key.begins_with("s:") else library.checkpoints_dir).path_join(key.substr(2))
		paths.append(path)
		if not FileAccess.file_exists(path):
			whole = false
		elif RomLibrary.sha1_of(FileAccess.get_file_as_bytes(path)) != str(j.files[key]):
			touched = true
	for n: Variant in j.slots:
		whole = whole and records.get("slots", {}).has(str(int(n)))
	if whole or touched:
		DirAccess.remove_absolute(note)
		return
	var gone := true
	var states := str(library.checkpoints_dir) + "/"
	for path: String in paths:
		DirAccess.remove_absolute(path + Seats.tmp_suffix())
		if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK:
			gone = false
		var dir := path.get_base_dir()
		if dir.begins_with(states) and DirAccess.dir_exists_absolute(dir) and DirAccess.get_files_at(dir).is_empty():
			DirAccess.remove_absolute(dir)
	if not records.is_empty():
		var had := false
		for n: Variant in j.slots:
			had = records.slots.erase(str(int(n))) or had
		if had:
			gone = SlotStore.new(library)._write(str(j.sha1), records) == OK and gone
	if gone:
		DirAccess.remove_absolute(note)


func _join_achievements(data: PackedByteArray) -> bool:
	var got := AchStore.parse(data.get_string_from_utf8())
	if got.has("error"):
		return false
	var live := achievements
	if live == null:
		live = AchStore.new(_achievements_path())
		live.load_file()
	live.merge(got.entries)
	for fam: String in got.progress:
		if not live.progress.has(fam):
			live.progress[fam] = got.progress[fam]
	return live.save()


# The find words and the player's name into this device's settings: nothing that is there is changed
func _join_cfg(words: Dictionary, host_name: String) -> bool:
	var changed := false
	var mine: Variant = cfg.get_value("portal", "find_words", {})
	var joined: Dictionary = mine.duplicate() if mine is Dictionary else {}
	for pair: String in words:
		if str(joined.get(pair, "")) == "":
			joined[pair] = words[pair]
			changed = true
	if changed:
		cfg.set_value("portal", "find_words", joined)
	if host_name != "" and str(cfg.get_value("portal", "host_name", "")) == "":
		cfg.set_value("portal", "host_name", host_name)
		changed = true
	return not changed or Portal.save_cfg(cfg, config_path) == OK
