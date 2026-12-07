-- SPDX-License-Identifier: GPL-3.0-or-later

-- Repairs of the hack's own ROM bytes: a pointer or a few bytes the game ships wrong and that crash or hang it when the game reaches
-- them (not a rule of ours: nothing a player can switch). Only a ROM with lua/data/<dir>/romfix.lua gets any (Radical Red: the
-- Revival Blessing battle script that Metronome can draw; every other ROM gets none.
--
-- The rows are data (a private generator reads each one back from the image and writes romfix.lua from tools/games/<id>.mjs
-- romFixes): { name, at, orig, bytes }. lib/loader.lua puts them in the install plan, so they are written with the hooks, over their
-- original bytes only (a mismatch refuses the whole install, as for a hook) and again whenever a checkpoint load rewrites the ROM part.
local M = {}

-- The routed ROM's romfix.lua, or nil. Read once, when this module loads (the entry point's require time, as lib/cfru.lua's: mGBA's
-- package.path no longer holds the script folder at install time).
local DATA = (function()
  local ok, d = pcall(require, "data.romfix")
  if ok and type(d) == "table" then return d end
  return nil
end)()
--- The routed ROM's repair rows, or nil.
---@return table[]? data
function M.data() return DATA end

local function unhex(h) return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end)) end

--- The writes { addr, bytes, orig, name }. data: nil = the routed ROM's, false = none.
---@param data (table[]|false)?
---@return table[] writes
function M.plan(data)
  if data == nil then data = DATA end
  local plan = {}
  if not data then return plan end
  for _, r in ipairs(data) do
    local orig, bytes = unhex(r.orig), unhex(r.bytes)
    assert(#orig == #bytes and #orig > 0, "romfix.lua: " .. tostring(r.name) .. ": the original and the new bytes differ in length")
    plan[#plan + 1] = { addr = r.at, bytes = bytes, orig = orig, name = r.name }
  end
  return plan
end

return M
