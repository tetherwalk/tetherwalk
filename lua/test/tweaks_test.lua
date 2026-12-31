-- SPDX-License-Identifier: GPL-3.0-or-later

local F = require("test.fake")
local Coop = require("lib.coop")
local rules = require("lib.rules")
local tweaks = require("lib.tweaks")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}

-- A fake ROM with the originals at every place the tweaks touch (and a wild table of one land entry)
local function rom()
  local env = F.rom_env()
  local m = env.mem
  for _, c in ipairs(tweaks.CODE) do m.write16(c[1], c[2]) end
  for _, b in ipairs(tweaks.BYTES) do for i = 1, #b[2] do m.write8(b[1] + i - 1, b[2]:byte(i)) end end
  m.write8(A.gSpeciesInfo + 1 * 0x1C + 8, 45); m.write8(A.gSpeciesInfo + 2 * 0x1C + 8, 200)
  m.write16(A.gItems + 13 * 44 + 16, 300)
  m.write8(tweaks.MONEY + 1, 5)
  local h, info, list = tweaks.WILD_HEADERS, 0x08700000, 0x08700010
  m.write16(h, 0); m.write32(h + 4, info); m.write32(info + 4, list) -- unwritten ROM reads 0xFF: the end of the headers
  for i = 0, 11 do m.write8(list + i * 4, 2); m.write8(list + i * 4 + 1, 4) end
  -- trainer 1: two Pokémon (levels 20, 25), AI flags 1; trainer 2: one with custom moves (16 bytes), level 40
  local t1, t2 = tweaks.TRAINERS + 40, tweaks.TRAINERS + 80
  m.write8(t1, 0); m.write8(t1 + 28, 1); m.write8(t1 + 32, 2); m.write32(t1 + 36, 0x08710000)
  m.write8(0x08710002, 20); m.write8(0x0871000A, 25)
  m.write8(t2, 1); m.write8(t2 + 28, 0); m.write8(t2 + 32, 1); m.write32(t2 + 36, 0x08710020)
  m.write8(0x08710022, 40)
  return env
end

local function snapshot(env)
  local out = {}
  for a, v in pairs(env.mem.bytes) do if a >= 0x08000000 and a < 0x08FF0000 then out[a] = v end end
  return out
end
local function same(env, snap)
  for a, v in pairs(snap) do if env.mem.read8(a) ~= v then return false, string.format("0x%08X", a) end end
  for a, v in pairs(env.mem.bytes) do if a >= 0x08000000 and a < 0x08FF0000 and snap[a] == nil and v ~= 0xFF then return false, string.format("+0x%08X", a) end end
  return true
end

function T.defaults_touch_nothing()
  local env = rom()
  local before = snapshot(env)
  local writes = 0
  local w = env.rom_write8
  env.rom_write8 = function(...) writes = writes + 1; return w(...) end
  tweaks.new(env):apply(rules.merge({}), { average = 30, highest = 50 })
  assert(writes == 0, "nothing written with every setting at its default")
  assert(same(env, before))
end

function T.each_tweak_and_back()
  local env = rom()
  local m = env.mem
  local before = snapshot(env)
  local t = tweaks.new(env)
  t:apply(rules.merge({ encounter_rate = 200, wild_even = true, exp_share = "none", evs = "none", trade_evo = "also",
    catch_mult = 200, money_mult = 150, shop_price = 50, wild_level = 10 }))
  assert(m.read16(0x080B5154) == 0x21B4 and m.read16(0x080B5156) == 0x00C9, "Random() % 1440")
  assert(m.read16(0x080B4AD2) == 0x210C and m.read16(0x0804A480) == 0x2CFF and m.read16(0x0806DB1E) == 0x2200)
  assert(m.read16(tweaks.EVO + 64 * 40 + 8) == 4 and m.read16(tweaks.EVO + 64 * 40 + 10) == 37, "Kadabra at 37")
  assert(m.read8(A.gItems + 187 * 44 + 27) == 1 and m.read32(A.gItems + 187 * 44 + 28) == 0x080FE379, "King's Rock as a stone")
  assert(m.read8(A.gSpeciesInfo + 0x1C + 8) == 90 and m.read8(A.gSpeciesInfo + 2 * 0x1C + 8) == 255, "catch rate x2, at most 255")
  assert(m.read16(A.gItems + 13 * 44 + 16) == 150 and m.read8(tweaks.MONEY + 1) == 8, "price x0.5, money x1.5 rounded")
  assert(m.read8(0x08700010) == 12 and m.read8(0x08700011) == 14, "wild levels +10")
  t:apply(rules.merge({ wild_level = -5, catch_mult = 150 }))
  assert(m.read8(0x08700010) == 1 and m.read8(0x08700011) == 1 and m.read8(A.gSpeciesInfo + 0x1C + 8) == 67, "from the originals")
  t:apply(rules.merge({}))
  assert(same(env, before), "all back")
  -- a script loaded again over a patched ROM still puts it back (the originals live in free ROM)
  t:apply(rules.merge({ shop_price = 200, evs = "double", trade_evo = "also" }))
  tweaks.new(env):apply(rules.merge({}))
  assert(same(env, before), "back after a reload")
end

-- catch_min shares catch_mult's byte and backup: max(floor, rate x percent), at most 255; both off puts the originals back
function T.catch_min()
  local env = rom()
  local m = env.mem
  local before = snapshot(env)
  local a, b = A.gSpeciesInfo + 0x1C + 8, A.gSpeciesInfo + 2 * 0x1C + 8 -- rates 45 and 200
  local t = tweaks.new(env)
  local function set(r) t:apply(rules.merge(r)); return m.read8(a), m.read8(b) end
  local x, y = set({ catch_min = "90" })
  assert(x == 90 and y == 200, "the floor alone; a rate above it stays: " .. x .. " " .. y)
  x, y = set({ catch_min = "150", catch_mult = 200 })
  assert(x == 150 and y == 255, "the floor above the multiplied rate, at most 255: " .. x .. " " .. y)
  x, y = set({ catch_min = "90", catch_mult = 200 })
  assert(x == 90 and y == 255, "from the originals, never twice: " .. x .. " " .. y)
  x, y = set({ catch_min = "255" })
  assert(x == 255 and y == 255, "255: " .. x .. " " .. y)
  x, y = set({ catch_mult = 150 })
  assert(x == 67 and y == 255, "the floor off leaves the multiplier alone: " .. x .. " " .. y)
  set({ catch_min = "150" })
  set({})
  assert(same(env, before), "all back")
  set({ catch_min = "150" })
  tweaks.new(env):apply(rules.merge({ catch_min = "off" }))
  assert(same(env, before), "back after a reload")
  assert(rules.merge({}).catch_min == "off" and rules.merge({ catch_min = 90 }).catch_min == "off", "no key or a wrong one: off")
end

function T.exp_share_party_and_back()
  local env = rom()
  local m = env.mem
  local before = snapshot(env)
  local t = tweaks.new(env)
  t:apply(rules.merge({ exp_share = "party" }))
  for _, a in ipairs({ 0x0804A480, 0x0804A586, 0x0804A66A }) do assert(m.read16(a) == 0x42A4, "cmp r4, r4") end
  assert(rules.merge({ exp_share = "party" }).exp_share == "party")
  t:apply(rules.merge({ exp_share = "held" }))
  assert(same(env, before), "held: the original bytes")
end

function T.an_unknown_rom_is_not_patched()
  local env = rom()
  env.mem.write16(0x080B5154, 0x1234)
  local logs = {}
  env.log = function(s) logs[#logs + 1] = s end
  tweaks.new(env):apply(rules.merge({ encounter_rate = 50 }))
  assert(env.mem.read16(0x080B5154) == 0x1234 and #logs == 1 and logs[1]:find("encounter_rate"))
end

-- Settings: reusable TMs, forgettable HMs, the one-hit KO and evasion clauses
function T.items_and_clauses()
  local env = rom()
  local m = env.mem
  local before = snapshot(env)
  local t = tweaks.new(env)
  t:apply(rules.merge({ tm_reusable = true, hm_forget = true, clause_ohko = true, clause_evasion = true }))
  assert(m.read16(0x081B6EE6) == 0xE003 and m.read16(0x0806E822) == 0x2000 and m.read16(0x081B6D2C) == 0x2000)
  assert(m.read16(0x080518C8) == 0x46C0 and m.read16(0x08051940) == 0xE062, "Cmd_tryKO always fails")
  assert(m.read8(tweaks.MOVES + 104 * 12) == 85 and m.read8(tweaks.MOVES + 107 * 12) == 85, "Double Team, Minimize: Splash")
  t:apply(rules.merge({}))
  assert(same(env, before))
end

-- and the scaled wild levels: from the originals kept in free ROM, following the party's levels
function T.trainers_and_scaling()
  local env = rom()
  local m = env.mem
  local before = snapshot(env)
  local t = tweaks.new(env)
  local ctx = { average = 30, highest = 50 }
  t:apply(rules.merge({ trainer_level = 3, trainer_ai = "smart" }), ctx)
  assert(m.read8(0x08710002) == 23 and m.read8(0x0871000A) == 28 and m.read8(0x08710022) == 43, "+3 levels")
  assert(m.read8(tweaks.TRAINERS + 40 + 28) == 7 and m.read8(tweaks.TRAINERS + 80 + 28) == 7, "smart AI")
  t:apply(rules.merge({ level_scale = "average", wild_scaled = "highest" }), ctx)
  assert(m.read8(0x08710002) == 25 and m.read8(0x0871000A) == 30, "a party whose strongest is 25 rises by 5")
  assert(m.read8(0x08710022) == 40, "one already over the reference stays")
  assert(m.read8(0x08700010) == 48 and m.read8(0x08700011) == 50, "the wild table (2-4) rises to the highest, 50")
  ctx = { average = 32, highest = 50 }
  assert(t:apply(rules.merge({ level_scale = "average", wild_scaled = "highest" }), ctx) and m.read8(0x08710002) == 27,
    "the party grew: applied again")
  assert(not t:apply(rules.merge({ level_scale = "average", wild_scaled = "highest" }), ctx), "nothing changed: nothing written")
  t:apply(rules.merge({ trainer_ai = "random", level_scale = "average" }), nil)
  assert(m.read8(tweaks.TRAINERS + 40 + 28) == 0 and m.read8(0x08710002) == 20, "no party: no scaling")
  t:apply(rules.merge({}), ctx)
  assert(same(env, before), "all back")
end

-- What the stub reads: EXP percent per side, the level cap from the badges, the shiny rolls, the traded bonus
function T.the_stub_gets_exp_cap_and_shiny()
  local env = rom()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local c = Coop.new(env)
  c:install()
  c.pair.rules = { exp_mult = 150, level_cap = "boss", level_cap_margin = 2, level_cap_effect = "hard", shiny = "charm",
    traded_bonus = false, exp_p1 = 200 }
  c:_tune()
  local b = c.box
  assert(b:u16("XP_A") == 150 and b:u16("XP_B") == 150, "alone: exp_mult only")
  assert(b:u8("CAP") == 17 and b:u8("CAP_FX") == 2 and b:u8("SHINY") == 5 and b:u8("XFLAGS") == 1)
  for i = 1, 3 do c.save:write_flag(K.FLAG_BADGE08_GET - 8 + i, 1) end
  c.in_room, c.is_host = true, true
  c:_tune()
  assert(b:u8("CAP") == 31 and b:u16("XP_A") == 300, "3 badges: Flannery's 29 + 2; Player 1 x2")
  c.pair.rules = {}
  c:_tune()
  for _, k in ipairs({ "XP_A", "XP_B", "CAP", "CAP_FX", "SHINY", "XFLAGS" }) do assert(b:u8(k) == 0, k .. ": the original") end
  -- settings: HMs from the bag (XF_HM_BAG); the trainer level moves the boss cap too
  c.pair.rules = { hm_bag = true, level_cap = "boss", trainer_level = 5 }
  c:_tune()
  assert(b:u8("XFLAGS") == 2 and b:u8("CAP") == 29 + 5, "3 badges: Flannery's 29 + 5")
end

-- XF_LENT (64): only in the master of a pair battle whose partner's build said "lm" in its "ps"
function T.the_lent_rule_waits_for_a_partner_that_knows_it()
  local env = rom()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local c = Coop.new(env)
  c:install()
  c.pair.busy = function() return true end
  for _, w in ipairs({ { 0, { lm = 1 }, 64 }, { 0, {}, 0 }, { 0, nil, 0 }, { 1, { lm = 1 }, 0 } }) do
    c.pair.o, c.pair.partner_sel = { id = w[1] }, w[2]
    c:_challenge_tick()
    assert(c.box:u8("XFLAGS") & 64 == w[3], "id " .. w[1] .. " -> " .. c.box:u8("XFLAGS"))
  end
  c.pair.busy = function() return false end
  c.pair.o, c.pair.partner_sel = { id = 0 }, { lm = 1 }
  c:_challenge_tick()
  assert(c.box:u8("XFLAGS") & 64 == 0, "over: off")
end

-- never a wild pair battle at 0 %
function T.wild_pairs_zero_closes_the_wild_hook()
  local relay = F.relay()
  local envA, envB = rom(), rom()
  F.game_boot(envA, 0, 9, 10, 10, 1, 0)
  F.game_boot(envB, 0, 9, 11, 10, 1, 1)
  envA.socket, envB.socket = relay.socket, relay.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  local function frames(n)
    for _ = 1, n do
      relay.pump(a.sock or { poll = function() end }, b.sock or { poll = function() end })
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(a:host("127.0.0.1")); frames(1)
  assert(b:join(a.room, "127.0.0.1")); frames(10)
  assert(a.box:u8("WB_ENABLED") == 1 and b.box:u8("WB_ENABLED") == 1, "together: wild pairs on")
  a.pair.rules = rules.merge({ wild_pairs = 0 })
  a:_send_rules()
  frames(10)
  assert(a.box:u8("WB_ENABLED") == 0 and b.box:u8("WB_ENABLED") == 0, "the host's 0 % in both games")
end

-- on a ROM with a calibrated tune table the tuned levels write the trainer's own flags (lib/tune.lua plays the level at battle time);
-- a ROM with no table or the placeholder keeps today's mapping (Very Easy 0, Easy own&1, Hard own|7, Extreme own|EXT_FLAGS)
function T.tuned_levels_write_the_own_flags_only_on_a_calibrated_rom()
  local tune = require("lib.tune")
  local sel = require("lib.romselect")
  local real_load, real_cur = tune.load, sel.current
  local function flags_for(level, tbl)
    tune.load = function() return tbl end
    sel.current = { id = "bpee" }
    tweaks.reset_tuned()
    local env = rom()
    local m = env.mem
    local t = tweaks.new(env)
    t:apply(rules.merge({ ai_level = level }), nil)
    local got = { m.read8(tweaks.TRAINERS + 40 + 28), m.read8(tweaks.TRAINERS + 80 + 28) } -- own flags 1 and 0 (low byte: the fake ROM is 0xFF past it)
    return got
  end
  local ok, err = pcall(function()
    local placeholder = { version = 1 }
    local want = { very_easy = { 0, 0 }, easy = { 1, 0 }, hard = { 7, 7 }, extreme = { 1 | tweaks.EXT_FLAGS, tweaks.EXT_FLAGS } }
    for level, w in pairs(want) do
      local g = flags_for(level, placeholder)
      assert(g[1] == w[1] & 0xFF and g[2] == w[2] & 0xFF, "placeholder " .. level .. ": today's mapping")
      local g2 = flags_for(level, { version = 1, tuned = true })
      assert(g2[1] == 1 and g2[2] == 0, "tuned " .. level .. string.format(": the trainer own flags, got %X %X", g2[1], g2[2]))
    end
    local g = flags_for("original", { version = 1, tuned = true })
    assert(g[1] == 1 and g[2] == 0)
  end)
  tune.load, sel.current = real_load, real_cur
  tweaks.reset_tuned()
  assert(ok, err)
end

function T.level_of_reads_the_category_setting_for_custom()
  local r = { ai_cat_route = "easy", ai_cat_gym = "extreme" }
  assert(tweaks.level_of(r, "hard", 5) == "hard" and tweaks.level_of(r, "custom", 5) ~= nil)
  assert(tweaks.level_of({}, "custom", 5) == "original")
end

-- FireRed's National Pokedex question in a first playthrough (lib/tweaks.lua _story): its slot in gSpecials answers FALSE
-- until the Hall of Fame, and only there. The slots are faked: Emerald's data have none.
function T.the_national_dex_question_answers_no_until_the_hall_of_fame()
  local env = rom()
  local m = env.mem
  local d = { slot = 0x081603AC, orig = 0x0806E25D, none = 0x0816041C }
  local stub = 0x0815D835
  m.write32(d.slot, d.orig); m.write32(d.none, stub)
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local was = tweaks.STORY
  tweaks.STORY = d
  local ok, err = pcall(function()
    local c = Coop.new(env)
    c:install()
    c:_tune()
    assert(m.read32(d.slot) == stub, "no Hall of Fame yet: FALSE")
    c.save:write_flag(require("lib.duel").FLAG_GAME_CLEAR, 1)
    c:_tune()
    assert(m.read32(d.slot) == d.orig, "past the Hall of Fame: the game's own answer")
    c.save:write_flag(require("lib.duel").FLAG_GAME_CLEAR, 0)
    c:_tune()
    assert(m.read32(d.slot) == stub, "another save: FALSE again")
    m.write32(d.slot, 0x08000001)
    c.save:write_flag(require("lib.duel").FLAG_GAME_CLEAR, 1)
    c:_tune()
    assert(m.read32(d.slot) == 0x08000001, "an unknown ROM is left as it is")
  end)
  tweaks.STORY = was
  assert(ok, err)
end

return T
