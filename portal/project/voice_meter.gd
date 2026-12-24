# SPDX-License-Identifier: GPL-3.0-or-later

## The microphone test of the Voice section: opens the microphone on a bus of its own that is muted at the output (the player
## never hears themselves), and tells the level of each moment. While the voice chat is ON its own encoder level is used instead (`ext_db`), so
## the microphone is never opened twice. The settings screen owns one, started by the "Test microphone" button and freed with the page.
extends Node

signal level_changed(db: float)

const BUS := "VoiceTestMic"
const FLOOR_DB := -60.0
const SILENT_DB := -55.0 # a level above this counts as sound heard (the microphone test says "no sound" otherwise)

var ext_db: Callable = Callable() # -> float or null: the running chat's last frame level (dBFS), when there is one
var db := -180.0
var running := false
var fake_level_db := NAN # the checks: a level to show without a microphone

var _player: AudioStreamPlayer = null
var _capture: AudioEffectCapture = null


func start() -> bool:
	if running:
		return true
	if not is_nan(fake_level_db):
		running = true
		return true
	if ext_db.is_valid() and ext_db.call() != null:
		running = true
		return true
	_open_mic()
	running = true
	return true


func _open_mic() -> void:
	db = -180.0 # nothing heard on this bus yet: the bar does not keep the chat's last level
	var idx := AudioServer.get_bus_index(BUS)
	if idx < 0:
		AudioServer.add_bus()
		idx = AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, BUS)
		AudioServer.set_bus_send(idx, "Master")
		AudioServer.set_bus_mute(idx, true)
		_capture = AudioEffectCapture.new()
		_capture.buffer_length = 0.5
		AudioServer.add_bus_effect(idx, _capture)
	else:
		_capture = AudioServer.get_bus_effect(idx, 0) as AudioEffectCapture
	_player = AudioStreamPlayer.new()
	_player.stream = AudioStreamMicrophone.new()
	_player.bus = BUS
	add_child(_player)
	_player.play()


func stop() -> void:
	running = false
	db = -180.0
	_close_mic()


func _close_mic() -> void:
	if _player != null:
		_player.stop()
		_player.queue_free()
		_player = null
	var idx := AudioServer.get_bus_index(BUS)
	if idx >= 0:
		AudioServer.remove_bus(idx)
	_capture = null


## 0..1 for a bar
static func fraction(level_db: float) -> float:
	return clampf((level_db - FLOOR_DB) / -FLOOR_DB, 0.0, 1.0)


func _process(_delta: float) -> void:
	if not running:
		return
	if not is_nan(fake_level_db):
		db = fake_level_db
	elif ext_db.is_valid() and ext_db.call() != null:
		if _player != null: # the chat started during the test: it has the microphone now
			_close_mic()
		db = float(ext_db.call())
	else:
		if _player == null: # the test was reading the chat's level and the chat has stopped: the microphone is free now
			_open_mic()
		var n := _capture.get_frames_available()
		if n > 0:
			var buf := _capture.get_buffer(n)
			var peak := 0.0
			for f in buf:
				peak = maxf(peak, maxf(absf(f.x), absf(f.y)))
			db = linear_to_db(maxf(peak, 0.000001))
	level_changed.emit(db)


func _exit_tree() -> void:
	if running:
		stop()
