# SPDX-License-Identifier: GPL-3.0-or-later

# Boots one REAL ROM hack through the lobby's own path, headless. Run by portal/hack-boot.mjs, one hack at a time, with this machine's
# dumps; it is not part of check.mjs (it needs the real original and the real patch). The scratch library (COOP_PORTAL_ROMS) gets the
# original through _picked_rom and the patch through _picked_patch, the hack becomes the selected game, and _play starts it
# (hacks.image -> MgbaCore.load_rom_bytes -> the Lua client). Then the core runs --frames frames and the check reports what it saw.
# Args after "--": --base=PATH --patch=PATH --id=HACK_ID --frames=N --out=DIR. Prints "HACKBOOT key=value" lines; exit 0 when it booted.
extends SceneTree

const BetaScope := preload("res://beta_scope.gd")

const RomLibrary := preload("res://rom_library.gd")
const Tutorial := preload("res://tutorial.gd")
const Portal := preload("res://portal.gd")
const Relay := preload("res://relay.gd")


func say(k: String, v) -> void:
	print("HACKBOOT %s=%s" % [k, str(v)])


func colours(img: Image) -> int:
	var seen := {}
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			seen[img.get_pixel(x, y).to_html(false)] = true
	return seen.size()


func _initialize() -> void:
	BetaScope.active = false # this check covers what the code keeps, not the public release's offer (BetaScope; the offer is pinned in ui/check_ui_core.gd beta_scope_checks)
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	quit(await run(a))


func run(a: Dictionary) -> int:
	if not ClassDB.class_exists("MgbaCore"):
		say("error", "the MgbaCore extension is not loaded")
		return 1
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	Tutorial.mark_seen(main.cfg)
	main._picked_rom(a.base)
	await process_frame
	var t0 := Time.get_ticks_msec()
	main._picked_patch(a.patch)
	await process_frame
	say("add_patch_ms", Time.get_ticks_msec() - t0)
	var stored: Array = main.hacks.list()
	say("stored", stored.map(func(h): return h.id))
	if stored.size() != 1 or stored[0].id != a.id or main.selected_rom != stored[0].sha1:
		say("error", "the patch did not become the selected hack " + a.id)
		return 1
	var sha: String = stored[0].sha1
	say("sha1", sha)
	say("missing", main._missing_of(sha))
	main.cover_failed.clear()
	# The patched image is cached. Time the image from nothing (the old start: patch in GDScript) and from the cache, and its size on disk
	var cache_file: String = main.hacks.cache_path(sha)
	say("cache_bytes", main.hacks.cache_bytes(sha))
	DirAccess.remove_absolute(cache_file)
	var tc := Time.get_ticks_msec()
	var cold: Dictionary = main.hacks.image(main.library, sha)
	say("image_cold_ms", Time.get_ticks_msec() - tc)
	tc = Time.get_ticks_msec()
	var warm: Dictionary = main.hacks.image(main.library, sha)
	say("image_warm_ms", Time.get_ticks_msec() - tc)
	say("image_cache_equal", cold.get("data", PackedByteArray()) == warm.get("data", PackedByteArray()) and warm.get("cached", false) == true)
	if a.has("cold"):
		DirAccess.remove_absolute(cache_file) # the start below pays for the patching, as 
	var t1 := Time.get_ticks_msec()
	var relay := Relay.new() # a relay of its own on a free port, so the Lua client connects and reports its status (a room created)
	relay.listen(0, "127.0.0.1")
	main.relay = relay
	main._play("", "127.0.0.1:%d" % relay.port())
	await process_frame
	say("start_ms", Time.get_ticks_msec() - t1)
	var core = main.core
	if core == null:
		say("error", "no core after _play; dialogs: " + str(root.find_children("*", "Control", true, false).filter(func(c): return str(c.name).begins_with("D") and c.visible).map(func(c): return c.name)))
		return 1
	say("lua_sync_file", core.run_lua("assert(type(coop_sync_file) == 'function' and coop_sync_file('%s') == true)" % ProjectSettings.globalize_path(main.hacks.cache_path(sha)))) # The native fsync is a global of this core's Lua
	core.take_logs()
	var frames := int(a.get("frames", "6000"))
	var status := {}
	var bad := PackedStringArray()
	var logs := 0
	var marks := {}
	var t2 := Time.get_ticks_msec()
	for i in frames:
		core.run_frame()
		core.take_audio()
		for line in core.take_logs():
			logs += 1
			var s := Portal.parse_status(line)
			if not s.is_empty():
				status = s
			elif bad.size() < 6 and (line.contains("rror") or line.contains("refus") or line.contains("another ROM") or line.contains("not supported")):
				bad.append(line.substr(0, 200))
		if i % 20 == 19:
			await process_frame # the lobby's own loop: the relay, the reach probe, the connection, and the status lines (main.status)
			if not main.status.is_empty():
				status = main.status
		if (i + 1) % 1500 == 0 or i + 1 == frames:
			var img: Image = core.get_image()
			marks[i + 1] = colours(img)
			if a.has("out"):
				DirAccess.make_dir_recursive_absolute(a.out)
				img.save_png("%s/%s_%d.png" % [a.out, a.id, i + 1])
	say("frames", frames)
	say("run_ms", Time.get_ticks_msec() - t2)
	say("colours_by_frame", marks)
	say("log_lines", logs)
	say("lua_status", "in_room=%s" % status.get("in_room", "none"))
	say("problem_lines", bad)
	var most := 0
	for k in marks: # a title screen is busy (a fade or an attract cycle may be empty at one mark): the busiest mark counts
		most = maxi(most, marks[k])
	var ok: bool = not status.is_empty() and bad.is_empty() and most >= 20
	say("booted", ok)
	relay.stop()
	main.core.unload()
	main.core = null
	return 0 if ok else 1
