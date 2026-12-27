# SPDX-License-Identifier: GPL-3.0-or-later

# headless check, run by portal/check.mjs: the battle picture (the reserve's view), its status-card fallback, the frame codec and the link's
# roles. No ROM, no relay (the relay round trip is server/battle-picture.test.mjs). Prints "BATTLEPIC name=ok|FAIL detail" and "BATTLEPIC done failed=N".
extends SceneTree

const MainSource := preload("res://tests/main_source.gd")
const Codec := preload("res://battle_codec.gd")
const Pic := preload("res://battle_pic.gd")
const Link := preload("res://battle_link.gd")
const TrioRoom := preload("res://trio_room.gd")
const Recorded := preload("res://battle_pic_main.gd")
const FRAME_MS := Link.FRAME_MS
const KEEPALIVE_MS := Link.KEEPALIVE_MS

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("BATTLEPIC %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


# Waits real wall-clock milliseconds. create_timer() counts the main loop's own delta, which a loaded machine runs in bursts: a 0.2 s timer
# measured 14-60 ms of real time on a busy build host at load 30+, while the link's rate cap (battle_link.gd) reads Time.get_ticks_msec().
func real_wait(ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		await process_frame


func _initialize() -> void:
	# the frame codec: a picture comes back (to RGB565 precision), under the cap, and a foreign message is refused
	var img := Recorded.battle_frame(7)
	var msg := Codec.encode(img)
	ok("codec_message", msg.get("z") == "p5d" and msg.get("w") == 240 and msg.get("h") == 160 and (msg.get("d") as String).length() < Codec.MAX_D, str(msg.keys()))
	var back := Codec.decode(msg)
	var worst := 0
	if back != null:
		var a := img.get_data()
		var b := back.get_data()
		for i in a.size():
			worst = maxi(worst, absi(a[i] - b[i]))
	ok("codec_round_trip", back != null and back.get_width() == 240 and worst <= 9, "worst channel error %d" % worst)
	ok("codec_refuses_foreign", Codec.decode({"w": 240, "h": 160, "z": "x", "d": "AAAA"}) == null and Codec.decode({"w": 99999, "h": 1, "z": "p5d", "d": "AAAA"}) == null and Codec.decode({"w": "a", "h": 1, "z": "p5d", "d": 5}) == null)
	# the view: the card until a frame arrives, then the picture; the card again once the frames stop
	var pic := Pic.new()
	pic.size = Vector2(480, 320)
	root.add_child(pic)
	await process_frame # a Control lays its children out on the next frame
	pic.set_battle({"fighter": {"name": "TREECKO", "hp": 18, "max": 30}, "foe": {"name": "ZIGZAGOON", "hp": 7, "max": 12}})
	pic.tick(Time.get_ticks_msec())
	ok("view_card_before_frames", pic.shows_card and pic.card.visible and not pic.picture.visible)
	var lines := " | ".join(pic.card_lines())
	ok("card_fighter_hp_foe", "TREECKO" in lines and "HP 18 / 30" in lines and "ZIGZAGOON" in lines and "HP 7 / 12" in lines, lines)
	pic.set_frame(back)
	ok("view_shows_picture", not pic.shows_card and pic.picture.visible and not pic.card.visible and pic.picture.texture != null)
	ok("view_fills_area", pic.picture.size == Vector2(480, 320) and pic.card.size == Vector2(480, 320), str(pic.picture.size))
	pic.tick(pic.last_frame_ms + Pic.STALE_MS - 1)
	ok("view_keeps_picture_just_before_stale", not pic.shows_card)
	pic.tick(pic.last_frame_ms + Pic.STALE_MS + 1)
	ok("view_card_when_frames_stop", pic.shows_card and pic.card.visible and not pic.picture.visible)
	pic.set_battle({"fighter": {"name": "", "hp": 0, "max": 0}, "foe": 5})
	ok("card_survives_missing_data", "HP unknown" in " | ".join(pic.card_lines()))
	pic.set_battle({"on": true, "fight": false, "seat": 2, "watch": 0}) # what a reserve's status holds: who fights, no names
	ok("card_of_a_reserve_waits_for_the_picture", pic.card_lines() == ["A battle is on", "Waiting for the picture..."], str(pic.card_lines()))
	# the slot fills with the command card: under the picture, taking room from it
	ok("command_slot_empty_by_default", pic.command_slot.size.y == 0.0 and pic.command_slot.get_parent() == pic)
	pic.set_command_height(100.0)
	ok("command_slot_takes_room", pic.command_slot.size.y == 100.0 and pic.picture.size.y == 220.0 and pic.command_slot.position.y == 220.0, "%s %s" % [pic.command_slot.size, pic.picture.size])
	pic.set_command_height(9999.0)
	ok("command_slot_capped", pic.command_slot.size.y <= 160.0 and pic.picture.size.y >= 160.0)
	pic.set_command_height(0.0)
	var room := TrioRoom.new()
	for seat in TrioRoom.SEATS: # the watched player's name, in the three positions, in a strip above the picture
		pic.set_who(room.name_of(seat))
		ok("watched_name_is_read_%d" % seat, pic.who.visible and pic.who.text == "Watching Player %d's battle" % (seat + 1), pic.who.text)
		ok("name_does_not_cover_the_game_%d" % seat, pic.who.size.y > 0.0 and pic.picture.position.y >= pic.who.size.y and pic.picture.position.y + pic.picture.size.y == 320.0, "%s %s" % [pic.who.size, pic.picture.position])
	room.seats[1].name = "Ana"
	pic.set_who(room.name_of(1))
	ok("a_given_name_is_the_one_read", pic.who.text == "Watching Ana's battle", pic.who.text)
	pic.set_who("")
	ok("no_name_no_strip", not pic.who.visible and pic.picture.position.y == 0.0 and pic.picture.size.y == 320.0)
	# the link: who connects and who stays quiet
	var link := Link.new()
	root.add_child(link)
	link.on_status({"room": "ABCD"}, "127.0.0.1", 1)
	ok("link_no_battle_no_role", link.role == "" and not link.pic.visible)
	link.on_status({"room": "ABCD", "battle": {"on": true, "watch": 0, "fighter": {"name": "A", "hp": 1, "max": 2}}}, "127.0.0.1", 1)
	ok("link_reserve_watches", link.role == "watch" and link.pic.visible and link.view.seat == 0 and not link.view.pub)
	link.on_status({"room": "ABCD", "battle": {"on": true, "fight": true, "seat": 1}}, "127.0.0.1", 1)
	ok("link_fighter_publishes", link.role == "fight" and link.view.pub and link.view.seat == 1 and not link.pic.visible)
	# The cap and the keepalive are wall-clock windows (Time.get_ticks_msec), so a pause of this process longer than the window between two
	# calls (a busy build host at load 30+) is not a failure of the link: such an attempt is retried, only a call really inside the window is judged.
	var capped := false
	var cap_detail := ""
	for attempt in 20:
		await real_wait(FRAME_MS + 40) # past the cap, so the first frame of the attempt is accepted
		var a := link.sent
		link.publish(Recorded.battle_frame(10 + 2 * attempt))
		var stamp: int = link._last_pub_ms
		link.publish(Recorded.battle_frame(11 + 2 * attempt)) # inside the cap: not encoded
		var inside := Time.get_ticks_msec() - stamp < FRAME_MS
		if link.sent == a + 1 or inside:
			capped = link.sent == a + 1
			cap_detail = "sent %d" % (link.sent - a)
			break
	ok("link_caps_the_rate", capped, cap_detail)
	var n1 := link.sent
	await real_wait(200)
	link.publish(Recorded.battle_frame(3))
	ok("link_sends_changed_frames", link.sent == n1 + 1, "sent %d of %d" % [link.sent - n1, 1])
	await real_wait(200)
	var n2 := link.sent
	var idle: int = Time.get_ticks_msec() - link._last_pub_ms # an unchanged frame is still sent as the keepalive after a second
	link.publish(Recorded.battle_frame(3))
	ok("link_skips_unchanged_frames", link.sent == n2 or idle >= KEEPALIVE_MS, "sent %d after %d ms" % [link.sent - n2, idle])
	link.on_status({"room": "ABCD", "battle": {"on": false}}, "127.0.0.1", 1)
	ok("link_battle_over_goes_quiet", link.role == "" and not link.pic.visible)
	link.on_status({"room": "", "battle": {"on": true, "fight": true}}, "127.0.0.1", 1)
	ok("link_no_room_no_role", link.role == "")
	# the portal wires it in
	var src := MainSource.main_source() # main.gd and the screen controllers: the link is fed from screens/game_flow.gd and drawn by screens/game_screen.gd
	ok("main_wires_the_link", "battle_link.on_status(" in src and "battle_link.publish(" in src and "battle_link.pic.size = pic.size" in src)
	print("BATTLEPIC done failed=%d" % failed)
	quit(1 if failed > 0 else 0)
