# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const Lang := preload("res://lang.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("TW %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _init() -> void:
	BetaScope.active = false
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	run(a)


func run(a: Dictionary) -> void:
	var scratch := ProjectSettings.globalize_path("user://w4play-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	if a.has("again"):
		await run_again(first)
		return
	var imported: Dictionary = first.library.import_file(a.get("rom", ""))
	ok("rom_imported_into_the_scratch_library", imported.has("sha1"), str(imported))
	if not imported.has("sha1"):
		print("TW done failed=%d" % failed)
		quit(1)
		return
	first.selected_rom = imported.sha1
	first.games_ctl._new_game() # the way a player finds it: New game > Two players in one window
	await process_frame
	var here := first.find_child("ng_two_here", true, false) as Button
	ok("new_game_offers_one_window", here != null)
	if here != null:
		here.pressed.emit()
	for i in 3:
		await process_frame
	var shell: Control = TwoPlayers.active
	ok("shell_enters", shell != null)
	if shell == null:
		print("TW done failed=%d" % failed)
		quit(1)
		return
	await process_frame
	var tog: String = shell.play_together()
	ok("play_together_starts", tog == "", "%s %s" % [tog, shell.stage])
	ok("seat_1_has_a_core_and_a_relay", shell.mains[0].core != null and shell.mains[0].relay != null)
	await until_together(shell)
	var s1: Dictionary = shell.mains[0].status
	var s2: Dictionary = shell.mains[1].status
	ok("both_seats_in_room", shell.together() and s1.get("in_room", false) and s2.get("in_room", false), "stage %s, status %s | %s" % [shell.stage, str(s1).substr(0, 120), str(s2).substr(0, 120)])
	ok("two_cores_one_process", shell.mains[0].core != null and shell.mains[1].core != null and shell.mains[0].core != shell.mains[1].core)
	ok("seat_2_is_not_on_seat_1_s_files", shell.mains[1].library.saves_dir != "" and Seats.taken(2))
	var slot: int = first.playing_slot
	# player 2 leaves first: player 1's game goes on, so there is nothing to start yet
	await leave(shell.mains[1], "p2_first")
	for i in 5:
		await process_frame
	ok("one_left_the_other_plays_on", shell.mains[0].core != null and not panel(shell).visible)
	await press_continue(shell.mains[1])
	var back_by := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < back_by and not shell.all_in_room():
		await process_frame
		OS.delay_msec(5)
	if not shell.all_in_room():
		see(shell.mains[1], "p2_continue")
	ok("one_half_comes_back_with_continue", shell.all_in_room(), str(shell.mains[1].status).substr(0, 160))
	await leave(shell.mains[1], "p2_again")
	await leave(shell.mains[0], "p1_second")
	await start_again(shell, slot, "after_p2_then_p1")
	# the other order, and again: the third game of the same window
	await leave(shell.mains[0], "p1_first")
	await leave(shell.mains[1], "p2_second")
	await start_again(shell, slot, "after_p1_then_p2")
	# the next run continues this game: it exists once the emulator has written its save file, a few seconds into the first game
	var saved_by := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < saved_by and together_slot(first) == 0:
		await process_frame
		OS.delay_msec(5)
	ok("the_game_is_on_disk", together_slot(first) == slot, "slot %d" % together_slot(first))
	finish(shell)


func finish(shell: Control) -> void:
	print("TW done failed=%d" % failed)
	var code := 1 if failed > 0 else 0
	shell.quit_both() # both seats save and close, their locks go (it also asks the tree to quit)
	ok("quit_both_released_the_locks", not Seats.taken(2) and not Seats.taken(1))
	quit(code)


func until_together(shell: Control) -> void:
	var end := Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < end and not shell.together():
		await process_frame
		OS.delay_msec(5)


func panel(shell: Control) -> Control:
	return shell.find_child("ShellPanel", true, false) as Control


# A player leaves as they do: Esc / Back opens the game's menu, "Quit to menu" there, and "Leave" (or "Quit to menu" again) where it asks
func leave(m: Node, name: String) -> void:
	m._as_seat()
	m._back(true)
	await process_frame
	var named := func(at: Node, texts: Array) -> Array:
		return at.find_children("*", "Button", true, false).filter(func(x: Button) -> bool: return x.text in texts and not x.is_queued_for_deletion())
	var found: Array = named.call(m, [Lang.t("Quit to menu")])
	if not found.is_empty():
		(found[0] as Button).pressed.emit()
		for i in 3:
			await process_frame
		var asked: Control = ChoiceDialog.current(m) # the question it opened, over that player's half
		if m.core != null and asked != null:
			(named.call(asked, [Lang.t("Leave"), Lang.t("Quit to menu")])[0] as Button).pressed.emit()
			for i in 3:
				await process_frame
	Seats.current = 0
	ok(name + "_is_back_in_the_lobby", m.core == null and is_instance_valid(m.lobby) and m.lobby.visible, "core %s" % str(m.core))


# What a player sees in their lobby after "Continue": printed, so a red run says what was offered instead
func see(m: Node, name: String) -> void:
	var shown: Array = m.find_children("*", "Button", true, false).filter(func(x: Button) -> bool: return x.is_visible_in_tree() and x.text != "").map(func(x: Button) -> String: return x.text)
	print("TW see_%s=%s" % [name, " / ".join(PackedStringArray(shown)).replace("\n", " ")])


func press_continue(m: Node) -> void:
	m._as_seat()
	var cont := m.games_box.find_child("Continue", true, false) as Button
	if cont != null:
		cont.pressed.emit()
	for i in 5:
		await process_frame
	Seats.current = 0


# The host screen (the one that waits for a code), closed again as the player's Back does
func close_host(m: Node) -> void:
	for c in m.get_children():
		if c.get("host_only") == true:
			m._as_seat()
			c.request_back()
	for i in 5:
		await process_frame
	Seats.current = 0


# Both are in their lobbies: the window offers to play together again, and doing so puts both in one room on the same save
func start_again(shell: Control, slot: int, name: String) -> void:
	for i in 5:
		await process_frame
	var p := panel(shell)
	var go := p.find_child("play_together", true, false) as Button
	ok(name + "_the_window_offers_play_together", p.visible and go != null and go.is_visible_in_tree(), "panel %s, stage %s" % [p.visible, shell.stage])
	if not p.visible:
		see(shell.mains[0], name + "_lobby")
		await press_continue(shell.mains[0])
		see(shell.mains[0], name + "_after_continue")
		await close_host(shell.mains[0])
	go.pressed.emit()
	await until_together(shell)
	ok(name + "_both_in_room_again", shell.together(), "stage %s, status %s | %s" % [shell.stage, str(shell.mains[0].status).substr(0, 120), str(shell.mains[1].status).substr(0, 120)])
	ok(name + "_on_the_same_save", shell.mains[0].playing_slot == slot, "%d != %d" % [shell.mains[0].playing_slot, slot])


# The app opened again after a game of two in one window: "Continue" and "New game" still lead to two players in this window
func run_again(first: Node) -> void:
	var saved_slot := together_slot(first)
	ok("again_the_game_together_is_there", saved_slot > 0)
	await press_continue(first)
	var here := first.find_child("lg_two_here", true, false) as Button
	ok("again_continue_offers_one_window", here != null and here.is_visible_in_tree())
	if here != null:
		var bottom := here.get_global_rect().end.y
		ok("again_one_window_is_seen_without_scrolling", bottom <= first.get_viewport().get_visible_rect().size.y, "bottom %f" % bottom)
	if here == null:
		see(first, "again_after_continue")
		await close_host(first)
		first.games_ctl._new_game()
		await process_frame
		await new_game(first)
		see(first, "again_after_new_game")
		print("TW done failed=%d" % failed)
		quit(1)
		return
	here.pressed.emit()
	for i in 10:
		await process_frame
	var shell: Control = TwoPlayers.active
	ok("again_shell_enters", shell != null)
	if shell == null:
		print("TW done failed=%d" % failed)
		quit(1)
		return
	await until_together(shell)
	ok("again_both_in_room", shell.together(), "stage %s" % shell.stage)
	ok("again_on_the_continued_save", first.playing_slot == saved_slot, "%d != %d" % [first.playing_slot, saved_slot])
	var theirs: int = shell.mains[1].playing_slot
	# a new game from the same window: player 1 picks New game, and player 2 does not go on with the old one
	await leave(shell.mains[1], "again_p2")
	await leave(shell.mains[0], "again_p1")
	shell.find_child("close_panel", true, false).pressed.emit() # a player may close it
	first._as_seat()
	first.games_ctl._new_game()
	await process_frame
	await new_game(first)
	Seats.current = 0
	var two := first.find_child("lg_two_here", true, false) as Button
	ok("again_new_game_offers_one_window", two != null and two.is_visible_in_tree())
	if two == null:
		see(first, "again_after_new_game")
	else:
		two.pressed.emit()
		for i in 10:
			await process_frame
		await until_together(shell)
		ok("again_new_game_both_in_room", shell.together(), "stage %s" % shell.stage)
		ok("again_new_game_is_new_for_both", first.playing_slot != saved_slot and shell.mains[1].playing_slot != theirs,
			"p1 %d (was %d), p2 %d (was %d)" % [first.playing_slot, saved_slot, shell.mains[1].playing_slot, theirs])
	finish(shell)


func together_slot(m: Node) -> int:
	for r in m.roms_ctl._slot_store().list(m.selected_rom, m.cfg):
		if r.has_game and str(r.kind) == "together":
			return int(r.slot)
	return 0


# New game > Together > Create > the partner's name: the wizard ends on the host screen
func new_game(m: Node) -> void:
	(m.find_child("ng_kind_together", true, false) as Button).pressed.emit()
	(m.find_child("ng_create", true, false) as Button).pressed.emit()
	await process_frame
	var partner := m.find_child("ns_partner", true, false) as LineEdit
	partner.text = "Sam"
	partner.text_changed.emit("Sam")
	(m.find_child("ns_save", true, false) as Button).pressed.emit()
	for i in 5:
		await process_frame
