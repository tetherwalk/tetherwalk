# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

# Moving every game to another device (games_file.gd), headless, on two scratch devices (no ROM, no emulation). "GF name=ok|FAIL" lines.
#   trip      two games (six places of one, two of the other) with saves, diaries, checkpoints, records, achievements, find words
#   later     a game whose ROM, or modified file, is added after its saves came in
#   pair      a moved slot keeps its pair, role and partner, and Continue asks for the same pair
#   conflict  another game in the place: kept, the incoming one takes a free place, or is left out; a second run changes nothing
#   disk      every write fails in turn, and the app is killed after every write: the device is as it was, or whole
#   hostile   paths, sizes, counts, a report, a bare save, a newer version: refused with nothing changed
# Run: godot --headless --path portal/project --script res://tests/check_games_file.gd   (node --test portal/games-file.test.mjs does).

const RomLibrary := preload("res://rom_library.gd")
const HackLibrary := preload("res://hack_library.gd")
const SlotStore := preload("res://slot_store.gd")
const GamesFile := preload("res://games_file.gd")
const AchStore := preload("res://achievements_store.gd")
const JoinGame := preload("res://join_game.gd")
const Portal := preload("res://portal.gd")

const ROOT := "user://games_file_check"
const SHA := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
const SHA_OLD := "964f951a0fdaf209e4ea1344883ef0d557bb3a80"
const SHA_MOD := "b4776b82a4c7915d0fadeaa27e013523f99dfd94"
const PAIR := "0a1b2c3d"
const WORD := "99887766"

var failed := 0
var seq := 0


class Failing extends GamesFile:
	var fail_at := -1 # the write that fails (0 = the first), records included
	var writes := 0
	var on_write := Callable() # after each write that happened

	func _write(path: String, data: PackedByteArray) -> bool:
		return _step(func(): return super._write(path, data))

	func _write_records(sha: String, records: Dictionary) -> bool:
		return _step(func(): return super._write_records(sha, records))

	func _step(write: Callable) -> bool:
		var k := writes
		writes += 1
		if k == fail_at or not write.call():
			return false
		if on_write.is_valid():
			on_write.call()
		return true


func ok(name: String, cond: bool, detail := "") -> void:
	print("GF %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	_wipe(ROOT)
	trip()
	later()
	conflict()
	disk()
	hostile()
	_wipe(ROOT)
	print("GF done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func _wipe(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_wipe(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)


func _text(s: String) -> PackedByteArray:
	return s.to_utf8_buffer()


func _sav(seed_: int) -> PackedByteArray:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var b := PackedByteArray()
	b.resize(0x20000)
	for i in range(0, b.size(), 64):
		b[i] = rng.randi() & 0xFF
	b.encode_u32(0xFF8, 0x08012025)
	return b


func _put(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)


func device(name: String, roms: Array = [], kind := GamesFile) -> Dictionary:
	seq += 1
	var base := ROOT.path_join("%s_%d" % [name, seq])
	var lib := RomLibrary.new()
	lib.dir = base.path_join("roms")
	lib.saves_dir = base.path_join("saves")
	lib.backups_dir = base.path_join("backups")
	lib.checkpoints_dir = base.path_join("cps")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	var hl := HackLibrary.new()
	hl.index_dir = base.path_join("hacks")
	hl.patches_dir = base.path_join("patches")
	for sha: String in roms:
		_put(lib.rom_path(sha), _text("rom " + sha))
	var g: GamesFile = kind.new(lib, hl)
	g.config_path = base.path_join("portal.cfg")
	return {"base": base, "lib": lib, "g": g, "work": ROOT.path_join("work_%d" % seq), "hl": hl}


## Every file of a device with its hash
func snapshot(d: Dictionary) -> Dictionary:
	var out := {}
	var dirs: Array = [d.base]
	while not dirs.is_empty():
		var at: String = dirs.pop_back()
		for sub in DirAccess.get_directories_at(at):
			dirs.append(at.path_join(sub))
		var list := DirAccess.open(at)
		list.include_hidden = true # the journal is a dot file
		for f in list.get_files():
			out[at.path_join(f).trim_prefix(d.base + "/")] = RomLibrary.sha1_of(FileAccess.get_file_as_bytes(at.path_join(f)))
	return out


func _diff(a: Dictionary, b: Dictionary) -> String:
	var out: Array = []
	for k in a:
		if a[k] != b.get(k, ""):
			out.append(("-" if not b.has(k) else "~") + k)
	for k in b:
		if not a.has(k):
			out.append("+" + k)
	return str(out)


## The device a player leaves: six places of one game, two of another, one of a modified one
func played() -> Dictionary:
	var a := device("old", [SHA, SHA_OLD])
	var lib: RomLibrary = a.lib
	var g: GamesFile = a.g
	for n in range(1, 7):
		_put(lib.save_path(SHA, n), _sav(10 + n))
		var patch := {"name": "Game %d" % n, "kind": SlotStore.KIND_ALONE if n % 2 == 0 else SlotStore.KIND_TOGETHER, "copied": 999999}
		if n == 1:
			patch.merge({"pair": PAIR, "role": "guest", "partner": "Ana", "find": "11223344", "addr": "10.0.0.2"})
		if n == 3:
			patch.merge({"pair": "55555555", "role": "host", "partner": "Leo"})
		g.store.update(SHA, n, patch, g.cfg)
	for f in ["index.json", "a1b2c3d4-1.ss", "a1b2c3d4-2.ss.tmp"]:
		_put(lib.checkpoints_path(SHA).path_join(f), _text("cp " + f))
	_put(lib.checkpoints_path(SHA, 3).path_join("solo-1.ss"), _text("state of 3"))
	_put(lib.saves_dir.path_join(SHA + ".diary.json"), _text('{"diary":1}'))
	_put(lib.save_path(SHA_OLD), _sav(30))
	_put(lib.checkpoints_path(SHA_OLD, 2).path_join("index.json"), _text("cp of the other game"))
	_put(lib.save_path(SHA_OLD, 2), _sav(31))
	_put(lib.saves_dir.path_join("modified/%s/%s.sav" % [SHA_MOD, SHA_MOD]), _sav(40))
	var ach := AchStore.new(a.base.path_join("achievements.json"))
	ach.add("emerald", "first", 100)
	ach.save()
	g.cfg.set_value("portal", "find_words", {"55555555": WORD, "feedfeed": "00000000"})
	g.cfg.set_value("portal", "host_name", "Javi")
	g.cfg.set_value("touch", "size", 3)
	g.cfg.save(g.config_path)
	return a


## The old device's games in a file
func copied(a: Dictionary) -> String:
	var g: GamesFile = a.g
	var c := g.collect()
	var path := ROOT.path_join("games_%d.zip" % seq)
	_put(path, g.pack(c, a.work))
	g.mark_copied(c)
	return path


func trip() -> void:
	var a := played()
	var g: GamesFile = a.g
	var c := g.collect()
	ok("collect_games", c.games.size() == 3 and c.unreadable.is_empty(), str(c.games))
	ok("nothing_else", c.files.keys().all(func(p: String): return not p.ends_with(".gba") and not p.ends_with(".cfg")), str(c.files.keys()))
	ok("words_of_moved_pairs_only", c.find_words == {"55555555": WORD}, str(c.find_words))
	var path := copied(a)
	var b := device("new")
	var p: Dictionary = b.g.plan(path, b.work)
	ok("plan", not p.has("error") and p.games.size() == 3 and p.games.all(func(x): return not x.have and x.slots.all(func(s): return s.state == "new" and s.to == s.n)), str(p).left(600))
	if p.has("error"):
		return
	var out: Dictionary = b.g.apply(p)
	ok("applied", out.failed.is_empty() and out["in"].size() == 9 and not out.cfg_failed, str(out.failed) + str(out["in"].size()))
	var sa := snapshot(a)
	var sb := snapshot(b)
	var lost: Array = []
	for k: String in sa:
		if (k.begins_with("saves/") or k.begins_with("cps/")) and not k.ends_with(".slots.json") and sb.get(k, "") != sa[k]:
			lost.append(k)
	ok("every_byte", lost.is_empty() and not FileAccess.file_exists(b.lib.saves_dir.path_join(".moving.json")), str(lost))
	var ra: Dictionary = g.store.load_store(SHA, g.cfg).slots
	var rb: Dictionary = b.g.store.load_store(SHA, b.g.cfg).slots
	for k in ra: # marking the copy stamps the old device's record a moment later
		ra[k].erase("updated")
		rb.get(k, {}).erase("updated")
	ok("records", ra == rb and rb.size() == 6, str(ra.keys().filter(func(k): return ra[k] != rb.get(k)).map(func(k): return [k, ra[k].keys().filter(func(f): return ra[k][f] != rb[k].get(f)).map(func(f): return [f, ra[k][f], rb[k].get(f)])])))
	ok("asks_no_copy", int(rb["1"].copied) == maxi(0, preload("res://play_time.gd").minutes(_sav(11))), str(rb["1"].copied))
	var cfg := ConfigFile.new()
	cfg.load(b.g.config_path)
	ok("cfg", cfg.get_value("portal", "find_words", {}) == {"55555555": WORD} and cfg.get_value("portal", "host_name", "") == "Javi" and not cfg.has_section("touch"))
	var ach := AchStore.new(b.base.path_join("achievements.json"))
	ach.load_file()
	ok("achievements", ach.entries.size() == AchStore.parse(FileAccess.get_file_as_string(a.base.path_join("achievements.json"))).entries.size())
	# the pair after the move, by the app's own rules
	var rec: Dictionary = rb["1"]
	var plan := JoinGame.continue_plan(rec)
	ok("pair_continue", plan.pair == PAIR and plan.role == "guest" and plan.partner == "Ana" and plan.find == "11223344", str(plan))
	ok("pair_found_again", JoinGame.resolve_slot(b.g.store, b.g.cfg, SHA, {"pair": PAIR, "name": "Ana"}) == 1)
	ok("host_word", JoinGame.find_word(b.g.cfg, str(rb["3"].pair)) == WORD)
	# a second time: nothing to do, nothing changes
	var before := snapshot(b)
	var again: Dictionary = b.g.plan(path, b.work)
	ok("twice_same", again.games.all(func(x): return x.slots.all(func(s): return s.state == "same")), str(again.games).left(600))
	var out2: Dictionary = b.g.apply(again)
	ok("twice_unchanged", out2["in"].is_empty() and snapshot(b) == before, _diff(before, snapshot(b)))


func later() -> void:
	var path := copied(played())
	var b := device("late")
	b.g.apply(b.g.plan(path, b.work))
	var lib: RomLibrary = b.lib
	_put(lib.rom_path(SHA), _text("rom " + SHA))
	ok("rom_later", lib.save_info(SHA, 1).saved and lib.save_info(SHA, 6).saved and b.g.store.list(SHA, b.g.cfg).filter(func(r): return r.configured).size() == 6)
	_put(lib.mods_root().path_join(SHA_MOD + ".cfg"), _text('[game]\nname="Mine"\n'))
	_put(lib.mods_root().path_join(SHA_MOD + ".gba"), _text("modified"))
	var saved: String = lib.save_path(SHA_MOD)
	ok("modified_later", saved.contains("modified/" + SHA_MOD) and FileAccess.file_exists(saved), saved)


func conflict() -> void:
	var path := copied(played())
	var b := device("busy", [SHA])
	var lib: RomLibrary = b.lib
	_put(lib.save_path(SHA, 1), _sav(90))
	var mine := snapshot(b)
	var p: Dictionary = b.g.plan(path, b.work)
	var game: Dictionary = p.games.filter(func(x): return x.sha1 == SHA)[0]
	var states: Array = game.slots.map(func(s): return "%d>%d %s" % [s.n, s.to, s.state])
	ok("conflict_full_one", states == ["1>0 full", "2>2 new", "3>3 new", "4>4 new", "5>5 new", "6>6 new"], str(states))
	b.g.apply(p)
	var after := snapshot(b)
	ok("conflict_keeps_mine", mine.keys().all(func(k): return k.ends_with(".slots.json") or after.get(k, "") == mine[k]) and lib.save_info(SHA, 2).saved, _diff(mine, after))
	var c := device("room", [SHA])
	_put(c.lib.save_path(SHA_OLD, 1), _sav(91))
	var q: Dictionary = c.g.plan(path, c.work)
	var other: Dictionary = q.games.filter(func(x): return x.sha1 == SHA_OLD)[0]
	ok("conflict_next_free", other.slots[0].to == 3 and other.slots[1].to == 2, str(other.slots.map(func(s): return s.to)))
	c.g.apply(q)
	ok("conflict_moved", FileAccess.get_file_as_bytes(c.lib.save_path(SHA_OLD, 3)) == _sav(30) and FileAccess.get_file_as_bytes(c.lib.save_path(SHA_OLD, 1)) == _sav(91))


func _copy_tree(from: Dictionary) -> Dictionary:
	var out := {}
	for k: String in snapshot(from):
		out[k] = FileAccess.get_file_as_bytes(from.base.path_join(k))
	return out


func disk() -> void:
	var path := copied(played())
	var probe := device("count", [], Failing)
	_put(probe.lib.save_path(SHA, 1), _sav(92))
	probe.g.apply(probe.g.plan(path, probe.work))
	var total: int = probe.g.writes
	ok("disk_writes", total > 8, str(total))
	var bad: Array = []
	var cut: Array = []
	for k in total:
		var d := device("fail", [], Failing)
		_put(d.lib.save_path(SHA, 1), _sav(92))
		d.g.store.load_store(SHA, d.g.cfg)
		var before := snapshot(d)
		d.g.fail_at = k
		var held := {"n": 0, "games": []} # the disk as a kill after write k-1 would leave it
		d.g.on_write = func():
			held.n += 1
			if held.n == k:
				held.games = [_copy_tree(d)]
		var out: Dictionary = d.g.apply(d.g.plan(path, d.work))
		if out.failed.size() != 1:
			bad.append("%d failed=%s" % [k, out.failed])
		var after := snapshot(d)
		# the game that failed left nothing behind; every other game is whole
		for name: String in after:
			if name.ends_with(".moving.json") or name.contains(".moving.json.tmp") or name.ends_with(".tmp%d" % OS.get_process_id()):
				bad.append("%d left %s" % [k, name])
		for name: String in before:
			if not name.ends_with(".slots.json") and after.get(name, "") != before[name]:
				bad.append("%d changed %s" % [k, name])
		var again: Dictionary = d.g.plan(path, d.work)
		for game: Dictionary in again.games:
			var states := {}
			for s: Dictionary in game.slots:
				if s.state != "full":
					states[s.state] = true
			if states.size() > 1:
				bad.append("%d half %s" % [k, game.sha1.left(6)])
		if not held.games.is_empty():
			var e := device("cut", [])
			for name: String in held.games[0]:
				_put(e.base.path_join(name), held.games[0][name])
			GamesFile.recover(e.lib)
			var got: Dictionary = e.g.plan(path, e.work)
			for game: Dictionary in got.games:
				var states := {}
				for s: Dictionary in game.slots:
					if s.state != "full":
						states[s.state] = true
				if states.size() > 1:
					cut.append("%d half %s %s" % [k, game.sha1.left(6), game.slots.map(func(s): return s.state)])
			if FileAccess.file_exists(e.lib.saves_dir.path_join(".moving.json")) or FileAccess.get_file_as_bytes(e.lib.save_path(SHA, 1)) != _sav(92):
				cut.append("%d journal or mine" % k)
	ok("disk_each_write", bad.is_empty(), str(bad.slice(0, 6)))
	ok("cut_after_each_write", cut.is_empty(), str(cut.slice(0, 6)))


func _zip(path: String, entries: Dictionary) -> String:
	var z := ZIPPacker.new()
	z.open(path)
	for name: String in entries:
		z.start_file(name)
		z.write_file(entries[name])
		z.close_file()
	z.close()
	return path


func _manifest(extra: Dictionary, files: Dictionary) -> PackedByteArray:
	var list: Array = []
	for p: String in files:
		list.append({"path": p, "sha1": RomLibrary.sha1_of(files[p]), "bytes": files[p].size()})
	var m := {"kind": GamesFile.KIND, "format": 1, "games": [{"sha1": SHA, "name": "x", "modified": false}], "files": list}
	m.merge(extra, true)
	return _text(JSON.stringify(m))


func hostile() -> void:
	var d := device("target", [SHA])
	_put(d.lib.save_path(SHA), _sav(93))
	var before := snapshot(d)
	var save := {"saves/%s.sav" % SHA: _sav(94)}
	var cases := {}
	var good := save.duplicate()
	good["manifest.json"] = _manifest({}, save)
	for bad_path in ["saves/../../evil.sav", "../portal.cfg", "saves/%s.gba" % SHA, "checkpoints/%s/../x.ss" % SHA, "portal.cfg"]:
		var files := {bad_path: _text("x")}
		var all := files.duplicate()
		all["manifest.json"] = _manifest({}, files)
		cases["path " + bad_path] = _zip(ROOT.path_join("h%d.zip" % cases.size()), all)
	var extra := good.duplicate()
	extra["saves/other"] = _text("x")
	cases["unlisted"] = _zip(ROOT.path_join("unlisted.zip"), extra)
	var lies := good.duplicate()
	lies["manifest.json"] = _manifest({"files": [{"path": "saves/%s.sav" % SHA, "sha1": "0", "bytes": 1}]}, save)
	cases["sizes"] = _zip(ROOT.path_join("lies.zip"), lies)
	cases["report"] = _zip(ROOT.path_join("report.zip"), {"manifest.json": _text('{"format":3,"rom":{"sha1":"x"},"files":[]}')})
	var newer := good.duplicate()
	newer["manifest.json"] = _manifest({"format": 2}, save)
	cases["newer"] = _zip(ROOT.path_join("newer.zip"), newer)
	cases["bare"] = ROOT.path_join("bare.sav")
	_put(cases.bare, _sav(95))
	cases["junk"] = ROOT.path_join("junk.zip")
	_put(cases.junk, _text("not a zip at all, just words"))
	# a bomb: the directory declares 2 GB for a tiny entry
	var bomb := FileAccess.get_file_as_bytes(_zip(ROOT.path_join("bomb.zip"), good))
	for i in bomb.size() - 46:
		if bomb.decode_u32(i) == 0x02014B50:
			bomb.encode_u32(i + 24, 0x7FFFFFFF)
			break
	cases["bomb"] = ROOT.path_join("bomb2.zip")
	_put(cases.bomb, bomb)
	var wrong: Array = []
	for name: String in cases:
		var p: Dictionary = d.g.plan(cases[name], d.work)
		if not p.has("error"):
			wrong.append(name)
	ok("hostile_refused", wrong.is_empty() and snapshot(d) == before, str(wrong) + _diff(before, snapshot(d)))
	var said := {"report": "problem report", "newer": "newer", "bare": "single save"}
	for name: String in said:
		var p: Dictionary = d.g.plan(cases[name], d.work)
		ok("says_" + name, str(p.get("error", "")).contains(said[name]), str(p.get("error", p)))
	# a big honest file passes the limits, the same one over them does not
	var big := _zip(ROOT.path_join("big.zip"), {"a": _sav(96), "b": _sav(97)})
	ok("limits", GamesFile.check_sizes(big) == "" and GamesFile.check_sizes(big, 0x20000 - 1) == "big" and GamesFile.check_sizes(big, 0x20000, 0x30000) == "big")
