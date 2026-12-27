# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const SoundPrefs := preload("res://sound_prefs.gd")
const Seats := preload("res://seats.gd")
const GamePicture := preload("res://game_picture.gd")
const PlayTime := preload("res://play_time.gd")
const SlotScreen := preload("res://slot_screen.gd")
const Lang := preload("res://lang.gd")
const PeekSaves := preload("res://tests/check_save_peek.gd")
const UITheme := preload("res://ui_theme.gd")

const SHA := "0123456789abcdef0123456789abcdef01234567"
const DIR := "user://comforts-check"

var failed := 0


class FakeCore extends RefCounted:
	func get_image() -> Image:
		var img := Image.create(240, 160, false, Image.FORMAT_RGBA8)
		img.set_pixel(1, 0, Color.RED)
		return img

	func unload() -> void:
		pass


class FakeShare extends RefCounted:
	var answer := ""
	var shared: Array = []

	func share_file(path: String, mime: String) -> String:
		shared = [path, mime]
		return answer


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("CMF %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	await process_frame
	DirAccess.make_dir_recursive_absolute(DIR)
	_window()
	_picture()
	_play_time()
	await _in_the_app()
	await _team_in_the_list()
	print("CMF done failed=%d" % failed)
	quit(1 if failed else 0)


func _window() -> void:
	var one := [Rect2i(0, 0, 1920, 1040)]
	var saved := {"x": 100, "y": 80, "w": 900, "h": 700, "max": false}
	var got := SoundPrefs.fit_place(saved, one)
	ok("win_same_place", got == {"rect": Rect2i(100, 80, 900, 700), "max": false}, str(got))
	ok("win_screen_gone", SoundPrefs.fit_place({"x": 2500, "y": 80, "w": 900, "h": 700}, one).is_empty())
	got = SoundPrefs.fit_place({"x": 2500, "y": 80, "w": 900, "h": 700}, one + [Rect2i(1920, 0, 1920, 1080)])
	ok("win_second_screen_back", got.get("rect") == Rect2i(2500, 80, 900, 700), str(got))
	got = SoundPrefs.fit_place({"x": -200, "y": -100, "w": 2600, "h": 1600}, one, Vector2i(0, 30))
	ok("win_never_larger", got.get("rect") == Rect2i(0, 30, 1920, 1010), str(got))
	got = SoundPrefs.fit_place({"x": 1500, "y": 700, "w": 800, "h": 600, "max": true}, one)
	ok("win_pulled_inside", got.get("rect") == Rect2i(1120, 440, 800, 600) and got.get("max") == true, str(got))
	ok("win_broken_record", SoundPrefs.fit_place({}, one).is_empty() and SoundPrefs.fit_place({"x": "a", "y": 0, "w": 900, "h": 700}, one).is_empty()
		and SoundPrefs.fit_place({"x": 0, "y": 0, "w": 10, "h": 10}, one).is_empty())
	var none := PackedStringArray()
	ok("win_first_window_remembers", SoundPrefs.remembers(true, "x11", none, false, 1))
	ok("win_second_window_not", not SoundPrefs.remembers(true, "x11", none, false, 2))
	ok("win_phone_headless_tool_not", not SoundPrefs.remembers(false, "Android", none, false, 1) and not SoundPrefs.remembers(true, "headless", none, false, 1)
		and not SoundPrefs.remembers(true, "x11", PackedStringArray(["--script", "res://x.gd"]), false, 1) and not SoundPrefs.remembers(true, "x11", none, true, 1))
	ok("win_first_full_hd", SoundPrefs.first_place(Rect2i(0, 0, 1920, 1080)) == Rect2i(240, 135, 1440, 810), str(SoundPrefs.first_place(Rect2i(0, 0, 1920, 1080))))
	var wide := SoundPrefs.first_place(Rect2i(1920, 40, 3440, 1400), Vector2i(0, 30)) # an ultrawide second monitor with a bar
	ok("win_first_ultrawide", wide.size == Vector2i(1825, 1027) and Rect2i(1920, 70, 3440, 1370).encloses(wide), str(wide))
	var small := SoundPrefs.first_place(Rect2i(0, 0, 800, 600))
	ok("win_first_small", small.size == Vector2i(720, 480) and SoundPrefs.first_place(Rect2i(0, 0, 640, 480)).size == Vector2i(640, 480), str(small))
	var at := SoundPrefs.cascade(Vector2i(460, 170), Vector2i(1000, 700), one[0], 2)
	ok("win_second_window_steps", at == Vector2i(508, 218), str(at))
	at = SoundPrefs.cascade(Vector2i(920, 340), Vector2i(1000, 700), one[0], 2)
	ok("win_second_window_no_room", at == Vector2i(872, 292), str(at))
	var two := one + [Rect2i(1920, 0, 2560, 1400)]
	var there := SoundPrefs.other_monitor("X11", two, 0, 2)
	ok("win_second_window_takes_the_other_monitor", there == SoundPrefs.first_place(two[1]), str(there))
	there = SoundPrefs.other_monitor("Windows", two, 1, 2)
	ok("win_second_window_takes_the_other_monitor_from_the_right_one", there == SoundPrefs.first_place(two[0]), str(there))
	var three := two + [Rect2i(4480, 0, 1920, 1080)]
	ok("win_third_window_takes_the_third_monitor", SoundPrefs.other_monitor("Windows", three, 0, 3) == SoundPrefs.first_place(three[2]))
	ok("win_third_window_with_two_monitors_steps", not SoundPrefs.other_monitor("Windows", two, 0, 3).has_area())
	ok("win_one_monitor_steps", not SoundPrefs.other_monitor("Windows", one, 0, 2).has_area())
	ok("win_mirrored_monitors_step", not SoundPrefs.other_monitor("Windows", one + one, 0, 2).has_area())
	ok("win_wayland_steps", not SoundPrefs.other_monitor("Wayland", two, 0, 2).has_area())
	ok("win_no_opener_monitor_steps", not SoundPrefs.other_monitor("X11", two, -1, 2).has_area() and not SoundPrefs.other_monitor("X11", two, 5, 2).has_area())
	var args := Seats.child_args(2, 1)
	ok("win_second_window_is_told_the_monitor", args[args.size() - 1] == "--from-screen=1" and Seats.from_screen(args) == 1, str(args))
	ok("win_no_monitor_told", Seats.from_screen(Seats.child_args(2)) == -1 and Seats.asked_seat(args.slice(args.find("--") + 1)) == 2)
	var screen: Rect2i = one[0]
	var rect := Rect2i(10, 20, 800, 600)
	var kept := SoundPrefs.place_of(DisplayServer.WINDOW_MODE_WINDOWED, rect, screen, {})
	ok("win_keep_windowed", kept == {"x": 10, "y": 20, "w": 800, "h": 600, "max": false}, str(kept))
	var big := SoundPrefs.place_of(DisplayServer.WINDOW_MODE_MAXIMIZED, screen, screen, kept)
	ok("win_keep_maximised", big == {"x": 10, "y": 20, "w": 800, "h": 600, "max": true}, str(big))
	big = SoundPrefs.place_of(DisplayServer.WINDOW_MODE_MAXIMIZED, screen, Rect2i(1920, 0, 1920, 1080), kept)
	ok("win_keep_maximised_other_screen", Rect2i(1920, 0, 1920, 1080).encloses(Rect2i(big.x, big.y, big.w, big.h)) and big.max, str(big))
	ok("win_keep_fullscreen", SoundPrefs.place_of(DisplayServer.WINDOW_MODE_FULLSCREEN, screen, screen, kept) == kept)
	var cfg := ConfigFile.new()
	cfg.set_value("sound", "place", kept)
	var p := SoundPrefs.new()
	p.load_from(cfg)
	ok("win_record_loaded", p.place == kept, str(p.place))


func _picture() -> void:
	var src: Image = FakeCore.new().get_image()
	var now := {"year": 2026, "month": 1, "day": 5, "hour": 9, "minute": 3, "second": 7}
	var name := GamePicture.file_name("Pokémon Emerald (USA, Europe) rev 0", now)
	ok("pic_name", name == "Pokémon Emerald 2026-01-05 09-03-07.png", name)
	name = GamePicture.file_name("../a:b", now)
	ok("pic_name_safe", not name.contains("/") and not name.contains(":") and not name.begins_with("."), name)
	var path := GamePicture.write(src, DIR.path_join("Tetherwalk"), "x.png")
	var back := Image.load_from_file(path) if path != "" else null
	ok("pic_size", back != null and back.get_size() == Vector2i(960, 640), str(back))
	ok("pic_nearest", back != null and back.get_pixel(4, 0) == Color.RED and back.get_pixel(7, 3) == Color.RED and back.get_pixel(3, 0) != Color.RED)
	ok("pic_source_untouched", src.get_size() == Vector2i(240, 160))
	var second := GamePicture.write(src, DIR.path_join("Tetherwalk"), "x.png")
	ok("pic_never_over", second.get_file() == "x (2).png", second)
	var blocker := FileAccess.open(DIR.path_join("a-file"), FileAccess.WRITE)
	blocker.store_string("x")
	blocker.close()
	var got := GamePicture.take(src, "Game", false, DIR.path_join("a-file/Tetherwalk"))
	ok("pic_cannot_write", got == {"error": "cannot_write"}, str(got))
	ok("pic_no_folder", GamePicture.take(src, "Game", false, "") == {"error": "cannot_write"})
	ok("pic_no_picture", GamePicture.take(null, "Game", false, DIR) == {"error": "no_picture"})
	var share := FakeShare.new()
	got = GamePicture.take(src, "Game", true, "", share)
	ok("pic_phone_shares", got.get("saved") == "downloads" and share.shared.size() == 2 and share.shared[1] == "image/png" and FileAccess.file_exists(share.shared[0]), str(got) + str(share.shared))
	share.answer = "old_android"
	ok("pic_phone_cannot", GamePicture.take(src, "Game", true, "", share) == {"error": "cannot_share"})


# A battery save: two copies of 14 sectors, section 0 of each at the sector `rot` places on, with its footer and checksum
func _save(copies: Array, sum_size := 0xF2C) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(0x20000)
	data.fill(0xFF)
	for c in copies.size():
		var v: Dictionary = copies[c]
		var rot: int = v.get("rot", 0)
		for i in 14:
			var at := (c * 14 + (i + rot) % 14) * 0x1000
			for o in range(0, 0x1000, 4):
				data.encode_u32(at + o, 0)
			if i == 0:
				data.encode_u16(at + 0x0E, v.hours)
				data.encode_u8(at + 0x10, v.minutes)
				data.encode_u32(at + 0x20, 0x89ABCDEF)
			var sum := 0
			for o in range(0, sum_size, 4):
				sum = (sum + data.decode_u32(at + o)) & 0xFFFFFFFF
			data.encode_u16(at + 0xFF4, i)
			data.encode_u16(at + 0xFF6, ((sum >> 16) + sum) & 0xFFFF)
			data.encode_u32(at + 0xFF8, v.get("signature", 0x08012025))
			data.encode_u32(at + 0xFFC, v.counter)
	return data


func _play_time() -> void:
	var old := {"hours": 1, "minutes": 2, "counter": 4}
	var new := {"hours": 12, "minutes": 40, "counter": 5, "rot": 5}
	ok("time_newer_second", PlayTime.minutes(_save([old, new])) == 760)
	ok("time_newer_first", PlayTime.minutes(_save([new, old])) == 760)
	var hurt := _save([old, new])
	hurt[(14 + 5) * 0x1000 + 0x0E] = 99
	ok("time_damaged_falls_back", PlayTime.minutes(hurt) == 62, str(PlayTime.minutes(hurt)))
	hurt[0x0E] = 99
	ok("time_both_damaged", PlayTime.minutes(hurt) == -1)
	ok("time_wrapped_counter", PlayTime.minutes(_save([{"hours": 1, "minutes": 0, "counter": 0xFFFFFFFF}, {"hours": 2, "minutes": 0, "counter": 0}])) == 120)
	ok("time_one_copy", PlayTime.minutes(_save([old])) == 62)
	for size in [0xF24, 0x890]:
		ok("time_size_%x" % size, PlayTime.minutes(_save([old], size)) == 62)
	var extra := _save([old], 0xF24) # a hack's own data after the checksummed bytes
	extra[0xF40] = 7
	ok("time_extra_data", PlayTime.minutes(extra) == 62)
	ok("time_other_signature", PlayTime.minutes(_save([{"hours": 3, "minutes": 0, "counter": 1, "signature": 0x01121999}])) == 180)
	ok("time_odd_minutes", PlayTime.minutes(_save([{"hours": 1, "minutes": 75, "counter": 1}])) == -1)
	var erased := PackedByteArray()
	erased.resize(0x20000)
	erased.fill(0xFF)
	ok("time_unreadable", PlayTime.minutes(erased) == -1 and PlayTime.minutes(PackedByteArray()) == -1 and PlayTime.minutes(erased.slice(0, 100)) == -1
		and PlayTime.of_file(DIR.path_join("nothing.sav")) == -1)
	ok("time_text", PlayTime.text(760) == "12 h 40 min" and PlayTime.text(40) == "40 min", PlayTime.text(760))


func _in_the_app() -> void:
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	ok("app_script_run_keeps_no_window", not main.window_kept)

	var lib = main.library
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	var f := FileAccess.open(lib.save_path(SHA), FileAccess.WRITE)
	f.store_buffer(_save([{"hours": 12, "minutes": 40, "counter": 1}]))
	f.close()
	var s := SlotScreen.new()
	main.add_child(s)
	s.setup(main._slot_store(), SHA, "Game", main.settings, main.cfg)
	await process_frame
	var state := s.find_child("slot_state_1", true, false) as Label
	ok("app_save_list_shows_time", state != null and state.text.ends_with("12 h 40 min"), "<none>" if state == null else state.text)
	s.queue_free()

	main.settings.game_name = "Pokémon Emerald (USA, Europe) rev 0"
	main.picture_dir = DIR.path_join("f12")
	main.core = FakeCore.new()
	main.notice = main.OverlayNotice.new() # the game screen would have made it
	main.add_child(main.notice)
	var key := InputEventKey.new()
	key.keycode = KEY_F12
	key.pressed = true
	main._input(key)
	var files := DirAccess.get_files_at(DIR.path_join("f12"))
	ok("app_f12_saves", files.size() == 1 and files[0].begins_with("Pokémon Emerald "), str(files))
	ok("app_says_where", main.notice.text.contains("f12"), main.notice.text)
	main.gamepad.key_target = "speed"
	main._input(key)
	main.gamepad.key_target = ""
	ok("app_f12_being_assigned_saves_nothing", DirAccess.get_files_at(DIR.path_join("f12")).size() == 1)
	var speed: String = main.gamepad.speed_key
	main.gamepad.speed_key = "F12"
	ok("app_f12_given_to_speed_is_not_free", not main.gamepad.is_free_key(KEY_F12) and main.gamepad.is_free_key(KEY_F1))
	main.gamepad.speed_key = speed
	main.picture_dir = DIR.path_join("a-file/no")
	var got: Dictionary = main.save_picture()
	ok("app_says_why_not", got.get("error") == "cannot_write" and main.notice.text != "", str(got) + main.notice.text)
	main.core = null
	main.queue_free()
	await process_frame


# The badges-and-team line of a save's card, on a phone's width and a window's: a short team, six long names, no line. The row's buttons
# stay inside the view.
func _team_in_the_list() -> void:
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	Lang.set_code("en") # the lines are compared word for word, whatever the system speaks
	var sha: String = main.library.SUPPORTED[0].sha1
	var long: Array = []
	for i in 6:
		long.append(PeekSaves.mon("WWWWWWWWWW", 100))
	var states := {
		"short": {"party": [PeekSaves.mon("TREECKO", 14), PeekSaves.mon("RALTS", 9)], "badges": 3},
		"six": {"party": long, "badges": 8},
		"none": {"party": []},
	}
	for view: Vector2i in [Vector2i(360, 800), Vector2i(1280, 720)]:
		for tag: String in states:
			var f := FileAccess.open(main.library.save_path(sha), FileAccess.WRITE)
			f.store_buffer(PeekSaves.save("bpee", [states[tag].merged({"minutes": 760})]))
			f.close()
			var vp := SubViewport.new()
			vp.size = view
			root.add_child(vp)
			var host := Control.new()
			host.theme = UITheme.build()
			host.set_anchors_preset(Control.PRESET_FULL_RECT)
			vp.add_child(host)
			var s := SlotScreen.new()
			host.add_child(s)
			s.setup(main._slot_store(), sha, "Game", main.settings, main.cfg)
			for i in 6:
				await process_frame
			var name := "team_%s_%d" % [tag, view.x]
			var state := s.find_child("slot_state_1", true, false) as Label
			var row := s.find_child("slot_1", true, false) as Control
			var team := s.find_child("slot_team_1", true, false) as Label
			var text := "<none>" if state == null else state.text + ("" if team == null else "\n" + team.text)
			match tag:
				"short":
					ok(name, text.ends_with("12 h 40 min\n3 badges · TREECKO Lv. 14, RALTS Lv. 9"), text)
				"six":
					ok(name, text.contains("\n8 badges · WWWWWWWWWW Lv. 100, ") and text.count("Lv. 100") == 6, text)
				"none":
					ok(name, text.ends_with("12 h 40 min") and not text.contains("\n"), text)
			var buttons := [s.find_child("slot_play_1", true, false), s.find_child("slot_more_1", true, false)]
			ok(name + "_buttons_in_view", buttons.all(func(b): return b != null and b.get_global_rect().position.x >= 0.0 and b.get_global_rect().end.x <= view.x + 0.5),
				str(buttons.map(func(b): return "null" if b == null else str(b.get_global_rect()))))
			var inside := [state, team].all(func(l): return l == null or (row != null and row.get_global_rect().grow(0.5).encloses(l.get_global_rect())))
			ok(name + "_row_holds_the_text", row != null and state != null and inside and row.size.y < view.y * 0.5,
				"" if row == null else "%s %s" % [row.get_global_rect(), "" if team == null else str(team.get_global_rect())])
			print("CMF-height %s %d" % [name, 0 if row == null else int(row.size.y)])
			vp.queue_free()
			await process_frame
	main.queue_free()
