# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const ReserveCmd := preload("res://reserve_cmd.gd")
const CommandCard := preload("res://command_card.gd")
const MoveData := preload("res://move_data.gd")
const TrioCard := preload("res://trio_card.gd")
const Gamepad := preload("res://gamepad.gd")
const FAKE_PAD := 15 # the last of Godot's 0-15: a real device 0 on the test machine would pass its "silent" state to the fake pad
const Lang := preload("res://lang.gd")

var failed := 0
var count := 0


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
		if code != "coop.perf()": # main.gd asks it by the clock, whatever the check just pressed
			lua.append(code)
		return true

	func unload() -> void:
		pass


func ok(name: String, cond: bool, detail: String = "") -> void:
	count += 1
	print("RESERVE %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	var mode := "all"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		mode = args[0]
	Lang.set_code("en")
	if mode in ["card", "room", "lang", "all"] and OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_reserve_command_card: set COOP_PORTAL_CFG to a scratch cfg")
		quit(2)
		return
	if mode in ["state", "all"]:
		state_rows()
	if mode in ["recorded", "all"]:
		recorded_rows()
	if mode in ["card", "all"]:
		await card_rows()
	if mode in ["room", "all"]:
		await room_rows()
	if mode in ["lang", "all"]:
		lang_rows()
	print("RESERVE done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


# ---- fixtures -------------------------------------------------------------------------------------------------------------------
func mon(slot: int, nm: String, hp: int, moves: Array, field := false) -> Dictionary:
	return {"slot": slot, "species": 25, "name": nm, "hp": hp, "max": 55, "lvl": 22, "moves": moves, "field": field}


func foe(b: int, nm: String, hp: int) -> Dictionary:
	return {"b": b, "species": 19 if hp > 0 else 0, "name": nm, "hp": hp, "max": 30}


func bc(kind: String, q := 1, extra := {}) -> Dictionary:
	var ev := {"t": "bc", "s": 0, "q": q, "from": 0, "b": 0, "kind": kind,
		"mons": [mon(2, "PIKACHU", 41, [{"id": 85, "pp": 15}, {"id": 98, "pp": 0}, {"id": 33, "pp": 5}], true), mon(5, "GEODUDE", 30, [{"id": 33, "pp": 35}])],
		"foes": [foe(1, "RATTATA", 22), foe(3, "PIDGEY", 10)], "ally": {"b": 2, "species": 1, "name": "BULBASAUR", "hp": 40, "max": 50}}
	ev.merge(extra, true)
	return ev


func single() -> Dictionary:
	return {"foes": [foe(1, "RATTATA", 22), foe(3, "", 0)]}


# ---- the state ------------------------------------------------------------------------------------------------------------------
func state_rows() -> void:
	var c := ReserveCmd.new()
	ok("starts_closed", not c.open and not c.can_answer() and c.notice() == "")
	c.apply(bc("action"))
	ok("action_opens_on_the_action_stage", c.open and c.stage == "action" and c.kind == "action" and c.from == 0 and c.q == 1)
	var mv := c.moves()
	ok("moves_listed_with_pp_and_a_spent_one_greyed", mv.size() == 3 and mv[0].ok and not mv[1].ok and mv[1].pp == 0 and mv[2].m == 2, str(mv))
	ok("move_names_and_types_from_the_table", MoveData.name_of(85) == "Thunderbolt" and MoveData.type_word(MoveData.type_of(85)) == "Electric" and MoveData.type_word(MoveData.type_of(33)) == "Normal", MoveData.name_of(85))
	ok("bench_is_the_other_pokemon", c.bench().size() == 1 and c.bench()[0].slot == 5 and c.bench()[0].ok)
	ok("a_spent_move_is_refused", c.choose_move(1) == {} and c.stage == "action" and not c.answered)
	ok("a_move_in_a_double_battle_asks_the_target", c.choose_move(0) == {} and c.stage == "target" and c.pending_move == 0)
	var t := c.targets()
	ok("targets_are_the_foes_then_the_ally", t.size() == 3 and t[0].b == 1 and t[1].b == 3 and t[2].b == 2 and t[2].ally and not t[0].ally, str(t))
	ok("a_battler_that_is_not_a_target_is_refused", c.choose_target(0) == {} and not c.answered)
	ok("back_leaves_the_target_stage", c.back() and c.stage == "action" and c.pending_move == -1 and not c.back())
	c.choose_move(2)
	var a := c.choose_target(3)
	ok("action_move_answer_is_the_exact_bk", a == {"a": "move", "m": 2, "tg": 3}, str(a))
	ok("answered_card_takes_no_second_answer", c.answered and c.choose_switch(5) == {} and c.choose_move(0) == {} and not c.can_answer())
	c.apply(bc("action", 2, {"bad": true}))
	ok("a_refused_answer_comes_again_with_bad", c.can_answer() and c.bad and c.q == 2 and c.stage == "action")
	ok("a_switch_answer_is_the_exact_bk", c.choose_switch(5) == {"a": "switch", "p": 5})
	c.apply(bc("action", 3, {"cant": true}))
	ok("a_trapped_mon_cannot_switch", c.choose_switch(5) == {} and not c.bench()[0].ok and c.can_answer())
	c.apply(bc("move", 4))
	ok("move_kind_opens_on_the_move_stage_without_the_switch", c.stage == "move" and c.kind == "move")
	c.choose_move(0)
	ok("move_kind_target_then_the_exact_bk", c.choose_target(1) == {"m": 0, "tg": 1})
	c.apply(bc("move", 5, single()))
	ok("one_foe_standing_needs_no_target_and_answers_it", not c.needs_target() and c.choose_move(0) == {"m": 0, "tg": 1})
	c.apply(bc("action", 6, single()))
	ok("single_foe_action_move_answers_at_once", c.choose_move(0) == {"a": "move", "m": 0, "tg": 1})
	c.apply(bc("mon", 7, {"mons": [mon(2, "PIKACHU", 0, [], true), mon(5, "GEODUDE", 30, [{"id": 33, "pp": 35}])]}))
	ok("mon_kind_lists_only_the_one_to_send", c.stage == "mon" and c.bench().size() == 1 and c.bench()[0].slot == 5 and c.moves().is_empty())
	ok("mon_answer_is_the_exact_bk", c.choose_switch(5) == {"p": 5})
	c.apply(bc("mon", 8, {"mons": [mon(2, "PIKACHU", 0, [], true), mon(5, "GEODUDE", 0, [])]}))
	ok("a_fainted_mon_is_refused", c.choose_switch(5) == {} and not c.bench()[0].ok)
	# the same request again does not move the card; a new q does
	c = ReserveCmd.new()
	c.apply(bc("action"))
	c.choose_move(0)
	var rev := c.rev
	c.apply(bc("action"))
	ok("the_same_request_while_open_changes_nothing", c.rev == rev and c.stage == "target")
	c.apply(bc("action", 2))
	ok("a_newer_request_reopens_at_the_first_stage", c.stage == "action" and c.q == 2 and c.pending_move == -1)
	c.apply({"t": "bx"})
	ok("bx_closes", not c.open)
	c.apply({"t": "bc", "kind": "nonsense"})
	ok("an_unknown_kind_is_ignored", not c.open)
	# the bag: the item list and the item answer
	c = ReserveCmd.new()
	c.apply(bc("action", 1, {"items": [{"i": 13, "n": 3}, {"i": 14, "n": 0}, {"i": 75, "n": 1}]}))
	ok("bag_stays_shut_without_can_items", not c.bag_ok() and not c.open_bag() and c.stage == "action")
	c.apply(bc("action", 2, {"can_items": true, "items": [{"i": 13, "n": 3}, {"i": 14, "n": 0}, {"i": 75, "n": 1}]}))
	ok("bag_opens_on_the_item_stage", c.bag_ok() and c.open_bag() and c.stage == "items")
	var bl := c.bag()
	ok("item_list_has_only_what_the_bag_holds", bl.size() == 2 and bl[0].i == 13 and bl[0].n == 3 and bl[1].i == 75, str(bl))
	ok("item_names_come_from_the_table", MoveData.item_name(13) == "Potion" and MoveData.item_name(75) == "X Attack" and MoveData.item_name(99) == "Item 99")
	ok("an_item_the_bag_lacks_is_refused", not c.choose_item(14) and not c.choose_item(22) and c.stage == "items")
	ok("an_item_goes_on_to_the_pokemon", c.choose_item(13) and c.stage == "itemmon" and c.pending_item == 13)
	ok("the_item_takes_the_two_that_stand", c.item_targets().size() == 2 and c.item_targets()[0].slot == 2 and c.item_targets()[1].slot == 5)
	ok("a_slot_that_is_not_the_reserves_is_refused", c.choose_item_mon(0) == {} and not c.answered)
	ok("back_goes_from_the_pokemon_to_the_bag_to_the_action", c.back() and c.stage == "items" and c.pending_item == -1 and c.back() and c.stage == "action" and not c.back())
	c.open_bag()
	c.choose_item(75)
	var ia := c.choose_item_mon(5)
	ok("item_answer_is_the_exact_bk", ia == {"a": "item", "i": 75, "p": 5} and c.answered, str(ia))
	c.apply(bc("action", 3, {"can_items": true, "items": [{"i": 13, "n": 1}], "mons": [mon(2, "PIKACHU", 0, [], true), mon(5, "GEODUDE", 30, [{"id": 33, "pp": 35}])]}))
	c.open_bag()
	c.choose_item(13)
	ok("a_fainted_pokemon_takes_no_item", c.item_targets().size() == 1 and c.choose_item_mon(2) == {} and c.choose_item_mon(5) == {"a": "item", "i": 13, "p": 5})
	# a revive takes a fainted lent Pokemon, and is listed only while one is down
	c.apply(bc("action", 6, {"can_items": true, "items": [{"i": 13, "n": 1}, {"i": 24, "n": 2}]}))
	ok("a_revive_is_not_listed_while_both_stand", c.open_bag() and c.bag().size() == 1 and c.bag()[0].i == 13 and not c.choose_item(24) and c.stage == "items")
	c.apply(bc("action", 7, {"can_items": true, "items": [{"i": 13, "n": 1}, {"i": 25, "n": 2}], "mons": [mon(2, "PIKACHU", 41, [{"id": 85, "pp": 15}], true), mon(5, "GEODUDE", 0, [])]}))
	c.open_bag()
	ok("a_revive_is_listed_with_a_fainted_pokemon", c.bag().size() == 2 and c.bag()[1].i == 25 and c.choose_item(25))
	ok("a_revive_takes_only_the_fainted_one", c.item_targets().size() == 1 and c.item_targets()[0].slot == 5 and c.choose_item_mon(2) == {} and not c.answered)
	ok("a_revive_answer_is_the_exact_bk", c.choose_item_mon(5) == {"a": "item", "i": 25, "p": 5} and c.answered)
	ok("revive_names_come_from_the_table", MoveData.item_name(24) == "Revive" and MoveData.item_name(25) == "Max Revive")
	c.apply(bc("move", 4, {"can_items": true, "items": [{"i": 13, "n": 1}]}))
	ok("only_an_action_has_a_bag", not c.bag_ok() and not c.open_bag())
	# the lines for the others
	c = ReserveCmd.new()
	c.set_you(0)
	c.set_name(1, "Carl")
	c.apply({"t": "bw", "who": 1, "why": "choosing"})
	ok("x_is_choosing", c.notice() == "Carl is choosing", c.notice())
	c.apply({"t": "bw", "who": 1, "why": "away"})
	ok("x_is_disconnected_the_battle_waits", c.notice() == "Carl is disconnected: the battle waits", c.notice())
	c.apply({"t": "bw", "who": 2, "why": "choosing"})
	ok("an_unnamed_seat_is_player_n", c.notice() == "Player 3 is choosing", c.notice())
	c.set_you(2)
	ok("the_one_choosing_has_no_notice", c.notice() == "")
	c.set_you(0)
	c.apply({"t": "bw", "who": "", "why": "choosing"})
	ok("the_wait_ends", c.notice() == "")
	c.take_status({"trio": {"you": 0, "choosing": 1}})
	ok("status_choosing_makes_the_line", c.notice() == "Carl is choosing")
	c.take_status({"trio": {"you": 0, "hold": 1}})
	ok("status_hold_makes_the_away_line", c.notice() == "Carl is disconnected: the battle waits")
	c.take_status({"in_room": true, "trio": {"you": 0, "hold": 1, "slow": true}})
	ok("status_slow_says_how_to_go_on", c.notice().begins_with("Carl has not answered for a minute."), c.notice())
	c.take_status({"trio": {"you": 0}})
	ok("status_without_either_ends_it", c.notice() == "")
	c.take_status({"rc": bc("mon", 9)})
	ok("status_rc_opens_the_card", c.open and c.kind == "mon" and c.q == 9)
	c.take_status({"in_room": true})
	ok("status_without_rc_closes_it", not c.open)
	# a cut the client is getting over keeps the card; a room that was left takes the card and the line with it
	c.take_status({"in_room": true, "rc": bc("action", 10), "trio": {"you": 0, "choosing": 1}})
	c.take_status({"in_room": false, "reconnecting": true})
	ok("a_short_cut_keeps_the_card", c.can_answer() and c.notice() == "Carl is choosing", c.notice())
	var rev_was: int = c.rev
	c.take_status({"in_room": false, "reconnecting": false})
	ok("a_room_left_closes_the_card_and_the_line", not c.open and c.notice() == "" and c.rev > rev_was, "open=%s %s" % [c.open, c.notice()])
	c.take_status({"in_room": true, "rc": bc("action", 11), "trio": {"you": 0, "hold": 1}})
	c.left()
	ok("quitting_closes_the_card_and_the_line", not c.can_answer() and c.notice() == "")
	# once the room is lost or left, coop_main's line says in_room false and carries neither `trio` nor `rc`
	c.take_status({"in_room": true, "trio": {"you": 0, "choosing": 1}, "rc": bc("mon", 10)})
	c.take_status({"in_room": false})
	ok("a_lost_room_closes_the_card", not c.open)
	ok("a_lost_room_ends_the_wait_line", c.notice() == "", c.notice())
	# the card with the notice naming a hard-coded name
	var src := ""
	for f in ["res://reserve_cmd.gd", "res://command_card.gd"]:
		for l in FileAccess.get_file_as_string(f).split("\n"):
			if not l.strip_edges().begins_with("#"):
				src += l + "\n"
	ok("no_player_name_is_hard_coded", not ["\"Ana", "\"Carl", "\"Bob", "\"Luis", "\"Maria", "\"Jugador"].any(func(n): return src.contains(n)))


const RESERVE := 2


# The event Lua hands the portal for a recorded bc (Coop:handle: `items` on the wire is the portal's `can_items`)
func rec_event(m: Dictionary) -> Dictionary:
	return {"t": "bc", "from": m.get("from"), "q": m.get("q"), "kind": m.get("kind"), "b": m.get("b"), "mons": m.get("mons"), "foes": m.get("foes"),
		"ally": m.get("ally"), "cant": m.get("cant"), "bad": m.get("bad"), "can_items": m.get("items") == true}


# What the card gives when pressed the way a recorded answer says
func rec_answer(card: ReserveCmd, c: Dictionary) -> Dictionary:
	if c.get("a") == "item":
		card.can_items = true
		card.items = [{"i": int(c.i), "n": 1}]
		if card.open_bag() and card.choose_item(int(c.i)):
			return card.choose_item_mon(int(c.p))
		return {}
	if c.get("a") == "move" or (not c.has("a") and c.has("m")):
		var r := card.choose_move(int(c.m))
		if r.is_empty() and card.stage == "target":
			r = card.choose_target(int(c.tg))
		return r
	if c.get("a") == "switch" or c.has("p"):
		return card.choose_switch(int(c.p))
	return {}


# Dictionary equality that reads 1 and 1.0 alike (JSON numbers parse as floats)
func rec_same(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for k: Variant in a:
		if not b.has(k):
			return false
		var x: Variant = a[k]
		var y: Variant = b[k]
		if (x is int or x is float) and (y is int or y is float):
			if float(x) != float(y):
				return false
		elif x != y:
			return false
	return true


func rec_standing(bc: Dictionary, slot: int) -> bool:
	for mon: Dictionary in bc.get("mons", []):
		if int(mon.get("slot", -1)) == slot:
			return float(mon.get("hp", 0)) > 0
	return false


func rec_first(msgs: Array, pred: Callable) -> Dictionary:
	for m: Dictionary in msgs:
		if pred.call(m):
			return m
	return {}


func recorded_rows() -> void:
	var path := ProjectSettings.globalize_path("res://").path_join("../fixtures/reserve_command_card_recorded.jsonl")
	var lines := FileAccess.get_file_as_string(path).split("\n", false)
	ok("recorded_file_read", lines.size() >= 100, path)
	var msgs: Array = []
	for l in lines:
		var j: Variant = JSON.parse_string(l)
		if j is Dictionary:
			msgs.append(j)
	ok("recorded_lines_parse", msgs.size() == lines.size(), str(msgs.size()))
	# the whole recording: each bc opens the card, the bk that follows must be what pressing the real reserve's choice gives; bw folds
	var card := ReserveCmd.new()
	var fighter := ReserveCmd.new()
	card.set_you(RESERVE)
	fighter.set_you(0)
	var pending := false
	var seen := {}
	var bad_bc := 0
	var last_bc: Dictionary = {}
	for i in msgs.size():
		var m: Dictionary = msgs[i]
		var t := str(m.get("t", ""))
		var tag := "#%d %s" % [i, t]
		seen[t] = int(seen.get(t, 0)) + 1
		match t:
			"bc":
				card.reset()
				card.apply(rec_event(m))
				ok("rec_bc_opens_the_card", int(m.get("to", -1)) == RESERVE and card.can_answer() and card.kind == str(m.get("kind")) and card.q == int(m.get("q")), tag)
				ok("rec_bc_card_has_choices", card.kind != "mon" or not card.bench().is_empty(), tag)
				ok("rec_bc_bad_flag_is_kept", card.bad == (m.get("bad") == true), tag)
				bad_bc += 1 if card.bad else 0
				last_bc = m
				pending = true
			"bw":
				card.apply(m)
				fighter.apply(m)
				var why := str(m.get("why", ""))
				if str(m.get("who", "")) == "" or why == "":
					ok("rec_bw_end_clears_the_notice", fighter.notice() == "" and card.notice() == "", tag)
				elif why == "choosing":
					ok("rec_bw_choosing_for_the_others_only", fighter.notice() == "Player 3 is choosing" and card.notice() == "", "%s %s" % [tag, fighter.notice()])
				elif why == "away":
					ok("rec_bw_away_for_the_others", fighter.notice() == "Player 3 is disconnected: the battle waits", "%s %s" % [tag, fighter.notice()])
				else:
					ok("rec_bw_known_why", false, tag)
			"bk":
				ok("rec_bk_follows_a_bc_from_the_reserve", pending and int(m.get("from", -1)) == RESERVE, tag)
				pending = false
				var c: Dictionary = m.get("c", {})
				if c.get("a") == "item" and card.is_revive(int(c.i)) and rec_standing(last_bc, int(c.p)):
					# the scenario forces a revive on a standing mon to probe the engine's refusal: the card never offers it
					var offered := false
					for tg: Dictionary in card.item_targets(int(c.i)):
						offered = offered or int(tg.slot) == int(c.p)
					ok("rec_revive_on_a_standing_mon_is_not_offered", not offered, tag)
					continue
				ok("rec_bk_is_what_the_card_gives", rec_same(rec_answer(card, c), c), "%s recorded=%s card=%s" % [tag, JSON.stringify(c), JSON.stringify(rec_answer(card, c))])
			"bi":
				ok("rec_bi_has_item_and_verdict", m.get("i") is float and m.get("ok") is bool, tag)
			_:
				ok("rec_known_type", false, tag)
	# by shape: what the recording holds is what the card shows
	ok("rec_has_every_message_type", seen.has("bc") and seen.has("bk") and seen.has("bw") and seen.has("bi"), JSON.stringify(seen))
	ok("rec_has_a_refused_answer_coming_again", bad_bc >= 1, str(bad_bc))
	var c1 := ReserveCmd.new()
	c1.set_you(RESERVE)
	var act := rec_first(msgs, func(m: Dictionary) -> bool: return m.get("t") == "bc" and m.get("kind") == "action" and m.get("bad") != true)
	ok("rec_has_an_action_bc", not act.is_empty())
	if not act.is_empty():
		c1.apply(rec_event(act))
		var on := {}
		for mn: Dictionary in act.mons:
			if mn.get("field") == true:
				on = mn
		var live_foes := (act.foes as Array).filter(func(f: Dictionary) -> bool: return int(f.species) > 0 and int(f.hp) > 0).size()
		ok("rec_action_card_shows_the_recorded_moves_and_targets", c1.open and c1.kind == "action" and c1.moves().size() == (on.moves as Array).size() and c1.targets().size() == live_foes + 1, "%d moves, %d targets" % [c1.moves().size(), c1.targets().size()])
		ok("rec_action_card_bench_is_the_other_mon", c1.bench().size() == 1 and c1.bench()[0].slot != int(on.slot))
		ok("rec_two_foes_ask_for_a_target", c1.needs_target() == (live_foes >= 2))
		ok("rec_the_same_bc_again_changes_nothing_while_open", (func() -> bool:
			var st := c1.stage
			c1.apply(rec_event(act))
			return c1.open and c1.stage == st and c1.can_answer()).call())
		c1.answered = true
		c1.apply(rec_event(act)) # the answer was given, the same request comes again (the reserve rejoined): the card reopens
		ok("rec_the_same_bc_after_an_answer_reopens_the_card", c1.can_answer() and c1.stage == "action")
	var mon_bc := rec_first(msgs, func(m: Dictionary) -> bool: return m.get("t") == "bc" and m.get("kind") == "mon")
	ok("rec_has_a_mon_bc", not mon_bc.is_empty())
	if not mon_bc.is_empty():
		var c2 := ReserveCmd.new()
		c2.set_you(RESERVE)
		c2.apply(rec_event(mon_bc))
		var slot := int((c2.bench()[0] as Dictionary).slot)
		ok("rec_mon_card_answers_with_the_bare_slot", c2.kind == "mon" and c2.choose_switch(slot) == {"p": slot}, str(slot))
	var bad_bc_msg := rec_first(msgs, func(m: Dictionary) -> bool: return m.get("t") == "bc" and m.get("bad") == true)
	if not bad_bc_msg.is_empty():
		var c3 := ReserveCmd.new()
		c3.set_you(RESERVE)
		c3.apply(rec_event(bad_bc_msg))
		ok("rec_bad_bc_is_asked_again", c3.can_answer() and c3.bad)
	var item_bk := rec_first(msgs, func(m: Dictionary) -> bool: return m.get("t") == "bk" and (m.c as Dictionary).get("a") == "item")
	ok("rec_has_an_item_answer", not item_bk.is_empty())
	if not item_bk.is_empty():
		var c4 := ReserveCmd.new()
		c4.set_you(RESERVE)
		var prev := rec_first(msgs.filter(func(m: Dictionary) -> bool: return m.get("t") == "bc" and m.get("q") == item_bk.q and m.get("s") == item_bk.s), func(_m: Dictionary) -> bool: return true)
		c4.apply(rec_event(prev))
		ok("rec_item_card_has_the_bag", c4.bag_ok(), str(prev.get("items")))
		var want := {"a": "item", "i": int(item_bk.c.i), "p": int(item_bk.c.p)}
		ok("rec_item_answer_is_the_exact_bk", rec_same(rec_answer(c4, item_bk.c), want))
	var syn := {"t": "bc", "s": 0, "q": 9, "from": 0, "b": 0, "kind": "move", "to": 2,
		"mons": [mon(2, "PIKACHU", 41, [{"id": 85, "pp": 15}, {"id": 98, "pp": 30}], true), mon(5, "GEODUDE", 30, [{"id": 33, "pp": 35}])],
		"foes": [foe(1, "RATTATA", 22), foe(3, "", 0)], "ally": {"b": 2, "species": 1, "name": "BULBASAUR", "hp": 40, "max": 50}}
	var c5 := ReserveCmd.new()
	c5.set_you(RESERVE)
	c5.apply(syn)
	ok("syn_move_kind_answers_without_a_kind_key", c5.kind == "move" and c5.stage == "move" and c5.choose_move(1) == {"m": 1, "tg": 1})
	var c6 := ReserveCmd.new()
	c6.set_you(RESERVE)
	c6.apply(syn.merged({"kind": "action", "cant": true, "bad": true, "q": 10}, true))
	ok("syn_cant_greys_the_switch", c6.bad and c6.cant and not c6.bench()[0].ok and c6.choose_switch(5) == {}, "bad=%s cant=%s bench=%s" % [c6.bad, c6.cant, c6.bench()])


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


func tap(device: int, button: int) -> void:
	for pressed in [true, false]:
		var e := InputEventJoypadButton.new()
		e.device = device
		e.button_index = button
		e.pressed = pressed
		Input.parse_input_event(e)
	await process_frame
	await process_frame


func room_status(you: int, extra := {}) -> Dictionary:
	var tr := {"you": you, "seats": [{"state": "here", "name": "Ana"}, {"state": "here", "name": "Carl"}, {"state": "here"}]}
	tr.merge(extra.get("trio", {}), true)
	var st := {"in_room": true, "room": "AB12", "host": true, "partner": true, "trio": tr}
	if extra.has("rc"):
		st["rc"] = extra.rc
	return st


func start_main() -> Node:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	Lang.set_code("en")
	main.core = FakeCore.new()
	main.touch = true
	main._game_screen()
	await process_frame
	return main


func card_rows() -> void:
	var main = await start_main()
	var core: FakeCore = main.core
	var slot: Control = main.battle_link.pic.command_slot
	ok("no_card_without_a_request", slot.get_child_count() == 0 and not main.cmd_notice.visible)
	# the two others: the notice
	main._on_status(room_status(0, {"trio": {"choosing": 1}}))
	ok("others_see_x_is_choosing", main.cmd_notice.visible and main.cmd_notice.text == "Carl is choosing", main.cmd_notice.text)
	ok("others_have_no_card", slot.get_child_count() == 0)
	main._on_status(room_status(0, {"trio": {"hold": 1}}))
	ok("others_see_x_is_disconnected_the_battle_waits", main.cmd_notice.visible and main.cmd_notice.text == "Carl is disconnected: the battle waits", main.cmd_notice.text)
	main._on_status(room_status(0))
	ok("the_notice_goes_when_the_wait_ends", not main.cmd_notice.visible)
	# the reserve: the card
	var rc := bc("action")
	main._on_status(room_status(2, {"rc": rc}))
	await process_frame
	await process_frame
	ok("card_opens_in_the_command_slot", slot.get_child_count() == 1 and find_named(slot, "cmd_box", []).size() == 1)
	ok("the_picture_is_shown_for_the_reserve", main.battle_link.pic.visible)
	ok("the_slot_got_room", main.battle_link.pic._slot_h > 0.0)
	var all := texts(slot, [])
	ok("moves_with_type_and_pp", all.any(func(t): return t.contains("Thunderbolt") and t.contains("Electric") and t.contains("PP 15")), str(all))
	ok("switch_to_the_other_mon", find_named(slot, "cmd_switch_5", []).size() == 1 and all.any(func(t): return t.contains("Switch to GEODUDE")), str(all))
	var bag: Button = find_named(slot, "cmd_bag", [])[0]
	var run: Button = find_named(slot, "cmd_run", [])[0]
	ok("bag_and_run_are_greyed_where_the_game_cannot_use_items", bag.disabled and run.disabled)
	ok("a_spent_move_is_greyed", (find_named(slot, "cmd_move_1", [])[0] as Button).disabled and not (find_named(slot, "cmd_move_0", [])[0] as Button).disabled)
	ok("info_buttons_for_the_card_the_bag_and_run", find_named(slot, "info_button", []).size() == 3)
	ok("no_inline_explanation", not all.any(func(t): return t.length() > 60), str(all))
	var mb: Button = find_named(slot, "cmd_move_0", [])[0]
	ok("buttons_are_touch_sized_and_focusable", mb.custom_minimum_size.y >= 44.0 and mb.focus_mode == Control.FOCUS_ALL)
	# the ⓘ of the greyed bag says why
	var ib: Button = find_named(bag.get_parent(), "info_button", [])[0]
	ok("bag_info_says_the_game_cannot_use_items", ib.tooltip_text == "The fighter's game cannot use items in a battle like this one.", ib.tooltip_text)
	# touch: the move asks the target, no bk yet
	mb.pressed.emit()
	await process_frame
	ok("touch_move_goes_to_the_target_stage_and_sends_nothing", find_named(slot, "cmd_target_1", []).size() == 1 and find_named(slot, "cmd_target_2", []).size() == 1 and not core.lua.any(func(l): return l.contains("reserve_choose")))
	(find_named(slot, "cmd_back", [])[0] as Button).pressed.emit()
	await process_frame
	ok("touch_back_returns_to_the_moves", find_named(slot, "cmd_move_0", []).size() == 1 and find_named(slot, "cmd_target_1", []).is_empty())
	(find_named(slot, "cmd_move_0", [])[0] as Button).pressed.emit()
	await process_frame
	(find_named(slot, "cmd_target_3", [])[0] as Button).pressed.emit()
	ok("touch_target_sends_the_exact_bk", core.lua.back() == "coop.reserve_choose({ a = \"move\", m = 0, tg = 3 })", str(core.lua))
	await process_frame
	ok("the_card_leaves_once_answered", slot.get_child_count() == 0)
	# the answer cleared the request: the status line has no rc
	main._on_status(room_status(2))
	ok("status_without_rc_keeps_it_closed", not main.reserve_cmd.open)
	# switch
	main._on_status(room_status(2, {"rc": bc("action", 2)}))
	await process_frame
	(find_named(slot, "cmd_switch_5", [])[0] as Button).pressed.emit()
	ok("touch_switch_sends_the_exact_bk", core.lua.back() == "coop.reserve_choose({ a = \"switch\", p = 5 })", str(core.lua.back()))
	# the mon choice
	main._on_status(room_status(2, {"rc": bc("mon", 3, {"mons": [mon(2, "PIKACHU", 0, [], true), mon(5, "GEODUDE", 30, [{"id": 33, "pp": 35}])]})}))
	await process_frame
	ok("mon_card_has_no_moves_bag_or_run", find_named(slot, "cmd_move_0", []).is_empty() and find_named(slot, "cmd_bag", []).is_empty() and find_named(slot, "cmd_switch_5", []).size() == 1)
	(find_named(slot, "cmd_switch_5", [])[0] as Button).pressed.emit()
	ok("touch_mon_sends_the_exact_bk", core.lua.back() == "coop.reserve_choose({ p = 5 })", str(core.lua.back()))
	# the bag, where the fighter's game can use items: the list, the Pokemon, the exact bk
	main._on_status(room_status(2, {"rc": bc("action", 5, {"can_items": true, "items": [{"i": 13, "n": 3}, {"i": 75, "n": 1}]})}))
	await process_frame
	var bag2: Button = find_named(slot, "cmd_bag", [])[0]
	ok("bag_is_pressable_with_can_items", not bag2.disabled and (find_named(bag2.get_parent(), "info_button", [])[0] as Button).tooltip_text.begins_with("Use an item"))
	bag2.pressed.emit()
	await process_frame
	var items_texts := texts(slot, [])
	ok("bag_card_lists_the_items_with_counts", find_named(slot, "cmd_item_13", []).size() == 1 and find_named(slot, "cmd_item_75", []).size() == 1 and items_texts.any(func(t): return t.contains("Potion") and t.contains("x3")), str(items_texts))
	ok("bag_card_has_no_moves", find_named(slot, "cmd_move_0", []).is_empty() and find_named(slot, "cmd_back", []).size() == 1 and not core.lua.back().contains("\"item\""))
	(find_named(slot, "cmd_item_13", [])[0] as Button).pressed.emit()
	await process_frame
	ok("item_card_lists_the_two_pokemon", find_named(slot, "cmd_item_mon_2", []).size() == 1 and find_named(slot, "cmd_item_mon_5", []).size() == 1 and texts(slot, []).any(func(t): return t.contains("GEODUDE")))
	(find_named(slot, "cmd_back", [])[0] as Button).pressed.emit()
	await process_frame
	ok("touch_back_returns_to_the_bag", find_named(slot, "cmd_item_13", []).size() == 1)
	(find_named(slot, "cmd_item_13", [])[0] as Button).pressed.emit()
	await process_frame
	(find_named(slot, "cmd_item_mon_5", [])[0] as Button).pressed.emit()
	ok("touch_item_sends_the_exact_bk", core.lua.back() == "coop.reserve_choose({ a = \"item\", i = 13, p = 5 })", str(core.lua.back()))
	await process_frame
	ok("the_card_leaves_once_the_item_is_sent", slot.get_child_count() == 0)
	# a Revive: listed with a fainted lent Pokemon, and its card offers only that one
	main._on_status(room_status(2, {"rc": bc("action", 6, {"can_items": true, "items": [{"i": 13, "n": 1}, {"i": 24, "n": 2}], "mons": [mon(2, "PIKACHU", 41, [{"id": 85, "pp": 15}], true), mon(5, "GEODUDE", 0, [])]})}))
	await process_frame
	(find_named(slot, "cmd_bag", [])[0] as Button).pressed.emit()
	await process_frame
	ok("bag_lists_a_revive_with_a_fainted_pokemon", find_named(slot, "cmd_item_24", []).size() == 1 and texts(slot, []).any(func(t): return t.contains("Revive") and t.contains("x2")))
	(find_named(slot, "cmd_item_24", [])[0] as Button).pressed.emit()
	await process_frame
	ok("revive_card_lists_only_the_fainted_one", find_named(slot, "cmd_item_mon_5", []).size() == 1 and find_named(slot, "cmd_item_mon_2", []).is_empty())
	(find_named(slot, "cmd_item_mon_5", [])[0] as Button).pressed.emit()
	ok("touch_revive_sends_the_exact_bk", core.lua.back() == "coop.reserve_choose({ a = \"item\", i = 24, p = 5 })", str(core.lua.back()))
	await process_frame
	# a status tick with the same request does not rebuild the card (the pad would lose its focus)
	main._on_status(room_status(2, {"rc": bc("action", 4)}))
	await process_frame
	var first: Node = find_named(slot, "cmd_move_0", [])[0]
	main._on_status(room_status(2, {"rc": bc("action", 4)}))
	await process_frame
	ok("a_repeated_status_keeps_the_same_nodes", find_named(slot, "cmd_move_0", [])[0] == first)
	# the card reopens on a re-sent bc after an answer
	(first as Button).pressed.emit()
	await process_frame
	(find_named(slot, "cmd_target_1", [])[0] as Button).pressed.emit()
	await process_frame
	ok("answered_and_closed", slot.get_child_count() == 0)
	main._on_status(room_status(2, {"rc": bc("action", 4)}))
	await process_frame
	ok("card_reopens_on_a_re_sent_bc", slot.get_child_count() == 1 and find_named(slot, "cmd_move_0", []).size() == 1)
	# the pad
	var g: Gamepad = main.gamepad
	g.add_device(FAKE_PAD, "Test pad", "guid-one", false)
	g.sync_ui_buttons()
	g.in_use = true
	main._on_status(room_status(2, {"rc": bc("action", 5)}))
	await process_frame
	await process_frame
	var holder: Control = root.gui_get_focus_owner()
	ok("pad_focus_starts_on_the_first_move", holder != null and holder.name == "cmd_move_0", str(holder))
	var accept := int(g.bindings_for(g.active_guid())["A"].split(":")[1])
	var back := int(g.bindings_for(g.active_guid())["B"].split(":")[1])
	var before := core.lua.size()
	await tap(FAKE_PAD, accept)
	ok("pad_accept_on_a_move_goes_to_the_target_stage", find_named(slot, "cmd_target_1", []).size() == 1 and core.lua.size() == before, str(core.lua.slice(before)))
	holder = root.gui_get_focus_owner()
	ok("pad_focus_is_on_a_target", holder != null and String(holder.name).begins_with("cmd_target_"), str(holder))
	await tap(FAKE_PAD, back)
	ok("pad_back_leaves_the_target_stage", find_named(slot, "cmd_move_0", []).size() == 1 and find_named(slot, "cmd_target_1", []).is_empty() and core.lua.size() == before)
	await tap(FAKE_PAD, accept)
	await tap(FAKE_PAD, accept)
	ok("pad_accept_on_a_target_sends_the_exact_bk", core.lua.back() == "coop.reserve_choose({ a = \"move\", m = 0, tg = 1 })", str(core.lua.slice(before)))
	# the card closes when the request is gone
	main._on_status(room_status(2, {"rc": bc("action", 6)}))
	await process_frame
	main._on_status(room_status(2))
	await process_frame
	ok("the_card_closes_when_the_request_is_gone", slot.get_child_count() == 0 and main.battle_link.pic._slot_h == 0.0)
	var sent := core.lua.filter(func(l): return l.contains("reserve_choose"))
	ok("only_the_four_bk_shapes_are_ever_sent", sent.size() >= 4 and sent.all(func(l): return (l.contains("a = \"item\", i = ") or l.contains("a = \"move\"") or l.contains("a = \"switch\"") or l.contains("{ p = "))), str(sent))
	# the face-button labels follow the setting (the card has no inline hint: the hints type is the same one the pick uses)
	main.queue_free()


# ---- the room card --------------------------------------------------------------------------------------------------------------
func room_rows() -> void:
	var main = await start_main()
	var core: FakeCore = main.core
	var asked: Array = []
	var splits: Array = []
	main.trio_go_on_asked.connect(func(s): asked.append(s))
	main.trio_split_changed.connect(func(on): splits.append(on))
	main._on_status(room_status(0, {"trio": {"hold": 2, "seats": [{"state": "here", "name": "Ana"}, {"state": "here", "name": "Carl"}, {"state": "away"}]}}))
	var card := TrioCard.build(main.trio_room, main._trio_go_on, main._trio_split)
	root.add_child(card)
	var go: Array = find_named(card, "trio_go_on", [])
	ok("go_on_button_shows_for_the_dropped_reserve", go.size() == 1 and (go[0] as Button).text == "Go on without Player 3", str(texts(card, [])))
	(go[0] as Button).pressed.emit()
	ok("go_on_reaches_lua_as_reserve_go_on", core.lua.has("coop.reserve_go_on(2)") and asked == [2], str(core.lua))
	var sp: CheckButton = find_named(card, "trio_split", [])[0]
	sp.button_pressed = true
	ok("split_on_sets_the_free_mode_rule_in_lua", core.lua.any(func(l): return l.begins_with("coop.client:set_rule(\"free_mode\", true)")) and splits == [true], str(core.lua))
	ok("split_on_is_in_the_settings", main.settings.values.get("free_mode") == true)
	sp.button_pressed = false
	ok("split_off_sets_it_back", core.lua.back() == "coop.client:set_rule(\"free_mode\", false)" and main.settings.values.get("free_mode") == false, str(core.lua.back()))
	main.settings_view = {"guest": true}
	core.lua.clear()
	sp.button_pressed = true
	ok("a_guest_asks_the_host_instead", core.lua == ["coop.client:request_rule(\"free_mode\", true)"], str(core.lua))
	ok("the_pad_and_touch_can_reach_both_controls", (go[0] as Button).focus_mode == Control.FOCUS_ALL and sp.focus_mode == Control.FOCUS_ALL)
	card.queue_free()
	main.queue_free()


# ---- the five languages ---------------------------------------------------------------------------------------------------------
func hs() -> Dictionary:
	return {"move": func(_s): pass, "target": func(_b): pass, "switch": func(_p): pass, "back": func(): pass, "bag": func(): pass, "item": func(_i): pass, "item_mon": func(_p): pass}


func lang_rows() -> void:
	var c := ReserveCmd.new()
	c.set_you(0)
	c.apply(bc("action", 1, {"bad": true}))
	var tgt := ReserveCmd.new()
	tgt.apply(bc("action"))
	tgt.choose_move(0)
	var bagc := ReserveCmd.new()
	bagc.apply(bc("action", 1, {"can_items": true, "items": [{"i": 13, "n": 2}]}))
	var bagg := ReserveCmd.new()
	bagg.apply(bc("action", 1, {"can_items": true, "items": [{"i": 13, "n": 2}]}))
	bagg.open_bag()
	var bagm := ReserveCmd.new()
	bagm.apply(bc("action", 1, {"can_items": true, "items": [{"i": 13, "n": 2}]}))
	bagm.open_bag()
	bagm.choose_item(13)
	var keys := ["%s commands", "Command", "That was refused. Choose again.", "Target", "%s (ally)", "Lv %d", "Command card", "Switch to %s", "Bag",
		"The fighter's game cannot use items in a battle like this one.", "Use an item from your own bag on one of the two Pokémon. It leaves your bag only when their game confirms it was used.", "%s x%d", "Use it on", "Nothing in your bag can be used in battle.", "Item %d", "Run", "A reserve cannot run from a battle.", "Move %d", "%s is choosing", "%s is disconnected: the battle waits", "Back", "Foe", "Player %d"]
	for code in Lang.CODES.slice(1):
		Lang.set_code(code)
		Lang.missing.clear()
		var card := CommandCard.build(c, hs())
		var tc := CommandCard.build(tgt, hs())
		var t := texts(card, [])
		t.append_array(texts(tc, []))
		for bc2: ReserveCmd in [bagc, bagg, bagm]:
			var bcard := CommandCard.build(bc2, hs())
			t.append_array(texts(bcard, []))
			bcard.free()
		for id in [13, 22, 21, 20, 19, 26, 27, 28, 29, 14, 15, 16, 17, 18, 23, 75, 76, 77, 78, 79, 74, 73]:
			t.append(MoveData.item_name(id))
		c.set_name(1, "")
		c.apply({"t": "bw", "who": 1, "why": "choosing"})
		var l1 := c.notice()
		c.apply({"t": "bw", "who": 1, "why": "away"})
		var l2 := c.notice()
		for ty in range(18):
			t.append(MoveData.type_word(ty))
		ok("card_in_%s_has_no_gap" % code, Lang.missing.is_empty(), str(Lang.missing.keys()))
		var words: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://lang/same.json"))
		var allowed: Array = words.all + words.get(code, []) # identical to English on purpose
		var same: Array = keys.filter(func(k): return Lang.t(k) == k and k not in allowed and not (code == "de" and k == "Item %d"))
		ok("keys_in_%s_are_translated" % code, same.is_empty(), str(same))
		ok("card_texts_in_%s_carry_no_english_line" % code, not t.any(func(x): return x.contains("refused") or x.contains("Switch to") or x.contains("cannot use items") or x.contains("Use it on") or x.contains("cannot run")), str(t))
		ok("lines_in_%s_name_the_seat_in_the_language" % code, l1 == Lang.t("%s is choosing") % Lang.t("Player %d") % 2 or l1 == Lang.t("%s is choosing") % (Lang.t("Player %d") % 2), l1)
		ok("waiting_line_in_%s_is_not_english" % code, not l2.contains("disconnected: the battle waits") and l2.contains(str(2)), l2)
		card.free()
		tc.free()
	Lang.set_code("en")
