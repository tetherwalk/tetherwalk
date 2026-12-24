# SPDX-License-Identifier: GPL-3.0-or-later

# The TLS bridge (online_bridge.gd) against the real relay behind TLS and a few hostile servers. The servers, the test
# certificates and the arguments come from portal/online-bridge.test.mjs; run that.
extends SceneTree

const Bridge := preload("res://online_bridge.gd")
const MB := 1024 * 1024
const BULK := 8 * MB
const SINK_PARTS := 6

var fails := 0
var opt := {}
var ca: X509Certificate = null
var bridges: Array = []
var step_us := 1000


class Local: # what mGBA's socket is: a plain TCP client of the bridge
	var tcp := StreamPeerTCP.new()
	var buf := PackedByteArray()
	var out := PackedByteArray()
	var sent := 0 # bytes of `out` already written
	var reading := true
	var got := 0
	var digest: HashingContext = null


func _row(name: String, ok: bool, detail := "") -> void:
	print("OB %s=%s %s" % [name, "PASS" if ok else "FAIL", detail])
	if not ok:
		fails += 1


func _init() -> void:
	_main()


func _main() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		opt[kv[0]] = kv[1] if kv.size() == 2 else ""
	ca = X509Certificate.new()
	if ca.load(str(opt.ca)) != OK:
		_row("setup", false, "no test authority")
		quit(1)
		return
	_parse()
	_loopback()
	_room()
	_bulk()
	_slow_reader()
	_slow_server()
	_local_leaves()
	_refusals()
	_delay()
	_server_killed()
	for b in bridges:
		b.stop()
	quit(1 if fails > 0 else 0)


# ---- helpers -----------------------------------------------------------------------------------------------------------------

func _bridge(name: String, host := "localhost", trusted: X509Certificate = ca) -> RefCounted:
	var b := Bridge.new()
	var port := int(opt.get(name, name))
	if b.start(host, port, trusted) != OK:
		_row("start", false, name)
	bridges.append(b)
	return b


func _local(b) -> Local:
	var c := Local.new()
	c.tcp.connect_to_host("127.0.0.1", b.local_port())
	return c


func _pump(b, clients: Array) -> void:
	b.poll()
	for c: Local in clients:
		c.tcp.poll()
		if c.tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			continue
		for i in 8:
			if c.out.size() <= c.sent:
				break
			var put := c.tcp.put_partial_data(c.out.slice(c.sent, c.sent + 65536))
			if put[0] != OK or int(put[1]) == 0:
				break
			c.sent += int(put[1])
		if c.sent > 0 and c.sent >= c.out.size():
			c.out = PackedByteArray()
			c.sent = 0
		if c.reading:
			for i in 8:
				var n := c.tcp.get_available_bytes()
				if n <= 0:
					break
				var data: PackedByteArray = c.tcp.get_partial_data(mini(n, 65536))[1]
				c.got += data.size()
				if c.digest != null:
					c.digest.update(data)
				else:
					c.buf.append_array(data)


# Polls until `cond` is true. -> false after `ms`
func _until(b, clients: Array, cond: Callable, ms := 10000) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		_pump(b, clients)
		if cond.call():
			return true
		OS.delay_usec(step_us)
	return false


func _closed(c: Local) -> bool:
	return c.tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED and c.tcp.get_status() != StreamPeerTCP.STATUS_CONNECTING


func _send(c: Local, msg: Dictionary) -> void:
	c.out.append_array((JSON.stringify(msg) + "\n").to_utf8_buffer())


func _lines(c: Local) -> Array:
	var out := []
	var nl := c.buf.find(10)
	while nl >= 0:
		out.append(JSON.parse_string(c.buf.slice(0, nl).get_string_from_utf8()))
		c.buf = c.buf.slice(nl + 1)
		nl = c.buf.find(10)
	return out


# The next message of type `t` on `c` ({} after the deadline)
func _expect(b, clients: Array, c: Local, t: String) -> Dictionary:
	var found := {}
	_until(b, clients, func() -> bool:
		for m in _lines(c):
			if m.t == t:
				found.merge(m)
				return true
		return false, 5000)
	return found


# Same bytes as pattern() of the test file: byte i is (i * 31 + (i >> 8)) & 255
func _pattern(size: int) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(size)
	for i in size:
		data[i] = (i * 31 + (i >> 8)) & 255
	return data


func _sha(data: PackedByteArray) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(data)
	return h.finish().hex_encode()


func _hashing() -> HashingContext:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	return h


# Asks the test file about its servers, one line each way
func _control(command: String) -> String:
	var c := StreamPeerTCP.new()
	c.connect_to_host("127.0.0.1", int(opt.control))
	var end := Time.get_ticks_msec() + 5000
	var sent := false
	var got := PackedByteArray()
	while Time.get_ticks_msec() < end:
		c.poll()
		if c.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			if not sent:
				c.put_data((command + "\n").to_utf8_buffer())
				sent = true
			if c.get_available_bytes() > 0:
				got.append_array(c.get_data(c.get_available_bytes())[1])
			if got.find(10) >= 0:
				return got.get_string_from_utf8().strip_edges()
		OS.delay_usec(1000)
	return ""


# ---- rows --------------------------------------------------------------------------------------------------------------------

func _parse() -> void:
	var good := {
		"tls://play.example.org": ["play.example.org", 443, true],
		" TLS://10.0.0.1:8443 ": ["10.0.0.1", 8443, true],
		"192.168.1.20:7777": ["192.168.1.20", 7777, false],
		"my-pc": ["my-pc", 7777, false],
	}
	var bad := ["", "tls://", "tls://a b", "tls://host:0", "tls://host:99999", "tls://host:x", "https://host", "tls://host/path", "host:1:2", 'h")os.exit()--']
	var wrong := []
	for text in good:
		var p := Bridge.parse_address(text)
		if p.has("error") or [p.host, p.port, p.tls] != good[text]:
			wrong.append(text)
	for text in bad:
		if not Bridge.parse_address(text).has("error"):
			wrong.append(text)
	_row("parse", wrong.is_empty(), str(wrong))


func _loopback() -> void:
	var b = _bridge("relay")
	var others := []
	for ip in IP.get_local_addresses():
		if not (ip.begins_with("127.") or ip.begins_with("fe80") or ip == "0:0:0:0:0:0:0:1"):
			others.append(ip)
	var reached := []
	for ip: String in others:
		var c := StreamPeerTCP.new()
		if c.connect_to_host(ip, b.local_port()) != OK:
			continue
		var end := Time.get_ticks_msec() + 500
		while Time.get_ticks_msec() < end and c.get_status() == StreamPeerTCP.STATUS_CONNECTING:
			c.poll()
			b.poll()
			OS.delay_usec(1000)
		if c.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			reached.append(ip)
	_row("loopback_only", reached.is_empty(), "non-loopback addresses tried=%d reached=%s" % [others.size(), reached])
	var source := FileAccess.get_file_as_string("res://online_bridge.gd")
	var found := ["client_unsafe", "OS.get_environment", "OS.get_cmdline", "ProjectSettings", "ConfigFile"].filter(func(s: String) -> bool: return source.contains(s))
	_row("no_switch_off", found.is_empty() and not ProjectSettings.has_setting("network/tls/certificate_bundle_override") or
			(found.is_empty() and str(ProjectSettings.get_setting("network/tls/certificate_bundle_override", "")) == ""), str(found))


# create + join through the bridge to the real relay, a viewer connection besides, and a burst of messages both ways
func _room() -> void:
	var b = _bridge("relay")
	var a := _local(b)
	var z := _local(b)
	var v := _local(b)
	var all := [a, z, v]
	_send(a, {"t": "create"})
	var made := _expect(b, all, a, "joined")
	var room := str(made.get("room", ""))
	_send(z, {"t": "join", "room": room})
	var joined := _expect(b, all, z, "joined")
	var peer := _expect(b, all, a, "peer_joined")
	_row("room", room.length() >= 4 and joined.get("room") == room and not peer.is_empty() and b.links() == 3, "links=%d" % b.links())
	_send(v, {"t": "view", "room": room, "seat": 0})
	_row("view_besides", not _expect(b, all, v, "viewing").is_empty())
	const COUNT := 300
	var sent := {a: [], z: []}
	for i in COUNT:
		for c: Local in [a, z]:
			var body := "%d-%d-" % [1 if c == a else 2, i] + "x".repeat(200 + (i * 37) % 1500)
			sent[c].append(body)
			_send(c, {"t": "pk", "d": body})
	var got := {a: [], z: []}
	var done := _until(b, all, func() -> bool:
		for c: Local in [a, z]:
			for m in _lines(c):
				if m.t == "pk":
					got[c].append(m.d)
		return got[a].size() >= COUNT and got[z].size() >= COUNT, 15000)
	_row("relay_burst", done and got[a] == sent[z] and got[z] == sent[a], "%d and %d of %d, in order" % [got[z].size(), got[a].size(), COUNT])
	b.stop()


# two connections at once, several MB each way through the TLS echo server
func _bulk() -> void:
	var b = _bridge("echo")
	var first := _local(b)
	var second := _local(b)
	var data := _pattern(BULK)
	var other := data.slice(12345, 12345 + 2 * MB)
	first.out = data.duplicate()
	second.out = other.duplicate()
	first.digest = _hashing()
	second.digest = _hashing()
	var t0 := Time.get_ticks_msec()
	var done := _until(b, [first, second], func() -> bool: return first.got >= data.size() and second.got >= other.size(), 60000)
	var ms := Time.get_ticks_msec() - t0
	_row("bulk", done and first.digest.finish().hex_encode() == _sha(data), "8 MB up and back in %d ms" % ms)
	_row("two_at_once", done and second.digest.finish().hex_encode() == _sha(other))
	b.stop()


# the server sends 8 MB and closes while the game is not reading: nothing piles up, nothing is lost, the tail included
func _slow_reader() -> void:
	var b = _bridge("flood")
	var c := _local(b)
	c.reading = false
	c.digest = _hashing()
	_until(b, [c], func() -> bool: return false, 800)
	var waiting: int = b.peak_buffered
	c.reading = true
	var done := _until(b, [c], func() -> bool: return _closed(c), 30000)
	_row("slow_reader", waiting <= Bridge.BUFFER_CAP and done and c.got == BULK and c.digest.finish().hex_encode() == _sha(_pattern(BULK)),
			"peak=%d got=%d of %d" % [b.peak_buffered, c.got, BULK])
	_row("server_half_close", done and b.last_failure == Bridge.SERVER_CLOSED, b.last_failure)
	b.stop()


# the server does not read for a while: the game's writes wait in its own socket, the bridge stays bounded
func _slow_server() -> void:
	_control("hold")
	var b = _bridge("sink")
	var c := _local(b)
	var part := _pattern(BULK)
	var all := PackedByteArray()
	for i in SINK_PARTS: # more than the kernel's buffers on both hops can hold
		all.append_array(part)
	c.out = all.duplicate()
	_until(b, [c], func() -> bool: return false, 800)
	var peak: int = b.peak_buffered
	var left := c.out.size() - c.sent
	_control("release")
	var done := _until(b, [c], func() -> bool: return c.out.is_empty() and c.buf.find(10) >= 0, 30000)
	_row("slow_server", peak <= Bridge.BUFFER_CAP and left > 0 and done, "peak=%d held back in the game=%d" % [b.peak_buffered, left])
	_row("slow_server_intact", done and c.buf.get_string_from_utf8().strip_edges() == _sha(all))
	b.stop()


# the game writes and closes at once: the server still gets it all
func _local_leaves() -> void:
	_control("reset")
	var b = _bridge("count")
	var reasons := []
	b.link_closed.connect(func(r: String) -> void: reasons.append(r))
	var c := _local(b)
	_until(b, [c], func() -> bool: return false, 500)
	c.out = _pattern(100000)
	_until(b, [c], func() -> bool: return c.out.is_empty(), 5000)
	c.tcp.disconnect_from_host()
	var ended := _until(b, [], func() -> bool: return not reasons.is_empty(), 5000)
	_row("local_half_close", ended and reasons == [Bridge.LOCAL_CLOSED] and b.last_failure == "", str(reasons))
	var arrived := ""
	for i in 50:
		arrived = _control("count")
		if arrived == "100000":
			break
		OS.delay_usec(20000)
	_row("local_half_close_delivers", arrived == "100000", arrived)
	b.stop()


func _refused(name: String, b, want: String, ms := 5000) -> void:
	var c := _local(b)
	c.out = "secret room code\n".to_utf8_buffer()
	var t0 := Time.get_ticks_msec()
	var ended := _until(b, [c], func() -> bool: return _closed(c), ms)
	var took := Time.get_ticks_msec() - t0
	_row(name, ended and c.got == 0 and b.last_failure == want, "reason=%s after %d ms, %d bytes back" % [b.last_failure, took, c.got])
	b.stop()


func _refusals() -> void:
	_control("reset")
	_refused("wrong_name", _bridge("wrongname"), Bridge.TLS_FAILED)
	_refused("untrusted", _bridge("untrusted"), Bridge.TLS_FAILED)
	_refused("expired", _bridge("expired"), Bridge.TLS_FAILED)
	_refused("system_roots", _bridge("relay", "localhost", null), Bridge.TLS_FAILED) # what the shipped app does with a test certificate
	_refused("not_tls", _bridge("plain"), Bridge.TLS_FAILED)
	var silent = _bridge("silent")
	silent.handshake_ms = 700
	_refused("handshake_timeout", silent, Bridge.TLS_TIMEOUT)
	_refused("name_not_resolved", _bridge("relay", "no-such-host.invalid"), Bridge.DNS_FAILED, 15000)
	_refused("nobody_listens", _bridge("dead"), Bridge.CONNECT_FAILED)
	OS.delay_usec(200000)
	var leaked := _control("leaked")
	_row("refused_servers_got_nothing", leaked == "0", "application bytes at refused servers: " + leaked)


# Round trip of one short line, direct plain TCP to an echo server against the bridge and a TLS echo server (-1: no echo)
func _rtt(port: int, b, count: int) -> float:
	var c := Local.new()
	c.tcp.connect_to_host("127.0.0.1", port)
	var line := ('{"t":"pk","d":"%s"}\n' % "x".repeat(100)).to_utf8_buffer()
	var times := []
	for i in count + 1:
		var t0 := Time.get_ticks_usec()
		c.got = 0
		c.out = line.duplicate()
		var end := t0 + 2000000
		while c.got < line.size() and Time.get_ticks_usec() < end:
			_pump(b, [c])
			if c.got < line.size():
				OS.delay_usec(step_us)
		if c.got < line.size():
			return -1.0
		if i > 0: # the first carries the handshake
			times.append((Time.get_ticks_usec() - t0) / 1000.0)
	c.tcp.disconnect_from_host()
	times.sort()
	return times[times.size() / 2]


func _delay() -> void:
	for step in [1000, 16667]: # a tight loop, and one poll per frame at 60 fps
		step_us = step
		var count := 200 if step == 1000 else 60
		var b = _bridge("echo")
		var direct := _rtt(int(opt.plainecho), b, count)
		var bridged := _rtt(b.local_port(), b, count)
		_row("delay_%d" % (step / 1000), direct >= 0.0 and bridged >= 0.0 and bridged - direct < 3.0 * step / 1000.0 + 5.0,
				"poll every %.1f ms: median round trip direct %.2f ms, bridged %.2f ms (added %.2f ms)" % [step / 1000.0, direct, bridged, bridged - direct])
		b.stop()
	step_us = 1000


func _server_killed() -> void:
	var b = _bridge("relay")
	var c := _local(b)
	_send(c, {"t": "create"})
	var made := _expect(b, [c], c, "joined")
	_control("kill")
	var t0 := Time.get_ticks_msec()
	var ended := _until(b, [c], func() -> bool: return _closed(c), 5000)
	var took := Time.get_ticks_msec() - t0
	_row("server_killed", not made.is_empty() and ended and b.last_failure == Bridge.SERVER_CLOSED, "reason=%s after %d ms" % [b.last_failure, took])
	_refused("after_the_kill", b, Bridge.CONNECT_FAILED) # the same bridge, dialled again as the client's reconnect does
