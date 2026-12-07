# SPDX-License-Identifier: GPL-3.0-or-later

## IPS patches ("PATCH" ... "EOF"), applied in memory. Layout, written from the format's description:
##   "PATCH", then records until "EOF": a 3-byte big-endian offset, a 2-byte big-endian size and that many bytes; or, when the size is 0,
##   a 2-byte run length and one byte to repeat. After "EOF" an optional 3-byte big-endian length cuts the result to that size.
## IPS carries NO checksum of any kind, so what proves the right ROM went in is the caller's hash of the source (patch_flow.gd) and
## of the result. Within the format the only things that can be checked are the structure (a missing "EOF" is a truncated file) and
## bounds (a record past the 32 MiB a cartridge can hold is refused).
extends RefCounted

const Util := preload("res://patch_util.gd")
const Lang := preload("res://lang.gd")


static func apply(src: PackedByteArray, patch: PackedByteArray) -> Dictionary:
	if patch.size() < 8:
		return Util.fail("truncated", Lang.t("The patch file is cut short."))
	if Util.magic(patch, 5) != "PATCH":
		return Util.fail("format", Lang.t("Not an IPS patch."))
	# pass 1: read the records, find how far the result reaches
	var recs: Array = [] # [offset, length, data position, rle value or -1]
	var pos := 5
	var reach := src.size()
	var cut := -1
	var closed := false
	while pos + 3 <= patch.size():
		var off := (patch[pos] << 16) | (patch[pos + 1] << 8) | patch[pos + 2]
		pos += 3
		if off == 0x454F46: # "EOF"
			closed = true
			if patch.size() - pos == 3:
				cut = (patch[pos] << 16) | (patch[pos + 1] << 8) | patch[pos + 2]
			elif patch.size() != pos:
				return Util.fail("corrupt", Lang.t("The patch file is damaged (data after its end mark)."))
			break
		if pos + 2 > patch.size():
			return Util.fail("truncated", Lang.t("The patch file is cut short."))
		var n := (patch[pos] << 8) | patch[pos + 1]
		pos += 2
		var rle := -1
		var data_at := pos
		if n == 0:
			if pos + 3 > patch.size():
				return Util.fail("truncated", Lang.t("The patch file is cut short."))
			n = (patch[pos] << 8) | patch[pos + 1]
			rle = patch[pos + 2]
			pos += 3
		else:
			if pos + n > patch.size():
				return Util.fail("truncated", Lang.t("The patch file is cut short."))
			pos += n
		if off + n > Util.MAX_SIZE:
			return Util.fail("size", Lang.t("The patch asks for a ROM larger than a GBA cartridge."))
		reach = maxi(reach, off + n)
		recs.append([off, n, data_at, rle])
	if not closed:
		return Util.fail("truncated", Lang.t("The patch file is cut short (no end mark)."))
	if cut > Util.MAX_SIZE:
		return Util.fail("size", Lang.t("The patch asks for a ROM larger than a GBA cartridge."))
	# pass 2: write them (a stream buffer copies a block at a time; a per-byte loop over a hack's graphics would take seconds)
	var out := src.duplicate()
	out.resize(reach)
	var sp := StreamPeerBuffer.new()
	sp.data_array = out
	for rec in recs:
		sp.seek(rec[0])
		if rec[3] < 0:
			sp.put_data(patch.slice(rec[2], rec[2] + rec[1]))
		else:
			var run := PackedByteArray()
			run.resize(rec[1])
			run.fill(rec[3])
			sp.put_data(run)
	out = sp.data_array
	if cut >= 0 and cut != out.size():
		out.resize(cut)
	return {"data": out}
