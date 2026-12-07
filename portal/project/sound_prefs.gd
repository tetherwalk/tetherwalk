# SPDX-License-Identifier: GPL-3.0-or-later

## The sound and window preferences of ONE window (a seat, seats.gd): the output device, mute, volume and full screen. Personal to this
## window, stored in the [sound] section of the seat's own portal.cfg (seat 1: user://portal.cfg; seats 2 and 3: user://seat<N>/portal.cfg),
## so two windows on one PC can play on different outputs, one muted, one on the TV in full screen. Never sent to the game or the partner.
## apply puts them on the engine (AudioServer's output device and Master bus, DisplayServer's window mode); main.gd calls it at start and
## the settings screen on every change. Same row format as touch_prefs.gd, drawn by the same code (settings_screen.gd _option_rows).
extends RefCounted

const Lang := preload("res://lang.gd")
const VoicePerm := preload("res://voice_perm.gd")

const SECTION := "sound"
const DEFAULT_DEVICE := "Default" # the name Godot gives the system's default output
const MIN_DB := -80.0

# The three category buses, each sending to Master (which keeps the general volume and the mute). Everything that makes sound sends to
# one of them: the game's players (main.gd, two_players.gd, phone_control.gd) to GAME_BUS, the alerts to UI_BUS, the voice chat's mix
# bus to VOICE_BUS. A bus can only send to a lower index and an unknown send silently falls back to Master, so ensure_buses makes
# them first, right after Master, and every sender calls it before it sets its send.
const GAME_BUS := "GameVol"
const UI_BUS := "UiVol"
const VOICE_BUS := "VoiceVol"
const CATEGORY_BUSES := {"volume_game": GAME_BUS, "volume_ui": UI_BUS, "volume_voice": VOICE_BUS} # setting id -> bus
# The game starts at 20 %: a test on two phones heard the voice chat clear over the game only with the game
# at 20 % and the voice at 100 %.

# id; kind: bool / choice (values: [[value, label], ...]) / range (min, max, step, unit); default. The device list is read from the
# audio server when the page is drawn (catalog), "Default" is the only fixed entry.
const CATALOG: Array[Dictionary] = [
	{"id": "device", "kind": "choice", "default": DEFAULT_DEVICE, "label": "Sound output device of this window", "raw": true,
		"values": [[DEFAULT_DEVICE, "Default"]]},
	{"id": "mute", "kind": "bool", "default": false, "label": "Mute this window's sound"},
	{"id": "volume", "kind": "range", "default": 100, "min": 0, "max": 100, "step": 5, "unit": "%", "label": "Volume"},
	{"id": "volume_game", "kind": "range", "default": 20, "min": 0, "max": 100, "step": 5, "unit": "%", "label": "Game volume"},
	{"id": "volume_ui", "kind": "range", "default": 100, "min": 0, "max": 100, "step": 5, "unit": "%", "label": "Interface sounds volume"},
	{"id": "volume_voice", "kind": "range", "default": 100, "min": 0, "max": 100, "step": 5, "unit": "%", "label": "Voice chat volume"},
	{"id": "fullscreen", "kind": "bool", "default": false, "label": "Full screen (F11 toggles it)"},
]

var values := {}


func _init() -> void:
	for e in CATALOG:
		values[e.id] = e.default


## Full screen is a desktop thing: a phone's window is already the whole screen
static func has_window() -> bool:
	return OS.has_feature("pc")


## The rows of the page: the device list is the audio server's, the full screen row is left out where there is no window to change and the
## voice chat volume where the build cannot record (voice_perm.gd)
static func catalog() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in CATALOG:
		if e.id == "fullscreen" and not has_window():
			continue
		if e.id == "volume_voice" and not VoicePerm.available():
			continue
		var row := e.duplicate(true)
		if e.id == "device":
			row["values"] = device_values()
		out.append(row)
	return out


## [[name, label], ...] of the outputs the system offers, "Default" first. The names are the system's own: the row is "raw" (not translated).
static func device_values() -> Array:
	var out := [[DEFAULT_DEVICE, Lang.t("Default")]]
	for d in AudioServer.get_output_device_list():
		if d != DEFAULT_DEVICE:
			out.append([d, d])
	return out


func value(id: String) -> Variant:
	return values[id]


func set_value(id: String, v: Variant) -> void:
	for e in CATALOG:
		if e.id == id:
			values[id] = _clean(e, v)


## Makes the category buses that are missing (inserted at the front, below every other bus, each sending to Master). Safe to call again.
static func ensure_buses() -> void:
	for id in CATEGORY_BUSES:
		var n: String = CATEGORY_BUSES[id]
		if AudioServer.get_bus_index(n) < 0:
			AudioServer.add_bus(1)
			AudioServer.set_bus_name(1, n)
		AudioServer.set_bus_send(AudioServer.get_bus_index(n), "Master")


## The Master bus volume in dB for a percent (0 is silence)
static func volume_db(percent: int) -> float:
	return MIN_DB if percent <= 0 else maxf(MIN_DB, linear_to_db(percent / 100.0))


## The device to use: the saved one if the system still offers it, else "Default" (quietly; the saved name stays in the file)
func effective_device() -> String:
	var d: String = values.device
	return d if d in AudioServer.get_output_device_list() else DEFAULT_DEVICE


## Puts the sound on the engine. The window mode is changed only when asked (at start: only to go full screen, so a window the
## player resized or maximised by hand is left alone).
func apply(window := false) -> void:
	AudioServer.output_device = effective_device()
	var bus := AudioServer.get_bus_index("Master")
	AudioServer.set_bus_mute(bus, values.mute == true)
	AudioServer.set_bus_volume_db(bus, volume_db(int(values.volume)))
	ensure_buses()
	for id in CATEGORY_BUSES:
		AudioServer.set_bus_volume_db(AudioServer.get_bus_index(CATEGORY_BUSES[id]), volume_db(int(values[id])))
	if window:
		apply_window()


func apply_window() -> void:
	if has_window():
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if values.fullscreen == true else DisplayServer.WINDOW_MODE_WINDOWED)


## Flips full screen on a desktop, remembers it. Returns false (nothing done) where there is no window.
func toggle_fullscreen() -> bool:
	if not has_window():
		return false
	values.fullscreen = not values.fullscreen
	apply_window()
	return true


## The first start with full screen saved goes straight to it
func apply_at_start() -> void:
	apply(values.fullscreen == true)


func toggle_mute() -> void:
	values.mute = not values.mute
	apply()


## A hand-edited cfg: an unknown value is replaced by the default, a number is clamped
func load_from(cfg: ConfigFile) -> void:
	for e in CATALOG:
		values[e.id] = _clean(e, cfg.get_value(SECTION, e.id, e.default))


func save_to(cfg: ConfigFile) -> void:
	for id in values:
		cfg.set_value(SECTION, id, values[id])


func _clean(e: Dictionary, v: Variant) -> Variant:
	match e.kind:
		"bool":
			return v if v is bool else e.default
		"choice":
			return v if v is String and v != "" else e.default
		_:
			return clampi(roundi(v), e.min, e.max) if v is int or v is float else e.default
