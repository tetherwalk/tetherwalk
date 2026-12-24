# SPDX-License-Identifier: GPL-3.0-or-later

## "Save a clip": the last seconds of this seat's own game as an animated GIF, without sound. The core keeps the frames in memory
## (MgbaCore.set_clip_seconds, portal/src/game_clip.cpp) and nothing goes to disk until the player asks; the GIF is made and written
## on a worker thread. Folder, name, share route and errors are those of "Save a picture". One object for each seat's game.
extends RefCounted

const Lang := preload("res://lang.gd")
const GamePicture := preload("res://game_picture.gd")

const SCALE := 2
const MIME := "image/gif"

static var _files := Mutex.new() # two seats may save in the same second: one picks its name and writes at a time

var _task := -1
var _result := {}
var _mobile := false
var _plugin: Object = null
var _say := Callable()


static func file_name(game: String, now: Dictionary) -> String:
	return GamePicture.file_name(game, now).get_basename() + ".gif"


func busy() -> bool:
	return _task >= 0


## Takes the clip `core` holds and starts making the file. say(text) tells the player what happens, now and when it is done.
## Returns "saving", or why nothing was started: "busy", "off", "no_clip". dir: where a desktop writes. plugin: the checks' share call.
func save(core: Object, seconds: int, game: String, mobile: bool, dir: String, say: Callable, plugin: Object = null) -> String:
	if busy():
		say.call(Lang.t("A clip is already being saved."))
		return "busy"
	if seconds <= 0:
		say.call(Lang.t("Clips are turned off in Settings."))
		return "off"
	var shot: Object = core.clip_take() if core != null and core.has_method("clip_take") else null
	if shot == null or shot.get_frame_count() == 0:
		say.call(Lang.t("No clip to save yet."))
		return "no_clip"
	_mobile = mobile
	_plugin = plugin
	_say = say
	_result = {}
	say.call(Lang.t("Saving the clip (no sound)..."))
	_task = WorkerThreadPool.add_task(_make.bind(shot, GamePicture.TEMP_DIR if mobile else dir, file_name(game, Time.get_datetime_dict_from_system())), false, "clip")
	return "saving"


## The worker's part
func _make(shot: Object, dir: String, name: String) -> void:
	var gif: PackedByteArray = shot.encode(SCALE)
	_files.lock()
	var path := GamePicture.free_path(dir, name)
	var written := path != "" and GamePicture.write_new(path, gif)
	_files.unlock()
	_result = {"saved": "folder", "path": path} if written else {"error": "cannot_write"}
	_finish.call_deferred()


## Back on the main thread: the phone's share sheet and the notice. {} when there was nothing to finish.
func _finish() -> Dictionary:
	if _task < 0:
		return {}
	wait()
	var got := _result
	if _mobile and got.has("saved"):
		got = GamePicture.share(got.path, MIME, _plugin)
	var said := ""
	match str(got.get("saved", got.get("error", ""))):
		"folder":
			var dir := str(got.path).get_base_dir()
			said = Lang.t("Clip saved in %s.") % (dir.get_base_dir().get_file() + "/" + dir.get_file())
		"downloads":
			said = Lang.t("Clip saved in Downloads.")
		"cannot_write":
			said = Lang.t("The clip was not saved: the folder cannot be written.")
		_:
			said = Lang.t("The clip was not saved: this device could not share it.")
	_result = got
	if _say.is_valid():
		_say.call(said)
	return got


## Waits for the file (the app is closing)
func wait() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


## What the last save came to, as GamePicture.take answers
func last() -> Dictionary:
	return _result
