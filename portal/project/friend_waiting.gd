# SPDX-License-Identifier: GPL-3.0-or-later

## "Your partner is waiting", for the online rooms only (nothing is asked while they are off): asks the server, for each partner of the list
## that has a pair key there, whether somebody else is in their room now (docs/protocol.md "Waiting"). The key is not sent, only its SHA-256;
## this device's seat and seat secret go with it, so that its own held seat is not taken for the partner. One connection, one line per
## partner, nothing is joined or made. A server that does not know the question or does not answer gives nothing. No search, no strangers:
## only the holder of a key can ask about it. Run like relay.gd: start once, then poll every frame until `done`; nothing here blocks on a TLS server.
extends RefCounted

const BetaScope := preload("res://beta_scope.gd")
const Bridge := preload("res://online_bridge.gd")
const UiPrefs := preload("res://ui_prefs.gd")

# The entries of the friends list whose partner is in the room now: the very dictionaries (compare with is_same), so that the list may
# change its order while the answers come
var waiting: Array[Dictionary] = []
var done := true
var limit_ms := 8000

var _bridge: RefCounted = null
var _tcp := StreamPeerTCP.new()
var _asked: Array[Dictionary] = [] # entries still to be answered, in the order sent
var _lines := ""
var _buf := PackedByteArray()
var _since := 0


## `list` is friends.list; `server` the server as the friends entries keep it. `roots` replaces the trusted roots (checks).
func start(server: String, list: Array, roots: X509Certificate = null) -> void:
	stop()
	waiting = []
	if not (BetaScope.ONLINE_ROOMS_OFFERED or UiPrefs.online_rooms()):
		return
	for f: Dictionary in list:
		if f.get("local", false) or f.get("gone", false) or not f.has("secret") or str(f.server) != server:
			continue
		var ask := {"t": "waiting", "have": str(f.secret).to_lower().sha256_text()}
		if f.has("seat"):
			ask["seat"] = f.seat
		if f.has("vk"):
			ask["sk"] = f.vk
		_asked.append(f)
		_lines += JSON.stringify(ask) + "\n"
	var to := Bridge.parse_address(server)
	if _asked.is_empty() or to.has("error"):
		return
	var host := str(to.host)
	var port := int(to.port)
	if to.tls:
		_bridge = Bridge.new()
		if _bridge.start(host, port, roots) != OK:
			return
		host = Bridge.LOOPBACK
		port = _bridge.local_port()
	if _tcp.connect_to_host(host, port) != OK:
		return
	done = false
	_since = Time.get_ticks_msec()


func poll() -> void:
	if done:
		return
	if _bridge != null:
		_bridge.poll()
	_tcp.poll()
	var st := _tcp.get_status()
	if st == StreamPeerTCP.STATUS_CONNECTED:
		if _lines != "":
			_tcp.put_data(_lines.to_utf8_buffer())
			_lines = ""
		var n := _tcp.get_available_bytes()
		if n > 0 and _buf.size() < 65536:
			_buf.append_array(_tcp.get_data(mini(n, 65536))[1])
		var end := _buf.find(10)
		while end >= 0 and not _asked.is_empty():
			var msg: Variant = JSON.parse_string(_buf.slice(0, end).get_string_from_utf8())
			_buf = _buf.slice(end + 1)
			end = _buf.find(10)
			if not msg is Dictionary or msg.get("t") != "waiting": # an older server answers an error: it cannot say
				stop()
				return
			var f: Dictionary = _asked.pop_front()
			if msg.get("here") == true:
				waiting.append(f)
	if _asked.is_empty() or st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE or Time.get_ticks_msec() - _since > limit_ms:
		stop()


func stop() -> void:
	_tcp.disconnect_from_host()
	if _bridge != null:
		_bridge.stop()
		_bridge = null
	_asked = []
	_lines = ""
	_buf = PackedByteArray()
	done = true
