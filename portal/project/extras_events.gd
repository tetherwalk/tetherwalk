# SPDX-License-Identifier: GPL-3.0-or-later

## What the portal does about the client's status line for the extras: a quick signal that
## arrived (a notice) and the alert moments (the partner arrived at a story moment or invited this player, disconnected, reconnected,
## or had a Pokémon faint). One instance per game; step looks at every status line and says what to show and sound. Pure: it holds
## the numbers it saw last and nothing else, so a check can feed it lines.
extends RefCounted

const Lang := preload("res://lang.gd")
const ExtrasPrefs := preload("res://extras_prefs.gd")

var others_were: Array = [] # who was in the room at the last look: the others' seats in a room of three, [-1] for a partner
var invite_key := "" # the question this player was asked at the last look ("" = none)
var signal_n := 0 # the last quick signal shown
var faints := {} # each partner's faint count at the last look, by seat (-1 in a room of two); no key = not known


## st: the status line; prefs: ExtrasPrefs; partner: "Player 2" (a room of three: name_of(seat) names the one it is about); invite: the text of the invitation this player is asked ("" = none).
## Returns [{alert: bool, low: bool, notice: String}]: a notice to show (may be "") and whether to sound the alert.
func step(st: Dictionary, prefs: ExtrasPrefs, partner: String, invite: String, name_of := Callable()) -> Array:
	var out: Array = []
	var alerts := prefs.alerts_on()
	var here: bool = st.get("partner", false) == true
	var others := _others(st, here)
	var went := others_were.any(func(s: int) -> bool: return not others.has(s))
	var came := others.any(func(s: int) -> bool: return not others_were.has(s))
	others_were = others
	if alerts and (went or came):
		out.append({"alert": true, "low": went, "notice": ""})
	if invite != invite_key:
		invite_key = invite
		if invite != "" and alerts:
			out.append({"alert": true, "low": false, "notice": ""})
	var x: Variant = st.get("x")
	var peer: Variant = x.get("peer") if x is Dictionary else null
	var now := {}
	var fs: Variant = x.get("fs") if x is Dictionary else null # a room of three: every seat's count, whoever is the one shown
	if fs is Dictionary:
		for s: Variant in fs:
			now[int(str(s))] = int(fs[s])
	elif peer is Dictionary and int(peer.get("f", -1)) >= 0:
		now[-1] = int(peer.f)
	for s: int in now:
		if faints.has(s) and now[s] > faints[s] and alerts:
			out.append({"alert": true, "low": false, "notice": Lang.t("%s's Pokémon fainted") % _who(s, partner, name_of)})
	faints = now
	var sig: Variant = x.get("sig") if x is Dictionary else null
	if sig is Dictionary and int(sig.get("n", 0)) != signal_n:
		signal_n = int(sig.n)
		var k := int(sig.get("k", 0))
		if prefs.value("signals") and k >= 1 and k <= ExtrasPrefs.SIGNALS.size():
			out.append({"alert": alerts, "low": false, "notice": "%s: %s" % [_who(int(sig.get("s", -1)), partner, name_of), Lang.t(ExtrasPrefs.SIGNALS[k - 1])]})
	return out


## A room of three says who is in it by seat (`trio`, lua/lib/coop_trio.lua trio_view): one leaving while the other stays is told too
static func _others(st: Dictionary, here: bool) -> Array:
	var trio: Variant = st.get("trio")
	if not (trio is Dictionary and trio.get("seats") is Array):
		return [-1] if here else []
	var out: Array = []
	for i in trio.seats.size():
		var row: Variant = trio.seats[i]
		if i != int(trio.get("you", -1)) and row is Dictionary and str(row.get("state", "empty")) != "empty":
			out.append(i)
	return out


static func _who(seat: int, partner: String, name_of: Callable) -> String:
	return str(name_of.call(seat)) if seat >= 0 and name_of.is_valid() else partner
