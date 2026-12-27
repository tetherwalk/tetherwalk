# SPDX-License-Identifier: GPL-3.0-or-later

# Two players in an online room of a server on ANOTHER device, on a REAL ROM, through a proxy that counts what they send and can slow the line or
# cut it: portal/online-lan.mjs starts this check. Both walk about all the time; every cut must end with both back in the room by themselves.
# Args after "--": --rom=PATH --sav=SAVE --server=HOST:PORT --ctl=DIR --seconds=N (walking) --cuts=N --runs=N (commands the tool runs) --after=N (seconds each one gets)
# [--ca=FILE] (the authority of a test server's certificate: then --server is "tls://HOST:PORT").
# Prints "ONLINEO name=ok|FAIL detail", "ONLINEP name_ms=N" and "ONLINEO done failed=N".
extends "res://tests/check_online_return.gd"


# both walk about for `seconds`; how many times each one's picture of the other moved, and the longest time it stood still (ms)
func stroll(ms: Array, seconds: int) -> Dictionary:
	var seen := ["", ""]
	var moves := [0, 0]
	var since := [Time.get_ticks_msec(), Time.get_ticks_msec()]
	var longest := 0
	var t_end := Time.get_ticks_msec() + seconds * 1000
	var i := 0
	while Time.get_ticks_msec() < t_end:
		for n in 2:
			ms[n]._smoke_keys = [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN][(i / 2 + n) % 4]
		await run_for(320)
		for n in 2:
			ms[n]._smoke_keys = 0
			var g := ghost(ms[n])
			if g != seen[n]:
				longest = maxi(longest, Time.get_ticks_msec() - since[n])
				since[n] = Time.get_ticks_msec()
				seen[n] = g
				moves[n] += 1
		await run_for(120)
		i += 1
	return {"moves": moves, "longest": longest}


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://olan-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	var imported: Dictionary = first.library.import_file(args.get("rom", ""))
	ok("rom_imported", imported.has("sha1"), str(imported))
	if not imported.has("sha1"):
		finish()
		return
	sha = imported.sha1
	first.selected_rom = sha
	ok("shell_enters", TwoPlayers.enter(first) == "")
	shell = TwoPlayers.active
	await process_frame
	var h: Node = shell.mains[0]
	var g: Node = shell.mains[1]
	for m: Node in [h, g]:
		m._as_seat()
		m.selected_rom = sha
		m.online_rooms = true
		Settings.set_server(m.cfg, args.server)
		if args.has("ca"):
			m.bridge_roots = X509Certificate.new()
			ok("ca_loaded", m.bridge_roots.load(args.ca) == OK)
		m.overlay_prefs.set_value("game_box", false)
		m._refresh_play()
		Seats.current = 0
	ok("seeded_saves", seed_save(h) and seed_save(g))

	var t0 := Time.get_ticks_msec()
	press(h, h.find_child("CreateRoom", true, false) as Button)
	ok("create_room", await play_slot_one(h) and await wait_for(func(): return in_room(h), 60000), st(h))
	print("ONLINEP create_ms=%d" % (Time.get_ticks_msec() - t0))
	t0 = Time.get_ticks_msec()
	g._as_seat()
	g.room_edit.text = room_of(h)
	g._room_edited()
	Seats.current = 0
	press(g, g.join_button)
	ok("join_by_the_code", await play_slot_one(g) and await wait_for(func(): return both_in_room(h, g), 90000), "%s | %s" % [st(h), st(g)])
	print("ONLINEP join_ms=%d" % (Time.get_ticks_msec() - t0))
	ok("both_reach_the_overworld", await to_overworld([h, g]))
	ok("both_games_free", await free_games([h, g]))
	if failed > 0:
		finish()
		return

	await tell("mark walk")
	var walk := await stroll([h, g], int(args.get("seconds", "60")))
	await tell("mark end")
	ok("each_sees_the_other_move", walk.moves[0] >= 5 and walk.moves[1] >= 5, str(walk))
	print("ONLINEP moves_seen=%d,%d longest_still_ms=%d" % [walk.moves[0], walk.moves[1], walk.longest])

	for i in int(args.get("runs", "0")): # something done to the server while both play: only the time without news of the other counts
		ok("run_%d" % (i + 1), await tell("run %d" % i))
		walk = await stroll([h, g], int(args.get("after", "60")))
		ok("back_after_run_%d" % (i + 1), await wait_for(func(): return both_in_room(h, g), 90000), "%s | %s" % [st(h), st(g)])
		print("ONLINEP run_%d_longest_still_ms=%d" % [i + 1, walk.longest])
		await free_games([h, g])
		walk = await stroll([h, g], 12)
		ok("moving_after_run_%d" % (i + 1), walk.moves[0] >= 2 and walk.moves[1] >= 2, str(walk))

	for i in int(args.get("cuts", "0")):
		var kind: String = ["cut", "silence", "cut one"][i % 3]
		ok("cut_%d" % (i + 1), await tell(kind))
		await run_for(1500) # a cut that nobody has noticed yet is not a return
		t0 = Time.get_ticks_msec()
		if kind == "silence": # nobody is told: each side must find out by itself
			await wait_for(func(): return not both_in_room(h, g), 60000)
		ok("back_after_%s_%d" % [kind.replace(" ", "_"), i + 1], await wait_for(func(): return both_in_room(h, g), 90000), "%s | %s" % [st(h), st(g)])
		print("ONLINEP back_%d_%s_ms=%d" % [i + 1, kind.replace(" ", "_"), Time.get_ticks_msec() - t0 + 1500])
		await free_games([h, g])
		walk = await stroll([h, g], 12)
		ok("moving_after_%d" % (i + 1), walk.moves[0] >= 2 and walk.moves[1] >= 2, str(walk))
	finish()
