# SPDX-License-Identifier: GPL-3.0-or-later

## Everything the app reads that somebody else wrote: ROM patches, the answer of an update source, a pasted configuration, a QR code, what
## comes over the home network, a battle picture, the achievements file. Each reader gets a valid sample with one place damaged, many times
## over, and must answer instead of failing. The caller (outside-data.test.mjs) fails on any script error in the output. Args: <seed>.
extends SceneTree

const Apply := preload("res://patch_apply.gd")
const Util := preload("res://patch_util.gd")
const Profiles := preload("res://profiles.gd")
const Settings := preload("res://settings.gd")
const Update := preload("res://update_check.gd")
const Qr := preload("res://qr.gd")
const LanBeacon := preload("res://lan_beacon.gd")
const BattleCodec := preload("res://battle_codec.gd")
const VoiceBridge := preload("res://voice_bridge.gd")
const Portal := preload("res://portal.gd")
const PhoneServer := preload("res://phone_server.gd")
const Achievements := preload("res://achievements_store.gd")
const LocalGame := preload("res://local_game.gd")
const BattleView := preload("res://battle_view.gd")
const BattleLink := preload("res://battle_link.gd")
const WatchState := preload("res://watch_state.gd")
const VoiceChat := preload("res://voice_chat.gd")
const TouchPrefs := preload("res://touch_prefs.gd")
const OverlayPrefs := preload("res://overlay_prefs.gd")
const PartnerPrefs := preload("res://partner_prefs.gd")
const ExtrasPrefs := preload("res://extras_prefs.gd")

const ROUNDS := 700
const ROM_SIZE := 4096
const SLOW_MS := 3000 # one damaged patch of a 4 KB file; the machine may be busy

var odd := [null, -7, 0, 1e18, 3.5, true, false, "", "zzz", "../../x", "é".repeat(300), [], [1, "a", null], {}, {"a": 1}, [[]], "\u0001;:\\"]


func _initialize() -> void:
	await process_frame
	seed(int(OS.get_cmdline_user_args()[0]))
	_patches()
	_readers()
	print("OUTSIDE done")
	quit(0)


func ok(name: String, cond: bool, detail := "") -> void:
	print("OUTSIDE %s=%s %s" % [name, "ok" if cond else "FAIL", detail])


# ---- patches ----

func _varint(n: int) -> PackedByteArray:
	var out := PackedByteArray()
	while true:
		var b := n & 0x7F
		n >>= 7
		if n == 0:
			out.append(0x80 | b)
			return out
		out.append(b)
		n -= 1
	return out


func _u32(n: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(4)
	b.encode_u32(0, n)
	return b


func _noise(n: int) -> PackedByteArray:
	var b := PackedByteArray()
	for _i in n:
		b.append(randi() & 255)
	return b


func _size() -> int:
	return [ROM_SIZE, ROM_SIZE, ROM_SIZE, 0, 100, 65536, 1 << 40, randi()].pick_random()


# The formats' own frame (magic, sizes, a right checksum of the patch itself) around actions of any kind, so the damage reaches the inside
func _patch(kind: String, rom: PackedByteArray) -> PackedByteArray:
	var p := PackedByteArray()
	if kind == "ips":
		p = "PATCH".to_ascii_buffer()
		for _k in randi_range(0, 6):
			var n: int = [0, 1, 5, 65535].pick_random()
			p.append_array([(randi() & 255) if randf() < 0.3 else 0, randi() & 255, randi() & 255, n >> 8, n & 255])
			p.append_array(_noise(randi_range(0, 9)))
		if randf() < 0.7:
			p.append_array("EOF".to_ascii_buffer())
		if randf() < 0.3:
			p.append_array(_noise(3))
		return p
	p = ("UPS1" if kind == "ups" else "BPS1").to_ascii_buffer()
	p.append_array(_varint(ROM_SIZE if randf() < 0.9 else randi()))
	p.append_array(_varint(_size()))
	if kind == "bps":
		p.append_array(_varint([0, 0, 0, 3, 1 << 30].pick_random()))
	for _k in randi_range(0, 8):
		p.append_array(_varint(randi_range(0, 60) if randf() < 0.7 else [randi(), 1 << 33, 1 << 62].pick_random()))
		if kind == "ups":
			p.append_array(_noise(randi_range(0, 9)))
			p.append(0)
		elif randf() < 0.4:
			p.append_array(_varint(randi_range(0, 9000)))
	if randf() < 0.05:
		p.append_array(_noise(12))
	p.append_array(_u32(Util.crc32(rom)))
	p.append_array(_u32(randi()))
	p.append_array(_u32(Util.crc32(p)))
	return p


func _patches() -> void:
	var rom := _noise(ROM_SIZE)
	for kind in ["ips", "ups", "bps"]:
		var bad := ""
		var worst := 0
		for i in ROUNDS:
			var p := _patch(kind, rom)
			var t := Time.get_ticks_msec()
			var got: Dictionary = Apply.apply(rom, p)
			worst = maxi(worst, Time.get_ticks_msec() - t)
			if not got.has("data") and not got.has("code"):
				bad = "round %d has neither data nor a reason" % i
			elif got.has("data") and got.data.size() > Util.MAX_SIZE:
				bad = "round %d made %d bytes" % [i, got.data.size()]
		ok("patch_" + kind, bad == "" and worst < SLOW_MS, "%s worst %d ms" % [bad, worst])


# ---- JSON and codes ----

# A copy of `v` with one place, at any depth, replaced by a value of another kind (or left out)
func _damage(v: Variant) -> Variant:
	if (v is Dictionary or v is Array) and not v.is_empty() and randf() < 0.85:
		var c: Variant = v.duplicate(true)
		var k: Variant = c.keys().pick_random() if c is Dictionary else randi() % c.size()
		if c is Dictionary and randf() < 0.1:
			c.erase(k)
		else:
			c[k] = _damage(c[k])
		return c
	return odd.pick_random()


func _text(sample: Variant) -> String:
	var s: String = sample if sample is String else JSON.stringify(_damage(sample))
	if sample is String or randf() < 0.1:
		var at := randi_range(0, s.length())
		match randi() % 3:
			0: s = s.left(at)
			1: s = s.left(at) + str(odd.pick_random()) + s.substr(at)
			2: s = s.left(at) + s.substr(at + randi_range(1, 5))
	return s


func _run(name: String, sample: Variant, read: Callable) -> void:
	for _i in ROUNDS:
		read.call(_text(sample))
	ok(name, true)


# A configuration somebody else shared: signed as theirs would be, since anyone can compute the checksum
func _config(settings: Settings, text: String) -> void:
	var d: Variant = JSON.parse_string(text) if text.ends_with("}") else null
	if not d is Dictionary:
		return
	d["integrity"] = {"sha256": Profiles.digest(d)}
	var back := Profiles.decode(Profiles.encode(d))
	if not back.has("config"):
		return
	var plan := Profiles.plan_import(settings, back.config, func(e): return e.default, false, true)
	Profiles.change_lines(settings, plan)
	Profiles.skipped_lines(plan)
	var objs := {"touch": TouchPrefs.new(), "overlay": OverlayPrefs.new(), "partner": PartnerPrefs.new(), "extras": ExtrasPrefs.new()}
	Profiles.prefs_names(Profiles.apply_prefs(objs, back.config))
	Profiles.export_prefs(objs)


func _readers() -> void:
	var sha := "a".repeat(64)
	_run("update_manifest", {"version": 2410, "name": "n", "notes": "x", "files": {"windows": {"url": "https://x.test/a.zip", "sha256": sha, "size": 5},
		"android": {"url": "b.apk", "sha256": sha, "size": 5}}}, func(t): Update.parse_manifest(t, "https://x.test/"))
	var release := {"draft": false, "name": "n", "body": "x", "assets": [{"name": "a-build12.apk", "browser_download_url": "https://x.test/a.apk", "digest": "sha256:" + sha, "size": 9}]}
	_run("update_github", [release, release], func(t): Update.parse_github(t))
	_run("update_github_one", release, func(t): Update.parse_github(t))
	_run("qr_game", "COOP:V:1;A:192.168.1.20;R:ABCD23;K:QWERTY12;I:0a1b2c3d;G:emerald;N:Ann;L:Our game;;", func(t): Qr.join_parse(t))
	_run("qr_wifi", "WIFI:S:home;T:WPA;P:secret;V:1;A:192.168.1.20;R:ABCD23;;", func(t): Qr.join_parse(t))
	_run("phone_keys", {"t": "k", "k": 12, "s": 1}, func(t): PhoneServer.parse_keys(t.to_utf8_buffer()))
	_run("voice_line", {"t": "voice", "d": "AAAA", "n": 1}, func(t): VoiceBridge.parse(VoiceBridge.LINE_PREFIX + t))
	_run("achievements", {"v": 1, "entries": [{"fam": "emerald", "id": "first_badge", "t": 1700000000, "as": true, "seat": 1, "mode": "duo"}]}, func(t): Achievements.parse(t))
	var frame := BattleCodec.encode(Image.create(24, 16, false, Image.FORMAT_RGB565))
	_run("battle_picture", frame, func(t):
		var j := JSON.new()
		if j.parse(t) == OK and j.data is Dictionary:
			BattleCodec.decode(j.data))
	_screen(frame)
	_run("spoiler_log", {"sig": "s", "i": 1, "n": 2, "t": "x"}, func(t): Portal.take_rnd_log_chunk(Portal.RNDLOG_PREFIX + t, Portal.Lines.new()))
	_run("status_line", {"room": "R", "settings": {"rnd_log_sig": "s"}}, func(t): Portal.parse_status(Portal.STATUS_PREFIX + t))
	_beacon()
	_handlers()
	var settings := Settings.new()
	var common := {}
	for e in settings.live_entries(Settings.PAGE_COMMON) + settings.live_entries(Settings.PAGE_CONVENIENCE):
		common[e.id] = e.default
	var cheats := {}
	for e in settings.live_entries(Settings.PAGE_CHEATS):
		cheats[e.id] = e.default
	var prefs := {}
	for pair in [["touch", TouchPrefs.new()], ["overlay", OverlayPrefs.new()], ["partner", PartnerPrefs.new()], ["extras", ExtrasPrefs.new()]]:
		var cfg := ConfigFile.new()
		pair[1].save_to(cfg)
		prefs[pair[0]] = {}
		for key in cfg.get_section_keys(pair[0]):
			prefs[pair[0]][key] = cfg.get_value(pair[0], key)
	for part in [{"common": common}, {"cheats": cheats}, {"prefs": prefs}]:
		_run("config_" + part.keys()[0], part.merged({"schema": 1}), func(t): _config(settings, t))


# The partner's screen: what the script says about it, and a frame before anything is decoded
func _screen(small: Dictionary) -> void:
	var link := BattleLink.new()
	var watch := WatchState.new()
	_run("screen_status", {"room": "R", "screen": {"role": "view", "seat": 1, "vk": "k", "who": "Ann"}}, func(t):
		var j := JSON.new()
		if j.parse(t) == OK and j.data is Dictionary:
			link.on_status(j.data, "127.0.0.1", 9)
			link.stop_screen()
			watch.take_status(j.data))
	link.on_status({"room": "R", "screen": {"role": "view", "seat": 1, "vk": "k"}}, "127.0.0.1", 9)
	var game := BattleCodec.encode(Image.create(BattleLink.SCREEN_W, BattleLink.SCREEN_H, false, Image.FORMAT_RGB565))
	_run("screen_frame", game, func(t):
		var j := JSON.new()
		if j.parse(t) == OK and j.data is Dictionary:
			link._on_frame(j.data)
			link.show_next(Time.get_ticks_msec() + 1000))
	link._drop_picture()
	link._on_frame(BattleCodec.encode(Image.create(512, 512, false, Image.FORMAT_RGB565)))
	link._on_frame(small)
	ok("screen_takes_only_the_games_size", link._next.is_empty() and link.picture == null)
	link.pic.free()
	link.free()


# The handlers behind the sockets, handed the lines directly
func _handlers() -> void:
	var probe := LocalGame.Probe.new("127.0.0.1", 9, "ABCD23", 1)
	_run("join_answer", {"t": "joined", "peer": true, "code": "room_full"}, func(t): probe._read(t))
	var view := BattleView.new()
	view.on_frame = func(m): BattleCodec.decode(m)
	_run("viewer_line", {"t": "fr", "w": 2, "h": 2, "z": "p5d", "d": "AAAA", "code": "x"}, func(t):
		view._in = (t + "\n").to_utf8_buffer()
		view._lines())
	var phone := PhoneServer.new()
	for sample in [{"t": "hello", "token": "x", "key": "y", "code": "z", "ua": "w"}, {"t": "ping", "c": 1}, {"t": "cfg", "fps": 30}, {"t": "audio", "on": true},
			{"t": "stats", "shown": 1, "skipped": 2, "underruns": 3, "dropped": 4, "latency_ms": 5.5}]:
		phone._live = sample.t != "hello"
		_run("phone_" + sample.t, sample, func(t): phone._on_text(t))
	var voice := VoiceChat.new()
	voice.send_line = func(_m): pass
	voice.host = "127.0.0.1"
	voice.seat = 0
	voice._make_keys()
	var hex := "ab".repeat(32)
	for sample in [{"t": "voice", "token": "ab".repeat(16), "port": 9, "seat": 0}, {"t": "voice", "off": true, "why": "idle"}, {"t": "voice_peer", "seat": 1, "on": true},
			{"t": "vc", "k": "pk", "seat": 1, "pk": hex}, {"t": "vc", "k": "key", "seat": 1, "to": 0, "n": "ab".repeat(24), "c": hex}, {"t": "vc", "k": "in", "from": 1}]:
		_run("voice_" + "_".join(PackedStringArray([sample.t, str(sample.get("k", sample.keys()[1]))])), sample, func(t):
			var j := JSON.new()
			if j.parse(t) == OK and j.data is Dictionary:
				voice.state = VoiceChat.State.ON
				voice.on_line(j.data))
	# a room has three seats at most: a partner that names others leaves nothing behind and gets no answer
	voice._peer_input.clear()
	voice._peer_pk.clear()
	var said := [0]
	voice.send_line = func(_m): said[0] += 1
	for i in 50:
		voice.on_line({"t": "vc", "k": "in", "seat": 3 + i})
		voice.on_line({"t": "vc", "k": "pk", "seat": 3 + i, "pk": hex})
	ok("voice_seats_outside_the_room", voice._peer_input.is_empty() and voice._peer_pk.is_empty() and said[0] == 0,
			"%d kept, %d answers" % [voice._peer_input.size() + voice._peer_pk.size(), said[0]])
	voice.free()


# The host's answer to whoever asks on the home network, with real datagrams
func _beacon() -> void:
	var b := LanBeacon.new()
	b.lookup = func(code): return {"game": "emerald", "name": "n"} if code == "ABCD23" else {}
	b.pair_lookup = func(id): return {"room": "ABCD23", "game": "emerald", "name": "n"} if id == "0a1b2c3d" else {}
	if b.listen(0, 1234, "127.0.0.1", false) != OK:
		ok("beacon", false, "no socket")
		return
	var ask := PacketPeerUDP.new()
	ask.connect_to_host("127.0.0.1", b.port())
	for sample in [{"t": "find", "room": "ABCD23", "v": 1}, {"t": "find", "pair": "0a1b2c3d", "v": 1}]:
		for _i in 400:
			ask.put_packet(_text(sample).to_utf8_buffer())
			b.poll()
	OS.delay_msec(50)
	b.poll()
	b.stop()
	ok("beacon", true)
