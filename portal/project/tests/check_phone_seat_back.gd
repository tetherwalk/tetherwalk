# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/check_phone_seat.gd"
# The hidden phone seat can be reached from player 1's page after its QR was closed, "Turn off" ends it, and a paired phone is left
# alone. Same fake phone and rows as check_phone_seat.gd ("PS name=ok|FAIL detail", "PS done failed=N"); no ROM.


func run(_a: Dictionary) -> void:
	var scratch := ProjectSettings.globalize_path("user://psb-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	PhoneSeat.lan_ip = "127.0.0.1"
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame

	# the QR closed before scanning: player 1's page brings that seat back instead of making a third one
	ok("add_starts", PhoneSeat.add_player(first) == "")
	var shell: Control = TwoPlayers.active
	var two: Node = shell.mains[1]
	two.phone_seat.stage_auto = false
	await _close_qr()
	var page := _page(1)
	ok("page_1_keeps_add_a_phone_player_in_the_shared_window", page.find_child("PhoneAdd", true, false) != null)
	var rm: Button = page.find_child("PhoneQuitOther", true, false)
	ok("waiting_seat_has_remove_on_page_1_for_a_pad", rm != null and rm.focus_mode == Control.FOCUS_ALL)
	await _press(page, "PhoneAdd")
	ok("add_again_makes_no_third_seat", shell.mains.size() == 2, str(shell.mains.size()))
	ok("add_again_shows_the_waiting_qr", _find_named(root, "phone_qr") != null)
	await _close_qr()
	await _press(_page(1), "PhoneQuitOther")
	ok("remove_from_page_1_ends_the_seat", two.phone_seat.state() == "off" and shell.mode == "split", two.phone_seat.state())
	await _drop_extra(shell)

	# a lost phone, then "Turn off" on that seat's page
	PhoneSeat.add_player(first)
	two = shell.mains[1]
	two.phone_seat.stage_auto = false
	await _close_qr()
	var ctl: Node = PhoneControl.instance
	await phone_join(ctl.server(2).port, ctl.server(2).token)
	ok("paired_seat_2_is_not_offered_again", _page(1).find_child("PhoneQuitOther", true, false) == null)
	client.disconnect_from_host()
	await settle(500, -1, false)
	ok("lost", two.phone_seat.state() == "lost", two.phone_seat.state())
	await _turn_off(2)
	ok("turn_off_leaves_no_lost_state", two.phone_seat.state() == "off", two.phone_seat.state())
	ok("turn_off_leaves_no_phone_layout", shell.mode == "split" and shell.views[1].visible, shell.mode)
	await _drop_extra(shell)

	# two phones: seat 2 paired, seat 3 waiting
	got.clear()
	PhoneSeat.add_player(first)
	two = shell.mains[1]
	two.phone_seat.stage_auto = false
	await _close_qr()
	await phone_join(ctl.server(2).port, ctl.server(2).token)
	PhoneSeat.add_player(first)
	ok("paired_phone_gets_a_third_seat_beside_it", shell.mains.size() == 3 and ctl.server(2).connected(), str(shell.mains.size()))
	var three: Node = shell.mains[2]
	three.phone_seat.stage_auto = false
	await _close_qr()
	await _turn_off(3)
	ok("turn_off_takes_the_extra_seat_away", shell.mains.size() == 2, str(shell.mains.size()))
	ok("turn_off_keeps_the_other_phone_off_the_pc", ctl.server(2).connected() and shell.mode == "phone" and not shell.views[1].visible, shell.mode)
	await _drop_extra(shell)

	PhoneSeat.add_player(first)
	three = shell.mains[2]
	three.phone_seat.stage_auto = false
	await _close_qr()
	three.phone_seat.quit_player()
	await process_frame
	ok("quit_keeps_the_other_phone_off_the_pc", ctl.server(2).connected() and shell.mode == "phone" and not shell.views[1].visible, shell.mode)

	print("PS done failed=%d" % failed)
	var code := 1 if failed > 0 else 0
	shell.quit_both()
	quit(code)


# The page of a seat's settings, as its player sees it
func _page(seat: int) -> VBoxContainer:
	var old := root.get_node_or_null("page")
	if old != null:
		old.free()
	var box := VBoxContainer.new()
	box.name = "page"
	root.add_child(box)
	PhoneRow.build(box, seat, func(): pass)
	return box


func _press(page: Node, nm: String) -> void:
	var b: Button = page.find_child(nm, true, false)
	if b != null:
		b.pressed.emit()
	await process_frame


func _turn_off(seat: int) -> void:
	for b in _page(seat).find_children("*", "Button", true, false):
		if b.text == "Turn off":
			b.pressed.emit()
			await process_frame
			return
	ok("turn_off_button_on_seat_%d" % seat, false)


func _close_qr() -> void:
	await process_frame
	var q := _find_named(root, "phone_qr")
	while q != null:
		q.free()
		q = _find_named(root, "phone_qr")


# A third seat a failed row left behind goes, so each block starts from two
func _drop_extra(shell: Control) -> void:
	if shell.mains.size() > 2 and not PhoneControl.instance.is_on(3):
		shell.remove_last_seat()
	await process_frame
