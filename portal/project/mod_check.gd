# SPDX-License-Identifier: GPL-3.0-or-later

# How far a modified game can go in co-op, decided from the image alone. res://mods/<record id>.bin describes what co-op
# needs from the clean game of that code and revision: hashes, addresses, masks and numbers, no byte of any game.
# check() answers {level, why, broken, refused, groups, scripts_changed, record}:
#   level  "A" full co-op, "B" on trial (engine code changed elsewhere), "C" limited (the groups in `groups` are off),
#          "S" play alone, "R" not a supported base
#   why    a code for the caller to translate, never a sentence
#   broken the names of the things co-op needs that the image no longer has, sorted
# Static, no nodes, the image is only read: safe to call from a Thread (the hashing of a 16 MiB image takes a while).
extends RefCounted

const ROM := 0x08000000
const MIN_IMAGE := 0x200
const MAX_IMAGE := 0x2000000
const MAX_MANIFEST := 0x100000
const VERSION := 2
const RULES := 5 # raise it when this file starts answering differently for the same image and manifest: stored verdicts are asked again
const TEXT_MAX := 256
const DIR := "res://mods/"

# The only record ids the app ever hands to the client (COOP_ROM_BASE): one per manifest.
const RECORDS := ["bped", "bpee", "bpef", "bpei", "bpes", "bpgd", "bpge", "bpge1", "bpgf", "bpgi", "bpgs", "bprd", "bpre", "bpre1",
	"bprf", "bpri", "bprs", "rr41"]

# Manifests of the hacks the app ships, made from their official image. A changed copy of one carries the clean game's code, so it is
# compared with the game first and, when that says "play alone", with the hack. Against its hack only a change the comparison can
# vouch for passes (level A: same size, every code byte and every dependency as they were); anything else plays alone.
const HACK_RECORDS := ["rr41"]
const HACKS_OVER := {"bpre": "rr41"} # the game's record -> the hack built on it

static var manifest_dir := DIR # tests point it elsewhere


# Which rules and manifest a verdict was reached with: the format version, the comparison's rules and the manifest's own checksum (its
# last 20 bytes). A stored verdict with another stamp is stale.
static func stamp(record: String) -> String:
	var out := "%d.%d:%s" % [VERSION, RULES, _manifest_sum(record)]
	var hack: String = HACKS_OVER.get(record, "") # the game's verdict also depends on the hack's manifest
	var other := _manifest_sum(hack)
	return out if other == "none" else out + "+" + other


static func _manifest_sum(record: String) -> String:
	var f := FileAccess.open(manifest_dir + record + ".bin", FileAccess.READ) if RECORDS.has(record) else null
	if f == null or f.get_length() < 20:
		return "none"
	f.seek(f.get_length() - 20)
	return f.get_buffer(20).hex_encode()


# The verdict a modified game's entry holds, {level, why, record}; {} when there is none or its manifest changed since
static func stored(cfg_path: String) -> Dictionary:
	var cfg := ConfigFile.new()
	if not FileAccess.file_exists(cfg_path) or cfg.load(cfg_path) != OK or not cfg.has_section_key("coop", "level"):
		return {}
	var record := str(cfg.get_value("coop", "record", ""))
	if str(cfg.get_value("coop", "manifest", "")) != stamp(record):
		return {}
	return {"level": str(cfg.get_value("coop", "level", "")), "why": str(cfg.get_value("coop", "why", "")), "record": record}


# The Lua that names the clean game of a modified image to the client, run before its entry point. Anything that is not one of RECORDS
# clears it.
static func base_lua(record: String) -> String:
	return "COOP_ROM_BASE='%s'" % record if RECORDS.has(record) else "COOP_ROM_BASE=nil"


# The record id a supported image of this header would have, "" when the header is not a GBA one.
static func record_of(image: PackedByteArray) -> String:
	if image.size() < MIN_IMAGE or image.size() > MAX_IMAGE or image[0xB2] != 0x96:
		return ""
	var code := ""
	for i in 4:
		var c := image[0xAC + i]
		if c < 0x41 or c > 0x5A:
			return ""
		code += String.chr(c)
	return code.to_lower() + (str(image[0xBC]) if image[0xBC] != 0 else "")


static func check_image(image: PackedByteArray) -> Dictionary:
	var id := record_of(image)
	if id == "":
		return _answer("R", "not_gba")
	var path := manifest_dir + id + ".bin"
	if not FileAccess.file_exists(path):
		return _answer("R", "not_supported")
	var out := check(image, FileAccess.get_file_as_bytes(path))
	var hack: String = HACKS_OVER.get(id, "")
	if out.level == "S" and hack != "" and FileAccess.file_exists(manifest_dir + hack + ".bin"):
		var as_hack := check(image, FileAccess.get_file_as_bytes(manifest_dir + hack + ".bin"))
		if as_hack.level == "A":
			return as_hack
	return out


# `full` skips the shortcut for an image identical to the clean game, so a test can see that every comparison passes.
static func check(image: PackedByteArray, manifest: PackedByteArray, full := false) -> Dictionary:
	var m := _parse(manifest)
	if m.is_empty():
		return _answer("R", "bad_manifest")
	var size := image.size()
	if size < MIN_IMAGE or size > MAX_IMAGE or image[0xB2] != 0x96:
		return _answer("R", "not_gba", m)
	if image.slice(0xAC, 0xB0) != m.code or image[0xBC] != m.rev:
		return _answer("R", "not_this_game", m)
	if not full and size == m.size and _sha1(image) == m.sha1:
		return _answer("A", "identical", m)

	var broken: Array = []  # [name, group]
	var lost := 0
	for f in m.fns:
		var s := _function(image, f, m.text)
		if s == "changed":
			lost += 1
		if s == "changed" or s == "hooked":
			broken.append([f.name, f.group])
	for d in m.data:
		if _data_broken(image, d):
			broken.append([d.name, d.group])
	var refused: Array = []
	for x in m.exact:
		if _same(image, x.at, x.len, x.hash):
			continue
		if x.flags & 2 and not _text_in_place(image, x.name, x.at):
			refused.append(x.name)
		if not (x.flags & 4) or (x.flags & 1):
			broken.append([x.name, x.group])

	var changed_scripts := 0
	for s in m.scripts:
		var off: int = s[0] - ROM
		if off < 0 or off + 16 > size or _h(_strip(image.slice(off, off + 16))) != s[1]:
			changed_scripts += 1

	var room: bool = _free(image, m.stub_base, m.stub_max) and _free(image, m.table_base, m.table_max) \
		and _free(image, ROM + m.size - 0x10000, 0x10000) and _ewram_words(image, m.ewram_lo, m.ewram_hi) <= m.ewram_count

	var names: Array = []
	var groups: Array = []
	for b in broken:
		if b[1] == "cosmetic":
			continue
		names.append(b[0])
		if not groups.has(b[1]):
			groups.append(b[1])
	names.sort()
	groups.sort()

	var out: Dictionary
	if lost * 3 > m.fn_total:
		out = _answer("S", "rebuilt", m)
	elif not room:
		out = _answer("S", "no_room", m)
	elif groups.has("core") or groups.has("link"):
		out = _answer("S", "core", m)
	elif not refused.is_empty():
		out = _answer("S", "loader_refuses", m)
	elif not groups.is_empty():
		out = _answer("C", "limited", m)
	elif _engine_changed(image, m.text) or _pointers_changed(image, m):
		out = _answer("B", "engine", m)
	else:
		out = _answer("A", "data", m)
	out.broken = names
	out.groups = groups
	out.refused = refused
	out.scripts_changed = changed_scripts
	if HACK_RECORDS.has(m.id) and (out.level != "A" or size != m.size):
		out.level = "S"
	return out


static func _answer(level: String, why: String, m: Dictionary = {}) -> Dictionary:
	return {"level": level, "why": why, "broken": [], "refused": [], "groups": [], "scripts_changed": 0, "record": m.get("id", "")}


static func _sha1(b: PackedByteArray) -> PackedByteArray:
	var c := HashingContext.new()
	c.start(HashingContext.HASH_SHA1)
	if not b.is_empty():
		c.update(b)
	return c.finish()


static func _h(b: PackedByteArray) -> PackedByteArray:
	return _sha1(b).slice(0, 8)


static func _same(image: PackedByteArray, at: int, n: int, hash: PackedByteArray) -> bool:
	var off := at - ROM
	return off >= 0 and off + n <= image.size() and _h(image.slice(off, off + n)) == hash


# The loader compares a few texts only to know they are still there: a translation made in place rewrites them. The rule of
# lua/lib/loader.lua text_in_place; a code site never passes this way.
static func _text_in_place(image: PackedByteArray, name: String, at: int) -> bool:
	var off := at - ROM
	if not (name.begins_with("gText_") or name.begins_with("sText_")) or off < 1 or off + 2 >= image.size():
		return false
	var first := off + 1 if image[off] == 0xFF else off # a text on an odd address is listed on the terminator before it
	if image[first - 1] != 0xFF:
		return false
	return image.slice(first, first + TEXT_MAX).find(0xFF) > 0


static func _in_text(text: Array, at: int) -> bool:
	for t in text:
		if at >= t[0] and at < t[1]:
			return true
	return false


# "intact", "repointed" (only pointers to other ROM data differ), "hooked" or "changed".
static func _function(image: PackedByteArray, f: Dictionary, text: Array) -> String:
	var off: int = f.at - ROM
	var n: int = f.size
	if off < 0 or off + n > image.size():
		return "changed"
	var body := image.slice(off, off + n)
	if f.plain:
		return "intact" if _h(body) == f.masked else "changed"
	if _h(body) == f.raw:
		return "intact"
	var codes: PackedByteArray = f.codes
	var cut := body.duplicate()
	for i in range(0, n - 1, 2):
		var k := (codes[i >> 3] >> (i & 6)) & 3
		if k == 1:  # a call: only the opcode bits count
			cut[i] = 0
			cut[i + 1] = cut[i + 1] & 0xF8
		elif k == 2:  # a pointer
			cut[i] = 0
			cut[i + 1] = 0
	if _h(cut) != f.masked:
		return "changed"
	var bits: PackedByteArray = f.bits
	for w in n >> 2:
		var at: int = w * 4 + ((4 - (f.at & 3)) & 3)
		if at + 4 > n or not (bits[w >> 3] & (1 << (w & 7))):
			continue
		var v := body.decode_u32(at)
		if v < ROM or _in_text(text, v & ~1):
			return "hooked"
		body.encode_u32(at, 0)
	return "repointed" if _h(body) == f.blank else "hooked"


# A table or variable: unchanged, or still pointed at from everywhere the clean game points at it.
static func _data_broken(image: PackedByteArray, d: Dictionary) -> bool:
	var in_rom: bool = d.at >= ROM
	if in_rom and not d.hash.is_empty() and _same(image, d.at, d.size, d.hash):
		return false
	var seen: int = d.wits.size()
	var kept := 0
	for w in d.wits:
		var off: int = w[0] - ROM
		if off >= 0 and off + 4 <= image.size() and image.decode_u32(off) == ((d.at + w[1]) & 0xFFFFFFFF):
			kept += 1
	if in_rom:
		return seen == 0 or kept < seen
	return kept < seen


# Sixteen bytes of a script with whatever looks like a ROM pointer blanked, byte position by byte position.
static func _strip(b: PackedByteArray) -> PackedByteArray:
	for i in b.size() - 3:
		if b[i + 3] == 8 or b[i + 3] == 9:
			b[i] = 0
			b[i + 1] = 0
			b[i + 2] = 0
			b[i + 3] = 0
	return b


static func _free(image: PackedByteArray, at: int, n: int) -> bool:
	var off := at - ROM
	return off >= 0 and off + n <= image.size() and image.slice(off, off + n).count(0xFF) == n


# Aligned words holding an address in [lo, hi) that code loads (a chance word inside a picture or a sound is loaded by none).
# Searched by their top byte, which lo and hi - 1 share.
static func _ewram_words(image: PackedByteArray, lo: int, hi: int) -> int:
	var top := lo >> 24
	var count := 0
	var i := image.find(top, 3)
	while i >= 0:
		if (i & 3) == 3:
			var v := image.decode_u32(i - 3)
			if v >= lo and v < hi and _loaded(image, i - 3):
				count += 1
		i = image.find(top, i + 1)
	return count


# Whether a Thumb "ldr rN, [pc]" before the word at w names it.
static func _loaded(image: PackedByteArray, w: int) -> bool:
	var p := w - 2
	while p >= 0 and p >= w - 1024:
		var h := image.decode_u16(p)
		if (h & 0xF800) == 0x4800 and ((p + 4) & ~3) + (h & 0xFF) * 4 == w:
			return true
		p -= 2
	return false


static func _engine_changed(image: PackedByteArray, text: Array) -> bool:
	for t in text:
		if not _same(image, t[0], t[1] - t[0], t[2]):
			return true
	return false


# The function pointers the clean game holds in data, hashed together.
static func _pointers_changed(image: PackedByteArray, m: Dictionary) -> bool:
	var words := PackedByteArray()
	for p in m.pointers:
		var off: int = p[0] - ROM
		words.append_array(image.slice(off, off + p[1] * 4))
	return _h(words) != m.pointer_hash


# The manifest as a dictionary, {} when it is not one: wrong magic, version or checksum, cut short or too large.
static func _parse(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < 64 or bytes.size() > MAX_MANIFEST or bytes.slice(0, 4).get_string_from_ascii() != "TWMC":
		return {}
	var end := bytes.size() - 20
	if _sha1(bytes.slice(0, end)) != bytes.slice(end):
		return {}
	var r := Reader.new(bytes.slice(0, end))
	r.skip(4)
	if r.u16() != VERSION:
		return {}
	var m := {"id": r.text(), "code": r.raw(4), "rev": r.u8(), "size": r.u32(), "sha1": r.raw(20)}
	for k in ["stub_base", "stub_max", "table_base", "table_max", "ewram_lo", "ewram_hi", "ewram_count"]:
		m[k] = r.u32()
	var groups: Array = []
	for i in r.u16():
		groups.append(r.text())
		if not r.ok:
			return {}
	var group := func() -> String:
		var g := r.u8()
		if g >= groups.size():
			r.ok = false
			return ""
		return groups[g]
	var ranges: Array = []
	for i in r.u16():
		ranges.append([r.u32(), r.u32(), r.raw(8)])
		if not r.ok:
			return {}
	m.text = ranges
	var pointers: Array = []
	for i in r.u16():
		pointers.append([r.u32(), r.u16()])
		if not r.ok:
			return {}
	m.pointers = pointers
	m.pointer_hash = r.raw(8)
	m.fn_total = r.u16()
	var fns: Array = []
	for i in r.u16():
		var f := {"at": r.u32(), "size": r.u32(), "group": group.call(), "name": r.text(), "plain": r.u8() == 1, "masked": r.raw(8)}
		if not f.plain:
			f.raw = r.raw(8)
			f.blank = r.raw(8)
			f.codes = r.raw((f.size + 7) >> 3)
			f.bits = r.raw((f.size + 31) >> 5)
		fns.append(f)
		if not r.ok:
			return {}
	m.fns = fns
	var data: Array = []
	for i in r.u16():
		var d := {"at": r.u32(), "size": r.u32(), "group": group.call(), "name": r.text()}
		d.hash = r.raw(8) if r.u8() == 1 else PackedByteArray()
		var wits: Array = []
		for j in r.u8():
			var at := r.u32()
			wits.append([at, r.u32()])
		d.wits = wits
		data.append(d)
		if not r.ok:
			return {}
	m.data = data
	var exact: Array = []
	for i in r.u16():
		exact.append({"at": r.u32(), "len": r.u8(), "flags": r.u8(), "group": group.call(), "name": r.text(), "hash": r.raw(8)})
		if not r.ok:
			return {}
	m.exact = exact
	var scripts: Array = []
	for i in r.u16():
		scripts.append([r.u32(), r.raw(8)])
		if not r.ok:
			return {}
	m.scripts = scripts
	return m if r.ok and r.pos == end else {}


# Little-endian reads that stop at the end instead of failing: past it they give zeros and `ok` turns false.
class Reader:
	var b: PackedByteArray
	var pos := 0
	var ok := true

	func _init(bytes: PackedByteArray) -> void:
		b = bytes

	func skip(n: int) -> bool:
		if not ok or n < 0 or pos + n > b.size():
			ok = false
			return false
		pos += n
		return true

	func raw(n: int) -> PackedByteArray:
		return b.slice(pos - n, pos) if skip(n) else PackedByteArray()

	func u8() -> int:
		return b[pos - 1] if skip(1) else 0

	func u16() -> int:
		return b.decode_u16(pos - 2) if skip(2) else 0

	func u32() -> int:
		return b.decode_u32(pos - 4) if skip(4) else 0

	func text() -> String:
		return raw(u8()).get_string_from_utf8()
