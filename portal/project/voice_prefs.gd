# SPDX-License-Identifier: GPL-3.0-or-later

## The player's voice chat choices: the [voice] section of this device's portal.cfg (read and written through UiPrefs, so a window
## on seat 2 or 3 keeps its own). Voice is OFF until the player turns it on; nothing here is sent to the partner. The node that acts on them is
## voice_chat.gd, driven by main.gd (`_voice_sync`). Static, like AudioPrefs.
extends RefCounted

const UiPrefs := preload("res://ui_prefs.gd")

const SECTION := "voice"
const PTT_KEY := KEY_V # held to talk when the mode is push to talk (the room page has a Talk button as well)

# the rows the Voice section draws through settings_screen.gd's _pref_rows (same row format as audio_prefs.gd)
const CATALOG: Array[Dictionary] = [
	{"id": "on", "kind": "bool", "default": false, "label": "Voice chat",
		"desc": "Talk to the other players with your microphone when each of you plays on their own device. Off until you turn it on."},
	{"id": "mode", "kind": "choice", "default": "open", "label": "Microphone mode",
		"desc": "Open microphone sends your voice when you speak. Push to talk sends it only while you hold the V key, or from pressing Talk on the room page until you press Stop talking.",
		"values": [["open", "Open microphone"], ["ptt", "Push to talk"]]},
	{"id": "show_talking", "kind": "bool", "default": true, "label": "Show who is talking",
		"desc": "A small box over the game names who is talking and says when your own microphone is being sent."},
	{"id": "vol_1", "kind": "range", "default": 100, "min": 0, "max": 200, "step": 5, "unit": "%", "zero": "Muted", "label": "Player 1 volume"},
	{"id": "vol_2", "kind": "range", "default": 100, "min": 0, "max": 200, "step": 5, "unit": "%", "zero": "Muted", "label": "Player 2 volume"},
	{"id": "vol_3", "kind": "range", "default": 100, "min": 0, "max": 200, "step": 5, "unit": "%", "zero": "Muted", "label": "Player 3 volume"},
]

# Shown once, the first time voice chat is turned on (the honest limit of no key verification between players)
const PRIVACY := "Voice chat is encrypted between the players in the room. The relay and the network carry it but cannot listen to it. Everyone in the room can hear you, and the keys are exchanged through the relay, so a relay that deliberately swapped keys could listen in; we do not do that."


const MIC_CARD := "Voice chat uses your microphone so you can talk to your partner in an online room. Your voice is never recorded or stored, and it only travels while voice chat is on. You can turn it off at any time with the Voice chat switch in Settings > Network. Only after you accept will the system ask for microphone permission."


static func catalog() -> Array[Dictionary]:
	return CATALOG


static func _entry(id: String) -> Dictionary:
	for e in CATALOG:
		if e.id == id:
			return e
	return {}


static func value(id: String) -> Variant:
	var e := _entry(id)
	if e.is_empty():
		return null
	var v: Variant = UiPrefs.read_in(SECTION, id, e.default)
	match e.kind:
		"bool":
			return v if v is bool else e.default
		"range":
			return clampi(int(v), int(e.min), int(e.max)) if (v is int or v is float) else e.default
		_:
			for pair in e.values:
				if is_same(pair[0], v): # a hand-edited or damaged cfg may hold any type
					return v
			return e.default


static func set_value(id: String, v: Variant) -> void:
	if not _entry(id).is_empty():
		UiPrefs.write_in(SECTION, id, v)


static func is_on() -> bool:
	return value("on") == true


static func open_mic() -> bool:
	return value("mode") != "ptt"


## The linear volume (0..2) for a seat's number 0-2
static func volume(seat: int) -> float:
	return float(value("vol_%d" % (seat + 1))) / 100.0


static func privacy_seen() -> bool:
	return is_same(UiPrefs.read_in(SECTION, "privacy_seen", false), true)


static func mic_card_seen() -> bool:
	return is_same(UiPrefs.read_in(SECTION, "mic_card_seen", false), true)


static func mark_mic_card_seen() -> void:
	UiPrefs.write_in(SECTION, "mic_card_seen", true)


static func mark_privacy_seen() -> void:
	UiPrefs.write_in(SECTION, "privacy_seen", true)
