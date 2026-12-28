-- SPDX-License-Identifier: GPL-3.0-or-later

-- A door the partner opened on the floor this player stands on. The game draws a door like that (Silph Co.'s card key doors, a
-- barrier behind a beaten guard) in two places: the script of the player who opens it, and the map's own load script, which reads
-- the door's flag. The flag reaches this game while it is already on the map, so nothing drew it: the door stayed shut, its sign
-- said "the door is open", and a player the story took through it could not walk out. So when a write of the partner's changes
-- what the load script would draw, and no wall comes with it, the same tiles are drawn now by a script of the game's own commands.
-- A switch that moves walls about (Pokemon Mansion's statues) shuts one way as it opens another: its walls are drawn too, but only
-- once this player is clear of them and still has a way out (M.way_out). Until then the floor stays as the player sees it.
local syms = require("data.symbols")
local follow = require("lib.follow")
local loader = require("lib.loader")
local mailbox = require("lib.mailbox")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local Coop = C.Coop

local u16, u32, rom = follow.u16, follow.u32, follow.rom
local M = {}

local ON_LOAD = 1
local MAX_STEPS, MAX_TRIES = 400, 20
local ID, SOLID = 0x03FF, 0x0C00
local SCRIPT_NONE = 2 -- sGlobalScriptContextStatus (pret script.c)
M.PER_SCRIPT = (mailbox.FOLLOW_BYTES - 4) // 9 -- setmetatile is 9 bytes; special and end take 4

-- The gSpecials entry DrawWholeMapView by the first three letters of the game code (pret: data/specials.inc). A game not listed,
-- and a modified one, has none: its doors wait for the next load, as in the game.
M.REDRAW = { BPE = 0x91, BPR = 0x8E, BPG = 0x8E }

local function redraw_special()
  local rs = require("lib.romselect")
  if rs.modified then return nil end
  return M.REDRAW[((rs.current or {}).gameCode or "BPEE"):sub(1, 3)]
end

-- goto_if / call_if: what a compare left (0 less, 1 equal, 2 greater; a flag's 0 or 1) against the condition (pret:
-- src/scrcmd.c sScriptConditionTable)
local CONDITION = {
  [0] = function(r) return r == 0 end, [1] = function(r) return r == 1 end, [2] = function(r) return r == 2 end,
  [3] = function(r) return r <= 1 end, [4] = function(r) return r >= 1 end, [5] = function(r) return r ~= 1 end,
}

--- The map's load script (map header `h`), or nil.
---@param mem table
---@param h integer
---@return integer?
function M.load_script(mem, h)
  local ms = u32(mem, h + 8)
  if not rom(ms) then return nil end
  for i = 0, 15 do
    local kind = mem.read8(ms + i * 5)
    if kind == 0 then return nil end
    if kind == ON_LOAD then
      local p = u32(mem, ms + i * 5 + 1)
      return rom(p) and p or nil
    end
  end
  return nil
end

--- What the load script at `pc` draws with the story as it is now: { [x | y << 16] = metatile id and collision bits }. Nothing is
--- run or written. nil when it does anything but draw by the story's flags and vars.
---@param mem table
---@param pc integer
---@param flag fun(id: integer): integer?
---@param var fun(idx: integer): integer?
---@return table<integer, integer>?
function M.drawn(mem, pc, flag, var)
  local tiles, own, stack, result = {}, {}, {}, 0
  local function value(id) -- a temporary var counts only as this script set it: any other script uses them too
    if own[id] then return own[id] end
    if id < follow.VARS_START + 0x10 or id >= 0x8000 then return nil end
    return var(id - follow.VARS_START)
  end
  local function operand(v) if v < follow.VARS_START then return v end return value(v) end
  for _ = 1, MAX_STEPS do
    if not rom(pc) then return nil end
    local op = mem.read8(pc)
    if op == 0x02 then return tiles -- end
    elseif op == 0x03 then -- return
      pc = table.remove(stack)
      if not pc then return tiles end
    elseif op == 0x00 or op == 0x01 then pc = pc + 1
    elseif op == 0x04 then stack[#stack + 1] = pc + 5; pc = u32(mem, pc + 1) -- call
    elseif op == 0x05 then pc = u32(mem, pc + 1) -- goto
    elseif op == 0x06 or op == 0x07 then -- goto_if, call_if
      local holds = CONDITION[mem.read8(pc + 1)]
      if not holds then return nil end
      if holds(result) then
        if op == 0x07 then stack[#stack + 1] = pc + 6 end
        pc = u32(mem, pc + 2)
      else pc = pc + 6 end
    elseif op == 0x16 or op == 0x17 or op == 0x19 then -- setvar, addvar, copyvar
      local id, v = u16(mem, pc + 1), u16(mem, pc + 3)
      if op == 0x17 then
        local was = value(id)
        v = was and (was + v) & 0xFFFF
      elseif op == 0x19 then v = value(v) end
      if not v then return nil end
      own[id] = v
      pc = pc + 5
    elseif op == 0x21 or op == 0x22 then -- compare: var with value, var with var
      local a, b = value(u16(mem, pc + 1)), u16(mem, pc + 3)
      if op == 0x22 then b = value(b) end
      if not (a and b) then return nil end
      result = a < b and 0 or a == b and 1 or 2
      pc = pc + 5
    elseif op == 0x2B or op == 0x60 then -- checkflag, checktrainerflag
      local id = operand(u16(mem, pc + 1))
      result = id and flag(op == 0x60 and K.TRAINER_FLAGS_START + id or id)
      if not result then return nil end
      pc = pc + 3
    elseif op == 0x63 then pc = pc + 7 -- setobjectxyperm: where an object stands at the next load
    elseif op == 0xA2 then -- setmetatile
      local x, y, id, solid = operand(u16(mem, pc + 1)), operand(u16(mem, pc + 3)), operand(u16(mem, pc + 5)), operand(u16(mem, pc + 7))
      if not (x and y and id and solid) then return nil end
      tiles[x | y << 16] = (id & ID) | (solid ~= 0 and SOLID or 0)
      pc = pc + 9
    else return nil end
  end
  return nil
end

--- The tiles that go from `was` to `now` (M.drawn's), a tile no longer drawn going back to the map's own (`h`): a sorted list of
--- { x, y, value }. nil when a tile one could walk on would be a wall (a switch that moves walls around, a stairway's rails): that
--- waits for the next load, so nothing shuts around a player. A house or cabin door is a wall both locked and unlocked.
---@param mem table
---@param h integer map header
---@param was table<integer, integer>
---@param now table<integer, integer>
---@param walls? boolean a switch's: the walls it brings are in the list too
---@return integer[][]?
function M.opened(mem, h, was, now, walls)
  local layout = u32(mem, h)
  if not rom(layout) then return nil end
  local w, height, map = u32(mem, layout), u32(mem, layout + 4), u32(mem, layout + 12)
  if not rom(map) then return nil end
  local list = {}
  local function at(set, key)
    if set[key] then return set[key] end
    local x, y = key & 0xFFFF, key >> 16
    if x >= w or y >= height then return nil end
    return u16(mem, map + (y * w + x) * 2) & (ID | SOLID)
  end
  local keys = {}
  for key in pairs(was) do keys[key] = true end
  for key in pairs(now) do keys[key] = true end
  for key in pairs(keys) do
    local a, b = at(was, key), at(now, key)
    if not (a and b) then return nil end
    if a ~= b then
      if not walls and a & SOLID == 0 and b & SOLID ~= 0 then return nil end
      list[#list + 1] = { key & 0xFFFF, key >> 16, b }
    end
  end
  table.sort(list, function(p, q) if p[2] ~= q[2] then return p[2] < q[2] end return p[1] < q[1] end)
  return list
end

--- Of those, the ones the live map does not show yet (none in the game of the player who opened). None at all when one would be a wall
--- where the live map has a way, but for a switch's (`walls`).
---@param mem table
---@param list integer[][]
---@param walls? boolean
---@return integer[][]
---@return boolean? shuts one of them is such a wall
function M.missing(mem, list, walls)
  local out, shuts, b = {}, nil, follow.BACKUP_LAYOUT
  if not b then return out end
  local w, h, grid = u32(mem, b), u32(mem, b + 4), u32(mem, b + 8)
  for _, t in ipairs(list) do
    local x, y = t[1] + follow.MAP_OFFSET, t[2] + follow.MAP_OFFSET
    if x < w and y < h then
      local v = u16(mem, grid + (y * w + x) * 2)
      if v & SOLID == 0 and t[3] & SOLID ~= 0 then
        if not walls then return {} end
        shuts = true
      end
      if v & ID ~= t[3] & ID or (v & SOLID ~= 0) ~= (t[3] & SOLID ~= 0) then out[#out + 1] = t end
    end
  end
  return out, shuts
end

local NEAR = { { 0, 0 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

--- With the tiles of `list` drawn, is a player at x, y clear of the new walls (not on one nor a step away: a step may begin before
--- they are drawn) and able to walk to a door or stairs of this map, or to its switch?
---@param mem table
---@param h integer map header
---@param list integer[][] M.missing's
---@param x integer
---@param y integer
---@return boolean
function M.way_out(mem, h, list, x, y)
  local b, off = follow.BACKUP_LAYOUT, follow.MAP_OFFSET
  local w, height = u32(mem, b), u32(mem, b + 4)
  local mw, mh = follow.map_size(mem, h) -- the live map's border is no ground, and its bytes do not say so
  if not mw or w < mw + off or height < mh + off or w > 0x400 or height > 0x400 then return false end
  local grid, solid, out = mem.readRange(u32(mem, b + 8), w * height * 2), {}, {}
  local function at(tx, ty) return (ty + off) * w + tx + off end
  for _, t in ipairs(list) do solid[at(t[1], t[2])] = t[3] & SOLID ~= 0 end
  for _, d in ipairs(NEAR) do
    if solid[at(x + d[1], y + d[2])] then return false end
  end
  for id = 0, 0xFF do
    local d = follow.warp_by_id(mem, h, id)
    if not d then break end
    if follow.warps(follow.behavior(mem, h, d.x, d.y)) then out[at(d.x, d.y)] = true end -- not where a hole of the floor above lands
  end
  local ev = u32(mem, h + 4)
  if rom(ev) then -- struct MapEvents: objectEventCount +0, bgEventCount +3, objectEvents +4, bgEvents +0x10
    for i = 0, mem.read8(ev) - 1 do -- struct ObjectEventTemplate (24 bytes): s16 x +4, s16 y +6
      local a = u32(mem, ev + 4) + i * 24
      out[at(u16(mem, a + 4), u16(mem, a + 6))] = nil -- somebody's place: they may stand in that door
    end
    -- struct BgEvent (12 bytes): s16 x, s16 y, script +8
    for i = 0, mem.read8(ev + 3) - 1 do
      local a = u32(mem, ev + 0x10) + i * 12
      if loader.is_service(u32(mem, a + 8)) then out[at(u16(mem, a), u16(mem, a + 2) + 1)] = true end -- read from below
    end
  end
  local todo, seen = { { x, y } }, { [at(x, y)] = true }
  while #todo > 0 do
    local t = table.remove(todo)
    if out[at(t[1], t[2])] then return true end
    for i = 2, #NEAR do
      local tx, ty = t[1] + NEAR[i][1], t[2] + NEAR[i][2]
      local n = at(tx, ty)
      if tx >= 0 and ty >= 0 and tx < mw and ty < mh and not seen[n] then
        seen[n] = true
        local wall = solid[n]
        if wall == nil then wall = string.unpack("<I2", grid, n * 2 + 1) & SOLID ~= 0 end
        if not wall then todo[#todo + 1] = { tx, ty } end
      end
    end
  end
  return false
end

--- The script that draws the first of those tiles, as many as fit.
---@param list integer[][]
---@param special integer DrawWholeMapView's
---@return string
function M.script(list, special)
  local out = {}
  for i = 1, math.min(#list, M.PER_SCRIPT) do
    local t = list[i]
    out[i] = string.pack("<BI2I2I2I2", 0xA2, t[1], t[2], t[3] & ID, t[3] & SOLID ~= 0 and 1 or 0)
  end
  return table.concat(out) .. string.pack("<BI2B", 0x25, special, 0x02)
end

-- ---- in the game ---------------------------------------------------------------------------------------------------------

--- Before a story write of the partner's changes this game: what the map's load script draws with the story as it still is.
---@param id? integer the flag it writes
function Coop:_door_note(id)
  local mem, h = self.env.mem, A.gMapHeader
  if not h or not redraw_special() then return end
  local scripts, layout = u32(mem, h + 8), u32(mem, h)
  local d, switch = self.doors, id ~= nil and loader.is_switch_flag(id)
  if d and d.scripts == scripts and d.layout == layout then
    d.stood, d.switch, d.tries = nil, d.switch or switch, 0
    return
  end
  self.doors = nil
  local p = M.load_script(mem, h)
  local was = p and M.drawn(mem, p, self:_flag_reader(), self:_var_reader())
  if was then self.doors = { scripts = scripts, layout = layout, load = p, was = was, tries = 0, switch = switch } end
end

--- The command that draws a door the partner opened, once this player is free (the controls this client holds for a story scene do
--- not count: the walk to that scene goes through the door), or nil. A switch's walls also wait until they shut nobody in.
---@param pos table this player's position
---@return table?
function Coop:_door_cmd(pos)
  local d = self.doors
  if not d then return nil end
  local mem, h = self.env.mem, A.gMapHeader
  if d.scripts ~= u32(mem, h + 8) or d.layout ~= u32(mem, h) then self.doors = nil return nil end
  -- a script of ours that waits (the warp of Coop:_ls_move) is still in the bytes this one would go to
  if not self:_free_for_pair(nil, true) or mem.read8(A.sGlobalScriptContextStatus) ~= SCRIPT_NONE then return nil end
  local here = pos.x | pos.y << 16
  if d.stood == here then return nil end -- the walls would shut this player in, and nobody has moved since
  local now = M.drawn(mem, d.load, self:_flag_reader(), self:_var_reader())
  local list, shuts = now and M.opened(mem, h, d.was, now, d.switch), nil
  -- a switch pressed back while only some of its tiles were drawn: those go back too
  if list and #list == 0 and d.drew then list = M.opened(mem, h, d.drew, now, true) end
  if list then list, shuts = M.missing(mem, list, d.switch) end
  if not list or #list == 0 or d.tries >= MAX_TRIES then self.doors = nil return nil end
  if shuts and not M.way_out(mem, h, list, pos.x, pos.y) then
    if not d.waits then self.env.log("the partner moved this map's walls: they wait until this player is clear of them") end
    d.stood, d.waits = here, true
    return nil
  end
  if d.tries == 0 then
    self.env.log(string.format("the partner %s: %d tiles drawn", d.switch and "moved this map's walls" or "opened a way on this map", #list))
  end
  d.tries = d.tries + 1
  if d.switch and not d.drew then d.drew = now end -- the other of the two floors a switch goes between
  local at = mailbox.ADDR + mailbox.OFF.FOLLOW
  local bytes = M.script(list, redraw_special())
  for i = 1, #bytes do mem.write8(at + i - 1, bytes:byte(i)) end
  self:_hold_controls(true) -- the stub starts a script only over free controls; what holds them takes them again after it
  return { cmd = mailbox.CMD.SCENE, go = at }
end

return M
