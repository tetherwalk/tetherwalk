# SPDX-License-Identifier: GPL-3.0-or-later

## Getting at the game inside what the player picked: a zip with the game (or a patch) in it, and a dump of a game the app plays
## with a different length (padding cut off or added, a 512-byte copier header in front). Static and free of nodes, so it runs on a
## worker thread. A zip entry's name is never used as a path: it is only shown, after cleaning.
extends RefCounted

const RomLibrary := preload("res://rom_library.gd")

const MAX_BYTES := 67108864 # 64 MiB: no game or patch is read above this, packed or not
const COPIER := 512
const MAX_DIRECTORY := 4194304 # a zip's table of contents
const MIN_UNNAMED := 1048576 # an entry without a game's extension is taken for one only when it is at least this large

const GAME_EXT := ["gba", "agb"]
const MAYBE_GAME_EXT := ["bin", "rom", ""]
const PATCH_EXT := ["ips", "ups", "bps"]


## The exact bytes of one of `list`'s dumps that `data` holds under a different length, else empty. Only an exact hash counts.
static func unpad(data: PackedByteArray, list: Array) -> PackedByteArray:
	var size := data.size()
	if size == RomLibrary.SIZE + COPIER:
		var cut := data.slice(COPIER)
		if _known(cut, list):
			return cut
	if size > RomLibrary.SIZE:
		var extra := data.slice(RomLibrary.SIZE)
		for byte in [0xFF, 0x00]:
			if extra == _filled(extra.size(), byte):
				var whole := data.slice(0, RomLibrary.SIZE)
				if _known(whole, list):
					return whole
	elif size >= 0xC0 and size < RomLibrary.SIZE and _family_header(data, list):
		for byte in [0xFF, 0x00]:
			var padded := data.duplicate()
			padded.append_array(_filled(RomLibrary.SIZE - size, byte))
			if _known(padded, list):
				return padded
	return PackedByteArray()


static func _family_header(data: PackedByteArray, list: Array) -> bool:
	var code: String = RomLibrary.header(data).code
	return list.any(func(r): return r.code == code and r.revision == data[0xBC])


static func _known(data: PackedByteArray, list: Array) -> bool:
	return not RomLibrary.match_record(data, list).is_empty()


static func _filled(size: int, byte: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(size)
	out.fill(byte)
	return out


# ---- zip --------------------------------------------------------------------------------------


static func is_zip(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var head := f.get_buffer(4).hex_encode()
	return head == "504b0304" or head == "504b0506" # the second: a zip with nothing in it


## The zip's table of contents, read without opening any file in it: {"entries": [{name, size, packed, offset, crc, method, locked}]},
## or {"error": "damaged" | "method" | "unreadable"}
static func entries(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"error": "unreadable"}
	var length := f.get_length()
	var span := mini(length, 22 + 65535)
	f.seek(length - span)
	var tail := f.get_buffer(span)
	var at := tail.size() - 22
	while at >= 0 and not (tail[at] == 0x50 and tail[at + 1] == 0x4B and tail[at + 2] == 5 and tail[at + 3] == 6):
		at -= 1
	if at < 0:
		return {"error": "damaged"}
	var count := tail.decode_u16(at + 10)
	var size := tail.decode_u32(at + 12)
	var offset := tail.decode_u32(at + 16)
	if count == 0xFFFF or offset == 0xFFFFFFFF: # zip64
		return {"error": "method"}
	if size > MAX_DIRECTORY or offset + size > length:
		return {"error": "damaged"}
	f.seek(offset)
	var dir := f.get_buffer(size)
	var out: Array = []
	var p := 0
	for i in count:
		if p + 46 > dir.size() or dir.decode_u32(p) != 0x02014B50:
			return {"error": "damaged"}
		var name_len := dir.decode_u16(p + 28)
		out.append({"name": dir.slice(p + 46, p + 46 + name_len).get_string_from_utf8(), "locked": dir.decode_u16(p + 8) & 1 == 1,
			"method": dir.decode_u16(p + 10), "crc": dir.decode_u32(p + 16), "packed": dir.decode_u32(p + 20),
			"size": dir.decode_u32(p + 24), "offset": dir.decode_u32(p + 42)})
		p += 46 + name_len + dir.decode_u16(p + 30) + dir.decode_u16(p + 32)
	return {"entries": out}


# The files of a zip, without folders and without the copies macOS adds beside each one
static func _files(list: Array) -> Array:
	return list.filter(func(e): return not (e.name.ends_with("/") or e.name.begins_with("__MACOSX/") or shown_name(e.name).begins_with("._")))


## The entries of `list` that may be what the picker asked for ("rom" or "patch")
static func candidates(list: Array, want: String) -> Array:
	var files := _files(list)
	if want == "patch":
		return files.filter(func(e): return PATCH_EXT.has(_ext(e.name)))
	var games := files.filter(func(e): return GAME_EXT.has(_ext(e.name)))
	if games.is_empty():
		games = files.filter(func(e): return MAYBE_GAME_EXT.has(_ext(e.name)) and e.size >= MIN_UNNAMED)
	return games


## What a zip without a candidate holds: "empty", "patch", "save", "archive" or "other"
static func holds(list: Array) -> String:
	var files := _files(list)
	if files.is_empty():
		return "empty"
	for kind in [["patch", PATCH_EXT], ["save", ["sav", "srm"]], ["archive", ["zip", "7z", "rar"]]]:
		if files.any(func(e): return kind[1].has(_ext(e.name))):
			return kind[0]
	return "other"


## Up to three of the zip's file names, for a sentence
static func names(list: Array) -> String:
	var files := _files(list)
	var out := PackedStringArray()
	for e in files.slice(0, 3):
		out.append(shown_name(e.name))
	return ", ".join(out) + (", ..." if files.size() > 3 else "")


## An entry's name as text on screen: the file part only, no control characters, not too long
static func shown_name(name: String) -> String:
	var base := name.replace("\\", "/").get_file()
	var out := ""
	for i in base.length():
		if base.unicode_at(i) >= 0x20:
			out += base[i]
	return out if out.length() <= 48 else out.left(30) + "..." + out.right(15)


static func _ext(name: String) -> String:
	return shown_name(name).get_extension().to_lower()


## Unpacks one entry of entries() into `dest`. "" or "locked" | "too_large" | "method" | "damaged" | "save_failed". The checksum is
## verified, and `dest` is only ever a whole file.
static func extract(path: String, entry: Dictionary, dest: String) -> String:
	if entry.locked:
		return "locked"
	if entry.size > MAX_BYTES + COPIER or entry.packed > MAX_BYTES + 1048576:
		return "too_large"
	if entry.method != 0 and entry.method != 8: # stored or deflate
		return "method"
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return "damaged"
	f.seek(entry.offset)
	var head := f.get_buffer(30)
	if head.size() < 30 or head.decode_u32(0) != 0x04034B50 or entry.size == 0:
		return "damaged"
	f.seek(entry.offset + 30 + head.decode_u16(26) + head.decode_u16(28))
	var data := f.get_buffer(entry.packed)
	f.close()
	if data.size() != entry.packed:
		return "damaged"
	if entry.method == 8:
		# as a gzip stream, so that the unpacking also checks the zip's CRC-32
		var gz := PackedByteArray([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3])
		gz.append_array(data)
		gz.resize(gz.size() + 8)
		gz.encode_u32(gz.size() - 8, entry.crc)
		gz.encode_u32(gz.size() - 4, entry.size)
		data = gz.decompress(entry.size, FileAccess.COMPRESSION_GZIP)
	else:
		var gz := data.compress(FileAccess.COMPRESSION_GZIP) # its trailer carries the CRC-32 of the stored bytes
		if gz.decode_u32(gz.size() - 8) != entry.crc:
			return "damaged"
	if data.size() != entry.size:
		return "damaged"
	DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
	return "" if preload("res://portal.gd").write_atomic(dest, data) == OK else "save_failed"


## A file name for the unpacked copy, made from the picked zip's own name (never from a name inside it)
static func temp_name(picked: String, ext: String) -> String:
	var base := picked.replace("\\", "/").get_file().get_basename()
	var out := ""
	for i in base.length():
		if base.unicode_at(i) >= 0x20 and not "/\\:*?\"<>|".contains(base[i]):
			out += base[i]
	out = out.left(60).lstrip(". ").rstrip(". ")
	var device := out.get_slice(".", 0).to_upper()
	if out == "" or ["CON", "PRN", "AUX", "NUL"].has(device) or (device.length() == 4 and ["COM", "LPT"].has(device.left(3))):
		out = "game"
	return out + "." + ext
