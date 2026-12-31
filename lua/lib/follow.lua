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
M.CONNECTIONS = 0x0C      -- MapHeader.connections: the maps joined to this one's edges, or 0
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
M.rom = rom
local function s16(v) return v >= 0x8000 and v - 0x10000 or v end
M.u16, M.u32 = u16, u32

-- VarGet: an id under 0x4000 is a literal; a save var is read through var(idx); special vars (0x8000+) are not followed (nil)
local function var_get(id, var)
  if id < M.VARS_START then return id end
  if id < 0x8000 then return var(id - M.VARS_START) end
  return nil
end
M.var_get = var_get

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

--- Whether map (g, m) has a door into map (tg, tm): the map between two players who are one door each from meeting on it
---@param mem table memory reader
---@param g integer map group
---@param m integer map number
---@param tg integer
---@param tm integer
---@return boolean
function M.leads(mem, g, m, tg, tm)
  local h, i = M.header(mem, g, m), 0
  local w = h and M.warp_by_id(mem, h, 0)
  while w do
    if w.g == tg and w.m == tm then return true end
    i = i + 1
    w = M.warp_by_id(mem, h, i)
  end
  return false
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
-- callnative, special, specialvar: a menu or a choice leaves its answer in the special vars (0x8000 on), the number a script put in
-- one before (which trade it is) is no longer there after
local ASKS = { [0x23] = true, [0x25] = true, [0x26] = true }
M.SCAN_STEPS = 3000 -- commands read per script at most (every way together)
M.ITEM = 0x10000 -- var(M.ITEM + item): how many of an item this player's bag holds
local RESULT = 0x800D -- VAR_RESULT, where checkitem leaves its answer

-- A floor puzzle's own flags and vars are no story (lib/coop/puzzle.lua): the town outside puts them back on arrival, and a door
-- held for that shut in the player whose partner was far.
local function shared_var(id)
  local i = id - M.VARS_START
  return i >= 0 and id < 0x8000 and policy.base_var(i) and not policy.puzzle_vars[i]
end

--- Does the script at p write the shared story now? var(idx) reads save var idx, flag(id) a flag (nil: unknown).
---@param mem table memory reader
---@param p integer script address
---@param var function
---@param flag function?
---@param ends? boolean only the end of the story counts (special GameClear: the Hall of Fame's scene)
---@param battles? boolean a trainer battle on the way counts too (what follows one is not read otherwise)
---@param items? boolean `checkitem` is answered from this save's bag (var(M.ITEM + item): how many, nil unknown), not both ways
---@param own? table<integer, boolean> flag and var ids whose writes do not count (a boat's own state)
---@return boolean
---@return boolean? touched false: whether the script reads or writes one of `own`
function M.story_write(mem, p, var, flag, ends, battles, items, own)
  local ways, steps, seen, touched = { { p = p, stack = {}, vars = {}, flags = {} } }, 0, {}, false
  own = own or {}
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
      local has = w.has -- checkitem's answer: good until a command that is no compare, jump or return
      if not (op >= 0x03 and op <= 0x07 or op == 0x21) then w.has = nil end
      if ASKS[op] then -- the game's code runs: what the script had put in its own vars may be answered over
        for id in pairs(w.vars) do if id >= 0x8000 then w.vars[id] = UNKNOWN end end
      end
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
        touched = touched or own[id] or false
        if shared_var(id) and not own[id] and (new == nil or old ~= new) and not w.past and not ends then return true end
        w.vars[id] = new == nil and UNKNOWN or new
        w.p = a + 5
      elseif op == 0x21 or op == 0x22 then -- compare var to value / var to var
        local id = u16(mem, a + 1)
        touched = touched or own[id] or false
        local x = vget(w, id)
        if op == 0x21 and id == RESULT and has then x = has end
        local y = op == 0x21 and u16(mem, a + 3) or vget(w, u16(mem, a + 3))
        w.cmp = (x and y) and (x < y and 0 or x == y and 1 or 2) or nil
        w.p = a + 5
      elseif op == 0x26 then -- specialvar: what the special puts in the var is not known here
        local id = u16(mem, a + 1)
        if shared_var(id) and not w.past and not ends then return true end
        w.vars[id] = UNKNOWN
        w.p = a + 5
      elseif op == 0x25 and GAME_CLEAR and SPECIALS and u16(mem, a + 1) < 0x400
          and u32(mem, SPECIALS + u16(mem, a + 1) * 4) & ~1 == GAME_CLEAR & ~1 then -- special GameClear: the end of the story
        return true
      elseif op == 0x29 or op == 0x2A then -- setflag, clearflag
        local id = u16(mem, a + 1)
        local want = op == 0x29 and 1 or 0
        touched = touched or own[id] or false
        if policy.live_flag(id) ~= 0 and not own[id] and fget(w, id) ~= want and not w.past and not ends then return true end
        w.flags[id] = want
        w.p = a + 3
      elseif op == 0x2B then -- checkflag
        w.cmp = fget(w, u16(mem, a + 1))
        w.p = a + 3
      elseif op == 0x47 and items then -- checkitem
        local n, want = vget(w, u16(mem, a + 1)), vget(w, u16(mem, a + 3))
        n = n and var(M.ITEM + n)
        w.has = n and want and (n >= want and 1 or 0) or nil
        w.p = a + 5
      elseif op == 0x5C and battles then
        return true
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
  return false, touched
end

-- Commands that change nothing by themselves, with their lengths: nop, nop1, the two comparisons, checkflag and the four locks
-- and releases. Everything that writes, shows, gives, moves or calls the game's code is left out.
local IDLE_OPS = { [0x00] = 1, [0x01] = 1, [0x21] = 5, [0x22] = 5, [0x2B] = 3, [0x69] = 1, [0x6A] = 1, [0x6B] = 1, [0x6C] = 1 }
M.IDLE_STEPS = 40 -- commands followed at most: past them nothing is certain

--- Is it certain that running the script at p now changes nothing: it only frees the player and ends? Followed along the one way
--- the present vars and flags give (Celadon's trigger before the Game Corner, with the badge: `release; end`). Any other command,
--- a condition that cannot be read or a comparison not made here answers false. var and flag as for M.story_write.
---@param mem table memory reader
---@param p integer script address
---@param var function
---@param flag function
---@return boolean
function M.idle(mem, p, var, flag)
  local stack, cmp = {}, nil
  for _ = 1, M.IDLE_STEPS do
    if not rom(p) then return false end
    local op = mem.read8(p)
    if op == 0x02 then return true end -- end
    if op == 0x03 then -- return
      p = table.remove(stack)
      if not p then return false end
    elseif op == 0x04 or op == 0x05 then -- call, goto
      if op == 0x04 then stack[#stack + 1] = p + 5 end
      p = u32(mem, p + 1)
    elseif op == 0x06 or op == 0x07 then -- goto_if, call_if
      local c = COND[mem.read8(p + 1)]
      if not (c and cmp) then return false end
      if c[cmp + 1] == 1 then
        if op == 0x07 then stack[#stack + 1] = p + 6 end
        p = u32(mem, p + 2)
      else
        p = p + 6
      end
    elseif IDLE_OPS[op] then
      if op == 0x21 or op == 0x22 then
        local x, y = var_get(u16(mem, p + 1), var), u16(mem, p + 3)
        if op == 0x22 then y = var_get(y, var) end
        if not (x and y) then return false end
        cmp = x < y and 0 or x == y and 1 or 2
      elseif op == 0x2B then
        cmp = flag(u16(mem, p + 1))
        if not cmp then return false end
      end
      p = p + IDLE_OPS[op]
    else
      return false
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

-- The first entry of a var table (ON_FRAME, ON_WARP_INTO) whose condition holds now: its script and its var's index, or nil
local function table_match(mem, tab, var)
  if not (tab and rom(tab)) then return nil end
  for j = 0, 31 do
    local a = tab + j * 8
    local v = u16(mem, a)
    if v == 0 then return nil end
    local cur = var_get(v, var)
    if cur ~= nil and cur == var_get(u16(mem, a + 2), var) then return u32(mem, a + 4), v - M.VARS_START end
  end
  return nil
end

-- What arriving on the map of header h changes in the story now: the arrival script (ON_LOAD, ON_TRANSITION, ON_RESUME, the
-- matching ON_WARP_INTO entry) that writes a shared var or flag, or nil. The engine runs these during the load with no script
-- context, so they cannot be stopped: they can only be predicted.
M.ARRIVAL = { 1, 3, 5 }
--- The arrival script of a map that writes the shared story, or nil. What it asks of the bag is answered from this player's own: the
--- engine runs it in each game by itself. Jagged Pass looks for the Magma Emblem, and read both ways it was story for whoever had none.
---@param mem table memory reader
---@param h integer? MapHeader address
---@param var function
---@param flag function?
---@return integer? script
function M.arrival_write(mem, h, var, flag)
  if not h then return nil end
  for _, t in ipairs(M.ARRIVAL) do
    local p = map_script(mem, h, t)
    if p and rom(p) and M.story_write(mem, p, var, flag, nil, nil, true) then return p end
  end
  local p = table_match(mem, map_script(mem, h, 4), var)
  if p and rom(p) and M.story_write(mem, p, var, flag, nil, nil, true) then return p end
  return nil
end

--- The entry of a map's ON_FRAME table the engine starts now, story or not: on every frame with the player free, until its var moves on.
---@param mem table memory reader
---@param h integer? MapHeader address
---@param var function
---@return integer? script
---@return integer? idx index of the var it waits on
function M.frame_entry(mem, h, var)
  return table_match(mem, map_script(mem, h, M.ON_FRAME), var)
end

--- Is p a scene a map starts by itself on a var that is each player's own (flagpolicy.own_var), whatever that var says now?
---@param mem table memory reader
---@param h integer? MapHeader address
---@param p integer script address
---@return boolean
function M.own_frame(mem, h, p)
  local tab = map_script(mem, h, M.ON_FRAME)
  for j = 0, tab and rom(tab) and 31 or -1 do
    local v = u16(mem, tab + j * 8)
    if v == 0 then return false end
    if policy.own_var(v) and u32(mem, tab + j * 8 + 4) == p then return true end
  end
  return false
end

-- ---- the story put back behind a player ----------------------------------------------------------------------------------
-- A row of rooms told by one story var (a League): each room's walk-in scene waits for the var's next number and moves it on.
-- Put back to its start by a whiteout, that var says nobody has been in the first room yet, so whoever stands further in is where
-- the story cannot have them: the rooms do not open for them any more, and those ahead have no scene to let them in.

-- The scene map h starts by itself now on a story var that is no player's own: its idx, or nil
local function due(mem, h, var)
  local p, idx = M.frame_entry(mem, h, var)
  if p and idx and policy.base_var(idx) and not policy.own_var(M.VARS_START + idx) then return idx end
end

-- Whether a scene of map h's own waits for a later number of var idx
local function later(mem, h, idx, var)
  local tab = map_script(mem, h, M.ON_FRAME)
  for j = 0, 31 do
    local v = tab and rom(tab) and u16(mem, tab + j * 8) or 0
    if v == 0 then return false end
    local want = v == M.VARS_START + idx and var_get(u16(mem, tab + j * 8 + 2), var)
    if want and want > var(idx) then return true end
  end
  return false
end

-- Every door out of map m of group g, and of the maps they lead to, ends at one map whose scene is due now, and one of those
-- maps has a later scene of the same var: that map's number, its var's idx and the maps read, or nil. A door out of the group, a
-- dynamic one or a map joined to its neighbours is a way out.
local function closed_in(mem, g, m, var)
  local seen, queue, at, first, idx = { [m] = true }, { m }, 1, nil, nil
  while queue[at] do
    local h = M.header(mem, g, queue[at])
    if not h or rom(u32(mem, h + M.CONNECTIONS)) then return nil end
    local due_idx = due(mem, h, var)
    if due_idx then
      if first or at == 1 then return nil end
      first, idx = queue[at], due_idx
    else
      local i = 0
      local w = M.warp_by_id(mem, h, 0)
      while w do
        if w.g ~= g then return nil end
        if not seen[w.m] then seen[w.m], queue[#queue + 1] = true, w.m end
        i = i + 1
        w = M.warp_by_id(mem, h, i)
      end
    end
    at = at + 1
  end
  if not first then return nil end
  for _, n in ipairs(queue) do
    if n ~= first and later(mem, M.header(mem, g, n), idx, var) then return first, idx, seen end
  end
  return nil
end

--- Whether the story was put back behind a player on map (g, m), the live one: the only way in is through a room whose walk-in
--- scene is due now, as if nobody had ever entered (see above). In that first room itself only while no way out of it is a warp
--- to step on. In a League that way out is plain floor from the start, so this says nothing of who has just come in: they are held
--- until the partner arrives (Coop:_wait_tick), and that is what keeps them there.
---@param mem table memory reader
---@param g integer map group
---@param m integer map number
---@param var fun(idx:integer):integer
---@return table? maps the numbers of the maps closed in with the player, the first room only when they stand in it
---@return integer? first the first room, when they stand further in
function M.put_back(mem, g, m, var)
  local h = M.header(mem, g, m)
  if not h then return nil end
  if not due(mem, h, var) then
    local first, _, maps = closed_in(mem, g, m, var)
    if maps then maps[first] = nil end
    return maps, first
  end
  local inner, ways, i = nil, {}, 0
  local w = M.warp_by_id(mem, h, 0)
  while w do
    ways[#ways + 1] = w
    if not inner and w.g == g and w.m ~= m then
      local first, _, maps = closed_in(mem, g, w.m, var)
      if first == m then inner = maps end
    end
    i = i + 1
    w = M.warp_by_id(mem, h, i)
  end
  for _, d in ipairs(inner and ways or {}) do
    local b = (d.g ~= g or not inner[d.m]) and M.behavior(mem, h, d.x, d.y)
    if b == nil or b and M.warps(b) then return nil end
  end
  return inner
end

--- Whether map (g, m) is one of a row of rooms like M.put_back's with its story var past its start: read as if that var were back at an
--- earlier number, the row closes in on the player. On its own this is any League in progress; who asks knows why the player
--- cannot go on in it (Coop:_put_back_maps).
---@param mem table memory reader
---@param g integer map group
---@param m integer map number
---@param var fun(idx:integer):integer
---@return table? maps the numbers of the row's maps, the first room too: a partner in there is on the way in
function M.put_back_later(mem, g, m, var)
  local h = M.header(mem, g, m)
  local tab = h and map_script(mem, h, M.ON_FRAME)
  for j = 0, 31 do
    local v = tab and rom(tab) and u16(mem, tab + j * 8) or 0
    if v == 0 then return nil end
    local idx = v - M.VARS_START
    local want = var_get(u16(mem, tab + j * 8 + 2), var)
    if want and idx >= 0 and policy.base_var(idx) and not policy.own_var(v) then
      for back = 0, math.min(want, var(idx) - 1, M.ROW_MAX) do
        local maps, first = M.put_back(mem, g, m, function(i) return i == idx and back or var(i) end)
        if maps then
          if first then maps[first] = true end
          return maps
        end
      end
    end
  end
  return nil
end
M.ROW_MAX = 8 -- numbers of a row's var tried from its start

--- Whether map (g, m), the live one, is a room of such a row whose own scene the story var is already past, with map `to` further in: the
--- only way out of `to` is back through this room.
---@param mem table memory reader
---@param g integer map group
---@param m integer map number
---@param to integer map number
---@param var fun(idx:integer):integer
---@return boolean
function M.row_behind(mem, g, m, to, var)
  local h = M.header(mem, g, m)
  local tab = h and map_script(mem, h, M.ON_FRAME)
  for j = 0, 31 do
    local v = tab and rom(tab) and u16(mem, tab + j * 8) or 0
    if v == 0 then return false end
    local idx = v - M.VARS_START
    local want = var_get(u16(mem, tab + j * 8 + 2), var)
    if want and idx >= 0 and policy.base_var(idx) and not policy.own_var(v) and var(idx) > want
      and closed_in(mem, g, to, function(i) return i == idx and want or var(i) end) == m then return true end
  end
  return false
end

--- Whether no way out of the live map can be walked to from (x, y): the tiles in reach and those beside them (a door is solid, and opens to
--- whoever steps against it) hold no warp to step on. People in the way do not count.
---@param mem table memory reader
---@param h integer MapHeader address of the live map
---@param x integer
---@param y integer
---@return boolean
function M.boxed(mem, h, x, y)
  local seen, q, i = { [x .. "," .. y] = true }, { { x, y } }, 1
  if M.warps(M.behavior(mem, h, x, y)) then return false end
  while q[i] do
    for _, d in ipairs(M.STEP) do
      local nx, ny = q[i][1] + d[1], q[i][2] + d[2]
      local k = nx .. "," .. ny
      if not seen[k] and M.in_map(mem, h, nx, ny) then
        seen[k] = true
        if M.warps(M.behavior(mem, h, nx, ny)) then return false end
        if M.walkable(mem, nx, ny) then q[#q + 1] = { nx, ny } end
      end
    end
    i = i + 1
  end
  return true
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

--- The elevation of the map tile (x, y) on the live grid (bits 12-15; 0 = any level, 15 = two levels), 0 off the map.
---@param mem table memory reader
---@param x integer
---@param y integer
---@return integer
function M.elevation(mem, x, y)
  local b = M.BACKUP_LAYOUT
  if not b then return 0 end
  local w, h, grid = u32(mem, b), u32(mem, b + 4), u32(mem, b + 8)
  local bx, by = x + M.MAP_OFFSET, y + M.MAP_OFFSET
  if w <= 0 or h <= 0 or w > 0x400 or h > 0x400 or bx < 0 or by < 0 or bx >= w or by >= h then return 0 end
  return u16(mem, grid + (by * w + bx) * 2) >> 12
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
