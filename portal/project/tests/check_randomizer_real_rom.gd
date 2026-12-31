# SPDX-License-Identifier: GPL-3.0-or-later

# the mod's own randomizer through the release's portal on a REAL ROM: English Emerald, English FireRed and Radical Red
# (which has a randomizer of its own, so the mod's needs "rnd_ours"). BetaScope is ON, as the public release ships it. One process per phase:
#   --phase=on      the host seat turns on a few randomizer options with a seed in its settings, the pair starts by the Local game (two real
#                   seats, two real mGBA cores, the real Lua clients), and both cores hold the same randomized tables (starter species, a wild table,
#                   a trainer party), the same spoiler log and the same configuration in the save area, none of them the ROM file's
#   --phase=off     every option off: the pair starts and nothing is written (no table kept, no save area, no log, the starters as in the file)
#   --phase=gated   Radical Red (--patch), "rnd_ours" left off: the options the game runs are listed, and a stored "total" changes nothing in the game
#   --phase=own     Radical Red (--patch), "rnd_ours" on: the same stored options reach the game, which keeps a changed wild table and the seed
# Args after "--": --rom=PATH [--patch=PATH --id=HACK_ID] --phase=on|off|gated|own [--seed=123]. COOP_PORTAL_ROMS is a scratch library.
# Prints "RND name=ok|FAIL detail", "RNDF key=value" (facts the node test compares across phases) and "RND done failed=N".
extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const Settings := preload("res://settings.gd")

const ON := {"rnd_wild": "total", "rnd_starters": "types", "rnd_trainers": "total", "rnd_abilities": "family", "rnd_types": "total",
	"rnd_moves": "type", "rnd_tms": "random", "rnd_evos": "random", "rnd_stats": "shuffle", "rnd_items": "hidden"}
# every randomizer table of the game as "key=count:fnv:kept:first values" (the same digest as harness/scenarios/randomizer-basics.mjs)
const TABLES_LUA := """(function() local tw = require("lib.tweaks"); local m = coop.client.env.mem; local out = {}
  for _, d in ipairs(tw.DATA) do
    if d[1]:find("^rnd_") then
      local l, h, first = d[5](m), 2166136261, {}
      for i, a in ipairs(l) do
        local v = d[4] == 2 and (m.read8(a) | m.read8(a + 1) << 8) or m.read8(a)
        h = ((h ~ v) * 16777619) & 0xFFFFFFFF
        if i <= 8 then first[#first + 1] = v end
      end
      out[#out + 1] = string.format("%s=%d:%08x:%d:%s", d[1], #l, h, m.read8(tw.BACKUP + 0x1F00 + d[3] // 0x100) == 1 and 1 or 0, table.concat(first, "/"))
    end
  end
  return table.concat(out, ";") end)()"""
const LOG_LUA := """(function() local rnd = require("lib.randomizer"); local t = rnd.log_text(coop.client.tweaks, coop.client:_rules(), coop.client.env.mem)
  local h = 2166136261; for i = 1, #t do h = ((h ~ t:byte(i)) * 16777619) & 0xFFFFFFFF end
  local head = t:sub(1, 60):gsub("\\n", "|")
  return #t .. ":" .. string.format("%08x", h) .. ":" .. head end)()"""
const SAVE_LUA := """(function() local rnd = require("lib.randomizer"); local c = rnd.read(coop.client.save); return c and rnd.signature(c) or "nil" end)()"""
const STARTERS_LUA := """(function() local tw = require("lib.tweaks"); local m = coop.client.env.mem; local out = {}
  for _, d in ipairs(tw.DATA) do if d[1] == "rnd_starters" then for _, a in ipairs(d[5](m)) do out[#out + 1] = a end end end
  return table.concat(out, ",") end)()"""

# the rules as the game applies them: on Radical Red every option reads "off" unless "rnd_ours" is on
# Radical Red's seed save stands past the first Pokemon, where a game keeps the randomizer it began with: the flag is cleared
# in the running game, so the run sees a game not started yet
const UNSTART := """(function() local K = require("data.symbols").const; coop.client.save:write_flag(K.FLAG_SYS_POKEMON_GET, 0); return "ok" end)()"""
const STARTED := """(function() local K = require("data.symbols").const; return tostring(coop.client.save:flag(K.FLAG_SYS_POKEMON_GET)) end)()"""
# what the game was given, before the gate
const STORED := """(function() local p = coop.client.pair.rules or {}; return table.concat({tostring(p.rnd_ours), tostring(p.rnd_wild), tostring(p.rnd_seed)}, " ") end)()"""
const EFFECTIVE := """require("lib.randomizer").effective(coop.client:_rules())"""

var failed := 0
var shell: Control
var args := {}


func ok(name: String, cond: bool, detail := "") -> void:
	print("RND %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 400)])
	if not cond:
		failed += 1


const KEY_A := 1
const KEY_START := 8
const KEY_RIGHT := 16
const KEY_LEFT := 32
const KEY_UP := 64
const KEY_DOWN := 128


# frames driven by hand (the seat's own loop held), as check_play_alone_real_rom.gd does
func pump(m: Node, n: int, mask := 0) -> void:
	for i in n:
		m.core.set_keys(mask)
		m.core.run_frame()
		m.core.take_audio()
		if i % 20 == 19:
			await process_frame


func overworld(m: Node) -> bool:
	return lv(m, "coop.client.save:overworld()") == "true"


# Continue from the title screen to the overworld with the keys (the randomizer is applied only to a game that stands in it)
func into_game(m: Node) -> bool:
	m._as_seat()
	m.app_paused = true
	var got := false
	for i in 40:
		if overworld(m):
			got = true
			break
		await pump(m, 4, KEY_A if i % 2 == 0 else KEY_START)
		await pump(m, 36, 0)
	m.app_paused = false
	Seats.current = 0
	return got


# a seat's slot for a pair game holds the seed save (a character standing in the overworld before the first Pokemon, harness/scenarios/play-alone-seed-game.mjs)
func seed_slot(m: Node) -> bool:
	m.selected_rom = shell.mains[0].selected_rom
	var seed := FileAccess.get_file_as_bytes(args.sav)
	if seed.size() < 131072:
		return false
	# the slot a pair game takes with nothing saved yet, kept for the start (a saved game would move the choice to another slot, whose
	# settings are the device's template for it, not the options the host just chose)
	var slot: int = m._kind_slot("together")
	m.slot_pick = slot
	var dst: String = ProjectSettings.globalize_path(m.library.save_path(m.selected_rom, slot))
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	var fw := FileAccess.open(dst, FileAccess.WRITE)
	fw.store_buffer(seed)
	fw.close()
	# a slot holding a save has a record by now ("migrated", every value its default): the options the host chose go into the record,
	# as the portal's slot screen would write them
	var why: String = m._slot_store().update(m.selected_rom, slot, {"settings": shell.mains[0].settings.slot_values()}, m.cfg)
	fact("seed_slot", "slot=%d record=%s" % [slot, why if why != "" else "updated"])
	return why == "" and m.library.save_info(m.selected_rom, slot).saved


func fact(key: String, value: String) -> void:
	print("RNDF %s=%s" % [key, value])


func _init() -> void:
	BetaScope.active = true
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else ""
	run()


func finish() -> void:
	print("RND done failed=%d" % failed)
	if shell != null:
		shell.quit_both()
	quit(1 if failed > 0 else 0)


func run_for(ms: int) -> void:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		await process_frame
		OS.delay_msec(5)


# a value of the game's own Lua (run_lua only says whether the chunk ran): logged and read back one frame later. The seat's own
# frames are held while it is read so the portal does not take the log line first.
func lv(m: Node, expr: String) -> String:
	m.core.take_logs()
	m.core.run_lua('console:log("RNDVAL " .. tostring(%s))' % expr)
	m.core.run_frame()
	var v := ""
	for line in m.core.take_logs():
		if line.contains("RNDVAL "):
			v = line.substr(line.find("RNDVAL ") + "RNDVAL ".length()).strip_edges()
	return v


# every fact of one seat's game, read with its frames held
func read_seat(m: Node, starters := true) -> Dictionary:
	m._as_seat()
	m.app_paused = true
	var out := {
		"tables": lv(m, TABLES_LUA),
		"log": lv(m, LOG_LUA),
		"save": lv(m, SAVE_LUA),
		"starter_addrs": lv(m, STARTERS_LUA) if starters else "",
		"wild_rule": lv(m, EFFECTIVE + ".rnd_wild"),
		"seed_rule": lv(m, EFFECTIVE + ".rnd_seed"),
		"starters_rule": lv(m, EFFECTIVE + ".rnd_starters"),
	}
	m.app_paused = false
	Seats.current = 0
	return out


func table_of(tables: String, key: String) -> String:
	for part in tables.split(";"):
		if part.begins_with(key + "="):
			return part.substr(key.length() + 1)
	return ""


# the save's configuration with nothing chosen: no area at all, or one whose seed is 0 and every option off
func save_is_off(sig: String) -> bool:
	if sig == "nil":
		return true
	var parts := sig.split(",")
	for i in range(1, parts.size()):
		if parts[i] != "off":
			return false
	return parts[0] == "0"


# the options of ON, and the texts that name the starters, which follow the starters (no option of their own)
# no option of the configuration is on, whatever its seed
func options_off(sig: String) -> bool:
	return sig == "nil" or Array(sig.split(",")).slice(1).all(func(v: String) -> bool: return v == "off" or v == "0")

func chosen(key: String) -> bool:
	# a table with no option of its own follows the one that rewrites it: the starters' texts, and a random trainer Pokemon's moves
	return ON.has(key) or (key == "rnd_starter_texts" and ON.has("rnd_starters")) or (key == "rnd_trainer_moves" and ON.has("rnd_trainers"))


# the options turned on keep their table's original, the ones left off (trades, TM moves, statics, shops) write nothing
func kept_as_chosen(tables: String) -> bool:
	var n := 0
	for part in tables.split(";"):
		if part.is_empty():
			continue
		n += 1
		var key: String = part.split("=")[0]
		if int(part.split("=")[1].split(":")[2]) != (1 if chosen(key) else 0):
			return false
	return n >= 10


# the tables kept_as_chosen refuses, for the check's own line
func not_as_chosen(tables: String) -> String:
	var out: Array[String] = []
	for part in tables.split(";", false):
		if int(part.split("=")[1].split(":")[2]) != (1 if chosen(part.split("=")[0]) else 0):
			out.append(part)
	return ", ".join(out)


func all_kept(tables: String, want: int, min_tables := 10) -> bool:
	var n := 0
	for part in tables.split(";"):
		if part.is_empty():
			continue
		n += 1
		if int(part.split("=")[1].split(":")[2]) != want:
			return false
	return n >= min_tables


# the game kept the original of the table `key`: it wrote over it
func table_kept(tables: String, key: String) -> bool:
	var parts := table_of(tables, key).split(":")
	return parts.size() > 2 and parts[2] == "1"


# the species at the starter addresses in the ROM file, as the game would read them before any change
func file_starters(rom_path: String, addrs: String) -> String:
	var rom := FileAccess.get_file_as_bytes(rom_path)
	var out := PackedStringArray()
	for a in addrs.split(","):
		var o := int(a) - 0x08000000
		out.append(str(rom[o] | rom[o + 1] << 8))
	return "/".join(out)


func setup(main: Node) -> bool:
	await process_frame
	if args.get("patch", "") != "":
		main._picked_rom(args.rom)
		await process_frame
		main._picked_patch(args.patch)
		await process_frame
		var stored: Array = main.hacks.list()
		if stored.size() != 1:
			return false
		main.selected_rom = stored[0].sha1
		return true
	var imported: Dictionary = main.library.import_file(args.rom)
	if not imported.has("sha1"):
		return false
	main.selected_rom = imported.sha1
	return true


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://fe3-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	var phase: String = args.get("phase", "on")
	var seed_n := int(args.get("seed", "123"))
	var host: Node = load("res://main.tscn").instantiate()
	root.add_child(host)
	ok("rom_ready", await setup(host))
	if failed > 0:
		finish()
		return
	host._unavailable_of(host.selected_rom) # the scopes of the selected game, as selecting it in the portal sets them
	var s: Settings = host.settings
	var keys: Array = s.catalog.filter(func(e): return Settings.is_rnd(e.id)).map(func(e): return e.id)
	ok("catalog_has_the_randomizer_keys", keys.size() > 10 and keys.has("rnd_seed") and keys.has("rnd_wild"), str(keys.size()))

	if phase == "gated" or phase == "own":
		await run_hack(host, s, keys, phase == "own", seed_n)
		finish()
		return

	# the release offers the randomizer on this game: every key is listed except the choice that exists only where a game has its own
	var listed := true
	for id: String in keys:
		if id != "rnd_ours" and not s.lacks.has(id):
			listed = listed and s.is_listed(id) and not s.is_hidden(id)
	ok("beta_lists_the_randomizer", listed and not s.on_hack() and s.is_listed("rnd_wild") and s.is_listed("rnd_seed") and not s.is_listed("rnd_ours") and not s.randomizer_stand_in())
	if phase == "on":
		var now := "2026-11-16 00:00:00"
		for id: String in ON:
			s.set_value(id, ON[id], now)
		s.set_value("rnd_seed", seed_n, now)
		var sent: Dictionary = s.for_client().rules
		ok("portal_sends_the_chosen_options", sent.get("rnd_wild") == "total" and sent.get("rnd_starters") == "types" and sent.get("rnd_seed") == seed_n, str(sent.get("rnd_wild")))
	else:
		var sent2: Dictionary = s.for_client().rules
		var all_off := true
		for id: String in keys:
			if typeof(sent2.get(id)) == TYPE_STRING and id != "rnd_seed":
				all_off = all_off and sent2[id] == Settings.default_of(id)
		ok("portal_sends_the_defaults_with_everything_off", all_off and sent2.get("rnd_wild") == "off", str(sent2.get("rnd_wild")))

	ok("shell_enters", TwoPlayers.enter(host) == "")
	shell = TwoPlayers.active
	await process_frame
	var seeded := true
	for sm: Node in shell.mains:
		sm._as_seat()
		seeded = seeded and seed_slot(sm)
	Seats.current = 0
	ok("both_seats_hold_the_seed_save", seeded)
	var tog: String = shell.play_together()
	ok("play_together_starts", tog == "", "%s %s" % [tog, shell.stage])
	var end := Time.get_ticks_msec() + 150000
	var paired := false
	while Time.get_ticks_msec() < end and not paired:
		await process_frame
		OS.delay_msec(5)
		paired = shell.mains.size() == 2 and shell.mains[0].status.get("in_room", false) and shell.mains[1].status.get("in_room", false) and shell.mains[0].core != null and shell.mains[1].core != null
	ok("both_games_start_paired", paired, "stage %s" % shell.stage)
	if not paired:
		finish()
		return

	var in_a: bool = await into_game(shell.mains[0])
	var in_b: bool = await into_game(shell.mains[1])
	ok("both_games_continue_to_the_overworld", in_a and in_b, "%s %s" % [in_a, in_b])

	# the tables settle once the rules reached both games and the plan was applied (every 8 frames): wait for them, 120 s at most
	var a := {}
	var b := {}
	end = Time.get_ticks_msec() + 120000
	var spent := 0
	while Time.get_ticks_msec() < end:
		await run_for(1500)
		a = read_seat(shell.mains[0])
		b = read_seat(shell.mains[1])
		spent += 1
		if phase == "on" and kept_as_chosen(a.tables) and kept_as_chosen(b.tables) and a.save != "nil" and b.save != "nil":
			break
		if phase == "off" and spent >= 20 and a.tables != "" and b.tables != "": # nothing to wait for: give it 30 s to prove it stays untouched
			break
	await run_for(1500)
	a = read_seat(shell.mains[0])
	b = read_seat(shell.mains[1])
	for k in ["tables", "log", "save", "starter_addrs", "wild_rule", "seed_rule", "starters_rule"]:
		fact("1.%s" % k, str(a[k]))
		fact("2.%s" % k, str(b[k]))
	ok("both_cores_report_every_table", a.tables.count(";") >= 9 and b.tables.count(";") >= 9, a.tables.substr(0, 200))
	if phase == "on":
		ok("rules_reached_the_guest", b.wild_rule == "total" and a.wild_rule == "total" and b.seed_rule == str(seed_n) and a.seed_rule == str(seed_n) and b.starters_rule == "types", "%s %s %s" % [b.wild_rule, b.seed_rule, b.starters_rule])
		ok("every_chosen_table_changed_and_the_others_not_in_both_cores", kept_as_chosen(a.tables) and kept_as_chosen(b.tables), "not as chosen: %s | %s" % [not_as_chosen(a.tables), not_as_chosen(b.tables)])
		ok("both_cores_hold_the_same_tables", a.tables == b.tables, "%s | %s" % [a.tables.substr(0, 400), b.tables.substr(0, 400)])
		for key in ["rnd_starters", "rnd_wild", "rnd_trainers"]:
			ok("same_%s_in_both_cores" % key, table_of(a.tables, key) != "" and table_of(a.tables, key) == table_of(b.tables, key), "%s | %s" % [table_of(a.tables, key), table_of(b.tables, key)])
		var orig := file_starters(args.rom, a.starter_addrs)
		var live: String = table_of(a.tables, "rnd_starters").split(":")[3]
		ok("starters_are_not_the_roms", orig != live and live != "", "%s vs %s" % [orig, live])
		fact("rom_starters", orig)
		ok("same_spoiler_log_in_both_cores", a.log == b.log and int(a.log.split(":")[0]) > 2000 and a.log.contains("Randomizer spoiler log|Seed %d" % seed_n), "%s | %s" % [a.log, b.log])
		ok("same_save_configuration_in_both_cores", a.save != "nil" and a.save == b.save, "%s | %s" % [a.save, b.save])
	else:
		ok("nothing_kept_with_every_option_off", all_kept(a.tables, 0) and all_kept(b.tables, 0), "%s | %s" % [a.tables.substr(0, 300), b.tables.substr(0, 300)])
		ok("save_area_holds_no_option_with_every_option_off", save_is_off(a.save) and save_is_off(b.save), "%s %s" % [a.save, b.save])
		ok("no_spoiler_log_with_every_option_off", int(a.log.split(":")[0]) == 0 and int(b.log.split(":")[0]) == 0, "%s | %s" % [a.log, b.log])
		var orig2 := file_starters(args.rom, a.starter_addrs)
		ok("starters_are_the_roms_with_every_option_off", orig2 == table_of(a.tables, "rnd_starters").split(":")[3] and orig2 == table_of(b.tables, "rnd_starters").split(":")[3], orig2)
		ok("rules_are_off_in_both_cores", a.wild_rule == "off" and b.wild_rule == "off", "%s %s" % [a.wild_rule, b.wild_rule])
		fact("rom_starters", orig2)
	finish()


# Radical Red (the hack the release offers): the mod's randomizer is offered and off; only "rnd_ours" lets the stored options act
func run_hack(host: Node, s: Settings, keys: Array, ours: bool, seed_n: int) -> void:
	ok("selected_game_is_a_hack", s.on_hack() and str(s.scopes[0]) == "rr41", str(s.scopes))
	s.lacks = host._lacks_of(host.selected_rom) # as the screens do before they show or start a game
	var right := true
	for id: String in keys:
		var lacked: bool = s.lacks.has(id)
		right = right and s.is_hidden(id) == lacked and (lacked or s.is_listed(id))
	ok("the_options_the_hack_runs_are_offered", right and s.ours_offered() and s.randomizer_stand_in() and s.values.rnd_ours == "off", str(s.lacks))
	# the slot holds the seed save (a character standing in the overworld), so the game can reach the map where the plan would be applied
	var seed := FileAccess.get_file_as_bytes(args.sav)
	ok("hack_seed_save_read", seed.size() >= 131072, str(seed.size()))
	var slot: int = host._kind_slot("alone")
	var dst: String = ProjectSettings.globalize_path(host.library.save_path(host.selected_rom, slot))
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	var fw := FileAccess.open(dst, FileAccess.WRITE)
	fw.store_buffer(seed)
	fw.close()
	# the choice is stored in that slot's own record, as Settings does for the game picked: a start reads the slot's values
	s.bind_slot(host.roms_ctl._slot_store(), host.selected_rom, slot, "alone", host.cfg)
	var now := "2026-11-16 00:00:00"
	for id: String in ON:
		s.set_value(id, ON[id], now)
	s.set_value("rnd_seed", seed_n, now)
	if ours:
		s.set_value("rnd_ours", "on", now)
	host.roms_ctl._save_cfg()
	var sent: Dictionary = s.for_client().rules
	ok("portal_sends_the_choice", sent.get("rnd_ours") == ("on" if ours else "off") and sent.get("rnd_wild") == "total" and sent.get("rnd_moves") == "off", "%s %s %s" % [sent.get("rnd_ours"), sent.get("rnd_wild"), sent.get("rnd_moves")])
	host.slot_pick = slot
	host._play_alone(true)
	ok("hack_game_starts", host.core != null)
	if host.core == null:
		return
	await run_for(4000)
	# the title screen: the tables as the game holds them before anything could be applied (the baseline of this run)
	var t0 := read_seat(host, false)
	var in_game: bool = await into_game(host)
	ok("hack_game_continues_to_the_overworld", in_game)
	if not in_game:
		return
	# FireRed puts the save's flags back when its "previously on your quest" replay ends, so the clear is repeated until it holds
	for i in 4:
		lv(host, UNSTART)
		await run_for(5000)
		if lv(host, STARTED) == "0":
			break
	await run_for(5000)
	ok("hack_game_has_not_started", lv(host, STARTED) == "0")
	var r := read_seat(host, false)
	var got := lv(host, STORED)
	ok("hack_game_received_the_choice", got == "%s total %d" % ["on" if ours else "off", seed_n], got)
	if ours:
		var end := Time.get_ticks_msec() + 120000
		while Time.get_ticks_msec() < end and not (table_kept(r.tables, "rnd_wild") and r.save != "nil"):
			await run_for(1500)
			r = read_seat(host, false)
		fact("hack.tables", r.tables)
		ok("hack_game_holds_the_mods_rules", r.wild_rule == "total" and r.seed_rule == str(seed_n), "%s %s" % [r.wild_rule, r.seed_rule])
		ok("hack_game_changed_the_wild_table", table_kept(r.tables, "rnd_wild"), r.tables.substr(0, 400))
		ok("hack_save_holds_the_seed", r.save.begins_with("%d," % seed_n), r.save)
		return
	fact("hack.tables", r.tables)
	ok("hack_game_holds_the_rules_off", r.wild_rule == "off" and r.starters_rule == "off", "%s %s" % [r.wild_rule, r.starters_rule])
	# the save may hold the typed seed: with every option off it draws nothing
	ok("hack_game_changed_no_mod_table", all_kept(r.tables, 0, 1) and options_off(r.save), "%s | %s" % [r.tables.substr(0, 300), r.save])
	# every table the randomizer could touch is byte for byte what the title screen held (same count, digest and first values)
	ok("overworld_tables_equal_the_title_ones", r.tables == t0.tables, "%s | %s" % [t0.tables.substr(0, 300), r.tables.substr(0, 300)])
	# walk on the map, then read again
	host.app_paused = true
	host._as_seat()
	for key in [KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_UP]:
		await pump(host, 24, key)
		await pump(host, 30)
	host.app_paused = false
	Seats.current = 0
	await run_for(4000)
	var r2 := read_seat(host, false)
	ok("still_nothing_changed_later", r2.tables == t0.tables and all_kept(r2.tables, 0, 1) and r2.wild_rule == "off" and r2.log.begins_with("0:"), "%s %s" % [r2.tables.substr(0, 200), r2.log])
