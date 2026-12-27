# SPDX-License-Identifier: GPL-3.0-or-later

## Recent partners, kept on this machine in user://portal.cfg (section "friends"): no accounts, nothing on the server.
## The relay cannot tell who someone is, so a "friend" is the room you played in together: a name you can change, the
## relay it was on and the room code. "Play again" joins that room, which works while it is still open (the relay deletes
## a room when it empties; if it is gone, the portal says so and offers a new room).
extends RefCounted

const Lang := preload("res://lang.gd")
const SlotStore := preload("res://slot_store.gd")

const SECTION := "friends"
const MAX := 20
const MAX_BLOCKED := 100

# newest first: {name, server, room, last, local, pair?, secret?, seat?, vk?}. secret = the pair's own 64 hex digits for an online server
# (meet_request), seat and vk = this device's seat in that room; secret and vk are never shown and never logged. pair = the pair id of the joint checkpoints played with this partner (the slot
# picker selects the game slot whose checkpoints hold it). A partner of a Local game or a virtual network has local = true and no server or
# room, since the relay lives inside the host's app and is new each time: the pair is what tells them apart (one entry per pair), and
# "play again" looks for the host of that pair's game. What the pair really keeps (the joint save) lives in each player's own save file.
var list: Array = []
## The partners the player blocked, newest first: {name, server, rooms: [codes this device will not join], pair?: the saved game of theirs
## it will not join either}. Without accounts this is all that can be known of them (docs/protocol.md "Blocking a partner"). An entry of
## `list` with gone = true is a host's way back into its own room after blocking somebody there: it is under nobody's name, not shown.
var blocked: Array = []
var _met := {} # the entry of the partner met last, and whether that meeting made it
var _met_is_new := false
var _before := {} # that entry's date (and whether it was hidden) as they were before this meeting, until the partner is known to be theirs
var _sure := {} # {server, room} (or {local}): the partner now in that room is the one of its entry, by the pair's proof or the pair key
var _held := {} # {server, room, k}: a new pair key for a room whose entry has saves with a partner not known to be this one yet

var meeting: Dictionary = {} # {server, room} of the partner "Play again" goes back to with the key; {} otherwise (not saved)
var _seat: Dictionary = {} # the seat the relay gave last: the partner's entry may not be there yet


func load_from(cfg: ConfigFile) -> void:
	list = []
	blocked = []
	var kept: Variant = cfg.get_value(SECTION, "blocked", [])
	if kept is Array:
		for e in kept:
			if e is Dictionary and e.get("server") is String and e.get("rooms") is Array:
				block(str(e.get("name", "Partner")), e.server, e.rooms, str(e.get("pair", "")))
	blocked.reverse() # block() puts each at the front
	var raw: Variant = cfg.get_value(SECTION, "list", [])
	if raw is Array:
		for e in raw:
			if e is Dictionary and e.get("room") is String and e.get("server") is String:
				var f := {"name": str(e.get("name", "Partner")), "server": e.server, "room": e.room, "last": str(e.get("last", "")),
					"local": e.get("local", false) == true}
				if e.get("pair") is String and pair_ok(e.pair):
					f["pair"] = e.pair
				if e.get("secret") is String and secret_ok(e.secret):
					f["secret"] = e.secret
				if (e.get("seat") is int) and (e.seat == 0 or e.seat == 1):
					f["seat"] = e.seat
				if e.get("vk") is String and vk_ok(e.vk):
					f["vk"] = e.vk
				if e.get("door") is String and door_ok(e.door):
					f["door"] = e.door
				if e.get("gone") == true:
					f["gone"] = true
				list.append(f)


func save_to(cfg: ConfigFile) -> void:
	cfg.set_value(SECTION, "list", list)
	cfg.set_value(SECTION, "blocked", blocked)


## Records a block: `rooms` are the codes this device refuses from now on (none for a host in its own room), `pair` the blocked
## player's saved game ("" when the game is this device's own)
func block(name: String, server: String, rooms: Array, pair := "") -> void:
	var codes: Array = []
	for r: Variant in rooms:
		if r is String and door_ok(r) and not codes.has(r):
			codes.append(r)
	var e := {"name": name, "server": server, "rooms": codes}
	if pair_ok(pair):
		e["pair"] = pair
	blocked.push_front(e)
	if blocked.size() > MAX_BLOCKED:
		blocked.resize(MAX_BLOCKED)


## The index in `blocked` that refuses this room of this server, -1 for none
func blocked_room(server: String, room: String) -> int:
	for i in blocked.size():
		if blocked[i].server == server and blocked[i].rooms.has(room):
			return i
	return -1


func blocked_pair(pair: String) -> int:
	if pair != "":
		for i in blocked.size():
			if str(blocked[i].get("pair", "")) == pair:
				return i
	return -1


func unblock(i: int) -> void:
	if i >= 0 and i < blocked.size():
		blocked.remove_at(i)


## A host blocked somebody in its own room: the seat's secret and the invitation code stay (they lead back into the room), the name, the
## pair and the pair key go, and "Play again" no longer lists it. The next partner of that room takes the entry.
func hide(server: String, room: String) -> void:
	var i := find(server, room)
	if i < 0:
		return
	var e: Dictionary = list[i]
	e.erase("pair")
	e.erase("secret")
	e.name = _new_name()
	e["gone"] = true


func find(server: String, room: String, local := false) -> int:
	for i in list.size():
		if list[i].local == local and list[i].server == server and list[i].room == room:
			return i
	return -1


## The entry of a Local game's partner: the one of that pair, else the one whose pair was never known (-1 when there is neither)
func find_local(pair: String) -> int:
	var unknown := -1
	for i in list.size():
		if not list[i].local:
			continue
		var p := str(list[i].get("pair", ""))
		if p == pair:
			return i
		if p == "" and unknown < 0:
			unknown = i
	return unknown


## A partner was in this room: add it (or move it to the top, keeping the name the player gave it). `pair` and `name` are what this device's
## save file knows of a Local game's partner ("" when it does not).
func remember(server: String, room: String, now: String, local := false, pair := "", name := "") -> void:
	if local:
		server = ""
		room = ""
	if not pair_ok(pair):
		pair = ""
	var i := find_local(pair) if local else find(server, room)
	var known := SlotStore.clean_name(name) if local else ""
	_before = {"last": str(list[i].last), "gone": list[i].get("gone", false)} if i >= 0 else {}
	var e: Dictionary = list.pop_at(i) if i >= 0 else {"name": known if known != "" else _new_name(), "server": server, "room": room, "local": local}
	if local and pair != "":
		e["pair"] = pair
	e.erase("gone")
	_met_is_new = i < 0 or (not local and _met_is_new and is_same(e, _met) and not e.has("pair")) # the pair key's own entry, a moment ago
	_met = e
	e.last = now
	_take_seat(e)
	list.push_front(e)
	if list.size() > MAX:
		list.resize(MAX)


# The first "Partner N" nobody in the list has: after one is forgotten, the count would give a name already taken
func _new_name() -> String:
	var n := 1
	while list.any(func(e: Dictionary) -> bool: return e.name == Lang.t("Partner %d") % n):
		n += 1
	return Lang.t("Partner %d") % n


## A pair id is 8 hex digits (lua/lib/checkpoint.lua)
static func pair_ok(pair: String) -> bool:
	return pair.length() == 8 and pair.is_valid_hex_number()


static func secret_ok(secret: String) -> bool:
	return secret.length() == 64 and secret.is_valid_hex_number()


## The secret both partners of an online room were given while connected; true when it changed
func set_secret(server: String, room: String, secret: String) -> bool:
	var i := find(server, room)
	if i < 0 or not secret_ok(secret) or str(list[i].get("secret", "")) == secret:
		return false
	list[i]["secret"] = secret
	return true


## A key the relay just made for this room. The entry of a friend this device has saves with does not take it until the partner is known to
## be them (settled): it waits. True when the list changed
func new_key(server: String, room: String, secret: String, settled_now: bool) -> bool:
	var i := find(server, room)
	if i < 0 or not secret_ok(secret):
		return false
	if settled_now or str(list[i].get("pair", "")) == "" or _is_sure(server, room, false):
		_held = {}
		return set_secret(server, room, secret)
	_held = {"server": server, "room": room, "k": secret}
	return false


## The relay says both hold the same key: the partner in this room is the one of its entry
func same_key(server: String, room: String) -> void:
	_sure = {"server": server, "room": room, "local": false}


## Nobody is with this device now: whoever comes next has shown nothing
func nobody() -> void:
	_sure = {}
	_held = {}


func _is_sure(server: String, room: String, local: bool) -> bool:
	return not _sure.is_empty() and _sure.local == local and (local or (_sure.server == server and _sure.room == room))


## The game knows whose saves these are (docs/protocol.md "Pair proof"): `pair` is the pair the two play as, `other` says that this partner
## is not the one of the saves this device had for them. The entry of a friend is never handed to somebody else: the partner's own entry
## comes to the top, or a new one is made, and the friend's stays as it was. True when the list changed.
func settled(server: String, room: String, pair: String, other: bool, local := false) -> bool:
	var i := _here(server, room, local)
	if i < 0 or not pair_ok(pair):
		return false
	var e: Dictionary = list[i]
	var has := str(e.get("pair", ""))
	if has == pair:
		_sure = {"server": server, "room": room, "local": local}
		_before = {}
		return _take_held(server, room)
	var k := -1
	for j in list.size():
		if j != i and list[j].local == local and str(list[j].get("pair", "")) == pair:
			k = j
	if has == "" and (k >= 0 or not other or _met_is_new or _before.get("gone", false)):
		return _take_held(server, room) # nothing of anybody is in it: set_pair writes the pair, or finds the older entry
	if has != "" and k < 0 and not other and (local or _is_sure(server, room, false)):
		return _take_held(server, room) # the same partner in a new game
	if is_same(e, _met) and not _before.is_empty():
		e.last = _before.last
	var p: Dictionary = list.pop_at(k) if k >= 0 else {"name": _new_name(), "server": server, "room": room, "local": local, "pair": pair}
	p["last"] = Time.get_datetime_string_from_system(false, true)
	if not local:
		p.server = server
		p.room = room
		p.erase("door")
		_take_seat(p)
	p.erase("gone")
	list.push_front(p)
	if list.size() > MAX:
		list.resize(MAX)
	_met = p
	_met_is_new = k < 0
	_before = {}
	_sure = {"server": server, "room": room, "local": local}
	_take_held(server, room)
	return true


# The entry of the partner in this room now, -1 without one
func _here(server: String, room: String, local: bool) -> int:
	if not local:
		return find(server, room)
	for i in list.size():
		if list[i].local and is_same(list[i], _met):
			return i
	return -1


func _take_held(server: String, room: String) -> bool:
	if _held.is_empty() or _held.server != server or _held.room != room:
		return false
	var key: String = _held.k
	_held = {}
	return set_secret(server, room, key)


## "Play again" with the partner of entry `e`: two entries can name one room (settled), and the first is the one its room stands for
func lead(e: Dictionary) -> void:
	for i in list.size():
		if is_same(list[i], e):
			list.push_front(list.pop_at(i))
			return


## What reopens this partner's room days later, when the room code is long gone ({} without a secret). Both send the same
## secret and the server puts them in one room (docs/protocol.md "Pair key and meet").
func meet_request(i: int, proto: int) -> Dictionary:
	if i < 0 or i >= list.size() or list[i].local or not list[i].has("secret"):
		return {}
	var out := {"t": "meet", "k": list[i].secret, "v": proto}
	if list[i].has("seat"):
		out["seat"] = list[i].seat
	if list[i].has("vk"):
		out["sk"] = list[i].vk
	return out


static func door_ok(door: String) -> bool:
	return RegEx.create_from_string("^[A-Z0-9]{1,12}$").search(door) != null


## The host removed somebody from this room (docs/protocol.md "Removing a player"): the pair's key, which they hold, is dropped,
## and `door` is the code that invites from now on. The seat and its secret stay: they still lead back into the room.
func removed_from(server: String, room: String, door: String) -> void:
	var i := find(server, room)
	if i >= 0 and door_ok(door):
		list[i].erase("secret")
		list[i]["door"] = door


## The host removed this player: nothing kept for this room leads back to them
func shut_out(server: String, room: String) -> void:
	var i := find(server, room)
	if i >= 0:
		for k in ["secret", "seat", "vk", "door"]:
			list[i].erase(k)


## The invitation code of a room somebody was removed from, "" for a room whose own code invites
func door_of(server: String, room: String) -> String:
	var i := find(server, room)
	return str(list[i].get("door", "")) if i >= 0 else ""


static func vk_ok(vk: String) -> bool:
	return vk.length() > 0 and vk.length() <= 64 and RegEx.create_from_string("^[A-Za-z0-9_-]+$").search(vk) != null


## What "pairkey" says this device holds for that room's partner: the SHA-256 of the key, "" without one
func have_of(server: String, room: String) -> String:
	if not _held.is_empty() and _held.server == server and _held.room == room:
		return str(_held.k).to_lower().sha256_text()
	var i := find(server, room)
	return str(list[i].secret).to_lower().sha256_text() if i >= 0 and list[i].has("secret") else ""


## The seat the relay gave in `room` (with its secret): kept in the partner's entry, now or when remember() makes it
func set_seat(server: String, room: String, seat: int, vk: String) -> void:
	_seat = {"server": server, "room": room, "seat": seat, "vk": vk}
	var i := find(server, room)
	if i >= 0:
		_take_seat(list[i])


func _take_seat(e: Dictionary) -> void:
	if _seat.is_empty() or e.local or e.server != _seat.server or e.room != _seat.room:
		return
	if _seat.seat == 0 or _seat.seat == 1:
		e["seat"] = _seat.seat
	if vk_ok(_seat.vk):
		e["vk"] = _seat.vk


## The relay made the pair's room again under another code: the same partner, not a new one
func move(server: String, from: String, to: String) -> bool:
	var i := find(server, from)
	if i < 0 or to == "" or from == to:
		return false
	var e: Dictionary = list[i]
	var j := find(server, to)
	if j >= 0:
		list.remove_at(j)
	e.room = to
	e.erase("door") # the new room has removed nobody: its own code invites
	return true


## The pair id this partner's game uses (from the status line's checkpoints); true when it changed
func set_pair(server: String, room: String, pair: String, local := false) -> bool:
	if local:
		return _set_local_pair(pair)
	var i := find(server, room)
	if i < 0 or not pair_ok(pair) or str(list[i].get("pair", "")) == pair:
		return false
	var e: Dictionary = list[i]
	if str(e.get("pair", "")) == "": # a new room's first joint save: an older entry with this pair is the same partner, met through another code
		for k in list.size():
			var old: Dictionary = list[k]
			if k != i and not old.local and str(old.get("pair", "")) == pair:
				e.name = old.name # what the player called them
				list.remove_at(k) # its room is behind: the new one is where they play now
				break
	e["pair"] = pair
	return true


# The partner met last turns out to play this pair's game. When that pair has an entry already, it is the same partner: that one moves to
# the top, and the entry this meeting made goes.
func _set_local_pair(pair: String) -> bool:
	var i := -1
	for k in list.size():
		if is_same(list[k], _met):
			i = k
	if i < 0 or not _met.local or not pair_ok(pair) or str(_met.get("pair", "")) == pair:
		return false
	var j := find_local(pair)
	if j < 0 or str(list[j].get("pair", "")) != pair:
		_met["pair"] = pair
		return true
	var e: Dictionary = list[j]
	e.last = _met.last
	list.remove_at(j)
	if _met_is_new:
		list.erase(_met)
	list.push_front(e)
	_met = e
	_met_is_new = false
	return true


func rename(i: int, name: String) -> void:
	var n := SlotStore.clean_name(name)
	if i >= 0 and i < list.size() and n != "":
		list[i].name = n


func forget(i: int) -> void:
	if i >= 0 and i < list.size():
		list.remove_at(i)
