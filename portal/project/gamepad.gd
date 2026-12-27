# SPDX-License-Identifier: GPL-3.0-or-later

## Game controllers. Godot ships SDL's controller database, so a known pad reports the
## standard layout (JOY_BUTTON_A is always the bottom face button, whatever its label) and needs no per-model code; a pad that is not in
## the database reports raw indices and is mapped by hand in Settings > Controller. USB and Bluetooth are the operating system's business.
## This node keeps its own state from the joypad events (so it is easy to test with synthetic ones), turns it into mGBA's key mask
## (`mask`, which main.gd ORs with the keyboard's and the touch keys'), and holds the preferences ([gamepad] in portal.cfg: the options and,
## per controller GUID, the buttons the player reassigned). The left stick always gives the directions, with a dead zone.
extends Node

signal menu_requested # the Guide button, or Select + Start held
signal signal_requested(n: int) # a quick signal's key or button (1-based index of ExtrasPrefs.SIGNALS)
signal speed_requested
signal changed        # a controller came or went, a button was assigned or reset, the assignment mode started or ended (the settings page redraws)
signal last_input_changed # the "Last input" line (what the last button, axis or key was): a Label is updated, the page is not redrawn

const Lang := preload("res://lang.gd")
const TouchPad := preload("res://touch_pad.gd")
const UITheme := preload("res://ui_theme.gd")
const Motion := preload("res://motion.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const SafeFrame := preload("res://safe_frame.gd")
const PhoneControl := preload("res://phone_control.gd")
const Seats := preload("res://seats.gd")
const PadKeyboard := preload("res://pad_keyboard.gd")

const SECTION := "gamepad"
const KEY_SECTION := "keyboard" # [keyboard] map: GBA key -> "k:<physical keycode>"
const GBA := ["A", "B", "L", "R", "Select", "Start", "Up", "Down", "Left", "Right"]
# mGBA's key mask: A 1, B 2, Select 4, Start 8, Right 16, Left 32, Up 64, Down 128, R 256, L 512
# The pad's assignable actions: the ten GBA keys, the Speed button, the two quick signals and the portal's Menu button. Those are not GBA
# keys and never reach the core: a press of one is a one-off order (a step of the speed cycle, the menu), see PULSES.
const SPEED := "Speed"
const MENU := "Menu"
const HOLD := "HoldSpeed" # fast-forward while held: not a GBA key and not a pulse (hold_speed reads it)
const SIGNAL_ACTIONS := ["SignalCome", "SignalWait",] # in the order of ExtrasPrefs.SIGNALS: "Come here" is 1, "Wait" is 2 (the trailing comma keeps lang.mjs from reading a [key, label] pair)
const ACTIONS := ["A", "B", "L", "R", "Select", "Start", "Up", "Down", "Left", "Right", "Speed", "HoldSpeed", "SignalCome", "SignalWait", "Menu"]
const PULSES := ["Speed", "SignalCome", "SignalWait", "Menu"]
const SIGNAL_KEY_DEFAULTS := ["1", "2"] # "" when the player already put another job on the key
const SIGNAL_CFG := ["signal_come_key", "signal_wait_key",]
const SPEED_KEY_DEFAULT := "Tab"
const HOLD_KEY_DEFAULT := "Space" # "" when the player already put another job on it
# The keyboard's game keys when the player has not chosen (main.gd KEYS is the same table the other way round): physical keys
const KEY_DEFAULTS := {"A": KEY_X, "B": KEY_Z, "Select": KEY_BACKSPACE, "Start": KEY_ENTER, "Right": KEY_RIGHT, "Left": KEY_LEFT, "Up": KEY_UP,
	"Down": KEY_DOWN, "R": KEY_S, "L": KEY_A}
# The one key no job can take: Esc is back / menu everywhere
const RESERVED_KEYS := [KEY_ESCAPE]
# Menus follow the pad's GBA A / B assignment: one button means "yes" everywhere.
# The one-line undo: set this to false and the menus go back to the bottom button = accept, the right one = cancel (the Xbox way).
const MENUS_FOLLOW_GBA := true
const BITS := {"A": 1, "B": 2, "Select": 4, "Start": 8, "Right": 16, "Left": 32, "Up": 64, "Down": 128, "R": 256, "L": 512}
# These four are preferences now (CATALOG below, Controls, Advanced); the constants are their defaults and the first catalog ids
const MENU_HOLD_S := 0.8 # Select + Start held this long open the menu (a pad without a Guide button)
const LISTEN_S := 8.0    # how long the assignment mode waits for a press
const TOAST_MAX_W := 560.0 # units; the text wraps beyond it
const AXIS_ON := 0.5     # an axis assigned to a GBA button counts as pressed beyond this
const AXIS_ASSIGN := 0.6 # and is taken by the assignment mode beyond this

# id; kind: bool / choice (values: [[value, label], ...]) / range (min, max, step, unit); default (same shape as touch_prefs.gd)
const CATALOG: Array[Dictionary] = [
	{"id": "layout", "kind": "choice", "default": "position", "label": "Button layout",
		"values": [["position", "Nintendo way: Circle accepts, Cross goes back (by position: the bottom button is B, the one to its right is A)"],
			["label", "Sony and Xbox way: Cross accepts, Circle goes back (by label: the A button is A, the B button is B)"]]},
	{"id": "hide_touch", "kind": "bool", "default": true, "label": "Hide the touch keys while a controller is in use", "desc": "Touching the screen shows them again."},
	{"id": "deadzone", "kind": "range", "default": 50, "min": 20, "max": 80, "step": 5, "unit": "%", "label": "Dead zone of the left stick"},
	{"id": "menu_hold_s", "kind": "range", "default": MENU_HOLD_S, "min": 0.4, "max": 2.0, "step": 0.1, "unit": " s", "label": "Hold Select + Start this long to open the menu"},
	{"id": "listen_s", "kind": "range", "default": int(LISTEN_S), "min": 4, "max": 15, "step": 1, "unit": " s", "label": "Wait this long for a press when assigning a button"},
	{"id": "axis_on", "kind": "range", "default": 50, "min": 30, "max": 90, "step": 5, "unit": "%", "label": "How far a trigger or stick axis is pushed to count as pressed"},
	{"id": "axis_assign", "kind": "range", "default": 60, "min": 40, "max": 90, "step": 5, "unit": "%", "label": "How far an axis is pushed to be taken when assigning a button"},
]

# What every GBA key is bound to by default. "b:N" is joypad button N, "a:N:+" / "a:N:-" is axis N pushed that way.
# The face buttons depend on the layout option; the rest is the same (Godot's JOY_BUTTON_*: 4 Back, 6 Start, 9 and 10 the shoulders, 11-14 the D-pad).
const BASE := {"L": "b:9", "R": "b:10", "Select": "b:4", "Start": "b:6", "Up": "b:11", "Down": "b:12", "Left": "b:13", "Right": "b:14", "Speed": "b:8", "HoldSpeed": "a:5:+", "SignalCome": "", "SignalWait": "", "Menu": "b:5"}
const BUTTON_NAMES := {
	0: "A / Cross (bottom)", 1: "B / Circle (right)", 2: "X / Square (left)", 3: "Y / Triangle (top)", 4: "Back / View / Share", 5: "Guide / Home",
	6: "Start / Menu / Options", 7: "Left stick click", 8: "Right stick click", 9: "LB / L1", 10: "RB / R1",
	11: "D-pad up", 12: "D-pad down", 13: "D-pad left", 14: "D-pad right", 15: "Misc", 20: "Touchpad",
}
const AXIS_NAMES := {2: "Right stick X", 3: "Right stick Y", 4: "LT / L2", 5: "RT / R2"}

var values := {}     # option id -> value
var maps := {}       # controller GUID -> {GBA key: token} (only what the player reassigned)
var devices := {}    # device id -> {name, guid, known}
var in_use := false  # a controller was used since the screen was last touched
var _pads_mask := 0       # the controllers' own key mask
var mask: int:       # mGBA key mask held on the controllers, and on this seat's phone
	get:
		var ph: Node = PhoneControl.instance
		return _pads_mask | (int(ph.call("mask_of", Seats.cur())) if ph != null else 0)
	set(v):
		_pads_mask = v
var listening := ""  # the action (a GBA key or "Speed") the next press is assigned to ("" when not assigning)
var speed_key := SPEED_KEY_DEFAULT # the keyboard key of the Speed button (a name OS.get_keycode_string gives)
var hold_key := HOLD_KEY_DEFAULT # the keyboard key held to fast-forward, "" for none
var signal_keys: Array = SIGNAL_KEY_DEFAULTS.duplicate() # the keyboard key of each quick signal, "" for none
var keys := {}       # the keyboard map the player changed: GBA key -> physical keycode (only what differs from KEY_DEFAULTS; [keyboard] map in the cfg)
var key_target := "" # the action the next key pressed is assigned to (a GBA key or "Speed"; "" when not listening for a key)
var key_listening: bool: # the next key pressed is assigned (to the Speed key or to a game key)
	get:
		return key_target != ""
var last_input := "" # what the last button, axis push or key was ("Button 17", "Axis 6 +", "Key F"): the support line of the Controller page
var last_device := -1
var last_input_device := -1 # the controller the "Last input" came from (-1: a key), so two pads of one model can be told apart
# Several players on one PC (seats.gd): the controllers this window listens to. All of them by default (as before); or only the ones
# ticked on the Controller page, kept for this session (not in the cfg) by identity: GUID + serial number when the system gives one,
# else GUID + the controller's place among the connected ones of that model. Input.ignore_joypad_on_unfocused_application stays off:
# windows side by side are played at once, each by its own pad.
var listen_all := true
# Each window its own pad: with two or three windows on one PC the first keeps listening to every pad, except
# the ones another window ticked; a later window listens only to the pad assigned to it, and to none until one is. 0 = no rule (one window
# alone, a phone, the checks); else this window's seat number (main.gd sets it once the seat is taken). The ticks reach the other windows
# through user://seats/<n>.pads (Seats.pads_path), polled once a second.
var window_seat := 0
var _elsewhere := {} # identity -> true: a pad another open window has ticked (the first window does not listen to it)
var _poll_left := 0.0
var _notice_at := -100000 # ticks of the last "this window has no controller" notice (so a mashed button does not repeat it)
const NOTICE_GAP_MS := 8000
# Several seats in one process: the keyboard belongs to one pad (a shell gives it to the seat that has the focus); the others read 0
var keyboard_owner := true
# Which of the connected pads this instance takes when one appears (device id -> bool); empty = every one, as with one seat
var pad_filter := Callable()
# Two players in one window: the menus' A / B pair per pad. The InputMap is the process's, so with this on, the pad events of ui_accept and
# ui_cancel are written one per device of this instance with ITS pair (a seat's pad layout no longer leaks into the other seat's menus).
var pair_by_device := false
var ticked := {} # identity -> true
var toast_text := ""
var cfg: ConfigFile
var config_path := ""

var _down := {}      # device -> {button: true}
var _axes := {}      # device -> {axis: value}
var _listen_left := 0.0
var _hold := 0.0
var _hold_fired := false
var _pulse_axis := {} # "device:action" -> true while the axis assigned to Speed / Menu is held (one order per push)
var _toast: Label
var toast_panel: PanelContainer # the toast's box (the checks)
var _toast_left := 0.0


func _init() -> void:
	for e in CATALOG:
		values[e.id] = e.default


func _ready() -> void:
	ensure_ui_events()
	permissive_android()
	sync_ui_buttons()
	Input.joy_connection_changed.connect(_on_connection)
	get_tree().node_added.connect(_on_node_added)
	for d in Input.get_connected_joypads():
		if _takes(d):
			add_device(d, Input.get_joy_name(d), Input.get_joy_guid(d), false)


func _takes(device: int) -> bool:
	return not pad_filter.is_valid() or pad_filter.call(device) == true


func _exit_tree() -> void:
	_scopes.erase(get_instance_id())
	_pairs.erase(get_instance_id())


# The app's own file window (where the system has none to offer) closes on Esc only (ui_close_dialog), and it is a window of its own, so
# no screen sees its pad events: B (ui_cancel) cancels it here, for every place that opens one.
func _on_node_added(n: Node) -> void:
	if not n is FileDialog:
		return
	var d := n as FileDialog
	d.window_input.connect(func(e: InputEvent):
		if e is InputEventJoypadButton and e.is_action_pressed("ui_cancel") and d.visible and listens_to(e.device):
			d.set_input_as_handled()
			d.hide()
			d.canceled.emit())


## The menus are moved by Godot's ui_* actions. A build is meant to have the pad's buttons and stick in them already; where it does not
## (the headless check shows 4.7 without them) they are added here, so a screen is always reachable with the D-pad, the left stick, A and B.
static func ensure_ui_events() -> void:
	var buttons := {"ui_accept": JOY_BUTTON_A, "ui_cancel": JOY_BUTTON_B, "ui_up": JOY_BUTTON_DPAD_UP, "ui_down": JOY_BUTTON_DPAD_DOWN,
		"ui_left": JOY_BUTTON_DPAD_LEFT, "ui_right": JOY_BUTTON_DPAD_RIGHT}
	for action in buttons:
		if InputMap.has_action(action) and not InputMap.action_get_events(action).any(func(e): return e is InputEventJoypadButton):
			var e := InputEventJoypadButton.new()
			e.button_index = buttons[action]
			InputMap.action_add_event(action, e)
	var sticks := {"ui_up": [JOY_AXIS_LEFT_Y, -1.0], "ui_down": [JOY_AXIS_LEFT_Y, 1.0], "ui_left": [JOY_AXIS_LEFT_X, -1.0], "ui_right": [JOY_AXIS_LEFT_X, 1.0]}
	for action in sticks:
		if InputMap.has_action(action) and not InputMap.action_get_events(action).any(func(e): return e is InputEventJoypadMotion):
			var m := InputEventJoypadMotion.new()
			m.axis = sticks[action][0]
			m.axis_value = sticks[action][1]
			InputMap.action_add_event(action, m)


## The pad events of ui_accept / ui_cancel are rebuilt from a map of tokens: A is "yes" and B is "back" in the menus too (the
## project default is the Xbox way: bottom button accept, right button cancel, while in the game "by position" makes the right button GBA A).
static func apply_ui_buttons(map: Dictionary) -> void:
	var plan := {"ui_accept": map["A"], "ui_cancel": map["B"]} if MENUS_FOLLOW_GBA else {"ui_accept": "b:0", "ui_cancel": "b:1"}
	for action in plan:
		if not InputMap.has_action(action):
			continue
		for e in InputMap.action_get_events(action):
			if e is InputEventJoypadButton or e is InputEventJoypadMotion:
				InputMap.action_erase_event(action, e)
		var p: PackedStringArray = (plan[action] as String).split(":")
		if p[0] == "b":
			var b := InputEventJoypadButton.new()
			b.button_index = int(p[1])
			InputMap.action_add_event(action, b)
		else:
			var m := InputEventJoypadMotion.new()
			m.axis = int(p[1])
			m.axis_value = 1.0 if p[2] == "+" else -1.0
			InputMap.action_add_event(action, m)


## The map the menus follow: the controller used last, else the layout's defaults. Called when the layout, an assignment, the controller used
## last or the set of controllers changes. Only a node in the tree touches the global InputMap (the checks make loose ones).
func sync_ui_buttons() -> void:
	if is_inside_tree():
		apply_ui_buttons(bindings_for(active_guid()) if attached() else default_map(values.layout))
		# the InputMap is the process's: with several instances its ui_* pad events answer to the union of what each one listens to
		_scopes[get_instance_id()] = {"only": ui_devices(), "filtered": not (listen_all and _elsewhere.is_empty())}
		var only := []
		var filtered := true
		for k in _scopes:
			if not _scopes[k].filtered:
				filtered = false
			for d in _scopes[k].only:
				if d not in only:
					only.append(d)
		scope_ui_events(only, filtered, _ui_templates)
		if pair_by_device:
			var map := bindings_for(active_guid()) if attached() else default_map(values.layout)
			_pairs[get_instance_id()] = {"devices": devices.keys(), "accept": map["A"] if MENUS_FOLLOW_GBA else "b:0",
				"cancel": map["B"] if MENUS_FOLLOW_GBA else "b:1"}
		else:
			_pairs.erase(get_instance_id())
		if not _pairs.is_empty():
			apply_device_pairs()


# The pad events of every ui_* action answer only to the controllers this window listens to (one copy per device), or to all of them
# (device -1). Godot's InputMap matches an event's device, so another window's pad no longer moves this window's menus. Previously the
# events added here had device 0 (a new InputEvent's default): only the first controller could press or go back in the menus.
var _ui_templates := {} # action -> the pad events it had, device-free (kept when "only" has no controller ticked); one set per instance
static var _scopes := {} # instance id -> {only, filtered}: what each Gamepad in the tree listens to
static var _shared_templates := {} # the templates of a call that passes none (the checks)
const ACTIONS_WITH_PAIRS := [&"ui_accept", &"ui_cancel"]
static var _pairs := {} # instance id -> {devices, accept, cancel}: the instances that keep their own menu pair per device


## Every device named in _pairs gets its own ui_accept / ui_cancel pad event (its instance's tokens); the others' events stay as scope_ui_events
## left them, minus the generic pad events of those two actions (an event with device -1 would answer to every pad, whatever its seat).
static func apply_device_pairs() -> void:
	var by_dev := {}
	for k in _pairs:
		for d in _pairs[k].devices:
			by_dev[d] = _pairs[k]
	for action in ACTIONS_WITH_PAIRS:
		if not InputMap.has_action(action):
			continue
		for e in InputMap.action_get_events(action):
			if e is InputEventJoypadButton or e is InputEventJoypadMotion:
				InputMap.action_erase_event(action, e)
		for d in by_dev:
			var p: PackedStringArray = (by_dev[d]["accept" if action == "ui_accept" else "cancel"] as String).split(":")
			var ev: InputEvent
			if p[0] == "b":
				ev = InputEventJoypadButton.new()
				ev.button_index = int(p[1])
			else:
				ev = InputEventJoypadMotion.new()
				ev.axis = int(p[1])
				ev.axis_value = 1.0 if p[2] == "+" else -1.0
			ev.device = d
			InputMap.action_add_event(action, ev)

static func scope_ui_events(only: Array, filtered: bool, templates: Dictionary = _shared_templates) -> void:
	for action in InputMap.get_actions():
		if not String(action).begins_with("ui_"):
			continue
		var found := []
		var keys := {}
		for e in InputMap.action_get_events(action):
			if e is InputEventJoypadButton or e is InputEventJoypadMotion:
				InputMap.action_erase_event(action, e)
				var k := ("b%d" % e.button_index) if e is InputEventJoypadButton else ("a%d%s" % [e.axis, "+" if e.axis_value > 0.0 else "-"])
				if not keys.has(k):
					keys[k] = true
					var t: InputEvent = e.duplicate()
					t.device = -1
					found.append(t)
		if not found.is_empty():
			templates[action] = found
		for t in templates.get(action, []):
			for d in (only if filtered else [-1]):
				var c: InputEvent = t.duplicate()
				c.device = d
				InputMap.action_add_event(action, c)


# True where Android's own pad handling is in play (a test seam: force_android)
static var force_android := false

static func is_android() -> bool:
	return force_android or OS.has_feature("android")


static func permissive_android() -> bool:
	if not is_android():
		return false
	Input.remove_joy_mapping("Default Android Gamepad")
	return true


## Where the preferences are kept: reads them now, and writes them back (cfg.save) whenever they change
func setup(c: ConfigFile, path: String) -> void:
	cfg = c
	config_path = path
	load_from(c)


# ---- preferences ---------------------------------------------------------------------------------------------------------------

static func entry(id: String) -> Dictionary:
	for e in CATALOG:
		if e.id == id:
			return e
	return {}


func value(id: String) -> Variant:
	return values[id]


func _axis_on() -> float:
	return float(values.axis_on) / 100.0


func _axis_assign() -> float:
	return float(values.axis_assign) / 100.0


func set_value(id: String, v: Variant) -> void:
	var e := entry(id)
	if not e.is_empty():
		values[id] = _clean(e, v)
		_recompute()
		sync_ui_buttons()
		persist()


## A hand-edited cfg: an unknown value is replaced by the default, a number is clamped, a bad token is dropped
func load_from(c: ConfigFile) -> void:
	for e in CATALOG:
		values[e.id] = _clean(e, c.get_value(SECTION, e.id, e.default))
	maps = {}
	var raw: Variant = c.get_value(SECTION, "maps", {})
	if raw is Dictionary:
		for g in raw:
			if g is String and raw[g] is Dictionary:
				for k in raw[g]:
					if k in ACTIONS and valid_token(raw[g][k]):
						if not maps.has(g):
							maps[g] = {}
						maps[g][k] = raw[g][k]
	keys = {}
	var kraw: Variant = c.get_value(KEY_SECTION, "map", {}) # a cfg written has none: today's keys
	if kraw is Dictionary:
		for a in kraw:
			if a is String and a in GBA and valid_key_token(kraw[a]) and key_of_token(kraw[a]) != KEY_DEFAULTS[a]:
				keys[a] = key_of_token(kraw[a])
	hold_key = "" # decided below, once the keys that come first are known
	speed_key = SPEED_KEY_DEFAULT # a cfg without the key (from an older build) or with a bad one keeps the default
	var sk: Variant = c.get_value(SECTION, "speed_key", SPEED_KEY_DEFAULT)
	if sk is String and speed_key_ok(keycode_of(sk)):
		speed_key = sk
	for a in keys.keys(): # a game key the Speed key sits on (a hand-edited cfg) goes back to its default
		if keys[a] == speed_keycode():
			keys.erase(a)
	var hk: Variant = c.get_value(SECTION, "hold_key", HOLD_KEY_DEFAULT)
	hold_key = hk if hk is String and hk != "" and hold_key_ok(keycode_of(hk)) else "" # the default never takes a key already in use
	signal_keys = ["", ""] # decided last: every other job comes first
	for i in SIGNAL_ACTIONS.size():
		var gk: Variant = c.get_value(SECTION, SIGNAL_CFG[i], SIGNAL_KEY_DEFAULTS[i])
		if gk is String and gk != "" and signal_key_ok(i, keycode_of(gk)):
			signal_keys[i] = gk
	_recompute()
	sync_ui_buttons()


func save_to(c: ConfigFile) -> void:
	for id in values:
		c.set_value(SECTION, id, values[id])
	c.set_value(SECTION, "maps", maps)
	c.set_value(SECTION, "speed_key", speed_key)
	c.set_value(SECTION, "hold_key", hold_key)
	for i in SIGNAL_ACTIONS.size():
		c.set_value(SECTION, SIGNAL_CFG[i], signal_keys[i])
	var tokens := {}
	for a in keys:
		tokens[a] = "k:%d" % keys[a]
	c.set_value(KEY_SECTION, "map", tokens)


func persist() -> void:
	_yield_signal_keys()
	if cfg != null:
		save_to(cfg)
		preload("res://portal.gd").save_cfg(cfg, config_path) # atomic: a crash never leaves it half-written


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
			if not (v is int or v is float):
				return e.default
			if e.step is float: # a tenth of a second: kept as a float, snapped to its step
				return snappedf(clampf(float(v), float(e.min), float(e.max)), float(e.step))
			return clampi(roundi(v), e.min, e.max)


static func valid_token(t: Variant) -> bool:
	if not t is String:
		return false
	var p: PackedStringArray = (t as String).split(":")
	if p.size() == 2 and p[0] == "b":
		return p[1].is_valid_int() and int(p[1]) >= 0 and int(p[1]) < 64
	return p.size() == 3 and p[0] == "a" and p[1].is_valid_int() and int(p[1]) >= 0 and int(p[1]) < 16 and (p[2] == "+" or p[2] == "-")


static func default_map(layout: String) -> Dictionary:
	var m := BASE.duplicate()
	m["A"] = "b:1" if layout == "position" else "b:0"
	m["B"] = "b:0" if layout == "position" else "b:1"
	return m


const ANDROID_EXTRA := {15: "L2", 16: "R2", 17: "C", 18: "Z"}
# Face buttons by SDL position (0 bottom, 1 right, 2 left, 3 top); letters are not translated, the symbols are
const FACE_LETTERS := {"xbox": ["A", "B", "X", "Y"], "nintendo": ["B", "A", "Y", "X"]}
const SHOULDERS := {"xbox": ["LB", "RB", "LT", "RT"], "sony": ["L1", "R1", "L2", "R2"], "nintendo": ["L", "R", "ZL", "ZR"]}


## The family a pad belongs to, from the USB vendor id (desktop) or the name (Android and the rest): "xbox", "sony", "nintendo" or ""
## (unknown: the generic names stay). Most 8BitDo pads are printed like a Nintendo pad (A to the right, B at the bottom), the Ultimate excepted.
static func family_of(vendor: int, dev_name: String) -> String:
	var n := dev_name.to_lower()
	if n.contains("8bitdo") or vendor == 0x2dc8:
		return "xbox" if n.contains("ultimate") else "nintendo"
	if vendor == 0x045e or n.contains("xbox") or n.contains("x-box") or n.contains("microsoft"):
		return "xbox"
	var sony := ["dualshock", "dualsense", "playstation", "wireless controller", "ps3", "ps4", "ps5"]
	if vendor == 0x054c or sony.any(func(w): return n.contains(w)):
		return "sony"
	if vendor == 0x057e or n.contains("pro controller") or n.contains("joy-con") or n.contains("nintendo") or n.contains("switch"):
		return "nintendo"
	return ""


static func _serial_of(device: int) -> String:
	if not Input.get_connected_joypads().has(device):
		return ""
	return str(Input.get_joy_info(device).get("serial_number", ""))


static func _vendor_of(device: int) -> int:
	if not Input.get_connected_joypads().has(device):
		return 0 # not a device the engine knows (a check's pad): nothing to ask
	var t := str(Input.get_joy_info(device).get("vendor_id", 0))
	if t.is_valid_int():
		return int(t)
	return t.hex_to_int() if t.is_valid_hex_number(true) else 0


# The printed name of a face button of a family (index 0..3 in SDL's order), "" for the generic names
static func _face_name(family: String, index: int) -> String:
	var pos: String = [Lang.t("%s (bottom)"), Lang.t("%s (right)"), Lang.t("%s (left)"), Lang.t("%s (top)")][index]
	if family == "sony":
		return pos % [Lang.t("Cross"), Lang.t("Circle"), Lang.t("Square"), Lang.t("Triangle")][index]
	return pos % FACE_LETTERS[family][index] if FACE_LETTERS.has(family) else ""


static func _family_button(family: String, index: int) -> String:
	if index <= 3:
		return _face_name(family, index)
	if not SHOULDERS.has(family):
		return ""
	match index:
		4:
			return {"xbox": Lang.t("View"), "sony": Lang.t("Share / Create"), "nintendo": Lang.t("Minus (-)")}[family]
		5:
			return {"xbox": Lang.t("Xbox button"), "sony": Lang.t("PS button"), "nintendo": Lang.t("Home")}[family]
		6:
			return {"xbox": Lang.t("Menu button"), "sony": Lang.t("Options"), "nintendo": Lang.t("Plus (+)")}[family]
		9:
			return SHOULDERS[family][0]
		10:
			return SHOULDERS[family][1]
	return ""


static func token_text(token: String, family := "") -> String:
	if token == "":
		return Lang.t("Not assigned")
	var p := token.split(":")
	if p[0] == "b":
		var idx := int(p[1])
		var fam := _family_button(family, idx)
		if fam != "":
			return fam
		if is_android() and ANDROID_EXTRA.has(idx):
			return ANDROID_EXTRA[idx]
		if is_android() and idx >= 20 and idx <= 35:
			return Lang.t("Button %s") % (idx - 19) # Android's BUTTON_1..16
		if idx >= 16 and idx <= 19:
			return Lang.t("Paddle %s") % (idx - 15)
		return Lang.t(BUTTON_NAMES[idx]) if BUTTON_NAMES.has(idx) else Lang.t("Button %s") % p[1]
	var axis := int(p[1])
	if (axis == 4 or axis == 5) and SHOULDERS.has(family):
		return SHOULDERS[family][axis - 2]
	if axis == 4 or axis == 5:
		return Lang.t(AXIS_NAMES[axis])
	return "%s %s" % [Lang.t(AXIS_NAMES[axis]) if AXIS_NAMES.has(axis) else Lang.t("Axis %s") % p[1], p[2]]


## The GUID a controller's assignments are kept under ("unknown" when the system gave none)
static func guid_key(guid: String) -> String:
	return guid if guid != "" else "unknown"


## Every GBA key's token for this controller: the default of the layout, with what the player reassigned on top
func bindings_for(guid: String) -> Dictionary:
	var m := default_map(values.layout)
	var own: Dictionary = maps.get(guid_key(guid), {})
	m.merge(own, true)
	if not own.has(HOLD): # the default never takes a button the player gave to something else
		for k in own:
			if own[k] == m[HOLD]:
				m[HOLD] = ""
	return m


static func keycode_of(key_name: String) -> int:
	return OS.find_keycode_from_string(key_name)


## A key any job may take: a real key that is not Esc (back / menu)
static func key_ok(code: int) -> bool:
	return code != KEY_NONE and (code & KEY_MODIFIER_MASK) == 0 and not code in RESERVED_KEYS


## A key the Speed button may take: a valid key that no game key sits on
func speed_key_ok(code: int) -> bool:
	return key_ok(code) and not is_game_key(code) and (hold_key == "" or code != hold_keycode())


## A key the hold action may take: no game key and not the Speed key
func hold_key_ok(code: int) -> bool:
	return key_ok(code) and not is_game_key(code) and code != speed_keycode()


func hold_keycode() -> int:
	return keycode_of(hold_key) if hold_key != "" else KEY_NONE


## True for any event of the hold key (main.gd keeps it from the focused control while the game is up)
func is_hold_key(event: InputEvent) -> bool:
	return hold_key != "" and event is InputEventKey and not key_listening and event.keycode == hold_keycode()


## Whether the hold-to-fast-forward key or button is down right now (read every frame: letting go is all it takes)
func hold_speed() -> bool:
	if listening != "" or key_listening or _typing():
		return false
	if keyboard_owner and hold_key != "" and Input.is_key_pressed(hold_keycode()):
		return true
	for dev in devices:
		if listens_to(dev) and _held(dev, bindings_for(devices[dev].guid)[HOLD]):
			return true
	return false


## A key a game key may take: a valid key that is not the Speed key
func game_key_ok(code: int) -> bool:
	if hold_key != "" and (code == hold_keycode() or logical_of(code) == hold_keycode()):
		return false
	return key_ok(code) and code != speed_keycode() and logical_of(code) != speed_keycode()


func speed_keycode() -> int:
	return keycode_of(speed_key)


## True for the press of the Speed key (the event main.gd turns into a step of the cycle)
func is_speed_key(event: InputEvent) -> bool:
	return event is InputEventKey and event.pressed and not event.echo and not key_listening and event.keycode == speed_keycode()


func reset_hold_key() -> void:
	hold_key = HOLD_KEY_DEFAULT if hold_key_ok(keycode_of(HOLD_KEY_DEFAULT)) else ""
	key_target = ""
	persist()
	changed.emit()


func reset_speed_key() -> void:
	var before := speed_keycode()
	speed_key = SPEED_KEY_DEFAULT
	for a in keys: # a game key put on Tab meanwhile takes the key Speed leaves: one key, one job
		if keys[a] == speed_keycode():
			keys[a] = before
	if speed_keycode() == hold_keycode():
		hold_key = ""
	key_target = ""
	persist()
	changed.emit()


# ---- the keyboard map ---------------------------------------------------------------------------------------------

static func valid_key_token(t: Variant) -> bool:
	if not t is String or not (t as String).begins_with("k:"):
		return false
	var n: String = (t as String).substr(2)
	return n.is_valid_int() and key_ok(int(n)) and OS.get_keycode_string(int(n)) != ""


static func key_of_token(t: String) -> int:
	return int(t.substr(2))


## The key a physical position makes on the layout in use (A is Q on a French keyboard); KEY_NONE where the display server cannot say (headless)
static func logical_of(code: int) -> int:
	return KEY_NONE if DisplayServer.get_name() == "headless" else DisplayServer.keyboard_get_keycode_from_physical(code)


## The physical key of a key event (a platform that gives none is read by its logical key)
static func phys_of(event: InputEventKey) -> int:
	return event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode


## What the player calls a physical key: its name on the layout in use (A is Q on a French keyboard), the code's own name when the system gives none
static func key_label(code: int) -> String:
	if code == KEY_BACKSPACE:
		return Lang.t("Backspace")
	if code == KEY_ENTER:
		return Lang.t("Enter")
	var logical := logical_of(code)
	var named := OS.get_keycode_string(logical if logical != KEY_NONE else code)
	return named if named != "" else OS.get_keycode_string(code)


## The physical key a GBA key reads (the player's, else the default)
func key_code(action: String) -> int:
	return keys.get(action, KEY_DEFAULTS[action])


## True when a game key reads this key (given as a physical key or as the logical key it makes on this layout)
func is_game_key(code: int) -> bool:
	for a in GBA:
		var c := key_code(a)
		if c == code or logical_of(c) == code:
			return true
	return false


## False while a key is being assigned, or when the player put a job of the game on this one: the app's own F keys leave it alone then
func is_free_key(code: int) -> bool:
	return not (key_listening or is_game_key(code) or speed_keycode() == code or (hold_key != "" and hold_keycode() == code) \
		or signal_keycode(0) == code or signal_keycode(1) == code)


## The keyboard's mask now: every game key held (main.gd ORs it with the touch keys' and the pads')
func keyboard_mask() -> int:
	if not keyboard_owner:
		return 0
	var m := 0
	for a in GBA:
		if Input.is_physical_key_pressed(key_code(a)):
			m |= BITS[a]
	return m


## physical keycode -> mGBA mask, the shape main.gd KEYS has (the tutorial and the checks read it)
func key_masks() -> Dictionary:
	var out := {}
	for a in GBA:
		out[key_code(a)] = out.get(key_code(a), 0) | BITS[a]
	return out


func set_game_key(action: String, code: int) -> bool:
	if not action in GBA or not game_key_ok(code):
		return false
	if code == KEY_DEFAULTS[action]:
		keys.erase(action)
	else:
		keys[action] = code
	persist()
	return true


func reset_keys() -> void:
	keys.clear()
	if is_game_key(speed_keycode()): # the game's keys come first, as in load_from: one key, one job
		speed_key = SPEED_KEY_DEFAULT
	if hold_key != "" and not hold_key_ok(hold_keycode()):
		hold_key = ""
	key_target = ""
	persist()
	changed.emit()


func reset_map(guid: String) -> void:
	maps.erase(guid_key(guid))
	_recompute()
	sync_ui_buttons()
	persist()
	changed.emit()


# ---- controllers ---------------------------------------------------------------------------------------------------------------

## vendor: the USB vendor id when the caller knows it (the checks), else Godot is asked
## serial: the serial number when the caller knows it (the checks), else Godot is asked
func add_device(device: int, dev_name: String, guid: String, announce := true, vendor := -1, serial := "") -> void:
	permissive_android()
	var shown := dev_name if dev_name != "" else Lang.t("Controller %d") % device
	# On Android every pad outside the database is raw (the fallback mapping is removed), which is normal there: only a desktop
	# joystick SDL cannot map is "not in the system's list"
	devices[device] = {"name": shown, "guid": guid, "known": Input.is_joy_known(device) or is_android(),
		"family": family_of(vendor if vendor >= 0 else _vendor_of(device), dev_name), "serial": serial if serial != "" else _serial_of(device)}
	if maybe_none(device):
		devices[device].silent = true
	if announce:
		_say(Lang.t("Controller connected: %s") % devices[device].name)
	sync_ui_buttons()
	changed.emit()


func remove_device(device: int) -> void:
	if devices.has(device):
		_say(Lang.t("Controller disconnected: %s") % devices[device].name)
	devices.erase(device)
	_down.erase(device)
	_axes.erase(device)
	if devices.is_empty():
		in_use = false
	_recompute()
	sync_ui_buttons()
	changed.emit()


func _on_connection(device: int, connected: bool) -> void:
	if connected and not _takes(device):
		return
	if connected:
		add_device(device, Input.get_joy_name(device), Input.get_joy_guid(device))
	else:
		remove_device(device)


## A controller somebody can play with is connected
func present() -> bool:
	for d in devices:
		if not devices[d].get("silent", false):
			return true
	return false


## The system names one, played with or not: what Settings lists
func attached() -> bool:
	return not devices.is_empty()


static func maybe_none(device: int) -> bool:
	return not is_android() and Input.get_connected_joypads().has(device) and not Input.is_joy_known(device)


## The input of a device that answers for it: a button, or a stick well off its centre
static func speaks(e: InputEvent) -> bool:
	return (e is InputEventJoypadButton and e.pressed) or (e is InputEventJoypadMotion and absf(e.axis_value) >= 0.6)


func _wake(e: InputEvent) -> void:
	if speaks(e) and devices[e.device].get("silent", false):
		devices[e.device].erase("silent")
		sync_ui_buttons()
		changed.emit()


## The controller the assignments on screen belong to: the one used last, else the first (of those this window listens to, if any)
func active_device() -> int:
	if devices.has(last_device) and listens_to(last_device):
		return last_device
	for quiet in [false, true]:
		for d in devices:
			if listens_to(d) and devices[d].get("silent", false) == quiet:
				return d
	return devices.keys()[0] if not devices.is_empty() else -1


# ---- the controllers this window listens to ----------------------------------------------------------------------------------

## Who a controller is for the ticks: its model (GUID) and serial number, or without one its place among the connected pads of that model
func identity(device: int) -> String:
	var info: Dictionary = devices.get(device, {})
	var guid: String = info.get("guid", "")
	var serial: String = info.get("serial", "")
	if serial != "":
		return "%s/s:%s" % [guid, serial]
	var order := 0
	for d in devices:
		if d < device and devices[d].guid == guid and devices[d].get("serial", "") == "":
			order += 1
	return "%s/n:%d" % [guid, order]


func listens_to(device: int) -> bool:
	if listen_all:
		return _elsewhere.is_empty() or not _elsewhere.has(identity(device))
	return ticked.has(identity(device))


## A window that starts as a later window on the PC listens to no pad until one is ticked for it (Settings > Controller)
func start_window_rule(seat_n: int) -> void:
	window_seat = seat_n
	if seat_n > 1:
		listen_all = false
		ticked.clear()
	publish_ticks()
	refresh_elsewhere()


## Does this window have no pad of its own yet (it reads none)?
func has_no_pad() -> bool:
	return window_seat > 1 and not listen_all and ticked.is_empty()


## The ticks this window announces to the others: nothing while it listens to every pad
func publish_ticks() -> void:
	if window_seat <= 0 or not Seats.supported():
		return
	var path := Seats.pads_path(window_seat)
	if listen_all or ticked.is_empty():
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(ticked.keys()))
		f.close()


## The pads the other open windows have ticked (a window that is gone, or crashed, claims nothing: its lock is the proof it is open)
func refresh_elsewhere() -> void:
	var now := {}
	if window_seat > 0 and listen_all and Seats.supported():
		for n in range(1, Seats.MAX + 1):
			if n == window_seat or not Seats.taken(n):
				continue
			var path := Seats.pads_path(n)
			if not FileAccess.file_exists(path):
				continue
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
			if parsed is Array:
				for id in parsed:
					now[str(id)] = true
	if now.keys() != _elsewhere.keys():
		_elsewhere = now
		_filter_changed()


# A press from a pad this window ignores because it has none of its own: say how to pick one (once in a while)
func _notice_no_pad() -> void:
	if not has_no_pad() or Time.get_ticks_msec() - _notice_at < NOTICE_GAP_MS:
		return
	_notice_at = Time.get_ticks_msec()
	_say(Lang.t("This window has no controller yet. Open Settings > Controller and tick one for this window."))


## The number the Controller page shows for a controller (1, 2, ... in the order the system numbered them)
func number_of(device: int) -> int:
	var ids := devices.keys()
	ids.sort()
	return ids.find(device) + 1


## All (the default) or only the ticked ones. The first switch to "only" ticks the controller used last, the one in the player's hands.
func set_listen_all(on: bool) -> void:
	if on == listen_all:
		return
	listen_all = on
	if not on and ticked.is_empty() and devices.has(last_device):
		ticked[identity(last_device)] = true
	_filter_changed()


func set_listens(device: int, on: bool) -> void:
	if not devices.has(device):
		return
	if on:
		ticked[identity(device)] = true
	else:
		ticked.erase(identity(device))
	_filter_changed()


# A controller this window stops listening to lets go of its keys at once
func _filter_changed() -> void:
	publish_ticks()
	for d in devices:
		if not listens_to(d):
			_down.erase(d)
			_axes.erase(d)
	_recompute()
	sync_ui_buttons()
	changed.emit()


## The device ids the menus answer to: [] = all of them (each ui_* pad event then has device -1, as Godot's own do)
func ui_devices() -> Array:
	if listen_all and _elsewhere.is_empty():
		return []
	var out := []
	for d in devices:
		if listens_to(d):
			out.append(d)
	return out


func active_guid() -> String:
	return devices[active_device()].guid if attached() else ""


func active_name() -> String:
	return devices[active_device()].name if attached() else ""


func active_family() -> String:
	return devices[active_device()].get("family", "") if attached() else ""


func hides_touch() -> bool:
	return in_use and values.hide_touch == true


# ---- events --------------------------------------------------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if handle(event):
		get_viewport().set_input_as_handled()


## Takes one input event; true when it was taken by the assignment mode (nothing else should act on it)
func handle(event: InputEvent) -> bool:
	if event is InputEventScreenTouch:
		if event.pressed:
			in_use = false # the screen was touched: the touch keys come back
		return false
	if event is InputEventJoypadButton:
		var dev: int = event.device
		_seen(dev)
		_wake(event)
		if event.pressed:
			_note_input(Lang.t("Button %s") % event.button_index, dev)
		if not listens_to(dev):
			if event.pressed:
				_notice_no_pad()
			return false # Another window's controller (its press still shows on "Last input", to tell the pads apart)
		if event.pressed:
			if listening != "":
				_assign(dev, "b:%d" % event.button_index)
				return true
			var map := bindings_for(devices[dev].guid)
			for a in PULSES:
				if map[a] == "b:%d" % event.button_index:
					_pulse(a)
			in_use = true
			_use(dev)
			if _type_by_pad(event):
				return true
		if not _down.has(dev):
			_down[dev] = {}
		if event.pressed:
			_down[dev][event.button_index] = true
		else:
			_down[dev].erase(event.button_index)
	elif event is InputEventJoypadMotion:
		var dev: int = event.device
		_seen(dev)
		_wake(event)
		if absf(event.axis_value) >= _axis_on():
			_note_input(Lang.t("Axis %s") % ("%d %s" % [event.axis, "+" if event.axis_value > 0.0 else "-"]), dev)
		if not listens_to(dev):
			return false
		if not _axes.has(dev):
			_axes[dev] = {}
		_axes[dev][event.axis] = event.axis_value
		if listening == "":
			var map := bindings_for(devices[dev].guid)
			for a in PULSES:
				if map[a].begins_with("a:"):
					var held := _held(dev, map[a])
					var pk := "%d:%s" % [dev, a]
					if held and not _pulse_axis.get(pk, false):
						_pulse(a)
					_pulse_axis[pk] = held
		if listening != "":
			if event.axis != JOY_AXIS_LEFT_X and event.axis != JOY_AXIS_LEFT_Y and absf(event.axis_value) >= _axis_assign(): # the left stick is always the directions
				_assign(dev, "a:%d:%s" % [event.axis, "+" if event.axis_value > 0.0 else "-"])
			return true
		if absf(event.axis_value) >= values.deadzone / 100.0:
			in_use = true
			_use(dev)
	elif event is InputEventKey:
		return _handle_key(event)
	else:
		return false
	_recompute()
	return listening != ""


# "Yes" on a text field opens the app's keyboard (pad_keyboard.gd): a pad has nothing else to type with
func _type_by_pad(event: InputEvent) -> bool:
	if not is_inside_tree() or not event.is_action_pressed("ui_accept") or get_tree().get_first_node_in_group(PadKeyboard.GROUP) != null:
		return false
	var f := get_viewport().gui_get_focus_owner()
	if f == null or not PadKeyboard.is_field(f):
		return false
	PadKeyboard.open(f)
	return true


# The controller used last (the menus follow its A / B)
func _use(dev: int) -> void:
	if last_device != dev:
		last_device = dev
		sync_ui_buttons()


## The name of an action that is not a GBA key, translated (the GBA keys keep their own)
static func action_name(k: String) -> String:
	match k:
		HOLD: return Lang.t("Fast-forward (hold)")
		SPEED: return Lang.t("Speed")
		"SignalCome": return "%s: %s" % [Lang.t("Quick signals"), Lang.t("Come here")]
		"SignalWait": return "%s: %s" % [Lang.t("Quick signals"), Lang.t("Wait")]
		MENU: return Lang.t("Menu")
	return k


# Speed, the quick signals and Menu are one-off orders, not held keys
func _pulse(action: String) -> void:
	if action == SPEED:
		speed_requested.emit()
	elif action in SIGNAL_ACTIONS:
		signal_requested.emit(SIGNAL_ACTIONS.find(action) + 1)
	else:
		menu_requested.emit()


# The last thing any controller or key sent, for the support line of the Controller page (a re-sent equal text changes nothing)
func _note_input(text: String, device := -1) -> void:
	if text != last_input or device != last_input_device:
		last_input = text
		last_input_device = device
		last_input_changed.emit()


func signal_keycode(i: int) -> int:
	return keycode_of(signal_keys[i]) if signal_keys[i] != "" else KEY_NONE


## A key a quick signal may take: no game key, not the Speed or the hold key, not the other signal's
func signal_key_ok(i: int, code: int) -> bool:
	return key_ok(code) and not is_game_key(code) and code != speed_keycode() and code != hold_keycode() and code != signal_keycode(1 - i)


## The quick signal (1-based) this key press sends, 0 for none
func signal_of_key(event: InputEvent) -> int:
	if not (event is InputEventKey and event.pressed and not event.echo) or key_listening or listening != "":
		return 0
	for i in SIGNAL_ACTIONS.size():
		if signal_keys[i] != "" and event.keycode == signal_keycode(i):
			return i + 1
	return 0


func reset_signal_key(i: int) -> void:
	var code := keycode_of(SIGNAL_KEY_DEFAULTS[i])
	signal_keys[i] = SIGNAL_KEY_DEFAULTS[i] if signal_key_ok(i, code) else ""
	key_target = ""
	persist()
	changed.emit()


# A signal's key gives way to any other job put on it
func _yield_signal_keys() -> void:
	for i in SIGNAL_ACTIONS.size():
		var code := signal_keycode(i)
		if code != KEY_NONE and (is_game_key(code) or code == speed_keycode() or code == hold_keycode()):
			signal_keys[i] = ""


# A key event: the assignment mode takes it; else a game key pressed on a hardware keyboard counts as use, like a pad press
func _handle_key(event: InputEventKey) -> bool:
	if event.pressed and not event.echo:
		_note_input(Lang.t("Key %s") % key_label(phys_of(event)))
	if key_listening:
		return _take_key(event)
	if listening != "":
		return _take_pad_row_key(event)
	if event.pressed and not event.echo and is_game_key(phys_of(event)) and not _typing():
		in_use = true # a keyboard on a phone: the touch keys step aside until the screen is touched
	return false


func _typing() -> bool:
	if not is_inside_tree():
		return false
	var f := get_viewport().gui_get_focus_owner()
	return f is LineEdit or f is TextEdit


# A controller that was plugged in before the portal looked (or whose connection event was missed)
func _seen(device: int) -> void:
	if not devices.has(device):
		add_device(device, Input.get_joy_name(device), Input.get_joy_guid(device), false)


func _held(device: int, token: String) -> bool:
	if token == "":
		return false
	var p := token.split(":")
	if p[0] == "b":
		return _down.get(device, {}).has(int(p[1]))
	return _axes.get(device, {}).get(int(p[1]), 0.0) * (1.0 if p[2] == "+" else -1.0) >= _axis_on()


func _recompute() -> void:
	var m := 0
	for dev in devices:
		if not listens_to(dev):
			continue
		var map := bindings_for(devices[dev].guid)
		for k in GBA:
			if _held(dev, map[k]):
				m |= BITS[k]
		var stick := Vector2(_axes.get(dev, {}).get(JOY_AXIS_LEFT_X, 0.0), _axes.get(dev, {}).get(JOY_AXIS_LEFT_Y, 0.0))
		m |= TouchPad.dir_mask(stick, values.deadzone / 100.0)
	mask = m


## Lets go of everything (the app lost the focus, or a controller left): a key must never stay held
func release_all() -> void:
	_down.clear()
	_axes.clear()
	_recompute()


# ---- assigning a button --------------------------------------------------------------------------------------------------------

## The next button (or trigger, or stick direction other than the left stick) pressed on any controller is assigned to this GBA key.
## A key pressed instead (a pad that acts as a keyboard) is assigned to that action on the keyboard map.
func listen(key: String) -> void:
	listening = key if key in ACTIONS else ""
	key_target = ""
	_listen_left = float(values.listen_s)
	changed.emit()


## The next key pressed becomes the Speed key (Esc cancels; a key a game key already uses is refused and the old one stays)
func listen_key(action := SPEED) -> void:
	listening = ""
	key_target = action if action == SPEED or action == HOLD or action in SIGNAL_ACTIONS or action in GBA else ""
	_listen_left = float(values.listen_s)
	changed.emit()


func _take_key(event: InputEventKey) -> bool:
	if not event.pressed or event.echo:
		return true # a release or a repeat while listening belongs to the assignment too
	var target := key_target
	key_target = ""
	_assign_key(target, event)
	changed.emit()
	return true


# A press while a pad row is waiting: Esc cancels, Menu has no key, Speed and the GBA keys take it as keyboard keys
func _take_pad_row_key(event: InputEventKey) -> bool:
	if not event.pressed or event.echo:
		return true
	var target := listening
	listening = ""
	if target != MENU:
		_assign_key(target, event)
	changed.emit()
	return true


func _assign_key(target: String, event: InputEventKey) -> void:
	if event.keycode == KEY_ESCAPE or event.physical_keycode == KEY_ESCAPE:
		return # Esc cancels (and is never a game key)
	if target == SPEED:
		if speed_key_ok(event.keycode):
			speed_key = OS.get_keycode_string(event.keycode)
			persist()
		else:
			_say(Lang.t("That key already has a job in the game. Pick another one."))
	elif target == HOLD:
		if hold_key_ok(event.keycode):
			hold_key = OS.get_keycode_string(event.keycode)
			persist()
		else:
			_say(Lang.t("That key already has a job in the game. Pick another one."))
	elif target in SIGNAL_ACTIONS:
		var i := SIGNAL_ACTIONS.find(target)
		if signal_key_ok(i, event.keycode):
			signal_keys[i] = OS.get_keycode_string(event.keycode)
			persist()
		else:
			_say(Lang.t("That key already has a job in the game. Pick another one."))
	elif not set_game_key(target, phys_of(event)):
		_say(Lang.t("That key already has a job in the game. Pick another one."))


func cancel_listen() -> void:
	if listening != "" or key_listening:
		listening = ""
		key_target = ""
		changed.emit()


func _assign(device: int, token: String) -> void:
	var key := guid_key(devices[device].guid)
	if not maps.has(key):
		maps[key] = {}
	maps[key][listening] = token
	if listening in PULSES and token.begins_with("a:"):
		_pulse_axis["%d:%s" % [device, listening]] = true # the push that assigned it is not an order
	listening = ""
	last_device = device
	_recompute()
	sync_ui_buttons()
	persist()
	changed.emit()


# ---- time ----------------------------------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	tick(delta)


func tick(delta: float) -> void:
	if (mask & 12) == 12: # Select + Start held
		_hold += delta
		if _hold >= float(values.menu_hold_s) and not _hold_fired:
			_hold_fired = true
			menu_requested.emit()
	else:
		_hold = 0.0
		_hold_fired = false
	if listening != "" or key_listening:
		_listen_left -= delta
		if _listen_left <= 0.0:
			cancel_listen()
	if window_seat > 0 and listen_all:
		_poll_left -= delta
		if _poll_left <= 0.0:
			_poll_left = 1.0
			refresh_elsewhere()
	if _toast_left > 0.0:
		_toast_left -= delta
		if _toast_left <= 0.0 and toast_panel != null:
			toast_panel.hide()


# Losing the focus lets go of everything, except in a window that listens only to its own pads: the window beside it takes the
# focus while this one is still played, and its pads' releases keep arriving (the unfocused window still gets pad events)
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or (what == NOTIFICATION_APPLICATION_FOCUS_OUT and listen_all):
		release_all()


# A toast at the top, over any screen (the lobby has no notice label of its own): the toast style (ui_theme.gd), centred, at most
# TOAST_MAX_W wide and wrapping, always inside the safe frame
func _say(text: String) -> void:
	toast_text = text
	_toast_left = float(UiPrefs.toast_secs())
	if not is_inside_tree():
		return
	if _toast == null:
		var layer := CanvasLayer.new()
		layer.layer = 100
		add_child(layer)
		var frame := SafeFrame.new()
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(frame)
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		frame.add_child(row)
		toast_panel = PanelContainer.new()
		toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		toast_panel.theme = UITheme.build() # the shared Theme: a live theme change restyles the toast
		toast_panel.theme_type_variation = "ToastPanel"
		row.add_child(toast_panel)
		_toast = Label.new()
		_toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
		toast_panel.add_child(_toast)
	_toast.text = text
	var view := get_viewport().get_visible_rect().size
	var pad := 2.0 * UITheme.toast_box().content_margin_left
	var room := SafeFrame.rect(view).size.x - pad
	var font: Font = _toast.get_theme_font("font")
	var want := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, _toast.get_theme_font_size("font_size")).x + 2.0
	_toast.custom_minimum_size.x = minf(want, minf(TOAST_MAX_W - pad, room))
	_toast.custom_minimum_size.y = 0.0
	toast_panel.reset_size()
	var was_hidden := not toast_panel.visible
	toast_panel.show()
	if was_hidden:
		Motion.fade_in(toast_panel) # 120 ms, skipped with reduce_motion


# ---- menus: a pad moves the focus, so a screen that opens must give it one -----------------------------------------------------

# The buttons of a screen in focus order
static func _buttons(n: Node, out: Array) -> Array:
	if n is BaseButton and n.is_visible_in_tree() and not n.disabled and n.focus_mode != Control.FOCUS_NONE:
		out.append(n)
	for c in n.get_children():
		_buttons(c, out)
	return out


## What names the control holding the focus inside root (its name when it has one, else its text), "" when none: pass it back to focus
static func focus_key(root: Control) -> String:
	if not root.is_inside_tree():
		return ""
	var f := root.get_viewport().gui_get_focus_owner()
	if f == null or not root.is_ancestor_of(f):
		return ""
	return String(f.name) if not String(f.name).begins_with("@") else (f.text if f is Button else "")


## Before the buttons inside `root` are built again: the Callable returned (call it after) puts the focus back on the button of the
## same name, else on the one now at the same place, and keeps the page where it was scrolled. Without it the control with the focus
## is freed and the next frame starts again from the top.
static func keep_focus(root: Control) -> Callable:
	var f: Control = root.get_viewport().gui_get_focus_owner() if root.is_inside_tree() else null
	if f == null or not root.is_ancestor_of(f):
		return func(): pass
	var key := focus_key(root)
	var at := _buttons(root, []).find(f)
	var ring := f.has_focus(true)
	var scroll: ScrollContainer = null
	var n := root.get_parent()
	while n != null and scroll == null:
		scroll = n as ScrollContainer
		n = n.get_parent()
	var pos := 0
	if scroll != null: # built again before the last one was put back: the place to keep is the one from before both
		pos = scroll.get_meta("keep_pos", scroll.scroll_vertical)
		scroll.set_meta("keep_pos", pos)
	return func():
		var all := _buttons(root, [])
		if all.is_empty():
			return
		var next: BaseButton = all[clampi(at, 0, all.size() - 1)]
		var off := all.size() # several buttons may read the same ("Load"): the one nearest the old place
		for i in all.size():
			var b: BaseButton = all[i]
			if key != "" and absi(i - at) < off and (String(b.name) == key or (b is Button and b.text == key)):
				next = b
				off = absi(i - at)
		next.grab_focus(not ring)
		if scroll != null:
			var tree := scroll.get_tree()
			(func():
				var last := NAN
				var still := 0
				for i in 20: # wrapped labels get their height some frames later: a row's place is wrong until it stops moving
					await tree.process_frame
					if not is_instance_valid(scroll) or not is_instance_valid(next):
						return
					var y := next.global_position.y - scroll.global_position.y + scroll.scroll_vertical
					still = still + 1 if y == last else 0
					last = y
					if still == 3:
						break
				if is_instance_valid(scroll) and is_instance_valid(next):
					scroll.remove_meta("keep_pos")
					scroll.scroll_vertical = pos
					if ring:
						await tree.process_frame # the rows move with the scroll only now
						if is_instance_valid(scroll) and is_instance_valid(next):
							scroll.ensure_control_visible(next)).call()


## Puts the focus on the control `keep` names inside root, else on its first button. Only while a controller is connected (a mouse or a
## touch screen has no use for a focus ring).
func focus(root: Control, keep := "") -> void:
	if not present() or not root.is_visible_in_tree():
		return
	var all := _buttons(root, [])
	for b: BaseButton in all:
		if keep != "" and (String(b.name) == keep or (b is Button and b.text == keep)):
			b.grab_focus()
			return
	if not all.is_empty():
		all[0].grab_focus()
