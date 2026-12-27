# SPDX-License-Identifier: GPL-3.0-or-later

# One headless voice client for the relay checks (portal/voice.test.mjs starts several of these against the real
# relay and its voice forwarder and reads what each wrote). It joins or creates a room over TCP, turns the voice chat on, plays a fake
# microphone (voice-like bursts, a different pitch per seat) into the mic bus once the test says GO, records when every burst was
# captured and when each remote seat's burst came out of its output bus (wall-clock, so the test can match them across processes),
# and writes its counters to --out.
#
#   godot --headless --path portal/project --script "$PWD/portal/project/tests/check_voice_net.gd" -- --host=127.0.0.1 --port=P --role=create|join
#     [--room=CODE] [--seats=2|3] --peers=1|2 --dir=DIR --name=N [--seconds=8] [--loss=0] [--tamper=0] [--encrypt=1]
# Files in DIR: room (written by the creator), ready-N (written when the keys of every peer are in), go (written by the test), N.json.
extends SceneTree

const Chat := preload("res://voice_chat.gd")
const Line := preload("res://voice_line_tcp.gd")
const SoundPrefs := preload("res://sound_prefs.gd")

const BURST_EVERY := 0.6
const BURST_LEN := 0.12
const ONSET_LEVEL := 0.05
const ONSET_GAP := 0.2
const SETTLE := 0.6 # s after GO before the first burst (the others' GO may differ by a frame)
const TAIL := 1.5 # s after the last burst before the counters are written

var host := "127.0.0.1"
var port := 0
var role := "create"
var room := ""
var peers := 1
var seats := 2
var asked := false
var dir := ""
var nm := "a"
var seconds := 8.0
var loss := 0
var tamper := 0
var encrypt := true

var line: Node
var chat: Node
var mix := 44100.0
var fake: AudioStreamPlayer
var fake_pb: AudioStreamGeneratorPlayback
var phase := 0
var joined := false
var ready_written := false
var go_at := -1.0
var t_start := 0.0
var mic_onsets: Array = []
var mic_quiet := 1 << 30
var out_onsets := {} # seat -> Array of unix seconds
var out_quiet := {}
# The same onsets at the product's own edges (what the test's latency target measures): when the capture device handed the burst to the
# chat, and when the chat handed it to the seat's output (plus the audio it had queued ahead of it there). Neither sound device's period
# is in it: the headless Dummy driver mixes 4096 frames (93 ms) at a time, so the bus onsets above are quantised to its clock
var mic_dev_onsets: Array = []
var dev_onsets := {} # seat -> Array of unix seconds
var dev_quiet := {}
var mic_total := 0
var pitch := 160.0
var offset := 0.0
var finished := false
var done_at := 0.0
# VOICE_PROBE=1: a timeline of where the milliseconds go (wall-clock seconds), written into N.json under "probe"
var probe := OS.get_environment("VOICE_PROBE") != ""
var pr := {"gaps": [], "mic": [], "out": [], "tx": [], "rx": [], "js": [], "ring": []}
var _pr_last := 0.0
var _pr_sent := 0
var _pr_newest := {}
var _pr_started := {}
var _pr_fill := {}


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		var v := kv[1] if kv.size() > 1 else ""
		match kv[0]:
			"host": host = v
			"port": port = int(v)
			"role": role = v
			"room": room = v
			"peers": peers = int(v)
			"seats": seats = int(v)
			"dir": dir = v
			"name": nm = v
			"seconds": seconds = float(v)
			"loss": loss = int(v)
			"tamper": tamper = int(v)
			"encrypt": encrypt = v != "0"
	if not ClassDB.class_exists("VoiceEncoder") or not ClassDB.class_exists("VoiceCrypto"):
		print("FAIL: the native extension lacks the voice classes (sh portal/build.sh; a fresh checkout needs --import once)")
		quit(1)
		return
	Engine.max_fps = 250 # a 4 ms tick: the capture is polled often, as a real voice loop would
	mix = AudioServer.get_mix_rate()
	line = Line.new()
	root.add_child.call_deferred(line)
	line.line_received.connect(_on_line)
	# the line of the checks dials an address; VoiceChat below is given the NAME, as the app gives it
	line.open(host if host.is_valid_ip_address() else IP.resolve_hostname(host, IP.TYPE_IPV4), port)


func _on_line(msg: Dictionary) -> void:
	if not joined and str(msg.get("t", "")) == "joined":
		joined = true
		room = str(msg.get("room", room))
		if role == "create":
			_write("room", room)
		_start_voice(msg)
		return
	if chat != null:
		chat.on_line(msg)


func _start_voice(joined_msg: Dictionary) -> void:
	chat = Chat.new()
	chat.host = host
	chat.use_microphone = false
	chat.capture_output = true
	chat.encrypt = encrypt
	chat.drop_in_pct = loss
	chat.tamper_in_pct = tamper
	chat.drop_seed = 7 + int(nm.unicode_at(0))
	chat.send_line = line.send
	chat.mic_tap = _mic_tap
	chat.out_tap = _out_tap
	chat.input_idle_ms = 600000
	root.add_child(chat)
	if not chat.join():
		print("FAIL: join refused")
		quit(1)
		return
	pitch = 160.0 + 40.0 * (int(nm.unicode_at(0)) - 97)
	offset = 0.2 * (int(nm.unicode_at(0)) - 97)
	fake = AudioStreamPlayer.new()
	var g := AudioStreamGenerator.new()
	g.mix_rate = mix
	g.buffer_length = 0.1
	fake.stream = g
	fake.bus = chat.mic_bus_name()
	root.add_child(fake)
	fake_pb = SoundPrefs.play_generated(fake)


func _write(file: String, text: String) -> void:
	var f := FileAccess.open(dir.path_join(file), FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()


func _sample(n: int) -> float:
	var ts := float(n) / mix - SETTLE - offset
	if ts < 0.0:
		return 0.0
	var in_burst := fmod(ts, BURST_EVERY)
	if in_burst >= BURST_LEN or ts >= seconds:
		return 0.0
	var env := minf(1.0, minf(in_burst, BURST_LEN - in_burst) / 0.01)
	var s := 0.0
	for k in range(1, 9):
		s += sin(TAU * pitch * k * ts) / k
	return 0.25 * env * s


# What the mic bus captured: bursts onsets in wall-clock time (the buffer's last sample is "now")
func _mic_tap(buf: PackedVector2Array) -> void:
	var now := Time.get_unix_time_from_system()
	var n := buf.size()
	if probe and go_at >= 0.0:
		pr.mic.append([now, n])
	var gap := int(ONSET_GAP * mix)
	for i in n:
		if absf(buf[i].x) > ONSET_LEVEL:
			if mic_quiet >= gap:
				mic_onsets.append(now - float(n - i) / mix)
				mic_dev_onsets.append(now)
			mic_quiet = 0
		else:
			mic_quiet += 1


# A decoded block on its way to seat s's output ring: its onset plays once the `ahead` frames queued before it have played
func _out_tap(s: int, frames: PackedVector2Array, ahead: int) -> void:
	var now := Time.get_unix_time_from_system()
	if not dev_onsets.has(s):
		dev_onsets[s] = []
		dev_quiet[s] = 1 << 30
	var q: int = dev_quiet[s]
	var gap := int(ONSET_GAP * Chat.RATE)
	for i in frames.size():
		if absf(frames[i].x) > ONSET_LEVEL:
			if q >= gap:
				dev_onsets[s].append(now + float(ahead + i) / Chat.RATE)
			q = 0
		else:
			q += 1
	dev_quiet[s] = q


func _out_scan() -> void:
	for s: int in chat.remote_seats():
		var r: Variant = chat.remote(s)
		if r.capture == null:
			continue
		var n: int = r.capture.get_frames_available()
		if n <= 0:
			continue
		var now := Time.get_unix_time_from_system()
		var buf: PackedVector2Array = r.capture.get_buffer(n)
		if probe and go_at >= 0.0:
			pr.out.append([s, now, n])
		if not out_onsets.has(s):
			out_onsets[s] = []
			out_quiet[s] = 1 << 30
		var q: int = out_quiet[s]
		var gap := int(ONSET_GAP * mix)
		for i in n:
			if absf(buf[i].x) > ONSET_LEVEL:
				if q >= gap:
					out_onsets[s].append(now - float(n - i) / mix)
				q = 0
			else:
				q += 1
		out_quiet[s] = q


func _process(_delta: float) -> bool:
	if not asked and line.up:
		asked = true
		if role == "create":
			line.send({"t": "create", "n": 3} if seats == 3 else {"t": "create"})
		else:
			line.send({"t": "join", "room": room})
	if finished:
		# Stay in the room until every client has written its stats: a client that leaves first would make the others forget it
		var all := false
		var d := DirAccess.open(dir)
		if d != null:
			var n := 0
			for f in d.get_files():
				if f.begins_with("done-"):
					n += 1
			all = n >= peers + 1
		if all or Time.get_ticks_msec() / 1000.0 - done_at > 20.0:
			chat.leave("left")
			print("client %s done: %d packets sent, %d mic bursts" % [nm, chat.sent, mic_onsets.size()])
			quit(0)
			return true
		return false
	if chat == null:
		return false
	var now := Time.get_ticks_msec() / 1000.0
	if probe and go_at >= 0.0:
		_probe_tick()
	if fake_pb != null and go_at >= 0.0:
		var free := fake_pb.get_frames_available()
		if free > 0:
			var chunk := PackedVector2Array()
			chunk.resize(free)
			for i in free:
				var v := _sample(phase + i)
				chunk[i] = Vector2(v, v)
			phase += free
			fake_pb.push_buffer(chunk)
	_out_scan()
	if not ready_written and chat.state == Chat.State.ON and chat.udp_ok and chat.peers_keyed() >= peers:
		ready_written = true
		_write("ready-" + nm, "1")
	if go_at < 0.0:
		if FileAccess.file_exists(dir.path_join("go")):
			go_at = now
		elif now > 40.0:
			print("FAIL: no GO within 40 s (state %d udp_ok %s keyed %d)" % [chat.state, chat.udp_ok, chat.peers_keyed()])
			quit(1)
			return true
		return false
	if now - go_at >= SETTLE + offset + seconds + TAIL:
		_finish()
		return false
	return false


func _probe_tick() -> void:
	var t := Time.get_unix_time_from_system()
	if _pr_last > 0.0 and t - _pr_last > 0.015:
		pr.gaps.append([t, t - _pr_last])
	_pr_last = t
	if chat.sent != _pr_sent:
		pr.tx.append([t, _pr_sent, chat.sent, chat._seq])
		_pr_sent = chat.sent
	for s: int in chat.remote_seats():
		var r: Variant = chat.remote(s)
		var j: Variant = r.jitter
		if j._newest != _pr_newest.get(s, -2):
			pr.rx.append([s, t, j._newest, r.rx])
			_pr_newest[s] = j._newest
		if j._started != _pr_started.get(s, false):
			pr.js.append([s, t, j._started, j._next, j.target])
			_pr_started[s] = j._started
		var fill: int = r.capacity - r.playback.get_frames_available()
		if fill != _pr_fill.get(s, -1):
			pr.ring.append([s, t, fill])
			_pr_fill[s] = fill


func _finish() -> void:
	finished = true
	var out := {
		"name": nm, "seat": chat.seat, "mix": mix, "stats": chat.stats(), "mic_onsets": mic_onsets, "out_onsets": out_onsets,
		"mic_dev_onsets": mic_dev_onsets, "dev_onsets": dev_onsets,
		"loss": loss, "tamper": tamper, "encrypt": encrypt, "peers": peers,
	}
	if probe:
		out["probe"] = pr
	_write(nm + ".json", JSON.stringify(out))
	_write("done-" + nm, "1")
	done_at = Time.get_ticks_msec() / 1000.0
