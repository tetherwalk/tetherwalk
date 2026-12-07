# SPDX-License-Identifier: GPL-3.0-or-later

## The state of the X-order pick card of a trio battle (pick_card.gd). Pure data, no nodes: the checks drive it with events and
## read it back, exactly as trio_room.gd does for the room card. The Lua side of the pick is not built yet; the contract it has to
## emit is in, and every event below is one of the pick messages of docs/protocol.md (all on `echo`, so
## every seat, the sender included, folds the same messages in the order the relay took them).
## 
## The rules: the first player to press X fights first, the second fights second, the third is the reserve; nothing starts until
## the third presses; Circle (the controller setting's back button) gives your place back; there is no time limit.
## 
## THE EVENTS (apply folds them; "t" names the message):
##   bq  {s, kind, a, b, hold:[seat..]}   `s` (the challenged player) opens the pick. `kind` is "trainer" | "wild"; `a`, `b` the foe ids (never shown:
##                                         the foe is "?" until the game's own VS screen). `hold` lists the seats whose script already waits for
##                                         the pick; a seat not in it is busy (a text box, a menu, a cutscene) and cannot press yet: "Waiting for <name>".
##                                         A second `bq` from the same seat while open only refreshes `hold` (a busy player became ready).
##   bj  {s}                              seat `s` joins the queue: it takes the next place (0 first, 1 second, 2 reserve). Ignored when it is
##                                         already queued, the queue is full, the pick is not open or the message is not from a known seat.
##   bl  {s}                              seat `s` leaves the queue (Circle): the ones behind it move up one place. Ignored once the order is fixed.
##   bg  {s, f:[first, second], r}        the challenged player fixes the order (all three queued). Authoritative: it replaces the local queue.
##                                         The card locks and hands off to the game's VS screen.
##   vs  {}                               the game's native VS screen is up (the foe is revealed there): the card closes. Sent by the Lua side.
##   bx  {s, why}                         cancel: the card closes, `why` is kept for a notice.
##   br  {s, won}                         the result for a challenged player who sat out: the card closes (if still open) and `result` is set.
## 
## The own seat (`you`) is not in the messages: main.gd copies it from the room state (set_you), as the relay's `trio` snapshot tells it.
extends RefCounted

const Lang := preload("res://lang.gd")

const SEATS := 3
const CLOSED := "closed"
const OPEN := "open"
const REVEAL := "reveal"

var phase := CLOSED
var you := -1
var challenged := -1 # the seat that opened the pick (its script runs the battle)
var kind := ""
var queue: Array = [] # seats in the order they pressed: [first, second, reserve]
var hold: Array = [] # seats whose script waits for the pick (the others are busy)
var names: Array = ["", "", ""]
var cancel_why := ""
var result := {} # {won: bool} after `br`
var bg_sent := false # the challenged player's own bg went out (no second one)


func _init() -> void:
	reset()


func reset() -> void:
	phase = CLOSED
	challenged = -1
	kind = ""
	queue = []
	hold = []
	cancel_why = ""
	result = {}
	bg_sent = false
	# you and names belong to the room, not to one pick


func set_you(seat: int) -> void:
	you = seat if seat >= 0 and seat < SEATS else -1


func set_name(seat: int, n: String) -> void:
	if seat >= 0 and seat < SEATS:
		names[seat] = n.strip_edges().left(24)


static func _seat_of(v: Variant) -> int:
	if v is int or v is float:
		var n := int(v)
		return n if n >= 0 and n < SEATS else -1
	return -1


func is_open() -> bool:
	return phase == OPEN


## The card is up while the pick is open or locked on its way to the VS screen
func is_active() -> bool:
	return phase != CLOSED


func apply(ev: Dictionary) -> void:
	match str(ev.get("t", "")):
		"bq":
			var s := _seat_of(ev.get("s"))
			if s < 0:
				return
			if phase == OPEN and s == challenged:
				hold = _seat_list(ev.get("hold"))
				return
			reset()
			phase = OPEN
			challenged = s
			kind = str(ev.get("kind", ""))
			hold = _seat_list(ev.get("hold"))
		"bj":
			var s := _seat_of(ev.get("s"))
			if phase == OPEN and s >= 0 and not queue.has(s) and queue.size() < SEATS:
				queue.append(s)
		"bl":
			var s := _seat_of(ev.get("s"))
			if phase == OPEN and queue.has(s):
				queue.erase(s)
		"bg":
			if phase != OPEN or _seat_of(ev.get("s")) != challenged:
				return
			var f: Variant = ev.get("f")
			var r := _seat_of(ev.get("r"))
			if not (f is Array) or f.size() != 2 or r < 0:
				return
			var a := _seat_of(f[0])
			var b := _seat_of(f[1])
			if a < 0 or b < 0 or a == b or a == r or b == r:
				return
			queue = [a, b, r]
			phase = REVEAL
		"vs":
			if phase != CLOSED:
				reset()
		"bx":
			if phase != CLOSED:
				var why := str(ev.get("why", ""))
				reset()
				cancel_why = why
		"br":
			var won: bool = ev.get("won", false) == true
			reset()
			result = {"won": won}


static func _seat_list(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		for x: Variant in v:
			var s := _seat_of(x)
			if s >= 0 and not out.has(s):
				out.append(s)
	return out


## The status line's `pick` snapshot: {you, phase:"open"|"reveal", challenged, kind, queue:[seats], hold:[seats], names:[..]}. Absent: no pick.
## The snapshot replaces what was known (a portal that reconnects mid-pick gets the card back).
func take_status(st: Dictionary) -> void:
	var sn: Variant = st.get("pick")
	if not (sn is Dictionary) or not st.get("in_room", true):
		reset()
		return
	var p := str(sn.get("phase", ""))
	var c := _seat_of(sn.get("challenged"))
	if p not in [OPEN, REVEAL] or c < 0:
		reset()
		return
	var keep_sent := bg_sent and challenged == c
	reset()
	bg_sent = keep_sent
	phase = p
	challenged = c
	kind = str(sn.get("kind", ""))
	hold = _seat_list(sn.get("hold"))
	for s: int in _seat_list(sn.get("queue")):
		if queue.size() < SEATS:
			queue.append(s)
	var n: Variant = sn.get("names")
	if n is Array:
		for i in mini(SEATS, n.size()):
			set_name(i, str(n[i]))


# ---- reading it back -----------------------------------------------------------------------------------------------------------
func name_of(seat: int) -> String:
	if seat < 0 or seat >= SEATS:
		return ""
	return names[seat] if names[seat] != "" else Lang.t("Player %d") % (seat + 1)


## The seat in a place (0 first, 1 second, 2 reserve), -1 when the place is free
func seat_at(place: int) -> int:
	return queue[place] if place >= 0 and place < queue.size() else -1


## The place of a seat, -1 when it is not queued
func place_of(seat: int) -> int:
	return queue.find(seat)


func first_seat() -> int:
	return seat_at(0)


func second_seat() -> int:
	return seat_at(1)


func reserve_seat() -> int:
	return seat_at(2)


## A seat that is neither queued nor ready: its game is busy ("Waiting for <name>")
func is_busy(seat: int) -> bool:
	return phase == OPEN and seat >= 0 and seat < SEATS and not queue.has(seat) and not hold.has(seat) and seat != challenged


## The busy seats, lowest first
func busy_seats() -> Array:
	var out: Array = []
	for i in SEATS:
		if is_busy(i):
			out.append(i)
	return out


func can_join() -> bool:
	return phase == OPEN and you >= 0 and not queue.has(you) and queue.size() < SEATS and not is_busy(you)


func can_leave() -> bool:
	return phase == OPEN and you >= 0 and queue.has(you)


## The `bg` message the challenged player's game sends once all three are queued, {} when it is not this seat's to send or not yet time
func bg_message() -> Dictionary:
	if phase == OPEN and you >= 0 and you == challenged and queue.size() == SEATS and not bg_sent:
		return {"t": "bg", "s": you, "f": [queue[0], queue[1]], "r": queue[2]}
	return {}


func handoff() -> Dictionary:
	if phase == REVEAL and queue.size() == SEATS:
		return {"fighters": [queue[0], queue[1]], "reserve": queue[2]}
	return {}
