# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Gamepad := preload("res://gamepad.gd")
const Seats := preload("res://seats.gd")
const SeatRouter := preload("res://seat_router.gd")
const SettingsScreen := preload("res://settings_screen.gd")

var failed := 0
var checks := 0
var dir := "user://bl1b/"


func ok(name: String, cond: bool, detail := "") -> void:
	checks += 1
	print("PADS %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func jb(device: int, button: int, pressed := true) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.device = device
	e.button_index = button
	e.pressed = pressed
	return e


# The mask while one button is held on the pad, then let go
func held(g: Gamepad, device: int, button: int) -> int:
	g.handle(jb(device, button))
	var m := g.mask
	g.handle(jb(device, button, false))
	return m


# A window of the portal on this PC: a Gamepad with its seat number, the pads plugged in (A, B, C: three different units)
func window(seat_n: int) -> Gamepad:
	var g := Gamepad.new()
	g.setup(ConfigFile.new(), "user://bl1b_%d.cfg" % seat_n)
	g.add_device(0, "Pad A", "guid-a", false, 0, "SA")
	g.add_device(1, "Pad B", "guid-b", false, 0, "SB")
	g.add_device(2, "Pad C", "guid-c", false, 0, "SC")
	if seat_n > 0:
		open_seat(seat_n)
		g.start_window_rule(seat_n)
	return g


# The lock a real window writes (this process's id, fresh): Seats.taken() sees the seat as open
func open_seat(n: int) -> void:
	DirAccess.make_dir_recursive_absolute(dir.path_join(Seats.DIR))
	var f := FileAccess.open(Seats.lock_path(n), FileAccess.WRITE)
	f.store_string("%d nonce%d" % [OS.get_process_id(), n])
	f.close()


# The window closes: its lock and its pads file go (Seats.release does the same for a real one)
func close_window(g: Gamepad, n: int) -> void:
	DirAccess.remove_absolute(Seats.lock_path(n))
	if FileAccess.file_exists(Seats.pads_path(n)):
		DirAccess.remove_absolute(Seats.pads_path(n))
	g.free()


func _initialize() -> void:
	Seats.base = dir
	DirAccess.make_dir_recursive_absolute(dir.path_join(Seats.DIR))
	one_window()
	two_windows()
	three_windows()
	shell_seats()
	keyboard_and_phone()
	await settings_page()
	print("PADS done %d checks, %d failed" % [checks, failed])
	quit(1 if failed > 0 else 0)


func one_window() -> void:
	var a := 1 # the GBA A key's button by default (b:1)
	var g := window(0)
	ok("one_window_any_pad_drives_it", held(g, 0, a) == 1 and held(g, 1, a) == 1 and held(g, 2, a) == 1)
	ok("one_window_has_no_notice", not g.has_no_pad() and g.toast_text == "")
	var h := window(1) # the first window with nobody beside it: the same
	ok("one_first_window_alone_listens_to_every_pad", h.listen_all and held(h, 0, a) == 1 and held(h, 1, a) == 1 and held(h, 2, a) == 1)
	ok("one_first_window_alone_publishes_nothing", not FileAccess.file_exists(Seats.pads_path(1)))
	ok("one_first_window_alone_menus_read_every_pad", h.ui_devices().is_empty())
	close_window(h, 1)
	g.free()


func two_windows() -> void:
	var a := 1
	var w1 := window(1)
	var w2 := window(2)
	# no pad assigned to the second window
	ok("two_second_window_has_no_pad_yet", w2.has_no_pad() and not w2.listen_all and w2.ticked.is_empty())
	ok("two_pad_drives_only_the_first", held(w1, 0, a) == 1 and held(w2, 0, a) == 0 and held(w1, 1, a) == 1 and held(w2, 1, a) == 0)
	ok("two_second_window_shows_the_notice", w2.toast_text.contains("no controller yet") and w2.toast_text.contains("Controller"), w2.toast_text)
	ok("two_first_window_shows_no_notice", w1.toast_text == "")
	ok("two_second_window_menus_read_no_pad", w2.ui_devices().is_empty() and w2.listens_to(0) == false)
	# the notice is not repeated at every press
	w2.toast_text = ""
	held(w2, 0, a)
	ok("two_notice_is_not_repeated_at_every_press", w2.toast_text == "", w2.toast_text)
	# pad B is assigned to the second window
	w2.set_listens(1, true)
	w1.refresh_elsewhere()
	ok("two_assigned_pad_drives_the_second", held(w2, 1, a) == 1 and not w2.has_no_pad())
	ok("two_assigned_pad_stops_driving_the_first", held(w1, 1, a) == 0 and not w1.listens_to(1))
	ok("two_other_pad_still_drives_only_the_first", held(w1, 0, a) == 1 and held(w2, 0, a) == 0)
	ok("two_first_window_menus_leave_the_assigned_pad", 1 not in w1.ui_devices() and 0 in w1.ui_devices() and 2 in w1.ui_devices(), str(w1.ui_devices()))
	ok("two_first_window_still_unfiltered_for_the_rest", w1.listen_all)
	# a pad held down when it is assigned to the other window lets go in the first
	w1.handle(jb(2, a))
	w2.set_listens(2, true)
	w1.refresh_elsewhere()
	ok("two_a_pad_taken_by_the_other_window_lets_go", w1.mask == 0, str(w1.mask))
	w1.handle(jb(2, a, false))
	w2.set_listens(2, false)
	w1.refresh_elsewhere()
	ok("two_a_pad_given_back_drives_the_first_again", held(w1, 2, a) == 1 and held(w2, 2, a) == 0)
	# the second window closes: B goes back to the first
	close_window(w2, 2)
	w1.refresh_elsewhere()
	ok("two_second_window_closes_its_pad_goes_back", held(w1, 1, a) == 1 and w1.listens_to(1))
	# a crashed second window leaves its pads file behind but its lock goes stale: it claims nothing
	var w2b := window(2)
	w2b.set_listens(1, true)
	w1.refresh_elsewhere()
	ok("two_crash_setup_pad_is_the_seconds", held(w1, 1, a) == 0)
	DirAccess.remove_absolute(Seats.lock_path(2)) # killed: no release ran, the pads file stays
	w1.refresh_elsewhere()
	ok("two_crashed_window_claims_nothing", FileAccess.file_exists(Seats.pads_path(2)) and held(w1, 1, a) == 1)
	DirAccess.remove_absolute(Seats.pads_path(2))
	w2b.free()
	# a new window on the seat of a crashed one does not inherit its ticks
	open_seat(2)
	var f := FileAccess.open(Seats.pads_path(2), FileAccess.WRITE)
	f.store_string(JSON.stringify(["guid-b/s:SB"]))
	f.close()
	var w2c := window(2)
	w1.refresh_elsewhere()
	ok("two_new_window_starts_with_no_pad", w2c.has_no_pad() and held(w1, 1, a) == 1 and held(w2c, 1, a) == 0)
	close_window(w2c, 2)
	w1.set_listen_all(false)
	ok("two_first_window_can_still_choose_its_pads", not w1.listen_all and w1.ticked.size() <= 1)
	w1.set_listen_all(true)
	close_window(w1, 1)


func three_windows() -> void:
	var a := 1
	var w1 := window(1)
	var w2 := window(2)
	var w3 := window(3)
	w2.set_listens(1, true)
	w3.set_listens(2, true)
	w1.refresh_elsewhere()
	ok("three_first_keeps_only_the_unassigned_pad", held(w1, 0, a) == 1 and held(w1, 1, a) == 0 and held(w1, 2, a) == 0)
	ok("three_second_has_only_its_pad", held(w2, 1, a) == 1 and held(w2, 0, a) == 0 and held(w2, 2, a) == 0)
	ok("three_third_has_only_its_pad", held(w3, 2, a) == 1 and held(w3, 0, a) == 0 and held(w3, 1, a) == 0)
	# a pad ticked in two later windows drives both (the player chose it)
	w3.set_listens(1, true)
	ok("three_a_pad_ticked_twice_drives_both", held(w2, 1, a) == 1 and held(w3, 1, a) == 1 and held(w1, 1, a) == 0)
	# the third window has no pad until it is given one
	w3.set_listens(1, false)
	w3.set_listens(2, false)
	w1.refresh_elsewhere()
	ok("three_third_with_nothing_ticked_reads_none", w3.has_no_pad() and held(w3, 0, a) == 0 and held(w3, 2, a) == 0 and held(w1, 2, a) == 1)
	close_window(w3, 3)
	close_window(w2, 2)
	w1.refresh_elsewhere()
	ok("three_all_closed_the_first_has_every_pad", held(w1, 0, a) == 1 and held(w1, 1, a) == 1 and held(w1, 2, a) == 1)
	close_window(w1, 1)


func shell_seats() -> void:
	var r := SeatRouter.new()
	r.pad_seat = {0: 0, 1: 1, 2: 2}
	ok("shell_each_pad_goes_to_one_seat", r.target(jb(0, 1)) == 0 and r.target(jb(1, 1)) == 1 and r.target(jb(2, 1)) == 2)
	ok("shell_an_unassigned_pad_drives_nobody", r.target(jb(7, 1)) == SeatRouter.TARGET_NOBODY)
	r.release(1)
	ok("shell_a_released_pad_drives_nobody_until_claimed", r.target(jb(1, 1)) == SeatRouter.TARGET_NOBODY)
	r.claim(2)
	r.target(jb(1, 4))
	ok("shell_a_claim_gives_the_next_pad_to_that_seat", r.pad_seat.get(1, -1) == 2, str(r.pad_seat))
	# the hosted seats' gamepads filter by the shell's pairing (pad_filter) and carry no window rule of their own
	var seat_pads := {0: 0, 1: 1}
	var g1 := Gamepad.new()
	var g2 := Gamepad.new()
	g1.pad_filter = func(d: int) -> bool: return seat_pads.get(d, -1) == 0
	g2.pad_filter = func(d: int) -> bool: return seat_pads.get(d, -1) == 1
	ok("shell_hosted_seats_carry_no_window_rule", g1.window_seat == 0 and g2.window_seat == 0 and g1.listen_all and g2.listen_all and not g1.has_no_pad())
	ok("shell_seat_filters_are_exclusive", g1._takes(0) and not g1._takes(1) and g2._takes(1) and not g2._takes(0))
	g1.free()
	g2.free()


func keyboard_and_phone() -> void:
	var w1 := window(1)
	var w2 := window(2)
	ok("keys_the_keyboard_reads_the_same_in_a_later_window", w2.keyboard_mask() == w1.keyboard_mask() and w2.key_masks() == w1.key_masks())
	ok("keys_a_game_key_is_still_a_game_key_in_a_later_window", w2.is_game_key(KEY_Z) == w1.is_game_key(KEY_Z))
	ok("keys_the_keyboard_owner_is_not_tied_to_the_pad_rule", w2.keyboard_owner == w1.keyboard_owner and w2.key_code("A") == w1.key_code("A"))
	# the phone controller sets the seat's mask directly, not through the pad filter
	w2.mask = 0
	w2.mask |= 1
	ok("keys_the_phone_mask_is_not_filtered", w2.mask == 1)
	for src in ["phone_seat.gd", "phone_control.gd"]:
		var text := FileAccess.get_file_as_string("res://" + src)
		ok("keys_%s_does_not_use_the_pad_filter" % src.get_basename(), text != "" and not text.contains("listens_to") and not text.contains("window_seat"))
	close_window(w2, 2)
	close_window(w1, 1)


func settings_page() -> void:
	# the Controller page of a later window carries the note; the first window's does not
	for n in [1, 2]:
		var g := window(n)
		var s := SettingsScreen.new()
		root.add_child(s)
		var box := VBoxContainer.new()
		root.add_child(box)
		s.pad_conf = g
		s._fill_windows(box)
		await process_frame
		var note := box.find_child("no_pad_note", true, false)
		if n == 1:
			ok("page_first_window_has_no_note", note == null)
		else:
			ok("page_later_window_tells_how_to_pick_a_pad", note != null and (note as Label).text.contains("Tick one below"), str(note))
			ok("page_later_window_lists_the_pads_to_tick", box.find_child("listen_0", true, false) != null and box.find_child("listen_1", true, false) != null)
			ok("page_later_window_listens_to_every_is_off", not (box.find_child("listen_all", true, false) as CheckBox).button_pressed)
		box.queue_free()
		s.queue_free()
		close_window(g, n)
