# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const Portal := preload("res://portal.gd")
const MARKER := 7777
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
var shell: Control


func ok(name: String, cond: bool, detail := "") -> void:
	print("ALONE %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _init() -> void:
	BetaScope.active = false
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else ""
	run()


func finish() -> void:
	print("ALONE done failed=%d" % failed)
	if shell != null:
		shell.quit_both()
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
	m.core.run_lua('console:log("ALONEVAL " .. tostring(%s))' % expr)
	m.core.run_frame()
	var v := ""
	for line in m.core.take_logs():
		if line.contains("ALONEVAL "):
			v = line.substr(line.find("ALONEVAL ") + "ALONEVAL ".length()).strip_edges()
	return v


func where(m: Node) -> String:
	return lv(m, 'coop.client.save:position() and (coop.client.save:position().group .. "," .. coop.client.save:position().map .. "," .. coop.client.save:position().x .. "," .. coop.client.save:position().y) or "none"')


func events(m: Node) -> String:
	return lv(m, 'table.concat(bl4_ev or {}, ",")')


func watch_events(m: Node) -> void:
	m.core.run_lua("bl4_ev = {}; local c = coop.client; local old = c.event; c.event = function(self, code, ...) bl4_ev[#bl4_ev + 1] = tostring(code); return old(self, code, ...) end")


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
	m.core.run_lua("assert(coop.client.save:set_money(%d))" % MARKER)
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


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://bl4s-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""

	# ---- the first run: alone ----
	var a: Node = load("res://main.tscn").instantiate()
	root.add_child(a)
	ok("rom_ready", await setup(a))
	if failed > 0:
		finish()
		return
	var sha: String = a.selected_rom
	a._play_alone(true)
	ok("play_alone_starts", a.core != null and a.solo_quiet and a.playing_local, "core %s quiet %s" % [a.core != null, a.solo_quiet])
	if a.core == null:
		finish()
		return
	var slot: int = a.playing_slot
	ok("a_new_slot_has_no_save_yet", not a.library.save_info(sha, slot).saved)
	a.app_paused = true
	watch_events(a)
	a.core.run_lua("bl4_frames = 0; callbacks:add('frame', function() bl4_frames = bl4_frames + 1 end)")
	await pump(a, 300)
	ok("new_game_frames_advance", int(lv(a, "bl4_frames")) >= 300, lv(a, "bl4_frames"))
	# the game's first hours are not this check's business: the slot is seeded with a native save from the bench (p460, a character
	# standing in the overworld) and Continue takes it from the title screen, as a player's next session does
	a._quit_to_lobby()
	var seed := FileAccess.get_file_as_bytes(args.sav)
	ok("seed_save_read", seed.size() >= 131072, str(seed.size()))
	var dst: String = ProjectSettings.globalize_path(a.library.save_path(sha, slot))
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	var fw := FileAccess.open(dst, FileAccess.WRITE)
	fw.store_buffer(seed)
	fw.close()
	ok("seeded_slot_has_a_save", a.library.save_info(sha, slot).saved)
	a._play_alone(true)
	ok("seeded_play_alone_starts", a.core != null and a.solo_quiet and a.playing_slot == slot, "slot %d vs %d" % [a.playing_slot, slot])
	a.app_paused = true
	watch_events(a)
	var got := false
	for i in 40:
		if await overworld(a):
			got = true
			break
		await tap(a, KEY_A if i % 2 == 0 else KEY_START, 4, 36)
	await pump(a, 240)
	for i in 12:
		if await free_now(a):
			break
		await tap(a, KEY_B, 4, 60)
	ok("alone_in_the_overworld", await overworld(a))
	ok("alone_the_game_is_free", await free_now(a))
	var p0 := await where(a)
	var moved := false
	for key in [KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_UP]:
		await pump(a, 24, key)
		await pump(a, 30)
		if await where(a) != p0:
			moved = true
			break
	ok("alone_a_walk_moves_the_player", moved, p0)
	await pump(a, 60)
	# "Save now" from the Saves screen: a checkpoint, no refusal, no waiting notice
	a._open_saves()
	ok("saves_screen_opens", a.saves_screen != null)
	var cp_dir: String = ProjectSettings.globalize_path(a.library.checkpoints_path(sha, slot))
	var before := DirAccess.get_files_at(cp_dir).size()
	a.saves_screen.save_solo_pressed.emit()
	await pump(a, 30)
	ok("save_now_took_the_checkpoint", DirAccess.get_files_at(cp_dir).size() > before and lv(a, "coop.client.cp_solo_want") == "nil", "%d files, want %s" % [DirAccess.get_files_at(cp_dir).size(), lv(a, "coop.client.cp_solo_want")])
	ok("save_now_no_refusal", not events(a).contains("not_possible"), events(a))
	a._close_saves()
	await pump(a, 30)
	# a value the checkpoint does not have, then the game's own save
	ok("marker_written", a.core.run_lua("assert(coop.client.save:set_money(%d))" % MARKER))
	var spot := await where(a)
	var ssr: bool = await start_save(a)
	ok("start_save_works_alone", ssr, ss_detail)
	ok("start_save_no_refusal", not events(a).contains("not_possible"), events(a))
	await pump(a, 240)
	ok("marker_still_in_ram", lv(a, "coop.client.save:money()") == str(MARKER), lv(a, "coop.client.save:money()"))
	a._quit_to_lobby()
	ok("the_game_save_is_on_disk", a.library.save_info(sha, slot).saved)
	a.relay.stop()
	a.relay = null
	root.remove_child(a)
	a.free()
	await process_frame

	# ---- the portal is reopened: same folders, same slot ----
	var b: Node = load("res://main.tscn").instantiate()
	root.add_child(b)
	await process_frame
	b.selected_rom = sha
	ok("reopened_still_holds_the_save", b.library.save_info(sha, slot).saved)
	var why: String = TwoPlayers.enter(b)
	ok("shell_enters", why == "", why)
	shell = TwoPlayers.active
	await process_frame
	b._as_seat()
	b._play_alone(true)
	Seats.current = 0
	ok("reopened_play_alone_starts", b.core != null and b.solo_quiet and b.playing_slot == slot, "slot %d vs %d" % [b.playing_slot, slot])
	if b.core == null:
		finish()
		return
	b.app_paused = true
	watch_events(b)
	var reached := false
	for i in 40:
		if await overworld(b):
			reached = true
			break
		await tap(b, KEY_A if i % 2 == 0 else KEY_START, 4, 36)
	ok("reopened_continues_to_the_overworld", reached)
	# FireRed/LeafGreen: the overworld shows while the CONTINUE recap still replays and moves the player; the saved place is back only when it ends
	for i in 60:
		if lv(b, "coop.client:_ql_replaying()") != "true":
			break
		await pump(b, 60)
	await pump(b, 200)
	ok("reopened_money_is_the_saved_one", lv(b, "coop.client.save:money()") == str(MARKER), lv(b, "coop.client.save:money()"))
	ok("reopened_same_place", await where(b) == spot, "%s vs %s" % [await where(b), spot])

	# ---- go find a partner: the solo game becomes a pair game, the save stays ----
	b.app_paused = false
	b._as_seat()
	b._join_from_menu("")
	Seats.current = 0
	ok("looking_for_a_partner_ends_the_quiet", not b.solo_quiet)
	var host_up := false
	var t_end := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < t_end and not host_up:
		await process_frame
		OS.delay_msec(5)
		host_up = b.status.get("in_room", false)
	ok("seat_1_hosts_a_room", host_up, str(b.status).substr(0, 160))
	var c: Node = shell.mains[1]
	c._as_seat()
	c.selected_rom = sha
	c._play(Portal.ANY_ROOM, "127.0.0.1:%d" % Portal.LOCAL_PORT, true, false)
	Seats.current = 0
	ok("seat_2_starts", c.core != null)
	var paired := false
	t_end = Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < t_end and not paired:
		await process_frame
		OS.delay_msec(5)
		paired = b.status.get("partner", false) and c.status.get("in_room", false)
	ok("the_partner_joined", paired, "%s | %s" % [str(b.status).substr(0, 120), str(c.status).substr(0, 120)])
	await run_for(3000)
	ok("pair_game_runs_with_the_solo_save", lv(b, "coop.client.save:money()") == str(MARKER), lv(b, "coop.client.save:money()"))
	ok("pair_game_still_there_after_joining", await where(b) == spot or await overworld(b), await where(b))
	ok("pair_game_save_file_intact", b.library.save_info(sha, slot).saved)
	ok("pair_game_no_longer_quiet", not b.solo_quiet and b.status.get("partner", false))
	finish()
