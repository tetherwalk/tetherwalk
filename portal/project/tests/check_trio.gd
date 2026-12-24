# SPDX-License-Identifier: GPL-3.0-or-later

# Phase headless check: the trio room card. Two modes, run by portal/slots.test.mjs ("state") and portal/seats.test.mjs ("card"):
#   godot --headless --path portal/project --script res://tests/check_trio.gd -- state|card
# state: trio_room.gd, the per-seat state, driven by its events and by the status line's `trio` snapshot (no nodes).
# card:  the card in the portal's game menu (main.tscn, a stand-in core, no ROM): three seats, a dropped one, one in a battle, "Waiting for",
#        "is away", split play off by default, "Go on without", and the pad (native focus). COOP_PORTAL_CFG must point to a scratch cfg.
# Prints "ROOM name=ok|FAIL detail" and "ROOM done failed=N".
extends SceneTree

const TrioRoom := preload("res://trio_room.gd")
const TrioCard := preload("res://trio_card.gd")
const Seats := preload("res://seats.gd")
const Gamepad := preload("res://gamepad.gd")
const Lang := preload("res://lang.gd")

var failed := 0
var count := 0
var asked: Array = []
var splits: Array = []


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
	print("ROOM %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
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
			printerr("check_trio: set COOP_PORTAL_CFG to a scratch cfg")
			quit(2)
			return
		await card_rows()
	else:
		state_rows()
	print("ROOM done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


# ---- the per-seat state --------------------------------------------------------------------------------------------------------
class FakeSeatMain extends Node:
	var status := {}
	var core: RefCounted
	var battle_link: RefCounted


class FakeSeatPic extends RefCounted:
	var got: Image

	func set_frame(img: Image) -> void:
		got = img

	func show() -> void:
		pass


class FakeSeatLink extends RefCounted:
	var pic := FakeSeatPic.new()


class FakeSeatCore extends RefCounted:
	var colour: Color

	func get_image() -> Image:
		var img := Image.create(240, 160, false, Image.FORMAT_RGBA8)
		img.fill(colour)
		return img


# The shell's reserve tile: the status names the fighter by its room seat, which is not always the view's index
func reserve_tile_rows() -> void:
	var shell: Node = load("res://two_players.gd").new()
	var room_seat := [0, 2, 1] # views 2 and 3 joined the other way round
	var colours := [Color.RED, Color.GREEN, Color.BLUE]
	for i in 3:
		var m := FakeSeatMain.new()
		var c := FakeSeatCore.new()
		c.colour = colours[i]
		m.core = c
		m.battle_link = FakeSeatLink.new()
		m.status = {"trio": {"you": room_seat[i]}, "battle": {"on": true, "fight": i < 2}}
		if i == 2:
			m.status["battle"] = {"on": true, "watch": 2} # watches room seat 2: the second view
		shell.mains.append(m)
	shell.ov_kind = "top_side"
	shell._feed_reserve()
	var got: Image = shell.mains[2].battle_link.pic.got
	ok("reserve_tile_shows_the_watched_room_seat", got != null and got.get_pixel(0, 0) == Color.GREEN, str(shell.fed))
	for m in shell.mains:
		m.free()
	shell.free()


func state_rows() -> void:
	reserve_tile_rows()
	var r := TrioRoom.new()
	ok("state_starts_off", not r.active and not r.split and r.go_on_seat() == -1)
	ok("state_three_empty_seats", r.seats.size() == 3 and r.seats.all(func(s): return s.state == TrioRoom.EMPTY and not s.battle))
	r.apply({"t": "joined", "seat": 1})
	ok("joined_makes_the_room_active", r.active and r.you == 1 and r.seats[1].state == TrioRoom.HERE)
	r.apply({"t": "trio", "seats": [true, true, false], "you": 1, "why": "joined", "who": 0})
	ok("trio_marks_who_is_connected", r.seats[0].state == TrioRoom.HERE and r.seats[2].state == TrioRoom.EMPTY)
	r.apply({"t": "peer_joined", "seat": 2})
	ok("peer_joined_connects_the_seat", r.seats[2].state == TrioRoom.HERE)
	r.apply({"t": "nm", "seat": 0, "name": "  Ana  "})
	ok("names_come_from_the_portal_never_fixed", r.name_of(0) == "Ana" and r.name_of(2) == "Player 3" and r.name_of(7) == "")
	r.apply({"t": "at", "seat": 2, "place": "Route 101"})
	ok("at_sets_the_place", r.seats[2].place == "Route 101" and r.seats[0].place == "")
	r.apply({"t": "bb", "from": 0, "on": true, "with": 2})
	ok("bb_sets_the_battle_and_its_partner", r.seats[0].battle and r.seats[0]["with"] == 2 and not r.seats[1].battle)
	r.apply({"t": "bb", "from": 2, "on": true, "with": 2})
	ok("bb_with_oneself_is_no_partner", r.seats[2].battle and r.seats[2]["with"] == -1)
	r.apply({"t": "bb", "from": 0, "on": false})
	ok("bb_off_clears_the_partner", not r.seats[0].battle and r.seats[0]["with"] == -1)
	r.apply({"t": "peer_left", "seat": 2})
	ok("a_drop_makes_the_seat_away_and_clears_its_bb", r.seats[2].state == TrioRoom.AWAY and not r.seats[2].battle and r.away_seats() == [2] and r.empty_seats() == [])
	r.apply({"t": "bb", "from": 2, "on": true})
	ok("bb_from_an_away_seat_is_ignored", not r.seats[2].battle)
	ok("no_go_on_without_a_hold", r.go_on_seat() == -1)
	r.apply({"t": "bw", "who": 2, "why": "away"})
	ok("bw_away_holds_the_battle_for_the_dropped_reserve", r.hold == 2 and r.go_on_seat() == 2)
	r.apply({"t": "bw", "who": 1, "why": "away"})
	ok("a_hold_on_a_seat_that_is_here_is_refused", r.hold == -1 and r.go_on_seat() == -1)
	r.apply({"t": "bw", "who": 0, "why": "slow"})
	ok("a_reserve_that_does_not_answer_can_be_left_out", r.hold == 0 and r.go_on_seat() == 0)
	r.apply({"t": "bw", "who": "", "why": ""})
	ok("its_answer_ends_the_hold", r.hold == -1 and r.go_on_seat() == -1)
	r.apply({"t": "bw", "who": 2, "why": "away"})
	r.apply({"t": "peer_joined", "seat": 2})
	ok("the_rejoin_ends_the_hold", r.seats[2].state == TrioRoom.HERE and r.hold == -1)
	r.apply({"t": "peer_left", "seat": 2, "quit": true})
	ok("a_quit_empties_the_seat", r.seats[2].state == TrioRoom.EMPTY and r.away_seats() == [] and r.empty_seats() == [2])
	r.apply({"t": "split", "on": true})
	ok("split_follows_its_event", r.split)
	r.apply({"t": "trio", "seats": [true, true, false], "you": 1, "why": "left", "who": 0})
	ok("trio_left_for_a_connected_seat_is_not_possible_to_misread", r.seats[0].state == TrioRoom.HERE)
	r.apply({"t": "trio", "seats": [false, true, false], "you": 1, "why": "left", "who": 0})
	ok("trio_left_marks_the_seat_away", r.seats[0].state == TrioRoom.AWAY)
	r.apply({"t": "trio", "seats": [false, true, false], "you": 1, "why": "quit", "who": 0})
	ok("trio_after_a_quit_keeps_it_away_until_peer_left_says_quit", r.seats[0].state == TrioRoom.AWAY)
	# the status line
	var s := TrioRoom.new()
	s.take_status({"in_room": true, "room": "AB12"})
	ok("a_duo_status_has_no_trio", not s.active)
	s.take_status({"in_room": true, "trio": {"you": 0, "split": true, "hold": 2, "seats": [
		{"state": "here", "place": "Littleroot", "name": "Ana", "bb": false},
		{"state": "here", "bb": true, "with": 0},
		{"state": "away", "bb": true}]}})
	ok("snapshot_fills_the_seats", s.active and s.you == 0 and s.seats[0].place == "Littleroot" and s.name_of(0) == "Ana" and s.seats[1].battle and s.seats[1]["with"] == 0)
	ok("snapshot_away_seat_has_no_battle", s.seats[2].state == TrioRoom.AWAY and not s.seats[2].battle)
	ok("snapshot_hold_and_split", s.hold == 2 and s.go_on_seat() == 2 and s.split)
	s.take_status({"in_room": true, "trio": {"you": 0, "hold": 1, "seats": [{"state": "here"}, {"state": "here"}, {"state": "empty"}]}})
	ok("snapshot_hold_on_a_present_seat_is_dropped_and_split_stays", s.hold == -1 and s.split)
	var cfg := ConfigFile.new()
	ok("a_known_seat_is_kept_without_the_rooms_secret", s.remember(cfg, "ab12~KEY") and str(cfg.get_value("trio", "room")) == "AB12")
	ok("the_same_seat_is_not_written_twice", not s.remember(cfg, "AB12"))
	ok("the_seat_is_asked_for_in_that_room_only", TrioRoom.seat_in(cfg, "ab12~KEY") == 0 and TrioRoom.seat_in(cfg, "CD34") == -1 and TrioRoom.seat_in(cfg, "") == -1)
	s.take_status({"in_room": false})
	ok("leaving_keeps_the_seat_and_a_room_that_names_none_writes_nothing", not s.remember(cfg, "CD34") and TrioRoom.seat_in(cfg, "AB12") == 0)
	ok("a_duo_seat_is_kept_too", s.remember(cfg, "EF56", false) and TrioRoom.seat_in(cfg, "EF56") == 1 and TrioRoom.seat_in(cfg, "AB12") == -1
		and s.remember(cfg, "GH78", true) and TrioRoom.seat_in(cfg, "GH78") == 0 and not s.remember(cfg, "GH78", true))
	ok("leaving_the_room_resets", not s.active and not s.split)
	s.take_status({"in_room": true, "trio": {"you": 9, "seats": "no"}})
	ok("a_bad_snapshot_does_not_crash", s.active and s.you == -1 and s.empty_seats().size() == 3)


# ---- the card ------------------------------------------------------------------------------------------------------------------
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


func card_rows() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	Lang.set_code("en")
	main.core = FakeCore.new()
	main.touch = true
	main._game_screen()
	await process_frame
	main.trio_go_on_asked.connect(func(s): asked.append(s))
	main.trio_split_changed.connect(func(on): splits.append(on))
	# a duo room keeps today's card
	main._on_status({"in_room": true, "room": "AB12", "host": true, "partner": true})
	main._toggle_menu()
	main.menu_page = "room"
	main._fill_menu()
	await process_frame
	ok("duo_room_has_no_trio_card", find_named(main.menu_box, "trio_card_box", []).is_empty() and not main.trio_room.active)
	# a trio: me = seat 0 (the host), seat 1 away, seat 2 in a battle with me... the dropped one is the reserve holding a battle
	var snap := {"you": 0, "seats": [
		{"state": "here", "place": "Littleroot Town", "bb": true, "with": 2},
		{"state": "away"},
		{"state": "here", "place": "Route 101", "bb": true, "with": 0}], "hold": 1}
	main._on_status({"in_room": true, "room": "AB12", "host": true, "partner": true, "trio": snap})
	main._fill_menu()
	await process_frame
	var box: Node = main.menu_box
	ok("trio_card_shows", find_named(box, "trio_card_box", []).size() == 1)
	var seats := []
	for i in 3:
		seats.append(find_named(box, "trio_seat_%d" % i, [])[0])
	ok("three_seats", seats.size() == 3)
	var t0 := texts(seats[0], [])
	ok("own_seat_is_marked_and_named_from_the_table", "Player 1 (you)" in t0 and "Player 2" in texts(seats[1], []) and "Player 3" in texts(seats[2], []), str(t0))
	ok("pill_where_is_the_place", "Littleroot Town" in t0 and "Route 101" in texts(seats[2], []), str(t0))
	ok("pill_where_away", "Away" in texts(seats[1], []))
	ok("pill_battle_from_bb", "In a battle with Player 3" in t0 and "In a battle with Player 1" in texts(seats[2], []) and "Not in a battle" in texts(seats[1], []))
	var lines := texts(find_named(box, "trio_waiting_0", [])[0], [])
	ok("away_text_names_the_player", lines == ["Player 2 is away: the story waits"], str(lines))
	main._on_status({"in_room": true, "room": "AB12", "host": true, "partner": true, "trio": {"you": 0, "seats": [{"state": "here"}, {"state": "here"}, {"state": "empty"}]}})
	main._fill_menu()
	await process_frame
	ok("waiting_text_for_a_seat_not_here", texts(find_named(box, "trio_waiting_0", [])[0], []) == ["Waiting for Player 3"])
	ok("no_go_on_button_without_a_hold", find_named(box, "trio_go_on", []).is_empty())
	var split: CheckButton = find_named(box, "trio_split", [])[0]
	ok("split_play_is_off_by_default", not split.button_pressed)
	ok("split_play_has_an_info_button", find_named(box, "info_button", []).size() == 1)
	ok("card_has_no_inline_explanation", not texts(box, []).any(func(t): return t.begins_with("Off:") or t.length() > 60))
	# the dropped reserve holds a battle: the button
	main._on_status({"in_room": true, "room": "AB12", "host": true, "partner": true, "trio": snap})
	main._fill_menu()
	await process_frame
	var go: Button = find_named(box, "trio_go_on", [])[0]
	ok("go_on_button_names_the_player", go.text == "Go on without Player 2", go.text)
	var cost := find_named(box, "trio_go_on_cost", [])
	ok("go_on_says_what_the_absent_player_gets", cost.size() == 1 and cost[0].text.contains("Player 2") and cost[0].text.contains("defeat counts"), str(cost.map(func(l): return l.text)))
	for phone in [false, true]:
		Seats.force_mobile = phone
		main.menu_page = ""
		main._fill_menu()
		await process_frame
		var said := texts(main.menu_box, [])
		ok("mute_tile_" + ("phone" if phone else "computer"), said.has("Mute the sound") == phone and said.has("Mute this window") != phone, str(said))
	Seats.force_mobile = false
	main.menu_page = "room"
	main._fill_menu()
	await process_frame
	go = find_named(box, "trio_go_on", [])[0]
	go.pressed.emit()
	ok("go_on_emits_its_signal_with_the_seat", asked == [1], str(asked))
	# the card fills the width (no empty side margin): the card panel spans its parent
	var panel: Control = find_named(box, "trio_card_box", [])[0].get_parent()
	ok("card_spans_the_page", panel.size_flags_horizontal == Control.SIZE_EXPAND_FILL)
	# the pad: native focus reaches the button and the switch, and A presses them
	var g: Gamepad = main.gamepad
	g.add_device(0, "Test pad", "guid-one", false)
	g.sync_ui_buttons()
	g.in_use = true
	main._fill_menu()
	await process_frame
	await process_frame
	var holder: Control = root.gui_get_focus_owner()
	ok("pad_menu_has_a_focus", holder is Button and main.menu.is_ancestor_of(holder), str(holder))
	go = find_named(box, "trio_go_on", [])[0]
	split = find_named(box, "trio_split", [])[0]
	ok("go_on_takes_native_focus", go.focus_mode == Control.FOCUS_ALL and split.focus_mode == Control.FOCUS_ALL)
	var reached := {}
	var cur: Control = holder
	for i in 12:
		if cur == null:
			break
		reached[cur.name] = true
		cur = cur.find_next_valid_focus()
	ok("pad_reaches_go_on_and_split_by_focus_steps", reached.has("trio_go_on") and reached.has("trio_split"), str(reached.keys()))
	go.grab_focus()
	await process_frame
	ok("go_on_holds_the_focus", root.gui_get_focus_owner() == go)
	var accept := int(g.bindings_for(g.active_guid())["A"].split(":")[1])
	await tap(0, accept)
	ok("pad_accept_presses_go_on", asked.size() == 2 and asked[1] == 1, str(asked))
	split.grab_focus()
	await tap(0, accept)
	ok("pad_accept_flips_split_play", splits == [true] and main.trio_room.split, str(splits))
	main._fill_menu()
	await process_frame
	ok("split_stays_on_after_a_status_without_the_setting", find_named(main.menu_box, "trio_split", [])[0].button_pressed)
	var kept := Gamepad.focus_key(main.menu_box)
	ok("focus_survives_a_rebuild", kept != "", kept)
	# every string in the five languages
	for code in Lang.CODES.slice(1):
		Lang.set_code(code)
		var card := TrioCard.build(main.trio_room, func(_s): pass, func(_o): pass)
		var all := texts(card, [])
		var miss := all.filter(func(tx): return Lang.missing.has(tx))
		ok("card_in_%s_has_no_gap" % code, miss.is_empty() and "Away" not in all and "Split play" not in all, str(miss) + str(all))
		card.free()
	Lang.set_code("en")
