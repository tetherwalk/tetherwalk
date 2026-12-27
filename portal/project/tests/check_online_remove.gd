# SPDX-License-Identifier: GPL-3.0-or-later

# "Remove player" in an ONLINE room (docs/protocol.md "Removing a player"), end to end on a REAL ROM: the two apps of
# check_online_return.gd with real cores, the real Lua client and a real Node relay. The host removes the guest from the Room page; the
# old code, "Play again" and the old pair key and seat secret bring nobody back; the host reopens its own room after closing the game;
# the new code lets someone in.
# Args after "--": --rom=PATH --server=HOST:PORT --ctl=DIR. Prints "ONLINEO name=ok|FAIL detail" and "ONLINEO done failed=N".
extends "res://tests/check_online_return.gd"


func join_with(m: Node, code: String) -> void:
	m._as_seat()
	m.room_edit.text = code
	m._room_edited()
	Seats.current = 0
	press(m, m.join_button)
	await play_slot_one(m)


func room_page(m: Node) -> void:
	m._as_seat()
	m.menu_page = "room"
	m._fill_menu()
	Seats.current = 0
	await process_frame


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://orem-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	var imported: Dictionary = first.library.import_file(args.get("rom", ""))
	ok("rom_imported", imported.has("sha1"), str(imported))
	if not imported.has("sha1"):
		finish()
		return
	sha = imported.sha1
	first.selected_rom = sha
	ok("shell_enters", TwoPlayers.enter(first) == "")
	shell = TwoPlayers.active
	await process_frame
	var h: Node = shell.mains[0]
	var g: Node = shell.mains[1]
	for m: Node in [h, g]:
		m._as_seat()
		m.selected_rom = sha
		Settings.set_server(m.cfg, args.server)
		m.online_rooms = true
		m._refresh_play()
		Seats.current = 0

	press(h, h.find_child("CreateRoom", true, false) as Button)
	await play_slot_one(h)
	ok("host_in_a_new_room", await wait_for(func(): return in_room(h), 90000), st(h))
	var code := room_of(h)
	await join_with(g, code)
	ok("linked_by_code", await wait_for(func(): return both_in_room(h, g), 120000), "%s | %s" % [st(h), st(g)])
	var keyed := await wait_for(func(): return str(partner(h).get("secret", "")) != "" and partner(h).get("secret") == partner(g).get("secret") and partner(h).has("vk") and partner(g).has("vk"), 30000)
	ok("both_keep_the_key_and_their_seat", keyed)
	if not keyed:
		finish()
		return
	var old: Dictionary = partner(g).duplicate()

	# ---- the host removes the guest, from the Room page ----
	await room_page(h)
	var remove: Button = h.menu_box.get_node_or_null("Remove1")
	ok("host_has_the_button", remove != null)
	await room_page(g)
	ok("guest_has_none", g.menu_box.get_node_or_null("Remove1") == null)
	if remove == null:
		finish()
		return
	await room_page(h)
	press(h, h.menu_box.get_node("Remove1") as Button)
	await process_frame
	var confirm := root.find_child("remove_player", true, false) as Button
	ok("asks_first", confirm != null)
	if confirm == null:
		finish()
		return
	press(h, confirm)
	ok("guest_is_told", await wait_for(func(): return dialog(g, "removed_dialog") != null, 30000), st(g))
	ok("host_is_alone_in_its_room", await wait_for(func(): return h.status.get("partner", false) == false and h.status.get("in_room", false), 30000), st(h))
	ok("host_has_a_new_code", await wait_for(func(): return str(partner(h).get("door", "")) != "", 30000))
	var door := str(partner(h).get("door", ""))
	var page := await shown_code(h)
	ok("room_page_shows_the_new_code", door != code and page == door, "%s, shown %s" % [code, page])
	ok("stream_view_and_invite_use_it", h.obs_ctl.code_of.call(room_of(h)) == door, str(h.obs_ctl.code_of.call(room_of(h))))
	ok("host_drops_the_pair_key", not partner(h).has("secret") and partner(h).has("vk"), str(partner(h).keys()))
	ok("guest_drops_key_and_seat", not partner(g).has("secret") and not partner(g).has("vk"), str(partner(g).keys()))
	await run_for(8000)
	ok("guest_does_not_return_by_itself", not g.status.get("in_room", false) and not h.status.get("partner", false), "%s | %s" % [st(h), st(g)])
	ChoiceDialog.reset()

	# ---- the removed player tries: Play again, then an app that still holds the old key and seat secret ----
	await quit_game(g)
	await play_again(g)
	await run_for(8000)
	ok("play_again_stays_out", not g.status.get("in_room", false) and not h.status.get("partner", false), "%s | %s" % [st(h), st(g)])
	ChoiceDialog.reset()
	await quit_game(g)
	g.friends.list[0]["secret"] = old.secret
	g.friends.list[0]["vk"] = old.vk
	g.friends.list[0]["seat"] = old.seat
	await play_again(g)
	await run_for(8000)
	ok("old_key_and_seat_do_not_reach_the_host", not h.status.get("partner", false) and room_of(g) != room_of(h), "%s | %s" % [st(h), st(g)])
	ChoiceDialog.reset()
	await quit_game(g)

	# ---- the host closes the game and comes back to its own room ----
	await quit_game(h)
	ok("host_play_again", await play_again(h))
	ok("host_is_back_in_its_room", await wait_for(func(): return in_room(h) and h.status.get("host", false), 90000) and room_of(h) == code, "%s, was %s" % [st(h), code])
	ok("still_shows_the_new_code", await shown_code(h) == door)

	# ---- the new code lets someone in, and that pair gets a new key ----
	g.friends.list.clear()
	await join_with(g, door)
	ok("new_code_lets_one_in", await wait_for(func(): return both_in_room(h, g) and room_of(g) == code, 120000), "%s | %s" % [st(h), st(g)])
	ok("a_new_key_for_the_new_pair", await wait_for(func(): return str(partner(h).get("secret", "")) != "" and partner(h).get("secret") == partner(g).get("secret"), 90000) and str(partner(h).get("secret", "")) != str(old.secret))
	finish()
