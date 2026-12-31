# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const State := preload("res://watch_state.gd")
const Link := preload("res://battle_link.gd")
const View := preload("res://battle_view.gd")
const Notices := preload("res://notices.gd")
const PortalFile := preload("res://portal.gd")
const Codec := preload("res://battle_codec.gd")
const WatchPanel := preload("res://watch_panel.gd")
const UIScale := preload("res://ui_scale.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const Settings := preload("res://settings.gd")
const SetupAssistant := preload("res://setup.gd")
const BetaNotice := preload("res://beta_notice.gd")
const WhatsNew := preload("res://whats_new.gd")

# name, window pixels, density (dpi), a touch device
# At one pixel a unit a phone draws Large as Normal (ui_scale.gd handheld_steps), so Large on a 1080x2400 phone, 360x800 units, is a screen of its own
const SCREENS := [["upright", 412, 915, 160, true], ["lying", 915, 412, 160, true], ["upright360", 360, 800, 160, true], ["lying360", 800, 360, 160, true],
	["tablet", 1024, 768, 160, true], ["desk720", 1280, 720, 96, false], ["desk1080", 1920, 1080, 96, false]]
# name, the "UI size" setting, the text size in %
const TEXTS := [["normal", "normal", 100], ["largest", "large", 130]]
const LONG := {"who": "Maximilian", "state": "on",
	"m": [{"b": 0, "n": "CRAWDAUNTS", "s": 327, "l": 100, "h": 301, "x": 360, "t": "tox"}, {"b": 1, "n": "MASQUERAIN", "s": 312, "l": 100, "h": 113, "x": 313, "t": "par"}],
	"tx": ["Go! CRAWDAUNTS!", "Wild MASQUERAIN used STRING SHOT! CRAWDAUNTS's SPEED harshly fell!"]}
const Lang := preload("res://lang.gd")

var failed := 0
var count := 0


class FakeCore extends RefCounted:
	var lua: Array[String] = []

	func get_audio_rate() -> int:
		return 44100

	func set_keys(_m: int) -> void:
		pass

	func run_frame() -> void:
		pass

	func get_image() -> Image: # a stand-in picture: grass, a figure, and the game's text box over its bottom 48 lines
		var p := Image.create(240, 160, false, Image.FORMAT_RGBA8)
		p.fill(Color(0.35, 0.6, 0.35))
		p.fill_rect(Rect2i(112, 64, 16, 24), Color(0.8, 0.3, 0.2))
		p.fill_rect(Rect2i(0, 112, 240, 48), Color(0.95, 0.95, 0.95))
		for i in 2:
			p.fill_rect(Rect2i(12, 122 + i * 16, 160 - i * 50, 6), Color(0.2, 0.2, 0.25))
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


const MID := {"who": "Ana", "state": "on",
	"m": [{"b": 0, "n": "MUDKIP", "s": 277, "l": 20, "h": 31, "x": 60, "t": "psn"}, {"b": 1, "n": "ZIGZAGOON", "s": 16, "l": 2, "h": 13, "x": 13, "t": ""}],
	"tx": ["Wild ZIGZAGOON appeared!", "Go! MUDKIP!", "MUDKIP used TACKLE!"]}
const ENDED := {"who": "Ana", "state": "ended", "o": "won",
	"m": [{"b": 0, "n": "MUDKIP", "s": 277, "l": 20, "h": 31, "x": 60, "t": ""}, {"b": 1, "n": "ZIGZAGOON", "s": 16, "l": 2, "h": 0, "x": 13, "t": ""}],
	"tx": ["Wild ZIGZAGOON fainted!", "MUDKIP gained 40 EXP. Points!"]}
const REFUSED := {"who": "Ana", "state": "refused"}
const SEEN := {"role": "pub", "seat": 0, "vk": "k0", "who": "Maximilian"}


## A stand-in for the partner's screen, the game's size
static func their_screen() -> Image:
	var p := Image.create(240, 160, false, Image.FORMAT_RGBA8)
	p.fill(Color(0.55, 0.75, 0.9))
	p.fill_rect(Rect2i(150, 24, 48, 40), Color(0.45, 0.3, 0.7))
	p.fill_rect(Rect2i(36, 64, 48, 48), Color(0.25, 0.5, 0.85))
	p.fill_rect(Rect2i(0, 112, 240, 48), Color(0.95, 0.95, 0.95))
	p.fill_rect(Rect2i(12, 124, 180, 6), Color(0.2, 0.2, 0.25))
	p.fill_rect(Rect2i(12, 140, 96, 6), Color(0.2, 0.2, 0.25))
	return p


func show_picture(main: Node) -> void:
	if main.watch_state.set_picture(ImageTexture.create_from_image(their_screen())):
		main.menu_ctl._watch_changed()
	await _wait(3)


func ok(name: String, cond: bool, detail: String = "") -> void:
	count += 1
	print("WATCH %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	var mode := "state"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		mode = args[0]
	var lang := OS.get_environment("COOP_PORTAL_LANG")
	Lang.set_code(lang if lang != "" else "en")
	if mode == "state":
		state_rows()
		screen_rows()
		whom_rows()
	elif mode == "channel":
		await channel_rows()
	else:
		if OS.get_environment("COOP_PORTAL_CFG") == "":
			printerr("check_watch: set COOP_PORTAL_CFG to a scratch cfg")
			quit(2)
			return
		past_first_run()
		if mode == "card":
			await card_rows()
		elif mode == "layout":
			await layout_rows()
		else:
			await shots()
	print("WATCH done failed=%d" % failed)
	quit(failed)


func state_rows() -> void:
	var s := State.new()
	ok("starts_inactive", not s.active and s.take_status({}) == false)
	ok("a_status_without_watch_changes_nothing", not s.take_status({"in_room": true}) and s.rev == 0)
	ok("on_is_taken", s.take_status({"watch": MID}) and s.active and s.state == "on" and s.who == "Ana" and s.mons.size() == 2 and s.lines.size() == 3)
	ok("the_same_status_is_no_change", not s.take_status({"watch": MID}))
	var r := s.rev
	var hp := MID.duplicate(true)
	hp["m"][0]["h"] = 10
	ok("an_hp_change_redraws", s.take_status({"watch": hp}) and s.rev == r + 1 and int(s.mons[0].h) == 10)
	ok("hp_fraction", absf(State.frac(s.mons[0]) - 10.0 / 60.0) < 0.001)
	ok("ended_keeps_the_last_view_and_result", s.take_status({"watch": ENDED}) and s.state == "ended" and s.outcome == "won")
	ok("refused_state", s.take_status({"watch": REFUSED}) and s.state == "refused" and s.mons.is_empty())
	ok("no_watch_closes_it", s.take_status({}) and not s.active and s.mons.is_empty())
	var bad := {"watch": {"who": "X", "state": "zzz", "m": [{"b": 9, "n": "A", "l": -4, "h": 999, "x": 5}, 7, {"b": 1}, {"b": 0}], "tx": ["a", 3, null, "b", "c", "d", "e", "f"]}}
	s.take_status(bad)
	ok("an_unknown_state_waits", s.state == "waiting")
	ok("hostile_rows_are_bounded", s.mons.size() <= 2 and int(s.mons[0].b) <= 1 and int(s.mons[0].l) >= 0 and int(s.mons[0].h) <= int(s.mons[0].x), JSON.stringify(s.mons))
	ok("text_lines_are_bounded", s.lines.size() <= 4, str(s.lines.size()))


# watch_state.gd's side of `screen`, and battle_link.gd's rules for the picture (no connection is made: nothing polls it)
func screen_rows() -> void:
	var s := State.new()
	var tex := ImageTexture.create_from_image(their_screen())
	ok("no_picture_without_a_panel", not s.set_picture(tex) and s.picture == null)
	s.take_status({"watch": MID})
	ok("the_picture_shows_on_a_live_battle", s.set_picture(tex) and s.shows_picture() and not s.set_picture(tex))
	s.take_status({"watch": ENDED})
	ok("the_result_replaces_the_picture", not s.shows_picture())
	s.take_status({})
	ok("the_picture_goes_with_the_panel", s.picture == null)
	ok("the_watched_side_learns_the_name", s.take_status({"screen": SEEN}) and s.watched_by == "Maximilian" and not s.active)
	s.stop_sharing()
	ok("stop_holds_while_the_status_still_says_pub", s.watched_by == "" and not s.take_status({"screen": SEEN}) and s.watched_by == "")
	s.take_status({})
	ok("a_later_request_shows_again", s.take_status({"screen": SEEN}) and s.watched_by == "Maximilian")
	for bad: Variant in ["pub", 3, {"role": "view", "who": "X"}, {"role": "pub", "who": 7}, {"role": "pub"}]:
		var t := State.new()
		t.take_status({"screen": bad})
		ok("no_sign_for_%s" % JSON.stringify(bad), t.watched_by == "")

	var link := Link.new()
	var frame := Codec.encode(their_screen())
	ok("a_game_frame_is_accepted", Link.screen_frame_ok(frame))
	for bad: Array in [["w", 512], ["h", 512], ["w", "240"], ["h", [160]], ["z", "raw"], ["z", 5], ["d", 7], ["d", "A".repeat(Link.SCREEN_MAX_D + 1)]]:
		var m: Dictionary = frame.duplicate()
		m[bad[0]] = bad[1]
		ok("a_frame_with_%s_%s_is_refused" % [bad[0], str(bad[1]).left(12)], not Link.screen_frame_ok(m))
	ok("a_512x512_picture_is_refused", not Link.screen_frame_ok(Codec.encode(Image.create(512, 512, false, Image.FORMAT_RGB565))))

	var ifaces: Array = [{"name": "wlan0", "friendly": "wlan0", "addresses": ["192.168.1.20"]}]
	for home: String in ["127.0.0.1", "localhost", "192.168.1.5", "10.0.0.2", "game.local", "fe80::1"]:
		ok("home_" + home, Link.home_server({"host": home, "port": 1}, ifaces))
	for away: Dictionary in [{"host": "play.example.org"}, {"host": "203.0.113.9"}, {"host": "100.80.1.2"}, {"host": "192.168.1.5", "tls": true},
			{"error": "x"}, {}]:
		ok("away_" + JSON.stringify(away), not Link.home_server(away, ifaces))

	var st := {"room": "AB12", "screen": SEEN}
	link.on_status(st, "127.0.0.1", 9)
	ok("a_watched_game_publishes", link.role == "fight" and link.screen)
	link.publish(their_screen())
	ok("nothing_is_encoded_before_the_channel_is_up", link.sent == 0)
	link.view.live = true
	link.publish(their_screen())
	ok("nothing_leaves_while_nobody_answers_for_the_sign", link.sent == 0)
	var told := [false]
	link.may_send = func(): return told[0]
	link.publish(their_screen())
	ok("nor_before_the_player_has_been_told", link.sent == 0 and link.last_sent_ms == 0)
	told[0] = true
	link.publish(Image.create(512, 512, false, Image.FORMAT_RGBA8))
	ok("only_the_games_size_is_published", link.sent == 0)
	link.publish(their_screen())
	ok("the_picture_is_published", link.sent == 1 and link.last_sent_ms > 0)
	link._last_pub_ms = 0
	link._last_raw = PackedByteArray()
	link.publish(their_screen())
	ok("none_is_prepared_while_one_waits", link.sent == 1)
	for gap: Array in [[true, 66], [false, 100]]:
		link.view.forget()
		link.at_home = gap[0]
		link._last_raw = PackedByteArray()
		link._last_pub_ms = Time.get_ticks_msec() - int(gap[1]) + 30
		var before: int = link.sent
		link.publish(their_screen())
		ok("no_sooner_than_%d_ms" % gap[1], link.sent == before)
		link._last_pub_ms = Time.get_ticks_msec() - int(gap[1]) - 1
		link.publish(their_screen())
		ok("sent_after_%d_ms" % gap[1], link.sent == before + 1)
	link.stop_screen()
	ok("stop_closes_the_channel", link.role == "" and not link.screen)
	link.on_status(st, "127.0.0.1", 9)
	ok("stop_holds_against_the_next_status", link.role == "")
	link.on_status({"room": "AB12"}, "127.0.0.1", 9)
	link.on_status(st, "127.0.0.1", 9)
	ok("a_new_request_publishes_again", link.role == "fight")
	link.on_status({"room": "AB12", "screen": {"role": "pub", "seat": 0, "vk": "k0", "who": "Ana", "to": "00ab00ab00ab00ab"}}, "127.0.0.1", 9)
	ok("the_channel_is_opened_for_the_partner_the_game_names", link.role == "fight" and link.view.whom == "00ab00ab00ab00ab")
	for bad: Variant in ["view", {"role": "view"}, {"role": "view", "seat": 2}, {"role": "view", "seat": "1"}, {"role": "view", "seat": 1, "vk": 3},
			{"role": "watch", "seat": 1, "vk": "k"}]:
		link.on_status({"room": "AB12", "screen": bad}, "127.0.0.1", 9)
		ok("no_channel_for_%s" % JSON.stringify(bad), link.role == "", link.role)

	var shown_as: Array = []
	link.on_picture = func(t: Variant): shown_as.append(t != null)
	link.on_status({"room": "AB12", "screen": {"role": "view", "seat": 1, "vk": "k0"}}, "127.0.0.1", 9)
	ok("the_watcher_takes_the_screen_role", link.role == "screen" and not link.pic.visible)
	link.at_home = true
	var now := Time.get_ticks_msec()
	link._on_frame(Codec.encode(Image.create(512, 512, false, Image.FORMAT_RGB565)))
	link.show_next(now)
	ok("a_512x512_frame_shows_nothing", link.picture == null and shown_as.is_empty())
	link._on_frame(frame)
	link.show_next(now)
	ok("a_frame_becomes_the_picture", link.picture != null and shown_as == [true])
	link._on_frame(frame)
	link.show_next(now + 10)
	ok("the_next_one_waits_its_turn", not link._next.is_empty())
	link.show_next(now + 66)
	ok("and_is_shown", link._next.is_empty())
	link.show_next(now + 66 + Link.STALE_MS + 1)
	ok("three_seconds_without_one_take_it_away", link.picture == null and shown_as == [true, false])
	link.on_status({"room": "AB12"}, "127.0.0.1", 9)
	ok("no_screen_no_channel", link.role == "")
	link.pic.free()
	link.free()


## The other end of a channel: a plain TCP server that keeps every line it is sent and answers only what the test says
class Far extends RefCounted:
	var srv := TCPServer.new()
	var peer: StreamPeerTCP = null
	var got: Array = [] # every message received
	var line := 1 << 20 # bytes taken in one poll: a slow line takes few
	var confirms := false # it answers each picture as the partner's app does
	var _buf := PackedByteArray()

	func _init() -> void:
		srv.listen(0, "127.0.0.1")

	func poll() -> void:
		if srv.is_connection_available():
			peer = srv.take_connection()
			_buf = PackedByteArray()
		if peer == null:
			return
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED or peer.get_available_bytes() <= 0:
			return
		_buf.append_array(peer.get_partial_data(mini(peer.get_available_bytes(), line))[1])
		while _buf.find(10) >= 0:
			var nl := _buf.find(10)
			got.append(JSON.parse_string(_buf.slice(0, nl).get_string_from_utf8()))
			_buf = _buf.slice(nl + 1)
			if confirms and got[-1].get("t") == "fr" and got[-1].has("i"):
				say('{"t":"got","i":%d}' % int(got[-1]["i"]))

	func say(text: String) -> void:
		peer.put_data((text + "\n").to_utf8_buffer())

	func pictures() -> Array: # the numbers of the pictures received (null = without one)
		return got.filter(func(m): return m is Dictionary and m.get("t") == "fr").map(func(m): return int(m["i"]) if m.has("i") else null)


func turn(v: RefCounted, far: Far, times := 12) -> void:
	for _i in times:
		v.poll()
		far.poll()
		await create_timer(0.002).timeout


## battle_view.gd: one picture of the partner's screen on its way, and a server that floods
func channel_rows() -> void:
	var pic := Codec.encode(their_screen())
	var far := Far.new()
	var v := View.new()
	v.start("127.0.0.1", far.srv.get_local_port(), "AB12", 0, true, "k0", true, "00ab00ab00ab00ab")
	await turn(v, far)
	ok("nothing_is_ready_before_the_answer", not v.ready() and far.got.size() == 1)
	ok("the_sender_says_whom_the_picture_is_for", far.got.size() == 1 and far.got[0].get("to") == "00ab00ab00ab00ab", str(far.got))
	far.say('{"t":"viewing","room":"AB12","seat":0,"pub":true,"private":true}')
	await turn(v, far)
	ok("the_channel_is_ready", v.ready())
	for _n in 3:
		v.publish(pic)
		await turn(v, far)
	ok("one_picture_is_on_its_way", far.pictures() == [1], str(far.pictures()))
	ok("no_other_is_asked_for", not v.ready())
	far.say('{"t":"got","i":7}')
	far.say('{"t":"got","i":"1"}')
	await turn(v, far)
	ok("a_confirmation_of_another_does_not_count", far.pictures() == [1], str(far.pictures()))
	far.say('{"t":"got","i":1}')
	await turn(v, far)
	ok("confirmed_the_newest_goes", far.pictures() == [1, 3], str(far.pictures()))
	v._due_ms -= View.GOT_MS + 1 # nobody confirms number 3
	ok("the_wait_ends", v.ready())
	v.publish(pic)
	await turn(v, far)
	ok("and_the_next_one_goes", far.pictures() == [1, 3, 4], str(far.pictures()))
	v._due_ms -= View.GOT_MS + 1
	ok("that_one_is_waited_for_longer", not v.ready())
	v._due[3] = int(v._due[3]) - 9000
	far.say('{"t":"got","i":3}') # number 3 arrived after all: the line is slow, not lost
	await turn(v, far)
	ok("a_late_confirmation_teaches_the_wait", v._got_ms >= 18000 and not v.ready(), str(v._got_ms))
	far.say('{"t":"got","i":4}')
	await turn(v, far)
	ok("and_the_last_one_opens_the_way", v.ready())
	v.stop()

	# a line of about 60 KB a second and 15 pictures of 20 KB: what is still to come after Stop is the one on its way, no more
	far = Far.new()
	v = View.new()
	v.start("127.0.0.1", far.srv.get_local_port(), "AB12", 0, true, "k0", true)
	await turn(v, far)
	far.say('{"t":"viewing","room":"AB12","seat":0,"pub":true,"private":true}')
	await turn(v, far)
	far.confirms = true
	far.line = 600
	var big := {"w": 240, "h": 160, "z": "p5d", "d": "A".repeat(20000)}
	var t := Time.get_ticks_msec()
	var next := t
	while Time.get_ticks_msec() - t < 4000:
		if Time.get_ticks_msec() >= next:
			next += 66
			v.publish(big)
		v.poll()
		far.poll()
		await create_timer(0.01).timeout
	v.stop()
	var before_stop: int = far.pictures().size()
	far.line = 1 << 20
	for _i in 40:
		far.poll()
		await create_timer(0.005).timeout
	ok("a_slow_line_still_shows_pictures", before_stop >= 4, str(before_stop))
	ok("a_slow_line_holds_no_old_pictures", far.pictures().size() - before_stop <= 1, "%d after Stop" % (far.pictures().size() - before_stop))

	# three players: the relays and apps of before know no numbers and no confirmations
	far = Far.new()
	v = View.new()
	v.start("127.0.0.1", far.srv.get_local_port(), "AB12", 0, true)
	await turn(v, far)
	far.say('{"t":"viewing","room":"AB12","seat":0,"pub":true}')
	await turn(v, far)
	for _n in 3:
		v.publish(pic)
		await turn(v, far)
	ok("a_battle_of_three_waits_for_nobody", far.pictures() == [null, null, null], str(far.pictures()))
	v.stop()

	# the watcher
	far = Far.new()
	v = View.new()
	var shown: Array = []
	v.on_frame = func(m: Dictionary): shown.append(m)
	v.start("127.0.0.1", far.srv.get_local_port(), "AB12", 1, false, "k0", true)
	await turn(v, far)
	far.say('{"t":"viewing","room":"AB12","seat":1,"private":true}')
	var fr := {"t": "fr", "w": pic.w, "h": pic.h, "z": pic.z, "d": pic.d, "i": 5, "from": 1}
	far.say(JSON.stringify(fr))
	await turn(v, far)
	ok("the_watcher_confirms", shown.size() == 1 and far.got[-1] == {"t": "got", "i": 5.0}, str(far.got[-1]))
	var before: int = far.got.size()
	for bad: Variant in [0, -3, "6", 1.0e12, [1], null]:
		fr["i"] = bad
		far.say(JSON.stringify(fr))
		await turn(v, far)
	ok("a_strange_number_is_not_confirmed", far.got.size() == before and v.live, str(far.got.slice(before)))

	# a server that floods: tiny lines, and pictures no larger than a line
	shown.clear()
	var tiny := "{}\n".repeat(20000)
	far.peer.put_data(tiny.to_utf8_buffer())
	await create_timer(0.1).timeout
	v._tcp.poll()
	var had: int = v._in.size()
	v.poll()
	var first: int = v._in.size()
	v.poll()
	ok("a_flood_of_lines_is_read_little_by_little", first > 0 and first - v._in.size() == View.MAX_LINES * 3, "%d %d %d" % [had, first, v._in.size()])
	var worst := 0
	for _i in 200:
		var t0 := Time.get_ticks_usec()
		v.poll()
		worst = maxi(worst, Time.get_ticks_usec() - t0)
	ok("and_never_holds_a_frame", worst < 16000, "%d us" % worst)
	v.stop()
	v.start("127.0.0.1", far.srv.get_local_port(), "AB12", 1, false, "k0", true)
	await turn(v, far)
	far.say('{"t":"viewing","room":"AB12","seat":1,"private":true}')
	await turn(v, far)
	shown.clear()
	var burst := ""
	for n in 20:
		burst += '{"t":"fr","w":240,"h":160,"z":"p5d","d":"A","i":%d}\n' % (n + 1)
	far.peer.put_data(burst.to_utf8_buffer())
	await turn(v, far)
	ok("of_many_at_once_the_newest_is_shown", shown.size() <= 3 and not shown.is_empty() and int(shown[-1]["i"]) == 20, str(shown.size()))
	v.stop()
	await watched_rows()


# The app hands its picture to the connection, past the 15 a second, and the server reads what came
func offer(link: Node, far: Far, img: Image) -> void:
	await create_timer(0.08).timeout
	link.publish(img)
	await turn(link.view, far)


# A battle of three: the fighter's app sends only while the relay says that somebody watches (battle_view.gd `viewers`)
func watched_rows() -> void:
	var far := Far.new()
	var link := Link.new()
	root.add_child(link)
	var still := their_screen()
	var moved := their_screen()
	moved.fill_rect(Rect2i(0, 0, 8, 8), Color.BLACK)
	var st := {"room": "AB12", "battle": {"on": true, "fight": true, "seat": 0, "vk": ""}}
	var port := far.srv.get_local_port()
	const VIEWING := '{"t":"viewing","room":"AB12","seat":0,"pub":true'

	link.on_status(st, "127.0.0.1", port)
	await turn(link.view, far)
	far.say(VIEWING + '}')
	await turn(link.view, far)
	await offer(link, far, still)
	ok("an_older_server_is_sent_to_as_before", far.pictures().size() == 1, str(far.pictures().size()))
	link.on_status({}, "127.0.0.1", port)

	far.got.clear()
	link.on_status(st, "127.0.0.1", port)
	await turn(link.view, far)
	link.publish(still) # encoded before the server answers: it waits, and does not leave
	far.say(VIEWING + ',"viewers":0}')
	await turn(link.view, far)
	var sent: int = link.sent
	for img: Image in [still, moved, still]:
		await offer(link, far, img)
	ok("nothing_is_sent_while_nobody_watches", far.pictures().is_empty() and link.sent == sent, "%d %d" % [far.pictures().size(), link.sent - sent])
	far.say('{"t":"viewers","n":1}')
	await turn(link.view, far)
	await offer(link, far, still)
	ok("who_arrives_gets_a_picture_at_once", far.pictures().size() == 1, str(far.pictures().size()))
	await offer(link, far, still)
	ok("a_still_picture_is_not_sent_again_and_again", far.pictures().size() == 1, str(far.pictures().size()))
	far.say('{"t":"viewers","n":2}')
	await turn(link.view, far)
	await offer(link, far, still)
	ok("a_second_viewer_gets_the_still_picture_at_once", far.pictures().size() == 2, str(far.pictures().size()))
	far.say('{"t":"viewers","n":1}')
	await turn(link.view, far)
	await offer(link, far, still)
	ok("one_of_two_leaving_forces_nothing", far.pictures().size() == 2, str(far.pictures().size()))
	await offer(link, far, moved)
	ok("and_the_other_is_still_sent_to", far.pictures().size() == 3, str(far.pictures().size()))
	far.say('{"t":"viewers","n":0}\n{"t":"viewers","n":1}') # one leaves and another comes, read at once
	await turn(link.view, far)
	await offer(link, far, moved)
	ok("one_who_takes_anothers_place_gets_it_at_once", far.pictures().size() == 4, str(far.pictures().size()))
	for bad: String in ['"0"', '-1', '[0]', 'null', '1e12']:
		far.say('{"t":"viewers","n":%s}' % bad)
	await turn(link.view, far)
	await offer(link, far, still)
	ok("a_strange_number_changes_nothing", far.pictures().size() == 5 and link.view.live, str(far.pictures().size()))
	far.say('{"t":"viewers","n":0}')
	await turn(link.view, far)
	sent = link.sent
	await offer(link, far, moved)
	ok("the_last_one_gone_it_stops", far.pictures().size() == 5 and link.sent == sent, "%d %d" % [far.pictures().size(), link.sent - sent])

	# the line drops: the number of the connection before says nothing about the next one
	far.peer.disconnect_from_host()
	far.peer = null
	far.got.clear()
	var t0 := Time.get_ticks_msec()
	while far.got.is_empty() and Time.get_ticks_msec() - t0 < 8000:
		await turn(link.view, far)
	far.say(VIEWING + '}')
	await turn(link.view, far)
	await offer(link, far, moved)
	ok("after_a_reconnection_to_an_older_server_it_sends", far.pictures().size() == 1, str(far.got))
	link.on_status({}, "127.0.0.1", port)

	# the partner's screen does not go by it: who watches that one confirms its pictures
	far.got.clear()
	link.may_send = func(): return true
	link.on_status({"room": "AB12", "screen": {"role": "pub", "seat": 0, "vk": "k0", "who": "Ana"}}, "127.0.0.1", port)
	await turn(link.view, far)
	far.say(VIEWING + ',"private":true,"viewers":0}')
	await turn(link.view, far)
	far.say('{"t":"viewers","n":0}')
	await turn(link.view, far)
	await offer(link, far, still)
	ok("the_partners_screen_is_as_before", far.pictures() == [1], str(far.pictures()))
	link.on_status({}, "127.0.0.1", port)
	link.pic.free()
	link.free()


## Whom the screen is shared with: kept beside the setting, forgotten when the player chooses again, told to the game
func whom_rows() -> void:
	const ANA := "00112233445566ff"
	const BEA := "ff66554433221100"
	var s := Settings.new()
	ok("off_nobody_is_noted", not s.note_screen_for(ANA) and s.screen_for == "")
	s.set_value("own_screen", true, "")
	ok("the_partner_is_noted", s.note_screen_for(ANA) and s.screen_for == ANA and not s.note_screen_for(ANA))
	for bad: Variant in [7, null, [ANA], "zz112233445566ff", ANA + "0"]:
		ok("whom_%s_is_nobody" % str(bad).left(20), Settings.clean_whom(bad) == "")
	ok("unnamed_is_kept_apart", Settings.clean_whom("?") == "?")
	var cfg := ConfigFile.new()
	s.save_personal(cfg)
	var again := Settings.new()
	again.load_personal(cfg)
	ok("it_is_there_the_next_time", again.values["own_screen"] == true and again.screen_for == ANA)
	ok("the_game_is_told", PortalFile.screen_for_call(again.screen_for) == "if coop.client.screen_for then coop.client:screen_for(\"%s\") end" % ANA,
			PortalFile.screen_for_call(again.screen_for))
	again.set_value("own_screen", true, "")
	ok("the_same_choice_changes_nothing", again.screen_for == ANA)
	again.set_value("own_screen", false, "")
	again.set_value("own_screen", true, "")
	ok("chosen_again_it_is_for_whoever_is_there", again.screen_for == "" and again.note_screen_for(BEA))
	ok("the_player_is_told_why_it_went_off", Notices.refused_text("new_partner", "Screen sharing") != "")


func find_named(n: Node, nm: String, out: Array) -> Array:
	if n.name == nm:
		out.append(n)
	for c in n.get_children():
		find_named(c, nm, out)
	return out


func texts(n: Node, out: Array) -> Array:
	if n is Label:
		out.append((n as Label).text)
	elif n is Button:
		out.append((n as Button).text)
	for c in n.get_children():
		texts(c, out)
	return out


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


func new_main() -> Node:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.core = FakeCore.new()
	main.touch = true
	main.playing_local = true # no voice chat node in a check (its extension is not loaded headless)
	main._game_screen()
	await process_frame
	return main


func card_rows() -> void:
	var main = await new_main()
	var ov: Control = main.watch_overlay
	ok("no_panel_without_a_watch", ov != null and not ov.visible and ov.get_child_count() == 0)
	var base := {"in_room": true, "room": "AB12", "host": true, "partner": true}
	main._on_status(base.merged({"watch": MID}))
	await process_frame
	ok("panel_shows_on_a_watch", ov.visible and find_named(ov, "watch_card", []).size() == 1)
	var all := texts(ov, [])
	ok("the_partners_name_is_the_tag", _text_of(ov, "watch_tag_0") == "Ana" and _text_of(ov, "watch_tag_1") == "Foe", str(all))
	ok("both_mons_and_their_hp", find_named(ov, "watch_mon_0", []).size() == 1 and find_named(ov, "watch_mon_1", []).size() == 1 and "HP 31 / 60" in all and "HP 13 / 13" in all, str(all))
	ok("names_and_levels", "MUDKIP  Lv 20" in all and "ZIGZAGOON  Lv 2" in all, str(all))
	ok("status_tag", "Poisoned" in all, str(all))
	ok("battle_text_lines", find_named(ov, "watch_line_2", []).size() == 1 and "MUDKIP used TACKLE!" in all, str(all))
	var bar: ProgressBar = find_named(ov, "watch_hp_0", [])[0]
	ok("hp_bar_value", int(bar.value) == 31 and int(bar.max_value) == 60)
	var shown := ov.get_child(0)
	var hp := MID.duplicate(true)
	hp["m"][0]["h"] = 12
	main._on_status(base.merged({"watch": hp}))
	await process_frame
	ok("an_hp_change_rebuilds_the_card", ov.get_child(0) != shown and int((find_named(ov, "watch_hp_0", [])[0] as ProgressBar).value) == 12)
	var again := ov.get_child(0)
	main._on_status(base.merged({"watch": hp}))
	await process_frame
	ok("the_same_status_keeps_the_card", ov.get_child(0) == again)
	main._on_status(base.merged({"watch": ENDED}))
	await process_frame
	all = texts(ov, [])
	ok("ended_shows_the_result", "Won the battle" in all, str(all))
	main._on_status(base.merged({"watch": REFUSED}))
	await process_frame
	all = texts(ov, [])
	ok("refused_says_so_and_has_no_mons", "Ana does not want to be watched." in all.map(func(t): return (t as String).replace("\n", " ")) and find_named(ov, "watch_mon_0", []).size() == 0, str(all))
	var core: FakeCore = main.core
	var btn: Button = find_named(ov, "watch_close", [])[0]
	btn.pressed.emit()
	await process_frame
	ok("close_runs_watch_stop", core.lua.has("coop.watch_stop()"), str(core.lua))
	ok("close_hides_the_panel", not ov.visible and ov.get_child_count() == 0)
	main._on_status(base.merged({"watch": MID}))
	main._on_status(base)
	await process_frame
	ok("a_status_without_watch_closes_it", not ov.visible)
	main._on_status(base.merged({"watch": MID}))
	await show_picture(main)
	var framed := find_named(ov, "watch_picture", [])
	ok("the_partners_screen_takes_the_summarys_place", framed.size() == 1 and find_named(ov, "watch_mon_0", []).is_empty(), str(texts(ov, [])))
	ok("it_is_in_a_frame_with_their_name", _text_of(ov, "watch_screen_name") == "Ana" and framed.size() == 1 and (framed[0] as TextureRect).texture != null)
	main.watch_state.full = true
	main.menu_ctl._watch_changed()
	await _wait(3)
	framed = find_named(ov, "watch_picture", [])
	ok("the_full_card_frames_it_too", framed.size() == 1 and (framed[0] as Control).size.x < ov.size.x * 0.9 and _text_of(ov, "watch_screen_name") == "Ana")
	main.watch_state.full = false
	if main.watch_state.set_picture(null):
		main.menu_ctl._watch_changed()
	await _wait(3)
	ok("without_frames_the_summary_is_back", find_named(ov, "watch_picture", []).is_empty() and find_named(ov, "watch_mon_0", []).size() == 1)
	main._on_status(base)
	await _wait(3)
	core.lua.clear()
	main._on_status(base.merged({"screen": SEEN}))
	await _wait(3)
	var told_by: CanvasLayer = main.share_sign
	ok("the_watched_player_is_told", told_by.visible and _text_of(told_by, "watch_sign_text").replace("\n", " ") == "Maximilian is watching your screen", str(texts(told_by, [])))
	var stops := find_named(told_by, "watch_sign_stop", [])
	ok("with_a_stop_that_takes_no_focus", stops.size() == 1 and (stops[0] as Button).focus_mode == Control.FOCUS_NONE)
	if stops.size() == 1:
		(stops[0] as Button).pressed.emit()
	await _wait(3)
	ok("stop_tells_the_script_and_hides_the_sign", core.lua.has("coop.screen_stop()") and not told_by.visible, str(core.lua))
	main._on_status(base.merged({"screen": SEEN}))
	await _wait(3)
	ok("it_stays_away_after_stop", not told_by.visible and main.battle_link.role == "")
	main._on_status(base)
	var codes := Lang.CODES.slice(1)
	for c in codes:
		Lang.set_code(c)
		var s := State.new()
		s.take_status({"watch": ENDED})
		var t := texts(WatchPanel.build(s, func(): pass), [])
		ok("translated_" + c, not ("Won the battle" in t) and not ("The battle is over." in t) and not ("Small card" in t and c != "en") and t.size() >= 4, str(t))
	Lang.set_code("en")


func _text_of(n: Node, nm: String) -> String:
	var found := find_named(n, nm, [])
	return (found[0] as Label).text if not found.is_empty() else ""


func _wait(frames: int) -> void:
	for i in frames:
		await process_frame


## The game screen as on one of SCREENS, with one of TEXTS
func screen_main(sc: Array, tx: Array) -> Node:
	await _wait(10) # a window that has just started takes its size late
	UIScale.fake = UIScale.parse_fake("w=%d,h=%d,dpi=%d,handheld=%d" % [sc[1], sc[2], sc[3], 1 if sc[4] else 0])
	root.size = Vector2i(sc[1], sc[2])
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	if main.setup_screen != null:
		main.setup_screen.finished.emit(SetupAssistant.DONE)
		await process_frame
	Settings.set_ui_size(main.cfg, tx[1])
	UiPrefs.set_value("text_scale", tx[2])
	UiPrefs.apply()
	main.core = FakeCore.new()
	main.touch = sc[4]
	main.playing_local = true
	main.lobby.hide()
	main._game_screen()
	main._fit_scale()
	await _wait(4)
	return main


func drop(main: Node) -> void:
	main.queue_free()
	await _wait(2)


func card_of(main: Node, nm := "watch_card") -> Control:
	var found := find_named(main.share_sign if nm.begins_with("watch_sign") else main.watch_overlay, nm, [])
	return found[0] if not found.is_empty() else null


func status(main: Node, watch: Variant) -> void:
	var st := {"in_room": true, "room": "AB12", "host": true, "partner": true}
	if watch != null:
		st["watch"] = watch
	main._on_status(st)
	await _wait(3)


## What the card covers that it must not: the game's text box (the bottom 48 of its 160 lines), the player's character (the 32x32 of the game's
## pixels in its middle), with the partner's screen in a wide window the whole middle third, a touch control, outside the safe frame
func covered(main: Node, nm := "watch_card", character := true) -> String:
	var card := card_of(main, nm)
	if card == null:
		return "no card"
	var r := card.get_global_rect()
	var pic: Rect2 = main.screen.get_global_rect()
	var out: Array = []
	if r.intersects(Rect2(pic.position.x, pic.position.y + pic.size.y * 0.7, pic.size.x, pic.size.y * 0.3)):
		out.append("text box")
	var body := Vector2.ONE * 32.0 * pic.size.x / 240.0
	if character and r.intersects(Rect2(pic.get_center() - body / 2.0, body)):
		out.append("character")
	if not find_named(card, "watch_picture", []).is_empty() and root.size.x > root.size.y \
			and r.intersects(Rect2(pic.position.x + pic.size.x / 3.0, pic.position.y, pic.size.x / 3.0, pic.size.y)):
		out.append("middle third")
	if main.pad != null and main.pad.visible:
		for n in main.pad.controls:
			var c: Control = main.pad.controls[n]
			if c.visible and r.intersects(c.get_global_rect()):
				out.append(n)
	if not main.game_ctl._safe().grow(0.5).encloses(r):
		out.append("safe frame")
	return "" if out.is_empty() else "%s card=%s picture=%s view=%s" % [out, r, pic, main.watch_overlay.size]


## The Control of the watch overlay under the pointer at `at` (a mouse move there), null when the game keeps the pointer
func hovered(main: Node, at: Vector2) -> Control:
	var ev := InputEventMouseMotion.new()
	ev.position = at
	ev.global_position = at
	root.push_input(ev, true)
	var c := root.gui_get_hovered_control()
	return c if c != null and (c == main.watch_overlay or main.watch_overlay.is_ancestor_of(c)) else null


func click(at: Vector2) -> void:
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = at
		ev.global_position = at
		root.push_input(ev, true)
	await _wait(4)


func joy(button: int) -> void:
	for down in [true, false]:
		var ev := InputEventJoypadButton.new()
		ev.button_index = button
		ev.pressed = down
		Input.parse_input_event(ev)
		await _wait(2)


## The joypad button that is the menus' A (ui_accept) or back (ui_cancel): the GBA's A and B as the controller settings have them
func pad_button(action: String) -> int:
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadButton:
			return (e as InputEventJoypadButton).button_index
	return -1


func layout_rows() -> void:
	(WatchPanel as GDScript).set("result_seconds", 30.0)
	for sc: Array in SCREENS:
		for tx: Array in TEXTS:
			var main = await screen_main(sc, tx)
			var tag := "%s_%s" % [sc[0], tx[0]]
			for c: String in ["en", "de", "ru"]:
				Lang.set_code(c)
				for f: Array in [["mid", MID], ["long", LONG], ["ended", ENDED], ["refused", REFUSED], ["waiting", {"who": "Maximilian", "state": "waiting"}]]:
					await status(main, null)
					await status(main, f[1])
					var why := covered(main)
					ok("free_%s_%s_%s" % [tag, c, f[0]], why == "", why)
			for c: String in ["en", "de", "ru"]:
				Lang.set_code(c)
				await status(main, null)
				await status(main, LONG)
				await show_picture(main)
				var why := covered(main)
				ok("free_%s_%s_screen" % [tag, c], why == "", why)
				var shown := find_named(main.watch_overlay, "watch_picture", [])
				var own: float = main.screen.size.x
				ok("their_screen_is_smaller_than_ones_own_%s_%s" % [tag, c], shown.size() == 1 and (shown[0] as Control).size.x >= 119.0
					and (shown[0] as Control).size.x < own, "%s own=%s" % [(shown[0] as Control).size if shown.size() == 1 else "no picture", own])
				var x_box := card_of(main, "watch_close").get_global_rect()
				var name_box := card_of(main, "watch_screen_name").get_global_rect() if card_of(main, "watch_screen_name") != null else Rect2()
				ok("the_x_is_in_the_names_row_%s_%s" % [tag, c], name_box.get_center().y > x_box.position.y and name_box.get_center().y < x_box.end.y
					and name_box.size.x >= 60.0 and name_box.end.x <= x_box.position.x, "%s %s" % [name_box, x_box])
				await status(main, null)
				main._on_status({"in_room": true, "room": "AB12", "host": true, "partner": true, "screen": SEEN})
				await _wait(3)
				why = covered(main, "watch_sign")
				ok("free_%s_%s_sign" % [tag, c], why == "", why)
				main._on_status({"in_room": true, "room": "AB12", "host": true, "partner": true, "screen": SEEN, "watch": MID})
				await _wait(3)
				var both := [card_of(main), card_of(main, "watch_sign")]
				ok("the_sign_and_the_card_side_by_side_%s_%s" % [tag, c], both[0] != null and both[1] != null and not (both[0] as Control).get_global_rect().intersects((both[1] as Control).get_global_rect()),
					"%s %s" % [both[0].get_global_rect() if both[0] else null, both[1].get_global_rect() if both[1] else null])
				why = covered(main, "watch_card", false) + covered(main, "watch_sign", false) # both at once: this player is in a battle too, where no character stands
				ok("free_%s_%s_sign_and_card" % [tag, c], why == "", why)
				await status(main, null)
				main.share_sign.dismiss()
			Lang.set_code("en")
			await status(main, MID)
			var card := card_of(main)
			var small: float = card.size.x * card.size.y / (main.watch_overlay.size.x * main.watch_overlay.size.y)
			ok("the_card_is_small_" + tag, small < 0.3, "%.2f %s" % [small, card.get_global_rect()])
			ok("the_partners_name_is_the_tag_" + tag, _text_of(main.watch_overlay, "watch_tag_0") == "Ana")
			if (sc[0] as String).begins_with("desk"): # the band beside the picture is narrow and tall: the line wraps, it is not cut
				var said: String = (MID.tx as Array).back()
				var shown := _text_of(main.watch_overlay, "watch_line_%d" % ((MID.tx as Array).size() - 1)).replace("\n", " ")
				ok("the_battle_line_reads_whole_" + tag, shown == said, shown)
				await status(main, REFUSED)
				var no := _text_of(main.watch_overlay, "watch_headline").replace("\n", " ")
				ok("the_refusal_reads_whole_" + tag, no == "Ana does not want to be watched.", no)
				await status(main, MID)
			var pic: Rect2 = main.screen.get_global_rect()
			var free_point := Vector2(pic.get_center().x, pic.position.y + pic.size.y * 0.85)
			ok("the_pointer_passes_outside_the_card_" + tag, hovered(main, free_point) == null, str(hovered(main, free_point)))
			if main.pad != null:
				var a: Control = main.pad.controls["A"]
				main.pad.press(7, a.get_global_rect().get_center(), Time.get_ticks_msec())
				ok("a_touch_key_works_under_the_watch_" + tag, main.pad.mask != 0)
				main.pad.lift(7)
			await drop(main)
	await behaviour_rows()


func behaviour_rows() -> void:
	var main = await screen_main(SCREENS[0], TEXTS[0])
	var core: FakeCore = main.core
	Lang.set_code("en")
	await status(main, MID)
	var takes: Array = main.watch_overlay.find_children("*", "Control", true, false).filter(func(c): return (c as Control).focus_mode != Control.FOCUS_NONE)
	ok("nothing_in_the_card_takes_the_focus", takes.is_empty(), str(takes))
	await joy(pad_button("ui_accept"))
	ok("a_pads_a_does_not_close_it", main.watch_state.active and not core.lua.has("coop.watch_stop()"), str(core.lua))
	await status(main, null)
	await status(main, MID)
	var card := card_of(main)
	await click(card.get_global_rect().position + Vector2(20, 20))
	card = card_of(main)
	ok("a_tap_opens_the_full_card", card != null and card.size.is_equal_approx(main.watch_overlay.size) and find_named(card, "watch_smaller", []).size() == 1, str(card.size if card else null))
	await status(main, null)
	await status(main, MID)
	card = card_of(main)
	ok("the_full_card_is_remembered", card != null and card.size.is_equal_approx(main.watch_overlay.size))
	await click(Vector2(30, 30))
	card = card_of(main)
	ok("another_tap_brings_the_small_one", card != null and card.size.y < main.watch_overlay.size.y * 0.5 and find_named(card, "watch_smaller", []).is_empty(), str(card.size if card else null))
	await joy(pad_button("ui_cancel"))
	ok("back_under_the_small_card_is_the_games", main.watch_state.active and not core.lua.has("coop.watch_stop()"), str(core.lua))
	main.watch_state.full = true
	await joy(pad_button("ui_cancel"))
	ok("back_makes_the_full_card_small", main.watch_state.active and not main.watch_state.full and not core.lua.has("coop.watch_stop()"), str(core.lua))
	main.menu_ctl._toggle_menu()
	await _wait(2)
	var stop: Array = main.menu_box.find_children("*", "Button", true, false).filter(func(b): return b.text == "Stop watching")
	ok("the_menu_can_stop_it", stop.size() == 1)
	if stop.size() == 1:
		stop[0].pressed.emit()
	await _wait(2)
	ok("the_menu_stops_it", not main.watch_state.active and not main.menu.visible and core.lua.has("coop.watch_stop()"), str(core.lua))
	core.lua.clear()
	(WatchPanel as GDScript).set("result_seconds", 0.3)
	await status(main, ENDED)
	ok("the_result_is_shown_first", main.watch_overlay.visible and _text_of(main.watch_overlay, "watch_result") == "Won the battle")
	await create_timer(0.8).timeout
	await _wait(2)
	ok("it_closes_by_itself_after_the_result", not main.watch_overlay.visible and core.lua.has("coop.watch_stop()"), str(core.lua))
	await drop(main)


# One PNG per screen, theme, text size and state: <screen>-<theme>-<text>-<state>-<lang>.png. COOP_SHOTS_INFO = {"screen": <name in SCREENS>}
func shots() -> void:
	var out_dir := OS.get_environment("COOP_SHOTS_OUT")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	var found := SCREENS.filter(func(e): return parsed is Dictionary and e[0] == parsed.get("screen"))
	if out_dir == "" or found.is_empty():
		printerr("check_watch: run it through node portal/watch-shots.mjs")
		failed += 1
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	(WatchPanel as GDScript).set("result_seconds", 600.0)
	var sc: Array = found[0]
	var fixtures := [["mid", MID], ["long", LONG], ["ended", ENDED], ["refused", REFUSED]]
	var only := OS.get_environment("COOP_SHOTS_ONLY") # "screen": only the partner's screen and the sign
	for tx: Array in TEXTS:
		var main = await screen_main(sc, tx)
		for theme: String in ["dark", "light"]:
			UiPrefs.choose_theme(theme)
			var states: Array = fixtures + ([["full", MID]] if tx[0] == "normal" else [])
			states += [["screen", MID], ["sign", null]] + ([["fullscreen", MID]] if tx[0] == "normal" else [])
			for f: Array in states:
				if only == "screen" and not f[0] in ["screen", "sign", "fullscreen"]:
					continue
				main.watch_state.full = (f[0] as String).begins_with("full")
				await status(main, null)
				if f[0] == "sign":
					main._on_status({"in_room": true, "room": "AB12", "host": true, "partner": true, "screen": SEEN})
					await _wait(3)
				else:
					await status(main, f[1])
				if (f[0] as String).ends_with("screen"):
					await show_picture(main)
				await RenderingServer.frame_post_draw
				root.get_texture().get_image().save_png(out_dir.path_join("%s-%s-%s-%s-%s.png" % [sc[0], theme, tx[0], f[0], Lang.code]))
				count += 1
				await status(main, null)
				main.share_sign.dismiss()
		await drop(main)
