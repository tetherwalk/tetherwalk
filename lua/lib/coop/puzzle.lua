-- SPDX-License-Identifier: GPL-3.0-or-later

-- A floor switch and the like: a script that only moves the pieces of its own map. It is no story moment: nobody is stopped on
-- it for the partner, it is no shared scene, and what it writes is each player's own, like the pieces on their own screen (a
-- shared "this switch is pressed" with unshared barriers can shut a player in). Proven from the script's bytes and the map's
-- doors: a script that cannot be read whole, or writes anything that outlives the map, stays a story moment.
local follow = require("lib.follow")
local invite = require("lib.invite")
local loader = require("lib.loader")
local policy = require("lib.flagpolicy")

local u16, u32, rom = follow.u16, follow.u32, follow.rom
local M = {}

-- The only commands a puzzle script may hold, with their lengths (pret: asm/macros/event.inc): end, return, call, goto,
-- goto_if, call_if, the var commands, compare, special, delay, the flag commands, sounds, lock, release, setmetatile
local LEN = {
  [0x00] = 1, [0x01] = 1, [0x02] = 1, [0x03] = 1, [0x04] = 5, [0x05] = 5, [0x06] = 6, [0x07] = 6,
  [0x16] = 5, [0x17] = 5, [0x18] = 5, [0x19] = 5, [0x1A] = 5, [0x21] = 5, [0x22] = 5, [0x25] = 3,
  [0x28] = 3, [0x29] = 3, [0x2A] = 3, [0x2B] = 3, [0x2F] = 3, [0x30] = 1,
  [0x69] = 1, [0x6A] = 1, [0x6B] = 1, [0x6C] = 1, [0xA2] = 9,
}
local MAX_STEPS = 200
local ON_TRANSITION = 3

-- gSpecials entries that only draw the map, by the first three letters of the game code (pret: data/specials.inc; Emerald's are
-- the Mauville gym's two and DrawWholeMapView). A game not listed, and a modified one, has none.
M.DRAW = { BPE = { [0x8E] = true, [0x8F] = true, [0x91] = true } }

local function draw_specials()
  local rs = require("lib.romselect")
  if rs.modified then return {} end
  return M.DRAW[((rs.current or {}).gameCode or "BPEE"):sub(1, 3)] or {}
end

--- Every branch of the script at p. nil when it does anything but move the map's pieces; else what it leaves in the save:
--- { flags = { [id] = true }, vars = { [id] = true } } (temporary and special ones left out).
---@param mem table
---@param p integer script address
---@param draw table special ids that only draw the map
---@return table?
function M.read(mem, p, draw)
  local todo, seen, steps, moves = { p }, {}, 0, false
  local out = { flags = {}, vars = {} }
  while #todo > 0 do
    local pc = table.remove(todo)
    while pc and not seen[pc] do
      if not rom(pc) or steps >= MAX_STEPS then return nil end
      seen[pc], steps = true, steps + 1
      local op = mem.read8(pc)
      local len = LEN[op]
      if not len then return nil end
      local next_pc = pc + len
      if op == 0x02 or op == 0x03 then
        next_pc = nil
      elseif op == 0x05 then
        next_pc = u32(mem, pc + 1)
      elseif op == 0x04 then
        todo[#todo + 1] = u32(mem, pc + 1)
      elseif op == 0x06 or op == 0x07 then
        todo[#todo + 1] = u32(mem, pc + 2)
      elseif op >= 0x16 and op <= 0x1A then
        local v = u16(mem, pc + 1)
        if v < follow.VARS_START then return nil end
        if v >= follow.VARS_START + 0x10 and v < 0x8000 then out.vars[v] = true end
      elseif op == 0x29 or op == 0x2A then
        local f = u16(mem, pc + 1)
        if f >= 0x20 and f < 0x4000 then out.flags[f] = true end
      elseif op == 0x25 then
        if not draw[u16(mem, pc + 1)] then return nil end
        moves = true
      elseif op == 0xA2 then
        moves = true
      end
      pc = next_pc
    end
  end
  return moves and out or nil
end

-- What the arrival script of map header h writes before it can decide anything: the run of setflag, clearflag and setvar it
-- starts with
local function reset_on_arrival(mem, h)
  local flags, vars = {}, {}
  local ms = u32(mem, h + 8)
  if not rom(ms) then return flags, vars end
  local pc
  for i = 0, 15 do
    local kind = mem.read8(ms + i * 5)
    if kind == 0 then break end
    if kind == ON_TRANSITION then pc = u32(mem, ms + i * 5 + 1) break end
  end
  for _ = 1, 32 do
    if not (pc and rom(pc)) then break end
    local op = mem.read8(pc)
    if op == 0x29 or op == 0x2A then flags[u16(mem, pc + 1)] = true
    elseif op == 0x16 then vars[u16(mem, pc + 1)] = true
    else break end
    pc = pc + LEN[op]
  end
  return flags, vars
end

--- True when nothing of `w` (M.read) outlives map (g, m): no edge leads out of it, and every door out leads to a map whose
--- arrival script writes all of it anew (every way back in is through those doors).
function M.left_clean(mem, h, g, m, w)
  if not (next(w.flags) or next(w.vars)) then return true end
  local edges = u32(mem, h + 12)
  if rom(edges) and u32(mem, edges) > 0 then return false end
  local ev = u32(mem, h + 4)
  if not rom(ev) then return false end
  local list, out = u32(mem, ev + 8), false
  if not rom(list) then return false end
  for i = 0, mem.read8(ev + 1) - 1 do
    local dm, dg = mem.read8(list + i * 8 + 6), mem.read8(list + i * 8 + 7)
    if dm == follow.DYNAMIC and dg == follow.DYNAMIC then return false end
    if dg ~= g or dm ~= m then
      local to = follow.header(mem, dg, dm)
      if not to then return false end
      local flags, vars = reset_on_arrival(mem, to)
      for id in pairs(w.flags) do if not flags[id] then return false end end
      for id in pairs(w.vars) do if not vars[id] then return false end end
      out = true
    end
  end
  return out
end

-- The scripts a map's trigger tiles, signs and people run
local function scripts_of(mem, h)
  local list, ev = {}, u32(mem, h + 4)
  if not rom(ev) then return list end
  local function each(count, at, size, off, keep)
    local base = u32(mem, ev + at)
    if not rom(base) then return end
    for i = 0, mem.read8(ev + count) - 1 do
      local a = base + i * size
      if not keep or keep(a) then
        local p = u32(mem, a + off)
        if rom(p) then list[#list + 1] = p end
      end
    end
  end
  each(2, 12, 16, 12)
  each(3, 16, 12, 8, function(a) return mem.read8(a + 5) <= 4 end)
  each(0, 4, 24, 16)
  return list
end

--- All maps: { scripts = { [address] = true }, at = { [address] = "group.map" }, flags = { [id] = true }, vars = { [id] = true } }.
--- A script on several maps counts only when it is clean on each.
---@param mem table
---@param draw table?
function M.scan(mem, draw)
  draw = draw or draw_specials()
  local function r32(a) return u32(mem, a) end
  local found, refused, read, on = {}, {}, {}, {}
  for g = 0, invite.GROUPS - 1 do
    local list = invite.group_list(r32, g)
    -- the groups' lists lie back to back, the last one before gMapGroups itself
    local after = g + 1 < invite.GROUPS and invite.group_list(r32, g + 1) or invite.MAP_GROUPS
    local count = (rom(list) and after > list) and (after - list) // 4 or 0
    for m = 0, count <= 256 and count - 1 or -1 do
      local h = r32(list + m * 4)
      if rom(h) then
        for _, p in ipairs(scripts_of(mem, h)) do
          if read[p] == nil then read[p] = M.read(mem, p, draw) or false end
          if read[p] then
            if M.left_clean(mem, h, g, m, read[p]) then
              local key = g .. "." .. m
              found[p] = found[p] or key
              on[p] = on[p] or {}
              on[p][key] = true
            else refused[p] = true end
          end
        end
      end
    end
  end
  -- maps: the pieces' values of each map with a puzzle, what a player placed there by us takes from the partner
  local out = { scripts = {}, at = {}, flags = {}, vars = {}, maps = {} }
  for p, where in pairs(found) do
    if not refused[p] then
      out.scripts[p], out.at[p] = true, where
      for id in pairs(read[p].flags) do out.flags[id] = true end
      for id in pairs(read[p].vars) do out.vars[id - follow.VARS_START] = true end
      for key in pairs(on[p]) do
        local mp = out.maps[key] or { flags = {}, vars = {} }
        out.maps[key] = mp
        for id in pairs(read[p].flags) do mp.flags[id] = true end
        for id in pairs(read[p].vars) do mp.vars[id - follow.VARS_START] = true end
      end
    end
  end
  return out
end

--- Once per game: tells the stub's table (loader) and the live sync (flagpolicy) what the scan found
function M.apply(mem)
  if M.done == mem then return end
  local out = M.scan(mem)
  M.done = mem
  loader.puzzles = out.scripts
  policy.puzzle_flags, policy.puzzle_vars, policy.puzzle_maps = out.flags, out.vars, out.maps
end

-- ---- the partner's pieces ------------------------------------------------------------------------------------------------
-- What a puzzle writes is each player's own, but it still travels: it is kept aside (per seat) and written only when we put
-- this player where the partner is, so nobody stands behind pieces that partner does not have too.

local function is_int(v) return math.type(v) == "integer" end

--- Keeps the pieces' values a partner's message carries: a live write ("flags") or their story snapshot ("state").
---@param their table { f = { [flag id] = 0|1 }, v = { [var index] = value } }, filled
---@param msg table
function M.note(their, msg)
  if msg.t == "flags" then
    for _, c in ipairs(type(msg.f) == "table" and msg.f or {}) do
      if type(c) == "table" and policy.puzzle_flags[c[1]] and (c[2] == 0 or c[2] == 1) then their.f[c[1]] = c[2] end
    end
    for _, c in ipairs(type(msg.v) == "table" and msg.v or {}) do
      if type(c) == "table" and policy.puzzle_vars[c[1]] and is_int(c[2]) and c[2] >= 0 and c[2] <= 0xFFFF then their.v[c[1]] = c[2] end
    end
    return
  end
  their.live = msg.pz == 1
  local function byte(s, i) return type(s) == "string" and tonumber(s:sub(i * 2 + 1, i * 2 + 2), 16) or nil end
  for id in pairs(policy.puzzle_flags) do
    local b = byte(msg.flags, id // 8)
    if b then their.f[id] = (b >> (id % 8)) & 1 end
  end
  for idx in pairs(policy.puzzle_vars) do
    local lo, hi = byte(msg.vars, idx * 2), byte(msg.vars, idx * 2 + 1)
    if lo and hi then their.v[idx] = lo | (hi << 8) end
  end
end

--- The script commands that give this game the partner's pieces of map `key` ("group.map"), to run before that map is loaded.
--- "" when the map has none or both games have the same; nil when the partner's are not known. In "individual" an older build
--- sends no changes, so what its snapshot told may be old: not known either.
---@param their table? as M.note fills it
---@param key string
---@param flag fun(id: integer): integer? this game's
---@param var fun(idx: integer): integer? this game's
---@return string?
function M.take(their, key, flag, var)
  local mp = (policy.puzzle_maps or {})[key]
  if not mp then return "" end
  if policy.individual and not (their and their.live) then return nil end
  local out = {}
  for id in pairs(mp.flags) do
    local v = their and their.f[id]
    if not v then return nil end
    if v ~= flag(id) then out[#out + 1] = string.pack("<BI2", v == 1 and 0x29 or 0x2A, id) end -- setflag, clearflag
  end
  for idx in pairs(mp.vars) do
    local v = their and their.v[idx]
    if not v then return nil end
    if v ~= var(idx) then out[#out + 1] = string.pack("<BI2I2", 0x16, follow.VARS_START + idx, v) end -- setvar
  end
  return table.concat(out)
end

--- Whether map `key` holds pieces of each player's own
function M.on(key) return (policy.puzzle_maps or {})[key] ~= nil end

return M
