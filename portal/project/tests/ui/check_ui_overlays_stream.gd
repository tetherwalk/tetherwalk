# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "overlays_stream" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): the in-game overlays, the game menu and the streamer panel.
# Prints "UI name=ok|FAIL detail" and "UI done failed=N". COOP_PORTAL_CFG must point to a scratch cfg: the checks write settings.
extends "res://tests/ui/ui_base.gd"

func overlay_prefs_logic() -> void:
	var o := OverlayPrefs.new()
	ok("overlay_defaults_are_pixel_art_and_a_text_box", o.value("style") == "pixel" and o.value("palette") == "textbox" and o.value("size") == "normal"
		and o.value("opacity") == 90)
	ok("overlay_defaults_places_and_timing", ["pos_invite", "pos_notice", "pos_hint"].all(func(k): return o.value(k) == "top")
		and o.value("invite_secs") == 0 and o.value("notice_secs") == 6 and o.value("hint_secs") == 0)
	ok("overlay_defaults_status_band_only_in_the_menu", o.value("show_band") == false and o.value("band_room") == false and o.value("show_hint") == true)
	# the room code stays out of the band by default; a cfg saved before the change (no marker) cannot tell "old default" from "turned on", so it loads as off once
	var old_cfg := ConfigFile.new()
	old_cfg.set_value("overlay", "band_room", true)
	var o_old := OverlayPrefs.new()
	o_old.load_from(old_cfg)
	ok("band_room_old_cfg_without_marker_loads_off", o_old.value("band_room") == false)
	var fresh_cfg := ConfigFile.new()
	var o_fresh := OverlayPrefs.new()
	o_fresh.load_from(fresh_cfg)
	ok("band_room_no_overlay_section_is_off", o_fresh.value("band_room") == false)
	o_old.set_value("band_room", true) # the player turns it on after the change
	var saved_cfg := ConfigFile.new()
	o_old.save_to(saved_cfg)
	var o_back := OverlayPrefs.new()
	o_back.load_from(saved_cfg)
	ok("band_room_turned_on_after_the_change_is_kept", o_back.value("band_room") == true and saved_cfg.has_section_key("overlay", OverlayPrefs.BAND_ROOM_MARK))
	var off_cfg := ConfigFile.new()
	OverlayPrefs.new().save_to(off_cfg)
	var o_off := OverlayPrefs.new()
	o_off.load_from(off_cfg)
	ok("band_room_default_off_round_trips", o_off.value("band_room") == false)
	ok("overlay_sizes_are_crisp_font_sizes", OverlayPrefs.SIZES.values().all(func(px): return px % 8 == 0))
	var c := ConfigFile.new()
	c.set_value("overlay", "style", "neon")
	c.set_value("overlay", "palette", "rose")
	c.set_value("overlay", "opacity", 500)
	c.set_value("overlay", "notice_secs", "soon")
	c.set_value("overlay", "show_band", 3)
	c.set_value("overlay", "pos_hint", "custom") # no spot saved with it
	c.set_value("overlay", "custom_invite", {"x": "left", "y": 0.5})
	o.load_from(c)
	ok("overlay_clean_a_bad_cfg", o.value("style") == "pixel" and o.value("palette") == "rose" and o.value("opacity") == 100 and o.value("notice_secs") == 6
		and o.value("show_band") == false and o.value("pos_hint") == "top" and o.custom.is_empty(), str(o.values))
	c.set_value("overlay", "custom_invite", {"x": 0, "y": 1})
	o.load_from(c)
	ok("overlay_spot_with_whole_numbers", o.custom.get("invite", {}) == {"x": 0.0, "y": 1.0}, str(o.custom))
	o.set_value("style", "modern")
	o.set_value("size", "xlarge")
	o.set_value("pos_notice", "bottom")
	o.set_custom("invite", 0.25, 0.75)
	o.set_value("invite_secs", 15)
	o.save_to(c)
	var back := OverlayPrefs.new()
	back.load_from(c)
	ok("overlay_saved_and_loaded", back.values == o.values and back.custom == o.custom and back.value("pos_invite") == "custom"
		and back.place("invite").x == 0.25 and back.place("invite").y == 0.75 and back.font_px() == 32 and is_equal_approx(back.factor(), 2.0), str(back.values))
	ok("overlay_saved_in_its_own_section", c.has_section_key("overlay", "style") and c.get_value("overlay", "custom_invite") == {"x": 0.25, "y": 0.75})
	o.reset()
	ok("overlay_reset", o.values == OverlayPrefs.new().values and o.custom.is_empty())
	# the places: every slot, three boxes stacked, inside the viewport and the safe frame on every phone and tablet size
	var bad := []
	for d in DEVICES:
		var view := UIScale.logical_size(d[1], d[2] / 160.0)
		var k := minf(view.x / 240.0, view.y / 160.0)
		var pic := Rect2((view - Vector2(240, 160) * k) / 2.0, Vector2(240, 160) * k)
		var safe := Rect2(16, 16, view.x - 32, view.y - 32)
		for slot in OverlayPrefs.SLOTS:
			var cursors := {}
			for big in [Vector2(180, 40), Vector2(420, 200), Vector2(520, 260)]:
				var sz := Vector2(minf(big.x, safe.size.x), big.y) # the game caps a box to the safe width (main.gd _update_partner, UI2a)
				var at := OverlayStyle.place(slot, sz, pic, safe, cursors, Vector2(1.0, 1.0))
				if not safe.encloses(Rect2(at, sz)):
					bad.append("%s %s %s %s" % [d[0], slot, sz, at])
	ok("overlay_every_slot_inside_the_screen_on_phones_and_tablets", bad.is_empty(), str(bad))
	var c1 := {}
	var a := OverlayStyle.place("top", Vector2(100, 30), Rect2(0, 0, 720, 480), Rect2(0, 0, 720, 480), c1)
	var b := OverlayStyle.place("top", Vector2(100, 30), Rect2(0, 0, 720, 480), Rect2(0, 0, 720, 480), c1)
	ok("overlay_boxes_of_one_slot_stack", b.y >= a.y + 30.0 and is_equal_approx(a.x, 310.0), "%s %s" % [a, b])
	ok("overlay_corner_is_top_right", OverlayStyle.place("corner", Vector2(100, 100), Rect2(0, 0, 720, 480), Rect2(0, 0, 720, 480), {}).x > 500.0)
	var moved := OverlayStyle.clear_of(Rect2(300, 10, 100, 40), [Rect2(280, 0, 200, 60)], Rect2(0, 0, 720, 480), false)
	ok("overlay_clears_a_touch_key", moved.y >= 60.0, str(moved))
	# every palette gives both styles a readable pair (text against the box: far apart in lightness)
	for id in OverlayStyle.PALETTES:
		var p := OverlayPrefs.new()
		p.set_value("palette", id)
		var fill := OverlayStyle.color(p, "fill")
		var text := OverlayStyle.color(p, "text")
		var mfill := OverlayStyle.color(p, "mfill")
		var mtext := OverlayStyle.color(p, "mtext")
		ok("overlay_palette_%s_is_readable" % id, absf(fill.get_luminance() - text.get_luminance()) > 0.4 and absf(mfill.get_luminance() - mtext.get_luminance()) > 0.4)
	ok("overlay_catalog_palettes_exist", OverlayPrefs.CATALOG.filter(func(e): return e.id == "palette")[0].values.all(func(v): return OverlayStyle.PALETTES.has(v[0])))

# A game screen of the given size (a probe view, or the root when logical is zero) with the fake core, touch keys on
func overlay_game(logical: Vector2) -> Array:
	var pv: Array = probe_view(logical) if logical != Vector2.ZERO else [null, root]
	var main = load("res://main.tscn").instantiate()
	pv[1].add_child(main)
	await process_frame
	main.core = FakeCore.new()
	main.touch = true
	main._game_screen()
	await settle_layout()
	return [pv[0], main]

func overlay_in_the_game() -> void:
	var made := await overlay_game(Vector2.ZERO)
	var main = made[1]
	var st := {"in_room": true, "host": true, "partner": true, "room": "ABCD", "settings": {}}
	main._on_status(st)
	main._update_partner(false)
	# the defaults: pixel art, and the status band only while the menu is open
	ok("overlay_default_is_pixel_art", main.invite_box.get_theme_stylebox("panel") is StyleBoxTexture and main.notice.get_theme_stylebox("panel") is StyleBoxTexture
		and main.partner_hint.get_theme_stylebox("panel") is StyleBoxTexture and main.hud.get_theme_stylebox("normal") is StyleBoxTexture)
	ok("overlay_default_text_is_the_palettes", main.invite_label.get_theme_color("font_color") == OverlayStyle.color(main.overlay_prefs, "text")
		and main.invite_label.get_theme_font_size("font_size") == 16 and main.notice.label.get_theme_font_size("font_size") == 16)
	ok("overlay_default_opacity", is_equal_approx(main.invite_box.modulate.a, 0.9) and is_equal_approx(main.partner_hint.modulate.a, 0.9))
	ok("status_band_hidden_during_play", not main.hud.visible)
	main._toggle_menu()
	main._update_partner(false)
	ok("status_band_shows_with_the_menu_open", main.hud.visible and main.hud.text == "Partner: connected", main.hud.text) # no room code by default (band_room)
	ok("menu_shows_the_room_code_by_default", menu_text(main).contains("ABCD"))
	main._toggle_menu()
	main._update_partner(false)
	ok("status_band_goes_with_the_menu", not main.hud.visible)
	main.overlay_prefs.set_value("show_band", true)
	main._update_partner(false)
	ok("status_band_can_stay_on", main.hud.visible)
	main.overlay_prefs.set_value("band_room", false)
	main._refresh_hud()
	ok("status_band_without_the_room_code", main.hud.text == "Partner: connected", main.hud.text)
	main._toggle_menu()
	ok("menu_still_shows_the_room_code", menu_text(main).contains("ABCD"))
	main._toggle_menu()
	main.overlay_prefs.set_value("show_band", false)
	main.overlay_prefs.set_value("band_room", true)
	# the partner indicator can be turned off on its own
	st["hint"] = {"who": "Player 2", "zone": "Route 103", "dir": 4}
	main._on_status(st)
	main._update_partner(false)
	ok("hint_shows_by_default", main.partner_hint.visible)
	main.overlay_prefs.set_value("show_hint", false)
	main._update_partner(false)
	ok("hint_can_be_turned_off_here", not main.partner_hint.visible)
	main.overlay_prefs.set_value("show_hint", true)
	# with the band hidden the invitation sits at the top of the picture, below the menu handle
	st["invite"] = {"out": false, "who": "Player 1", "zone": "Route 103", "go": false}
	main._on_status(st)
	main._update_partner(false)
	await settle_layout()
	main._update_partner(false)
	var pic: Rect2 = main._picture_rect()
	ok("invitation_at_the_top_without_the_band", main.invite_box.visible and main.invite_box.position.y >= pic.position.y and main.invite_box.position.y < pic.position.y + 80.0
		and not main.hud.visible, str(main.invite_box.position))
	# the look follows the choices: modern, another palette, a bigger size
	main.overlay_prefs.set_value("style", "modern")
	main.overlay_prefs.set_value("palette", "night")
	main.overlay_prefs.set_value("size", "large")
	main.overlay_prefs.set_value("opacity", 60)
	main._restyle_overlays()
	ok("overlay_modern_look", main.invite_box.get_theme_stylebox("panel") is StyleBoxFlat and main.notice.get_theme_stylebox("panel") is StyleBoxFlat
		and main.invite_label.get_theme_font_size("font_size") == 24 and main.invite_label.get_theme_color("font_color") == OverlayStyle.color(main.overlay_prefs, "mtext")
		and is_equal_approx(main.invite_box.modulate.a, 0.6) and main.partner_hint.arrow.tint == OverlayStyle.color(main.overlay_prefs, "mtext"))
	ok("overlay_buttons_follow_the_look_and_stay_a_thumb_tall", main.invite_buttons.get_children().all(func(b): return b.get_theme_stylebox("normal") is StyleBoxFlat and b.custom_minimum_size.y >= 56.0 and b.get_theme_font_size("font_size") == 24 and b.focus_mode == Control.FOCUS_NONE))
	main.overlay_prefs.reset()
	main._restyle_overlays()
	ok("overlay_reset_restores_the_look", main.invite_box.get_theme_stylebox("panel") is StyleBoxTexture and main.invite_label.get_theme_font_size("font_size") == 16)
	# answering still works with every look: Go and Later press, by touch and from the menu
	var core: FakeCore = main.core
	for style in ["pixel", "modern"]:
		main.overlay_prefs.set_value("style", style)
		main._restyle_overlays()
		st["invite"] = {"out": false, "who": "Player 1", "zone": "Route 103", "go": false}
		main._on_status(st)
		main._update_partner(false)
		button(main.invite_buttons, "Go").pressed.emit()
		ok("overlay_go_works_in_%s" % style, core.lua.back() == "coop.client:invite_answer(true)" and not main.invite_box.visible, str(core.lua.back()))
	main.overlay_prefs.reset()

	# timing: a notice goes after N seconds, or stays until it is tapped
	main._notice("Together story mode is on.")
	ok("notice_default_is_six_seconds", main.notice.visible and main.notice_until - Time.get_ticks_msec() > 5000 and main.notice_until - Time.get_ticks_msec() <= 6000)
	main.notice_until = Time.get_ticks_msec() - 1
	main._process(0.016)
	ok("notice_goes_after_its_time", not main.notice.visible and main.notice.text == "")
	main.overlay_prefs.set_value("notice_secs", 12)
	main._notice("again")
	ok("notice_time_is_the_players", main.notice_until - Time.get_ticks_msec() > 11000)
	# under a page over the game (guide, settings, saves, keys list) a notice does not run out: it has its time when the page goes
	main.panels_ctl._dismiss_notice()
	main.shortcuts_page = Control.new()
	main._notice("Under a page")
	main.notice_until = Time.get_ticks_msec() - 1
	main._process(0.016)
	ok("notice_waits_under_a_page", main.notice.visible and main.notice.text == "Under a page" and main.notice_until - Time.get_ticks_msec() > 11000)
	main.shortcuts_page.free()
	main.shortcuts_page = null
	main._process(0.016)
	ok("notice_still_there_when_the_page_goes", main.notice.visible)
	main.overlay_prefs.set_value("notice_secs", 0)
	main._notice("Stay here")
	main._process(0.016)
	ok("notice_that_stays_stays", main.notice.visible and main.notice_until == -1)
	var tap := InputEventMouseButton.new()
	tap.button_index = MOUSE_BUTTON_LEFT
	tap.pressed = true
	main.notice._gui_input(tap)
	ok("notice_goes_when_tapped", not main.notice.visible and main.notice.text == "")
	main._notice("Stay here")
	main._toggle_menu()
	ok("notice_that_stays_goes_when_the_menu_opens", not main.notice.visible)
	main._toggle_menu()
	main.overlay_prefs.set_value("notice_secs", 6)
	# an invitation that hides after N seconds (the menu still lists it) and comes back as a new question
	main.overlay_prefs.set_value("invite_secs", 5)
	st["invite"] = {"out": false, "who": "Player 1", "zone": "Route 103", "go": false}
	main._on_status(st)
	main._update_partner(false)
	ok("timed_invitation_shows_first", main.invite_box.visible)
	main.invite_since -= 6000
	main._update_partner(false)
	main._fill_menu()
	main._open_requests_page()
	ok("timed_invitation_hides_but_the_menu_has_it", not main.invite_box.visible and button(main.menu_box, "Go") != null and button(main.menu_box, "Later") != null)
	st["invite"] = {"out": false, "who": "Player 1", "zone": "Route 104", "go": false}
	main._on_status(st)
	main._update_partner(false)
	ok("a_new_question_shows_again", main.invite_box.visible)
	main.overlay_prefs.set_value("invite_secs", 0)
	main.invite_since -= 600000
	main._update_partner(false)
	ok("persistent_invitation_stays", main.invite_box.visible)
	var tap_box := InputEventMouseButton.new()
	tap_box.button_index = MOUSE_BUTTON_LEFT
	tap_box.pressed = true
	main.invite_box.gui_input.emit(tap_box)
	main._update_partner(false)
	ok("invitation_tapped_away_waits_for_the_menu", not main.invite_box.visible)
	# "Ask first": the partner's game stands still until the answer, so a stray tap beside the buttons does not hide the question
	st["invite"] = {"out": false, "who": "Player 1", "zone": "Route 104", "go": false, "text": "Player 1 wants to go on with the story at Route 104. Go on?"}
	main._on_status(st)
	main._update_partner(false)
	main.invite_box.gui_input.emit(tap_box)
	main._update_partner(false)
	ok("a_question_that_holds_the_partner_survives_a_tap", main.invite_box.visible)
	st.erase("invite")
	main._on_status(st)
	main._update_partner(false)
	# the indicator that hides after N seconds while the partner stays off the screen
	main.overlay_prefs.set_value("hint_secs", 5)
	main._update_partner(false)
	ok("timed_hint_shows_first", main.partner_hint.visible)
	main.hint_since -= 6000
	main._update_partner(false)
	ok("timed_hint_hides", not main.partner_hint.visible)
	st.erase("hint")
	main._on_status(st)
	main._update_partner(false)
	st["hint"] = {"who": "Player 2", "zone": "Route 103", "dir": 4}
	main._on_status(st)
	main._update_partner(false)
	ok("timed_hint_comes_back_when_it_reappears", main.partner_hint.visible)
	main.overlay_prefs.reset()
	# the preferences are saved with the cfg and read back
	main.overlay_prefs.set_value("palette", "amber")
	main.overlay_prefs.set_custom("hint", 0.3, 0.6)
	main._save_cfg()
	var saved := ConfigFile.new()
	saved.load(main.config_path)
	var again := OverlayPrefs.new()
	again.load_from(saved)
	ok("overlay_prefs_saved_by_the_portal", again.value("palette") == "amber" and again.value("pos_hint") == "custom" and again.place("hint").x == 0.3)
	main.overlay_prefs.reset()
	main._save_cfg()
	main.game.queue_free()
	main.core = null
	main.queue_free()
	await process_frame

func game_screen_per_class() -> void:
	for d in DEVICES:
		var logical := UIScale.logical_size(d[1], d[2] / 160.0)
		var made := await overlay_game(logical)
		var main = made[1]
		var safe := SafeFrame.rect(logical)
		var VP := preload("res://video_prefs.gd")
		VP.set_value("scale", "fit")
		var pic: Rect2 = main._picture_rect()
		var bad := []
		var upright := logical.y > logical.x
		var over: bool = not upright
		ok("game_overlap_rule_%s" % d[0], GameLayout.overlaps(logical, true) == over)
		if upright:
			if absf(pic.position.y - safe.position.y) > 0.5:
				bad.append("picture top %.1f, safe top %.1f" % [pic.position.y, safe.position.y])
			if pic.size.x < logical.x - 0.5:
				bad.append("picture %.1f wide of %.1f" % [pic.size.x, logical.x])
		elif d[3] == "tablet":
			if pic.size.x < logical.x * 0.93 or pic.size.x > logical.x * 0.95: # UI3a: a tablet sideways gives the picture back nearly the whole width
				bad.append("picture %.1f wide of %.1f is %.3f, not near 0.94" % [pic.size.x, logical.x, pic.size.x / logical.x])
		else:
			if pic.size.y < logical.y - 0.5:
				bad.append("picture %.1f tall of %.1f, not the whole height" % [pic.size.y, logical.y])
		var rects := {}
		for n in main.pad.controls:
			var c: Control = main.pad.controls[n]
			rects[n] = Rect2(c.global_position, c.size)
		for n in rects:
			var r: Rect2 = rects[n]
			if r.intersection(pic).get_area() > 0.5 and not over:
				bad.append("%s %s over the picture %s" % [n, r, pic])
			if not safe.grow(0.5).encloses(r):
				bad.append("%s %s outside the safe frame %s" % [n, r, safe])
			var side := minf(r.size.x, r.size.y) / (3.0 if n == "Dpad" else 1.0)
			if side < 51.5:
				bad.append("%s is %.1f units" % [n, side])
			for m in rects:
				if m > n and r.intersection(rects[m]).get_area() > 0.5:
					bad.append("%s %s over %s %s" % [n, r, m, rects[m]])
		for n in TouchPad.PILLS:
			var c: Label = main.pad.controls[n]
			var w := c.get_theme_font("font").get_string_size(c.text, HORIZONTAL_ALIGNMENT_LEFT, -1, c.get_theme_font_size("font_size")).x
			if w > c.size.x - 4.0:
				bad.append("%s is %.0f wide in a %.0f key" % [n, w, c.size.x])
		if not upright and not over:
			var band := pic.position.x - safe.position.x
			if (rects["Dpad"] as Rect2).size.x > band + 0.5:
				bad.append("D-pad %.1f wide in a band of %.1f" % [rects["Dpad"].size.x, band])
		if over: # the keys float over the picture, semi-transparent, in a strip at each side; the middle stays free
			var over_pic := 0
			var middle := Rect2(pic.position.x + 200.0, pic.position.y, pic.size.x - 400.0, pic.size.y)
			for n in rects:
				if (rects[n] as Rect2).intersection(pic).get_area() > 0.5:
					over_pic += 1
				if (rects[n] as Rect2).intersection(middle).get_area() > 0.5:
					bad.append("%s %s in the middle of the picture" % [n, rects[n]])
			if over_pic < (6 if d[3] == "tablet" else 1): # a phone's picture is nearly as wide as its screen: the strips overlap it by a little
				bad.append("only %d keys over the picture" % over_pic)
		var want_a: float = main.pad.prefs.value("opacity") / 100.0 * (TouchPad.OVERLAP_ALPHA if over else 1.0)
		if absf(main.pad._layer.modulate.a - want_a) > 0.001:
			bad.append("keys drawn at %.3f, want %.3f" % [main.pad._layer.modulate.a, want_a])
		ok("game_screen_per_class_%s" % d[0], bad.is_empty(), "\n".join(bad.slice(0, 6)))
		VP.set_value("scale", VP.default_scale())
		main.core = null
		main.queue_free()
		if made[0] != null:
			made[0].queue_free()
		await process_frame

func w0_overlaps() -> void:
	TouchPrefs.key_comp = 1.0
	# the placing rule itself: a panel in the middle that would hide a key moves clear of it; with no key in the way it stays centred
	var keys: Array[Rect2] = [Rect2(20, 600, 90, 90), Rect2(300, 600, 90, 90)]
	var free := LayoutEditor.panel_spot(Vector2(432, 960), Rect2(0, 0, 432, 960), Vector2(340, 300), [] as Array[Rect2])
	ok("editor_panel_stays_centred_without_keys", is_equal_approx(free.y, 330.0) and is_equal_approx(free.x, 46.0), str(free))
	var moved := LayoutEditor.panel_spot(Vector2(432, 960), Rect2(0, 0, 432, 960), Vector2(340, 500), keys)
	ok("editor_panel_moves_clear_of_the_keys", not Rect2(moved, Vector2(340, 500)).intersects(keys[0]) and not Rect2(moved, Vector2(340, 500)).intersects(keys[1]), str(moved))
	# the default keys upright never touch each other, at every width a phone has (the Speed pill touched R at 360 units)
	for w in [320.0, 360.0, 390.0, 412.0, 430.0, 480.0, 540.0, 600.0]:
		for sc in [1.0, 1.25]:
			var dr: Dictionary = TouchPad.default_rects(Rect2(0, 0, w, 800), Rect2(0, 16, w, 240), sc, true)
			var hits := []
			var names: Array = dr.keys()
			for i in names.size():
				for j in range(i + 1, names.size()):
					if dr[names[i]].intersects(dr[names[j]]):
						hits.append("%s x %s" % [names[i], names[j]])
			ok("default_keys_do_not_touch_upright_%d_x%s" % [w, str(sc)], hits.is_empty(), "; ".join(hits))
	# the real editor, upright (a 1080x1920 phone is 540x960 units) and sideways
	for logical in [Vector2(540, 960), Vector2(960, 540), Vector2(360, 800)]:
		var holder := Control.new()
		holder.size = logical
		holder.custom_minimum_size = logical
		holder.theme = UITheme.build() # the pixel font: the panel is as tall as the player's
		root.add_child(holder)
		var ed := LayoutEditor.new()
		ed.setup(TouchPrefs.new(), ConfigFile.new(), "user://check_ui_w0.cfg")
		holder.add_child(ed)
		for _i in 6:
			await process_frame
		var pr: Rect2 = ed.panel.get_global_rect()
		var hit := []
		for n in ed.pad.controls:
			var c: Control = ed.pad.controls[n]
			if c.visible and pr.intersects(c.get_global_rect()):
				hit.append("%s %s in %s" % [n, c.get_global_rect(), pr])
		ok("editor_panel_covers_no_key_%dx%d" % [logical.x, logical.y], hit.is_empty(), "\n".join(hit))
		holder.queue_free()
		await process_frame
	# a long notice, an invitation, the indicator and the status band at the largest overlay size on a 360-wide phone upright: nothing
	# overlaps (the status band waits last, only when nothing else gives)
	var narrow := await overlay_game(Vector2(360, 800))
	var nm = narrow[1]
	nm.status = {"in_room": true, "room": "ABC", "partner": true, "host": true, "hint": {"who": "Rival", "dir": 2, "zone": "Route 1"}, "invite": {"out": false, "text": "Rival invites you to a story chapter together"}}
	nm.overlay_prefs.set_value("show_band", true)
	nm.overlay_prefs.set_value("notice_secs", 0)
	nm.overlay_prefs.set_value("size", "xlarge")
	nm._restyle_overlays()
	nm._refresh_hud()
	nm._panel_notice("Your partner lost the connection to the host. Both games are paused until the host's Wi-Fi is back, then everything carries on from the same frame. If it takes long, restart the room from the menu and scan the new code again.")
	nm.invite_key = ""
	for _i in 3:
		nm._update_partner(false)
		await process_frame
	var nboxes: Array[Rect2] = []
	for b in [nm.hud, nm.menu_badge, nm.notice, nm.invite_box, nm.partner_hint, nm.extras_box]:
		if b.visible:
			nboxes.append(b.get_global_rect())
	var clash := []
	for i in nboxes.size():
		for j in range(i + 1, nboxes.size()):
			if nboxes[i].intersects(nboxes[j]):
				clash.append("%s x %s" % [nboxes[i], nboxes[j]])
	ok("long_notice_clear_of_the_menu_handle_360_upright", nm.pad != null and not nm.notice.get_global_rect().intersects(nm.pad.handle_rect()), "%s x %s" % [nm.notice.get_global_rect(), nm.pad.handle_rect()])
	ok("notice_boxes_do_not_overlap_xlarge_360_upright", nm.notice.visible and nm.invite_box.visible and clash.is_empty(), "%s %s" % [str(nboxes), "; ".join(clash)])
	nm.core = null
	nm.queue_free()
	if narrow[0] != null:
		narrow[0].queue_free()
	await process_frame
	# an ordinary notice on a phone upright stays in the strip under the picture, never over the Menu handle at the top (drawn or faded out)
	for logical: Vector2 in [Vector2(360, 800), Vector2(360, 640), Vector2(412, 915)]:
		var up := await overlay_game(logical)
		var um = up[1]
		um.status = {"in_room": true, "room": "ABC", "partner": true, "host": true}
		um.overlay_prefs.set_value("notice_secs", 0)
		var over := []
		for words in ["The host accepted: Infinite Repel (On)", "Could not reach your partner. Try again later."]:
			for invited in [false, true]:
				um.status.invite = {"out": false, "text": "Rival invites you to a story chapter together"} if invited else null
				um.invite_key = ""
				um._panel_notice(words)
				for _i in 3:
					um._update_partner(false)
					await process_frame
				var at: Rect2 = um.notice.get_global_rect()
				if not um.notice.visible or at.intersects(um.pad.handle_rect()) or um.notice.label.get_visible_line_count() < um.notice.label.get_line_count():
					over.append("%s %s x %s" % [invited, at, um.pad.handle_rect()])
		ok("notice_clear_of_the_menu_handle_%dx%d" % [logical.x, logical.y], over.is_empty(), "; ".join(over))
		um.core = null
		um.queue_free()
		if up[0] != null:
			up[0].queue_free()
		await process_frame
	# the performance reading, sideways: the keys float over the picture's corners
	var made := await overlay_game(Vector2(960, 540))
	var main = made[1]
	main.show_perf = true
	main.perf_label.visible = true
	main.perf_label.text = "Rendimiento: midiendo..."
	main._place_perf()
	await settle_layout()
	var pf: Rect2 = main.perf_label.get_global_rect()
	var under := []
	for n in main.pad.controls:
		var c: Control = main.pad.controls[n]
		if c.visible and pf.intersects(c.get_global_rect()):
			under.append("%s %s" % [n, c.get_global_rect()])
	ok("perf_reading_covers_no_key_sideways", under.is_empty(), "%s over %s" % [pf, "; ".join(under)])
	main.core = null
	main.queue_free()
	if made[0] != null:
		made[0].queue_free()
	await process_frame

func game_overlays_in_a_cutout() -> void:
	SafeFrame.probe = [60, 40, 80, 50]
	for logical in [Vector2(960, 432), Vector2(432, 960)]:
		var made := await overlay_game(logical)
		var main = made[1]
		var st := {"in_room": true, "host": false, "partner": true, "room": "ABCD", "settings": {},
			"invite": {"out": false, "who": "Player 1", "zone": "Littleroot Town", "go": false}, "hint": {"who": "Player 1", "zone": "Littleroot Town", "dir": 3}}
		main._on_status(st)
		main._notice("Your Wi-Fi came back with a new name: your partner must scan the new code.")
		main.show_perf = true
		main.perf_label.visible = true
		main.perf_label.text = "60 fps  16.6 ms"
		main._place_perf()
		main.menu_badge.text = "2"
		main.menu_badge.show()
		main._place_badge()
		main.pad._handle.show()
		main._update_partner(false)
		await settle_layout()
		main._update_partner(false)
		await process_frame
		var safe := SafeFrame.rect(logical)
		ok("cutout_probe_sets_the_frame_%s" % logical.x, safe == Rect2(60, 40, logical.x - 140, logical.y - 90), str(safe))
		var bad := []
		var items := {"notice": main.notice, "invite": main.invite_box, "hint": main.partner_hint, "perf": main.perf_label, "badge": main.menu_badge, "handle": main.pad._handle}
		for k in main.pad.controls:
			items["key " + k] = main.pad.controls[k]
		for k in items:
			var c: Control = items[k]
			if c.visible and not safe.grow(0.5).encloses(c.get_global_rect()):
				bad.append("%s %s outside %s" % [k, c.get_global_rect(), safe])
		var hr: Rect2 = main.hud.get_global_rect()
		if hr.position.x < safe.position.x - 0.5 or hr.end.x > safe.end.x + 0.5 or hr.position.y < safe.position.y - 0.5 or hr.position.y > safe.end.y:
			bad.append("status band %s outside %s" % [hr, safe])
		var pic: Rect2 = main._picture_rect()
		if not Rect2(safe.position.x, safe.position.y - SafeFrame.GUTTER, safe.size.x, safe.size.y + 2.0 * SafeFrame.GUTTER).grow(0.5).encloses(pic) and logical.x > logical.y:
			bad.append("picture %s outside %s" % [pic, safe])
		ok("overlays_inside_the_cutout_%s" % ("sideways" if logical.x > logical.y else "upright"), bad.is_empty(), "\n".join(bad.slice(0, 6)))
		main._open_overlay_editor()
		await settle_layout()
		await settle_layout()
		var ed = main.overlay_editor
		var out_ed := []
		for kind in ed.boxes:
			var r: Rect2 = ed.boxes[kind].get_global_rect()
			if not safe.grow(0.5).encloses(r):
				out_ed.append("%s %s outside %s" % [kind, r, safe])
		ok("overlay_editor_inside_the_cutout_%s" % ("sideways" if logical.x > logical.y else "upright"), out_ed.is_empty(), "\n".join(out_ed))
		main.core = null
		main.queue_free()
		if made[0] != null:
			made[0].queue_free()
		await process_frame
	SafeFrame.probe = []

# Stands in for the Android plugin's text share (the real one cannot run here)
class FakeTextShare:
	extends RefCounted
	var calls: Array = []
	var answer := ""

	func share_text(text: String) -> String:
		calls.append(text)
		return answer


# "Share invite" next to each copy of an invitation: the room page's link and a virtual-network host's address and code
func share_invite() -> void:
	var made := await overlay_game(Vector2(360, 800))
	var main = made[1]
	var InviteLink := load("res://invite_link.gd")
	var sha := "0123456789abcdef0123456789abcdef01234567"
	var room_page := func() -> void:
		main.status = {"partner": true, "in_room": true, "host": true, "room": "AB23CD"}
		main.online_rooms = true
		main.playing_local = false
		main.selected_rom = sha
		main.menu_page = "room"
		main._fill_menu()
	room_page.call()
	ok("share_absent_without_the_plugin", button(main.menu_box, "Copy invite link") != null and button(main.menu_box, "Share invite") == null, menu_text(main))
	UI.share_stand_in = RefCounted.new() # a plugin from before share_text
	room_page.call()
	ok("share_absent_with_a_plugin_that_cannot", button(main.menu_box, "Share invite") == null)
	var fake := FakeTextShare.new()
	UI.share_stand_in = fake
	room_page.call()
	var copy := button(main.menu_box, "Copy invite link")
	var share := button(main.menu_box, "Share invite")
	ok("share_sits_after_the_copy_button", copy != null and share != null and share.get_index() == copy.get_index() + 1, menu_text(main))
	if share != null and copy != null:
		ok("share_is_touch_sized_and_focusable", share.custom_minimum_size.y == copy.custom_minimum_size.y and share.focus_mode == copy.focus_mode)
		UI.copied = ""
		copy.pressed.emit()
		var link := UI.copied
		UI.copied = ""
		share.pressed.emit()
		ok("share_hands_over_what_copy_copies", link.contains("AB23CD") and fake.calls == [link], str(fake.calls))
		ok("share_that_opens_copies_nothing", UI.copied == "" and share.text == "Share invite", share.text)
		fake.answer = "no_activity"
		share.pressed.emit()
		ok("share_that_fails_copies_and_says_so", UI.copied == link and share.text == "Copied", share.text)
		fake.answer = ""
		fake.calls.clear()
		UI.copied = ""
		UiPrefs.set_value("hide_codes", true)
		share.pressed.emit()
		UiPrefs.set_value("hide_codes", false)
		ok("share_with_codes_hidden_copies_and_opens_no_sheet", UI.copied == link and fake.calls.is_empty(), str(fake.calls))
	var s := LocalGame.new()
	s.net_file = "user://check_share_net.cfg"
	s.host_only = true
	s.reserve_room = func() -> String: return "AB23"
	s.setup(func(): return "", func(_i): pass, "", null)
	s._host.ifaces = func() -> Array: return [{"name": "wlan0", "addresses": ["192.168.0.27"]}, {"name": "tailscale0", "addresses": ["100.90.1.2"]}]
	root.add_child(s)
	await process_frame
	await process_frame
	s.find_child("host_networks", true, false).get_child(1).pressed.emit()
	await process_frame
	await process_frame
	var host_copy: Button = s.find_child("host_copy", true, false)
	var host_share: Button = s.find_child("host_share", true, false)
	ok("host_page_offers_both", host_copy != null and host_share != null and host_share.get_index() == host_copy.get_index() + 1)
	if host_share != null and host_copy != null:
		fake.calls.clear()
		fake.answer = ""
		host_copy.pressed.emit()
		host_share.pressed.emit()
		ok("host_share_hands_over_what_copy_copies", UI.copied.contains("AB23") and fake.calls == [UI.copied], str(fake.calls))
	UI.share_stand_in = null
	s.queue_free()
	DirAccess.remove_absolute("user://check_share_net.cfg")
	main.local_info = {}
	await process_frame


func game_menu_sections() -> void:
	var made := await overlay_game(Vector2(432, 960))
	var main = made[1]
	var shared := {"capture": "free", "exp": "original", "legendaries": "each", "free_mode": false}
	main._on_status(status_line(false, {"guest": true, "shared": shared, "reqs": [], "mine": []}))
	main._fill_menu()
	var order := menu_order(main)
	ok("menu_without_requests_has_no_card", not order.has("card") and order[0] == "Resume", str(order))
	ok("menu_resume_has_no_keyboard_key_on_a_handheld", button(main.menu_box, "Resume") != null and button(main.menu_box, "Resume (Esc)") == null)
	main._on_status(status_line(true, {"guest": false, "shared": shared, "reqs": [{"id": 3, "k": "capture", "v": "one"}], "mine": []}))
	main._fill_menu()
	order = menu_order(main)
	ok("menu_order_is_resume_requests_row_tiles_exit", order[0] == "Resume" and order[1] == "" and order[2] == "card" and order[3] == "Room" and order.back() == "Quit to menu"
		and order.find("Settings") > 3 and order.find("Settings") < order.size() - 1, str(order))
	ok("menu_has_one_red_ghost_and_no_red_fill", find_all(main.menu_box, "Button", []).filter(func(b): return b.theme_type_variation == "DangerGhostButton").size() == 1
		and find_all(main.menu_box, "Button", []).filter(func(b): return b.theme_type_variation == "DangerButton").is_empty())
	ok("menu_room_tile_has_no_dots_it_opens_a_page", button(main.menu_box, "Room") != null and button(main.menu_box, "Room...") == null, str(order))
	ok("menu_first_page_has_no_room_details", button(main.menu_box, "Leave room") == null and button(main.menu_box, "Copy code") == null)
	button(main.menu_box, "Room").pressed.emit()
	ok("room_sheet_holds_the_room", main.menu_page == "room" and button(main.menu_box, "Leave room") != null and button(main.menu_box, "Copy code") != null
		and button(main.menu_box, "Quit to menu") == null and button(main.menu_box, "Back") != null, menu_text(main))
	ok("room_sheet_has_no_red_button", find_all(main.menu_box, "Button", []).filter(func(b): return b.theme_type_variation == "DangerButton").is_empty())
	main._toggle_menu() # Esc on the sheet: back to the menu, which stays open
	ok("back_from_the_room_sheet_returns_to_the_menu", main.menu_page == "menu" and main.menu.visible and button(main.menu_box, "Quit to menu") != null)
	ok("menu_has_no_go_to_partner_while_the_leash_is_short", button(main.menu_box, "Go to my partner") == null, menu_text(main))
	var far := status_line(true, {"guest": false, "shared": shared, "reqs": [], "mine": []})
	far["leash"] = {"n": 3, "far": true}
	main._on_status(far)
	main._fill_menu()
	ok("menu_offers_go_to_partner_while_the_leash_is_stretched", button(main.menu_box, "Go to my partner") != null, menu_text(main))
	main.saves_view = {"req": {"id": 1, "label": "slot:2"}}
	main.status["host"] = true
	main.menu_page = "requests"
	main._fill_menu()
	ok("save_request_says_what_accepting_undoes", menu_text(main).contains("What you did after it is undone."), menu_text(main))
	main.saves_view = {}
	main.extras_prefs.values["signals"] = true
	main.status = {"partner": true, "in_room": true, "host": true, "room": "AB12"}
	main.local_info = {"server": "192.168.1.2:7777", "ssid": "pair", "password": "secret12"}
	main.menu_page = "room"
	main._fill_menu()
	ok("wifi_qr_says_what_it_is", menu_text(main).contains("only joins the Wi-Fi"), menu_text(main))
	ok("signals_say_when_the_partner_sees_them", menu_text(main).contains("only with Quick signals on"), menu_text(main))
	var copy := button(main.menu_box, "Copy code")
	copy.pressed.emit()
	ok("copy_code_says_copied", copy.text == "Copied", copy.text)
	main.local_info = {}
	main.playing_local = true
	main.connect_started = 0
	main.status = {}
	ok("out_of_a_local_room_says_the_way_back", main.flow_ctl._status_text().contains("choose Continue"), main.flow_ctl._status_text())
	while Time.get_ticks_msec() < main.CONNECT_PATIENCE_MS + 10: # counted since the start: earlier it would come out as "never"
		await process_frame
	main.connect_started = Time.get_ticks_msec() - main.CONNECT_PATIENCE_MS - 1
	ok("a_local_room_not_entered_says_what_next", main.flow_ctl._status_text().contains("join again"), main.flow_ctl._status_text())
	main.connect_started = 0
	main.flow_ctl._ask_quit()
	await process_frame
	var asked := ChoiceDialog.current()
	ok("quit_alone_asks_naming_what_is_lost", asked != null and dlg_text(asked).contains("not saved in the game") and main.core != null, str(open_dialogs().map(func(d): return d.name)))
	ChoiceDialog.back()
	await process_frame
	ok("quit_alone_back_stays", ChoiceDialog.pending().is_empty() and main.core != null)
	clear_dialogs()
	main.core = null
	main.queue_free()
	if made[0] != null:
		made[0].queue_free()
	await process_frame

# The menu's pieces top to bottom: each button by its text, a card as "card"
func menu_order(main: Node) -> Array:
	var out := []
	var walk := func(n: Node, me: Callable) -> void:
		if n is Button:
			out.append(n.text)
		elif n is PanelContainer and n != main.menu_box:
			out.append("card")
			return
		for c in n.get_children():
			me.call(c, me)
	walk.call(main.menu_box, walk)
	return out

# Every position, on a phone and a tablet held both ways: the three boxes of one place together stay inside the screen and off the touch keys
func overlay_positions_on_devices() -> void:
	for d in DEVICES:
		var logical := UIScale.logical_size(d[1], d[2] / 160.0)
		var made := await overlay_game(logical)
		var main = made[1]
		var st := {"in_room": true, "host": false, "partner": true, "room": "ABCD", "settings": {},
			"invite": {"out": false, "who": "Player 1", "zone": "Littleroot Town", "go": false}, "hint": {"who": "Player 1", "zone": "Littleroot Town", "dir": 3}}
		main._on_status(st)
		main._notice("Your Wi-Fi came back with a new name: your partner must scan the new code.")
		var view := Rect2(Vector2.ZERO, logical)
		var bad := []
		for slot in ["corner", "top", "center", "bottom", "custom"]:
			for size in ["normal", "xlarge"]:
				main.overlay_prefs.set_value("size", size)
				main._restyle_overlays()
				for kind in OverlayPrefs.KINDS:
					main.overlay_prefs.set_value("pos_" + kind, slot)
					if slot == "custom":
						main.overlay_prefs.set_custom(kind, 1.0, 1.0)
				main._update_partner(false)
				await settle_layout()
				main._update_partner(false)
				await process_frame
				main._update_partner(false)
				for node in [main.notice, main.invite_box, main.partner_hint]:
					var r: Rect2 = node.get_global_rect()
					if not node.visible:
						if node == main.partner_hint and main.notice.visible and size == "xlarge": # NIGHT-avisos: the indicator waits while a notice is up when the largest text leaves no room
							continue
						bad.append("%s %s %s: %s hidden" % [d[0], slot, size, node.name])
					elif not view.grow(0.5).encloses(r):
						bad.append("%s %s %s: %s outside %s" % [d[0], slot, size, r, logical])
					elif slot != "custom" and size == "normal":
						for k in main.pad.controls.values():
							if r.intersects(k.get_global_rect()):
								bad.append("%s %s: %s over a key %s" % [d[0], slot, r, k.get_global_rect()])
		ok("overlay_positions_inside_the_screen_%s" % d[0], bad.is_empty(), "\n".join(bad.slice(0, 6)))
		main.overlay_prefs.reset()
		main.game.queue_free()
		main.core = null
		main.queue_free()
		if made[0] != null:
			made[0].queue_free()
		await process_frame


# ---- The streamer panel (stream_panel.gd ----------------------------------------------

# A game on a device of `px` pixels at `dpi`, with the panel turned on (OBS server off) and both snapshots in
func ms1_game(px: Vector2, dpi: float) -> Array:
	var logical := UIScale.logical_size(px, dpi / 160.0)
	var made := await overlay_game(logical)
	var main = made[1]
	main.stream_prefs.set_value("on", true)
	main.obs_ctl.set_panel(true)
	main._on_status(ms1_status())
	for i in 3:
		main._update_partner(false)
		await process_frame
	return [made[0], main, logical]

func ms1_drop(made: Array) -> void:
	var main = made[1]
	main.obs_ctl.set_panel(false)
	main.game.queue_free()
	main.core = null
	main.queue_free()
	if made[0] != null:
		made[0].queue_free()
	await process_frame

func stream_panel_checks() -> void:
	# off by default: the prefs, a cfg without the section, the OBS control, and the game draws nothing
	var sp := StreamPrefs.new()
	var empty := StreamPrefs.new()
	empty.load_from(ConfigFile.new())
	var made := await overlay_game(Vector2.ZERO)
	var main = made[1]
	# the fixture's status has a partner, so every game below remembers a friend and saves the cfg: the lobby checks that come
	# later count the friends, so the cfg file is put back as it was at the end
	var cfg_path: String = main.config_path
	var cfg_had := FileAccess.file_exists(cfg_path)
	var cfg_before := FileAccess.get_file_as_bytes(cfg_path)
	main._on_status(ms1_status())
	main._update_partner(false)
	ok("stream_panel_off_by_default", sp.value("on") == false and empty.value("on") == false and main.stream_prefs.value("on") == false
		and not main.obs_ctl.panel and not main.obs_ctl.wants_data() and not main.stream_panel.visible and not main._extras_call().contains("ob=true"), main._extras_call())
	# on, with the OBS server stopped: the game is asked for the snapshot (and no route guide), the server stays off
	var asked := []
	main.obs_ctl.data_wanted.connect(func(on: bool): asked.append(on))
	main.stream_prefs.set_value("on", true)
	main.obs_ctl.set_panel(true)
	ok("stream_panel_wants_data_with_the_server_off", main.obs_ctl.wants_data() and not main.obs_ctl.server.running() and not main.obs_ctl.is_on() and asked == [true], str(asked))
	ok("stream_panel_call_matches_the_data_scenario", ExtrasPrefs.new().lua_call(main.obs_ctl.wants_data(), main.obs_ctl.is_on(), true) == MS1_CALL
		and main._extras_call().contains("ob=true") and not main._extras_call().contains("rg="), main._extras_call())
	main._on_status(ms1_status())
	main._update_partner(false)
	ok("stream_panel_shows_with_the_feed", main.stream_panel.visible and main.stream_shown and main.stream_panel.textures.size() == 3)
	main._update_partner(true)
	ok("stream_panel_hides_under_a_panel", not main.stream_panel.visible)
	# the drawn rows: both sides, a fainted Pokémon dimmed, the counters
	var rows: Array = StreamPanel.rows(main.obs_ctl.feed(), main.stream_prefs)
	ok("stream_panel_rows", rows.size() == 2 and rows[0].who == "me" and rows[0].slots.size() == 3 and rows[0].slots[1].fainted and not rows[0].slots[0].fainted
		and rows[0].badges == 3 and rows[0].deaths == 1 and rows[0].lives == 2 and rows[0].lives_max == 3 and rows[1].slots.size() == 2 and not rows[1].has("lives"), str(rows))
	main.stream_prefs.set_value("side", "partner")
	rows = StreamPanel.rows(main.obs_ctl.feed(), main.stream_prefs)
	ok("stream_panel_one_side", rows.size() == 1 and rows[0].who == "partner")
	main.stream_prefs.set_value("side", "both")
	# privacy: the feed's filter holds (no room code, "You" and "Partner" instead of the names) unless the OBS page turned them on
	var op = main.obs_ctl.prefs
	op.name_me = "Ashley"
	op.name_partner = "Misty"
	var shown := " ".join(StreamPanel.texts(StreamPanel.rows(main.obs_ctl.feed(), main.stream_prefs), main.stream_prefs))
	var hidden := not shown.contains("ABCD") and not shown.contains("Ashley") and not shown.contains("Misty") and shown.contains(Lang.t("You")) and shown.contains(Lang.t("Partner"))
	op.set_value("show_names", true)
	var named := " ".join(StreamPanel.texts(StreamPanel.rows(main.obs_ctl.feed(), main.stream_prefs), main.stream_prefs))
	op.set_value("show_names", false)
	main.stream_prefs.set_value("plate", "MyChannel")
	var plate := " ".join(StreamPanel.texts(StreamPanel.rows(main.obs_ctl.feed(), main.stream_prefs), main.stream_prefs))
	main.stream_prefs.set_value("plate", "")
	ok("stream_panel_privacy_filter", hidden and named.contains("Ashley") and named.contains("Misty") and not named.contains("ABCD") and plate.contains("MyChannel"), "%s | %s | %s" % [shown, named, plate])
	op.name_me = ""
	op.name_partner = ""
	main.stream_prefs.set_value("title", "  Soul   Link\tNuzlocke  " + "x".repeat(40))
	ok("stream_panel_text_cap", main.stream_prefs.value("title").length() == ObsPrefs.TEXT_MAX and main.stream_prefs.value("title").begins_with("Soul Link Nuzlocke x"), main.stream_prefs.value("title"))
	main.stream_prefs.reset()
	await ms1_drop(made)
	# on Android: no OBS server at all, the panel still asks for the data
	var ObsControlC := preload("res://obs_control.gd")
	var kept_ctl: Node = ObsControlC.instance
	ObsControlC.force_android = true
	var droid := ObsControlC.new()
	droid.setup(ConfigFile.new(), "")
	droid.set_panel(true)
	ok("stream_panel_wants_data_on_android", droid.wants_data() and not droid.server.running() and not ObsControlC.available())
	droid.free()
	ObsControlC.force_android = false
	ObsControlC.instance = kept_ctl
	# upright 1080x1920 (the shots' phone): the panel lies between the picture's bottom and the keys' top; the picture does not move
	made = await ms1_game(Vector2(1080, 1920), 480.0)
	main = made[1]
	var pic: Rect2 = main._picture_rect()
	main.obs_ctl.set_panel(false)
	main.stream_prefs.set_value("on", false)
	main._update_partner(false)
	await process_frame
	var pic_off: Rect2 = main._picture_rect()
	main.stream_prefs.set_value("on", true)
	main.obs_ctl.set_panel(true)
	main._refresh_stream()
	main._update_partner(false)
	await process_frame
	var r: Rect2 = main.stream_panel.get_global_rect()
	var keys_top: float = main.pad.keys_top()
	ok("stream_panel_upright_between_picture_and_keys", main.stream_panel.visible and r.position.y >= pic.end.y and r.end.y <= keys_top + 0.5 and pic == pic_off
		and main._picture_rect() == pic and r.size.x <= made[2].x, "panel %s pic %s keys_top %s view %s form %s" % [r, pic, keys_top, made[2], main.stream_panel.form])
	ok("stream_panel_upright_is_full", main.stream_panel.form == "full", main.stream_panel.form)
	# a long side name ("Compañero", the Spanish "Partner") steps its font down before it is cut
	var body = main.stream_panel.body
	var nfont: Font = body.get_font()
	var room_w: float = StreamPanel.LABEL_W * body.k() - 4.0 * body.k()
	var npx: int = body.name_px(nfont, "Compañero de ruta", room_w)
	ok("stream_panel_long_name_steps_down", npx < body.fs() and npx >= body.small_fs() and body.name_px(nfont, "Ash", room_w) == body.fs()
		and (nfont.get_string_size("Compañero de ruta", HORIZONTAL_ALIGNMENT_LEFT, -1, npx).x <= room_w + 0.5 or npx == body.small_fs()),
		"px %d fs %d small %d room %.1f" % [npx, body.fs(), body.small_fs(), room_w])
	await stream_panel_look_checks(main)
	# under the extras box and a notice: they keep their place, the panel stays under the extras box
	main.extras_prefs.set_value("party_hp", true)
	var st := ms1_status()
	st["x"]["peer"] = {"hp": [12, 22, 20, 20]}
	main._on_status(st)
	main._notice("Your partner connected.")
	main.stream_prefs.set_value("title", "Soul Link Nuzlocke") # the texts make the panel too tall for what the boxes leave of the strip
	main.stream_prefs.set_value("cta", "Subscribe!")
	main._refresh_stream()
	main._update_boxes(false)
	var ex_alone: Rect2 = main.extras_box.get_global_rect()
	var no_alone: Rect2 = main.notice.get_global_rect()
	main._update_partner(false)
	await process_frame
	main._update_partner(false)
	r = main.stream_panel.get_global_rect()
	ok("stream_panel_under_the_boxes", main.extras_box.visible and main.extras_box.get_global_rect() == ex_alone and main.notice.get_global_rect() == no_alone
		and main.stream_panel.get_index() < main.notice.get_index() and main.stream_panel.get_index() < main.extras_box.get_index()
		and (not r.intersects(main.extras_box.get_global_rect()) or main.stream_panel.form == "compact") and r.end.y <= keys_top + 0.5,
		"panel %s extras %s notice %s" % [r, main.extras_box.get_global_rect(), main.notice.get_global_rect()])
	# no room left under the boxes: the panel takes the picture's corner (the extras box's own fallback), never the extras box's place
	ok("stream_panel_clear_of_the_boxes", not r.intersects(main.extras_box.get_global_rect())
		and ((r.position.y >= main.extras_box.get_global_rect().end.y and r.end.y <= keys_top + 0.5) or pic.grow(0.5).encloses(r)),
		"panel %s extras %s pic %s form %s" % [r, main.extras_box.get_global_rect(), pic, main.stream_panel.form])
	main.stream_prefs.set_value("title", "")
	main.stream_prefs.set_value("cta", "")
	main._refresh_stream()
	main.extras_prefs.set_value("party_hp", false)
	main._dismiss_notice()
	main._on_status(ms1_status())
	# a controller hides the touch keys: the panel grows into their room, the picture still does not move
	main.gamepad.in_use = true
	main.gamepad.values.hide_touch = true
	main.pad.visible = not main.gamepad.hides_touch()
	main._update_partner(false)
	await process_frame
	var safe: Rect2 = SafeFrame.rect(made[2])
	r = main.stream_panel.get_global_rect()
	ok("stream_panel_grows_into_the_keys_room", not main.pad.visible and main.stream_panel.visible and r.end.y > keys_top and r.end.y <= safe.end.y + 0.5
		and r.position.y >= pic.end.y and main._picture_rect() == pic, "panel %s keys_top %s safe %s" % [r, keys_top, safe])
	main.gamepad.in_use = false
	main.pad.visible = true
	await ms1_drop(made)
	# sideways 1920x1080: a compact card inside the picture's top-right corner, clear of the keys
	made = await ms1_game(Vector2(1920, 1080), 480.0)
	main = made[1]
	pic = main._picture_rect()
	r = main.stream_panel.get_global_rect()
	var over_key := false
	for k: Control in main.pad.controls.values():
		over_key = over_key or (k.visible and r.intersects(k.get_global_rect()))
	ok("stream_panel_sideways_in_the_picture_corner", main.stream_panel.visible and main.stream_panel.form == "compact" and pic.grow(0.5).encloses(r)
		and r.get_center().x > pic.get_center().x and r.get_center().y < pic.get_center().y and main._picture_rect() == pic,
		"panel %s pic %s over_key %s" % [r, pic, over_key])
	ok("stream_panel_sideways_clear_of_the_keys", not over_key, "panel %s" % r)
	await ms1_drop(made)
	# sideways with more room (UI Small on that phone: 960x540), the extras box under a notice and the texts on: pushed clear of the keys,
	# the panel never lands back on the extras box
	made = await ms1_game(Vector2(1920, 1080), 320.0)
	main = made[1]
	pic = main._picture_rect()
	main.extras_prefs.set_value("party_hp", true)
	var st2 := ms1_status()
	st2["x"]["peer"] = {"hp": [12, 22, 20, 20, 7, 30]}
	main._on_status(st2)
	main._notice("Your Wi-Fi is back. Your partner reconnects by itself.")
	main.stream_prefs.set_value("title", "Soul Link Nuzlocke")
	main.stream_prefs.set_value("cta", "Subscribe!")
	main._refresh_stream()
	for i in 3:
		main._update_partner(false)
		await process_frame
	r = main.stream_panel.get_global_rect()
	over_key = false
	for k: Control in main.pad.controls.values():
		over_key = over_key or (k.visible and r.intersects(k.get_global_rect()))
	ok("stream_panel_sideways_clear_of_the_extras_box", main.extras_box.visible and not r.intersects(main.extras_box.get_global_rect()) and not over_key
		and pic.grow(0.5).encloses(r), "panel %s extras %s pic %s over_key %s" % [r, main.extras_box.get_global_rect(), pic, over_key])
	main.stream_prefs.set_value("title", "")
	main.stream_prefs.set_value("cta", "")
	main.extras_prefs.set_value("party_hp", false)
	main._dismiss_notice()
	await ms1_drop(made)
	# the Overlays page: the switch, the two choices and the three texts (capped), saved in [stream] and read back by the game
	made = await overlay_game(Vector2(1280, 800))
	main = made[1]
	var was_on: bool = main.stream_prefs.value("on")
	main._open_game_settings()
	await process_frame
	var page: Node = main.game_settings.tabs.get_child(6)
	var heads: Array = find_all(page, "Label", []).map(func(l): return l.text)
	var switch: CheckBox = null
	for cb: CheckBox in find_all(page, "CheckBox", []):
		if cb.text == "Team panel over the game":
			switch = cb
	var title: LineEdit = page.find_child("stream_title", true, false)
	ok("stream_panel_rows_on_the_overlays_page", heads.has("Streamer panel") and switch != null and not switch.button_pressed and title != null
		and page.find_child("stream_plate", true, false) != null and page.find_child("stream_cta", true, false) != null and title.max_length == ObsPrefs.TEXT_MAX
		and not was_on, "%s %s %s %s" % [heads.has("Streamer panel"), switch, title, was_on])
	if switch != null and title != null:
		switch.toggled.emit(true)
		title.text = "Soul Link"
		title.text_submitted.emit(title.text)
		var saved := ConfigFile.new()
		saved.load(main.config_path)
		ok("stream_panel_switch_saves_and_applies", saved.get_value("stream", "on", false) == true and saved.get_value("stream", "title", "") == "Soul Link"
			and main.stream_prefs.value("on") and main.obs_ctl.wants_data() and not main.obs_ctl.server.running(), str(saved.get_value("stream", "title", "")))
		ok("stream_section_is_not_a_profile_section", not preload("res://profiles.gd").PREF_SECTIONS.has("stream"))
		switch.toggled.emit(false)
		ok("stream_panel_switch_off_stops_the_data", not main.obs_ctl.wants_data() and not main._extras_call().contains("ob=true"))
	main._close_game_settings()
	main.stream_prefs.reset()
	await ms1_drop([made[0], main])
	if cfg_had: # the next checks start with the panel off and the friends they set up
		var f := FileAccess.open(cfg_path, FileAccess.WRITE)
		f.store_buffer(cfg_before)
		f.close()
	else:
		DirAccess.remove_absolute(cfg_path)
	var after := ConfigFile.new()
	after.load(cfg_path)
	ok("stream_checks_leave_the_cfg_as_found", FileAccess.get_file_as_bytes(cfg_path) == cfg_before and not after.has_section("stream"))

# Phase the panel follows the OBS page's skin, palette and look: the colour table of obs_prefs.gd (pinned equal to obs.js by
# obs.test.mjs), the pixel look in the portal's pixel font, a switch redraws the panel at once and the panel keeps its place
func stream_panel_look_checks(main: Node) -> void:
	var sp = main.stream_panel
	var body = sp.body
	var op = main.obs_ctl.prefs
	var box := func() -> Color: return (sp.get_theme_stylebox("panel") as StyleBoxFlat).bg_color
	var same := func(a: Color, hex: String) -> bool: return a.is_equal_approx(Color(hex))
	var d: Dictionary = ObsPrefs.PALETTE_COLOURS["textbox"]["smooth"]
	ok("stream_look_default_is_the_page_default", op.value("skin") == "default" and not sp.pixel and box.call() == Color(d.panel) and sp.tint == Color(d.text)
		and body.hp == [Color(d.hp_ok), Color(d.hp_mid), Color(d.hp_low)] and sp.last_rows.size() == 2 and same.call(body.rows[0].color, d.team1) and same.call(body.rows[1].color, d.team2),
		"%s %s" % [box.call(), body.rows[0].color])
	var team_old: Color = body.rows[0].color
	var paints := {}
	var bad := []
	for pal in ObsPrefs.PALETTE_COLOURS:
		for look in ["smooth", "pixel"]:
			main.obs_ctl.set_value("palette", pal)
			main.obs_ctl.set_value("look", look)
			var want: Dictionary = ObsPrefs.PALETTE_COLOURS[pal][look]
			var got: Array = [box.call(), sp.tint, body.hp[0], body.hp[1], body.hp[2], body.ground]
			var exp: Array = [Color(want.panel), Color(want.text), Color(want.hp_ok), Color(want.hp_mid), Color(want.hp_low), Color(want.panel)]
			if got != exp or sp.pixel != (look == "pixel"):
				bad.append("%s %s: %s" % [pal, look, got])
			paints[pal + look] = box.call()
	ok("stream_look_every_palette_and_look_paints_its_table", bad.is_empty() and paints.values().size() == 12 and paints["emerald" + "smooth"] != paints["textbox" + "smooth"], str(bad))
	main.obs_ctl.set_value("look", "smooth")
	main.obs_ctl.set_value("palette", "emerald")
	ok("stream_look_a_palette_switch_recolours_the_teams", not same.call(body.rows[0].color, "#3d8bfd") and same.call(body.rows[0].color, "#2fd37a")
		and same.call(body.rows[1].color, "#f2b33d") and body.rows[0].color != team_old, str(body.rows[0].color))
	# the skins: a skin with its own CSS shows its own colours whatever the palette; the others show their palette's
	var skin_bad := []
	for sk in ObsPrefs.SKIN_ORDER:
		main.obs_ctl.set_skin(sk)
		var c: Dictionary = ObsPrefs.panel_colours(sk, op.value("palette"), op.value("look") == "pixel" or op.value("style") == "pixel")
		if box.call() != Color(c.panel) or sp.tint != Color(c.text) or body.hp[0] != Color(c.hp_ok):
			skin_bad.append(sk)
		if ObsPrefs.SKIN_OWN_CSS.has(sk) and box.call() != Color(ObsPrefs.skin_colours(sk).panel):
			skin_bad.append(sk + " own")
	ok("stream_look_every_skin_paints_its_colours", skin_bad.is_empty(), str(skin_bad))
	main.obs_ctl.set_skin("neon")
	ok("stream_look_neon_is_its_own_table", box.call() == Color("#0b0f1a") and same.call(body.rows[0].color, "#00e5ff") and same.call(body.rows[1].color, "#ff2bd6")
		and body.hp_color(0.9) == Color("#39ff88") and body.hp_color(0.4) == Color("#ffe14a") and body.hp_color(0.1) == Color("#ff4d6d"))
	# the pixel look: the portal's pixel font and a stepped box; the smooth look: the clean sans
	main.obs_ctl.set_skin("retro")
	var pixel_font: Font = UITheme.pixel_font()
	ok("stream_look_retro_is_light_pixel", sp.pixel and body.font == pixel_font and body.get_font() == pixel_font and box.call() == Color("#f7f7f2") and sp.cta_label.get_theme_font("font") == pixel_font
		and (sp.get_theme_stylebox("panel") as StyleBoxFlat).corner_detail == 1 and sp.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST)
	main.obs_ctl.set_skin("default")
	ok("stream_look_smooth_is_the_sans", not sp.pixel and body.font == ThemeDB.fallback_font and body.font != pixel_font and sp.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR)
	# a streamer's own skin cannot be read by the panel: it follows the palette
	main.obs_ctl.set_skin("my-own")
	ok("stream_look_own_skin_follows_the_palette", box.call() == Color(ObsPrefs.PALETTE_COLOURS[op.value("palette")]["smooth"].panel))
	# a name stays readable: the team colour is used only where it reads on the panel, else the text colour
	main.obs_ctl.set_skin("default")
	main.obs_ctl.set_value("palette", "amber")
	main.obs_ctl.set_value("look", "pixel")
	ok("stream_look_names_stay_readable", StreamPanel._contrast(sp.colours.panel, body.rows[0].color) >= StreamPanel.NAME_CONTRAST
		and StreamPanel._contrast(sp.colours.panel, body.rows[1].color) >= StreamPanel.NAME_CONTRAST, "%s %s" % [body.rows[0].color, body.rows[1].color])
	# the panel keeps its place and its size limits whatever the look
	var pic: Rect2 = main._picture_rect()
	var keys_top: float = main.pad.keys_top()
	var place_bad := []
	for sk in ObsPrefs.SKIN_ORDER:
		for pal in ["textbox", "amber"]:
			main.obs_ctl.set_skin(sk)
			main.obs_ctl.set_value("palette", pal)
			main._update_partner(false)
			await process_frame
			var r: Rect2 = sp.get_global_rect()
			if not sp.visible or r.position.y < pic.end.y or r.end.y > keys_top + 0.5 or main._picture_rect() != pic:
				place_bad.append("%s %s %s" % [sk, pal, r])
	ok("stream_look_keeps_the_place_under_every_skin", place_bad.is_empty(), str(place_bad))
	main.obs_ctl.set_skin("default")
	main.obs_ctl.set_value("palette", "textbox")
	main.obs_ctl.set_value("look", "smooth")
	main.obs_ctl.set_value("style", "broadcast")
	main._update_partner(false)
	await process_frame

# The Overlays page of the settings and the placing editor
func overlay_settings_and_editor() -> void:
	var made := await overlay_game(Vector2(1280, 800)) # UI2e: a touch window the picture fits the sample boxes in (was the square test window)
	var main = made[1]
	main._open_game_settings()
	main.game_settings.tabs.current_tab = 6 # a page that is not showing takes no focus
	await process_frame
	var page: Node = main.game_settings.tabs.get_child(6)
	var opts := find_all(page, "OptionButton", [])
	var cbs := find_all(page, "CheckBox", [])
	var sliders := find_all(page, "HSlider", [])
	ok("overlays_page", page.name == "Overlays" and opts.size() == 8 and cbs.size() == 6 and sliders.size() == 4 and button(page, "Place the overlays") != null
		and button(page, "Reset the overlay look and places") != null, "%d %d %d" % [opts.size(), cbs.size(), sliders.size()])
	ok("overlays_page_has_a_preview_in_the_current_look", main.game_settings.sample.panel.get_theme_stylebox("panel") is StyleBoxTexture)
	var texts: Array = find_all(page, "Label", []).map(func(l): return l.text)
	ok("overlays_page_explains_a_zero", texts.any(func(t): return t.contains("stays while your partner")), str(texts))
	var live: Variant = page.find_child("stream_live_note", true, false)
	ok("streamer_panel_says_when_to_go_live", live is Label and live.text.contains("room code"), str(texts))
	opts[0].select(1) # style: modern
	opts[0].item_selected.emit(1)
	var saved := ConfigFile.new()
	saved.load(main.config_path)
	ok("overlay_option_applies_at_once_and_is_saved", main.overlay_prefs.value("style") == "modern" and saved.get_value("overlay", "style", "") == "modern"
		and main.invite_box.get_theme_stylebox("panel") is StyleBoxFlat and main.game_settings.sample.panel.get_theme_stylebox("panel") is StyleBoxFlat)
	sliders[0].value = 55
	sliders[0].value_changed.emit(55.0)
	ok("overlay_slider_applies", main.overlay_prefs.value("opacity") == 55 and is_equal_approx(main.invite_box.modulate.a, 0.55))
	cbs[0].toggled.emit(true) # the status band
	ok("overlay_toggle_applies", main.overlay_prefs.value("show_band") == true)
	button(page, "Reset the overlay look and places").grab_focus()
	button(page, "Reset the overlay look and places").pressed.emit()
	var ask := dlg_named("reset_overlays_dialog")
	ok("overlay_reset_asks_first", ask != null and main.overlay_prefs.value("style") == "modern")
	button(ask, "Reset").pressed.emit()
	saved = ConfigFile.new()
	saved.load(main.config_path)
	ok("overlay_reset_button", main.overlay_prefs.values == OverlayPrefs.new().values and saved.get_value("overlay", "style", "") == "pixel"
		and main.invite_box.get_theme_stylebox("panel") is StyleBoxTexture)
	await process_frame
	await process_frame
	var on_now := page.get_viewport().gui_get_focus_owner() # the app runs in a view of its own here: the root never holds the focus
	ok("overlay_reset_keeps_the_focus", on_now != null and on_now.name == "reset_overlays", str(on_now))
	ok("overlay_reset_redraws_the_rows", find_all(main.game_settings.tabs.get_child(6), "HSlider", [])[0].value == 90)
	# the editor: drag the invitation to the bottom-left corner of the picture, it keeps the spot and the option says so
	main._close_game_settings()
	main._open_overlay_editor()
	await settle_layout()
	await settle_layout()
	var ed = main.overlay_editor
	ok("overlay_editor_has_the_three_boxes", ed != null and ed.boxes.size() == 3)
	var box: Control = ed.boxes["invite"]
	var pic := Rect2(ed._picture.position, ed._picture.size)
	ed.grab(box.get_global_rect().get_center())
	ed.drag_to(Vector2(pic.position.x + 2.0, pic.end.y - 2.0) + (box.get_global_rect().get_center() - box.get_global_rect().position))
	ed.release()
	var p: Dictionary = main.overlay_prefs.place("invite")
	ok("overlay_editor_keeps_the_spot", p.slot == "custom" and p.x < 0.02 and p.y > 0.98, str(p))
	var spot := OverlayStyle.place("custom", box.size, pic, Rect2(Vector2.ZERO, ed.size), {}, Vector2(p.x, p.y))
	ok("overlay_editor_spot_is_inside_the_picture", pic.grow(0.5).encloses(Rect2(spot, box.size)), "%s %s" % [spot, pic])
	var after := ConfigFile.new()
	after.load(main.config_path)
	ok("overlay_editor_saves", after.get_value("overlay", "pos_invite", "") == "custom" and after.get_value("overlay", "custom_invite", {}).get("y", 0.0) > 0.98)
	ed._ask_reset()
	var tap := InputEventScreenTouch.new()
	tap.pressed = true
	tap.position = box.get_global_rect().get_center()
	var slide := InputEventScreenDrag.new()
	slide.position = pic.get_center()
	var before := box.position
	ed._input(tap)
	ed._input(slide)
	ok("overlay_editor_touch_on_the_question_moves_nothing", load("res://choice_dialog.gd").current() != null and box.position == before, "%s -> %s" % [before, box.position])
	ed.release()
	load("res://choice_dialog.gd").reset()
	ed.reset()
	ok("overlay_editor_reset", main.overlay_prefs.value("pos_invite") == "top" and main.overlay_prefs.custom.is_empty())
	main._back(true) # Esc closes it
	await process_frame
	ok("overlay_editor_closes_with_back", main.overlay_editor == null)
	main.overlay_prefs.reset()
	main._save_cfg()
	main.game.queue_free()
	main.core = null
	main.queue_free()
	await process_frame


# The boxes are laid out again when something that feeds the layout changes, and only then
func boxes_layout_checks() -> void:
	var made := await ms1_game(Vector2(1080, 1920), 480.0)
	var main = made[1]
	main.obs_ctl.set_panel(false)
	main.stream_prefs.set_value("on", false)
	main.extras_prefs.set_value("party_hp", true)
	main.overlay_prefs.set_value("show_band", true)
	var st := ms1_status()
	st["x"]["peer"] = {"hp": [12, 22, 20, 20]}
	st["invite"] = {"out": true, "text": "Waiting for Player 2..."}
	st["hint"] = {"who": "Player 2", "zone": "Route 103", "dir": 4}
	main._on_status(st)
	main._notice("Your partner connected.")
	var ctl = main.boxes_ctl
	var rest := func() -> int: # frames until the boxes settle, then how many layouts ten idle frames take
		for f in 6:
			main._update_boxes(false)
			await process_frame
		var n: int = ctl.layouts
		for f in 10:
			main._update_boxes(false)
			await process_frame
		return ctl.layouts - n
	var idle: int = await rest.call()
	ok("boxes_idle_frames_lay_out_nothing", idle == 0 and main.notice.visible and main.invite_box.visible and main.partner_hint.visible and main.extras_box.visible,
		"%d layouts, %s" % [idle, [main.notice.visible, main.invite_box.visible, main.partner_hint.visible, main.extras_box.visible]])
	var key: Control = main.pad.controls.values()[0]
	var changes := {
		"notice_text": func(): main._notice("Your partner left the room. You can go on alone."),
		"notice_hidden": func(): main.notice.hide(),
		"invite_text": func(): st["invite"] = {"out": true, "text": "Waiting for Ashley to answer..."}; main._on_status(st),
		"invite_gone": func(): st.erase("invite"); main._on_status(st),
		"hint_text": func(): st["hint"] = {"who": "Player 2", "zone": "Petalburg Woods", "dir": 4}; main._on_status(st),
		"hint_off": func(): main.overlay_prefs.set_value("show_hint", false),
		"hint_on": func(): main.overlay_prefs.set_value("show_hint", true),
		"extras_content": func(): st["x"]["peer"] = {"hp": [1, 22]}; main._on_status(st),
		"band_text": func(): main.hud.text = "Connecting to the room, one moment...\nsecond line",
		"menu_badge": func(): main.menu_badge.visible = not main.menu_badge.visible,
		"screen_rect": func(): main.screen.position += Vector2(0, 6),
		"view_size": func(): made[0].size = made[0].size + Vector2i(0, 40),
		"safe_area": func(): SafeFrame.probe = [40, 60, 40, 60],
		"key_rect": func(): key.position += Vector2(0, -12),
		"pad_hidden": func(): main.pad.hide(),
		"preference": func(): main.overlay_prefs.set_value("pos_notice", "bottom"),
		"ui_scale": func(): main.overlay_prefs.set_value("size", "large"); main._restyle_overlays(),
		"custom_spot": func(): main.overlay_prefs.set_custom("notice", 0.2, 0.7),
		"menu_handle": func(): main.touch_prefs.set_value("menu_handle", "off"),
		"language": func(): Lang.set_code("es"),
		"box_moved_by_another": func(): main.extras_box.position += Vector2(30, 30),
	}
	for name: String in changes:
		var n: int = ctl.layouts
		changes[name].call()
		main._update_boxes(false)
		var again: bool = ctl.layouts > n
		var after: int = await rest.call()
		ok("boxes_lay_out_again_%s" % name, again and after == 0, "laid out %s, then %d in ten idle frames" % [again, after])
	# the menu, within one frame: from the next one on the shell covers the boxes itself
	main.overlay_prefs.set_value("show_band", true) # the band shows either way, so only the menu changes
	await rest.call()
	var laid: int = ctl.layouts
	main.menu.show()
	main._update_boxes(false)
	ok("boxes_lay_out_again_menu_opened", ctl.layouts > laid)
	main.menu.hide()
	Lang.set_code("en")
	SafeFrame.probe = []
	await ms1_drop(made)

class CountingCore extends FakeCore:
	var grabs := 0
	var picture := Image.create(240, 160, false, Image.FORMAT_RGBA8)
	func get_image() -> Image:
		grabs += 1
		return picture

# A displayed frame copies the picture out of the core once, shares it, and the receivers leave it as it was
func one_picture_per_frame() -> void:
	var made := await overlay_game(Vector2.ZERO)
	var main = made[1]
	var core := CountingCore.new()
	core.picture.fill(Color(0.4, 0.2, 0.8))
	var sent := core.picture.get_data()
	main.core = core
	main.battle_link.role = "fight"
	core.grabs = 0
	main._process(0.05)
	ok("one_picture_copy_per_frame", core.frames > 0 and core.grabs == 1, "%d frames, %d copies" % [core.frames, core.grabs])
	ok("shared_picture_is_left_as_it_was", core.picture.get_format() == Image.FORMAT_RGBA8 and core.picture.get_data() == sent)
	main.battle_link.role = ""
	await ms1_drop(made)

func _initialize() -> void:
	if not start_run():
		return
	await process_frame # the main loop is running before the first test builds nodes
	overlay_prefs_logic()
	await overlay_in_the_game()
	await overlay_positions_on_devices()
	await game_screen_per_class()
	await game_overlays_in_a_cutout()
	await game_menu_sections()
	await share_invite()
	await overlay_settings_and_editor()
	await stream_panel_checks()
	await boxes_layout_checks()
	await one_picture_per_frame()
	await w0_overlaps()
	finish_run()
