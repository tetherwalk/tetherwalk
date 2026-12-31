# SPDX-License-Identifier: GPL-3.0-or-later

## The extras: a story progress bar, the partner's party HP, the pair statistics page, quick
## signals, alerts and a fast-forward. Every one is OFF by default, personal to this player and this device (the [extras] section of
## user://portal.cfg, like the partner indicator), and none of them is a rule of the pair. What reaches this player's own Lua client
## is lua_call: which data to ask the partner's game for and the fast-forward factor; nothing is sent to the partner unless one of
## them is on. extras_overlay.gd draws the bars; alerts.gd makes the sound and the vibration.
extends RefCounted

const Lang := preload("res://lang.gd")

const SECTION := "extras"
# id; kind: bool / choice (values: [[value, label], ...]); default; heading: a title above the row (the same row format as
# partner_prefs.gd, drawn by the same code)
const CATALOG: Array[Dictionary] = [
	{"id": "progress", "kind": "choice", "default": "off", "heading": "Progress", "label": "Story progress bar",
		"values": [["off", "Off"], ["story", "Story percent of each player"], ["next", "The next milestone"], ["both", "Both"]]},
	{"id": "party_hp", "kind": "bool", "default": false, "label": "Your partner's party HP", "desc": "One small bar per Pokémon."},
	{"id": "stats", "kind": "bool", "default": false, "heading": "Together", "label": "Pair statistics in the Menu", "desc": "Steps, battles, catches, time and faints of the two of you."},
	{"id": "signals", "kind": "bool", "default": false, "label": "Quick signals", "desc": "Send \"Come here\", \"Wait\" and others from the Menu, and see your partner's."},
	{"id": "alerts", "kind": "choice", "default": "off", "label": "Partner alerts", "desc": "When your partner reaches a story moment or invites you, disconnects, reconnects or has a Pokémon faint.",
		"values": [["off", "Off"], ["sound", "A short sound"], ["vibration", "Vibration (Android)"], ["both", "Sound and vibration"]]},
	{"id": "fast_forward", "kind": "choice", "default": 1, "page": "My game", "heading": "Speed", "label": "Game speed (fast-forward)",
		"desc": "Only your game runs faster, and players who can see each other run at the slowest speed among them. It goes back to normal when a partner waits for you; pair battles and shared scenes stay at normal speed unless every player fast-forwards (shared scenes also need \"Speed up shared scenes\" on for all).",
		"values": [[1, "Off"], [2, "x2"], [3, "x3"], [4, "x4"], [8, "x8"]]},
	{"id": "fast_scenes", "kind": "bool", "default": false, "page": "My game", "label": "Speed up shared scenes",
		"desc": "When every player fast-forwards and has this on, shared story scenes play faster. Nothing is skipped."},
]

# The quick signals, in the order of lua/lib/hud.lua SIGNALS (a check compares the two)
const SIGNALS: Array[String] = ["Come here", "Wait", "Let's go", "Look!", "Thanks"]

var values := {}


## The options drawn on a page of Settings: `page` in the catalog, the Extras page without one
static func on_page(page: String) -> Array[Dictionary]:
	return CATALOG.filter(func(e): return e.get("page", "Extras") == page)


func _init() -> void:
	for e in CATALOG:
		values[e.id] = e.default


func value(id: String) -> Variant:
	return values[id]


func set_value(id: String, v: Variant) -> void:
	for e in CATALOG:
		if e.id == id:
			values[id] = _clean(e, v)


func alerts_on() -> bool:
	return values.alerts != "off"


## True when anything here needs the partner's game to send data or this client to look at it
func any_on() -> bool:
	return values.progress != "off" or values.party_hp or values.stats or values.alerts != "off" or values.fast_forward > 1


## What tells this player's client (coop.extras): hp = the partner's party HP is wanted (the bars or the faint alert), pr = the
## progress, st = the statistics page is on, ff = the factor
## ob: the OBS view is on (obs_control.gd): the game also produces the snapshot it draws (lib/obs.lua)
## rg: the route guide page is open or the OBS view runs (main.gd): the game reads the guide of the current map (lib/guide.lua)
## ac: the achievements are on (achievements_store.gd; main.gd): the game looks for them (lib/achieve.lua) and the pair exchanges its cheat bit
## fs: shared scenes run at the fast-forward speed too, while every player in one asks for it
func lua_call(ob := false, rg := false, ac := false) -> String:
	return "coop.extras({hp=%s,pr=%s,st=%s,ff=%d%s%s%s%s})" % [str(values.party_hp or alerts_on()).to_lower(), str(values.progress != "off").to_lower(),
		str(values.stats).to_lower(), values.fast_forward, ",fs=true" if values.fast_scenes else "", ",ob=true" if ob else "", ",rg=true" if rg else "",
		",ac=true" if ac else ""]


## The lines of the pair statistics section of the Menu, from the status line's x.st (the client's counters of this pair)
static func stat_lines(st: Variant, partner: String) -> Array:
	if not st is Dictionary:
		return [Lang.t("No statistics yet.")]
	var secs := int(st.get("secs", 0))
	return [Lang.t("Steps together: %d") % int(st.get("steps", 0)),
		Lang.t("Pair battles won: %d") % int(st.get("won", 0)),
		Lang.t("Pokémon caught: you %d, %s %d") % [int(st.get("caught", 0)), partner, int(st.get("pcaught", 0))],
		Lang.t("Time together: %dh %02dm") % [secs / 3600, secs % 3600 / 60],
		Lang.t("Faints: you %d, %s %d") % [int(st.get("faints", 0)), partner, int(st.get("pfaints", 0))]]


## A hand-edited cfg: an unknown value is replaced by the default
func load_from(cfg: ConfigFile) -> void:
	for e in CATALOG:
		values[e.id] = _clean(e, cfg.get_value(SECTION, e.id, e.default))


func save_to(cfg: ConfigFile) -> void:
	for id in values:
		cfg.set_value(SECTION, id, values[id])


static func _clean(e: Dictionary, v: Variant) -> Variant:
	if e.kind == "bool":
		return v if v is bool else e.default
	for pair in e.values:
		if is_same(pair[0], v): # a hand-edited or damaged cfg may hold any type
			return v
		if v is float and pair[0] is int and float(pair[0]) == v: # a shared settings code is JSON: every number comes back a float
			return pair[0]
	return e.default
