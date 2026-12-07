-- SPDX-License-Identifier: GPL-3.0-or-later

-- "Together" rule: a one-time event only fires if the partner is on the same map and nearby.
-- "Nearby" = Chebyshev distance <= the shared setting together_tiles (lib/rules.lua, default NEAR_TILES); 0 = same map only.
local M = {}
M.NEAR_TILES = 6

--- True when two positions are on the same map and within `tiles` of each other (Chebyshev distance).
---@param a table? { group, map, x, y }
---@param b table? { group, map, x, y }
---@param tiles integer? the rule's together_tiles (default `M.NEAR_TILES`); 0 = same map at any distance
---@return boolean
function M.near(a, b, tiles)
  if not a or not b then return false end
  if a.group ~= b.group or a.map ~= b.map then return false end
  tiles = tiles or M.NEAR_TILES
  if tiles == 0 then return true end
  local dx, dy = math.abs(a.x - b.x), math.abs(a.y - b.y)
  return math.max(dx, dy) <= tiles
end

--- The one-time gate value: 1 closes it (the Thumb code blocks one-time events), 0 opens it. Outside a room the game is the original, so it is open; in a room with no partner nearby it is closed.
---@param me table? { group, map, x, y }
---@param partner table? { group, map, x, y }
---@param in_room boolean
---@param tiles integer? see `M.near`
---@return integer gate 0 or 1
function M.gate_closed(me, partner, in_room, tiles)
  if not in_room then return 0 end
  return M.near(me, partner, tiles) and 0 or 1
end

return M
