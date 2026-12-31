-- SPDX-License-Identifier: GPL-3.0-or-later

-- Lib/achieve.lua, the detection of the achievements catalogue
-- on the four families: Emerald, FireRed, Radical Red 4.1 and a second CFRU build. Each family runs
-- with its own data (symbols, flags, pairs, names) over a memory that FAILS on any write: the module only reads. Every achievement has a
-- case that fires it and one that must stay quiet; the rule classes (cheat, room, ledger) have their own cases.
local T = {}
local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
local DATA = here .. "/../data/"

local FAMILIES = {
  { fam = "em", dir = DATA, count = 60 },
  { fam = "fr", dir = DATA .. "bpre/", count = 60 },
  { fam = "rr41", dir = DATA .. "rr41/", count = 58 },
}

-- runs fn(fam_record) with every lib.* and data.* module loaded from that family's data, then puts the loaded game back
local function with_data(rec, fn)
  local keep = {}
  for k, v in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then keep[k] = v end end
  for k in pairs(keep) do package.loaded[k] = nil end
  local function searcher(name)
    local sub = name:match("^data%.(.+)$")
    local p = sub and rec.dir .. sub .. ".lua"
    local f = p and io.open(p, "r")
    if f then f:close(); return function() return dofile(p) end, p end
  end
  table.insert(package.searchers, 2, searcher)
  local ok, err = xpcall(fn, debug.traceback)
  table.remove(package.searchers, 2)
  for k in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then package.loaded[k] = nil end end
  for k, v in pairs(keep) do package.loaded[k] = v end
  if not ok then error(err, 0) end
end

-- ---- memory: sparse bytes; reads work, every write the module could make FAILS ---------------------------------------------

local function mock()
  local b = {}
  local m = { bytes = b }
  function m.read8(a) return b[a] or 0 end
  function m.read16(a) return m.read8(a) | (m.read8(a + 1) << 8) end
  function m.read32(a) return m.read16(a) | (m.read16(a + 2) << 16) end
  function m.readRange(a, n)
    local t = {}
    for i = 0, n - 1 do t[#t + 1] = string.char(b[a + i] or 0) end
    return table.concat(t)
  end
  local function stray() error("achieve.lua wrote to the game's memory", 3) end
  m.write8, m.write16, m.write32, m.writeRange, m.rom_write8 = stray, stray, stray, stray, stray
  -- the test's own setup (not the module's): poke
  function m.poke8(a, v) b[a] = v & 0xFF end
  function m.poke16(a, v) m.poke8(a, v); m.poke8(a + 1, v >> 8) end
  function m.poke32(a, v) m.poke16(a, v); m.poke16(a + 2, v >> 16) end
  return m
end

local SB1, SB2, BAGS = 0x02010000, 0x02016000, 0x02020000
local KEY = 0x5A5A1234
local ST = { STEPS = 5, TOTAL_BATTLES = 7, POKEMON_CAPTURES = 11, EVOLVED_POKEMON = 14, USED_POKECENTER = 15 } -- pret game_stat.h

-- A game in memory for the loaded family, with the module built over it (lib.achieve is required inside with_data)
local function world(fam)
  local syms, flags = require("data.symbols"), require("data.flags")
  local A, K, named = syms.addr, syms.const, flags.named
  local save_lib, mon_lib = require("lib.save"), require("lib.mon")
  local m = mock()
  m.poke32(A.gSaveBlock1Ptr, SB1); m.poke32(A.gSaveBlock2Ptr, SB2)
  m.poke32(SB2 + K.SB2_KEY, KEY)
  for i = 0, 63 do m.poke32(SB1 + K.SB1_GAME_STATS + i * 4, KEY) end -- every game stat reads 0
  for i = 0, 7 do m.poke8(SB2 + i, 0xBB + i) end; m.poke16(SB2 + 0x0A, 0x1234); m.poke16(SB2 + 0x0C, 0x5678) -- name and trainer id
  local ach = require("lib.achieve").new(m, save_lib.new(m), { family = fam })
  local w = { m = m, A = A, K = K, named = named, syms = syms, ach = ach, fam = fam, bag_n = 0, mons = 0, last = {}, all = {},
    cheats = require("lib.cheats"), mon_lib = mon_lib, achieve = require("lib.achieve"), save_lib = save_lib }
  local HOME = (save_lib.HOME_SB2 and SB2 or SB1) + K.SB1_UNUSED

  function w:flag(id, on)
    local a, bit = SB1 + K.SB1_FLAGS + id // 8, 1 << (id % 8)
    if K.CFRU_EXT_FLAGS and id >= 0x900 and id < 0x1900 then a = K.CFRU_EXT_FLAGS + (id - 0x900) // 8 end
    m.poke8(a, on == false and (m.read8(a) & ~bit) or (m.read8(a) | bit))
  end
  function w:var(id, v)
    local idx = id - 0x4000
    if K.CFRU_EXT_VARS and idx >= 0x1000 and idx < 0x1200 then m.poke16(K.CFRU_EXT_VARS + (idx - 0x1000) * 2, v)
    else m.poke16(SB1 + K.SB1_VARS + idx * 2, v) end
  end
  function w:stat(id, v) m.poke32(SB1 + K.SB1_GAME_STATS + id * 4, v ~ KEY) end
  function w:bag(item, q)
    local n = self.bag_n
    self.bag_n = n + 1
    if K.BAG_PTR then
      for i = 1, 5 do m.poke32(K.BAG_PTR + 8 * (i - 1), BAGS + (i - 1) * 0x800) end
      m.poke16(BAGS + n * 4, item); m.poke16(BAGS + n * 4 + 2, (q or 1) ~ (KEY & 0xFFFF))
    else
      m.poke16(SB1 + K.SB1_BAG + n * 4, item); m.poke16(SB1 + K.SB1_BAG + n * 4 + 2, (q or 1) ~ (KEY & 0xFFFF))
    end
  end
  function w:own(nat)
    local base = (save_lib.DEX_IN_SB1 and SB1 or SB2) + K.SB2_DEX_OWNED + (nat - 1) // 8
    m.poke8(base, m.read8(base) | (1 << ((nat - 1) % 8)))
  end
  function w:mon(o)
    o = o or {}
    local a = A.gPlayerParty + self.mons * 100
    self.mons = self.mons + 1
    m.poke8(A.gPlayerPartyCount, self.mons)
    m.poke8(a + mon_lib.FLAGS, 2 | (o.egg and 4 or 0))
    m.poke8(a + mon_lib.LEVEL, o.level or 10)
    m.poke32(a, o.shiny and 0 or 0x12345678); m.poke32(a + 4, 0)
  end
  function w:minutes(mins) m.poke16(SB2 + 0x0E, mins // 60); m.poke8(SB2 + 0x10, mins % 60) end
  function w:cheat() self:var(K.VAR_COOP_CHEAT, 0x8000) end
  function w:modified(n) m.poke16(HOME + 0x20, 0x4D44); m.poke8(HOME + 0x22, n) end
  function w:clear() self:flag(named.FLAG_SYS_GAME_CLEAR) end
  -- the RUN1 record of the design: o = { fresh, bits (extra flag bits), ai, cat, plus, mode, mvar, loads, preset (name), seat, rnd, leaders, measured }
  function w:ledger(o)
    local lib = self.achieve
    local bits = (o.fresh == false and 0 or lib.BIT.born_fresh) | (o.bits or 0)
    local preset = 0
    for i, p in ipairs(lib.PRESETS) do if p == o.preset then preset = i end end
    local raw = string.pack("<c4BBBBBBI2BBBBBB", "RUN1", o.version or 1, bits, o.ai or 0xFF, o.cat or 0xFF, o.plus or 0, o.mode or 0, o.mvar or 0,
      o.loads or 0, preset, o.seat or 0, o.rnd or 0, o.leaders or 0, o.measured or 0)
    for i = 1, #raw do m.poke8(HOME + lib.RUN.OFF + i - 1, raw:byte(i)) end
  end
  function w:tick(ctx)
    self.last = self.ach:tick(ctx)
    for _, e in ipairs(self.last) do self.all[#self.all + 1] = e end
    return self.last
  end
  function w:has(id) for _, e in ipairs(self.all) do if e.id == id then return e end end return nil end
  function w:count(id) local n = 0 for _, e in ipairs(self.all) do if e.id == id then n = n + 1 end end return n end
  -- a look before (the baseline of the edges), the setup, and the game clear when the achievement is one; then the look that counts
  function w:run(case, setup, ctx)
    self:tick(ctx)
    if setup then setup(self) end
    if case.edge then self:clear() end
    return self:tick(ctx)
  end
  return w
end

local function ids_of(ach)
  local t = {}
  for _, id in ipairs(ach:ids()) do t[id] = true end
  return t
end

-- ---- the cases: one achievement, how it fires, how it stays quiet -------------------------------------------------------------

local function first_of_kind(prs, kind)
  local ids = {}
  for id, row in pairs(prs) do if row[2] == kind then ids[#ids + 1] = id end end
  table.sort(ids)
  return ids
end

local ROOM = { room = true }

-- the cases of one family: { id = { edge, ctx, yes = function(w), no = function(w) or nil } }
local function cases(w)
  local K, named, S, fam = w.K, w.named, w.syms, w.fam
  local prs = require("data.pairs")
  local C = {}
  local function case(id, c) assert(not C[id], "case twice: " .. id); C[id] = c end
  local ids_sorted = {}
  for id in pairs(prs) do ids_sorted[#ids_sorted + 1] = id end
  table.sort(ids_sorted)
  local rival, pair2, leader = first_of_kind(prs, 5)[1], first_of_kind(prs, 2)[1], first_of_kind(prs, fam == "rr41" and 4 or 1)[1]

  case("story_starter", { yes = function(x) x:flag(K.FLAG_SYS_POKEMON_GET) end, no = function(x) x:flag(K.BADGE1_FLAG) end })
  for n = 1, 8 do
    case("story_badge_" .. n, { yes = function(x) x:flag(K.BADGE1_FLAG + n - 1) end,
      no = function(x) x:flag(K.BADGE1_FLAG + n % 8) end })
  end
  case("story_champion", { yes = function(x) x:clear() end })
  case("story_running_shoes", { yes = function(x) x:flag(named.FLAG_SYS_B_DASH) end })
  case("story_rival_first", { yes = function(x) x:flag(K.TRAINER_FLAGS_START + rival) end,
    no = function(x) x:flag(K.TRAINER_FLAGS_START + pair2) end })
  local dex = fam == "em" and { 25, 50, 100, 200 } or fam == "fr" and { 25, 50, 100 } or { 50, 100, 250, 500 }
  for _, n in ipairs(dex) do
    case("dex_owned_" .. n, { yes = function(x) for i = 1, n do x:own(i) end end,
      no = function(x) for i = 1, n - 1 do x:own(i) end end })
  end
  case("col_full_party", { yes = function(x) for _ = 1, 6 do x:mon() end end, no = function(x) for _ = 1, 5 do x:mon() end end })
  case("col_level_100", { yes = function(x) x:mon({ level = 100 }) end, no = function(x) x:mon({ level = 99 }) end })
  case("col_shiny", { yes = function(x) x:mon({ shiny = true }) end, no = function(x) x:mon({}) end })
  case("col_legendary", { yes = function(x) x:own(S.legend_dex[1]) end, no = function(x) x:own(25) end })
  case("bat_first_win", { yes = function(x) x.m.poke8(x.A.gBattleOutcome, K.B_OUTCOME_WON); x.m.poke32(x.A.gBattleTypeFlags, K.BT_TRAINER) end,
    no = function(x) x.m.poke8(x.A.gBattleOutcome, K.B_OUTCOME_WON) end }) -- a won wild battle
  case("bat_trainers_50", { yes = function(x) for i = 1, 50 do x:flag(K.TRAINER_FLAGS_START + ids_sorted[i]) end end,
    no = function(x) for i = 1, 49 do x:flag(K.TRAINER_FLAGS_START + ids_sorted[i]) end end })
  case("bat_battles_500", { yes = function(x) x:stat(ST.TOTAL_BATTLES, 500) end, no = function(x) x:stat(ST.TOTAL_BATTLES, 499) end })
  case("bat_catch_100", { yes = function(x) x:stat(ST.POKEMON_CAPTURES, 100) end, no = function(x) x:stat(ST.POKEMON_CAPTURES, 99) end })
  case("bat_evolve_10", { yes = function(x) x:stat(ST.EVOLVED_POKEMON, 10) end, no = function(x) x:stat(ST.EVOLVED_POKEMON, 9) end })
  case("bat_steps_20k", { yes = function(x) x:stat(ST.STEPS, 20000) end, no = function(x) x:stat(ST.STEPS, 19999) end })
  case("fun_play_10h", { yes = function(x) x:minutes(600) end, no = function(x) x:minutes(599) end })
  case("fun_master_ball_kept", { edge = true, yes = function(x) x:bag(K.ITEM_MASTER_BALL) end, no = function(x) x:bag(K.ITEM_MASTER_BALL + 1) end })
  case("fun_one_mon_champion", { edge = true, yes = function(x) x:mon() end, no = function(x) x:mon(); x:mon() end })
  case("fun_no_center_clear", { edge = true, yes = function(x) x:stat(ST.USED_POKECENTER, 0) end,
    no = function(x) x:stat(ST.USED_POKECENTER, 2) end })

  -- co-op: P rules need the room
  case("coop_first_pair_win", { ctx = ROOM, yes = function(x) x.ach:note("pair_win", { opponent = pair2 }) end })
  case("coop_pair_win_100", { ctx = { room = true, pair = { won = 100 } }, qctx = { room = true, pair = { won = 99 } }, yes = function() end })
  case("coop_caught_25", { ctx = { room = true, pair = { caught = 25 } }, qctx = { room = true, pair = { caught = 24 } }, yes = function() end })
  case("coop_hours_10", { ctx = { room = true, pair = { minutes = 600 } }, qctx = { room = true, pair = { minutes = 599 } }, yes = function() end })
  case("coop_first_trade", { ctx = ROOM, yes = function(x) x.ach:note("trade") end, qctx = {} , no = function(x) x.ach:note("trade") end })
  case("coop_first_gift", { ctx = ROOM, yes = function(x) x.ach:note("gift") end, qctx = {}, no = function(x) x.ach:note("gift") end })
  case("coop_duel_win", { ctx = ROOM, yes = function(x) x:var(K.VAR_COOP_DUEL_WINS, 1) end })
  case("coop_badge_pair", { ctx = ROOM, yes = function(x) x.ach:note("pair_win", { opponent = leader }) end,
    no = function(x) x.ach:note("pair_win", { opponent = pair2 }) end })
  case("coop_all_leaders_pair", { ctx = ROOM, yes = function(x) x:ledger({ leaders = 0xFF }) end, no = function(x) x:ledger({ leaders = 0x7F }) end })
  case("coop_champion_pair", { edge = true, ctx = ROOM, qctx = {}, yes = function() end })

  -- challenges: the ledger says which preset the run began with
  local function chal(id, preset, o)
    o = o or {}
    case(id, { edge = true, ctx = o.room and ROOM or nil, qctx = o.room and {} or nil,
      yes = function(x) x:ledger({ preset = preset, rnd = o.rnd and 1 or 0 }) end,
      no = function(x) x:ledger({ preset = o.rnd and preset or "ironmon_survival", rnd = 0 }) end })
  end
  chal("chal_nuzlocke", "nuzlocke")
  chal("chal_hardcore_nuzlocke", "hardcore_nuzlocke")
  chal("chal_soul_link", "soul_link", { room = true })
  chal("chal_monolocke", "monolocke")
  chal("chal_super_nuzlocke", "super_nuzlocke", { rnd = true })
  for _, p in ipairs({ "standard", "ultimate", "kaizo", "survival" }) do chal("chal_ironmon_" .. p, "ironmon_" .. p, { rnd = true }) end

  -- difficulty
  local function four(x) for i = 0, 3 do x:flag(K.BADGE1_FLAG + i) end end
  case("dif_extreme_badges_4", { yes = function(x) x:ledger({ ai = 4 }); four(x) end, no = function(x) x:ledger({ ai = 1 }); four(x) end })
  case("dif_extreme_clear", { edge = true, yes = function(x) x:ledger({ ai = 4 }) end, no = function(x) x:ledger({ ai = 1 }) end })
  case("dif_extreme_plus_clear", { edge = true, ctx = ROOM, yes = function(x) x:ledger({ ai = 4, plus = 1 }) end, no = function(x) x:ledger({ ai = 4, plus = 0 }) end })

  -- family rows
  if fam == "em" or fam == "fr" then
    chal("chal_randomlocke", "randomlocke", { rnd = true })
    chal("chal_soul_link_random", "soul_link_random", { rnd = true, room = true })
    case("story_national_dex", { yes = function(x)
        x.m.poke8(SB2 + K.SB2_DEX_MAGIC, K.NAT_MAGIC); x:var(K.NAT_VAR, K.NAT_VALUE); x:flag(K.NAT_FLAG); x:clear()
      end, no = function(x)
        x.m.poke8(SB2 + K.SB2_DEX_MAGIC, K.NAT_MAGIC); x:var(K.NAT_VAR, K.NAT_VALUE); x:flag(K.NAT_FLAG) end })
    case("story_hm_all", { yes = function(x) for i = K.ITEM_HM01, K.ITEM_HM08 do x:bag(i) end end,
      no = function(x) for i = K.ITEM_HM01, K.ITEM_HM08 - 1 do x:bag(i) end end })
  end
  if fam == "em" then
    local table_at = require("lib.names")("sSpeciesToNationalPokedexNum")
    local function nat(x, sp, n) x.m.poke16(table_at + (sp - 1) * 2, n) end
    case("story_bike", { yes = function(x) x:flag(named.FLAG_RECEIVED_BIKE) end })
    case("col_both_bikes", { yes = function(x) x:bag(S.gifts.bikes[1]); x:bag(S.gifts.bikes[2]) end, no = function(x) x:bag(S.gifts.bikes[1]) end })
    case("col_feebas", { yes = function(x) nat(x, K.SPECIES_FEEBAS, 349); x:own(349) end, no = function(x) nat(x, K.SPECIES_FEEBAS, 349); x:own(350) end })
    case("col_johto_starter", { yes = function(x) nat(x, S.gifts.own_choice[2], 155); x:own(155) end,
      no = function(x) nat(x, S.gifts.own_choice[2], 155); x:own(25) end })
  end
  if fam == "fr" then
    case("dex_kanto_complete", { yes = function(x) for i = 1, 150 do x:own(i) end end, no = function(x) for i = 1, 149 do x:own(i) end; x:own(151) end })
    case("story_bike", { yes = function(x) x:bag(K.ITEM_BICYCLE) end })
    case("fun_coin_case", { yes = function(x) x:flag(named.FLAG_GOT_COIN_CASE) end })
  end
  if fam == "fr" or fam == "rr41" then
    case("story_ss_ticket", { yes = function(x) x:flag(named.FLAG_GOT_SS_TICKET) end })
    case("col_rods", { yes = function(x) for _, n in ipairs({ "OLD", "GOOD", "SUPER" }) do x:flag(named["FLAG_GOT_" .. n .. "_ROD"]) end end,
      no = function(x) x:flag(named.FLAG_GOT_OLD_ROD); x:flag(named.FLAG_GOT_GOOD_ROD) end })
  end
  if fam == "rr41" then
    local hard = S.own_mode_hardest
    case("dif_extreme_hack_hardest", { edge = true,
      yes = hard and function(x) x:ledger({ ai = 4, mode = 1 << (hard - 1) }) end,
      no = function(x) x:ledger({ ai = 4, mode = 0xFF & ~(hard and (1 << (hard - 1)) or 0) }) end })
    case("chal_hack_randomlocke", { edge = true, yes = function(x) x:ledger({ preset = "nuzlocke", rnd = 1 }) end,
      no = function(x) x:ledger({ preset = "nuzlocke", rnd = 0 }) end })
  end
  if fam == "rr41" then
    local r, g = S.own_mode_restricted, S.own_mode_min_grinding
    case("chal_hack_restricted", { edge = true, yes = function(x) x:ledger({ mode = 1 << (r - 1) }) end,
      no = function(x) x:ledger({ mode = 1 << (r - 1), bits = x.achieve.BIT.mode_changed }) end })
    case("fun_min_grinding_clear", { edge = true, yes = function(x) x:ledger({ mode = 1 << (g - 1) }) end,
      no = function(x) x:ledger({ mode = 0 }) end })
  end
  return C
end

local function each_family(fn)
  for _, rec in ipairs(FAMILIES) do
    with_data(rec, function() fn(rec, world(rec.fam)) end)
  end
end

-- ---- tests ----------------------------------------------------------------------------------------------------------

function T.catalogue_sizes_and_ids()
  each_family(function(rec, w)
    local ids = w.ach:ids()
    assert(#ids == rec.count, rec.fam .. ": " .. #ids .. " achievements, the design says " .. rec.count)
    local seen = {}
    for _, e in ipairs(w.ach.cat) do
      assert(not seen[e.id], "twice: " .. e.id)
      seen[e.id] = true
      assert(e.group:match("^%a%a$") and (e.shown == "visible" or e.shown == "hidden"), e.id)
    end
    local has = function(id) return seen[id] == true end
    assert(has("story_starter") and has("dif_extreme_plus_clear") and has("coop_champion_pair"), rec.fam)
    assert(has("col_feebas") == (rec.fam == "em"), rec.fam .. " col_feebas")
    assert(has("fun_coin_case") == (rec.fam == "fr"), rec.fam .. " fun_coin_case")
    assert(has("chal_randomlocke") == (rec.fam == "em" or rec.fam == "fr"), rec.fam .. " chal_randomlocke")
    assert(has("story_ss_ticket") == (rec.fam == "fr" or rec.fam == "rr41"), rec.fam .. " story_ss_ticket")
    assert(has("dif_extreme_hack_hardest") == (rec.fam == "rr41"), rec.fam .. " hardest")
    assert(has("chal_hack_restricted") == (rec.fam == "rr41"), rec.fam .. " restricted")
    assert(has("dex_kanto_complete") == (rec.fam == "fr"), rec.fam .. " kanto")
    assert(has("dex_owned_200") == (rec.fam == "em") and has("dex_owned_500") == (rec.fam == "rr41"), rec.fam .. " dex")
  end)
end

function T.every_achievement_has_a_firing_and_a_quiet_case()
  each_family(function(rec, w0)
    local C = cases(w0)
    local ids = ids_of(w0.ach)
    for id in pairs(ids) do assert(C[id], rec.fam .. ": no case for " .. id) end
    for id in pairs(C) do assert(ids[id], rec.fam .. ": a case for " .. id .. ", which this family lacks") end
    local fired = 0
    for id, c in pairs(C) do
      local ctx_yes, ctx_no = c.ctx, c.qctx or c.ctx
      if c.yes then
        local w = world(rec.fam)
        local ev = w:run(c, c.yes, ctx_yes)
        local e = w:has(id)
        assert(e, rec.fam .. ": " .. id .. " did not fire")
        assert(e.as == nil, rec.fam .. ": " .. id .. " is assisted without a cheat")
        fired = fired + 1
        -- once only: the next look repeats nothing
        w:tick(ctx_yes)
        assert(w:count(id) == 1, rec.fam .. ": " .. id .. " fired " .. w:count(id) .. " times")
      else
        error(rec.fam .. ": " .. id .. " has no firing case")
      end
      -- quiet: the near miss (or nothing) must not fire it
      local q = world(rec.fam)
      q:run(c, c.no, ctx_no)
      assert(not q:has(id), rec.fam .. ": " .. id .. " fired on its near miss")
    end
    assert(fired == rec.count, rec.fam .. ": fired " .. fired)
  end)
end

function T.a_look_that_unlocks_more_than_the_window_loses_none()
  each_family(function(rec, w)
    -- a save far into the game, met for the first time: every badge and story flag is set at once
    for id = 1, 0x900 do w:flag(id) end
    for nat = 1, 386 do w:own(nat) end
    w:minutes(6000)
    local ev = w:tick()
    assert(#ev > w.achieve.KEEP, rec.fam .. ": the case needs more than the window, got " .. #ev)
    local sent = {}
    for _, e in ipairs(w.ach:view().ev) do sent[e.id] = true end
    for _, e in ipairs(ev) do assert(sent[e.id], rec.fam .. ": " .. e.id .. " never reached the status line") end
  end)
end

function T.family_is_detected_from_the_data()
  for _, rec in ipairs(FAMILIES) do
    with_data(rec, function()
      local lib = require("lib.achieve")
      local got = lib.family(require("data.symbols"), require("data.flags"))
      assert(got == rec.fam or (rec.fam == "em" and got == "em"), rec.fam .. " detected as " .. tostring(got))
    end)
  end
end

function T.cheats_make_an_unlock_assisted()
  each_family(function(rec, w)
    w:cheat()
    w:flag(w.K.FLAG_SYS_POKEMON_GET)
    local ev = w:tick()
    local e = w:has("story_starter")
    assert(e and e.as == 1, rec.fam .. ": a cheat tags the story achievement assisted")
    assert(#ev == 1)
  end)
end

function T.p_rules_need_the_room_and_the_partner_s_cheat_tags_them()
  each_family(function(rec, w)
    w:tick({ room = true })
    w.ach:note("trade")
    w:tick({})                                   -- not together at the look: nothing
    assert(not w:has("coop_first_trade"), rec.fam)
    w.ach:note("trade")
    w:tick({ room = true, partner_cheat = true })
    local e = w:has("coop_first_trade")
    assert(e and e.as == 1, rec.fam .. ": the partner's cheat tags a pair achievement")
  end)
  each_family(function(rec, w)
    w:cheat()
    w:tick({ room = true })
    w.ach:note("gift")
    w:tick({ room = true })
    assert(w:has("coop_first_gift").as == 1, rec.fam .. ": own cheat tags a pair achievement")
  end)
end

local function expect(w, ledger, ctx, id, want)
  local x = world(w.fam)
  x:tick(ctx)
  x:ledger(ledger)
  x:clear()
  x:tick(ctx)
  assert((x:has(id) ~= nil) == want, w.fam .. ": " .. id .. " should " .. (want and "" or "not ") .. "fire")
end

function T.challenge_and_difficulty_completions_are_void_in_every_broken_case()
  each_family(function(rec, w)
    local B = w.achieve.BIT
    local good = { preset = "nuzlocke" }
    expect(w, good, nil, "chal_nuzlocke", true)
    expect(w, { preset = "nuzlocke", fresh = false }, nil, "chal_nuzlocke", false)                 -- not born fresh: an old run
    expect(w, { preset = "nuzlocke", bits = B.preset_broken }, nil, "chal_nuzlocke", false)       -- a preset key changed
    expect(w, { preset = "nuzlocke", version = 2 }, nil, "chal_nuzlocke", false)                  -- another record version
    expect(w, { preset = "hardcore_nuzlocke" }, nil, "chal_nuzlocke", false)                      -- another preset
    expect(w, { preset = nil }, nil, "chal_nuzlocke", false)                                      -- no preset at all
    -- the "modified" mark and the cheat bit
    local x = world(rec.fam)
    x:tick(); x:ledger(good); x:modified(1); x:clear(); x:tick()
    assert(not x:has("chal_nuzlocke"), rec.fam .. ": a modified save is void")
    x = world(rec.fam)
    x:tick(); x:ledger(good); x:cheat(); x:clear(); x:tick()
    assert(not x:has("chal_nuzlocke"), rec.fam .. ": a cheat voids a challenge")
    -- no ledger at all: the old save
    x = world(rec.fam)
    x:tick(); x:clear(); x:tick()
    assert(not x:has("chal_nuzlocke") and not x:has("dif_extreme_clear"), rec.fam .. ": no ledger, no X and no D")
    assert(x:has("story_champion"), rec.fam .. ": S achievements still unlock without it")
    -- Soul Link: the room, and the partner's cheat
    expect(w, { preset = "soul_link" }, { room = true }, "chal_soul_link", true)
    expect(w, { preset = "soul_link" }, {}, "chal_soul_link", false)
    expect(w, { preset = "soul_link" }, { room = true, partner_cheat = true }, "chal_soul_link", false)

    -- D: Extreme at the first battle, never lowered, never easier, no manual load, no cheat
    expect(w, { ai = 4 }, nil, "dif_extreme_clear", true)
    expect(w, { ai = 4, bits = B.level_lowered }, nil, "dif_extreme_clear", false)
    expect(w, { ai = 4, bits = B.easier }, nil, "dif_extreme_clear", false)
    expect(w, { ai = 4, loads = 1 }, nil, "dif_extreme_clear", false)
    expect(w, { ai = 1 }, nil, "dif_extreme_clear", false)                                       -- one under the top
    expect(w, { ai = 0xFF }, nil, "dif_extreme_clear", false)                                    -- before the first battle
    expect(w, { ai = 5, cat = 4 }, nil, "dif_extreme_clear", true)                               -- custom with every category at Extreme
    expect(w, { ai = 5, cat = 1 }, nil, "dif_extreme_clear", false)
    expect(w, { ai = 4, plus = 1 }, ROOM, "dif_extreme_plus_clear", true)
    expect(w, { ai = 4, plus = 1 }, nil, "dif_extreme_clear", true)                              -- Extreme+ also grants Extreme's badge
    expect(w, { ai = 4, plus = 2 }, ROOM, "dif_extreme_plus_clear", false)                    -- a run played all alone (pending) is not Extreme+
    expect(w, { ai = 4, plus = 2 }, nil, "dif_extreme_clear", true)                              -- but Extreme's own badge comes
    expect(w, { ai = 4, plus = 1, bits = B.plus_dropped }, ROOM, "dif_extreme_plus_clear", false)
    -- Extreme+ plays only in pair battles, so its badge wants the partner in the room, not cheating, and no hold
    expect(w, { ai = 4, plus = 1 }, nil, "dif_extreme_plus_clear", false)
    expect(w, { ai = 4, plus = 1 }, { room = true, partner_cheat = true }, "dif_extreme_plus_clear", false)
    expect(w, { ai = 4, plus = 1 }, { room = true, hold = true }, "dif_extreme_plus_clear", false)
    expect(w, { ai = 4, plus = 1 }, nil, "dif_extreme_clear", true)                              -- alone, Extreme's own badge still comes
    expect(w, { ai = 4, plus = 1, bits = B.plus_dropped }, nil, "dif_extreme_clear", true)
    -- Radical Red has no badge. A run that began at Original (the default, its top real level) earns neither the Champion achievement
    -- nor the 4-badges one, but the hack's hardest-mode achievement still asks only for the top real level plus the mode; a record that holds the
    -- old 4 keeps counting. Elsewhere Original is below the top and nothing changes.
    local rr = rec.fam == "rr41"
    expect(w, { ai = 2 }, nil, "dif_extreme_clear", false)
    -- on Radical Red the record keeps Original (2) and the badge is the Extreme+ key's (played the whole way); elsewhere nothing changes
    expect(w, { ai = 2, plus = 1 }, nil, "dif_extreme_clear", rr)
    expect(w, { ai = 2, plus = 1, bits = B.plus_dropped }, nil, "dif_extreme_clear", false)
    expect(w, { ai = 2, plus = 2 }, nil, "dif_extreme_clear", false)
    expect(w, { ai = 2, plus = 1, bits = B.level_lowered }, nil, "dif_extreme_clear", false)
    expect(w, { ai = 2, plus = 1 }, ROOM, "dif_extreme_plus_clear", rr)
    expect(w, { ai = 3 }, nil, "dif_extreme_clear", not rr)                                      -- Hard: the top real level elsewhere
    expect(w, { ai = 5, cat = 2 }, nil, "dif_extreme_clear", false)
    local hard = w.syms.own_mode_hardest
    if type(hard) == "number" then
      expect(w, { ai = 2, mode = 1 << (hard - 1) }, nil, "dif_extreme_hack_hardest", rr)
      expect(w, { ai = 4, mode = 1 << (hard - 1) }, nil, "dif_extreme_hack_hardest", true)
      expect(w, { ai = 1, mode = 1 << (hard - 1) }, nil, "dif_extreme_hack_hardest", false)
    end
    do -- the 4-badges one on Radical Red
      local y = world(rec.fam)
      y:tick(); y:ledger({ ai = 2 })
      for i = 0, 3 do y:flag(y.K.BADGE1_FLAG + i) end
      y:tick()
      assert(not y:has("dif_extreme_badges_4"), rec.fam .. ": four badges at Original earn nothing (below the top, or no badge on Radical Red)")
    end
    x = world(rec.fam)
    x:tick(); x:ledger({ ai = 4 }); x:cheat(); x:clear(); x:tick()
    assert(not x:has("dif_extreme_clear"), rec.fam .. ": a cheat voids the difficulty badge")
    -- the hack mode travels with the event
    x = world(rec.fam)
    x:tick(); x:ledger({ ai = 4, mode = 5, mvar = 300 }); x:clear(); x:tick()
    local e = x:has("dif_extreme_clear")
    assert(e and e.mode == 5 and e.mv == 300, rec.fam .. ": the D event carries the hack mode")
  end)
end

function T.m_rule_is_void_when_a_measured_option_was_used()
  each_family(function(rec, w)
    local M = w.achieve.MEASURED
    expect(w, { measured = 0 }, nil, "fun_no_center_clear", true)
    expect(w, { measured = M.conv_heal }, nil, "fun_no_center_clear", false)
    expect(w, { measured = M.conv_pc }, nil, "fun_no_center_clear", false)
    expect(w, { measured = M.conv_candies }, nil, "fun_no_center_clear", true) -- an option that does not measure it
    local x = world(rec.fam) -- an old save has no ledger: M still unlocks as S
    x:tick(); x:clear(); x:tick()
    assert(x:has("fun_no_center_clear"), rec.fam)
  end)
end

function T.edges_need_a_look_before_and_start_again_with_another_save()
  each_family(function(rec, w)
    -- a save that is already clear at the first look: no edge
    w:clear(); w:ledger({ ai = 4 }); w:bag(w.K.ITEM_MASTER_BALL)
    w:tick()
    assert(not w:has("dif_extreme_clear") and not w:has("fun_master_ball_kept"), rec.fam .. ": an already clear save fires no edge")
    assert(w:has("story_champion"), rec.fam .. ": the state itself still counts")
    -- another save (another trainer) loaded: its clear flag is not an edge of this one
    local x = world(rec.fam)
    x:tick()
    x:ledger({ ai = 4 }); x:clear()
    x.m.poke16(SB2 + 0x0A, 0x9999) -- the trainer id of another save
    x:tick()
    assert(not x:has("dif_extreme_clear"), rec.fam .. ": a different save is not an edge")
    -- an older copy of the same save (play time goes back) starts the baseline again
    x = world(rec.fam)
    x:minutes(300); x:tick()
    x:ledger({ ai = 4 }); x:clear(); x:minutes(100)
    x:tick()
    assert(not x:has("dif_extreme_clear"), rec.fam .. ": an older copy is not an edge")
    -- the duel wins: a value already there at the first look is the baseline, a step up is a win
    x = world(rec.fam)
    x:var(x.K.VAR_COOP_DUEL_WINS, 3)
    x:tick(ROOM)
    assert(not x:has("coop_duel_win"), rec.fam)
    x:var(x.K.VAR_COOP_DUEL_WINS, 4)
    x:tick(ROOM)
    assert(x:has("coop_duel_win"), rec.fam)
  end)
end

function T.pair_counters_are_counted_while_together()
  each_family(function(rec, w)
    -- the captures stat and the play time grow while in a room: counted; outside it: not
    w:stat(ST.POKEMON_CAPTURES, 100); w:minutes(100)
    w:tick(ROOM)
    for i = 1, 5 do
      w:stat(ST.POKEMON_CAPTURES, 100 + i * 5); w:minutes(100 + i * 2)
      w:tick(ROOM)
    end
    assert(w.ach:pair_caught() == 25 and w:has("coop_caught_25"), rec.fam .. ": caught " .. w.ach:pair_caught())
    assert(w.ach:pair_minutes() == 10, rec.fam .. ": minutes " .. w.ach:pair_minutes())
    w:stat(ST.POKEMON_CAPTURES, 200); w:minutes(150)
    w:tick({})
    assert(w.ach:pair_caught() == 25 and w.ach:pair_minutes() == 10, rec.fam .. ": apart, nothing counts")
    -- the wins: 100 notes
    for _ = 1, 99 do w.ach:note("pair_win", {}) end
    w:tick(ROOM)
    assert(not w:has("coop_pair_win_100"), rec.fam)
    w.ach:note("pair_win", {})
    w:tick(ROOM)
    assert(w:has("coop_pair_win_100"), rec.fam)
  end)
end

function T.the_view_keeps_the_last_events()
  each_family(function(rec, w)
    w.achieve.KEEP = 5 -- the list keeps the newest few
    assert(w.ach:view() == nil, "nothing yet")
    for i = 0, 7 do w:flag(w.K.BADGE1_FLAG + i) end
    w:flag(w.K.FLAG_SYS_POKEMON_GET); w:clear(); w:flag(w.named.FLAG_SYS_B_DASH)
    w:minutes(700)
    w:tick({ seat = 2 })
    local v = w.ach:view()
    -- the look that unlocked them carries them all; the next look with something new cuts the window again
    assert(v and v.seq >= 12 and #v.ev == v.seq and v.ev[#v.ev].n == v.seq, rec.fam .. ": seq " .. tostring(v and v.seq))
    assert(v.ev[1].n == 1 and v.ev[1].seat == 2)
    assert(#w:tick({}) == 0, "no repeats")
    local ids = {}
    for _, e in ipairs(w.last) do ids[#ids + 1] = e.id end
    assert(w.ach.fired.story_badge_8 and w.ach.fired.fun_play_10h)
    for nat = 1, 60 do w:own(nat) end
    w:tick({})
    v = w.ach:view()
    assert(#w.last > 0 and #w.last < 5 and #v.ev == 5 and v.ev[#v.ev].n == v.seq and v.ev[1].n == v.seq - 4, rec.fam .. ": " .. #v.ev)
  end)
end

function T.the_preset_list_covers_every_challenge_preset_of_the_portal()
  local f = assert(io.open(here .. "/../../portal/project/profiles.gd", "r"))
  local gd = f:read("a"); f:close()
  local lib = require("lib.achieve")
  local index = {}
  for i, p in ipairs(lib.PRESETS) do assert(not index[p], "twice: " .. p); index[p] = i end
  local n = 0
  for line in gd:gmatch("[^\n]+") do
    local id = line:match('{"id": "([a-z_0-9]+)"')
    if id and line:find('"challenge": true', 1, true) then
      n = n + 1
      assert(index[id], "challenge preset " .. id .. " of profiles.gd is not in achieve.PRESETS (append it; the list is append-only)")
    end
  end
  assert(n >= 11 and #lib.PRESETS >= n, "the portal's challenge presets: " .. n)
end

function T.nothing_is_written_and_no_address_is_literal()
  -- the memory above errors on any write; this reads the module's source for a literal GBA address as well
  local f = assert(io.open(here .. "/../lib/achieve.lua", "r"))
  local src = f:read("a"); f:close()
  assert(not src:find("0x0[238]%x%x%x%x%x%x"), "a literal address in lib/achieve.lua")
  assert(not src:find("write%d*%("), "achieve.lua must not call a write function")
end

-- The counts of the locked counting achievements (Ach:progress): per counter, cut at its goal, never for a hidden one
function T.the_counting_achievements_say_how_far_they_are()
  each_family(function(rec, w)
    local seen = 0
    for _, e in ipairs(w.ach.cat) do
      if e.count then
        seen = seen + 1
        assert(e.shown == "visible", rec.fam .. ": a hidden achievement counts: " .. e.id)
      end
    end
    assert(seen >= 12, rec.fam .. ": " .. seen)
    assert(w.ach:progress() == nil, rec.fam .. ": nothing before a look")
    local ids = {}
    for id in pairs(require("data.pairs")) do ids[#ids + 1] = id end
    table.sort(ids)
    for i = 1, 31 do w:flag(w.K.TRAINER_FLAGS_START + ids[i]) end
    w:stat(ST.STEPS, 25000); w:stat(ST.TOTAL_BATTLES, 7)
    w:tick({})
    local p, sig = w.ach:progress()
    assert(p.n.tr == 31, rec.fam .. ": trainers " .. tostring(p.n.tr))
    assert(p.n.bt == 7 and p.n.dx == 0, rec.fam .. ": battles " .. tostring(p.n.bt))
    assert(p.n.st == nil, rec.fam .. ": an unlocked one has no count")
    assert(p.n.pw == nil and p.n.pc == nil and p.n.pm == nil, rec.fam .. ": apart, this game holds no pair counter")
    assert(p.n.bg == nil, rec.fam .. ": no Extreme run, no badge count")
    assert(type(p.who) == "string" and type(p.tid) == "number", rec.fam .. ": whose save")
    local _, again = w.ach:progress()
    assert(again == sig, rec.fam .. ": the same numbers, the same signature")
    w:tick({ room = true, pair = { won = 3, caught = 40, minutes = 59 } })
    p = w.ach:progress()
    assert(p.n.pw == 3 and p.n.pm == 59, rec.fam .. ": the pair's counters in a room")
    assert(p.n.pc == nil, rec.fam .. ": 40 of 25 is unlocked, not counted")
  end)
  each_family(function(rec, w) -- the count never passes the goal, even while a void rule keeps the row locked
    w.ach:note("pair_win", {})
    w:tick({ room = true, hold = true, pair = { won = 500, caught = 500, minutes = 9000 } })
    local n = w.ach:progress().n
    assert(n.pw == 100 and n.pc == 25 and n.pm == 600, rec.fam .. ": " .. tostring(n.pw) .. " " .. tostring(n.pc) .. " " .. tostring(n.pm))
  end)
end

-- On the status line the counts change only when a number does, and at most every 10 s
function T.the_counts_reach_the_status_line_at_most_every_ten_seconds()
  local F = require("test.fake")
  local Coop = require("lib.coop")
  local S = require("data.symbols")
  local A = S.addr
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  env.socket = F.relay().socket
  local c = Coop.new(env)
  local steps = 100
  local stat = c.save.stat
  c.save.stat = function(self, id) if id == 5 then return steps end return stat(self, id) end
  local changes, last = {}, nil
  local function frames(n)
    for _ = 1, n do
      c:on_frame(); F.stub_frame(env)
      local v = c:x_view()
      local now = v and v.ach and v.ach.p and v.ach.p.n.st
      if now and now ~= last then last = now; changes[#changes + 1] = c.frame end
    end
  end
  c:set_extras({ ac = true })
  frames(200)
  assert(last == 100 and #changes == 1, "the first count: " .. tostring(last))
  local rev = c.x.rev
  frames(1400)
  assert(c.x.rev == rev and #changes == 1, "nothing moved: the status key stays (" .. (c.x.rev - rev) .. ")")
  for _ = 1, 30 do steps = steps + 1; frames(60) end -- a step counted at every look for 30 s
  assert(#changes >= 3 and #changes <= 5, "changes: " .. #changes)
  for i = 3, #changes do assert(changes[i] - changes[i - 1] >= 600, "every " .. (changes[i] - changes[i - 1]) .. " frames") end
  c:set_extras({})
  assert(c:x_view() == nil, "asked off: the line is quiet again")
end

-- The status line (Coop:x_view().ach): nothing until the portal asks (set_extras ac), then the unlocks of the game in the room
function T.the_status_line_carries_unlocks_only_when_asked()
  local F = require("test.fake")
  local Coop = require("lib.coop")
  local K = require("data.symbols").const
  local A = require("data.symbols").addr
  local relay = F.relay()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  env.socket = relay.socket
  local c = Coop.new(env)
  local function frames(n) for _ = 1, n do c:on_frame(); F.stub_frame(env) end end
  F.set_flag(env, K.FLAG_SYS_POKEMON_GET)
  F.set_flag(env, K.BADGE1_FLAG)
  frames(200)
  assert(c:x_view() == nil, "off by default: nothing on the status line")
  c:set_extras({ ac = true })
  frames(200)
  local v = c:x_view()
  assert(v and v.ach and v.ach.seq >= 2, "asked: the unlocks arrive")
  local ids = {}
  for _, e in ipairs(v.ach.ev) do ids[e.id] = true end
  assert(ids.story_starter and ids.story_badge_1, "the starter and the first badge")
  assert(c.x.ach_err == nil, tostring(c.x.ach_err))
  c:set_extras({})
  assert(c:x_view() == nil, "asked off: the line is quiet again")
end

-- own_achievements off: the portal asks, and this player's game still records nothing
function T.a_player_who_turned_them_off_gets_none()
  local F = require("test.fake")
  local Coop = require("lib.coop")
  local K, A = require("data.symbols").const, require("data.symbols").addr
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  env.socket = F.relay().socket
  local c = Coop.new(env)
  local function frames(n) for _ = 1, n do c:on_frame(); F.stub_frame(env) end end
  F.set_flag(env, K.FLAG_SYS_POKEMON_GET)
  c.pair.rules = { own_achievements = false }
  c:set_extras({ ac = true })
  frames(200)
  assert(c.x.ach == nil, "never looked")
  c.pair.rules = {}
  frames(200)
  assert(c.x.ach and #c:x_view().ach.ev > 0, "on again: the starter counts")
end

-- ---- the clean/assisted bit between the two hosts ("ac", docs/protocol.md) --------------------------------------------

function T.hold_keeps_the_pair_events_until_the_partner_s_bit_is_known()
  each_family(function(rec, w)
    w:tick({ room = true })
    w.ach:note("trade")
    w:tick({ room = true, hold = true })
    assert(not w:has("coop_first_trade"), rec.fam .. ": nothing fires while the bit is on its way")
    w:tick({ room = true, partner_cheat = true })
    local e = w:has("coop_first_trade")
    assert(e and e.as == 1, rec.fam .. ": the held event fires once the bit is known, assisted when the partner cheated")
  end)
  each_family(function(rec, w)
    w:tick({ room = true })
    w.ach:note("gift")
    w:tick({ room = true, hold = true })
    w:tick({ room = true })
    local e = w:has("coop_first_gift")
    assert(e and not e.as, rec.fam .. ": clean when the bit says clean")
  end)
  -- a challenge shared by two is void for both when the partner cheated, and waits like the others
  each_family(function(rec, w)
    expect(w, { preset = "soul_link" }, { room = true, hold = true }, "chal_soul_link", false)
    expect(w, { preset = "soul_link" }, { room = true, partner_cheat = false }, "chal_soul_link", true)
  end)
end

-- The game-clear edge is seen while the partner's bit is still on its way: it waits, like the pair events
function T.hold_keeps_the_game_clear_edge()
  each_family(function(rec, w)
    w:tick({ room = true })
    w:clear()
    w:tick({ room = true, hold = true })
    assert(not w:has("coop_champion_pair"), rec.fam .. ": nothing fires while the bit is on its way")
    w:tick({ room = true })
    assert(w:has("coop_champion_pair"), rec.fam .. ": the pair's clear fires once the bit is known")
  end)
end

-- A duel won while the partner's bit is on its way waits too: the step of the save's counter is still there at the next look
function T.hold_keeps_the_duel_win()
  each_family(function(rec, w)
    w:var(w.K.VAR_COOP_DUEL_WINS, 3)
    w:tick({ room = true })
    w:var(w.K.VAR_COOP_DUEL_WINS, 4)
    w:tick({ room = true, hold = true })
    assert(not w:has("coop_duel_win"), rec.fam .. ": nothing fires while the bit is on its way")
    w:tick({ room = true })
    assert(w:has("coop_duel_win"), rec.fam .. ": the duel win fires once the bit is known")
  end)
  -- the first look, held: what the save already holds is the baseline, not a win
  each_family(function(rec, w)
    w:var(w.K.VAR_COOP_DUEL_WINS, 3)
    w:tick({ room = true, hold = true })
    w:tick({ room = true })
    assert(not w:has("coop_duel_win"), rec.fam .. ": an old win is no edge")
    w:var(w.K.VAR_COOP_DUEL_WINS, 4)
    w:tick({ room = true })
    assert(w:has("coop_duel_win"), rec.fam)
  end)
end

-- The partner drops between a pair event and the next look: it still happened with them
function T.a_pair_event_survives_the_partner_dropping_before_the_look()
  each_family(function(rec, w)
    w:tick({ room = true })
    w.ach:note("trade", { with = false })
    w:tick({ room = false })
    local e = w:has("coop_first_trade")
    assert(e and not e.as, rec.fam .. ": the trade made with the partner counts")
    w.ach:note("gift") -- nobody was there
    w:tick({ room = false })
    assert(not w:has("coop_first_gift"), rec.fam)
  end)
  each_family(function(rec, w)
    w:tick({ room = true })
    w.ach:note("trade", { with = true })
    w:tick({ room = false })
    local e = w:has("coop_first_trade")
    assert(e and e.as == 1, rec.fam .. ": their cheat bit as it was noted")
  end)
end

-- Every one of the eight has a pairing, so each can be beaten as a pair and each needs its bit
function T.the_eight_leaders_can_be_reached_in_every_game()
  each_family(function(rec, w)
    local prs, K = require("data.pairs"), w.K
    for n = 1, 8 do assert(prs[K["GYM_LEADER_" .. n]], rec.fam .. ": leader " .. n .. " has no pairing") end
    w:ledger({ leaders = 0x7F })
    w:tick({ room = true })
    assert(not w:has("coop_all_leaders_pair"), rec.fam .. ": seven are not eight")
    w:ledger({ leaders = 0xFF })
    w:tick({ room = true })
    assert(w:has("coop_all_leaders_pair"), rec.fam .. ": all eight")
  end)
end

-- Radical Red saves from before the mod knew Clair: the pair beat her beside her other row (38), which left no eighth bit but
-- marked both rows. That pair of marks counts as the eighth; her own mark alone does not
function T.rr41_an_older_pair_win_against_clair_still_counts()
  each_family(function(rec, w)
    local K = w.K
    if rec.fam ~= "rr41" then return assert(K.LEADER_8_OLD_MATE == nil, rec.fam .. ": no older pairing") end
    w:ledger({ leaders = 0x7F })
    w:flag(K.TRAINER_FLAGS_START + K.GYM_LEADER_8)
    w:tick({ room = true })
    assert(not w:has("coop_all_leaders_pair"), "beaten alone is not beaten as a pair")
    w:flag(K.TRAINER_FLAGS_START + K.LEADER_8_OLD_MATE)
    w:tick({ room = true })
    assert(w:has("coop_all_leaders_pair"), "both marks of the old pair battle")
  end)
end

-- Two clients on the fake relay (as hud_test.lua)
local function pair_world()
  local F = require("test.fake")
  local Coop = require("lib.coop")
  local A = require("data.symbols").addr
  local relay = F.relay()
  local seen = {}
  local handle = relay.handle
  relay.handle = function(s, msg) seen[msg.t] = (seen[msg.t] or 0) + 1; return handle(s, msg) end
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, 0, 9, 10, 10, 1, 0)
  F.game_boot(envB, 0, 9, 12, 10, 2, 1)
  envA.mem.write8(A.sGlobalScriptContextStatus, 2)
  envB.mem.write8(A.sGlobalScriptContextStatus, 2)
  envA.socket, envB.socket = relay.socket, relay.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  local w = { relay = relay, a = a, b = b, envA = envA, envB = envB, seen = seen, F = F }
  function w.frames(n)
    for _ = 1, n do
      relay.pump(a.sock or { poll = function() end }, b.sock or { poll = function() end })
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(a:host("127.0.0.1"))
  w.frames(1)
  assert(b:join(a.room, "127.0.0.1"))
  w.frames(5)
  assert(a.partner_present and b.partner_present)
  local K = require("data.symbols").const
  w.F.set_flag(envA, K.FLAG_SYS_POKEMON_GET); w.F.set_flag(envB, K.FLAG_SYS_POKEMON_GET)
  function w.cheat(c, env)
    local cheats = require("lib.cheats")
    c.save:write_var(cheats.VAR, cheats.mark(c.save:var(cheats.VAR), 1))
  end
  function w.unlock(c, id)
    for _, e in ipairs(c.x.ach and c.x.ach:view() and c.x.ach:view().ev or {}) do if e.id == id then return e end end
  end
  return w
end

function T.the_bit_travels_only_when_the_portal_asks_and_both_hosts_hold_the_other_s()
  local w = pair_world()
  w.frames(200)
  assert(not w.seen.ac, "nothing at the defaults")
  w.a:set_extras({ ac = true })
  w.frames(120)
  assert(w.a.x.pc == 0 and w.b.x.pc == 0, "A asked and B answered; B now holds A's bit as well (A told it): " .. tostring(w.a.x.pc) .. tostring(w.b.x.pc))
  local n = w.seen.ac
  w.frames(300)
  assert(w.seen.ac == n, "nothing more while nothing changes")
  -- B (the guest) turns cheat mode on: the same code path tells the host
  w.cheat(w.b)
  w.b:set_extras({ ac = true })
  w.frames(60)
  assert(w.a.x.pc == 1, "the host learns the guest's bit")
  w.cheat(w.a)
  w.frames(60)
  assert(w.b.x.pc == 1, "and the guest the host's")
end

function T.a_pair_event_unlocks_for_both_and_a_cheater_makes_it_assisted_for_both()
  local w = pair_world()
  w.a:set_extras({ ac = true }); w.b:set_extras({ ac = true })
  w.frames(120)
  w.a:_x_note("trade"); w.b:_x_note("trade")
  w.frames(130)
  local ea, eb = w.unlock(w.a, "coop_first_trade"), w.unlock(w.b, "coop_first_trade")
  assert(ea and eb and not ea.as and not eb.as, "clean on both")
  assert(ea.seat == 1 and eb.seat == 2, "host and guest are the same code, only the seat differs")
  -- a cheater on one side only
  local x = pair_world()
  x.cheat(x.b)
  x.a:set_extras({ ac = true }); x.b:set_extras({ ac = true })
  x.frames(120)
  x.a:_x_note("gift"); x.b:_x_note("gift")
  x.frames(130)
  local fa, fb = x.unlock(x.a, "coop_first_gift"), x.unlock(x.b, "coop_first_gift")
  assert(fa and fb and fa.as == 1 and fb.as == 1, "assisted on both")
end

-- The end of a won pair battle writes the leader's bit in both games, with the portal's achievements off as well
function T.a_won_pair_battle_against_a_leader_reaches_the_run_record()
  local w = pair_world()
  local K = require("data.symbols").const
  w.frames(60)
  for _, c in ipairs({ w.a, w.b }) do
    local pump = c.pair.pump
    c.pair.o = { a = K.GYM_LEADER_3, b = 0 }
    c.pair.pump = function(self) self.pump = pump; return { outcome = require("lib.pair").OUTCOME.WON, sent = 0, recv = 0 } end
  end
  w.frames(3)
  for _, env in ipairs({ w.envA, w.envB }) do
    local L = require("lib.achieve").ledger(env.mem)
    assert(L and L.leaders == 4, "the third leader's bit: " .. tostring(L and L.leaders))
  end
end

function T.a_quiet_case_out_of_the_room_fires_nothing_and_an_old_peer_counts_as_clean()
  local w = pair_world()
  w.a:set_extras({ ac = true }); w.b:set_extras({ ac = true })
  w.frames(120)
  w.b:leave()
  w.frames(60)
  w.a:_x_note("trade")
  w.frames(130)
  assert(not w.unlock(w.a, "coop_first_trade"), "no partner: no pair entry")
  -- an old peer never answers: the event waits the grace time and then counts as clean
  local o = pair_world()
  o.b._x_on_ac = function() end
  o.a:set_extras({ ac = true })
  o.frames(30)
  o.a:_x_note("gift")
  o.frames(60)
  assert(not o.unlock(o.a, "coop_first_gift"), "held while the bit may still come")
  o.frames(400)
  local e = o.unlock(o.a, "coop_first_gift")
  assert(e and not e.as, "clean after the grace time")
end

-- The client says with whom a pair event happened: their bit is kept past their drop, and not handed to the next partner
function T.a_pair_event_noted_after_the_partner_left_carries_their_bit()
  local w = pair_world()
  w.a.x.o.ac, w.b.x.o.ac = true, true
  w.cheat(w.b, w.envB)
  w.frames(400)
  assert(w.a.x.pc == 1, "A knows B cheats")
  w.relay.drop(w.b.sock); w.b:disconnect()
  w.frames(30)
  w.a:_x_note("trade")
  w.frames(130)
  local e = w.unlock(w.a, "coop_first_trade")
  assert(e and e.as == 1, "the trade counts, assisted")
end

-- The app's own path to a challenge achievement: the line portal.gd builds, sent by game_panels.gd, run against a real client.
-- Nothing fills the record by hand.
function T.a_challenge_picked_in_the_app_reaches_the_run_record_and_unlocks()
  local function source(name)
    local root = (arg and arg[0] or "lua/test/run.lua"):gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
    local f = assert(io.open(root .. "/../../portal/project/" .. name, "r"), name)
    local s = f:read("a"); f:close()
    return s
  end
  local fmt = source("portal.gd"):match('func preset_call%(id: String%) %-> String:%s*return "(.-)" %% to_lua%(id%)')
  assert(fmt, "the app has no call that records the preset")
  local panels = source("screens/game_panels.gd")
  assert(panels:find("Portal.preset_call(", 1, true), "nothing sends it")
  assert(panels:match("func _push_honor%(%).-\n\n"):find("_push_preset(true)", 1, true), "not sent with the honor list")
  assert(source("screens/lobby_play.gd"):find("panels_ctl._push_honor()", 1, true), "not sent when the game starts")

  local w = pair_world()
  local S = require("data.symbols")
  local named = require("data.flags").named
  load(fmt:format('"nuzlocke"'), "app", "t", { coop = { client = w.a } })()
  w.a:set_extras({ ac = true })
  -- pair_world sets the starter flag but no look has run since: take it back, so the run is born before its starter
  w.F.clear_flag(w.envA, S.const.FLAG_SYS_POKEMON_GET)
  w.frames(60)
  w.F.set_flag(w.envA, S.const.FLAG_SYS_POKEMON_GET)
  local overworld = w.envA.mem.read32(S.addr.gMain + 4)
  w.envA.mem.write32(S.addr.gMain + 4, S.addr.BattleMainCB2 | 1) -- the first battle
  w.frames(60)
  w.envA.mem.write32(S.addr.gMain + 4, overworld)
  w.frames(130)
  w.F.set_flag(w.envA, named.FLAG_SYS_GAME_CLEAR)
  w.frames(130)
  assert(w.unlock(w.a, "story_champion"), "the clear was not seen")
  assert(w.unlock(w.a, "chal_nuzlocke"), "the challenge did not unlock")
end

return T
