# SPDX-License-Identifier: GPL-3.0-or-later

## The library of what the player added from outside (today: borders). One folder, user://library/:
##   library.json                  the index: what there is and what is on
##   <kind>/<id>/<file>            the file as it was added (never changed)
##   <kind>/<id>/meta.json         what is needed to rebuild the index from the files
##   removed/<id>/                 what the player deleted (the last REMOVED_KEEP)
## Each entry: {id, kind, name, source (file name it came from), file, size, sha256, added (unix), on, game, extra}.
## `game` is "" for every game, else the SHA-1 of the one game it is meant for. A new kind (patches, modified games) is a new
## name in KINDS and its own importer; unknown kinds found in an index are kept as they are.
extends RefCounted

const Portal := preload("res://portal.gd")

const KINDS: Array[String] = ["border"]
const INDEX := "library.json"
const META := "meta.json"
const VERSION := 1
const REMOVED_KEEP := 5
const NAME_MAX := 60

static var root := "user://library" # the checks point it at a folder of their own

var entries: Array = [] # of Dictionary
var notice := "" # "rebuilt": the index could not be read and was made again from the files (the old one is kept beside it)
var locked := false # the index is from a newer version, or could not be kept aside: nothing is written


static func open() -> RefCounted:
	var lib: RefCounted = new()
	lib._load()
	return lib


func _load() -> void:
	var path := root.path_join(INDEX)
	if not FileAccess.file_exists(path):
		entries = _scan() # none yet, or a lost index
		return
	var parsed: Variant = _json(path)
	if parsed is Dictionary and parsed.get("entries") is Array:
		var v: Variant = parsed.get("version", 0)
		locked = (v is float or v is int) and int(v) > VERSION
		entries = []
		for e: Variant in parsed.entries:
			if _ok(e):
				entries.append(e)
		return
	# unreadable: kept beside the new one, never written over
	var keep := path + ".unreadable-%d" % int(Time.get_unix_time_from_system())
	locked = DirAccess.rename_absolute(path, keep) != OK
	entries = _scan()
	notice = "rebuilt"
	save()


static func _json(path: String) -> Variant:
	var text := FileAccess.get_file_as_string(path)
	var j := JSON.new() # parse() reports through its return value; parse_string logs an engine error for a broken file
	return j.data if text != "" and j.parse(text) == OK else null


static func _ok(e: Variant) -> bool:
	if not e is Dictionary:
		return false
	for k in ["id", "kind", "name", "file", "game"]:
		if not e.get(k) is String:
			return false
	# the id and the file name are paths under the root: nothing else is taken from an edited index
	return _plain(e.id) and _plain(e.kind) and _plain(e.file) and e.get("on") is bool


static func _plain(s: String) -> bool:
	return s != "" and s == s.get_file() and not s.begins_with(".") and not s.contains("\\") and not s.contains(":")


func _scan() -> Array:
	var out: Array = []
	for kind in KINDS:
		var dir := root.path_join(kind)
		if not DirAccess.dir_exists_absolute(dir):
			continue
		for id in DirAccess.get_directories_at(dir):
			var m: Variant = _json(dir.path_join(id).path_join(META))
			if not m is Dictionary:
				continue
			var e: Dictionary = m.duplicate()
			e.merge({"id": id, "kind": kind, "on": false, "game": ""}, true)
			if _ok(e) and FileAccess.file_exists(file_of(e)):
				out.append(e)
	out.sort_custom(func(a, b): return int(a.get("added", 0)) < int(b.get("added", 0)))
	return out


func save() -> bool:
	if locked:
		return false
	if DirAccess.make_dir_recursive_absolute(root) != OK:
		return false
	var text := JSON.stringify({"version": VERSION, "entries": entries}, "\t")
	return Portal.write_atomic(root.path_join(INDEX), text.to_utf8_buffer()) == OK


static func dir_of(e: Dictionary) -> String:
	return root.path_join(e.kind).path_join(e.id)


static func file_of(e: Dictionary) -> String:
	return dir_of(e).path_join(e.file)


func of_kind(kind: String) -> Array:
	return entries.filter(func(e): return e.kind == kind)


func get_entry(id: String) -> Dictionary:
	for e: Dictionary in entries:
		if e.id == id:
			return e
	return {}


## The entry that applies while `game` runs: the one on for that game, else the one on for every game, else {}
func active(kind: String, game: String) -> Dictionary:
	var general := {}
	for e: Dictionary in of_kind(kind):
		if not e.on or not FileAccess.file_exists(file_of(e)):
			continue
		if game != "" and e.game == game:
			return e
		if e.game == "":
			general = e
	return general


## Adds the bytes of one file. {"entry": e} or {"error": "locked" | "kind" | "same" (with "name") | "write"}
func add(kind: String, name: String, source: String, file: String, data: PackedByteArray, extra := {}) -> Dictionary:
	if locked:
		return {"error": "locked"}
	if not KINDS.has(kind) or not _plain(file) or file == META:
		return {"error": "kind"}
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(data)
	var sha := h.finish().hex_encode()
	for e: Dictionary in of_kind(kind):
		if e.get("sha256", "") == sha:
			return {"error": "same", "name": e.name}
	var id := sha.left(16)
	var n := 2
	while DirAccess.dir_exists_absolute(root.path_join(kind).path_join(id)):
		id = "%s-%d" % [sha.left(16), n]
		n += 1
	var e := {"id": id, "kind": kind, "name": clean_name(name), "source": source.left(200), "file": file,
		"size": data.size(), "sha256": sha, "added": int(Time.get_unix_time_from_system()), "on": false, "game": "", "extra": extra}
	if DirAccess.make_dir_recursive_absolute(dir_of(e)) != OK or Portal.write_atomic(file_of(e), data) != OK or not _write_meta(e):
		_drop(dir_of(e))
		return {"error": "write"}
	entries.append(e)
	if not save():
		entries.erase(e)
		_drop(dir_of(e))
		return {"error": "write"}
	return {"entry": e}


func _write_meta(e: Dictionary) -> bool:
	return Portal.write_atomic(dir_of(e).path_join(META), JSON.stringify(e, "\t").to_utf8_buffer()) == OK


static func clean_name(s: String) -> String:
	var out := ""
	for ch in s.strip_edges():
		out += ch if ch.unicode_at(0) >= 32 and ch.unicode_at(0) != 127 else " "
	out = out.strip_edges().left(NAME_MAX)
	return out if out != "" else "border"


func rename(id: String, name: String) -> bool:
	var e := get_entry(id)
	if e.is_empty() or locked or name.strip_edges() == "":
		return false
	var was: String = e.name
	e.name = clean_name(name)
	_write_meta(e)
	if save():
		return true
	e.name = was
	_write_meta(e)
	return false


## Turning one on turns off the others of its kind that are for the same games
func set_on(id: String, on: bool) -> bool:
	var e := get_entry(id)
	if e.is_empty() or locked:
		return false
	var was := entries.duplicate(true)
	e.on = on
	if on:
		_alone(e)
	return _save_or(was)


func set_game(id: String, game: String) -> bool:
	var e := get_entry(id)
	if e.is_empty() or locked:
		return false
	var was := entries.duplicate(true)
	e.game = game
	if e.on:
		_alone(e)
	return _save_or(was)


# A change the index did not take is undone, so the screen never shows what the next start will not have
func _save_or(was: Array) -> bool:
	if save():
		return true
	entries = was
	return false


func _alone(e: Dictionary) -> void:
	for other: Dictionary in of_kind(e.kind):
		if other != e and other.id != e.id and other.game == e.game:
			other.on = false


## Deleting moves the files to removed/ (the oldest there go after REMOVED_KEEP)
func remove(id: String) -> bool:
	var e := get_entry(id)
	if e.is_empty() or locked:
		return false
	var bin := root.path_join("removed")
	if DirAccess.make_dir_recursive_absolute(bin) != OK:
		return false
	var to := bin.path_join("%d-%s" % [int(Time.get_unix_time_from_system()), e.id])
	if DirAccess.dir_exists_absolute(dir_of(e)) and DirAccess.rename_absolute(dir_of(e), to) != OK:
		return false
	var at := entries.find(e)
	entries.erase(e)
	if not save():
		entries.insert(at, e)
		if DirAccess.dir_exists_absolute(to):
			DirAccess.rename_absolute(to, dir_of(e))
		return false
	var old := Array(DirAccess.get_directories_at(bin))
	old.sort()
	while old.size() > REMOVED_KEEP:
		_drop(bin.path_join(old.pop_front()))
	return true


# a folder of this library: its files, then itself
static func _drop(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)
