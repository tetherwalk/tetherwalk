-- SPDX-License-Identifier: GPL-3.0-or-later

-- What a save keeps for playing alone. It lives in SaveBlock1's unused 384 bytes at 0x3598
-- (pret: unused_3598): zero in a new game, saved with the game and moved with the block, so it is exactly as old as the game
-- it belongs to.
--   +0x00 u8  the story mode the last host had while this save was their guest: 0 none (the player's own), 1 together,
--             2 individual
-- The rest of the area is unused (older builds kept deliveries for the partner there; an old save may still carry them,
-- nothing reads them).
local M = {}
-- A game whose data leave SB1_UNUSED false has no home for it: mode() reads nil and set_mode() does nothing (lib/coop.lua logs it
-- once). Where the home sits (SaveBlock1's unused tail, or SaveBlock2's hall records on 1.9.2: HOME_SB2) is Save:home()'s.
M.BASE = require("data.symbols").const.SB1_UNUSED or nil -- Emerald unused_3598 (384 bytes), FireRed unused_348C (400)

local function base(save) return M.BASE and save:home() end

--- The story mode kept in the save: 0 none, 1 together, 2 individual; nil when this game has no home for it.
---@param save table lib/save.lua object
---@return integer?
function M.mode(save)
  local b = base(save)
  return b and save.mem.read8(b)
end

--- Stores the story mode (see M.mode); does nothing when this game has no home for it.
---@param save table lib/save.lua object
---@param v integer
function M.set_mode(save, v)
  local b = base(save)
  if b then save.mem.write8(b, v) end
end

return M
