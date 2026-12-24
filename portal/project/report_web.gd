# SPDX-License-Identifier: GPL-3.0-or-later

## "Send the report" can also post the report to the bugs-and-ideas web page (web/). Off by default: the [portal] key
## `report_web_url` (the page's address, e.g. https://bugs.example.org) is empty, and an empty key keeps the button exactly as it was.
## 
## How it finds the database: the page serves /report-endpoint.json ({"rest_url", "anon_key"}: the public REST address and the public
## anonymous key, the same two values the page's own script carries). The report is one row of the page's bug form: title, game,
## mod version, steps (no link: a bundle zip never leaves the phone this way). The database enforces its own limits, among them the
## hourly caps per browser token and for everybody together; this code only tells the player what happened.
## 
## The bugs page is PUBLIC, so the crash text goes through the same scrubbing as the public report (ReportPublic.scrub: paths,
## names, addresses, secrets) before it is built into the row, and the portal shows the exact row (preview_text) and posts only after a confirm.
extends RefCounted

const ReportPublic := preload("res://report_public.gd")

const SECTION := "portal"
const KEY := "report_web_url"
const TIMEOUT_MS := 8000
const MAX_BODY := 65536

const SENT := "sent"
const RATE_LIMITED := "rate_limited"
const UNREACHABLE := "unreachable"
const REFUSED := "refused"

static var tree_override: SceneTree = null # tests


static func url(cfg: ConfigFile) -> String:
	return str(cfg.get_value(SECTION, KEY, "")).strip_edges().rstrip("/")


## The form's fields (the same limits as web/src/lib/validate.js: title 3-120, game 1-80, version 1-40, steps 3-12000)
static func fields(game: String, version: String, platform: String, lang: String, crash_text: String, names: Array = []) -> Dictionary:
	crash_text = ReportPublic.scrub(crash_text, names)
	var steps := "Sent from the portal's \"Send the report\" button.\nPlatform: %s. Language: %s. Version: %s.\n\n" % [platform, lang, version]
	var room := 12000 - steps.length()
	var crash := crash_text.strip_edges()
	if crash.length() > room:
		crash = crash.substr(crash.length() - room) # the end of the crash text is the newest
	steps += crash if crash != "" else "No crash report was kept."
	return {
		"title": ("Report from the portal: %s" % game).left(120) if game.strip_edges() != "" else "Report from the portal",
		"game": game.left(80) if game.strip_edges() != "" else "Unknown",
		"mod_version": version.left(40) if version.strip_edges() != "" else "unknown",
		"steps": steps.left(12000),
	}


## The exact text that will be sent (what the player reads before confirming): the title, the game, the version and the steps, as the row holds them
static func preview_text(f: Dictionary) -> String:
	return "%s\n%s %s\n\n%s" % [str(f.get("title", "")), str(f.get("game", "")), str(f.get("mod_version", "")), str(f.get("steps", ""))]


## Posts the fields. Returns {"result": SENT | RATE_LIMITED | UNREACHABLE | REFUSED, "detail": String}. Awaits frames, so call it with `await`.
static func post(base_url: String, f: Dictionary) -> Dictionary:
	var ep := await _request(base_url + "/report-endpoint.json", "GET", [], "")
	if ep.result != SENT:
		return ep
	var parsed: Variant = JSON.parse_string(ep.body)
	if not (parsed is Dictionary) or str(parsed.get("rest_url", "")) == "" or str(parsed.get("anon_key", "")) == "":
		return {"result": REFUSED, "detail": "the page has no report endpoint"}
	var row := f.duplicate()
	row["post_token"] = Crypto.new().generate_random_bytes(16).hex_encode() # a fresh anonymous token: the database requires one, never stores it
	var r := await _request(str(parsed.rest_url).rstrip("/") + "/bug_reports", "POST", [
		"apikey: " + str(parsed.anon_key), "Authorization: Bearer " + str(parsed.anon_key),
		"Content-Type: application/json", "Prefer: return=minimal"], JSON.stringify(row))
	return r


# One HTTP request: {"result": SENT (any 2xx) | RATE_LIMITED | UNREACHABLE | REFUSED, "code": int, "body": String, "detail": String}
static func _request(full_url: String, method: String, headers: Array, body: String) -> Dictionary:
	var m := RegEx.create_from_string("^(https?)://([^/:]+)(?::(\\d+))?(/.*)?$").search(full_url)
	if m == null:
		return {"result": REFUSED, "code": 0, "body": "", "detail": "bad address"}
	var tls := m.get_string(1) == "https"
	var port := int(m.get_string(3)) if m.get_string(3) != "" else (443 if tls else 80)
	var path := m.get_string(4) if m.get_string(4) != "" else "/"
	var loop: SceneTree = tree_override if tree_override != null else Engine.get_main_loop() as SceneTree
	var http := HTTPClient.new()
	var t0 := Time.get_ticks_msec()
	if http.connect_to_host(m.get_string(2), port, TLSOptions.client() if tls else null) != OK:
		return {"result": UNREACHABLE, "code": 0, "body": "", "detail": "cannot connect"}
	while http.get_status() in [HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_RESOLVING]:
		http.poll()
		if Time.get_ticks_msec() - t0 > TIMEOUT_MS:
			return {"result": UNREACHABLE, "code": 0, "body": "", "detail": "timeout"}
		await loop.process_frame
	if http.get_status() != HTTPClient.STATUS_CONNECTED:
		return {"result": UNREACHABLE, "code": 0, "body": "", "detail": "not connected"}
	if http.request(HTTPClient.METHOD_POST if method == "POST" else HTTPClient.METHOD_GET, path, PackedStringArray(headers), body) != OK:
		return {"result": UNREACHABLE, "code": 0, "body": "", "detail": "request failed"}
	while http.get_status() == HTTPClient.STATUS_REQUESTING:
		http.poll()
		if Time.get_ticks_msec() - t0 > TIMEOUT_MS:
			return {"result": UNREACHABLE, "code": 0, "body": "", "detail": "timeout"}
		await loop.process_frame
	if not http.has_response():
		return {"result": UNREACHABLE, "code": 0, "body": "", "detail": "no answer"}
	var code := http.get_response_code()
	var out := PackedByteArray()
	var late := false
	while http.get_status() == HTTPClient.STATUS_BODY and out.size() < MAX_BODY:
		http.poll()
		out.append_array(http.read_response_body_chunk())
		if Time.get_ticks_msec() - t0 > TIMEOUT_MS:
			late = true
			break
		await loop.process_frame
	if late and method == "GET" and code >= 200 and code < 300: # half a page is no answer; a POST's 2xx already means the row is in
		return {"result": UNREACHABLE, "code": code, "body": "", "detail": "timeout"}
	var text := out.get_string_from_utf8()
	var result := SENT if code >= 200 and code < 300 else (RATE_LIMITED if code == 429 or text.contains("RL429") else REFUSED)
	return {"result": result, "code": code, "body": text, "detail": "HTTP %d" % code}
