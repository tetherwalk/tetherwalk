-- SPDX-License-Identifier: GPL-3.0-or-later

-- The leash: "nobody more than N tiles from anybody". Pure logic, no game state: positions are { x, y } tiles in ONE frame (the caller maps a partner across a map
-- connection with Geo:rel, lib/invite.lua) and N is the rule leash_tiles (lib/rules.lua; 0 = off).
--
-- The monotone rule, per partner: a step is refused only if it leaves the stepping player more than N tiles (Chebyshev, as
-- together.near) from that partner AND further from that partner than now. A stretched leash can therefore always shrink and network
-- lag can never freeze a player. With three players the test runs against every other player, so every pair stays within N; with
-- two it is the rule.
local M = {}

-- One tile of each direction (the game's four walking directions); a hop (ledge, Acro Bike) lands HOP tiles away
M.DIRS = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }
M.HOP = 2

--- Chebyshev distance between two tile positions.
---@param a {x: integer, y: integer}
---@param b {x: integer, y: integer}
---@return integer
function M.cheb(a, b)
  return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y))
end

-- The screen box: in One view the camera is player 1 and the leash keeps the others on
-- its screen: |dx| <= BOX.dx and -BOX.up <= dy <= BOX.down, relative to player 1 (the 15x10 view less a one-tile margin). Same
-- monotone rule as the radius, with the distance function swapped for the box's excess (how many tiles outside it).
M.BOX = { dx = 6, up = 3, down = 4 }

--- Tiles outside the box of an offset (dx, dy) from player 1 (0 inside); the sum of both axes, so no step may make either worse
---@param dx integer
---@param dy integer
---@return integer
function M.box_excess(dx, dy)
  local b = M.BOX
  return math.max(0, math.abs(dx) - b.dx) + math.max(0, -b.up - dy, dy - b.down)
end

-- Excess of `other` against player 1 when `mover` stands at `at`: the mover is player 1 (mode "p1": the box follows it) or not
-- (mode "seat": `other` is player 1)
local function excess(mode, at, other)
  if mode == "p1" then return M.box_excess(other.x - at.x, other.y - at.y) end
  return M.box_excess(at.x - other.x, at.y - other.y)
end

--- The tile a step of `tiles` tiles in `dir` ends on (tiles = 1 for a walk, M.HOP for a ledge or an Acro Bike hop; the leash checks
--- the landing tile only). nil for an unknown direction.
---@param pos table { x, y }
---@param dir string
---@param tiles integer?
---@return table? tile
function M.landing(pos, dir, tiles)
  local d = M.DIRS[dir]
  if not d then return nil end
  tiles = tiles or 1
  return { x = pos.x + d[1] * tiles, y = pos.y + d[2] * tiles }
end

--- Is the move from `from` to `to` allowed against `partners` (a list of { x, y }; a nil or a gap is a partner whose position is
--- unknown and counts for nothing)? n <= 0 or nil: the leash is off. mode: nil the radius; "p1" or "seat" the box. Returns true, or false and the index of the first partner
--- that refuses it.
---@param from table
---@param to table
---@param partners table[]?
---@param n integer? leash size
---@param mode string?
---@return boolean ok
---@return integer? partner index of the first partner that refuses it
function M.step_ok(from, to, partners, n, mode)
  if not n or n <= 0 or not partners then return true end
  for i = 1, #partners do
    local p = partners[i]
    if p and mode then
      local en = excess(mode, to, p)
      if en > 0 and en > excess(mode, from, p) then return false, i end
    elseif p then
      local dn = M.cheb(to, p)
      if dn > n and dn > M.cheb(from, p) then return false, i end
    end
  end
  return true
end

--- Same as `step_ok` for a step in `dir`; tiles = M.HOP for a hop (only the landing tile counts).
---@param from table
---@param dir string
---@param partners table[]?
---@param n integer?
---@param tiles integer?
---@param mode string?
---@return boolean ok
---@return integer? partner index of the first partner that refuses the step
function M.dir_ok(from, dir, partners, n, tiles, mode)
  local to = M.landing(from, dir, tiles)
  if not to then return true end
  return M.step_ok(from, to, partners, n, mode)
end

--- The directions the leash refuses from `from`, as a set { up = true, ... } (the keys taken off the game's read).
--- hop: optional function(dir) -> tiles, for a direction whose next tile is a ledge or an Acro Bike hop (nil: a plain step).
---@param from table
---@param partners table[]?
---@param n integer?
---@param hop (fun(dir:string):integer)?
---@param mode string?
---@return table<string,boolean>
function M.blocked(from, partners, n, hop, mode)
  local out = {}
  if not n or n <= 0 then return out end
  for dir in pairs(M.DIRS) do
    local tiles = hop and hop(dir) or 1
    if not M.dir_ok(from, dir, partners, n, tiles, mode) then out[dir] = true end
  end
  return out
end

--- The largest distance from `pos` to a partner in the rule's terms: the box excess with a mode, else Chebyshev
--- The largest Chebyshev distance from `pos` to any partner (0 with none known)
---@param pos table
---@param partners table[]?
---@param mode string?
---@return integer
function M.farthest(pos, partners, mode)
  local m = 0
  for i = 1, #(partners or {}) do
    local p = partners[i]
    if p then m = math.max(m, mode and excess(mode, pos, p) or M.cheb(pos, p)) end
  end
  return m
end

return M
