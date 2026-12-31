# SPDX-License-Identifier: GPL-3.0-or-later

## The room relay inside the portal: a GDScript port of server/server.mjs speaking exactly the same protocol
## (docs/protocol.md), so the phone that creates a Local game needs no Node. The Node relay stays as the online server.
## Call listen once, then poll often (every frame); nothing here blocks. Tested by the server's own tests:
## COOP_RELAY=godot node --test server/ (see server/relay-under-test.mjs).
extends RefCounted

const LanBeacon := preload("res://lan_beacon.gd")

const MAX_BACKLOG := 4 * 1024 * 1024 # bytes waiting for one client: past it the client is closed
const CLOSE_GRACE_MS := 5000 # how long a refused client has to take what was queued for it
const MAX_LINE := 65536
const LOOK_MS := 5000 # a partner who looked at a room is "ready" for the host's page this long after its last look
const IDLE_MS := 120000
const SEAT_SILENT_MS := 4000 # a seat not heard for this long goes back to the player who names it (as in the Node relay)
const MAX_ROOMS := 64 # this relay serves the two or three players of one Local game
const ROOM_TTL_MS := 24 * 3600000
const FRAME_MS := 66 # the viewer channel: at most about 15 frames a second from one publisher
const MAX_FRAME := 48 * 1024 # and 48 KB a frame (the encoded line)
const MAX_SIDE := 512 # no game's picture is larger, on either side (battle_codec.gd)
# Limits against another device of the network, or a partner with a changed game: far above what an honest player does, small enough
# for a phone. This device's own game (loopback) is exempt from the per-address ones and from the rates. server/abuse.test.mjs.
const MAX_CONNS := 128 # connections of other devices at once (64 KB of unfinished line each: 8 MB at most)
const MAX_CONNS_PER_IP := 64 # a player holds a handful: its game, the screens it shows and watches
const MAX_ROOMS_PER_IP := 8
const NO_ROOM_MS := 60000 # a connection that is in no room and watches none for this long is closed, pings or not
const MAX_MSG_PER_SEC := 400 # messages of one connection a second, sustained (a burst of twice that)
const MAX_BYTES_PER_SEC := 1024 * 1024 # and bytes (a burst of four times that): a shown screen sends up to 720 KB a second
const MAX_READ := 256 * 1024 # bytes taken from one connection in one poll
const STALL_MS := 500 # polls further apart than this: the app was held still, and what piled up meanwhile is allowed for
const MAX_BACKLOG_TOTAL := 16 * 1024 * 1024 # and MAX_BACKLOG for all together: past it who holds over BACKLOG_SHARE is closed
const BACKLOG_SHARE := 64 * 1024
const MAX_QUEUE_ITEMS := 2000 # unconfirmed deliveries of one seat
const MAX_QUEUE_CHARS := 512 * 1024 # and their lines (a String takes 4 bytes a character)
const MAX_TOTAL_CHARS := 4 * 1024 * 1024 # of all rooms: past it a seat already holding QUEUE_SHARE takes no more
const QUEUE_SHARE := 4096
const MAX_REPLAYS := 5 # `hi` answered with over QUEUE_SHARE, in REPLAY_MS
const REPLAY_MS := 10000
const LATER_MAX := 4 # secrets one guest's seat keeps for who took it without its first holder's
const MAX_VIEWS := 24 # viewer connections of one room
const MAX_PRIVATE_VIEWS := 4 # of a private picture, apart from those: viewers of one room, and publishers
const MAX_MISSES := 20 # joins and views of a Local game without its secret that one address may get refused in MISS_MS ...
const MISS_MS := 60000 # ... and as long it is then told nothing about a code (as the beacon slows guesses: lan_beacon.gd)
const REMOVED_GRACE_MS := 2000 # a removed player's connection stays this long after `error removed`
const RELAY_ONLY := ["joined", "error", "promoted", "peer_joined", "peer_left", "trio", "voice_peer", "viewing", "viewers", "pong", "removed", "ga", "got", "looked"] # never forwarded
const SEEN_MAX := 256 # delivery names (`gf` uid) remembered for each sending seat (server/deliveries.mjs)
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
var seat_silent_ms := SEAT_SILENT_MS
var room_ttl_ms := ROOM_TTL_MS
var frame_ms := FRAME_MS
var max_conns := MAX_CONNS
var max_conns_per_ip := MAX_CONNS_PER_IP
var max_rooms := MAX_ROOMS
var max_rooms_per_ip := MAX_ROOMS_PER_IP
var no_room_ms := NO_ROOM_MS
var max_msg_per_sec := MAX_MSG_PER_SEC
var max_bytes_per_sec := MAX_BYTES_PER_SEC
var max_total_bytes := MAX_TOTAL_CHARS # characters
var _polled := 0 # tick of the last poll
var _misses := {} # address -> {n, since}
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
#           q: the deliveries waiting for each seat ({id, b, from, line}), held: the characters of each q, ip: who created it
#           (not this device), met: two have been in it, next: their last id, empty: tick when it
#           was left empty (-1 = never) }. A trio room (create {n:3}) is a mesh of three seats; viewer connections (view) hold no seat.
var rooms := {}
var _server := TCPServer.new()
var _clients: Array[Client] = []
var _crypto := Crypto.new()
var _uid_form := RegEx.create_from_string("^[0-9a-fA-F]{8,32}\\z")
var _uid_field := RegEx.create_from_string("\"uid\"\\s*:\\s*\"[0-9a-fA-F]{8,32}\"\\s*,\\s*|,\\s*\"uid\"\\s*:\\s*\"[0-9a-fA-F]{8,32}\"")
var _udp: PacketPeerUDP = null # the voice socket (single_room_join only); null = this relay has no voice
var _voice_port := 0
var voice_idle_ms := V_IDLE_MS
var voice_stats := {"rx": 0, "fwd": 0, "hello": 0, "drop_unknown": 0, "drop_addr": 0, "drop_rate": 0, "drop_size": 0}
var _v_by_token := {} # token hex -> entry {token, c, code, addr, port, tokens, bytes, at, last_audio (of its room: speech or a game message)}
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
	var drop_at := 0 # tick at which a removed player's connection is closed (0 = never)
	var greeted := false # its hi arrived since it took the seat
	var key := "" # the secret of its seat ("": it was not told one)
	var first := false # a guest's seat: nobody held it before, or it showed the first holder's secret (_guest_key)
	var owner := false # seat 0 is its own: it may `remove` (_join)
	var view = null # a viewer connection (view {room, seat}): {code, seat, pub, last, pending, next}; it holds no seat
	var out := PackedByteArray() # what this client has not taken yet, in order (never a blocking write: the host's app would freeze)
	var closing_since := 0 # tick of the first poll that saw `closing`
	var overflowed := false # past MAX_BACKLOG: nothing more is queued for it
	var ip := ""
	var local := false # this device's own game
	var loose := Time.get_ticks_msec() # since when it has been in no room
	var tokens := 0.0 # the message and byte budgets
	var byte_tokens := 0.0
	var refilled := Time.get_ticks_msec()
	var replays := 0 # `hi` answered with much, lately
	var replay_at := -REPLAY_MS
	var voice_budget := {} # it outlives the voice token, or each new token would bring a new burst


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
	var tick := Time.get_ticks_msec()
	var stall := tick - _polled if _polled > 0 and tick - _polled > STALL_MS else 0
	_polled = tick
	_voice_poll()
	while _server.is_connection_available():
		_admit(_server.take_connection())
	for c: Client in _clients.duplicate():
		var peer := c.peer
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_drop(c)
			continue
		if stall > 0: # beyond the burst: what was sent at an honest pace while nothing was read
			c.tokens += stall * max_msg_per_sec / 1000.0
			c.byte_tokens += stall * max_bytes_per_sec / 1000.0
		var n := mini(peer.get_available_bytes(), MAX_READ)
		if n > 0 and not c.closing:
			var got := peer.get_data(n)
			if got[0] == OK:
				c.last = Time.get_ticks_msec()
				c.heard = c.last
				if _within_rate(c, got[1].size()):
					c.buf.append_array(got[1])
					_read_lines(c)
		_flush(c)
		if c.view != null:
			if c.view.pub and c.view.pending != "" and Time.get_ticks_msec() - c.view.last >= frame_ms:
				_emit(c, c.view.pending, c.view.number)
		if c.closing:
			# what was queued for it (the reason it is refused) still goes out, for a while
			if c.closing_since == 0:
				c.closing_since = Time.get_ticks_msec()
			if c.out.is_empty() or Time.get_ticks_msec() - c.closing_since > CLOSE_GRACE_MS:
				_drop(c)
		elif c.drop_at > 0 and Time.get_ticks_msec() > c.drop_at:
			_drop(c)
		elif Time.get_ticks_msec() - c.last > idle_ms:
			_drop(c)
		elif c.room != "" or c.view != null:
			c.loose = Time.get_ticks_msec()
		elif Time.get_ticks_msec() - c.loose > no_room_ms:
			_drop(c)


# A new connection, unless its device or all the others together hold too many: then it is told so and closed at once
func _admit(peer: StreamPeerTCP) -> void:
	peer.set_no_delay(true)
	var c := Client.new()
	c.peer = peer
	c.ip = peer.get_connected_host()
	c.local = _is_local(c)
	c.tokens = max_msg_per_sec * 2.0
	c.byte_tokens = max_bytes_per_sec * 4.0
	if not c.local:
		var all := 0
		var same := 0
		for o: Client in _clients:
			if not o.local:
				all += 1
				same += int(o.ip == c.ip)
		if all >= max_conns or same >= max_conns_per_ip:
			peer.put_partial_data(('{"t":"error","code":"%s","msg":"too many connections"}\n' % ("server_busy" if all >= max_conns else "too_many_connections")).to_utf8_buffer())
			peer.disconnect_from_host()
			return
	_clients.append(c)


# Takes `size` bytes from the connection's budget; past it the connection is refused
func _within_rate(c: Client, size: int) -> bool:
	if c.local:
		return true
	var now := Time.get_ticks_msec()
	var dt := (now - c.refilled) / 1000.0
	c.refilled = now
	if c.tokens < max_msg_per_sec * 2.0:
		c.tokens = minf(max_msg_per_sec * 2.0, c.tokens + dt * max_msg_per_sec)
	if c.byte_tokens < max_bytes_per_sec * 4.0:
		c.byte_tokens = minf(max_bytes_per_sec * 4.0, c.byte_tokens + dt * max_bytes_per_sec)
	c.byte_tokens -= size
	if c.byte_tokens < 0:
		_refuse(c, "rate_limited", "too many bytes a second")
		return false
	return true


func _refuse(c: Client, code: String, msg: String) -> void:
	_fail(c, code, msg)
	c.closing = true


func _read_lines(c: Client) -> void:
	var from := 0 # the buffer is cut once, at the end: a cut at each line would copy what follows again and again
	var nl := c.buf.find(10)
	while nl >= 0 and not c.closing:
		var line := c.buf.slice(from, nl)
		from = nl + 1
		if line.size() > max_line:
			_refuse(c, "line_too_long", "message too long")
			break
		if not c.local: # counted before the line is looked at: an empty one costs too
			c.tokens -= 1.0
			if c.tokens < 0.0:
				_refuse(c, "rate_limited", "too many messages a second")
				break
		var text := line.get_string_from_utf8().strip_edges()
		if text != "":
			var j := JSON.new() # not JSON.parse_string: a bad line is a normal outcome, not an engine error
			var msg = j.data if j.parse(text) == OK else null
			if not (msg is Dictionary and msg.get("t") is String):
				_fail(c, "bad_message", 'expected a JSON object with "t"')
			else:
				_handle(c, msg, text)
				if msg.t == "look" and c.room == "" and c.view == null:
					c.closing = true # a look is one question: whatever the answer, the connection ends with it
		nl = c.buf.find(10, from)
	c.buf = PackedByteArray() if c.closing else c.buf.slice(from)
	if c.buf.size() > max_line:
		_refuse(c, "line_too_long", "message too long")


func _handle(c: Client, msg: Dictionary, text: String) -> void:
	var t: String = msg.t
	if t == "ping":
		_send(c, {"t": "pong"})
	elif t == "leave":
		if c.view != null:
			_stop_view(c)
		else:
			_leave_room(c, true)
	elif t == "view":
		_start_view(c, msg)
	elif c.view != null:
		if t == "fr" and c.view.pub:
			_publish(c, msg)
		elif t == "got" and c.view.own and not c.view.pub:
			_got(c, msg)
		else:
			_fail(c, "view_only", "a viewer connection only watches")
	elif t == "fr":
		_fail(c, "bad_message", "frames travel on a viewer connection (view)")
	elif t == "remove":
		_remove(c, msg)
	elif t == "pairkey" or t == "meet":
		# only the online relay keeps pair keys: said here, so that it is neither forwarded to the partner nor taken for silence
		_fail(c, "not_available", "this relay has no pair keys")
	elif t == "find" and c.room == "" and LanBeacon.for_relay(port()) != null:
		_find(c, msg)
	elif t == "create" or t == "join" or t == "look": # `look` is a `join` that stops before the seat: the same answers to what is wrong, counted the same
		if c.room != "":
			_fail(c, "already_in_room", "you are already in a room")
			return
		_sweep()
		if t == "create":
			if not c.local:
				var mine := rooms.keys().filter(func(k: String) -> bool: return rooms[k].get("ip", "") == c.ip)
				if mine.size() >= max_rooms_per_ip and not _make_way(mine):
					_fail(c, "too_many_rooms", "too many rooms from this address")
					return
			if rooms.size() >= max_rooms and not _make_way(rooms.keys()):
				_fail(c, "server_busy", "server full")
				return
			var n = msg.get("n")
			if n != null and _int(n) != 2 and _int(n) != 3:
				_fail(c, "bad_message", "n must be 2 or 3")
				return
			var code := _new_code()
			if _int(n) == 3:
				rooms[code] = {"n": 3, "seats": [null, null, null], "saved": [0, 0, 0], "q": [[], [], []], "next": [0, 0, 0], "held": [0, 0, 0], "seen": [[], [], []], "away": [false, false, false], "empty": -1}
			else:
				rooms[code] = {"n": 2, "seats": [null, null], "saved": [0, 0], "q": [[], []], "next": [0, 0], "held": [0, 0, 0], "seen": [[], []], "empty": -1}
			rooms[code]["key"] = _new_key()
			if not c.local:
				rooms[code]["ip"] = c.ip
			log_line.call("room %s created" % code)
			_join(c, code, rooms[code], 0, msg)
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
			# a room somebody was removed from is reached by its newest invitation code or join secret, by a seat's secret, or by
			# this device's own game: its old code alone leads nowhere
			if not rooms.has(code):
				code = door(code) if door(code) != "" else code
			elif rooms[code].has("invite") and not (_seat_of(rooms[code], str(msg.get("k", ""))) >= 0 or _key_ok(rooms[code], key) \
					or (single_room_join and _is_local(c))):
				code = ""
			# past too many refusals, only who has a secret of the room is told anything: otherwise a code could be found by trying
			if single_room_join and _guessing(c) and not (rooms.has(code) and (_key_ok(rooms[code], key) or _seat_of(rooms[code], str(msg.get("k", ""))) >= 0)):
				_fail(c, "too_many_attempts", "too many wrong codes: wait a minute")
				return
			if not rooms.has(code):
				_miss(c)
				_fail(c, "no_such_room", "that room does not exist")
				return
			var r: Dictionary = rooms[code]
			var k: String = msg.k if msg.get("k") is String else ""
			if k != "":
				var keys: Dictionary = r.get("vk", {})
				var own := _seat_of(r, k)
				if own >= 0:
					if t == "look":
						_looked(c, r, msg, own)
						return
					if r.seats[own] != null:
						_drop(r.seats[own])
					if rooms.has(code):
						_join(c, code, r, own, msg, k)
						return
				var claimed = _int(msg.get("seat", msg.get("was")))
				if own < 0 and not keys.is_empty() and (claimed == null or keys.has(claimed)):
					_fail(c, "no_such_room", "that room does not exist")
					return
			if single_room_join and not _authorised(c, r, key):
				log_line.call("room %s: a join without its secret was refused" % code)
				_miss(c)
				_fail(c, "bad_key", "that join code is not valid")
				return
			var seats: Array = r.seats
			if msg.get("name") is String: # The joiner's look names itself, so the host's save file can say who joined it
				r.get_or_add("names", {})[c.ip] = str(msg.name).strip_edges().left(32) # only one that gets a seat is noted (_join)
			if t == "look":
				# a named seat that went silent would go back to its player by joining (below): the look counts it as free
				var asked = _int(msg.get("seat", msg.get("was")))
				var quiet: bool = asked != null and asked >= 0 and asked < r.n and seats[asked] != null \
						and Time.get_ticks_msec() - seats[asked].heard > seat_silent_ms
				_looked(c, r, msg, asked if quiet else -1)
				return
			# the seat it asks for (coming back after a drop), otherwise the free one
			if single_room_join and not seats.has(null):
				_evict_silent(seats)
			var want = _int(msg.get("seat"))
			var named = want if want != null else _int(msg.get("was"))
			if named != null and named >= 0 and named < r.n and seats[named] != null and Time.get_ticks_msec() - seats[named].heard > seat_silent_ms:
				log_line.call("room %s seat %d silent: back to its player" % [code, named])
				_drop(seats[named])
			var seat: int = want if want != null and want >= 0 and want < r.n and seats[want] == null else _free_seat(r)
			if want == null and r.get("hold", false): # A room made for a host that is not in it yet: seat 0 is the host's (this device), the rest the partner's
				var mine := _is_local(c)
				seat = 0 if mine and seats[0] == null else (_free_seat(r) if mine else (1 if seats[1] == null else -1))
			var was = _int(msg.get("was")) # The seat an app that was closed remembers: its own seat goes back to it (a trio: while it is reserved)
			if want == null and was != null and was >= 0 and was < r.n and seats[was] == null and (not r.get("hold", false) if r.n == 2 else r.has("away") and r.away[was]):
				seat = was
			if seat < 0 and r.n == 3 and want == null:
				# A join with no seat (an app opened again) into a room with no free seat takes the lowest seat reserved for a
				# player who dropped: that is who comes back; the in-session rejoin hands over the same state
				seat = _away_seat(r)
			if seat < 0:
				_fail(c, "room_full", "the room already has three players" if r.n == 3 else "the room already has two players")
				return
			_join(c, code, r, seat, msg)
	elif c.room == "":
		_fail(c, "not_in_room", "join a room first")
	elif t in RELAY_ONLY:
		_fail(c, "bad_message", "only the relay says that")
	else:
		var r: Dictionary = rooms[c.room]
		if t == "voice": # never forwarded to the partner: the relay answers it itself
			_voice_handle(c, msg, r)
			return
		_voice_used(c.room)
		var me := c.seat
		var to := _targets(r, me, msg)
		if t == "gf":
			# a delivery: kept for each receiver until their joint save says it is in their game, and resent when they ask.
			# `uid` is the sender's name for it: answered `ga`, given once, not forwarded. No state file here, so at once
			var uid = msg.get("uid")
			var body := msg
			var line_in := text
			if msg.has("uid"):
				if not (uid is String and _uid_form.search(uid) != null):
					_fail(c, "bad_message", "uid must be 8 to 32 hex digits")
					return
				if r.seen[me].has(uid):
					_send(c, {"t": "ga", "uid": uid})
					return
				body = msg.duplicate()
				body.erase("uid")
				line_in = _without_uid(text, body)
			# a named delivery is taken by all its receivers or by none; its sender keeps it, so the connection stays
			var size := line_in.length() + 16 # what "from" and "id" add
			if msg.has("uid") and to.any(func(i: int) -> bool: return _queue_full(r, i, size)):
				_send(c, {"t": "error", "code": "queue_full", "msg": "too many unconfirmed deliveries", "uid": uid})
				return
			for i: int in to:
				if not msg.has("uid") and _queue_full(r, i, size):
					log_line.call("delivery queue full: the sender is closed")
					_refuse(c, "queue_full", "too many unconfirmed deliveries")
					return
				r.next[i] += 1
				var id: int = r.next[i]
				var line := ""
				if r.n == 3 and not body.has("id") and not body.has("from"):
					# the original line with from and the id added: Godot's JSON would turn every integer into a float
					line = line_in.substr(0, line_in.length() - 1) + ',"from":%d,"id":%d}' % [me, id]
				elif r.n == 2 and not body.has("id"):
					line = line_in.substr(0, line_in.length() - 1) + ',"id":%d}' % id
				else:
					var m2 := body.duplicate()
					m2["id"] = id
					if r.n == 3:
						m2["from"] = me
					line = JSON.stringify(m2)
				r.q[i].append({"id": id, "b": _int(msg.get("b")), "from": me, "line": line})
				r.held[i] += line.length()
				if r.seats[i] != null and r.seats[i].greeted:
					_send_line(r.seats[i], line)
			if msg.has("uid"):
				r.seen[me].append(uid)
				if r.seen[me].size() > SEEN_MAX:
					r.seen[me].pop_front()
				_send(c, {"t": "ga", "uid": uid})
			return
		if t == "hi":
			var n = _count(msg.get("n"))
			if n == null:
				n = 0
			# this game was loaded again from its save n: what it sent after that save never happened (to either of the others)
			if msg.get("f") is bool and msg.get("f"):
				for i in r.n:
					if i != me:
						r.q[i] = r.q[i].filter(func(it: Dictionary) -> bool: return it.from != me or it.b == null or it.b < n)
						_weigh(r, i)
			var from = _count(msg.get("q"))
			if from == null:
				from = 0
			# a game that already applied ids up to q (a room made again): new ids go on after it, and what waits here was
			# numbered from the start, so none of it is in that game yet
			if from > r.next[me]:
				r.next[me] = from
				for it: Dictionary in r.q[me]:
					r.next[me] += 1
					var old := '"id":%d' % it.id
					var at: int = it.line.rfind(old)
					it.line = it.line.substr(0, at) + '"id":%d' % r.next[me] + it.line.substr(at + old.length())
					it.id = r.next[me]
			var again: Array = r.q[me].filter(func(it: Dictionary) -> bool: return it.id > from)
			if not c.local and again.reduce(func(sum: int, it: Dictionary) -> int: return sum + it.line.length(), 0) > QUEUE_SHARE:
				if Time.get_ticks_msec() - c.replay_at > REPLAY_MS:
					c.replays = 0
					c.replay_at = Time.get_ticks_msec()
				c.replays += 1
				if c.replays > MAX_REPLAYS:
					_refuse(c, "rate_limited", "the same deliveries were asked for too often")
					return
			for it: Dictionary in again:
				_send_line(c, it.line)
			c.greeted = true
		elif t == "sd":
			# a joint save: its number, and the deliveries now inside that game's save
			var n = _count(msg.get("n"))
			if n != null:
				r.saved[me] = n
				log_line.call("room %s saved %d,%d" % [c.room, r.saved[0], r.saved[1]])
			var upto = _int(msg.get("q"))
			if upto != null:
				r.q[me] = r.q[me].filter(func(it: Dictionary) -> bool: return it.id > upto)
				_weigh(r, me)
		# any other message goes to the other seats. A pair room forwards the original line, not a re-encoding (Godot's JSON
		# would turn every integer into a float, "3" into "3.0"); a trio room adds from to that line.
		var out := text if r.n == 2 else _with_from(text, msg, me)
		for i: int in to:
			if r.seats[i] != null:
				_send_line(r.seats[i], out)


# The delivery's line without its "uid", keeping the integers' shape; a line that writes it some other way is re-encoded
func _without_uid(text: String, body: Dictionary) -> String:
	var out := _uid_field.sub(text, "")
	var parsed = JSON.parse_string(out)
	return out if parsed is Dictionary and not parsed.has("uid") else JSON.stringify(body)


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
# private: true is the partner's screen in a room of two: only who sits in `seat` now publishes it and only who sits in the other seat now
# receives it, each shown by their secret, which is always asked for. The answer says `private` too: an app shares no screen without it.
# A publisher is for one partner, fixed as it opens: the one it names in `to` (their `pid`), else whoever sits there then.
# A publisher that is not private is told how many plain viewers its seat has, viewers in its viewing and viewers {n} at each change: while
# nobody watches it need not send. Frames it sends all the same are passed on as before.
func _start_view(c: Client, msg: Dictionary) -> void:
	if c.room != "" or c.view != null:
		_fail(c, "already_in_room", "you are already in a room")
		return
	var code := str(msg.get("room", "")).strip_edges().to_upper()
	var keys: Dictionary = rooms[code].get("vk", {}) if rooms.has(code) else {}
	var k := str(msg.get("k", ""))
	if single_room_join and not (rooms.has(code) and _seat_of(rooms[code], k) >= 0) and _guessing(c): # a made-up secret is held back like none
		_fail(c, "too_many_attempts", "too many wrong codes: wait a minute")
		return
	var typed := code
	if not rooms.has(code) and door(code) != "":
		code = door(code)
	if not rooms.has(code):
		_miss(c)
		_fail(c, "no_such_room", "that room does not exist")
		return
	if rooms[code].has("invite") and typed != str(rooms[code].invite) and not (_seat_of(rooms[code], str(msg.get("k", ""))) >= 0 or (single_room_join and _is_local(c))):
		_miss(c)
		_fail(c, "no_such_room", "that room does not exist")
		return
	var seat = _int(msg.get("seat"))
	if seat == null or seat < 0 or seat >= rooms[code].n:
		_fail(c, "bad_message", "seat must be a seat of the room")
		return
	var pub: bool = msg.get("pub") is bool and msg.get("pub")
	# A Local game: without a seat secret, only this device and who joined with the room's secret (a room code is four letters)
	if single_room_join and not msg.has("k") and not _same_device(c) and not rooms[code].get("trusted", {}).has(c.ip):
		_miss(c)
		_fail(c, "view_denied", "this device is not a player of that room")
		return
	var closed: bool = msg.get("private") is bool and msg.get("private")
	# the kinds are counted apart: plain viewers never take the place of the partner's
	var alike := func(w: Client) -> bool: return w.view != null and w.view.code == code and w.view.own == closed and (not closed or w.view.pub == pub)
	if _clients.filter(alike).size() >= (MAX_PRIVATE_VIEWS if closed else MAX_VIEWS):
		_fail(c, "room_full", "too many viewers in that room")
		return
	# The seat's own secret to publish its screen, any seat's of the room to watch. A missing one is accepted here (the public relay can require it)
	if msg.has("k"):
		var own := _seat_of(rooms[code], k)
		if not (own == seat if pub else own >= 0):
			if own < 0:
				_miss(c)
			_fail(c, "view_denied", "this device is not a player of that room")
			return
	if closed: # one's own seat to publish, the other's to watch; a seat whose player dropped is still theirs
		var r: Dictionary = rooms[code]
		var from: int = seat if pub else 1 - seat
		if r.n != 2 or k == "" or _seat_of(r, k) != from or (r.seats[from] != null and r.seats[from].key != k):
			_fail(c, "view_denied", "this device is not a player of that room")
			return
	var whom := ""
	if closed and pub:
		whom = str(msg.to) if msg.get("to") is String else ""
		var there = rooms[code].seats[1 - seat]
		if whom == "" and there != null and there.key != "":
			whom = _pid_of(there.key)
	c.view = {"code": code, "key": k, "seat": seat, "pub": pub, "own": closed, "whom": whom, "last": -1000000, "pending": "", "number": 0, "next": "", "due": 0, "told": 0}
	var m := {"t": "viewing", "room": code, "seat": seat, "pub": pub}
	if closed:
		m["private"] = true
	elif pub:
		m["viewers"] = _watching(code, seat)
	_send(c, m)
	if not closed and not pub:
		_tell_watched(code, seat)


# The plain viewers of a seat, and the word of it to who publishes that seat's plain picture
func _watching(code: String, seat: int) -> int:
	return _clients.filter(func(w: Client) -> bool: return w.view != null and not w.view.own and not w.view.pub and w.view.code == code and w.view.seat == seat).size()


func _tell_watched(code: String, seat: int) -> void:
	var n := _watching(code, seat)
	for p: Client in _clients:
		if p.view != null and p.view.pub and not p.view.own and p.view.code == code and p.view.seat == seat:
			_send(p, {"t": "viewers", "n": n})


# A viewer connection stops watching or publishing. When a private publisher goes, what waits for its viewers is dropped: one that may still
# have a picture on the way (one not confirmed, or bytes not sent) is cut off; its app connects again if it still wants one
func _stop_view(c: Client) -> void:
	var v = c.view
	c.view = null
	if v != null and not v.own and not v.pub:
		_tell_watched(v.code, v.seat)
	if v == null or not (v.own and v.pub):
		return
	for w: Client in _clients.duplicate():
		if w.view != null and not w.view.pub and w.view.own and w.view.code == v.code and w.view.seat == v.seat \
				and (w.view.due > 0 or w.view.next != "" or w.out.size() > 0):
			w.view.next = ""
			w.out = PackedByteArray()
			_drop(w)


# Who receives a private frame of `v`'s publisher: the secret of who sits in the other seat now, if that is whom it was opened for
# ("" = nobody, somebody else, or the publisher sits there no more)
func _private_to(v: Dictionary) -> String:
	var r: Dictionary = rooms.get(v.code, {})
	if r.get("n", 0) != 2 or r.seats[v.seat] == null or r.seats[1 - v.seat] == null or v.key == "" or r.seats[v.seat].key != v.key:
		return ""
	var key: String = r.seats[1 - v.seat].key
	return key if key != "" and _pid_of(key) == v.whom else ""


# What a frame may carry and nothing else. `i` (a private one, 1 and up): its number, for the viewer's `got`
func _publish(c: Client, msg: Dictionary) -> void:
	var v: Dictionary = c.view
	var w = _int(msg.get("w"))
	var h = _int(msg.get("h"))
	var i = _number(msg.get("i")) if msg.has("i") else 0
	if w == null or w < 1 or w > MAX_SIDE or h == null or h < 1 or h > MAX_SIDE or not (msg.get("z") is String and msg.z.length() <= 16) \
			or not (msg.get("d") is String) or i == null:
		_fail(c, "bad_message", "fr needs w and h (1 to %d), z and d" % MAX_SIDE)
		return
	var out := {"t": "fr", "w": w, "h": h, "z": msg.z, "d": msg.d, "from": v.seat}
	if v.own and i > 0:
		out["i"] = i
	var line := JSON.stringify(out)
	if line.length() + 1 > MAX_FRAME:
		_fail(c, "frame_too_big", "a frame is at most %d bytes" % MAX_FRAME)
		return
	if Time.get_ticks_msec() - v.last < frame_ms:
		v.pending = line # too soon: only the newest frame is kept, and goes out when the cap allows (poll)
		v.number = i
		return
	_emit(c, line, i)


# A frame's number: 1 and up; null when it is not one
func _number(v) -> Variant:
	var n = _int(v)
	return n if n != null and n >= 1 and n <= 0x7fffffff else null


# A private viewer has the frame `i`: its publisher is told, once, and only while the two still sit there. Of a frame it was not sent, nothing
func _got(c: Client, msg: Dictionary) -> void:
	var v: Dictionary = c.view
	var i = _number(msg.get("i"))
	if i == null or i <= v.told or i > v.due:
		return
	v.told = i # a slow line may owe two
	if i == v.due:
		v.due = 0
	var r: Dictionary = rooms.get(v.code, {})
	if r.is_empty() or r.seats[v.seat] == null or r.seats[v.seat].key == "" or r.seats[1 - v.seat] == null or r.seats[1 - v.seat].key != v.key:
		return
	for p: Client in _clients:
		if p.view != null and p.view.pub and p.view.own and p.view.code == v.code and p.view.seat == v.seat and p.view.key == r.seats[v.seat].key:
			_send(p, {"t": "got", "i": i})


func _emit(c: Client, line: String, i := 0) -> void:
	var v: Dictionary = c.view
	v.last = Time.get_ticks_msec()
	v.pending = "" # a newer frame went out first: the held older one must not follow it
	var to := _private_to(v) if v.own else ""
	var seen := false
	for w: Client in _clients:
		if w.view != null and not w.view.pub and w.view.code == v.code and w.view.seat == v.seat and w.view.own == v.own and (not v.own or (to != "" and w.view.key == to)):
			if w.view.due == 0 or i <= w.view.due: # nothing was owed, or another publisher counts from the start
				w.view.told = i - 1
			w.view.due = i # it may confirm above `told`, up to this one
			seen = true
			if w.out.size() > 0:
				w.view.next = line # a reader that is behind gets only the newest frame once it can take more
			else:
				w.out = (line + "\n").to_utf8_buffer()
				_flush(w)
	if v.own and i > 0 and not seen:
		_send(c, {"t": "got", "i": i}) # nobody is there to say it: the publisher does not wait for them


func _flush(w: Client) -> void:
	for _i in 2:
		if w.out.size() == 0:
			if w.view == null or w.view.next == "":
				return
			w.out = (str(w.view.next) + "\n").to_utf8_buffer()
			w.view.next = ""
		if w.peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		var res := w.peer.put_partial_data(w.out)
		if res[0] != OK or res[1] == 0:
			return
		w.out = w.out.slice(res[1])
		w.last = Time.get_ticks_msec()
		if w.out.size() > 0:
			return


# The viewers that came in with this seat secret are closed
func _drop_views(code: String, key: String) -> void:
	if key == "":
		return
	for w: Client in _clients.duplicate():
		if w.view != null and w.view.code == code and w.view.key == key:
			_drop(w)


# Full of rooms: the one empty the longest among `codes` goes, if it is worth nothing (nobody met in it, or nothing waits). Never the
# room waiting for this device's host.
func _make_way(codes: Array) -> bool:
	var spare := ""
	for code: String in codes:
		var r: Dictionary = rooms[code]
		if r.empty >= 0 and not r.get("hold", false) and (not r.get("met", false) or r.q.all(func(q: Array) -> bool: return q.is_empty())) \
				and (spare == "" or r.empty < rooms[spare].empty):
			spare = code
	if spare == "":
		return false
	rooms.erase(spare)
	log_line.call("room %s closed" % spare)
	return true


func _weigh(r: Dictionary, seat: int) -> void:
	r.held[seat] = r.q[seat].reduce(func(sum: int, it: Dictionary) -> int: return sum + it.line.length(), 0)


func _queue_full(r: Dictionary, seat: int, size: int) -> bool:
	var after: int = r.held[seat] + size
	if r.q[seat].size() >= MAX_QUEUE_ITEMS or after > MAX_QUEUE_CHARS:
		return true
	if after <= QUEUE_SHARE:
		return false
	var total := size
	for code: String in rooms:
		for n: int in rooms[code].held:
			total += n
	return total > max_total_bytes


func _guessing(c: Client) -> bool:
	var m: Dictionary = _misses.get(c.ip, {})
	return not c.local and not m.is_empty() and m.n >= MAX_MISSES and Time.get_ticks_msec() - m.since < MISS_MS


func _miss(c: Client) -> void:
	if c.local or not single_room_join:
		return
	var now := Time.get_ticks_msec()
	var m: Dictionary = _misses.get(c.ip, {})
	if m.is_empty() or now - m.since >= MISS_MS:
		m = {"n": 0, "since": now}
		_misses[c.ip] = m
		if _misses.size() > 256:
			_misses.erase(_misses.keys()[0])
	m.n += 1
	if m.n == MAX_MISSES:
		m.since = now


# A number of the game's (a save, a delivery id): an integer from 0, with room to go on counting
func _count(v) -> Variant:
	var n = _int(v)
	return n if n != null and n >= 0 and n <= (1 << 52) else null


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


## The answer to a `look` that was let through: `peer` is what `joined` would say, that another seat is taken; no seat is touched and
## nobody in the room hears of it. `own` is the seat whose secret came with it (-1 = none). The room notes who looked, for the host's page.
func _looked(c: Client, r: Dictionary, msg: Dictionary, own: int) -> void:
	var seats: Array = r.seats.duplicate()
	if own >= 0:
		seats[own] = null
	else:
		# full exactly when a join with no seat would be told so: a silent seat would be freed for it (_evict_silent)
		var silent := single_room_join and not seats.has(null) and seats.any(func(s: Client) -> bool: return Time.get_ticks_msec() - s.heard > stale_ms)
		var held: bool = r.get("hold", false) and not _is_local(c) and seats[1] != null
		if held or (not silent and _free_seat(r) < 0 and not (r.n == 3 and _away_seat(r) >= 0)):
			_fail(c, "room_full", "the room already has three players" if r.n == 3 else "the room already has two players")
			return
	r["looked"] = {"at": Time.get_ticks_msec(), "name": str(msg.name).left(64) if msg.get("name") is String else ""}
	_send(c, {"t": "looked", "peer": seats.any(func(s: Client) -> bool: return s != null)})


## Who looked at this room in the last LOOK_MS with what a join needs: {name} ("" when it gave none), {} when nobody did
func looker(code: String) -> Dictionary:
	var seen: Dictionary = rooms[code].get("looked", {}) if rooms.has(code) else {}
	if seen.is_empty() or Time.get_ticks_msec() - seen.at > LOOK_MS:
		return {}
	return {"name": seen.name}


# A guest's seat has its first holder's secret (vk) and, in `later`, one for each who sat there afterwards without showing one, oldest
# first (as server.mjs): none is told another's, and whoever comes back with a secret ends the ones given after it.
func _seat_of(r: Dictionary, k: String) -> int:
	if k == "":
		return -1
	var own = r.get("vk", {}).find_key(k)
	if own != null:
		return own
	var later: Dictionary = r.get("later", {})
	for seat: int in later:
		if later[seat].has(k):
			return seat
	return -1


func _drop_later(code: String, seat: int, from: int) -> void:
	var l: Array = rooms[code].get("later", {}).get(seat, [])
	while from >= 0 and l.size() > from:
		_drop_views(code, l.pop_back())


func _drop_keys(code: String, seat: int) -> void:
	var r: Dictionary = rooms[code]
	_drop_later(code, seat, 0)
	if r.has("vk"):
		_drop_views(code, r.vk.get(seat, ""))
		r.vk.erase(seat)


# The secret of whoever takes a guest's seat: the one shown, the first holder's when the seat has none yet, else a new one of its own
func _guest_key(c: Client, code: String, r: Dictionary, seat: int, keyed: bool, shown: String) -> String:
	var l: Array = r.get_or_add("later", {}).get_or_add(seat, [])
	if shown != "" and shown != r.vk.get(seat, ""):
		_drop_later(code, seat, l.find(shown) + 1)
		c.first = false
		return shown
	c.first = shown != "" or not r.vk.has(seat)
	if c.first:
		_drop_later(code, seat, 0)
		if keyed and not r.vk.has(seat):
			r.vk[seat] = _crypto.generate_random_bytes(12).hex_encode()
		return r.vk.get(seat, "")
	if not keyed:
		return ""
	if l.size() >= LATER_MAX:
		_drop_later(code, seat, LATER_MAX - 1)
	l.append(_crypto.generate_random_bytes(12).hex_encode())
	return l[-1]


# `shown`: the seat's secret the connection showed. Seat 0 taken without it by another device, in a room that already has a host
# secret or waits for this device's host, plays as before but is not the host's: it is not told the secret and cannot remove anybody.
func _join(c: Client, code: String, r: Dictionary, seat: int, msg: Dictionary, shown := "") -> void:
	c.owner = seat == 0 and (shown != "" or _is_local(c) or (not r.get("vk", {}).has(0) and not r.get("hold", false)))
	r.seats[seat] = c
	if _occupied(r).size() > 1:
		r["met"] = true # two have played here: what waits in it is worth keeping
	c.greeted = false # until its hi, its deliveries wait in the queue: a new one would overtake those the hi brings
	if r.has("away"):
		r.away[seat] = false
	r.empty = -1
	c.room = code
	c.seat = seat
	# A client that names a protocol version gets the seat's secret for the viewer channel (older ones get the answer they know)
	if r.get("names", {}).has(c.ip):
		r["guest"] = r.names[c.ip]
	var v = _int(msg.get("v"))
	var keyed: bool = v != null and v != 0
	if not r.has("vk"):
		r.vk = {}
	if seat != 0:
		c.key = _guest_key(c, code, r, seat, keyed, shown)
	else:
		if keyed and c.owner and not r.vk.has(0):
			r.vk[0] = _crypto.generate_random_bytes(12).hex_encode()
		c.key = r.vk.get(0, "") if c.owner else ""
	keyed = keyed and c.key != ""
	if r.n == 3:
		var saved := 1 << 40
		var others := []
		for i in _occupied(r):
			saved = mini(saved, r.saved[i])
			if i != seat:
				others.append(i)
		var m := {"t": "joined", "room": code, "host": seat == 0, "peer": not others.is_empty(), "saved": saved, "n": 3, "seat": seat}
		if keyed:
			m["vk"] = c.key
		_say_ga(m, msg)
		_send(c, m)
		for i: int in others:
			_send(r.seats[i], {"t": "peer_joined", "seat": seat})
		_trio_news(r, "joined", seat)
		return
	var other = r.seats[1 - seat]
	var m := {"t": "joined", "room": code, "host": seat == 0, "peer": other != null, "saved": mini(r.saved[0], r.saved[1])}
	if keyed:
		m["vk"] = c.key
	_say_ga(m, msg)
	m.merge(_pid(c, other))
	_send(c, m)
	if other != null:
		var news := {"t": "peer_joined"}
		news.merge(_pid(other, c))
		_send(other, news)


# Who holds a seat, as told to the other one of a pair (server.mjs, `pid`): made from the seat's secret, which it does not give away, so it is the
# same after a reconnection with that secret and another one for anybody else and in every other room. Only between two that have a secret.
func _pid(to: Client, of: Client) -> Dictionary:
	return {} if of == null or of.key == "" or to.key == "" else {"pid": _pid_of(of.key)}


func _pid_of(key: String) -> String:
	return ("pid " + key).sha256_text().left(16) # a seat's secret, named without giving it away


# `ga: true` in the join: the client keeps and sends again what is not answered `ga`, so it is told that this relay answers
func _say_ga(joined: Dictionary, msg: Dictionary) -> void:
	if msg.get("ga") is bool and msg.get("ga"):
		joined["ga"] = true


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
	# the host's seat taken with the room code alone: its leaving ends nothing, the host is still expected with its secret
	if c.seat == 0 and not c.owner:
		quit = false
	# nor does it in a guest's seat somebody else held first: only its own secret goes
	if quit and c.seat > 0 and not c.first:
		_drop_later(code, c.seat, r.get("later", {}).get(c.seat, []).find(c.key))
		quit = false
	if r.n == 3:
		_leave_trio(c, code, r, quit)
		return
	r.seats[c.seat] = null
	if quit:
		_drop_keys(code, c.seat) # whoever left on purpose can watch the room no more
	if quit:
		r.seen[c.seat] = [] # nor is anything it sent remembered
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
	r.held = [0, 0, 0]
	r.next = [0, 0]
	if c.seat == 0:
		r.seats = [other, null]
		r.seen = [r.seen[1], []] # the memory moves with its player
		if r.has("vk"):
			if r.vk.get(1, "") != other.key:
				_drop_views(code, r.vk.get(1, ""))
			r.vk = {0: other.key} if other.key != "" else {}
			r.later = {}
		other.seat = 0
		other.owner = true
		_send(other, {"t": "promoted"})


# A seat that leaves a trio room is freed. Nobody is promoted (seat numbers stay: the game layer decides who plays);
# both other seats get peer_left and then `trio`. Leaving on purpose forgets what was kept for the seat.
func _leave_trio(c: Client, code: String, r: Dictionary, quit: bool) -> void:
	var seat := c.seat
	r.seats[seat] = null
	if quit:
		_drop_keys(code, seat)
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
		r.held[seat] = 0
		r.next[seat] = 0
		r.seen[seat] = []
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
	_stop_view(c)
	_leave_room(c, false)
	c.peer.disconnect_from_host()
	_clients.erase(c)


## A room that exists before anybody is in it, so the host screen can show its code while the host's game is not started yet. A client
## of this device (the host's own game) takes seat 0 whenever it comes; a partner who gets there first waits in seat 1. Returns the code,
## "" when the relay is full. It expires like an emptied room when nobody uses it.
func reserve_room() -> String:
	_sweep()
	if rooms.size() >= max_rooms and not _make_way(rooms.keys()):
		return ""
	var code := _new_code()
	rooms[code] = {"n": 2, "seats": [null, null], "saved": [0, 0], "q": [[], []], "next": [0, 0], "held": [0, 0, 0], "seen": [[], []], "empty": Time.get_ticks_msec(), "hold": true, "key": _new_key()}
	log_line.call("room %s reserved" % code)
	return code


## The name the last joiner of this room gave in its join ("" when none did, or no such room)
func guest_name(code: String) -> String:
	return str(rooms[code].get("guest", "")) if rooms.has(code) else ""


## The room exists on this relay (reserved or in use)
func has_room(code: String) -> bool:
	return rooms.has(code)


## The room a typed code leads to: "" for none, and for the own code of a room somebody was removed from
func door(code: String) -> String:
	if code == "":
		return ""
	if rooms.has(code) and not rooms[code].has("invite"):
		return code
	for k: String in rooms:
		if str(rooms[k].get("invite", "")) == code:
			return k
	return ""


## The code that invites somebody into this room now
func invite_code(code: String) -> String:
	return str(rooms.get(code, {}).get("invite", code))


## The guest seats of a room that somebody holds (connected, or away with a seat secret): the Menu offers to remove them
func guest_seats(code: String) -> Array:
	if not rooms.has(code):
		return []
	var r: Dictionary = rooms[code]
	return range(1, r.n).filter(func(i: int) -> bool: return r.seats[i] != null or r.get("vk", {}).has(i))


## The host takes the player of a guest seat out: its connection gets `error removed`, its seat secret and what waits for it are
## dropped, and the room gets a new invitation code and join secret. {invite, key}, or {} for a room or a seat that is not there
func remove_seat(code: String, seat: int) -> Dictionary:
	if not rooms.has(code) or seat < 1 or seat >= rooms[code].n:
		return {}
	var r: Dictionary = rooms[code]
	var gone: Client = r.seats[seat]
	var keys: Dictionary = r.get("vk", {})
	var had: bool = gone != null or keys.has(seat)
	for w: Client in _clients.duplicate():
		if w.view != null and w.view.code == code and _seat_of(r, w.view.key) in [-1, seat]:
			_drop(w)
	r["invite"] = _new_code()
	r["key"] = _new_key()
	r.erase("trusted") # addresses that knew the old secret
	r.erase("looked") # the removed player is not "ready" on the host's page any more
	if gone != null:
		_voice_release(gone, "left")
		gone.room = ""
		gone.loose = Time.get_ticks_msec()
		_fail(gone, "removed", "the host removed you from this room")
		gone.drop_at = Time.get_ticks_msec() + REMOVED_GRACE_MS # time to read why, and to close by itself
	r.seats[seat] = null
	_drop_keys(code, seat)
	r.q[seat] = []
	r.held[seat] = 0
	r.next[seat] = 0
	r.seen[seat] = []
	if r.n == 3:
		r.saved[seat] = 0
		r.away[seat] = false
		if had:
			for i: int in _occupied(r):
				_send(r.seats[i], {"t": "peer_left", "quit": true, "seat": seat})
			_trio_news(r, "quit", seat)
	else:
		r.saved = [0, 0]
		if had and r.seats[0] != null:
			_send(r.seats[0], {"t": "peer_left", "quit": true})
	if _occupied(r).is_empty() and r.empty < 0:
		r.empty = Time.get_ticks_msec()
	log_line.call("room %s: the host removed seat %d" % [code, seat])
	return {"invite": r.invite, "key": r.key}


# `remove`: by the host seat's own connection, or by one in no room with the code and that seat's secret
func _remove(c: Client, msg: Dictionary) -> void:
	var code := c.room
	if code != "" and not (c.seat == 0 and c.owner):
		_fail(c, "not_host", "only the host can remove a player")
		return
	if code == "":
		if _guessing(c):
			_fail(c, "too_many_attempts", "too many wrong codes: wait a minute")
			return
		code = str(msg.get("room", "")).strip_edges().to_upper()
		var k := str(msg.get("k", ""))
		var own := _seat_of(rooms[code], k) if rooms.has(code) else -1
		if own < 0:
			_miss(c)
			_fail(c, "no_such_room", "that room does not exist")
			return
		if own != 0:
			_fail(c, "not_host", "only the host can remove a player")
			return
	var seat = _int(msg.get("seat"))
	var done := remove_seat(code, seat) if seat != null else {}
	if done.is_empty():
		_fail(c, "bad_message", "seat must be a guest seat of the room")
		return
	var out := {"t": "removed", "seat": seat, "invite": done.invite}
	if single_room_join:
		out["key"] = done.key
	_send(c, out)


## The room is still here and, when empty, its hours of waiting start again: the host's screen shows its code once more
func keep_room(code: String) -> bool:
	_sweep()
	if not rooms.has(code) or rooms[code].has("invite"): # a closed room is not shown again: the host's screen takes a fresh one
		return false
	if rooms[code].empty >= 0:
		rooms[code].empty = Time.get_ticks_msec()
	return true


## Drops a reserved room nobody is in (the host left the host screen); a room with somebody in it, or where two have played, stays
func release_room(code: String) -> void:
	if rooms.has(code) and not rooms[code].get("met", false) and rooms[code].seats.all(func(s) -> bool: return s == null):
		rooms.erase(code)


# The beacon's question over TCP (docs/protocol.md "find"): its answer and its backoff, only for a room code or a pair, and then the
# line is closed whether it was answered or not, so asking holds nothing open
func _find(c: Client, msg: Dictionary) -> void:
	if str(msg.get("room", "")).strip_edges() != "" or str(msg.get("pair", "")).strip_edges() != "":
		var reply: Dictionary = LanBeacon.for_relay(port()).answer(msg, c.peer.get_connected_host())
		if not reply.is_empty():
			_send(c, reply)
	c.buf.clear()
	c.closing = true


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
		if not rooms.has(code) and door(code) == "":
			return code
	return ""


func _send(c: Client, msg: Dictionary) -> void:
	_send_line(c, JSON.stringify(msg)) # the relay's own messages hold only strings, booleans and whole numbers


func _send_line(c: Client, line: String) -> void:
	if c.overflowed or c.peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return
	# A peer that does not read is closed, as the Node relay does (server.mjs maxBacklogBytes): its seat is kept, the deliveries wait
	if c.out.size() > MAX_BACKLOG or (c.out.size() > BACKLOG_SHARE and _clients.reduce(func(sum: int, o: Client) -> int: return sum + o.out.size(), 0) > MAX_BACKLOG_TOTAL):
		log_line.call("connection closed: %d bytes waiting for a peer that does not read" % c.out.size())
		c.overflowed = true
		c.closing = true
		c.out = PackedByteArray()
		return
	c.out.append_array((line + "\n").to_utf8_buffer())
	_flush(c)


func _fail(c: Client, code: String, msg: String) -> void:
	_send(c, {"t": "error", "code": code, "msg": msg})


# ---- voice (Local game) -----------------------------------------------------------------------------------------------------------
# A seat gets a token over its TCP line (`voice`); a UDP packet is accepted only with a live token, from the address that first used it
# (anything else is dropped without an answer), is room-scoped, size- and rate-capped per seat, and its payload is opaque: never read,
# logged or stored (it is end-to-end encrypted). Voice is offered only when the room has a seat on another device.

func _voice_open(bind: String) -> void:
	var u := PacketPeerUDP.new()
	# bound like the TCP side: "*" hears IPv4 and IPv6 (a virtual network that has only IPv6)
	if u.bind(port(), bind) != OK: # the TCP port's number first: nothing else to open on a firewall
		u.close()
		if u.bind(0, bind) != OK:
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
	if c.voice_budget.is_empty():
		c.voice_budget = {"tokens": V_RATE_BURST, "bytes": V_RATE_BPS, "at": now}
	var e := {"token": token, "c": c, "code": c.room, "addr": "", "port": 0, "budget": c.voice_budget, "last_audio": now}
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


# Somebody of this room spoke or played: every seat of it keeps its voice, also who only listens
func _voice_used(code: String) -> void:
	for e: Dictionary in _v_by_client.values():
		if e.code == code:
			e.last_audio = Time.get_ticks_msec()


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
	var b: Dictionary = e.budget
	var dt: float = (now - b.at) / 1000.0
	b.at = now
	b.tokens = minf(V_RATE_BURST, b.tokens + dt * V_RATE_PPS)
	b.bytes = minf(V_RATE_BPS, b.bytes + dt * V_RATE_BPS)
	if b.tokens < 1.0 or b.bytes < buf.size():
		voice_stats.drop_rate += 1
		return
	b.tokens -= 1.0
	b.bytes -= buf.size()
	var seq := (buf[2 + V_TOKEN_BYTES] << 8) | buf[3 + V_TOKEN_BYTES]
	var c: Client = e.c
	if buf[1] == V_HELLO:
		voice_stats.hello += 1
		_udp.set_dest_address(e.addr, e.port)
		_udp.put_packet(PackedByteArray([VOICE_VERSION, V_HELLO_ACK, c.seat, seq >> 8, seq & 0xff]))
		return
	_voice_used(e.code)
	var out := PackedByteArray([VOICE_VERSION, V_AUDIO_OUT, c.seat, seq >> 8, seq & 0xff])
	out.append_array(buf.slice(V_IN_HEADER)) # opaque: copied, never read
	for o: Dictionary in _v_by_client.values():
		if o == e or o.addr == "" or o.code != e.code:
			continue
		voice_stats.fwd += 1
		_udp.set_dest_address(o.addr, o.port)
		_udp.put_packet(out)
