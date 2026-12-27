# SPDX-License-Identifier: GPL-3.0-or-later

## The Pokémon names of the player's own ROM, by National Dex number (the app ships none): only the two tables species_offsets.gd
## points at are read, once per file. A ROM that is not there or cannot be read gives the number instead.
extends RefCounted

const Lang := preload("res://lang.gd")
const Offsets := preload("res://species_offsets.gd")
const SavePeek := preload("res://save_peek.gd")

const LAST := 386        # the last National Dex number of the generation
const SPECIES := 411     # the game's own species numbers, 1 to this
const NAME_BYTES := 11

static var _cache := {} # "game|path" -> PackedStringArray


## The id of species_offsets.gd for a ROM record (rom_library.gd): its game code and revision
static func game_of(rec: Dictionary) -> String:
	var rev := int(rec.get("revision", 0))
	return str(rec.get("code", "")).to_lower() + ("" if rev == 0 else str(rev))


## Names by National Dex number ([0] is empty), or an empty array when the file does not give all of them
static func read(path: String, game: String) -> PackedStringArray:
	var key := "%s|%s" % [game, path]
	if _cache.has(key):
		return _cache[key]
	if not Offsets.GAMES.has(game):
		return PackedStringArray()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return PackedStringArray() # not kept: the file may come later
	var at: Array = Offsets.GAMES[game]
	f.seek(at[0])
	var names := f.get_buffer((SPECIES + 1) * NAME_BYTES)
	f.seek(at[1])
	var dex := f.get_buffer(SPECIES * 2)
	if names.size() < (SPECIES + 1) * NAME_BYTES or dex.size() < SPECIES * 2:
		return PackedStringArray()
	var out := PackedStringArray()
	out.resize(LAST + 1)
	for species in range(1, SPECIES + 1):
		var nat := dex.decode_u16((species - 1) * 2)
		if nat >= 1 and nat <= LAST and out[nat] == "":
			out[nat] = SavePeek._name(names.slice(species * NAME_BYTES, (species + 1) * NAME_BYTES))
	if out.slice(1).has(""):
		return PackedStringArray()
	_cache[key] = out
	return out


static func title(path: String, game: String, nat: int) -> String:
	var names := read(path, game)
	return names[nat] if nat >= 1 and nat < names.size() else Lang.t("No. %d") % nat
