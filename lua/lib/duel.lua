-- SPDX-License-Identifier: GPL-3.0-or-later

-- The Final Duel's rules (pure) and its private record.
-- The battle itself is lib/pair.lua with o.duel; the invitation is a trade session (lib/trade.lua, kind "duel").
local syms = require("data.symbols")
local policy = require("lib.flagpolicy")
local rom = require("lib.rom")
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

--- Can this player offer or accept the duel? o = { on (rule final_duel), champion (the game's FLAG_SYS_GAME_CLEAR: the Hall of Fame), group, map, played }. The first duel is
--- at home; once this save has played one (played > 0), anywhere the two stand together. Returns ok, why.
---@param o table
---@return boolean ok
---@return string? why
function M.eligible(o)
  if not o.on then return false, "off" end
  if not o.champion then return false, "notyet" end
  if (o.played or 0) == 0 and (o.group ~= M.HOME.group or o.map ~= M.HOME.map) then return false, "place" end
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

-- The wins var also carries what both players see of each other (a game with one var only keeps none of it):
--   bits 0-12  wins
--   bit 13     the hint after the League was shown
--   bits 14-15 who holds the crown, as this save knows it (M.NOBODY, M.ME, M.THEM = the other player)
M.WINS_MASK, M.HINT_BIT, M.CROWN_SHIFT = 0x1FFF, 0x2000, 14
M.NOBODY, M.ME, M.THEM = 0, 1, 2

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
  return save:var(M.DUELS_VAR) or 0, (save:var(M.WINS_VAR) or 0) & M.WINS_MASK
end

--- Stores the duel counters (the crown and the hint mark stay as they are).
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
  save:write_var(M.WINS_VAR, ((save:var(M.WINS_VAR) or 0) & ~M.WINS_MASK) | math.min(wins, M.WINS_MASK))
end

--- Can this image keep the crown and the hint mark?
---@return boolean
function M.keeps_crown() return M.DUELS_VAR and M.WINS_VAR and true or false end

--- The crown as this save knows it.
---@param save table
---@return integer
function M.crown(save)
  if not M.keeps_crown() then return M.NOBODY end
  local c = (save:var(M.WINS_VAR) or 0) >> M.CROWN_SHIFT
  return c <= M.THEM and c or M.NOBODY
end

---@param save table
---@param c integer
function M.set_crown(save, c)
  if not M.keeps_crown() then return end
  save:write_var(M.WINS_VAR, ((save:var(M.WINS_VAR) or 0) & (M.WINS_MASK | M.HINT_BIT)) | (c << M.CROWN_SHIFT))
end

---@param save table
---@return boolean
function M.hinted(save) return M.keeps_crown() and (save:var(M.WINS_VAR) or 0) & M.HINT_BIT ~= 0 end

---@param save table
function M.set_hinted(save)
  if M.keeps_crown() then save:write_var(M.WINS_VAR, (save:var(M.WINS_VAR) or 0) | M.HINT_BIT) end
end

--- Who holds the crown, from this player's side, when each save says its own: the save with more duels played wins (an
--- older save that was loaded has played fewer). Equal counts that contradict each other: nobody.
---@param played integer
---@param mine integer this save's crown
---@param their_played integer
---@param theirs integer the partner's save's crown, from the partner's side
---@return integer
function M.holder(played, mine, their_played, theirs)
  local t = theirs == M.ME and M.THEM or theirs == M.THEM and M.ME or M.NOBODY
  if played > their_played then return mine end
  if their_played > played then return t end
  if mine == t or t == M.NOBODY then return mine end
  if mine == M.NOBODY then return t end
  return M.NOBODY
end

--- The crown after a duel this player saw end in `outcome`: a draw leaves it where it was
---@param before integer
---@param outcome integer 1 won, 2 lost, 3 draw
---@return integer
function M.crown_after(before, outcome)
  if outcome == M.WON then return M.ME end
  if outcome == 2 then return M.THEM end
  return before
end

--- The name of the town the player stands in, as the ROM writes it (the section of the current map), or nil
---@param mem table memory reader (read8, read32, readRange)
---@param at { header: integer, entries: integer?, names: integer?, first: integer, count: integer } lib/invite.lua's tables
---@return string? name game-charset bytes, without the 0xFF
function M.town(mem, at)
  local sec, p = mem.read8(at.header + 0x14), nil
  if at.entries then
    p = mem.read32(at.entries + sec * 8 + 4)
  elseif at.names and sec >= at.first and sec < at.first + at.count then
    p = mem.read32(at.names + (sec - at.first) * 4)
  end
  if not p or not rom.has(p) then return nil end
  return mem.readRange(p, 24):match("^[^\255]*")
end

--- The MapHeader of the home town, from the group's list of headers, or nil when it does not point into the ROM. The League's
--- text names the town from another map.
---@param mem table
---@param list integer the home group's list of MapHeader pointers
---@return integer? header
function M.home_header(mem, list)
  if not rom.has(list) then return nil end
  local h = mem.read32(list + M.HOME.map * 4)
  return rom.has(h) and h or nil
end

--- The count another game sent (duels played d, wins w, crown c), bounded: nil, nil when w cannot be true (as if not sent);
--- a crown out of range is nobody.
---@return integer? wins
---@return integer? crown
function M.counts(d, w, c)
  local function int(v, max) return math.type(v) == "integer" and v >= 0 and v <= max end
  if not (int(d, 0xFFFF) and int(w, M.WINS_MASK) and w <= d) then return nil, nil end
  return w, int(c, M.THEM) and c or M.NOBODY
end

return M
