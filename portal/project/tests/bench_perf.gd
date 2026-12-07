# SPDX-License-Identifier: GPL-3.0-or-later

# Headless frame-cost bench (not part of the checks): how long core.run_frame() takes with and without our Lua client, in a
# room with a partner, paced at the GBA's real frame rate like main.gd does. Prints "BENCH key=value" lines.
#   Godot --headless --path portal/project --script res://tests/bench_perf.gd -- --rom=P --save=P --role=bare|solo|host|join
#         [--port=17777] [--frames=1800] [--boot=1500] [--walk=1] [--unpaced=1]
# bare: no Lua. solo: Lua client, no room. host: this process also runs the relay and creates the room. join: joins it (the
# Local game's single-room join). Two processes (host, join) make the pair; run the host first. --walk holds Left/Right so
# the position messages flow.
extends SceneTree

const Portal := preload("res://portal.gd")
const Relay := preload("res://relay.gd")
const OW_LINE := 'console:log("OW " .. tostring(coop.client.save:overworld()) .. " in_room=" .. tostring(coop.client.in_room) .. " partner=" .. tostring(coop.client.partner_present))'


func _init() -> void:
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	quit(run(a))


func say(k: String, v) -> void:
	print("BENCH %s=%s" % [k, str(v)])


func summary(name: String, t: PackedFloat64Array) -> void:
	var s := t.duplicate()
	s.sort()
	var sum := 0.0
	for x in s:
		sum += x
	var n := s.size()
	say(name, "n=%d avg=%.3fms p50=%.3f p95=%.3f p99=%.3f max=%.3f" % [n, sum / n / 1000.0, s[n / 2] / 1000.0,
		s[int(n * 0.95)] / 1000.0, s[int(n * 0.99)] / 1000.0, s[n - 1] / 1000.0])


func run(a: Dictionary) -> int:
	var role: String = a.get("role", "solo")
	var core = ClassDB.instantiate("MgbaCore")
	if not core.load_rom(a.get("rom", ""), a.get("save", "")):
		say("error", "\n".join(core.take_logs()))
		return 1
	if role != "bare" and not core.load_script(Portal.lua_main()):
		say("error", "\n".join(core.take_logs()))
		return 1
	var relay: Relay
	var port := int(a.get("port", "17777"))
	if role == "host":
		relay = Relay.new()
		relay.single_room_join = true
		if relay.listen(port, "127.0.0.1") != OK:
			say("error", "port busy")
			return 1
	var step := 1000000.0 / Portal.GBA_FPS
	var paced := not a.has("unpaced")
	var boot := int(a.get("boot", "1500"))
	var frames := int(a.get("frames", "1800"))
	var walk := a.has("walk")
	var run_t := PackedFloat64Array()
	var aud_t := PackedFloat64Array()
	var img_t := PackedFloat64Array()
	var tick_t := PackedFloat64Array()
	var next := Time.get_ticks_usec()
	for i in boot + frames:
		var t0 := Time.get_ticks_usec()
		if relay:
			relay.poll()
		var keys := 0
		if i < boot:
			keys = 1 if i % 24 < 4 else 0 # A taps: title, Continue, dialogs
		elif walk:
			keys = 32 if (i / 40) % 2 == 0 else 16 # Left, Right
		core.set_keys(keys)
		if i == boot - 300 and role in ["host", "join"]:
			core.run_lua(Portal.connect_call("127.0.0.1", port, "" if role == "host" else "*"))
		var t1 := Time.get_ticks_usec()
		core.run_frame()
		var t2 := Time.get_ticks_usec()
		var img: Image = core.get_image()
		var t3 := Time.get_ticks_usec()
		core.take_audio()
		var t4 := Time.get_ticks_usec()
		for line in core.take_logs():
			if line.begins_with("OW "):
				say("overworld", line)
			elif line.begins_with("@@coop-perf"):
				say("rtt", line)
			elif not line.begins_with("@@coop-status"):
				print("LOG ", line)
		if i >= boot and i % 120 == 0 and role in ["host", "join"]:
			core.run_lua("coop.perf()") # the relay round trip, as the overlay asks for it
		if i == boot - 1 and role != "bare":
			core.run_lua(OW_LINE)
		if i >= boot:
			run_t.append(t2 - t1)
			img_t.append(t3 - t2)
			aud_t.append(t4 - t3)
			tick_t.append(t4 - t0)
		if paced:
			next += int(step)
			var wait := next - Time.get_ticks_usec()
			if wait > 1000:
				OS.delay_usec(wait - 500)
			while Time.get_ticks_usec() < next:
				pass
			if wait < -100000:
				next = Time.get_ticks_usec() # fell behind: do not burst
	if role != "bare":
		core.run_lua(OW_LINE)
		core.run_frame()
		for line in core.take_logs():
			if line.begins_with("OW "):
				say("end_state", line)
	say("role", role)
	summary("run_frame", run_t)
	summary("get_image", img_t)
	summary("take_audio", aud_t)
	summary("tick", tick_t)
	if role == "host":
		var until := Time.get_ticks_msec() + int(a.get("linger", "3000")) # keep the relay up while the joiner finishes
		while Time.get_ticks_msec() < until:
			relay.poll()
			OS.delay_msec(5)
	core.unload()
	return 0
