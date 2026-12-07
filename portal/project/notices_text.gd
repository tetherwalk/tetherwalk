# SPDX-License-Identifier: GPL-3.0-or-later

## The notices the app carries (Settings > About, "Licences and notices"): NOTICE.txt and every licence text, packed into the export under
## res://notices/ by portal/export.sh (notices_into_app). A run from the source tree has none: the caller shows MISSING instead.
extends RefCounted

const ROOT := "res://notices"


## The whole text: NOTICE.txt, then each licence file under a line with its name. "" when the notice is not there.
static func read(root := ROOT) -> String:
	var notice := _file(root.path_join("NOTICE.txt"))
	if notice == "":
		return ""
	var out := notice
	var dir := DirAccess.open(root.path_join("licenses"))
	if dir == null:
		return out
	var names := Array(dir.get_files()).filter(func(n: String) -> bool: return n.ends_with(".txt"))
	names.sort()
	for n: String in names:
		out += "\n\n----------------------------------------\n%s\n----------------------------------------\n\n%s" % [n, _file(root.path_join("licenses").path_join(n))]
	return out


static func _file(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)
