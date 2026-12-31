# SPDX-License-Identifier: GPL-3.0-or-later

## The portal's client of the relay's viewer channel (relay contract v3, docs/protocol.md). A second connection, apart from the game's own:
##   view {room, seat, pub?} -> viewing {...}; then `fr {w,h,z,d}` frames. A fighter's portal opens it with pub = true and publishes its frames
##   (the relay passes them to that seat's viewers); the reserve's portal opens it plain and receives them.
## A picture for one pair of eyes (`closed`, the partner's screen in a room of two): both sides name the seat's secret and ask the relay to hold
## to it (`private`). Without the secret, or from a relay that does not answer that it does (an older one), nothing leaves and nothing is shown.
## A battle picture's publisher is told how many watch its seat (`viewers`): at 0 it sends nothing. A relay that says no number (an older one)
## is sent to all the time.
## Of the partner's screen one picture at most is on its way: each carries its number (`i`) and the next waits for the viewer's `got`, so that
## a slow line never holds old ones that would arrive after Stop.
## Non-blocking: poll every frame. Writes keep only the newest unsent frame (a slow link never builds a queue), and a lost link is retried.
extends RefCounted

const Codec := preload("res://battle_codec.gd")
const PING_MS := 30000
const RETRY_MS := 2000
const MAX_IN := 200000
const MAX_LINES := 32 # read in one poll; the rest waits for the next one, so that a server's flood of tiny lines never holds a frame
const GOT_MS := 2000 # how long an unconfirmed picture holds the next one back; longer after one that nobody confirms, or that was slow ...
const GOT_MAX_MS := 30000 # ... up to this

var host := ""
var port := 0
var room := ""
var seat := 0
var key := "" # the seat's secret the relay gave with `joined`, if it gave one
var pub := false
var closed := false # the partner's screen: only with the relay's word that it asks both sides for the secret
var whom := "" # ... and, publishing it, the relay's name (`pid`) of the one partner it is for ("" = whoever sits there as it opens)
var live := false # `viewing` was answered
var watchers := -1 # publishing a battle's picture: the viewers of the seat, as the relay counts them; -1 = it has not said
var risen := false # one more is watching than before: the next picture leaves at once, also of a still screen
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
var _more := false # whole lines are left in `_in`
var _number := 0 # of the last picture handed over
var _due := {} # the ones on their way, not confirmed yet: number -> when it left (one; two or three when the first ones take over GOT_MS)
var _due_ms := 0 # when the last one left
var _got_ms := GOT_MS
var _say_got := 0 # the viewer's: the picture to confirm


func start(h: String, p: int, room_code: String, seat_no: int, publish: bool, secret := "", private := false, to := "") -> void:
	key = secret
	whom = to
	host = h
	port = p
	room = room_code
	seat = seat_no
	pub = publish
	closed = private
	_pending = "" # a frame of the battle before is not this one's first
	error_code = ""
	_stopped = false
	_next_try = 0
	_got_ms = GOT_MS
	_drop()
	if closed and key == "": # the relay gave no secret: it is older than this
		_refuse("old_relay")


## Never waits for the other end: a goodbye that does not fit is not said, the closed connection says it
func stop() -> void:
	if _tcp != null and live and _out.is_empty():
		_tcp.put_partial_data('{"t":"leave"}\n'.to_utf8_buffer())
	_stopped = true
	_pending = ""
	_drop()


func same_as(h: String, p: int, room_code: String, seat_no: int, publish: bool, secret := "", private := false, to := "") -> bool:
	return not _stopped and host == h and port == p and room == room_code and seat == seat_no and pub == publish and closed == private \
			and (not closed or (key == secret and whom == to))


## The frame that waits to be written is not sent any more
func forget() -> void:
	_pending = ""


## The newest frame replaces any frame still waiting to be written.
func publish(msg: Dictionary) -> void:
	if not pub or msg.is_empty():
		return
	var m := {"t": "fr", "w": msg.w, "h": msg.h, "z": msg.z, "d": msg.d}
	if closed:
		_number += 1
		m["i"] = _number
	_pending = JSON.stringify(m) + "\n"


## Whether the relay said that nobody watches the battle this publishes: no picture is worth encoding
func unwatched() -> bool:
	return watchers == 0


## `viewers` of `viewing`, `n` of `viewers`. Anything that is not a count changes nothing, and the partner's screen does not go by it
func _watched(n: Variant) -> void:
	if not pub or closed or not (n is int or n is float) or n < 0 or n > 0x7fffffff:
		return
	if int(n) > maxi(watchers, 0):
		risen = true
	watchers = int(n)
	if watchers == 0:
		_pending = ""


## Whether a picture handed over now would leave now: none waits here, and the last one of the partner's screen was confirmed
func ready() -> bool:
	return live and _out.is_empty() and _pending == "" and not _waits(Time.get_ticks_msec())


func _waits(now: int) -> bool:
	return not _due.is_empty() and now - _due_ms < _got_ms


## A confirmation covers the pictures before it too. How long it took says how long to wait for the next one
func _confirmed(i: int, now: int) -> void:
	if not _due.has(i):
		return
	_got_ms = clampi((now - int(_due[i])) * 2, GOT_MS, GOT_MAX_MS)
	for n: int in _due.keys():
		if n <= i:
			_due.erase(n)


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
		_tcp.set_no_delay(true) # frames are small and late ones are worthless: never held back to fill a packet
		var m := {"t": "view", "room": room, "seat": seat}
		if pub:
			m["pub"] = true
		if key != "":
			m["k"] = key
		if closed:
			m["private"] = true
			if pub and whom != "":
				m["to"] = whom
		_out = (JSON.stringify(m) + "\n").to_utf8_buffer()
	if live and now - _last_io > PING_MS and _out.is_empty():
		_out = '{"t":"ping"}\n'.to_utf8_buffer()
		_last_io = now
	if _out.is_empty() and _say_got > 0 and live:
		_out = ('{"t":"got","i":%d}\n' % _say_got).to_utf8_buffer()
		_say_got = 0
	if _out.is_empty() and _pending != "" and live and not _waits(now):
		_out = _pending.to_utf8_buffer()
		_pending = ""
		frames_out += 1
		if closed:
			if not _due.is_empty(): # the one before was never confirmed (a lost line, or a very slow one): this one waits longer
				_got_ms = mini(_got_ms * 2, GOT_MAX_MS)
			_due[_number] = now
			_due_ms = now
	if not _out.is_empty():
		var r := _tcp.put_partial_data(_out)
		if r[0] != OK:
			_drop()
			_next_try = now + RETRY_MS
			return
		_out = _out.slice(r[1])
	if _more:
		_lines()
		return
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
		if not _more and _in.size() > MAX_IN:
			_drop()
			_next_try = now + RETRY_MS


func _lines() -> void:
	var from := 0
	var newest := {}
	for _i in MAX_LINES:
		var nl := _in.find(10, from)
		if nl < 0:
			break
		var line := _in.slice(from, nl).get_string_from_utf8()
		from = nl + 1
		var m = JSON.parse_string(line)
		if not m is Dictionary:
			continue
		match m.get("t"):
			"viewing":
				if closed and not (m.get("private") is bool and m["private"]):
					_refuse("old_relay")
					_drop()
					return
				live = true
				_watched(m.get("viewers"))
			"viewers":
				_watched(m.get("n"))
			"fr":
				if closed and not live:
					continue
				frames_in += 1
				newest = m
				var i = m.get("i")
				if closed and not pub and (i is int or i is float) and i >= 1 and i <= 0x7fffffff:
					_say_got = int(i)
			"got":
				var i = m.get("i")
				if (i is int or i is float) and i >= 1 and i <= _number:
					_confirmed(int(i), Time.get_ticks_msec())
			"error":
				live = false
				_refuse(str(m.get("code", "error")))
		if _tcp == null: # the answer closed this connection, or began another
			return
	_in = _in.slice(from)
	_more = _in.find(10) >= 0
	if not newest.is_empty() and on_frame.is_valid():
		on_frame.call(newest) # of several that came at once only the last is worth the work


func _refuse(code: String) -> void:
	error_code = code
	if on_refused.is_valid():
		on_refused.call(code)


func _drop() -> void:
	if _tcp != null:
		_tcp.disconnect_from_host()
	_tcp = null
	live = false
	_asked = false
	_more = false
	watchers = -1
	risen = false
	_due = {}
	_say_got = 0
	_in = PackedByteArray()
	_out = PackedByteArray()
