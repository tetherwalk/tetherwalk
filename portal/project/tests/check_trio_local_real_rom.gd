# SPDX-License-Identifier: GPL-3.0-or-later

# the trio through the release's Local game on a REAL ROM of any family, hacks included. ONE process,
# the shell with three seats, three real mGBA cores with the real Lua client. It covers, per family: three seats join by the code, the third
# seat's game runs, the trio battle with the live reserve tile, seat 3 losing its connection and joining again (a new game on the same
# seat, the same code), and seat 3 leaving for good so the pair goes on as a duo (frames and room kept on seats 1 and 2).
# Args after "--": --rom=PATH [--patch=PATH --id=HACK_ID]. COOP_PORTAL_ROMS is a scratch library, COOP_PORTAL_CFG is unset.
# COOP_LOCAL_PORT / COOP_PHONE_PORT_BASE give the check its own ports. Prints "TRIO name=ok|FAIL detail" and "TRIO done failed=N".
extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const Portal := preload("res://portal.gd")
const COUNT_LUA := "bl4_frames = 0; bl4_cb = callbacks:add('frame', function() bl4_frames = bl4_frames + 1 end)"

var failed := 0
var shell: Control


func ok(name: String, cond: bool, detail := "") -> void:
	print("TRIO %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _init() -> void:
	BetaScope.active = false
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	run(a)


func finish() -> void:
	print("TRIO done failed=%d" % failed)
	var code := 1 if failed > 0 else 0
	if shell != null:
		shell.quit_both()
		ok("quit_both_released_the_locks", not Seats.taken(1) and not Seats.taken(2) and not Seats.taken(3))
	quit(code)


func fight(i: int, role: String, watch := -1) -> void:
	var b := {"on": true, "fight": role == "fight", "seat": i}
	if watch >= 0:
		b["watch"] = watch
	shell.mains[i].status = {"battle": b} if role != "" else {}


func run_for(ms: int) -> void:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		await process_frame
		OS.delay_msec(5)


func wait_room(n: int, ms: int) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		var all := true
		for i in n:
			all = all and shell.mains[i].status.get("in_room", false) and shell.mains[i].core != null
		if all:
			return true
		await process_frame
		OS.delay_msec(5)
	return false


# frames advance on the seats given: a counter in each core's own Lua, read after the shell ran for a while
func frames_run(seats: Array, label: String) -> void:
	for i in seats:
		ok("%s_seat_%d_counter" % [label, i + 1], shell.mains[i].core.run_lua(COUNT_LUA))
	await run_for(1500)
	for i in seats:
		ok("%s_seat_%d_frames_advance" % [label, i + 1], shell.mains[i].core.run_lua("assert(bl4_frames > 30, tostring(bl4_frames))"))


func run(a: Dictionary) -> void:
	var scratch := ProjectSettings.globalize_path("user://bl4t-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	if a.get("patch", "") != "":
		first._picked_rom(a.get("rom", ""))
		await process_frame
		first._picked_patch(a.patch)
		await process_frame
		var stored: Array = first.hacks.list()
		ok("patch_became_the_selected_hack", stored.size() == 1 and first.selected_rom == stored[0].sha1, str(stored.size()))
		if failed > 0:
			finish()
			return
	else:
		var imported: Dictionary = first.library.import_file(a.get("rom", ""))
		ok("rom_imported", imported.has("sha1"), str(imported))
		if not imported.has("sha1"):
			finish()
			return
		first.selected_rom = imported.sha1
	ok("shell_enters", TwoPlayers.enter(first) == "")
	shell = TwoPlayers.active
	await process_frame
	ok("third_seat_joins", shell.add_third_seat() == "" and shell.mains.size() == 3 and Seats.taken(3))
	await process_frame
	var tog: String = shell.play_together()
	ok("play_together_starts", tog == "", "%s %s" % [tog, shell.stage])
	ok("three_seats_in_room_by_the_code", await wait_room(3, 150000), "stage %s" % shell.stage)
	if failed > 0:
		finish()
		return
	await run_for(2000)
	await frames_run([0, 1, 2], "trio")
	# the trio battle fixture with the live reserve tile
	shell.show_one_view(Vector2(1920, 1080))
	var real := []
	for m in shell.mains:
		real.append(m.status)
	fight(0, "fight")
	fight(1, "fight")
	fight(2, "watch", 0)
	shell._process(0.016)
	ok("battle_has_the_reserve_tile", shell.ov_kind in ["top_side", "top_stacked"] and shell.rects[2].size.x > 0, shell.ov_kind)
	var link: Node = shell.mains[2].battle_link
	ok("reserve_has_its_battle_link", link != null)
	if link != null:
		var before: int = shell.fed
		shell._feed_ms = -100000
		shell._feed_reserve()
		ok("reserve_tile_takes_the_live_picture", shell.fed == before + 1 and link.pic.visible)
	for i in 3:
		shell.mains[i].status = real[i]
	await run_for(1000)
	# seat 3's connection falls while its game goes on: the client reconnects by itself to the same room and seat (RECONNECT_EVERY)
	var m3: Node = shell.mains[2]
	m3._as_seat()
	m3.core.run_lua("coop.client:disconnect('lost', 'bl4 probe')")
	Seats.current = 0
	await run_for(2000)
	await frames_run([0, 1], "after_drop")
	ok("seats_1_2_stay_in_the_room", shell.mains[0].status.get("in_room", false) and shell.mains[1].status.get("in_room", false), str(shell.mains[0].status).substr(0, 120))
	var back := await wait_room(3, 90000)
	ok("seat_3_rejoined_the_room", back, str(m3.status).substr(0, 160))
	if back:
		await frames_run([0, 1, 2], "rejoined")
	# seat 3's app closes (its game is unloaded, no "leave" sent): the seat stays reserved, seats 1 and 2 go on
	m3._as_seat()
	m3._quit_to_lobby()
	Seats.current = 0
	await run_for(3000)
	ok("seat_3_game_is_closed", m3.core == null)
	ok("seats_1_2_keep_their_games", shell.mains[0].core != null and shell.mains[1].core != null)
	await frames_run([0, 1], "after_app_close")
	# The app is opened again and joins with the same code. A fresh join carries no seat; the room has no free seat but seat 3 is
	# away, so the relay gives it back (before the fix it answered room_full and the player never came back). The closest the shell
	# allows to a process restart: the core and its client are gone (above), and _play builds a new core and a new client from scratch.
	m3._as_seat()
	m3._play(Portal.ANY_ROOM, "127.0.0.1:%d" % Portal.LOCAL_PORT, true, false)
	Seats.current = 0
	ok("seat_3_has_a_core_again", m3.core != null)
	var fresh := await wait_room(3, 60000)
	ok("seat_3_rejoins_after_app_restart", fresh, "not in the room: " + str(m3.status).substr(0, 200))
	if fresh:
		await frames_run([0, 1, 2], "restarted")
	# seat 3 leaves for good: the shell goes back to two seats and the duo goes on
	m3._as_seat()
	m3._quit_to_lobby()
	Seats.current = 0
	await run_for(1500)
	ok("seat_3_removed", shell.remove_last_seat() == "" and shell.mains.size() == 2 and not Seats.taken(3))
	await run_for(2000)
	await frames_run([0, 1], "duo")
	ok("duo_still_in_room", shell.mains[0].status.get("in_room", false) and shell.mains[1].status.get("in_room", false), str(shell.mains[1].status).substr(0, 120))
	finish()
