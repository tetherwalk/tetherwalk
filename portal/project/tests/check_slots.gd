# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const BetaScope := preload("res://beta_scope.gd")

const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")
const Settings := preload("res://settings.gd")
const SlotScreen := preload("res://slot_screen.gd")
const SlotCopy := preload("res://slot_copy.gd")

const ROOT := "user://g1_slot_check"
const SHA_A := "f3ae088181bf583e55daf962a92bb46f4f1d07b7" # a game with both slots and their checkpoints
const SHA_B := "964f951a0fdaf209e4ea1344883ef0d557bb3a80" # a hack with only the pair's slot
const SHA_C := "b4776b82a4c7915d0fadeaa27e013523f99dfd94" # a game with only the own slot and no cfg section for it

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("G1 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	BetaScope.active = false # this check covers what the code keeps, not the public release's offer (BetaScope; the offer is pinned in ui/check_ui_core.gd beta_scope_checks)
	_wipe(ROOT)
	paths()
	migration()
	store()
	any_kind()
	save_safety()
	get_back()
	free_if_unplayed()
	damaged_offer()
	cut_index()
	_wipe(ROOT)
	print("G1 done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func _wipe(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_wipe(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)


func _lib(name: String) -> RomLibrary:
	var lib := RomLibrary.new()
	lib.saves_dir = ROOT.path_join(name).path_join("saves")
	lib.checkpoints_dir = ROOT.path_join(name).path_join("checkpoints")
	lib.backups_dir = ROOT.path_join(name).path_join("save_backups")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	return lib


# A 128 KiB flash image with the Emerald signature in its first sector, the rest seeded noise: it holds a "saved game" and has its own bytes
func _sav(seed_: int, signed := true) -> PackedByteArray:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var b := PackedByteArray()
	b.resize(0x20000)
	for i in b.size():
		b[i] = rng.randi() & 0xFF
	if signed:
		b.encode_u32(0xFF8, 0x08012025)
	return b


# A save whose newest copy is complete: 14 signed sectors with one counter, section 0 with its checksum
func _whole_sav(seed_: int) -> PackedByteArray:
	var d := PackedByteArray()
	d.resize(0x20000)
	for id in 14:
		var at: int = id * 0x1000
		d.encode_u32(at, seed_)
		var sum := seed_ & 0xFFFFFFFF
		d.encode_u16(at + 0xFF4, id)
		d.encode_u16(at + 0xFF6, ((sum >> 16) + sum) & 0xFFFF)
		d.encode_u32(at + 0xFF8, 0x08012025)
		d.encode_u32(at + 0xFFC, 7)
	return d


func _put(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


# Everything a slot holds: its save, its checkpoints and the store's sidecar (what a failed restore must leave as it was)
func _slot_state(lib: RomLibrary, sha: String, n: int) -> Dictionary:
	var cp := lib.checkpoints_path(sha, n)
	return {"save": FileAccess.get_file_as_bytes(lib.save_path(sha, n)) if FileAccess.file_exists(lib.save_path(sha, n)) else PackedByteArray(),
		"cp": _snapshot(cp) if DirAccess.dir_exists_absolute(cp) else {},
		"sidecar": FileAccess.get_file_as_string(lib.saves_dir.path_join(sha + ".slots.json"))}


# What is offered before a game starts on a save that no longer reads (rom_library.gd damaged_save_offer)
func damaged_offer() -> void:
	var lib := _lib("offer")
	var sha := SHA_A
	var save := lib.save_path(sha, 1)
	var dir := lib.slot_backups_dir(sha, 1)
	var zeros := PackedByteArray()
	zeros.resize(0x20000)
	var blank := zeros.duplicate()
	blank.fill(0xFF)
	ok("do_no_save_file", lib.damaged_save_offer(sha, 1) == "")
	_put(save, zeros)
	ok("do_no_copy_at_all", lib.damaged_save_offer(sha, 1) == "")
	_put(dir.path_join("100-0.sav"), _whole_sav(1))
	_put(dir.path_join("200-0.sav"), _whole_sav(2))
	_put(dir.path_join("300-0.sav"), _sav(3)) # newer, but not complete
	ok("do_zero_filled_offers_the_newest_complete", lib.damaged_save_offer(sha, 1) == "200-0.sav", lib.damaged_save_offer(sha, 1))
	_put(save, PackedByteArray())
	ok("do_zero_length_is_damaged", lib.damaged_save_offer(sha, 1) == "200-0.sav")
	_put(save, _whole_sav(9).slice(0, 0x6000)) # the write was cut
	ok("do_cut_write_is_damaged", lib.damaged_save_offer(sha, 1) == "200-0.sav")
	FileAccess.set_unix_permissions(save, 0) # held by another program or closed to this one: nothing says it is damaged
	if FileAccess.open(save, FileAccess.READ) == null:
		ok("do_unreadable_save_is_not_damaged", lib.damaged_save_offer(sha, 1) == "", lib.damaged_save_offer(sha, 1))
	FileAccess.set_unix_permissions(save, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	DirAccess.make_dir_recursive_absolute(dir.path_join("deleted-0000000400-00")) # New game: the file starts blank again
	_put(save, blank)
	ok("do_blank_save_after_new_game_is_not", lib.damaged_save_offer(sha, 1) == "")
	DirAccess.remove_absolute(dir.path_join("deleted-0000000400-00"))
	var half := _whole_sav(9) # one complete copy of the two; the other was cut
	for i in range(14 * 0x1000, 20 * 0x1000):
		half[i] = 0x5A
	_put(save, half)
	ok("do_one_good_half_is_not", lib.damaged_save_offer(sha, 1) == "")
	var hack := _whole_sav(9) # a CFRU save: two sectors summed over their own sizes, with bytes past them
	for pair: Array in [[4, 0xD98], [13, 0x450]]:
		hack[pair[0] * 0x1000 + pair[1] + 8] = 0x77
	_put(save, hack)
	ok("do_hack_sector_sizes_are_not", lib.damaged_save_offer(sha, 1) == "")
	var both := _whole_sav(9) # one sector of each copy half written: signed and numbered, its sum no longer right
	var second := _whole_sav(10)
	for i in 14 * 0x1000:
		both[14 * 0x1000 + i] = second[i]
	both[5 * 0x1000 + 40] = 0x5A
	_put(save, both)
	ok("do_one_bad_sector_in_one_copy_is_not", lib.damaged_save_offer(sha, 1) == "")
	both[(14 + 7) * 0x1000 + 40] = 0x5A
	_put(save, both)
	ok("do_a_bad_sector_in_each_copy_is_damaged", lib.damaged_save_offer(sha, 1) == "200-0.sav", lib.damaged_save_offer(sha, 1))
	_put(save, blank) # the copies are of a game that was never deleted: the file was wiped under it
	ok("do_wiped_save_is_offered", lib.damaged_save_offer(sha, 1) == "200-0.sav", lib.damaged_save_offer(sha, 1))
	var u := _lib("offer_unknown") # a format SavePeek does not read: its copies are never complete
	_put(u.save_path(sha, 1), _sav(4))
	_put(u.slot_backups_dir(sha, 1).path_join("100-0.sav"), _sav(5))
	ok("do_unknown_format_is_not", u.damaged_save_offer(sha, 1) == "")


# The checkpoint index after a cut at each step of its write (lua/lib/checkpoint.lua Store:flush): the app reads a whole one
func cut_index() -> void:
	var cp := preload("res://cp_index.gd")
	var before := JSON.stringify({"v": 1, "pairs": {"0000abcd": {"seq": 1}}}).to_utf8_buffer()
	var after := JSON.stringify({"v": 1, "pairs": {"0000abcd": {"seq": 2}}}).to_utf8_buffer()
	var cases := {"in_the_new_file": [{"index.json": before, "index.json.tmp": after.slice(0, after.size() / 2)}, 1],
		"between_the_renames": [{"index.json.tmp": after, "index.json.bak": before}, 2],
		"after_both": [{"index.json": after, "index.json.bak": before}, 2],
		"with_only_the_old_one_whole": [{"index.json.tmp": after.slice(0, 5), "index.json.bak": before}, 1]}
	for name: String in cases:
		var dir: String = _lib("cut_index_" + name).saves_dir
		for f: String in cases[name][0]:
			_put(dir.path_join(f), cases[name][0][f])
		var seq: int = int(cp.read(dir).get("pairs", {}).get("0000abcd", {}).get("seq", 0))
		ok("ci_" + name, seq == cases[name][1], str(seq))


# Getting a save back (slot_store.gd restore_deleted / restore_backup)
func get_back() -> void:
	var sha := SHA_A
	var lib := _lib("back")
	var st := SlotStore.new(lib)
	st.create(sha, SlotStore.KIND_ALONE, 3, {"trainer_level": -3}, {"name": "My run", "cheats_activated": true})
	_put(lib.save_path(sha, 3), _sav(1))
	_put(lib.checkpoints_path(sha, 3).path_join("index.json"), "{}".to_utf8_buffer())
	_put(lib.checkpoints_path(sha, 3).path_join("pair/a.ss"), PackedByteArray([1, 2, 3]))
	var was := _slot_state(lib, sha, 3)
	var rec := st.get_slot(sha, 3)
	ok("gb_delete", st.delete(sha, 3) == "" and not lib.slot_has_game(sha, 3) and st.get_slot(sha, 3).is_empty())
	var gone := lib.list_deleted(sha, 3)
	ok("gb_deleted_listed_with_its_record", gone.size() == 1 and str(lib.deleted_record(sha, 3, gone[0]).get("name", "")) == "My run", str(gone))
	ok("gb_needs_no_kind_with_a_record", not st.restore_needs_kind(sha, 3, gone[0]))
	ok("gb_restore_deleted", st.restore_deleted(sha, 3, gone[0]) == "")
	var back := st.get_slot(sha, 3)
	var now := _slot_state(lib, sha, 3)
	ok("gb_save_and_checkpoints_back", now.save == was.save and now.cp == was.cp and now.cp.size() == 2, str(now.cp))
	ok("gb_record_back", back.get("kind") == "alone" and back.get("name") == "My run" and back.get("cheats_activated") == true
		and back.get("settings") == rec.get("settings") and back.get("created") == rec.get("created"), str(back))
	ok("gb_trash_folder_stays", lib.list_deleted(sha, 3) == gone)
	ok("gb_no_leftovers", DirAccess.get_files_at(lib.saves_dir).size() == 2 and DirAccess.get_directories_at(lib.checkpoints_dir).size() == 1,
		"%s %s" % [DirAccess.get_files_at(lib.saves_dir), DirAccess.get_directories_at(lib.checkpoints_dir)])

	# over a game in the slot: it goes to the trash first, with its own checkpoints and record
	st.reset(sha, 3)
	_put(lib.save_path(sha, 3), _sav(2))
	_put(lib.checkpoints_path(sha, 3).path_join("b.ss"), PackedByteArray([9]))
	var oldest: String = lib.list_deleted(sha, 3)[-1]
	ok("gb_restore_over_a_game", st.restore_deleted(sha, 3, oldest) == "" and _slot_state(lib, sha, 3).save == _sav(1) and _slot_state(lib, sha, 3).cp == was.cp)
	var newest: String = lib.list_deleted(sha, 3)[0]
	var trashed := lib.slot_backups_dir(sha, 3).path_join(newest)
	ok("gb_replaced_game_kept", FileAccess.get_file_as_bytes(trashed.path_join("game.sav")) == _sav(2) and FileAccess.file_exists(trashed.path_join("checkpoints/b.ss")))

	# a full trash: restoring the oldest one does not lose it
	var full := _lib("back_full")
	full.backup_keep = 2
	var fs := SlotStore.new(full)
	for seed_ in [3, 4]:
		_put(full.save_path(sha, 1), _sav(seed_))
		full.delete_slot_game(sha, 1)
	_put(full.save_path(sha, 1), _sav(5))
	ok("gb_oldest_of_a_full_trash", fs.restore_deleted(sha, 1, full.list_deleted(sha, 1)[-1]) == "" and _slot_state(full, sha, 1).save == _sav(3)
		and full.list_deleted(sha, 1).size() == 2)

	# a failed write leaves the slot as it was: the new save cannot be staged, the trash cannot be written, the record cannot be written
	var target: String = lib.list_deleted(sha, 3)[0]
	var before := _slot_state(lib, sha, 3)
	var kept := lib.list_deleted(sha, 3)
	var block := lib.save_path(sha, 3) + ".restoring"
	_put(block.path_join("x"), PackedByteArray([0]))
	ok("gb_fail_staging", st.restore_deleted(sha, 3, target) == "cannot_write" and _slot_state(lib, sha, 3) == before and lib.list_deleted(sha, 3) == kept)
	_wipe(block)
	var sidecar_block := st.sidecar_path(sha) + ".tmp"
	_put(sidecar_block.path_join("x"), PackedByteArray([0]))
	ok("gb_fail_record", st.restore_deleted(sha, 3, target) == "cannot_write" and _slot_state(lib, sha, 3) == before and lib.list_deleted(sha, 3) == kept,
		str(lib.list_deleted(sha, 3)))
	_wipe(sidecar_block)
	var backups := lib.backups_dir
	lib.backups_dir = ROOT.path_join("back/not_a_folder")
	DirAccess.make_dir_recursive_absolute(lib.slot_backups_dir(sha, 3).path_join("deleted-0000000001-00"))
	_put(lib.slot_backups_dir(sha, 3).path_join("deleted-0000000001-00/game.sav"), _sav(6))
	var real_stamp := "%010d" % int(Time.get_unix_time_from_system())
	for i in 3: # a FILE where this second's trash folder would go
		for k in 20:
			var path := lib.slot_backups_dir(sha, 3).path_join("deleted-%010d-%02d" % [int(real_stamp) + i, k])
			_put(path, PackedByteArray([0]))
	ok("gb_fail_trash", st.restore_deleted(sha, 3, "deleted-0000000001-00") == "cannot_write" and _slot_state(lib, sha, 3) == before)
	lib.backups_dir = backups
	ok("gb_refuses_a_foreign_name", st.restore_deleted(sha, 3, "../../x") == "bad_request" and st.restore_backup(sha, 3, "../../x.sav") == "bad_request")

	# a game deleted by an older build (no slot.json) into a free place: the kind is asked, and used
	var old := _lib("back_old")
	var os_ := SlotStore.new(old)
	_put(old.slot_backups_dir(sha, 4).path_join("deleted-0000000100-00/game.sav"), _sav(7))
	ok("gb_old_needs_a_kind", os_.restore_needs_kind(sha, 4, "deleted-0000000100-00"))
	ok("gb_old_restored_as_asked", os_.restore_deleted(sha, 4, "deleted-0000000100-00", SlotStore.KIND_ALONE) == ""
		and os_.get_slot(sha, 4).get("kind") == "alone" and _slot_state(old, sha, 4).save == _sav(7))

	# a rotating copy: into a configured slot, and into a free place (which becomes a slot); a failure changes nothing
	var rot := _lib("back_copy")
	rot.backup_keep = 2
	var rs := SlotStore.new(rot)
	rs.create(sha, SlotStore.KIND_TOGETHER, 1)
	for seed_ in [8, 9]:
		_put(rot.save_path(sha, 1), _sav(seed_))
		rot.backup_save(sha, 1)
	_put(rot.save_path(sha, 1), _sav(10))
	var copy_oldest: String = rot.list_backups(sha, 1)[-1]
	var cur := _slot_state(rot, sha, 1)
	var copy_block := rot.save_path(sha, 1) + ".restoring"
	_put(copy_block.path_join("x"), PackedByteArray([0]))
	ok("gb_copy_fail_keeps_all", rs.restore_backup(sha, 1, copy_oldest) == "cannot_write" and _slot_state(rot, sha, 1) == cur and rot.list_backups(sha, 1).has(copy_oldest))
	_wipe(copy_block)
	ok("gb_copy_restored", rs.restore_backup(sha, 1, copy_oldest) == "" and _slot_state(rot, sha, 1).save == _sav(8)
		and FileAccess.get_file_as_bytes(rot.slot_backups_dir(sha, 1).path_join(rot.list_backups(sha, 1)[0])) == _sav(10))
	var free := _lib("back_copy_free")
	var frs := SlotStore.new(free)
	_put(free.slot_backups_dir(sha, 5).path_join("0000000100-00.sav"), _sav(11))
	ok("gb_copy_needs_a_kind", frs.restore_needs_kind(sha, 5))
	var free_block := frs.sidecar_path(sha) + ".tmp"
	_put(free_block.path_join("x"), PackedByteArray([0]))
	ok("gb_copy_fail_record", frs.restore_backup(sha, 5, "0000000100-00.sav", SlotStore.KIND_ALONE) == "cannot_write"
		and not FileAccess.file_exists(free.save_path(sha, 5)) and frs.get_slot(sha, 5).is_empty())
	_wipe(free_block)
	ok("gb_copy_into_a_free_place", frs.restore_backup(sha, 5, "0000000100-00.sav", SlotStore.KIND_ALONE) == ""
		and frs.get_slot(sha, 5).get("kind") == "alone" and _slot_state(free, sha, 5).save == _sav(11))


# Every file under `dir` (relative path -> sha256 of its bytes)
func _snapshot(dir: String, rel := "") -> Dictionary:
	var out := {}
	var here := dir.path_join(rel) if rel != "" else dir
	for d in DirAccess.get_directories_at(here):
		out.merge(_snapshot(dir, rel.path_join(d) if rel != "" else d))
	for f in DirAccess.get_files_at(here):
		var key := rel.path_join(f) if rel != "" else f
		out[key] = FileAccess.get_sha256(dir.path_join(key))
	return out


# ------------------------------------------------------------------------------------------------------------------------------

func paths() -> void:
	var lib := _lib("paths")
	ok("path_slot1_unchanged", lib.save_path(SHA_A) == "%s/%s.sav" % [lib.saves_dir, SHA_A] and lib.save_path(SHA_A, 1) == lib.save_path(SHA_A))
	ok("path_slot2_unchanged", lib.save_path(SHA_A, 2) == "%s/%s.solo.sav" % [lib.saves_dir, SHA_A])
	ok("path_cp_unchanged", lib.checkpoints_path(SHA_A) == "%s/%s" % [lib.checkpoints_dir, SHA_A] and lib.checkpoints_path(SHA_A, 2) == "%s/%s.solo" % [lib.checkpoints_dir, SHA_A])
	ok("path_slots_3_to_6", lib.save_path(SHA_A, 3) == "%s/%s.s3.sav" % [lib.saves_dir, SHA_A] and lib.save_path(SHA_A, 6).ends_with(".s6.sav")
		and lib.checkpoints_path(SHA_A, 5) == "%s/%s.s5" % [lib.checkpoints_dir, SHA_A])
	var names := {}
	for n in range(1, RomLibrary.MAX_SLOTS + 1):
		names[lib.save_path(SHA_A, n)] = true
		names[lib.checkpoints_path(SHA_A, n)] = true
	ok("path_all_distinct", names.size() == 2 * RomLibrary.MAX_SLOTS)
	ok("slot_ok_range", RomLibrary.MAX_SLOTS == 6 and RomLibrary.slot_ok(1) and RomLibrary.slot_ok(6) and not RomLibrary.slot_ok(0) and not RomLibrary.slot_ok(7))
	ok("slot_of_unchanged", RomLibrary.slot_of(false) == 1 and RomLibrary.slot_of(true) == 2)
	_put(lib.save_path(SHA_A, 4), _sav(4))
	ok("save_info_slot4", lib.save_info(SHA_A, 4).saved and lib.slot_has_game(SHA_A, 4) and not lib.slot_has_game(SHA_A, 3))
	ok("delete_slot4", lib.delete_slot_game(SHA_A, 4) == "" and not FileAccess.file_exists(lib.save_path(SHA_A, 4)) and lib.delete_slot_game(SHA_A, 7) == "bad_request")


func fixture_cfg() -> ConfigFile:
	var cfg := ConfigFile.new()
	cfg.set_value("portal", "language", "es")
	cfg.set_value("portal", "last_slot", 2)
	cfg.set_value("gamepad", "deadzone", 0.25)
	cfg.set_value("settings", "capture", "free")
	cfg.set_value("settings", "exp", "half")
	cfg.set_value("settings", "rnd_seed", 7)
	cfg.set_value("settings", "rnd_wild", "on")
	cfg.set_value("settings", "own_text_speed", "fast")
	cfg.set_value("settings", "money_mult", 2)
	cfg.set_value("settings", "friendly_fire", false)
	cfg.set_value("settings", "preset", "nuzlocke")
	cfg.set_value("settings", "profile", "nuzlocke")
	cfg.set_value("settings", "cheats_activated", true)
	cfg.set_value("settings", "cheats_log", [{"at": "2026-10-01 10:00", "what": "cheat mode enabled"}, {"at": "2026-10-01 10:05", "what": "Money on"}])
	cfg.set_value("settings", "money", true)
	cfg.set_value("settings_solo", "capture", "one")
	cfg.set_value("settings_solo", "ai_level", "hard")
	cfg.set_value("settings_solo", "lives", 3)
	cfg.set_value("settings_solo", "preset", "")
	cfg.set_value("settings_solo", "cheats_activated", false)
	cfg.set_value("settings_solo", "cheats_log", [])
	return cfg


func migration() -> void:
	var lib := _lib("mig")
	var cfg_path := ROOT.path_join("mig").path_join("portal.cfg")
	fixture_cfg().save(cfg_path)
	# A: both slots, with checkpoints; B: slot 1 only; C: a blank own battery file (slot 2) + checkpoints of slot 1 only, no battery save
	_put(lib.save_path(SHA_A), _sav(1))
	_put(lib.save_path(SHA_A, 2), _sav(2))
	_put(lib.checkpoints_path(SHA_A).path_join("index.json"), "{\"pairs\":{}}".to_utf8_buffer())
	_put(lib.checkpoints_path(SHA_A).path_join("1.state"), _sav(11, false))
	_put(lib.checkpoints_path(SHA_A, 2).path_join("solo.state"), _sav(12, false))
	_put(lib.save_path(SHA_B), _sav(3))
	_put(lib.save_path(SHA_C, 2), _sav(4, false)) # a blank battery file (never saved in game)
	_put(lib.checkpoints_path(SHA_C).path_join("1.state"), _sav(13, false))
	var before_saves := _snapshot(lib.saves_dir)
	var before_cps := _snapshot(lib.checkpoints_dir)
	var before_cfg := FileAccess.get_sha256(cfg_path)
	var cfg := ConfigFile.new()
	cfg.load(cfg_path)
	# an older build's reader, before
	var old1 := Settings.new()
	old1.load_from(cfg)
	var old2 := Settings.new()
	old2.slot = 2
	old2.load_from(cfg)

	var st := SlotStore.new(lib)
	ok("mig_no_sidecar_yet", not FileAccess.file_exists(st.sidecar_path(SHA_A)))
	var a := st.load_store(SHA_A, cfg)
	var b := st.load_store(SHA_B, cfg)
	var c := st.load_store(SHA_C, cfg)
	ok("mig_slots_a", a.slots.keys().size() == 2 and a.slots["1"].kind == "together" and a.slots["2"].kind == "alone", str(a.slots.keys()))
	ok("mig_slots_b", b.slots.keys() == ["1"] and b.slots["1"].origin == "migrated", str(b.slots.keys()))
	ok("mig_slots_c", c.slots.keys().size() == 2 and c.slots["2"].settings == a.slots["2"].settings and c.slots["1"].kind == "together", str(c.slots.keys())) # C: checkpoints alone make slot 1; the blank own battery file slot 2
	ok("mig_sidecar_written", FileAccess.file_exists(st.sidecar_path(SHA_A)) and FileAccess.file_exists(st.sidecar_path(SHA_B)))

	# byte identity of everything the old build uses (the sidecars are new files beside them)
	var after_saves := _snapshot(lib.saves_dir)
	for k in before_saves:
		ok("mig_byte_identical_save_" + k.left(8) + k.right(8), after_saves.get(k, "") == before_saves[k])
	var added := after_saves.keys().filter(func(k): return not before_saves.has(k))
	var want := [SHA_A + ".slots.json", SHA_B + ".slots.json", SHA_C + ".slots.json"]
	added.sort()
	want.sort()
	ok("mig_only_sidecars_added", added == want, str(added))
	ok("mig_checkpoints_identical", _snapshot(lib.checkpoints_dir) == before_cps)
	ok("mig_cfg_untouched", FileAccess.get_sha256(cfg_path) == before_cfg)

	# the records hold the sections' values
	var s1: Dictionary = a.slots["1"]
	var s2: Dictionary = a.slots["2"]
	var sec1 := {}
	for k in cfg.get_section_keys("settings"):
		if not SlotStore.SECTION_FIELDS.has(k):
			sec1[k] = cfg.get_value("settings", k)
	ok("mig_slot1_values", s1.settings == sec1 and s1.settings.exp == "half" and s1.settings.rnd_seed == 7 and typeof(s1.settings.rnd_seed) == TYPE_INT, str(s1.settings))
	ok("mig_slot1_fields", s1.preset == "nuzlocke" and s1.profile == "nuzlocke" and s1.cheats_activated and s1.cheats_log.size() == 2 and s1.cheats_log[1].what == "Money on")
	ok("mig_slot2_values", s2.settings == {"capture": "one", "ai_level": "hard", "lives": 3} and not s2.cheats_activated and s2.cheats_log.is_empty(), str(s2.settings))
	ok("mig_not_shared", s1.settings.capture == "free" and not s1.settings.has("ai_level") and not s2.settings.has("exp"))

	# old build still reads its sections: a fresh load of the file gives the same Settings
	var again := ConfigFile.new()
	again.load(cfg_path)
	var n1 := Settings.new()
	n1.load_from(again)
	var n2 := Settings.new()
	n2.slot = 2
	n2.load_from(again)
	ok("mig_old_reader_slot1", n1.values == old1.values and n1.values.exp == "half" and n1.preset == "nuzlocke" and n1.cheats_log.size() == 2)
	ok("mig_old_reader_slot2", n2.values == old2.values and n2.values.capture == "one" and n2.values.exp == "original" and n2.values.ai_level == "hard" and n2.values.lives == 3)

	# idempotent: a second load changes nothing, not even the sidecar bytes
	var sidecar_sha := FileAccess.get_sha256(st.sidecar_path(SHA_A))
	st.load_store(SHA_A, cfg)
	st.list(SHA_A, cfg)
	ok("mig_idempotent", FileAccess.get_sha256(st.sidecar_path(SHA_A)) == sidecar_sha)
	# a later change to portal.cfg is not read again: the sidecar is the slot's now
	cfg.set_value("settings", "exp", "none")
	ok("mig_cfg_not_reread", st.get_slot(SHA_A, 1, cfg).settings.exp == "half")

	# a game with no files has no sidecar written by merely looking
	var none := "a".repeat(40)
	st.list(none, cfg)
	ok("mig_no_files_no_sidecar", not FileAccess.file_exists(st.sidecar_path(none)))


func store() -> void:
	var lib := _lib("store")
	var st := SlotStore.new(lib)
	var sha := SHA_A
	ok("store_list_empty", st.list(sha).size() == 6 and st.list(sha).all(func(e): return e.empty and not e.configured and e.kind == ""))

	# create: kind is chosen and fixed; numbers
	var r1 := st.create(sha, "together")
	var r2 := st.create(sha, "alone")
	var r3 := st.create(sha, "together")
	ok("create_numbers", r1.get("slot") == 1 and r2.get("slot") == 2 and r3.get("slot") == 3, str([r1, r2, r3]))
	var r4 := st.create(sha, "alone")
	ok("create_alone_after_2_taken", r4.get("slot") == 4)
	ok("create_explicit_slot", st.create(sha, "alone", 6).get("slot") == 6 and st.create(sha, "alone", 6).get("error") == "slot_taken")
	ok("create_fills_to_six", st.create(sha, "together").get("slot") == 5 and st.create(sha, "together").get("error") == "slot_taken")
	ok("create_bad_kind", st.create(sha, "both").get("error") == "bad_request" and st.create("zz", "alone").get("error") == "bad_request" and st.create(sha, "alone", 9).get("error") == "bad_request")
	ok("create_kind_fixed", st.get_slot(sha, 4).kind == "alone" and st.update(sha, 4, {"kind": "together", "slot": 1, "created": 5}) == "" and st.get_slot(sha, 4).kind == "alone"
		and st.get_slot(sha, 4).slot == 4 and st.get_slot(sha, 4).created != 5)
	var kinds := st.list(sha).map(func(e): return e.kind)
	ok("list_kinds", kinds == ["together", "alone", "together", "alone", "together", "alone"], str(kinds))
	ok("list_all_empty_configured", st.list(sha).all(func(e): return e.empty and e.configured and not e.saved))

	# values, update
	ok("create_values_alone_drops_pair_only", st.delete(sha, 6) == "" and st.create(sha, "alone", 6, {"exp": "half", "soul_link": true, "rnd_room": 12, "x": 2.0}).slot == 6
		and st.get_slot(sha, 6).settings == {"exp": "half", "x": 2}, str(st.get_slot(sha, 6).settings))
	ok("create_values_together_keeps_pair_only", st.create("b".repeat(40), "together", 0, {"soul_link": true}).slot == 1 and st.get_slot("b".repeat(40), 1).settings.soul_link == true)
	ok("update_merges_settings", st.update(sha, 3, {"settings": {"exp": "double", "lives": 2}, "preset": "p", "hack": {"mode": "hard"}}) == ""
		and st.update(sha, 3, {"settings": {"lives": 5}}) == "" and st.get_slot(sha, 3).settings == {"exp": "double", "lives": 5}
		and st.get_slot(sha, 3).preset == "p" and st.get_slot(sha, 3).hack == {"mode": "hard"})
	ok("update_unknown", st.update(sha, 7, {}) == "bad_request" and st.update("c".repeat(40), 1, {}) == "unknown_slot")
	ok("update_alone_drops_pair_only", st.update(sha, 4, {"settings": {"soul_link": true, "exp": "half"}}) == "" and st.get_slot(sha, 4).settings == {"exp": "half"})
	ok("update_bumps_time", st.get_slot(sha, 3).updated >= st.get_slot(sha, 3).created)

	# a slot with a game
	_put(lib.save_path(sha, 3), _sav(33))
	_put(lib.checkpoints_path(sha, 3).path_join("1.state"), _sav(34, false))
	_put(lib.save_path(sha, 1), _sav(31))
	var e3: Dictionary = st.list(sha)[2]
	ok("list_game", e3.has_game and not e3.empty and e3.saved and e3.time > 0 and e3.kind == "together")

	# copy settings: only into an empty slot; the file of the target is never touched
	var snap1 := FileAccess.get_sha256(lib.save_path(sha, 1))
	ok("copy_refuses_started_target", st.copy_settings(sha, 3, 1) == "has_game" and FileAccess.get_sha256(lib.save_path(sha, 1)) == snap1)
	ok("copy_refuses_bad", st.copy_settings(sha, 3, 3) == "bad_request" and st.copy_settings(sha, 7, 2) == "bad_request" and st.copy_settings("d".repeat(40), 1, 2) == "unknown_slot")
	st.update(sha, 3, {"settings": {"rnd_seed": 41, "soul_link": true, "rnd_room": 9}, "profile": "easy", "cheats_activated": true, "cheats_log": [{"at": "t", "what": "w"}], "seed_random": false})
	ok("copy_into_empty_alone", st.copy_settings(sha, 3, 2) == "", "")
	var c2 := st.get_slot(sha, 2)
	ok("copy_alone_target_keeps_kind_and_drops_pair_only", c2.kind == "alone" and not c2.settings.has("soul_link") and c2.settings.exp == "double" and c2.settings.lives == 5 and c2.profile == "easy"
		and c2.preset == "p" and c2.cheats_activated and c2.cheats_log.is_empty(), str(c2))
	ok("copy_keeps_typed_seed_not_room", c2.settings.rnd_seed == 41 and not c2.settings.has("rnd_room"))
	ok("copy_leaves_source", st.get_slot(sha, 3).settings.rnd_seed == 41 and st.get_slot(sha, 3).cheats_log.size() == 1 and st.get_slot(sha, 3).settings.soul_link == true)
	# copy into a slot nobody configured: it becomes a slot of the source's kind
	ok("copy_into_unconfigured", st.delete(sha, 5) == "" and st.copy_settings(sha, 3, 5) == "" and st.get_slot(sha, 5).kind == "together" and st.get_slot(sha, 5).settings.soul_link == true
		and st.get_slot(sha, 5).origin == "copied")
	ok("copy_random_seed_stays_random", st.update(sha, 5, {"seed_random": true, "settings": {"rnd_seed": 88}}) == "" and st.delete(sha, 4) == "" and st.copy_settings(sha, 5, 4) == ""
		and st.get_slot(sha, 4).settings.rnd_seed == 0 and st.get_slot(sha, 4).kind == "together")

	# reset: the game goes, the settings stay (a random seed goes back to random)
	st.update(sha, 3, {"seed_random": false})
	ok("reset_keeps_typed_seed", st.reset(sha, 3) == "" and not FileAccess.file_exists(lib.save_path(sha, 3)) and not DirAccess.dir_exists_absolute(lib.checkpoints_path(sha, 3))
		and st.get_slot(sha, 3).settings.rnd_seed == 41 and st.get_slot(sha, 3).kind == "together" and st.get_slot(sha, 3).reset == 1 and st.get_slot(sha, 3).profile == "easy")
	ok("reset_leaves_other_slots", FileAccess.get_sha256(lib.save_path(sha, 1)) == snap1)
	st.update(sha, 5, {"settings": {"rnd_seed": 12, "rnd_room": 3}, "seed_random": true})
	_put(lib.save_path(sha, 5), _sav(35))
	ok("reset_random_seed_back_to_random", st.reset(sha, 5) == "" and st.get_slot(sha, 5).settings.rnd_seed == 0 and not st.get_slot(sha, 5).settings.has("rnd_room") and not FileAccess.file_exists(lib.save_path(sha, 5)))
	ok("reset_unknown", st.reset(sha, 7) == "bad_request" and st.reset("e".repeat(40), 1) == "unknown_slot")

	# delete: game and record go, the slot is free again, the others stay
	_put(lib.save_path(sha, 6), _sav(36))
	_put(lib.checkpoints_path(sha, 6).path_join("x.state"), _sav(37, false))
	ok("delete_slot", st.delete(sha, 6) == "" and not FileAccess.file_exists(lib.save_path(sha, 6)) and not DirAccess.dir_exists_absolute(lib.checkpoints_path(sha, 6)) and not st.exists(sha, 6))
	ok("delete_frees_number", st.free_slot(sha, "alone") == 6 and st.create(sha, "together", 6).slot == 6 and st.get_slot(sha, 6).kind == "together")
	ok("delete_keeps_others", st.exists(sha, 1) and st.exists(sha, 3) and FileAccess.get_sha256(lib.save_path(sha, 1)) == snap1)
	ok("delete_unknown", st.delete(sha, 7) == "bad_request" and st.delete("f".repeat(40), 1) == "unknown_slot")

	# persistence: a new store object (a new session) reads the same
	var st2 := SlotStore.new(lib)
	ok("persists", st2.get_slot(sha, 3).profile == "easy" and st2.get_slot(sha, 2).kind == "alone" and st2.list(sha).size() == 6)
	ok("sidecar_is_json", JSON.parse_string(FileAccess.get_file_as_string(st.sidecar_path(sha))).get("format") == 1)
	ok("no_temp_left", Array(DirAccess.get_files_at(lib.saves_dir)).all(func(f): return not f.contains(".tmp")))

	# a slot with files and no record is adopted; a damaged sidecar is kept aside and rebuilt from the files
	_put(lib.save_path(sha, 4), _sav(40))
	st.delete(sha, 4) # no-op path check below uses a fresh number
	_put(lib.save_path(sha, 4), _sav(41))
	var adopted := st2.get_slot(sha, 4)
	ok("adopts_orphan", adopted.origin == "adopted" and adopted.recovered == true and adopted.kind == "together" and adopted.settings.is_empty(), str(adopted))
	_put(st.sidecar_path(sha), "{ not json".to_utf8_buffer())
	var rebuilt := SlotStore.new(lib).load_store(sha)
	ok("damaged_sidecar_rebuilt", FileAccess.file_exists(st.sidecar_path(sha) + ".bad") and rebuilt.slots.has("1") and rebuilt.slots.has("4") and rebuilt.slots["1"].origin == "migrated"
		and FileAccess.get_sha256(lib.save_path(sha, 1)) == snap1, str(rebuilt.slots.keys()))
	_put(st.sidecar_path(sha), "[1,2]".to_utf8_buffer())
	ok("wrong_shape_rebuilt", SlotStore.new(lib).load_store(sha).slots.has("1"))

	# a field of another type is dropped, the rest of the record stays, and every reader still answers
	var intact := FileAccess.get_file_as_string(st.sidecar_path(sha))
	var odd: Dictionary = JSON.parse_string(intact)
	for f: String in SlotStore.FIELD_TYPES:
		odd.slots["1"][f] = [1, null] if SlotStore.FIELD_TYPES[f] != TYPE_ARRAY else {"a": 1}
	odd.slots["1"]["name"] = "Ruby"
	odd.slots["1"]["kind"] = 7
	_put(st.sidecar_path(sha), JSON.stringify(odd).to_utf8_buffer())
	var l_odd := SlotStore.new(lib).list(sha)
	ok("odd_types_dropped", l_odd.size() == 6 and l_odd[0].name == "Ruby" and l_odd[0].kind == "together" and l_odd[0].played == 0 and l_odd[0].preset == ""
		and SlotStore.new(lib).get_slot(sha, 1).settings.is_empty() and SlotStore.new(lib).update(sha, 1, {"played": 5}) == "", str(l_odd[0] if not l_odd.is_empty() else {}))
	_put(st.sidecar_path(sha), intact.to_utf8_buffer())

	# unknown fields survive a write
	var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(st.sidecar_path(sha)))
	raw["future"] = {"a": 1}
	raw.slots["1"]["future_field"] = "keep"
	_put(st.sidecar_path(sha), JSON.stringify(raw).to_utf8_buffer())
	SlotStore.new(lib).update(sha, 1, {"preset": "z"})
	var kept: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(st.sidecar_path(sha)))
	ok("unknown_fields_kept", kept.get("future", {}).get("a") == 1 and kept.slots["1"].get("future_field") == "keep" and kept.slots["1"].preset == "z")


func any_kind() -> void:
	var lib := _lib("any_kind")
	var st := SlotStore.new(lib)
	var sha := SHA_A
	# a new alone game in place 1 and a new together game in place 2
	var a := st.create(sha, SlotStore.KIND_ALONE, 1)
	var t := st.create(sha, SlotStore.KIND_TOGETHER, 2)
	ok("any_alone_in_place_1", a.get("slot") == 1 and st.get_slot(sha, 1).kind == "alone", str(a))
	ok("any_together_in_place_2", t.get("slot") == 2 and st.get_slot(sha, 2).kind == "together", str(t))
	var rows := st.list(sha)
	ok("any_list_reads_the_records", rows[0].kind == "alone" and rows[1].kind == "together", str([rows[0].kind, rows[1].kind]))
	# the records survive a reload and a pair-only option never enters an alone game in place 1
	ok("any_kind_survives_a_reload", SlotStore.new(lib).get_slot(sha, 1).kind == "alone" and SlotStore.new(lib).get_slot(sha, 2).kind == "together")
	var v := st.create(SHA_B, SlotStore.KIND_ALONE, 1, {"soul_link": true, "exp": "half"})
	ok("any_alone_in_place_1_drops_pair_only", v.get("slot") == 1 and st.get_slot(SHA_B, 1).settings == {"exp": "half"}, str(st.get_slot(SHA_B, 1).settings))
	# (b) every free place takes either kind
	var all_take := true
	for n in range(1, RomLibrary.MAX_SLOTS + 1):
		for k in [SlotStore.KIND_TOGETHER, SlotStore.KIND_ALONE, SlotScreen.FOR_ANY]:
			all_take = all_take and SlotScreen.takes(n, k)
	ok("any_takes_every_place_and_kind", all_take)
	var sha_f := "c".repeat(40)
	ok("any_free_slot_prefers_the_usual_number", st.free_slot(sha_f, "together") == 1 and st.free_slot(sha_f, "alone") == 2)
	ok("any_free_slot_uses_the_other_number_last", st.free_slot(sha, "together") == 3 and st.free_slot(sha, "alone") == 3)
	# legacy_kind: only a slot with no record is read by its number (a build from before kinds existed)
	var old := _lib("any_kind_old")
	var so := SlotStore.new(old)
	var shl := "d".repeat(40)
	_put(old.save_path(shl, 1), _sav(1))
	_put(old.save_path(shl, 2), _sav(2))
	var lk := so.list(shl)
	ok("legacy_no_record_slot_1_together_2_alone", lk[0].kind == "together" and lk[1].kind == "alone", str([lk[0].kind, lk[1].kind]))
	ok("legacy_kind_function", SlotStore.legacy_kind(1) == "together" and SlotStore.legacy_kind(2) == "alone" and SlotStore.legacy_kind(3) == "together")
	# a record that holds an unknown kind falls back to the number; a record with a valid kind wins
	var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(so.sidecar_path(shl)))
	raw.slots["1"]["kind"] = "alone"
	raw.slots["2"]["kind"] = "bogus"
	_put(so.sidecar_path(shl), JSON.stringify(raw).to_utf8_buffer())
	var lk2 := SlotStore.new(old).list(shl)
	ok("record_kind_wins_and_bad_kind_falls_back", lk2[0].kind == "alone" and lk2[1].kind == "alone", str([lk2[0].kind, lk2[1].kind]))
	var d := _lib("any_kind_d41")
	var sd := SlotStore.new(d)
	var shd := "e".repeat(40)
	sd.create(shd, SlotStore.KIND_ALONE, 1)
	sd.create(shd, SlotStore.KIND_TOGETHER, 3, {"exp": "double"})
	_put(d.save_path(shd, 3), _sav(77))
	var plan := SlotCopy.offer(sd, d, shd)
	ok("d41_offer_from_place_3_to_place_1", plan == {"from": 3, "to": 1}, str(plan))
	ok("d41_offer_for_the_picked_target", SlotCopy.offer(sd, d, shd, null, 1) == {"from": 3, "to": 1})
	ok("d41_no_offer_into_a_together_place", SlotCopy.offer(sd, d, shd, null, 3).is_empty())
	ok("d41_apply_copies_the_save", SlotCopy.apply(sd, d, shd, plan) == "" and FileAccess.get_sha256(d.save_path(shd, 1)) == FileAccess.get_sha256(d.save_path(shd, 3))
		and sd.get_slot(shd, 1).kind == "alone" and sd.get_slot(shd, 3).kind == "together" and sd.get_slot(shd, 1).settings == {"exp": "double"}, str(sd.get_slot(shd, 1)))
	ok("d41_no_offer_once_the_alone_game_started", SlotCopy.offer(sd, d, shd).is_empty() and SlotCopy.offer(sd, d, shd, null, 1).is_empty())
	# the pair's game in place 2 (a together game in the number alone usually takes) is offered to an alone game in place 1 too
	var d2 := _lib("any_kind_d41b")
	var sd2 := SlotStore.new(d2)
	sd2.create(shd, SlotStore.KIND_TOGETHER, 2)
	_put(d2.save_path(shd, 2), _sav(78))
	ok("d41_offer_from_place_2_to_a_free_place_1", SlotCopy.offer(sd2, d2, shd, null, 1) == {"from": 2, "to": 1}, str(SlotCopy.offer(sd2, d2, shd, null, 1)))


# A save file a wizard or a join made is freed when its game never ran; one with files, one the player made on purpose and one that ran stay
func free_if_unplayed() -> void:
	var lib := _lib("unplayed")
	var st := SlotStore.new(lib)
	var sha := SHA_A
	st.create(sha, SlotStore.KIND_TOGETHER, 3, {}, {"provisional": true})
	ok("fu_unplayed_freed", st.free_if_unplayed(sha, 3) and not st.exists(sha, 3))
	st.create(sha, SlotStore.KIND_TOGETHER, 3, {}, {"provisional": true})
	_put(lib.save_path(sha, 3), _sav(5))
	ok("fu_save_file_kept", not st.free_if_unplayed(sha, 3) and st.exists(sha, 3) and FileAccess.file_exists(lib.save_path(sha, 3)))
	st.create(sha, SlotStore.KIND_TOGETHER, 4, {}, {"provisional": true})
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_path(sha, 4).path_join("cp1"))
	ok("fu_checkpoints_kept", not st.free_if_unplayed(sha, 4) and st.exists(sha, 4))
	st.create(sha, SlotStore.KIND_ALONE, 5) # made on purpose in the slot screen: no provisional flag
	ok("fu_configured_kept", not st.free_if_unplayed(sha, 5) and st.exists(sha, 5))
	st.create(sha, SlotStore.KIND_TOGETHER, 6, {}, {"provisional": true})
	st.update(sha, 6, {"provisional": false}) # its game ran
	ok("fu_ran_kept", not st.free_if_unplayed(sha, 6) and st.exists(sha, 6))
	ok("fu_missing_and_bad", not st.free_if_unplayed(sha, 2) and not st.free_if_unplayed(sha, 9) and not st.free_if_unplayed("zz", 1))


func save_safety() -> void:
	var lib := _lib("safety")
	lib.backup_keep = 3
	var sha := SHA_A
	var dir := lib.slot_backups_dir(sha, 1)
	# nothing worth keeping: no file, blank 0xFF file
	ok("ss_no_file_no_copy", lib.backup_save(sha, 1) == "" and lib.list_backups(sha, 1).is_empty())
	var blank := PackedByteArray()
	blank.resize(0x20000)
	blank.fill(0xFF)
	_put(lib.save_path(sha, 1), blank)
	ok("ss_blank_not_kept", lib.backup_save(sha, 1) == "" and lib.list_backups(sha, 1).is_empty())
	# a real save is copied once; an unchanged save is not copied again
	_put(lib.save_path(sha, 1), _sav(1))
	ok("ss_first_copy", lib.backup_save(sha, 1) == "" and lib.list_backups(sha, 1).size() == 1)
	ok("ss_unchanged_not_copied_again", lib.backup_save(sha, 1) == "" and lib.list_backups(sha, 1).size() == 1)
	# changed saves rotate: the newest `backup_keep` stay, newest first, each with its own bytes (several in one second keep their order)
	for seed_ in [2, 3, 4, 5]:
		_put(lib.save_path(sha, 1), _sav(seed_))
		lib.backup_save(sha, 1)
	var names := lib.list_backups(sha, 1)
	ok("ss_rotation_keeps_n", names.size() == 3, str(names))
	ok("ss_newest_first", FileAccess.get_file_as_bytes(dir.path_join(names[0])) == _sav(5) and FileAccess.get_file_as_bytes(dir.path_join(names[2])) == _sav(3))
	ok("ss_no_temp_left", DirAccess.get_files_at(dir).size() == 3)
	# a crash mid-write: the leftover .tmp of an atomic write never replaces the save and is not listed as a copy
	_put(lib.save_path(sha, 1) + ".tmp", _sav(99).slice(0, 1000))
	ok("ss_tmp_not_a_copy", lib.list_backups(sha, 1).size() == 3 and FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == _sav(5))
	# restore: puts a copy back, and the save it replaces is kept first
	_put(lib.save_path(sha, 1), _sav(50)) # a bad run damaged the save
	ok("ss_restore", lib.restore_backup(sha, 1, names[1]) == "" and FileAccess.get_file_as_bytes(lib.save_path(sha, 1)) == _sav(4))
	var again := lib.list_backups(sha, 1)
	var has_damaged := false
	for n in again:
		if FileAccess.get_file_as_bytes(dir.path_join(n)) == _sav(50):
			has_damaged = true
	ok("ss_restore_keeps_the_replaced_save", has_damaged, str(again))
	ok("ss_restore_refuses_a_foreign_name", lib.restore_backup(sha, 1, "../../x.sav") == "bad_request" and lib.restore_backup("zz", 1, names[0]) == "bad_request")
	ok("ss_bad_hash_and_slot", lib.backup_save("../x", 1) == "bad_request" and lib.backup_save(sha, 9) == "bad_request")
	# delete / new game: the game goes to the trash first (save and checkpoints), the slot is then empty
	var d := _lib("safety_del")
	d.backup_keep = 2
	_put(d.save_path(sha, 3), _sav(7))
	_put(d.checkpoints_path(sha, 3).path_join("index.json"), "{}".to_utf8_buffer())
	_put(d.checkpoints_path(sha, 3).path_join("pair").path_join("a.ss"), PackedByteArray([1, 2, 3]))
	ok("ss_delete_ok", d.delete_slot_game(sha, 3) == "" and not FileAccess.file_exists(d.save_path(sha, 3)) and not DirAccess.dir_exists_absolute(d.checkpoints_path(sha, 3)))
	var tdir := d.slot_backups_dir(sha, 3)
	var trashed := DirAccess.get_directories_at(tdir)
	ok("ss_delete_kept_a_copy", trashed.size() == 1, str(trashed))
	ok("ss_trash_has_save_and_checkpoints", FileAccess.get_file_as_bytes(tdir.path_join(trashed[0]).path_join("game.sav")) == _sav(7)
		and FileAccess.file_exists(tdir.path_join(trashed[0]).path_join("checkpoints/index.json")) and FileAccess.file_exists(tdir.path_join(trashed[0]).path_join("checkpoints/pair/a.ss")))
	# a damaged save started again and again never pushes out the last copy that is whole
	var g := _lib("damaged")
	g.backup_keep = 3
	var good := _whole_sav(41)
	_put(g.save_path(sha, 1), good)
	g.backup_save(sha, 1)
	for k in 6:
		var bad := _whole_sav(50 + k)
		bad.encode_u16(5 * 0x1000 + 0xFF4, 0xFFFF) # one sector lost
		_put(g.save_path(sha, 1), bad)
		g.backup_save(sha, 1)
	var after := g.list_backups(sha, 1)
	ok("ss_last_whole_copy_stays", after.size() == 3 and FileAccess.get_file_as_bytes(g.slot_backups_dir(sha, 1).path_join(after[-1])) == good, str(after))
	# once a newer copy is whole, the old one rotates out as always
	for k in 3:
		_put(g.save_path(sha, 1), _whole_sav(60 + k))
		g.backup_save(sha, 1)
	after = g.list_backups(sha, 1)
	ok("ss_whole_copies_rotate", after.size() == 3 and FileAccess.get_file_as_bytes(g.slot_backups_dir(sha, 1).path_join(after[-1])) == _whole_sav(60), str(after))
	# the trash keeps the newest `backup_keep` deleted games
	for seed_ in [8, 9, 10]:
		_put(d.save_path(sha, 3), _sav(seed_))
		d.delete_slot_game(sha, 3)
	var left := DirAccess.get_directories_at(tdir)
	left.sort()
	ok("ss_trash_rotates", left.size() == 2 and FileAccess.get_file_as_bytes(tdir.path_join(left[1]).path_join("game.sav")) == _sav(10), str(left))
	# an empty slot leaves no trash; a blank save is just removed
	_put(d.save_path(sha, 4), blank)
	ok("ss_blank_delete_no_trash", d.delete_slot_game(sha, 4) == "" and not DirAccess.dir_exists_absolute(d.slot_backups_dir(sha, 4)))
	# a trash that cannot be written stops the delete: the save is still there
	var f := _lib("safety_fail")
	_put(f.save_path(sha, 5), _sav(11))
	_put(f.backups_dir, PackedByteArray([0])) # a FILE where the backups folder should be
	ok("ss_delete_refused_when_the_copy_fails", f.delete_slot_game(sha, 5) == "cannot_delete" and FileAccess.get_file_as_bytes(f.save_path(sha, 5)) == _sav(11))
	# slot_store.reset ("New game with the same settings") goes through the same trash
	var r := _lib("safety_reset")
	var rs := SlotStore.new(r)
	rs.create(sha, SlotStore.KIND_ALONE, 2)
	_put(r.save_path(sha, 2), _sav(12))
	ok("ss_reset_trashes_first", rs.reset(sha, 2) == "" and not r.save_info(sha, 2).saved and DirAccess.get_directories_at(r.slot_backups_dir(sha, 2)).size() == 1)
	# copy into the alone slot: atomic, and a game already there is kept before it is overwritten
	var c := _lib("safety_copy")
	_put(c.save_path(sha, 1), _sav(20))
	_put(c.save_path(sha, 2), _sav(21))
	ok("ss_copy_to_alone", c.copy_together_to_alone(sha) == "" and FileAccess.get_file_as_bytes(c.save_path(sha, 2)) == _sav(20))
	var kept := c.list_backups(sha, 2)
	ok("ss_copy_kept_the_old_alone_game", kept.size() == 1 and FileAccess.get_file_as_bytes(c.slot_backups_dir(sha, 2).path_join(kept[0])) == _sav(21))
	ok("ss_copy_leaves_no_tmp", not FileAccess.file_exists(c.save_path(sha, 2) + ".tmp"))
	# a file beside the library is only taken for a game's save when it looks like one
	ok("ss_looks_like_save", RomLibrary.looks_like_save(_sav(1)) and not RomLibrary.looks_like_save(_sav(1, false)) and not RomLibrary.looks_like_save(_sav(1).slice(0, 32768)) and not RomLibrary.looks_like_save(PackedByteArray()))
