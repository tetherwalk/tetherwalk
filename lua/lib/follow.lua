-- SPDX-License-Identifier: GPL-3.0-or-later

-- Story moments ahead of the player: which warp leads to a map whose arrival starts a story scene,
-- which trigger tile or NPC starts one. Everything is read at runtime from the player's own ROM and save, the way the engine
-- reads it (pret, reference only: MapHeaderCheckScriptTable, GetCoordEventScriptAtPosition, SetPlayerCoordsFromWarp). Its one address (gBackupMapLayout) is asked by name (lib/names.lua).
-- Map script tables are not aligned in the ROM, so every multi-byte value is read byte by byte.
local N = require("lib.names")
local K = require("data.symbols").const
local invite = require("lib.invite")
local policy = require("lib.flagpolicy")

local M = {}
M.ON_FRAME = 2          -- MAP_SCRIPT_ON_FRAME_TABLE
M.DYNAMIC = 127         -- MAP_GROUP(DYNAMIC) / MAP_NUM(DYNAMIC): the warp goes where SaveBlock1.dynamicWarp says
M.SB1_DYNAMIC = 0x14    -- SaveBlock1.dynamicWarp: { s8 group, s8 map, s8 warpId, pad, s16 x, s16 y }
M.SB1_ESCAPE = 0x24     -- SaveBlock1.escapeWarp, the same layout
M.VARS_START = 0x4000
M.MAP_OFFSET = 7
-- game dir (1 south, 2 north, 3 west, 4 east) -> tile step and GBA key
M.STEP = { { 0, 1 }, { 0, -1 }, { -1, 0 }, { 1, 0 } }
M.KEY = { 128, 64, 32, 16 } -- DOWN, UP, LEFT, RIGHT
M.KEY_A = 1
-- gBackupMapLayout { s32 width, s32 height, u16 *map }: the live map grid, MAP_OFFSET tiles of border on each side (measured:
-- Littleroot Town 20 x 20 is 35 x 34 there)
M.BACKUP_LAYOUT = N("gBackupMapLayout")
-- The end of the story: a script that runs `special GameClear` (the Hall of Fame's) writes the shared story whatever flags it sets
-- (on some hacks the Hall of Fame script sets none the table shares). The special is found in gSpecials by function.
local GAME_CLEAR, SPECIALS = N("GameClear"), N("gSpecials")
-- MB_EAST/WEST/NORTH/SOUTH_ARROW_WARP -> the game dir that takes the player through (measured: the truck's exit is 0x62, a
-- house door 0x69). An arrow warp fires while standing on it; a door fires when stepping into it.
M.ARROW = { [0x62] = 4, [0x63] = 3, [0x64] = 2, [0x65] = 1 }

--- Does a tile of metatile behavior `b` take whoever steps on it (or out over it) through its warp event? pret
--- metatile_behaviors.h, the same ids in both games: doors, ladders, arrow mats, holes, pads and stairs. A warp event on any other
--- tile is only where another map's warp ends.
---@param b integer? M.behavior's
---@return boolean
function M.warps(b) return b ~= nil and b >= 0x60 and b <= 0x6F end

local function rom(p) return p >= 0x08000000 and p < 0x0A000000 end
-- one read where the address is aligned (a read is a script call that allocates), byte by byte where it is not
local function u16(m, a)
  if a & 1 == 0 and m.read16 then return m.read16(a) end
  return m.read8(a) | (m.read8(a + 1) << 8)
end
local function u32(m, a)
  if a & 3 == 0 and m.read32 then return m.read32(a) end
  return u16(m, a) | (u16(m, a + 2) << 16)
end
local function s16(v) return v >= 0x8000 and v - 0x10000 or v end
M.u16, M.u32, M.rom = u16, u32, rom

-- VarGet: an id under 0x4000 is a literal; a save var is read through var(idx); special vars (0x8000+) are not followed (nil)
local function var_get(id, var)
  if id < M.VARS_START then return id end
  if id < 0x8000 then return var(id - M.VARS_START) end
  return nil
end

-- The current map's events (gMapHeader.events), or nil
local function events(mem, map_header)
  if not map_header then return nil end -- M.header's nil (a group past invite.GROUPS: Radical Red's map 40.0)
  local ev = u32(mem, map_header + 4)
  return rom(ev) and ev or nil
end

--- The MapHeader address of map (g, m), or nil
---@param mem table memory reader
---@param g integer map group
---@param m integer map number
---@return integer? address
function M.header(mem, g, m)
  if g < 0 or g >= invite.GROUPS or m < 0 or m > 255 then return nil end
  local list = invite.group_list(function(a) return u32(mem, a) end, g)
  if not rom(list) then return nil end
  local h = u32(mem, list + m * 4)
  return rom(h) and h or nil
end

-- A script that only sets or clears flags and sets variables, then ends: nothing on screen, nothing to share as a scene.
-- Holding it for the partner runs it after the step that entered the map has landed, so a trigger under that step is skipped
-- (Emerald's Route 101: Birch's rescue).
local QUIET_OPS = { [0x16] = 5, [0x29] = 3, [0x2A] = 3 } -- setvar, setflag, clearflag: opcode -> bytes
function M.silent(mem, p)
  if not rom(p) then return false end
  for _ = 1, 8 do
    local op = mem.read8(p)
    if op == 0x02 then return true end -- end
    if not QUIET_OPS[op] then return false end
    p = p + QUIET_OPS[op]
  end
  return false
end

--- The story scene a map starts on arrival: the first entry of its ON_FRAME table whose condition holds (the engine runs only
--- the first), when that entry's var is a story var (shared, lib/flagpolicy.lua) or, with flag(id) given, when its script writes
--- the shared story now (a scene on a temp var, cleared on every load: the Hall of Fame's, the Champion's room). nil when nothing
--- fires or what fires is not story. A scene on a per-player state (policy.own_var: a contest's) is that player's own, never
--- story, and so is nothing a silent script (M.silent) does. var(idx) reads the save var idx.
---@param mem table memory reader
---@param h integer? MapHeader address
---@param var fun(idx:integer):integer reads a save var
---@param flag (fun(id:integer):boolean)?
---@return integer? script
function M.on_frame(mem, h, var, flag)
  if not h then return nil end
  local ms = u32(mem, h + 8)
  if not rom(ms) then return nil end
  for i = 0, 15 do
    local t = mem.read8(ms + i * 5)
    if t == 0 then return nil end
    if t == M.ON_FRAME then
      local tab = u32(mem, ms + i * 5 + 1)
      if not rom(tab) then return nil end
      for j = 0, 31 do
        local a = tab + j * 8
        local v = u16(mem, a)
        if v == 0 then return nil end
        local cur = var_get(v, var)
        if cur ~= nil and cur == var_get(u16(mem, a + 2), var) then
          local p = u32(mem, a + 4)
          if policy.own_var(v) then return nil end
          if v >= M.VARS_START and v < 0x8000 and policy.base_var(v - M.VARS_START) then
            if M.silent(mem, p) then return nil end
            return p
          end
          return (flag and rom(p) and M.story_write(mem, p, var, flag)) and p or nil
        end
      end
      return nil
    end
  end
  return nil
end


--- The warp event at (x, y) of the current map: its destination { g, m, w, x, y } (a dynamic warp is resolved through the
--- save's dynamicWarp, as the engine does), or nil. sb1: SaveBlock1's address.
---@param mem table memory reader
---@param map_header integer
---@param x integer
---@param y integer
---@param sb1 integer SaveBlock1 address
---@return table? dest
function M.warp_at(mem, map_header, x, y, sb1)
  local ev = events(mem, map_header)
  if not ev then return nil end
  local base = u32(mem, ev + 8)
  for i = 0, mem.read8(ev + 1) - 1 do -- struct WarpEvent: s16 x, s16 y, u8 elevation, u8 warpId, u8 mapNum, u8 mapGroup
    local a = base + i * 8
    if s16(u16(mem, a)) == x and s16(u16(mem, a + 2)) == y then
      local d = { g = mem.read8(a + 7), m = mem.read8(a + 6), w = mem.read8(a + 5), x = 0, y = 0 }
      if d.m == M.DYNAMIC then
        if not sb1 then return nil end
        local b = sb1 + M.SB1_DYNAMIC
        d = { g = mem.read8(b), m = mem.read8(b + 1), w = mem.read8(b + 2), x = s16(u16(mem, b + 4)), y = s16(u16(mem, b + 6)) }
        if d.w ~= 0xFF then d.x, d.y = 0, 0 end
      end
      return d
    end
  end
  return nil
end

--- Warp `id` of this map as the ROM has it (a dynamic one stays 127:127): its tile and the map it names
---@param mem table memory reader
---@param map_header integer
---@param id integer warp id, from 0
---@return table? { x, y, g, m }
function M.warp_by_id(mem, map_header, id)
  local ev = events(mem, map_header)
  if not ev or not id or id < 0 or id >= mem.read8(ev + 1) then return nil end
  local a = u32(mem, ev + 8) + id * 8
  return { x = s16(u16(mem, a)), y = s16(u16(mem, a + 2)), g = mem.read8(a + 7), m = mem.read8(a + 6) }
end

--- Whether map (g, m) is a lift: a door of it leads back where SaveBlock1.dynamicWarp says, and that map has a door into it.
--- A lift's floor script only rewrites dynamicWarp (pret, reference only: setdynamicwarp), with both players in the same car.
---@param mem table memory reader
---@param g integer
---@param m integer
---@param sb1 integer SaveBlock1 address
---@param dg integer? the map group of a floor to try instead of the dynamicWarp of now (another player's pick)
---@param dm integer? its map number
---@return boolean
function M.is_lift(mem, g, m, sb1, dg, dm)
  local b = sb1 + M.SB1_DYNAMIC
  local back = M.header(mem, dg or mem.read8(b), dm or mem.read8(b + 1))
  local function leads(h, to_g, to_m) -- h has a warp event to (to_g, to_m)
    local ev = events(mem, h)
    local base = ev and u32(mem, ev + 8)
    for i = 0, (ev and mem.read8(ev + 1) or 0) - 1 do
      local a = base + i * 8
      if mem.read8(a + 6) == to_m and (to_m == M.DYNAMIC or mem.read8(a + 7) == to_g) then return true end
    end
    return false
  end
  return back ~= nil and leads(M.header(mem, g, m), nil, M.DYNAMIC) and leads(back, g, m)
end

-- ---- what a script would change in the shared story (lock-step) -----------------------------
-- A small reader of the engine's script bytecode: it follows the script from p the way the engine would with this save's
-- vars and flags (a condition it cannot know, a menu answer or the player's gender, takes both ways) and answers whether some
-- way writes a shared (synced) var or flag to a new value. A command it does not know ends that way (not story).
-- Command lengths: pret's asm/macros/event.inc (reference only), BPEE.
local LEN = {
  [0x00] = 1, [0x01] = 1, [0x09] = 2, [0x0A] = 3, [0x0B] = 3, [0x0E] = 2, [0x0F] = 6, [0x10] = 3, [0x11] = 6,
  [0x12] = 6, [0x13] = 6, [0x14] = 3, [0x15] = 9, [0x1B] = 3, [0x1C] = 3, [0x1D] = 6, [0x1E] = 6, [0x1F] = 6,
  [0x20] = 9, [0x23] = 5, [0x25] = 3, [0x27] = 1, [0x28] = 3, [0x2C] = 5, [0x2D] = 1, [0x2E] = 1, [0x2F] = 3,
  [0x30] = 1, [0x31] = 3, [0x32] = 1, [0x33] = 4, [0x34] = 3, [0x35] = 1, [0x36] = 3, [0x37] = 2, [0x38] = 2,
  [0x39] = 8, [0x3A] = 8, [0x3B] = 8, [0x3C] = 3, [0x3D] = 8, [0x3E] = 8, [0x3F] = 8, [0x40] = 8, [0x41] = 8,
  [0x42] = 5, [0x43] = 1, [0x44] = 5, [0x45] = 5, [0x46] = 5, [0x47] = 5, [0x48] = 3, [0x49] = 5, [0x4A] = 5,
  [0x4B] = 3, [0x4C] = 3, [0x4D] = 3, [0x4E] = 3, [0x4F] = 7, [0x50] = 9, [0x51] = 3, [0x52] = 5, [0x53] = 3,
  [0x54] = 5, [0x55] = 3, [0x56] = 5, [0x57] = 7, [0x58] = 5, [0x59] = 5, [0x5A] = 1, [0x5B] = 4, [0x5D] = 1,
  [0x60] = 3, [0x61] = 3, [0x62] = 3, [0x63] = 7, [0x64] = 3, [0x65] = 4, [0x66] = 1, [0x67] = 5, [0x68] = 1,
  [0x69] = 1, [0x6A] = 1, [0x6B] = 1, [0x6C] = 1, [0x6D] = 1, [0x6E] = 3, [0x6F] = 5, [0x70] = 6, [0x71] = 6,
  [0x72] = 1, [0x73] = 5, [0x74] = 5, [0x75] = 5, [0x76] = 1, [0x7A] = 3, [0x7C] = 3, [0x7D] = 4, [0x7E] = 2,
  [0x7F] = 4, [0x80] = 4, [0x81] = 4, [0x82] = 4, [0x83] = 4, [0x84] = 4, [0x85] = 6, [0x8F] = 3, [0x90] = 6,
  [0x91] = 6, [0x92] = 6, [0x93] = 4, [0x94] = 1, [0x95] = 4, [0x97] = 2, [0x98] = 3, [0x9C] = 3, [0x9D] = 4,
  [0x9E] = 3, [0x9F] = 3, [0xA0] = 1, [0xA1] = 5, [0xA2] = 9, [0xA3] = 1, [0xA4] = 3, [0xA5] = 1, [0xA6] = 2,
  [0xA7] = 3, [0xAC] = 5, [0xAD] = 5, [0xAE] = 1, [0xAF] = 5, [0xB0] = 5, [0xB6] = 6, [0xB7] = 1, [0xC3] = 2,
  [0xC4] = 8, [0xC5] = 1, [0xC7] = 2, [0x77] = 2, [0x78] = 5, [0x79] = 15, [0x7B] = 5, [0x86] = 5, [0x87] = 5,
  [0x88] = 5, [0x89] = 3, [0x8A] = 4, [0x8B] = 1, [0x8C] = 1, [0x8D] = 1, [0x8E] = 1, [0x96] = 3, [0x99] = 3,
  [0x9A] = 2, [0x9B] = 5, [0xB2] = 1, [0xB3] = 3, [0xB4] = 3, [0xB5] = 3, [0xC0] = 3, [0xC1] = 3, [0xC2] = 3,
  [0xC6] = 4, [0xCD] = 2, [0xCE] = 2, [0xCF] = 1, [0xD2] = 4, [0xD3] = 3, [0xD4] = 1, [0xD5] = 3, [0xD6] = 1,
  [0xD7] = 8, [0xD8] = 1, [0xD9] = 1, [0xDA] = 1, [0xDB] = 5, [0xDC] = 2, [0xDD] = 4, [0xDE] = 4, [0xDF] = 5,
  [0xE0] = 8, [0xE1] = 4, [0xE2] = 6, [0xA8] = 6, [0xA9] = 5,
}
-- a game whose scripts use commands BPEE lacks (K.SCRIPT_LEN_FROM_DATA) reads their lengths from data/scriptops.lua
local has_ops, OPS = pcall(require, "data.scriptops")
local XLEN = K.SCRIPT_LEN_FROM_DATA and has_ops and OPS.len or nil
-- Such a game's trainerbattle (variable length) is read with the same data (tb: type -> { pointers, continuation
-- index }), and only for the end of the story: such a game may end in a person's script whose trainer battle comes before its `special
-- GameClear`. Past a trainer battle nothing but GameClear counts as story (a write there is the pair engine's to keep, as before,
-- when the reader stopped at the battle); other ROMs stop there as before
local XTB = XLEN and OPS.tb or nil
local ENDS = { [0x24] = true, [0x02] = true, [0x08] = true, [0x0C] = true, [0x0D] = true, [0x5E] = true, [0x5F] = true }
-- sScriptConditionTable[condition][comparisonResult + 1]: lt, eq, gt, le, ge, ne
local COND = { [0] = { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 }, { 1, 1, 0 }, { 0, 1, 1 }, { 1, 0, 1 } }
local UNKNOWN = {}
M.SCAN_STEPS = 3000 -- commands read per script at most (every way together)

local function shared_var(id) return id >= M.VARS_START and id < 0x8000 and policy.base_var(id - M.VARS_START) end

--- Does the script at p write the shared story now? var(idx) reads save var idx, flag(id) a flag (nil: unknown).
---@param mem table memory reader
---@param p integer script address
---@param var function
---@param flag function?
---@return boolean
function M.story_write(mem, p, var, flag)
  local ways, steps, seen = { { p = p, stack = {}, vars = {}, flags = {} } }, 0, {}
  local function vget(w, id)
    local v = w.vars[id]
    if v == UNKNOWN then return nil end
    if v ~= nil then return v end
    return var_get(id, var)
  end
  local function fget(w, id)
    local v = w.flags[id]
    if v == UNKNOWN then return nil end
    if v ~= nil then return v end
    return flag(id)
  end
  local function copy(w)
    local c = { p = w.p, stack = { table.unpack(w.stack) }, vars = {}, flags = {}, cmp = w.cmp, past = w.past }
    for k, v in pairs(w.vars) do c.vars[k] = v end
    for k, v in pairs(w.flags) do c.flags[k] = v end
    return c
  end
  while #ways > 0 do
    local w = table.remove(ways)
    while w do
      steps = steps + 1
      if steps > M.SCAN_STEPS or not rom(w.p) then break end
      local key = w.p .. ":" .. table.concat(w.stack, ",")
      if seen[key] then break end -- the same place with the same returns: already read
      seen[key] = true
      local a = w.p
      local op = mem.read8(a)
      if ENDS[op] then
        w = nil
      elseif op == 0x03 then -- return
        if #w.stack == 0 then w = nil else w.p = table.remove(w.stack) end
      elseif op == 0x04 or op == 0x05 then -- call, goto
        if op == 0x04 then w.stack[#w.stack + 1] = a + 5 end
        w.p = u32(mem, a + 1)
      elseif op == 0x06 or op == 0x07 then -- goto_if, call_if
        local c, to = COND[mem.read8(a + 1)], u32(mem, a + 2)
        if not c then break end
        local r = w.cmp and c[w.cmp + 1]
        local t = w
        if r == nil then -- not known here: both ways
          t = copy(w)
          ways[#ways + 1] = t
        end
        if r ~= 0 then
          if op == 0x07 then t.stack[#t.stack + 1] = a + 6 end
          t.p = to
        end
        if r ~= 1 then w.p = a + 6 end
      elseif op >= 0x16 and op <= 0x1A then -- setvar, addvar, subvar, copyvar, setorcopyvar
        local id, arg = u16(mem, a + 1), u16(mem, a + 3)
        local old, new = vget(w, id), nil
        if op == 0x16 then new = arg
        elseif op == 0x17 then new = old and (old + arg) & 0xFFFF
        elseif op == 0x18 then new = old and (old - arg) & 0xFFFF
        elseif op == 0x19 then new = arg >= M.VARS_START and vget(w, arg) or nil
        else new = vget(w, arg) end
        if shared_var(id) and (new == nil or old ~= new) and not w.past then return true end
        w.vars[id] = new == nil and UNKNOWN or new
        w.p = a + 5
      elseif op == 0x21 or op == 0x22 then -- compare var to value / var to var
        local x = vget(w, u16(mem, a + 1))
        local y = op == 0x21 and u16(mem, a + 3) or vget(w, u16(mem, a + 3))
        w.cmp = (x and y) and (x < y and 0 or x == y and 1 or 2) or nil
        w.p = a + 5
      elseif op == 0x26 then -- specialvar: what the special puts in the var is not known here
        local id = u16(mem, a + 1)
        if shared_var(id) and not w.past then return true end
        w.vars[id] = UNKNOWN
        w.p = a + 5
      elseif op == 0x25 and GAME_CLEAR and SPECIALS and u16(mem, a + 1) < 0x400
          and u32(mem, SPECIALS + u16(mem, a + 1) * 4) & ~1 == GAME_CLEAR & ~1 then -- special GameClear: the end of the story
        return true
      elseif op == 0x29 or op == 0x2A then -- setflag, clearflag
        local id = u16(mem, a + 1)
        local want = op == 0x29 and 1 or 0
        if policy.flag(id) ~= 0 and fget(w, id) ~= want and not w.past then return true end
        w.flags[id] = want
        w.p = a + 3
      elseif op == 0x2B then -- checkflag
        w.cmp = fget(w, u16(mem, a + 1))
        w.p = a + 3
      elseif op == 0x5C and XTB then -- trainerbattle: on after the battle (its continuation script when the type has one)
        local t = XTB[mem.read8(a + 1)]
        if not t then break end
        w.past = true
        w.p = t[2] >= 0 and u32(mem, a + 6 + 4 * t[2]) or a + 6 + 4 * t[1]
      elseif LEN[op] then
        w.p = a + LEN[op]
      elseif XLEN and (XLEN[op + 1] or 0) > 0 then
        w.p = a + XLEN[op + 1]
      else
        break -- a command this reader does not know: that way is not story
      end
    end
  end
  return false
end

-- The map script of type t (MAP_SCRIPT_*) of header h, or nil
local function map_script(mem, h, t)
  local ms = h and u32(mem, h + 8)
  if not (ms and rom(ms)) then return nil end
  for i = 0, 15 do
    local k = mem.read8(ms + i * 5)
    if k == 0 then return nil end
    if k == t then return u32(mem, ms + i * 5 + 1) end
  end
  return nil
end

-- The first entry of a var table (ON_FRAME, ON_WARP_INTO) whose condition holds now: its script, or nil
local function table_match(mem, tab, var)
  if not (tab and rom(tab)) then return nil end
  for j = 0, 31 do
    local a = tab + j * 8
    local v = u16(mem, a)
    if v == 0 then return nil end
    local cur = var_get(v, var)
    if cur ~= nil and cur == var_get(u16(mem, a + 2), var) then return u32(mem, a + 4) end
  end
  return nil
end

-- What arriving on the map of header h changes in the story now: the arrival script (ON_LOAD, ON_TRANSITION, ON_RESUME, the
-- matching ON_WARP_INTO entry) that writes a shared var or flag, or nil. The engine runs these during the load with no script
-- context, so they cannot be stopped: they can only be predicted.
M.ARRIVAL = { 1, 3, 5 }
--- The arrival script of a map that writes the shared story, or nil.
---@param mem table memory reader
---@param h integer? MapHeader address
---@param var function
---@param flag function?
---@return integer? script
function M.arrival_write(mem, h, var, flag)
  if not h then return nil end
  for _, t in ipairs(M.ARRIVAL) do
    local p = map_script(mem, h, t)
    if p and rom(p) and M.story_write(mem, p, var, flag) then return p end
  end
  local p = table_match(mem, map_script(mem, h, 4), var)
  if p and rom(p) and M.story_write(mem, p, var, flag) then return p end
  return nil
end

--- The story a warp at (x, y) leads to: its destination with p, the scene its arrival starts (ON_FRAME on a story var) or else
--- the arrival script that changes the story; nil when the warp leads to no story. flag(id) reads a flag (without it only
--- ON_FRAME counts).
---@param mem table memory reader
---@param map_header integer
---@param x integer
---@param y integer
---@param sb1 integer
---@param var function
---@param flag function?
---@return table? story
function M.story_warp(mem, map_header, x, y, sb1, var, flag)
  local d = M.warp_at(mem, map_header, x, y, sb1)
  if not d then return nil end
  local h = M.header(mem, d.g, d.m)
  local p = M.on_frame(mem, h, var, flag)
  if not p and flag then p, d.quiet = M.arrival_write(mem, h, var, flag), true end -- quiet: nothing to watch together
  if not p then return nil end
  d.p = p
  return d
end

--- The current map's story scripts (start addresses), at most max: every ON_FRAME entry on a story var or whose script writes the
--- shared story now (a scene on a temp var), every trigger tile on a story var, and every trigger, sign or person whose script
--- writes the shared story now. The stub stops these in lock-step. An ON_FRAME entry or a trigger tile on a per-player state
--- (policy.own_var: a contest's) is each player's own scene: never listed, the partner's game holds no such state.
--- Note: max entries per map (the mailbox's STORY_MAX); a map with more story scripts drops the last ones.
---@param mem table memory reader
---@param h integer MapHeader address
---@param var function
---@param flag function?
---@param max integer
---@return integer[] scripts
function M.story_scripts(mem, h, var, flag, max)
  local out, have = {}, {}
  local function add(p)
    if p and rom(p) and not have[p] and #out < max then have[p], out[#out + 1] = true, p end
  end
  local function scan(p) if p and rom(p) and not have[p] and M.story_write(mem, p, var, flag) then add(p) end end
  local tab = map_script(mem, h, M.ON_FRAME)
  if tab and rom(tab) then
    for j = 0, 31 do
      local v = u16(mem, tab + j * 8)
      if v == 0 then break end
      if policy.own_var(v) then -- each player's own scene
      elseif shared_var(v) then
        local p = u32(mem, tab + j * 8 + 4)
        if not M.silent(mem, p) then add(p) end
      else scan(u32(mem, tab + j * 8 + 4)) end
    end
  end
  local ev = h and events(mem, h)
  if not ev then return out end
  local base = u32(mem, ev + 12)
  for i = 0, mem.read8(ev + 2) - 1 do -- coord events: trigger +6, script +12
    local a = base + i * 16
    local v = u16(mem, a + 6)
    if policy.own_var(v) then -- each player's own scene
    elseif shared_var(v) then add(u32(mem, a + 12)) else scan(u32(mem, a + 12)) end
  end
  base = u32(mem, ev + 16)
  for i = 0, mem.read8(ev + 3) - 1 do -- struct BgEvent: 12 bytes; kind +5 (0-4 a script), script +8
    local a = base + i * 12
    if mem.read8(a + 5) <= 4 then scan(u32(mem, a + 8)) end
  end
  base = u32(mem, ev + 4)
  for i = 0, mem.read8(ev) - 1 do scan(u32(mem, base + i * 24 + 0x10)) end -- object templates: script +0x10
  return out
end

--- Does something of this map start script p: an object, a trigger tile, a sign, or an ON_FRAME entry? A partner's request names the
--- script this game would run (lib/coop/lockstep.lua): one of the map both stand on, never any address of the ROM.
---@param mem table memory reader
---@param h integer? MapHeader address
---@param p integer script address
---@return boolean? starts nil when the map cannot be read
function M.starts_here(mem, h, p)
  if not h then return nil end
  local tab = map_script(mem, h, M.ON_FRAME)
  if tab and rom(tab) then
    for j = 0, 31 do
      if u16(mem, tab + j * 8) == 0 then break end
      if u32(mem, tab + j * 8 + 4) == p then return true end
    end
  end
  local ev = events(mem, h)
  if not ev then return false end
  -- struct MapEvents: how many at +0 objects, +2 triggers, +3 signs; their lists at +4, +12, +16
  for _, k in ipairs({ { 0, 4, 24, 0x10 }, { 2, 12, 16, 12 }, { 3, 16, 12, 8 } }) do
    local base = u32(mem, ev + k[2])
    for i = 0, mem.read8(ev + k[1]) - 1 do
      if u32(mem, base + i * k[3] + k[4]) == p then return true end
    end
  end
  return false
end

-- ---- the follower's walk ------------------------------------------------------------------
--- The shortest walk from (x0, y0) to (x1, y1) on the live map grid (gBackupMapLayout: collision bits 10-11 clear), around the
--- tiles in blocked ("x,y" keys): a list of game dirs, {} when already there, or nil when there is none within max steps.
--- Note: collision bits only (no ledges, water or elevation); a story warp's approach is plain floor.
--- Is the map tile (x, y) walkable on the live map grid (collision bits 10-11 clear)? false off the map.
---@param mem table memory reader
---@param x integer
---@param y integer
---@return boolean
function M.walkable(mem, x, y)
  local b = M.BACKUP_LAYOUT
  if not b then return false end -- not on this game yet (data/<rom>/names.lua)
  local w, h, grid = u32(mem, b), u32(mem, b + 4), u32(mem, b + 8)
  local bx, by = x + M.MAP_OFFSET, y + M.MAP_OFFSET
  if w <= 0 or h <= 0 or w > 0x400 or h > 0x400 or bx < 0 or by < 0 or bx >= w or by >= h then return false end
  return u16(mem, grid + (by * w + bx) * 2) & 0x0C00 == 0
end

--- The current map's own size in tiles { width, height } (gMapHeader.mapLayout: struct MapLayout width +0, height +4, both s32), or nil
--- when the header does not point at a layout. This is the map proper: gBackupMapLayout adds the border and the connections' rows.
---@param mem table memory reader
---@param map_header integer
---@return integer? width
---@return integer? height
function M.map_size(mem, map_header)
  local lay = u32(mem, map_header)
  if not rom(lay) then return nil end
  local w, h = u32(mem, lay), u32(mem, lay + 4)
  if w <= 0 or h <= 0 or w > 0x400 or h > 0x400 then return nil end
  return w, h
end

--- Is (x, y) a tile of the current map proper (0 <= x < width, 0 <= y < height)? The live grid's border counts as walkable to
--- M.walkable (collision bits clear) and a connection's rows hold the neighbour's tiles, so this is the check against drawing
--- something there. false when the size is not readable.
---@param mem table memory reader
---@param map_header integer
---@param x integer
---@param y integer
---@return boolean
function M.in_map(mem, map_header, x, y)
  local w, h = M.map_size(mem, map_header)
  return w ~= nil and x >= 0 and y >= 0 and x < w and y < h
end

--- The shortest walk between two tiles (see the note above).
---@param mem table memory reader
---@param x0 integer
---@param y0 integer
---@param x1 integer
---@param y1 integer
---@param blocked table<string,boolean>?
---@param max integer? search limit
---@return integer[]? dirs
function M.path(mem, x0, y0, x1, y1, blocked, max)
  local b = M.BACKUP_LAYOUT
  if not b then return nil end
  local w, h = u32(mem, b), u32(mem, b + 4)
  if w <= 0 or h <= 0 or w > 0x400 or h > 0x400 then return nil end
  local function free(x, y) return not blocked[x .. "," .. y] and M.walkable(mem, x, y) end
  local from, q, i = { [x0 .. "," .. y0] = false }, { { x0, y0, 0 } }, 1
  while q[i] do
    local x, y, n = q[i][1], q[i][2], q[i][3]
    i = i + 1
    if x == x1 and y == y1 then
      local dirs, k = {}, x .. "," .. y
      while from[k] do
        local f = from[k]
        table.insert(dirs, 1, f[3])
        k = f[1] .. "," .. f[2]
      end
      return dirs
    end
    if n < max then
      for dir = 1, 4 do
        local nx, ny = x + M.STEP[dir][1], y + M.STEP[dir][2]
        local k = nx .. "," .. ny
        if from[k] == nil and ((nx == x1 and ny == y1) or free(nx, ny)) then -- the warp tile itself may be marked solid
          from[k] = { x, y, dir }
          q[#q + 1] = { nx, ny, n + 1 }
        end
      end
    end
  end
  return nil
end

--- The metatile behavior at (x, y) of the current map (MapGridGetMetatileBehaviorAt), or nil off the map. map_header: the current
--- map's header (its layout's tilesets give the attributes).
---@param mem table memory reader
---@param map_header integer?
---@param x integer
---@param y integer
---@return integer? behavior
function M.behavior(mem, map_header, x, y)
  local b = M.BACKUP_LAYOUT
  if not b or not map_header then return nil end
  local w, h, grid = u32(mem, b), u32(mem, b + 4), u32(mem, b + 8)
  local bx, by = x + M.MAP_OFFSET, y + M.MAP_OFFSET
  if bx < 0 or by < 0 or bx >= w or by >= h or w > 0x400 then return nil end
  local id = u16(mem, grid + (by * w + bx) * 2) & 0x3FF
  local lay = u32(mem, map_header)
  if not rom(lay) then return nil end
  local prim = K.METATILES_PRIMARY
  local ts = u32(mem, lay + (id < prim and 0x10 or 0x14)) -- struct MapLayout: primaryTileset +0x10, secondaryTileset +0x14
  if not rom(ts) then return nil end
  local attrs = u32(mem, ts + K.TILESET_ATTRS) -- struct Tileset: metatileAttributes (per game: offset, size, behavior bits)
  if not rom(attrs) then return nil end
  local at = attrs + (id < prim and id or id - prim) * K.METATILE_ATTR_BYTES
  return u16(mem, at) & K.METATILE_BEHAVIOR_MASK
end

--- The direction an arrow warp at (x, y) fires toward, or nil when that tile is not one
---@param mem table memory reader
---@param map_header integer?
---@param x integer
---@param y integer
---@return integer? dir
function M.arrow(mem, map_header, x, y) return map_header and M.ARROW[M.behavior(mem, map_header, x, y) or 0] end

--- The script that takes the follower through the same warp: warp group, map, warpId, x, y; end (the engine's own `warp`
--- command: SetWarpDestination + DoWarp, with its fade and exit sound). 9 bytes.
---@param d table destination { g, m, w, x, y }
---@return string bytecode
function M.warp_script(d)
  return string.pack("<BBBBI2I2B", 0x39, d.g, d.m, d.w, d.x & 0xFFFF, d.y & 0xFFFF, 0x02)
end

return M
