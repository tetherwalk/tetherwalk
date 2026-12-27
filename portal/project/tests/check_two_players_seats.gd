# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree
# Two players in one window and the seat locks (two_players.gd, seats.gd): entering, leaving and failing must keep every lock the
# window holds and never lose the first player's screen. Run: node --test portal/two-players-seats.test.mjs

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const SetupAssistant := preload("res://setup.gd")
const BetaNotice := preload("res://beta_notice.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const BetaScope := preload("res://beta_scope.gd")

var failed := 0


func _initialize() -> void:
	BetaScope.active = false
	run()


func ok(name: String, cond: bool, detail := "") -> void:
	print("TPS %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func other_window(n: int, on: bool) -> void:
	if on:
		var f := FileAccess.open(Seats.lock_path(n), FileAccess.WRITE)
		f.store_string("%d other\n" % OS.get_process_id())
		f.close()
	else:
		DirAccess.remove_absolute(Seats.lock_path(n))


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://w4s-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch.path_join(Seats.DIR))
	Seats.base = scratch
	Seats.proc_dir = ""
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	ok("first_window_holds_seat_1", Seats.taken(1))

	# two more windows are open: there is no seat for a second player
	other_window(2, true)
	other_window(3, true)
	first.open_two_players()
	for i in 4:
		await process_frame
	ok("no_free_seat_keeps_the_first_player", is_instance_valid(first) and first.is_inside_tree() and first.get_parent() == root,
		"the first player's screen is gone")
	ok("no_free_seat_is_said", ChoiceDialog.current() != null, "no dialog")
	if not is_instance_valid(first) or first.get_parent() != root:
		print("TPS done %d" % failed)
		Seats.release()
		quit(1)
		return
	var d: Control = ChoiceDialog.current()
	if d != null:
		d.queue_free()
	other_window(2, false)
	other_window(3, false)

	SetupAssistant.force_headless = true
	BetaNotice.force_headless = true
	ok("enter_starts", TwoPlayers.enter(first) == "")
	var shell: Control = TwoPlayers.active
	SetupAssistant.force_headless = false
	BetaNotice.force_headless = false
	ok("player_2_is_not_welcomed_over_the_game", shell.mains[1].setup_screen == null and ChoiceDialog.current() == null, "a first-run page is open")
	await process_frame
	await process_frame
	ok("seat_1_still_held_in_two_players", Seats.taken(1), "seat 1 has no lock: another window would take it and write the same saves")
	ok("seat_2_held", Seats.taken(2))
	ok("third_added", shell.add_third_seat() == "")
	await process_frame
	ok("third_removed", shell.remove_last_seat() == "")
	for i in 4:
		await process_frame
	ok("seat_1_held_after_third_leaves", Seats.taken(1), "seat 1 has no lock")
	ok("seat_2_held_after_third_leaves", Seats.taken(2), "seat 2 has no lock")
	ok("seat_3_free_after_third_leaves", not Seats.taken(3))

	# the second player's game does not start: the shell says so
	shell._panel.visible = true
	shell.stage = "hosting"
	shell.mains[0].status = {"in_room": true}
	for i in 3:
		await process_frame
	ok("failed_join_is_said", shell.stage == "failed" and shell._status.visible and shell._status.text != "",
		"stage=%s text=%s" % [shell.stage, shell._status.text])
	for m in shell.mains:
		m.core = null
	print("TPS done %d" % failed)
	Seats.release()
	quit(1 if failed > 0 else 0)
