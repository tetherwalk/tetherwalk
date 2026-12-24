# SPDX-License-Identifier: GPL-3.0-or-later

## Evidence for the next start when the app closes by itself. A small breadcrumb file next to
## portal.cfg says what the player was doing (screen, last action, the last events with their times) and whether the app was in front ("running"), in the background
## ("paused": Android may end it there, that is normal) or closed. At the next start, a breadcrumb still saying "running" means the
## app ended while in use: Settings > About offers the report (that breadcrumb, Android's own exit reasons when the plugin gives them,
## and the tail of the previous session's Godot log, user://logs). Nothing is sent anywhere: the player copies the text.
## Static on purpose: any screen notes its actions with CrashLog.note and nothing has to be passed around; with no start (the
## checks), nothing is written.
extends RefCounted

const Lang := preload("res://lang.gd")
const BuildInfo := preload("res://build_info.gd")
const Seats := preload("res://seats.gd")

const FILE := "last_session.json"
const LOG_LINES := 150 # of the previous session's log, in the report
const TRAIL := 20 # the last events kept in the breadcrumb: Android keeps no Godot log by default, so this is its timeline

static var path := "" # this session's breadcrumb file; "" = off
static var previous := {} # the previous session's breadcrumb, read at start: {state, screen, action, time}
static var previous_log := "" # the previous session's Godot log, "" when there is none
static var _now := {}
# One breadcrumb per seat: the four statics above are the process's own seat's; a shell that hosts other seats in this process sets
# Seats.current, and every call below then runs on that seat's own copy (swapped in for the call, which never awaits).
static var _others := {} # seat -> {path, previous, previous_log, now}
static var _swapped := false


static func _foreign() -> bool:
	return not _swapped and Seats.cur() != Seats.seat


# Runs `fn` on the current seat's own state, then puts the process's own back
static func _as_other(fn: StringName, args: Array) -> Variant:
	var n := Seats.cur()
	var mine := [path, previous, previous_log, _now]
	var o: Dictionary = _others.get(n, {})
	path = o.get("path", "")
	previous = o.get("previous", {})
	previous_log = o.get("previous_log", "")
	_now = o.get("now", {})
	_swapped = true
	var r: Variant = load("res://crash_log.gd").callv(fn, args)
	_swapped = false
	_others[n] = {"path": path, "previous": previous, "previous_log": previous_log, "now": _now}
	path = mine[0]
	previous = mine[1]
	previous_log = mine[2]
	_now = mine[3]
	return r


## True once start ran for the seat whose code is running
static func is_on() -> bool:
	if _foreign():
		return _as_other(&"is_on", [])
	return path != ""


## Reads the last session's breadcrumb (and finds its log), then starts this session's. dir: where portal.cfg lives.
static func start(dir: String, logs := "user://logs") -> void:
	if _foreign():
		_as_other(&"start", [dir, logs])
		return
	path = dir.path_join(FILE)
	previous = {}
	var j := JSON.new()
	if FileAccess.file_exists(path) and j.parse(FileAccess.get_file_as_string(path)) == OK and j.data is Dictionary:
		previous = j.data
	previous_log = last_log(logs)
	_now = {"state": "running", "screen": "start", "action": "", "time": _time()}
	_write()


## The newest log Godot rotated away at this start (godot.log is this session's own): the previous session's.
static func last_log(dir: String) -> String:
	var best := ""
	var best_t := -1
	if not DirAccess.dir_exists_absolute(dir): # a second seat keeps no logs: nothing to list, and listing would be an engine error
		return best
	for f in DirAccess.get_files_at(dir):
		if f.begins_with("godot") and f.ends_with(".log") and f != "godot.log":
			var t := FileAccess.get_modified_time(dir.path_join(f))
			if t > best_t:
				best = dir.path_join(f)
				best_t = t
	return best


## The player is on this screen and just did this. Also printed, so the log has the same timeline.
static func note(screen: String, action := "") -> void:
	if _foreign():
		_as_other(&"note", [screen, action])
		return
	if path == "":
		return
	_now["screen"] = screen
	_now["action"] = action
	_now["time"] = _time()
	var text := "%s%s" % [screen, (": " + action) if action != "" else ""]
	print("[portal] " + text)
	_event(text)
	_write()


## "running" (in front), "paused" (in the background) or "closed" (ended the normal way)
static func mark(state: String) -> void:
	if _foreign():
		_as_other(&"mark", [state])
		return
	if path == "" or _now.get("state") == state:
		return
	_now["state"] = state
	_now["time"] = _time()
	print("[portal] app " + state)
	_event("app " + state)
	_write()


## The previous session ended while the app was in front, and not the normal way.
static func unclean() -> bool:
	if _foreign():
		return _as_other(&"unclean", [])
	return previous.get("state") == "running"


static func summary() -> String:
	if _foreign():
		return _as_other(&"summary", [])
	if previous.is_empty():
		return Lang.t("No earlier session recorded on this device.")
	var where := Lang.t("on the %s screen") % previous.get("screen", "?")
	if str(previous.get("action", "")) != "":
		where = Lang.t("on the %s screen, after: %s") % [previous.get("screen", "?"), str(previous.action)]
	match previous.get("state"):
		"running":
			return Lang.t("The app closed unexpectedly last time (%s, %s).") % [previous.get("time", "?"), where]
		"paused":
			return Lang.t("Last time the app was in the background when it ended (%s, %s). Android does that; it is not a crash.") % [previous.get("time", "?"), where]
	return Lang.t("The last session ended normally (%s).") % previous.get("time", "?")


## The text the About page shows and copies. exits: Android's exit reasons (LocalHotspot.exit_reasons), "" elsewhere.
static func report(exits := "") -> String:
	if _foreign():
		return _as_other(&"report", [exits])
	var crumb := previous.duplicate()
	crumb.erase("trail")
	var out := PackedStringArray([BuildInfo.line(), "Tetherwalk crash report", summary(), "Breadcrumb: " + JSON.stringify(crumb)])
	var trail: Variant = previous.get("trail", [])
	if trail is Array and not trail.is_empty():
		out.append("Last events (seconds since the app started):
" + "
".join(PackedStringArray(trail)))
	if exits != "":
		out.append("Android's exit reasons (newest first):\n" + exits)
	if previous_log != "":
		out.append("Last %d lines of %s:" % [LOG_LINES, previous_log.get_file()])
		out.append(tail(previous_log, LOG_LINES))
	else:
		out.append("No log of the previous session.")
	return "\n".join(out)


static func tail(file: String, n: int) -> String:
	var lines := FileAccess.get_file_as_string(file).split("\n")
	return "\n".join(lines.slice(maxi(0, lines.size() - n)))


# One line of the trail: "<seconds since start> <what>", the oldest dropped past TRAIL.
static func _event(text: String) -> void:
	var trail: Array = _now.get("trail", [])
	trail.append("%.3f %s" % [Time.get_ticks_msec() / 1000.0, text])
	_now["trail"] = trail.slice(maxi(0, trail.size() - TRAIL))


static func _time() -> String:
	return Time.get_datetime_string_from_system(false, true)


static func _write() -> void:
	preload("res://portal.gd").write_atomic(path, JSON.stringify(_now).to_utf8_buffer())
