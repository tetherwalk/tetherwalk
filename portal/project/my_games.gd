# SPDX-License-Identifier: GPL-3.0-or-later

## The lobby's "My games" list. One entry per save slot that holds a game, across every game of the
## library (ROMs and stored hacks), newest played first. Pure data: main.gd draws the cards; this file only reads the slot store, the
## checkpoint index (for the partner's pair id) and the recent partners (friends.gd), so a check can cover it with no scene.
## 
## An entry: {sha1, game (the game's name), slot, kind ("together"|"alone"), name (the slot's own name or ""), title (what the card shows:
## the name, or "<game> · Save file N" for a slot made before names existed), partner (a name, "" when none is known), partner_index (the
## row of friends.list, -1 when none), last (unix time of the last play or save, 0 = unknown)}.
extends RefCounted

const CpIndex := preload("res://cp_index.gd")
const SlotStore := preload("res://slot_store.gd")
const RomLibrary := preload("res://rom_library.gd")
const Lang := preload("res://lang.gd")


## `games`: [{"sha1", "name"}] in library order; `friends`: friends.gd's list. Slots with no game are not listed (a configured slot nobody
## started is a rule set, not a game: it lives in the game's Save files list).
static func collect(store: SlotStore, games: Array, cfg: ConfigFile, friends: Array) -> Array:
	var out: Array = []
	for g: Dictionary in games:
		var sha1 := str(g.sha1)
		if not SlotStore.sha_ok(sha1):
			continue
		for r: Dictionary in store.list(sha1, cfg):
			if not r.has_game and not played_guest(r):
				continue
			var n := int(r.slot)
			var kind := str(r.kind) if str(r.kind) != "" else SlotStore.legacy_kind(n)
			var partner := ""
			var index := -1
			if kind == SlotStore.KIND_TOGETHER:
				partner = str(r.get("partner", ""))
				var pairs := all_pairs(store.lib, sha1, n, r)
				for i in friends.size():
					var f: Dictionary = friends[i]
					if str(f.get("pair", "")) != "" and pairs.has(str(f.pair)):
						partner = str(f.get("name", partner))
						index = i
						break
			out.append({"sha1": sha1, "game": str(g.name), "slot": n, "kind": kind, "name": str(r.get("name", "")),
				"title": SlotStore.display_name(str(r.get("name", "")), str(g.name), n), "partner": partner, "partner_index": index,
				"last": maxi(int(r.get("played", 0)), int(r.get("time", 0)))})
	out.sort_custom(newer_first)
	return out


## The pairs a together save file belongs to: those of its joint checkpoints and, before the first of them, the one its record was given at the join
static func all_pairs(lib: RomLibrary, sha1: String, slot: int, rec: Dictionary) -> Array:
	var out: Array = pairs_of(lib, sha1, slot).keys()
	var own := str(rec.get("pair", ""))
	if own != "" and not out.has(own):
		out.append(own)
	return out


## A guest's save file that was joined and played, even before the host's first joint save gave it a file or a checkpoint: it has a card, so
## Continue finds the game again. A slot nobody ever started (played = 0) is still not listed.
static func played_guest(row: Dictionary) -> bool:
	return int(row.get("played", 0)) > 0 and str(row.get("role", "")) == "guest" and str(row.get("kind", "")) == SlotStore.KIND_TOGETHER


## Newest first; the same moment (or none) keeps a steady order: the game's place in the library, then the slot number
static func newer_first(a: Dictionary, b: Dictionary) -> bool:
	if int(a.last) != int(b.last):
		return int(a.last) > int(b.last)
	if str(a.sha1) != str(b.sha1):
		return str(a.sha1) < str(b.sha1)
	return int(a.slot) < int(b.slot)


## The pair ids the joint checkpoints of one slot hold (checkpoints/<sha1><tag>/index.json "pairs", lua/lib/checkpoint.lua)
static func pairs_of(lib: RomLibrary, sha1: String, slot: int) -> Dictionary:
	var j := CpIndex.read(lib.checkpoints_path(sha1, slot))
	return j.pairs if j.get("pairs") is Dictionary else {}


## "Together with Ana" / "Together" / "Alone"
static func kind_text(e: Dictionary) -> String:
	if str(e.kind) == SlotStore.KIND_ALONE:
		return Lang.t("Alone")
	if str(e.partner) != "":
		return Lang.t("Together with %s") % e.partner
	return Lang.t("Together")
