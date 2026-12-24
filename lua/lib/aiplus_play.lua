-- SPDX-License-Identifier: GPL-3.0-or-later

-- Extreme+ in play. The machinery left (lib/aiplus_hook.lua's team of the two AI battlers,
-- the spread search in lib/aiplus_search.lua, the damage oracle in lib/aiplus.lua); this module is the one place that decides WHEN it runs
-- and drives it, once a frame, from Coop:on_frame.
--
-- When: only in a PAIR (2v2) battle against trainers, on the game that runs the battle engine (the pair's master, o.id == 0: the other game
-- only draws what it is sent), with the rules of that battle saying Extreme+ (rules.extreme_plus: the switch on, the Extreme level, the pair
-- level Extreme) and a game that has the oracle (aiplus.capable: every vanilla dump and Radical Red 4.1). A wild pair battle has no AI to improve, the
-- Final Duel (o.duel) is two players. A SOLO single trainer battle gets it too, through its own gate
-- (M.wanted_solo: rules.extreme_plus_solo and a plain single trainer battle: the type flags are TRAINER, plus the IS_MASTER bit the game sets): one hook on battler 1, the same search and
-- the same profile as the pair's team. It runs on the game that fights it, with no partner involved.
-- That solo path is off in play (M.SOLO false): the release ships Extreme+ in pair battles only, and a solo single battle plays Extreme
-- (lib/coop.lua's tune tick). The bench turns M.SOLO on to measure it.
--
-- How it fails: never into the game. The hook has its own fallbacks (an error, a timeout or an answer the game would refuse give the choice
-- back to the game's own AI for that decision); on top of that every call here is a pcall, and an error that escapes releases the team
-- (both AI battlers back to the native controller) and leaves Extreme+ off for the rest of that battle.
--
-- No `emu.*` call happens here or inside a spread job (mGBA refuses scripting calls from a coroutine): the hook reads the battle in its own
-- frame (H:turn_state, Team:read) and only the search runs in slices. The memory handed to M.new is the plain {read8..write32} table.
local rules = require("lib.rules")
local aiplus = require("lib.aiplus")
require("lib.aiplus_hook") -- read with the mod, not at the first battle: once another script has run, mGBA's require looks in that one's folder

local M = {}

--- Is this battle one Extreme+ plays? r = the rules of the battle (Pair.active_rules), o = Pair.o, id = the pair's multiplayer id
--- (0 = master). Pure: the tests call it with plain tables.
---@param r table|nil the rules of the battle
---@param o table|nil pair options (`wild`, `duel`, `id`)
---@param capable? boolean the game carries the oracle
---@return boolean
function M.wanted(r, o, capable)
  if type(r) ~= "table" or type(o) ~= "table" then return false end
  if o.wild or o.duel or o.id ~= 0 then return false end
  return rules.extreme_plus(r, capable == true)
end

--- Is this a plain SINGLE trainer battle? flags = gBattleTypeFlags, K = the game's constants (data.symbols const). The game sets
--- BATTLE_TYPE_IS_MASTER (bit 2, 4 in both games) on every battle that is not a link one, so a solo single trainer battle reads
--- TRAINER | IS_MASTER and not TRAINER alone; every other bit (double, link, multi, Frontier, secret
--- base, tutorial, wild, Safari, ghost, two opponents...) makes it something else. Pure.
---@param flags integer gBattleTypeFlags
---@param K table the game's constants
---@return boolean
function M.solo_single(flags, K)
  if type(K) ~= "table" or type(K.BT_TRAINER) ~= "number" or math.type(flags) ~= "integer" then return false end
  local master = K.BT_IS_MASTER or 4
  return flags & ~master == K.BT_TRAINER
end

-- Extreme+ in solo single battles: off in play.
-- With it off, M.wanted_solo says no to every battle and a solo single battle plays Extreme. The bench and the tests turn it on.
M.SOLO = false

--- Is this SOLO battle one Extreme+ plays? r = the rules in force (Coop:_rules()). Always false unless M.SOLO is on.
--- Pure: the tests call it with plain tables.
---@param r table|nil the rules in force
---@param flags integer gBattleTypeFlags
---@param K table the game's constants
---@param capable? boolean the game carries the oracle
---@return boolean
function M.wanted_solo(r, flags, K, capable)
  if not M.SOLO or type(r) ~= "table" or not M.solo_single(flags, K) then return false end
  return rules.extreme_plus_solo(r, capable == true)
end

-- the search profile Extreme+ plays (lib/aiplus_search.lua M.PROFILES): "plus", the upgrades that measured up. Extreme's search
-- mix (lib/coop.lua's tune tick) passes none, so it plays "base", the profile its q was calibrated on
M.PROFILE = "plus"

-- The default team: the two AI battlers of the multi battle over the loaded game's data. Tests pass their own factory.
local function default_team(mem)
  local hook = require("lib.aiplus_hook")
  local K = require("data.symbols").const
  return hook.team({
    mem = mem,
    engine = K.BT_TWO_OPPONENTS ~= nil and "emerald" or "frlg", -- FireRed has no second opponent constant (symbols.lua)
    mon_layout = require("lib.mon").layout(K),
    info_bytes = K.INFO_BYTES,
    profile = M.PROFILE,
  })
end

--- the solo team: the hook of the one AI battler of a single battle (battler 1), over the loaded game's data. `extra` adds hook
--- options (the Extreme step's q and draw). It has frame() and release() like the pair's team, so the driver below runs either.
---@param mem table memory accessor
---@param extra? table extra hook options
---@return table hook
function M.solo_team(mem, extra)
  local K = require("data.symbols").const
  local o = {
    mem = mem,
    engine = K.BT_TWO_OPPONENTS ~= nil and "emerald" or "frlg",
    mon_layout = require("lib.mon").layout(K),
    info_bytes = K.INFO_BYTES,
    battler = 1,
    profile = M.PROFILE,
  }
  for k, v in pairs(extra or {}) do o[k] = v end
  return require("lib.aiplus_hook").new(o)
end

local P = {}
P.__index = P

--- opts: { mem (the emulator's memory table), team (factory: function(mem) -> team with frame() and release()), log (function(text)),
---   what ("pair" | "single", only for the log lines) }
---@param opts table
---@return table driver
function M.new(opts)
  return setmetatable({ mem = opts.mem, factory = opts.team or default_team, log = opts.log or function() end, what = opts.what or "pair",
    team = nil, failed = false, frames = 0, report = nil, battles = 0, errors = 0 }, P)
end

--- True while a team is playing the battle.
---@return boolean
function P:active() return self.team ~= nil end

--- Hands both AI battlers back to the game's own controller and forgets the team
function P:release()
  local t = self.team
  self.team = nil
  if t then
    local ok, err = pcall(t.release, t)
    if not ok then self.log("extreme+: release failed: " .. tostring(err)) end
  end
end

--- One call a frame. on = Extreme+ should be playing now (a pair battle that wants it, in its battle state). Off releases the team and
--- clears the failed mark, so the next battle starts clean. A battle that failed leaves `report` = true at its end, for
--- the caller to tell the players and clear.
---@param on boolean
function P:frame(on)
  if not on then
    if self.team then
      self.log(("extreme+: %s battle over after %d frames"):format(self.what, self.frames))
      self:release()
    end
    if self.failed then self.report = true end
    self.failed, self.frames = false, 0
    return
  end
  if self.failed then return end
  if not self.team then
    local ok, t = pcall(self.factory, self.mem)
    if not ok or type(t) ~= "table" then
      self.failed, self.errors = true, self.errors + 1
      self.log("extreme+: not started: " .. tostring(t))
      return
    end
    self.team, self.battles, self.frames = t, self.battles + 1, 0
    self.log(("extreme+: on for this %s battle"):format(self.what))
  end
  self.frames = self.frames + 1
  local t = self.team
  local ok, err = pcall(t.frame, t)
  if not ok then
    self.failed, self.errors = true, self.errors + 1
    self.log("extreme+: off for this battle: " .. tostring(err))
    self:release()
  end
end

M.capable = aiplus.capable

return M
