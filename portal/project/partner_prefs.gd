# SPDX-License-Identifier: GPL-3.0-or-later

## The partner indicator's preferences. Personal to this player and stored in the
## [partner] section of user://portal.cfg the way the touch preferences are. "show" also goes to this player's own Lua client
## (coop.client:set_hint_mode), never to the partner; "arrow" and "zone" only change what the portal draws (partner_hint.gd).
extends RefCounted

const SECTION := "partner"
# id; kind: bool / choice (values: [[value, label], ...]); default (the same row format as touch_prefs.gd, drawn by the same code)
const CATALOG: Array[Dictionary] = [
	{"id": "show", "kind": "choice", "default": "invite", "label": "Partner indicator: when it shows",
		"values": [["invite", "During a story invitation"], ["always", "Whenever your partner is off the screen"], ["never", "Never"]]},
	{"id": "arrow", "kind": "bool", "default": true, "label": "Arrow towards your partner"},
	{"id": "zone", "kind": "bool", "default": true, "label": "Name of your partner's zone"},
]

var values := {}


func _init() -> void:
	for e in CATALOG:
		values[e.id] = e.default


func value(id: String) -> Variant:
	return values[id]


func set_value(id: String, v: Variant) -> void:
	for e in CATALOG:
		if e.id == id:
			values[id] = _clean(e, v)


## What tells this player's client when the indicator shows
func lua_call() -> String:
	return 'coop.client:set_hint_mode("%s")' % values.show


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
	return e.default
