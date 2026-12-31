# SPDX-License-Identifier: GPL-3.0-or-later

## Shared by the screens (main.gd...) and the headless check (check_core_connect.gd): where the Lua client is, the relay
## address, how the portal tells the client to create or join a room, and how it reads the client's status channel.
extends RefCounted

const OnlineBridge := preload("res://online_bridge.gd")
const Lang := preload("res://lang.gd")
const NoticeFilter := preload("res://notice_filter.gd")
const WinAdapters := preload("res://win_adapters.gd")

const DEFAULT_SERVER := "127.0.0.1:7777"
const GBA_FPS := 16777216.0 / 280896.0 # 59.7275: the GBA's real frame rate
const ANY_ROOM := "*" # "the only room of this Local game": what the joining side asks for when it has no code

# ---- pacing the emulator to the audio ------------------------------------------------------------
# The audio card is the clock: the display's refresh (60, 90, 120 Hz, or whatever the tablet manages) and the GBA's 59.73 fps
# never agree, so a wall-clock emulator either starves the generator (crackle) or overfills it (samples dropped, also
# crackle). The audio queue is kept near AUDIO_TARGET_S and frames are run only to fill it.
const AUDIO_TARGET_S := 0.1 # seconds of audio kept queued: the latency, and the room for one slow frame
const AUDIO_BUFFER_S := 0.25 # the generator's capacity (headroom; it is not extra latency)
const MAX_CATCHUP := 4 # frames per tick at most, whatever the audio asks for
const TICK_BUDGET_MS := 50.0 # stop running frames in a tick once it has used this long, so touch and drawing stay alive
const AUDIO_STALL_MS := 400 # no audio consumed for this long: the audio device is not running; fall back to the wall clock
const SPEED_CEILING := 1.1 # the wall clock still limits the audio-paced emulator to this much of real time (a sound device
#                            whose clock runs fast, or a dummy one, must not make the game run fast)
const CREDIT_S := 0.25 # the most wall-clock time the emulator may be owed (to catch up after a slow stretch)


## Emulator frames to run now. queued: audio frames waiting in the generator; rate: its sample rate (Hz).
static func frames_due(queued: int, rate: int, target_s: float = AUDIO_TARGET_S, cap: int = MAX_CATCHUP) -> int:
	return clampi(ceili((target_s * rate - queued) / (rate / GBA_FPS)), 0, cap)


## The wall-clock fallback (audio not running, or a PC without sound): clock accumulates real time, capped; returns
## {frames, clock} with the whole frames that are due taken out.
static func clock_due(clock: float, delta: float, cap: int = MAX_CATCHUP) -> Dictionary:
	clock = minf(clock + delta, cap / GBA_FPS)
	var n := int(clock * GBA_FPS)
	return {"frames": n, "clock": clock - n / GBA_FPS}


## One tick of pacing: {frames, clock}. With the audio device running (audio_alive) the audio queue decides, limited by a
## wall-clock credit of SPEED_CEILING; without it, the wall clock alone.
static func paced(clock: float, delta: float, queued: int, rate: int, audio_alive: bool, cap: int = MAX_CATCHUP) -> Dictionary:
	if not audio_alive:
		return clock_due(clock, delta, cap)
	clock = minf(clock + delta * SPEED_CEILING, CREDIT_S)
	var n := mini(frames_due(queued, rate, AUDIO_TARGET_S, cap), int(clock * GBA_FPS))
	return {"frames": n, "clock": clock - n / GBA_FPS}


## The fast-forward factors there are; anything else from a setting or a status line is not one of them
const SPEEDS: Array[int] = [1, 2, 3, 4, 8]

## The one-tap speed button's cycle: x1 -> x2 -> x3 -> x4 -> x8 -> x1
static func next_speed(choice: int) -> int:
	return SPEEDS[(SPEEDS.find(choice) + 1) % SPEEDS.size()] # not one of them: find gives -1, so x1


## The fast-forward factor in force: the player's choice (SPEEDS) only while the client says it is safe
## (status.x.ff: no shared scene, lock-step, pair battle, trade, save or wait of the partner) and no panel covers the game; else 1.
## While the players see each other it is never above x.fm, the slower player's choice.
static func fast_factor(choice: int, x: Variant, covered: bool) -> int:
	if choice > 1 and not covered and x is Dictionary and x.get("ff", false) == true:
		return mini(_speed_of(choice), _speed_cap(x))
	return 1


## Whether the players in view are what holds the chosen factor down right now (nothing else is)
static func speed_held(choice: int, x: Variant, covered: bool) -> bool:
	return choice > 1 and not covered and x is Dictionary and x.get("ff", false) == true and _speed_cap(x) < _speed_of(choice)


## The factor a number stands for: 8 is 8, anything else stays within 1-4
static func _speed_of(n: int) -> int:
	return n if n == SPEEDS[-1] else clampi(n, 1, 4)


## x.fm, the limit the client reports (a JSON number), no limit without one
static func _speed_cap(x: Dictionary) -> int:
	var m: Variant = x.get("fm")
	return _speed_of(int(m)) if m is int or m is float else SPEEDS[-1]


const BRAKE_WINDOW_S := 3.0 # seconds of continuous x8 play that are judged together
const BRAKE_HOLDS := 0.85 # the share of the frames due that a device holding x8 runs
const BRAKE_TICK_S := 0.1 # one tick counts for this much time at most: a single hiccup does not decide


## The brake of the top factor: one tick at the running factor `fast` that lasted `delta` and ran `ran` frames, added to the
## window so far ({} to start). Returns the new window; its "slow" is true once, when a whole window of continuous x8 ran
## fewer than BRAKE_HOLDS of the frames that were due. Any other running factor (partner, scene, panel) starts it over.
static func speed_window(win: Dictionary, fast: int, delta: float, ran: int) -> Dictionary:
	var out := {"s": 0.0, "due": 0.0, "ran": 0, "slow": false}
	if fast != SPEEDS[-1]:
		return out
	var step := minf(delta, BRAKE_TICK_S)
	var s: float = win.get("s", 0.0) + step
	var due: float = win.get("due", 0.0) + step * GBA_FPS * fast
	var done: int = win.get("ran", 0) + ran
	if s < BRAKE_WINDOW_S:
		return {"s": s, "due": due, "ran": done, "slow": false}
	out.slow = done < due * BRAKE_HOLDS
	return out


## the client, unchanged. In an export: the lua/ folder shipped next to the executable (libmgba opens scripts by plain file
## path and an export packs res:// into the .pck); on Android, the copy in the package copied out to user://lua. Otherwise
## lua/coop_main.lua of this repository (two folders above the project). COOP_LUA overrides all of them.
static func lua_main() -> String:
	var env := OS.get_environment("COOP_LUA")
	if env != "":
		return env
	if OS.has_feature("android"):
		return install_lua("res://lua_bundle", "user://lua")
	var shipped := OS.get_executable_path().get_base_dir().path_join("lua/coop_main.lua")
	if not OS.has_feature("editor") and FileAccess.file_exists(shipped):
		return shipped
	return ProjectSettings.globalize_path("res://").path_join("../../lua/coop_main.lua").simplify_path()


## The relay address: what the player typed, else COOP_SERVER, else the local default.
static func default_server() -> String:
	var env := OS.get_environment("COOP_SERVER")
	return env if env != "" else DEFAULT_SERVER


## True for the placeholder address of a build that names no server of its own: it leads to this very device, where nothing may answer
static func is_no_server(text: String) -> bool:
	return text == DEFAULT_SERVER and DEFAULT_SERVER.begins_with("127.")


## "host:port" (the port is optional, 7777) -> {host, port, tls}, or {error}. "tls://host[:port]" (port 443) says the server is
## reached over TLS (online_bridge.gd). The text ends up inside Lua code, so only hostname/IPv4 characters are accepted.
static func parse_server(text: String) -> Dictionary:
	return OnlineBridge.parse_address(text)


## The Lua call that connects the client: a new room without a code, the partner's room with one.
## `seats` = 3 asks the relay for a trio room (`coop.host(h, p, 3)`): a room's size is fixed when it is created.
## `was`: the seat this app had in that room before it was closed (-1: none known), so it gets its own back.
static func connect_call(host: String, port: int, room: String, seats := 2, was := -1) -> String:
	room = room.strip_edges().to_upper()
	var key := room_key(room)
	room = room_code(room)
	if room == ANY_ROOM: # a join with no code: the Local game's relay lets it into its only room (the secret names it: "~KEY")
		return "coop.join(%s, %s, %d)" % [to_lua("~" + key if key != "" else ""), to_lua(host), port]
	if key != "":
		room += "~" + key
	if room == "":
		if seats == 3:
			return "coop.host(%s, %d, 3)" % [to_lua(host), port]
		return "coop.host(%s, %d)" % [to_lua(host), port]
	if was >= 0:
		return "coop.join(%s, %s, %d, %d)" % [to_lua(room), to_lua(host), port, was]
	return "coop.join(%s, %s, %d)" % [to_lua(room), to_lua(host), port]


## The call that moves a running client into another room (Coop:switch): connect_call's join, as a switch
static func switch_call(host: String, port: int, room: String) -> String:
	return connect_call(host, port, room).replace("coop.join(", "coop.switch(")


# The client is told to reconnect only to a host the portal saw answer (Coop:gate_reconnects, reach_probe.gd).
const GATE_CALL := "coop.gate(true)"

# mGBA 0.10.5's script socket keeps its number after close and closes it again when the script context goes (core.unload). By
# then the number may belong to another file or socket of the app: Android's fdsan ends the app for that, and elsewhere a Godot
# socket breaks. After the close, a bind that cannot succeed (192.0.2.1 is never this device's) makes mGBA set the number to
# "none". Sent once, right after the script loads.
const SOCKET_CLOSE_FIX := "local m = socket._mt.__index\n" \
	+ "m.close = function(self)\n" \
	+ "  if self._onframecb then callbacks:remove(self._onframecb); self._onframecb = nil end\n" \
	+ "  self._callbacks = {}\n" \
	+ "  if self._s then self._s:close(); self._s:open('192.0.2.1', 0) end\n" \
	+ "end"


static func reach_call(ok: bool) -> String:
	return "coop.reach(%s)" % ("true" if ok else "false")


static func valid_room(room: String) -> bool:
	return RegEx.create_from_string("^([A-Za-z0-9]{0,8}|[*])(~[A-Za-z0-9]{1,32})?$").search(room.strip_edges()) != null


## A Local game's join carries the room's secret after the code: "CODE~KEY", "*~KEY" for the host's only room (see docs/protocol.md,
## "Local game join secret"). The code part is what is typed and shown; the secret never is.
static func with_key(code: String, key: String) -> String:
	return code if key == "" else "%s~%s" % [code if code != "" else ANY_ROOM, key]


static func room_code(room: String) -> String: # the code part of "CODE~KEY" ("*" stays "*")
	var i := room.find("~")
	return room if i < 0 else room.substr(0, i)


static func room_key(room: String) -> String:
	var i := room.find("~")
	return "" if i < 0 else room.substr(i + 1)


## A room code is typed through this filter, so a malformed one never reaches a message: letters and digits only,
## upper case, at most 8. Join stays disabled until room_ready.
static func filter_room(text: String) -> String:
	var out := ""
	for ch in text.to_upper():
		if (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9"):
			out += ch
	return out.substr(0, 8)


static func room_ready(text: String) -> bool:
	return text.length() >= 1 and filter_room(text) == text.to_upper().strip_edges()


# ---- the client's status channel -------------------------------------------------------------------------
# lua/coop_main.lua logs "@@coop-status {json}" whenever the state changes. A log line is a notice ONLY with the "@@coop-notice " prefix
# (route_line, notice_filter.gd); every other line goes to the log file and nowhere else.
const STATUS_PREFIX := "@@coop-status "


## The status dictionary of a log line (room, host, connected, in_room, partner, silent, away, paused,
## reconnecting), or {}
## when the line is an ordinary notice.
static func parse_status(line: String, st_lines: Lines = null) -> Dictionary:
	var ln := st_lines if st_lines != null else shared
	if line.begins_with(RNDLOG_PREFIX):
		take_rnd_log_chunk(line, ln) # no status of its own; main.gd prints the line like any debug line (the DEBUG_PREFIX branch)
		return {}
	if not line.begins_with(STATUS_PREFIX):
		return {}
	var j := JSON.new() # not JSON.parse_string: a bad line is a normal outcome, not an engine error
	if j.parse(line.substr(STATUS_PREFIX.length())) != OK:
		return {}
	if not j.data is Dictionary:
		return {}
	var st: Dictionary = j.data
	var sv: Variant = st.get("settings")
	if sv is Dictionary and sv.get("rnd_log_sig") is String and sv["rnd_log_sig"] == ln.rnd_log_done.get("sig"):
		sv["rnd_log"] = ln.rnd_log_done["text"] # the spoiler log is back in the view, as if the status line had carried it
	return st


# ---- the spoiler log --------------------------------------------------------------------------------------------
# The core's log callback cuts a line at 4095 bytes (src/mgba_core.cpp), so the randomizer's spoiler log (~130 KB with every option
# on) cannot ride the status line. lua/lib/coop.lua status_settings sends it once per configuration as chunk lines, before the
# status line that names it (settings.rnd_log_sig): "@@coop-debug rndlog {sig, i, n, t}". They carry the debug prefix so main.gd
# prints them and shows nothing; parse_status keeps the pieces here and puts the text back into the next status that names the same
# signature, so the settings screen still reads view.rnd_log. A game switch loads a new Lua state, which sends its log again.
const RNDLOG_PREFIX := "@@coop-debug rndlog "
const RNDLOG_MAX_CHUNKS := 400 # 400 x 3.5 KB: far above any log (~38 chunks)


# What a console line leaves behind between two lines, kept per seat (two cores' "@@coop-part" slices and spoiler-log chunks would
# interleave in one process-wide state). main.gd owns one and passes it to route_line; with none given a call uses `shared` (the checks).
class Lines:
	var rnd_log_parts := {} # i -> text of the signature being received
	var rnd_log_sig := ""
	var rnd_log_done := {} # {sig, text} of the last complete log
	var part_seq := -1
	var part_n := 0
	var part_slices := {} # i -> slice


static var shared := Lines.new()


static func take_rnd_log_chunk(line: String, st_lines: Lines = null) -> bool:
	var ln := st_lines if st_lines != null else shared
	var j := JSON.new()
	if j.parse(line.substr(RNDLOG_PREFIX.length())) != OK or not j.data is Dictionary:
		return false
	var d: Dictionary = j.data
	if not (d.get("sig") is String and d.get("t") is String and d.get("i") is float and d.get("n") is float):
		return false
	var i := int(d["i"])
	var n := int(d["n"])
	if n < 1 or n > RNDLOG_MAX_CHUNKS or i < 1 or i > n:
		return false
	if d["sig"] != ln.rnd_log_sig:
		ln.rnd_log_sig = d["sig"]
		ln.rnd_log_parts = {}
	ln.rnd_log_parts[i] = d["t"]
	if ln.rnd_log_parts.size() == n:
		var text := ""
		for k in range(1, n + 1):
			text += str(ln.rnd_log_parts.get(k, ""))
		ln.rnd_log_done = {"sig": ln.rnd_log_sig, "text": text}
		ln.rnd_log_parts = {}
	return true


static func rnd_log_reset(st_lines: Lines = null) -> void: # the checks start from nothing
	var ln := st_lines if st_lines != null else shared
	ln.rnd_log_parts = {}
	ln.rnd_log_sig = ""
	ln.rnd_log_done = {}


# The client's events (a refusal, a loss, a failed load): "@@coop-event {json}" with a "code" and a small payload. The portal
# turns each into a dialog or a reworded notice (notices.gd); the client's own English sentences stop being the user interface.
# The contract (code: payload) is EVENT_CODES; the Lua lines that emit them are in lua/.
const EVENT_PREFIX := "@@coop-event "
const PAIR_PREFIX := "@@coop-pair " # the pair key of an online duo (friends.gd): a secret, never logged
const EVENT_CODES := {
	"no_room": ["room"], "room_full": ["room"], "server_full": [], "server_refused": ["reason"], "lost_server": [],
	"peer_busy": ["slot"], "load_failed": ["why", "id"], "lost_no_save": ["fail"], "saves_differ": ["mine", "theirs"],
	"load_asked": ["who", "label"], "not_possible": ["op", "why"], "refused": ["why", "name"],
}


## The event of a log line ({code, ...payload}), or {} for any other line, a bad JSON or a code the portal does not know. Only
## the payload keys of EVENT_CODES[code] survive, strings cut to 80 characters: the client is not trusted to shape a dialog.
static func parse_event(line: String) -> Dictionary:
	if not line.begins_with(EVENT_PREFIX):
		return {}
	var j := JSON.new()
	if j.parse(line.substr(EVENT_PREFIX.length())) != OK or not j.data is Dictionary:
		return {}
	var code := str(j.data.get("code", ""))
	if not EVENT_CODES.has(code):
		return {}
	var out := {"code": code}
	for k: String in EVENT_CODES[code]:
		var v: Variant = j.data.get(k)
		if v is String:
			out[k] = (v as String).substr(0, 80)
		elif v is int or v is float or v is bool:
			out[k] = v
	return out


const PERF_PREFIX := "@@coop-perf "
# A client log line meant for the log only (debug detail: result codes, counters, reasons): the portal prints it and shows nothing
# 
const DEBUG_PREFIX := "@@coop-debug "


## The client's answer to coop.perf ({rtt: frames of the last round trip to the relay, -1 when none yet}), or {}.
static func parse_perf(line: String) -> Dictionary:
	if not line.begins_with(PERF_PREFIX):
		return {}
	var j := JSON.new()
	if j.parse(line.substr(PERF_PREFIX.length())) != OK:
		return {}
	return j.data if j.data is Dictionary else {}


# ---- a long line in pieces ---------------------------------------------------------------
# The core cuts a console line at 4095 bytes (src/mgba_core.cpp), and a cut status line is no JSON. lua/lib/logline.lua therefore sends a
# line longer than 3500 bytes as "@@coop-part <seq> <i>/<n> <slice>"; take_part keeps the slices and returns the whole line once the
# last one is in, "" before. A new <seq> drops what an older line left behind; a line of more than PART_MAX_N pieces is refused.
const PART_PREFIX := "@@coop-part "
const PART_MAX_N := 64 # 64 x 3000 bytes: far above any status line


static func take_part(line: String, st_lines: Lines = null) -> String:
	var ln := st_lines if st_lines != null else shared
	var rest := line.substr(PART_PREFIX.length())
	var sp1 := rest.find(" ")
	var sp2 := rest.find(" ", sp1 + 1)
	if sp1 < 1 or sp2 < 0:
		return ""
	var seq := rest.substr(0, sp1)
	var frac := rest.substr(sp1 + 1, sp2 - sp1 - 1)
	if not seq.is_valid_int() or frac.count("/") != 1:
		return ""
	var i_s := frac.get_slice("/", 0)
	var n_s := frac.get_slice("/", 1)
	if not (i_s.is_valid_int() and n_s.is_valid_int()):
		return ""
	var i := int(i_s)
	var n := int(n_s)
	if n < 1 or n > PART_MAX_N or i < 1 or i > n:
		return ""
	if int(seq) != ln.part_seq or n != ln.part_n:
		ln.part_seq = int(seq)
		ln.part_n = n
		ln.part_slices = {}
	ln.part_slices[i] = rest.substr(sp2 + 1)
	if ln.part_slices.size() < n:
		return ""
	var whole := ""
	for k in range(1, n + 1):
		whole += str(ln.part_slices.get(k, ""))
	ln.part_slices = {}
	ln.part_n = 0
	return whole


static func part_reset(st_lines: Lines = null) -> void:
	var ln := st_lines if st_lines != null else shared
	ln.part_seq = -1
	ln.part_n = 0
	ln.part_slices = {}


## THE router of the client's console lines (main.gd's loop calls nothing else). Returns {kind, ...}:
##   status {status}   event {event}   perf {rtt}   chunk (a piece of a longer line, nothing to do)   debug {text}
##   notice {text}     the only kind that may reach the bubble, and even then through NoticeFilter.clean at the bubble
##   error {text}      a Lua / mGBA failure: the player gets NoticeFilter.friendly_error, the text goes to the log
##   log {text}        anything else, "@@" lines the portal does not know included: the log file only
static func route_line(raw: String, st_lines: Lines = null) -> Dictionary:
	var line := NoticeFilter.normalise_line(raw)
	if line.begins_with(PART_PREFIX):
		line = take_part(NoticeFilter.normalise_line(raw, true), st_lines)
		if line == "":
			return {"kind": "chunk"}
		line = NoticeFilter.normalise_line(line)
	if line.begins_with(RNDLOG_PREFIX):
		take_rnd_log_chunk(line, st_lines)
		return {"kind": "chunk"}
	if line.begins_with(STATUS_PREFIX):
		var st := parse_status(line, st_lines)
		return {"kind": "status", "status": st} if not st.is_empty() else {"kind": "log", "text": line}
	if line.begins_with(EVENT_PREFIX):
		var ev := parse_event(line)
		return {"kind": "event", "event": ev} if not ev.is_empty() else {"kind": "log", "text": line}
	if line.begins_with(PERF_PREFIX):
		var pf := parse_perf(line)
		return {"kind": "perf", "rtt": int(pf.get("rtt", -1))} if not pf.is_empty() else {"kind": "log", "text": line}
	if line.begins_with(DEBUG_PREFIX):
		return {"kind": "debug", "text": line.substr(DEBUG_PREFIX.length())}
	if line.begins_with(NoticeFilter.NOTICE_PREFIX):
		return {"kind": "notice", "text": line.substr(NoticeFilter.NOTICE_PREFIX.length())}
	if NoticeFilter.looks_like_error(line):
		return {"kind": "error", "text": line}
	return {"kind": "log", "text": line}


## Which seats need their own picture, from a status. {"me": reason or "", "seats": {seat int: reason}}.
## Empty reason = covered by player 1's picture. No UI reads it yet.
static func own_view(st: Dictionary) -> Dictionary:
	var out := {"me": "", "seats": {}}
	var ov: Variant = st.get("ov")
	if not ov is Dictionary:
		return out
	if ov.get("me") is String:
		out["me"] = ov["me"]
	var seats: Variant = ov.get("seats")
	if seats is Dictionary:
		for k in seats:
			if seats[k] is String and str(k).is_valid_int():
				out["seats"][int(str(k))] = seats[k]
	return out


## The Lua call that says a panel of this seat's is open or closed (it needs its own view while open).
static func panel_lua(on: bool) -> String:
	return "coop.panel(%s)" % ("true" if on else "false")


## The Lua call that says this player's app goes to the background (true) or is back: the partner is told (docs/protocol.md "away").
static func away_lua(on: bool) -> String:
	return "coop.away(%s)" % ("true" if on else "false")


## The Lua call that says this seat's game is on screen (an inset or a split view shows it) or not: a game nobody sees draws no ghosts.
static func shown_lua(on: bool) -> String:
	return "coop.shown(%s)" % ("true" if on else "false")


## The Lua call that says whether the session is in One view: the leash's "Screen box" shape applies only there.
static func one_view_lua(on: bool) -> String:
	return "coop.one_view(%s)" % ("true" if on else "false")


## What to show for the partner. had_partner: someone was in this room before (so "gone" is not "not here yet").
static func partner_state(st: Dictionary, had_partner: bool, in_menu := false) -> String:
	if not st.get("in_room", false):
		return Lang.t("offline")
	if st.get("partner", false):
		if st.get("away", false): # its app is in the background (it said so): that explains the silence that would follow
			return Lang.t("away")
		if st.get("silent", false) or (in_menu and st.get("quiet", false)):
			return Lang.t("not responding")
		return Lang.t("paused") if st.get("paused", false) else Lang.t("connected")
	if had_partner:
		return Lang.t("disconnected (game paused)") if st.get("paused", false) else Lang.t("disconnected")
	return Lang.t("waiting")


# ---- sending the settings to the client ----------------------------------------------------------------------------

## Lua that sets the pair rules (lua/lib/rules.lua keys). Only catalog values reach it (see to_lua).
static func rules_call(rules: Dictionary) -> String:
	return "coop.client.pair.rules = %s" % to_lua(rules)


## Whom the player's screen was shared with the last time (settings.gd `screen_for`), told after the rules: anybody else finds it switched off
static func screen_for_call(whom: String) -> String:
	return "if coop.client.screen_for then coop.client:screen_for(%s) end" % to_lua(whom)


## The adapter for the engine side of Convenience, Cheats and free mode. Contract the
## portal offers: it assigns the plain table coop.client.options = { convenience = {...}, cheats = {...}, free_mode = bool }
## (the keys of settings.gd's catalog; cheats = {} unless cheat mode was activated). The 6b engine reads that table when it
## is wired; until then nothing reads it and the catalog marks those settings "live = false" (shown disabled).
static func options_call(options: Dictionary) -> String:
	return "coop.client.options = %s" % to_lua(options)


## Settings > My game > Each player in their own language: told before host or join, and at once when it changes (Coop:set_own_language)
static func own_language_call(on: bool) -> String:
	return "coop.own_language(%s)" % ("true" if on else "false")


## The honor checklist of the applied named challenge (profiles.gd) for the OBS feed (Coop:set_honor). Each line keeps only plain
## text (letters, digits, spaces and.,; : '  + / - %): nothing in it can end the Lua string.
static func honor_call(lines: Array) -> String:
	var rx := RegEx.create_from_string("[^A-Za-z0-9 .,;:'()+/%-]")
	var out: PackedStringArray = []
	for l in lines:
		out.append('"%s"' % rx.sub(str(l), "", true))
	return "coop.client:set_honor({ %s })" % ", ".join(out)


## The named challenge the game holds, for the run record its achievements read (Coop:set_preset); "" is none.
static func preset_call(id: String) -> String:
	return "coop.client:set_preset(%s)" % to_lua(id)


## A GDScript Dictionary / Array / bool / int / float / String as Lua source. Keys that are not plain identifiers are dropped. A string
## becomes a Lua string literal that carries it whole (lua_string): spaces, punctuation, quotes, backslashes, line breaks and accents
## arrive intact and nothing in it can end the literal. Any other type becomes nil: asserts do not run in an export, so this is the guard.
static func to_lua(v: Variant) -> String:
	if v is Dictionary:
		var parts: PackedStringArray = []
		var ident := RegEx.create_from_string("^[a-z_][a-z0-9_]*$")
		for k: String in v:
			if ident.search(k) != null:
				parts.append("%s = %s" % [k, to_lua(v[k])])
		return "{ %s }" % ", ".join(parts)
	if v is Array:
		var items: PackedStringArray = []
		for item in v:
			items.append(to_lua(item))
		return "{ %s }" % ", ".join(items)
	if v is String or v is StringName:
		return lua_string(str(v))
	if v is bool:
		return "true" if v else "false"
	if v is int:
		return str(v)
	if v is float:
		return str(v) if is_finite(v) else "nil"
	return "nil"


## One Lua string literal for any text. Printable ASCII stays as typed, except the quote and the backslash (escaped); every other byte
## (control characters, line breaks, and each byte of the UTF-8 form of an accent, a symbol, an emoji) leaves as a three-digit decimal
## escape \ddd, so the line is pure printable ASCII, Lua rebuilds the exact bytes, and no text can close the literal or start code.
static func lua_string(text: String) -> String:
	var out := PackedStringArray()
	for b in text.to_utf8_buffer():
		if b == 0x22:
			out.append('\\"')
		elif b == 0x5C:
			out.append("\\\\")
		elif b >= 0x20 and b < 0x7F:
			out.append(char(b))
		else:
			out.append("\\%03d" % b)
	return '"%s"' % "".join(out)


## Lua that turns the joint checkpoints on: dir = this ROM's folder, absolute; solo = "Play alone" (a
## rolling autosave of its own). The path goes in a Lua long string: "" when it cannot (it holds the closing bracket or a line break).
## Saved = 1 / 0, whether this slot's game holds a save on this device (rom_library.gd save_info),
## -1 = not said. A game with none tells the partner with its NEW GAME pick; a game with one is not dragged into it (lib/screen.lua on_tm).
## `pair` = the game's pair id (8 hex, made by the portal when the game was created; "" = none yet): the host's Lua starts from it.
## `proof` = what the pair proof needs (lua/lib/coop/pairproof.lua _pp_open): rand (random bytes as hex, never written anywhere), known
## ({ pair id: the partner's name }) and same (both games are on this device).
static func checkpoints_call(dir: String, solo: bool, saved := -1, pair := "", proof := {}) -> String:
	var root := dir.replace("\\", "/")
	if not root.ends_with("/"):
		root += "/"
	if root.contains("]==]") or root.contains("\n") or root.contains("\r"):
		return ""
	var said := "" if saved < 0 else (", saved = %s" % ("true" if saved > 0 else "false"))
	if pair.length() == 8 and pair.is_valid_hex_number():
		said += ", pair = \"%s\"" % pair.to_lower()
	var known: Dictionary = proof.get("known", {})
	if not known.is_empty():
		said += ", known = { %s }" % ", ".join(known.keys().map(func(p: String) -> String: return "[%s] = %s" % [lua_string(p), lua_string(known[p])]))
	if proof.get("same", false):
		said += ", same = true"
	if str(proof.get("rand", "")) != "":
		said += ", rand = \"%s\"" % proof.rand
	return "coop.checkpoints([==[%s]==], { solo = %s%s })" % [root, "true" if solo else "false", said]


## The build and the ROM this portal plays: the
## export's number (res://build.txt when the export wrote one; 0 outside an export) and the ROM file's sha1. The client puts both in
## its "hi", so two partners on another version or another ROM are told.
static func build_number() -> int:
	var f := FileAccess.open("res://build.txt", FileAccess.READ)
	if f == null:
		return 0
	return maxi(f.get_as_text().strip_edges().to_int(), 0)


static func build_call(number: int, rom_sha1: String) -> String:
	var parts := []
	if number > 0:
		parts.append("build = %d" % number)
	if rom_sha1.length() == 40 and rom_sha1.is_valid_hex_number(false):
		parts.append('rom = "%s"' % rom_sha1.to_lower())
	return "coop.build_info({ %s })" % ", ".join(parts)


# ---- writing files that must survive a crash --------------------------------------------

## Writes a file and makes sure all of it is there: OK, or the error. On a full disk Godot reports nothing for a write smaller than its
## buffer (store_buffer true, get_error OK after the flush, and an empty file), so the size is read back (Android's content:// places have none to read)
static func write_whole(path: String, data: PackedByteArray) -> Error:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	var stored := f.store_buffer(data)
	f.flush() # out of the buffer; Godot's flush does not fsync: write_atomic does that with the native call
	var err := f.get_error()
	f.close()
	if err != OK:
		return err
	return OK if stored and (path.begins_with("content://") or FileAccess.get_size(path) == data.size()) else ERR_FILE_CANT_WRITE


## Writes the whole file next to its place and renames it over the old one: a crash or a kill mid-write leaves the old file whole,
## never an empty or half-written one (a plain FileAccess WRITE truncates first). OK, or the error.
static func write_atomic(path: String, data: PackedByteArray) -> Error:
	var tmp := path + preload("res://seats.gd").tmp_suffix() # seat 1: ".tmp" as always; seats 2-3 their own, so two windows writing one shared file never share the temporary
	var err := write_whole(tmp, data)
	if err == OK and not sync_file(ProjectSettings.globalize_path(tmp)):
		err = ERR_FILE_CANT_WRITE
	if err != OK:
		DirAccess.remove_absolute(tmp)
		return err
	return DirAccess.rename_absolute(tmp, path)


# fsync of a finished file through the extension (MgbaCore.sync_file). True where the extension is not there (the checks, an old
# build): the write still goes ahead, only without the sync. False when the sync itself failed, so the caller does not rename.
static var _syncer: Object = null


static func sync_file(real_path: String) -> bool:
	if _syncer == null and ClassDB.class_exists("MgbaCore") and ClassDB.class_has_method("MgbaCore", "sync_file"):
		_syncer = ClassDB.instantiate("MgbaCore")
	return _syncer == null or _syncer.call("sync_file", real_path) == true


## True when `need` more bytes can be written in `dir`. The emulator maps the save file in memory, so a full disk ends the app without a
## word (SIGBUS) instead of failing a write: this is asked before a core opens a save. The free space decides; where the system does not
## say, or says little, a file is really written and deleted.
const SAVE_ROOM := 1 << 20 # a 128 KB save, its backup and a checkpoint


static func can_write(dir: String, need := SAVE_ROOM) -> bool:
	var probe := dir.path_join(".room.tmp")
	var d := DirAccess.open(dir)
	var data := PackedByteArray()
	data.resize(16 if d != null and d.get_space_left() >= need else need)
	var ok := write_atomic(probe, data) == OK
	DirAccess.remove_absolute(probe)
	return ok


## ConfigFile.save, atomically: user://portal.cfg holds the ROM choice, the pairing, the settings and the partners.
static func save_cfg(cfg: ConfigFile, path: String) -> Error:
	return write_atomic(path, cfg.encode_to_text().to_utf8_buffer())


## portal.cfg into `cfg`. A file that is there and cannot be read is moved aside as <path>.bad before anything saves the defaults over
## it, `cfg` is left empty and true comes back. A missing file is a first start, not damage.
static func load_cfg(cfg: ConfigFile, path: String) -> bool:
	if cfg.load(path) == OK or not FileAccess.file_exists(path):
		return false
	cfg.clear()
	if DirAccess.rename_absolute(path, path + ".bad") != OK:
		DirAccess.copy_absolute(path, path + ".bad") # held open by another program: a copy, before the next save writes over it
	return true


# ---- Android and the Local game --------------------------------------------------------------------------

## Copies the client folder from (res://lua_bundle in the APK, added by addons/local_hotspot at export) to a real folder and
## returns the path of its coop_main.lua. Every start: the copy always matches the installed version (about 0.5 MB).
static func install_lua(from: String, to: String) -> String:
	_copy_dir(from, to)
	return ProjectSettings.globalize_path(to.path_join("coop_main.lua"))


static func _copy_dir(from: String, to: String) -> void:
	DirAccess.make_dir_recursive_absolute(to)
	for f in DirAccess.get_files_at(from):
		var data := FileAccess.get_file_as_bytes(from.path_join(f))
		if FileAccess.get_file_as_bytes(to.path_join(f)) != data: # a good copy is left alone: a full disk must not empty it
			write_atomic(to.path_join(f), data)
	for d in DirAccess.get_directories_at(from):
		_copy_dir(from.path_join(d), to.path_join(d))


# The Local game's relay port. 7777 for a player; a check sets COOP_LOCAL_PORT to a free port of its own so that checks running at once
# do not fight over it. Everything that shows or dials the port (the QR/link, the notices, the join address) reads this one value.
static var LOCAL_PORT := _env_port("COOP_LOCAL_PORT", 7777)
# Tried in this order when another program holds LOCAL_PORT (7778 is left out: discovery's). None under COOP_LOCAL_PORT: two checks
# running at once must not land on each other's ports.
static var LOCAL_PORTS_MORE: Array = [] if OS.has_environment("COOP_LOCAL_PORT") else range(7779, 7787)
# The port this device's own relay listens on (lobby_play.gd start_relay sets it). Whatever shows or dials this device's relay reads this
# one; LOCAL_PORT stays the guess for another device's.
static var own_port := LOCAL_PORT


# LAN discovery's UDP port (lan_beacon.gd answers on it, lan_find.gd asks on it): the one above the relay's, so a check that moves
# COOP_LOCAL_PORT moves this one with it.
static var FIND_PORT := _env_port("COOP_FIND_PORT", LOCAL_PORT + 1)


static func _env_port(name: String, fallback: int) -> int:
	var e := OS.get_environment(name)
	return int(e) if e.is_valid_int() and int(e) > 0 and int(e) < 65536 else fallback


## This device's private IPv4 addresses, the hotspot's first: what the other player types as the server. The interface of
## a LocalOnlyHotspot is called ap0, swlan0, softap0 or wlan1 depending on the phone; mobile data (rmnet, ccmni) is left out.
## A phone that keeps its home Wi-Fi while its hotspot is open (STA + AP concurrency) has both: the hotspot's, then the home one's.
static func lan_addresses() -> PackedStringArray:
	return lan_addresses_of(IP.get_local_interfaces())


# Networks that live inside this computer (containers, virtual machines): their address leads nowhere from another device. Starts of the
# interface's name (Linux) or of its friendly name (Windows, where the name is a code); lower case.
const INNER_NETS: Array[String] = ["docker", "br-", "veth", "virbr", "vboxnet", "vmnet", "lxcbr", "lxdbr", "podman", "cni", "waydroid",
	"vethernet (wsl", "vethernet (default switch", "vethernet (nat", "virtualbox", "vmware"]
const TUNNEL_NETS: Array[String] = ["tun", "tap", "wg", "zt", "utun", "feth", "ppp", "ipsec", "ham", "et_", "n2n"]
# 2. Words no card is called by, anywhere in the name ("Acme VPN Adapter", "OpenVPN Wintun", "nordlynx")
const TUNNEL_WORDS: Array[String] = ["vpn", "tailscale", "zerotier", "wireguard", "radmin", "hamachi", "netbird", "netmaker", "nebula",
	"easytier", "nordlynx", "cloudflarewarp", "cloudflare warp", "wintun", "tunnel"]
# NetBird's wt0, n2n's edge0
const TUNNEL_NUMBERED := "^(wt|edge)[0-9]+$"
# 3. Linux says it itself, whatever the user called it: a TUN or TAP device, or a WireGuard one
static var sys_net := "/sys/class/net" # the check points it at made-up files


static func _is_tunnel(iface: Dictionary) -> bool:
	var numbered := RegEx.create_from_string(TUNNEL_NUMBERED)
	var names := _names_of(iface)
	if names.any(func(n: String) -> bool: return n.begins_with("vethernet")):
		return false
	# Windows gave no name at all (the registry could not be read): only the address is left to tell by
	if names[0].begins_with("{") and names[1] in ["", names[0]] and names[2] == "":
		return Array(iface.get("addresses", [])).any(func(a: String) -> bool: return is_virtual_ipv4(a))
	for n in names:
		if numbered.search(n) != null or TUNNEL_NETS.any(func(s: String) -> bool: return n.begins_with(s)) \
				or TUNNEL_WORDS.any(func(w: String) -> bool: return n.contains(w)):
			return true
	var dir := sys_net.path_join(str(iface.get("name", "")).validate_filename())
	return FileAccess.file_exists(dir.path_join("tun_flags")) or _system_text(dir.path_join("uevent")).contains("DEVTYPE=wireguard")


## A file of /sys, read line by line: its length on record is a whole page whatever it holds, and reading it whole filled the rest with
## leftover memory, one engine error per byte. "" when it cannot be read.
static func _system_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	var out := ""
	while f != null and not f.eof_reached() and out.length() < 4096:
		out += f.get_line() + "\n"
	return out


## An interface's names, lower case: Linux's or Windows' GUID, Windows' connection name and its driver's description (win_adapters.gd)
static func _names_of(iface: Dictionary) -> Array[String]:
	return [str(iface.get("name", "")).to_lower(), str(iface.get("friendly", "")).to_lower(), str(iface.get("description", "")).to_lower()]


static func _is_net(iface: Dictionary, starts: Array[String]) -> bool:
	var names := _names_of(iface)
	return starts.any(func(s: String) -> bool: return names.any(func(n: String) -> bool:
		return n.begins_with(s) and not (s == "veth" and n.begins_with("vethernet")))) # Windows' "vEthernet (External)" is the real network


## lan_addresses from a list of interfaces as IP.get_local_interfaces gives them ({name, friendly, addresses}): the checks pass made-up
## ones. The first one is what the QR code and the link carry, so a network inside this computer counts only when there is nothing else.
static func lan_addresses_of(ifaces: Array) -> PackedStringArray:
	var out: PackedStringArray = []
	for n in lan_networks_of(ifaces):
		out.append_array(n.addresses)
	return out


## The same addresses grouped by network: [{name, addresses}]. name "" is the network this device is on (home Wi-Fi, cable, its own
## hotspot); any other name is a virtual network (Tailscale, ZeroTier...), one entry per product. The order is lan_addresses'.
static func lan_networks_of(ifaces: Array) -> Array:
	var real := WinAdapters.fill(ifaces).filter(func(i: Dictionary) -> bool: return not _is_net(i, INNER_NETS))
	var out: Array = []
	var seen := _addresses_in(real.filter(func(i: Dictionary) -> bool: return not _is_tunnel(i)))
	if not seen.is_empty():
		out.append({"name": "", "addresses": seen.duplicate()})
	for iface in real.filter(func(i: Dictionary) -> bool: return _is_tunnel(i)):
		for a in _addresses_in([iface]):
			if a in seen:
				continue
			seen.append(a)
			var name := network_name(iface, a)
			var at := out.map(func(n: Dictionary) -> String: return n.name).find(name)
			if at < 0:
				out.append({"name": name, "addresses": PackedStringArray([a])})
			else:
				var more: PackedStringArray = out[at].addresses
				more.append(a)
				out[at].addresses = more
	if out.is_empty():
		var any := _addresses_in(ifaces)
		if not any.is_empty():
			out.append({"name": "", "addresses": any})
	return out


static func lan_networks() -> Array:
	return lan_networks_of(IP.get_local_interfaces())


## The product behind a tunnel interface, for the player: by its name, else by its address range, else "VPN". A guess only picks the
## words on screen.
static func network_name(iface: Dictionary, address: String) -> String:
	var names := _names_of(iface)
	for known in [["tailscale", "Tailscale"], ["zerotier", "ZeroTier"], ["^(zt|feth)", "ZeroTier"], ["radmin", "Radmin VPN"],
			["hamachi|^ham", "Hamachi"], ["netbird|^wt[0-9]", "NetBird"], ["netmaker", "Netmaker"], ["nebula", "Nebula"],
			["easytier|^et_", "EasyTier"], ["nordlynx", "NordVPN Meshnet"], ["cloudflare ?warp", "Cloudflare WARP"], ["openvpn", "OpenVPN"],
			["^vpn_| - vpn client$|^vpn client adapter", "SoftEther"], ["^n2n|^edge[0-9]", "n2n"], ["wireguard|^wg", "WireGuard"]]:
		var re := RegEx.create_from_string(known[0])
		if names.any(func(n: String) -> bool: return re.search(n) != null):
			return known[1]
	if address.begins_with("25."):
		return "Hamachi"
	if address.begins_with("26."):
		return "Radmin VPN"
	# Android (tunN) and macOS (utunN) number every program's adapter alike: macOS's defaults of two, else the commonest on 100.64/10
	if is_virtual_ipv4(address):
		if "".join(names).is_empty(): # no adapter to look at: a failed join asks by the host's address alone
			return "Tailscale"
		for n in names:
			if n == "utun100":
				return "NetBird"
			if n == "utun69":
				return "Netmaker"
		if names.any(func(n: String) -> bool: return n.begins_with("tun") or n.begins_with("utun")):
			return "Tailscale"
	return "VPN"


## An interface's usable addresses, the hotspot's first. IPv6 only for a tunnel that gives no usable IPv4 one (a virtual network set
## to IPv6 alone): a network that has both is offered by its IPv4 address, which is shorter to type.
static func _addresses_in(ifaces: Array) -> PackedStringArray:
	var first: PackedStringArray = []
	var rest: PackedStringArray = []
	for iface in ifaces:
		var name: String = iface.get("name", "")
		if name.begins_with("rmnet") or name.begins_with("ccmni"):
			continue
		var hotspot := name.begins_with("ap") or name.begins_with("swlan") or name.begins_with("softap") or name == "wlan1"
		var tunnel := _is_tunnel(iface)
		var all: Array = iface.get("addresses", [])
		var usable := all.filter(func(a: String) -> bool: return is_private_ipv4(a) or (tunnel and is_virtual_ipv4(a)))
		if usable.is_empty() and tunnel:
			usable = all.filter(is_unique_local_ipv6)
		for a: String in usable:
			if not a in first and not a in rest:
				(first if hotspot else rest).append(a)
	return first + rest


## A private IPv6 address (fc00::/7), the range virtual networks give; never a link-local or a public one
static func is_unique_local_ipv6(a: String) -> bool:
	return RegEx.create_from_string("^[Ff][CcDd][0-9A-Fa-f]{2}:").search(a) != null


## "host:port" as it is shown, kept and read back by parse_server: an IPv6 host goes in brackets
static func join_address(host: String, port: int) -> String:
	return ("[%s]:%d" if ":" in host else "%s:%d") % [host, port]


## A private IPv4 address (10/8, 172.16/12, 192.168/16)
static func is_private_ipv4(a: String) -> bool:
	return RegEx.create_from_string("^(10[.]|192[.]168[.]|172[.](1[6-9]|2[0-9]|3[01])[.])[0-9.]+$").search(a) != null


## The ranges virtual networks use outside the private ones: 100.64/10 (Tailscale, NetBird, Meshnet), 25/8 (Hamachi), 26/8 (Radmin VPN). The last
## two are public allocations those products borrow, so a host's address in them counts only on a tunnel interface.
static func is_virtual_ipv4(a: String) -> bool:
	return RegEx.create_from_string("^(100[.](6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])|25|26)[.][0-9.]+$").search(a) != null


## True when `host` is reached over a virtual network rather than this device's own one: it picks the words of a failed join.
## A virtual range says so itself; a private address (ZeroTier, WireGuard) does when this device has a virtual network and the
## address is on none of its own /24s.
static func far_address(host: String, ifaces: Array) -> bool:
	if is_virtual_ipv4(host) or is_unique_local_ipv6(host): # no home network is offered by IPv6, so such an address is a virtual one
		return true
	if not is_private_ipv4(host):
		return false
	var nets := lan_networks_of(ifaces)
	if not nets.any(func(n: Dictionary) -> bool: return n.name != ""):
		return false
	var mine := host.get_slice(".", 0) + "." + host.get_slice(".", 1) + "." + host.get_slice(".", 2) + "."
	return not nets.any(func(n: Dictionary) -> bool:
		return n.name == "" and Array(n.addresses).any(func(a: String) -> bool: return a.begins_with(mine)))


## The first virtual network this device is on, by name, for a sentence; "" when it is on none
static func virtual_name(ifaces: Array) -> String:
	for n: Dictionary in lan_networks_of(ifaces):
		if n.name != "":
			return Lang.t("your virtual network") if n.name == "VPN" else str(n.name)
	return ""


const SITE_NAME := "tetherwalk.com" # where the newest version is; the same site as InviteLink.SITE (check_ui_fail_steps.gd)

static func newest_line() -> String:
	return Lang.t("The newest version is at %s.") % SITE_NAME


## A host whose app is paused (behind another app, or the screen off): its port still takes the connection, the system does that, and
## nothing answers. The relay never does that to a guess: a refused `look` gets an error, a refused `find` a closed line.
static func asleep_title() -> String:
	return Lang.t("The host's app is asleep")


static func asleep_step() -> String:
	return Lang.t("Ask your partner to open Tetherwalk and leave it on the screen: a phone pauses an app that is behind another one, or with its screen off.")


## A Windows host answers nobody until its firewall lets the app through, on the home network as on a virtual one
static func firewall_step() -> String:
	return Lang.t("On a Windows host, search Windows for \"Allow an app through Windows Firewall\" and tick Tetherwalk under both Private and Public.")


## Why a join at `host` failed, as {title ("" keeps the screen's own), steps}. `seen` is what a TCP line to it did (lan_find.gd tcp_state);
## `pair`: a Continue, which asked for a saved game and no code. `button`: the words of the screen's button that tries again.
static func far_fail(host: String, seen: String, ifaces: Array, pair := false, button := "", shown := "") -> Dictionary:
	var at := shown if shown != "" else host # what the sentences print: dots while the codes are hidden (code_cover.gd)
	var nets := lan_networks_of(ifaces).filter(func(n: Dictionary) -> bool: return n.name != "")
	var name := network_name({}, host) if is_virtual_ipv4(host) else (str(nets[0].name) if not nets.is_empty() else "VPN")
	if host.begins_with("100."): # several programs share this range: the one this device runs says more than the address
		for n: Dictionary in nets:
			if Array(n.addresses).any(func(a: String) -> bool: return a.begins_with("100.")):
				name = n.name
				break
	if name == "VPN":
		name = Lang.t("your virtual network")
	var again := Lang.t("Choose %s.") % (button if button != "" else Lang.t("Try again"))
	if seen == "quiet":
		return {"title": asleep_title(), "steps": [asleep_step(), again]}
	if seen == "refused":
		return {"title": Lang.t("No game is open there"), "steps": [Lang.t("Ask your partner to open the game on the device at %s.") % at, again]}
	if seen == "denied" and pair:
		return {"title": Lang.t("That device is not hosting this saved game"), "steps": [Lang.t("Ask your partner to choose Continue on the device at %s.") % at, again]}
	if seen == "denied":
		return {"title": Lang.t("The code was not accepted"), "steps": [Lang.t("Check the code on the host's screen: the device at %s answers, but not with this code.") % at,
			Lang.t("After several wrong tries, wait a few minutes."), again]}
	if seen == "old":
		return {"title": Lang.t("The other device has an older version"), "steps": [Lang.t("Update the app on the device at %s.") % at + " " + newest_line(),
			Lang.t("Update the app on this device too."), again]}
	# no address here in the host's range: the program is off, or another VPN is on in its place
	var range_start := host.get_slice(".", 0) + "."
	var missing := is_virtual_ipv4(host) and not nets.any(func(n: Dictionary) -> bool: return Array(n.addresses).any(func(a: String) -> bool: return a.begins_with(range_start)))
	if missing or (is_unique_local_ipv6(host) and nets.is_empty()):
		var off := [Lang.t("Turn on %s on this device.") % name, again]
		if not nets.is_empty():
			off.insert(0, Lang.t("Turn off any other VPN on this device, if one is on."))
		return {"title": Lang.t("This device is not on the virtual network"), "steps": off}
	return {"title": Lang.t("No answer from %s") % at, "steps": [Lang.t("Check that %s is on at your partner's end, and that you are both in the same network there.") % name,
		Lang.t("Check that no firewall blocks the game."),
		firewall_step()]}


## What the Local game screen tells the player on this device (os_name: OS.get_name; "this device" because the screen
## may be a phone or a tablet). One short lead for the usual case: the steps appear once hosting starts, and the lines for
## the other cases are `local_help_more`.
static func local_help(os_name: String) -> String:
	match os_name:
		"Android":
			return Lang.t("You create the game: choose Create a local game. This device opens its own Wi-Fi (it uses no mobile data) and shows the steps for the other player.")
		"iOS":
			return Lang.t("With an Android: let the Android create the game, scan its QR code with the Camera app to join its Wi-Fi, then type the server and the room code it shows. With another iPhone or a Mac: Multipeer (allow Local Network access).")
		_:
			return Lang.t("Same Wi-Fi or router? One of you hosts the game and the other joins.")


static func local_help_more(os_name: String) -> String:
	var computers := Lang.t("Laptop: join the Android's Wi-Fi with the network name and password shown under its QR code, then type the server and the room code it shows.") + " " + Lang.t("Desktop PC: it needs Wi-Fi (or a USB Wi-Fi adapter) to do the same, or a cable to the same router as the other player; then one of you hosts here and the other joins.")
	match os_name:
		"Android":
			return computers
		"iOS":
			return Lang.t("With Windows: only online or on the same router.")
	return computers + "\n" + _two_homes()


static func local_help_two_homes(os_name: String) -> String:
	return _two_homes() if os_name in ["Android", "iOS"] else ""


static func _two_homes() -> String:
	return Lang.t("Playing from two homes? Both join the same virtual network: How to play from two homes shows the steps.")


## The fold's title, here with the other help texts (the public export bans device names outside this file and the tables).
static func local_help_fold_title(os_name: String) -> String:
	if os_name in ["Android", "iOS"]:
		return Lang.t("With a laptop or a PC?")
	return Lang.t("With a phone, a cable or two homes?")
