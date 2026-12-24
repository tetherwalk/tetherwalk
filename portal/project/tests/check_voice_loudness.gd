# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Chat := preload("res://voice_chat.gd")
const Prefs := preload("res://voice_prefs.gd")

const GAME_RMS := 0.078 # the game's loudest measured stretch (the bar a normal voice must beat)
const TONE_HZ := 300.0
const SECONDS := 0.9
const SKIP_S := 0.3 # the limiter and the bus start up
const TRIES := 6 # per level, see _measure
const CREST_ENV_RMS := 0.2795 # RMS per unit amplitude of the speech-like envelope (full for 50 ms of every 500, a quarter otherwise)

var fails := 0
var serial := 0


func _row(name: String, ok: bool, detail := "") -> void:
	print("VLD %s=%s %s" % [name, "PASS" if ok else "FAIL", detail])
	if not ok:
		fails += 1


# One signal sample for t seconds. kind: "sine", "speech" (sine with a speech-like crest factor), "noise"
func _sample(kind: String, rms: float, t: float, rng: RandomNumberGenerator) -> float:
	match kind:
		"sine":
			return rms * sqrt(2.0) * sin(TAU * TONE_HZ * t)
		"speech":
			var env := 1.0 if fmod(t, 0.5) < 0.05 else 0.25
			return rms / CREST_ENV_RMS * env * sin(TAU * TONE_HZ * t)
		"noise":
			return rng.randfn(0.0, rms)
	return 0.0


# A measurement the machine cut is no measurement: on a busy one the generator runs dry or the capture fills up between two frames, and
# Godot counts both. It is taken again; what the last try heard counts as it is, so a real defect still fails.
func _measure(kind: String, rms: float, volume: float, gain_db: float) -> Dictionary:
	var m := {}
	for i in TRIES:
		m = await _measure_once(kind, rms, volume, gain_db)
		if m.cuts == 0:
			break
		print("VLD note: %s %.3f heard with %d cut(s), try %d of %d" % [kind, rms, m.cuts, i + 1, TRIES])
	return m


# Plays the voice through a fresh remote seat and returns {rms, peak, corr, clipped, cuts} of what the mix bus carried
func _measure_once(kind: String, rms: float, volume: float, gain_db: float) -> Dictionary:
	serial += 1
	var c := Chat.new()
	c.bus_prefix = "Ld%d" % serial
	c.capture_output = true
	c.gain_db = gain_db
	root.add_child(c)
	var r: Variant = c._new_remote(1)
	c.set_volume(1, volume)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var played := 0
	var total := int(Chat.RATE * SECONDS)
	var got := PackedVector2Array()
	var guard := 0
	var skips0 := -1 # the generator's dry runs before the first push are not cuts
	var skips := 0
	while (played < total or c.mix_capture.get_frames_available() > 0) and guard < 400:
		guard += 1
		var room: int = r.playback.get_frames_available()
		var n := mini(room, total - played)
		if n > 0:
			var chunk := PackedVector2Array()
			chunk.resize(n)
			for i in n:
				var v := _sample(kind, rms, float(played + i) / Chat.RATE, rng)
				chunk[i] = Vector2(v, v)
			if skips0 >= 0:
				skips = r.playback.get_skips() - skips0
			r.playback.push_buffer(chunk)
			if skips0 < 0:
				skips0 = r.playback.get_skips()
			played += n
		await create_timer(0.02).timeout
		var k: int = c.mix_capture.get_frames_available()
		if k > 0:
			got.append_array(c.mix_capture.get_buffer(k))
		if played >= total and k == 0 and got.size() > 0:
			break
	var cuts: int = skips + c.mix_capture.get_discarded_frames() + (1 if played < total else 0)
	c.queue_free()
	await process_frame
	var mix := AudioServer.get_mix_rate()
	var skip := int(SKIP_S * mix)
	var sumsq := 0.0
	var peak := 0.0
	var clipped := 0
	var sc := 0.0
	var ss := 0.0
	var cc := 0.0
	var xs := 0.0
	var xc := 0.0
	var n2 := 0
	for i in range(skip, got.size()):
		var x: float = got[i].x
		sumsq += x * x
		peak = maxf(peak, absf(x))
		if absf(x) >= 1.0:
			clipped += 1
		var ph := TAU * TONE_HZ * float(i) / mix
		var s := sin(ph)
		var co := cos(ph)
		xs += x * s
		xc += x * co
		ss += s * s
		cc += co * co
		sc += s * co
		n2 += 1
	var rms_out := sqrt(sumsq / maxf(n2, 1))
	# share of the energy explained by a sine of the tone's frequency (least squares on sin and cos)
	var det := ss * cc - sc * sc
	var a := (xs * cc - xc * sc) / det if det > 0.0 else 0.0
	var b := (xc * ss - xs * sc) / det if det > 0.0 else 0.0
	var explained := a * xs + b * xc
	var corr := sqrt(clampf(explained / sumsq, 0.0, 1.0)) if sumsq > 1e-12 else 0.0
	return {"rms": rms_out, "peak": peak, "corr": corr, "clipped": clipped, "n": n2, "cuts": cuts}


func _db(x: float) -> float:
	return 20.0 * log(maxf(x, 1e-9)) / log(10.0)


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var master_before := AudioServer.get_bus_volume_db(0)
	# factory settings: the per-player volume is read the way main.gd does it, from voice_prefs (nothing saved -> 100 %)
	var factory := Prefs.volume(0)
	_row("factory_volume_is_100", is_equal_approx(factory, 1.0), str(factory))

	var normal: Dictionary = await _measure("sine", 0.025, factory, Chat.GAIN_DB)
	_row("normal_voice_beats_the_game_rms", normal.rms >= GAME_RMS * 1.4, "voice %.4f (%.1f dBFS) game %.4f" % [normal.rms, _db(normal.rms), GAME_RMS])
	_row("normal_voice_is_clean", normal.clipped == 0 and normal.peak < 0.9 and normal.corr > 0.995, "peak %.3f corr %.4f" % [normal.peak, normal.corr])
	var speech: Dictionary = await _measure("speech", 0.025, factory, Chat.GAIN_DB)
	_row("normal_speech_peaks_stay_under_the_ceiling", speech.clipped == 0 and speech.peak < 0.9, "peak %.3f" % speech.peak)

	# the same voice with the gain removed must fail the same bar: the check sees the gain
	var bare: Dictionary = await _measure("sine", 0.025, factory, 0.0)
	_row("without_the_gain_the_voice_is_quieter_than_the_game", bare.rms < GAME_RMS, "bare %.4f" % bare.rms)
	_row("the_gain_is_what_the_bar_measures", normal.rms > bare.rms * 4.0, "%.2f x" % (normal.rms / maxf(bare.rms, 1e-9)))

	var quiet: Dictionary = await _measure("sine", 0.008, factory, Chat.GAIN_DB)
	_row("quiet_voice_is_clearly_audible", quiet.rms >= 0.03 and quiet.corr > 0.995, "rms %.4f (%.1f dBFS)" % [quiet.rms, _db(quiet.rms)])

	var loud: Dictionary = await _measure("speech", 0.08, factory, Chat.GAIN_DB)
	_row("loud_voice_is_limited_not_clipped", loud.clipped == 0 and loud.peak <= 0.905, "peak %.3f" % loud.peak)
	var loud_sine: Dictionary = await _measure("sine", 0.08, factory, Chat.GAIN_DB)
	_row("loud_voice_keeps_its_tone", loud_sine.clipped == 0 and loud_sine.corr > 0.97, "corr %.4f peak %.3f" % [loud_sine.corr, loud_sine.peak])

	var noise: Dictionary = await _measure("noise", 0.001, factory, Chat.GAIN_DB)
	_row("noise_floor_stays_far_below_the_game", noise.rms <= 0.006 and noise.rms < normal.rms / 15.0, "noise %.4f (%.1f dBFS)" % [noise.rms, _db(noise.rms)])
	var silence: Dictionary = await _measure("none", 0.0, factory, Chat.GAIN_DB)
	_row("silence_stays_silent", silence.peak < 1e-6, "peak %.8f" % silence.peak)

	var zero: Dictionary = await _measure("speech", 0.08, 0.0, Chat.GAIN_DB)
	_row("zero_percent_stays_muted", zero.peak < 1e-6, "peak %.8f" % zero.peak)
	var double: Dictionary = await _measure("sine", 0.025, 2.0, Chat.GAIN_DB)
	_row("two_hundred_percent_is_twice_as_loud", absf(double.rms / normal.rms - 2.0) < 0.15 and double.clipped == 0, "x%.2f peak %.3f" % [double.rms / normal.rms, double.peak])
	var double_loud: Dictionary = await _measure("speech", 0.08, 2.0, Chat.GAIN_DB)
	_row("two_hundred_percent_never_clips", double_loud.clipped == 0 and double_loud.peak <= 0.905, "peak %.3f" % double_loud.peak)
	var half: Dictionary = await _measure("sine", 0.025, 0.5, Chat.GAIN_DB)
	_row("fifty_percent_is_half_as_loud", absf(half.rms / normal.rms - 0.5) < 0.05, "x%.2f" % (half.rms / normal.rms))

	# a saved 100 % hears the gain too (the gain sits beneath the setting)
	Prefs.set_value("vol_1", 100)
	var saved: Dictionary = await _measure("sine", 0.025, Prefs.volume(0), Chat.GAIN_DB)
	_row("saved_100_percent_hears_the_gain", absf(saved.rms / normal.rms - 1.0) < 0.03 and saved.rms >= GAME_RMS * 1.4, "rms %.4f" % saved.rms)

	_row("master_volume_untouched", is_equal_approx(AudioServer.get_bus_volume_db(0), master_before), str(AudioServer.get_bus_volume_db(0)))
	# the three category buses of sound_prefs.gd stay (the mix bus sends to one of them); no per-voice bus does
	_row("no_voice_bus_left_behind", AudioServer.bus_count == 1 + 3, str(AudioServer.bus_count))
	quit(1 if fails > 0 else 0)
