# SPDX-License-Identifier: GPL-3.0-or-later

# (Voice): the voice chat's settings, end to end on a REAL ROM of any family, hacks included. ONE Godot process with the shell (two seats
# plus a third that stands for a Local game), real mGBA cores with the real Lua client, and the REAL relay with its voice forwarder (the Node
# process the test started). The host and the guest create and join a room, then: voice is off and sends nothing; the host turns it on in its
# settings (privacy text once, permission, the Lua line carries the `voice` message); the guest turns it on; a fake microphone is played into
# the host's mic bus and the guest HEARS it (its remote seat's output bus); push to talk gates what is sent (nothing with the key up, packets
# with the V key down, nothing again after the release); the guest's per-player volume reaches the remote bus; turning voice off leaves the
# chat; a Local game's main has no voice node and sends no voice line.
# Args after "--": --rom=PATH [--patch=PATH --id=HACK_ID] --sav=PATH (a native save in the overworld, bench p460) --server=HOST:PORT (tls://HOST with
# --ca=FILE, the authority that signed a test server's certificate)
# Prints "VOICE name=ok|FAIL detail" and "VOICE done failed=N".
extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const Portal := preload("res://portal.gd")
const Settings := preload("res://settings.gd")
const SlotStore := preload("res://slot_store.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const VoiceChat := preload("res://voice_chat.gd")
const VoicePrefs := preload("res://voice_prefs.gd")
const COUNT_LUA := "fe6c_frames = 0; fe6c_cb = callbacks:add('frame', function() fe6c_frames = fe6c_frames + 1 end)"


var failed := 0
var args := {}
var shell: Control
var sha := ""


func ok(name: String, cond: bool, detail := "") -> void:
	print("VOICE %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else ""
	run()


func finish() -> void:
	if shell != null:
		shell.quit_both()
		ok("quit_both_released_the_locks", not Seats.taken(1) and not Seats.taken(2) and not Seats.taken(3))
	print("VOICE done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


func run_for(ms: int) -> void:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		await process_frame
		OS.delay_msec(5)


func wait_for(cond: Callable, ms: int) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await process_frame
		OS.delay_msec(5)
	return cond.call()


func in_room(m: Node) -> bool:
	return m.status.get("in_room", false) and m.core != null


func both_in_room(a: Node, b: Node) -> bool:
	return in_room(a) and in_room(b) and a.status.get("partner", false) and b.status.get("partner", false)


func press(m: Node, b: BaseButton) -> void:
	m._as_seat()
	b.pressed.emit()
	Seats.current = 0


func play_slot_one(m: Node) -> bool:
	var got := await wait_for(func(): return m.slots_screen != null and is_instance_valid(m.slots_screen), 5000)
	if not got:
		return false
	m._as_seat()
	m.slots_screen.play_slot.emit(1, SlotStore.KIND_TOGETHER)
	Seats.current = 0
	return true


func seed_save(m: Node) -> bool:
	var data := FileAccess.get_file_as_bytes(args.sav)
	if data.size() < 131072:
		return false
	m._as_seat()
	var dst: String = ProjectSettings.globalize_path(m.library.save_path(sha, 1))
	Seats.current = 0
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	var fw := FileAccess.open(dst, FileAccess.WRITE)
	if fw == null:
		return false
	fw.store_buffer(data)
	fw.close()
	return true


func dialog(_m: Node, id: String) -> Control:
	for d in ChoiceDialog.pending():
		if d.name == id and d.is_inside_tree():
			return d
	return null


func text_of(n: Node) -> String:
	if n == null:
		return ""
	var out := ""
	var stack: Array = [n]
	while not stack.is_empty():
		var c: Node = stack.pop_back()
		if c is Label:
			out += (c as Label).text + " "
		elif c is RichTextLabel:
			out += (c as RichTextLabel).text + " "
		stack.append_array(c.get_children())
	return out


func st(m: Node) -> String:
	return str(m.status).substr(0, 140)


# A fake microphone: plays a voice-like tone into a seat's mic bus while `speaking` (the real microphone is off in the checks)
class Feeder extends Node:
	var pb: AudioStreamGeneratorPlayback
	var speaking := false
	var pitch := 180.0
	var phase := 0
	var mix := 44100.0

	func _process(_d: float) -> void:
		if pb == null:
			return
		var free := pb.get_frames_available()
		if free <= 0:
			return
		var chunk := PackedVector2Array()
		chunk.resize(free)
		for i in free:
			var v := 0.0
			if speaking:
				var ts := float(phase + i) / mix
				for k in range(1, 9):
					v += sin(TAU * pitch * k * ts) / k
				v *= 0.25
			chunk[i] = Vector2(v, v)
		phase += free
		pb.push_buffer(chunk)


func feeder_for(m: Node, pitch: float) -> Node:
	var f := Feeder.new()
	f.pitch = pitch
	f.mix = AudioServer.get_mix_rate()
	var player := AudioStreamPlayer.new()
	var g := AudioStreamGenerator.new()
	g.mix_rate = f.mix
	g.buffer_length = 0.1
	player.stream = g
	player.bus = m.voice.mic_bus_name()
	f.add_child(player)
	root.add_child(f)
	f.pb = SoundPrefs.play_generated(player)
	return f


# the loudest sample the guest's remote output bus carried so far for a seat (the bus tap, read and added up)
var heard := {}

func listen(m: Node, seat: int) -> float:
	var r: Variant = m.voice.remote(seat)
	if r == null or r.capture == null:
		return float(heard.get(str(m.seat) + "/" + str(seat), 0.0))
	var n: int = r.capture.get_frames_available()
	var key := str(m.seat) + "/" + str(seat)
	var top: float = float(heard.get(key, 0.0))
	if n > 0:
		for v in r.capture.get_buffer(n):
			top = maxf(top, absf(v.x))
	heard[key] = top
	return top


func rx_of(m: Node, seat: int) -> int:
	var rem: Dictionary = m.voice.stats().remotes
	return int(rem.get(str(seat), {}).get("rx", 0))


func settings_of(m: Node) -> Node:
	m._as_seat()
	if m.game_settings == null or not is_instance_valid(m.game_settings):
		m._open_game_settings()
	Seats.current = 0
	await process_frame
	m.game_settings.show_page("Network")
	await process_frame
	return m.game_settings


func key_v(m: Node, down: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = KEY_V
	ev.pressed = down
	m._input(ev)
	Seats.current = 0


func vstate(m: Node) -> String:
	return "%s state=%s sent=%s %s" % [m.seat, m.voice.state if m.voice != null else "none", m.voice.sent if m.voice != null else "-", str(m.status).substr(0, 80)]


func turn_on(m: Node) -> bool:
	var s: Node = await settings_of(m)
	ok("section_in_the_network_page_seat_%d" % (m.seat + 1), s.find_child("VoiceSection", true, false) != null)
	m._as_seat()
	s._voice_set("on", true)
	Seats.current = 0
	await process_frame
	var d := dialog(m, "voice_privacy")
	ok("privacy_text_seat_%d" % (m.seat + 1), d != null and text_of(d).contains("encrypted"), text_of(d))
	if d == null:
		return false
	for b in d.find_children("*", "Button", true, false):
		if b.text == "Turn on":
			m._as_seat()
			b.pressed.emit()
			Seats.current = 0
			break
	await process_frame
	m._as_seat()
	var on := VoicePrefs.is_on()
	Seats.current = 0
	ok("pref_on_after_the_privacy_seat_%d" % (m.seat + 1), on)
	return on


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://fe6c-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	if args.get("patch", "") != "":
		first._picked_rom(args.get("rom", ""))
		await process_frame
		first._picked_patch(args.patch)
		await process_frame
		var stored: Array = first.hacks.list()
		ok("patch_became_the_selected_hack", stored.size() == 1, str(stored.size()))
		if stored.size() != 1:
			finish()
			return
		first.selected_rom = str(stored[0].get("sha1", stored[0].get("id", "")))
	else:
		var imported: Dictionary = first.library.import_file(args.get("rom", ""))
		ok("rom_imported", imported.has("sha1"), str(imported))
		if not imported.has("sha1"):
			finish()
			return
		first.selected_rom = imported.sha1
	sha = first.selected_rom
	var server: String = args.get("server", "")
	ok("server_given", Portal.parse_server(server).has("host"), server)
	ok("shell_enters", TwoPlayers.enter(first) == "")
	shell = TwoPlayers.active
	await process_frame
	ok("third_seat_joins", shell.add_third_seat() == "" and shell.mains.size() == 3)
	await process_frame
	var h: Node = shell.mains[0]
	var g: Node = shell.mains[1]
	var t: Node = shell.mains[2]
	for m: Node in [h, g, t]:
		m._as_seat()
		m.selected_rom = sha
		m.online_rooms = true
		if args.has("ca"):
			m.bridge_roots = X509Certificate.new()
			ok("ca_loaded_seat_%d" % (m.seat + 1), m.bridge_roots.load(args.ca) == OK)
		m.voice_mic = false # the checks play a fake microphone into the mic bus
		m.voice_capture = true # and tap each remote output bus
		ok("server_stored_seat_%d" % (m.seat + 1), Settings.set_server(m.cfg, server) == "")
		m._refresh_play()
		Seats.current = 0
	ok("seeded_saves", seed_save(h) and seed_save(g))
	if failed > 0:
		finish()
		return

	# ---- a room of two, voice not touched ----
	var create := h.find_child("CreateRoom", true, false) as Button
	ok("create_button_there", create != null and create.is_visible_in_tree())
	if create == null:
		finish()
		return
	press(h, create)
	ok("create_opens_the_slot_list", await play_slot_one(h))
	ok("host_in_a_new_room", await wait_for(func(): return in_room(h), 90000), st(h))
	var code := str(h.status.get("room", ""))
	ok("room_code_is_valid", Portal.valid_room(code), code)
	g._as_seat()
	g.room_edit.text = code
	g._room_edited()
	Seats.current = 0
	press(g, g.join_button)
	ok("join_opens_the_slot_list", await play_slot_one(g))
	var linked := await wait_for(func(): return both_in_room(h, g), 120000)
	ok("guest_joined_the_room", linked, "%s | %s" % [st(h), st(g)])
	if not linked:
		finish()
		return
	ok("voice_nodes_exist_and_are_off", h.voice != null and g.voice != null and h.voice.state == VoiceChat.State.OFF and g.voice.state == VoiceChat.State.OFF)
	var fh := feeder_for(h, 180.0)
	var fg := feeder_for(g, 260.0)
	fh.speaking = true
	fg.speaking = true
	await run_for(2500)
	ok("voice_off_sends_nothing", h.voice.sent == 0 and g.voice.sent == 0 and h.voice.state == VoiceChat.State.OFF, "%d %d" % [h.voice.sent, g.voice.sent])
	h.menu_page = "room"
	h._as_seat()
	h._fill_menu()
	Seats.current = 0
	ok("fallback_button_shown_while_off", h.menu_box.find_child("VoiceOutside", true, false) != null and h.menu_box.find_child("VoiceStatus", true, false) != null)

	# ---- the host turns voice on, then the guest ----
	ok("host_turns_voice_on", await turn_on(h))
	var h_on := await wait_for(func(): return h.voice.state == VoiceChat.State.ON, 40000)
	ok("host_voice_is_on", h_on, vstate(h))
	ok("guest_still_off_while_host_is_on", g.voice.state == VoiceChat.State.OFF and g.voice.sent == 0)
	ok("guest_turns_voice_on", await turn_on(g))
	var both := await wait_for(func(): return g.voice.state == VoiceChat.State.ON and h.voice.peers_keyed() >= 1 and g.voice.peers_keyed() >= 1 and h.voice.udp_ok and g.voice.udp_ok, 60000)
	ok("both_on_and_keyed", both, "%s | %s | %d %d" % [vstate(h), vstate(g), h.voice.peers_keyed(), g.voice.peers_keyed()])
	if not both:
		finish()
		return

	# ---- open microphone: the guest hears the host ----
	fg.speaking = false
	fh.speaking = true
	var rx0 := rx_of(g, 0)
	var sent0: int = h.voice.sent
	var got := await wait_for(func(): return rx_of(g, 0) > rx0 + 20 and listen(g, 0) > 0.02, 20000)
	ok("guest_hears_the_host_open_mic", got, "rx %d->%d sent %d->%d heard %f" % [rx0, rx_of(g, 0), sent0, h.voice.sent, listen(g, 0)])
	ok("host_sent_packets_open_mic", h.voice.sent > sent0 + 20, "%d -> %d" % [sent0, h.voice.sent])

	# ---- push to talk gates the sending ----
	var hs: Node = await settings_of(h)
	h._as_seat()
	hs._voice_set("mode", "ptt")
	Seats.current = 0
	ok("ptt_selected", not h.voice.open_mic)
	await run_for(1200) # the packets already in flight, and the gate's own hangover
	var before: int = h.voice.sent
	var rxb := rx_of(g, 0)
	await run_for(2500)
	ok("ptt_up_sends_nothing", h.voice.sent == before, "sent %d -> %d while the key was up" % [before, h.voice.sent])
	ok("ptt_up_guest_gets_nothing_new", rx_of(g, 0) <= rxb + 3, "rx %d -> %d" % [rxb, rx_of(g, 0)])
	key_v(h, true)
	var talk := await wait_for(func(): return h.voice.sent > before + 20, 8000)
	ok("ptt_down_sends", talk, "sent %d -> %d" % [before, h.voice.sent])
	ok("ptt_down_guest_receives", await wait_for(func(): return rx_of(g, 0) > rxb + 15, 8000), "rx %d -> %d" % [rxb, rx_of(g, 0)])
	key_v(h, false)
	await run_for(1200)
	var after: int = h.voice.sent
	await run_for(2000)
	ok("ptt_released_stops_sending", h.voice.sent == after, "sent %d -> %d after the release" % [after, h.voice.sent])

	# ---- the guest's volume for the host reaches the remote bus ----
	var gs: Node = await settings_of(g)
	g._as_seat()
	gs._voice_set("vol_1", 35)
	Seats.current = 0
	var rem: Variant = g.voice.remote(0)
	ok("guest_volume_reaches_the_remote_bus", rem != null and is_equal_approx(rem.volume, 0.35), str(rem.volume if rem != null else "no remote"))

	# ---- turning it off leaves the chat; the other side sees it go ----
	h._as_seat()
	hs._voice_set("on", false)
	Seats.current = 0
	ok("host_voice_off", await wait_for(func(): return h.voice.state == VoiceChat.State.OFF, 10000), vstate(h))
	ok("guest_sees_the_host_leave_the_chat", await wait_for(func(): return not g.voice.remote_seats().has(0) or g.voice.peers_keyed() == 0, 15000), str(g.voice.remote_seats()))
	ok("guest_voice_goes_on", g.voice.state == VoiceChat.State.ON)

	# ---- a Local game: no voice node, no voice line ----
	t._as_seat()
	t.playing_local = true
	t._on_status({"in_room": true, "host": true, "partner": true, "room": "ABCD", "settings": {}})
	Seats.current = 0
	ok("local_game_has_no_voice_node", t.voice == null)
	t._as_seat()
	t._voice_sync()
	Seats.current = 0
	ok("local_game_voice_sync_does_nothing", t.voice == null)
	finish()
