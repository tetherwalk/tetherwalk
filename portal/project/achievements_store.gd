# SPDX-License-Identifier: GPL-3.0-or-later

## The achievements this player has unlocked: user://achievements.json, one entry per
## game family and id with the time, whether it was assisted (the cheat bit was on), the seat (0 solo, 1 host, 2 guest) and, for the
## difficulty ones, the hack mode label. The game's client (lua/lib/achieve.lua) only reports the unlocks of its session (the last 16, more when one look unlocks more,
## events, ids that restart every session); this file is the memory across sessions. Rules:
##  - add() is idempotent: a repeat event changes nothing, and the first time stays.
##  - merge() / import_text() only add: an unlock is never dropped, and when both sides have one the earlier time stays.
##  - a file that cannot be read is kept aside as achievements.json.bad and the store starts empty; it is never overwritten unseen.
## Pure apart from the file: the checks point it at a scratch path.
extends RefCounted

const Portal := preload("res://portal.gd")

const PATH := "user://achievements.json"
const FORMAT := 1
const SEAT_MAX := 2
const MAX_ENTRIES := 5000 # an import from a stranger is capped; the real catalogue is 232 rows

var path := PATH
var entries := {} # "fam:id" -> {"id", "fam", "t", "as", "seat", "mode"?}
var progress := {} # fam -> {"who", "tid", "n": {counter: count}}: how far the locked counting ones are, of the last game played
var corrupt := false # the file was unreadable at load_file: it was renamed aside


func _init(file_path := PATH) -> void:
	path = file_path


static func key(fam: String, id: String) -> String:
	return fam + ":" + id


## ids are lower-case words and digits with underscores (achieve.lua), families too; anything else is not an entry
static func valid_name(s: Variant) -> bool:
	if not s is String or s.is_empty() or s.length() > 48:
		return false
	for i in s.length():
		var c: int = s.unicode_at(i)
		if not ((c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 95):
			return false
	return true


## true / 1 (the status line sends 1, a file true); == between a bool and an int is an error in GDScript
static func truthy(v: Variant) -> bool:
	return v == true if v is bool else ((v is int or v is float) and v != 0)


## One entry of a file or of the client's status line, made safe, or {} when it is not an entry
static func clean(e: Variant) -> Dictionary:
	if not e is Dictionary:
		return {}
	var fam: Variant = e.get("fam")
	var id: Variant = e.get("id")
	if not valid_name(fam) or not valid_name(id):
		return {}
	var t: Variant = e.get("t")
	if not (t is int or t is float) or t < 0 or t > 4102444800: # year 2100: a time that is not a time is no entry
		return {}
	var out := {"id": id, "fam": fam, "t": int(t), "as": truthy(e.get("as")),
		"seat": clampi(int(e.get("seat", 0)) if (e.get("seat") is int or e.get("seat") is float) else 0, 0, SEAT_MAX)}
	var mode: Variant = e.get("mode")
	if mode is String and not mode.is_empty():
		out["mode"] = mode.left(32)
	return out


# ---- reading and writing the file -----------------------------------------------------------------------------------------------

## Loads the file. "" = fine (also when there is none yet), "corrupt" = it could not be read (renamed aside, the store is empty)
func load_file() -> String:
	entries = {}
	progress = {}
	corrupt = false
	if not FileAccess.file_exists(path):
		return ""
	var text := FileAccess.get_file_as_string(path)
	var got := parse(text)
	if got.has("error"):
		corrupt = true
		DirAccess.rename_absolute(path, path + ".bad") # kept for a look: the next save does not overwrite what was there
		return "corrupt"
	for e: Dictionary in got.entries:
		_put(e)
	progress = got.progress
	return ""


## {"entries": [...], "skipped": n} of a file's text, or {"error": why}
static func parse(text: String) -> Dictionary:
	var data: Variant = JSON.parse_string(text)
	if not data is Dictionary or not data.get("entries") is Array:
		return {"error": "format"}
	var fmt: Variant = data.get("v")
	if not (fmt is int or fmt is float) or int(fmt) < 1 or int(fmt) > FORMAT:
		return {"error": "version"}
	var out: Array = []
	var skipped := 0
	for raw: Variant in data.entries:
		var e := clean(raw)
		if e.is_empty():
			skipped += 1
		elif out.size() < MAX_ENTRIES:
			out.append(e)
	var counts := {}
	if data.get("progress") is Dictionary:
		for f: Variant in data.progress:
			var p := clean_progress(data.progress[f])
			if valid_name(f) and not p.is_empty():
				counts[f] = p
	return {"entries": out, "skipped": skipped, "progress": counts}


## {"who", "tid", "n"} of a status line's or a file's counts, or {} when there is nothing usable
static func clean_progress(p: Variant) -> Dictionary:
	if not p is Dictionary or not p.get("n") is Dictionary or not p.get("who") is String or not (p.get("tid") is int or p.get("tid") is float):
		return {}
	var n := {}
	for k: Variant in p.n:
		if valid_name(k) and (p.n[k] is int or p.n[k] is float) and int(p.n[k]) >= 0:
			n[k] = int(p.n[k])
	return {} if n.is_empty() else {"who": str(p.who).left(16), "tid": clampi(int(p.tid), 0, 65535), "n": n}


## Takes the status line's counts (x.ach.p). The same save keeps the counters this line does not carry (the pair's, while apart);
## another save starts over. True when something changed
func take_progress(ach: Variant) -> bool:
	if not ach is Dictionary or not valid_name(ach.get("fam")):
		return false
	var p := clean_progress(ach.get("p"))
	if p.is_empty():
		return false
	var old: Dictionary = progress.get(ach.fam, {})
	if old.get("who") == p.who and old.get("tid") == p.tid:
		var n: Dictionary = old.n.duplicate()
		n.merge(p.n, true)
		p.n = n
	if old == p:
		return false
	progress[ach.fam] = p
	return true


## [count, goal] of a locked counting achievement in the last game of the family, never past the goal; [] when nothing is known
func count_for(fam: String, id: String) -> Array:
	var c := preload("res://achievements_catalog.gd").count_of(id)
	var n: Dictionary = progress.get(fam, {}).get("n", {})
	if c.is_empty() or has(fam, id) or not n.has(c[0]):
		return []
	return [mini(int(n[c[0]]), int(c[1])), int(c[1])]


## The file's text; with_counts: also the counts of the game played here (the export leaves them out: they are not achievements)
func to_text(with_counts := false) -> String:
	var list: Array = entries.values()
	list.sort_custom(func(a, b): return int(a.t) < int(b.t) or (int(a.t) == int(b.t) and key(a.fam, a.id) < key(b.fam, b.id)))
	var out := {"v": FORMAT, "entries": list}
	if with_counts and not progress.is_empty():
		out["progress"] = progress
	return JSON.stringify(out, " ")


func save() -> bool:
	return Portal.write_atomic(path, to_text(true).to_utf8_buffer()) == OK


# ---- the entries --------------------------------------------------------------------------------------------------------------------

func _put(e: Dictionary) -> bool:
	var k := key(e.fam, e.id)
	if entries.has(k):
		return false
	entries[k] = e
	return true


func has(fam: String, id: String) -> bool:
	return entries.has(key(fam, id))


func get_entry(fam: String, id: String) -> Dictionary:
	return entries.get(key(fam, id), {})


func count(fam := "") -> int:
	if fam == "":
		return entries.size()
	var n := 0
	for e: Dictionary in entries.values():
		if e.fam == fam:
			n += 1
	return n


## The unlock with the latest time (of a family, or of all): the OBS "last achievement" field. {} when there is none.
func last_entry(fam := "") -> Dictionary:
	var best := {}
	for e: Dictionary in entries.values():
		if (fam == "" or e.fam == fam) and (best.is_empty() or int(e.t) >= int(best.t)):
			best = e
	return best


## Stores one unlock. True only when it is new: a repeat event (the same id again, the next session's restarted counters) changes nothing.
func add(fam: String, id: String, t: int, assisted := false, seat := 0, mode := "") -> bool:
	var e := clean({"fam": fam, "id": id, "t": t, "as": assisted, "seat": seat, "mode": mode})
	return not e.is_empty() and _put(e)


## What the status line's x.ach (lib/achieve.lua Ach:view: {seq, ev: [{id, n, as, seat, mode?}], fam}) adds: the entries that were new.
## The window repeats the latest events on every status line; the ones stored already are skipped, so this can be called on each line.
func take_view(ach: Variant, now: int) -> Array:
	var fresh: Array = []
	if not ach is Dictionary or not ach.get("ev") is Array or not valid_name(ach.get("fam")):
		return fresh
	for ev: Variant in ach.ev:
		if not ev is Dictionary:
			continue
		var seat := int(ev.get("seat", 0)) if (ev.get("seat") is int or ev.get("seat") is float) else 0
		if add(str(ach.fam), str(ev.get("id", "")), now, truthy(ev.get("as")), seat, str(ev.get("mode", ""))):
			fresh.append(get_entry(str(ach.fam), str(ev.get("id", ""))))
	return fresh


## Adds every entry that is not here yet; when both have one the earlier time stays (the first unlock is the real one, and an
## assisted mark of the earlier entry with it). Returns how many were new. Nothing is ever removed.
func merge(list: Array) -> int:
	var added := 0
	for e: Dictionary in list:
		var k := key(e.fam, e.id)
		if not entries.has(k):
			if entries.size() < MAX_ENTRIES:
				entries[k] = e
				added += 1
		elif int(e.t) < int(entries[k].t):
			entries[k] = e
	return added


## Import from a file's text: {"added": n, "total": n, "skipped": n} or {"error": why}. Unknown ids are kept (a newer build's).
func import_text(text: String) -> Dictionary:
	var got := parse(text)
	if got.has("error"):
		return got
	var added := merge(got.entries)
	return {"added": added, "total": entries.size(), "skipped": int(got.skipped)}
