# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const BetaScope := preload("res://beta_scope.gd")

const RomLibrary := preload("res://rom_library.gd")
const Tutorial := preload("res://tutorial.gd")
const Relay := preload("res://relay.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const Util := preload("res://patch_util.gd")

var failed := 0


func say(k: String, v) -> void:
	print("D40 %s=%s" % [k, str(v)])


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("D40 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func vint(x: int) -> PackedByteArray:
	var out := PackedByteArray()
	while true:
		var b := x & 0x7F
		x >>= 7
		if x == 0:
			out.append(0x80 | b)
			return out
		out.append(b)
		x -= 1
	return out


# The real UPS with one more hunk in front of its first: the two reserved header bytes at 0xBE (the GBA's BIOS does not read them), XORed with 1.
# {"patch", "image_sha1"} or {"error"}
func next_version(base: PackedByteArray, real: PackedByteArray) -> Dictionary:
	var end := real.size() - 12
	var r := Util.varint(real, 4, end)
	r = Util.varint(real, r[1], end)
	var head_end: int = r[1]
	r = Util.varint(real, head_end, end)
	var first: int = r[0]
	var after_first: int = r[1]
	const SPOT := 0xBE
	const SPAN := SPOT + 2 + 1 # the new hunk: SPOT skipped, 2 bytes, the terminator
	if first < SPAN:
		return {"error": "the real patch changes the image at %d, before the header spot" % first}
	var applied := preload("res://patch_ups.gd").apply(base, real)
	if applied.has("error"):
		return {"error": "the real patch does not apply: " + str(applied.error)}
	var want: PackedByteArray = applied.data.duplicate()
	want[SPOT] ^= 1
	want[SPOT + 1] ^= 1
	var p := real.slice(0, head_end)
	p.append_array(vint(SPOT))
	p.append_array(PackedByteArray([1, 1, 0]))
	p.append_array(vint(first - SPAN))
	p.append_array(real.slice(after_first, end))
	var tail := PackedByteArray()
	tail.resize(8)
	tail.encode_u32(0, real.decode_u32(end))
	tail.encode_u32(4, Util.crc32(want))
	p.append_array(tail)
	var pc := PackedByteArray()
	pc.resize(4)
	pc.encode_u32(0, Util.crc32(p))
	p.append_array(pc)
	return {"patch": p, "image_sha1": RomLibrary.sha1_of(want)}


# gMain.callback2, read by the game's own Lua and logged (run_lua only says whether the chunk ran); `keep` when no line came back
func read_cb2(core, addr: int, keep: int) -> int:
	core.run_lua('console:log("CB2 " .. tostring(emu:read32(%d)))' % addr)
	core.run_frame()
	var v := keep
	for line in core.take_logs():
		if line.contains("CB2 "):
			v = int(line.substr(line.find("CB2 ") + 4))
	return v


func dialog(n: String) -> Control:
	for d in ChoiceDialog.pending():
		if d.name == n and d.is_inside_tree():
			return d
	return null


func texts(n: Node, out: String = "") -> String:
	if n is Label:
		out += n.text + "\n"
	for c in n.get_children():
		out = texts(c, out)
	return out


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
	var base := FileAccess.get_file_as_bytes(a.base)
	var real := FileAccess.get_file_as_bytes(a.patch)
	var sav := FileAccess.get_file_as_bytes(a.sav)
	var nv := next_version(base, real)
	if nv.has("error"):
		say("error", nv.error)
		return 1
	say("next_patch_bytes", nv.patch.size())
	DirAccess.make_dir_recursive_absolute(a.out)
	var next_path: String = a.out.path_join("next.ups")
	var f := FileAccess.open(next_path, FileAccess.WRITE)
	f.store_buffer(nv.patch)
	f.close()

	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	Tutorial.mark_seen(main.cfg)
	main._picked_rom(a.base)
	await process_frame
	main._picked_patch(a.patch)
	await process_frame
	var stored: Array = main.hacks.list()
	ok("v1_added", stored.size() == 1 and stored[0].id == a.id, str(stored))
	var v1: String = stored[0].sha1
	# the next version is a record of the same family the portal ships (the way a later release would be added)
	var rec: Dictionary = {}
	for h in main.hacks.hacks:
		if h.sha1 == v1:
			rec = h.duplicate()
	rec.sha1 = nv.image_sha1
	rec.name = str(rec.name) + " (next)"
	rec.id = str(a.id) + "_next"
	rec["family"] = a.id
	rec.erase("patch_sha1")
	var known: Array = main.hacks.hacks.duplicate() # the shipped list is a constant: a copy takes the new record
	known.append(rec)
	main.hacks.hacks = known
	var sav_path: String = main.library.save_path(v1)
	DirAccess.make_dir_recursive_absolute(main.library.saves_dir)
	var sf := FileAccess.open(sav_path, FileAccess.WRITE)
	sf.store_buffer(sav)
	sf.close()
	ok("v1_has_the_game", main.library.save_info(v1).saved)

	main._picked_patch(next_path)
	await process_frame
	say("pending_dialogs", ChoiceDialog.pending().map(func(x): return x.name))
	say("selected_after_pick", main.selected_rom)
	say("stored_after_pick", main.hacks.list().map(func(h): return "%s %s" % [h.id, h.sha1.substr(0, 8)]))
	say("candidates", main.hacks.carry_candidates(main.library, nv.image_sha1))
	var d := dialog("D40")
	var v2: String = nv.image_sha1
	ok("offer_names_both", d != null and texts(d).contains(str(stored[0].name)) and texts(d).contains("(next)"), texts(d) if d != null else "no D40")
	ok("nothing_moves_before_the_answer", not FileAccess.file_exists(main.library.save_path(v2)))
	if d == null:
		return 1
	d.confirm()
	await process_frame
	ok("save_carried", FileAccess.file_exists(main.library.save_path(v2)) and FileAccess.get_file_as_bytes(main.library.save_path(v2)) == sav)
	ok("old_save_and_backup_stay", FileAccess.get_file_as_bytes(sav_path) == sav and FileAccess.get_file_as_bytes(sav_path + ".bak") == sav)
	ok("v2_selected", main.selected_rom == v2, main.selected_rom)

	# play version 2 with the carried save; drive the game to the overworld
	var relay := Relay.new()
	relay.listen(0, "127.0.0.1")
	main.relay = relay
	main._play("", "127.0.0.1:%d" % relay.port())
	await process_frame
	var core = main.core
	if core == null:
		say("error", "no core after _play")
		return 1
	core.take_logs()
	var cb2_addr := int(a.main) + 4
	var want := int(a.cb2) | 1
	var frames := int(a.get("frames", "4000"))
	var reached := -1
	var last := -1
	for i in frames:
		if reached >= 0:
			core.set_keys(0) # in the overworld: hands off, a START would open the menu
		elif i % 40 == 0:
			core.set_keys(0x1 if (i / 40) % 2 == 0 else 0x8) # A, then START
		elif i % 40 == 4:
			core.set_keys(0)
		core.run_frame()
		core.take_audio()
		if i % 40 == 39:
			last = read_cb2(core, cb2_addr, last)
			if last == want and reached < 0:
				reached = i
		if i % 20 == 19:
			await process_frame
		if reached >= 0 and i >= reached + 200:
			break
	last = read_cb2(core, cb2_addr, last)
	say("overworld_after_frames", reached)
	ok("carried_save_boots_to_the_overworld", reached >= 0 and last == want, "callback2 %x, wanted %x" % [last, want])
	relay.stop()
	main.core.unload()
	main.core = null
	say("failed", failed)
	return 0 if failed == 0 else 1
