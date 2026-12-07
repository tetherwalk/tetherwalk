# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree
# The room page's push-to-talk button ("Talk" / "Stop talking") fits its button in every portal language, at the smallest views and a roomy one,
# dark and light. The real room page is built (main._fill_voice_room with the chat ON and push to talk chosen); no ROM, no phone, no screenshot.
# Fits = the button is not wider than the menu panel, its text is not cut sideways (one line: the text is narrower than the button's room; wrapped:
# the longest word is, and every wrapped line is drawn) and it is at least as high as the touch minimum.
# Prints "TF name=ok|FAIL detail" and "TF done failed=N". COOP_PORTAL_CFG must be a scratch file (the test makes one).
# TF_EXTRA_TEXT (a test-only hook) appends text, as one more long word, to the button label to prove the check fails on a label that is too long.

const UITheme := preload("res://ui_theme.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const VoiceChat := preload("res://voice_chat.gd")
const VoicePrefs := preload("res://voice_prefs.gd")
const BetaScope := preload("res://beta_scope.gd")
const Lang := preload("res://lang.gd")

const VIEWS := [Vector2(360, 800), Vector2(320, 568), Vector2(960, 540), Vector2(1366, 768)]
const THEMES := ["dark", "light"]
var failed := 0
var checked := 0


class FakeCore extends RefCounted:
	var lua: Array[String] = []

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

	func run_lua(code: String) -> bool:
		lua.append(code)
		return true

	func unload() -> void:
		pass


func ok(name: String, cond: bool, detail := "") -> void:
	print("TF %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _init() -> void:
	BetaScope.active = false
	run()


func settle(n := 6) -> void:
	for i in n:
		await process_frame


# "" when the button fits, else why not
func fit(b: Button, panel: Control) -> String:
	if not b.is_visible_in_tree():
		return "not visible"
	var r := b.get_global_rect()
	var pr := panel.get_global_rect() # the panel scrolls up and down, so only the sideways extent must stay inside it
	if r.position.x < pr.position.x - 0.5 or r.end.x > pr.end.x + 0.5:
		return "sticks out sideways of the panel %s vs %s" % [r, pr]
	if r.size.y < UITheme.MIN_BUTTON - 0.5:
		return "too low %s" % r.size.y
	var font: Font = b.get_theme_font("font")
	var fs := b.get_theme_font_size("font_size")
	var room := b.size.x - b.get_theme_stylebox("normal").get_minimum_size().x
	if b.autowrap_mode == TextServer.AUTOWRAP_OFF:
		var w := font.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		return "" if w <= room + 0.5 else "text %.1f wider than %.1f" % [w, room]
	for word in b.text.split(" ", false):
		var ww := font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		if ww > room + 0.5:
			return "word '%s' %.1f wider than %.1f" % [word, ww, room]
	var lines := font.get_multiline_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, room, fs).y
	var room_y := b.size.y - b.get_theme_stylebox("normal").get_minimum_size().y
	return "" if lines <= room_y + 0.5 else "wrapped text %.1f high in %.1f" % [lines, room_y]


func run() -> void:
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_voice_talk_fit: set COOP_PORTAL_CFG to a scratch file (the test does): refusing to touch the real portal.cfg")
		quit(2)
		return
	UiPrefs.cfg = ConfigFile.new()
	var extra := OS.get_environment("TF_EXTRA_TEXT")
	var codes: Array = Lang.CODES.slice(0, 1) if extra != "" else Lang.CODES # the proof run needs one state only (a very wide label makes the layout slow)
	var views: Array = VIEWS.slice(0, 1) if extra != "" else VIEWS
	for code in codes:
		OS.set_environment("COOP_PORTAL_LANG", code)
		Lang.set_code(code)
		for theme_id in THEMES:
			UiPrefs.choose_theme(theme_id)
			for v in views:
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
				Lang.set_code(code) # main read the language from the scratch cfg
				main.core = FakeCore.new()
				main.online_rooms = true
				main.touch = v.x < 700.0
				main._game_screen()
				main._on_status({"in_room": true, "host": true, "partner": true, "room": "ABCD", "settings": {}})
				await settle()
				VoicePrefs.set_value("mode", "ptt")
				var tag := "%s_%s_%dx%d" % [code, theme_id, int(v.x), int(v.y)]
				if main.voice == null:
					ok("voice_node_%s" % tag, false, "no voice node")
				else:
					main.voice.state = VoiceChat.State.ON
					# what join() stamps: without it the node's UDP give-up timer (GIVE_UP_MS) counts from the engine's start, and a run that
					# reaches this state more than 10 s after start (a loaded gate) finds the voice failed and no Talk button
					main.voice._joined_at = Time.get_ticks_msec()
					for ptt in [false, true]:
						main.voice_ptt = ptt
						main.menu_page = "room"
						main._fill_menu()
						main.menu.show()
						await settle()
						var want: String = Lang.t("Stop talking") if ptt else Lang.t("Talk")
						var b: Button = main.menu_box.find_child("VoiceTalk", true, false)
						var name := "talk_%s_%s" % ["stop" if ptt else "talk", tag]
						ok("%s_exists" % name, b != null and b.text == want, str(b.text if b else null))
						if b != null:
							if extra != "":
								b.text += extra
								await settle()
							checked += 1
							var why := fit(b, main.menu)
							ok("%s_fits" % name, why == "", "'%s' %s" % [b.text, why])
				host.queue_free()
				vp.queue_free()
				await settle(2)
	ok("checked_every_state", extra != "" or checked == Lang.CODES.size() * THEMES.size() * VIEWS.size() * 2, str(checked))
	print("TF done failed=%d" % failed)
	quit(1 if failed > 0 else 0)
