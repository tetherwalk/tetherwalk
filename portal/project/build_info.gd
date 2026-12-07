# SPDX-License-Identifier: GPL-3.0-or-later

## Which build this is. portal/export.sh writes build.txt ("<build number> <short hash>") into the project before an export, so
## an exported app knows its own version; a run from the source tree has no build.txt and says "dev (<hash>)" when git can be asked,
## "dev" when not. Shown in Settings > About, small in the lobby footer, at the top of the crash report and in a report bundle's
## manifest.
extends RefCounted

const Lang := preload("res://lang.gd")

const FILE := "res://build.txt"

static var _cached := {}


## {build: int (0 = a dev run), hash: String ("" = unknown), dev: bool}. Cached for the process.
static func info() -> Dictionary:
	if _cached.is_empty():
		_cached = read(FILE, ProjectSettings.globalize_path("res://"))
	return _cached


## Pure-ish: the file's content, else (a source tree on a machine with git) the commit of `git_dir`. Tests call it with their own file.
static func read(file: String, git_dir := "") -> Dictionary:
	if FileAccess.file_exists(file):
		var parts := FileAccess.get_file_as_string(file).strip_edges().split(" ", false)
		if parts.size() >= 1 and parts[0].is_valid_int() and int(parts[0]) > 0:
			var h := parts[1] if parts.size() > 1 else ""
			if h == "" or h.is_valid_hex_number():
				return {"build": int(parts[0]), "hash": h, "dev": false}
	return {"build": 0, "hash": _git_hash(git_dir), "dev": true}


static func _git_hash(dir: String) -> String:
	if dir == "" or OS.has_feature("android") or OS.has_feature("template"): # an exported app has no source tree
		return ""
	var out := []
	if OS.execute("git", ["-C", dir, "rev-parse", "--short", "HEAD"], out, false) != 0 or out.is_empty():
		return ""
	var h := str(out[0]).strip_edges()
	return h if h.is_valid_hex_number() else ""


## The label for a person: "Versión 123 (abc1234)", "dev (abc1234)" or "dev"
static func text(i := {}) -> String:
	var d: Dictionary = i if not i.is_empty() else info()
	if d.dev:
		return "dev (%s)" % d.hash if d.hash != "" else "dev"
	return Lang.t("Version %d (%s)") % [d.build, d.hash] if d.hash != "" else Lang.t("Version %d") % d.build


## The same in English for a maintainer's reading: the first line of a crash report
static func line(i := {}) -> String:
	var d: Dictionary = i if not i.is_empty() else info()
	if d.dev:
		return "Build: dev%s" % ((" (%s)" % d.hash) if d.hash != "" else "")
	return "Build: %d%s" % [d.build, (" (%s)" % d.hash) if d.hash != "" else ""]
