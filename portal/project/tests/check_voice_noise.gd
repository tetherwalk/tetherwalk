# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Chat := preload("res://voice_chat.gd")
const Prefs := preload("res://sound_prefs.gd")

const KINDS := ["loud", "quiet", "soft"]
const WORDS := 12
const WORD_S := 0.45
const GAP_S := 1.05 # more than the gate's 300 ms hangover: the gate closes between words
const LEAD_S := 0.3 # silence queued in the fake microphone first, so its generator never runs dry
const VOICE_RMS := 0.025
const NOISE_DB := -47.0 # a quiet room, about 15 dB under a normal voice
const FLOOR_DB := -70.0 # a phone microphone is never silent: its own hiss, far under any room
const LOUD_NOISE_DB := -41.0 # a room above the voice gate's -45 dBFS: the "constant noise" that was sent

var fails := 0
var serial := 0
var mix := 44100.0
var ns_level := Chat.NOISE_LEVEL # the tuning runs pass another one after `--`
var gate_set := -45.0


class TestChat:
	extends Chat

	var packets := [] # [index of the 20 ms frame, Opus packet]

	func _put(_type: int, _payload: PackedByteArray) -> void:
		pass

	func _receive(_now_ms: int) -> void:
		pass

	func _send_audio(opus: PackedByteArray) -> void:
		packets.append([gate_frames_open + gate_frames_closed - _pre_back, opus])


func _row(name: String, ok: bool, detail := "") -> void:
	print("VN %s=%s %s" % [name, "PASS" if ok else "FAIL", detail])
	if not ok:
		fails += 1


func _db(x: float) -> float:
	return 20.0 * log(x + 1e-9) / log(10.0)


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	if not ClassDB.class_exists("VoiceEcho") or not ClassDB.class_has_method("VoiceEcho", "set_noise_level"):
		_row("native_class_present", false, "sh portal/build.sh")
		quit(1)
		return
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		ns_level = int(args[0])
	if args.size() > 1:
		gate_set = float(args[1])
	Prefs.ensure_buses()
	mix = AudioServer.get_mix_rate()
	_native_rows()
	await _chain_rows()
	_muted_row()
	await create_timer(0.3).timeout
	print("VN fails=%d" % fails)
	quit(1 if fails > 0 else 0)


func _rms(x: PackedFloat32Array, a: int, b: int) -> float:
	a = clampi(a, 0, x.size())
	b = clampi(b, 0, x.size())
	var e := 0.0
	for i in range(a, b):
		e += x[i] * x[i]
	return sqrt(e / maxi(b - a, 1))


func _leveled(x: PackedFloat32Array, to: float) -> PackedFloat32Array:
	var k := to / maxf(_rms(x, 0, x.size()), 1e-9)
	for i in x.size():
		x[i] *= k
	return x


# What the room adds: "hiss" (white), "fan" (low-passed noise with a 50 Hz hum and its harmonics), "babble" (four voices talking at once)
func _noise(kind: String, n: int, rate: int, level_db: float, seed: int) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var x := PackedFloat32Array()
	x.resize(n)
	if kind == "hiss":
		for i in n:
			x[i] = rng.randfn()
	elif kind == "fan":
		var lp := 0.0
		for i in n:
			lp += 0.02 * (rng.randfn() - lp)
			x[i] = 6.0 * lp + 0.5 * sin(TAU * 50.0 * i / rate) + 0.3 * sin(TAU * 100.0 * i / rate) + 0.15 * sin(TAU * 150.0 * i / rate)
	elif kind == "babble":
		for k in 4:
			var v := VoiceEcho.bench_signal("voice", n, rate, 20 + k, 1.0)
			for i in n:
				x[i] += v[i]
	return _leveled(x, db_to_linear(level_db))


# The words: the voice of the bench cut in WORD_S pieces that begin and end on speech, in three kinds in turn: "loud" (a normal word), "quiet" (6 dB
# down, fading in over 70 ms and out over 100 ms) and "soft" (a normal word led by 100 ms of a hissed consonant at -52 dBFS, as in "so" or "fine":
# under the gate's threshold). Returns {x, words: [[start, end, kind]]} at the mix rate
func _talk() -> Dictionary:
	var rate := int(mix)
	var total := int((LEAD_S + 0.5 + WORDS * (WORD_S + GAP_S) + 0.5) * rate)
	var src := VoiceEcho.bench_signal("voice", 2 * total, rate, 2, VOICE_RMS)
	var x := PackedFloat32Array()
	x.resize(total)
	var words := []
	var pos := int((LEAD_S + 0.5) * rate)
	var at := 0
	var len := int(WORD_S * rate)
	var w40 := int(0.04 * rate)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	while words.size() < WORDS and pos + len < total:
		while at + len < src.size() and not (_rms(src, at, at + len) > 0.8 * VOICE_RMS and _rms(src, at, at + w40) > 0.4 * VOICE_RMS and _rms(src, at + len - w40, at + len) > 0.4 * VOICE_RMS):
			at += rate / 200
		if at + len >= src.size():
			break
		var kind: String = ["loud", "quiet", "soft"][words.size() % 3]
		var start := pos
		var lead := 0
		if kind == "soft": # the consonant, then the word
			lead = int(0.1 * rate)
			var prev := 0.0
			var h := PackedFloat32Array()
			h.resize(lead)
			for i in lead:
				var z := rng.randfn()
				h[i] = z - prev
				prev = z
			_leveled(h, db_to_linear(-52.0))
			for i in lead:
				x[pos + i] = h[i] * minf(1.0, float(lead - i) / (0.005 * rate)) * minf(1.0, float(i) / (0.005 * rate))
		for i in len:
			var f := 1.0
			if kind == "quiet":
				f = 0.5 * minf(1.0, minf(float(i) / (0.07 * rate), float(len - i) / (0.1 * rate)))
			else:
				f = minf(1.0, minf(i, len - i) / (0.004 * rate))
			x[pos + lead + i] = src[at + i] * f
		words.append([start, pos + lead + len, kind])
		pos += lead + len + int(GAP_S * rate)
		at += len
	return {"x": x, "words": words}


# ---- 2. the suppressor alone ---------------------------------------------------------------------------------------------------------------

func _native_rows() -> void:
	var rate := 48000
	var e = ClassDB.instantiate("VoiceEcho")
	e.setup(rate)
	e.set_bypass(true)
	e.set_noise_level(-1)
	var n := 6 * rate
	var voice := VoiceEcho.bench_signal("voice", n, rate, 2, VOICE_RMS)
	var mic := PackedVector2Array()
	var ref := PackedVector2Array()
	mic.resize(n)
	ref.resize(n)
	for i in n:
		mic[i] = Vector2(voice[i], voice[i])
	var off := PackedFloat32Array()
	for s in range(0, n, 4800):
		off.append_array(e.process(mic.slice(s, s + 4800), ref.slice(s, s + 4800), 1.0))
	var e2 = ClassDB.instantiate("VoiceEcho")
	e2.setup(rate)
	e2.set_bypass(true)
	e2.set_noise_level(3)
	var on := PackedFloat32Array()
	for s in range(0, n, 4800):
		on.append_array(e2.process(mic.slice(s, s + 4800), ref.slice(s, s + 4800), 1.0))
	# the delay the suppressor adds: the shift at which its output best fits what the same chain gives with it off
	var best := -1e30
	var lag := 0
	for l in range(0, 960):
		var c := 0.0
		for i in range(rate, n - 2000, 5):
			c += on[i + l] * off[i]
		if c > best:
			best = c
			lag = l
	var ms := 1000.0 * lag / rate
	var us: float = e2.get_noise_usec_per_frame()
	_row("suppressor_adds_at_most_10_ms", ms <= 10.0, "%.1f ms (%d samples at 48 kHz)" % [ms, lag])
	_row("suppressor_cost_is_small", us < 200.0, "%.1f us per 10 ms frame on this machine (the whole chain with the echo canceller idle: %.1f)" % [us, e2.get_usec_per_frame()])


# ---- 1. the real chain ---------------------------------------------------------------------------------------------------------------------

func _make_chat(noise_level: int, gate_db: float) -> TestChat:
	serial += 1
	var c := TestChat.new()
	c.bus_prefix = "Vn%d" % serial
	c.use_microphone = false
	c.encrypt = false
	c.send_line = func(_m: Dictionary) -> void: pass
	c.noise_level = noise_level
	if "level_db" in c:
		c.level_db = -100.0 # the suppressor is measured alone (the leveller: check_voice_level.gd)
	c.gate_db = gate_db
	root.add_child(c)
	c.join()
	c.udp_ok = true
	c._joined_at = Time.get_ticks_msec()
	c._last_hello = c._joined_at
	c._set_state(Chat.State.ON)
	return c


# Muted means muted: nothing captured meanwhile is kept back to be sent when the mute goes off (the gate's pre-roll)
func _muted_row() -> void:
	var c := _make_chat(-1, -200.0)
	c.set_process(false)
	var n := mix / 2
	var tone := PackedVector2Array()
	tone.resize(n)
	for i in n:
		var v := 0.3 * sin(TAU * 440.0 * i / mix)
		tone[i] = Vector2(v, v)
	var quiet := PackedVector2Array()
	quiet.resize(n)
	c.muted = true
	c._mic_feed(tone, quiet, 1000)
	_row("muted_speech_is_not_kept", c.packets.is_empty() and c._pre_roll.is_empty(), "sent=%d held=%d" % [c.packets.size(), c._pre_roll.size()])
	c.leave()
	c.queue_free()


# [name, noise kind ("" none), noise dBFS, noise suppressor level, gate_db]. -200: the gate is held open, every frame is sent
func _cases() -> Array:
	return [
		["hiss_off", "hiss", NOISE_DB, -1, -200.0], ["hiss_on", "hiss", NOISE_DB, ns_level, -200.0],
		["fan_off", "fan", NOISE_DB, -1, -200.0], ["fan_on", "fan", NOISE_DB, ns_level, -200.0],
		["babble_off", "babble", NOISE_DB, -1, -200.0], ["babble_on", "babble", NOISE_DB, ns_level, -200.0],
		["clean_off", "hiss", FLOOR_DB, -1, -200.0], ["clean_on", "hiss", FLOOR_DB, ns_level, -200.0],
		["gate_clean", "hiss", FLOOR_DB, ns_level, gate_set],
		["gate_quiet_room", "hiss", NOISE_DB, ns_level, gate_set],
		["gate_loud_room_off", "hiss", LOUD_NOISE_DB, -1, gate_set], ["gate_loud_room_on", "hiss", LOUD_NOISE_DB, ns_level, gate_set],
	]


func _chain_rows() -> void:
	var rate := int(mix)
	var talk := _talk()
	var voice: PackedFloat32Array = talk.x
	var words: Array = talk.words
	_row("words_found", words.size() == WORDS, "%d words" % words.size())
	var cases := _cases()
	var runs := []
	for c: Array in cases:
		var nz := PackedFloat32Array()
		if c[1] != "":
			nz = _noise(c[1], voice.size(), rate, c[2], 3 + hash(c[1]) % 5)
		var feed := PackedVector2Array() # what the microphone hears: the words plus the room
		feed.resize(voice.size())
		for i in voice.size():
			var m := voice[i] + (nz[i] if not nz.is_empty() else 0.0)
			feed[i] = Vector2(m, m)
		runs.append({"case": c, "feed": feed, "noise": nz, "at": 0})
	# Every chat is fed offline, frame by frame, on a simulated clock: the microphone's LEAD_S of silence, then the words and the room, in chunks of
	# one display frame, the speaker silent. Nothing here waits on the wall clock, so a loaded machine cannot move a frame, a gap or the gate's timing.
	var chunk := rate / 60
	for r: Dictionary in runs:
		r.chat = _make_chat(r.case[3], r.case[4])
		r.chat.set_process(false)
		var stream := PackedVector2Array()
		stream.resize(int(LEAD_S * rate))
		stream.append_array(r.feed)
		var at := 0
		while at < stream.size():
			var n := mini(chunk, stream.size() - at)
			var now := 1000 + int(1000.0 * at / rate)
			var quiet := PackedVector2Array()
			quiet.resize(n)
			r.chat._mic_feed(stream.slice(at, at + n), quiet, now)
			at += n
		r.skips = 0 # no live microphone queue, so none can run dry
	var res := {}
	for r: Dictionary in runs:
		res[r.case[0]] = _measure(r, voice, words)
		r.chat.leave()
		r.chat.queue_free()
	await process_frame
	_rows(res, words)


# What one chat sent, against what the microphone captured: everything on the clock of the 48 kHz encoder frames
func _measure(r: Dictionary, voice: PackedFloat32Array, words: Array) -> Dictionary:
	var c: TestChat = r.chat
	var took: int = c.gate_frames_open + c.gate_frames_closed
	var dec := VoiceDecoder.new()
	dec.setup(20)
	var heard := PackedFloat32Array()
	heard.resize((took + 4) * Chat.FRAME)
	var open := PackedByteArray()
	open.resize(took + 4)
	for p: Array in c.packets:
		var f := dec.decode(p[1])
		var at := (int(p[0]) - 1) * Chat.FRAME
		if at < 0:
			continue
		open[int(p[0]) - 1] = 1
		for i in mini(f.size(), heard.size() - at):
			heard[at + i] = f[i].x
	var skips: int = r.skips
	# The delay of the whole chain: the shift (5 ms steps) at which the sent envelope fits the words best. The microphone queue held LEAD_S of silence.
	var rate := int(mix)
	var hs := Chat.RATE / 200
	var vs := rate / 200
	var best := -1e30
	var lag := 0
	var he := PackedFloat32Array()
	var ve := PackedFloat32Array()
	for i in range(0, heard.size() - hs, hs):
		he.append(_rms(heard, i, i + hs))
	for i in range(0, voice.size() - vs, vs):
		ve.append(_rms(voice, i, i + vs))
	for l in range(0, 120):
		var k := 0.0
		for i in range(0, ve.size() - 1):
			if i + l < he.size():
				k += he[i + l] * ve[i]
		if k > best:
			best = k
			lag = l
	# finer: 1 ms steps around it, on the same envelopes
	var h1 := Chat.RATE / 1000
	var v1 := rate / 1000
	var he1 := PackedFloat32Array()
	var ve1 := PackedFloat32Array()
	for i in range(0, heard.size() - h1, h1):
		he1.append(_rms(heard, i, i + h1))
	for i in range(0, voice.size() - v1, v1):
		ve1.append(_rms(voice, i, i + v1))
	var best1 := -1e30
	var lag1 := lag * 5
	var m1 := 0.0
	for v in ve1:
		m1 += v
	m1 /= maxi(ve1.size(), 1)
	for l in range(maxi(lag * 5 - 8, 0), lag * 5 + 9):
		var n := mini(ve1.size(), he1.size() - l)
		var mh := 0.0
		for i in n:
			mh += he1[i + l]
		mh /= maxi(n, 1)
		var k := 0.0
		var hh := 0.0
		var vv := 0.0
		for i in n:
			k += (he1[i + l] - mh) * (ve1[i] - m1)
			hh += (he1[i + l] - mh) ** 2
			vv += (ve1[i] - m1) ** 2
		k /= sqrt(hh * vv + 1e-30)
		if k > best1:
			best1 = k
			lag1 = l
	lag = lag1
	# a source sample range [a, b) at the mix rate, as the range of the sent stream
	var out := {"skips": skips, "lag_ms": float(lag), "frames": took}
	var shift := lag * h1
	var to48 := func(a: int) -> int: return int(float(a) * Chat.RATE / rate) + shift
	# 1. the noise between words: from 0.35 s after a word to 0.15 s before the next
	var nin := 0.0
	var nout := 0.0
	var cnt := 0
	var open_gap := 0
	var gap_frames := 0
	var prev_end := int((LEAD_S + 0.2) * rate)
	var nz: PackedFloat32Array = r.noise
	for w: Array in words:
		var a := prev_end + int(0.35 * rate)
		var b: int = w[0] - int(0.15 * rate)
		if b > a + rate / 10 and not nz.is_empty():
			nin += pow(_rms(nz, a, b), 2)
			nout += pow(_rms(heard, to48.call(a), to48.call(b)), 2)
			cnt += 1
		if b > a:
			for f in range(to48.call(a) / Chat.FRAME, to48.call(b) / Chat.FRAME):
				if f < open.size():
					open_gap += open[f]
					gap_frames += 1
		prev_end = w[1]
	out["noise_in_db"] = _db(sqrt(nin / maxi(cnt, 1)))
	out["noise_out_db"] = _db(sqrt(nout / maxi(cnt, 1)))
	out["gap_open"] = float(open_gap) / maxi(gap_frames, 1)
	# 2. the words: level over the whole word, and of its first and last 80 ms (energy, per kind of word)
	for kind in KINDS:
		var body_in := 0.0
		var body_out := 0.0
		var head_in := 0.0
		var head_out := 0.0
		var tail_in := 0.0
		var tail_out := 0.0
		for w: Array in words:
			if w[2] != kind:
				continue
			var a: int = w[0]
			var b: int = w[1]
			var h := int(0.1 * rate)
			body_in += pow(_rms(voice, a, b), 2)
			body_out += pow(_rms(heard, to48.call(a), to48.call(b)), 2)
			head_in += pow(_rms(voice, a, a + h), 2)
			head_out += pow(_rms(heard, to48.call(a), to48.call(a + h)), 2)
			tail_in += pow(_rms(voice, b - h, b), 2)
			tail_out += pow(_rms(heard, to48.call(b - h), to48.call(b)), 2)
		out[kind + "_level"] = 10.0 * log((body_out + 1e-20) / (body_in + 1e-20)) / log(10.0)
		out[kind + "_head"] = 10.0 * log((head_out + 1e-20) / (head_in + 1e-20)) / log(10.0)
		out[kind + "_tail"] = 10.0 * log((tail_out + 1e-20) / (tail_in + 1e-20)) / log(10.0)
	out["echo"] = c.stats().get("echo", {})
	return out


func _fmt(m: Dictionary) -> String:
	var t := "noise %.1f -> %.1f dBFS, gap open %.0f %%; delay %.0f ms" % [m.noise_in_db, m.noise_out_db, 100.0 * m.gap_open, m.lag_ms]
	for k: String in KINDS:
		t += "; %s %.1f dB (start %.1f, end %.1f)" % [k, m[k + "_level"], m[k + "_head"], m[k + "_tail"]]
	return t


func _rows(res: Dictionary, _words: Array) -> void:
	for k: String in res:
		print("VN info %s: %s" % [k, _fmt(res[k])])
	var clean: Dictionary = res.clean_off # the microphone's own floor, Opus and the open gate: what a word loses with nothing of ours in the way
	_row("no_microphone_gaps", int(res.hiss_on.skips) == 0 and int(res.gate_clean.skips) == 0 and int(res.clean_on.skips) == 0, "%d / %d / %d" % [res.hiss_on.skips, res.gate_clean.skips, res.clean_on.skips])
	# the goal: at least 12 dB less noise sent than captured, the steady noises
	for k: String in ["hiss", "fan"]:
		var on: Dictionary = res[k + "_on"]
		var off: Dictionary = res[k + "_off"]
		var cut: float = on.noise_in_db - on.noise_out_db
		_row("%s_is_12_db_down" % k, cut >= 12.0, "%.1f dB (Opus alone %.1f dB)" % [cut, off.noise_in_db - off.noise_out_db])
	var babble: Dictionary = res.babble_on
	_row("babble_is_not_made_worse", babble.noise_in_db - babble.noise_out_db >= 2.0, "%.1f dB (speech-like noise: not a goal, Opus alone %.1f dB)" % [babble.noise_in_db - babble.noise_out_db, res.babble_off.noise_in_db - res.babble_off.noise_out_db])
	# the own voice: level within 3 dB of the same chain without the suppressor, and of the microphone
	for k: String in ["hiss_on", "fan_on", "babble_on", "clean_on"]:
		var m: Dictionary = res[k]
		_row("voice_level_kept_%s" % k, absf(m.loud_level - clean.loud_level) <= 3.0 and absf(m.loud_level) <= 3.0, "loud words %.1f dB (without the suppressor %.1f)" % [m.loud_level, clean.loud_level])
	# the start and the end of a word (energy of its first and last 100 ms): the suppressor alone, with the gate held open, against the same chain
	# without it (same room); then the real gate against the suppressor alone. Words that begin under the room's noise (the soft consonant in a room of
	# -47 dBFS) are gone by any suppressor's definition: only a quiet room asserts them; the quiet words, which fade in from nothing, may lose 6 dB there
	for k: String in ["clean", "hiss", "fan", "babble"]:
		var m: Dictionary = res[k + "_on"]
		var base: Dictionary = res[k + "_off"]
		for kind: String in KINDS:
			if kind == "soft" and k != "clean":
				continue
			var room := 3.0 if k == "clean" or kind == "loud" else 6.0
			var d_head: float = m[kind + "_head"] - base[kind + "_head"]
			var d_tail: float = m[kind + "_tail"] - base[kind + "_tail"]
			_row("suppressor_keeps_start_and_end_of_%s_words_%s" % [kind, k], d_head >= -room and d_tail >= -room, "start %+.1f dB, end %+.1f dB against the chain without it (%.1f / %.1f), allowed %.0f" % [d_head, d_tail, base[kind + "_head"], base[kind + "_tail"], room])
	for k: String in ["gate_clean", "gate_quiet_room"]:
		var m: Dictionary = res[k]
		var open: Dictionary = res.clean_on if k == "gate_clean" else res.hiss_on
		for kind: String in KINDS:
			if kind == "soft" and k != "gate_clean":
				continue
			var d_head: float = m[kind + "_head"] - open[kind + "_head"]
			var d_tail: float = m[kind + "_tail"] - open[kind + "_tail"]
			_row("gate_keeps_start_and_end_of_%s_words_%s" % [kind, k], d_head >= -3.0 and d_tail >= -3.0, "start %+.1f dB, end %+.1f dB against the suppressor alone (%.1f / %.1f)" % [d_head, d_tail, open[kind + "_head"], open[kind + "_tail"]])
	# the "constant noise": a room above the gate's threshold opened it for ever; with the suppressor it stays shut between words
	var lo: Dictionary = res.gate_loud_room_off
	var ln: Dictionary = res.gate_loud_room_on
	_row("loud_room_no_longer_opens_the_gate", ln.gap_open <= 0.1 and lo.gap_open >= 0.5, "between words the gate was open %.0f %% of the time without the suppressor, %.0f %% with it" % [100 * lo.gap_open, 100 * ln.gap_open])
	var e: Dictionary = res.hiss_on.echo
	print("VN info cost: suppressor %.1f us per 10 ms, the whole echo+noise stage %.1f us per 10 ms" % [e.get("ns_us_per_10ms", 0.0), e.get("us_per_10ms", 0.0)])
