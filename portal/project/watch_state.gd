# SPDX-License-Identifier: GPL-3.0-or-later

## Watching the partner's battle: the state of the read-only panel, from the status line's `watch`
## (docs/protocol.md "Watching the partner's battle"). Pure data, no nodes, as trio_pick.gd is: the checks feed it statuses and read it back.
##   watch = {who, state: waiting | on | ended | refused, m: [{b, n, s, l, h, x, t}], tx: [line], o: result}   absent = no panel
extends RefCounted

const WAITING := "waiting"
const ON := "on"
const ENDED := "ended"
const REFUSED := "refused"

var active := false
var who := ""
var state := ""
var mons: Array = [] # [{b, n, l, h, x, t}] b 0 the fighter's Pokemon, 1 the foe's
var lines: Array = []
var outcome := ""
var rev := 0 # moves when anything the panel shows changed
var full := false # the player's choice for the session: the full card, not the small one


## Folds one status. True when the panel has to be redrawn.
func take_status(st: Dictionary) -> bool:
	var w: Variant = st.get("watch")
	var before := JSON.stringify([active, who, state, mons, lines, outcome])
	if not w is Dictionary:
		active = false
		who = ""
		state = ""
		mons = []
		lines = []
		outcome = ""
	else:
		active = true
		who = str(w.get("who", ""))
		state = str(w.get("state", WAITING))
		if not [WAITING, ON, ENDED, REFUSED].has(state):
			state = WAITING
		mons = _mons(w.get("m"))
		lines = _lines(w.get("tx"))
		outcome = str(w.get("o", ""))
	var changed := JSON.stringify([active, who, state, mons, lines, outcome]) != before
	if changed:
		rev += 1
	return changed


static func _mons(v: Variant) -> Array:
	var out: Array = []
	if not v is Array:
		return out
	for x in v:
		if not x is Dictionary or out.size() >= 2:
			continue
		var mx := maxi(int(x.get("x", 0)), 0)
		out.append({"b": clampi(int(x.get("b", 0)), 0, 1), "n": str(x.get("n", "")), "l": maxi(int(x.get("l", 0)), 0),
			"h": clampi(int(x.get("h", 0)), 0, mx), "x": mx, "t": str(x.get("t", ""))})
	return out


static func _lines(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		for l in v:
			if l is String and l != "" and out.size() < 4:
				out.append(l)
	return out


## The share of HP left, 0..1
static func frac(m: Dictionary) -> float:
	return clampf(float(m.get("h", 0)) / float(maxi(int(m.get("x", 1)), 1)), 0.0, 1.0)
