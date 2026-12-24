# SPDX-License-Identifier: GPL-3.0-or-later

## The performance overlay's numbers: emulation speed, frame cost, audio queue, relay round trip. main.gd feeds it
## the time of every run_frame (the emulator including the Lua client) and rolls a one-second window; text is what the
## overlay shows. Pure logic, no nodes: the UI checks (tests/ui/) drive it with made-up numbers.
extends RefCounted

const Portal := preload("res://portal.gd")
const Lang := preload("res://lang.gd")
const WINDOW_MS := 1000

var _frames := 0
var _sum_ms := 0.0
var _worst_ms := 0.0
var _dry := 0
var _since := -1 # msec when the window opened (-1 = no window yet)
# the last closed window
var speed := 0.0 # emulated frames per second as a percentage of the GBA's 59.73
var fps := 0.0
var avg_ms := 0.0
var worst_ms := 0.0
var dry := 0 # ticks in which the audio queue was empty while frames were due
var fill := 0.0 # audio queue as a percentage of the generator's capacity (last sample)
var display_fps := 0
var rtt := -1 # frames of the last round trip to the relay (-1: unknown)
var measured := false # a window has closed


func add_frame(ms: float) -> void:
	_frames += 1
	_sum_ms += ms
	_worst_ms = maxf(_worst_ms, ms)


func add_dry() -> void:
	_dry += 1


## Called every tick. Returns true when a window just closed (the caller then refreshes the text and asks for the RTT).
func roll(now_msec: int, fill_pct: float, display: int) -> bool:
	fill = fill_pct
	if _since < 0:
		_since = now_msec
		return false
	var elapsed := now_msec - _since
	if elapsed < WINDOW_MS:
		return false
	fps = _frames * 1000.0 / elapsed
	speed = fps / Portal.GBA_FPS * 100.0
	avg_ms = _sum_ms / _frames if _frames > 0 else 0.0
	worst_ms = _worst_ms
	dry = _dry
	display_fps = display
	measured = true
	_frames = 0
	_sum_ms = 0.0
	_worst_ms = 0.0
	_dry = 0
	_since = now_msec
	return true


func reset() -> void:
	_frames = 0
	_sum_ms = 0.0
	_worst_ms = 0.0
	_dry = 0
	_since = -1
	measured = false
	rtt = -1


func text() -> String:
	if not measured:
		return Lang.t("Performance: measuring...")
	var trip := "-" if rtt < 0 else Lang.t("%d frames (%d ms)") % [rtt, roundi(rtt * 1000.0 / Portal.GBA_FPS)]
	return Lang.t("Speed %d%% (%.1f of 59.7 fps), display %d fps\nFrame %.1f ms avg, %.1f ms worst (emulator + Lua)\nAudio buffer %d%%, ran dry %d, relay round trip %s") % [
		roundi(speed), fps, display_fps, avg_ms, worst_ms, roundi(fill), dry, trip]
