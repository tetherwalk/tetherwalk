# SPDX-License-Identifier: GPL-3.0-or-later

extends RefCounted

const Lang := preload("res://lang.gd")
const Portal := preload("res://portal.gd")
const HackCfg := preload("res://hack_cfg.gd")
const BetaScope := preload("res://beta_scope.gd")
const UIScale := preload("res://ui_scale.gd")
const SpeciesNames := preload("res://species_names.gd")

const SECTION := "settings"
# The settings of the player's own game (save slot 2, "Alone") live in a section of their own, so changing them never touches the
# pair's and the reverse. The player's own preferences (controls, touch, overlays, extras) are not in either: they are shared.
const SECTION_ALONE := "settings_solo"
# The cfg section of the portal-owned values, one value for the device whatever game and slot is played.
# [settings] and [settings_solo] stay as older builds wrote them (readable by an older build); a bound slot never writes them (see bind_slot).
const SECTION_PERSONAL := "personal"
const SCREEN_FOR := "own_screen_for" # in [personal], beside `own_screen`: whom it was switched on for
const OWNER_SLOT := "slot"
const OWNER_PORTAL := "portal"
# A slot's kind (slot_store.gd KIND_*; spelled out here because slot_store.gd preloads this file)
const KIND_TOGETHER := "together"
const KIND_ALONE := "alone"
# The words put on a setting the game's hack cannot take (support_of); this file adds no Lang string for it, the screen translates it
const NOT_SUPPORTED := "Not supported by %s"
const PAGE_COMMON := "Common settings"
const PAGE_CONVENIENCE := "Convenience"
const PAGE_CHEATS := "Cheats"
const PAGE_MYGAME := "My game"
const CHEAT_PHRASE := "enable cheat mode"
# Needs two players, so the player's own slot (alone) does not offer it
# (one entry per line with a trailing comma: the string extractor takes a two-element array for a value and its label)
const PAIR_ONLY: Array = [
	"soul_link",
	"cage_match",
]
# The pair's rules that do nothing in the player's own slot (no room, no partner); each reader is gated on a room, a partner or
# a pair battle. They are hidden in slot 2 under one page note (WHY alone/partner_rules).
const ALONE_HIDDEN: Array = ["exp_p1", "exp_p2", "exp_pair", "per_player", "prize_split", "money_loss", "wild_pairs", "together_tiles", "leash_tiles", "leash_shape",
	"story_follow", "free_mode", "seen", "wipe", "mono_p2", "species_clause", "dialogue", "answer_conflict", "trades", "capture", "legendaries", "ai_plus",
	"second_catch", "leader_tm_late"]
# Values that exist on one game only, "<id>=<value>" -> its scope: elsewhere the row does not list them and they go out as the default.
# Fairy is a type of Radical Red alone among the games offered
const VALUE_SCOPES := {"mono_p1=fairy": "rr41", "mono_p2=fairy": "rr41"}
# Keys of WHY that do not name one option: a group or a page (see WHY)
const WHY_GROUPS: Array = ["randomizer", "randomizer_profiles", "partner_rules", "obs"]
# The games whose own randomizer the mod's can replace (one at a time): the "rnd_ours" row and the mod's rnd_* rows are offered
# there; every other game has no such choice 
# (kept as plain ids: a two-literal list on one line would read as a [value, label] pair to the language scan)
const OURS_OFFERED: Array = ["rr41"]
# "frlg_game" is FireRed and LeafGreen as the original games (not their hacks): the opponent levels the study measured on them ()
const WHY_SCOPES: Array = ["emerald", "frlg", "frlg_game", "rr41", "alone", "android", "extreme_plus", "extreme_plus_cat", "extreme_plus_cfru", "extreme_plus_cfru_cat"]
# Why an option is limited on a game. Key "<scope>/<id>" for a whole option, "<scope>/<id>=<value>"
# for one value; the scope is a record id (rr41), a family (emerald, frlg), "alone" (the player's own slot) or "android". Its only
# strings are popup texts, so portal/lang.mjs (CONSTS) translates the whole table. A difficulty value (ai_level ...) is added here as
# data (the ladders): the screen reads it with no code change.
const WHY := {
	"frlg/both_bikes": "This game has only one kind of bike, so there is no second bike to give.",
	"rr41/wild_level": "This game keeps its wild Pokémon in its own way, which the mod cannot change yet. Wild levels stay as the game sets them.",
	"rr41/wild_scaled": "This game keeps its wild Pokémon in its own way, which the mod cannot change yet. Wild levels stay as the game sets them.",
	"rr41/leader_tm_late=true": "In this game, only while you are both connected.",
	"rr41/trade_evo": "This game keeps its evolutions in its own way, which the mod cannot change yet. Evolutions work as the game sets them.",
	"rr41/hm_forget": "This game rewrote how moves are forgotten, so the mod cannot change it. The game's own rule applies.",
	"rr41/tm_reusable": "This game rewrote how TMs are used, so the mod cannot change it. The game's own rule applies.",
	"rr41/own_autorun": "This game rewrote how the player runs, so the mod cannot change it. Use the game's own running.",
	"rr41/own_skin": "This game has characters of its own, so the mod leaves their colors as they are.",
	"rr41/own_clothes": "This game has characters of its own, so the mod leaves their clothes as they are.",
	"rr41/own_hair": "This game has characters of its own, so the mod leaves their hair as it is.",
	"rr41/safari_balls": "This game rewrote the Safari Zone, so the mod cannot change its balls or steps.",
	"rr41/safari_steps": "This game rewrote the Safari Zone, so the mod cannot change its balls or steps.",
	"rr41/candy_cap": "This game rewrote how Rare Candies work, so the mod cannot make them stop at the level cap.",
	"rr41/clause_ohko": "This game has no one-hit KO moves, so the clause has nothing to stop.",
	"rr41/exp_share": "This game has its own Exp. Share, which always works as the game sets it.",
	"rr41/evs": "This game counts EVs in its own code, which the mod cannot change. EVs work as in the original game.",
	"rr41/egg_hatch": "The mod cannot speed up hatching in this game yet. Eggs hatch at the game's own speed.",
	"rr41/friendly_fire": "This game decides who wide moves hit, and the mod cannot change it. Moves that hit everyone still hit your partner.",
	"rr41/own_text_speed=fast": "On this game Fast shows the text at once, with no typing effect.",
	"rr41/randomizer": "Radical Red has its own randomizer, chosen when you start a new game. The mod's randomizer is off: switch on \"The mod's randomizer instead of the game's\" to use it instead. Only one of the two works at a time.",
	"rr41/starter_1": "Radical Red has its own starter screen and randomizer, so the mod does not choose the starters there.",
	"rr41/starter_2": "Radical Red has its own starter screen and randomizer, so the mod does not choose the starters there.",
	"rr41/starter_3": "Radical Red has its own starter screen and randomizer, so the mod does not choose the starters there.",
	"rr41/rnd_moves": "Radical Red has no room to keep the original move lists, so the mod cannot shuffle moves here. Moves stay as the game sets them.",
	"rr41/rnd_tms": "The mod does not know yet how Radical Red stores which Pokémon can learn each TM. TM compatibility stays as the game sets it.",
	"rr41/randomizer_profiles": "Randomizer profiles change the mod's randomizer, not the game's own: they apply only while \"The mod's randomizer instead of the game's\" is on.",
	"alone/soul_link": "Not available when playing alone: it links two players, so it works only in the pair's game.",
	"alone/cage_match": "Not available when playing alone: the two players fight each other, so it works only in the pair's game.",
	"alone/partner_rules": "Rules about your partner are not shown: you play this game alone.",
	"android/obs": "OBS controls are on the computer version only.",
	# the opponent levels each game really has. A level the study did not find is
	# kept, shown and explained, and the game plays LEVEL_GETS instead. The Custom rows (ai_cat_*) read the same texts.
	"emerald/ai_level=extreme": "Extreme is not a level of its own here: its one extra trick measured the same as Hard (it won 54.5 % of the head-to-head tests, no clear gain). The game plays Hard, which earns the Hard badge.",
	"frlg_game/ai_level=easy": "On this game Easy changes only 85 of 742 trainers (the bosses) and is almost the same as Original, so it is not a level of its own. The game plays Original instead.",
	"frlg_game/ai_level=extreme": "Extreme is not a level of its own here: its one extra trick measured the same as Hard (it won 50.1 % of the head-to-head tests, no clear gain). The game plays Hard, which earns the Hard badge.",
	"rr41/ai_level=hard": "This game already gives every trainer the strongest AI it has, so Hard would play exactly like Original. The game plays Original instead.",
	"rr41/ai_level=extreme": "No AI level above Original does anything on this game: every trainer already plays the top one. The game plays Original instead.",
	# A game that has Extreme+ (every vanilla dump: its record does not lack ai_plus) plays Extreme
	# for real. These scopes come before the game's own (plus_scope); with Custom the categories never reach Extreme+, so they say so.
	"extreme_plus/ai_level=extreme": "Extreme+ plays in pair battles: the two trainers plan their moves together (about 20 points stronger). Single battles play Extreme. Extreme+ off: Extreme in every battle.",
	# Radical Red 4.1 has Extreme+ too: its pair battles play it, every other battle plays the game's own AI
	"extreme_plus_cfru/ai_level=extreme": "Extreme+ plays in pair battles: the two trainers plan their moves together (about 25 points stronger). Single battles play the game's own AI, already the strongest it has. Extreme+ off: the game's own AI in every battle.",
	"extreme_plus_cfru_cat/ai_level=extreme": "With Custom, a category on Extreme plays the game's own AI: Extreme+ needs the Extreme level itself, not Custom. The game plays Original instead.",
	"extreme_plus_cat/ai_level=extreme": "With Custom, a category on Extreme plays as Hard: Extreme+ needs the Extreme level itself, not Custom. The game plays Hard, which earns the Hard badge.",
}
# the level the game plays in place of a limited one, same keys as WHY (a limited level that is not here is played as chosen)
const LEVEL_GETS := {
	"emerald/ai_level=extreme": "hard",
	"frlg_game/ai_level=easy": "original",
	"frlg_game/ai_level=extreme": "hard",
	"rr41/ai_level=hard": "original",
	"rr41/ai_level=extreme": "original",
	"extreme_plus/ai_level=extreme": "extreme", # Extreme is a real level here, sent as chosen (it stops the walk before emerald/ and frlg_game/)
	"extreme_plus_cat/ai_level=extreme": "hard",
	"extreme_plus_cfru/ai_level=extreme": "extreme", # Sent as chosen; the pair battles' Extreme+ is the only thing Extreme does on Radical Red
	"extreme_plus_cfru_cat/ai_level=extreme": "original",
}
# What an option goes out as when its game lacks it, where that is not its default: Extreme+ defaults on, so a game without it sends off
const HIDDEN_AS := {"ai_plus": false}
const CHEAT_WARNING := "Are you really going to enable cheat mode? This save will be marked as having used cheats."

# UI size: how big the portal's screens are on a PC. Not a game rule and not in the catalog: it
# is personal to this device (the [portal] ui_size key of the cfg, like the language), live, and it multiplies the scale of
# ui_scale.gd: the PC rule, and the handheld rule too (one unit = 1 dp x this, in steps of 0.5 px). [id, factor].
const UI_SIZES: Array = [["small", 0.75], ["normal", 1.0], ["large", 1.5], ["xlarge", 2.0]]
# "Extra large" is for a big PC screen (a 1440p or 4K monitor), where twice the size still shows everything: it is offered only
# where it draws bigger than Large, and where the player already holds it. It is nobody's default.
const UI_SIZE_XLARGE := "xlarge"
const UI_SIZE_DEFAULT := "small" # A PC window starts at Small (a cfg that stored "normal" keeps it)
const UI_SIZE_HANDHELD_DEFAULT := "normal" # A phone or tablet starts at Normal: Small put body text at 12.6 dp and buttons at 44 dp, under what Android and iOS ask for (48 dp, 14 sp)
const UI_SIZE_TV_DEFAULT := "large"
# Migration marker (the pattern of overlay_prefs.gd band_room_v2): written once, the first time a cfg meets the device-dependent default.
# Every value stored before it was written by Settings > UI size alone (nothing else writes the key), so it is the player's own pick and is
# kept, a Small included; a cfg with no value follows the new default. From the marker on, "no value" means "the default of this device".
const UI_SIZE_MARK := "ui_size_v2"
const SIBLINGS_MARK := "siblings_v2" # in portal.cfg [portal] and in each slot sidecar


## The size a device starts at when the player never picked one: Normal on a phone or tablet, and on a console-like PC (a Steam Deck, a
## small Linux handheld), where Small is letters of 1.2 mm; Large on a television in Steam's big picture mode, read from the sofa;
## Small on any other PC
static func ui_size_default() -> String:
	if UIScale.is_tv() and not UIScale.is_handheld():
		return UI_SIZE_TV_DEFAULT
	return UI_SIZE_HANDHELD_DEFAULT if UIScale.is_handheld() or UIScale.is_console() else UI_SIZE_DEFAULT


## The one-time marker: true when it was written now (the caller saves the cfg). A stored value is never changed.
static func migrate_ui_size(cfg: ConfigFile) -> bool:
	if cfg.has_section_key("portal", UI_SIZE_MARK):
		return false
	cfg.set_value("portal", UI_SIZE_MARK, true)
	return true


## Builds before the siblings default became "mixed" stored "same" in every section, chosen or not: it is dropped once, so the new
## default rules; a choice made afterwards stays (slot_store.gd does the same to the slot records). True when the marker was written now.
static func migrate_siblings(cfg: ConfigFile) -> bool:
	if cfg.has_section_key("portal", SIBLINGS_MARK):
		return false
	for sec in [SECTION, SECTION_ALONE]:
		if str(cfg.get_value(sec, "siblings", "")) == "same":
			cfg.erase_section_key(sec, "siblings")
	cfg.set_value("portal", SIBLINGS_MARK, true)
	return true


## The stored id; the device's default for none or anything unknown
static func ui_size(cfg: ConfigFile) -> String:
	var v := str(cfg.get_value("portal", "ui_size", ui_size_default()))
	for e in UI_SIZES:
		if e[0] == v:
			return v
	return ui_size_default()


static func ui_size_factor(cfg: ConfigFile) -> float:
	var id := ui_size(cfg)
	for e in UI_SIZES:
		if e[0] == id:
			return e[1]
	return 1.0


## The default of a catalog option (the tutorial quotes some)
static func default_of(id: String) -> Variant:
	for e in CATALOG:
		if e.id == id:
			return e.default
	return null


## True where "Extra large" draws bigger than "Large": a PC screen with the room for it (ui_scale.gd never shows less than 1366x768 units)
static func ui_size_xlarge_shows() -> bool:
	if UIScale.is_handheld():
		return false
	var px := UIScale.screen_px()
	var density := UIScale.desktop_density_now()
	return UIScale.desktop_px_per_unit(px, density, 2.0) > UIScale.desktop_px_per_unit(px, density, 1.5)


## The sizes a player is offered on this device, out of UI_SIZES
static func ui_sizes(cfg: ConfigFile) -> Array:
	var extra := ui_size(cfg) == UI_SIZE_XLARGE or ui_size_xlarge_shows()
	return UI_SIZES.filter(func(e): return e[0] != UI_SIZE_XLARGE or extra)


static func ui_size_label(id: String) -> String:
	match id:
		"xlarge":
			return Lang.t("Extra large")
		"normal":
			return Lang.t("Normal")
		"large":
			return Lang.t("Large")
	return Lang.t("Small")


## The online server (the [portal] server key): host or host:port, typed in Settings > Common settings. What
## main.gd starts an online game with; the Local game keeps its own address (local_server).
static func server(cfg: ConfigFile) -> String:
	return str(cfg.get_value("portal", "server", Portal.default_server()))


## Stores a typed server when it is valid; returns the words saying what is wrong with it ("" when it was stored).
static func set_server(cfg: ConfigFile, text: String) -> String:
	var srv := Portal.parse_server(text)
	if srv.has("error"):
		return srv.error
	cfg.set_value("portal", "server", text.strip_edges())
	return ""


static func set_ui_size(cfg: ConfigFile, id: String) -> void:
	cfg.set_value("portal", "ui_size", id if UI_SIZES.any(func(e): return e[0] == id) else ui_size_default())
	cfg.set_value("portal", UI_SIZE_MARK, true) # a pick from now on is a choice, whatever the default


# The groups of docs/settings.md, the same on every page and in this order: [letter, title]
const SECTIONS: Array = [
	["A", "A. Story and progress"], ["B", "B. Pair battles"], ["C", "C. Wild Pokémon and captures"], ["D", "D. EXP and levels"],
	["E", "E. Money and rewards"], ["F", "F. Items, gifts and trades"], ["G", "G. Pokédex and information"], ["H", "H. Difficulty"],
	["I", "I. Quality of life"], ["J", "J. Challenges"], ["K", "K. Final Duel"], ["L", "L. Randomizer"],
	["M", "Text, battles and looks"], ["N", "Moving around"],
]

const CATALOG: Array[Dictionary] = [
	{"id": "capture", "owner": "slot", "page": PAGE_COMMON, "section": "C", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "free",
		"label": "Capture with two wild Pokémon", "desc": "Which wild Pokémon a thrown Ball can target while two are standing.",
		"values": [["free", "Free: either player throws at either wild Pokémon"], ["one", "4th-generation rule: no throw while two are standing"]]},
	{"id": "second_catch", "owner": "slot", "page": PAGE_COMMON, "section": "C", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Second catch",
		"label": "Second catch", "desc": "When one player catches a wild Pokémon and the other one still stands, the other player meets it alone right after."},
	{"id": "exp", "owner": "slot", "page": PAGE_COMMON, "section": "D", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "original",
		"label": "Experience", "desc": "How the experience of a pair battle is shared.",
		"values": [["original", "Original: split among the participants, as in the original game"], ["half", "Half: 50/50 between players, then among each one's participants"]]},
	{"id": "legendaries", "owner": "slot", "page": PAGE_COMMON, "section": "F", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "each",
		"label": "Unique legendaries", "desc": "Whether each player can catch their own copy of a unique legendary.",
		"values": [["each", "Each player can catch their own"], ["thrower", "Only the thrower; the encounter closes for both"]]},
	{"id": "siblings", "owner": "slot", "page": PAGE_COMMON, "section": "A", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "mixed", "name": "Siblings",
		"label": "Player 2's gender", "desc": "Whether each player is the boy or girl they choose in the intro, or Player 2 takes Player 1's gender. Player 1 decides.",
		"values": [["mixed", "Each their own (default): each keeps the one they choose"], ["same", "Same: Player 2 takes Player 1's gender"]]},
	{"id": "free_mode", "owner": "slot", "page": PAGE_COMMON, "section": "A", "kind": "choice", "group": "root", "live": true, "default": false, "shared": true, "name": "Story",
		"label": "Story together or individual", "desc": "Whether the story waits for both players. It does not mark the save. After playing Individual, talk to your partner in the game and pick Reunite before going back to Together.",
		"values": [[false, "Together (default): the story needs both players"], [true, "Individual: the story does not wait for the partner; each plays it on their own"]]},
	{"id": "dialogue", "owner": "slot", "page": PAGE_COMMON, "section": "A", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "both", "name": "Dialogue",
		"label": "Text boxes of a shared scene", "desc": "Who has to press A for a shared text box to go on.",
		"values": [["either", "Either player skips: one press advances the box in both games"], ["both", "Wait for both: a box advances once both players have pressed"]]},
	{"id": "answer_conflict", "owner": "slot", "page": PAGE_COMMON, "section": "A", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "agree", "name": "Answers",
		"label": "When your answers differ (yes/no and multiple choice)", "desc": "What happens when the two players answer a shared menu differently.",
		"values": [["agree", "You must answer the same: both are asked again until the answers match"], ["host", "The host's answer counts in both games"]]},
	{"id": "story_follow", "owner": "slot", "page": PAGE_COMMON, "section": "A", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "auto", "name": "Story moments",
		"label": "Together at a story moment (a door or event that starts a scene)", "desc": "Whether the partner's game follows at once or asks first.",
		"values": [["auto", "Either player goes on: the partner's game follows at once"], ["ask", "Ask first: the partner accepts before either goes on"]]},
	{"id": "friendly_fire", "owner": "slot", "page": PAGE_COMMON, "section": "B", "kind": "bool", "group": "rules", "live": true, "default": true, "shared": true, "name": "Friendly fire",
		"label": "Friendly fire (Earthquake, Explosion and the like hit the partner)", "desc": "Off: your spread moves skip your partner's Pokémon. Surf never hits it in this generation."},
	{"id": "per_player", "owner": "slot", "page": PAGE_COMMON, "section": "B", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 3,
		"min": 1, "max": 3, "step": 1, "name": "Pokémon per player",
		"label": "Pokémon per player in a pair battle", "desc": "How many of each player's Pokémon battle (3 is the most the engine allows)."},
	{"id": "last_mon_turns", "owner": "slot", "page": PAGE_COMMON, "section": "B", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Last Pokémon",
		"label": "Last Pokémon turn by turn", "desc": "Off: the player whose Pokémon it is chooses its move, and a player with no Pokémon left watches. On: when the pair has one Pokémon left, the players take turns choosing its move."},
	{"id": "items", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "yes", "name": "Items in battle",
		"label": "Bag items in pair battles", "desc": "Whether the bag can be used in a pair battle.",
		"values": [["yes", "Allowed in every pair battle"], ["wild_only", "Only against wild Pokémon: none against trainers"]]},
	{"id": "pair_flee", "owner": "slot", "page": PAGE_COMMON, "section": "C", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "anyone", "name": "Fleeing",
		"label": "Running from a wild pair battle", "desc": "Who has to choose Run for the pair to get away.",
		"values": [["anyone", "Either player: if the run works, it ends for both"], ["both", "Both: a run fails unless the partner chose Run too"]]},
	{"id": "together_tiles", "owner": "slot", "page": PAGE_COMMON, "section": "A", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 6,
		"min": 0, "max": 12, "step": 1, "unit": " tiles", "zero": "Same map", "name": "Together radius",
		"label": "\"Together\" radius", "desc": "How close the partner must be for story events, one-time trainers and wild pair battles."},
	{"id": "leash_tiles", "owner": "slot", "page": PAGE_COMMON, "section": "A", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 0,
		"min": 0, "max": 12, "step": 1, "on_min": 2, "on_at": 6, "unit": " tiles", "zero": "Off", "name": "Tether",
		"label": "Tether", "desc": "Nobody can walk more than this many tiles away from another player. A step that stretches it further is refused; stepping back is always allowed. At or under the \"Together\" radius the players always count as together. Switching it on proposes 6."},
	{"id": "leash_shape", "owner": "slot", "page": PAGE_COMMON, "section": "A", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "radius",
		"name": "Tether shape", "label": "Tether shape", "desc": "How the tether measures distance. Only works while the tether is on.",
		"values": [["radius", "Radius: nobody more than N tiles from anybody"], ["box", "Screen box: partners stay on Player 1's screen (One view)"]]},
	{"id": "prize_split", "owner": "slot", "page": PAGE_COMMON, "section": "E", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 50,
		"min": 0, "max": 100, "step": 10, "unit": "%", "name": "Prize split",
		"label": "Player 1's share of the prize money", "desc": "Prize money and Pay Day of a pair battle; Player 2 gets the rest."},
	{"id": "wild_pairs", "owner": "slot", "page": PAGE_COMMON, "section": "C", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 100,
		"min": 0, "max": 100, "step": 10, "unit": "%", "zero": "Never", "name": "Wild pairs",
		"label": "Wild encounters met together that become a 2v2", "desc": "The rest are the original 1 against 1 of the player who found it."},
	{"id": "shiny", "owner": "slot", "page": PAGE_COMMON, "section": "C", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "gen3", "name": "Shiny odds",
		"label": "Shiny odds of wild Pokémon", "desc": "Wild Pokémon from grass, water, caves, Rock Smash and fishing.",
		"values": [["gen3", "1/8192 (original)"], ["gen6", "1/4096 (6th generation)"], ["charm", "1/1365 (6th generation with the Shiny Charm)"]]},
	{"id": "encounter_rate", "owner": "slot", "page": PAGE_COMMON, "section": "C", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 100,
		"min": 25, "max": 300, "step": 25, "unit": "%", "name": "Encounter rate",
		"label": "Wild encounter frequency", "desc": "Percent of the original rate in grass, caves and water (both games)."},
	{"id": "wild_even", "owner": "slot", "page": PAGE_COMMON, "section": "C", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Even tables",
		"label": "Every wild Pokémon of an area equally likely", "desc": "No slots of 1%: each slot of the area's table (and of each rod) has the same chance."},
	{"id": "catch_mult", "owner": "slot", "page": PAGE_COMMON, "section": "C", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 100,
		"min": 100, "max": 200, "step": 50, "unit": "%", "name": "Catch bonus",
		"label": "Catch rate", "desc": "Percent of each species' catch rate (at most the easiest, 255)."},
	{"id": "catch_min", "owner": "slot", "page": PAGE_COMMON, "section": "C", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Minimum catch rate",
		"label": "Hardest Pokémon to catch", "desc": "Raises rare Pokémon to this catch rate. Common ones do not change. A ball can still fail.",
		"values": [["off", "Off (original)"], ["90", "At least 90 (easier)"], ["150", "At least 150 (much easier)"], ["255", "At least 255 (the easiest)"]]},
	{"id": "wild_level", "owner": "slot", "page": PAGE_COMMON, "section": "C", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 0,
		"min": -5, "max": 10, "step": 1, "unit": " levels", "zero": "Original", "name": "Wild levels",
		"label": "Wild Pokémon level", "desc": "Levels added to every wild table (1 to 100). Feebas, outbreaks and legendaries keep theirs."},
	{"id": "exp_share", "owner": "slot", "page": PAGE_COMMON, "section": "D", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "held", "name": "Exp. Share",
		"label": "Exp. Share", "desc": "What the Exp. Share does. The whole party: every Pokémon in the battle gains, with nothing to hold.",
		"values": [["held", "Held item, as in the original game"], ["none", "No Exp. Share: it does nothing"], ["party", "The whole party"]]},
	{"id": "exp_mult", "owner": "slot", "page": PAGE_COMMON, "section": "D", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 100,
		"min": 25, "max": 200, "step": 25, "unit": "%", "name": "EXP multiplier",
		"label": "EXP multiplier", "desc": "Percent of the EXP of every battle, alone or as a pair."},
	{"id": "level_cap", "owner": "slot", "page": PAGE_COMMON, "section": "D", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Level cap",
		"label": "Level cap", "desc": "Each game counts its own badges; after the Champion there is none.",
		"values": [["off", "Off"], ["boss", "The next leader's strongest Pokémon (the Champion's with 8 badges)"]]},
	{"id": "level_cap_margin", "owner": "slot", "page": PAGE_COMMON, "section": "D", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 0,
		"min": -5, "max": 5, "step": 1, "unit": " levels", "zero": "Exactly", "name": "Cap margin",
		"label": "Level cap margin", "desc": "Levels added to the cap."},
	{"id": "level_cap_effect", "owner": "slot", "page": PAGE_COMMON, "section": "D", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "half", "name": "Cap effect",
		"label": "At the level cap", "desc": "What reaching the cap does to the EXP. Rare Candies still work.",
		"values": [["half", "Soft: EXP x0.5"], ["quarter", "Soft: EXP x0.25"], ["hard", "Hard: no EXP past the cap"]]},
	{"id": "exp_pair", "owner": "slot", "page": PAGE_COMMON, "section": "D", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 175,
		"min": 100, "max": 200, "step": 25, "unit": "%", "name": "Pair EXP",
		"label": "EXP in pair battles", "desc": "Extra EXP only in pair battles, for both players. 175% keeps a pair at the levels of a solo player (measured); 100% is the game's own split."},
	{"id": "exp_p1", "owner": "slot", "page": PAGE_COMMON, "section": "D", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 100,
		"min": 50, "max": 200, "step": 25, "unit": "%", "name": "Player 1 EXP",
		"label": "Player 1's EXP", "desc": "Help for the one who learns: Player 1's EXP in every battle, on top of the multiplier."},
	{"id": "exp_p2", "owner": "slot", "page": PAGE_COMMON, "section": "D", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 100,
		"min": 50, "max": 200, "step": 25, "unit": "%", "name": "Player 2 EXP",
		"label": "Player 2's EXP", "desc": "Player 2's EXP in every battle, on top of the multiplier."},
	{"id": "evs", "owner": "slot", "page": PAGE_COMMON, "section": "D", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "original", "name": "EVs",
		"label": "Effort values (EVs)", "desc": "The EVs your Pokémon gain from battles.",
		"values": [["original", "Original"], ["none", "None"], ["double", "Double"]]},
	{"id": "trade_evo", "owner": "slot", "page": PAGE_COMMON, "section": "D", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "trade", "name": "Trade evolutions",
		"label": "Evolutions by trade", "desc": "Kadabra, Machoke, Graveler and Haunter at level 37; the trade items (King's Rock, Metal Coat...) used like a stone.",
		"values": [["trade", "Only by trading with the partner (original)"], ["also", "Also by level or by using the item"]]},
	{"id": "traded_bonus", "owner": "slot", "page": PAGE_COMMON, "section": "D", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": true, "name": "Traded EXP bonus",
		"label": "x1.5 EXP for traded Pokémon", "desc": "Off: a Pokémon from another trainer gets the same EXP as your own."},
	{"id": "money_mult", "owner": "slot", "page": PAGE_COMMON, "section": "E", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 100,
		"min": 50, "max": 200, "step": 25, "unit": "%", "name": "Money multiplier",
		"label": "Prize money", "desc": "Percent of the prize money of trainers, alone or as a pair."},
	{"id": "money_loss", "owner": "slot", "page": PAGE_COMMON, "section": "E", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 50,
		"min": 0, "max": 100, "step": 25, "unit": "%", "zero": "Nothing", "name": "Money lost",
		"label": "Money lost when a pair battle is lost", "desc": "Percent of what the original takes (half the money). Alone, the original."},
	{"id": "shop_price", "owner": "slot", "page": PAGE_COMMON, "section": "E", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 100,
		"min": 50, "max": 200, "step": 25, "unit": "%", "name": "Shop prices",
		"label": "Shop prices", "desc": "Percent of the price of every item; selling still gives half the price."},
	{"id": "seen", "owner": "slot", "page": PAGE_COMMON, "section": "G", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "viewer", "name": "Pokédex seen",
		"label": "Pokédex \"seen\"", "desc": "Whose Pokédex marks a Pokémon as seen.",
		"values": [["viewer", "Whoever sees it (both in a pair battle)"], ["shared", "Shared: what either player sees, both have"]]},
	# Settings items, gifts and trades (F), Pokédex (G), difficulty (H)
	{"id": "wild_scaled", "owner": "slot", "page": PAGE_COMMON, "section": "C", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Scaled wild levels",
		"label": "Wild levels scaled to the party", "desc": "An area whose strongest wild Pokémon is below your party's level rises by the gap (never lowered), plus the wild level above.",
		"values": [["off", "Off"], ["average", "To the party's average level"], ["highest", "To the party's highest level"]]},
	{"id": "tm_reusable", "owner": "slot", "page": PAGE_COMMON, "section": "F", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Reusable TMs",
		"label": "TMs are not used up", "desc": "A TM stays in the bag after teaching it, like an HM."},
	{"id": "hm_forget", "owner": "slot", "page": PAGE_COMMON, "section": "F", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Forgettable HMs",
		"label": "HM moves can be forgotten", "desc": "Cut, Surf and the rest can be replaced by a new move like any other, without the Move Deleter."},
	{"id": "hm_bag", "owner": "slot", "page": PAGE_COMMON, "section": "F", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "HMs from the bag",
		"label": "Use HMs from the bag", "desc": "Cut, Surf, Strength, Rock Smash, Waterfall and Dive work with the HM in the bag; badges still needed. Fly and Flash still need a Pokémon that knows them."},
	{"id": "both_bikes", "owner": "slot", "page": PAGE_COMMON, "section": "F", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Both bikes",
		"label": "Both bikes at once", "desc": "A player with one bike gets the other too."},
	{"id": "leader_tm_late", "owner": "slot", "page": PAGE_COMMON, "section": "F", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Leader TMs reach both",
		"label": "Leader TMs reach both", "desc": "A Gym Leader's TM also goes to a friend who was somewhere else or joined later. TMs missed before you turn this on are not given back."},
	{"id": "trades", "owner": "slot", "page": PAGE_COMMON, "section": "F", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "both", "name": "Trades",
		"label": "Trades with the partner", "desc": "What talking to the partner offers.",
		"values": [["both", "Pokémon and items"], ["items", "Items only"], ["pokemon", "Pokémon only"], ["off", "Off"]]},
	{"id": "held_restore", "owner": "slot", "page": PAGE_COMMON, "section": "F", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Held items back",
		"label": "Held items come back after a battle", "desc": "A berry or another held item used up in a battle is back on its Pokémon afterwards."},
	{"id": "national_dex", "owner": "slot", "page": PAGE_COMMON, "section": "G", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "National Pokédex",
		"label": "National Pokédex from the start", "desc": "Turned off before the Hall of Fame, the Pokédex goes back to the region's own. The randomizer turns it on by itself."},
	{"id": "final_duel", "owner": "slot", "page": PAGE_COMMON, "section": "K", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": true, "name": "Final Duel",
		"label": "Final Duel between the two champions", "desc": "Two champions in their home town can invite each other to a duel."},
	{"id": "final_duel_first_double", "owner": "slot", "page": PAGE_COMMON, "section": "K", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": true, "name": "First duel a double",
		"label": "First Final Duel is a double", "desc": "The first duel of either player is a double; off, it is chosen like a rematch."},
	{"id": "final_duel_crown", "owner": "slot", "page": PAGE_COMMON, "section": "K", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": true, "name": "Crown of the Final Duel",
		"label": "The winner of the Final Duel wears a crown", "desc": "A crown with a ruby and sapphires on the head of whoever won the last duel. A map with no free color for it shows none."},
	{"id": "conv_heal_cooldown", "owner": "slot", "page": PAGE_CONVENIENCE, "section": "I", "kind": "number", "group": "rules", "live": true, "shared": false, "default": 300,
		"min": 0, "max": 900, "step": 5, "unit": " s", "name": "Heal cooldown",
		"label": "Wait between two heals", "desc": "After healing the party from the Menu, how long before you can do it again."},
	{"id": "trainer_level", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 0,
		"min": -10, "max": 10, "step": 1, "unit": " levels", "zero": "Original", "name": "Trainer levels",
		"label": "Trainer Pokémon level", "desc": "Levels added to every trainer's Pokémon (1 to 100). The boss level cap follows."},
	{"id": "level_scale", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Scaled trainer levels",
		"label": "Trainer levels scaled to the party", "desc": "A trainer whose strongest Pokémon is below your party rises by the gap (never lowered). In a pair battle one game's party counts.",
		"values": [["off", "Off"], ["average", "To the party's average level"], ["highest", "To the party's highest level"]]},
	{"id": "trainer_ai", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "original", "name": "Opponent AI",
		"label": "Opponent AI", "desc": "How trainers choose their moves. Anything but the original replaces the opponent level.",
		"values": [["original", "Each trainer's own (original)"], ["smart", "Smart: every trainer as a good one"], ["random", "Random moves"]]},
	{"id": "battle_style", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "option", "name": "Battle style",
		"label": "Battle style", "desc": "Set: no free switch when the opponent's Pokémon faints.",
		"values": [["option", "Each player's Options menu (Shift or Set)"], ["set", "Set for both"]]},
	{"id": "clause_ohko", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "OHKO clause",
		"label": "One-hit KO clause", "desc": "Fissure, Guillotine, Horn Drill and Sheer Cold always fail, for both sides."},
	{"id": "clause_evasion", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Evasion clause",
		"label": "Evasion clause", "desc": "Double Team and Minimize do nothing, for both sides."},
	# The difficulty settings; ai_level and ai_cat_* went live, the rest stay hidden (live: false) for
	# each entry is flipped to live when the engine reads it
	{"id": "ai_level", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "original", "name": "Opponent level",
		"label": "Opponent level", "desc": "How well trainers battle. Custom: a level for each kind of trainer.",
		"values": [["very_easy", "Very Easy"], ["easy", "Easy"], ["original", "Original"], ["hard", "Hard"], ["extreme", "Extreme"], ["custom", "Custom"]]},
	{"id": "ai_cat_route", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "original", "name": "AI: Route trainers",
		"label": "Opponent level: Route trainers", "desc": "With Custom: the AI level of this kind of trainer.",
		"values": [["very_easy", "Very Easy"], ["easy", "Easy"], ["original", "Original"], ["hard", "Hard"], ["extreme", "Extreme"]]},
	{"id": "ai_cat_gym", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "original", "name": "AI: Gym trainers",
		"label": "Opponent level: Gym trainers", "desc": "With Custom: the AI level of this kind of trainer.",
		"values": [["very_easy", "Very Easy"], ["easy", "Easy"], ["original", "Original"], ["hard", "Hard"], ["extreme", "Extreme"]]},
	{"id": "ai_cat_leader", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "original", "name": "AI: Gym Leaders",
		"label": "Opponent level: Gym Leaders", "desc": "With Custom: the AI level of this kind of trainer.",
		"values": [["very_easy", "Very Easy"], ["easy", "Easy"], ["original", "Original"], ["hard", "Hard"], ["extreme", "Extreme"]]},
	{"id": "ai_cat_rival", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "original", "name": "AI: Rival",
		"label": "Opponent level: Rival", "desc": "With Custom: the AI level of this kind of trainer.",
		"values": [["very_easy", "Very Easy"], ["easy", "Easy"], ["original", "Original"], ["hard", "Hard"], ["extreme", "Extreme"]]},
	{"id": "ai_cat_evil", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "original", "name": "AI: Villain team",
		"label": "Opponent level: Villain team", "desc": "With Custom: the AI level of this kind of trainer.",
		"values": [["very_easy", "Very Easy"], ["easy", "Easy"], ["original", "Original"], ["hard", "Hard"], ["extreme", "Extreme"]]},
	{"id": "ai_cat_elite", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "original", "name": "AI: Elite Four and Champion",
		"label": "Opponent level: Elite Four and Champion", "desc": "With Custom: the AI level of this kind of trainer.",
		"values": [["very_easy", "Very Easy"], ["easy", "Easy"], ["original", "Original"], ["hard", "Hard"], ["extreme", "Extreme"]]},
	{"id": "ai_cat_post", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "original", "name": "AI: Post-game and rematches",
		"label": "Opponent level: Post-game and rematches", "desc": "With Custom: the AI level of this kind of trainer.",
		"values": [["very_easy", "Very Easy"], ["easy", "Easy"], ["original", "Original"], ["hard", "Hard"], ["extreme", "Extreme"]]},
	{"id": "ai_pair", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": false, "shared": true, "default": "level", "name": "Pair battle AI",
		"label": "Opponents in pair battles", "desc": "The AI of the two trainers in a 2 vs 2 battle.",
		"values": [["level", "As the opponent level"], ["very_easy", "Very Easy"], ["easy", "Easy"], ["original", "Original"], ["hard", "Hard"], ["extreme", "Extreme"]]},
	{"id": "ai_plus", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": true, "name": "Extreme+", "experimental": "plus",
		"label": "Extreme+ in pair battles", "desc": "On Extreme, the two trainers of a pair battle plan their moves together. Single battles play Extreme. Off: every battle plays Extreme."},
	# My game (M, N): personal. Then quality of life (I), challenges (J) and the randomizer (L), shared
	{"id": "own_text_speed", "owner": "portal", "page": PAGE_MYGAME, "section": "M", "kind": "choice", "group": "rules", "live": true, "default": "option", "name": "Text speed",
		"label": "Text speed", "desc": "How fast the game writes its text. It wins over the speed in the game's own Options menu.",
		"values": [["option", "As in the game's own Options menu (original)"], ["slow", "Slow"], ["mid", "Mid"], ["fast", "Fast"]]},
	{"id": "own_text_auto", "owner": "portal", "page": PAGE_MYGAME, "section": "M", "kind": "number", "group": "rules", "live": true, "default": 0,
		"min": 0, "max": 5, "step": 1, "unit": " s", "zero": "Off", "name": "Automatic text",
		"label": "Automatic text advance", "desc": "A text box in the field goes on by itself after this many seconds (not in a shared scene)."},
	{"id": "own_battle_anim", "owner": "portal", "page": PAGE_MYGAME, "section": "M", "kind": "choice", "group": "rules", "live": true, "default": "option", "name": "Battle animations",
		"label": "Battle animations", "desc": "The animations of the moves. It wins over Battle Scene in the game's own Options menu.",
		"values": [["option", "As in the game's own Options menu (original)"], ["off", "Off"]]},
	{"id": "own_skin", "owner": "portal", "page": PAGE_MYGAME, "section": "M", "kind": "choice", "group": "rules", "live": true, "default": "game", "name": "Skin tone",
		"label": "Skin tone", "desc": "Your character's skin, on the map and in battle. Your partner sees it too, if their Tetherwalk has this setting. Nothing else about the character changes.",
		"values": [["game", "As in the game"], ["light", "Light tone"], ["tan", "Tan tone"], ["brown", "Brown tone"], ["dark", "Dark tone"]], "icons": "skin"},
	{"id": "own_clothes", "owner": "portal", "page": PAGE_MYGAME, "section": "M", "kind": "choice", "group": "rules", "live": true, "default": "game", "name": "Clothes color",
		"label": "Clothes color", "desc": "The color of your character's clothes, on the map and in battle. Your partner sees it too, if their Tetherwalk has this setting. In a game for three, choose a different one each to tell yourselves apart.",
		"values": [["game", "As in the game"], ["red", "Red"], ["blue", "Blue"], ["green", "Green"], ["yellow", "Yellow"], ["purple", "Purple"], ["orange", "Orange"], ["pink", "Pink"], ["teal", "Teal"]], "icons": "clothes"},
	{"id": "own_hair", "owner": "portal", "page": PAGE_MYGAME, "section": "M", "kind": "choice", "group": "rules", "live": true, "default": "game", "name": "Hair color",
		"label": "Hair color", "desc": "The hair of May and Leaf, on the map and in battle. Brendan's and Red's stays as it is. Your partner sees it too, if their Tetherwalk has this setting.",
		"values": [["game", "As in the game"], ["black", "Black hair"], ["blond", "Blond hair"], ["red", "Red hair"], ["blue", "Blue hair"], ["silver", "Silver hair"]], "icons": "hair"},
	{"id": "own_autorun", "owner": "portal", "page": PAGE_MYGAME, "section": "N", "kind": "bool", "group": "rules", "live": true, "default": false, "name": "Auto-run",
		"label": "Auto-run", "desc": "With the Running Shoes you run without holding B; hold B to walk."},
	{"id": "own_indoors", "owner": "portal", "page": PAGE_MYGAME, "section": "N", "kind": "choice", "group": "rules", "live": true, "default": "original", "name": "Indoors",
		"label": "Running and cycling indoors", "desc": "Also in buildings and caves where the game makes you walk.",
		"values": [["original", "Only where the game allows it (original)"], ["run", "Running everywhere"], ["both", "Running and the bike everywhere"]]},
	{"id": "own_repel_renew", "owner": "portal", "page": PAGE_MYGAME, "section": "N", "kind": "bool", "group": "rules", "live": true, "default": false, "name": "Repel renewal",
		"label": "Renew Repel from the bag", "desc": "A Repel about to run out is renewed with another of the same kind."},
	{"id": "own_watchable", "owner": "portal", "page": PAGE_MYGAME, "section": "M", "kind": "bool", "group": "rules", "live": true, "default": true, "name": "Watchable battles",
		"label": "Let my partner watch my battles", "desc": "When you battle alone, your partner can open a panel that follows it (the two Pokémon on the field and the battle text). Off: they are told you would rather not."},
	{"id": "own_screen", "owner": "portal", "page": PAGE_MYGAME, "section": "M", "kind": "bool", "group": "rules", "live": true, "default": false, "name": "Screen sharing",
		"label": "Let my partner see my screen", "desc": "While you battle alone, your partner can see your game screen live if they choose to watch you; they can take a screenshot of it. The picture goes through the room server without end-to-end encryption, so whoever runs that server could see it. You are told and can stop it. Turn it on while your partner is in your game: it stays on for that partner only. It needs Watchable battles on."},
	# Read by the app itself (group "app"): it goes out as coop.own_language, not in the rules or the options table
	{"id": "own_language", "owner": "portal", "page": PAGE_MYGAME, "section": "M", "kind": "bool", "group": "app", "live": true, "default": false, "travels": false, "name": "Each player in their own language", "experimental": "own_language",
		"label": "Each player in their own language", "desc": "For two or three players of the same game, FireRed or LeafGreen, in different languages: each game shows its own texts, each of you turns your own pages and the game waits at the end of a message. Watching a battle shows no battle text. Turn it on on every device. Off: everyone needs the same language."},
	{"id": "own_achievements", "owner": "portal", "page": PAGE_MYGAME, "section": "M", "kind": "bool", "group": "rules", "live": false, "default": true, "name": "Achievements",
		"label": "Record achievements", "desc": "The achievements you unlock are kept on this device."},
	{"id": "egg_hatch", "owner": "slot", "page": PAGE_COMMON, "section": "I", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 100,
		"min": 100, "max": 200, "step": 100, "unit": "%", "name": "Egg hatching",
		"label": "Egg hatching speed", "desc": "200 %: eggs hatch in half the steps (Flame Body halves it again)."},
	{"id": "egg_rate", "owner": "slot", "page": PAGE_COMMON, "section": "I", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 100,
		"min": 100, "max": 150, "step": 50, "unit": "%", "name": "Egg chance",
		"label": "Day Care egg chance", "desc": "Percent of the chance that the Day Care finds an egg (at most certain)."},
	{"id": "safari_steps", "owner": "slot", "page": PAGE_COMMON, "section": "I", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 500,
		"min": 0, "max": 1000, "step": 500, "unit": " steps", "zero": "Unlimited", "name": "Safari steps",
		"label": "Safari Zone steps", "desc": "The steps a Safari Zone visit lasts."},
	{"id": "safari_balls", "owner": "slot", "page": PAGE_COMMON, "section": "I", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 30,
		"min": 30, "max": 60, "step": 30, "unit": " Balls", "name": "Safari Balls",
		"label": "Safari Balls", "desc": "The Safari Balls a visit starts with."},
	{"id": "permadeath", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Permadeath",
		"label": "Permadeath: the box of the fallen", "desc": "A Pokémon that faints goes to the last box for good."},
	{"id": "first_encounter", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "One encounter per area",
		"label": "One encounter per area", "desc": "Each player can only catch the first wild Pokémon of each area (once they have Poké Balls)."},
	{"id": "dupes_clause", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Duplicates clause",
		"label": "Duplicates clause", "desc": "A species you already caught does not count as the area's encounter and cannot be caught."},
	{"id": "shiny_clause", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Shiny clause",
		"label": "Shiny clause", "desc": "A shiny never counts and can always be caught."},
	{"id": "nickname", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Nicknames",
		"label": "Mandatory nickname", "desc": "Every caught Pokémon goes through the naming screen."},
	{"id": "wipe", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "whiteout", "name": "Pair defeat",
		"label": "When the pair loses a battle", "desc": "Retry: both games go back to your last save together.",
		"values": [["whiteout", "Back to the Pokémon Center (original)"], ["retry", "Retry from the last save together"]]},
	{"id": "soul_link", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Soul Link",
		"label": "Soul Link", "desc": "Pokémon met in the same area are linked: when one falls, the partner's falls too (includes permadeath)."},
	{"id": "mono_p1", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "any", "name": "Player 1's type",
		"label": "Player 1's type", "desc": "Player 1 can only catch Pokémon of this type.",
		"values": [["any", "Any type (original)"], ["normal", "Normal"], ["fighting", "Fighting"], ["flying", "Flying"], ["poison", "Poison"], ["ground", "Ground"], ["rock", "Rock"], ["bug", "Bug"], ["ghost", "Ghost"], ["steel", "Steel"], ["fire", "Fire"], ["water", "Water"], ["grass", "Grass"], ["electric", "Electric"], ["psychic", "Psychic"], ["ice", "Ice"], ["dragon", "Dragon"], ["dark", "Dark"], ["fairy", "Fairy"]]},
	{"id": "mono_p2", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "any", "name": "Player 2's type",
		"label": "Player 2's type", "desc": "Player 2 can only catch Pokémon of this type.",
		"values": [["any", "Any type (original)"], ["normal", "Normal"], ["fighting", "Fighting"], ["flying", "Flying"], ["poison", "Poison"], ["ground", "Ground"], ["rock", "Rock"], ["bug", "Bug"], ["ghost", "Ghost"], ["steel", "Steel"], ["fire", "Fire"], ["water", "Water"], ["grass", "Grass"], ["electric", "Electric"], ["psychic", "Psychic"], ["ice", "Ice"], ["dragon", "Dragon"], ["dark", "Dark"], ["fairy", "Fairy"]]},
	{"id": "species_clause", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Species clause",
		"label": "Species clause between the two", "desc": "A species your partner caught cannot be caught."},
	{"id": "centers", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "unlimited", "name": "Pokémon Centers",
		"label": "Pokémon Centers", "desc": "None: the nurse does not heal (the whiteout still does). Limited: only the first heals of the save.",
		"values": [["unlimited", "Unlimited (original)"], ["none", "None"], ["limit", "Limited (count below)"], ["city", "One per town"]]},
	# Named challenges
	{"id": "centers_max", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 10,
		"min": 0, "max": 30, "step": 1, "unit": " heals", "name": "Pokémon Center heals",
		"label": "Pokémon Center heals allowed", "desc": "With limited Pokémon Centers: the heals the whole save may take (IronMON Survival: 10)."},
	{"id": "gifts_count", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Gifts count",
		"label": "Gifts spend the encounter", "desc": "With one encounter per area: a gift Pokémon spends the encounter of the area it was met in. Fleeing and static Pokémon always do."},
	{"id": "unique_type", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Unique primary type",
		"label": "Unique primary type", "desc": "A Pokémon whose primary type a party Pokémon of either player already has cannot be caught (Soul Link's type rule)."},
	{"id": "lives", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 0,
		"min": 0, "max": 50, "step": 1, "unit": " lives", "zero": "Off", "name": "Lives",
		"label": "Lives", "desc": "Starting lives: every fallen Pokémon costs one (includes permadeath). At 0 the challenge is lost."},
	{"id": "lives_badge", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 0,
		"min": 0, "max": 5, "step": 1, "unit": " lives", "zero": "None", "name": "Lives per badge",
		"label": "Lives gained per badge", "desc": "With lives on: the lives each badge gives."},
	{"id": "no_held_items", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "No held items",
		"label": "No held items", "desc": "No Pokémon holds an item: what one holds goes back to your bag. Mail stays."},
	{"id": "cage_match", "owner": "slot", "page": PAGE_COMMON, "section": "J", "kind": "bool", "group": "rules", "live": true, "shared": true, "default": false, "name": "Cage match",
		"label": "Cage match", "desc": "After each gym badge you two fight, one Pokémon each at level 50, if you both say yes. The loser's Pokémon is gone for good (includes permadeath). Two players only. If one of you goes back to an earlier save, that badge may give no second battle."},
	# The randomizer (lua/lib/randomizer.lua): fixed once the game has started
	{"id": "rnd_wild", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Random wild Pokémon",
		"label": "Random wild Pokémon", "desc": "Each species of a route becomes another. Similar: one with about the same base stats. Scaled: one that suits the route's level, so the choice widens along the game. Fixed once the game has started.",
		"values": [["off", "Off (original)"], ["total", "Total"], ["similar", "Similar strength"], ["scaled", "Scaled to the area's level"]]},
	{"id": "rnd_starters", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Random starters",
		"label": "Random starters", "desc": "The professor's three Pokémon; the rival's follows. Types: a Grass, a Fire and a Water one that evolves. A ball you fill keeps your choice.",
		"values": [["off", "Off (original)"], ["total", "Total"], ["types", "Keep Grass, Fire, Water"]]},
	# The player's own choice of the three (National Dex number, 0 = the game's own); fixed with the randomizer's keys
	{"id": "starter_1", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 0, "name": "First starter",
		"min": 0, "max": 386, "step": 1, "zero": "Game's own", "pick": "species", "label": "First starter",
		"desc": "The Pokémon in the first ball from the left. The rival takes one of the three. An empty box keeps the game's own, or is random with Random starters on. Fixed once the game has started. Both players need the same version of the app."},
	{"id": "starter_2", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 0, "name": "Second starter",
		"min": 0, "max": 386, "step": 1, "zero": "Game's own", "pick": "species", "label": "Second starter",
		"desc": "The Pokémon in the second ball from the left. It works like the first one."},
	{"id": "starter_3", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 0, "name": "Third starter",
		"min": 0, "max": 386, "step": 1, "zero": "Game's own", "pick": "species", "label": "Third starter",
		"desc": "The Pokémon in the third ball from the left. It works like the first one."},
	{"id": "rnd_trainers", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Random trainers",
		"label": "Random trainer Pokémon", "desc": "Every trainer's Pokémon, same levels. Similar: about the same base stats.",
		"values": [["off", "Off (original)"], ["total", "Total"], ["similar", "Similar strength"]]},
	{"id": "rnd_abilities", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Random abilities",
		"label": "Random abilities", "desc": "Never Wonder Guard. Family: an evolution line keeps the same ones.",
		"values": [["off", "Off (original)"], ["total", "Total"], ["family", "Per evolution line"]]},
	{"id": "rnd_types", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Random types",
		"label": "Random types", "desc": "A single-type Pokémon stays single-type. Family: an evolution line shares them.",
		"values": [["off", "Off (original)"], ["total", "Total"], ["family", "Per evolution line"]]},
	{"id": "rnd_moves", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Random moves",
		"label": "Random level-up moves", "desc": "Same levels; the first moves always deal damage. Type: half of them of the Pokémon's own types.",
		"values": [["off", "Off (original)"], ["total", "Total"], ["type", "Favor its types"]]},
	{"id": "rnd_tms", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Random TM compatibility",
		"label": "TM and tutor compatibility", "desc": "Which Pokémon can learn each TM and tutor move. HMs never change.",
		"values": [["off", "Off (original)"], ["random", "Random (half)"], ["full", "Every Pokémon learns all"]]},
	{"id": "rnd_evos", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Random evolutions",
		"label": "Random evolutions", "desc": "Each evolution leads to another Pokémon of about the same strength, at the same level or item.",
		"values": [["off", "Off (original)"], ["random", "Random"]]},
	{"id": "rnd_stats", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Random base stats",
		"label": "Random base stats", "desc": "Shuffle: the same six numbers in another order per evolution line. Random: the same total.",
		"values": [["off", "Off (original)"], ["shuffle", "Shuffle"], ["random", "Random, same total"]]},
	{"id": "rnd_items", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Random items",
		"label": "Random items on the ground", "desc": "The items in Poké Balls on the ground swap places. Key items and HMs stay.",
		"values": [["off", "Off (original)"], ["balls", "Item balls"], ["hidden", "Item balls and hidden items"]]},
	{"id": "rnd_seed", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "number", "group": "rules", "live": true, "shared": true, "default": 0,
		"min": 0, "max": 999, "step": 1, "zero": "Random, from the room", "name": "Randomizer seed",
		"label": "Randomizer seed", "desc": "The same seed gives the same game. The room's is shown once the game starts."},
	# The later randomizer settings, hidden (live: false); kept in the save as RND2. Some are live:
	# live the ones the mod's randomizer runs today (rnd_wild_style ... rnd_evo_change, and rnd_ours, shown only where OURS_OFFERED); the
	# others (start moves, bans, Metronome, trades, TM moves, statics, shops) stay hidden until they work
	{"id": "rnd_wild_style", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Wild Pokémon variant",
		"label": "Random wild Pokémon variant", "desc": "How the random wild Pokémon are drawn.",
		"values": [["off", "Off (original)"], ["zone_type", "One type per area"], ["global", "Each species always becomes the same one"], ["all", "Every species at least once"]]},
	{"id": "rnd_legend", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Legendaries for legendaries",
		"label": "Legendaries only by legendaries", "desc": "A legendary Pokémon is replaced only by another legendary.",
		"values": [["off", "Off (original)"], ["on", "On"]]},
	{"id": "rnd_leaders", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Themed leaders",
		"label": "Gym Leaders keep a type", "desc": "Each Gym Leader and Elite Four member gets a team of one type.",
		"values": [["off", "Off (original)"], ["type", "One type each"]]},
	{"id": "rnd_held", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Random held items",
		"label": "Random trainer held items", "desc": "Trainers' Pokémon hold random items.",
		"values": [["off", "Off (original)"], ["on", "On"]]},
	{"id": "rnd_evolved", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Trainers' Pokémon evolve",
		"label": "Trainers' Pokémon evolve", "desc": "Each trainer Pokémon is evolved as far as its level allows.",
		"values": [["off", "Off (original)"], ["level", "With their level"], ["30", "Fully evolved from level 30"], ["40", "Fully evolved from level 40"], ["50", "Fully evolved from level 50"]]},
	{"id": "rnd_start_moves", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": false, "shared": true, "default": "off", "name": "Damaging first moves",
		"label": "Four damaging moves at the start", "desc": "Every Pokémon starts with four moves that deal damage.",
		"values": [["off", "Off (original)"], ["damaging", "Four damaging moves"]]},
	{"id": "rnd_ban_moves", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": false, "shared": true, "default": "off", "name": "No broken moves",
		"label": "No broken moves", "desc": "One-hit KO moves, Dragon Rage and Sonic Boom are never drawn.",
		"values": [["off", "Off (original)"], ["on", "On"]]},
	{"id": "rnd_metronome", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": false, "shared": true, "default": "off", "name": "Metronome only",
		"label": "Metronome only", "desc": "Every Pokémon knows only Metronome.",
		"values": [["off", "Off (original)"], ["on", "On"]]},
	{"id": "rnd_evo_type", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Evolutions keep a type",
		"label": "Random evolutions share a type", "desc": "An evolution shares a type with the Pokémon it comes from.",
		"values": [["off", "Off (original)"], ["on", "On"]]},
	{"id": "rnd_evo_stages", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Evolutions keep stages",
		"label": "Random evolutions keep the stages", "desc": "An evolution line keeps its number of stages.",
		"values": [["off", "Off (original)"], ["on", "On"]]},
	{"id": "rnd_evo_change", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Evolutions always change",
		"label": "Random evolutions always change", "desc": "A Pokémon never evolves into itself.",
		"values": [["off", "Off (original)"], ["on", "On"]]},
	{"id": "rnd_trades", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": false, "shared": true, "default": "off", "name": "Random trades",
		"label": "Random in-game trades", "desc": "The Pokémon that people trade with you.",
		"values": [["off", "Off (original)"], ["given", "What they give"], ["both", "What they give and ask for"]]},
	{"id": "rnd_tm_moves", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": false, "shared": true, "default": "off", "name": "Random TM moves",
		"label": "Random TM moves", "desc": "Each TM teaches another move.",
		"values": [["off", "Off (original)"], ["on", "On"]]},
	{"id": "rnd_statics", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": false, "shared": true, "default": "off", "name": "Random gifts and statics",
		"label": "Random gifts and static Pokémon", "desc": "The Pokémon you are given and the ones standing on the map.",
		"values": [["off", "Off (original)"], ["gifts", "Gifts"], ["all", "Gifts and static Pokémon"]]},
	{"id": "rnd_shops", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": false, "shared": true, "default": "off", "name": "Random shops",
		"label": "Random shops", "desc": "What each Poké Mart sells. Key items are never sold.",
		"values": [["off", "Off (original)"], ["on", "On"]]},
	{"id": "rnd_ours", "owner": "slot", "page": PAGE_COMMON, "section": "L", "kind": "choice", "group": "rules", "live": true, "shared": true, "default": "off", "name": "Our randomizer",
		"label": "The mod's randomizer instead of the game's", "desc": "This game has a randomizer of its own: use the mod's instead (one at a time). Choose before your first Pokémon: a game already started keeps the randomizer it has.",
		"values": [["off", "Off (original)"], ["on", "On"]]},
	# The hack's own configuration (rr41; lua/lib/rules.lua). `custom`: the slot editor draws
	# these three in its own card (settings_screen.gd _hack_card), not as rows. hack_mode's values are completed from hack_cfg.gd in _init.
	{"id": "hack_config", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "custom": true, "shared": true, "default": "portal",
		"label": "Configuration", "values": [["portal", "App configuration"], ["hack", "Hack configuration"]]},
	{"id": "hack_mode", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "choice", "group": "rules", "live": true, "custom": true, "shared": true, "default": "ask",
		"label": "Hack difficulty mode", "values": [["ask", "Ask in the game"]]},
	{"id": "hack_rnd", "owner": "slot", "page": PAGE_COMMON, "section": "H", "kind": "number", "group": "rules", "live": true, "custom": true, "shared": true, "default": -1,
		"min": -1, "max": 15, "step": 1, "label": "Hack randomizer switches"},
	{"id": "repel", "owner": "slot", "page": PAGE_CONVENIENCE, "section": "I", "kind": "bool", "group": "convenience", "live": true, "default": false,
		"label": "Infinite Repel", "desc": "The Repel counter is kept up while it is on."},
	{"id": "heal", "owner": "slot", "page": PAGE_CONVENIENCE, "section": "I", "kind": "bool", "group": "convenience", "live": true, "default": false,
		"label": "Heal the party anywhere", "desc": "A Menu entry that heals the party, with a cooldown."},
	{"id": "pc", "owner": "slot", "page": PAGE_CONVENIENCE, "section": "I", "kind": "bool", "group": "convenience", "live": true, "default": false,
		"label": "PC from anywhere", "desc": "Open the Pokémon and item storage from the Menu."},
	{"id": "candies", "owner": "slot", "page": PAGE_CONVENIENCE, "section": "I", "kind": "bool", "group": "convenience", "live": true, "default": false,
		"label": "Rare Candies up to the level cap", "desc": "With the level cap on: 99 Rare Candies, which do nothing at or over the cap."},
	{"id": "rare_candies", "owner": "slot", "page": PAGE_CHEATS, "section": "D", "kind": "bool", "group": "cheats", "live": true, "default": false, "flags_save": true,
		"label": "Unlimited Rare Candies, no level cap", "desc": "Keeps 99 Rare Candies in the bag."},
	{"id": "money", "owner": "slot", "page": PAGE_CHEATS, "section": "E", "kind": "bool", "group": "cheats", "live": true, "default": false, "flags_save": true,
		"label": "Money: set to 999,999 when a game starts", "desc": "Your wallet starts every game full."},
	{"id": "flee", "owner": "slot", "page": PAGE_CHEATS, "section": "C", "kind": "bool", "group": "cheats", "live": true, "default": false, "flags_save": true,
		"label": "Guaranteed fleeing from wild Pokémon", "desc": "Running away from a wild battle always works."},
]

var catalog: Array[Dictionary] = []  # CATALOG, plus whatever add_entry put there (the checks add test options)
var values: Dictionary = {}      # id -> value
var screen_for := ""             # whom the player's screen is shared with, as the relay names a partner ("" = nobody: a newcomer finds it off)
var unavailable: Dictionary = {} # id -> reason: shown, switched off (the selected game cannot offer it yet); set from the ROM's record
var lacks: Array = []           # ids the selected ROM cannot offer (its record's `lacks`, lua/data/roms.lua): sent as their default; shown and explained when WHY has a reason
var rom_file := ""              # the selected original ROM and its species_offsets.gd id: the species pickers read the names there
var rom_game := ""
var scopes: Array = []          # The selected game's WHY scopes, most specific first (scope_of); [] while no game is selected
var game_name := ""             # The selected game's name, for the title of the explaining popup
var cheats_activated := false    # typed "enable cheat mode" and accepted (permanent for this profile)
var cheats_log: Array = []       # [{"at": text, "what": text}], never erased
var slot := 1                    # 1 = the pair's game (SECTION), 2 = the player's own (SECTION_ALONE); the values below are this slot's. once bound (bind_slot) any of 1 to 6
var preset := ""                 # the id of the named challenge applied last (profiles.gd), "" for none: its honor list goes to the OBS feed
var profile := ""                # The id of any profile applied last (Recommended, Easy... too), "" for none: the profile card names it
var store: Variant = null        # the SlotStore of the bound game (typed loosely: slot_store.gd preloads this file)
var sha1 := ""                   # the bound game's hash ("" while unbound)
var kind := ""                   # the bound slot's kind (KIND_TOGETHER / KIND_ALONE), fixed when the slot was created; "" while unbound
var seed_random := true          # the slot's rnd_seed was "random from the room" (0), not typed by the player (slot_store.gd, reset)
var show_unsupported := false   # The slot's own page lists an option the game cannot take (greyed, "Not supported by <game>") instead of leaving it out
var repaired := false            # this bound slot was checked against its save's RND2 / RUN1 (repair_from_run)


func _init() -> void:
	for e in CATALOG:
		if e.id == "hack_mode": # The hack modes follow "Ask in the game" (their names are the hack's own words, hack_cfg.gd)
			var full: Dictionary = e.duplicate(true)
			var seen := {}
			for id in HackCfg.ids():
				for m in HackCfg.modes(id):
					if not seen.has(m[0]):
						seen[m[0]] = true
						full.values.append([m[0], m[1]])
			add_entry(full)
		else:
			add_entry(e)


func add_entry(e: Dictionary) -> void:
	catalog.append(e)
	values[e.id] = e.default


func entry(id: String) -> Dictionary:
	for e in catalog:
		if e.id == id:
			return e
	return {}


## "bool", "choice" or "number" (see the header): what an entry without a `kind` is
static func kind_of(e: Dictionary) -> String:
	return e.get("kind", "choice" if e.get("values", []).size() > 0 else "bool")


## The WHY scopes of a game, most specific first: the hack's own id, then its family. A hack on a FireRed base falls back to
## "frlg", so rr41 shares the FireRed-and-LeafGreen texts (frlg/both_bikes).
static func scope_of(code: String, hack_id: String) -> Array:
	var out: Array = []
	if hack_id != "":
		out.append(hack_id)
	if code.begins_with("BPE"):
		out.append("emerald")
	elif code.begins_with("BPR") or code.begins_with("BPG"):
		out.append("frlg")
		if hack_id == "":
			out.append("frlg_game") # the original FireRed and LeafGreen, not a hack built on them
	return out


## The English text of WHY for an option (and a value) in the scopes, "" when none: "<scope>/<id>=<value>" before "<scope>/<id>"
static func why_text(chain: Array, id: String, value: Variant = null) -> String:
	for sc: String in chain:
		if value != null and WHY.has("%s/%s=%s" % [sc, id, str(value)]):
			return WHY["%s/%s=%s" % [sc, id, str(value)]]
		if value == null and WHY.has("%s/%s" % [sc, id]):
			return WHY["%s/%s" % [sc, id]]
	return ""


## True for the randomizer's keys (rnd_*, section J): on a hack with its own randomizer they are one stand-in row, not eleven
static func is_rnd(id: String) -> bool:
	return id.begins_with("rnd_")


## Why the selected game limits option `id` (the whole option, or only `value` when it is given), in the portal's language; ""
## when it does not. A row that needs a site its record lacks (NEEDS) is explained by that site's text; a rnd_* key by the game's
## randomizer text.
func why(id: String, value: Variant = null) -> String:
	var chain: Array = []
	if is_alone():
		chain.append("alone")
	var ps := plus_scope(id)
	if ps != "":
		chain.append(ps)
	chain.append_array(scopes)
	var ids: Array = [id]
	if id.begins_with("ai_cat_"):
		ids = ["ai_level"] # Custom's rows say what the opponent level row says
	var parent: String = NEEDS.get(id, "")
	if parent != "" and lacks.has(parent):
		ids.append(parent)
	if is_rnd(id) and value == null:
		ids.append("randomizer")
	for i: String in ids:
		var t := why_text(chain, i, value)
		if t != "":
			return Lang.t(t)
	if value == null and unavailable.has(id):
		return Lang.t(str(unavailable[id]))
	return ""


## The values of option `id` that this game limits: [[value, text]], in the entry's order
func limited_values(id: String) -> Array:
	var out: Array = []
	for pair in entry(id).get("values", []):
		var t := why(id, pair[0])
		if t != "" and pair[0] != entry(id).default:
			out.append([pair[0], t])
	return out


## The scope of a game that has Extreme+ (every vanilla dump and Radical Red 4.1: its record does not lack ai_plus), "" for any other.
## The opponent-level rows read it before the game's own scopes: Extreme is a real level there. The Custom rows (ai_cat_*) get their own.
func plus_scope(id: String) -> String:
	if hides("ai_plus") or lacks.has("ai_plus"):
		return ""
	# Radical Red's own AI is the level Extreme builds on there (CFRU's controller), so it has its own texts
	var cfru := scopes.has("rr41")
	if not (cfru or scopes.has("emerald") or scopes.has("frlg_game")):
		return ""
	if id == "ai_level":
		return "extreme_plus_cfru" if cfru else "extreme_plus"
	if id.begins_with("ai_cat_"):
		return "extreme_plus_cfru_cat" if cfru else "extreme_plus_cat"
	return ""

## Whether the selected game has value v of option id (VALUE_SCOPES)
func offers(id: String, v: Variant) -> bool:
	var scope: String = VALUE_SCOPES.get("%s=%s" % [id, str(v)], "")
	return scope == "" or scopes.has(scope)


## The [value, text] pairs of an entry the selected game lists
func offered_values(e: Dictionary) -> Array:
	return e.get("values", []).filter(func(pair): return offers(str(e.id), pair[0]))


## the level the selected game plays for a pick of option `id` (ai_level or an ai_cat_*): the pick itself, or LEVEL_GETS when the
## game limits it. The pick stays saved as chosen; only what goes out changes.
func level_gets(id: String, v: Variant) -> Variant:
	if not offers(id, v):
		return entry(id).default
	if not (id == "ai_level" or id.begins_with("ai_cat_")):
		return v
	var walk: Array = [] if scopes.is_empty() else scopes.duplicate()
	var ps := plus_scope(id)
	if ps != "":
		walk.push_front(ps)
	for sc: String in walk:
		var key := "%s/ai_level=%s" % [sc, str(v)]
		if LEVEL_GETS.has(key):
			return LEVEL_GETS[key]
	return v


# A row that cannot work without a code site its record lacks goes with that site: "Rare Candies up to the level cap"
# needs the cap site (candy_cap), which Radical Red lacks; without it the candies would level past the cap
const NEEDS := {"candies": "candy_cap"}


## The selected game is a ROM hack (its WHY scopes start with the hack's own id, scope_of), not an original Emerald, FireRed or LeafGreen
func on_hack() -> bool:
	return not scopes.is_empty() and not ["emerald", "frlg", "frlg_game"].has(scopes[0])


## BetaScope.hides_option for the selected game: the release hides the mod's own randomizer on a ROM hack it is not offered on
func hides(id: String) -> bool:
	return BetaScope.hides_option(id, on_hack(), scopes[0] if on_hack() else "")


## An option this game cannot offer: its record lacks it, or lacks the site it needs. It is sent as its default; whether the screen
## lists it is is_listed
func is_hidden(id: String) -> bool:
	if hides(id):
		return true # the public release does not offer Extreme+ or the mod's own randomizer (beta_scope.gd): sent as default, HIDDEN_AS
	if HackCfg.KEYS.has(id) and hack_id() == "":
		return true # The hack's own configuration exists on rr41 only; elsewhere the three keys go out as their defaults
	if id == "rnd_ours" and not ours_offered():
		return true # The choice exists only where the game has an own randomizer the mod's can replace
	return lacks.has(id) or lacks.has(NEEDS.get(id, ""))


## This game's own randomizer can be replaced by the mod's (OURS_OFFERED, and its record does not lack rnd_ours)
func ours_offered() -> bool:
	return not hides("rnd_ours") and not lacks.has("rnd_ours") and OURS_OFFERED.any(func(s): return scopes.has(s))


## Whether the screen lists the option's row. A lacked option stays visible, explained by its WHY text, except the randomizer's
## keys (one stand-in row, randomizer_stand_in) and an option with no reason, which stays hidden as before. In the player's own slot
## the pair's rules (ALONE_HIDDEN) are left out under one page note.
func is_listed(id: String) -> bool:
	if hides(id):
		return false
	if is_alone() and ALONE_HIDDEN.has(id):
		return false
	if HackCfg.KEYS.has(id):
		return hack_id() != "" # drawn in the slot editor's hack card, never as a generic row (live_entries leaves `custom` out)
	if is_hidden(id):
		if show_unsupported and not is_rnd(id) and (lacks.has(id) or lacks.has(NEEDS.get(id, ""))):
			return true # Greyed with its "Not supported by <game>" line (support_of)
		if is_rnd(id): # a game with its own randomizer: one stand-in row; but where the mod's can replace it, a key the mod still lacks
			return ours_offered() and why_text(scopes, id) != "" # is listed (while "ours" is on) with its own reason, not the stand-in's
		return why(id) != ""
	return true


# The stand-in row's entry: not an option (no value, never sent), only a name and the tag that explains
const STAND_IN := {"id": "randomizer", "label": "Randomizer", "name": "Randomizer", "section": "L", "stand_in": true}


## This game has its own randomizer, so the mod's rnd_* rows are replaced by one stand-in row (keyed on the section: any rnd_* key
## the game lacks counts, whichever lane adds it)
func randomizer_stand_in() -> bool:
	if hides("rnd_ours"):
		return false # the release does not offer the randomizer at all, not even the stand-in row
	for e in catalog:
		if e.live and is_rnd(e.id) and is_hidden(e.id) and why(e.id) != "":
			return true
	return false


## The option has a limit on this game: the whole option (lacked, unavailable) or at least one value
func is_limited(id: String) -> bool:
	if is_listed(id) and (is_hidden(id) or unavailable.has(id)):
		return true
	return not limited_values(id).is_empty()


func live_entries(page: String, owner := "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in catalog:
		if e.page == page and e.live and not e.get("custom", false) and (owner == "" or owner_of_entry(e) == owner) and is_listed(e.id):
			out.append(e)
	return out


## The sections of a page that have a live option, in SECTIONS order: [{id, title, entries}]
func sections_of(page: String, owner := "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var live := live_entries(page, owner)
	for s in SECTIONS:
		var in_it := live.filter(func(e): return e.get("section", "") == s[0])
		if s[0] == "L" and page == PAGE_COMMON and randomizer_stand_in() and owner != OWNER_PORTAL:
			in_it.insert(0, STAND_IN) # The game's own randomizer, one row where the mod's eleven are not offered
		if s[0] == "L" and page == PAGE_COMMON and ours_offered():
			var pos := in_it.find_custom(func(e): return e.id == "rnd_ours")
			if pos > 0:
				in_it.insert(0, in_it.pop_at(pos)) # The choice comes first, the game's own note after it
		if not in_it.is_empty():
			out.append({"id": s[0], "title": s[1], "entries": in_it})
	return out


## A number put on the entry's grid and inside [min, max]; a whole number (int) when the grid is whole
static func clamp_number(e: Dictionary, v: float) -> Variant:
	var lo: float = e.min
	var step: float = e.step
	var n := clampf(lo + roundf((v - lo) / step) * step, lo, e.max)
	# on_min / on_at (a number that is off at min and otherwise at least on_min, e.g. leash_tiles): a value between them is the
	# first step away from "off", which lands on on_at, the value proposed when the setting is switched on
	if e.has("on_min") and n > lo and n < e.on_min:
		n = e.get("on_at", e.on_min)
	if is_equal_approx(fmod(lo, 1.0), 0.0) and is_equal_approx(fmod(step, 1.0), 0.0):
		return roundi(n)
	return snappedf(n, 0.0001)


## True when v is a legal value of the entry: a bool, one of the choices, or a number inside [min, max]. A choice compares the type first
## : Godot's == stops the script on a String against a bool or an int, so a hand-edited cfg, sidecar or shared config with a wrong
## type ("free_mode": "yes") aborted the check instead of reading as not legal; a number still matches a number (JSON reads 2 as 2.0).
static func valid(e: Dictionary, v: Variant) -> bool:
	match kind_of(e):
		"choice":
			var num := v is int or v is float
			return e.values.any(func(pair): return (num and (pair[0] is int or pair[0] is float) or typeof(pair[0]) == typeof(v)) and pair[0] == v)
		"number":
			return (v is int or v is float) and not (v is float and (is_nan(v) or is_inf(v))) and v >= e.min and v <= e.max \
				and not (e.has("on_min") and v > e.min and v < e.on_min)
	return v is bool


## The cfg section of a slot
static func section_of(n: int) -> String:
	return SECTION_ALONE if n == 2 else SECTION


# ---- who owns a value, and where it is stored ------------------------------------------------------------------------------------

static func owner_of_entry(e: Dictionary) -> String:
	return e.get("owner", OWNER_SLOT)


func owner_of(id: String) -> String:
	return owner_of_entry(entry(id))


func is_portal_owned(id: String) -> bool:
	return owner_of(id) == OWNER_PORTAL


## The ids that belong to the slot (its record holds them) and the ids that belong to the portal ([personal] holds them), catalog order
func slot_ids() -> Array:
	return catalog.filter(func(e): return owner_of_entry(e) == OWNER_SLOT).map(func(e): return e.id)


func portal_ids() -> Array:
	return catalog.filter(func(e): return owner_of_entry(e) == OWNER_PORTAL).map(func(e): return e.id)


## The slot-owned values as a record keeps them (id -> value), what save_to hands the store
func slot_values() -> Dictionary:
	var out := {}
	for id in slot_ids():
		out[id] = values[id]
	return out


## True while the values belong to a player's own game (no pair): the bound slot's kind, else the old rule "slot 2 is alone"
func is_alone() -> bool:
	return kind == KIND_ALONE if kind != "" else slot == 2


# A stored value that is not legal for its entry is replaced by its default; a number is put on the entry's grid
func _clean(e: Dictionary, v: Variant) -> Variant:
	if not valid(e, v):
		return e.default
	return clamp_number(e, v) if kind_of(e) == "number" else v


## Unknown ids are ignored and a value that is not legal for its entry is replaced by its default (a hand-edited cfg). Bound to a slot
## (bind_slot) it reads that slot's record; unbound it reads the old cfg section of `slot`. The portal-owned values always come from [personal].
func load_from(cfg: ConfigFile) -> void:
	load_personal(cfg)
	if sha1 != "":
		_load_record(cfg)
	else:
		_load_legacy(cfg)


## [personal]; a device that has none yet takes the values slot 1's section holds (the own_* values move out of [settings])
func load_personal(cfg: ConfigFile) -> void:
	for e in catalog:
		if owner_of_entry(e) != OWNER_PORTAL:
			continue
		var v: Variant = cfg.get_value(SECTION_PERSONAL, e.id) if cfg.has_section_key(SECTION_PERSONAL, e.id) else cfg.get_value(SECTION, e.id, e.default)
		values[e.id] = _clean(e, v)
	screen_for = clean_whom(cfg.get_value(SECTION_PERSONAL, SCREEN_FOR, ""))


## The relay's name for a partner (16 hex digits), "?" for one it could not name; "" for anything else
static func clean_whom(v: Variant) -> String:
	return v if v is String and (v == "?" or (v.length() == 16 and v.is_valid_hex_number())) else ""


## The game says whom the screen is shared with ("" = nobody). True when it is news to be saved
func note_screen_for(v: Variant) -> bool:
	var whom := clean_whom(v)
	if values.get("own_screen") != true or whom == screen_for:
		return false
	screen_for = whom
	return true


func save_personal(cfg: ConfigFile) -> void:
	cfg.set_value(SECTION_PERSONAL, SCREEN_FOR, screen_for)
	for id in portal_ids():
		cfg.set_value(SECTION_PERSONAL, id, values[id])


# The device's view: the old sections, as older builds read them (the slot-owned part; the portal-owned part is load_personal's)
func _load_legacy(cfg: ConfigFile) -> void:
	var sec := section_of(slot)
	for e in catalog:
		if owner_of_entry(e) == OWNER_SLOT:
			values[e.id] = _clean(e, cfg.get_value(sec, e.id, e.default))
	cheats_activated = is_same(cfg.get_value(sec, "cheats_activated", false), true)
	var pr: Variant = cfg.get_value(sec, "preset", "")
	preset = pr if pr is String and RegEx.create_from_string("^[a-z_]{0,40}$").search(pr) != null else ""
	var pf: Variant = cfg.get_value(sec, "profile", "")
	profile = pf if pf is String and RegEx.create_from_string("^[a-z_]{0,40}$").search(pf) != null else ""
	var l: Variant = cfg.get_value(sec, "cheats_log", [])
	cheats_log = l if l is Array else []
	seed_random = values.get("rnd_seed", 0) == 0


# The bound slot's record into the values (an id the record lacks reads the catalog default; the record's copies of the portal-owned
# values, which a migrated record has, are ignored)
func _load_record(cfg: ConfigFile) -> void:
	var rec: Dictionary = store.get_slot(sha1, slot, cfg)
	if rec.is_empty():
		return
	kind = str(rec.get("kind", KIND_TOGETHER))
	var stored: Dictionary = rec.get("settings", {})
	for e in catalog:
		if owner_of_entry(e) == OWNER_SLOT:
			values[e.id] = _clean(e, stored.get(e.id, e.default))
	cheats_activated = rec.get("cheats_activated", false) == true
	var pr: Variant = rec.get("preset", "")
	preset = pr if pr is String and RegEx.create_from_string("^[a-z_]{0,40}$").search(pr) != null else ""
	var pf: Variant = rec.get("profile", "")
	profile = pf if pf is String and RegEx.create_from_string("^[a-z_]{0,40}$").search(pf) != null else ""
	var l: Variant = rec.get("cheats_log", [])
	cheats_log = l if l is Array else []
	seed_random = rec.get("seed_random", true) == true
	repaired = rec.get("repaired", false) == true
	_set_pair_only()


# PAIR_ONLY follows the slot's kind, not its number (the kind is fixed when the slot is created)
func _set_pair_only() -> void:
	for id in PAIR_ONLY:
		if is_alone():
			unavailable[id] = WHY["alone/%s" % id]
		else:
			unavailable.erase(id)


## Saves everything this object holds where it belongs: [personal] always; the bound slot's record when bound; else the old section of `slot`
## (what older builds did). A bound slot never writes [settings] / [settings_solo], so an older build keeps reading them as they were.
func save_to(cfg: ConfigFile) -> void:
	save_personal(cfg)
	if sha1 != "":
		_save_record(cfg)
		return
	var sec := section_of(slot)
	for id in values:
		cfg.set_value(sec, id, values[id])
	cfg.set_value(sec, "cheats_activated", cheats_activated)
	cfg.set_value(sec, "preset", preset)
	cfg.set_value(sec, "profile", profile)
	cfg.set_value(sec, "cheats_log", cheats_log)


func _save_record(cfg: ConfigFile) -> String:
	return store.update(sha1, slot, {"settings": slot_values(), "preset": preset, "profile": profile, "cheats_activated": cheats_activated,
		"cheats_log": cheats_log, "seed_random": seed_random}, cfg)


## The values become slot `n` of the game `sha` in `slot_store` (a SlotStore). What was held is saved where it belonged first. A slot
## with a record is read from it; a slot with none is created as a slot of `new_kind`, starting from what the device's view holds
## (the old section of slot 1 or 2, so a player who set the rules in Settings before "Play" keeps them; for a slot above 2 the values held), and
## from then on the record is the truth. Returns "" or the store's reason ("cannot_write", "bad_request", "slot_taken").
func bind_slot(slot_store: Variant, sha: String, n: int, new_kind: String, cfg: ConfigFile) -> String:
	if sha1 != "":
		unbind(cfg)
	else:
		save_to(cfg)
	if n < 1 or n > 6 or not (new_kind == KIND_TOGETHER or new_kind == KIND_ALONE):
		return "bad_request"
	slot = n
	if n <= 2:
		_load_legacy(cfg) # the device's template for this slot number (an untouched section reads the defaults)
	var rec: Dictionary = slot_store.get_slot(sha, n, cfg)
	if rec.is_empty():
		var made: Dictionary = slot_store.create(sha, new_kind, n, slot_values(), {"preset": preset, "profile": profile,
			"cheats_activated": cheats_activated, "cheats_log": cheats_log, "seed_random": seed_random}, cfg)
		if made.has("error"):
			return str(made.error)
	store = slot_store
	sha1 = sha
	kind = ""
	repaired = false
	_load_record(cfg)
	return ""


## Back to the device's view (the game ended): the bound slot is saved, then the old section of the slot number is read again, so the
## device's Settings never show or change a run's values
func unbind(cfg: ConfigFile) -> void:
	if sha1 == "":
		return
	save_to(cfg)
	store = null
	sha1 = ""
	kind = ""
	repaired = false
	slot = 2 if slot == 2 else 1 # the device's view has two sections, and a slot above 2 reads the pair's
	_load_legacy(cfg)
	_set_pair_only()


## Switches to a slot's settings: what is held is written to its own section first, then the other slot's are read. A slot that
## was never used reads the defaults. Returns true when the slot changed. (The device's view only; a game's slot is bind_slot.)
func use_slot(cfg: ConfigFile, n: int) -> bool:
	if sha1 != "" or n != 1 and n != 2 or n == slot:
		return false
	save_to(cfg)
	slot = n
	load_from(cfg)
	_set_pair_only()
	return true


## The options the own slot cannot offer, added to what the game's record already lacks
func with_slot_limits(base: Dictionary) -> Dictionary:
	var out := base.duplicate()
	if is_alone():
		for id in PAIR_ONLY:
			out[id] = WHY["alone/%s" % id]
	return out


## The pair's settings copied into the player's own section (the first "Play alone" that starts from the pair's game)
static func copy_together_to_alone(cfg: ConfigFile) -> void:
	for key in cfg.get_section_keys(SECTION) if cfg.has_section(SECTION) else PackedStringArray():
		cfg.set_value(SECTION_ALONE, key, cfg.get_value(SECTION, key))


# ---- what a game cannot take (the data of the greyed rows; the screen is in settings_screen.gd) -------------------------------------------------------

## Why a setting cannot be set on the selected game, for every live entry (the caller has set lacks, scopes, unavailable and game_name for the
## game, as main.gd does before it plays):
##   supported  false when the game's record lacks it (or the site it needs), the game cannot offer it (unavailable), the slot is alone and it needs a
##              pair, or it is the mod's randomizer choice on a game with no randomizer of its own
##   kind       "" | "lacks" | "needs" | "unavailable" | "alone" | "not_offered"
##   why        the game's own reason in the portal's language (WHY), "" when it has none
##   by         the game's name (game_name), for "Not supported by <by>"
##   template   NOT_SUPPORTED for "lacks" and "needs" (the row is greyed and says it), "" otherwise: the row's own `why` is the line
## Such a row stays visible and greyed in the slot's settings; what the game receives is unchanged (for_client).
func support_of(id: String) -> Dictionary:
	var out := {"supported": true, "kind": "", "why": "", "by": game_name, "template": ""}
	if entry(id).is_empty():
		return out
	var k := ""
	if lacks.has(id):
		k = "lacks"
	elif lacks.has(NEEDS.get(id, "")):
		k = "needs"
	elif is_alone() and PAIR_ONLY.has(id):
		k = "alone"
	elif unavailable.has(id):
		k = "unavailable"
	elif id == "rnd_ours" and not ours_offered():
		k = "not_offered"
	if k == "":
		return out
	out.supported = false
	out.kind = k
	out.why = why(id)
	if k == "lacks" or k == "needs":
		out.template = NOT_SUPPORTED
	return out


## support_of for every live entry: id -> the dictionary above
func support_table() -> Dictionary:
	var out := {}
	for e in catalog:
		if e.live and not e.get("custom", false):
			out[e.id] = support_of(e.id)
	return out


## The live ids this game cannot take
func unsupported_ids() -> Array:
	var out: Array = []
	for e in catalog:
		if e.live and not e.get("custom", false) and not support_of(e.id).supported:
			out.append(e.id)
	return out


# ---- repair of a migrated run that already started -----------------------------------------------------------------------------------

## Older builds shared [settings], so the record a migration made for a game that was already played holds whatever the device
## had at that moment; the run itself knows better: its save keeps the randomizer's configuration and the run record. The client
## reports them in its status line and the portal overwrites the record once.
##   report  { "started": bool (the randomizer is fixed: the game passed its starter), "rnd": { "rnd_wild": "total", ... } (the save's
##           configuration, the rnd_* keys and rnd_ours; a key left out is off), "hack": { ... } (the hack mode and what the run record reports of it) }
## Only a bound slot whose record was migrated or adopted and not repaired yet, and only for a run that started. Returns the ids it changed
## ([] when it did nothing). The bits the client has to send are in
func repair_from_run(report: Dictionary, cfg: ConfigFile) -> Array:
	var changed: Array = []
	if sha1 == "" or repaired or report.get("started", false) != true or not (report.get("rnd") is Dictionary):
		return changed
	var rec: Dictionary = store.get_slot(sha1, slot, cfg)
	var origin := str(rec.get("origin", ""))
	if rec.is_empty() or (origin != "migrated" and origin != "adopted") or rec.get("repaired", false) == true:
		repaired = true
		return changed
	var rnd: Dictionary = report.rnd
	var typed: Variant = values.get("rnd_seed", 0) # a seed the player typed before: the same number in the save keeps it typed
	for e in catalog:
		if owner_of_entry(e) != OWNER_SLOT or not (e.id.begins_with("rnd_") or e.has("pick")):
			continue
		var v: Variant = _clean(e, rnd[e.id]) if rnd.has(e.id) else e.default
		if values[e.id] != v:
			values[e.id] = v
			changed.append(e.id)
	seed_random = not (typed != 0 and values.get("rnd_seed", 0) == typed)
	# What fixed the run on a hack with a configuration of its own (run_hack): the slot's hack rows take the save's
	var run_hack: Dictionary = report.get("hack") if report.get("hack") is Dictionary else {}
	for id in ["hack_config", "hack_mode", "hack_rnd"]:
		var e := entry(id)
		if run_hack.has(id) and not e.is_empty() and values.has(id):
			var v: Variant = _clean(e, run_hack[id])
			if values[id] != v:
				values[id] = v
				changed.append(id)
	var patch := {"settings": slot_values(), "seed_random": seed_random, "repaired": true}
	if report.get("hack") is Dictionary and not report.hack.is_empty():
		var hack: Dictionary = rec.get("hack", {}).duplicate() if rec.get("hack") is Dictionary else {}
		hack.merge(report.hack, true)
		patch["hack"] = hack
	repaired = true
	store.update(sha1, slot, patch, cfg)
	return changed


## A guest's game slot keeps the host's rules, so the slot it joined with plays on as the pair's game (an empty one
## takes the host's whole configuration). The slot-owned values of `shared` (the status line's agreed values) replace the bound slot's; the
## device's own (portal) values and the own_* keys never travel. The changed ids; [] when unbound or alone. The caller saves (save_to).
func take_shared(shared: Dictionary) -> Array:
	var changed: Array = []
	if sha1 == "" or is_alone():
		return changed
	for k in shared:
		var id := str(k)
		var e := entry(id)
		if e.is_empty() or owner_of_entry(e) != OWNER_SLOT or id.begins_with("own_") or not values.has(id):
			continue
		var v: Variant = _clean(e, shared[k])
		if values[id] != v:
			values[id] = v
			changed.append(id)
	return changed


## The report in a status line (main.gd _on_status): status.settings.rnd_fixed / rnd_cfg and  status.settings.run_hack
## {digest, late, hack_config, hack_mode?, hack_rnd?}; {} while the client sends none
static func run_report_of(st: Dictionary) -> Dictionary:
	var sv: Variant = st.get("settings")
	if not (sv is Dictionary) or not (sv.get("rnd_cfg") is Dictionary):
		return {}
	var out := {"started": sv.get("rnd_fixed", false) == true, "rnd": sv.rnd_cfg}
	if sv.get("run_hack") is Dictionary:
		out["hack"] = sv.run_hack
	return out


# ---- the hack's own configuration (hack_cfg.gd) --------------------------------------------------------------------------------------

## The record id of the selected game when it is a hack with a configuration of its own (rr41), else ""
func hack_id() -> String:
	return HackCfg.id_of_scopes(scopes)


## true when the slot is on "hack configuration" on such a game
func hack_config_on() -> bool:
	return hack_id() != "" and values.get("hack_config", "portal") == HackCfg.CONFIG_HACK


## The hack decides this key (it is greyed, and the game plays its default): hack configuration on, and the key is in the hack's owned list
func is_owned(id: String) -> bool:
	return hack_config_on() and id != "hack_config" and HackCfg.owns(hack_id(), id)


## The option that leaves this one without effect, or "": "Opponent AI" away from the original replaces the opponent level, Custom's
## kinds of trainer and Extreme+ (lua/lib/tweaks.lua ai_value). `v` is the value of trainer_ai in force.
func silenced_by(id: String, v: Variant) -> String:
	if id != "ai_level" and id != "ai_plus" and not id.begins_with("ai_cat_"):
		return ""
	return "trainer_ai" if v != "original" and not is_owned("trainer_ai") and not lacks.has("trainer_ai") else ""


## The line under a greyed row: "Set by <hack>: <reason>"
func owned_text(id: String) -> String:
	var code := HackCfg.owned_code(hack_id(), id)
	if code == "":
		return ""
	return "%s %s" % [Lang.t("Set by %s.") % game_name, HackCfg.reason_text(code)]


## The rule keys hack configuration hands to this game's hack (catalog order, hack_mode and hack_rnd included)
func owned_ids() -> Array:
	var h := hack_id()
	if h == "":
		return []
	return HackCfg.owned(h, catalog.filter(func(e): return e.group == "rules").map(func(e): return e.id))


## Who decides (see the header): true for a setting of the pair
func is_shared(id: String) -> bool:
	return entry(id).get("shared", false)


## Short names for the request lines: "Capture with two wild Pokémon", and a value as "Free" / "One" / "On"
func title(id: String) -> String:
	var e := entry(id)
	return Lang.t(e.get("name", e.get("label", id)))


func value_text(id: String, v: Variant) -> String:
	var e := entry(id)
	if kind_of(e) == "number" and (v is int or v is float):
		if e.has("zero") and v == 0:
			return Lang.t(e.zero)
		if e.has("pick"):
			return SpeciesNames.title(rom_file, rom_game, int(v))
		return "%s%s%s" % [e.get("prefix", ""), _num_text(v), Lang.t(e.get("unit", ""))]
	for pair in e.get("values", []):
		if pair[0] == v:
			return Lang.t(str(pair[1])).split(":")[0].split(" (")[0]
	return Lang.t("On") if v == true else (Lang.t("Off") if v == false else str(v))


# 1.5, 1 (not "1.0000"), 30
static func _num_text(v: Variant) -> String:
	var t := str(v) if v is int else String.num(v, 4)
	return t.rstrip("0").trim_suffix(".") if t.contains(".") else t


## "Story: from Together to Individual": a request, current value to the one asked
func request_text(id: String, current: Variant, asked: Variant) -> String:
	return Lang.t("%s: from %s to %s") % [title(id), value_text(id, current), value_text(id, asked)]


## NIGHT-avisos: a request that lists several rules (a profile applied mid-game): one text, accepted or refused as a whole
func request_batch_text(items: Array, shared: Dictionary) -> String:
	var lines := PackedStringArray()
	for it in items:
		var k := str(it.get("k", ""))
		lines.append("- " + request_text(k, shared.get(k), it.get("v")))
	return Lang.t("Your partner asks to change %d rules together:") % items.size() + "\n" + "\n".join(lines)


## True when the typed text is exactly the phrase (no trimming, no case folding: that is the point of typing it).
static func phrase_ok(text: String) -> bool:
	return text == CHEAT_PHRASE or text == cheat_phrase()


## The phrase in the portal's language (the English one is always accepted too)
static func cheat_phrase() -> String:
	return Lang.t(CHEAT_PHRASE)


## A line of the cheat log as stored (English, permanent) in the portal's language
static func log_text(what: String) -> String:
	if what == "cheat mode enabled":
		return Lang.t(what)
	if what.ends_with(" on"):
		return Lang.t("%s on") % Lang.t(what.trim_suffix(" on"))
	return what


func activate_cheats(now: String) -> void:
	cheats_activated = true
	cheats_log.append({"at": now, "what": "cheat mode enabled"})


func set_value(id: String, v: Variant, now: String) -> void:
	if id == "own_screen" and values.get(id) != v:
		screen_for = "" # chosen anew: for the partner who is there now (the game says who)
	values[id] = v
	if id == "rnd_seed":
		seed_random = v == 0 # a typed seed is the player's own; 0 is "random from the room" (slot_store.gd reset puts it back)
	var e := entry(id)
	if e.get("flags_save", false) and v == true and cheats_activated:
		cheats_log.append({"at": now, "what": "%s on" % e.label})


## {rules: {...}, options: {...}} ready for Portal.rules_call / Portal.options_call. Cheats go out only after activation.
func for_client() -> Dictionary:
	var rules := {}
	var options := {"convenience": {}, "cheats": {}, "free_mode": false}
	for e in catalog:
		var v: Variant = values[e.id]
		if is_alone() and PAIR_ONLY.has(e.id):
			v = e.default # alone there is no pair to link
		if unavailable.has(e.id):
			v = e.default # A row the game shows switched off reads as its default in the screen, so it goes out as that too
		if is_owned(e.id):
			v = e.default # Under hack configuration the hack decides this one; the rules say so as well (rules.lua merge), the default is what the client keeps
		if is_hidden(e.id):
			v = HIDDEN_AS.get(e.id, e.default) # An option this game's record lacks is hidden, so a value stored while playing another game must not go out
		elif e.id == "hack_mode" and v != HackCfg.MODE_ASK and not HackCfg.modes(hack_id()).any(func(m): return m[0] == v):
			v = HackCfg.MODE_ASK # A mode this game lacks; the client would refuse it, the hack card shows "Ask in the game"
		elif e.id == "hack_rnd" and v is int and v >= 0 and not HackCfg.rnd_mask_ok(hack_id(), v):
			v = -1 # Switches this hack's question cannot leave (a bit past its list, both of an exclusive pair): the hack asks, as the client would
		v = level_gets(e.id, v) # a limited opponent level goes out as the level the game plays
		match e.group:
			"rules":
				if e.live:
					rules[e.id] = v
			"convenience":
				options.convenience[e.id] = v
			"cheats":
				if cheats_activated:
					options.cheats[e.id] = v
			"root":
				options[e.id] = v
	return {"rules": rules, "options": options}
