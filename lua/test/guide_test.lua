-- SPDX-License-Identifier: GPL-3.0-or-later

-- The route guide (lib/guide.lua): items, wild tables, collected and spent marks, read only
local F = require("test.fake")
local guide = require("lib.guide")
local save = require("lib.save")
local challenge = require("lib.challenge")
local trade = require("lib.trade")
local Coop = require("lib.coop")
local T = {}

local ROUTE101 = 0x08F11200 -- F.world's map header of (0, 16)
local EVENTS, OBJS, BGS, SCRIPTS = 0x08F14000, 0x08F14100, 0x08F14400, 0x08F14800
local WILD, INFO, SLOTS = guide.WILD_HEADERS, 0x08F15400, 0x08F15800
local BALL_FLAG = 0x3E8

local function text(m, a, s)
  local t = trade.text(s) .. string.char(0xFF)
  for k = 1, #t do m.write8(a + k - 1, t:byte(k)) end
end

local function finditem(m, a, item, qty)
  m.write8(a, 0x1A); m.write8(a + 1, 0x00); m.write8(a + 2, 0x80); m.write8(a + 3, item & 0xFF); m.write8(a + 4, item >> 8)
  m.write8(a + 5, 0x1A); m.write8(a + 6, 0x01); m.write8(a + 7, 0x80); m.write8(a + 8, qty & 0xFF); m.write8(a + 9, qty >> 8)
  m.write8(a + 10, 0x09); m.write8(a + 11, 1)
end

-- Route 101 with: an item ball (Potion x2), an object with the ball graphics but another script, a person, a hidden item (offset
-- 3) and a sign; wild tables for grass (4 species over 12 slots) and fishing (old rod and super rod), plus a second entry for the
-- same map that the game never reads.
local function world()
  local env = F.rom_env()
  F.game_boot(env, 0, 16, 5, 5, 1, 0)
  F.world(env)
  local m = env.mem
  m.write32(ROUTE101 + 4, EVENTS)
  m.write8(EVENTS, 3); m.write8(EVENTS + 3, 2); m.write32(EVENTS + 4, OBJS); m.write32(EVENTS + 16, BGS)
  local objs = { { guide.ITEM_BALL_GFX, SCRIPTS, BALL_FLAG }, { guide.ITEM_BALL_GFX, SCRIPTS + 0x40, 0x3E9 }, { 7, SCRIPTS, 0 } }
  for i, o in ipairs(objs) do
    local a = OBJS + (i - 1) * 24
    m.write8(a + 1, o[1]); m.write32(a + 16, o[2]); m.write16(a + 20, o[3])
  end
  finditem(m, SCRIPTS, 13, 2)
  m.write8(SCRIPTS + 0x40, 0x0F) -- msgbox: not an item ball
  m.write8(BGS + 5, guide.HIDDEN); m.write16(BGS + 8, 4); m.write16(BGS + 10, 3)
  m.write8(BGS + 12 + 5, 0)
  -- wild: entry 0 another map, entry 1 Route 101, entry 2 Route 101 again (never read), then the end
  local function entry(i, g, mp, land, fish)
    local e = WILD + i * 20
    m.write8(e, g); m.write8(e + 1, mp); m.write32(e + 4, land); m.write32(e + 8, 0); m.write32(e + 12, 0); m.write32(e + 16, fish)
  end
  entry(0, 0, 9, INFO + 0x20, 0)
  entry(1, 0, 16, INFO, INFO + 8)
  entry(2, 0, 16, INFO + 0x20, 0)
  m.write8(WILD + 3 * 20, 0xFF)
  m.write8(INFO, 20); m.write32(INFO + 4, SLOTS)
  m.write8(INFO + 8, 30); m.write32(INFO + 12, SLOTS + 0x40)
  m.write8(INFO + 0x20, 10); m.write32(INFO + 0x24, SLOTS + 0x80)
  local land = { 261, 261, 265, 265, 261, 265, 263, 263, 261, 263, 261, 286 } -- slot -> species
  for s = 0, 11 do
    local a = SLOTS + s * 4
    m.write8(a, 2 + s % 2); m.write8(a + 1, 3 + s % 2); m.write16(a + 2, land[s + 1])
  end
  for s = 0, 9 do
    local a = SLOTS + 0x40 + s * 4
    m.write8(a, 5); m.write8(a + 1, 10); m.write16(a + 2, (s < 2 or s >= 5) and 129 or 0) -- good rod slots 2-4 empty
  end
  for s = 0, 11 do local a = SLOTS + 0x80 + s * 4; m.write8(a, 40); m.write8(a + 1, 40); m.write16(a + 2, 1) end
  for sp, name in pairs({ [261] = "POOCHYENA", [263] = "ZIGZAGOON", [265] = "WURMPLE", [286] = "MARILL", [129] = "MAGIKARP" }) do
    text(m, guide.SPECIES_NAMES + sp * 11, name)
  end
  text(m, guide.ITEMS + 13 * 44, "POTION"); text(m, guide.ITEMS + 4 * 44, "POKé BALL")
  return env, save.new(m)
end

-- A memory that fails on any write: the guide only reads
local function read_only(m)
  return setmetatable({ write8 = function() error("guide wrote memory") end, write16 = function() error("guide wrote memory") end,
    write32 = function() error("guide wrote memory") end }, { __index = m })
end

function T.a_map_lists_its_items_and_wild_tables()
  local env = world()
  local ro = read_only(env.mem)
  local g = guide.new(ro, save.new(ro))
  local v = g:view(0, 16)
  assert(v and v.a == "Route 101" and v.sec == 0x10 and v.sp == nil, "the header, no spent field with the rule off")
  assert(#v.it == 2, "one ball (the other object is not one) and one hidden item: " .. #v.it)
  local b, h = v.it[1], v.it[2]
  assert(b.k == guide.BALL and b.i == 13 and b.q == 2 and b.n == "Potion" and b.c == 0)
  assert(h.k == guide.HIDDEN_KIND and h.i == 4 and h.q == 1 and h.n == "Poké Ball" and h.c == 0)
  assert(#v.en == 3, "grass, old rod, super rod (the good rod's slots are empty): " .. #v.en)
  local land = v.en[1]
  assert(land.m == "land" and land.r == 20 and #land.s == 4)
  -- Poochyena slots 0,1,4,8,10: 20+20+10+4+1 = 55; Wurmple 2,3,5: 30; Zigzagoon 6,7,9: 14; Marill 11: 1
  local want = { { 261, 55 }, { 265, 30 }, { 263, 14 }, { 286, 1 } }
  for i, w in ipairs(want) do assert(land.s[i].s == w[1] and land.s[i].p == w[2], "land row " .. i) end
  assert(land.s[1].n == "Poochyena" and land.s[1].lo == 2 and land.s[1].hi == 4, "levels 2-3 and 3-4")
  assert(v.en[2].m == "old" and v.en[2].r == 30 and v.en[2].s[1].p == 100 and v.en[2].s[1].lo == 5 and v.en[2].s[1].hi == 10)
  assert(v.en[3].m == "super" and v.en[3].s[1].p == 100)
  assert(g:view(0, 9).en[1].s[1].s == 1, "Littleroot has its own entry")
  assert(g:view(0, 18).it[1] == nil and #g:view(0, 18).en == 0, "a map without events or wild table: empty")
  assert(g:view(5, 5) == nil and g:view(99, 0) == nil and g:view(0, 300) == nil, "no such map")
end

function T.collected_items_follow_their_flags_on_every_look()
  local env, s = world()
  local g = guide.new(env.mem, s)
  assert(g:view(0, 16).it[1].c == 0)
  F.set_flag(env, BALL_FLAG)
  F.set_flag(env, guide.HIDDEN_START + 3)
  local v = g:view(0, 16)
  assert(v.it[1].c == 1 and v.it[2].c == 1, "both picked up")
end

function T.the_area_is_spent_only_with_the_rule_on()
  local env, s = world()
  local g = guide.new(env.mem, s)
  assert(g:view(0, 16, { first = true }).sp == false)
  challenge.area_mark(s, 0x10)
  assert(g:view(0, 16, { first = true }).sp == true)
  assert(g:view(0, 16).sp == nil, "rule off: no mark")
end

function T.even_slots_split_the_method_evenly()
  local env, s = world()
  local v = guide.new(env.mem, s):view(0, 16, { even = true })
  local want = { [261] = 42, [265] = 25, [263] = 25, [286] = 8 } -- 5, 3, 3 and 1 of 12 slots
  for _, r in ipairs(v.en[1].s) do assert(r.p == want[r.s], r.s .. " " .. r.p) end
  assert(v.en[2].s[1].p == 100)
end

-- FireRed / LeafGreen: hidden items pack the quantity into +11 with a u8 offset, and the area name comes from sMapNames
function T.packed_hidden_items_and_the_map_name_list()
  local env, s = world()
  local m = env.mem
  m.write16(BGS + 10, 0x8305) -- offset 5, quantity 3, underfoot
  local names = 0x08F16000
  local saved = { guide.PACKED, guide.MAP_NAMES, guide.NAMES_FIRST, guide.NAMES_N, guide.HIDDEN_START }
  guide.PACKED, guide.MAP_NAMES, guide.NAMES_FIRST, guide.NAMES_N, guide.HIDDEN_START = true, names, 0x58, 109, 1000
  local ok, err = pcall(function()
    m.write8(ROUTE101 + 0x14, 0x60)
    m.write32(names + (0x60 - 0x58) * 4, names + 0x200); text(m, names + 0x200, "ROUTE 1")
    local v = guide.new(m, s):view(0, 16)
    assert(v.a == "Route 1", "from the list: " .. v.a)
    assert(v.it[2].q == 3 and v.it[2].c == 0)
    F.set_flag(env, 1005)
    assert(guide.new(m, s):view(0, 16).it[2].c == 1, "flag 1000 + 5")
  end)
  guide.PACKED, guide.MAP_NAMES, guide.NAMES_FIRST, guide.NAMES_N, guide.HIDDEN_START = table.unpack(saved)
  assert(ok, err)
end

-- In a game: the portal asks (coop.extras({ rg = true })), the status line carries the guide of the map the player stands on, a
-- pickup or the rule moves its key, and nothing is there once the portal stops asking
function T.the_status_line_carries_the_guide_while_asked()
  local env = world()
  local co = Coop.new(env)
  co:_x_guide()
  assert(co:x_view() == nil, "not asked: nothing")
  co:set_extras({ rg = true })
  co:_x_guide()
  local v = co:x_view()
  assert(v and v.rg and v.rg.m == 16 and #v.rg.it == 2 and v.rg.sp == nil)
  local rev = co.x.rev
  co:_x_guide()
  assert(co.x.rev == rev, "nothing changed: the same key")
  F.set_flag(env, BALL_FLAG)
  co:_x_guide()
  assert(co.x.rev == rev + 1 and co:x_view().rg.it[1].c == 1, "picked up")
  co.pair.rules = { first_encounter = true }
  co:_x_guide()
  assert(co:x_view().rg.sp == false, "the rule on: not spent yet")
  env.mem.write32(require("data.symbols").addr.gMain + 4, 0) -- out of the overworld: the last map stays
  co:_x_guide()
  assert(co:x_view().rg.m == 16)
  co:set_extras({})
  assert(co:x_view() == nil and co.x.rg_view == nil, "off again")
end

-- ---- shops and gifts. Scripts are written with the command numbers of data/scriptops.lua (whatever ROM the tests run on)
local S = require("data.scriptops")
local SHOP_LIST, GIFT_SCRIPT, MART_SCRIPT, MON_SCRIPT = 0x08F14C00, 0x08F14900, 0x08F14A00, 0x08F14B00
local GIFT_FLAG, HIDE_FLAG, STORY_VAR = 0x400, 0x300, 0x4050

local function emit(m, a, ...)
  local at = a
  for _, b in ipairs({ ... }) do m.write8(at, b); at = at + 1 end
  return at
end
local function w16(m, a, v) m.write8(a, v & 0xFF); m.write8(a + 1, v >> 8); return a + 2 end
local function w32(m, a, v) w16(m, a, v & 0xFFFF); w16(m, a + 2, v >> 16); return a + 4 end

-- Route 101 plus three more people: A gives item 17 x2 once (guarded by GIFT_FLAG, hidden by HIDE_FLAG when set), B sells item 13
-- and 4, C gives a level 5 Pokémon only when a story var says so
local function shop_world()
  local env, s = world()
  local m = env.mem
  m.write8(EVENTS, 6)
  for i, o in ipairs({ { GIFT_SCRIPT, HIDE_FLAG }, { MART_SCRIPT, 0 }, { MON_SCRIPT, 0 } }) do
    local a = OBJS + (2 + i) * 24
    m.write8(a + 1, 7); m.write32(a + 16, o[1]); m.write16(a + 20, o[2])
  end
  local a = GIFT_SCRIPT
  a = emit(m, a, S.op.checkflag); a = w16(m, a, GIFT_FLAG)
  a = emit(m, a, S.op.goto_if, 1); a = w32(m, a, GIFT_SCRIPT + 25)
  a = emit(m, a, S.op.setvar); a = w16(m, a, 0x8000); a = w16(m, a, 17)
  a = emit(m, a, S.op.setvar); a = w16(m, a, 0x8001); a = w16(m, a, 2)
  a = emit(m, a, S.op.callstd, 0)
  a = emit(m, a, S.op.setflag); a = w16(m, a, GIFT_FLAG)
  a = emit(m, a, S.op["end"])
  assert(a == GIFT_SCRIPT + 25, "script layout " .. a - GIFT_SCRIPT)
  emit(m, a, S.op["end"])
  a = emit(m, MART_SCRIPT, S.op.pokemart); a = w32(m, a, SHOP_LIST)
  emit(m, a, S.op["end"])
  a = w16(m, SHOP_LIST, 13); a = w16(m, a, 4); w16(m, a, 0)
  a = emit(m, MON_SCRIPT, S.op.compare_var_to_value); a = w16(m, a, STORY_VAR); a = w16(m, a, 1)
  a = emit(m, a, S.op.goto_if, 1); a = w32(m, a, MON_SCRIPT + 12)
  a = emit(m, a, S.op["end"])
  assert(a == MON_SCRIPT + 12)
  a = emit(m, a, S.op.givemon); a = w16(m, a, 261); a = emit(m, a, 5); w16(m, a, 0)
  emit(m, MON_SCRIPT + 12 + S.len[S.op.givemon + 1], S.op["end"])
  m.write16(guide.ITEMS + 13 * 44 + guide.PRICE, 300); m.write16(guide.ITEMS + 4 * 44 + guide.PRICE, 200)
  text(m, guide.ITEMS + 17 * 44, "ETHER")
  return env, s
end

function T.a_rom_rewritten_by_the_settings_is_read_again()
  local env = world()
  local co = Coop.new(env)
  co:set_extras({ rg = true })
  co:_x_guide()
  local function has(sp)
    for _, e in ipairs(co:x_view().rg.en[1].s) do if e.s == sp then return true end end
    return false
  end
  assert(has(261) and not has(129), "the originals")
  -- the randomizer (or the level settings) rewrites the wild table after the map was read: lib/tweaks.lua notes the new rules
  for s = 0, 11 do env.mem.write16(SLOTS + s * 4 + 2, 129) end
  co.tweaks.last = "other rules"
  co:_x_guide()
  assert(has(129) and not has(261), "the guide shows what the game gives now")
end

function T.a_games_own_species_randomizer_is_told()
  local rnd = require("lib.randomizer")
  local sync, flags = rnd.TID_SYNC, rnd.TID_FLAGS
  rnd.TID_SYNC, rnd.TID_FLAGS = true, { 0x940, 0x93A, 0x941, 0x942 } -- Radical Red: species, scaled species, learnsets, abilities
  local env = world()
  local co = Coop.new(env)
  co:set_extras({ rg = true })
  F.set_flag(env, 0x941)
  co:_x_guide()
  local plain = co:x_view().rg.own
  F.set_flag(env, 0x93A)
  co:_x_guide()
  local told = co:x_view().rg.own
  rnd.TID_SYNC, rnd.TID_FLAGS = sync, flags
  assert(plain == nil, "learnsets alone leave the wild Pokémon as the table says")
  assert(told == 1, "species switched by the game itself: the tables are not what you meet")
end

function T.shops_list_their_items_with_the_price_from_the_item_table()
  local env = shop_world()
  local ro = read_only(env.mem)
  local v = guide.new(ro, save.new(ro)):view(0, 16)
  assert(#v.sh == 1 and #v.sh[1] == 2, "one shop, two items")
  local a, b = v.sh[1][1], v.sh[1][2]
  assert(a.i == 13 and a.p == 300 and a.n == "Potion" and b.i == 4 and b.p == 200 and b.n == "Poké Ball", "item, price, name")
end

function T.gifts_carry_their_received_flag_and_may_give()
  local env, s = shop_world()
  local g = guide.new(env.mem, s)
  local v = g:view(0, 16)
  assert(#v.gf == 2, "an item and a Pokémon: " .. #v.gf)
  local it, mon = v.gf[1], v.gf[2]
  assert(it.k == guide.GIFT_ITEM and it.i == 17 and it.q == 2 and it.n == "Ether" and it.c == 0 and it.m == nil, "the guarded item gift")
  assert(mon.k == guide.GIFT_MON and mon.i == 261 and mon.q == 5 and mon.n == "Poochyena" and mon.c == nil and mon.m == 1, "story var: may give")
  F.set_flag(env, GIFT_FLAG)
  assert(g:view(0, 16).gf[1].c == 1 and g:view(0, 16).gf[1].m == nil, "received")
  F.set_flag(env, HIDE_FLAG)
  assert(g:view(0, 16).gf[1].m == 1, "the person is hidden by a flag: may give")
end

function T.shops_and_gifts_are_read_once_per_map()
  local env, s = shop_world()
  local reads = 0
  local m = setmetatable({ readRange = function(a, n) reads = reads + 1; return env.mem.readRange(a, n) end }, { __index = env.mem })
  local g = guide.new(m, s)
  g:view(0, 16)
  local first = reads
  g:view(0, 16)
  assert(reads <= first + 1, "the second look reads only the flags and names: " .. first .. " then " .. reads)
end

-- ---- script vars, a proven gift, decoration shops and Battle Frontier point counters
local VAR_SCRIPT, VAR_POINTS, VAR_DECO, VAR_MIXED = 0x08F14D00, 0x08F14E00, 0x08F14F00, 0x08F15000
local DECO_LIST, VAR_FREE = 0x08F15100, 0x08F15200

local function sv(m, a, v, x) a = emit(m, a, S.op.setvar); a = w16(m, a, v); return w16(m, a, x) end

-- Route 101 plus four more people: A gives the item its var holds (set in a var, copied into 0x8000), B sells for points (cost 0x8008,
-- item 0x8009, the special that takes points, then additem), C is a decoration shop, D gives an item under a story var and E gives it freely
local function g7c_world()
  local env, s = world()
  local m = env.mem
  m.write8(EVENTS, 10)
  for i, o in ipairs({ VAR_SCRIPT, VAR_POINTS, VAR_DECO, VAR_MIXED, VAR_FREE }) do
    local a = OBJS + (4 + i) * 24
    m.write8(a + 1, 7); m.write32(a + 16, o); m.write16(a + 20, 0)
  end
  local a = sv(m, VAR_SCRIPT, 0x8004, 20)
  a = emit(m, a, S.op.copyvar); a = w16(m, a, 0x8000); a = w16(m, a, 0x8004)
  a = sv(m, a, 0x8001, 3)
  a = emit(m, a, S.op.callstd, 0); emit(m, a, S.op["end"])
  a = sv(m, VAR_POINTS, 0x8008, 25)
  a = sv(m, a, 0x8009, 33)
  a = emit(m, a, S.op.copyvar); a = w16(m, a, 0x8004); a = w16(m, a, 0x8008)
  if S.bp and S.bp[1] then a = emit(m, a, S.op.special); a = w16(m, a, S.bp[1]) end
  a = emit(m, a, S.op.additem); a = w16(m, a, 0x8009); a = w16(m, a, 1)
  emit(m, a, S.op["end"])
  if S.op.pokemartdecoration then
    a = emit(m, VAR_DECO, S.op.pokemartdecoration); a = w32(m, a, DECO_LIST); emit(m, a, S.op["end"])
    a = w16(m, DECO_LIST, 5); a = w16(m, a, 7); w16(m, a, 0)
  end
  a = emit(m, VAR_MIXED, S.op.compare_var_to_value); a = w16(m, a, STORY_VAR); a = w16(m, a, 1)
  a = emit(m, a, S.op.goto_if, 1); a = w32(m, a, VAR_MIXED + 40)
  a = emit(m, a, S.op["end"])
  a = emit(m, VAR_MIXED + 40, S.op.additem); a = w16(m, a, 21); a = w16(m, a, 2); emit(m, a, S.op["end"])
  a = emit(m, VAR_FREE, S.op.additem); a = w16(m, a, 21); a = w16(m, a, 2); emit(m, a, S.op["end"])
  text(m, guide.ITEMS + 20 * 44, "Repel"); text(m, guide.ITEMS + 33 * 44, "Max Repel")
  return env, s
end

local function find_gift(v, id) for _, g in ipairs(v.gf) do if g.i == id and g.k == guide.GIFT_ITEM then return g end end end

function T.a_gift_whose_item_is_a_script_var_resolves_and_is_proven_when_one_path_is_free()
  local env, s = g7c_world()
  local v = guide.new(env.mem, s):view(0, 16)
  local g = find_gift(v, 20)
  assert(g and g.q == 3 and g.n == "Repel" and g.m == nil, "the var-held item: " .. tostring(g))
  local twice = find_gift(v, 21)
  assert(twice and twice.q == 2 and twice.m == nil, "one person gives it under a story var, another freely: proven")
end

function T.a_frontier_point_counter_is_one_more_shop_priced_in_points()
  if not (S.bp and S.bp[1]) then return end
  local env, s = g7c_world()
  local v = guide.new(env.mem, s):view(0, 16)
  local row
  for _, sh in ipairs(v.sh) do if sh[1] and sh[1].u == 1 then row = sh end end
  assert(row and #row == 1 and row[1].i == 33 and row[1].p == 25 and row[1].n == "Max Repel", "the point shop")
  assert(find_gift(v, 33) == nil, "a purchase is not a gift")
end

function T.a_decoration_shop_lists_decorations_with_their_own_name_and_price()
  if not (S.op.pokemartdecoration and guide.DECORATIONS) then return end
  local env, s = g7c_world()
  local m = env.mem
  text(m, guide.DECORATIONS + 5 * 32 + 1, "Red Chair"); m.write16(guide.DECORATIONS + 5 * 32 + guide.DECOR_PRICE, 350)
  local v = guide.new(m, s):view(0, 16)
  local row
  for _, sh in ipairs(v.sh) do if sh[1] and sh[1].d == 1 and sh[1].u == nil then row = sh end end
  assert(row and #row == 2 and row[1].i == 5 and row[1].p == 350 and row[1].n == "Red Chair", "the decoration shop")
end

-- ---- Radical Red: a map is looked up in a table of the hour before gWildMonHeaders, per map and per kind of encounter
local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
local RR_DIR = here .. "/../data/rr41/"

-- runs fn(guide, rnd, data) with lib.* built from rr41's data, then puts the loaded game back
local function with_rr(fn)
  local keep = {}
  for k, v in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then keep[k] = v end end
  for k in pairs(keep) do package.loaded[k] = nil end
  local data = dofile(RR_DIR .. "tweaks.lua")
  package.loaded["data.symbols"] = dofile(RR_DIR .. "symbols.lua")
  package.loaded["data.names"] = dofile(RR_DIR .. "names.lua")
  package.loaded["data.tweaks"] = data
  local ok, err = pcall(function() return fn(require("lib.guide"), require("lib.randomizer"), data) end)
  for k in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then package.loaded[k] = nil end end
  for k, v in pairs(keep) do package.loaded[k] = v end
  if not ok then error(err, 0) end
end

-- Route 1 (3.19) has a row in gWildMonHeaders and in both tables of the hour; in the tables of the hour it has grass (species 101 at
-- night, 102 by day) but no rod, so its rod is the usual table's (100). Map 3.20 has a row in gWildMonHeaders only (103).
local function hour_world(guide, data)
  local m = F.mem()
  local list = 0x08800000
  m.write32(guide.MAP_GROUPS + 3 * 4, list)
  for _, mp in ipairs({ 19, 20 }) do m.write32(list + mp * 4, 0x08800400 + mp * 0x40) end
  local n = 0
  local function info(sp, count)
    n = n + 1
    local at = 0x08810000 + n * 0x100
    m.write8(at, 10 + n); m.write32(at + 4, at + 0x10)
    for s = 0, count - 1 do m.write8(at + 0x10 + s * 4, 3); m.write8(at + 0x11 + s * 4, 4); m.write16(at + 0x12 + s * 4, sp) end
    return at
  end
  local function row(head, i, mp, land, fish)
    local e = head + i * 20
    m.write8(e, 3); m.write8(e + 1, mp)
    m.write32(e + 4, land); m.write32(e + 8, 0); m.write32(e + 12, 0); m.write32(e + 16, fish)
    m.write8(e + 20, 0xFF)
  end
  row(guide.WILD_HEADERS, 0, 19, info(100, 12), info(100, 10))
  row(guide.WILD_HEADERS, 1, 20, info(103, 12), 0)
  row(data.wild_more[1], 0, 19, info(101, 12), 0)
  row(data.wild_more[2], 0, 19, info(102, 12), 0)
  return m
end

-- { "land:101", "old:100", ... } of the map's wild tables as the guide lists them
local function met(g, mp)
  local out = {}
  for _, w in ipairs(g:view(3, mp).en) do
    assert(#w.s == 1, "one species per table")
    out[#out + 1] = w.m .. ":" .. w.s[1].s
  end
  return table.concat(out, " ")
end

function T.rr41_the_wild_tables_are_the_ones_of_the_games_hour()
  with_rr(function(guide, _, data)
    local c = data.wild_clock
    assert(c and c.from == 4 and c.to == 16, "the clock's address and hours are in the data")
    local m = hour_world(guide, data)
    local g = guide.new(m, {}) -- one reader all day: the hour moves under it
    local night, day = "land:101 old:100 good:100 super:100", "land:102 old:100 good:100 super:100"
    for _, h in ipairs({ { 0, night }, { 3, night }, { 4, day }, { 12, day }, { 16, day }, { 17, night }, { 23, night }, { 12, day } }) do
      m.write8(c.at, h[1])
      assert(met(g, 19) == h[2], ("%02d h: %s"):format(h[1], met(g, 19)))
      assert(met(g, 20) == "land:103", ("%02d h, a map without a table of the hour: %s"):format(h[1], met(g, 20)))
    end
  end)
end

-- the randomizer rewrites the slots `wild_addrs` names: the guide's tables of the hour are among them
function T.rr41_the_randomized_tables_of_the_hour_are_shown()
  with_rr(function(guide, rnd, data)
    local m = hour_world(guide, data)
    for _, a in ipairs((rnd.wild_addrs(m))) do m.write16(a, m.read16(a) + 200) end
    for _, h in ipairs({ { 2, "land:301 old:300 good:300 super:300" }, { 12, "land:302 old:300 good:300 super:300" } }) do
      m.write8(data.wild_clock.at, h[1])
      local g = guide.new(m, {})
      assert(met(g, 19) == h[2] and met(g, 20) == "land:303", ("%02d h: %s / %s"):format(h[1], met(g, 19), met(g, 20)))
    end
  end)
end

return T
