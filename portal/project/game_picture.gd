# SPDX-License-Identifier: GPL-3.0-or-later

## "Save a picture": the game's own picture (the core's 240x160 image, not the window) as a PNG, scaled up without smoothing. A desktop
## writes it to Pictures/Tetherwalk; a phone hands it to the share route the report bundle uses (a copy in Downloads plus the share
## sheet), which needs no permission.
extends RefCounted

const AndroidPlugin := preload("res://android_plugin.gd")
const Portal := preload("res://portal.gd")

const SCALE := 4
const FOLDER := "Tetherwalk"
const TEMP_DIR := "user://pictures" # the phone's copy to share from
const MIME := "image/png"


## A scaled copy: the core's image is shared with everything that shows it and is never changed
static func enlarge(img: Image) -> Image:
	var out := img.duplicate() as Image
	out.resize(img.get_width() * SCALE, img.get_height() * SCALE, Image.INTERPOLATE_NEAREST)
	return out


static func file_name(game: String, now: Dictionary) -> String:
	var title := game.get_slice(" (", 0)
	for bad in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|", "."]:
		title = title.replace(bad, " ")
	title = title.strip_edges().left(60)
	if title == "":
		title = FOLDER
	return "%s %04d-%02d-%02d %02d-%02d-%02d.png" % [title, now.year, now.month, now.day, now.hour, now.minute, now.second]


## Where `name` goes in `dir` (made when missing), never over an older file; "" when the folder cannot be made
static func free_path(dir: String, name: String) -> String:
	if dir == "" or (not DirAccess.dir_exists_absolute(dir) and DirAccess.make_dir_recursive_absolute(dir) != OK):
		return ""
	var path := dir.path_join(name)
	var n := 2
	while FileAccess.file_exists(path):
		path = dir.path_join("%s (%d).%s" % [name.get_basename(), n, name.get_extension()])
		n += 1
	return path


## The picture as a PNG in `dir`: the path, or "" when the folder cannot be written
static func write(img: Image, dir: String, name: String) -> String:
	var path := free_path(dir, name)
	return path if path != "" and write_new(path, enlarge(img).save_png_to_buffer()) else ""


## Writes a file of free_path: true when all of it is there; a full disk leaves no cut file behind
static func write_new(path: String, data: PackedByteArray) -> bool:
	if not data.is_empty() and Portal.write_whole(path, data) == OK:
		return true
	DirAccess.remove_absolute(path)
	return false


## The desktop's folder for them, "" where the system has no Pictures folder
static func desktop_dir() -> String:
	var pictures := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	return "" if pictures == "" else pictures.path_join(FOLDER)


## Saves the picture and says what happened: {"saved": "folder"|"downloads", "path"} or {"error": "no_picture"|"cannot_write"|"cannot_share"}.
## dir: where a desktop writes. plugin: the checks' stand-in for Android's share call.
static func take(img: Image, game: String, mobile: bool, dir: String, plugin: Object = null) -> Dictionary:
	if img == null or img.is_empty():
		return {"error": "no_picture"}
	var name := file_name(game, Time.get_datetime_dict_from_system())
	var path := write(img, TEMP_DIR if mobile else dir, name)
	if path == "":
		return {"error": "cannot_write"}
	if not mobile:
		return {"saved": "folder", "path": path}
	return share(path, MIME, plugin)


## The phone's route (Android, main thread): a copy in Downloads plus the share sheet
static func share(path: String, mime: String, plugin: Object = null) -> Dictionary:
	var p: Object = plugin
	if p == null and Engine.has_singleton("LocalHotspot"):
		p = Engine.get_singleton("LocalHotspot")
	if not AndroidPlugin.has(p, "share_file") or str(p.call("share_file", ProjectSettings.globalize_path(path), mime)) != "":
		return {"error": "cannot_share"}
	return {"saved": "downloads", "path": path}
