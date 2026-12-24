# SPDX-License-Identifier: GPL-3.0-or-later

## Where every option belongs: id -> {category, level, keywords} for every id of every catalog (the save-file rules of settings.gd and
## this device's own preferences: touch, controller, partner indicator, overlays, extras, sound, streamer panel, OBS view, [ui]).
## It exists so the settings tree never has to touch settings.gd or the meaning of a
## catalog. Category is one of CATEGORIES; level is basic or advanced (each level includes the ones below it).
## 
## Keys: a rule keeps its bare id ("exp_mult"); every other source is namespaced by its prefix in SOURCES ("touch/deadzone",
## "pad/deadzone"), because two catalogs may use the same id. check_reach.gd fails when a catalog id has no entry here or an entry
## here has no id in any catalog.
extends RefCounted

const Settings := preload("res://settings.gd")
const TouchPrefs := preload("res://touch_prefs.gd")
const Gamepad := preload("res://gamepad.gd")
const PartnerPrefs := preload("res://partner_prefs.gd")
const OverlayPrefs := preload("res://overlay_prefs.gd")
const ExtrasPrefs := preload("res://extras_prefs.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const StreamPrefs := preload("res://stream_prefs.gd")
const ObsPrefs := preload("res://obs_prefs.gd")
const VideoPrefs := preload("res://video_prefs.gd")
const AudioPrefs := preload("res://audio_prefs.gd")

const CATEGORIES: Array[String] = ["Rules", "My game", "General", "Controls", "Picture and sound", "On screen", "Accessibility", "Streaming", "Network", "Help and about"]
const LEVELS: Array[String] = ["basic", "advanced"]

# The [ui] preferences of ui_prefs.gd (they have no catalog: the rows that edit them are built by hand)
const UI_IDS: Array[String] = ["theme", "contrast", "text_scale", "density", "style", "date_format", "reduce_motion", "background", "toast_secs", "settings_level",
	"confirm_quit", "clipboard_code", "default_profile", "achievement_toasts", "hide_codes"]

const META := {
	"capture": {"category": "Rules", "level": "basic", "keywords": "catch ball pokeball"},
	"exp": {"category": "Rules", "level": "basic", "keywords": "experience split share"},
	"legendaries": {"category": "Rules", "level": "advanced", "keywords": ""},
	"siblings": {"category": "Rules", "level": "advanced", "keywords": ""},
	"free_mode": {"category": "Rules", "level": "advanced", "keywords": ""},
	"dialogue": {"category": "Rules", "level": "advanced", "keywords": ""},
	"answer_conflict": {"category": "Rules", "level": "advanced", "keywords": ""},
	"story_follow": {"category": "Rules", "level": "basic", "keywords": "story together partner follow"},
	"friendly_fire": {"category": "Rules", "level": "advanced", "keywords": "damage partner ally"},
	"per_player": {"category": "Rules", "level": "advanced", "keywords": ""},
	"last_mon_turns": {"category": "Rules", "level": "advanced", "keywords": ""},
	"items": {"category": "Rules", "level": "advanced", "keywords": ""},
	"pair_flee": {"category": "Rules", "level": "advanced", "keywords": ""},
	"together_tiles": {"category": "Rules", "level": "advanced", "keywords": "distance radius near"},
	"leash_tiles": {"category": "Rules", "level": "advanced", "keywords": "tether leash distance away partner range"},
	"leash_shape": {"category": "Rules", "level": "advanced", "keywords": "tether leash distance away partner range box radius screen one view"},
	"prize_split": {"category": "Rules", "level": "advanced", "keywords": ""},
	"wild_pairs": {"category": "Rules", "level": "advanced", "keywords": ""},
	"shiny": {"category": "Rules", "level": "advanced", "keywords": "shiny odds"},
	"encounter_rate": {"category": "Rules", "level": "advanced", "keywords": "wild grass rate"},
	"wild_even": {"category": "Rules", "level": "advanced", "keywords": ""},
	"catch_mult": {"category": "Rules", "level": "advanced", "keywords": ""},
	"catch_min": {"category": "Rules", "level": "advanced", "keywords": "catch legendary easier minimum"},
	"wild_level": {"category": "Rules", "level": "advanced", "keywords": ""},
	"exp_share": {"category": "Rules", "level": "basic", "keywords": "experience share split"},
	"exp_mult": {"category": "Rules", "level": "advanced", "keywords": "experience rate multiplier"},
	"level_cap": {"category": "Rules", "level": "basic", "keywords": "cap limit grind"},
	"level_cap_margin": {"category": "Rules", "level": "advanced", "keywords": ""},
	"level_cap_effect": {"category": "Rules", "level": "advanced", "keywords": ""},
	"exp_pair": {"category": "Rules", "level": "advanced", "keywords": ""},
	"exp_p1": {"category": "Rules", "level": "advanced", "keywords": ""},
	"exp_p2": {"category": "Rules", "level": "advanced", "keywords": ""},
	"evs": {"category": "Rules", "level": "advanced", "keywords": ""},
	"trade_evo": {"category": "Rules", "level": "advanced", "keywords": ""},
	"traded_bonus": {"category": "Rules", "level": "advanced", "keywords": ""},
	"money_mult": {"category": "Rules", "level": "advanced", "keywords": "money rate multiplier"},
	"money_loss": {"category": "Rules", "level": "advanced", "keywords": ""},
	"shop_price": {"category": "Rules", "level": "advanced", "keywords": ""},
	"seen": {"category": "Rules", "level": "advanced", "keywords": ""},
	"wild_scaled": {"category": "Rules", "level": "advanced", "keywords": ""},
	"tm_reusable": {"category": "Rules", "level": "advanced", "keywords": "tm move"},
	"hm_forget": {"category": "Rules", "level": "advanced", "keywords": "hm move field"},
	"hm_bag": {"category": "Rules", "level": "advanced", "keywords": "hm move field"},
	"both_bikes": {"category": "Rules", "level": "advanced", "keywords": ""},
	"trades": {"category": "Rules", "level": "advanced", "keywords": ""},
	"held_restore": {"category": "Rules", "level": "advanced", "keywords": ""},
	"national_dex": {"category": "Rules", "level": "advanced", "keywords": ""},
	"trainer_level": {"category": "Rules", "level": "advanced", "keywords": ""},
	"level_scale": {"category": "Rules", "level": "advanced", "keywords": ""},
	"trainer_ai": {"category": "Rules", "level": "basic", "keywords": "difficulty smart enemy"},
	"battle_style": {"category": "Rules", "level": "advanced", "keywords": ""},
	"clause_ohko": {"category": "Rules", "level": "advanced", "keywords": "clause rule battle"},
	"clause_evasion": {"category": "Rules", "level": "advanced", "keywords": "clause rule battle"},
	"ai_level": {"category": "Rules", "level": "advanced", "keywords": "difficulty smart enemy"},
	"ai_cat_route": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_cat_gym": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_cat_leader": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_cat_rival": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_cat_evil": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_cat_elite": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_cat_post": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_pair": {"category": "Rules", "level": "advanced", "keywords": ""},
	"ai_plus": {"category": "Rules", "level": "advanced", "keywords": ""},
	"own_indoors": {"category": "My game", "level": "advanced", "keywords": "run indoors"},
	"own_text_speed": {"category": "My game", "level": "basic", "keywords": "text speed dialogue"},
	"own_text_auto": {"category": "My game", "level": "advanced", "keywords": "auto text dialogue"},
	"own_battle_anim": {"category": "My game", "level": "basic", "keywords": "battle animation"},
	"own_autorun": {"category": "My game", "level": "advanced", "keywords": "run shoes"},
	"own_repel_renew": {"category": "My game", "level": "advanced", "keywords": "repel again"},
	"own_watchable": {"category": "My game", "level": "basic", "keywords": "watch spectate battle partner privacy"},
	"own_achievements": {"category": "My game", "level": "basic", "keywords": "achievements trophies"},
	"egg_hatch": {"category": "Rules", "level": "advanced", "keywords": "egg hatch breeding"},
	"egg_rate": {"category": "Rules", "level": "advanced", "keywords": "egg hatch breeding"},
	"safari_steps": {"category": "Rules", "level": "advanced", "keywords": "safari zone"},
	"safari_balls": {"category": "Rules", "level": "advanced", "keywords": "safari zone"},
	"permadeath": {"category": "Rules", "level": "basic", "keywords": "nuzlocke death faint"},
	"first_encounter": {"category": "Rules", "level": "basic", "keywords": "nuzlocke first area"},
	"dupes_clause": {"category": "Rules", "level": "basic", "keywords": "nuzlocke duplicate"},
	"shiny_clause": {"category": "Rules", "level": "advanced", "keywords": ""},
	"nickname": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke name"},
	"wipe": {"category": "Rules", "level": "advanced", "keywords": ""},
	"soul_link": {"category": "Rules", "level": "advanced", "keywords": ""},
	"mono_p1": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke monotype"},
	"mono_p2": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke monotype"},
	"species_clause": {"category": "Rules", "level": "advanced", "keywords": ""},
	"centers": {"category": "Rules", "level": "advanced", "keywords": "pokemon center heal"},
	"centers_max": {"category": "Rules", "level": "advanced", "keywords": "pokemon center heal"},
	"gifts_count": {"category": "Rules", "level": "advanced", "keywords": ""},
	"unique_type": {"category": "Rules", "level": "advanced", "keywords": ""},
	"lives": {"category": "Rules", "level": "advanced", "keywords": "lives hearts nuzlocke"},
	"lives_badge": {"category": "Rules", "level": "advanced", "keywords": "lives hearts nuzlocke"},
	"rnd_wild": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_starters": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_trainers": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_abilities": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_types": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_moves": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_tms": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_evos": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_stats": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_items": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_seed": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_wild_style": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_legend": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_leaders": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_held": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_start_moves": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_ban_moves": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_metronome": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_evo_type": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_evo_stages": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_evo_change": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_trades": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_tm_moves": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_statics": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_shops": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_evolved": {"category": "Rules", "level": "advanced", "keywords": "randomizer trainers evolve harder"},
	"rnd_ours": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"hack_config": {"category": "Rules", "level": "advanced", "keywords": "rom hack patch"},
	"hack_mode": {"category": "Rules", "level": "advanced", "keywords": "rom hack patch"},
	"hack_rnd": {"category": "Rules", "level": "advanced", "keywords": "rom hack random"},
	"repel": {"category": "Rules", "level": "advanced", "keywords": "repel convenience"},
	"heal": {"category": "Rules", "level": "advanced", "keywords": "heal convenience"},
	"pc": {"category": "Rules", "level": "advanced", "keywords": "pc box convenience"},
	"candies": {"category": "Rules", "level": "advanced", "keywords": "rare candy convenience"},
	"rare_candies": {"category": "Rules", "level": "advanced", "keywords": "cheat candy"},
	"money": {"category": "Rules", "level": "advanced", "keywords": "cheat money"},
	"flee": {"category": "Rules", "level": "advanced", "keywords": "cheat run away"},
	"touch/kind": {"category": "Controls", "level": "basic", "keywords": "touch screen buttons"},
	"touch/floating": {"category": "Controls", "level": "advanced", "keywords": "touch screen buttons"},
	"touch/deadzone": {"category": "Controls", "level": "advanced", "keywords": "touch screen buttons"},
	"touch/diagonals": {"category": "Controls", "level": "advanced", "keywords": "touch screen buttons"},
	"touch/style": {"category": "Controls", "level": "advanced", "keywords": "touch screen buttons"},
	"touch/opacity": {"category": "Controls", "level": "basic", "keywords": "touch screen buttons"},
	"touch/color": {"category": "Controls", "level": "advanced", "keywords": "touch screen buttons"},
	"touch/scale": {"category": "Controls", "level": "basic", "keywords": "touch screen buttons"},
	"touch/haptic": {"category": "Accessibility", "level": "basic", "keywords": "vibration haptic"},
	"touch/menu_double_tap": {"category": "Controls", "level": "advanced", "keywords": "touch screen buttons"},
	"touch/menu_back": {"category": "Controls", "level": "advanced", "keywords": "touch screen buttons"},
	"touch/menu_handle": {"category": "Controls", "level": "advanced", "keywords": "menu handle"},
	"pad/layout": {"category": "Controls", "level": "basic", "keywords": "controller gamepad"},
	"pad/hide_touch": {"category": "Controls", "level": "advanced", "keywords": "controller gamepad"},
	"pad/deadzone": {"category": "Controls", "level": "advanced", "keywords": "controller stick dead zone"},
	"partner/show": {"category": "On screen", "level": "basic", "keywords": "partner indicator pill"},
	"partner/arrow": {"category": "On screen", "level": "advanced", "keywords": "partner indicator pill"},
	"partner/zone": {"category": "On screen", "level": "advanced", "keywords": "partner indicator pill"},
	"overlay/style": {"category": "On screen", "level": "basic", "keywords": "overlay band toast"},
	"overlay/palette": {"category": "On screen", "level": "advanced", "keywords": "overlay band toast"},
	"overlay/size": {"category": "On screen", "level": "advanced", "keywords": "overlay band toast"},
	"overlay/opacity": {"category": "On screen", "level": "advanced", "keywords": "overlay band toast"},
	"overlay/pos_invite": {"category": "On screen", "level": "advanced", "keywords": "overlay band toast"},
	"overlay/pos_notice": {"category": "On screen", "level": "advanced", "keywords": "overlay band toast"},
	"overlay/pos_hint": {"category": "On screen", "level": "advanced", "keywords": "overlay band toast"},
	"overlay/invite_secs": {"category": "On screen", "level": "advanced", "keywords": "seconds duration time"},
	"overlay/notice_secs": {"category": "On screen", "level": "advanced", "keywords": "seconds duration time"},
	"overlay/hint_secs": {"category": "On screen", "level": "advanced", "keywords": "seconds duration time"},
	"overlay/show_band": {"category": "On screen", "level": "advanced", "keywords": "overlay band toast"},
	"overlay/band_room": {"category": "On screen", "level": "advanced", "keywords": "overlay band toast"},
	"overlay/show_hint": {"category": "On screen", "level": "advanced", "keywords": "overlay band toast"},
	"overlay/game_box": {"category": "On screen", "level": "advanced", "keywords": "overlay band toast"},
	"extras/progress": {"category": "On screen", "level": "advanced", "keywords": "extras progress hp"},
	"extras/party_hp": {"category": "On screen", "level": "advanced", "keywords": "extras progress hp"},
	"extras/stats": {"category": "On screen", "level": "advanced", "keywords": "extras progress hp"},
	"extras/signals": {"category": "On screen", "level": "advanced", "keywords": "extras progress hp"},
	"extras/alerts": {"category": "On screen", "level": "advanced", "keywords": "extras progress hp"},
	"extras/fast_forward": {"category": "On screen", "level": "advanced", "keywords": "extras progress hp"},
	"sound/device": {"category": "Picture and sound", "level": "advanced", "keywords": "audio sound"},
	"sound/mute": {"category": "Picture and sound", "level": "basic", "keywords": "mute silent"},
	"sound/volume": {"category": "Picture and sound", "level": "basic", "keywords": "volume loud"},
	"sound/volume_game": {"category": "Picture and sound", "level": "basic", "keywords": "volume loud game"},
	"sound/volume_ui": {"category": "Picture and sound", "level": "basic", "keywords": "volume loud interface alerts menu"},
	"sound/volume_voice": {"category": "Picture and sound", "level": "basic", "keywords": "volume loud voice chat partner"},
	"sound/fullscreen": {"category": "Picture and sound", "level": "basic", "keywords": "fullscreen window"},
	"stream/on": {"category": "On screen", "level": "advanced", "keywords": "stream panel"},
	"stream/side": {"category": "On screen", "level": "advanced", "keywords": "stream panel"},
	"stream/form": {"category": "On screen", "level": "advanced", "keywords": "stream panel"},
	"stream/title": {"category": "On screen", "level": "advanced", "keywords": "stream text caption"},
	"stream/plate": {"category": "On screen", "level": "advanced", "keywords": "stream text caption"},
	"stream/cta": {"category": "On screen", "level": "advanced", "keywords": "stream text caption"},
	"obs/skin": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/style": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/palette": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/scale": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/theme": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/tone": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/look": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/pxtext": {"category": "Streaming", "level": "advanced", "keywords": "obs pixel colour"},
	"obs/pxborder": {"category": "Streaming", "level": "advanced", "keywords": "obs pixel colour"},
	"obs/pxfg": {"category": "Streaming", "level": "advanced", "keywords": "obs pixel colour"},
	"obs/pxshadow": {"category": "Streaming", "level": "advanced", "keywords": "obs pixel colour"},
	"obs/pxbg": {"category": "Streaming", "level": "advanced", "keywords": "obs pixel colour"},
	"obs/pxedge": {"category": "Streaming", "level": "advanced", "keywords": "obs pixel colour"},
	"obs/transparent": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/layout": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/slots": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/slot": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/hero": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/vertical": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/badges": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/grave": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/lives": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/screen": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/mirror": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/cam": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/frame": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/title": {"category": "Streaming", "level": "advanced", "keywords": "obs text caption"},
	"obs/name": {"category": "Streaming", "level": "advanced", "keywords": "obs text caption"},
	"obs/name2": {"category": "Streaming", "level": "advanced", "keywords": "obs text caption"},
	"obs/cta": {"category": "Streaming", "level": "advanced", "keywords": "obs text caption"},
	"obs/side": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/f_nick": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/f_level": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/f_hp": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/f_status": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/f_area": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/pn_progress": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/pn_leaders": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/pn_lives": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/pn_party": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/pn_links": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/pn_grave": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/show_room": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/show_names": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/show_achievement": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"touch/haptic_ms": {"category": "Controls", "level": "advanced", "keywords": "vibration haptic length"},
	"pad/menu_hold_s": {"category": "Controls", "level": "advanced", "keywords": "controller menu hold seconds"},
	"pad/listen_s": {"category": "Controls", "level": "advanced", "keywords": "controller assign wait seconds"},
	"pad/axis_on": {"category": "Controls", "level": "advanced", "keywords": "controller stick threshold"},
	"pad/axis_assign": {"category": "Controls", "level": "advanced", "keywords": "controller trigger stick assign threshold"},
	"video/scale": {"category": "Picture and sound", "level": "basic", "keywords": "picture size integer fit pixel"},
	"video/filter": {"category": "Picture and sound", "level": "advanced", "keywords": "picture sharp smooth filter pixel"},
	"video/screen_filter": {"category": "Picture and sound", "level": "basic", "keywords": "picture screen filter shader lcd grid scanlines color retro"},
	"video/filter_strength": {"category": "Picture and sound", "level": "advanced", "keywords": "picture screen filter strength"},
	"video/position": {"category": "Picture and sound", "level": "advanced", "keywords": "picture top centre position"},
	"video/keep_screen_on": {"category": "Picture and sound", "level": "advanced", "keywords": "screen sleep awake"},
	"video/clips": {"category": "Picture and sound", "level": "advanced", "keywords": "clip gif record save last seconds memory"},
	"audio/mute_background": {"category": "Picture and sound", "level": "advanced", "keywords": "sound mute background focus"},
	"audio/mute_fast": {"category": "Picture and sound", "level": "advanced", "keywords": "sound mute fast forward speed"},
	"final_duel": {"category": "Rules", "level": "advanced", "keywords": "champion duel league"},
	"final_duel_first_double": {"category": "Rules", "level": "advanced", "keywords": "champion duel double league"},
	"conv_heal_cooldown": {"category": "Rules", "level": "advanced", "keywords": "heal healing seconds cooldown"},
	"ui/confirm_quit": {"category": "General", "level": "advanced", "keywords": "quit leave ask confirm"},
	"ui/clipboard_code": {"category": "Network", "level": "advanced", "keywords": "room code clipboard paste join"},
	"ui/default_profile": {"category": "Rules", "level": "advanced", "keywords": "profile starting settings new game"},
	"ui/achievement_toasts": {"category": "My game", "level": "advanced", "keywords": "achievement notice toast"},
	"ui/theme": {"category": "General", "level": "basic", "keywords": "dark light system colour"},
	"ui/contrast": {"category": "General", "level": "advanced", "keywords": "high contrast accessibility"},
	"ui/text_scale": {"category": "General", "level": "basic", "keywords": "text size font bigger"},
	"ui/density": {"category": "General", "level": "advanced", "keywords": "compact spacing"},
	"ui/style": {"category": "General", "level": "advanced", "keywords": "pixel font typeface modern full style"},
	"ui/hide_codes": {"category": "Streaming", "level": "basic", "keywords": "stream privacy room code qr address wifi password"},
	"ui/date_format": {"category": "General", "level": "advanced", "keywords": "date iso"},
	"ui/reduce_motion": {"category": "Accessibility", "level": "basic", "keywords": "animation motion"},
	"ui/background": {"category": "Accessibility", "level": "basic", "keywords": "animation motion pixel picture still"},
	"ui/toast_secs": {"category": "Accessibility", "level": "advanced", "keywords": "notification seconds duration"},
	"ui/settings_level": {"category": "General", "level": "basic", "keywords": "basic advanced level"},
}


## Every catalog with the prefix its ids carry in META ("" for the rules)
static func sources() -> Array:
	return [
		["", Settings.CATALOG],
		["touch/", TouchPrefs.CATALOG],
		["pad/", Gamepad.CATALOG],
		["partner/", PartnerPrefs.CATALOG],
		["overlay/", OverlayPrefs.CATALOG],
		["extras/", ExtrasPrefs.CATALOG],
		["sound/", SoundPrefs.catalog()],
		["stream/", StreamPrefs.CATALOG],
		["obs/", ObsPrefs.CATALOG],
		["video/", VideoPrefs.catalog()],
		["audio/", AudioPrefs.catalog()],
	]


## The META keys the catalogs and [ui] define (an entry that is only a heading or a marker has no id)
static func catalog_keys() -> PackedStringArray:
	var keys := PackedStringArray()
	for src in sources():
		for e in src[1]:
			if e.has("id"):
				keys.append(src[0] + str(e.id))
	for id in UI_IDS:
		keys.append("ui/" + id)
	return keys


static func has(key: String) -> bool:
	return META.has(key)


static func category_of(key: String) -> String:
	return META.get(key, {}).get("category", "")


static func level_of(key: String) -> String:
	return META.get(key, {}).get("level", "advanced")


static func keywords_of(key: String) -> String:
	return META.get(key, {}).get("keywords", "")


## Whether an option at `level` shows when the chosen level is `chosen` (each level includes the ones below it)
static func shows_at(level: String, chosen: String) -> bool:
	return LEVELS.find(level) <= LEVELS.find(chosen)
