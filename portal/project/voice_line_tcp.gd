# SPDX-License-Identifier: GPL-3.0-or-later

## A direct connection to a relay's TCP line, for the voice checks: newline-delimited JSON in both directions, the
## same protocol the Lua client speaks (docs/protocol.md). The game itself keeps its line in the Lua client; this is only what a
## headless client of the checks uses, so VoiceChat can be driven without a game core.
extends Node

signal line_received(msg: Dictionary)
signal closed()

var _tcp := StreamPeerTCP.new()
var _buf := PackedByteArray()
var up := false
var _was := StreamPeerTCP.STATUS_NONE


func open(host: String, port: int) -> bool:
	return _tcp.connect_to_host(host, port) == OK


func send(msg: Dictionary) -> void:
	if up:
		_tcp.put_data((JSON.stringify(msg) + "\n").to_utf8_buffer())


func _process(_delta: float) -> void:
	_tcp.poll()
	var st := _tcp.get_status()
	if st == StreamPeerTCP.STATUS_CONNECTED:
		up = true
		var n := _tcp.get_available_bytes()
		if n > 0:
			var got := _tcp.get_data(n)
			if got[0] == OK:
				_buf.append_array(got[1])
		while true:
			var i := _buf.find(10)
			if i < 0:
				break
			var line := _buf.slice(0, i).get_string_from_utf8()
			_buf = _buf.slice(i + 1)
			var v: Variant = JSON.parse_string(line)
			if v is Dictionary:
				line_received.emit(v)
	elif _was == StreamPeerTCP.STATUS_CONNECTED:
		up = false
		closed.emit()
	_was = st
