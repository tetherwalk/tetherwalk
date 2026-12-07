# SPDX-License-Identifier: GPL-3.0-or-later

## The public release's scope: what the portal OFFERS. Nothing here deletes anything: every record,
## port, data folder and option stays in the code, the bench and the settings catalog, and a maintainer may re-enable a game or a feature by
## adding it to a list below (an author who changes their mind, a feature that earns its place).
## 
##   ROMS_OFFERED     "<game code>:<revision>" of the original dumps the portal accepts: all 17 records of rom_library.gd's SUPPORTED
##                    after a bench of the 15 translated dumps and the portal in French, German and Italian): Emerald and FireRed in English, Spanish, French, German and Italian, LeafGreen the
##                    same, plus FireRed rev 1 and LeafGreen rev 1. The portal marks French, German and Italian as machine translations.
##                    What a dump lacks comes from its record in lua/data/roms.lua (per-dump decisions): every translation of Emerald
##                    (BPES, BPEF, BPED, BPEI) lacks ai_plus, so Extreme+ is not listed for it; every FireRed and LeafGreen dump except
##                    English FireRed rev 0 (BPRE:0) lacks ai_plus and both_bikes (BPRS, BPRF, BPRD, BPRI, BPRE:1, BPGE:0/1, BPGS, BPGF,
##                    BPGD, BPGI), so neither Extreme+ nor the bike switch is listed for them. English Emerald (BPEE:0) is a Beta-label game, not an experimental one. The bench pins which dumps the record accepts; an id missing
##                    from this list is recognised but not offered.
##   HACKS_OFFERED    ids (rom_hacks.gd) of the ROM hacks the portal accepts a patch for. Hacks the project does not support are hidden here and are `playable: false`.
##   ONLINE_ROOMS_OFFERED  the online room entry of the lobby and the in-game menu (main.gd `online_rooms`); off, the one way in is Play locally.
##   OPTIONS_HIDDEN   settings the portal does not list and sends as their defaults (ai_plus would go out off, settings.gd HIDDEN_AS);
##                    the mod's own randomizer (every rnd_* key) is hidden on a ROM hack through RND_HIDDEN_ON_HACKS (shown on the
##                    original Emerald, FireRed and LeafGreen, where it is automated end to end), see hides_option. Extreme+ is offered, marked Experimental, in pair battles only, on English Emerald and FireRed
##                    (every other game's record lacks it).
## 
##   THREE_PLAYERS_OFFERED  the third seat on one window.
##   REPORT_BUNDLE_OFFERED  the report zip with saves.
## 
## Pokélink themes are off until the player turns them on (obs_prefs.gd); the release's OBS page offers that switch (POKELINK_OFFERED).
## a private test (run by check.sh) reads this file, lua/data/roms.lua, rom_library.gd, rom_hacks.gd and the export rules, and fails
## when a hidden game is offered or a game kept out of the release reaches the public export.
extends RefCounted

const ROMS_OFFERED := ["BPED:0", "BPEE:0", "BPEF:0", "BPEI:0", "BPES:0", "BPGD:0", "BPGE:0", "BPGE:1", "BPGF:0", "BPGI:0", "BPGS:0", "BPRD:0", "BPRE:0", "BPRE:1", "BPRF:0", "BPRI:0", "BPRS:0"]
const HACKS_OFFERED := ["rr41"]
const OPTIONS_HIDDEN := [] # Extreme+ is offered (experimental, pair battles only); an id here is listed nowhere and sent as its default
const RND_HIDDEN_ON_HACKS := true # the mod's own randomizer: every rnd_* key, rnd_ours included, is hidden on a ROM hack (Radical Red has its own); the original games show it
const POKELINK_OFFERED := true
const THREE_PLAYERS_OFFERED := true # three players on one shared window (the third seat of the Two players panel and of Settings), shown with the Experimental label;-12-04
const REPORT_BUNDLE_OFFERED := false # the report zip with saves (report_bundle.gd: Send the report, Restore a report, Import a save, Undo the last restore) is not in the UI of this release; the crash-report area keeps only the public text report (report_public.gd: shown, then copied). The code stays;-12-04
const ONLINE_ROOMS_OFFERED := false # the online room entry (Create a room, the code and Join): the release plays locally, the save slot decides the mode. Read as a constant: `active` is the bench's switch and does not turn the entry on

# Voice chat in a Local game across two devices on one Wi-Fi or hotspot: offered, marked Experimental, off until the
# player turns it on. Two windows on one computer never have it. The online rooms stay hidden; this is the only way voice shows in this release.
const VOICE_LAN_OFFERED := true

# The bench and the UI checks of the hidden games run with this off (static var: set it back to true when done).
static var active := true


## True for a record of rom_library.gd's SUPPORTED the portal offers.
static func rom_offered(rec: Dictionary) -> bool:
	return not active or ROMS_OFFERED.has("%s:%d" % [rec.get("code", ""), int(rec.get("revision", 0))])


## `list` (rom_library.gd's SUPPORTED) without the records the release hides.
static func roms(list: Array) -> Array:
	return list.filter(func(r): return rom_offered(r))


## True for a record of rom_hacks.gd's HACKS the portal offers (a hack the release hides is refused by name, as a blocked one).
static func hack_offered(rec: Dictionary) -> bool:
	return not active or HACKS_OFFERED.has(str(rec.get("id", "")))


## `on_hack`: the selected game is a ROM hack (settings.gd on_hack); the per-game rule for the randomizer.
static func hides_option(id: String, on_hack := false) -> bool:
	if not active:
		return false
	return OPTIONS_HIDDEN.has(id) or (RND_HIDDEN_ON_HACKS and on_hack and id.begins_with("rnd_"))


## Three players in one window: offered, marked Experimental (ui.gd experimental_tag). `active` false (the bench) offers everything too.
static func three_players_offered() -> bool:
	return THREE_PLAYERS_OFFERED or not active


## The report zip with saves. False in this release: the About page lists no button that builds, sends or restores one.
static func report_bundle_offered() -> bool:
	return REPORT_BUNDLE_OFFERED or not active


## Voice in a Local game across two devices (Wi-Fi or hotspot).
static func voice_lan_offered() -> bool:
	return VOICE_LAN_OFFERED or not active


## The Voice section's Experimental mark applies where voice is offered only because of the Wi-Fi rule (online rooms hidden)
static func voice_lan_experimental() -> bool:
	return VOICE_LAN_OFFERED and not ONLINE_ROOMS_OFFERED


static func pokelink_offered() -> bool:
	return POKELINK_OFFERED or not active
