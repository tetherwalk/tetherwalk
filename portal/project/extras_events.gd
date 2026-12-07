# SPDX-License-Identifier: GPL-3.0-or-later

## What the portal does about the client's status line for the extras: a quick signal that
## arrived (a notice) and the alert moments (the partner arrived at a story moment or invited this player, disconnected, reconnected,
## or had a Pokémon faint). One instance per game; step looks at every status line and says what to show and sound. Pure: it holds
## the numbers it saw last and nothing else, so a check can feed it lines.
extends RefCounted

const Lang := preload("res://lang.gd")
const ExtrasPrefs := preload("res://extras_prefs.gd")

var partner_was := false # a partner was in the room at the last look
var invite_key := "" # the question this player was asked at the last look ("" = none)
var signal_n := 0 # the last quick signal shown
var faints := -1 # the partner's faint count at the last look (-1 = not known)


## st: the status line; prefs: ExtrasPrefs; partner: "Player 2"; invite: the text of the invitation this player is asked ("" = none).
## Returns [{alert: bool, low: bool, notice: String}]: a notice to show (may be "") and whether to sound the alert.
func step(st: Dictionary, prefs: ExtrasPrefs, partner: String, invite: String) -> Array:
	var out: Array = []
	var alerts := prefs.alerts_on()
	var here: bool = st.get("partner", false) == true
	if here != partner_was:
		partner_was = here
		if alerts:
			out.append({"alert": true, "low": not here, "notice": ""})
	if invite != invite_key:
		invite_key = invite
		if invite != "" and alerts:
			out.append({"alert": true, "low": false, "notice": ""})
	var x: Variant = st.get("x")
	var peer: Variant = x.get("peer") if x is Dictionary else null
	var f: int = int(peer.get("f", -1)) if peer is Dictionary else -1
	if f < 0:
		faints = -1
	else:
		if faints >= 0 and f > faints and alerts:
			out.append({"alert": true, "low": false, "notice": Lang.t("%s's Pokémon fainted") % partner})
		faints = f
	var sig: Variant = x.get("sig") if x is Dictionary else null
	if sig is Dictionary and int(sig.get("n", 0)) != signal_n:
		signal_n = int(sig.n)
		var k := int(sig.get("k", 0))
		if prefs.value("signals") and k >= 1 and k <= ExtrasPrefs.SIGNALS.size():
			out.append({"alert": alerts, "low": false, "notice": "%s: %s" % [partner, Lang.t(ExtrasPrefs.SIGNALS[k - 1])]})
	return out
