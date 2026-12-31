# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "scale_languages" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): UI scale, every language, per-class layouts and navigation.
# Prints "UI name=ok|FAIL detail" and "UI done failed=N". COOP_PORTAL_CFG must point to a scratch cfg: the checks write settings.
extends "res://tests/ui/ui_base.gd"

func scale_rule() -> void:
	for d in DEVICES:
		var px: Vector2 = d[1]
		var density: float = d[2] / 160.0
		var logical := UIScale.logical_size(px, density)
		var per_unit := px.x / logical.x # screen pixels per UI unit
		var want: Array = SCALE_EXPECTED[d[0]]
		ok("scale_%s_numbers" % d[0], is_equal_approx(per_unit, want[0]) and logical.is_equal_approx(want[1]), "%.3f px per unit, %s units" % [per_unit, logical])
		ok("scale_%s_unit_size" % d[0], absf(per_unit - density) <= UIScale.PX_STEP / 2.0 + 0.001, "%.3f dp per unit" % (per_unit / density))
		ok("scale_%s_font_pixel_whole" % d[0], is_equal_approx(fmod(per_unit * 2.0, 1.0), 0.0), "%.3f px per unit" % per_unit)
		if d[3] == "phone":
			ok("scale_%s_phone_size" % d[0], minf(logical.x, logical.y) >= 320.0 and minf(logical.x, logical.y) <= 440.0, str(logical))
		else:
			ok("scale_%s_shows_more" % d[0], minf(logical.x, logical.y) >= 800, str(logical))
	# the steps: whatever the density, the UI size and the window, a font pixel is whole device pixels and the short side keeps 320 units
	var bad := []
	for dpi in range(120, 661, 20):
		for mult in [0.75, 1.0, 1.5]:
			for px in [Vector2(720, 1600), Vector2(1080, 2400), Vector2(1440, 3200), Vector2(2400, 1080), Vector2(1600, 2560), Vector2(480, 854)]:
				var ppu := UIScale.handheld_px_per_unit(px, dpi / 160.0, mult)
				var short := minf(px.x, px.y) / ppu
				if not is_equal_approx(fmod(ppu * 2.0, 1.0), 0.0) or ppu < UIScale.MIN_PX_PER_UNIT or (short < 320.0 and ppu > UIScale.MIN_PX_PER_UNIT):
					bad.append("%d dpi x%.2f %s: %.2f px per unit, %.0f units" % [dpi, mult, px, ppu, short])
	ok("scale_steps_keep_the_font_sharp", bad.is_empty(), str(bad.slice(0, 6)))
	ok("scale_profiles", UIScale.handheld_px_per_unit(Vector2(720, 1600), 2.0) == 2.0 and UIScale.handheld_px_per_unit(Vector2(1080, 2400), 2.625) == 2.5
		and UIScale.handheld_px_per_unit(Vector2(1440, 3200), 3.5) == 3.5 and UIScale.handheld_px_per_unit(Vector2(1600, 2560), 2.0) == 2.0
		and UIScale.logical_size(Vector2(1440, 3200), 3.5).is_equal_approx(Vector2(411.4286, 914.2857)), "720x1600@320 2.0, 1080x2400@420 2.5, 1440x3200@560 3.5, tablet@320 2.0")
	ok("scale_round_half", UIScale.round_half(2.625) == 2.5 and UIScale.round_half(2.75) == 3.0 and UIScale.round_half(1.75) == 2.0 and UIScale.round_half(3.2) == 3.0)
	ok("scale_ui_size_multiplies", UIScale.handheld_px_per_unit(Vector2(1080, 2400), 2.625, 0.75) == 2.0
		and UIScale.logical_size(Vector2(1080, 2400), 2.625, 0.75).is_equal_approx(Vector2(540, 1200))
		and UIScale.handheld_px_per_unit(Vector2(1440, 3200), 3.5, 1.5) == 4.5, "small: 540 units across a 1080 px phone; large: 4.5 px per unit on a 1440 px one")
	ok("scale_short_side_floor", UIScale.handheld_px_per_unit(Vector2(1080, 2400), 2.625, 1.5) == 3.0 and UIScale.handheld_px_per_unit(Vector2(720, 1600), 2.0, 1.5) == 2.0
		and UIScale.logical_size(Vector2(1080, 2400), 2.625, 1.5).x == 360.0, "large on a 1080 px phone stops at 360 units (not 270); on a 720 px one it cannot grow")
	ok("scale_unknown_density_changes_nothing", UIScale.factor(Vector2(2880, 1800), 0.0) == 1.0 and UIScale.factor(Vector2.ZERO, 2.0) == 1.0)
	var w := Window.new()
	UIScale.apply(w, Vector2(2880, 1800), 2.0)
	var applied := w.content_scale_factor
	UIScale.apply(w, Vector2(1080, 2400), 2.625) # turned into a phone's size: zoomed in past the 720-unit fit (no clamp at 1.0)
	var phone := w.content_scale_factor
	UIScale.apply(w, Vector2(1080, 2400), 2.625, 0.75)
	ok("scale_apply", is_equal_approx(applied, 2.0 / 3.75) and is_equal_approx(phone, 2.5 / 1.5) and is_equal_approx(w.content_scale_factor, 2.0 / 1.5),
		"%s %s %s" % [applied, phone, w.content_scale_factor])
	w.free()
	# the layout classes, by the width shown in units (Material 3), and short below 480 units of height
	var cls := func(v: Vector2) -> String: return "%s%s" % [UIScale.size_class(v).width, "+short" if UIScale.size_class(v).short else ""]
	ok("size_class_edges", cls.call(Vector2(320, 800)) == "compact" and cls.call(Vector2(599, 900)) == "compact" and cls.call(Vector2(600, 900)) == "medium"
		and cls.call(Vector2(839, 900)) == "medium" and cls.call(Vector2(840, 900)) == "expanded" and cls.call(Vector2(1199, 900)) == "expanded"
		and cls.call(Vector2(1200, 900)) == "large" and cls.call(Vector2(1599, 900)) == "large" and cls.call(Vector2(1600, 900)) == "xlarge"
		and cls.call(Vector2(960, 479)) == "expanded+short" and cls.call(Vector2(960, 480)) == "expanded")
	ok("size_class_profiles", cls.call(UIScale.logical_size(Vector2(1080, 2400), 2.625)) == "compact" and cls.call(UIScale.logical_size(Vector2(2400, 1080), 2.625)) == "expanded+short"
		and cls.call(UIScale.logical_size(Vector2(1600, 2560), 2.0)) == "medium" and cls.call(UIScale.logical_size(Vector2(2560, 1600), 2.0)) == "large"
		and cls.call(UIScale.desktop_logical_size(Vector2(1366, 768), 1.0)) == "large" and cls.call(UIScale.desktop_logical_size(Vector2(2560, 1440), 1.0)) == "xlarge",
		"phone upright compact, sideways expanded+short, tablet medium / large, laptop large, monitor xlarge")
	ok("size_class_wide_as", UIScale.wide_as(Vector2(1366, 768), UIScale.LARGE) and not UIScale.wide_as(Vector2(1199, 768), UIScale.LARGE)
		and UIScale.wide_as(Vector2(432, 960), UIScale.COMPACT) and not UIScale.wide_as(Vector2(432, 960), UIScale.MEDIUM))
	# the pixel font: bitmap, no antialiasing, drawn only at whole multiples of its base (what makes the 0.5 px steps sharp)
	var font: FontFile = UITheme.pixel_font()
	ok("scale_pixel_font_is_crisp_by_construction", font.fixed_size == 8 and font.fixed_size_scale_mode == TextServer.FIXED_SIZE_SCALE_INTEGER_ONLY
		and font.antialiasing == TextServer.FONT_ANTIALIASING_NONE and ProjectSettings.get_setting("rendering/textures/canvas_textures/default_texture_filter") == 0)

func local_game_per_class() -> void:
	var sizes := {
		"phone_upright": Vector2(360, 800), "phone_upright_big": Vector2(432, 960), "phone_sideways": Vector2(800, 360), "tablet_portrait": Vector2(900, 1440),
		"tablet_landscape": Vector2(1440, 900), "laptop_125": UIScale.desktop_logical_size(Vector2(1920, 1080), 1.25), "laptop_1366": Vector2(1366, 768),
		"monitor": Vector2(1920, 1080), "window_medium": Vector2(700, 800),
	}
	for tag in sizes:
		var logical: Vector2 = sizes[tag]
		var cls := UIScale.size_class(logical)
		var two: bool = [UIScale.EXPANDED, UIScale.LARGE, UIScale.XLARGE].has(cls.width)
		for with_pairing in [false, true]:
			var pv := probe_view(logical)
			var s := LocalGame.new()
			var saved := {"ssid": "AndroidShare_4821", "password": "not-a-secret", "server": "192.168.49.1:7777"} if with_pairing else {}
			s.setup(func(): return "", func(_i): pass, "", FakePlugin.new(), Callable(), saved)
			pv[1].add_child(s)
			await settle_layout()
			var t := "local_class_%s%s" % [tag, "_pairing" if with_pairing else ""]
			ok(t + "_columns", s.cards.columns == (2 if two else 1), "%d columns for %s" % [s.cards.columns, cls])
			var join := button(s, Lang.t("Join"))
			var jr := join.get_global_rect()
			ok(t + "_join_not_a_sliver", jr.size.x >= 52.0 and jr.size.y >= 48.0 and jr.size.y <= 60.0, str(jr.size))
			var font: Font = join.get_theme_font("font")
			var text_w := font.get_string_size(join.text, HORIZONTAL_ALIGNMENT_LEFT, -1, join.get_theme_font_size("font_size")).x
			ok(t + "_join_label_whole", join.autowrap_mode == TextServer.AUTOWRAP_OFF and jr.size.x >= text_w + 8.0 and jr.end.x <= logical.x + 0.5, "%s text %.0f" % [jr, text_w])
			var room_r := s.room_edit.get_global_rect()
			ok(t + "_join_beside_the_code", absf(room_r.get_center().y - jr.get_center().y) < 4.0 and room_r.end.x <= jr.position.x + 0.5, "%s %s" % [room_r, jr])
			var primaries := find_all(s, "Button", []).filter(func(b): return b.is_visible_in_tree() and b.theme_type_variation == "PrimaryButton" and b != s.join_game and b != s.look_again)
			ok(t + "_one_primary", primaries.size() == 1 and primaries[0] == (s.rejoin_button if with_pairing else s.host_button), str(primaries.map(func(b): return b.text)))
			ok(t + "_scan_and_join_never_primary", button(s, "Scan to join").theme_type_variation == "" and join.theme_type_variation == "")
			ok(t + "_heading_only_without_a_bar", s.intro.is_visible_in_tree() == not UI.is_bar(cls), "bar %s" % UI.is_bar(cls))
			# the hosting side open: Start the game is the one primary
			s._show_host(null, ["Hosting."])
			await settle_layout()
			primaries = find_all(s, "Button", []).filter(func(b): return b.is_visible_in_tree() and b.theme_type_variation == "PrimaryButton" and b != s.join_game and b != s.look_again)
			ok(t + "_hosting_one_primary", primaries.size() == 1 and primaries[0].text == "Start the game", str(primaries.map(func(b): return b.text)))
			pv[0].queue_free()
			await process_frame

	# built once, re-laid on a class change, keeping what was typed: a phone turned over (and back)
	var pv := probe_view(Vector2(432, 960))
	var s := LocalGame.new()
	s.setup(func(): return "", func(_i): pass, "", FakePlugin.new())
	pv[1].add_child(s)
	await settle_layout()
	s.server_edit.text = "10.1.2.3:7777"
	s.room_edit.text = "AB12"
	var kept_join := button(s, Lang.t("Join"))
	ok("local_class_compact_is_one_column_with_the_bar", s.cards.columns == 1 and not s.intro.visible)
	pv[0].size = Vector2i(960, 432)
	await settle_layout()
	ok("local_class_turned_sideways_relaid", s.cards.columns == 2 and not s.intro.visible and button(s, Lang.t("Join")) == kept_join, "%d columns, intro %s" % [s.cards.columns, s.intro.visible])
	pv[0].size = Vector2i(1440, 900)
	await settle_layout()
	ok("local_class_wide_relaid", s.cards.columns == 2 and s.intro.visible and button(s, Lang.t("Join")) == kept_join, "%d columns, intro %s" % [s.cards.columns, s.intro.visible])
	pv[0].size = Vector2i(432, 960)
	await settle_layout()
	ok("local_class_keeps_typed_values", s.server_edit.text == "10.1.2.3:7777" and s.room_edit.text == "AB12" and s.cards.columns == 1 and button(s, Lang.t("Join")) == kept_join,
		"%s %s %d" % [s.server_edit.text, s.room_edit.text, s.cards.columns])
	pv[0].queue_free()
	await process_frame

# the Voice section of the Network page, the permission, the privacy text and the room page's outside-app fallback, every state
# the fixtures name: voice off, on with open mic, on with push to talk, permission denied, a Local game, a room of 2 and of 3 players, the
# fallback shown. A fake core stands in for the Lua client (the lines it receives are read back).
func voice_net_page(main: Node) -> Node:
	main._open_game_settings()
	await process_frame
	var s: Node = main.game_settings
	s.show_page("Network")
	await settle_layout()
	return s

func voice_game(online: bool, local: bool, players := 2) -> Node:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var core := FakeCore.new()
	main.core = core
	main.touch = true
	main.online_rooms = online
	main.playing_local = local
	main._game_screen()
	var st := status_line(true, {})
	if players == 3:
		st["trio"] = true
	main._on_status(st)
	await process_frame
	return main

# The microphone test says on screen what it is doing: idle (no text), listening, no sound after a few seconds, permission refused, and
# the button reads a stop text while it runs. Through the seams the test already has (settings.voice_level, VoicePerm.test_answer).
# Per language: the text fits the page width and the bar does not move.
func voice_test_status_checks(s: Node) -> void:
	var code_before: String = Lang.code
	for code in Lang.CODES:
		Lang.set_code(code)
		var tag := "fe6c_test_status_%s_" % code
		VoicePerm.test_answer = "granted"
		s.voice_denied = false
		s.voice_silent_after_ms = 300
		s._voice_refused = false # a new screen: the refusal belongs to the visit that had it
		s.show_page("Network")
		s._fill(SettingsScreen.PAGE_NETWORK, s._voice_box)
		await settle_layout()
		var btn: Button = s.find_child("VoiceTestButton", true, false)
		var bar: Control = s.find_child("VoiceMeterBar", true, false)
		var st: Label = s.find_child("VoiceTestStatus", true, false)
		ok(tag + "nodes", btn != null and bar != null and st != null)
		if btn == null or bar == null or st == null:
			continue
		var bar_rect := bar.get_global_rect()
		ok(tag + "idle_is_empty", st.text == "" and btn.text == Lang.t("Test microphone"), st.text)
		# listening: a level above the silence line
		var lv := [-20.0] # the meter keeps the callable it started with: the level is read through this holder
		s.voice_level = func(): return lv[0]
		btn.pressed.emit()
		await create_timer(0.1).timeout
		ok(tag + "listening", st.text == Lang.t("Listening: speak and the bar should move.") and st.visible, st.text)
		ok(tag + "stop_text", btn.text == Lang.t("Stop test") and btn.text != Lang.t("Test microphone"), btn.text)
		await settle_layout()
		ok(tag + "fits_page_listening", st.get_global_rect().end.x <= s.get_global_rect().end.x + 0.5, str(st.get_global_rect()))
		ok(tag + "bar_stays_listening", bar.get_global_rect().position == bar_rect.position and bar.get_global_rect().size.x == bar_rect.size.x, str(bar.get_global_rect()))
		btn.pressed.emit()
		await process_frame
		ok(tag + "stop_clears", st.text == "" and btn.text == Lang.t("Test microphone") and s.voice_meter == null, st.text)
		# silent: a level under the line for longer than the wait
		lv[0] = -80.0
		btn.pressed.emit()
		await create_timer(0.1).timeout
		ok(tag + "listening_before_wait", st.text == Lang.t("Listening: speak and the bar should move."), st.text)
		# the screen measures the wait on the wall clock, and a SceneTreeTimer can end early on a loaded machine: wait on the same clock,
		# then one more frame so the meter reports past it
		while Time.get_ticks_msec() - s._voice_test_started < s.voice_silent_after_ms:
			await process_frame
		await process_frame
		ok(tag + "silent",st.text == Lang.t("No sound yet. Say something, or check the microphone."), st.text)
		await settle_layout()
		ok(tag + "fits_page_silent", st.get_global_rect().end.x <= s.get_global_rect().end.x + 0.5, str(st.get_global_rect()))
		ok(tag + "bar_stays_silent", bar.get_global_rect().position == bar_rect.position and bar.get_global_rect().size.x == bar_rect.size.x, str(bar.get_global_rect()))
		# sound arrives later: back to listening
		lv[0] = -20.0
		await create_timer(0.1).timeout
		ok(tag + "sound_after_silence", st.text == Lang.t("Listening: speak and the bar should move."), st.text)
		btn.pressed.emit()
		await process_frame
		# refused
		VoicePerm.test_answer = "denied"
		btn.pressed.emit()
		await settle_layout()
		var st2: Label = s.find_child("VoiceTestStatus", true, false)
		var btn2: Button = s.find_child("VoiceTestButton", true, false)
		var bar2: Control = s.find_child("VoiceMeterBar", true, false)
		ok(tag + "refused", st2 != null and st2.text == Lang.t("Microphone refused: allow it for this app in the system settings.") and st2.visible, str(st2.text if st2 else null))
		ok(tag + "refused_button_idle", btn2 != null and btn2.text == Lang.t("Test microphone") and s.voice_meter == null)
		ok(tag + "fits_page_refused", st2 != null and st2.get_global_rect().end.x <= s.get_global_rect().end.x + 0.5, str(st2.get_global_rect() if st2 else null))
		ok(tag + "bar_x_stays_refused", bar2 != null and bar2.get_global_rect().size.x == bar_rect.size.x, str(bar2.get_global_rect() if bar2 else null))
		# leaving the page clears it
		s.show_page("Network")
		s._fill(SettingsScreen.PAGE_NETWORK, s._voice_box)
		await settle_layout()
		VoicePerm.test_answer = "granted"
	# a test left running stops when its page is left: nobody listens with no Stop button in sight
	s.voice_level = func(): return -20.0
	s.find_child("VoiceTestButton", true, false).pressed.emit()
	await create_timer(0.1).timeout
	var ran: bool = s.voice_meter != null
	s.show_page(SettingsScreen.PAGE_SOUND)
	await process_frame
	ok("voice_test_stops_when_its_page_is_left", ran and s.voice_meter == null and s.find_child("VoiceMeter", true, false) == null, "ran=%s" % ran)
	s.show_page("Network")
	await settle_layout()
	var idle: Button = s.find_child("VoiceTestButton", true, false)
	ok("voice_test_is_idle_on_return", idle != null and idle.text == Lang.t("Test microphone"), str(idle.text if idle else null))
	s.voice_level = Callable()
	s.voice_denied = false
	s.voice_silent_after_ms = 3000
	Lang.set_code(code_before)
	VoicePerm.test_answer = "granted"

func voice_ui() -> void:
	for k in ["on", "mode", "vol_1", "vol_2", "vol_3", "privacy_seen"]:
		UiPrefs.write_in("voice", k, null)
	VoicePerm.test_answer = "granted"
	VoicePerm.asked = 0
	# the rooms are not offered ((the release default)): no section, no voice node working
	var main = await voice_game(false, false)
	var s: Node = await voice_net_page(main)
	ok("fe6c_hidden_while_rooms_are_not_offered", s.find_child("VoiceSection", true, false) == null)
	main.queue_free()
	await process_frame
	# a Local game: no section even with the rooms offered, no voice message sent
	main = await voice_game(true, true)
	s = await voice_net_page(main)
	ok("fe6c_hidden_in_a_local_game", s.find_child("VoiceSection", true, false) == null and main.voice == null, str(main.voice))
	ok("fe6c_local_game_sends_no_voice_line", not main.core.lua.any(func(c): return c.contains("client:_vsend(")), str(main.core.lua))
	var room_texts := ""
	main.menu_page = "room"
	main._fill_menu()
	ok("fe6c_local_room_page_has_no_voice", main.menu_box.find_child("VoiceStatus", true, false) == null and main.menu_box.find_child("VoiceOutside", true, false) == null)
	main.queue_free()
	await process_frame
	# online rooms offered: voice off by default, the section there
	main = await voice_game(true, false)
	s = await voice_net_page(main)
	var sec: Node = s.find_child("VoiceSection", true, false)
	ok("fe6c_section_shown", sec != null)
	ok("fe6c_off_by_default", not VoicePrefs.is_on() and main.voice != null and main.voice.state == VoiceChat.State.OFF)
	ok("fe6c_rows_present", sec != null and find_all(sec, "CheckBox", []).size() + find_all(sec, "CheckButton", []).size() >= 1 and sec.find_child("VoiceTestButton", true, false) != null and sec.find_child("VoiceMeterBar", true, false) != null)
	ok("fe6c_no_permission_asked_at_start", VoicePerm.asked == 0)
	# turning it on: the privacy text first, once
	s._voice_set("on", true)
	await process_frame
	var d := dlg_named("voice_privacy")
	ok("fe6c_privacy_shown_on_first_enable", d != null and dlg_text(d).contains("encrypted"), dlg_text(d))
	ok("fe6c_still_off_until_confirmed", not VoicePrefs.is_on())
	button(d, "Turn on").pressed.emit()
	await process_frame
	ok("fe6c_on_after_privacy", VoicePrefs.is_on() and VoicePrefs.privacy_seen() and main.voice.state != VoiceChat.State.OFF, str(main.voice.state))
	ok("fe6c_join_sent_to_the_client", main.core.lua.any(func(c): return c.contains("client:_vsend(") and c.contains("voice")), str(main.core.lua.size()))
	await settle_layout()
	s = main.game_settings
	ok("fe6c_open_mic_default", main.voice.open_mic and VoicePrefs.open_mic())
	# push to talk
	s._voice_set("mode", "ptt")
	ok("fe6c_ptt_mode", not main.voice.open_mic and not VoicePrefs.open_mic())
	s._voice_set("vol_2", 50)
	ok("fe6c_volume_kept_per_player", is_equal_approx(VoicePrefs.volume(1), 0.5) and is_equal_approx(main.voice.volumes.get(1, -1.0), 0.5), str(main.voice.volumes))
	await settle_layout()
	main.menu_page = "room"
	main._fill_menu()
	ok("fe6c_room_status_line", main.menu_box.find_child("VoiceStatus", true, false) != null)
	ok("fe6c_fallback_shown_while_not_on", button(main.menu_box, "Talk on Discord / WhatsApp") != null)
	# the fallback: nothing sent by us, the app's own share screen
	VoiceFallback.record = true
	VoiceFallback.opened.clear()
	button(main.menu_box, "Talk on Discord / WhatsApp").pressed.emit()
	await process_frame
	d = dlg_named("voice_outside")
	ok("fe6c_fallback_dialog", d != null and button(d, "WhatsApp") != null and button(d, "Discord") != null)
	button(d, "WhatsApp").pressed.emit()
	await process_frame
	ok("fe6c_whatsapp_url", VoiceFallback.opened.size() == 1 and str(VoiceFallback.opened[0]).begins_with("https://wa.me/?text="), str(VoiceFallback.opened))
	VoiceFallback.record = false
	# the status line says what voice is doing; a failure shows the button too
	main._voice_fail("blocked")
	main._fill_menu()
	ok("fe6c_failure_line_and_fallback", find_all(main.menu_box, "Label", []).any(func(l): return l.text == "Voice chat could not connect.") and button(main.menu_box, "Talk on Discord / WhatsApp") != null)
	# turning it off leaves the room
	s._voice_set("on", false)
	ok("fe6c_off_leaves", not VoicePrefs.is_on() and main.voice.state == VoiceChat.State.OFF)
	main.queue_free()
	await process_frame
	# permission denied: stays off, says why, asks the system once per try and does not remember a refusal
	VoicePrefs.set_value("on", false)
	VoicePerm.test_answer = "denied"
	VoicePerm.asked = 0
	main = await voice_game(true, false)
	s = await voice_net_page(main)
	s._voice_set("on", true)
	await process_frame
	ok("fe6c_denied_stays_off", not VoicePrefs.is_on() and VoicePerm.asked == 1 and s.voice_denied, str(VoicePerm.asked))
	await settle_layout()
	ok("fe6c_denied_message_shown", s.find_child("voice_denied", true, false) != null)
	ok("fe6c_denied_no_join_line", not main.core.lua.any(func(c): return c.contains("client:_vsend(")))
	VoicePerm.test_answer = "granted"
	s._voice_set("on", true)
	await process_frame
	ok("fe6c_granted_later_turns_on", VoicePrefs.is_on() and not s.voice_denied)
	VoicePrefs.set_value("on", false)
	await voice_test_status_checks(s)
	main.queue_free()
	await process_frame
	# a room of three
	main = await voice_game(true, false, 3)
	main.menu_page = "room"
	main._fill_menu()
	ok("fe6c_trio_room_page", main.menu_box.find_child("VoiceStatus", true, false) != null and button(main.menu_box, "Talk on Discord / WhatsApp") != null)
	main.queue_free()
	await process_frame
	VoicePerm.test_answer = ""
	for k in ["on", "mode", "vol_1", "vol_2", "vol_3", "privacy_seen"]:
		UiPrefs.write_in("voice", k, null)

# The voice screens in the view and language now set, for the overflow checks: the Network page with every state, the room page, the dialogs
func voice_screens_in_language(logical: Vector2) -> Array:
	var found: Array = []
	var pv := probe_view(logical)
	var main = load("res://main.tscn").instantiate()
	pv[1].add_child(main)
	await settle_layout()
	main.core = FakeCore.new()
	main.online_rooms = true
	main.touch = logical.x < 700.0
	main._game_screen()
	main._on_status(status_line(true, {}))
	await settle_layout()
	var s: Node = await voice_net_page(main)
	var sec: Node = s.find_child("VoiceSection", true, false)
	if sec == null:
		found.append(["voice_section_missing", {"VoiceSection": "missing"}, []])
	else:
		var holders := ["off", "on_open", "on_ptt", "denied"]
		for st in holders:
			VoicePerm.test_answer = "granted"
			VoicePrefs.set_value("on", st == "on_open" or st == "on_ptt")
			VoicePrefs.set_value("mode", "ptt" if st == "on_ptt" else "open")
			s.voice_denied = st == "denied"
			s.show_page("Network")
			s._fill(SettingsScreen.PAGE_NETWORK, s._voice_box)
			await settle_layout()
			for h in find_all(s.tabs.get_current_tab_control(), "Button", []):
				if h.name.begins_with("head_") and h.get_meta("open") == false:
					h.pressed.emit()
			await settle_layout()
			var page: Node = s.tabs.get_current_tab_control()
			found.append(["voice_network_" + st, clipped(page), too_wide(page, logical.x, logical.x, logical.x)])
		VoicePrefs.set_value("on", false)
		VoicePrefs.set_value("mode", "open")
		s._voice_set("on", true)
		await settle_layout()
		var dlg := dlg_named("voice_privacy")
		if dlg != null:
			found.append(["voice_privacy_dialog", clipped(dlg), too_wide(dlg, logical.x, logical.x, logical.x)])
		clear_dialogs()
	main.menu_page = "room"
	main._fill_menu()
	main.menu.show()
	await settle_layout()
	found.append(["voice_room_page", clipped(main.menu), too_wide(main.menu, logical.x, logical.x, logical.x)])
	var out: Node = main.menu_box.find_child("VoiceOutside", true, false)
	if out != null:
		out.pressed.emit()
		await settle_layout()
		var od := dlg_named("voice_outside")
		if od != null:
			found.append(["voice_outside_dialog", clipped(od), too_wide(od, logical.x, logical.x, logical.x)])
		clear_dialogs()
	VoicePerm.test_answer = ""
	VoicePrefs.set_value("on", false)
	pv[0].queue_free()
	await process_frame
	return found

func lang_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}

func placeholders_of(s: String) -> String:
	var out := PackedStringArray()
	for m in RegEx.create_from_string(PLACEHOLDER).search_all(s):
		out.append(m.get_string())
	return " ".join(out)

# Every screen the portal shows without a game, once, in the language now set: [[name, overflowing controls, findings outside the view]]
func screens_in_language(logical: Vector2) -> Array:
	var found: Array = []
	var pv := probe_view(logical)
	var main = load("res://main.tscn").instantiate()
	pv[1].add_child(main)
	await settle_layout()
	found.append(["lobby", clipped(main.lobby), too_wide(main.lobby, logical.x, logical.x, logical.x)])
	main._open_slot_settings()
	await settle_layout()
	var s: Node = settings_screen_of(main)
	for i in s.tabs.get_tab_count():
		s.tabs.current_tab = i
		for h in find_all(s.tabs.get_child(i), "Button", []): # open every section
			if h.name.begins_with("head_") and h.get_meta("open") == false:
				h.pressed.emit()
		await settle_layout()
		found.append(["settings_page_%d" % i, clipped(s.tabs.get_child(i)), too_wide(s.tabs.get_child(i), logical.x, logical.x, logical.x)])
	found.append_array(await more_screens_in_language(main, pv[1], logical))
	found.append_array(await voice_screens_in_language(logical))
	pv[0].queue_free()
	await process_frame
	var pv2 := probe_view(logical)
	var lg := LocalGame.new()
	lg.setup(func(): return "", func(_i): pass, "", FakePlugin.new())
	pv2[1].add_child(lg)
	await settle_layout()
	found.append(["local_game", clipped(lg), too_wide(lg, logical.x, logical.x, logical.x)])
	lg.main_box.hide()
	lg.wait_title.text = Lang.t("Waiting for your partner to enter the game")
	lg.wait_box.show()
	await settle_layout()
	found.append(["local_game_wait", clipped(lg.wait_box), too_wide(lg.wait_box, logical.x, logical.x, logical.x)])
	pv2[0].queue_free()
	await process_frame
	var pv3 := probe_view(logical)
	var hp := HelpPage.new()
	hp.setup(["keyboard", "gamepad", "touch"], load("res://main.gd").KEYS)
	pv3[1].add_child(hp)
	await settle_layout()
	found.append(["help_page", clipped(hp), too_wide(hp, logical.x, logical.x, logical.x)])
	pv3[0].queue_free()
	await process_frame
	return found

# The nine screens the first overflow check did not reach, each in the view and the language now set: the slot screen (list and
# create form), the saves screen, achievements, the route guide, the overlay editor, the setup assistant, the OBS page, a choice dialog and
# the stream panel. `main` is the portal already standing in `host` (the slot screen needs its store). Same row shape as screens_in_language.
func more_screens_in_language(main: Node, host: Control, logical: Vector2) -> Array:
	var found: Array = []
	var fill := func(n: Control) -> void: # the screens size themselves from their parent in the app; a bare probe host leaves them at 0x0
		host.add_child(n)
		n.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var add := func(tag: String, n: Node) -> void:
		found.append([tag, clipped(n), too_wide(n, logical.x, logical.x, logical.x)])
	var sha := "cccccccccccccccccccccccccccccccccccccccc"
	var slots = SlotScreenForLang.new()
	slots.for_play = SlotScreenForLang.FOR_ANY
	fill.call(slots)
	slots.setup(main._slot_store(), sha, "Any kind", main.settings, main.cfg)
	await settle_layout()
	add.call("slot_screen", slots)
	var made: Button = slots.find_child("slot_new_1", true, false)
	if made != null:
		made.pressed.emit()
		await settle_layout()
		add.call("slot_screen_create", slots)
	slots.queue_free()
	await process_frame
	# the same screen as "Save files": a free place there holds two buttons, which must not squeeze its title into a column of letters
	var files = SlotScreenForLang.new()
	fill.call(files)
	files.setup(main._slot_store(), sha, "Any kind", main.settings, main.cfg)
	await settle_layout()
	var squeezed := []
	for n in range(1, 7):
		var words: Label = files.find_child("slot_title_%d" % n, true, false)
		if words != null and words.get_line_count() > 2:
			squeezed.append(["squeezed", words.size.x, words.text])
		for b: Button in find_all(files.find_child("slot_%d" % n, true, false), "Button", []):
			if b.autowrap_mode != TextServer.AUTOWRAP_OFF:
				squeezed.append(["wrapped button", b.size.x, b.text])
	found.append(["save_files", clipped(files), too_wide(files, logical.x, logical.x, logical.x) + squeezed])
	files.queue_free()
	await process_frame
	# the saves screen with a joint checkpoint, an automatic one and a slot, as a host playing together
	var saves := SavesScreen.new()
	fill.call(saves)
	saves.setup({"host": true, "together": true, "can_solo": true, "req": {"id": "0a1b2c3d-3", "label": "slot:1"},
		"auto": [{"id": "0a1b2c3d-6", "t": 1791636740, "zone": "Littleroot Town", "from": "slot:1", "both": true},
			{"id": "0a1b2c3d-2", "t": 1791634000, "zone": "Littleroot Town", "both": false}],
		"slots": [{"id": "0a1b2c3d-3", "t": 1791634500, "zone": "Oldale Town", "both": true}, false, false], "solo": false})
	await settle_layout()
	add.call("saves_screen", saves)
	saves.queue_free()
	await process_frame
	var ach := AchScreen.new()
	ach.setup(AchStore.new("user://check_ach_lang.json"), "em", true)
	fill.call(ach)
	await settle_layout()
	add.call("achievements", ach)
	ach.queue_free()
	await process_frame
	var guide = load("res://route_guide.gd").new()
	guide.setup(guide_status(null, true), {})
	fill.call(guide)
	await settle_layout()
	add.call("route_guide", guide)
	guide.queue_free()
	await process_frame
	var cfg := ConfigFile.new()
	var editor = load("res://overlay_editor.gd").new()
	editor.setup(OverlayPrefs.new(), cfg, "user://check_lang_overlay.cfg")
	fill.call(editor)
	await settle_layout()
	add.call("overlay_editor", editor)
	editor.queue_free()
	await process_frame
	var setup = load("res://setup.gd").new()
	setup.setup(["keyboard", "gamepad", "touch"], load("res://main.gd").KEYS)
	fill.call(setup)
	await settle_layout()
	for i in 3:
		setup._go(i)
		await settle_layout()
		add.call("setup_assistant_%d" % i, setup)
	setup.queue_free()
	await process_frame
	var obs := VBoxContainer.new()
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	obs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(obs)
	fill.call(scroll)
	load("res://obs_page.gd").fill(obs, func(): pass)
	await settle_layout()
	add.call("obs_page", obs)
	scroll.queue_free()
	await process_frame
	# the stream panel: drawn rows and trimmed labels, no text of its own to translate; built the way the game screen does, in this view
	var ctl = load("res://obs_control.gd").new()
	ctl.setup(ConfigFile.new(), "user://check_lang_obs.cfg")
	ctl.set_panel(true)
	ctl.on_status(ms1_status())
	var panel = StreamPanel.new()
	host.add_child(panel)
	panel.show_feed(ctl.feed(), ctl.icons, StreamPrefs.new())
	panel.fit(logical.x < 600.0, logical.x, minf(logical.y, 240.0))
	await settle_layout()
	add.call("stream_panel", panel)
	panel.queue_free()
	await process_frame
	var dlg: Control = ChoiceDialog.open(Lang.t("Keep the games on this device"), Lang.t("OK") + " " + Lang.t("Cancel"), [
		{"text": Lang.t("Keep the games on this device"), "kind": "primary"}, {"text": Lang.t("Save the file")}, {"text": Lang.t("Cancel"), "cancel": true}], {"owner": host, "name": "lang_dialog"})
	await settle_layout()
	add.call("choice_dialog", dlg)
	ChoiceDialog.reset()
	await process_frame
	return found

func languages() -> void:
	var en := lang_json("res://lang/en.json")
	ok("lang_en_json_loads", en.size() > 500, str(en.size()))
	var baseline := {} # view and screen -> {shape: text} in English: what already overflows there is not a translation's fault
	var views := min_views()
	for code in Lang.CODES:
		var table := Lang.load_table(code)
		if code != "en":
			var gaps := en.keys().filter(func(k): return not table.has(k) or str(table[k]).strip_edges() == "")
			var extra := table.keys().filter(func(k): return not en.has(k))
			var holes := en.keys().filter(func(k): return table.has(k) and placeholders_of(str(table[k])) != placeholders_of(k))
			ok("lang_%s_table_loads_complete" % code, gaps.is_empty() and extra.is_empty() and holes.is_empty(), "missing %d %s, extra %d, placeholders %d %s" % [gaps.size(), str(gaps.slice(0, 6)), extra.size(), holes.size(), str(holes.slice(0, 4))])
		OS.set_environment("COOP_PORTAL_LANG", code) # the system speaks this language: the portal opens in it
		Lang.set_code(code)
		Lang.reset_audit()
		for v in views:
			var res: Array = await screens_in_language(v[1])
			for r in res:
				var tag := "%s_%s" % [v[0], r[0]]
				if code == "en":
					baseline[tag] = r[1]
				else:
					var worse := []
					for shape in r[1]:
						if not baseline.get(tag, {}).has(shape):
							worse.append(r[1][shape])
					ok("lang_%s_%s_fits" % [code, tag], worse.is_empty(), "overflows here and not in English: %s" % str(worse))
				ok("lang_%s_%s_inside_the_view" % [code, tag], r[2].is_empty(), str(r[2]))
		if code != "en":
			ok("lang_%s_nothing_left_in_english" % code, Lang.missing.is_empty(), "no translation for %d texts: %s" % [Lang.missing.size(), str(Lang.missing.keys().slice(0, 10))])
		var unk := Lang.seen.keys().filter(func(k): return not en.has(k))
		ok("lang_%s_screens_ask_only_known_texts" % code, unk.is_empty(), str(unk.slice(0, 10)))
	var base_over := 0
	for tag in baseline:
		base_over += baseline[tag].size()
	print("UI info lang_english_baseline_overflows=%d (controls whose English text already does not fit at the smallest windows)" % base_over)
	OS.set_environment("COOP_PORTAL_LANG", "en")
	Lang.set_code("en")
	await language_setting()
	await translation_marks()
	await public_report_button()
	obs_labels_follow_the_language()

# The setting: Automatic follows the system, a language overrides it, the choice is stored, the screens are rebuilt in it
func language_setting() -> void:
	OS.set_environment("COOP_PORTAL_LANG", "fr") # the system speaks French
	Lang.set_code("en")
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	ok("lang_automatic_follows_the_system", Lang.code == "fr" and Lang.t("Create a room") != "Create a room", Lang.code)
	OS.set_environment("COOP_PORTAL_LANG", "ja") # a language the portal does not have: English
	ok("lang_unknown_system_language_is_english", Lang.system_code() == "en")
	OS.set_environment("COOP_PORTAL_LANG", "fr")
	main._open_slot_settings()
	await process_frame
	var s: Node = settings_screen_of(main)
	var pick: OptionButton = s.find_child("LanguagePick", true, false)
	ok("lang_setting_exists", pick != null and pick.item_count == Lang.CODES.size() + 1, str(pick.item_count if pick else -1))
	var page_before: String = s.current_page()
	pick.item_selected.emit(2) # Spanish
	await process_frame
	await process_frame
	ok("lang_setting_switches_without_restart", Lang.code == "es" and Lang.stored(main.cfg) == "es", "%s %s" % [Lang.code, Lang.stored(main.cfg)])
	var s2: Node = settings_screen_of(main)
	ok("lang_setting_rebuilds_the_screens", s2 != null and s2 != s and Lang.t("Back") != "Back" and button(s2, Lang.t("Back")) != null, str(Lang.t("Back")))
	ok("lang_setting_keeps_the_page", s2 != null and s2.current_page() == page_before, "%s %s" % [s2.current_page() if s2 else "", page_before])
	var cfg2 := ConfigFile.new()
	cfg2.load(main.config_path)
	ok("lang_setting_is_saved_with_the_prefs", cfg2.get_value("portal", "language", "") == "es")
	var pick2: OptionButton = s2.find_child("LanguagePick", true, false)
	pick2.item_selected.emit(0) # Automatic: the system's again
	await process_frame
	await process_frame
	ok("lang_automatic_again", Lang.code == "fr" and Lang.stored(main.cfg) == "auto", Lang.code)
	main.queue_free()
	await process_frame
	OS.set_environment("COOP_PORTAL_LANG", "en")
	Lang.set_code("en")

# French, German and Italian are marked as machine translations (the picker's popup and About), Spanish and English are not; About
# opens the report form with the language and the screen filled in; the language caption carries the mixed-language note.
func translation_marks() -> void:
	var ReportLink = load("res://report_link.gd")
	var opened := []
	ReportLink.shell_open = func(u: String) -> int:
		opened.append(u)
		return OK
	for code in Lang.CODES:
		Lang.set_code(code)
		var sc := SettingsScreen.new()
		root.add_child(sc)
		sc.setup(Settings.new(), ConfigFile.new(), "user://check_marks.cfg", {}, false)
		await process_frame
		var machine: bool = code in Lang.MACHINE
		var about: Node = sc.about_box
		var tag: Node = about.find_child("machine_tag", true, false) if about else null
		ok("marks_%s_about_tag" % code, (tag != null) == machine, "%s tag=%s" % [code, tag != null])
		if tag != null:
			ok("marks_%s_about_tag_says_it" % code, tag.find_child("machine_label", true, false).text == Lang.t("Machine translation"))
		var pick: OptionButton = sc.find_child("LanguagePick", true, false)
		ok("marks_%s_picker_items" % code, pick != null and pick.item_count == Lang.CODES.size() + 1)
		if pick != null:
			var marked := 0
			for i in pick.item_count:
				if pick.get_item_text(i).contains(" · "):
					marked += 1
			ok("marks_%s_picker_marks_the_machine_ones_only" % code, marked == Lang.MACHINE.size() and not pick.get_item_text(2).contains(" · ") and pick.get_item_text(3).contains(Lang.t("Machine translation")), str(marked))
			ok("marks_%s_picker_button_stays_short" % code, not pick.text.contains(" · "), pick.text)
		ok("marks_%s_language_note" % code, sc.find_child("language_head", true, false) != null and sc.find_child("language_head", true, false).get_child_count() == 2)
		var rep: Button = about.find_child("about_report_translation", true, false) if about else null
		ok("marks_%s_report_button" % code, (rep != null) == (code != "en"))
		if rep != null:
			opened.clear()
			rep.pressed.emit()
			var want: String = ReportLink.LANGUAGE_NAMES[code].uri_encode()
			ok("marks_%s_report_url" % code, opened.size() == 1 and opened[0].begins_with("https://github.com/") and opened[0].contains("template=translation.yml") and opened[0].contains("language=" + want) and opened[0].contains("screen=" + "Settings > About".uri_encode()), str(opened))
		sc.queue_free()
		await process_frame
	ReportLink.shell_open = Callable()
	DirAccess.remove_absolute("user://check_marks.cfg")
	Lang.set_code("en")

# A page rebuild (set_slot, a settings import) removes the old cards before it reads the old rows: the handles must survive the cards
# leaving the tree (OptionRow.build erases only their closures), and a commit from a removed card must not touch a stripped handle.
func page_refill() -> void:
	var sc := SettingsScreen.new()
	root.add_child(sc)
	sc.setup(Settings.new(), ConfigFile.new(), "user://check_refill.cfg", {}, false)
	await process_frame
	var pages := [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_CHEATS]
	for p in pages:
		var before: int = sc.rows.size()
		var scroll := sc.tabs.find_child(p, false, false)
		var old_ids: Array = []
		for r in sc.rows.values():
			if r.get("page") == p and r.has("node"):
				old_ids.append(r.node)
		sc._refill_page(p)
		await process_frame
		var empties: int = sc.rows.values().filter(func(r): return r.is_empty()).size()
		ok("refill_%s_keeps_the_rows" % p, sc.rows.size() == before, "%d -> %d" % [before, sc.rows.size()])
		ok("refill_%s_no_empty_handle" % p, empties == 0, str(empties))
		var live := sc.rows.values().filter(func(r): return r.get("page") == p and r.has("show") and r.has("node") and r.node.is_inside_tree())
		ok("refill_%s_has_controls" % p, scroll != null and live.size() == old_ids.size() and (old_ids.size() > 0 or p == Settings.PAGE_CHEATS) and live.all(func(r): return r.controls.size() > 0 and r.controls.all(func(c): return is_instance_valid(c) and c.is_inside_tree())), "%d live rows" % live.size())
		ok("refill_%s_old_cards_are_gone" % p, old_ids.all(func(n): return not is_instance_valid(n) or n.is_queued_for_deletion() or not n.is_inside_tree()))
	var before_slot: int = sc.rows.size()
	sc.set_slot(2)
	await process_frame
	ok("refill_set_slot_leaves_no_empty_handle", sc.rows.size() > 0 and sc.rows.values().all(func(r): return not r.is_empty()), "%d -> %d" % [before_slot, sc.rows.size()]) # the slot's limits may hide rows: the count can differ
	# a commit still works on the rebuilt page
	var target: Dictionary = {}
	for id in sc.rows:
		if sc.rows[id].has("show") and sc.rows[id].entry.has("values") == false and Settings.kind_of(sc.rows[id].entry) == "bool":
			target = sc.rows[id]
			break
	ok("refill_has_a_live_bool_row", not target.is_empty())
	if not target.is_empty():
		var id: String = target.entry.id
		var btn: BaseButton = sc.find_child("ctl_" + id, true, false)
		var was: bool = sc.settings.values.get(id, false) == true
		btn.button_pressed = not was
		btn.toggled.emit(not was)
		await process_frame
		ok("refill_commit_still_works", sc.settings.values.get(id, false) == (not was), id)
	sc.queue_free()
	await process_frame
	DirAccess.remove_absolute("user://check_refill.cfg")

# The public report: About has a "Public report" button that shows the text and offers to copy it and to open the bug form; nothing in it is private
func public_report_button() -> void:
	var ReportLink = load("res://report_link.gd")
	var opened := []
	ReportLink.shell_open = func(u: String) -> int:
		opened.append(u)
		return OK
	for code in Lang.CODES:
		Lang.set_code(code)
		var sc := SettingsScreen.new()
		root.add_child(sc)
		var c := ConfigFile.new()
		c.set_value("obs", "name_me", "Zzyzxname")
		c.set_value("portal", "language", code)
		c.set_value("portal", "report_web_url", "https://bugs.example.org" if code != "en" else "") # a set report page never redirects the bug form: it is GitHub Issues in every language
		sc.setup(Settings.new(), c, "user://check_pubrep.cfg", {}, false)
		await process_frame
		var about: Node = sc.about_box
		var pub: Button = about.find_child("report_public", true, false) if about else null
		var copy: Button = about.find_child("report_copy", true, false) if about else null
		var bug: Button = about.find_child("report_open_bug", true, false) if about else null
		ok("pubrep_%s_buttons" % code, pub != null and copy != null and bug != null and not copy.visible and not bug.visible and pub.text == Lang.t("Public report"))
		if pub != null and copy != null and bug != null:
			pub.pressed.emit()
			var te: Array = find_all(about, "TextEdit", [])
			ok("pubrep_%s_text_shown" % code, te.size() == 1 and te[0].visible and te[0].text.contains("What happened:") and te[0].text.contains("portal.language = " + code) and not te[0].text.contains("Zzyzxname"), te[0].text.left(300) if te.size() == 1 else "no text")
			ok("pubrep_%s_copy_and_form_offered" % code, copy.visible and bug.visible and copy.text == Lang.t("Copy the public report"))
			opened.clear()
			bug.pressed.emit()
			ok("pubrep_%s_form_opens_the_bug_template" % code, opened.size() == 1 and opened[0] == ReportLink.bug_url(c, ReportLink.current_values(str(sc._bundle().rom_record().id))) and opened[0].begins_with(ReportLink.ISSUES_URL + "/new?template=bug_report.yml&version=") and opened[0].begins_with("https://github.com/"), str(opened))
		sc.queue_free()
		await process_frame
	ReportLink.shell_open = Callable()
	Lang.set_code("en")

# The OBS view's labels travel in the feed already translated (obs_state.gd puts ObsPrefs.labels() in it)
func obs_labels_follow_the_language() -> void:
	for code in Lang.CODES:
		Lang.set_code(code)
		var labels := ObsPrefs.labels()
		var same := 0
		for k in ObsPrefs.LABELS:
			ok("lang_%s_obs_label_%s" % [code, k], labels[k] is String and labels[k] != "" and placeholders_of(labels[k]) == placeholders_of(ObsPrefs.LABELS[k]))
			if labels[k] == ObsPrefs.LABELS[k]:
				same += 1
		ok("lang_%s_obs_labels_translated" % code, code == "en" or same <= 6, "%d of %d labels are still English" % [same, ObsPrefs.LABELS.size()])
		var guide := RouteGuideData.labels()
		ok("lang_%s_guide_labels" % code, guide.size() == RouteGuideData.LABELS.size() and (code == "en" or guide.menu != RouteGuideData.LABELS.menu), str(guide.get("menu")))
	Lang.set_code("en")


# The visible scrolling pages that actually scroll (the bar has more than a page to go): [[what, content height, view height]]
# UI2b: a phone turned over, a window dragged across a class edge. The lobby is re-laid in place: the same nodes, what is typed
# and the focus stay, and the cards sit where the new class's plan says (lobby_layout.gd).
func class_transitions() -> void:
	var pairs := [["compact_to_expanded", Vector2(360, 800), Vector2(1000, 1280), "one", "two"], # A phone sideways (960x432) keeps one column, so the two-column plan is checked on a tablet upright
		["medium_to_large", Vector2(800, 1280), Vector2(1280, 800), "one", "two"],
		["large_to_medium", Vector2(1280, 800), Vector2(800, 1280), "two", "one"],
		["two_columns_to_too_tight_for_two", Vector2(1000, 640), Vector2(853, 640), "two", "one"], # a 640x480 console: the names were a strip two words wide
		["expanded_to_compact", Vector2(1000, 1280), Vector2(360, 800), "two", "one"],
		["compact_to_phone_sideways", Vector2(360, 800), Vector2(960, 432), "one", "one"]]
	for pr in pairs:
		var pv := probe_view(pr[1])
		var main = load("res://main.tscn").instantiate()
		pv[1].add_child(main)
		await settle_layout()
		main.room_edit.text = "AB12"
		Settings.set_server(main.cfg, "10.0.0.5:9999") # the online server lives in Settings since UI2d: the lobby has no field for it
		main.room_edit.grab_focus()
		main.room_edit.caret_column = 3
		var play_card: Node = main.room_edit.get_parent().get_parent().get_parent()
		var before_plan: String = main.lobby.find_children("*", "VBoxContainer", true, false).filter(func(n): return n.has_method("arrange"))[0].plan
		pv[0].size = Vector2i(pr[2])
		await settle_layout()
		await settle_layout()
		var layout: Node = main.lobby.find_children("*", "VBoxContainer", true, false).filter(func(n): return n.has_method("arrange"))[0]
		var tag: String = pr[0]
		ok("transition_%s_plans" % tag, before_plan == pr[3] and layout.plan == pr[4], "%s -> %s" % [before_plan, layout.plan])
		ok("transition_%s_keeps_typed_text" % tag, main.room_edit.text == "AB12" and Settings.server(main.cfg) == "10.0.0.5:9999", "%s %s" % [main.room_edit.text, Settings.server(main.cfg)])
		ok("transition_%s_keeps_focus_and_caret" % tag, main.room_edit.has_focus() and main.room_edit.caret_column == 3, "focus %s caret %d" % [main.room_edit.has_focus(), main.room_edit.caret_column])
		ok("transition_%s_same_cards" % tag, main.room_edit.get_parent().get_parent().get_parent() == play_card and play_card.is_inside_tree())
		ok("transition_%s_nothing_too_wide" % tag, too_wide(main.lobby, pr[2].x, 1400.0, 1400.0).is_empty(), str(too_wide(main.lobby, pr[2].x, 1400.0, 1400.0)))
		pv[0].queue_free()
		await process_frame

# NIGHT textos2: no language may push the lobby past the screen. A long Spanish or German text in a column made the page 30-80 units
# wider than a 960-wide phone sideways (Settings... cut at the right edge); lobby_layout.gd now falls back to one column when the
# columns of the class's plan do not fit. Every control of the lobby, header and footer included, stays inside the view, in each language.
func lobby_in_every_language() -> void:
	var views := {"phone_sideways_960x540": Vector2(960, 540), "phone_sideways_short_960x432": Vector2(960, 432), "tablet_upright_1000x1280": Vector2(1000, 1280),
		"tablet_sideways_1280x800": Vector2(1280, 800), "laptop_1366x768": Vector2(1366, 768), "window_720x480": Vector2(720, 480), "phone_upright_360x800": Vector2(360, 800)}
	for code in Lang.CODES:
		OS.set_environment("COOP_PORTAL_LANG", code)
		Lang.set_code(code)
		for tag in views:
			var view: Vector2 = views[tag]
			wipe("user://check_ui_roms/saves")
			wipe("user://check_ui_roms")
			wipe("user://check_ui_pick")
			var pv := probe_view(view)
			var main = load("res://main.tscn").instantiate()
			pv[1].add_child(main)
			await settle_layout()
			main.library.validator = func(_d): return "" # stand-ins: the lobby shows its game card (the longest buttons) once a ROM is picked
			for n in 2:
				dummy("user://check_ui_pick/lang%d.gba" % n, 4096 + n, n, true)
				main._picked_rom("user://check_ui_pick/lang%d.gba" % n)
			main.friends.remember("192.168.1.20:7777", "ZZ99", "now")
			main._fill_friends()
			await settle_layout()
			await settle_layout()
			var bad := too_wide(main.lobby, view.x, view.x, view.x)
			ok("lobby_%s_%s_inside_the_view" % [code, tag], bad.is_empty() and main.lobby.get_combined_minimum_size().x <= view.x + 0.5, "%s min %s" % [str(bad), main.lobby.get_combined_minimum_size()])
			pv[0].queue_free()
			await process_frame
	OS.set_environment("COOP_PORTAL_LANG", "en")
	Lang.set_code("en")

# NIGHT textos2: the cheat-phrase field hints the phrase to type, in the portal's language (it stayed English while the phrase asked for
# was the translated one), and typing that phrase turns the button on.
func cheat_phrase_hint_in_every_language() -> void:
	for code in Lang.CODES:
		OS.set_environment("COOP_PORTAL_LANG", code)
		Lang.set_code(code)
		var pv := probe_view(Vector2(1280, 800)) # wide: the hint is shown whole
		var main = load("res://main.tscn").instantiate()
		pv[1].add_child(main)
		await settle_layout()
		main._open_slot_settings()
		await settle_layout()
		var screen := settings_screen_in(main)
		screen.show_page(Settings.PAGE_CHEATS)
		await settle_layout()
		var edit: LineEdit = find_all(screen.tabs.get_child(2), "LineEdit", [])[0]
		ok("cheat_phrase_hint_%s_is_the_phrase_to_type" % code, edit.placeholder_text == Settings.cheat_phrase() and (code == "en" or edit.placeholder_text != Settings.CHEAT_PHRASE), "%s vs %s" % [edit.placeholder_text, Settings.cheat_phrase()])
		var go := button(screen.tabs.get_child(2), Lang.t("Enable cheat mode..."))
		edit.text = edit.placeholder_text
		edit.text_changed.emit(edit.text)
		ok("cheat_phrase_hint_%s_typed_turns_the_button_on" % code, go != null and not go.disabled)
		pv[0].queue_free()
		await process_frame
	OS.set_environment("COOP_PORTAL_LANG", "en")
	Lang.set_code("en")

func experimental_marks() -> void:
	var pv := probe_view(Vector2(1280, 800))
	var main = load("res://main.tscn").instantiate()
	pv[1].add_child(main)
	await settle_layout()
	main._open_slot_settings()
	await settle_layout()
	var screen := settings_screen_in(main)
	var marked := {}
	for page: String in [Settings.PAGE_COMMON, SettingsScreen.PAGE_CONTROLLER, SettingsScreen.PAGE_OVERLAYS, SettingsScreen.PAGE_OBS]:
		screen.show_page(page)
		await settle_layout()
		var scroll: Node = screen.tabs.get_node_or_null(NodePath(page))
		marked[page] = scroll != null and scroll.find_child("experimental_tag", true, false) != null
		if page == Settings.PAGE_COMMON and scroll != null:
			marked[page] = scroll.find_children("experimental_tag", "", true, false).any(func(n): return not str(n.get_path()).contains("opt_ai_plus"))
	ok("experimental_controller_page_is_marked", marked[SettingsScreen.PAGE_CONTROLLER] == true)
	ok("experimental_streamer_panel_is_marked", marked[SettingsScreen.PAGE_OVERLAYS] == true)
	ok("experimental_obs_page_is_marked_when_it_exists", marked[SettingsScreen.PAGE_OBS] == true or screen.page_buttons.get_node_or_null(NodePath(SettingsScreen.PAGE_OBS)) == null)
	ok("experimental_common_settings_are_not_marked", marked[Settings.PAGE_COMMON] == false)
	for g_name in ["emerald", "frlg", "rr41"]:
		var g: Array = why_games().filter(func(x): return x[0] == g_name)[0]
		var es := why_settings(g)
		var esc := SettingsScreen.new()
		pv[1].add_child(esc)
		esc.setup(es, ConfigFile.new(), "user://check_profiles.cfg", {}, false)
		await settle_layout()
		var common: Node = esc.tabs.get_child(0)
		var row: Node = common.find_child("opt_ai_plus", true, false)
		var mark: Node = row.find_child("experimental_tag", true, false) if row != null else null
		var mark_info: Button = mark.find_child("info_button", true, false) if mark != null else null
		ok("experimental_extreme_plus_row_is_marked_" + g_name, mark != null and mark_info != null and mark_info.tooltip_text.contains("pair battles"), "row %s" % [row != null])
		esc.queue_free()
	var rr_s := why_settings(why_games().filter(func(x): return x[0] == "rr41")[0])
	rr_s.lacks = ["ai_plus"] # X-RR5: Radical Red has the row now; a game whose record lacks it still shows none
	var rsc := SettingsScreen.new()
	pv[1].add_child(rsc)
	rsc.setup(rr_s, ConfigFile.new(), "user://check_profiles.cfg", {}, false)
	await settle_layout()
	ok("experimental_extreme_plus_absent_without_it", rsc.tabs.get_child(0).find_child("opt_ai_plus", true, false) == null)
	rsc.queue_free()
	var tag: Node = screen.tabs.get_node(NodePath(SettingsScreen.PAGE_CONTROLLER)).find_child("experimental_tag", true, false)
	var label: Label = tag.find_child("experimental_label", true, false)
	var info: Button = tag.find_child("info_button", true, false)
	ok("experimental_tag_is_the_word_and_an_info_button", label != null and label.text == Lang.t("Experimental") and info != null and info.custom_minimum_size.x >= 44.0 and info.tooltip_text.length() > 40, "%s" % [label.text if label != null else "no label"])
	pv[0].queue_free()
	await process_frame
	# achievements: the entry in Saves and the screen itself
	var ss := SavesScreen.new()
	root.add_child(ss)
	ss.setup({"host": true, "together": false, "slots": [], "auto": []}, false)
	await process_frame
	ok("experimental_achievements_entry_is_marked", ss.find_child("Achievements", true, false) != null and ss.find_child("experimental_tag", true, false) != null)
	ss.queue_free()
	var store := AchStore.new("user://check_ach_experimental.json")
	var sc := AchScreen.new()
	sc.setup(store, "em", true)
	root.add_child(sc)
	await process_frame
	await process_frame
	ok("experimental_achievements_screen_is_marked", sc.find_child("experimental_tag", true, false) != null)
	sc.queue_free()
	await process_frame

# UI2b: the in-game menu panel per size class, and the touch keys never drawn over it.
func game_menu_per_class() -> void:
	for d in [["compact", Vector2(360, 800)], ["compact_tall", Vector2(411, 914)], ["short", Vector2(800, 360)], ["short_wide", Vector2(960, 432)], ["medium", Vector2(800, 1280)], ["large", Vector2(1280, 800)]]:
		var view: Vector2 = d[1]
		var pv := probe_view(view)
		var main = load("res://main.tscn").instantiate()
		pv[1].add_child(main)
		await settle_layout()
		main.core = FakeCore.new()
		main.local_info = {}
		main.touch = true
		main._game_screen()
		main._fill_menu()
		main.menu.show()
		main.pad.covered = true
		await settle_layout()
		var r: Rect2 = main.menu.get_global_rect()
		var tag: String = d[0]
		ok("game_menu_%s_inside_the_view" % tag, Rect2(Vector2.ZERO, view).grow(0.5).encloses(r), "%s in %s" % [r, view])
		match tag:
			"compact", "compact_tall":
				ok("game_menu_%s_is_a_bottom_sheet" % tag, r.size.x >= view.x - 56.0 and absf(r.end.y - (view.y - 24.0)) < 12.0 and r.size.y <= view.y * 0.71, str(r))
			"short", "short_wide":
				ok("game_menu_%s_is_centred" % tag, absf(r.get_center().x - view.x / 2.0) < 2.0 and absf(r.get_center().y - view.y / 2.0) < 12.0 and r.size.x <= 600.0, str(r))
			_:
				ok("game_menu_%s_is_centred" % tag, absf(r.get_center().x - view.x / 2.0) < 2.0 and r.size.x <= 560.0 + 40.0, str(r))
		ok("game_menu_%s_buttons_reachable" % tag, main.menu_scroll.get_v_scroll_bar().max_value <= main.menu_scroll.get_v_scroll_bar().page + 0.5 or main.menu_scroll.size.y >= 150.0, "scroll %s" % main.menu_scroll.size)
		ok("game_menu_%s_drawn_over_the_keys" % tag, main.menu.get_index() > main.pad.get_index(), "menu %d pad %d" % [main.menu.get_index(), main.pad.get_index()])
		var layer: Control = main.pad._layer
		var full: float = main.pad.prefs.value("opacity") / 100.0
		ok("game_menu_%s_keys_step_back" % tag, layer.modulate.a <= full * 0.3 + 0.001, "alpha %f of %f" % [layer.modulate.a, full])
		main.pad.covered = false
		var back_to: float = full * (TouchPad.OVERLAP_ALPHA if main.pad.overlapping() else 1.0) # UI3a: the keys over a tablet's picture are translucent
		ok("game_menu_%s_keys_come_back" % tag, absf(layer.modulate.a - back_to) < 0.001, "alpha %f of %f" % [layer.modulate.a, back_to])
		main.pad.covered = true
		pv[0].queue_free()
		await process_frame
	# turned over with the menu open: the panel takes the other class's place
	var pv2 := probe_view(Vector2(360, 800))
	var m2 = load("res://main.tscn").instantiate()
	pv2[1].add_child(m2)
	await settle_layout()
	m2.core = FakeCore.new()
	m2.local_info = {}
	m2.touch = true
	m2._game_screen()
	m2._fill_menu()
	m2.menu.show()
	await settle_layout()
	pv2[0].size = Vector2i(800, 360)
	await settle_layout()
	await settle_layout()
	var r2: Rect2 = m2.menu.get_global_rect()
	ok("game_menu_turned_sideways_becomes_centred", absf(r2.get_center().x - 400.0) < 2.0 and Rect2(0, 0, 800, 360).grow(0.5).encloses(r2), str(r2))
	pv2[0].size = Vector2i(360, 800)
	await settle_layout()
	await settle_layout()
	r2 = m2.menu.get_global_rect()
	ok("game_menu_turned_upright_becomes_a_bottom_sheet", r2.size.x >= 300.0 and Rect2(0, 0, 360, 800).grow(0.5).encloses(r2), str(r2))
	pv2[0].queue_free()
	await process_frame

func scroll_needed(n: Node) -> Array:
	var out := []
	for sc in find_all(n, "ScrollContainer", []):
		if not sc.is_visible_in_tree():
			continue
		var bar: VScrollBar = sc.get_v_scroll_bar()
		if bar.max_value > bar.page + 0.5:
			out.append([str(sc.get_parent().name), bar.max_value, bar.page])
	return out

func desktop_scale() -> void:
	ok("desktop_density_rules", UIScale.desktop_density(96.0, 1.0) == 1.0 and UIScale.desktop_density(144.0, 1.0) == 1.5 and UIScale.desktop_density(0.0, 0.0) == 1.0
		and UIScale.desktop_density(72.0, 2.0) == 2.0 and UIScale.desktop_density(-1.0, 0.0) == 1.0, "dpi and OS scale are not multiplied; none known = 96")
	ok("desktop_before_after_1080p", UIScale.logical_size(Vector2(1920, 1080), 0.0).is_equal_approx(Vector2(853.3333, 480)) and UIScale.desktop_logical_size(Vector2(1920, 1080), 1.0).is_equal_approx(Vector2(1920, 1080)),
		"before: 853x480 units; after: 1920x1080")
	ok("desktop_small_window_keeps_base", UIScale.desktop_factor(Vector2(640, 400), 1.0) == 1.0 and UIScale.desktop_factor(Vector2.ZERO, 1.0) == 1.0)
	var rows := []
	for w in DESKTOP_WINDOWS:
		for dpi in DESKTOP_DPIS:
			var px: Vector2 = w[1]
			var dens: float = UIScale.desktop_density(float(dpi), 0.0)
			var f := UIScale.desktop_factor(px, dens)
			var logical := UIScale.desktop_logical_size(px, dens)
			var per_unit := px.x / logical.x # screen pixels per UI unit
			var tag := "%s_%ddpi" % [w[0], dpi]
			rows.append("%s %d dpi: factor %.3f, %.3f px per unit, %dx%d units" % [w[0], dpi, f, per_unit, logical.x, logical.y])
			var wanted: float = dens # one pixel per unit at 96 dpi, more on a denser screen
			var room := minf(px.x / 1366.0, px.y / 768.0) # ... but never fewer than 1366x768 units
			ok("desktop_%s_unit_size" % tag, absf(per_unit - maxf(minf(wanted, room), minf(wanted, 1.0))) < 0.001, "%.3f px per unit, wanted %.3f, room %.3f" % [per_unit, wanted, room])
			ok("desktop_%s_shows_at_least_1366x768_units" % tag, logical.x >= 1366.0 - 0.5 and logical.y >= 768.0 - 0.5, "%dx%d units" % [logical.x, logical.y])
			var pv := probe_view(logical)
			var main = load("res://main.tscn").instantiate()
			pv[1].add_child(main)
			await settle_layout()
			main.friends.remember("127.0.0.1:7777", "ZZ99", "now")
			main._fill_friends()
			await settle_layout()
			var bad := scroll_needed(main.lobby)
			# The fixture is a heavy library (2 ROMs and 4 partners). From 900 units tall the lobby fits whole; at the 1366x768 floor
			# the library may scroll a little (never more than 1.4 pages), the cards being on one line already.
			var lobby_ok: bool = bad.is_empty() or (logical.y < 900.0 and bad[0][1] <= bad[0][2] * 1.4)
			ok("desktop_%s_%dx%d_lobby_no_scroll" % [tag, logical.x, logical.y], lobby_ok, str(bad))
			main._open_slot_settings()
			await settle_layout()
			var s: Node = settings_screen_of(main)
			var shown: float = s.tabs.size.y # the catalog pages are long lists and scroll by nature: what must hold is that the room above them is small
			ok("desktop_%s_settings_page_area" % tag, shown >= logical.y * 0.45 and too_wide(s, logical.x, logical.x, logical.x).is_empty(), "%.0f of %.0f units tall" % [shown, logical.y])
			for i in [2, 5, 10]: # the short pages (Cheats, Partner, About) fit whole
				s.tabs.current_tab = i
				await settle_layout()
				bad = scroll_needed(s.tabs.get_child(i))
				ok("desktop_%s_settings_page_%d_no_scroll" % [tag, i], bad.is_empty() or logical.y < 800, str(bad))
			pv[0].queue_free()
			await process_frame
			var pv2 := probe_view(logical)
			var lg := LocalGame.new()
			lg.setup(func(): return "", func(_i): pass, "", FakePlugin.new())
			pv2[1].add_child(lg)
			await settle_layout()
			bad = scroll_needed(lg)
			ok("desktop_%s_local_game_no_scroll" % tag, bad.is_empty(), str(bad))
			pv2[0].queue_free()
			await process_frame
	for r in rows:
		print("UI info desktop_scale %s" % r)
	# the setting multiplies the factor, live, and phones and tablets do not move
	var px := Vector2(1920, 1080)
	# Large only grows while the window still holds 1366x768 units (a 1080p window is capped, a 1440p one is not)
	var big := Vector2(2560, 1440)
	ok("desktop_ui_size_multiplies", is_equal_approx(UIScale.desktop_factor(big, 1.0, 1.5), 1.5 / 3.0) and is_equal_approx(UIScale.desktop_factor(px, 1.0, 0.75), 0.75 / 2.25)
		and UIScale.desktop_logical_size(big, 1.0, 1.5).is_equal_approx(Vector2(2560, 1440) / 1.5) and UIScale.desktop_logical_size(px, 1.0, 0.75).is_equal_approx(Vector2(2560, 1440))
		and UIScale.desktop_factor(px, 1.0, 1.5) < 1.5 / 2.25)
	var w := Window.new()
	UIScale.apply_desktop(w, big, 1.0)
	var normal := w.content_scale_factor
	UIScale.apply_desktop(w, big, 1.0, 1.5)
	ok("desktop_apply_is_live", is_equal_approx(normal, 1.0 / 3.0) and is_equal_approx(w.content_scale_factor, 1.5 / 3.0), "%s %s" % [normal, w.content_scale_factor])
	w.free()
	ok("desktop_leaves_handhelds_alone", is_equal_approx(UIScale.factor(Vector2(2400, 1080), 420.0 / 160.0), 2.5 / 2.25) and UIScale.logical_size(Vector2(2400, 1080), 420.0 / 160.0).is_equal_approx(Vector2(960, 432))
		and UIScale.logical_size(Vector2(2880, 1800), 2.0).is_equal_approx(Vector2(1440, 900)))

func ui_size_setting() -> void:
	var cfg := ConfigFile.new()
	ok("ui_size_default_is_small", Settings.ui_size(cfg) == "small" and Settings.ui_size_factor(cfg) == 0.75)
	for e in Settings.UI_SIZES:
		Settings.set_ui_size(cfg, e[0])
		ok("ui_size_%s_stored" % e[0], Settings.ui_size(cfg) == e[0] and Settings.ui_size_factor(cfg) == e[1])
	cfg.set_value("portal", "ui_size", "huge")
	ok("ui_size_unknown_is_default", Settings.ui_size(cfg) == "small")
	Settings.set_ui_size(cfg, "huge")
	ok("ui_size_set_unknown_is_default", Settings.ui_size(cfg) == "small")
	ok("ui_size_values_in_order", Settings.UI_SIZES.map(func(e): return e[0]) == ["small", "normal", "large", "xlarge"] and Settings.UI_SIZES[1][1] == 1.0)
	# the row on the settings screen changes the window's scale at once and is kept
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await settle_layout()
	main._open_slot_settings()
	await settle_layout()
	var s: Node = settings_screen_of(main)
	var pick: OptionButton = s.find_child("UiSizePick", true, false)
	ok("ui_size_row_exists", pick != null and pick.item_count == 3 and pick.selected == 0 and pick.get_item_text(2) == "Large", str(pick))
	var fired := [0]
	s.ui_size_changed.connect(func(): fired[0] += 1)
	pick.select(2)
	pick.item_selected.emit(2)
	ok("ui_size_row_applies_and_saves", fired[0] == 1 and Settings.ui_size(main.cfg) == "large" and ConfigFile.new().load(main.config_path) == OK, str(Settings.ui_size(main.cfg)))
	var saved := ConfigFile.new()
	saved.load(main.config_path)
	ok("ui_size_is_in_the_cfg", saved.get_value("portal", "ui_size", "") == "large")
	Settings.set_ui_size(main.cfg, "normal")
	main._save_cfg()
	main.queue_free()
	await process_frame

# The tutorial: ten screens, Skip on each, the flag, the controls from the code, every device, every language
func tutorial_checks() -> void:
	var KEYS: Dictionary = load("res://main.gd").KEYS
	var cfg := ConfigFile.new()
	ok("tutorial_unseen_by_default", not Tutorial.seen(cfg))
	Tutorial.mark_seen(cfg)
	ok("tutorial_flag_stored", Tutorial.seen(cfg) and cfg.get_value("portal", "tutorial_seen", false) == true)
	var all_kinds := ["keyboard", "gamepad", "touch"]
	var screens := Tutorial.build_screens(all_kinds, KEYS)
	ok("tutorial_ten_screens", screens.size() == 10 and screens.map(func(s): return s.id) == ["welcome", "game", "rooms", "family", "menu", "keys", "together", "decides", "settings", "before"], str(screens.size()))
	var empty := screens.filter(func(s): return s.lines.is_empty() or s.title == "")
	ok("tutorial_every_screen_has_text", empty.is_empty(), str(empty))
	# the controls are the code's: the keyboard line names every key main.gd reads, the menu line names Esc, the Guide button, the handle
	var line: String = Tutorial.key_line(KEYS)
	ok("tutorial_keyboard_keys_from_the_code", line == "Keyboard: arrow keys move, X is A, Z is B, Backspace is Select, Enter is Start, S is R, A is L.", line)
	ok("tutorial_menu_names_the_ways", screens[4].lines.size() == 3 and screens[4].lines[0].contains("Esc") and screens[4].lines[1].contains("Guide") and screens[4].lines[1].contains("Select and Start")
		and screens[4].lines[2].contains("double-tap") and screens[4].lines[2].contains("Menu handle"), str(screens[4].lines))
	ok("tutorial_menu_hold_time_is_the_codes", Gamepad.MENU_HOLD_S < 1.0 and not screens[4].lines[1].contains("seconds"), str(Gamepad.MENU_HOLD_S))
	ok("tutorial_together_radius_is_the_default", screens[6].lines[1].contains("%d tiles" % Settings.default_of("together_tiles")), str(screens[6].lines))
	ok("tutorial_the_pages_it_points_to_exist", screens[5].lines[1].contains(SettingsScreen.PAGE_CONTROLLER) and screens[5].lines[2].contains(SettingsScreen.PAGE_TOUCH) and screens[7].lines[0].contains("Settings > Rules") and SettingsScreen.CAT_PAGES.has("Rules"), "")
	var one_kind := Tutorial.build_screens(["keyboard"], KEYS)
	ok("tutorial_only_the_devices_in_use", one_kind[4].lines.size() == 1 and one_kind[5].lines.size() == 1 and not str(one_kind[4].lines).contains("Guide"))
	ok("tutorial_last_screen_is_the_disclaimer", screens[9].lines == [Tutorial.DISCLAIMER_USE, Tutorial.DISCLAIMER_AFFILIATION])
	ok("tutorial_words_to_avoid", not _has_avoided_word(str(screens) + Tutorial.DISCLAIMER_USE + Tutorial.DISCLAIMER_AFFILIATION), "")
	ok("tutorial_detect_kinds", Tutorial.detect_kinds(true).has("gamepad") and Tutorial.detect_kinds(false).has("keyboard"))

	# in the portal: the Help page opens over the lobby and Back returns; Settings > About shows it again and Back returns to Settings
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await settle_layout()
	var resumed := [0]
	main._show_tutorial(func(): resumed[0] += 1)
	await settle_layout()
	ok("tutorial_portal_shows_over_the_lobby", main.help_screen != null and not main.lobby.visible and main.help_screen.is_visible_in_tree())
	ok("tutorial_help_lists_eight_topics", main.help_screen.cards.size() == 8, str(main.help_screen.cards.size()))
	main.help_screen.back_button.pressed.emit()
	await settle_layout()
	ok("tutorial_portal_back_goes_on", main.help_screen == null and main.lobby.visible and resumed[0] == 1)
	main._open_settings(SettingsScreen.PAGE_ABOUT)
	await settle_layout()
	var again := button(settings_screen_of(main), "Help")
	ok("tutorial_about_has_show_again", again != null)
	again.pressed.emit()
	await settle_layout()
	ok("tutorial_about_shows_it_again", main.help_screen != null and settings_screen_of(main) != null and not settings_screen_of(main).visible)
	main.help_screen.back_button.pressed.emit()
	await settle_layout()
	ok("tutorial_about_returns_to_settings", main.help_screen == null and settings_screen_of(main).visible)
	main.selected_rom = ""
	main._play("")
	ok("tutorial_does_not_precede_a_refusal", main.help_screen == null and main.core == null) # no ROM: the error shows, no help for a game that cannot start
	main.queue_free()
	await process_frame

func _has_avoided_word(text: String) -> bool:
	var low := text.to_lower()
	for w in ["adaptation", "remaster", "version of pok", "official"]:
		var from := 0
		while true:
			var at := low.find(w, from)
			if at < 0:
				break
			if not (w == "official" and at >= 2 and low.substr(at - 2, 2) == "un"):
				return true
			from = at + 1
	return false

func settings_screen_in(n: Node) -> Control:
	for ch in n.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			return ch
	return null

# UI2c: Settings built once and re-laid on a class change: the same nodes, the page, what was typed and the focus stay.
func settings_per_class() -> void:
	var pairs := [["compact_to_short", Vector2(360, 800), Vector2(960, 432)], ["short_to_compact", Vector2(960, 432), Vector2(360, 800)],
		["medium_to_compact", Vector2(800, 1280), Vector2(360, 800)], ["compact_to_large", Vector2(360, 800), Vector2(1280, 800)],
		["large_to_short", Vector2(1280, 800), Vector2(960, 432)]]
	for pr in pairs:
		var pv := probe_view(pr[1])
		var main = load("res://main.tscn").instantiate()
		pv[1].add_child(main)
		await settle_layout()
		main._open_slot_settings()
		await settle_layout()
		var screen := settings_screen_in(main)
		screen.show_page(Settings.PAGE_CHEATS)
		await settle_layout()
		var edit: LineEdit = find_all(screen.tabs.get_child(2), "LineEdit", [])[0]
		edit.text = "typed here"
		edit.grab_focus()
		edit.caret_column = 4
		var pick: OptionButton = screen.page_pick
		var rail: Control = screen.rail
		var tag: String = pr[0]
		pv[0].size = Vector2i(pr[2])
		await settle_layout()
		await settle_layout()
		var compact: bool = pr[2].x < 600
		ok("settings_turn_%s_same_nodes" % tag, screen.page_pick == pick and screen.rail == rail and edit.is_inside_tree() and screen.is_inside_tree())
		ok("settings_turn_%s_keeps_page_text_focus" % tag, screen.current_page() == Settings.PAGE_CHEATS and edit.text == "typed here" and edit.has_focus() and edit.caret_column == 4,
			"%s '%s' focus %s caret %d" % [screen.current_page(), edit.text, edit.has_focus(), edit.caret_column])
		var sideways: bool = not compact and pr[2].y < 480
		if sideways: # the rail has no room for the pages: the drop-down has them, and the rail shows which category they are of
			await settle_layout()
			var cat: Control = screen.cat_buttons.get_node("cat_Rules")
			ok("settings_turn_%s_pages_in_reach" % tag, not screen.rail_sep.is_visible_in_tree() and pick.item_count == 3 and pick.text == Lang.t(Settings.PAGE_CHEATS)
				and screen.rail_scroll.get_global_rect().grow(1).encloses(cat.get_global_rect()), "%s in %s" % [cat.get_global_rect(), screen.rail_scroll.get_global_rect()])
			ok("settings_turn_%s_one_row_above_the_page" % tag, absf(pick.global_position.y - screen.level_pick.global_position.y) < 2 and absf(pick.global_position.y - screen.search_field.global_position.y) < 2,
				"%s %s %s" % [pick.global_position, screen.level_pick.global_position, screen.search_field.global_position])
		ok("settings_turn_%s_layout" % tag, pick.is_visible_in_tree() == (compact or sideways) and rail.is_visible_in_tree() == not compact and pick.selected == 2 and screen.page_buttons.get_child(2).button_pressed,
			"pick %s rail %s" % [pick.is_visible_in_tree(), rail.is_visible_in_tree()])
		ok("settings_turn_%s_nothing_too_wide" % tag, too_wide(screen, pr[2].x, 1400.0, 1400.0).is_empty(), str(too_wide(screen, pr[2].x, 1400.0, 1400.0)))
		var back: Control = screen.back_button
		ok("settings_turn_%s_back_in_place" % tag, back.is_visible_in_tree() and back.get_parent() == (screen.back_slot if (not compact and pr[2].y < 480) else screen.head))
		pv[0].queue_free()
		await process_frame
	# the focus follows to the other layout's twin, and Back keeps it when it moves into the rail
	var pv := probe_view(Vector2(360, 800))
	var main = load("res://main.tscn").instantiate()
	pv[1].add_child(main)
	await settle_layout()
	main._open_slot_settings()
	await settle_layout()
	var screen := settings_screen_in(main)
	screen.page_pick.grab_focus()
	pv[0].size = Vector2i(1280, 800)
	await settle_layout()
	await settle_layout()
	ok("settings_turn_drop_down_focus_moves_to_the_rail", screen.cat_buttons.get_child(0).has_focus(), str(main.get_viewport().gui_get_focus_owner()))
	screen.back_button.grab_focus()
	pv[0].size = Vector2i(960, 432)
	await settle_layout()
	await settle_layout()
	ok("settings_turn_back_keeps_focus_in_the_rail", screen.back_button.has_focus() and screen.back_button.get_parent() == screen.back_slot, str(main.get_viewport().gui_get_focus_owner()))
	pv[0].queue_free()
	await process_frame
	# the page hand-over: the language and UI size sit in Common settings and the intro sentence heads the page; nothing above the pages
	var pv3 := probe_view(Vector2(360, 800))
	var m3 = load("res://main.tscn").instantiate()
	pv3[1].add_child(m3)
	await settle_layout()
	m3._open_slot_settings()
	await settle_layout()
	var s3 := settings_screen_in(m3)
	var common: Node = s3.pages[Settings.PAGE_COMMON].box
	var general: Node = s3.tabs.get_child(12)
	ok("settings_general_holds_language_and_ui_size", general.find_child("LanguagePick", true, false) != null and general.find_child("UiSizePick", true, false) != null)
	ok("settings_common_holds_the_intro", find_all(common, "Label", []).any(func(l): return l.text == "These rules apply when a game starts. The room's host decides the shared ones."))
	ok("settings_chrome_is_one_bar", s3.tabs.get_global_rect().position.y <= 16.0 + 56.0 + 12.0 + s3.tools.get_global_rect().size.y + 8.0 + 1.0, str(s3.tabs.get_global_rect()))
	pv3[0].queue_free()
	await process_frame

# UI2c: the back map. Android's back (main._back()), Esc and a controller's B go one level up from every screen outside a game; only the
# lobby is left (Android's back), and a host leaving the Local game screen is asked. On a handheld and on a PC.
func back_navigation() -> void:
	for dev in [["handheld", Vector2(360, 800), 1], ["pc", Vector2(1280, 800), 0]]:
		UIScale.handheld_forced = dev[2]
		var tag: String = dev[0]
		var pv := probe_view(dev[1])
		var main = load("res://main.tscn").instantiate()
		pv[1].add_child(main)
		await settle_layout()
		ok("back_%s_lobby_has_nothing_above_it" % tag, main.screens.is_empty() and not main.screens.back())
		main._back(true) # Esc on the lobby leaves it alone
		ok("back_%s_esc_on_the_lobby_stays" % tag, main.lobby.visible and main.is_inside_tree())
		# Settings -> lobby, by Android's back, by Esc
		for way in ["android", "esc"]:
			main._open_slot_settings()
			await settle_layout()
			var s := settings_screen_in(main)
			ok("back_%s_settings_is_on_the_stack_%s" % [tag, way], s != null and not main.lobby.visible and not main.screens.is_empty())
			if way == "android":
				main._back()
			else:
				var esc := InputEventKey.new()
				esc.keycode = KEY_ESCAPE
				esc.pressed = true
				main._input(esc)
			await settle_layout()
			ok("back_%s_settings_to_lobby_%s" % [tag, way], main.lobby.visible and settings_screen_in(main) == null and main.screens.is_empty())
		# a dialog of Settings first, then the screen
		main._open_slot_settings()
		await settle_layout()
		var s2 := settings_screen_in(main)
		Notices.open("D38", s2) # a dialog of Settings (was _say)
		await settle_layout()
		ok("back_%s_dialog_is_open" % tag, dlg_named("D38") != null and dlg_named("D38").visible)
		main._back()
		await settle_layout()
		ok("back_%s_dialog_closes_before_the_screen" % tag, dlg_named("D38") == null and is_instance_valid(s2) and s2.is_inside_tree() and not main.lobby.visible)
		# the layout editor over Settings: closes first
		s2.edit_layout.emit()
		await settle_layout()
		ok("back_%s_editor_opens_over_settings" % tag, main.layout_editor != null)
		main._back()
		await settle_layout()
		ok("back_%s_editor_closes_before_settings" % tag, main.layout_editor == null and s2.is_inside_tree() and not main.lobby.visible)
		# the Help page over Settings: one press closes it and returns to Settings
		s2.tutorial_requested.emit()
		await settle_layout()
		var tut: Control = main.help_screen
		ok("back_%s_help_on_top" % tag, tut != null and main.screens.top().screen == tut and main.screens.top().own_esc and main.screens.top().own_pad)
		main._back()
		await settle_layout()
		ok("back_%s_help_back_returns_to_settings" % tag, main.help_screen == null and s2.is_inside_tree() and s2.visible and not main.lobby.visible)
		main._back()
		await settle_layout()
		ok("back_%s_then_settings_to_lobby" % tag, main.lobby.visible and main.screens.is_empty())
		# Local game: not hosting -> lobby; waiting -> the two cards; Saves -> the screen; hosting -> asks
		main._open_local()
		await settle_layout()
		var lg: Control = null
		for ch in main.get_children():
			if ch.get_script() != null and ch.get_script().resource_path.ends_with("local_game.gd"):
				lg = ch
		ok("back_%s_local_is_on_the_stack" % tag, lg != null and not main.lobby.visible and main.screens.top().screen == lg and not main.screens.top().own_pad)
		lg.waiting = true
		lg.main_box.hide()
		lg.wait_box.show()
		main._back()
		await settle_layout()
		ok("back_%s_local_waiting_goes_to_the_cards" % tag, is_instance_valid(lg) and lg.is_inside_tree() and not lg.waiting and lg.main_box.visible and not main.lobby.visible)
		lg.host_box.add_child(Label.new()) # it is hosting
		main._back()
		await settle_layout()
		var ask: Node = dlg_named("D31")
		ok("back_%s_local_host_is_asked" % tag, ask != null and lg.is_inside_tree() and not main.lobby.visible)
		main._back() # Android back on the question answers it: Cancel
		await settle_layout()
		ok("back_%s_local_question_back_keeps_hosting" % tag, lg.is_inside_tree() and not main.lobby.visible and open_dialogs().is_empty())
		var b := button(lg, "Back")
		b.pressed.emit() # the on-screen Back asks the same
		await settle_layout()
		var ask2: Array = open_dialogs()
		ok("back_%s_local_back_button_asks" % tag, ask2.size() == 1)
		ask2[0].confirm()
		await settle_layout()
		ok("back_%s_local_leave_confirmed_goes_to_the_lobby" % tag, main.lobby.visible and main.screens.is_empty())
		# a controller's B on the Local game screen (it reads none itself) goes up too
		main._open_local()
		await settle_layout()
		var pad_b := InputEventJoypadButton.new()
		pad_b.button_index = ui_cancel_button()
		pad_b.pressed = true
		main._input(pad_b)
		await settle_layout()
		ok("back_%s_local_pad_b_goes_up" % tag, main.lobby.visible and main.screens.is_empty())
		pv[0].queue_free()
		await process_frame
	UIScale.handheld_forced = -1
	# in a game: the tutorial over the game's Settings is the topmost; back turns a page, then the settings close, then the menu
	var pv2 := probe_view(Vector2(800, 360))
	var m2 = load("res://main.tscn").instantiate()
	pv2[1].add_child(m2)
	await settle_layout()
	m2.core = FakeCore.new()
	m2.local_info = {}
	m2.touch = true
	m2._game_screen()
	await settle_layout()
	m2._open_game_settings()
	await settle_layout()
	ok("back_game_settings_closes_by_back", m2.game_settings != null)
	m2._back()
	await settle_layout()
	ok("back_game_settings_closed", m2.game_settings == null)
	pv2[0].queue_free()
	await process_frame

# UI2d: the online server field left the lobby for Settings > Common settings (value and behaviour unchanged), and the Play card without
# a ROM leads to adding one instead of offering what would fail.
func lobby_server_and_no_rom() -> void:
	wipe("user://check_ui_roms")
	wipe("user://check_ui_pick")
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var edits := find_all(main.lobby, "LineEdit", []).filter(func(e): return not main.friends_box.is_ancestor_of(e)) # a partner's name is another field (UI3)
	ok("lobby_has_no_server_field", main.get("server_edit") == null and edits.size() == 1 and edits[0] == main.room_edit
		and not find_all(main.lobby, "Label", []).any(func(l): return l.text == "Game server"), str(edits.size()))
	# the Play card, no ROM: the way to add one is its only action, and it is the one primary button of the lobby
	var primaries := func() -> Array:
		return find_all(main.lobby, "Button", []).filter(func(b): return b.is_visible_in_tree() and b.theme_type_variation == "PrimaryButton" and not main.friends_box.is_ancestor_of(b)) # "Play again" on a partner row is UI3's
	ok("no_rom_play_card_leads_to_add", main.selected_rom == "" and main.play_ready.all(func(c): return not c.is_visible_in_tree())
		and main.play_no_rom.all(func(c): return c.is_visible_in_tree()), "")
	ok("no_rom_one_primary", primaries.call().size() == 1 and primaries.call()[0].text == "Add a ROM...", str(primaries.call().map(func(b): return b.text)))
	ok("no_rom_nothing_that_fails_is_offered", not button(main.lobby, "Create a room").is_visible_in_tree() and not button(main.lobby, "New game").is_visible_in_tree()
		and not button(main.lobby, "Join").is_visible_in_tree())
	main.room_edit.text = "AB12" # typed values survive the Play card changing state
	main.library.validator = func(_d): return ""
	dummy("user://check_ui_pick/a.gba", 2000, 3, true)
	main._picked_rom("user://check_ui_pick/a.gba")
	await process_frame
	ok("rom_play_card_offers_the_ways_to_play", main.play_ready.all(func(c): return c.is_visible_in_tree()) and main.play_no_rom.all(func(c): return not c.is_visible_in_tree())
		and main.room_edit.text == "AB12", "")
	ok("rom_one_primary", primaries.call().size() == 1 and primaries.call()[0].text == "New game", str(primaries.call().map(func(b): return b.text)))
	# the server a game starts with is the one set in Settings (a partner's or the Local game's own address wins when given)
	main._open_slot_settings()
	await process_frame
	await process_frame
	var screen: Control = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			screen = ch
	var edit: LineEdit = screen.find_child("ServerEdit", true, false) if screen != null else null
	var err: Label = screen.find_child("ServerError", true, false) if screen != null else null
	ok("server_field_in_common_settings", edit != null and err != null and screen.current_page() == Settings.PAGE_COMMON and edit.text == Settings.server(main.cfg) and not err.visible)
	var before := Settings.server(main.cfg)
	edit.text = "bad host!"
	edit.text_changed.emit(edit.text)
	ok("server_field_says_what_is_wrong", err.visible and err.text.contains("That is not an address") and Settings.server(main.cfg) == before, err.text)
	edit.text = "relay.example.org:99999"
	edit.text_changed.emit(edit.text)
	ok("server_field_says_the_port", err.visible and err.text.contains("port") and Settings.server(main.cfg) == before, err.text)
	edit.text = "10.1.2.3:9000"
	edit.text_changed.emit(edit.text)
	var saved := ConfigFile.new()
	saved.load(main.config_path)
	ok("server_field_stores_a_valid_value", not err.visible and Settings.server(main.cfg) == "10.1.2.3:9000" and saved.get_value("portal", "server") == "10.1.2.3:9000")
	ok("game_uses_the_settings_server", main._server_text() == "10.1.2.3:9000" and main._server_text("192.168.49.1:7777") == "192.168.49.1:7777")
	screen.closed.emit()
	await process_frame
	main.queue_free()
	await process_frame
	var second = load("res://main.tscn").instantiate()
	root.add_child(second)
	await process_frame
	ok("server_setting_survives_a_restart", Settings.server(second.cfg) == "10.1.2.3:9000")
	second.queue_free()
	await process_frame
	wipe("user://check_ui_roms")
	wipe("user://check_ui_pick")


# ---- UI3b: errors become choices (notices.gd) --------------------------------------------------------------------------------

func _initialize() -> void:
	if not start_run():
		return
	await process_frame # the main loop is running before the first test builds nodes
	scale_rule()
	await desktop_scale()
	await ui_size_setting()
	await tutorial_checks()
	await layouts()
	await class_transitions()
	await lobby_in_every_language()
	await cheat_phrase_hint_in_every_language()
	await experimental_marks()
	await lobby_server_and_no_rom()
	await local_game_per_class()
	await game_menu_per_class()
	await settings_per_class()
	await back_navigation()
	await voice_ui()
	await languages()
	await page_refill()
	finish_run()
