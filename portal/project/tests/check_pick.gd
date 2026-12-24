# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const TrioPick := preload("res://trio_pick.gd")
const PickCard := preload("res://pick_card.gd")
const Gamepad := preload("res://gamepad.gd")
const FAKE_PAD := 15 # the last of Godot's 0-15: a real device 0 on the test machine would pass its "silent" state to the fake pad
const Lang := preload("res://lang.gd")

var failed := 0
var count := 0
var joins := 0
var leaves := 0
var readies: Array = []
var reveals: Array = []


class FakeCore extends RefCounted:
	var lua: Array[String] = []

	func get_audio_rate() -> int:
		return 44100

	func set_keys(_m: int) -> void:
		pass

	func run_frame() -> void:
		pass

	func get_image() -> Image:
		return Image.create(240, 160, false, Image.FORMAT_RGBA8)

	func take_audio() -> PackedVector2Array:
		var a := PackedVector2Array()
		a.resize(738)
		return a

	func take_logs() -> PackedStringArray:
		return PackedStringArray()

	func run_lua(code: String) -> bool:
		lua.append(code)
		return true

	func unload() -> void:
		pass


func ok(name: String, cond: bool, detail: String = "") -> void:
	count += 1
	print("PICK %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	var mode := "state"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		mode = args[0]
	Lang.set_code("en")
	if mode == "card":
		if OS.get_environment("COOP_PORTAL_CFG") == "":
			printerr("check_pick: set COOP_PORTAL_CFG to a scratch cfg")
			quit(2)
			return
		await card_rows()
	elif mode == "seats":
		seats_rows()
	else:
		state_rows()
	print("PICK done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


func permutations() -> Array:
	return [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]


func opened(you := 0, challenged := 0, hold := [0, 1, 2]) -> TrioPick:
	var p := TrioPick.new()
	p.set_you(you)
	p.apply({"t": "bq", "s": challenged, "kind": "trainer", "a": 5, "b": 6, "hold": hold})
	return p


# ---- the state ------------------------------------------------------------------------------------------------------------------
func state_rows() -> void:
	var p := TrioPick.new()
	ok("starts_closed", not p.is_active() and p.phase == TrioPick.CLOSED and p.handoff().is_empty())
	p.apply({"t": "bj", "s": 0})
	ok("a_join_without_a_pick_is_ignored", p.queue.is_empty())
	p = opened()
	ok("bq_opens_with_three_free_places", p.is_open() and p.queue.is_empty() and p.challenged == 0 and p.kind == "trainer")
	ok("names_fall_back_to_the_table", p.name_of(0) == "Player 1" and p.name_of(2) == "Player 3")
	p.set_name(1, "  Ana ")
	ok("a_given_name_is_shown", p.name_of(1) == "Ana")
	for order: Array in permutations():
		var q := opened(0, 0)
		for s: int in order:
			q.apply({"t": "bj", "s": s})
		var tag := str(order)
		ok("order_%s_places" % tag, q.queue == order and q.first_seat() == order[0] and q.second_seat() == order[1] and q.reserve_seat() == order[2], str(q.queue))
		ok("order_%s_place_of_each_seat" % tag, q.place_of(order[0]) == 0 and q.place_of(order[1]) == 1 and q.place_of(order[2]) == 2)
		ok("order_%s_bg_names_the_order" % tag, q.bg_message() == {"t": "bg", "s": 0, "f": [order[0], order[1]], "r": order[2]}, str(q.bg_message()))
		q.apply(q.bg_message())
		ok("order_%s_hands_off" % tag, q.phase == TrioPick.REVEAL and q.handoff() == {"fighters": [order[0], order[1]], "reserve": order[2]}, str(q.handoff()))
	# nothing starts until the third presses
	p = opened()
	p.apply({"t": "bj", "s": 2})
	p.apply({"t": "bj", "s": 0})
	ok("two_in_is_not_enough", p.bg_message().is_empty() and p.is_open() and p.handoff().is_empty())
	p.apply({"t": "bj", "s": 2})
	p.apply({"t": "bj", "s": 0})
	ok("pressing_twice_changes_nothing", p.queue == [2, 0])
	p.apply({"t": "bj", "s": 1})
	p.apply({"t": "bj", "s": 1})
	ok("a_full_queue_takes_no_fourth", p.queue == [2, 0, 1])
	p.apply({"t": "bj", "s": 7})
	ok("an_unknown_seat_is_ignored", p.queue == [2, 0, 1])
	# only the challenged player sends bg
	var other := opened(1, 0)
	for s in [0, 1, 2]:
		other.apply({"t": "bj", "s": s})
	ok("only_the_challenged_seat_builds_bg", other.bg_message().is_empty() and not p.bg_message().is_empty())
	# Circle
	p = opened()
	for s in [1, 2]:
		p.apply({"t": "bj", "s": s})
	p.apply({"t": "bl", "s": 1})
	ok("circle_gives_the_place_back_and_the_next_moves_up", p.queue == [2] and p.first_seat() == 2 and p.second_seat() == -1)
	p.apply({"t": "bj", "s": 1})
	ok("a_leaver_who_joins_again_goes_last", p.queue == [2, 1])
	p.apply({"t": "bl", "s": 0})
	ok("circle_without_a_place_is_ignored", p.queue == [2, 1])
	p.apply({"t": "bj", "s": 0})
	p.apply({"t": "bl", "s": 2})
	ok("circle_of_the_first_moves_both_up", p.queue == [1, 0] and p.bg_message().is_empty())
	p.set_you(1)
	ok("can_leave_only_when_queued", p.can_leave() and not p.can_join())
	p.set_you(2)
	ok("can_join_only_when_not_queued", p.can_join() and not p.can_leave())
	# a busy player
	p = opened(0, 0, [0, 1])
	ok("a_seat_outside_hold_is_busy", p.is_busy(2) and not p.is_busy(1) and p.busy_seats() == [2])
	p.set_you(2)
	ok("a_busy_player_cannot_join", not p.can_join())
	p.apply({"t": "bj", "s": 2})
	ok("a_busy_seat_that_joins_anyway_is_taken_and_no_longer_busy", p.queue == [2] and not p.is_busy(2))
	p = opened(0, 0, [0, 1])
	p.apply({"t": "bq", "s": 0, "hold": [0, 1, 2]})
	ok("a_second_bq_refreshes_hold_and_keeps_the_queue", p.busy_seats().is_empty() and p.is_open())
	p.apply({"t": "bj", "s": 1})
	p.apply({"t": "bq", "s": 0, "hold": [0, 1]})
	ok("a_refresh_keeps_the_queue", p.queue == [1] and p.busy_seats() == [2])
	p.apply({"t": "bq", "s": 2, "kind": "wild", "hold": [0, 1, 2]})
	ok("a_bq_from_another_seat_opens_a_new_pick", p.challenged == 2 and p.queue.is_empty() and p.kind == "wild")
	# the order is fixed after bg
	p = opened()
	for s in [0, 1, 2]:
		p.apply({"t": "bj", "s": s})
	p.apply({"t": "bg", "s": 0, "f": [0, 1], "r": 2})
	p.apply({"t": "bl", "s": 1})
	p.apply({"t": "bj", "s": 1})
	ok("circle_after_bg_is_ignored", p.queue == [0, 1, 2] and p.phase == TrioPick.REVEAL)
	ok("reveal_is_active_but_not_open", p.is_active() and not p.is_open() and not p.can_leave() and not p.can_join())
	p.apply({"t": "vs"})
	ok("the_vs_screen_closes_the_card", not p.is_active() and p.handoff().is_empty())
	# bg is authoritative, bad ones are not
	p = opened()
	p.apply({"t": "bj", "s": 2})
	p.apply({"t": "bg", "s": 0, "f": [1, 0], "r": 2})
	ok("bg_replaces_the_local_queue", p.queue == [1, 0, 2] and p.phase == TrioPick.REVEAL)
	for bad: Dictionary in [{"t": "bg", "s": 1, "f": [0, 1], "r": 2}, {"t": "bg", "s": 0, "f": [0, 0], "r": 2}, {"t": "bg", "s": 0, "f": [0, 1], "r": 1}, {"t": "bg", "s": 0, "f": [0], "r": 2}, {"t": "bg", "s": 0, "f": "no", "r": 2}]:
		p = opened()
		p.apply(bad)
		ok("bad_bg_%s_is_ignored" % str(bad.get("f")), p.is_open() and p.queue.is_empty())
	# cancel and result
	p = opened()
	p.apply({"t": "bj", "s": 1})
	p.apply({"t": "bx", "s": 0, "why": "left"})
	ok("bx_closes_and_keeps_the_reason", not p.is_active() and p.cancel_why == "left" and p.queue.is_empty())
	p = opened()
	p.apply({"t": "br", "s": 0, "won": true})
	ok("br_closes_with_the_result", not p.is_active() and p.result == {"won": true})
	# the status snapshot
	p = TrioPick.new()
	p.set_name(0, "Ana")
	p.take_status({"in_room": true, "pick": {"phase": "open", "challenged": 1, "kind": "wild", "queue": [2, 0], "hold": [0, 1]}})
	ok("snapshot_rebuilds_the_card", p.is_open() and p.challenged == 1 and p.queue == [2, 0] and p.name_of(0) == "Ana" and p.name_of(1) == "Player 2" and p.busy_seats() == [])
	p.take_status({"in_room": true, "pick": {"phase": "reveal", "challenged": 1, "queue": [2, 0, 1]}})
	ok("snapshot_in_reveal", p.handoff() == {"fighters": [2, 0], "reserve": 1})
	p.take_status({"in_room": true})
	ok("a_status_without_pick_closes", not p.is_active())
	p.take_status({"in_room": true, "pick": {"phase": "nonsense", "challenged": 9, "queue": "no"}})
	ok("a_bad_snapshot_does_not_crash", not p.is_active())


# ---- three fake seats -----------------------------------------------------------------------------------------------------------
# The fake relay: every message goes to all three seats (the sender included) in the order taken; the challenged seat's bg follows the third join.
class FakeRelay extends RefCounted:
	var seats: Array = []
	var log: Array = []
	var challenged := 0

	func _init(c := 0, hold := [0, 1, 2]) -> void:
		challenged = c
		for i in 3:
			var p := TrioPick.new()
			p.set_you(i)
			seats.append(p)
		send({"t": "bq", "s": c, "kind": "trainer", "a": 1, "b": 2, "hold": hold})

	func send(msg: Dictionary) -> void:
		log.append(msg)
		for p: TrioPick in seats:
			p.apply(msg)
		var bg: Dictionary = seats[challenged].bg_message()
		if not bg.is_empty():
			seats[challenged].bg_sent = true
			send(bg)

	# seat `s` presses the join button / the back button: only if its own card allows it
	func press(s: int) -> bool:
		if not seats[s].can_join():
			return false
		send({"t": "bj", "s": s})
		return true

	func circle(s: int) -> bool:
		if not seats[s].can_leave():
			return false
		send({"t": "bl", "s": s})
		return true

	func agree() -> bool:
		for p: TrioPick in seats:
			if p.queue != seats[0].queue or p.phase != seats[0].phase:
				return false
		return true


func seats_rows() -> void:
	for challenged in [0, 1, 2]:
		for order: Array in permutations():
			var r := FakeRelay.new(challenged)
			for i in 3:
				ok("seats_c%d_%s_press_%d_accepted" % [challenged, str(order), i], r.press(order[i]))
				ok("seats_c%d_%s_press_%d_agree" % [challenged, str(order), i], r.agree())
				if i < 2:
					ok("seats_c%d_%s_nothing_starts_after_%d" % [challenged, str(order), i + 1], r.seats[0].phase == TrioPick.OPEN)
			var want := {"fighters": [order[0], order[1]], "reserve": order[2]}
			ok("seats_c%d_%s_all_hand_off_the_same" % [challenged, str(order)], r.seats.all(func(p): return p.handoff() == want), str(r.seats.map(func(p): return p.handoff())))
			ok("seats_c%d_%s_one_bg_only" % [challenged, str(order)], r.log.filter(func(m): return m.t == "bg").size() == 1)
			ok("seats_c%d_%s_second_press_after_reveal_is_refused" % [challenged, str(order)], not r.press(order[0]) and not r.circle(order[0]))
			r.send({"t": "vs"})
			ok("seats_c%d_%s_vs_closes_all" % [challenged, str(order)], r.seats.all(func(p): return not p.is_active()))
	# a Circle in the middle
	var r := FakeRelay.new(1)
	r.press(2)
	r.press(0)
	ok("seats_circle_gives_place_back", r.circle(2) and r.seats.all(func(p): return p.queue == [0]))
	ok("seats_circle_twice_refused", not r.circle(2))
	r.press(2)
	r.press(1)
	ok("seats_circle_then_rejoin_orders_by_the_relay", r.seats.all(func(p): return p.phase == TrioPick.REVEAL and p.handoff() == {"fighters": [0, 2], "reserve": 1}), str(r.seats[1].queue))
	# a busy player: seat 2's game has not reached the pick
	r = FakeRelay.new(0, [0, 1])
	ok("seats_busy_seat_cannot_press", not r.press(2) and r.seats[0].busy_seats() == [2] and r.seats[1].busy_seats() == [2])
	r.press(1)
	r.press(0)
	ok("seats_nothing_starts_while_a_seat_is_busy", r.seats[0].phase == TrioPick.OPEN and r.seats[0].queue == [1, 0])
	r.send({"t": "bq", "s": 0, "hold": [0, 1, 2]})
	ok("seats_busy_seat_becomes_ready", r.seats[2].can_join() and r.seats[0].busy_seats().is_empty())
	r.press(2)
	ok("seats_busy_seat_then_presses_last", r.seats.all(func(p): return p.handoff() == {"fighters": [1, 0], "reserve": 2}))
	# a cancel
	r = FakeRelay.new(2)
	r.press(0)
	r.send({"t": "bx", "s": 2, "why": "left"})
	ok("seats_cancel_closes_all", r.seats.all(func(p): return not p.is_active() and p.cancel_why == "left"))


# ---- the card -------------------------------------------------------------------------------------------------------------------
func find_named(n: Node, nm: String, out: Array) -> Array:
	if String(n.name) == nm:
		out.append(n)
	for c in n.get_children():
		find_named(c, nm, out)
	return out


func texts(n: Node, out: Array) -> Array:
	if n is Label:
		out.append(n.text)
	elif n is BaseButton:
		out.append(n.text)
	for c in n.get_children():
		texts(c, out)
	return out


func label_of(n: Node) -> String:
	for t: String in texts(n, []):
		return t
	return ""


func tap(device: int, button: int) -> void:
	for pressed in [true, false]:
		var e := InputEventJoypadButton.new()
		e.device = device
		e.button_index = button
		e.pressed = pressed
		Input.parse_input_event(e)
	await process_frame
	await process_frame


func big_font(n: Node) -> int:
	return n.get_theme_font_size("font_size", "Label")


func card_rows() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	Lang.set_code("en")
	main.core = FakeCore.new()
	main.touch = true
	main._game_screen()
	await process_frame
	main.trio_pick_join_asked.connect(func(): joins += 1)
	main.trio_pick_leave_asked.connect(func(): leaves += 1)
	main.trio_pick_ready.connect(func(m): readies.append(m))
	main.trio_pick_revealed.connect(func(h): reveals.append(h))
	var ov: Control = main.pick_overlay
	ok("no_card_without_a_pick", ov != null and not ov.visible and ov.get_child_count() == 0)
	main._on_status({"in_room": true, "room": "AB12", "host": true, "partner": true, "trio": {"you": 1, "seats": [{"state": "here", "name": "Ana"}, {"state": "here"}, {"state": "here"}]}})
	main.pick_event({"t": "bq", "s": 0, "kind": "trainer", "a": 1, "b": 2, "hold": [0, 1]})
	await process_frame
	ok("card_shows_on_bq", ov.visible and find_named(ov, "pick_card", []).size() == 1)
	var all := texts(ov, [])
	ok("three_places_titled", "First" in all and "Second" in all and "Reserve" in all, str(all))
	ok("places_are_free", all.count("Free") == 3, str(all))
	ok("the_foe_is_a_question_mark", find_named(ov, "pick_foe_mark", []).size() == 1 and "?" in all and "VS" in all, str(all))
	ok("the_foe_is_not_named", not all.any(func(t): return t.contains("Pokémon") or t.contains("trainer")), str(all))
	var res: Node = find_named(ov, "pick_name_2", [])[0]
	var fst: Node = find_named(ov, "pick_name_0", [])[0]
	ok("the_reserve_is_shown_large", big_font(res) > big_font(fst) and res.get_theme_font_size("font_size") > fst.get_theme_font_size("font_size"), "%d %d" % [res.get_theme_font_size("font_size"), fst.get_theme_font_size("font_size")])
	var rp: Control = find_named(ov, "pick_place_2", [])[0]
	var fp: Control = find_named(ov, "pick_place_0", [])[0]
	ok("the_reserve_gets_more_room", rp.size_flags_stretch_ratio > 1.0 and fp.size_flags_stretch_ratio == 1.0 or rp.get_parent() != fp.get_parent())
	ok("busy_player_is_waited_for", texts(find_named(ov, "pick_waiting_0", [])[0], []) == ["Waiting for Player 3"], str(all))
	var src := FileAccess.get_file_as_string("res://pick_card.gd") + FileAccess.get_file_as_string("res://trio_pick.gd")
	var literal := ["Ana", "Carl", "Bob", "Luis", "Maria", "Jugador"].filter(func(n): return src.contains("\"" + n) or all.any(func(t): return t.contains(n)))
	ok("no_name_is_hard_coded", literal.is_empty() and "Waiting for Player 3" in str(all), str(literal) + str(all))
	ok("one_info_button_no_inline_text", find_named(ov, "info_button", []).size() == 1 and not all.any(func(t): return t.length() > 60), str(all))
	var join: Button = find_named(ov, "pick_join", [])[0]
	var leave: Button = find_named(ov, "pick_leave", [])[0]
	ok("join_enabled_leave_disabled_before_joining", not join.disabled and leave.disabled and join.text == "Join" and leave.text == "Leave", join.text)
	ok("buttons_are_touch_sized", join.custom_minimum_size.y >= 44.0 and leave.custom_minimum_size.y >= 44.0)
	ok("buttons_are_native_focusable", join.focus_mode == Control.FOCUS_ALL and leave.focus_mode == Control.FOCUS_ALL)
	var panel: Control = find_named(ov, "pick_card", [])[0]
	ok("card_fills_the_overlay", panel.anchor_right == 1.0 and panel.anchor_bottom == 1.0 and panel.size_flags_horizontal == Control.SIZE_EXPAND_FILL)
	# touch: the join button
	join.pressed.emit()
	ok("touch_join_emits", joins == 1)
	main.pick_event({"t": "bj", "s": 1})
	await process_frame
	var all2 := texts(ov, [])
	ok("own_place_is_marked", "Player 2 (you)" in all2 and find_named(ov, "pick_name_0", []).size() == 1, str(all2))
	join = find_named(ov, "pick_join", [])[0]
	leave = find_named(ov, "pick_leave", [])[0]
	ok("after_joining_leave_is_on_and_join_off", join.disabled and not leave.disabled)
	leave.pressed.emit()
	ok("touch_leave_emits", leaves == 1)
	main.pick_event({"t": "bj", "s": 0})
	main.pick_event({"t": "bj", "s": 2})
	await process_frame
	var t3 := texts(ov, [])
	ok("names_fill_the_places", "Ana" in t3 and "Player 2 (you)" in t3 and "Player 3" in t3 and t3.count("Free") == 0, str(t3))
	ok("a_ready_seat_is_no_longer_waited_for", find_named(ov, "pick_waiting_0", []).is_empty() and not t3.any(func(t): return t.begins_with("Waiting for")), str(t3))
	ok("bg_is_not_this_seats_to_send", readies.is_empty() and reveals.is_empty())
	main.pick_event({"t": "bg", "s": 0, "f": [0, 1], "r": 2})
	await process_frame
	ok("reveal_handoff_signal", reveals == [{"fighters": [0, 1], "reserve": 2}], str(reveals))
	ok("reveal_locks_the_buttons", find_named(ov, "pick_join", []).is_empty() and find_named(ov, "pick_starting", []).size() == 1)
	main.pick_event({"t": "vs"})
	await process_frame
	ok("the_vs_screen_hides_the_card", not ov.visible)
	# as the challenged seat: the third join makes the bg
	main._on_status({"in_room": true, "room": "AB12", "host": true, "partner": true, "trio": {"you": 0, "seats": [{"state": "here"}, {"state": "here"}, {"state": "here"}]}})
	main.pick_event({"t": "bq", "s": 0, "kind": "wild", "hold": [0, 1, 2]})
	for s in [2, 0, 1]:
		main.pick_event({"t": "bj", "s": s})
	ok("challenged_seat_asks_for_bg_once", readies == [{"t": "bg", "s": 0, "f": [2, 0], "r": 1}], str(readies))
	main.pick_event({"t": "bx", "s": 0, "why": "test"})
	await process_frame
	ok("bx_hides_the_card", not ov.visible)
	# the pad: accept joins (focus on join), Circle (back) leaves, per layout
	var g: Gamepad = main.gamepad
	g.add_device(FAKE_PAD, "Test pad", "guid-one", false)
	g.sync_ui_buttons()
	g.in_use = true
	main._on_status({"in_room": true, "room": "AB12", "host": true, "partner": true, "trio": {"you": 1, "seats": [{"state": "here"}, {"state": "here"}, {"state": "here"}]}})
	joins = 0
	leaves = 0
	main.pick_event({"t": "bq", "s": 0, "hold": [0, 1, 2]})
	await process_frame
	await process_frame
	var holder: Control = root.gui_get_focus_owner()
	ok("pad_focus_starts_on_join", holder != null and holder.name == "pick_join", str(holder))
	var accept := int(g.bindings_for(g.active_guid())["A"].split(":")[1])
	var back := int(g.bindings_for(g.active_guid())["B"].split(":")[1])
	await tap(FAKE_PAD, accept)
	ok("pad_accept_joins", joins == 1, str(joins))
	main.pick_event({"t": "bj", "s": 1})
	await process_frame
	await process_frame
	ok("a_queued_player_has_no_focus_so_a_second_accept_cannot_leave", root.gui_get_focus_owner() == null or root.gui_get_focus_owner().name != "pick_leave", str(root.gui_get_focus_owner()))
	await tap(FAKE_PAD, accept)
	ok("a_second_accept_does_nothing", leaves == 0 and joins == 1, "%d %d" % [leaves, joins])
	await tap(FAKE_PAD, back)
	ok("pad_back_leaves", leaves == 1, str(leaves))
	main.pick_event({"t": "bl", "s": 1})
	await process_frame
	await tap(FAKE_PAD, back)
	ok("back_without_a_place_asks_nothing", leaves == 1, str(leaves))
	# the labels follow the controller setting and the pad family
	var h := PickCard.hints("label", "sony")
	ok("sony_label_layout_cross_joins_circle_leaves", h == {"accept": "Cross", "back": "Circle"}, str(h))
	h = PickCard.hints("position", "sony")
	ok("sony_position_layout_circle_joins_cross_leaves", h == {"accept": "Circle", "back": "Cross"}, str(h))
	h = PickCard.hints("label", "nintendo")
	ok("nintendo_label_layout", h == {"accept": "B", "back": "A"}, str(h))
	h = PickCard.hints("position", "nintendo")
	ok("nintendo_position_layout", h == {"accept": "A", "back": "B"}, str(h))
	h = PickCard.hints("label", "xbox")
	ok("xbox_label_layout", h == {"accept": "A", "back": "B"}, str(h))
	ok("unknown_pad_says_only_join_and_leave", PickCard.hints("label", "") == {"accept": "", "back": ""} and PickCard.join_text({"accept": ""}) == "Join" and PickCard.leave_text({"back": ""}) == "Leave")
	var p := TrioPick.new()
	p.set_you(1)
	p.apply({"t": "bq", "s": 0, "hold": [0, 1, 2]})
	var card := PickCard.build(p, PickCard.hints("label", "sony"), func(): pass, func(): pass)
	var tx := texts(card, [])
	ok("buttons_name_the_face_buttons", "Join (Cross)" in tx and "Leave (Circle)" in tx, str(tx))
	card.free()
	# every string in the five languages
	p.apply({"t": "bj", "s": 0})
	for code in Lang.CODES.slice(1):
		Lang.set_code(code)
		var c := PickCard.build(p, PickCard.hints("label", "sony"), func(): pass, func(): pass)
		var t := texts(c, [])
		var miss := t.filter(func(x): return Lang.missing.has(x))
		ok("card_in_%s_has_no_gap" % code, miss.is_empty() and "First" not in t and "Reserve" not in t and "Pick your place" not in t, str(miss) + str(t))
		c.free()
	Lang.set_code("en")
