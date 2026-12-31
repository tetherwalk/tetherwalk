# SPDX-License-Identifier: GPL-3.0-or-later

# headless check, run by portal/watch.test.mjs: a player's own screen leaves only while the player can see that it does. The real game screen (a
# stand-in core, no ROM) is handed the statuses the game writes, and a stand-in relay in this process notes when each picture arrives.
#   godot --headless --path portal/project --script res://tests/check_share_sign.gd -- sign|stuck     (COOP_PORTAL_CFG = a scratch cfg)
# sign:  the sign is up a second before the first picture and three after the last, stays the same node with a working Stop while the request
#        comes and goes, nothing leaves after Stop, under a panel or with a phone on the seat, and nothing at all through a relay that does not
#        promise to ask for the seat's secret.
# stuck: the other end stops reading: the app goes on, keeps only the newest picture and closes at once.
# Prints "SHARE name=ok|FAIL detail" and "SHARE done failed=N".
extends SceneTree

const View := preload("res://battle_view.gd")
const Seats := preload("res://seats.gd")
const PhoneServer := preload("res://phone_server.gd")
const PhoneControl := preload("res://phone_control.gd")
const Lang := preload("res://lang.gd")
const SetupAssistant := preload("res://setup.gd")
const BetaNotice := preload("res://beta_notice.gd")
const WhatsNew := preload("res://whats_new.gd")
const ROOM := {"in_room": true, "room": "AB12", "host": true, "partner": true}
const SEEN := {"role": "pub", "seat": 0, "vk": "k0", "who": "Maximilian"}

var failed := 0


class FakeCore extends RefCounted:
	var lua: Array[String] = []
	var n := 0

	func get_audio_rate() -> int:
		return 44100

	func set_keys(_m: int) -> void:
		pass

	func run_frame() -> void:
		n += 1

	func get_image() -> Image: # every picture differs from the one before
		var p := Image.create(240, 160, false, Image.FORMAT_RGBA8)
		p.fill(Color(0.35, 0.6, 0.35))
		p.fill_rect(Rect2i(n % 200, 64, 16, 24), Color(0.8, 0.3, 0.2))
		return p

	func take_audio() -> PackedVector2Array:
		var a := PackedVector2Array()
		a.resize(738)
		return a

	func take_logs() -> PackedStringArray:
		return PackedStringArray()

	func run_lua(code: String) -> bool:
		lua.append(code)
		return true

	func unload() -> void:
		pass


## The relay's viewer channel, as far as the publisher sees it
class FakeRelay extends RefCounted:
	var srv := TCPServer.new()
	var private := true # it answers that it asks both sides for the secret
	var reads := true
	var asked: Array = [] # the `view` messages
	var at: Array[int] = [] # when each picture came
	var _peers: Array = [] # [[peer, buffer]]

	func _init() -> void:
		srv.listen(0, "127.0.0.1")

	func poll() -> void:
		while srv.is_connection_available():
			_peers.append([srv.take_connection(), PackedByteArray()])
		for p: Array in _peers:
			var s: StreamPeerTCP = p[0]
			s.poll()
			if s.get_status() != StreamPeerTCP.STATUS_CONNECTED or s.get_available_bytes() <= 0 or (not reads and not asked.is_empty()):
				continue
			var b: PackedByteArray = p[1]
			b.append_array(s.get_partial_data(s.get_available_bytes())[1])
			while b.find(10) >= 0:
				var nl := b.find(10)
				var m: Variant = JSON.parse_string(b.slice(0, nl).get_string_from_utf8())
				b = b.slice(nl + 1)
				if m is Dictionary and m.get("t") == "fr":
					at.append(Time.get_ticks_msec())
					if m.has("i"): # the partner's app has it
						s.put_data(('{"t":"got","i":%d}\n' % int(m["i"])).to_utf8_buffer())
				elif m is Dictionary and m.get("t") == "view":
					asked.append(m)
					var a := {"t": "viewing", "room": m.get("room"), "seat": m.get("seat"), "pub": true}
					if private and m.get("private") == true:
						a["private"] = true
					s.put_data((JSON.stringify(a) + "\n").to_utf8_buffer())
			p[1] = b


class FakePhone extends PhoneServer:
	func connected() -> bool:
		return true

	func poll() -> void:
		pass

	func push_picture(_img: Image) -> bool:
		return false

	func push_sound(_audio: PackedVector2Array) -> void:
		pass

	func stop() -> void:
		pass


var relay := FakeRelay.new()
var main: Node = null
var seen_from := 0 # when the sign came into sight; 0: it is away
var seen_to := 0 # when it was last in sight


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("SHARE %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func find(nm: String) -> Control:
	for n: Node in main.find_children(nm, "Control", true, false):
		if not n.is_queued_for_deletion():
			return n as Control
	return null


func sign_up() -> bool:
	var s := find("watch_sign")
	return s != null and s.is_visible_in_tree()


## Runs the app for `ms`, or until `done` says so, noting when the sign is in sight
func play(ms: int, done := Callable()) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms and not (done.is_valid() and done.call()):
		relay.poll()
		await process_frame
		var now := Time.get_ticks_msec()
		if sign_up():
			seen_to = now
			if seen_from == 0:
				seen_from = now
		else:
			seen_from = 0


func status(screen: Variant) -> void:
	main._on_status(ROOM.merged({"screen": screen}) if screen != null else ROOM)


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	Lang.set_code("en")
	if args.size() > 0 and args[0] == "stuck":
		await stuck_rows()
	elif OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_share_sign: set COOP_PORTAL_CFG to a scratch cfg")
		quit(2)
		return
	else:
		past_first_run()
		main = load("res://main.tscn").instantiate()
		root.add_child(main)
		await process_frame
		main.core = FakeCore.new()
		main.touch = true
		main.playing_local = true # no voice chat node in a check
		main.server_text = "127.0.0.1:%d" % relay.srv.get_local_port()
		main._game_screen()
		await play(200)
		await sign_rows()
		await hidden_rows()
		await relay_rows()
	print("SHARE done failed=%d" % failed)
	quit(failed)


## A player who has been through the first start: its assistant and its notices would lie over the game, and what hides the game hides the sign
func past_first_run() -> void:
	var path := OS.get_environment("COOP_PORTAL_CFG")
	if path == "":
		return
	var c := ConfigFile.new()
	c.load(path)
	SetupAssistant.mark(c, SetupAssistant.DONE)
	BetaNotice.mark(c)
	WhatsNew.mark(c)
	c.save(path)


func sign_rows() -> void:
	ok("quiet_before_anybody_asks", not sign_up() and relay.asked.is_empty())
	status(SEEN)
	await play(6000, func(): return relay.at.size() >= 5)
	ok("pictures_go_out", relay.at.size() >= 5, str(relay.at.size()))
	var first: int = relay.at[0] if not relay.at.is_empty() else 0
	ok("the_sign_is_up_a_second_before_the_first_picture", seen_from > 0 and first - seen_from >= 980, "%d ms" % (first - seen_from))
	var s := find("watch_sign")
	var layer := s.get_canvas_layer_node() if s != null else null
	ok("the_sign_is_over_every_panel", layer != null and layer.layer > 100, str(layer))
	ok("it_names_who_looks", s != null and (find("watch_sign_text") as Label).text.replace("\n", " ") == "Maximilian is watching your screen")
	status(null)
	await play(5000, func(): return not sign_up())
	ok("the_sign_stays_three_seconds_after_the_last_picture", not relay.at.is_empty() and seen_to - relay.at[-1] >= 2900, "%d ms" % (seen_to - (relay.at[-1] if not relay.at.is_empty() else 0)))
	ok("and_then_goes", not sign_up())

	relay.at.clear()
	status(SEEN)
	await play(500)
	status(null)
	await play(1500)
	ok("a_look_shorter_than_the_notice_shows_nothing", relay.at.is_empty(), "%d pictures" % relay.at.size())
	await play(5000, func(): return not sign_up())

	# on, off, on, off with the finger on Stop
	status(SEEN)
	await play(1500)
	s = find("watch_sign")
	var stop := find("watch_sign_stop")
	ok("there_is_a_stop", stop != null)
	if stop == null:
		return
	(main.core as FakeCore).lua.clear()
	var at := stop.get_global_rect().get_center()
	mouse(at, true)
	for on: Variant in [null, SEEN, null, SEEN]:
		status(on)
		await play(120)
	ok("the_sign_is_the_same_one_through_the_changes", is_instance_valid(s) and find("watch_sign") == s and s.get_global_rect().has_point(at))
	mouse(at, false)
	await play(100)
	ok("the_press_on_stop_counts", (main.core as FakeCore).lua.has("coop.screen_stop()"), str((main.core as FakeCore).lua))
	ok("the_sign_goes_at_once", not sign_up())
	relay.at.clear()
	await play(1500)
	status(SEEN)
	await play(1500)
	ok("nothing_leaves_after_stop", relay.at.is_empty(), "%d pictures" % relay.at.size())
	status(null)
	await play(200)


func mouse(at: Vector2, down: bool) -> void:
	var move := InputEventMouseMotion.new()
	move.position = at
	move.global_position = at
	root.push_input(move, true)
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = down
	ev.position = at
	ev.global_position = at
	root.push_input(ev, true)


## What hides the game, and with it the sign: a panel, then a phone that plays this seat
func hidden_rows() -> void:
	var menu: Control = main.menu
	var phones: Node = PhoneControl.instance
	for row: Array in [["a_panel", func(): menu.show(), func(): menu.hide()],
			["a_phone_as_controller", func(): phones.servers[Seats.cur()] = FakePhone.new(Seats.cur()), func(): phones.servers.erase(Seats.cur())]]:
		relay.at.clear()
		status(SEEN)
		await play(6000, func(): return relay.at.size() >= 3)
		ok("pictures_before_%s" % row[0], relay.at.size() >= 3)
		row[1].call()
		await play(300) # what was on its way
		relay.at.clear()
		await play(3500)
		ok("no_picture_under_%s" % row[0], relay.at.is_empty(), "%d pictures" % relay.at.size())
		ok("nor_a_sign_that_says_so_under_%s" % row[0], not sign_up())
		seen_from = 0
		row[2].call()
		await play(6000, func(): return relay.at.size() >= 1)
		ok("they_come_back_a_second_after_the_sign_%s" % row[0], relay.at.size() >= 1 and seen_from > 0 and relay.at[0] - seen_from >= 980,
				"%d ms" % ((relay.at[0] if not relay.at.is_empty() else 0) - seen_from))
		status(null)
		await play(6000, func(): return not sign_up())


func relay_rows() -> void:
	ok("the_app_asks_for_a_private_channel", not relay.asked.is_empty() and relay.asked.all(func(m): return m.get("private") == true and m.get("k") == "k0"), str(relay.asked))
	relay.asked.clear()
	status(SEEN)
	await play(200)
	status(SEEN.merged({"vk": "k1"}, true)) # the seat got another secret: the old one opens nothing
	await play(300)
	ok("a_new_secret_opens_a_new_channel", relay.asked.size() == 2 and relay.asked[1].get("k") == "k1", str(relay.asked))
	status(null)
	await play(5000, func(): return not sign_up())
	relay.at.clear()
	relay.asked.clear()
	status({"role": "pub", "seat": 0, "who": "Maximilian"})
	await play(2500)
	ok("without_a_secret_nothing_leaves", relay.at.is_empty() and relay.asked.is_empty(), "%d pictures" % relay.at.size())
	ok("nor_is_anybody_said_to_look", not sign_up())
	status(null)
	await play(5000, func(): return not sign_up())
	main.panels_ctl._dismiss_notice()
	if "told_old" in main.battle_link:
		main.battle_link.told_old = false
	relay.private = false
	status(SEEN)
	await play(2500)
	ok("through_an_older_relay_nothing_leaves", relay.asked.size() == 1 and relay.at.is_empty(), "%d pictures" % relay.at.size())
	ok("nobody_is_said_to_look_there", not sign_up())
	ok("and_the_player_is_told_why", main.notice.visible and main.notice.text.begins_with("This server is too old to share screens."), main.notice.text)


func stuck_rows() -> void:
	relay.reads = false
	var v := View.new()
	v.start("127.0.0.1", relay.srv.get_local_port(), "AB12", 0, true)
	var t0 := Time.get_ticks_msec()
	while not v.live and Time.get_ticks_msec() - t0 < 5000:
		relay.poll()
		v.poll()
		await process_frame
	ok("the_channel_is_up", v.live)
	var frame := {"w": 240, "h": 160, "z": "p5d", "d": "A".repeat(48 * 1024)}
	var worst := 0
	var out := 0
	var same := 0
	while same < 200 and Time.get_ticks_msec() - t0 < 40000: # until nothing more fits on the way
		var a := Time.get_ticks_msec()
		v.publish(frame)
		v.poll()
		worst = maxi(worst, Time.get_ticks_msec() - a)
		same = same + 1 if v.frames_out == out else 0
		out = v.frames_out
		await process_frame
	ok("the_way_is_full", same >= 200 and out > 0, "%d written" % out)
	ok("publishing_never_waits", worst < 200, "%d ms" % worst)
	ok("only_the_newest_picture_waits", v._out.size() <= 50 * 1024 and v._pending.length() <= 50 * 1024, "%d %d" % [v._out.size(), v._pending.length()])
	print("SHARE closing") # an app that waits here never prints the next line
	var b := Time.get_ticks_msec()
	v.stop()
	ok("closing_never_waits", Time.get_ticks_msec() - b < 200, "%d ms" % (Time.get_ticks_msec() - b))
