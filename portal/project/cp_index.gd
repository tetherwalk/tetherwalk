# SPDX-License-Identifier: GPL-3.0-or-later

## The checkpoint index of a slot (checkpoints/<sha1><tag>/index.json, written by lua/lib/checkpoint.lua) as the app reads it. A write
## goes to index.json.tmp, the old index becomes index.json.bak and the .tmp takes its place, so after a cut the game starts from the
## first of these that decodes (Store:reload). The app shows the same one; it never writes it.
extends RefCounted

const NAMES := ["index.json", "index.json.tmp", "index.json.bak"]


## The path of the copy the game would load, "" when none decodes
static func file(dir: String) -> String:
	for n: String in NAMES:
		var path := dir.path_join(n)
		if not FileAccess.file_exists(path):
			continue
		var json := JSON.new() # parse_string would print an error for a cut file
		if json.parse(FileAccess.get_file_as_string(path)) == OK and json.data is Dictionary:
			return path
	return ""


## Its contents, {} when none decodes
static func read(dir: String) -> Dictionary:
	var path := file(dir)
	return JSON.parse_string(FileAccess.get_file_as_string(path)) if path != "" else {}
