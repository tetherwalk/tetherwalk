# SPDX-License-Identifier: GPL-3.0-or-later

## Several players on one PC: up to MAX portal windows at once on a desktop, each one a "seat" with
## its own files, so two windows never write the same file at the same time. Seat 1 is the portal as it always was: every path stays
## where it was (user://portal.cfg, user://saves, ...). Seats 2 and 3 keep their own copy under user://seat<N>/ (settings, saves,
## checkpoints, reports, backups, the crash breadcrumb, the Godot log). The ROM library (user://roms, with the covers), the hack library
## (user://patches, user://hacks) and the streamer's pictures (user://obs-art) are shared: every file there is named after its own hash
## and written whole then renamed, with a temporary name of its own per seat (Portal.write_atomic), so two seats writing the same ROM
## write the same bytes and never half a file.
## 
## Which seats are taken: one lock file per seat, user://seats/<N>.lock, holding the owning process id, rewritten every second by a
## thread of its own (a busy main loop does not stop it). A lock is stale, so its seat is free again, when it was not rewritten for
## STALE_S seconds, or at once where the system lists its processes (Linux: /proc/<pid> is gone). The count therefore survives a crash:
## a window that ended without closing frees its seat by itself. Android and iOS have one window: no seats, no locks (supported).
extends RefCounted

const MAX := 3 # the most players the project will allow; a room still takes 2 today
const DIR := "seats"
const STALE_S := 5   # a lock not rewritten for this long belongs to no window
const BEAT_MS := 1000
const SEAT_ARG := "--seat=" # the window that opens another one names the seat it saw free (the new one takes it if it still is)
const SCREEN_ARG := "--from-screen=" # and the monitor it is on, so the new one can take another (sound_prefs.gd other_monitor)

static var seat := 1 # this window's seat (1 also where there are no seats: a phone, the checks)
static var base := "user://" # where the locks live (the checks point it at a scratch folder)
static var claimed := false # this process holds a lock (release lets it go)
static var current := 0 # the seat whose code is running now (0 = this process's own `seat`): set by main.gd and by a shell that hosts several seats in one process
static var _held := {} # seat -> the nonce of the lock this process holds for it (one process may hold several: the one window with 2-3 seats)
static var _beats := {} # seat -> [Thread, Beat]
static var force_mobile := false # test seam: behave as a phone (no seats, no "Open another window")
static var opener: Callable = Callable() # main.gd's open_window (Settings > Controller calls it); empty in a screen opened alone
static var proc_dir := "/proc" # where a Linux system lists its processes ("" = do not look: only the heartbeat counts)


# The flag a seat's heartbeat thread watches to stop (a thread of its own per held seat)
class Beat:
	var stop := false


## Desktop only: a phone or a tablet has one window
static func supported() -> bool:
	return not force_mobile and not OS.has_feature("mobile") and not OS.has_feature("web")


static func lock_path(n: int) -> String:
	return base.path_join(DIR).path_join("%d.lock" % n)


## The pads (identities) this window has ticked, one JSON list, so the first window leaves them to it
static func pads_path(n: int) -> String:
	return base.path_join(DIR).path_join("%d.pads" % n)


## The holder of seat n as {pid, nonce}, or {} when nobody holds it (no lock, or a stale one)
static func holder(n: int) -> Dictionary:
	var p := lock_path(n)
	if not FileAccess.file_exists(p):
		return {}
	var parts := FileAccess.get_file_as_string(p).strip_edges().split(" ")
	var pid := int(parts[0]) if parts.size() > 0 and parts[0].is_valid_int() else 0
	var fresh := Time.get_unix_time_from_system() - FileAccess.get_modified_time(p) <= STALE_S
	if not fresh:
		return {}
	if pid > 0 and pid != OS.get_process_id() and proc_dir != "" and DirAccess.dir_exists_absolute(proc_dir) \
			and not DirAccess.dir_exists_absolute(proc_dir.path_join(str(pid))):
		return {} # Linux: that process is gone (killed, crashed): the seat is free now, not in STALE_S
	return {"pid": pid, "nonce": parts[1] if parts.size() > 1 else ""}


static func taken(n: int) -> bool:
	return not holder(n).is_empty()


## How many windows are open now (this one included)
static func open_count() -> int:
	var c := 0
	for n in range(1, MAX + 1):
		if taken(n):
			c += 1
	return c


## The lowest seat nobody holds, 0 when all MAX are taken
static func free_seat() -> int:
	for n in range(1, MAX + 1):
		if not taken(n):
			return n
	return 0


## The seat the window that opened this one asked for (0 = none): `-- --seat=N` on the command line
static func asked_seat(args: PackedStringArray = OS.get_cmdline_user_args()) -> int:
	for a in args:
		if a.begins_with(SEAT_ARG) and a.trim_prefix(SEAT_ARG).is_valid_int():
			var n := int(a.trim_prefix(SEAT_ARG))
			if n >= 1 and n <= MAX:
				return n
	return 0


## The monitor of the window that opened this one (-1 = not told): `-- --from-screen=N` on the command line
static func from_screen(args: PackedStringArray = OS.get_cmdline_user_args()) -> int:
	for a in args:
		if a.begins_with(SCREEN_ARG) and a.trim_prefix(SCREEN_ARG).is_valid_int():
			return int(a.trim_prefix(SCREEN_ARG))
	return -1


## Takes a seat for this process: the one asked for if it is free, else the lowest free one. Returns it, 0 when every seat is taken.
## Two windows starting at the same instant cannot both keep one: each writes its lock, waits, and reads it back.
## extra: this process already holds a seat and takes one more for another seat of the same window (the one window with 2-3 seats):
## `seat` (the process's own) stays as it is, and each held seat has its own lock and heartbeat.
static func claim(asked := 0, heartbeat := true, extra := false) -> int:
	if not supported():
		seat = 1
		return 1
	DirAccess.make_dir_recursive_absolute(base.path_join(DIR))
	var nonce := "%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	var order: Array[int] = []
	if asked >= 1 and asked <= MAX:
		order.append(asked)
	for n in range(1, MAX + 1):
		if n not in order:
			order.append(n)
	for n in order:
		if taken(n):
			continue
		_write(n, nonce)
		OS.delay_msec(60)
		if holder(n).get("nonce", "") == nonce:
			if not extra:
				seat = n
			_held[n] = nonce
			claimed = true
			if heartbeat:
				_start_beat(n, nonce)
			return n
	return 0


## The window closes: its seat is free at once (the lock goes; a crash leaves it to go stale). n = 0: every seat this process holds.
static func release(n := 0) -> void:
	for s in (_held.keys() if n == 0 else [n]):
		if not _held.has(s):
			continue
		if _beats.has(s):
			_beats[s][1].stop = true
			if _beats[s][0].is_started():
				_beats[s][0].wait_to_finish()
			_beats.erase(s)
		if holder(s).get("nonce", "") == _held[s]:
			DirAccess.remove_absolute(lock_path(s))
			if FileAccess.file_exists(pads_path(s)):
				DirAccess.remove_absolute(pads_path(s))
		_held.erase(s)
	claimed = not _held.is_empty()


static func _write(n: int, nonce: String) -> void:
	var f := FileAccess.open(lock_path(n), FileAccess.WRITE)
	if f != null:
		f.store_string("%d %s\n" % [OS.get_process_id(), nonce])
		f.close()


static func _start_beat(n: int, nonce: String) -> void:
	var b := Beat.new()
	var t := Thread.new()
	t.start(_beat_loop.bind(n, nonce, b))
	_beats[n] = [t, b]


static func _beat_loop(n: int, nonce: String, b: Beat) -> void:
	var left := 0
	while not b.stop:
		if left <= 0:
			_write(n, nonce)
			left = BEAT_MS
		OS.delay_msec(100)
		left -= 100


## The seat whose code is running: `current` when a seat set it, else this process's own
static func cur() -> int:
	return current if current > 0 else seat


# ---- this seat's files ---------------------------------------------------------------------------------------------------------

## Where this seat keeps a file or folder of user://: seat 1 the path itself (as always), seat N user://seat<N>/<the same path>.
## Anything outside user:// (the checks' scratch cfg, an absolute path) is left alone.
static func user(path: String, n := -1) -> String:
	var s := seat if n < 0 else n
	if s <= 1 or not path.begins_with("user://"):
		return path
	return "user://seat%d/%s" % [s, path.trim_prefix("user://")]


## The temporary name a whole-file write uses before its rename (Portal.write_atomic): seat 1's is the one it always was
static func tmp_suffix(n := -1) -> String:
	var s := seat if n < 0 else n
	return ".tmp" if s <= 1 else ".seat%d.tmp" % s


## The command line of another window: the same program and project, the seat it should take, and its Godot log in that seat's
## folder (the engine opens its log before any script runs, so only the command line can move it). Headless stays headless (the checks).
## from: the monitor the opening window is on, told only when there is more than one.
static func child_args(n: int, from := -1) -> PackedStringArray:
	var args := PackedStringArray()
	if not OS.has_feature("template"): # run from a source tree (godot --path portal/project): the new process needs the project too
		args.append_array(["--path", ProjectSettings.globalize_path("res://")])
	if DisplayServer.get_name() == "headless":
		args.append("--headless")
	var log_dir := user("user://logs", n)
	DirAccess.make_dir_recursive_absolute(log_dir)
	args.append_array(["--log-file", ProjectSettings.globalize_path(log_dir.path_join("godot.log"))])
	args.append_array(["--", SEAT_ARG + str(n)])
	if from >= 0:
		args.append(SCREEN_ARG + str(from))
	return args


## A new seat's settings start from seat 1's language and UI size (read only), so the second player does not begin in another language
static func seed_cfg(path: String, first: String) -> void:
	if FileAccess.file_exists(path) or not FileAccess.file_exists(first):
		return
	var src := ConfigFile.new()
	if src.load(first) != OK:
		return
	var c := ConfigFile.new()
	for key in ["language", "ui_size"]:
		if src.has_section_key("portal", key):
			c.set_value("portal", key, src.get_value("portal", key))
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	load("res://portal.gd").save_cfg(c, path) # load, not preload: portal.gd preloads this file
