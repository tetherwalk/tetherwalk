-- SPDX-License-Identifier: GPL-3.0-or-later

-- Extreme+'s decision hook for the AI battler of a singles battle, vanilla Emerald and FireRed
--. The harness installs it (M.new + a frame callback that calls H:frame()), and in play
-- lib/aiplus_play.lua does (the doubles team); without it no byte of the game, the stub or the ROM copy changes.
--
-- How the choice is taken over, without a byte of the stub (the game's own controller does everything else):
-- - The opponent controller (OpponentBufferRunCommand) answers a command in the frame the engine sends it, so the hook cannot
--   step in after the command exists. It steps in before: while the turn selection (HandleTurnActionSelectionState) runs, or
--   while the AI's mon has fainted (a replacement is coming), and the controller is idle, the hook points the battler's
--   controller at BattleControllerDummy ("parked"). The engine's command then waits with the battler's exec bit set.
-- - Parked, the hook answers CHOOSEACTION / CHOOSEMOVE / CHOOSEPOKEMON itself: it writes the reply into gBattleBufferB (what the
--   controller's own Emit would write) and clears the exec bit (what its ExecCompleted does; in a link battle that function itself
--   is run, H:answer). Any other command is lent to the
--   native controller for one frame (exec still set, it runs it), and the hook parks again once it is idle.
-- - The choice comes from lib/aiplus_search.lua over the damage oracle (lib/aiplus.lua): two requests, one a frame, from the
--   moment the battler is parked, then the search itself, one slice a frame (search.spread: a bounded amount of work per
--   frame, the same choice as in one go). The answer waits until the whole decision is done. Not ready after `timeout` frames, an error, a choice the game would refuse (validate), or a
--   second CHOOSEACTION in the same selection (the game refused us anyway): the battler goes back to the native controller
--   with the command still pending, so the native AI chooses, and the hook leaves that selection alone. That is the fallback.
-- - It reads both sides' visible battle state (gBattleMons, its own party, the known moves) and never the player's choice of
--   this turn.
local aiplus = require("lib.aiplus")
local unstall = require("lib.cfru_unstall")
local search = require("lib.aiplus_search")

local M = {}

-- pret include/battle_controllers.h, include/constants/battle.h
-- NONE: no command of any controller's table (0..0x38), so its RunCommand only calls its ExecCompleted
M.CMD = { CHOOSEACTION = 18, CHOOSEMOVE = 20, CHOOSEPOKEMON = 22, TWORETURNVALUES = 33, CHOSENMONRETURNVALUE = 34, NONE = 0xFF }
M.ACTION = { USE_MOVE = 0, USE_ITEM = 1, SWITCH = 2 }
M.CHOSE_MOVE = 10 -- the B[1] the player's and opponent's move handlers send with a move (anything but 15 = cancel)
M.AI_ITEM = { FULL_RESTORE = 1, HEAL_HP = 2 }
M.BUFFER = 0x200
-- pret structs, the same on both games unless the engine table says otherwise
M.BM = { bytes = 0x58, atk = 2, def = 4, spe = 6, spa = 8, spd = 10, moves = 0x0C, stages = 0x18, ability = 0x20, types = 0x21,
  pp = 0x24, hp = 0x28, level = 0x2A, maxhp = 0x2C, item = 0x2E, status1 = 0x4C, status2 = 0x50 }
M.MON = { bytes = 100, status = 0x50, level = 0x54, hp = 0x56, maxhp = 0x58, atk = 0x5A, def = 0x5C, spe = 0x5E, spa = 0x60, spd = 0x62 }
M.MOVE = { bytes = 12, effect = 0, power = 1, type = 2, acc = 3, chance = 5, target = 6, prio = 7 }
M.BS = { moveTarget = 0x0C, monToSwitchIntoId = 0x5C, chosenMovePositions = 0x80, chosenItem = 0xC0, AI_itemType = 0xC4,
  AI_itemFlags = 0xC6, choicedMove = 0xC8 }
M.DISABLE = { bytes = 0x1C, disabledMove = 4, encoredMove = 6, tauntTimer = 0x13 }
M.RES = { battleHistory = 0x18 }
M.ENGINE = { emerald = { trainerItems = 0x48 }, frlg = { trainerItems = 0x24 } }
M.STATUS2 = { CONFUSION = 0x7, WRAPPED = 0xE000, SUBSTITUTE = 1 << 24, ESCAPE_PREVENTION = 1 << 26, TORMENT = 1 << 31 }
M.STATUS3_LEECHSEED, M.STATUS3_ROOTED, M.STATUS3_IMPRISONED_OTHERS = 1 << 2, 1 << 10, 1 << 13
M.ABILITY = { SHADOW_TAG = 23, LEVITATE = 26, MAGNET_PULL = 42, ARENA_TRAP = 71 }
M.TYPE = { FLYING = 2, STEEL = 8 }
M.TIMEOUT = 30 -- 20 -> 30: two oracle frames, the reads' frame, then up to about 25 slices of the heaviest singles decision
M.TIMEOUT_DOUBLES = 40 -- ten one-target oracle requests before the joint plan; 30 -> 40: then its slices

--- the addresses, by pret name, from the active ROM's data (lua/data/<id>/symbols.lua); `over` adds or replaces (the harness passes
--- the ones a ROM's file does not print, e.g. FireRed's OpponentBufferRunCommand)
---@param over? table address overrides by pret name
---@return table
function M.addresses(over)
  local D = require("data.symbols")
  local A, K = D.addr, D.const or {}
  local AD = {
    funcs = A.gBattlerControllerFuncs, exec = A.gBattleControllerExecFlags, bufA = A.gBattleBufferA, bufB = A.gBattleBufferB,
    mainFunc = A.gBattleMainFunc, turnSel = A.HandleTurnActionSelectionState, dummy = A.BattleControllerDummy,
    opponentRun = A.OpponentBufferRunCommand, outcome = A.gBattleOutcome, mons = A.gBattleMons, bstruct = A.gBattleStruct,
    resources = A.gBattleResources, partyIdx = A.gBattlerPartyIndexes, enemyParty = A.gEnemyParty,
    -- CFRU (Radical Red) reads its own repointed move table; FireRed's gBattleMoves is stale there
    moves = K.CFRU_MOVES or A.gBattleMoves,
    species = A.gSpeciesInfo, typeEff = A.gTypeEffectiveness, disable = A.gDisableStructs, statuses3 = A.gStatuses3,
    lastMoves = A.gLastMoves, sides = A.gSideStatuses, absent = A.gAbsentBattlerFlags, weather = A.gBattleWeather,
    typeFlags = A.gBattleTypeFlags, twoFoes = K.BT_TWO_OPPONENTS and (K.BT_TWO_OPPONENTS | (K.BT_TOWER_LINK_MULTI or 0)), multi = (K.BT_LINK or 2) | (K.BT_MULTI or 64),
    link = K.BT_LINK or 2,
    -- the player side's own, for the bench's head to head (a hook on battler 0 or 2; never in play)
    playerRun = A.PlayerBufferRunCommand, playerParty = A.gPlayerParty,
    -- CFRU's controller: its CHOOSEMOVE reply is CFRU_MOVE_REPLY bytes (bytes 4..7: the Mega, Ultra Burst, Z-move and Dynamax
    -- requests its turn selection ORs into its side state) and the request carries canMegaEvolve at CFRU_CMS_MEGA. Both nil on vanilla
    moveReply = K.CFRU_MOVE_REPLY, megaFlag = K.CFRU_CMS_MEGA,
    -- the engine's rules (search.ruleset: the critical hit, the split, Fairy, the oracle's roll; vanilla's when the game's data
    -- carries none) and, on a game whose move table CFRU repointed, the base table to read its retagged effect ids against
    -- CFRU's Toxic Debris command stalls the script on its third trigger; nil elsewhere
    scriptPtr = K.CFRU_HAZARD_OP and A.gBattlescriptCurrInstr or nil, hazardOp = K.CFRU_HAZARD_OP, hazardLen = K.CFRU_HAZARD_LEN,
    rules = search.ruleset(K), baseMoves = K.AIPLUS_BASE_MOVES and A.gBattleMoves or nil, baseRows = K.AIPLUS_BASE_MOVES,
  }
  for k, v in pairs(over or {}) do AD[k] = v end
  return AD
end

local H = {}
H.__index = H

--- opts: { mem (lib/aiplus.lua emu_mem()), addr (M.addresses() overrides), engine = "emerald" | "frlg", battler (1),
---   timeout (frames), force = nil | "error" | "timeout" | "illegal" (the fallback paths) | "switch" | "item" (once a
---   battle, the first bench mon / heal item, to read the plumbing back), oracle (an aiplus Oracle),
---   info_bytes (gSpeciesInfo stride), mon_layout (lib/mon.lua layout),
---   q (the difficulty retune), draw: the search mix. q in 0..1 is the share of decisions the hook takes; at each decision
---   (a selection, a replacement) draw(n, battler, salt) in [0,1) is compared with q and a draw at or above q leaves that decision
---   to the native AI (the hook does not park, the oracle does not start). q nil or 1: every decision, as before. draw is
---   lib/tune.lua's deterministic hash, never the game's RNG; profile the search profile (lib/aiplus_search.lua M.profile: nil
---   or "base" today's search, the one Extreme's mix runs; "plus" Extreme+'s upgrades), carried by every job this hook runs }
---@param opts table
---@return table hook
function M.new(opts)
  local self = setmetatable({}, H)
  self.mem = opts.mem
  self.AD = M.addresses(opts.addr)
  for _, k in ipairs({ "funcs", "exec", "bufA", "bufB", "mainFunc", "turnSel", "dummy", "opponentRun", "outcome", "mons" }) do
    assert(self.AD[k], "aiplus_hook: no address for " .. k)
  end
  self.eng = assert(M.ENGINE[opts.engine or "emerald"], "aiplus_hook: unknown engine")
  self.b = opts.battler or 1
  -- a hook on the player side (battler 0 or 2: the bench's head to head of two searches) parks the player
  -- controller instead and reads the player's party; it never has trainer items. In play only the enemy side is driven
  self.player = self.b % 2 == 0
  self.native_ctrl = assert(self.player and self.AD.playerRun or self.AD.opponentRun, "aiplus_hook: no native controller address")
  self.double, self.team = opts.double, opts.team -- doubles: battler 1 or 3, the oracle and the plan are the team's
  self.timeout = opts.timeout or (self.double and M.TIMEOUT_DOUBLES or M.TIMEOUT)
  self.force = opts.force
  self.q, self.draw, self.profile = opts.q, opts.draw, opts.profile
  self.prof = search.with_rules(search.profile(opts.profile), self.AD.rules)
  self.oracle = opts.oracle or aiplus.new(self.mem)
  self.info_bytes = opts.info_bytes or 0x1C
  self.L = opts.mon_layout
  self.f = 0
  self.mode = "idle" -- idle | parked | lent | native
  self.log = {}
  -- ms: each decision's host time (all its slices); slice: every slice of a spread search (decisions and replacements)
  self.stats = { answered = 0, fallback = 0, lent = 0, waits = {}, ms = {}, why = {}, whyd = {}, plan_frames = {}, slice = M.slice_stats() }
  return self
end

--- the cost of the spread searches: slices run, their host time summed and the longest, the most slices one search took
---@return table
function M.slice_stats() return { n = 0, sum = 0, max = 0, most = 0, read = 0 } end

-- a decision over frames: its reads in the first frame, alone, then the pure search, one slice a frame. mGBA refuses its
-- scripting calls from a coroutine ("Function called from invalid context"), so read(...) runs here, on the frame's own thread,
-- and only decide(read's results) goes into the coroutine. The reads take the frame the oracle's matrix arrived, as before; a read
-- that fails is a job that failed
local function job(prof, read, decide, ...)
  return { prof = prof, read = read, decide = decide, args = table.pack(...), slices = 0, ms = 0, max = 0 }
end

-- one frame of a job: nil while it runs, else true and its result, or false and the error. Its cost goes into st (slice_stats:
-- the reads' frame counts as a slice, st.read is the longest of those) and, once done, its whole host time into ms (a list, or nil)
local function slice(st, job, ms)
  local ok, done, r
  if job.read then
    local t0 = os.clock()
    local got = table.pack(pcall(job.read, table.unpack(job.args, 1, job.args.n)))
    local pre = (os.clock() - t0) * 1000
    job.read = nil
    job.slices, job.ms, job.last, job.max = 1, pre, pre, pre
    if pre > st.read then st.read = pre end
    if got[1] then
      local decide = job.decide
      job.co = coroutine.create(function() return decide(table.unpack(got, 2, got.n)) end)
      ok, done = true, false
    else
      ok, done = false, tostring(got[2])
    end
  else
    ok, done, r = pcall(search.step, job)
  end
  local last = job.last or 0
  st.n, st.sum = st.n + 1, st.sum + last
  if last > st.max then st.max = last end
  if ok and not done then return nil end
  if job.slices > st.most then st.most = job.slices end
  if ms then ms[#ms + 1] = job.ms end
  if not ok then return false, done end
  return true, r
end

local function ev(self, kind, t)
  t = t or {}
  t.kind, t.f, t.epoch = kind, self.f, self.epoch
  self.log[#self.log + 1] = t
  if #self.log > 400 then table.remove(self.log, 1) end
end

--- Reads a byte from game memory.
---@param a integer
---@return integer
function H:r8(a) return self.mem.read8(a) end
--- Reads a 16-bit value from game memory.
---@param a integer
---@return integer
function H:r16(a) return self.mem.read16(a) end
--- Reads a 32-bit value from game memory.
---@param a integer
---@return integer
function H:r32(a) return self.mem.read32(a) end

local function ctrl(self) return self.AD.funcs + self.b * 4 end
local function bufA(self) return self.AD.bufA + self.b * M.BUFFER end
local function bufB(self) return self.AD.bufB + self.b * M.BUFFER end
local function bmon(self, b) return self.AD.mons + b * M.BM.bytes end
local function bstruct(self) return self:r32(self.AD.bstruct) end
-- a battler on the field: alive and not absent (doubles: a side down to one mon)
local function live(self, b)
  if self:r16(bmon(self, b) + M.BM.hp) == 0 then return false end
  return not self.AD.absent or self:r8(self.AD.absent) & (1 << b) == 0
end
-- the foes on the field (singles: the one across); foe() = the first, the singles model's opponent
local function foes(self)
  local f = self.b ~ 1
  if not self.double then return { f } end
  local out = {}
  for _, x in ipairs({ f & 1, (f & 1) | 2 }) do if live(self, x) then out[#out + 1] = x end end
  return out
end
local function foe(self) return foes(self)[1] or (self.b ~ 1) end

--- Parks the battler on the dummy controller while the search runs.
function H:park()
  self.mem.write32(ctrl(self), self.AD.dummy | 1)
  self.mode = "parked"
end

--- the battler back to its own controller; with the exec bit still set it runs the pending command next frame
---@param mode? string the mode to enter, "idle" by default
function H:unpark(mode)
  self.mem.write32(ctrl(self), self.native_ctrl | 1)
  self.mode = mode or "idle"
end

--- the search mix: true when this decision is left to the native AI. n counts the selections (or replacements) of the battle
---@param n integer decision counter of the battle
---@param salt? integer
---@return boolean
function H:mixed_out(n, salt)
  if not self.draw or not self.q or self.q >= 1 then return false end
  return self.draw(n, self.b, salt) >= self.q
end

--- Leaves the current decision to the native AI and records why.
---@param why any reason, usually a string
function H:fallback(why)
  self.stats.fallback = self.stats.fallback + 1
  local k = tostring(why):match("^(%a+)") or "?"
  self.stats.why[k] = (self.stats.why[k] or 0) + 1
  -- the whole reason too, as a key of letters and underscores (the bench's notes)
  local d = tostring(why):gsub("[^%w]+", "_")
  self.stats.whyd[d] = (self.stats.whyd[d] or 0) + 1
  ev(self, "fallback", { why = why })
  if self.replacing then self.native_rep = true else self.native = true end
  self.chosen = nil -- the native AI chooses this one: nothing of ours to read back
  self:unpark("native")
end

--- Writes the reply bytes to the battle buffer and ends the command: outside a link battle by clearing the battler's exec flag. In a link
--- battle (the pair battle) both games wait for the word that this one is done, and only the controller's own ExecCompleted sends it (a bit
--- cleared here leaves the partner's game waiting until the battle is cancelled): the native controller runs once on a command past its
--- table (M.CMD.NONE), which calls exactly that, and the hook parks again when the word is back and the bit clears.
---@param bytes integer[]
function H:answer(bytes)
  local B, AD = bufB(self), self.AD
  for i, v in ipairs(bytes) do self.mem.write8(B + i - 1, v) end
  if AD.typeFlags and self:r32(AD.typeFlags) & AD.link ~= 0 then
    self.mem.write8(bufA(self), M.CMD.NONE)
    self:unpark("lent")
    return
  end
  self.mem.write32(self.AD.exec, self:r32(self.AD.exec) & ~(1 << self.b))
end

-- ---- the state reader
local function move_cell(self, move)
  local a = self.AD.moves + move * M.MOVE.bytes
  local p = self:r8(a + M.MOVE.prio)
  local c = { effect = self:r8(a + M.MOVE.effect), power = self:r8(a + M.MOVE.power), type = self:r8(a + M.MOVE.type),
    acc = self:r8(a + M.MOVE.acc), chance = self:r8(a + M.MOVE.chance), target = self:r8(a + M.MOVE.target),
    prio = p >= 128 and p - 256 or p }
  local R = self.AD.rules
  -- the split byte of a move row (0 physical, 1 special, 2 status), where the engine has one
  if R.split then c.split = self:r8(a + R.split) end
  -- CFRU reused the base game's effect ids and retagged some: a status move (power below 2) whose id differs from the base
  -- table's row is one whose meaning the search does not know, so it is left to the native AI (effect 255, no model); a damaging
  -- one keeps its id (a plain hit, a high-critical or multi-hit move kept their ids)
  if self.AD.baseMoves and move > 0 and move < self.AD.baseRows and c.power < 2
      and self:r8(self.AD.baseMoves + move * M.MOVE.bytes + M.MOVE.effect) ~= c.effect then
    c.effect = 255
  end
  return c
end

local function stage_of(self, b, i) return self:r8(bmon(self, b) + M.BM.stages + i) end

-- the game's type chart (gTypeEffectiveness), read once
local function chart(self)
  if not self.chart and self.AD.typeEff then
    local te = self.AD.typeEff
    self.chart = search.chart(function(i) return self:r8(te + i) end, self.AD.rules)
  end
  return self.chart
end

--- a battler as the search sees it; cells = the oracle's reply cells against the other side (or nil), d = that side's battler
--- fixed-damage moves, which the oracle does not compute, against its types)
---@param b integer battler index
---@param cells? table oracle reply cells against the other side
---@param d integer the other battler's index
---@return table
function H:side(b, cells, d)
  local m = bmon(self, b)
  local spe = search.stage(self:r16(m + M.BM.spe), stage_of(self, b, 3))
  local status1 = self:r32(m + M.BM.status1)
  if status1 & search.STATUS_PARALYSIS ~= 0 then spe = spe // 4 end
  local s = { hp = self:r16(m + M.BM.hp), maxhp = self:r16(m + M.BM.maxhp), spe = spe, status1 = status1,
    acc_stage = stage_of(self, b, 6), eva_stage = stage_of(self, b, 7), moves = {} }
  -- what the status model reads: the stages, types, ability, the volatile statuses and the side's screens
  local status2 = self:r32(m + M.BM.status2)
  s.stages = { atk = stage_of(self, b, 1), def = stage_of(self, b, 2), spe = stage_of(self, b, 3), spa = stage_of(self, b, 4),
    spd = stage_of(self, b, 5) }
  s.types = { self:r8(m + M.BM.types), self:r8(m + M.BM.types + 1) }
  s.ability, s.level = self:r8(m + M.BM.ability), self:r8(m + M.BM.level)
  s.conf, s.sub = status2 & M.STATUS2.CONFUSION, status2 & M.STATUS2.SUBSTITUTE ~= 0
  s.seeded = self.AD.statuses3 ~= nil and self:r32(self.AD.statuses3 + b * 4) & M.STATUS3_LEECHSEED ~= 0
  s.side_status = self.AD.sides and self:r16(self.AD.sides + (b & 1) * 2) or 0
  s.item, s.weather = self:r16(m + M.BM.item), self.AD.weather and self:r16(self.AD.weather) or 0
  local dt = d and { self:r8(bmon(self, d) + M.BM.types), self:r8(bmon(self, d) + M.BM.types + 1) }
  for slot = 0, 3 do
    local mv = self:r16(m + M.BM.moves + slot * 2)
    local c = move_cell(self, mv)
    c.move, c.slot = mv, slot
    c.pp = self:r8(m + M.BM.pp + slot)
    local cell = cells and cells[slot]
    -- the search spreads 85..100 % over the top roll: where the oracle returns a lower roll (rules.roll), its top-roll estimate
    c.dmg, c.flags, c.calc = cell and (self.AD.rules.roll and cell.max or cell.dmg) or 0, cell and cell.flags or 0, cell and cell.calc or false
    c.legal = mv ~= 0 and c.pp > 0
    if mv ~= 0 and dt and search.FIXED[c.effect] then
      c.dmg = search.fixed_damage(c, s, { types = dt }, chart(self))
      c.calc, c.fixed = c.dmg > 0, true
    end
    s.moves[slot] = c
  end
  return s
end

--- the moves the game lets the AI battler pick this turn (pret's move-choice checks: PP, Disable, Encore, Choice Band, Torment)
---@return table<integer, boolean> move slot (0-3) to selectable
function H:legal_moves()
  local b, m = self.b, bmon(self, self.b)
  local ok = {}
  local dis = self.AD.disable and (self.AD.disable + b * M.DISABLE.bytes)
  local disabled = dis and self:r16(dis + M.DISABLE.disabledMove) or 0
  local encored = dis and self:r16(dis + M.DISABLE.encoredMove) or 0
  local bs = self.AD.bstruct and bstruct(self)
  local choiced = bs and bs ~= 0 and self:r16(bs + M.BS.choicedMove + b * 2) or 0
  local torment = self:r32(m + M.BM.status2) & M.STATUS2.TORMENT ~= 0
  local last = (torment and self.AD.lastMoves) and self:r16(self.AD.lastMoves + b * 2) or 0
  local taunted = dis and self:r8(dis + M.DISABLE.tauntTimer) & 0xF ~= 0
  -- Imprison: a foe that used it blocks every move it knows too (pret GetImprisonedMovesCount)
  local imprisoned = {}
  if self.AD.statuses3 then
    for _, f in ipairs(foes(self)) do
      if self:r32(self.AD.statuses3 + f * 4) & M.STATUS3_IMPRISONED_OTHERS ~= 0 then
        for s = 0, 3 do imprisoned[self:r16(bmon(self, f) + M.BM.moves + s * 2)] = true end
      end
    end
  end
  local has_choiced = false
  for s = 0, 3 do if choiced ~= 0 and choiced ~= 0xFFFF and self:r16(m + M.BM.moves + s * 2) == choiced then has_choiced = true end end
  for s = 0, 3 do
    local mv = self:r16(m + M.BM.moves + s * 2)
    local good = mv ~= 0 and self:r8(m + M.BM.pp + s) > 0 and mv ~= disabled
    if encored ~= 0 and mv ~= encored then good = false end
    if has_choiced and mv ~= choiced then good = false end
    if torment and mv == last then good = false end
    if mv ~= 0 and imprisoned[mv] then good = false end
    if taunted and self:r8(self.AD.moves + mv * M.MOVE.bytes + M.MOVE.power) == 0 then good = false end
    ok[s] = good
  end
  return ok
end

--- may the AI battler switch out (pret's trapping checks: wrap, Mean Look, Ingrain, Shadow Tag, Arena Trap, Magnet Pull)
---@return boolean
function H:can_switch()
  local b, m = self.b, bmon(self, self.b)
  if self:r32(m + M.BM.status2) & (M.STATUS2.WRAPPED | M.STATUS2.ESCAPE_PREVENTION) ~= 0 then return false end
  if self.AD.statuses3 and self:r32(self.AD.statuses3 + b * 4) & M.STATUS3_ROOTED ~= 0 then return false end
  for _, fb in ipairs(foes(self)) do
    local f = bmon(self, fb)
    if self:r16(f + M.BM.hp) ~= 0 then
      local ab = self:r8(f + M.BM.ability)
      local t1, t2 = self:r8(m + M.BM.types), self:r8(m + M.BM.types + 1)
      if ab == M.ABILITY.SHADOW_TAG then return false end
      if ab == M.ABILITY.ARENA_TRAP and t1 ~= M.TYPE.FLYING and t2 ~= M.TYPE.FLYING and self:r8(m + M.BM.ability) ~= M.ABILITY.LEVITATE then return false end
      if ab == M.ABILITY.MAGNET_PULL and (t1 == M.TYPE.STEEL or t2 == M.TYPE.STEEL) then return false end
    end
  end
  return true
end

local function party_base(self) if self.player then return self.AD.playerParty end return self.AD.enemyParty end
local function party_mon(self, idx) return party_base(self) + idx * M.MON.bytes end

function H:split_parties()
  local AD = self.AD
  if not (self.double and AD.partyIdx and AD.typeFlags) then return false end
  local flags = self:r32(AD.typeFlags)
  if AD.twoFoes then return flags & AD.twoFoes ~= 0 end
  return flags & AD.multi == AD.multi
end

--- The half of the split party (0 = slots 0-2, 1 = slots 3-5) that is this battler's trainer's. Emerald: the one of the slot it has
--- on the field. A plain link multi (FireRed/LeafGreen, Radical Red) goes by the multiplayer id, as the game's own switching does:
--- battler 1 has the second half, battler 3 the first. The slot on the field cannot say it there: Radical Red leads each opponent
--- with the other trainer's Pokémon
---@return integer half
function H:own_half()
  if not self.AD.twoFoes and self.b & 1 == 1 then return self.b == 1 and 1 or 0 end
  return self:r16(self.AD.partyIdx + self.b * 2) // 3
end

--- a party member that may come in: alive, not the one on the field, and of this battler's own half where the party is split
---@param idx integer party slot
---@return boolean
function H:valid_pick(idx)
  if idx > 5 then return false end
  local p = party_mon(self, idx)
  if self:r16(p + M.MON.hp) == 0 or self:r16(p + M.MON.maxhp) == 0 then return false end
  if self.AD.partyIdx and idx == self:r16(self.AD.partyIdx + self.b * 2) then return false end
  if self:split_parties() and idx // 3 ~= self:own_half() then return false end
  if self.double and self.AD.partyIdx and idx == self:r16(self.AD.partyIdx + (self.b ~ 2) * 2) then return false end -- the partner
  -- doubles: the mon the fainted partner was just given (both down in one turn: the engine asks one after the other)
  if self.team and self.team.claim[self.b ~ 2] == idx then return false end
  return true
end

--- a party member is left to come in (doubles: a side down to its last mon has none, and no CHOOSEPOKEMON comes)
---@return boolean
function H:has_pick()
  for idx = 0, 5 do if self:valid_pick(idx) then return true end end
  return false
end

local function stats_of_battler(self, b)
  local m = bmon(self, b)
  return { level = self:r8(m + M.BM.level), atk = search.stage(self:r16(m + M.BM.atk), stage_of(self, b, 1)),
    def = search.stage(self:r16(m + M.BM.def), stage_of(self, b, 2)), spa = search.stage(self:r16(m + M.BM.spa), stage_of(self, b, 4)),
    spd = search.stage(self:r16(m + M.BM.spd), stage_of(self, b, 5)), types = { self:r8(m + M.BM.types), self:r8(m + M.BM.types + 1) } }
end

--- the bench (the AI's party off the field), with estimated damage both ways against the foe on the field (or against battler fb)
---@param them table the foe's side, as returned by H:side
---@param fb? integer battler index of the foe
---@return table[]
function H:bench(them, fb)
  if not self.L or not party_base(self) or not self.AD.species then return {} end
  chart(self)
  local fs = stats_of_battler(self, fb or foe(self))
  local out = {}
  for idx = 0, 5 do
    if self:valid_pick(idx) then
      local p = party_mon(self, idx)
      local raw = {}
      for i = 0, M.MON.bytes - 1 do raw[#raw + 1] = string.char(self:r8(p + i)) end
      local s = table.concat(raw)
      local sp = self.L.species(s)
      local info = self.AD.species + sp * self.info_bytes
      local st = { level = self:r8(p + M.MON.level), atk = self:r16(p + M.MON.atk), def = self:r16(p + M.MON.def),
        spa = self:r16(p + M.MON.spa), spd = self:r16(p + M.MON.spd), types = { self:r8(info + 6), self:r8(info + 7) } }
      local status = self:r32(p + M.MON.status)
      local spe = self:r16(p + M.MON.spe)
      if status & search.STATUS_PARALYSIS ~= 0 then spe = spe // 4 end
      local mon = { idx = idx, hp = self:r16(p + M.MON.hp), maxhp = self:r16(p + M.MON.maxhp), spe = spe, status1 = status,
        moves = {}, incoming = {} }
      local mv, pp = self.L.moves(s), self.L.pp(s)
      for slot = 0, 3 do
        local c = move_cell(self, mv[slot + 1])
        c.move = mv[slot + 1]
        c.dmg = c.move ~= 0 and search.estimate(st, fs, c, self.chart) or 0
        c.calc, c.flags = c.dmg > 0, 0
        c.legal = c.move ~= 0 and (pp >> (8 * slot)) & 0xFF > 0
        mon.moves[slot] = c
      end
      for slot = 0, 3 do
        local tm = them.moves[slot]
        mon.incoming[slot] = (tm and tm.move ~= 0) and search.estimate(fs, st, tm, self.chart) or 0
      end
      out[#out + 1] = mon
    end
  end
  return out
end

--- Lists the heal items the trainer can use.
---@return table[]|nil entries `{ slot, id }`
function H:items()
  if self.player then return nil end -- the trainer's items are the enemy side's
  -- CFRU replaced FireRed's AI item path (its BattleAI_HandleItemUseBeforeAISetup is an entry hook) and its trainer items are
  -- not read from a witnessed layout yet: on CFRU Extreme+ never chooses an item (the native AI still may, through a fallback)
  if self.AD.moveReply then return nil end
  local res = self.AD.resources and self:r32(self.AD.resources)
  if not res or res == 0 then return nil end
  local hist = self:r32(res + M.RES.battleHistory)
  if hist == 0 then return nil end
  local out = {}
  for i = 0, 3 do
    local id = self:r16(hist + self.eng.trainerItems + i * 2)
    if search.HEAL[id] then out[#out + 1] = { slot = i, id = id } end
  end
  return #out > 0 and out or nil
end

--- the whole state the search reads (oracle matrix m: [attacker] = reply)
---@param m? table the oracle matrix
---@return table
function H:state(m)
  local b, f = self.b, foe(self)
  local us = self:side(b, m and m[b] and m[b].cells[f], f)
  local them = self:side(f, m and m[f] and m[f].cells[b], b)
  local legal = self:legal_moves()
  for s = 0, 3 do us.moves[s].legal = legal[s] end
  local S = { us = us, them = them, chart = chart(self) }
  if self:can_switch() then S.bench = self:bench(them) end
  S.items = self:items()
  return S
end

-- ---- the decision for this selection
--- the turn's reads, in the frame the oracle's matrix arrived; H:decide is the search, which may suspend
---@return table|nil
function H:turn_state()
  if self.force == "error" then error("forced error (P314)") end
  if self.force == "timeout" then return nil end
  local S = self:state(self.matrix)
  S.just_switched = self.switch_epoch ~= nil and self.switch_epoch == self.epoch - 1
  S.us.protected_last = self.protect_epoch ~= nil and self.protect_epoch == self.epoch - 1 -- Protect, not twice running
  return S
end

--- Reads the turn state and decides the action.
---@return table|nil
function H:plan_turn() return self:decide(self:turn_state()) end

--- Runs the search on a turn state and returns the chosen action.
---@param S table|nil the state from H:state
---@return table|nil `{ kind, why, ... }`
function H:decide(S)
  if not S then return nil end
  local d, why = search.choose(S)
  if self.force == "illegal" then
    -- a move the game would refuse: an empty or unselectable slot, else one past the last
    d, why = { kind = "move", slot = 4 }, "forced illegal"
    for s = 0, 3 do if S.us.moves[s].legal == false then d.slot = s; break end end
  elseif self.force == "switch" and not self.forced_done and S.bench and S.bench[1] then
    d, why, self.forced_done = { kind = "switch", idx = S.bench[1].idx }, "forced switch", true
  elseif self.force == "item" and not self.forced_done and S.items and S.us.hp < S.us.maxhp then
    d, why, self.forced_done = { kind = "item", slot = S.items[1].slot, id = S.items[1].id }, "forced item", true
  end
  if not d then return { kind = "native", why = why } end
  d.why = why
  return d
end

--- Checks that a decision is legal in the game.
---@param d table the decision
---@return boolean ok
---@return string? reason when not ok
function H:validate(d)
  if d.kind == "move" then
    if d.slot > 3 then return false, "no such move slot" end
    if not self:legal_moves()[d.slot] then return false, "move slot " .. d.slot .. " is not selectable" end
    if d.target and d.target ~= self.b and not live(self, d.target) then return false, "target " .. d.target .. " is not on the field" end
  elseif d.kind == "switch" then
    if not self:can_switch() then return false, "trapped" end
    if not self:valid_pick(d.idx) then return false, "party slot " .. d.idx .. " cannot come in" end
  elseif d.kind == "item" then
    if not search.HEAL[d.id] then return false, "not a heal item" end
  end
  return true
end

--- the oracle's two requests for this selection, one a frame; then the decision, one slice a frame from the frame the
--- matrix arrived. self.plan is set only once the decision is whole: the answer never reads a half-finished one
function H:oracle_step()
  if self.job then return self:plan_step() end
  if not self.jobs_on then return end
  local m, why = self.oracle:step()
  if m == false then self.jobs_on = false; self.oracle_err = why; ev(self, "oracle", { why = why }) return end
  if m then
    self.jobs_on = false
    self.matrix = m
    self.job = job(self.prof, self.turn_state, function(S) return self:decide(S) end, self)
    self:plan_step()
  end
end

--- Runs one slice of the pending decision job.
function H:plan_step()
  local ok, d = slice(self.stats.slice, self.job, self.stats.ms)
  if ok == nil then return end
  self.job = nil
  if ok then self.plan = d else self.plan = { kind = "error", why = tostring(d) } end
  -- force "timeout" decides nothing: the selection times out to native as before
  self.ready_f = self.f
  self.stats.plan_frames[#self.stats.plan_frames + 1] = self.f - self.start_f
end

--- Handles the CHOOSEACTION command of the battler.
function H:on_choose_action()
  -- a new CHOOSEACTION (not the same one still waiting): a second one in a selection means the game refused our answer
  if not self.emit_f then
    self.asked = (self.asked or 0) + 1
    if self.asked > 1 then return self:fallback("asked again in the same selection") end
    self.emit_f = self.f
  end
  local d = self.plan
  if not d then
    if self.f - self.emit_f >= self.timeout then return self:fallback("timeout") end
    return -- waits, the command pending
  end
  if d.kind == "error" then return self:fallback("error: " .. d.why) end
  if d.kind == "native" then return self:fallback("search: " .. tostring(d.why)) end
  local ok, why = self:validate(d)
  if not ok then return self:fallback("illegal: " .. why) end
  local opp = foe(self)
  local wait = self.f - self.emit_f
  self.stats.waits[#self.stats.waits + 1] = wait
  self.emit_f = nil
  self.stats.answered = self.stats.answered + 1
  ev(self, "answer", { choice = d.kind, slot = d.slot, idx = d.idx, id = d.id, why = d.why, wait = wait })
  self.chosen = d
  if d.kind == "move" then
    if d.protect then self.protect_epoch = self.epoch end
    self:answer({ M.CMD.TWORETURNVALUES, M.ACTION.USE_MOVE, 0, d.target or opp })
  elseif d.kind == "switch" then
    self.switch_epoch = self.epoch
    self:answer({ M.CMD.TWORETURNVALUES, M.ACTION.SWITCH, 0, 0 })
  elseif d.kind == "item" then
    local bs = bstruct(self)
    local half = self.b >> 1
    self.mem.write8(bs + M.BS.AI_itemType + half, d.id == search.ITEM.FULL_RESTORE and M.AI_ITEM.FULL_RESTORE or M.AI_ITEM.HEAL_HP)
    self.mem.write8(bs + M.BS.AI_itemFlags + half, 0)
    self.mem.write16(bs + M.BS.chosenItem + half * 2, d.id)
    local hist = self:r32(self:r32(self.AD.resources) + M.RES.battleHistory)
    self.mem.write16(hist + self.eng.trainerItems + d.slot * 2, 0)
    self:answer({ M.CMD.TWORETURNVALUES, M.ACTION.USE_ITEM, 0, 0 })
  end
end

--- the CHOOSEMOVE reply: 4 bytes on vanilla (the controllers' EmitTwoReturnValues); on CFRU its EmitMoveChosen's AD.moveReply
--- bytes, the side requests zeroed. CFRU's turn selection ORs reply bytes 4..7 into its Mega / Ultra Burst / Z-move / Dynamax state, so
--- a 4-byte reply would leave whatever an earlier reply wrote there
---@param slot integer move slot
---@param target integer target battler
---@param n? integer reply length, 4 by default
---@return integer[]
function M.move_reply(slot, target, n)
  local r = { M.CMD.TWORETURNVALUES, M.CHOSE_MOVE, slot, target }
  for i = 5, n or 4 do r[i] = 0 end
  return r
end

--- Handles the CHOOSEMOVE command of the battler.
function H:on_choose_move()
  local d = self.chosen
  if not d or d.kind ~= "move" then return self:fallback("a move asked without our move choice") end
  -- a battler that may Mega Evolve this turn: Extreme+ never chooses the Mega Evolution, CFRU's own AI chooses the move and
  -- whether to evolve (the native path, counted as the fallback "mega"); once evolved the flag is gone and the hook answers again
  if self.AD.megaFlag and self:r8(bufA(self) + self.AD.megaFlag) ~= 0 then
    self.stats.mega = (self.stats.mega or 0) + 1
    return self:fallback("mega: the native AI decides the Mega Evolution")
  end
  if not self:legal_moves()[d.slot] then return self:fallback("illegal: move slot " .. d.slot) end
  self:answer(M.move_reply(d.slot, d.target or foe(self), self.AD.moveReply))
  ev(self, "move", { slot = d.slot })
end

--- doubles: the bench mon with the best race summed over the foes on the field (no free hit: a replacement comes in at the end
--- of the turn)
--- the reads (each foe's side and our bench against it); doubles_pick scores them and may suspend
---@return table[]
function H:doubles_seen()
  local seen = {}
  for _, f in ipairs(foes(self)) do
    local S = { them = self:side(f, nil, self.b) }
    seen[#seen + 1] = { S = S, bench = self:bench(S.them, f) }
  end
  return seen
end

--- Picks the replacement for a doubles battle.
---@return integer|nil party slot
function H:doubles_replacement() return M.doubles_pick(self:doubles_seen()) end

--- Picks the bench mon with the best summed score over the foes.
---@param seen table[] the reads from H:doubles_seen
---@return integer|nil party slot
function M.doubles_pick(seen)
  if #seen == 0 then return nil end
  local tot, order = {}, {}
  for _, x in ipairs(seen) do
    for _, mon in ipairs(x.bench) do
      if not tot[mon.idx] then tot[mon.idx] = 0; order[#order + 1] = mon.idx end
      tot[mon.idx] = tot[mon.idx] + search.bench_value(x.S, mon, false)
    end
  end
  local best
  for _, idx in ipairs(order) do if not best or tot[idx] > tot[best] + 1e-9 then best = idx end end
  return best
end

--- Handles the CHOOSEPOKEMON command of the battler.
function H:on_choose_pokemon()
  local idx
  if self.replacing then
    if self.force == "error" then return self:fallback("error: forced error (P314)") end
    -- the doubles team's forced faults cover its replacements too
    if self.team and self.team.force == "error" then return self:fallback("error: forced error (P314)") end
    if self.team and self.team.force == "timeout" then return self:fallback("timeout") end
    -- spread over frames like the turn's decision: the command waits, pending, until the choice is whole
    if not self.rep_job then
      if self.double then
        self.rep_job = job(self.prof, self.doubles_seen, M.doubles_pick, self)
      else
        self.rep_job = job(self.prof, function()
          local S = self:state(nil)
          if not S.bench then S.bench = self:bench(S.them) end
          return S
        end, function(S) return (search.replacement(S)) end)
      end
    end
    local ok, r = slice(self.stats.slice, self.rep_job)
    if ok == nil then
      if self.rep_job.slices >= self.timeout then self.rep_job = nil; return self:fallback("timeout") end
      return
    end
    self.rep_job = nil
    if not ok then return self:fallback("error: " .. tostring(r)) end
    idx = r
    if idx == nil then return self:fallback("no replacement chosen") end
  else
    local d = self.chosen
    if not d or d.kind ~= "switch" then return self:fallback("a switch asked without our switch choice") end
    idx = d.idx
  end
  if not self:valid_pick(idx) then return self:fallback("illegal: party slot " .. idx) end
  local bs = bstruct(self)
  self.mem.write8(bs + M.BS.monToSwitchIntoId + self.b, idx)
  if self.team and self.replacing then self.team.claim[self.b] = idx; self.rep_idx = idx end
  self:answer({ M.CMD.CHOSENMONRETURNVALUE, idx, 0, 0, 0 })
  self.stats.answered = self.stats.answered + 1
  ev(self, "pick", { idx = idx, replacing = self.replacing })
end

--- one call at the end of every frame of the battle
function H:frame()
  self.f = self.f + 1
  local AD = self.AD
  local c = self:r32(ctrl(self)) & ~1
  if self:r8(AD.outcome) ~= 0 then
    if c == (AD.dummy & ~1) then self:unpark() end
    self.mode = "idle"
    return
  end
  local inTurn = (self:r32(AD.mainFunc) & ~1) == (AD.turnSel & ~1)
  if inTurn and not self.inTurn then
    -- a new selection: forget the last one, start the oracle
    self.epoch = (self.epoch or 0) + 1
    self.native, self.plan, self.chosen, self.asked, self.emit_f, self.matrix, self.job = false, nil, nil, 0, nil, nil, nil
    -- the search mix: one draw per selection (a team draws once, for both battlers)
    if self.team then self.native = self.team.mixed_out == true
    else self.native = self:mixed_out(self.epoch, 4) end
    if not self.team and not self.native then
      self.oracle:cancel()
      self.oracle:start({ { self.b, 1 << foe(self) }, { foe(self), 1 << self.b } })
      self.jobs_on = true
    end
    self.start_f = self.f
    ev(self, "turn")
  end
  self.inTurn = inTurn
  if inTurn and not self.team and not self.native then self:oracle_step() end
  local fainted = self:r16(bmon(self, self.b) + M.BM.hp) == 0
  if not fainted then
    self.native_rep = false
    if self.team then self.team.claim[self.b] = nil end
    -- read back: the doubles replacement we answered is the mon that came in
    if self.rep_idx and self.AD.partyIdx then
      local k = self:r16(self.AD.partyIdx + self.b * 2) == self.rep_idx and "rep_ok" or "rep_bad"
      self.stats[k] = (self.stats[k] or 0) + 1
      self.rep_idx = nil
    end
  end
  -- doubles: the replacement after a knock-out is the team's when search.DOUBLES_REPLACE is on and a mon is left to send,
  -- else the native AI's
  self.replacing = fainted and not inTurn and (not self.double or (search.DOUBLES_REPLACE and self:has_pick()))
  if not self.replacing then self.rep_job = nil end
  -- the search mix at a replacement: one draw when the replacement begins
  if self.replacing and not self.was_replacing then
    self.rep_n = (self.rep_n or 0) + 1
    self.native_rep = self:mixed_out(self.rep_n, 5)
  end
  self.was_replacing = self.replacing
  local want = (inTurn and not self.native and (not self.double or live(self, self.b))) or (self.replacing and not self.native_rep)
  local bit = self:r32(AD.exec) & (1 << self.b) ~= 0
  if self.mode == "parked" then
    if not want then
      self:unpark()
      return
    end
    if not bit then return end
    local cmd = self:r8(bufA(self))
    local ok, err = pcall(function()
      if cmd == M.CMD.CHOOSEACTION and inTurn then self:on_choose_action()
      elseif cmd == M.CMD.CHOOSEMOVE and inTurn then self:on_choose_move()
      elseif cmd == M.CMD.CHOOSEPOKEMON then self:on_choose_pokemon()
      else
        self.stats.lent = self.stats.lent + 1
        self:unpark("lent")
      end
    end)
    if not ok then self:fallback("error: " .. tostring(err)) end
    return
  end
  -- idle, lent or native: park again once the native controller is idle and the hook wants the battler
  if c == (self.native_ctrl & ~1) and not bit then
    if want then self:park() elseif self.mode ~= "native" then self.mode = "idle" end
  end
  if self.mode == "native" and not inTurn and not self.replacing then self.mode = "idle" end
end

--- the battler back to the native controller for good (the harness turns the switch off)
function H:release()
  if (self:r32(ctrl(self)) & ~1) == (self.AD.dummy & ~1) then self:unpark() end
  self.oracle:cancel()
  self.job, self.rep_job = nil, nil
  self.mode = "off"
end

-- ---- doubles: the two AI battlers (1 and 3) as one team. The team owns the oracle (one request a frame: each AI battler
-- against each foe and the foes back, then the partners against each other for spread moves) and the joint plan
-- (search.choose_pair); each battler's hook parks, answers and falls back on its own. The harness calls team:frame() instead of
-- each hook's frame(). opts: as M.new (no battler); force "error" | "timeout" applies to the joint plan
local Team = {}
Team.__index = Team

--- Creates the joint hook of the two battlers of a doubles side.
---@param opts table same options as M.new, plus `player` for the player side
---@return table team
function M.team(opts)
  local T = setmetatable({ f = 0, force = opts.force, hooks = {}, claim = {},
    stats = { plans = 0, plan_frames = {}, ms = {}, slice = M.slice_stats() } }, Team)
  T.oracle = opts.oracle or aiplus.new(opts.mem)
  T.prof = search.with_rules(search.profile(opts.profile), M.addresses().rules)
  -- opts.player: the player side's two battlers (the bench's head to head); else the AI's, 1 and 3
  T.ais = opts.player and { 0, 2 } or { 1, 3 }
  for _, b in ipairs(T.ais) do
    local o = {}
    for k, v in pairs(opts) do o[k] = v end
    o.battler, o.double, o.team, o.oracle, o.force = b, true, T, T.oracle, nil
    T.hooks[b] = M.new(o)
  end
  T.h1 = T.hooks[T.ais[1]]
  T.AD, T.mem = T.h1.AD, opts.mem
  return T
end

--- the joint plan's reads, in the frame the matrix arrived; search.choose_pair is the search, which may suspend
---@return table
function Team:read()
  if self.force == "error" then error("forced error (P314)") end
  local m = self.matrix
  local h1 = self.h1
  local P = { ai = {}, foes = {} }
  for b, h in pairs(self.hooks) do
    if live(h, b) then
      local A = h:side(b, nil)
      A.b, A.vs = b, {}
      local legal = h:legal_moves()
      for s = 0, 3 do A.moves[s].legal = legal[s] end
      A.protected_last = h.protect_epoch ~= nil and h.protect_epoch == h.epoch - 1
      P.ai[b] = A
    end
  end
  for _, f in ipairs(foes(h1)) do
    local F = h1:side(f, nil)
    F.b, F.vs = f, {}
    P.foes[f] = F
  end
  for b, A in pairs(P.ai) do
    for t in pairs(P.foes) do A.vs[t] = self.hooks[b]:side(b, m[b] and m[b].cells[t], t).moves end
    local ally = b ~ 2
    if P.ai[ally] then A.vs[ally] = self.hooks[b]:side(b, m[b] and m[b].cells[ally], ally).moves end
    for t, F in pairs(P.foes) do F.vs[b] = h1:side(t, m[t] and m[t].cells[b], b).moves end
  end
  return P
end

--- Runs the joint search over the team's reads.
---@return table|nil
function Team:plan() return search.choose_pair(self:read()) end

--- CFRU's Toxic Debris command stalls the script on its third trigger; the fix is lib/cfru_unstall.lua, which Coop:on_frame
--- runs in every battle of the game; the arena's forced hook (no Coop) runs the same one from here
function Team:unstall()
  if not self.unstaller then self.unstaller = unstall.new(self.mem, self.AD) end
  self.unstaller:frame()
end

--- One call at the end of every frame of the battle.
function Team:frame()
  self.f = self.f + 1
  local AD, h1 = self.AD, self.h1
  local inTurn = self.mem.read8(AD.outcome) == 0 and (self.mem.read32(AD.mainFunc) & ~1) == (AD.turnSel & ~1)
  if inTurn and not self.inTurn then
    self.plans, self.matrix, self.job = nil, nil, nil
    -- the search mix: one draw per team per selection; a draw at or above q leaves both battlers to the native AI
    self.epoch = (self.epoch or 0) + 1
    self.mixed_out = h1:mixed_out(self.epoch, 4)
    local jobs, ais = {}, {}
    for _, b in ipairs(self.ais) do if live(h1, b) then ais[#ais + 1] = b end end
    for _, a in ipairs(ais) do
      for _, f in ipairs(foes(self.hooks[a])) do
        jobs[#jobs + 1] = { a, 1 << f }
        jobs[#jobs + 1] = { f, 1 << a }
      end
    end
    if #ais == 2 then jobs[#jobs + 1] = { ais[1], 1 << ais[2] }; jobs[#jobs + 1] = { ais[2], 1 << ais[1] } end
    self.oracle:cancel()
    if self.mixed_out then jobs = {} end
    self.oracle:start(jobs)
    self.jobs_on, self.start_f = #jobs > 0, self.f
  end
  self.inTurn = inTurn
  self:unstall()
  if inTurn and self.jobs_on then
    local m, why = self.oracle:step()
    if m == false then
      self.jobs_on, self.plans = false, { err = "oracle: " .. tostring(why) }
    elseif m then
      self.jobs_on, self.matrix = false, m
      -- the joint plan, one slice a frame from this one; self.plans only once it is whole
      if self.force ~= "timeout" then self.job = job(self.prof, self.read, search.choose_pair, self) end
    end
  end
  if inTurn and self.job then
    local ok, r = slice(self.stats.slice, self.job, self.stats.ms)
    if ok ~= nil then
      self.job = nil
      self.plans = ok and r or { err = tostring(r) }
      self.stats.plans = self.stats.plans + 1
      self.stats.plan_frames[#self.stats.plan_frames + 1] = self.f - self.start_f
    end
  end
  for b, h in pairs(self.hooks) do
    if inTurn and self.plans and not h.plan and h.inTurn then
      local d = self.plans[b]
      if self.plans.err then h.plan = { kind = "error", why = self.plans.err }
      elseif d then h.plan = d
      else h.plan = { kind = "native", why = "not planned" } end
      if h.plan.kind == "move" and h.plan.why and h.plan.why:find("protect", 1, true) then h.protect_epoch = h.epoch end
    end
    h:frame()
  end
end

--- Returns both battlers to the native controller.
function Team:release()
  for _, h in pairs(self.hooks) do h:release() end
end

return M
