# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Chat := preload("res://voice_chat.gd")
const Prefs := preload("res://sound_prefs.gd")

const GAME_RMS := 0.078 # the game's loudest measured stretch (check_voice_loudness.gd): the bar a quiet voice must beat
const STRETCHES := 8
const ON_S := 1.0
const OFF_S := 1.2 # more than the leveller's 250 ms hold and the codec's delay
const LEAD_S := 0.3
const FLOOR_DB := -70.0
const ROOM_DB := -55.0
const TARGET := Chat.LEVEL_DB

var fails := 0
var serial := 0
var mix := 44100.0


class TestChat:
	extends Chat

	var packets := []

	func _put(_type: int, _payload: PackedByteArray) -> void:
		pass

	func _receive(_now_ms: int) -> void:
		pass

	func _send_audio(opus: PackedByteArray) -> void:
		packets.append([gate_frames_open + gate_frames_closed - _pre_back, opus])


func _row(name: String, ok: bool, detail := "") -> void:
	print("VL %s=%s %s" % [name, "PASS" if ok else "FAIL", detail])
	if not ok:
		fails += 1


func _db(x: float) -> float:
	return 20.0 * log(maxf(x, 1e-9)) / log(10.0)


func _rms(x: PackedFloat32Array, a: int, b: int) -> float:
	a = clampi(a, 0, x.size())
	b = clampi(b, 0, x.size())
	var e := 0.0
	for i in range(a, b):
		e += x[i] * x[i]
	return sqrt(e / maxi(b - a, 1))


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	if not ClassDB.class_exists("VoiceEcho") or not ClassDB.class_exists("VoiceEcho") or not VoiceEcho.new().has_method("set_level_target"):
		_row("native_leveller_present", false, "sh portal/build.sh")
		quit(1)
		return
	mix = AudioServer.get_mix_rate()
	Prefs.ensure_buses()
	_native_rows()
	await _chain_rows()
	quit(1 if fails > 0 else 0)


# ---- 1. the leveller alone -----------------------------------------------------------------------------------------------------------------

# Speech-like tone (300 Hz, loud 50 ms of every 500 and a quarter of that between: crest factor of speech) at the given RMS, as stereo capture frames
func _tone(rms: float, seconds: float, rate: int) -> PackedVector2Array:
	var x := PackedVector2Array()
	x.resize(int(seconds * rate))
	for i in x.size():
		var t := float(i) / rate
		var env := 1.0 if fmod(t, 0.5) < 0.05 else 0.25
		var v := rms / 0.2795 * env * sin(TAU * 300.0 * t)
		x[i] = Vector2(v, v)
	return x


func _native_rows() -> void:
	var rate := 48000
	var zero := PackedVector2Array()
	for c: Array in [["quiet", 0.008], ["normal", 0.025], ["loud", 0.08]]:
		var e := VoiceEcho.new()
		e.setup(rate)
		e.set_level_target(TARGET)
		var x := _tone(c[1], 8.0, rate)
		zero.resize(x.size())
		var y := e.process(x, zero, 1.0)
		var tail := y.size() - 3 * rate
		var out := _rms(y, tail, y.size())
		var peak := 0.0
		var clipped := 0
		for i in y.size():
			peak = maxf(peak, absf(y[i]))
			clipped += 1 if absf(y[i]) >= 0.98 else 0
		# distortion: the output against the input as the echo stage delays it (430 samples), by correlation over the last 3 s
		var corr := 0.0
		for lag in range(425, 436):
			var sxy := 0.0
			var sxx := 0.0
			var syy := 0.0
			for i in range(tail, y.size()):
				var xi := x[i - lag].x
				sxy += xi * y[i]
				sxx += xi * xi
				syy += y[i] * y[i]
			corr = maxf(corr, sxy / sqrt(sxx * syy + 1e-20))
		_row("native_%s_reaches_the_target" % c[0], absf(_db(out) - TARGET) < 1.5, "%.1f dBFS from %.1f, target %.0f, gain %.1f dB" % [_db(out), _db(c[1]), TARGET, e.get_level_gain_db()])
		_row("native_%s_tone_kept_no_clipping" % c[0], clipped == 0 and peak <= 0.18 + 0.01 and corr > 0.999, "peak %.3f, correlation %.5f" % [peak, corr])
	var e2 := VoiceEcho.new()
	e2.setup(rate)
	e2.set_level_target(TARGET)
	var s2 := PackedVector2Array()
	s2.resize(8 * rate)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for i in s2.size():
		var v := rng.randfn(0.0, 0.0005) # -66 dBFS: a microphone's own hiss
		s2[i] = Vector2(v, v)
	zero.resize(s2.size())
	var y2 := e2.process(s2, zero, 1.0)
	_row("native_silence_and_hiss_are_not_raised", absf(_db(_rms(y2, rate, y2.size())) - _db(0.0005)) < 0.5 and e2.get_level_gain_db() == 0.0,
		"%.1f dBFS from %.1f, gain %.1f dB" % [_db(_rms(y2, rate, y2.size())), _db(0.0005), e2.get_level_gain_db()])


# ---- 2. the real chain ---------------------------------------------------------------------------------------------------------------------

# [name, speech dBFS RMS, room dBFS, leveller on, receiver volume]
func _cases() -> Array:
	return [
		["quiet", -42.0, FLOOR_DB, true], ["normal", -32.0, FLOOR_DB, true], ["loud", -22.0, FLOOR_DB, true],
		["quiet_off", -42.0, FLOOR_DB, false],
		["quiet_room", -42.0, ROOM_DB, true], ["quiet_room_off", -42.0, ROOM_DB, false],
		["normal_room", -32.0, ROOM_DB, true], ["normal_room_off", -32.0, ROOM_DB, false],
	]


# [receiver name, sender case, volume]
func _receivers() -> Array:
	return [["quiet", "quiet", 1.0], ["normal", "normal", 1.0], ["loud", "loud", 1.0], ["quiet_off", "quiet_off", 1.0],
		["normal_half", "normal", 0.5], ["normal_double", "normal", 2.0], ["loud_double", "loud", 2.0], ["normal_zero", "normal", 0.0]]


# The words: the voice of the bench in STRETCHES pieces of ON_S, each levelled to `db` (RMS over the piece), with OFF_S of nothing between
func _talk(db: float) -> PackedFloat32Array:
	var rate := int(mix)
	var total := int((LEAD_S + 0.5 + STRETCHES * (ON_S + OFF_S) + 0.5) * rate)
	var src := VoiceEcho.bench_signal("voice", total, rate, 2, 0.05)
	var x := PackedFloat32Array()
	x.resize(total)
	var pos := int((LEAD_S + 0.5) * rate)
	for k in STRETCHES:
		var a := pos + int(k * (ON_S + OFF_S) * rate)
		var b := a + int(ON_S * rate)
		var from := int(k * 0.37 * rate) # other bits of the same voice, so the stretches differ a little
		var piece := src.slice(from, from + (b - a))
		var kk := db_to_linear(db) / maxf(_rms(piece, 0, piece.size()), 1e-9)
		for i in piece.size():
			x[a + i] = piece[i] * kk
	return x


func _stretch(k: int) -> Vector2i: # [start, end) in samples at the mix rate, on the microphone's clock
	var rate := int(mix)
	var a := int((LEAD_S + 0.5) * rate) + int(k * (ON_S + OFF_S) * rate)
	return Vector2i(a, a + int(ON_S * rate))


func _make_chat(level_on: bool) -> TestChat:
	serial += 1
	var c := TestChat.new()
	c.bus_prefix = "Vl%d" % serial
	c.use_microphone = false
	c.encrypt = false
	c.send_line = func(_m: Dictionary) -> void: pass
	c.gate_db = -200.0 # held open: every frame is sent
	if not level_on:
		c.level_db = -100.0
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


func _noise(n: int, db: float, seed: int) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var x := PackedFloat32Array()
	x.resize(n)
	for i in n:
		x[i] = rng.randfn(0.0, db_to_linear(db))
	return x


func _chain_rows() -> void:
	var rate := int(mix)
	var runs := {}
	for c: Array in _cases():
		var voice := _talk(c[1])
		var nz := _noise(voice.size(), c[2], 5)
		var feed := PackedVector2Array()
		feed.resize(voice.size())
		for i in voice.size():
			feed[i] = Vector2(voice[i] + nz[i], voice[i] + nz[i])
		runs[c[0]] = {"case": c, "feed": feed, "at": 0}
	for k: String in runs:
		var r: Dictionary = runs[k]
		r.chat = _make_chat(r.case[3])
		r.mic = _player(r.chat.mic_bus_name(), mix, 2.0)
		var silence := PackedVector2Array()
		silence.resize(int(LEAD_S * rate))
		r.mic.get_stream_playback().push_buffer(silence)
	var left := true
	while left:
		left = false
		for k: String in runs:
			var r: Dictionary = runs[k]
			var pb: AudioStreamGeneratorPlayback = r.mic.get_stream_playback()
			var feed: PackedVector2Array = r.feed
			var n := mini(pb.get_frames_available(), feed.size() - int(r.at))
			if n > 0:
				pb.push_buffer(feed.slice(r.at, r.at + n))
				r.at += n
			left = left or r.at < feed.size()
		await process_frame
	await create_timer(0.6).timeout
	for k: String in runs:
		var r: Dictionary = runs[k]
		r.heard = _decode(r.chat)
		r.gain = r.chat._echo.get_level_gain_db() if r.chat._echo != null else 0.0
		r.chat.leave()
		r.chat.queue_free()
		r.mic.queue_free()
	await process_frame
	_sender_rows(runs)
	await _receiver_rows(runs)


# What one chat sent, on the 48 kHz clock of its encoder frames, mono
func _decode(c: TestChat) -> PackedFloat32Array:
	var took := c.gate_frames_open + c.gate_frames_closed
	var dec := VoiceDecoder.new()
	dec.setup(20)
	var heard := PackedFloat32Array()
	heard.resize((took + 4) * Chat.FRAME)
	for p: Array in c.packets:
		var f := dec.decode(p[1])
		var at := (int(p[0]) - 1) * Chat.FRAME
		if at < 0:
			continue
		for i in mini(f.size(), heard.size() - at):
			heard[at + i] = f[i].x
	return heard


# RMS of the frames of 20 ms that carry speech (over `floor_db`), over the last `count` stretches. The decoded audio is on the 48 kHz clock; the
# microphone's stretches are on the mix rate's: the delay of the chain is far shorter than OFF_S, so the stretch's own 1 s plus a margin is searched.
func _speech_rms(x: PackedFloat32Array, count: int, floor_db: float) -> float:
	var e := 0.0
	var n := 0
	var a := int(_stretch(STRETCHES - count).x / mix * Chat.RATE)
	for i in range(a, x.size() - Chat.FRAME, Chat.FRAME):
		var r := _rms(x, i, i + Chat.FRAME)
		if _db(r) > floor_db:
			e += r * r
			n += 1
	return sqrt(e / maxi(n, 1))


func _stretch_rms(x: PackedFloat32Array, k: int, floor_db: float) -> float:
	var a := int(_stretch(k).x / mix * Chat.RATE) - int(0.05 * Chat.RATE)
	var b := a + int((ON_S + 0.4) * Chat.RATE)
	var e := 0.0
	var n := 0
	for i in range(a, b, Chat.FRAME):
		var r := _rms(x, i, i + Chat.FRAME)
		if _db(r) > floor_db:
			e += r * r
			n += 1
	return sqrt(e / maxi(n, 1))


# The noise between two words: after the hold and the codec's delay, before the next word
func _gap_rms(x: PackedFloat32Array, last_k: int) -> float:
	var a := int(_stretch(last_k).y / mix * Chat.RATE) + int(0.75 * Chat.RATE)
	return _rms(x, a, a + int(0.4 * Chat.RATE))


func _sender_rows(runs: Dictionary) -> void:
	for k: String in ["quiet", "normal", "loud"]:
		var h: PackedFloat32Array = runs[k].heard
		var s := _speech_rms(h, 4, -50.0)
		_row("sent_%s_voice_reaches_the_target" % k, absf(_db(s) - TARGET) < 3.0, "%.1f dBFS sent, target %.0f, gain %.1f dB, spoken %.0f dBFS" % [_db(s), TARGET, runs[k].gain, runs[k].case[1]])
		var lo := 1e9
		var hi := -1e9
		for j in range(STRETCHES - 4, STRETCHES):
			var d := _db(_stretch_rms(h, j, -50.0))
			lo = minf(lo, d)
			hi = maxf(hi, d)
		_row("sent_%s_voice_does_not_pump" % k, hi - lo < 3.0, "the last 4 stretches differ %.1f dB" % (hi - lo))
		_row("gain_%s_is_bounded" % k, runs[k].gain >= -10.01 and runs[k].gain <= 18.01, "%.1f dB" % runs[k].gain)
	var off: PackedFloat32Array = runs["quiet_off"].heard
	_row("without_the_leveller_the_quiet_voice_is_left_where_it_is", _db(_speech_rms(off, 4, -60.0)) < -38.0, "%.1f dBFS" % _db(_speech_rms(off, 4, -60.0)))
	for c: String in ["quiet_room", "normal_room"]:
		var on := _gap_rms(runs[c].heard, STRETCHES - 2)
		var of := _gap_rms(runs[c + "_off"].heard, STRETCHES - 2)
		_row("between_words_the_room_is_not_raised_%s" % c, _db(on) - _db(of) < 1.0, "with %.1f dBFS, without %.1f dBFS, speech sent %.1f dBFS" % [_db(on), _db(of), _db(_speech_rms(runs[c].heard, 4, -50.0))])


func _receiver_rows(runs: Dictionary) -> void:
	var rs := {}
	for q: Array in _receivers():
		var c := Chat.new()
		serial += 1
		c.bus_prefix = "Vr%d" % serial
		c.capture_output = true
		root.add_child(c)
		var r: Variant = c._new_remote(1)
		c.set_volume(1, q[2])
		var src: PackedFloat32Array = runs[q[1]].heard
		rs[q[0]] = {"chat": c, "remote": r, "src": src, "at": 0, "got": PackedVector2Array()}
	var left := true
	var guard := 0
	while left and guard < 2000:
		guard += 1
		left = false
		for k: String in rs:
			var r: Dictionary = rs[k]
			var src: PackedFloat32Array = r.src
			var room: int = r.remote.playback.get_frames_available()
			var n := mini(room, src.size() - int(r.at))
			if n > 0:
				var chunk := PackedVector2Array()
				chunk.resize(n)
				for i in n:
					chunk[i] = Vector2(src[r.at + i], src[r.at + i])
				r.remote.playback.push_buffer(chunk)
				r.at += n
			var m: int = r.chat.mix_capture.get_frames_available()
			if m > 0:
				r.got.append_array(r.chat.mix_capture.get_buffer(m))
			left = left or r.at < src.size() or m > 0
		await create_timer(0.02).timeout
	await create_timer(0.3).timeout
	for k: String in rs:
		var r: Dictionary = rs[k]
		var m: int = r.chat.mix_capture.get_frames_available()
		if m > 0:
			r.got.append_array(r.chat.mix_capture.get_buffer(m))
	var res := {}
	for k: String in rs:
		var r: Dictionary = rs[k]
		var got: PackedVector2Array = r.got
		# the speech-active level of the last 4 stretches (frames over -40 dBFS: the room is far under that) and the peak
		var mono := PackedFloat32Array()
		mono.resize(got.size())
		var peak := 0.0
		var clipped := 0
		for i in got.size():
			mono[i] = got[i].x
			peak = maxf(peak, absf(got[i].x))
			clipped += 1 if absf(got[i].x) >= 1.0 else 0
		var skip := int(float(got.size()) * 0.5)
		var e := 0.0
		var n := 0
		var fr := int(mix / 50.0)
		for i in range(skip, mono.size() - fr, fr):
			var rr := _rms(mono, i, i + fr)
			if _db(rr) > -40.0:
				e += rr * rr
				n += 1
		res[k] = {"rms": sqrt(e / maxi(n, 1)), "peak": peak, "clipped": clipped}
		r.chat.queue_free()
	await process_frame
	var q: Dictionary = res["quiet"]
	_row("quiet_voice_beats_the_game_at_factory_settings", q.rms >= GAME_RMS * 1.2 and q.clipped == 0, "voice %.4f (%.1f dBFS), game %.4f (%.1f dBFS)" % [q.rms, _db(q.rms), GAME_RMS, _db(GAME_RMS)])
	var qo: Dictionary = res["quiet_off"]
	_row("without_the_leveller_the_quiet_voice_is_under_the_game", qo.rms < GAME_RMS, "%.4f (%.1f dBFS)" % [qo.rms, _db(qo.rms)])
	var nrm: Dictionary = res["normal"]
	_row("normal_voice_beats_the_game", nrm.rms >= GAME_RMS * 1.4, "%.4f (%.1f dBFS)" % [nrm.rms, _db(nrm.rms)])
	for k: String in ["quiet", "normal", "loud"]:
		_row("%s_voice_is_not_clipped" % k, res[k].clipped == 0 and res[k].peak <= 0.905, "peak %.3f" % res[k].peak)
	_row("loud_voice_is_not_louder_than_the_normal_one_by_much", res["loud"].rms <= nrm.rms * 1.5, "loud %.4f normal %.4f" % [res["loud"].rms, nrm.rms])
	_row("player_volume_still_scales_50_percent", absf(res["normal_half"].rms / nrm.rms - 0.5) < 0.06, "x%.2f" % (res["normal_half"].rms / nrm.rms))
	var dbl: float = res["normal_double"].rms / nrm.rms
	_row("player_volume_still_scales_200_percent", dbl >= 1.6 and dbl <= 2.2 and res["normal_double"].clipped == 0, "x%.2f peak %.3f" % [res["normal_double"].rms / nrm.rms, res["normal_double"].peak])
	_row("loud_at_200_percent_never_clips", res["loud_double"].clipped == 0 and res["loud_double"].peak <= 0.905, "peak %.3f" % res["loud_double"].peak)
	_row("zero_percent_still_mutes", res["normal_zero"].peak < 1e-6, "peak %.8f" % res["normal_zero"].peak)
