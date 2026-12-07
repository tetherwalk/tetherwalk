-- SPDX-License-Identifier: GPL-3.0-or-later

-- The link-mark fix: ROM writes for an image that carries pokeemerald-expansion
-- 1.10.0's MarkBattlerForControllerExec, whose link branch marks the constant 1 << 28 whoever the battler is, so a link battle
-- waits forever at turn 0 (trap 1). Only a ROM with lua/data/<dir>/linkmark.lua gets it (a hack built on that engine); every other ROM gets no write from here.
--
-- The sites are data (tools/link-mark.mjs finds them, a private generator writes linkmark.lua). Per site:
--   - the function's own site: "movs rX, #0x80; lsls rX, rX, #21" -> "adds rB, #28; b <non-link entry>": the non-link path
--     then ors 1 << (battler + 28), what 1.9.4 marks on a link battle;
--   - an inlined site: the same pair -> "bl <helper>", and the helper leaves rX = (1 << 28) << battler, read the way the
--     site's own non-link path reads it (a register, a high register, or a byte it loads). a private generator checked that the
--     function around each inlined site never uses lr as a register, so the bl costs it nothing.
-- The helpers live in the hook veneer area (lua/data/<dir>/expected.lua: veneer), after the hook veneers: a bl reaches 4 MiB
-- and the stub's region is further than that from the battle code. Every site's original pair is checked by the loader's
-- hooks_ok before anything is written (a mismatch refuses the whole install).
local M = {}

local function h16(...)
  local t = {}
  for i, v in ipairs({ ... }) do t[i] = string.pack("<I2", v) end
  return table.concat(t)
end

local function reg(name)
  local n = tonumber((name or ""):match("^r(%d+)$"))
  assert(n and n <= 12, "linkmark.lua: not a register: " .. tostring(name))
  return n
end

--- "movs rX, #0x80; lsls rX, rX, #21": the original bytes at every site
---@param rx integer low register 0-7
---@return string
function M.pair_bytes(rx) return h16(0x2080 | (rx << 8), 0x0540 | (rx << 3) | rx) end

--- The helper for a site: rX = (1 << 28) << battler, then return. Touches nothing else the site's non-link path would not.
---@param site table
---@return string
function M.helper_bytes(site)
  local rx, rb = reg(site.shift), reg(site.battler)
  assert(rx <= 7, "linkmark.lua: the shift register must be low")
  local mark = { 0x2080 | (rx << 8), 0x0540 | (rx << 3) | rx } -- movs rX, #0x80; lsls rX, rX, #21
  local ret = 0x4770 -- bx lr
  if site.load then -- the non-link path loads the battler itself: ldrb rB, [rN, #imm] (rB is dead on the link path too)
    local rn, off = reg(site.load), site.loadOff or 0
    assert(rb <= 7 and rn <= 7 and rb ~= rx and off >= 0 and off < 32, "linkmark.lua: unsupported load")
    return h16(0x7800 | (off << 6) | (rn << 3) | rb, mark[1], mark[2], 0x4080 | (rb << 3) | rx, ret)
  end
  if rb <= 7 then
    assert(rb ~= rx, "linkmark.lua: the battler is in the shift register")
    return h16(mark[1], mark[2], 0x4080 | (rb << 3) | rx, ret)
  end
  -- a high register: borrow a low one (saved on the stack), copy the battler into it, shift, give it back
  local t = rx == 0 and 1 or 0
  return h16(0xB400 | (1 << t), 0x4640 | ((rb - 8) << 3) | t, mark[1], mark[2], 0x4080 | (t << 3) | rx, 0xBC00 | (1 << t), ret)
end

--- The function's own site: adds rB, #28; b <non-link entry>
---@param site table
---@return string
function M.fn_bytes(site)
  local rb = reg(site.battler)
  local off = site.nonLink - (site.at + 6)
  assert(rb <= 7 and not site.load and off % 2 == 0 and off >= -2048 and off <= 2046, "linkmark.lua: the function's site does not fit")
  return h16(0x3000 | (rb << 8) | 28, 0xE000 | ((off >> 1) & 0x7FF))
end

-- The link-mark data of the routed ROM, or nil (no file: the ROM needs no fix). Read once, when this module loads: that is the
-- entry point's own require time (lib/romselect.lua has routed by then), and mGBA's package.path no longer holds the script
-- folder once the entry point has returned, so a require at install time finds nothing (the fix would be missing silently).
local DATA = (function()
  local ok, d = pcall(require, "data.linkmark")
  if ok and type(d) == "table" and d.sites then return d end
  return nil
end)()
--- The routed ROM's site data, or nil.
---@return table? data
function M.data() return DATA end

--- The writes { addr, bytes, orig } (orig nil = the veneer area) with the helpers from `base` on, at most `room` bytes, and the
--- bytes the helpers take. bl_bytes(site, dest) encodes a bl (lib/loader.lua). data: nil = the routed ROM's, false = none.
--- No data: no writes.
---@param base integer first free address for the helpers
---@param room integer bytes available
---@param bl_bytes fun(site:integer,dest:integer):string
---@param data (table|false)?
---@return table[] writes
---@return integer used bytes of helper space used
function M.plan(base, room, bl_bytes, data)
  if data == nil then data = DATA end
  local plan, used, helpers = {}, 0, {}
  if not data then return plan, 0 end
  for _, s in ipairs(data.sites) do
    local orig = M.pair_bytes(reg(s.shift))
    if s.fn then
      plan[#plan + 1] = { addr = s.at, bytes = M.fn_bytes(s), orig = orig }
    else
      local key = table.concat({ s.shift, s.battler, s.load or "", s.loadOff or 0 }, ":")
      if not helpers[key] then
        local b = M.helper_bytes(s)
        assert(used + #b <= room, "no more room for the link-mark helpers in the veneer area")
        helpers[key] = base + used
        plan[#plan + 1] = { addr = base + used, bytes = b }
        used = used + #b
      end
      plan[#plan + 1] = { addr = s.at, bytes = bl_bytes(s.at, helpers[key]), orig = orig }
    end
  end
  return plan, used
end

return M
