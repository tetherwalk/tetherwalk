# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const PhoneSeat := preload("res://phone_seat.gd")
const PhoneRow := preload("res://phone_row.gd")
const PhoneControl := preload("res://phone_control.gd")
const UITheme := preload("res://ui_theme.gd")
const UiPrefs := preload("res://ui_prefs.gd")

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("P3 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _init() -> void:
	BetaScope.active = false
	run()


func settle(n := 6) -> void:
	for i in n:
		await process_frame


# Visible Buttons and Labels with text under `n`: [control, rect]
func texts(n: Node, out: Array) -> Array:
	for c in n.get_children():
		if c is Control and not (c as Control).is_visible_in_tree():
			continue
		if (c is Button or c is Label) and str(c.get("text")).strip_edges() != "":
			out.append([c, (c as Control).get_global_rect()])
		texts(c, out)
	return out


func geometry(box: Control, w: int, h: int) -> String:
	var items := texts(box, [])
	if items.is_empty():
		return "nothing drawn"
	var bounds := Rect2(0, 0, w, h)
	for it in items:
		var r: Rect2 = it[1]
		if not bounds.encloses(r.grow(-0.5)):
			return "outside %s %s" % [it[0].name, r]
		if r.size.x < 2.0 or r.size.y < 2.0:
			return "collapsed %s %s" % [it[0].name, r]
	for i in items.size():
		for j in range(i + 1, items.size()):
			var a: Rect2 = items[i][1]
			var b: Rect2 = items[j][1]
			var x := a.intersection(b)
			if x.size.x > 2.0 and x.size.y > 2.0 and not (items[i][0].is_ancestor_of(items[j][0]) or items[j][0].is_ancestor_of(items[i][0])):
				return "overlap %s %s with %s %s" % [items[i][0].name, a, items[j][0].name, b]
	return ""


func settings_row(w: int, h: int, theme_id: String, tag: String) -> void:
	UiPrefs.choose_theme(theme_id)
	ok("theme_%s_chosen_%s" % [theme_id, tag], UiPrefs.theme() == theme_id, UiPrefs.theme())
	var stage := Control.new()
	stage.theme = UITheme.build()
	stage.position = Vector2.ZERO
	stage.size = Vector2(w, h)
	root.add_child(stage)
	var box := VBoxContainer.new()
	box.position = Vector2.ZERO
	box.size = Vector2(w, 0)
	stage.add_child(box)
	PhoneRow.build_third(box, func(): pass)
	await settle()
	var card: Control = box.find_child("opt_third_player", true, false)
	ok("third_row_exists_%s_%s" % [theme_id, tag], card != null)
	if card == null:
		return
	var btn: Button = card.find_child("ThirdAdd", true, false)
	ok("third_row_button_full_width_%s_%s" % [theme_id, tag], btn != null and btn.size.x >= w - 2 and btn.size.y >= 32, str(btn.size if btn else null))
	ok("third_row_has_info_no_inline_text_%s_%s" % [theme_id, tag], card.find_child("info_third_player", true, false) != null and card.find_children("*", "Label", true, false).size() <= 2)
	ok("third_row_geometry_%s_%s" % [theme_id, tag], geometry(box, w, h) == "", geometry(box, w, h))
	ok("third_row_is_pad_focusable_%s_%s" % [theme_id, tag], btn.disabled or btn.focus_mode == Control.FOCUS_ALL, str(btn.focus_mode))
	stage.queue_free()
	await settle(2)


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://p3-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	PhoneSeat.lan_ip = "127.0.0.1"
	UiPrefs.cfg = ConfigFile.new()
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame

	# no shell yet: the row is there, disabled, with its reason
	var box0 := VBoxContainer.new()
	root.add_child(box0)
	PhoneRow.build_third(box0, func(): pass)
	var b0: Button = box0.find_child("ThirdAdd", true, false)
	ok("row_without_shell_is_disabled_with_reason", b0 != null and b0.disabled and box0.find_child("reason_third_player", true, false) != null)
	root.remove_child(box0)
	box0.free()

	# state 1: seat 2 free
	var why := PhoneSeat.add_player(first)
	var shell: Control = TwoPlayers.active
	ok("seat2_free_phone_starts", why == "" and shell != null and shell.mains.size() == 2, why)
	ok("seat2_free_phone_is_on_seat_2", shell != null and shell.is_phone_seat(1) and shell.mode == "phone")
	ok("free_phone_seat_none_left_but_third", shell.free_phone_seat() == 2, str(shell.free_phone_seat()))
	# quit it again: back to the two-seat window
	shell.mains[1].phone_seat.quit_player()
	await settle()
	ok("seat2_phone_quit_is_off", not shell.is_phone_seat(1) and shell.mains.size() == 2 and shell.mode != "phone", shell.mode)

	# one controller: it is player 1's and the keyboard goes to player 2 by default. Nobody sits there, so the phone still gets seat 2
	shell.pads.clear()
	shell.router.pad_seat.clear()
	shell.set_keyboard_seat(0)
	shell.add_pad(9100, "Pad", "00000000000000000000000000009100")
	shell.auto_assign()
	ok("one_pad_seat_2_is_still_free", shell.router.keyboard_seat == 1 and shell.free_phone_seat() == 1, "%d %d" % [shell.router.keyboard_seat, shell.free_phone_seat()])
	why = PhoneSeat.add_player(first)
	await settle()
	ok("one_pad_phone_is_on_seat_2", why == "" and shell.mains.size() == 2 and shell.is_phone_seat(1), "%s n=%d" % [why, shell.mains.size()])
	shell.auto_assign()
	ok("one_pad_keyboard_is_player_1s_beside_a_phone", shell.router.keyboard_seat == 0, str(shell.router.keyboard_seat))
	if shell.is_phone_seat(1):
		shell.mains[1].phone_seat.quit_player()
	await settle()
	ok("one_pad_keyboard_returns_to_player_2", shell.router.keyboard_seat == 1 and shell.mains.size() == 2, str(shell.router.keyboard_seat))
	shell.drop_pad(9100)
	shell.set_keyboard_seat(0)
	shell.set_keyboard_seat(1)
	ok("a_chosen_keyboard_takes_seat_2", shell.free_phone_seat() == 2, str(shell.free_phone_seat()))
	shell.set_keyboard_seat(0)

	shell.show_one_view()
	why = PhoneSeat.add_player(first)
	ok("n2_3_one_view_phone_starts", why == "" and shell.mode == "phone" and shell.base_mode == "one_view", "%s %s %s" % [why, shell.mode, shell.base_mode])
	shell.mains[1].phone_seat.quit_player()
	await settle()
	ok("n2_3_quit_phone_returns_to_one_view", shell.mode == "one_view", shell.mode)
	shell.show_split()

	# state 2: seat 2 holds a pad player, the phone goes to seat 3
	shell.router.pad_seat[9001] = 1
	ok("seat_is_pad_reads_the_router", shell.seat_is_pad(1) and not shell.seat_is_pad(0), "")
	ok("free_phone_seat_is_the_new_third", shell.free_phone_seat() == 2, str(shell.free_phone_seat()))
	why = PhoneSeat.add_player(first)
	await settle()
	ok("seat2_pad_phone_starts_on_seat_3", why == "" and shell.mains.size() == 3 and shell.is_phone_seat(2), "%s n=%d" % [why, shell.mains.size()])
	ok("seat2_pad_seat_2_untouched", shell.router.pad_seat.get(9001, -1) == 1 and not shell.is_phone_seat(1))
	ok("seat3_phone_has_a_lock_and_number_3", shell.mains.size() == 3 and shell.mains[2].phone_seat.seat_no() == 3, "")
	ok("seat3_made_for_the_phone", shell.mains.size() == 3 and shell.mains[2].phone_seat.made_seat)
	ok("three_views_laid_out_in_the_window", shell.rects.size() == 3 and shell.views.size() == 3, str(shell.rects.size()))
	var win := Rect2(Vector2.ZERO, shell.view_px())
	var inside := true
	for r in shell.rects:
		inside = inside and (not (r as Rect2).has_area() or win.encloses((r as Rect2).grow(-0.5))) # an empty tile cannot shrink
	ok("rects_inside_the_window", inside, str(shell.rects))

	var phone_size := Vector2i(480, 320)
	ok("n2_5_phone_seat_takes_no_tile", shell.rects[2].size == Vector2.ZERO and shell.rects[0].size.x > 0 and shell.rects[1].size.x > 0, str(shell.rects))
	ok("n2_5_pad_seats_share_the_screen", absf(shell.rects[0].size.x * shell.rects[0].size.y - shell.rects[1].size.x * shell.rects[1].size.y) < 1.0, str(shell.rects))
	ok("n2_5_phone_view_is_480x320_after_relayout", shell.inputs[2].size == phone_size and shell.ports[2].size == phone_size, str(shell.inputs[2].size))
	shell.relayout()
	ok("n2_5_phone_view_stays_480x320_on_relayout", shell.inputs[2].size == phone_size, str(shell.inputs[2].size))
	var rs: Array = [shell.rects[0], shell.rects[1], Rect2(Vector2.ZERO, shell.view_px())]
	shell.apply(rs)
	ok("n2_4_tile_sizes_the_view", shell.inputs[2].size != phone_size, str(shell.inputs[2].size))
	shell.relayout()
	ok("n2_4_phone_view_back_to_480x320", shell.inputs[2].size == phone_size and shell.ports[2].size == phone_size, str(shell.inputs[2].size))

	# the Settings row with three seats: disabled, "Three players are already in."
	var box3 := VBoxContainer.new()
	root.add_child(box3)
	PhoneRow.build_third(box3, func(): pass)
	var b3: Button = box3.find_child("ThirdAdd", true, false)
	ok("row_with_three_seats_disabled", b3 != null and b3.disabled and box3.find_child("reason_third_player", true, false) != null)
	root.remove_child(box3)
	box3.free()

	# seat 3's phone has not scanned yet: asking again brings its QR back, no notice and no other seat
	why = PhoneSeat.add_player(first)
	ok("waiting_seat3_is_shown_again", why == "" and shell.mains.size() == 3, why)
	await settle(2)
	var qr := root.find_child("phone_qr", true, false)
	while qr != null:
		qr.free()
		qr = root.find_child("phone_qr", true, false)

	# state 3: every seat taken (seat 2 pad, seat 3 a pad too, its phone server off): a notice, nothing changes
	PhoneControl.instance.close(3)
	shell.router.pad_seat[9002] = 2
	ok("all_taken_free_phone_seat_is_none", shell.free_phone_seat() == -1, str(shell.free_phone_seat()))
	why = PhoneSeat.add_player(first)
	ok("all_taken_gives_full", why == "full", why)
	ok("all_taken_still_three_seats", shell.mains.size() == 3)
	ok("all_taken_notice_text", PhoneSeat.note_text("full") != "" and PhoneSeat.note_text("full") != PhoneSeat.note_text("failed"), PhoneSeat.note_text("full"))
	PhoneRow.notice(why)
	await settle(2)
	var dlg := first.find_child("phone_notice", true, false)
	if dlg == null:
		dlg = root.find_child("phone_notice", true, false)
	ok("all_taken_notice_is_shown", dlg != null)
	if dlg != null:
		dlg.queue_free()
	await settle(2)

	# state 4: the phone quits seat 3: the seat goes, two seats again
	var lock_dir := Seats.base
	shell.mains[2].phone_seat.quit_player()
	await settle(4)
	ok("quit_seat3_back_to_two_seats", shell.mains.size() == 2 and shell.views.size() == 2 and shell.rects.size() == 2 and shell.ports.size() == 2, str(shell.mains.size()))
	ok("quit_seat3_layout_split_again", shell.mode == "split", shell.mode)
	var win2 := Rect2(Vector2.ZERO, shell.view_px())
	var inside2 := true
	for r in shell.rects:
		inside2 = inside2 and win2.encloses((r as Rect2).grow(-0.5))
	ok("quit_seat3_rects_inside", inside2 and shell.rects.size() == 2, str(shell.rects))
	ok("quit_seat3_pad_of_seat_2_kept", shell.router.pad_seat.get(9001, -1) == 1)
	ok("quit_seat3_seat_is_free_again", shell.free_phone_seat() == 2, str(shell.free_phone_seat()))
	ok("quit_seat3_no_phone_left", not shell.is_phone_seat(1) and PhoneControl.instance.is_on(3) == false)
	# and a new phone can take it again (the lock was released)
	why = PhoneSeat.add_player(first)
	await settle()
	ok("seat3_can_be_made_again", why == "" and shell.mains.size() == 3 and shell.is_phone_seat(2), why)
	shell.mains[2].phone_seat.quit_player()
	await settle(4)
	ok("seat3_made_again_then_gone", shell.mains.size() == 2, str(shell.mains.size()))

	# the Settings row in the four fixture states
	for theme_id in ["dark", "light"]:
		await settings_row(360, 800, theme_id, "360x800")
		await settings_row(1920, 1080, theme_id, "1920x1080")
	UiPrefs.choose_theme("system")

	print("P3 done failed=%d" % failed)
	quit(failed)
