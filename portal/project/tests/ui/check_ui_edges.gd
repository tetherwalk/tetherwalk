# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "edges" (run by `node portal/check.mjs ui`; no ROM, no emulation): Android's back over the app's pad keyboard,
# an invitation link over a guide or a wait, a zip of twenty games walked by pad and finger, and "no" to a modified game's trial.
extends "res://tests/ui/ui_base.gd"

const PadKeyboard := preload("res://pad_keyboard.gd")
const InviteLink := preload("res://invite_link.gd")
const ModCheck := preload("res://mod_check.gd")
const BASE := "user://check_edges"
const GAMES := 20

var main: Node


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	wipe(BASE)
	DirAccess.make_dir_recursive_absolute(BASE)
	await back_over_the_pad_keyboard()
	await link_over_a_dialog()
	await link_over_pages()
	await link_over_the_route_guide()
	await links_this_build_cannot_open()
	await zip_of_games()
	await no_to_a_trial()
	wipe(BASE)
	finish_run()


func frames(n := 4) -> void:
	for i in n:
		await process_frame


func send(e: InputEvent) -> void:
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func action_button(action: String) -> int:
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadButton:
			return e.button_index
	return -1


func accept() -> void:
	await tap(action_button("ui_accept"))


func tap(button_index: int) -> void:
	for down in [true, false]:
		send(jb(0, button_index, down))
		await process_frame
	await frames(3)


func android_back() -> void:
	root.propagate_notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await frames(4)


func focused() -> Control:
	return root.gui_get_focus_owner()


func fresh_main() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await frames(5)
	clear_dialogs()
	await frames(2)


func drop_main() -> void:
	clear_dialogs()
	main.queue_free()
	await frames(3)


func shown() -> Control:
	return ChoiceDialog.current(main.get_window())


func local_page() -> Node:
	var found := main.find_children("*", "", true, false).filter(func(n): return n is LocalGame and not n.is_queued_for_deletion())
	return found[-1] if not found.is_empty() else null


func back_over_the_pad_keyboard() -> void:
	await fresh_main()
	main._open_local()
	await frames(3)
	var page: Node = local_page()
	var fields := page.find_children("*", "LineEdit", true, false).filter(func(e): return e.is_visible_in_tree() and e.editable)
	var field: LineEdit = fields[0]
	field.text = ""
	field.grab_focus()
	var k := PadKeyboard.open(field)
	await frames(2)
	k._type("a")
	k._type("b")
	await android_back()
	ok("back_closes_only_the_keyboard", get_first_node_in_group(PadKeyboard.GROUP) == null and is_instance_valid(page) and page.is_visible_in_tree() and not main.closed)
	ok("back_keeps_the_text", field.text == "ab", field.text)
	ok("back_gives_the_field_its_focus", focused() == field, str(focused()))
	await drop_main()


# A wait is up (the dialog a zip or a check shows) when a link arrives from another app
func link_over_a_dialog() -> void:
	await fresh_main()
	var cancelled := [false]
	UI.choice("Opening the zip file...", "", [{"text": "Cancel", "cancel": true, "name": "cancel", "on": func(): cancelled[0] = true}],
		{"name": "zip_opening", "owner": main})
	await frames(4)
	var link := InviteLink.make_far("100.101.1.2:7777", "AB23", "")
	ok("link_over_a_wait_is_taken", main.play_ctl.open_invite(link))
	await frames(6)
	var d := shown()
	ok("the_wait_stays_on_top_with_the_focus", d != null and d.name == "zip_opening" and focused() != null and d.is_ancestor_of(focused()), str(focused()))
	await tap(ui_cancel_button())
	ok("b_answers_only_the_wait", cancelled[0] and shown() == null)
	var join: Node = main.join_screen
	ok("the_link_is_in_the_join_page", is_instance_valid(join) and join.is_visible_in_tree() and join.room_edit.text == "AB23" and join.far_edit.text == "100.101.1.2:7777")
	await drop_main()


# A page over the lobby waits under the join page the link opens; a link that arrives on a waiting join page ends that wait
func link_over_pages() -> void:
	await fresh_main()
	main._open_local()
	await frames(3)
	var page: Node = local_page()
	ok("link_over_a_page_is_taken", main.play_ctl.open_invite(InviteLink.make_far("100.101.1.2:7777", "AB23", "")))
	await frames(6)
	var join: Node = main.join_screen
	ok("one_join_page_in_sight", is_instance_valid(join) and join.is_visible_in_tree() and not page.is_visible_in_tree() and join.room_edit.text == "AB23")
	ok("the_focus_is_not_on_the_hidden_page", focused() == null or not page.is_ancestor_of(focused()), str(focused()))
	join.find_port = 0
	join._join("192.0.2.77:8765", "ZQ7K")
	await frames(3)
	ok("the_join_page_is_waiting", join.waiting)
	ok("second_link_is_taken", main.play_ctl.open_invite(InviteLink.make_far("100.101.9.9:7777", "CD45", "")))
	await frames(6)
	ok("second_link_ends_the_wait_on_the_same_page", main.join_screen == join and not join.waiting and join.room_edit.text == "CD45" and join.far_edit.text == "100.101.9.9:7777")
	await android_back()
	ok("back_gives_the_page_under_it", is_instance_valid(page) and page.is_inside_tree() and page.is_visible_in_tree() and not is_instance_valid(join))
	await drop_main()


func link_over_the_route_guide() -> void:
	await fresh_main()
	main.core = FakeCore.new()
	main.touch = true
	main._game_screen()
	await frames(3)
	main._open_guide()
	await frames(3)
	ok("the_guide_is_open", main.route_guide != null and main.route_guide.is_visible_in_tree())
	var link := InviteLink.make_far("100.101.1.2:7777", "AB23", "")
	ok("link_over_the_guide_is_taken", main.play_ctl.open_invite(link))
	await frames(6)
	main.play_ctl.open_invite(link) # tapped twice: the back below must leave no second question
	await frames(2)
	var d := shown()
	var said: bool = d != null and d.find_children("*", "Label", true, false).any(func(l): return l.text.contains("Leave the game first"))
	ok("the_guide_does_not_hide_the_answer", said, str(d))
	ok("the_answer_has_the_focus", d != null and focused() != null and d.is_ancestor_of(focused()), str(focused()))
	await android_back()
	ok("back_closes_the_answer_only", shown() == null and main.route_guide != null and main.core != null)
	main.game.queue_free()
	main.core = null
	await drop_main()


# The online rooms are not offered: a link the app cannot open is answered in words, never with silence
func links_this_build_cannot_open() -> void:
	await fresh_main()
	main.online_rooms = false
	var room := InviteLink.make({"room": "AB23CD", "game": "0".repeat(40), "players": 2})
	for c: Array in [["online_room", room, "online room"], ["newer", InviteLink.WEB_PREFIX + "v=2&zz=1", "newer version"],
			["broken", InviteLink.WEB_PREFIX + "v=1&r=", "send the link again"], ["bare_page", InviteLink.SITE + "/join", "send the link again"]]:
		var taken: bool = main.play_ctl.open_invite(c[1])
		await frames(6)
		ok("link_%s_is_answered" % c[0], taken and says(shown(), c[2]) and main.link_invite.is_empty(), str(shown()))
		await android_back()
	main.core = FakeCore.new() # in a game: the reason, not "leave the game first", which would not help
	main.touch = true
	main._game_screen()
	await frames(3)
	main.play_ctl.open_invite(room)
	await frames(6)
	ok("link_over_a_game_says_why", says(shown(), "online room"), str(shown()))
	await android_back()
	main.game.queue_free()
	main.core = null
	await drop_main()


func says(d: Control, words: String) -> bool:
	return d != null and d.find_children("*", "Label", true, false).any(func(l): return l.text.contains(words))


func zip_path() -> String:
	var path := BASE + "/twenty.zip"
	var z := ZIPPacker.new()
	z.open(path)
	for i in GAMES:
		z.start_file("Game number %02d with a rather long file name.gba" % i)
		z.write_file(("game %d" % i).to_ascii_buffer())
		z.close_file()
	z.close()
	return path


func list_of(d: Control) -> Array:
	return d.find_children("entry_*", "Button", true, false)


# The row with the focus lies wholly inside every scrolling box around it, and on the screen
func in_sight(c: Control) -> bool:
	var r := c.get_global_rect()
	var p: Node = c.get_parent()
	while p != null and p is Control:
		if p is ScrollContainer and not (p as Control).get_global_rect().grow(1.0).encloses(r):
			return false
		p = p.get_parent()
	return c.get_viewport_rect().grow(1.0).encloses(r)


func library_state() -> Array:
	return [main.library.list().size(), main.roms_ctl.modified.lib.list().size()]


# Steps the pad `GAMES` + 1 times: every row gets the focus, and is in sight while it has it
func walk(rows: Array, button_index: int, way: String) -> void:
	var seen := {}
	var hidden: Array = []
	for step in GAMES + 1:
		var f := focused()
		if f in rows:
			seen[f.name] = true
			if not in_sight(f):
				hidden.append(str(f.name))
		await tap(button_index)
	ok("pad_reaches_every_row_going_" + way, seen.size() == GAMES, str(seen.size()))
	ok("pad_focused_row_is_in_sight_going_" + way, hidden.is_empty(), str(hidden))


func zip_of_games() -> void:
	var path := zip_path()
	await fresh_main()
	var before := library_state()
	main.roms_ctl._picked_rom(path)
	await frames(10)
	var d := shown()
	var rows := list_of(d) if d != null else []
	ok("zip_offers_every_game", d != null and d.name == "zip_entries" and rows.size() == GAMES, str(rows.size()))
	if rows.size() != GAMES:
		await drop_main()
		return
	var scroll: ScrollContainer = rows[0].get_parent().get_parent().get_parent()
	ok("zip_list_is_longer_than_its_box", scroll.get_v_scroll_bar().max_value > scroll.size.y + 1.0)
	# the pad: from Cancel into the list and to its top, then all the way down and all the way up again
	for step in GAMES + 2:
		await tap(JOY_BUTTON_DPAD_UP)
	ok("pad_reaches_the_first_row", focused() == rows[0], str(focused()))
	await walk(rows, JOY_BUTTON_DPAD_DOWN, "down")
	ok("pad_leaves_the_list_to_cancel", focused() != null and focused().name == "cancel", str(focused()))
	await walk(rows, JOY_BUTTON_DPAD_UP, "up")
	for step in GAMES + 2:
		await tap(JOY_BUTTON_DPAD_DOWN)
	await tap(ui_cancel_button())
	ok("b_leaves_without_adding", shown() == null and library_state() == before)

	main.roms_ctl._picked_rom(path)
	await frames(10)
	await android_back()
	ok("android_back_leaves_without_adding", shown() == null and library_state() == before and not main.closed)

	# the finger: a drag scrolls and chooses nothing, a tap chooses
	main.roms_ctl._picked_rom(path)
	await frames(30)
	d = shown()
	rows = list_of(d)
	scroll = rows[0].get_parent().get_parent().get_parent()
	scroll.scroll_vertical = 0
	await frames(3)
	var box := scroll.get_global_rect()
	var from := Vector2(box.get_center().x, box.end.y - 20.0)
	await finger(0, from, "down")
	for i in range(1, 9):
		await finger(0, from - Vector2(0, (box.size.y - 40.0) * i / 8.0), "drag")
	await finger(0, Vector2(from.x, box.position.y + 20.0), "up")
	await create_timer(1.2).timeout # a fling comes to rest
	ok("finger_scrolls_the_list", scroll.scroll_vertical > 0, str(scroll.scroll_vertical))
	ok("a_drag_chooses_nothing", shown() == d and d.is_open() and library_state() == before)
	rows[GAMES - 1].grab_focus()
	await frames(3)
	var at: Vector2 = rows[GAMES - 1].get_global_rect().get_center()
	await finger(0, at, "down")
	await create_timer(0.15).timeout
	await finger(0, at, "up")
	await frames(10)
	ok("a_tap_chooses", not is_instance_valid(d) or not d.is_open(), str(shown()))
	await create_timer(0.5).timeout
	await drop_main()


# A header around nothing: byte 0x1002 names the level the stand-in check gives (check_modified.gd)
func homebrew(level: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(RomLibrary.SIZE)
	b.encode_u32(0, 0xEA00002E)
	for i in 12:
		b[0xA0 + i] = "HOMEBREW    ".unicode_at(i)
	for i in 4:
		b[0xAC + i] = "BPEE".unicode_at(i)
	b[0xB2] = 0x96
	b[0x1002] = level
	return b


func trial_stored(sha1: String) -> bool:
	var lib = main.roms_ctl.modified.lib
	var cfg := ConfigFile.new()
	cfg.load(lib._cfg_path(sha1))
	return cfg.get_value("coop", "trial", false)


# Which row (by node name) holds the focus, itself or through its "..." button
func on_row(row_name: String) -> bool:
	var f := focused()
	var row: Node = main.roms_box.find_child(row_name, true, false)
	return f != null and row != null and (f == row or row.is_ancestor_of(f))


func no_to_a_trial() -> void:
	await fresh_main()
	main.library.dir = BASE + "/roms"
	main.library.saves_dir = BASE + "/saves"
	main.library.backups_dir = BASE + "/backups"
	main.library.validator = func(_d): return "not one of these"
	var lib = main.roms_ctl.modified.lib
	lib.checker = func(_d): return {"level": "B", "why": "engine"}
	var path := BASE + "/Trial version.gba"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(homebrew(2))
	f.close()
	var sha1 := RomLibrary.sha1_of(homebrew(2))
	lib.offered = [{"code": "BPEE", "revision": 0, "sha1": "0".repeat(40), "name": "Original"}]
	main.roms_ctl._picked_rom(path)
	for i in 600:
		await process_frame
		if lib.exists(sha1) and not lib.checking(sha1):
			break
	await frames(5)
	for i in 4:
		if shown() != null:
			shown().cancel()
			await frames(4)
	ok("a_version_on_trial_is_listed", lib.exists(sha1) and lib.on_trial(sha1) and not lib.full_coop(sha1), str(lib.entry(sha1)) if lib.exists(sha1) else "none")
	var row_name := "Mod_" + sha1.left(8)
	for way in ["pad_b", "android_back"]:
		var row: Control = main.roms_box.find_child(row_name, true, false)
		if row == null:
			ok(way + "_has_a_row", false)
			continue
		await tap(JOY_BUTTON_DPAD_DOWN) # a pad in use
		row.grab_focus()
		await frames(2)
		await accept() # its menu
		var menu := shown()
		ok(way + "_row_opens_its_menu", menu != null and menu.name == "modified_menu", str(menu))
		if menu == null:
			continue
		menu.find_child("PlayTogether", true, false).grab_focus()
		await frames(2)
		await accept()
		var q := shown()
		ok(way + "_menu_asks_the_trial", q != null and q.name == "modified_trial", str(q))
		if way == "pad_b":
			await tap(ui_cancel_button())
		else:
			await android_back()
		await frames(4)
		ok(way + "_means_no", shown() == null and main.core == null and not main.closed and not trial_stored(sha1))
		ok(way + "_starts_nothing", main.lobby.visible and main.join_screen == null and not DirAccess.dir_exists_absolute(BASE + "/saves/modified/" + sha1 + "/before-coop"))
		ok(way + "_gives_the_row_its_focus_back", on_row(row_name), str(focused()))
	await drop_main()
