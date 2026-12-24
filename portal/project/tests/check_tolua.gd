# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Portal := preload("res://portal.gd")

var failed := 0
var checks := 0


func ok(name: String, cond: bool, detail := "") -> void:
	checks += 1
	print("TL %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func corpus() -> Array:
	return [
		"", "a", "Hello world", "two  spaces and a tab\there", "Punctuation: , . ; : ! ? ' ( ) + / - % & * = < > @ # $ ^ ~ | { } [ ]",
		'say "hi" and \'bye\'', "back\\slash and a trailing backslash\\", "\\\"", "\\\\\"", "D:\\games\\saves\\file.txt",
		"line one\nline two\r\nline three\rfour", "\n", "\r", "\t", "\u0001\u0002\u001b[31mred\u007f",
		"Pokémon ¿sí? ¡Qué día! Ñandú, añejo, camión, vergüenza", "Où est le garçon ? « Ça va » — l'été, œuvre, Noël, naïf",
		"Größe, Mädchen, Straße, schön, Fünf Ärzte «Jäger»", "Perché la città è più bella, così è già", "日本語のテキスト and 한국어", "emoji 😀 and 🎮",
		"it\u2019s \u201cquoted\u201d \u2026 \u00a0nbsp \u2028 line sep",
		'"]] os.exit() --', '"); os.exit() --', '\\"); os.exit(); --', '"..os.exit().."', "]==] os.execute('x') --", "]]os.exit()[[",
		"\\z\n  os.exit()", "\\x41\\u{41}\\065", "a\\\nb", "--[[ comment", "\"; os.exit(); x=\"", "coop.leave()", "%s %d %%",
		"0".repeat(300), "very long text. ".repeat(60),
	]


func _initialize() -> void:
	var texts := corpus()
	for t in texts:
		var lit: String = Portal.lua_string(t)
		var printable := true
		for i in lit.length():
			var c := lit.unicode_at(i)
			if c < 0x20 or c > 0x7E:
				printable = false
		ok("literal_is_one_printable_ascii_line", printable and lit.begins_with('"') and lit.ends_with('"') and lit.length() >= 2, lit)
		ok("to_lua_string_is_lua_string", Portal.to_lua(t) == lit)
		print("TLC %s %s" % [t.to_utf8_buffer().hex_encode(), lit])
	# plain ASCII ids and hosts stay exactly as typed: the Lua calls built from them did not change
	ok("plain_text_unchanged", Portal.lua_string("half") == '"half"' and Portal.lua_string("192.168.49.1") == '"192.168.49.1"' and Portal.lua_string("exp_pair") == '"exp_pair"')
	ok("quote_and_backslash_escaped", Portal.lua_string('a"b\\c') == '"a\\"b\\\\c"', Portal.lua_string('a"b\\c'))
	ok("newline_and_accent_escaped", Portal.lua_string("\né") == '"\\010\\195\\169"', Portal.lua_string("\né"))
	ok("string_name_is_a_string", Portal.to_lua(&"abc") == '"abc"')
	# structures: strings inside them are carried whole, the keys that are not identifiers are dropped
	print("TLD %s" % Portal.to_lua({"text": "a b, \"c\"\n", "n": 3, "f": 1.5, "t": true, "no": false, "list": [1, "x y", [true]], "bad key": 1, "x\"; os.exit() --": 2}))
	ok("dict_drops_bad_keys", Portal.to_lua({"bad key": 1, "x\"; y": 2, "ok_1": 3}) == "{ ok_1 = 3 }")
	ok("array", Portal.to_lua([1, "a b", true]) == '{ 1, "a b", true }', Portal.to_lua([1, "a b", true]))
	ok("other_types_are_nil", Portal.to_lua(null) == "nil" and Portal.to_lua(Vector2(1, 2)) == "nil" and Portal.to_lua(INF) == "nil" and Portal.to_lua(NAN) == "nil")
	ok("numbers_and_bools", Portal.to_lua(7) == "7" and Portal.to_lua(-3) == "-3" and Portal.to_lua(true) == "true" and Portal.to_lua(false) == "false" and Portal.to_lua(0.5) == "0.5")
	# the calls built from typed text
	ok("connect_call_escapes_host", Portal.connect_call('h"); os.exit() --', 1, "") == 'coop.host("h\\"); os.exit() --", 1)', Portal.connect_call('h"); os.exit() --', 1, ""))
	ok("connect_call_trio_room", Portal.connect_call("h", 1, "", 3) == 'coop.host("h", 1, 3)' and Portal.connect_call("h", 1, "", 2) == 'coop.host("h", 1)' and Portal.connect_call("h", 1, "ab12", 3) == 'coop.join("AB12", "h", 1)')
	ok("connect_call_known_seat", Portal.connect_call("h", 1, "ab12", 2, 2) == 'coop.join("AB12", "h", 1, 2)' and Portal.connect_call("h", 1, "ab12~kk", 2, 0) == 'coop.join("AB12~KK", "h", 1, 0)')
	ok("connect_call_plain", Portal.connect_call("h", 1, "ab12") == 'coop.join("AB12", "h", 1)')
	print("TL done (%d checks, %d failed)" % [checks, failed])
	quit(1 if failed > 0 else 0)
