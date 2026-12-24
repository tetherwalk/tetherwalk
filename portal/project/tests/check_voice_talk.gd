# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree
# Who is talking (voice_talk.gd). First the box alone with a fake voice object: silent, talking, silent, the own microphone, two talkers, the
# switch off, voice off; it takes no click and no focus and does nothing while nothing changes. Then the real game screen (no ROM, no network):
# the box is made and freed with the voice node, stays in the safe frame and off every touch key at several sizes, and the room page of a Local
# game across two devices has a line per other player (a game on one computer has none).
# Prints "VT name=PASS|FAIL detail" and "VT done failed=N". COOP_PORTAL_CFG must be a scratch file (the test makes one).

const UITheme := preload("res://ui_theme.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const VoiceChat := preload("res://voice_chat.gd")
const VoicePrefs := preload("res://voice_prefs.gd")
const VoiceTalk := preload("res://voice_talk.gd")
const SafeFrame := preload("res://safe_frame.gd")
const BetaScope := preload("res://beta_scope.gd")
const Lang := preload("res://lang.gd")

const VIEWS := [Vector2(360, 800), Vector2(320, 568), Vector2(960, 540), Vector2(800, 360), Vector2(1366, 768)]

var failed := 0


class FakeVoice extends RefCounted:
	var state: int = VoiceChat.State.ON
	var seat := 0
	var sending := false
	var talking := {}

	func is_sending() -> bool:
		return sending

	func is_talking(s: int) -> bool:
		return talking.get(s, false)


class FakeCore extends RefCounted:
	func get_audio_rate() -> int:
		return 44100

	func set_keys(_m: int) -> void:
		pass

	func run_frame() -> void:
		pass

	func get_image() -> Image:
		return Image.create(240, 160, false, Image.FORMAT_RGBA8)

	func take_audio() -> PackedVector2Array:
		var a := PackedVector2Array()
		a.resize(738)
		return a

	func take_logs() -> PackedStringArray:
		return PackedStringArray()

	func run_lua(_code: String) -> bool:
		return true

	func unload() -> void:
		pass


func ok(name: String, cond: bool, detail := "") -> void:
	print("VT %s=%s %s" % [name, "PASS" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _init() -> void:
	BetaScope.active = false
	run()


func settle(n := 6) -> void:
	for i in n:
		await process_frame


func run() -> void:
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_voice_talk: set COOP_PORTAL_CFG to a scratch file (the test does): refusing to touch the real portal.cfg")
		quit(2)
		return
	UiPrefs.cfg = ConfigFile.new()
	Lang.set_code("en")
	await alone()
	await in_game()
	print("VT done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


func alone() -> void:
	var voice := FakeVoice.new()
	var box := VoiceTalk.new()
	box.voice = voice
	box.name_of = func(s: int): return "Ada" if s == 1 else "Player %d" % (s + 1)
	root.add_child(box)
	box.tick()
	ok("silent_is_not_there", not box.visible and box.changes == 0)
	voice.talking = {1: true}
	box.tick()
	ok("talking_shows_the_name", box.visible and box.text == "Ada is talking", box.text)
	var seen := box.changes
	for i in 20:
		box.tick()
	ok("nothing_changes_nothing_is_done", box.changes == seen)
	ok("takes_no_click_and_no_focus", box.mouse_filter == Control.MOUSE_FILTER_IGNORE and box.focus_mode == Control.FOCUS_NONE)
	voice.talking = {}
	box.tick()
	ok("silent_again_it_goes", not box.visible)
	voice.sending = true
	box.tick()
	ok("own_microphone_is_said", box.visible and box.text == "Your microphone is sending", box.text)
	voice.sending = false
	voice.talking = {1: true, 2: true}
	box.tick()
	ok("two_talkers_one_line_each", box.text == "Ada is talking\nPlayer 3 is talking", box.text)
	await create_timer(0.3).timeout
	voice.talking = {}
	await create_timer(0.3).timeout
	ok("it_looks_by_itself", not box.visible)
	voice.talking = {1: true}
	voice.sending = true
	box.set_on(false)
	box.tick()
	ok("switch_off_hides_it", not box.visible)
	box.set_on(true)
	ok("switch_on_shows_it_again", box.visible)
	voice.state = VoiceChat.State.OFF
	box.tick()
	ok("voice_off_hides_it", not box.visible)
	var line := VoiceTalk.Line.new(voice, 1, "Ada")
	root.add_child(line)
	voice.talking = {}
	line.tick()
	ok("room_line_silent", line.text == "Ada: silent", line.text)
	voice.talking = {1: true}
	line.tick()
	ok("room_line_talking", line.text == "Ada: talking", line.text)
	box.queue_free()
	line.queue_free()
	var chat := VoiceChat.new()
	chat.state = VoiceChat.State.ON
	ok("no_packet_no_sending", not chat.is_sending())
	chat._sent_at = Time.get_ticks_msec()
	ok("a_fresh_packet_is_sending", chat.is_sending())
	chat._sent_at = maxi(Time.get_ticks_msec() - VoiceChat.TALK_MS - 1, 1)
	await create_timer(0.01).timeout
	ok("an_old_packet_is_not", not chat.is_sending())
	chat.free()
	ok("switch_is_on_by_default", VoicePrefs.value("show_talking") == true)


# the box of the real game screen: inside the safe frame, on no touch key
func placed_well(main: Control, box: Control, tag: String) -> void:
	var view: Vector2 = main.get_viewport_rect().size
	var safe := SafeFrame.rect(view).grow(0.5)
	var r := box.get_global_rect()
	ok("inside_safe_frame_%s" % tag, box.visible and safe.encloses(r), "%s in %s" % [r, safe])
	var hit := ""
	if main.pad != null:
		for n in main.pad.controls:
			var c: Control = main.pad.controls[n]
			if c.is_visible_in_tree() and c.get_global_rect().intersects(r):
				hit += "%s %s " % [n, c.get_global_rect()]
	ok("off_the_keys_%s" % tag, hit == "", "%s over %s" % [r, hit])


func in_game() -> void:
	for v: Vector2 in VIEWS:
		for cut in [false, true]:
			var tag := "%dx%d%s" % [int(v.x), int(v.y), "_cutout" if cut else ""]
			SafeFrame.probe = [48, 40, 48, 24] if cut else []
			var vp := SubViewport.new()
			vp.size = Vector2i(v)
			root.add_child(vp)
			var host := Control.new()
			host.theme = UITheme.build()
			host.set_anchors_preset(Control.PRESET_FULL_RECT)
			vp.add_child(host)
			var main = load("res://main.tscn").instantiate()
			host.add_child(main)
			await settle()
			Lang.set_code("en")
			main.core = FakeCore.new()
			main.online_rooms = true
			main.touch = v.x < 1000.0
			main._game_screen()
			var status := {"in_room": true, "host": true, "partner": true, "room": "ABCD", "settings": {}}
			main._on_status(status)
			await settle()
			var box: Control = main.flow_ctl.voice_talk
			if main.voice == null or box == null:
				ok("made_with_the_voice_node_%s" % tag, false, "voice %s box %s" % [main.voice, box])
			else:
				ok("made_with_the_voice_node_%s" % tag, box.get_parent() == main.game and box.get_index() < main.menu.get_index() and not box.visible)
				var fake := FakeVoice.new()
				fake.talking = {1: true, 2: true}
				fake.sending = true
				box.voice = fake
				box.tick()
				await settle()
				placed_well(main, box, tag)
				if v == VIEWS[0] and not cut:
					await room_page(main, status)
			host.queue_free()
			vp.queue_free()
			await settle(2)
	SafeFrame.probe = []


func room_page(main: Control, status: Dictionary) -> void:
	main.online_rooms = false
	main.playing_local = true
	main.server_text = "10.255.254.253:8765" # another device's host: a Local game across two devices
	main._on_status(status)
	await settle()
	main.voice.state = VoiceChat.State.ON
	main.voice._joined_at = Time.get_ticks_msec()
	main.menu_page = "room"
	main.menu_ctl._fill_menu()
	var line: Label = main.menu_box.find_child("VoiceSeat1", true, false)
	ok("local_room_page_has_the_other_player", line != null and line.text == "Player 2: silent" and main.menu_box.find_child("VoiceSeat0", true, false) == null, str(line.text if line else null))
	main.server_text = "127.0.0.1:8765"
	main.menu_ctl._fill_menu()
	await settle()
	ok("one_computer_room_page_has_no_voice", main.menu_box.find_child("VoiceStatus", true, false) == null)
	main._on_status({"in_room": false, "settings": {}})
	await settle()
	ok("freed_with_the_voice_node", main.voice == null and main.flow_ctl.voice_talk == null and main.game.find_child("VoiceTalking", false, false) == null)
