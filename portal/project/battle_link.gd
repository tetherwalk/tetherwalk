# SPDX-License-Identifier: GPL-3.0-or-later

## The portal's side of the pictures that travel over the viewer connection, owned by main.gd. It watches the game's status (fed by the Lua
## client; see docs/protocol.md) and takes a role:
##   - a trio, fighting (st.battle.on and st.battle.fight): publishes the game view (pub), at most 15 a second, changed frames only plus a
##     keepalive about once a second. Only while somebody watches, as far as the relay says (battle_view.gd).
##   - a trio, not fighting but a battle is on (st.battle.on and st.battle.watch = the fighter's seat): watches that seat and shows the picture.
##   - a pair, the partner's screen (st.screen; the setting own_screen, off): the fighter's app publishes while the script says so, one picture on
##     its way at most (battle_view.gd), the viewer's app receives it for the watch panel. 240x160 only, 15 a second (10 when the server is away
##     from home). A picture leaves only while `may_send` says so (the sign that tells the player has been up long enough: share_sign.gd);
##     nobody to ask = none leaves.
##   - otherwise nothing: no connection, no cost.
extends Node

const Codec := preload("res://battle_codec.gd")
const View := preload("res://battle_view.gd")
const Pic := preload("res://battle_pic.gd")
const Portal := preload("res://portal.gd")
const FRAME_MS := 66
const FAR_FRAME_MS := 100
const KEEPALIVE_MS := 1000
const STALE_MS := 3000
const SCREEN_W := 240
const SCREEN_H := 160
const SCREEN_MAX_D := 48 * 1024

var pic := Pic.new()
var view := View.new()
var role := "" # "", "fight" (publishing), "watch" (a trio's reserve) or "screen" (the watch panel's picture)
var screen := false # the role comes from `st.screen` (a pair), not from a trio battle
var at_home := false # the server is on this device's own network
var sent := 0 # frames encoded and handed to the connection
var may_send := Callable() # () -> bool: whether the player has been told, and still is, that this screen is seen
var told_old := false # the player was told that the server is too old for this
var last_sent_ms := 0 # when the last picture of this player's own screen left; 0 = none yet
var picture: ImageTexture = null # the partner's screen while its frames come
var on_picture := Callable() # (ImageTexture or null) when the picture appears or goes
var _held := false # Stop was pressed: nothing is published until the status stops asking
var _next := {} # the newest screen frame not yet shown
var _shown_ms := -100000
var _server := ""
var _last_raw := PackedByteArray()
var _last_pub_ms := -100000


func _init() -> void:
	pic.hide()
	view.on_frame = _on_frame


## Whether a server (Portal.parse_server's answer, before any local bridge) is on this device's own network. `ifaces` =
## IP.get_local_interfaces().
static func home_server(srv: Dictionary, ifaces: Array) -> bool:
	if srv.has("error") or srv.get("tls", false):
		return false
	var h := str(srv.get("host", "")).to_lower()
	if h == "localhost" or h == "::1" or h.begins_with("127.") or h.begins_with("fe80:") or h.ends_with(".local"):
		return true
	return Portal.is_private_ipv4(h) and not Portal.far_address(h, ifaces)


func set_server(srv: Dictionary) -> void:
	var key := str(srv)
	if key != _server:
		_server = key
		at_home = home_server(srv, IP.get_local_interfaces())


## status: the portal's status dictionary; host and port: the relay in use (the one the game connects to).
func on_status(st: Dictionary, host: String, port: int) -> void:
	var b = st.get("battle", {})
	var room := str(st.get("room", ""))
	var want := ""
	var seat := 0
	var key := ""
	var pair := false
	var to := ""
	if b is Dictionary and b.get("on", false) and room != "" and host != "":
		key = str(b.get("vk", ""))
		if b.get("fight", false):
			want = "fight"
			seat = int(b.get("seat", 0))
		elif b.get("watch", null) != null:
			want = "watch"
			seat = int(b.get("watch"))
	var s = st.get("screen")
	var asked: String = str(s.get("role", "")) if s is Dictionary else ""
	if asked != "pub":
		_held = false
	if want == "" and asked != "" and room != "" and host != "":
		var n = s.get("seat")
		if (n is int or n is float) and (n == 0 or n == 1) and s.get("vk", "") is String:
			if asked == "view" or (asked == "pub" and not _held):
				want = "screen" if asked == "view" else "fight"
				seat = int(n)
				key = s.get("vk", "")
				to = str(s.get("to", ""))
				pair = true
	if want == "":
		_stop()
		return
	if role != want or screen != pair or not view.same_as(host, port, room, seat, want == "fight", key, pair, to):
		view.start(host, port, room, seat, want == "fight", key, pair, to)
		_last_raw = PackedByteArray()
		_drop_picture()
	role = want
	screen = pair
	if want == "watch":
		pic.set_battle(b)
		pic.show()
	else:
		pic.hide()


## The fighter's Stop: nothing more leaves, at once (the script is told apart, and its status then drops `screen`).
func stop_screen() -> void:
	_held = true
	if screen and role == "fight":
		_stop()


## The relay said no to this player's screen: none of it leaves
func refused() -> bool:
	return screen and role == "fight" and view.error_code != ""


func _told() -> bool:
	return may_send.is_valid() and may_send.call()


## Called every frame with the emulator's image while a game runs.
func publish(img: Image) -> void:
	if role != "fight" or img == null:
		return
	if screen and (not view.ready() or img.get_width() != SCREEN_W or img.get_height() != SCREEN_H):
		return
	if screen and not _told():
		return
	if view.unwatched():
		return
	if view.risen:
		view.risen = false
		_last_raw = PackedByteArray()
	var now := Time.get_ticks_msec()
	if now - _last_pub_ms < (FAR_FRAME_MS if screen and not at_home else FRAME_MS):
		return
	var raw := img.get_data()
	if raw == _last_raw and now - _last_pub_ms < KEEPALIVE_MS:
		return
	_last_raw = raw
	_last_pub_ms = now
	var msg := Codec.encode(img)
	if not msg.is_empty():
		sent += 1
		if screen:
			last_sent_ms = now
		view.publish(msg)


func _process(_d: float) -> void:
	if role == "":
		return
	if screen and role == "fight" and not _told():
		view.forget() # the one that was waiting for a slow line does not leave either
	view.poll()
	if role == "watch":
		pic.tick(Time.get_ticks_msec())
	elif role == "screen":
		show_next(Time.get_ticks_msec())


## A frame of the partner's screen, checked before anything is decoded: exactly the game's size, the known codec, 48 KB at most.
static func screen_frame_ok(msg: Dictionary) -> bool:
	var w = msg.get("w")
	var h = msg.get("h")
	var z = msg.get("z")
	var d = msg.get("d")
	if not (w is int or w is float) or not (h is int or h is float):
		return false
	return w == SCREEN_W and h == SCREEN_H and z is String and z == Codec.Z and d is String and (d as String).length() <= SCREEN_MAX_D


## The newest frame becomes the picture, no oftener than the rate allows; 3 s without one and it goes.
func show_next(now: int) -> void:
	if not _next.is_empty() and now - _shown_ms >= (FRAME_MS if at_home else FAR_FRAME_MS):
		var img := Codec.decode(_next)
		_next = {}
		_shown_ms = now
		if img == null:
			return
		if picture == null:
			picture = ImageTexture.create_from_image(img)
			_tell()
		else:
			picture.update(img)
	elif picture != null and now - _shown_ms > STALE_MS:
		_drop_picture()


func _on_frame(msg: Dictionary) -> void:
	if role == "screen":
		if screen_frame_ok(msg):
			_next = msg
		return
	var img := Codec.decode(msg)
	if img != null:
		pic.set_frame(img)


func _drop_picture() -> void:
	_next = {}
	if picture != null:
		picture = null
		_tell()


func _tell() -> void:
	if on_picture.is_valid():
		on_picture.call(picture)


func _stop() -> void:
	if role != "":
		view.stop()
	role = ""
	screen = false
	_drop_picture()
	pic.hide()
	pic.last_frame_ms = -1


func _exit_tree() -> void:
	if role != "":
		view.stop()
