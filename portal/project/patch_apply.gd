# SPDX-License-Identifier: GPL-3.0-or-later

## Applies a patch file to a ROM image, both byte buffers in memory, whatever the format: picks the applier by the patch's magic number.
## IPS, UPS and BPS are supported (the formats the five launch hacks use); anything else is refused by name.
## Returns {"data", "format"} or {"error", "code"} (patch_util.gd lists the codes). Never touches a file.
extends RefCounted

const Util := preload("res://patch_util.gd")
const Ips := preload("res://patch_ips.gd")
const Ups := preload("res://patch_ups.gd")
const Bps := preload("res://patch_bps.gd")
const Lang := preload("res://lang.gd")


## "ips", "ups", "bps", "xdelta" (recognised, not supported) or "" (unknown).
static func detect(patch: PackedByteArray) -> String:
	if patch.size() >= 5 and Util.magic(patch, 5) == "PATCH":
		return "ips"
	if patch.size() >= 4:
		match Util.magic(patch, 4):
			"UPS1":
				return "ups"
			"BPS1":
				return "bps"
		if patch[0] == 0xD6 and patch[1] == 0xC3 and patch[2] == 0xC4:
			return "xdelta"
	return ""


## The CRC-32 of the original a UPS or BPS patch was made for (both end with it); -1 when the format does not name its original.
static func source_crc(patch: PackedByteArray) -> int:
	return patch.decode_u32(patch.size() - 12) if detect(patch) in ["ups", "bps"] and patch.size() >= 16 else -1


static func apply(rom: PackedByteArray, patch: PackedByteArray) -> Dictionary:
	var fmt := detect(patch)
	var r: Dictionary
	match fmt:
		"ips":
			r = Ips.apply(rom, patch)
		"ups":
			r = Ups.apply(rom, patch)
		"bps":
			r = Bps.apply(rom, patch)
		"xdelta":
			return Util.fail("format", Lang.t("xdelta patches are not supported. Use the hack's IPS, UPS or BPS patch."))
		_:
			return Util.fail("format", Lang.t("That file is not an IPS, UPS or BPS patch."))
	if r.has("data"):
		r["format"] = fmt
	return r
