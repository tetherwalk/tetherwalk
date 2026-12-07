# SPDX-License-Identifier: GPL-3.0-or-later

## Shared pieces of the patch appliers (patch_ips.gd, patch_ups.gd, patch_bps.gd): the CRC-32 the UPS and BPS formats carry, their
## variable-length integer, and the result shape. Everything works on byte buffers in memory.
extends RefCounted

const MAX_SIZE := 33554432 # 32 MiB: the largest GBA cartridge; a patch that wants more is refused instead of allocating it


## {"data": PackedByteArray} on success, {"error": text, "code": id} on refusal. The codes: format, truncated, corrupt, patch_checksum,
## source_checksum, source_size, target_checksum, size, already_patched.
static func fail(code: String, text: String) -> Dictionary:
	return {"error": text, "code": code}


## CRC-32 (IEEE 802.3, the one UPS, BPS, zip and PNG use) of a buffer. GDScript has no CRC, and a byte loop over a 16 MiB ROM is
## seconds: a gzip stream ends with the CRC-32 of its input, which Godot's zlib computes natively, so the checksum is read from there.
static func crc32(data: PackedByteArray) -> int:
	if data.is_empty():
		return 0
	var z := data.compress(FileAccess.COMPRESSION_GZIP)
	if z.size() < 18:
		return -1
	return z.decode_u32(z.size() - 8)


## The format's variable-length number at `pos`: [value, next position], or [-1, pos] when the buffer ends inside it. 7 bits per byte,
## low group first, the last byte has bit 7 set; each continuation adds the weight of the next group (so no value has two spellings).
static func varint(p: PackedByteArray, pos: int, limit: int) -> Array:
	var value := 0
	var shift := 1
	while true:
		if pos >= limit:
			return [-1, pos]
		var x := p[pos]
		pos += 1
		value += (x & 0x7F) * shift
		if x & 0x80:
			return [value, pos]
		shift <<= 7
		value += shift
		if shift > (1 << 42): # no real patch needs a number this long
			return [-1, pos]
	return [-1, pos]


## The four bytes at `pos` as text (the magic number of a format).
static func magic(p: PackedByteArray, n: int) -> String:
	return p.slice(0, n).get_string_from_ascii()
