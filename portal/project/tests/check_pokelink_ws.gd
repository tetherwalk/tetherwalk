# SPDX-License-Identifier: GPL-3.0-or-later

# The Godot half of the fake Pokélink theme test (phase portal/pokelink.test.mjs): a headless OBS server with the Pokélink switch
# on, serving a fixed feed (the "feed" of portal/pokelink.golden.json) on a loopback port. The Node test is the theme: a raw socket that
# sets its own Origin, does the v2 handshake and decodes what comes back. It steers this script through a command file, one word a line:
#   change  -> this player's first Pokémon loses HP (a new Party) and one more of them falls (a PokemonDeath and a GraveyardUpdate)
#   hp <n>  -> this player's first Pokémon has n HP (the rate test sends several within a quarter second)
#   hoenn   -> both players' parties become Pokémon numbered past 251 (the game's own numbers), the second one's first being an egg
#   off     -> the switch goes off (live sockets are closed, a new one is refused)
#   quit
# Prints "PLWS ready <port>" when listening and "PLWS done" at the end. Never run by the portal; excluded from the export (tests/).
# Usage: godot --headless --path portal/project --script res://tests/check_pokelink_ws.gd -- --golden=<path> --cmd=<path>
extends SceneTree

const BetaScope := preload("res://beta_scope.gd")

const ObsControl := preload("res://obs_control.gd")

var control: Node = null
var feed := {}
var cmd_path := ""
var done_lines := 0


func _initialize() -> void:
	BetaScope.active = false # this check covers what the code keeps, not the public release's offer (BetaScope; the offer is pinned in ui/check_ui_core.gd beta_scope_checks)
	Engine.max_fps = 120 # a headless loop runs as fast as it can otherwise
	var golden := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--golden="):
			golden = a.substr(9)
		elif a.begins_with("--cmd="):
			cmd_path = a.substr(6)
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(golden))
	if not data is Dictionary or not data.get("feed") is Dictionary:
		print("PLWS error no golden feed at %s" % golden)
		quit(2)
		return
	feed = data.feed
	feed["live"] = true
	control = ObsControl.new()
	root.add_child(control)
	var cfg := ConfigFile.new()
	cfg.set_value("obs", "pokelink", true)
	cfg.set_value("obs", "local_theme", true) # a theme opened from a local file (Origin null) is an opt-in
	control.setup(cfg, "") # no path: nothing is saved
	control.server.feed_provider = func() -> Dictionary: return feed
	var port := 41000 + (OS.get_process_id() % 4000)
	for i in 20:
		control.set_port(port + i)
		control.set_enabled(true)
		if control.is_on():
			break
	if not control.is_on() or not control.server.pokelink:
		print("PLWS error could not listen")
		quit(2)
		return
	print("PLWS ready %d" % control.server.port)


func _process(_dt: float) -> bool:
	if cmd_path == "" or not FileAccess.file_exists(cmd_path):
		return false
	var lines := FileAccess.get_file_as_string(cmd_path).split("\n", false)
	while done_lines < lines.size():
		var c := lines[done_lines].strip_edges()
		done_lines += 1
		if c == "change":
			var mon: Dictionary = feed.me.party[0]
			mon.hp = maxi(1, int(mon.hp) - 7)
			var fallen: Dictionary = feed.me.party[1].duplicate()
			fallen["side"] = "me"
			fallen["area"] = "Route 104"
			fallen["pid"] = 4242
			feed.graveyard.append(fallen)
		elif c.begins_with("hp "):
			feed.me.party[0].hp = int(c.substr(3))
		elif c == "hoenn":
			# the game's own numbers: Torchic 280, Gardevoir 394 / Mudkip 283, Shedinja 303
			feed.me.party = [_mon(280, "TORCHIC"), _mon(394, "GARDEVOIR")]
			feed.partner.party = [_mon(283, "MUDKIP"), _mon(303, "SHEDINJA")]
			feed.partner.party[0].merge({"egg": true, "type_ids": [11], "types": ["WATER"]}, true)
		elif c == "off":
			control.set_pokelink(false)
		elif c == "quit":
			print("PLWS done")
			return true
		print("PLWS did %s" % c)
	return false


func _mon(species: int, name: String) -> Dictionary:
	return {"species": species, "name": name, "nick": "", "level": 5, "hp": 20, "max": 20, "status": [], "shiny": false, "egg": false,
		"pid": species * 1000, "gender": "", "held_item": 0, "type_ids": [], "types": [], "nature_id": -1, "nature": "", "item_name": ""}
