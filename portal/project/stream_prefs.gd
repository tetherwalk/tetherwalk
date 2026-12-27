# SPDX-License-Identifier: GPL-3.0-or-later

## The streamer panel's preferences: a team box drawn by the portal itself over
## the game, for a phone that streams its own screen. Personal to this device, stored in the [stream] section of user://portal.cfg. It is
## not one of the sections a profile exports (profiles.gd PREF_SECTIONS): the texts the streamer typed never travel in a shared profile.
## Nothing here reaches the partner: the panel only asks the game for the same snapshot the OBS view asks for (lua `ob`).
extends RefCounted

const ObsPrefs := preload("res://obs_prefs.gd")

const SECTION := "stream"
const TEXTS := ["title", "plate", "cta"]

# id; kind: bool / choice (values: [[value, label], ...]) / text; default; heading: a title above the row (the Overlays page); experimental: the kind of "Experimental" mark under it (settings_screen.gd _experimental).
# The side and text labels are the OBS page's own, already translated.
const CATALOG: Array[Dictionary] = [
	{"id": "on", "kind": "bool", "default": false, "heading": "Streamer panel", "experimental": "stream",
		"label": "Team panel over the game", "desc": "While you play, for streaming the phone's screen. It never shrinks the picture."},
	{"id": "side", "kind": "choice", "default": "both", "label": "Whose game",
		"values": [["both", "Both players"], ["me", "Only mine"], ["partner", "Only my partner's"]]},
	{"id": "form", "kind": "choice", "default": "full", "label": "Panel layout",
		"values": [["full", "Full: names, levels and HP bars"], ["compact", "Compact: small icons and the counters"]]},
	{"id": "title", "kind": "text", "default": "", "label": "Title (for example Soul Link Nuzlocke)"},
	{"id": "plate", "kind": "text", "default": "", "label": "Name on the panel (instead of \"You\")"},
	{"id": "cta", "kind": "text", "default": "", "label": "Call-to-action band (for example Subscribe)"},
]

var values := {}


func _init() -> void:
	reset()


func reset() -> void:
	for e in CATALOG:
		values[e.id] = e.default


func value(id: String) -> Variant:
	return values[id]


func set_value(id: String, v: Variant) -> void:
	for e in CATALOG:
		if e.id == id:
			values[id] = _clean(e, v)


static func entry(id: String) -> Dictionary:
	for e in CATALOG:
		if e.id == id:
			return e
	return {}


## A hand-edited cfg: an unknown choice falls back to its default, a text is cleaned and capped like the OBS view's (ObsPrefs.clean_text)
func load_from(cfg: ConfigFile) -> void:
	for e in CATALOG:
		values[e.id] = _clean(e, cfg.get_value(SECTION, e.id, e.default))


func save_to(cfg: ConfigFile) -> void:
	for id in values:
		cfg.set_value(SECTION, id, values[id])


static func _clean(e: Dictionary, v: Variant) -> Variant:
	match e.kind:
		"bool":
			return v if v is bool else e.default
		"choice":
			for pair in e.values:
				if is_same(pair[0], v): # a hand-edited or damaged cfg may hold any type
					return v
			return e.default
		_:
			return ObsPrefs.clean_text(v)
