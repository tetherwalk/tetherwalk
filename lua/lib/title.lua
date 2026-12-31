-- SPDX-License-Identifier: GPL-3.0-or-later

-- The title without the ending. A player whose team fell before the Champion did has the title through the shared story, but the
-- Hall of Fame's script never ran in this game, and part of what it writes is each player's own and never synced. Emerald: the
-- Pokédex upgrade in Littleroot (the National Dex and the Johto starter), the parent at home with the S.S. Ticket and the Poké Ball
-- in Steven's house. This gives that state, exactly as the script writes it, and nothing else: the ribbon and the record of the
-- winning team belong to who won the battle. The script always leaves the first var past 0, so "the title and that var at 0" is
-- never met by a game that saw its own ending, and is met once here.
local M = {}

-- by SB1_FLAGS, as lib/roamer.lua. FireRed and LeafGreen need no row: their script's own part is all shared story
M.GAMES = {
  [0x1270] = {
    dex = 0x861, -- FLAG_SYS_POKEDEX_GET: a new player who joins a finished story has no Pokédex to upgrade yet
    var = 0xD3,  -- VAR_DEX_UPGRADE_JOHTO_STARTER_STATE
    -- unless the flag says this player had it: the vars and the hide flag the script writes
    { had = 0x123, vars = { 0x82, 0x8C }, to = 3, show = 0x2DE }, -- S.S. Ticket: VAR_LITTLEROOT_HOUSES_STATE_MAY / _BRENDAN, the parent
    { had = 0x12A, show = 0x3C8 },                                -- Beldum's Poké Ball
  },
}

-- The League's own story, by SB1_FLAGS: the var its rooms count with, the flags of its beaten members and its maps, the hall before the first
-- room to the Hall of Fame. The game puts it back to its start when a team faints and when the ending is won, so with nobody in there it
-- is never past it. A save made in there by someone who later had the title from the partner brings it back past its start, and then no
-- room has a scene to let the players in: the first one shuts on them (Coop:_league_tick).
-- champion: the Champion's room. Its script takes whoever's game runs it on to the Hall, once: in Emerald only it opens the door. FireRed's
-- room does not run it for a player whose game has the Champion beaten, who walks through; cut half way, it would begin again.
-- hall: the Hall of Fame, where a title is not put at stake again: nobody is called out of it to the partner's Champion (Coop:_on_pair_request).
M.LEAGUES = {
  [0x1270] = { var = 0x9C, flags = { 0x4FB, 0x4FC, 0x4FD, 0x4FE }, group = 16, from = 0, to = 11, out = 10, champion = 4, hall = 11 }, -- out: the lobby with the nurse
  [0xEE0] = { var = 0x68, flags = { 0x4B8, 0x4B9, 0x4BA, 0x4BB, 0x4BC }, group = 1, from = 75, to = 80, champion = 79, hall = 80 },
}

--- Whether the League is at its start: nobody in, no member beaten.
---@param l table a row of M.LEAGUES
---@param flag fun(id:integer):integer? 1 when set
---@param var fun(idx:integer):integer?
---@return boolean
function M.at_start(l, flag, var)
  if var(l.var) ~= 0 then return false end
  for _, id in ipairs(l.flags) do if flag(id) == 1 then return false end end
  return true
end

--- Whether a position is in the League.
---@param l table a row of M.LEAGUES
---@param pos table { group, map }
---@return boolean
function M.in_league(l, pos)
  return pos.group == l.group and pos.map >= l.from and pos.map <= l.to and pos.map ~= l.out
end

--- Whether a position is in the room whose way on is the Champion's own script.
---@param l table? a row of M.LEAGUES
---@param pos table? { group, map }
---@return boolean
function M.champion_door(l, pos)
  return l ~= nil and pos ~= nil and l.champion ~= nil and pos.group == l.group and pos.map == l.champion
end

--- Whether a position is in the Hall of Fame of a League that names it.
---@param l table? a row of M.LEAGUES
---@param pos table? { group, map }
---@return boolean
function M.in_hall(l, pos)
  return l ~= nil and pos ~= nil and l.hall ~= nil and pos.group == l.group and pos.map == l.hall
end

--- True when this save has the title and never ran the ending's script.
---@param g table a row of M.GAMES
---@param clear integer FLAG_SYS_GAME_CLEAR
---@param flag fun(id:integer):integer 1 when set
---@param var fun(idx:integer):integer
---@return boolean
function M.due(g, clear, flag, var)
  return var(g.var) == 0 and flag(clear) == 1 and flag(g.dex) == 1
end

--- What the ending's script would have written.
---@param g table a row of M.GAMES
---@param flag fun(id:integer):integer 1 when set
---@return table<integer, integer> vars
---@return integer[] cleared flags
function M.writes(g, flag)
  local vars, cleared = { [g.var] = 1 }, {}
  for _, r in ipairs(g) do
    if flag(r.had) ~= 1 then
      for _, v in ipairs(r.vars or {}) do vars[v] = r.to end
      cleared[#cleared + 1] = r.show
    end
  end
  return vars, cleared
end

return M
