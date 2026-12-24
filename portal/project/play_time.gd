# SPDX-License-Identifier: GPL-3.0-or-later

## The game's own play time, read from a Gen 3 battery save without starting the game: hours u16 at +0x0E and minutes u8 at +0x10 of
## SaveBlock2 (lua/lib/save.lua reads the same two in memory). The save format itself is read in save_peek.gd.
extends RefCounted

const Lang := preload("res://lang.gd")
const SavePeek := preload("res://save_peek.gd")


## Minutes played, -1 when the save does not say (no file, no readable copy, a value no game writes). The newer good copy wins.
static func minutes(data: PackedByteArray) -> int:
	return SavePeek.minutes(data)


static func of_file(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	return -1 if f == null else minutes(f.get_buffer(SavePeek.FILE_BYTES))


## "12 h 40 min", "40 min"
static func text(total: int) -> String:
	if total < 60:
		return Lang.t("%d min") % total
	return Lang.t("%d h %d min") % [total / 60, total % 60]
