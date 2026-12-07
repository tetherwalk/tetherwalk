# SPDX-License-Identifier: GPL-3.0-or-later

## The [audio] section of portal.cfg: when the game's sound goes quiet by itself.
## Static, like UiPrefs. The volume (option 18) is the [sound] volume of sound_prefs.gd, which sets the Master bus: the per-seat buses of the
## two-player shell (main.gd audio_bus) sit under it, so there is one volume and these two only gate the game's own player.
extends RefCounted

const UiPrefs := preload("res://ui_prefs.gd")
const Seats := preload("res://seats.gd")

const SECTION := "audio"

const CATALOG: Array[Dictionary] = [
	{"id": "mute_background", "kind": "bool", "default": true, "label": "Mute the game while this window is in the background"},
	{"id": "mute_fast", "kind": "bool", "default": false, "label": "Mute the game while fast-forwarding"},
]

static var _on_changes := {} # seat -> callback (each seat of a shell reacts to its own change)
static var on_change: Callable: # set by main.gd: re-applies the gate
	get:
		return _on_changes.get(Seats.cur(), Callable())
	set(v):
		_on_changes[Seats.cur()] = v


static func catalog() -> Array[Dictionary]:
	return CATALOG


static func value(id: String) -> bool:
	for e in CATALOG:
		if e.id == id:
			var v: Variant = UiPrefs.read_in(SECTION, id, e.default)
			return v if v is bool else e.default
	return false


static func set_value(id: String, v: Variant) -> void:
	for e in CATALOG:
		if e.id == id:
			UiPrefs.write_in(SECTION, id, v if v is bool else e.default)
			if on_change.is_valid():
				on_change.call()


## True when the game's player should be silent: `background` = this window has lost the focus, `fast` = running faster than x1
static func gated(background: bool, fast: bool) -> bool:
	return (background and value("mute_background")) or (fast and value("mute_fast"))
