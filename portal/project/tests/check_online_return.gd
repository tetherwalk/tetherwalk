# SPDX-License-Identifier: GPL-3.0-or-later

# Back with the same partner and no code (docs/protocol.md "Pair key and meet"), end to end on a REAL ROM: two apps in one Godot process (the
# shell of check_online_rooms.gd), real cores with the real Lua client, a real Node relay behind the proxy of portal/online-return.test.mjs.
# The test restarts the relay and switches the proxy (an older relay, a full room) when this check writes a command into --ctl.
# Args after "--": --rom=PATH --server=HOST:PORT --ctl=DIR. Prints "ONLINEO name=ok|FAIL detail" and "ONLINEO done failed=N".
extends "res://tests/check_online_rooms.gd"

const ReportBundle := preload("res://report_bundle.gd")

var commands := 0


# asks the node test to do `what` and waits until it has
func tell(what: String) -> bool:
	commands += 1
	var dir: String = args.ctl
	var f := FileAccess.open(dir.path_join("cmd-%d.tmp" % commands), FileAccess.WRITE)
	f.store_string(what)
	f.close()
	DirAccess.rename_absolute(dir.path_join("cmd-%d.tmp" % commands), dir.path_join("cmd-%d" % commands))
	return await wait_for(func(): return FileAccess.file_exists(dir.path_join("ack-%d" % commands)), 20000)


func room_of(m: Node) -> String:
	return str(m.status.get("room", ""))


func partner(m: Node) -> Dictionary:
	return m.friends.list[0] if m.friends.list.size() > 0 else {}


func quit_game(m: Node) -> void:
	m._as_seat()
	m.flow_ctl._quit_to_lobby()
	Seats.current = 0
	await run_for(500)


# the "Play again" button of the partner's row in the lobby, then Play on slot 1
func play_again(m: Node) -> bool:
	m._as_seat()
	m.play_ctl._fill_friends()
	Seats.current = 0
	await process_frame
	var again: Button = null
	for n in m.friends_box.find_children("*", "Button", true, false):
		if (n as Button).text == "Play again":
			again = n
	if again == null:
		return false
	press(m, again)
	return await play_slot_one(m)


# what is in the lobby's code box (the lobby's controls are gone while a game runs)
func typed(m: Node) -> String:
	return m.room_edit.text if is_instance_valid(m.room_edit) else ""


# true when no control of the whole window shows one of these texts
func unseen(secrets: Array) -> bool:
	for n in root.find_children("*", "Control", true, false):
		var shown := ""
		if n is Label or n is RichTextLabel or n is LineEdit or n is Button:
			shown = str(n.get("text"))
		shown += " " + (n as Control).tooltip_text
		for s: String in secrets:
			if s != "" and shown.contains(s):
				return false
	return true


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://oret-" + str(OS.get_process_id()))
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

	# ---- the first time: a code ----
	press(h, h.find_child("CreateRoom", true, false) as Button)
	ok("create_opens_the_slot_list", await play_slot_one(h))
	ok("host_in_a_new_room", await wait_for(func(): return in_room(h), 90000), st(h))
	var code := room_of(h)
	g._as_seat()
	g.room_edit.text = code
	g._room_edited()
	Seats.current = 0
	press(g, g.join_button)
	ok("join_opens_the_slot_list", await play_slot_one(g))
	ok("first_time_linked_by_code", await wait_for(func(): return both_in_room(h, g), 120000), "%s | %s" % [st(h), st(g)])
	var keyed := await wait_for(func(): return str(partner(h).get("secret", "")) != "" and partner(h).get("secret") == partner(g).get("secret") and partner(h).has("vk") and partner(g).has("vk"), 30000)
	ok("both_keep_the_same_key_and_their_seat", keyed, "%s %s" % [partner(h).keys(), partner(g).keys()])
	if not keyed:
		finish()
		return
	var secret: String = partner(h).secret
	var vks := [str(partner(h).vk), str(partner(g).vk)]
	ok("key_on_no_screen", unseen([secret] + vks))
	h._as_seat()
	h.friends.rename(0, "Ana")
	h.roms_ctl._save_cfg()
	Seats.current = 0

	# ---- days later: the relay has forgotten the room ----
	await quit_game(h)
	await quit_game(g)
	ok("relay_forgot_the_room", await tell("restart"))
	for m: Node in [h, g]:
		m.room_edit.text = ""
		m._room_edited()
	h.overlay_prefs.set_value("game_box", false) # the notice on the app's own panel, where it can be read back
	ok("host_play_again", await play_again(h))
	var alone := await wait_for(func(): return in_room(h), 90000)
	ok("host_waits_in_the_room", alone and h.status.get("partner", false) == false and room_of(h) != code, st(h))
	var waiting := "Waiting for Ana. You will be together when they press Play again."
	ok("waiting_text", await wait_for(func(): return is_instance_valid(h.notice) and h.notice.text.contains(waiting), 30000), str(h.notice.text) if is_instance_valid(h.notice) else "")
	ok("entry_follows_the_new_room", str(partner(h).get("room", "")) == room_of(h), str(partner(h).get("room")))
	ok("guest_play_again", await play_again(g))
	var back := await wait_for(func(): return both_in_room(h, g), 120000)
	ok("both_back_in_one_room", back and room_of(h) == room_of(g), "%s | %s" % [st(h), st(g)])
	ok("no_code_typed", typed(h) == "" and typed(g) == "")
	ok("same_partner_entry_on_both", h.friends.list.size() == 1 and g.friends.list.size() == 1 and partner(h).name == "Ana" and partner(h).room == room_of(h) and partner(g).room == room_of(g), "%s %s" % [h.friends.list.size(), g.friends.list.size()])
	if not back:
		finish()
		return
	await run_for(3000)
	ok("key_kept", partner(h).secret == secret and partner(g).secret == secret)

	# ---- an older relay: no meet, pairkey forwarded to the partner: the code ----
	ok("old_relay", await tell("old"))
	await quit_game(g)
	var kept := room_of(h)
	ok("old_guest_play_again", await play_again(g))
	ok("old_relay_falls_back_to_the_code", await wait_for(func(): return both_in_room(h, g) and room_of(g) == kept, 120000), "%s | %s" % [st(h), st(g)])
	await run_for(3000)
	ok("old_relay_changes_no_key", partner(h).secret == secret and partner(g).secret == secret)

	# ---- the room is full: asked a few times more (it may be this game's own old seat), then said once and not asked again ----
	ok("full_relay", await tell("full"))
	await quit_game(g)
	ok("full_guest_play_again", await play_again(g))
	ok("full_room_dialog", await wait_for(func(): return dialog(g, "D15") != null, 90000), st(g))
	ok("key_on_no_screen_after_all", unseen([secret] + vks))
	await run_for(15000)

	# ---- reports ----
	var report: ReportBundle = ReportBundle.new()
	var mine := "[friends]\nlist=[{\n\"room\": \"AB12\",\n\"secret\": \"%s\",\n\"server\": \"tls://x:443\",\n\"vk\": \"%s\"\n}]\n" % [secret, vks[0]]
	var sent := ReportBundle.without_secrets(mine.to_utf8_buffer())
	ok("key_in_no_report", not sent.get_string_from_utf8().contains(secret) and not sent.get_string_from_utf8().contains(vks[0]))
	report.config_path = scratch.path_join("portal.cfg")
	var w := FileAccess.open(report.config_path, FileAccess.WRITE)
	w.store_string(mine)
	w.close()
	ok("restore_keeps_the_device_s_key", report.has_method("_keeping_secrets") and report.call("_keeping_secrets", sent).get_string_from_utf8().contains(secret))
	DirAccess.remove_absolute(report.config_path)
	finish()
