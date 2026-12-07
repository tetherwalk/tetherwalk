-- SPDX-License-Identifier: GPL-3.0-or-later

-- Extreme+'s turn model and search for a singles battle. Pure: no memory, no
-- emulator. lib/aiplus_hook.lua reads the battle into a state table, asks M.choose() and carries the answer out; the tests build
-- the state by hand.
--
-- The model is a knock-out race. Each side's damage per hit comes from the damage oracle (lib/aiplus.lua: the game's own
-- AI_CalcDmg + TypeCalc, the top roll) or, for a mon not on the field, from M.estimate() (pret's CalculateBaseDamage without the
-- held items, weather and screens). A hit is one of the game's 16 rolls (85..100 %), a critical hit (x2, 1/16 or 1/8) or a miss
-- (the move's accuracy times the accuracy/evasion stage ratio). M.ko() turns that into the distribution of the number of turns a
-- side needs to knock the other out: the first turn with the move being weighed, the next ones with the side's best sustained move.
-- M.race() is the probability that we knock out first (a tie in turns goes to whoever moves first that turn: priority, then
-- speed). The opponent's answer is the one that minimises it (minimax over the player's known moves), the same for an item use
-- (we skip the turn, they hit) and a switch (the incoming mon takes a free hit).
--
-- State (M.choose): { us = side, them = side, bench = { mon, ... }, items = { { slot, id }, ... } }
--   side = { hp, maxhp, spe (the turn order speed: stages and paralysis applied), status1, acc_stage, eva_stage (6 = none),
--            moves = { [slot 0..3] = { move, dmg (top roll against the other side), flags (MOVE_RESULT_*), calc, effect, power,
--            acc, prio, legal } } }
--   mon (bench) = { idx, hp, maxhp, spe, moves (the same, dmg estimated), incoming = { [their slot] = estimated top roll } }
-- Returns { kind = "move", slot } | { kind = "switch", idx } | { kind = "item", slot, id }, or nil and why (the game's own AI
-- chooses: no damaging move, or a lost race with a status move it can weigh better).
local M = {}

M.KMAX = 6 -- turns modelled one by one; more is one "later" bucket
M.ROLLS = 16
M.MOVE_RESULT_MISSED, M.MOVE_RESULT_DOESNT_AFFECT = 1, 8
M.DEFER_BELOW = 0.15 -- a race worth less than this, with a status move at hand, is the native AI's to play
M.SWITCH_BELOW, M.SWITCH_GAIN = 0.25, 0.25 -- a voluntary switch: only from a lost race, and only to a clearly better one
M.ITEM_GAIN = 0.10
-- a damaging move's value adds CHIP_W x the share of the foe's HP it takes this turn (capped at 1): out of a lost race the
-- damage still counts for the next mon, and a near tie goes to the harder hit. 0 = the pure race (the share only breaks exact ties)
M.CHIP_W = 0
-- a line's score adds XM x the material the race leaves (M.material): the HP share we
-- keep less the share they keep. 0 = the pure race (off: it read -2.4 pp head to head, see the tokens below)
M.XM = 0
-- doubles: the replacement after a knock-out is the team's (the bench mon with the best race over both foes), not the native AI's.
-- On: measured better than the native replacement (false = the game's native replacement)
M.DOUBLES_REPLACE = true

-- ---- the search spread over frames. The hook runs a decision through M.spread: a
-- coroutine that M.tick() suspends once it has done M.SLICE units of work since the frame began, so each frame runs one slice and
-- the battle's picture never waits on the whole search. A unit is one step of the inner loops (a hit-points state against a damage
-- value in M.ko_seq, a running sum against a damage value in the doubles' sum_capped, a roll in M.hit), counted, not timed: the
-- frames a decision takes are the same on every machine and every run (the game's RNG advances each frame, so a timed slice would
-- make the bench's battles differ run to run). Outside M.spread nothing suspends: the same code gives the same choice in one frame
-- (lua/test/aiplus_test.lua compares both). SLICE: about 0.45 ms mean of host time on the bench host, so a slice stays under 3 ms even
-- when the shared host runs it 4-6x slower (the gate's reading in the notes). PAIR_UNITS: the doubles' bookkeeping of one joint pick, beside its counted sums, so a unit costs about the same there.
M.SLICE = 10000
M.PAIR_UNITS = 400
local slicing = { co = nil, work = 0 }

M.PROFILES = {
  base = {},
  plus = { U2 = true },
  -- the search as the default opponent had it. No switch passed
  -- its gate, so every one stays off and this equals base (the notes' equivalence check: main's module against this one)
  legacy = {},
}
-- each upgrade's switch and the constants it overrides (see each one's comment below)
-- KMAX 12 read +2.2 pp but planned in up to 27 frames and timed out once in 400 battles; 9 is the depth that fits the frames
M.UPGRADES = { U1 = {}, U2 = {}, U3 = {}, U4 = {}, U5 = { KMAX = 9 },
  XM25 = { XM = 0.25 }, XM50 = { XM = 0.5 }, XM100 = { XM = 1 },
  XD25 = { XD = 0.25 }, XD50 = { XD = 0.5 }, WORST = { WORST = true }, XK = { XK = true },
  NOSTATUS = { STATUS_GAIN = 10 }, XP50 = { XP = 0.5 }, XP100 = { XP = 1 }, SGM = { STATUS_GAIN = -0.02 },
  NOSW = { SWITCH_BELOW = -1 }, SWA = { SWITCH_BELOW = 0.4, SWITCH_GAIN = 0.15 }, NODEFER = { DEFER_BELOW = -1 }, XS = { XS = true },
  NOITEM = { ITEM_GAIN = 10 }, SWG50 = { SWITCH_GAIN = 0.5 }, DEF30 = { DEFER_BELOW = 0.3 } }
M.P = M.PROFILES.base
local cache = {}
function M.profile(name)
  if name == nil or name == "" then return M.PROFILES.base end
  if type(name) == "table" then return name end
  if M.PROFILES[name] then return M.PROFILES[name] end
  if cache[name] then return cache[name] end
  local p = {}
  for tok in tostring(name):gmatch("[^+]+") do
    if M.PROFILES[tok] then for k, v in pairs(M.PROFILES[tok]) do p[k] = v end
    elseif M.UPGRADES[tok] then
      p[tok] = true
      for k, v in pairs(M.UPGRADES[tok]) do p[k] = v end
    else error("aiplus_search: unknown profile " .. tostring(name)) end
  end
  cache[name] = p
  return p
end
-- a constant under the running profile
local function K(name)
  local v = M.P[name]
  if v == nil then return M[name] end
  return v
end
M.K = K

-- the battle engine's own rules, which the search reads next to its profile (M.P.RULES; nil = Gen 3, the vanilla games). A game
-- whose engine differs (Radical Red: CFRU) says so in its data (lua/data/<id>/symbols.lua consts AIPLUS_*, ORACLE_ROLL); nothing here is
-- keyed by a ROM. Fields: crit_den (a critical hit is 1 in this many), crit_num / crit_div (its multiplier), split (the offset of the
-- split byte in a move row: 0 physical, 1 special, 2 status; nil = the type decides), fairy (the Fairy type id: the Gen 6+ chart),
-- roll (the share of the top roll the damage oracle returns, nil = the top roll), base_moves (rows of the base game's move table, for
-- the effect ids CFRU retagged)
M.RULES_VANILLA = { crit_den = 16, crit_num = 2, crit_div = 1 }
--- Builds the rule set the search uses from a game's AIPLUS_* constants.
---@param c table|nil the game's constant table
---@return table
function M.ruleset(c)
  if type(c) ~= "table" or c.AIPLUS_CRIT_DENOM == nil then return M.RULES_VANILLA end
  local x10 = c.AIPLUS_CRIT_X10 or 20
  return { crit_den = c.AIPLUS_CRIT_DENOM, crit_num = x10, crit_div = 10, split = c.AIPLUS_MOVE_SPLIT, fairy = c.AIPLUS_TYPE_FAIRY,
    roll = c.ORACLE_ROLL, base_moves = c.AIPLUS_BASE_MOVES }
end
--- a profile that carries the rules (a copy: the named profiles are shared); the vanilla rules leave the profile as it is
---@param p table a profile
---@param rules? table a rule set from M.ruleset
---@return table
function M.with_rules(p, rules)
  if rules == nil or rules == M.RULES_VANILLA then return p end
  local q = {}
  for k, v in pairs(p) do q[k] = v end
  q.RULES = rules
  return q
end
--- Returns the rule set of the running profile.
---@return table
function M.rules() return M.P and M.P.RULES or M.RULES_VANILLA end
--- fn(...) under profile p (the tests, and a search run in one go)
---@param p table|string|nil profile
---@param fn function
---@param ... any arguments for fn
---@return any ... the results of fn
function M.with(p, fn, ...)
  local prev = M.P
  M.P = M.profile(p)
  local r = table.pack(pcall(fn, ...))
  M.P = prev
  if not r[1] then error(r[2], 0) end
  return table.unpack(r, 2, r.n)
end

--- Counts work units and yields the running job when its slice is used up.
---@param n integer work units
function M.tick(n)
  local s = slicing
  s.work = s.work + n
  if s.co and s.work >= M.SLICE and coroutine.running() == s.co then
    s.work = 0
    coroutine.yield()
  end
end

--- a decision to run over frames: fn(...) in a coroutine, under the profile running when it is made (job.prof). M.step(job) runs one slice; job.slices, job.ms (host time, all slices),
--- job.last (the last slice's) and job.max (the longest slice) are its cost
---@param fn function
---@param ... any arguments for fn
---@return table job
function M.spread(fn, ...)
  local args = table.pack(...)
  return { co = coroutine.create(function() return fn(table.unpack(args, 1, args.n)) end), slices = 0, ms = 0, max = 0, prof = M.P }
end

--- one slice: true and fn's results once it returned, false while it is suspended; fn's error is raised again here
---@param job table a job from M.spread
---@return boolean done
---@return any ... fn's results when done
function M.step(job)
  local prev_co, prev_work, prev_p = slicing.co, slicing.work, M.P
  slicing.co, slicing.work = job.co, 0
  M.P = job.prof or M.PROFILES.base
  local t0 = os.clock()
  local r = table.pack(coroutine.resume(job.co))
  local ms = (os.clock() - t0) * 1000
  slicing.co, slicing.work, M.P = prev_co, prev_work, prev_p
  job.slices, job.ms, job.last = job.slices + 1, job.ms + ms, ms
  if ms > job.max then job.max = ms end
  if not r[1] then job.err = tostring(r[2]); error(job.err, 0) end
  if coroutine.status(job.co) ~= "dead" then return false end
  job.done = true
  return true, table.unpack(r, 2, r.n)
end

--- the whole job in one go (the one-frame search, and the tests)
---@param job table a job from M.spread
---@return any ... fn's results
function M.finish(job)
  while true do
    local r = table.pack(M.step(job))
    if r[1] then return table.unpack(r, 2, r.n) end
  end
end

-- pret include/constants/battle_move_effects.h (the same in Emerald and FireRed)
M.EFFECT = {
  EXPLOSION = 7, DREAM_EATER = 8, ALWAYS_HIT = 17, MULTI_HIT = 29, RAZOR_WIND = 39, HIGH_CRITICAL = 43, DOUBLE_HIT = 44,
  SKY_ATTACK = 75, TWINEEDLE = 77, RECHARGE = 80, SNORE = 92, TRIPLE_KICK = 104, SKULL_BASH = 145, SOLAR_BEAM = 151,
  SEMI_INVULNERABLE = 155, FAKE_OUT = 158, FOCUS_PUNCH = 170, BLAZE_KICK = 200, POISON_TAIL = 209,
}
local E = M.EFFECT
-- moves the race does not model: they faint the user, waste a turn, need a state the race ignores, or only work on turn one
local SKIP = {
  [E.EXPLOSION] = true, [E.RECHARGE] = true, [E.RAZOR_WIND] = true, [E.SKY_ATTACK] = true, [E.SKULL_BASH] = true,
  [E.SOLAR_BEAM] = true, [E.SEMI_INVULNERABLE] = true, [E.FAKE_OUT] = true, [E.FOCUS_PUNCH] = true, [E.DREAM_EATER] = true,
  [E.SNORE] = true,
}
M.SKIP = SKIP
local HITS = { [E.MULTI_HIT] = 3, [E.DOUBLE_HIT] = 2, [E.TWINEEDLE] = 2, [E.TRIPLE_KICK] = 3 } -- 2-5 hits average 3
local HIGH_CRIT = { [E.HIGH_CRITICAL] = true, [E.SKY_ATTACK] = true, [E.BLAZE_KICK] = true, [E.POISON_TAIL] = true }
-- pret gAccuracyStageRatios and gStatStageRatios (battle_script_commands.c / battle_util.c)
M.ACC_RATIO = { { 33, 100 }, { 36, 100 }, { 43, 100 }, { 50, 100 }, { 60, 100 }, { 75, 100 }, { 1, 1 }, { 133, 100 }, { 166, 100 },
  { 2, 1 }, { 233, 100 }, { 133, 50 }, { 3, 1 } }
M.STAT_RATIO = { { 10, 40 }, { 10, 35 }, { 10, 30 }, { 10, 25 }, { 10, 20 }, { 10, 15 }, { 10, 10 }, { 15, 10 }, { 20, 10 },
  { 25, 10 }, { 30, 10 }, { 35, 10 }, { 40, 10 } }
-- heal items the AI's trainer can carry (pret include/constants/items.h; AI_ITEM_* in battle_ai_switch_items.c)
M.ITEM = { POTION = 13, FULL_RESTORE = 19, MAX_POTION = 20, HYPER_POTION = 21, SUPER_POTION = 22 }
M.HEAL = { [13] = 20, [22] = 50, [21] = 200, [20] = 0xFFFF, [19] = 0xFFFF }
M.STATUS_SLEEP, M.STATUS_FREEZE, M.STATUS_PARALYSIS = 0x7, 0x20, 0x40
-- The status and field part of the model. pret include/constants/battle.h,
-- pokemon.h, abilities.h (the same in Emerald and FireRed)
M.STATUS_POISON, M.STATUS_BURN, M.STATUS_TOXIC, M.STATUS_TOXIC_COUNTER = 0x8, 0x10, 0x80, 0xF00
M.TYPE = { NORMAL = 0, FIGHTING = 1, FLYING = 2, POISON = 3, GROUND = 4, ROCK = 5, BUG = 6, GHOST = 7, STEEL = 8, MYSTERY = 9,
  FIRE = 10, WATER = 11, GRASS = 12, ELECTRIC = 13, PSYCHIC = 14, ICE = 15, DRAGON = 16, DARK = 17 }
local TY = M.TYPE
M.AB = { LIMBER = 7, INSOMNIA = 15, IMMUNITY = 17, OWN_TEMPO = 20, CLEAR_BODY = 29, WATER_VEIL = 41, EARLY_BIRD = 48,
  KEEN_EYE = 51, HYPER_CUTTER = 52, GUTS = 62, VITAL_SPIRIT = 72, WHITE_SMOKE = 73 }
local AB = M.AB
M.STATUS_GAIN = 0.02 -- a status move is played only when its line beats the best damaging move's by this much (model noise)
-- the effects the status model holds (pret battle_move_effects.h): stage changes on the user and on the target
M.FX = {
  SLEEP = 1, RESTORE_HP = 32, TOXIC = 33, LIGHT_SCREEN = 35, REST = 37, SUPER_FANG = 40, DRAGON_RAGE = 41, CONFUSE = 49,
  REFLECT = 65, POISON = 66, PARALYZE = 67, LEECH_SEED = 84, LEVEL_DAMAGE = 87, PSYWAVE = 88, MINIMIZE = 108, CURSE = 109,
  SWAGGER = 118, SONICBOOM = 130, MORNING_SUN = 132, SYNTHESIS = 133, MOONLIGHT = 134, BELLY_DRUM = 142, DEFENSE_CURL = 156,
  SOFTBOILED = 157, FLATTER = 166, WILL_O_WISP = 167, YAWN = 187, TICKLE = 205, COSMIC_POWER = 206, BULK_UP = 208,
  CALM_MIND = 211, DRAGON_DANCE = 212,
}
local FX = M.FX
M.SELF_UP = {
  [10] = { atk = 1 }, [11] = { def = 1 }, [12] = { spe = 1 }, [13] = { spa = 1 }, [14] = { spd = 1 }, [15] = { acc = 1 }, [16] = { eva = 1 },
  [50] = { atk = 2 }, [51] = { def = 2 }, [52] = { spe = 2 }, [53] = { spa = 2 }, [54] = { spd = 2 }, [55] = { acc = 2 }, [56] = { eva = 2 },
  [FX.MINIMIZE] = { eva = 1 }, [FX.DEFENSE_CURL] = { def = 1 }, [FX.CURSE] = { atk = 1, def = 1, spe = -1 },
  [FX.COSMIC_POWER] = { def = 1, spd = 1 }, [FX.BULK_UP] = { atk = 1, def = 1 }, [FX.CALM_MIND] = { spa = 1, spd = 1 },
  [FX.DRAGON_DANCE] = { atk = 1, spe = 1 }, [FX.BELLY_DRUM] = { atk = 12 },
}
M.FOE_DOWN = {
  [18] = { atk = -1 }, [19] = { def = -1 }, [20] = { spe = -1 }, [21] = { spa = -1 }, [22] = { spd = -1 }, [23] = { acc = -1 }, [24] = { eva = -1 },
  [58] = { atk = -2 }, [59] = { def = -2 }, [60] = { spe = -2 }, [61] = { spa = -2 }, [62] = { spd = -2 }, [63] = { acc = -2 }, [64] = { eva = -2 },
  [FX.TICKLE] = { atk = -1, def = -1 },
}
local HEAL_MOVE = { [FX.RESTORE_HP] = true, [FX.SOFTBOILED] = true, [FX.MORNING_SUN] = true, [FX.SYNTHESIS] = true, [FX.MOONLIGHT] = true }
-- fixed damage (no roll, no critical; the type's immunity still applies): the oracle does not compute them (power < 2)
M.FIXED = { [FX.LEVEL_DAMAGE] = true, [FX.PSYWAVE] = true, [FX.DRAGON_RAGE] = true, [FX.SONICBOOM] = true, [FX.SUPER_FANG] = true }
-- sleep from a move: the counter is 2..5, the sleeper skips its first 1..4 turns (pret CANCELLER_ASLEEP): the chance it still
-- sleeps on its j-th turn
M.SLEEP_MARG = { 1, 0.75, 0.5, 0.25 }

--- Scales a stat value by a stat stage (0-12, 6 is neutral).
---@param v number
---@param s? integer stage, 6 by default
---@return integer
function M.stage(v, s) local r = M.STAT_RATIO[(s or 6) + 1]; return v * r[1] // r[2] end
local function ratio(s) local r = M.STAT_RATIO[s + 1]; return r[1] / r[2] end

--- the chance that a move lands: its accuracy (0 = never misses) through the attacker's accuracy and the target's evasion stages
---@param acc integer move accuracy, 0 never misses
---@param acc_stage? integer attacker accuracy stage
---@param eva_stage? integer target evasion stage
---@param effect? integer move effect id
---@return number probability 0-1
function M.hit_chance(acc, acc_stage, eva_stage, effect)
  if acc == 0 or effect == E.ALWAYS_HIT then return 1 end
  local s = (acc_stage or 6) + 6 - (eva_stage or 6)
  if s < 0 then s = 0 elseif s > 12 then s = 12 end
  local r = M.ACC_RATIO[s + 1]
  local c = acc * r[1] // r[2]
  return c >= 100 and 1 or c / 100
end

--- One hit's damage distribution: { [damage] = probability }, damage 0 = no damage (a miss, no effect)
---@param dmg integer damage of a normal hit
---@param p_hit number probability the move lands
---@param p_crit number probability of a critical hit
---@param hits? integer hits per use, 1 by default
---@param crit_num? integer critical multiplier numerator
---@param crit_div? integer critical multiplier denominator
---@return table<integer, number>
function M.hit(dmg, p_hit, p_crit, hits, crit_num, crit_div)
  local d = {}
  crit_num, crit_div = crit_num or 2, crit_div or 1
  local mult = hits or 1
  if dmg <= 0 or p_hit <= 0 then d[0] = 1; return d end
  M.tick(32)
  d[0] = 1 - p_hit
  for r = 85, 100 do
    for _, c in ipairs({ { 1, 1 - p_crit, 1 }, { crit_num, p_crit, crit_div } }) do
      local v = dmg * c[1] * r // (100 * c[3])
      if v < 1 then v = 1 end
      v = v * mult
      d[v] = (d[v] or 0) + p_hit * c[2] / M.ROLLS
    end
  end
  return d
end

-- the hit distribution of a move cell: { move, dmg, flags, calc, effect, acc } of an attacker (side) against a defender (side)
-- a side's outgoing damage multiplier (att.mul) and incoming one (def.guard), by the move's class: the stage, burn and
-- screen changes of a line the oracle's cells (taken as the battle stands) do not hold yet. Gen 3: the type decides the class.
local function dmg_mult(cell, att, def)
  -- a game with a split (cell.split: 0 physical, 1 special) reads it; Gen 3: the type decides the class
  local spec
  if cell.split ~= nil then spec = cell.split == 1 else spec = (cell.type or 0) >= TY.MYSTERY end
  local cls = spec and "spec" or "phys"
  return (att.mul and att.mul[cls] or 1) * (def.guard and def.guard[cls] or 1)
end

--- Damage distribution of one oracle reply cell.
---@param cell table|nil the oracle's reply cell
---@param att table attacker side
---@param def table defender side
---@return table<integer, number>
function M.cell_hit(cell, att, def)
  if not cell or not cell.calc or (cell.flags or 0) & (M.MOVE_RESULT_MISSED | M.MOVE_RESULT_DOESNT_AFFECT) ~= 0 then return M.hit(0, 0, 0) end
  local p = M.hit_chance(cell.acc or 100, att.acc_stage, def.eva_stage, cell.effect)
  if (att.status1 or 0) & M.STATUS_PARALYSIS ~= 0 then p = p * 0.75 end
  if cell.fixed then
    -- no roll, no critical, no stat: the damage as computed (Super Fang: half the HP the defender has now)
    local v = cell.effect == FX.SUPER_FANG and math.max(1, (def.hp or 0) // 2) or cell.dmg
    if v <= 0 or p <= 0 then return M.hit(0, 0, 0) end
    return { [0] = 1 - p, [v] = p }
  end
  local dmg = cell.dmg
  local m = dmg_mult(cell, att, def)
  if m ~= 1 then dmg = math.max(1, math.floor(dmg * m + 0.5)) end
  local R = M.rules()
  return M.hit(dmg, p, HIGH_CRIT[cell.effect] and 1 / 8 or 1 / R.crit_den, HITS[cell.effect], R.crit_num, R.crit_div)
end

--- a fixed-damage move's cell (Seismic Toss, Night Shade, Psywave: the level; Dragon Rage 40; SonicBoom 20; Super Fang: half
--- the HP, computed per hit). att { level }, def { types }, chart(atk_type, def_type) -> multiplier x10 or nil; nil = not one
---@param cell table move cell
---@param att table attacker, `{ level }`
---@param def table defender, `{ types }`
---@param chart function|nil type chart lookup
---@return integer|nil
function M.fixed_damage(cell, att, def, chart)
  local e = cell.effect
  if not M.FIXED[e] then return nil end
  for _, t in ipairs(def.types or {}) do
    if chart and chart(cell.type or 0, t) == 0 then return 0 end -- typecalc keeps the immunity (BattleScript_EffectLevelDamage)
  end
  if e == FX.LEVEL_DAMAGE or e == FX.PSYWAVE then return att.level or 0 end
  if e == FX.DRAGON_RAGE then return 40 end
  if e == FX.SONICBOOM then return 20 end
  return 1 -- Super Fang: cell_hit halves the defender's HP itself
end

--- The number of turns to take `hp` away: first hit from `first`, the later ones from `rest` (distributions). Returns
--- { [1..KMAX] = probability, later = probability (not in KMAX turns) }
---@param hp integer
---@param first table<integer, number> damage distribution of the first hit
---@param rest table<integer, number> distribution of later hits
---@param track? boolean
---@return table
function M.ko(hp, first, rest, track)
  return M.ko_seq(hp, function(k) return k == 1 and first or rest end, track)
end

--- the same with one distribution per turn: dist(k) for turn k = 1..KMAX
--- track = true adds out.rem[k] (k = 0..KMAX): the expected HP left after turn k, a knocked-out side counting 0 (no unit more:
--- the sum runs over the states the turn already walks)
---@param hp integer
---@param distk function dist(k) returns the damage distribution of turn k
---@param track? boolean
---@return table
function M.ko_seq(hp, distk, track)
  local out = { later = 0 }
  local cur = { [hp] = 1 }
  local rem = track and { [0] = hp } or nil
  out.rem = rem
  for k = 1, K("KMAX") do
    local dist = distk(k)
    local nxt, dead, nc, nd = {}, 0, 0, 0
    for _ in pairs(dist) do nd = nd + 1 end
    for h, p in pairs(cur) do
      nc = nc + 1
      for d, q in pairs(dist) do
        local left = h - d
        if left <= 0 then dead = dead + p * q else nxt[left] = (nxt[left] or 0) + p * q end
      end
    end
    out[k] = dead
    cur = nxt
    if rem then
      local r = 0
      for h, p in pairs(cur) do r = r + h * p end
      rem[k] = r
    end
    M.tick(nc * nd)
  end
  for _, p in pairs(cur) do out.later = out.later + p end
  return out
end

--- the chance that we act first in a turn: priority, then speed (a tie is a coin)
---@param us_prio integer
---@param them_prio integer
---@param us_spe integer
---@param them_spe integer
---@return number probability 0, 0.5 or 1
function M.first(us_prio, them_prio, us_spe, them_spe)
  if us_prio ~= them_prio then return us_prio > them_prio and 1 or 0 end
  if us_spe ~= them_spe then return us_spe > them_spe and 1 or 0 end
  return 0.5
end

--- P(we knock out first): a = our turns, b = theirs; `delay` = turns before our first attack (an item, a switch); f1 / fn = our
--- chance to act first on the first exchange / later
---@param a table our knock-out turns on them
---@param b table their knock-out turns on us
---@param f1 number chance to act first on the first exchange
---@param fn number chance to act first on later exchanges
---@param delay? integer turns before our first attack
---@return number
function M.race(a, b, f1, fn, delay)
  delay = delay or 0
  local win = 0
  local kmax = K("KMAX")
  for i = 1, kmax do
    local pa = a[i]
    if pa > 0 then
      local t = i + delay
      for j = 1, kmax do
        local pb = b[j]
        if pb > 0 then
          if t < j then win = win + pa * pb
          elseif t == j then win = win + pa * pb * ((t == 1 and delay == 0) and f1 or fn) end
        end
      end
      win = win + pa * b.later
    end
  end
  win = win + a.later * b.later * 0.5
  return win
end

local function mean(d)
  local s = 0
  for v, p in pairs(d) do s = s + v * p end
  return s
end

-- the moves a side may weigh: damaging, modelled, legal
local function usable(side)
  local out = {}
  for s = 0, 3 do
    local c = side.moves and side.moves[s]
    if c and c.move ~= 0 and c.calc and c.legal ~= false and not SKIP[c.effect or 0] then out[#out + 1] = s end
  end
  return out
end
M.usable = usable

-- the best sustained move (most expected damage a turn) of an attacker against a defender: its slot and hit distribution
-- by the knock-out instead: the move whose repeated use knocks the defender out soonest (the expected turns, a move that
-- does not in KMAX counted KMAX + 1), the mean breaking a tie: a sure 2-hit move over a 70 % one-hit move the mean prefers
local function sustained(att, def, cand)
  local best, bd, bm = nil, M.hit(0, 0, 0), -1
  local xk = K("XK") and #cand > 1 and (def.hp or 0) > 0
  local bt = math.huge
  for _, s in ipairs(cand) do
    local d = M.cell_hit(att.moves[s], att, def)
    local m = mean(d)
    if xk then
      local k = M.ko(def.hp, d, d)
      local kmax, t = K("KMAX"), 0
      for i = 1, kmax do t = t + i * k[i] end
      t = t + (kmax + 1) * k.later
      if t < bt - 1e-9 or (t < bt + 1e-9 and m > bm) then best, bd, bm, bt = s, d, m, t end
    elseif m > bm then best, bd, bm = s, d, m end
  end
  return best, bd
end

-- the player's answers to weigh: each damaging move it knows (none: it cannot knock us out)
local function answers(us, them)
  local cand = usable(them)
  local _, sd = sustained(them, us, cand)
  local out = {}
  for _, s in ipairs(cand) do
    out[#out + 1] = { slot = s, dist = M.cell_hit(them.moves[s], them, us), prio = them.moves[s].prio or 0 }
  end
  if #out == 0 then out[1] = { slot = nil, dist = M.hit(0, 0, 0), prio = 0 } end
  return out, sd
end

-- the value of a line for us against the worst answer: our turn distribution `a`, their hp to take, our delay
-- returns the score and the race, as line() does (XM: a.rem tracked, the material weighed in)
local function worst(a, us, them, ans, sd, our_prio, delay, us_hp)
  local xm = K("XM")
  local track = xm > 0 and a.rem ~= nil
  local v, sum, vr, sumr = math.huge, 0, 0, 0
  for _, x in ipairs(ans) do
    -- with a delay (our turn spent on an item or a switch) their first hit is the free one: M.race shifts only our turns
    local b = M.ko(us_hp, x.dist, sd, track)
    local f1 = M.first(our_prio, x.prio, us.spe, them.spe)
    local fn = M.first(0, 0, us.spe, them.spe)
    local w = M.race(a, b, f1, fn, delay)
    local r = w
    if track then w = w + xm * M.material(a, b, f1, fn, us.maxhp or us_hp, them.maxhp or them.hp, delay) end
    if w < v then v, vr = w, r end
    sum, sumr = sum + w, sumr + r
  end
  if not track then
    local m = M.reply_mix(v, sum, #ans)
    return m, m
  end
  return M.reply_mix(v, sum, #ans), M.reply_mix(vr, sumr, #ans)
end

--- a bench mon's race against the foe on the field: free = it comes in during the turn (a voluntary switch) and takes a hit first
---@param S table turn state
---@param mon table a bench mon
---@param free boolean true when it comes in with a free hit against it
---@return number
---@return number? the value including the material
function M.bench_value(S, mon, free)
  local them = S.them
  local side = { hp = mon.hp, maxhp = mon.maxhp, spe = mon.spe, status1 = mon.status1, moves = mon.moves }
  local cand = usable(side)
  local _, ud = sustained(side, them, cand)
  local track = K("XM") > 0
  local a = M.ko(them.hp, ud, ud, track)
  if #cand == 0 then
    a = { later = 1 }
    for k = 1, K("KMAX") do a[k] = 0 end
    if track then a.rem = {}; for k = 0, K("KMAX") do a.rem[k] = them.hp end end
  end
  -- their answers against the newcomer, from the estimated cells
  local tside = { moves = {} }
  for s = 0, 3 do
    local c = them.moves and them.moves[s]
    if c then
      local inc = mon.incoming and mon.incoming[s] or 0
      tside.moves[s] = { move = c.move, calc = inc > 0, dmg = inc,
        flags = 0, effect = c.effect, acc = c.acc, prio = c.prio, legal = c.legal }
    end
  end
  tside.acc_stage, tside.status1, tside.spe = them.acc_stage, them.status1, them.spe
  local ans, sd = answers(side, tside)
  return worst(a, side, them, ans, sd, 0, free and 1 or 0, mon.hp)
end

-- ---- the status model: a line is our turn-1 action, then both sides' best sustained moves on the field it leaves

--- the chance that a side loses its action on turn k (1 = this turn): sleep (the counter now, or one a line inflicts: x.sleep =
--- { from = first turn, marg = per-turn chance }), freeze (a 20 % thaw each try), confusion (half its turns, while it lasts).
--- Paralysis is in M.cell_hit (its accuracy)
---@param x table a side
---@param k integer turn number
---@return number probability
function M.skip(x, k)
  local act = 1
  local st = x.status1 or 0
  local c = st & M.STATUS_SLEEP
  if c > 0 then
    local dec = x.ability == AB.EARLY_BIRD and 2 or 1
    if c - k * dec > 0 then act = 0 end
  end
  if x.sleep then
    local m = x.sleep.marg[k - x.sleep.from + 1]
    if k >= x.sleep.from and m then act = act * (1 - m) end
  end
  if st & M.STATUS_FREEZE ~= 0 then act = act * (1 - 0.8 ^ k) end
  if (x.conf or 0) - k > 0 then act = act * 0.5 end
  if x.confuse then
    local m = x.confuse.marg[k - x.confuse.from + 1]
    if k >= x.confuse.from and m then act = act * (1 - 0.5 * m) end
  end
  return 1 - act
end

local function has_type(x, t)
  for _, v in ipairs(x.types or {}) do if v == t then return true end end
  return false
end

--- the HP a side loses at the end of turn k: poison and burn 1/8, toxic n/16 (the counter grows a turn), Leech Seed 1/8
---@param x table a side
---@param k integer turn number
---@return integer
function M.residual(x, k)
  local st, mh, r = x.status1 or 0, x.maxhp or 0, 0
  if st & M.STATUS_TOXIC ~= 0 then
    r = math.max(1, mh // 16) * math.min(15, ((st & M.STATUS_TOXIC_COUNTER) >> 8) + k)
  elseif st & (M.STATUS_POISON | M.STATUS_BURN) ~= 0 then
    r = math.max(1, mh // 8)
  end
  if x.seeded then r = r + math.max(1, mh // 8) end
  if K("U3") then
    -- sandstorm and hail chip 1/16 a turn (the types they spare, pret DoFieldEndTurnEffects), Leftovers heal 1/16
    -- (pret ITEM_LEFTOVERS, 200 in both games; the player's too: the field shows it at the first turn's end). The weather is
    -- taken as lasting: a temporary one's five turns are not counted down
    local w, part = x.weather or 0, math.max(1, mh // 16)
    if w & M.WEATHER_SAND ~= 0 and not (has_type(x, TY.ROCK) or has_type(x, TY.GROUND) or has_type(x, TY.STEEL)) then r = r + part end
    if w & M.WEATHER_HAIL ~= 0 and not has_type(x, TY.ICE) then r = r + part end
    if x.item == M.ITEM_LEFTOVERS and mh > 0 then r = r - part end
  end
  return r
end

-- a turn's damage to a side: the other's hit (lost with chance `sk`) plus the side's own residual
local function turn_dist(base, sk, res)
  if sk <= 0 and res == 0 then return base end
  local d = {}
  for v, p in pairs(base) do d[v + res] = (d[v + res] or 0) + p * (1 - sk) end
  if sk > 0 then d[res] = (d[res] or 0) + sk end
  return d
end

local function clone(x)
  local y = {}
  for k, v in pairs(x) do y[k] = v end
  y.mul = { phys = x.mul and x.mul.phys or 1, spec = x.mul and x.mul.spec or 1 }
  y.guard = { phys = x.guard and x.guard.phys or 1, spec = x.guard and x.guard.spec or 1 }
  y.stages = {}
  for k, v in pairs(x.stages or {}) do y.stages[k] = v end
  return y
end

-- apply stage changes { atk, def, spe, spa, spd, acc, eva = delta } to a side copy; true when a raise (or, foe = true, any
-- change) took. The oracle's cells hold the stages as they stand: a change scales them by the ratio of the new to the old
local function restage(x, ch, foe)
  local took = false
  for stat, d in pairs(ch) do
    if stat == "acc" or stat == "eva" then
      local f = stat .. "_stage"
      local old = x[f] or 6
      local new = math.max(0, math.min(12, old + d))
      if new ~= old and (foe or d > 0) then took = true end
      x[f] = new
    else
      local old = x.stages[stat] or 6
      local new = math.max(0, math.min(12, old + d))
      if new ~= old and (foe or d > 0) then took = true end
      x.stages[stat] = new
      local r = ratio(new) / ratio(old)
      if stat == "atk" then x.mul.phys = x.mul.phys * r
      elseif stat == "spa" then x.mul.spec = x.mul.spec * r
      elseif stat == "def" then x.guard.phys = x.guard.phys / r
      elseif stat == "spd" then x.guard.spec = x.guard.spec / r
      elseif stat == "spe" then x.spe = math.max(1, math.floor((x.spe or 0) * r)) end
    end
  end
  return took
end

local SIDE_REFLECT, SIDE_LIGHTSCREEN, SIDE_SAFEGUARD, SIDE_MIST = 0x1, 0x2, 0x20, 0x100
M.STATUS1_ANY = 0xFF
M.FX_HAZE, M.FX_PROTECT = 25, 111 -- pret EFFECT_HAZE, EFFECT_PROTECT (Protect and Detect)
M.WEATHER_SAND, M.WEATHER_HAIL, M.ITEM_LEFTOVERS = 0x18, 0x80, 200 -- pret B_WEATHER_SANDSTORM, B_WEATHER_HAIL, ITEM_LEFTOVERS

--- a status move's line: the two sides as it leaves them from turn 2 on (u2, t2) and the chance it works, or nil and
--- "useless" (it would fail or change nothing) / "unmodelled" (Protect, Substitute, Spikes, Haze, Roar...: the native AI's)
---@param S table turn state
---@param cell table the status move's cell
---@return table|nil line
---@return string? "useless" or "unmodelled" when nil
function M.effect(S, cell)
  local us, them = S.us, S.them
  local e = cell.effect or 0
  local u2, t2 = clone(us), clone(them)
  local p = M.hit_chance(cell.acc or 100, us.acc_stage, them.eva_stage, e)
  local ab = them.ability
  local foe_status_ok = (them.status1 or 0) & M.STATUS1_ANY == 0 and (them.side_status or 0) & SIDE_SAFEGUARD == 0 and not them.sub
  -- a foe we surely outspeed takes the sleep or confusion before its own action this turn
  local from = M.first(cell.prio or 0, 0, us.spe or 0, them.spe or 0) == 1 and 1 or 2
  local marg = ab == AB.EARLY_BIRD and { 0.75, 0.25 } or M.SLEEP_MARG
  if M.SELF_UP[e] then
    p = 1
    if e == FX.CURSE and has_type(us, TY.GHOST) then return nil, "unmodelled" end
    if e == FX.BELLY_DRUM then
      if us.hp <= us.maxhp // 2 then return nil, "useless" end
      u2.hp = us.hp - us.maxhp // 2
    end
    if not restage(u2, M.SELF_UP[e], false) then return nil, "useless" end
  elseif M.FOE_DOWN[e] then
    if them.sub or (them.side_status or 0) & SIDE_MIST ~= 0 or ab == AB.CLEAR_BODY or ab == AB.WHITE_SMOKE then return nil, "useless" end
    local ch = {}
    for k, v in pairs(M.FOE_DOWN[e]) do
      if not ((k == "atk" and ab == AB.HYPER_CUTTER) or (k == "acc" and ab == AB.KEEN_EYE)) then ch[k] = v end
    end
    if not restage(t2, ch, true) then return nil, "useless" end
  elseif e == FX.SLEEP or e == FX.YAWN then
    if not foe_status_ok or ab == AB.INSOMNIA or ab == AB.VITAL_SPIRIT then return nil, "useless" end
    t2.sleep = { from = e == FX.YAWN and 3 or from, marg = marg }
  elseif e == FX.POISON or e == FX.TOXIC then
    if not foe_status_ok or ab == AB.IMMUNITY or has_type(them, TY.POISON) or has_type(them, TY.STEEL) then return nil, "useless" end
    t2.status1 = e == FX.TOXIC and M.STATUS_TOXIC or M.STATUS_POISON
  elseif e == FX.PARALYZE then
    if not foe_status_ok or ab == AB.LIMBER then return nil, "useless" end
    for _, t in ipairs(them.types or {}) do
      if S.chart and S.chart(cell.type or 0, t) == 0 then return nil, "useless" end -- Thunder Wave on a Ground type
    end
    t2.status1 = M.STATUS_PARALYSIS
    t2.spe = math.max(1, (them.spe or 0) // 4)
  elseif e == FX.WILL_O_WISP then
    if not foe_status_ok or ab == AB.WATER_VEIL or has_type(them, TY.FIRE) then return nil, "useless" end
    t2.status1 = M.STATUS_BURN
    if ab ~= AB.GUTS then t2.mul.phys = t2.mul.phys * 0.5 end
  elseif e == FX.CONFUSE or e == FX.SWAGGER or e == FX.FLATTER then
    if (them.conf or 0) > 0 or them.sub or (them.side_status or 0) & SIDE_SAFEGUARD ~= 0 or ab == AB.OWN_TEMPO then
      return nil, "useless"
    end
    t2.confuse = { from = from, marg = M.SLEEP_MARG }
    if e == FX.SWAGGER then restage(t2, { atk = 2 }, true) elseif e == FX.FLATTER then restage(t2, { spa = 1 }, true) end
  elseif e == FX.LEECH_SEED then
    if them.seeded or them.sub or has_type(them, TY.GRASS) then return nil, "useless" end
    t2.seeded = true
  elseif e == FX.REFLECT or e == FX.LIGHT_SCREEN then
    p = 1
    local bit = e == FX.REFLECT and SIDE_REFLECT or SIDE_LIGHTSCREEN
    if (us.side_status or 0) & bit ~= 0 then return nil, "useless" end
    if e == FX.REFLECT then u2.guard.phys = u2.guard.phys * 0.5 else u2.guard.spec = u2.guard.spec * 0.5 end
  elseif HEAL_MOVE[e] then
    p = 1
    if us.hp >= us.maxhp then return nil, "useless" end
    u2.hp = math.min(us.maxhp, us.hp + us.maxhp // 2)
  elseif e == FX.REST then
    p = 1
    local own = us.ability
    if us.hp >= us.maxhp or (us.status1 or 0) & M.STATUS_SLEEP ~= 0 or own == AB.INSOMNIA or own == AB.VITAL_SPIRIT then
      return nil, "useless"
    end
    u2.hp = us.maxhp
    if (us.status1 or 0) & M.STATUS_PARALYSIS ~= 0 then u2.spe = (us.spe or 0) * 4 end
    if (us.status1 or 0) & M.STATUS_BURN ~= 0 and own ~= AB.GUTS then u2.mul.phys = u2.mul.phys * 2 end
    u2.status1 = 0
    u2.sleep = { from = 2, marg = own == AB.EARLY_BIRD and { 1 } or { 1, 1 } }
  elseif e == M.FX_HAZE and K("U1") then
    -- Haze: every stage of both sides back to 0; weighed only when it undoes something (a raise of theirs, a drop of ours)
    p = 1
    local function reset(x, y)
      local ch = { acc = 6 - (x.acc_stage or 6), eva = 6 - (x.eva_stage or 6) }
      for _, k in ipairs({ "atk", "def", "spe", "spa", "spd" }) do ch[k] = 6 - ((x.stages or {})[k] or 6) end
      return restage(y, ch, true)
    end
    local ours, theirs = reset(us, u2), reset(them, t2)
    if not ours and not theirs then return nil, "useless" end
  else
    return nil, "unmodelled"
  end
  if (us.status1 or 0) & M.STATUS_PARALYSIS ~= 0 then p = p * 0.75 end
  p = p * (1 - M.skip(us, 1))
  return u2, t2, p
end

-- a damaging move's own effect (pret battle_move_effects.h, the secondaryEffectChance byte): the sides it leaves from
-- turn 2 on, the chance it takes (the move's, doubled by Serene Grace, times the hit chance) and the turn-1 flinch it brings, or
-- nil (none, or one that cannot take). Superpower and Overheat lower the user's stats every hit: chance 1
M.XS = false
M.AB.SHIELD_DUST, M.AB.SERENE_GRACE, M.AB.INNER_FOCUS, M.AB.MAGMA_ARMOR = 19, 32, 39, 40
M.SEC = {
  [2] = { foe = "poison" }, [77] = { foe = "poison" }, [209] = { foe = "poison" }, [202] = { foe = "toxic" },
  [4] = { foe = "burn" }, [125] = { foe = "burn" }, [200] = { foe = "burn" }, [5] = { foe = "freeze" },
  [6] = { foe = "paralyze" }, [152] = { foe = "paralyze" }, [76] = { foe = "confuse" },
  [31] = { flinch = true }, [146] = { flinch = true }, [150] = { flinch = true },
  [68] = { down = { atk = -1 } }, [69] = { down = { def = -1 } }, [70] = { down = { spe = -1 } }, [71] = { down = { spa = -1 } },
  [72] = { down = { spd = -1 } }, [73] = { down = { acc = -1 } }, [74] = { down = { eva = -1 } },
  [138] = { up = { def = 1 } }, [139] = { up = { atk = 1 } }, [140] = { up = { atk = 1, def = 1, spe = 1, spa = 1, spd = 1 } },
  [182] = { up = { atk = -1, def = -1 }, sure = true }, [204] = { up = { spa = -2 }, sure = true },
}
--- Models the secondary effect of a damaging move.
---@param S table turn state
---@param cell table the move's cell
---@return table|nil
function M.secondary(S, cell)
  local sec = M.SEC[cell.effect or 0]
  if not sec then return nil end
  local us, them = S.us, S.them
  local ab = them.ability
  local p = sec.sure and 1 or (cell.chance or 0) / 100
  if not sec.sure and us.ability == AB.SERENE_GRACE then p = math.min(1, p * 2) end
  if p <= 0 then return nil end
  p = p * M.hit_chance(cell.acc or 100, us.acc_stage, them.eva_stage, cell.effect)
  if p <= 0 then return nil end
  local u2, t2 = clone(us), clone(them)
  if sec.up then
    restage(u2, sec.up, true)
    return u2, t2, p
  end
  if them.sub or ab == AB.SHIELD_DUST then return nil end
  if sec.flinch then
    if ab == AB.INNER_FOCUS then return nil end
    return us, them, p, 1
  end
  if sec.down then
    if (them.side_status or 0) & SIDE_MIST ~= 0 or ab == AB.CLEAR_BODY or ab == AB.WHITE_SMOKE then return nil end
    local ch = {}
    for k, v in pairs(sec.down) do
      if not ((k == "atk" and ab == AB.HYPER_CUTTER) or (k == "acc" and ab == AB.KEEN_EYE)) then ch[k] = v end
    end
    if not restage(t2, ch, true) then return nil end
    return u2, t2, p
  end
  local f = sec.foe
  if f == "confuse" then
    if (them.conf or 0) > 0 or ab == AB.OWN_TEMPO then return nil end
    local from = M.first(cell.prio or 0, 0, us.spe or 0, them.spe or 0) == 1 and 1 or 2
    t2.confuse = { from = from, marg = M.SLEEP_MARG }
    return u2, t2, p
  end
  if (them.status1 or 0) & M.STATUS1_ANY ~= 0 or (them.side_status or 0) & SIDE_SAFEGUARD ~= 0 then return nil end
  if f == "poison" or f == "toxic" then
    if ab == AB.IMMUNITY or has_type(them, TY.POISON) or has_type(them, TY.STEEL) then return nil end
    t2.status1 = f == "toxic" and M.STATUS_TOXIC or M.STATUS_POISON
  elseif f == "burn" then
    if ab == AB.WATER_VEIL or has_type(them, TY.FIRE) then return nil end
    t2.status1 = M.STATUS_BURN
    if ab ~= AB.GUTS then t2.mul.phys = t2.mul.phys * 0.5 end
  elseif f == "freeze" then
    if ab == AB.MAGMA_ARMOR or has_type(them, TY.ICE) then return nil end
    t2.status1 = M.STATUS_FREEZE
  elseif f == "paralyze" then
    if ab == AB.LIMBER then return nil end
    t2.status1 = M.STATUS_PARALYSIS
    t2.spe = math.max(1, (them.spe or 0) // 4)
  end
  return u2, t2, p
end

M.U2_MIX = 0.5
--- Mixes a value with the mean over the oracle's replies.
---@param v number
---@param sum number sum over the replies
---@param n integer number of replies
---@return number
function M.reply_mix(v, sum, n)
  if not K("U2") or n <= 1 then return v end
  local mix = K("U2_MIX")
  return (1 - mix) * v + mix * sum / n
end

--- the material a race leaves: the expected HP fraction we keep when the duel ends (we knock them out, or KMAX turns pass)
--- less the fraction they keep. a = our knock-out turns on them (a.rem: their HP), b = theirs on us (b.rem: ours), both tracked;
--- f1 / fn as in M.race. The side that moves second in the knock-out turn takes that turn's hit first
--- `delay` (a switch: the newcomer's first turn is spent) shifts our turns as in M.race
---@param a table our knock-out turns, tracked
---@param b table their knock-out turns, tracked
---@param f1 number
---@param fn number
---@param us_max integer our max HP
---@param them_max integer their max HP
---@param delay? integer
---@return number
function M.material(a, b, f1, fn, us_max, them_max, delay)
  local kmax = K("KMAX")
  delay = delay or 0
  local ours, theirs = 0, 0
  local function at(rem, k) if k < 0 then k = 0 elseif k > kmax then k = kmax end return rem[k] end
  for i = 1, kmax do
    if a[i] > 0 then
      local t = i + delay -- the turn our i-th attack knocks them out
      local f = (t == 1 and delay == 0) and f1 or fn
      ours = ours + a[i] * (f * at(b.rem, t - 1) + (1 - f) * at(b.rem, t))
    end
    if b[i] > 0 then
      local f = (i == 1 and delay == 0) and f1 or fn
      theirs = theirs + b[i] * ((1 - f) * at(a.rem, i - 1 - delay) + f * at(a.rem, i - delay))
    end
  end
  ours = ours + a.later * b.rem[kmax]
  theirs = theirs + b.later * at(a.rem, kmax - delay)
  return ours / math.max(1, us_max) - theirs / math.max(1, them_max)
end

-- returns the line's score and its race: the same number unless XM weighs in the material (score = race + XM x material)
-- `fl`: the chance our turn-1 move makes them flinch when it lands first (their turn-1 action lost)
local function line(S, slot, u2, t2, only, fl)
  local us, them = S.us, S.them
  local xm = K("XM")
  local track = xm > 0
  local _, ud = sustained(u2, t2, usable(u2))
  local _, td = sustained(t2, u2, usable(t2))
  local first = slot and M.cell_hit(us.moves[slot], us, them) or M.hit(0, 0, 0)
  local a = M.ko_seq(them.hp, function(k)
    if k == 1 then return turn_dist(first, M.skip(us, 1), M.residual(t2, 1)) end
    return turn_dist(ud, M.skip(u2, k), M.residual(t2, k))
  end, track)
  local prio = slot and us.moves[slot].prio or 0
  local fn = M.first(0, 0, u2.spe or 0, t2.spe or 0)
  local v, sum, vr, sumr = math.huge, 0, 0, 0
  local cand = only and { only } or usable(them)
  if #cand == 0 then cand = { false } end
  for _, s in ipairs(cand) do
    local x = s and M.cell_hit(them.moves[s], them, us) or M.hit(0, 0, 0)
    local f1 = M.first(prio, s and them.moves[s].prio or 0, us.spe or 0, them.spe or 0)
    local sk1 = M.skip(t2, 1)
    if fl then sk1 = 1 - (1 - sk1) * (1 - f1 * fl) end
    local b = M.ko_seq(u2.hp, function(k)
      if k == 1 then return turn_dist(x, sk1, M.residual(u2, 1)) end
      return turn_dist(td, M.skip(t2, k), M.residual(u2, k))
    end, track)
    local w = M.race(a, b, f1, fn, 0)
    local r = w
    if track then w = w + xm * M.material(a, b, f1, fn, us.maxhp or u2.hp, them.maxhp or them.hp) end
    if w < v then v, vr = w, r end
    sum, sumr = sum + w, sumr + r
  end
  if not track then
    local m = M.reply_mix(v, sum, #cand)
    return m, m
  end
  return M.reply_mix(v, sum, #cand), M.reply_mix(vr, sumr, #cand)
end
M.line = line

-- Protect / Detect in singles: the turn blocks their hit while the residuals run (poison, burn, toxic, Leech Seed), then
-- `slot` (our best damaging move) from the field the turn leaves, with the clock one turn on (toxic, sleep, confusion counters).
-- Weighed only when their side takes a residual (else a blocked turn changes nothing the race sees) and never twice in a row (the
-- game halves its chance). A sleeping or paralysed user may lose the turn: then it is a turn spent under their hit
local function protect_line(S, slot)
  local us, them = S.us, S.them
  if us.protected_last then return nil end
  local rt, ru = M.residual(them, 1), M.residual(us, 1)
  if rt <= 0 then return nil end
  local u1, t1 = clone(us), clone(them)
  u1.hp, t1.hp = us.hp - ru, them.hp - rt
  local v, vr
  if u1.hp <= 0 then v = 0
  elseif t1.hp <= 0 then v = 1
  else
    for _, x in ipairs({ u1, t1 }) do
      local st = x.status1 or 0
      if st & M.STATUS_TOXIC ~= 0 then
        x.status1 = (st & ~M.STATUS_TOXIC_COUNTER) | (math.min(15, ((st & M.STATUS_TOXIC_COUNTER) >> 8) + 1) << 8)
      end
      local c = st & M.STATUS_SLEEP
      if c > 0 then x.status1 = (x.status1 & ~M.STATUS_SLEEP) | math.max(0, c - (x.ability == AB.EARLY_BIRD and 2 or 1)) end
      if (x.conf or 0) > 0 then x.conf = x.conf - 1 end
    end
    v, vr = line({ us = u1, them = t1, chart = S.chart }, slot, u1, t1)
  end
  vr = vr or v
  local p = 1 - M.skip(us, 1)
  if (us.status1 or 0) & M.STATUS_PARALYSIS ~= 0 then p = p * 0.75 end
  if p >= 1 then return v, vr end
  local s0, r0 = line(S, nil, us, them)
  return p * v + (1 - p) * s0, p * vr + (1 - p) * r0
end
M.protect_line = protect_line

-- the player's reply as our own model would play it from their seat (their moves, status lines included; no switch, no
-- item: we do not know their bench or bag). A line's value blends XP of the race against that reply with (1 - XP) of the minimax
-- one. Nil when nothing is predicted (no move to weigh, or inside a prediction)
M.XP = 0
local predicting = false
--- Predicts the foe's best reply to the current state.
---@param S table turn state
---@return table|nil
function M.predict(S)
  if predicting then return nil end
  predicting = true
  local ok, r = pcall(M.rank_moves, { us = S.them, them = S.us, chart = S.chart })
  predicting = false
  if not ok then error(r, 0) end
  local hit, st
  for _, m in ipairs(r) do if m.status then st = st or m else hit = hit or m end end
  if st and (not hit or st.score > hit.score + K("STATUS_GAIN")) then return st end
  return hit
end

-- our damaging move `slot` against a status reply of theirs: their turn 1 spent, the sides it leaves (ours u2, theirs t2) from
-- the turn on that it takes (a sleep from a faster foe can take our turn 1)
local function line_vs_status(S, slot, u2, t2)
  local us, them = S.us, S.them
  local _, ud = sustained(u2, t2, usable(u2))
  local _, td = sustained(t2, u2, usable(t2))
  local first = M.cell_hit(us.moves[slot], us, them)
  local a = M.ko_seq(them.hp, function(k)
    if k == 1 then return turn_dist(first, M.skip(u2, 1), M.residual(t2, 1)) end
    return turn_dist(ud, M.skip(u2, k), M.residual(t2, k))
  end)
  local b = M.ko_seq(u2.hp, function(k)
    if k == 1 then return turn_dist(M.hit(0, 0, 0), 0, M.residual(u2, 1)) end
    return turn_dist(td, M.skip(t2, k), M.residual(u2, k))
  end)
  local f1 = M.first(us.moves[slot].prio or 0, 0, us.spe or 0, them.spe or 0)
  local fn = M.first(0, 0, u2.spe or 0, t2.spe or 0)
  return M.race(a, b, f1, fn, 0)
end

-- the value of our line against the predicted reply `pr` (nil: none); our status lines only against a damaging reply
local function predicted(S, slot, u2, t2, pr)
  if not pr then return nil end
  if not pr.status then return line(S, slot, u2, t2, pr.slot) end
  if not slot then return nil end
  local SS = { us = S.them, them = S.us, chart = S.chart }
  local tu2, tt2, p = M.effect(SS, S.them.moves[pr.slot])
  if not tu2 then return nil end
  return p * line_vs_status(S, slot, tt2, tu2) + (1 - p) * line_vs_status(S, slot, S.us, S.them)
end

--- the move choice: { slot, value, dmg (expected fraction of their HP this turn), status (a status move) } of each weighed move,
--- best first; the second return says whether a status move the model does not hold was left out
---@param S table turn state
---@return table[] moves best first
---@return boolean unmodelled
function M.rank_moves(S)
  local us, them = S.us, S.them
  local out, unmodelled, spent = {}, false, nil
  local u1, prot = K("U1"), nil
  local xp = K("XP")
  local pr = xp > 0 and M.predict(S) or nil
  local function blend(v, r, pv)
    if not pv then return v, r end
    return (1 - xp) * v + xp * pv, (1 - xp) * r + xp * pv
  end
  for s = 0, 3 do
    local c = us.moves and us.moves[s]
    if c and c.move ~= 0 and c.legal ~= false then
      if u1 and not c.calc and (c.effect or 0) == M.FX_PROTECT then
        prot = prot or s -- weighed below, against the best damaging move
      elseif c.calc then
        if not SKIP[c.effect or 0] then
          local d = M.cell_hit(c, us, them)
          local dmg = mean(d) / math.max(1, them.hp)
          local v, r = line(S, s, us, them)
          if K("XS") then
            local u2, t2, p, fl = M.secondary(S, c)
            if u2 then
              local v2, r2 = line(S, s, u2, t2, nil, fl)
              v, r = p * v2 + (1 - p) * v, p * r2 + (1 - p) * r
            end
          end
          if pr then v, r = blend(v, r, (predicted(S, s, us, them, pr))) end
          out[#out + 1] = { slot = s, value = r, score = v + M.CHIP_W * math.min(1, dmg), dmg = dmg }
        end
      elseif not M.FIXED[c.effect or 0] then
        local u2, t2, p = M.effect(S, c)
        if u2 then
          if not spent then spent = table.pack(line(S, nil, us, them)) end
          local v, r = line(S, nil, u2, t2)
          v, r = p * v + (1 - p) * spent[1], p * r + (1 - p) * spent[2]
          if pr and not pr.status then
            local pv = p * line(S, nil, u2, t2, pr.slot) + (1 - p) * line(S, nil, us, them, pr.slot)
            v, r = blend(v, r, pv)
          end
          out[#out + 1] = { slot = s, value = r, score = v, dmg = 0, status = true }
        elseif t2 == "unmodelled" then
          unmodelled = true
        end
      end
    end
  end
  if prot then
    local top
    for _, m in ipairs(out) do if not m.status and (not top or m.score > top.score) then top = m end end
    local v, r
    if top then v, r = protect_line(S, top.slot) end
    if v then out[#out + 1] = { slot = prot, value = r, score = v, dmg = 0, status = true, protect = true }
    else unmodelled = true end
  end
  table.sort(out, function(x, y)
    if math.abs(x.score - y.score) > 1e-9 then return x.score > y.score end
    if math.abs(x.dmg - y.dmg) > 1e-9 then return x.dmg > y.dmg end
    return x.slot < y.slot
  end)
  return out, unmodelled
end

--- Extreme+'s choice for this turn (see the header); `why` says what was weighed
---@param S table turn state
---@return table|nil decision `{ kind, ... }`, nil leaves it to the native AI
---@return string why
function M.choose(S)
  local moves, unmodelled = M.rank_moves(S)
  local hit, st
  for _, m in ipairs(moves) do
    if m.status then st = st or m else hit = hit or m end
  end
  -- a status move only when its line beats the best damaging move's clearly (the model's noise would otherwise pick it)
  local best = hit
  if K("WORST") then for _, m in ipairs(moves) do if not m.status then best = m end end; st = nil end -- the bench's floor only)
  -- the scores: the races unless XM weighs in the material (a status move's damage share is 0, CHIP_W 0: the race either way)
  if st and (not hit or st.score > hit.score + K("STATUS_GAIN")) then best = st end
  local out, why
  if best then
    out = { kind = "move", slot = best.slot, value = best.value, protect = best.protect }
    why = string.format("%s %d %.3f", best.status and "status" or "move", best.slot, best.value)
  end
  -- an item: the turn is spent, the HP healed before their hit
  if S.items and S.us.hp < S.us.maxhp then
    for _, it in ipairs(S.items) do
      local heal = M.HEAL[it.id]
      if heal then
        local u2 = clone(S.us)
        u2.hp = math.min(S.us.maxhp, S.us.hp + heal)
        if it.id == M.ITEM.FULL_RESTORE then
          if (S.us.status1 or 0) & M.STATUS_PARALYSIS ~= 0 then u2.spe = (S.us.spe or 0) * 4 end
          u2.status1, u2.conf = 0, 0
        end
        local _, v = line(S, nil, u2, S.them)
        if v > (out and out.value or 0) + K("ITEM_GAIN") then
          out, why = { kind = "item", slot = it.slot, id = it.id, value = v }, string.format("item %d %.3f", it.id, v)
        end
      end
    end
  end
  -- a voluntary switch: only out of a lost race, into a clearly better one, and not right after one (the estimate of the
  -- bench and the oracle's cells can disagree both ways, and the two mons would trade places every turn). A mon with no
  -- damaging move left is the native AI's (its status moves, Struggle): switching it out every time it comes in was a
  -- ping-pong that ran a stall battle out (FireRed trainer 616)
  -- a mon with no damaging move and no modelled line weighs a switch too, against the turn spent under their hit, into a
  -- bench mon that has a damaging move (the ping-pong above came from switching back into a mon with none)
  local u1 = K("U1") and not hit and not out and S.bench and not S.just_switched
  local stay = u1 and select(2, line(S, nil, S.us, S.them)) or nil
  if S.bench and (out or u1) and not S.just_switched and (u1 or out.value < K("SWITCH_BELOW")) then
    for _, mon in ipairs(S.bench) do
      local v = (not u1 or #usable(mon) > 0) and select(2, M.bench_value(S, mon, true)) or -1
      if v > (out and out.value or stay or 0) + K("SWITCH_GAIN") then
        out, why = { kind = "switch", idx = mon.idx, value = v }, string.format("switch %d %.3f", mon.idx, v)
      end
    end
  end
  if not hit and (not out or out.value < K("DEFER_BELOW")) then return nil, "no damaging move" end
  if out.value < K("DEFER_BELOW") and unmodelled then return nil, "lost race, a status move to weigh" end
  return out, why
end

--- the replacement after a knock-out: the bench mon with the best race (no free hit), or nil when none is left
---@param S table turn state
---@return table|nil
function M.replacement(S)
  local best, bv
  for _, mon in ipairs(S.bench or {}) do
    local v = M.bench_value(S, mon, false) -- the score: XM weighs the material in
    if not best or v > bv + 1e-9 then best, bv = mon.idx, v end
  end
  return best, bv
end

--- pret CalculateBaseDamage (no held item, weather, screen, ability or burn) * STAB * type: the top roll of a mon not on the field.
--- att { level, atk, spa, types }, def { def, spd, types }, mv { power, type }, chart(atk_type, def_type) -> 0/5/10/20
---@param att table `{ level, atk, spa, types }`
---@param def table `{ def, spd, types }`
---@param mv table `{ power, type, split }`
---@param chart function type chart lookup
---@return integer
function M.estimate(att, def, mv, chart)
  if (mv.power or 0) < 2 then return 0 end
  -- TYPE_MYSTERY and above: the special types; a move with a split (mv.split 0 physical, 1 special) is read by it
  local special
  if mv.split ~= nil then special = mv.split == 1 else special = mv.type >= 9 end
  local a, d = special and att.spa or att.atk, special and def.spd or def.def
  if d < 1 then d = 1 end
  local dmg = ((2 * att.level // 5 + 2) * mv.power * a // d) // 50 + 2
  if mv.type == att.types[1] or mv.type == att.types[2] then dmg = dmg * 15 // 10 end
  for i, t in ipairs(def.types) do
    if i == 1 or t ~= def.types[1] then
      local m = chart(mv.type, t)
      if m then dmg = dmg * m // 10 end
    end
  end
  return dmg
end

-- the ROM's gTypeEffectiveness (attacker type, defender type, multiplier triples, 0xFE before the Foresight ones, 0xFF last) as
-- a lookup; read8(i) reads byte i of the table
-- rules.fairy (the Fairy type id): the Gen 6+ chart over the Gen 3 table: Steel stops resisting Ghost and Dark, and Fairy
-- comes in (attacking: x2 Fighting Dragon Dark, x0.5 Fire Poison Steel; defending: x2 Poison Steel, x0.5 Fighting Bug Dark, x0 Dragon).
-- CFRU's own chart is not read from the image (its gTypeEffectiveness symbol is the stale Gen 3 table): this is the published rule
local GEN6 = { [TY.GHOST * 256 + TY.STEEL] = 10, [17 * 256 + TY.STEEL] = 10 }
--- Builds the type-effectiveness lookup from the ROM's table.
---@param read8 function reads byte i of the table
---@param rules? table rule set (adds the Fairy type when set)
---@return function lookup(attacker_type, defender_type) returning a multiplier x10 or nil
function M.chart(read8, rules)
  local t = {}
  local i = 0
  while i < 3 * 200 do
    local a = read8(i)
    if a == 0xFF then break end
    if a ~= 0xFE then t[a * 256 + read8(i + 1)] = read8(i + 2) end
    i = i + 3
  end
  local F = rules and rules.fairy
  if not F then return function(at, dt) return t[at * 256 + dt] end end
  for k, v in pairs(GEN6) do t[k] = v end
  for _, dt in ipairs({ 1, 16, 17 }) do t[F * 256 + dt] = 20 end
  for _, dt in ipairs({ 10, 3, 8 }) do t[F * 256 + dt] = 5 end
  for _, at in ipairs({ 3, 8 }) do t[at * 256 + F] = 20 end
  for _, at in ipairs({ 1, 6, 17 }) do t[at * 256 + F] = 5 end
  t[16 * 256 + F] = 0
  return function(at, dt) return t[at * 256 + dt] end
end

-- ---- doubles: one joint choice for the two AI battlers
-- A one-turn model, not a race: each joint pick (a move and its target per battler, Protect, Helping Hand) is worth the chance it
-- knocks each foe out this turn (both hits summed, the foe weighed by how hard it hits us), a little for the damage short of
-- that, the chance a battler that protects would have been knocked out, minus what a spread move does to the partner.
-- P = { ai = { [b] = A }, foes = { [b] = F } } (live battlers only)
--   A = { b, hp, maxhp, status1, acc_stage, eva_stage, protected_last, moves = { [slot] = { move, effect, acc, prio, legal,
--         target (MOVE_TARGET_*) } }, vs = { [target battler] = { [slot] = cell (dmg, flags, calc, type, effect, acc) } } }
--   F = { b, hp, maxhp, status1, acc_stage, eva_stage, vs = { [AI battler] = { [slot] = cell } } }
-- Returns { [b] = { kind = "move", slot, target, value, why } | { kind = "native", why } }
M.TARGET = { SELECTED = 0, DEPENDS = 1, USER_OR_SELECTED = 2, RANDOM = 4, BOTH = 8, USER = 0x10, FOES_AND_ALLY = 0x20 }
M.FX.PROTECT, M.FX.HELPING_HAND = 111, 176
M.PAIR = { CHIP = 0.25, PROTECT = 0.8, ALLY_KO = 1.5, ALLY_CHIP = 0.5, HELP = 1.5,
  -- the turn order (ORDER = 1 on, 0 = the order-blind model): a battler a faster foe knocks out first never hits, and a foe
  -- knocked out before it moves deals nothing this turn (PREVENT x its best hit's share of our HP)
  -- on: measured better with it than without
  ORDER = 1, PREVENT = 0.5 }
-- the second turn: a foe a joint pick leaves standing is worth XD x the chance our two battlers' best hits knock it out next
-- turn (focus: damage on a foe already low counts more than the same damage spread). 0 = the one-turn model (the profile "legacy")
M.XD = 0

-- the damage of several hits summed, capped at hp: { [dmg] = p }
local function sum_capped(dists, hp)
  local cur = { [0] = 1 }
  for _, d in ipairs(dists) do
    local nxt, nc, nd = {}, 0, 0
    for _ in pairs(d) do nd = nd + 1 end
    for a, p in pairs(cur) do
      nc = nc + 1
      for v, q in pairs(d) do
        local s = math.min(hp, a + v)
        nxt[s] = (nxt[s] or 0) + p * q
      end
    end
    cur = nxt
    M.tick(nc * nd)
  end
  return cur
end

-- a battler's options: { slot, target, hits = { [battler] = dist }, protect, help }
local function pair_options(P, a)
  local out = {}
  local ally
  for b in pairs(P.ai) do if b ~= a.b then ally = P.ai[b] end end
  local foes = {}
  for b in pairs(P.foes) do foes[#foes + 1] = b end
  table.sort(foes)
  for s = 0, 3 do
    local c = a.moves[s]
    if c and c.move ~= 0 and c.legal ~= false then
      local e, tg = c.effect or 0, c.target or 0
      if e == M.FX.PROTECT and not a.protected_last then
        out[#out + 1] = { slot = s, target = a.b, protect = true, hits = {} }
      elseif e == M.FX.HELPING_HAND and ally then
        out[#out + 1] = { slot = s, target = a.b, help = true, hits = {} }
      elseif not SKIP[e] then
        local function dist(t)
          local cell = a.vs[t] and a.vs[t][s]
          local def = P.foes[t] or P.ai[t]
          if not cell or not cell.calc or not def then return nil end
          return M.cell_hit(cell, a, def)
        end
        if tg & (M.TARGET.BOTH | M.TARGET.FOES_AND_ALLY) ~= 0 then
          local o = { slot = s, target = foes[1], hits = {}, spread = true }
          for _, t in ipairs(foes) do o.hits[t] = dist(t) end
          if tg & M.TARGET.FOES_AND_ALLY ~= 0 and ally then o.hits[ally.b] = dist(ally.b) end
          if next(o.hits) and o.hits[foes[1]] then out[#out + 1] = o end
        elseif tg == M.TARGET.SELECTED or tg == M.TARGET.RANDOM or tg == M.TARGET.USER_OR_SELECTED then
          for _, t in ipairs(foes) do
            local d = dist(t)
            if d and mean(d) > 0 then out[#out + 1] = { slot = s, target = t, hits = { [t] = d } } end
          end
        end
      end
    end
  end
  return out
end

-- the chance a foe's best hit this turn knocks battler `a` out, and its best hit's expected share of a's HP
local function threat(F, a)
  local best, share = 0, 0
  for s = 0, 3 do
    local cell = F.vs[a.b] and F.vs[a.b][s]
    if cell and cell.calc then
      local d = M.cell_hit(cell, F, a)
      local p = 0
      for v, q in pairs(d) do if v >= a.hp then p = p + q end end
      if p > best then best = p end
      share = math.max(share, math.min(1, mean(d) / math.max(1, a.hp)))
    end
  end
  return best, share
end
M.threat = threat

-- a hit distribution that lands only with chance p (the attacker may be down before it moves)
local function scaled(d, p)
  if p >= 1 then return d end
  local o = {}
  for v, q in pairs(d) do o[v] = (o[v] or 0) + q * p end
  o[0] = (o[0] or 0) + (1 - p)
  return o
end

--- Joint choice for the two AI battlers of a doubles side.
---@param P table `{ ai, foes }`, live battlers only
---@return table<integer, table> decision per battler
function M.choose_pair(P)
  local out, opts, ids = {}, {}, {}
  for b, a in pairs(P.ai) do
    local o = pair_options(P, a)
    local hit = false
    for _, x in ipairs(o) do if not x.protect and not x.help then hit = true end end
    -- a battler with no damaging move still joins the joint plan with its Protect or Helping Hand, where it has one
    if hit or (K("U4") and #o > 0) then opts[b] = o; ids[#ids + 1] = b else out[b] = { kind = "native", why = "no damaging move" } end
  end
  table.sort(ids)
  if #ids == 0 then return out end
  -- what each foe threatens: its weight as a target; what each of ours risks: the worth of a Protect
  local w, risk = {}, {}
  for fb, F in pairs(P.foes) do
    local t = 0
    for _, a in pairs(P.ai) do t = math.max(t, threat(F, a)) end
    w[fb] = 1 + t
  end
  for b, a in pairs(P.ai) do
    local keep = 1
    for _, F in pairs(P.foes) do keep = keep * (1 - threat(F, a)) end
    risk[b] = 1 - keep
  end
  -- the turn order: acts[b] = the chance our battler moves before a faster foe knocks it out (each foe aims at one of ours:
  -- an even split, it does not read our choice); share[f] = the foe's best hit as a share of our HP, what knocking it out first saves
  local acts, share, nai = {}, {}, 0
  for _ in pairs(P.ai) do nai = nai + 1 end
  for b, a in pairs(P.ai) do
    local keep = 1
    if M.PAIR.ORDER ~= 0 and a.spe then
      for _, F in pairs(P.foes) do
        if F.spe then keep = keep * (1 - M.first(0, 0, F.spe, a.spe) * threat(F, a) / nai) end
      end
    end
    acts[b] = keep
  end
  for fb, F in pairs(P.foes) do
    local sh = 0
    for _, a in pairs(P.ai) do local _, x = threat(F, a); sh = math.max(sh, x) end
    share[fb] = sh
  end
  -- tail[f][x] = the chance our battlers' best hits next turn (each its strongest move by the mean, summed) take x or more
  local xd, tail = K("XD"), {}
  if xd > 0 then
    for fb, F in pairs(P.foes) do
      local ds = {}
      for _, b in ipairs(ids) do
        local A, bd, bm = P.ai[b], nil, 0
        for s = 0, 3 do
          local c = A.moves[s]
          local cell = A.vs[fb] and A.vs[fb][s]
          if c and c.move ~= 0 and c.legal ~= false and not SKIP[c.effect or 0] and cell and cell.calc then
            local d = M.cell_hit(cell, A, F)
            local m = mean(d)
            if m > bm then bd, bm = d, m end
          end
        end
        if bd then ds[#ds + 1] = bd end
      end
      local s = sum_capped(ds, F.hp)
      local t, acc = {}, 0
      for x = F.hp, 0, -1 do acc = acc + (s[x] or 0); t[x] = acc end
      M.tick(F.hp)
      tail[fb] = t
    end
  end
  local function value(picks)
    M.tick(M.PAIR_UNITS) -- the bookkeeping of one joint pick, beside its counted sums
    local helped = {}
    for _, x in ipairs(picks) do if x.o.help then for _, y in ipairs(picks) do if y ~= x then helped[y.b] = true end end end end
    local v = 0
    local on, quick = {}, {}
    for _, x in ipairs(picks) do
      if x.o.protect then v = v + M.PAIR.PROTECT * risk[x.b] end
      for t, d in pairs(x.o.hits) do
        d = scaled(d, acts[x.b])
        local A, F = P.ai[x.b], P.foes[t]
        if M.PAIR.ORDER ~= 0 and F and A.spe and F.spe then quick[t] = math.max(quick[t] or 0, M.first(0, 0, A.spe, F.spe)) end
        if helped[x.b] then
          local h = {}
          for k, p in pairs(d) do local k2 = math.floor(k * M.PAIR.HELP); h[k2] = (h[k2] or 0) + p end
          d = h
        end
        on[t] = on[t] or {}
        on[t][#on[t] + 1] = d
      end
    end
    for t, ds in pairs(on) do
      local def = P.foes[t] or P.ai[t]
      local s = sum_capped(ds, def.hp)
      local ko, m = s[def.hp] or 0, mean(s)
      if P.foes[t] then
        v = v + w[t] * (ko + M.PAIR.CHIP * (1 - ko) * m / math.max(1, def.hp))
        if xd > 0 then
          local tl, p2, n = tail[t], 0, 0
          for d, q in pairs(s) do
            if d < def.hp then p2 = p2 + q * tl[def.hp - d]; n = n + 1 end
          end
          M.tick(n)
          v = v + w[t] * xd * p2
        end
        if quick[t] then v = v + M.PAIR.PREVENT * ko * quick[t] * share[t] end
      else
        v = v - M.PAIR.ALLY_KO * ko - M.PAIR.ALLY_CHIP * m / math.max(1, def.hp) -- the partner, from a spread move
      end
    end
    -- a foe no pick hits this turn: its whole HP for next turn's hits
    if xd > 0 then for fb, F in pairs(P.foes) do if not on[fb] then v = v + w[fb] * xd * tail[fb][F.hp] end end end
    return v
  end
  local best, bv
  local b1, b2 = ids[1], ids[2]
  for _, o1 in ipairs(opts[b1]) do
    if b2 then
      for _, o2 in ipairs(opts[b2]) do
        if not (o1.help and o2.help) then
          local v = value({ { b = b1, o = o1 }, { b = b2, o = o2 } })
          if not best or v > bv + 1e-9 then best, bv = { o1, o2 }, v end
        end
      end
    elseif not o1.help then
      local v = value({ { b = b1, o = o1 } })
      if not best or v > bv + 1e-9 then best, bv = { o1 }, v end
    end
  end
  if not best then
    for _, b in ipairs(ids) do out[b] = { kind = "native", why = "no joint pick" } end
    return out
  end
  for i, b in ipairs(ids) do
    local o = best[i]
    local tag = o.protect and "protect" or o.help and "help" or o.spread and "spread" or "move"
    out[b] = { kind = "move", slot = o.slot, target = o.target, value = bv,
      why = string.format("pair %s %d->%d %.3f", tag, o.slot, o.target, bv) }
  end
  return out
end

return M
