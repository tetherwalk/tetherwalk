# SPDX-License-Identifier: GPL-3.0-or-later

## The on-screen controls' preferences. They are plain portal preferences of this device, stored in the
## [touch] section of user://portal.cfg: they never reach the game, the Lua client or the partner, so they are not `own_` rules.
## Each option is one line of CATALOG and is read in one place (touch_pad.gd, main.gd for the menu ways); the settings screen draws
## its rows from the same catalog. The layout (where each control sits and how big) is kept apart for portrait and landscape.
extends RefCounted

const SECTION := "touch"
const ORIENTS := ["portrait", "landscape"]
const NAMES := ["Dpad", "A", "B", "L", "R", "Select", "Start", "Speed"]
const MIN_S := 0.5 # per-control size multiplier, set in the layout editor
const MAX_S := 2.0

# id; kind: bool / choice (values: [[value, label], ...]) / range (min, max, step, unit); default
const CATALOG: Array[Dictionary] = [
	{"id": "kind", "kind": "choice", "default": "dpad", "label": "Direction control",
		"values": [["dpad", "D-pad"], ["stick", "Analog stick (8 directions)"]]},
	{"id": "floating", "kind": "bool", "default": false, "label": "Floating stick", "desc": "It appears where the thumb lands. For the stick only."},
	{"id": "deadzone", "kind": "range", "default": 25, "min": 10, "max": 50, "step": 5, "unit": "%", "label": "Dead zone of the D-pad and the stick"},
	{"id": "diagonals", "kind": "bool", "default": true, "label": "Allow diagonals"},
	{"id": "style", "kind": "choice", "default": "pixel", "label": "Style",
		"values": [["pixel", "Pixel art"], ["modern", "Modern: flat translucent shapes"]]},
	{"id": "opacity", "kind": "range", "default": 100, "min": 20, "max": 100, "step": 5, "unit": "%", "label": "Opacity"},
	{"id": "color", "kind": "choice", "default": "white", "label": "Color",
		"values": [["white", "White"], ["mint", "Mint"], ["sky", "Sky"], ["rose", "Rose"], ["amber", "Amber"], ["violet", "Violet"]]},
	{"id": "scale", "kind": "range", "default": 100, "min": 60, "max": 160, "step": 10, "unit": "%", "label": "Size of all the controls"},
	{"id": "haptic", "kind": "bool", "default": false, "label": "Vibrate on press"},
	{"id": "haptic_ms", "kind": "range", "default": 20, "min": 5, "max": 60, "step": 5, "unit": " ms", "label": "How long a press vibrates"},
	{"id": "menu_double_tap", "kind": "bool", "default": true, "label": "Double tap on the game picture opens the menu"},
	{"id": "menu_back", "kind": "bool", "default": true, "label": "The Android back button or gesture opens the menu"},
	{"id": "menu_handle", "kind": "choice", "default": "fades", "label": "Menu handle", "desc": "A small translucent key at the top.",
		"values": [["off", "Off"], ["fades", "Shown for a few seconds, then it fades"], ["always", "Always shown"]]},
]

# The tint of the controls (multiplied into the art, so white leaves it as drawn)
const PALETTE := {
	"white": Color(1, 1, 1), "mint": Color("a8ffd0"), "sky": Color("a8d8ff"),
	"rose": Color("ffb3c7"), "amber": Color("ffd98a"), "violet": Color("d0b8ff"),
}

# Where each control sits by default: [x, y] as a fraction of the room the control has inside the safe frame (0 = flush with the
# left/top edge, 1 = flush with the right/bottom), so the same numbers work at any resolution and never leave the frame.
const DEFAULTS := {
	"landscape": {"Dpad": [0.02, 1.0], "A": [1.0, 0.55], "B": [0.84, 0.83], "L": [0.0, 0.0], "R": [1.0, 0.0], "Select": [0.39, 1.0], "Start": [0.61, 1.0], "Speed": [1.0, 0.2]},
	"portrait": {"Dpad": [0.04, 0.97], "A": [0.97, 0.86], "B": [0.80, 0.94], "L": [0.0, 0.72], "R": [1.0, 0.72], "Select": [0.38, 1.0], "Start": [0.62, 1.0], "Speed": [0.5, 0.72]},
}

var values := {}   # id -> value
var layouts := {"portrait": {}, "landscape": {}} # orientation -> {control: {x, y, s}} (only what the player moved or resized)


func _init() -> void:
	for e in CATALOG:
		values[e.id] = e.default


static func entry(id: String) -> Dictionary:
	for e in CATALOG:
		if e.id == id:
			return e
	return {}


## The layout in use for a view of this size: portrait when it is taller than wide
static func orientation(view: Vector2) -> String:
	return "portrait" if view.y > view.x else "landscape"


func value(id: String) -> Variant:
	return values[id]


# The size multiplier the keys are drawn at: the player's "Size of all the controls" times key_comp. Sideways at the Large UI
# size the keys keep the device size they have at Normal (main.gd _fit_scale sets key_comp): the UI size scales the portal's text and
# buttons, and must not make the keys swallow the game picture.
static var key_comp := 1.0 # the process's own seat's; the seats a shell hosts besides keep theirs in _other_comp
static var _other_comp := {} # seat -> float


## The multiplier of the seat whose code is running (Seats.current), and its setter
static func comp() -> float:
	var n: int = load("res://seats.gd").cur()
	return key_comp if n == load("res://seats.gd").seat else float(_other_comp.get(n, 1.0))


static func set_comp(v: float) -> void:
	var n: int = load("res://seats.gd").cur()
	if n == load("res://seats.gd").seat:
		key_comp = v
	else:
		_other_comp[n] = v


func scale() -> float:
	return float(values["scale"]) / 100.0 * comp()


func set_value(id: String, v: Variant) -> void:
	var e := entry(id)
	if not e.is_empty():
		values[id] = _clean(e, v)


## Where a control is: {x, y, s}
func place(orient: String, control: String) -> Dictionary:
	var saved: Variant = layouts.get(orient, {}).get(control)
	if saved is Dictionary:
		return saved
	var d: Array = DEFAULTS[orient][control]
	return {"x": d[0], "y": d[1], "s": 1.0}


func set_place(orient: String, control: String, x: float, y: float, s: float) -> void:
	layouts[orient][control] = {"x": snappedf(clampf(x, 0.0, 1.0), 0.0001), "y": snappedf(clampf(y, 0.0, 1.0), 0.0001), "s": snappedf(clampf(s, MIN_S, MAX_S), 0.01)}


func reset_layout(orient: String) -> void:
	layouts[orient] = {}


## The back button is how a touch screen without a keyboard reaches the menu if the other two ways are off: it cannot be turned off
## then (the menu would be unreachable). Inside the menu or the settings the back button always closes them (main.gd).
func back_opens_menu() -> bool:
	return values.menu_back == true or not (values.menu_double_tap == true or values.menu_handle != "off")


## A hand-edited cfg: an unknown value is replaced by the default, a number is clamped, a layout entry that is not a number is dropped.
func load_from(cfg: ConfigFile) -> void:
	for e in CATALOG:
		values[e.id] = _clean(e, cfg.get_value(SECTION, e.id, e.default))
	for o in ORIENTS:
		layouts[o] = {}
		var raw: Variant = cfg.get_value(SECTION, "layout_" + o, {})
		if not raw is Dictionary:
			continue
		for n in NAMES:
			var p: Variant = raw.get(n)
			if p is Dictionary and (p.get("x") is float or p.get("x") is int) and (p.get("y") is float or p.get("y") is int) and (p.get("s") is float or p.get("s") is int):
				set_place(o, n, p.x, p.y, p.s)


func save_to(cfg: ConfigFile) -> void:
	for id in values:
		cfg.set_value(SECTION, id, values[id])
	for o in ORIENTS:
		cfg.set_value(SECTION, "layout_" + o, layouts[o])


func _clean(e: Dictionary, v: Variant) -> Variant:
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
