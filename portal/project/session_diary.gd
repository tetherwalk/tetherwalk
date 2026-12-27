# SPDX-License-Identifier: GPL-3.0-or-later

## The adventure diary of a saved game: one entry per play session, from the battery save at its start and at its end
## (save_peek.gd) and the clock. The file sits beside the slot's save (RomLibrary.diary_path) and holds at most MAX entries.
## An entry: {t: unix start, min, together, with: partner's name or "", badges, new_badges, team: [{name, level, egg}],
## end: unix time of its last writing, id: SavePeek.trainer (whose game it was: a slot's save can be replaced by another game's),
## and, only when both saves say it: caught (new species), lv0 and lv1 (the team's highest level before and after)}.
extends RefCounted

const SavePeek := preload("res://save_peek.gd")
const Portal := preload("res://portal.gd")
const SlotStore := preload("res://slot_store.gd")
const MyGames := preload("res://my_games.gd")

const MAX := 200
const DAMAGED := ".damaged"
const KEEP_MS := 600000 # an entry is also written this often while playing, so a crash or a power cut loses ten minutes at most

# the session running: empty when there is none
var session := {}


## A game is about to run. `game` is SavePeek.game_of ("" = a save this cannot read: no diary), `who` says the partner's name ("" =
## unknown), asked at the end of a session somebody joined
func begin(path: String, save: String, game: String, who := Callable()) -> void:
	session = {}
	if game == "":
		return
	session = {"path": path, "save": save, "game": game, "together": false, "who": who,
		"t": int(Time.get_unix_time_from_system()), "ticks": Time.get_ticks_msec(), "paused": 0, "paused_at": null, "written": false, "kept": Time.get_ticks_msec(), "before": snapshot(save, game)}


func running() -> bool:
	return not session.is_empty()


## The partner joined
func partner_seen() -> void:
	if not session.is_empty():
		session.together = true


func set_paused(on: bool) -> void:
	if session.is_empty():
		return
	if on and session.paused_at == null:
		session.paused_at = Time.get_ticks_msec()
		_write(session) # Android can kill a paused app without a word: what was played until now is kept, and end() replaces it
	elif not on and session.paused_at != null:
		session.paused += Time.get_ticks_msec() - session.paused_at
		session.paused_at = null


## Every frame of the game: now and then what was played until now is kept, and end() replaces it
func tick() -> void:
	if session.is_empty() or session.paused_at != null or Time.get_ticks_msec() - session.kept < KEEP_MS:
		return
	session.kept = Time.get_ticks_msec()
	_write(session)


## The game has closed (its save is on the disk): writes the session's entry. Safe to call twice.
func end() -> void:
	if session.is_empty():
		return
	set_paused(false)
	var s := session
	session = {}
	_write(s)


static func _write(s: Dictionary) -> void:
	var paused: int = s.paused + (Time.get_ticks_msec() - s.paused_at if s.paused_at != null else 0)
	var minutes: int = maxi(0, Time.get_ticks_msec() - s.ticks - paused) / 60000
	var partner := str(s.who.call()) if s.together and s.who.is_valid() else ""
	var e := entry(s.before, snapshot(s.save, s.game), minutes, s.t, s.together, partner)
	if not e.is_empty():
		e["end"] = int(Time.get_unix_time_from_system())
		append(s.path, e, s.written)
		s.written = true


## The name of who a slot is played with, as My games says it (my_games.gd): the friends entry of the slot's pair, else the
## record's partner
static func partner_name(store: SlotStore, sha1: String, slot: int, cfg: ConfigFile, friends: Array) -> String:
	var rec := store.get_slot(sha1, slot, cfg)
	var name := str(rec.get("partner", ""))
	var pairs := MyGames.all_pairs(store.lib, sha1, slot, rec)
	for f: Dictionary in friends:
		if str(f.get("pair", "")) != "" and pairs.has(str(f.pair)) and str(f.get("name", "")) != "":
			return str(f.name)
	return name


## What a save says now. A save that is not there, or is blank, is a new game: zeros. One that holds something unreadable says
## nothing (`known` false), so no gain is computed against it.
static func snapshot(save: String, game: String) -> Dictionary:
	var data := PackedByteArray()
	if FileAccess.file_exists(save):
		var f := FileAccess.open(save, FileAccess.READ)
		if f == null:
			return {"known": false, "minutes": -1, "badges": 0, "party": [], "caught": PackedByteArray()}
		data = f.get_buffer(SavePeek.FILE_BYTES) # the two copies of the game; what follows them is not read
	if data.count(0xFF) == data.size():
		return {"known": true, "minutes": 0, "badges": 0, "party": [], "caught": PackedByteArray()}
	var info: Dictionary = SavePeek.peek(data, game)
	return {"known": SavePeek.readable(data, game), "minutes": info.minutes, "badges": info.badges, "party": info.party,
		"caught": SavePeek.caught(data, game), "id": SavePeek.trainer(data)}


## Species caught in `after` and not in `before`
static func new_species(before: PackedByteArray, after: PackedByteArray) -> int:
	var n := 0
	for i in after.size():
		var bits := after[i] & ~(before[i] if i < before.size() else 0)
		while bits != 0:
			bits &= bits - 1
			n += 1
	return n


## The highest level in the team, eggs aside; 0 with no one
static func top_level(party: Array) -> int:
	var best := 0
	for m: Dictionary in party:
		if not m.egg:
			best = maxi(best, m.level)
	return best


## The session's entry from the two snapshots; empty for one that is not worth a line (under a minute and nothing changed)
static func entry(before: Dictionary, after: Dictionary, minutes: int, t: int, together: bool, partner: String) -> Dictionary:
	var same: bool = before.minutes == after.minutes and before.badges == after.badges and before.party == after.party and before.caught == after.caught
	if minutes < 1 and (same or not after.known):
		return {}
	var out := {"t": t, "min": minutes, "together": together, "with": partner if together else "",
		"badges": after.badges if after.known else 0, "new_badges": 0, "team": after.party, "id": after.get("id", "")}
	if before.get("id", "") != "" and after.get("id", "") != "" and before.id != after.id:
		before = {"known": true, "badges": 0, "party": [], "caught": PackedByteArray()} # a new game was saved over the old one: what it gave counts from nothing
	if before.known and after.known:
		out.new_badges = maxi(0, after.badges - before.badges)
		out["caught"] = new_species(before.caught, after.caught)
		out["lv0"] = top_level(before.party)
		out["lv1"] = top_level(after.party)
	return out


## Adds an entry, dropping the oldest past MAX. `again`: this session wrote one before (a pause), so this takes its place.
static func append(path: String, e: Dictionary, again := false) -> Error:
	if FileAccess.file_exists(path) and FileAccess.open(path, FileAccess.READ) == null: # not damaged, just not readable now
		return ERR_FILE_CANT_OPEN
	var all := read(path)
	if all.is_empty() and FileAccess.file_exists(path): # a damaged diary: what it held is set aside, not written over
		DirAccess.remove_absolute(path + DAMAGED)
		DirAccess.rename_absolute(path, path + DAMAGED)
	if again and not all.is_empty() and all[-1].t == e.t:
		all.pop_back()
	all.append(e)
	all = all.slice(maxi(0, all.size() - MAX))
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	return Portal.write_atomic(path, JSON.stringify({"v": 1, "entries": all}).to_utf8_buffer())


## The entries, oldest first. A damaged file is an empty diary; a field of the wrong type takes its empty value.
static func read(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var json := JSON.new() # parse_string would print an error for a damaged file
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary or not json.data.get("entries") is Array:
		return []
	var out: Array = []
	for v: Variant in json.data.entries:
		if not v is Dictionary:
			continue
		var e := {"t": _int(v.get("t")), "min": _int(v.get("min")), "together": v.get("together") is bool and v.together,
			"with": v.get("with") if v.get("with") is String else "", "badges": _int(v.get("badges")), "new_badges": _int(v.get("new_badges")), "team": [],
			"end": _int(v.get("end")), "id": v.get("id") if v.get("id") is String else ""}
		for k: String in ["caught", "lv0", "lv1"]:
			if v.get(k) is float or v.get(k) is int:
				e[k] = _int(v[k])
		if v.get("team") is Array:
			for m: Variant in v.team.slice(0, SavePeek.PARTY_MAX):
				if m is Dictionary and m.get("name") is String:
					e.team.append({"name": m.name, "level": _int(m.get("level")), "egg": m.get("egg") is bool and m.egg})
		out.append(e)
	return out.slice(maxi(0, out.size() - MAX))


## The entries of the game `save` holds now: the ones another game left in the same slot (a save restored or brought from outside took
## its place) are left out, and are there again when that game comes back. An entry or a save that does not say whose it is counts.
static func read_of(path: String, save: String) -> Array:
	var all := read(path)
	var f := FileAccess.open(save, FileAccess.READ) if not all.is_empty() and FileAccess.file_exists(save) else null
	var id := SavePeek.trainer(f.get_buffer(SavePeek.FILE_BYTES)) if f != null else ""
	return all if id == "" else all.filter(func(e: Dictionary) -> bool: return e.id == "" or e.id == id)


static func _int(v: Variant) -> int:
	return int(clampf(float(v), 0.0, 1e15)) if (v is float or v is int) and is_finite(v) else 0
