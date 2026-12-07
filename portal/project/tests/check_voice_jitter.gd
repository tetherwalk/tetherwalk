# SPDX-License-Identifier: GPL-3.0-or-later

# Unit checks of the voice jitter buffer (voice_jitter.gd): ordering, wrap, adaptive target, drop-oldest, FEC and PLC on a
# gap, late and duplicate packets, and the accounting invariant under a random storm. A stub decoder stands in for Opus.
#   godot --headless --path portal/project --script res://tests/check_voice_jitter.gd
# Prints "VJ <row>=PASS|FAIL" lines and exits 1 when any row fails (voice_jitter.test.mjs reads them).
extends SceneTree

const Jitter := preload("res://voice_jitter.gd")

var fails := 0
var now_ms := 0


# decode(pk) -> one frame whose x is the packet's id (its two bytes); recover(next) -> -id of the NEXT packet; concealment -> -1000
class Stub:
	extends RefCounted

	func decode(pk: PackedByteArray) -> PackedVector2Array:
		return PackedVector2Array([Vector2(-1000.0 if pk.is_empty() else float(pk[0] | (pk[1] << 8)), 0)])

	func recover(next_pk: PackedByteArray) -> PackedVector2Array:
		return PackedVector2Array([Vector2(-float(next_pk[0] | (next_pk[1] << 8)), 0)])


func _pk(id: int) -> PackedByteArray:
	return PackedByteArray([id & 0xff, (id >> 8) & 0xff])


func _clock() -> int:
	return now_ms


func _mk() -> RefCounted:
	var j := Jitter.new(Stub.new())
	j.clock = _clock
	now_ms = 0
	return j


func _row(name: String, ok: bool, detail := "") -> void:
	print("VJ %s=%s %s" % [name, "PASS" if ok else "FAIL", detail])
	if not ok:
		fails += 1


# The ids pulled until the buffer has nothing more to give
func _drain(j: RefCounted, max_n := 1000) -> Array:
	var out: Array = []
	for i in max_n:
		var f: Variant = j.pull()
		if f == null:
			break
		out.append(int(f[0].x))
	return out


func _init() -> void:
	# 1. arrival order does not matter: frames come out in sequence order
	var j := _mk()
	var got: Array = []
	for s in [3, 1, 2, 5, 4]:
		j.push(s, _pk(s))
		if j.queued() >= 3: # a steady consumer, so the backlog rule has nothing to cut
			got.append(int(j.pull()[0].x))
	got.append_array(_drain(j))
	_row("reordered_packets_play_in_seq_order", got == [1, 2, 3, 4, 5], str(got) + str(j.stats()))
	_row("reordering_is_counted", j.reordered >= 2, "reordered %d" % j.reordered)

	# 2. nothing plays before `target` packets are queued
	j = _mk()
	j.push(10, _pk(10))
	_row("waits_for_target_before_playing", j.pull() == null and not j.playing())
	j.push(11, _pk(11))
	_row("plays_once_target_is_reached", j.pull() != null and j.playing())

	# 3. the 16-bit wrap is no gap
	j = _mk()
	var ids: Array = []
	for s in [65533, 65534, 65535, 0, 1, 2]:
		j.push(s, _pk(s))
		if j.queued() >= 3:
			ids.append(int(j.pull()[0].x))
	ids.append_array(_drain(j))
	_row("seq_wrap_is_no_gap", ids == [65533, 65534, 65535, 0, 1, 2] and j.concealed == 0 and j.recovered == 0, str(ids))
	j = _mk()
	for s in [65534, 0, 65535, 1]: # out of order across the wrap
		j.push(s, _pk(s))
	_row("reorder_across_the_wrap", _drain(j) == [65534, 65535, 0, 1])

	# 4. a hole with the next packet queued is rebuilt from its FEC; with nothing behind it, concealed
	j = _mk()
	ids = []
	for s in [1, 2, 4, 5]:
		j.push(s, _pk(s))
		if s == 4:
			ids.append(int(j.pull()[0].x)) # starts playing at 1
	ids.append_array(_drain(j))
	_row("gap_with_next_packet_uses_fec", ids == [1, 2, -4, 4, 5] and j.recovered == 1 and j.concealed == 0, str(ids))
	j = _mk()
	ids = []
	for s in [1, 2, 5, 6]:
		j.push(s, _pk(s))
		if s == 2 or s == 5:
			ids.append(int(j.pull()[0].x))
	ids.append_array(_drain(j))
	_row("two_missing_frames_one_plc_one_fec", ids == [1, 2, -1000, -5, 5, 6] and j.concealed == 1 and j.recovered == 1, str(ids))

	# 5. the buffer running dry with nothing newer is not a hole: it stops (silence) and starts again at the target
	j = _mk()
	j.push(1, _pk(1))
	j.push(2, _pk(2))
	ids = _drain(j)
	_row("dry_buffer_stops_without_plc", ids == [1, 2] and j.concealed == 0 and not j.playing(), str(j.stats()))

	# 6. drop-oldest: a burst bigger than target + SLACK is cut from the oldest end
	j = _mk()
	j.push(0, _pk(0))
	j.push(1, _pk(1))
	j.pull() # started, playing seq 0
	for s in range(2, 30):
		j.push(s, _pk(s))
	_row("backlog_is_bounded", j.backlog() <= j.target + Jitter.SLACK, "backlog %d" % j.backlog())
	ids = _drain(j)
	_row("drop_oldest_keeps_the_newest", ids[-1] == 29 and j.dropped_old > 15 and ids == range(ids[0], 30), "dropped %d, first %d" % [j.dropped_old, ids[0]])

	# 7. late and duplicate packets
	j = _mk()
	for s in [1, 2, 3]:
		j.push(s, _pk(s))
	j.pull()
	j.pull()
	j.push(1, _pk(1)) # played long ago
	j.push(3, _pk(3)) # already queued
	_row("late_packet_is_dropped_and_counted", j.late == 1)
	_row("duplicate_is_dropped_and_counted", j.duplicates == 1)
	_row("late_and_duplicate_keep_accounting", j.unaccounted() == 0, str(j.stats()))

	# 8. adaptive target: the packet the buffer ran dry on arrives soon after -> the target grows; much later (a talk pause) -> it does not
	j = _mk()
	j.push(1, _pk(1))
	j.push(2, _pk(2))
	_drain(j) # dry, waiting for 3
	now_ms = 100
	j.push(3, _pk(3))
	_row("late_arrival_grows_target", j.target == Jitter.MIN_TARGET + 1 and j.rebuffers == 1, "target %d" % j.target)
	j = _mk()
	j.push(1, _pk(1))
	j.push(2, _pk(2))
	_drain(j)
	now_ms = 5000 # the sender had paused: the voice gate sends nothing
	j.push(3, _pk(3))
	_row("talk_pause_does_not_grow_target", j.target == Jitter.MIN_TARGET and j.rebuffers == 0, "target %d" % j.target)
	j = _mk()
	for round in 20:
		now_ms = round * 1000
		var a := round * 2 + 1
		j.push(a, _pk(a))
		j.push(a + 1, _pk(a + 1))
		_drain(j)
		now_ms += 50
		j.push(a + 2, _pk(a + 2)) # late every time
		j.pull()
		j.push(a + 3, _pk(a + 3))
		j.pull()
		_drain(j)
		now_ms += 50
		j.push(a + 4, _pk(a + 4))
	_row("target_is_capped", j.target <= Jitter.MAX_TARGET, "target %d" % j.target)

	# 8b. talk spurts: the sender skips SPURT_SKIP seqs when its gate reopens; that is a pause, whatever the clock says
	j = _mk()
	j.push(1, _pk(1))
	j.push(2, _pk(2))
	_drain(j)
	now_ms = 100 # soon after the dry: without the skip this would read as a late packet
	var first := 2 + Jitter.SPURT_SKIP + 1
	j.push(first, _pk(first))
	j.push(first + 1, _pk(first + 1))
	ids = []
	for _i in 4:
		var f8: Variant = j.pull()
		if f8 != null:
			ids.append(int(f8[0].x))
	_row("spurt_start_is_no_lateness", j.target == Jitter.MIN_TARGET and j.rebuffers == 0 and j.concealed == 0 and j.recovered == 0 and j.spurts == 1 and ids == [first, first + 1], "target %d ids %s %s" % [j.target, str(ids), str(j.stats())])
	j = _mk()
	for i in [1, 2, 3]:
		j.push(i, _pk(i))
	j.pull()
	j.push(19, _pk(19))
	j.push(20, _pk(20)) # the next spurt arrives while 2 and 3 are still queued
	ids = []
	var nulls := 0
	for _i in 7:
		var f9: Variant = j.pull()
		if f9 == null:
			nulls += 1
		else:
			ids.append(int(f9[0].x))
	_row("spurt_waits_for_the_old_frames", ids == [2, 3, 19, 20] and nulls >= 1 and j.concealed == 0 and j.unaccounted() == 0, "ids %s nulls %d %s" % [str(ids), nulls, str(j.stats())])
	j = _mk()
	j.push(1, _pk(1))
	j.push(2, _pk(2))
	j.pull()
	j.pull()
	_row("empty_pull_with_audio_downstream_keeps_playing", j.pull(60) == null and j.playing() and j.covered == 1 and j.dry == 0)
	now_ms = 30
	j.push(3, _pk(3)) # inside the 60 ms the output still held: on time
	_row("packet_before_the_output_ran_out_is_not_late", j.target == Jitter.MIN_TARGET and j.rebuffers == 0 and j.pull(0) != null)
	j = _mk()
	j.push(1, _pk(1))
	j.push(2, _pk(2))
	j.pull()
	j.pull()
	j.pull(40)
	now_ms = 100 # 60 ms after the 40 ms of audio ran out
	j.push(3, _pk(3))
	_row("packet_after_the_output_ran_out_is_late", j.target == Jitter.MIN_TARGET + 1 and j.rebuffers == 1, "target %d" % j.target)

	# 9. the target comes back down after RELAX_FRAMES frames with no late packet
	j = _mk()
	j.target = Jitter.MIN_TARGET + 2
	var id := 0
	for i in Jitter.RELAX_FRAMES + 40:
		j.push(id, _pk(id))
		id += 1
		if i >= 4:
			j.pull()
	_row("target_relaxes_after_a_quiet_spell", j.target == Jitter.MIN_TARGET + 1, "target %d" % j.target)

	# 10. a hostile jump ahead is not stored
	j = _mk()
	j.push(0, _pk(0))
	j.push(1, _pk(1))
	j.push(1 + Jitter.MAX_AHEAD + 50, _pk(9))
	_row("jump_ahead_is_ignored", j.queued() == 2)

	# 11. a storm: random loss, duplicates and reordering; every received packet stays accounted for, playback stays in order
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	j = _mk()
	var queue: Array = []
	for s in 3000:
		if rng.randf() < 0.08:
			continue
		queue.append([s + rng.randf_range(0.0, 3.5), s])
		if rng.randf() < 0.03:
			queue.append([s + rng.randf_range(0.0, 3.5), s])
	queue.sort_custom(func(x, y): return x[0] < y[0])
	var last := -1
	var forward := true
	var played := 0
	for k in queue.size():
		j.push(queue[k][1], _pk(queue[k][1]))
		if k >= 2:
			var f: Variant = j.pull()
			if f != null and f[0].x >= 0.0:
				var v := int(f[0].x)
				if v <= last and forward:
					print("VJ first backwards step: %d after %d at push %d" % [v, last, k])
				forward = forward and v > last
				last = v
				played += 1
	_row("storm_keeps_accounting", j.unaccounted() == 0, str(j.stats()))
	_row("storm_plays_forward_only", forward and played > 1500, "played %d, last %d" % [played, last])
	print("VJ DONE fails=%d" % fails)
	quit(1 if fails > 0 else 0)
