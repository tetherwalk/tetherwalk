# SPDX-License-Identifier: GPL-3.0-or-later

## What a game slot's "hack configuration" means for the hack that has systems of its own (Radical Red 4.1).
## A mirror of lua/data/hackcfg.lua: the portal cannot read Lua data, so a private test compares
## the ids, the mode lists, the randomizer switches and the owned keys with the Lua file. The Lua keeps the full reasons (references,
## addresses); here each owned key has a short reason code and the portal words it in the player's language (reason_text).
## 
##   modes        [[id, hack's own name]] in menu order: the values of the rule `hack_mode` (plus "ask")
##   rnd          the hack's own randomizer switches, bit i = names[i] of the rule `hack_rnd` (a bit mask; -1 = the hack's question decides)
##   exclusive    pairs of switch numbers (1-based) the hack's question never turns on together
##   owns         the rule keys "hack configuration" hands to the hack -> a reason code; a trailing "*" stands for every key with that prefix
## The mode and switch names are the hack's own words (its in-game menu is in English), so they are not translated.
extends RefCounted

const Lang := preload("res://lang.gd")

const CONFIG_PORTAL := "portal"
const CONFIG_HACK := "hack"
const MODE_ASK := "ask"

const RECORDS := {
	"rr41": {
		"name": "Radical Red",
		"modes": [["normal", "Normal"], ["normal_mg", "Normal + Min Grinding"], ["easy", "Easy"], ["easy_mg", "Easy + Min Grinding"],
			["restricted", "Restricted"], ["restricted_mg", "Restricted + Min Grinding"], ["hardcore", "Hardcore"]],
		"rnd": ["Species", "Scaled species", "Learnsets", "Abilities"],
		"exclusive": [[1, 2]],
		"owns": {"ai_level": "ai", "ai_cat_*": "ai", "ai_pair": "ai", "trainer_ai": "ai", "trainer_level": "levels", "level_scale": "levels",
			"exp_mult": "exp", "level_cap": "cap", "level_cap_margin": "cap", "level_cap_effect": "cap", "catch_mult": "catch",
			"rnd_*": "rnd", "hack_mode": "mode", "hack_rnd": "mode"},
	},
}

# The three rule keys added to the catalog (settings.gd); the Lua side is rules.lua
const KEYS: Array = ["hack_config", "hack_mode", "hack_rnd"]


static func ids() -> Array:
	return RECORDS.keys()


static func has(id: String) -> bool:
	return RECORDS.has(id)


## The record id of the hack among a game's WHY scopes (settings.gd scopes: the record id, the family ...), "" when it has none
static func id_of_scopes(scopes: Array) -> String:
	for s in scopes:
		if RECORDS.has(str(s)):
			return str(s)
	return ""


static func name_of(id: String) -> String:
	return str(RECORDS.get(id, {}).get("name", ""))


## [[id, name]] of the hack's modes
static func modes(id: String) -> Array:
	return RECORDS.get(id, {}).get("modes", [])


static func mode_name(id: String, mode: String) -> String:
	for m in modes(id):
		if m[0] == mode:
			return m[1]
	return ""


## The hack's own randomizer switch names, in bit order
static func rnd_names(id: String) -> Array:
	return RECORDS.get(id, {}).get("rnd", [])


## true when mask is a set of switches the hack's question can leave: inside 0..2^n-1, with no exclusive pair set together
static func rnd_mask_ok(id: String, mask: int) -> bool:
	var n := rnd_names(id).size()
	if mask < 0 or mask >= (1 << n):
		return false
	for pair in RECORDS.get(id, {}).get("exclusive", []):
		if mask & (1 << (int(pair[0]) - 1)) != 0 and mask & (1 << (int(pair[1]) - 1)) != 0:
			return false
	return true


## The switch (0-based) that cannot stay on while switch `bit` is on, or -1
static func exclusive_of(id: String, bit: int) -> int:
	for pair in RECORDS.get(id, {}).get("exclusive", []):
		if int(pair[0]) - 1 == bit:
			return int(pair[1]) - 1
		if int(pair[1]) - 1 == bit:
			return int(pair[0]) - 1
	return -1


## The reason code of a rule key under hack configuration on hack `id` ("" when the key stays ours)
static func owned_code(id: String, key: String) -> String:
	var owns: Dictionary = RECORDS.get(id, {}).get("owns", {})
	if owns.has(key):
		return str(owns[key])
	for p in owns:
		if str(p).ends_with("*") and key.begins_with(str(p).trim_suffix("*")):
			return str(owns[p])
	return ""


static func owns(id: String, key: String) -> bool:
	return owned_code(id, key) != ""


## Every key of `keys` (the catalog's rule ids) that hack configuration hands to hack `id`, sorted
static func owned(id: String, keys: Array) -> Array:
	var out: Array = []
	for k in keys:
		if owns(id, str(k)):
			out.append(str(k))
	out.sort()
	return out


## The sentence under a greyed row: why the hack decides it
static func reason_text(code: String) -> String:
	match code:
		"ai":
			return Lang.t("The hack's own difficulty decides how its trainers play.")
		"levels":
			return Lang.t("The hack's own difficulty picks its trainers' teams and levels.")
		"exp":
			return Lang.t("The hack's own settings decide the experience.")
		"cap":
			return Lang.t("The hack has a level cap of its own.")
		"catch":
			return Lang.t("The hack's own difficulty decides how hard the run is.")
		"rnd":
			return Lang.t("The hack has a randomizer of its own.")
		"mode":
			return Lang.t("The hack's own new-game question decides.")
	return ""
