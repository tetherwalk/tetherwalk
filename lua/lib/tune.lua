-- SPDX-License-Identifier: GPL-3.0-or-later

-- The per-level AI knobs of the difficulty retune.
-- AI only: the enemy parties are never touched. Three numbers per (game, level, battle mode), all stored in the game's own tune table
-- (lua/data/tune.lua for English Emerald, lua/data/bpre/tune.lua for English FireRed, calibrated there; every translated
-- dump and English revision has its own copy of its family's rows, see tools/tune-table.mjs COPIES; no hack has one, so no hack changes):
--   s  the blunder rate, 0..2. At each AI move decision a hash draw u: u < min(s, 1) replaces the native move by a blunder, the weakest
--      legal move with probability max(0, s - 1), else a uniform random legal move. Path (b): the opponent controller has answered
--      CHOOSEMOVE, the engine reads the answer on the next frame, and the answer's slot byte is rewritten in between. The action
--      (fight, switch, item), the replacements and everything else stay the game's own.
--      Policy (below): a row may name another replacement for the gated decisions: "damage" (the move with the least expected
--      damage, a status move counting 0) or "mix" (half of the replacements that, half a uniform random legal move); s is then the gate
--      rate 0..1. A row with no policy is the blunder above.
--   h  the flag mix, 0..1 (the Hard step). Path (a): before each turn's decisions the trainer's 32-bit aiFlags in the ROM copy is
--      rewritten to own | 7 with probability h, else to own, only where 0 < h < 1 and only for a trainer whose own flags lack one of
--      the three standard bits (category A). Written at the rising edge of the turn selection, which is before the first emission
--      of the turn; put back when the battle ends or the knob goes idle.
--   q  the search mix, 0..1 (the Extreme step): a per-decision draw inside Extreme+'s hook (lib/aiplus_hook.lua opts.q), not here.
--      M.u01 below is the draw both use.
-- Every draw is a hash of (trainer, turn, battler, salt, run seed): never gRngValue, so a battle replays for a seed and the game's own
-- random stream is untouched. The one read of gRngValue is the run seed, taken once when a battle is first seen.
-- Idle (nothing read per frame beyond the outcome and the main function pointer, nothing written): outside trainer battles, when every
-- value is 0, when Extreme+ owns the battler, on the slave of a pair, and for a ROM with no table of its own.
-- A ROM with no own tune file gets no table and no family fallback at run time: it plays the default flag words.
local search = require("lib.aiplus_search")
local romselect = require("lib.romselect")
local M = {}

-- pret structs (the same on Emerald and FireRed); the hook (lib/aiplus_hook.lua) holds the same numbers for its legality check, which
-- legal_moves() below mirrors rule for rule
M.TR = { bytes = 40, ai = 0x1C }
M.BM = { bytes = 0x58, moves = 0x0C, pp = 0x24, hp = 0x28, status2 = 0x50, atk = 0x02, def = 0x04, spa = 0x08, spd = 0x0A, type1 = 0x21, type2 = 0x22, level = 0x2A }
M.MOVE = { bytes = 12, power = 1, type = 2, accuracy = 3, target = 6 }
M.DISABLE = { bytes = 0x1C, disabledMove = 4, encoredMove = 6, tauntTimer = 0x13 }
M.BS = { choicedMove = 0xC8 }
M.STATUS2_TORMENT = 1 << 31
M.STATUS3_IMPRISONED_OTHERS = 1 << 13
M.CMD = { CHOOSEMOVE = 20, TWORETURNVALUES = 33, NOP = 0x38 }
M.BUFFER = 0x200
-- include/constants/battle_move_effects.h MOVE_TARGET_*: a move that needs the controller's target byte
M.TARGET_SELECTED, M.TARGET_DEPENDS, M.TARGET_USER_OR_SELECTED = 0, 1, 2
M.SALT = { gate = 0, mode = 1, pick = 2, flags = 3, search = 4, replace = 5, target = 6 }

-- ---- the draw
--- A uniform draw in [0, 1) from (trainer, turn, battler, salt, seed). The same arithmetic as the offline calibration probe.
---@param t integer trainer id
---@param turn integer
---@param b integer battler
---@param salt integer
---@param seed integer?
---@return number
function M.u01(t, turn, b, salt, seed)
  local h = (t * 2654435761 + turn * 40503 + b * 97 + salt * 7919 + (seed or 0)) & 0xFFFFFFFF
  h = ((h ~ (h >> 15)) * 2246822519) & 0xFFFFFFFF
  h = ((h ~ (h >> 13)) * 3266489917) & 0xFFFFFFFF
  h = h ~ (h >> 16)
  return h / 4294967296
end

-- ---- the table
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

-- the replacement policies a blunder row may name. A row with none (or "random") is the original blunder: a uniform random legal
-- move, the weakest by base power for the part of s above 1.
M.POLICIES = { random = true, damage = true, mix = true }

--- The values of one level in one battle mode: { s, h, q, policy } as numbers (a missing or malformed field is 0; the policy is nil or
--- "damage" | "mix", and s is the gate rate, 0..1, under one), or nil.
---@param tbl table? tune table
---@param mode "singles"|"doubles"
---@param level string AI level
---@return table? values
function M.values(tbl, mode, level)
  local m = type(tbl) == "table" and tbl[mode]
  local row = type(m) == "table" and m[level]
  if type(row) ~= "table" then return nil end
  local policy = (row.policy ~= "random" and M.POLICIES[row.policy]) and row.policy or nil
  return { s = clamp(tonumber(row.s) or 0, 0, policy and 1 or 2), h = clamp(tonumber(row.h) or 0, 0, 1), q = clamp(tonumber(row.q) or 0, 0, 1),
    short = row.short == true, policy = policy }
end

--- Is every knob 0 (the knob layer has nothing to do)? `orf` = flag bits the level always plays (Extreme's Hard flags under the hook)
---@param v table? values from M.values
---@return boolean
function M.is_zero(v) return v == nil or (v.s <= 0 and v.h <= 0 and (v.orf or 0) == 0) end

--- a table calibrated by the retune says `tuned = true`. On a ROM with such a table the tuned levels
--- (very_easy, easy, hard, extreme) play what the bench measured: lib/tweaks.lua leaves each trainer's own flags in the ROM and this
--- module's runner owns the flag word of the battle (own, own | 7, the h mix or Extreme+'s), the blunder and the search mix. A table
--- without the field (the neutral placeholder) leaves the default flag words to tweaks.lua.
---@param tbl table?
---@return boolean
function M.is_tuned(tbl) return type(tbl) == "table" and tbl.tuned == true end

--- The table of the loaded ROM, or nil. Only the ROM's own file: bpee's lives in lua/data/tune.lua (its data is the root folder), any
--- other ROM's in lua/data/<dir>/tune.lua. require("data.tune") would hand bpee's table to every ROM with a data folder, because the
--- ROM router falls back to the root file (romselect.lua), so the file is asked for by its folder name and never by fallback. Through
--- require, never a search of package.path: in mGBA that path holds the mod's folder only inside require, and a search in play finds nothing.
---@param rec table ROM record (romselect.current)
---@return table? tune table
function M.load(rec)
  if type(rec) ~= "table" then return nil end
  local ok, tbl
  if rec.dir == nil then
    if rec.id ~= "bpee" then return nil end
    ok, tbl = pcall(require, "data.tune")
  else
    ok, tbl = pcall(require, "data." .. rec.dir .. ".tune")
  end
  if not ok or type(tbl) ~= "table" or type(tbl.version) ~= "number" then return nil end
  return tbl
end

-- ---- the flag mix
--- The aiFlags word to play for a draw u: own | 7 when u < h and the trainer is category A (own & 7 ~= 7), else own. h >= 1 is always
--- own | 7 (the runner writes it for a tuned Hard whose row is 1, where tweaks.lua no longer does).
---@param own integer the trainer's own aiFlags word
---@param h number mix rate 0..1
---@param u number draw in [0, 1)
---@return integer flags
function M.mix_flags(own, h, u)
  if h <= 0 or own & 7 == 7 then return own end
  return u < h and (own | 7) or own
end

-- ---- the blunder
-- The moves the game lets the battler `b` pick this turn: { [slot] = true|false } for slots 0..3. Mirrors H:legal_moves of
-- lib/aiplus_hook.lua (PP, Disable, Encore, Choice, Torment, Taunt, Imprison); without them the offline probe matched 97.3 % of the legal sets on FireRed.
-- mem = { read8, read16, read32 }; AD = addresses (mons, moves, disable, bstruct, lastMoves, statuses3, absent); double = bool
local function live(mem, AD, b)
  if mem.read16(AD.mons + b * M.BM.bytes + M.BM.hp) == 0 then return false end
  return not AD.absent or mem.read8(AD.absent) & (1 << b) == 0
end
M.live = live

local function foes_of(mem, AD, b, double)
  local f = b ~ 1
  if not double then return { f } end
  local out = {}
  for _, x in ipairs({ f & 1, (f & 1) | 2 }) do if live(mem, AD, x) then out[#out + 1] = x end end
  return out
end
M.foes_of = foes_of

--- The move slots battler b can choose now, after Disable, Encore, Taunt, Torment, Imprison and a choice item.
---@param mem table memory reader
---@param AD table battle addresses by name
---@param b integer battler
---@param double boolean? doubles battle
---@return integer[] slots
function M.legal_moves(mem, AD, b, double)
  local m = AD.mons + b * M.BM.bytes
  local ok = {}
  local dis = AD.disable and (AD.disable + b * M.DISABLE.bytes)
  local disabled = dis and mem.read16(dis + M.DISABLE.disabledMove) or 0
  local encored = dis and mem.read16(dis + M.DISABLE.encoredMove) or 0
  local bs = AD.bstruct and mem.read32(AD.bstruct)
  local choiced = (bs and bs ~= 0) and mem.read16(bs + M.BS.choicedMove + b * 2) or 0
  local torment = mem.read32(m + M.BM.status2) & M.STATUS2_TORMENT ~= 0
  local last = (torment and AD.lastMoves) and mem.read16(AD.lastMoves + b * 2) or 0
  local taunted = dis and mem.read8(dis + M.DISABLE.tauntTimer) & 0xF ~= 0
  local imprisoned = {}
  if AD.statuses3 then
    for _, f in ipairs(foes_of(mem, AD, b, double)) do
      if mem.read32(AD.statuses3 + f * 4) & M.STATUS3_IMPRISONED_OTHERS ~= 0 then
        for s = 0, 3 do imprisoned[mem.read16(AD.mons + f * M.BM.bytes + M.BM.moves + s * 2)] = true end
      end
    end
  end
  local has_choiced = false
  for s = 0, 3 do
    if choiced ~= 0 and choiced ~= 0xFFFF and mem.read16(m + M.BM.moves + s * 2) == choiced then has_choiced = true end
  end
  for s = 0, 3 do
    local mv = mem.read16(m + M.BM.moves + s * 2)
    local good = mv ~= 0 and mem.read8(m + M.BM.pp + s) > 0 and mv ~= disabled
    if encored ~= 0 and mv ~= encored then good = false end
    if has_choiced and mv ~= choiced then good = false end
    if torment and mv == last then good = false end
    if mv ~= 0 and imprisoned[mv] then good = false end
    if good and taunted and mem.read8(AD.moves + mv * M.MOVE.bytes + M.MOVE.power) == 0 then good = false end
    ok[s] = good
  end
  return ok
end

--- The expected damage of battler b's move in `slot` against the foes it can hit: the pret damage formula of search.estimate (level,
--- attack or special attack by the move's type, the foe's defence, STAB, the type chart) times the hit chance (the move's accuracy, 0 =
--- never misses), the best over the live foes. A move with no power (status) is 0. `chart` = search.chart(...) of the ROM's table.
---@param mem table
---@param AD table
---@param chart table type chart
---@param b integer
---@param slot integer move slot 0-3
---@param double boolean?
---@return integer
function M.expected_damage(mem, AD, chart, b, slot, double)
  local m = AD.mons + b * M.BM.bytes
  local mv = mem.read16(m + M.BM.moves + slot * 2)
  if mv == 0 then return 0 end
  local rec = AD.moves + mv * M.MOVE.bytes
  local power = mem.read8(rec + M.MOVE.power)
  if power < 2 then return 0 end
  local att = { level = mem.read8(m + M.BM.level), atk = mem.read16(m + M.BM.atk), spa = mem.read16(m + M.BM.spa),
    types = { mem.read8(m + M.BM.type1), mem.read8(m + M.BM.type2) } }
  local move = { power = power, type = mem.read8(rec + M.MOVE.type) }
  local acc = mem.read8(rec + M.MOVE.accuracy)
  local hit = acc == 0 and 1 or math.min(acc, 100) / 100
  local best = 0
  for _, f in ipairs(foes_of(mem, AD, b, double)) do
    local fm = AD.mons + f * M.BM.bytes
    local def = { def = mem.read16(fm + M.BM.def), spd = mem.read16(fm + M.BM.spd), types = { mem.read8(fm + M.BM.type1), mem.read8(fm + M.BM.type2) } }
    local d = search.estimate(att, def, move, chart) * hit
    if d > best then best = d end
  end
  return best
end

--- The slot of a blunder, or nil when the native move stands. u1 = the gate draw, u2 = weakest-or-random (policy "mix": damage-or-random),
--- u3 = which random move (or which of the tied weakest). `power(slot)` = the move's base power. Pure: the unit tests drive it.
--- policy "damage" replaces with the legal move of the least `damage(slot)` (ties by u3), "mix" does that for u2 < 0.5 and a
--- uniform random legal move otherwise; with a policy s is the gate rate only (s above 1 is 1).
---@param s number blunder gate rate
---@param legal integer[] legal slots
---@param power fun(slot:integer):integer
---@param u1 number
---@param u2 number
---@param u3 number
---@param policy "damage"|"mix"|nil
---@param damage (fun(slot:integer):integer)?
---@return integer? slot
function M.pick(s, legal, power, u1, u2, u3, policy, damage)
  if s <= 0 or u1 >= math.min(s, 1) then return nil end
  local list = {}
  for slot = 0, 3 do if legal[slot] then list[#list + 1] = slot end end
  if #list == 0 then return nil end
  if policy == "damage" or (policy == "mix" and u2 < 0.5) then
    local low, tied = nil, {}
    for _, slot in ipairs(list) do
      local d = damage(slot)
      if low == nil or d < low - 1e-9 then low, tied = d, { slot } elseif d <= low + 1e-9 then tied[#tied + 1] = slot end
    end
    return tied[1 + math.floor(u3 * #tied)], "damage"
  end
  if policy == "mix" then return list[1 + math.floor(u3 * #list)], "random" end
  if u2 < math.max(0, s - 1) then
    local best, bp = list[1], power(list[1])
    for i = 2, #list do
      local p = power(list[i])
      if p < bp then best, bp = list[i], p end
    end
    return best, "weakest"
  end
  return list[1 + math.floor(u3 * #list)], "random"
end

-- ---- the tuner of a battle
local T = {}
T.__index = T

--- opts:
---   mem      { read8, read16, read32, write8 } (lib/aiplus.lua emu_mem(), or the harness's)
---   AD       addresses by pret name: mainFunc, turnSel, outcome, funcs? no; exec, bufA, bufB, comm, mons, moves, absent, partyIdx,
---            disable, bstruct, lastMoves, statuses3, trainers, rng (gRngValue)
---   standby  STATE_WAIT_ACTION_CONFIRMED_STANDBY of this game (symbols.lua const): the move answer waits one state below it
---   battlers the battlers this tuner may rewrite (default { 1, 3 }, the enemy side)
---   values   function(self) -> { [battler] = { s, h } } | nil, asked at each turn's edge; nil = idle for the turn
---   trainer  function() -> the trainer id of the battle (the hash input)
---   double   function() -> bool, the battle is a doubles one
---   flags    { get = function() -> own 32-bit aiFlags word, set = function(word) } the trainer record in the ROM copy, or nil
---   seed     the run seed (default: gRngValue read once, at the battle's first turn)
---   probe    true: count where each forced move landed (stats.land / miss / none / gone), through the PP drop at the next turn edge
---   manual   true: frame() only follows the turn edges (values, flag mix); the caller calls decide(b) itself when the battler's move
---            answer is in its buffer (the bench's player seat, whose answers pass through the arena's own swap)
---@param opts table
---@return table tuner
function M.new(opts)
  local self = setmetatable({}, T)
  self.mem, self.AD, self.opts, self.standby = opts.mem, opts.AD, opts, opts.standby
  self.battlers = opts.battlers or { 1, 3 }
  self.turn, self.vals = 0, nil
  self.stats = { dec = 0, forced = 0, changed = 0, land = 0, miss = 0, none = 0, gone = 0, mixed = 0, own = 0 }
  self.decided, self.pend = {}, {}
  return self
end

local function bufA(self, b) return self.AD.bufA + b * M.BUFFER end
local function bufB(self, b) return self.AD.bufB + b * M.BUFFER end

--- The seed of this battle's draws.
---@return integer
function T:seed()
  if self.run_seed == nil then
    self.run_seed = self.opts.seed or M.run_seed(self.mem, self.AD)
  end
  return self.run_seed
end

--- The seed of a battle's draws: gRngValue where the symbols have it (the bench's), else 0 (the English games' symbol files carry none;
--- found the same). 0 keeps two consoles of a pair battle agreeing; a frame counter would not.
---@param mem table
---@param AD table
---@return integer
function M.run_seed(mem, AD)
  if AD.rng then return mem.read32(AD.rng) end
  return 0
end

--- The flag words of the battle, each with the battlers that play it: opts.words = { { battlers, get, set } } (a pair battle: one per
--- trainer), else the one opts.flags for every battler.
---@return table[] words
function T:words()
  if not self.list then
    local fl = self.opts.flags
    self.list = self.opts.words or (fl and { { battlers = self.battlers, get = fl.get, set = fl.set } }) or {}
  end
  return self.list
end

local function put_back(w)
  if w.base and w.get() ~= w.base then w.set(w.base) end
  w.base = nil
end

--- the aiFlags words put back, once, when the tuner goes idle or the battle ends
function T:restore()
  for _, w in ipairs(self:words()) do put_back(w) end
  self.flags_on = false
end

--- The edge: a new turn selection begins. The values for the turn, the flag draw, and the landing check of the last forced moves.
function T:edge()
  self.turn = self.turn + 1
  local mem, AD = self.mem, self.AD
  -- where last turn's forced moves landed (probe only)
  for b, p in pairs(self.pend) do
    self.pend[b] = nil
    local m = AD.mons + b * M.BM.bytes
    local idx = AD.partyIdx and mem.read16(AD.partyIdx + b * 2)
    if (idx and idx ~= p.idx) or mem.read16(m) ~= p.species then self.stats.gone = self.stats.gone + 1
    else
      local hit, other = false, false
      for s = 0, 3 do
        if mem.read8(m + M.BM.pp + s) < p.pp[s] then if s == p.slot then hit = true else other = true end end
      end
      local k = (hit and not other) and "land" or (other and "miss" or "none")
      self.stats[k] = self.stats[k] + 1
    end
  end
  self.decided = {}
  self.vals = self.opts.values and self.opts.values(self) or nil
  -- path (a): the flag words for this turn, one draw for all of them
  local u, on, mixed
  for _, w in ipairs(self:words()) do
    local h, orf = 0, 0
    for _, b in ipairs(w.battlers) do
      local v = self.vals and self.vals[b]
      if v then h = math.max(h, v.h or 0); orf = orf | (v.orf or 0) end
    end
    if orf ~= 0 or h > 0 then
      if not w.base then w.base = w.get() end
      u = u or M.u01(self.opts.trainer(), self.turn, 1, M.SALT.flags, self:seed())
      local want = orf ~= 0 and (w.base | orf) or M.mix_flags(w.base, h, u)
      if w.get() ~= want then w.set(want) end
      on, mixed = true, mixed or want ~= w.base
    else
      put_back(w)
    end
  end
  self.flags_on = on == true
  if on then self.stats[mixed and "mixed" or "own"] = self.stats[mixed and "mixed" or "own"] + 1 end
end

--- Path (b): battler b's move answer is in its buffer and the engine has not read it. Rewrites the slot (and the target byte where
--- the new move needs one) when the draw says blunder. Returns the slot forced, or nil.
---@param b integer
---@return integer? slot
function T:answer_edit(b)
  local v = self.vals and self.vals[b]
  if not v or v.s <= 0 then return nil end
  self.stats.dec = self.stats.dec + 1
  local mem, AD = self.mem, self.AD
  local double = self.opts.double()
  local t, seed = self.opts.trainer(), self:seed()
  local legal = M.legal_moves(mem, AD, b, double)
  local m = AD.mons + b * M.BM.bytes
  local function power(slot) return mem.read8(AD.moves + mem.read16(m + M.BM.moves + slot * 2) * M.MOVE.bytes + M.MOVE.power) end
  local damage
  if v.policy then
    self.chart = self.chart or search.chart(function(i) return mem.read8(AD.typeChart + i) end)
    damage = function(slot) return M.expected_damage(mem, AD, self.chart, b, slot, double) end
  end
  local slot = M.pick(v.s, legal, power, M.u01(t, self.turn, b, M.SALT.gate, seed), M.u01(t, self.turn, b, M.SALT.mode, seed),
    M.u01(t, self.turn, b, M.SALT.pick, seed), v.policy, damage)
  if not slot then return nil end
  local B = bufB(self, b)
  local native = mem.read8(B + 2)
  if slot ~= native then
    mem.write8(B + 2, slot)
    self.stats.changed = self.stats.changed + 1
  end
  -- a move that wants a target byte gets a live foe: the native one when it is, else the first live foe by a draw
  local mv = mem.read16(m + M.BM.moves + slot * 2)
  local tgt = mem.read8(AD.moves + mv * M.MOVE.bytes + M.MOVE.target)
  if tgt == M.TARGET_SELECTED or tgt == M.TARGET_DEPENDS or tgt == M.TARGET_USER_OR_SELECTED then
    local foes = foes_of(mem, AD, b, double)
    local cur = mem.read8(B + 3)
    local ok = false
    for _, f in ipairs(foes) do if f == cur then ok = true end end
    if not ok and #foes > 0 then
      mem.write8(B + 3, foes[1 + math.floor(M.u01(t, self.turn, b, M.SALT.target, seed) * #foes)])
    end
  end
  self.stats.forced = self.stats.forced + 1
  if self.opts.probe then
    local pp = {}
    for s = 0, 3 do pp[s] = mem.read8(m + M.BM.pp + s) end
    self.pend[b] = { slot = slot, pp = pp, idx = AD.partyIdx and mem.read16(AD.partyIdx + b * 2), species = mem.read16(m) }
  end
  return slot
end

--- The same as answer_edit for a caller that knows the answer is there (T:frame in manual mode): once per battler per turn.
---@param b integer
---@return integer? slot
function T:decide(b)
  if self.decided[b] == self.turn then return nil end
  self.decided[b] = self.turn
  return self:answer_edit(b)
end

--- Once per frame, after the frame's game code ran (the Lua frame callback). Cheap when idle.
function T:frame()
  local mem, AD = self.mem, self.AD
  if mem.read8(AD.outcome) ~= 0 then
    if self.flags_on then self:restore() end
    self.inTurn = false
    return
  end
  local inTurn = (mem.read32(AD.mainFunc) & ~1) == (AD.turnSel & ~1)
  if inTurn and not self.inTurn then self:edge() end
  self.inTurn = inTurn
  if not inTurn or not self.vals or self.opts.manual then return end
  -- A link battle (the pair battle): the command is over when it has arrived (bits 28-31) and both games have said so (a bit per player),
  -- and the game's ExecCompleted has left CONTROLLER_TERMINATOR_NOP where the command was. The state below says which answer it is
  local link = AD.typeFlags and AD.link and mem.read32(AD.typeFlags) & AD.link ~= 0
  local cmd, bits = link and M.CMD.NOP or M.CMD.CHOOSEMOVE, link and 0x10000011 or 1
  local exec = mem.read32(AD.exec)
  for _, b in ipairs(self.battlers) do
    local v = self.vals[b]
    if v and v.s > 0 and self.decided[b] ~= self.turn and exec & (bits << b) == 0
       and mem.read8(bufA(self, b)) == cmd and mem.read8(bufB(self, b)) == M.CMD.TWORETURNVALUES
       and mem.read8(AD.comm + b) == self.standby - 1 then
      self.decided[b] = self.turn
      self:answer_edit(b)
    end
  end
end

-- ---- the values a level plays
--- The values for a battle of `mode` ("singles" | "doubles") at AI level `level`: { s, h, q, orf, hook } or nil when the level has no knob
--- (original, custom) or no row. Pure. `can_hook` is not read (the caller's ctx.hook decides
--- whether the search runs). Untuned table (the placeholder): only the level's own knob is read (very_easy and easy: s; hard: h; extreme: q), the flag words
--- are tweaks.lua's. Tuned table, the values the bench measured:
---   very_easy, easy  Original's flags and the blunder s;
---   hard             Original's flags and the mix h (h = 1: own | 7), bosses and category B untouched;
---   extreme          Hard's flags (orf = 7) and the search mixed in at q (hook = true; the table's q is 1: the full search). The search
---                    itself runs where the caller allows it (ctx.hook: pair battles only); elsewhere only Hard's flags play.
---@param tbl table?
---@param mode "singles"|"doubles"
---@param level string
---@param can_hook boolean?
---@return table? values
function M.resolve(tbl, mode, level, can_hook)
  if level ~= "very_easy" and level ~= "easy" and level ~= "hard" and level ~= "extreme" then return nil end
  local v = M.values(tbl, mode, level)
  if M.is_tuned(tbl) and level == "extreme" then
    -- of the hook: Extreme is the full search (q = 1, never tuned) over Hard's flags in both modes. Whether the search can run
    -- in this battle is the caller's (ctx.hook: a pair battle on the master); where it cannot (singles, a solo doubles battle) the battle plays Hard's flags alone.
    return v and { s = 0, h = 0, q = v.q, orf = 7, hook = true, level = level } or nil
  end
  if not v then return nil end
  local out = { s = 0, h = 0, q = 1, hook = false, level = level }
  if level == "hard" then out.h = v.h elseif level == "extreme" then out.q = v.q; out.hook = v.q < 1 else out.s = v.s; out.policy = v.policy end
  return out
end

--- Does this battle want the search hook (a pair battle at level extreme)? Untuned: a q below 1 mixes the base search in at that rate and
--- q = 1 is the placeholder, the native Extreme. Tuned: always, q = 1 included (the full search with Hard's flags, as the bench read it).
---@param v table? values from M.resolve
---@return boolean
function M.wants_search(v) return v ~= nil and v.hook == true end

-- ---- production driver
-- One per game, ticked every frame by Coop:_tune_knobs_tick. env = { mem, sym (data.symbols), tbl (M.load), rom_write32(addr, value) }.
-- env.ext_flags = the flag bits Extreme+ plays on a tuned table (tweaks.EXT_FLAGS).
-- ctx (per frame, from the caller) = nil | { level = "easy" | ..., level_of = function(trainer id) -> level (Custom: the trainer's
-- category), lead = trainer A's id and foes = { [1], [3] } = the trainer id each opponent fights as (a pair battle only), slave = bool
-- (the other game of a pair runs the engine), owned = bool (Extreme+ owns the battlers), hook = bool (the search hook can run in this
-- battle) }. Idle (one memory read a frame) outside a battle; for a battle that is not a trainer battle, when every
-- value is 0, on the slave of a pair, for a game with no table, and (untuned table) when Extreme+ owns the battlers. On a tuned table the
-- runner owns the flag word of every tuned level.
M.GMAIN_INBATTLE, M.INBATTLE_BIT = 0x439, 2 -- pret struct Main: the byte after callback state; bit 1 of it is gMain.inBattle
M.GMAIN_STATE = 0x438 -- pret struct Main: the callback state byte (SetMainCallback2 clears it; CB2_WhiteOut counts it)
local R = {}
R.__index = R

--- Creates the production runner of a game (see the notes above for env and ctx).
---@param env table
---@return table runner
function M.runner(env)
  local sym = env.sym
  local self = setmetatable({ env = env, sym = sym, AD = M.addresses(sym), live = false }, R)
  self.inb = sym.addr.gMain + M.GMAIN_INBATTLE
  return self
end

--- Is a battle running (gMain.inBattle)? One byte; false before the game has started one
---@return boolean
function R:in_battle() return self.env.mem.read8(self.inb) & M.INBATTLE_BIT ~= 0 end

--- Stops tuning and puts the trainer's flag word back.
function R:release()
  if self.t then self.t:restore() end
  self.t, self.v, self.level, self.live = nil, nil, nil, false
end

--- Once per frame. The values of the battle in progress ({s,h,q,orf,hook,level}, self.v) are worked out once, at its first frame.
---@param ctx table? per-frame battle context
function R:frame(ctx)
  local env = self.env
  if not env.tbl or not ctx or ctx.slave or env.mem.read8(self.inb) & M.INBATTLE_BIT == 0 or (ctx.owned and not M.is_tuned(env.tbl)) then
    if self.live then self:release() end
    return
  end
  if not self.live then
    self.live = true
    local mem, AD, K = env.mem, self.AD, self.sym.const
    local tflags = mem.read32(AD.typeFlags)
    if tflags & K.BT_TRAINER == 0 then return end
    local double = tflags & K.BT_DOUBLE ~= 0
    -- a pair battle names the trainer of each opponent (ctx.foes: the game's own opponent id there is not either of them);
    -- else the game's opponent A plays for both
    local id = ctx.lead or mem.read16(AD.opponentA)
    local foes = ctx.foes or { [1] = id, [3] = id }
    -- Custom in a solo double against two trainers (Emerald): the game reads both flag words, each takes its own category's
    -- level (the other levels keep writing trainer A's alone)
    if not ctx.foes and ctx.level == "custom" and double and K.BT_TWO_OPPONENTS and tflags & K.BT_TWO_OPPONENTS ~= 0 then
      foes = { [1] = id, [3] = mem.read16(AD.opponentB) }
    end
    -- the values of one trainer: the global level, or (Custom) the one its category is set to
    local function values_of(t)
      local level = ctx.level_of and ctx.level_of(t) or ctx.level
      if ctx.owned then -- Extreme+ (tuned table): the search plays; the native fallback keeps the native Extreme flags
        return { s = 0, h = 0, q = 1, orf = env.ext_flags or 0x107, hook = false, level = "extreme" }, level
      end
      return M.resolve(env.tbl, double and "doubles" or "singles", level, ctx.hook == true), level
    end
    local v, level = values_of(id) -- trainer A's: what the search hook goes by
    self.v, self.level = v, level
    local vals = { [1] = values_of(foes[1]), [3] = values_of(foes[3]) }
    -- idle for the whole battle (q alone is the hook's, not this tuner's)
    if M.is_zero(vals[1]) and M.is_zero(vals[3]) then return end
    local words, by = {}, {}
    for _, b in ipairs({ 1, 3 }) do
      local t = foes[b]
      if not by[t] then
        local rec = AD.trainers + t * M.TR.bytes + M.TR.ai
        local known = t < (env.trainers or math.huge)
        by[t] = { battlers = {}, get = function() return known and mem.read32(rec) or 0 end,
          set = function(w) if known then env.rom_write32(rec, w) end end }
        words[#words + 1] = by[t]
      end
      table.insert(by[t].battlers, b)
    end
    self.t = M.for_game(self.sym, {
      mem = env.mem, battlers = { 1, 3 },
      values = function() return vals end,
      trainer = function() return id end,
      double = function() return double end,
      words = words,
      probe = env.probe == true, -- bench only (the shipping arm): count where each forced move landed
    })
  end
  if self.t then self.t:frame() end
end

--- Production wiring: the tuner for the loaded game, built once per battle by the caller.
--- sym = require("data.symbols"); rom_write8 = env.rom_write8
---@param sym table data.symbols
---@return table AD
function M.addresses(sym)
  local A, ad = sym.addr, {}
  local names = { mainFunc = "gBattleMainFunc", turnSel = "HandleTurnActionSelectionState", outcome = "gBattleOutcome",
    exec = "gBattleControllerExecFlags", bufA = "gBattleBufferA", bufB = "gBattleBufferB", comm = "gBattleCommunication",
    mons = "gBattleMons", moves = "gBattleMoves", absent = "gAbsentBattlerFlags", partyIdx = "gBattlerPartyIndexes",
    disable = "gDisableStructs", bstruct = "gBattleStruct", lastMoves = "gLastMoves", statuses3 = "gStatuses3",
    trainers = "gTrainers", rng = "gRngValue", typeChart = "gTypeEffectiveness", typeFlags = "gBattleTypeFlags", opponentA = "gTrainerBattleOpponent_A",
    opponentB = "gTrainerBattleOpponent_B" }
  for k, n in pairs(names) do ad[k] = A[n] end
  ad.link = sym.const.BT_LINK
  return ad
end

--- Wraps M.new with the numbers a game's symbols give (the standby state) so callers need not know them.
---@param sym table
---@param opts table
---@return table tuner
function M.for_game(sym, opts)
  opts.AD = opts.AD or M.addresses(sym)
  local t = M.new(opts)
  t.standby = sym.const.STATE_WAIT_ACTION_CONFIRMED_STANDBY
  return t
end

-- The routed ROM's table is read with the mod, so that the first battle needs no file (mGBA cannot read one from a coroutine, and once
-- another script has run its require looks in that script's folder).
M.load(romselect.current)

return M
