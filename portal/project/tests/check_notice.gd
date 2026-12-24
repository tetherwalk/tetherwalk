# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Portal := preload("res://portal.gd")
const NoticeFilter := preload("res://notice_filter.gd")
const OverlayNotice := preload("res://overlay_notice.gd")
const Lang := preload("res://lang.gd")
const Friends := preload("res://friends.gd")
const GameFlow := preload("res://screens/game_flow.gd")
const SlotStore := preload("res://slot_store.gd")

var failed := 0
var checks := 0
var root_dir := ""


func ok(name: String, cond: bool, detail := "") -> void:
	checks += 1
	print("NF %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func friendly() -> String:
	return Lang.t("Something went wrong. If it acts oddly, close the app and open it again.")


# What the bubble would be given for one console line: the text of a notice line after the bubble's own cleaning, or the one friendly
# sentence for a failure line; "" for every other kind of line. This is the path main.gd's _on_core_line takes.
func bubble_text(raw: String) -> String:
	var r := Portal.route_line(raw)
	match str(r.kind):
		"notice":
			return NoticeFilter.clean(str(r.text))
		"error":
			NoticeFilter.reset_error_clock()
			return NoticeFilter.friendly_error(0)
	return ""


func safe(raw: String) -> bool:
	var b := bubble_text(raw)
	return b == "" or b == friendly()


func _initialize() -> void:
	root_dir = ProjectSettings.globalize_path("res://").path_join("../..").simplify_path()
	Portal.part_reset()
	Portal.rnd_log_reset()
	NoticeFilter.forget_rooms()
	leak()
	corpus()
	real()
	caps()
	room()
	sink()
	names()
	error()
	print("NF done (%d checks, %d failed)" % [checks, failed])
	quit(1 if failed > 0 else 0)


# ---- the leak ----------------------------------------------------------------------------------------------------------------

# A status line of the shape the client sends with the OBS extras on: settings, saves, and the icons as hex rows (ob.ic)
func big_status() -> String:
	var ic := []
	for k in 40:
		ic.append(["i%d" % k, 6, "0000f0fff0f6f0f6f0fff0f6f0f6f0f6".repeat(8) + "%02x" % k])
	var st := {
		"v": 1, "room": "JRNU", "host": true, "connected": true, "in_room": true, "partner": false, "paused": false, "reconnecting": false,
		"waiting": false, "settings": {"guest": false, "shared": {"money_loss": 50, "money_mult": 100, "nickname": false}, "reqs": [], "mine": []},
		"saves": {"auto": [], "can_solo": true, "slots": [false, false, false]},
		"x": {"ob": {"me": {"f": false}, "ic": ic, "as": {"f": false}}, "ff": false},
	}
	return "@@coop-status " + JSON.stringify(st)


# lua/lib/logline.lua lines(): numbered pieces of at most 3000 bytes
func pieces(text: String, seq: int) -> Array:
	var bytes := text.to_utf8_buffer()
	var out := []
	var slices := []
	var from := 0
	while from < bytes.size():
		var to := mini(bytes.size(), from + 3000)
		while to < bytes.size() and (bytes[to] & 0xC0) == 0x80:
			to -= 1
		slices.append(bytes.slice(from, to).get_string_from_utf8())
		from = to
	for i in slices.size():
		out.append("%s%d %d/%d %s" % [Portal.PART_PREFIX, seq, i + 1, slices.size(), slices[i]])
	return out


func leak() -> void:
	var line := big_status()
	ok("leak_line_is_longer_than_the_core_limit", line.length() > 4095, str(line.length()))
	# what the core did before the fix: the line cut at 4095 bytes, no longer JSON
	var cut := line.substr(0, 4095)
	var r := Portal.route_line(cut)
	ok("leak_cut_status_is_not_a_notice", str(r.kind) == "log" and bubble_text(cut) == "", str(r))
	ok("leak_cut_status_never_reaches_the_bubble", NoticeFilter.clean(cut) == "")
	# a CR, a BOM, spaces before it
	var small := '@@coop-status {"v":1,"room":"AB12","in_room":true}'
	for variant in [small + "\r", small + "\r\n", "\ufeff" + small, "  " + small + " \n", "\ufeff\r\n" + small + "\r"]:
		var rr := Portal.route_line(variant)
		ok("leak_status_variant_is_status_" + str(variant).c_escape().substr(0, 12), str(rr.kind) == "status" and rr.status.get("room") == "AB12", str(rr))
	# the whole line as pieces, in order, with a CR after each, in reverse order, a stale piece first, a duplicate
	var ps := pieces(line, 7)
	ok("leak_line_needs_several_pieces", ps.size() >= 2, str(ps.size()))
	var expect: Dictionary = JSON.parse_string(line.substr(14))
	var kinds := []
	var got := {}
	for p: String in ps:
		var pr := Portal.route_line(p + "\r\n")
		kinds.append(str(pr.kind))
		if pr.kind == "status":
			got = pr.status
	ok("leak_pieces_give_the_status", kinds.slice(0, -1).all(func(k): return k == "chunk") and kinds[-1] == "status" and got == expect, str(kinds))
	Portal.part_reset()
	var rev := ps.duplicate()
	rev.reverse()
	rev.insert(0, pieces("@@coop-status " + "x".repeat(8000), 6)[0]) # a piece of an older line that never completed
	rev.append(ps[0])
	got = {}
	var shown := ""
	for p: String in rev:
		var pr := Portal.route_line(p)
		shown += bubble_text(p)
		if pr.kind == "status" and got.is_empty():
			got = pr.status
	ok("leak_pieces_in_any_order", got == expect and shown == "", str(got.size()))
	# a UTF-8 text on a boundary
	var utf := '@@coop-status {"v":1,"room":"AB12","in_room":true,"hint":{"who":"%s"}}' % "é".repeat(3000)
	Portal.part_reset()
	var last := {}
	for p: String in pieces(utf, 9):
		last = Portal.route_line(p)
	ok("leak_utf8_pieces", str(last.kind) == "status" and str(last.status.hint.who) == "é".repeat(3000), str(last.kind))
	# pieces that are refused
	Portal.part_reset()
	ok("leak_bad_pieces_are_log_only", ["@@coop-part", "@@coop-part x", "@@coop-part 1 0/3 a", "@@coop-part 1 4/3 a", "@@coop-part 1 1/999 a", "@@coop-part a 1/2 b", "@@coop-part 1 1/2"].all(func(l): return bubble_text(l) == "" and str(Portal.route_line(l).kind) in ["chunk", "log"]))
	Portal.part_reset()
	# a line that is long but not status or a known prefix: log only, never the bubble
	ok("leak_long_unknown_line", bubble_text("@@coop-whatever " + "ab".repeat(4000)) == "" and bubble_text("x".repeat(5000)) == "")


# ---- the corpus --------------------------------------------------------------------------------------------------------------

func read_file(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_as_text() if f != null else ""


func files_under(dir: String, ext: String, out: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(ext):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		if d != "node_modules" and not d.begins_with("."):
			files_under(dir.path_join(d), ext, out)


func prefixes() -> Array:
	var seen := {}
	var rx := RegEx.new()
	rx.compile("@@[a-z][a-z0-9-]*")
	var files := []
	files_under(root_dir.path_join("lua"), ".lua", files)
	files_under(root_dir.path_join("portal").path_join("project"), ".gd", files)
	for path: String in files:
		if path.contains("/test/") or path.contains("/check_"):
			continue
		for m in rx.search_all(read_file(path)):
			seen[m.get_string()] = true
	return seen.keys()


func debug_texts() -> Array:
	var out := []
	var rx := RegEx.new()
	rx.compile('(?:dbg|log)\\(\\s*(?:string\\.format\\(\\s*)?"((?:[^"\\\\]|\\\\.)*)"')
	var files := []
	files_under(root_dir.path_join("lua").path_join("lib"), ".lua", files)
	for path: String in files:
		for m in rx.search_all(read_file(path)):
			out.append(m.get_string(1).replace('\\"', '"'))
	return out


func corpus() -> void:
	var ps := prefixes()
	ok("corpus_prefixes_found", ps.has("@@coop-status") and ps.has("@@coop-event") and ps.has("@@coop-debug") and ps.has("@@coop-perf") and ps.has("@@coop-notice") and ps.has("@@coop-part"), str(ps))
	var hex := "0000f0fff0f6f0f6f0fff0f6f0f6f0f6".repeat(8)
	var payloads := [
		'{"connected":true,"room":"JRNU","settings":{"nickname":false,"per_player":3}}', "{bad", "[]", "{}", 'null',
		'[["i",6,"%s"],["A",6,"%s"]]' % [hex, hex], hex, hex.repeat(40), "ab".repeat(3000), '{"code":"no_room","room":"JRNU"}',
		"Room JRNU: waiting", "a".repeat(5000),
	]
	var bad := []
	for p: String in ps:
		for pay: String in payloads:
			for glue in [" ", "", "  "]:
				var line: String = p + glue + pay
				for dress in [line, line + "\r", "\ufeff" + line, line + "\r\n", "\r" + line]:
					var r := Portal.route_line(dress)
					if str(r.kind) == "notice":
						# the notice channel itself: the sink must still refuse what is no sentence
						if NoticeFilter.clean(str(r.text)) != "" and pay != "Room JRNU: waiting" and pay != "null":
							bad.append(dress.substr(0, 60))
					elif not safe(dress):
						bad.append(dress.substr(0, 60))
	ok("corpus_every_prefix_with_every_payload", bad.is_empty(), str(bad.slice(0, 4)))
	Portal.part_reset()
	# the sink alone, with no channel to help: structurally leaky text is refused whatever way it arrives
	var leaky := [
		'{"connected":true,"room":"JRNU"}', '["i",6,"0000f0fff0"]', '[["i",6,"%s"]]' % hex, hex, "@@coop-status {}", "@@coop-debug hello", "@@coop-event {}", "@@x y",
		"__EVAL__ 12 coop.status()", "__EVAL__", "lua/lib/coop.lua:1234: attempt to index a nil value (field 'x')",
		"stack traceback:\n\t[C]: in function 'error'\n\tlua/lib/coop.lua:12: in function <lua/lib/coop.lua:10>", "[mgba] Jumped to invalid address",
		"input:1: unexpected symbol near 'x'", "[string \"coop.client:foo()\"]:1: attempt to call a nil value", "attempt to compare number with nil",
		"SCRIPT ERROR: Parse Error: Identifier not declared in the current scope.\n          at: GDScript::reload (res://main.gd:12)",
		"ERROR: Condition \"p_elem->self() != this\" is true. Returning: false\n   at: erase (core/templates/list.h:216)", "res://portal.gd", "user://portal.cfg",
		"coop_status", "in_room", "money_loss", "a".repeat(41), hex.substr(0, 48), "\u0001\u0002", "Room: \"JRNU\": x", "C:\\Users\\x\\AppData", "a|b", "x^y", "~tilde", "`tick`",
		"a".repeat(5000), "ab cd ".repeat(1000),
	]
	var leaked := leaky.filter(func(t): return NoticeFilter.clean(t) != "")
	ok("corpus_sink_refuses_structural_leaks", leaked.is_empty(), str(leaked.map(func(t): return str(t).substr(0, 40))))
	# the notice channel carrying such text: nothing reaches the bubble
	var through := leaky.filter(func(t): return bubble_text(NoticeFilter.NOTICE_PREFIX + t) != "")
	ok("corpus_notice_channel_with_leaks", through.is_empty(), str(through.map(func(t): return str(t).substr(0, 40))))
	# plain lines in the console (the shape of the original bug): log only, or the one friendly sentence for a failure
	var plain := leaky.filter(func(t): return not safe(t))
	ok("corpus_plain_lines", plain.is_empty(), str(plain.map(func(t): return str(t).substr(0, 40))))
	# every debug text of lua/lib: as a debug line it is printed, never shown; as a stray plain line it is log only
	var dbg := debug_texts()
	ok("corpus_debug_texts_found", dbg.size() > 70, str(dbg.size()))
	var shown := []
	for t: String in dbg:
		var d := Portal.route_line("@@coop-debug " + t)
		if str(d.kind) != "debug" or bubble_text("@@coop-debug " + t) != "" or not safe(t) or bubble_text(t + "\r") != "":
			shown.append(t.substr(0, 50))
	ok("corpus_debug_texts_never_shown", shown.is_empty(), str(shown.slice(0, 4)))
	# the lines of the harness and the console: an eval echo, the status helper's prose
	ok("corpus_eval_and_console_lines", safe("__EVAL__ 3 return 1") and safe("=OK 1") and safe("No room: not connected") and safe("Free EWRAM OCCUPIED at 0x02020000 (value 0x01)"))


# ---- the real notices --------------------------------------------------------------------------------------------------------

# the text of a table entry as the client prints it: %s a name, %d a number, %% a percent sign
func filled(t: String) -> String:
	return t.replace("%%", "\u0001").replace("%s", "Red").replace("%d", "3").replace("\u0001", "%")


func lua_texts(lang: String) -> Dictionary:
	var out := {}
	var src := read_file(root_dir.path_join("lua/data/text/%s.lua" % lang))
	var rx := RegEx.new()
	rx.compile('(?m)^\\s*\\["([^"]+)"\\]\\s*=\\s*"((?:[^"\\\\]|\\\\.)*)",?\\s*$')
	for m in rx.search_all(src):
		out[m.get_string(1)] = m.get_string(2).replace("\\n", "\n").replace('\\"', '"').replace("\\\\", "\\")
	return out


# the notice keys of the Lua side: the keys the client passes to notify (a notify call, a say(...) or strings.get(...) of one key)
func notice_keys() -> Array:
	var keys := {}
	var files := []
	files_under(root_dir.path_join("lua").path_join("lib"), ".lua", files)
	var rx := RegEx.new()
	rx.compile('"((?:note|npc|story|signal|gift|lock|trade|duel|pick)\\.[a-z0-9_.]+)"')
	for path: String in files:
		for m in rx.search_all(read_file(path)):
			keys[m.get_string(1)] = true
	return keys.keys()


func portal_notice_texts() -> Array:
	var out := []
	var rx := RegEx.new()
	rx.compile('Lang\\.t\\("((?:[^"\\\\]|\\\\.)*)"\\)')
	# main.gd and every screen controller (screens/*.gd): the portal's notices are raised from both
	var sources := [root_dir.path_join("portal/project/main.gd")]
	var screens_dir := root_dir.path_join("portal/project/screens")
	for f in DirAccess.get_files_at(screens_dir):
		if f.ends_with(".gd"):
			sources.append(screens_dir.path_join(f))
	for path in sources:
		for line in read_file(path).split("\n"):
			if line.contains("_notice(") and not line.begins_with("func "):
				for m in rx.search_all(line):
					out.append(m.get_string(1).c_unescape()) # a quote inside the text is written \" in the source
	for fname in ["extras_events.gd"]:
		for m in rx.search_all(read_file(root_dir.path_join("portal/project").path_join(fname))):
			out.append(m.get_string(1))
	var nsrc := read_file(root_dir.path_join("portal/project/notices.gd"))
	for fn in ["refused_text", "not_possible", "achievement_text"]:
		var i := nsrc.find("static func %s(" % fn)
		var j := nsrc.find("\nstatic func ", i + 10)
		for m in rx.search_all(nsrc.substr(i, j - i if j > 0 else nsrc.length() - i)):
			out.append(m.get_string(1))
	for line in nsrc.split("\n"):
		if line.contains('{"note":'):
			for m in rx.search_all(line):
				out.append(m.get_string(1))
	return out


func real() -> void:
	NoticeFilter.forget_rooms()
	var bad := []
	var n := 0
	var keys := notice_keys()
	ok("real_notice_keys_found", keys.size() > 60, str(keys.size()))
	for lang in ["en", "es", "fr", "de", "it"]: # the in-game tables follow the ROM's language
		var t := lua_texts(lang)
		ok("real_%s_table_read" % lang, t.size() > 150, str(t.size()))
		for k: String in keys:
			if not t.has(k):
				continue # a key a language leaves to the English table
			n += 1
			var text := filled(t[k])
			var shown := bubble_text(NoticeFilter.NOTICE_PREFIX + text)
			if shown == "" or (text.length() <= NoticeFilter.MAX_CHARS and shown != text.strip_edges()):
				bad.append("%s %s" % [lang, k])
	ok("real_lua_notices_reach_the_bubble (%d)" % n, bad.is_empty(), str(bad.slice(0, 6)))
	# the portal's own notices, in each language
	var texts := portal_notice_texts()
	ok("real_portal_notices_found", texts.size() >= 12, str(texts.size()))
	var pb := []
	for lang in Lang.CODES:
		var j: Variant = JSON.parse_string(read_file(root_dir.path_join("portal/project/lang/%s.json" % lang)))
		for key: String in texts:
			var tr: String = str(j.get(key, key)) if j is Dictionary else key
			var text := filled(tr)
			var shown := NoticeFilter.clean(text)
			if shown == "" or (text.length() <= NoticeFilter.MAX_CHARS and shown != text.strip_edges()):
				pb.append("%s %s" % [lang, key.substr(0, 40)])
	ok("real_portal_notices_reach_the_bubble (%d)" % texts.size(), pb.is_empty(), str(pb.slice(0, 6)))
	# a name of the player's inside a notice never costs the sentence
	var sentence := "The border \"%s\" cannot be shown."
	var names := ["my_frame", "neon [v2] {x}", "a\\b|c", "n".repeat(90), "marco\":"]
	var lost := names.filter(func(n): return NoticeFilter.clean(sentence % NoticeFilter.name_for(n)) == "")
	ok("a_players_name_in_a_notice", lost.is_empty() and NoticeFilter.name_for("my_frame") == "my frame" and NoticeFilter.clean(sentence % "my_frame") == "", str(lost))
	ok("real_a_notice_line", bubble_text("@@coop-notice Your partner joined.") == "Your partner joined." and bubble_text("@@coop-notice Your partner joined.\r\n") == "Your partner joined.")


# ---- caps and the room code --------------------------------------------------------------------------------------------------

func caps() -> void:
	var long_text := "Your partner is slow. ".repeat(100)
	var c := NoticeFilter.clean(long_text)
	ok("cap_length", c.length() > 0 and c.length() <= NoticeFilter.MAX_CHARS and c.ends_with("..."), str(c.length()))
	ok("cap_length_through_the_channel", bubble_text(NoticeFilter.NOTICE_PREFIX + long_text).length() <= NoticeFilter.MAX_CHARS)
	var many := "\n".join(PackedStringArray(["one", "two", "three", "four", "five", "six", "seven"]))
	var m := NoticeFilter.clean(many)
	ok("cap_lines", m.count("\n") + 1 <= NoticeFilter.MAX_LINES and m.begins_with("one\ntwo"), m)
	ok("cap_is_idempotent", NoticeFilter.clean(c) == c and NoticeFilter.clean(m) == m)
	ok("cap_no_room_for_a_wall_of_words", NoticeFilter.clean("word ".repeat(2000)) == "") # over 4000 characters is a dump, not a notice
	ok("cap_blank_is_nothing", NoticeFilter.clean("") == "" and NoticeFilter.clean(" \r\n\t ") == "")
	ok("cap_crlf_is_one_line_break", NoticeFilter.clean("Two\r\nlines") == "Two\nlines")


func room() -> void:
	NoticeFilter.forget_rooms()
	NoticeFilter.remember_room("JRNU")
	var cases := {
		"Room JRNU. Share this code with your partner.": "Room ****. Share this code with your partner.",
		"room jrnu is ready": "room **** is ready",
		"Sala JRNU: tu compañero ya está aquí.": "Sala ****: tu compañero ya está aquí.",
		"JRNU": "****",
		"JRNUS is not it": "JRNUS is not it",
	}
	var bad := []
	for k: String in cases:
		var got := bubble_text(NoticeFilter.NOTICE_PREFIX + k)
		if got != cases[k]:
			bad.append("%s -> %s" % [k, got])
	ok("room_code_is_masked_in_notices", bad.is_empty(), str(bad))
	var n := OverlayNotice.new()
	n.text = "Room JRNU, partner here"
	ok("room_code_is_masked_by_the_bubble_itself", n.text == "Room ****, partner here", n.text)
	n.free()
	# a room code learnt from a status line and from a join
	NoticeFilter.forget_rooms()
	NoticeFilter.remember_room("ab12")
	ok("room_code_learnt_in_any_case", NoticeFilter.clean("Room AB12 ready") == "Room **** ready")
	NoticeFilter.remember_room("") # no room: nothing is masked, nothing breaks
	NoticeFilter.remember_room("a")
	ok("room_too_short_to_mask_is_ignored", NoticeFilter.room_codes.size() == 1)
	NoticeFilter.forget_rooms()


func sink() -> void:
	var n := OverlayNotice.new()
	n.text = '@@coop-status {"connected":true}'
	ok("sink_refuses_a_raw_line", n.text == "", n.text)
	n.text = '["i",6,"0000f0fff0"]'
	ok("sink_refuses_hex_rows", n.text == "")
	n.text = "Something real."
	ok("sink_takes_a_sentence", n.text == "Something real.")
	n.text = "lua/lib/coop.lua:12: attempt to index a nil value"
	ok("sink_refuses_a_lua_error", n.text == "")
	n.text = "x".repeat(60)
	ok("sink_refuses_a_blob", n.text == "")
	n.free()


class FakePanels extends RefCounted:
	var said: Array = []
	func _game_notice(text: String) -> void:
		said.append(text)


class FakeRoms extends RefCounted:
	func _save_cfg() -> void:
		pass


class FakeShell extends RefCounted:
	var playing_local := false
	var server_text := "relay.test:4000"
	var friends := Friends.new()
	var core: Variant = null
	var panels_ctl := FakePanels.new()
	var roms_ctl := FakeRoms.new()


# "Waiting for <name>" after Play again (screens/game_flow.gd), for any name the name rules allow
func names() -> void:
	var lost := []
	for n: String in ["Ash_99", "___", "Marta.soler", "Ann.gd", "Coop-Kid", "Traceback", "x:1:", "Ana"]:
		var shell := FakeShell.new()
		shell.friends.remember(shell.server_text, "ROOM", "now")
		shell.friends.rename(0, n)
		shell.friends.meeting = {"server": shell.server_text, "room": "ROOM"}
		GameFlow.new(shell)._on_pair(Portal.PAIR_PREFIX + JSON.stringify({"code": "pair_seat", "room": "ROOM", "seat": 1, "vk": "", "peer": false}))
		var said: Array = shell.panels_ctl.said
		var shown := NoticeFilter.clean(str(said[0])) if said.size() == 1 else ""
		var want := n.replace("_", " ").strip_edges()
		if SlotStore.name_problem(n) != "" or not shown.replace("\u2060", "").begins_with("Waiting for %s. " % (want if want != "" else "your partner")):
			lost.append("%s -> %s" % [n, shown])
	ok("a_partners_name_never_costs_the_waiting_notice", lost.is_empty(), str(lost))


func error() -> void:
	NoticeFilter.reset_error_clock()
	var first := NoticeFilter.friendly_error(1000)
	ok("error_is_one_friendly_sentence", first == friendly() and first.length() < 80 and first != "", first)
	ok("error_is_rate_limited", NoticeFilter.friendly_error(2000) == "" and NoticeFilter.friendly_error(60000) == "")
	ok("error_comes_back_after_a_minute", NoticeFilter.friendly_error(61001) == friendly())
	var lines := [
		"lua/lib/coop.lua:12: attempt to index a nil value (field 'x')", "stack traceback:\n\t[C]: in ?", "[mgba] Jumped to invalid address 0x0",
		"[string \"x\"]:1: boom", "input:3: unexpected symbol",
	]
	var wrong := lines.filter(func(l): return str(Portal.route_line(l).kind) != "error" or bubble_text(l) != friendly())
	ok("error_lines_become_the_friendly_sentence", wrong.is_empty(), str(wrong))
	NoticeFilter.reset_error_clock()
