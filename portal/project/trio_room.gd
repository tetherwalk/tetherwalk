# SPDX-License-Identifier: GPL-3.0-or-later

## The per-seat state of a trio room, as the room card shows it (trio_card.gd). Pure data, no nodes: the checks drive it with
## events and read it back. A duo room never creates one (main.gd keeps `trio_room.active` false), so the duo card is untouched.
## 
## The seats are the relay's seats 0 to 2 (docs/protocol.md "Trio rooms"). One record per seat:
##   state   "empty" (nobody yet, or they quit), "here" (connected), "away" (the connection dropped: the seat stays reserved)
##   place   where the player is, as the client words it ("Pallet Town"); "" when it did not say
##   name    the name the portal shows for the player; "" falls back to "Player N" (never a fixed name)
##   battle  the `bb` flag: the player's game is in a battle; `with` the partner seat of a double (-1 when none)
## Room-wide: `you` (own seat), `split` (split play, off by default), `hold` (the seat of a dropped reserve whose battle waits, -1 none).
## 
## THE PER-SEAT EVENTS (the portal learns them from the status line's `trio` snapshot, take_status; each one is also a message the relay
## or the client sends, and apply folds it):
##   joined       {seat}                    the portal entered the room in this seat (create / join of a trio room)
##   trio         {seats:[bool x3], you, why, who}   the relay's roll call: who is connected; `why` joined | left | quit, `who` the seat concerned
##   peer_joined  {seat}                    that seat is connected again or for the first time (clears its away mark and a hold on it)
##   peer_left    {seat, quit?}             that seat dropped (away, stays reserved) or quit (empty); its `bb` is cleared
##   bb           {from, on, with}          the seat entered or left a battle (the game message of the same name)
##   at           {seat, place}             where that seat is (the client's wording)
##   nm           {seat, name}              the name shown for the seat
##   bw           {who, why}                `away`: the beaten fighter's game waits for the dropped reserve `who` (a seat): the hold; empty `who` ends it
##   split        {on}                      the split play setting
extends RefCounted

const Lang := preload("res://lang.gd")

const SEATS := 3
const EMPTY := "empty"
const HERE := "here"
const AWAY := "away"

var active := false
var you := -1
var split := false
var hold := -1
var seats: Array = []


func _init() -> void:
	reset()


func reset() -> void:
	active = false
	you = -1
	split = false
	hold = -1
	seats = []
	for i in SEATS:
		seats.append({"state": EMPTY, "place": "", "name": "", "battle": false, "with": -1})


static func _seat_of(v: Variant) -> int:
	if v is int or v is float:
		var n := int(v)
		return n if n >= 0 and n < SEATS else -1
	return -1


func _clear(i: int) -> void:
	seats[i].battle = false
	seats[i]["with"] = -1


func apply(ev: Dictionary) -> void:
	var t := str(ev.get("t", ""))
	match t:
		"joined":
			var s := _seat_of(ev.get("seat"))
			if s >= 0:
				active = true
				you = s
				seats[s].state = HERE
		"trio":
			active = true
			var s := _seat_of(ev.get("you"))
			if s >= 0:
				you = s
			var on: Variant = ev.get("seats")
			if on is Array:
				for i in mini(SEATS, on.size()):
					if on[i] == true:
						seats[i].state = HERE
						if hold == i:
							hold = -1
					elif seats[i].state == HERE:
						seats[i].state = AWAY if str(ev.get("why", "")) == "left" and _seat_of(ev.get("who")) == i else EMPTY
						_clear(i)
		"peer_joined":
			var s := _seat_of(ev.get("seat"))
			if s >= 0:
				seats[s].state = HERE
				if hold == s:
					hold = -1
		"peer_left":
			var s := _seat_of(ev.get("seat"))
			if s >= 0:
				seats[s].state = EMPTY if ev.get("quit", false) == true else AWAY
				_clear(s)
				if seats[s].state == EMPTY and hold == s:
					hold = -1
		"bb":
			var s := _seat_of(ev.get("from"))
			if s >= 0 and seats[s].state == HERE:
				seats[s].battle = ev.get("on", false) == true
				var w := _seat_of(ev.get("with"))
				seats[s]["with"] = w if seats[s].battle and w != s else -1
		"at":
			var s := _seat_of(ev.get("seat"))
			if s >= 0:
				seats[s].place = str(ev.get("place", ""))
		"nm":
			var s := _seat_of(ev.get("seat"))
			if s >= 0:
				seats[s].name = str(ev.get("name", "")).strip_edges().left(24)
		"bw":
			if str(ev.get("why", "")) in ["away", "slow"]:
				var w := _seat_of(ev.get("who"))
				hold = w if w >= 0 and seats[w].state == (HERE if str(ev.why) == "slow" else AWAY) else -1
			elif ev.get("who", "") == "" or _seat_of(ev.get("who")) == hold:
				hold = -1
		"split":
			split = ev.get("on", false) == true


## The status line's `trio` snapshot: {you, seats:[{state, place, name, bb, with}], split, hold}. Absent or not a dictionary: this is not a
## trio room (a duo status line has no `trio`), and the card is off. The snapshot replaces what was known.
func take_status(st: Dictionary) -> void:
	var sn: Variant = st.get("trio")
	if not (sn is Dictionary) or not st.get("in_room", true):
		reset()
		return
	var kept_split := split # a snapshot without the setting leaves the card's own switch alone
	reset()
	active = true
	you = _seat_of(sn.get("you"))
	split = sn.get("split", kept_split) == true
	var rows: Variant = sn.get("seats")
	if rows is Array:
		for i in mini(SEATS, rows.size()):
			var r: Variant = rows[i]
			if not (r is Dictionary):
				continue
			var s := str(r.get("state", EMPTY))
			seats[i].state = s if s in [HERE, AWAY] else EMPTY
			seats[i].place = str(r.get("place", ""))
			seats[i].name = str(r.get("name", "")).strip_edges().left(24)
			if seats[i].state == HERE:
				seats[i].battle = r.get("bb", false) == true
				var w := _seat_of(r.get("with"))
				seats[i]["with"] = w if seats[i].battle and w != i else -1
	var h := _seat_of(sn.get("hold"))
	hold = h if h >= 0 and (seats[h].state == AWAY or (sn.get("slow", false) == true and seats[h].state == HERE)) else -1


## Keeps the seat of the room this app is in, so that after the app was closed the join asks for the same seat (seat_in).
## One room only, the last one. True when the config changed. `room` is the status line's: a code, maybe with "~KEY", never kept with it.
## `duo_host`: the status line's `host` in a room of two (true: seat 0, false: seat 1); anything else there says no seat
func remember(cfg: ConfigFile, room: String, duo_host: Variant = null) -> bool:
	var code := room.get_slice("~", 0).strip_edges().to_upper()
	var seat := you if active else (0 if duo_host else 1) if duo_host is bool else -1
	if seat < 0 or code == "" or seat_in(cfg, code) == seat:
		return false
	cfg.set_value("trio", "room", code)
	cfg.set_value("trio", "seat", seat)
	return true


## The seat this app had in that room, -1 when it is another room or none is known
static func seat_in(cfg: ConfigFile, room: String) -> int:
	var code := room.get_slice("~", 0).strip_edges().to_upper()
	if code == "" or str(cfg.get_value("trio", "room", "")) != code:
		return -1
	return _seat_of(cfg.get_value("trio", "seat", -1))


## The name shown for a seat: the one the portal was given, else "Player N" (the table's own words, never a fixed person's name)
func name_of(seat: int) -> String:
	if seat < 0 or seat >= SEATS:
		return ""
	var n: String = seats[seat].name
	return n if n != "" else Lang.t("Player %d") % (seat + 1)


## The seats other than the player's own that are not connected, lowest first, split into the dropped (away) and the ones not here yet
func away_seats() -> Array:
	return _others(AWAY)


func empty_seats() -> Array:
	return _others(EMPTY)


func _others(state: String) -> Array:
	var out: Array = []
	for i in SEATS:
		if i != you and seats[i].state == state:
			out.append(i)
	return out


## The seat the "Go on without <name>" button is for: a reserve that holds a battle, dropped or long without an answer; -1 when there is none
func go_on_seat() -> int:
	return hold if hold >= 0 and hold != you and seats[hold].state != EMPTY else -1
