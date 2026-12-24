# SPDX-License-Identifier: GPL-3.0-or-later

## The phone server of one seat: a phone on the same Wi-Fi opens a link
## (or scans its QR), the page joins over a WebSocket and from then on sends its keys. Off until a seat turns it on; start/stop are the
## only way it listens.
##   - binds ONE private LAN IPv4 (never 0.0.0.0) on PORT_BASE + seat, refuses peers that are not on a private range, checks Host and Origin
##   - pairing: a 128-bit token in the link's fragment (the page sends it in its first message, so it never travels in a request line or a
##     log) or the 4-character code typed on the phone; 3 wrong codes renew the code; the token is renewed on every Open and Disconnect
##   - one phone per seat: a second one is refused (503) until the first is disconnected
##   - handle() is the pure part: a request head and the peer's address in, the response bytes out; no socket, so node tests drive it
extends RefCounted

const WsFraming := preload("res://ws_framing.gd")
const Portal := preload("res://portal.gd")

signal phone_connected(from: String, agent: String) # the page's first message carried a good token or code
signal phone_disconnected(why: String)
signal changed # the listener, the token, the code or the phone changed (the QR screen and the Settings row redraw)

static var PORT_BASE: int = Portal._env_port("COOP_PHONE_PORT_BASE", 8765) # seat n listens on PORT_BASE + n (a check may set COOP_PHONE_PORT_BASE)
const ALPHABET := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789" # relay.gd's room-code alphabet (no 0/O, 1/I)
const CODE_LEN := 4
const CODE_TRIES := 3 # wrong codes before the code is renewed
const BACKOFF_FREE := 2 # a mistyped code or two is free: a first-time user retypes at once
const BACKOFF_MAX_S := 300 # from the next wrong code on, the address waits 1, 2, 4, ... seconds (at most this) before its next code counts
const PAGE_DIR := "res://phone/" # the pad page a file that is not there is a 404
const FILES := {"/": ["index.html", "text/html; charset=utf-8"], "/phone.js": ["phone.js", "text/javascript; charset=utf-8"],
	"/phone.css": ["phone.css", "text/css; charset=utf-8"], "/manifest.webmanifest": ["manifest.webmanifest", "application/manifest+json"],
	"/pad.js": ["pad.js", "text/javascript; charset=utf-8"], "/av.js": ["av.js", "text/javascript; charset=utf-8"], "/wake.webm": ["wake.webm", "video/webm"],
	# the pictures carry a .bin suffix on disk so the export does not try to import them
	"/apple-touch-icon.png": ["apple-touch-icon.png.bin", "image/png"], "/icon-192.png": ["icon-192.png.bin", "image/png"],
	"/icon-512.png": ["icon-512.png.bin", "image/png"]}
const MAX_HEADER := 8192
const TIMEOUT_MS := 5000 # a client that has not finished its request by then is dropped
const HELLO_MS := 10000 # a socket that has not said hello this long after it took the slot is dropped, whatever else it sends
const MAX_CLIENTS := 16
const STALE_MS := 1500 # a phone socket silent this long is a dead one: the same address may take its place (Wi-Fi came back)
const REMEMBER_MS := 7200000 # 2 h: a phone that joined may rejoin with its key (the Home Screen icon) without a new scan
const MAX_KEYS := 8 # phones remembered per seat (the Home Screen icon rejoins with its key)
const MAX_MSG := 4096 # bytes of one message from the page
const RELEASE_MS := 250 # no keys message for this long: every key is released
const BUTTONS := 0x3FF # the ten GBA buttons
# The picture and the sound
const CODEC_RGB8Z := 1 # RGB8 + zlib deflate, full frames; an unchanged picture is not sent
const MAX_INFLIGHT := 2 # pictures the page has not acknowledged: a third is dropped, never queued
const OUT_CAP := 16384 # bytes still waiting in the out buffer above which no new picture is queued
const AUDIO_CAP := 65536 # ... and above which sound is dropped too (the link is stalled)
const FPS_CHOICES := [60, 30]

var seat := 0
var page_dir := PAGE_DIR # the checks point it at a scratch folder
var ip := ""
var port := 0
var token := ""
var code := ""
var wrong := 0
var _misses := {} # peer address -> {n: wrong codes in a row, until: msec before which its codes are refused}
var last_event := "" # the last line for the Settings row ("Phone connected", "Refused a second phone", ...), English; the UI translates it
var mask := 0
var input_seq := 0
var fps := 60 # the picture rate the page asked for: 60 sends every emulated frame, 30 every second one
var audio_rate := 44100 # the core's sample rate (the welcome tells the page)
var sound_on := false # the page unlocked its audio (it plays the seat's sound, so the PC's bus for this seat is muted)
var stats := {"sent": 0, "bytes": 0, "skipped": 0, "same": 0, "audio_bytes": 0, "audio_dropped": 0, "ms": 0.0, "ms_max": 0.0} # frame path counters
var page_stats := {} # the page's own line (every few seconds): drawn, skipped, underruns, latency

var _server := TCPServer.new()
var _http: Array[Dictionary] = []
var _peer: StreamPeerTCP = null # the phone's socket
var _buf := PackedByteArray()
var _out := PackedByteArray()
var _live := false
var _from := ""
var _seen := 0
var _adopted := 0 # when the socket took the slot
var _last_keys_ms := 0
var _frag := PackedByteArray()
var _frag_op := 0
var _frag_open := false # a fragmented message has started and not ended
var _unacked: Array[int] = [] # frame numbers sent and not yet acknowledged
var _frame_no := 0
var _tick := 0
var _last_raw := PackedByteArray()
var _sent_seq := -1
var _keys := {} # key -> tick (ms) it is good until: the phones that joined, for REMEMBER_MS; cleared by Disconnect


func _init(seat_no := 0) -> void:
	seat = seat_no
	port = PORT_BASE + seat_no
	renew()


# ---- the address ----

static func private_v4(a: String) -> bool:
	var p := a.split(".")
	if p.size() != 4:
		return false
	var o0 := int(p[0])
	var o1 := int(p[1])
	return o0 == 10 or (o0 == 172 and o1 >= 16 and o1 <= 31) or (o0 == 192 and o1 == 168)


## A peer may be on any private range (also link-local, loopback and IPv6 ULA/link-local), never a public address
static func private_peer(a: String) -> bool:
	if private_v4(a) or a.begins_with("169.254.") or a == "127.0.0.1" or a == "::1":
		return true
	var l := a.to_lower().trim_prefix("::ffff:")
	return private_v4(l) or l.begins_with("fc") or l.begins_with("fd") or l.begins_with("fe80:")


static func candidates() -> PackedStringArray:
	var out := PackedStringArray()
	for x in IP.get_local_addresses():
		if private_v4(x):
			out.append(x)
	return out


## Prefer 192.168/16 (home routers), then 10/8, then 172.16/12; skip Docker's usual 172.17-172.18 bridges. "" when there is none.
static func pick_ip(list: PackedStringArray = candidates()) -> String:
	for pre in ["192.168.", "10.", "172."]:
		for x in list:
			if x.begins_with(pre) and not (x.begins_with("172.17.") or x.begins_with("172.18.")):
				return x
	return ""


# ---- listening ----

## Listen on one address (default: the picked private IPv4) and this seat's port. OK, or the Godot error; ERR_UNAVAILABLE: no private address.
func start(on_ip := "") -> int:
	stop()
	ip = on_ip if on_ip != "" else pick_ip()
	if ip == "":
		return ERR_UNAVAILABLE
	var err := _server.listen(port, ip)
	if err != OK:
		ip = ""
		return err
	renew()
	changed.emit()
	return OK


func stop() -> void:
	drop_phone("the server stopped")
	_server.stop()
	for c in _http:
		(c.peer as StreamPeerTCP).disconnect_from_host()
	_http.clear()
	ip = ""
	changed.emit()


func running() -> bool:
	return _server.is_listening()


func connected() -> bool:
	return _live


func phone_from() -> String:
	return _from if _live else ""


## A fresh token and code (the QR screen opens, the phone is disconnected)
func renew() -> void:
	token = Crypto.new().generate_random_bytes(16).hex_encode()
	new_code()


func new_code() -> void:
	var b := Crypto.new().generate_random_bytes(CODE_LEN)
	code = ""
	for x in b:
		code += ALPHABET[x % ALPHABET.length()]
	wrong = 0


## The link the QR carries. The token is in the fragment: the browser never sends it in a request.
func link() -> String:
	return "http://%s:%d/#t=%s" % [ip, port, token]


## The same page without the token, for a phone that cannot scan: the page asks for the code
func plain_link() -> String:
	return "http://%s:%d/" % [ip, port]


# ---- the pure part ----

## One request head (CRLF lines, no body) from `peer_addr` -> {"code": HTTP code, "bytes": the whole response, "upgrade": bool, "key": the
## WebSocket key when the answer is the 101}. The caller sends "bytes" and, when "upgrade" is true, keeps the socket as the phone's.
func handle(request: String, peer_addr: String) -> Dictionary:
	var lines := request.split("\r\n")
	var parts := lines[0].split(" ")
	var h := WsFraming.headers(lines)
	if not private_peer(peer_addr):
		return _no(403, "Forbidden", "peer %s is not on a private range" % peer_addr)
	if parts.size() != 3 or h.has("") or not str(parts[2]).begins_with("HTTP/1."):
		return _no(400, "Bad request", "malformed request")
	if str(h.get("host", "")).to_lower() != "%s:%d" % [ip, port]: # anti DNS rebinding: the Host is the address the QR carried, exactly
		return _no(403, "Forbidden", "Host %s" % h.get("host", "?"))
	var path := str(parts[1]).get_slice("?", 0)
	if path == "/ws" and WsFraming.is_upgrade(request):
		return _upgrade(h, parts[0], peer_addr)
	if parts[0] != "GET" and parts[0] != "HEAD":
		return _no(405, "Method not allowed", "method %s" % parts[0])
	if path == "/seat": # the page asks why its socket was refused: a browser cannot read the 503. It says no more than the 503 does
		var busy := _peer != null and not _replaceable(peer_addr)
		return {"code": 200, "bytes": WsFraming.response(200, "text/plain", ("busy" if busy else "free").to_utf8_buffer(), _csp(), parts[0] == "HEAD"), "upgrade": false, "key": ""}
	if not FILES.has(path):
		return _no(404, "Not found", "")
	var f: Array = FILES[path]
	var body := FileAccess.get_file_as_bytes(page_dir.path_join(f[0]))
	if body.is_empty():
		return _no(404, "Not found", "")
	return {"code": 200, "bytes": WsFraming.response(200, f[1], body, _csp(), parts[0] == "HEAD"), "upgrade": false, "key": ""}


func _csp() -> String:
	return "default-src 'self'; img-src 'self' blob: data:; media-src 'self' blob:; connect-src 'self' ws://%s:%d; style-src 'self'; frame-ancestors 'none'" % [ip, port]


func _no(c: int, text: String, why: String) -> Dictionary:
	if why != "":
		last_event = "Refused a request: " + why
	return {"code": c, "bytes": WsFraming.response(c, "text/plain", text.to_utf8_buffer(), _csp()), "upgrade": false, "key": ""}


func _upgrade(h: Dictionary, method: String, peer_addr := "") -> Dictionary:
	var key := str(h.get("sec-websocket-key", ""))
	if method != "GET" or str(h.get("sec-websocket-version", "")) != "13" or not WsFraming.key_ok(key) or not "upgrade" in str(h.get("connection", "")).to_lower():
		return _no(400, "Bad request", "not a WebSocket handshake")
	if str(h.get("origin", "")) != "http://%s:%d" % [ip, port]:
		return _no(403, "Forbidden", "Origin %s" % h.get("origin", "none"))
	if _replaceable(peer_addr):
		drop_phone("replaced by a new connection from the same address")
	if _peer != null:
		return _no(503, "A phone is already connected", "a second phone (one phone per seat)")
	return {"code": 101, "bytes": WsFraming.switching(key), "upgrade": true, "key": key}


## The seat's socket is this same address and has been silent long enough to be a dead one
func _replaceable(peer_addr: String) -> bool:
	return _peer != null and _from == peer_addr and Time.get_ticks_msec() - _seen > STALE_MS


## The page's first message {"t": "hello", "token": ..., "code": ...}: true when it may join. A wrong code counts; after two free ones the address waits 1, 2, 4... s; the third wrong one renews the code.
func hello_ok(d: Dictionary, from := "") -> bool:
	if from == "":
		from = _from
	var t := str(d.get("token", ""))
	if t != "" and t == token:
		return true
	var k := str(d.get("key", ""))
	if k != "" and _keys.has(k) and Time.get_ticks_msec() < int(_keys[k]):
		return true
	var c := str(d.get("code", ""))
	var locked: bool = c != "" and Time.get_ticks_msec() < int(_misses.get(from, {}).get("until", 0))
	if c != "" and not locked and c.to_upper() == code:
		_misses.erase(from)
		return true
	if c != "": # a wrong code, or any code from an address still waiting out its last wrong one (even a right code does not count yet)
		if not locked:
			var m: Dictionary = _misses.get(from, {"n": 0, "until": 0})
			m.n = int(m.n) + 1
			m.until = Time.get_ticks_msec() + (0 if int(m.n) <= BACKOFF_FREE else 1000 * mini(BACKOFF_MAX_S, 1 << mini(int(m.n) - BACKOFF_FREE - 1, 9)))
			_misses[from] = m
			if _misses.size() > 64:
				_misses.erase(_misses.keys()[0])
		wrong += 1
		if wrong >= CODE_TRIES:
			new_code()
			last_event = "Three wrong codes: the code was renewed"
			changed.emit()
	return false


## Whole seconds before this address's codes count again (0: now)
func lock_left(from: String) -> int:
	return maxi(0, ceili((int(_misses.get(from, {}).get("until", 0)) - Time.get_ticks_msec()) / 1000.0))


## The keys message [1][mask u16][seq u16] -> {"mask", "seq"}, {} when it is not one
static func parse_keys(p: PackedByteArray) -> Dictionary:
	if p.size() >= 5 and p[0] == 1:
		return {"mask": (p[1] | (p[2] << 8)) & BUTTONS, "seq": p[3] | (p[4] << 8)}
	return {}


## The mask the seat ORs in: the phone's last keys, or 0 once it has been silent for RELEASE_MS (a dropped Wi-Fi must not hold a key down)
func current_mask(now := Time.get_ticks_msec()) -> int:
	if not _live or now - _last_keys_ms > RELEASE_MS:
		return 0
	return mask


# ---- the sockets ----

func poll() -> void:
	if not _server.is_listening():
		return
	_accept()
	_poll_http()
	_poll_phone()


func _accept() -> void:
	while _server.is_connection_available():
		var peer := _server.take_connection()
		if peer == null:
			break
		if not private_peer(peer.get_connected_host()) or _http.size() >= MAX_CLIENTS:
			last_event = "Refused a connection from %s" % peer.get_connected_host()
			peer.disconnect_from_host()
			continue
		_http.append({"peer": peer, "buf": PackedByteArray(), "t0": Time.get_ticks_msec()})


func _poll_http() -> void:
	var keep: Array[Dictionary] = []
	for c in _http:
		var peer: StreamPeerTCP = c.peer
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			continue
		if c.has("out"): # answered: what is left of the answer goes out as the device takes it, then the line closes
			if _send_answer(c):
				keep.append(c)
			continue
		var buf: PackedByteArray = c.buf
		var n := peer.get_available_bytes()
		if n > 0:
			buf.append_array(peer.get_data(n)[1])
			c.buf = buf # a packed array in a dictionary is a copy once read out
		var end := WsFraming.head_end(buf)
		if end < 0:
			if buf.size() > MAX_HEADER:
				c["out"] = WsFraming.response(431, "text/plain", "Request too large".to_utf8_buffer(), _csp())
				c.t0 = Time.get_ticks_msec()
				if _send_answer(c):
					keep.append(c)
			elif Time.get_ticks_msec() - int(c.t0) > TIMEOUT_MS:
				peer.disconnect_from_host()
			else:
				keep.append(c)
			continue
		var r := handle(buf.slice(0, end + 4).get_string_from_utf8(), peer.get_connected_host())
		if r.upgrade:
			_adopt(peer, buf.slice(end + 4))
			_out = r.bytes # the handshake goes first, then whatever is queued behind it
			_flush()
		else:
			c["out"] = r.bytes
			c.t0 = Time.get_ticks_msec()
			if _send_answer(c):
				keep.append(c)
	_http = keep


# One non-blocking write of an HTTP answer. True while some is left; the line is closed when it is all out, or after TIMEOUT_MS with no progress
func _send_answer(c: Dictionary) -> bool:
	var peer: StreamPeerTCP = c.peer
	var out: PackedByteArray = c.out
	var r: Array = peer.put_partial_data(out)
	if r[0] == OK and int(r[1]) > 0:
		out = out.slice(int(r[1]))
		c.out = out
		c.t0 = Time.get_ticks_msec()
	if r[0] != OK or out.is_empty() or Time.get_ticks_msec() - int(c.t0) > TIMEOUT_MS:
		peer.disconnect_from_host()
		return false
	return true


func _adopt(peer: StreamPeerTCP, rest: PackedByteArray) -> void:
	WsFraming.no_delay(peer) # a picture or sound chunk must leave now, not wait for the phone's delayed ACK
	_peer = peer
	_buf = rest
	_out = PackedByteArray()
	_frag = PackedByteArray()
	_frag_open = false
	_live = false
	_av_reset()
	_from = peer.get_connected_host()
	_seen = Time.get_ticks_msec()
	_adopted = _seen


func drop_phone(why: String) -> void:
	if _peer == null:
		return
	var was := _live
	_peer.disconnect_from_host()
	_peer = null
	_live = false
	_buf = PackedByteArray()
	_out = PackedByteArray()
	_av_reset()
	mask = 0
	last_event = "Phone disconnected" if was else "Phone refused"
	changed.emit()
	if was:
		phone_disconnected.emit(why)


## The Disconnect button: the phone is dropped and the token and code change, so the old link and the old QR are dead
func disconnect_phone() -> void:
	drop_phone("disconnected by the host")
	_keys.clear()
	renew()
	changed.emit()


func _poll_phone() -> void:
	if _peer == null:
		return
	_peer.poll()
	if _peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		drop_phone("the connection closed")
		return
	var n := _peer.get_available_bytes()
	if n > 0:
		_buf.append_array(_peer.get_data(n)[1])
		_seen = Time.get_ticks_msec()
	if not _read_frames():
		drop_phone("closed by the page")
		return
	if not _live and Time.get_ticks_msec() - _adopted > HELLO_MS:
		drop_phone("no hello")
		return
	_flush()


func _read_frames() -> bool:
	while _peer != null:
		var f := WsFraming.next_frame(_buf, MAX_MSG, _frag.size())
		if f.has("need"):
			return true
		if f.has("error"):
			_out.append_array(WsFraming.close_frame(int(f.error), "protocol error" if int(f.error) == 1002 else "message too big"))
			_flush() # best effort: the socket is closed right after
			return false
		_buf = _buf.slice(int(f.used))
		var op := int(f.op)
		var p: PackedByteArray = f.payload
		if op >= 0x8: # control frames are never fragmented
			match op:
				0x8:
					return false
				0x9:
					send(0xA, p)
			continue
		if op == 0 and not _frag_open: # a continuation of nothing is a protocol error, never the last message again
			_out.append_array(WsFraming.close_frame(1002, "protocol error"))
			_flush()
			return false
		_frag_open = not bool(f.fin)
		if op != 0: # a new message starts
			_frag = PackedByteArray()
			_frag_op = op
		_frag.append_array(p)
		if not bool(f.fin):
			continue
		var whole := _frag
		_frag = PackedByteArray()
		if _frag_op == 0x1:
			if not _on_text(whole.get_string_from_utf8()):
				return false
		elif _frag_op == 0x2:
			_on_binary(whole)
	return false



# A number of the page's message, or `def` when that field holds anything else
static func _num(d: Dictionary, key: String, def := 0.0) -> float:
	var v: Variant = d.get(key)
	return float(v) if v is int or v is float else def


func _on_text(s: String) -> bool:
	var j: Variant = JSON.parse_string(s)
	if not j is Dictionary:
		return false
	var d: Dictionary = j
	match str(d.get("t", "")):
		"hello":
			if _live:
				return true
			if not hello_ok(d):
				# a code from an address that must wait is told to wait: the same answer whether it was the right one or not
				var wait := lock_left(_from) if str(d.get("code", "")) != "" else 0
				send_text({"t": "refused", "wait": wait} if wait > 0 else {"t": "refused"})
				return true
			_live = true
			_last_keys_ms = Time.get_ticks_msec()
			last_event = "Phone connected"
			var key := str(d.get("key", ""))
			if key == "" or not _keys.has(key): # a phone that joined by link or code is given a key to rejoin with
				key = Crypto.new().generate_random_bytes(16).hex_encode()
				if _keys.size() >= MAX_KEYS:
					_keys.erase(_keys.keys()[0])
			_keys[key] = Time.get_ticks_msec() + REMEMBER_MS
			send_text({"t": "welcome", "seat": seat, "key": key, "rate": audio_rate, "fps": fps})
			changed.emit()
			phone_connected.emit(_from, str(d.get("ua", "")).left(160))
		"ping":
			send_text({"t": "pong", "c": d.get("c", 0)})
		"cfg":
			if _live and int(_num(d, "fps", fps)) in FPS_CHOICES:
				fps = int(_num(d, "fps", fps))
				changed.emit()
		"audio":
			if _live and sound_on != is_same(d.get("on"), true):
				sound_on = not sound_on
				changed.emit()
		"stats":
			if _live:
				page_stats = {"shown": int(_num(d, "shown")), "skipped": int(_num(d, "skipped")), "underruns": int(_num(d, "underruns")), "dropped": int(_num(d, "dropped")), "latency_ms": _num(d, "latency_ms")}
		"bye":
			return false
	return true


func _on_binary(p: PackedByteArray) -> void:
	if not _live:
		return
	if p.size() >= 5 and p[0] == 2: # [2][frame no u32]: the page drew that picture, and every older one
		var upto := p.decode_u32(1)
		while not _unacked.is_empty() and _unacked[0] <= upto:
			_unacked.pop_front()
		return
	var k := parse_keys(p)
	if not k.is_empty():
		mask = int(k.mask)
		input_seq = int(k.seq)
		_last_keys_ms = Time.get_ticks_msec()


# ---- the picture and the sound ----
# Frame path: no put_data here (it blocks for over a second once the socket buffer is full); everything goes through send and _flush,
# which use put_partial_data from the portal's own buffer. check_phone.gd scans the text between the FRAME PATH markers for it.
# FRAME PATH BEGIN

func _av_reset() -> void:
	_unacked.clear()
	_frame_no = 0
	_tick = 0
	_last_raw = PackedByteArray()
	_sent_seq = -1
	sound_on = false
	page_stats = {}


## True when a picture handed over now would be sent (the caller can skip reading the screen back otherwise)
func wants_picture() -> bool:
	return _live and _peer != null and _unacked.size() < MAX_INFLIGHT and _out.size() <= OUT_CAP


## One emulated frame's picture. Dropped (never queued) when the page is behind; an unchanged picture is not sent. True when it was queued.
func push_picture(img: Image) -> bool:
	if not _live or _peer == null or img == null or img.is_empty():
		return false # nothing to show (a core already unloaded at quit)
	_tick += 1
	if fps == 30 and _tick % 2 == 0:
		return false
	if _unacked.size() >= MAX_INFLIGHT or _out.size() > OUT_CAP:
		stats.skipped += 1
		return false
	var t0 := Time.get_ticks_usec()
	var src := img
	if img.get_format() != Image.FORMAT_RGB8:
		src = img.duplicate() # the caller keeps its own picture as it is
		src.convert(Image.FORMAT_RGB8)
	var raw := src.get_data()
	if raw == _last_raw and _sent_seq == input_seq:
		stats.same += 1
		return false
	_last_raw = raw
	_sent_seq = input_seq
	var enc := raw.compress(FileAccess.COMPRESSION_DEFLATE) # zlib (78 9c): the browser's "deflate" format
	var msg := PackedByteArray()
	msg.resize(8)
	msg[0] = 1
	msg[1] = CODEC_RGB8Z
	msg.encode_u16(2, input_seq) # lets the page time key -> picture
	msg.encode_u32(4, _frame_no)
	msg.append_array(enc)
	_unacked.append(_frame_no)
	_frame_no = (_frame_no + 1) & 0xFFFFFFFF
	send(0x2, msg)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	stats.sent += 1
	stats.bytes += msg.size()
	stats.ms += ms
	stats.ms_max = maxf(float(stats.ms_max), ms)
	return true


## One emulated frame's sound (the core's stereo floats): 16-bit samples, 176 KB/s. Dropped when the link is stalled.
func push_sound(audio: PackedVector2Array) -> void:
	if not _live or _peer == null or audio.is_empty():
		return
	if _out.size() > AUDIO_CAP:
		stats.audio_dropped += audio.size()
		return
	var n := audio.size()
	var msg := PackedByteArray()
	msg.resize(1 + n * 4)
	msg[0] = 3
	var o := 1
	for v in audio:
		msg.encode_s16(o, clampi(int(v.x * 32767.0), -32768, 32767))
		msg.encode_s16(o + 2, clampi(int(v.y * 32767.0), -32768, 32767))
		o += 4
	stats.audio_bytes += msg.size()
	send(0x2, msg)

# FRAME PATH END


# ---- sending ----

func send_text(d: Dictionary) -> void:
	send(0x1, JSON.stringify(d).to_utf8_buffer())


func send(op: int, payload: PackedByteArray) -> void:
	if _peer == null:
		return
	_out.append_array(WsFraming.frame(op, payload))
	_flush()


## Bytes still waiting in the portal's own buffer (the caller drops a picture instead of queueing it when the Wi-Fi stalls)
func backlog() -> int:
	return _out.size()


func _flush() -> void:
	if _peer == null or _out.is_empty():
		return
	var r: Array = _peer.put_partial_data(_out)
	if r[0] == OK:
		_out = _out.slice(int(r[1]))
