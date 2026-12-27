# SPDX-License-Identifier: GPL-3.0-or-later

## The portal's voice chat.
## One node per online room. It is OFF when it is made (voice is off when a room opens): join asks the relay for a voice token, and
## from then on the microphone is open (the voice gate decides what is sent; push-to-talk is an option).
## 
##   microphone -> AudioEffectCapture on a muted bus -> VoiceEcho (what the speaker plays taken out, 48 kHz) -> VoiceEncoder (Opus) -> voice gate -> [sealed] -> UDP
##   what the speaker plays: an AudioEffectCapture at the end of Master (the game, the interface, the partners), times Master's volume
##   UDP -> [opened] -> one jitter buffer + VoiceDecoder per remote seat (FEC/PLC) -> one AudioStreamGenerator + bus per seat
## 
## The room's TCP line is not owned here: the host gives `send_line` (a Callable taking one message dictionary) and feeds every line
## the relay or a partner sends to on_line. A Local game on one computer never has voice: `local_game = true` makes join refuse, so no
## `voice` message is ever sent there. main.gd leaves it false when the Local game's players are on different devices (Wi-Fi or hotspot),
## whose in-app relay (relay.gd) answers `voice` itself and forwards the UDP packets.
## 
## Messages on the line (docs/protocol.md): `voice` and `voice_peer` are the relay's; `vc` is the portal's own, a peer message the relay
## forwards untouched ({k:"pk", seat, pk} a public key, {k:"key", seat, to, n, c} a sealed sending key, {k:"in", seat} "my player
## touched the game": the input half of the idle rule).
## 
## End-to-end encryption: every player draws a secret X25519 key and a random 32-byte SENDING key when it joins; it announces
## its public key, and sends its sending key to each peer sealed under the pair's shared secret. A packet's payload is
## hi16 || XChaCha20-Poly1305(sending key, nonce = hi16 || seq16 in the last four bytes, AD = version || seq || hi16, Opus packet).
## The relay and the forwarder see headers and ciphertext only.
extends Node

const Jitter := preload("res://voice_jitter.gd")
const SoundPrefs := preload("res://sound_prefs.gd")

const VERSION := 1
const T_AUDIO := 0x01
const SEATS := 3 # a room has no more: a partner's message about any other seat is nobody's
const T_HELLO := 0x02
const T_AUDIO_OUT := 0x81
const T_HELLO_ACK := 0x82
const RATE := 48000
const FRAME := 960 # 20 ms at 48 kHz
const HELLO_MS := 15000 # NAT keepalive, once the forwarder answered
const BIND_RETRY_MS := 500 # hellos until the first answer
const ACK_TIMEOUT_MS := 3000 # no 0x82 this long after a hello: the address changed, ask for a new token
const GIVE_UP_MS := 10000 # no answer at all this long after the token: UDP does not get through
const INPUT_BEAT_MS := 30000 # "my player touched the game" goes to the room at most this often
const TALK_MS := 400 # a seat is "talking" this long after its last packet
const BITRATE := 32000 # 24000 cut everything over 8 kHz (a 9 kHz tone came out 35 dB down); 32000 keeps it to 12 kHz and more
const NOISE_LEVEL := 3 # the default of noise_level: WebRTC NS target 21 dB
const LEVEL_DB := -30.0 # the speech level the sender's leveller aims at (dBFS RMS); the receiver's +14 dB then plays it at -16, over the game
const PRE_ROLL_FRAMES := 5 # 20 ms frames kept back while the gate is closed and sent first when it opens
# Loudness: every remote seat's bus sends to one mix bus, <prefix>Mix, whose chain is AudioEffectAmplify (the fixed
# gain) then AudioEffectHardLimiter. The per-player setting stays on the seat bus beneath it, so a saved 100 % hears the gain and 200 % is
# caught by the limiter instead of clipping the output. Game and Master volumes are untouched.
const GAIN_DB := 14.0 # the factory boost of the remote voice over the raw decoded level
const CEILING_DB := -1.0 # the limiter's ceiling

enum State { OFF, JOINING, QUEUED, ON }

signal state_changed(state: int)
signal peer_changed(seat: int, on: bool)
signal udp_blocked() # the forwarder never answered: this network has no UDP (the fallback of the notes applies)
signal released(why: String) # left the voice chat: off, idle, input_idle, left

# set by the host
var send_line: Callable = Callable() # (msg: Dictionary)
var host := "" # the relay's host (the voice port comes in the `voice` reply)
var local_game := false # a Local game on one computer (no other device): voice is never offered, nothing is ever sent
var bus_prefix := "Voice" # bus names: <prefix>Mic, <prefix>Out<seat>
var use_microphone := true # false: nothing feeds the mic bus (the checks play a fake microphone into it)
var capture_output := false # the checks: an AudioEffectCapture on each remote seat's bus and one at the end of the mix bus
var gain_db := GAIN_DB # the fixed boost of the mix bus (the checks set 0 to prove the loudness check notices)
var mix_capture: AudioEffectCapture = null # the checks: the mix bus after the gain and the limiter
var encrypt := true
var echo_cancel := true # false: the microphone goes to the encoder untouched (the checks prove the echo with it)
var noise_level := NOISE_LEVEL # the noise suppressor ahead of the encoder (WebRTC NS target 0..3 = 6, 12, 18, 21 dB; -1 off); it lives in VoiceEcho, so echo_cancel false skips it too
var level_db := LEVEL_DB # the leveller after the noise suppressor (VoiceEcho.set_level_target; -100 = off); like the suppressor it lives in VoiceEcho
var bitrate := BITRATE # the Opus target in bit/s (the echo check pins the 24000 its envelope rows were calibrated at)
var open_mic := true # false: push-to-talk, ptt_down says when
var ptt_down := false
var volumes := {} # seat -> linear volume (0..2), the player's per-player setting; a seat not listed plays at 1.0
var muted := false
var gate_db := -45.0 # the voice gate opens above this level (dBFS of a 20 ms frame)
var hangover_ms := 300
var input_idle_ms := 600000 # the idle rule: no game input from any player for this long and the slot is released
var drop_in_pct := 0 # the checks: drop this share of incoming voice packets on purpose
var drop_seed := 12345
var tamper_in_pct := 0 # the checks: flip one bit of this share of incoming packets (the AEAD must reject each)
var mic_tap: Callable = Callable() # the checks: called with every captured buffer before it is encoded
var out_tap: Callable = Callable() # the checks: called with (seat, frames, frames already queued ahead) for every decoded block handed to a seat's output

var state := State.OFF
var seat := -1
var token := PackedByteArray()
var port := 0
var udp_ok := false
var blocked := false
var input_level_db := -180.0 # the encoder's last frame level (the mic meter)
var period := 0 # the largest capture chunk seen, in mix-rate samples: the device period

var _udp := PacketPeerUDP.new()
var _enc: VoiceEncoder = null
var _mic_cap: AudioEffectCapture = null
var _mic_player: AudioStreamPlayer = null
var _echo: RefCounted = null # VoiceEcho, made by name: a native library from before it still has voice
var _ref_cap: AudioEffectCapture = null # what the mixer sends to the speaker, taken in the same mix steps as _mic_cap
var _lost := Vector2i.ZERO # frames each capture had thrown away at the last look
var _seq := 0
var _hi := 0
var _gate_until := 0
var _was_open := false
var _pre_roll: Array = [] # the last PRE_ROLL_FRAMES packets the closed gate kept back (PackedByteArray each)
var _pre_back := 0 # a pre-roll packet being sent: how many 20 ms frames before the current one it was made (the checks place it on the clock)
var _last_hello := 0
var _proof := PackedByteArray() # the number the forwarder asked back from this address (docs/protocol.md, "UDP packets")
var _hello_pending := 0 # when the unanswered hello went out (0 = none)
var _sent_at := 0 # when the last audio packet went out (0 = none since the chat was joined)
var _asked_at := 0 # a lost hello answer asked for a new token then: GIVE_UP_MS counts from there, not from the old grant
var _joined_at := 0
var _last_input := 0
var _last_beat := 0
var _peer_input := {} # seat -> last "in" (ms)
var _remotes := {} # seat -> Remote
var _rng := 0
var _crypto := Crypto.new()
var _secret := PackedByteArray()
var _pk := PackedByteArray()
var _send_key := PackedByteArray()
var _peer_pk := {} # seat -> PackedByteArray
var _recv_key := {} # seat -> PackedByteArray (that seat's sending key)
var _levels := 0

# counters
var sent := 0 # audio packets sent
var hellos := 0
var acks := 0
var rebinds := 0
var gate_frames_open := 0
var gate_frames_closed := 0
var rejected := 0 # packets that failed the AEAD tag
var datagrams := 0 # audio datagrams that came from the forwarder
var tampered := 0 # packets the checks damaged on purpose (a subset of what `rejected` counts)
var no_key := 0 # packets from a seat whose key had not arrived
var enc_us := 0
var enc_n := 0


class Remote:
	extends RefCounted
	var seat := 0
	var jitter: RefCounted
	var decoder: VoiceDecoder
	var player: AudioStreamPlayer
	var playback: AudioStreamGeneratorPlayback
	var bus_name := ""
	var capture: AudioEffectCapture = null
	var capacity := 0
	var rx := 0 # packets that reached the jitter buffer
	var injected := 0 # dropped on purpose before it
	var last_ms := 0
	var volume := 1.0
	var dec_us := 0
	var dec_n := 0
	var skips_at_start := 0
	var ring_sum := 0 # frames queued in the output ring at every block pushed (mean fill)
	var ring_n := 0


func _ready() -> void:
	set_process(true)


func _exit_tree() -> void:
	_teardown()


# ---- the host API ------------------------------------------------------------------------------------------------------------

## Joins the voice chat. False (and nothing sent) in a Local game, with no line, or when already in it.
func join() -> bool:
	if local_game or not send_line.is_valid() or state != State.OFF:
		return false
	if not ClassDB.class_exists("VoiceEncoder"):
		return false # the native extension is missing: no voice
	if not _setup_audio():
		return false
	_set_state(State.JOINING)
	_last_input = _now()
	send_line.call({"t": "voice"})
	return true


## Leaves the voice chat (the player's choice, or the host closing the room)
func leave(why := "off") -> void:
	if state == State.OFF:
		return
	if send_line.is_valid() and not local_game and why != "left":
		send_line.call({"t": "voice", "off": true})
	_teardown()
	_set_state(State.OFF)
	released.emit(why)


## Every line the relay or a partner sent: the voice ones are used, the others ignored
func on_line(msg: Dictionary) -> void:
	if state == State.OFF or local_game:
		return
	match str(msg.get("t", "")):
		"voice":
			if msg.has("from"):
				return # a partner's message in a trio room is never the relay's answer
			if msg.get("token") is String and str(msg.token).length() == 32:
				_granted(msg)
			elif msg.has("queued"):
				_set_state(State.QUEUED)
			elif is_same(msg.get("off", false), true) and msg.has("why"):
				var why := str(msg.why)
				_teardown()
				_set_state(State.OFF)
				released.emit(why)
		"voice_peer":
			if msg.has("from") or not (msg.get("seat") is int or msg.get("seat") is float):
				return
			var s := int(msg.seat)
			var on: bool = is_same(msg.get("on", false), true)
			if on:
				if state == State.ON:
					_announce() # a newcomer needs the public key
			else:
				_forget(s)
			peer_changed.emit(s, on)
		"vc":
			if state == State.ON:
				_on_vc(msg)


## The player touched the game (a key, a button, a tap): keeps the voice slot alive
func note_input() -> void:
	_last_input = _now()


func set_volume(for_seat: int, linear: float) -> void:
	volumes[for_seat] = clampf(linear, 0.0, 2.0)
	var r: Remote = _remotes.get(for_seat)
	if r != null:
		r.volume = clampf(linear, 0.0, 2.0)
		_apply_volume(r)


## How many peers' sending keys have arrived (a room is ready for talk when this is every other seat)
func peers_keyed() -> int:
	return _recv_key.size()


func is_talking(for_seat: int) -> bool:
	var r: Remote = _remotes.get(for_seat)
	return r != null and _now() - r.last_ms <= TALK_MS


## The player's own voice is going out now: an audio packet left within the last TALK_MS
func is_sending() -> bool:
	return state == State.ON and _sent_at > 0 and _now() - _sent_at <= TALK_MS


func remote_seats() -> Array:
	return _remotes.keys()


func remote(for_seat: int) -> Remote:
	return _remotes.get(for_seat)


func mix_bus_name() -> String:
	return bus_prefix + "Mix"


func mic_bus_name() -> String:
	return bus_prefix + "Mic"


func stats() -> Dictionary:
	var rem := {}
	for s: int in _remotes:
		var r: Remote = _remotes[s]
		var d: Dictionary = r.jitter.stats()
		d["rx"] = r.rx
		d["injected"] = r.injected
		d["unaccounted"] = r.jitter.unaccounted()
		d["dec_us_avg"] = float(r.dec_us) / maxi(r.dec_n, 1)
		d["ring_avg_ms"] = float(r.ring_sum) / maxi(r.ring_n, 1) * 1000.0 / RATE
		d["skips"] = r.playback.get_skips() - r.skips_at_start if r.playback != null else 0
		rem[str(s)] = d
	return {
		"seat": seat, "sent": sent, "hellos": hellos, "acks": acks, "rebinds": rebinds, "datagrams": datagrams, "rejected": rejected, "tampered": tampered, "no_key": no_key,
		"gate_open": gate_frames_open, "gate_closed": gate_frames_closed, "period": period, "udp_ok": udp_ok, "blocked": blocked,
		"enc_us_avg": float(enc_us) / maxi(enc_n, 1), "remotes": rem,
		"echo": {} if _echo == null else {"on": _echo.is_engaged(), "delay_ms": _echo.get_delay_ms(), "us_per_10ms": _echo.get_usec_per_frame(), "starved": _echo.get_starved(), "ns_us_per_10ms": _echo.get_noise_usec_per_frame() if _echo.has_method("get_noise_usec_per_frame") else 0.0},
	}


# ---- state -----------------------------------------------------------------------------------------------------------------------

static func _now() -> int:
	return Time.get_ticks_msec()


func _set_state(s: int) -> void:
	if s == state:
		return
	state = s
	state_changed.emit(s)


func _granted(msg: Dictionary) -> void:
	var tk := str(msg.token).hex_decode()
	if tk.size() != 16:
		return
	var again := state == State.ON # a new token for a changed network: the keys stay
	token = tk
	port = _whole(msg.get("port"), 0)
	if msg.get("seat") is int or msg.get("seat") is float:
		seat = int(msg.seat)
	_udp.close()
	# a UDP socket takes only an address, and a real server is given by its name; IPv4 because the relay's voice socket is (server/voice.mjs)
	var ip := host if host.is_valid_ip_address() else IP.resolve_hostname(host, IP.TYPE_IPV4)
	if _udp.connect_to_host(ip, port) != OK:
		leave("left")
		return
	udp_ok = false
	_proof = PackedByteArray()
	_joined_at = _now()
	_last_hello = 0
	_hello_pending = 0
	_set_state(State.ON)
	_hello()
	if encrypt and not again:
		_make_keys()
	_announce()


func _setup_audio() -> bool:
	_enc = VoiceEncoder.new()
	var mix := int(AudioServer.get_mix_rate())
	if echo_cancel and ClassDB.class_exists("VoiceEcho"):
		_echo = ClassDB.instantiate("VoiceEcho")
		if _echo.setup(mix) != 0:
			_echo = null # a mix rate the canceller has no framing for (none of Godot's drivers picks one by itself): voice without it
		elif _echo.has_method("set_noise_level"):
			_echo.set_noise_level(noise_level) # a native library from before the suppressor has none
		if _echo != null and _echo.has_method("set_level_target"):
			_echo.set_level_target(level_db)
	if _enc.setup(mix if _echo == null else RATE, bitrate, 20, 5) != 0:
		_enc = null
		_echo = null
		return false
	var mic_bus := mic_bus_name()
	var idx := _add_bus(mic_bus)
	AudioServer.set_bus_mute(idx, true) # the player never hears themselves; a muted bus still feeds its capture
	_mic_cap = AudioEffectCapture.new()
	_mic_cap.buffer_length = 1.0
	AudioServer.add_bus_effect(idx, _mic_cap)
	if _echo != null:
		_ref_cap = AudioEffectCapture.new()
		_ref_cap.buffer_length = 1.0
		AudioServer.add_bus_effect(AudioServer.get_bus_index("Master"), _ref_cap)
		_align_captures()
	if use_microphone:
		_mic_player = AudioStreamPlayer.new()
		_mic_player.stream = AudioStreamMicrophone.new()
		_mic_player.bus = mic_bus
		add_child(_mic_player)
		_mic_player.play()
	_rng = drop_seed
	return true


# The microphone and the speaker captures start empty at the same mix step: from then on every step gives both the same number of frames
func _align_captures() -> void:
	AudioServer.lock()
	_mic_cap.clear_buffer()
	_ref_cap.clear_buffer()
	_lost = Vector2i(_mic_cap.get_discarded_frames(), _ref_cap.get_discarded_frames())
	AudioServer.unlock()


# The volume Master applies after its effects (its capture is one): 0 when the player muted the window
func _speaker_gain() -> float:
	var i := AudioServer.get_bus_index("Master")
	return 0.0 if AudioServer.is_bus_mute(i) else db_to_linear(AudioServer.get_bus_volume_db(i))


func _remove_ref_capture() -> void:
	var i := AudioServer.get_bus_index("Master")
	for k in range(AudioServer.get_bus_effect_count(i) - 1, -1, -1):
		if _ref_cap != null and AudioServer.get_bus_effect(i, k) == _ref_cap:
			AudioServer.remove_bus_effect(i, k)
	_ref_cap = null


func _add_bus(bus_name: String) -> int:
	var i := AudioServer.get_bus_index(bus_name)
	if i >= 0:
		return i
	i = AudioServer.bus_count
	AudioServer.add_bus(i)
	AudioServer.set_bus_name(i, bus_name)
	return i


# The shared bus the seats' buses send to: gain, then a limiter; created with the first remote seat, below every seat bus in the chain
func _ensure_mix_bus() -> void:
	var mix_name := mix_bus_name()
	if AudioServer.get_bus_index(mix_name) >= 0:
		return
	SoundPrefs.ensure_buses() # the mix bus sends to the voice category bus (sound_prefs.gd), after its gain and limiter
	var idx := _add_bus(mix_name)
	AudioServer.set_bus_send(idx, SoundPrefs.VOICE_BUS)
	var amp := AudioEffectAmplify.new()
	amp.volume_db = gain_db
	AudioServer.add_bus_effect(idx, amp)
	var lim := AudioEffectHardLimiter.new()
	lim.pre_gain_db = 0.0
	lim.ceiling_db = CEILING_DB
	AudioServer.add_bus_effect(idx, lim)
	mix_capture = null
	if capture_output:
		mix_capture = AudioEffectCapture.new()
		mix_capture.buffer_length = 1.0
		AudioServer.add_bus_effect(idx, mix_capture)


func _remove_bus(bus_name: String) -> void:
	var i := AudioServer.get_bus_index(bus_name)
	if i >= 0:
		AudioServer.remove_bus(i)


func _teardown() -> void:
	_udp.close()
	if _mic_player != null:
		_mic_player.stop()
		_mic_player.queue_free()
		_mic_player = null
	for s: int in _remotes.keys():
		_drop_remote(s)
	_remotes.clear()
	_remove_bus(mix_bus_name())
	mix_capture = null
	if _mic_cap != null:
		_remove_bus(mic_bus_name())
	_mic_cap = null
	_remove_ref_capture()
	_echo = null
	_enc = null
	token = PackedByteArray()
	udp_ok = false
	blocked = false
	_secret = PackedByteArray()
	_pk = PackedByteArray()
	_send_key = PackedByteArray()
	_peer_pk.clear()
	_recv_key.clear()
	_peer_input.clear()
	_pre_roll = []
	_was_open = false
	_sent_at = 0


func _forget(s: int) -> void:
	_drop_remote(s)
	_remotes.erase(s)
	_peer_pk.erase(s)
	_recv_key.erase(s)
	_peer_input.erase(s)


func _drop_remote(s: int) -> void:
	var r: Remote = _remotes.get(s)
	if r == null:
		return
	if r.player != null:
		r.player.stop()
		r.player.queue_free()
	_remove_bus(r.bus_name)
	r.decoder = null


# ---- the keys ----------------------------------------------------------------------------------------------------------------

func _make_keys() -> void:
	if not ClassDB.class_exists("VoiceCrypto"):
		encrypt = false # an extension without the cipher cannot seal: the chat would run in the clear, so it does not run
		leave("left")
		return
	_secret = _crypto.generate_random_bytes(32)
	_pk = VoiceCrypto.public_key(_secret)
	_send_key = _crypto.generate_random_bytes(32)


func _announce() -> void:
	if encrypt and _pk.size() == 32 and seat >= 0:
		send_line.call({"t": "vc", "k": "pk", "seat": seat, "pk": _pk.hex_encode()})


# A number of a message, or `def` when that field holds anything else
static func _whole(v: Variant, def: int) -> int:
	return int(v) if v is int or v is float else def


func _on_vc(msg: Dictionary) -> void:
	# a trio relay stamps `from` on what it forwards: that, not the claimed seat, says who sent it
	var who: Variant = msg.get("from", msg.get("seat"))
	var from := int(who) if (who is int or who is float) else -1
	if from < 0 or from >= SEATS or from == seat:
		return
	match str(msg.get("k", "")):
		"in":
			_peer_input[from] = _now()
		"pk":
			if not encrypt or _pk.size() != 32:
				return
			var pk := str(msg.get("pk", "")).hex_decode()
			if pk.size() != 32:
				return
			var known: PackedByteArray = _peer_pk.get(from, PackedByteArray())
			if known == pk:
				return
			var first := known.is_empty()
			_peer_pk[from] = pk
			if first:
				_announce() # a peer not heard yet needs the public key too, and BEFORE the key sealed to its own: the line keeps the order
			_send_key_to(from, pk)
		"key":
			if not encrypt or _whole(msg.get("to"), -1) != seat or not _peer_pk.has(from):
				return
			var shared := VoiceCrypto.shared_key(_secret, _peer_pk[from])
			var plain := VoiceCrypto.open(shared, str(msg.get("n", "")).hex_decode(), _key_ad(from, seat), str(msg.get("c", "")).hex_decode())
			if plain.size() == 32:
				_recv_key[from] = plain


func _key_ad(from: int, to: int) -> PackedByteArray:
	return PackedByteArray([0x76, 0x63, 0x6b, from & 0xff, to & 0xff]) # "vck" || from || to


func _send_key_to(to: int, pk: PackedByteArray) -> void:
	var shared := VoiceCrypto.shared_key(_secret, pk)
	if shared.is_empty():
		return # a bad (low-order) public key
	var nonce := _crypto.generate_random_bytes(24)
	var sealed := VoiceCrypto.seal(shared, nonce, _key_ad(seat, to), _send_key)
	send_line.call({"t": "vc", "k": "key", "seat": seat, "to": to, "n": nonce.hex_encode(), "c": sealed.hex_encode()})


static func _nonce(hi: int, sq: int) -> PackedByteArray:
	var n := PackedByteArray()
	n.resize(24)
	n[20] = hi >> 8
	n[21] = hi & 0xff
	n[22] = sq >> 8
	n[23] = sq & 0xff
	return n


static func _audio_ad(sq: int, hi: int) -> PackedByteArray:
	return PackedByteArray([VERSION, sq >> 8, sq & 0xff, hi >> 8, hi & 0xff])


# ---- the frame loop ---------------------------------------------------------------------------------------------------------------

func _process(_delta: float) -> void:
	if state != State.ON:
		return
	var now := _now()
	_net_tick(now)
	_receive(now)
	_mic_tick(now)
	_out_tick()
	_idle_tick(now)


func _hello() -> void:
	_put(T_HELLO, _proof)
	hellos += 1
	_last_hello = _now()
	if _hello_pending == 0:
		_hello_pending = _last_hello


func _put(type: int, payload: PackedByteArray) -> void:
	var w := PackedByteArray([VERSION, type])
	w.append_array(token)
	w.append(_seq >> 8)
	w.append(_seq & 0xff)
	w.append_array(payload)
	_udp.put_packet(w)


func _net_tick(now: int) -> void:
	if not udp_ok:
		if now - _last_hello >= BIND_RETRY_MS:
			_hello()
		if not blocked and now - maxi(_joined_at, _asked_at) > GIVE_UP_MS:
			blocked = true
			udp_blocked.emit()
		return
	if _hello_pending != 0 and now - _hello_pending > ACK_TIMEOUT_MS:
		# the forwarder stopped answering: the NAT mapping or the network changed. A new token binds the new address.
		udp_ok = false
		rebinds += 1
		_asked_at = now
		_hello_pending = 0
		send_line.call({"t": "voice"})
		return
	if now - _last_hello >= HELLO_MS:
		_hello()


func _receive(now: int) -> void:
	while _udp.get_available_packet_count() > 0:
		var p := _udp.get_packet()
		if p.size() < 5 or p[0] != VERSION:
			continue
		var sq := (p[3] << 8) | p[4]
		match p[1]:
			T_HELLO_ACK:
				seat = p[2]
				acks += 1
				_hello_pending = 0
				if p.size() > 5: # the online forwarder sends no voice to an address before it brings this number back
					if not udp_ok and _proof != p.slice(5):
						_proof = p.slice(5)
						_hello()
				elif not udp_ok:
					udp_ok = true
					blocked = false
					_last_hello = now
			T_AUDIO_OUT:
				datagrams += 1
				_on_audio(p[2], sq, p.slice(5), now)


func _on_audio(from: int, sq: int, payload: PackedByteArray, now: int) -> void:
	if from == seat:
		return
	if encrypt and not _recv_key.has(from):
		no_key += 1 # a seat that took no part in the key exchange: nothing of it is played, and it gets no output bus
		return
	var r: Remote = _remotes.get(from)
	if r == null:
		r = _new_remote(from)
		if r == null:
			return
	if drop_in_pct > 0:
		_rng = (_rng * 1103515245 + 12345) & 0x7fffffff
		if (_rng >> 16) % 100 < drop_in_pct:
			r.injected += 1
			return
	var opus := payload
	if tamper_in_pct > 0 and encrypt and payload.size() > 2:
		_rng = (_rng * 1103515245 + 12345) & 0x7fffffff
		if (_rng >> 16) % 100 < tamper_in_pct:
			payload = payload.duplicate()
			payload[payload.size() / 2] ^= 0x01
			tampered += 1
	if encrypt:
		var key: PackedByteArray = _recv_key[from]
		if payload.size() <= 2 + 16:
			rejected += 1
			return
		var hi := (payload[0] << 8) | payload[1]
		opus = VoiceCrypto.open(key, _nonce(hi, sq), _audio_ad(sq, hi), payload.slice(2))
		if opus.is_empty():
			rejected += 1
			return
	r.rx += 1
	r.last_ms = now
	r.jitter.push(sq, opus)


func _new_remote(from: int) -> Remote:
	var r := Remote.new()
	r.seat = from
	r.decoder = VoiceDecoder.new()
	if r.decoder.setup(20) != 0:
		return null
	r.jitter = Jitter.new(_CountingDecoder.new(r))
	r.bus_name = "%sOut%d" % [bus_prefix, from]
	_ensure_mix_bus()
	var idx := _add_bus(r.bus_name)
	AudioServer.set_bus_send(idx, mix_bus_name())
	if capture_output:
		r.capture = AudioEffectCapture.new()
		r.capture.buffer_length = 1.0
		AudioServer.add_bus_effect(idx, r.capture)
	r.player = AudioStreamPlayer.new()
	var g := AudioStreamGenerator.new()
	g.mix_rate = RATE
	g.buffer_length = 0.25 # room for a device period (the headless Dummy driver mixes 93 ms at a time) and the jitter margin
	r.player.stream = g
	r.player.bus = r.bus_name
	add_child(r.player)
	r.playback = SoundPrefs.play_generated(r.player)
	r.capacity = r.playback.get_frames_available()
	r.skips_at_start = r.playback.get_skips()
	_remotes[from] = r
	r.volume = clampf(float(volumes.get(from, 1.0)), 0.0, 2.0)
	_apply_volume(r)
	return r


func _apply_volume(r: Remote) -> void:
	var i := AudioServer.get_bus_index(r.bus_name)
	if i >= 0:
		AudioServer.set_bus_volume_db(i, linear_to_db(maxf(r.volume, 0.0001)))
		AudioServer.set_bus_mute(i, r.volume <= 0.0) # 0 % is silence, whatever the gain beneath


# Times the decoder (the native class) and hands the jitter buffer the same two calls it knows
class _CountingDecoder:
	extends RefCounted
	var r: Remote

	func _init(remote_: Remote) -> void:
		r = remote_

	func decode(pk: PackedByteArray) -> PackedVector2Array:
		var f := r.decoder.decode(pk)
		r.dec_us += r.decoder.get_last_usec()
		r.dec_n += 1
		return f

	func recover(next_pk: PackedByteArray) -> PackedVector2Array:
		return r.decoder.recover(next_pk)


# Mic -> encoder -> gate -> network
func _mic_tick(now: int) -> void:
	if _mic_cap == null or _enc == null:
		return
	if _echo != null:
		var lost := Vector2i(_mic_cap.get_discarded_frames(), _ref_cap.get_discarded_frames())
		if lost.x - _lost.x != lost.y - _lost.y: # a stalled app filled one capture before the other: they no longer match
			_align_captures()
			_echo.drop_pending()
			return
		_lost = lost
	var n := _mic_cap.get_frames_available()
	if _echo != null:
		n = mini(n, _ref_cap.get_frames_available())
	if n <= 0:
		return
	period = maxi(period, n)
	var buf := _mic_cap.get_buffer(n)
	_mic_feed(buf, _ref_cap.get_buffer(n) if _echo != null else PackedVector2Array(), now)


# One captured buffer through the canceller, the encoder and the gate. Split from _mic_tick so the checks can feed it frame by frame on a simulated
# clock (`now`, in ms), with the speaker capture `ref` of the same length, instead of depending on how the frames of a loaded machine fall
func _mic_feed(buf: PackedVector2Array, ref: PackedVector2Array, now: int) -> void:
	if mic_tap.is_valid():
		mic_tap.call(buf)
	if _echo == null:
		_enc.push_frames(buf)
	else:
		_enc.push_mono(_echo.process(buf, ref, _speaker_gain()))
	while true:
		var pk := _enc.pop_packet()
		if pk.is_empty():
			break
		enc_us += _enc.get_last_usec()
		enc_n += 1
		input_level_db = _enc.get_level_db()
		if _gate_open(input_level_db, now):
			gate_frames_open += 1
			if not _was_open and sent > 0:
				_skip_seq(Jitter.SPURT_SKIP) # tells the receivers a talk spurt starts here: a pause, not a late packet
			if not _was_open and open_mic and udp_ok:
				for k in _pre_roll.size(): # the first syllable begins before the gate notices it
					_pre_back = _pre_roll.size() - k
					_send_audio(_pre_roll[k])
				_pre_back = 0
			_was_open = true
			if udp_ok:
				_send_audio(pk)
			_pre_roll = []
		else:
			gate_frames_closed += 1
			_was_open = false
			if muted:
				_pre_roll = [] # muted means muted: the pre-roll must not send it when the mute goes off
				continue
			_pre_roll.append(pk)
			if _pre_roll.size() > PRE_ROLL_FRAMES:
				_pre_roll.pop_front()


func _gate_open(level: float, now: int) -> bool:
	if muted:
		return false
	if not open_mic:
		if ptt_down:
			_gate_until = now + hangover_ms
	elif level >= gate_db:
		_gate_until = now + hangover_ms
	return now < _gate_until


func _skip_seq(n: int) -> void:
	_seq += n
	if _seq > 0xffff:
		_hi = (_hi + 1) & 0xffff
		_seq &= 0xffff


func _send_audio(opus: PackedByteArray) -> void:
	var payload := opus
	if encrypt:
		if _send_key.is_empty():
			return
		var sealed := VoiceCrypto.seal(_send_key, _nonce(_hi, _seq), _audio_ad(_seq, _hi), opus)
		payload = PackedByteArray([_hi >> 8, _hi & 0xff])
		payload.append_array(sealed)
	_put(T_AUDIO, payload)
	sent += 1
	_sent_at = _now()
	_seq = (_seq + 1) & 0xffff
	if _seq == 0:
		_hi = (_hi + 1) & 0xffff


# Jitter buffers -> the output generators: only what the device will take soon sits in the ring (the rest waits in the jitter buffer,
# where it can still be dropped); the mixer pulls a whole device period at once, so the ring holds that period and one frame
func _out_tick() -> void:
	var per48 := int(ceil(float(maxi(period, 1024)) * RATE / AudioServer.get_mix_rate()))
	var want := FRAME + per48
	for s: int in _remotes:
		var r: Remote = _remotes[s]
		while r.capacity - r.playback.get_frames_available() < want and r.playback.get_frames_available() >= FRAME:
			var f: Variant = r.jitter.pull(int(float(r.capacity - r.playback.get_frames_available()) * 1000.0 / RATE))
			if f == null:
				break
			r.ring_sum += r.capacity - r.playback.get_frames_available()
			r.ring_n += 1
			if out_tap.is_valid():
				out_tap.call(s, f, r.capacity - r.playback.get_frames_available())
			r.playback.push_buffer(f)


# The slot rule, input half: no game input from any player of the room for input_idle_ms and the voice slot goes
func _idle_tick(now: int) -> void:
	if now - _last_input < INPUT_BEAT_MS and now - _last_beat >= INPUT_BEAT_MS and send_line.is_valid() and not local_game:
		_last_beat = now
		send_line.call({"t": "vc", "k": "in", "seat": seat})
	var newest := maxi(_last_input, _joined_at)
	for s: int in _peer_input:
		newest = maxi(newest, int(_peer_input[s]))
	if now - newest > input_idle_ms:
		leave("input_idle")
