-- SPDX-License-Identifier: GPL-3.0-or-later

-- Roaming legendaries. The roamer (SaveBlock1) is each player's own: it is never synced, so each game keeps its own HP, status,
-- place and caught state. The script that releases it also writes shared story (Emerald: FLAG_LATIOS_OR_LATIAS_ROAMING; FireRed:
-- FLAG_SYS_CAN_LINK_WITH_RS), so a game that adopts that story (join, Reunite) would never run `special InitRoamer` and would
-- have no roamer at all. This finds that case; the caller runs the game's own special.
local M = {}

M.LEVEL_OFF = 0x0C -- struct Roamer: level, 0 only when no roamer was ever created (a caught or fainted one keeps it)
-- by SB1_FLAGS, which tells pret's two layouts apart. houses: Emerald's VAR_LITTLEROOT_HOUSES_STATE_MAY / _BRENDAN; at 3 the
-- player's own TV scene is still to come and asks for the colour, so nothing is done for them. kind: VAR_ROAMER_POKEMON, that answer,
-- which also decides who waits on Southern Island. All three vars are each player's own, never synced
M.GAMES = {
  [0x1270] = { at = 0x31DC, flag = 0x00FF, houses = { 0x82, 0x8C }, kind = 0xD5, special = 299 }, -- Emerald
  [0x0EE0] = { at = 0x30D0, flag = 0x0844, special = 297 },           -- FireRed / LeafGreen
}

--- This game's row, or nil (CFRU keeps roamers of its own).
---@param K table data.symbols const
---@return table?
function M.game(K)
  if K.CFRU_EXT_FLAGS then return nil end
  return M.GAMES[K.SB1_FLAGS]
end

--- True when the story says the roamer is out and this save never had one.
---@param g table a row of M.GAMES
---@param level integer the roamer's level byte
---@param flag fun(id:integer):integer 1 when set
---@param var fun(idx:integer):integer
---@return boolean
function M.due(g, level, flag, var)
  if level ~= 0 or flag(g.flag) ~= 1 then return false end
  for _, idx in ipairs(g.houses or {}) do
    if var(idx) == 3 then return false end
  end
  return true
end

--- The script `special InitRoamer; end` as bytes (g.special: its index in gSpecials, data.storyscan's list is not shipped). The
--- special reads VAR_0x8004 on Emerald (0 = Latias, 1 = Latios): the caller writes this save's own answer there first (g.kind),
--- so the roamer and the one on Southern Island are never the same.
---@param g table a row of M.GAMES
---@return integer[]
function M.script(g)
  return { 0x25, g.special & 0xFF, g.special >> 8, 0x02 }
end

return M
