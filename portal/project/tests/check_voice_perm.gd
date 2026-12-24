# SPDX-License-Identifier: GPL-3.0-or-later

# The microphone permission's REAL request path (voice_perm.gd), on a fake Android: no `test_answer`, so the name comparison, the signal handler
# and the already-granted path all run. Regression for "accepting the microphone permission never turned voice chat on" (the engine reports
# `android.permission.RECORD_AUDIO`, the code compared with `RECORD_AUDIO`). Then the whole path a player takes in the lobby, on the real
# screens: Settings > Network, the switch, the privacy text, the system's answer.
# Run: godot --headless --path portal/project --script res://tests/check_voice_perm.gd      Prints "VPERM name=ok|FAIL" and "VPERM done failed=N".
extends SceneTree

const VoicePerm := preload("res://voice_perm.gd")
const VoicePrefs := preload("res://voice_prefs.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const Lang := preload("res://lang.gd")
const VoiceMeter := preload("res://voice_meter.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const KEYS := ["on", "mode", "vol_1", "vol_2", "vol_3", "privacy_seen", "mic_card_seen"]
const FULL := "android.permission.RECORD_AUDIO"
const SHORT := "RECORD_AUDIO"

var failed := 0
var host: Node
var calls: Array = []


func ok(name: String, cond: bool, detail := "") -> void:
	print("VPERM %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func fresh() -> void:
	calls = []
	VoicePerm.test_answer = ""
	VoicePerm.test_platform = "Android"
	VoicePerm.test_granted = PackedStringArray()
	VoicePerm.test_requested = PackedStringArray()
	VoicePerm.test_released = 0
	VoicePerm.test_declared = true # the voice test APK; build_shows() fakes the release one
	VoicePerm.asked = 0
	VoicePerm._pending = {}
	for c in on_request_permissions_result.get_connections():
		on_request_permissions_result.disconnect(c.callable)


func ask() -> void:
	VoicePerm.request(host, func(g: bool): calls.append(g))


func _init() -> void:
	host = Node.new()
	root.add_child(host)
	await process_frame
	# both name forms count as granted
	fresh()
	ok("nothing_granted", not VoicePerm.granted())
	VoicePerm.test_granted = PackedStringArray([SHORT])
	ok("short_name_granted", VoicePerm.granted())
	VoicePerm.test_granted = PackedStringArray([FULL])
	ok("full_name_granted", VoicePerm.granted())
	VoicePerm.test_granted = PackedStringArray(["android.permission.CAMERA"])
	ok("another_permission_is_not_the_microphone", not VoicePerm.granted())
	# accept, the engine's full name
	fresh()
	ask()
	ok("accept_asks_the_system_once", VoicePerm.test_requested.size() == 1 and calls.is_empty())
	on_request_permissions_result.emit(FULL, true)
	ok("accept_full_name_calls_done_true_once", calls == [true], str(calls))
	on_request_permissions_result.emit(FULL, true)
	ok("a_late_repeat_does_not_call_done_again", calls == [true], str(calls))
	ok("accept_closes_the_recorder_the_engine_opened_once", VoicePerm.test_released == 1, str(VoicePerm.test_released))
	# accept, the short name
	fresh()
	ask()
	on_request_permissions_result.emit(SHORT, true)
	ok("accept_short_name_calls_done_true_once", calls == [true], str(calls))
	# refusal, both forms
	fresh()
	ask()
	on_request_permissions_result.emit(FULL, false)
	ok("refusal_full_name_calls_done_false_once", calls == [false], str(calls))
	ok("refusal_closes_no_recorder", VoicePerm.test_released == 0, str(VoicePerm.test_released))
	fresh()
	ask()
	on_request_permissions_result.emit(SHORT, false)
	ok("refusal_short_name_calls_done_false_once", calls == [false], str(calls))
	# an unrelated permission's answer neither calls done nor loses the handler
	fresh()
	ask()
	on_request_permissions_result.emit("android.permission.CAMERA", true)
	ok("unrelated_answer_does_not_call_done", calls.is_empty(), str(calls))
	on_request_permissions_result.emit(FULL, true)
	ok("the_microphone_answer_after_an_unrelated_one_still_arrives", calls == [true], str(calls))
	# already granted: done at once, nothing asked, no signal needed
	fresh()
	VoicePerm.test_granted = PackedStringArray([FULL])
	ask()
	ok("already_granted_calls_done_true_at_once", calls == [true] and VoicePerm.test_requested.is_empty(), str(calls))
	# two requests in flight: one system request, one answer, one done
	fresh()
	ask()
	ask()
	ok("two_in_flight_ask_the_system_once", VoicePerm.test_requested.size() == 1, str(VoicePerm.test_requested))
	on_request_permissions_result.emit(FULL, true)
	ok("two_in_flight_open_the_microphone_once", calls == [true], str(calls))
	# after the answer a new request works again
	ask()
	ok("a_later_request_is_sent_again", VoicePerm.test_requested.size() == 2, str(VoicePerm.test_requested))
	await lobby_path()
	await build_shows("release_apk", "Android", false, false)
	await build_shows("voice_apk", "Android", true, true)
	await build_shows("pc", "Linux", false, true)
	await failure_says_why()
	await meter_outlives_the_chat()
	fresh()
	VoicePerm.test_platform = ""
	print("VPERM done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


func switch_of(s: Node) -> BaseButton:
	var sec := s.find_child("VoiceSection", true, false)
	if sec == null:
		return null
	for c in sec.find_children("*", "CheckBox", true, false):
		return c # the first row of the Voice section is the Voice chat switch
	return null


# A microphone test started while the chat runs reads the chat's level; when the chat stops the bar must not stay where it was
func meter_outlives_the_chat() -> void:
	var level: Array = [-20.0] # input_level_db while the chat is on, null once it is not
	var meter := VoiceMeter.new()
	meter.ext_db = func(): return level[0]
	root.add_child(meter)
	meter.start()
	await frames()
	ok("meter_shows_the_chat_level", is_equal_approx(meter.db, -20.0), str(meter.db))
	level[0] = null
	await frames()
	ok("meter_does_not_freeze_when_the_chat_stops", meter.db <= VoiceMeter.FLOOR_DB, str(meter.db))
	# its own microphone is open now; a chat that starts takes it over, and the bar shows the chat's level again
	ok("meter_opens_its_own_microphone", AudioServer.get_bus_index(VoiceMeter.BUS) >= 0)
	level[0] = -30.0
	await frames()
	ok("meter_leaves_the_microphone_to_a_chat_that_starts", AudioServer.get_bus_index(VoiceMeter.BUS) < 0 and meter.running, str(meter.running))
	ok("meter_shows_the_new_chat_level", is_equal_approx(meter.db, -30.0), str(meter.db))
	meter.queue_free()
	await frames()


func frames(n := 6) -> void:
	for i in n:
		await process_frame


# Every place that shows something about voice, on one kind of build: all of them there (`shown`) or none. Settings (the Voice section
# and the voice volume row), the in-game room page and the voice node itself (without it the V key does nothing).
func build_shows(build: String, platform: String, declared: bool, shown: bool) -> void:
	fresh()
	VoicePerm.test_platform = platform
	VoicePerm.test_declared = declared
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await frames()
	main.online_rooms = true
	main.voice_mic = false
	main._open_settings("Network")
	await frames()
	var s: Node = null
	for c in main.get_children():
		if c.get_script() == load("res://settings_screen.gd"):
			s = c
	ok(build + "_settings_open", s != null)
	if s != null:
		ok(build + "_voice_section", (s.find_child("VoiceSection", true, false) != null) == shown)
		var volume := s.find_children("*", "Label", true, false).filter(func(l): return l.text == Lang.t("Voice chat volume"))
		ok(build + "_voice_volume_row", volume.is_empty() != shown, str(volume.size()))
	var room := {"in_room": true, "room": "ABCD"}
	main.status = room
	main.menu = PanelContainer.new() # the box the page lives in: the code cover watches it
	main.menu_box = VBoxContainer.new()
	main.menu.add_child(main.menu_box)
	main.add_child(main.menu)
	main.menu_ctl._fill_room_page()
	for part in ["VoiceStatus", "VoiceOutside"]:
		ok(build + "_room_page_" + part, (main.menu_box.find_child(part, true, false) != null) == shown)
	main.flow_ctl._voice_status(room)
	ok(build + "_voice_node", (main.voice != null) == shown)
	if shown:
		await talk_ends_with_the_room(build, main, room)
	main.queue_free()
	await frames()


# Push to talk is let go when the room ends, when voice is switched off and when the key's release goes to another window: the next
# voice chat must never start with the microphone already sending.
func talk_ends_with_the_room(build: String, main: Node, room: Dictionary) -> void:
	main.voice_ptt = true # the Talk button, pressed and left on
	main.flow_ctl._voice_status({"in_room": false})
	ok(build + "_leaving_frees_the_voice", main.voice == null)
	main.flow_ctl._voice_status(room)
	ok(build + "_next_room_starts_silent", main.voice != null and not main.voice_ptt and not main.voice.ptt_down)
	UiPrefs.write_in("voice", "on", false)
	main.voice_ptt = true
	main.flow_ctl._voice_sync()
	ok(build + "_voice_off_lets_the_talk_button_go", not main.voice_ptt and not main.voice.ptt_down)
	UiPrefs.write_in("voice", "mode", "ptt")
	var key := InputEventKey.new()
	key.keycode = VoicePrefs.PTT_KEY
	key.pressed = true
	main._input(key)
	ok(build + "_the_key_talks", main.voice_ptt and main.voice.ptt_down)
	main.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	ok(build + "_another_window_lets_the_key_go", not main.voice_ptt and not main.voice.ptt_down)
	main.voice_ptt = true
	main.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	ok(build + "_another_window_keeps_the_talk_button", main.voice_ptt)
	main.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	ok(build + "_a_put_away_phone_lets_the_talk_button_go", not main.voice_ptt and not main.voice.ptt_down)
	main.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	main.voice_ptt = false
	UiPrefs.write_in("voice", "mode", null)


# A failed voice chat says why on the room page, and how to try again.
func failure_says_why() -> void:
	fresh()
	VoicePerm.test_platform = "Linux"
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await frames()
	main.online_rooms = true
	main.status = {"in_room": true, "room": "ABCD"}
	for why in [["blocked", "network blocks voice"], ["no_voice", "server has no voice chat"], ["idle", "Nobody spoke"], ["input_idle", "Nobody played"], ["else", "To try again"]]:
		main.voice_failed = why[0]
		main.menu = PanelContainer.new()
		main.menu_box = VBoxContainer.new()
		main.menu.add_child(main.menu_box)
		main.add_child(main.menu)
		main.menu_ctl._fill_room_page()
		var label: Node = main.menu_box.find_child("VoiceWhy", true, false)
		ok("voice_failed_%s_says_why" % why[0], label != null and label.text.contains(why[1]), "" if label == null else label.text)
	main.queue_free()
	await frames()


# The player's own path in the lobby. Nothing is rebuilt by hand: the switch is there when Settings opens, and the answer alone turns it on.
func lobby_path() -> void:
	fresh()
	for k in KEYS:
		UiPrefs.write_in("voice", k, null)
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await frames()
	main.online_rooms = true
	main._open_settings("Network")
	await frames()
	var s: Node = null
	for c in main.get_children():
		if c.get_script() == load("res://settings_screen.gd"):
			s = c
	var cb := switch_of(s)
	ok("lobby_settings_show_the_voice_switch", cb != null)
	if cb != null:
		cb.button_pressed = true
		await frames()
		var first: Node = null
		for d in ChoiceDialog.pending():
			if d.name == "voice_privacy":
				first = d
		ok("g15_card_comes_before_any_request", first != null and VoicePerm.test_requested.is_empty())
		if first != null:
			var body := ""
			for l in first.find_children("*", "Label", true, false):
				body += str(l.text) + " "
			ok("g15_card_shows_the_microphone_text", body.contains(Lang.t(VoicePrefs.MIC_CARD)), body) # the player's language
			for w in ["microphone", "never recorded or stored", "only travels while voice chat is on", "turn it off"]: # the English source says all four
				ok("g15_card_source_says_" + w.replace(" ", "_"), VoicePrefs.MIC_CARD.contains(w))
			first.find_child("voice_privacy_cancel", true, false).pressed.emit()
			await frames()
		ok("g15_decline_asks_nothing", VoicePerm.test_requested.is_empty() and VoicePerm.asked == 0, str(VoicePerm.test_requested))
		ok("g15_decline_keeps_voice_off", not VoicePrefs.is_on() and not VoicePrefs.mic_card_seen())
		s._voice_test_toggle() # the microphone test goes through the same card
		await frames()
		var again: Node = null
		for d in ChoiceDialog.pending():
			if d.name == "voice_privacy":
				again = d
		ok("g15_test_button_shows_the_card_first", again != null and VoicePerm.test_requested.is_empty())
		if again != null:
			again.find_child("voice_privacy_cancel", true, false).pressed.emit()
			await frames()
		cb = switch_of(s)
		cb.button_pressed = true
		await frames()
		var dlg: Node = null
		for d in ChoiceDialog.pending():
			if d.name == "voice_privacy":
				dlg = d
		ok("lobby_privacy_text_comes_first", dlg != null and VoicePerm.test_requested.is_empty())
		if dlg != null:
			dlg.find_child("voice_privacy_ok", true, false).pressed.emit()
			await frames()
		ok("lobby_permission_asked_after_the_privacy_text", VoicePerm.test_requested.size() == 1, str(VoicePerm.test_requested))
		VoicePerm.test_granted = PackedStringArray([FULL]) # what the engine does on accept: the list first, then the signal
		on_request_permissions_result.emit(FULL, true)
		await frames()
		cb = switch_of(s)
		ok("lobby_switch_on_after_accepting", cb != null and cb.button_pressed and VoicePrefs.is_on() and not s.voice_denied,
			"switch=%s pref=%s" % [cb != null and cb.button_pressed, VoicePrefs.is_on()])
		s._voice_test_toggle()
		await frames()
		ok("lobby_test_microphone_starts", s.voice_meter != null)
		if s.voice_meter != null:
			s._voice_test_toggle()
	for k in KEYS:
		UiPrefs.write_in("voice", k, null)
	main.queue_free()
	await frames()
