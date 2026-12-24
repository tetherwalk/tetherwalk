# SPDX-License-Identifier: GPL-3.0-or-later

# The game script writes to a connection the other side has already closed (portal/dead-socket.test.mjs; no ROM: a cartridge of a few
# bytes). On Linux that write raises SIGPIPE, and by default the signal ends the whole app: the script must find out by itself instead.
extends SceneTree


func ok(what: String, good: bool, note := "") -> void:
	print("DEADSOCKET %s=%s %s" % [what, "ok" if good else "FAIL", "" if good else note])


func _initialize() -> void:
	var dir := ProjectSettings.globalize_path("user://dead_socket")
	DirAccess.make_dir_recursive_absolute(dir)
	var rom := PackedByteArray()
	rom.resize(0x1000)
	rom.encode_u32(0, 0xEA00002E) # b 0xC0
	rom[0xB2] = 0x96
	rom.encode_u32(0xC0, 0xEAFFFFFE) # b .
	var core: Object = ClassDB.instantiate("MgbaCore")
	ok("loads", core.load_rom_bytes(rom, dir.path_join("a.sav")), str(core.take_logs()))
	var server := TCPServer.new()
	ok("listens", server.listen(0, "127.0.0.1") == OK)
	ok("connects", core.run_lua("s = assert(socket.connect('127.0.0.1', %d)); assert(s:send('hello'))" % server.get_local_port()),
			str(core.take_logs()))
	var peer := server.take_connection()
	ok("arrives", peer != null)
	peer.disconnect_from_host()
	server.stop()
	# the first write is answered with a reset; the ones after it find the connection dead
	for i in 5:
		OS.delay_msec(50)
		core.run_lua("s:send('still there?')")
	ok("the_app_goes_on", true)
	# mGBA answers "1 byte sent" to a write that failed this way, so the client learns it from the read (lib/coop/net.lua): any error but "again"
	ok("the_read_tells_the_script", core.run_lua("local got, why = s:receive(64); assert(not got and why ~= 'temporary failure', tostring(got) .. ' ' .. tostring(why))"),
			str(core.take_logs()))
	core.unload()
	print("DEADSOCKET done")
	quit()
