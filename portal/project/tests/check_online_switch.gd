# SPDX-License-Identifier: GPL-3.0-or-later

# The online rooms switched on by the player (Settings > Network), and what the app says when the server is not there: no address written, a server
# that is off, a full one, one that restarts in the middle of a game. On a REAL ROM: two apps in one Godot process (the shell of
# check_online_rooms.gd), real cores with the real Lua client, a real Node relay that portal/online-switch.test.mjs starts and stops when this check
# writes a command into --ctl. Args after "--": --rom=PATH --server=HOST:PORT --ctl=DIR.
# Prints "ONLINEO name=ok|FAIL detail" and "ONLINEO done failed=N".
extends "res://tests/check_online_return.gd"

const UiPrefs := preload("res://ui_prefs.gd")
const SettingsScreen := preload("res://settings_screen.gd")


# the player's way: the switch of Settings > Network, then Back
func switch_rooms(m: Node, on: bool) -> void:
	m._as_seat()
	m._open_settings(SettingsScreen.PAGE_NETWORK)
	UiPrefs.set_value("online_rooms", on)
	for n in m.get_children():
		if n is SettingsScreen:
			n.closed.emit()
	Seats.current = 0
	await run_for(200)


func entry(m: Node) -> Button:
	return m.find_child("CreateRoom", true, false) as Button


func create(m: Node) -> bool:
	press(m, entry(m))
	return await play_slot_one(m)


# the page of the settings screen that is open; "" for none
func settings_page(m: Node) -> String:
	for n in m.get_children():
		if n is SettingsScreen:
			return n.current_page()
	return ""


func close_dialogs() -> void:
	ChoiceDialog.reset()
	await run_for(300)


# the button of an open notice, by its text
func answer(m: Node, id: String, text: String) -> bool:
	var d := dialog(m, id)
	if d == null:
		return false
	for n in d.find_children("*", "Button", true, false):
		if (n as Button).text == text:
			press(m, n)
			return true
	return false


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://oswitch-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	var stored := ConfigFile.new() # what an earlier run of the app left: the rooms switched on
	stored.set_value("portal", "online_rooms", true)
	stored.save("user://portal.cfg") # its own folder: online-switch.test.mjs gives this run an empty one
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	ok("off_by_default", UiPrefs.rows(["online_rooms"]).size() == 1 and UiPrefs.rows(["online_rooms"])[0].default == false and BetaScope.ONLINE_ROOMS_OFFERED == false)
	ok("the_choice_is_kept", first.online_rooms == true, str(first.config_path))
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
		m.overlay_prefs.set_value("game_box", false)
		m._refresh_play()
		Seats.current = 0

	# ---- the switch ----
	await switch_rooms(h, false)
	ok("switched_off_hides_the_entry", h.online_rooms == false and not entry(h).is_visible_in_tree())
	await switch_rooms(h, true)
	await switch_rooms(g, true)
	ok("switched_on_shows_the_entry", h.online_rooms and g.online_rooms and entry(h).is_visible_in_tree() and entry(g).is_visible_in_tree())
	if failed > 0:
		h.online_rooms = true
		g.online_rooms = true
		for m: Node in [h, g]:
			m._as_seat()
			m._refresh_play()
			Seats.current = 0

	# ---- no server written ----
	ok("create_without_a_server", await create(h))
	ok("no_server_is_said", await wait_for(func(): return dialog(h, "D13") != null, 60000), st(h))
	ok("no_server_says_where_to_write_it", text_of(dialog(h, "D13")).contains("Settings > Network"), text_of(dialog(h, "D13")))
	ok("change_the_address_pressed", answer(h, "D13", "Change the address"))
	await run_for(500)
	ok("it_opens_the_network_page", settings_page(h) == SettingsScreen.PAGE_NETWORK, settings_page(h))
	for n in h.get_children():
		if n is SettingsScreen:
			n.closed.emit()
	await close_dialogs()

	# ---- a server that is off, then on: Try again ----
	for m: Node in [h, g]:
		m._as_seat()
		Settings.set_server(m.cfg, args.server)
		Seats.current = 0
	ok("create_with_the_server_off", await create(h))
	ok("server_off_is_said", await wait_for(func(): return dialog(h, "D13") != null, 60000), st(h))
	var said := text_of(dialog(h, "D13"))
	ok("server_off_blames_the_server", said.contains("Could not reach the server") and not said.contains("other device"), said)
	ok("server_starts", await tell("up"))
	ok("try_again_pressed", answer(h, "D13", "Try again"))
	ok("try_again_makes_the_room", await wait_for(func(): return in_room(h), 60000), st(h))
	await close_dialogs()
	var code := room_of(h)

	# ---- the server is full (one room, taken) ----
	ok("create_on_a_full_server", await create(g))
	ok("full_server_is_said", await wait_for(func(): return dialog(g, "D16") != null, 60000), "%s | %s" % [st(g), ChoiceDialog.pending().map(func(d): return str(d.name))])
	ok("full_server_keeps_the_other_room", in_room(h) and room_of(h) == code, st(h))
	await close_dialogs()
	await quit_game(g)

	# ---- the code, and a server that restarts in the middle of the game ----
	g._as_seat()
	g.room_edit.text = code
	g._room_edited()
	Seats.current = 0
	press(g, g.join_button)
	ok("join_by_the_code", await play_slot_one(g))
	ok("together", await wait_for(func(): return both_in_room(h, g), 120000), "%s | %s" % [st(h), st(g)])
	ok("both_keep_the_same_key", await wait_for(func(): return str(partner(h).get("secret", "")) != "" and partner(h).get("secret") == partner(g).get("secret"), 30000))
	ok("server_stops", await tell("down"))
	ok("lost_server_is_said", await wait_for(func(): return dialog(h, "D17") != null, 60000), "%s | %s" % [st(h), ChoiceDialog.pending().map(func(d): return str(d.name))])
	said = text_of(dialog(h, "D17"))
	ok("lost_server_names_the_server", said.contains("Lost the connection to the server"), said)
	ok("games_go_on_without_it", await frames_on(h, g))
	await run_for(6000)
	ok("server_starts_again", await tell("up"))
	var t0 := Time.get_ticks_msec()
	var back := await wait_for(func(): return both_in_room(h, g) and room_of(h) == room_of(g), 90000)
	ok("both_come_back_by_themselves", back, "%s | %s | %s" % [st(h), st(g), ChoiceDialog.pending().map(func(d): return str(d.name))])
	print("ONLINEP back_after_restart_ms=%d" % (Time.get_ticks_msec() - t0))
	await close_dialogs()

	# ---- Continue on the game's own card goes back to the room, not to a Local game ----
	await quit_game(g)
	g._as_seat()
	g.games_ctl._continue_game({"sha1": sha, "slot": 1, "kind": SlotStore.KIND_TOGETHER, "partner_index": 0})
	Seats.current = 0
	ok("continue_goes_back_to_the_room", await wait_for(func(): return both_in_room(h, g), 90000), "%s | %s" % [st(h), st(g)])
	finish()
