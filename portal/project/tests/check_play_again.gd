# SPDX-License-Identifier: GPL-3.0-or-later

# "Play again" on a partner of a Local game or a virtual network, run by portal/play-again.test.mjs: the real lobby, a host on this
# machine's loopback, no emulation. The partner's room is entered with no more taps; when it cannot be, the screen says why and keeps
# the ways on (Try again, the code). Prints "AGAIN name=ok|FAIL detail" and "AGAIN done failed=N".
#   present    the host is in its game: in, found by the Wi-Fi's question or at its last address
#   waiting    the host's room is open and its game is not: nobody goes in before the host
#   absent     nobody there: said, nothing of the save file changed, Try again gets in once the host is back
#   moved      another address: found by the Wi-Fi's question, or typed on that same screen
#   version    the other device has an older app: said
#   other game the device there hosts another game, or asks for the word this one was not given: never entered
#   partners   each partner keeps a row and a game of their own
#   no room    the disk is full: Try again starts the save file that was picked, not the one played last
#   left open  a question about a partner is still up when a game starts by itself (a second seat joining): it goes with the lobby
extends "res://tests/ui/ui_base.gd"

const Lan := preload("res://tests/check_lan_join.gd")
const SlotStore := preload("res://slot_store.gd")

const SHA := "dddddddddddddddddddddddddddddddddddddddd"
const ROMS := "user://check_again_roms"
const PAIR := "0a1b2c3d"
const PAIR_B := "4e5f6071"
const HOME := {"name": "wlan0", "addresses": ["192.168.0.27"]}
const VPN := {"name": "tailscale0", "addresses": ["100.90.1.2"]}

var main: Node
var played: Array = []


func _initialize() -> void:
	BetaScope.active = false
	Lang.set_code("en")
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_play_again: set COOP_PORTAL_CFG to a scratch file (portal/play-again.test.mjs does)")
		quit(2)
		return
	OS.set_environment("COOP_PORTAL_ROMS", ROMS)
	wipe_tree(ROMS)
	await _run()
	wipe_tree(ROMS)
	print("AGAIN done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


func check(name: String, cond: bool, detail := "") -> void:
	print("AGAIN %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.library.validator = func(_d): return ""
	Tutorial.mark_seen(main.cfg)
	dummy(main.library.rom_path(SHA), 0x200, 9)
	main.selected_rom = SHA
	main._fill_roms()
	await process_frame
	await present()
	await waiting()
	await absent()
	await moved()
	await version()
	await other_game()
	await partners()
	await left_open() # the last two start a game
	await no_room()
	main.queue_free()
	await process_frame


# ---- the pieces ----

func run_until(hosts: Array, until: Callable, ms := 9000) -> bool:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		for h in hosts:
			h.poll()
		if until.call():
			return true
		await process_frame
	return until.call()


func deaf_port() -> int:
	var u := PacketPeerUDP.new()
	u.bind(0, "127.0.0.1")
	var p := u.get_local_port()
	u.close()
	return p


# A host in its game, whose beacon answers for `pair`; `word`: it asks for the find word (a player was removed)
func a_host(pair := PAIR, word := "") -> Lan.Host:
	var host := Lan.Host.new()
	await run_until([host], func(): return host.game.room != "")
	host.beacon.pair_lookup = func(p: String) -> Dictionary:
		if p != pair:
			return {}
		var a := {"room": host.game.room, "key": host.relay.room_key(host.game.room), "name": "Ana", "game": SHA}
		if word != "":
			a["find"] = word
		return a
	return host


# A game joined once in save file `slot`: there is no joint save yet, only what the join wrote
func joined(slot: int, partner: String, pair: String, addr: String) -> void:
	var store: SlotStore = main._slot_store()
	store.create(SHA, SlotStore.KIND_TOGETHER, slot, {}, {}, main.cfg)
	store.update(SHA, slot, {"role": "guest", "partner": partner, "pair": pair, "addr": addr, "played": 100 + slot}, main.cfg)


# What game_flow.gd does when the partner is in the room
func met(slot: int) -> void:
	main.playing_local = true
	main.server_text = "127.0.0.1:7777"
	main.settings.bind_slot(main._slot_store(), SHA, slot, SlotStore.KIND_TOGETHER, main.cfg)
	main.playing_slot = slot
	main.tracked_room = ""
	main.had_partner = false
	main._on_status({"in_room": true, "room": "ABCD", "partner": true})
	main.playing_local = false
	main.playing_slot = 0
	main.settings.unbind(main.cfg)


func clean() -> void:
	main.friends.list = []
	for n in range(1, 7):
		main._slot_store().delete(SHA, n, main.cfg)
	played = []


func row_of(partner: String) -> int:
	for i in main.friends.list.size():
		if str(main.friends.list[i].name) == partner:
			return i
	return -1


# Presses Play again of friends row `i` and returns the screen that opened, pointed at this check's ports (null when it is another screen)
func again(i: int, host: Lan.Host, udp: int) -> LocalGame:
	main._play_again(i)
	await process_frame
	var s: Variant = main.join_screen
	if not is_instance_valid(s) or not s.continue_guest:
		return null
	for c: Dictionary in s.play.get_connections():
		s.play.disconnect(c.callable)
	s.play.connect(func(server: String, room: String): played.append([server, room]))
	s.poll_s = 0.1
	s.reach_timeout_ms = 1500
	s.find_limit_s = 6.0
	s.join_port = host.relay.port() if host != null else deaf_port()
	s.find_port = udp
	s.find_to = PackedStringArray(["127.0.0.1"])
	s.ifaces_of = func() -> Array: return [HOME, VPN]
	s._cont._begin_continue()
	return s


func shut(s: Variant) -> void:
	if is_instance_valid(s):
		s.queue_free()
	if is_instance_valid(main.slots_screen):
		main.slots_screen.closed.emit()
	for ch in main.get_children():
		if ch is LocalGame:
			ch.queue_free()
	main.join_screen = null
	main.lobby.show()
	clear_dialogs()
	await process_frame


func at(host: Lan.Host) -> String:
	return "127.0.0.1:%d" % host.relay.port()


# ---- the cases ----

func present() -> void:
	clean()
	var host := await a_host()
	joined(1, "Ana", PAIR, at(host))
	met(1)
	var s := await again(0, host, host.beacon.port())
	check("looks_for_the_partner_at_once", s != null, "slot list open: %s" % is_instance_valid(main.slots_screen))
	if s != null:
		check("present_goes_straight_in", await run_until([host], func(): return played.size() == 1), "%s | %s" % [s.wait_title.text, s.wait_note.text])
		check("present_enters_that_room", played.size() == 1 and played[0][0] == at(host) and str(played[0][1]).begins_with(host.game.room), str(played))
	await shut(s)
	played = []
	s = await again(0, host, deaf_port()) # no broadcast on a virtual network: the last address is all there is
	if s != null:
		check("last_address_goes_straight_in", await run_until([host], func(): return played.size() == 1), "%s | %s" % [s.wait_title.text, s.wait_note.text])
	await shut(s)
	# the card's own Continue keeps its button: only Play again goes in by itself
	main.games_ctl._continue_together(SHA, 1)
	await process_frame
	var c: LocalGame = main.join_screen
	check("continue_keeps_its_button", not c.continue_plan.has("straight"), str(c.continue_plan))
	await shut(c)
	host.stop()


# The room is there, the host's game is not in it: no way in before the host
func waiting() -> void:
	clean()
	var host := await a_host()
	joined(1, "Ana", PAIR, at(host))
	met(1)
	var room: String = host.game.room
	host.relay.keep_room(room)
	host.game.drop()
	var keep := {"room": room, "key": host.relay.room_key(room), "name": "Ana", "game": SHA}
	host.beacon.pair_lookup = func(p: String) -> Dictionary: return keep if p == PAIR else {}
	var s := await again(0, host, host.beacon.port())
	if s != null:
		await run_until([host], func(): return not played.is_empty(), 2500)
		check("nobody_goes_in_before_the_host", played.is_empty() and s.waiting, "%s %s" % [played, s.wait_title.text])
	await shut(s)
	host.stop()


func absent() -> void:
	clean()
	var host := await a_host()
	var port: int = host.relay.port()
	joined(1, "Ana", PAIR, "100.64.0.9:%d" % port)
	met(1)
	var before := JSON.stringify(main._slot_store().get_slot(SHA, 1, main.cfg))
	var s := await again(0, null, deaf_port())
	if s != null:
		s.find_limit_s = 2.0
		check("absent_is_said", await run_until([], func(): return s.look_again.visible, 6000) and s.wait_title.text.begins_with("No answer"), s.wait_title.text)
		check("absent_keeps_the_code_way", s.code_button.visible)
		check("absent_loses_nothing", played.is_empty() and JSON.stringify(main._slot_store().get_slot(SHA, 1, main.cfg)) == before and main.friends.list.size() == 1)
		s.find_port = host.beacon.port()
		s.join_port = port
		s.look_again.pressed.emit()
		check("try_again_goes_straight_in", await run_until([host], func(): return played.size() == 1), "%s | %s" % [s.wait_title.text, s.wait_note.text])
	await shut(s)
	host.stop()


func moved() -> void:
	clean()
	var host := await a_host()
	joined(1, "Ana", PAIR, "100.64.0.9:%d" % host.relay.port())
	met(1)
	var s := await again(0, host, host.beacon.port())
	if s != null:
		check("found_at_its_new_address", await run_until([host], func(): return played.size() == 1) and played[0][0] == at(host), "%s %s" % [played, s.wait_title.text])
	await shut(s)
	played = []
	s = await again(0, host, deaf_port())
	if s != null:
		s.find_limit_s = 2.0
		var field := func() -> LineEdit: return s.find_child("new_address", true, false) as LineEdit
		check("asks_for_the_new_address", await run_until([host], func(): return field.call() != null and field.call().is_visible_in_tree(), 6000) and s.fail.text().contains("address has changed"), s.fail.text())
		if field.call() != null:
			s.find_limit_s = 6.0
			field.call().text = at(host)
			field.call().text_submitted.emit(field.call().text)
			check("the_new_address_goes_straight_in", await run_until([host], func(): return played.size() == 1), "%s | %s" % [s.wait_title.text, s.wait_note.text])
	await shut(s)
	host.stop()


# An app from before the pair question, at the partner's last address on the same Wi-Fi
func version() -> void:
	clean()
	var old := TCPServer.new()
	old.listen(0, "127.0.0.1")
	joined(1, "Ana", PAIR, "127.0.0.1:%d" % old.get_local_port())
	met(1)
	var s := await again(0, null, deaf_port())
	if s != null:
		var lines: Array[StreamPeerTCP] = []
		check("an_older_app_is_said", await run_until([], func():
			if old.is_connection_available():
				lines.append(old.take_connection())
				lines[-1].put_data('{"t":"error","code":"not_in_room","msg":"join a room first"}\n'.to_utf8_buffer())
			return s.wait_title.text.contains("older version"), 8000), "%s | %s" % [s.wait_title.text, s.fail.text()])
		check("older_app_keeps_the_ways_on", s.look_again.visible and s.code_button.visible and played.is_empty())
	old.stop()
	await shut(s)


func other_game() -> void:
	clean()
	var host := await a_host(PAIR_B)
	joined(1, "Ana", PAIR, at(host))
	met(1)
	var s := await again(0, host, deaf_port())
	if s != null:
		check("another_game_is_said", await run_until([host], func(): return s.look_again.visible) and s.wait_title.text == "That device is not hosting this saved game", "%s | %s" % [s.wait_title.text, s.fail.text()])
		check("another_game_is_not_entered", played.is_empty())
	await shut(s)
	host.stop()
	host = await a_host(PAIR, "9f8e7d6c") # this player was removed from the game: the pair alone opens nothing
	s = await again(0, host, host.beacon.port())
	if s != null:
		s.find_limit_s = 3.0
		await run_until([host], func(): return s.look_again.visible or not played.is_empty())
		check("a_removed_player_stays_out", played.is_empty() and s.look_again.visible, str(played))
	await shut(s)
	host.stop()


func partners() -> void:
	clean()
	joined(1, "Ana", PAIR, "100.64.0.9:7777")
	joined(3, "Bob", PAIR_B, "100.64.0.10:7777")
	met(1)
	met(3)
	var names: Array = main.friends.list.map(func(f: Dictionary) -> String: return str(f.name))
	check("each_partner_has_a_row", names == ["Bob", "Ana"], str(names))
	for want: Array in [["Ana", PAIR], ["Bob", PAIR_B]]:
		var i := row_of(want[0])
		var s: LocalGame = await again(i, null, deaf_port()) if i >= 0 else null
		check("row_of_%s_looks_for_its_own_game" % want[0].to_lower(), s != null and str(s.continue_plan.get("pair", "")) == want[1], str(s.continue_plan if s != null else {}))
		await shut(s)
	met(1)
	check("meeting_again_adds_no_row", main.friends.list.size() == 2 and str(main.friends.list[0].name) == "Ana", str(main.friends.list))
	# a list written before partners had rows of their own: its one row takes the pair, and is not doubled
	main.friends.list = [{"name": "Sis", "server": "", "room": "", "last": "x", "local": true}]
	met(1)
	check("an_older_row_is_kept", main.friends.list.size() == 1 and str(main.friends.list[0].name) == "Sis" and str(main.friends.list[0].get("pair", "")) == PAIR, str(main.friends.list))


# two_players.gd starts the second seat's game with no press of that player, who may be answering a question about a partner
func left_open() -> void:
	var dialogs := load("res://choice_dialog.gd")
	var about_partner := func() -> Array:
		return dialogs.pending().filter(func(d: Control) -> bool: return d.opts.get("name") in ["partner_menu", "forget_dialog"])
	var rom := PackedByteArray() # one the core can start: an ARM branch to itself
	rom.resize(0x1000000)
	rom.encode_u32(0, 0xEA00002E)
	rom[0xB2] = 0x96
	rom.encode_u32(0xC0, 0xEAFFFFFE)
	put(main.library.rom_path(SHA), rom)
	for ask in [main.play_ctl._partner_menu, main.play_ctl._confirm_forget]:
		clean()
		joined(1, "Ana", PAIR, "127.0.0.1:1")
		met(1)
		ask.call(0)
		await process_frame
		check("question_is_up", about_partner.call().size() == 1, str(dialogs.pending().size()))
		main._play("", "127.0.0.1:%d" % deaf_port(), true, true)
		for i in 5:
			await process_frame
		check("game_started", main.core != null and not is_instance_valid(main.lobby))
		check("question_goes_with_the_lobby", about_partner.call().is_empty())
		main.play_ctl._fill_friends() # an answer that refills the list after the lobby is gone (unblocking): it used to crash
		check("refill_without_a_lobby_is_nothing", true)
		clear_dialogs()
		main.flow_ctl._quit_to_lobby()
		for i in 5:
			await process_frame
		check("back_in_the_lobby", main.core == null and is_instance_valid(main.lobby))


# Continue on Ana's card with the disk full; Luis's game was played later. After left_open, whose ROM the core can start.
func no_room() -> void:
	clean()
	joined(1, "Ana", PAIR, "127.0.0.1:1")
	joined(2, "Luis", PAIR_B, "127.0.0.1:2")
	var addr := "127.0.0.1:%d" % deaf_port()
	block_saves(true)
	main.slot_pick = 1
	main._play("", addr, true)
	await process_frame
	check("no_room_is_said", ChoiceDialog.current(main) != null and main.core == null)
	block_saves(false)
	button(ChoiceDialog.current(main), "Try again").pressed.emit()
	for i in 5:
		await process_frame
	check("try_again_starts_the_picked_game", main.core != null and main.playing_slot == 1, "slot %d" % main.playing_slot)
	clear_dialogs()
	main.flow_ctl._quit_to_lobby()
	for i in 5:
		await process_frame
	# a game a wizard has just made: its place stays while the notice is up, and is free again if the player gives up
	clean()
	main._slot_store().create(SHA, SlotStore.KIND_TOGETHER, 3, {}, {}, main.cfg)
	main._slot_store().update(SHA, 3, {"provisional": true}, main.cfg)
	block_saves(true)
	main.slot_pick = 3
	main._play("", addr, true)
	await process_frame
	check("no_room_keeps_the_new_game", not main._slot_store().get_slot(SHA, 3, main.cfg).is_empty())
	button(ChoiceDialog.current(main), "Cancel").pressed.emit()
	await process_frame
	check("giving_up_frees_the_new_game", main._slot_store().get_slot(SHA, 3, main.cfg).is_empty() and main.slot_pick == 0)
	block_saves(false)


# A folder where can_write (portal.gd) puts its probe: nothing can be written
func block_saves(on: bool) -> void:
	var probe: String = ProjectSettings.globalize_path(main.library.saves_dir).path_join(".room.tmp")
	if on:
		DirAccess.make_dir_recursive_absolute(probe.path_join("x"))
	else:
		DirAccess.remove_absolute(probe.path_join("x"))
		DirAccess.remove_absolute(probe)
