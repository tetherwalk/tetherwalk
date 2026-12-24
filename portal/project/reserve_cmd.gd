# SPDX-License-Identifier: GPL-3.0-or-later

## The state of the reserve's command card (command_card.gd). Pure data, no nodes: the checks drive it with the trio-battle messages and
## read it back, as trio_pick.gd and trio_room.gd do. The reserve of a trio battle commands the beaten fighter's Pokemon from here; the
## fighter's game does the rest (lib/reserve.lua M.check).
## 
## THE EVENTS (apply folds them; "t" names the message; the payloads are the ones Lua emits, docs/protocol.md bc / bw):
##   bc  {from, q, kind, b, mons, foes, ally, cant, bad}   a request addressed to this reserve. `kind` is "action" (fight or switch),
##                                                         "move" (which move, after the action was answered) or "mon" (which Pokemon comes in).
##                                                         `items` ({i, n} per item the reserve's bag holds that a battle can use) and `can_items`
##                                                         (the fighter's game has the native item path; false: the bag stays greyed) come with an action.
##                                                         `mons` are the reserve's two Pokemon {slot, species, name, hp, max, lvl, moves:[{id, pp}], field},
##                                                         `field` marks the one on the field (its moves are the ones to pick); `foes` the two foe
##                                                         battlers {b, species, name, hp, max}; `ally` the fighter beside it; `cant` the switch is
##                                                         refused (trapped); `bad` why the last answer was refused (the same request comes again).
##                                                         A request with the same from/q/kind as the open one changes nothing (the status line repeats
##                                                         it); a new one reopens the card at its first stage.
##   bw  {who, why}                                        the "battle waits" line for the others: why is "choosing", "slow" or "away"; `who` is "" when it ends.
##   bx / end                                              the request is gone: the card closes.
## 
## THE ANSWERS (the `c` of a `bk {s, q, c}`; the portal hands it to coop.reserve_choose):
##   action  {a = "move", m = move slot 0-3, tg = target battler 0-3}  or  {a = "switch", p = party slot}
##   action  {a = "item", i = item id, p = party slot of the Pokemon that takes it}   (the reserve's own bag; only when `items` is true)
##   move    {m, tg}                                                   mon     {p}
## The target is asked only in a double battle with two foes standing; with one it is that foe's battler (the Lua side would default to the
## first foe standing, but the card says it).
extends RefCounted

const Lang := preload("res://lang.gd")

const SEATS := 3
const STAGE_NONE := ""
const STAGE_ACTION := "action" # moves, the switch and the bag; Run is greyed
const STAGE_MOVE := "move"
const STAGE_TARGET := "target"
const STAGE_MON := "mon"
const STAGE_ITEMS := "items" # the bag: which item
const STAGE_ITEM_MON := "itemmon" # which of the two Pokemon takes it

var open := false
var rev := 0 # bumped on every change: the card rebuilds only when it moved
var you := -1
var from := -1
var q := 0
var kind := ""
var b := 0
var mons: Array = []
var foes: Array = []
var ally: Dictionary = {}
var cant := false
var can_items := false
var items: Array = []
var pending_item := -1 # the item waiting for its Pokemon
var bad := false
var stage := STAGE_NONE
var pending_move := -1 # the move slot waiting for its target
var answered := false # the answer went out; the card waits for the battle to go on
var names: Array = ["", "", ""]
var wait_who := -1 # the seat the others wait for ("choosing" / "away"), -1 none
var wait_why := ""


func _init() -> void:
	reset()


func reset() -> void:
	open = false
	from = -1
	q = 0
	kind = ""
	b = 0
	mons = []
	foes = []
	ally = {}
	cant = false
	can_items = false
	items = []
	pending_item = -1
	bad = false
	stage = STAGE_NONE
	pending_move = -1
	answered = false
	rev += 1
	# you, names and the wait line belong to the room


## The room was left (Quit to menu, or the client gave it up): nobody waits for an answer any more, and the next game starts clean
func left() -> void:
	reset()
	_wait(-1, "")


func set_you(seat: int) -> void:
	you = seat if seat >= 0 and seat < SEATS else -1


func set_name(seat: int, n: String) -> void:
	if seat >= 0 and seat < SEATS:
		names[seat] = n.strip_edges().left(24)


func name_of(seat: int) -> String:
	if seat < 0 or seat >= SEATS:
		return ""
	return names[seat] if names[seat] != "" else Lang.t("Player %d") % (seat + 1)


static func _seat_of(v: Variant) -> int:
	if v is int or v is float:
		var n := int(v)
		return n if n >= 0 and n < SEATS else -1
	return -1


static func _flag(v: Variant) -> bool:
	return v == true or (v is String and v != "" and v != "false")


static func _dicts(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		for e: Variant in v:
			if e is Dictionary:
				out.append(e)
	return out


func apply(ev: Dictionary) -> void:
	match str(ev.get("t", "")):
		"bc":
			_open(ev)
		"bw":
			_wait(ev.get("who"), str(ev.get("why", "")))
		"bx", "end":
			if open:
				reset()


func _open(ev: Dictionary) -> void:
	var k := str(ev.get("kind", ""))
	if k not in [STAGE_ACTION, STAGE_MOVE, STAGE_MON]:
		return
	var f := _seat_of(ev.get("from"))
	var n := int(ev.get("q", 0))
	if open and not answered and f == from and n == q and k == kind and _flag(ev.get("bad")) == bad:
		return # the status line repeats the request it already showed
	reset()
	open = true
	from = f
	q = n
	kind = k
	b = int(ev.get("b", 0))
	mons = _dicts(ev.get("mons"))
	foes = _dicts(ev.get("foes"))
	var a: Variant = ev.get("ally")
	ally = a if a is Dictionary else {}
	cant = ev.get("cant", false) == true
	can_items = ev.get("can_items", false) == true
	items = _dicts(ev.get("items"))
	bad = _flag(ev.get("bad"))
	stage = STAGE_ACTION if k == STAGE_ACTION else k
	rev += 1


func _wait(who: Variant, why: String) -> void:
	var s := _seat_of(who)
	var w := -1
	var y := ""
	if s >= 0 and why in ["choosing", "slow", "away"]:
		w = s
		y = why
	if w != wait_who or y != wait_why:
		wait_who = w
		wait_why = y
		rev += 1


## The status line: `rc` is the request the reserve has to answer (nil when none: the card closes); `trio` carries the line the others show
## (choosing = the seat, hold = the dropped reserve a battle waits for).
func take_status(st: Dictionary) -> void:
	if st.get("in_room", true) == false:
		if st.get("reconnecting", false) != true and (open or wait_who >= 0): # a cut it is getting over keeps the card
			left()
		return
	var rc: Variant = st.get("rc")
	if rc is Dictionary:
		var ev: Dictionary = (rc as Dictionary).duplicate()
		ev["t"] = "bc"
		_open(ev)
	elif open:
		reset()
	var tr: Variant = st.get("trio")
	if tr is Dictionary:
		var ch := _seat_of(tr.get("choosing"))
		var hold := _seat_of(tr.get("hold"))
		if ch >= 0:
			_wait(ch, "choosing")
		elif hold >= 0:
			_wait(hold, "slow" if tr.get("slow", false) == true else "away")
		else:
			_wait(-1, "")
	else: # no `trio` once the room is gone: nobody is waited for
		_wait(-1, "")


## The line the other two portals show: "Carl is choosing" or "Carl is disconnected: the battle waits". Empty for the one choosing
## (it has the card) and when nothing is waited for.
func notice() -> String:
	if wait_who < 0 or wait_who == you:
		return ""
	if wait_why == "choosing":
		return Lang.t("%s is choosing") % name_of(wait_who)
	if wait_why == "slow":
		return Lang.t("%s has not answered for a minute. To go on without them, open the menu and choose Room") % name_of(wait_who)
	return Lang.t("%s is disconnected: the battle waits") % name_of(wait_who)


# ---- what the card lists ---------------------------------------------------------------------------------------------------------

## The reserve's Pokemon on the field: its moves are the ones to pick
func field_mon() -> Dictionary:
	for m: Dictionary in mons:
		if m.get("field", false) == true:
			return m
	return mons[0] if not mons.is_empty() else {}


## The other Pokemon: a switch (action) or the one to send in (mon). `ok` says it can come in.
func bench() -> Array:
	var out: Array = []
	var on := field_mon()
	for m: Dictionary in mons:
		if m == on and kind != STAGE_MON:
			continue
		if m.get("field", false) == true:
			continue
		var usable := int(m.get("hp", 0)) > 0 and int(m.get("species", 0)) > 0 and not (kind == STAGE_ACTION and cant)
		out.append({"slot": int(m.get("slot", -1)), "name": str(m.get("name", "")), "lvl": int(m.get("lvl", 0)), "hp": int(m.get("hp", 0)), "max": int(m.get("max", 0)), "ok": usable})
	return out


## The moves of the Pokemon on the field: [{m: slot 0-3, id, pp, ok}]
func moves() -> Array:
	var out: Array = []
	var i := 0
	var mv: Variant = field_mon().get("moves", [])
	if mv is Array:
		for e: Variant in mv:
			if e is Dictionary and i < 4:
				out.append({"m": i, "id": int(e.get("id", 0)), "pp": int(e.get("pp", 0)), "ok": int(e.get("pp", 0)) > 0 and int(e.get("id", 0)) > 0})
				i += 1
	return out


static func _standing(d: Dictionary) -> bool:
	return int(d.get("species", 0)) > 0 and int(d.get("hp", 0)) > 0


func standing_foes() -> Array:
	return foes.filter(func(d: Dictionary) -> bool: return _standing(d))


## The targets of the target stage: the foes standing, then the ally
func targets() -> Array:
	var out: Array = []
	for d: Dictionary in standing_foes():
		out.append({"b": int(d.get("b", 1)), "name": str(d.get("name", "")), "hp": int(d.get("hp", 0)), "max": int(d.get("max", 0)), "ally": false})
	if _standing(ally):
		out.append({"b": int(ally.get("b", b ^ 2)), "name": str(ally.get("name", "")), "hp": int(ally.get("hp", 0)), "max": int(ally.get("max", 0)), "ally": true})
	return out


func needs_target() -> bool:
	return standing_foes().size() >= 2


func can_answer() -> bool:
	return open and not answered


## The bag opens from the action card when the fighter's game can use items (the Lua side says so: `can_items`)
func bag_ok() -> bool:
	return can_answer() and kind == STAGE_ACTION and can_items


## Revive and Max Revive (lua/lib/reserve.lua REVIVES): they take a fainted Pokemon, every other item one that stands
func is_revive(id: int) -> bool:
	return id == 24 or id == 25


## The items the bag lists: [{i, n}] with at least one left (a revive only while one of the two lent Pokemon is fainted)
func bag() -> Array:
	var out: Array = []
	for e: Dictionary in items:
		if int(e.get("n", 0)) > 0 and int(e.get("i", 0)) > 0 and not item_targets(int(e.i)).is_empty():
			out.append({"i": int(e.i), "n": int(e.n)})
	return out


## The Pokemon that may take an item (the one pending when none is named): the reserve's two that stand, or for a revive its fainted ones
func item_targets(id: int = -2) -> Array:
	var out: Array = []
	var down := is_revive(pending_item if id == -2 else id)
	for m: Dictionary in mons:
		if (int(m.get("hp", 0)) > 0) != down and int(m.get("species", 0)) > 0:
			out.append({"slot": int(m.get("slot", -1)), "name": str(m.get("name", "")), "lvl": int(m.get("lvl", 0)), "hp": int(m.get("hp", 0)), "max": int(m.get("max", 0))})
	return out


func open_bag() -> bool:
	if not bag_ok() or stage != STAGE_ACTION:
		return false
	stage = STAGE_ITEMS
	rev += 1
	return true


## Pressing an item: on to the Pokemon that takes it
func choose_item(id: int) -> bool:
	if not bag_ok() or stage != STAGE_ITEMS:
		return false
	for e: Dictionary in bag():
		if e.i == id:
			pending_item = id
			stage = STAGE_ITEM_MON
			rev += 1
			return true
	return false


## Pressing the Pokemon: the answer ({} when not allowed)
func choose_item_mon(party_slot: int) -> Dictionary:
	if not bag_ok() or stage != STAGE_ITEM_MON or pending_item < 0:
		return {}
	for m: Dictionary in item_targets():
		if m.slot == party_slot:
			var id := pending_item
			pending_item = -1
			return _send({"a": "item", "i": id, "p": party_slot})
	return {}


# ---- the answers -----------------------------------------------------------------------------------------------------------------

## Pressing a move. Returns the answer ({} when it goes on to the target stage or is not allowed).
func choose_move(slot: int) -> Dictionary:
	if not can_answer() or stage not in [STAGE_ACTION, STAGE_MOVE]:
		return {}
	var ok := false
	for m: Dictionary in moves():
		ok = ok or (m.m == slot and m.ok)
	if not ok:
		return {}
	if needs_target():
		pending_move = slot
		stage = STAGE_TARGET
		rev += 1
		return {}
	var fs := standing_foes()
	var tg := int(fs[0].get("b", 1)) if not fs.is_empty() else 1
	return _send(_move_answer(slot, tg))


func choose_target(battler: int) -> Dictionary:
	if not can_answer() or stage != STAGE_TARGET or pending_move < 0:
		return {}
	var ok := false
	for t: Dictionary in targets():
		ok = ok or t.b == battler
	if not ok:
		return {}
	var slot := pending_move
	return _send(_move_answer(slot, battler))


func choose_switch(party_slot: int) -> Dictionary:
	if not can_answer() or stage not in [STAGE_ACTION, STAGE_MON]:
		return {}
	var ok := false
	for m: Dictionary in bench():
		ok = ok or (m.slot == party_slot and m.ok)
	if not ok:
		return {}
	return _send({"a": "switch", "p": party_slot} if kind == STAGE_ACTION else {"p": party_slot})


func _move_answer(slot: int, tg: int) -> Dictionary:
	if kind == STAGE_ACTION:
		return {"a": "move", "m": slot, "tg": tg}
	return {"m": slot, "tg": tg}


func _send(c: Dictionary) -> Dictionary:
	answered = true
	pending_move = -1
	rev += 1
	return c


## The back button: from the target stage to the moves, from the item's Pokemon to the bag, from the bag to the action card. True when it
## was used (the card has nothing else to go back to).
func back() -> bool:
	if open and not answered and stage == STAGE_ITEM_MON:
		stage = STAGE_ITEMS
		pending_item = -1
		rev += 1
		return true
	if open and not answered and stage == STAGE_ITEMS:
		stage = STAGE_ACTION
		rev += 1
		return true
	if open and not answered and stage == STAGE_TARGET:
		stage = STAGE_ACTION if kind == STAGE_ACTION else STAGE_MOVE
		pending_move = -1
		rev += 1
		return true
	return false
