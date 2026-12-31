# SPDX-License-Identifier: GPL-3.0-or-later

## Profiles and configuration export/import (docs/settings.md "Profiles", "Exporting and importing configurations").
## A profile is a named group of values for catalog entries, applied at once with a confirmation that lists what changes. A profile
## names only keys: one that is missing from the catalog, not live, a randomizer key after the game started, or a cheat while cheat
## mode is off is skipped, with the reason (plan). The export is the same idea written down: the values that differ from their
## default, in a JSON with a schema number, an integrity hash and the "MJ1:" string (base64url of the deflated JSON) to paste or scan.
## A profile is a TEMPLATE. It seeds the values of a slot nobody has started (template / seed_slot); it never changes a
## slot whose game has started (plan(..., started = true) skips everything, seed_slot answers "has_game"). Its portal-owned values (the own_*
## keys) are not the slot's: template returns them apart and no slot gets them.
## Pure functions over a Settings: the screen (settings_screen.gd) asks the player and sends the changes where they go (the host
## applies a shared key, a guest requests it; a personal one is its own).
extends RefCounted

const Settings := preload("res://settings.gd")
const Lang := preload("res://lang.gd")

const SCHEMA := 1 # goes up only if the structure of an export changes; a larger one is rejected
const CATALOG_VERSION := "2026-10-10" # the settings catalog an export was written from (informational)
const GAME := "emerald"
const PREFIX := "MJ1:"
const MAX_JSON := 65536 # bytes of JSON an import will inflate to (a hand-made string cannot swell into memory)
const MAX_TEXT := 20000 # characters of a pasted string

# id, name, desc, values (key -> value), extends (another profile whose values come first), cheats (shown only with cheat mode on).
# The named challenges: "challenge": true, a "credit" line (the ruleset's creator) and an
# "honor" list (the canonical rules no software enforces: the portal shows them as a checklist and the OBS feed carries them). The
# names are the community's (a reversible choice: undo = rename them "Locke 1, 2, 3..." with the same values).
# The random profiles turn hm_bag on: with the species redrawn, nobody in either party may be able to learn the HM the story needs (Fly and
# Flash are not needed to finish). The IronMON ones keep their own rules.
# Keys that are not in the catalog yet (autosave_min, turn_timer, sleep_clause...) stay in the lists on purpose: they are skipped
# today and apply by themselves the day the option exists.
const LIST: Array[Dictionary] = [
	{"id": "original", "name": "Original", "desc": "Every setting back to its default: the original game, played together, with no challenge rules.", "all_defaults": true},
	{"id": "recommended", "name": "Recommended co-op", "desc": "Forgettable HMs usable without teaching, reusable TMs, running indoors, fast text, Repel renewal, pair EXP at the measured 175%.",
		"values": {"tm_reusable": true, "hm_forget": true, "hm_bag": true, "own_indoors": "run", "own_text_speed": "fast", "own_repel_renew": true,
			"exp_pair": 175, "autosave_min": 10}},
	{"id": "relaxed", "name": "Relaxed", "extends": "recommended", "desc": "Recommended, plus no friendly fire, more shinies, fewer encounters, more EXP and money, no EVs, no money loss and easier trainers.",
		"values": {"friendly_fire": false, "shiny": "gen6", "encounter_rate": 50, "exp_mult": 150, "money_mult": 150, "evs": "none", "money_loss": 0,
			"trainer_level": -3, "own_autorun": true}},
	{"id": "challenge", "name": "Challenge", "desc": "Level cap at the next boss's ace, harder and smarter trainers, no bag items against trainers, set battle style, clauses, no Exp. Share.",
		"values": {"level_cap": "boss", "level_cap_effect": "half", "trainer_level": 3, "ai_level": "hard", "items": "wild_only", "battle_style": "set",
			"clause_ohko": true, "clause_evasion": true, "exp_share": "none", "sleep_clause": true, "turn_timer": 90}},
	{"id": "nuzlocke", "name": "Nuzlocke", "challenge": true, "credit": "Created by Nick Franco (Nuzlocke comics, 2010).",
		"desc": "The classic: only the first Pokémon of each area, fallen Pokémon go to the box of the fallen, duplicates and shiny clauses, mandatory nicknames.",
		"values": {"permadeath": true, "first_encounter": true, "dupes_clause": true, "shiny_clause": true, "nickname": true},
		"honor": ["Never use a fallen Pokémon again, even from the box", "No reloading a save to undo a death or a failed catch"]},
	{"id": "hardcore_nuzlocke", "name": "Hardcore Nuzlocke", "extends": "nuzlocke", "challenge": true, "credit": "Nuzlocke by Nick Franco; Hardcore rules as written up by the Smogon community.",
		"desc": "Nuzlocke plus no bag items against trainers, the set battle style and a hard level cap at the next boss's ace.",
		"values": {"items": "wild_only", "battle_style": "set", "level_cap": "boss", "level_cap_effect": "hard", "level_cap_margin": 0},
		"honor": ["No healing items in wild battles either (held items and Poké Balls are fine)", "Optional: battle every trainer"]},
	{"id": "soul_link", "name": "Soul Link", "challenge": true, "credit": "A community Nuzlocke variant for two players.",
		"desc": "Soul Link with permadeath, one encounter per area, duplicates, shiny and nickname clauses, items-only trades, a hard level cap and retry on defeat.",
		"honor": ["Wait for each other before taking a new encounter", "Box one Pokémon of a pair, box its partner too", "Optional: turn on the unique primary type rule"],
		"values": {"soul_link": true, "permadeath": true, "first_encounter": true, "dupes_clause": true, "shiny_clause": true, "nickname": true,
			"trades": "items", "items": "wild_only", "level_cap": "boss", "level_cap_effect": "hard", "wipe": "retry"}},
	{"id": "soul_link_random", "name": "Soul Link, randomized", "extends": "soul_link", "challenge": true, "credit": "A community Nuzlocke variant for two players.", "desc": "Soul Link plus a total randomizer with the room's seed. The randomizer is fixed once the game has started.",
		"values": {"rnd_wild": "total", "rnd_starters": "total", "rnd_trainers": "total", "rnd_abilities": "total", "rnd_types": "total", "rnd_moves": "total",
			"rnd_tms": "random", "rnd_evos": "random", "rnd_stats": "random", "hm_bag": true, "rnd_seed": 0}},
	# counts_as: not a challenge of its own; the run is held as that one (its achievement and the honor list on the stream)
	{"id": "soul_link_encounters", "name": "Soul Link, random encounters", "extends": "soul_link", "counts_as": "soul_link", "credit": "A community Nuzlocke variant for two players.", "desc": "Soul Link with random wild and trainer Pokémon from the room's seed; starters, abilities, types and moves stay the original. The randomizer is fixed once the game has started.",
		"values": {"rnd_wild": "total", "rnd_trainers": "total", "rnd_starters": "off", "rnd_abilities": "off", "rnd_types": "off", "rnd_moves": "off",
			"rnd_tms": "off", "rnd_evos": "off", "rnd_stats": "off", "rnd_items": "off", "hm_bag": true, "rnd_seed": 0}},
	{"id": "randomlocke", "name": "Randomlocke", "extends": "nuzlocke", "challenge": true, "credit": "Nuzlocke by Nick Franco, on a randomized game.",
		"desc": "Nuzlocke on a total randomizer with the room's seed. The randomizer is fixed once the game has started.",
		"values": {"rnd_wild": "total", "rnd_starters": "total", "rnd_trainers": "total", "rnd_abilities": "total", "rnd_types": "total", "rnd_moves": "total",
			"rnd_tms": "random", "rnd_evos": "random", "rnd_stats": "random", "hm_bag": true, "rnd_seed": 0}},
	{"id": "monolocke", "name": "Monolocke", "extends": "nuzlocke", "challenge": true, "credit": "A community Nuzlocke variant.",
		"desc": "Nuzlocke where each player catches only one type: pick Player 1's and Player 2's type after applying it.",
		"values": {}, "honor": ["Pick a type for each player (Player 1's type, Player 2's type)", "Only Pokémon of that type in battle, the starter included once it can be replaced"]},
	{"id": "super_nuzlocke", "name": "Super Nuzlocke (lives)", "challenge": true, "credit": "Lives rules popularized by Folagor and the Spanish Nuzlocke community (Dualocke, Super series).",
		"desc": "20 lives: every fallen Pokémon costs one, and at 0 the challenge is lost. One capture per area on a total randomizer.",
		"values": {"lives": 20, "first_encounter": true, "rnd_wild": "total", "rnd_starters": "total", "rnd_trainers": "total", "rnd_abilities": "total", "rnd_types": "total", "rnd_moves": "total",
			"rnd_tms": "random", "rnd_evos": "random", "rnd_stats": "random", "hm_bag": true, "rnd_seed": 0},
		"honor": ["The player with more lives left at the end wins", "Agreed duels between the two players score points"]},
	{"id": "cagelocke", "name": "Cagelocke", "extends": "nuzlocke", "challenge": true, "credit": "Cagelocke by aDrive (2015), on the Nuzlocke by Nick Franco.",
		"desc": "Nuzlocke for two players: after each gym badge, one Pokémon of each fights a cage match. The loser's is gone for good; the winner picks a reward.",
		"values": {"cage_match": true},
		"honor": ["The winner picks one: TMs, a held item, or one free revival (never of a Pokémon lost in a cage match)", "No TMs and no held items unless that Pokémon won them in a cage match",
			"Never swap a Pokémon out of the party to take one from the box", "Play at the same pace; after you both beat the League, a 6 on 6 battle decides"]},
	{"id": "ironmon_standard", "name": "IronMON Standard", "challenge": true, "credit": "IronMON was created by iateyourpie; rules kept by the IronMON community (ironmon.gg).",
		"desc": "Total randomizer, one Pokémon per area (catch it or knock it out), permadeath. The rest of the rules are an honor checklist.",
		"values": {"permadeath": true, "first_encounter": true, "rnd_wild": "total", "rnd_starters": "total", "rnd_trainers": "total", "rnd_abilities": "total", "rnd_types": "total", "rnd_moves": "total",
			"rnd_tms": "random", "rnd_evos": "random", "rnd_stats": "random", "rnd_seed": 0, "rnd_items": "balls"},
		"honor": ["Trainer and wild levels +50% (not available yet)", "No shops except Poké Balls and Repels", "No legendary or mythical Pokémon",
			"No Lucky Egg or Sacred Ash", "No stealing items from wild Pokémon", "No rematches", "Game over: start again with a new seed",
			"Pick the starter before seeing it"]},
	{"id": "ironmon_ultimate", "name": "IronMON Ultimate", "extends": "ironmon_standard", "challenge": true, "credit": "IronMON was created by iateyourpie; rules kept by the IronMON community (ironmon.gg).",
		"desc": "IronMON Standard plus the set battle style. The rest of Ultimate's rules are an honor checklist.",
		"values": {"battle_style": "set"},
		"honor": ["No HM moves in battle", "A gym once entered must be cleared; each dungeon once", "Six Pokémon in total for the run",
			"No Leftovers, Soul Dew or Everstone", "Evolutions cannot be stopped"]},
	{"id": "ironmon_kaizo", "name": "IronMON Kaizo", "extends": "ironmon_ultimate", "challenge": true, "credit": "IronMON was created by iateyourpie; rules kept by the IronMON community (ironmon.gg).",
		"desc": "IronMON Ultimate. Kaizo's own rules are an honor checklist.",
		"values": {},
		"honor": ["One Pokémon in battle at a time", "Only gym leader TMs, no tutors", "No Pokémon of base stat total 600 or more",
			"Catch only up to 4 levels above the team's highest", "No healing moves, Spore or Assist", "No knocking out wild Pokémon",
			"No healing items outside battle", "Held items: consumables, evolution items and Smoke Ball only"]},
	{"id": "ironmon_survival", "name": "IronMON Survival", "extends": "ironmon_kaizo", "challenge": true, "credit": "IronMON was created by iateyourpie; rules kept by the IronMON community (ironmon.gg).",
		"desc": "IronMON Kaizo plus 10 Pokémon Center heals for the whole run.",
		"values": {"centers": "limit", "centers_max": 10},
		"honor": ["11th heal at 8 badges", "20 Potions before the first gym", "One PP Up per move", "At most 5 stalling turns", "No X items in the Elite Four"]},
	{"id": "rnd_classic", "name": "Classic randomizer", "desc": "A fair randomizer: wild and trainer Pokémon of similar strength, a Grass, a Fire and a Water starter, abilities per evolution line, moves of the Pokémon's types, damaging moves at the start and no one-hit KO moves. The randomizer is fixed once the game has started.",
		"values": {"rnd_wild": "similar", "rnd_starters": "types", "rnd_trainers": "similar", "rnd_abilities": "family", "rnd_moves": "type",
			"rnd_start_moves": "damaging", "rnd_ban_moves": "on", "hm_bag": true, "rnd_seed": 0}},
	{"id": "rnd_chaos", "name": "Chaos", "desc": "Everything random with the room's seed: wild, starters, trainers, abilities, types, moves, TMs, evolutions, base stats, ground items, every species at least once in the wild and the trades. The randomizer is fixed once the game has started.",
		"values": {"rnd_wild": "total", "rnd_starters": "total", "rnd_trainers": "total", "rnd_abilities": "total", "rnd_types": "total", "rnd_moves": "total",
			"rnd_tms": "random", "rnd_evos": "random", "rnd_stats": "random", "rnd_items": "hidden", "rnd_wild_style": "all", "rnd_trades": "both", "hm_bag": true, "rnd_seed": 0}},
	{"id": "rnd_nuzlocke", "name": "Random Nuzlocke", "extends": "nuzlocke", "credit": "Nuzlocke by Nick Franco, on a randomized game that stays beatable.",
		"desc": "Nuzlocke on a randomizer that keeps the game beatable: wild Pokémon scaled to each area, trainers of similar strength, themed gym leaders, no one-hit KO moves. The randomizer is fixed once the game has started.",
		"values": {"rnd_wild": "scaled", "rnd_wild_style": "zone_type", "rnd_starters": "types", "rnd_trainers": "similar", "rnd_leaders": "type",
			"rnd_abilities": "family", "rnd_moves": "type", "rnd_start_moves": "damaging", "rnd_ban_moves": "on", "rnd_trades": "given", "hm_bag": true, "rnd_seed": 0}},
	{"id": "rnd_scaled", "name": "Scaled randomizer", "desc": "Wild Pokémon scaled to the level of each area, trainers of similar strength with themed gym leaders, held items and a Grass, a Fire and a Water starter. The randomizer is fixed once the game has started.",
		"values": {"rnd_wild": "scaled", "rnd_trainers": "similar", "rnd_leaders": "type", "rnd_held": "on", "rnd_starters": "types", "hm_bag": true, "rnd_seed": 0}},
	{"id": "easy", "name": "Easy", "desc": "Global difficulty: trainers 3 levels lower, the Easy opponent level and a quarter of the money lost on defeat.", "values": {"trainer_level": -3, "ai_level": "easy", "money_loss": 25}},
	{"id": "hard", "name": "Hard", "desc": "Global difficulty: trainers 3 levels higher, the Hard opponent level and the set battle style.", "values": {"trainer_level": 3, "ai_level": "hard", "battle_style": "set"}},
	{"id": "cheat_apprentice", "name": "Apprentice short on time", "cheats": true, "desc": "Unlimited Rare Candies and money.", "values": {"rare_candies": true, "money": true}},
	{"id": "cheat_sandbox", "name": "Sandbox", "cheats": true, "desc": "Every cheat that is available.", "values": {"rare_candies": true, "money": true, "flee": true}},
]


## The profiles the player is offered: the cheat ones only when cheat mode is already on (a profile never turns it on), and none whose
## own values are all options this game lacks (Randomlocke and the randomized Soul Link on a hack with its own randomizer)
static func available(cheats_on: bool, lacks: Array = [], rnd_closed := false) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p in LIST:
		var own: Dictionary = p.get("values", {})
		var what: Array = own.keys()
		if what.any(func(k): return is_creation(k)): # hm_bag only goes along with the randomizer: alone it is no reason to offer the profile
			what.erase("hm_bag")
		if not what.is_empty() and what.all(func(k): return lacks.has(k)):
			continue
		if rnd_closed and not what.is_empty() and what.all(func(k): return is_creation(k)):
			continue # A game with its own randomizer, the mod's off: a randomizer-only profile would change nothing
		if cheats_on or not p.get("cheats", false):
			out.append(p)
	return out


const NAMES_NOTE := "Community challenge names; not affiliated with their creators."


## What the profile card shows: the description, then a named challenge's credit and honor checklist
static func text_of(id: String) -> String:
	var p := find(id)
	var t: String = Lang.t(p.get("desc", ""))
	if p.has("credit"):
		t += "\n" + Lang.t(p.credit)
	var honor := honor_of(id)
	if not honor.is_empty():
		t += "\n" + Lang.t("Honor rules (not enforced, your word):")
		for h: String in honor:
			t += "\n[ ] " + Lang.t(h)
	return t


## The honor checklist of a profile, its extends' first
static func honor_of(id: String) -> Array:
	var p := find(id)
	if p.is_empty():
		return []
	var out: Array = honor_of(p.extends) if p.has("extends") else []
	out.append_array(p.get("honor", []))
	return out


# Ids a saved slot or setting may still carry from an earlier build, and the id each one is today (the scaled randomizer's first id).
const LEGACY_IDS := {"rnd_er_" + "scaled": "rnd_scaled"}


static func canon_id(id: String) -> String:
	return LEGACY_IDS.get(id, id)


## The named challenge the game really holds: `id` while applying it would change nothing, else "". The app remembers a picked profile
## after its values are edited by hand, and a challenge achievement must not count then. shown: as in plan.
static func held_preset(settings: Settings, id: String, shown: Callable) -> String:
	if not find(id).get("challenge", false):
		return ""
	return id if plan(settings, values_of(settings, id), shown, false, settings.cheats_activated).changes.is_empty() else ""


## The named challenge applying `id` puts in force (settings.preset): itself, the one it counts as, or "" for a plain profile
static func preset_of(id: String) -> String:
	var p := find(id)
	return str(p.id) if p.get("challenge", false) else str(p.get("counts_as", ""))


static func find(id: String) -> Dictionary:
	id = canon_id(id)
	for p in LIST:
		if p.id == id:
			return p
	return {}


## A profile's values with its `extends` underneath. "Original" names every live Common and Convenience entry at its default.
static func values_of(settings: Settings, id: String) -> Dictionary:
	var p := find(id)
	var out := {}
	if p.is_empty():
		return out
	if p.get("all_defaults", false):
		for page in [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_MYGAME]:
			for e in settings.live_entries(page):
				if _travels(e):
					out[e.id] = e.default
	if p.has("extends"):
		out.merge(values_of(settings, p.extends))
	out.merge(p.get("values", {}), true)
	return out


## True for the randomizer's keys: "at creation" settings, closed once the game has started
static func is_creation(id: String) -> bool:
	return id.begins_with("rnd_")


## Closed once the game has started: the randomizer's keys and the chosen starters
static func is_fixed(id: String) -> bool:
	return is_creation(id) or id.begins_with("starter_")


## What applying `wanted` (key -> value) would do. shown: Callable(entry) -> the value now in force for this player (the host's for a
## guest's shared key); locked: the randomizer's keys are closed; cheats_on: cheat mode is on. Returns
##   changes [{id, from, to, clamped (the asked number)}]   skipped [{id, why}]   same: how many already hold the value
static func plan(settings: Settings, wanted: Dictionary, shown: Callable, locked: bool, cheats_on: bool, started := false) -> Dictionary:
	var changes: Array = []
	var skipped: Array = []
	var same := 0
	for id: String in wanted:
		var e := settings.entry(id)
		if e.is_empty() or not e.live:
			skipped.append({"id": id, "why": Lang.t("not an option yet")})
			continue
		if settings.is_hidden(id): # hidden on this game and sent as its default: never listed as a change
			var reason := settings.why(id) # The game's own words when it has them
			skipped.append({"id": id, "why": reason if reason != "" else Lang.t("not on this game")})
			continue
		if settings.is_alone() and Settings.ALONE_HIDDEN.has(id): # The pair's rules are not in the player's own game: the screen lists none, so a template writes none
			skipped.append({"id": id, "why": settings.why("partner_rules")})
			continue
		if id != "rnd_ours" and is_creation(id) and settings.ours_offered() and not _ours_on(settings, wanted, shown):
			# A game with its own randomizer keeps using it unless the mod's is on (here or in this very profile)
			skipped.append({"id": id, "why": Lang.t("turn on the mod's randomizer first")})
			continue
		if settings.unavailable.has(id): # shown switched off (alone: soul_link; FireRed-only rows): _change ignores it, so it is no change
			var why_text := settings.why(id)
			skipped.append({"id": id, "why": why_text if why_text != "" else Lang.t(str(settings.unavailable[id]))}) # Was listed, never applied, and the profile never read as applied
			continue
		if e.page == Settings.PAGE_CHEATS and not cheats_on:
			skipped.append({"id": id, "why": Lang.t("cheat mode is off")})
			continue
		if started or (is_fixed(id) and locked): # A started slot takes no profile at all
			skipped.append({"id": id, "why": Lang.t("fixed once the game has started")})
			continue
		var v: Variant = wanted[id]
		var asked: Variant = null
		if Settings.kind_of(e) == "number" and (v is int or v is float) and not (v is float and (is_nan(v) or is_inf(v))):
			if not Settings.valid(e, v):
				asked = v
			v = Settings.clamp_number(e, v)
		elif not Settings.valid(e, v):
			skipped.append({"id": id, "why": Lang.t("not a valid value")})
			continue
		var now: Variant = shown.call(e)
		if _same(e, now, v):
			same += 1
		else:
			changes.append({"id": id, "from": now, "to": v, "clamped": asked})
	return {"changes": changes, "skipped": skipped, "same": same}


## What profile `id` gives a slot that is not started. `base` is the slot's values now ({} for a new slot: the defaults).
##   values    id -> value for the slot-owned entries the profile changes from `base` (hidden, unavailable, cheat-mode and not-an-option keys left out)
##   skipped   [{id, why}] as plan words them        personal   the portal-owned values the profile names (the screen may offer them apart)
##   preset / profile   what the slot records as the template it came from
## `settings` describes the game and the slot's kind (lacks, scopes, unavailable, kind): the same object the editor shows.
static func template(settings: Settings, id: String, base := {}) -> Dictionary:
	var wanted := {}
	var personal := {}
	var named := values_of(settings, id)
	for k: String in named:
		if settings.entry(k).is_empty() or settings.owner_of(k) == Settings.OWNER_SLOT:
			wanted[k] = named[k]
		else:
			personal[k] = named[k]
	var shown := func(e: Dictionary) -> Variant: return base.get(e.id, e.default)
	var p := plan(settings, wanted, shown, false, false)
	var out := {}
	for c in p.changes:
		out[c.id] = c.to
	return {"values": out, "skipped": p.skipped, "personal": personal, "preset": preset_of(id), "profile": id}


## Seed slot `n` of game `sha` with profile `id`. A slot with no record becomes a new slot of `kind` with the template on the defaults; a
## slot with a record and no game (empty) takes the template on top of its values; a slot whose game started is refused: "has_game". Returns
## {"slot": n, "skipped": [...]} or {"error": reason} (the store's reasons, "unknown_profile").
static func seed_slot(slot_store: Variant, settings: Settings, sha: String, n: int, kind: String, id: String, cfg: ConfigFile = null) -> Dictionary:
	if find(id).is_empty():
		return {"error": "unknown_profile"}
	if slot_store.lib.slot_has_game(sha, n):
		return {"error": "has_game"}
	var rec: Dictionary = slot_store.get_slot(sha, n, cfg)
	var t := template(settings, id, rec.get("settings", {}))
	if rec.is_empty():
		var made: Dictionary = slot_store.create(sha, kind, n, t.values, {"preset": t.preset, "profile": t.profile}, cfg)
		if made.has("error"):
			return made
		return {"slot": int(made.slot), "skipped": t.skipped}
	var why: String = slot_store.update(sha, n, {"settings": t.values, "preset": t.preset, "profile": t.profile}, cfg)
	return {"error": why} if why != "" else {"slot": n, "skipped": t.skipped}


# Whether the mod's randomizer is "on" once `wanted` is applied (its own rnd_ours, else the value now in force)
static func _ours_on(settings: Settings, wanted: Dictionary, shown: Callable) -> bool:
	var e := settings.entry("rnd_ours")
	if e.is_empty():
		return false
	return (wanted["rnd_ours"] if wanted.has("rnd_ours") else shown.call(e)) == "on"


static func _same(e: Dictionary, a: Variant, b: Variant) -> bool:
	if Settings.kind_of(e) == "number":
		return is_equal_approx(float(a), float(b))
	return a == b


# False for a switch that is this device's own: no settings code carries it, and no code or profile moves it
static func _travels(e: Dictionary) -> bool:
	return e.get("travels", true) == true


# ---- export and import ---------------------------------------------------------------------------------------------------------

## The configuration as a dictionary: only what differs from the defaults, split in `common` (the Common and Convenience pages) and
## `cheats` (only when cheat mode is on: the ones that are on). shown: as in plan.
static func export_config(settings: Settings, shown: Callable, label: String, cheats_on: bool, prefs := {}) -> Dictionary:
	var common := {}
	var cheats := {}
	for page in [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_MYGAME, Settings.PAGE_CHEATS]:
		for e in settings.live_entries(page):
			var v: Variant = shown.call(e)
			if not _travels(e) or _same(e, v, e.default):
				continue
			if page == Settings.PAGE_CHEATS:
				if cheats_on:
					cheats[e.id] = v
			else:
				common[e.id] = v
	var d := {"schema": SCHEMA, "catalog": CATALOG_VERSION, "game": GAME, "name": label, "common": common, "cheats": cheats}
	var extra := export_prefs(prefs)
	if not extra.is_empty():
		d["prefs"] = extra # Added to schema 1 as an optional key; a string without it, and a build that ignores it, both still work
	d["integrity"] = {"sha256": digest(d)}
	return d


# Whole floats become ints so a number hashes the same before and after a trip through JSON (which reads every number as a float)
static func _canon(v: Variant) -> Variant:
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = _canon(v[k])
		return out
	if v is float and not is_nan(v) and not is_inf(v) and v == floorf(v) and absf(v) < 1.0e15:
		return int(v)
	return v


## sha256 of the canonical text of everything but the integrity block (keys sorted)
static func digest(d: Dictionary) -> String:
	var body := d.duplicate()
	body.erase("integrity")
	return JSON.stringify(_canon(body), "", true).sha256_text()


## "MJ1:" + base64url (no padding) of the deflated JSON
static func encode(d: Dictionary) -> String:
	var raw := JSON.stringify(_canon(d), "", true).to_utf8_buffer()
	var b64 := Marshalls.raw_to_base64(raw.compress(FileAccess.COMPRESSION_DEFLATE))
	return PREFIX + b64.replace("+", "-").replace("/", "_").replace("=", "")


## Every way a pasted text can fail to be a configuration is one sentence for the player; what exactly was
## wrong goes in "raw", for the crash log and the details.
static func bad_config(raw: String) -> Dictionary:
	return {"error": Lang.t("That is not a Tetherwalk configuration, or it was cut when copied. Copy it again."), "raw": raw}


## The text of a string back to the dictionary: {config} or {error} (a sentence for the player). It checks the form and the integrity
## hash, not the keys (plan_import does).
static func decode(text: String) -> Dictionary:
	# a chat may wrap a long string or put spaces in it (also the no-break and zero-width ones); no character of the form is one of
	# these, and the integrity hash still refuses a string that lost or changed anything else
	for blank in [" ", "\n", "\r", "\t", "\u00a0", "\u200b"]:
		text = text.replace(blank, "")
	if text.length() > MAX_TEXT:
		return bad_config("too long")
	if not text.begins_with(PREFIX):
		return bad_config("no %s prefix" % PREFIX)
	var b64 := text.substr(PREFIX.length()).replace("-", "+").replace("_", "/")
	if b64 == "":
		return bad_config("string damaged")
	b64 += "=".repeat((4 - b64.length() % 4) % 4)
	var raw := Marshalls.base64_to_raw(b64)
	if raw.is_empty():
		return bad_config("string damaged")
	var json := raw.decompress_dynamic(MAX_JSON, FileAccess.COMPRESSION_DEFLATE)
	if json.is_empty():
		return bad_config("string damaged")
	var parsed: Variant = JSON.parse_string(json.get_string_from_utf8())
	if not parsed is Dictionary:
		return bad_config("string damaged")
	return check(parsed)


## The form of a parsed configuration (also for one pasted as plain JSON): {config} or {error}
static func check(d: Dictionary) -> Dictionary:
	var schema: Variant = d.get("schema")
	if not (schema is int or schema is float) or schema != floorf(schema) or schema < 1:
		return bad_config("no valid version")
	if schema > SCHEMA:
		return {"error": Lang.t("This configuration needs a newer Tetherwalk"), "newer": true, "raw": "format %d, this one reads %d" % [int(schema), SCHEMA]}
	if not d.get("common", {}) is Dictionary or not d.get("cheats", {}) is Dictionary:
		return bad_config("not a configuration table")
	var integrity: Variant = d.get("integrity")
	if not integrity is Dictionary or str(integrity.get("sha256", "")) != digest(d):
		return bad_config("integrity check does not match")
	return {"config": d}


## What importing a checked configuration would do. Replaces the Common and Convenience settings: a key it does not name goes to its
## default, except the switches that never travel (_travels), which stay as they are. Returns plan's dictionary plus
##   notices [text]   unknown keys and clamped numbers
##   cheats [id]      the cheat keys it holds (never applied by plan_import itself: the screen asks, and only with cheat mode on)
##   cheat_changes    plan of the cheats block (empty without cheat mode)
static func plan_import(settings: Settings, config: Dictionary, shown: Callable, locked: bool, cheats_on: bool) -> Dictionary:
	var common: Dictionary = config.get("common", {})
	var wanted := {}
	for page in [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_MYGAME]:
		for e in settings.live_entries(page):
			if not _travels(e) or (locked and is_fixed(e.id) and not common.has(e.id)):
				continue # closed, and the file says nothing about it: not worth a line
			wanted[e.id] = common.get(e.id, e.default)
	var notices: Array = []
	for id: String in common:
		var e := settings.entry(id)
		if e.is_empty() or not e.live or e.page == Settings.PAGE_CHEATS:
			notices.append(Lang.t("Ignored an unknown setting: %s") % id)
			wanted.erase(id)
	var out := plan(settings, wanted, shown, locked, cheats_on)
	# keys that were not in the file and went to their default are not a surprise worth a notice; a clamped number is
	for c: Dictionary in out.changes:
		if c.clamped != null:
			notices.append(Lang.t("%s: %s is out of range, %s is used") % [settings.title(c.id), str(c.clamped), settings.value_text(c.id, c.to)])
	var cheat_ids: Array = []
	var cheat_wanted := {}
	var block: Dictionary = config.get("cheats", {})
	for id: String in block:
		var e := settings.entry(id)
		if e.is_empty() or not e.live or e.page != Settings.PAGE_CHEATS:
			notices.append(Lang.t("Ignored an unknown cheat: %s") % id)
		else:
			cheat_ids.append(id)
			cheat_wanted[id] = block[id]
	out["notices"] = notices
	out["cheats"] = cheat_ids
	out["cheat_changes"] = plan(settings, cheat_wanted, shown, locked, cheats_on).changes if cheats_on else []
	return out


## One line per change for a confirmation: "Capture: Free -> One"
static func change_lines(settings: Settings, p: Dictionary) -> Array:
	var lines: Array = []
	for c: Dictionary in p.changes:
		lines.append(settings.request_text(c.id, c.from, c.to))
	return lines


## The skipped keys as lines: "sleep_clause: not an option yet"
static func skipped_lines(p: Dictionary) -> Array:
	var lines: Array = []
	for s: Dictionary in p.skipped:
		lines.append("%s: %s" % [s.id, s.why])
	return lines


# ---- the device preferences in the same string  ---------------------------------------------------------------------

# The sections of the preference classes (touch_prefs.gd ...) that travel with an export, in the order a confirmation lists them
const PREF_SECTIONS := ["touch", "overlay", "partner", "extras"]
const PREF_PAGES := {"touch": "Touch controls", "overlay": "Overlays", "partner": "Partner", "extras": "Extras"}


## objs: {"touch": TouchPrefs, "overlay": OverlayPrefs, "partner": PartnerPrefs, "extras": ExtrasPrefs} (the section is the cfg section the class
## stores itself in). -> {section: {key: value}}, only what differs from a fresh instance's defaults (a section with no difference is an empty table)
static func export_prefs(objs: Dictionary) -> Dictionary:
	var out := {}
	for section: String in PREF_SECTIONS:
		var obj: Variant = objs.get(section)
		if obj == null:
			continue
		var cur := ConfigFile.new()
		var def := ConfigFile.new()
		obj.save_to(cur)
		obj.get_script().new().save_to(def)
		var diff := {}
		for key in cur.get_section_keys(section):
			var v: Variant = cur.get_value(section, key)
			if def.has_section_key(section, key) and _canon_value(def.get_value(section, key)) == _canon_value(v):
				continue
			diff[key] = v
		out[section] = diff # an empty one too: importing it puts the section back to its defaults
	return out


static func _canon_value(v: Variant) -> Variant:
	return _canon({"v": v}).v


## The sections an import holds: [section] in the fixed order, only those that are present and are tables
static func prefs_in(config: Dictionary) -> Array:
	var out: Array = []
	var block: Variant = config.get("prefs", {})
	if block is Dictionary:
		for section: String in PREF_SECTIONS:
			if block.get(section) is Dictionary:
				out.append(section)
	return out


## The sections' names as the player sees them (the tabs of the settings screen)
static func prefs_names(sections: Array) -> String:
	var names: PackedStringArray = []
	for s: String in sections:
		names.append(Lang.t(PREF_PAGES[s]))
	return ", ".join(names)


## Replaces each present section: every key it does not name goes to the default; the classes' own load_from clamps and drops the unknown.
static func apply_prefs(objs: Dictionary, config: Dictionary) -> Array:
	var done: Array = []
	var block: Dictionary = config.get("prefs", {}) if config.get("prefs", {}) is Dictionary else {}
	for section: String in prefs_in(config):
		var obj: Variant = objs.get(section)
		if obj == null:
			continue
		var cfg := ConfigFile.new()
		obj.get_script().new().save_to(cfg)
		for key in block[section]:
			cfg.set_value(section, str(key), block[section][key])
		obj.load_from(cfg)
		done.append(section)
	return done
