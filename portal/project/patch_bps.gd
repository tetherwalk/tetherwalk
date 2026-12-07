# SPDX-License-Identifier: GPL-3.0-or-later

## BPS patches ("BPS1", byuu's format), applied in memory. Layout, written from the format's description:
##   "BPS1", source size, target size, metadata size (variable-length numbers), the metadata, then actions until the last 12 bytes,
##   which are three little-endian of the source, of the target and of the patch (everything before those last 4 bytes).
## An action is a variable-length number: low 2 bits the command, the rest (length - 1).
##   0 SourceRead: copy `length` bytes from the source at the current output position
##   1 TargetRead: the next `length` bytes of the patch are the output
##   2 SourceCopy: a signed relative move of the source cursor (sign in bit 0), then copy `length` bytes from it
##   3 TargetCopy: the same for the output written so far (may overlap itself, which repeats a run)
## Every checksum is verified: the patch's own first, then the source before the actions run, then the target at the end.
extends RefCounted

const Util := preload("res://patch_util.gd")
const Lang := preload("res://lang.gd")


static func apply(src: PackedByteArray, patch: PackedByteArray) -> Dictionary:
	if patch.size() < 4 + 3 + 12:
		return Util.fail("truncated", Lang.t("The patch file is cut short."))
	if Util.magic(patch, 4) != "BPS1":
		return Util.fail("format", Lang.t("Not a BPS patch."))
	var end := patch.size() - 12
	var want_src := patch.decode_u32(end)
	var want_dst := patch.decode_u32(end + 4)
	var want_patch := patch.decode_u32(end + 8)
	if Util.crc32(patch.slice(0, patch.size() - 4)) != want_patch:
		return Util.fail("patch_checksum", Lang.t("The patch file is damaged or incomplete (its checksum does not match)."))
	var pos := 4
	var r := Util.varint(patch, pos, end)
	var src_size: int = r[0]
	pos = r[1]
	r = Util.varint(patch, pos, end)
	var dst_size: int = r[0]
	pos = r[1]
	r = Util.varint(patch, pos, end)
	var meta_size: int = r[0]
	pos = r[1]
	if src_size < 0 or dst_size < 0 or meta_size < 0 or pos + meta_size > end:
		return Util.fail("corrupt", Lang.t("The patch file is damaged (bad header)."))
	pos += meta_size
	if dst_size > Util.MAX_SIZE:
		return Util.fail("size", Lang.t("The patch asks for a ROM larger than a GBA cartridge."))
	if src.size() != src_size:
		return Util.fail("source_size", Lang.t("This patch was made for a ROM of another size."))
	if Util.crc32(src) != want_src:
		return Util.fail("source_checksum", Lang.t("This is not the ROM the patch was made for (checksum mismatch)."))

	var out := PackedByteArray()
	var src_rel := 0
	var dst_rel := 0
	while pos < end:
		r = Util.varint(patch, pos, end)
		if r[0] < 0:
			return Util.fail("truncated", Lang.t("The patch file is cut short."))
		pos = r[1]
		var cmd: int = r[0] & 3
		var length: int = (r[0] >> 2) + 1
		var at := out.size()
		if at + length > dst_size:
			return Util.fail("corrupt", Lang.t("The patch file is damaged (writes past the end of the result)."))
		match cmd:
			0: # SourceRead
				if at + length > src.size():
					return Util.fail("corrupt", Lang.t("The patch file is damaged (reads past the end of the ROM)."))
				out.append_array(src.slice(at, at + length))
			1: # TargetRead
				if pos + length > end:
					return Util.fail("truncated", Lang.t("The patch file is cut short."))
				out.append_array(patch.slice(pos, pos + length))
				pos += length
			2: # SourceCopy
				r = Util.varint(patch, pos, end)
				if r[0] < 0:
					return Util.fail("truncated", Lang.t("The patch file is cut short."))
				pos = r[1]
				var d: int = r[0] >> 1
				src_rel += -d if (r[0] & 1) else d
				if src_rel < 0 or src_rel + length > src.size():
					return Util.fail("corrupt", Lang.t("The patch file is damaged (copies from outside the ROM)."))
				out.append_array(src.slice(src_rel, src_rel + length))
				src_rel += length
			_: # TargetCopy
				r = Util.varint(patch, pos, end)
				if r[0] < 0:
					return Util.fail("truncated", Lang.t("The patch file is cut short."))
				pos = r[1]
				var d2: int = r[0] >> 1
				dst_rel += -d2 if (r[0] & 1) else d2
				if dst_rel < 0 or dst_rel >= at:
					return Util.fail("corrupt", Lang.t("The patch file is damaged (copies from the result before it exists)."))
				if dst_rel + length <= at:
					out.append_array(out.slice(dst_rel, dst_rel + length))
				else: # overlaps its own output: a repeating run, one byte at a time
					for i in length:
						out.append(out[dst_rel + i])
				dst_rel += length
	if out.size() != dst_size:
		return Util.fail("corrupt", Lang.t("The patch file is damaged (the result has the wrong size)."))
	if Util.crc32(out) != want_dst:
		return Util.fail("target_checksum", Lang.t("The patched ROM does not match what the patch promises (checksum mismatch)."))
	return {"data": out}
