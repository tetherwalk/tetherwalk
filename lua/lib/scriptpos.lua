-- SPDX-License-Identifier: GPL-3.0-or-later

-- A script position named across two languages of one game. The games run the same scripts at other addresses, so what travels
-- between two languages is the position in the family's reference (English rev 0), and each side turns it into its own through
-- lua/data/<id>/scriptranges.lua (tools/gen-script-ranges.mjs: ranges of one shift, positions only). A position outside the
-- ranges is unknown and refused (nil): an unknown address is never run or joined. A row of 0 bytes is the position just before a
-- command only one side has. from_ref reads it before the ranges, so that command runs where this ROM has it; to_ref only
-- where no range holds the position. Not used between two games in one language.
local M = {}

local P = {}
P.__index = P

-- the range whose column `col` holds `v`, or nil
local function range(rows, col, v)
  for _, r in ipairs(rows) do
    if v >= r[col] and v - r[col] < r[3] then return r end
  end
end

-- the row of 0 bytes at `v` in column `col`, or nil
local function point(rows, col, v)
  for _, r in ipairs(rows) do
    if r[3] == 0 and r[col] == v then return r end
  end
end

--- This ROM's own position -> the reference's; nil when unknown.
---@param own integer
---@return integer?
function P:to_ref(own)
  if math.type(own) ~= "integer" then return nil end
  local r = range(self.rows, 2, own) or point(self.rows, 2, own)
  return r and r[1] + (own - r[2])
end

--- The reference's position -> this ROM's own; nil when unknown.
---@param ref integer
---@return integer?
function P:from_ref(ref)
  if math.type(ref) ~= "integer" then return nil end
  local r = point(self.rows, 1, ref) or range(self.rows, 1, ref)
  return r and r[2] + (ref - r[1])
end

--- A table of positions from a generated file; nil when it is not one.
---@param t table? `{ id, ref, { reference lo, own lo, bytes }, ... }`, bytes 0 for a position before a known difference
---@return table? positions with `to_ref`, `from_ref`, `id` and `ref`
function M.open(t)
  if type(t) ~= "table" or type(t.id) ~= "string" or type(t.ref) ~= "string" or not t[1] then return nil end
  return setmetatable({ rows = t, id = t.id, ref = t.ref }, P)
end

--- The running ROM's positions, or nil when this ROM has no table (then every position is unknown). The table must name the
--- record it was made for: a `data.*` require falls back to another folder's file.
---@param rec table? the ROM's record, `lib.romselect`'s current one by default
---@param load? fun(): table how the table is read, `require("data.scriptranges")` by default
---@return table?
function M.current(rec, load)
  rec = rec or (package.loaded["lib.romselect"] or {}).current
  if not rec then return nil end
  local ok, t = pcall(load or function() return require("data.scriptranges") end)
  local p = ok and M.open(t)
  return p and p.id == rec.id and p or nil
end

return M
