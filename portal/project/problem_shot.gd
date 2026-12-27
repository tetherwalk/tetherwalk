# SPDX-License-Identifier: GPL-3.0-or-later

## What was on screen when something went wrong, for "Report a problem": the game's own picture (the core's 240x160 image, never the
## window, so no panel, room code or address of the app is in it) and the app's own message about the link, if it showed one. main.gd
## keeps them when a panel first covers the running game (the player opening the menu on the game's error screen) and when the link
## drops; the next game starts clean. Held in memory only: Settings > About shows the picture, and writes it to disk only if the player
## opens the bug form with its switch on. Nothing is ever sent.
extends RefCounted

static var dir := "" # where the picture is saved ("" = GamePicture.desktop_dir(); the checks set a scratch folder)
static var _kept := {} # a seat's config path -> {"image": Image, "said": String}: two seats in one window each keep their own


static func keep(key: String, img: Image) -> void:
	if img != null and not img.is_empty():
		_entry(key).image = img.duplicate()


## `msg`: the app's English words (the report is in English)
static func say(key: String, msg: String) -> void:
	_entry(key).said = msg


static func image(key: String) -> Image:
	return _kept.get(key, {}).get("image")


static func said(key: String) -> String:
	return str(_kept.get(key, {}).get("said", ""))


static func clear(key: String) -> void:
	_kept.erase(key)


static func _entry(key: String) -> Dictionary:
	if not _kept.has(key):
		_kept[key] = {"image": null, "said": ""}
	return _kept[key]
