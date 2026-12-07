# SPDX-License-Identifier: GPL-3.0-or-later

## The room relay inside the portal: a GDScript port of server/server.mjs speaking exactly the same protocol
## (docs/protocol.md), so the phone that creates a Local game needs no Node. The Node relay stays as the online server.
## Call listen once, then poll often (every frame); nothing here blocks. Tested by the server's own tests:
## COOP_RELAY=godot node --test server/ (see server/relay-under-test.mjs).
extends RefCounted

const MAX_LINE := 65536
const IDLE_MS := 120000
const MAX_ROOMS := 1000
const ROOM_TTL_MS := 24 * 3600000
const FRAME_MS := 66 # the viewer channel: at most about 15 frames a second from one publisher
const MAX_FRAME := 48 * 1024 # and 48 KB a frame (the encoded line)
const ALPHABET := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789" # no 0/O or 1/I; 32 letters, so a random byte % 32 is unbiased

# Voice (Local game only, docs/protocol.md "Voice"): the UDP forwarder of server/voice.mjs, ported. Same token protocol over the TCP line.
const VOICE_VERSION := 1
const V_AUDIO := 0x01
const V_HELLO := 0x02
const V_AUDIO_OUT := 0x81
const V_HELLO_ACK := 0x82
const V_TOKEN_BYTES := 16
const V_IN_HEADER := 2 + V_TOKEN_BYTES + 2
const V_OUT_HEADER := 2 + 1 + 2
const V_MAX_PACKET := 512
const V_RATE_PPS := 60.0
const V_RATE_BURST := 25.0
const V_RATE_BPS := 16000.0
const V_IDLE_MS := 600000
const V_MAX_PER_POLL := 256 # packets taken from the socket per poll: nothing here blocks

var max_line := MAX_LINE
var idle_ms := IDLE_MS
var room_ttl_ms := ROOM_TTL_MS
var frame_ms := FRAME_MS
# Local game: this relay hosts one room, so a join without a room code ("" as the scanned-QR join sends) enters it: the one with
# somebody in it. The joining phone also uses that join to ask whether the host is in its game yet (no_such_room = not yet).
# Off by default: the online relay never lets anyone into a room they did not name.
var single_room_join := false
# Local game only (single_room_join): a phone that gave the host's Wi-Fi back closes its socket on a network that is already gone, so
# the host never hears it leave, and the host's keepalives forwarded to it keep its idle clock young (`last` counts what is sent too,
# as in the Node relay). Its seat would block the room ("room_full") for many minutes. So here what counts is what a seat was HEARD
# saying: a player in a full room sends something every half second (pk), and every client pings every 30 s.
var stale_ms := 10000 # a seat of a full room silent this long is given to whoever joins now (most likely that same phone again)
var alive_ms := 45000 # a room whose seats were all silent this long is not "the game" for a join without a code
# Local game (single_room_join): a phone that is not this device joins only with the room's secret (KEY_LEN characters of ALPHABET, 70
# bits), sent in the room field as "CODE~KEY" ("~KEY" when it has no code). A seat is never handed to a client without it; one that
# joined with it may come back from the same address without it (the client's own reconnect sends only the code and its seat).
const KEY_LEN := 14
var loopback_is_local := true # false only in a check: its clients dial from 127.0.0.1 and stand for other phones
var log_line := func(_m: String) -> void: pass
# code -> { n: 2|3, seats: [Client|null, Client|null(Client|null)] (seat 0 is the host), saved: the last joint save of each seat,
#           q: the deliveries waiting for each seat ({id, b, from, line}), next: their last id, empty: tick when it
#           was left empty (-1 = never) }. A trio room (create {n:3}) is a mesh of three seats; viewer connections (view) hold no seat.
var rooms := {}
var _server := TCPServer.new()
var _clients: Array[Client] = []
var _crypto := Crypto.new()
var _udp: PacketPeerUDP = null # the voice socket (single_room_join only); null = this relay has no voice
var _voice_port := 0
var voice_idle_ms := V_IDLE_MS
var voice_stats := {"rx": 0, "fwd": 0, "hello": 0, "drop_unknown": 0, "drop_addr": 0, "drop_rate": 0, "drop_size": 0}
var _v_by_token := {} # token hex -> entry {token, c, code, addr, port, tokens, bytes, at, last_audio}
var _v_by_client := {} # Client -> entry
var _v_sweep_at := 0


class Client: # compared by reference
	var peer: StreamPeerTCP
	var buf := PackedByteArray()
	var room := ""
	var seat := 0
	var last := Time.get_ticks_msec()
	var heard := Time.get_ticks_msec() # the last time this client sent something (last also counts what was sent to it)
	var closing := false
	var view = null # a viewer connection (view {room, seat}): {code, seat, pub, last, pending, next}; it holds no seat
	var out := PackedByteArray() # what a viewer has not taken yet


func listen(port: int, bind := "*") -> Error:
	var err := _server.listen(port, bind)
	if err == OK and single_room_join:
		_voice_open(bind)
	return err


func voice_port() -> int:
	return _voice_port


func port() -> int:
	return _server.get_local_port()


func stop() -> void:
	for c in _clients:
		c.peer.disconnect_from_host()
	_clients.clear()
	rooms.clear()
	_server.stop()
	_v_by_token.clear()
	_v_by_client.clear()
	if _udp != null:
		_udp.close()
		_udp = null
	_voice_port = 0


func poll() -> void:
	_voice_poll()
	while _server.is_connection_available():
		var peer := _server.take_connection()
		peer.set_no_delay(true)
		var c := Client.new()
		c.peer = peer
		_clients.append(c)
	for c: Client in _clients.duplicate():
		var peer := c.peer
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_drop(c)
			continue
		var n := peer.get_available_bytes()
		if n > 0:
			var got := peer.get_data(n)
			if got[0] == OK:
				c.last = Time.get_ticks_msec()
				c.heard = c.last
				c.buf.append_array(got[1])
				_read_lines(c)
		if c.view != null:
			_flush(c)
			if c.view.pub and c.view.pending != "" and Time.get_ticks_msec() - c.view.last >= frame_ms:
				var l: String = c.view.pending
				c.view.pending = ""
				_emit(c, l)
		if c.closing or Time.get_ticks_msec() - c.last > idle_ms:
			_drop(c)


func _read_lines(c: Client) -> void:
	var nl := c.buf.find(10)
	while nl >= 0:
		var line := c.buf.slice(0, nl)
		c.buf = c.buf.slice(nl + 1)
		if line.size() > max_line:
			_fail(c, "line_too_long", "message too long")
			c.closing = true
			return
		var text := line.get_string_from_utf8().strip_edges()
		if text != "":
			var j := JSON.new() # not JSON.parse_string: a bad line is a normal outcome, not an engine error
			var msg = j.data if j.parse(text) == OK else null
			if not (msg is Dictionary and msg.get("t") is String):
				_fail(c, "bad_message", 'expected a JSON object with "t"')
			else:
				_handle(c, msg, text)
		nl = c.buf.find(10)
	if c.buf.size() > max_line:
		_fail(c, "line_too_long", "message too long")
		c.closing = true


func _handle(c: Client, msg: Dictionary, text: String) -> void:
	var t: String = msg.t
	if t == "ping":
		_send(c, {"t": "pong"})
	elif t == "leave":
		if c.view != null:
			c.view = null
		else:
			_leave_room(c, true)
	elif t == "view":
		_start_view(c, msg)
	elif c.view != null:
		if t == "fr" and c.view.pub:
			_publish(c, msg, text)
		else:
			_fail(c, "view_only", "a viewer connection only watches")
	elif t == "fr":
		_fail(c, "bad_message", "frames travel on a viewer connection (view)")
	elif t == "create" or t == "join":
		if c.room != "":
			_fail(c, "already_in_room", "you are already in a room")
			return
		_sweep()
		if t == "create":
			if rooms.size() >= MAX_ROOMS:
				_fail(c, "server_busy", "server full")
				return
			var n = msg.get("n")
			if n != null and _int(n) != 2 and _int(n) != 3:
				_fail(c, "bad_message", "n must be 2 or 3")
				return
			var code := _new_code()
			if _int(n) == 3:
				rooms[code] = {"n": 3, "seats": [null, null, null], "saved": [0, 0, 0], "q": [[], [], []], "next": [0, 0, 0], "away": [false, false, false], "empty": -1}
			else:
				rooms[code] = {"n": 2, "seats": [null, null], "saved": [0, 0], "q": [[], []], "next": [0, 0], "empty": -1}
			rooms[code]["key"] = _new_key()
			log_line.call("room %s created" % code)
			_join(c, code, rooms[code], 0)
		else:
			var code := str(msg.get("room", "")).strip_edges().to_upper()
			var key := ""
			if single_room_join:
				var tilde := code.find("~")
				if tilde >= 0:
					key = code.substr(tilde + 1).strip_edges()
					code = code.substr(0, tilde).strip_edges()
			if single_room_join and code == "" and key != "":
				for k: String in rooms: # the secret names the room: no code was typed (the QR carries only the secret)
					if _key_ok(rooms[k], key):
						code = k
						break
				if code == "":
					_fail(c, "bad_key", "that join code is not valid")
					return
			elif code == "" and single_room_join and _is_local(c):
				# this device's own game: the only room somebody is in. A room its players dropped from (the host left its game; it is
				# kept for them to return) is not "the game", so it neither answers a join nor makes a second room count
				var now := Time.get_ticks_msec()
				var live := rooms.keys().filter(func(k: String) -> bool: return rooms[k].seats.any(func(s) -> bool: return s != null and now - s.heard < alive_ms))
				if live.size() == 1:
					code = live[0]
			elif code == "" and single_room_join:
				_fail(c, "bad_key", "a join needs the game's code")
				return
			if not rooms.has(code):
				_fail(c, "no_such_room", "that room does not exist")
				return
			var r: Dictionary = rooms[code]
			if single_room_join and not _authorised(c, r, key):
				log_line.call("room %s: a join without its secret was refused" % code)
				_fail(c, "bad_key", "that join code is not valid")
				return
			var seats: Array = r.seats
			if msg.get("name") is String: # The joiner's look names itself, so the host's save file can say who joined it
				r["guest"] = str(msg.name).strip_edges().left(32)
			# the seat it asks for (coming back after a drop), otherwise the free one
			if single_room_join and not seats.has(null):
				_evict_silent(seats)
			var want = _int(msg.get("seat"))
			var seat: int = want if want != null and want >= 0 and want < r.n and seats[want] == null else _free_seat(r)
			if want == null and r.get("hold", false): # A room made for a host that is not in it yet: seat 0 is the host's (this device), the rest the partner's
				var mine := _is_local(c)
				seat = 0 if mine and seats[0] == null else (_free_seat(r) if mine else (1 if seats[1] == null else -1))
			if seat < 0 and r.n == 3 and want == null:
				# A join with no seat (an app opened again) into a room with no free seat takes the lowest seat reserved for a
				# player who dropped: that is who comes back; the in-session rejoin hands over the same state
				seat = _away_seat(r)
			if seat < 0:
				_fail(c, "room_full", "the room already has three players" if r.n == 3 else "the room already has two players")
				return
			_join(c, code, r, seat)
	elif c.room == "":
		_fail(c, "not_in_room", "join a room first")
	else:
		var r: Dictionary = rooms[c.room]
		if t == "voice": # never forwarded to the partner: the relay answers it itself
			_voice_handle(c, msg, r)
			return
		var me := c.seat
		var to := _targets(r, me, msg)
		if t == "gf":
			# a delivery: kept for each receiver until their joint save says it is in their game, and resent when they ask
			for i: int in to:
				r.next[i] += 1
				var id: int = r.next[i]
				var line := ""
				if r.n == 3 and not msg.has("id") and not msg.has("from"):
					# the original line with from and the id added: Godot's JSON would turn every integer into a float
					line = text.substr(0, text.length() - 1) + ',"from":%d,"id":%d}' % [me, id]
				elif r.n == 2 and not msg.has("id"):
					line = text.substr(0, text.length() - 1) + ',"id":%d}' % id
				else:
					var m2 := msg.duplicate()
					m2["id"] = id
					if r.n == 3:
						m2["from"] = me
					line = JSON.stringify(m2)
				r.q[i].append({"id": id, "b": _int(msg.get("b")), "from": me, "line": line})
				if r.seats[i] != null:
					_send_line(r.seats[i], line)
			return
		if t == "hi":
			var n = _int(msg.get("n"))
			if n == null:
				n = 0
			# this game was loaded again from its save n: what it sent after that save never happened (to either of the others)
			if msg.get("f") is bool and msg.get("f"):
				for i in r.n:
					if i != me:
						r.q[i] = r.q[i].filter(func(it: Dictionary) -> bool: return it.from != me or it.b == null or it.b < n)
			var from = _int(msg.get("q"))
			if from == null:
				from = 0
			for it: Dictionary in r.q[me]:
				if it.id > from:
					_send_line(c, it.line)
			# a game that already applied ids up to q (a room made again): new ids go on after it
			if from > r.next[me]:
				r.next[me] = from
		elif t == "sd":
			# a joint save: its number, and the deliveries now inside that game's save
			var n = _int(msg.get("n"))
			if n != null:
				r.saved[me] = n
				log_line.call("room %s saved %d,%d" % [c.room, r.saved[0], r.saved[1]])
			var upto = _int(msg.get("q"))
			if upto != null:
				r.q[me] = r.q[me].filter(func(it: Dictionary) -> bool: return it.id > upto)
		# any other message goes to the other seats. A pair room forwards the original line, not a re-encoding (Godot's JSON
		# would turn every integer into a float, "3" into "3.0"); a trio room adds from to that line.
		var out := text if r.n == 2 else _with_from(text, msg, me)
		for i: int in to:
			if r.seats[i] != null:
				_send_line(r.seats[i], out)


# Where a game message from `me` goes. A trio room is a mesh: echo:true = all three seats (the sender too, in the order the relay
# took them); to:<seat> = that seat only; otherwise both other seats. A pair room has one other seat.
func _targets(r: Dictionary, me: int, msg: Dictionary) -> Array:
	if r.n == 2:
		return [1 - me]
	if msg.get("echo") is bool and msg.get("echo"):
		return [0, 1, 2]
	var to = _int(msg.get("to"))
	if to != null and to != me and to >= 0 and to < 3:
		return [to]
	var out := []
	for i in 3:
		if i != me:
			out.append(i)
	return out


# The original line with "from" added (appended, so the integers keep their shape); a message that carries its own from is re-encoded
func _with_from(text: String, msg: Dictionary, seat: int) -> String:
	if msg.has("from"):
		var m2 := msg.duplicate()
		m2["from"] = seat
		return JSON.stringify(m2)
	return text.substr(0, text.length() - 1) + ',"from":%d}' % seat


func _occupied(r: Dictionary) -> Array:
	var out := []
	for i in r.seats.size():
		if r.seats[i] != null:
			out.append(i)
	return out


func _trio_msg(r: Dictionary, seat: int, why: String, who: int) -> Dictionary:
	var seats := []
	for s in r.seats:
		seats.append(s != null)
	return {"t": "trio", "seats": seats, "you": seat, "why": why, "who": who}


# Tell every seat how the room stands (why: joined, left, quit; who: the seat concerned)
func _trio_news(r: Dictionary, why: String, who: int) -> void:
	for i in _occupied(r):
		_send(r.seats[i], _trio_msg(r, i, why, who))


# The viewer channel: view {room, seat, pub?} on a connection of its own, which takes no seat. It receives the fr frames of
# seat's screen; with pub:true it is the connection that publishes them (its fr {w,h,z,d} goes out with from: seat).
func _start_view(c: Client, msg: Dictionary) -> void:
	if c.room != "" or c.view != null:
		_fail(c, "already_in_room", "you are already in a room")
		return
	var code := str(msg.get("room", "")).strip_edges().to_upper()
	if not rooms.has(code):
		_fail(c, "no_such_room", "that room does not exist")
		return
	var seat = _int(msg.get("seat"))
	if seat == null or seat < 0 or seat >= rooms[code].n:
		_fail(c, "bad_message", "seat must be a seat of the room")
		return
	var pub: bool = msg.get("pub") is bool and msg.get("pub")
	c.view = {"code": code, "seat": seat, "pub": pub, "last": -1000000, "pending": "", "next": ""}
	_send(c, {"t": "viewing", "room": code, "seat": seat, "pub": pub})


func _publish(c: Client, msg: Dictionary, text: String) -> void:
	var v: Dictionary = c.view
	var line := _with_from(text, msg, v.seat)
	if line.length() + 1 > MAX_FRAME:
		_fail(c, "frame_too_big", "a frame is at most %d bytes" % MAX_FRAME)
		return
	if _int(msg.get("w")) == null or _int(msg.get("h")) == null or not (msg.get("d") is String):
		_fail(c, "bad_message", "fr needs w, h and d")
		return
	if Time.get_ticks_msec() - v.last < frame_ms:
		v.pending = line # too soon: only the newest frame is kept, and goes out when the cap allows (poll)
		return
	_emit(c, line)


func _emit(c: Client, line: String) -> void:
	var v: Dictionary = c.view
	v.last = Time.get_ticks_msec()
	v.pending = "" # a newer frame went out first: the held older one must not follow it
	for w: Client in _clients:
		if w.view != null and not w.view.pub and w.view.code == v.code and w.view.seat == v.seat:
			if w.out.size() > 0:
				w.view.next = line # a reader that is behind gets only the newest frame once it can take more
			else:
				w.out = (line + "\n").to_utf8_buffer()
				_flush(w)


func _flush(w: Client) -> void:
	for _i in 2:
		if w.out.size() == 0:
			if w.view.next == "":
				return
			w.out = (str(w.view.next) + "\n").to_utf8_buffer()
			w.view.next = ""
		if w.peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		var res := w.peer.put_partial_data(w.out)
		if res[0] != OK:
			return
		w.out = w.out.slice(res[1])
		w.last = Time.get_ticks_msec()
		if w.out.size() > 0:
			return


# JSON numbers arrive as floats: an integer value is an integer, anything else is null
func _int(v) -> Variant:
	if v is int:
		return v
	if v is float and is_finite(v) and v == floorf(v):
		return int(v)
	return null


# A room whose players dropped is kept (they come back to their seat, the deliveries wait) for room_ttl_ms
func _sweep() -> void:
	var now := Time.get_ticks_msec()
	for code: String in rooms.keys():
		var e: int = rooms[code].empty
		if e >= 0 and now - e > room_ttl_ms:
			rooms.erase(code)
			log_line.call("room %s expired" % code)


# The seat a newcomer gets: the lowest one that is empty and not reserved for a player who only dropped (trio rooms)
func _free_seat(r: Dictionary) -> int:
	for i in r.seats.size():
		if r.seats[i] == null and not (r.has("away") and r.away[i]):
			return i
	return -1


# The lowest seat nobody holds that is reserved for a player who dropped (trio rooms), or -1
func _away_seat(r: Dictionary) -> int:
	for i in r.seats.size():
		if r.seats[i] == null and r.has("away") and r.away[i]:
			return i
	return -1


func _join(c: Client, code: String, r: Dictionary, seat: int) -> void:
	r.seats[seat] = c
	if r.has("away"):
		r.away[seat] = false
	r.empty = -1
	c.room = code
	c.seat = seat
	if r.n == 3:
		var saved := 1 << 40
		var others := []
		for i in _occupied(r):
			saved = mini(saved, r.saved[i])
			if i != seat:
				others.append(i)
		_send(c, {"t": "joined", "room": code, "host": seat == 0, "peer": not others.is_empty(), "saved": saved, "n": 3, "seat": seat})
		for i: int in others:
			_send(r.seats[i], {"t": "peer_joined", "seat": seat})
		_trio_news(r, "joined", seat)
		return
	var other = r.seats[1 - seat]
	_send(c, {"t": "joined", "room": code, "host": seat == 0, "peer": other != null, "saved": mini(r.saved[0], r.saved[1])})
	if other != null:
		_send(other, {"t": "peer_joined"})


# quit: the player left on purpose ("leave"); otherwise their connection dropped and the seat waits for them
func _leave_room(c: Client, quit := false) -> void:
	var code := c.room
	if code == "":
		return
	_voice_release(c, "left")
	c.room = ""
	if not rooms.has(code):
		return
	var r: Dictionary = rooms[code]
	if r.n == 3:
		_leave_trio(c, code, r, quit)
		return
	r.seats[c.seat] = null
	var other = r.seats[1 - c.seat]
	if other == null and quit:
		rooms.erase(code)
		log_line.call("room %s closed" % code)
		return
	if other == null:
		r.empty = Time.get_ticks_msec()
		return
	_send(other, {"t": "peer_left", "quit": true} if quit else {"t": "peer_left"})
	if not quit:
		return
	# the pair is over: what was kept for it goes, and if the host left the one who remains becomes it
	r.saved = [0, 0]
	r.q = [[], []]
	r.next = [0, 0]
	if c.seat == 0:
		r.seats = [other, null]
		other.seat = 0
		_send(other, {"t": "promoted"})


# A seat that leaves a trio room is freed. Nobody is promoted (seat numbers stay: the game layer decides who plays);
# both other seats get peer_left and then `trio`. Leaving on purpose forgets what was kept for the seat.
func _leave_trio(c: Client, code: String, r: Dictionary, quit: bool) -> void:
	var seat := c.seat
	r.seats[seat] = null
	r.away[seat] = not quit # a seat that only dropped stays reserved for its player until they quit or the room closes
	if _occupied(r).is_empty():
		if quit:
			rooms.erase(code)
			log_line.call("room %s closed" % code)
		else:
			r.empty = Time.get_ticks_msec()
		return
	if quit:
		r.saved[seat] = 0
		r.q[seat] = []
		r.next[seat] = 0
	for i in _occupied(r):
		_send(r.seats[i], {"t": "peer_left", "quit": true, "seat": seat} if quit else {"t": "peer_left", "seat": seat})
	_trio_news(r, "quit" if quit else "left", seat)


# A full room of the Local game: the partner's seat first, then the host's, is freed if it has been silent for stale_ms (dropped,
# not "leave": the room and what was kept for the pair stay, and the one still there gets peer_left).
func _evict_silent(seats: Array) -> void:
	for i in range(seats.size() - 1, -1, -1):
		var s = seats[i]
		if s != null and Time.get_ticks_msec() - s.heard > stale_ms:
			log_line.call("room %s seat %d silent: freed" % [s.room, i])
			_drop(s)
			return


func _drop(c: Client) -> void:
	_leave_room(c, false)
	c.peer.disconnect_from_host()
	_clients.erase(c)


## A room that exists before anybody is in it, so the host screen can show its code while the host's game is not started yet. A client
## of this device (the host's own game) takes seat 0 whenever it comes; a partner who gets there first waits in seat 1. Returns the code,
## "" when the relay is full. It expires like an emptied room when nobody uses it.
func reserve_room() -> String:
	_sweep()
	if rooms.size() >= MAX_ROOMS:
		return ""
	var code := _new_code()
	rooms[code] = {"n": 2, "seats": [null, null], "saved": [0, 0], "q": [[], []], "next": [0, 0], "empty": Time.get_ticks_msec(), "hold": true, "key": _new_key()}
	log_line.call("room %s reserved" % code)
	return code


## The name the last joiner of this room gave in its join ("" when none did, or no such room)
func guest_name(code: String) -> String:
	return str(rooms[code].get("guest", "")) if rooms.has(code) else ""


## The room exists on this relay (reserved or in use)
func has_room(code: String) -> bool:
	return rooms.has(code)


## Drops a reserved room nobody is in (the host left the host screen); a room with somebody in it stays
func release_room(code: String) -> void:
	if rooms.has(code) and rooms[code].seats.all(func(s) -> bool: return s == null):
		rooms.erase(code)


# A client connected from this device itself (the host's own game dials 127.0.0.1)
func _is_local(c: Client) -> bool:
	if not loopback_is_local:
		return false
	var h := c.peer.get_connected_host()
	return h == "127.0.0.1" or h == "::1" or h.ends_with(":127.0.0.1")


# The room's secret, as the host shows it in its QR and its beacon answers (a random KEY_LEN-letter string of ALPHABET)
func _new_key() -> String:
	var k := ""
	for b in _crypto.generate_random_bytes(KEY_LEN):
		k += ALPHABET[b % ALPHABET.length()]
	return k


func room_key(code: String) -> String:
	return str(rooms[code].get("key", "")) if rooms.has(code) else ""


# The key compared without stopping at the first different letter
func _key_ok(r: Dictionary, key: String) -> bool:
	var want := str(r.get("key", ""))
	if want == "" or key.length() != want.length():
		return false
	var diff := 0
	for i in want.length():
		diff |= want.unicode_at(i) ^ key.unicode_at(i)
	return diff == 0


# This device's own game, a client with the secret, or the address that joined with it before (its reconnect has no secret to send)
func _authorised(c: Client, r: Dictionary, key: String) -> bool:
	if _is_local(c):
		return true
	var ip := c.peer.get_connected_host()
	if key != "":
		if not _key_ok(r, key):
			return false
		if not r.has("trusted"):
			r["trusted"] = {}
		r.trusted[ip] = true
		return true
	return r.get("trusted", {}).has(ip)


func _new_code() -> String:
	while true:
		var code := ""
		for b in _crypto.generate_random_bytes(4):
			code += ALPHABET[b % ALPHABET.length()]
		if not rooms.has(code):
			return code
	return ""


func _send(c: Client, msg: Dictionary) -> void:
	_send_line(c, JSON.stringify(msg)) # the relay's own messages hold only strings and booleans


func _send_line(c: Client, line: String) -> void:
	var peer := c.peer
	if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
		peer.put_data((line + "\n").to_utf8_buffer())
		c.last = Time.get_ticks_msec()


func _fail(c: Client, code: String, msg: String) -> void:
	_send(c, {"t": "error", "code": code, "msg": msg})


# ---- voice (Local game) -----------------------------------------------------------------------------------------------------------
# A seat gets a token over its TCP line (`voice`); a UDP packet is accepted only with a live token, from the address that first used it
# (anything else is dropped without an answer), is room-scoped, size- and rate-capped per seat, and its payload is opaque: never read,
# logged or stored (it is end-to-end encrypted). Voice is offered only when the room has a seat on another device.

func _voice_open(bind: String) -> void:
	var u := PacketPeerUDP.new()
	var addr := bind
	if addr == "*":
		addr = "0.0.0.0"
	if u.bind(port(), addr) != OK: # the TCP port's number first: nothing else to open on a firewall
		u.close()
		if u.bind(0, addr) != OK:
			return # no voice on this relay
	_udp = u
	_voice_port = _udp.get_local_port()


# A client of this device itself: loopback, or one of this machine's own addresses (a second window dialing the Wi-Fi address)
func _same_device(c: Client) -> bool:
	if not loopback_is_local:
		return false
	var h := c.peer.get_connected_host()
	return _is_local(c) or IP.get_local_addresses().has(h)


func _voice_remote_seat(r: Dictionary) -> bool:
	for s in r.seats:
		if s != null and not _same_device(s):
			return true
	return false


## True when the room has a seat that dials from another device (voice is offered then); main.gd asks it for the host's own seat
func has_remote_seat(code: String) -> bool:
	return _udp != null and rooms.has(code) and _voice_remote_seat(rooms[code])


func _voice_others(r: Dictionary, c: Client) -> Array:
	return r.seats.filter(func(s) -> bool: return s != null and s != c)


func _voice_handle(c: Client, msg: Dictionary, r: Dictionary) -> void:
	if _udp == null:
		_fail(c, "no_voice", "this relay has no voice chat")
		return
	if msg.get("off") is bool and msg.get("off"):
		_voice_release(c, "off")
		_send(c, {"t": "voice", "off": true, "why": "off"})
		return
	if not _voice_remote_seat(r):
		_voice_release(c, "off")
		_send(c, {"t": "voice", "off": true, "why": "same_device"}) # voice is for players on different devices
		return
	if _v_by_client.has(c):
		_voice_release(c, "again")
	var token := _crypto.generate_random_bytes(V_TOKEN_BYTES).hex_encode()
	var now := Time.get_ticks_msec()
	var e := {"token": token, "c": c, "code": c.room, "addr": "", "port": 0, "tokens": V_RATE_BURST, "bytes": V_RATE_BPS, "at": now, "last_audio": now}
	_v_by_token[token] = e
	_v_by_client[c] = e
	_send(c, {"t": "voice", "token": token, "port": _voice_port, "seat": c.seat})
	for o: Client in _voice_others(r, c):
		_send(o, {"t": "voice_peer", "seat": c.seat, "on": true})


# why: off (asked), left (its line went or left the room), idle, again (a new token)
func _voice_release(c: Client, why: String) -> void:
	var e = _v_by_client.get(c)
	if e == null:
		return
	_v_by_client.erase(c)
	_v_by_token.erase(e.token)
	if why == "idle":
		_send(c, {"t": "voice", "off": true, "why": "idle"})
	if why != "again" and rooms.has(e.code):
		for o: Client in _voice_others(rooms[e.code], c):
			_send(o, {"t": "voice_peer", "seat": c.seat, "on": false})


func _voice_poll() -> void:
	if _udp == null:
		return
	var n := 0
	while _udp.get_available_packet_count() > 0 and n < V_MAX_PER_POLL:
		n += 1
		var buf := _udp.get_packet()
		if _udp.get_packet_error() != OK:
			continue
		_voice_packet(buf, _udp.get_packet_ip(), _udp.get_packet_port())
	var now := Time.get_ticks_msec()
	if now - _v_sweep_at >= 1000:
		_v_sweep_at = now
		for e: Dictionary in _v_by_client.values():
			if now - e.last_audio > voice_idle_ms:
				_voice_release(e.c, "idle")


func _voice_packet(buf: PackedByteArray, ip: String, prt: int) -> void:
	voice_stats.rx += 1
	if buf.size() < V_IN_HEADER or buf[0] != VOICE_VERSION or (buf[1] != V_AUDIO and buf[1] != V_HELLO):
		voice_stats.drop_unknown += 1
		return
	if buf.size() > V_MAX_PACKET:
		voice_stats.drop_size += 1
		return
	var e = _v_by_token.get(buf.slice(2, 2 + V_TOKEN_BYTES).hex_encode())
	if e == null:
		voice_stats.drop_unknown += 1
		return
	if e.addr == "":
		e.addr = ip
		e.port = prt
	elif e.addr != ip or e.port != prt:
		voice_stats.drop_addr += 1
		return
	var now := Time.get_ticks_msec()
	var dt: float = (now - e.at) / 1000.0
	e.at = now
	e.tokens = minf(V_RATE_BURST, e.tokens + dt * V_RATE_PPS)
	e.bytes = minf(V_RATE_BPS, e.bytes + dt * V_RATE_BPS)
	if e.tokens < 1.0 or e.bytes < buf.size():
		voice_stats.drop_rate += 1
		return
	e.tokens -= 1.0
	e.bytes -= buf.size()
	var seq := (buf[2 + V_TOKEN_BYTES] << 8) | buf[3 + V_TOKEN_BYTES]
	var c: Client = e.c
	if buf[1] == V_HELLO:
		voice_stats.hello += 1
		_udp.set_dest_address(e.addr, e.port)
		_udp.put_packet(PackedByteArray([VOICE_VERSION, V_HELLO_ACK, c.seat, seq >> 8, seq & 0xff]))
		return
	e.last_audio = now
	var out := PackedByteArray([VOICE_VERSION, V_AUDIO_OUT, c.seat, seq >> 8, seq & 0xff])
	out.append_array(buf.slice(V_IN_HEADER)) # opaque: copied, never read
	for o: Dictionary in _v_by_client.values():
		if o == e or o.addr == "" or o.code != e.code:
			continue
		voice_stats.fwd += 1
		_udp.set_dest_address(o.addr, o.port)
		_udp.put_packet(out)
