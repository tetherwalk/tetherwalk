# SPDX-License-Identifier: GPL-3.0-or-later

# device smoke entry (tools/device-smoke/): a launch flag, never used by a player. On Android it rides in the intent extra
# `command_line_params` ("--,--smoke=local-host"), on a PC after `--` on the command line. Without the flag nothing here runs.
extends RefCounted
# Actions (added the last two; they drive a solo game with the seat's own set_keys path, never a shortcut into the save):
#   local-host   open Local game, host on this network (no hotspot), tap "Start the game"
#   save-make    a solo game; a bench state is loaded, the money is changed, START > SAVE is played; "SMK-SAVE ok ..." says the battery
#                file holds the game and prints its fingerprint
#   save-resume  a solo game from the power-on screen; A is pressed to CONTINUE; "SMK-RESUME ..." prints the fingerprint of the game
#                the save loaded, for the script to compare with the one save-make printed
#   cp-make a solo game; a bench state is loaded, the money is set to MONEY, "Save now" (coop.cp_save_solo(), the Saves screen's button)
#                keeps a checkpoint, then the money is changed to CHANGED_MONEY; "SMK-CP ok id=<id>" says the index holds the checkpoint
#   cp-load a solo game from the power-on screen; the checkpoint the index names is loaded (coop.cp_load(id), the Saves screen's
#                Load button); "SMK-CPLOADED ..." prints the fingerprint of the game it loaded, for the script to compare with SMK-CPSAVED
#   voice-perm   (voice build) opens Settings > Network and turns the Voice chat switch on (--smoke-voice=enable) or presses Test microphone
#                (--smoke-voice=test); "SMK-VOICE ..." prints what the switch, the microphone test and the system permission ended as
#   my-games     (start flow) no game yet: the lobby's My games cards are counted and Continue is pressed on the first; "SMK-GAMES cards=<n> ..."
#                and "SMK-GAMES played core=true" say what the lobby showed and that the game started
#   pad-probe no game: two synthetic pads (A = device 0, B = device 1) are plugged into this window's gamepad and, every second,
#                the GBA A button is pressed on each through Gamepad.handle (the path check_window_pads.gd uses); "SMK-PAD seat=<n> pad0=<0|1>
#                pad1=<0|1>" says which of them drove the window. --smoke-tick=<device> ticks that pad for this window after TICK_AFTER_S
#                seconds (Settings > Controller's tick); the probe ends itself after PROBE_MAX_S seconds

const ARG := "--smoke="
const STATE_ARG := "--smoke-state="
const ACTIONS := ["local-host", "save-make", "save-resume", "cp-make", "cp-load", "pad-probe", "voice-perm", "my-games"]

# GBA key mask bits (the same as gamepad.gd BITS)
const KEY_A := 1
const KEY_START := 8
const KEY_DOWN := 128
const TICK_ARG := "--smoke-tick="
const TICK_AFTER_S := 3.0 # pad-probe: seconds before the asked pad is ticked
const PROBE_MAX_S := 150.0 # pad-probe ends itself, so a script that dies leaves no window open
const CHANGED_MONEY := 54321 # cp-make changes the money to this after the checkpoint: a load must bring MONEY back
const MONEY := 12345 # the value the save must carry: a new game holds 3000, so only a game loaded from the save shows it


# The action a launch asked for, "" when none (or one this build does not know: a typo must not do something else).
static func action(args: PackedStringArray) -> String:
	for a in args:
		if a.begins_with(ARG):
			var v := a.trim_prefix(ARG)
			return v if v in ACTIONS else ""
	return ""


# The pad (device number) pad-probe ticks for its window: --smoke-tick=<n>; -1 when none was given.
static func tick_device(args: PackedStringArray) -> int:
	for a in args:
		if a.begins_with(TICK_ARG):
			var v := a.trim_prefix(TICK_ARG)
			return int(v) if v.is_valid_int() else -1
	return -1


# The bench state to load before saving (save-make only): --smoke-state=<path>; "" when none was given.
static func state_path(args: PackedStringArray) -> String:
	for a in args:
		if a.begins_with(STATE_ARG):
			return a.trim_prefix(STATE_ARG)
	return ""


# Lua for the core: loads a bench state (the mGBA state file of the harness) through Lua's own io and loadStateBuffer, the way lua/coop_main.lua reads its checkpoints.
# The file is a raw state buffer: tools/device-smoke/png-state.mjs makes one from a harness bench state.
static func load_state_lua(path: String) -> String:
	var p := path.replace("\\", "\\\\").replace("\"", "\\\"")
	return 'local f = io.open("%s", "rb"); if not f then console:log("SMK-STATE nofile") else local s = f:read("a"); f:close(); console:log("SMK-STATE " .. tostring(#s > 0 and emu:loadStateBuffer(s, 0))) end' % p


# Lua that changes the money through the repo's own Save API.
static func set_money_lua(value := MONEY) -> String:
	return 'coop.client.save:set_money(%d); console:log("SMK-MONEY set")' % value


# Lua that logs "<tag> overworld=<bool> money=<n> pos=<group:map:x:y>" of the game now running: the fingerprint of a save.
static func fingerprint_lua(tag: String) -> String:
	return 'local sv = coop.client.save; local p = sv:position(); console:log("%s overworld=" .. tostring(sv:overworld()) .. " money=" .. tostring(sv:money()) .. " pos=" .. (p and (p.group .. ":" .. p.map .. ":" .. p.x .. ":" .. p.y) or "nil"))' % tag


# START > SAVE in the start menu of a new game (BAG, PLAYER, SAVE, OPTION, EXIT: SAVE is two below the top), then A at the first
# question. Each step is [mask, hold seconds, gap seconds].
static func save_steps() -> Array:
	return [[KEY_START, 0.4, 1.5], [KEY_DOWN, 0.4, 0.8], [KEY_DOWN, 0.4, 0.8], [KEY_A, 0.4, 1.5], [KEY_A, 0.4, 1.5]]


# The A press repeated until the battery file holds the game ("overwrite?", then the "saving" and "saved" boxes).
static func more_step() -> Array:
	return [KEY_A, 0.4, 2.0]


# The id of the solo checkpoint an index.json (lib/checkpoint.lua: { v, pairs, solo = [ { id, ... } ] }) names, "" when none.
static func solo_id(index_text: String) -> String:
	var d: Variant = JSON.parse_string(index_text)
	if not d is Dictionary:
		return ""
	var solo: Variant = d.get("hand", []) # "Save now" writes its own entry; the autosave is the fallback
	if not solo is Array or solo.is_empty():
		solo = d.get("solo", [])
	if not solo is Array or solo.is_empty() or not solo[0] is Dictionary:
		return ""
	var id := str(solo[0].get("id", ""))
	var rx := RegEx.new()
	rx.compile("^solo-[0-9]+$")
	return id if rx.search(id) != null else ""


# Lua that loads the solo checkpoint `id` through the Saves screen's own call.
static func cp_load_lua(id: String) -> String:
	return 'console:log("SMK-CPCALL " .. tostring(coop.cp_load("%s")))' % id


# Lua that takes the solo checkpoint through the Saves screen's own "Save now" call.
static func cp_save_lua() -> String:
	return 'console:log("SMK-CPCALL " .. tostring(coop.cp_save_solo()))'
