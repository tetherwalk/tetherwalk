# SPDX-License-Identifier: GPL-3.0-or-later

# The in-portal relay on its own, headless (for the server's tests and for hosting on a PC without Node):
#   Godot --headless --path portal/project --script res://relay_main.gd -- [--port 7777] [--bind *] [--max-line N] [--idle-ms N] [--room-ttl-ms N] [--frame-ms N] [--single-room]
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
	relay.single_room_join = args.has("--single-room")
	relay.log_line = func(m: String) -> void: print(m)
	var bind: String = opt.call("--bind", "*")
	if relay.listen(int(opt.call("--port", "7777")), bind) != OK:
		printerr("cannot listen on %s" % bind)
		quit(1)
		return
	Engine.max_fps = 1000 # a headless loop spins as fast as it can otherwise
	print("Room relay listening on %s:%d" % [bind, relay.port()])


func _process(_delta: float) -> bool:
	relay.poll()
	return false
