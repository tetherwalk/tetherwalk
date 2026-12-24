# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Relay := preload("res://relay.gd")
const LanBeacon := preload("res://lan_beacon.gd")
const LocalGame := preload("res://local_game.gd")
const JoinGame := preload("res://join_game.gd")
const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")
const Lang := preload("res://lang.gd")

const EMERALD := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
const EMERALD_DE := "61c2eb2b380b1a75f0c94b767a2d4c26cd7ce4e3"

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("RARE %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func seen(who: String, s: LocalGame) -> void:
	print("SEEN %s | %s | %s | button=%s" % [who, s.wait_title.text if s.wait_box.visible else "(cards)", s.wait_note.text if s.wait_box.visible else s.join_status.text, s.join_game.visible])


# A game: a client of the relay, from its own address, that pings as the Lua client does
class Game extends RefCounted:
	var peer := StreamPeerTCP.new()
	var msgs: Array = []
	var hello: Dictionary
	var sent := false
	var buf := ""
	var pinging := true
	var _pinged := 0

	func _init(port: int, p_hello: Dictionary, from := "127.0.0.1") -> void:
		hello = p_hello
		if from != "127.0.0.1":
			peer.bind(0, from)
		peer.connect_to_host("127.0.0.1", port)

	func poll() -> void:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		if not sent:
			peer.put_data((JSON.stringify(hello) + "\n").to_utf8_buffer())
			sent = true
		if pinging and Time.get_ticks_msec() - _pinged > 200:
			_pinged = Time.get_ticks_msec()
			peer.put_data('{"t":"ping"}\n'.to_utf8_buffer())
		var n := peer.get_available_bytes()
		if n > 0:
			buf += peer.get_utf8_string(n)
		while buf.find("\n") >= 0:
			var j := JSON.new()
			if j.parse(buf.substr(0, buf.find("\n"))) == OK and j.data is Dictionary and j.data.get("t") != "pong":
				msgs.append(j.data)
			buf = buf.substr(buf.find("\n") + 1)

	func says(t: String) -> Dictionary:
		for m: Dictionary in msgs:
			if m.get("t") == t:
				return m
		return {}

	func drop() -> void:
		peer.disconnect_from_host()


# The host device: relay, the room of its Host button, its beacon, and its game once it starts
class Host extends RefCounted:
	var relay := Relay.new()
	var beacon := LanBeacon.new()
	var room := ""
	var game: Game

	func _init(start_game := true) -> void:
		relay.single_room_join = true
		relay.listen(0, "127.0.0.1")
		room = relay.reserve_room()
		beacon.lookup = func(code: String) -> Dictionary: return {"key": relay.room_key(room), "game": EMERALD, "name": "Host"} if code == room else {}
		beacon.listen(0, relay.port(), "127.0.0.1", false)
		if start_game:
			start()

	func start() -> void:
		game = Game.new(relay.port(), {"t": "join", "room": room, "v": 3})

	func poll() -> void:
		relay.poll()
		beacon.poll()
		if game != null:
			game.poll()

	func stop() -> void: # the app is closed: every connection and both sockets go
		if game != null:
			game.drop()
		beacon.stop()
		relay.stop()


var things: Array = [] # what is polled while waiting: hosts and games


func pump(until: Callable, ms := 6000) -> bool:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		for h in things:
			h.poll()
		if until.call():
			return true
		await process_frame
	return until.call()


func rest(ms: int) -> void:
	await pump(func(): return false, ms)


func joiner(host: Host, played: Array, join_only := true) -> LocalGame:
	var s := LocalGame.new()
	s.join_only = join_only
	s.poll_s = 0.1
	s.reach_timeout_ms = 500
	s.find_limit_s = 1.5
	s.wait_limit_s = 3.0
	s.join_port = host.relay.port()
	s.find_port = host.beacon.port()
	s.find_to = PackedStringArray(["127.0.0.1"])
	s.play.connect(func(server: String, room: String): played.append([server, room]))
	s.setup(func(): return "", func(_i): pass, "", null)
	root.add_child(s)
	return s


func type_code(s: LocalGame, code: String) -> void:
	s.room_edit.text = code
	if s.join_only:
		s._search_code(code)


# The app as main.gd wires it: the game a host names is made ready at once
func ready_at_once(_info: Dictionary, then: Callable) -> void:
	then.call()


func _initialize() -> void:
	Lang.set_code("en")
	await _run()
	print("RARE done failed=%d" % failed)
	quit(failed)


func _run() -> void:
	await closes_while_searching()
	await closes_after_the_code_was_found()
	await closes_before_start()
	await closes_with_the_button_showing()
	await two_at_once()
	await whose_name_is_kept()
	await a_third_device()
	await a_silent_partner()
	saves()
	await continue_of_another_pair()
	await host_at_a_new_address()


func end(all: Array) -> void:
	for x in all:
		if x is Node:
			x.queue_free()
		else:
			x.stop() if x is Host else x.drop()
	things.clear()


# 1a. The host's app closes while the code is being looked for
func closes_while_searching() -> void:
	var host := Host.new()
	var played: Array = []
	var s := joiner(host, played)
	await process_frame
	var code := host.room
	type_code(s, code)
	host.stop()
	ok("search_ends", await pump(func(): return not s.searching, 8000))
	seen("1a search", s)
	ok("search_says_no_game", s.wait_title.text == "No game with the code %s" % code and s.look_again.visible and played.is_empty(), s.wait_title.text)
	s._cancel_wait()
	ok("search_cancel_gives_the_code_field_back", s.main_box.visible and not s.wait_box.visible and s.room_edit.is_visible_in_tree())
	var again := Host.new() # opened again: another code, maybe other ports
	things.append(again)
	s.join_port = again.relay.port()
	s.find_port = again.beacon.port()
	s.prepare_join = ready_at_once
	type_code(s, again.room)
	ok("search_next_code_is_found", await pump(func(): return s.host_ready or not played.is_empty(), 8000), s.wait_title.text)
	end([s, again])


# 1b. The beacon answered, and the app closes while the joining device is still getting the game ready
func closes_after_the_code_was_found() -> void:
	var host := Host.new()
	things.append(host)
	var played: Array = []
	var s := joiner(host, played)
	await process_frame
	var held: Array = []
	s.prepare_join = func(_info: Dictionary, then: Callable): held.append(then)
	type_code(s, host.room)
	ok("found_before_it_closes", await pump(func(): return not held.is_empty(), 8000))
	host.stop()
	things.clear()
	held[0].call()
	await rest(1500)
	seen("1b found, waiting", s)
	ok("found_then_closed_says_it_is_looking", s.waiting and not s.host_ready and s.wait_note.text.begins_with("Looking for the host at"), s.wait_note.text)
	await rest(3000)
	seen("1b gave up", s)
	ok("found_then_closed_gives_up", s.wait_title.text == "The host's device did not answer" and s.look_again.visible and played.is_empty(), s.wait_title.text)
	s._cancel_wait()
	ok("found_then_closed_cancel", s.main_box.visible and not s.waiting)
	for d in root.find_children("*", "", true, false):
		if str(d.name) == "D29":
			d.queue_free()
	end([s])


# 1c. The host's game is not started yet (waiting for Start) and the app closes
func closes_before_start() -> void:
	var host := Host.new(false)
	things.append(host)
	var played: Array = []
	var s := joiner(host, played)
	await process_frame
	s.prepare_join = ready_at_once
	type_code(s, host.room)
	await rest(1200)
	seen("1c before start", s)
	ok("before_start_waits", s.waiting and not s.host_ready and played.is_empty() and s.wait_title.text.begins_with("Waiting for"), s.wait_title.text)
	host.stop()
	things.clear()
	await rest(3500)
	seen("1c closed", s)
	ok("before_start_closed_gives_up", s.wait_title.text == "The host's device did not answer" and s.look_again.visible and played.is_empty(), s.wait_title.text)
	s._cancel_wait()
	ok("before_start_closed_cancel", s.main_box.visible and not s.waiting)
	end([s])


# 1d. "Your partner is in the game" with the Join game button (the Local game page, Continue), then the host's app closes
func closes_with_the_button_showing() -> void:
	var host := Host.new()
	things.append(host)
	var played: Array = []
	var s := joiner(host, played, false)
	await process_frame
	s.server_edit.text = "127.0.0.1:%d" % host.relay.port()
	s.room_edit.text = host.room
	s._join_typed()
	ok("button_shows", await pump(func(): return s.host_ready, 8000), s.wait_note.text)
	host.stop()
	things.clear()
	await rest(3500) # the player looks away for a moment
	s.join_game.pressed.emit()
	await rest(1500)
	seen("1d pressed after close", s)
	ok("closed_host_is_not_entered", played.is_empty(), str(played))
	ok("closed_host_is_not_announced", s.wait_title.text != "Your partner is in the game" and not s.join_game.visible, s.wait_title.text)
	var again := Host.new()
	things.append(again)
	s._cancel_wait()
	s.server_edit.text = "127.0.0.1:%d" % again.relay.port()
	s.join_port = again.relay.port()
	s.find_port = again.beacon.port()
	s.room_edit.text = again.room
	s._join_typed()
	ok("button_again_after_reopen", await pump(func(): return s.host_ready, 8000), s.wait_note.text)
	await rest(3500)
	s.join_game.pressed.emit()
	ok("late_press_still_enters", await pump(func(): return played.size() == 1, 4000), s.wait_note.text)
	end([s, again])


# 2. Two devices type the same code at the same moment
func two_at_once() -> void:
	var host := Host.new()
	things.append(host)
	var played_a: Array = []
	var played_b: Array = []
	var a := joiner(host, played_a)
	var b := joiner(host, played_b)
	a.my_name = "Ann"
	b.my_name = "Bob"
	a.prepare_join = ready_at_once
	b.prepare_join = ready_at_once
	await process_frame
	type_code(a, host.room)
	type_code(b, host.room)
	ok("both_look_and_go_in", await pump(func(): return played_a.size() == 1 and played_b.size() == 1, 8000), str([played_a, played_b]))
	var ga := Game.new(host.relay.port(), {"t": "join", "room": played_a[0][1], "v": 3}, "127.0.0.2")
	var gb := Game.new(host.relay.port(), {"t": "join", "room": played_b[0][1], "v": 3}, "127.0.0.3")
	things.append_array([ga, gb])
	await rest(1500)
	var in_a := not ga.says("joined").is_empty()
	var in_b := not gb.says("joined").is_empty()
	ok("exactly_one_gets_the_seat", in_a != in_b, str([ga.msgs, gb.msgs]))
	var winner := ga if in_a else gb
	var loser := gb if in_a else ga
	ok("the_other_is_told_full", loser.says("error").get("code") == "room_full", str(loser.msgs))
	ok("the_first_is_not_dropped", winner.peer.get_status() == StreamPeerTCP.STATUS_CONNECTED and host.game.says("peer_left").is_empty()
		or host.relay.rooms[host.room].seats[1] != null, str(host.game.msgs))
	end([a, b, ga, gb, host])


# 2b. Both look at the free seat with their names, only one gets it: the host's save file names that one
func whose_name_is_kept() -> void:
	var host := Host.new()
	things.append(host)
	var room := "%s~%s" % [host.room, host.relay.room_key(host.room)]
	for who: Array in [["Ann", "127.0.0.2"], ["Bob", "127.0.0.3"]]:
		var look := Game.new(host.relay.port(), {"t": "join", "room": room, "name": who[0]}, who[1])
		things.append(look)
		await rest(400)
		look.drop()
		things.erase(look)
		await rest(400)
	var ann := Game.new(host.relay.port(), {"t": "join", "room": room, "v": 3}, "127.0.0.2")
	things.append(ann)
	await rest(600)
	var bob := Game.new(host.relay.port(), {"t": "join", "room": room, "v": 3}, "127.0.0.3")
	things.append(bob)
	await rest(600)
	ok("the_second_is_told_full", not ann.says("joined").is_empty() and bob.says("error").get("code") == "room_full", str([ann.msgs, bob.msgs]))
	ok("host_keeps_the_name_of_who_got_in", host.relay.guest_name(host.room) == "Ann", "Ann got in, the save would say %s" % host.relay.guest_name(host.room))
	end([ann, bob, host])


# 3. A third device while two play, and again after one leaves
func a_third_device() -> void:
	var host := Host.new()
	things.append(host)
	var key := host.relay.room_key(host.room)
	var first := Game.new(host.relay.port(), {"t": "join", "room": "%s~%s" % [host.room, key], "v": 3, "name": "Ann"}, "127.0.0.2")
	things.append(first)
	await rest(600)
	ok("second_player_is_in", not first.says("joined").is_empty(), str(first.msgs))
	var named := host.relay.guest_name(host.room)
	var played: Array = []
	var s := joiner(host, played)
	s.my_name = "Cy"
	s.wait_limit_s = 30.0
	s.prepare_join = ready_at_once
	await process_frame
	type_code(s, host.room)
	await rest(2500)
	seen("3 third device", s)
	ok("third_is_told_full", s.wait_note.text == "That game already has two players." and played.is_empty(), s.wait_note.text)
	s.wait_limit_s = 0.1
	ok("third_stops_waiting_with_look_again", await pump(func(): return s.look_again.visible, 4000), s.wait_note.text)
	seen("3 third device gave up", s)
	s.wait_limit_s = 30.0
	s._look_again()
	ok("third_drops_nobody", first.peer.get_status() == StreamPeerTCP.STATUS_CONNECTED and host.relay.rooms[host.room].seats[1] != null)
	ok("third_does_not_rename_the_partner", host.relay.guest_name(host.room) == named, "%s -> %s" % [named, host.relay.guest_name(host.room)])
	first.drop()
	things.erase(first)
	ok("third_gets_in_after_one_leaves", await pump(func(): return played.size() == 1, 6000), s.wait_note.text)
	end([s, host])


# 3b. The partner's device stays silent (app in the background) and a third one tries with the code
func a_silent_partner() -> void:
	var host := Host.new()
	things.append(host)
	host.relay.stale_ms = 1000
	var key := host.relay.room_key(host.room)
	var first := Game.new(host.relay.port(), {"t": "join", "room": "%s~%s" % [host.room, key], "v": 3}, "127.0.0.2")
	things.append(first)
	await rest(600)
	var vk := str(first.says("joined").get("vk", ""))
	first.pinging = false
	await rest(1600)
	var third := Game.new(host.relay.port(), {"t": "join", "room": "%s~%s" % [host.room, key], "v": 3}, "127.0.0.3")
	things.append(third)
	await rest(600)
	print("SEEN 3b silent partner | third got %s | first connection status %d" % [str(third.msgs.map(func(m): return m.get("t"))), first.peer.get_status()])
	var back := Game.new(host.relay.port(), {"t": "join", "room": host.room, "v": 3, "k": vk}, "127.0.0.2")
	things.append(back)
	await rest(600)
	ok("silent_partner_gets_its_seat_back", back.says("joined").get("host") == false, str(back.msgs))
	end([first, third, back, host])


# 5. The joiner's save files: another game, another language, a pair save made with somebody else
func saves() -> void:
	var lib := RomLibrary.new()
	var root_dir := OS.get_user_data_dir().path_join("rare")
	lib.dir = root_dir.path_join("roms")
	lib.saves_dir = root_dir.path_join("saves")
	lib.checkpoints_dir = root_dir.path_join("cps")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	var st := SlotStore.new(lib)
	var cfg := ConfigFile.new()
	var make := func(sha: String) -> Callable:
		return func(n: int, kind: String) -> String: return str(st.create(sha, kind, n, {}).get("error", ""))
	var bob := JoinGame.join(st, cfg, EMERALD, "Emerald", {"name": "Bob", "server": "10.0.0.2:7777", "pair": "aaaaaaaa"}, make.call(EMERALD))
	var before := str(st.get_slot(EMERALD, int(bob.slot), cfg))
	var german := JoinGame.join(st, cfg, EMERALD_DE, "Emerald DE", {"name": "Bob", "server": "10.0.0.2:7777", "pair": "aaaaaaaa"}, make.call(EMERALD_DE))
	ok("another_language_takes_its_own_save", not german.reused and str(st.get_slot(EMERALD, int(bob.slot), cfg)) == before, str(german))
	var ann := JoinGame.join(st, cfg, EMERALD, "Emerald", {"name": "Ann", "server": "10.0.0.3:7777", "pair": "bbbbbbbb"}, make.call(EMERALD))
	ok("another_partner_takes_a_new_save", not ann.reused and int(ann.slot) != int(bob.slot) and str(st.get_slot(EMERALD, int(bob.slot), cfg)) == before, str(ann))
	var nopair := JoinGame.join(st, cfg, EMERALD, "Emerald", {"name": "Bob", "server": "10.0.0.4:7777", "pair": ""}, make.call(EMERALD))
	ok("same_name_does_not_take_a_paired_save", not nopair.reused and str(st.get_slot(EMERALD, int(bob.slot), cfg)) == before, str(nopair))
	var told := " ".join(PackedStringArray(JoinGame.missing_steps(EMERALD_DE)))
	print("SEEN 5 missing language | %s" % told)
	ok("missing_language_is_named", told.contains("German"), told)


# 5b. Continue of a game saved with one partner, the code of a game with another is used
func continue_of_another_pair() -> void:
	var host := Host.new()
	things.append(host)
	var played: Array = []
	var s := joiner(host, played)
	await process_frame
	s.continue_guest = true
	s.continue_plan = {"pair": "aaaaaaaa", "partner": "Bob", "game": EMERALD, "addr": ""}
	var made: Array = []
	s.prepare_join = func(info: Dictionary, _then: Callable): made.append(info)
	s._proceed(JoinGame.found("127.0.0.1:%d" % host.relay.port(), host.room, "", "bbbbbbbb", "Ann", EMERALD))
	seen("5b other pair", s)
	ok("another_pair_is_refused_before_any_save", made.is_empty() and s.wait_title.text == "This code is for another game" and s.look_again.visible, s.wait_title.text)
	end([s, host])


# 6. Continue after the host's address changed: the old connection is left open and silent
func host_at_a_new_address() -> void:
	var host := Host.new()
	things.append(host)
	host.relay.stale_ms = 1500
	host.beacon.pair_lookup = func(_p: String) -> Dictionary: return {"key": host.relay.room_key(host.room), "room": host.room, "game": "", "name": "Host"}
	var old := Game.new(host.relay.port(), {"t": "join", "room": "%s~%s" % [host.room, host.relay.room_key(host.room)], "v": 3}, "127.0.0.2")
	things.append(old)
	await rest(600)
	old.pinging = false
	var played: Array = []
	var s := joiner(host, played)
	await process_frame
	s.continue_guest = true
	s.continue_plan = {"pair": "cccccccc", "partner": "Host", "game": "", "addr": "192.0.2.1:%d" % host.relay.port()}
	var made: Array = []
	s.prepare_join = func(info: Dictionary, then: Callable):
		made.append(info)
		then.call()
	s._cont._begin_continue()
	ok("continue_finds_the_new_address", await pump(func(): return not made.is_empty(), 5000) and str(made[0].server) == "127.0.0.1:%d" % host.relay.port(), str(made))
	await rest(200)
	seen("6 old connection still seated", s)
	ok("continue_becomes_ready", await pump(func(): return s.host_ready, 6000), s.wait_note.text)
	seen("6 after the silent seat is freed", s)
	s.join_game.pressed.emit()
	ok("continue_enters", await pump(func(): return played.size() == 1, 4000) and str(played[0][0]) == "127.0.0.1:%d" % host.relay.port(), str(played))
	end([s, old, host])
