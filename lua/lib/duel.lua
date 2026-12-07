-- SPDX-License-Identifier: GPL-3.0-or-later

-- The Final Duel's rules (pure) and its private record.
-- The battle itself is lib/pair.lua with o.duel; the invitation is a trade session (lib/trade.lua, kind "duel").
local syms = require("data.symbols")
local policy = require("lib.flagpolicy")
local K = syms.const

local M = {}
-- the home town of the game (Emerald Littleroot Town 0:9, FireRed Pallet Town 3:0), from the ROM's data: where the duel is offered
M.HOME = { group = K.HOME_GROUP, map = K.HOME_MAP }
M.FLAG_GAME_CLEAR = require("data.flags").named.FLAG_SYS_GAME_CLEAR
-- duels played and won, this save only (never synced). An image with no free var for them (an image without them
-- keeps no record: nil here, read gives 0, 0 and write keeps nothing. An image with
-- one free var only (VAR_COOP_DUEL_WINS false) packs both counters in it: played in the low byte, won in the high one
local function var(k) return k and k - policy.VARS_START or nil end
M.DUELS_VAR = var(K.VAR_COOP_DUELS)
M.WINS_VAR = var(K.VAR_COOP_DUEL_WINS)
M.SINGLE, M.DOUBLE = 1, 2
M.WON = 1                                       -- gBattleOutcome as this game saw it

--- Can this player offer or accept the duel? o = { on (rule final_duel), champion (the game's FLAG_SYS_GAME_CLEAR: the Hall of Fame), group, map }. Returns ok, why.
---@param o table
---@return boolean ok
---@return string? why
function M.eligible(o)
  if not o.on then return false, "off" end
  if not o.champion then return false, "notyet" end
  if o.group ~= M.HOME.group or o.map ~= M.HOME.map then return false, "place" end
  return true
end

--- The format nobody chooses: a double when it is the first duel of either player and the rule asks for it; nil = both choose.
---@param first_double boolean?
---@param played_mine integer
---@param played_theirs integer
---@return integer? format
function M.forced(first_double, played_mine, played_theirs)
  if first_double and (played_mine == 0 or played_theirs == 0) then return M.DOUBLE end
  return nil
end

--- The reciprocal choice: the format when both chose the same one, nil when they differ (counts as declined)
---@param a integer?
---@param b integer?
---@return integer? format
function M.agree(a, b)
  if (a == M.SINGLE or a == M.DOUBLE) and a == b then return a end
  return nil
end

--- The record after a duel: a draw counts as played, not won
---@param played integer?
---@param wins integer?
---@param outcome integer
---@return integer played
---@return integer wins
function M.record(played, wins, outcome)
  return (played or 0) + 1, (wins or 0) + (outcome == M.WON and 1 or 0)
end

--- save: lib/save object. Returns played, wins.
---@param save table
---@return integer played
---@return integer wins
function M.read(save)
  if M.DUELS_VAR and not M.WINS_VAR then
    local v = save:var(M.DUELS_VAR) or 0
    return v & 0xFF, (v >> 8) & 0xFF
  end
  if not (M.DUELS_VAR and M.WINS_VAR) then return 0, 0 end
  return save:var(M.DUELS_VAR) or 0, save:var(M.WINS_VAR) or 0
end

--- Stores the duel counters.
---@param save table
---@param played integer
---@param wins integer
function M.write(save, played, wins)
  if M.DUELS_VAR and not M.WINS_VAR then
    save:write_var(M.DUELS_VAR, math.min(played, 0xFF) | (math.min(wins, 0xFF) << 8))
    return
  end
  if not (M.DUELS_VAR and M.WINS_VAR) then return end
  save:write_var(M.DUELS_VAR, math.min(played, 0xFFFF))
  save:write_var(M.WINS_VAR, math.min(wins, 0xFFFF))
end

return M
