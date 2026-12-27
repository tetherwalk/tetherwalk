# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")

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
	var end := Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < end and not shell.together():
		await process_frame
		OS.delay_msec(5)
	var s1: Dictionary = shell.mains[0].status
	var s2: Dictionary = shell.mains[1].status
	ok("both_seats_in_room", shell.together() and s1.get("in_room", false) and s2.get("in_room", false), "stage %s, status %s | %s" % [shell.stage, str(s1).substr(0, 120), str(s2).substr(0, 120)])
	ok("two_cores_one_process", shell.mains[0].core != null and shell.mains[1].core != null and shell.mains[0].core != shell.mains[1].core)
	ok("seat_2_is_not_on_seat_1_s_files", shell.mains[1].library.saves_dir != "" and Seats.taken(2))
	print("TW done failed=%d" % failed)
	var code := 1 if failed > 0 else 0
	shell.quit_both() # both seats save and close, their locks go (it also asks the tree to quit)
	ok("quit_both_released_the_locks", not Seats.taken(2) and not Seats.taken(1))
	quit(code)
