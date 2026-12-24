# SPDX-License-Identifier: GPL-3.0-or-later

## A file the player picked, turned into a library entry. Today: a border, either one picture (PNG, JPG, WebP) or a .zip with a
## full-screen libretro overlay (.cfg and its picture). What a file is comes from its bytes, never from its name. Every limit is
## checked before the step that would cost: the file's size before reading it, a picture's pixel size from its header before
## decoding, a zip's entry count and declared sizes before unpacking. No path from a zip reaches the disk, and nothing is run.
## A refusal is {"error": code, "args": [...]} (texts: library_screen.gd).
extends RefCounted

const ObsImport := preload("res://obs_import.gd")

const IMAGE_MAX := 16 * 1024 * 1024
const ZIP_MAX := 40 * 1024 * 1024
const EXPANDED_MAX := 64 * 1024 * 1024
const CFG_MAX := 64 * 1024
const SIDE_MAX := 4096
const SIDE_MIN := 16


static func _no(code: String, args: Array = []) -> Dictionary:
	return {"error": code, "args": args}


## path: what the file dialog gave (a path, or a content:// URI on Android). {"entry": e} or a refusal.
static func import_border(lib: RefCounted, path: String) -> Dictionary:
	var source := path.uri_decode().get_file() if path.begins_with("content://") else path.get_file()
	source = source.get_slice(":", source.get_slice_count(":") - 1) # "primary:Pictures" style ids
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return _no("read", [source])
	var head := f.get_buffer(4)
	var is_zip := head.size() == 4 and head[0] == 0x50 and head[1] == 0x4b and head[2] == 3 and head[3] == 4
	var cap := ZIP_MAX if is_zip else IMAGE_MAX
	var data := head
	while data.size() <= cap: # in pieces: a content:// file may not say its length
		var more := f.get_buffer(mini(1 << 20, cap + 1 - data.size()))
		if more.is_empty():
			break
		data.append_array(more)
	f.close()
	if data.size() > cap:
		return _no("big", [cap / (1024 * 1024)])
	var picture := data
	if is_zip:
		var got := from_zip(data)
		if got.has("error"):
			return got
		picture = got.picture
		if got.name != "":
			source = got.name if source == "" else source
	var checked := check_picture(picture)
	if checked.has("error"):
		return checked
	var hole := find_hole(checked.image)
	var res: Dictionary = lib.add("border", source.get_basename(), source, "picture." + checked.type, picture,
		{"w": checked.image.get_width(), "h": checked.image.get_height(), "hole": [hole.position.x, hole.position.y, hole.size.x, hole.size.y]})
	if res.has("error"):
		return _no(res.error, [res.get("name", "")])
	return res


## {"type": "png"|"jpg"|"webp", "w", "h"} read from the header alone, {} when the bytes are none of the three
static func header(d: PackedByteArray) -> Dictionary:
	var n := d.size()
	if n >= 24 and d.slice(0, 8) == PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10]) and d.slice(12, 16).get_string_from_ascii() == "IHDR":
		return {"type": "png", "w": _be32(d, 16), "h": _be32(d, 20)}
	if n >= 4 and d[0] == 0xff and d[1] == 0xd8 and d[2] == 0xff:
		var at := 2
		while at + 9 <= n:
			if d[at] != 0xff:
				return {}
			var m := d[at + 1]
			if m == 0xff: # fill byte
				at += 1
				continue
			if m >= 0xc0 and m <= 0xcf and m != 0xc4 and m != 0xc8 and m != 0xcc: # start of frame
				return {"type": "jpg", "w": (d[at + 7] << 8) | d[at + 8], "h": (d[at + 5] << 8) | d[at + 6]}
			if m == 0x01 or (m >= 0xd0 and m <= 0xd8):
				at += 2
			else:
				at += 2 + ((d[at + 2] << 8) | d[at + 3])
		return {}
	if n >= 30 and d.slice(0, 4).get_string_from_ascii() == "RIFF" and d.slice(8, 12).get_string_from_ascii() == "WEBP":
		match d.slice(12, 16).get_string_from_ascii():
			"VP8X":
				return {"type": "webp", "w": (d[24] | (d[25] << 8) | (d[26] << 16)) + 1, "h": (d[27] | (d[28] << 8) | (d[29] << 16)) + 1}
			"VP8 ":
				return {"type": "webp", "w": (d[26] | (d[27] << 8)) & 0x3fff, "h": (d[28] | (d[29] << 8)) & 0x3fff}
			"VP8L":
				return {"type": "webp", "w": (d[21] | ((d[22] & 0x3f) << 8)) + 1, "h": ((d[22] >> 6) | (d[23] << 2) | ((d[24] & 0x0f) << 10)) + 1}
	return {}


static func _be32(d: PackedByteArray, at: int) -> int:
	return (d[at] << 24) | (d[at + 1] << 16) | (d[at + 2] << 8) | d[at + 3]


## {"type", "image": Image} or a refusal
static func check_picture(data: PackedByteArray) -> Dictionary:
	if data.size() > IMAGE_MAX:
		return _no("big", [IMAGE_MAX / (1024 * 1024)])
	var h := header(data)
	if h.is_empty():
		return _no("kind")
	if h.w < SIDE_MIN or h.h < SIDE_MIN or h.w > SIDE_MAX or h.h > SIDE_MAX:
		return _no("pixels", [h.w, h.h, SIDE_MAX])
	var img := Image.new()
	var err: Error = img.load_png_from_buffer(data) if h.type == "png" else (img.load_jpg_from_buffer(data) if h.type == "jpg" else img.load_webp_from_buffer(data))
	if err != OK or img.is_empty() or img.get_width() > SIDE_MAX or img.get_height() > SIDE_MAX:
		return _no("broken")
	return {"type": h.type, "image": img}


## The see-through window in the middle of a bezel, as a rectangle of its pixels; Rect2() when the middle is not see-through
## (then the picture is drawn over the middle of it, as over a wallpaper)
static func find_hole(img: Image) -> Rect2:
	var w := img.get_width()
	var h := img.get_height()
	var cx := w / 2
	var cy := h / 2
	if img.detect_alpha() == Image.ALPHA_NONE or img.get_pixel(cx, cy).a >= 0.5:
		return Rect2()
	var l := cx
	var r := cx
	var t := cy
	var b := cy
	while l > 0 and img.get_pixel(l - 1, cy).a < 0.5:
		l -= 1
	while r < w - 1 and img.get_pixel(r + 1, cy).a < 0.5:
		r += 1
	while t > 0 and img.get_pixel(cx, t - 1).a < 0.5:
		t -= 1
	while b < h - 1 and img.get_pixel(cx, b + 1).a < 0.5:
		b += 1
	var hole := Rect2(l, t, r - l + 1, b - t + 1)
	return hole if hole.size.x >= w / 4.0 and hole.size.y >= h / 4.0 else Rect2()


## The picture of a full-screen overlay in the zip: {"picture": bytes, "name": its file name} or a refusal
static func from_zip(data: PackedByteArray) -> Dictionary:
	var tmp := "user://library-import-%d.zip" % OS.get_process_id()
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return _no("write")
	var whole := f.store_buffer(data)
	f.close()
	if not whole: # the disk is full: the piece that did fit goes
		DirAccess.remove_absolute(tmp)
		return _no("write")
	var got := _from_zip_file(tmp)
	DirAccess.remove_absolute(tmp)
	return got


static func _from_zip_file(tmp: String) -> Dictionary:
	var listed: Dictionary = ObsImport._zip_entries(tmp) # the zip's own list, read without unpacking (100 entries at most)
	if listed.has("code"):
		return _no("zip_many" if listed.code == "many_files" else "zip_bad")
	var sizes := {}
	var total := 0
	for e: Dictionary in listed.entries:
		var p: String = e.path
		if p.begins_with("/") or p.contains("\\") or p.contains(":") or p.split("/").has(".."):
			return _no("zip_path")
		total += int(e.size)
		sizes[p] = int(e.size)
	if total > EXPANDED_MAX:
		return _no("zip_expanded", [EXPANDED_MAX / (1024 * 1024)])
	var cfgs: Array = sizes.keys().filter(func(p): return p.to_lower().ends_with(".cfg") and not p.begins_with("__MACOSX") and sizes[p] <= CFG_MAX)
	if cfgs.is_empty():
		return _no("zip_no_cfg")
	cfgs.sort()
	var z := ZIPReader.new()
	if z.open(tmp) != OK:
		return _no("zip_bad")
	var out := _no("zip_no_overlay")
	for c: String in cfgs:
		var cfg := overlay_cfg(z.read_file(c).get_string_from_utf8())
		var img: String = cfg.get("overlay0_overlay", "")
		if img == "" or cfg.get("overlay0_full_screen", "true") == "false":
			continue
		var at := join(c.get_base_dir(), img)
		if at == "" or not sizes.has(at) or sizes[at] > IMAGE_MAX:
			out = _no("zip_no_picture")
			continue
		out = {"picture": z.read_file(at), "name": at.get_file()}
		break
	z.close()
	return out


## The `key = value` lines of an overlay .cfg
static func overlay_cfg(text: String) -> Dictionary:
	var out := {}
	for line in text.split("\n"):
		var eq := line.find("=")
		if line.strip_edges().begins_with("#") or eq < 0:
			continue
		out[line.left(eq).strip_edges()] = line.substr(eq + 1).strip_edges().trim_prefix("\"").trim_suffix("\"")
	return out


## `rel` from the folder `dir`, inside the zip; "" when it would leave it
static func join(dir: String, rel: String) -> String:
	if rel.begins_with("/") or rel.contains(":") or rel.contains("\\"):
		return ""
	var parts: Array = [] if dir == "" else Array(dir.split("/"))
	for p in rel.split("/"):
		if p == "..":
			if parts.is_empty():
				return ""
			parts.pop_back()
		elif p != "." and p != "":
			parts.append(p)
	return "/".join(parts)
