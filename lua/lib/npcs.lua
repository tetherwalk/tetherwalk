-- SPDX-License-Identifier: GPL-3.0-or-later

-- NPC sync: the same people in the same places in both games.
--
-- Positions (design option 3a): the host's game runs every self-moving NPC as the original does; its Lua notices each step and
-- turn of the objects it holds and sends them ("nm", batched; "ns" = the whole set, on a change of the set and every SNAP_EVERY
-- frames). The guest's copies of those objects stop deciding for themselves (a FACE_<dir> movement type through the stub's NPC
-- ring: the engine's SetTrainerMovementType) and replay the host's steps with native held movements: a walk, a run while behind,
-- one placement when off the path or more than RUN_MAX steps behind. What only the guest holds moves on its
-- own and is reported back the same way, so the host places its own copy there when the object enters its view (the spawn
-- hand-over). Copy-player objects and NPCs hidden by a per-player flag stay per game.
--
-- Talks (design section 4): the talker's game sends "nt" when a talk to an object starts and "ne" when its script ends. The
-- partner's game puts its copy on the talker's tile, faces it to the talker's ghost and holds it busy (the stub's busy list:
-- re-asserted every frame, so a release there cannot free it) until "ne", a map change, the partner leaving, the talker saying
-- it is free for FREE_GRACE frames (`bz` f: its "ne" was lost) or BUSY_TIMEOUT frames (not while the talker's script goes on after a
-- pair battle won together). A talk to a busy NPC is refused by the stub (no script) and shown as the `npc.busy` notice. Only the talked NPC
-- stops; crossed talks both go on.
--
-- Field obstacles: a tree cut, a rock smashed or a boulder pushed by this player is seen as the held
-- movement the game gives the object (the actions of data/npc.lua `actions`); "fq" tells the partner, whose copy gets the same
-- action through the ring (a cut and a smash end with CMD_REMOVE_OBJ, which also sets the template's flag, so it stays gone when
-- the object leaves the screen and comes back; a push is one slow walk of the boulder). That removal does nothing, and sets no
-- flag, for an object this game does not hold (a partner too far from it): the cut or smash is remembered and the removal sent
-- when the object comes into view, until either player leaves the map. Each game notes what is cut or smashed on its map, and a
-- partner that comes there is told again ("fq" with w: removed with no action), only for an object on a temporary flag: a rock
-- on a story flag (Rusturf Tunnel's) travels with the story, and where each player has their own it is never taken at all.
--
-- Everything ROM-specific comes from data: the movement-type classes (data/npc.lua, generated), the FACE_<dir> movement types and
-- the walk/run actions (data/symbols.lua). The object-event and template offsets are pret's struct layouts, the same in Emerald
-- and FireRed. No map or NPC is named.
local syms = require("data.symbols")
local mailbox = require("lib.mailbox")
local partner = require("lib.partner")
local npcdata = require("data.npc")
local A, K = syms.addr, syms.const
local NPC, OFF = mailbox.NPC, mailbox.OFF

local M = {}
M.SCAN_EVERY = 2       -- frames between two readings of the objects
M.SEND_EVERY = 4       -- an "nm" batches what changed over this many frames
M.SNAP_EVERY = 120     -- frames between two whole snapshots ("ns"): heals anything lost
M.RUN_MAX = 8          -- run steps up to this many tiles behind, then one placement
M.BUSY_TIMEOUT = 3600  -- frames a busy hold lasts without news (a lost "ne")
M.FREE_GRACE = 120     -- frames the talker must have been free, since the hold began, to end it without its "ne"
M.HANDOVER_FRESH = 600 -- frames a partner's report of an object is good for a spawn hand-over
M.QUEUE_MAX = 32       -- targets kept per object (older ones are dropped: only the newest matter)
M.PLACE_WAIT = 30      -- frames a shared scene waits for its actors' placements at most (zq.o, zg.n)
M.SNAP_MAX = 16        -- objects in zg's `n`
M.SVC_MAX = 600        -- frames a replayed service effect holds the controls at most (a hard timeout, 10 s)
M.SVC_WAIT = 30        -- frames a replay waits for a free moment (no script running here) before it is dropped
M.SVC_HOLD = 20        -- frames the stub keeps the controls held after the last refresh (it counts them down itself)
M.SVC_START = 8        -- frames the stub gets to start the effect before a missing task means "it is not coming"
M.FO_WAIT = 300        -- frames a replayed step may wait in the ring (held by the stub) before it is withdrawn
M.FO_ACT = 180         -- frames a replayed cut or smash may take to end before the object is removed anyway
M.FO_MUTE = 240        -- frames the replayed action of an object is not reported back (the echo)
M.FLAG_TEMP_LAST = 0x1F -- FLAG_TEMP_1F: the flags up to it are cleared on every map load; a tree's or rock's past it is story
M.GONE_AGAIN = 300     -- frames before the removal of a cut or smashed object that is still here is sent again
M.TW_STABLE = 10       -- frames a trainer's new tile must hold before "tw" tells the partner (the approach is over)
M.TW_WAIT = 3600       -- frames a partner's trainer tile waits for a free moment (no script, no battle) before it is dropped
M.SVC_SEE_X, M.SVC_SEE_Y = 7, 4 -- the NPC is on screen within this many tiles of the player
local TASKS, TASK_BYTES = 16, 0x28 -- gTasks: func +0, isActive +4, data[] +8

-- object events (gObjectEvents, pret struct ObjectEvent)
M.OBJ_SIZE, M.OBJ_COUNT = 0x24, 16
local O_FLAGS, O_TYPE, O_LID, O_MAP, O_GROUP, O_X, O_Y, O_PX, O_PY, O_DIR = 0x00, 0x06, 0x08, 0x09, 0x0A, 0x10, 0x12, 0x14, 0x16, 0x18
local O_ACT = 0x1C -- movementActionId: the held movement the object is on (0xFF none)
local TEMPLATE_BYTES, T_TYPE, T_SCRIPT, T_FLAG, T_TRAINER = 24, 9, 0x10, 0x14, 12 -- T_TRAINER: trainerType (0 none) -- struct ObjectEventTemplate: localId +0, movementType +9,
-- script +0x10, flagId +0x14
local PLAYER_LID = 0xFF
local FOLLOWER_LID_MIN = 0xFD
local FOLLOWER_STATE = (function()
  local ok, d = pcall(require, "data.cfru")
  return ok and type(d) == "table" and d.follower_state or nil
end)()
local function follower_slot(mem)
  if FOLLOWER_STATE and mem.read8(FOLLOWER_STATE) ~= 0 then return mem.read8(FOLLOWER_STATE + 1) end
  return nil
end

M.FACE_TYPE = { [1] = K.MT_FACE_DOWN, [2] = K.MT_FACE_UP, [3] = K.MT_FACE_LEFT, [4] = K.MT_FACE_RIGHT }
M.OPPOSITE = { [1] = 2, [2] = 1, [3] = 4, [4] = 3 }
local IS_FACE = {}
for _, t in pairs(M.FACE_TYPE) do IS_FACE[t] = true end

local CLASS, SYNCED = {}, {}
for c, ids in pairs(npcdata.classes) do for _, id in ipairs(ids) do CLASS[id] = c end end
for _, c in ipairs(npcdata.synced) do SYNCED[c] = true end
--- Returns the behaviour class of an object movement type, or nil.
---@param t integer movement type
---@return string|nil
function M.class(t) return CLASS[t] end
--- True when objects of this movement type are synced between the games.
---@param t integer movement type
---@return boolean
function M.synced(t) return SYNCED[CLASS[t]] == true end

-- held-movement action -> { k = 1 cut | 2 smash | 3 push, d = direction (a push) }; empty when the game's data has no `actions`
local OBSTACLE, PUSH_ACT = {}, {}
do
  local a = npcdata.actions
  if type(a) == "table" then
    if a.cut_tree then OBSTACLE[a.cut_tree] = { k = 1 } end
    if a.smash_rock then OBSTACLE[a.smash_rock] = { k = 2 } end
    for d, n in ipairs({ "push_down", "push_up", "push_left", "push_right" }) do
      if a[n] then OBSTACLE[a[n]] = { k = 3, d = d }; PUSH_ACT[d] = a[n] end
    end
  end
end
local DIRV = { [1] = { 0, 1 }, [2] = { 0, -1 }, [3] = { -1, 0 }, [4] = { 1, 0 } }

local function valid_dir(d) return d == 1 or d == 2 or d == 3 or d == 4 end
local function int(v) return math.type(v) == "integer" and v or nil end
local function poke(box, off, v) box.mem.write8(mailbox.ADDR + off, v) end

-- ---- pure logic --------------------------------------------------------------------------------------------------------

--- Does this map's floor turn its people (Emerald's Mossdeep Gym, a room of the Trick House)?
---@param key? string "group:map"
---@return boolean
function M.turns(key) return key ~= nil and npcdata.turning ~= nil and npcdata.turning[key] == true end

--- The current map's object templates (ROM, gMapHeader.events): lid -> { type, flag, synced, solo }. per_player(flag) -> true
--- for a flag each player keeps (an object hidden by it is never synced). own_script(address) -> true for a script each
--- player runs on its own, at the same time as the partner (an exclusive pick's root: a ball or a fossil, coop.lua's
--- FIELD_PICKS): a talk to such an object is never held busy in the partner's game (solo), the pick decides who gets what.
---@param mem table memory accessor
---@param per_player function per_player(flag) -> boolean
---@param own_script function own_script(address) -> boolean
--- key ("group:map"): on a map whose floor turns its people (data/npc.lua `turning`: each game's own puzzle) nobody is synced nor told
--- of as a trainer that walked: the partner's arrangement, put over this game's, shut the way this player had opened.
---@param key? string
---@return table<integer, table>
function M.templates(mem, per_player, own_script, key)
  local out, turns = {}, M.turns(key)
  local ev = mem.read32(A.gMapHeader + 4)
  if ev < 0x08000000 or ev >= 0x0A000000 then return out end
  local base = mem.read32(ev + 4)
  if base < 0x08000000 or base >= 0x0A000000 then return out end
  for i = 0, mem.read8(ev) - 1 do
    local a = base + i * TEMPLATE_BYTES
    local lid, t, f = mem.read8(a), mem.read8(a + T_TYPE), mem.read16(a + T_FLAG)
    local own = f ~= 0 and per_player ~= nil and per_player(f)
    local solo = own_script ~= nil and own_script(mem.read32(a + T_SCRIPT)) or nil
    out[lid] = { type = t, flag = f, synced = M.synced(t) and not own and not turns, solo = solo,
      trainer = mem.read16(a + T_TRAINER) ~= 0 and not turns }
  end
  return out
end

--- The diff of two readings (lid -> { x, y, d }): one { lid, x, y, d } per object whose tile or facing changed, in lid order.
--- Objects in only one reading are a change of the set, not a step (the caller sends a snapshot for them).
---@param prev table<integer, table> previous reading
---@param cur table<integer, table> current reading
---@return table[]
function M.diff(prev, cur)
  local out = {}
  for lid, o in pairs(cur) do
    local p = prev[lid]
    if p and (p.x ~= o.x or p.y ~= o.y or p.d ~= o.d) then out[#out + 1] = { lid, o.x, o.y, o.d } end
  end
  table.sort(out, function(a, b) return a[1] < b[1] end)
  return out
end

--- Appends a target to an object's queue (a repeat of the last one is dropped; past QUEUE_MAX the oldest go).
---@param q table[] the queue of targets
---@param x integer
---@param y integer
---@param d integer facing
function M.push(q, x, y, d)
  local last = q[#q]
  if last and last.x == x and last.y == y and last.d == d then return end
  q[#q + 1] = { x = x, y = y, d = d }
  while #q > M.QUEUE_MAX do table.remove(q, 1) end
end

local function newest_place(q)
  local last = q[#q]
  for k = #q, 1, -1 do q[k] = nil end
  return { kind = NPC.PLACE, x = last.x, y = last.y, arg = valid_dir(last.d) and last.d or 0 }
end

--- The newest target after the first that the copy already stands on (its index), or nil. The host's object went out and came back
--- while the copy waited, typically with its step held because this player stood on the tile out there (for example a walker stepping onto that tile
--- in the host's game and back again). Replaying that excursion once the player has gone would
--- only walk the copy away from where the host's object stands and back, long after it happened.
---@param copy table `{ x, y, d }` the copy's position
---@param q table[] the queue of targets
---@return integer|nil
function M.passed(copy, q)
  for k = #q, 2, -1 do
    if q[k].x == copy.x and q[k].y == copy.y then return k end
  end
  return nil
end

--- The guest's next ring entry for one copy ({ x, y, d }) and its queue of the host's targets, or nil (nothing to do). It consumes
--- the queue: a step goes toward the first target, which stays until the copy stands on it (then its facing is applied).
---   on the target: a turn if the facing differs;   one tile away: a walk, or a run while more targets wait (it is behind);
---   farther (off the path: its own movement, a spawn) or more than RUN_MAX targets behind: one placement on the newest target.
--- A copy that already stands on a later target skips the targets before it (M.passed).
--- PLACE coordinates are map coordinates; the caller adds MAP_OFFSET for the ring.
---@param copy table `{ x, y, d }` the copy's position
---@param q table[] the queue of targets, consumed
---@return table|nil ring entry `{ kind, arg, flags, x, y }`
function M.plan(copy, q)
  local k = M.passed(copy, q)
  if k then for _ = 1, k - 1 do table.remove(q, 1) end end
  while #q > 1 and q[1].x == copy.x and q[1].y == copy.y do table.remove(q, 1) end
  local t = q[1]
  if not t then return nil end
  if #q > M.RUN_MAX then return newest_place(q) end
  local dx, dy = t.x - copy.x, t.y - copy.y
  local dist = math.abs(dx) + math.abs(dy)
  if dist == 0 then
    table.remove(q, 1)
    if valid_dir(t.d) and t.d ~= copy.d then return { kind = NPC.FACE, arg = t.d } end
    return nil
  end
  if dist == 1 then
    local d = dx > 0 and 4 or dx < 0 and 3 or dy > 0 and 1 or 2
    return { kind = NPC.STEP, arg = (#q > 1 and partner.RUN or partner.WALK)[d], flags = d }
  end
  return newest_place(q)
end

-- ---- the mailbox side (patches/coop.c npc_apply / npc_hold) ------------------------------------------------------------

--- Entries written and not yet applied.
---@param box table mailbox accessor
---@return integer
function M.ring_used(box) return (box:u8("NPC_HEAD") - box:u8("NPC_TAIL")) & 0xFF end

--- Is an entry for this local id still waiting in the ring?
---@param box table mailbox accessor
---@param lid integer local object id
---@return boolean
function M.ring_waits(box, lid)
  local head, tail, mem = box:u8("NPC_HEAD"), box:u8("NPC_TAIL"), box.mem
  local n = (head - tail) & 0xFF
  if n > mailbox.NPC_RING then return true end
  for i = 0, n - 1 do
    local a = mailbox.ADDR + OFF.NPC_RING + ((tail + i) % mailbox.NPC_RING) * mailbox.NPC_BYTES
    if mem.read8(a + 1) == lid and mem.read8(a + 3) & NPC.DONE == 0 then return true end
  end
  return false
end

--- Withdraws the steps for lid still waiting in the ring (the stub holds a step that would enter the player's tile until the player
--- has gone); true when nothing else waits for it. Safe between frames: the stub applies an entry and marks it done in one frame, so
--- an entry not done yet has not been applied, and the stub skips a done one.
---@param box table mailbox accessor
---@param lid integer local object id
---@return boolean
function M.ring_cancel_steps(box, lid)
  local head, tail, mem = box:u8("NPC_HEAD"), box:u8("NPC_TAIL"), box.mem
  local n = (head - tail) & 0xFF
  if n > mailbox.NPC_RING then return false end
  for i = 0, n - 1 do
    local a = mailbox.ADDR + OFF.NPC_RING + ((tail + i) % mailbox.NPC_RING) * mailbox.NPC_BYTES
    local f = mem.read8(a + 3)
    if mem.read8(a + 1) == lid and f & NPC.DONE == 0 and mem.read8(a) == NPC.STEP then mem.write8(a + 3, f | NPC.DONE) end
  end
  return not M.ring_waits(box, lid)
end

--- Writes one entry { kind, arg, flags, x, y } for lid; false when the ring is full or a flush is pending (the stub's flush drops
--- everything up to the head it sees, so an entry written before it runs would be lost). The head moves last (the stub reads it).
---@param box table mailbox accessor
---@param lid integer local object id
---@param e table `{ kind, arg, flags, x, y }`
---@return boolean
function M.ring_push(box, lid, e)
  local head, mem = box:u8("NPC_HEAD"), box.mem
  if M.ring_used(box) >= mailbox.NPC_RING or box:u8("NPC_FLUSH") ~= 0 then return false end
  local a = mailbox.ADDR + OFF.NPC_RING + (head % mailbox.NPC_RING) * mailbox.NPC_BYTES
  mem.write8(a, e.kind); mem.write8(a + 1, lid); mem.write8(a + 2, e.arg or 0); mem.write8(a + 3, (e.flags or 0) & 0x7F)
  mem.write8(a + 4, (e.x or 0) & 0xFF); mem.write8(a + 5, ((e.x or 0) >> 8) & 0xFF)
  mem.write8(a + 6, (e.y or 0) & 0xFF); mem.write8(a + 7, ((e.y or 0) >> 8) & 0xFF)
  box:set_u8("NPC_HEAD", (head + 1) & 0xFF)
  return true
end

--- The graphics id of the CFRU follower this player's game holds (the lower byte at +5, CFRU's upper byte at
--- +0x23), or nil when no follow is in progress or its object is not live or not shown. The partner's game draws it behind his ghost.
---@param mem table memory accessor
---@return integer|nil
function M.follower_gfx(mem)
  local slot = follower_slot(mem)
  if not slot or slot >= M.OBJ_COUNT then return nil end
  return M.object_gfx(mem, slot)
end

--- The graphics id of the object in that slot, or nil when it is not live or the game does not show it (ObjectEvent
--- `invisible`: a follower in its ball after a warp, or put away on a bike or on water).
---@param mem table memory accessor
---@param slot integer
---@return integer|nil
function M.object_gfx(mem, slot)
  local a = A.gObjectEvents + slot * M.OBJ_SIZE
  if mem.read8(a + O_FLAGS) & 1 == 0 or mem.read8(a + O_FLAGS + 1) & 0x20 ~= 0 then return nil end
  return mem.read8(a + 5) | (mem.read8(a + 0x23) << 8)
end

--- Every object of map (g, m) the game holds now: lid -> { slot, x, y, d, px, py, type, stepping }. Not the player, not the
--- partner's ghost, not a follower. The same table (READ ONLY) while the object table, the follower and the map are the same.
---@param mem table memory accessor
---@param g integer map group
---@param m integer map number
---@return table<integer, table>
local read = {} -- the last parse: what it was made from, and the answer
function M.read_objects(mem, g, m)
  local fslot = follower_slot(mem)
  -- the whole table in one read: every emulator read is a script call that allocates, and this runs every frame
  local all = mem.readRange(A.gObjectEvents, M.OBJ_COUNT * M.OBJ_SIZE)
  if read.all == all and read.fslot == fslot and read.g == g and read.m == m then return read.out end
  local out = {}
  for i = 0, M.OBJ_COUNT - 1 do
    local at = i * M.OBJ_SIZE + 1
    local f = all:byte(at + O_FLAGS)
    local lid = all:byte(at + O_LID)
    if f & 1 == 1 and lid ~= PLAYER_LID and lid < FOLLOWER_LID_MIN and i ~= fslot and not mailbox.is_ghost(lid) and all:byte(at + O_MAP) == m
        and all:byte(at + O_GROUP) == g then
      out[lid] = { slot = i, x = string.unpack("<i2", all, at + O_X) - K.MAP_OFFSET, y = string.unpack("<i2", all, at + O_Y) - K.MAP_OFFSET,
        px = string.unpack("<i2", all, at + O_PX) - K.MAP_OFFSET, py = string.unpack("<i2", all, at + O_PY) - K.MAP_OFFSET,
        d = all:byte(at + O_DIR) & 0xF, type = all:byte(at + O_TYPE),
        -- its own single movement, or a held one not finished yet (heldMovementActive without heldMovementFinished)
        stepping = f & 0x02 ~= 0 or f & 0xC0 == 0x40,
        act = all:byte(at + O_ACT), done = f & 0x80 ~= 0 } -- the held action, and whether it has finished
    end
  end
  read.all, read.fslot, read.g, read.m, read.out = all, fslot, g, m, out
  return out
end

--- Address of an object slot's movement type byte.
---@param slot integer object slot
---@return integer
function M.type_addr(slot) return A.gObjectEvents + slot * M.OBJ_SIZE + O_TYPE end

local function entries(o)
  local out = {}
  if type(o) ~= "table" then return out end
  for _, e in ipairs(o) do
    if type(e) == "table" then
      local lid, x, y, d = int(e[1]), int(e[2]), int(e[3]), int(e[4])
      if lid and x and y and lid >= 0 and lid < PLAYER_LID then out[#out + 1] = { lid = lid, x = x, y = y, d = d or 0 } end
    end
  end
  return out
end
M.entries = entries

-- ---- the per-game state --------------------------------------------------------------------------------------------------

local S = {}
S.__index = S

--- Creates the NPC sync state of a session.
---@return table
function M.new()
  return setmetatable({
    key = nil, g = nil, m = nil, tpl = {}, -- the map the state refers to and its templates
    prev = {}, out = {}, sent_at = -100, snap_at = 0, scan_at = 0, want_snap = false, ask = true, -- what this game reports
    peer = {},     -- lid -> { x, y, d, at }: the partner's last report of an object it drives
    host_set = {}, -- guest: lid -> true for every object the host holds (its last snapshot)
    sets = {},     -- a trio: seat -> its last snapshot's set, for each lower seat on this map (host_set: their union)
    q = {},        -- guest: lid -> the host's targets still to replay
    driven = {},   -- guest: lid -> true once the copy's own movement is off (false: to take over again)
    given = {},    -- lid -> the movement type last given back (still on its way through the ring, see _keep_type)
    orig = {},     -- lid -> the movement type to give back (what the object had before we changed it)
    busy = {},     -- lid -> { dir, at, s }: the partner talks to it (held in this game)
    busy_key = nil, ended = {}, -- what the stub's busy list holds; [seat or 0][lid] -> the partner's last talk number that ended
    talk = nil, talk_n = 0, was_script = false, -- this player's own talk { lid, s, g, m, svc }
    svc_in = nil, svc = nil, -- the partner's service effect waiting to be replayed / being replayed (held) here
    refused_seen = nil, heal = true, saving = false,
    ex_in = {}, ex_seen = {}, -- lid -> true while a trainer holds the exclamation action (so one "!" per sighting)
    tw_base = {}, tw_cand = {}, tw = {}, -- lid -> the tile this game knows a trainer stands on / a new tile on trial / the partner's tile to replay
    fo_act = {}, fo_mute = {}, fo = {}, -- lid -> the obstacle action seen last / frame its replay was muted / the partner's obstacle to replay
    gone = {}, -- lid -> { from, at }: cut or smashed by the partner (seat `from`) on this map; at: when its removal was last sent
    felled = {}, -- lid -> { k, x, y }: cut or smashed, by either player, since this game came onto this map
    where = {}, -- seat (0: the partner of a pair) -> the map it last said; retell: one of them has just come to this one
    stats = { fo_out = 0, fo_in = 0, fo_run = 0, nm = 0, ns = 0, steps = 0, places = 0, faces = 0, types = 0, cancels = 0, nt = 0, refused = 0, sv_out = 0, sv_in = 0, sv_run = 0, tw_out = 0, tw_in = 0, tw_run = 0, dust = 0, ex_out = 0, ex_in = 0 },
  }, S)
end

--- A new life (a load: a save file or an emulator state): everything this state knew is stale (the objects, the ring and the busy
--- list come back from the load), so the next tick starts over on its map; copies the load brought back held by our movement
--- types get their own back first.
function S:healed()
  self.heal, self.key, self.left = true, nil, nil
  self.refused_seen = nil -- the stub's refusal counter is that of the loaded game: its value is no new refusal
end

-- Forget everything about the current map (its objects are gone or will be re-created).
function S:_reset(g, m)
  self.key, self.g, self.m = g .. ":" .. m, g, m
  self.prev, self.out, self.peer, self.host_set, self.q, self.driven, self.orig, self.given = {}, {}, {}, {}, {}, {}, {}, {}
  self.busy, self.ended, self.want_snap, self.ask, self.snap_at, self.sets = {}, {}, true, true, 0, {}
  self.fo_act, self.fo_mute, self.fo, self.gone, self.felled, self.retell = {}, {}, {}, {}, {}, false
  self.tw_base, self.tw_cand, self.tw = {}, {}, {}
end

--- ctx (one overworld frame, from lib/coop.lua):
---   frame, host (bool), pos { group, map, x, y, dir }, mem, box, per_player(flag), own_script(address) (M.templates)
---   here (bool): the partner is on this map, also while a pair battle runs ("tw")
---   flag(id): a story or temporary flag of this game is set
---   on (bool): the partner is connected and on this map (the sync runs)
---   lower (set or nil): a trio: the seats below this one on this map. The lowest seat on a map drives as the host
---     does (host = true); every other one replays the objects the seats below it hold and drives the rest.
---   paused (bool): a shared scene holds the objects (nothing is sent or driven; talks still are)
---   saving (bool): a save may happen now (the changed objects' bytes carry their own types)
---   script (bool): a script runs in this game; ours (bool): it is one of ours or a shared scene (not a talk to report)
---   asking = the local id of the object whose shared scene this game asks the partner for, or nil
---   talk_check(objs) -> the local id of the object the player talks to, or nil; refused(seat) shows the busy notice
--- Returns the messages to send (a list).
---@param ctx table
---@return table[]
function S:tick(ctx)
  local mem, box, pos, sends = ctx.mem, ctx.box, ctx.pos, {}
  local key = pos.group .. ":" .. pos.map
  if key ~= self.key then
    if self.talk then sends[#sends + 1] = self:_talk_end() end
    self:_svc_stop(box, true) -- the map changed: the effect's task is gone with it, the controls come back at once
    local left, now = self.left, { key = self.key, orig = self.orig }
    for lid, t in pairs(self.given) do if now.orig[lid] == nil and M.ring_waits(box, lid) then now.orig[lid] = t end end
    self:_reset(pos.group, pos.map)
    self.left, self.back = now, left and left.key == key and left.orig or nil
    self.tpl = M.templates(mem, ctx.per_player, ctx.own_script, key)
    box:set_u8("NPC_MAP", pos.map); box:set_u8("NPC_GROUP", pos.group)
    box:set_u8("NPC_FLUSH", 1)
    self.busy_key = nil
  end
  local objs = M.read_objects(mem, pos.group, pos.map)
  self:_refused(ctx, box, objs)
  if self.heal then self:_heal(ctx, objs) end
  if self.back then self:_came_back(objs) end
  for lid, b in pairs(self.busy) do -- a lost "ne": the talker says it is free, or nothing at all for a minute
    if ctx.fighting then b.at = ctx.frame end
    local free = not b.own and ctx.free and ctx.free(b.from)
    if not b.own and (b.gone or ctx.frame - b.at > M.BUSY_TIMEOUT and not (ctx.reading and ctx.reading(b.from)) or free and ctx.frame - math.max(free, b.at) >= M.FREE_GRACE) then
      self:_unbusy(ctx, lid, objs)
    end
  end
  self:_talk_tick(ctx, objs, sends)
  self:_svc_scan(ctx, sends)
  self:_svc_tick(ctx, objs)
  if ctx.saving then
    self:_save_window(ctx, objs)
    return sends
  elseif self.saving then -- the window closed: every copy is taken over again with the native call (its byte was ours)
    self.saving = false
    for lid in pairs(self.driven) do self.driven[lid] = false end
    self.busy_key = nil
  end
  self:_ex_scan(ctx, objs, sends)
  self:_tw_scan(ctx, objs, sends)
  self:_tw_tick(ctx, objs)
  self:_ex_tick(ctx, objs)
  self:_gone_tick(ctx, objs)
  self:_fo_scan(ctx, objs, sends)
  if not ctx.on then
    self:_release_all(ctx, objs)
    self.prev, self.out, self.host_set, self.q, self.peer, self.want_snap, self.ask = {}, {}, {}, {}, {}, true, true
    self.sets = {}
    self.ended = {} -- a partner that restarted its game counts its talks from 1 again
    if not ctx.paused then self:_fo_tick(ctx, objs) end -- what was done while this game was held is still owed
    return sends
  end
  if ctx.lower then self:_keep_sets(ctx.lower) end
  self:_asking(ctx, objs)
  self:_write_busy(box)
  if ctx.paused then
    self.q, self.want_snap = {}, true -- after a shared scene both stand where the same script left them: a snapshot heals the rest
    return sends
  end
  self:_retell(ctx, objs, sends)
  self:_fo_tick(ctx, objs)
  self:_report(ctx, objs, sends)
  -- the host (a trio's lowest seat) drives nothing, but gives back what is still owed: the copies it replayed before a lower seat left,
  -- a held NPC whose own type did not get through the ring
  if not ctx.host or next(self.orig) then self:_drive(ctx, objs) end
  return sends
end

-- A trio: only the sets of seats still below this one on this map count; host_set is their union
function S:_keep_sets(lower)
  local gone = false
  for f in pairs(self.sets) do
    if not lower[f] then self.sets[f], gone = nil, true end
  end
  if gone then self:_union() end
end

function S:_union()
  local u = {}
  for _, set in pairs(self.sets) do for lid in pairs(set) do u[lid] = true end end
  self.host_set = u
  for lid in pairs(self.q) do if not u[lid] then self.q[lid] = nil end end
end

-- The seat whose moves this game replays for lid: the lowest whose set holds it
function S:_owner(lid)
  local best
  for f, set in pairs(self.sets) do
    if set[lid] and (best == nil or f < best) then best = f end
  end
  return best
end

-- Does this game drive (report) this object? The host: every synced object it holds. The guest: what the host does not hold.
function S:_drives(ctx, lid)
  local t = self.tpl[lid]
  if not (t and t.synced) then return false end
  return ctx.host or not self.host_set[lid]
end

-- Reads what this game drives, sends its steps and turns ("nm") and its whole set ("ns") when the set changes or every
-- SNAP_EVERY frames; the host places an object that enters its view where the partner reported it (the spawn hand-over).
function S:_report(ctx, objs, sends)
  if ctx.frame < self.scan_at then return end
  self.scan_at = ctx.frame + M.SCAN_EVERY
  local cur, changed = {}, false
  for lid, o in pairs(objs) do
    if self:_drives(ctx, lid) then
      cur[lid] = { x = o.x, y = o.y, d = o.d }
      if not self.prev[lid] then
        changed = true
        local p = self.peer[lid]
        -- a trio: also from a higher seat's report (it drove the object while no seat below it held it)
        local from_above = ctx.lower ~= nil and p ~= nil and p.from ~= nil and not ctx.lower[p.from]
        if (ctx.host or from_above) and p and ctx.frame - p.at <= M.HANDOVER_FRESH and (p.x ~= o.x or p.y ~= o.y)
            and not M.ring_waits(ctx.box, lid) then
          -- the hand-over: the guest's copy moved on its own while only it held the object; this game's starts there
          local d = valid_dir(p.d) and p.d or o.d
          if M.ring_push(ctx.box, lid, { kind = NPC.PLACE, x = p.x + K.MAP_OFFSET, y = p.y + K.MAP_OFFSET, arg = d }) then
            self.stats.places = self.stats.places + 1
            cur[lid] = { x = p.x, y = p.y, d = d }
          end
        end
      end
    end
  end
  for lid in pairs(self.prev) do if not cur[lid] then changed = true end end
  for _, e in ipairs(M.diff(self.prev, cur)) do self.out[#self.out + 1] = e end
  self.prev = cur
  if changed or self.want_snap or ctx.frame >= self.snap_at then
    local o = {}
    for lid, v in pairs(cur) do o[#o + 1] = { lid, v.x, v.y, v.d } end
    table.sort(o, function(a, b) return a[1] < b[1] end)
    -- a = "answer with yours": the first one on this map (the partner may have sent its own before this game got here)
    sends[#sends + 1] = { t = "ns", g = self.g, m = self.m, o = o, a = self.ask or nil }
    self.stats.ns = self.stats.ns + 1
    self.out, self.want_snap, self.ask, self.snap_at, self.sent_at = {}, false, false, ctx.frame + M.SNAP_EVERY, ctx.frame
  elseif #self.out > 0 and ctx.frame - self.sent_at >= M.SEND_EVERY then
    sends[#sends + 1] = { t = "nm", g = self.g, m = self.m, o = self.out }
    self.stats.nm = self.stats.nm + 1
    self.out, self.sent_at = {}, ctx.frame
  end
end

--- The partner's "nm" / "ns". host: whether this game is the host (a trio: the sender is not a seat below this one). from: a trio's
--- sender seat (nil in a duo). Anything for another map is dropped.
---@param t string message type, "nm" or "ns"
---@param msg table
---@param host boolean
---@param frame integer
---@param from? integer sender seat in a trio
function S:on_message(t, msg, host, frame, from)
  if int(msg.g) ~= self.g or int(msg.m) ~= self.m or M.turns(self.key) then return end -- (an older build still tells of them)
  local list = entries(msg.o)
  if t == "ns" then
    if msg.a == true then self.want_snap = true end
    if not host then -- the host's whole set: what it holds now; the rest is this game's own
      local set = {}
      for _, e in ipairs(list) do set[e.lid] = true end
      if from then
        self.sets[from] = set
        self:_union()
      else
        self.host_set = set
        for lid in pairs(self.q) do if not set[lid] then self.q[lid] = nil end end
      end
    end
  end
  for _, e in ipairs(list) do
    self.peer[e.lid] = { x = e.x, y = e.y, d = e.d, at = frame, from = from }
    if not host and self.host_set[e.lid] and not self.busy[e.lid] and (not from or self:_owner(e.lid) == from) then
      local q = self.q[e.lid] or {}
      self.q[e.lid] = q
      M.push(q, e.x, e.y, e.d)
    end
  end
end

-- The guest replays the host's targets on its copies, one ring entry per copy at a time (each waits for the last to finish).
function S:_drive(ctx, objs)
  local box = ctx.box
  for lid in pairs(self.host_set) do
    local o, q = objs[lid], self.q[lid]
    -- A script of this game holds a trainer: one that walks, spotting this player, is walked to him by the game's own held
    -- movements, and steps replayed over them never let the approach end (the player stayed locked). Nothing is driven then.
    if o and ctx.script and self.tpl[lid] and self.tpl[lid].trainer then
      if M.ring_waits(box, lid) then M.ring_cancel_steps(box, lid) end
    elseif not o then
      if q and #q > 1 then self.q[lid] = { q[#q] } end -- not held here: only where it stands now matters
      self.driven[lid] = nil
    elseif not self.busy[lid] and not o.stepping and (not M.ring_waits(box, lid)
        -- a step still held in the ring toward a tile the host's object has left again: withdrawn, the copy stays (M.passed)
        or (self.driven[lid] and q and M.passed(o, q) and M.ring_cancel_steps(box, lid) and self:_count("cancels"))) then
      if not self.driven[lid] then
        -- its own movement off: a FACE type keeps it still. MOVEMENT_TYPE_NONE would not do: its callback never clears the
        -- single-movement flag, so a step the object had started would block every held movement after it (pret
        -- MovementType_FaceDirection_Step0 clears it)
        self:_keep_type(box, lid, o)
        if M.ring_push(box, lid, { kind = NPC.TYPE, arg = M.FACE_TYPE[valid_dir(o.d) and o.d or 1] }) then
          self.driven[lid] = true
          self.stats.types = self.stats.types + 1
        end
      elseif q and #q > 0 then
        local e = M.plan(o, q)
        if e then
          if e.kind == NPC.PLACE then e.x, e.y = e.x + K.MAP_OFFSET, e.y + K.MAP_OFFSET end
          if M.ring_push(box, lid, e) then
            local k = e.kind == NPC.STEP and "steps" or e.kind == NPC.PLACE and "places" or "faces"
            self.stats[k] = self.stats[k] + 1
          end
        end
      end
    end
  end
  -- copies the host no longer holds: their own movement back
  for lid in pairs(self.orig) do
    if not self.host_set[lid] and not self.busy[lid] then
      if not objs[lid] then
        self.orig[lid], self.driven[lid] = nil, nil
      elseif not M.ring_waits(box, lid) and self:_give_back(box, lid) then
        self.driven[lid] = nil
      end
    end
  end
end

-- Counts one event in stats (true, for use inside a condition).
function S:_count(k) self.stats[k] = self.stats[k] + 1 return true end

-- Notes the movement type an object has before we change it. One given back but still in the ring (a script runs) counts as its
-- own already: the object's byte still says our FACE type, and noting that one would leave the object still for good.
function S:_keep_type(box, lid, o)
  if self.orig[lid] ~= nil then return end
  self.orig[lid] = M.ring_waits(box, lid) and self.given[lid] or o.type
end

-- Pushes the movement type an object had before we changed it; true when written (or when there is nothing to give back).
function S:_give_back(box, lid)
  local t = self.orig[lid]
  if t == nil then return true end
  if not M.ring_push(box, lid, { kind = NPC.TYPE, arg = t }) then return false end
  self.orig[lid], self.given[lid] = nil, t
  self.stats.types = self.stats.types + 1
  return true
end

-- The partner left the map or the room: holds end and every copy gets its own movement back. A pair battle is neither: the trainer
-- the partner talked to stays held, for that talk goes on after it (the speech, the badge) and is not told again.
function S:_release_all(ctx, objs)
  if next(self.busy) and not ctx.fighting then self.busy = {} end
  self:_write_busy(ctx.box)
  for lid in pairs(self.orig) do
    if not objs[lid] then
      self.orig[lid], self.driven[lid] = nil, nil
    elseif not self.busy[lid] and self:_give_back(ctx.box, lid) then -- (one still held gets it when that ends: the hold would undo it now)
      self.driven[lid] = nil
    end
  end
end

--- The partner's game (a trio: seat `from`'s) was left: its talks are over, and it may say nothing for long (its title screen).
--- The game it loads next comes to its map anew.
---@param from integer?
function S:talker_gone(from)
  self.where[from or 0] = nil
  for _, b in pairs(self.busy) do if not b.own and b.from == from then b.gone = true end end
end

-- After a load: a copy the save brought back held by one of our FACE types (its template moves by itself) gets its own movement
-- back. Only on the first tick of a new life, so a type a story script set on a live object is not touched later.
function S:_heal(ctx, objs)
  self.heal = false
  for lid, o in pairs(objs) do
    local t = self.tpl[lid]
    if t and t.synced and IS_FACE[o.type] and o.type ~= t.type and self.orig[lid] == nil then
      self.orig[lid] = t.type
      self:_give_back(ctx.box, lid)
    end
  end
end

-- Back on the map it came from: over a connection (a town's edge) its objects stayed alive with our FACE types on, and what they had
-- before is noted again. After a door they were built anew from their templates and have their own.
function S:_came_back(objs)
  for lid, t in pairs(self.back) do
    local o = objs[lid]
    if o and IS_FACE[o.type] and o.type ~= t then self.orig[lid] = t end
  end
  self.back = nil
end

-- A save may happen now: every changed object's byte carries the type it had (the save stores the byte; on Continue the game
-- builds each object's callback from it). The live callback stays ours; once the window closes the copies are taken over again
-- with the native call. The busy list is emptied meanwhile (the stub would put the face type back) and the ring dropped.
function S:_save_window(ctx, objs)
  if not self.saving then
    self.saving = true
    -- a type given back and still in the ring goes with the flush: owed again
    for lid, t in pairs(self.given) do if self.orig[lid] == nil and M.ring_waits(ctx.box, lid) then self.orig[lid] = t end end
    ctx.box:set_u8("NPC_FLUSH", 1)
  end
  if self.busy_key ~= "" then
    for i = 0, mailbox.NPC_BUSY_MAX - 1 do poke(ctx.box, OFF.NPC_BUSY + i * mailbox.NPC_BUSY_BYTES, 0) end
    self.busy_key = ""
  end
  for lid, t in pairs(self.orig) do
    local o = objs[lid]
    if o and o.type ~= t then ctx.mem.write8(M.type_addr(o.slot), t) end
  end
end

-- ---- talks --------------------------------------------------------------------------------------------------------

-- The stub's busy list (NPC_BUSY_MAX entries: local id, facing) from self.busy, written only when it changes.
function S:_write_busy(box)
  local list = {}
  for lid, b in pairs(self.busy) do list[#list + 1] = { lid, b.dir } end
  table.sort(list, function(a, b) return a[1] < b[1] end)
  local parts = {}
  for _, e in ipairs(list) do parts[#parts + 1] = e[1] .. "/" .. e[2] end
  local key = table.concat(parts, ",")
  if key == self.busy_key then return end
  self.busy_key = key
  for i = 0, mailbox.NPC_BUSY_MAX - 1 do
    local at = OFF.NPC_BUSY + i * mailbox.NPC_BUSY_BYTES
    local e = list[i + 1]
    poke(box, at + 1, e and e[2] or 0)
    poke(box, at, e and e[1] or 0) -- the id last: the stub finds an entry by it
  end
end

function S:_unbusy(ctx, lid, objs)
  self.busy[lid] = nil
  self:_write_busy(ctx.box) -- first: with the entry still there the stub would put the face type back
  if self.driven[lid] then
    self.driven[lid] = false -- a guest's copy: taken over again, then its queue resumes from where the host's stands now
    local p = self.peer[lid] -- (its moves were not queued while held)
    if p and self.host_set[lid] and (p.from == nil or self:_owner(lid) == p.from) then self.q[lid] = { { x = p.x, y = p.y, d = p.d } } end
  elseif objs[lid] then
    self:_give_back(ctx.box, lid)
  else
    self.orig[lid] = nil
  end
end

--- The partner's "nt" (a talk starts) and "ne" (it ended). ctx: { frame, box, mem }. Crossed talks: an "nt" for the object this
--- player is talking to is ignored (both go on, each game's NPC faces its own player).
---@param t string message type, "nt" or "ne"
---@param msg table
---@param ctx table
function S:on_talk(t, msg, ctx)
  local lid, s = int(msg.l), int(msg.s) or 0
  if not lid or int(msg.g) ~= self.g or int(msg.m) ~= self.m then return end
  local objs = M.read_objects(ctx.mem, self.g, self.m)
  local from = ctx.from -- a trio: the talker's seat (talk numbers are per game); nil in a duo
  local ended = self.ended[from or 0] or {}
  self.ended[from or 0] = ended
  if t == "ne" then
    ended[lid] = math.max(ended[lid] or -1, s)
    local b = self.busy[lid]
    if b and not b.own and b.s <= s and b.from == from then self:_unbusy(ctx, lid, objs) end
    return
  end
  if (ended[lid] or -1) >= s then return end -- its "ne" came first (reordered): no hold
  if self.talk and self.talk.lid == lid then return end
  local dir = M.OPPOSITE[int(msg.f)] or 1
  local o = objs[lid]
  if o then self:_keep_type(ctx.box, lid, o) end
  self.busy[lid] = { dir = dir, at = ctx.frame, s = s, from = from }
  self.q[lid] = nil
  self.stats.nt = self.stats.nt + 1
  local x, y = int(msg.x), int(msg.y)
  if o and x and y and (o.x ~= x or o.y ~= y) then -- on the talker's tile first (a placement is not held by the busy list)
    M.ring_push(ctx.box, lid, { kind = NPC.PLACE, x = x + K.MAP_OFFSET, y = y + K.MAP_OFFSET, arg = dir })
    self.stats.places = self.stats.places + 1
  elseif o and o.d ~= dir then -- already there: turned by the ring too. The stub's hold turns an NPC only while no movement bit is
    -- set, and a copy that replayed a step keeps heldMovementActive and heldMovementFinished until its next step
    M.ring_push(ctx.box, lid, { kind = NPC.FACE, arg = dir })
  end
  self:_write_busy(ctx.box)
end

-- The object of a shared scene this game asks for (ctx.asking) stands still until the scene starts, as the game's own `lock` would
-- hold it: a step taken during the round trip (its own, or one of the host's still to replay) left the talk one tile off here,
-- while the partner's copy was put on the tile it was talked on. A step under way ends first (the hold would cut it halfway).
function S:_asking(ctx, objs)
  local lid = ctx.asking
  for l, b in pairs(self.busy) do
    if b.own and l ~= lid then -- the scene starts (its script faces the object), or the request is over
      self:_unbusy(ctx, l, objs)
    end
  end
  local o = lid and objs[lid]
  local t = self.tpl[lid]
  if not o or self.busy[lid] or not (t and t.synced) then return end -- only what moves on its own needs holding
  self.q[lid] = nil
  M.ring_cancel_steps(ctx.box, lid)
  if o.stepping then return end
  self:_keep_type(ctx.box, lid, o)
  self.busy[lid] = { dir = valid_dir(o.d) and o.d or 1, at = ctx.frame, s = 0, own = true }
end

-- This player's own talks: a script starts and ctx.talk_check names the object the player faces -> "nt"; the script ends -> "ne".
function S:_talk_tick(ctx, objs, sends)
  local started = ctx.script and not self.was_script
  self.was_script = ctx.script
  if self.talk then
    if not ctx.script then sends[#sends + 1] = self:_talk_end() end
    return
  end
  if not started or ctx.ours or not ctx.on then return end
  local lid = ctx.talk_check and ctx.talk_check(objs)
  local o = lid and objs[lid]
  if not o then return end
  local t = self.tpl and self.tpl[lid]
  if t and t.solo then return end -- each player's own script (a pick's ball): never held busy for the partner
  self.talk_n = self.talk_n + 1
  self.talk = { lid = lid, s = self.talk_n, g = self.g, m = self.m }
  sends[#sends + 1] = { t = "nt", g = self.g, m = self.m, l = lid, x = o.x, y = o.y, f = ctx.pos.dir, s = self.talk_n }
end

function S:_talk_end()
  local t = self.talk
  self.talk = nil
  return { t = "ne", g = t.g, m = t.m, l = t.lid, s = t.s }
end

-- ---- field obstacles ----------------------------------------------------------------------------------------------------
-- This game: an object that goes on an obstacle action (cut_tree, smash_rock, or a slow walk with no script running: the boulder's push is a
-- task, not a script; the map's walkers go at the normal pace) is reported once per action ("fq": g, m, l, k, d, x, y; x and y are the
-- tile the object ends on). The echo of a replayed action is muted (fo_mute). A cut or smash is noted (felled) also with no partner
-- here to tell: one that comes later is told then (_retell).
function S:_fo_scan(ctx, objs, sends)
  if next(OBSTACLE) == nil then return end
  for lid in pairs(self.fo_act) do if not objs[lid] then self.fo_act[lid], self.fo_mute[lid] = nil, nil end end
  for lid, o in pairs(objs) do
    local e = OBSTACLE[o.act]
    local prev = self.fo_act[lid]
    self.fo_act[lid] = e and o.act or nil
    if not e then
      self.fo_mute[lid] = nil
    elseif o.act ~= prev then
      local mute = self.fo_mute[lid]
      if e.k ~= 3 then
        self.felled[lid] = { k = e.k, x = o.x, y = o.y }
      elseif not ctx.script and not (mute and ctx.frame - mute <= M.FO_MUTE) then
        self.fo[lid] = nil -- pushed here too, and later: a push of the partner's still waiting is out of date
      end
      if not ctx.on or ctx.paused or mute and ctx.frame - mute <= M.FO_MUTE then
        -- nobody here to tell, or the replay of the partner's own action
      elseif e.k ~= 3 or not ctx.script then
        self.stats.fo_out = self.stats.fo_out + 1
        sends[#sends + 1] = { t = "fq", g = self.g, m = self.m, l = lid, k = e.k, d = e.d, x = o.x, y = o.y }
      end
    end
  end
end

--- The partner's "fq": kept until a tick finds this game free to replay it.
---@param msg table
---@param ctx table
function S:on_obstacle(msg, ctx)
  local lid, k, d, x, y = int(msg.l), int(msg.k), int(msg.d), int(msg.x), int(msg.y)
  if not lid or lid >= PLAYER_LID or int(msg.g) ~= self.g or int(msg.m) ~= self.m or not x or not y then return end
  if k == 3 then
    if not valid_dir(d) or not PUSH_ACT[d] then return end
  elseif (k == 1 or k == 2) and npcdata.actions and npcdata.actions[k == 1 and "cut_tree" or "smash_rock"] then
    d = nil
  else
    return -- an unknown kind, or a game whose data has no such action
  end
  -- A rock on a story flag (removing it sets the flag, and smashing one can open its story): that travels with the story,
  -- so it is never taken from a partner on arrival, nor at all where each player has their own (ctx.apart)
  local t = self.tpl[lid]
  if k ~= 3 and (msg.w == true or ctx.apart) and t and t.flag > M.FLAG_TEMP_LAST then return end
  self.stats.fo_in = self.stats.fo_in + 1
  if k ~= 3 then
    self.felled[lid] = { k = k, x = x, y = y }
    if msg.w == true then -- it was gone before this game came: removed with no action to show
      self.gone[lid] = self.gone[lid] or { from = ctx.from }
      return
    end
    self.gone[lid] = { from = ctx.from }
  end
  self.fo[lid] = { k = k, d = d, x = x, y = y, at = ctx.frame, stage = 0 }
end

-- A partner came to this map, where the trees and rocks stand anew in its game: told again ("fq" with w) what is still gone in
-- this one, as the object's own temporary flag says (a map load clears it). A cut or smash under way is waited for.
function S:_retell(ctx, objs, sends)
  if not self.retell then return end
  for lid in pairs(self.felled) do
    if self.fo[lid] or objs[lid] and (ctx.script or self.fo_act[lid] or self.gone[lid]) then return end
  end
  self.retell = false
  for lid, r in pairs(self.felled) do
    local t = self.tpl[lid]
    if t and t.flag > 0 and t.flag <= M.FLAG_TEMP_LAST and ctx.flag and ctx.flag(t.flag) then
      self.stats.fo_out = self.stats.fo_out + 1
      sends[#sends + 1] = { t = "fq", g = self.g, m = self.m, l = lid, k = r.k, x = r.x, y = r.y, w = true }
    end
  end
end

--- Where a partner is now (a trio: seat `seat`; nil: the partner), or g nil: gone from the room. What they cut or smashed here is
--- back in their game once they are on another map, so a removal not yet done is forgotten (unless a third player still here has
-- it gone too); one who comes here is told (_retell).
---@param seat integer|nil
---@param g integer|nil map group
---@param m integer|nil map number
function S:partner_at(seat, g, m)
  local at = g and g .. ":" .. m
  if at == nil and seat == nil then
    self.where = {}
  elseif self.where[seat or 0] ~= at then
    self.where[seat or 0] = at
    if at and at == self.key then self.retell = true end
  end
  if next(self.gone) == nil or (g == self.g and m == self.m) then return end
  local stays -- a trio: a seat still on this map has them gone too, and the note is now its own
  for s, where in pairs(self.where) do
    if where == self.key then stays = s end
  end
  for lid, r in pairs(self.gone) do
    if seat == nil then
      self.gone[lid] = nil
    elseif r.from == seat then
      if stays then r.from = stays else self.gone[lid] = nil end
    end
  end
end

-- What the partner cut or smashed and is standing here (not held when its "fq" came, or spawned anew): removed, never while a
-- script runs (it may be that script's object).
function S:_gone_tick(ctx, objs)
  for lid, r in pairs(self.gone) do
    if not objs[lid] then
      r.at = nil
    elseif ctx.remove and not ctx.script and not ctx.paused and not self.fo[lid] and not self.busy[lid]
        and (not r.at or ctx.frame - r.at > M.GONE_AGAIN) then
      r.at = ctx.frame
      ctx.remove(lid)
    end
  end
end

-- The replay, one object at a time: the ring entry (the cut or smash action, a slow walk, or a placement when the boulder is not where
-- the push began), then for a cut or smash the removal once the action has run (CMD_REMOVE_OBJ through ctx.remove: it also sets the
-- object's flag). Nothing runs while a script does (the object may be that script's) or outside the overworld (ctx.field false: a
-- menu, a battle): what the partner did waits, also once the partner has left the map. A boulder goes to the last tile pushed, never
-- while a player stands there (ctx.stands). A map change here forgets it (the game loads the map's objects anew).
function S:_fo_tick(ctx, objs)
  local box, field = ctx.box, ctx.field ~= false
  for lid, r in pairs(self.fo) do
    local o = objs[lid]
    if not o then
      self.fo[lid] = nil
    elseif r.stage == 0 then
      if field and not ctx.script and not ctx.saving and not self.busy[lid] and not o.stepping and not M.ring_waits(box, lid) then
        local e
        if r.k == 3 then
          local v = DIRV[r.d]
          if o.x == r.x and o.y == r.y then
            self.fo[lid] = nil -- already pushed here
          elseif ctx.stands and ctx.stands(r.x, r.y) then
            e = nil -- a player stands where it goes: once they have gone
          elseif o.x == r.x - v[1] and o.y == r.y - v[2] then
            e = { kind = NPC.STEP, arg = PUSH_ACT[r.d], flags = r.d }
          else
            e = { kind = NPC.PLACE, x = r.x + K.MAP_OFFSET, y = r.y + K.MAP_OFFSET, arg = r.d } -- the copy stood elsewhere: it goes there
          end
        else
          e = { kind = NPC.STEP, arg = r.k == 1 and npcdata.actions.cut_tree or npcdata.actions.smash_rock }
        end
        if e and M.ring_push(box, lid, e) then
          if e.kind == NPC.STEP and r.k == 3 and ctx.dust then self.stats.dust = self.stats.dust + 1; ctx.dust(r.x, r.y) end -- the push's dust, as the pusher's game shows it
          self.fo_mute[lid] = ctx.frame
          self.stats.fo_run = self.stats.fo_run + 1
          r.stage, r.at, r.place = 1, ctx.frame, e.kind == NPC.PLACE
        end
      end
    elseif M.ring_waits(box, lid) then
      if not field then
        r.at = ctx.frame -- the stub moves nothing in a battle: it waits in the ring
      elseif ctx.frame - r.at > M.FO_WAIT then
        if M.ring_cancel_steps(box, lid) and r.k == 3 then
          r.stage, r.at = 0, ctx.frame -- a step the stub held: asked for again
        else
          self.fo[lid] = nil
        end
      end
    elseif r.k == 3 or r.place then
      self.fo[lid] = nil
    elseif o.done or ctx.frame - r.at > M.FO_ACT then
      if ctx.remove then ctx.remove(lid) end
      if self.gone[lid] then self.gone[lid].at = ctx.frame end
      self.fo[lid] = nil
    end
  end
end

-- ---- the trainer's "!" ----------------------------------------------------------------------------------------------------
-- A trainer that spots the player holds the game's EMOTE_EXCLAMATION_MARK action while the "!" shows. The partner's copy of that
-- trainer shows the same icon over its head (the stub's CMD_ICON, arg 3), once per sighting.

function S:_ex_scan(ctx, objs, sends)
  local want = npcdata.actions and npcdata.actions.exclaim
  if not want then return end
  for lid in pairs(self.ex_seen) do
    if not objs[lid] then self.ex_seen[lid] = nil end
  end
  for lid, o in pairs(objs) do
    local t = self.tpl[lid]
    if t and t.trainer and not t.synced and o.act == want then
      if not self.ex_seen[lid] then
        self.ex_seen[lid] = true
        if ctx.here then
          self.stats.ex_out = self.stats.ex_out + 1
          sends[#sends + 1] = { t = "tx", g = self.g, m = self.m, l = lid }
        end
      end
    else
      self.ex_seen[lid] = nil
    end
  end
end

--- The partner's "tx": kept for a moment, then the "!" shows over this game's copy of that trainer.
---@param msg table
---@param ctx table
function S:on_exclaim(msg, ctx)
  local lid = int(msg.l)
  if not lid or lid >= PLAYER_LID or int(msg.g) ~= self.g or int(msg.m) ~= self.m then return end
  local t = self.tpl[lid]
  if not (t and t.trainer and not t.synced) then return end
  self.stats.ex_in = self.stats.ex_in + 1
  self.ex_in[lid] = ctx.frame
end

function S:_ex_tick(ctx, objs)
  for lid, at in pairs(self.ex_in) do
    local o = objs[lid]
    self.ex_in[lid] = nil
    if o and o.slot and ctx.exclaim and ctx.frame - at <= 60 then ctx.exclaim(o.slot) end
  end
end

-- ---- trainers that walked -------------------------------------------------------------------------------------------------
-- A trainer that sees the player walks to him in this game only (held movements from a task, not a script), and the spot leaves it on
-- its new tile facing the player (the game's own FACE type), until the map reloads. The partner's copy stays where it was. A
-- trainer's tile and facing that changed and held for TW_STABLE frames is sent ("tw": g, m, l, x, y, d); the partner walks its copy
-- there (one step, or a placement when farther) and turns it, once no script and no battle runs. Objects the ring drives (a
-- synced walker) are the "nm" sync's, not this one's.
-- A turn on the same tile is told only once this game's script is over. Every talk turns a trainer to its talker and his own
-- type turns him back; told at once, a partner reading the same words kept that tile and replayed it after its own script had
-- walked him away (the stair guard of Emerald's Space Center stayed on the stairs in both games).

function S:_tw_scan(ctx, objs, sends)
  for lid in pairs(self.tw_base) do
    if not objs[lid] then self.tw_base[lid], self.tw_cand[lid] = nil, nil end
  end
  for lid, o in pairs(objs) do
    local t = self.tpl[lid]
    local b = self.tw_base[lid]
    if not (t and t.trainer and not t.synced) or self.tw[lid] then
      self.tw_base[lid], self.tw_cand[lid] = nil, nil
    elseif not b or not ctx.here then
      self.tw_base[lid], self.tw_cand[lid] = { x = o.x, y = o.y, d = o.d }, nil -- nobody to tell: this is where it stands
    elseif o.x == b.x and o.y == b.y and (o.d == b.d or ctx.script) then
      self.tw_cand[lid] = nil
    elseif not o.stepping then
      local c = self.tw_cand[lid]
      if not (c and c.x == o.x and c.y == o.y and c.d == o.d) then
        self.tw_cand[lid] = { x = o.x, y = o.y, d = o.d, at = ctx.frame }
      elseif ctx.frame - c.at >= M.TW_STABLE then
        self.tw_base[lid], self.tw_cand[lid] = { x = o.x, y = o.y, d = o.d }, nil
        self.stats.tw_out = self.stats.tw_out + 1
        sends[#sends + 1] = { t = "tw", g = self.g, m = self.m, l = lid, x = o.x, y = o.y, d = o.d }
      end
    end
  end
end

--- The partner's "tw": kept until a tick finds this game free to replay it.
---@param msg table
---@param ctx table
function S:on_trainer(msg, ctx)
  local lid, x, y, d = int(msg.l), int(msg.x), int(msg.y), int(msg.d)
  if not lid or lid >= PLAYER_LID or int(msg.g) ~= self.g or int(msg.m) ~= self.m or not x or not y or not valid_dir(d) then return end
  local t = self.tpl[lid]
  if not (t and t.trainer and not t.synced) then return end
  self.stats.tw_in = self.stats.tw_in + 1
  self.tw[lid] = { x = x, y = y, d = d, at = ctx.frame, typed = false }
  self.tw_base[lid], self.tw_cand[lid] = { x = x, y = y, d = d }, nil
end

-- The replay: the copy walks or is placed on the tile, turns, then gets the FACE type of the facing (what the spotted game left).
function S:_tw_tick(ctx, objs)
  local box = ctx.box
  for lid, r in pairs(self.tw) do
    local o = objs[lid]
    if o and r.turn == nil then r.turn = o.x == r.x and o.y == r.y end
    if not o or ctx.frame - r.at > M.TW_WAIT then
      self.tw[lid] = nil
    elseif r.turn and (o.x ~= r.x or o.y ~= r.y) then
      -- only a turn was asked and this game's own script has walked him since: that is newer, and the partner hears of it
      self.tw[lid], self.tw_base[lid] = nil, { x = r.x, y = r.y, d = r.d }
    elseif ctx.on and not ctx.script and not ctx.saving and not ctx.paused and not self.busy[lid] and not o.stepping
        and not M.ring_waits(box, lid) then
      local e
      if o.x ~= r.x or o.y ~= r.y then
        e = M.plan(o, { { x = r.x, y = r.y, d = r.d } })
        if e and e.kind == NPC.PLACE then e.x, e.y = e.x + K.MAP_OFFSET, e.y + K.MAP_OFFSET end
      elseif o.d ~= r.d then
        e = { kind = NPC.FACE, arg = r.d }
      elseif not r.typed then
        e = { kind = NPC.TYPE, arg = M.FACE_TYPE[r.d] }
      else
        self.tw[lid] = nil
      end
      if e and M.ring_push(box, lid, e) then
        self.stats.tw_run = self.stats.tw_run + 1
        r.at, r.typed = ctx.frame, e.kind == NPC.TYPE
      end
    end
  end
end

-- ---- services -----------------------------------------------------------------------------------------------------
-- A service NPC (the Pokemon Center nurse) plays an effect in the talker's game only. While this player's own talk runs, the
-- game's heal effect task (Task_PokecenterHeal) is looked for; when it shows up, "sy" tells the partner (kind, the talk, the
-- party size and where the talker stands). The partner's game replays the effect through the stub (SVC_REQ; the effect is
-- FldEff_PokecenterHeal, a cosmetic task: no party, money or save is touched) only if it is on the same map with the NPC
-- on screen and no script running, moves the effect by the tiles between the two players, and holds the controls (SVC_HOLD,
-- counted down by the stub, so it frees itself) while the task lasts. It lets go when the task ends, on SVC_MAX frames, a
-- map change or the partner leaving.

-- The talker's game: the effect's task appeared during this player's talk -> "sy" (once per talk).
function S:_svc_scan(ctx, sends)
  local tk = self.talk
  if not tk or tk.svc or not ctx.script or not A.Task_PokecenterHeal or not ctx.on then return end
  local want, mem = A.Task_PokecenterHeal | 1, ctx.mem
  for i = 0, TASKS - 1 do
    local t = A.gTasks + i * TASK_BYTES
    if mem.read8(t + 4) ~= 0 and mem.read32(t) == want then
      tk.svc = true
      self.stats.sv_out = self.stats.sv_out + 1
      sends[#sends + 1] = { t = "sy", k = mailbox.SVC.HEAL, g = tk.g, m = tk.m, l = tk.lid, s = tk.s,
        n = mem.read16(t + 8 + 2), x = ctx.pos.x, y = ctx.pos.y }
      return
    end
  end
end

--- The partner's "sy". ctx: { frame }. Kept until the next tick, which knows whether this game can show it.
---@param msg table
---@param ctx table
function S:on_service(msg, ctx)
  local k, lid = int(msg.k), int(msg.l)
  local x, y, n = int(msg.x), int(msg.y), int(msg.n)
  if k ~= mailbox.SVC.HEAL or not lid or not x or not y or int(msg.g) ~= self.g or int(msg.m) ~= self.m then return end
  self.stats.sv_in = self.stats.sv_in + 1
  self.svc_in = { k = k, l = lid, x = x, y = y, n = math.max(0, math.min(n or 0, 6)), at = ctx.frame }
end

-- Let go of the controls and drop what waits. abort: the effect may still be going (its task dies with a map change, the music
-- it stopped goes on).
function S:_svc_stop(box, abort)
  self.svc_in = nil
  if not self.svc then return end
  box:set_u8("SVC_HOLD", 0)
  if abort and box:u8("SVC_STATE") == 1 then box:set_u8("SVC_REQ", mailbox.SVC.ABORT) end
  self.svc = nil
end

function S:_svc_tick(ctx, objs)
  local box, pos, v = ctx.box, ctx.pos, self.svc
  if v then
    local live = box:u8("SVC_STATE") == 1
    if not ctx.on or ctx.frame - v.at > M.SVC_MAX then
      self:_svc_stop(box, true)
    elseif box:u8("SVC_REQ") ~= 0 then -- the stub has not taken it yet (or has no such effect)
      if ctx.frame - v.at > M.SVC_START then box:set_u8("SVC_REQ", 0); self:_svc_stop(box, false) end
    elseif live then
      v.seen = true
      box:set_u8("SVC_HOLD", M.SVC_HOLD)
    elseif v.seen or ctx.frame - v.at > M.SVC_START then
      self:_svc_stop(box, false) -- the effect ended (or never began): nothing more to hold
    end
    return
  end
  local w = self.svc_in
  if not w then return end
  if not ctx.on or ctx.frame - w.at > M.SVC_WAIT then self.svc_in = nil; return end
  if ctx.script or ctx.paused or ctx.saving then return end
  local o = objs[w.l]
  if not o or math.abs(o.x - pos.x) > M.SVC_SEE_X or math.abs(o.y - pos.y) > M.SVC_SEE_Y then self.svc_in = nil; return end
  local dx, dy = math.max(-100, math.min(100, w.x - pos.x)), math.max(-100, math.min(100, w.y - pos.y))
  box:set_u8("SVC_DX", dx); box:set_u8("SVC_DY", dy) -- two's complement bytes
  box:set_u8("SVC_HOLD", M.SVC_HOLD)
  box:set_u8("SVC_REQ", w.k | (w.n << 2)) -- last: the stub starts on it
  self.stats.sv_run = self.stats.sv_run + 1
  self.svc, self.svc_in = { at = ctx.frame }, nil
end

-- A talk the stub refused (a busy NPC): ctx.refused() shows the notice (the caller rate-limits it).
function S:_refused(ctx, box, objs)
  local n = box:u8("NPC_REFUSED_N")
  if self.refused_seen == nil then self.refused_seen = n end
  if n == self.refused_seen then return end
  self.refused_seen = n
  box:set_u8("NPC_REFUSED", 0)
  self.stats.refused = self.stats.refused + 1
  if ctx.refused then ctx.refused(self:_talker(ctx, objs)) end
end

local AHEAD = { { 0, 1 }, { 0, -1 }, { -1, 0 }, { 1, 0 } } -- by facing: down, up, left, right

-- The seat that talks to the busy NPC in front of this player (or behind the counter in front), nil in a duo or when none is there.
function S:_talker(ctx, objs)
  local pos, best, far = ctx.pos, nil, nil
  local a = AHEAD[pos.dir]
  for lid, b in pairs(self.busy) do
    local o = objs[lid]
    for n = 1, a and o and 2 or 0 do
      if o.x - pos.x == n * a[1] and o.y - pos.y == n * a[2] and (not far or n < far) then best, far = b.from, n end
    end
  end
  return best
end

--- What this game holds of the map's self-moving objects, at most SNAP_MAX: { lid, x, y, d } (zg's `n`).
---@param mem table memory accessor
---@param pos table `{ group, map }`
---@return table[]
function S:snapshot(mem, pos)
  local out = {}
  for lid, o in pairs(M.read_objects(mem, pos.group, pos.map)) do
    local t = self.tpl[lid]
    if t and t.synced then out[#out + 1] = { lid, o.x, o.y, o.d } end
  end
  table.sort(out, function(a, b) return a[1] < b[1] end)
  while #out > M.SNAP_MAX do out[#out] = nil end
  return out
end

--- Before a shared scene starts here: this game's objects go to the tiles the asker's stand on (zq's `o`, zg's `n`). Returns true
--- once nothing is left to place and the ring is empty (the scene may start), false while placements wait.
---@param box table mailbox accessor
---@param mem table memory accessor
---@param pos table `{ group, map }`
---@param list table[] `{ lid, x, y, d }` entries
---@return boolean
function S:place_all(box, mem, pos, list)
  local objs = M.read_objects(mem, pos.group, pos.map)
  local waits = false
  for _, e in ipairs(entries(list)) do
    local o = objs[e.lid]
    if o and (o.x ~= e.x or o.y ~= e.y or (valid_dir(e.d) and o.d ~= e.d)) then
      waits = true
      if not M.ring_waits(box, e.lid) then
        M.ring_push(box, e.lid, { kind = NPC.PLACE, x = e.x + K.MAP_OFFSET, y = e.y + K.MAP_OFFSET,
          arg = valid_dir(e.d) and e.d or 0 })
      end
    end
    self.q[e.lid] = nil
  end
  return not waits and M.ring_used(box) == 0
end

return M
