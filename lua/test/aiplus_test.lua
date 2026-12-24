-- SPDX-License-Identifier: GPL-3.0-or-later

-- The damage oracle's client (lib/aiplus.lua) against patches/oracle.c's block and a simulated stub.
local aiplus = require("lib.aiplus")
local F = require("test.fake")
local T = {}

local function source(path)
  local here = arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
  local f = assert(io.open(here .. "/../../" .. path, "rb"))
  local s = f:read("a")
  f:close()
  return s
end
local function data(name, id)
  return dofile((assert(package.searchpath("data." .. (id and id .. "." or "") .. name, package.path))))
end

local ADDR, ENTRY, MAIN, MONS, BATTLE_CB1 = 0x0203FFC0, 0x08E40F05, 0x030022C0, 0x02024084, 0x08039C1D

-- what oracle_cb1 does on the next frame, with fixed cells: slot s against target t deals 10 * (t + 1) + s; slot 3 is not computed
local function frame(mem)
  if mem.read32(MAIN) ~= ENTRY then return false end
  mem.write32(MAIN, mem.read32(ADDR + aiplus.OFF.CB1))
  local mask = mem.read8(ADDR + aiplus.OFF.MASK)
  for t = 0, 3 do
    for s = 0, 3 do
      local i, on = t * 4 + s, (mask >> t) & 1 == 1
      mem.write8(ADDR + aiplus.OFF.FLAGS + i, (on and s < 3) and (t == 3 and aiplus.SUPER_EFFECTIVE or 0) or aiplus.NO_CALC)
      mem.write16(ADDR + aiplus.OFF.DMG + i * 2, (on and s < 3) and 10 * (t + 1) + s or 0)
    end
  end
  mem.write8(ADDR + aiplus.OFF.TIMED, 1)
  mem.write16(ADDR + aiplus.OFF.TICKS, 50)
  mem.write8(ADDR + aiplus.OFF.STATE, aiplus.DONE)
  return true
end

local function setup()
  local mem = F.mem()
  mem.write32(MAIN, BATTLE_CB1)
  for b = 0, 3 do for s = 0, 3 do mem.write16(MONS + b * 0x58 + 0x0C + s * 2, 100 * b + s + 1) end end
  return mem, aiplus.new(mem, { addr = ADDR, entry = ENTRY, main = MAIN, mons = MONS })
end

local function zero(mem)
  for i = 0, aiplus.BYTES - 1 do if mem.read8(ADDR + i) ~= 0 then return false end end
  return true
end

function T.offsets_match_patches_oracle_c()
  local s = source("patches/oracle.c")
  local def = {}
  for k, v in s:gmatch("#define ORACLE_([%w_]+)%s+(0x%x+)") do def[k] = tonumber(v) end
  for k, v in s:gmatch("#define ORACLE_([%w_]+)%s+(%d+)%s") do def[k] = def[k] or tonumber(v) end
  for k, v in pairs(aiplus.OFF) do assert(def[k] == v, string.format("ORACLE_%s: oracle.c 0x%X, aiplus 0x%X", k, def[k] or -1, v)) end
  assert(def.BYTES == aiplus.BYTES and def.ASK == aiplus.ASK and def.DONE == aiplus.DONE and def.NO_CALC == aiplus.NO_CALC)
  -- the cells fit the block
  assert(aiplus.OFF.FLAGS + 16 <= aiplus.OFF.DMG and aiplus.OFF.DMG + 32 <= aiplus.BYTES)
end

function T.ask_hands_the_frame_back_and_the_reply_leaves_the_block_zero()
  local mem, o = setup()
  assert(o:ask(1, 0x5)) -- attacker 1 against battlers 0 and 2
  assert(mem.read32(MAIN) == ENTRY and mem.read32(ADDR + aiplus.OFF.CB1) == BATTLE_CB1)
  assert(o:poll() == nil, "pending until the frame runs")
  assert(frame(mem))
  assert(mem.read32(MAIN) == BATTLE_CB1, "the battle's callback1 is back")
  local r = assert(o:poll())
  assert(r.attacker == 1 and r.mask == 5 and r.ticks == 50 and r.cycles == 50 * 64)
  local c = r.cells[2][1]
  assert(c.calc and c.move == 102 and c.dmg == 31 and c.max == 31 and c.min == 26, "31 * 85 // 100 = 26")
  assert(not r.cells[0][3].calc and r.cells[0][3].min == 0 and r.cells[0][3].flags == 0, "slot 3: not computed")
  assert(not r.cells[1][0].calc, "battler 1 was not asked for")
  assert(zero(mem), "coop.ramcheck: the block is zero again")
end

function T.refuses_while_pending_or_without_an_oracle()
  local mem, o = setup()
  assert(o:ask(0, 0xA))
  local ok, why = o:ask(0, 0xA)
  assert(not ok and why:find("pending"))
  o:cancel()
  assert(mem.read32(MAIN) == BATTLE_CB1 and zero(mem), "cancel puts callback1 back and clears the block")
  local none = aiplus.new(mem, { addr = ADDR, entry = false, main = MAIN, mons = MONS })
  none.entry = nil
  ok, why = none:ask(0, 1)
  assert(not ok and why:find("no damage oracle"))
end

function T.matrix_one_attacker_per_frame()
  local mem, o = setup()
  o:start({ { 0, 0xA }, { 2, 0xA }, { 1, 0x5 }, { 3, 0x5 } })
  local m, frames = nil, 0
  for _ = 1, 10 do
    m = o:step()
    if m then break end
    frames = frames + 1
    frame(mem)
  end
  assert(m and frames == 4, "four attackers in four frames")
  assert(m[3].cells[2][0].dmg == 30 and m[0].cells[3][2].flags == aiplus.SUPER_EFFECTIVE and m[2].cells[1][1].move == 202)
  assert(mem.read32(MAIN) == BATTLE_CB1 and zero(mem))
end

function T.matrix_merges_one_target_a_frame()
  -- doubles: the same attacker asked once per target; the second reply must not drop the first one's cells
  local mem, o = setup()
  o:start({ { 1, 0x1 }, { 1, 0x4 }, { 3, 0x2 } })
  local m
  for _ = 1, 10 do
    m = o:step()
    if m then break end
    frame(mem)
  end
  assert(m and m[1].cells[0][0].dmg == 10 and m[1].cells[2][1].dmg == 31, "both targets of battler 1")
  assert(m[1].mask == 0x5 and m[3].cells[1][0].dmg == 20)
end

function T.roll_range_of_an_estimator_below_the_top()
  -- Radical Red 4.1: the estimate is the 93 % roll, so the hit is 85/93 to 100/93 of it
  local lo, hi = aiplus.range(27, 93)
  assert(lo == 24, 'lo ' .. tostring(lo)); assert(hi == 30, 'hi ' .. tostring(hi))
  lo, hi = aiplus.range(3, 93)
  assert(lo == 2, 'lo ' .. tostring(lo)); assert(hi == 4, 'hi ' .. tostring(hi))
  lo, hi = aiplus.range(0, 93)
  assert(lo == 0, 'lo ' .. tostring(lo)); assert(hi == 0, 'hi ' .. tostring(hi))
  -- no roll given: the vanilla range, untouched
  lo, hi = aiplus.range(100)
  assert(hi == 100, 'hi ' .. tostring(hi))
end

function T.an_estimator_below_the_top_rounds_a_tiny_hit_to_zero_but_the_game_hits_for_one()
  local mem = F.mem()
  mem.write32(MAIN, BATTLE_CB1)
  local o = aiplus.new(mem, { addr = ADDR, entry = ENTRY, main = MAIN, mons = MONS, roll = 93 })
  assert(o:ask(0, 0x2))
  assert(frame(mem))
  -- slot 0 of battler 1 reads 20; make it 0 without the no-effect flag (rounded down) and slot 1 a real no-effect
  mem.write16(ADDR + aiplus.OFF.DMG + 4 * 2, 0)
  mem.write8(ADDR + aiplus.OFF.FLAGS + 4 + 1, aiplus.DOESNT_AFFECT)
  mem.write16(ADDR + aiplus.OFF.DMG + 5 * 2, 0)
  local r = assert(o:poll())
  assert(r.cells[1][0].min == 1 and r.cells[1][0].max == 1, "a rounded-down 0 still hits for 1")
  assert(r.cells[1][1].min == 0 and r.cells[1][1].max == 0, "a type-chart no-effect stays 0")
  -- the vanilla estimate (no roll): a 0 is a 0
  local m2 = F.mem()
  m2.write32(MAIN, BATTLE_CB1)
  local v = aiplus.new(m2, { addr = ADDR, entry = ENTRY, main = MAIN, mons = MONS })
  assert(v:ask(0, 0x2)); assert(frame(m2))
  m2.write16(ADDR + aiplus.OFF.DMG + 4 * 2, 0)
  assert(v:poll().cells[1][0].max == 0)
end

function T.roll_range_is_the_games()
  local lo, hi = aiplus.range(100)
  assert(lo == 85 and hi == 100)
  lo, hi = aiplus.range(1)
  assert(lo == 1 and hi == 1, "a hit does at least 1")
  lo, hi = aiplus.range(0)
  assert(lo == 0 and hi == 0)
end

-- every vanilla dump builds the oracle (Radical Red does not: another battle engine); its block is the top of free EWRAM, clear of the mailbox
function T.every_vanilla_dump_has_the_oracle_and_the_hack_has_none()
  for _, id in ipairs({ false, "bpre", "bpge", "bpre1", "bpge1", "bpes", "bpef", "bped", "bpei", "bprs", "bprf", "bprd", "bpri", "bpgs", "bpgf", "bpgd", "bpgi" }) do
    local stub, K = data("stub", id or nil), data("symbols", id or nil).const
    assert(stub.oracle and stub.oracle & 1 == 1 and stub.oracle > stub.base and stub.oracle < stub.base + stub.size)
    assert(K.ORACLE == ADDR and K.ORACLE + aiplus.BYTES <= 0x02040000)
    assert(K.ORACLE >= K.MAILBOX + require("lib.mailbox").SIZE, "outside the mailbox")
    assert(K.ORACLE >= K.FREE_EWRAM)
  end
  for _, id in ipairs({ "rr41" }) do
    -- Radical Red carries CFRU's estimator as its oracle, flagged by ORACLE_ROLL; its data says Extreme+ plays it (AIPLUS_PLAY)
    assert(data("stub", id).oracle ~= nil and data("symbols", id).const.ORACLE ~= nil and data("symbols", id).const.ORACLE_ROLL == 93, id .. " has CFRU's oracle")
    assert(data("symbols", id).const.AIPLUS_PLAY == 1, id .. " says Extreme+ plays it")
  end
  assert(source("patches/coop_starters.h"):find('#include "oracle.c"', 1, true))
end

-- ---- Extreme+'s search (lib/aiplus_search.lua) and decision hook (lib/aiplus_hook.lua)
local search = require("lib.aiplus_search")

local function cell(dmg, o)
  o = o or {}
  return { move = o.move or 1, dmg = dmg, flags = o.flags or 0, calc = dmg > 0, effect = o.effect or 0, power = o.power or 80,
    acc = o.acc or 100, prio = o.prio or 0, legal = o.legal, chance = o.chance }
end
local function side(hp, spe, cells, o)
  o = o or {}
  local mv = {}
  for s = 0, 3 do mv[s] = cells[s + 1] or { move = 0, dmg = 0, flags = 0, calc = false, effect = 0, acc = 0, prio = 0 } end
  local x = { hp = hp, maxhp = o.maxhp or hp, spe = spe, status1 = o.status1 or 0, acc_stage = 6, eva_stage = 6, moves = mv }
  for k, v in pairs(o) do if x[k] == nil then x[k] = v end end
  return x
end
local function status_move(effect, o)
  o = o or {}
  return { move = o.move or 2, dmg = 0, flags = 0, calc = false, effect = effect, power = 0, type = o.type or 0, acc = o.acc or 100,
    prio = 0 }
end
local function near(a, b, eps) return math.abs(a - b) < (eps or 1e-9) end

function T.x2_hit_distribution_is_the_games_rolls()
  local d = search.hit(100, 0.9, 1 / 16)
  local sum, top = 0, 0
  for v, p in pairs(d) do sum = sum + p; if v > top then top = v end end
  assert(near(sum, 1), "a distribution")
  assert(near(d[0], 0.1), "the misses")
  assert(top == 200 and d[85] and d[100] and not d[84], "rolls 85..100, a critical hit doubles")
  assert(search.hit_chance(100, 6, 6) == 1 and search.hit_chance(0, 0, 12) == 1, "accuracy 0 never misses")
  assert(near(search.hit_chance(100, 6, 7), 0.75), "+1 evasion: 75/100")
  assert(search.stage(100, 8) == 200 and search.stage(100, 4) == 50)
end

function T.x2_turns_to_knock_out()
  local k = search.ko(50, search.hit(60, 1, 0), search.hit(60, 1, 0))
  assert(near(k[1], 1) and near(k.later, 0), "60 x 85% = 51 >= 50: always one hit")
  k = search.ko(100, search.hit(60, 1, 0), search.hit(60, 1, 0))
  assert(near(k[2], 1), "two hits")
  k = search.ko(50, search.hit(60, 0.5, 0), search.hit(60, 0.5, 0))
  assert(near(k[1], 0.5) and near(k[2], 0.25), "a coin a turn")
end

function T.x2_race_order_priority_then_speed()
  assert(search.first(0, 0, 100, 50) == 1 and search.first(0, 0, 50, 100) == 0 and search.first(0, 0, 70, 70) == 0.5)
  assert(search.first(1, 0, 10, 100) == 1, "priority beats speed")
  local one = search.ko(10, search.hit(60, 1, 0), search.hit(60, 1, 0))
  assert(near(search.race(one, one, 1, 1), 1) and near(search.race(one, one, 0, 0), 0), "the same turn: who acts first")
  assert(near(search.race(one, one, 1, 1, 1), 0), "a delayed side loses an even race")
end

function T.x2_picks_the_sure_knock_out()
  -- slot 0: always knocks out (51..60 against 50 HP); slot 1: hits harder but half the time
  local S = { us = side(100, 80, { cell(60), cell(150, { acc = 50 }) }), them = side(50, 60, { cell(30) }) }
  local d = search.choose(S)
  assert(d.kind == "move" and d.slot == 0, "the sure move")
  -- slower and they knock out in one: the priority move wins the race
  S = { us = side(30, 40, { cell(100), cell(60, { prio = 1 }) }), them = side(50, 90, { cell(40) }) }
  d = search.choose(S)
  assert(d.kind == "move" and d.slot == 1 and near(d.value, 1), "Quick Attack first")
end

function T.x2_minimax_answer_and_unmodelled_moves()
  -- Explosion and Hyper Beam are not weighed; the opponent's strongest answer counts
  local S = { us = side(100, 50, { cell(300, { effect = search.EFFECT.EXPLOSION }), cell(200, { effect = search.EFFECT.RECHARGE }), cell(30) }),
    them = side(100, 60, { cell(10), cell(60) }) }
  local r = search.rank_moves(S)
  assert(#r == 1 and r[1].slot == 2, "only the modelled move")
  assert(r[1].value < 0.05, "four hits to their two: lost")
end

function T.x2_defers_to_the_native_ai()
  local status = { move = 45, dmg = 0, flags = 0, calc = false, effect = 18, acc = 100, prio = 0 }
  local d, why = search.choose({ us = side(100, 50, { status }), them = side(100, 60, { cell(30) }) })
  assert(d == nil and why == "no damaging move")
  -- Growl is modelled now: the defer is for a status move the model does not hold (Roar)
  local roar = { move = 46, dmg = 0, flags = 0, calc = false, effect = 28, acc = 100, prio = 0 }
  d, why = search.choose({ us = side(10, 50, { cell(5), roar }), them = side(100, 60, { cell(30) }) })
  assert(d == nil and why:find("status"), "a lost race with a status move: native")
  d, why = search.choose({ us = side(10, 50, { cell(5), status }), them = side(100, 60, { cell(30) }) })
  assert(d ~= nil, "a lost race with only modelled status moves is ours")
end

function T.x2_item_and_switch()
  -- low HP, a Hyper Potion, a weak foe: heal, then win
  local S = { us = side(20, 50, { cell(30) }, { maxhp = 200 }), them = side(100, 60, { cell(25) }), items = { { slot = 2, id = search.ITEM.HYPER_POTION } } }
  local d = search.choose(S)
  assert(d.kind == "item" and d.slot == 2 and d.id == search.ITEM.HYPER_POTION, "heal")
  -- a lost race and a bench mon that walls the foe: switch
  S = { us = side(100, 50, { cell(10) }), them = side(100, 60, { cell(60) }),
    bench = { { idx = 3, hp = 150, maxhp = 150, spe = 70, moves = side(0, 0, { cell(80) }).moves, incoming = { [0] = 10 } } } }
  d = search.choose(S)
  assert(d.kind == "switch" and d.idx == 3, "into the wall")
  S.just_switched = true
  d = search.choose(S)
  assert(not d or d.kind ~= "switch", "no switch right after a switch (no ping-pong)")
  S.just_switched = nil
  S.us.moves[0].legal = false -- no damaging move left: the native AI's, not a switch
  d = search.choose(S)
  assert(d == nil, "no switch out of a mon with no damaging move")
  S.us.moves[0].legal = nil
  -- the replacement: the bench mon with the better race
  S.bench[2] = { idx = 4, hp = 50, maxhp = 50, spe = 10, moves = side(0, 0, { cell(20) }).moves, incoming = { [0] = 60 } }
  assert(search.replacement(S) == 3)
  S.bench[1].hp = 0
  S.bench = { S.bench[2] }
  assert(search.replacement(S) == 4)
end

-- the engine's rules: a critical hit, the split, Fairy, the oracle's roll and CFRU's retagged effects; vanilla stays as it was
local RR = search.ruleset({ AIPLUS_CRIT_DENOM = 24, AIPLUS_CRIT_X10 = 15, AIPLUS_MOVE_SPLIT = 10, AIPLUS_TYPE_FAIRY = 23, ORACLE_ROLL = 93,
  AIPLUS_BASE_MOVES = 355 })

function T.xrr3_ruleset_is_data_driven()
  assert(search.ruleset(nil) == search.RULES_VANILLA and search.ruleset({}) == search.RULES_VANILLA, "no consts: the Gen 3 rules")
  assert(RR.crit_den == 24 and RR.crit_num == 15 and RR.crit_div == 10 and RR.split == 10 and RR.fairy == 23 and RR.roll == 93)
  local p = search.profile(nil)
  assert(search.with_rules(p, search.RULES_VANILLA) == p, "vanilla leaves the profile as it is")
  local q = search.with_rules(p, RR)
  assert(q ~= p and q.RULES == RR and p.RULES == nil, "a copy carries the rules")
end

function T.xrr3_crit_is_one_in_24_at_one_and_a_half()
  local function crit_mass(rules)
    local out
    search.with(search.with_rules(search.profile(nil), rules), function()
      local cell = { dmg = 100, flags = 0, calc = true, acc = 100, effect = 0, type = 0, move = 1 }
      out = search.cell_hit(cell, { hp = 200 }, { hp = 200 })
    end)
    return out
  end
  local function mass_above(d, v) local m = 0 for dmg, pr in pairs(d) do if dmg > v then m = m + pr end end return m end
  local v, c = crit_mass(search.RULES_VANILLA), crit_mass(RR)
  assert(math.abs(mass_above(v, 100) - 1 / 16) < 1e-9, "vanilla: a hit above the top roll is the 1/16 critical")
  assert(math.abs(mass_above(c, 100) - 1 / 24 * 0 - mass_above(c, 100)) < 1e-9)
  -- on CFRU nothing above 150 and the critical (1/24) is the only mass above 100
  assert(math.abs(mass_above(c, 100) - 1 / 24) < 1e-9, "CFRU: 1/24")
  assert(mass_above(c, 150) == 0 and mass_above(v, 150) > 0 and mass_above(v, 200) == 0)
  local top = 0 for dmg in pairs(c) do if dmg > top then top = dmg end end
  assert(top == 150, "x1.5 of the top roll")
end

function T.xrr3_estimate_reads_the_split_and_fairy()
  local chart = search.chart(function(i) return ({ 0xFF })[i + 1] or 0xFF end, RR)
  assert(chart(23, 16) == 0 + 20 * 0 + 20 or chart(23, 16) == 20, "Fairy hits Dragon super effective")
  assert(chart(16, 23) == 0, "Dragon does not affect Fairy")
  assert(chart(7, 8) == 10 and chart(17, 8) == 10, "Steel no longer resists Ghost and Dark")
  assert(chart(10, 23) == nil and chart(23, 10) == 5)
  local plain = search.chart(function(i) return 0xFF end)
  assert(plain(23, 16) == nil and plain(7, 8) == nil, "without rules the chart is the table's")
  local att = { level = 50, atk = 200, spa = 100, types = { 5, 5 } }
  local def = { def = 100, spd = 200, types = { 0, 0 } }
  -- a Fire move (type 10, special on Gen 3) with the split byte 0: physical, reads Attack and Defense
  local phys = search.estimate(att, def, { power = 80, type = 10, split = 0 }, chart)
  local spec = search.estimate(att, def, { power = 80, type = 10, split = 1 }, chart)
  local gen3 = search.estimate(att, def, { power = 80, type = 10 }, chart)
  assert(phys == ((22 * 80 * 200 // 100) // 50 + 2), phys)
  assert(spec == ((22 * 80 * 100 // 200) // 50 + 2), spec)
  assert(gen3 == spec, "Gen 3: Fire is special")
  -- a Normal move (type 0, physical on Gen 3) with the split byte 1: special
  assert(search.estimate(att, def, { power = 80, type = 0, split = 1 }, chart) == spec)
  -- Fairy on Dragon: x2
  local d = search.estimate({ level = 50, atk = 100, spa = 100, types = { 0, 0 } }, { def = 100, spd = 100, types = { 16, 16 } }, { power = 80, type = 23, split = 1 }, chart)
  assert(d == 74, d)
end

function T.xrr3_split_decides_the_stat_multiplier()
  local cell = { type = 10, split = 0 }
  local att = { mul = { phys = 2, spec = 1 } }
  search.with(search.profile(nil), function()
    local c = { dmg = 50, flags = 0, calc = true, acc = 100, effect = 0, type = 10, split = 0, move = 1 }
    local phys = search.cell_hit(c, att, { hp = 500 })
    c.split = 1
    local spec = search.cell_hit(c, att, { hp = 500 })
    local function top(d) local t = 0 for k in pairs(d) do if k > t then t = k end end return t end
    assert(top(phys) > top(spec), "split 0 takes the Attack multiplier on a Fire move, split 1 does not")
  end)
  assert(cell.split == 0)
end

function T.x2_damage_estimate_is_pret_formula()
  local chart = function(a, d) if a == 10 and d == 11 then return 5 end if a == 10 and d == 5 then return 20 end end
  -- level 50, 80 power, 100 atk / 100 def: (22 * 80 * 100 // 100) // 50 + 2 = 37; STAB 55; fire (10) vs water (11) 27
  local att = { level = 50, atk = 100, spa = 100, types = { 10, 10 } }
  assert(search.estimate(att, { def = 100, spd = 100, types = { 0, 0 } }, { power = 80, type = 10 }, chart) == 55)
  assert(search.estimate(att, { def = 100, spd = 100, types = { 11, 11 } }, { power = 80, type = 10 }, chart) == 27)
  assert(search.estimate(att, { def = 100, spd = 100, types = { 11, 5 } }, { power = 80, type = 10 }, chart) == 54, "both types")
  assert(search.estimate(att, { def = 100, spd = 100, types = { 0, 0 } }, { power = 1, type = 0 }, chart) == 0, "no fixed damage")
  local tbl = { 10, 11, 5, 0xFE, 0xFE, 0, 0, 7, 0, 0xFF }
  local c = search.chart(function(i) return tbl[i + 1] or 0xFF end)
  assert(c(10, 11) == 5 and c(0, 7) == 0 and c(1, 1) == nil)
end

-- the hook against fake memory: park, answer, the fallbacks
local hook = require("lib.aiplus_hook")
-- ---- doubles
-- an AI battler: moves = { { dmg vs 0, dmg vs 2, o } ... }, ally damage in o.ally
local function pmon(b, hp, moves, o)
  o = o or {}
  local a = { b = b, hp = hp, maxhp = o.maxhp or hp, status1 = 0, acc_stage = 6, eva_stage = 6, protected_last = o.protected_last,
    moves = {}, vs = { [0] = {}, [2] = {}, [b ~ 2] = {} } }
  for s = 0, 3 do
    local m = moves[s + 1]
    if m then
      local mo = m[3] or {}
      a.moves[s] = { move = s + 1, effect = mo.effect or 0, acc = 100, prio = 0, legal = true, target = mo.target or 0 }
      a.vs[0][s] = cell(m[1]); a.vs[2][s] = cell(m[2])
      a.vs[b ~ 2][s] = cell(mo.ally or 0, { flags = (mo.ally or 0) == 0 and search.MOVE_RESULT_DOESNT_AFFECT or 0 })
    else
      a.moves[s] = { move = 0, effect = 0, acc = 0, prio = 0, legal = false, target = 0 }
    end
  end
  return a
end
local function pfoe(b, hp, hits)
  local f = { b = b, hp = hp, maxhp = hp, status1 = 0, acc_stage = 6, eva_stage = 6, vs = { [1] = { [0] = cell(hits[1]) }, [3] = { [0] = cell(hits[2]) } } }
  return f
end

function T.x3_pair_focus_fire()
  -- neither knocks foe 0 out alone (60 of 100), together they do; foe 2 is a wall
  local P = { ai = { [1] = pmon(1, 100, { { 60, 20 } }), [3] = pmon(3, 100, { { 60, 20 } }) }, foes = { [0] = pfoe(0, 100, { 10, 10 }), [2] = pfoe(2, 300, { 10, 10 }) } }
  local d = search.choose_pair(P)
  assert(d[1].kind == "move" and d[1].target == 0 and d[3].target == 0, "both on foe 0")
  -- one foe left: the target follows
  P.foes[0] = nil
  d = search.choose_pair(P)
  assert(d[1].target == 2 and d[3].target == 2, "the foe left")
end

function T.x3_pair_no_friendly_fire()
  local T8 = search.TARGET.FOES_AND_ALLY
  -- Earthquake (both foes and the partner) against a single-target move: the partner would drop
  local P = { ai = { [1] = pmon(1, 100, { { 70, 70, { target = T8, ally = 90 } }, { 50, 50 } }), [3] = pmon(3, 80, { { 10, 10 } }) },
    foes = { [0] = pfoe(0, 100, { 10, 10 }), [2] = pfoe(2, 100, { 10, 10 }) } }
  local d = search.choose_pair(P)
  assert(d[1].slot == 1, "no Earthquake into the partner")
  -- a partner it does not affect (a Flying type): Earthquake it is
  P.ai[1] = pmon(1, 100, { { 70, 70, { target = T8 } }, { 50, 50 } })
  d = search.choose_pair(P)
  assert(d[1].slot == 0, "Earthquake over a Flying partner")
end

function T.x3_pair_protect_and_helping_hand()
  local FX = search.FX
  -- battler 1 dies to either foe this turn and hits for nothing; the partner finishes foe 0: Protect
  local P = { ai = { [1] = pmon(1, 30, { { 5, 5 }, { 0, 0, { effect = FX.PROTECT, target = search.TARGET.USER } } }), [3] = pmon(3, 100, { { 100, 30 } }) },
    foes = { [0] = pfoe(0, 90, { 60, 10 }), [2] = pfoe(2, 200, { 60, 10 }) } }
  local d = search.choose_pair(P)
  assert(d[1].slot == 1 and d[1].why:find("protect"), "Protect: " .. d[1].why)
  P.ai[1].protected_last = true
  d = search.choose_pair(P)
  assert(d[1].slot == 0, "not twice in a row")
  -- Helping Hand turns the partner's 80 into a knock-out of a 110 HP foe
  P = { ai = { [1] = pmon(1, 100, { { 5, 5 }, { 0, 0, { effect = FX.HELPING_HAND, target = search.TARGET.USER } } }), [3] = pmon(3, 100, { { 80, 20 } }) },
    foes = { [0] = pfoe(0, 110, { 10, 10 }), [2] = pfoe(2, 200, { 10, 10 }) } }
  d = search.choose_pair(P)
  assert(d[1].slot == 1 and d[3].target == 0, "Helping Hand")
  -- a battler with no damaging move is the native AI's; the other plans alone
  P.ai[1] = pmon(1, 100, { { 0, 0, { effect = 28 } } })
  d = search.choose_pair(P)
  assert(d[1].kind == "native" and d[3].kind == "move", "native for the one without a damaging move")
end

local function hook_setup(force, addr)
  local A = require("data.symbols").addr
  local mem = F.mem()
  local AD = hook.addresses(addr)
  mem.write32(AD.mainFunc, AD.turnSel | 1)
  mem.write32(AD.funcs + 4, AD.opponentRun | 1)
  mem.write32(AD.bstruct, AD.bstruct + 0x1000) -- the pointer: any free spot of the fake
  mem.write32(AD.resources, 0)
  for b = 0, 1 do
    local m = AD.mons + b * 0x58
    mem.write16(m + 0x28, 100); mem.write16(m + 0x2C, 100); mem.write16(m + 6, 50 + b)
    for i = 0, 7 do mem.write8(m + 0x18 + i, 6) end
    for s = 0, 1 do mem.write16(m + 0x0C + s * 2, s + 1); mem.write8(m + 0x24 + s, 10) end
  end
  for mv = 1, 2 do
    local a = A.gBattleMoves + mv * 12
    for i = 0, 11 do mem.write8(a + i, 0) end
    mem.write8(a + 1, 60); mem.write8(a + 3, 100)
  end
  local reply = function(att)
    local cells = {}
    for t = 0, 3 do cells[t] = {}; for s = 0, 3 do cells[t][s] = { move = s + 1, dmg = s < 2 and (s + 1) * 30 or 0, flags = 0, calc = s < 2 } end end
    return { attacker = att, cells = cells }
  end
  local oracle = { cancel = function() end, start = function(o) o.n = 0 end,
    step = function(o) o.n = o.n + 1; if o.n >= 2 then return { [0] = reply(0), [1] = reply(1) } end end }
  local H = hook.new({ mem = mem, engine = "emerald", addr = addr,
    oracle = oracle, force = force, timeout = 12 }) -- 5 -> 12: the reads' frame and the search's slices
  return H, mem, AD
end
local function emit(mem, AD, cmd)
  mem.write8(AD.bufA + 0x200, cmd)
  mem.write32(AD.exec, mem.read32(AD.exec) | 2)
end

-- the hook on a CFRU-style game: its repointed move table (split byte at +10), the base table beside it and the rules in the
-- addresses; the oracle's 93 % estimate comes back to the search as the top roll, a retagged status move is left unmodelled
function T.xrr3_hook_reads_the_cfru_rows()
  local CF, BASE = 0x08A00000, 0x08B00000
  local H, mem = hook_setup(nil, { moves = CF, baseMoves = BASE, baseRows = 355, rules = RR })
  local function row(t, mv, effect, power, split)
    local a = t + mv * 12
    for i = 0, 11 do mem.write8(a + i, 0) end
    mem.write8(a, effect); mem.write8(a + 1, power); mem.write8(a + 3, 100)
    if split then mem.write8(a + 10, split) end
  end
  row(CF, 1, 43, 60, 1); row(BASE, 1, 43, 60)  -- a damaging move that kept its id
  row(CF, 2, 18, 0, 2); row(BASE, 2, 23, 0)     -- a status move CFRU retagged
  local cells = { [0] = { move = 1, dmg = 93, max = 100, flags = 0, calc = true }, { move = 2, dmg = 0, max = 0, flags = 0, calc = false } }
  local s = H:side(1, cells, nil)
  assert(s.moves[0].split == 1 and s.moves[1].split == 2, "the split byte")
  assert(s.moves[0].effect == 43, "a damaging move keeps its effect id")
  assert(s.moves[1].effect == 255, "a retagged status move is the native AI's")
  assert(s.moves[0].dmg == 100, "the oracle's 93 % roll is rescaled to the top roll")
  assert(H.prof.RULES == RR, "the profile carries the rules")
  -- vanilla: no split read, the oracle's estimate as it is
  local V = hook_setup(nil, nil)
  local sv = V:side(1, { [0] = { move = 1, dmg = 93, max = 100, flags = 0, calc = true } }, nil)
  assert(sv.moves[0].split == nil and sv.moves[0].dmg == 93 and V.prof.RULES == nil)
end

-- ---- the status model
function T.x3_skip_and_residual()
  local asleep = side(100, 50, {}, { status1 = 3 })
  assert(search.skip(asleep, 1) == 1 and search.skip(asleep, 2) == 1 and search.skip(asleep, 3) == 0, "counter 3: two turns lost")
  local bird = side(100, 50, {}, { status1 = 3, ability = search.AB.EARLY_BIRD })
  assert(search.skip(bird, 1) == 1 and search.skip(bird, 2) == 0, "Early Bird wakes twice as fast")
  assert(near(search.skip(side(100, 50, {}, { status1 = search.STATUS_FREEZE }), 2), 0.64), "a 20 % thaw each try")
  local sl = side(100, 50, {}, { sleep = { from = 2, marg = search.SLEEP_MARG } })
  assert(search.skip(sl, 1) == 0 and search.skip(sl, 2) == 1 and near(search.skip(sl, 3), 0.75), "a sleep a line inflicts")
  assert(near(search.skip(side(100, 50, {}, { conf = 3 }), 1), 0.5) and search.skip(side(100, 50, {}, { conf = 3 }), 3) == 0, "confusion")
  local tox = side(100, 50, {}, { maxhp = 160, status1 = search.STATUS_TOXIC | (2 << 8) })
  assert(search.residual(tox, 1) == 30 and search.residual(tox, 2) == 40, "toxic: n/16, the counter grows")
  assert(search.residual(side(100, 50, {}, { maxhp = 160, status1 = search.STATUS_BURN, seeded = true }), 1) == 40, "burn + seed")
  assert(search.residual(side(100, 50, {}, { maxhp = 5, status1 = search.STATUS_POISON }), 1) == 1, "at least 1")
end

function T.x3_fixed_damage()
  local chart = function(a, d) return (a == search.TYPE.FIGHTING and d == search.TYPE.GHOST) and 0 or 10 end
  local toss = { effect = search.FX.LEVEL_DAMAGE, type = search.TYPE.FIGHTING }
  assert(search.fixed_damage(toss, { level = 47 }, { types = { 0, 0 } }, chart) == 47, "Seismic Toss: the level")
  assert(search.fixed_damage(toss, { level = 47 }, { types = { search.TYPE.GHOST, 0 } }, chart) == 0, "the type's immunity stays")
  assert(search.fixed_damage({ effect = search.FX.DRAGON_RAGE }, {}, { types = {} }, chart) == 40, "Dragon Rage")
  assert(search.fixed_damage({ effect = 0 }, {}, {}, chart) == nil, "not a fixed-damage move")
  local fang = { move = 1, effect = search.FX.SUPER_FANG, calc = true, fixed = true, dmg = 1, acc = 90, flags = 0 }
  local d = search.cell_hit(fang, side(1, 1, {}), side(81, 1, {}))
  assert(near(d[40], 0.9) and near(d[0], 0.1), "Super Fang: half the HP it has, no roll")
end

function T.x3_status_moves_fail_where_the_game_fails()
  local function eff(e, them, o)
    local us = side(100, 50, { cell(10), status_move(e, o) }, o and o.us)
    local u2, t2 = search.effect({ us = us, them = them, chart = o and o.chart }, status_move(e, o))
    return u2, t2
  end
  local plain = side(100, 50, { cell(10) }, { types = { 0, 0 } })
  local FX, TY = search.FX, search.TYPE
  assert(eff(FX.TOXIC, plain) and not eff(FX.TOXIC, side(100, 50, {}, { types = { TY.STEEL, TY.STEEL } })), "Steel takes no poison")
  assert(not eff(FX.SLEEP, side(100, 50, {}, { status1 = search.STATUS_BURN })), "one major status at a time")
  assert(not eff(FX.SLEEP, side(100, 50, {}, { ability = search.AB.INSOMNIA })), "Insomnia")
  assert(not eff(FX.SLEEP, side(100, 50, {}, { side_status = 0x20 })), "Safeguard")
  assert(not eff(FX.TOXIC, side(100, 50, {}, { sub = true })), "a substitute")
  assert(not eff(FX.WILL_O_WISP, side(100, 50, {}, { types = { TY.FIRE, TY.FIRE } })), "Fire takes no burn")
  assert(not eff(FX.LEECH_SEED, side(100, 50, {}, { types = { TY.GRASS, 0 } })), "Grass takes no seed")
  local chart = function(a, d) return (a == TY.ELECTRIC and d == TY.GROUND) and 0 or 10 end
  assert(not eff(FX.PARALYZE, side(100, 50, {}, { types = { TY.GROUND, 0 } }), { type = TY.ELECTRIC, chart = chart }), "Thunder Wave on Ground")
  assert(not eff(18, side(100, 50, {}, { ability = search.AB.CLEAR_BODY })), "Clear Body")
  assert(not eff(FX.REFLECT, plain, { us = { side_status = 1 } }), "a Reflect already up")
  assert(not eff(12, plain, { us = { stages = { spe = 12 } } }), "a stat at +6")
  local _, why = search.effect({ us = side(100, 50, {}), them = plain }, status_move(111))
  assert(why == "unmodelled", "Protect is the native AI's")
  -- what a working one leaves
  local _, t2 = eff(FX.PARALYZE, side(100, 80, {}, { types = { 0, 0 } }))
  assert(t2.spe == 20 and t2.status1 == search.STATUS_PARALYSIS, "paralysis: a quarter of the speed")
  local _, w = eff(FX.WILL_O_WISP, plain)
  assert(near(w.mul.phys, 0.5) and near(w.mul.spec, 1), "a burn halves physical damage")
  local u2 = eff(50, plain)
  assert(near(u2.mul.phys, 2), "Swords Dance doubles physical damage")
  local _, g = eff(19, plain)
  assert(near(g.guard.phys, 1.5), "Tail Whip: +50 % physical damage taken")
end

function T.x3_status_lines_beat_a_plain_race()
  -- slower and outdamaged: a sleep turns it
  local S = { us = side(100, 40, { cell(30), status_move(search.FX.SLEEP) }), them = side(100, 60, { cell(40) }, { types = { 0, 0 } }) }
  local d, why = search.choose(S)
  assert(d and d.kind == "move" and d.slot == 1, "sleep first: " .. tostring(why))
  -- once it sleeps, the attack
  S.them.status1 = 3
  d = search.choose(S)
  assert(d and d.slot == 0, "it sleeps: attack")
  -- a bulky mon that cannot win in time by hitting: Swords Dance first
  S = { us = side(300, 40, { cell(20), status_move(50) }), them = side(120, 60, { cell(20) }, { types = { 0, 0 } }) }
  d = search.choose(S)
  assert(d and d.slot == 1, "set up")
  S.us.stages, S.us.mul = { atk = 12 }, { phys = 4, spec = 1 }
  d = search.choose(S)
  assert(d and d.slot == 0, "at +6: hit")
  -- no damaging move, Toxic against a mon that cannot hurt us: the stall is a line
  S = { us = side(300, 40, { status_move(search.FX.TOXIC, { acc = 90 }) }), them = side(100, 60, { cell(5) }, { maxhp = 160, types = { 0, 0 } }) }
  d = search.choose(S)
  assert(d and d.slot == 0, "Toxic stall")
  S.them.status1 = search.STATUS_TOXIC
  local _, why2 = search.choose(S)
  assert(why2 == "no damaging move", "poisoned already: the native AI's")
  -- an even race keeps the damaging move: a status move must win by STATUS_GAIN
  S = { us = side(100, 60, { cell(60), status_move(search.FX.TOXIC) }), them = side(100, 40, { cell(30) }, { types = { 0, 0 } }) }
  d = search.choose(S)
  assert(d and d.slot == 0, "a won race: hit")
end

-- a link battle (the pair battle): the answer is written, but only the controller's own ExecCompleted tells the other game. The hook leaves
-- the bit alone, puts a command past the controller's table and lends it the frame; it parks again when the bit clears
function T.x2_hook_ends_a_link_battles_command_through_the_native_controller()
  local H, mem, AD = hook_setup()
  mem.write32(AD.typeFlags, 0x6F)
  H:frame()
  emit(mem, AD, hook.CMD.CHOOSEACTION)
  local waited = 0
  repeat H:frame(); waited = waited + 1 until mem.read32(AD.funcs + 4) == AD.opponentRun | 1 or waited > 10
  assert(mem.read32(AD.funcs + 4) == AD.opponentRun | 1 and H.mode == "lent", "lent to the native controller")
  assert(mem.read8(AD.bufA + 0x200) == hook.CMD.NONE and hook.CMD.NONE > 0x38, "a command of no table entry")
  assert(mem.read32(AD.exec) & 2 == 2, "the bit is the game's to clear")
  assert(mem.read8(AD.bufB + 0x200) == 33 and mem.read8(AD.bufB + 0x200 + 1) == 0, "the answer is written")
  mem.write8(AD.bufA + 0x200, 0x38) -- the native ExecCompleted has run: the word is on its way
  H:frame()
  assert(H.mode == "lent" and mem.read32(AD.exec) & 2 == 2, "waits for the word")
  mem.write32(AD.exec, 0)
  H:frame()
  assert(mem.read32(AD.funcs + 4) == AD.dummy | 1, "parked again")
  emit(mem, AD, hook.CMD.CHOOSEMOVE)
  H:frame()
  assert(mem.read8(AD.bufB + 0x200 + 1) == 10 and mem.read8(AD.bufB + 0x200 + 2) == 1, "the stronger slot")
end

function T.x2_hook_parks_and_answers()
  local H, mem, AD = hook_setup()
  H:frame()
  assert(mem.read32(AD.funcs + 4) == AD.dummy | 1, "parked while the selection runs")
  emit(mem, AD, hook.CMD.CHOOSEACTION)
  local waited = 0
  repeat H:frame(); waited = waited + 1 until mem.read32(AD.exec) & 2 == 0 or waited > 10 -- the search over frames
  assert(mem.read32(AD.exec) & 2 == 0, "answered")
  local B = AD.bufB + 0x200
  assert(mem.read8(B) == 33 and mem.read8(B + 1) == 0 and mem.read8(B + 3) == 0, "use a move, at battler 0")
  emit(mem, AD, hook.CMD.CHOOSEMOVE)
  H:frame()
  assert(mem.read8(B) == 33 and mem.read8(B + 1) == 10 and mem.read8(B + 2) == 1, "the stronger slot")
  -- a command that is not a choice is the native controller's
  emit(mem, AD, 0)
  H:frame()
  assert(mem.read32(AD.funcs + 4) == AD.opponentRun | 1 and H.mode == "lent")
  mem.write32(AD.exec, 0)
  H:frame()
  assert(mem.read32(AD.funcs + 4) == AD.dummy | 1, "parked again once idle")
  -- the selection ends: the controller is the native one again
  mem.write32(AD.mainFunc, 0x08000001)
  H:frame()
  assert(mem.read32(AD.funcs + 4) == AD.opponentRun | 1 and H.mode == "idle")
end

-- CFRU's controller (Radical Red): the move reply is CFRU's 8 bytes with the Mega / Ultra Burst / Z-move / Dynamax requests
-- zeroed (a stale byte there would be ORed into CFRU's side state), a battler that may Mega Evolve is left to CFRU's AI, and the
-- hook never chooses an item there. The offsets are rr41's (data/rr41/symbols.lua CFRU_MOVE_REPLY, CFRU_CMS_MEGA)
function T.xrr2_cfru_move_reply_and_the_mega_fallback()
  local rr = data("symbols", "rr41").const
  assert(rr.CFRU_MOVE_REPLY == 8 and rr.CFRU_CMS_MEGA == 0x55, "rr41's reply size and canMegaEvolve offset")
  assert(#hook.move_reply(2, 0) == 4, "vanilla: the 4 bytes of EmitTwoReturnValues")
  local cfru = { moveReply = rr.CFRU_MOVE_REPLY, megaFlag = rr.CFRU_CMS_MEGA }
  local function to_move(H, mem, AD)
    H:frame()
    emit(mem, AD, hook.CMD.CHOOSEACTION)
    local waited = 0
    repeat H:frame(); waited = waited + 1 until mem.read32(AD.exec) & 2 == 0 or waited > 14
    assert(mem.read32(AD.exec) & 2 == 0, "the action answered")
    for i = 0, 7 do mem.write8(AD.bufB + 0x200 + i, 0xEE) end -- an earlier reply's bytes
    emit(mem, AD, hook.CMD.CHOOSEMOVE)
  end
  local H, mem, AD = hook_setup(nil, cfru)
  assert(H:items() == nil, "no trainer item on CFRU")
  to_move(H, mem, AD)
  H:frame()
  local B = AD.bufB + 0x200
  assert(mem.read8(B) == 33 and mem.read8(B + 1) == 10 and mem.read8(B + 2) == 1, "the stronger slot")
  for i = 4, 7 do assert(mem.read8(B + i) == 0, "side request byte " .. i .. " zeroed") end
  assert(mem.read8(B + 8) == 0, "nothing past the 8 bytes") -- the fake memory's zero: the reply wrote no ninth byte
  -- canMegaEvolve set in the request: the native controller answers, exec still set, counted
  H, mem, AD = hook_setup(nil, cfru)
  to_move(H, mem, AD)
  mem.write8(AD.bufA + 0x200 + cfru.megaFlag, 1)
  H:frame()
  assert(mem.read32(AD.exec) & 2 ~= 0 and mem.read32(AD.funcs + 4) == AD.opponentRun | 1, "the native AI chooses the move and the Mega")
  assert(H.stats.mega == 1 and H.stats.why.mega == 1 and mem.read8(AD.bufB + 0x200 + 4) == 0xEE, "a counted fallback, no byte written")
end

function T.x3_hook_reads_the_status_state()
  local A = require("data.symbols").addr
  local H, mem, AD = hook_setup()
  assert(AD.sides, "gSideStatuses in the symbols")
  local m1, m0 = AD.mons + 0x58, AD.mons
  mem.write32(m1 + 0x50, 2 | (1 << 24)) -- confused two more turns, behind a substitute
  mem.write32(AD.statuses3, 1 << 2) -- battler 0 seeded
  mem.write16(AD.sides + 2, 1) -- Reflect on the AI's side
  mem.write8(m1 + 0x18 + 1, 8); mem.write8(m1 + 0x20, search.AB.GUTS); mem.write8(m1 + 0x2A, 42)
  -- slot 2: Seismic Toss (fixed damage, the oracle does not compute it) against a Ghost
  mem.write16(m1 + 0x0C + 4, 3); mem.write8(m1 + 0x24 + 2, 5)
  local a = A.gBattleMoves + 3 * 12
  mem.write8(a, search.FX.LEVEL_DAMAGE); mem.write8(a + 1, 1); mem.write8(a + 2, search.TYPE.FIGHTING); mem.write8(a + 3, 100)
  mem.write8(m0 + 0x21, search.TYPE.GHOST); mem.write8(m0 + 0x22, search.TYPE.GHOST)
  local te = AD.typeEff
  local chart = { search.TYPE.FIGHTING, search.TYPE.GHOST, 0, 0xFF }
  for i, v in ipairs(chart) do mem.write8(te + i - 1, v) end
  local S = H:state(nil)
  assert(S.us.conf == 2 and S.us.sub and not S.them.sub, "confusion and the substitute")
  assert(S.them.seeded and not S.us.seeded, "Leech Seed")
  assert(S.us.side_status == 1 and S.them.side_status == 0, "the side's screens")
  assert(S.us.stages.atk == 8 and S.us.ability == search.AB.GUTS and S.us.level == 42, "stages, ability, level")
  local c = S.us.moves[2]
  assert(c.fixed and c.dmg == 0 and not c.calc, "Seismic Toss does not touch a Ghost")
  mem.write8(m0 + 0x21, 0); mem.write8(m0 + 0x22, 0)
  c = H:state(nil).us.moves[2]
  assert(c.fixed and c.dmg == 42 and c.calc, "Seismic Toss: the level")
end

-- the doubles team on a fake battle: four battlers, each with a 30 and a 60 damage move against anyone
local function team_setup(force)
  local A = require("data.symbols").addr
  local mem = F.mem()
  local AD = hook.addresses()
  mem.write32(AD.mainFunc, 0x08000001)
  for b = 0, 3 do
    mem.write32(AD.funcs + b * 4, AD.opponentRun | 1)
    local m = AD.mons + b * 0x58
    mem.write16(m + 0x28, 100); mem.write16(m + 0x2C, 100); mem.write16(m + 6, 50 + b)
    for i = 0, 7 do mem.write8(m + 0x18 + i, 6) end
    for s = 0, 1 do mem.write16(m + 0x0C + s * 2, s + 1); mem.write8(m + 0x24 + s, 10) end
  end
  mem.write32(AD.bstruct, AD.bstruct + 0x1000)
  mem.write32(AD.resources, 0)
  for mv = 1, 2 do
    local a = A.gBattleMoves + mv * 12
    for i = 0, 11 do mem.write8(a + i, 0) end
    mem.write8(a + 1, 60); mem.write8(a + 3, 100)
  end
  local reply = function(att)
    local cells = {}
    for t = 0, 3 do cells[t] = {}; for s = 0, 3 do cells[t][s] = { move = s + 1, dmg = s < 2 and (s + 1) * 30 or 0, flags = 0, calc = s < 2 } end end
    return { attacker = att, cells = cells }
  end
  local oracle = { cancel = function() end, start = function(o, jobs) o.n, o.jobs = 0, jobs end,
    step = function(o) o.n = o.n + 1; if o.n > #o.jobs then return { [0] = reply(0), [1] = reply(1), [2] = reply(2), [3] = reply(3) } end end }
  local team = hook.team({ mem = mem, engine = "emerald", oracle = oracle, force = force, timeout = 15 })
  return team, mem, AD, oracle
end

function T.x3_team_plans_both_battlers()
  local team, mem, AD, oracle = team_setup()
  mem.write32(AD.mainFunc, AD.turnSel | 1)
  team:frame()
  assert(#oracle.jobs == 10, "each AI battler against each foe and back, and the partners: " .. #oracle.jobs)
  for _, b in ipairs({ 1, 3 }) do
    assert(mem.read32(AD.funcs + b * 4) == AD.dummy | 1, "battler " .. b .. " parked")
    mem.write8(AD.bufA + b * 0x200, hook.CMD.CHOOSEACTION)
  end
  mem.write32(AD.exec, 0xA)
  for _ = 1, 14 do team:frame() end
  assert(mem.read32(AD.exec) & 0xA == 0, "both answered")
  for _, b in ipairs({ 1, 3 }) do mem.write8(AD.bufA + b * 0x200, hook.CMD.CHOOSEMOVE) end
  mem.write32(AD.exec, 0xA)
  team:frame()
  local t1, t3 = mem.read8(AD.bufB + 0x200 + 3), mem.read8(AD.bufB + 3 * 0x200 + 3)
  assert(mem.read8(AD.bufB + 0x200 + 2) == 1 and mem.read8(AD.bufB + 3 * 0x200 + 2) == 1, "the 60 damage move")
  assert(t1 == t3 and t1 % 2 == 0, "both on the same foe: " .. t1 .. " " .. t3)
  -- a foe gone: no move aims at it
  mem.write32(AD.mainFunc, 0x08000001); team:frame()
  mem.write16(AD.mons + t1 * 0x58 + 0x28, 0)
  mem.write8(AD.absent, 1 << t1)
  mem.write32(AD.mainFunc, AD.turnSel | 1)
  team:frame()
  assert(#oracle.jobs == 6, "one foe left: " .. #oracle.jobs)
  for _, b in ipairs({ 1, 3 }) do mem.write8(AD.bufA + b * 0x200, hook.CMD.CHOOSEACTION) end
  mem.write32(AD.exec, 0xA)
  for _ = 1, 10 do team:frame() end
  for _, b in ipairs({ 1, 3 }) do mem.write8(AD.bufA + b * 0x200, hook.CMD.CHOOSEMOVE) end
  mem.write32(AD.exec, 0xA)
  team:frame()
  assert(mem.read8(AD.bufB + 0x200 + 3) == t1 ~ 2 and mem.read8(AD.bufB + 3 * 0x200 + 3) == t1 ~ 2, "the foe left")
end

function T.x3_team_falls_back()
  for _, force in ipairs({ "error", "timeout" }) do
    local team, mem, AD = team_setup(force)
    mem.write32(AD.mainFunc, AD.turnSel | 1)
    team:frame()
    for _, b in ipairs({ 1, 3 }) do mem.write8(AD.bufA + b * 0x200, hook.CMD.CHOOSEACTION) end
    mem.write32(AD.exec, 0xA)
    for _ = 1, 20 do team:frame() end
    for _, b in ipairs({ 1, 3 }) do
      local H = team.hooks[b]
      assert(mem.read32(AD.funcs + b * 4) == AD.opponentRun | 1, force .. ": battler " .. b .. " native")
      assert(mem.read32(AD.exec) & (1 << b) ~= 0, force .. ": the command left pending")
      assert(H.stats.fallback == 1 and H.log[#H.log].why:find(force, 1, true) == 1, force .. ": " .. tostring(H.log[#H.log].why))
    end
  end
end

function T.x2_hook_falls_back()
  for _, force in ipairs({ "error", "timeout", "illegal" }) do
    local H, mem, AD = hook_setup(force)
    H:frame()
    emit(mem, AD, hook.CMD.CHOOSEACTION)
    for _ = 1, 16 do H:frame() end
    assert(mem.read32(AD.funcs + 4) == AD.opponentRun | 1, force .. ": native controller")
    assert(mem.read32(AD.exec) & 2 ~= 0, force .. ": the command left pending for it")
    assert(H.stats.fallback == 1 and H.log[#H.log].kind == "fallback", force)
    assert(H.log[#H.log].why:find(force, 1, true) == 1, force .. ": the fault's own fallback, not " .. H.log[#H.log].why)
    mem.write32(AD.exec, 0)
    H:frame()
    assert(mem.read32(AD.funcs + 4) == AD.opponentRun | 1, force .. ": not parked again in that selection")
  end
  -- asked twice in one selection: the game refused the answer, native from there
  local H, mem, AD = hook_setup()
  H:frame()
  emit(mem, AD, hook.CMD.CHOOSEACTION)
  repeat H:frame() until mem.read32(AD.exec) & 2 == 0 or H.f > 20
  emit(mem, AD, hook.CMD.CHOOSEACTION); H:frame()
  assert(mem.read32(AD.funcs + 4) == AD.opponentRun | 1 and H.log[#H.log].why:find("again"))
  assert(H.chosen == nil, "the refused answer is not read back as ours: the native AI chose")
end

-- ---- the levers measured against the gate
local function with_tune(t, fn)
  local old = {}
  for k, v in pairs(t) do
    local tb, key = search, k
    if k:find("%.") then tb, key = search[k:match("^(%w+)%.")], k:match("%.([%w_]+)$") end
    old[k] = { tb, key, tb[key] }
    tb[key] = v
  end
  local ok, err = pcall(fn)
  for _, o in pairs(old) do o[1][o[2]] = o[3] end
  if not ok then error(err, 0) end
end

function T.x4_chip_weight_counts_the_damage_of_a_lost_race()
  -- slower, a foe that knocks out in one: Quick Attack (30 of 50) keeps a critical hit's sliver of a race, the slower 45 none
  local S = { us = side(30, 40, { cell(45), cell(30, { prio = 1 }) }), them = side(50, 90, { cell(40) }) }
  with_tune({ CHIP_W = 0 }, function()
    local r = search.rank_moves(S)
    assert(r[1].slot == 1, "the pure race: the priority sliver")
  end)
  with_tune({ CHIP_W = 0.3 }, function()
    local r = search.rank_moves(S)
    assert(r[1].slot == 0, "the chip counts: the big hit for the next mon")
    assert(r[1].value < 0.05, "the race value itself is unchanged (the thresholds read it)")
  end)
end

function T.x4_pair_turn_order()
  -- battler 1 is slow and a faster foe 0 knocks it out (it aims at one of ours: half the time at 1); battler 3 alone knocks foe 2
  -- out before it moves. Order-blind, both pile on foe 0 (battler 1's half is counted); order-aware, battler 3 takes foe 2
  local P = { ai = { [1] = pmon(1, 100, { { 60, 0 } }), [3] = pmon(3, 100, { { 60, 0 }, { 0, 130 } }) },
    foes = { [0] = pfoe(0, 100, { 200, 10 }), [2] = pfoe(2, 100, { 10, 60 }) } }
  P.ai[1].spe, P.ai[3].spe, P.foes[0].spe, P.foes[2].spe = 50, 80, 100, 40
  with_tune({ ["PAIR.ORDER"] = 0 }, function()
    local d = search.choose_pair(P)
    assert(d[3].slot == 0 and d[3].target == 0, "order-blind: focus on foe 0, " .. d[3].why)
  end)
  with_tune({ ["PAIR.ORDER"] = 1 }, function()
    local d = search.choose_pair(P)
    assert(d[3].slot == 1 and d[3].target == 2, "order-aware: foe 2 before it moves, " .. d[3].why)
    for _, x in pairs(P.ai) do x.spe = nil end
    d = search.choose_pair(P)
    assert(d[3].target == 0, "no speeds: order-blind")
  end)
end

function T.x4_team_replaces_in_doubles()
  local MON = hook.MON
  local function setup(force)
    local team, mem, AD = team_setup(force)
    -- party: 0 and 1 on the field (battlers 1 and 3), 2 and 3 on the bench
    for i = 0, 3 do
      local p = AD.enemyParty + i * MON.bytes
      mem.write16(p + MON.hp, 50); mem.write16(p + MON.maxhp, 50)
    end
    mem.write16(AD.partyIdx + 2, 0); mem.write16(AD.partyIdx + 6, 1)
    for _, b in ipairs({ 1, 3 }) do
      -- the bench as the search sees it: mon 3 walls both foes and hits hard, mon 2 is weak
      team.hooks[b].bench = function(H)
        local out = {}
        for _, x in ipairs({ { 2, 20, 60 }, { 3, 80, 10 } }) do
          if H:valid_pick(x[1]) then
            out[#out + 1] = { idx = x[1], hp = 50, maxhp = 50, spe = 60, moves = side(0, 0, { cell(x[2]) }).moves, incoming = { [0] = x[3], [1] = x[3] } }
          end
        end
        return out
      end
    end
    return team, mem, AD
  end
  local function faint_and_ask(team, mem, AD, b)
    mem.write16(AD.mons + b * 0x58 + 0x28, 0)
    team:frame() -- parked: the replacement is coming
    assert(mem.read32(AD.funcs + b * 4) == AD.dummy | 1, "battler " .. b .. " parked for its replacement")
    mem.write8(AD.bufA + b * 0x200, hook.CMD.CHOOSEPOKEMON)
    mem.write32(AD.exec, mem.read32(AD.exec) | (1 << b))
    team:frame()
    -- the pick's reads take this frame, its search the next ones: the command waits, pending, until it is whole
    for _ = 1, 10 do
      local h = team.hooks[b]
      if not h.rep_job or mem.read32(AD.exec) & (1 << b) == 0 then break end
      assert(mem.read32(AD.exec) & (1 << b) ~= 0, "pending while the pick runs")
      team:frame()
    end
  end
  with_tune({ DOUBLES_REPLACE = false }, function()
    local team, mem, AD = setup()
    mem.write16(AD.mons + 0x58 + 0x28, 0)
    team:frame()
    assert(mem.read32(AD.funcs + 4) == AD.opponentRun | 1, "off: the native AI replaces")
  end)
  with_tune({ DOUBLES_REPLACE = true }, function()
    local team, mem, AD = setup()
    faint_and_ask(team, mem, AD, 1)
    assert(mem.read32(AD.exec) & 2 == 0 and mem.read8(AD.bufB + 0x200) == hook.CMD.CHOSENMONRETURNVALUE, "answered")
    assert(mem.read8(AD.bufB + 0x200 + 1) == 3, "the wall: " .. mem.read8(AD.bufB + 0x200 + 1))
    -- both down in one turn: the partner does not get the mon battler 1 was just given
    faint_and_ask(team, mem, AD, 3)
    assert(mem.read8(AD.bufB + 3 * 0x200 + 1) == 2, "the other one: " .. mem.read8(AD.bufB + 3 * 0x200 + 1))
    -- read back: battler 1's mon came in
    mem.write16(AD.partyIdx + 2, 3); mem.write16(AD.mons + 0x58 + 0x28, 50)
    team:frame()
    assert(team.hooks[1].stats.rep_ok == 1 and team.claim[1] == nil, "read back, claim cleared")
    -- the last mon of a side: no CHOOSEPOKEMON comes, the battler is not parked
    team, mem, AD = setup()
    for i = 2, 3 do mem.write16(AD.enemyParty + i * MON.bytes + MON.hp, 0) end
    mem.write16(AD.mons + 0x58 + 0x28, 0)
    team:frame()
    assert(mem.read32(AD.funcs + 4) == AD.opponentRun | 1, "nothing left to send: not parked")
    -- the team's forced faults cover the replacement (the doubles rows)
    for _, force in ipairs({ "error", "timeout" }) do
      team, mem, AD = setup(force)
      faint_and_ask(team, mem, AD, 1)
      assert(mem.read32(AD.exec) & 2 ~= 0 and mem.read32(AD.funcs + 4) == AD.opponentRun | 1, force .. ": native, pending")
      assert(team.hooks[1].log[#team.hooks[1].log].why:find(force, 1, true) == 1, force)
    end
  end)
end

function T.x4_team_sends_only_its_own_trainers_pokemon()
  local MON, flags_at = hook.MON, require("data.symbols").addr.gBattleTypeFlags
  local team, mem, AD = team_setup()
  for i = 0, 5 do
    local p = AD.enemyParty + i * MON.bytes
    mem.write16(p + MON.hp, 50); mem.write16(p + MON.maxhp, 50)
  end
  mem.write16(AD.partyIdx + 2, 0); mem.write16(AD.partyIdx + 6, 3)
  local a, b = team.hooks[1], team.hooks[3]
  mem.write32(flags_at, 8 | 1) -- one trainer against the pair: both battlers share the party
  assert(a:valid_pick(4) and b:valid_pick(1), "one trainer: the whole party")
  local function halves(why)
    assert(a:valid_pick(2) and not a:valid_pick(4), why .. ": battler 1 keeps to slots 0-2")
    assert(b:valid_pick(4) and not b:valid_pick(1), why .. ": battler 3 keeps to slots 3-5")
    for i = 1, 2 do mem.write16(AD.enemyParty + i * MON.bytes + MON.hp, 0) end
    assert(not a:has_pick() and b:has_pick(), why .. ": nothing left of one trainer's own")
    for i = 1, 2 do mem.write16(AD.enemyParty + i * MON.bytes + MON.hp, 50) end
  end
  mem.write32(flags_at, 8 | 1 | 32768)
  halves("two opponents")
  mem.write32(flags_at, 0x80016F) -- as read in a real Emerald pair battle: the two-opponents bit is gone by then
  halves("the pair battle")
  for _, h in pairs(team.hooks) do h.AD.twoFoes = nil end -- FireRed/LeafGreen: no such bit
  mem.write32(flags_at, 8 | 1 | 2 | 64)
  -- the game's own rule there: battler 1 has slots 3-5 and battler 3 slots 0-2, whatever each has on the field (FireRed leads
  -- battler 1 with slot 3; Radical Red leads it with slot 0, the other trainer's)
  for _, leads in ipairs({ { 3, 0 }, { 0, 3 } }) do
    mem.write16(AD.partyIdx + 2, leads[1]); mem.write16(AD.partyIdx + 6, leads[2])
    local why = "multi battle, battler 1 leading slot " .. leads[1]
    assert(a:valid_pick(4) and not a:valid_pick(1), why .. ": battler 1 keeps to slots 3-5")
    assert(b:valid_pick(1) and not b:valid_pick(4), why .. ": battler 3 keeps to slots 0-2")
    for i = 4, 5 do mem.write16(AD.enemyParty + i * MON.bytes + MON.hp, 0) end
    assert(not a:has_pick() and b:has_pick(), why .. ": nothing left of battler 1's trainer")
    for i = 4, 5 do mem.write16(AD.enemyParty + i * MON.bytes + MON.hp, 50) end
  end
end

function T.x2_hook_validates()
  local H, mem, AD = hook_setup()
  local ok = H:legal_moves()
  assert(ok[0] and ok[1] and not ok[2], "an empty slot")
  mem.write8(AD.mons + 0x58 + 0x24, 0)
  assert(not H:legal_moves()[0], "no PP")
  mem.write16(AD.disable + 0x1C + 6, 2)
  ok = H:legal_moves()
  assert(not ok[0] and ok[1], "encored")
  assert(H:can_switch())
  mem.write32(AD.mons + 0x58 + 0x50, 1 << 26)
  assert(not H:can_switch(), "Mean Look")
  assert(not H:validate({ kind = "move", slot = 4 }) and not H:validate({ kind = "switch", idx = 1 }))
  assert(not H:valid_pick(6))
  -- the engine's own refusals (pret TrySetCantSelectMoveBattleScript): Imprison and Taunt
  H, mem, AD = hook_setup()
  mem.write32(AD.statuses3, 1 << 13) -- the foe (battler 0) used Imprison, and knows moves 1 and 2
  ok = H:legal_moves()
  assert(not ok[0] and not ok[1], "imprisoned")
  H, mem, AD = hook_setup()
  mem.write8(require("data.symbols").addr.gBattleMoves + 2 * 12 + 1, 0) -- move 2 is a status move
  mem.write8(AD.disable + 0x1C + 0x13, 3)
  ok = H:legal_moves()
  assert(ok[0] and not ok[1], "taunted: no status move")
end

-- ---- the bpee "stall" (trainer 798) is a PP-stall battle, not a hook loop.
-- Rest cycles and Double Team at +6 run every PP out; then the game's Struggle. The hook must hand those turns to the native
-- AI, the command left pending for it, and never answer a slot the game would refuse.
function T.t6_pp_stall_turns_are_the_native_ais()
  -- the search: Double Team at +6 and Rest at full HP are useless; with every PP gone nothing is left to plan
  local dt = status_move(16, { move = 104 })
  local us = side(100, 50, { cell(30), dt }, { stages = {}, types = { 0, 0 } })
  us.eva_stage = 12
  local _, why = search.effect({ us = us, them = side(100, 50, { cell(20) }, { types = { 0, 0 } }) }, dt)
  assert(why == "useless", "Double Team at +6: " .. tostring(why))
  _, why = search.effect({ us = side(100, 50, {}), them = side(100, 50, {}) }, status_move(search.FX.REST))
  assert(why == "useless", "Rest at full HP: " .. tostring(why))
  local spent = side(100, 50, { cell(30, { legal = false }), cell(20, { legal = false }), status_move(16, { move = 104 }) },
    { stages = {}, types = { 0, 0 } })
  spent.moves[2].legal = false
  spent.eva_stage = 12
  local d, w = search.choose({ us = spent, them = side(100, 50, { cell(20) }, { types = { 0, 0 } }) })
  assert(d == nil and w == "no damaging move", "no PP anywhere: the native AI's, not " .. tostring(d and d.kind) .. " " .. tostring(w))
  -- the hook: battler 1 with no PP in either slot falls back once, the command pending, the native controller in place
  local H, mem, AD = hook_setup()
  for s = 0, 1 do mem.write8(AD.mons + 0x58 + 0x24 + s, 0) end
  assert(not H:legal_moves()[0] and not H:legal_moves()[1], "no slot selectable")
  H:frame()
  emit(mem, AD, hook.CMD.CHOOSEACTION)
  for _ = 1, 16 do H:frame() end
  assert(mem.read32(AD.funcs + 4) == AD.opponentRun | 1, "native controller")
  assert(mem.read32(AD.exec) & 2 ~= 0, "the command left pending for it")
  assert(H.stats.fallback == 1 and H.stats.answered == 0, "one fallback, nothing answered")
  assert(H.log[#H.log].why == "search: no damaging move", "the search's own reason, not " .. tostring(H.log[#H.log].why))
end

-- ---- the search spread over frames
local function deep(x, seen)
  if type(x) ~= "table" then return x end
  seen = seen or {}
  if seen[x] then return seen[x] end
  local y = {}
  seen[x] = y
  for k, v in pairs(x) do y[deep(k, seen)] = deep(v, seen) end
  return y
end
local function same(a, b, path)
  path = path or "result"
  if type(a) ~= type(b) then return false, path .. ": " .. type(a) .. " vs " .. type(b) end
  if type(a) ~= "table" then
    if a == b or (type(a) == "number" and a ~= a and b ~= b) then return true end
    return false, path .. ": " .. tostring(a) .. " vs " .. tostring(b)
  end
  for k, v in pairs(a) do local ok, why = same(v, b[k], path .. "." .. tostring(k)); if not ok then return false, why end end
  for k in pairs(b) do if a[k] == nil then return false, path .. "." .. tostring(k) .. " only in one" end end
  return true
end

local function f1_singles(hp)
  local us = side(hp, 80, { cell(22, { acc = 85 }), cell(18), cell(12, { prio = 1 }), status_move(search.FX.TOXIC, { acc = 90, type = 3 }) },
    { maxhp = hp + 40, stages = {}, types = { 0, 0 } })
  local them = side(hp + 20, 70, { cell(15), cell(21, { acc = 80 }), cell(11), cell(19) }, { stages = {}, types = { 0, 0 } })
  local bench = {}
  for i = 1, 5 do
    bench[i] = { idx = i, hp = hp, maxhp = hp, spe = 60 + i, status1 = 0, moves = side(1, 1, { cell(15 + i), cell(20 - i), cell(10), cell(9) }).moves,
      incoming = { [0] = 14, [1] = 20, [2] = 10, [3] = 17 } }
  end
  return { us = us, them = them, bench = bench, items = { { slot = 0, id = search.ITEM.HYPER_POTION } } }
end
local function f1_pair(hp)
  local P = { ai = {}, foes = {} }
  for _, b in ipairs({ 1, 3 }) do
    -- a single-target move, a less accurate harder one, a spread move that grazes the partner, Protect
    local a = pmon(b, hp, { { 40 + b, 45 }, { 55, 60 }, { 35, 40, { target = search.TARGET.FOES_AND_ALLY, ally = 8 } }, { 0, 0, { effect = search.FX.PROTECT } } })
    a.moves[1].acc, a.vs[0][1].acc, a.vs[2][1].acc = 75, 75, 75
    a.spe = 60 + b
    P.ai[b] = a
  end
  P.ai[3].moves[3].effect = search.FX.HELPING_HAND
  for _, f in ipairs({ 0, 2 }) do
    P.foes[f] = pfoe(f, hp, { 45, 50 })
    P.foes[f].vs[1][1], P.foes[f].vs[3][1] = cell(60, { acc = 80 }), cell(60, { acc = 80 })
    P.foes[f].spe = 65 + f
  end
  return P
end

-- every decision the aiplus tests make, and the heavier ones above, taken in one go and spread over frames (one slice at every
-- yield point, and at the default size): the same choice, the same values and reasons
function T.f1_spread_search_decides_the_same()
  local fns = { "choose", "choose_pair", "replacement", "rank_moves" }
  local orig, seen = {}, { n = 0 }
  for _, k in ipairs(fns) do orig[k] = search[k] end
  local function check(k, args)
    local one = table.pack(orig[k](table.unpack(deep(args), 1, args.n)))
    for _, size in ipairs({ 1, search.SLICE, 1e12 }) do
      local old = search.SLICE
      search.SLICE = size
      local job = search.spread(orig[k], table.unpack(deep(args), 1, args.n))
      local ok, r = pcall(function() return table.pack(search.finish(job)) end)
      search.SLICE = old
      assert(ok, k .. ": " .. tostring(r))
      local eq, why = same(one, r)
      assert(eq, k .. " at slice " .. size .. ": " .. tostring(why))
      if size == 1 then seen.slices = math.max(seen.slices or 0, job.slices) end
    end
    seen.n = seen.n + 1
    return table.unpack(one, 1, one.n)
  end
  for _, k in ipairs(fns) do search[k] = function(...) return check(k, table.pack(...)) end end
  local ok, err = pcall(function()
    -- the other aiplus tests, their decisions checked as they make them
    local keys = {}
    for k in pairs(T) do if not k:find("^f1_") then keys[#keys + 1] = k end end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local ok2, e2 = pcall(T[k])
      if not ok2 then error("nested " .. k .. ": " .. tostring(e2), 0) end
    end
    for _, hp in ipairs({ 40, 120, 300 }) do
      search.choose(f1_singles(hp))
      search.replacement(f1_singles(hp))
      search.choose_pair(f1_pair(hp))
      local P = f1_pair(hp)
      P.foes[2] = nil
      search.choose_pair(P)
    end
  end)
  for _, k in ipairs(fns) do search[k] = orig[k] end
  if not ok then error(err, 0) end
  assert(seen.n >= 60, "decisions compared: " .. seen.n)
  assert(seen.slices > 10, "the heavy positions really were cut in many slices: " .. seen.slices)
end

-- the cost is counted, not timed: the same slices on every run; a slice is bounded by M.SLICE units
function T.f1_slices_are_counted_work()
  local function run()
    local job = search.spread(search.choose, f1_singles(300))
    search.finish(job)
    return job.slices
  end
  local a, b = run(), run()
  assert(a == b and a > 1, "deterministic: " .. a .. " " .. b)
  local old = search.SLICE
  search.SLICE = old * 2
  local c = run()
  search.SLICE = old
  assert(c < a, "a bigger slice, fewer of them: " .. c .. " " .. a)
  -- outside a spread search nothing suspends (the one-frame search, the native tests)
  assert(search.choose(f1_singles(300)), "no coroutine: one go")
end

-- the singles hook: the command stays pending, the battler parked, until the whole decision is done; then the same answer
function T.f1_hook_waits_for_the_whole_decision()
  local function answer(size)
    local old = search.SLICE
    search.SLICE = size
    local H, mem, AD = hook_setup()
    H.timeout = 1000
    H:frame()
    emit(mem, AD, hook.CMD.CHOOSEACTION)
    local frames = 1
    while mem.read32(AD.exec) & 2 ~= 0 and frames < 500 do
      assert(H.plan == nil or frames >= 2, "no plan before the oracle")
      if H.job then
        assert(H.plan == nil, "a half-finished decision is never the plan")
        assert(mem.read32(AD.funcs + 4) == AD.dummy | 1, "parked while it runs")
      end
      H:frame()
      frames = frames + 1
    end
    search.SLICE = old
    assert(mem.read32(AD.exec) & 2 == 0, "answered")
    emit(mem, AD, hook.CMD.CHOOSEMOVE)
    H:frame()
    return mem.read8(AD.bufB + 0x200 + 2), frames, H
  end
  local slot1, f1 = answer(1e12)
  local slot2, f2, H = answer(1)
  assert(slot1 == slot2, "the same move: " .. slot1 .. " " .. slot2)
  assert(f2 > f1 + 3, "spread over more frames: " .. f1 .. " " .. f2)
  assert(H.stats.slice.n >= f2 - 3 and H.stats.slice.most > 3 and #H.stats.ms == 1, "its slices counted")
  -- too slow for the timeout: the native AI chooses, the command left pending for it
  local old = search.SLICE
  search.SLICE = 1
  local H2, mem, AD = hook_setup()
  H2:frame()
  emit(mem, AD, hook.CMD.CHOOSEACTION)
  for _ = 1, 16 do H2:frame() end
  search.SLICE = old
  assert(H2.log[#H2.log].kind == "fallback" and H2.log[#H2.log].why == "timeout", tostring(H2.log[#H2.log].why))
  assert(mem.read32(AD.exec) & 2 ~= 0 and mem.read32(AD.funcs + 4) == AD.opponentRun | 1, "native, pending")
end

-- the doubles team: neither battler answers before the joint plan is whole; the same answers as in one go
function T.f1_team_waits_for_the_whole_plan()
  local function play(size)
    local old = search.SLICE
    search.SLICE = size
    local team, mem, AD = team_setup()
    for _, h in pairs(team.hooks) do h.timeout = 1000 end
    mem.write32(AD.mainFunc, AD.turnSel | 1)
    team:frame()
    for _, b in ipairs({ 1, 3 }) do mem.write8(AD.bufA + b * 0x200, hook.CMD.CHOOSEACTION) end
    mem.write32(AD.exec, 0xA)
    local frames = 1
    while mem.read32(AD.exec) & 0xA ~= 0 and frames < 500 do
      if not team.plans then assert(mem.read32(AD.exec) & 0xA == 0xA, "nobody answers before the plan is whole") end
      team:frame()
      frames = frames + 1
    end
    search.SLICE = old
    assert(mem.read32(AD.exec) & 0xA == 0, "both answered")
    for _, b in ipairs({ 1, 3 }) do mem.write8(AD.bufA + b * 0x200, hook.CMD.CHOOSEMOVE) end
    mem.write32(AD.exec, 0xA)
    team:frame()
    local out = {}
    for _, b in ipairs({ 1, 3 }) do out[#out + 1] = mem.read8(AD.bufB + b * 0x200 + 2) .. ">" .. mem.read8(AD.bufB + b * 0x200 + 3) end
    return table.concat(out, " "), frames, team
  end
  local a, fa = play(1e12)
  local b, fb, team = play(1)
  assert(a == b, "the same joint pick: " .. a .. " / " .. b)
  assert(fb > fa + 3 and team.stats.slice.most > 3, "spread: " .. fa .. " " .. fb)
  assert(team.stats.plan_frames[1] == fb - 1 or team.stats.plan_frames[1] <= fb, "plan frames counted")
  assert(hook.TIMEOUT_DOUBLES == 40 and hook.TIMEOUT == 30, "the timeouts leave room for the slices")
end

-- the doubles replacement too: the command pending until the pick is whole, the same pick
function T.f1_replacement_waits_for_the_whole_pick()
  local old = search.SLICE
  local team, mem, AD = team_setup()
  local MON = hook.MON
  for i = 0, 3 do
    local p = AD.enemyParty + i * MON.bytes
    mem.write16(p + MON.hp, 50); mem.write16(p + MON.maxhp, 50)
  end
  mem.write16(AD.partyIdx + 2, 0); mem.write16(AD.partyIdx + 6, 1)
  team.hooks[1].bench = function(H)
    local out = {}
    for _, x in ipairs({ { 2, 20, 60 }, { 3, 80, 10 } }) do
      out[#out + 1] = { idx = x[1], hp = 50, maxhp = 50, spe = 60, moves = side(0, 0, { cell(x[2]) }).moves, incoming = { [0] = x[3], [1] = x[3] } }
    end
    return out
  end
  local function ask(timeout)
    team.hooks[1].timeout = timeout
    search.SLICE = 1
    mem.write16(AD.mons + 0x58 + 0x28, 0)
    team:frame()
    mem.write8(AD.bufA + 0x200, hook.CMD.CHOOSEPOKEMON)
    mem.write32(AD.exec, 2)
    local frames = 0
    while mem.read32(AD.exec) & 2 ~= 0 and frames < 500 do
      if team.hooks[1].rep_job then assert(mem.read32(AD.funcs + 4) == AD.dummy | 1, "parked while the pick runs") end
      team:frame()
      frames = frames + 1
      if team.hooks[1].native_rep then break end
    end
    search.SLICE = old
    return frames
  end
  local frames = ask(1000)
  assert(frames > 3 and mem.read32(AD.exec) & 2 == 0, "answered after " .. frames .. " frames")
  assert(mem.read8(AD.bufB + 0x200 + 1) == 3, "the same pick: " .. mem.read8(AD.bufB + 0x200 + 1))
  -- slower than the timeout: native, the command left pending for it
  team, mem, AD = team_setup()
  for i = 0, 3 do
    local p = AD.enemyParty + i * MON.bytes
    mem.write16(p + MON.hp, 50); mem.write16(p + MON.maxhp, 50)
  end
  mem.write16(AD.partyIdx + 2, 0); mem.write16(AD.partyIdx + 6, 1)
  team.hooks[1].bench = function() return {
    { idx = 2, hp = 50, maxhp = 50, spe = 60, moves = side(0, 0, { cell(20) }).moves, incoming = { [0] = 60, [1] = 60 } },
    { idx = 3, hp = 50, maxhp = 50, spe = 60, moves = side(0, 0, { cell(80) }).moves, incoming = { [0] = 10, [1] = 10 } } } end
  ask(2)
  local h = team.hooks[1]
  assert(h.log[#h.log].kind == "fallback" and h.log[#h.log].why == "timeout", tostring(h.log[#h.log].why))
  assert(mem.read32(AD.exec) & 2 ~= 0 and mem.read32(AD.funcs + 4) == AD.opponentRun | 1, "native, pending")
end


-- ---- the search profiles and the upgrades behind them
function T.t4a_profiles_resolve_and_base_is_the_module()
  assert(search.profile(nil) == search.PROFILES.base and search.profile("") == search.PROFILES.base, "nil and empty: base")
  assert(next(search.PROFILES.base) == nil, "base overrides nothing")
  assert(search.profile("plus") == search.PROFILES.plus and search.PROFILES.plus.U2 and not search.PROFILES.plus.U5, "plus: the upgrades kept")
  local p = search.profile("U1+U5")
  assert(p.U1 and p.U5 and p.KMAX == 9 and search.profile("U1+U5") == p, "joined upgrades, cached")
  assert(not pcall(search.profile, "U9"), "an unknown name is an error")
  assert(search.K("KMAX") == search.KMAX, "outside a job: the module's constant")
  assert(search.with("U5", function() return search.K("KMAX") end) == 9 and search.K("KMAX") == search.KMAX, "with() puts it back")
  -- a job runs under its own profile, and the one before is back after each slice
  local job = search.spread(function() return search.K("KMAX"), search.K("U1") end)
  job.prof = search.profile("U1+U5")
  local k, u = search.finish(job)
  assert(k == 9 and u == true and search.P == search.PROFILES.base, "job.prof in M.P for its slices only")
end

function T.t4a_u1_haze_undoes_their_raises()
  local us = side(100, 50, { cell(10), status_move(25) })
  local boosted = side(100, 50, { cell(30) }, { stages = { atk = 10, def = 6, spe = 6, spa = 6, spd = 6 } })
  local _, why = search.effect({ us = us, them = boosted }, status_move(25))
  assert(why == "unmodelled", "base: Haze is the native AI's")
  search.with("U1", function()
    local u2, t2 = search.effect({ us = us, them = boosted }, status_move(25))
    assert(u2 and t2.stages.atk == 6 and near(t2.mul.phys, 1 / 3), "+4 attack undone: its damage back to a third")
    local _, w = search.effect({ us = us, them = side(100, 50, { cell(30) }) }, status_move(25))
    assert(w == "useless", "nothing to undo")
  end)
end

function T.t4a_u1_protect_lets_the_poison_run()
  -- the foe is badly poisoned and would knock us out first; a blocked turn takes its HP down before the race
  local us = side(60, 40, { cell(10), status_move(111) })
  local them = side(100, 60, { cell(40) }, { maxhp = 160, status1 = search.STATUS_TOXIC | 0x300 })
  local S = { us = us, them = them }
  local r = search.rank_moves(S)
  for _, m in ipairs(r) do assert(not m.protect, "base: no Protect line") end
  search.with("U1", function()
    local v = search.protect_line(S, 0)
    assert(v and v > search.line(S, 0, us, them), "a blocked turn under toxic beats trading hits: " .. tostring(v))
    us.protected_last = true
    assert(search.protect_line(S, 0) == nil, "never twice in a row")
    us.protected_last = nil
    them.status1 = 0
    assert(search.protect_line(S, 0) == nil, "no residual on their side: nothing to wait for")
  end)
end

function T.t4a_u1_no_damaging_move_switches_out()
  local us = side(100, 50, { status_move(2) })
  local them = side(100, 50, { cell(40) })
  local S = { us = us, them = them, bench = {
    { idx = 2, hp = 100, maxhp = 100, spe = 60, moves = side(0, 0, { cell(60) }).moves, incoming = { [0] = 20 } },
    { idx = 3, hp = 200, maxhp = 200, spe = 10, moves = side(0, 0, { status_move(2) }).moves, incoming = { [0] = 5 } } } }
  local d, why = search.choose(S)
  assert(d == nil and why == "no damaging move", "base: the native AI's")
  search.with("U1", function()
    d = search.choose(S)
    assert(d and d.kind == "switch" and d.idx == 2, "a switch into the mon with a damaging move")
    S.just_switched = true
    assert(search.choose(S) == nil, "not right after a switch")
  end)
end


function T.t4a_u3_weather_and_leftovers_in_the_residual()
  local TY = search.TYPE
  local x = side(100, 50, {}, { maxhp = 160, types = { 0, 0 }, weather = search.WEATHER_SAND })
  assert(search.residual(x, 1) == 0, "base: no weather in the model")
  search.with("U3", function()
    assert(search.residual(x, 1) == 10, "sandstorm: 1/16")
    x.types = { TY.STEEL, TY.STEEL }
    assert(search.residual(x, 1) == 0, "Steel takes no sand")
    x.weather, x.item = search.WEATHER_HAIL, search.ITEM_LEFTOVERS
    assert(search.residual(x, 1) == 0, "hail 1/16, Leftovers back 1/16")
    x.weather = 0
    assert(search.residual(x, 1) == -10, "Leftovers alone: a heal")
    -- a heal keeps a side up longer than the same hits without it
    local hit = search.hit(30, 1, 0)
    local with = search.ko_seq(100, function() return hit end)
    assert(with[4] and with[4] > 0.9, "4 hits of 25..30 take 100 HP")
  end)
end


function T.t4a_u2_mixes_the_mean_reply_in()
  assert(search.reply_mix(0.2, 1.0, 2) == 0.2, "base: the worst reply")
  search.with("U2", function()
    assert(near(search.reply_mix(0.2, 1.0, 2), 0.35), "half the worst, half the mean")
    assert(search.reply_mix(0.2, 0.2, 1) == 0.2, "one reply: itself")
  end)
end

-- ---- experiments on Extreme's search (every switch off by default)
function T.x1_ko_seq_tracks_the_hp_left()
  local hit = search.hit(30, 1, 0) -- 25..30 a turn
  local plain = search.ko_seq(100, function() return hit end)
  local k = search.ko_seq(100, function() return hit end, true)
  for t = 1, search.KMAX do assert(k[t] == plain[t], "tracking changes no turn's chance") end
  assert(plain.rem == nil and k.rem[0] == 100, "rem only when asked")
  assert(k.rem[1] >= 70 and k.rem[1] <= 75, "one hit of 25..30 leaves 70..75: " .. k.rem[1])
  assert(near(k.rem[search.KMAX], 0), "four hits always knock out: nothing left after")
end

function T.x1_material_is_the_share_we_keep_less_theirs()
  local one = search.ko_seq(10, function() return search.hit(60, 1, 0) end, true)
  local never = search.ko_seq(100, function() return search.hit(0, 0, 0) end, true)
  -- we knock them out on turn 1 and nothing touches us: we keep all of our 100
  assert(near(search.material(one, never, 1, 1, 100, 10), 1), "a clean win keeps everything")
  -- they knock us out on turn 1 first and we never hurt them: they keep all of theirs
  assert(near(search.material(never, one, 0, 0, 10, 100), -1), "a clean loss: they keep everything")
end

function T.x1_xm_weighs_the_material_in_the_score()
  -- both moves lose the race (we hit first, then they knock us out on turn 1); the harder one leaves them less
  local S = { us = side(10, 95, { cell(20), cell(40) }, { maxhp = 100 }), them = side(100, 90, { cell(60) }) }
  search.with("legacy", function()
    local r = search.rank_moves(S)
    assert(near(r[1].score, r[1].value) and near(r[1].value, 0), "legacy: the pure race")
  end)
  search.with("XM50", function()
    local r = search.rank_moves(S)
    assert(r[1].slot == 1 and r[1].score < 0 and r[1].score > r[2].score, "XM: the line that leaves them less scores higher")
    assert(near(r[1].value, 0), "the value stays the race (the thresholds read it)")
  end)
end

function T.x1_xs_weighs_a_hits_own_effect()
  -- Icy Wind (speed down, 100 %) against a slightly faster foe: a little less damage, but we move first from turn 2
  local S = { us = side(100, 50, { cell(30), cell(26, { effect = 70, chance = 100 }) }), them = side(100, 55, { cell(30) }) }
  search.with("legacy", function() assert(search.rank_moves(S)[1].slot == 0, "legacy: the harder hit") end)
  search.with("XS", function() assert(search.rank_moves(S)[1].slot == 1, "XS: the speed drop wins the race") end)
  -- Shield Dust blocks it; no chance byte, no effect
  S.them.ability = search.AB.SHIELD_DUST
  search.with("XS", function() assert(search.rank_moves(S)[1].slot == 0, "Shield Dust: no effect") end)
  S.them.ability = nil
  S.us.moves[1].chance = 0
  search.with("XS", function() assert(search.rank_moves(S)[1].slot == 0, "chance 0: no effect") end)
  -- Overheat lowers the user's Sp. Atk every hit, whatever its chance byte
  local u2 = search.secondary({ us = side(100, 60, { cell(45, { effect = 204 }) }, { stages = {} }), them = side(150, 55, { cell(20) }) },
    { effect = 204, acc = 100 })
  assert(u2 and u2.stages.spa == 4 and near(u2.mul.spec, 0.5), "Overheat: -2 Sp. Atk, sure")
end

function T.x1_xp_predicts_their_reply_from_their_seat()
  -- their sleep move beats their weak hit by their own model: XP weighs our lines against it, and prices the line lower than minimax
  local S = { us = side(100, 50, { cell(30), cell(45, { acc = 70 }) }, { stages = {}, types = { 0, 0 } }),
    them = side(120, 60, { cell(25), status_move(search.FX.SLEEP, { acc = 75 }) }, { stages = {}, types = { 0, 0 } }) }
  search.with("XP100", function()
    local pr = search.predict(S)
    assert(pr and pr.status and pr.slot == 1, "their sleep move predicted")
  end)
  local legacy = search.with("legacy", function() return search.rank_moves(S)[1].score end)
  local xp = search.with("XP100", function() return search.rank_moves(S)[1].score end)
  assert(xp < legacy, "against the sleep they would play, not only their hits")
end

function T.t4a_u4_the_no_hit_battler_joins_with_helping_hand()
  local FX = search.FX
  local P = { ai = { [1] = pmon(1, 100, { { 0, 0, { effect = FX.HELPING_HAND, target = search.TARGET.USER } } }), [3] = pmon(3, 100, { { 80, 20 } }) },
    foes = { [0] = pfoe(0, 110, { 10, 10 }), [2] = pfoe(2, 200, { 10, 10 }) } }
  local d = search.choose_pair(P)
  assert(d[1].kind == "native", "base: the native AI's")
  search.with("U4", function()
    d = search.choose_pair(P)
    assert(d[1].kind == "move" and d[1].slot == 0 and d[3].target == 0, "Helping Hand into the partner's knock-out")
    P.ai[1] = pmon(1, 100, { { 0, 0, { effect = 28 } } })
    d = search.choose_pair(P)
    assert(d[1].kind == "native", "nothing to plan with: still native")
  end)
end

return T
