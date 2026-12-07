# SPDX-License-Identifier: GPL-3.0-or-later

# the host side of the "phone as controller" end-to-end test. The REAL portal shell runs a REAL core on a
# REAL ROM; seat 1 plays the seeded save alone, then a pair game starts with the phone seat (seat 2), and a REAL browser (Playwright, driven by
# portal/phone-controller-real-game.test.mjs) is the phone: it loads the page this process serves, pairs by the link or by the code, presses the touch pad.
# This process is a small command server: the test writes <ctl>/<n>.cmd (JSON {"cmd": ..., ...}) and reads <ctl>/<n>.res (JSON). The commands:
#   info                       -> phone state, connected, mask, link token, code, pictures and bytes sent, the seats' game flags
#   seat1_overworld            -> seat 1 plays the seeded save alone, driven by hand, until the overworld ({"ok": bool})
#   pair                       -> seat 1 looks for a partner and the phone seat joins over loopback; waits until both are in the pair game
#   lua {"seat": 0|1, "expr"}  -> a value of the game's own Lua on that seat (read back through a "SMK-" console line)
#   disconnect                 -> the seat's Disconnect button; quit_phone -> the seat's quit; quit -> end
# Args after "--": --rom=PATH [--patch=PATH] --sav=PATH --ctl=DIR. The phone port base comes from COOP_PHONE_PORT_BASE. COOP_PORTAL_CFG unset.
# Prints "PHONEPAGE name=value" lines; the test reads the answers from the files, the lines are for the log.
extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const Portal := preload("res://portal.gd")
const PhoneSeat := preload("res://phone_seat.gd")
const PhoneControl := preload("res://phone_control.gd")
const KEY_A := 1
const KEY_B := 2
const KEY_START := 8

var args := {}
var shell: Control
var first: Node
var sha := ""
var slot := 1
var quitting := false


func _init() -> void:
	BetaScope.active = false
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else ""
	run()


func say(name: String, v: Variant = "") -> void:
	print("PHONEPAGE %s=%s" % [name, str(v)])


func run_for(ms: int) -> void:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		await process_frame
		OS.delay_msec(5)


# frames driven by hand on a seat whose own loop is paused (app_paused)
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


# A value of the game's own Lua on seat m: a "SMK-" console line is kept by main.gd (_smoke_line) instead of being routed as a game line
func lv(m: Node, expr: String) -> String:
	if m == null or m.core == null:
		return "nocore"
	m._smoke_line = ""
	m.core.run_lua('console:log("SMK-" .. tostring(%s))' % expr)
	var t_end := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < t_end:
		if m._smoke_line != "":
			break
		if m.app_paused:
			m.core.run_frame()
			for raw in m.core.take_logs():
				m._on_core_line(raw)
		else:
			await process_frame
			OS.delay_msec(2)
	return m._smoke_line.trim_prefix("SMK-").strip_edges()


func setup_rom(main: Node) -> bool:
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


func overworld(m: Node) -> bool:
	return await lv(m, "coop.client.save:overworld()") == "true"


func free_now(m: Node) -> bool:
	return await lv(m, "coop.client:_cp_still()") == "true"


func info() -> Dictionary:
	var c: Node = PhoneControl.instance
	var srv = c.server(2)
	var b: Node = shell.mains[1] if shell != null and shell.mains.size() > 1 else null
	var ps: Node = b.phone_seat if b != null else null
	return {
		"state": ps.state() if ps != null else "none", "connected": srv.connected(), "mask": c.mask_of(2), "token": srv.token, "code": srv.code,
		"port": srv.port, "sent": srv.stats.get("sent", 0), "bytes": srv.stats.get("bytes", 0), "page_stats": srv.page_stats, "last_event": srv.last_event,
		"seat1_core": shell.mains[0].core != null if shell != null else false, "seat2_core": b != null and b.core != null,
		"seat2_in_room": b != null and b.status.get("in_room", false), "seat1_partner": shell != null and shell.mains[0].status.get("partner", false),
		"seat2_paused": b != null and b.app_paused, "views_sent": ps.views_sent if ps != null else 0,
	}


# seat 1 alone in the overworld from the seeded save, driven by hand (the pair game starts once the phone is in)
func seat1_overworld() -> bool:
	var a: Node = shell.mains[0]
	a._as_seat()
	a._play_alone(true)
	Seats.current = 0
	if a.core == null or a.playing_slot != slot:
		say("seat1_start_failed", "core %s slot %s" % [a.core != null, a.playing_slot])
		return false
	a.app_paused = true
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
	return got and await overworld(a)


func pair() -> bool:
	var a: Node = shell.mains[0]
	var b: Node = shell.mains[1]
	a.app_paused = false
	a._as_seat()
	a._join_from_menu("")
	Seats.current = 0
	var t_end := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < t_end and not a.status.get("in_room", false):
		await process_frame
		OS.delay_msec(5)
	if not a.status.get("in_room", false):
		say("seat1_no_room", str(a.status).substr(0, 200))
		return false
	b._as_seat()
	b.selected_rom = sha
	# the phone seat holds the same save on its own side (a pair game needs a save on both devices: the joint start of the release's Local game)
	var dst: String = ProjectSettings.globalize_path(b.library.save_path(sha, slot))
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	var fw := FileAccess.open(dst, FileAccess.WRITE)
	fw.store_buffer(FileAccess.get_file_as_bytes(args.sav))
	fw.close()
	b.slot_pick = slot
	b._play(Portal.ANY_ROOM, "127.0.0.1:%d" % Portal.LOCAL_PORT, true, false)
	Seats.current = 0
	say("seat2_slot", "playing_slot=%s seeded_slot=%s saved_there=%s path=%s" % [b.playing_slot, slot, b.library.save_info(sha, b.playing_slot).saved, dst])
	if b.core == null:
		say("seat2_no_core")
		return false
	t_end = Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < t_end and not (a.status.get("partner", false) and b.status.get("in_room", false)):
		await process_frame
		OS.delay_msec(5)
	return a.status.get("partner", false) and b.status.get("in_room", false)


func handle(c: Dictionary) -> Dictionary:
	match str(c.get("cmd", "")):
		"info":
			return info()
		"seat1_overworld":
			return {"ok": await seat1_overworld()}
		"pair":
			return {"ok": await pair()}
		"lua":
			return {"value": await lv(shell.mains[int(c.get("seat", 0))], str(c.get("expr", "nil")))}
		"disconnect":
			shell.mains[1].phone_seat.disconnect_phone()
			return {"ok": true}
		"quit_phone":
			shell.mains[1].phone_seat.quit_player()
			return {"ok": true}
		"quit":
			quitting = true
			return {"ok": true}
	return {"error": "unknown command"}


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://bl9p-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	PhoneSeat.lan_ip = "127.0.0.1"
	var ctl: String = args.get("ctl", "")
	first = load("res://main.tscn").instantiate()
	root.add_child(first)
	if not await setup_rom(first):
		say("rom_failed")
		quit(2)
		return
	sha = first.selected_rom
	# the slot is seeded with a native save (the bench's p460: a character in the overworld); seat 1 continues from it
	first._play_alone(true)
	slot = first.playing_slot
	await run_for(300)
	first._quit_to_lobby()
	var seed := FileAccess.get_file_as_bytes(args.sav)
	var dst: String = ProjectSettings.globalize_path(first.library.save_path(sha, slot))
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	var fw := FileAccess.open(dst, FileAccess.WRITE)
	fw.store_buffer(seed)
	fw.close()
	if not first.library.save_info(sha, slot).saved:
		say("seed_failed")
		quit(2)
		return
	var why := PhoneSeat.add_player(first)
	shell = TwoPlayers.active
	if why != "" or shell == null or shell.mains.size() != 2:
		say("add_player_failed", why)
		quit(2)
		return
	shell.mains[1].phone_seat.stage_auto = false
	await process_frame
	var srv = PhoneControl.instance.server(2)
	say("ready", "port=%d" % srv.port)
	# the command loop
	var n := 1
	while not quitting:
		await process_frame
		OS.delay_msec(5)
		var f := "%s/%d.cmd" % [ctl, n]
		if not FileAccess.file_exists(f):
			continue
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(f))
		var res: Dictionary = await handle(parsed) if parsed is Dictionary else {"error": "bad json"}
		var w := FileAccess.open("%s/%d.tmp" % [ctl, n], FileAccess.WRITE)
		w.store_string(JSON.stringify(res))
		w.close()
		DirAccess.rename_absolute("%s/%d.tmp" % [ctl, n], "%s/%d.res" % [ctl, n])
		n += 1
	say("done")
	shell.quit_both()
	quit(0)
