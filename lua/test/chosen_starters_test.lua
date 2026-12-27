-- SPDX-License-Identifier: GPL-3.0-or-later

-- Settings, the chosen starters (starter_1..3, national Pokédex numbers, 0 = the game's own): the plan over made-up
-- originals, the save's record, the lock of a started game, partners on another version and the third player's card.
local F = require("test.fake")
local Coop = require("lib.coop")
local rules = require("lib.rules")
local tweaks = require("lib.tweaks")
local rnd = require("lib.randomizer")
local runrec = require("lib.runrec")
local N = require("lib.names")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}

local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
local HOME = 0x02025000 + K.SB1_UNUSED

-- what rnd_seed 5 with random starters and trainers drew before these options existed
local BEFORE_STARTERS, BEFORE_FOURTH = { 130, 330, 20 }, { 34, 286, 355 }
local BEFORE_TRAINERS = { 130, 131, 132, 20, 21, 179 }

local function eq(a, b, what)
  if type(a) == "table" then a = table.concat(a, ",") end
  if type(b) == "table" then b = table.concat(b, ",") end
  assert(a == b, (what or "value") .. ": " .. tostring(a) .. " ~= " .. tostring(b))
end

-- national numbers of this fake game's species: 1-251 their own, 277-411 are 252-386
local function natdex(mem, at)
  for s = 1, 411 do
    local n = s <= 251 and s or s >= 277 and s - 25 or 387 + s - 252
    mem.write16(at + (s - 1) * 2, n)
  end
end
local function nat_mem()
  local m = F.mem()
  natdex(m, N("sSpeciesToNationalPokedexNum"))
  return m
end

-- originals: the starters { slot 1, 2, 3 }, one per address of `slots`; evolution lines of three from 1, 4, ... 148 and the
-- starters' own; trainers as given
local function originals(starters, slots, trainers, owners)
  local stats, types, evo, from = {}, {}, {}, {}
  for s = 0, 411 do
    for j = 1, 6 do stats[s * 6 + j] = 20 + (s * 7 + j * 13) % 100 end
    local t = s % 17 == 9 and 10 or s % 17
    types[s * 2 + 1], types[s * 2 + 2] = t, t
  end
  local function chain(a, b) evo[#evo + 1] = b; from[#from + 1] = a end
  for s = 1, 148, 3 do chain(s, s + 1); chain(s + 1, s + 2) end
  for s = 277, 283, 3 do chain(s, s + 1); chain(s + 1, s + 2) end
  local st = {}
  for i, slot in ipairs(slots or { 1, 2, 3 }) do st[i] = starters[slot] end
  local O = { rnd_stats = { stats }, rnd_types = { types }, rnd_evos = { evo, from }, rnd_starters = { st },
    rnd_trainers = { trainers, owners } }
  return function(k) return O[k][1], O[k][2] end
end
local function emerald()
  return originals({ 277, 280, 283 }, nil, { 277, 278, 279, 283, 284, 16 }, { 1, 1, 1, 2, 2, 3 })
end
local function plan(r) return rnd.plan(rules.merge(r), emerald(), nat_mem()) end

function T.the_three_rules_are_national_numbers()
  for _, k in ipairs({ "starter_1", "starter_2", "starter_3" }) do
    eq(rules.defaults[k], 0, k)
    assert(rules.valid(k, 0) and rules.valid(k, 1) and rules.valid(k, 386), k)
    assert(not rules.valid(k, 387) and not rules.valid(k, -1) and not rules.valid(k, 1.5) and not rules.valid(k, "1"), k)
    assert(rules.is_shared(k) and rnd.is_key(k), k)
  end
  -- what a partner of before does with these: an unknown key is left out
  assert(rules.merge({ a_later_rule = 4, starter_1 = 25 }).a_later_rule == nil)
end

function T.a_choice_alone_is_no_randomizer()
  local r = rules.merge({ starter_2 = 25 })
  assert(not rnd.any(r), "nothing is random")
  assert(rnd.plans(r) and not rnd.plans(rules.merge({})), "but there is a plan")
  eq(rnd.picked(r), { 0, 25, 0 })
  eq(rnd.picked(rules.merge({})), nil)
  eq(rnd.signature(rules.merge({ starter_1 = 0 })), rnd.signature({ rnd_seed = 0, rnd_room = 0,
    rnd_wild = "off", rnd_starters = "off", rnd_trainers = "off", rnd_abilities = "off", rnd_types = "off", rnd_moves = "off",
    rnd_tms = "off", rnd_evos = "off", rnd_stats = "off", rnd_items = "off", rnd_wild_style = "off", rnd_legend = "off",
    rnd_leaders = "off", rnd_held = "off", rnd_start_moves = "off", rnd_ban_moves = "off", rnd_metronome = "off",
    rnd_evo_type = "off", rnd_evo_stages = "off", rnd_evo_change = "off", rnd_trades = "off", rnd_tm_moves = "off",
    rnd_statics = "off", rnd_shops = "off", rnd_evolved = "off" }), "no choice: the signature of before")
  assert(rnd.signature(r) ~= rnd.signature(rules.merge({})) and rnd.signature(r) ~= rnd.signature(rules.merge({ starter_1 = 25 })))
end

function T.the_chosen_three_and_the_rivals_lines()
  local p = plan({ starter_1 = 1, starter_2 = 4, starter_3 = 200 })
  eq(p.rnd_starters, { 1, 4, 200 })
  -- the rival: the first of each line, its second and third stages; 200 does not evolve, so it stays
  eq(p.rnd_trainers, { 1, 2, 3, 200, 200, 16 })
  assert(not p.rnd_fourth and not p.rnd_wild)
  eq(plan({ starter_3 = 386 }).rnd_starters, { 277, 280, 411 }, "national 386 through the game's own table")
  eq(plan({ starter_2 = 150 }).rnd_starters, { 277, 150, 283 }, "one box")
  eq(plan({ starter_1 = 252, starter_2 = 255, starter_3 = 258 }).rnd_starters, { 277, 280, 283 }, "the own ones by number")
end

function T.the_same_pokemon_never_twice()
  eq(plan({ starter_1 = 4, starter_2 = 4 }).rnd_starters, { 4, 277, 283 }, "the repeated box takes a free own one")
  eq(plan({ starter_1 = 255 }).rnd_starters, { 280, 277, 283 }, "an empty box whose own one is chosen elsewhere")
  eq(plan({ starter_3 = 252 }).rnd_starters, { 280, 283, 277 })
  eq(plan({ starter_1 = 255, starter_2 = 255, starter_3 = 255 }).rnd_starters, { 280, 277, 283 })
end

function T.with_random_starters_a_filled_box_wins()
  local base = { rnd_seed = 5, rnd_starters = "total", rnd_trainers = "total" }
  local was = plan(base)
  -- the draws of before this option existed
  eq(was.rnd_starters, BEFORE_STARTERS, "starters")
  eq(was.rnd_fourth, BEFORE_FOURTH, "fourth")
  eq(was.rnd_trainers, BEFORE_TRAINERS, "trainers")
  local r = { starter_2 = 150 }
  for k, v in pairs(base) do r[k] = v end
  local p = plan(r)
  local s = p.rnd_starters
  eq(s[2], 150, "the filled box")
  assert(s[1] ~= 150 and s[3] ~= 150 and s[1] ~= s[3] and s[1] ~= 277 and s[3] ~= 283, "the empty ones are drawn")
  for _, f in ipairs(p.rnd_fourth) do assert(f ~= s[1] and f ~= s[2] and f ~= s[3], "the fourth is none of them") end
  eq(p.rnd_trainers[4], s[3], "the rival follows")
  r.starter_1 = 150
  local q = plan(r).rnd_starters
  eq({ q[1], q[2] }, { 150, 277 }, "a repeated box takes a free own one")
end

-- FireRed: several addresses a slot (the player's and the rival's in each ball), the lines Bulbasaur, Squirtle, Charmander
local function with_fr(fn)
  local dir = here .. "/../data/bpre/"
  local keep = {}
  for k, v in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then keep[k] = v end end
  for k in pairs(keep) do package.loaded[k] = nil end
  package.loaded["data.symbols"] = dofile(dir .. "symbols.lua")
  package.loaded["data.names"] = dofile(dir .. "names.lua")
  package.loaded["data.tweaks"] = dofile(dir .. "tweaks.lua")
  local ok, err = pcall(function() return fn(require("lib.randomizer"), require("lib.names"), package.loaded["data.symbols"]) end)
  for k in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then package.loaded[k] = nil end end
  for k, v in pairs(keep) do package.loaded[k] = v end
  if not ok then error(err, 0) end
end

function T.firered_every_address_of_a_box_and_the_rival()
  with_fr(function(fr, names, sy)
    local addrs = fr.starter_addrs()
    local get = originals({ 1, 7, 4 }, fr.STARTER_SLOT, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 16 }, { 1, 1, 1, 1, 1, 1, 1, 1, 1, 1 })
    local m = F.mem()
    natdex(m, names("sSpeciesToNationalPokedexNum"))
    m.write8(sy.addr.gTrainers + 40 + 1, 81)
    local p = fr.plan({ starter_1 = 25, starter_2 = 200, starter_3 = 133 }, get, m)
    eq(#p.rnd_starters, #addrs)
    assert(#addrs > 3, "several addresses of one starter")
    for i, slot in ipairs(fr.STARTER_SLOT) do eq(p.rnd_starters[i], ({ 25, 200, 133 })[slot], "address " .. i) end
    -- species 1-3 are box 1's line, 4-6 box 3's (Charmander), 7-9 box 2's (Squirtle)
    eq(p.rnd_trainers, { 25, 26, 27, 133, 134, 135, 200, 200, 200, 16 })
    -- a box whose own one (Squirtle, box 2) is chosen elsewhere
    local q = fr.plan({ starter_1 = 7 }, get, m)
    for i, slot in ipairs(fr.STARTER_SLOT) do eq(q.rnd_starters[i], ({ 7, 1, 4 })[slot], "address " .. i) end
  end)
end

local function rom_env()
  local env = F.rom_env()
  for i, s in ipairs({ 277, 280, 283 }) do env.mem.write16(rnd.STARTERS + (i - 1) * 2, s) end
  natdex(env.mem, N("sSpeciesToNationalPokedexNum"))
  return env
end
local function balls(env)
  return { env.mem.read16(rnd.STARTERS), env.mem.read16(rnd.STARTERS + 2), env.mem.read16(rnd.STARTERS + 4) }
end

function T.rom_written_and_back_to_the_originals()
  local env = rom_env()
  local t = tweaks.new(env)
  t:apply(rules.merge({ starter_1 = 25 }))
  eq(balls(env), { 25, 280, 283 })
  t:apply(rules.merge({ starter_1 = 25, starter_3 = 1 }))
  eq(balls(env), { 25, 280, 1 })
  t:apply(rules.merge({}))
  eq(balls(env), { 277, 280, 283 }, "off: the original bytes")
end

local function booted()
  local env = rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  return env, Coop.new(env)
end
local function junk(env)
  for i = 0, 9 do env.mem.write8(HOME + 0x100 + i, 0xA0 + i) end
end
local function at_100(env) return env.mem.readRange(HOME + 0x100, 10) end

function T.the_save_keeps_the_choice()
  local env, co = booted()
  local save = co.save
  junk(env)
  local none = runrec.digest_of(save, rules.merge({}))
  rnd.write(save, rules.merge({}))
  eq(at_100(env), "\xA0\xA1\xA2\xA3\xA4\xA5\xA6\xA7\xA8\xA9", "legacy bytes stay")
  eq(rnd.read(save).starter_1, 0, "no magic: none")
  eq(runrec.digest_of(save, rules.merge({})), none)
  rnd.write(save, rules.merge({ starter_1 = 25, starter_3 = 386 }))
  eq(at_100(env), "STR1" .. string.pack("<I2I2I2", 25, 0, 386))
  local d = rnd.read(save)
  eq({ d.starter_1, d.starter_2, d.starter_3 }, { 25, 0, 386 })
  assert(not rnd.any(d) and d.rnd_room == 0)
  local chosen = runrec.digest_of(save, rules.merge({}))
  assert(chosen ~= none, "a choice is another run")
  local both = rules.merge({ starter_2 = 7, rnd_wild = "total", rnd_room = 12 })
  local back = rnd.decode(rnd.encode(both))
  for k, v in pairs(back) do eq(v, both[k], k) end
  eq(#rnd.encode(rules.merge({ rnd_wild = "total" })), rnd.SIZE, "without a choice the record is the one of before")
  env.mem.write16(HOME + 0x104, 387)
  eq(rnd.read(save).starter_3, 0, "a number out of range: none of the three")
  rnd.write(save, rules.merge({ starter_1 = 25 }))
  rnd.write(save, rules.merge({}))
  eq(at_100(env), string.rep("\0", 10), "switched off before the start: cleared")
  eq(runrec.digest_of(save, rules.merge({})), none)
end

function T.locked_once_the_game_has_started()
  local env, co = booted()
  co.pair.rules = { starter_1 = 25 }
  co:_rnd_tick()
  eq(rnd.read(co.save).starter_1, 25)
  eq(co.pair.rules.rnd_room, nil, "no seed drawn")
  local again = Coop.new(env)
  again.pair.rules = { starter_1 = 25 }
  again:_rnd_tick()
  eq(again:_rules().starter_1, 25, "a reconnect before the start")
  assert(co:set_rule("starter_2", 6), "before the game: changes are accepted")
  co:_rnd_tick()
  F.set_flag(env, K.FLAG_SYS_POKEMON_GET)
  co:_rnd_tick()
  eq(#env.notices, 0, "a choice alone says nothing about a randomizer")
  local ok = co:set_rule("starter_1", 6)
  assert(not ok and co.refused.k == "starter_1" and co.refused.v == 25, "refused")
  assert(co:set_rule("starter_2", 6), "the value in force is no change")
  local after = Coop.new(env) -- the script loaded again
  after.pair.rules = { starter_1 = 1 }
  after:_rnd_tick()
  eq({ after:_rules().starter_1, after:_rules().starter_2 }, { 25, 6 })
end

function T.the_third_players_card_offers_none_of_the_three()
  local _, co = booted()
  local function card()
    co.fourth_set = { { id = 25 }, { id = 133 }, { id = 63 } }
    return co:_fourth_list()
  end
  eq(card(), { 25, 133, 63 })
  co.pair.rules = { starter_1 = 25 }
  eq(card(), { 277, 133, 63 })
  co.pair.rules = { starter_1 = 25, starter_3 = 133 }
  eq(card(), { 277, 283, 63 })
end

function T.radical_red_lacks_the_choice()
  for _, r in ipairs(dofile(here .. "/../data/roms.lua")) do
    if r.id == "rr41" then
      local lacks = {}
      for _, k in ipairs(r.lacks) do lacks[k] = true end
      assert(lacks.starter_1 and lacks.starter_2 and lacks.starter_3)
    end
  end
  local TW = dofile(here .. "/../data/rr41/tweaks.lua")
  assert(TW.rnd.absent.starter_1 and TW.rnd.absent.starter_2 and TW.rnd.absent.starter_3)
end

local function pair_of(build_of, chosen)
  local relay = F.relay()
  local w = { env = { rom_env(), rom_env() }, c = {} }
  for i, env in ipairs(w.env) do
    F.game_boot(env, 0, 9, 8 + 2 * i, 10, 1, i - 1)
    env.socket, env.tr_auto = relay.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    w.c[i] = Coop.new(env)
  end
  if build_of then w.c[build_of].build_key = "0.0.0.0" end
  function w.frames(k)
    for _ = 1, k do
      relay.pump(w.c[1].sock or { poll = function() end }, w.c[2].sock or { poll = function() end })
      for i = 1, 2 do w.c[i]:on_frame(); F.stub_frame(w.env[i]) end
    end
  end
  w.c[1].pair.rules = chosen or { starter_1 = 25 }
  assert(w.c[1]:host("127.0.0.1"))
  w.frames(1)
  assert(w.c[2]:join(w.c[1].room, "127.0.0.1"))
  w.frames(40)
  w.relay = relay
  return w
end
local function told(env)
  local text, n = require("lib.strings").get("note.starters_off"), 0
  for _, t in ipairs(env.notices) do if t == text then n = n + 1 end end
  return n
end

function T.host_and_guest_play_the_same_three()
  local w = pair_of()
  for i = 1, 2 do
    eq(w.c[i]:_rules().starter_1, 25)
    eq(balls(w.env[i]), { 25, 280, 283 }, "game " .. i)
    eq(told(w.env[i]), 0)
  end
end

function T.another_version_turns_the_choice_off_until_both_match()
  for _, newer in ipairs({ 2, 1 }) do
    local w = pair_of(newer)
    for i = 1, 2 do
      eq(w.c[i]:_rules().starter_1, 0, "off in game " .. i)
      eq(balls(w.env[i]), { 277, 280, 283 })
      eq(rnd.read(w.c[i].save).starter_1, 0)
      eq(told(w.env[i]), 1, "told once, game " .. i)
    end
    w.c[1]:set_rule("starter_2", 7)
    w.frames(40)
    eq(told(w.env[1]), 1, "still once")
    w.c[newer].build_key = nil -- updated
    w.relay.drop(w.c[2].sock)
    w.c[2]:disconnect()
    w.frames(Coop.RECONNECT_EVERY + 60)
    for i = 1, 2 do
      eq(w.c[i]:_rules().starter_1, 25, "back in game " .. i)
      eq(balls(w.env[i]), { 25, 7, 283 })
    end
  end
end

function T.a_choice_made_with_another_version_in_the_room_tells_both()
  local w = pair_of(2, {})
  for i = 1, 2 do eq(told(w.env[i]), 0, "nothing chosen yet, game " .. i) end
  w.c[1]:set_rule("starter_3", 7)
  w.frames(40)
  for i = 1, 2 do
    eq(w.c[i]:_rules().starter_3, 0, "off in game " .. i)
    eq(told(w.env[i]), 1, "told once, game " .. i)
  end
end

function T.a_started_game_keeps_its_choice_with_another_version()
  local w = pair_of()
  for i = 1, 2 do F.set_flag(w.env[i], K.FLAG_SYS_POKEMON_GET) end
  w.frames(20)
  w.c[2].build_key = "0.0.0.0"
  w.relay.drop(w.c[2].sock)
  w.c[2]:disconnect()
  w.frames(Coop.RECONNECT_EVERY + 60)
  for i = 1, 2 do
    eq(w.c[i]:_rules().starter_1, 25)
    eq(told(w.env[i]), 0)
  end
end

function T.a_trio_with_one_other_version()
  local relay = F.trio_relay()
  local w = { env = {}, c = {} }
  for i = 1, 3 do
    local env = rom_env()
    F.game_boot(env, 0, 9, 8 + 2 * i, 10, 1, (i - 1) % 2)
    env.socket, env.tr_auto = relay.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    w.env[i], w.c[i] = env, Coop.new(env)
  end
  w.c[3].build_key = "0.0.0.0"
  local function frames(k)
    for _ = 1, k do
      for i = 1, 3 do relay.pump(w.c[i].sock or { poll = function() end }) end
      for i = 1, 3 do w.c[i]:on_frame(); F.stub_frame(w.env[i]) end
    end
  end
  w.c[1].pair.rules = chosen or { starter_1 = 25 }
  assert(w.c[1]:host("127.0.0.1", nil, 3))
  frames(1)
  for i = 2, 3 do
    local c = w.c[i]
    assert(c:connect("127.0.0.1"))
    c.joining = { addr = "127.0.0.1", room = w.c[1].room }
    c:install()
    c:send({ t = "join", room = w.c[1].room, seat = i - 1 })
    frames(3)
  end
  frames(60)
  for i = 1, 3 do
    eq(w.c[i]:_rules().starter_1, 0, "seat " .. (i - 1))
    eq(told(w.env[i]), 1, "told, seat " .. (i - 1))
  end
end

-- The game's own texts that name a starter (lua/data/<id>/startertexts.lua), on the real ROM of COOP_ROM (skipped without
-- one): where each box's text is, its bytes with the terminator
local TEXTS = {
  BPEE = { dir = "", retype = true, { 0x08207BB0, 133 }, { 0x08207C35, 130 }, { 0x08207CB7, 138 } },
  BPRE = { dir = "bpre/", { 0x0818E272, 115 }, { 0x0818E207, 107 }, { 0x0818E194, 115 } },
  BPGE = { dir = "bpge/", { 0x0818E24E, 115 }, { 0x0818E1E3, 107 }, { 0x0818E170, 115 } },
}
local function with_rom(fn)
  local path = os.getenv("COOP_ROM")
  local f = path and io.open(path, "rb")
  if not f then return end
  local image = f:read("a")
  f:close()
  local X = TEXTS[image:sub(0xAD, 0xB0)]
  if not X or image:byte(0xBD) ~= 0 or #image ~= 0x1000000 then return end -- (not another revision, not a 32 MiB hack)
  local dir = here .. "/../data/" .. X.dir
  local keep = {}
  for k, v in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then keep[k] = v end end
  for k in pairs(keep) do package.loaded[k] = nil end
  for _, m in ipairs({ "symbols", "names", "startertexts", "tweaks", "trainer_cats" }) do
    local d = io.open(dir .. m .. ".lua")
    if d then d:close(); package.loaded["data." .. m] = dofile(dir .. m .. ".lua") end
  end
  local mem = F.mem()
  local written = mem.read8
  function mem.read8(a)
    if mem.bytes[a] or a < 0x08000000 then return written(a) end
    return image:byte(a - 0x08000000 + 1) or 0xFF
  end
  function mem.read16(a) return mem.read8(a) | mem.read8(a + 1) << 8 end
  function mem.read32(a) return mem.read16(a) | mem.read16(a + 2) << 16 end
  function mem.readRange(a, n)
    local t = {}
    for i = 0, n - 1 do t[#t + 1] = string.char(mem.read8(a + i)) end
    return table.concat(t)
  end
  local ok, err = pcall(function()
    local tw, r, names = require("lib.tweaks"), require("lib.randomizer"), require("lib.names")
    local sy, merge = require("data.symbols"), require("lib.rules").merge
    local G = { retype = X.retype, mem = mem }
    local t = tw.new({ mem = mem, rom_write8 = function(off, v) mem.write8(0x08000000 + off, v) end })
    function G.apply(rule) t:apply(merge(rule)) end
    local function word(at, max)
      local s = mem.readRange(at, max)
      return s:sub(1, (s:find("\xFF", 1, true) or max + 1) - 1)
    end
    function G.name(s) return word(names("gSpeciesNames") + s * 11, 11) end
    function G.type_of(s) return word(names("gTypeNames") + mem.read8(sy.addr.gSpeciesInfo + s * 28 + 6) * 7, 7) end
    function G.raw(i) return mem.readRange(X[i][1], X[i][2]) end
    function G.text(i)
      local s = G.raw(i)
      local e = s:find("\xFF", 1, true)
      assert(e, "box " .. i .. ": no terminator inside the text's own bytes")
      return s:sub(1, e - 1)
    end
    function G.species(i) -- the species box i gives now
      for k, a in ipairs(r.starter_addrs()) do if r.STARTER_SLOT[k] == i then return mem.read16(a) end end
    end
    function G.internal(n)
      for s = 1, 411 do if mem.read16(names("sSpeciesToNationalPokedexNum") + (s - 1) * 2) == n then return s end end
    end
    fn(G)
  end)
  for k in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then package.loaded[k] = nil end end
  for k, v in pairs(keep) do package.loaded[k] = v end
  if not ok then error(err, 0) end
end

local function count(s, part)
  assert(#part > 0, "nothing to look for")
  local n, at = 0, 1
  while true do
    local i, j = s:find(part, at, true)
    if not i then return n end
    n, at = n + 1, j + 1
  end
end
-- box i's text names species `new` where it named `old`; `was` is the original text, `old_type` its type word
local function renamed(G, i, was, old, old_type, new)
  local now, name = G.text(i), G.name(new)
  assert(count(now, name) >= 1, "box " .. i .. ": the new name")
  eq(count(now, G.name(old)), 0, "box " .. i .. ": the old name")
  if not G.retype then
    eq(count(now, name), count(was, G.name(old)), "box " .. i .. ": every appearance")
    eq(count(now, old_type .. "\0"), 0, "box " .. i .. ": the old type word")
  elseif G.type_of(new) ~= old_type then
    eq(count(now, G.type_of(new)), 1, "box " .. i .. ": the new type")
    eq(count(now, old_type), 0, "box " .. i .. ": the old type")
    eq(count(now, "\xFB"), 0, "box " .. i .. ": no false advice")
  elseif #was + #name - #G.name(old) <= #was then
    eq(count(now, old_type), count(was, old_type), "box " .. i .. ": the type stays")
    eq(count(now, "\xFB"), count(was, "\xFB"), "box " .. i .. ": every page")
  else
    eq(count(now, old_type), 1, "box " .. i .. ": the type stays")
    eq(count(now, "\xFB"), 0, "box " .. i .. ": the longer name leaves room for the first page")
  end
end
local function before(G)
  local b = { raw = {}, text = {}, species = {}, type = {} }
  for i = 1, 3 do
    b.raw[i], b.text[i], b.species[i] = G.raw(i), G.text(i), G.species(i)
    b.type[i] = G.type_of(b.species[i])
  end
  return b
end
local function box(G, b, i, new) renamed(G, i, b.text[i], b.species[i], b.type[i], new) end

function T.rom_texts_name_the_chosen_one_and_come_back()
  with_rom(function(G)
    local b = before(G)
    G.apply({ starter_1 = 25 })
    box(G, b, 1, 25)
    eq(G.raw(2), b.raw[2], "box 2 is the game's own")
    eq(G.raw(3), b.raw[3], "box 3 is the game's own")
    G.apply({ starter_3 = 25 })
    eq(G.raw(1), b.raw[1], "box 1 back")
    box(G, b, 3, 25)
    G.apply({})
    for i = 1, 3 do eq(G.raw(i), b.raw[i], "off: every byte of box " .. i) end
  end)
end

function T.rom_texts_with_the_same_type()
  with_rom(function(G)
    local b = before(G)
    for _, n in ipairs({ 43, 71 }) do -- Oddish (shorter than Treecko) and Victreebel (longer), both Grass first
      G.apply({ starter_1 = n })
      eq(G.type_of(n), b.type[1], "same first type")
      box(G, b, 1, n)
    end
  end)
end

function T.rom_texts_hold_the_longest_names()
  with_rom(function(G)
    local b, picks = before(G), { 12, 71, 73 } -- Butterfree, Victreebel, Tentacruel
    G.apply({ starter_1 = picks[1], starter_2 = picks[2], starter_3 = picks[3] })
    for i = 1, 3 do
      eq(#G.name(picks[i]), 10, "ten letters")
      box(G, b, i, picks[i])
    end
  end)
end

function T.rom_texts_follow_random_starters_and_types()
  with_rom(function(G)
    local b = before(G)
    for seed = 1, 8 do
      G.apply({ rnd_seed = seed, rnd_starters = "total", rnd_types = "total" })
      for i = 1, 3 do
        local s = G.species(i)
        if s == b.species[i] then eq(G.raw(i), b.raw[i], "own species") else box(G, b, i, s) end
      end
    end
    G.apply({})
    for i = 1, 3 do eq(G.raw(i), b.raw[i], "off: every byte of box " .. i) end
  end)
end

return T
