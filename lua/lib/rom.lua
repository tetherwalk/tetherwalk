-- SPDX-License-Identifier: GPL-3.0-or-later

-- The bounds of the cartridge ROM of the active game: where ROM ends and the top 64 KiB block the mod owns.
-- Every vanilla ROM is 16 MiB (no romSize in their expected.lua): END and TOP are then exactly the literals lib/art.lua,
-- lib/tweaks.lua and lib/randomizer.lua used before (lua/test/loader_test.lua checks every record). A larger image (32 MiB) says its size in
-- lua/data/<id>/expected.lua (a private generator writes it), and its top block moves to the end of that image (0xFF there too).
-- A game whose free run above the one-time table is shorter says where the art stops (CFRU: its tables at 0x09617510):
-- expected.artEnd, else the top block.
local expected = require("data.expected")

local M = {}
M.START = 0x08000000 -- GBA hardware: the ROM's first byte

--- The ROM bounds of a game from its expected.lua (the active game's are exported below).
---@param ex table the game's expected.lua record
---@return table bounds { SIZE, END (one past the last byte), TOP (start of the top 64 KiB block, the tweaks backup), ART_END (where lib/art.lua stops) }
function M.bounds(ex)
  local size = ex.romSize or 0x1000000
  local b = { SIZE = size, END = M.START + size } -- END: one past the last byte
  b.TOP = b.END - 0x10000 -- the last 64 KiB: the tweaks backup (lib/tweaks.lua)
  b.ART_END = ex.artEnd or b.TOP -- lib/art.lua stops before it
  return b
end

for k, v in pairs(M.bounds(expected)) do M[k] = v end

--- True when `a` is an address inside this game's ROM.
---@param a integer
---@return boolean
function M.has(a) return a >= M.START and a < M.END end -- a pointer into this game's ROM

return M
