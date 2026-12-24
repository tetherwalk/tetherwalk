# SPDX-License-Identifier: GPL-3.0-or-later

# The in-portal relay on its own, headless (for the server's tests and for hosting on a PC without Node):
#   Godot --headless --path portal/project --script res://relay_main.gd -- [--port 7777] [--bind *] [--max-line N] [--idle-ms N] [--room-ttl-ms N] [--frame-ms N] [--seat-silent-ms N] [--single-room]
# For checks: [--reserve] (a room waits, "reserved CODE SECRET"), [--loopback-is-remote] (every client stands for another device) and
# the limits of relay.gd [--max-conns N] [--max-conns-per-ip N] [--max-rooms N] [--max-rooms-per-ip N] [--no-room-ms N] [--max-msg-per-sec N]
# [--max-bytes-per-sec N] [--max-total-bytes N]
# Prints "Room relay listening on <bind>:<port>" (port 0 = any free port) and one line per room created or closed.
extends SceneTree

const Relay := preload("res://relay.gd")

var relay := Relay.new()


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var opt := func(name: String, def: String) -> String:
		var i := args.find(name)
		return args[i + 1] if i >= 0 and i + 1 < args.size() else def
	relay.max_line = int(opt.call("--max-line", str(Relay.MAX_LINE)))
	relay.idle_ms = int(opt.call("--idle-ms", str(Relay.IDLE_MS)))
	relay.room_ttl_ms = int(opt.call("--room-ttl-ms", str(Relay.ROOM_TTL_MS)))
	relay.frame_ms = int(opt.call("--frame-ms", str(Relay.FRAME_MS)))
	relay.seat_silent_ms = int(opt.call("--seat-silent-ms", str(Relay.SEAT_SILENT_MS)))
	relay.single_room_join = args.has("--single-room")
	relay.log_line = func(m: String) -> void: print(m)
	relay.loopback_is_local = not args.has("--loopback-is-remote")
	for limit: String in ["max_conns", "max_conns_per_ip", "max_rooms", "max_rooms_per_ip", "no_room_ms", "max_msg_per_sec", "max_bytes_per_sec", "max_total_bytes"]:
		var at := args.find("--" + limit.replace("_", "-"))
		if at >= 0 and at + 1 < args.size():
			relay.set(limit, int(args[at + 1]))
	var bind: String = opt.call("--bind", "*")
	if relay.listen(int(opt.call("--port", "7777")), bind) != OK:
		printerr("cannot listen on %s" % bind)
		quit(1)
		return
	Engine.max_fps = 1000 # a headless loop spins as fast as it can otherwise
	if args.has("--reserve"):
		var code: String = relay.reserve_room()
		print("reserved %s %s" % [code, relay.room_key(code)])
	print("Room relay listening on %s:%d" % [bind, relay.port()])


func _process(_delta: float) -> bool:
	relay.poll()
	return false
