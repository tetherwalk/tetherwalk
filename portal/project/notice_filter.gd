# SPDX-License-Identifier: GPL-3.0-or-later

## What may reach the player's eyes in the notice bubble. An allow-list in two layers:
##   1. the channel: a line of the client's console is a notice only when it carries NOTICE_PREFIX (lua/lib/logline.lua), which only
##      the client's `notify` writes, always a string-table text. Every other line (status, events, "@@" protocol, JSON, hex, Lua
##      errors and tracebacks, mGBA's messages, debug text) goes to the log file only (Portal.route_line);
##   2. the sink: whatever any caller hands to the bubble goes through clean, which refuses anything that is not a short sentence
##      (protocol punctuation, a long unbroken run of letters and digits, file names, tracebacks), hides the room code, and caps the
##      length and the lines. The bubble (overlay_notice.gd) calls it itself, so no call site can bypass it.
## The only text of a Lua error that the player sees is friendly_error: one short translated sentence, at most once a minute.
extends RefCounted

const Lang := preload("res://lang.gd")
const Seats := preload("res://seats.gd")

const NOTICE_PREFIX := "@@coop-notice "
const MAX_CHARS := 240 # the longest translated notice (French note.own_mode) is under 240; a leak is thousands
const MAX_LINES := 4
const MAX_RUN := 40 # a word of letters and digits longer than this is a blob (hex, base64, an identifier), not language
const ERROR_EVERY_MS := 60000
const MASK := "****"

# Protocol punctuation: JSON, Lua tables, "@@" lines, paths and identifiers. No sentence of the string tables holds one.
const FORBIDDEN := "{}[]@\\|^~_#`"
# Things that are not sentences even when they hold none of the characters above (a Lua error: "lua/lib/x.lua:12: attempt to ...")
const FORBIDDEN_WORDS := [".lua", ".gd", ".so", ".dll", "res://", "user://", "traceback", "attempt to", "__eval__", "[mgba]", "coop-", "coop_"]

static var room_codes: Array[String] = [] # the codes the process's own seat knows (status room, a join in progress): never shown in a notice
static var _last_error_ms := -1
# The seats a shell hosts besides the process's own (Seats.current) each know their own codes and error clock
static var _other_codes := {} # seat -> Array[String]
static var _other_error_ms := {} # seat -> int


# The code list of the seat whose code is running (the process's own `room_codes` unless Seats.current names another)
static func _codes() -> Array[String]:
	var n := Seats.cur()
	if n == Seats.seat:
		return room_codes
	if not _other_codes.has(n):
		var a: Array[String] = []
		_other_codes[n] = a
	return _other_codes[n]
static var _blob: RegEx = null
static var _json_key: RegEx = null
static var _lua_where: RegEx = null # "input:1: " / "chunk:12: ", the start of a Lua error


static func _regexes() -> void:
	if _blob == null:
		_blob = RegEx.new()
		_blob.compile("[\\p{L}\\p{N}]{%d,}" % (MAX_RUN + 1))
		_json_key = RegEx.new()
		_json_key.compile("\"\\s*:")
		_lua_where = RegEx.new()
		_lua_where.compile("\\w:\\d+:")


## A console line as it was meant: no byte-order mark, no leading control characters, no trailing CR / LF (a Windows console, a log
## file read back). Only for the routing; the text of a notice goes through clean.
## keep_tail: only a CR / LF is taken off the end, so a piece of a longer line keeps a space it may end with (portal.gd take_part)
static func normalise_line(raw: String, keep_tail := false) -> String:
	var i := 0
	var n := raw.length()
	while i < n:
		var c := raw.unicode_at(i)
		if c == 0xFEFF or c == 0x200B or c <= 32:
			i += 1
		else:
			break
	var j := n
	while j > i:
		var c := raw.unicode_at(j - 1)
		if c == 0xFEFF or (c <= 32 if not keep_tail else (c == 10 or c == 13)):
			j -= 1
		else:
			break
	return raw.substr(i, j - i)


## A line the Lua runtime or mGBA wrote about a failure (a script error, a traceback, a native error): the player gets friendly_error
## for it, never the line.
static func looks_like_error(line: String) -> bool:
	var l := line.to_lower()
	if l.begins_with("[mgba]") or l.contains("stack traceback") or l.contains(".lua:") or l.contains("attempt to ") or l.contains("[string \""):
		return true
	_regexes()
	var r := RegEx.new()
	r.compile("\\w:\\d+:\\s")
	return r.search(line) != null


static func remember_room(code: String) -> void:
	var c := code.strip_edges().to_upper()
	var codes := _codes()
	if c.length() >= 3 and not codes.has(c):
		codes.append(c)
		if codes.size() > 8:
			codes.pop_front()


static func forget_rooms() -> void:
	_codes().clear()


## A name the player gave (a file's, a border's) inside a notice: without the characters that no notice may hold and short, so a border
## called "my_frame" does not cost the player the whole sentence.
static func name_for(raw: String) -> String:
	var out := ""
	for c in raw:
		out += " " if FORBIDDEN.contains(c) or c == "\"" or c.unicode_at(0) < 32 else c
	out = out.strip_edges()
	out = out if out.length() <= 32 else out.substr(0, 31) + "…"
	# a name may also spell what only a leak would hold ("Ann.gd", "x:1:"): an invisible word joiner breaks it and it reads the same
	for w: String in FORBIDDEN_WORDS:
		var i := out.to_lower().find(w)
		while i >= 0:
			out = out.insert(i + 1, "\u2060")
			i = out.to_lower().find(w)
	_regexes()
	var m := _lua_where.search(out)
	while m != null:
		out = out.insert(m.get_start() + 1, "\u2060")
		m = _lua_where.search(out)
	return out


## The one short, friendly sentence for a failure; "" while the last one is under ERROR_EVERY_MS old (a loop of errors is one notice).
static func friendly_error(now_ms: int) -> String:
	var n := Seats.cur()
	var last: int = _last_error_ms if n == Seats.seat else int(_other_error_ms.get(n, -1))
	if last >= 0 and now_ms - last < ERROR_EVERY_MS:
		return ""
	if n == Seats.seat:
		_last_error_ms = now_ms
	else:
		_other_error_ms[n] = now_ms
	return Lang.t("Something went wrong. If it acts oddly, close the app and open it again.")


static func reset_error_clock() -> void:
	if Seats.cur() == Seats.seat:
		_last_error_ms = -1
	else:
		_other_error_ms.erase(Seats.cur())


## True when `text` (as it would be shown) is a short sentence and not a leak. clean returns it unchanged then, or "".
static func is_sentence(text: String) -> bool:
	if text == "":
		return false
	for k in FORBIDDEN.length():
		if text.contains(FORBIDDEN[k]):
			return false
	var low := text.to_lower()
	for w: String in FORBIDDEN_WORDS:
		if low.contains(w):
			return false
	for i in text.length():
		var c := text.unicode_at(i)
		if c < 32 and c != 10: # a control character other than the line break
			return false
	_regexes()
	return _blob.search(text) == null and _json_key.search(text) == null and _lua_where.search(text) == null


## The text the bubble may show for `raw`: "" when it must not be shown at all, else the same sentence with the room code masked and
## the length and the lines capped. Idempotent: clean(clean(x)) == clean(x).
static func clean(raw: String) -> String:
	var s := raw.replace("\r\n", "\n").replace("\r", "\n").replace("\t", " ")
	if s.length() > 4000: # no sentence is this long: it is a dump, cut before any scan
		return ""
	var lines: PackedStringArray = []
	for part in s.split("\n"):
		var t := part.strip_edges()
		if t != "":
			lines.append(t)
	if lines.is_empty():
		return ""
	s = "\n".join(lines)
	if s.unicode_at(0) == 0xFEFF:
		s = s.substr(1)
	if not is_sentence(s):
		return ""
	for code in _codes():
		var r := RegEx.new()
		r.compile("(?i)(?<![\\p{L}\\p{N}])%s(?![\\p{L}\\p{N}])" % code)
		s = r.sub(s, MASK, true)
	if lines.size() > MAX_LINES:
		s = "\n".join(lines.slice(0, MAX_LINES))
		s = _ellipsis(s, s.length() + 1) # the lines that did not fit are said to be missing
	if s.length() > MAX_CHARS:
		s = _ellipsis(s, MAX_CHARS)
	return s


# s cut to at most `most` characters at a word end, with "..." in place of what went
static func _ellipsis(s: String, most: int) -> String:
	if s.length() < most:
		return s
	var room := most - 3
	var cut := s.substr(0, room)
	var sp := maxi(cut.rfind(" "), cut.rfind("\n"))
	if sp > room / 2:
		cut = cut.substr(0, sp)
	return cut.strip_edges() + "..."
