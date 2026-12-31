-- SPDX-License-Identifier: GPL-3.0-or-later

-- Shared state of the coop client's modules (lib/coop.lua and lib/coop/*.lua): the Coop class table, the tuning constants (M), the
-- notice helper `say`, and the few helpers and tables that more than one module needs. Every module of the client takes what it
-- shares from here, so none of them requires another.
local N = require("lib.names")
local mailbox = require("lib.mailbox")
local loader = require("lib.loader")
local pair = require("lib.pair")
local trade = require("lib.trade")
local strings = require("lib.strings")
local policy = require("lib.flagpolicy")
local invite = require("lib.invite")
local rivalline = require("lib.rivalline")
local rnd = require("lib.randomizer")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const


-- the ghost's commands: they start no script, so a script starting next to them is still a talk (lib/npcs.lua)
local QUIET_CMD = { [mailbox.CMD.SPAWN] = true, [mailbox.CMD.WALK] = true, [mailbox.CMD.WARP] = true, [mailbox.CMD.FACE] = true,
  [mailbox.CMD.REMOVE] = true, [mailbox.CMD.BLOB] = true, [mailbox.CMD.ICON] = true, [mailbox.CMD.DUST] = true, [mailbox.CMD.DOOR] = true }
--- A notice's text from the string table (lib/strings.lua: the ROM's language, English when a key is missing). Every notify in
--- lib/ passes one of these (lua/test/notices_test.lua): a literal would reach the player in English only.
---@param key string string-table key
---@param ... any format arguments
---@return string
local function say(key, ...) return string.format(strings.get(key), ...) end

local SIGNAL_NOTE = { ["no partner"] = "note.signal_nobody", ["wait a moment"] = "note.signal_wait" } -- send_signal's reasons

-- Shared scenes: the one-time story scripts (kind 2 of the one-time table, and 4, a boat's scene until it only sails) and their
-- "done" flag (0 = none). A scene whose
-- flag is not synced (the legendaries: each player has their own) stays per player.
local STORY = {}
-- The roots of the exclusive picks in the field (FIELD_PICKS below: a pick's balls or fossils): both players run them at the
-- same time, so the NPC sync never holds their objects busy for the partner (lib/npcs.lua templates, solo). Only the pick
-- roots: the other kind-3 scripts (Emerald's legendaries) keep the busy hold they always had.
local OWN_SCRIPT = {}
for _, e in ipairs(require("data.onetime")) do
  if (e[3] == 2 or e[3] == 4) and (e[2] == 0 or policy.flag(e[2]) ~= 0) then STORY[e[1]] = e[2] end
end
-- pret names, measured in the literal pool of GetInteractedObjectEventScript: what a talk sets
local SELECTED_OBJECT, LAST_TALKED, FACING = N("gSelectedObjectEvent"), N("gSpecialVar_LastTalked"), N("gSpecialVar_Facing")

local M = {}
M.DEFAULT_PORT = 7777
M.PROTO = 4             -- protocol version named in create and join (docs/protocol.md)
M.POS_EVERY = 2          -- minimum frames between two position sends
M.SYNC_EVERY = 20        -- frames between two flag reads
M.PING_EVERY = 1800      -- 30 s at 60 fps
M.NOTICE_EVERY = 180     -- do not repeat a gate notice within 3 s
M.HEARTBEAT_TIMEOUT = 180 -- frames with no beat and the help screen open: told what it is
M.HEARTBEAT_STALLED = 720 -- frames with no beat and no reason known: told. A save writes the cartridge for 270 frames without a beat
M.HEARTBEAT_PAUSED = 20 -- frames with no beat after which this game counts as paused (Coop:_paused)
M.AWAY_SAY = 30           -- a partner's "away" is said this much later: back before it, nothing is said
M.AWAY_EVERY = 1800      -- at most one away / back pair of notices every 30 s
M.PB_INVALID_RETRIES = 2   -- times "invalid request" is asked again: a duel's request can overtake the partner's own yes, no more
M.PB_RETRY_EVERY = 60    -- the partner is busy: the pair battle is requested again every second...
M.PB_RETRIES = 10        -- ...and after 10 refusals the battle is the original
M.DUEL_GO_TIMEOUT = 600  -- frames an agreed Final Duel waits for both players to be free
M.WB_RETRY_EVERY = 20    -- in a wild encounter the one who found it waits still: it is requested every 1/3 s...
M.WB_RETRIES = 3         -- ...and after 3 refusals it is the original 1v1
M.WILD_HEX = pair.MON_BYTES * 2 -- one Pokémon (pair.MON_BYTES) in hex
M.MOVING_MAX = 8          -- frames in a row the client lets pass while the engine moves the save blocks (Save:moving); the move takes about two
M.KEEPALIVE_EVERY = 30   -- with a partner in the room, a "pk" every half second...
M.PEER_SILENCE = 600     -- ...and 10 s with nothing from them during a pair battle (or their request) cancels it
M.REACH_FRESH = 300       -- a "the host answers" verdict from the portal is good for 5 s of frames (gate_reconnects)
M.QUIET_FRAMES = 600     -- nothing from the server for 10 s: is it there? (a ping of its own)...
M.QUIET_SECONDS = 10     -- ...and no answer for 10 s more, in frames and on the clock: the connection is dead
M.FULL_EVERY = 180       -- "room full" while going in: asked again after 3 s, in frames...
M.FULL_SECONDS = 3       -- ...and on the clock (fast-forward asks no faster: the relays count wrong codes, 20 a minute)
M.FULL_TRIES = 5         -- ...this many times, longer than a Local game's relay holds the seat of a game that was closed (10 s)
M.TELL_AGAIN = 6          -- times a story is told again because a partner's differs, after one told for any other reason (Coop:_story_compare)
M.RECONNECT_EVERY = 300  -- the connection dropped (not "leave"): back to the same room and seat after 5 s (then slower: Coop:_retry_delay)
M.HINT_MODES = { invite = true, always = true, never = true } -- when the partner indicator shows (a portal preference)
local Coop = {}
Coop.__index = Coop

--- The value when it is an integer, else nil (a number read from the wire may be a float).
---@param v any
---@return integer?
local function int(v) return math.type(v) == "integer" and v or nil end

--- The rules a request names: its `items` (a batch) or its one k / v
---@param q table a rule request
---@return table[] list of {k, v}
local function q_items(q) return q.items or { { k = q.k, v = q.v } } end
--- Whether a rule request names the rule k.
---@param q table a rule request
---@param k string rule key
---@return boolean
local function q_has(q, k)
  for _, it in ipairs(q_items(q)) do if it.k == k then return true end end
  return false
end

local STARTER_VAR = K.VAR_STARTER_MON - policy.VARS_START
-- The exclusive picks of a game whose choices are field scripts (generated: tools/gen-tables.mjs "exclusive picks"; FireRed's
-- three balls in Oak's lab, then the Fighting Dojo's two balls and Mt. Moon's two fossils), one group each; group 1 is the one
-- whose index is in a var. Empty on a game that picks in its own screen (Emerald: story.PICK, which uses group 1's state).
local FIELD_PICKS = syms.picks or {}
local PICK_SID, PICK_N = {}, {} -- per group: its id in the step barrier's "zu" (its lowest root address: never a scene's number), its roots
local RIVAL_OWN = false -- a group whose rival counters each player's own pick (FireRed's lab): the rival's starter is never settled
local RIVAL_THIRD = false -- the rival takes the third ball in both games (VAR_COOP_RIVAL; lib/rivalline.lua); settled never either
for k, g in ipairs(FIELD_PICKS) do
  PICK_N[k] = 0
  for a in pairs(g.roots) do
    PICK_SID[k], PICK_N[k] = math.min(PICK_SID[k] or a, a), PICK_N[k] + 1
    OWN_SCRIPT[a] = true
  end
  PICK_N[k] = g.n or PICK_N[k] -- one root for every ball (a hack with a starter table): the data give the count
  RIVAL_OWN = RIVAL_OWN or g.rival == "own"
  RIVAL_THIRD = RIVAL_THIRD or (k == 1 and g.rival == "third")
end
RIVAL_OWN = RIVAL_OWN or RIVAL_THIRD -- the same: the settle (Emerald's rule) stays off
--- group 1's redirect of the rival's compares for the shared starter rule (nil: this game does not have it)
---@param env table the client environment
---@return table? the redirect, or nil
function M.rival_line(env)
  if not RIVAL_THIRD or not K.VAR_COOP_RIVAL then return nil end
  -- the rival's own walk round a player on Bulbasaur's tile (rivalline.lua) lives in the one-time table's region, below the
  -- step-back scripts (loader.WALK_SLOT), out of the stub's reach
  return rivalline.new(env, FIELD_PICKS[1], K, loader.WALK_SLOT)
end
--- the name of Birch's i-th starter (0-2) as the ROM in force has it (the randomizer may change them): "Treecko"
---@param mem table memory accessor
---@param id integer species id
---@return string
local function species_name(mem, id)
  return invite.title(trade.untext(mem.readRange(rnd.NAMES + id * 11, 11)))
end
--- The name of the i-th starter of the ROM in force.
---@param mem table memory accessor
---@param i integer starter index (0-2)
---@return string
local function starter_name(mem, i) return species_name(mem, mem.read16(rnd.STARTERS + i * 2)) end

--- A random 32-bit identifier as 8 hex digits, used to pair the two games' saves and checkpoints.
---@return string
local function random_pair() return string.format("%08x", math.random(0, 0x7FFFFFFF)) end

--- Whether a position record differs from the previous one in anything the partner shows.
---@param a table? previous position
---@param b table new position
---@return boolean
local function pos_changed(a, b)
  return not a or a.group ~= b.group or a.map ~= b.map or a.x ~= b.x or a.y ~= b.y or a.dir ~= b.dir or a.gender ~= b.gender
    or a.v ~= b.v or a.f ~= b.f or a.k ~= b.k or a.c ~= b.c or a.h ~= b.h
end

local FACE = { [1] = K.FACE_DOWN, [2] = K.FACE_UP, [3] = K.FACE_LEFT, [4] = K.FACE_RIGHT }
local CTX = A.sGlobalScriptContext -- struct ScriptContext: mode +1, scriptPtr +8
return {
  QUIET_CMD = QUIET_CMD,
  say = say,
  SIGNAL_NOTE = SIGNAL_NOTE,
  STORY = STORY,
  OWN_SCRIPT = OWN_SCRIPT,
  SELECTED_OBJECT = SELECTED_OBJECT,
  LAST_TALKED = LAST_TALKED,
  FACING = FACING,
  M = M,
  Coop = Coop,
  int = int,
  q_items = q_items,
  q_has = q_has,
  STARTER_VAR = STARTER_VAR,
  FIELD_PICKS = FIELD_PICKS,
  PICK_SID = PICK_SID,
  PICK_N = PICK_N,
  RIVAL_OWN = RIVAL_OWN,
  species_name = species_name,
  starter_name = starter_name,
  random_pair = random_pair,
  pos_changed = pos_changed,
  FACE = FACE,
  CTX = CTX,
}
