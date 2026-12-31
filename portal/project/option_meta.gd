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
	"confirm_quit", "online_rooms", "clipboard_code", "default_profile", "achievement_toasts", "hide_codes"]

# Rows built by hand outside [ui] and every catalog (full keys): the Game language card (settings_game_language.gd) and the two
# Pokélink theme drop-downs (obs_page.gd)
const HAND_IDS: Array[String] = ["own_game_language", "obs/pl_me", "obs/pl_partner"]

const META := {
	"capture": {"category": "Rules", "level": "basic", "keywords": "catch ball pokeball double two wild"},
	"second_catch": {"category": "Rules", "level": "advanced", "keywords": "catch other wild second ball two partner alone"},
	"exp": {"category": "Rules", "level": "basic", "keywords": "experience split share"},
	"legendaries": {"category": "Rules", "level": "advanced", "keywords": "legendary catch copy each unique"},
	"siblings": {"category": "Rules", "level": "advanced", "keywords": "gender boy girl player 2 character appearance"},
	"free_mode": {"category": "Rules", "level": "advanced", "keywords": "story wait alone solo separate individual partner"},
	"dialogue": {"category": "Rules", "level": "advanced", "keywords": "text dialogue press a partner skip"},
	"answer_conflict": {"category": "Rules", "level": "advanced", "keywords": "answer choice disagree vote decide partner"},
	"story_follow": {"category": "Rules", "level": "basic", "keywords": "story together partner follow"},
	"friendly_fire": {"category": "Rules", "level": "advanced", "keywords": "damage partner ally"},
	"per_player": {"category": "Rules", "level": "advanced", "keywords": "double 2v2 number battle partner team"},
	"last_mon_turns": {"category": "Rules", "level": "advanced", "keywords": "last battle partner turn choose control"},
	"items": {"category": "Rules", "level": "advanced", "keywords": "bag potion heal battle item"},
	"pair_flee": {"category": "Rules", "level": "advanced", "keywords": "run away escape flee partner battle"},
	"together_tiles": {"category": "Rules", "level": "advanced", "keywords": "distance radius near"},
	"leash_tiles": {"category": "Rules", "level": "advanced", "keywords": "tether leash distance away partner range"},
	"leash_shape": {"category": "Rules", "level": "advanced", "keywords": "tether leash distance away partner range box radius screen one view"},
	"prize_split": {"category": "Rules", "level": "advanced", "keywords": "money split share partner"},
	"wild_pairs": {"category": "Rules", "level": "advanced", "keywords": "double 2v2 wild battle partner together grass"},
	"shiny": {"category": "Rules", "level": "advanced", "keywords": "shiny odds"},
	"encounter_rate": {"category": "Rules", "level": "advanced", "keywords": "wild grass rate"},
	"wild_even": {"category": "Rules", "level": "advanced", "keywords": "rare odds chance wild equal"},
	"catch_mult": {"category": "Rules", "level": "advanced", "keywords": "catch easier ball odds difficulty capture"},
	"catch_min": {"category": "Rules", "level": "advanced", "keywords": "catch legendary easier minimum rare difficulty capture"},
	"wild_level": {"category": "Rules", "level": "advanced", "keywords": "wild level difficulty grind"},
	"exp_share": {"category": "Rules", "level": "basic", "keywords": "experience share split"},
	"exp_mult": {"category": "Rules", "level": "advanced", "keywords": "experience rate multiplier"},
	"level_cap": {"category": "Rules", "level": "basic", "keywords": "cap limit grind"},
	"level_cap_margin": {"category": "Rules", "level": "advanced", "keywords": "cap limit level"},
	"level_cap_effect": {"category": "Rules", "level": "advanced", "keywords": "cap limit level experience"},
	"exp_pair": {"category": "Rules", "level": "advanced", "keywords": "experience partner battle grind"},
	"exp_p1": {"category": "Rules", "level": "advanced", "keywords": "experience help handicap beginner"},
	"exp_p2": {"category": "Rules", "level": "advanced", "keywords": "experience help handicap beginner"},
	"evs": {"category": "Rules", "level": "advanced", "keywords": "ev effort training stats"},
	"trade_evo": {"category": "Rules", "level": "advanced", "keywords": "evolve evolution trade kadabra haunter alone"},
	"traded_bonus": {"category": "Rules", "level": "advanced", "keywords": "trade experience bonus boost"},
	"money_mult": {"category": "Rules", "level": "advanced", "keywords": "money rate multiplier"},
	"money_loss": {"category": "Rules", "level": "advanced", "keywords": "money lose defeat whiteout"},
	"shop_price": {"category": "Rules", "level": "advanced", "keywords": "shop store mart buy price money cheap"},
	"seen": {"category": "Rules", "level": "advanced", "keywords": "pokedex seen share"},
	"wild_scaled": {"category": "Rules", "level": "advanced", "keywords": "wild level scale difficulty party team"},
	"tm_reusable": {"category": "Rules", "level": "advanced", "keywords": "tm move"},
	"hm_forget": {"category": "Rules", "level": "advanced", "keywords": "hm move field"},
	"hm_bag": {"category": "Rules", "level": "advanced", "keywords": "hm move field"},
	"both_bikes": {"category": "Rules", "level": "advanced", "keywords": "bike bicycle mach acro run fast"},
	"leader_tm_late": {"category": "Rules", "level": "advanced", "keywords": "gym leader tm badge reward missed late partner"},
	"trades": {"category": "Rules", "level": "advanced", "keywords": "trade exchange swap partner"},
	"held_restore": {"category": "Rules", "level": "advanced", "keywords": "item berry held restore back"},
	"national_dex": {"category": "Rules", "level": "advanced", "keywords": "pokedex national complete"},
	"trainer_level": {"category": "Rules", "level": "advanced", "keywords": "difficulty enemy trainer level harder"},
	"level_scale": {"category": "Rules", "level": "advanced", "keywords": "difficulty enemy trainer level scale party team harder"},
	"trainer_ai": {"category": "Rules", "level": "basic", "keywords": "difficulty smart enemy trainer harder"},
	"battle_style": {"category": "Rules", "level": "advanced", "keywords": "battle style shift set switch difficulty"},
	"clause_ohko": {"category": "Rules", "level": "advanced", "keywords": "clause rule battle"},
	"clause_evasion": {"category": "Rules", "level": "advanced", "keywords": "clause rule battle"},
	"ai_level": {"category": "Rules", "level": "advanced", "keywords": "difficulty smart enemy trainer harder"},
	"ai_cat_route": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_cat_gym": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_cat_leader": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_cat_rival": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_cat_evil": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_cat_elite": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_cat_post": {"category": "Rules", "level": "advanced", "keywords": "enemy trainer ai category"},
	"ai_pair": {"category": "Rules", "level": "advanced", "keywords": "difficulty enemy trainer double 2v2 smart"},
	"ai_plus": {"category": "Rules", "level": "advanced", "keywords": "difficulty enemy trainer double extreme hardest smart"},
	"own_indoors": {"category": "My game", "level": "advanced", "keywords": "run indoors bike inside house fast"},
	"own_text_speed": {"category": "My game", "level": "basic", "keywords": "text speed dialogue fast slow"},
	"own_text_auto": {"category": "My game", "level": "advanced", "keywords": "auto text dialogue wait skip"},
	"own_battle_anim": {"category": "My game", "level": "basic", "keywords": "battle animation skip fast speed scene"},
	"own_skin": {"category": "My game", "level": "basic", "keywords": "skin tone colour color character appearance look"},
	"own_clothes": {"category": "My game", "level": "basic", "keywords": "clothes outfit cap hat bag colour color character appearance look"},
	"own_hair": {"category": "My game", "level": "basic", "keywords": "hair colour color dye May Leaf character appearance look"},
	"own_autorun": {"category": "My game", "level": "advanced", "keywords": "run shoes fast walk speed hold b"},
	"own_repel_renew": {"category": "My game", "level": "advanced", "keywords": "repel again"},
	"own_watchable": {"category": "My game", "level": "basic", "keywords": "watch spectate battle partner privacy see"},
	"own_screen": {"category": "My game", "level": "basic", "keywords": "watch screen live share view picture partner privacy stream"},
	"own_language": {"category": "My game", "level": "basic", "keywords": "language idiom two different together rom"},
	"own_game_language": {"category": "My game", "level": "basic", "keywords": "language idiom rom copy"},
	"own_achievements": {"category": "My game", "level": "basic", "keywords": "achievements trophies"},
	"egg_hatch": {"category": "Rules", "level": "advanced", "keywords": "egg hatch breeding"},
	"egg_rate": {"category": "Rules", "level": "advanced", "keywords": "egg hatch breeding"},
	"safari_steps": {"category": "Rules", "level": "advanced", "keywords": "safari zone steps time"},
	"safari_balls": {"category": "Rules", "level": "advanced", "keywords": "safari zone ball"},
	"permadeath": {"category": "Rules", "level": "basic", "keywords": "nuzlocke death faint"},
	"first_encounter": {"category": "Rules", "level": "basic", "keywords": "nuzlocke first area route catch"},
	"dupes_clause": {"category": "Rules", "level": "basic", "keywords": "nuzlocke duplicate"},
	"shiny_clause": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke shiny catch clause"},
	"nickname": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke name"},
	"wipe": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke lose defeat game over whiteout reset retry"},
	"soul_link": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke soullink link partner death"},
	"mono_p1": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke monotype"},
	"mono_p2": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke monotype"},
	"species_clause": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke duplicate species partner clause"},
	"centers": {"category": "Rules", "level": "advanced", "keywords": "pokemon center heal"},
	"centers_max": {"category": "Rules", "level": "advanced", "keywords": "pokemon center heal"},
	"gifts_count": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke gift encounter first area"},
	"unique_type": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke type monotype catch soullink"},
	"lives": {"category": "Rules", "level": "advanced", "keywords": "lives hearts nuzlocke"},
	"lives_badge": {"category": "Rules", "level": "advanced", "keywords": "lives hearts nuzlocke"},
	"no_held_items": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke cagelocke held item berry bag"},
	"cage_match": {"category": "Rules", "level": "advanced", "keywords": "nuzlocke cagelocke cage fight duel gym badge"},
	"rnd_wild": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_starters": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle starter first"},
	"starter_1": {"category": "Rules", "level": "advanced", "keywords": "starter pokemon choose ball"},
	"starter_2": {"category": "Rules", "level": "advanced", "keywords": "starter pokemon choose ball"},
	"starter_3": {"category": "Rules", "level": "advanced", "keywords": "starter pokemon choose ball"},
	"rnd_trainers": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle enemy trainer team"},
	"rnd_abilities": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle ability"},
	"rnd_types": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle type"},
	"rnd_moves": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle move attack"},
	"rnd_tms": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle tm move learn"},
	"rnd_evos": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle evolve evolution"},
	"rnd_stats": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle stats"},
	"rnd_items": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle item"},
	"rnd_seed": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle seed share same"},
	"rnd_wild_style": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"rnd_legend": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle legendary"},
	"rnd_leaders": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle gym leader type"},
	"rnd_held": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle item held"},
	"rnd_start_moves": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle move attack start"},
	"rnd_ban_moves": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle move attack ban broken"},
	"rnd_metronome": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle move metronome"},
	"rnd_evo_type": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle evolve evolution type"},
	"rnd_evo_stages": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle evolve evolution stage"},
	"rnd_evo_change": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle evolve evolution"},
	"rnd_trades": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle trade"},
	"rnd_tm_moves": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle tm move"},
	"rnd_statics": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle gift legendary static"},
	"rnd_shops": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle shop store mart buy"},
	"rnd_evolved": {"category": "Rules", "level": "advanced", "keywords": "randomizer trainers evolve harder"},
	"rnd_ours": {"category": "Rules", "level": "advanced", "keywords": "randomizer random shuffle"},
	"hack_config": {"category": "Rules", "level": "advanced", "keywords": "rom hack patch"},
	"hack_mode": {"category": "Rules", "level": "advanced", "keywords": "rom hack patch"},
	"hack_rnd": {"category": "Rules", "level": "advanced", "keywords": "rom hack random"},
	"repel": {"category": "Rules", "level": "advanced", "keywords": "repel convenience wild encounter avoid"},
	"heal": {"category": "Rules", "level": "advanced", "keywords": "heal convenience"},
	"pc": {"category": "Rules", "level": "advanced", "keywords": "pc box storage convenience"},
	"candies": {"category": "Rules", "level": "advanced", "keywords": "rare candy level convenience grind cap"},
	"rare_candies": {"category": "Rules", "level": "advanced", "keywords": "cheat candy level unlimited"},
	"money": {"category": "Rules", "level": "advanced", "keywords": "cheat money rich unlimited"},
	"flee": {"category": "Rules", "level": "advanced", "keywords": "cheat run away escape wild"},
	"touch/kind": {"category": "Controls", "level": "basic", "keywords": "touch screen buttons stick cross dpad joystick"},
	"touch/floating": {"category": "Controls", "level": "advanced", "keywords": "touch stick thumb finger moves"},
	"touch/deadzone": {"category": "Controls", "level": "advanced", "keywords": "touch stick dead zone sensitivity"},
	"touch/diagonals": {"category": "Controls", "level": "advanced", "keywords": "touch stick direction diagonal"},
	"touch/style": {"category": "Controls", "level": "advanced", "keywords": "touch screen buttons look"},
	"touch/opacity": {"category": "Controls", "level": "basic", "keywords": "touch screen buttons transparent see through fade"},
	"touch/color": {"category": "Controls", "level": "advanced", "keywords": "touch screen buttons"},
	"touch/scale": {"category": "Controls", "level": "basic", "keywords": "touch screen buttons size bigger smaller"},
	"touch/haptic": {"category": "Accessibility", "level": "basic", "keywords": "vibration haptic"},
	"touch/menu_double_tap": {"category": "Controls", "level": "advanced", "keywords": "touch menu double tap open"},
	"touch/menu_back": {"category": "Controls", "level": "advanced", "keywords": "touch buttons menu back"},
	"touch/menu_handle": {"category": "Controls", "level": "advanced", "keywords": "touch menu handle open"},
	"pad/layout": {"category": "Controls", "level": "basic", "keywords": "controller gamepad buttons remap assign"},
	"pad/hide_touch": {"category": "Controls", "level": "advanced", "keywords": "controller gamepad hide touch buttons"},
	"pad/deadzone": {"category": "Controls", "level": "advanced", "keywords": "controller stick dead zone drift sensitivity"},
	"partner/show": {"category": "On screen", "level": "basic", "keywords": "partner indicator pill where name on off"},
	"partner/arrow": {"category": "On screen", "level": "advanced", "keywords": "partner arrow direction where find"},
	"partner/zone": {"category": "On screen", "level": "advanced", "keywords": "partner area map place where name"},
	"overlay/style": {"category": "On screen", "level": "basic", "keywords": "overlay notice look"},
	"overlay/palette": {"category": "On screen", "level": "advanced", "keywords": "overlay notice colour"},
	"overlay/size": {"category": "On screen", "level": "advanced", "keywords": "overlay notice size bigger smaller"},
	"overlay/opacity": {"category": "On screen", "level": "advanced", "keywords": "overlay notice transparent fade"},
	"overlay/pos_invite": {"category": "On screen", "level": "advanced", "keywords": "notice invitation place position corner"},
	"overlay/pos_notice": {"category": "On screen", "level": "advanced", "keywords": "notice place position corner"},
	"overlay/pos_hint": {"category": "On screen", "level": "advanced", "keywords": "partner indicator place position corner"},
	"overlay/invite_secs": {"category": "On screen", "level": "advanced", "keywords": "invitation seconds duration time notice"},
	"overlay/notice_secs": {"category": "On screen", "level": "advanced", "keywords": "notice seconds duration time"},
	"overlay/hint_secs": {"category": "On screen", "level": "advanced", "keywords": "partner indicator seconds duration time"},
	"overlay/show_band": {"category": "On screen", "level": "advanced", "keywords": "status bar band top hide connection"},
	"overlay/band_room": {"category": "On screen", "level": "advanced", "keywords": "room code band hide privacy"},
	"overlay/show_hint": {"category": "On screen", "level": "advanced", "keywords": "partner indicator hide"},
	"overlay/game_box": {"category": "On screen", "level": "advanced", "keywords": "notice text box game"},
	"extras/progress": {"category": "On screen", "level": "basic", "keywords": "progress story percent milestone bar"},
	"extras/party_hp": {"category": "On screen", "level": "basic", "keywords": "hp health party team partner bars"},
	"extras/stats": {"category": "On screen", "level": "advanced", "keywords": "statistics steps battles catches time faints"},
	"extras/signals": {"category": "On screen", "level": "advanced", "keywords": "signals emotes messages chat wave"},
	"extras/alerts": {"category": "On screen", "level": "advanced", "keywords": "alerts notice sound vibration notification partner"},
	"extras/fast_forward": {"category": "My game", "level": "basic", "keywords": "speed fast forward turbo faster slow x2 x4 accelerate"},
	"extras/fast_scenes": {"category": "My game", "level": "basic", "keywords": "speed fast forward story scene cutscene dialogue partner"},
	"sound/device": {"category": "Picture and sound", "level": "advanced", "keywords": "audio sound"},
	"sound/mute": {"category": "Picture and sound", "level": "basic", "keywords": "mute silent"},
	"sound/volume": {"category": "Picture and sound", "level": "basic", "keywords": "volume loud"},
	"sound/volume_game": {"category": "Picture and sound", "level": "basic", "keywords": "volume loud game"},
	"sound/volume_ui": {"category": "Picture and sound", "level": "basic", "keywords": "volume loud interface alerts menu"},
	"sound/volume_voice": {"category": "Picture and sound", "level": "basic", "keywords": "volume loud voice chat partner"},
	"sound/fullscreen": {"category": "Picture and sound", "level": "basic", "keywords": "fullscreen window"},
	"stream/on": {"category": "On screen", "level": "advanced", "keywords": "stream panel team party"},
	"stream/side": {"category": "On screen", "level": "advanced", "keywords": "stream panel place left right"},
	"stream/form": {"category": "On screen", "level": "advanced", "keywords": "stream panel shape"},
	"stream/title": {"category": "On screen", "level": "advanced", "keywords": "stream text caption"},
	"stream/plate": {"category": "On screen", "level": "advanced", "keywords": "stream text caption"},
	"stream/cta": {"category": "On screen", "level": "advanced", "keywords": "stream text caption"},
	"obs/skin": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/style": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/palette": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/scale": {"category": "Streaming", "level": "advanced", "keywords": "obs view browser source"},
	"obs/pl_me": {"category": "Streaming", "level": "basic", "keywords": "obs stream pokelink theme team"},
	"obs/pl_partner": {"category": "Streaming", "level": "basic", "keywords": "obs stream pokelink theme partner"},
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
	"video/screen_filter": {"category": "Picture and sound", "level": "basic", "keywords": "picture screen filter shader lcd grid scanlines color retro smooth outlines curves upscale xbr omniscale hd"},
	"video/filter_strength": {"category": "Picture and sound", "level": "advanced", "keywords": "picture screen filter strength"},
	"video/position": {"category": "Picture and sound", "level": "advanced", "keywords": "picture top centre position"},
	"video/keep_screen_on": {"category": "Picture and sound", "level": "advanced", "keywords": "screen sleep awake"},
	"video/clips": {"category": "Picture and sound", "level": "advanced", "keywords": "clip gif record save last seconds memory video capture"},
	"audio/mute_background": {"category": "Picture and sound", "level": "advanced", "keywords": "sound mute background focus"},
	"audio/mute_fast": {"category": "Picture and sound", "level": "advanced", "keywords": "sound mute fast forward speed"},
	"final_duel": {"category": "Rules", "level": "advanced", "keywords": "champion duel league"},
	"final_duel_first_double": {"category": "Rules", "level": "advanced", "keywords": "champion duel double league"},
	"final_duel_crown": {"category": "Rules", "level": "advanced", "keywords": "champion duel league crown winner"},
	"conv_heal_cooldown": {"category": "Rules", "level": "advanced", "keywords": "heal healing seconds cooldown wait"},
	"ui/confirm_quit": {"category": "General", "level": "advanced", "keywords": "quit leave ask confirm"},
	"ui/online_rooms": {"category": "Network", "level": "basic", "keywords": "online internet room rooms server friend far"},
	"ui/clipboard_code": {"category": "Network", "level": "advanced", "keywords": "room code clipboard paste join"},
	"ui/default_profile": {"category": "Rules", "level": "advanced", "keywords": "profile starting settings new game"},
	"ui/achievement_toasts": {"category": "My game", "level": "advanced", "keywords": "achievement notice toast"},
	"ui/theme": {"category": "General", "level": "basic", "keywords": "dark light system colour night"},
	"ui/contrast": {"category": "General", "level": "advanced", "keywords": "high contrast accessibility"},
	"ui/text_scale": {"category": "General", "level": "basic", "keywords": "text size font bigger larger big screen monitor"},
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


## The META keys the catalogs, [ui] and the hand-built rows define (an entry that is only a heading or a marker has no id)
static func catalog_keys() -> PackedStringArray:
	var keys := PackedStringArray()
	for src in sources():
		for e in src[1]:
			if e.has("id"):
				keys.append(src[0] + str(e.id))
	for id in UI_IDS:
		keys.append("ui/" + id)
	keys.append_array(HAND_IDS)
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
