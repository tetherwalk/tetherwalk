# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Portal := preload("res://portal.gd")
const Relay := preload("res://relay.gd")
const LocalGame := preload("res://local_game.gd")
const LanFind := preload("res://lan_find.gd")
const LanBeacon := preload("res://lan_beacon.gd")
const Lang := preload("res://lang.gd")

const NEVER := "192.0.2.1" # TEST-NET-1: a gateway that is not the host and never answers

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("LANJOIN %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


# Stands in for the Android plugin: the network info it reports is the simulated topology. gateway() answers what the shipped plugin's
# gateway() answers there (the IPv4 gateway of the first Wi-Fi network); wifi_links() what LocalHotspot.wifi_links() does.
class FakePlugin extends RefCounted:
	signal started(ssid: String, password: String)
	signal failed(reason: String)
	signal stopped
	signal scanned(text: String)
	signal scan_failed(reason: String)
	signal wifi_joined(gateway: String)
	signal wifi_failed(reason: String)
	var links: Array = [] # [{gateway, internet}] of each Wi-Fi network this phone is on

	func _init(wifi_links_now: Array) -> void:
		links = wifi_links_now

	func gateway() -> String:
		return str(links[0].gateway) if not links.is_empty() else ""

	func wifi_links() -> String:
		return JSON.stringify(links)

	func scan() -> void:
		pass

	func join_wifi(_ssid: String, _password: String, _security: String) -> void:
		pass

	func start() -> void:
		pass

	func release_wifi() -> void:
		pass


# The host phone's game: a client of its own relay that created the room and pings like the Lua client
class HostGame extends RefCounted:
	var peer := StreamPeerTCP.new()
	var sent := false
	var buf := ""
	var room := ""
	var _pinged := 0

	func _init(port: int) -> void:
		peer.connect_to_host("127.0.0.1", port)

	func poll() -> void:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		if not sent:
			peer.put_data('{"t":"create"}\n'.to_utf8_buffer())
			sent = true
		if Time.get_ticks_msec() - _pinged > 200:
			_pinged = Time.get_ticks_msec()
			peer.put_data('{"t":"ping"}\n'.to_utf8_buffer())
		var n := peer.get_available_bytes()
		if n > 0:
			buf += peer.get_utf8_string(n)
		while buf.find("\n") >= 0:
			var j := JSON.new()
			if j.parse(buf.substr(0, buf.find("\n"))) == OK and j.data is Dictionary and j.data.get("t") == "joined":
				room = str(j.data.room)
			buf = buf.substr(buf.find("\n") + 1)

	func drop() -> void:
		peer.disconnect_from_host()


# One host: its relay, its game in it and its beacon, all on this machine
class Host extends RefCounted:
	var relay := Relay.new()
	var beacon := LanBeacon.new()
	var game: HostGame

	func _init(beacon_bind := "127.0.0.1") -> void:
		relay.single_room_join = true
		relay.listen(0, "127.0.0.1")
		beacon.listen(0, relay.port(), beacon_bind, false) # another device's beacon: this process is the joiner
		game = HostGame.new(relay.port())

	func poll() -> void:
		relay.poll()
		beacon.poll()
		game.poll()

	func stop() -> void:
		game.drop()
		beacon.stop()
		relay.stop()


func _initialize() -> void:
	Lang.set_code("en")
	await _run()
	print("LANJOIN done failed=%d" % failed)
	quit(failed)


func pump(hosts: Array, until: Callable, ms := 6000) -> bool:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		for h in hosts:
			h.poll()
		if until.call():
			return true
		await process_frame
	return until.call()


func joiner(plugin: Object, host: Host, last_server := "") -> LocalGame:
	var s := LocalGame.new()
	s.poll_s = 0.1
	s.reach_timeout_ms = 500
	if host != null:
		s.join_port = host.relay.port()
		s.find_port = host.beacon.port()
	s.find_to = PackedStringArray(["127.0.0.1"])
	s.setup(func(): return "", func(_i): pass, last_server, plugin)
	root.add_child(s)
	return s


func _run() -> void:
	logic()
	await router_join()
	await router_stale_server()
	await hotspot_join()
	await nobody_found()


# The pure parts: what the plugin's network info means, where an ask goes, what the host shows
func logic() -> void:
	var router := [{"gateway": "192.168.0.1", "internet": true}]
	var phone := [{"gateway": "192.168.49.1", "internet": false}]
	ok("router_gateway_is_not_a_host", LanFind.phone_gateway(router) == "", LanFind.phone_gateway(router))
	ok("hotspot_gateway_is_the_host", LanFind.phone_gateway(phone) == "192.168.49.1")
	ok("hotspot_found_among_two_wifis", LanFind.phone_gateway(router + phone) == "192.168.49.1")
	ok("prefill_router_empty", LocalGame.prefill(router, "192.168.0.1", "") == "", LocalGame.prefill(router, "192.168.0.1", ""))
	ok("prefill_router_keeps_a_lan_server", LocalGame.prefill(router, "192.168.0.1", "192.168.0.42:7777") == "192.168.0.42:7777")
	ok("prefill_router_drops_an_online_server", LocalGame.prefill(router, "192.168.0.1", "relay.example.org:7777") == "")
	ok("prefill_hotspot_is_the_gateway", LocalGame.prefill(phone, "192.168.49.1", "192.168.0.42:7777") == "192.168.49.1:%d" % Portal.LOCAL_PORT)
	ok("prefill_older_plugin_uses_gateway", LocalGame.prefill(null, "192.168.49.1", "") == "192.168.49.1:%d" % Portal.LOCAL_PORT)
	ok("prefill_no_wifi", LocalGame.prefill([], "", "") == "")
	var t := LanFind.targets(PackedStringArray(["192.168.0.23", "10.4.5.6", "192.168.0.99"]))
	ok("find_targets", t == PackedStringArray(["255.255.255.255", "192.168.0.255", "10.4.5.255"]), str(t))
	ok("private_ipv4", Portal.is_private_ipv4("192.168.0.1") and Portal.is_private_ipv4("172.20.1.1") and not Portal.is_private_ipv4("172.32.0.1")
		and not Portal.is_private_ipv4("8.8.8.8") and not Portal.is_private_ipv4("relay.example.org"))
	# the host phone kept its home Wi-Fi while its hotspot is open: both addresses, the hotspot's first, mobile data left out
	var addrs := Portal.lan_addresses_of([{"name": "wlan0", "addresses": ["192.168.0.42", "fe80::1"]}, {"name": "rmnet_data0", "addresses": ["10.99.0.7"]},
		{"name": "ap0", "addresses": ["192.168.49.1"]}])
	ok("host_addresses_hotspot_then_home", addrs == PackedStringArray(["192.168.49.1", "192.168.0.42"]), str(addrs))
	var lines := LocalGame.hotspot_lines("AndroidShare_1", "pw", addrs)
	ok("host_shows_its_home_address", lines.size() == 5 and str(lines[3]).contains("192.168.49.1:") and str(lines[4]).contains("192.168.0.42:%d" % Portal.LOCAL_PORT), str(lines))
	ok("host_hotspot_only_shows_no_home_line", LocalGame.hotspot_lines("AndroidShare_1", "pw", PackedStringArray(["192.168.49.1"])).size() == 4)
	ok("beacon_parse_rejects_junk", LanBeacon.parse("x".to_utf8_buffer()).is_empty() and LanBeacon.parse(("{\"t\":\"find\"}" + " ".repeat(600)).to_utf8_buffer()).is_empty()
		and LanBeacon.parse('{"t":"find"}'.to_utf8_buffer()) == {"t": "find"})


func router_join() -> void:
	var host := Host.new()
	ok("router_host_ready", await pump([host], func(): return host.game.room != ""), "no room")
	var s := joiner(FakePlugin.new([{"gateway": "192.168.0.1", "internet": true}]), host)
	await process_frame
	ok("router_prefill_is_not_the_router", not s.server_edit.text.begins_with("192.168.0.1:"), s.server_edit.text)
	s.room_edit.text = host.game.room
	s._join_typed()
	ok("router_join_waits", s.waiting and s.wait_host.text == "Looking for the host on this Wi-Fi...", s.wait_host.text)
	ok("router_join_looks_away_from_the_router", str(s._look_host.get("host", "")) != "192.168.0.1", str(s._look_host))
	ok("router_join_finds_the_host", await pump([host], func(): return s.host_ready), "%s | %s" % [s._look_host, s.wait_note.text])
	ok("router_join_at_the_host", s._pair.get("server") == "127.0.0.1:%d" % host.relay.port() and s.wait_host.text.contains("127.0.0.1"), str(s._pair))
	s.queue_free()
	host.stop()
	await process_frame


# A server field that holds the router or an old game's address (the last server, typed by hand): the look there fails, discovery
# moves the waiting screen to the host
func router_stale_server() -> void:
	var host := Host.new()
	await pump([host], func(): return host.game.room != "")
	var s := joiner(FakePlugin.new([{"gateway": "192.168.0.1", "internet": true}]), host)
	await process_frame
	s.server_edit.text = "%s:%d" % [NEVER, host.relay.port()]
	s._join_typed()
	ok("stale_server_moves_to_the_host", await pump([host], func(): return s.host_ready, 8000), "%s | %s" % [s._look_host, s.wait_note.text])
	ok("stale_server_pairing_is_the_host", s.pairing.get("server") == "127.0.0.1:%d" % host.relay.port(), str(s.pairing))
	s.queue_free()
	host.stop()
	await process_frame


# The joiner on the host phone's own Wi-Fi: the gateway is the host (prefill), the scanned-QR join goes there, and a second beacon
# on the network never pulls a join away from a server that answers.
func hotspot_join() -> void:
	var host := Host.new()
	await pump([host], func(): return host.game.room != "")
	var other := LanBeacon.new() # another host on the network, same port: a reachable server is never second-guessed
	other.listen(0, host.relay.port(), "127.0.0.2", false)
	var fake := FakePlugin.new([{"gateway": "192.168.49.1", "internet": false}])
	var s := joiner(fake, host)
	s.find_port = other.port()
	s.find_to = PackedStringArray(["127.0.0.2"])
	await process_frame
	ok("hotspot_prefill_is_the_gateway", s.server_edit.text == "192.168.49.1:%d" % Portal.LOCAL_PORT, s.server_edit.text)
	fake.wifi_joined.emit("127.0.0.1") # Android joined the scanned Wi-Fi: its gateway is the host
	var both := [host, other]
	ok("hotspot_join_reaches_the_host", await pump(both, func(): return s.host_ready), "%s | %s" % [s._look_host, s.wait_note.text])
	await pump(both, func(): return false, 600) # the other beacon has answered by now
	ok("hotspot_join_stays_at_the_gateway", str(s._look_host.host) == "127.0.0.1" and s._pair.server == "127.0.0.1:%d" % host.relay.port(), str(s._pair))
	s.queue_free()
	other.stop()
	host.stop()
	await process_frame


# Nobody answers (the host is on its own hotspot and the joiner on the router, or the router keeps devices apart): the waiting screen
# gives up and says so, and this device's own beacon (it hosted earlier in this run) is never taken for the host.
func nobody_found() -> void:
	var mine := Host.new()
	mine.beacon.stop()
	mine.beacon = LanBeacon.new()
	mine.beacon.listen(0, mine.relay.port(), "127.0.0.1") # this device's own beacon
	await pump([mine], func(): return mine.game.room != "")
	var s := joiner(FakePlugin.new([{"gateway": "192.168.0.1", "internet": true}]), mine)
	s.wait_limit_s = 1.5
	await process_frame
	s._join_typed()
	ok("own_beacon_is_not_the_host", not await pump([mine], func(): return s.host_ready or str(s._look_host.host) != "", 1200), str(s._look_host))
	ok("nobody_found_gives_up", await pump([mine], func(): return s.wait_title.text == "No game found", 3000), s.wait_title.text)
	ok("nobody_found_stops_asking", s._find == null and not s.is_processing())
	s.queue_free()
	mine.stop()
	await process_frame
