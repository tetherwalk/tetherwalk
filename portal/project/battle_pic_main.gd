# SPDX-License-Identifier: GPL-3.0-or-later

# The battle picture's client, run by server/battle-picture.test.mjs against a relay (either one):
#   godot --headless --path portal/project --script res://battle_pic_main.gd -- pub  <port> <room> <seat> <frames> <interval_ms>
#   godot --headless --path portal/project --script res://battle_pic_main.gd -- view <port> <room> <seat> <max_ms>
# pub plays a recorded battle (synthetic, deterministic: a bar emptying under a moving sprite) through the BattleView publisher, the way the
# fighter's portal does, and prints "PUB sent=N bytes_max=N enc_us_max=N". view is the reserve: the real viewer client and the picture's card
# logic; it prints "VIEW frames=N distinct=N ... card_at_start=B card_after_stop=B" lines the test reads.
extends SceneTree

const Codec := preload("res://battle_codec.gd")
const View := preload("res://battle_view.gd")
const Pic := preload("res://battle_pic.gd")


# The recorded battle: frame i of 240x160. Deterministic, so the viewer can recognise frame numbers.
static func battle_frame(i: int) -> Image:
	var img := Image.create(240, 160, false, Image.FORMAT_RGBA8)
	img.fill(Color8(40, 96, 56))
	img.fill_rect(Rect2i(0, 112, 240, 48), Color8(24, 24, 24)) # the text box
	img.fill_rect(Rect2i(20, 90, 60, 8), Color8(200, 200, 200)) # foe HP bar frame
	img.fill_rect(Rect2i(21, 91, maxi(58 - i, 1), 6), Color8(60, 200, 60))
	img.fill_rect(Rect2i((i * 3) % 200, 30 + (i % 7) * 4, 24, 24), Color8(200, 60 + (i * 5) % 150, 40))
	for k in 900: # a little texture so it is not trivially compressible
		img.set_pixel((i * 7 + k * 37) % 240, 100 + (k * 5) % 60, Color8((k * 31 + i) % 256, (k * 17) % 256, (i * 3) % 256))
	return img


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() < 5:
		printerr("usage: pub|view port room seat ...")
		quit(2)
		return
	var v := View.new()
	var port := int(a[1])
	var seat := int(a[3])
	if a[0] == "pub":
		await _pub(v, port, a[2], seat, int(a[4]), int(a[5]))
	else:
		await _view(v, port, a[2], seat, int(a[4]))
	quit(0)


func _wait_live(v: View) -> bool:
	var t0 := Time.get_ticks_msec()
	while not v.live and v.error_code == "" and Time.get_ticks_msec() - t0 < 8000:
		v.poll()
		await process_frame
	return v.live


func _pub(v: View, port: int, room: String, seat: int, frames: int, interval: int) -> void:
	v.start("127.0.0.1", port, room, seat, true)
	if not await _wait_live(v):
		print("PUB fail error=%s" % v.error_code)
		return
	var bytes_max := 0
	var enc_max := 0
	var sent := 0
	var next := Time.get_ticks_msec()
	for i in frames:
		var t0 := Time.get_ticks_usec()
		var msg := Codec.encode(battle_frame(i))
		enc_max = maxi(enc_max, Time.get_ticks_usec() - t0)
		bytes_max = maxi(bytes_max, JSON.stringify(msg).length())
		v.publish(msg)
		sent += 1
		next += interval
		while Time.get_ticks_msec() < next:
			v.poll()
			await process_frame
	var t1 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t1 < 300: # let the last frame out
		v.poll()
		await process_frame
	print("PUB sent=%d written=%d bytes_max=%d enc_us_max=%d" % [sent, v.frames_out, bytes_max, enc_max])
	v.stop()


func _view(v: View, port: int, room: String, seat: int, run_ms: int) -> void:
	var pic := Pic.new()
	pic.size = Vector2(480, 320)
	root.add_child(pic)
	pic.set_battle({"fighter": {"name": "TREECKO", "hp": 18, "max": 30}, "foe": {"name": "ZIGZAGOON", "hp": 7, "max": 12}})
	var seen := {}
	var got := [0]
	v.on_frame = func(m: Dictionary) -> void:
		var img := Codec.decode(m)
		if img != null:
			got[0] += 1
			pic.set_frame(img)
			seen[Codec.encode(img).d.hash()] = true
	pic.tick(Time.get_ticks_msec())
	print("VIEW card_at_start=%s" % pic.shows_card)
	v.start("127.0.0.1", port, room, seat, false)
	if not await _wait_live(v):
		print("VIEW fail error=%s" % v.error_code)
		return
	print("VIEW live") # the test starts the publisher on this line
	var t0 := Time.get_ticks_msec()
	var last_frames := 0
	var last_change := t0
	var card_after_stop := false
	var card_lines: Array = []
	while not card_after_stop and Time.get_ticks_msec() - t0 < run_ms: # until the frames stopped and the card came back; run_ms is only the limit
		v.poll()
		var now := Time.get_ticks_msec()
		pic.tick(now)
		if v.frames_in != last_frames:
			last_frames = v.frames_in
			last_change = now
		if now - last_change > Pic.STALE_MS + 200 and last_frames > 0 and pic.shows_card:
			card_after_stop = true
			card_lines = pic.card_lines()
		await process_frame
	print("VIEW frames=%d decoded=%d distinct=%d card_after_stop=%s card_lines=%s" % [v.frames_in, got[0], seen.size(), card_after_stop, JSON.stringify(card_lines)])
	v.stop()
