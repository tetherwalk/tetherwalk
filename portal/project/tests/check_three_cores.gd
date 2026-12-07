# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const COUNT_LUA := "t3_frames = 0; t3_cb = callbacks:add('frame', function() t3_frames = t3_frames + 1 end)"

var failed := 0
var shell: Control


func ok(name: String, cond: bool, detail := "") -> void:
	print("T3 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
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
	print("T3 done failed=%d" % failed)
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


func run(a: Dictionary) -> void:
	var scratch := ProjectSettings.globalize_path("user://t3-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	var imported: Dictionary = first.library.import_file(a.get("rom", ""))
	ok("rom_imported_into_the_scratch_library", imported.has("sha1"), str(imported))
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
	# The shell asks the relay for a trio room (n=3) when three seats exist at Play, so all three reach in_room. Wait for all three.
	var end := Time.get_ticks_msec() + 120000
	while Time.get_ticks_msec() < end and not shell.all_in_room():
		await process_frame
		OS.delay_msec(5)
	await _run_for(3000)
	var st := []
	for m in shell.mains:
		st.append(str(m.status).substr(0, 80))
	ok("seats_1_and_2_in_room", shell.mains[0].status.get("in_room", false) and shell.mains[1].status.get("in_room", false), "stage %s | %s" % [shell.stage, " | ".join(st)])
	ok("all_three_seats_in_room", shell.all_in_room(), "stage %s | %s" % [shell.stage, " | ".join(st)])
	var distinct := true
	for i in 3:
		ok("seat_%d_has_a_core" % (i + 1), shell.mains[i].core != null)
		for j in range(i + 1, 3):
			distinct = distinct and shell.mains[i].core != shell.mains[j].core
	ok("three_distinct_cores_one_process", distinct)
	if failed > 0:
		finish()
		return
	# frames advance on all three: a counter in each core's own Lua, read after the shell ran for a while
	for i in 3:
		ok("seat_%d_counter_installed" % (i + 1), shell.mains[i].core.run_lua(COUNT_LUA))
	await _run_for(1500)
	var marks := []
	for i in 3:
		ok("seat_%d_frames_advance" % (i + 1), shell.mains[i].core.run_lua("assert(t3_frames > 30, tostring(t3_frames)); t3_mark = t3_frames"))
	await _run_for(1000)
	for i in 3:
		ok("seat_%d_frames_keep_advancing" % (i + 1), shell.mains[i].core.run_lua("assert(t3_frames > t3_mark + 15, tostring(t3_frames - t3_mark))"))
	# a trio battle fixture on the live cores: seats 1 and 2 fight, seat 3 is the reserve and watches seat 1
	var sz := Vector2(1920, 1080)
	shell.show_one_view(sz)
	var real := []
	for m in shell.mains:
		real.append(m.status)
	fight(0, "fight")
	fight(1, "fight")
	fight(2, "watch", 0)
	shell._process(0.016)
	var big: Rect2 = shell.rects[0]
	var big2: Rect2 = shell.rects[1]
	var res: Rect2 = shell.rects[2]
	var win := Rect2(Vector2.ZERO, sz)
	ok("battle_is_two_big_tiles_and_the_reserve_tile", shell.ov_kind in ["top_side", "top_stacked"] and big.size.x > 0 and big2.size.x > 0 and res.size.x > 0, shell.ov_kind)
	ok("battle_tiles_fill_the_window_without_overlap", not big.intersects(big2) and not big.intersects(res) and not big2.intersects(res) and win.encloses(big) and win.encloses(big2) and win.encloses(res), "%s %s %s" % [big, big2, res])
	ok("reserve_tile_is_smaller_and_readable", res.size.x < big.size.x and res.size.x >= 320.0 and is_equal_approx(res.size.x / res.size.y, 1.5), str(res))
	# the reserve tile is fed from seat 1's live core: its own picture, at the battle link's pace, more than once as the game runs
	var link: Node = shell.mains[2].battle_link
	ok("reserve_has_its_battle_link", link != null)
	if link != null:
		var img: Image = shell.mains[0].core.get_image()
		ok("fighter_core_gives_a_real_picture", img != null and img.get_width() == 240 and img.get_height() == 160, str(img))
		var before: int = shell.fed
		shell._feed_ms = -100000
		shell._feed_reserve()
		ok("reserve_tile_takes_the_live_picture", shell.fed == before + 1 and link.pic.visible)
		var t_end := Time.get_ticks_msec() + 1500
		while Time.get_ticks_msec() < t_end:
			await process_frame
			fight(0, "fight") # the seats' own status refresh puts the real status back each frame: the fixture is set again
			fight(1, "fight")
			fight(2, "watch", 0)
			OS.delay_msec(5)
		ok("reserve_tile_keeps_being_fed_as_the_game_runs", shell.fed >= before + 5, "fed %d -> %d" % [before, shell.fed])
	for i in 3:
		shell.mains[i].status = real[i]
	finish()


# Lets the shell and its three cores run for ms
func _run_for(ms: int) -> void:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		await process_frame
		OS.delay_msec(5)
