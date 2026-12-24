# SPDX-License-Identifier: GPL-3.0-or-later

## The catalogue of the achievements the portal knows, per game family, and their words.
## The ids per family are the ones lua/lib/achieve.lua M.catalogue gives (a private test compares them); the words are the
## design's "Strings" table in the five languages (lang/*.json): "Title: description", which title and desc split at the first colon.
## A hidden (story or fun) achievement shows "???" until it is unlocked. Pure: no node, no file.
extends RefCounted

const Lang := preload("res://lang.gd")
const Profiles := preload("res://profiles.gd")

const FAMILIES: Array[String] = ["em", "fr", "rr41"]
# The groups in the order the screen lists them: [id prefix, heading (group_label words it)]
const GROUPS := [["story_", "Story"], ["dex_", "Collection"], ["col_", "Collection"], ["bat_", "Battle"], ["fun_", "Fun"], ["coop_", "Co-op"],
	["chal_", "Challenges"], ["dif_", "Difficulty"]]

# The ids of each family, in the catalogue's order
const IDS := {
	"em": [
		"story_starter", "story_badge_1", "story_badge_2", "story_badge_3", "story_badge_4", "story_badge_5", "story_badge_6",
		"story_badge_7", "story_badge_8", "story_champion", "story_running_shoes", "story_rival_first", "dex_owned_25",
		"dex_owned_50", "dex_owned_100", "dex_owned_200", "col_full_party", "col_level_100", "col_shiny", "col_legendary",
		"bat_first_win", "bat_trainers_50", "bat_battles_500", "bat_catch_100", "bat_evolve_10", "bat_steps_20k", "fun_play_10h",
		"fun_master_ball_kept", "fun_one_mon_champion", "fun_no_center_clear", "coop_first_pair_win", "coop_pair_win_100",
		"coop_caught_25", "coop_hours_10", "coop_first_trade", "coop_first_gift", "coop_duel_win", "coop_badge_pair",
		"coop_all_leaders_pair", "coop_champion_pair", "chal_nuzlocke", "chal_hardcore_nuzlocke", "chal_soul_link",
		"chal_monolocke", "chal_super_nuzlocke", "chal_ironmon_standard", "chal_ironmon_ultimate", "chal_ironmon_kaizo",
		"chal_ironmon_survival", "dif_extreme_badges_4", "dif_extreme_clear", "dif_extreme_plus_clear", "chal_randomlocke",
		"chal_soul_link_random", "story_national_dex", "story_hm_all", "story_bike", "col_both_bikes", "col_feebas",
		"col_johto_starter"
	],
	"fr": [
		"story_starter", "story_badge_1", "story_badge_2", "story_badge_3", "story_badge_4", "story_badge_5", "story_badge_6",
		"story_badge_7", "story_badge_8", "story_champion", "story_running_shoes", "story_rival_first", "dex_owned_25",
		"dex_owned_50", "dex_owned_100", "col_full_party", "col_level_100", "col_shiny", "col_legendary", "bat_first_win",
		"bat_trainers_50", "bat_battles_500", "bat_catch_100", "bat_evolve_10", "bat_steps_20k", "fun_play_10h",
		"fun_master_ball_kept", "fun_one_mon_champion", "fun_no_center_clear", "coop_first_pair_win", "coop_pair_win_100",
		"coop_caught_25", "coop_hours_10", "coop_first_trade", "coop_first_gift", "coop_duel_win", "coop_badge_pair",
		"coop_all_leaders_pair", "coop_champion_pair", "chal_nuzlocke", "chal_hardcore_nuzlocke", "chal_soul_link",
		"chal_monolocke", "chal_super_nuzlocke", "chal_ironmon_standard", "chal_ironmon_ultimate", "chal_ironmon_kaizo",
		"chal_ironmon_survival", "dif_extreme_badges_4", "dif_extreme_clear", "dif_extreme_plus_clear", "chal_randomlocke",
		"chal_soul_link_random", "story_national_dex", "story_hm_all", "dex_kanto_complete", "story_bike", "fun_coin_case",
		"story_ss_ticket", "col_rods"
	],
	"rr41": [
		"story_starter", "story_badge_1", "story_badge_2", "story_badge_3", "story_badge_4", "story_badge_5", "story_badge_6",
		"story_badge_7", "story_badge_8", "story_champion", "story_running_shoes", "story_rival_first", "dex_owned_50",
		"dex_owned_100", "dex_owned_250", "dex_owned_500", "col_full_party", "col_level_100", "col_shiny", "col_legendary",
		"bat_first_win", "bat_trainers_50", "bat_battles_500", "bat_catch_100", "bat_evolve_10", "bat_steps_20k", "fun_play_10h",
		"fun_master_ball_kept", "fun_one_mon_champion", "fun_no_center_clear", "coop_first_pair_win", "coop_pair_win_100",
		"coop_caught_25", "coop_hours_10", "coop_first_trade", "coop_first_gift", "coop_duel_win", "coop_badge_pair",
		"coop_all_leaders_pair", "coop_champion_pair", "chal_nuzlocke", "chal_hardcore_nuzlocke", "chal_soul_link",
		"chal_monolocke", "chal_super_nuzlocke", "chal_ironmon_standard", "chal_ironmon_ultimate", "chal_ironmon_kaizo",
		"chal_ironmon_survival", "dif_extreme_badges_4", "dif_extreme_clear", "dif_extreme_plus_clear", "story_ss_ticket",
		"col_rods", "dif_extreme_hack_hardest", "chal_hack_randomlocke", "chal_hack_restricted", "fun_min_grinding_clear"
	],
}
# The ids shown as "???" until they are unlocked
const HIDDEN: Array[String] = [
		"story_starter", "story_badge_1", "story_badge_2", "story_badge_3", "story_badge_4", "story_badge_5", "story_badge_6",
		"story_badge_7", "story_badge_8", "story_champion", "story_running_shoes", "story_rival_first", "fun_play_10h",
		"fun_master_ball_kept", "fun_one_mon_champion", "fun_no_center_clear", "coop_champion_pair", "story_national_dex",
		"story_hm_all", "story_bike", "col_johto_starter", "fun_coin_case", "story_ss_ticket", "fun_min_grinding_clear"
	]


# the Hard badge and its two achievements cannot be earned by a level on a game whose top real opponent level is
# Original (Radical Red 4.1: Original is the default, so the badge would reward a normal game). They stay listed and show a short why ("Why?").
# Radical Red 4.1 now earns them by a run played with Extreme+ in pair battles (lua/lib/achieve.lua plus_badge reads the record's
# Extreme+ key), so no family is listed here. A capped game without Extreme+ would go back in this list. A badge earned before still shows.
const NO_BADGE_FAMILIES: Array[String] = []
const NO_BADGE_IDS: Array[String] = ["dif_extreme_badges_4", "dif_extreme_clear"]


# The families whose games have no Extreme+ (their records lack ai_plus). Radical Red 4.1 has it now, so none is left; the rule stays
# for a game whose record lacks it
const NO_PLUS_FAMILIES: Array[String] = []


## The words saying why an achievement cannot be earned on this game ("" when it can)
static func unavailable_why(fam: String, id: String) -> String:
	if NO_PLUS_FAMILIES.has(fam) and id == "dif_extreme_plus_clear":
		return Lang.t("Extreme+ does not exist on this game.")
	if NO_BADGE_FAMILIES.has(fam) and NO_BADGE_IDS.has(id):
		return Lang.t("Radical Red has no level above Original, so there is nothing harder to reward.")
	return ""


static func ids(fam: String) -> Array:
	return IDS.get(fam, [])


static func is_hidden(id: String) -> bool:
	return HIDDEN.has(id)


## The game a family belongs to, as the screen's tabs name it
static func game_name(fam: String) -> String:
	match fam:
		"em":
			return Lang.t("Emerald")
		"fr":
			return Lang.t("FireRed and LeafGreen")
		"rr41":
			return Lang.t("Radical Red 4.1")
	return fam


## A group heading (the English one group_of gives) in the player's language
static func group_label(heading: String) -> String:
	match heading:
		"Story":
			return Lang.t("Story")
		"Collection":
			return Lang.t("Collection")
		"Battle":
			return Lang.t("Battle")
		"Fun":
			return Lang.t("Fun")
		"Co-op":
			return Lang.t("Co-op")
		"Challenges":
			return Lang.t("Challenges")
		"Difficulty":
			return Lang.t("Difficulty")
	return heading


## The heading of the group an id belongs to ("" for an id this build does not know)
static func group_of(id: String) -> String:
	for g: Array in GROUPS:
		if id.begins_with(g[0]):
			return g[1]
	return ""


## The achievements that count something: id -> [the counter on the status line (lua/lib/achieve.lua Ach:progress), the goal]. The
## Pokédex ones are dex_owned_N (counter "dx", goal N). a private test holds this equal to the client's catalogue
const COUNTS := {"bat_trainers_50": ["tr", 50], "bat_battles_500": ["bt", 500], "bat_catch_100": ["ct", 100],
	"bat_evolve_10": ["ev", 10], "bat_steps_20k": ["st", 20000], "coop_pair_win_100": ["pw", 100], "coop_caught_25": ["pc", 25],
	"coop_hours_10": ["pm", 600], "coop_all_leaders_pair": ["lb", 8], "dif_extreme_badges_4": ["bg", 4]}


## [counter, goal] of an achievement that counts something, [] for any other (a hidden one never counts)
static func count_of(id: String) -> Array:
	if id.begins_with("dex_owned_") and id.get_slice("_", 2).is_valid_int():
		return ["dx", int(id.get_slice("_", 2))]
	return COUNTS.get(id, [])


## "Title: description" in the player's language, the design's wording
static func full(id: String) -> String:
	if id.begins_with("story_badge_") and id.get_slice("_", 2).is_valid_int():
		var n := int(id.get_slice("_", 2))
		return Lang.t("Badge %d of 8: Win badge number %d.") % [n, n]
	if id.begins_with("dex_owned_") and id.get_slice("_", 2).is_valid_int():
		var n := int(id.get_slice("_", 2))
		return Lang.t("Collector %d: Register %d caught Pokémon in the Pokédex.") % [n, n]
	match id:
		"story_starter":
			return Lang.t("A partner for the road: Receive your first Pokémon.")
		"story_champion":
			return Lang.t("Champion: Enter the Hall of Fame.")
		"story_running_shoes":
			return Lang.t("In a hurry: Get the Running Shoes.")
		"story_rival_first":
			return Lang.t("First clash: Defeat your rival for the first time.")
		"col_full_party":
			return Lang.t("Full team: Have six Pokémon in your party.")
		"col_level_100":
			return Lang.t("Peak: Raise a Pokémon to level 100.")
		"col_shiny":
			return Lang.t("Sparkle: Have a shiny Pokémon in your party.")
		"col_legendary":
			return Lang.t("Legend: Catch a legendary Pokémon.")
		"bat_first_win":
			return Lang.t("First victory: Win your first trainer battle.")
		"bat_trainers_50":
			return Lang.t("Veteran: Defeat 50 trainers.")
		"bat_battles_500":
			return Lang.t("Seasoned: Fight 500 battles.")
		"bat_catch_100":
			return Lang.t("Catcher: Catch 100 Pokémon.")
		"bat_evolve_10":
			return Lang.t("Growth: Evolve 10 Pokémon.")
		"bat_steps_20k":
			return Lang.t("Long walk: Take 20,000 steps.")
		"fun_play_10h":
			return Lang.t("Dedicated: Play this save for 10 hours.")
		"fun_master_ball_kept":
			return Lang.t("Saving it for later: Become Champion with a Master Ball still in the bag.")
		"fun_one_mon_champion":
			return Lang.t("One is enough: Become Champion with a single Pokémon in the party.")
		"fun_no_center_clear":
			return Lang.t("Self-reliant: Become Champion without healing at a Pokémon Center.")
		"coop_first_pair_win":
			return Lang.t("Teamwork: Win your first pair battle.")
		"coop_pair_win_100":
			return Lang.t("Inseparable: Win 100 pair battles.")
		"coop_caught_25":
			return Lang.t("Shared nets: Catch 25 Pokémon while playing together.")
		"coop_hours_10":
			return Lang.t("Side by side: Play 10 hours together.")
		"coop_first_trade":
			return Lang.t("Fair exchange: Trade a Pokémon with your partner.")
		"coop_first_gift":
			return Lang.t("A small present: Give your partner a Pokémon or an item.")
		"coop_duel_win":
			return Lang.t("Friendly rivals: Win a duel against your partner.")
		"coop_badge_pair":
			return Lang.t("Gym duo: Beat a gym leader in a pair battle.")
		"coop_all_leaders_pair":
			return Lang.t("Gym tour for two: Beat all eight gym leaders in pair battles.")
		"coop_champion_pair":
			return Lang.t("Champions together: Enter the Hall of Fame while playing together.")
		"dif_extreme_badges_4":
			return Lang.t("Holding on: Win 4 badges on Hard.")
		"dif_extreme_clear":
			return Lang.t("Hard: Become Champion on Hard, never lowered, with no easier options and no manual loads.")
		"dif_extreme_plus_clear":
			return Lang.t("Extreme+: Become Champion on Extreme with Extreme+ on while playing together, under the same conditions as Hard.")
		"story_national_dex":
			return Lang.t("Wider world: Get the National Pokédex.")
		"story_hm_all":
			return Lang.t("Every HM: Hold every HM of this game.")
		"story_bike":
			return Lang.t("Two wheels: Get your first bike.")
		"col_both_bikes":
			return Lang.t("Both bikes: Own the Mach Bike and the Acro Bike at once.")
		"col_feebas":
			return Lang.t("Patient angler: Catch a Feebas.")
		"col_johto_starter":
			return Lang.t("Visitor from Johto: Get Chikorita, Cyndaquil or Totodile.")
		"dex_kanto_complete":
			return Lang.t("Kanto complete: Catch the 150 Pokémon of Kanto (Mew not needed).")
		"fun_coin_case":
			return Lang.t("High roller: Get the Coin Case.")
		"story_ss_ticket":
			return Lang.t("All aboard: Get the S.S. Ticket.")
		"col_rods":
			return Lang.t("Angler: Own the Old Rod, the Good Rod and the Super Rod.")
		"dif_extreme_hack_hardest":
			return Lang.t("Hard, hardest mode: Become Champion on Hard (Original on Radical Red) with this hack's hardest mode on.")
		"chal_hack_randomlocke":
			return Lang.t("Hack randomlocke: Become Champion with the Nuzlocke profile and the hack's own randomizer on from the start.")
		"chal_hack_restricted":
			return Lang.t("Restricted: Become Champion with Radical Red's Restricted mode on from the start.")
		"fun_min_grinding_clear":
			return Lang.t("No grinding: Become Champion with Radical Red's Min Grinding mode on.")
	if id.begins_with("chal_"):
		var preset := Profiles.find(id.trim_prefix("chal_"))
		if not preset.is_empty():
			var name := Lang.t(str(preset.name))
			return Lang.t("%s: Become Champion with the %s profile, unchanged since the first Pokémon.") % [name, name]
	return id


static func title(id: String) -> String:
	var t := full(id)
	var at := t.find(":")
	return t.left(at).strip_edges() if at > 0 else t


static func desc(id: String) -> String:
	var t := full(id)
	var at := t.find(":")
	return t.substr(at + 1).strip_edges() if at > 0 else ""
