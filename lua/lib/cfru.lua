-- SPDX-License-Identifier: GPL-3.0-or-later

-- The ROM writes of a build on CFRU's engine: today the exp getter's bank site
-- (trap 3). Only a ROM with lua/data/<dir>/cfru.lua gets them (CFRU-based hacks); every other ROM gets none.
--
-- The site is data (tools/cfru-data.mjs reads it from the image, a private generator writes cfru.lua): CFRU's atk23_getexp picks the
-- battler that applies a mon's EXP in an else branch; its first 6 bytes become "bl <veneer>; b +4" and the 8-byte veneer, in the
-- second veneer area (an all-0xFF run in bl range of CFRU's code; the stub is not), jumps to the stub's exp_getter_bank. Both
-- originals are checked by the loader's hooks_ok before anything is written (a mismatch refuses the whole install).
local M = {}

local function unhex(h) return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end)) end

-- The routed ROM's cfru.lua, or nil. Read once, when this module loads (the entry point's require time, as lib/linkmark.lua's: mGBA's
-- package.path no longer holds the script folder at install time).
local DATA = (function()
  local ok, d = pcall(require, "data.cfru")
  if ok and type(d) == "table" and d.exp_bank and d.veneer_area then return d end
  return nil
end)()
--- The routed ROM's CFRU site data, or nil.
---@return table? data
function M.data() return DATA end

--- The writes { addr, bytes, orig }. hooks: name -> the stub's address (its header); bl_bytes(site, dest) and veneer_bytes(target) as
--- lib/loader.lua's. data: nil = the routed ROM's, false = none. No data: no writes.
---@param hooks table<string,integer>
---@param bl_bytes fun(site:integer,dest:integer):string
---@param veneer_bytes fun(target:integer):string
---@param data (table|false)?
---@return table[] writes
function M.plan(hooks, bl_bytes, veneer_bytes, data)
  if data == nil then data = DATA end
  local plan = {}
  if not data then return plan end
  local target = assert(hooks.exp_getter_bank, "the stub has no hook exp_getter_bank")
  local site, orig = data.exp_bank.at, unhex(data.exp_bank.bytes)
  local v = data.veneer_area.at
  assert(#orig == 6 and v % 4 == 0 and data.veneer_area.bytes >= 8, "cfru.lua: unexpected exp_bank or veneer_area")
  plan[#plan + 1] = { addr = v, bytes = veneer_bytes(target), orig = string.rep("\255", 8) }
  plan[#plan + 1] = { addr = site, bytes = bl_bytes(site, v) .. string.pack("<I2", 0xE000), orig = orig } -- b +4: past the 6 bytes
  return plan
end

return M
