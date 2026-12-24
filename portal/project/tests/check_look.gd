# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Relay := preload("res://relay.gd")
const LanBeacon := preload("res://lan_beacon.gd")
const LocalGame := preload("res://local_game.gd")
const Lang := preload("res://lang.gd")

var failed := 0
var things: Array = [] # what is polled while waiting: relays and games


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("LOOK %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


# A relay as the released versions have it: it does not know `look` (it answers it as any message of a connection in no room)
class OldRelay extends Relay:
	var looks := 0

	func _handle(c: Client, msg: Dictionary, text: String) -> void:
		if msg.t == "look" and c.room == "":
			looks += 1
			_fail(c, "not_in_room", "join a room first")
			msg["t"] = "unknown" # the alpha keeps the connection; this relay's reader would close one after a look
		else:
			super(c, msg, text)


class Game extends RefCounted:
	var peer := StreamPeerTCP.new()
	var msgs: Array = []
	var hello: Dictionary
	var sent := false
	var buf := ""

	func _init(port: int, p_hello: Dictionary) -> void:
		hello = p_hello
		peer.connect_to_host("127.0.0.1", port)

	func poll() -> void:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		if not sent:
			peer.put_data((JSON.stringify(hello) + "\n").to_utf8_buffer())
			sent = true
		var n := peer.get_available_bytes()
		if n > 0:
			buf += peer.get_utf8_string(n)
		while buf.find("\n") >= 0:
			var j := JSON.new()
			if j.parse(buf.substr(0, buf.find("\n"))) == OK and j.data is Dictionary:
				msgs.append(j.data)
			buf = buf.substr(buf.find("\n") + 1)

	func count(t: String) -> int:
		return msgs.filter(func(m: Dictionary) -> bool: return m.get("t") == t).size()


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


func _initialize() -> void:
	Lang.set_code("en")
	await one_join(Relay.new(), "new_relay")
	await one_join(OldRelay.new(), "old_relay")
	await host_page()
	print("LOOK done failed=%d" % failed)
	quit(failed)


# The guest waits for a host that has not started, the host starts, the guest goes in: the host's game hears of one join
func one_join(relay: Relay, tag: String) -> void:
	relay.single_room_join = true
	relay.listen(0, "127.0.0.1")
	var room := relay.reserve_room()
	var secret := "%s~%s" % [room, relay.room_key(room)]
	var beacon := LanBeacon.new()
	beacon.lookup = func(code: String) -> Dictionary: return {"key": relay.room_key(room), "game": "", "name": "Host"} if code == room else {}
	beacon.listen(0, relay.port(), "127.0.0.1", false)
	things = [relay, beacon]
	var played: Array = []
	var s := LocalGame.new()
	s.join_only = true
	s.my_name = "Ann"
	s.poll_s = 0.1
	s.reach_timeout_ms = 1000
	s.wait_limit_s = 30.0
	s.join_port = relay.port()
	s.find_port = beacon.port()
	s.find_to = PackedStringArray(["127.0.0.1"])
	s.play.connect(func(server: String, r: String): played.append([server, r]))
	s.setup(func(): return "", func(_i): pass, "", null)
	root.add_child(s)
	await process_frame
	s.room_edit.text = room
	s._search_code(room)
	await rest(1200)
	ok(tag + "_waits_for_the_host", played.is_empty() and not s.host_ready, str(s._last_look))
	if tag == "new_relay":
		ok(tag + "_looks_leave_the_seats_free", relay.rooms[room].seats == [null, null], str(relay.rooms[room].seats))
	var host := Game.new(relay.port(), {"t": "join", "room": room, "v": 3})
	things.append(host)
	var ready := await pump(func(): return s.host_ready, 6000)
	ok(tag + "_sees_the_host", ready, str(s._last_look))
	if ready and played.is_empty():
		s._press_join()
		await pump(func(): return not played.is_empty(), 3000)
	var guest := Game.new(relay.port(), {"t": "join", "room": secret, "v": 3})
	things.append(guest)
	await pump(func(): return guest.count("joined") > 0, 3000)
	await rest(500)
	ok(tag + "_guest_gets_in", guest.count("joined") == 1, str(guest.msgs))
	if tag == "new_relay": # an old relay is looked at with a join, as before
		ok(tag + "_host_hears_one_join", host.count("peer_joined") == 1 and host.count("peer_left") == 0, str(host.msgs))
	else:
		ok(tag + "_was_asked_with_a_look_first", int(relay.get("looks")) > 0)
	s.queue_free()
	host.peer.disconnect_from_host()
	guest.peer.disconnect_from_host()
	beacon.stop()
	relay.stop()
	things = []


func host_page() -> void:
	var relay := Relay.new()
	relay.single_room_join = true
	relay.loopback_is_local = false # the looks come from another device
	relay.listen(0, "127.0.0.1")
	things = [relay]
	var s := LocalGame.new()
	s.host_only = true
	s.setup(func(): return "", func(_i): pass, "", null)
	s.reserve_room = relay.reserve_room
	s.room_key_of = relay.room_key
	s.set("looker_of", func(code: String) -> Dictionary: return relay.call("looker", code))
	root.add_child(s)
	await process_frame
	s._show_room_host("", "", "127.0.0.1:%d" % relay.port())
	s.host_box.show()
	await process_frame
	var wait: Label = s.host_box.find_child("host_waiting", true, false)
	var start: Button = s.host_box.find_child("host_start", true, false)
	var idle := wait.text
	start.grab_focus()
	var secret := "%s~%s" % [s.room_code, relay.room_key(s.room_code)]

	var stranger := Game.new(relay.port(), {"t": "look", "room": s.room_code, "name": "Eve"})
	things.append(stranger)
	await rest(400)
	ok("page_ignores_a_look_without_the_secret", wait.text == idle, wait.text)
	var look := Game.new(relay.port(), {"t": "look", "room": secret, "name": " Ann\u0007  "})
	things.append(look)
	await pump(func(): return wait.text != idle, 2000)
	ok("page_says_ready", wait.text == "Ann is ready. Start the game.", wait.text)
	ok("page_keeps_the_focus", root.gui_get_focus_owner() == start, str(root.gui_get_focus_owner()))
	await pump(func(): return wait.text == idle, 8000)
	ok("page_goes_back_to_waiting", wait.text == idle, wait.text)
	var nameless := Game.new(relay.port(), {"t": "look", "room": secret})
	things.append(nameless)
	await pump(func(): return wait.text != idle, 2000)
	ok("page_says_ready_without_a_name", wait.text == "Your partner is ready. Start the game.", wait.text)

	s.continue_plan = {"partner": "Ann"}
	s._host._net = "Tailscale"
	s._show_room_host("", "", "100.64.0.1:7777")
	var how: Label = s.host_box.find_child("host_how", true, false)
	ok("virtual_network_says_nothing_of_home_wifi", not how.text.contains("home Wi-Fi"), how.text)
	s._host._net = ""
	s._show_room_host("", "", "192.168.1.2:7777")
	how = s.host_box.find_child("host_how", true, false)
	ok("same_wifi_keeps_its_sentence", how.text.contains("home Wi-Fi"), how.text)
	s.queue_free()
	relay.stop()
	things = []
