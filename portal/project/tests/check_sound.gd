# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const MainSource := preload("res://tests/main_source.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const Gamepad := preload("res://gamepad.gd")
const Alerts := preload("res://alerts.gd")
const PhoneControl := preload("res://phone_control.gd")
const TwoPlayers := preload("res://two_players.gd")
const VoiceChat := preload("res://voice_chat.gd")

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("SND %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func src(path: String) -> String:
	return FileAccess.get_file_as_string(path)


# Their own functions: a coroutine keeps the temporaries of its expressions, and with them a reference
func _source_of(remote: Variant) -> WeakRef:
	return weakref(remote.player.stream)


func _alive(what: WeakRef) -> bool:
	return what.get_ref() != null


func _take_playback(remote: Variant) -> Array:
	var held := [remote.playback]
	remote.playback = null
	return held


func _send_of(bus: String) -> String:
	var i := AudioServer.get_bus_index(bus)
	return str(AudioServer.get_bus_send(i)) if i >= 0 else "<no bus %s>" % bus


# dB of every bus that matters, by name (Master and the three categories)
func _levels() -> Dictionary:
	var out := {}
	for n in ["Master", SoundPrefs.GAME_BUS, SoundPrefs.UI_BUS, SoundPrefs.VOICE_BUS]:
		out[n] = AudioServer.get_bus_volume_db(AudioServer.get_bus_index(n))
	return out


# Setting `id` to `percent` and applying changes exactly that category bus: the other two and Master stay where they were
func _only_moves(s: SoundPrefs, id: String, percent: int) -> bool:
	var before := _levels()
	s.set_value(id, percent)
	s.apply()
	var after := _levels()
	for n in before:
		var moved: bool = not is_equal_approx(before[n], after[n])
		if moved != (n == SoundPrefs.CATEGORY_BUSES[id]):
			return false
	return absf(after[SoundPrefs.CATEGORY_BUSES[id]] - SoundPrefs.volume_db(percent)) < 0.01


func _initialize() -> void:
	await process_frame # the scene tree is running: nodes added to the root are inside the tree (alerts and the voice players need it)
	var s := SoundPrefs.new()
	ok("defaults", s.value("device") == "Default" and s.value("mute") == false and s.value("volume") == 100 and s.value("fullscreen") == false)
	s.set_value("volume", 250)
	ok("volume_clamped_high", s.value("volume") == 100)
	s.set_value("volume", -5)
	ok("volume_clamped_low", s.value("volume") == 0)
	s.set_value("mute", "yes")
	ok("mute_must_be_bool", s.value("mute") == false)
	s.set_value("device", "")
	ok("empty_device_is_default", s.value("device") == "Default")

	# dB
	ok("db_100_is_0", is_zero_approx(SoundPrefs.volume_db(100)))
	ok("db_50_is_minus_6", absf(SoundPrefs.volume_db(50) - (-6.0206)) < 0.01, str(SoundPrefs.volume_db(50)))
	ok("db_0_is_silence", SoundPrefs.volume_db(0) <= -80.0)

	# the Master bus
	var bus := AudioServer.get_bus_index("Master")
	s.set_value("volume", 50)
	s.set_value("mute", true)
	s.apply()
	ok("mute_reaches_master", AudioServer.is_bus_mute(bus))
	ok("volume_reaches_master", absf(AudioServer.get_bus_volume_db(bus) - (-6.0206)) < 0.01, str(AudioServer.get_bus_volume_db(bus)))
	s.toggle_mute()
	ok("toggle_mute_unmutes", not AudioServer.is_bus_mute(bus) and s.value("mute") == false)
	s.toggle_mute()
	ok("toggle_mute_mutes", AudioServer.is_bus_mute(bus) and s.value("mute") == true)

	# the three category volumes: defaults, clamps, one bus each, nothing else moves (Master included)
	var cat := SoundPrefs.new()
	cat.set_value("mute", false)
	cat.set_value("volume", 100)
	cat.apply()
	ok("category_defaults_game_20_others_100", cat.value("volume_game") == 20 and cat.value("volume_ui") == 100 and cat.value("volume_voice") == 100)
	ok("category_buses_made_after_master", ["GameVol", "UiVol", "VoiceVol"].all(func(n): return AudioServer.get_bus_index(n) > 0 and _send_of(n) == "Master"))
	for id in SoundPrefs.CATEGORY_BUSES:
		ok("only_%s_moves_its_bus" % id, _only_moves(cat, id, 35))
		ok("only_%s_moves_back" % id, _only_moves(cat, id, 100))
		cat.set_value(id, 500)
		ok(id + "_clamped_high", cat.value(id) == 100)
		cat.set_value(id, -1)
		ok(id + "_clamped_low", cat.value(id) == 0)
		cat.set_value(id, 100)
	cat.set_value("volume_game", 0)
	cat.apply()
	ok("category_zero_is_silence", AudioServer.get_bus_volume_db(AudioServer.get_bus_index("GameVol")) <= -80.0 and AudioServer.get_bus_volume_db(AudioServer.get_bus_index("UiVol")) == 0.0)
	cat.set_value("volume_game", 100)
	cat.apply()
	var idx_before := AudioServer.bus_count
	SoundPrefs.ensure_buses()
	ok("ensure_buses_is_idempotent", AudioServer.bus_count == idx_before)
	# a bus made before the categories existed ends up above them: its send can never fall back to Master
	var all_low := true
	for n in ["GameVol", "UiVol", "VoiceVol"]:
		all_low = all_low and AudioServer.get_bus_index(n) < 4
	ok("category_buses_come_first", all_low)

	# the routes: every sound goes through its category bus
	var ph: Node = PhoneControl.new()
	var seat_bus: String = ph.bus_of(1)
	ok("route_phone_seat_to_game", _send_of(seat_bus) == "GameVol", _send_of(seat_bus))
	ok("route_phone_seat_keeps_its_shell_bus", ph.bus_of(2, "P1") == "Seat2" and _send_of("Seat2") == "P1")
	ph.free()
	var shell: Node = TwoPlayers.new()
	shell._ensure_buses()
	ok("route_p1_p2_to_game", ["P1", "P2", "P3"].all(func(n): return _send_of(n) == "GameVol"), "%s %s" % [_send_of("P1"), _send_of("P2")])
	shell.free()
	Alerts.fire(root, "sound")
	var alert: AudioStreamPlayer = null
	for c in root.get_children():
		if c is AudioStreamPlayer:
			alert = c
	ok("route_alert_to_interface", alert != null and alert.bus == "UiVol", str(alert.bus if alert != null else "no alert player"))
	ok("route_alert_leaves_the_game_alone", alert != null and alert.bus != "GameVol" and alert.bus != "VoiceVol")
	var chat := VoiceChat.new()
	chat.bus_prefix = "SndRoute"
	root.add_child(chat)
	var remote: Variant = chat._new_remote(1)
	ok("route_voice_out_to_mix", _send_of(remote.bus_name) == chat.mix_bus_name(), _send_of(remote.bus_name))
	ok("route_voice_mix_to_voice_category", _send_of(chat.mix_bus_name()) == "VoiceVol", _send_of(chat.mix_bus_name()))
	var mix_i := AudioServer.get_bus_index(chat.mix_bus_name())
	ok("voice_mix_keeps_gain_and_limiter", AudioServer.get_bus_effect_count(mix_i) >= 2 and AudioServer.get_bus_effect(mix_i, 0) is AudioEffectAmplify and AudioServer.get_bus_effect(mix_i, 1) is AudioEffectHardLimiter)
	ok("voice_mic_bus_stays_out", chat.use_microphone == false or AudioServer.get_bus_index(chat.mic_bus_name()) < 0 or _send_of(chat.mic_bus_name()) != "VoiceVol")
	var pv := AudioServer.get_bus_volume_db(AudioServer.get_bus_index(remote.bus_name))
	cat.set_value("volume_voice", 40)
	cat.apply()
	ok("voice_volume_leaves_per_player_volume", is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(remote.bus_name)), pv))
	cat.set_value("volume_voice", 100)
	cat.apply()
	# a player leaves: the audio thread may still mix the end of their voice, so its stream lives as long as that playback, and no longer
	var source := _source_of(remote)
	var voice := _take_playback(remote)
	chat._drop_remote(1)
	for i in 3:
		await process_frame
	ok("voice_stream_outlives_the_player", not is_instance_valid(remote.player) and _alive(source))
	voice.clear()
	for i in 200: # the engine lets the playback go once its fade-out is mixed
		if not _alive(source):
			break
		await create_timer(0.02).timeout
	ok("voice_stream_goes_with_its_playback", not _alive(source))
	chat.queue_free()

	# devices: a saved one that is gone falls back to Default, and the saved name is kept
	s.set_value("device", "No such speaker (unplugged)")
	s.apply()
	ok("missing_device_falls_back", s.effective_device() == "Default" and AudioServer.output_device == "Default", AudioServer.output_device)
	ok("missing_device_name_kept", s.value("device") == "No such speaker (unplugged)")
	var dv := SoundPrefs.device_values()
	ok("device_list_starts_with_default", dv.size() >= 1 and dv[0][0] == "Default")
	ok("device_list_matches_server", dv.size() == AudioServer.get_output_device_list().size() + (0 if "Default" in AudioServer.get_output_device_list() else 1))
	var dev_row := {}
	for e in SoundPrefs.catalog():
		if e.id == "device":
			dev_row = e
	ok("device_row_is_raw_names", dev_row.get("raw", false) == true and dev_row.values.size() == dv.size())

	# one file per seat: two cfgs hold different values, a reload gives each its own
	var dir := OS.get_temp_dir()
	var a := ConfigFile.new()
	var b := ConfigFile.new()
	var s1 := SoundPrefs.new()
	var s2 := SoundPrefs.new()
	s1.set_value("mute", true)
	s2.set_value("volume", 30)
	s2.set_value("fullscreen", true)
	s1.save_to(a)
	s2.save_to(b)
	var pa := dir.path_join("mj-snd-a.cfg")
	var pb := dir.path_join("mj-snd-b.cfg")
	a.save(pa)
	b.save(pb)
	var ra := ConfigFile.new()
	var rb := ConfigFile.new()
	ra.load(pa)
	rb.load(pb)
	var l1 := SoundPrefs.new()
	var l2 := SoundPrefs.new()
	l1.load_from(ra)
	l2.load_from(rb)
	ok("seat_1_keeps_its_own", l1.value("mute") == true and l1.value("volume") == 100 and l1.value("fullscreen") == false)
	ok("seat_2_keeps_its_own", l2.value("mute") == false and l2.value("volume") == 30 and l2.value("fullscreen") == true)
	ok("saved_in_sound_section", ra.has_section_key("sound", "mute") and ra.has_section_key("sound", "device"))
	# the new keys round-trip per window, and a cfg written before them (no keys) reads the defaults: game 20, interface and voice 100
	var s4 := SoundPrefs.new()
	s4.set_value("volume_game", 35)
	s4.set_value("volume_ui", 45)
	s4.set_value("volume_voice", 0)
	var c4 := ConfigFile.new()
	s4.save_to(c4)
	ok("category_keys_in_sound_section", c4.get_value("sound", "volume_game") == 35 and c4.get_value("sound", "volume_ui") == 45 and c4.get_value("sound", "volume_voice") == 0)
	var l4 := SoundPrefs.new()
	l4.load_from(c4)
	ok("category_round_trip", l4.value("volume_game") == 35 and l4.value("volume_ui") == 45 and l4.value("volume_voice") == 0)
	var old := ConfigFile.new() # a cfg from before the three volumes
	old.set_value("sound", "volume", 60)
	old.set_value("sound", "mute", true)
	var l5 := SoundPrefs.new()
	l5.load_from(old)
	ok("old_cfg_reads_defaults", l5.value("volume_game") == 20 and l5.value("volume_ui") == 100 and l5.value("volume_voice") == 100 and l5.value("volume") == 60 and l5.value("mute") == true)
	DirAccess.remove_absolute(pa)
	DirAccess.remove_absolute(pb)
	var bad := ConfigFile.new()
	bad.set_value("sound", "volume", "loud")
	bad.set_value("sound", "mute", 3)
	bad.set_value("sound", "device", 7)
	var l3 := SoundPrefs.new()
	l3.load_from(bad)
	ok("hand_edited_cfg_cleaned", l3.value("volume") == 100 and l3.value("mute") == false and l3.value("device") == "Default")

	# full screen: the setting flips (a headless window takes the call and ignores it); the row exists on a desktop only
	var f := SoundPrefs.new()
	if SoundPrefs.has_window():
		ok("f11_toggles_on", f.toggle_fullscreen() and f.value("fullscreen") == true)
		ok("f11_toggles_off", f.toggle_fullscreen() and f.value("fullscreen") == false)
	var has_row := false
	for e in SoundPrefs.catalog():
		has_row = has_row or e.id == "fullscreen"
	ok("fullscreen_row_only_on_desktop", has_row == SoundPrefs.has_window())

	# the wiring in main.gd and the settings screen
	var main := MainSource.main_source() # main.gd and the screen controllers (the Menu entries live in screens/game_menu.gd)
	ok("main_binds_f11", main.contains("KEY_F11") and main.contains("toggle_fullscreen"))
	ok("main_applies_at_start", main.contains("sound_prefs.apply_at_start()"))
	ok("menu_has_mute_entry", main.contains("_toggle_mute") and main.contains("Mute this window"))
	ok("settings_has_sound_page", src("res://settings_screen.gd").contains("PAGE_SOUND"))

	# the button layout: texts changed, values and default not
	var lay := {}
	for e in Gamepad.CATALOG:
		if e.id == "layout":
			lay = e
	ok("layout_default_unchanged", lay.default == "position")
	ok("layout_values_unchanged", lay.values[0][0] == "position" and lay.values[1][0] == "label")
	ok("position_is_nintendo_way", lay.values[0][1].contains("Nintendo") and lay.values[0][1].contains("Circle accepts, Cross goes back"))
	ok("label_is_sony_xbox_way", lay.values[1][1].contains("Sony") and lay.values[1][1].contains("Xbox") and lay.values[1][1].contains("Cross accepts, Circle goes back"))
	var es: Variant = JSON.parse_string(src("res://lang/es.json"))
	ok("spanish_label_says_cruz_acepta_circulo_atras", es is Dictionary and str(es.get(lay.values[1][1], "")).contains("cruz acepta, círculo atrás"))
	ok("spanish_position_says_circulo_acepta", es is Dictionary and str(es.get(lay.values[0][1], "")).contains("círculo acepta, cruz atrás"))
	ok("default_map_unchanged", Gamepad.default_map("position")["A"] == "b:1" and Gamepad.default_map("label")["A"] == "b:0")

	print("SND done failed=%d" % failed)
	quit(1 if failed > 0 else 0)
