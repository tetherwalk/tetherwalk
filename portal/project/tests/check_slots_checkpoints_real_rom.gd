# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Seats := preload("res://seats.gd")
const BetaScope := preload("res://beta_scope.gd")
const Smoke := preload("res://smoke.gd")
const SlotStore := preload("res://slot_store.gd")
const SlotCopy := preload("res://slot_copy.gd")
const MARK_A := 7777
const MARK_B := 8888
const TEMP := 4242
const KEY_A := 1
const KEY_B := 2
const KEY_START := 8
const KEY_RIGHT := 16
const KEY_LEFT := 32
const KEY_UP := 64
const KEY_DOWN := 128

var failed := 0
var ss_detail := ""
var args := {}
var marker := MARK_A

func ok(name: String, cond: bool, detail := "") -> void:
	print("SLOTS %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _init() -> void:
	BetaScope.active = false
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else ""
	run()


func finish() -> void:
	print("SLOTS done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


func run_for(ms: int) -> void:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		await process_frame
		OS.delay_msec(5)


# frames driven by hand: the portal's own loop is paused (app_paused), the relay still polls on the process frames
func pump(m: Node, n: int, mask := 0) -> void:
	for i in n:
		m.core.set_keys(mask)
		m.core.run_frame()
		m.core.take_audio()
		if i % 20 == 19:
			await process_frame


func tap(m: Node, mask: int, hold := 4, wait := 30) -> void:
	await pump(m, hold, mask)
	await pump(m, wait, 0)


# a value of the game's own Lua (run_lua only says whether the chunk ran): logged and read back
func lv(m: Node, expr: String) -> String:
	m.core.take_logs()
	m.core.run_lua('console:log("SLOTSVAL " .. tostring(%s))' % expr)
	m.core.run_frame()
	var v := ""
	for line in m.core.take_logs():
		if line.contains("SLOTSVAL "):
			v = line.substr(line.find("SLOTSVAL ") + "SLOTSVAL ".length()).strip_edges()
	return v


func where(m: Node) -> String:
	return lv(m, 'coop.client.save:position() and (coop.client.save:position().group .. "," .. coop.client.save:position().map .. "," .. coop.client.save:position().x .. "," .. coop.client.save:position().y) or "none"')


func events(m: Node) -> String:
	return lv(m, 'table.concat(bl9_ev or {}, ",")')


func watch_events(m: Node) -> void:
	m.core.run_lua("bl9_ev = {}; local c = coop.client; local old = c.event; c.event = function(self, code, ...) bl9_ev[#bl9_ev + 1] = tostring(code); return old(self, code, ...) end")


func overworld(m: Node) -> bool:
	return lv(m, "coop.client.save:overworld()") == "true"


func free_now(m: Node) -> bool:
	return lv(m, "coop.client:_cp_still()") == "true"


# the library and the ROM the game starts from: a plain ROM is imported, a hack is a ROM plus its patch
func setup(main: Node) -> bool:
	await process_frame
	if args.get("patch", "") != "":
		main._picked_rom(args.rom)
		await process_frame
		main._picked_patch(args.patch)
		await process_frame
		var stored: Array = main.hacks.list()
		if stored.size() != 1:
			return false
		main.selected_rom = stored[0].sha1
		return true
	var imported: Dictionary = main.library.import_file(args.rom)
	if not imported.has("sha1"):
		return false
	main.selected_rom = imported.sha1
	return true


# START > SAVE with the keys, as the bench does (p56 saveAlone): the cursor goes to the SAVE action, A, then A until the game says saved
func start_save(m: Node) -> bool:
	m.core.run_lua("emu:write16(%d, 0)" % int(args.stat))
	var count := 0
	for k in 4:
		await tap(m, KEY_START, 4, 40)
		count = int(lv(m, "emu:read8(%d)" % (int(args.cnt))))
		if count > 0:
			break
		await tap(m, KEY_B, 4, 60)
	# the marker goes in once the menu is open: on FireRed the money read back 3000 after a START that had not opened the menu yet
	m.core.run_lua("assert(coop.client.save:set_money(%d))" % marker)
	var want := -1
	for i in min(count, 9):
		if int(lv(m, "emu:read8(%d)" % (int(args.act) + i))) == int(args.save):
			want = i
			break
	if want < 0:
		ss_detail = "want<0 count=%d first=%s" % [count, lv(m, "emu:read8(%d)" % int(args.act))]
		return false
	for i in 9:
		if int(lv(m, "emu:read8(%d)" % int(args.cur))) == want:
			break
		await tap(m, KEY_DOWN, 4, 10)
	await tap(m, KEY_A, 4, 60)
	for i in 30:
		if int(lv(m, "emu:read16(%d)" % int(args.stat))) == 1 and await free_now(m):
			return true
		await tap(m, KEY_A, 4, 60)
	ss_detail = ("want=%d count=%d cur=%s stat=%s ow=%s cb2=%s" % [want, count, lv(m, "emu:read8(%d)" % int(args.cur)), lv(m, "emu:read16(%d)" % int(args.stat)), lv(m, "coop.client.save:overworld()"), lv(m, "emu:read32(0x030022C4 + 4)")])
	return false




func hash_of(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"


func write_file(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


func spath(m: Node, sha: String, n: int) -> String:
	return ProjectSettings.globalize_path(m.library.save_path(sha, n))


func cpdir(m: Node, sha: String, n: int) -> String:
	return ProjectSettings.globalize_path(m.library.checkpoints_path(sha, n))


# the solo id an index names ("" when there is no index)
func solo_of(text: String) -> String:
	return Smoke.solo_id(text) if text != "" else ""


func index_text(m: Node, sha: String, n: int) -> String:
	var f := FileAccess.open(cpdir(m, sha, n).path_join("index.json"), FileAccess.READ)
	return f.get_as_text() if f != null else ""


# plays slot n alone (the picked slot, as the slot list's Play does) and continues from its save to the overworld, the core driven by hand
func enter(m: Node, n: int) -> bool:
	m.slot_pick = n
	m._play_alone(true)
	if m.core == null or m.playing_slot != n:
		ss_detail = "core %s slot %d vs %d" % [m.core != null, m.playing_slot, n]
		return false
	m.app_paused = true
	watch_events(m)
	for i in 40:
		if await overworld(m):
			break
		await tap(m, KEY_A if i % 2 == 0 else KEY_START, 4, 36)
	await pump(m, 240)
	for i in 12:
		if await free_now(m):
			break
		await tap(m, KEY_B, 4, 60)
	return await overworld(m)


func leave(m: Node) -> void:
	m._quit_to_lobby()
	await process_frame


func money(m: Node) -> String:
	return lv(m, "coop.client.save:money()")


# loads the solo checkpoint `id` (the Saves screen's own call) and waits for the money to come back to `want`
func load_checkpoint(m: Node, id: String, want: int) -> bool:
	m.core.run_lua(Smoke.cp_load_lua(id))
	for i in 40:
		await pump(m, 30)
		if await overworld(m) and money(m) == str(want):
			await pump(m, 60)
			return money(m) == str(want)
	return false


func slot_numbers(m: Node, sha: String) -> Array:
	var out := []
	for rec in m._slot_store().list(sha, m.cfg): # the list holds every place 1 to 6: the ones with a record or a game are the slots
		if rec.configured or rec.has_game:
			out.append(int(rec.slot))
	out.sort()
	return out


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://bl9a-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	var phase := int(args.get("phase", "1"))
	var a: Node = load("res://main.tscn").instantiate()
	root.add_child(a)
	await process_frame
	if phase == 1:
		await phase1(a)
	else:
		await phase2(a)
	finish()


func phase1(a: Node) -> void:
	ok("rom_ready", await setup(a))
	if failed > 0:
		return
	var sha: String = a.selected_rom
	var store: SlotStore = a._slot_store()
	var seed := FileAccess.get_file_as_bytes(args.sav)
	ok("seed_save_read", seed.size() >= 131072, str(seed.size()))
	# slot 1 is the pair's game (kind together), 2 and 3 are alone slots; each holds the seed save
	ok("slot_1_made", store.create(sha, "together", 1, {}, {}, a.cfg).get("slot", 0) == 1)
	ok("slot_2_made", store.create(sha, "alone", 2, {}, {}, a.cfg).get("slot", 0) == 2)
	ok("slot_3_made", store.create(sha, "alone", 3, {}, {}, a.cfg).get("slot", 0) == 3)
	for n in [1, 2, 3]:
		write_file(spath(a, sha, n), seed)
	var seed_hash := hash_of(spath(a, sha, 1))
	ok("three_slots_listed", slot_numbers(a, sha) == [1, 2, 3], str(slot_numbers(a, sha)))
	ok("three_slots_hold_a_game", a.library.save_info(sha, 1).saved and a.library.save_info(sha, 2).saved and a.library.save_info(sha, 3).saved)

	# ---- slot 2: played and saved ----
	ok("slot_2_in_the_overworld", await enter(a, 2), ss_detail)
	var m0 := money(a)
	ok("slot_2_seed_money_is_not_a_marker", m0 != str(MARK_A) and m0 != str(MARK_B) and m0 != "", m0)
	await pump(a, 60)
	marker = MARK_A
	ok("slot_2_start_save", await start_save(a), ss_detail)
	await pump(a, 240)
	var spot2 := await where(a)
	ok("slot_2_marker_in_ram", money(a) == str(MARK_A), money(a))
	await leave(a)
	ok("slot_2_file_changed", hash_of(spath(a, sha, 2)) != seed_hash)
	var hash2 := hash_of(spath(a, sha, 2))

	# ---- slot 3: its own game, a walk, a save, a portal checkpoint ----
	ok("slot_3_in_the_overworld", await enter(a, 3), ss_detail)
	ok("slot_3_starts_from_its_own_save", money(a) == m0, "%s vs %s" % [money(a), m0])
	var p0 := await where(a)
	var moved := false
	for key in [KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_UP]:
		await pump(a, 24, key)
		await pump(a, 30)
		if await where(a) != p0:
			moved = true
			break
	ok("slot_3_a_walk_moves_the_player", moved, p0)
	await pump(a, 60)
	marker = MARK_B
	ok("slot_3_start_save", await start_save(a), ss_detail)
	await pump(a, 240)
	var spot3 := await where(a)
	ok("slot_3_marker_in_ram", money(a) == str(MARK_B), money(a))
	a._open_saves()
	ok("slot_3_saves_screen_opens", a.saves_screen != null)
	var cp3 := cpdir(a, sha, 3)
	var before := DirAccess.get_files_at(cp3).size()
	a.saves_screen.save_solo_pressed.emit()
	await pump(a, 60)
	a._close_saves()
	var id := solo_of(index_text(a, sha, 3))
	ok("slot_3_checkpoint_taken", id != "" and DirAccess.get_files_at(cp3).size() > before and FileAccess.file_exists(cp3.path_join(id + ".ss")), "id '%s', %d files" % [id, DirAccess.get_files_at(cp3).size()])
	ok("slot_3_checkpoint_is_not_in_slot_2", not DirAccess.dir_exists_absolute(cpdir(a, sha, 2)) or solo_of(index_text(a, sha, 2)) == "")
	a.core.run_lua("assert(coop.client.save:set_money(%d))" % TEMP)
	ok("slot_3_money_changed_after_the_checkpoint", money(a) == str(TEMP), money(a))
	ok("slot_3_checkpoint_loads_the_old_state", await load_checkpoint(a, id, MARK_B), money(a))
	await leave(a)
	var hash3 := hash_of(spath(a, sha, 3))
	ok("slot_3_file_differs_from_slot_2", hash3 != hash2 and hash3 != seed_hash)
	ok("slot_1_untouched", hash_of(spath(a, sha, 1)) == seed_hash)

	# ---- switch back and forth: each slot shows its own state ----
	ok("back_in_slot_2", await enter(a, 2), ss_detail)
	ok("slot_2_shows_its_own_money", money(a) == str(MARK_A), money(a))
	ok("slot_2_shows_its_own_place", await where(a) == spot2, "%s vs %s" % [await where(a), spot2])
	await leave(a)
	ok("back_in_slot_3", await enter(a, 3), ss_detail)
	ok("slot_3_shows_its_own_money", money(a) == str(MARK_B), money(a))
	ok("slot_3_shows_its_own_place", await where(a) == spot3, "%s vs %s" % [await where(a), spot3])
	await leave(a)
	ok("saves_unchanged_by_reading", hash_of(spath(a, sha, 2)) == hash2 and hash_of(spath(a, sha, 3)) == hash3)

	var facts := {"sha": sha, "m0": m0, "spot2": spot2, "spot3": spot3, "cp_id": id, "seed": seed_hash, "h2": hash2, "h3": hash3, "index3": index_text(a, sha, 3),
		"slots": slot_numbers(a, sha)}
	var f := FileAccess.open(args.facts, FileAccess.WRITE)
	f.store_string(JSON.stringify(facts))
	f.close()
	ok("facts_written", FileAccess.file_exists(args.facts))


func phase2(a: Node) -> void:
	var facts: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args.facts))
	var sha: String = facts.sha
	a.selected_rom = sha
	ok("reopened_library_has_the_game", a.library.list().any(func(r): return r.sha1 == sha) or a.hacks.exists(sha))
	var store: SlotStore = a._slot_store()
	ok("reopened_slot_list_intact", slot_numbers(a, sha) == [1, 2, 3], str(slot_numbers(a, sha)))
	ok("reopened_kinds_intact", store.get_slot(sha, 1, a.cfg).get("kind") == "together" and store.get_slot(sha, 2, a.cfg).get("kind") == "alone" and store.get_slot(sha, 3, a.cfg).get("kind") == "alone")
	ok("reopened_slot_1_save_same_bytes", hash_of(spath(a, sha, 1)) == facts.seed)
	ok("reopened_slot_2_save_same_bytes", hash_of(spath(a, sha, 2)) == facts.h2)
	ok("reopened_slot_3_save_same_bytes", hash_of(spath(a, sha, 3)) == facts.h3)
	ok("reopened_checkpoint_index_same", index_text(a, sha, 3) == facts.index3 and solo_of(index_text(a, sha, 3)) == facts.cp_id)
	ok("reopened_checkpoint_file_there", FileAccess.file_exists(cpdir(a, sha, 3).path_join(str(facts.cp_id) + ".ss")))

	ok("reopened_slot_2_plays", await enter(a, 2), ss_detail)
	ok("reopened_slot_2_money", money(a) == str(MARK_A), money(a))
	ok("reopened_slot_2_place", await where(a) == facts.spot2, "%s vs %s" % [await where(a), facts.spot2])
	await leave(a)
	ok("reopened_slot_3_plays", await enter(a, 3), ss_detail)
	ok("reopened_slot_3_money", money(a) == str(MARK_B), money(a))
	a.core.run_lua("assert(coop.client.save:set_money(%d))" % TEMP)
	ok("reopened_money_changed", money(a) == str(TEMP), money(a))
	ok("reopened_checkpoint_loads", await load_checkpoint(a, str(facts.cp_id), MARK_B), money(a))
	await leave(a)

	# ---- copy the pair's game (slot 1) into the empty alone slot 4 ----
	var plan := SlotCopy.offer(store, a.library, sha, a.cfg, 4)
	ok("copy_offered_from_1_to_4", int(plan.get("from", 0)) == 1 and int(plan.get("to", 0)) == 4, str(plan))
	ok("copy_applied", SlotCopy.apply(store, a.library, sha, plan, a.cfg) == "")
	ok("copy_bytes_match_the_source", hash_of(spath(a, sha, 4)) == facts.seed and hash_of(spath(a, sha, 1)) == facts.seed)
	ok("copy_slot_is_alone_kind", store.get_slot(sha, 4, a.cfg).get("kind") == "alone")
	ok("copy_slot_listed", slot_numbers(a, sha) == [1, 2, 3, 4], str(slot_numbers(a, sha)))
	ok("copy_plays_with_the_source_money", await enter(a, 4), ss_detail)
	ok("copy_money_is_the_source_one", money(a) == str(facts.m0), "%s vs %s" % [money(a), facts.m0])
	await leave(a)
	ok("copy_left_the_other_saves_alone", hash_of(spath(a, sha, 2)) == facts.h2 and hash_of(spath(a, sha, 3)) == facts.h3)

	# ---- delete slot 3: its files and record go, the others stay ----
	ok("slot_3_has_a_checkpoint_before_delete", DirAccess.dir_exists_absolute(cpdir(a, sha, 3)))
	ok("delete_slot_3", store.delete(sha, 3, a.cfg) == "")
	ok("slot_3_save_gone", not FileAccess.file_exists(spath(a, sha, 3)))
	ok("slot_3_checkpoints_gone", not DirAccess.dir_exists_absolute(cpdir(a, sha, 3)))
	ok("slot_list_after_delete", slot_numbers(a, sha) == [1, 2, 4], str(slot_numbers(a, sha)))
	var names := Array(DirAccess.get_files_at(ProjectSettings.globalize_path(a.library.saves_dir)))
	names = names.filter(func(x): return str(x).begins_with(sha) and str(x).ends_with(".sav"))
	names.sort()
	var want := [sha + ".s4.sav", sha + ".sav", sha + ".solo.sav"]
	want.sort()
	ok("saves_folder_matches_the_slot_list", names == want, str(names))
	ok("the_others_are_intact", hash_of(spath(a, sha, 1)) == facts.seed and hash_of(spath(a, sha, 2)) == facts.h2 and hash_of(spath(a, sha, 4)) != "missing")
	var side := FileAccess.get_file_as_string(ProjectSettings.globalize_path(store.sidecar_path(sha)))
	var parsed: Variant = JSON.parse_string(side)
	ok("sidecar_on_disk_matches", parsed is Dictionary and parsed.get("slots", {}).keys().size() == 3 and not parsed.slots.has("3"), side.substr(0, 200))
