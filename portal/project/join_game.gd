# SPDX-License-Identifier: GPL-3.0-or-later

## The rules of joining a game for the first time, as plain functions so a check
## covers them with no scene: where the code field goes above the on-screen keyboard, which of the joiner's games a QR or a beacon names,
## what to say when that game is not in the library, and the save file a first join creates (its name, partner, role and the host's address).
## The screen is local_game.gd in its join_only mode; main.gd wires it to the library and the slot store.
extends RefCounted

const SlotStore := preload("res://slot_store.gd")
const RomLibrary := preload("res://rom_library.gd")
const RomHacks := preload("res://rom_hacks.gd")
const HackLibrary := preload("res://hack_library.gd")
const Lang := preload("res://lang.gd")
const Portal := preload("res://portal.gd")

const KEYBOARD_GAP := 16.0 # room kept between the field and the keyboard's top edge
const SEARCH_S := 6.0 # how long a typed code is looked for on the Wi-Fi before the screen says nobody holds it


## How far the page must move up (pixels, >= 0) so that `field` (its rect in the view's coordinates) ends above the keyboard, which covers the
## bottom `keyboard_h` pixels of a view `view_h` high. 0 when there is no keyboard or the field is already clear of it.
static func keyboard_shift(field: Rect2, view_h: float, keyboard_h: float) -> float:
	if keyboard_h <= 0.0:
		return 0.0
	return maxf(0.0, field.end.y + KEYBOARD_GAP - (view_h - keyboard_h))


## The entry of `games` ([{sha1, name, id}]: the library's ROMs, and the stored hacks with their record id) that a game identity names: a ROM's
## sha1 or a hack's id. {} when the joiner does not have it.
static func find_game(game_id: String, games: Array) -> Dictionary:
	if game_id == "":
		return {}
	for g: Dictionary in games:
		if str(g.get("sha1", "")) == game_id or (str(g.get("id", "")) != "" and str(g.id) == game_id):
			return g
	return {}


## What the portal knows of a game identity by itself: {name, hack (bool), base (the original ROM a hack needs, in the player's language)}, {} for an unknown one
static func catalog(game_id: String) -> Dictionary:
	for r: Dictionary in RomLibrary.SUPPORTED:
		if str(r.sha1) == game_id:
			return {"name": str(r.name), "hack": false, "base": ""}
	for h: Dictionary in RomHacks.HACKS:
		if str(h.id) == game_id or str(h.sha1) == game_id:
			return {"name": str(h.name), "hack": true, "base": HackLibrary.label_of(str(h.base)) if h.has("base") else ""}
	return {}


## The original ROM (its sha1) a hack game identity is made from, "" for a ROM or an unknown identity
static func base_sha1(game_id: String) -> String:
	for h: Dictionary in RomHacks.HACKS:
		if str(h.id) == game_id or str(h.sha1) == game_id:
			return str(h.get("base", ""))
	return ""


## The steps for a game the joiner lacks, under "You do not have this game": the exact game and version, and for a hack the original ROM
## it is made from
static func missing_steps(game_id: String) -> Array:
	var c := catalog(game_id)
	if c.is_empty() and SlotStore.sha_ok(game_id): # a modified game the host plays: the same file or nothing
		return [Lang.t("This code belongs to a modified game: get the same file your partner plays."), Lang.t("Choose Add it and pick that file.")]
	if c.is_empty():
		return [Lang.t("The game this code belongs to is not one this version of the app knows. Update the app on this device.") + " " + Portal.newest_line(),
			Lang.t("Update the app on your partner's device."), Lang.t("Join again.")]
	if c.hack:
		var steps := []
		if c.base != "":
			steps.append(Lang.t("Have %s in your library: the ROM hack is made from it.") % c.base)
		steps.append(Lang.t("Add the patch file of the ROM hack %s.") % c.name)
		if steps.size() < 2:
			steps.push_front(Lang.t("Choose Add it."))
		steps.append(Lang.t("If your %s file is already patched, choose that file: nothing else is needed.") % c.name)
		return steps
	return [Lang.t("Choose Add it."), Lang.t("Pick %s on this device.") % c.name]


## The settings.peer_cfg key the host's rules notice is shown for ("" = none): never on the first run of a joined game, which took the host's rules on the way in
static func peer_notice_key(first_join_run: bool, peer_cfg: Variant) -> String:
	if first_join_run or not (peer_cfg is Dictionary):
		return ""
	return "%s|%s" % [peer_cfg.get("mine", ""), peer_cfg.get("theirs", "")]


## The first free save file of a game's rows (SlotStore.list), 0 when all six are taken
static func first_free(rows: Array) -> int:
	for r in rows:
		if not r.configured and not r.has_game:
			return int(r.slot)
	return 0


## What every route hands the join once it has found the host, whatever the route (the beacon, a typed code, a scanned QR, Continue, Rejoin):
## {server "host:port", room, key (the room's current join secret), pair, name (the host's profile name), game, ssid, gname (the host's name for
## the game, "" from an older host), find (the host's find word, "" = it has none)}. The pair, the word and the names are cleaned here. `find`
## is only there when the host said something of it (null = nothing came from it, so what the save file keeps stays).
static func found(server: String, room: String, key: String, pair: String, partner: String, game: String, ssid := "", gname := "", find: Variant = null, own := false) -> Dictionary:
	var out := {"server": server, "room": room, "key": key, "pair": clean_pair(pair), "name": SlotStore.clean_name(partner), "game": game, "ssid": ssid,
		"gname": SlotStore.clean_name(gname)}
	if find != null:
		out["find"] = clean_pair(str(find))
	if own: # the host has Each player in their own language on
		out["own"] = true
	return out


## The name the host gave a game, as its slot keeps it ("" when the slot has none): what the beacon and the QR tell the guest
static func host_label(store: SlotStore, cfg: ConfigFile, sha1: String, slot: int) -> String:
	return SlotStore.clean_name(str(store.get_slot(sha1, slot, cfg).get("name", "")))


## A new pair id for a game: 8 lower-case hex digits, the shape lua/lib/checkpoint.lua valid_pair accepts. The host's portal makes it when the
## game is created, so every route a guest joins by can name the game (docs/protocol.md "The pair id").
static func new_pair() -> String:
	var b := Crypto.new().generate_random_bytes(4) # the engine's secure source: a pair id is a secret a guest must not be able to guess
	return "%02x%02x%02x%02x" % [b[0] & 0x7f, b[1], b[2], b[3]] # the same 8-hex shape and 31-bit range as before


## The host's pair id for its slot: the one the record keeps; else, for a game with no checkpoints yet, a new one stored at once (the game
## has an identity from the moment it exists). "" when the slot has no record, or already holds checkpoints of a pair the record never
## learnt (Lua keeps that one and the portal learns it from the status). An existing pair always wins.
static func host_pair(store: SlotStore, cfg: ConfigFile, sha1: String, slot: int, has_checkpoints: bool) -> String:
	var rec := store.get_slot(sha1, slot, cfg)
	if rec.is_empty():
		return ""
	var have := clean_pair(str(rec.get("pair", "")))
	if have != "" or has_checkpoints:
		return have
	have = new_pair()
	store.update(sha1, slot, {"pair": have}, cfg)
	return have


## A pair id as it is kept ("" when it is not 8 hex digits: an older host sends none)
static func clean_pair(raw: String) -> String:
	raw = raw.strip_edges().to_lower()
	return raw if raw.length() == 8 and raw.is_valid_hex_number() else ""


## The find word of a pair on the host ("" = it never removed anybody from that game): the pair id alone no longer leads to the host, the
## asker must say this word too. A new one at every removal (screens/game_flow.gd _remove_player; docs/protocol.md "Removing a player").
static func find_word(cfg: ConfigFile, pair: String) -> String:
	var words: Variant = cfg.get_value("portal", "find_words", {})
	return clean_pair(str(words.get(pair, ""))) if words is Dictionary else ""


## The save file a found host's game belongs to, 0 when there is none yet: the guest slot with the same pair id; else, for a slot that never
## learnt a pair (an older save), the only guest slot with the same partner and an address. Never a host slot, never a guess between two.
static func resolve_slot(store: SlotStore, cfg: ConfigFile, sha1: String, found_info: Dictionary) -> int:
	var pair := clean_pair(str(found_info.get("pair", "")))
	var who := SlotStore.clean_name(str(found_info.get("name", "")))
	var slots: Dictionary = store.load_store(sha1, cfg).slots
	var loose: Array[int] = []
	for k in slots:
		var rec: Dictionary = slots[k]
		var n := int(k)
		var kind := str(rec.get("kind", ""))
		if (kind if kind != "" else SlotStore.legacy_kind(n)) != SlotStore.KIND_TOGETHER or str(rec.get("role", ROLE_GUEST)) == ROLE_HOST:
			continue
		var has := str(rec.get("pair", ""))
		if pair != "" and has == pair:
			return n
		if has == "" and who != "" and SlotStore.clean_name(str(rec.get("partner", ""))) == who and str(rec.get("addr", "")) != "":
			loose.append(n)
	return loose[0] if loose.size() == 1 else 0


## THE join: every route (Wi-Fi the host made, the same Wi-Fi's beacon, a typed code, a scanned QR, My games > Continue, Rejoin) ends here with what
## it found of the host (`found`, see found()). The save file is resolved (resolve_slot) or made through `create` (main.gd's: the same path the New
## game wizard takes, Callable(n, kind) -> "" or a sentence). A new one is named as the host named the game (the game's own title from an older
## host) with the host's profile name as the partner, both suggestions the naming step confirms. A reused one keeps its partner and its name,
## except that the host's current name for the game replaces the guest's copy (the host owns it: docs/protocol.md "The game's name"). The role,
## the pair and the host's address that Continue uses are written either way. Returns {"slot": n, "reused": bool} or {"error": sentence}.
static func join(store: SlotStore, cfg: ConfigFile, sha1: String, game_name: String, found_info: Dictionary, create: Callable) -> Dictionary:
	var n := resolve_slot(store, cfg, sha1, found_info) # the game joined before: the same save file
	var reuse := n > 0
	if not reuse:
		n = first_free(store.list(sha1, cfg))
		if n == 0:
			return {"error": Lang.t("All six save files of %s are full. Delete one in Save files, then join again.") % game_name}
		var why: String = create.call(n, SlotStore.KIND_TOGETHER)
		if why != "":
			return {"error": why}
	var pair := clean_pair(str(found_info.get("pair", "")))
	var host_name := SlotStore.clean_name(str(found_info.get("gname", "")))
	var patch := {"role": "guest", "addr": str(found_info.get("server", "")),
		"hotspot": str(found_info.get("ssid", "")) != ""} # A game joined through a hotspot's QR is rejoined with a scan, not by looking on a Wi-Fi
	if host_name != "":
		patch["name"] = host_name
	elif not reuse:
		patch["name"] = SlotStore.clean_name(game_name)
	var who := SlotStore.clean_name(str(found_info.get("name", "")))
	if who != "" and (not reuse or SlotStore.clean_name(str(store.get_slot(sha1, n, cfg).get("partner", ""))) == ""):
		patch["partner"] = who
	if pair != "":
		patch["pair"] = pair
	if found_info.has("find"): # the host answered: its word, or none any more
		var word := clean_pair(str(found_info.find))
		if word != "" or str(store.get_slot(sha1, n, cfg).get("find", "")) != "":
			patch["find"] = word
	store.update(sha1, n, patch, cfg)
	return {"slot": n, "reused": reuse}


## What Rejoin (the Local game page's last game) hands Continue's search: the saved pairing's pair id, address and whether it was a hotspot
static func rejoin_plan(pairing: Dictionary) -> Dictionary:
	return _with_word({"role": ROLE_GUEST, "partner": "", "pair": clean_pair(str(pairing.get("pair", ""))), "addr": str(pairing.get("server", "")),
		"hotspot": str(pairing.get("ssid", "")) != "", "game": ""}, pairing)


## The host's side: a guest joined its room. The slot records who, the role and the pair when known. The game's name and the partner's are the
## ones the naming step stored: a slot that has no partner yet (a game made before names were asked) takes the guest's profile name.
static func note_guest(store: SlotStore, cfg: ConfigFile, sha1: String, slot: int, guest: String, pair := "") -> void:
	var rec := store.get_slot(sha1, slot, cfg)
	if rec.is_empty():
		return
	var patch := {"role": "host"}
	var who := SlotStore.clean_name(guest)
	if who != "" and SlotStore.clean_name(str(rec.get("partner", ""))) == "":
		patch["partner"] = who
	if pair != "" and str(rec.get("pair", "")) == "":
		patch["pair"] = pair
	store.update(sha1, slot, patch, cfg)


## The pair id of the joint checkpoints is known once the game has run together: kept on the slot record for Continue
static func note_pair(store: SlotStore, cfg: ConfigFile, sha1: String, slot: int, pair: String) -> void:
	if pair != "" and str(store.get_slot(sha1, slot, cfg).get("pair", "")) != pair and store.exists(sha1, slot, cfg):
		store.update(sha1, slot, {"pair": pair}, cfg)


## A host who started from New game reserved its room before the pair existed: once the pair is learnt it is written into that live room's
## entry, so the beacon answers the guest's Continue (which asks by pair id). Returns true when the entry changed.
static func adopt_pair(hosted: Dictionary, room: String, pair: String) -> bool:
	var key := room.to_upper()
	if pair == "" or not hosted.has(key) or str(hosted[key].get("pair", "")) == pair:
		return false
	hosted[key]["pair"] = pair
	return true


## The hosted room that answers a guest asking for `pair` ("" when none holds it live); has_room is Callable(code) -> bool
static func room_of_pair(hosted: Dictionary, pair: String, has_room: Callable) -> String:
	if pair == "":
		return ""
	for code: String in hosted:
		if str(hosted[code].get("pair", "")) == pair and has_room.call(code):
			return code
	return ""


## The room a host screen shows for `pair`: the one this device still holds for it (the host quit to the menu, the app stayed open: the
## partner may be in it, or come back to it), else a new one. keep is Callable(code) -> bool, reserve Callable() -> code.
static func host_room(hosted: Dictionary, pair: String, info: Dictionary, keep: Callable, reserve: Callable) -> String:
	var code := room_of_pair(hosted, pair, keep)
	if code == "":
		code = str(reserve.call())
	if code != "":
		hosted[code] = info # the beacon answers a joiner who types this code, or asks for this pair
	return code


# ---- Continue on a together game card ----

const FIND_S := 6.0 # how long Continue looks for the host on the Wi-Fi before the screen says it is not there
const ROLE_HOST := "host"
const ROLE_GUEST := "guest"


# A Continue plan carries the host's find word only when there is one (lan_find.gd then sends it)
static func _with_word(plan: Dictionary, from: Dictionary) -> Dictionary:
	var word := clean_pair(str(from.get("find", "")))
	if word != "":
		plan["find"] = word
	return plan


## What Continue needs of a together slot's record: {role, partner, pair, addr, hotspot, find}. A slot made before roles were stored is read as
## the guest's when it holds an address, else as the host's.
static func continue_plan(rec: Dictionary) -> Dictionary:
	var role := str(rec.get("role", ""))
	if role != ROLE_HOST and role != ROLE_GUEST:
		role = ROLE_GUEST if str(rec.get("addr", "")) != "" else ROLE_HOST
	return _with_word({"role": role, "partner": SlotStore.clean_name(str(rec.get("partner", ""))), "pair": str(rec.get("pair", "")),
		"addr": str(rec.get("addr", "")), "hotspot": bool(rec.get("hotspot", false))}, rec)


## The line both sides show while the other phone is awaited
static func waiting_text(partner: String) -> String:
	return Lang.t("Waiting for %s...") % partner if partner != "" else Lang.t("Waiting for your partner...")


## The guest's screen when the host's phone made a hotspot: Android gives it a new Wi-Fi name and password at every opening, so one scan it is
static func scan_title(partner: String) -> String:
	return Lang.t("Scan %s's code") % partner if partner != "" else Lang.t("Scan your partner's code")


static func scan_steps(partner: String) -> Array:
	var who := partner if partner != "" else Lang.t("your partner")
	return [Lang.t("Ask %s to open the game on their device and show its code.") % who, Lang.t("Scan it once and you are in."),
		Lang.t("On the same home Wi-Fi no scan is needed: this screen finds them by itself.")]


## The guest looked for the host for FIND_S seconds and nobody answered
static func not_found_title(partner: String) -> String:
	return Lang.t("%s is not here yet") % partner if partner != "" else Lang.t("Your partner is not here yet")


static func not_found_steps(partner: String) -> Array:
	var who := partner if partner != "" else Lang.t("your partner")
	return [Lang.t("Ask %s to open this game and choose Continue.") % who, Lang.t("Check that you are both on the same Wi-Fi."), Portal.firewall_step(),
		Lang.t("Choose %s.") % Lang.t("Try again")]


## The partner's address after a successful Continue: kept for the next time
static func note_addr(store: SlotStore, cfg: ConfigFile, sha1: String, slot: int, addr: String) -> void:
	if addr != "" and str(store.get_slot(sha1, slot, cfg).get("addr", "")) != addr and store.exists(sha1, slot, cfg):
		store.update(sha1, slot, {"addr": addr}, cfg)


## What Continue does with a card: "start" (an alone game just starts), "host" (reopen this device's room) or "guest" (look for the host)
static func route(kind: String, rec: Dictionary) -> String:
	if kind == SlotStore.KIND_ALONE:
		return "start"
	return "host" if str(continue_plan(rec).role) == ROLE_HOST else "guest"
