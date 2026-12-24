# SPDX-License-Identifier: GPL-3.0-or-later

## The portal's client of the relay's viewer channel (relay contract v3, docs/protocol.md). A second connection, apart from the game's own:
##   view {room, seat, pub?} -> viewing {...}; then `fr {w,h,z,d}` frames. A fighter's portal opens it with pub = true and publishes its frames
##   (the relay passes them to that seat's viewers); the reserve's portal opens it plain and receives them.
## Non-blocking: poll every frame. Writes keep only the newest unsent frame (a slow link never builds a queue), and a lost link is retried.
extends RefCounted

const Codec := preload("res://battle_codec.gd")
const PING_MS := 30000
const RETRY_MS := 2000
const MAX_IN := 200000

var host := ""
var port := 0
var room := ""
var seat := 0
var key := "" # the seat's secret the relay gave with `joined`, if it gave one
var pub := false
var live := false # `viewing` was answered
var on_refused := Callable() # called once with the relay's error code
var error_code := "" # the relay's last refusal (a closed room, a bad seat...); no retry after one
var frames_in := 0
var frames_out := 0
var on_frame := Callable() # (msg: Dictionary)
var _tcp: StreamPeerTCP = null
var _in := PackedByteArray()
var _out := PackedByteArray()
var _pending := "" # the newest frame line not yet written
var _next_try := 0
var _last_io := 0
var _stopped := true
var _asked := false


func start(h: String, p: int, room_code: String, seat_no: int, publish: bool, secret := "") -> void:
	key = secret
	host = h
	port = p
	room = room_code
	seat = seat_no
	pub = publish
	_pending = "" # a frame of the battle before is not this one's first
	error_code = ""
	_stopped = false
	_next_try = 0
	_drop()


func stop() -> void:
	if _tcp != null and live:
		_tcp.put_data('{"t":"leave"}\n'.to_utf8_buffer())
	_stopped = true
	_drop()


func same_as(h: String, p: int, room_code: String, seat_no: int, publish: bool) -> bool:
	return not _stopped and host == h and port == p and room == room_code and seat == seat_no and pub == publish


## The newest frame replaces any frame still waiting to be written.
func publish(msg: Dictionary) -> void:
	if not pub or msg.is_empty():
		return
	_pending = JSON.stringify({"t": "fr", "w": msg.w, "h": msg.h, "z": msg.z, "d": msg.d}) + "\n"


func poll() -> void:
	if _stopped or error_code != "":
		return
	var now := Time.get_ticks_msec()
	if _tcp == null:
		if now < _next_try:
			return
		_tcp = StreamPeerTCP.new()
		if _tcp.connect_to_host(host, port) != OK:
			_drop()
			_next_try = now + RETRY_MS
			return
		_last_io = now
	_tcp.poll()
	match _tcp.get_status():
		StreamPeerTCP.STATUS_CONNECTING:
			if now - _last_io > 5000:
				_drop()
				_next_try = now + RETRY_MS
		StreamPeerTCP.STATUS_CONNECTED:
			_io(now)
		_:
			_drop()
			_next_try = now + RETRY_MS


func _io(now: int) -> void:
	if not _asked:
		_asked = true
		var m := {"t": "view", "room": room, "seat": seat}
		if pub:
			m["pub"] = true
		if key != "":
			m["k"] = key
		_out = (JSON.stringify(m) + "\n").to_utf8_buffer()
	if live and now - _last_io > PING_MS and _out.is_empty():
		_out = '{"t":"ping"}\n'.to_utf8_buffer()
		_last_io = now
	if _out.is_empty() and _pending != "" and live:
		_out = _pending.to_utf8_buffer()
		_pending = ""
		frames_out += 1
	if not _out.is_empty():
		var r := _tcp.put_partial_data(_out)
		if r[0] != OK:
			_drop()
			_next_try = now + RETRY_MS
			return
		_out = _out.slice(r[1])
	var avail := _tcp.get_available_bytes()
	if avail > 0:
		var g := _tcp.get_partial_data(mini(avail, 65536))
		if g[0] != OK:
			_drop()
			_next_try = now + RETRY_MS
			return
		_in.append_array(g[1])
		_last_io = now
		_lines()
		if _in.size() > MAX_IN:
			_drop()
			_next_try = now + RETRY_MS



func _lines() -> void:
	while true:
		var nl := _in.find(10)
		if nl < 0:
			return
		var line := _in.slice(0, nl).get_string_from_utf8()
		_in = _in.slice(nl + 1)
		var m = JSON.parse_string(line)
		if not m is Dictionary:
			continue
		match m.get("t"):
			"viewing":
				live = true
			"fr":
				frames_in += 1
				if on_frame.is_valid():
					on_frame.call(m)
			"error":
				error_code = str(m.get("code", "error"))
				live = false
				if on_refused.is_valid():
					on_refused.call(error_code)


func _drop() -> void:
	if _tcp != null:
		_tcp.disconnect_from_host()
	_tcp = null
	live = false
	_asked = false
	_in = PackedByteArray()
	_out = PackedByteArray()
