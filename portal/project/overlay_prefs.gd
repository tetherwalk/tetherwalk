# SPDX-License-Identifier: GPL-3.0-or-later

## The in-game overlays' preferences: the invitation box, the notices, the partner indicator, the status
## band and the request badge that the portal draws over the game. Personal to this device, stored in the [overlay] section of
## user://portal.cfg the way the touch preferences are: nothing here reaches the game, the Lua client or the partner. The settings page
## (Overlays) draws its rows from CATALOG; overlay_style.gd turns the values into looks and places.
extends RefCounted

const SECTION := "overlay"
const KINDS := ["invite", "notice", "hint"] # the overlays that have a place of their own (the position options and the custom spots)
const SLOTS := ["corner", "top", "center", "bottom", "custom"]
const SIZES := {"normal": 16, "large": 24, "xlarge": 32} # font px: multiples of 8, so the pixel font stays crisp

const _POSITIONS := [["corner", "Top-right corner (compact square)"], ["top", "Top center"], ["center", "Center"], ["bottom", "Bottom"],
	["custom", "Where I placed it (Place the overlays)"]]

# id; kind: bool / choice (values: [[value, label], ...]) / range (min, max, step, unit, zero: what 0 means); default;
# heading: a title drawn above the row (the settings page)
const CATALOG: Array[Dictionary] = [
	{"id": "style", "kind": "choice", "default": "pixel", "heading": "Look", "label": "Style",
		"values": [["pixel", "Pixel art, like the game"], ["modern", "Modern: flat translucent boxes"]]},
	{"id": "palette", "kind": "choice", "default": "textbox", "label": "Colors",
		"values": [["textbox", "Game text box"], ["emerald", "Emerald"], ["night", "Night"], ["sky", "Sky"], ["rose", "Rose"], ["amber", "Amber"]]},
	{"id": "size", "kind": "choice", "default": "normal", "label": "Size of the text and the buttons",
		"values": [["normal", "Normal"], ["large", "Large"], ["xlarge", "Extra large"]]},
	{"id": "opacity", "kind": "range", "default": 90, "min": 30, "max": 100, "step": 5, "unit": "%", "label": "Opacity"},
	{"id": "pos_invite", "kind": "choice", "default": "top", "heading": "Where they sit", "label": "Place of the invitations", "desc": "\"Go with Player 1?\", \"Waiting for Player 2...\"",
		"values": _POSITIONS},
	{"id": "pos_notice", "kind": "choice", "default": "top", "label": "Place of the notices", "desc": "\"Together story mode is on...\", recovery messages.", "values": _POSITIONS},
	{"id": "pos_hint", "kind": "choice", "default": "top", "label": "Place of the partner indicator", "values": _POSITIONS},
	{"id": "invite_secs", "kind": "range", "default": 0, "min": 0, "max": 60, "step": 5, "unit": " s", "zero": "stays until answered or dismissed", "heading": "How long they stay",
		"label": "An invitation hides after (the menu still lists it)"},
	{"id": "notice_secs", "kind": "range", "default": 6, "min": 0, "max": 30, "step": 1, "unit": " s", "zero": "stays until dismissed", "label": "A notice hides after"},
	{"id": "hint_secs", "kind": "range", "default": 0, "min": 0, "max": 60, "step": 5, "unit": " s", "zero": "stays while your partner is off the screen", "label": "The partner indicator hides after"},
	{"id": "show_band", "kind": "bool", "default": false, "heading": "What shows while you play", "label": "Status band during play", "desc": "\"Partner: connected\" and the like. It always shows with the menu open."},
	{"id": "band_room", "kind": "bool", "default": false, "label": "Room code in the status band", "desc": "Off: a stream does not show it."},
	{"id": "show_hint", "kind": "bool", "default": true, "label": "Partner indicator", "desc": "When and how it shows is on the Partner page."},
	# The one row that reaches the Lua client (main.gd _send_textbox: coop.textbox)
	{"id": "game_box", "kind": "bool", "default": false, "label": "Notices in the game's own text box", "desc": "Your partner's load requests too, instead of a panel."},
]

# band_room once defaulted to on and save_to writes every value, so a stored "true" without this marker is the old default as often as
# a choice: nobody can be told apart. A cfg without the marker therefore loads band_room as off, once; save_to writes the marker, and from
# then on a stored value is the player's own choice.
const BAND_ROOM_MARK := "band_room_v2"

var values := {}   # id -> value
var custom := {}   # kind -> {x, y}: where the player dropped it, as fractions of the room the box has inside the game picture


func _init() -> void:
	reset()


## Every option back to its default, and every custom spot forgotten
func reset() -> void:
	for e in CATALOG:
		values[e.id] = e.default
	custom = {}


func value(id: String) -> Variant:
	return values[id]


func set_value(id: String, v: Variant) -> void:
	for e in CATALOG:
		if e.id == id:
			values[id] = _clean(e, v)


func font_px() -> int:
	return SIZES[values.size]


## The size of everything relative to the normal one (1, 1.5, 2)
func factor() -> float:
	return font_px() / 16.0


func opacity() -> float:
	return values.opacity / 100.0


## Where the box of this kind goes: {slot, x, y}; x and y only count for "custom"
func place(kind: String) -> Dictionary:
	var c: Dictionary = custom.get(kind, {"x": 0.5, "y": 0.0})
	return {"slot": values["pos_" + kind], "x": c.x, "y": c.y}


func set_custom(kind: String, x: float, y: float) -> void:
	custom[kind] = {"x": snappedf(clampf(x, 0.0, 1.0), 0.0001), "y": snappedf(clampf(y, 0.0, 1.0), 0.0001)}
	values["pos_" + kind] = "custom"


## A hand-edited cfg: an unknown value is replaced by the default, a number is clamped, a custom spot that is not a number is dropped
func load_from(cfg: ConfigFile) -> void:
	for e in CATALOG:
		values[e.id] = _clean(e, cfg.get_value(SECTION, e.id, e.default))
	if not cfg.has_section_key(SECTION, BAND_ROOM_MARK):
		values["band_room"] = false
	custom = {}
	for k in KINDS:
		var raw: Variant = cfg.get_value(SECTION, "custom_" + k, {})
		if raw is Dictionary and (raw.get("x") is float or raw.get("x") is int) and (raw.get("y") is float or raw.get("y") is int):
			custom[k] = {"x": clampf(raw.x, 0.0, 1.0), "y": clampf(raw.y, 0.0, 1.0)}
	for k in KINDS: # "custom" with no spot saved would put the box in a corner of nowhere
		if values["pos_" + k] == "custom" and not custom.has(k):
			values["pos_" + k] = "top"


func save_to(cfg: ConfigFile) -> void:
	for id in values:
		cfg.set_value(SECTION, id, values[id])
	cfg.set_value(SECTION, BAND_ROOM_MARK, true)
	for k in KINDS:
		cfg.set_value(SECTION, "custom_" + k, custom.get(k, {}))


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
			return clampi(roundi(v), e.min, e.max) if v is int or v is float else e.default
