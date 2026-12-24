# SPDX-License-Identifier: GPL-3.0-or-later

# What the save list reads from a battery save (save_peek.gd), run by portal/save-peek.test.mjs: saves built here byte by byte for both
# layouts (no ROM, no save file). Prints "PEEK name=ok|FAIL detail" and "PEEK done failed=N". The tables the module carries are printed
# as "TABLE ..." lines for the test to compare with lua/data. Also which game a save from outside is of, and what plan_sav says of it.
extends SceneTree

const SavePeek := preload("res://save_peek.gd")
const RomLibrary := preload("res://rom_library.gd")
const ReportBundle := preload("res://report_bundle.gd")
const Lang := preload("res://lang.gd")

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("PEEK %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	for id: String in SavePeek.GAMES:
		print("TABLE %s flags=%d badge1=%d" % [id, SavePeek.GAMES[id].flags, SavePeek.GAMES[id].badge1])
	for b: int in SavePeek.ACCENTS:
		print("ACCENT %d %s" % [b, SavePeek.ACCENTS[b]])
	_games()
	for game in ["bpee", "bpre", "rr41"]:
		_layout(game)
	_text()
	_damage()
	_family()
	_plan()
	print("PEEK done failed=%d" % failed)
	quit(1 if failed else 0)


# A name in the game's charset, ended by 0xFF
static func code(name: String) -> PackedByteArray:
	var out := PackedByteArray()
	for c in name:
		var u := c.unicode_at(0)
		if u >= 48 and u <= 57:
			out.append(0xA1 + u - 48)
		elif u >= 65 and u <= 90:
			out.append(0xBB + u - 65)
		elif u >= 97 and u <= 122:
			out.append(0xD5 + u - 97)
		else:
			var found: Variant = SavePeek.PUNCTUATION.find_key(c)
			out.append(found if found != null else SavePeek.ACCENTS.find_key(c))
	while out.size() < SavePeek.NICK_BYTES:
		out.append(0xFF)
	return out


static func mon(name: String, level: int, extra := {}) -> Dictionary:
	var out := {"name": name, "level": level}
	out.merge(extra)
	return out


# A battery save of two copies; each entry: {counter, badges: int (the first n) or [indexes], party: [mon], count, minutes, rot,
# code (the word at 0xAC of section 0), tail (something in 0x890..0xF2B, where Ruby and Sapphire hold nothing)}
static func save(game: String, copies: Array) -> PackedByteArray:
	var at: Dictionary = SavePeek.GAMES[game]
	var data := PackedByteArray()
	data.resize(0x20000)
	data.fill(0xFF)
	for c in copies.size():
		var v: Dictionary = copies[c]
		var sb1 := PackedByteArray()
		sb1.resize(4 * at.piece)
		var party: Array = v.get("party", [])
		sb1.encode_u8(at.party_count, v.get("count", party.size()))
		for i in party.size():
			var m: Dictionary = party[i]
			var o: int = at.party + i * SavePeek.MON_BYTES
			var name: PackedByteArray = m.get("bytes", code(m.name))
			for b in name.size():
				sb1[o + SavePeek.NICK_AT + b] = name[b]
			sb1[o + SavePeek.LANGUAGE_AT] = m.get("language", 2)
			sb1[o + SavePeek.FLAGS_AT] = m.get("flags", 2)
			sb1[o + SavePeek.LEVEL_AT] = m.level
		var badges: Variant = v.get("badges", 0)
		for i: int in (range(badges) if badges is int else badges):
			var flag: int = at.badge1 + i
			sb1[at.flags + (flag >> 3)] |= 1 << (flag & 7)
		for id in 14:
			var s: int = (c * 14 + (id + int(v.get("rot", 0))) % 14) * 0x1000
			var sector := PackedByteArray()
			sector.resize(0x1000)
			if id == 0:
				sector.encode_u32(0x0A, v.get("trainer", 0))
				sector.encode_u16(0x0E, v.get("minutes", 100) / 60)
				sector.encode_u8(0x10, v.get("minutes", 100) % 60)
				sector.encode_u32(0xAC, v.get("code", 0))
				if v.get("tail", false):
					sector.encode_u32(0x890, 0x11223344)
			elif id <= 4:
				var piece := sb1.slice((id - 1) * at.piece, id * at.piece)
				for b in piece.size():
					sector[b] = piece[b]
			sector.encode_u16(0xFF4, id)
			sector.encode_u32(0xFF8, RomLibrary.SAVE_SIGNATURES[0])
			sector.encode_u32(0xFFC, v.get("counter", 1))
			_sum(sector, at.piece if id > 0 else SavePeek.DATA)
			for b in 0x1000:
				data[s + b] = sector[b]
	return data


static func _sum(sector: PackedByteArray, size: int) -> void:
	var sum := 0
	for o in range(0, size, 4):
		sum = (sum + sector.decode_u32(o)) & 0xFFFFFFFF
	sector.encode_u16(0xFF6, ((sum >> 16) + sum) & 0xFFFF)


# Where section `id` of copy `c` lies in a save built with no rotation
static func where(c: int, id: int) -> int:
	return (c * 14 + id) * 0x1000


func _games() -> void:
	var missing := []
	for r: Dictionary in RomLibrary.SUPPORTED:
		if SavePeek.game_of(r.sha1, "") == "":
			missing.append(r.name)
	ok("game_every_supported_dump", missing.is_empty(), str(missing))
	ok("game_revision", SavePeek.game_of("dd5945db9b930750cb39d00c84da8571feebf417", "") == "bpre1")
	ok("game_hack", SavePeek.game_of("0".repeat(40), "rr41") == "rr41")
	ok("game_unknown", SavePeek.game_of("0".repeat(40), "") == "" and SavePeek.game_of("f3ae088181bf583e55daf962a92bb46f4f1d07b7", "other") == "")


func _layout(game: String) -> void:
	var tag := game + "_"
	var one := [mon("TREECKO", 14)]
	for n in [0, 1, 8]:
		var got := SavePeek.peek(save(game, [{"badges": n, "party": one, "minutes": 760}]), game)
		ok(tag + "badges_%d" % n, got.badges == n and got.party.size() == 1 and got.minutes == 760, str(got))
	var gaps := SavePeek.peek(save(game, [{"badges": [0, 2, 7], "party": one}]), game)
	ok(tag + "badges_gaps", gaps.badges == 3, str(gaps))
	var none := SavePeek.peek(save(game, [{"party": []}]), game)
	ok(tag + "party_0", none.party.is_empty() and SavePeek.text(none) == "", str(none))
	var got := SavePeek.peek(save(game, [{"party": one, "rot": 9}]), game)
	ok(tag + "party_1", got.party == [{"name": "TREECKO", "level": 14, "egg": false}], str(got))
	var names := ["ABCDEFGHIJ", "Zoé", "Nidoran♀", "Mr. Mime", "abc123", "RALTS"]
	var six := []
	for i in names.size():
		six.append(mon(names[i], i + 1 if i < 5 else 100))
	got = SavePeek.peek(save(game, [{"party": six}]), game)
	ok(tag + "party_6", got.party.map(func(m): return m.name) == names and got.party[5].level == 100, str(got))
	got = SavePeek.peek(save(game, [{"party": [mon("", 5, {"flags": 6, "language": 1, "bytes": PackedByteArray([0x60, 0x50, 0xFF])}), mon("RALTS", 9)]}]), game)
	ok(tag + "egg", got.party.size() == 2 and got.party[0].egg and SavePeek.text(got) == "Egg, RALTS Lv. 9", str(got))
	got = SavePeek.peek(save(game, [{"party": [mon("JAPAN", 5, {"language": 1}), mon("ODD", 5, {"bytes": PackedByteArray([0xBB, 0x50, 0xFF])}), mon("", 5),
		mon("BAD", 5, {"flags": 3}), mon("GONE", 0, {"flags": 0}), mon("HIGH", 101)]}]), game)
	ok(tag + "unreadable_mons", got.party.is_empty() and SavePeek.text(got) == "", str(got))
	got = SavePeek.peek(save(game, [{"party": one, "count": 7}]), game)
	ok(tag + "party_count_7", got.party.is_empty(), str(got))

	var old := {"counter": 4, "party": [mon("OLD", 5)], "badges": 1}
	var new := {"counter": 5, "party": [mon("NEW", 7)], "badges": 2, "rot": 3}
	for order: Array in [[old, new], [new, old]]:
		got = SavePeek.peek(save(game, order), game)
		ok(tag + "newer_wins_%d" % order[0].counter, got.party[0].name == "NEW" and got.badges == 2, str(got))
	got = SavePeek.peek(save(game, [{"counter": 0xFFFFFFFF, "party": [mon("OLD", 5)]}, {"counter": 0, "party": [mon("NEW", 7)]}]), game)
	ok(tag + "wrapped_counter", got.party[0].name == "NEW", str(got))
	var plain := {"counter": 5, "party": [mon("NEW", 7)], "badges": 2}
	for id in [0, 1, 2]:
		var hurt := save(game, [old, plain])
		hurt[where(1, id) + 0x20] ^= 0x5A
		got = SavePeek.peek(hurt, game)
		ok(tag + "broken_section_%d_falls_back" % id, got.party.size() == 1 and got.party[0].name == "OLD" and got.badges == 1, str(got))
		hurt[where(0, id) + 0x20] ^= 0x5A
		got = SavePeek.peek(hurt, game)
		ok(tag + "both_broken_%d" % id, got.party.is_empty() and got.badges == 0, str(got))
	var mixed := save(game, [plain])
	mixed.encode_u32(where(0, 2) + 0xFFC, 6)
	ok(tag + "mixed_counters", SavePeek.peek(mixed, game).party.is_empty())
	var full := save(game, [plain])
	for cut in [0, 100, 0x1000, 0x2000, 0x2FFF]:
		ok(tag + "truncated_%d" % cut, SavePeek.peek(full.slice(0, cut), game).party.is_empty())
	ok(tag + "truncated_after_sections", SavePeek.peek(full.slice(0, 0x3000), game).party.size() == 1)
	ok(tag + "unknown_game", SavePeek.peek(full, "").party.is_empty() and SavePeek.peek(full, "").minutes == 100)
	ok(tag + "no_file", SavePeek.of_file("user://nothing-here.sav", game).party.is_empty())


func _text() -> void:
	var two := [{"name": "TREECKO", "level": 14, "egg": false}, {"name": "RALTS", "level": 9, "egg": false}]
	ok("text_three", SavePeek.text({"badges": 3, "party": two}) == "3 badges · TREECKO Lv. 14, RALTS Lv. 9", SavePeek.text({"badges": 3, "party": two}))
	ok("text_one", SavePeek.text({"badges": 1, "party": two}).begins_with("1 badge · "))
	ok("text_no_badge", SavePeek.text({"badges": 0, "party": two}) == "TREECKO Lv. 14, RALTS Lv. 9")
	ok("text_no_party", SavePeek.text({"badges": 8, "party": []}) == "8 badges")
	ok("text_nothing", SavePeek.text({"badges": 0, "party": []}) == "")
	Lang.set_code("es")
	ok("text_spanish", SavePeek.text({"badges": 3, "party": two}) == "3 medallas · TREECKO Nv. 14, RALTS Nv. 9", SavePeek.text({"badges": 3, "party": two}))
	Lang.set_code("en")


# 500 damaged saves: whatever comes out, nothing is a script error (the test reads the output for one)
func _damage() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var six := []
	for i in 6:
		six.append(mon("RALTS", 9))
	var bases := {"bpee": save("bpee", [{"badges": 3, "party": six}]), "bpre": save("bpre", [{"badges": 3, "party": six}])}
	var answered := 0
	for n in 500:
		var game: String = "bpee" if n % 2 == 0 else "bpre"
		var data: PackedByteArray = bases[game].duplicate()
		# in the sections that are read, the checksum made right again every other time, so that the damage reaches the party
		var id := rng.randi_range(0, 2)
		var start := where(0, id)
		var at: Dictionary = SavePeek.GAMES[game]
		var spot := rng.randi_range(0, 0xFFF)
		if id == 1 and n % 4 < 2:
			spot = rng.randi_range(at.party_count, at.party + 6 * SavePeek.MON_BYTES - 1)
		for i in rng.randi_range(1, 8):
			data[start + mini(spot + i - 1, 0xFFF)] = rng.randi_range(0, 255)
		if n % 3 != 0:
			var sector := data.slice(start, start + 0x1000)
			_sum(sector, at.piece if id > 0 else SavePeek.DATA)
			data.encode_u16(start + 0xFF6, sector.decode_u16(0xFF6))
		if n % 25 == 0:
			data = data.slice(0, rng.randi_range(0, data.size()))
		var got := SavePeek.peek(data, game)
		SavePeek.text(got)
		if got.has("party") and got.party.size() <= 6 and got.badges <= 8:
			answered += 1
	ok("damage_500", answered == 500, str(answered))


# Saves as each game writes what tells them apart (two copies, both complete)
static func of_game(family: String, extra := {}) -> PackedByteArray:
	var v := {"party": [mon("RALTS", 9)], "badges": 2, "minutes": 760}
	v.merge({"frlg": {"code": 1, "tail": true}, "emerald": {"code": 0x5A17C0DE, "tail": true}, "rs": {"code": 0x5A17C0DE}, "rs_zero": {}, "emerald_new": {"tail": true}}[family])
	v.merge(extra, true)
	var newer := v.duplicate()
	newer["counter"] = 2
	return save("bpre" if family == "frlg" else "bpee", [v, newer])


func _family() -> void:
	for kind: Array in [["frlg", "frlg"], ["emerald", "emerald"], ["rs", "rs"], ["rs_zero", "rs"], ["emerald_new", "emerald"]]:
		var got := SavePeek.family(of_game(kind[0]))
		ok("family_%s" % kind[0], got == kind[1], got)
	ok("family_no_section_0", SavePeek.family(_signed_only()) == "" and SavePeek.family(PackedByteArray()) == "")
	var older := {"code": 0x5A17C0DE, "tail": true, "counter": 1}
	ok("family_from_the_newest_copy", SavePeek.family(save("bpre", [older, {"code": 1, "tail": true, "counter": 2}])) == "frlg")
	var tables := {"bpee": "emerald", "bpef": "emerald", "bpre": "frlg", "bpre1": "frlg", "bpge": "frlg", "rr41": "", "": "", "other": ""}
	for game: String in tables:
		ok("family_of_%s" % game, SavePeek.family_of(game) == tables[game], SavePeek.family_of(game))


static func _signed_only() -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(0x20000)
	b.fill(0xFF)
	b.encode_u32(0xFF8, RomLibrary.SAVE_SIGNATURES[0])
	return b


# plan_sav for a file into a game: what it says, never a refusal
func _plan() -> void:
	var emerald := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
	var firered := "41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc"
	var leafgreen := "574fa542ffebb14be69902d1d36f1ec0a4afd71e"
	var rr41 := "964f951a0fdaf209e4ea1344883ef0d557bb3a80"
	var one_broken := of_game("emerald")
	one_broken[where(1, 7) + 0x20] ^= 0x5A
	var both_broken := one_broken.duplicate()
	both_broken[where(0, 7) + 0x20] ^= 0x5A
	var clock := PackedByteArray()
	clock.resize(16)
	# name, the file, the game, other_game, unsure
	var cases := [
		["frlg_into_emerald", of_game("frlg"), emerald, "frlg", false],
		["emerald_into_frlg", of_game("emerald"), firered, "emerald", false],
		["ruby_into_emerald", of_game("rs"), emerald, "rs", false],
		["ruby_zero_into_emerald", of_game("rs_zero"), emerald, "rs", false],
		["new_emerald_into_emerald", of_game("emerald_new"), emerald, "", false],
		["firered_into_leafgreen", of_game("frlg"), leafgreen, "", false],
		["emerald_into_emerald", of_game("emerald"), emerald, "", false],
		["hack_never_asked", of_game("emerald"), rr41, "", false],
		["unknown_game_never_asked", of_game("frlg"), "7".repeat(40), "", false],
		["no_section_0", _signed_only(), emerald, "", true],
		["one_broken_in_each_copy", both_broken, emerald, "", true],
		["one_good_copy", one_broken, emerald, "", false],
		["clock_bytes", of_game("frlg") + clock, emerald, "frlg", false]]
	var bundle := ReportBundle.new(RomLibrary.new())
	bundle.config_path = "user://nothing-here.cfg"
	for c: Array in cases:
		var f := FileAccess.open("user://plan.sav", FileAccess.WRITE)
		f.store_buffer(c[1])
		f.close()
		bundle.selected = c[2]
		var p := bundle.plan_sav("user://plan.sav")
		ok("plan_%s" % c[0], p.get("ok", false) == true and p.get("other_game") == c[3] and p.get("unsure") == c[4],
			"%s %s %s" % [p.get("raw", ""), p.get("other_game"), p.get("unsure")])
	DirAccess.remove_absolute("user://plan.sav")
