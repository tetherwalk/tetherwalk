# SPDX-License-Identifier: GPL-3.0-or-later

## Shared RFC 6455 framing and HTTP head helpers: request header
## parsing, the Upgrade test, the accept key, frames out (server side: never masked), the next whole frame in (client side: masked), a
## plain HTTP response, and the one socket setting both servers need (Nagle off, see no_delay).
## Everything here is static and touches no socket except no_delay: the checks call it with plain bytes.
extends RefCounted

const WS_GUID := "258EAFA5-E914-47DA-95CA-C5AB0DC85B11" # RFC 6455 section 1.3
const REASONS := {200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 426: "Upgrade Required",
	431: "Request Header Fields Too Large", 503: "Service Unavailable"}


## The request head's header lines -> {lower-case name: value}, the first of each name. A security header sent twice is flagged under
## the key "" (the callers refuse the request).
static func headers(lines: PackedStringArray) -> Dictionary:
	var out := {}
	for i in range(1, lines.size()):
		var at := lines[i].find(":")
		if at <= 0:
			continue
		var k := lines[i].left(at).strip_edges().to_lower()
		if out.has(k):
			if k in ["host", "origin", "upgrade", "connection", "sec-websocket-key", "sec-websocket-version"]:
				out[""] = k
			continue
		out[k] = lines[i].substr(at + 1).strip_edges()
	return out


## Does this request head ask for a WebSocket (an Upgrade header naming websocket)?
static func is_upgrade(head: String) -> bool:
	return "websocket" in str(headers(head.split("\r\n")).get("upgrade", "")).to_lower()


## The RFC 6455 accept value of a client key: base64(SHA-1(key + GUID))
static func accept(key: String) -> String:
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA1)
	hc.update((key + WS_GUID).to_utf8_buffer())
	return Marshalls.raw_to_base64(hc.finish())


## Is this a well-formed Sec-WebSocket-Key (16 random bytes in base64)?
static func key_ok(key: String) -> bool:
	return key.length() == 24 and Marshalls.base64_to_raw(key).size() == 16


## The 101 response for a client key
static func switching(key: String) -> PackedByteArray:
	return ("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n" % accept(key)).to_utf8_buffer()


## One frame, server to page: FIN set, never masked (RFC 6455 5.1), the length in 7, 16 or 64 bits
static func frame(op: int, payload: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray([0x80 | op])
	var n := payload.size()
	if n < 126:
		out.append(n)
	elif n < 65536:
		out.append_array([126, n >> 8, n & 0xFF])
	else:
		out.append(127)
		for i in range(7, -1, -1):
			out.append((n >> (8 * i)) & 0xFF)
	out.append_array(payload)
	return out


static func close_frame(code: int, reason: String) -> PackedByteArray:
	var p := PackedByteArray([code >> 8, code & 0xFF])
	p.append_array(reason.to_ascii_buffer().slice(0, 123)) # a control frame carries at most 125 bytes; ASCII keeps the cut valid UTF-8
	return frame(0x8, p)


## The next whole frame at the start of buf (page to server, so masked). Returns one of
##   {"need": true}                              not a whole frame yet
##   {"error": 1002 | 1009}                      protocol error (reserved bits, unmasked) or a frame over `limit` bytes (with `held` already in a fragment)
##   {"fin": bool, "op": int, "payload": bytes, "used": bytes consumed}
static func next_frame(buf: PackedByteArray, limit: int, held := 0) -> Dictionary:
	if buf.size() < 2:
		return {"need": true}
	var fin := buf[0] & 0x80 != 0
	var op := buf[0] & 0x0F
	var n := buf[1] & 0x7F
	var i := 2
	if buf[0] & 0x70 != 0 or buf[1] & 0x80 == 0: # reserved bits, or a frame from the page that is not masked (RFC 6455 5.1)
		return {"error": 1002}
	if n == 126:
		if buf.size() < 4:
			return {"need": true}
		n = (buf[2] << 8) | buf[3]
		i = 4
	elif n == 127:
		if buf.size() < 10:
			return {"need": true}
		n = 0
		for k in 8:
			n = (n << 8) | buf[2 + k]
		i = 10
	if n < 0 or n > limit or held + n > limit:
		return {"error": 1009}
	if buf.size() < i + 4 + n:
		return {"need": true}
	var mask := buf.slice(i, i + 4)
	var p := buf.slice(i + 4, i + 4 + n)
	for k in n:
		p[k] = p[k] ^ mask[k % 4]
	return {"fin": fin, "op": op, "payload": p, "used": i + 4 + n}


## "\r\n\r\n" at or after the start of buf (the end of an HTTP request head), -1 when it has not arrived
static func head_end(buf: PackedByteArray) -> int:
	return buf.get_string_from_ascii().find("\r\n\r\n")


## A whole HTTP response. csp: the page's Content-Security-Policy; extra: more header lines.
static func response(code: int, mime: String, body: PackedByteArray, csp: String, head_only := false, extra := {}) -> PackedByteArray:
	var h := "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %d\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n" % [code, REASONS.get(code, ""), mime, body.size()]
	h += "Content-Security-Policy: %s\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n" % csp
	for k in extra:
		h += "%s: %s\r\n" % [k, extra[k]]
	var out := (h + "\r\n").to_utf8_buffer()
	if not head_only:
		out.append_array(body)
	return out


## Nagle's algorithm off on a WebSocket peer (with Nagle on, a small frame waits for the other side's delayed ACK,
## key-to-picture latency went from about 15 ms to 43 ms median and 61 ms p95 on loopback). Godot leaves it on by default. Both servers call this on the
## peer they move to their socket list.
static func no_delay(peer: StreamPeerTCP) -> void:
	peer.set_no_delay(true)
