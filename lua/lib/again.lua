-- SPDX-License-Identifier: GPL-3.0-or-later

-- A notice said again while a wait lasts. Counted in frames: a paused game waits for nothing. The record lives in the wait it
-- belongs to, so it ends with it.
local M = {}
M.FIRST, M.EVERY = 600, 1200 -- a shared scene's wait (the story step, the door): again after 10 s, then every 20 s
M.IDLE = 3600                -- a pair battle's partner who has not chosen: after a minute, then every minute

--- The first repeat `first` frames from now, then one every `every` frames.
---@param frame integer
---@param first integer
---@param every integer
---@return table wait
function M.new(frame, first, every) return { at = frame + first, every = every } end

--- True on the frame a repeat is to be said (and counts the next one from it).
---@param w table
---@param frame integer
---@return boolean
function M.due(w, frame)
  if frame < w.at then return false end
  w.at = frame + w.every
  return true
end

return M
