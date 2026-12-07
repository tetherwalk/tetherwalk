# SPDX-License-Identifier: GPL-3.0-or-later

# The text of the portal's main screen for the checks that read source: main.gd plus the controllers split out of it
# (res://screens/*.gd). Same view as portal/main_source.mjs gives the node tests.
extends RefCounted

# The .gd files of a project folder as res:// paths, sorted
static func folder_files(dir: String) -> Array:
	var out := []
	var names := Array(DirAccess.get_files_at("res://" + dir))
	names.sort()
	for f in names:
		if str(f).ends_with(".gd"):
			out.append("res://%s/%s" % [dir, f])
	return out


# main.gd followed by screens/*.gd, plus the folders named in `also` (e.g. ["settings", "local"]), joined by a newline
static func main_source(also: Array = []) -> String:
	var files := ["res://main.gd"] + folder_files("screens")
	for d in also:
		files += folder_files(str(d))
	var text := ""
	for f in files:
		text += FileAccess.get_file_as_string(f) + "\n"
	return text
