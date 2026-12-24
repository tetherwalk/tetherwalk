# SPDX-License-Identifier: GPL-3.0-or-later

## The route guide's data: the status line's x.rg (lua/lib/guide.lua, read from the player's
## own ROM) made tidy for the page (route_guide.gd) and for the OBS card (obs_state.gd feed.guide), and the spoiler model. Pure: no
## node, so the checks feed it a status. Every entry is hidden until the player reveals it; what is revealed lives in one Dictionary
## per portal run (main.gd guide_revealed: map key -> {entry id: true}), never in the save or the cfg. The OBS card gets the header
## and the counts, and only the entries the player revealed: the stream never sees more than the player.
extends RefCounted

const Lang := preload("res://lang.gd")

# The portal's own words of the guide (game words, the names of items, Pokémon and places, come from the ROM). English first,
# ready to translate, like ObsPrefs.LABELS and the extras.
const LABELS := {
	"title": "Route guide",
	"menu": "Route guide",
	"back": "Back",
	"none": "The guide shows the map you stand on. Walk in the game and it appears here.",
	"unnamed": "This place",
	"hidden_caption": "Everything is hidden until you reveal it.",
	"own": "This game's own randomizer is on: the Pokémon you meet or receive may differ from these.",
	"note": "Everything below is hidden until you reveal it. The OBS view shows only what you revealed.",
	"spent": "Spent: this area's first encounter is used",
	"fresh": "This area's first encounter is still to come",
	"items": "Items (%d, %d collected)",
	"items_none": "No items on the ground here.",
	"wild": "Wild Pokémon",
	"wild_none": "No wild Pokémon here.",
	"wild_not_listed": "Not in this list: roaming Pokémon, swarms and secret fishing spots, if this game has them.",
	"species": "%s (%d)",
	"hidden": "hidden",
	"collected": "collected",
	"tap": "? (press to reveal)",
	"shops": "Shops (%d)",
	"shops_none": "No shops here.",
	"shop": "Shop %d (%d items)",
	"price": "$%d",
	"price_bp": "%d BP",
	"deco_shop": "Decoration shop %d (%d items)",
	"points_shop": "Frontier points counter (%d items)",
	"gifts": "Gifts (%d, %d received)",
	"gifts_none": "Nobody gives anything here.",
	"received": "received",
	"may": "may give",
	"egg": "%s (Egg)",
	"reveal_all": "Reveal all",
	"level": "Lv. %d",
	"levels": "Lv. %d-%d",
	"land": "Grass and caves",
	"water": "Surfing",
	"rock": "Rock Smash",
	"old": "Old Rod",
	"good": "Good Rod",
	"super": "Super Rod",
}

## LABELS in the chosen language (the OBS feed and the portal pages read this, never LABELS directly)
static func labels() -> Dictionary:
	var out := {}
	for k in LABELS:
		out[k] = Lang.t(LABELS[k])
	return out
const METHODS: Array[String] = ["land", "water", "rock", "old", "good", "super"]
const BALL := 1 # lua/lib/guide.lua M.BALL
const HIDDEN := 2 # M.HIDDEN_KIND
const GIFT_ITEM := 1 # M.GIFT_ITEM
const GIFT_MON := 2 # M.GIFT_MON
const GIFT_EGG := 3 # M.GIFT_EGG
const MAX_ROWS := 64 # a broken line cannot make the page endless


# {} -> a Dictionary tolerant of the Lua json quirk that an empty table is []
static func _dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}


static func _list(v: Variant) -> Array:
	return v if v is Array else []


static func _num(v: Variant) -> int:
	return int(v) if (v is int or v is float) else 0


static func _text(v: Variant) -> String:
	return v if v is String else ""


## The guide of the status line (status.x.rg) as { key, area, spent (absent when the rule is off), items: [{id, name, qty, hidden,
## got}], wild: [{m, label, rate, mons: [{id, s, name, lo, hi, p}]}], shops: [{id, kind (mart, deco, points), items: [{id, name, price, bp}]}], gifts: [{id, kind,
## name, q, mark (the script has a received flag), got, may}] }; {} when there is none
static func from_status(status: Dictionary) -> Dictionary:
	var rg := _dict(_dict(status.get("x")).get("rg"))
	if not rg.has("g") or not rg.has("m"):
		return {}
	var v := {"key": "%d:%d" % [_num(rg.g), _num(rg.m)], "area": _text(rg.get("a")), "items": [], "wild": [], "shops": [], "gifts": []}
	if rg.get("sp") is bool:
		v["spent"] = rg.sp
	if _num(rg.get("own")) == 1:
		v["own"] = true
	var its := _list(rg.get("it"))
	for i in mini(its.size(), MAX_ROWS):
		var it := _dict(its[i])
		v.items.append({"id": "i%d" % i, "name": _text(it.get("n")), "qty": maxi(1, _num(it.get("q"))),
			"hidden": _num(it.get("k")) == HIDDEN, "got": _num(it.get("c")) == 1})
	for e in _list(rg.get("en")):
		var w := _dict(e)
		var m := _text(w.get("m"))
		if not METHODS.has(m):
			continue
		var mons: Array = []
		for r in _list(w.get("s")).slice(0, MAX_ROWS):
			var s := _dict(r)
			mons.append({"id": "%s-%d" % [m, _num(s.get("s"))], "s": _num(s.get("s")), "name": _text(s.get("n")),
				"lo": _num(s.get("lo")), "hi": _num(s.get("hi")), "p": _num(s.get("p"))})
		v.wild.append({"m": m, "label": Lang.t(LABELS[m]), "rate": _num(w.get("r")), "mons": mons})
	var marts := _list(rg.get("sh"))
	for si in mini(marts.size(), MAX_ROWS):
		var rows := _list(marts[si])
		var shop_items: Array = []
		for k in mini(rows.size(), MAX_ROWS):
			var r := _dict(rows[k])
			shop_items.append({"id": "s%d-%d" % [si, k], "name": _text(r.get("n")), "price": _num(r.get("p")), "bp": _num(r.get("u")) == 1})
		# a decoration shop (every row "d") or a Battle Frontier points counter (rows priced in points, "u"): the first row says which
		var first := _dict(rows[0]) if not rows.is_empty() else {}
		var kind := "points" if _num(first.get("u")) == 1 else ("deco" if _num(first.get("d")) == 1 else "mart")
		v.shops.append({"id": "s%d" % si, "kind": kind, "items": shop_items})
	var gifts := _list(rg.get("gf"))
	for gi in mini(gifts.size(), MAX_ROWS):
		var gf := _dict(gifts[gi])
		var kind := _num(gf.get("k"))
		if kind < GIFT_ITEM or kind > GIFT_EGG:
			continue
		v.gifts.append({"id": "g%d" % gi, "kind": kind, "name": _text(gf.get("n")), "q": _num(gf.get("q")), "mark": gf.has("c"),
			"got": _num(gf.get("c")) == 1, "may": _num(gf.get("m")) == 1})
	return v


static func is_revealed(revealed: Dictionary, key: String, id: String) -> bool:
	return _dict(revealed.get(key)).get(id, false) == true


static func reveal(revealed: Dictionary, key: String, ids: Array) -> void:
	if key == "":
		return
	if not revealed.get(key) is Dictionary:
		revealed[key] = {}
	for id in ids:
		revealed[key][id] = true


static func level_text(lo: int, hi: int) -> String:
	return Lang.t(LABELS.level) % lo if lo == hi else Lang.t(LABELS.levels) % [lo, hi]


## What a gift is, without the marks: "Name x2", "Name · Lv. 5", "Name (Egg)"
static func gift_text(g: Dictionary) -> String:
	if g.kind == GIFT_MON:
		return "%s · %s" % [g.name, level_text(g.q, g.q)]
	if g.kind == GIFT_EGG:
		return Lang.t(LABELS.egg) % g.name
	return g.name + (" x%d" % g.q if g.q > 1 else "")


static func shop_items_n(v: Dictionary) -> int:
	var n := 0
	for sh in v.shops:
		n += sh.items.size()
	return n


static func gifts_got(v: Dictionary) -> int:
	return _list(v.get("gifts")).filter(func(g): return g.got).size()


static func items_got(v: Dictionary) -> int:
	return _list(v.get("items")).filter(func(it): return it.got).size()


## The OBS card's part of the feed: the header and the counts, and only the revealed entries; {} when there is no guide
static func obs(status: Dictionary, revealed: Dictionary) -> Dictionary:
	var v := from_status(status)
	if v.is_empty():
		return {}
	var out := {"area": v.area, "items_n": v.items.size(), "items_got": items_got(v), "items": [], "wild": [],
		"shops_n": shop_items_n(v), "shops": [], "gifts_n": v.gifts.size(), "gifts_got": gifts_got(v), "gifts": []}
	if v.has("spent"):
		out["spent"] = v.spent
	for it in v.items:
		if is_revealed(revealed, v.key, it.id):
			out.items.append({"name": it.name, "qty": it.qty, "hidden": it.hidden, "got": it.got})
	for sh in v.shops:
		for it in sh.items:
			if is_revealed(revealed, v.key, it.id):
				var row := {"name": it.name, "price": it.price}
				if it.bp:
					row["bp"] = true
				out.shops.append(row)
	for g in v.gifts:
		if is_revealed(revealed, v.key, g.id):
			var row := {"name": Lang.t(LABELS.egg) % g.name if g.kind == GIFT_EGG else g.name, "may": g.may}
			if g.kind == GIFT_ITEM:
				row["qty"] = g.q
			elif g.kind == GIFT_MON:
				row["lv"] = level_text(g.q, g.q)
			if g.mark:
				row["got"] = g.got
			out.gifts.append(row)
	for w in v.wild:
		var shown: Array = []
		for mon in w.mons:
			if is_revealed(revealed, v.key, mon.id):
				shown.append({"s": mon.s, "name": mon.name, "lv": level_text(mon.lo, mon.hi), "p": mon.p})
		out.wild.append({"label": w.label, "n": w.mons.size(), "mons": shown})
	return out
