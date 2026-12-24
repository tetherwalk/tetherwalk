# SPDX-License-Identifier: GPL-3.0-or-later
extends RefCounted
## Whether the connection to the relay is slow, from the client's round trip (coop.perf: game frames, so only sampled at normal
## speed). Hysteresis on both the value and the count, so the notice never flashes.

const FRAME_MS := 1000.0 / 59.7275
const EVERY_MS := 5000
const SLOW_MS := 500.0 # the bench's worst case that still plays well (COOP_NET=150/60) stays under this
const GOOD_MS := 350.0
const SAMPLES := 3 # that many in a row to change, so about 15 s

var slow := false
var told := false # the one notice of this game was shown
var _count := 0
var _next := 0


## True when it is time to ask the client again.
func due(now_ms: int) -> bool:
	if now_ms < _next:
		return false
	_next = now_ms + EVERY_MS
	return true


## One answer (frames; -1 = none yet). True when `slow` changed.
func add(frames: int) -> bool:
	if frames < 0:
		return false
	var ms := frames * FRAME_MS
	var against := ms < GOOD_MS if slow else ms > SLOW_MS
	_count = _count + 1 if against else 0
	if _count < SAMPLES:
		return false
	slow = not slow
	_count = 0
	return true


## Out of a room: nothing is slow. True when `slow` changed.
func clear() -> bool:
	var was := slow
	slow = false
	_count = 0
	return was
