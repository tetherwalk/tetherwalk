# SPDX-License-Identifier: GPL-3.0-or-later

## The voice chat's receive-side jitter buffer, one per remote seat. Pure logic over a decoder
## object, no nodes and no sockets: the checks drive it with packets and read it back.
## 
## What it does:
##   - Packets arrive in any order (the UDP path may reorder or duplicate): they are stored under their EXTENDED sequence number (the
##     16-bit seq of the wire unwrapped into an ever-growing counter), so a wrap at 65536 is no gap, and played back in order.
##   - It waits until `target` packets are queued before the first frame comes out (and again after it ran dry): that wait is the
##     jitter it can absorb. `target` starts at MIN_TARGET frames and is ADAPTIVE: a packet that arrives after its turn (it was only
##     late, the sender had not stopped) raises it by one up to MAX_TARGET; RELAX_FRAMES played frames with no late packet lower it by one.
##   - DROP-OLDEST: a backlog longer than `target` + SLACK frames (a stall, a burst after a pause) is latency for ever, so the oldest
##     packets are dropped until it fits again.
##   - A gap: the missing frame is rebuilt from the NEXT packet's forward error correction when that one is queued (`recover`), else
##     concealed (`decode` of an empty packet: packet loss concealment). A packet that arrives after its frame was already played out
##     is dropped and counted as late.
## 
## The decoder is anything with decode(packet) -> frames and recover(next_packet) -> frames (VoiceDecoder; a stub in the checks).
extends RefCounted

const MIN_TARGET := 2 # frames queued before playing starts (40 ms of 20 ms frames)
const MAX_TARGET := 5
const SLACK := 2 # a backlog beyond target + SLACK frames is cut from the oldest
const RELAX_FRAMES := 500 # played frames without a late packet (10 s) before the target comes down by one
const LATE_WINDOW_MS := 250 # a packet this soon after the buffer ran dry was late; later, the sender had paused (the voice gate)
const SPURT_GAP := 8 # a packet this many frames past the newest starts a new talk spurt: the sender skips SPURT_SKIP seqs when its voice gate reopens
const SPURT_SKIP := 16 # what the sender skips (voice_chat.gd); more than any loss burst worth concealing, less than MAX_AHEAD
const FRAME_MS := 20
const MAX_AHEAD := 200 # a packet this many frames ahead of the newest is not stored (a sender restart or a hostile jump)

var decoder: Object
var min_target := MIN_TARGET
var max_target := MAX_TARGET
var target := MIN_TARGET

var _pkts := {} # extended seq -> PackedByteArray
var _next := -1 # the extended seq to play next
var _newest := -1 # the highest extended seq stored
var _last_raw := -1
var _last_ext := 0
var _started := false
var _waiting_for := -1 # the extended seq that was missing when the buffer ran dry
var _dry_at := 0 # the clock when it did
var clock: Callable = Time.get_ticks_msec # milliseconds; the checks drive their own
var _spurt := -1 # the first seq of a new talk spurt that arrived while the old one still had frames queued
var _spurt_newest := -1
var _clean := 0 # frames played since the last late packet

# counters
var received := 0 # packets stored
var duplicates := 0 # the same packet twice
var late := 0 # arrived after its frame had been played (or skipped)
var played := 0 # frames decoded from a real packet
var recovered := 0 # frames rebuilt from the next packet's FEC
var concealed := 0 # frames of PLC
var dropped_old := 0 # packets dropped by the backlog rule
var rebuffers := 0 # times the buffer ran dry while the sender was still sending (its next packet came late)
var reordered := 0 # packets that arrived out of order but in time
var dry := 0 # times the buffer ran dry (a pause or a late packet)
var depth_sum := 0 # backlog (frames) seen at every pull, for the mean depth
var target_sum := 0 # the target at every pull, for the mean target
var pulls := 0
var spurts := 0 # talk spurts started (a pause the sender marked with a seq skip; none of them is lateness)
var covered := 0 # empty pulls while the output still held audio (not a late packet: the frame was not needed yet)


func _init(dec: Object = null) -> void:
	decoder = dec


# The 16-bit wire seq as a growing counter: the nearest value to the newest one (a half-range window either way)
func _unwrap(raw: int) -> int:
	if _last_raw < 0:
		_last_raw = raw
		_last_ext = raw
		return raw
	var delta := ((raw - _last_raw + 32768) & 0xffff) - 32768
	var ext := _last_ext + delta
	if delta > 0:
		_last_raw = raw
		_last_ext = ext
	return ext


func push(raw_seq: int, payload: PackedByteArray) -> void:
	var ext := _unwrap(raw_seq)
	if _next >= 0 and ext < _next:
		late += 1
		return
	if _pkts.has(ext):
		duplicates += 1
		return
	if _newest >= 0 and ext > _newest + MAX_AHEAD:
		return
	if _spurt >= 0 and ext >= _spurt:
		_spurt_newest = maxi(_spurt_newest, ext)
	elif _newest >= 0 and ext - _newest >= SPURT_GAP:
		_new_spurt(ext)
	if _newest >= 0 and ext < _newest:
		reordered += 1
	if ext == _waiting_for:
		# the packet the buffer ran dry on. Soon after: the network was late, wait longer next time. Much later: the sender had
		# paused (the voice gate sends no packets and its seq does not move), which says nothing about the network
		var lateness := int(clock.call()) - _dry_at
		if lateness > 0 and lateness <= LATE_WINDOW_MS:
			target = mini(target + 1, max_target)
			rebuffers += 1
			_clean = 0
		_waiting_for = -1
	_pkts[ext] = payload
	received += 1
	if _spurt < 0 or ext < _spurt:
		_newest = maxi(_newest, ext)
	_trim()


# The sender's voice gate reopened (its seq jumped): a pause, not network lateness. Nothing between is missing, so nothing is concealed
# and the target does not move. Frames still queued from the old spurt play out first; else the buffer restarts at once.
func _new_spurt(ext: int) -> void:
	spurts += 1
	_waiting_for = -1
	if _started and backlog() > 0:
		_spurt = ext
		_spurt_newest = ext
	else:
		_restart(ext, ext)


func _restart(first: int, newest: int) -> void:
	for k: int in _pkts.keys():
		if k < first:
			_pkts.erase(k)
			dropped_old += 1
	_started = false
	_next = first # an old packet that turns up now is late
	_spurt = -1
	_spurt_newest = -1
	_newest = newest
	_waiting_for = -1


## The number of packets queued
func queued() -> int:
	return _pkts.size()


## Frames of backlog: from the next one to play to the newest stored
func backlog() -> int:
	return 0 if _next < 0 or _newest < _next else _newest - _next + 1


func playing() -> bool:
	return _started


func _trim() -> void:
	if not _started:
		return
	while backlog() > target + SLACK:
		if _pkts.erase(_next):
			dropped_old += 1
		_next += 1


## The next frame to play: decoded frames, or null when there is nothing to play (not started yet, or the buffer is dry: silence).
## `ring_ms`: audio the caller still holds downstream (the output ring); a frame that is not needed for that long is not yet late.
func pull(ring_ms := 0) -> Variant:
	if not _started:
		if _pkts.size() < target:
			return null
		_started = true
		_next = _lowest()
	_trim()
	var frames: Variant = null
	pulls += 1
	depth_sum += backlog()
	target_sum += target
	if _pkts.has(_next):
		frames = decoder.decode(_pkts[_next])
		_pkts.erase(_next)
		played += 1
	elif _newest > _next:
		# a hole with something newer behind it: rebuilt from the next packet's FEC, else concealed
		if _pkts.has(_next + 1):
			frames = decoder.recover(_pkts[_next + 1])
			recovered += 1
		else:
			frames = decoder.decode(PackedByteArray())
			concealed += 1
	elif _spurt >= 0:
		# the old spurt is played out and the next one is queued: restart on it (prebuffer `target` first)
		_restart(_spurt, _spurt_newest)
		return null
	elif ring_ms >= FRAME_MS:
		# nothing queued, but the output still holds audio: the next packet is not late unless it misses that audio too
		covered += 1
		if _waiting_for != _next:
			_waiting_for = _next
			_dry_at = int(clock.call()) + ring_ms
		return null
	else:
		# dry: nothing is queued and nothing is left to play. Wait for more (a talk pause is normal); if the missing packet turns up
		# late, `target` grows
		_started = false
		dry += 1
		if _waiting_for != _next:
			_waiting_for = _next
			_dry_at = int(clock.call())
		return null
	_next += 1
	_clean += 1
	if _clean >= RELAX_FRAMES and target > min_target:
		target -= 1
		_clean = 0
	return frames


func _lowest() -> int:
	var lo := -1
	for k: int in _pkts:
		if lo < 0 or k < lo:
			lo = k
	return lo


## Every stored packet is played, dropped or still queued; FEC reads the next packet without removing it. Returns the difference
## (0 = every packet that arrived is accounted for).
func unaccounted() -> int:
	return received - played - dropped_old - _pkts.size()


func stats() -> Dictionary:
	return {
		"received": received, "duplicates": duplicates, "late": late, "played": played, "recovered": recovered,
		"concealed": concealed, "dropped_old": dropped_old, "rebuffers": rebuffers, "reordered": reordered,
		"target": target, "queued": _pkts.size(), "dry": dry, "spurts": spurts, "covered": covered,
		"depth_avg": float(depth_sum) / maxi(pulls, 1), "target_avg": float(target_sum) / maxi(pulls, 1),
	}
