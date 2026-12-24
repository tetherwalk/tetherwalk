# SPDX-License-Identifier: GPL-3.0-or-later

## The feed of the OBS view: the one JSON document every view draws, built from the client's last status
## line (status.x.ob: this player's game and the partner's, lib/obs.lua) and the rules in force. Pure: no node, no network, so the
## checks feed it a status and read the feed. Privacy is applied HERE, before anything reaches the server: the room code and the
## players' names only exist in the feed when the streamer turned them on (obs_prefs.gd).
extends RefCounted

const Lang := preload("res://lang.gd")
const ObsPrefs := preload("res://obs_prefs.gd")
const RouteGuideData := preload("res://route_guide_data.gd")
const Catalog := preload("res://achievements_catalog.gd")

const STATUS_NAMES: Array[String] = ["slp", "psn", "brn", "frz", "par", "tox"]
const ICON_FRAME := 512 # bytes of one 32x32 frame of 4bpp tiles (lib/obs.lua O:icon)
const ICON_PAL := 32 # bytes of its 16 BGR555 colours
const MAX_ICONS := 450 # more than every species of the three games: the cache cannot grow without bound
const MAX_SPECIES := 1023
const GENDERS: Array[String] = ["male", "female", "genderless"] # lib/obs.lua: g 0, 1, 2; anything else (3 unknown, absent) is ""


## A party icon as the game sent it (hex of the frame, then the palette; read from the player's own ROM) -> a 32x32 PNG, in memory
## only; an empty array for anything that is not exactly that. Colour 0 is transparent, like on the GBA.
static func icon_png(hex: Variant) -> PackedByteArray:
	if not hex is String or hex.length() != 2 * (ICON_FRAME + ICON_PAL) or not hex.is_valid_hex_number(false):
		return PackedByteArray()
	var b: PackedByteArray = hex.hex_decode()
	var colours: Array[Color] = []
	for i in 16:
		var c := b[ICON_FRAME + 2 * i] | (b[ICON_FRAME + 2 * i + 1] << 8)
		colours.append(Color8((c & 31) * 255 / 31, ((c >> 5) & 31) * 255 / 31, ((c >> 10) & 31) * 255 / 31, 0 if i == 0 else 255))
	var img := Image.create_empty(32, 32, false, Image.FORMAT_RGBA8)
	for t in 16: # 4x4 tiles of 8x8, 32 bytes each, two pixels a byte (low nibble on the left)
		for i in 32:
			var v := b[t * 32 + i]
			var x := (t % 4) * 8 + (i % 4) * 2
			var y := (t / 4) * 8 + i / 4
			img.set_pixel(x, y, colours[v & 15])
			img.set_pixel(x + 1, y, colours[v >> 4])
	return img.save_png_to_buffer()


## The colour a party slot is tinted with: the icon's most used real colour (not a grey) that is neither too dark nor too light ("#rrggbb"); "" for a
## bad icon. Read from the same bytes as the icon, so it is the player's own ROM that colours the slot.
static func icon_tint(hex: Variant) -> String:
	if not hex is String or hex.length() != 2 * (ICON_FRAME + ICON_PAL) or not hex.is_valid_hex_number(false):
		return ""
	var b: PackedByteArray = hex.hex_decode()
	var counts: Array[int] = []
	counts.resize(16)
	for i in ICON_FRAME:
		counts[b[i] & 15] += 1
		counts[b[i] >> 4] += 1
	var best := -1
	var best_score := 0
	for i in range(1, 16):
		var c := b[ICON_FRAME + 2 * i] | (b[ICON_FRAME + 2 * i + 1] << 8)
		var col := Color8((c & 31) * 255 / 31, ((c >> 5) & 31) * 255 / 31, ((c >> 10) & 31) * 255 / 31)
		var lum := col.get_luminance()
		var score := counts[i] + (100000 if col.s >= 0.2 else 0) # a real colour beats the grey outline, however many pixels that has
		if counts[i] > 0 and lum >= 0.18 and lum <= 0.9 and score > best_score:
			best = i
			best_score = score
	if best < 0:
		return ""
	var cb := b[ICON_FRAME + 2 * best] | (b[ICON_FRAME + 2 * best + 1] << 8)
	return "#" + Color8((cb & 31) * 255 / 31, ((cb >> 5) & 31) * 255 / 31, ((cb >> 10) & 31) * 255 / 31).to_html(false)


## The icons a status line carries (x.ob.ic, a few at a time) -> into the cache {species: PNG bytes}, and each one's slot colour
## into tints {species: "#rrggbb"}. A bad entry is dropped.
static func take_icons(status: Dictionary, into: Dictionary, tints := {}) -> void:
	var ic := dict(dict(dict(status.get("x")).get("ob")).get("ic"))
	for k in ic:
		var sp := int(k) if (k is String and k.is_valid_int()) else 0
		if sp < 1 or sp > MAX_SPECIES or into.has(sp) or into.size() >= MAX_ICONS:
			continue
		var png := icon_png(ic[k])
		if not png.is_empty():
			into[sp] = png
			var tint := icon_tint(ic[k])
			if tint != "":
				tints[sp] = tint


## The status byte of a party Pokémon -> the short names of its conditions (sleep is bits 0-2, then poison, burn, freeze, paralysis, bad poison)
static func status_names(bits: int) -> Array:
	var out: Array = []
	if bits & 7 != 0:
		out.append("slp")
	for i in range(3, 8):
		if bits & (1 << i) != 0:
			out.append(STATUS_NAMES[i - 2])
	return out


## The gender code of a snapshot (lib/obs.lua g) -> "male", "female", "genderless", or "" when the game could not tell
static func gender_name(g: Variant) -> String:
	var i := num(g, -1)
	return GENDERS[i] if i >= 0 and i < GENDERS.size() else ""


## {} -> a Dictionary tolerant of the Lua json quirk that an empty table is []
static func dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}


static func list(v: Variant) -> Array:
	return v if v is Array else []


static func num(v: Variant, fallback := 0) -> int:
	return int(v) if (v is int or v is float) else fallback


static func text(v: Variant) -> String:
	return v if v is String else ""


## One player's side of the feed from a snapshot (lib/obs.lua O:snapshot), or {} when there is none
static func side(snap: Variant, label: String) -> Dictionary:
	if not snap is Dictionary or snap.is_empty():
		return {}
	var names := dict(snap.get("nm"))
	var areas := dict(snap.get("am"))
	var party: Array = []
	var deaths := 0
	for p in list(snap.get("p")):
		if not p is Dictionary:
			continue
		var sp := num(p.get("s"))
		var hp := num(p.get("h"))
		var e := {"species": sp, "name": text(names.get(str(sp))), "nick": text(p.get("n")), "level": num(p.get("l")), "hp": hp,
			"max": num(p.get("m")), "status": status_names(num(p.get("st"))), "shiny": num(p.get("sh")) == 1, "egg": num(p.get("e")) == 1,
			"pid": num(p.get("pv")), "gender": gender_name(p.get("g")), "held_item": num(p.get("it"))}
		# Feed API v1.1: the types, the nature and the held item's name, named by the ROM's own tables. Always present: [] / "" / -1 when this
		# ROM's data or the partner's older build cannot say.
		var tn := dict(snap.get("tn"))
		var tids: Array = []
		var tnames: Array = []
		for t in list(p.get("ty")):
			tids.append(num(t))
			tnames.append(text(tn.get(str(num(t)))))
		e["type_ids"] = tids
		e["types"] = tnames
		e["nature_id"] = num(p.get("nt"), -1)
		e["nature"] = text(dict(snap.get("nn")).get(str(num(p.get("nt"), -1))))
		e["item_name"] = text(dict(snap.get("im")).get(str(num(p.get("it"))))) if num(p.get("it")) > 0 else ""
		party.append(e)
	var mask := num(snap.get("b"))
	var badges := 0
	for i in 8:
		if mask & (1 << i) != 0:
			badges += 1
	var yard: Array = []
	for d in list(snap.get("d")):
		if d is Array and d.size() >= 3:
			var s2 := num(d[0])
			yard.append({"species": s2, "name": text(names.get(str(s2))), "level": num(d[1]), "area": text(areas.get(str(num(d[2])))),
				"nick": text(d[3]) if d.size() > 3 else "", "pid": num(d[4]) if d.size() > 4 else 0,
				"gender": gender_name(d[5]) if d.size() > 5 else "", "held_item": num(d[6]) if d.size() > 6 else 0})
	deaths = yard.size()
	var cur := num(snap.get("a"))
	var out := {"label": label, "party": party, "badges": badges, "badge_mask": mask, "minutes": num(snap.get("t")),
		"area": text(areas.get(str(cur))), "deaths": deaths, "graveyard": yard}
	var lmax := num(snap.get("lives_max"))
	if lmax > 0 and snap.has("lives"): # the lives rule (5b): absent when the rule is off, and the view then draws no counter
		out["lives"] = clampi(num(snap.get("lives")), 0, lmax)
		out["lives_max"] = lmax
	return out


## The links of the pair: the areas both players have a first Pokémon from (Soul Link, docs/settings.md). A one-sided area is listed
## too, with the other half empty: the streamer sees what is still missing.
static func links(me_snap: Variant, peer_snap: Variant) -> Array:
	var mine := _link_map(me_snap)
	var theirs := _link_map(peer_snap)
	var order: Array = []
	for a in mine:
		order.append(a)
	for a in theirs:
		if not order.has(a):
			order.append(a)
	var out: Array = []
	for a in order:
		out.append({"area": _area_name(me_snap, peer_snap, a), "me": mine.get(a, {}), "partner": theirs.get(a, {})})
	return out


static func _link_map(snap: Variant) -> Dictionary:
	var out := {}
	if not snap is Dictionary:
		return out
	var names := dict(snap.get("nm"))
	for z in list(snap.get("z")):
		if z is Array and z.size() >= 4:
			var sp := num(z[1])
			out[num(z[0])] = {"species": sp, "name": text(names.get(str(sp))), "level": num(z[2]), "fallen": num(z[3]) == 1}
	return out


static func _area_name(a: Variant, b: Variant, id: int) -> String:
	for s in [a, b]:
		if s is Dictionary:
			var n := text(dict(s.get("am")).get(str(id)))
			if n != "":
				return n
	return ""


## The whole feed. status: the last status line (Portal.parse_status); prefs: ObsPrefs; icons: the species the server has an icon for
## (/icon/<n>.png). live is false until the game sends a snapshot.
## icons: the species whose icon the server holds; tints: {species: "#rrggbb"}; art: the streamer's own pictures on disk (ObsPrefs.ART)
## pixel: what obs_assets.gd info holds (the ROM font's glyph map, the badge set, the Gym Leaders); {} until the game sent it
## revealed: the route guide entries the player revealed in the portal (route_guide_data.gd): feed.guide holds only those
## last_ach: the newest entry of the achievements store (achievements_store.gd last_entry), {} for none; feed.achievement carries it only
## when the "show_achievement" setting is on (off by default)
static func build(status: Dictionary, prefs: ObsPrefs, icons: Array = [], tints := {}, art: Array = [], revealed := {}, pixel := {}, last_ach := {}) -> Dictionary:
	var ob := dict(dict(status.get("x")).get("ob"))
	var me_snap: Variant = ob.get("me")
	var peer_snap: Variant = ob.get("peer")
	var show_names: bool = prefs.value("show_names")
	var me_label: String = prefs.name_me if (show_names and prefs.name_me != "") else Lang.t(ObsPrefs.LABELS.you)
	var pa_label: String = prefs.name_partner if (show_names and prefs.name_partner != "") else Lang.t(ObsPrefs.LABELS.partner)
	var me := side(me_snap, me_label)
	var pa := side(peer_snap, pa_label)
	var rules := dict(dict(status.get("settings")).get("shared"))
	var feed := {
		"v": 1,
		"live": not me.is_empty(),
		"challenge": {"soul_link": rules.get("soul_link", false) == true, "permadeath": rules.get("permadeath", false) == true},
		"me": me,
		"partner": pa,
		"links": links(me_snap, peer_snap) if not me.is_empty() else [],
		"graveyard": [],
		"deaths": {"me": num(me.get("deaths")), "partner": num(pa.get("deaths"))},
		"room": text(status.get("room")) if (prefs.value("show_room") and status.get("in_room", false) == true) else "",
		"labels": ObsPrefs.labels(),
		"lang": Lang.code, # the page's upper-casing follows it (Turkish dotted I)
		"icons": [],
		"tints": {},
		"art": [],
		"guide": RouteGuideData.obs(status, revealed),
		"pixel": pixel,
	}
	if prefs.value("show_achievement") and not last_ach.is_empty():
		var aid := str(last_ach.get("id", ""))
		feed["achievement"] = {"id": aid, "title": Catalog.title(aid), "assisted": last_ach.get("as", false) == true, "t": int(last_ach.get("t", 0))}
	var have := icons.duplicate()
	have.sort()
	feed.icons = have
	for sp in have:
		if tints.has(sp) and tints[sp] is String:
			feed.tints[str(sp)] = tints[sp]
	for a in ObsPrefs.ART:
		if art.has(a):
			feed.art.append(a)
	feed.deaths.total = feed.deaths.me + feed.deaths.partner
	var yard: Array = []
	for d in list(me.get("graveyard")):
		var e: Dictionary = d.duplicate()
		e["side"] = "me"
		yard.append(e)
	for d in list(pa.get("graveyard")):
		var e: Dictionary = d.duplicate()
		e["side"] = "partner"
		yard.append(e)
	feed.graveyard = yard
	for s in ["me", "partner"]: # the per-side graveyard is already in feed.graveyard
		if not feed[s].is_empty():
			feed[s].erase("graveyard")
	return feed
