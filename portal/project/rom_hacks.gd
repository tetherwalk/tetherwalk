# SPDX-License-Identifier: GPL-3.0-or-later

## The ROM hacks the portal can recognise once the player brings the original ROM and the hack's own patch (
## ). Mirrors the hack records of lua/data/roms.lua (change both together). A record is added only once the
## real patch has been hashed; it is playable only once the hack's data folder exists. Any other patch is refused with
## "not supported yet". A record:
##   id         the data folder name under lua/data/ (the same as in roms.lua)
##   name       shown on the card and in refusals, with the version: "Pokémon Radical Red 4.1"
##   code       the header's game code (0xAC) of the PATCHED image, revision the byte at 0xBC
##   sha1       of the whole patched image (what identifies the hack and names its saves)
##   base       sha1 of the original ROM the patch needs (one of rom_library.gd's SUPPORTED)
##   format     "ips", "ups" or "bps"
##   patch_sha1 optional: sha1 of the distributed patch file, when the author publishes one stable file
##   family     optional: hacks sharing it are versions of one game, so a new version offers to carry an older one's battery save
##              over; default: the record's id
##   playable   false = recognised, but the mod cannot run on it yet (no data folder): refused by name before anything is stored
##   size       optional: the patched image's full length. With it, a copy that was only trimmed is filled back with 0xFF, and one whose
##              cartridge header changed gets it back; either is taken only when the result has exactly `sha1` (hack_library.gd)
##   title      optional, with size: the header's title (0xA0) and maker code (0xB0), to rewrite the header fields without the original
##   lacks      option ids this hack cannot offer (roms.lua's "lacks"): the settings leave them out, as for an original ROM
extends RefCounted

const HACKS := [
	#  a CFRU build on FireRed that hooks the battle engine and fills the mod's stub ROM and
	# SaveBlock1 home; playable (the whole bench green at 0 ms and 80/30)
	{"id": "rr41", "name": "Pokémon Radical Red 4.1", "code": "BPRE", "revision": 0,
		"sha1": "964f951a0fdaf209e4ea1344883ef0d557bb3a80", "base": "41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc", "format": "ups",
		"patch_sha1": "58c3b534d0dd8ad664315b8edfa42f0ee9bca7ab", "playable": true, "size": 33554432, "title": "POKEMON FIRE", "maker": "01", "lacks": ["both_bikes", "wild_level", "wild_scaled", "trade_evo", "hm_forget", "tm_reusable", "own_autorun", "own_skin", "own_clothes", "own_hair", "safari_balls", "safari_steps", "candy_cap", "clause_ohko", "exp_share", "evs", "egg_hatch", "friendly_fire", "rnd_moves", "rnd_tms", "rnd_start_moves", "rnd_ban_moves", "rnd_metronome", "rnd_trades", "rnd_tm_moves", "rnd_statics", "rnd_shops", "rnd_evolved", "starter_1", "starter_2", "starter_3"]},
]
