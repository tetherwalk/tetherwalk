-- SPDX-License-Identifier: GPL-3.0-or-later

local F = require("test.fake")
local Coop = require("lib.coop")
local rules = require("lib.rules")
local tweaks = require("lib.tweaks")
local rnd = require("lib.randomizer")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}

-- a made-up lua/data/<rom>/statics.lua (a gift with its name buffer and its "sent to the PC" setvar, an egg, a legendary static
-- with its cry, another static) and the command byte before each species argument (+1, +2, +3 after it)
local STATICS = { id = "test",
  { 1, 398, { 0x08700000, 0x08700010, 0x08700020 } }, { 2, 360, { 0x08700030 } }, { 3, 406, { 0x08700040, 0x08700050 } },
  { 3, 101, { 0x08700060 } },
  -- two marts, each a pokemart command (0x86, its list's address after it)
  marts = { 0x08700100, 0x08700110 } }
local MARTS = { { 0x08700100, 0x08700200, { 4, 13, 14, 18 } }, { 0x08700110, 0x08700220, { 85, 86, 75 } } }
local STATIC_CMDS = { { 0x08700000, 0x79, 1 }, { 0x08700010, 0x7D, 2 }, { 0x08700020, 0x16, 3 }, { 0x08700030, 0x7A, 1 },
  { 0x08700040, 0xA1, 1 }, { 0x08700050, 0xB6, 1 }, { 0x08700060, 0xB6, 1 } }

-- Made-up originals in the shape of each table (lib/randomizer.lua's address lists)
local function originals()
  local O = {}
  local stats, types, ab, tm = {}, {}, {}, {}
  for s = 0, 411 do
    for j = 1, 6 do stats[s * 6 + j] = 20 + (s * 7 + j * 13) % 100 end
    local t = s % 17 == 9 and 10 or s % 17
    types[s * 2 + 1], types[s * 2 + 2] = t, s % 2 == 0 and t or (t + 1) % 9
    ab[s * 2 + 1], ab[s * 2 + 2] = 1 + s % 70, s % 2 == 0 and 0 or 5
    for k = 0, 11 do tm[s * 12 + k + 1] = (s * 31 + k * 17) % 256 end
  end
  O.rnd_stats, O.rnd_types, O.rnd_abilities, O.rnd_tms = { stats }, { types }, { ab }, { tm }
  local evo, from = {}, {}
  local function chain(a, b) evo[#evo + 1] = b; from[#from + 1] = a end
  for s = 1, 148, 3 do chain(s, s + 1); chain(s + 1, s + 2) end
  for s = 277, 283, 3 do chain(s, s + 1); chain(s + 1, s + 2) end
  chain(301, 291); chain(301, 292)
  O.rnd_evos = { evo, from }
  O.rnd_starters = { { 277, 280, 283 } }
  local wild, tbl = {}, {}
  for i = 1, 24 do wild[i] = ({ 10, 11, 12, 10 })[i % 4 + 1]; tbl[i] = i <= 12 and 1 or 2 end
  O.rnd_wild = { wild, tbl }
  O.rnd_trainers = { { 277, 278, 279, 283, 16, 17 }, { 1, 1, 2, 2, 3, 3 } }
  O.rnd_moves = { { 1 << 9 | 33, 5 << 9 | 45, 10 << 9 | 22, 15 << 9 | 75, 1 << 9 | 10, 7 << 9 | 43 }, { 1, 1, 1, 1, 4, 4 } }
  O.rnd_items = { { 13, 14, 259, 339, 20, 21, 22, 23 }, { 1, 1, 1, 1, 1, 2, 2, 2 } }
  -- two NPC trades, 15 bytes each (nickname 11, species u16, requested species u16), the group the trade's number
  local tr, trg = {}, {}
  for i, w in ipairs({ { 298, 392 }, { 122, 63 } }) do
    for j = 0, 10 do tr[#tr + 1] = j == 5 and 0xFF or 0xC0 + j; trg[#trg + 1] = i end
    for _, b in ipairs({ w[1] & 0xFF, w[1] >> 8, w[2] & 0xFF, w[2] >> 8 }) do tr[#tr + 1] = b; trg[#trg + 1] = i end
  end
  O.rnd_trades = { tr, trg }
  -- the 50 TM moves (group 1), then each TM's description pointer as two halfwords (group 2)
  local tmm, tmg = {}, {}
  for i = 1, 50 do tmm[i] = 100 + i; tmg[i] = 1 end
  for i = 1, 50 do
    local p = 0x08580000 + i * 0x40
    tmm[#tmm + 1] = p & 0xFFFF; tmm[#tmm + 1] = p >> 16; tmg[#tmg + 1] = 2; tmg[#tmg + 1] = 2
  end
  O.rnd_tm_moves = { tmm, tmg }
  -- a made-up statics list (the test ROM record's) and its sites' species, the group each site's entry
  rnd.STATICS = STATICS
  O.rnd_statics = { { 398, 398, 398, 360, 406, 406, 101 }, { 1, 1, 1, 2, 3, 3, 4 } }
  -- the two marts' items, the group each item's mart
  O.rnd_shops = { { 4, 13, 14, 18, 85, 86, 75 }, { 1, 1, 1, 1, 2, 2, 2 } }
  return function(k) return O[k][1], O[k][2] end, O
end

local function mem()
  local m = F.mem() -- unwritten ROM reads 0xFF: every move deals damage
  m.write8(A.gItems + 259 * 44 + 26, 5) -- a key item
  m.write8(A.gItems + 1 * 44 + 16, 0); m.write8(A.gItems + 1 * 44 + 17, 0) -- an item that costs nothing (the Master Ball's kind)
  return m
end

local ALL = { rnd_wild = "total", rnd_starters = "total", rnd_trainers = "total", rnd_abilities = "total", rnd_types = "total",
  rnd_moves = "total", rnd_tms = "random", rnd_evos = "random", rnd_stats = "random", rnd_items = "hidden", rnd_trades = "both", rnd_tm_moves = "on",
  rnd_statics = "all", rnd_shops = "on" }
local function cfg(extra, seed)
  local r = rules.merge({ rnd_seed = seed or 7 })
  for k, v in pairs(extra) do r[k] = v end
  return r
end
local function same(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do if a[i] ~= b[i] then return false end end
  return true
end

function T.same_seed_same_tables()
  local get = originals()
  local p1, p2 = rnd.plan(cfg(ALL), get, mem()), rnd.plan(cfg(ALL), get, mem())
  local p3 = rnd.plan(cfg(ALL, 8), get, mem())
  for _, k in ipairs(rnd.KEYS) do
    if rnd.MODIFIERS[k] then goto next_key end -- a modifier builds no table
    local orig = get(k)
    assert(p1[k] and #p1[k] == #orig, k .. ": as many values as originals")
    assert(same(p1[k], p2[k]), k .. ": the same seed, the same table")
    assert(not same(p1[k], orig), k .. ": changed")
    ::next_key::
  end
  local differ = 0
  for _, k in ipairs(rnd.KEYS) do if not rnd.MODIFIERS[k] and not same(p1[k], p3[k]) then differ = differ + 1 end end
  assert(differ >= 8, "another seed, other tables")
  -- the room's seed counts while the players' own is 0, and one option does not move another's draw
  local room = rnd.plan(cfg({ rnd_wild = "total", rnd_room = 7 }, 0), get, mem())
  assert(same(room.rnd_wild, p1.rnd_wild) and room.rnd_types == nil, "rnd_room 7 = rnd_seed 7; only what is on")
  assert(next(rnd.plan(rules.merge({}), get, mem())) == nil, "nothing planned with everything off")
end

function T.plan_keeps_what_must_stay()
  local get = originals()
  local p = rnd.plan(cfg(ALL), get, mem())
  -- types: one type stays one type, never ???; abilities: an empty second slot stays empty, never Wonder Guard
  local types, ab = get("rnd_types"), get("rnd_abilities")
  for s = 1, 251 do
    local a, b = p.rnd_types[s * 2 + 1], p.rnd_types[s * 2 + 2]
    assert(a ~= 9 and b ~= 9 and (a == b) == (types[s * 2 + 1] == types[s * 2 + 2]), "type shape of " .. s)
    assert(p.rnd_abilities[s * 2 + 1] ~= 25 and (p.rnd_abilities[s * 2 + 2] == 0) == (ab[s * 2 + 2] == 0), "abilities of " .. s)
  end
  -- placeholders untouched
  for s = 252, 276 do assert(p.rnd_types[s * 2 + 1] == types[s * 2 + 1] and p.rnd_stats[s * 6 + 1] == get("rnd_stats")[s * 6 + 1]) end
  -- stats: each 10-255, about the same total
  local st = get("rnd_stats")
  for s = 1, 251 do
    local a, b = 0, 0
    for j = 1, 6 do
      local v = p.rnd_stats[s * 6 + j]
      assert(v >= 10 and v <= 255)
      a, b = a + v, b + st[s * 6 + j]
    end
    assert(a == b, "total of " .. s)
  end
  -- TMs: the HM bits never change
  local tm = get("rnd_tms")
  for s = 1, 251 do
    local i = s * 12
    assert(p.rnd_tms[i + 7] & 0xFC == tm[i + 7] & 0xFC and p.rnd_tms[i + 8] == tm[i + 8], "HMs of " .. s)
  end
  -- level-up moves: the levels stay, no Struggle, no move twice in a list
  local lm = get("rnd_moves")
  local seen = {}
  for i = 1, #lm do
    if i == 5 then seen = {} end
    local mv = p.rnd_moves[i] & 0x1FF
    assert(p.rnd_moves[i] >> 9 == lm[i] >> 9 and mv ~= 165 and mv >= 1 and mv <= 354 and not seen[mv])
    seen[mv] = true
  end
  -- evolutions: Nincada's stay; starters: three different ones, no legendary
  local evo = get("rnd_evos")
  assert(p.rnd_evos[#evo] == 292 and p.rnd_evos[#evo - 1] == 291, "Nincada")
  local s1, s2, s3 = table.unpack(p.rnd_starters)
  assert(s1 ~= s2 and s2 ~= s3 and s1 ~= s3 and rnd.valid(s1) and s1 ~= 150 and s1 ~= 303)
  -- wild: one species of a table, one new species
  assert(p.rnd_wild[1] == p.rnd_wild[5] and p.rnd_wild[1] == p.rnd_wild[9], "the same species, the same new one")
  -- trainers: the rival's starter line follows the new starters (and the evolutions in force)
  local first = {}
  for i, t in ipairs(p.rnd_evos) do local f = select(2, get("rnd_evos"))[i]; if first[f] == nil then first[f] = t end end
  assert(p.rnd_trainers[1] == s1 and p.rnd_trainers[2] == (first[s1] or s1) and p.rnd_trainers[4] == s3, "the rival's line")
  -- items: the key item and the HM stay; the rest is a shuffle (hidden ones too)
  local it = get("rnd_items")
  assert(p.rnd_items[3] == 259 and p.rnd_items[4] == 339)
  local a, b = {}, {}
  for i = 1, #it do a[#a + 1] = it[i]; b[#b + 1] = p.rnd_items[i] end
  table.sort(a); table.sort(b)
  assert(same(a, b), "the same items, elsewhere")
  -- only the starters on: the trainers' starter lines follow, the rest of the trainers stay
  local q = rnd.plan(cfg({ rnd_starters = "total" }), get, mem())
  assert(q.rnd_trainers and q.rnd_trainers[5] == 16 and q.rnd_trainers[1] == q.rnd_starters[1])
end

function T.starters_by_type()
  local get = originals()
  local p = rnd.plan(cfg({ rnd_starters = "types" }), get, mem())
  local types = get("rnd_types")
  for i, ty in ipairs({ 12, 10, 11 }) do
    local s = p.rnd_starters[i]
    assert(types[s * 2 + 1] == ty or types[s * 2 + 2] == ty, "starter " .. i .. " of its type")
  end
end

function T.save_keeps_the_configuration()
  local r = cfg({ rnd_wild = "similar", rnd_items = "balls", rnd_room = 412 }, 0)
  local d = rnd.decode(rnd.encode(r))
  assert(d.rnd_wild == "similar" and d.rnd_items == "balls" and d.rnd_types == "off" and d.rnd_room == 412 and d.rnd_seed == 0)
  local none = rnd.decode(string.rep("\0", rnd.SIZE))
  assert(none.rnd_wild == "off" and none.rnd_room == 0 and not rnd.any(none), "no magic: no randomizer")
  assert(rnd.encode(r):sub(1, 4) == "RND2" and #rnd.encode(r) == rnd.SIZE and rnd.SAVE + rnd.SIZE <= 384, "RND2 ends in Emerald's home")
end

-- A game saved with the RND1 layout (a byte per key) reads as RND2 (nibbles) with identical values; every saved key
-- and every value goes through RND2 and back
function T.rnd1_save_reads_as_rnd2()
  local r = cfg({ rnd_wild = "similar", rnd_starters = "types", rnd_trainers = "total", rnd_abilities = "family",
    rnd_types = "total", rnd_moves = "type", rnd_tms = "full", rnd_evos = "random", rnd_stats = "random", rnd_items = "hidden",
    rnd_room = 412, rnd_seed = 999 }, 0)
  local old = string.pack("<I4I2I2", 0x31444E52, 412, 999) .. string.char(2, 2, 1, 2, 1, 2, 2, 1, 2, 2) -- written by hand
  assert(old == rnd.encode_v1(r) and #old == 18)
  local a, b = rnd.decode(old .. string.rep("\0", rnd.SIZE - 18)), rnd.decode(rnd.encode(r))
  for _, k in ipairs(rnd.SAVED) do assert(a[k] == b[k], k .. ": " .. tostring(a[k]) .. " vs " .. tostring(b[k])) end
  assert(a.rnd_room == b.rnd_room and a.rnd_seed == b.rnd_seed and a.rnd_wild == "similar" and a.rnd_items == "hidden")
  assert(a.rnd_statics == "off" and a.rnd_ours == "off", "RND1 carries none of the new keys")
  local junk = rnd.decode(old .. string.rep("\255", rnd.SIZE - 18)) -- never read the bytes after it (an old home's leftovers)
  for _, k in ipairs(rnd.SAVED) do assert(junk[k] == a[k], k) end
  for _, k in ipairs(rnd.SAVED) do
    for _, v in ipairs(rnd.VALUES[k]) do
      local d = rnd.decode(rnd.encode({ [k] = v, rnd_room = 7, rnd_seed = 3 }))
      for _, k2 in ipairs(rnd.SAVED) do assert(d[k2] == (k2 == k and v or "off"), k .. "=" .. v .. " leaks into " .. k2) end
    end
  end
end

-- In the in-memory ROM: written from the plan, put back from the kept originals, nothing at the defaults
function T.rom_written_and_put_back()
  local env = F.rom_env()
  local m = env.mem
  for i, s in ipairs({ 277, 280, 283 }) do m.write16(rnd.STARTERS + (i - 1) * 2, s) end
  local writes, w = 0, env.rom_write8
  env.rom_write8 = function(...) writes = writes + 1; return w(...) end
  local t = tweaks.new(env)
  t:apply(rules.merge({ rnd_seed = 5 }))
  assert(writes == 0, "a seed alone writes nothing")
  t:apply(rules.merge({ rnd_seed = 5, rnd_starters = "total" }))
  local s = { m.read16(rnd.STARTERS), m.read16(rnd.STARTERS + 2), m.read16(rnd.STARTERS + 4) }
  assert(s[1] ~= 277 and rnd.valid(s[1]) and rnd.valid(s[3]), "new starters")
  local t2 = tweaks.new(env) -- a script loaded again: the originals come from the backup
  t2:apply(rules.merge({ rnd_seed = 5, rnd_starters = "total" }))
  assert(m.read16(rnd.STARTERS) == s[1], "the same plan from the kept originals")
  t2:apply(rules.merge({ rnd_seed = 5 }))
  assert(m.read16(rnd.STARTERS) == 277 and m.read16(rnd.STARTERS + 4) == 283, "back to the originals")
end

-- Before the game: the configuration goes into the save and the room's seed is drawn; once started it is fixed
function T.fixed_once_the_game_has_started()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  local co = Coop.new(env)
  co.pair.rules = { rnd_wild = "total" }
  co:_rnd_tick()
  local room = co.pair.rules.rnd_room
  assert(room >= 1 and room <= rnd.SEED_MAX, "alone, the player draws the seed")
  assert(rnd.read(co.save).rnd_wild == "total" and rnd.read(co.save).rnd_room == room, "kept in the save")
  local again = Coop.new(env) -- a reconnect before the start: the room's seed in the save is kept, not drawn again
  again.pair.rules = { rnd_wild = "total" }
  again:_rnd_tick()
  assert(again.pair.rules.rnd_room == room, "the reconnect keeps the room's seed")
  assert(co:set_rule("rnd_types", "family"), "before the game: changes are accepted")
  co:_rnd_tick()
  F.set_flag(env, K.FLAG_SYS_POKEMON_GET)
  co:_rnd_tick()
  local ok, why = co:set_rule("rnd_wild", "off")
  assert(not ok and why == require("lib.strings").get(Coop.RND_FIXED) and co.refused.k == "rnd_wild" and co.refused.v == "total", "refused")
  assert(not co:set_rule("rnd_seed", 3), "the seed too")
  assert(co:set_rule("rnd_wild", "total"), "the value in force is no change")
  co.pair.rules = {} -- the portal's table replaced: the save still decides
  local r = co:_rules()
  assert(r.rnd_wild == "total" and r.rnd_types == "family" and r.rnd_room == room)
  assert(co:set_rule("capture", "one"), "other settings are not fixed")
  -- a save that started without the randomizer stays without it
  for i = 0, rnd.SIZE - 1 do env.mem.write8(0x02025000 + K.SB1_UNUSED + rnd.SAVE + i, 0) end
  co.pair.rules = { rnd_wild = "total" }
  co:_rnd_tick()
  assert(co:_rules().rnd_wild == "off" and not co:set_rule("rnd_wild", "similar"))
end

-- ---- scaled wild, wild styles and legendaries --------------------------------------------------------------------
-- A made-up world of wild tables: tables = { { list = the table's address, hi = its highest level, species = { ... } }, ... } (a species
-- list per slot, levels from 2 below the highest). Base stat totals spread 90-590 so that every level band has candidates.
local function bst_of(stats, s)
  local t = 0
  for j = 1, 6 do t = t + stats[s * 6 + j] end
  return t
end
local function wild_world(tables)
  local get, O = originals()
  local stats = {}
  for s = 0, 411 do
    local v = { 10 + (s * 37) % 240, 10 + (s * 53) % 240, 10 + (s * 29) % 100, 20, 20, 20 }
    for j = 1, 6 do stats[s * 6 + j] = v[j] end
  end
  O.rnd_stats = { stats }
  local ws, tbl, lv, lg = {}, {}, {}, {}
  for _, t in ipairs(tables) do
    for _, s in ipairs(t.species) do
      ws[#ws + 1], tbl[#tbl + 1] = s, t.list
      lv[#lv + 1], lv[#lv + 2] = t.hi - 2, t.hi
      lg[#lg + 1], lg[#lg + 2] = t.list, t.list
    end
  end
  O.rnd_wild, O.wild_level = { ws, tbl }, { lv, lg }
  return function(k) return O[k][1], O[k][2] end, stats, ws, tbl
end
local function range(a, b)
  local t = {}
  for s = a, b do t[#t + 1] = s end
  return t
end
local function types_of(s) -- the made-up originals' types (originals())
  local t = s % 17 == 9 and 10 or s % 17
  return t, s % 2 == 0 and t or (t + 1) % 9
end

function T.scaled_wild_follows_the_level_band()
  local get, stats, ws, tbl = wild_world({
    { list = 0x08400000, hi = 3, species = range(20, 31) },
    { list = 0x08400100, hi = 20, species = range(20, 31) },
    { list = 0x08400200, hi = 45, species = range(20, 31) } })
  local scaled = rnd.plan(cfg({ rnd_wild = "scaled" }), get, mem()).rnd_wild
  assert(#scaled == #ws and scaled[1] ~= nil, "as many values as slots")
  local hi = { [0x08400000] = 3, [0x08400100] = 20, [0x08400200] = 45 }
  local top, low = {}, {}
  for i, n in ipairs(scaled) do
    local b, h = bst_of(stats, n), hi[tbl[i]]
    assert(rnd.valid(n) and n ~= 150 and n ~= 303, "a species of the pool")
    assert(b <= rnd.wild_top(h) and b >= rnd.wild_floor(h), string.format("slot %d: BST %d outside the band of level %d", i, b, h))
    top[tbl[i]] = math.max(top[tbl[i]] or 0, b)
    low[tbl[i]] = math.min(low[tbl[i]] or 9999, b)
  end
  assert(top[0x08400000] <= rnd.wild_top(3) and top[0x08400000] < low[0x08400200], "the early route's ceiling is below the late route's floor")
  local again = rnd.plan(cfg({ rnd_wild = "scaled" }), get, mem()).rnd_wild
  assert(same(scaled, again), "the same seed, the same table")
  assert(not same(scaled, rnd.plan(cfg({ rnd_wild = "scaled" }, 9), get, mem()).rnd_wild), "another seed, another table")
  assert(not same(scaled, rnd.plan(cfg({ rnd_wild = "total" }), get, mem()).rnd_wild), "not the total draw")
  -- the pool grows with the level: the same seed, a table raised from 3 to 45 reaches over the early ceiling
  local grown = 0
  for i = 1, 12 do if bst_of(stats, scaled[24 + i]) > rnd.wild_top(3) then grown = grown + 1 end end
  assert(grown == 12, "every level 45 slot is above the level 3 ceiling")
  -- without the levels (a game that has no wild_level table) it still plans, over the whole pool
  local bare = function(k) if k == "wild_level" then error("no such table") end return get(k) end
  assert(#rnd.plan(cfg({ rnd_wild = "scaled" }), bare, mem()).rnd_wild == #ws)
  assert(rules.valid("rnd_wild", "scaled") and rnd.VALUES.rnd_wild[4] == "scaled", "scaled is a live value now")
  -- a game without the wild_level table (rr41 lacks it) reads each table's levels from the wild slots themselves (the max level
  -- byte just before each species), so scaled keeps the bands there too on rr41
  local m, wa, wg = mem(), {}, {}
  for i = 1, #ws do
    wa[i], wg[i] = 0x08410000 + i * 4 + 2, tbl[i]
    m.write8(wa[i] - 1, hi[tbl[i]])
  end
  local keep = rnd.wild_addrs
  rnd.wild_addrs = function() return wa, wg end
  local ok, err = pcall(function()
    local from_slots = rnd.plan(cfg({ rnd_wild = "scaled" }), bare, m).rnd_wild
    for i, n in ipairs(from_slots) do
      local b, h = bst_of(stats, n), hi[tbl[i]]
      assert(b <= rnd.wild_top(h) and b >= rnd.wild_floor(h), string.format("no wild_level: slot %d BST %d outside the band of level %d", i, b, h))
    end
  end)
  rnd.wild_addrs = keep
  assert(ok, err)
end

function T.wild_styles_and_legendaries()
  local A1, A2, B1 = 0x08400000, 0x08400100, 0x08400200
  -- two tables of one map entry (the zone) and a third map's: the headers the plan walks, written into the fake ROM
  local function with_headers()
    local m = mem()
    local h = rnd.WILD_HEADERS
    m.write8(h, 1); m.write32(h + rnd.WILD_AT[1], 0x08500000); m.write32(h + rnd.WILD_AT[2], 0x08500010)
    m.write32(0x08500004, A1); m.write32(0x08500014, A2)
    m.write8(h + rnd.WILD_BYTES, 1); m.write32(h + rnd.WILD_BYTES + rnd.WILD_AT[1], 0x08500020); m.write32(0x08500024, B1)
    return m
  end
  local get, _, ws, tbl = wild_world({
    { list = A1, hi = 10, species = range(20, 39) }, { list = A2, hi = 10, species = range(30, 49) },
    { list = B1, hi = 10, species = range(20, 39) } })
  local zone = rnd.wild_zone(with_headers())
  assert(zone[A1] == 1 and zone[A2] == 1 and zone[B1] == 2, "the zone of a table is its map entry")

  -- zone_type: every table of a zone draws from one type
  local z = rnd.plan(cfg({ rnd_wild = "total", rnd_wild_style = "zone_type" }), get, with_headers()).rnd_wild
  local function share_a_type(slots)
    for ty = 0, 17 do
      local all = true
      for _, i in ipairs(slots) do
        local a, b = types_of(z[i])
        if a ~= ty and b ~= ty then all = false; break end
      end
      if all then return true end
    end
    return false
  end
  local first, second = range(1, 40), range(41, 60)
  assert(share_a_type(first), "the two tables of one zone share a type")
  assert(share_a_type(second), "the other zone has a type of its own")
  assert(not same(z, rnd.plan(cfg({ rnd_wild = "total" }), get, with_headers()).rnd_wild), "not the plain draw")
  assert(same(z, rnd.plan(cfg({ rnd_wild = "total", rnd_wild_style = "zone_type" }), get, with_headers()).rnd_wild), "deterministic")

  -- similar strength around a weak original: fewer than 5 species of the zone's type fit even the widest band, and the type holds
  do
    local wg, st, lws, ltbl = wild_world({ { list = A1, hi = 10, species = { 71, 98, 125, 152 } } })
    for _, s in ipairs(lws) do for j = 1, 6 do st[s * 6 + j] = 5 end end -- only these four are within twice their strength
    local types = wg("rnd_types")
    for seed = 1, 60 do
      local p = rnd.plan(cfg({ rnd_wild = "similar", rnd_wild_style = "zone_type" }, seed), wg, with_headers()).rnd_wild
      local one = false
      for ty = 0, 17 do
        local all = true
        for i in ipairs(lws) do
          if ltbl[i] == A1 and types[p[i] * 2 + 1] ~= ty and types[p[i] * 2 + 2] ~= ty then all = false end
        end
        one = one or all
      end
      assert(one, "seed " .. seed .. ": the area has no type")
    end
  end

  -- global: the same species is the same new one in every table, and no two become one
  local g = rnd.plan(cfg({ rnd_wild = "total", rnd_wild_style = "global" }), get, mem()).rnd_wild
  local map, back = {}, {}
  for i, s in ipairs(ws) do
    assert(map[s] == nil or map[s] == g[i], "species " .. s .. " is the same new one everywhere")
    map[s] = g[i]
    assert(back[g[i]] == nil or back[g[i]] == s, "two species became " .. g[i])
    back[g[i]] = s
  end
  assert(rnd.plan(cfg({ rnd_wild = "similar", rnd_wild_style = "global" }), get, mem()).rnd_wild[1] ~= nil)
  assert(rnd.plan(cfg({ rnd_wild = "scaled", rnd_wild_style = "global" }), get, mem()).rnd_wild[1] ~= nil)

  -- all: every species of the pool appears at least once (ten tables of 60 species are enough slots for the 364 of Emerald's)
  local tabs = {}
  for k = 1, 10 do tabs[k] = { list = 0x08410000 + k * 0x100, hi = 5 + k * 5, species = range(1, 60) } end
  local get2 = wild_world(tabs)
  for _, mode in ipairs({ "total", "similar", "scaled" }) do
    local a = rnd.plan(cfg({ rnd_wild = mode, rnd_wild_style = "all" }), get2, mem()).rnd_wild
    local seen, n = {}, 0
    for _, s in ipairs(a) do
      assert(rnd.valid(s) and s ~= 150 and s ~= 303, "a species of the pool")
      if not seen[s] then seen[s] = true; n = n + 1 end
    end
    assert(n == #rnd.POOL, mode .. ": every species of the pool at least once, got " .. n .. " of " .. #rnd.POOL)
  end
  -- without the style the pool is not covered
  local plain = rnd.plan(cfg({ rnd_wild = "total" }), get2, mem()).rnd_wild
  local seen, n = {}, 0
  for _, s in ipairs(plain) do if not seen[s] then seen[s] = true; n = n + 1 end end
  assert(n < #rnd.POOL, "the plain draw leaves species out")

  -- legendaries: a legendary is replaced by a legendary, and nothing else becomes one
  local get3, _, ws3 = wild_world({ { list = A1, hi = 30, species = { 150, 144, 25, 26, 27, 28, 29, 30, 31, 32 } },
    { list = B1, hi = 8, species = { 250, 251, 33, 34, 35, 36 } } })
  local isl = { [144] = true, [145] = true, [146] = true, [150] = true, [151] = true, [243] = true, [244] = true, [245] = true, [249] = true,
    [250] = true, [251] = true }
  for s = 401, 410 do isl[s] = true end
  for _, extra in ipairs({ {}, { rnd_wild_style = "global" }, { rnd_wild_style = "all" }, { rnd_wild_style = "zone_type" } }) do
    for _, mode in ipairs({ "total", "scaled" }) do
      local r = cfg({ rnd_wild = mode, rnd_legend = "on" })
      for k, v in pairs(extra) do r[k] = v end
      local out = rnd.plan(r, get3, with_headers()).rnd_wild
      for i, s in ipairs(ws3) do
        assert((isl[s] == true) == (isl[out[i]] == true), string.format("%s %s: %d became %d", mode, tostring(extra.rnd_wild_style), s, out[i]))
      end
    end
  end
  local off = rnd.plan(cfg({ rnd_wild = "total" }), get3, mem()).rnd_wild
  for i, s in ipairs(ws3) do assert(not isl[off[i]], "without rnd_legend no legendary is drawn: " .. s) end
  -- the two modifiers plan nothing on their own and change the plan's signature
  assert(not rnd.any(cfg({ rnd_wild_style = "all", rnd_legend = "on" })), "only the modifiers: nothing to plan")
  assert(next(rnd.plan(cfg({ rnd_wild_style = "all", rnd_legend = "on" }), get3, mem())) == nil)
  assert(rnd.signature(cfg({ rnd_wild = "total" })) ~= rnd.signature(cfg({ rnd_wild = "total", rnd_wild_style = "all" })))
  assert(rnd.signature(cfg({ rnd_wild = "total" })) ~= rnd.signature(cfg({ rnd_wild = "total", rnd_legend = "on" })))
end

-- ---- themed leaders, held items, move rules and evolution variants ------------------------------------------

-- the species of a party under a table of types: every type of the first species that all share (nil: none)
local function common_type(types, species)
  for _, ty in ipairs({ types[species[1] * 2 + 1], types[species[1] * 2 + 2] }) do
    local all = true
    for _, s in ipairs(species) do
      if types[s * 2 + 1] ~= ty and types[s * 2 + 2] ~= ty then all = false; break end
    end
    if all then return ty end
  end
end

function T.leaders_keep_one_type_and_held_items_come_from_the_pool()
  -- made-up trainers: 10-11 are one leader (two ids), 12 an Elite Four member, 13 and 14 plain trainers; 5 Pokémon each, one party each
  local saved = package.loaded["data.trainer_cats"]
  package.loaded["data.trainer_cats"] = { cat = {}, person = { [10] = "leader:1", [11] = "leader:1", [12] = "elite:1" } }
  local ok, err = pcall(function()
    local get, O = originals()
    local ts, owner = {}, {}
    for _, tr in ipairs({ 10, 11, 12, 13, 14 }) do
      for k = 1, 5 do ts[#ts + 1] = 20 + tr * 5 + k * 3; owner[#owner + 1] = tr end
    end
    O.rnd_trainers = { ts, owner }
    local types = O.rnd_types[1]
    local function party(p, tr) local out = {} for i = 1, #owner do if owner[i] == tr then out[#out + 1] = p.rnd_trainers[i] end end return out end
    local function different(a, b) return not same(a, b) end
    -- alone: only the leaders' parties change, and each shares one type (the two ids of one person share the same one)
    local p = rnd.plan(cfg({ rnd_leaders = "type" }), get, mem())
    assert(rnd.any(cfg({ rnd_leaders = "type" })), "themed leaders plan on their own")
    for _, tr in ipairs({ 10, 11, 12 }) do
      assert(common_type(types, party(p, tr)), "party " .. tr .. " shares a type")
      assert(different(party(p, tr), { table.unpack(ts, (tr - 10) * 5 + 1, (tr - 10) * 5 + 5) }), "party " .. tr .. " changed")
    end
    for _, tr in ipairs({ 13, 14 }) do
      for i = 1, #owner do if owner[i] == tr then assert(p.rnd_trainers[i] == ts[i], "a plain trainer stays") end end
    end
    -- the two ids of the leader share one type (the first common type of 10 is a common type of 11)
    local t10, t11 = common_type(types, party(p, 10)), party(p, 11)
    local both = true
    for _, s in ipairs(t11) do if types[s * 2 + 1] ~= t10 and types[s * 2 + 2] ~= t10 then both = false end end
    assert(both, "one person, one type")
    -- with the trainers' option too, in every mode and with the types randomized: still one type for a leader, others as without it
    for _, mode in ipairs({ "total", "similar" }) do
      for _, extra in ipairs({ {}, { rnd_types = "total" } }) do
        local c = { rnd_leaders = "type", rnd_trainers = mode }
        for k, v in pairs(extra) do c[k] = v end
        local q = rnd.plan(cfg(c), get, mem())
        local base = { rnd_trainers = mode }
        for k, v in pairs(extra) do base[k] = v end
        local b = rnd.plan(cfg(base), get, mem())
        local tin = q.rnd_types or types
        for _, tr in ipairs({ 10, 11, 12 }) do assert(common_type(tin, party(q, tr)), mode .. ": party " .. tr .. " shares a type") end
        for _, tr in ipairs({ 13, 14 }) do assert(same(party(q, tr), party(b, tr)), mode .. ": other trainers' draws do not move") end
        assert(different(party(b, 10), party(q, 10)), mode .. ": the leader's party differs from the plain draw")
      end
    end
    assert(same(p.rnd_trainers, rnd.plan(cfg({ rnd_leaders = "type" }), get, mem()).rnd_trainers), "deterministic")
    assert(different(p.rnd_trainers, rnd.plan(cfg({ rnd_leaders = "type" }, 9), get, mem()).rnd_trainers), "another seed")
    -- without a person list there is no leader: nothing themed
    package.loaded["data.trainer_cats"] = { cat = {}, person = {} }
    assert(same(rnd.plan(cfg({ rnd_leaders = "type" }), get, mem()).rnd_trainers, ts), "no leaders, no change")
    package.loaded["data.trainer_cats"] = { cat = {}, person = { [10] = "leader:1", [11] = "leader:1", [12] = "elite:1" } }

    -- held items: the pool is every item with a hold effect that is no key item
    local m = mem()
    for item = 1, 376 do m.write8(A.gItems + item * 44 + 18, 0); m.write8(A.gItems + item * 44 + 26, 1) end
    for _, item in ipairs({ 100, 101, 102, 103, 104, 105 }) do m.write8(A.gItems + item * 44 + 18, 1) end
    m.write8(A.gItems + 106 * 44 + 18, 1); m.write8(A.gItems + 106 * 44 + 26, 5) -- a key item with an effect: out
    assert(table.concat(rnd.held_pool(m), ",") == "100,101,102,103,104,105", "the pool: hold effect, no key item")
    O.rnd_items = { { 13, 14, 259, 339, 20, 21, 22, 23, 0, 0, 0, 7, 8, 9, 0, 0 }, { 1, 1, 1, 1, 1, 2, 2, 2, 3, 3, 3, 3, 3, 3, 3, 3 } }
    local h = rnd.plan(cfg({ rnd_held = "on" }), get, m).rnd_items
    assert(rnd.any(cfg({ rnd_held = "on" })), "held items plan on their own")
    local orig, kind = get("rnd_items")
    local changed = 0
    for i = 1, #orig do
      if kind[i] == 3 then
        assert(h[i] >= 100 and h[i] <= 105, "a held item from the pool: " .. h[i])
        if h[i] ~= orig[i] then changed = changed + 1 end
      else
        assert(h[i] == orig[i], "ground items stay")
      end
    end
    assert(changed >= 6, "most held items changed")
    assert(same(h, rnd.plan(cfg({ rnd_held = "on" }), get, m).rnd_items), "deterministic")
    -- the ground shuffle never moves or takes a held item, in either mode
    for _, mode in ipairs({ "balls", "hidden" }) do
      local g = rnd.plan(cfg({ rnd_items = mode }), get, m).rnd_items
      for i = 1, #orig do if kind[i] == 3 then assert(g[i] == orig[i], mode .. ": held items untouched by the shuffle") end end
      local both = rnd.plan(cfg({ rnd_items = mode, rnd_held = "on" }), get, m).rnd_items
      for i = 1, #orig do if kind[i] ~= 3 then assert(both[i] == g[i], mode .. ": the shuffle is the same with held items on") end end
    end
  end)
  package.loaded["data.trainer_cats"] = saved
  assert(ok, err)
end

function T.move_rules()
  local get, O = originals()
  local m = mem()
  -- gBattleMoves: power at +1, type at +2. Moves 43-45 deal no damage (power 0); the rest deal damage
  for mv = 1, 354 do m.write8(A.gBattleMoves + mv * 12 + 1, 40); m.write8(A.gBattleMoves + mv * 12 + 2, mv % 9) end
  for _, mv in ipairs({ 43, 44, 45, 28, 39 }) do m.write8(A.gBattleMoves + mv * 12 + 1, 0) end
  for _, mv in ipairs({ 12, 32, 90, 329, 82, 49 }) do m.write8(A.gBattleMoves + mv * 12 + 1, 1) end -- one-hit KOs and fixed damage: power 1
  -- three lists, 9 entries each: levels 1 1 3 4 5 9 12 15 20; they hold status moves, banned ones and a fifth entry at level 5
  local lm, owner = {}, {}
  local moves = { { 45, 43, 12, 33, 90, 28, 10, 82, 49 }, { 44, 45, 39, 40, 41, 329, 32, 20, 21 }, { 33, 10, 11, 12, 13, 14, 15, 16, 17 } }
  local lv = { 1, 1, 3, 4, 5, 9, 12, 15, 20 }
  for l = 1, 3 do for k = 1, 9 do lm[#lm + 1] = lv[k] << 9 | moves[l][k]; owner[#owner + 1] = l * 3 - 2 end end
  O.rnd_moves = { lm, owner }
  local banned = { [12] = true, [32] = true, [90] = true, [329] = true, [82] = true, [49] = true }
  local function level(v) return v >> 9 end
  local function mv(v) return v & 0x1FF end
  local function lists(p)
    local out = {}
    for i = 1, #p do out[owner[i]] = out[owner[i]] or {}; table.insert(out[owner[i]], p[i]) end
    return out
  end

  -- ban: none of the six in any list, in either case; what is not banned stays as it is, the levels stay
  local b = rnd.plan(cfg({ rnd_ban_moves = "on" }), get, m).rnd_moves
  assert(rnd.any(cfg({ rnd_ban_moves = "on" })), "the ban plans on its own")
  local gone = 0
  for i = 1, #lm do
    assert(not banned[mv(b[i])], "banned move left at " .. i)
    assert(level(b[i]) == level(lm[i]), "levels stay")
    if banned[mv(lm[i])] then gone = gone + 1 else assert(b[i] == lm[i], "an allowed move stays") end
  end
  assert(gone >= 7, "the originals held banned moves")
  for _, l in pairs(lists(b)) do local seen = {} for _, v in ipairs(l) do assert(not seen[mv(v)], "no move twice") seen[mv(v)] = true end end
  local bt = rnd.plan(cfg({ rnd_ban_moves = "on", rnd_moves = "total" }), get, m).rnd_moves
  local plain = rnd.plan(cfg({ rnd_moves = "total" }), get, m).rnd_moves
  local plain_banned = 0
  for i = 1, #lm do
    assert(not banned[mv(bt[i])], "banned move drawn with J18 on")
    if banned[mv(plain[i])] then plain_banned = plain_banned + 1 end
  end
  assert(plain_banned > 0, "without the ban the draws do hit them")
  assert(same(bt, rnd.plan(cfg({ rnd_ban_moves = "on", rnd_moves = "total" }), get, m).rnd_moves), "deterministic")
  assert(same(rnd.plan(cfg({ rnd_moves = "total" }), get, m).rnd_moves, plain), "J18's draws without the new keys are as they were")

  -- start moves: the first four of every list deal damage, are known at level 1 and differ; nothing else is learned by level 5
  for _, base in ipairs({ { rnd_start_moves = "damaging" }, { rnd_start_moves = "damaging", rnd_moves = "total" },
                          { rnd_start_moves = "damaging", rnd_ban_moves = "on", rnd_moves = "type" } }) do
    local p = rnd.plan(cfg(base), get, m).rnd_moves
    assert(rnd.any(cfg(base)))
    for owner_id, l in pairs(lists(p)) do
      local seen = {}
      for k = 1, 4 do
        local v = l[k]
        assert(level(v) == 1, "owner " .. owner_id .. " move " .. k .. " at level 1")
        assert(m.read8(A.gBattleMoves + mv(v) * 12 + 1) > 1, "damaging: " .. mv(v))
        assert(not seen[mv(v)], "four different moves")
        if base.rnd_ban_moves then assert(not banned[mv(v)]) end
        seen[mv(v)] = true
      end
      for k = 5, #l do assert(level(l[k]) >= 6, "later moves wait for level 6") end
      for k = 2, #l do assert(level(l[k]) >= level(l[k - 1]), "the list stays sorted") end
    end
  end
  -- the learnset of a level 5 Pokémon (the game gives them in order and keeps the last four): four damaging moves
  local p = rnd.plan(cfg({ rnd_start_moves = "damaging" }), get, m).rnd_moves
  for _, l in pairs(lists(p)) do
    local known = {}
    for _, v in ipairs(l) do if level(v) <= 5 then known[#known + 1] = mv(v); if #known > 4 then table.remove(known, 1) end end end
    assert(#known == 4)
    for _, x in ipairs(known) do assert(m.read8(A.gBattleMoves + x * 12 + 1) > 1) end
  end
  -- off: the original first move of a list that already deals damage and is allowed stays the first one
  local keep = rnd.plan(cfg({ rnd_start_moves = "damaging" }), get, m).rnd_moves
  assert(mv(keep[19]) == 33, "an allowed damaging first move stays")

  -- Metronome only: every entry of every list is Metronome, the levels stay
  local mt = rnd.plan(cfg({ rnd_metronome = "on" }), get, m).rnd_moves
  assert(rnd.any(cfg({ rnd_metronome = "on" })))
  for i = 1, #lm do assert(mv(mt[i]) == 118 and level(mt[i]) == level(lm[i]), "Metronome at " .. i) end
  local mt2 = rnd.plan(cfg({ rnd_metronome = "on", rnd_moves = "total", rnd_start_moves = "damaging", rnd_ban_moves = "on" }), get, m).rnd_moves
  for i = 1, #lm do assert(mv(mt2[i]) == 118, "Metronome wins over the other rules") end
  -- everything off: nothing planned
  assert(next(rnd.plan(cfg({}), get, m)) == nil)
end

function T.evolution_variants()
  local get, O = originals()
  local evo, from = get("rnd_evos")
  local types = O.rnd_types[1]
  local plain = rnd.plan(cfg({ rnd_evos = "random" }), get, mem()).rnd_evos
  local function shares(a, b) return types[a * 2 + 1] == types[b * 2 + 1] or types[a * 2 + 1] == types[b * 2 + 2]
    or types[a * 2 + 2] == types[b * 2 + 1] or types[a * 2 + 2] == types[b * 2 + 2] end
  local has_evo = {}
  for i = 1, #from do has_evo[from[i]] = true end
  -- the originals' lines: a target that evolves again (depth 1: the middle of a three-stage line) or not (0); all are depth 0 or 1 here
  local function depth(s) return has_evo[s] and 1 or 0 end
  local function count(p, test) local n = 0 for i = 1, #evo do if from[i] ~= 301 and test(i, p[i]) then n = n + 1 end end return n end
  local function untouched(p) for i = 1, #evo do if from[i] == 301 then assert(p[i] == evo[i], "Nincada's evolutions stay") end end end

  -- the variants are modifiers: alone they plan nothing, with rnd_evos they change the draw
  assert(not rnd.any(cfg({ rnd_evo_type = "on", rnd_evo_stages = "on", rnd_evo_change = "on" })), "alone: nothing")
  local ty = rnd.plan(cfg({ rnd_evos = "random", rnd_evo_type = "on" }), get, mem()).rnd_evos
  assert(count(plain, function(i, t) return not shares(from[i], t) end) > 20, "the plain draw breaks the type rule")
  assert(count(ty, function(i, t) return not shares(from[i], t) end) == 0, "same type: every target shares a type with what evolves")
  untouched(ty)
  local st = rnd.plan(cfg({ rnd_evos = "random", rnd_evo_stages = "on" }), get, mem()).rnd_evos
  assert(count(plain, function(i, t) return depth(t) ~= depth(evo[i]) end) > 20, "the plain draw changes the length of lines")
  assert(count(st, function(i, t) return depth(t) ~= depth(evo[i]) end) == 0, "stages: a target keeps as many stages after it as the original")
  untouched(st)
  local ch = rnd.plan(cfg({ rnd_evos = "random", rnd_evo_change = "on" }), get, mem()).rnd_evos
  local same_as_orig = 0
  for _, seed in ipairs({ 1, 2, 3, 4, 5, 6, 7, 8 }) do
    local pl = rnd.plan(cfg({ rnd_evos = "random" }, seed), get, mem()).rnd_evos
    local c = rnd.plan(cfg({ rnd_evos = "random", rnd_evo_change = "on" }, seed), get, mem()).rnd_evos
    same_as_orig = same_as_orig + count(pl, function(i, t) return t == evo[i] end)
    assert(count(c, function(i, t) return t == evo[i] or t == from[i] end) == 0, "always change: never the original target nor itself (seed " .. seed .. ")")
  end
  assert(same_as_orig > 0, "the plain draw does sometimes keep the original target (the test is not empty)")
  untouched(ch)
  local all = rnd.plan(cfg({ rnd_evos = "random", rnd_evo_type = "on", rnd_evo_stages = "on", rnd_evo_change = "on" }), get, mem()).rnd_evos
  assert(count(all, function(i, t) return t == evo[i] or t == from[i] or depth(t) ~= depth(evo[i]) end) == 0, "all three: stages and change")
  assert(count(all, function(i, t) return not shares(from[i], t) end) <= 3, "all three: the type holds where candidates exist")
  untouched(all)
  assert(same(all, rnd.plan(cfg({ rnd_evos = "random", rnd_evo_type = "on", rnd_evo_stages = "on", rnd_evo_change = "on" }), get, mem()).rnd_evos), "deterministic")
  assert(not same(all, plain) and not same(ty, st), "each variant is its own draw")
  -- Shedinja (303) is never a target
  for i = 1, #all do assert(all[i] ~= 303 and ty[i] ~= 303 and st[i] ~= 303) end
  assert(same(plain, rnd.plan(cfg({ rnd_evos = "random" }), get, mem()).rnd_evos), "the plain draw is as it was")
end

-- the NPC trades. The table is found from the pool after CB2_InGameTrade; "given" changes what each trade gives (and its
-- nickname), "both" what it asks for as well; the same seed gives the same trades and the given Pokémon are the same in both modes.
local TRADE_AT = 0x08700000
local function trade_env(count)
  local env = F.rom_env()
  local m = env.mem
  for i = 0, count - 1 do
    local b = TRADE_AT + i * 60
    for j = 0, 59 do m.write8(b + j, 0) end
    for j = 0, 10 do m.write8(b + j, j == 4 and 0xFF or 0xBB + j); m.write8(b + 43 + j, j == 3 and 0xFF or 0xCC) end
    m.write16(b + 12, ({ 298, 122, 30, 83 })[i % 4 + 1])
    m.write16(b + 56, ({ 392, 63, 33, 21 })[i % 4 + 1])
  end
  for j = 0, 59 do m.write8(TRADE_AT + count * 60 + j, 0xFF) end -- what follows the table is no record
  for i = 0, 250 do for j = 0, 10 do m.write8(rnd.NAMES + i * 11 + j, j == 10 and 0xFF or 0x20 + i % 50) end end
  for i = 277, 411 do for j = 0, 10 do m.write8(rnd.NAMES + i * 11 + j, j == 10 and 0xFF or 0x20 + i % 50) end end
  m.write32((A.CB2_InGameTrade & ~3) + 0x24, TRADE_AT) -- a pooled pointer, word aligned, after the function's start
  return env
end
-- "both": a trade never asks for a Pokémon this run's grass, water and rods do not hold (nobody could make that trade)
function T.in_game_trades_ask_for_a_species_the_run_offers()
  for seed = 1, 40 do
    for _, wild_mode in ipairs({ "off", "total" }) do
      local get = originals()
      local P = rnd.plan(cfg({ rnd_trades = "both", rnd_wild = wild_mode }, seed), get, mem())
      local offered = {}
      for _, s in ipairs(P.rnd_wild or get("rnd_wild")) do offered[s] = true end
      local t = P.rnd_trades
      for base = 1, #t, rnd.TRADE_FIELDS do
        local give, ask = t[base + 11] | t[base + 12] << 8, t[base + 13] | t[base + 14] << 8
        assert(offered[ask] and ask ~= give, "seed " .. seed .. " wild " .. wild_mode .. ": asks " .. ask .. ", gives " .. give)
      end
    end
  end
end

function T.in_game_trades()
  local env = trade_env(4)
  local m = env.mem
  local base, n = rnd.trade_table(m)
  assert(base == TRADE_AT and n == 4, "the table is found through the trade scene's literal pool, with its four trades")
  local addrs, grp = rnd.trade_addrs(m)
  assert(#addrs == 4 * rnd.TRADE_FIELDS and grp[#grp] == 4, "fifteen bytes of each trade")
  local empty = F.rom_env().mem
  assert(#rnd.trade_addrs(empty) == 0, "no table in the pool: nothing to change")

  local function read(mm)
    local out = {}
    for i = 0, 3 do out[#out + 1] = { give = mm.read16(TRADE_AT + i * 60 + 12), ask = mm.read16(TRADE_AT + i * 60 + 56), nick = mm.read8(TRADE_AT + i * 60) } end
    return out
  end
  local orig = read(m)
  local t = tweaks.new(env)
  t:apply(rules.merge({ rnd_seed = 5 }))
  assert(not rnd.any(cfg({}, 5)), "off plans no trades")
  t:apply(cfg({ rnd_trades = "given" }, 5))
  local given = read(m)
  local moved = 0
  for i = 1, 4 do
    assert(rnd.valid(given[i].give) and not rnd.LEGEND[given[i].give], "a valid species that is not a legendary")
    assert(given[i].ask == orig[i].ask, "given: the request stays")
    assert(m.read8(TRADE_AT + (i - 1) * 60 + 4) == 0x20 + given[i].give % 50, "the nickname is the new species' name")
    assert(m.read8(TRADE_AT + (i - 1) * 60 + 43) == 0xCC, "the OT's name is left alone")
    if given[i].give ~= orig[i].give then moved = moved + 1 end
  end
  assert(moved >= 3, "what the trades give changes")
  t:apply(cfg({ rnd_trades = "both" }, 5))
  local both = read(m)
  local asked = 0
  for i = 1, 4 do
    assert(both[i].give == given[i].give, "the given Pokémon are the same in both modes")
    assert(rnd.valid(both[i].ask) and both[i].ask ~= both[i].give, "a valid request, not the Pokémon it gives")
    if both[i].ask ~= orig[i].ask then asked = asked + 1 end
  end
  assert(asked >= 3, "both: the request changes too")
  t:apply(cfg({ rnd_trades = "both" }, 6))
  local other = read(m)
  local differ = 0
  for i = 1, 4 do if other[i].give ~= both[i].give then differ = differ + 1 end end
  assert(differ >= 1, "another seed, other trades")
  t:apply(cfg({ rnd_trades = "both" }, 5))
  assert(read(m)[2].give == both[2].give and read(m)[4].ask == both[4].ask, "the same seed, the same trades")
  -- a second tweaks object (a script loaded again) reads the originals from the backup and puts them back
  local t2 = tweaks.new(env)
  t2:apply(cfg({ rnd_trades = "both" }, 5))
  assert(read(m)[3].give == both[3].give, "the same plan from the kept originals")
  t2:apply(rules.merge({ rnd_seed = 5 }))
  local back = read(m)
  for i = 1, 4 do assert(back[i].give == orig[i].give and back[i].ask == orig[i].ask and back[i].nick == orig[i].nick, "back to the originals") end
  -- other tables do not move: the starters' draw is the same with the trades on
  local get = originals()
  assert(same(rnd.plan(cfg({ rnd_starters = "total" }, 5), get, mem()).rnd_starters, rnd.plan(cfg({ rnd_starters = "total", rnd_trades = "both" }, 5), get, mem()).rnd_starters), "the other draws do not move")
end

-- the TM moves. The table is the one IsMoveHm's pool points at (checked by the HM moves at +100), never an unused copy; the 50
-- moves are shuffled, each TM's description and every species' compatibility bit go with the move, HMs and tutors stay.
local TM_AT, TM_COPY = 0x08710000, 0x08710100
local function tm_env()
  local env = F.rom_env()
  local m = env.mem
  for _, base in ipairs({ TM_COPY, TM_AT }) do
    for i = 0, 49 do m.write16(base + i * 2, 200 + i) end
    for i, mv in ipairs({ 15, 19, 57, 70, 148, 249, 127, 291 }) do m.write16(base + 98 + i * 2, mv) end
  end
  m.write32((require("lib.names")("IsMoveHm+0x18") & ~3) + 4, TM_AT)
  for i = 0, 49 do m.write32(A.gItems + (289 + i) * 44 + 20, 0x08590000 + i * 0x30) end
  -- species 1-3 learn TM01, TM02 and TM26 in a pattern of their own; HM01 (bit 50) and a tutor byte set
  for s = 1, 3 do
    local b = rnd.TMHM + s * 8
    for k = 0, 7 do m.write8(b + k, 0) end
    m.write8(b, s == 1 and 0x01 or s == 2 and 0x02 or 0x03)
    m.write8(b + 3, s == 3 and 0x02 or 0)
    m.write8(b + 6, 0x04)
  end
  return env
end
function T.tm_moves()
  local env = tm_env()
  local m = env.mem
  assert(rnd.tm_move_table(m) == TM_AT, "the table IsMoveHm reads, not the unused copy")
  local addrs, grp = rnd.tm_move_addrs(m)
  assert(#addrs == 150 and grp[50] == 1 and grp[51] == 2 and addrs[51] == A.gItems + 289 * 44 + 20, "50 moves, then 50 description pointers")
  local bad = F.rom_env().mem
  bad.write32((require("lib.names")("IsMoveHm+0x18") & ~3) + 4, TM_AT)
  for i, mv in ipairs({ 15, 19, 57, 70, 148, 249, 127, 290 }) do bad.write16(TM_AT + 98 + i * 2, mv) end
  assert(rnd.tm_move_table(bad) == nil and #rnd.tm_move_addrs(bad) == 0, "no HM run at +100: no table, nothing to change")

  local function read()
    local mv, ds = {}, {}
    for i = 0, 49 do mv[i + 1] = m.read16(TM_AT + i * 2); ds[i + 1] = m.read32(A.gItems + (289 + i) * 44 + 20) end
    return mv, ds
  end
  local function bits(s)
    local o = {}
    for k = 0, 57 do o[k + 1] = (m.read8(rnd.TMHM + s * 8 + k // 8) >> (k % 8)) & 1 end
    return o
  end
  local mv0, ds0 = read()
  local b0 = { bits(1), bits(2), bits(3) }
  local tutor0 = m.read8(rnd.TUTOR + 2 * 4)
  local t = tweaks.new(env)
  t:apply(cfg({ rnd_tm_moves = "on" }, 5))
  local mv1, ds1 = read()
  local seen, moved = {}, 0
  for i = 1, 50 do
    local k = mv1[i] - 199 -- the TM whose move this was
    assert(k >= 1 and k <= 50 and not seen[k], "a permutation of the 50 moves")
    seen[k] = true
    if k ~= i then moved = moved + 1 end
    assert(ds1[i] == ds0[k], "the description goes with the move")
    for s = 1, 3 do assert(bits(s)[i] == b0[s][k], "the compatibility goes with the move") end
  end
  assert(moved >= 40, "most TMs teach another move")
  for s = 1, 3 do for k = 51, 58 do assert(bits(s)[k] == b0[s][k], "HM bits stay") end end
  assert(m.read8(rnd.TUTOR + 2 * 4) == tutor0, "tutor bits stay")
  for i = 1, 8 do assert(m.read16(TM_AT + 98 + i * 2) == ({ 15, 19, 57, 70, 148, 249, 127, 291 })[i], "HM moves stay") end
  assert(m.read16(TM_COPY) == 200, "the unused copy is left alone")
  t:apply(cfg({ rnd_tm_moves = "on" }, 6))
  assert(not same((read()), mv1), "another seed, another shuffle")
  t:apply(cfg({ rnd_tm_moves = "on" }, 5))
  assert(same((read()), mv1), "the same seed, the same shuffle")
  -- with the TM-move randomizer on: its draw, shuffled the same way (stream 19 does not move)
  local get = originals()
  local j19 = rnd.plan(cfg({ rnd_tms = "random" }, 5), get, mem()).rnd_tms
  local both = rnd.plan(cfg({ rnd_tms = "random", rnd_tm_moves = "on" }, 5), get, mem())
  local alone = rnd.plan(cfg({ rnd_tm_moves = "on" }, 5), get, mem())
  assert(same(both.rnd_tm_moves, alone.rnd_tm_moves), "the shuffle is the same with J19 on")
  local perm = {}
  for i = 1, 50 do perm[i] = both.rnd_tm_moves[i] - 100 end
  for s = 0, 411 do
    local b = s * 12
    for i = 1, 50 do
      local k = perm[i] - 1
      local want = (j19[b + 1 + k // 8] >> (k % 8)) & 1
      assert((both.rnd_tms[b + 1 + (i - 1) // 8] >> ((i - 1) % 8)) & 1 == want, "J19's bits, moved with the moves")
    end
    for k = 7, 11 do assert(both.rnd_tms[b + 1 + k] == j19[b + 1 + k], "J19's HM and tutor bytes as drawn") end
  end
  assert(rnd.plan(cfg({ rnd_tm_moves = "off", rnd_starters = "total" }, 5), get, mem()).rnd_tms == nil, "off: no compatibility table")
  -- off: everything back, from the kept originals (a fresh object too)
  local t2 = tweaks.new(env)
  t2:apply(rules.merge({ rnd_seed = 5 }))
  local mv2, ds2 = read()
  assert(same(mv2, mv0) and same(ds2, ds0), "back to the original moves and descriptions")
  for s = 1, 3 do assert(same(bits(s), b0[s]), "back to the original compatibility") end
end

-- gifts, eggs and statics. The list is the routed ROM record's only, each command byte is checked; one new species per entry
-- (stream 311), the same in "gifts" and "all"; statics only with "all"; never a species a player picks for themselves (gifts.lua shares
-- every other gift by species), never a legendary unless rnd_legend gives a legendary static another one.
local function statics_env()
  local env = F.rom_env()
  local m = env.mem
  for i, c in ipairs(STATIC_CMDS) do
    local sp = ({ 398, 398, 398, 360, 406, 406, 101 })[i]
    m.write8(c[1], c[2]); m.write8(c[1] + c[3], sp & 0xFF); m.write8(c[1] + c[3] + 1, sp >> 8)
  end
  return env
end
function T.statics()
  local rs = require("lib.romselect")
  local was_cur, was_list = rs.current, rnd.STATICS
  rnd.STATICS = STATICS
  local env = statics_env()
  local m = env.mem
  local function at(i) return m.read8(STATIC_CMDS[i][1] + STATIC_CMDS[i][3]) | m.read8(STATIC_CMDS[i][1] + STATIC_CMDS[i][3] + 1) << 8 end
  local function sites() local o = {} for i = 1, #STATIC_CMDS do o[i] = at(i) end return o end
  local ok, err = pcall(function()
    rs.current = nil
    assert(#rnd.static_addrs(m) == 0, "no routed ROM: nothing")
    rs.current = { id = "bpre" }
    assert(#rnd.static_addrs(m) == 0, "another ROM's record (a ROM without a list of its own falls back to Emerald's file): nothing")
    rs.current = { id = "test" }
    local addrs, grp = rnd.static_addrs(m)
    assert(#addrs == 7 and addrs[2] == 0x08700012 and addrs[3] == 0x08700023 and grp[3] == 1 and grp[4] == 2 and grp[7] == 4,
      "every site: the argument after its command byte, grouped by entry")
    local bad = statics_env().mem
    bad.write8(0x08700050, 0xB7)
    assert(#rnd.static_addrs(bad) == 0, "a command byte that is not there: the ROM differs, nothing")

    local get = originals()
    local own, legend = {}, rnd.LEGEND
    for _, s in ipairs(syms.gifts.own_choice) do own[s] = true end
    for seed = 1, 200 do
      local g = rnd.plan(cfg({ rnd_statics = "gifts" }, seed), get, mem()).rnd_statics
      local a = rnd.plan(cfg({ rnd_statics = "all" }, seed), get, mem()).rnd_statics
      local l = rnd.plan(cfg({ rnd_statics = "all", rnd_legend = "on" }, seed), get, mem()).rnd_statics
      assert(g[1] == g[2] and g[2] == g[3] and a[5] == a[6], "one new species per entry, at every site of it")
      assert(g[5] == 406 and g[7] == 101, "gifts: the statics stay")
      assert(a[1] == g[1] and a[4] == g[4], "the same gifts in gifts and all")
      for _, x in ipairs({ a[1], a[4], a[5], a[7], l[7] }) do
        assert(rnd.valid(x) and not own[x] and not legend[x], "never a species a player picks, never a legendary: " .. x)
      end
      assert(legend[l[5]] and l[5] ~= 303 and not own[l[5]], "rnd_legend: a legendary static becomes a legendary")
      assert(l[1] == a[1], "rnd_legend moves no other draw")
    end
    local p5, p6 = rnd.plan(cfg({ rnd_statics = "all" }, 5), get, mem()).rnd_statics, rnd.plan(cfg({ rnd_statics = "all" }, 6), get, mem()).rnd_statics
    assert(not same(p5, p6), "another seed, other species")
    assert(rnd.plan(cfg({ rnd_statics = "off", rnd_starters = "total" }, 5), get, mem()).rnd_statics == nil, "off: nothing planned")

    -- the in-memory ROM: written, the same seed the same, back to the originals when off (a fresh object too)
    local orig = sites()
    local t = tweaks.new(env)
    t:apply(cfg({ rnd_statics = "all" }, 5))
    local w = sites()
    assert(w[1] ~= 398 and w[1] == w[2] and w[2] == w[3] and w[5] == w[6] and w[7] ~= 101, "written at every site")
    for i, c in ipairs(STATIC_CMDS) do assert(m.read8(c[1]) == c[2], "the command bytes stay") end
    t:apply(cfg({ rnd_statics = "gifts" }, 5))
    assert(at(1) == w[1] and at(5) == 406 and at(7) == 101, "gifts: the statics back, the gifts as in all")
    local t2 = tweaks.new(env)
    t2:apply(rules.merge({ rnd_seed = 5 }))
    assert(same(sites(), orig), "off: back to the originals")
  end)
  rs.current, rnd.STATICS = was_cur, was_list
  assert(ok, err)
end

-- the marts. The list is the routed ROM record's only, each pokemart command byte is checked and each list read up to its 0; every
-- list drawn from the shop pool (stream 312): never a key item, an HM or an item that costs nothing, no item twice in a mart, and a
-- Poké Ball a mart sold stays where it was.
local function shops_env()
  local env = F.rom_env()
  local m = env.mem
  for _, c in ipairs(MARTS) do
    m.write8(c[1], 0x86)
    for k = 0, 3 do m.write8(c[1] + 1 + k, (c[2] >> (8 * k)) & 0xFF) end
    for k, it in ipairs(c[3]) do m.write8(c[2] + (k - 1) * 2, it & 0xFF); m.write8(c[2] + (k - 1) * 2 + 1, it >> 8) end
    m.write8(c[2] + #c[3] * 2, 0); m.write8(c[2] + #c[3] * 2 + 1, 0)
  end
  m.write8(A.gItems + 259 * 44 + 26, 5)
  m.write8(A.gItems + 1 * 44 + 16, 0); m.write8(A.gItems + 1 * 44 + 17, 0)
  return env
end
function T.shops()
  local rs = require("lib.romselect")
  local was_cur, was_list = rs.current, rnd.STATICS
  rnd.STATICS = STATICS
  local env = shops_env()
  local m = env.mem
  local function items()
    local o = {}
    for _, c in ipairs(MARTS) do for k = 0, #c[3] do o[#o + 1] = m.read8(c[2] + k * 2) | m.read8(c[2] + k * 2 + 1) << 8 end end
    return o
  end
  local ok, err = pcall(function()
    rs.current = nil
    assert(#rnd.shop_addrs(m) == 0, "no routed ROM: nothing")
    rs.current = { id = "bpre" }
    assert(#rnd.shop_addrs(m) == 0, "another ROM's record: nothing")
    rs.current = { id = "test" }
    local addrs, grp = rnd.shop_addrs(m)
    assert(#addrs == 7 and addrs[1] == 0x08700200 and addrs[4] == 0x08700206 and addrs[5] == 0x08700220 and grp[4] == 1 and grp[5] == 2,
      "every item of every list, up to its 0, grouped by mart")
    local bad = shops_env().mem
    bad.write8(0x08700110, 0x87)
    assert(#rnd.shop_addrs(bad) == 0, "a command that is not pokemart (a decoration mart): the ROM differs, nothing")
    bad = shops_env().mem
    bad.write8(0x08700222, 0xFF); bad.write8(0x08700223, 0x7F)
    assert(#rnd.shop_addrs(bad) == 0, "an item id past the last item: not a mart list, nothing")

    local get = originals()
    local pool = {}
    for _, it in ipairs(rnd.shop_pool(mem())) do pool[it] = true end
    assert(not pool[259] and not pool[1] and not pool[339] and not pool[346] and pool[13] and pool[338], "the pool: no key item, no HM, nothing free")
    local moved = 0
    for seed = 1, 200 do
      local t = rnd.plan(cfg({ rnd_shops = "on" }, seed), get, mem()).rnd_shops
      assert(#t == 7 and t[1] == rnd.POKE_BALL, "the same length; the Poké Ball a mart sold stays")
      for i = 1, 7 do
        assert(pool[t[i]] or (i == 1 and t[i] == rnd.POKE_BALL), "only the pool: " .. t[i])
        for j = i + 1, 7 do
          assert(not (((i <= 4) == (j <= 4)) and t[i] == t[j]), "no item twice in one mart: " .. t[i])
        end
        if t[i] ~= get("rnd_shops")[i] then moved = moved + 1 end
      end
    end
    assert(moved >= 200 * 5, "the other items change")
    local p5, p6 = rnd.plan(cfg({ rnd_shops = "on" }, 5), get, mem()).rnd_shops, rnd.plan(cfg({ rnd_shops = "on" }, 6), get, mem()).rnd_shops
    assert(not same(p5, p6), "another seed, other items")
    assert(rnd.plan(cfg({ rnd_starters = "total" }, 5), get, mem()).rnd_shops == nil, "off: nothing planned")

    -- FireRed/LeafGreen runs a mart holding any TM as a TM mart (rnd.TM_MART), so a TM mart keeps only TMs and no other mart gets
    -- one. The TM case: HM01's pocket (TMs 289-338 and HM01 339 here, every other item another pocket).
    local was_tm = rnd.TM_MART
    local ok2, err2 = pcall(function()
      rnd.TM_MART = true
      local tmm = mem()
      for it = 289, 339 do tmm.write8(A.gItems + it * 44 + 26, 3) end
      local tget = function(k)
        if k == "rnd_shops" then return { 4, 13, 14, 18, 289, 300, 310 }, { 1, 1, 1, 1, 2, 2, 2 } end
        return get(k)
      end
      for seed = 1, 200 do
        local t = rnd.plan(cfg({ rnd_shops = "on" }, seed), tget, tmm).rnd_shops
        for i = 1, 4 do assert(not (t[i] >= 289 and t[i] <= 338), "a regular mart gets no TM: " .. t[i]) end
        for i = 5, 7 do assert(t[i] >= 289 and t[i] <= 338, "a TM mart sells only TMs: " .. t[i]) end
      end
    end)
    rnd.TM_MART = was_tm
    assert(ok2, err2)

    -- the in-memory ROM: written, the commands and the lists' ends as they were, back to the originals when off (a fresh object too)
    local orig = items()
    local t = tweaks.new(env)
    t:apply(cfg({ rnd_shops = "on" }, 5))
    local w = items()
    assert(w[1] == 4 and w[2] ~= 13 and w[5] == 0 and w[9] == 0 and w[6] ~= 85, "written in every list, each still ended by its 0")
    for _, c in ipairs(MARTS) do assert(m.read8(c[1]) == 0x86, "the commands stay") end
    assert(#rnd.shop_addrs(m) == 7, "a changed list reads to the same length")
    tweaks.new(env):apply(rules.merge({ rnd_seed = 5 }))
    assert(same(items(), orig), "off: back to the originals")
  end)
  rs.current, rnd.STATICS = was_cur, was_list
  assert(ok, err)
end

-- An evolution stone a mart sold stays where it was, as the balls do: a stone is what the evolution table uses on a species
-- (method EVO_ITEM); an item only traded with is redrawn like any other
function T.shops_keep_stones()
  local m = mem()
  for i, e in ipairs({ { 133, rnd.EVO_ITEM, 14 }, { 37, rnd.EVO_ITEM, 85 }, { 95, 6, 18 } }) do
    local a = rnd.EVO + e[1] * 40
    m.write16(a, e[2]); m.write16(a + 2, e[3]); m.write16(a + 4, i)
  end
  local s = rnd.stones(m)
  assert(s[14] and s[85] and not s[18] and not s[13], "the stones, read from the evolution table")
  local get = originals() -- mart 1: 4, 13, 14, 18; mart 2: 85, 86, 75
  local moved = {}
  for seed = 1, 200 do
    local t = rnd.plan(cfg({ rnd_shops = "on" }, seed), get, m).rnd_shops
    assert(t[1] == rnd.POKE_BALL and t[3] == 14 and t[5] == 85, "seed " .. seed .. ": the ball and the stones stay")
    for k, v in ipairs(t) do
      if v ~= get("rnd_shops")[k] then moved[k] = true end
      for j = k + 1, #t do assert(not (((k <= 4) == (j <= 4)) and t[j] == v), "no item twice in one mart: " .. v) end
    end
  end
  for _, k in ipairs({ 2, 4, 6, 7 }) do assert(moved[k], "the other slots are redrawn: " .. k) end
end

-- The backup blocks (lib/tweaks.lua M.DATA): each in a 0x100 block of its own (one MARK byte per block says its originals are kept), and
-- none starts inside another's span. the trades once shared 0xB200 with the trainer_ai table (855 x 4 bytes): whichever ran second
-- took the other's bytes for its originals.
function T.backup_blocks_apart()
  local span = { trainer_ai = 4 * 855, rnd_trades = 135, rnd_tm_moves = 300, rnd_statics = 2 * 50, rnd_shops = 2 * 233, rnd_starter_texts = 401 }
  local by = {}
  for _, d in ipairs(tweaks.DATA) do
    local b = d[3] // 0x100
    assert(not by[b], d[1] .. " shares the backup block of " .. tostring(by[b]))
    by[b] = d[1]
  end
  for _, d in ipairs(tweaks.DATA) do
    if span[d[1]] then
      for _, o in ipairs(tweaks.DATA) do
        assert(o == d or o[3] < d[3] or o[3] >= d[3] + span[d[1]], o[1] .. " starts inside " .. d[1] .. "'s backup")
      end
    end
  end
end

-- the spoiler log is a pure function of the rules, the plan and the originals
function T.spoiler_log()
  local get = originals()
  local function name(s) return "N" .. s end
  local function log(extra, seed, key)
    local r = cfg(extra, seed)
    return rnd.log(r, rnd.plan(r, get, mem()), get, name)
  end
  local off = log({}, 5)
  assert(off == rnd.LOG_TITLE .. "\nSeed 5\n", "no option on: the header and the seed alone")
  assert(log(ALL, 5) == log(ALL, 5), "the same inputs, the same bytes")
  assert(log(ALL, 5) ~= log(ALL, 6), "another seed, another log")
  assert(log(ALL, 5):sub(-1) == "\n" and not log(ALL, 5):find("\r"), "lines end in a line feed only")
  -- every table lists only what is on
  local only = log({ rnd_trades = "both" }, 5)
  assert(only:find("Trades\n", 1, true) and not only:find("Starters", 1, true) and not only:find("Wild", 1, true), "only the trades section")
  assert(select(2, only:gsub("\nTrade %d+: gives", "")) == 2, "one line per trade")
  local r = cfg({ rnd_trades = "both" }, 5)
  local P = rnd.plan(r, get, mem())
  local gv, asks = P.rnd_trades[12] | P.rnd_trades[13] << 8, P.rnd_trades[14] | P.rnd_trades[15] << 8
  assert(only:find(string.format("Trade 1: gives N%d (was N298), wants N%d (was N392)", gv, asks), 1, true), "the first trade's change is spelled out")
  -- one line per TM, the new move and the old
  local tl2 = log({ rnd_tm_moves = "on" }, 5)
  local P4 = rnd.plan(cfg({ rnd_tm_moves = "on" }, 5), get, mem())
  assert(tl2:find("\nTM moves\n", 1, true) and tl2:find(string.format("\nTM01: move %d (was 101)\n", P4.rnd_tm_moves[1]), 1, true)
    and select(2, tl2:gsub("\nTM%d%d: move ", "")) == 50, "TM moves: fifty lines")
  -- one line per entry of the statics list
  local sl = log({ rnd_statics = "all" }, 5)
  local P5 = rnd.plan(cfg({ rnd_statics = "all" }, 5), get, mem())
  assert(sl:find("\nGifts and static encounters\n", 1, true) and sl:find(string.format("\nGift: N%d (was N398)\n", P5.rnd_statics[1]), 1, true)
    and sl:find(string.format("\nEgg: N%d (was N360)\n", P5.rnd_statics[4]), 1, true)
    and select(2, sl:gsub("\nStatic: N", "")) == 2, "gifts and statics: one line per entry")
  -- one line per mart, the items in list order
  local shl = log({ rnd_shops = "on" }, 5)
  local P6 = rnd.plan(cfg({ rnd_shops = "on" }, 5), get, mem()).rnd_shops
  assert(shl:find("\nShops\n", 1, true) and shl:find(string.format("\nShop 1: items 4, %d, %d, %d (was 4, 13, 14, 18)\n", P6[2], P6[3], P6[4]), 1, true)
    and shl:find(string.format("\nShop 2: items %d, %d, %d (was 85, 86, 75)\n", P6[5], P6[6], P6[7]), 1, true)
    and select(2, shl:gsub("\nShop %d", "")) == 2, "shops: one line per mart")
  -- starters: the three slots, old and new
  local st = log({ rnd_starters = "total" }, 5)
  local P2 = rnd.plan(cfg({ rnd_starters = "total" }, 5), get, mem())
  assert(st:find(string.format("Starter 1: N277 -> N%d", P2.rnd_starters[1]), 1, true) and st:find("Starter 3: N283 ->", 1, true), "starters")
  -- wild: one line per encounter table, in the order the tables first appear
  local wl = log({ rnd_wild = "total" }, 5)
  assert(wl:find("\nTable 1: ", 1, true) and wl:find("\nTable 2: ", 1, true) and not wl:find("\nTable 3: ", 1, true), "two wild tables")
  assert(select(2, wl:match("Table 1: ([^\n]*)"):gsub(", ", "")) == 11, "twelve slots in table 1")
  -- trainers: one line per trainer, the party in slot order
  local tl = log({ rnd_trainers = "total" }, 5)
  assert(tl:find("\nTrainer 1: N%d+, N%d+\n") and tl:find("\nTrainer 3: N%d+, N%d+\n"), "trainers by number")
  -- types and evolutions list only what changed
  local ty = log({ rnd_types = "total" }, 5)
  assert(ty:find("\nTypes\n", 1, true) and ty:find("\nN1: ", 1, true) and not ty:find("\n-: ", 1, true), "types: species 0 is no Pokémon")
  assert(ty:find("Fighting", 1, true) or ty:find("Normal", 1, true), "type names")
  local ev = log({ rnd_evos = "random" }, 5)
  assert(ev:find("N1 evolves into N%d+ %(was N2%)"), "evolutions: the new target and the old")
  local P3 = rnd.plan(cfg({ rnd_evos = "random" }, 5), get, mem())
  local _, from = get("rnd_evos")
  local want = 0
  for i, v in ipairs(P3.rnd_evos) do if v ~= (get("rnd_evos"))[i] then want = want + 1 end end
  assert(select(2, ev:gsub("evolves into", "")) == want, "one line per changed evolution, none for an unchanged one")
  -- the glue: the plan of a running game and the names read from the ROM's table
  local env = trade_env(4)
  local t = tweaks.new(env)
  local rr = cfg({ rnd_trades = "both" }, 5)
  t:apply(rr)
  local text = rnd.log_text(t, rr, env.mem)
  assert(text:find("Seed 5", 1, true) and text:find("Trade 4: gives ", 1, true), "the log of a running game")
  assert(not text:find("#", 1, true), "every species has a name")
  assert(rnd.log_text(t, rules.merge({ rnd_seed = 5 }), env.mem) == "", "no option on: no log")
  t:apply(rules.merge({ rnd_seed = 5 }))
  assert(rnd.log_text(tweaks.new(env), rr, env.mem) == text, "the same text from a fresh object (the originals come from the backup)")
end


-- Emerald's starters are no script gift (sStarterMon), so lib/gifts.lua never needs them: no species to treat as own picks
function T.starter_gifts_is_empty_where_starters_are_not_scripts()
  assert(rnd.STARTERS and next(rnd.starter_gifts({ rnd_starters = { 25, 26, 27 } })) == nil, "Emerald: none")
  assert(next(rnd.starter_gifts({})) == nil and next(rnd.starter_gifts(nil)) == nil, "nothing planned: none")
end

-- The third player's card in a trio draws its three on stream 313: three species, none a starter, the same every time
function T.the_fourth_has_a_stream_of_its_own()
  local get = originals()
  local p, q = rnd.plan(cfg(ALL), get, mem()), rnd.plan(cfg(ALL), get, mem())
  assert(#p.rnd_fourth == 3, "three")
  local seen = {}
  for _, s in ipairs(p.rnd_starters) do seen[s] = true end
  for _, s in ipairs(p.rnd_fourth) do assert(not seen[s], "never a starter nor twice"); seen[s] = true end
  assert(same(p.rnd_fourth, q.rnd_fourth), "the same draw")
  assert(rnd.plan(cfg({ rnd_wild = "total" }), get, mem()).rnd_fourth == nil, "none with rnd_starters off")
end

-- Can a randomized run be left with no Pokémon able to learn an HM it needs? Species change and compatibility stays with the
-- species, and nothing in the draws keeps a learner obtainable: yes in principle. The way out is the game's own rule hm_bag (the HM
-- in the bag works in the field, no Pokémon needed), which either player may switch on in mid-run. Held here: no seed changes an
-- HM bit, and hm_bag is not a locked rule.
function T.hm_compatibility_is_never_drawn_and_hm_bag_stays_open()
  for _, k in ipairs(require("lib.rules").LOCKED) do assert(k ~= "hm_bag", "hm_bag must stay switchable in mid-run") end
  local get = originals()
  local tm = get("rnd_tms")
  for seed = 1, 100 do
    local p = rnd.plan(cfg({ rnd_tms = seed % 2 == 0 and "full" or "random" }, seed), get, mem())
    for i = 0, #tm - 1, 12 do
      assert(p.rnd_tms[i + 7] & 0xFC == tm[i + 7] & 0xFC and p.rnd_tms[i + 8] == tm[i + 8], "HMs, seed " .. seed)
    end
  end
end

-- ---- trainers' Pokémon evolve with their level (rnd_evolved) ----------------------------------------------------------

-- A made-up evolution table over the originals: rows { species, method, param, target } in species order, written into the
-- memory's gEvolutionTable (method and level are read there; the targets come from the list, as with random evolutions)
local function evolutions(O, m, rows)
  local evo, from, n = {}, {}, {}
  for _, e in ipairs(rows) do
    for k = n[e[1]] or 0, 4 do m.write16(rnd.EVO + e[1] * 40 + k * 8, 0) end
  end
  for _, e in ipairs(rows) do
    local k = n[e[1]] or 0
    n[e[1]] = k + 1
    local a = rnd.EVO + e[1] * 40 + k * 8
    m.write16(a, e[2]); m.write16(a + 2, e[3]); m.write16(a + 4, e[4])
    evo[#evo + 1] = e[4]; from[#from + 1] = e[1]
  end
  O.rnd_evos = { evo, from }
end

-- a party list of { species, level, trainer }
local function parties(O, list)
  local s, lv, own = {}, {}, {}
  for i, w in ipairs(list) do s[i], lv[i], own[i] = w[1], w[2], w[3] or i end
  O.rnd_trainers = { s, own }
  O.trainer_level = { lv, own }
end

local function teams(O, m, list, extra, seed)
  parties(O, list)
  local get = function(k) return O[k][1], O[k][2] end
  return rnd.plan(cfg(extra or { rnd_evolved = "level" }, seed), get, m).rnd_trainers
end

function T.evolved_off_plans_as_before()
  local get = originals()
  local function digest(p)
    local keys, h = {}, 2166136261
    for k in pairs(p) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local s = k .. ":" .. table.concat(p[k], ",") .. ";"
      for i = 1, #s do h = ((h ~ s:byte(i)) * 16777619) & 0xFFFFFFFF end
    end
    return string.format("%08x", h)
  end
  -- the digests of these two plans as the planner drew them before rnd_evolved existed ("every option" has one trade request
  -- drawn again since "both" asks only for what the run's wild tables hold; every other table is the same)
  local all = rnd.plan(cfg(ALL), get, mem())
  assert(digest(all) == "71eb1ec4", "every option: " .. digest(all))
  local two = rnd.plan(cfg({ rnd_trainers = "similar", rnd_leaders = "type" }), get, mem())
  assert(digest(two) == "c2ba9e3c", "trainers and leaders: " .. digest(two))
  assert(not rnd.any(cfg({ rnd_evolved = "off" })) and rnd.any(cfg({ rnd_evolved = "level" })), "it plans on its own")
  local saved = rnd.decode(rnd.encode(cfg({ rnd_evolved = "40", rnd_ours = "on" })))
  assert(saved.rnd_evolved == "40" and saved.rnd_ours == "on", "the save keeps it")
  -- turned on, only the parties change: every other table is drawn as without it
  local on = rnd.plan(cfg({ rnd_wild = "total", rnd_types = "total", rnd_evolved = "50" }), get, mem())
  local off = rnd.plan(cfg({ rnd_wild = "total", rnd_types = "total" }), get, mem())
  assert(same(on.rnd_wild, off.rnd_wild) and same(on.rnd_types, off.rnd_types) and off.rnd_trainers == nil and on.rnd_trainers)
end

function T.evolved_follows_the_level_and_the_thresholds()
  local _, O = originals()
  local m = mem()
  evolutions(O, m, { { 1, 4, 20, 2 }, { 2, 4, 40, 3 }, { 4, 4, 55, 5 }, { 5, 4, 60, 6 } })
  local function at(s, level, mode) return teams(O, m, { { s, level } }, { rnd_evolved = mode or "level" })[1] end
  assert(at(1, 19) == 1 and at(1, 20) == 2 and at(1, 21) == 2, "below, at, above")
  assert(at(1, 39) == 2 and at(1, 40) == 3 and at(1, 41) == 3, "the second step")
  for _, n in ipairs({ 30, 40, 50 }) do
    local mode = tostring(n)
    assert(at(4, n - 1, mode) == 4, mode .. ": below")
    assert(at(4, n, mode) == 6 and at(4, n + 1, mode) == 6, mode .. ": fully evolved from it on")
    assert(at(1, 25, mode) == 2 and at(1, 19, mode) == 1, mode .. ": below it, as with the level")
  end
  assert(at(4, 54) == 4 and at(4, 55) == 5 and at(4, 100) == 6, "no threshold: the table's level")
  -- each kind of method without a level counts as one level; Shedinja is never made
  for method, need in pairs({ [1] = 25, [2] = 25, [3] = 25, [5] = 37, [6] = 37, [7] = 32, [15] = 30 }) do
    assert(rnd.EVOLVE_AT[method] == need, "method " .. method)
    evolutions(O, m, { { 7, method, 93, 8 } })
    assert(at(7, need - 1) == 7 and at(7, need) == 8 and at(7, need + 1) == 8, "method " .. method)
  end
  evolutions(O, m, { { 301, 14, 20, 303 }, { 301, 13, 20, 302 } })
  for seed = 1, 20 do assert(teams(O, m, { { 301, 100 } }, { rnd_evolved = "30" }, seed)[1] == 302, "Ninjask, not Shedinja") end
end

function T.evolved_branches_by_the_seed_and_loops_end()
  local _, O = originals()
  local m = mem()
  local rows = {}
  for _, to in ipairs({ 134, 135, 136, 196, 197 }) do rows[#rows + 1] = { 133, 7, 93, to } end
  evolutions(O, m, rows)
  local list = {}
  for i = 1, 30 do list[i] = { 133, 40 } end
  local a, b = teams(O, m, list), teams(O, m, list)
  assert(same(a, b), "the same seed, the same branches")
  assert(not same(a, teams(O, m, list, nil, 8)), "another seed, other branches")
  local seen, n = {}, 0
  for _, s in ipairs(a) do
    assert(s ~= 133, "evolved")
    if not seen[s] then seen[s] = true; n = n + 1 end
  end
  assert(n >= 3, "several branches: " .. n)
  -- a loop (random evolutions can make one): two steps at most, no species twice
  evolutions(O, m, { { 10, 4, 5, 11 }, { 11, 4, 5, 10 }, { 20, 4, 5, 20 }, { 30, 4, 5, 31 }, { 31, 4, 5, 32 }, { 32, 4, 5, 33 } })
  local t = teams(O, m, { { 10, 50 }, { 11, 50 }, { 20, 50 }, { 30, 50 } })
  assert(t[1] == 11 and t[2] == 10 and t[3] == 20 and t[4] == 32, table.concat(t, ","))
  -- random evolutions on: the random table is the one followed
  local get = originals()
  local evo, from = get("rnd_evos")
  local m2 = mem()
  local rows2 = {}
  for i = 1, #evo do rows2[i] = { from[i], 4, 10, evo[i] } end
  local _, O2 = originals()
  evolutions(O2, m2, rows2)
  parties(O2, { { 1, 15 }, { 4, 15 } })
  local p = rnd.plan(cfg({ rnd_evos = "random", rnd_evolved = "level" }), function(k) return O2[k][1], O2[k][2] end, m2)
  local first = {}
  for i, to in ipairs(p.rnd_evos) do first[from[i]] = first[from[i]] or to end
  for i, s in ipairs({ 1, 4 }) do
    local want = first[first[s]] or first[s]
    if want == s then want = first[s] end
    assert(p.rnd_trainers[i] == want, "the random line of " .. s)
  end
  assert(p.rnd_trainers[1] ~= 3 or p.rnd_trainers[2] ~= 6, "not the original line")
end

function T.evolved_leaves_the_rival_and_keeps_a_leaders_type()
  local _, O = originals()
  local m = mem()
  evolutions(O, m, { { 277, 4, 16, 278 }, { 278, 4, 36, 279 }, { 16, 4, 18, 17 } })
  local t = teams(O, m, { { 277, 50 }, { 278, 50 }, { 16, 50 } })
  assert(t[1] == 277 and t[2] == 278 and t[3] == 17, "the rival's starter keeps its own stages: " .. table.concat(t, ","))
  -- with random starters its line follows them, as without rnd_evolved
  local with = teams(O, m, { { 277, 50 }, { 278, 50 }, { 283, 50 } }, { rnd_starters = "total", rnd_evolved = "level" })
  local without = teams(O, m, { { 277, 50 }, { 278, 50 }, { 283, 50 } }, { rnd_starters = "total" })
  assert(same(with, without), "never a second evolution")

  -- a leader (trainer 10) and a plain trainer (13): each becomes species 150 (a legendary: in no draw, so its
  -- type moves no other draw), which the leader takes only when it keeps the type
  local saved = package.loaded["data.trainer_cats"]
  package.loaded["data.trainer_cats"] = { cat = {}, person = { [10] = "leader:1" } }
  local ok, err = pcall(function()
    local types = O.rnd_types[1]
    local function typed(s, a, b) types[s * 2 + 1], types[s * 2 + 2] = a, b or a end
    for s = 0, 411 do typed(s, 0) end
    for s = 100, 110 do typed(s, 11) end -- the only type with six species or more besides Normal
    for seed = 1, 20 do
      local base = teams(O, m, { { 100, 30, 10 }, { 100, 30, 13 } }, { rnd_leaders = "type" }, seed)
      local ty = types[base[1] * 2 + 1]
      evolutions(O, m, { { base[1], 4, 10, 150 } })
      typed(150, ty == 0 and 11 or 0)
      local e = teams(O, m, { { 100, 30, 10 }, { base[1], 30, 13 } }, { rnd_leaders = "type", rnd_evolved = "level" }, seed)
      assert(e[1] == base[1], "it would break the theme: stays, seed " .. seed)
      assert(e[2] == 150, "a plain trainer's evolves, seed " .. seed)
      typed(150, ty)
      local f = teams(O, m, { { 100, 30, 10 } }, { rnd_leaders = "type", rnd_evolved = "level" }, seed)
      assert(f[1] == 150, "the same type: evolves, seed " .. seed)
    end
  end)
  package.loaded["data.trainer_cats"] = saved
  assert(ok, err)
end

-- a game without the trainer_level row: the level is the byte two before each species of the ROM's party
function T.evolved_reads_the_level_in_the_party()
  local _, O = originals()
  local m = mem()
  evolutions(O, m, { { 1, 4, 20, 2 } })
  local t, party = A.gTrainers, 0x08600000
  m.write8(t, 0); m.write8(t + 32, 2); m.write32(t + 36, party)
  for k, level in ipairs({ 19, 20 }) do m.write8(party + (k - 1) * 8 + 2, level); m.write16(party + (k - 1) * 8 + 4, 1) end
  O.rnd_trainers, O.trainer_level = { { 1, 1 }, { 0, 0 } }, nil
  local p = rnd.plan(cfg({ rnd_evolved = "level" }), function(k) return O[k][1], O[k][2] end, m).rnd_trainers
  assert(p[1] == 1 and p[2] == 2, table.concat(p, ","))
end

-- A trainer's hand-written moves: a replaced Pokémon is born with its new species' own (the engine's rule over the ROM's list), an
-- unchanged one keeps what was written
function T.trainer_moves_follow_the_species()
  local m, LIST = F.mem(), 0x08700000
  m.write32(rnd.LEARNSETS + 4 * 5, LIST)
  -- level 4 teaches a move already known; past four the oldest goes
  for i, e in ipairs({ { 1, 33 }, { 1, 45 }, { 4, 33 }, { 7, 73 }, { 10, 22 }, { 15, 79 }, { 20, 230 } }) do
    m.write16(LIST + 2 * (i - 1), e[1] << 9 | e[2])
  end
  m.write16(LIST + 14, 0xFFFF)
  assert(table.concat(rnd.default_moves(m, 5, 15), ",") == "45,73,22,79")
  assert(table.concat(rnd.default_moves(m, 5, 1), ",") == "33,45")
  local a, b = 0x08701004, 0x08701014 -- two species, their level two bytes before
  m.write8(a - 2, 15); m.write8(b - 2, 15); m.write16(a, 5); m.write16(b, 9)
  local slots, groups, written = {}, {}, {}
  for n = 1, 2 do
    for j = 0, 3 do slots[#slots + 1] = 0; groups[#groups + 1] = n; written[#written + 1] = 100 * n + j end
  end
  local v = rnd.trainer_moves(m, { a, b }, { 4, 9 }, slots, groups, written)
  assert(v and table.concat(v, ",") == "45,73,22,79,200,201,202,203", "the first was replaced, the second was not")
  assert(rnd.trainer_moves(m, { a, b }, { 5, 9 }, slots, groups, written) == false, "nothing replaced: the originals stay")
end

return T
