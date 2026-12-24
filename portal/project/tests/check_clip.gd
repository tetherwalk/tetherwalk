# SPDX-License-Identifier: GPL-3.0-or-later

# "Save a clip", run by portal/clip.test.mjs: the ring of the last seconds, the GIF files (written here with the pictures they must
# show; the test decodes them with its own reader), the save on a worker thread and the app's shortcut. No ROM, no save file, no
# window: the pictures are pushed in by hand, and the emulated frames come from a few instructions built here.
# Prints "CLP name=ok|FAIL detail", "CLP dir=<folder>" and "CLP done failed=N".
extends SceneTree

const GameClip := preload("res://game_clip.gd")
const VideoPrefs := preload("res://video_prefs.gd")

const DIR := "user://clip-check"

var failed := 0
var said: Array[String] = []


class FakeShare extends RefCounted:
	var answer := ""
	var shared: Array = []

	func share_file(path: String, mime: String) -> String:
		shared = [path, mime]
		return answer


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("CLP %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	await process_frame
	if not ClassDB.class_exists("MgbaCore"):
		print("CLP no_extension")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(DIR)
	print("CLP dir=%s" % ProjectSettings.globalize_path(DIR))
	_pictures()
	_ring()
	_emulated()
	_names()
	await _saving()
	await _in_the_app()
	print("CLP done failed=%d" % failed)
	quit(1 if failed else 0)


# A 15-bit colour as the GIF must show it
func _colour(c: int) -> Color:
	var r := c & 31
	var g := (c >> 5) & 31
	var b := (c >> 10) & 31
	return Color8((r << 3) | (r >> 2), (g << 3) | (g >> 2), (b << 3) | (b >> 2))


func _image(w: int, h: int, pick: Callable) -> Image:
	var data := PackedByteArray()
	data.resize(w * h * 4)
	for y in h:
		for x in w:
			var c: Color = _colour(pick.call(x, y))
			var at := (y * w + x) * 4
			data[at] = c.r8
			data[at + 1] = c.g8
			data[at + 2] = c.b8
			data[at + 3] = 255
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, data)


func _rgb(img: Image) -> PackedByteArray:
	var copy := img.duplicate() as Image
	copy.convert(Image.FORMAT_RGB8)
	return copy.get_data()


func _store(name: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(DIR.path_join(name), FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


# Pushes the images, encodes them and leaves "<name>.gif" beside "<name>.rgb" (every frame's picture, one after another)
func _case(name: String, images: Array, scale: int) -> PackedByteArray:
	var core: Object = ClassDB.instantiate("MgbaCore")
	core.set_clip_seconds(15)
	var raw := PackedByteArray()
	for img in images:
		core.clip_push(img)
		raw.append_array(_rgb(img))
	var shot: Object = core.clip_take()
	ok(name + "_frames", shot.get_frame_count() == images.size(), str(shot.get_frame_count()))
	var gif: PackedByteArray = shot.encode(scale)
	ok(name + "_same_bytes_again", gif == shot.encode(scale))
	_store(name + ".gif", gif)
	_store(name + ".rgb", raw)
	print("CLP case=%s %d %d %d %d" % [name, images[0].get_width(), images[0].get_height(), scale, images.size()])
	return gif


func _pictures() -> void:
	var back := func(x: int, y: int) -> int: return ((x / 16 + y / 16 * 3) % 29) * 1057 # flat blocks of a few colours
	var walk := func(at: int) -> Callable:
		return func(x: int, y: int) -> int:
			return 31 if x >= at and x < at + 16 and y >= 70 and y < 86 else back.call(x, y)
	var noise := func(x: int, y: int) -> int: return (((x * 7919 + y * 104729) % 251) * 131) % 32768 # 251 colours, hard on the LZW table
	var images := [_image(240, 160, back), _image(240, 160, walk.call(3)), _image(240, 160, walk.call(3)), _image(240, 160, walk.call(9)),
		_image(240, 160, noise), _image(240, 160, back), _image(240, 160, func(_x, _y): return 0x7FFF)]
	_case("plain", images, 2)
	# more than 256 colours in one picture: reduced to fit, and the next picture is exact again
	var many := func(x: int, y: int) -> int: return (x % 32) | ((y % 32) << 5) | (((x / 32 + y / 32) % 8) << 10)
	_case("many", [_image(240, 160, back), _image(240, 160, many), _image(240, 160, back)], 1)


func _ring() -> void:
	var core: Object = ClassDB.instantiate("MgbaCore")
	ok("off_at_the_start", core.clip_push(_image(16, 16, func(_x, _y): return 1)) and core.get_clip_bytes() == 0 and core.clip_take().get_frame_count() == 0)
	ok("empty_ring_no_file", core.clip_take().encode(2).is_empty())
	core.set_clip_seconds(15)
	var images := []
	for i in 310:
		images.append(_image(16, 16, func(_x, _y): return i))
		core.clip_push(images[i])
	var shot: Object = core.clip_take()
	ok("wraps_at_the_length", shot.get_frame_count() == 300, str(shot.get_frame_count()))
	ok("memory_of_the_length", core.get_clip_bytes() == 300 * 16 * 16 * 2, str(core.get_clip_bytes()))
	_store("wrap.gif", shot.encode(1))
	var raw := PackedByteArray()
	for i in range(10, 310):
		raw.append_array(_rgb(images[i]))
	_store("wrap.rgb", raw)
	print("CLP case=wrap 16 16 1 300")
	core.set_clip_seconds(15)
	ok("same_length_keeps", core.clip_take().get_frame_count() == 300)
	core.set_clip_seconds(30)
	ok("another_length_starts_again", core.clip_take().get_frame_count() == 0)
	core.clip_push(images[0])
	core.set_clip_seconds(0)
	ok("off_releases", core.get_clip_bytes() == 0 and core.clip_take().get_frame_count() == 0)
	core.set_clip_seconds(15)
	core.clip_push(images[0])
	core.unload()
	ok("unload_releases", core.get_clip_bytes() == 0)
	ok("a_taken_clip_stays", shot.get_frame_count() == 300)


# A cartridge of a few instructions that paints the screen red: one frame in three is kept
func _emulated() -> void:
	var rom := PackedByteArray()
	rom.resize(0x1000)
	rom.encode_u32(0, 0xEA00002E) # b 0xC0
	rom[0xB2] = 0x96
	var code := [0xE3A00405, 0xE3A0101F, 0xE1C010B0, 0xE3A00404, 0xE3A01000, 0xE1C010B0, 0xEAFFFFFE]
	for i in code.size():
		rom.encode_u32(0xC0 + i * 4, code[i])
	var core: Object = ClassDB.instantiate("MgbaCore")
	var loaded: bool = core.load_rom_bytes(rom, ProjectSettings.globalize_path(DIR.path_join("synthetic.sav")))
	ok("emu_loads", loaded, str(core.take_logs()))
	if not loaded:
		return
	for i in 9:
		core.run_frame()
	ok("emu_off_keeps_nothing", core.get_clip_bytes() == 0)
	core.set_clip_seconds(15)
	for i in 30:
		core.run_frame()
	var shot: Object = core.clip_take()
	ok("emu_one_in_three", shot.get_frame_count() == 10, str(shot.get_frame_count()))
	var screen: Image = core.get_image()
	ok("emu_picture", screen.get_pixel(120, 80).r8 > 240 and screen.get_pixel(120, 80).g8 == 0, str(screen.get_pixel(120, 80)))
	_store("emu.gif", shot.encode(1))
	var one := Image.create(240, 160, false, Image.FORMAT_RGB8)
	one.fill(Color8(255, 0, 0))
	var raw := PackedByteArray()
	for i in 10:
		raw.append_array(one.get_data())
	_store("emu.rgb", raw)
	print("CLP case=emu 240 160 1 10")
	core.unload()


func _names() -> void:
	var now := {"year": 2026, "month": 1, "day": 5, "hour": 9, "minute": 3, "second": 7}
	var name := GameClip.file_name("Pokémon Emerald (USA, Europe) rev 0", now)
	ok("name", name == "Pokémon Emerald 2026-01-05 09-03-07.gif", name)
	ok("phone_default_is_off_desktop_15", VideoPrefs.default_clips() == ("off" if OS.has_feature("mobile") else "15"))


func _filled() -> Object:
	var core: Object = ClassDB.instantiate("MgbaCore")
	core.set_clip_seconds(15)
	for i in 60:
		core.clip_push(_image(240, 160, func(x, y): return ((x + i) / 8 + y / 8) % 200))
	return core


func _finished(job: RefCounted) -> void:
	var until := Time.get_ticks_msec() + 20000
	while job.busy() and Time.get_ticks_msec() < until:
		await process_frame


func _saving() -> void:
	var say := func(text: String): said.append(text)
	var job := GameClip.new()
	var dir := DIR.path_join("Tetherwalk")
	ok("save_off", job.save(_filled(), 0, "Game", false, dir, say) == "off" and not DirAccess.dir_exists_absolute(dir))
	ok("save_no_core", job.save(null, 15, "Game", false, dir, say) == "no_clip")
	var empty: Object = ClassDB.instantiate("MgbaCore")
	ok("save_empty_ring", job.save(empty, 15, "Game", false, dir, say) == "no_clip" and said.size() == 3 and not job.busy(), str(said))
	var core := _filled()
	said.clear()
	var started := Time.get_ticks_usec()
	var first := job.save(core, 15, "Game", false, dir, say)
	var took := Time.get_ticks_usec() - started
	ok("save_starts", first == "saving" and job.busy(), first)
	ok("save_does_not_hold_the_game", took < 100000, "%d us" % took)
	ok("second_request_answered", job.save(core, 15, "Game", false, dir, say) == "busy" and said.size() == 2 and said[1] != said[0], str(said))
	await _finished(job)
	var files := DirAccess.get_files_at(dir)
	ok("one_file_written", files.size() == 1 and files[0].begins_with("Game ") and files[0].ends_with(".gif"), str(files))
	ok("says_where", said.size() == 3 and said[2].contains("Tetherwalk"), str(said))
	# the same second again: a new name, the older file untouched
	var older := FileAccess.get_file_as_bytes(job.last().get("path", ""))
	var taken: String = job.last().get("path", "")
	var again := GameClip.GamePicture.free_path(dir, taken.get_file())
	ok("never_over", again != taken and again.ends_with(" (2).gif") and FileAccess.get_file_as_bytes(taken) == older, again)
	var blocker := FileAccess.open(DIR.path_join("a-file"), FileAccess.WRITE)
	blocker.store_string("x")
	blocker.close()
	job.save(core, 15, "Game", false, DIR.path_join("a-file/Tetherwalk"), say)
	await _finished(job)
	ok("cannot_write", job.last() == {"error": "cannot_write"}, str(job.last()))
	var share := FakeShare.new()
	job.save(core, 15, "Game", true, "", say, share)
	await _finished(job)
	ok("phone_shares", job.last().get("saved") == "downloads" and share.shared.size() == 2 and share.shared[1] == "image/gif" and FileAccess.file_exists(share.shared[0]), str(job.last()) + str(share.shared))
	share.answer = "old_android"
	job.save(core, 15, "Game", true, "", say, share)
	await _finished(job)
	ok("phone_cannot_share", job.last() == {"error": "cannot_share"}, str(job.last()))


func _in_the_app() -> void:
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.settings.game_name = "Pokémon Emerald (USA, Europe) rev 0"
	main.picture_dir = DIR.path_join("key")
	main.core = _filled()
	main.notice = main.OverlayNotice.new() # the game screen would have made it
	main.add_child(main.notice)
	var key := InputEventKey.new()
	key.keycode = KEY_F12
	key.shift_pressed = true
	key.pressed = true
	main._input(key)
	ok("app_shift_f12_starts", main.clip_job.busy(), main.notice.text)
	await _finished(main.clip_job)
	var files := DirAccess.get_files_at(DIR.path_join("key"))
	ok("app_shift_f12_saves_only_the_clip", files.size() == 1 and files[0].begins_with("Pokémon Emerald ") and files[0].ends_with(".gif"), str(files))
	ok("app_says_where", main.notice.text.contains("key"), main.notice.text)
	main.core.unload()
	main.core = null
	main.queue_free()
	await process_frame
