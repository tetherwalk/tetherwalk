# SPDX-License-Identifier: GPL-3.0-or-later

## A small obs-websocket 5 client for the "Prepare OBS" button: Hello, Identify with
## the password's SHA-256 / base64 proof, then requests (one at a time or as a batch) matched by their requestId. Written on Godot's own
## WebSocketPeer; it talks to OBS on this computer only (127.0.0.1) and sends nothing anywhere else.
## Every call that waits is a coroutine: `await` it from a node's script or from a SceneTree script (it waits on the tree's process_frame).
## Results are plain dictionaries, never an engine error: {ok: true, ...} or {ok: false, error: "<code>", detail: "..."} (CODES below).
extends RefCounted

const SUBPROTOCOL := "obswebsocket.json"
const RPC_VERSION := 1
const HOST := "127.0.0.1"
const OP_HELLO := 0
const OP_IDENTIFY := 1
const OP_IDENTIFIED := 2
const OP_REQUEST := 6
const OP_RESPONSE := 7
const OP_BATCH := 8
const OP_BATCH_RESPONSE := 9
const CLOSE_AUTH_FAILED := 4009 # obs-websocket's WebSocketCloseCode.AuthenticationFailed
const CONNECT_MS := 4000 # to open the socket and to hear the server's Hello
const REQUEST_MS := 10000
const MIN_MAJOR := 5 # obs-websocket 5 (built into OBS 28 and later)
# What can go wrong, in the order the page words them (obs_prefs.gd LABELS auto_err_<code>)
const CODES: Array[String] = ["unreachable", "old_obs", "password_needed", "bad_password", "closed", "timeout"]

var tree: SceneTree
var peer: WebSocketPeer = null
var hello := {} # the server's Hello data: obsWebSocketVersion, rpcVersion, authentication
var _msgs: Array = []
var _next_id := 0


func _init(t: SceneTree = null) -> void:
	tree = t if t != null else (Engine.get_main_loop() as SceneTree)


## The proof the server wants: base64(sha256(base64(sha256(password + salt)) + challenge)). Static so a test can compare it with another implementation.
static func secret(password: String, salt: String) -> String:
	return Marshalls.raw_to_base64((password + salt).sha256_buffer())


static func auth_string(password: String, salt: String, challenge: String) -> String:
	return Marshalls.raw_to_base64((secret(password, salt) + challenge).sha256_buffer())


static func fail(code: String, detail := "") -> Dictionary:
	return {"ok": false, "error": code, "detail": detail}


## Version text "5.5.2" -> its major number (0 when it is not a version)
static func major(version: Variant) -> int:
	var s := str(version)
	return int(s.split(".")[0]) if s != "" and s[0].is_valid_int() else 0


func is_open() -> bool:
	return peer != null and peer.get_ready_state() == WebSocketPeer.STATE_OPEN


## Opens the socket on `port`, waits for Hello and identifies (with the password when the server asks for one).
func open(port: int, password := "") -> Dictionary:
	close()
	peer = WebSocketPeer.new()
	peer.supported_protocols = PackedStringArray([SUBPROTOCOL])
	if peer.connect_to_url("ws://%s:%d" % [HOST, port]) != OK:
		return fail("unreachable")
	var t0 := Time.get_ticks_msec()
	while true:
		_drain()
		var st := peer.get_ready_state()
		if st == WebSocketPeer.STATE_OPEN:
			break
		if st == WebSocketPeer.STATE_CLOSED:
			return fail("unreachable") # nothing listens there (OBS is off or its WebSocket server is), or the other side does not speak obs-websocket 5
		if Time.get_ticks_msec() - t0 > CONNECT_MS:
			peer.close()
			return fail("unreachable", "timeout")
		await tree.process_frame
	var m: Variant = await _wait(func(x: Dictionary) -> bool: return int(x.op) == OP_HELLO, CONNECT_MS)
	if m == null:
		return fail("closed") if peer.get_ready_state() != WebSocketPeer.STATE_OPEN else fail("old_obs", "no Hello") # a version 4 plugin never says Hello
	hello = m.d
	if major(hello.get("obsWebSocketVersion", "")) < MIN_MAJOR or int(hello.get("rpcVersion", 0)) < RPC_VERSION:
		close()
		return fail("old_obs", str(hello.get("obsWebSocketVersion", "")))
	var ident := {"rpcVersion": RPC_VERSION, "eventSubscriptions": 0}
	var au: Variant = hello.get("authentication")
	if au is Dictionary:
		if password == "":
			close()
			return fail("password_needed")
		ident["authentication"] = auth_string(password, str(au.get("salt", "")), str(au.get("challenge", "")))
	_send({"op": OP_IDENTIFY, "d": ident})
	var r: Variant = await _wait(func(x: Dictionary) -> bool: return int(x.op) == OP_IDENTIFIED, CONNECT_MS)
	if r == null:
		var code := peer.get_close_code()
		if peer.get_ready_state() != WebSocketPeer.STATE_OPEN:
			return fail("bad_password") if code == CLOSE_AUTH_FAILED or au is Dictionary else fail("closed", str(code))
		return fail("timeout")
	return {"ok": true, "version": str(hello.get("obsWebSocketVersion", "")), "rpc": int(r.d.get("negotiatedRpcVersion", 1))}


func close() -> void:
	if peer != null and peer.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		peer.close(1000)
	_msgs.clear()


## One request. {ok, code, comment, data}: `ok` is OBS's own verdict; code 0 with ok=false is a transport failure (comment "closed" or "timeout").
func request(type: String, data := {}, timeout_ms := REQUEST_MS) -> Dictionary:
	var id := _new_id(type)
	var msg := {"requestType": type, "requestId": id}
	if not data.is_empty():
		msg["requestData"] = data
	_send({"op": OP_REQUEST, "d": msg})
	var m: Variant = await _wait(func(x: Dictionary) -> bool: return int(x.op) == OP_RESPONSE and str(x.d.get("requestId", "")) == id, timeout_ms)
	if m == null:
		return {"ok": false, "code": 0, "comment": "closed" if not is_open() else "timeout", "data": {}, "type": type}
	return _status(type, m.d)


## Several requests in one message, run in order by OBS. requests: [{requestType, requestData}]. Returns {ok: every one worked, results: [...]}
## with the same shape as request; the results line up with the requests.
func batch(requests: Array, halt_on_failure := false, timeout_ms := REQUEST_MS) -> Dictionary:
	var id := _new_id("batch")
	var list: Array = []
	var ids: Array = []
	for r in requests:
		var rid := _new_id(str(r.requestType))
		ids.append(rid)
		var one := {"requestType": r.requestType, "requestId": rid}
		if r.get("requestData", {}) is Dictionary and not r.get("requestData", {}).is_empty():
			one["requestData"] = r.requestData
		list.append(one)
	_send({"op": OP_BATCH, "d": {"requestId": id, "haltOnFailure": halt_on_failure, "executionType": 0, "requests": list}})
	var m: Variant = await _wait(func(x: Dictionary) -> bool: return int(x.op) == OP_BATCH_RESPONSE and str(x.d.get("requestId", "")) == id, timeout_ms)
	var results: Array = []
	if m == null:
		for r in requests:
			results.append({"ok": false, "code": 0, "comment": "closed" if not is_open() else "timeout", "data": {}, "type": str(r.requestType)})
		return {"ok": false, "results": results}
	var all_ok := true
	var got: Array = m.d.get("results", [])
	for i in requests.size():
		var res: Dictionary
		if i < got.size() and got[i] is Dictionary:
			res = _status(str(requests[i].requestType), got[i])
		else:
			res = {"ok": false, "code": 0, "comment": "skipped", "data": {}, "type": str(requests[i].requestType)} # a halted batch
		all_ok = all_ok and res.ok
		results.append(res)
	return {"ok": all_ok, "results": results}


static func _status(type: String, d: Dictionary) -> Dictionary:
	var st: Dictionary = d.get("requestStatus", {}) if d.get("requestStatus") is Dictionary else {}
	return {"ok": st.get("result", false) == true, "code": int(st.get("code", 0)), "comment": str(st.get("comment", "")),
		"data": d.get("responseData", {}) if d.get("responseData") is Dictionary else {}, "type": type}


func _new_id(prefix: String) -> String:
	_next_id += 1
	return "%s-%d" % [prefix, _next_id]


func _send(msg: Dictionary) -> void:
	if peer != null and peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
		peer.send_text(JSON.stringify(msg))


# Reads what arrived into _msgs (messages without a numeric op and a data object are dropped; events are not subscribed to)
func _drain() -> void:
	if peer == null:
		return
	peer.poll()
	while peer.get_available_packet_count() > 0:
		var v: Variant = JSON.parse_string(peer.get_packet().get_string_from_utf8())
		if v is Dictionary and (v.get("op") is float or v.get("op") is int) and v.get("d") is Dictionary:
			_msgs.append(v)


# The first message `match` accepts (removed from the inbox), or null on timeout or when the socket closed
func _wait(match_fn: Callable, timeout_ms: int) -> Variant:
	var t0 := Time.get_ticks_msec()
	while true:
		_drain()
		for i in _msgs.size():
			if match_fn.call(_msgs[i]):
				return _msgs.pop_at(i)
		if peer.get_ready_state() == WebSocketPeer.STATE_CLOSED or Time.get_ticks_msec() - t0 > timeout_ms:
			return null
		await tree.process_frame
	return null
