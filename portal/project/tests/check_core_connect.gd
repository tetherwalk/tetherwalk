# SPDX-License-Identifier: GPL-3.0-or-later

# Headless check (run by portal/check.mjs): MgbaCore loads the ROM and our Lua client, runs frames, sends the settings,
# connects to the relay, follows the status channel (room, partner joins and leaves, we leave) and loads a second game. Prints "CHECK key=value" lines and exits 0 when the client got its room back.
# Args after "--": --rom=PATH --save=PATH --server=HOST:PORT [--frames=N] [--shot=PATH]
extends SceneTree

const Portal := preload("res://portal.gd")


func _init() -> void:
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	quit(run(a))


func say(k: String, v) -> void:
	print("CHECK %s=%s" % [k, str(v)])


func run(a: Dictionary) -> int:
	if not ClassDB.class_exists("MgbaCore"):
		say("error", "the MgbaCore extension is not loaded")
		return 1
	var srv := Portal.parse_server(a.get("server", Portal.default_server()))
	if srv.has("error"):
		say("error", srv.error)
		return 1
	var core = ClassDB.instantiate("MgbaCore")
	var ok := true
	if not core.load_rom(a.get("rom", ""), a.get("save", "")):
		say("error", "load_rom failed")
		ok = false
	elif not core.load_script(Portal.lua_main()):
		say("error", "load_script failed")
		ok = false
	var audio := 0
	var room := ""
	var first_status := {}
	var st := {}
	var seen_partner := false
	var seen_gone := false
	var left := false
	if ok:
		var frames := int(a.get("frames", "300"))
		for i in frames:
			core.run_frame()
			audio += core.take_audio().size()
			for line in core.take_logs():
				var s := Portal.parse_status(line)
				if not s.is_empty() and first_status.is_empty():
					first_status = s
		say("frames", frames)
		say("audio_frames", audio)
		var img: Image = core.get_image()
		say("image", "%dx%d" % [img.get_width(), img.get_height()])
		if a.has("shot"):
			img.save_png(a.shot)
		say("first_status", "in_room=%s room=%s" % [first_status.get("in_room"), first_status.get("room")])
		# the settings the portal sends before the game starts: rules (lua/lib/rules.lua) and the 6b options table
		say("settings_sent", core.run_lua(Portal.rules_call({"exp": "half", "capture": "one", "legendaries": "thrower"}))
			and core.run_lua(Portal.options_call({"convenience": {"repel": true}, "cheats": {}, "free_mode": false})))
		say("settings_read", core.run_lua('assert(coop.client.pair.rules.exp == "half" and coop.client.options.convenience.repel == true)'))
		say("tune_table", core.run_lua('assert(require("lib.tweaks").tuned())')) # an original game's own difficulty table, loaded through this core's require
		core.run_lua(Portal.connect_call(srv.host, srv.port, ""))
		# the relay's other player (check.mjs) joins our room, stays a moment and leaves; real time, as the network needs it
		var deadline := Time.get_ticks_msec() + 30000
		while Time.get_ticks_msec() < deadline and not seen_gone:
			core.run_frame()
			core.take_audio()
			for line in core.take_logs():
				print("LOG ", line)
				var s := Portal.parse_status(line)
				if not s.is_empty():
					st = s
			if room == "" and st.get("in_room", false):
				room = st.room
				say("status_host", st.host)
			if room != "" and st.get("partner", false):
				if not seen_partner:
					say("partner_state", Portal.partner_state(st, false))
				seen_partner = true
			if seen_partner and not st.get("partner", false):
				seen_gone = true
				say("gone_state", Portal.partner_state(st, true))
			OS.delay_msec(5)
		# leave: the status says we are out of the room
		core.run_lua("coop.leave()")
		for i in 120:
			core.run_frame()
			for line in core.take_logs():
				var s := Portal.parse_status(line)
				if not s.is_empty():
					st = s
			if not st.get("in_room", true):
				left = true
				break
			OS.delay_msec(5)
	for line in core.take_logs():
		print("LOG ", line)
	core.unload()
	core = null
	# a second game in the same process (quit to menu, then play again)
	var again = ClassDB.instantiate("MgbaCore")
	var again_ok: bool = again.load_rom(a.get("rom", ""), a.get("save", "")) and again.load_script(Portal.lua_main())
	if again_ok:
		for i in 60:
			again.run_frame()
		again.unload()
	say("second_game", again_ok)
	say("seen_partner", seen_partner)
	say("seen_gone", seen_gone)
	say("left", left)
	say("room", room if room != "" else "none")
	return 0 if room != "" else 1
