# SPDX-License-Identifier: GPL-3.0-or-later

# Invitation link, "Play again" and nicknames of an online room, with TWO COPIES of the app: each run of this check is ONE app (one Godot process,
# its own configuration folder), a real ROM, real cores with the real Lua client; portal/online-friends.test.mjs starts the pairs, the real relay
# and the TLS front they reach it through. What to do comes from the environment, never from the command line: a start that opens a link has
# that link as its only argument after "--", as the system's handler gives it (link_handler.gd).
# FRIENDS_DO: setup (imports the ROM, rooms on) | host | guest; FRIENDS_CTL: the folder the two apps talk through; FRIENDS_ROUND: names this
# meeting's files; FRIENDS_HOW: code (the host makes a room and hands out its link) | again ("Play again" on the friends row);
# FRIENDS_SAVE=1: walk into the seeded save until both keep the pair of their joint save; FRIENDS_NICK: rename the partner afterwards.
# FRIENDS_BLOCK=host|guest: that side blocks the other from the Room page once together. FRIENDS_HOW=refused (guest alone): types the code
# FRIENDS_CODE, is refused, then finds the block in "Play again" and takes it back. FRIENDS_SHUNNED=1: a new room of a blocked host's
# saved game: the guest joins and is taken out again. FRIENDS_BLOCKROW=host|guest: that side blocks from its friends row afterwards. FRIENDS_CLOSED=1: the server's operator closes the room once both are in it.
# FRIENDS_HOW=outdated (host alone): the server turns "Create a room" away and the app says why (FRIENDS_TITLE).
# Prints "ONLINEO name=ok|FAIL detail", "ONLINEO done failed=N" and "FRIENDS key=value".
extends "res://tests/check_online_rooms.gd"

const Friends := preload("res://friends.gd")
const UI := preload("res://ui.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const ReportLink := preload("res://report_link.gd")


class ShareSheet extends Object:
	var got := ""

	func share_text(text: String) -> String:
		got = text
		return ""


var m: Node
var role := ""
var ctl := ""
var turn := ""


func env(name: String) -> String:
	return OS.get_environment("FRIENDS_" + name)


func put(name: String, text := "") -> void:
	var f := FileAccess.open(ctl.path_join(name + ".tmp"), FileAccess.WRITE)
	f.store_string(text)
	f.close()
	DirAccess.rename_absolute(ctl.path_join(name + ".tmp"), ctl.path_join(name))


func info(key: String, value: Variant) -> void:
	print("FRIENDS %s=%s" % [key, value])


func partner() -> Dictionary:
	return m.friends.list[0] if m.friends.list.size() > 0 else {}


func row() -> Control:
	m._as_seat()
	m.play_ctl._fill_friends()
	Seats.current = 0
	await process_frame
	return m.friends_box.find_child("Partner0", true, false) as Control


func row_says(text: String) -> bool:
	var r: Control = await row()
	return r != null and r.find_children("*", "Label", true, false).any(func(l: Node) -> bool: return (l as Label).text == text)


func dialog_button(id: String, button: String) -> bool:
	if not await wait_for(func(): return dialog(m, id) != null, 5000):
		return false
	var b := dialog(m, id).find_child(button, true, false) as Button
	if b == null:
		return false
	press(m, b)
	return true


# the friends row's "..." > Rename, a name typed, Save
func rename(name: String) -> bool:
	var r: Control = await row()
	if r == null:
		return false
	press(m, r.find_child("Overflow", true, false) as Button)
	if not await dialog_button("partner_menu", "RenamePartner"):
		return false
	if not await wait_for(func(): return dialog(m, "rename_dialog") != null, 5000):
		return false
	var field := dialog(m, "rename_dialog").find_child("rename_field", true, false) as LineEdit
	field.text = name
	field.text_changed.emit(name)
	var saved := await dialog_button("rename_dialog", "RenameSave")
	await run_for(300)
	return saved


# the friends row's "..." > Block, away from their room
func block_from_the_row() -> void:
	var r: Control = await row()
	ok("there_is_a_row_to_block", r != null)
	if r == null:
		return
	var room := str(partner().room)
	press(m, r.find_child("Overflow", true, false) as Button)
	ok("the_row_menu_offers_to_block", await dialog_button("partner_menu", "BlockPartner"))
	ok("blocking_from_the_row_is_confirmed", await dialog_button("block_dialog", "BlockConfirm"))
	await run_for(300)
	ok("the_row_is_gone", await row() == null and m.friends.list.is_empty())
	ok("its_room_is_refused", m.friends.blocked_room(m.server_text, room) == 0)
	# the guest refuses the saved game too; a host's own game is never refused by its pair
	ok("its_saved_game", (str(m.friends.blocked[0].get("pair", "")) != "") == (role == "guest"), str(m.friends.blocked[0].keys()))


# the invitation as the player takes it: the Room page's "Share invite", caught where the phone's share sheet would get it
func shared_link() -> String:
	var sheet := ShareSheet.new()
	UI.share_stand_in = sheet
	m._as_seat()
	m.menu_page = "room"
	m._fill_menu()
	Seats.current = 0
	await process_frame
	var b := m.menu_box.find_child("ShareInvite", true, false) as Button
	if b != null:
		press(m, b)
	m.menu_page = "menu"
	UI.share_stand_in = null
	return sheet.got


func open_app() -> void:
	m = load("res://main.tscn").instantiate()
	root.add_child(m)
	if env("CA") != "":
		var ca := X509Certificate.new()
		ca.load(env("CA"))
		m.bridge_roots = ca # before the deferred launch link and any connect
	await process_frame
	await process_frame


func room_page() -> void:
	m._as_seat()
	m.menu_page = "room"
	m._fill_menu()
	Seats.current = 0
	await process_frame


# The Room page's "Report this player" and "Block %s", as the player presses them
func block_partner() -> void:
	var seat := 1 if role == "host" else 0
	var opened: Array = []
	ReportLink.shell_open = func(url: String) -> int:
		opened.append(url)
		return OK
	await room_page()
	var report := m.menu_box.find_child("Report%d" % seat, true, false) as Button
	ok("the_room_page_offers_to_report", report != null)
	if report != null:
		press(m, report)
		ok("report_opens_the_contact_page", await dialog_button("report_dialog", "ReportOpen") and opened == ["https://tetherwalk.com/about/"], str(opened))
		ReportLink.shell_open = Callable()
	await room_page()
	var block := m.menu_box.find_child("Block%d" % seat, true, false) as Button
	ok("the_room_page_offers_to_block", block != null)
	if block == null:
		return
	var room := str(m.status.room)
	press(m, block)
	ok("blocking_is_confirmed", await dialog_button("block_dialog", "BlockConfirm"))
	m.menu_page = "menu"
	if role == "host":
		ok("the_blocked_guest_is_gone", await wait_for(func(): return m.status.get("partner", false) != true, 30000), st(m))
		ok("the_host_stays_in_its_room", in_room(m), st(m))
	else:
		ok("the_guest_left_the_room", await wait_for(func(): return not in_room(m), 30000), st(m))
	ok("the_block_is_recorded", m.friends.blocked.size() == 1, str(m.friends.blocked.size()))
	if role == "guest" and m.friends.blocked.size() == 1:
		ok("with_the_room", m.friends.blocked[0].rooms.has(room), str(m.friends.blocked[0].rooms.size()))
		if env("SAVE") == "1":
			ok("with_the_saved_game", str(m.friends.blocked[0].get("pair", "")) != "")
	await run_for(500)
	# from the data: the lobby's list is not refilled under a running game (the app never does that)
	ok("no_partner_is_offered", m.friends.list.all(func(f: Dictionary) -> bool: return f.get("gone", false)), str(m.friends.list.size()))


# What the other side sees when it is blocked: removed by the host, or left alone by the guest
func blocked_by_the_other() -> void:
	if role == "guest":
		ok("the_blocked_guest_is_told", await wait_for(func(): return dialog(m, "removed_dialog") != null, 60000), st(m))
	else:
		ok("the_blocked_host_is_left_alone", await wait_for(func(): return m.status.get("partner", false) != true, 60000), st(m))


func type_code(code: String) -> void:
	m.room_edit.text = code
	m.lobby_ctl._room_edited()
	press(m, m.join_button)


# A later start of the app: the block is still there, the code is refused before any game starts, and "Unblock" takes it back
func refused() -> void:
	await open_app()
	sha = str(m.selected_rom)
	ok("the_block_survived_the_restart", m.friends.blocked.size() == 1, str(m.friends.blocked.size()))
	ok("no_partner_row", await row() == null)
	# a code alone names no server: the same room means the same server, so the one the room was on is the one set
	Settings.set_server(m.cfg, env("SERVER"))
	type_code(env("CODE"))
	ok("join_opens_the_slot_list", await play_slot_one(m))
	ok("the_code_is_refused", await wait_for(func(): return dialog(m, "blocked_dialog") != null, 10000))
	ok("no_game_started", m.core == null)
	# one dialog at a time: the player closes the notice before anything behind it
	var notice := dialog(m, "blocked_dialog")
	if notice != null:
		press(m, notice.buttons[0])
		await wait_for(func(): return dialog(m, "blocked_dialog") == null, 5000)
	var list := m.friends_box.find_child("BlockedPlayers", true, false) as Button
	ok("play_again_lists_the_blocked", list != null)
	if list == null:
		return
	press(m, list)
	ok("unblock_takes_it_back", await dialog_button("blocked_list", "Unblock0"))
	await run_for(300)
	var cfg := ConfigFile.new()
	cfg.load(OS.get_environment("COOP_PORTAL_CFG"))
	ok("unblocked_on_disk", m.friends.blocked.is_empty() and cfg.get_value("friends", "blocked", [1]).is_empty())


func setup() -> void:
	await open_app()
	var imported: Dictionary = m.library.import_file(env("ROM"))
	ok("rom_imported", imported.has("sha1"), str(imported))
	if not imported.has("sha1"):
		return
	sha = imported.sha1
	UiPrefs.set_value("online_rooms", true)
	if env("SERVER") != "":
		Settings.set_server(m.cfg, env("SERVER"))
	m.selected_rom = sha
	m._save_cfg()
	args["sav"] = env("SAV") # seed_save reads it
	ok("save_seeded", seed_save(m))


func list_is_one(label: String) -> void:
	ok(label, m.friends.list.size() == 1, "%d entries: %s" % [m.friends.list.size(), m.friends.list.map(func(f: Dictionary) -> Array: return [f.name, f.room, f.get("pair", "")])])


func meet() -> void:
	await open_app()
	sha = str(m.selected_rom)
	var how := env("HOW")
	var shunned := env("SHUNNED") == "1"
	var known := str(partner().get("name", ""))
	info("known", known)
	info("entries_before", m.friends.list.size())
	var before := str(partner().get("room", ""))
	if env("EXPECT") != "":
		ok("name_is_kept_after_a_restart", known == env("EXPECT") and await row_says(env("EXPECT")), known)
	if how == "again":
		var r: Control = await row()
		ok("the_partner_has_a_row", r != null)
		if r == null:
			return
		var again: Button = null
		for b in r.find_children("*", "Button", true, false):
			if (b as Button).text == "Play again":
				again = b
		press(m, again)
		ok("play_again_opens_the_slot_list", await play_slot_one(m))
		ok("no_code_typed", m.room_edit == null or not is_instance_valid(m.room_edit) or m.room_edit.text == "")
	elif role == "host":
		press(m, m.find_child("CreateRoom", true, false) as Button)
		ok("create_opens_the_slot_list", await play_slot_one(m))
	else:
		# started with the link: the join step is filled in and nothing is joined yet
		var link := InviteLink.from_args(OS.get_cmdline_user_args())
		var filled := await wait_for(func(): return is_instance_valid(m.room_edit) and m.room_edit.text != "", 10000)
		var said := m.find_child("InviteNote", true, false) as Label
		ok("the_start_link_fills_the_join_step", link != "" and filled and link.contains("r=" + m.room_edit.text) and said != null and said.visible, "%s | %s" % [link, m.room_edit.text if filled else ""])
		ok("the_link_joins_nothing_by_itself", m.core == null)
		if not filled:
			return
		press(m, m.join_button)
		ok("join_opens_the_slot_list", await play_slot_one(m))
	if shunned and role == "guest": # the host's saved game is known once the games meet: out again, and told why
		ok("a_new_room_of_that_game_is_left", await wait_for(func(): return dialog(m, "blocked_dialog") != null and not in_room(m), 120000), st(m))
		ok("no_partner_is_kept", m.friends.list.is_empty(), str(m.friends.list.size()))
		ok("the_new_code_is_blocked_too", m.friends.blocked.size() == 1 and m.friends.blocked[0].rooms.size() >= 2, str(m.friends.blocked))
		if m.friends.blocked.size() == 1:
			info("room", m.friends.blocked[0].rooms.back())
		await meet_over()
		return
	ok("in_a_room", await wait_for(func(): return in_room(m), 90000), st(m))
	if not in_room(m):
		return
	if role == "host":
		if how == "code":
			var link := await shared_link()
			ok("the_room_page_shares_a_link", link.contains("r=" + str(m.status.room)), link)
			put(turn + "link", link)
		else:
			put(turn + "waiting", str(m.status.room))
	if shunned:
		info("room", m.status.room)
		await meet_over()
		return
	var together := await wait_for(func(): return in_room(m) and m.status.get("partner", false), 120000)
	ok("both_in_one_room", together, st(m))
	if not together:
		return
	info("room", m.status.room)
	if how == "again":
		ok("the_old_room_was_gone", str(m.status.room) != before, "%s %s" % [before, m.status.room])
	ok("the_partner_is_kept_with_its_key", await wait_for(func(): return str(partner().get("secret", "")) != "" and partner().get("room") == str(m.status.room), 30000), str(partner().keys()))
	if env("CLOSED") == "1":
		put(turn + role + "-ready", str(m.status.room))
		ok("the_closed_room_is_said", await wait_for(func(): return dialog(m, "closed_dialog") != null, 90000), st(m))
		ok("the_game_left_the_room", await wait_for(func(): return not in_room(m), 30000), st(m))
		await run_for(5000)
		ok("it_does_not_knock_again", not in_room(m), st(m))
		await meet_over()
		return
	if env("SAVE") == "1":
		ok("reaches_the_overworld", await to_overworld([m]), st(m))
		await free_games([m])
		ok("keeps_the_pair_of_the_joint_save", await wait_for(func(): return str(partner().get("pair", "")) != "", 60000), str(partner().keys()))
		info("pair", partner().get("pair", ""))
	if env("BLOCK") != "":
		# the one blocking waits until the other has its own checks of the pair done
		if env("BLOCK") == role:
			ok("the_other_app_is_ready", await wait_for(func(): return FileAccess.file_exists(ctl.path_join(turn + "ready")), 200000))
			await block_partner()
		else:
			put(turn + "ready")
			await blocked_by_the_other()
		await meet_over()
		return
	await run_for(1000)
	await meet_over()
	if env("NICK") != "":
		ok("renamed_from_the_friends_row", await rename(env("NICK")) and str(partner().get("name", "")) == env("NICK"), str(partner().get("name", "")))
		ok("the_row_shows_the_new_name", await row_says(env("NICK")))
	list_is_one("one_entry_for_this_partner")
	info("name", partner().get("name", ""))
	if env("BLOCKROW") == role:
		await block_from_the_row()


# both stay until the other has seen what it needs, then leave the game
func meet_over() -> void:
	put(turn + role + "-done")
	var other := "guest" if role == "host" else "host"
	ok("the_other_app_finished", await wait_for(func(): return FileAccess.file_exists(ctl.path_join(turn + other + "-done")), 200000))
	if m.core != null:
		m._as_seat()
		m.flow_ctl._quit_to_lobby()
		Seats.current = 0
	await run_for(500)
	if env("BLOCK") == role:
		ok("no_partner_row_after_the_game", await row() == null)
		var cfg := ConfigFile.new()
		cfg.load(OS.get_environment("COOP_PORTAL_CFG"))
		var reread := Friends.new()
		reread.load_from(cfg)
		ok("the_block_is_on_disk", reread.blocked.size() == 1 and reread.list.all(func(f: Dictionary) -> bool: return f.get("gone", false)), "%d %d" % [reread.blocked.size(), reread.list.size()])


# A server this app cannot make a room on: the player reads why, in words, and no room is made. FRIENDS_TITLE: the dialog's title
func turned_away() -> void:
	await open_app()
	sha = str(m.selected_rom)
	Settings.set_server(m.cfg, env("SERVER"))
	press(m, m.find_child("CreateRoom", true, false) as Button)
	ok("create_opens_the_slot_list", await play_slot_one(m))
	ok("it_is_said", await wait_for(func(): return dialog(m, "D54") != null, 60000), st(m))
	ok("in_its_own_words", text_of(dialog(m, "D54")).contains(env("TITLE")), text_of(dialog(m, "D54")))
	ok("no_room_is_made", not in_room(m), st(m))


func run() -> void:
	ctl = env("CTL")
	turn = env("ROUND") + "-"
	role = env("DO")
	if role == "setup":
		await setup()
	elif env("HOW") == "refused":
		await refused()
	elif env("HOW") == "outdated":
		await turned_away()
	else:
		await meet()
	finish()


func finish() -> void:
	print("ONLINEO done failed=%d" % failed)
	quit(1 if failed > 0 else 0)
