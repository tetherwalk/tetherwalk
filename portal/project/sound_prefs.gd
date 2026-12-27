# SPDX-License-Identifier: GPL-3.0-or-later

## The sound and window preferences of ONE window (a seat, seats.gd): the output device, mute, volume and full screen. Personal to this
## window, stored in the [sound] section of the seat's own portal.cfg (seat 1: user://portal.cfg; seats 2 and 3: user://seat<N>/portal.cfg),
## so two windows on one PC can play on different outputs, one muted, one on the TV in full screen. Never sent to the game or the partner.
## apply puts them on the engine (AudioServer's output device and Master bus, DisplayServer's window mode); main.gd calls it at start and
## the settings screen on every change. Same row format as touch_prefs.gd, drawn by the same code (settings_screen.gd _option_rows).
extends RefCounted

## The words a phone shows where a computer says "window" (read by portal/lang.mjs)
const PHONE_WORDS := {"mute": "Mute the sound", "mute_background": "Mute the game while the app is in the background", "scale_fit": "Fit: as large as the screen allows"}
const Lang := preload("res://lang.gd")
const VoicePerm := preload("res://voice_perm.gd")
const Seats := preload("res://seats.gd")
const UIScale := preload("res://ui_scale.gd")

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

# Where the window was left ([sound] key "place", written when the app closes): {"x", "y", "w", "h", "max"}, the rectangle being the
# windowed one. Not a setting: no row on the page.
const PLACE_KEY := "place"
const PLACE_MIN := Vector2i(320, 240) # smaller than this is not a window anybody left
const FIRST_MIN := Vector2i(720, 480) # the project's own window: a first start opens at least this large where the screen has it
const CASCADE := 48 # how far a second window opens from the default place, per seat, so it never covers the first exactly

var values := {}
var place := {} # empty: the default place


func _init() -> void:
	for e in CATALOG:
		values[e.id] = e.default


## A phone or a tablet: one window that is the whole screen (Seats.force_mobile and UIScale.handheld_forced are the test seams)
static func on_phone() -> bool:
	return Seats.force_mobile or UIScale.is_handheld()


## Full screen is a desktop thing: a phone's window is already the whole screen
static func has_window() -> bool:
	return OS.has_feature("pc") and not on_phone()


## The rows of the page: the device list is the audio server's, the full screen row is left out where there is no window to change (on a phone
## the output device row too, and the mute row names no window) and the
## voice chat volume where the build cannot record (voice_perm.gd)
static func catalog() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in CATALOG:
		if e.id == "fullscreen" and not has_window():
			continue
		if e.id == "device" and on_phone(): # the system picks a phone's output (speaker, headphones): a list of one choice does nothing
			continue
		if e.id == "volume_voice" and not VoicePerm.available():
			continue
		var row := e.duplicate(true)
		if e.id == "device":
			row["values"] = device_values()
		if e.id == "mute" and on_phone():
			row["label"] = PHONE_WORDS["mute"]
		out.append(row)
	return out


## The other rows drawn on the same page (picture and alerts), with the words of this device: a phone has a screen and an app, no window
static func for_device(rows: Array[Dictionary]) -> Array[Dictionary]:
	if not on_phone():
		return rows
	var out: Array[Dictionary] = []
	for e in rows:
		var row := e.duplicate(true)
		match str(e.get("id", "")):
			"mute_background":
				row["label"] = PHONE_WORDS["mute_background"]
			"scale":
				row["values"] = row["values"].map(func(v): return [v[0], PHONE_WORDS["scale_fit"] if v[0] == "fit" else v[1]])
		out.append(row)
	return out


## The name the page shows (its node name stays)
static func page_text(page: String) -> String:
	return "Picture and sound" if page == "Sound and window" else page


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


## Plays `player` (an AudioStreamGenerator is its stream) and returns the playback, which from now on holds that stream. The engine's
## playback only points at it, and the audio thread mixes the playback's fade-out after the player is gone: with the stream already freed
## it read a rate from freed memory, and could crash or turn for ever with the audio lock held, so the app stopped answering.
static func play_generated(player: AudioStreamPlayer) -> AudioStreamGeneratorPlayback:
	player.play()
	var playback: AudioStreamGeneratorPlayback = player.get_stream_playback()
	playback.set_meta("stream", player.stream)
	return playback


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


## Does this process remember its window? Only the first window of a real desktop run: not a phone, a headless run, a script-driven run
## (the screenshot tool and the checks), a faked screen size, or the window opened by "Open another window" (another seat).
static func remembers(pc: bool, display: String, args: PackedStringArray, faked: bool, seat: int) -> bool:
	return pc and display != "headless" and not args.has("--script") and not args.has("-s") and not faked and seat == 1


## Where to put a saved window, given the usable rectangle of every connected screen: {"rect": Rect2i, "max": bool}, or {} for the
## first place (nothing saved, a broken record, or the screen it was on is gone). Never larger than its screen, never off it.
## frame: how far the window's frame reaches above and left of the picture area (the title bar must stay reachable).
static func fit_place(saved: Dictionary, screens: Array, frame := Vector2i.ZERO) -> Dictionary:
	for k in ["x", "y", "w", "h"]:
		if not (saved.get(k) is int or saved.get(k) is float):
			return {}
	var rect := Rect2i(int(saved.x), int(saved.y), int(saved.w), int(saved.h))
	if rect.size.x < PLACE_MIN.x or rect.size.y < PLACE_MIN.y:
		return {}
	for s: Rect2i in screens:
		if not s.has_point(rect.get_center()):
			continue
		var room := Rect2i(s.position + frame, s.size - frame)
		rect.size = rect.size.min(room.size)
		rect.position = rect.position.clamp(room.position, room.end - rect.size)
		return {"rect": rect, "max": saved.get("max") == true}
	return {}


## The record to keep for a window closed as it is now. Maximised, full screen or minimised say nothing about the windowed rectangle:
## the one kept before stays, unless the window was maximised on another screen (then a centred one on that screen).
static func place_of(mode: int, rect: Rect2i, screen: Rect2i, kept: Dictionary) -> Dictionary:
	if mode == DisplayServer.WINDOW_MODE_WINDOWED:
		return {"x": rect.position.x, "y": rect.position.y, "w": rect.size.x, "h": rect.size.y, "max": false}
	if mode != DisplayServer.WINDOW_MODE_MAXIMIZED:
		return kept
	var before := fit_place(kept, [screen])
	var r: Rect2i = before.rect if not before.is_empty() else Rect2i(screen.position + screen.size / 8, screen.size * 3 / 4)
	return {"x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y, "max": true}


## The window of a first start (or of a saved one whose screen is gone): three quarters of the screen, centred, never wider than 16:9 of
## its height. The project's own 720x480 is a stamp on a PC monitor, and two players shared it.
static func first_place(screen: Rect2i, frame := Vector2i.ZERO) -> Rect2i:
	var room := Rect2i(screen.position + frame, screen.size - frame)
	var h := room.size.y * 3 / 4
	var size := Vector2i(mini(room.size.x * 3 / 4, h * 16 / 9), h).max(FIRST_MIN).min(room.size)
	return Rect2i(room.position + (room.size - size) / 2, size)


## Where another seat's window opens: a step down and right of the default place, back up and left where the screen has no room
static func cascade(at: Vector2i, size: Vector2i, screen: Rect2i, seat: int) -> Vector2i:
	var step := Vector2i(CASCADE, CASCADE) * (seat - 1)
	return at + step if screen.encloses(Rect2i(at + step, size)) else at - step


## Where another seat's window opens when there is a monitor its opener is not on: the first place of that monitor, ready for full
## screen; a third window takes the third monitor. An empty rectangle keeps the step down and right: one monitor (or mirrored ones),
## more windows than monitors, an opener that did not say where it was, and Wayland, where an application cannot place its window.
static func other_monitor(display: String, screens: Array, from: int, seat: int, frame := Vector2i.ZERO) -> Rect2i:
	if display == "Wayland" or from < 0 or from >= screens.size():
		return Rect2i()
	var taken: Rect2i = screens[from]
	var free := screens.filter(func(s: Rect2i): return not taken.has_point(s.get_center()))
	return first_place(free[seat - 2], frame) if seat >= 2 and seat - 2 < free.size() else Rect2i()


func restore_place() -> void:
	var screens: Array = []
	for i in DisplayServer.get_screen_count():
		screens.append(DisplayServer.screen_get_usable_rect(i))
	var frame := (DisplayServer.window_get_position() - DisplayServer.window_get_position_with_decorations()).max(Vector2i.ZERO)
	var to := fit_place(place, screens, frame)
	if to.is_empty():
		to = {"rect": first_place(DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen()), frame), "max": false}
	DisplayServer.window_set_size(to.rect.size)
	DisplayServer.window_set_position(to.rect.position)
	if to.max:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)


## from: the monitor of the window that opened this one (-1 = not told)
func offset_second_window(seat: int, from := -1) -> void:
	var screens: Array = []
	for i in DisplayServer.get_screen_count():
		screens.append(DisplayServer.screen_get_usable_rect(i))
	var frame := (DisplayServer.window_get_position() - DisplayServer.window_get_position_with_decorations()).max(Vector2i.ZERO)
	var there := other_monitor(DisplayServer.get_name(), screens, from, seat, frame)
	if there.has_area():
		DisplayServer.window_set_size(there.size)
		DisplayServer.window_set_position(there.position)
		return
	var screen := DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
	DisplayServer.window_set_position(cascade(DisplayServer.window_get_position(), DisplayServer.window_get_size(), screen, seat))


## Reads the window as it is and puts the record in the cfg (the caller saves the file)
func keep_place(cfg: ConfigFile) -> void:
	place = place_of(DisplayServer.window_get_mode(), Rect2i(DisplayServer.window_get_position(), DisplayServer.window_get_size()),
		DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen()), place)
	if not place.is_empty():
		cfg.set_value(SECTION, PLACE_KEY, place)


## The first start with full screen saved goes straight to it
func apply_at_start() -> void:
	apply(values.fullscreen == true)


func toggle_mute() -> void:
	values.mute = not values.mute
	apply()


## A hand-edited cfg: an unknown value is replaced by the default, a number is clamped
func load_from(cfg: ConfigFile) -> void:
	var p: Variant = cfg.get_value(SECTION, PLACE_KEY, {})
	place = p if p is Dictionary else {}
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
