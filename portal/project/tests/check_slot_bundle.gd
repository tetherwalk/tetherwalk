# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const BetaScope := preload("res://beta_scope.gd")

const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")
const SlotCopy := preload("res://slot_copy.gd")
const ReportBundle := preload("res://report_bundle.gd")
const HackLibrary := preload("res://hack_library.gd")
const Portal := preload("res://portal.gd")

const ROOT := "user://g6_bundle_check"
const SHA := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
const SHA_OLD := "964f951a0fdaf209e4ea1344883ef0d557bb3a80"
const SHA_NEW := "b4776b82a4c7915d0fadeaa27e013523f99dfd94"

var failed := 0
var seq := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("G6 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	BetaScope.active = false # this check covers what the code keeps, not the public release's offer (BetaScope; the offer is pinned in ui/check_ui_core.gd beta_scope_checks)
	_wipe(ROOT)
	paths()
	carry()
	roundtrip()
	conflict()
	format2()
	keys_of_the_pairs()
	disk_fails()
	d40()
	d41()
	find_words()
	_wipe(ROOT)
	print("G6 done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func _wipe(path_: String) -> void:
	if not DirAccess.dir_exists_absolute(path_):
		return
	for d in DirAccess.get_directories_at(path_):
		_wipe(path_.path_join(d))
	for f in DirAccess.get_files_at(path_):
		DirAccess.remove_absolute(path_.path_join(f))
	DirAccess.remove_absolute(path_)


func _sav(seed_: int) -> PackedByteArray:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var b := PackedByteArray()
	b.resize(0x20000)
	for i in b.size():
		b[i] = rng.randi() & 0xFF
	b.encode_u32(0xFF8, 0x08012025)
	return b


func _put(path_: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path_.get_base_dir())
	var f := FileAccess.open(path_, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


func _text(s: String) -> PackedByteArray:
	return s.to_utf8_buffer()


# A device: a library on a scratch folder, with the game's ROM present (a restore refuses a game that is not there)
func device(name: String, with_rom := true) -> Dictionary:
	seq += 1
	var base := ROOT.path_join("%s_%d" % [name, seq])
	var lib := RomLibrary.new()
	lib.dir = base.path_join("roms")
	lib.saves_dir = base.path_join("saves")
	lib.checkpoints_dir = base.path_join("cps")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	var hl := HackLibrary.new()
	hl.index_dir = base.path_join("hacks")
	hl.patches_dir = base.path_join("patches")
	if with_rom:
		_put(lib.rom_path(SHA), _text("rom of the game"))
	var b := ReportBundle.new(lib, hl)
	b.config_path = base.path_join("portal.cfg")
	b.selected = SHA
	b.reports_dir = base.path_join("reports")
	b.backups_dir = base.path_join("backups")
	b.platform = "linux"
	var t := [1767000000]
	b.clock = func():
		t[0] += 1
		return t[0]
	return {"lib": lib, "hl": hl, "b": b, "st": SlotStore.new(lib), "base": base}


# Everything a device keeps for the game, path -> sha1 (the sidecar and portal.cfg included)
func snapshot(d: Dictionary) -> Dictionary:
	var out := {}
	_collect(d.lib.saves_dir, "saves", out)
	_collect(d.lib.checkpoints_dir, "cps", out)
	if FileAccess.file_exists(d.b.config_path):
		out["portal.cfg"] = FileAccess.get_sha256(d.b.config_path)
	return out


func _collect(dir: String, tag: String, out: Dictionary) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		out[tag + "/" + f] = FileAccess.get_sha256(dir.path_join(f))
	for sub in DirAccess.get_directories_at(dir):
		_collect(dir.path_join(sub), tag + "/" + sub, out)


# The pairs' secrets (docs/protocol.md "Pair proof"): never in a report, and a restore leaves this device's own in place
func keys_of_the_pairs() -> void:
	var k1 := "ab".repeat(32)
	var k2 := "cd".repeat(32)
	var with := '{"v":1,"pairs":{"aaaaaaaa":{"seq":3,"keys":["%s","%s"],"kt":5,"nkeys":["%s"],"auto":[{"id":"aaaaaaaa-3","t":9,"zone":1,"n":3}],"slots":{}}}}' % [k1, k2, k2]
	var d := device("keys")
	var dir: String = d.lib.checkpoints_path(SHA)
	_put(d.lib.save_path(SHA), _sav(1))
	_put(dir.path_join("index.json"), _text(with))
	_put(dir.path_join("index.json.bak"), _text(with))
	_put(dir.path_join("aaaaaaaa-3.ss"), PackedByteArray([1, 2, 3]))
	var r: Dictionary = d.b.build()
	ok("keys_built", str(r.get("path", "")) != "", str(r))
	var seen := false
	var z := ZIPReader.new()
	z.open(r.path)
	for f in z.get_files():
		var t := z.read_file(f).get_string_from_utf8()
		if t.contains(k1) or t.contains(k2):
			ok("keys_not_in_" + f.get_file(), false)
		if f.ends_with("/index.json"):
			seen = true
			var j: Variant = JSON.parse_string(t)
			ok("keys_the_rest_travels", j is Dictionary and j.pairs.aaaaaaaa.auto.size() == 1 and j.pairs.aaaaaaaa.keys == [] and j.pairs.aaaaaaaa.nkeys == [] and int(j.pairs.aaaaaaaa.seq) == 3, t)
	z.close()
	ok("keys_never_travel", seen)
	ok("keys_cut_file", not ReportBundle.without_keys(_text(with.left(60))).get_string_from_utf8().contains("abab"), ReportBundle.without_keys(_text(with.left(60))).get_string_from_utf8())
	ok("keys_none_same_bytes", ReportBundle.without_keys(_text('{"slots":[1]}')) == _text('{"slots":[1]}'))
	var l: Dictionary = d.b.plan_restore(r.path)
	var res: Dictionary = d.b.apply_restore(l)
	var after: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("index.json")))
	var text := FileAccess.get_file_as_string(dir.path_join("index.json"))
	ok("keys_restore_whole_numbers", not text.contains(".0") and text.contains('"seq":3'), text)
	ok("keys_restore_keeps_this_devices", after is Dictionary and after.pairs.aaaaaaaa.keys == [k1, k2] and after.pairs.aaaaaaaa.auto.size() == 1, "%s %s" % [res, after])


# A played device: slots 1 (together), 2 (alone) and 4 (alone, a custom setting), checkpoints in 1 and 4, a sidecar, a cfg with [personal]
func played() -> Dictionary:
	var d := device("played")
	var lib: RomLibrary = d.lib
	_put(lib.save_path(SHA), _sav(1))
	_put(lib.save_path(SHA, 2), _sav(2))
	_put(lib.checkpoints_path(SHA).path_join("index.json"), _text('{"slots":[1]}'))
	_put(lib.checkpoints_path(SHA).path_join("one.ss"), PackedByteArray([1, 2, 3]))
	var cfg := ConfigFile.new()
	cfg.set_value("portal", "last_slot", 4)
	cfg.set_value("settings", "capture", "one")
	cfg.set_value("personal", "own_text_speed", "fast")
	cfg.set_value("personal", "own_autorun", true)
	Portal.save_cfg(cfg, d.b.config_path)
	var st: SlotStore = d.st
	st.load_store(SHA, cfg) # the migration makes the records of slots 1 and 2
	var made: Dictionary = st.create(SHA, SlotStore.KIND_ALONE, 4, {"exp": "half", "rnd_seed": 9}, {"preset": "", "profile": "mine"}, cfg)
	_put(lib.save_path(SHA, 4), _sav(4)) # the files come after the record: a slot with files and no record is adopted as a guess
	_put(lib.checkpoints_path(SHA, 4).path_join("index.json"), _text('{"solo":[4]}'))
	_put(lib.checkpoints_path(SHA, 4).path_join("s4-1.ss"), PackedByteArray([4, 4, 4, 4]))
	d["made"] = made
	d["cfg"] = cfg
	return d


# ------------------------------------------------------------------------------------------------------------------------------

func paths() -> void:
	var s := "a".repeat(40)
	ok("path_slot1", ReportBundle.slot_of_path("saves/%s.sav" % s) == 1 and ReportBundle.slot_of_path("checkpoints/%s/one.ss" % s) == 1)
	ok("path_slot2", ReportBundle.slot_of_path("saves/%s.solo.sav" % s) == 2 and ReportBundle.slot_of_path("checkpoints/%s.solo/index.json" % s) == 2)
	var all_n := true
	for n in range(3, 7):
		all_n = all_n and ReportBundle.slot_of_path("saves/%s.s%d.sav" % [s, n]) == n and ReportBundle.slot_of_path("checkpoints/%s.s%d/x.ss" % [s, n]) == n
	ok("path_slots_3_to_6", all_n)
	ok("path_not_a_slot", ReportBundle.slot_of_path("saves/%s.slots.json" % s) == 0 and ReportBundle.slot_of_path("portal.cfg") == 0
		and ReportBundle.slot_of_path("crash.txt") == 0 and ReportBundle.slot_of_path("saves/%s.s7.sav" % s) == 0 and ReportBundle.slot_of_path("saves/%s.s2.sav" % s) == 0)
	ok("path_name", ReportBundle.slot_of_name(s) == 1 and ReportBundle.slot_of_name(s + ".solo") == 2 and ReportBundle.slot_of_name(s + ".s6") == 6 and ReportBundle.slot_of_name(s + ".x") == 0)
	var re := RegEx.create_from_string(ReportBundle.SAV_RE)
	ok("path_regex", re.search(s + ".s4.sav") != null and re.search(s + ".s7.sav") == null and re.search(s + ".slots.json") == null and re.search(s + ".sav") != null)
	ok("undo_suffix", ReportBundle.undo_suffix(1) == "" and ReportBundle.undo_suffix(2) == "_alone" and ReportBundle.undo_suffix(5) == "_s5")


func carry() -> void:
	var d := device("carry")
	var lib: RomLibrary = d.lib
	var st: SlotStore = d.st
	var made: Dictionary = st.create(SHA_OLD, SlotStore.KIND_ALONE, 3, {"exp": "half"}, {"preset": "p", "profile": "q"})
	_put(lib.save_path(SHA_OLD, 3), _sav(33))
	st.update(SHA_OLD, 3, {"hack": {"mode": "x"}, "future_field": [1, 2]})
	var before := snapshot(d)
	ok("carry_made", made.get("slot") == 3, str(made))
	ok("carry_ok", st.carry(SHA_OLD, SHA_NEW, 3) == "")
	var rec: Dictionary = st.get_slot(SHA_NEW, 3)
	var src: Dictionary = st.get_slot(SHA_OLD, 3)
	ok("carry_fields", rec.get("kind") == "alone" and rec.settings == src.settings and rec.preset == "p" and rec.profile == "q" and rec.get("hack", {}) == {"mode": "x"}
		and rec.get("future_field") == [1, 2] and rec.get("slot") == 3 and rec.get("carried_from") == SHA_OLD, str(rec))
	ok("carry_origin_kept", rec.get("origin") == src.get("origin"))
	ok("carry_source_untouched", _same_for(before, snapshot(d), SHA_OLD))
	ok("carry_unknown_slot", st.carry(SHA_OLD, SHA_NEW, 5) == "unknown_slot")
	ok("carry_bad_request", st.carry(SHA_OLD, SHA_OLD, 3) == "bad_request" and st.carry("zz", SHA_NEW, 3) == "bad_request" and st.carry(SHA_OLD, SHA_NEW, 7) == "bad_request")
	st.create(SHA_NEW, SlotStore.KIND_TOGETHER, 6)
	st.update(SHA_NEW, 6, {"preset": "keep"})
	_put(lib.save_path(SHA_NEW, 6), _sav(66))
	st.create(SHA_OLD, SlotStore.KIND_ALONE, 6)
	ok("carry_has_game_refused", st.carry(SHA_OLD, SHA_NEW, 6) == "has_game" and st.get_slot(SHA_NEW, 6).get("preset") == "keep")
	ok("carry_replaces_empty_configured", st.carry(SHA_OLD, SHA_NEW, 3) == "" and st.get_slot(SHA_NEW, 3).get("preset") == "p")


# Only the files of game `sha` (the carry reads the source; the new game's files change)
func _same_for(a: Dictionary, b: Dictionary, sha: String) -> bool:
	for k in a:
		if sha in k and b.get(k) != a[k]:
			return false
	for k in b:
		if sha in k and not a.has(k):
			return false
	return true


func roundtrip() -> void:
	var a := played()
	ok("rt_slot4_made", a.made.get("slot") == 4, str(a.made))
	var built: Dictionary = a.b.build()
	ok("rt_built", built.has("path"), str(built))
	var rd: Dictionary = a.b.read_zip(built.path)
	var names: Array = rd.files.keys()
	ok("rt_format3", rd.manifest.format == 3 and rd.manifest.slot == 4, str(rd.manifest.get("format")))
	ok("rt_holds_every_slot", names.has("saves/%s.sav" % SHA) and names.has("saves/%s.solo.sav" % SHA) and names.has("saves/%s.s4.sav" % SHA)
		and names.has("saves/%s.slots.json" % SHA) and names.has("checkpoints/%s/one.ss" % SHA) and names.has("checkpoints/%s.s4/s4-1.ss" % SHA)
		and names.has("checkpoints/%s.s4/index.json" % SHA) and names.has("portal.cfg"), str(names))
	var slots_in_manifest := {}
	for f in rd.manifest.files:
		if f.has("slot"):
			slots_in_manifest[int(f.slot)] = true
	ok("rt_manifest_slots", slots_in_manifest.has(1) and slots_in_manifest.has(2) and slots_in_manifest.has(4) and not slots_in_manifest.has(3))
	ok("rt_never_a_rom", not names.any(func(n): return n.ends_with(".gba")))
	# the empty device
	var b := device("empty")
	var plan: Dictionary = b.b.plan_restore(built.path)
	ok("rt_plan", plan.get("ok") == true and plan.format == 3 and plan.has_sidecar and plan.has_personal and plan.slots.keys().size() == 3 and plan.conflicts.is_empty(), str(plan.get("error", plan.get("slots"))))
	ok("rt_plan_slot4", plan.slots.get(4, {}).get("has_save") == true and plan.slots[4].checkpoints == 1 and plan.slots[4].record and plan.slots[4].kind == "alone" and plan.slots[4].restore and not plan.slots[4].on_device)
	ok("rt_plan_legacy_keys", plan.has_save and plan.has_save_alone and plan.checkpoints == 1 and plan.checkpoints_alone == 0)
	var lines: Array = b.b.restore_lines(plan)
	ok("rt_lines", lines.size() == 6 and lines.any(func(l): return str(l).begins_with("Slot 4")), str(lines))
	var res: Dictionary = b.b.apply_restore(plan)
	ok("rt_applied", res.has("backup") and res.slots == [1, 2, 4], str(res))
	var sa: Dictionary = snapshot(a)
	var sb: Dictionary = snapshot(b)
	ok("rt_byte_identical", sa == sb, "only A: %s, only B: %s, differ: %s" % [_only(sa, sb), _only(sb, sa), _diff(sa, sb)])
	var cfg := ConfigFile.new()
	cfg.load(b.b.config_path)
	ok("rt_personal", cfg.get_value("personal", "own_text_speed", "") == "fast" and cfg.get_value("personal", "own_autorun", false) == true)
	var rec: Dictionary = b.st.get_slot(SHA, 4, cfg)
	ok("rt_record_reads", rec.get("kind") == "alone" and rec.get("profile") == "mine" and rec.settings.get("exp") == "half" and rec.settings.get("rnd_seed") == 9, str(rec))
	# the undo
	var u: Dictionary = b.b.undo_last()
	ok("rt_undo", u.has("cfg") and u.cfg == true and snapshot(b).is_empty(), str(snapshot(b)))
	# the second restore, then a second device restoring on top: idempotent bytes
	var plan2: Dictionary = b.b.plan_restore(built.path)
	b.b.apply_restore(plan2)
	var plan3: Dictionary = b.b.plan_restore(built.path)
	ok("rt_again_no_conflict", plan3.conflicts.is_empty() and plan3.slots[1].differs == false and plan3.slots[4].differs == false)
	b.b.apply_restore(plan3)
	ok("rt_again_identical", snapshot(a) == snapshot(b))
	# a bundle of the restored device is the same set of files
	var rebuilt: Dictionary = b.b.build()
	var rd2: Dictionary = b.b.read_zip(rebuilt.path)
	var same := true
	for p in rd.files:
		if p != "crash.txt" and p != "manifest.json" and rd2.files.get(p) != rd.files[p]:
			same = false
	ok("rt_rebuilt_same_files", same and rd2.files.size() == rd.files.size())


func _only(a: Dictionary, b: Dictionary) -> Array:
	return a.keys().filter(func(k): return not b.has(k))


func _diff(a: Dictionary, b: Dictionary) -> Array:
	return a.keys().filter(func(k): return b.has(k) and b[k] != a[k])


func conflict() -> void:
	var a := played()
	var built: Dictionary = a.b.build()
	# device C: a different game in slot 4, a game in slot 3 the bundle does not hold (and its record), a configured empty slot 5
	var c := device("conflict")
	var lib: RomLibrary = c.lib
	c.st.create(SHA, SlotStore.KIND_ALONE, 4, {"exp": "double"}, {"profile": "theirs"})
	c.st.create(SHA, SlotStore.KIND_TOGETHER, 3, {}, {"preset": "three"})
	c.st.create(SHA, SlotStore.KIND_ALONE, 5, {}, {"preset": "five"})
	_put(lib.save_path(SHA, 4), _sav(444))
	_put(lib.save_path(SHA, 3), _sav(333))
	var before := snapshot(c)
	var plan: Dictionary = c.b.plan_restore(built.path)
	ok("cf_conflicts_named", plan.conflicts == [4] and plan.slots[4].differs and plan.slots[4].on_device and not plan.slots.has(3) and not plan.slots.has(5), str(plan.get("conflicts")))
	ok("cf_planning_changes_nothing", snapshot(c) == before)
	# keep_existing: slot 4 stays, 1 and 2 come
	var keep: Dictionary = c.b.plan_restore(built.path, {"keep_existing": true})
	ok("cf_keep_existing", keep.slots[4].restore == false and keep.slots[1].restore and keep.slots[2].restore and keep.conflicts == [4])
	var kr: Dictionary = c.b.apply_restore(keep)
	var after_keep := snapshot(c)
	ok("cf_keep_applied", kr.slots == [1, 2] and after_keep.get("saves/%s.s4.sav" % SHA) == before.get("saves/%s.s4.sav" % SHA)
		and after_keep.get("saves/%s.s3.sav" % SHA) == before.get("saves/%s.s3.sav" % SHA) and after_keep.has("saves/%s.sav" % SHA), str(kr))
	ok("cf_keep_records", c.st.get_slot(SHA, 4).get("profile") == "theirs" and c.st.get_slot(SHA, 3).get("preset") == "three" and c.st.get_slot(SHA, 5).get("preset") == "five"
		and c.st.exists(SHA, 1) and c.st.exists(SHA, 2))
	ok("cf_keep_cfg_has_personal", ConfigFile.new().load(c.b.config_path) == OK)
	# undo brings back the sidecar as it was
	c.b.undo_last()
	var after_undo := snapshot(c)
	ok("cf_undo", after_undo.has("saves/%s.slots.json" % SHA) and after_undo.get("saves/%s.s4.sav" % SHA) == before.get("saves/%s.s4.sav" % SHA)
		and after_undo.get("saves/%s.slots.json" % SHA) == before.get("saves/%s.slots.json" % SHA) and not after_undo.has("saves/%s.sav" % SHA), "%s" % [_diff(before, after_undo)])
	# explicit slots
	var only: Dictionary = c.b.plan_restore(built.path, {"slots": [4]})
	ok("cf_only_slots", only.slots[4].restore and not only.slots[1].restore and not only.slots[2].restore and not only.has_save and not only.has_save_alone)
	c.b.apply_restore(only)
	var rec4: Dictionary = c.st.get_slot(SHA, 4)
	ok("cf_only_applied", FileAccess.get_sha256(lib.save_path(SHA, 4)) == FileAccess.get_sha256(a.lib.save_path(SHA, 4)) and rec4.get("profile") == "mine"
		and c.st.get_slot(SHA, 3).get("preset") == "three" and not FileAccess.file_exists(lib.save_path(SHA, 1)))
	ok("cf_replaced_is_backed_up", c.b.latest_backup() != "")
	c.b.undo_last()
	ok("cf_undo_again", snapshot(c) == before, str(_diff(before, snapshot(c))))
	# a bundle record for a slot that holds a started run here never lands on it (the run keeps its own)
	var d := device("record_only")
	d.st.create(SHA, SlotStore.KIND_TOGETHER, 1, {}, {"preset": "mine_here"})
	_put(d.lib.save_path(SHA, 1), _sav(11))
	var bundle_only := _bundle_with(d, {"saves/%s.slots.json" % SHA: _text(JSON.stringify({"format": 1, "sha1": SHA, "slots": {"1": {"slot": 1, "kind": "together", "preset": "bundle"}}}))}, 3)
	var pl: Dictionary = d.b.plan_restore(bundle_only)
	ok("cf_record_alone_never_overwrites_a_run", pl.get("ok") == true and pl.slots.get(1, {}).get("restore") == false, str(pl.get("slots")))


# A ReportBundle whose undo record cannot be written: a folder sits where its temporary file goes
class NoUndoRecord extends "res://report_bundle.gd":
	func _new_backup() -> String:
		var path := super._new_backup()
		DirAccess.make_dir_recursive_absolute(path.path_join("undo.json" + preload("res://seats.gd").tmp_suffix()))
		return path


# Disk trouble. A backup that cannot be completed aborts the restore with nothing touched; a restore or an undo that cannot write
# keeps the backup, so that the undo can be asked again. A folder where a temporary file goes stands for the full disk.
func disk_fails() -> void:
	var a := played()
	var built: Dictionary = a.b.build()
	var tmp: String = preload("res://seats.gd").tmp_suffix()
	var d := device("disk")
	var lib: RomLibrary = d.lib
	var cp: String = lib.checkpoints_path(SHA)
	_put(lib.save_path(SHA), _sav(70))
	_put(cp.path_join("index.json"), _text('{"slots":["mine"]}'))
	_put(cp.path_join("mine.ss"), _text("my state"))
	_put(d.b.config_path, _text('[portal]\nlang="en"\n'))
	var before := snapshot(d)
	var plan: Dictionary = d.b.plan_restore(built.path)
	for unreadable: String in [cp.path_join("mine.ss"), d.b.config_path, lib.save_path(SHA)]:
		FileAccess.set_unix_permissions(unreadable, 0)
		var r: Dictionary = d.b.apply_restore(plan)
		FileAccess.set_unix_permissions(unreadable, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
		ok("disk_backup_failure_aborts_" + unreadable.get_file().get_extension(), r.has("error") and not r.has("backup") and snapshot(d) == before and d.b.latest_backup() == ""
			and DirAccess.get_directories_at(d.b.backups_dir).is_empty(), "%s %s" % [r, _diff(before, snapshot(d))])
	var broken := NoUndoRecord.new(lib, d.hl)
	for k in ["config_path", "selected", "reports_dir", "backups_dir", "platform", "clock"]:
		broken.set(k, d.b.get(k))
	var nr: Dictionary = broken.apply_restore(plan)
	ok("disk_undo_record_failure_aborts", nr.has("error") and not nr.has("backup") and snapshot(d) == before, str(nr))
	# a restore that stops partway keeps its backup
	DirAccess.make_dir_recursive_absolute(d.b.config_path + tmp)
	var half: Dictionary = d.b.apply_restore(plan)
	ok("disk_restore_stops_with_a_backup", half.has("error") and half.get("backup", "") == d.b.latest_backup() and snapshot(d) != before, str(half))
	DirAccess.remove_absolute(d.b.config_path + tmp)
	# an undo that cannot write keeps the backup and says so, at each kind of file
	for dest: String in [lib.save_path(SHA), cp.path_join("mine.ss"), d.b.config_path]:
		DirAccess.make_dir_recursive_absolute(dest + tmp)
		var u: Dictionary = d.b.undo_last()
		DirAccess.remove_absolute(dest + tmp)
		ok("disk_undo_failure_keeps_backup_" + dest.get_file().get_extension(), u.has("error") and d.b.latest_backup() == half.backup
			and FileAccess.get_file_as_string(d.b.backups_dir.path_join(half.backup).path_join("checkpoints/mine.ss")) == "my state", str(u))
	# an unreadable copy in the backup: nothing is written and nothing removed
	var kept: String = d.b.backups_dir.path_join(half.backup).path_join("checkpoints/mine.ss")
	var mid := snapshot(d)
	FileAccess.set_unix_permissions(kept, 0)
	var ur: Dictionary = d.b.undo_last()
	FileAccess.set_unix_permissions(kept, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	ok("disk_undo_unreadable_copy_touches_nothing", ur.has("error") and snapshot(d) == mid and d.b.latest_backup() == half.backup, str(ur))
	var last: Dictionary = d.b.undo_last()
	ok("disk_undo_when_room_again", not last.has("error") and snapshot(d) == before and d.b.latest_backup() == "", "%s %s %s" % [last, _diff(before, snapshot(d)), _only(snapshot(d), before)])


# A bundle zip written by hand (the other formats, or a hand-made file set): path -> bytes, plus the manifest's format
func _bundle_with(d: Dictionary, files: Dictionary, format: int) -> String:
	var list: Array = []
	for p in files:
		list.append({"path": p, "sha1": RomLibrary.sha1_of(files[p]), "bytes": files[p].size()})
	var manifest := {"format": format, "build": 1, "build_hash": "x", "platform": "linux", "lang": "es", "time": "2026-11-03T12:00:00Z",
		"rom": {"id": "BPEE", "sha1": SHA, "base_sha1": SHA, "hack": null, "patch_sha1": null}, "slot": 1, "files": list}
	seq += 1
	var path: String = d.base.path_join("hand_%d.zip" % seq)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var z := ZIPPacker.new()
	z.open(path)
	z.start_file("manifest.json")
	z.write_file(JSON.stringify(manifest).to_utf8_buffer())
	z.close_file()
	for p in files:
		z.start_file(p)
		z.write_file(files[p])
		z.close_file()
	z.close()
	return path


func format2() -> void:
	var d := device("fmt2")
	var lib: RomLibrary = d.lib
	# slots 3 and 4 and a sidecar are already here; the FORMAT 2 bundle (no sidecar, slots 1 and 2 only) must not disturb them
	d.st.create(SHA, SlotStore.KIND_TOGETHER, 3, {}, {"preset": "three"})
	d.st.create(SHA, SlotStore.KIND_ALONE, 4, {}, {"preset": "four"})
	_put(lib.save_path(SHA, 3), _sav(30))
	_put(lib.save_path(SHA, 4), _sav(40))
	var cfg := ConfigFile.new()
	cfg.set_value("settings", "capture", "one")
	cfg.set_value("settings_solo", "lives", 3)
	Portal.save_cfg(cfg, d.b.config_path)
	var sav1 := _sav(101)
	var sav2 := _sav(102)
	var files := {
		"saves/%s.sav" % SHA: sav1,
		"saves/%s.solo.sav" % SHA: sav2,
		"checkpoints/%s/index.json" % SHA: _text('{"slots":[1]}'),
		"checkpoints/%s/one.ss" % SHA: PackedByteArray([9, 9]),
		"portal.cfg": FileAccess.get_file_as_bytes(d.b.config_path),
		"crash.txt": _text("Build: 1\n"),
	}
	var path := _bundle_with(d, files, 2)
	var before := snapshot(d)
	var r: Dictionary = d.b.read_zip(path)
	ok("f2_reads", not r.has("error") and r.manifest.format == 2, str(r.get("error")))
	var plan: Dictionary = d.b.plan_restore(path)
	ok("f2_plan", plan.get("ok") == true and plan.format == 2 and not plan.has_sidecar and plan.slots.keys().size() == 2 and plan.slots.has(1) and plan.slots.has(2)
		and plan.has_save and plan.has_save_alone and plan.checkpoints == 1 and plan.conflicts.is_empty(), str(plan.get("error", plan.get("slots"))))
	var lines: Array = d.b.restore_lines(plan)
	ok("f2_lines_unchanged", lines == ["Together: the save of %s." % plan.name, "Together: checkpoints of %s: 1." % plan.name, "Alone: the save of %s." % plan.name, "Your settings."], str(lines))
	var res: Dictionary = d.b.apply_restore(plan)
	ok("f2_applied", res.has("backup") and res.slots == [1, 2], str(res))
	var after := snapshot(d)
	ok("f2_slots_1_2_written", after.get("saves/%s.sav" % SHA) == _sha256(sav1) and after.get("saves/%s.solo.sav" % SHA) == _sha256(sav2))
	ok("f2_slots_3_4_untouched", after.get("saves/%s.s3.sav" % SHA) == before.get("saves/%s.s3.sav" % SHA) and after.get("saves/%s.s4.sav" % SHA) == before.get("saves/%s.s4.sav" % SHA))
	ok("f2_records_3_4_kept", d.st.get_slot(SHA, 3).get("preset") == "three" and d.st.get_slot(SHA, 4).get("preset") == "four")
	var c2 := ConfigFile.new()
	c2.load(d.b.config_path)
	ok("f2_records_1_2_from_cfg", d.st.get_slot(SHA, 1, c2).get("kind") == "together" and d.st.get_slot(SHA, 2, c2).get("kind") == "alone")
	d.b.undo_last()
	ok("f2_undo", snapshot(d) == before, str(_diff(before, snapshot(d))))
	# a bundle of a newer format is still refused
	var newer := _bundle_with(d, {}, 4)
	ok("f2_newer_refused", d.b.read_zip(newer).has("error"))
	# the single .sav import takes slots 1 to 6 now
	var imp: String = d.base.path_join("elsewhere.sav")
	_put(imp, _sav(777))
	var p5: Dictionary = d.b.plan_sav(imp, 5)
	ok("f2_import_sav_slot5", p5.get("ok") == true and p5.slot == 5 and d.b.plan_sav(imp, 7).has("error"))
	d.b.apply_sav(p5)
	ok("f2_import_sav_written", FileAccess.get_sha256(lib.save_path(SHA, 5)) == FileAccess.get_sha256(imp))
	d.b.undo_last()
	ok("f2_import_sav_undone", not FileAccess.file_exists(lib.save_path(SHA, 5)))
	# slot-leftovers: the import records the kind in the slot's record, never implied by the number
	var rec_before: Dictionary = d.st.get_slot(SHA, 3)
	var before_imp := snapshot(d)
	var p6: Dictionary = d.b.plan_sav(imp, 6, "alone")
	ok("imp_kind_plan_new_slot_as_alone", p6.get("ok") == true and p6.kind == "alone" and p6.new_record == true and d.st.get_slot(SHA, 6).is_empty(), str(p6))
	ok("imp_kind_plan_changes_nothing", snapshot(d) == before_imp)
	d.b.apply_sav(p6)
	var r6: Dictionary = d.st.get_slot(SHA, 6)
	ok("imp_kind_slot_6_records_alone", r6.get("kind") == "alone" and r6.get("origin") == "imported" and FileAccess.get_sha256(lib.save_path(SHA, 6)) == FileAccess.get_sha256(imp), str(r6))
	ok("imp_kind_alone_record_reads_alone", d.st.list(SHA)[5].kind == "alone" and d.st.list(SHA)[5].has_game)
	d.b.undo_last()
	ok("imp_kind_undo_takes_save_and_record_away", snapshot(d) == before_imp and d.st.get_slot(SHA, 6).is_empty(), str(_diff(before_imp, snapshot(d))))
	# place 1 as alone and place 2 as together: the opposite of the old numbers, kept in the record
	var fresh := device("imp")
	var p1: Dictionary = fresh.b.plan_sav(imp, 1, "alone")
	fresh.b.apply_sav(p1)
	var p2: Dictionary = fresh.b.plan_sav(imp, 2, "together")
	fresh.b.apply_sav(p2)
	ok("imp_kind_place_1_alone_place_2_together", fresh.st.get_slot(SHA, 1).kind == "alone" and fresh.st.get_slot(SHA, 2).kind == "together", str([fresh.st.get_slot(SHA, 1).kind, fresh.st.get_slot(SHA, 2).kind]))
	# the legacy number is only the answer of a caller that names no kind and a slot with no record
	ok("imp_kind_legacy_fallback_by_number", fresh.b.plan_sav(imp, 4).kind == "together" and fresh.b.plan_sav(imp, 4, "bogus").kind == "together")
	var lg := device("imp")
	ok("imp_kind_legacy_slot_2_alone", lg.b.plan_sav(imp, 2).kind == "alone" and lg.b.plan_sav(imp, 1).kind == "together")
	# a slot that has a record keeps its kind whatever is asked, and its record is not rewritten
	var p3: Dictionary = d.b.plan_sav(imp, 3, "alone")
	ok("imp_kind_record_wins", p3.kind == rec_before.kind and p3.new_record == false, str([p3.kind, rec_before.kind]))
	d.b.apply_sav(p3)
	ok("imp_kind_existing_record_untouched", d.st.get_slot(SHA, 3) == rec_before)
	d.b.undo_last()
	# the dialog's rows: the free place a new game of a kind takes
	ok("imp_kind_free_slot_for_the_dialog", fresh.b.free_slot("together") == 3 and fresh.b.free_slot("alone") == 3 and fresh.b.slot_rows().size() == 6)


func _sha256(b: PackedByteArray) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(b)
	return h.finish().hex_encode()


func d40() -> void:
	var d := device("d40", false)
	var lib: RomLibrary = d.lib
	var st: SlotStore = d.st
	var hl: HackLibrary = d.hl
	st.create(SHA_OLD, SlotStore.KIND_TOGETHER, 1, {"exp": "half"}, {"preset": "a"})
	st.create(SHA_OLD, SlotStore.KIND_ALONE, 3, {"exp": "double"}, {"preset": "b"})
	st.create(SHA_OLD, SlotStore.KIND_ALONE, 5, {}, {"preset": "c"})
	for n in [1, 3, 5]:
		_put(lib.save_path(SHA_OLD, n), _sav(1000 + n))
	# the new image already started slot 5: that slot is skipped whole
	_put(lib.save_path(SHA_NEW, 5), _sav(5))
	var keep5 := FileAccess.get_sha256(lib.save_path(SHA_NEW, 5))
	var res: Dictionary = hl.carry_save(lib, SHA_OLD, SHA_NEW)
	ok("d40_ok", res.get("ok") == true and res.carried == [1, 3] and res.slots == 2 and res.records == 2, str(res))
	ok("d40_files", FileAccess.get_sha256(lib.save_path(SHA_NEW, 1)) == FileAccess.get_sha256(lib.save_path(SHA_OLD, 1))
		and FileAccess.get_sha256(lib.save_path(SHA_NEW, 3)) == FileAccess.get_sha256(lib.save_path(SHA_OLD, 3)) and FileAccess.get_sha256(lib.save_path(SHA_NEW, 5)) == keep5)
	ok("d40_records_follow", st.get_slot(SHA_NEW, 1).get("preset") == "a" and st.get_slot(SHA_NEW, 3).get("preset") == "b" and st.get_slot(SHA_NEW, 3).settings.get("exp") == "double"
		and st.get_slot(SHA_NEW, 3).get("kind") == "alone" and st.get_slot(SHA_NEW, 5).get("preset") != "c") # slot 5 was refused: whatever record it has (adopted from its own file) is not the old game's
	ok("d40_backups", FileAccess.file_exists(lib.save_path(SHA_OLD, 1) + ".bak") and FileAccess.file_exists(lib.save_path(SHA_OLD, 3) + ".bak") and FileAccess.file_exists(lib.save_path(SHA_OLD, 5) + ".bak"))
	ok("d40_old_untouched", st.get_slot(SHA_OLD, 3).get("preset") == "b" and FileAccess.file_exists(lib.save_path(SHA_OLD, 5)))
	var none := hl.carry_save(lib, SHA_NEW, "c".repeat(40)) # slot 1, 3 and 5 of SHA_NEW (5 is a game without record)
	ok("d40_game_without_record", none.get("ok") == true and none.carried == [1, 3, 5], str(none))


func d41() -> void:
	var d := device("d41")
	var lib: RomLibrary = d.lib
	var st: SlotStore = d.st
	ok("d41_nothing_without_a_game", SlotCopy.offer(st, lib, SHA).is_empty())
	# the pair's game sits in slot 3 (a together slot), nothing alone started
	st.create(SHA, SlotStore.KIND_TOGETHER, 3, {"exp": "half"}, {"preset": "pair"})
	_put(lib.save_path(SHA, 3), _sav(3))
	var o := SlotCopy.offer(st, lib, SHA)
	ok("d41_offer_by_kind", o.get("from") == 3 and o.get("to") == 2, str(o))
	ok("d41_apply", SlotCopy.apply(st, lib, SHA, o) == "")
	ok("d41_save_copied", FileAccess.get_sha256(lib.save_path(SHA, 2)) == FileAccess.get_sha256(lib.save_path(SHA, 3)))
	var rec: Dictionary = st.get_slot(SHA, 2)
	ok("d41_record_alone", rec.get("kind") == "alone" and rec.settings.get("exp") == "half" and rec.get("preset") == "pair", str(rec))
	ok("d41_source_untouched", st.get_slot(SHA, 3).get("kind") == "together" and FileAccess.file_exists(lib.save_path(SHA, 3)))
	ok("d41_no_second_offer", SlotCopy.offer(st, lib, SHA).is_empty())
	ok("d41_apply_refuses_a_started_slot", SlotCopy.apply(st, lib, SHA, o) == "has_game")
	# slot 1 and slot 3 together: the one saved last wins; slot 2 is taken by a together slot, so the alone copy goes to the next free number
	var e := device("d41b")
	e.st.create(SHA, SlotStore.KIND_TOGETHER, 1, {}, {})
	e.st.create(SHA, SlotStore.KIND_TOGETHER, 2, {}, {}) # a together slot in the number alone usually takes
	e.st.create(SHA, SlotStore.KIND_TOGETHER, 4, {}, {})
	_put(e.lib.save_path(SHA, 1), _sav(1))
	_put(e.lib.save_path(SHA, 4), _sav(4))
	var newer := FileAccess.get_modified_time(e.lib.save_path(SHA, 1))
	var o2 := SlotCopy.offer(e.st, e.lib, SHA)
	ok("d41_free_alone_number", o2.get("to") == 3 and (o2.get("from") == 1 or o2.get("from") == 4) and newer > 0, str(o2))
	ok("d41_apply_creates_alone_slot_3", SlotCopy.apply(e.st, e.lib, SHA, o2) == "" and e.st.get_slot(SHA, 3).get("kind") == "alone" and FileAccess.file_exists(e.lib.save_path(SHA, 3)))
	# a started alone slot (any number) ends the offer
	var f := device("d41c")
	f.st.create(SHA, SlotStore.KIND_TOGETHER, 1)
	_put(f.lib.save_path(SHA, 1), _sav(1))
	f.st.create(SHA, SlotStore.KIND_ALONE, 5)
	_put(f.lib.save_path(SHA, 5), _sav(5))
	ok("d41_started_alone_slot_ends_it", SlotCopy.offer(f.st, f.lib, SHA).is_empty())
	# a configured, empty alone slot is the target
	var g := device("d41d")
	g.st.create(SHA, SlotStore.KIND_TOGETHER, 1, {}, {"preset": "pair"})
	g.st.create(SHA, SlotStore.KIND_ALONE, 6, {}, {"preset": "mine"})
	_put(g.lib.save_path(SHA, 1), _sav(1))
	var o3 := SlotCopy.offer(g.st, g.lib, SHA)
	ok("d41_configured_empty_alone", o3.get("to") == 6 and o3.get("from") == 1, str(o3))
	ok("d41_apply_updates_record", SlotCopy.apply(g.st, g.lib, SHA, o3) == "" and g.st.get_slot(SHA, 6).get("kind") == "alone" and g.st.get_slot(SHA, 6).get("preset") == "pair")
	ok("d41_bad_plans", SlotCopy.apply(g.st, g.lib, SHA, {"from": 1, "to": 1}) == "bad_request" and SlotCopy.apply(g.st, g.lib, SHA, {"from": 4, "to": 5}) == "nothing"
		and SlotCopy.apply(g.st, g.lib, "zz", {"from": 1, "to": 2}) == "bad_request")


## The find words (join_game.gd) let a removed player find the host again: no report carries one, and a restore keeps this device's own
func find_words() -> void:
	var word := "0a1b2c3d"
	var cfg := ConfigFile.new()
	cfg.set_value("portal", "find_words", {"11112222": word, "33334444": "4d5e6f70"})
	cfg.set_value("portal", "lang", "pt")
	var mine := cfg.encode_to_text()
	var sent := ReportBundle.without_secrets(_text(mine)).get_string_from_utf8()
	ok("no_find_word_in_a_report", mine.contains(word) and not sent.contains(word) and not sent.contains("4d5e6f70"), sent)
	var read := ConfigFile.new()
	ok("the_rest_still_reads", read.parse(sent) == OK and read.get_value("portal", "lang") == "pt" and read.get_value("portal", "find_words") == {}, sent)
	ok("nor_from_a_cut_file", not ReportBundle.without_secrets(_text(mine.left(mine.find("4d5e6f70") + 8))).get_string_from_utf8().contains(word))
	var plain := _text("[portal]\nlang=\"pt\"\nfind_words={}\n")
	ok("without_one_byte_for_byte", ReportBundle.without_secrets(plain) == plain)
	var report := ReportBundle.new()
	report.config_path = ROOT.path_join("words.cfg")
	_put(report.config_path, _text(mine))
	var back := ConfigFile.new()
	ok("a_restore_keeps_this_device_s_words", back.parse(report._keeping_secrets(_text(sent)).get_string_from_utf8()) == OK
		and back.get_value("portal", "find_words") == cfg.get_value("portal", "find_words") and not back.has_section("friends"))
