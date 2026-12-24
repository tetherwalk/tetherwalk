# SPDX-License-Identifier: GPL-3.0-or-later

# The host's phone sleeps, or goes to another app, while the partner joins: run by portal/lan-join.test.mjs. A sleeping host is faked by a
# TCPServer that listens and is never asked (the system still accepts the connection) and by a beacon that is not polled.
# Everything stays on this machine's loopback. Prints "HOSTAWAY name=ok|FAIL detail" and "HOSTAWAY done failed=N".
extends SceneTree

const LocalGame := preload("res://local_game.gd")
const LanFind := preload("res://lan_find.gd")
const Portal := preload("res://portal.gd")
const VideoPrefs := preload("res://video_prefs.gd")
const Lang := preload("res://lang.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const InviteLink := preload("res://invite_link.gd")
const Lan := preload("res://tests/check_lan_join.gd")

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("HOSTAWAY %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	Lang.set_code("en")
	UiPrefs.load_from(ConfigFile.new()) # settings of its own, never written to a file
	await _run()
	print("HOSTAWAY done failed=%d" % failed)
	quit(failed)


func _run() -> void:
	await screen_stays_on()
	await silent_is_not_unreachable()
	await a_code_that_finds_nobody()
	await it_goes_on_by_itself()


func screen(join_only: bool, plugin: Object = null) -> LocalGame:
	var s := LocalGame.new()
	s.join_only = join_only
	s.find_port = 0
	s.setup(func(): return "", func(_i): pass, "", plugin)
	root.add_child(s)
	return s


func screen_stays_on() -> void:
	var minutes := 60 * 1000
	var s := screen(false, Lan.FakePlugin.new([]))
	await process_frame
	s._sync_screen(0)
	ok("screen_local_page_at_rest_may_sleep", not VideoPrefs.screen_wanted())
	s._on_hotspot_started("AndroidShare_4821", "not-a-secret")
	s._sync_screen(1000)
	ok("screen_held_while_hosting", VideoPrefs.screen_wanted())
	s._sync_screen(1000 + 14 * minutes)
	ok("screen_held_for_a_while", VideoPrefs.screen_wanted())
	s._sync_screen(1000 + 16 * minutes)
	ok("screen_let_go_after_15_minutes", not VideoPrefs.screen_wanted())
	s.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	s._sync_screen(1000 + 17 * minutes)
	ok("screen_counts_again_on_return", VideoPrefs.screen_wanted())
	VideoPrefs.set_value("keep_screen_on", false)
	s._sync_screen(1000 + 17 * minutes)
	ok("screen_obeys_the_setting", not VideoPrefs.screen_wanted())
	VideoPrefs.set_value("keep_screen_on", true)
	s._sync_screen(1000 + 17 * minutes)
	s.queue_free()
	await process_frame
	ok("screen_released_on_leaving_the_host_page", not VideoPrefs.screen_wanted())

	s = screen(true)
	await process_frame
	s.waiting = true
	s._sync_screen(0)
	ok("screen_held_while_the_joiner_waits", VideoPrefs.screen_wanted())
	s._cancel_wait()
	s._sync_screen(100)
	ok("screen_released_when_the_wait_ends", not VideoPrefs.screen_wanted())
	s.searching = true
	s._sync_screen(200)
	ok("screen_held_while_a_code_is_looked_for", VideoPrefs.screen_wanted())
	s.queue_free()
	await process_frame
	ok("screen_released_on_leaving_the_join_page", not VideoPrefs.screen_wanted())


# What a paused app looks like from outside: the port takes the connection and nobody ever answers it
func sleeping() -> TCPServer:
	var t := TCPServer.new()
	t.listen(0, "127.0.0.1")
	return t


func pump(until: Callable, ms := 9000) -> bool:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		if until.call():
			return true
		await process_frame
	return until.call()


func silent_is_not_unreachable() -> void:
	var host := sleeping()
	var probe := LocalGame.Probe.new("127.0.0.1", host.get_local_port(), "", 500)
	await pump(func():
		probe.poll()
		return not probe.result.is_empty())
	ok("quiet_look_says_so", probe.result.get("quiet") == true and probe.result.state == "unreachable", str(probe.result))
	ok("quiet_look_names_the_cause", str(probe.result.why).contains("leave it on the screen"), str(probe.result.why))
	var closed := TCPServer.new()
	closed.listen(0, "127.0.0.1")
	var port := closed.get_local_port()
	closed.stop()
	probe = LocalGame.Probe.new("127.0.0.1", port, "", 500)
	await pump(func():
		probe.poll()
		return not probe.result.is_empty())
	ok("no_listener_is_not_quiet", probe.result.state == "unreachable" and not probe.result.has("quiet"), str(probe.result))

	var find := LanFind.new(1, host.get_local_port(), PackedStringArray(), "AB12")
	find.direct = "127.0.0.1"
	await pump(func():
		find.poll()
		return find.tcp_state != "", 9000)
	ok("quiet_tcp_ask", find.tcp_state == "quiet", "tcp_state '%s'" % find.tcp_state)
	find.close()

	var why := Portal.far_fail("100.64.0.9", "quiet", [])
	ok("quiet_far_title", why.title == "The host's app is asleep" and str(why.steps[0]).contains("leave it on the screen") and why.steps.size() == 2, str(why))
	ok("quiet_far_pair_too", Portal.far_fail("100.64.0.9", "quiet", [], true).title == why.title)
	var gave := LocalGame.give_up("unreachable", true, false, true)
	ok("quiet_give_up_first_step", gave.title == why.title and gave.steps[0] == why.steps[0] and gave.steps.size() == 3, str(gave))

	var s := screen(true)
	await process_frame
	s.reach_timeout_ms = 500
	s.wait_limit_s = 1.5
	s.join_port = host.get_local_port()
	s._join("127.0.0.1:%d" % host.get_local_port(), "")
	await pump(func(): return s.look_again.visible)
	ok("quiet_card_gives_up_saying_why", s.wait_title.text == "The host's app is asleep" and s.fail.text().contains("leave it on the screen"), "%s | %s" % [s.wait_title.text, s.fail.text()])
	s.queue_free()
	await process_frame
	host.stop()


# A code search with nobody listening on this machine's loopback
func nobody_has(code: String) -> LocalGame:
	var s := screen(true)
	await process_frame
	var free := PacketPeerUDP.new()
	free.bind(0, "127.0.0.1")
	s.find_port = free.get_local_port()
	free.close()
	s.find_to = PackedStringArray(["127.0.0.1"])
	s.find_limit_s = 0.5
	s.ifaces_of = func(): return []
	s._search_code(code)
	await pump(func(): return not s.searching)
	return s


func a_code_that_finds_nobody() -> void:
	var s := await nobody_has("AB12")
	var text: String = s.fail.text()
	ok("first_step_covers_both_causes", text.contains("A new game, or reopening the app, makes a new code") and text.contains("leave it on the screen"), text)
	s.queue_free()
	await process_frame


# A joiner whose search for the host's code has just found nobody: the host is there, but its phone is not running the app
func gave_up_on(host: Lan.Host, code: String) -> LocalGame:
	var s := screen(true)
	await process_frame
	s.join_port = host.relay.port()
	s.find_port = host.beacon.port()
	s.find_to = PackedStringArray(["127.0.0.1"])
	s.find_limit_s = 0.5
	s.poll_s = 0.1
	s.ifaces_of = func(): return []
	s._search_code(code)
	await pump(func(): return not s.searching)
	# what reached the sleeping phone meanwhile is thrown away, so only an ask sent from now on can find it
	while host.beacon._udp.get_available_packet_count() > 0:
		host.beacon._udp.get_packet()
	return s


# The host's game is made and has its code, before the phone goes to another app
func made(host: Lan.Host) -> String:
	await pump(func():
		host.poll()
		return host.game.room != "")
	var room: String = host.game.room
	host.beacon.lookup = func(code: String) -> Dictionary: return {"game": "", "name": "Ana"} if code == room else {}
	return room


func wake(host: Lan.Host, s: LocalGame, ms: int) -> bool:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end and not s.waiting:
		host.poll()
		await process_frame
	return s.waiting


func it_goes_on_by_itself() -> void:
	var host := Lan.Host.new()
	var s := await gave_up_on(host, await made(host))
	ok("card_says_it_goes_on", s.still_looking and s.wait_host.is_visible_in_tree() and s.wait_host.text.contains("Still looking"), s.wait_host.text)
	ok("card_keeps_its_steps", s.fail.text().contains("hotspot") and s.look_again.visible, s.fail.text())
	s._sync_screen(0)
	ok("screen_held_while_it_goes_on", VideoPrefs.screen_wanted())
	ok("comes_in_by_itself", await wake(host, s, 6000) and not s.still_looking, "%s | %s" % [s.wait_title.text, s.fail.text()])
	s.queue_free()
	await process_frame
	host.stop()

	for way in ["cancel", "help", "scan", "paste", "back"]:
		host = Lan.Host.new()
		s = await gave_up_on(host, await made(host))
		match way:
			"cancel":
				(s.wait_box.find_child("wait_cancel", true, false) as Button).pressed.emit()
			"help":
				s.open_help = func(_b: Callable): pass
				s.wait_help.pressed.emit()
			"scan":
				s.hotspot = Lan.FakePlugin.new([])
				s._scan()
			"paste":
				s._take_far_link(InviteLink.make_far("100.64.0.9", "ZZ99", ""))
			"back":
				s.request_back()
		ok("stops_on_" + way, not s.still_looking and s._find == null, way)
		await wake(host, s, 1500)
		ok("no_join_after_" + way, not s.waiting, way)
		s.queue_free()
		await process_frame
		host.stop()

	host = Lan.Host.new()
	s = await gave_up_on(host, await made(host))
	s.still_limit_s = 0.0
	s._still_until = 0
	await pump(func(): return not s.still_looking)
	ok("stops_after_the_limit", not s.still_looking and s.wait_host.text == "", s.wait_host.text)
	s.queue_free()
	await process_frame
	host.stop()

	# an awake host with another code is not guessed at: two asks for the code when it is first heard, then only the bare one
	host = Lan.Host.new()
	s = await gave_up_on(host, "ZZ99")
	var before := int(host.beacon._misses.get("127.0.0.1", {}).get("n", 0))
	await wake(host, s, 5000)
	var after := int(host.beacon._misses.get("127.0.0.1", {}).get("n", 0))
	ok("a_wrong_code_is_not_asked_again_and_again", s.still_looking and after - before >= 1 and after - before <= 2, "%d -> %d" % [before, after])
	s.queue_free()
	await process_frame
	host.stop()
