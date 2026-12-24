-- SPDX-License-Identifier: GPL-3.0-or-later

-- Where the partner is, for the story invitation and the partner indicator. Everything is read at
-- runtime from the player's own ROM: the map headers (gMapGroups), the map connections and the region map's sections
-- (gRegionMapEntries: where each section sits on the region map and its name). pret is reference only: the two addresses are
-- the ROM's own data (lib/names.lua), with pret's names.
local N = require("lib.names")
local trade = require("lib.trade")
local K = require("data.symbols").const
local SA = require("data.symbols").addr

local M = {}
M.MAP_GROUPS = N("gMapGroups")     -- gMapGroups: 34 pointers to the groups' lists of MapHeader pointers
-- The group count: the data's own (MAP_GROUP_COUNT), else the count the generated tweaks measured at gMapGroups (the FireRed
-- family has 43 groups, groups 34-42 were invisible to follow.header and the invitation), else Emerald's 34
local has_tw, TW = pcall(require, "data.tweaks")
local tw_groups = has_tw and ((TW.rnd and TW.rnd.groups) or (TW.guide and TW.guide.groups)) or nil
M.GROUPS = K.MAP_GROUP_COUNT or tw_groups or 34
-- a hack that keys its group words (CFRU hacks XOR each with a key and have 57 groups: the
-- MAP_GROUPS_KEY and MAP_GROUP_COUNT constants); 0 elsewhere. The lists of MapHeader pointers are plain
M.GROUPS_KEY = K.MAP_GROUPS_KEY or 0
--- The list of MapHeader pointers of group g (r32: a 32-bit reader)
---@param r32 fun(addr:integer):integer 32-bit reader
---@param g integer map group
---@return integer address
function M.group_list(r32, g) return r32(M.MAP_GROUPS + g * 4) ~ M.GROUPS_KEY end
M.REGION_ENTRIES = N("gRegionMapEntries") -- gRegionMapEntries: { u8 x, y, width, height; const u8 *name }, one per section
M.MAP_NAMES, M.NAMES_FIRST, M.NAMES_N = SA.sMapNames, K.MAP_NAMES_FIRST or 0, K.MAP_NAMES_N or 0
M.MAPSEC_NONE = 0xD5          -- the number of sections (MAPSEC_NONE and above are not on the region map)
M.ESCAPE_WARP = 0x24          -- SaveBlock1.escapeWarp: { s8 group, s8 map, s8 warpId, pad, s16 x, s16 y }
-- the GBA view around the player: 15 x 10 tiles, the player in column 7 and row 4
M.VIEW_X, M.VIEW_UP, M.VIEW_DOWN = 7, 4, 5
-- map types (MapHeader +0x17) that are outdoors: town, city, route, underwater, ocean route. Indoor and secret base maps take the
-- zone of the outdoor map they belong to; any other non-outdoor map (a cave) keeps its own zone but is placed at its entrance.
local OUTDOOR = { [1] = true, [2] = true, [3] = true, [5] = true, [6] = true }
local INDOOR = { [8] = true, [9] = true }

local function rom(p) return p >= 0x08000000 and p < 0x0A000000 end
local function s16(v) return v >= 0x8000 and v - 0x10000 or v end

local Geo = {}
Geo.__index = Geo

--- Creates a geography reader over a memory reader.
---@param mem table memory reader
---@return table geo
function M.new(mem) return setmetatable({ mem = mem, maps = {}, names = {} }, Geo) end

--- { sec, type, w, h, conns = { { dir, off, group, map } } } of map (group, map), or false when the ROM has no such map. Cached: the
--- ROM does not change.
---@param g integer
---@param m integer
---@return table|false info
function Geo:map(g, m)
  if math.type(g) ~= "integer" or math.type(m) ~= "integer" or g < 0 or g >= M.GROUPS or m < 0 or m > 255 then return false end
  local key = g * 256 + m
  local c = self.maps[key]
  if c ~= nil then return c end
  local r8, r = self.mem.read8, self.mem.read32
  local list = M.group_list(r, g)
  local h = rom(list) and r(list + m * 4)
  local lay = h and rom(h) and r(h)
  c = false
  if lay and rom(lay) then
    local w, hh = r(lay), r(lay + 4)
    if w > 0 and w < 0x400 and hh > 0 and hh < 0x400 then
      c = { sec = r8(h + 0x14), type = r8(h + 0x17), w = w, h = hh, conns = {} }
      local cs = r(h + 12)
      if rom(cs) and rom(r(cs + 4)) then
        local base = r(cs + 4)
        for i = 0, math.min(r(cs), 16) - 1 do -- struct MapConnection: 12 bytes; direction +0, offset (s32) +4, group +8, map +9
          local a = base + i * 12
          local off = r(a + 4)
          if off >= 0x80000000 then off = off - 0x100000000 end
          c.conns[#c.conns + 1] = { dir = r8(a), off = off, group = r8(a + 8), map = r8(a + 9) }
        end
      end
    end
  end
  self.maps[key] = c
  return c
end

--- The section's region map entry { x, y, w, h, name } (name in title case, "Route 103"), or nil
---@param sec integer
---@return table? entry
function Geo:section(sec)
  if math.type(sec) ~= "integer" or sec < 0 then return nil end
  local e = self.names[sec]
  if e then return e end
  local m = self.mem
  if not M.REGION_ENTRIES then -- the FireRed family: the name only, at (0,0) as the sections the region map does not show
    local i = sec - M.NAMES_FIRST
    if not M.MAP_NAMES or i < 0 or i >= M.NAMES_N then return nil end
    local p = m.read32(M.MAP_NAMES + i * 4)
    e = { x = 0, y = 0, w = 0, h = 0, name = rom(p) and M.title(trade.untext(m.readRange(p, 24))) or "" }
    self.names[sec] = e
    return e
  end
  if sec >= M.MAPSEC_NONE then return nil end
  local a = M.REGION_ENTRIES + sec * 8
  local p = m.read32(a + 4)
  e = { x = m.read8(a), y = m.read8(a + 1), w = m.read8(a + 2), h = m.read8(a + 3),
    name = rom(p) and M.title(trade.untext(m.readRange(p, 24))) or "" }
  self.names[sec] = e
  return e
end

function M.title(s)
  s = s:gsub("^%s+", ""):gsub("%s+$", ""):lower():gsub("\195([\128-\158])", function(c) if c ~= "\151" then return "\195" .. string.char(c:byte() + 32) end end)
  local function up(sep, c) return c ~= "\183" and sep .. "\195" .. string.char(c:byte() - 32) or nil end
  s = s:gsub("^()\195([\160-\190])", function(_, c) return up("", c) end):gsub("([%s%.%-&])\195([\160-\190])", up)
  return (s:gsub("^%l", string.upper):gsub("([%s%.%-&])(%l)", function(a, b) return a .. b:upper() end))
end

--- The outdoor place a position on a non-outdoor map belongs to: the escape warp of this game's save (the door the player went
--- in by, or the entrance of a cave), as { group, map, x, y }; nil on an outdoor map or when the warp is not an outdoor map.
---@param pos table { group, map, x, y }
---@param sb1 integer? SaveBlock1 address
---@return table? anchor
function Geo:anchor(pos, sb1)
  local here = self:map(pos.group, pos.map)
  if not here or OUTDOOR[here.type] or not sb1 then return nil end
  local m, w = self.mem, sb1 + M.ESCAPE_WARP
  local a = { group = m.read8(w), map = m.read8(w + 1), x = s16(m.read16(w + 4)), y = s16(m.read16(w + 6)) }
  -- a new game has none yet (all zero until the first warp outdoors sets it): 0:0 would read as Petalburg City
  if a.group == 0 and a.map == 0 and a.x == 0 and a.y == 0 then return nil end
  local o = self:map(a.group, a.map)
  return o and OUTDOOR[o.type] and a or nil
end

--- The zone name of a position (with its anchor, if any): an indoor map's is the outdoor map's; "" when unknown
---@param pos table
---@param anchor table?
---@return string name
function Geo:zone(pos, anchor)
  local here = self:map(pos.group, pos.map)
  local sec = here and here.sec
  if anchor and (not here or INDOOR[here.type] or not self:section(sec)) then
    local o = self:map(anchor.group, anchor.map)
    sec = o and o.sec
  end
  local e = self:section(sec)
  return e and e.name or ""
end

--- The tile offset from a to b when b is on a's map or on a map connected to it (as the game lays them side by side), else nil
---@param a table
---@param b table
---@return integer? dx
---@return integer? dy
function Geo:rel(a, b)
  if a.group == b.group and a.map == b.map then return b.x - a.x, b.y - a.y end
  local ma = self:map(a.group, a.map)
  for _, c in ipairs(ma and ma.conns or {}) do
    if c.group == b.group and c.map == b.map then
      local mb = self:map(b.group, b.map)
      if not mb then return nil end
      if c.dir == 1 then return b.x + c.off - a.x, b.y + ma.h - a.y end -- south
      if c.dir == 2 then return b.x + c.off - a.x, b.y - mb.h - a.y end -- north
      if c.dir == 3 then return b.x - mb.w - a.x, b.y + c.off - a.y end -- west
      if c.dir == 4 then return b.x + ma.w - a.x, b.y + c.off - a.y end -- east
    end
  end
  return nil
end

--- Where a position is on the region map (x, y in region map tiles, fractional), or nil: its section's rectangle with the position
--- scaled into it, as the game places the player's cursor on its own region map.
---@param p table
---@return number? x
---@return number? y
function Geo:point(p)
  local mp = self:map(p.group, p.map)
  local e = mp and self:section(mp.sec)
  if not e or (e.x == 0 and e.y == 0) then return nil end -- the sections the region map does not show sit at (0,0)
  local x, y = math.max(0, math.min(p.x, mp.w - 1)), math.max(0, math.min(p.y, mp.h - 1))
  return e.x + (x + 0.5) * e.w / mp.w, e.y + (y + 0.5) * e.h / mp.h
end

--- One of 16 directions, 0 = up (north) and clockwise, from a vector in screen axes (y down); nil for no direction
---@param dx number
---@param dy number
---@return integer? dir
function M.dir16(dx, dy)
  if math.abs(dx) < 1e-9 and math.abs(dy) < 1e-9 then return nil end
  return math.floor(math.atan(dx, -dy) / (math.pi / 8) + 0.5) % 16
end

--- What the indicator needs: { seen (the partner is in this player's GBA view), dir (0-15 or nil), zone }.
--- me, partner: { group, map, x, y }; their anchors (nil on an outdoor map). Same map or a connected one: the tile offset. Else
--- the outdoor places they belong to, by tiles when those meet, otherwise on the region map.
---@param me table
---@param my_anchor table?
---@param partner table
---@param their_anchor table?
---@return table hint
function Geo:hint(me, my_anchor, partner, their_anchor)
  local dx, dy = self:rel(me, partner)
  local seen = dx ~= nil and math.abs(dx) <= M.VIEW_X and dy >= -M.VIEW_UP and dy <= M.VIEW_DOWN
  if not dx then
    local a, b = my_anchor or me, their_anchor or partner
    dx, dy = self:rel(a, b)
    if not dx then
      local ax, ay = self:point(a)
      local bx, by = self:point(b)
      if ax and bx then dx, dy = bx - ax, by - ay end
    end
  end
  return { seen = seen, dir = dx and M.dir16(dx, dy) or nil, zone = self:zone(partner, their_anchor) }
end

return M
