# SPDX-License-Identifier: GPL-3.0-or-later

## UPS patches ("UPS1", Neviksti's format), applied in memory. Layout, written from the format's description:
##   "UPS1", input size, output size (variable-length numbers), then hunks until the last 12 bytes, which are three little-endian
##   of the input ROM, of the output ROM and of the patch (everything before those last 4 bytes).
## A hunk is a relative offset (variable-length number) followed by bytes that are XORed into the output from there, ended by a 0 byte
## (which also advances the position, as a no-op XOR). The output starts as the input, padded with zeros or cut to the output size.
## A UPS patch works both ways: if the ROM given is the patch's OUTPUT, the portal says so instead of reporting a plain mismatch.
extends RefCounted

const Util := preload("res://patch_util.gd")
const Lang := preload("res://lang.gd")


static func apply(src: PackedByteArray, patch: PackedByteArray) -> Dictionary:
	if patch.size() < 4 + 2 + 12:
		return Util.fail("truncated", Lang.t("The patch file is cut short."))
	if Util.magic(patch, 4) != "UPS1":
		return Util.fail("format", Lang.t("Not a UPS patch."))
	var end := patch.size() - 12
	var want_in := patch.decode_u32(end)
	var want_out := patch.decode_u32(end + 4)
	var want_patch := patch.decode_u32(end + 8)
	if Util.crc32(patch.slice(0, patch.size() - 4)) != want_patch:
		return Util.fail("patch_checksum", Lang.t("The patch file is damaged or incomplete (its checksum does not match)."))
	var r := Util.varint(patch, 4, end)
	var in_size: int = r[0]
	r = Util.varint(patch, r[1], end)
	var out_size: int = r[0]
	var pos: int = r[1]
	if in_size < 0 or out_size < 0:
		return Util.fail("corrupt", Lang.t("The patch file is damaged (bad header)."))
	if out_size > Util.MAX_SIZE:
		return Util.fail("size", Lang.t("The patch asks for a ROM larger than a GBA cartridge."))
	var crc := Util.crc32(src)
	if src.size() != in_size or crc != want_in:
		if src.size() == out_size and crc == want_out:
			return Util.fail("already_patched", Lang.t("This ROM is already the patched game: use the original, unpatched ROM."))
		return Util.fail("source_checksum", Lang.t("This is not the ROM the patch was made for (checksum mismatch)."))

	var out := src.duplicate()
	out.resize(out_size) # shorter: cut; longer: zero-filled
	var at := 0
	while pos < end:
		r = Util.varint(patch, pos, end)
		if r[0] < 0:
			return Util.fail("truncated", Lang.t("The patch file is cut short."))
		pos = r[1]
		at += r[0]
		while true:
			if pos >= end:
				return Util.fail("truncated", Lang.t("The patch file is cut short."))
			var b := patch[pos]
			pos += 1
			if at < out_size:
				out[at] ^= b
			elif b != 0 and at >= in_size: # a shorter result: its hunks still carry the input's cut-off tail, which is not written
				return Util.fail("corrupt", Lang.t("The patch file is damaged (writes past the end of the result)."))
			at += 1
			if b == 0:
				break
	if Util.crc32(out) != want_out:
		return Util.fail("target_checksum", Lang.t("The patched ROM does not match what the patch promises (checksum mismatch)."))
	return {"data": out}
