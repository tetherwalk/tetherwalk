-- SPDX-License-Identifier: GPL-3.0-or-later

-- The route guide: what is on the map the player stands on, read from the player's own ROM
-- (the copy in memory, so a randomized game shows its randomized items and Pokémon) through the addresses of lua/data/<id>/:
--   items: the item balls (an object with the item-ball graphics whose script is the finditem one) and the hidden items (bg events
--          of kind BG_EVENT_HIDDEN_ITEM), each with its flag: set = collected;
--   wild:  gWildMonHeaders' tables of the map by method (grass, surfing, rock smash, the three rods), per species: levels and the
--          share of the method's encounters. A game that looks the map up in a table of the hour first (Radical Red) is read the
--          same way, per method, at the hour the game has now;
--   spent: Challenge Mode's one encounter per area has used the map's section;
--   shops: every `pokemart` item list reachable from the map's scripts, with the price from the item table;
--   gifts: what the scripts of the map's people give (obtain-item standard call, additem, givemon, giveegg), each with its received
--          flag when the script itself guards the gift with one, and "may give" when the condition is story state (G:_shops_gifts).
-- Pure reads: it never writes RAM, a flag, a var or the save (lua/test/guide_test.lua runs it on a memory that fails on a write).
-- The static part of a map is cached (Coop:_x_guide starts a new reader when the settings rewrite the ROM); the flags are read again on every view.
local N = require("lib.names")
local trade = require("lib.trade")
local invite = require("lib.invite")
local clip = require("lib.logline").clip
local challenge = require("lib.challenge")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local has_x, X = pcall(require, "data.tweaks")
local RX = has_x and X.rnd or nil
local has_s, S = pcall(require, "data.scriptops") -- the script command tables (tools/gen-scriptops.mjs); a ROM without it has no shops or gifts
local GX = has_x and X.guide or nil -- a ROM (a hack) whose engine draws the slots otherwise: guide = { rates = { land = {...}, ... } };
-- or whose bounds differ with no randomizer block: guide = { groups, itemGfx, species }

local M = {}
M.MAP_GROUPS = N("gMapGroups")         -- gMapGroups: a pointer per group to its list of MapHeader pointers
M.WILD_HEADERS = N("gWildMonHeaders")  -- gWildMonHeaders: 20 bytes { group, map, pad, land*, water*, rock*, fish* } until group 0xFF
-- (the data say where a rebuilt game differs: an expansion-based game's entries are 24 bytes, a hidden-Pokémon table at +16 and the rods at +20)
M.WILD_BYTES, M.WILD_FISH = K.WILD_HEADER_BYTES or 20, K.WILD_FISH_AT or 16
-- Radical Red (data/rr41/tweaks.lua): two more header tables by the hour, which its lookup asks before gWildMonHeaders. The hour is the
-- byte that lookup reads (wild_clock.at); wild_more[2] from hour `from` to `to`, wild_more[1] at every other. nil on any other game
M.WILD_MORE, M.WILD_CLOCK = has_x and X.wild_more or nil, has_x and X.wild_clock or nil
M.SPECIES_NAMES = N("gSpeciesNames")   -- gSpeciesNames: 11 bytes per species
-- 1.9.2 has no gSpeciesNames: the name is a field of gSpeciesInfo's row (the data's INFO_NAME_AT, INFO_NAME_LEN)
-- A rebuilt game: rows of 12 letters and EOS (the data's SPECIES_NAME_BYTES)
M.NAME_BASE, M.NAME_ROW, M.NAME_LEN = M.SPECIES_NAMES, K.SPECIES_NAME_BYTES or 11, K.SPECIES_NAME_BYTES or 11
if not M.SPECIES_NAMES and K.INFO_NAME_AT and A.gSpeciesInfo then
  M.NAME_BASE, M.NAME_ROW, M.NAME_LEN = A.gSpeciesInfo + K.INFO_NAME_AT, K.INFO_BYTES, K.INFO_NAME_LEN
end
M.ITEMS = A.gItems                     -- gItems: 44 bytes per item, the name (14 bytes) at +0 (pret; the data's K.ITEM_*)
M.ITEM_BYTES, M.ITEM_NAME_AT, M.ITEM_NAME_LEN = K.ITEM_BYTES or 44, K.ITEM_NAME_AT or 0, K.ITEM_NAME_LEN or 14
M.DECORATIONS = N("gDecorations")      -- Emerald's gDecorations: 32 bytes per decoration id, the name (16) at +1, the price (u16) at +20; false elsewhere
M.DECOR_BYTES, M.DECOR_PRICE, M.DECOR_MAX = 32, 20, 120 -- the entry size, the price (u16) inside it, the last decoration id
M.MAP_NAMES = A.sMapNames              -- FireRed / LeafGreen: a name pointer per section from MAP_NAMES_FIRST (Emerald: none)
M.NAMES_FIRST, M.NAMES_N = K.MAP_NAMES_FIRST or 0, K.MAP_NAMES_N or 0
-- a game whose data have no randomizer block (Radical Red: its own randomizer) gives the same bounds in tweaks.lua guide;
-- otherwise the group count is invite's (MAP_GROUP_COUNT: 57 keyed groups on CFRU-based hacks, 34 elsewhere)
M.GROUPS = RX and RX.groups or GX and GX.groups or invite.GROUPS
M.ITEM_BALL_GFX = RX and RX.itemGfx or GX and GX.itemGfx or 59
M.SPECIES = RX and RX.species or K.SPECIES_EGG or GX and GX.species or 412
M.ITEM_MAX = RX and RX.itemMax or K.ITEMS_COUNT and K.ITEMS_COUNT - 1 or 376
M.HIDDEN = K.BG_EVENT_HIDDEN_ITEM
M.HIDDEN_START = K.FLAG_HIDDEN_ITEMS_START
M.PACKED = K.HIDDEN_ITEM_PACKED == 1
M.MAX_HEADERS = 400 -- gWildMonHeaders has about 120 entries (Emerald) / 130 (FireRed): a safe bound on a broken table
M.MAX_EVENTS = 64
M.MAX_NAME = 24
-- The engine's slot shares (ChooseWildMonIndex_Land / _WaterRock / _Fishing), in percent; the rods share one 10-slot table
M.RATES = GX and GX.rates or {
  land = { 20, 20, 10, 10, 10, 10, 5, 5, 4, 4, 1, 1 },
  water = { 60, 30, 5, 4, 1 }, rock = { 60, 30, 5, 4, 1 },
  old = { 70, 30 }, good = { 60, 20, 20 }, super = { 40, 40, 15, 4, 1 },
}
-- method -> { which pointer of the header (+4 land, +8 water, +12 rock, +16 fish), slots in the list, first slot }
M.METHODS = {
  { "land", 4, 12, 0 }, { "water", 8, 5, 0 }, { "rock", 12, 5, 0 },
  { "old", M.WILD_FISH, 2, 0 }, { "good", M.WILD_FISH, 3, 2 }, { "super", M.WILD_FISH, 5, 5 },
}
M.BALL, M.HIDDEN_KIND = 1, 2 -- the kinds of an item row
M.GIFT_ITEM, M.GIFT_MON, M.GIFT_EGG = 1, 2, 3 -- the kinds of a gift row
M.PRICE = K.ITEM_PRICE_AT or 16 -- gItems: the price (u16) inside the entry
-- The walk of a script (identical to tools/guide-ref.mjs, which a test compares it with): the limits and the root caps
M.WALK_STATES, M.WALK_STEPS, M.WALK_CTXS, M.ROOT_MAX, M.MART_MAX = 6000, 800, 8, 64, 64
M.BG_SCRIPT_MAX = 4 -- bg event kinds up to this one carry a script (signs, hidden items...)
M.VAR_RESULT = 0x800D

local function rom(p) return p >= 0x08000000 and p < 0x0A000000 end
local function clean(s) return clip(((s or ""):gsub("%c", "")), M.MAX_NAME) end

--- A species' / an item's name read live from the game's own table (the notices name what the partner got); nil when this
--- ROM's data carry no table or the id is out of range, so a notice falls back to a wording without it. Nothing is cached or kept.
---@param mem table memory reader
---@param sp integer species id
---@return string? name
function M.species_name(mem, sp)
  if not (M.NAME_BASE and mem and math.type(sp) == "integer" and sp > 0 and sp < 0x10000) then return nil end
  local n = clean(invite.title(trade.untext(mem.readRange(M.NAME_BASE + sp * M.NAME_ROW, M.NAME_LEN))))
  return n ~= "" and n or nil
end

--- The name of an item read live from the game's own table, or nil.
---@param mem table memory reader
---@param it integer item id
---@return string? name
function M.item_name(mem, it)
  if not (M.ITEMS and mem and type(it) == "number" and it > 0 and it <= M.ITEM_MAX) then return nil end
  local n = clean(invite.title(trade.untext(mem.readRange(M.ITEMS + it * M.ITEM_BYTES + M.ITEM_NAME_AT, M.ITEM_NAME_LEN))))
  return n ~= "" and n or nil
end

local G = {}
G.__index = G

--- Creates the encounter guide reader.
---@param mem table memory reader
---@param save table lib/save.lua
---@return table guide
function M.new(mem, save) return setmetatable({ mem = mem, save = save, maps = {}, species = {}, items = {}, decor = {} }, G) end

function G:_species_name(sp)
  local n = self.species[sp]
  if n == nil then
    n = M.NAME_BASE and clean(invite.title(trade.untext(self.mem.readRange(M.NAME_BASE + sp * M.NAME_ROW, M.NAME_LEN)))) or ""
    self.species[sp] = n
  end
  return n
end

function G:_item_name(it)
  local n = self.items[it]
  if n == nil then
    n = M.ITEMS and it > 0 and it <= M.ITEM_MAX and clean(invite.title(trade.untext(self.mem.readRange(M.ITEMS + it * M.ITEM_BYTES + M.ITEM_NAME_AT, M.ITEM_NAME_LEN)))) or ""
    self.items[it] = n
  end
  return n
end

-- A decoration's name (Emerald's gDecorations: 32 bytes per id, the name at +1) in the ROM's language; "" when the ROM has no such table
function G:_decor_name(id)
  local n = self.decor[id]
  if n == nil then
    n = M.DECORATIONS and id > 0 and id <= M.DECOR_MAX and clean(invite.title(trade.untext(self.mem.readRange(M.DECORATIONS + id * M.DECOR_BYTES + 1, 16)))) or ""
    self.decor[id] = n
  end
  return n
end

-- The section's name in the ROM's language: the region map's entry (Emerald), else the map name list (FireRed / LeafGreen)
function G:_area_name(sec)
  local m = self.mem
  local e = invite.new(m):section(sec)
  if e and e.name ~= "" then return clean(e.name) end
  local i = sec - M.NAMES_FIRST
  if M.MAP_NAMES and i >= 0 and i < M.NAMES_N then
    local p = m.read32(M.MAP_NAMES + i * 4)
    if rom(p) then return clean(invite.title(trade.untext(m.readRange(p, 24)))) end
  end
  return ""
end

-- The map header of (group, map), or nil
function G:_header(g, mp)
  local m = self.mem
  if g < 0 or g >= M.GROUPS or mp < 0 or mp > 255 then return nil end
  local list = invite.group_list(m.read32, g)
  if not rom(list) then return nil end
  local nxt = g + 1 < M.GROUPS and invite.group_list(m.read32, g + 1) or M.MAP_GROUPS
  if rom(nxt) and nxt > list and mp >= (nxt - list) // 4 then return nil end -- past the group's list (the lists are back to back)
  local h = m.read32(list + mp * 4)
  return rom(h) and h or nil
end

-- The items on the map: { kind, item, qty, flag } in event order (the balls first)
function G:_items(h)
  local m, out = self.mem, {}
  local ev = m.read32(h + 4)
  if not rom(ev) then return out end
  local function u16(a) return m.read8(a) | m.read8(a + 1) << 8 end -- script bytes are not aligned
  local objs, bgs = m.read32(ev + 4), m.read32(ev + 16)
  if rom(objs) then
    for i = 0, math.min(m.read8(ev), M.MAX_EVENTS) - 1 do
      local o = objs + i * 24
      local s = m.read32(o + 16)
      if m.read8(o + 1) == M.ITEM_BALL_GFX and rom(s) and m.read8(s) == 0x1A and u16(s + 1) == 0x8000
        and m.read8(s + 5) == 0x1A and u16(s + 6) == 0x8001 and m.read8(s + 10) == 0x09 and m.read8(s + 11) == 1 then
        out[#out + 1] = { M.BALL, u16(s + 3), u16(s + 8), m.read16(o + 20) }
      elseif m.read8(o + 1) == M.ITEM_BALL_GFX and rom(s) and m.read8(s) == 0x23 and m.read8(s + 5) == 0x1A
        and u16(s + 6) == 0x8000 and u16(s + 8) == 0x800D and m.read8(s + 10) == 0x1A and u16(s + 11) == 0x8001
        and u16(s + 13) == 0x8009 and m.read8(s + 15) == 0x09 and m.read8(s + 16) == 1 then
        -- the expansion's one item-ball script (callnative GetItemBallIdAndAmountFromTemplate; finditem VAR_RESULT VAR_0x8009):
        -- the item is the object's trainerRange_berryTreeId (+14), the quantity its movementRangeX (+10, low nibble; 0 is 1)
        local q = m.read8(o + 10) & 0x0F
        out[#out + 1] = { M.BALL, m.read16(o + 14), q > 0 and q or 1, m.read16(o + 20) }
      end
    end
  end
  if rom(bgs) and M.HIDDEN and M.HIDDEN_START then
    for i = 0, math.min(m.read8(ev + 3), M.MAX_EVENTS) - 1 do
      local b = bgs + i * 12
      if m.read8(b + 5) == M.HIDDEN then
        local off, qty = m.read16(b + 10), 1
        if M.PACKED then off, qty = m.read8(b + 10), m.read8(b + 11) & 0x7F end
        out[#out + 1] = { M.HIDDEN_KIND, m.read16(b + 8), qty, M.HIDDEN_START + off }
      end
    end
  end
  return out
end

-- Which of the tables by the hour the game reads now (its index in WILD_MORE); 0 on a game without them
function G:_hour_table()
  local c = M.WILD_CLOCK
  if not (c and M.WILD_MORE) then return 0 end
  local hour = self.mem.read8(c.at)
  return (hour >= c.from and hour <= c.to) and 2 or 1
end

-- The map's entry in the header table at `head`, or nil; the first one (Altering Cave and the Tanoby Ruins have more: the game takes the first)
function G:_wild_entry(head, g, mp)
  local m = self.mem
  for i = 0, M.MAX_HEADERS - 1 do
    local e = head + i * M.WILD_BYTES
    local eg = m.read8(e)
    if eg == 0xFF then return nil end
    if eg == g and m.read8(e + 1) == mp then return e end
  end
end

-- The wild tables of the map at the hour table `period` (0: none): { method, rate, slots = { { species, min, max, slot } } } per
-- method present. As the game looks them up: the table of the hour, and for a method it has no pointer for, gWildMonHeaders
function G:_wild(g, mp, period)
  local m, out = self.mem, {}
  if not M.WILD_HEADERS then return out end
  local usual = self:_wild_entry(M.WILD_HEADERS, g, mp)
  local timed = period ~= 0 and self:_wild_entry(M.WILD_MORE[period], g, mp) or nil
  for _, d in ipairs(M.METHODS) do
    local info = timed and m.read32(timed + d[2]) or 0
    if info == 0 and usual then info = m.read32(usual + d[2]) end
    local list = rom(info) and m.read32(info + 4)
    if list and rom(list) then
      local slots = {}
      for s = d[4], d[4] + d[3] - 1 do
        local a = list + s * 4
        local sp, lo, hi = m.read16(a + 2), m.read8(a), m.read8(a + 1)
        if sp >= 1 and sp < M.SPECIES and lo >= 1 and hi <= 100 then slots[#slots + 1] = { sp, math.min(lo, hi), math.max(lo, hi), s - d[4] + 1 } end
      end
      if #slots > 0 then out[#out + 1] = { method = d[1], rate = m.read8(info), slots = slots } end
    end
  end
  return out
end

-- Shops and gifts. The same reading as tools/guide-ref.mjs (a test compares them):
-- every root script of the map (people, signs, coord events) is walked through its calls and branches, command by command, with the
-- lengths of data/<id>/scriptops.lua; nothing is run. A gift is "plain" when the only conditions on the way to it are the received
-- flag the script sets itself after giving (the guard) and the player's own answers; any other condition makes it "may give".
local function name_of()
  local t = {}
  for n, o in pairs(S.op) do t[o] = n end
  return t
end
local function set(list) local t = {} for _, v in ipairs(list) do t[v] = true end return t end
local OPN = has_s and name_of() or {}
local STOP = has_s and set(S.stop) or {}
local ROOMSP = has_s and set(S.room) or {}
local BPSP = has_s and set(S.bp or {}) or {} -- the specials that take Battle Frontier points (TakeFrontierBattlePoints)
local DIALOG = { yesno = true, multi = true, room = true } -- results that are the player's answers or a bag / party room check
local RSOPS = set({ "checkitem", "checkitemtype", "checkpcitem", "checkdecor", "checkdecorspace", "checkpartymove", "getpartysize",
  "random", "checkmoney", "checkcoins", "getplayerxy", "getpokenewsactive" })
local MULTI = set({ "multichoice", "multichoicedefault", "multichoicegrid", "dynmultichoice" })

-- Byte reads through 128-byte pages (a walk reads many nearby bytes)
local function reader(mem)
  local pages = {}
  local function r8(a)
    local base = a - a % 128
    local pg = pages[base]
    if pg == nil then pg = mem.readRange(base, 128) or false; pages[base] = pg end
    return pg and pg:byte(a - base + 1) or 0
  end
  local function r16(a) return r8(a) | r8(a + 1) << 8 end
  local function r32(a) return r8(a) | r8(a + 1) << 8 | r8(a + 2) << 16 | r8(a + 3) << 24 end
  return r8, r16, r32
end

-- Script vars the walker tracks as constants (the same as tools/guide-ref.mjs): a var the script sets (setvar, a copy of a
-- known var, addvar / subvar) holds a known value until something else writes it. A compare of two known values decides its branch,
-- and a gift item, quantity or decoration read from a var resolves when the var is known. A compare on a copy of the facing, of a
-- dialog result or of the player's gender is the player's own, not story state. Vars, origins and flags are never changed in place:
-- every change makes a new table, so a state pushed on the stack keeps its own.
local VAR_FACING, VAR_LAST_TALKED = 0x800C, 0x800F
local PLAYER = { facing = true, talked = true, gender = true }
local STORY_TRACKED = { [0x4002] = true } -- the story vars (0x4000-0x7FFF) tracked: a shop counter's menu choice (the others multiply the states)
local RET_MAX = 4 -- calls nested deeper than this are stepped over

local function copy(st)
  return { a = st.a, cons = st.cons, vars = st.vars, org = st.org, flags = st.flags, ret = st.ret, bp = st.bp, last = st.last, rs = st.rs }
end

-- t with key k set to v (nil removes it); a story var that is not tracked is never kept
local function with(t, k, v)
  if v == nil or (k >= 0x4000 and k < 0x8000 and not STORY_TRACKED[k]) then
    if t[k] == nil then return t end
    local n = {}
    for x, y in pairs(t) do if x ~= k then n[x] = y end end
    return n
  end
  if t[k] == v then return t end
  local n = {}
  for x, y in pairs(t) do n[x] = y end
  n[k] = v
  return n
end

-- t without the keys lo..hi
local function drop(t, lo, hi)
  local n, any = {}, false
  for x, y in pairs(t) do
    if x >= lo and x <= hi then any = true else n[x] = y end
  end
  return any and n or t
end

local function tkey(t)
  local ks = {}
  for k in pairs(t) do ks[#ks + 1] = k end
  if #ks == 0 then return "" end
  table.sort(ks)
  for i, k in ipairs(ks) do ks[i] = k .. "=" .. tostring(t[k]) end
  return table.concat(ks, ",")
end

local function cmp_sign(x, y) return x < y and -1 or x > y and 1 or 0 end

-- Whether goto_if / call_if with condition cond (0 LT, 1 EQ, 2 GT, 3 LE, 4 GE, 5 NE) is taken after a compare with sign c; nil for another
local function taken(c, cond)
  if cond == 0 then return c < 0 elseif cond == 1 then return c == 0 elseif cond == 2 then return c > 0
  elseif cond == 3 then return c <= 0 elseif cond == 4 then return c >= 0 elseif cond == 5 then return c ~= 0 end
  return nil
end

-- The constraints a goto_if / call_if puts on the taken and the fall-through path, from the last comparison
local function branch_cons(last, cond)
  if not last then return { "?" }, { "?" } end
  if last.k == "cmp" then return { "?" }, { "?" }
  elseif last.k == "flag" then
    local on = cond == 1
    return { string.format("f%s%d", on and "+" or "-", last.id) }, { string.format("f%s%d", on and "-" or "+", last.id) }
  elseif last.k == "res" then
    local c = (DIALOG[last.src] or PLAYER[last.src]) and {} or { "r" .. last.src }
    return c, c
  elseif last.k == "var" then
    local c = { (last.id >= 0x4000 and last.id < 0x8000 and "v%d" or "s%x"):format(last.id) }
    return c, c
  end
  local c = { "t" .. last.k }
  return c, c
end

local function add_cons(cons, l)
  local out = {}
  for i, x in ipairs(cons) do out[i] = x end
  for _, x in ipairs(l) do
    local dup = false
    for _, y in ipairs(cons) do if y == x then dup = true break end end
    if not dup then out[#out + 1] = x end
  end
  return out
end

-- Walks one root script: returns { gifts = { {a, kind, item, qty, species, level, bp, ctxs} }, marts = { list }, decos = { list },
-- flags = { [id] = true } }. A gift with bp set is a Battle Frontier point-shop purchase (kind item, or decor for a decoration).
local function walk_once(r8, r16, r32, root, coarse)
  local gifts, gorder, marts, mseen, decos, dseen, setflags, seen = {}, {}, {}, {}, {}, {}, {}, {}
  local stack = { { a = root, cons = {}, vars = {}, org = {}, flags = {}, ret = {}, bp = nil, last = false, rs = "unknown" } }
  local states = 0
  local function give(g, st)
    local k = table.concat({ g.kind, g.a, tostring(g.item or g.species), tostring(g.qty or g.level or "") }, ":")
    local e = gifts[k]
    if not e then e = g; e.ctxs = {}; e.n = #gorder + 1; gifts[k] = e; gorder[#gorder + 1] = e end
    if #e.ctxs < M.WALK_CTXS then e.ctxs[#e.ctxs + 1] = st.cons end
  end
  -- the last result changed: a constant held for it is stale
  local function result(st, src)
    st.rs, st.vars, st.org = src, with(st.vars, M.VAR_RESULT, nil), with(st.org, M.VAR_RESULT, nil)
  end
  -- an item or decoration was added: the vars that named it (and the points it cost) are done with
  local function spent(st)
    st.bp, st.vars = nil, with(with(st.vars, 0x8008, nil), 0x8009, nil)
  end
  local function val(st, v) if v < 0x4000 then return v end return st.vars[v] end
  -- the callee of a call / call_if: a frame to come back to, unless this call is nested too deep or is a recursion
  local function frame(st, t, ret_at)
    if #st.ret >= RET_MAX then return st.ret end
    for _, f in ipairs(st.ret) do if f.t == t then return st.ret end end
    local n = {}
    for i, f in ipairs(st.ret) do n[i] = f end
    n[#n + 1] = { a = ret_at, t = t, cons = st.cons, last = st.last }
    return n
  end
  while #stack > 0 and states < M.WALK_STATES do
    local st = table.remove(stack)
    local a = st.a
    for _ = 1, M.WALK_STEPS do
      local last = st.last
      local rk = {}
      for i, f in ipairs(st.ret) do rk[i] = f.a end
      local key = table.concat({ a, coarse and "" or table.concat(st.cons, ","), tkey(st.vars), tkey(st.org), tkey(st.flags), table.concat(rk, ">"),
        tostring(st.bp), last and (last.k .. tostring(last.id or last.src or last.c or "")) or "", st.rs }, "|")
      if seen[key] then break end
      seen[key] = true
      states = states + 1
      if not rom(a) then break end
      local op = r8(a)
      local name = OPN[op]
      local len = S.len[op + 1]
      if len == 0 and not name then break end
      if name == "return" and #st.ret > 0 then
        -- back to the caller: what the callee did to the vars stays, its conditions do not
        local f = st.ret[#st.ret]
        local n = {}
        for i = 1, #st.ret - 1 do n[i] = st.ret[i] end
        st.ret, st.cons, st.last = n, f.cons, f.last
        a = f.a
        goto continue
      end
      if STOP[op] then break end
      -- a goto_if / call_if after a compare: the target is followed when the compare says so; for two known values only the path the
      -- game takes. Otherwise both are followed, each with its constraint: a flag test gives 1 when set, 0 when not
      if name == "trainerbattle" then
        local t = S.tb[r8(a + 1)]
        if not t then break end
        len = 6 + 4 * t[1]
        if t[2] >= 0 then
          local c = copy(st); c.a = r32(a + 6 + 4 * t[2]); c.last = false
          stack[#stack + 1] = c
        end
        result(st, "multi")
      elseif name == "goto" then
        a = r32(a + 1)
        goto continue
      elseif name == "call" then
        local t = r32(a + 1)
        local ret = frame(st, t, a + len)
        if ret ~= st.ret then st.ret = ret; a = t; goto continue end
      elseif name == "goto_if" or name == "call_if" then
        local target, cond = r32(a + 2), r8(a + 1)
        local L = st.last
        local c = copy(st) -- the state the callee / taken path starts from
        if name == "call_if" then c.ret = frame(st, target, a + len) end
        c.a = target
        local t = L and L.k == "cmp" and taken(L.c, cond)
        if L and L.k == "cmp" and t ~= nil then
          if t then
            if name == "goto_if" then a = target; goto continue end
            stack[#stack + 1] = c
          end
        else
          local tk, fall = branch_cons(L, cond)
          c.cons = add_cons(st.cons, tk)
          stack[#stack + 1] = c
          if name == "goto_if" then st.cons = add_cons(st.cons, fall) end
        end
      elseif name == "callstd" or name == "gotostd" then
        local id = r8(a + 1)
        if id == 0 then
          local item, qty = st.vars[0x8000], st.vars[0x8001]
          if item and qty and item < 0x4000 and qty < 0x4000 then give({ a = a, kind = "item", item = item, qty = qty }, st) end
        elseif id == 5 then
          result(st, "yesno")
        end
        if name == "gotostd" then break end
      elseif name == "setvar" or name == "setorcopyvar" then
        local v, x = r16(a + 1), r16(a + 3)
        local cp = name == "setorcopyvar" and x >= 0x4000
        st.vars = with(st.vars, v, cp and st.vars[x] or (not cp and x or nil))
        local o = nil
        if cp then if x == M.VAR_RESULT then o = st.rs else o = st.org[x] end end
        st.org = with(st.org, v, o)
      elseif name == "copyvar" then
        local v, x = r16(a + 1), r16(a + 3)
        local o = x == M.VAR_RESULT and st.rs or x == VAR_FACING and "facing" or x == VAR_LAST_TALKED and "talked" or st.org[x]
        st.vars, st.org = with(st.vars, v, st.vars[x]), with(st.org, v, o)
      elseif name == "addvar" or name == "subvar" then
        local v, x = r16(a + 1), r16(a + 3)
        local cur = not (v >= 0x4000 and v < 0x8000) and st.vars[v] or nil -- a story-var counter is not tracked
        local nv = cur ~= nil and ((name == "addvar" and cur + x or cur - x) & 0xffff) or nil
        st.vars, st.org = with(st.vars, v, nv), with(st.org, v, nil)
      elseif name == "additem" then
        local item, qty = val(st, r16(a + 1)), val(st, r16(a + 3))
        if item and qty and item < 0x4000 and qty < 0x4000 then give({ a = a, kind = "item", item = item, qty = qty, bp = st.bp }, st) end
        result(st, "room"); spent(st)
      elseif name == "adddecoration" then
        -- only a Battle Frontier point purchase is kept: a decoration won at the Game Corner is a coin prize
        local item = val(st, r16(a + 1))
        if st.bp and item and item > 0 and item < 0x4000 then give({ a = a, kind = "decor", item = item, qty = 1, bp = st.bp }, st) end
        result(st, "room"); spent(st)
      elseif name == "waitstate" then
        -- the script waits for a menu or a window: what it was given in 0x8004..0x8009 is consumed there
        st.vars, st.org = drop(st.vars, 0x8004, 0x8009), drop(st.org, 0x8004, 0x8009)
      elseif name == "special" then
        -- TakeFrontierBattlePoints: what follows on this path is paid in points; the cost was copied to 0x8004 just before
        if BPSP[r16(a + 1)] then st.bp = st.vars[0x8004] or 0 end
        -- a special takes its arguments in 0x8004..0x8007 and may leave its answer there: those are no longer known
        st.vars, st.org = drop(st.vars, 0x8004, 0x8007), drop(st.org, 0x8004, 0x8007)
      elseif name == "givemon" then
        local sp = r16(a + 1)
        if sp < 0x4000 and sp > 0 then give({ a = a, kind = "mon", species = sp, level = r8(a + 3) }, st) end
        result(st, "room")
      elseif name == "giveegg" then
        local sp = r16(a + 1)
        if sp < 0x4000 and sp > 0 then give({ a = a, kind = "egg", species = sp }, st) end
        result(st, "room")
      elseif name == "pokemart" then
        local list = r32(a + 1)
        if rom(list) and not mseen[list] then mseen[list] = true; marts[#marts + 1] = list end
      elseif name == "pokemartdecoration" or name == "pokemartdecoration2" then
        local list = r32(a + 1)
        if rom(list) and not dseen[list] then dseen[list] = true; decos[#decos + 1] = list end
      elseif name == "setflag" or name == "clearflag" then
        local f = r16(a + 1)
        if name == "setflag" then setflags[f] = true end
        local n = {}
        for x, y in pairs(st.flags) do n[x] = y end
        n[f] = name == "setflag" and 1 or 0
        st.flags = n
      elseif name == "checkflag" then
        local f = r16(a + 1)
        local known = st.flags[f]
        st.last = known ~= nil and { k = "cmp", c = cmp_sign(known, 1) } or { k = "flag", id = f }
      elseif name == "compare_var_to_value" or name == "compare_var_to_var" then
        local v, x = r16(a + 1), r16(a + 3)
        local lhs = st.vars[v]
        local rhs = name == "compare_var_to_value" and x or st.vars[x]
        local o = v == M.VAR_RESULT and st.rs or v == VAR_FACING and "facing" or v == VAR_LAST_TALKED and "talked" or st.org[v]
        if lhs ~= nil and rhs ~= nil then st.last = { k = "cmp", c = cmp_sign(lhs, rhs) }
        elseif o ~= nil then st.last = { k = "res", src = o }
        else st.last = { k = "var", id = v } end
      elseif name == "checktrainerflag" then
        st.last = { k = "trainer" }
      elseif name == "yesnobox" then
        result(st, "yesno")
      elseif MULTI[name] then
        result(st, "multi")
      elseif name == "checkitemspace" then
        result(st, "room")
      elseif name == "specialvar" then
        local dst, idx = r16(a + 1), r16(a + 3)
        local src = ROOMSP[idx] and "room" or ("special" .. idx)
        -- the answer lands in dst: only a compare of VAR_RESULT itself reads the last result
        if dst == M.VAR_RESULT then result(st, src)
        else st.vars, st.org = with(st.vars, dst, nil), with(st.org, dst, src) end
      elseif name == "checkplayergender" then
        result(st, "gender")
      elseif RSOPS[name] then
        result(st, name)
      end
      if len == 0 then break end
      a = a + len
      ::continue::
    end
  end
  return { gifts = gorder, marts = marts, decos = decos, flags = setflags, truncated = states >= M.WALK_STATES }
end

-- A root that reaches the state cap is walked again "coarse" (conditions left out of the state key); what only that pass finds is added
-- as a "may give" (its path conditions are unknown), never as a proof. Mirrors walkOnce in tools/guide-ref.mjs.
local function walk(r8, r16, r32, root)
  local w = walk_once(r8, r16, r32, root, false)
  if not w.truncated then return w end
  local c = walk_once(r8, r16, r32, root, true)
  local function gk(g) return table.concat({ g.kind, g.a, tostring(g.item or g.species), tostring(g.qty or g.level or "") }, ":") end
  local have, ml, dl = {}, {}, {}
  for _, g in ipairs(w.gifts) do have[gk(g)] = true end
  for _, l in ipairs(w.marts) do ml[l] = true end
  for _, l in ipairs(w.decos) do dl[l] = true end
  for _, g in ipairs(c.gifts) do
    if not have[gk(g)] then g.ctxs = { { "?" } }; g.n = #w.gifts + 1; w.gifts[#w.gifts + 1] = g end
  end
  for _, l in ipairs(c.marts) do if not ml[l] then w.marts[#w.marts + 1] = l end end
  for _, l in ipairs(c.decos) do if not dl[l] then w.decos[#w.decos + 1] = l end end
  for f in pairs(c.flags) do w.flags[f] = true end
  return w
end

-- Whether a gift is "may give" and its received flag. A path with no condition beyond the guard flag (the received flag the script
-- itself sets) and the player's own answers proves the gift: it is "may" only when every path the walker found is conditional.
local function classify(g, flags)
  local guard, may = nil, #g.ctxs > 0
  for _, cons in ipairs(g.ctxs) do
    local mine, clean = nil, true
    for _, c in ipairs(cons) do
      local sign, id = c:match("^f([+-])(%d+)$")
      if sign == "-" and flags[tonumber(id)] then
        mine = mine or tonumber(id)
      else
        clean = false
      end
    end
    if clean then may = false end
    guard = guard or mine
  end
  return may, guard
end

-- The scripts of the map with header h a player can start: { script, the hide flag of its person or 0 }
local function roots_of(r8, r16, r32, h)
  local roots = {}
  local ev = r32(h + 4)
  if not rom(ev) then return roots end
  local nobj, ncoord, nbg = r8(ev), r8(ev + 2), r8(ev + 3)
  local pobj, pcoord, pbg = r32(ev + 4), r32(ev + 12), r32(ev + 16)
  if rom(pobj) then
    for i = 0, math.min(nobj, M.ROOT_MAX) - 1 do
      local o = pobj + i * 24
      local s = r32(o + 16)
      if rom(s) then roots[#roots + 1] = { s, r16(o + 20) } end
    end
  end
  if rom(pbg) then
    for i = 0, math.min(nbg, M.ROOT_MAX) - 1 do
      local b = pbg + i * 12
      local s = r32(b + 8)
      if r8(b + 5) <= M.BG_SCRIPT_MAX and rom(s) then roots[#roots + 1] = { s, 0 } end
    end
  end
  if rom(pcoord) then
    for i = 0, math.min(ncoord, M.ROOT_MAX) - 1 do
      local s = r32(pcoord + i * 16 + 12)
      if rom(s) then roots[#roots + 1] = { s, 0 } end
    end
  end
  return roots
end

-- The commands that end a path, those that take the player's money, coins or items, and the vars a save keeps (the first 16 are a
-- map's temporaries, as the first 0x20 flags are)
local function opset(...)
  local t = {}
  for _, n in ipairs({ ... }) do
    local o = has_s and S.op[n]
    if o then t[o] = true end
  end
  return t
end
local ENDS = opset("end", "return", "endram", "returnram", "gotostd", "gotopostbattlescript", "gotobeatenscript")
local PAYS = opset("removeitem", "removemoney", "removecoins")
local WRITES = opset("setvar", "setorcopyvar", "copyvar", "addvar", "subvar")
local KEPT_FLAG, KEPT_VAR, FLAGS_END, VARS_END = 0x20, 0x4010, 0x4000, 0x8000

-- Every command a script can reach: the Pokemon it gives ({ species, level }; species >= 0x4000 = read from a var) and whether it
-- sells them: it takes a payment and leaves no flag, var or removed object to say it was run (a flag the script also clears is one
-- of its own screen's, not a mark: Radical Red's counters). What cannot be read is not sold.
local function deal(r8, r16, r32, root)
  local gives, paid, kept, set, cleared = {}, false, false, {}, {}
  local seen, stack, n = {}, { root }, 0
  while #stack > 0 do
    local a = table.remove(stack)
    while rom(a) and not seen[a] do
      seen[a], n = true, n + 1
      if n > M.WALK_STATES then return gives, false end
      local op = r8(a)
      local name, len = OPN[op], S.len[op + 1]
      if ENDS[op] then break end
      if name == "goto" then
        a = r32(a + 1)
        goto continue
      elseif name == "trainerbattle" then
        local t = S.tb[r8(a + 1)]
        if not t then kept = true break end
        len = 6 + 4 * t[1]
        if t[2] >= 0 then stack[#stack + 1] = r32(a + 6 + 4 * t[2]) end
      elseif len == 0 then
        kept = true
        break
      elseif name == "call" then
        stack[#stack + 1] = r32(a + 1)
      elseif name == "goto_if" or name == "call_if" then
        stack[#stack + 1] = r32(a + 2)
      elseif name == "givemon" then
        gives[#gives + 1] = { r16(a + 1), r8(a + 3) }
      elseif name == "setflag" then
        set[r16(a + 1)] = true
      elseif name == "clearflag" then
        cleared[r16(a + 1)] = true
      elseif name == "removeobject" then
        kept = true -- the engine sets the object's own flag
      elseif WRITES[op] then
        local v = r16(a + 1)
        kept = kept or v >= KEPT_VAR and v < VARS_END
      elseif PAYS[op] or name == "special" and BPSP[r16(a + 1)] then
        paid = true
      end
      a = a + len
      ::continue::
    end
  end
  for f in pairs(set) do
    kept = kept or f >= KEPT_FLAG and f < FLAGS_END and not cleared[f]
  end
  return gives, paid and not kept
end

--- Every place the scripts of map (g, mp) give a Pokemon, one per script and give command: { species (>= 0x4000: read from a
--- var), level, sold = that script sells it (deal) }.
---@param mem table memory reader
---@param g integer map group
---@param mp integer map number
---@return table[]
function M.givers(mem, g, mp)
  local out = {}
  local h = has_s and S.op.removecoins and G._header({ mem = mem }, g, mp)
  if not h then return out end
  local r8, r16, r32 = reader(mem)
  local done = {}
  for _, r in ipairs(roots_of(r8, r16, r32, h)) do
    if not done[r[1]] then
      done[r[1]] = true
      local gives, sold = deal(r8, r16, r32, r[1])
      for _, gv in ipairs(gives) do out[#out + 1] = { species = gv[1], level = gv[2], sold = sold } end
    end
  end
  return out
end

--- Whether the Pokemon a script of map (g, mp) has just given (`species` at `level`) is one sold as often as the player pays for it
--- (a prize counter's), so it is the buyer's alone. Read from the map's own scripts: every one that can give it takes a payment and
--- marks nothing (those that name the species; with none, those that give it from a var). false when none of them is found to give it
--- (a map script, another engine's give command): it is shared as ever.
---@param mem table memory reader
---@param g integer map group
---@param mp integer map number
---@param species integer
---@param level integer
---@return boolean
function M.sold_again(mem, g, mp, species, level)
  local named, unnamed = {}, {}
  for _, gv in ipairs(M.givers(mem, g, mp)) do
    local list = gv.level == level and (gv.species == species and named or gv.species >= FLAGS_END and unnamed)
    if list then list[#list + 1] = gv.sold end
  end
  local found = #named > 0 and named or unnamed
  for _, sold in ipairs(found) do
    if not sold then return false end
  end
  return #found > 0
end

-- The shops and gifts of the map with header h: { marts = { { item ids } }, gifts = { { k, id, q, guard, may, hide } } }. The gifts of
-- one kind, id and quantity (or level) merge across the map's people: may only when every give site is conditional, guard = the first
-- received flag found, hide = 0 when one of the people who give it is always there, else the first one's hide flag.
function G:_shops_gifts(h)
  local out = { marts = {}, decos = {}, points = {}, gifts = {} }
  if not has_s then return out end
  local m = self.mem
  local r8, r16, r32 = reader(m)
  local roots = roots_of(r8, r16, r32, h)
  local seen_mart, seen_point, by_key = {}, {}, {}
  local function list_of(list)
    local items = {}
    for k = 0, M.MART_MAX - 1 do
      local it = r16(list + k * 2)
      if it == 0 then break end
      items[#items + 1] = it
    end
    return items
  end
  for _, r in ipairs(roots) do
    local w = walk(r8, r16, r32, r[1])
    for _, list in ipairs(w.marts) do
      if not seen_mart[list] then
        seen_mart[list] = true
        out.marts[#out.marts + 1] = list_of(list)
      end
    end
    for _, list in ipairs(M.DECORATIONS and w.decos or {}) do
      if not seen_mart[list] then
        seen_mart[list] = true
        out.decos[#out.decos + 1] = list_of(list)
      end
    end
    table.sort(w.gifts, function(x, y) if x.a ~= y.a then return x.a < y.a end return x.n < y.n end) -- script order, then the order found
    for _, g in ipairs(w.gifts) do
      if g.bp ~= nil then
        local pk = g.kind .. ":" .. g.item
        if not seen_point[pk] then
          seen_point[pk] = true
          out.points[#out.points + 1] = { k = g.kind, id = g.item, cost = g.bp }
        end
        goto next_gift
      end
      if g.kind == "decor" then goto next_gift end
      do
      local may, guard = classify(g, w.flags)
      local kind = g.kind == "item" and M.GIFT_ITEM or g.kind == "mon" and M.GIFT_MON or M.GIFT_EGG
      local id = g.item or g.species
      local q = g.qty or g.level or 0
      local key = kind .. ":" .. id .. ":" .. q
      local e = by_key[key]
      if not e then
        e = { k = kind, id = id, q = q, may = true }
        by_key[key] = e
        out.gifts[#out.gifts + 1] = e
      end
      e.guard = e.guard or guard
      e.may = e.may and may
      if e.hide == nil then e.hide = r[2] elseif e.hide == 0 or r[2] == 0 then e.hide = 0 end
      end
      ::next_gift::
    end
  end
  return out
end

-- The static part of a map (cached), or false when the ROM has no such map
function G:_map(g, mp)
  local key = g * 256 + mp
  local c = self.maps[key]
  if c ~= nil then return c end
  local h = self:_header(g, mp)
  c = false
  if h then
    local sec = self.mem.read8(h + challenge.MAPSEC)
    local sg = self:_shops_gifts(h)
    c = { sec = sec, name = self:_area_name(sec), items = self:_items(h), wild = {}, marts = sg.marts, decos = sg.decos, points = sg.points, gifts = sg.gifts }
  end
  self.maps[key] = c
  return c
end

-- One method's table per species: { s = species, n = name, lo, hi, p = percent of the method's encounters }, the likeliest first.
-- even: the "every slot equally likely" rule is on.
function G:_species(w, even)
  local rates, by, order = M.RATES[w.method] or {}, {}, {}
  local n = #(M.RATES[w.method] or {})
  for _, sl in ipairs(w.slots) do
    local sp = sl[1]
    local share = even and n > 0 and 100 / n or (rates[sl[4]] or 0)
    local e = by[sp]
    if not e then
      e = { s = sp, n = self:_species_name(sp), lo = sl[2], hi = sl[3], p = 0 }
      by[sp], order[#order + 1] = e, e
    end
    e.lo, e.hi, e.p = math.min(e.lo, sl[2]), math.max(e.hi, sl[3]), e.p + share
  end
  for _, e in ipairs(order) do e.p = math.floor(e.p + 0.5) end
  table.sort(order, function(a, b) if a.p ~= b.p then return a.p > b.p end return a.s < b.s end)
  return order
end

--- The guide of map (group, map): { g, m, sec, a = area name, sp = spent (only when the rule is on), it = { { k, i, q, n, c } },
--- en = { { m = method, r = rate, s = { species rows } } } }, or nil when the ROM has no such map. opts: first (Challenge Mode's
--- one encounter per area is on), even, own (the game's own species randomizer is on: v.own, the tables are not what appears).
---@param g integer map group
---@param mp integer map number
---@param opts table?
---@return table? view
function G:view(g, mp, opts)
  if math.type(g) ~= "integer" or math.type(mp) ~= "integer" then return nil end
  local c = self:_map(g, mp)
  if not c then return nil end
  opts = opts or {}
  local v = { g = g, m = mp, sec = c.sec, a = c.name, it = {}, en = {} }
  if opts.first then v.sp = challenge.area_seen(self.save, c.sec) == true end
  if opts.own then v.own = 1 end
  for _, it in ipairs(c.items) do
    local got = it[4] ~= 0 and self.save:flag(it[4]) == 1
    v.it[#v.it + 1] = { k = it[1], i = it[2], q = it[3], n = self:_item_name(it[2]), c = got and 1 or 0 }
  end
  v.sh, v.gf = {}, {}
  for _, mart in ipairs(c.marts) do
    local row = {}
    for _, it in ipairs(mart) do
      local price = M.ITEMS and it <= M.ITEM_MAX and self.mem.read16(M.ITEMS + it * M.ITEM_BYTES + M.PRICE) or 0
      row[#row + 1] = { i = it, p = price, n = self:_item_name(it) }
    end
    v.sh[#v.sh + 1] = row
  end
  -- Emerald's decoration shops: the same rows, with the decoration's own name and price
  for _, deco in ipairs(c.decos) do
    local row = {}
    for _, d in ipairs(deco) do
      local price = M.DECORATIONS and d <= M.DECOR_MAX and self.mem.read16(M.DECORATIONS + d * M.DECOR_BYTES + M.DECOR_PRICE) or 0
      row[#row + 1] = { i = d, p = price, n = self:_decor_name(d), d = 1 }
    end
    v.sh[#v.sh + 1] = row
  end
  -- what a Battle Frontier point counter sells: one more shop, priced in points (u = 1)
  if #c.points > 0 then
    local row = {}
    for _, pt in ipairs(c.points) do
      local isd = pt.k == "decor"
      row[#row + 1] = { i = pt.id, p = pt.cost, u = 1, d = isd and 1 or nil, n = isd and self:_decor_name(pt.id) or self:_item_name(pt.id) }
    end
    v.sh[#v.sh + 1] = row
  end
  for _, g in ipairs(c.gifts) do
    local e = { k = g.k, i = g.id, q = g.q, n = g.k == M.GIFT_ITEM and self:_item_name(g.id) or self:_species_name(g.id) }
    if g.guard then e.c = self.save:flag(g.guard) == 1 and 1 or 0 end
    if g.may or (g.hide ~= 0 and self.save:flag(g.hide) == 1) then e.m = 1 end
    v.gf[#v.gf + 1] = e
  end
  -- the hour moves while the map stays: its tables are kept one per table of the hour
  local period = self:_hour_table()
  c.wild[period] = c.wild[period] or self:_wild(g, mp, period)
  for _, w in ipairs(c.wild[period]) do v.en[#v.en + 1] = { m = w.method, r = w.rate, s = self:_species(w, opts.even) } end
  return v
end

return M
