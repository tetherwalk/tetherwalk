# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Portal := preload("res://portal.gd")
const Seats := preload("res://seats.gd")
const CrashLog := preload("res://crash_log.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const OptionSheet := preload("res://option_sheet.gd")
const TouchScroll := preload("res://touch_scroll.gd")
const NoticeFilter := preload("res://notice_filter.gd")
const TouchPrefs := preload("res://touch_prefs.gd")
const Gamepad := preload("res://gamepad.gd")
const UIScale := preload("res://ui_scale.gd")
const SafeFrame := preload("res://safe_frame.gd")

var failed := 0
var checks := 0
var scratch := ""


func ok(name: String, cond: bool, detail := "") -> void:
	checks += 1
	print("SI %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _initialize() -> void:
	scratch = ProjectSettings.globalize_path("user://w3-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	seats()
	lines()
	crash()
	await dialogs()
	await scroll()
	notice()
	comp()
	gamepad()
	await window()
	shared_on_purpose()
	print("SI done (%d checks, %d failed)" % [checks, failed])
	quit(1 if failed > 0 else 0)


func seats() -> void:
	Seats.seat = 1
	Seats.current = 0
	ok("seats_first_claim_is_the_process_seat", Seats.claim(0, true) == 1 and Seats.seat == 1)
	ok("seats_extra_claim_keeps_the_process_seat", Seats.claim(0, true, true) == 2 and Seats.seat == 1)
	ok("seats_third_extra_claim", Seats.claim(0, false, true) == 3 and Seats.seat == 1)
	ok("seats_a_fourth_finds_none", Seats.claim(0, false, true) == 0)
	ok("seats_all_three_held", Seats.taken(1) and Seats.taken(2) and Seats.taken(3) and Seats.claimed)
	Seats.release(2)
	ok("seats_release_one_frees_only_that_seat", not Seats.taken(2) and Seats.taken(1) and Seats.taken(3) and Seats.claimed)
	Seats.release()
	ok("seats_release_all", not Seats.taken(1) and not Seats.taken(3) and not Seats.claimed)
	Seats.current = 2
	ok("seats_cur_follows_current", Seats.cur() == 2)
	Seats.current = 0
	ok("seats_cur_is_the_process_seat_by_default", Seats.cur() == 1)
	ok("seats_paths_per_seat", Seats.user("user://a", 2) == "user://seat2/a" and Seats.user("user://a", 1) == "user://a"
		and Seats.tmp_suffix(3) != Seats.tmp_suffix(2))


func lines() -> void:
	var a := Portal.Lines.new()
	var b := Portal.Lines.new()
	ok("lines_first_piece_of_a_waits", Portal.take_part("@@coop-part 5 1/2 AAA", a) == "")
	ok("lines_first_piece_of_b_waits", Portal.take_part("@@coop-part 5 1/2 xxx", b) == "")
	ok("lines_a_completes_with_its_own_pieces", Portal.take_part("@@coop-part 5 2/2 BBB", a) == "AAABBB")
	ok("lines_b_completes_with_its_own_pieces", Portal.take_part("@@coop-part 5 2/2 yyy", b) == "xxxyyy")
	Portal.take_part("@@coop-part 9 1/3 q", a)
	Portal.part_reset(b)
	ok("lines_reset_of_one_leaves_the_other", a.part_n == 3 and b.part_n == 0)
	Portal.part_reset(a)
	ok("lines_the_shared_state_is_untouched", Portal.shared.part_n == 0 and Portal.shared != a and Portal.shared != b)
	Portal.take_part("@@coop-part 7 1/2 sh")
	ok("lines_default_call_uses_the_shared_state", Portal.shared.part_n == 2 and a.part_n == 0)
	Portal.part_reset()


func crash() -> void:
	var d2 := scratch.path_join("c2")
	var d3 := scratch.path_join("c3")
	DirAccess.make_dir_recursive_absolute(d2)
	DirAccess.make_dir_recursive_absolute(d3)
	Seats.seat = 1
	var own := CrashLog.path
	Seats.current = 2
	ok("crash_off_until_started_for_that_seat", not CrashLog.is_on())
	CrashLog.start(d2, d2)
	CrashLog.note("lobby", "two")
	Seats.current = 3
	ok("crash_the_other_seat_is_still_off", not CrashLog.is_on())
	CrashLog.start(d3, d3)
	CrashLog.note("saves", "three")
	var f2 := d2.path_join(CrashLog.FILE)
	var f3 := d3.path_join(CrashLog.FILE)
	ok("crash_each_seat_writes_its_own_file", FileAccess.file_exists(f2) and FileAccess.file_exists(f3))
	ok("crash_the_files_hold_each_seats_screen", FileAccess.get_file_as_string(f2).contains("lobby") and not FileAccess.get_file_as_string(f2).contains("saves")
		and FileAccess.get_file_as_string(f3).contains("saves"))
	Seats.current = 0
	ok("crash_the_process_seat_is_untouched", CrashLog.path == own and CrashLog._now.get("screen", "") != "saves")
	Seats.current = 2
	CrashLog.mark("closed")
	Seats.current = 3
	ok("crash_a_mark_is_per_seat", FileAccess.get_file_as_string(f2).contains("closed") and not FileAccess.get_file_as_string(f3).contains("closed"))
	Seats.current = 0
	CrashLog._others.clear()


func make_window(pos: Vector2i) -> Window:
	var w := Window.new()
	w.size = Vector2i(300, 200)
	w.position = pos
	root.add_child(w)
	return w


func dialogs() -> void:
	ChoiceDialog.reset()
	var w1 := make_window(Vector2i(0, 0))
	var w2 := make_window(Vector2i(300, 0))
	var c1 := Control.new()
	var c2 := Control.new()
	w1.add_child(c1)
	w2.add_child(c2)
	await process_frame
	var d1a := ChoiceDialog.open("One", "first", [{"text": "OK"}], {"owner": c1})
	var d1b := ChoiceDialog.open("One again", "second", [{"text": "OK"}], {"owner": c1})
	var d2a := ChoiceDialog.open("Two", "first", [{"text": "OK"}], {"owner": c2})
	await process_frame
	ok("dialogs_each_window_shows_its_own_at_once", ChoiceDialog.current(c1) == d1a and ChoiceDialog.current(c2) == d2a)
	ok("dialogs_a_window_queue_waits_behind_its_own", not d1b.is_inside_tree() and ChoiceDialog.pending().size() == 3)
	ok("dialogs_the_dialog_sits_in_its_windows_viewport", d1a.get_window() == w1 and d2a.get_window() == w2)
	ok("dialogs_back_in_one_window_leaves_the_other", ChoiceDialog.back(c1) and ChoiceDialog.current(c2) == d2a)
	await process_frame
	await process_frame
	ok("dialogs_the_queue_of_that_window_moves_on", ChoiceDialog.current(c1) == d1b and ChoiceDialog.current(c2) == d2a)
	ok("dialogs_no_window_one_answers_for_the_other", not ChoiceDialog.back(w1) or ChoiceDialog.current(c2) == d2a)
	ChoiceDialog.reset()
	await process_frame
	# the drop-down list
	var o1 := OptionButton.new()
	var o2 := OptionButton.new()
	for o in [o1, o2]:
		o.add_item("a")
		o.add_item("b")
	w1.add_child(o1)
	w2.add_child(o2)
	await process_frame
	var s1 := OptionSheet.open(o1)
	var s2 := OptionSheet.open(o2)
	ok("sheets_one_per_window", s1 != s2 and OptionSheet.current(o1) == s1 and OptionSheet.current(o2) == s2)
	ok("sheets_open_again_in_a_window_is_the_same_sheet", OptionSheet.open(o1) == s1)
	ok("sheets_back_closes_that_windows_sheet_only", OptionSheet.back(o1) and OptionSheet.current(o2) == s2)
	OptionSheet.back(o2)
	await process_frame
	w1.queue_free()
	w2.queue_free()
	await process_frame


func scroll() -> void:
	var w1 := make_window(Vector2i(0, 0))
	var w2 := make_window(Vector2i(300, 0))
	var lists: Array = []
	for w in [w1, w2]:
		var sc := ScrollContainer.new()
		sc.size = Vector2(200, 100)
		sc.custom_minimum_size = Vector2(200, 100)
		w.add_child(sc)
		var ts := TouchScroll.new()
		sc.add_child(ts)
		lists.append(ts)
	await process_frame
	ok("scroll_both_lists_are_known", TouchScroll.all.has(lists[0]) and TouchScroll.all.has(lists[1]))
	# the second window's list is drawn "later" than the first: in one window that would cover it; across windows it must not
	var p := Vector2(20, 20)
	ok("scroll_a_list_in_another_window_never_covers_it", lists[0]._inside(p))
	ok("scroll_replaying_is_a_per_window_set", TouchScroll._replaying is Dictionary and TouchScroll._replaying.is_empty())
	w1.queue_free()
	w2.queue_free()
	await process_frame
	ok("scroll_lists_leave_with_their_window", not TouchScroll.all.has(lists[0]) and not TouchScroll.all.has(lists[1]))


func notice() -> void:
	NoticeFilter.forget_rooms()
	Seats.seat = 1
	Seats.current = 2
	NoticeFilter.forget_rooms()
	NoticeFilter.remember_room("ABCD")
	Seats.current = 3
	NoticeFilter.forget_rooms()
	NoticeFilter.remember_room("WXYZ")
	ok("notice_each_seat_masks_only_its_code", NoticeFilter.clean("Room WXYZ is ready") != "Room WXYZ is ready"
		and NoticeFilter.clean("Room ABCD is ready") == "Room ABCD is ready")
	Seats.current = 2
	ok("notice_the_other_seat_masks_its_own", NoticeFilter.clean("Room ABCD is ready") != "Room ABCD is ready"
		and NoticeFilter.clean("Room WXYZ is ready") == "Room WXYZ is ready")
	Seats.current = 0
	ok("notice_the_process_seat_knows_none", NoticeFilter.room_codes.is_empty())
	# the error clock: one notice a minute per seat
	NoticeFilter.reset_error_clock()
	Seats.current = 2
	NoticeFilter.reset_error_clock()
	var first_a := NoticeFilter.friendly_error(1000)
	Seats.current = 3
	NoticeFilter.reset_error_clock()
	var first_b := NoticeFilter.friendly_error(1500)
	Seats.current = 2
	ok("notice_error_clock_is_per_seat", first_a != "" and first_b != "" and NoticeFilter.friendly_error(2000) == "")
	Seats.current = 0
	ok("notice_the_process_clock_is_still_open", NoticeFilter.friendly_error(2000) != "")
	NoticeFilter.reset_error_clock()
	NoticeFilter._other_codes.clear()
	NoticeFilter._other_error_ms.clear()


func comp() -> void:
	Seats.seat = 1
	TouchPrefs.key_comp = 1.0
	Seats.current = 2
	TouchPrefs.set_comp(0.5)
	Seats.current = 3
	TouchPrefs.set_comp(0.75)
	var p := TouchPrefs.new()
	ok("comp_a_seat_reads_its_own", is_equal_approx(TouchPrefs.comp(), 0.75) and is_equal_approx(p.scale(), float(p.values["scale"]) / 100.0 * 0.75))
	Seats.current = 2
	ok("comp_the_other_seat_reads_its_own", is_equal_approx(TouchPrefs.comp(), 0.5))
	Seats.current = 0
	ok("comp_the_process_seat_is_untouched", is_equal_approx(TouchPrefs.comp(), 1.0) and is_equal_approx(TouchPrefs.key_comp, 1.0))
	TouchPrefs.key_comp = 2.0
	ok("comp_the_old_static_is_the_process_seats", is_equal_approx(TouchPrefs.comp(), 2.0))
	TouchPrefs.key_comp = 1.0
	TouchPrefs._other_comp.clear()


func gamepad() -> void:
	var a := Gamepad.new()
	var b := Gamepad.new()
	ok("gamepad_templates_are_per_instance", a._ui_templates is Dictionary and a._ui_templates != b._ui_templates or (a._ui_templates.is_empty() and b._ui_templates.is_empty()))
	a._ui_templates["x"] = [1]
	ok("gamepad_templates_do_not_leak_between_instances", not b._ui_templates.has("x"))
	ok("gamepad_everyone_owns_the_keyboard_by_default", a.keyboard_owner and b.keyboard_owner)
	b.keyboard_owner = false
	ok("gamepad_a_non_owner_reads_no_key", b.keyboard_mask() == 0)
	b.keyboard_owner = true
	# a pad that appears is taken by the instances whose filter says so
	a.pad_filter = func(d: int) -> bool: return d == 7
	b.pad_filter = func(d: int) -> bool: return d == 8
	a._on_connection(7, true)
	b._on_connection(7, true)
	ok("gamepad_a_pad_goes_to_the_seat_that_takes_it", a.devices.has(7) and not b.devices.has(7))
	b._on_connection(8, true)
	a._on_connection(8, true)
	ok("gamepad_and_the_other_pad_to_the_other", b.devices.has(8) and not a.devices.has(8))
	var c := Gamepad.new()
	c._on_connection(9, true)
	ok("gamepad_no_filter_takes_every_pad_as_before", c.devices.has(9))
	a.free()
	b.free()
	c.free()


func window() -> void:
	var w := make_window(Vector2i(0, 0))
	w.size = Vector2i(777, 333)
	await process_frame
	ok("window_px_of_a_seats_own_window", UIScale.window_px(w) == Vector2(777, 333) or UIScale.fake.has("w"))
	var f := SafeFrame.new()
	w.add_child(f)
	await process_frame
	ok("window_safe_frame_follows_its_own_window", w.size_changed.get_connections().size() > 0)
	ok("window_safe_frame_does_not_listen_to_the_root", root.size_changed.get_connections().filter(func(c): return c.callable.get_object() == f).is_empty())
	w.queue_free()
	await process_frame


func shared_on_purpose() -> void:
	# stateless or test seams: one copy for the whole process, on purpose 
	SafeFrame.probe = [1, 2, 3, 4]
	Seats.current = 2
	ok("shared_safe_frame_probe_is_a_process_test_seam", SafeFrame.probe == [1, 2, 3, 4])
	Seats.current = 0
	SafeFrame.probe = []
	var probe_file := scratch.path_join("sync.bin")
	var wf := FileAccess.open(probe_file, FileAccess.WRITE)
	wf.store_8(1)
	wf.close()
	var sync_a := Portal.sync_file(probe_file)
	var handle = Portal._syncer
	Seats.current = 2
	var sync_b := Portal.sync_file(probe_file)
	Seats.current = 0
	ok("shared_syncer_is_one_stateless_handle", sync_a and sync_b and Portal._syncer == handle)
