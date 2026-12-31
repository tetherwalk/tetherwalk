# SPDX-License-Identifier: GPL-3.0-or-later

# friend_waiting.gd against a stand-in server (no ROM, no scene): who is asked about and with what, how the answers are read, what an older
# server and a silent one give, and that nothing is asked with the online rooms off. Prints "FW name=ok|FAIL detail" and "FW done (N failed)".
extends SceneTree

const Waiting := preload("res://friend_waiting.gd")
const UiPrefs := preload("res://ui_prefs.gd")

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("FW %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	UiPrefs.cfg = ConfigFile.new()
	UiPrefs.path = ""
	_run()


func online_rooms(on: bool) -> void:
	UiPrefs.write_in("portal", "online_rooms", on)


func entry(server: String, secret: String, more := {}) -> Dictionary:
	var f := {"name": "A", "server": server, "room": "ABCD", "local": false}
	if secret != "":
		f["secret"] = secret
	f.merge(more, true)
	return f


# One ask against a server that answers each line with the next of `answers`: {waiting (the names), entries, asked, done}. `meanwhile` is
# called with the list once the first question has arrived, before it is answered.
func round_trip(answers: Array, list_of: Callable, limit_ms := 3000, meanwhile := Callable()) -> Dictionary:
	var server := TCPServer.new()
	server.listen(0, "127.0.0.1")
	var at := "127.0.0.1:%d" % server.get_local_port()
	var w := Waiting.new()
	w.limit_ms = limit_ms
	var friends: Array = list_of.call(at)
	w.start(at, friends)
	var peer: StreamPeerTCP = null
	var got := ""
	var asked: Array = []
	var t_end := Time.get_ticks_msec() + 6000
	while not w.done and Time.get_ticks_msec() < t_end:
		if peer == null and server.is_connection_available():
			peer = server.take_connection()
		if peer != null:
			peer.poll()
			if peer.get_available_bytes() > 0:
				got += peer.get_utf8_string(peer.get_available_bytes())
			while got.contains("\n"):
				asked.append(JSON.parse_string(got.get_slice("\n", 0)))
				got = got.substr(got.find("\n") + 1)
				if asked.size() == 1 and meanwhile.is_valid():
					meanwhile.call(friends)
				if not answers.is_empty():
					peer.put_data((str(answers.pop_front()) + "\n").to_utf8_buffer())
		w.poll()
		await process_frame
	server.stop()
	var names: Array = w.waiting.map(func(e: Variant) -> Variant: return e.name if e is Dictionary else e)
	return {"waiting": names, "entries": w.waiting, "friends": friends, "asked": asked, "done": w.done}


func _run() -> void:
	var list := func(at: String) -> Array: return [
		entry(at, "a".repeat(64), {"name": "One", "seat": 1, "vk": "seat-secret"}), entry(at, "", {"name": "NoKey"}),
		entry(at, "2".repeat(64), {"name": "Local", "local": true}), entry("tls://other.example", "3".repeat(64), {"name": "Elsewhere"}),
		entry(at, "4".repeat(64), {"name": "Gone", "gone": true}), entry(at, "B".repeat(64), {"name": "Two"})]
	var yes := '{"t":"waiting","here":true}'
	var no := '{"t":"waiting","here":false}'
	online_rooms(true)
	var r := await round_trip([no, yes], list)
	ok("asks_only_partners_with_a_key_there", r.asked == [
		{"t": "waiting", "have": "a".repeat(64).sha256_text(), "seat": 1.0, "sk": "seat-secret"},
		{"t": "waiting", "have": "b".repeat(64).sha256_text()}], str(r.asked))
	ok("sends_no_key", not str(r.asked).contains("a".repeat(64)) and not str(r.asked).to_lower().contains("b".repeat(64)), str(r.asked))
	ok("says_who_is_waiting", r.done and r.waiting == ["Two"] and is_same(r.entries[0], r.friends[5]), str(r.waiting))
	var reorder := func(friends: Array) -> void: friends.reverse()
	r = await round_trip([yes, no], list, 3000, reorder)
	ok("the_answer_follows_its_partner_when_the_list_moves", r.done and r.waiting == ["One"] and is_same(r.entries[0], r.friends[5]), str(r.waiting))
	r = await round_trip(['{"t":"error","code":"not_in_room"}', yes], list)
	ok("older_server_says_nothing", r.done and r.waiting.is_empty(), str(r.waiting))
	r = await round_trip([], list, 500)
	ok("silent_server_gives_up", r.done and r.waiting.is_empty(), str(r.waiting))
	var w := Waiting.new()
	w.start("127.0.0.1:9", [entry("127.0.0.1:9", "")])
	ok("nobody_to_ask_opens_nothing", w.done)
	online_rooms(false)
	r = await round_trip([yes, yes], list)
	ok("online_rooms_off_asks_nothing", r.done and r.asked.is_empty() and r.waiting.is_empty(), str(r.asked))
	print("FW done (%d failed)" % failed)
	quit(failed)
