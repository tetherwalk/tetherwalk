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

# newest first: {name, server, room, last, local, pair?}. pair = the pair id of the joint checkpoints played with this partner (the slot
# picker selects the game slot whose checkpoints hold it). A Local game has one entry (local = true, server and room empty): its relay lives
# inside the host's portal and its Wi-Fi is new each time, so neither the room nor the address can be joined again; "play again" there
# means opening the Local game screen. What the pair really keeps (the joint save) lives in each player's own save file.
var list: Array = []


func load_from(cfg: ConfigFile) -> void:
	list = []
	var raw: Variant = cfg.get_value(SECTION, "list", [])
	if raw is Array:
		for e in raw:
			if e is Dictionary and e.get("room") is String and e.get("server") is String:
				var f := {"name": str(e.get("name", "Partner")), "server": e.server, "room": e.room, "last": str(e.get("last", "")),
					"local": e.get("local", false) == true}
				if e.get("pair") is String and pair_ok(e.pair):
					f["pair"] = e.pair
				list.append(f)


func save_to(cfg: ConfigFile) -> void:
	cfg.set_value(SECTION, "list", list)


func find(server: String, room: String, local := false) -> int:
	for i in list.size():
		if list[i].local == local and list[i].server == server and list[i].room == room:
			return i
	return -1


## A partner was in this room: add it (or move it to the top, keeping the name the player gave it).
func remember(server: String, room: String, now: String, local := false) -> void:
	if local:
		server = ""
		room = ""
	var i := find(server, room, local)
	var e: Dictionary = list.pop_at(i) if i >= 0 else {"name": Lang.t("Partner %d") % (list.size() + 1), "server": server, "room": room, "local": local}
	e.last = now
	list.push_front(e)
	if list.size() > MAX:
		list.resize(MAX)


## A pair id is 8 hex digits (lua/lib/checkpoint.lua)
static func pair_ok(pair: String) -> bool:
	return pair.length() == 8 and pair.is_valid_hex_number()


## The pair id this partner's game uses (from the status line's checkpoints); true when it changed
func set_pair(server: String, room: String, pair: String, local := false) -> bool:
	if local:
		server = ""
		room = ""
	var i := find(server, room, local)
	if i < 0 or not pair_ok(pair) or str(list[i].get("pair", "")) == pair:
		return false
	list[i]["pair"] = pair
	return true


func rename(i: int, name: String) -> void:
	var n := SlotStore.clean_name(name)
	if i >= 0 and i < list.size() and n != "":
		list[i].name = n


func forget(i: int) -> void:
	if i >= 0 and i < list.size():
		list.remove_at(i)
