# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/ui/ui_base.gd"

const Lan := preload("res://tests/check_lan_join.gd")

const PAIR := "0a1b2c3d"


func _initialize() -> void:
	Lang.set_code("en")
	_run()


func check(name: String, cond: bool, detail := "") -> void:
	print("LANRETURN %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


# A game of this device or the partner's: joins a room and remembers what the relay told it
class Game extends RefCounted:
	var peer := StreamPeerTCP.new()
	var buf := ""
	var got: Array = []
	var _join := ""

	func _init(port: int, room: String) -> void:
		_join = JSON.stringify({"t": "join", "room": room}) + "\n"
		peer.connect_to_host("127.0.0.1", port)

	func poll() -> void:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		if _join != "":
			peer.put_data(_join.to_utf8_buffer())
			_join = ""
		var n := peer.get_available_bytes()
		if n > 0:
			buf += peer.get_utf8_string(n)
		while buf.find("\n") >= 0:
			var j: Variant = JSON.parse_string(buf.substr(0, buf.find("\n")))
			if j is Dictionary:
				got.append(j)
			buf = buf.substr(buf.find("\n") + 1)

	func first(t: String) -> Dictionary:
		for m in got:
			if str(m.get("t")) == t:
				return m
		return {}

	func drop() -> void:
		peer.disconnect_from_host()


var main: Node
var games: Array = []


func spin_games(ms: int, until := Callable()) -> void:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		for g in games:
			g.poll()
		await process_frame
		if until.is_valid() and until.call():
			return


func boot() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	Tutorial.mark_seen(main.cfg)


# The app is closed: its sockets and everything it held in memory go
func close_app() -> void:
	main.relay.stop()
	if main.beacon != null:
		main.beacon.stop()
	main.queue_free()
	await process_frame
	await process_frame


# Continue on the hosted game: the host's screen with its room
func host_screen() -> Node:
	main._open_local(true, {"role": "host", "partner": "Ana", "pair": PAIR, "addr": "", "hotspot": false})
	var s: Node = null
	for c in main.get_children():
		if c.get_script() == LocalGame and not c.is_queued_for_deletion():
			s = c
	await spin_games(3000, func(): return s.room_code != "")
	return s


func play(s: Node) -> String: # Start the game, without a ROM: the screen goes and the stand-in joins the room it showed
	var code: String = s.room_code
	s._started = true
	s.queue_free()
	main.lobby.show()
	await process_frame
	return code


func join(room: String) -> Game:
	var g := Game.new(main.relay.port(), room)
	games.append(g)
	await spin_games(3000, func(): return not g.first("joined").is_empty() or not g.first("error").is_empty())
	return g


func leave(g: Game) -> void:
	g.drop()
	games.erase(g)
	await spin_games(300)


func lookup() -> Dictionary: # what the partner's Continue is told: the beacon's answer for the pair
	return main.beacon.pair_lookup.call(PAIR)


func _run() -> void:
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_lan_return: set COOP_PORTAL_CFG to a scratch file")
		quit(2)
		return
	await boot()
	var s := await host_screen()
	var code := await play(s)
	var key: String = main.relay.room_key(code)
	var host := await join(code)
	var guest := await join(code + "~" + key)
	check("both_in_the_room", host.first("joined").get("host") == true and guest.first("joined").get("peer") == true, str(host.got, guest.got))

	# 1 and 4: the guest quits to the menu, or its app is closed, and comes back while the host plays on
	await leave(guest)
	var at := lookup()
	check("guest_returns_to_the_same_room", at.get("room") == code and at.get("key") == key, str(at))
	guest = await join(code + "~" + key)
	check("guest_is_back_beside_the_host", guest.first("joined").get("peer") == true and guest.first("joined").get("host") == false, str(guest.got))

	# 2: the host quits to the menu, app still open, and chooses Continue again
	await leave(host)
	guest.got.clear()
	s = await host_screen()
	check("host_keeps_the_code", s.room_code == code, "%s then %s" % [code, s.room_code])
	check("host_keeps_the_secret", main.relay.room_key(s.room_code) == key)
	s._back() # looks at the screen and leaves it: the partner's room must stay findable
	await process_frame
	check("backing_out_keeps_the_partners_room", main.relay.has_room(code) and lookup().get("room") == code, str(lookup()))
	s = await host_screen()
	var again := await play(s)
	host = await join(again)
	await spin_games(1000, func(): return not guest.first("peer_joined").is_empty())
	check("host_finds_the_partner_still_there", host.first("joined").get("peer") == true and not guest.first("peer_joined").is_empty(), str(host.got, guest.got))
	check("host_is_still_the_host", host.first("joined").get("host") == true, str(host.got))

	# both quit to the menu, the host's app stays open, and the host comes back first
	await leave(guest)
	await leave(host)
	s = await host_screen()
	check("an_emptied_room_keeps_its_code", s.room_code == code, "%s then %s" % [code, s.room_code])
	s._back()
	await process_frame
	check("backing_out_of_an_emptied_room_keeps_it", main.relay.has_room(code))

	# 3 and 5: the host's app is closed and opened again: a new relay, so a new code; the pair id still finds it
	await close_app()
	games.clear()
	await boot()
	s = await host_screen()
	check("a_new_app_has_a_new_code", s.room_code != "" and s.room_code != code, "%s then %s" % [code, s.room_code])
	var fresh := await play(s)
	check("the_pair_finds_the_new_room", lookup().get("room") == fresh, str(lookup()))
	var old := await join(code + "~" + key)
	check("the_old_code_is_gone", old.first("error").get("code") in ["no_such_room", "bad_key"], str(old.got))

	# a room the host only showed and left is freed, as before
	await close_app()
	games.clear()
	await boot()
	s = await host_screen()
	var shown: String = s.room_code
	s._back()
	await process_frame
	check("an_unused_room_is_freed", not main.relay.has_room(shown) and lookup().is_empty(), str(lookup()))
	await close_app()

	print("LANRETURN done failed=%d" % failed)
	quit(failed)
