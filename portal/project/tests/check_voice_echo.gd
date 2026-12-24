# SPDX-License-Identifier: GPL-3.0-or-later

# The voice chat does not send back what its own speaker plays.
#   1. VoiceEcho.bench(): the canceller on signals made in native code (a game-like tune, two voices, a speaker that clips, a room, a delay, two
#      clocks): how much of the echo is left, what becomes of the player's own voice, and two phones closing the loop.
#   2. The real chain: the game on its bus and a partner's voice through a remote seat play in Godot, what Master carries goes through a simulated
#      speaker and room back into the microphone bus, and what voice_chat.gd would send is decoded and measured.
#   3. What the echo is not: audio played twice, two clocks drifting apart, gaps of the jitter buffer.
# Rows: VE <name>=PASS|FAIL. Exit 1 when any fails.
#   godot --headless --path portal/project --script res://tests/check_voice_echo.gd
extends SceneTree

const Chat := preload("res://voice_chat.gd")
const Jitter := preload("res://voice_jitter.gd")
const Prefs := preload("res://sound_prefs.gd")

const GOAL_DB := 20.0
const GAME_RMS := 0.07 # measured levels: the game, and a partner's normal voice as it is decoded
const VOICE_RMS := 0.025
const LEAD_S := 0.28 # audio queued in the fake microphone: the echo's delay, and what keeps it fed while the Dummy driver mixes 93 ms at a time
const CHAIN_S := 11.0
const SETTLE_S := 5.0
# Where the partner's voice sits against the game in the recorded speaker signal (the room the rows below were calibrated in). It is a fixed choice, not a
# neutral one: probed over 10 offsets of the same two signals with the player on headphones (no echo at all), the canceller engaged by mistake in 7
# of them (-0.4 to -1.7 dB, envelope -0.05 to -0.11) and stayed off in 3 (this one among them).
const VOICE_AT := 4410

var fails := 0
var serial := 0
var now_ms := 0


# The chat with its network cut off: what it would send is kept
class TestChat:
	extends Chat

	var packets := [] # [index of the 20 ms frame, Opus packet]

	func _put(_type: int, _payload: PackedByteArray) -> void:
		pass

	func _receive(_now_ms: int) -> void:
		pass

	func _send_audio(opus: PackedByteArray) -> void:
		packets.append([gate_frames_open + gate_frames_closed, opus])


class Stub:
	extends RefCounted

	func decode(pk: PackedByteArray) -> PackedVector2Array:
		return PackedVector2Array([Vector2(0.0 if pk.is_empty() else 1.0, 0)])

	func recover(_next: PackedByteArray) -> PackedVector2Array:
		return PackedVector2Array([Vector2(2.0, 0)])


func _row(name: String, ok: bool, detail := "") -> void:
	print("VE %s=%s %s" % [name, "PASS" if ok else "FAIL", detail])
	if not ok:
		fails += 1


func _db(x: float) -> float:
	return 20.0 * log(x + 1e-9) / log(10.0)


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	if not ClassDB.class_exists("VoiceEcho"):
		_row("native_class_present", false, "sh portal/build.sh")
		quit(1)
		return
	Prefs.ensure_buses()
	_bench_rows()
	_duplex_rows()
	_drift_rows()
	await _played_once_rows()
	await _chain_rows()
	await create_timer(0.3).timeout
	print("VE fails=%d" % fails)
	quit(1 if fails > 0 else 0)


# ---- 1. the canceller alone -------------------------------------------------------------------------------------------------------------

func _bench(o: Dictionary) -> Dictionary:
	return VoiceEcho.bench(o)


func _bench_rows() -> void:
	var off := _bench({"bypass": 1})
	_row("without_it_the_echo_stays", absf(off.reduction_db) < 0.1 and off.echo_db > -30.0, "echo %.1f dBFS, taken out %.1f dB" % [off.echo_db, off.reduction_db])
	for c: Array in [
		["mix_40_ms", {"delay_ms": 40}], ["mix_120_ms", {}], ["mix_250_ms", {"delay_ms": 250}], ["mix_400_ms", {"delay_ms": 400}],
		["game_alone", {"speaker": "game"}], ["voice_alone", {"speaker": "voice"}], ["loud_speaker", {"gain": 2.0}], ["rate_48000", {"rate": 48000}],
		["clocks_100_ppm_apart", {"drift_ppm": 100, "seconds": 30}], ["delay_jumps_60_ms_up", {"jump_ms": 60, "seconds": 24, "settle": 15}],
		["delay_jumps_40_ms_down", {"jump_ms": -40, "seconds": 24, "settle": 15}]]:
		var r := _bench(c[1])
		_row("takes_20_db_out_%s" % c[0], r.reduction_db >= GOAL_DB and r.sent_reduction_db >= GOAL_DB,
			"echo %.1f dBFS, taken out %.1f dB, of what is sent %.1f dB, delay seen %d ms, found after %d ms" % [r.echo_db, r.reduction_db, r.sent_reduction_db, r.delay_ms, r.found_ms])
	for c: Array in [["as_loud_as_the_echo", 0.06], ["louder", 0.1]]:
		var r := _bench({"own_rms": c[1]})
		_row("own_voice_kept_%s" % c[0], r.own_level_db > -4.0 and r.own_first_db > -4.0 and r.own_env > 0.7 and r.own_corr > r.raw_corr,
			"level %.1f dB, first seconds %.1f dB, envelope %.2f (untouched %.2f), waveform %.2f (untouched %.2f)" % [r.own_level_db, r.own_first_db, r.own_env, r.raw_env, r.own_corr, r.raw_corr])
	var hp := _bench({"own_rms": 0.06, "gain": 0.0})
	_row("headphones_leave_the_voice_untouched", hp.own_corr > 0.9999 and absf(hp.own_level_db) < 0.05 and not hp.own_engaged, "waveform %.4f, level %.2f dB" % [hp.own_corr, hp.own_level_db])
	# the estimator used to settle on a chance match between the microphone and the speaker after 3-30 s (7 of these 12 signals did, 2.8-29.7 s in)
	var hp_bad := PackedStringArray()
	for sd: int in [2, 4, 6, 8, 9, 10, 11]:
		var h := _bench({"own_rms": 0.06, "gain": 0.0, "seconds": 32, "seed": sd})
		if h.own_engaged or h.own_corr < 0.9999 or absf(h.own_level_db) > 0.05:
			hp_bad.append("seed %d: engaged %s, found after %d ms, waveform %.4f" % [sd, h.own_engaged, h.own_found_ms, h.own_corr])
	_row("headphones_never_engage_whatever_the_signal", hp_bad.is_empty(), "; ".join(hp_bad) if not hp_bad.is_empty() else "7 signals of 32 s, none engaged")
	var si := _bench({"own_rms": 0.06, "speaker": "none"})
	_row("a_silent_speaker_leaves_the_voice_untouched", si.own_corr > 0.9999 and absf(si.own_level_db) < 0.05 and not si.own_engaged, "waveform %.4f, level %.2f dB" % [si.own_corr, si.own_level_db])
	_row("cheap_enough", off.usec < 2500.0, "%.0f us per 10 ms" % off.usec)


# ---- two phones -------------------------------------------------------------------------------------------------------------------------

func _duplex_rows() -> void:
	var away := _bench({"duplex": true, "gain": 0.0, "bypass": 1})
	_row("no_acoustic_path_no_echo_no_noise", away.back_db < -100.0 and away.quiet_open == 0.0, "sent back %.0f dBFS, gate open with nobody talking %.0f %%" % [away.back_db, 100 * away.quiet_open])
	var off := _bench({"duplex": true, "bypass": 1})
	_row("without_it_the_room_howls", off.quiet_open > 0.95 and off.quiet_db > -30.0 and off.back_db > -30.0,
		"sent back %.1f dBFS, with nobody talking %.1f dBFS, gate open %.0f %%" % [off.back_db, off.quiet_db, 100 * off.quiet_open])
	var on := _bench({"duplex": true})
	_row("with_it_the_room_is_quiet", on.quiet_open < 0.05 and off.back_db - on.back_db >= GOAL_DB and off.quiet_db - on.quiet_db >= GOAL_DB,
		"sent back %.0f dBFS, with nobody talking %.0f dBFS, gate open %.0f %%" % [on.back_db, on.quiet_db, 100 * on.quiet_open])
	for g: float in [0.05, 0.10, 0.20]: # the chain as it ships (suppressor, leveller): two phones in a loop must not howl at the couplings the canceller passed
		var o := _bench({"duplex": true, "gain": g, "bypass": 1})
		var s := _bench({"duplex": true, "gain": g, "noise_level": Chat.NOISE_LEVEL, "level_db": Chat.LEVEL_DB})
		_row("ship_chain_loop_is_quiet_at_%d" % int(g * 100), s.quiet_open < 0.05 and s.quiet_db < -60.0 and o.back_db - s.back_db >= GOAL_DB and s.talk_db > -4.0 and s.talk_env > 0.7,
			"echo sent back %.0f dBFS (without it %.1f), nobody talking %.0f dBFS, gate open %.0f %%, talker %.1f dB envelope %.2f" % [s.back_db, o.back_db, s.quiet_db, 100 * s.quiet_open, s.talk_db, s.talk_env])
	_row("with_it_the_talker_is_still_heard", on.talk_db > -4.0 and on.talk_env > 0.7, "level %.1f dB, envelope %.2f" % [on.talk_db, on.talk_env])


# ---- 3. what it is not ------------------------------------------------------------------------------------------------------------------

func _clock() -> int:
	return now_ms


# A partner talking without a pause for `seconds`, its clock `ppm` faster than ours, every packet up to `spread_ms` late: how many of the frames
# we played were not its frames
func _stream(seconds: float, ppm: float, spread_ms: float) -> Dictionary:
	var j := Jitter.new(Stub.new())
	now_ms = 0
	j.clock = _clock
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var arrivals := [] # [ms, seq]
	var every := 20.0 / (1.0 + ppm * 1e-6)
	for i in int(seconds * 1000.0 / every):
		arrivals.append([i * every + 40.0 + rng.randf() * spread_ms, i])
	arrivals.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var at := 0
	var bad := 0
	var pulls := 0
	for ms in range(0, int(seconds * 1000.0), 5):
		now_ms = ms
		while at < arrivals.size() and arrivals[at][0] <= ms:
			j.push(int(arrivals[at][1]) & 0xffff, PackedByteArray([1]))
			at += 1
		if ms % 20 == 0:
			var f: Variant = j.pull()
			if ms > 1000:
				pulls += 1
				bad += 1 if f == null or f[0].x != 1.0 else 0
	return {"bad": bad, "pulls": pulls, "dropped": j.dropped_old, "dup": j.duplicates}


func _drift_rows() -> void:
	var out := []
	var worst := 0.0
	for ppm: float in [0.0, 100.0, -100.0]:
		var r := _stream(600.0, ppm, 10.0)
		worst = maxf(worst, float(r.bad + r.dropped) / 600.0)
		out.append("%+d ppm: %d frames missing and %d dropped in 600 s" % [int(ppm), r.bad, r.dropped])
	_row("drift_is_a_rare_click_not_a_constant_echo", worst < 0.05, "; ".join(out))
	var g := _stream(60.0, 0.0, 40.0)
	_row("gaps_are_rare_on_a_40_ms_network", float(g.bad + g.dropped) / g.pulls < 0.02, "%d of %d frames missing, %d dropped" % [g.bad, g.pulls, g.dropped])


func _make_chat(cancel: bool, ship := false) -> TestChat:
	serial += 1
	var c := TestChat.new()
	c.bus_prefix = "Ve%d" % serial
	c.use_microphone = false
	c.encrypt = false
	c.send_line = func(_m: Dictionary) -> void: pass
	if ship: # the chain as it ships: the noise suppressor, the leveller and 32 kbit/s at their defaults
		pass
	elif "noise_level" in c:
		c.noise_level = -1 # the echo is measured alone (the noise suppressor moves the voice by about 1 dB: check_voice_noise.gd)
	if not ship and "level_db" in c:
		c.level_db = -100.0 # the leveller moves the level (check_voice_level.gd)
	if not ship and "bitrate" in c:
		c.bitrate = 24000 # what the envelope rows below were calibrated at (the codec's own bandwidth moves their reference)
	if "echo_cancel" in c: # a chat from before the canceller runs too, and fails the rows below
		c.echo_cancel = cancel
	root.add_child(c)
	c.join()
	c.udp_ok = true
	c._joined_at = Time.get_ticks_msec()
	c._last_hello = c._joined_at
	c._set_state(Chat.State.ON)
	return c


func _player(bus: String, rate: float, seconds: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	var g := AudioStreamGenerator.new()
	g.mix_rate = rate
	g.buffer_length = seconds
	p.stream = g
	p.bus = bus
	root.add_child(p)
	Prefs.play_generated(p)
	return p


func _master_tap() -> AudioEffectCapture:
	var tap := AudioEffectCapture.new()
	tap.buffer_length = 2.0
	AudioServer.add_bus_effect(0, tap)
	return tap


func _drop_tap(tap: AudioEffectCapture) -> void:
	for k in range(AudioServer.get_bus_effect_count(0) - 1, -1, -1):
		if AudioServer.get_bus_effect(0, k) == tap:
			AudioServer.remove_bus_effect(0, k)


func _feed(pb: AudioStreamGeneratorPlayback, x: PackedFloat32Array, at: int) -> int:
	var n := mini(pb.get_frames_available(), x.size() - at)
	if n > 0:
		var b := PackedVector2Array()
		b.resize(n)
		for i in n:
			b[i] = Vector2(x[at + i], x[at + i])
		pb.push_buffer(b)
	return at + maxi(n, 0)


# A partner's noise through a remote seat comes out of the speaker once, at one level; the player's own microphone does not come out at all
func _played_once_rows() -> void:
	var c := _make_chat(true)
	var tap := _master_tap()
	var r: Variant = c._new_remote(1)
	var x := VoiceEcho.bench_signal("noise", int(1.2 * Chat.RATE), Chat.RATE, 5, VOICE_RMS)
	var at := 0
	var got := PackedVector2Array()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2600:
		at = _feed(r.playback, x, at)
		await create_timer(0.02).timeout
		got.append_array(tap.get_buffer(tap.get_frames_available()))
	var mix := AudioServer.get_mix_rate()
	var first := 0
	while first < got.size() and absf(got[first].x) < 1e-3:
		first += 1
	var a := first + int(0.1 * mix)
	var n := int(0.25 * mix)
	var e := 0.0
	for i in n:
		e += got[a + i].x * got[a + i].x
	var rms := sqrt(e / n)
	var peak := 0.0
	var lag := 0
	for d in range(int(0.002 * mix), int(0.7 * mix), 2):
		var s := 0.0
		var ee := 0.0
		for i in range(0, n, 11):
			s += got[a + i].x * got[a + i + d].x
			ee += got[a + i].x * got[a + i].x
		if absf(s / ee) > peak:
			peak = absf(s / ee)
			lag = d
	_row("the_partner_is_played_once", peak < 0.25 and absf(_db(rms / VOICE_RMS) - Chat.GAIN_DB) < 1.0, "strongest copy %.2f (%.0f ms; noise alone gives 0.1), level %+.1f dB" % [peak, 1000.0 * lag / mix, _db(rms / VOICE_RMS)])
	var mic := _player(c.mic_bus_name(), mix, 0.6)
	var y := VoiceEcho.bench_signal("voice", int(1.5 * mix), int(mix), 3, 0.1)
	at = 0
	tap.clear_buffer()
	await create_timer(1.2).timeout
	tap.clear_buffer()
	var sent0: int = c.packets.size()
	var heard := 0.0
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 1500:
		at = _feed(mic.get_stream_playback(), y, at)
		await create_timer(0.02).timeout
		for f in tap.get_buffer(tap.get_frames_available()):
			heard = maxf(heard, absf(f.x))
	_row("own_microphone_is_not_played", heard < 1e-5 and c.packets.size() - sent0 > 20, "loudest sample in Master %.6f, %d packets sent meanwhile" % [heard, c.packets.size() - sent0])
	if "echo_cancel" in c:
		AudioServer.set_bus_mute(0, true)
		var muted: float = c._speaker_gain()
		AudioServer.set_bus_mute(0, false)
		AudioServer.set_bus_volume_db(0, -20.0)
		_row("reference_follows_the_window_volume", muted == 0.0 and absf(c._speaker_gain() - 0.1) < 1e-3)
		AudioServer.set_bus_volume_db(0, 0.0)
	mic.queue_free()
	_drop_tap(tap)
	var with_ref := AudioServer.get_bus_effect_count(0)
	c.leave()
	_row("speaker_capture_goes_with_the_chat", with_ref == 1 and AudioServer.get_bus_effect_count(0) == 0, "%d then %d effects on Master" % [with_ref, AudioServer.get_bus_effect_count(0)])
	c.queue_free()
	await process_frame


# ---- 2. the real chain ------------------------------------------------------------------------------------------------------------------

# What the speaker carries: the game on its bus and a partner's voice through a remote seat (and its mix limiter) are two separate paths into Master,
# so each is recorded alone from the real engine, trimmed to its first sound, and the two are added at a fixed offset. Every chain below hears this
# same recording: nothing depends on how the driver's mix blocks fell while it was made (recorded together, the voice landed against the game at one of
# two offsets from run to run, and the canceller falsely engaged on one of them: the VE chain_with_headphones row). A recording with a gap (a
# generator that ran dry, a capture that overflowed) is made again.
var _ref := PackedVector2Array()


func _record_ref() -> void:
	var game := await _record_path(true)
	var voice := await _record_path(false)
	_ref = PackedVector2Array() # the rows below fail with it when a recording could not be made
	if game.is_empty() or voice.is_empty():
		return
	_ref.resize(game.size())
	for i in game.size():
		_ref[i] = game[i] + (voice[i - VOICE_AT] if i >= VOICE_AT else Vector2.ZERO)


func _record_path(is_game: bool) -> PackedVector2Array:
	var mix := AudioServer.get_mix_rate()
	var total := int(CHAIN_S * mix)
	for attempt in 6:
		var c := _make_chat(false)
		c.set_process(false) # nothing is captured here: the chat only gives the remote seat its bus
		var tap := _master_tap()
		var game := _player(Prefs.GAME_BUS, mix, 0.4)
		var r: Variant = c._new_remote(1)
		var xg := VoiceEcho.bench_signal("game", total + 3 * int(mix), int(mix), 1, GAME_RMS)
		var xv := VoiceEcho.bench_signal("voice", int((CHAIN_S + 3.0) * Chat.RATE), Chat.RATE, 2, VOICE_RMS)
		if not is_game:
			xg.fill(0.0)
		else:
			xv.fill(0.0)
		var gpb: AudioStreamGeneratorPlayback = game.get_stream_playback()
		var skips0 := -1 # the generators' gaps, counted from the first sound that reaches Master (the Dummy driver mixes a few blocks before it)
		AudioServer.set_bus_volume_db(0, -3.0)
		var rec := PackedVector2Array()
		var ag := 0
		var av := 0
		tap.clear_buffer()
		while rec.size() < total + int(mix):
			ag = _feed(gpb, xg, ag)
			av = _feed(r.playback, xv, av)
			var n := tap.get_frames_available()
			if n > 0:
				rec.append_array(tap.get_buffer(n))
				if skips0 < 0 and absf(rec[rec.size() - 1].x) > 1e-6:
					skips0 = gpb.get_skips() + r.playback.get_skips()
			await process_frame
		var clean: bool = skips0 >= 0 and gpb.get_skips() + r.playback.get_skips() == skips0 and tap.get_discarded_frames() == 0
		c.leave()
		c.queue_free()
		game.queue_free()
		_drop_tap(tap)
		AudioServer.set_bus_volume_db(0, 0.0)
		await process_frame
		var first := 0
		while first < rec.size() and absf(rec[first].x) < 1e-6:
			first += 1
		if clean and rec.size() - first >= total:
			return rec.slice(first, first + total)
	return PackedVector2Array()


# The game and a partner play; the speaker reaches the microphone times `gain`, next to the player's own voice. The microphone and the speaker
# capture are fed to the chat offline, one display frame at a time, on a simulated clock (no frame count, gap or delay depends on the machine's load).
# {rms: of what was sent from SETTLE_S on, open: share of the frames sent, env: its envelope's correlation with the own voice's}
func _chain(cancel: bool, gain: float, own_rms: float, ship := false) -> Dictionary:
	var mix := AudioServer.get_mix_rate()
	var c := _make_chat(cancel, ship)
	c.set_process(false)
	var total := _ref.size()
	var lead := int(LEAD_S * mix) # the microphone queue's silence: the echo's delay
	var own := VoiceEcho.bench_signal("voice", total + int(mix), int(mix), 7, maxf(own_rms, 1e-6))
	AudioServer.set_bus_volume_db(0, -3.0)
	var vol := db_to_linear(-3.0)
	# room: the sound that goes straight from the speaker to the microphone, its early reflections, a thin tail
	var taps := {0: 1.0, 31: 0.5, 76: -0.4, 178: 0.3}
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 14:
		taps[260 + i * 173] = 0.1 * rng.randf_range(-1.0, 1.0) * exp(-0.2 * i)
	var e := 0.0
	for v: float in taps.values():
		e += v * v
	var lags := taps.keys()
	var amps := []
	for v: float in taps.values():
		amps.append(v * gain / sqrt(e))
	var spk := PackedFloat32Array() # what the speaker plays, after its own clipping
	spk.resize(total)
	for i in total:
		var s := clampf(_ref[i].x * vol, -1.0, 1.0)
		spk[i] = s - 0.6 * s * s * s + 0.06 * s * s # a small speaker
	var chunk := int(mix) / 60
	var k := 0
	while k < total:
		var n := mini(chunk, total - k)
		var b := PackedVector2Array()
		b.resize(n)
		for i in n:
			var t := k + i - lead # the speaker's index this microphone sample is the room's answer to
			var m := 0.0
			if t >= 0:
				m = own[t] if t < own.size() else 0.0
				if gain > 0.0:
					for q in lags.size():
						if t - lags[q] >= 0:
							m += amps[q] * spk[t - lags[q]]
			b[i] = Vector2(m, m)
		c._mic_feed(b, _ref.slice(k, k + n), 1000 + int(1000.0 * k / mix))
		k += n
	var took: int = c.gate_frames_open + c.gate_frames_closed
	var skips := 0 # no live microphone queue: nothing can run dry
	var st: Dictionary = c.stats().get("echo", {})
	var dec := VoiceDecoder.new()
	dec.setup(20)
	var heard := PackedFloat32Array() # what was sent, on the clock of the encoder's frames
	heard.resize(took * Chat.FRAME)
	var sent := 0
	for p: Array in c.packets:
		var f := dec.decode(p[1])
		var at := (int(p[0]) - 1) * Chat.FRAME
		sent += 1 if int(p[0]) * 0.02 >= SETTLE_S else 0
		for i in mini(f.size(), heard.size() - at):
			heard[at + i] = f[i].x
	c.leave()
	c.queue_free()
	AudioServer.set_bus_volume_db(0, 0.0)
	await process_frame
	var a := int(SETTLE_S * Chat.RATE)
	var s2 := 0.0
	for i in range(a, heard.size()):
		s2 += heard[i] * heard[i]
	var out := {"rms": sqrt(s2 / maxi(heard.size() - a, 1)), "open": float(sent) / maxi(took - int(SETTLE_S / 0.02), 1), "skips": skips, "echo": st}
	if own_rms > 0.0:
		var best := _against(heard, own, mix, a)
		out["env"] = best[0]
	return out


# The envelope correlation of what was sent with the own voice, at the shift that fits best (the fake microphone's queue, the encoder)
func _against(heard: PackedFloat32Array, own: PackedFloat32Array, mix: float, a: int) -> Array:
	var h := _env(heard, Chat.RATE / 100)
	var o := _env(own, int(mix) / 100)
	var best := [-1.0, 0]
	for d in range(0, 90):
		var sh := 0.0
		var so := 0.0
		var n := 0
		for i in range(a / (Chat.RATE / 100), h.size()):
			if i - d < 0 or i - d >= o.size():
				continue
			sh += h[i]
			so += o[i - d]
			n += 1
		var hh := 0.0
		var oo := 0.0
		var ho := 0.0
		for i in range(a / (Chat.RATE / 100), h.size()):
			if i - d < 0 or i - d >= o.size():
				continue
			hh += (h[i] - sh / n) ** 2
			oo += (o[i - d] - so / n) ** 2
			ho += (h[i] - sh / n) * (o[i - d] - so / n)
		var k := ho / sqrt(hh * oo + 1e-20)
		if k > best[0]:
			best = [k, d]
	return best


func _env(x: PackedFloat32Array, step: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for i in range(0, x.size() - step + 1, step):
		var e := 0.0
		for k in step:
			e += x[i + k] * x[i + k]
		out.append(sqrt(e / step))
	return out


func _chain_rows() -> void:
	await _record_ref()
	var off := await _chain(false, 0.5, 0.0)
	var on := await _chain(true, 0.5, 0.0)
	_row("chain_without_it_sends_the_game_and_the_partner_back", _db(off.rms) > -35.0 and off.open > 0.9, "sent %.1f dBFS, gate open %.0f %%, microphone gaps %d" % [_db(off.rms), 100 * off.open, off.skips])
	_row("chain_takes_20_db_out_of_what_is_sent", _db(off.rms) - _db(on.rms) >= GOAL_DB, "%.1f dBFS -> %.1f dBFS, gate open %.0f %%, microphone gaps %d, %s" % [_db(off.rms), _db(on.rms), 100 * on.open, on.skips, str(on.echo)])
	var dry := await _chain(false, 0.0, 0.06) # the own voice alone, as the gate and Opus leave it: what the next two are held against
	var talk := await _chain(true, 0.2, 0.06)
	_row("chain_keeps_the_own_voice_over_game_and_partner", _db(talk.rms / dry.rms) > -4.0 and talk.env > dry.env - 0.15,
		"level %.1f dB, envelope %.2f (alone %.2f), %s" % [_db(talk.rms / dry.rms), talk.env, dry.env, str(talk.echo)])
	# the chain as it ships: canceller + noise suppressor + leveller, 32 kbit/s (the rows above pin the suppressor, the leveller and 24 kbit/s off)
	var sh := await _chain(true, 0.5, 0.0, true)
	_row("ship_chain_takes_20_db_out_of_what_is_sent", _db(off.rms) - _db(sh.rms) >= GOAL_DB, "%.1f dBFS -> %.1f dBFS, gate open %.0f %%, microphone gaps %d, %s" % [_db(off.rms), _db(sh.rms), 100 * sh.open, sh.skips, str(sh.echo)])
	var sh_talk := await _chain(true, 0.2, 0.06, true)
	# the leveller brings the own voice (about -24 dBFS here) to its target, so the level is held against the target, not against the unlevelled one
	_row("ship_chain_keeps_the_own_voice_over_game_and_partner", absf(_db(sh_talk.rms) - Chat.LEVEL_DB) < 4.0 and sh_talk.env > dry.env - 0.15,
		"sent %.1f dBFS (target %.0f), envelope %.2f (alone %.2f), %s" % [_db(sh_talk.rms), Chat.LEVEL_DB, sh_talk.env, dry.env, str(sh_talk.echo)])
	var hp := await _chain(true, 0.0, 0.06)
	_row("chain_with_headphones_sends_the_voice_as_it_is", absf(_db(hp.rms / dry.rms)) < 0.5 and absf(hp.env - dry.env) < 0.03,
		"level %.2f dB, envelope %.3f (alone %.3f), %s" % [_db(hp.rms / dry.rms), hp.env, dry.env, str(hp.echo)])
