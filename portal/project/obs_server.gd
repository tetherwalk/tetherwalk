# SPDX-License-Identifier: GPL-3.0-or-later

## The OBS view's HTTP server: a tiny read-only server on 127.0.0.1 ONLY. It never binds another address,
## never opens an outbound connection, answers GET and HEAD only, and serves the static page from res://obs/ plus the JSON feed.
## Started by ObsControl only when the streamer turns the view on; stop closes the listener and every client.
## handle is pure (request text in, response bytes out) so the checks can test every route without a socket.
## 
## Pokélink themes: when the pref `pokelink` is on, a GET on "/" with
## `Upgrade: websocket` becomes a minimal RFC 6455 server for a Pokélink v2 browser source: the accept key by SHA-1, unmasked binary
## frames out, masked frames in, ping/pong/close, WS_MAX sockets. The page sends one text frame, the v2 handshake (version must be
## WS_VERSION), and answers with the feed as v2 protobuf messages (pokelink_feed.gd) and push what changed, at most every WS_PUSH_MS.
## Same loopback, same Host check, and an Origin allowlist (WS_ORIGINS): a web page of any other origin cannot open the socket.
extends RefCounted

const ObsPrefs := preload("res://obs_prefs.gd")
const PL := preload("res://pokelink_feed.gd")
const WsFraming := preload("res://ws_framing.gd") # the RFC 6455 framing and HTTP head helpers, shared with the phone server

const MAX_HEADER := 8192 # bytes of request head the server is willing to read
const TIMEOUT_MS := 5000 # a client that has not finished its request by then is dropped
const MAX_CLIENTS := 16
# /obs-pixel.woff2: the pixel look's fallback font (Pixelify Sans, SIL OFL 1.1, licence next to it). Stored as .bin so Godot does not import it as a font resource
# (the export would then carry an import copy, not this file); the CSP's default-src 'self' already covers font loads.
const ASSETS := {"/obs.js": ["obs.js", "text/javascript; charset=utf-8"], "/obs.css": ["obs.css", "text/css; charset=utf-8"],
	"/obs-pixel.woff2": ["pixelify-sans-latin.woff2.bin", "font/woff2"]}
const CSP := "default-src 'self'; img-src 'self' data:; style-src 'self'; connect-src 'self'; frame-ancestors 'none'"

var server: TCPServer = null
var port := 0
var feed_provider := Callable() # -> Dictionary: the current feed (obs_state.gd build)
var icon_provider := Callable() # (species: int) -> PackedByteArray: a party icon's PNG from memory (empty: none)
var assets = null # obs_assets.gd: the pixel styles' font, badges and Gym Leaders (memory only); null: none
var art_provider := Callable() # (name: String) -> PackedByteArray: one of the streamer's own pictures (ObsPrefs.ART; empty: none)
var skin_provider := Callable() # (name: String, file: String) -> PackedByteArray: a file of the streamer's own skin (empty: refused or absent)
var clients: Array[Dictionary] = [] # {peer: StreamPeerTCP, buf: PackedByteArray, t0: int}
var asset_dir := "res://obs/"
var served := 0 # requests answered (the checks read it)

# ---- the Pokélink WebSocket ----
# The only pages that may open the socket: Pokélink's hosted themes. "null" (a theme the streamer saved and opened as a local file, but
# also what any sandboxed iframe sends) is accepted only while the "local theme" setting is on (local_theme, off by default).
# If Pokélink moves its themes, this line is the one to change (plan 2.4).
const WS_ORIGINS: Array[String] = ["https://assets.pokelink.xyz"]
const WS_LOCAL_ORIGIN := "null"
const WS_MAX := 8 # sockets at once (a streamer uses one to three sources)
const WS_VERSION := 2 # the v2 handshake's "version"; any other is refused and remembered for the settings page
const WS_PUSH_MS := 250 # at most 4 pushes a second, however fast the game changes
const WS_MAX_MSG := 4096 # bytes of one message from the page (its handshake is about 90)
const WS_PING_MS := 20000 # a ping after this long without one
const WS_IDLE_MS := 60000 # a socket that sent nothing (not even a pong) for this long is dropped
var local_theme := false # the pref (ObsControl sets it): also accept the "null" origin of a theme opened from a file on this device
var pokelink := false # the pref (ObsControl sets it): off, an upgrade request is a 404
var pl_prefs: Object = null # obs_prefs.gd, for the v2 user names (PL.username)
var sockets: Array[Dictionary] = [] # {peer, buf, frag, frag_op, t0, seen, ping, live}
var ws_refused := 0 # connections refused (the checks and the settings page read it)
var ws_last_refusal := {} # {"why": host|off|origin|version|format|handshake|full|protocol, "detail": what was seen}: shows it
var ws_pushes := 0 # push rounds that sent something (the checks read it)
var _pl_sent := {} # "user|channel" -> {"content": bytes without the change id, "bytes": what the sockets got}: the state a new socket gets
var _pl_n := {} # "user|channel" -> the change counter (PartyObject.changeId), never reset while the server runs
var _pl_graves := {} # side -> the grave ids last sent (PokemonDeath / PokemonRevive are what changed)
var _pl_tick := -WS_PUSH_MS


## Start listening. Only the loopback address is ever passed to the engine. Returns OK or the engine's error.
func start(p: int) -> int:
	stop()
	var s := TCPServer.new()
	var err := s.listen(p, ObsPrefs.HOST)
	if err != OK:
		return err
	server = s
	port = p
	return OK


func running() -> bool:
	return server != null and server.is_listening()


func stop() -> void:
	for c in clients:
		(c.peer as StreamPeerTCP).disconnect_from_host()
	clients.clear()
	ws_close_all(1001, "server stopped")
	if server != null:
		server.stop()
	server = null
	port = 0


## Called every frame by ObsControl: accept, read what arrived, answer complete requests
func poll() -> void:
	if not running():
		return
	while server.is_connection_available():
		var peer := server.take_connection()
		if peer == null:
			break
		if clients.size() >= MAX_CLIENTS:
			peer.disconnect_from_host()
			continue
		clients.append({"peer": peer, "buf": PackedByteArray(), "t0": Time.get_ticks_msec()})
	var keep: Array[Dictionary] = []
	for c in clients:
		var peer: StreamPeerTCP = c.peer
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			continue
		var n := peer.get_available_bytes()
		if n > 0:
			var got := peer.get_data(n)
			if got[0] == OK:
				c.buf.append_array(got[1])
		var head_end := _head_end(c.buf)
		if head_end >= 0 or c.buf.size() > MAX_HEADER:
			if head_end >= 0 and is_upgrade(c.buf.slice(0, head_end).get_string_from_utf8()):
				var u := upgrade(c.buf.slice(0, head_end + 4).get_string_from_utf8())
				peer.put_data(u.bytes)
				served += 1
				if u.code == 101:
					WsFraming.no_delay(peer) # Nagle off: a small frame must not wait for the page's delayed ACK
					var now := Time.get_ticks_msec()
					sockets.append({"peer": peer, "buf": c.buf.slice(head_end + 4), "frag": PackedByteArray(), "frag_op": 0, "t0": now, "seen": now, "ping": now, "live": false})
				else:
					peer.disconnect_from_host()
				continue
			if head_end >= 0:
				peer.put_data(handle(c.buf.get_string_from_utf8()))
			else:
				peer.put_data(_response(431, "text/plain", "Request too large".to_utf8_buffer()))
			served += 1
			peer.disconnect_from_host()
			continue
		if Time.get_ticks_msec() - int(c.t0) > TIMEOUT_MS:
			peer.disconnect_from_host()
			continue
		keep.append(c)
	clients = keep
	if not sockets.is_empty():
		_ws_poll()


static func _head_end(buf: PackedByteArray) -> int:
	var s := buf.get_string_from_ascii()
	return s.find("\r\n\r\n")


## One request (the head as text) -> the whole response as bytes
func handle(request: String) -> PackedByteArray:
	var lines := request.split("\r\n")
	var parts := lines[0].split(" ")
	if parts.size() != 3 or not parts[2].begins_with("HTTP/"):
		return _response(400, "text/plain", "Bad request".to_utf8_buffer())
	var method := parts[0]
	if method != "GET" and method != "HEAD":
		return _response(405, "text/plain", "Method not allowed".to_utf8_buffer(), method == "HEAD", {"Allow": "GET, HEAD"})
	var host := ""
	var origin := ""
	for i in range(1, lines.size()):
		if lines[i].to_lower().begins_with("host:"):
			host = lines[i].substr(5).strip_edges().to_lower()
		elif lines[i].to_lower().begins_with("origin:"):
			origin = lines[i].substr(7).strip_edges()
	if not _host_ok(host):
		return _response(403, "text/plain", "Forbidden".to_utf8_buffer())
	var target := parts[1]
	var path := target.get_slice("?", 0)
	var head_only := method == "HEAD"
	if path == "/" or path.begins_with("/view/"):
		var view := "all" if path == "/" else path.trim_prefix("/view/")
		if not ObsPrefs.VIEWS.has(view):
			return _response(404, "text/plain", "Not found".to_utf8_buffer(), head_only)
		return _file("index.html", "text/html; charset=utf-8", head_only)
	if ASSETS.has(path):
		return _file(ASSETS[path][0], ASSETS[path][1], head_only)
	if path.begins_with("/icon/") and path.ends_with(".png"):
		var n := path.trim_prefix("/icon/").trim_suffix(".png")
		var png: PackedByteArray = icon_provider.call(int(n)) if (n.is_valid_int() and icon_provider.is_valid()) else PackedByteArray()
		if png.is_empty():
			return _response(404, "text/plain", "Not found".to_utf8_buffer(), head_only)
		# A Pokélink theme (useLocalSprites) loads the icon from its own origin with the `crossorigin` attribute; without this header the
		# browser refuses the picture (digital-hex). Only that one origin and only while the Pokélink switch is on.
		var cors := {"Access-Control-Allow-Origin": origin, "Vary": "Origin"} if (pokelink and origin == WS_ORIGINS[0]) else {}
		return _response(200, "image/png", png, head_only, cors)
	if path.begins_with("/art/") and path.ends_with(".png"):
		var a := path.trim_prefix("/art/").trim_suffix(".png")
		var pic: PackedByteArray = art_provider.call(a) if (ObsPrefs.ART.has(a) and art_provider.is_valid()) else PackedByteArray()
		if pic.is_empty():
			return _response(404, "text/plain", "Not found".to_utf8_buffer(), head_only)
		return _response(200, "image/png", pic, head_only)
	if path.begins_with("/skin/"): # the streamer's own skins: /skin/<name>/skin.css and /skin/<name>/<file>.png; anything else is a 404
		var sp := path.trim_prefix("/skin/").split("/")
		var body := PackedByteArray()
		if sp.size() == 2 and ObsPrefs.skin_name_ok(sp[0]) and ObsPrefs.skin_file_ok(sp[1]) and skin_provider.is_valid():
			body = skin_provider.call(sp[0], sp[1])
		if body.is_empty():
			return _response(404, "text/plain", "Not found".to_utf8_buffer(), head_only)
		return _response(200, "text/css; charset=utf-8" if sp[1] == "skin.css" else "image/png", body, head_only)
	if path.begins_with("/font/") or path == "/badges.png" or path.begins_with("/leader/") or path.begins_with("/badge/"):
		var png := _pixel_asset(path, target)
		if png.is_empty():
			return _response(404, "text/plain", "Not found".to_utf8_buffer(), head_only)
		return _response(200, "image/png", png, head_only)
	if path == "/api/state":
		return _json(_feed(), head_only)
	if path.begins_with("/api/"):
		var v := path.trim_prefix("/api/")
		if ObsPrefs.VIEWS.has(v):
			return _json(view_json(v, _feed()), head_only)
	return _response(404, "text/plain", "Not found".to_utf8_buffer(), head_only)


# /font/ink.png and /font/shadow.png (?u=1-4: the glyph atlas scaled by whole pixels), /badges.png, /leader/<1-8>.png: from memory, empty when
# the game has not sent them (yet)
func _pixel_asset(path: String, target: String) -> PackedByteArray:
	if assets == null:
		return PackedByteArray()
	if path == "/badges.png":
		return assets.badges_png()
	if path.begins_with("/leader/") and path.ends_with(".png"):
		var n := path.trim_prefix("/leader/").trim_suffix(".png")
		return assets.leader_png(int(n)) if n.is_valid_int() else PackedByteArray()
	if path.begins_with("/badge/") and path.ends_with(".png"): # one badge of the sheet, 1-8 (the sprite a Pokélink Badge names)
		var n := path.trim_prefix("/badge/").trim_suffix(".png")
		return badge_png(assets.badges_png(), int(n)) if (n.is_valid_int() and str(int(n)) == n) else PackedByteArray()
	if path == "/font/ink.png" or path == "/font/shadow.png":
		var u := 1
		for kv in target.get_slice("?", 1).split("&") if "?" in target else PackedStringArray():
			if kv.begins_with("u=") and kv.substr(2).is_valid_int():
				u = clampi(int(kv.substr(2)), 1, 4)
		return assets.font_png(path == "/font/ink.png", u)
	return PackedByteArray()


# Only the portal's own address: a page of another origin cannot reach the feed through a rebound name (DNS rebinding)
func _host_ok(host: String) -> bool:
	return host == "%s:%d" % [ObsPrefs.HOST, port] or host == "localhost:%d" % port


func _feed() -> Dictionary:
	return feed_provider.call() if feed_provider.is_valid() else {}


## The part of the feed a view draws (a smaller document for a page that wants one view only)
static func view_json(view: String, feed: Dictionary) -> Dictionary:
	var keep := {
		"all": [], "scene": [], "party": ["live", "me", "partner", "labels", "icons", "tints", "pixel"], "links": ["live", "links", "challenge", "labels", "icons", "tints", "pixel"],
		"graveyard": ["live", "graveyard", "deaths", "labels", "icons", "tints", "pixel"], "progress": ["live", "me", "partner", "deaths", "challenge", "room", "labels", "pixel"],
		"guide": ["live", "guide", "labels", "icons", "tints", "pixel"],
	}[view] as Array
	if keep.is_empty():
		return feed
	var out := {"v": 1}
	for k in keep:
		if feed.has(k):
			out[k] = feed[k]
	return out


func _json(d: Dictionary, head_only: bool) -> PackedByteArray:
	return _response(200, "application/json; charset=utf-8", JSON.stringify(d).to_utf8_buffer(), head_only)


func _file(name: String, mime: String, head_only: bool) -> PackedByteArray:
	var f := FileAccess.open(asset_dir + name, FileAccess.READ)
	if f == null:
		return _response(404, "text/plain", "Not found".to_utf8_buffer(), head_only)
	return _response(200, mime, f.get_buffer(f.get_length()), head_only)


static func _response(code: int, mime: String, body: PackedByteArray, head_only := false, extra := {}) -> PackedByteArray:
	return WsFraming.response(code, mime, body, CSP, head_only, extra)


## Badge n (1-8) of the 128x16 sheet the game read (obs_assets.gd badges_png): a 16x16 PNG; empty when n is out of range or no sheet came
static func badge_png(sheet: PackedByteArray, n: int) -> PackedByteArray:
	if sheet.is_empty() or n < 1 or n > PL.BADGES:
		return PackedByteArray()
	var img := Image.new()
	if img.load_png_from_buffer(sheet) != OK or img.get_width() < 16 * PL.BADGES or img.get_height() < 16:
		return PackedByteArray()
	return img.get_region(Rect2i(16 * (n - 1), 0, 16, 16)).save_png_to_buffer()


# ---------------------------------------------------------------------------------------------------------------------------------
# The Pokélink WebSocket

# The request head's header lines -> {lower-case name: value}, the first of each name. A security header sent twice is flagged under
# the key "" (upgrade refuses the request).
static func _headers(lines: PackedStringArray) -> Dictionary:
	return WsFraming.headers(lines)


## Does this request head ask for a WebSocket (an Upgrade header naming websocket)?
static func is_upgrade(head: String) -> bool:
	return WsFraming.is_upgrade(head)


## The RFC 6455 accept value of a client key: base64(SHA-1(key + GUID))
static func ws_accept(key: String) -> String:
	return WsFraming.accept(key)


## An upgrade request head -> {"code": 101 or the refusal's HTTP code, "bytes": the whole response}. No socket here: poll moves the
## peer to `sockets` on a 101. Refusals are counted and the last one is kept (ws_last_refusal) for the settings page.
func upgrade(request: String) -> Dictionary:
	var lines := request.split("\r\n")
	var parts := lines[0].split(" ")
	var h := _headers(lines)
	if parts.size() != 3 or parts[0] != "GET" or parts[2] != "HTTP/1.1" or h.has(""):
		return _ws_no(400, "protocol", "bad request line or a header sent twice")
	if not _host_ok(str(h.get("host", "")).to_lower()):
		return _ws_no(403, "host", str(h.get("host", "")))
	if not pokelink:
		return _ws_no(404, "off", "")
	if parts[1].get_slice("?", 0) != "/":
		return _ws_no(404, "protocol", parts[1].get_slice("?", 0))
	var origin := str(h.get("origin", "(none)"))
	if not WS_ORIGINS.has(origin) and not (local_theme and origin == WS_LOCAL_ORIGIN):
		return _ws_no(403, "origin", origin)
	if not str(h.get("connection", "")).to_lower().replace(" ", "").split(",").has("upgrade"):
		return _ws_no(400, "protocol", "no Connection: Upgrade")
	if str(h.get("sec-websocket-version", "")) != "13":
		return _ws_no(426, "protocol", "WebSocket version " + str(h.get("sec-websocket-version", "")), {"Sec-WebSocket-Version": "13"})
	var key := str(h.get("sec-websocket-key", ""))
	if key.length() != 24 or Marshalls.base64_to_raw(key).size() != 16:
		return _ws_no(400, "protocol", "bad Sec-WebSocket-Key")
	if sockets.size() >= WS_MAX:
		return _ws_no(503, "full", str(WS_MAX))
	var head := "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n" % ws_accept(key)
	return {"code": 101, "bytes": head.to_utf8_buffer()}


func _ws_no(code: int, why: String, detail: String, extra := {}) -> Dictionary:
	_refuse(why, detail)
	return {"code": code, "bytes": _response(code, "text/plain", ("Refused: " + why).to_utf8_buffer(), false, extra)}


# Counted, kept for the settings page, and printed once per new reason (a theme retries every second: no flood)
func _refuse(why: String, detail: String) -> void:
	ws_refused += 1
	var r := {"why": why, "detail": detail.left(80)}
	if r != ws_last_refusal:
		print("OBS Pokelink socket refused: %s %s" % [why, r.detail])
	ws_last_refusal = r


## One frame, server to page: FIN set, never masked (RFC 6455 5.1), the length in 7, 16 or 64 bits
static func ws_frame(op: int, payload: PackedByteArray) -> PackedByteArray:
	return WsFraming.frame(op, payload)


static func ws_close_frame(code: int, reason: String) -> PackedByteArray:
	return WsFraming.close_frame(code, reason)


func ws_live() -> int:
	var n := 0
	for s in sockets:
		n += 1 if s.live else 0
	return n


## Close every socket (the pref went off, the server stops)
func ws_close_all(code: int, reason: String) -> void:
	for s in sockets:
		(s.peer as StreamPeerTCP).put_data(ws_close_frame(code, reason))
		(s.peer as StreamPeerTCP).disconnect_from_host()
	sockets.clear()
	_pl_reset()


func set_local_theme(on: bool) -> void:
	local_theme = on
	if not on:
		ws_close_all(1001, "Local themes turned off") # a socket opened from a file closes with the switch


func set_pokelink(on: bool) -> void:
	pokelink = on
	if not on:
		ws_close_all(1001, "Pokelink themes turned off")


func _pl_reset() -> void:
	_pl_sent.clear()
	_pl_graves.clear()
	_pl_tick = -WS_PUSH_MS


func _ws_poll() -> void:
	var now := Time.get_ticks_msec()
	var keep: Array[Dictionary] = []
	for s in sockets:
		var peer: StreamPeerTCP = s.peer
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			continue
		var n := peer.get_available_bytes()
		if n > 0:
			var got := peer.get_data(n)
			if got[0] == OK:
				s.buf.append_array(got[1])
				s.seen = now
		if not _ws_read(s):
			peer.disconnect_from_host()
			continue
		if not s.live and now - int(s.t0) > TIMEOUT_MS:
			_refuse("handshake", "none within %d ms" % TIMEOUT_MS)
			peer.put_data(ws_close_frame(1008, "no handshake"))
			peer.disconnect_from_host()
			continue
		if now - int(s.seen) > WS_IDLE_MS:
			peer.disconnect_from_host()
			continue
		if s.live and now - int(s.ping) > WS_PING_MS:
			peer.put_data(ws_frame(0x9, PackedByteArray()))
			s.ping = now
		keep.append(s)
	sockets = keep
	if ws_live() == 0:
		if sockets.is_empty():
			_pl_reset() # nobody watches: the next socket starts from a fresh state and no old grave turns into a death
		return
	if now - _pl_tick >= WS_PUSH_MS:
		var out := _pl_update(now)
		if not out.is_empty():
			ws_pushes += 1
		for s in sockets:
			if s.live:
				for b in out:
					(s.peer as StreamPeerTCP).put_data(ws_frame(0x2, b))


# Read every whole frame in s.buf. False: the socket is done (closed by the page, a protocol error, a refused handshake).
func _ws_read(s: Dictionary) -> bool:
	var peer: StreamPeerTCP = s.peer
	while true:
		var b: PackedByteArray = s.buf
		if b.size() < 2:
			return true
		var fin := b[0] & 0x80 != 0
		var op := b[0] & 0x0F
		var n := b[1] & 0x7F
		var i := 2
		if b[0] & 0x70 != 0 or b[1] & 0x80 == 0: # reserved bits, or a frame from the page that is not masked (RFC 6455 5.1)
			_refuse("protocol", "unmasked frame or reserved bits")
			peer.put_data(ws_close_frame(1002, "protocol error"))
			return false
		if n == 126:
			if b.size() < 4:
				return true
			n = (b[2] << 8) | b[3]
			i = 4
		elif n == 127:
			if b.size() < 10:
				return true
			n = 0
			for k in 8:
				n = (n << 8) | b[2 + k]
			i = 10
		if n < 0 or n > WS_MAX_MSG or s.frag.size() + n > WS_MAX_MSG:
			peer.put_data(ws_close_frame(1009, "message too big"))
			return false
		if b.size() < i + 4 + n:
			return true
		var mask := b.slice(i, i + 4)
		var p := b.slice(i + 4, i + 4 + n)
		for k in n:
			p[k] = p[k] ^ mask[k % 4]
		s.buf = b.slice(i + 4 + n)
		if op >= 0x8 and (not fin or n > 125): # a control frame is never fragmented and holds at most 125 bytes
			peer.put_data(ws_close_frame(1002, "protocol error"))
			return false
		match op:
			0x8: # close: answer with the same code, then the socket ends
				peer.put_data(ws_frame(0x8, p.slice(0, 2)))
				return false
			0x9:
				peer.put_data(ws_frame(0xA, p))
			0xA:
				pass
			0x1, 0x2:
				if s.frag_op != 0:
					peer.put_data(ws_close_frame(1002, "protocol error"))
					return false
				if not fin:
					s.frag_op = op
					s.frag = p
				elif not _ws_message(s, op, p):
					return false
			0x0:
				if s.frag_op == 0:
					peer.put_data(ws_close_frame(1002, "protocol error"))
					return false
				s.frag.append_array(p)
				if fin:
					var whole: PackedByteArray = s.frag
					var wop: int = s.frag_op
					s.frag = PackedByteArray()
					s.frag_op = 0
					if not _ws_message(s, wop, whole):
						return false
			_:
				peer.put_data(ws_close_frame(1002, "protocol error"))
				return false
	return true


# A whole message from the page. Before the handshake it must be the v2 handshake; after it, nothing the page says matters.
func _ws_message(s: Dictionary, op: int, p: PackedByteArray) -> bool:
	if s.live:
		return true
	var peer: StreamPeerTCP = s.peer
	var d: Variant = JSON.parse_string(p.get_string_from_utf8()) if op == 0x1 else null
	var hs: Variant = d.get("handshake") if d is Dictionary else null
	if not hs is Dictionary:
		_refuse("handshake", "not a v2 handshake")
		peer.put_data(ws_close_frame(1008, "expected a handshake"))
		return false
	var v: Variant = hs.get("version")
	if not (v is float or v is int) or float(v) != float(WS_VERSION):
		var vs := str(int(v)) if (v is float and v == floorf(v) and absf(v) < 1e9) else str(v).left(20) # JSON 3 reads as 3.0
		_refuse("version", vs)
		peer.put_data(ws_close_frame(1008, "handshake version %s: this server speaks %d" % [vs, WS_VERSION]))
		return false
	if str(hs.get("dataType", "Protobuf")) != "Protobuf" or is_same(hs.get("gzip", false), true):
		_refuse("format", "%s gzip=%s" % [str(hs.get("dataType", "")), str(hs.get("gzip", false))])
		peer.put_data(ws_close_frame(1003, "only Protobuf without gzip"))
		return false
	if _pl_sent.is_empty() and ws_live() == 0:
		_pl_update(Time.get_ticks_msec())
	s.live = true
	for k in _pl_sent:
		peer.put_data(ws_frame(0x2, _pl_sent[k].bytes))
	return true


# The feed as v2 messages, compared with what was sent: returns the bytes to push (changed messages, a PokemonDeath / PokemonRevive
# before the GraveyardUpdate that shows it) and keeps the new state. A changed Party carries the next change counter.
func _pl_update(now: int) -> Array[PackedByteArray]:
	_pl_tick = now
	var feed := _feed()
	var out: Array[PackedByteArray] = []
	var next := {}
	var sides := {}
	for m in PL.messages(feed, pl_prefs):
		var key := "%s|%s" % [m.user, m.channel]
		sides[m.side] = true
		var old: Dictionary = _pl_sent.get(key, {})
		if old.get("content") == m.bytes:
			next[key] = old
			continue
		var b: PackedByteArray = m.bytes
		if m.channel == PL.CH_PARTY:
			_pl_n[key] = int(_pl_n.get(key, 0)) + 1
			b = PL.party(feed, m.side, m.user, true, _pl_n[key])
		elif m.channel == PL.CH_GRAVEYARD:
			out.append_array(_pl_grave_events(feed, m.side, m.user))
		next[key] = {"content": m.bytes, "bytes": b}
		out.append(b)
	for side in ["me", "partner"]:
		if not sides.has(side):
			_pl_graves.erase(side) # the side left: when it comes back its graves are its state, not new deaths
	_pl_sent = next
	return out


func _pl_grave_events(feed: Dictionary, side: String, user: String) -> Array[PackedByteArray]:
	var now_graves := PL.graves(feed, side)
	var out: Array[PackedByteArray] = []
	if not _pl_graves.has(side):
		_pl_graves[side] = now_graves.map(func(g): return g.grave_id)
		return out
	var ch := PL.grave_changes(_pl_graves[side], now_graves)
	_pl_graves[side] = ch.ids
	for g in ch.died:
		out.append(PL.death(g, user, true, feed.get("tints", {})))
	for id in ch.revived:
		out.append(PL.revive(id, user))
	return out
