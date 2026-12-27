# SPDX-License-Identifier: GPL-3.0-or-later

## The public report: a text the player can paste into a public GitHub issue or the bugs web (Settings > About > Public report).
## It is the counterpart of the report bundle (report_bundle.gd), which holds the saves and stays for private sharing. This one holds:
## the build, the platform, the game's id and checksum (never the file name), the settings that matter (numbers, switches and the language;
## never a text a player typed) and the last lines of the log, scrubbed. NEVER a .sav, a ROM, a state or a checkpoint: nothing here reads
## the saves, the ROM or the checkpoints folders (a test pins that). The scrubbing is best effort, so the text is shown for the player to read
## before pasting it. Nothing is sent by the portal: the player copies the text and opens the form (ReportLink.bug_url: the repository's GitHub bug form).
extends RefCounted

const BuildInfo := preload("res://build_info.gd")
const CrashLog := preload("res://crash_log.gd")

const LOG_LINES := 80 # the last lines of the log in the report
const MAX_CHARS := 12000 # a GitHub issue takes 65536; this stays well inside and readable
const MIN_NAME := 2 # a name shorter than this is not looked for as a word (it would hit half the log)
const SKIP_KEY := ["name", "token", "code", "pass", "key", "secret", "room", "address", "addr", "host", "url", "server"]
const FILE_EXT := "gba|gbc|gb|nds|sav|srm|sgm|ss\\d?|ips|ups|bps|zip|state|rom|7z"

static var _res := {} # pattern name -> compiled RegEx


static func _re(pattern: String) -> RegEx:
	if not _res.has(pattern):
		_res[pattern] = RegEx.create_from_string(pattern)
	return _res[pattern]


static func _sub(text: String, pattern: String, with: String) -> String:
	return _re(pattern).sub(text, with, true)


static func _escape(s: String) -> String:
	var out := ""
	for c in s:
		out += ("\\" + c) if "\\^$.|?*+()[]{}-/".contains(c) else c
	return out


## Removes what must not go public. `names`: what the player is called (the OBS names, the OS user, ...): looked up as whole words, any case.
static func scrub(text: String, names: Array = []) -> String:
	var t := _sub(text, "[\\w.+-]+@[\\w-]+(?:\\.[\\w-]+)+", "<email>") # first: a name inside an address would split it
	for n in names:
		var s := str(n).strip_edges()
		if s.length() >= MIN_NAME:
			t = _sub(t, "(?i)(?<![\\p{L}\\p{N}_])" + _escape(s) + "(?![\\p{L}\\p{N}_])", "<name>")
	# an address of a server, a link, a mail address
	t = _sub(t, "(?i)\\b(?:wss?|https?|tcp|udp|tls)://[^\\s\"'<>]+", "<url>")
	# a secret named by its key, a token that carries its own shape
	t = _sub(t, "eyJ[\\w-]+\\.[\\w-]+\\.[\\w-]+", "<secret>")
	t = _sub(t, "(?i)\\b(bearer)(\\s+)[\\w.+/=-]+", "$1$2<secret>")
	t = _sub(t, "(?i)\\b((?:[\\w]*_)?(?:token|secret|password|passwd|apikey|api_key|anon_key|authorization|auth|cookie|key)(?:_[\\w]*)?)([\"']?\\s*[:=]\\s*[\"']?)[^\\s\"',;}\\]]+", "$1$2<secret>")
	t = _sub(t, "~[A-HJ-NP-Z2-9]{14}\\b", "~<secret>") # before the paths: after "*" it would read as a home folder, key and all
	# paths: a Windows drive, a Unix home or system folder, "~/"; res:// and user:// are the app's own and stay
	t = _sub(t, "(?i)(?<![\\w])[a-z]:[\\\\/](?:users[\\\\/][^\\\\/\\r\\n]+[\\\\/]?)?[^\\s\"'<>|]*", "<path>")
	t = _sub(t, "(?<![\\w:/.])(?:~|/(?:home|users|root|data|storage|sdcard|mnt|tmp|var|opt|usr|run|media|proc|private|sdcard0|system|vendor))(?:/[^\\s\"'<>|]*)?", "<path>")
	# a file that is a game or a save, however it is named (a ROM's name says which copy the player owns)
	t = _sub(t, "(?i)[\\w .()\\[\\]!&',+-]{0,80}\\.(?:%s)\\b" % FILE_EXT, "<file>")
	# a room code after its word, an address, a long opaque id
	t = _sub(t, "((?i:\\b(?:room(?:[_ ]?(?:code|id))?|invite|join(?:ed)?|code)))([\"']?\\s*[:=#]?\\s*[\"']?)(?:[A-Z0-9]{4,6}|[A-HJ-NP-Z2-9]{7,8})\\b", "$1$2<room>")
	t = _sub(t, "\\b\\d{1,3}(?:\\.\\d{1,3}){3}(?::\\d{1,5})?\\b", "<ip>")
	t = _sub(t, "(?i)(?<![\\w:])(?:(?:[0-9a-f]{1,4}:){7}[0-9a-f]{1,4}|(?:[0-9a-f]{1,4}:){1,6}:[0-9a-f]{0,4}(?::[0-9a-f]{1,4}){0,5}|::(?:[0-9a-f]{1,4}:){0,6}[0-9a-f]{1,4})(?![\\w:])", "<ip>")
	t = _sub(t, "(?i)\\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\b", "<id>")
	t = _sub(t, "(?<![\\w/.-])(?![0-9a-fA-F]{40}(?![\\w]))(?=[A-Za-z_+=-]*\\d)(?=[0-9_+=-]*[A-Za-z])[A-Za-z0-9_+=-]{24,}(?![\\w/])", "<secret>")
	# a name given by its key ("player=Ana")
	t = _sub(t, "(?i)\\b((?:user|username|user_name|player|player_name|my_name|name_me|name_partner|nick|nickname|display_name|cam_name))([\"']?\\s*[:=]\\s*[\"']?)(?!//)[^\\s\"',;}\\]]+", "$1$2<name>")
	return t


## What the player is called, as far as the app knows it: the OBS names and the webcam plate, the OS user. The in-game name lives in the save,
## which this report never reads; a name that shows in the log is caught only if it is in this list or given as "player=<name>".
static func names_of(cfg: ConfigFile) -> Array:
	var out := []
	if cfg != null:
		for k in ["name_me", "name_partner", "cam_name"]:
			var v := str(cfg.get_value("obs", k, "")).strip_edges()
			if v != "":
				out.append(v)
	for env in ["USER", "USERNAME", "LOGNAME"]:
		var u := OS.get_environment(env).strip_edges()
		if u != "":
			out.append(u)
	return out


## The settings that matter, one "key = value" line each: the language, the UI size, and every number or switch of the [portal] and
## [personal] sections. A text is left out (a typed name, an address); so is any key that smells of one.
static func settings_lines(cfg: ConfigFile) -> PackedStringArray:
	var out := PackedStringArray()
	if cfg == null:
		return out
	for section in ["portal", "personal"]:
		if not cfg.has_section(section):
			continue
		var keys := Array(cfg.get_section_keys(section))
		keys.sort()
		for k in keys:
			var v: Variant = cfg.get_value(section, k)
			var key := str(k).to_lower()
			var textual: bool = v is String and not (section == "portal" and k in ["language", "ui_size"])
			if textual or not (v is bool or v is int or v is float or v is String):
				continue
			if SKIP_KEY.any(func(w): return key.contains(w)):
				continue
			out.append("%s.%s = %s" % [section, k, str(v)])
	return out


## The last `n` lines of the previous session's log (else this session's own), after the breadcrumb's events; "" when there is none
static func log_text(n := LOG_LINES) -> String:
	var file: String = CrashLog.previous_log
	if file == "" and FileAccess.file_exists("user://logs/godot.log"):
		file = "user://logs/godot.log"
	if file == "":
		return ""
	return CrashLog.tail(file, n)


## The whole report. `info`: {build: String (BuildInfo.line), platform, game_id, sha1, base_sha1, hack, lang, on_screen, summary,
## trail: Array, log: String}. on_screen: the app's own message that was up (problem_shot.gd).
static func build(info: Dictionary, cfg: ConfigFile, names: Array = []) -> String:
	var out := PackedStringArray()
	out.append("<!-- Tetherwalk public report: no saves, no ROM, no names, no addresses. Read it before you post it. -->")
	out.append("## Report")
	out.append("What happened:")
	out.append("")
	out.append("Steps to reproduce:")
	out.append("1. ")
	out.append("")
	out.append("What I expected:")
	out.append("")
	out.append("## Details")
	out.append("- %s" % str(info.get("build", "Build: unknown")))
	out.append("- Platform: %s" % str(info.get("platform", "unknown")))
	out.append("- Language: %s" % str(info.get("lang", "")))
	if str(info.get("on_screen", "")) != "":
		out.append("- On screen: %s" % str(info.on_screen))
	var game := str(info.get("game_id", ""))
	if game == "":
		out.append("- Game: none picked")
	else:
		out.append("- Game: %s (SHA-1 %s)" % [game, str(info.get("sha1", ""))])
		if str(info.get("hack", "")) != "":
			out.append("- Patch: %s (base SHA-1 %s)" % [info.hack, str(info.get("base_sha1", ""))])
	var settings := settings_lines(cfg)
	if not settings.is_empty():
		out.append("")
		out.append("## Settings")
		out.append("```")
		out.append("\n".join(settings))
		out.append("```")
	var tail := ""
	if str(info.get("summary", "")) != "":
		tail += str(info.summary) + "\n"
	var trail: Variant = info.get("trail", [])
	if trail is Array and not trail.is_empty():
		tail += "Last events (seconds since the app started):\n" + "\n".join(PackedStringArray(trail)) + "\n"
	var log := str(info.get("log", "")).strip_edges()
	tail += ("Last log lines:\n" + log) if log != "" else "No log of the previous session."
	out.append("")
	out.append("## Log (scrubbed)")
	out.append("```")
	var head := "\n".join(out)
	var clean := scrub(tail, names)
	var budget := MAX_CHARS - head.length() - 8
	if clean.length() > budget: # the newest lines are at the end: keep them, cut the oldest
		clean = "(older lines cut)\n" + clean.substr(clean.length() - budget + 18)
	return head + "\n" + clean + "\n```"


## The report for this device, from the live state. `bundle` (ReportBundle) knows the game picked and the platform.
static func current(bundle, cfg: ConfigFile, lang_code: String, on_screen := "") -> String:
	var rec: Dictionary = bundle.rom_record()
	var info := {
		"build": BuildInfo.line(), "platform": bundle.platform_name(), "lang": lang_code,
		"game_id": str(rec.get("id", "")) if str(rec.get("sha1", "")) != "" else "",
		"sha1": str(rec.get("sha1", "")), "base_sha1": str(rec.get("base_sha1", "")), "hack": str(rec.get("hack", "")) if rec.get("hack") != null else "",
		"on_screen": on_screen, "summary": CrashLog.summary(), "trail": CrashLog.previous.get("trail", []), "log": log_text(),
	}
	if info.game_id == "" and info.sha1 != "":
		info.game_id = "unknown"
	return build(info, cfg, names_of(cfg))
