# SPDX-License-Identifier: GPL-3.0-or-later

# Headless run of the real game screen (main.gd's _process: audio pacing, overlay numbers) with a real core, for N seconds.
#   Godot --headless --path portal/project --script res://tests/bench_main.gd -- --rom=P --save=P [--seconds=20] [--fps=60]
# --fps sets the display rate the loop pretends to have (Engine.max_fps). Prints "BENCH key=value". Not part of the checks.
extends SceneTree

const Portal := preload("res://portal.gd")

var main: Node
var started := 0
var seconds := 20
var frames_at_start := 0
var core


func _initialize() -> void:
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	seconds = int(a.get("seconds", "20"))
	Engine.max_fps = int(a.get("fps", "60"))
	args = a
	main = load("res://main.tscn").instantiate()
	root.add_child(main)


var args := {}
var tick := 0


func _process(_delta: float) -> bool:
	tick += 1
	if tick == 1: # main's _ready has run
		core = ClassDB.instantiate("MgbaCore")
		if not core.load_rom(args.rom, args.save) or not core.load_script(Portal.lua_main()):
			print("BENCH error=", core.take_logs())
			quit(1)
			return true
		main.lobby.queue_free()
		main.core = core
		main._game_screen()
		main.show_perf = true
		main.perf_label.visible = true
		started = Time.get_ticks_msec()
		return false
	var t := Time.get_ticks_msec() - started
	if tick % 60 == 0 and main.perf.measured:
		print("BENCH t=%ds %s" % [t / 1000, main.perf.text().replace("\n", " | ")])
	if t > seconds * 1000:
		print("BENCH audio_clocked=%s" % (Time.get_ticks_msec() - main.audio_alive_ms < Portal.AUDIO_STALL_MS))
		core.unload()
		quit(0)
	return false
