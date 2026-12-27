# SPDX-License-Identifier: GPL-3.0-or-later

## The Pokélink v2 adapter: the OBS feed (obs_state.gd build) ->
## the protobuf messages a Pokélink v2 browser source decodes (Party, Badges, GraveyardUpdate, PokemonDeath, PokemonRevive). Pure: no
## node, no network, no file; the WebSocket that carries the bytes is (obs_server.gd).
## 
## Interop only (plan 3.2): nothing of Pokélink is copied here. The encoder is ours (varint, length-delimited, 64-bit double, 32-bit
## float, written from the protobuf wire format), and FIELDS below is the portal's own table of the facts needed to interoperate: channel names,
## message field numbers and enum values. It matches the v2 wire format of `pokelink-web` master
## 7f9e2f18cab9eed9ef581574fdb9245197f570fc (read. If Pokélink changes v2, this file and portal/pokelink.test.mjs (which pins
## every number below) are the only places to change.
## 
## Privacy: the feed is already filtered (obs_state.gd); the only extra thing here is the user name, which is "P1" / "P2" unless the
## streamer turned "Show names" on and typed a name (username).
extends RefCounted

const UPSTREAM := "pokelink-web 7f9e2f18cab9eed9ef581574fdb9245197f570fc"

# The channel names (Base.channel), one per message
const CH_PARTY := "client:party:updated"
const CH_BADGES := "client:badges:updated"
const CH_GRAVEYARD := "client:graveyard:updated"
const CH_DEATH := "client:party:death"
const CH_REVIVE := "client:party:revive"

# Field numbers by message and field name (only the fields written). Kept one message per line: portal/pokelink.test.mjs reads this
# block and compares it with its own table.
const FIELDS := {
	"Base": {"channel": 1, "username": 2},
	"Party": {"channel": 1, "username": 2, "party": 3},
	"PartyObject": {"pokemon": 1, "changeId": 2},
	"Badges": {"channel": 1, "username": 2, "badges": 3},
	"Badge": {"id": 1, "localeName": 2, "englishName": 3, "obtained": 4, "sprite": 5},
	"GraveyardUpdate": {"channel": 1, "username": 2, "graves": 3},
	"PokemonDeath": {"channel": 1, "username": 2, "pokemon": 3},
	"PokemonRevive": {"channel": 1, "username": 2, "graveId": 3},
	"Pokemon": {"pid": 1, "species": 2, "level": 3, "hp": 7, "status": 12, "translations": 13, "color": 15, "fallbackSprite": 16, "fallbackPartySprite": 17, "nickname": 18, "heldItem": 19, "gender": 20, "isEgg": 22, "nature": 24, "isShiny": 25, "levelMet": 31, "graveyardMeta": 32, "uid": 37},
	"HP": {"max": 1, "current": 2},
	"PokemonTranslations": {"english": 1, "locale": 2},
	"TranslationsObject": {"speciesName": 1, "status": 2, "types": 3, "heldItemName": 5, "locationMetName": 11, "natureName": 12},
	"GraveMeta": {"id": 2},
}

# Enum values. StatusEffect, indexed by the status names (obs_state.gd STATUS_NAMES); Gender, indexed by the feed's words.
const STATUS := {"": 0, "psn": 1, "slp": 2, "par": 3, "frz": 4, "brn": 5, "tox": 6}
const STATUS_WORDS: Array[String] = ["Healthy", "Poisoned", "Asleep", "Paralyzed", "Frozen", "Burned", "Badly Poisoned"]
const GENDER := {"male": 0, "female": 1, "genderless": 2}
# Gen 3's type and nature ids are the same in every game and language, so the English words a theme keys on (typeColors, "Bold") are
# fixed here; the ROM's own words go to translations.locale. Type 9 is the unused "???" and is never sent.
const TYPE_WORDS: Array[String] = ["Normal", "Fighting", "Flying", "Poison", "Ground", "Rock", "Bug", "Ghost", "Steel", "???", "Fire", "Water", "Grass", "Electric", "Psychic", "Ice", "Dragon", "Dark"]
const NATURE_WORDS: Array[String] = ["Hardy", "Lonely", "Brave", "Adamant", "Naughty", "Bold", "Docile", "Relaxed", "Impish", "Lax", "Timid", "Hasty", "Serious", "Jolly", "Naive", "Modest", "Mild", "Quiet", "Bashful", "Rash", "Calm", "Gentle", "Sassy", "Careful", "Quirky"]

# Protobuf wire types
const VARINT := 0
const I64 := 1
const LEN := 2
const I32 := 5

const USERS := {"me": "P1", "partner": "P2"}
const PARTY_SLOTS := 6
const BADGES := 8
const HOST := "$POKELINK_HOST" # the page replaces it with http://<server>:<port>, i.e. the portal's own server
const SHEDINJA := 303 # the game's own species number, the one the feed carries (lua/lib/mon.lua)
const FALLBACK_BIT := 0x80000000 # set on every fallback pid, so a key made up locally is told apart from a real personality at a glance
const EGG_SPRITE := "https://assets.pokelink.xyz/assets/sprites/egg.png" # the themes' own egg picture, named by address, never copied
# The National Dex number of the game's species 277..411 (the Hoenn ones: the game numbers them in its own order, 1..251 are already
# national). Themes name their pictures by the national number. Facts of the game's sSpeciesToNationalPokedexNum, the same in Emerald
# and FireRed.
const HOENN_FIRST := 277
const HOENN_NATIONAL: Array[int] = [
	252, 253, 254, 255, 256, 257, 258, 259, 260, 261, 262, 263, 264, 265, 266,
	267, 268, 269, 270, 271, 272, 273, 274, 275, 290, 291, 292, 276, 277, 285,
	286, 327, 278, 279, 283, 284, 320, 321, 300, 301, 352, 343, 344, 299, 324,
	302, 339, 340, 370, 341, 342, 349, 350, 318, 319, 328, 329, 330, 296, 297,
	309, 310, 322, 323, 363, 364, 365, 331, 332, 361, 362, 337, 338, 298, 325,
	326, 311, 312, 303, 307, 308, 333, 334, 360, 355, 356, 315, 287, 288, 289,
	316, 317, 357, 293, 294, 295, 366, 367, 368, 359, 353, 354, 336, 335, 369,
	304, 305, 306, 351, 313, 314, 345, 346, 347, 348, 280, 281, 282, 371, 372,
	373, 374, 375, 376, 377, 378, 379, 382, 383, 384, 380, 381, 385, 386, 358,
]


# ---------------------------------------------------------------------------------------------------------------------------------
# The encoder (protobuf wire format). Every function returns new bytes; nothing is shared.

## An unsigned varint; a negative int is written as protobuf writes a negative int32/int64 (ten bytes of two's complement)
static func varint(v: int) -> PackedByteArray:
	var out := PackedByteArray()
	if v < 0:
		for i in 9:
			out.append(((v >> (7 * i)) & 0x7F) | 0x80)
		out.append(1)
		return out
	while v >= 0x80:
		out.append((v & 0x7F) | 0x80)
		v >>= 7
	out.append(v)
	return out


static func tag(field: int, wire: int) -> PackedByteArray:
	return varint((field << 3) | wire)


static func enc_varint(field: int, v: int) -> PackedByteArray:
	var out := tag(field, VARINT)
	out.append_array(varint(v))
	return out


static func enc_bool(field: int, v: bool) -> PackedByteArray:
	return enc_varint(field, 1 if v else 0)


static func enc_bytes(field: int, b: PackedByteArray) -> PackedByteArray:
	var out := tag(field, LEN)
	out.append_array(varint(b.size()))
	out.append_array(b)
	return out


static func enc_string(field: int, s: String) -> PackedByteArray:
	return enc_bytes(field, s.to_utf8_buffer())


## A 64-bit IEEE double, little-endian (wire type 1)
static func enc_double(field: int, v: float) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(8)
	b.encode_double(0, v)
	var out := tag(field, I64)
	out.append_array(b)
	return out


## A 32-bit IEEE float, little-endian (wire type 5)
static func enc_float(field: int, v: float) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(4)
	b.encode_float(0, v)
	var out := tag(field, I32)
	out.append_array(b)
	return out


static func f(msg: String, field: String) -> int:
	return FIELDS[msg][field]


# ---------------------------------------------------------------------------------------------------------------------------------
# Keys

## 32-bit FNV-1a of a string's UTF-8 bytes
static func fnv1a(s: String) -> int:
	var h := 2166136261
	for b in s.to_utf8_buffer():
		h = ((h ^ b) * 16777619) & 0xFFFFFFFF
	return h


## The pid a theme keys its cards on: the personality value, or, for a Pokémon from a partner on a build older than (pid 0), a
## number made from the fallback uid (slot plus species, or the grave id), with FALLBACK_BIT set. Never 0, so two such cards never share
## a key.
static func key_pid(pid: int, fallback_uid: String) -> int:
	if pid > 0 and pid <= 0xFFFFFFFF:
		return pid
	return fnv1a(fallback_uid) | FALLBACK_BIT


## The personality as a key: Shedinja has the personality of the Ninjask it came with, so its key also carries its number
static func _pid_key(pid: int, species: int) -> String:
	return "%d-%d" % [pid, species] if species == SHEDINJA else str(pid)


## The uid of a party slot (Pokemon.uid; themes key on uid before pid): the personality (_pid_key), else "slot<i>-<species>"
static func party_uid(e: Dictionary, slot: int) -> String:
	var pid := int(e.get("pid", 0))
	var sp := int(e.get("species", 0))
	return _pid_key(pid, sp) if pid > 0 and pid <= 0xFFFFFFFF else "slot%d-%d" % [slot, sp]


## The game's species number -> the National Dex number. A number past the Hoenn ones (a ROM hack's own additions) is left as it is.
static func national(species: int) -> int:
	var i := species - HOENN_FIRST
	return HOENN_NATIONAL[i] if i >= 0 and i < HOENN_NATIONAL.size() else species


## The v2 user name of a side: "P1" / "P2", or the streamer's typed name when "Show names" is on (obs_prefs.gd)
static func username(side: String, prefs: Object = null) -> String:
	if prefs != null and prefs.value("show_names"):
		var typed: String = prefs.name_me if side == "me" else prefs.name_partner
		if typed != "":
			return typed
	return USERS[side]


## One side's graves (feed.graveyard entries of that side, in order), each with its "grave_id": "<side>-<pid>" when the personality is
## known, else "<side>-<species>-<met level>-<area>" (plan 2.3), and "-2", "-3"... on a repeat so every id in the list is unique. The id
## is what PokemonRevive names, so it must not change while the grave stays.
static func graves(feed: Dictionary, side: String) -> Array:
	var out: Array = []
	var seen := {}
	for d in feed.get("graveyard", []):
		if not d is Dictionary or d.get("side", "") != side:
			continue
		var pid := int(d.get("pid", 0))
		var id := "%s-%s" % [side, _pid_key(pid, int(d.get("species", 0)))] if pid > 0 and pid <= 0xFFFFFFFF else "%s-%d-%d-%s" % [side, int(d.get("species", 0)), int(d.get("level", 0)), str(d.get("area", ""))]
		var n: int = seen.get(id, 0) + 1
		seen[id] = n
		var e: Dictionary = d.duplicate()
		e["grave_id"] = id if n == 1 else "%s-%d" % [id, n]
		out.append(e)
	return out


# ---------------------------------------------------------------------------------------------------------------------------------
# Messages

static func _translations(species_name: String, status_word: String, area: String, english: bool, extra := {}) -> PackedByteArray:
	var en := PackedByteArray()
	var lo := PackedByteArray()
	if english and species_name != "":
		en.append_array(enc_string(f("TranslationsObject", "speciesName"), species_name))
	if species_name != "":
		lo.append_array(enc_string(f("TranslationsObject", "speciesName"), species_name))
	en.append_array(enc_string(f("TranslationsObject", "status"), status_word))
	lo.append_array(enc_string(f("TranslationsObject", "status"), status_word))
	if area != "":
		en.append_array(enc_string(f("TranslationsObject", "locationMetName"), area))
		lo.append_array(enc_string(f("TranslationsObject", "locationMetName"), area))
	# types, nature and the held item's name (Feed API v1.1). english.types is the fixed English word per type id, locale.types is the ROM's
	# own word (the English one when the feed has none); the nature is the same; an item has no fixed table, so english.heldItemName is
	# the ROM's name only when the ROM is English.
	var type_ids: Array = extra.get("type_ids", [])
	var type_names: Array = extra.get("types", [])
	for i in type_ids.size():
		var tid := int(type_ids[i])
		if tid < 0 or tid >= TYPE_WORDS.size() or tid == 9:
			continue
		en.append_array(enc_string(f("TranslationsObject", "types"), TYPE_WORDS[tid]))
		var own := str(type_names[i]) if i < type_names.size() else ""
		lo.append_array(enc_string(f("TranslationsObject", "types"), own if own != "" else TYPE_WORDS[tid]))
	var nat := int(extra.get("nature_id", -1))
	if nat >= 0 and nat < NATURE_WORDS.size():
		en.append_array(enc_string(f("TranslationsObject", "natureName"), NATURE_WORDS[nat]))
		var own_n := str(extra.get("nature", ""))
		lo.append_array(enc_string(f("TranslationsObject", "natureName"), own_n if own_n != "" else NATURE_WORDS[nat]))
	var item_name := str(extra.get("item_name", ""))
	if item_name != "":
		if english:
			en.append_array(enc_string(f("TranslationsObject", "heldItemName"), item_name))
		lo.append_array(enc_string(f("TranslationsObject", "heldItemName"), item_name))
	# both are always written, even empty: themes read translations.english.types and translations.locale.speciesName with no guard
	var out := enc_bytes(f("PokemonTranslations", "english"), en)
	out.append_array(enc_bytes(f("PokemonTranslations", "locale"), lo))
	return out


## One Pokémon of the feed (a party entry, or a grave from graves when grave is true) -> a v2 Pokemon message.
## uid: the key (party_uid or the grave id); english: the ROM's species names are English (else english.speciesName stays empty and the
## theme falls back to the icon); tints: feed.tints. The message's species is the National Dex number (national); the icon address and the
## key keep the game's own. An egg is "Egg" with the themes' egg picture: like the OBS view, it does not say what will hatch.
static func pokemon(e: Dictionary, uid: String, english := true, tints := {}, grave := false) -> PackedByteArray:
	var sp := int(e.get("species", 0))
	var lv := int(e.get("level", 0))
	var st: Array = e.get("status", []) if e.get("status", []) is Array else []
	var st_name: String = st[0] if not st.is_empty() and STATUS.has(st[0]) else ""
	var egg: bool = e.get("egg", false) == true
	var icon := EGG_SPRITE if egg else "%s/icon/%d.png" % [HOST, sp]
	var out := PackedByteArray()
	out.append_array(enc_varint(f("Pokemon", "pid"), key_pid(int(e.get("pid", 0)), uid)))
	out.append_array(enc_varint(f("Pokemon", "species"), national(sp)))
	out.append_array(enc_varint(f("Pokemon", "level"), lv))
	# hp and status are written for a grave too (zeros): a theme reads pokemon.hp.current with no guard
	var hp := enc_varint(f("HP", "max"), int(e.get("max", 0)))
	hp.append_array(enc_varint(f("HP", "current"), int(e.get("hp", 0))))
	out.append_array(enc_bytes(f("Pokemon", "hp"), hp))
	out.append_array(enc_varint(f("Pokemon", "status"), STATUS[st_name]))
	out.append_array(enc_bytes(f("Pokemon", "translations"), _translations("Egg" if egg else str(e.get("name", "")), STATUS_WORDS[STATUS[st_name]], str(e.get("area", "")) if grave else "", english or egg, {} if egg else e)))
	var tint: Variant = null if egg else tints.get(str(sp))
	if tint is String and tint != "":
		out.append_array(enc_string(f("Pokemon", "color"), tint))
	out.append_array(enc_string(f("Pokemon", "fallbackSprite"), icon))
	out.append_array(enc_string(f("Pokemon", "fallbackPartySprite"), icon))
	var nick := str(e.get("nick", ""))
	if nick != "":
		out.append_array(enc_string(f("Pokemon", "nickname"), nick))
	out.append_array(enc_varint(f("Pokemon", "heldItem"), int(e.get("held_item", 0)))) # always, 0 for none: a theme tests heldItem !== 0
	var g := str(e.get("gender", ""))
	if GENDER.has(g): # unknown gender is left out, never sent as male
		out.append_array(enc_varint(f("Pokemon", "gender"), GENDER[g]))
	var nat_id := int(e.get("nature_id", -1))
	if nat_id >= 0 and nat_id < NATURE_WORDS.size(): # the game's own nature id (Hardy = 0); digital-hex tests it as truthy, so Hardy shows no nature there
		out.append_array(enc_varint(f("Pokemon", "nature"), nat_id))
	out.append_array(enc_bool(f("Pokemon", "isEgg"), egg))
	out.append_array(enc_bool(f("Pokemon", "isShiny"), e.get("shiny", false) == true))
	if grave:
		out.append_array(enc_varint(f("Pokemon", "levelMet"), lv))
		out.append_array(enc_bytes(f("Pokemon", "graveyardMeta"), enc_string(f("GraveMeta", "id"), uid)))
	out.append_array(enc_string(f("Pokemon", "uid"), uid))
	return out


# Every message starts with Base: the channel (1) and the user name (2)
static func _base(msg: String, channel: String, user: String) -> PackedByteArray:
	var out := enc_string(f(msg, "channel"), channel)
	out.append_array(enc_string(f(msg, "username"), user))
	return out


## Party: always six slots; an empty slot is a PartyObject with no pokemon. change_id: the sender's counter, 0 here by default.
static func party(feed: Dictionary, side: String, user: String, english := true, change_id := 0) -> PackedByteArray:
	var out := _base("Party", CH_PARTY, user)
	var list: Array = feed.get(side, {}).get("party", [])
	for i in PARTY_SLOTS:
		var slot := PackedByteArray()
		if i < list.size() and list[i] is Dictionary:
			slot.append_array(enc_bytes(f("PartyObject", "pokemon"), pokemon(list[i], party_uid(list[i], i), english, feed.get("tints", {}))))
		if change_id != 0:
			slot.append_array(enc_varint(f("PartyObject", "changeId"), change_id))
		out.append_array(enc_bytes(f("Party", "party"), slot))
	return out


## Badges: the eight of the badge mask; id "1".."8", the portal's own words "Badge N" (not game text), the picture from the server (route)
static func badges(feed: Dictionary, side: String, user: String) -> PackedByteArray:
	var out := _base("Badges", CH_BADGES, user)
	var mask := int(feed.get(side, {}).get("badge_mask", 0))
	for i in BADGES:
		var b := enc_string(f("Badge", "id"), str(i + 1))
		b.append_array(enc_string(f("Badge", "localeName"), "Badge %d" % (i + 1)))
		b.append_array(enc_string(f("Badge", "englishName"), "Badge %d" % (i + 1)))
		b.append_array(enc_bool(f("Badge", "obtained"), mask & (1 << i) != 0))
		b.append_array(enc_string(f("Badge", "sprite"), "%s/badge/%d.png" % [HOST, i + 1]))
		out.append_array(enc_bytes(f("Badges", "badges"), b))
	return out


static func graveyard(feed: Dictionary, side: String, user: String, english := true) -> PackedByteArray:
	var out := _base("GraveyardUpdate", CH_GRAVEYARD, user)
	for g in graves(feed, side):
		out.append_array(enc_bytes(f("GraveyardUpdate", "graves"), pokemon(g, g.grave_id, english, feed.get("tints", {}), true)))
	return out


## One grave (an entry of graves) -> PokemonDeath
static func death(grave: Dictionary, user: String, english := true, tints := {}) -> PackedByteArray:
	var out := _base("PokemonDeath", CH_DEATH, user)
	out.append_array(enc_bytes(f("PokemonDeath", "pokemon"), pokemon(grave, str(grave.get("grave_id", "")), english, tints, true)))
	return out


static func revive(grave_id: String, user: String) -> PackedByteArray:
	var out := _base("PokemonRevive", CH_REVIVE, user)
	out.append_array(enc_string(f("PokemonRevive", "graveId"), grave_id))
	return out


## What changed in a side's graveyard since the ids last sent: {"died": [graves entries], "revived": [ids], "ids": [the ids now]}.
## The sender sends a PokemonDeath per died entry and a PokemonRevive per revived id, then keeps "ids".
static func grave_changes(prev_ids: Array, now: Array) -> Dictionary:
	var ids: Array = []
	var died: Array = []
	for g in now:
		ids.append(g.grave_id)
		if not prev_ids.has(g.grave_id):
			died.append(g)
	var revived: Array = []
	for id in prev_ids:
		if not ids.has(id):
			revived.append(id)
	return {"died": died, "revived": revived, "ids": ids}


## The full state of the feed as v2 messages: for each side that is live, Party, Badges and GraveyardUpdate, in that order.
## -> [{"side", "user", "channel", "bytes"}]
static func messages(feed: Dictionary, prefs: Object = null, english := true, change_id := 0) -> Array:
	var out: Array = []
	for side in ["me", "partner"]:
		if not feed.get(side, {}) is Dictionary or feed.get(side, {}).is_empty():
			continue
		var user := username(side, prefs)
		out.append({"side": side, "user": user, "channel": CH_PARTY, "bytes": party(feed, side, user, english, change_id)})
		out.append({"side": side, "user": user, "channel": CH_BADGES, "bytes": badges(feed, side, user)})
		out.append({"side": side, "user": user, "channel": CH_GRAVEYARD, "bytes": graveyard(feed, side, user, english)})
	return out
