# SPDX-License-Identifier: GPL-3.0-or-later

extends RefCounted

const Lang := preload("res://lang.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const Seats := preload("res://seats.gd")

const SECTION := "video"
const SCALES: Array[String] = ["fit", "integer",]
const FILTERS: Array[String] = ["sharp", "smooth",]
const POSITIONS: Array[String] = ["top", "centre",]

# Same row format as touch_prefs.gd (drawn by settings_screen.gd _pref_rows)
const CATALOG: Array[Dictionary] = [
	{"id": "scale", "kind": "choice", "default": "integer", "label": "Picture size",
		"values": [["fit", "Fit: as large as the window allows"], ["integer", "Sharp: whole multiples of the original size, with bars around"]]},
	{"id": "filter", "kind": "choice", "default": "sharp", "label": "Picture edges",
		"values": [["sharp", "Sharp pixels"], ["smooth", "Smooth"]]},
	{"id": "screen_filter", "kind": "choice", "default": "none", "label": "Screen filter",
		"values": [["none", "None"], ["lcd", "LCD grid"], ["scanlines", "Scanlines"], ["soft", "Softer pixels"], ["gba", "GBA screen colors"], ["warm", "Warmer light"],
			["outlines", "Smooth outlines"], ["curves", "Smooth curves (needs a faster device)"]]},
	{"id": "filter_strength", "kind": "range", "default": 60, "min": 20, "max": 100, "step": 10, "unit": "%", "label": "Screen filter strength"},
	{"id": "position", "kind": "choice", "default": "top", "label": "Picture position on a tall screen",
		"values": [["top", "At the top, over the keys"], ["centre", "In the middle of the room above the keys"]]},
	{"id": "keep_screen_on", "kind": "bool", "default": true, "label": "Keep the screen on while playing"},
	{"id": "clips", "kind": "choice", "default": "15", "label": "Clips of the last moments, without sound",
		"values": [["off", "No clips"], ["15", "15 seconds"], ["30", "30 seconds"]]},
]

static var _on_changes := {} # seat -> callback (each seat of a shell reacts to its own change)
static var on_change: Callable: # set by main.gd: re-places and re-filters the picture
	get:
		return _on_changes.get(Seats.cur(), Callable())
	set(v):
		_on_changes[Seats.cur()] = v


## A handheld has the picture fill the screen; a desktop window gets whole multiples
static func default_scale() -> String:
	return "integer" if OS.has_feature("pc") else "fit"


## Clips keep their frames in memory (23 MB for 15 seconds): a phone starts with them off
static func default_clips() -> String:
	return "off" if OS.has_feature("mobile") else "15"


## The length of the clips to keep, 0 while they are off
static func clip_seconds() -> int:
	return int(str(value("clips"))) # "off" reads as 0


static func catalog() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in CATALOG:
		var row := e.duplicate(true)
		if e.id == "scale":
			row["default"] = default_scale()
		elif e.id == "clips":
			row["default"] = default_clips()
		out.append(row)
	return out


static func entry(id: String) -> Dictionary:
	for e in catalog():
		if e.id == id:
			return e
	return {}


static func value(id: String) -> Variant:
	var e := entry(id)
	if e.is_empty():
		return null
	return _clean(e, UiPrefs.read_in(SECTION, id, e.default))


## The position the picture really takes: the default "top" turns into "centre" while the strip under the picture has nothing to
## show (no status band, no partner indicator), so there is no dead band; a position the player chose is always kept.
static func effective_position(strip_used: bool) -> String:
	var p := str(value("position"))
	if p == "top" and not strip_used and not (UiPrefs.cfg != null and UiPrefs.cfg.has_section_key(SECTION, "position")):
		return "centre"
	return p


## Whether the screen is held awake: only while a game runs and the player asked for it (the lobby never holds it)
static func keep_screen_on(playing: bool) -> bool:
	return playing and value("keep_screen_on") == true


# The screen lock is one per process but a shell runs several seats: each seat says whether it wants the screen held, and the
# lock is released only when no seat wants it (one seat leaving to the lobby does not let the screen sleep under the other's game)
static var _wants := {}


static func set_wanted(playing: bool) -> bool:
	_wants[Seats.cur()] = keep_screen_on(playing)
	return screen_wanted()


# A page of the Local game that waits for the other player holds the screen too, under the same choice: a phone whose screen goes off stops
# the app, and then neither side finds the other. Apart from `_wants`, so that a page that closes does not take away what its game holds.
static var _waits := {}


static func set_waiting(waiting: bool) -> bool:
	_waits[Seats.cur()] = keep_screen_on(waiting)
	return screen_wanted()


static func screen_wanted() -> bool:
	return _wants.values().has(true) or _waits.values().has(true)


# Outside a game the screen is drawn again only when something on it changed (a still lobby cost as much as a game: the engine repaints every
# frame otherwise), and a window behind others wakes up 30 times a second. A game keeps the engine's own rhythm, whichever seat plays it.
# Not in a headless run: it has no screen, and the pause between frames would only slow the checks down.
const LOBBY_SLEEP_USEC := 6900 # the engine's default: up to 144 frames a second
const BEHIND_SLEEP_USEC := 33000
static var _playing := {}


static func saves_power() -> bool:
	return not _playing.values().has(true)


static func sync_power(playing: bool, behind: bool) -> void:
	_playing[Seats.cur()] = playing
	if DisplayServer.get_name() == "headless":
		return
	if Engine.get_main_loop().get_script() != null:
		return # a check drives the app (--script): the ones that take pictures wait for the next drawn frame
	OS.low_processor_usage_mode = saves_power()
	OS.low_processor_usage_mode_sleep_usec = BEHIND_SLEEP_USEC if behind else LOBBY_SLEEP_USEC


static func set_value(id: String, v: Variant) -> void:
	var e := entry(id)
	if e.is_empty():
		return
	UiPrefs.write_in(SECTION, id, _clean(e, v))
	if on_change.is_valid():
		on_change.call()


static func _clean(e: Dictionary, v: Variant) -> Variant:
	if e.kind == "bool":
		return v if v is bool else e.default
	if e.kind == "range":
		return clampi(roundi(v), e.min, e.max) if v is int or v is float else e.default
	for pair in e.values:
		if v is String and pair[0] == v:
			return v
	return e.default
