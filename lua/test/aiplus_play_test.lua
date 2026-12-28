-- SPDX-License-Identifier: GPL-3.0-or-later

-- Extreme+ in play. The rule that says when it plays (lib/rules.lua pair_level and
-- extreme_plus), the gate that decides per battle (lib/aiplus_play.lua wanted), the driver that runs the team a frame at a time and
-- lets go of it, the call from Coop:on_frame, and the records that must keep it off: every game without the oracle.
local rules = require("lib.rules")
local play = require("lib.aiplus_play")
local F = require("test.fake")
local T = {}

local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
local DATA = here .. "/../data/"

local function r(t) return rules.merge(t or {}) end

-- ---- the rule
function T.the_switch_is_on_by_default_and_a_shared_rule()
  assert(rules.defaults.ai_plus == true)
  assert(rules.is_shared("ai_plus"), "the host's choice reaches the pair")
  assert(r().ai_plus == true and r().ai_level == "original")
end

function T.pair_level_follows_the_level_or_names_its_own()
  assert(rules.pair_level(r()) == "original")
  assert(rules.pair_level(r({ ai_level = "hard" })) == "hard")
  assert(rules.pair_level(r({ ai_level = "extreme" })) == "extreme")
  assert(rules.pair_level(r({ ai_level = "easy", ai_pair = "extreme" })) == "extreme", "one level for all pair battles")
  assert(rules.pair_level(r({ ai_level = "extreme", ai_pair = "hard" })) == "hard")
  assert(rules.pair_level(r({ ai_level = "extreme", ai_pair = "level" })) == "extreme")
  assert(rules.pair_level(r({ ai_level = "extreme", trainer_ai = "smart" })) == nil, "the old trainer_ai wins while it is not original")
end

function T.extreme_plus_needs_the_switch_the_level_and_a_capable_game()
  local ex = r({ ai_level = "extreme" })
  assert(rules.extreme_plus(ex, true), "Extreme with the switch on, on a game that has it")
  assert(not rules.extreme_plus(ex, false), "a game without the oracle never")
  assert(not rules.extreme_plus(ex, nil))
  assert(not rules.extreme_plus(r({ ai_level = "extreme", ai_plus = false }), true), "the switch off: Extreme plays as Hard")
  for _, lvl in ipairs({ "very_easy", "easy", "original", "hard" }) do
    assert(not rules.extreme_plus(r({ ai_level = lvl }), true), lvl)
  end
  -- Custom's categories never reach Extreme+: only the Extreme level itself does
  assert(not rules.extreme_plus(r({ ai_level = "custom", ai_cat_gym = "extreme", ai_cat_leader = "extreme", ai_cat_rival = "extreme",
    ai_cat_route = "extreme", ai_cat_evil = "extreme", ai_cat_elite = "extreme", ai_cat_post = "extreme" }), true))
  -- the pair level can lower it, or raise a lower level to it only together with Extreme itself
  assert(not rules.extreme_plus(r({ ai_level = "extreme", ai_pair = "hard" }), true))
  assert(not rules.extreme_plus(r({ ai_level = "hard", ai_pair = "extreme" }), true))
  assert(not rules.extreme_plus(r({ ai_level = "extreme", trainer_ai = "smart" }), true), "the legacy trainer_ai is never Extreme")
end

-- ---- the gate of a battle
local EX = r({ ai_level = "extreme" })

function T.a_pair_battle_against_trainers_on_the_master_wants_it()
  assert(play.wanted(EX, { id = 0 }, true))
end

function T.wild_duel_slave_and_incapable_games_never_want_it()
  assert(not play.wanted(EX, { id = 0, wild = true }, true), "no AI to improve in a wild pair battle")
  assert(not play.wanted(EX, { id = 0, duel = true }, true), "the Final Duel is two players")
  assert(not play.wanted(EX, { id = 1 }, true), "the slave only draws what the master's engine sends")
  assert(not play.wanted(EX, { id = 0 }, false), "a hack or a variant without the oracle")
  assert(not play.wanted(EX, { id = 0 }))
  assert(not play.wanted(nil, { id = 0 }, true) and not play.wanted(EX, nil, true))
  assert(not play.wanted(r({ ai_level = "hard" }), { id = 0 }, true))
  assert(not play.wanted(r({ ai_level = "extreme", ai_plus = false }), { id = 0 }, true))
end

-- ---- the driver, over a fake team
local function fake_factory(log)
  return function()
    local t = { frames = 0, released = 0 }
    log[#log + 1] = t
    function t:frame() self.frames = self.frames + 1; if self.boom and self.frames >= self.boom then error("boom") end end
    function t:release() self.released = self.released + 1 end
    return t
  end
end

function T.the_driver_runs_the_team_each_frame_and_lets_go_when_the_battle_ends()
  local made = {}
  local p = play.new({ mem = {}, team = fake_factory(made) })
  assert(not p:active())
  p:frame(false)
  assert(#made == 0, "nothing starts without a reason")
  for _ = 1, 5 do p:frame(true) end
  assert(#made == 1 and made[1].frames == 5 and p:active() and p.battles == 1 and p.frames == 5)
  p:frame(false)
  assert(made[1].released == 1 and not p:active(), "both AI battlers go back to the game's controller")
  p:frame(false)
  assert(made[1].released == 1, "released once")
  for _ = 1, 3 do p:frame(true) end
  assert(#made == 2 and made[2].frames == 3 and p.battles == 2, "the next battle starts a fresh team")
end

function T.an_error_releases_the_team_and_leaves_it_off_for_that_battle()
  local made, said = {}, {}
  local p = play.new({ mem = {}, team = function(m)
    local t = fake_factory(made)(m)
    t.boom = 2
    return t
  end, log = function(s) said[#said + 1] = s end })
  p:frame(true); p:frame(true)
  assert(made[1].released == 1 and not p:active() and p.errors == 1, "the failing frame hands the battlers back")
  for _ = 1, 4 do p:frame(true) end
  assert(#made == 1, "no second try in the same battle")
  local text = table.concat(said, "\n")
  assert(text:find("boom", 1, true), "the log keeps the reason")
  p:frame(false)
  p:frame(true)
  assert(#made == 2, "a new battle gets a clean start")
end

function T.a_factory_that_fails_or_a_release_that_fails_never_reaches_the_game()
  local p = play.new({ mem = {}, team = function() error("no oracle here") end })
  for _ = 1, 3 do p:frame(true) end
  assert(p.errors == 1 and not p:active() and p.failed, "one failed start, then quiet")
  p:frame(false)
  assert(not p.failed, "off clears the mark")
  local q = play.new({ mem = {}, team = function()
    return { frame = function() end, release = function() error("release failed") end }
  end })
  q:frame(true); q:frame(false)
  assert(not q:active(), "a release that errors still forgets the team")
end

-- ---- Coop:on_frame calls it
local Coop = require("lib.coop")

local function coop_with(made)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local c = Coop.new(env)
  c.aiplus = play.new({ mem = env.mem, team = fake_factory(made), log = function() end })
  return c
end

function T.coop_drives_extreme_plus_only_in_a_pair_battle_it_wants()
  local made = {}
  local c = coop_with(made)
  local o = { id = 0 }
  c.pair = { state = "battle", o = o, active_rules = EX }
  c:_aiplus_tick(); c:_aiplus_tick()
  assert(#made == 1 and made[1].frames == 2, "a Extreme pair battle on the master")
  c.pair = { state = nil }
  c:_aiplus_tick()
  assert(made[1].released == 1, "the battle ended")
  -- a battle that does not want it: the hard level, singles (no pair battle at all), a slave, a wild pair battle, an aborting one
  for _, st in ipairs({
    { state = "battle", o = { id = 0 }, active_rules = r({ ai_level = "hard" }) },
    { state = "battle", o = { id = 1 }, active_rules = EX },
    { state = "battle", o = { id = 0, wild = true }, active_rules = EX },
    { state = "battle", o = { id = 0 }, active_rules = EX, aborting = "cancelled" },
    { state = nil },
  }) do
    local m = {}
    local d = coop_with(m)
    d.pair = st
    for _ = 1, 3 do d:_aiplus_tick() end
    assert(#m == 0, "no team for " .. tostring(st.state) .. "/" .. tostring(st.o and st.o.id))
  end
end

function T.coop_decides_once_per_battle_from_the_rules_it_began_with()
  local made = {}
  local c = coop_with(made)
  local ar = r({ ai_level = "extreme" })
  c.pair = { state = "battle", o = { id = 0 }, active_rules = ar }
  c:_aiplus_tick()
  ar.ai_plus = false
  c:_aiplus_tick()
  assert(#made == 1 and made[1].frames == 2)
  c.pair = { state = "battle", o = { id = 0 }, active_rules = ar } -- the next battle (a new `o`): decided again, now off
  c:_aiplus_tick()
  assert(made[1].released == 1 and #made == 1, "the second battle does not want it")
end

-- ---- Extreme+ in a SOLO single trainer battle
local syms = require("data.symbols")
local tune = require("lib.tune")
local SA, SK = syms.addr, syms.const

function T.s1_extreme_plus_solo_needs_the_switch_the_level_and_a_capable_game()
  local ex = r({ ai_level = "extreme" })
  assert(rules.extreme_plus_solo(ex, true), "Extreme with the switch on, on a game that has it")
  assert(not rules.extreme_plus_solo(ex, false) and not rules.extreme_plus_solo(ex, nil), "a game without the oracle never")
  assert(not rules.extreme_plus_solo(r({ ai_level = "extreme", ai_plus = false }), true), "the switch off: Extreme plays as Hard")
  for _, lvl in ipairs({ "very_easy", "easy", "original", "hard", "custom" }) do
    assert(not rules.extreme_plus_solo(r({ ai_level = lvl }), true), lvl)
  end
  assert(not rules.extreme_plus_solo(r({ ai_level = "extreme", trainer_ai = "smart" }), true), "the legacy trainer_ai is never Extreme")
  -- ai_pair is about the pair battles: it neither lowers nor raises a solo battle
  assert(rules.extreme_plus_solo(r({ ai_level = "extreme", ai_pair = "hard" }), true))
  assert(not rules.extreme_plus_solo(r({ ai_level = "hard", ai_pair = "extreme" }), true))
  -- the pair rule is untouched by the solo one
  assert(not rules.extreme_plus(r({ ai_level = "extreme", ai_pair = "hard" }), true))
end

function T.s1_wanted_solo_is_a_plain_single_trainer_battle_and_nothing_else()
  local ex = r({ ai_level = "extreme" })
  local TR = SK.BT_TRAINER
  assert(play.wanted_solo(ex, TR, SK, true))
  assert(play.wanted_solo(ex, TR | 4, SK, true), "the game's own value: TRAINER | IS_MASTER (12 in the bench arena)")
  assert(play.solo_single(12, SK) and play.solo_single(8, SK) and not play.solo_single(13, SK) and not play.solo_single(4, SK))
  assert(not play.wanted_solo(ex, TR, SK, false), "no oracle")
  assert(not play.wanted_solo(ex, TR, SK), "capable must be true")
  assert(not play.wanted_solo(ex, 0, SK, true), "a wild battle")
  for _, extra in ipairs({ SK.BT_DOUBLE, SK.BT_LINK, SK.BT_MULTI, SK.BT_BATTLE_TOWER, SK.BT_TWO_OPPONENTS, SK.BT_TOWER_LINK_MULTI, 0x80, 0x200 }) do
    assert(not play.wanted_solo(ex, TR | extra, SK, true), ("flags %x"):format(TR | extra))
    assert(not play.wanted_solo(ex, TR | 4 | extra, SK, true), ("flags %x"):format(TR | 4 | extra))
  end
  assert(not play.wanted_solo(r({ ai_level = "hard" }), TR, SK, true) and not play.wanted_solo(r({ ai_level = "original" }), TR, SK, true))
  assert(not play.wanted_solo(r({ ai_level = "extreme", ai_plus = false }), TR, SK, true))
  assert(not play.wanted_solo(nil, TR, SK, true) and not play.wanted_solo(ex, nil, SK, true) and not play.wanted_solo(ex, TR, nil, true))
  assert(not play.wanted_solo(ex, 8.5, SK, true), "a garbage flags word")
end

local function solo_coop(made, tbl)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local c = Coop.new(env)
  c.solo_factory = fake_factory(made)
  if tbl then
    c.knobs = tune.runner({ mem = env.mem, sym = syms, tbl = tbl, rom_write32 = function() end })
  end
  return c, env
end

local function set_battle(env, flags)
  env.mem.write8(SA.gMain + tune.GMAIN_INBATTLE, flags and tune.INBATTLE_BIT or 0)
  -- the game sets BATTLE_TYPE_IS_MASTER (4) on every battle that is not a link one: a solo single trainer battle reads 12 in play
  if flags then env.mem.write32(SA.gBattleTypeFlags, flags | 4) end
end

function T.s1_coop_plays_extreme_plus_in_a_solo_single_battle_and_lets_go()
  local made = {}
  local c, env = solo_coop(made)
  c.pair = { state = nil }
  env.mem.write8(SA.gMain + tune.GMAIN_INBATTLE, 0)
  c.pair.rules = nil
  c.pair.rules = r({ ai_level = "extreme" })
  c:_aiplus_solo_tick()
  assert(#made == 0, "no battle, no team")
  set_battle(env, SK.BT_TRAINER)
  for _ = 1, 3 do c:_aiplus_solo_tick() end
  assert(#made == 1 and made[1].frames == 3 and c.aiplus_solo:active(), "the single trainer battle of an Extreme run")
  set_battle(env, nil)
  c:_aiplus_solo_tick()
  assert(made[1].released == 1 and c.aiplus_solo == nil and c.aiplus_solo_want == nil, "the battle ended")
  -- the next battle is decided again, from the rules in force then
  c.pair.rules = r({ ai_level = "hard" })
  set_battle(env, SK.BT_TRAINER)
  for _ = 1, 3 do c:_aiplus_solo_tick() end
  assert(#made == 1, "Hard: no team")
end

function T.s1_coop_leaves_every_other_solo_battle_to_the_game()
  for _, case in ipairs({
    { "wild", 0 }, { "double", SK.BT_TRAINER | SK.BT_DOUBLE }, { "multi", SK.BT_TRAINER | SK.BT_MULTI | SK.BT_DOUBLE },
    { "frontier", SK.BT_TRAINER | SK.BT_BATTLE_TOWER }, { "link", SK.BT_TRAINER | SK.BT_LINK },
  }) do
    local made = {}
    local c, env = solo_coop(made)
    c.pair = { state = nil, rules = r({ ai_level = "extreme" }) }
    set_battle(env, case[2])
    for _ = 1, 3 do c:_aiplus_solo_tick() end
    assert(#made == 0 and c.aiplus_solo == nil, "no team for " .. case[1])
  end
  -- a pair battle is the pair tick's, even when the flags say trainer
  local made = {}
  local c, env = solo_coop(made)
  c.pair = { state = "battle", o = { id = 0 }, active_rules = EX, rules = EX }
  set_battle(env, SK.BT_TRAINER)
  for _ = 1, 3 do c:_aiplus_solo_tick() end
  assert(#made == 0, "a pair battle never starts the solo team")
  -- and a hack or another language has no oracle: not one memory read
  local d, env2 = solo_coop({})
  d.solo_capable = false
  d.pair = { state = nil, rules = EX }
  local reads = 0
  local real = env2.mem.read8
  env2.mem.read8 = function(a) reads = reads + 1; return real(a) end
  for _ = 1, 3 do d:_aiplus_solo_tick() end
  assert(reads == 0 and d.aiplus_solo == nil, "an incapable game returns at once")
end

function T.s1_the_real_solo_team_is_one_hook_on_battler_1_with_the_plus_profile()
  local env = F.rom_env()
  local t = play.solo_team(env.mem)
  assert(t.b == 1 and t.profile == "plus" and t.team == nil and not t.double, "battler 1, singles")
  assert(type(t.frame) == "function" and type(t.release) == "function")
  local m = play.solo_team(env.mem, { q = 0.4, draw = function() return 0 end, profile = "base" })
  assert(m.q == 0.4 and m.profile == "base" and m.b == 1, "the Extreme step's mix passes its own options")
  assert(pcall(t.frame, t), "a frame on a quiet game does nothing")
  t:release()
end

function T.s1_the_extreme_step_mixes_the_search_into_a_solo_single_battle_from_the_singles_row()
  local made = {}
  local tbl = { version = 1, singles = { extreme = { q = 0.5 } }, doubles = { extreme = { q = 1 } } }
  local c, env = solo_coop(made, tbl)
  c.pair = { state = nil, rules = r({ ai_level = "extreme", ai_plus = false }) }
  set_battle(env, SK.BT_TRAINER)
  c:_aiplus_solo_tick(); c:_tune_knobs_tick()
  assert(#made == 0, "ai_plus off: no Extreme+")
  assert(c.knobs_play and c.knobs_play:active(), "the mix runs a hook")
  local h = c.knobs_play.team
  assert(h.b == 1 and h.q == 0.5 and h.profile == "base" and type(h.draw) == "function" and not h.team, "battler 1, the singles q, the base profile")
  assert(h:mixed_out(1, 4) == (h.draw(1, 1, 4) >= 0.5), "the draw is lib/tune.lua's hash")
  -- the same battle replays the same draws (a hash of the trainer, the turn, the battler, the salt and the run seed: nothing else)
  -- the symbols of the bench game print no gRngValue: the seed is 0, and the production draw must not need the address
  assert(SA.gRngValue == nil and h.draw(3, 1, 4) == tune.u01(env.mem.read16(SA.gTrainerBattleOpponent_A), 3, 1, 4, 0))
  set_battle(env, nil)
  local play1 = c.knobs_play
  c:_tune_knobs_tick()
  assert(not play1:active() and c.knobs_play == nil, "released and forgotten with the battle")
  -- a doubles solo battle, a wild one and Extreme+ itself take no mix
  for _, case in ipairs({ { "double", SK.BT_TRAINER | SK.BT_DOUBLE, false }, { "wild", 0, false }, { "plus", SK.BT_TRAINER, true } }) do
    local d, env2 = solo_coop({}, tbl)
    d.pair = { state = nil, rules = r({ ai_level = "extreme", ai_plus = case[3] }) }
    set_battle(env2, case[2])
    d:_aiplus_solo_tick(); d:_tune_knobs_tick()
    assert(d.knobs_play == nil, "no mix for " .. case[1])
  end
  -- the placeholder q = 1 and a level below Extreme take none either
  for _, case in ipairs({ { "q = 1", 1, "extreme" }, { "hard", 0.5, "hard" } }) do
    local d, env2 = solo_coop({}, { version = 1, singles = { extreme = { q = case[2] }, hard = { h = 0 } }, doubles = {} })
    d.pair = { state = nil, rules = r({ ai_level = case[3], ai_plus = false }) }
    set_battle(env2, SK.BT_TRAINER)
    d:_aiplus_solo_tick(); d:_tune_knobs_tick()
    assert(d.knobs_play == nil, "no mix for " .. case[1])
  end
end

function T.s1_the_pair_battles_extreme_mix_is_unchanged_and_starts_without_gRngValue()
  local tbl = { version = 1, singles = { extreme = { q = 0.5 } }, doubles = { extreme = { q = 0.25 } } }
  local c, env = solo_coop({}, tbl)
  local o = { id = 0 }
  c.pair = { state = "battle", o = o, active_rules = r({ ai_level = "extreme", ai_plus = false }), rules = EX }
  set_battle(env, SK.BT_TRAINER | SK.BT_DOUBLE | SK.BT_MULTI)
  c:_aiplus_solo_tick(); c:_tune_knobs_tick()
  assert(c.aiplus_solo == nil, "the solo tick leaves the pair battle alone")
  assert(c.knobs_play and c.knobs_play:active() and not c.knobs_play.failed, "the doubles mix starts")
  local team = c.knobs_play.team
  assert(team.hooks and team.hooks[1] and team.hooks[1].q == 0.25 and team.hooks[1].profile == nil, "the team of two, the doubles q, no profile (base)")
  -- the slave of a pair, a wild or duel pair battle take none
  for _, oo in ipairs({ { id = 1 }, { id = 0, wild = true }, { id = 0, duel = 1 } }) do
    local d, env2 = solo_coop({}, tbl)
    d.pair = { state = "battle", o = oo, active_rules = r({ ai_level = "extreme", ai_plus = false }), rules = EX }
    set_battle(env2, SK.BT_TRAINER | SK.BT_DOUBLE | SK.BT_MULTI)
    d:_tune_knobs_tick()
    assert(d.knobs_play == nil)
  end
end

-- A pair battle's opponents play the flags of their own trainers (patches: ai_setup), while gTrainerBattleOpponent_A names neither
-- (Emerald: the pair's id 0) or only trainer A (FireRed)
local function knob_pair(rules_over, o, opp_a)
  local tbl = { version = 1, tuned = true, singles = {}, doubles = { hard = { h = 1 }, very_easy = { s = 2 } } }
  local c, env = solo_coop({})
  c.knobs = tune.runner({ mem = env.mem, sym = syms, tbl = tbl, rom_write32 = env.mem.write32 })
  local AD = tune.addresses(syms)
  local function word(id) return AD.trainers + id * tune.TR.bytes + tune.TR.ai end
  for _, id in ipairs({ 0, o.a, o.b }) do env.mem.write32(word(id), 1) end
  c.pair = { state = "battle", o = o, active_rules = r(rules_over), rules = EX }
  set_battle(env, SK.BT_TRAINER | SK.BT_DOUBLE | SK.BT_MULTI)
  env.mem.write16(AD.opponentA, opp_a)
  local function turn()
    env.mem.write32(AD.mainFunc, 0x08000001); c:_tune_knobs_tick()
    env.mem.write32(AD.mainFunc, AD.turnSel); c:_tune_knobs_tick()
  end
  local function flags(id) return env.mem.read32(word(id)) end
  local function over() set_battle(env, nil); c:_tune_knobs_tick() end
  return c, turn, flags, over
end

function T.s1_hard_reaches_both_trainers_of_a_pair_battle()
  for _, opp_a in ipairs({ 0, 10 }) do
    local _, turn, flags, over = knob_pair({ ai_level = "hard" }, { id = 0, a = 10, b = 11 }, opp_a)
    turn()
    assert(flags(10) == 7 and flags(11) == 7, ("both trainers: %X %X (opponent A %d)"):format(flags(10), flags(11), opp_a))
    assert(flags(0) == 1, "no other trainer's word is written")
    over()
    assert(flags(10) == 1 and flags(11) == 1, "their own words are back")
  end
end

function T.s1_custom_in_a_pair_battle_goes_by_each_trainers_category()
  local cats = require("data.trainer_cats").cat
  assert(cats[265] == "leader" and cats[10] == nil, "a gym leader and a route trainer")
  local c, turn, flags = knob_pair({ ai_level = "custom", ai_cat_leader = "hard", ai_cat_route = "very_easy" },
    { id = 0, a = 265, b = 10 }, 0)
  turn()
  assert(flags(265) == 7 and flags(10) == 1, ("the leader's Hard only on the leader: %X %X"):format(flags(265), flags(10)))
  local vals = c.knobs.t.opts.values()
  local a = SK.BT_TWO_OPPONENTS and 1 or 3
  assert(vals[a].s == 0 and vals[4 - a].s == 2, "the route trainer's blunders only on their opponent")
end

-- the driver of the mix belongs to one battle: the next trainer battle builds its own (team of two or single, its own q)
function T.s1_the_mix_of_one_battle_does_not_carry_into_the_next()
  local tbl = { version = 1, singles = { extreme = { q = 0.5 } }, doubles = { extreme = { q = 0.25 } } }
  local c, env = solo_coop({}, tbl)
  local function battle(flags, pair)
    c.pair = pair
    set_battle(env, flags)
    c:_aiplus_solo_tick(); c:_tune_knobs_tick()
  end
  local function over()
    set_battle(env, nil)
    c:_aiplus_solo_tick(); c:_tune_knobs_tick()
  end
  local plain = { state = nil, rules = r({ ai_level = "extreme", ai_plus = false }) }
  local multi = SK.BT_TRAINER | SK.BT_DOUBLE | SK.BT_MULTI
  local pair = { state = "battle", o = { id = 0 }, active_rules = r({ ai_level = "extreme", ai_plus = false }), rules = EX }
  battle(SK.BT_TRAINER, plain)
  assert(c.knobs_play.team.b == 1, "a single battle: one battler")
  over()
  battle(multi, pair)
  local team = c.knobs_play.team
  assert(team.hooks and team.hooks[1] and team.hooks[1].q == 0.25, "the pair battle after it: the team of two and the doubles q")
  over()
  battle(SK.BT_TRAINER, plain)
  team = c.knobs_play.team
  assert(not team.hooks and team.b == 1 and team.q == 0.5, "the single battle after a pair one: one battler again")
  over()
  battle(SK.BT_TRAINER | SK.BT_DOUBLE, plain)
  assert(c.knobs_play == nil, "a double battle fought alone takes no mix, whatever the battle before it was")
  over()
  battle(SK.BT_TRAINER, plain)
  assert(c.knobs_play and c.knobs_play:active(), "and the single battle after that double one takes its mix")
end

-- ---- which games have it
local function lacks_of(rec)
  local out = {}
  for _, k in ipairs(rec.lacks or {}) do out[k] = true end
  return out
end

function T.every_vanilla_dump_has_ai_plus_and_the_hack_lacks_it()
  local n, free = 0, {}
  for _, rec in ipairs(dofile(DATA .. "roms.lua")) do
    n = n + 1
    if not lacks_of(rec).ai_plus then free[#free + 1] = rec.id end
  end
  table.sort(free)
  assert(n >= 10)
  -- Every vanilla dump carries the oracle; Radical Red 4.1 (CFRU's engine, driven through its data) is the one hack that has it too
  assert(table.concat(free, ",") == "bped,bpee,bpef,bpei,bpes,bpgd,bpge,bpge1,bpgf,bpgi,bpgs,bprd,bpre,bpre1,bprf,bpri,bprs,rr41", "got " .. table.concat(free, ","))
end

function T.every_game_that_lacks_ai_plus_has_no_oracle_and_the_two_that_do_not_have_it()
  for _, rec in ipairs(dofile(DATA .. "roms.lua")) do
    local dir = rec.dir and (DATA .. rec.dir .. "/") or DATA
    local stub = dofile(dir .. "stub.lua")
    local K = dofile(dir .. "symbols.lua").const
    -- the oracle Extreme+ drives: the top-roll one, or one whose data says the hook plays its engine (X-RR5: Radical Red's, CFRU's estimator)
    local has = stub.oracle ~= nil and (K.ORACLE_ROLL == nil or K.AIPLUS_PLAY == 1)
    local want = not lacks_of(rec).ai_plus
    assert(has == want, rec.id .. ": oracle " .. tostring(has) .. " but ai_plus " .. (want and "offered" or "lacked"))
  end
end

-- capable() over Radical Red's data (X-RR5: true through its AIPLUS_PLAY const) and over the same data without that const (false: the
-- vanilla search must not read CFRU's estimate)
local function capable_over_rr41(strip)
  local keep = {}
  for k, v in pairs(package.loaded) do if k:find("^data%.") then keep[k] = v end end
  for k in pairs(keep) do package.loaded[k] = nil end
  local function searcher(name)
    local sub = name:match("^data%.(.+)$")
    local p = sub and DATA .. "rr41/" .. sub .. ".lua"
    local f = p and io.open(p, "r")
    if f then
      f:close()
      return function()
        local t = dofile(p)
        if strip and sub == "symbols" then t.const.AIPLUS_PLAY = nil end
        return t
      end, p
    end
  end
  table.insert(package.searchers, 2, searcher)
  local ok, got = pcall(play.capable)
  table.remove(package.searchers, 2)
  for k in pairs(package.loaded) do if k:find("^data%.") then package.loaded[k] = nil end end
  for k, v in pairs(keep) do package.loaded[k] = v end
  return ok, got
end


-- Radical Red has the level and nobody gets it without picking it: the rules a new game starts with never ask for it, the Extreme level does
function T.radical_red_has_extreme_plus_and_starts_without_it()
  local ok, cap = capable_over_rr41(false)
  assert(ok and cap == true, "the game can play it")
  local pair = { id = 0 }
  assert(not play.wanted(r({}), pair, cap), "a new game's rules")
  assert(not play.wanted(r({ ai_level = "hard" }), pair, cap), "the level below")
  assert(play.wanted(r({ ai_level = "extreme" }), pair, cap), "picked")
  assert(not play.wanted(r({ ai_level = "extreme", ai_plus = false }), pair, cap), "picked, its switch off")
end

for _, name in ipairs({ "s1_wanted_solo_is_a_plain_single_trainer_battle_and_nothing_else", "s1_coop_plays_extreme_plus_in_a_solo_single_battle_and_lets_go",
  "s1_coop_leaves_every_other_solo_battle_to_the_game", "s1_the_extreme_step_mixes_the_search_into_a_solo_single_battle_from_the_singles_row" }) do
  local f = assert(T[name], name)
  T[name] = function()
    play.SOLO = true
    local ok, err = pcall(f)
    play.SOLO = false
    if not ok then error(err, 0) end
  end
end

function T.t6_a_solo_single_battle_plays_extreme_with_extreme_plus_on()
  assert(play.SOLO == false, "the solo path is off in play")
  local ex = r({ ai_level = "extreme" })
  assert(ex.ai_plus == true and rules.extreme_plus_solo(ex, true), "the rule itself still says yes")
  for _, f in ipairs({ SK.BT_TRAINER, SK.BT_TRAINER | 4, SK.BT_TRAINER | SK.BT_DOUBLE, 0 }) do
    assert(not play.wanted_solo(ex, f, SK, true), ("flags %x"):format(f))
  end
  -- Coop: no solo team, and the Extreme step's singles mix runs as it does with Extreme+ off
  local made = {}
  local tbl = { version = 1, singles = { extreme = { q = 0.5 } }, doubles = { extreme = { q = 1 } } }
  local c, env = solo_coop(made, tbl)
  c.pair = { state = nil, rules = ex }
  set_battle(env, SK.BT_TRAINER)
  for _ = 1, 3 do c:_aiplus_solo_tick(); c:_tune_knobs_tick() end
  assert(#made == 0 and c.aiplus_solo == nil and c.aiplus_solo_want ~= true, "no Extreme+ in a solo single battle")
  assert(c.knobs_play and c.knobs_play:active(), "the singles mix runs a hook")
  local h = c.knobs_play.team
  assert(h.b == 1 and h.q == 0.5 and h.profile == "base", "battler 1, the singles q, the base profile: Extreme")
  -- and a pair battle on the master still wants it
  assert(play.wanted(EX, { id = 0 }, true), "pair battles keep Extreme+")
end

-- Extreme+ that fell back in mid battle: said once, at the end
function T.t7_a_battle_that_lost_extreme_plus_is_reported_once()
  local function play_battle(good, bad)
    local n = 0
    local d = play.new({ mem = {}, team = function()
      return { frame = function() n = n + 1; if n > good then error("boom") end end, release = function() end }
    end })
    for _ = 1, good + bad do d:frame(true) end
    assert(d.report == nil, "nothing to tell while the battle goes on")
    d:frame(false)
    local r = d.report
    d.report = nil
    d:frame(false)
    assert(d.report == nil, "told once")
    return r
  end
  assert(play_battle(10, 0) == nil, "a clean battle says nothing")
  assert(play_battle(10, 5) == true, "a battle that lost it is told")
  local d = play.new({ mem = {}, team = function() error("no team") end })
  d:frame(true); d:frame(true); d:frame(false)
  assert(d.report == true, "never started")
end

return T
