# SPDX-License-Identifier: GPL-3.0-or-later

# Run by portal/full-disk.test.mjs inside a 64 KB disk of its own. A write that does not fit must be an error and leave the old file as
# it was. Prints "FULL name=ok|FAIL". Args after "--": the folder of the small disk.
extends SceneTree

const Portal := preload("res://portal.gd")
const GamePicture := preload("res://game_picture.gd")


func bytes(n: int, v: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(n)
	b.fill(v)
	return b


func ok(what: String, good: bool) -> void:
	print("FULL %s=%s" % [what, "ok" if good else "FAIL"])


func _init() -> void:
	var dir: String = OS.get_cmdline_user_args()[0]
	var path := dir.path_join("a.cfg")
	var old := bytes(3000, 65)
	ok("writes_with_room", Portal.write_atomic(path, old) == OK and FileAccess.get_file_as_bytes(path) == old)
	ok("a_small_disk_has_no_room_for_a_game", not Portal.can_write(dir))
	var fill := FileAccess.open(dir.path_join("fill"), FileAccess.WRITE)
	for i in 40:
		fill.store_buffer(bytes(4096, 0))
		fill.flush()
	fill.close()
	for n: int in [1, 3000, 100000]: # one byte and one page fit the write buffer: Godot itself reports nothing for them
		ok("a_write_of_%d_is_refused" % n, Portal.write_atomic(path, bytes(n, 66)) != OK)
		ok("the_old_file_stays_after_%d" % n, FileAccess.get_file_as_bytes(path) == old)
		ok("no_temporary_left_after_%d" % n, Array(DirAccess.get_files_at(dir)) == ["a.cfg", "fill"])
	var img := Image.create_empty(24, 16, false, Image.FORMAT_RGB8)
	ok("a_picture_is_refused", GamePicture.write(img, dir, "p.png") == "")
	ok("a_clip_is_refused", not GamePicture.write_new(dir.path_join("c.gif"), bytes(500, 67)))
	ok("no_cut_picture_or_clip_left", Array(DirAccess.get_files_at(dir)) == ["a.cfg", "fill"])
	quit(0)
