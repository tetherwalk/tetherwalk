-- SPDX-License-Identifier: GPL-3.0-or-later

-- One view: the state "this player needs their own picture". The window shows player 1's game; any other seat is covered by it only while it is free in the overworld, on
-- player 1's map and with no portal panel open. Otherwise it needs its own view, and says why. Pure rule, no memory and no
-- socket: lib/coop.lua reads the game and calls this.
local M = {}

M.HOLD = 10 -- frames a change must last before it counts (a one-frame lock, a step onto a sign's tile, does not blink a view)

-- The reasons, in the order they win when several hold. "busy" is "not free in the overworld": a menu, a talk, a sign, a shop, a
-- script, a map load. Telling the menu from the script, and "out of box" (too far from player 1), need more than this phase has
-- (the partner's position every frame).
M.REASONS = { "panel", "battle", "busy", "map" }

--- The reason one frame needs its own view, or nil when player 1's picture covers this seat.
---@param s table { p1, alone, panel, battle, free, apart }: p1 = this game is player 1's; alone = no partner in the room; panel = a portal panel of this seat is open; battle = in a battle; free = overworld, in control, no script; apart = player 1 is on another map
---@return string? reason one of `M.REASONS`
function M.frame_reason(s)
  if s.p1 or s.alone then return nil end
  if s.panel then return "panel" end
  if s.battle then return "battle" end
  if not s.free then return "busy" end
  if s.apart then return "map" end
  return nil
end

-- The reason held through a hysteresis: a change takes effect once the new frame reason has lasted M.HOLD frames in a row.
local Tracker = {}
Tracker.__index = Tracker

--- Creates a tracker with no verdict yet.
---@return table
function M.new() return setmetatable({ cur = nil, cand = nil, n = 0 }, Tracker) end

--- Feeds one frame's reason (nil = covered). A change takes effect once the new reason has lasted `M.HOLD` frames in a row.
---@param r string? the frame's reason
---@return string? reason the held reason
---@return boolean changed true when the held reason changed on this frame
function Tracker:step(r)
  if r == self.cur then self.cand, self.n = nil, 0; return self.cur, false end
  if r ~= self.cand then self.cand, self.n = r, 0 end
  self.n = self.n + 1
  if self.n >= M.HOLD then
    self.cur, self.cand, self.n = r, nil, 0
    return self.cur, true
  end
  return self.cur, false
end

--- Forgets the current verdict and the candidate.
function Tracker:reset() self.cur, self.cand, self.n = nil, nil, 0 end

--- Validates a reason received from a peer: only a known one is kept.
---@param r any
---@return string? reason `r` when it is in `M.REASONS`, else nil
function M.valid(r)
  for _, k in ipairs(M.REASONS) do if k == r then return r end end
  return nil
end

return M
