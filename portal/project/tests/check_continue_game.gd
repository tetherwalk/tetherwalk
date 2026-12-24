# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const BetaScope := preload("res://beta_scope.gd")
const SlotStore := preload("res://slot_store.gd")
const RomLibrary := preload("res://rom_library.gd")
const QR := preload("res://qr.gd")
const LocalGame := preload("res://local_game.gd")
const LanBeacon := preload("res://lan_beacon.gd")
const LanFind := preload("res://lan_find.gd")
const Relay := preload("res://relay.gd")
const JoinGame := preload("res://join_game.gd")
const LocalContinue := preload("res://local/local_continue.gd")
const Lang := preload("res://lang.gd")

const SHA_A := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
const PORT := 45977

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("F4 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


# Stands in for the Android plugin: it counts the scans and records the Wi-Fi it was asked to join
class FakePlugin extends RefCounted:
	signal started(ssid: String, password: String)
	signal failed(reason: String)
	signal stopped
	signal scanned(text: String)
	signal scan_failed(reason: String)
	signal wifi_joined(gateway: String)
	signal wifi_failed(reason: String)
	var joined: Array = []
	var scans := 0

	func gateway() -> String:
		return ""

	func scan() -> void:
		scans += 1

	func join_wifi(ssid: String, password: String, security: String) -> void:
		joined.append([ssid, password, security])

	func start() -> void:
		pass

	func release_wifi() -> void:
		pass


func _initialize() -> void:
	BetaScope.active = false
	Lang.set_code("en")
	await _run()
	print("F4 done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func guest(plan: Dictionary, plugin: Object = null) -> LocalGame:
	var lg := LocalGame.new()
	lg.join_only = true
	lg.continue_guest = true
	lg.continue_plan = plan
	lg.margins_override = [0, 0, 0, 0]
	lg.setup(func() -> String: return "", func(_i): pass, "", plugin)
	root.add_child(lg)
	return lg


func _run() -> void:
	route()
	await host_waiting()
	await guest_by_pair()
	await guest_by_address()
	await not_found()
	await hotspot()
	host_pair_and_hotspot_slot()
	await saved_wifi()
	await rejoin_button()


# A host who came from New game learns the pair later: the live room adopts it and the beacon's lookup (the real one, JoinGame.room_of_pair) finds it
func host_pair_and_hotspot_slot() -> void:
	var relay := Relay.new()
	var code := relay.reserve_room()
	var hosted := {code: {"game": SHA_A, "name": "Ana", "pair": ""}}
	ok("room_without_pair_is_not_found", JoinGame.room_of_pair(hosted, "p9", relay.has_room) == "")
	ok("adopt_pair_writes_the_live_room", JoinGame.adopt_pair(hosted, code.to_lower(), "p9") and hosted[code].pair == "p9")
	ok("adopted_pair_is_found", JoinGame.room_of_pair(hosted, "p9", relay.has_room) == code)
	ok("adopt_is_idempotent_and_ignores_empty", not JoinGame.adopt_pair(hosted, code, "p9") and not JoinGame.adopt_pair(hosted, code, "") and not JoinGame.adopt_pair(hosted, "NOPE", "p9"))
	relay.release_room(code)
	ok("released_room_is_not_found", JoinGame.room_of_pair(hosted, "p9", relay.has_room) == "")
	# the guest's slot keeps the hotspot flag: lobby_games hands JoinGame.join the found host, which carries the ssid
	var lib := RomLibraryStub.make("user://check_continue_slots")
	var st := SlotStore.new(lib)
	var cfg := ConfigFile.new()
	var info := JoinGame.found("192.168.49.1:7777", "", "", "", "Ana", "", "DIRECT-z")
	ok("found_keeps_ssid_only", info.ssid == "DIRECT-z" and not info.has("password"), str(info))
	var made := JoinGame.join(st, cfg, SHA_A, "Emerald", info, func(n: int, kind: String) -> String: return str(st.create(SHA_A, kind, n, {}).get("error", "")))
	ok("hotspot_slot_is_flagged", st.get_slot(SHA_A, int(made.get("slot", 0)), cfg).get("hotspot") == true, str(made))
	var home := JoinGame.join(st, cfg, SHA_A, "Emerald", JoinGame.found("10.0.0.2:7777", "", "", "", "Bo", ""), func(n: int, kind: String) -> String: return str(st.create(SHA_A, kind, n, {}).get("error", "")))
	ok("home_wifi_slot_is_not_flagged", st.get_slot(SHA_A, int(home.get("slot", 0)), cfg).get("hotspot") == false)


# Continue on a hotspot game with the saved pairing of that game moves the phone back to its Wi-Fi by itself; another pairing does not
func saved_wifi() -> void:
	ok("saved_wifi_matches_same_server", LocalContinue.saved_wifi_matches({"ssid": "DIRECT-z", "server": "192.168.49.1:7777"}, "192.168.49.1:7777"))
	ok("saved_wifi_other_server_no", not LocalContinue.saved_wifi_matches({"ssid": "DIRECT-z", "server": "192.168.49.1:7777"}, "10.0.0.2:7777") and not LocalContinue.saved_wifi_matches({"ssid": "", "server": "x:1"}, "x:1"))
	var fp := FakePlugin.new()
	var pairing := {"ssid": "DIRECT-z", "password": "pw123456", "security": "wpa2", "server": "192.168.49.1:7777"}
	var lg := LocalGame.new()
	lg.join_only = true
	lg.continue_guest = true
	lg.continue_plan = {"role": "guest", "partner": "Ana", "pair": "p1", "addr": "192.168.49.1:7777", "hotspot": true, "game": SHA_A}
	lg.margins_override = [0, 0, 0, 0]
	lg.setup(func() -> String: return "", func(_i): pass, "", fp, Callable(), pairing)
	root.add_child(lg)
	lg.find_port = 0
	lg.find_limit_s = 30.0
	await process_frame
	await process_frame
	ok("continue_joins_the_saved_wifi", fp.joined.size() == 1 and fp.joined[0][0] == "DIRECT-z", str(fp.joined))
	ok("continue_still_says_scan", lg.wait_title.text == "Scan Ana's code" and lg.scan_button.visible, lg.wait_title.text)
	lg.queue_free()
	var fp2 := FakePlugin.new()
	var lg2 := LocalGame.new()
	lg2.join_only = true
	lg2.continue_guest = true
	lg2.continue_plan = {"role": "guest", "partner": "Ana", "pair": "p1", "addr": "192.168.49.1:7777", "hotspot": true, "game": SHA_A}
	lg2.margins_override = [0, 0, 0, 0]
	lg2.setup(func() -> String: return "", func(_i): pass, "", fp2, Callable(), {"ssid": "Other", "password": "x", "security": "wpa2", "server": "192.168.43.1:7777"})
	root.add_child(lg2)
	lg2.find_port = 0
	lg2.find_limit_s = 30.0
	await process_frame
	await process_frame
	ok("continue_ignores_another_pairing", fp2.joined.is_empty(), str(fp2.joined))
	lg2.queue_free()


func route() -> void:
	ok("alone_card_just_starts", JoinGame.route(SlotStore.KIND_ALONE, {"role": "guest", "addr": "10.0.0.2:7777"}) == "start")
	ok("host_role_hosts", JoinGame.route(SlotStore.KIND_TOGETHER, {"role": "host"}) == "host")
	ok("guest_role_looks", JoinGame.route(SlotStore.KIND_TOGETHER, {"role": "guest", "addr": "10.0.0.2:7777"}) == "guest")
	ok("old_record_with_address_is_the_guest", JoinGame.route(SlotStore.KIND_TOGETHER, {"addr": "10.0.0.2:7777"}) == "guest")
	ok("old_record_without_address_is_the_host", JoinGame.route(SlotStore.KIND_TOGETHER, {}) == "host")
	var plan := JoinGame.continue_plan({"role": "guest", "partner": "Ana", "pair": "p1", "addr": "10.0.0.2:7777", "hotspot": true})
	ok("plan_keeps_what_was_stored", plan.partner == "Ana" and plan.pair == "p1" and plan.addr == "10.0.0.2:7777" and plan.hotspot == true and plan.role == "guest", str(plan))
	ok("waiting_text_names_the_partner", JoinGame.waiting_text("Ana") == "Waiting for Ana..." and JoinGame.waiting_text("") == "Waiting for your partner...")
	ok("hotspot_text", JoinGame.scan_title("Ana") == "Scan Ana's code", JoinGame.scan_title("Ana"))
	ok("not_found_text_says_why", "\n".join(PackedStringArray(JoinGame.not_found_steps("Ana"))).contains("open this game") and "\n".join(PackedStringArray(JoinGame.not_found_steps("Ana"))).contains("same Wi-Fi") and JoinGame.not_found_title("Ana") == "Ana is not here yet")
	# a first join through a hotspot's QR keeps that for Continue
	var lib := RomLibraryStub.make("user://f4_continue_check")
	var st := SlotStore.new(lib)
	var cfg := ConfigFile.new()
	var made := JoinGame.join(st, cfg, SHA_A, "Emerald", {"name": "Ana", "server": "192.168.49.1:7777", "ssid": "DIRECT-x", "pair": ""},
		func(n: int, kind: String) -> String: return str(st.create(SHA_A, kind, n, {}).get("error", "")))
	var rec := st.get_slot(SHA_A, int(made.get("slot", 0)), cfg)
	ok("first_join_stores_hotspot", rec.get("hotspot") == true and rec.get("role") == "guest", str(rec))
	ok("first_join_plan_is_a_guest_with_a_hotspot", JoinGame.continue_plan(rec).hotspot and JoinGame.route(SlotStore.KIND_TOGETHER, rec) == "guest")
	JoinGame.note_addr(st, cfg, SHA_A, int(made.slot), "10.1.1.9:7777")
	ok("note_addr_keeps_the_last_address", str(st.get_slot(SHA_A, int(made.slot), cfg).get("addr", "")) == "10.1.1.9:7777")
	RomLibraryStub.wipe("user://f4_continue_check")


# The host's Continue shows the host screen waiting for its partner by name, in two languages, with Back to leave
func host_waiting() -> void:
	var lg := LocalGame.new()
	lg.host_only = true
	lg.continue_plan = {"role": "host", "partner": "Ana", "pair": "p1"}
	lg.margins_override = [0, 0, 0, 0]
	lg.reserve_room = func() -> String: return "ROOM42"
	var closed := [0]
	lg.closed.connect(func(): closed[0] += 1)
	lg.setup(func() -> String: return "", func(_i): pass, "", null)
	root.add_child(lg)
	await process_frame
	lg._show_room_host("", "", "127.0.0.1:7777")
	var w: Label = lg.find_child("host_waiting", true, false)
	ok("host_waits_for_the_partner_by_name", w != null and w.text == "Waiting for Ana...", w.text if w else "no label")
	var early: Label = lg.find_child("host_early", true, false)
	ok("host_told_it_can_start_before_the_partner", early != null and early.text == "You can start before your partner joins: the code stays in the menu, under Room.", early.text if early else "no label")
	ok("host_screen_has_qr_and_code", lg.find_child("host_qr", true, false) != null and lg.find_child("host_code", true, false).text == "ROOM42")
	ok("host_title_is_continue", lg._title.text == "Continue", lg._title.text)
	lg.request_back()
	ok("host_back_leaves", closed[0] == 1)
	lg.queue_free()
	Lang.set_code("es")
	ok("waiting_text_in_spanish", JoinGame.waiting_text("Ana") == "Esperando a Ana...", JoinGame.waiting_text("Ana"))
	Lang.set_code("en")


# The guest finds the host by the pair id: a fake beacon answers only that pair
func guest_by_pair() -> void:
	var beacon := LanBeacon.new()
	beacon.listen(0, PORT, "127.0.0.1", false)
	beacon.pair_lookup = func(pair: String) -> Dictionary: return {"room": "ROOM42", "game": SHA_A, "name": "Ana"} if pair == "p1" else {}
	var lg := guest({"role": "guest", "partner": "Ana", "pair": "p1", "addr": "", "hotspot": false, "game": SHA_A})
	lg.find_port = beacon.port()
	lg.join_port = PORT
	lg.find_to = PackedStringArray(["127.0.0.1"])
	lg.find_limit_s = 3.0
	await process_frame
	await process_frame
	ok("guest_waits_for_the_partner_by_name", lg.continuing and lg.wait_box.visible and lg.wait_title.text == "Waiting for Ana...", lg.wait_title.text)
	ok("guest_shows_the_search_not_the_code_field", not lg.code_box.visible)
	var t_end := Time.get_ticks_msec() + 4000
	while not lg.waiting and Time.get_ticks_msec() < t_end:
		beacon.poll()
		await process_frame
	ok("guest_found_by_pair_id", lg.waiting and not lg.continuing and lg._look_host.host == "127.0.0.1" and lg._look_host.port == PORT and lg._look_host.room == "ROOM42", str(lg._look_host))
	ok("guest_then_waits_like_a_join", lg.wait_title.text == "Waiting for Ana to enter the game", lg.wait_title.text)
	lg.queue_free()
	# another pair's guest never finds this host
	var other := guest({"role": "guest", "partner": "Bo", "pair": "p2", "addr": "", "hotspot": false, "game": SHA_A})
	other.find_port = beacon.port()
	other.join_port = PORT
	other.find_to = PackedStringArray(["127.0.0.1"])
	other.find_limit_s = 1.0
	await process_frame
	await process_frame
	var t0 := Time.get_ticks_msec()
	while other.continuing and Time.get_ticks_msec() < t0 + 4000:
		beacon.poll()
		await process_frame
	ok("other_pair_is_not_found", not other.waiting and other.look_again.visible, other.wait_title.text)
	other.queue_free()
	# a host that removed somebody is found only with the pair's word, which the guest's save file keeps
	beacon.pair_lookup = func(pair: String) -> Dictionary: return {"room": "ROOM42", "game": SHA_A, "name": "Ana", "find": "11223344"} if pair == "p1" else {}
	for row: Array in [["", false], ["11223344", true]]:
		var rec := {"role": "guest", "partner": "Ana", "pair": "p1", "addr": "", "hotspot": false, "game": SHA_A}
		if row[0] != "":
			rec["find"] = row[0]
		var g := guest(rec)
		g.find_port = beacon.port()
		g.join_port = PORT
		g.find_to = PackedStringArray(["127.0.0.1"])
		g.find_limit_s = 1.5
		await process_frame
		await process_frame
		var until := Time.get_ticks_msec() + 4000
		while not g.waiting and g.continuing and Time.get_ticks_msec() < until:
			beacon.poll()
			await process_frame
		ok("removed_host_%s" % ("found_with_the_word" if row[1] else "silent_without_the_word"), g.waiting == row[1])
		g.queue_free()
	beacon.stop()


# A quiet beacon: the address of last time is never tried with the key of the last session (the host's room and key are new at every start);
# the card offers the scan or the code instead, and no join is started
func guest_by_address() -> void:
	var r := Relay.new()
	r.listen(PORT, "127.0.0.1")
	var lg := guest({"role": "guest", "partner": "Ana", "pair": "", "addr": "127.0.0.1:%d" % PORT, "hotspot": false, "game": SHA_A})
	lg.pairing = {"server": "127.0.0.1:%d" % PORT, "key": "STALEKEY"}
	lg.find_port = 0
	lg.join_port = PORT
	lg.find_limit_s = 1.0
	await process_frame
	await process_frame
	var t_end := Time.get_ticks_msec() + 3000
	while lg.continuing and Time.get_ticks_msec() < t_end:
		r.poll()
		await process_frame
	ok("no_fallback_with_the_stale_key", not lg.waiting and lg._cont_probe == null and lg._look_host.is_empty(), str(lg._look_host))
	ok("no_beacon_answer_offers_scan_or_code", lg.look_again.visible and lg.code_button.visible, lg.wait_title.text)
	lg.queue_free()
	r.stop()


# Nobody answers: a plain message and Try again, in bounded time; Back leaves
func not_found() -> void:
	var lg := guest({"role": "guest", "partner": "Ana", "pair": "p1", "addr": "", "hotspot": false, "game": SHA_A})
	lg.find_port = 45976 # nobody listens
	lg.find_to = PackedStringArray(["127.0.0.1"])
	lg.find_limit_s = 1.0
	var closed := [0]
	lg.closed.connect(func(): closed[0] += 1)
	await process_frame
	await process_frame
	var t0 := Time.get_ticks_msec()
	while lg.continuing and Time.get_ticks_msec() < t0 + 5000:
		await process_frame
	var took := Time.get_ticks_msec() - t0
	ok("not_found_is_bounded", not lg.continuing and took < 3500, str(took))
	ok("not_found_title_and_text", lg.wait_title.text == "Ana is not here yet" and lg.fail.text().contains("open this game") and lg.fail.text().contains("same Wi-Fi"), lg.wait_title.text + " / " + lg.fail.text())
	ok("not_found_offers_try_again", lg.look_again.visible and lg.look_again.text == "Try again" and not lg.wait_dots.visible)
	ok("no_scan_without_a_scanner", not lg.scan_button.visible)
	lg._look_again()
	ok("try_again_looks_again", lg.continuing and lg.wait_title.text == "Waiting for Ana..." and not lg.look_again.visible, lg.wait_title.text)
	lg.request_back()
	ok("back_leaves_the_search", closed[0] == 1 and not lg.continuing)
	lg.queue_free()


# A game joined through a hotspot is continued with one scan; a code of another game is refused
func hotspot() -> void:
	var fp := FakePlugin.new()
	var lg := guest({"role": "guest", "partner": "Ana", "pair": "p1", "addr": "192.168.49.1:7777", "hotspot": true, "game": SHA_A}, fp)
	lg.find_port = 0
	lg.find_limit_s = 30.0
	await process_frame
	await process_frame
	ok("hotspot_says_scan_the_hosts_code", lg.wait_title.text == "Scan Ana's code" and lg.scan_button.visible, lg.wait_title.text)
	lg.scan_button.pressed.emit()
	ok("scanner_is_ready_with_one_press", fp.scans == 1)
	lg._on_scanned(QR.join_text({"ssid": "DIRECT-z", "password": "pw123456", "server": "192.168.49.1:7777", "room": "ROOM9", "game": "0123456789abcdef0123456789abcdef01234567", "name": "Ana"}))
	ok("other_game_code_is_refused", fp.joined.is_empty() and lg.wait_title.text == "This code is for another game", lg.wait_title.text)
	lg._on_scanned(QR.join_text({"ssid": "DIRECT-z", "password": "pw123456", "server": "192.168.49.1:7777", "room": "ROOM9", "game": SHA_A, "name": "Ana"}))
	ok("one_scan_joins_the_wifi", fp.joined.size() == 1 and fp.joined[0][0] == "DIRECT-z", str(fp.joined))
	lg.queue_free()


# The Local game page's Rejoin goes the same way as Continue: the host is looked up by the saved pair id and the room's current key comes from
# its answer; the key of the last session (even one still in memory) is never sent
func rejoin_button() -> void:
	var beacon := LanBeacon.new()
	beacon.listen(0, PORT, "127.0.0.1", false)
	beacon.pair_lookup = func(pair: String) -> Dictionary: return {"room": "ROOM42", "key": "FRESHKEY", "game": SHA_A, "name": "Ana"} if pair == "0a1b2c3d" else {}
	var lg := LocalGame.new()
	lg.margins_override = [0, 0, 0, 0]
	lg.setup(func() -> String: return "", func(_i): pass, "", null, Callable(), {"server": "127.0.0.1:%d" % PORT, "room": "*", "key": "STALEKEY", "pair": "0a1b2c3d"})
	root.add_child(lg)
	await process_frame
	lg.find_port = beacon.port()
	lg.join_port = PORT
	lg.find_to = PackedStringArray(["127.0.0.1"])
	lg.find_limit_s = 3.0
	lg.rejoin_button.pressed.emit()
	var t_end := Time.get_ticks_msec() + 4000
	while not lg.waiting and Time.get_ticks_msec() < t_end:
		beacon.poll()
		await process_frame
	ok("rejoin_finds_the_host_by_pair", lg.waiting and lg._look_host.room == "ROOM42", str(lg._look_host))
	ok("rejoin_sends_the_fresh_key_never_the_stale_one", lg._look_host.key == "FRESHKEY" and lg._play_room == "ROOM42~FRESHKEY", str(lg._look_host))
	lg.queue_free()
	# an old pairing with no pair id: nothing is sent, the card offers the scan or the code
	var old := LocalGame.new()
	old.margins_override = [0, 0, 0, 0]
	old.setup(func() -> String: return "", func(_i): pass, "", null, Callable(), {"server": "127.0.0.1:%d" % PORT, "room": "*", "key": "STALEKEY"})
	root.add_child(old)
	await process_frame
	old.find_port = 0
	old.rejoin_button.pressed.emit()
	await process_frame
	await process_frame
	ok("rejoin_without_pair_sends_nothing", not old.waiting and old._look_host.is_empty() and old.look_again.visible and old.code_button.visible, old.wait_title.text)
	old.code_button.pressed.emit()
	ok("rejoin_code_step_is_the_pages_fields", not old.continue_guest and old.main_box.visible and not old.wait_box.visible)
	old.queue_free()
	beacon.stop()


class RomLibraryStub:
	static func make(dir: String) -> RomLibrary:
		wipe(dir)
		var lib := RomLibrary.new()
		lib.dir = dir.path_join("roms")
		lib.saves_dir = dir.path_join("saves")
		lib.checkpoints_dir = dir.path_join("cps")
		DirAccess.make_dir_recursive_absolute(lib.saves_dir)
		DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
		return lib

	static func wipe(path_: String) -> void:
		if not DirAccess.dir_exists_absolute(path_):
			return
		for d in DirAccess.get_directories_at(path_):
			wipe(path_.path_join(d))
		for f in DirAccess.get_files_at(path_):
			DirAccess.remove_absolute(path_.path_join(f))
		DirAccess.remove_absolute(path_)
