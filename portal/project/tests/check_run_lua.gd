# SPDX-License-Identifier: GPL-3.0-or-later

# MgbaCore.run_lua over a long session (portal/run-lua.test.mjs; no ROM: a cartridge of a few bytes). The engine keeps every chunk it
# loads for ever, and the app sends one a second: the core loads one runner and runs it again each time.
extends SceneTree

var core: Object


func ok(what: String, good: bool, note := "") -> void:
	print("RUNLUA %s=%s %s" % [what, "ok" if good else "FAIL", "" if good else note])


func logs() -> String:
	return str(core.take_logs())


# The Lua heap after a full collection, in KB
func heap() -> float:
	logs()
	core.run_lua("collectgarbage(); collectgarbage(); console:log('HEAP ' .. collectgarbage('count'))")
	var said := RegEx.create_from_string("HEAP ([0-9.]+)").search(logs())
	return said.get_string(1).to_float() if said else -1.0


func _initialize() -> void:
	var dir := ProjectSettings.globalize_path("user://run_lua")
	DirAccess.make_dir_recursive_absolute(dir)
	var rom := PackedByteArray()
	rom.resize(0x1000)
	rom.encode_u32(0, 0xEA00002E) # b 0xC0
	rom[0xB2] = 0x96
	rom.encode_u32(0xC0, 0xEAFFFFFE) # b .
	core = ClassDB.instantiate("MgbaCore")
	ok("before_a_game", not core.run_lua("x = 1"))
	ok("loads", core.load_rom_bytes(rom, dir.path_join("a.sav")), logs())

	ok("globals_stay", core.run_lua("n = 0") and core.run_lua("n = n + 1") and core.run_lua("assert(n == 1)"), logs())
	ok("locals_do_not", core.run_lua("local here = 1") and core.run_lua("assert(here == nil and coop_chunk == nil)"), logs())
	ok("text_is_kept_whole", core.run_lua("t = 'ñ 日本 %s \\\\ [[x]]'") and core.run_lua("assert(#t == 20, #t)"), logs())
	ok("an_empty_chunk", core.run_lua(""), logs())

	logs()
	ok("a_mistake_is_told", not core.run_lua("this is not Lua"))
	var said := logs()
	ok("a_mistake_says_where", said.contains("portal:1:"), said)
	ok("an_error_is_told", not core.run_lua("\nerror('BOOM')"))
	said = logs()
	ok("an_error_says_where", said.contains("portal:2: BOOM"), said)
	ok("goes_on_after_an_error", core.run_lua("n = n + 1") and core.run_lua("assert(n == 2)"), logs())

	# a script file takes the engine's one chunk: the next call must not run the file again
	var path := dir.path_join("script.lua")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("runs = (runs or 0) + 1")
	f.close()
	ok("a_script_runs_once", core.load_script(path) and core.run_lua("n = n + 1") and core.run_lua("assert(runs == 1 and n == 3)"), logs())

	var pad := "x".repeat(400)
	for i in 50:
		core.run_lua("s = '%s%d'; return 1, 2, 3" % [pad, i])
	var before := heap()
	for i in 5000:
		core.run_lua("s = '%s%d'; return 1, 2, 3" % [pad, i])
	var grown := heap() - before
	ok("five_thousand_calls_leave_nothing", before > 0.0 and grown < 64.0, "%.1f KB more than %.1f" % [grown, before])
	print("RUNLUA grown_kb %.1f" % grown)

	core.unload()
	ok("after_the_game", not core.run_lua("x = 1"))
	ok("another_game", core.load_rom_bytes(rom, dir.path_join("a.sav")) and core.run_lua("assert(n == nil)"), logs())
	core.unload()
	print("RUNLUA done")
	quit()
