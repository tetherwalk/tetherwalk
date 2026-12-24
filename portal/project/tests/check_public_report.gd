# SPDX-License-Identifier: GPL-3.0-or-later

# The public report (report_public.gd), headless, no ROM and no emulation. Prints "PR name=ok|FAIL detail" and "PR done failed=N".
#   scrub      a sample log holding every kind of private data: each one is gone, what a maintainer needs stays
#   settings   only numbers, switches, the language and the UI size; no typed text
#   build      the text carries the build, platform, game id and checksum, the template, the settings and the scrubbed log; it is bounded
#   no_saves   the source never reads the saves, ROM or checkpoints folders, and a report built beside real save bytes holds none of them
# Run: node --test portal/public-report.test.mjs (or godot --headless --path portal/project --script res://tests/check_public_report.gd)
extends SceneTree

const ReportPublic := preload("res://report_public.gd")
const ReportLink := preload("res://report_link.gd")
const ReportWeb := preload("res://report_web.gd")

var failed := 0

const NAME := "Marisol"
const PARTNER := "Bartolome"

const SAMPLE := """[portal] settings: send report
Loading /home/name.perez/Games/Pokemon Emerald (U).gba
ERROR: cannot open C:\\Users\\name Perez\\AppData\\Roaming\\Godot\\app_userdata\\Tetherwalk\\saves\\0123456789abcdef0123456789abcdef01234567.sav
at res://main.gd:1234 in _play
copy /storage/emulated/0/Download/emerald-backup.sav and /data/user/0/org.example.app/files/portal.cfg
user://saves/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.sav
relay connect to wss://relay.example.org:8443/ws?token=abc123 failed
connected 192.168.1.42:51234 -> 10.0.0.7
peer address 2001:db8:85a3::8a2e:370:7334 joined
created room JRNU for Marisol, partner Bartolome joined
{"room":"K7QZ","type":"hi","player":"Ana"}
Authorization: Bearer """ + "eyJ" + """hbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dBjftJeZ4CVPmB92K27uhbUJU1p1r_wW1gFWFOEjXk
anon_key=sb_publishable_AbCdEf123456GhIjKl789012
session id 3f2c1e9a-8d4b-4c11-9a77-0e5b6c7d8e9f
send me a mail at marisol@example.com
opaque 9aZ3kQ8vB2nM5xR7tY1uP4wL6c
rom sha1 aabbccddeeff00112233445566778899aabbccdd stays
time 12:34:56 frame 120 tick 7.5 build 1.2.3
"""

const PRIVATE := [
	"name.perez", "Marisol", "Perez", "Bartolome", "Pokemon Emerald", ".gba", "emerald-backup", "0123456789abcdef0123456789abcdef01234567",
	"192.168.1.42", "10.0.0.7", "51234", "2001:db8", "relay.example.org", "abc123", "JRNU", "K7QZ", "Ana", "eyJhbGci", "dBjftJeZ",
	"sb_publishable", "3f2c1e9a", "example.com", "9aZ3kQ8vB2nM5xR7tY1uP4wL6c", "AppData", "org.example.app", "Download",
]


func ok(name: String, cond: bool, detail := "") -> void:
	print("PR %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 400)])
	if not cond:
		failed += 1


func _initialize() -> void:
	scrub()
	settings()
	build()
	no_saves()
	form()
	await half_a_page()
	print("PR done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


# A page that answers 200 and then stalls in the middle of its endpoint file did not refuse anything: it timed out. Takes TIMEOUT_MS.
func half_a_page() -> void:
	var server := TCPServer.new()
	var port := 0
	for p in range(47310, 47330):
		if server.listen(p, "127.0.0.1") == OK:
			port = p
			break
	ok("web_timeout_server_listens", port != 0)
	var held: Array = [] # the connection, kept open
	var serve := func():
		if server.is_connection_available():
			var c := server.take_connection()
			c.put_data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 200\r\n\r\n{\"rest_url\":".to_utf8_buffer())
			held.append(c)
	process_frame.connect(serve)
	var r: Dictionary = await ReportWeb.post("http://127.0.0.1:%d" % port, {})
	process_frame.disconnect(serve)
	server.stop()
	ok("web_half_a_page_is_unreachable_not_refused", r.result == ReportWeb.UNREACHABLE, str(r))


func scrub() -> void:
	var out := ReportPublic.scrub(SAMPLE, [NAME, PARTNER])
	for p in PRIVATE:
		ok("scrub_removes_" + p.replace(" ", "_").replace(".", "_").left(24), not out.contains(p), "still holds %s in:\n%s" % [p, out])
	for kept in ["res://main.gd:1234", "user://saves/", "send report", "aabbccddeeff00112233445566778899aabbccdd", "12:34:56", "frame 120", "1.2.3", "relay connect to", "failed"]:
		ok("scrub_keeps_" + kept.replace(" ", "_").replace("/", "_").replace(":", "_").left(24), out.contains(kept), "lost %s in:\n%s" % [kept, out])
	for tag in ["<path>", "<file>", "<url>", "<ip>", "<room>", "<secret>", "<name>", "<email>", "<id>"]:
		ok("scrub_marks_" + tag.trim_prefix("<").trim_suffix(">"), out.contains(tag), out)
	var codes := ReportPublic.scrub("room ABCD234 gone, code WXYZ2345 full, dialing tls://play.example.net now")
	ok("scrub_long_codes_and_tls_hosts", codes == "room <room> gone, code <room> full, dialing <url> now", codes)
	var words := "room MEMBERS 2, code OVERFLOW, the room CHANGED2X"
	ok("scrub_leaves_long_words", ReportPublic.scrub("code OVERFLOW, join DISABLED") == "code OVERFLOW, join DISABLED", ReportPublic.scrub(words))
	var keyed := ReportPublic.scrub("load (local, room ABCD234~QWERTY23456789) and room *~HJKLMN23456789")
	ok("scrub_takes_a_join_secret", not keyed.contains("QWERTY23456789") and not keyed.contains("HJKLMN23456789"), keyed)
	ok("scrub_is_idempotent", ReportPublic.scrub(out, [NAME, PARTNER]) == out)
	ok("scrub_of_clean_text_is_unchanged", ReportPublic.scrub("[portal] settings: opened\nframe 3 ok") == "[portal] settings: opened\nframe 3 ok")
	ok("scrub_name_is_a_whole_word", ReportPublic.scrub("Marisolina Marisol", ["Marisol"]) == "Marisolina <name>")
	ok("scrub_short_name_is_ignored", ReportPublic.scrub("an ab cd", ["a"]) == "an ab cd")
	ok("scrub_name_with_regex_chars", ReportPublic.scrub("hi A.B(c) there", ["A.B(c)"]) == "hi <name> there")


func settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("portal", "language", "es")
	cfg.set_value("portal", "ui_size", "large")
	cfg.set_value("portal", "last_slot", 3)
	cfg.set_value("portal", "local_server", "192.168.1.5:9000")
	cfg.set_value("portal", "report_web_url", "https://bugs.example.org")
	cfg.set_value("portal", "relay_token", 12345)
	cfg.set_value("personal", "own_fast", true)
	cfg.set_value("personal", "zoom", 1.5)
	cfg.set_value("personal", "nickname_text", "Marisol")
	cfg.set_value("personal", "seed", {"a": 1})
	cfg.set_value("obs", "name_me", NAME)
	var lines := "\n".join(ReportPublic.settings_lines(cfg))
	for want in ["portal.language = es", "portal.ui_size = large", "portal.last_slot = 3", "personal.own_fast = true", "personal.zoom = 1.5"]:
		ok("settings_has_" + want.replace(" ", "_").replace(".", "_"), lines.contains(want), lines)
	for bad in ["192.168", "bugs.example", "12345", "Marisol", "seed", "obs"]:
		ok("settings_lacks_" + bad.replace(".", "_"), not lines.contains(bad), lines)
	ok("settings_of_nothing_is_empty", ReportPublic.settings_lines(null).is_empty() and ReportPublic.settings_lines(ConfigFile.new()).is_empty())
	ok("names_of_reads_the_obs_names", ReportPublic.names_of(cfg).has(NAME))


func info() -> Dictionary:
	return {
		"build": "Build: 123 (def5678)", "platform": "android", "lang": "es", "game_id": "BPEE", "sha1": "f3ae088181bf583e55daf962a92bb46f4f1da8f2",
		"hack": "", "base_sha1": "", "summary": "The app closed unexpectedly last time (2026-11-21T10:00:00, on the game screen).",
		"trail": ["1.000 menu", "2.500 play: /home/name.perez/x"], "log": SAMPLE,
	}


func build() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("portal", "language", "es")
	var text := ReportPublic.build(info(), cfg, [NAME, PARTNER])
	for want in ["Build: 123 (def5678)", "Platform: android", "Game: BPEE (SHA-1 f3ae088181bf583e55daf962a92bb46f4f1da8f2)", "What happened:", "Steps to reproduce:", "What I expected:",
			"portal.language = es", "## Log (scrubbed)", "res://main.gd:1234", "closed unexpectedly"]:
		ok("build_has_" + want.left(20).replace(" ", "_").replace(":", "").replace("(", "").replace("/", "_").replace(".", "_"), text.contains(want), text.left(600))
	for p in PRIVATE:
		ok("build_lacks_" + p.replace(" ", "_").replace(".", "_").left(24), not text.contains(p), "still holds %s" % p)
	ok("build_scrubs_the_trail", text.contains("2.500 play: <path>"), text)
	var hack := info()
	hack.hack = "radicalred"
	hack.base_sha1 = "1111111111111111111111111111111111111111"
	ok("build_names_a_patch_and_its_base", ReportPublic.build(hack, cfg).contains("Patch: radicalred (base SHA-1 1111111111111111111111111111111111111111)"))
	var none := info()
	none.game_id = ""
	none.log = ""
	var t2 := ReportPublic.build(none, cfg)
	ok("build_without_game_or_log", t2.contains("Game: none picked") and t2.contains("No log of the previous session."), t2)
	var huge := info()
	huge.log = "line of the log 12345\n".repeat(5000) + "THE NEWEST LINE"
	var t3 := ReportPublic.build(huge, cfg)
	ok("build_is_bounded", t3.length() <= ReportPublic.MAX_CHARS, str(t3.length()))
	ok("build_keeps_the_newest_line_and_the_template", t3.contains("THE NEWEST LINE") and t3.contains("What happened:") and t3.contains("older lines cut"))
	ok("build_is_one_closed_code_block_for_the_log", t3.ends_with("```") and t3.count("```") % 2 == 0)
	ok("report_form_link_is_a_github_form_in_the_one_repo_value", ReportLink.bug_url() == "https://github.com/%s/issues/new?template=bug_report.yml" % ReportLink.REPO)
	ok("report_form_link_without_the_key_is_the_github_form", ReportLink.bug_url(ConfigFile.new()) == ReportLink.bug_url())
	var cfg_web := ConfigFile.new()
	cfg_web.set_value("portal", "report_web_url", "https://bugs.example.org")
	ok("report_form_link_ignores_report_web_url", ReportLink.bug_url(cfg_web) == ReportLink.bug_url(), ReportLink.bug_url(cfg_web))
	var f := ReportWeb.fields("Emerald", "1.0", "android", "en", SAMPLE, [NAME, PARTNER])
	var shown := ReportWeb.preview_text(f)
	for p in PRIVATE:
		ok("web_post_lacks_" + p.replace(" ", "_").replace(".", "_").left(24), not str(f.steps).contains(p) and not shown.contains(p), "still holds %s" % p)
	ok("web_post_preview_is_what_is_sent", shown.contains(str(f.title)) and shown.contains(str(f.steps)) and shown.contains("<path>"), shown.left(400))
	var cfg_slash := ConfigFile.new()
	cfg_slash.set_value("portal", "report_web_url", "https://bugs.example.org/")
	ok("report_form_link_ignores_report_web_url_with_a_trailing_slash", ReportLink.bug_url(cfg_slash) == ReportLink.bug_url())


# The report reads no save, ROM or checkpoint: not in the source, and not in what it produces beside real bytes in the user folder
func no_saves() -> void:
	var src := FileAccess.get_file_as_string("res://report_public.gd")
	var code := PackedStringArray()
	for l in src.split("\n"):
		if not l.strip_edges().begins_with("#"):
			code.append(l)
	var body := "\n".join(code)
	for bad in ["saves_dir", "checkpoints_path", "get_file_as_bytes", "RomLibrary", "ReportBundle.gather", "SAV_RE", "slots.json", "DirAccess"]:
		ok("no_saves_source_lacks_" + bad, not body.contains(bad), bad)
	DirAccess.make_dir_recursive_absolute("user://saves")
	var marker := "SAVE-BYTES-MARKER-" + "Q".repeat(32)
	var f := FileAccess.open("user://saves/0123456789abcdef0123456789abcdef01234567.sav", FileAccess.WRITE)
	f.store_string(marker)
	f.close()
	var text := ReportPublic.build(info(), ConfigFile.new(), [])
	ok("no_saves_text_holds_no_save_bytes", not text.contains(marker) and not text.contains("SAVE-BYTES"))
	DirAccess.remove_absolute("user://saves/0123456789abcdef0123456789abcdef01234567.sav")
	DirAccess.remove_absolute("user://saves")


# The bug form opens with what the app already knows: five fields by their ids, and nothing else
func form() -> void:
	var base := "https://github.com/%s/issues/new?template=bug_report.yml" % ReportLink.REPO
	var release := {"build": 123, "hash": "abc1234", "dev": false}
	var v: Dictionary = ReportLink.bug_values("Windows", "10.0.22631", "", release, "BPES")
	ok("form_values_of_a_windows_pc", v == {"version": "123 (abc1234)", "system": "Windows 11", "device": "Windows PC",
		"game": "Pokémon Emerald", "language": "Spanish"}, str(v))
	var a: Dictionary = ReportLink.bug_values("Android", "34", "14", release, "rr41")
	ok("form_values_of_android_leave_the_device_out", a == {"version": "123 (abc1234)", "system": "Android 14",
		"game": "Radical Red 4.1", "language": "English"}, str(a))
	var l: Dictionary = ReportLink.bug_values("Linux", "6.8.0", "", {"build": 0, "hash": "", "dev": true}, "BPGI")
	ok("form_values_of_a_linux_pc_from_source", l == {"version": "dev", "system": "Linux", "device": "Linux PC",
		"game": "Pokémon LeafGreen", "language": "Italian"}, str(l))
	ok("form_windows_10", ReportLink.bug_values("Windows", "10.0.19045", "", release, "").get("system") == "Windows 10")
	for odd in [["Windows", "6.1.7601", ""], ["Windows", "", ""], ["Android", "34", ""], ["Android", "34", "no such thing"], ["macOS", "14.0", ""]]:
		var o: Dictionary = ReportLink.bug_values(odd[0], odd[1], odd[2], release, "")
		ok("form_unknown_system_left_out_%s_%s_%s" % odd, not o.has("system"), str(o))
	for id in ["", "unknown", "BPEJ", "XXXE"]:
		var u: Dictionary = ReportLink.bug_values("Linux", "", "", release, id)
		ok("form_unknown_game_or_language_left_out_" + id, not u.has("language") if id == "BPEJ" else not u.has("game") and not u.has("language"), str(u))
	ok("form_link_carries_the_values_as_field_ids", ReportLink.bug_url(null, v) == base + "&version=123%20%28abc1234%29&device=Windows%20PC&system=Windows%2011&game=Pok%C3%A9mon%20Emerald&language=Spanish",
		ReportLink.bug_url(null, v))
	var more := v.duplicate()
	for k in ["steps", "more", "public_report", "mode", "name", "sha1"]:
		more[k] = "PRIVATE"
	ok("form_link_takes_no_other_field", ReportLink.bug_url(null, more) == ReportLink.bug_url(null, v), ReportLink.bug_url(null, more))
	var bad := {"device": "Other (say which in the steps)", "game": "PRIVATE.gba", "language": "PRIVATE", "system": "", "version": ""}
	ok("form_link_takes_no_value_that_is_not_an_option", ReportLink.bug_url(null, bad) == base, ReportLink.bug_url(null, bad))
	var opened := []
	ReportLink.shell_open = func(u: String) -> int:
		opened.append(u)
		return OK
	ReportLink.open_bug(null, v)
	ReportLink.shell_open = Callable()
	ok("form_open_passes_the_values_on", opened == [ReportLink.bug_url(null, v)], str(opened))
