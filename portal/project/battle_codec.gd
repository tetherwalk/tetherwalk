# SPDX-License-Identifier: GPL-3.0-or-later

## The battle picture's frame codec. One frame = the 240x160 game view as RGB565 (2 bytes a pixel), deflated, in base64: the `d` of an
## `fr {w,h,z,d}` message of the viewer channel (docs/protocol.md). z = "p5d" names the codec, so a later one can sit beside it.
## Full frames, not deltas: the relay hands a slow reader only the newest frame, so a delta chain would break at the first one it skips.
## Measured on real battle pictures: about 4 KB deflated, 5.4 KB as base64, about 1 ms to encode.
extends RefCounted

const Z := "p5d"
const MAX_SIDE := 512 # a picture larger than this is not a game view
const MAX_D := 40000 # base64 characters; the relay's cap is 48 KB for the whole frame


## The message for one picture ({w,h,z,d}), or {} when it cannot be encoded.
static func encode(img: Image) -> Dictionary:
	if img == null or img.is_empty() or img.get_width() > MAX_SIDE or img.get_height() > MAX_SIDE:
		return {}
	var c := img.duplicate() as Image
	if c.get_format() != Image.FORMAT_RGB565:
		c.convert(Image.FORMAT_RGB565)
	var d := Marshalls.raw_to_base64(c.get_data().compress(FileAccess.COMPRESSION_DEFLATE))
	if d.length() > MAX_D:
		return {}
	return {"w": c.get_width(), "h": c.get_height(), "z": Z, "d": d}


## The picture of a received `fr` message (ready for a texture), or null when the message is not a frame this codec made.
static func decode(msg: Dictionary) -> Image:
	var w = msg.get("w")
	var h = msg.get("h")
	var d = msg.get("d")
	if not (w is float or w is int) or not (h is float or h is int) or not d is String or str(msg.get("z")) != Z:
		return null
	var wi := int(w)
	var hi := int(h)
	if wi < 1 or hi < 1 or wi > MAX_SIDE or hi > MAX_SIDE or (d as String).length() > MAX_D * 2:
		return null
	var raw := Marshalls.base64_to_raw(d).decompress(wi * hi * 2, FileAccess.COMPRESSION_DEFLATE)
	if raw.size() != wi * hi * 2:
		return null
	var img := Image.create_from_data(wi, hi, false, Image.FORMAT_RGB565, raw)
	if img == null:
		return null
	img.convert(Image.FORMAT_RGBA8)
	return img
