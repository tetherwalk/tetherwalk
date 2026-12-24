# SPDX-License-Identifier: GPL-3.0-or-later

# Part of the settings audit (check_settings_pages_audit.gd, which loads it): the streamer panel rows of the Overlays page
# (stream_prefs.gd) and the sound rows of the Sound and window page (sound_prefs.gd). Each row is driven through its real control and
# its effect read from what it drives: the panel's nodes and rows, the audio server's buses and device, the window mode. `picture` does the
# same for the picture rows and the two silences (video_prefs.gd, audio_prefs.gd).
extends RefCounted

const AudioPrefs := preload("res://audio_prefs.gd")
const OverlayPrefs := preload("res://overlay_prefs.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const StreamPrefs := preload("res://stream_prefs.gd")
const VideoPrefs := preload("res://video_prefs.gd")

var a: SceneTree # the audit: ok(), row(), put(), open_settings()...


func _init(audit: SceneTree) -> void:
	a = audit


# ---- the streamer panel ------------------------------------------------------------------------------------------------------

# A party icon in the game's own format (lib/obs.lua O:icon): a blank frame and its 16 colours
func _icon() -> String:
	var b := PackedByteArray()
	b.resize(544)
	b.fill(0x11)
	return b.hex_encode()


func _status() -> Dictionary:
	var side := func(species: int) -> Dictionary:
		return {"p": [{"s": species, "l": 14, "h": 30, "m": 40}], "b": 3, "t": 90, "a": 16, "d": [], "nm": {}, "am": {}}
	return {"in_room": true, "room": "ABC", "partner": true, "x": {"ob": {"me": side.call(12), "peer": side.call(25), "ic": {"12": _icon(), "25": _icon()}}}}


# The panel as the game screen shows it now, with no menu or Settings over it
func _panel() -> Control:
	await a.close_settings()
	a.main.menu.hide()
	a.main.notice.hide()
	a.step(2)
	a.main._on_status(_status())
	a.main._update_partner(false)
	await a.settle(2)
	return a.main.stream_panel


func _sides() -> Array:
	return a.main.stream_panel.body.rows.map(func(r): return r.who)


func _type(id: String, text: String) -> bool:
	await a.open_settings(SettingsScreen.PAGE_OVERLAYS)
	var found: Array = a.page_box(SettingsScreen.PAGE_OVERLAYS).find_children("stream_%s" % id, "LineEdit", true, false)
	a.ok("stream_%s_control_exists" % id, found.size() == 1, "no text box for %s" % id)
	if found.size() != 1:
		return false
	var le: LineEdit = found[0]
	le.text = text
	le.text_submitted.emit(text) # Enter
	await a.settle(2)
	return true


func stream() -> void:
	var page := SettingsScreen.PAGE_OVERLAYS
	var cat := StreamPrefs.CATALOG
	var main = a.main
	var P: StreamPrefs = main.stream_prefs
	await a.open_settings(page)
	# the overlay size the earlier steps left would scale the panel: the full form is judged at the default one
	var size_row: Dictionary = a.entry_of(OverlayPrefs.CATALOG, "size")
	await a.put(page, size_row, size_row.default)
	for e in cat:
		if e.kind != "text":
			a.row(page, "stream", P, StreamPrefs, e, func(id): return P.value(id))
			await a.put(page, e, e.default)
	var on: Dictionary = a.entry_of(cat, "on")
	var p: Control = await _panel()
	a.ok("stream_on_off_draws_no_panel", not p.visible and not main.obs_ctl.wants_data(), "visible %s" % p.visible)
	await a.open_settings(page)
	await a.put(page, on, true)
	p = await _panel()
	a.ok("stream_on_draws_the_panel", p.visible and main.obs_ctl.wants_data() and _sides() == ["me", "partner"], "visible %s %s" % [p.visible, str(_sides())])
	for v in [["me", ["me"]], ["partner", ["partner"]], ["both", ["me", "partner"]]]:
		await a.open_settings(page)
		await a.put(page, a.entry_of(cat, "side"), v[0])
		await _panel()
		a.ok("stream_side_%s_draws_those_sides" % v[0], _sides() == v[1], str(_sides()))
	# the layout: "full" is the most the panel may take, under an upright picture; in the corner of the picture it is always compact
	var roomy: bool = not a.desktop
	for v in ["compact", "full"]:
		await a.open_settings(page)
		await a.put(page, a.entry_of(cat, "form"), v)
		p = await _panel()
		var want: String = v if roomy else "compact"
		a.ok("stream_form_%s_lays_out_%s" % [v, want], p.form == want and p.body.compact == (want == "compact"), p.form)
	if await _type("title", "Soul Link"):
		p = await _panel()
		a.ok("stream_title_is_drawn", p.title_label.visible and p.title_label.text == "Soul Link", p.title_label.text)
		await _type("title", "")
		p = await _panel()
		a.ok("stream_title_empty_draws_no_line", not p.title_label.visible)
	if await _type("plate", "Ash"):
		p = await _panel()
		a.ok("stream_plate_names_my_side", p.body.rows[0].label == "Ash" and p.body.rows[1].label != "Ash", str(p.body.rows.map(func(r): return r.label)))
		await _type("plate", "")
		p = await _panel()
		a.ok("stream_plate_empty_keeps_the_feed_name", p.body.rows[0].label != "Ash", p.body.rows[0].label)
	if await _type("cta", "Subscribe"):
		p = await _panel()
		a.ok("stream_cta_is_drawn", p.cta_label.visible and p.cta_label.text == "Subscribe", p.cta_label.text)
		await _type("cta", "")
		p = await _panel()
		a.ok("stream_cta_empty_draws_no_band", not p.cta_label.visible)
	await a.open_settings(page)
	await a.put(page, on, false)
	p = await _panel()
	a.ok("stream_off_again_hides_the_panel", not p.visible and not main.obs_ctl.wants_data())


# ---- sound and window --------------------------------------------------------------------------------------------------------

func _db(bus: String) -> float:
	return AudioServer.get_bus_volume_db(AudioServer.get_bus_index(bus))


func sound() -> void:
	var page := SettingsScreen.PAGE_SOUND
	var cat := SoundPrefs.catalog()
	var main = a.main
	var P: SoundPrefs = main.sound_prefs
	await a.open_settings(page)
	var buses := {"volume": "Master", "volume_game": SoundPrefs.GAME_BUS, "volume_ui": SoundPrefs.UI_BUS, "volume_voice": SoundPrefs.VOICE_BUS}
	for e in cat:
		# a machine with a single output offers only "Default": nothing to change to, so the row is only found
		if e.id == "device" and e.values.size() < 2:
			a.ok("sound_device_control_exists", a.control_of(page, e) != null, "no control for %s" % e.label)
			print("AUDP sound_device_output=skipped this machine has one output")
			continue
		var v: Variant = a.row(page, "sound", P, SoundPrefs, e, func(id): return P.value(id))
		if v == null:
			continue
		match e.id:
			"device":
				await a.settle(10) # the audio driver takes the new device on its own thread
				a.ok("sound_device_is_the_output", AudioServer.output_device == v, "%s != %s" % [AudioServer.output_device, v])
			"mute":
				var muted := AudioServer.is_bus_mute(0)
				await a.put(page, e, false)
				a.ok("sound_mute_mutes_the_master_bus", muted and not AudioServer.is_bus_mute(0), "on %s off %s" % [muted, AudioServer.is_bus_mute(0)])
			"fullscreen":
				await a.settle(10)
				var full := DisplayServer.window_get_mode()
				await a.put(page, e, false)
				await a.settle(10)
				a.ok("sound_fullscreen_changes_the_window", full == DisplayServer.WINDOW_MODE_FULLSCREEN and DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_WINDOWED,
					"on %d off %d" % [full, DisplayServer.window_get_mode()])
			_:
				for percent in [v, 50, e.default]:
					await a.put(page, e, percent)
					a.ok("sound_%s_%d_sets_its_bus" % [e.id, percent], is_equal_approx(_db(buses[e.id]), SoundPrefs.volume_db(percent)),
						"%s at %f dB" % [buses[e.id], _db(buses[e.id])])
		await a.put(page, e, e.default)
	# with a phone added on an earlier page the player sounds on the seat's own bus, which goes on to the game's
	var bus: String = str(main.audio_player.bus) if main.audio_player != null else ""
	if bus.begins_with("Seat"):
		bus = str(AudioServer.get_bus_send(AudioServer.get_bus_index(bus)))
	a.ok("sound_game_plays_on_the_game_volume_bus", bus == SoundPrefs.GAME_BUS,
		str(main.audio_player.bus) if main.audio_player != null else "no player")


# ---- picture, and silence behind other windows or while fast -----------------------------------------------------------------

# Kept in the file the app starts from, and read back as the same value
func _static_row(page: String, prefs: GDScript, e: Dictionary, v: Variant) -> void:
	await a.open_settings(page)
	a.ok("picture_%s_control_exists" % e.id, a.control_of(page, e) != null, "no control for %s" % e.label)
	await a.put(page, e, v)
	var c := ConfigFile.new()
	c.load(a.cfg_path)
	a.ok("picture_%s_%s_is_kept" % [e.id, str(v)], prefs.value(e.id) == v and c.get_value(prefs.SECTION, e.id, null) == v,
		"%s, file %s" % [str(prefs.value(e.id)), str(c.get_value(prefs.SECTION, e.id, null))])


# Every value a row offers; of a range its two ends, and its default last so the row is left as it was
func _values_of(e: Dictionary) -> Array:
	match e.kind:
		"bool":
			return [not e.default, e.default]
		"range":
			return [e.min, e.max, e.default]
	return e.values.map(func(x): return x[0])


func picture() -> void:
	var page := SettingsScreen.PAGE_SOUND
	var main = a.main
	var cat := SoundPrefs.for_device(VideoPrefs.catalog()) # the words of this device
	var upright: bool = main.touch and main.get_viewport_rect().size.y > main.get_viewport_rect().size.x
	for e in cat:
		for v in _values_of(e):
			await _static_row(page, VideoPrefs, e, v)
			var r: Rect2 = main.screen.get_global_rect()
			match e.id:
				"scale":
					var times: float = r.size.x * main.game_ctl._px_per_unit() / 240.0
					a.ok("picture_scale_%s_sizes_the_picture" % v, r.size.x > 0.0 and (v == "fit" or absf(times - roundf(times)) < 0.02), "%f times" % times)
				"filter":
					a.ok("picture_filter_%s_is_on_the_picture" % v, main.screen.texture_filter == (CanvasItem.TEXTURE_FILTER_LINEAR if v == "smooth"
						else CanvasItem.TEXTURE_FILTER_NEAREST), str(main.screen.texture_filter))
				"position":
					var want: Rect2 = main.game_ctl._safe()
					if upright:
						a.ok("picture_position_%s_places_it" % v, (r.position.y > want.position.y + 1.0) == (v == "centre"), "%f, safe %f" % [r.position.y, want.position.y])
				"clips":
					a.ok("picture_clips_%s_is_the_length" % v, VideoPrefs.clip_seconds() == int(str(v)), str(VideoPrefs.clip_seconds()))
				"keep_screen_on":
					a.ok("picture_keep_screen_on_%s_is_asked" % v, VideoPrefs.set_wanted(true) == v)
		await a.put(page, e, e.default)
	# each silence follows its own row and its own moment
	var was := [main._window_in_background, main._fast_now]
	for e in SoundPrefs.for_device(AudioPrefs.catalog()):
		for v in [not e.default, e.default]: # a row already at its value writes nothing
			await _static_row(page, AudioPrefs, e, v)
			main._window_in_background = e.id == "mute_background"
			main._fast_now = e.id == "mute_fast"
			main.game_ctl._apply_audio_gate()
			var quiet: bool = main.audio_player.volume_db < -70.0
			main._window_in_background = false
			main._fast_now = false
			main.game_ctl._apply_audio_gate()
			a.ok("picture_%s_%s_gates_the_game" % [e.id, v], quiet == v and main.audio_player.volume_db > -1.0, "quiet %s, after %f dB" % [quiet, main.audio_player.volume_db])
		await a.put(page, e, e.default)
	main._window_in_background = was[0]
	main._fast_now = was[1]
	main.game_ctl._apply_audio_gate()
