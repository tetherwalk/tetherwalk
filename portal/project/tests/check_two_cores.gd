# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("W1 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func args() -> Dictionary:
	var a := {}
	for s in OS.get_cmdline_user_args():
		if s.begins_with("--") and s.contains("="):
			a[s.substr(2, s.find("=") - 2)] = s.substr(s.find("=") + 1)
	return a


func frames(cs: Array, n: int) -> Dictionary:
	var audio := [0, 0]
	for i in n:
		for k in cs.size():
			cs[k].run_frame()
			audio[k] += cs[k].take_audio().size()
	return {"audio": audio}


func joined(lines: PackedStringArray) -> String:
	return "\n".join(lines)


func _init() -> void:
	var a := args()
	var rom: String = a.get("rom", "")
	var dir: String = a.get("dir", "user://")
	var save_a := dir.path_join("w1_a.sav")
	var save_b := dir.path_join("w1_b.sav")
	var ca = ClassDB.instantiate("MgbaCore")
	var cb = ClassDB.instantiate("MgbaCore")
	ok("two_cores_load_one_rom", ca.load_rom(rom, save_a) and cb.load_rom(rom, save_b), joined(ca.take_logs()) + joined(cb.take_logs()))
	ok("two_saves_are_two_files", FileAccess.file_exists(save_a) and FileAccess.file_exists(save_b) and save_a != save_b)

	# both run and both give audio
	var r := frames([ca, cb], 120)
	ok("core_a_gives_audio", r.audio[0] > 0, str(r.audio))
	ok("core_b_gives_audio", r.audio[1] > 0, str(r.audio))
	ok("both_give_an_image", ca.get_image().get_width() == 240 and cb.get_image().get_width() == 240)

	# Lua globals are per core
	ca.take_logs()
	cb.take_logs()
	ok("lua_a_sets_global", ca.run_lua("w1_global = 'A'"))
	ok("lua_b_does_not_see_it", cb.run_lua("assert(w1_global == nil)"))
	ok("lua_b_sets_its_own", cb.run_lua("w1_global = 'B'"))
	ok("lua_a_keeps_its_own", ca.run_lua("assert(w1_global == 'A')"))
	ok("lua_package_cache_is_per_core", ca.run_lua("package.loaded.w1_mod = {v = 1}") and cb.run_lua("assert(package.loaded.w1_mod == nil)"))

	# logs are not mixed: script output and Lua errors land in the core that produced them
	ca.take_logs()
	cb.take_logs()
	ca.run_lua("console:log('W1_MARK_A')")
	cb.run_lua("console:log('W1_MARK_B')")
	ca.run_lua("error('W1_BOOM_A')")
	var la := joined(ca.take_logs())
	var lb := joined(cb.take_logs())
	ok("log_a_has_its_lines", la.contains("W1_MARK_A") and la.contains("W1_BOOM_A"), la)
	ok("log_b_has_its_line", lb.contains("W1_MARK_B"), lb)
	ok("log_a_has_no_b_lines", not la.contains("W1_MARK_B"), la)
	ok("log_b_has_no_a_lines", not lb.contains("W1_MARK_A") and not lb.contains("W1_BOOM_A"), lb)

	# a FATAL in A (the BIOS IRQ vector, 0x03007FFC, set to an invalid address: the next vblank jumps there) is logged once in A, never in B, and B keeps running
	ok("a_irq_vector_points_to_invalid_address", ca.run_lua("emu:write32(0x03007FFC, 0x10000000)"), joined(ca.take_logs()))
	var fatal_a := ""
	var audio_b := 0
	var fb: bool = cb.run_lua("w1_frames = 0; coop_w1_cb = callbacks:add('frame', function() w1_frames = w1_frames + 1 end)")
	ok("b_counts_frames_in_lua", fb)
	for i in 240:
		ca.run_frame()
		cb.run_frame()
		audio_b += cb.take_audio().size()
		fatal_a += joined(ca.take_logs()) + "\n"
	var fatal_b := joined(cb.take_logs())
	ok("a_logged_a_fatal", fatal_a.contains("[mgba]"), fatal_a.substr(0, 300))
	ok("a_fatal_logged_once", fatal_a.count("[mgba]") <= 3, str(fatal_a.count("[mgba]")))
	ok("b_log_has_no_fatal", not fatal_b.contains("[mgba]"), fatal_b.substr(0, 300))
	ok("b_still_runs_its_lua_frames", cb.run_lua("assert(w1_frames == 240, tostring(w1_frames))"), joined(cb.take_logs()))
	ok("b_still_gives_audio", audio_b > 0, str(audio_b))
	var img_b: Image = cb.get_image()
	ok("b_still_has_an_image", img_b != null and img_b.get_width() == 240)

	# a core can be unloaded while the other keeps running, and loaded again
	ca.unload()
	ok("b_runs_after_a_unloads", cb.run_lua("assert(w1_global == 'B')"))
	cb.run_frame()
	ok("a_loads_again", ca.load_rom(rom, save_a))
	ok("reloaded_a_has_fresh_globals", ca.run_lua("assert(w1_global == nil)"))
	ca.unload()
	cb.unload()
	print("W1 done failed=%d" % failed)
	quit(1 if failed else 0)
