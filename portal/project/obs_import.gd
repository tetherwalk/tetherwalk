# SPDX-License-Identifier: GPL-3.0-or-later

## "Import a theme..." for the OBS view: turns a.zip, a folder or one.png picture
## into a skin folder of the streamer's own, <skin_dir>/<name>/, under the limits the server already serves by (obs_prefs.gd SKIN_*): skin.css
## up to 64 KB, up to 16 PNG files of up to 2 MB, file names that skin_file_ok accepts, nothing else. The whole theme is checked and read
## into memory first; the folder is made only when every file passed, so a refused theme writes nothing. No path of a zip ever reaches the
## disk: a file is written as skin_dir/<checked name>/<checked file name>, and a name with a dot, a slash or a drive is refused outright.
## A refusal is {"ok": false, "code": <key of ObsPrefs.LABELS "import_<code>">, "args": [...]}; a success {"ok": true, "name": <skin name>}.
extends RefCounted

const ObsPrefs := preload("res://obs_prefs.gd")

const ZIP_MAX := 40 * 1024 * 1024 # bytes: a bigger .zip is not opened (16 pictures of 2 MB and a stylesheet fit with room to spare)
const ENTRIES_MAX := 100 # entries (files and folders) looked at, in a zip or a folder
const DEPTH_MAX := 4 # folder levels looked at in a folder
const FRAME := "frame.png"
const FRAME_VERTICAL := "frame-vertical.png"
const PNG_SIGNATURE := [137, 80, 78, 71, 13, 10, 26, 10]
const JUNK := [".DS_Store", "Thumbs.db", "desktop.ini"] # files a file manager adds by itself; ignored, never copied


## path: a .zip, a .png or a folder on this computer (the OS path the file dialog gave); skin_dir: where the skins live
static func import_path(path: String, skin_dir: String) -> Dictionary:
	var lower := path.to_lower()
	var entries: Array = []
	var stem := path.get_file().get_basename()
	var reader := {}
	if DirAccess.dir_exists_absolute(path):
		stem = path.trim_suffix("/").trim_suffix("\\").get_file()
		var scan := _scan_folder(path, "", 0, entries)
		if scan != "":
			return _no(scan)
		reader = {"kind": "dir", "root": path}
	elif FileAccess.file_exists(path) and (lower.ends_with(".zip") or lower.ends_with(".png")):
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			return _no("read", [path.get_file()])
		var size := f.get_length()
		f.close()
		if lower.ends_with(".png"):
			entries = [{"path": FRAME, "size": size}]
			reader = {"kind": "png", "file": path}
		else:
			if size > ZIP_MAX:
				return _no("zip_big", [ZIP_MAX / (1024 * 1024)])
			var listed := _zip_entries(path)
			if listed.has("code"):
				return listed
			entries = listed.entries
			reader = {"kind": "zip", "file": path}
	elif FileAccess.file_exists(path):
		return _no("kind")
	else:
		return _no("read", [path.get_file()])
	var plan := plan_entries(entries)
	if not plan.ok:
		return plan
	# every file passed the names and the declared sizes: read them, and check what was really read
	var files := {}
	var zr: ZIPReader = null
	if reader.kind == "zip":
		zr = ZIPReader.new()
		if zr.open(reader.file) != OK:
			return _no("zip_bad")
	for fe: Dictionary in plan.files:
		var data := PackedByteArray()
		if reader.kind == "zip":
			data = zr.read_file(fe.path)
		else:
			var src: String = reader.file if reader.kind == "png" else str(reader.root).path_join(fe.path)
			var rf := FileAccess.open(src, FileAccess.READ)
			if rf != null:
				data = rf.get_buffer(rf.get_length())
				rf.close()
		var bad := check_file(fe.name, data)
		if bad != "":
			if zr != null:
				zr.close()
			var bad_args: Array = [fe.name]
			if bad == "css_size":
				bad_args = [ObsPrefs.SKIN_CSS_MAX / 1024]
			elif bad == "png_size":
				bad_args = [fe.name, ObsPrefs.SKIN_PNG_MAX / (1024 * 1024)]
			return _no(bad, bad_args)
		files[fe.name] = data
	if zr != null:
		zr.close()
	return _write(theme_name(stem), files, skin_dir)


## The checks that need only the list of files: [{path: "a/b.png", size: bytes}] -> {ok, files: [{path, name, size}]} or a refusal. A zip's own
## paths are checked here (the names it carries are never used to write): no "..", no absolute path, no drive, no backslash.
static func plan_entries(entries: Array) -> Dictionary:
	if entries.size() > ENTRIES_MAX:
		return _no("many_files", [ENTRIES_MAX])
	var files: Array = []
	for e: Dictionary in entries:
		var p: String = e.path
		if p == "" or p.contains("\\") or p.contains(":") or p.begins_with("/") or p.contains("\ufffd"): # a NUL in a name reaches us as U+FFFD (char(0) itself logs a parse error and tests for U+FFFD too)
			return _no("path", [_shown(p)])
		var parts := p.split("/")
		var is_dir := p.ends_with("/")
		for i in parts.size():
			if parts[i] == ".." or parts[i] == "." or (parts[i] == "" and not (is_dir and i == parts.size() - 1)):
				return _no("path", [_shown(p)])
		if is_dir or parts[0] == "__MACOSX" or JUNK.has(parts[parts.size() - 1]):
			continue
		files.append({"path": p, "parts": parts, "size": int(e.size)})
	if files.is_empty():
		return _no("empty")
	# a zip made from a folder holds that folder once at the top: look inside it
	var strip := true
	for fe: Dictionary in files:
		if fe.parts.size() < 2 or fe.parts[0] != files[0].parts[0]:
			strip = false
	var png_count := 0
	var seen := {}
	var out: Array = []
	for fe: Dictionary in files:
		var rel: PackedStringArray = fe.parts.slice(1) if strip else fe.parts
		if rel.size() != 1:
			return _no("subfolder", [_shown(fe.path)])
		var nm: String = rel[0]
		if not ObsPrefs.skin_file_ok(nm):
			return _no("bad_file", [_shown(nm)])
		if seen.has(nm):
			return _no("dup", [nm])
		seen[nm] = true
		if nm == "skin.css":
			if fe.size < 1 or fe.size > ObsPrefs.SKIN_CSS_MAX:
				return _no("css_size", [ObsPrefs.SKIN_CSS_MAX / 1024])
		else:
			png_count += 1
			if fe.size < 8 or fe.size > ObsPrefs.SKIN_PNG_MAX:
				return _no("png_size", [nm, ObsPrefs.SKIN_PNG_MAX / (1024 * 1024)])
		out.append({"path": fe.path, "name": nm, "size": fe.size})
	if png_count > ObsPrefs.SKIN_PNG_COUNT:
		return _no("png_count", [ObsPrefs.SKIN_PNG_COUNT])
	if not (seen.has("skin.css") or seen.has(FRAME) or seen.has(FRAME_VERTICAL)):
		return _no("empty")
	return {"ok": true, "files": out}


## The bytes really read: "" when fine, else the refusal code (a PNG must carry the PNG signature, a stylesheet must be text under its cap)
static func check_file(name: String, data: PackedByteArray) -> String:
	if name == "skin.css":
		return "" if (data.size() >= 1 and data.size() <= ObsPrefs.SKIN_CSS_MAX and not data.has(0)) else "css_size"
	if data.size() < 8 or data.size() > ObsPrefs.SKIN_PNG_MAX:
		return "png_size"
	for i in 8:
		if data[i] != PNG_SIGNATURE[i]:
			return "png_bad"
	return ""


## A skin name from a file or folder name: lower case, anything outside letters and digits becomes a dash, at most 24 characters; "theme" if nothing is left
static func theme_name(stem: String) -> String:
	var s := ""
	for ch in stem.to_lower():
		var ok_ch: bool = (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9")
		var c: String = ch if ok_ch else "-"
		if c == "-" and (s == "" or s.ends_with("-")):
			continue
		s += c
	s = s.left(24).trim_suffix("-")
	return s if s != "" else "theme"


## base, or base-2, base-3 ... (kept within 24 characters): a name that is a built-in skin or a folder already there is never overwritten
static func free_name(base: String, skin_dir: String) -> String:
	var n := base
	var i := 2
	while ObsPrefs.SKINS.has(n) or DirAccess.dir_exists_absolute(skin_dir.path_join(n)):
		var tail := "-%d" % i
		n = base.left(24 - tail.length()).trim_suffix("-") + tail
		i += 1
	return n


static func _write(base: String, files: Dictionary, skin_dir: String) -> Dictionary:
	var name := free_name(base, skin_dir)
	var dir := skin_dir.path_join(name)
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return _no("write")
	var done: Array = []
	for fn in files:
		done.append(fn) # before the write: a cut file goes too
		if preload("res://portal.gd").write_whole(dir.path_join(fn), files[fn]) != OK:
			_undo(dir, done)
			return _no("write")
	return {"ok": true, "name": name, "files": done}


static func _undo(dir: String, done: Array) -> void:
	for fn in done:
		DirAccess.remove_absolute(dir.path_join(fn))
	DirAccess.remove_absolute(dir)


# The files of a folder, recursively to DEPTH_MAX, as [{path: "rel/path", size}]. A refusal code, or "".
static func _scan_folder(root: String, rel: String, depth: int, out: Array) -> String:
	if depth > DEPTH_MAX:
		return "subfolder"
	var here := root if rel == "" else root.path_join(rel)
	for fn in DirAccess.get_files_at(here):
		var p := fn if rel == "" else rel + "/" + fn
		var f := FileAccess.open(root.path_join(p), FileAccess.READ)
		if f == null:
			return "read"
		out.append({"path": p, "size": f.get_length()})
		f.close()
		if out.size() > ENTRIES_MAX:
			return "many_files"
	for d in DirAccess.get_directories_at(here):
		var p := d if rel == "" else rel + "/" + d
		out.append({"path": p + "/", "size": 0})
		if out.size() > ENTRIES_MAX:
			return "many_files"
		var sub := _scan_folder(root, p, depth + 1, out)
		if sub != "":
			return sub
	return ""


# The entries of a .zip with their declared sizes, from its central directory (ZIPReader gives names only). The declared size is the one
# ZIPReader reads, so a size over the caps is refused before anything is inflated. Zip64 (a size field of 0xFFFFFFFF) counts as too big.
static func _zip_entries(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return _no("read", [path.get_file()])
	var len := f.get_length()
	var tail_len := mini(len, 65557)
	f.seek(len - tail_len)
	var tail := f.get_buffer(tail_len)
	var eocd := -1
	for i in range(tail.size() - 22, -1, -1):
		if tail[i] == 0x50 and tail[i + 1] == 0x4b and tail[i + 2] == 5 and tail[i + 3] == 6:
			eocd = i
			break
	if eocd < 0:
		f.close()
		return _no("zip_bad")
	var count := tail.decode_u16(eocd + 10)
	var cd_size := tail.decode_u32(eocd + 12)
	var cd_off := tail.decode_u32(eocd + 16)
	if count > ENTRIES_MAX:
		f.close()
		return _no("many_files", [ENTRIES_MAX])
	if cd_off + cd_size > len or cd_size > 1024 * 1024:
		f.close()
		return _no("zip_bad")
	f.seek(cd_off)
	var cd := f.get_buffer(cd_size)
	f.close()
	var entries: Array = []
	var pos := 0
	for _i in count:
		if pos + 46 > cd.size() or cd.decode_u32(pos) != 0x02014b50:
			return _no("zip_bad")
		var flags := cd.decode_u16(pos + 8)
		var usize := cd.decode_u32(pos + 24)
		var nlen := cd.decode_u16(pos + 28)
		var xlen := cd.decode_u16(pos + 30)
		var clen := cd.decode_u16(pos + 32)
		# Only stored (0) and deflate (8) can be inflated: any other method (7-Zip's LZMA or Deflate64) reads as no bytes, and that would be
		# reported as a picture or a stylesheet over its size limit
		var method := cd.decode_u16(pos + 10)
		if pos + 46 + nlen > cd.size() or (flags & 1) != 0 or (method != 0 and method != 8):
			return _no("zip_bad")
		entries.append({"path": cd.slice(pos + 46, pos + 46 + nlen).get_string_from_utf8(), "size": usize})
		pos += 46 + nlen + xlen + clen
	return {"entries": entries}


static func _no(code: String, args: Array = []) -> Dictionary:
	return {"ok": false, "code": code, "args": args}


# A name from a zip, made safe to show in a message: no control characters, at most 60 characters
static func _shown(s: String) -> String:
	var out := ""
	for ch in s:
		out += ch if ch.unicode_at(0) >= 32 and ch.unicode_at(0) != 127 else "?"
	return out.left(60)
