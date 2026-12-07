-- SPDX-License-Identifier: GPL-3.0-or-later

-- The damage oracle's client (patches/oracle.c). lib/aiplus_play.lua
-- drives it in play (Extreme+ in pair battles); M.capable() below is the one question "does this game have it".
--
-- One request = one attacker's four move slots against up to four targets (a bit mask), answered on the next frame by the game's
-- own AI_CalcDmg + TypeCalc. The client points gMain.callback1 at the stub's oracle_cb1 for one frame (the stub puts the battle's
-- callback back first thing); the request block is GAME_ORACLE (lua/data/<id>/symbols.lua const ORACLE), 64 bytes outside the
-- mailbox, left zero again once a reply is read so coop.ramcheck() keeps seeing free EWRAM zero.
--
-- A cell is { move, dmg, flags, min, max, calc }: dmg is the top roll (100 %) after STAB and type, flags TypeCalc's
-- MOVE_RESULT_* bits, min..max the real hit's range (the game multiplies by 85..100 and divides by 100, at least 1). calc false =
-- not computed (power < 2: status moves, fixed or variable damage, an empty slot; the AI skips those too).
local M = {}

-- patches/oracle.c ORACLE_* (lua/test/aiplus_test.lua checks they match)
M.OFF = { CB1 = 0x00, STATE = 0x04, ATT = 0x05, MASK = 0x06, TIMED = 0x07, TICKS = 0x08, FLAGS = 0x0C, DMG = 0x1C }
M.BYTES = 0x40
M.ASK, M.DONE = 1, 2
M.NO_CALC = 0x80
-- MOVE_RESULT_* (pret include/constants/battle.h): what TypeCalc can return
M.MISSED, M.SUPER_EFFECTIVE, M.NOT_VERY_EFFECTIVE, M.DOESNT_AFFECT = 1, 2, 4, 8
M.TICK_CYCLES = 64 -- timer 2 runs at F/64 while the oracle computes
M.ROLL_MIN = 85

--- The real hit's range for an estimate. `roll` is the percentage of the top roll the game's estimator applies: 100 (the default,
--- vanilla's AI_CalcDmg: the estimate is the top roll, so the hit is ROLL_MIN..100 % of it) or the symbols constant ORACLE_ROLL
--- (Radical Red's estimator returns the 93 % roll, so the hit is 85/93..100/93 of the estimate, widened to whole points).
---@param dmg integer the estimate
---@param roll? integer percentage of the top roll, 100 by default
---@return integer lo
---@return integer hi
function M.range(dmg, roll)
  if dmg == 0 then return 0, 0 end
  roll = roll or 100
  local lo = dmg * M.ROLL_MIN // roll
  return lo < 1 and 1 or lo, (dmg * 100 + roll - 1) // roll
end

--- True when the loaded game carries the damage oracle: its request block (symbols constant ORACLE) and the stub's entry
--- (data.stub oracle). A game whose estimator is not the top roll (Radical Red, CFRU) also needs AIPLUS_PLAY, which says the hook
--- and the search play its engine; without it the vanilla search would misread the estimate.
---@return boolean
function M.capable()
  local ok, syms = pcall(require, "data.symbols")
  if not (ok and type(syms) == "table" and type(syms.const) == "table" and syms.const.ORACLE ~= nil
    and (syms.const.ORACLE_ROLL == nil or syms.const.AIPLUS_PLAY == 1)) then return false end
  local ok2, stub = pcall(require, "data.stub")
  return ok2 and type(stub) == "table" and stub.oracle ~= nil
end

local Oracle = {}
Oracle.__index = Oracle

--- mem: { read8, read16, read32, write8, write16, write32 } (the emulator or lib/test/fake.lua's). opts (tests) override the data:
--- addr (the block), entry (oracle_cb1 with the Thumb bit), main (gMain), mons (gBattleMons), mon_bytes, mon_moves.
---@param mem table memory accessor
---@param opts? table overrides of the data (tests)
---@return table oracle
function M.new(mem, opts)
  opts = opts or {}
  local syms = require("data.symbols")
  local K = syms.const
  local entry = opts.entry
  if entry == nil then entry = require("data.stub").oracle end
  return setmetatable({
    mem = mem,
    addr = opts.addr or K.ORACLE,
    entry = entry,
    main = opts.main or syms.addr.gMain,
    mons = opts.mons or syms.addr.gBattleMons,
    mon_bytes = opts.mon_bytes or K.BM_BYTES or 0x58,
    mon_moves = opts.mon_moves or K.BM_MOVES or 0x0C,
    roll = opts.roll or K.ORACLE_ROLL, -- nil on the games whose estimator is the top roll
  }, Oracle)
end

--- the mGBA memory as the module wants it
---@return table memory accessor over the mGBA `emu` object
function M.emu_mem()
  return {
    read8 = function(a) return emu:read8(a) end, read16 = function(a) return emu:read16(a) end,
    read32 = function(a) return emu:read32(a) end, write8 = function(a, v) emu:write8(a, v) end,
    write16 = function(a, v) emu:write16(a, v) end, write32 = function(a, v) emu:write32(a, v) end,
  }
end

--- True when the game has an oracle entry and request block.
---@return boolean
function Oracle:available() return self.addr ~= nil and self.entry ~= nil end

--- Reads the request block's state byte.
---@return integer
function Oracle:state() return self.mem.read8(self.addr + M.OFF.STATE) end

local function clear(self)
  for i = 0, M.BYTES - 4, 4 do self.mem.write32(self.addr + i, 0) end
end

--- Asks for attacker `att` (0-3) against the targets of `mask` (bit n = battler n). Returns true, or false and why. The stub answers on
--- the next frame the game runs its callback1 (a battle: every frame).
---@param att integer attacker battler (0-3)
---@param mask integer target battlers, bit n = battler n
---@return boolean ok
---@return string? why when refused
function Oracle:ask(att, mask)
  if not self:available() then return false, "no damage oracle on this game" end
  if self:state() ~= 0 then return false, "a request is pending" end
  local cb1 = self.mem.read32(self.main)
  if cb1 == 0 or cb1 == self.entry then return false, "no callback1 to hand the frame back to" end
  self.moves = {}
  for s = 0, 3 do self.moves[s] = self.mem.read16(self.mons + att * self.mon_bytes + self.mon_moves + s * 2) end
  self.mem.write32(self.addr + M.OFF.CB1, cb1)
  self.mem.write8(self.addr + M.OFF.ATT, att)
  self.mem.write8(self.addr + M.OFF.MASK, mask)
  self.mem.write8(self.addr + M.OFF.STATE, M.ASK)
  self.mem.write32(self.main, self.entry) -- last: from here the next frame runs the oracle once
  return true
end

--- The reply once the stub wrote it (nil while pending): { attacker, mask, ticks, cycles (nil when timer 2 was busy), cells[target][slot] };
--- the block is zero again after it.
---@return table|nil reply `{ attacker, mask, ticks, cycles, cells }`
function Oracle:poll()
  if self:state() ~= M.DONE then return nil end
  local a, r = self.addr, {}
  r.attacker, r.mask = self.mem.read8(a + M.OFF.ATT), self.mem.read8(a + M.OFF.MASK)
  if self.mem.read8(a + M.OFF.TIMED) ~= 0 then
    r.ticks = self.mem.read16(a + M.OFF.TICKS)
    r.cycles = r.ticks * M.TICK_CYCLES
  end
  r.cells = {}
  for t = 0, 3 do
    r.cells[t] = {}
    for s = 0, 3 do
      local i = t * 4 + s
      local fl, dmg = self.mem.read8(a + M.OFF.FLAGS + i), self.mem.read16(a + M.OFF.DMG + i * 2)
      local calc = (fl & M.NO_CALC) == 0
      local lo, hi = M.range(calc and dmg or 0, self.roll)
      -- CFRU's estimator can round a tiny hit to 0 while the game still deals at least 1 (for example Poison Sting on a Poison target at level 5);
      -- only the type chart's no-effect flag means a real 0
      if self.roll and calc and dmg == 0 and (fl & M.DOESNT_AFFECT) == 0 then lo, hi = 1, 1 end
      r.cells[t][s] = { move = self.moves and self.moves[s] or 0, dmg = dmg, flags = calc and fl or 0, min = lo, max = hi, calc = calc }
    end
  end
  clear(self)
  return r
end

--- Drops a request the game never ran (a state loaded, the battle gone): callback1 back if it still points at the oracle, block zero.
function Oracle:cancel()
  if self:state() == M.ASK and self.mem.read32(self.main) == self.entry then
    self.mem.write32(self.main, self.mem.read32(self.addr + M.OFF.CB1))
  end
  clear(self)
end

--- The whole matrix, one attacker per frame: jobs = { { att, mask }, ... }. Call step() once per frame; it returns the matrix
--- { [att] = reply } when every job is answered, else nil (false and why if a request was refused).
---@param jobs table[] list of `{ att, mask }`
function Oracle:start(jobs)
  self.jobs, self.next_job, self.matrix = jobs, 1, {}
end

--- Advances the job list by one request per frame.
---@return table|false|nil matrix when done, false and why when refused, nil while pending
---@return string? why
function Oracle:step()
  if self:state() == M.DONE then
    local r = self:poll()
    -- doubles ask one target a frame: a second request of the same attacker adds its targets' cells to the first
    local old = self.matrix[r.attacker]
    if old then
      for t = 0, 3 do if (r.mask >> t) & 1 == 1 then old.cells[t] = r.cells[t] end end
      old.mask = old.mask | r.mask
    else
      self.matrix[r.attacker] = r
    end
  end
  if self:state() ~= 0 then return nil end
  local j = self.jobs[self.next_job]
  if not j then return self.matrix end
  local ok, why = self:ask(j[1], j[2])
  if not ok then return false, why end
  self.next_job = self.next_job + 1
  return nil
end

return M
