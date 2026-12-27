# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "review_app2" (run by `node portal/check.mjs ui`): Android's back with the app's pad keyboard open, an invitation
# link that arrives while the join screen is under another page or card, a copied invitation that fills it in by itself, and the host's address on the waiting card with codes hidden.
extends "res://tests/ui/ui_base.gd"

const PadKeyboard := preload("res://pad_keyboard.gd")
const InviteLink := preload("res://invite_link.gd")
const HOST := "192.0.2.77"


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	await back_closes_the_keyboard()
	await link_shows_the_fields()
	await copied_invitation_fills_the_fields()
	await hidden_codes_on_the_waiting_card()
	finish_run()


func join_screen() -> Node:
	var s := LocalGame.new()
	s.join_only = true
	s.net_file = "user://check_review_app2_net.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(s.net_file))
	s.find_port = 0
	s.setup(func(): return "", func(_i): pass, "")
	root.add_child(s)
	await process_frame
	await process_frame
	return s


func back_closes_the_keyboard() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main._open_local()
	await process_frame
	var page: Node = main.find_children("*", "", true, false).filter(func(n): return n is LocalGame)[0]
	var field: LineEdit = page.server_edit
	for e in page.find_children("*", "LineEdit", true, false):
		if e.is_visible_in_tree() and e.editable:
			field = e
			break
	ok("there_is_a_field_to_write", field != null and field.is_visible_in_tree())
	PadKeyboard.open(field)
	await process_frame
	root.propagate_notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST) # Android's back button or gesture
	await process_frame
	await process_frame
	ok("back_closes_the_keyboard", get_first_node_in_group(PadKeyboard.GROUP) == null)
	ok("back_leaves_the_page_under_it", is_instance_valid(page) and page.is_inside_tree() and page.is_visible_in_tree())
	main.free()


func link_shows_the_fields() -> void:
	var link := InviteLink.make_far("100.101.102.103:8765", "ZQ7K", "")
	ok("there_is_a_link", link != "")
	var s := await join_screen()
	s._open_two_homes()
	await process_frame
	ok("link_is_taken", s._take_far_link(link))
	await process_frame
	ok("link_closes_the_guide", s.two_homes == null and s.visible and s.far_edit.is_visible_in_tree(), str(s.two_homes))
	s.queue_free()
	await process_frame
	s = await join_screen()
	s.room_edit.text = "AB12"
	s._search_code("AB12")
	await process_frame
	ok("a_card_hides_the_fields", not s.far_edit.is_visible_in_tree())
	s._take_far_link(link)
	await process_frame
	ok("link_leaves_the_card", s.far_edit.is_visible_in_tree() and s.room_edit.text == "ZQ7K" and not s.searching and not s.waiting,
		"searching=%s waiting=%s" % [s.searching, s.waiting])
	s.queue_free()
	await process_frame


func copied_invitation_fills_the_fields() -> void:
	var link := InviteLink.make_far("100.101.102.103:8765", "ZQ7K", "")
	var copied := ["Come and play! " + link + "."]
	var s := await join_screen()
	s.clipboard = func() -> String: return copied[0]
	s.notification(NOTIFICATION_APPLICATION_FOCUS_IN)
	ok("copied_invitation_is_filled_in", s.room_edit.text == "ZQ7K" and s.far_edit.text == "100.101.102.103:8765" and s.far_edit.is_visible_in_tree(), s.room_edit.text)
	ok("copied_invitation_waits_for_join", not s.searching and not s.waiting and s.join_status.text.contains("Press Join"), s.join_status.text)
	s.room_edit.text = ""
	s.notification(NOTIFICATION_APPLICATION_FOCUS_IN)
	ok("emptied_field_stays_empty", s.room_edit.text == "", s.room_edit.text)
	copied[0] = "AB12"
	s.notification(NOTIFICATION_APPLICATION_FOCUS_IN)
	ok("copied_code_is_filled_in", s.room_edit.text == "AB12" and not s.searching, s.room_edit.text)
	s.room_edit.text = ""
	for word in ["hola", "ABC", "a word AB12", "https://example.com/join#v=1&r=ZQ7K"]:
		copied[0] = word
		s.notification(NOTIFICATION_APPLICATION_FOCUS_IN)
		ok("other_text_is_left_alone: " + word, s.room_edit.text == "", s.room_edit.text)
	copied[0] = link
	UiPrefs.set_value("clipboard_code", false)
	s.notification(NOTIFICATION_APPLICATION_FOCUS_IN)
	ok("setting_off_reads_nothing", s.room_edit.text == "", s.room_edit.text)
	UiPrefs.set_value("clipboard_code", true)
	s._open_two_homes()
	await process_frame
	s.notification(NOTIFICATION_APPLICATION_FOCUS_IN)
	await process_frame
	ok("copied_while_reading_the_guide", s.two_homes == null and s.room_edit.text == "ZQ7K" and s.far_edit.is_visible_in_tree(), s.room_edit.text)
	s.queue_free()
	await process_frame


func hidden_codes_on_the_waiting_card() -> void:
	UiPrefs.set_value("hide_codes", true)
	var s := await join_screen()
	s._join(HOST + ":8765", "ZQ7K")
	s.set_process(false)
	s._on_look({"state": "unreachable", "why": "Looking for the host at %s:8765. Check the network." % HOST})
	ok("waiting_note_masks_the_host", not s.wait_note.text.contains(HOST) and s.wait_note.text.contains("•"), s.wait_note.text)
	s.cover.toggle()
	ok("show_uncovers_it", s.wait_note.text.contains(HOST), s.wait_note.text)
	s.queue_free()
	UiPrefs.set_value("hide_codes", false)
	await process_frame
