# SPDX-License-Identifier: GPL-3.0-or-later

## The portal's side of the battle picture, owned by main.gd. It watches the game's status (`st.battle`, fed by the Lua client; see
## docs/protocol.md "bb") and, in a trio, takes a role:
##   - fighting (st.battle.on and st.battle.fight): publishes the game view through the viewer connection (pub), at most 15 a second, changed
##     frames only plus a keepalive about once a second.
##   - not fighting but a battle is on (st.battle.on and st.battle.watch = the fighter's seat): watches that seat and shows the picture.
##   - otherwise nothing: no connection, no cost. A pair room never has one.
extends Node

const Codec := preload("res://battle_codec.gd")
const View := preload("res://battle_view.gd")
const Pic := preload("res://battle_pic.gd")
const FRAME_MS := 66
const KEEPALIVE_MS := 1000

var pic := Pic.new()
var view := View.new()
var role := "" # "", "fight" or "watch"
var sent := 0 # frames encoded and handed to the connection
var _last_raw := PackedByteArray()
var _last_pub_ms := -100000


func _init() -> void:
	pic.hide()
	view.on_frame = _on_frame


## status: the portal's status dictionary; host and port: the relay in use (the one the game connects to).
func on_status(st: Dictionary, host: String, port: int) -> void:
	var b = st.get("battle", {})
	var room := str(st.get("room", ""))
	var want := ""
	var seat := 0
	if b is Dictionary and b.get("on", false) and room != "" and host != "":
		if b.get("fight", false):
			want = "fight"
			seat = int(b.get("seat", 0))
		elif b.get("watch", null) != null:
			want = "watch"
			seat = int(b.get("watch"))
	if want == "":
		_stop()
		return
	if role != want or not view.same_as(host, port, room, seat, want == "fight"):
		view.start(host, port, room, seat, want == "fight", str(b.get("vk", "")))
		_last_raw = PackedByteArray()
	role = want
	if want == "watch":
		pic.set_battle(b)
		pic.show()
	else:
		pic.hide()


## Called every frame with the emulator's image while a game runs.
func publish(img: Image) -> void:
	if role != "fight" or img == null:
		return
	var now := Time.get_ticks_msec()
	if now - _last_pub_ms < FRAME_MS:
		return
	var raw := img.get_data()
	if raw == _last_raw and now - _last_pub_ms < KEEPALIVE_MS:
		return
	_last_raw = raw
	_last_pub_ms = now
	var msg := Codec.encode(img)
	if not msg.is_empty():
		sent += 1
		view.publish(msg)


func _process(_d: float) -> void:
	if role == "":
		return
	view.poll()
	if role == "watch":
		pic.tick(Time.get_ticks_msec())


func _on_frame(msg: Dictionary) -> void:
	var img := Codec.decode(msg)
	if img != null:
		pic.set_frame(img)


func _stop() -> void:
	if role != "":
		view.stop()
	role = ""
	pic.hide()
	pic.last_frame_ms = -1


func _exit_tree() -> void:
	if role != "":
		view.stop()
