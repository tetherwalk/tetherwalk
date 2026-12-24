-- SPDX-License-Identifier: GPL-3.0-or-later

-- Lib/tune.lua, the per-level AI knobs (the hash draw, the legality of a forced move, the blunder pick, the flag mix, the
-- table loader and the per-battle tuner over a fake memory).
local tune = require("lib.tune")
local F = require("test.fake")
local T = {}

-- ---- the draw
function T.u01_is_a_pure_function_of_its_inputs()
  local a = tune.u01(245, 3, 1, 0, 3401)
  assert(a == tune.u01(245, 3, 1, 0, 3401), "same inputs, same draw")
  assert(a >= 0 and a < 1, "in [0, 1)")
  assert(a ~= tune.u01(245, 4, 1, 0, 3401) and a ~= tune.u01(246, 3, 1, 0, 3401) and a ~= tune.u01(245, 3, 3, 0, 3401)
    and a ~= tune.u01(245, 3, 1, 1, 3401) and a ~= tune.u01(245, 3, 1, 0, 3402), "every input moves the draw")
  assert(tune.u01(0, 0, 0, 0, 0) == 0, "all-zero inputs hash to 0")
  assert(math.abs(tune.u01(1, 1, 1, 1, 1) - 0.4607374982) < 1e-9 and math.abs(a - 0.9787663517) < 1e-9, "the arithmetic is the T0 probe's")
end

function T.u01_is_close_to_uniform()
  local n, sum, bins = 20000, 0, {}
  for i = 1, 10 do bins[i] = 0 end
  for i = 1, n do
    local u = tune.u01(1 + i % 700, 1 + i // 700, 1 + (i % 2) * 2, i % 7, 3401)
    sum = sum + u
    local k = math.floor(u * 10) + 1
    bins[k] = bins[k] + 1
  end
  assert(math.abs(sum / n - 0.5) < 0.01, "mean " .. sum / n)
  for i = 1, 10 do assert(math.abs(bins[i] / n - 0.1) < 0.012, "bin " .. i .. " holds " .. bins[i] / n) end
end

function T.u01_takes_no_memory()
  -- the draw is a function of numbers alone: no game read, so the game's random stream is untouched
  assert(debug.getinfo(tune.u01, "u").nparams == 5)
end

-- ---- the flag mix
function T.mix_flags_mixes_category_a_only()
  assert(tune.mix_flags(0x101, 0.5, 0.2) == 0x107, "u < h: own | 7")
  assert(tune.mix_flags(0x101, 0.5, 0.7) == 0x101, "u >= h: own")
  assert(tune.mix_flags(0x107, 0.5, 0.2) == 0x107, "category B (already 7): untouched")
  assert(tune.mix_flags(0x101, 0, 0.0) == 0x101, "h = 0 writes nothing")
  assert(tune.mix_flags(0x101, 1, 0.99) == 0x107 and tune.mix_flags(0x107, 1, 0.5) == 0x107, "h = 1 is Hard's flags (T2: tweaks.lua leaves them to the tuner)")
  assert(tune.mix_flags(0, 0.99, 0.5) == 7, "no flags at all is category A")
end

-- ---- the table
local TBL = { version = 3, singles = { easy = { s = 0.4 }, hard = { h = 0.9 }, extreme = { q = 1.5, short = true } }, doubles = {} }
function T.values_reads_a_row_and_clamps()
  local v = tune.values(TBL, "singles", "easy")
  assert(v.s == 0.4 and v.h == 0 and v.q == 0 and not v.short)
  assert(tune.values(TBL, "singles", "extreme").q == 1 and tune.values(TBL, "singles", "extreme").short)
  assert(tune.values(TBL, "doubles", "easy") == nil and tune.values(TBL, "singles", "nope") == nil and tune.values(nil, "singles", "easy") == nil)
  assert(tune.values({ singles = { x = { s = "no", h = -3 } } }, "singles", "x").h == 0, "garbage reads as 0")
  assert(tune.is_zero(nil) and tune.is_zero({ s = 0, h = 0, q = 1 }) and not tune.is_zero({ s = 0.1, h = 0, q = 0 }))
end

local function rec_of(id) return id == "bpee" and { id = "bpee" } or { id = id, dir = id } end

function T.load_gives_a_rom_its_own_table_and_never_a_fallback()
  assert(tune.load(nil) == nil)
  -- a language ROM or a hack: its own folder only. The root file (English Emerald's) must never answer for it, even with the ROM routed
  -- (the router's fallback is for require("data.X") alone)
  local romselect = require("lib.romselect")
  local was = romselect.current
  romselect.route(rec_of("rr41"))
  local none, folder = tune.load(rec_of("rr41")), tune.load({ id = "nosuch", dir = "nosuch" })
  romselect.route(was)
  assert(none == nil and folder == nil, "no table of its own is no table")
  assert(tune.load({ id = "someother", dir = nil }) == nil, "a ROM with no folder is bpee only")
  local t = tune.load({ id = "bpee", dir = nil })
  assert(type(t) == "table" and t.version, "English Emerald's table (lua/data/tune.lua)")
end

function T.load_reads_a_folder_file()
  package.preload["data.x.tune"] = function() return { version = 7, singles = {}, doubles = {} } end
  local t = tune.load({ id = "x", dir = "x" })
  package.preload["data.x.tune"], package.loaded["data.x.tune"] = nil, nil
  assert(t and t.version == 7)
  package.preload["data.x.tune"] = function() return 5 end
  t = tune.load({ id = "x", dir = "x" })
  package.preload["data.x.tune"], package.loaded["data.x.tune"] = nil, nil
  assert(t == nil, "a file that is no table is no table")
end

-- A table without the `tuned` marker is the neutral placeholder (nothing changes); a tuned one carries calibrated values in range
-- Every translated dump and English revision plays its family's calibration
-- from its own folder (tools/tune-table.mjs COPIES); no hack has a table
local COPIES = { bpes = "bpee", bpef = "bpee", bped = "bpee", bpei = "bpee",
  bpre1 = "bpre", bprs = "bpre", bprf = "bpre", bprd = "bpre", bpri = "bpre",
  bpge = "bpre", bpge1 = "bpre", bpgs = "bpre", bpgf = "bpre", bpgd = "bpre", bpgi = "bpre" }

function T.shipped_tables_are_neutral_or_tuned()
  local rec = { bpee = { id = "bpee" }, bpre = { id = "bpre", dir = "bpre" } }
  for id in pairs(COPIES) do rec[id] = rec_of(id) end
  for id, r in pairs(rec) do
    local t = tune.load(r)
    assert(t, id .. " ships a tune table")
    for _, mode in ipairs({ "singles", "doubles" }) do
      for lv, row in pairs(t[mode]) do
        local where = id .. " " .. mode .. " " .. lv
        if tune.is_tuned(t) then
          assert((row.s or 0) >= 0 and (row.s or 0) <= 2 and (row.h or 0) >= 0 and (row.h or 0) <= 1 and (row.q == nil or (row.q >= 0 and row.q <= 1)), where .. ": in range")
        else
          assert((row.s or 0) == 0 and (row.h or 0) == 0, where .. ": a placeholder changes nothing")
          assert(row.q == nil or row.q == 1, where .. ": q is 1 (today's search) or absent")
        end
      end
    end
  end
end

-- ---- the blunder pick
local function legal(a, b, c, d) return { [0] = a, b, c, d } end
local POW = { [0] = 40, 90, 0, 60 }
local power = function(slot) return POW[slot] end

function T.pick_leaves_the_native_move_when_the_gate_stays_shut()
  assert(tune.pick(0, legal(true, true, true, true), power, 0.0, 0.0, 0.0) == nil, "s = 0 never replaces")
  assert(tune.pick(0.4, legal(true, true, true, true), power, 0.4, 0.0, 0.0) == nil, "u1 >= s: native")
  assert(tune.pick(0.4, legal(true, true, true, true), power, 0.39, 0.9, 0.0) ~= nil, "u1 < s: a blunder")
  assert(tune.pick(1, legal(true, true, true, true), power, 0.999, 0.9, 0.0) ~= nil, "s = 1: every decision")
  assert(tune.pick(2, legal(true, true, true, true), power, 0.999, 0.999, 0.0) == 2, "s = 2: always the weakest")
end

function T.pick_uses_only_legal_moves()
  local l = legal(true, false, true, true)
  local seen = {}
  for i = 0, 99 do
    local slot, how = tune.pick(1, l, power, 0, 0.999, i / 100)
    assert(how == "random" and l[slot], "random pick " .. tostring(slot))
    seen[slot] = true
  end
  assert(seen[0] and seen[2] and seen[3] and not seen[1], "uniform over the legal slots")
  assert(tune.pick(1, legal(false, false, false, false), power, 0, 0, 0) == nil, "no legal move: the game's choice stands")
end

function T.pick_weakest_takes_the_lowest_power_and_the_lowest_slot_on_a_tie()
  assert(tune.pick(2, legal(true, true, true, true), power, 0, 0, 0) == 2, "status move counts as 0")
  assert(tune.pick(2, legal(true, true, false, true), power, 0, 0, 0) == 0, "the weakest legal one")
  assert(tune.pick(2, legal(true, true, true, true), function() return 50 end, 0, 0, 0) == 0, "ties go to the lowest slot")
  -- s between 1 and 2: the weakest with probability s - 1
  local _, how = tune.pick(1.5, legal(true, true, true, true), power, 0, 0.49, 0.5)
  assert(how == "weakest")
  _, how = tune.pick(1.5, legal(true, true, true, true), power, 0, 0.51, 0.5)
  assert(how == "random")
end

-- ---- the legality of a move, over a fake battle
local AD = { mons = 0x02024084, moves = 0x08300000, disable = 0x020242BC, bstruct = 0x0202449C, lastMoves = 0x02024248,
  statuses3 = 0x020242AC, absent = 0x02024210, bufA = 0x02023064, bufB = 0x02023364 + 0x1000, comm = 0x02024332, exec = 0x020239FC,
  mainFunc = 0x03005D04, turnSel = 0x0803BE75, outcome = 0x0202433A, partyIdx = 0x0202406E, trainers = 0x08310030, rng = 0x03005D80,
  typeFlags = 0x02022FEC, link = 2 }
local BM, DIS = tune.BM, tune.DISABLE

local function battle()
  local mem = F.mem()
  mem.write32(AD.bstruct, 0x02030000) -- the pointer: a free spot of the fake
  -- battler 1: four moves 10..13, 20 PP each; move powers 40, 90, 0, 60
  local m = AD.mons + 1 * BM.bytes
  for s = 0, 3 do mem.write16(m + BM.moves + s * 2, 10 + s); mem.write8(m + BM.pp + s, 20) end
  mem.write16(m + BM.hp, 100)
  for i = 0, 3 do
    mem.write8(AD.moves + (10 + i) * tune.MOVE.bytes + tune.MOVE.power, POW[i])
    mem.write8(AD.moves + (10 + i) * tune.MOVE.bytes + tune.MOVE.target, tune.TARGET_SELECTED)
  end
  -- battler 0: the foe, with moves 30..33
  local f = AD.mons + 0 * BM.bytes
  for s = 0, 3 do mem.write16(f + BM.moves + s * 2, 30 + s) end
  mem.write16(f + BM.hp, 100)
  return mem, m
end
local function sl(ok) return string.format("%s%s%s%s", ok[0] and 1 or 0, ok[1] and 1 or 0, ok[2] and 1 or 0, ok[3] and 1 or 0) end

function T.legal_all_moves_when_nothing_blocks()
  local mem = battle()
  assert(sl(tune.legal_moves(mem, AD, 1, false)) == "1111")
end

function T.legal_refuses_an_empty_slot_and_a_spent_move()
  local mem, m = battle()
  mem.write16(m + BM.moves + 3 * 2, 0)
  mem.write8(m + BM.pp + 1, 0)
  assert(sl(tune.legal_moves(mem, AD, 1, false)) == "1010")
end

function T.legal_refuses_disable_encore_and_choice()
  local mem, m = battle()
  local d = AD.disable + 1 * DIS.bytes
  mem.write16(d + DIS.disabledMove, 11)
  assert(sl(tune.legal_moves(mem, AD, 1, false)) == "1011", "disabled")
  mem.write16(d + DIS.disabledMove, 0)
  mem.write16(d + DIS.encoredMove, 12)
  assert(sl(tune.legal_moves(mem, AD, 1, false)) == "0010", "encored: only that move")
  mem.write16(d + DIS.encoredMove, 0)
  mem.write16(0x02030000 + tune.BS.choicedMove + 1 * 2, 13)
  assert(sl(tune.legal_moves(mem, AD, 1, false)) == "0001", "choice-locked")
  mem.write16(0x02030000 + tune.BS.choicedMove + 1 * 2, 0xFFFF)
  assert(sl(tune.legal_moves(mem, AD, 1, false)) == "1111", "0xFFFF is no lock")
  mem.write16(0x02030000 + tune.BS.choicedMove + 1 * 2, 99)
  assert(sl(tune.legal_moves(mem, AD, 1, false)) == "1111", "a locked move the mon no longer has locks nothing")
end

function T.legal_refuses_torment_taunt_and_imprison()
  local mem, m = battle()
  mem.write32(m + BM.status2, tune.STATUS2_TORMENT)
  mem.write16(AD.lastMoves + 1 * 2, 10)
  assert(sl(tune.legal_moves(mem, AD, 1, false)) == "0111", "torment: not the last move")
  mem.write32(m + BM.status2, 0)
  mem.write8(AD.disable + 1 * DIS.bytes + DIS.tauntTimer, 0x3)
  assert(sl(tune.legal_moves(mem, AD, 1, false)) == "1101", "taunt: no move without power")
  mem.write8(AD.disable + 1 * DIS.bytes + DIS.tauntTimer, 0)
  mem.write32(AD.statuses3 + 0 * 4, tune.STATUS3_IMPRISONED_OTHERS)
  mem.write16(AD.mons + 0 * BM.bytes + BM.moves + 2, 12) -- the foe knows our move 12
  assert(sl(tune.legal_moves(mem, AD, 1, false)) == "1101", "imprison: the foe's moves too")
end

function T.legal_imprison_in_doubles_reads_both_foes()
  local mem = battle()
  local f2 = AD.mons + 2 * BM.bytes
  mem.write16(f2 + BM.hp, 50)
  mem.write16(f2 + BM.moves, 13)
  mem.write32(AD.statuses3 + 2 * 4, tune.STATUS3_IMPRISONED_OTHERS)
  assert(sl(tune.legal_moves(mem, AD, 1, true)) == "1110", "the second foe imprisoned move 13")
  assert(sl(tune.legal_moves(mem, AD, 1, false)) == "1111", "a singles battle has one foe")
  mem.write16(f2 + BM.hp, 0)
  assert(sl(tune.legal_moves(mem, AD, 1, true)) == "1111", "a fainted foe imprisons nothing")
end

-- ---- the tuner of a battle
local STANDBY = 4
local function tuner(vals, extra)
  local mem, m = battle()
  local flagword = 0x101
  local writes = {}
  local opts = { mem = mem, AD = AD, standby = STANDBY, seed = 3401, probe = true, trainer = function() return 245 end,
    double = function() return false end, values = function() return vals end,
    flags = { get = function() return flagword end, set = function(v) flagword = v; writes[#writes + 1] = v end } }
  for k, v in pairs(extra or {}) do opts[k] = v end
  local t = tune.new(opts)
  mem.write32(AD.mainFunc, 0x08000001)
  return t, mem, m, function() return flagword end, writes
end
-- a turn's selection opens: the engine's state machine starts again, no battler holds an answer
local function open_turn(mem)
  for b = 0, 3 do
    mem.write8(AD.comm + b, 0)
    mem.write8(AD.bufB + b * 0x200, 0)
  end
  mem.write32(AD.mainFunc, AD.turnSel | 0)
end
local function answer(mem, b, slot, target)
  mem.write8(AD.bufA + b * 0x200, tune.CMD.CHOOSEMOVE)
  mem.write8(AD.bufB + b * 0x200, tune.CMD.TWORETURNVALUES)
  mem.write8(AD.bufB + b * 0x200 + 1, 10)
  mem.write8(AD.bufB + b * 0x200 + 2, slot)
  mem.write8(AD.bufB + b * 0x200 + 3, target or 0)
  mem.write8(AD.comm + b, STANDBY - 1)
  mem.write32(AD.exec, mem.read32(AD.exec) & ~(1 << b))
end

function T.tuner_rewrites_the_answer_once_a_turn()
  local t, mem = tuner({ [1] = { s = 1, h = 0 } })
  open_turn(mem)
  t:frame()
  assert(t.turn == 1)
  answer(mem, 1, 0)
  local seen = {}
  for turn = 1, 200 do
    mem.write32(AD.mainFunc, 0x08000001); t:frame() -- leaves the selection
    open_turn(mem); t:frame()
    answer(mem, 1, 0)
    t:frame(); t:frame() -- a second frame of the same turn decides nothing more
    seen[mem.read8(AD.bufB + 0x200 + 2)] = true
  end
  assert(t.stats.dec == 200 + 0 and t.stats.forced == 200, "one decision a turn: " .. t.stats.dec .. " / " .. t.stats.forced)
  assert(seen[0] and seen[1] and seen[2] and seen[3], "s = 1 spreads over the legal moves")
end

function T.tuner_blunder_rate_follows_s()
  for _, s in ipairs({ 0.25, 0.5 }) do
    local t, mem = tuner({ [1] = { s = s, h = 0 } })
    local n, changed = 4000, 0
    for i = 1, n do
      mem.write32(AD.mainFunc, 0x08000001); t:frame()
      open_turn(mem); t:frame()
      answer(mem, 1, 0)
      t:frame()
      -- a forced slot 0 is not a change: count the draws that fired as dec - (those that left it)
    end
    -- forced counts the blunders (a blunder that picks the native slot too)
    assert(math.abs(t.stats.forced / n - s) < 0.03, string.format("s %.2f gives %.3f", s, t.stats.forced / n))
  end
end

function T.tuner_touches_nothing_for_an_unlisted_battler_or_zero_s()
  local t, mem = tuner({ [1] = { s = 0, h = 0 } })
  open_turn(mem); t:frame(); answer(mem, 1, 2); t:frame()
  assert(mem.read8(AD.bufB + 0x200 + 2) == 2 and t.stats.forced == 0)
  t = tuner({ [3] = { s = 2, h = 0 } })
  open_turn(mem); t:frame(); answer(mem, 1, 2); t:frame()
  assert(mem.read8(AD.bufB + 0x200 + 2) == 2, "battler 1 has no value")
  local idle = tuner(nil)
  open_turn(mem); idle:frame(); answer(mem, 1, 2); idle:frame()
  assert(mem.read8(AD.bufB + 0x200 + 2) == 2 and idle.stats.forced == 0, "no values: idle")
end

function T.tuner_waits_for_the_controllers_answer()
  local t, mem = tuner({ [1] = { s = 2, h = 0 } })
  open_turn(mem); t:frame()
  answer(mem, 1, 3)
  mem.write8(AD.comm + 1, STANDBY - 2) -- the engine has not moved the battler's state yet
  t:frame()
  assert(mem.read8(AD.bufB + 0x200 + 2) == 3 and t.stats.forced == 0, "wrong state: no rewrite")
  mem.write8(AD.comm + 1, STANDBY - 1)
  mem.write32(AD.exec, 1 << 1) -- the controller still runs the command
  t:frame()
  assert(t.stats.forced == 0, "exec bit set: no rewrite")
  mem.write32(AD.exec, 0)
  t:frame()
  assert(t.stats.forced == 1 and mem.read8(AD.bufB + 0x200 + 2) == 2, "weakest of 40 / 90 / 0 / 60 is the status move, slot 2")
end

-- the pair battle is a link battle: the game leaves CONTROLLER_TERMINATOR_NOP (0x38) where the command was, and the command is over when
-- it has arrived (bit 28 + b) and both players' games have said so (bits b and b + 4)
function T.tuner_rewrites_the_answer_of_a_link_battle_once_both_games_are_done()
  local t, mem = tuner({ [1] = { s = 2, h = 0 } })
  mem.write32(AD.typeFlags, 0x6F)
  open_turn(mem); t:frame()
  answer(mem, 1, 3)
  t:frame()
  assert(t.stats.forced == 0, "the command is still there: its controller has not finished")
  mem.write8(AD.bufA + 0x200, 0x38)
  for _, pending in ipairs({ 1 << 1, 1 << 5, 1 << 29 }) do
    mem.write32(AD.exec, pending)
    t:frame()
    assert(t.stats.forced == 0 and mem.read8(AD.bufB + 0x200 + 2) == 3, string.format("bit 0x%x still pending: no rewrite", pending))
  end
  mem.write32(AD.exec, 1 << 3) -- the other opponent's command does not hold this one
  t:frame()
  assert(t.stats.forced == 1 and mem.read8(AD.bufB + 0x200 + 2) == 2, "the weakest move, slot 2")
end

function T.the_link_flag_reaches_the_tuner_of_a_real_game()
  local AD2 = tune.addresses(require("data.symbols"))
  assert(AD2.typeFlags and AD2.link == 2, "BT_LINK")
end

function T.tuner_blunder_never_forces_a_move_the_game_refuses()
  local t, mem, m = tuner({ [1] = { s = 1, h = 0 } })
  mem.write16(AD.disable + 1 * DIS.bytes + DIS.disabledMove, 11)
  mem.write8(m + BM.pp + 3, 0)
  for i = 1, 300 do
    mem.write32(AD.mainFunc, 0x08000001); t:frame()
    open_turn(mem); t:frame()
    answer(mem, 1, 0)
    t:frame()
    local s = mem.read8(AD.bufB + 0x200 + 2)
    assert(s == 0 or s == 2, "slot " .. s .. " is disabled or out of PP")
  end
end

function T.tuner_doubles_aims_the_new_move_at_a_live_foe()
  local t, mem = tuner({ [1] = { s = 1, h = 0 } }, { double = function() return true end })
  mem.write16(AD.mons + 2 * BM.bytes + BM.hp, 80)
  mem.write8(AD.absent, 0)
  for i = 1, 100 do
    mem.write32(AD.mainFunc, 0x08000001); t:frame()
    open_turn(mem); t:frame()
    answer(mem, 1, 0, 1) -- the native target is battler 1 itself: not a foe
    t:frame()
    local tg = mem.read8(AD.bufB + 0x200 + 3)
    assert(tg == 0 or tg == 2, "target " .. tg)
  end
end

function T.tuner_flag_mix_writes_per_turn_and_restores()
  local t, mem, _, word, writes = tuner({ [1] = { s = 0, h = 0.5 } })
  local mixed = 0
  for i = 1, 400 do
    mem.write32(AD.mainFunc, 0x08000001); t:frame()
    open_turn(mem); t:frame()
    assert(word() == 0x101 or word() == 0x107, "only own or own | 7")
    if word() == 0x107 then mixed = mixed + 1 end
  end
  assert(math.abs(mixed / 400 - 0.5) < 0.1, "h = 0.5 mixed " .. mixed / 400)
  mem.write8(AD.outcome, 1)
  t:frame()
  assert(word() == 0x101, "the trainer's own word is back when the battle ends")
end

function T.tuner_flag_mix_leaves_category_b_and_the_ends_alone()
  local t, mem, _, word, writes = tuner({ [1] = { s = 0, h = 1 } })
  open_turn(mem); t:frame()
  assert(#writes == 1 and writes[1] == 0x107, "h = 1 is Hard's flag word, every turn the same: written once")
  t, mem, _, word, writes = tuner({ [1] = { s = 0, h = 0 } })
  open_turn(mem); t:frame()
  assert(#writes == 0, "h = 0 writes nothing")
  t, mem, _, word, writes = tuner({ [1] = { s = 0, h = 0.5 } }, { flags = { get = function() return 0x107 end, set = function(v) error("category B is untouched: " .. v) end } })
  for _ = 1, 50 do mem.write32(AD.mainFunc, 0x08000001); t:frame(); open_turn(mem); t:frame() end
end

function T.tuner_probe_reads_where_a_forced_move_landed()
  local t, mem, m = tuner({ [1] = { s = 1, h = 0 } })
  open_turn(mem); t:frame(); answer(mem, 1, 0); t:frame()
  local slot = mem.read8(AD.bufB + 0x200 + 2)
  mem.write8(m + BM.pp + slot, 19) -- the engine used the forced move
  mem.write32(AD.mainFunc, 0x08000001); t:frame()
  open_turn(mem); t:frame()
  assert(t.stats.land == 1 and t.stats.miss == 0, "landed")
  answer(mem, 1, 0); t:frame()
  slot = mem.read8(AD.bufB + 0x200 + 2)
  mem.write8(m + BM.pp + ((slot + 1) % 4), 19) -- another move was made
  mem.write32(AD.mainFunc, 0x08000001); t:frame()
  open_turn(mem); t:frame()
  assert(t.stats.miss == 1, "missed")
  answer(mem, 1, 0); t:frame() -- no PP moved: flinched or asleep
  mem.write32(AD.mainFunc, 0x08000001); t:frame()
  open_turn(mem); t:frame()
  assert(t.stats.none == 1, "no move made")
end

function T.manual_tuner_follows_edges_and_decides_on_request()
  local t, mem = tuner({ [1] = { s = 2, h = 0 } }, { manual = true })
  open_turn(mem); t:frame()
  answer(mem, 1, 0)
  t:frame()
  assert(t.stats.forced == 0, "manual: frame() never rewrites an answer")
  local slot = t:decide(1)
  assert(slot == 2, "s = 2 is the weakest legal move (power 0 at slot 2): " .. tostring(slot))
  assert(mem.read8(AD.bufB + 0x200 + 2) == 2 and t.stats.forced == 1)
  assert(t:decide(1) == nil and t.stats.forced == 1, "one decision a turn")
end

function T.resolve_reads_only_the_levels_own_knob()
  local tbl = { version = 1, singles = { easy = { s = 0.4 }, hard = { h = 0.9 }, extreme = { q = 0.5 } }, doubles = { easy = { s = 0.2 } } }
  local v = tune.resolve(tbl, "singles", "easy")
  assert(v.s == 0.4 and v.h == 0 and v.q == 1 and v.level == "easy")
  v = tune.resolve(tbl, "singles", "hard")
  assert(v.s == 0 and v.h == 0.9 and v.q == 1)
  v = tune.resolve(tbl, "singles", "extreme")
  assert(v.s == 0 and v.h == 0 and v.q == 0.5)
  assert(tune.resolve(tbl, "singles", "original") == nil and tune.resolve(tbl, "singles", "custom") == nil)
  assert(tune.resolve(tbl, "doubles", "hard") == nil, "no row, no values")
  assert(tune.resolve(nil, "singles", "easy") == nil)
  assert(tune.resolve(tbl, "doubles", "easy").s == 0.2, "singles and doubles are separate")
end

function T.the_search_hook_is_wanted_only_for_a_calibrated_extreme()
  assert(not tune.wants_search(nil))
  local tbl = { version = 1, singles = {}, doubles = { extreme = { q = 1 } } }
  assert(not tune.wants_search(tune.resolve(tbl, "doubles", "extreme", true)), "q = 1 on a placeholder: today's native Extreme")
  tbl.doubles.extreme.q = 0.6
  assert(tune.wants_search(tune.resolve(tbl, "doubles", "extreme", true)))
  tbl.doubles.extreme.q = 0
  assert(tune.wants_search(tune.resolve(tbl, "doubles", "extreme", true)))
  assert(not tune.wants_search(tune.resolve({ version = 1, doubles = { hard = { h = 0.2 } } }, "doubles", "hard", true)))
  tbl.tuned, tbl.doubles.extreme.q = true, 1
  assert(tune.wants_search(tune.resolve(tbl, "doubles", "extreme", true)), "tuned: q = 1 is the full search, the hook runs")
  assert(tune.wants_search(tune.resolve(tbl, "doubles", "extreme", false)), "tuned: whether the search can run here is the caller's (ctx.hook)")
end

-- ---- the production driver
local sym = require("data.symbols")
local function runner_env(tbl, writes)
  local mem = F.mem()
  local env = { mem = mem, sym = sym, tbl = tbl, rom_write32 = function(a, v) writes[#writes + 1] = v; mem.write32(a, v) end }
  local r = tune.runner(env)
  local A = tune.addresses(sym)
  return r, mem, A
end
local function start_battle(mem, A, flags, own)
  mem.write8(sym.addr.gMain + tune.GMAIN_INBATTLE, tune.INBATTLE_BIT)
  mem.write32(A.typeFlags, flags)
  mem.write16(A.opponentA, 245)
  mem.write32(A.trainers + 245 * tune.TR.bytes + tune.TR.ai, own)
  mem.write8(A.outcome, 0)
end
local function turns(r, mem, A, n, ctx)
  for _ = 1, n do
    mem.write32(A.mainFunc, 0x08000001); r:frame(ctx)
    mem.write32(A.mainFunc, A.turnSel); r:frame(ctx)
  end
end

function T.runner_mixes_the_flags_in_a_trainer_battle_and_puts_them_back()
  local writes = {}
  local r, mem, A = runner_env({ version = 1, singles = { hard = { h = 0.5 } }, doubles = {} }, writes)
  start_battle(mem, A, sym.const.BT_TRAINER, 0x101)
  turns(r, mem, A, 60, { level = "hard" })
  local seen = {}
  for _, w in ipairs(writes) do seen[w] = true end
  assert(seen[0x107], "some turns play own | 7")
  assert(r.t and r.t.stats.mixed > 0 and r.t.stats.own > 0, "and some play the trainer's own")
  mem.write8(sym.addr.gMain + tune.GMAIN_INBATTLE, 0) -- the battle is over
  r:frame({ level = "hard" })
  assert(mem.read32(A.trainers + 245 * tune.TR.bytes + tune.TR.ai) == 0x101, "the trainer's own word is back")
  assert(r.t == nil)
end

function T.runner_writes_nothing_for_a_trainer_past_the_table()
  for _, c in ipairs({ { 1024, false }, { 855, false }, { 854, true } }) do
    local writes = {}
    local r, mem, A = runner_env({ version = 1, singles = { hard = { h = 0.5 } }, doubles = {} }, writes)
    r.env.trainers = 855
    start_battle(mem, A, sym.const.BT_TRAINER, 0x101)
    mem.write16(A.opponentA, c[1])
    mem.write32(A.trainers + c[1] * tune.TR.bytes + tune.TR.ai, 0x101)
    turns(r, mem, A, 60, { level = "hard" })
    assert((#writes > 0) == c[2], c[1] .. ": " .. #writes .. " writes")
  end
end

function T.runner_is_idle_when_it_has_nothing_to_do()
  local tbl = { version = 1, singles = { hard = { h = 0.5 }, easy = { s = 0 } }, doubles = {} }
  local cases = {
    { "not a trainer battle", function(mem, A) start_battle(mem, A, 0, 0x101) end, { level = "hard" } },
    { "the slave of a pair", function(mem, A) start_battle(mem, A, sym.const.BT_TRAINER, 0x101) end, { level = "hard", slave = true } },
    { "Extreme+ owns the battlers", function(mem, A) start_battle(mem, A, sym.const.BT_TRAINER, 0x101) end, { level = "hard", owned = true } },
    { "every value is 0", function(mem, A) start_battle(mem, A, sym.const.BT_TRAINER, 0x101) end, { level = "easy" } },
    { "original has no knob", function(mem, A) start_battle(mem, A, sym.const.BT_TRAINER, 0x101) end, { level = "original" } },
    { "no level (custom)", function(mem, A) start_battle(mem, A, sym.const.BT_TRAINER, 0x101) end, nil },
    { "no row for doubles", function(mem, A) start_battle(mem, A, sym.const.BT_TRAINER | sym.const.BT_DOUBLE, 0x101) end, { level = "hard" } },
  }
  for _, c in ipairs(cases) do
    local writes = {}
    local r, mem, A = runner_env(tbl, writes)
    c[2](mem, A)
    turns(r, mem, A, 40, c[3])
    assert(#writes == 0 and r.t == nil, c[1] .. ": nothing written")
  end
  local writes = {}
  local r, mem, A = runner_env(nil, writes)
  start_battle(mem, A, sym.const.BT_TRAINER, 0x101)
  turns(r, mem, A, 20, { level = "hard" })
  assert(#writes == 0, "a game with no table: nothing written")
end

function T.runner_reads_one_byte_outside_a_battle()
  local writes = {}
  local r, mem, A = runner_env({ version = 1, singles = { hard = { h = 0.5 } }, doubles = {} }, writes)
  local reads = 0
  local rd = mem.read8
  mem.read8 = function(a) reads = reads + 1; return rd(a) end
  r:frame({ level = "hard" })
  assert(reads == 1, "one read a frame while no battle runs: " .. reads)
end

-- ---- the search mix inside the hook
function T.hook_leaves_a_draw_at_or_above_q_to_the_native_ai()
  local hook = require("lib.aiplus_hook")
  local mem = F.mem()
  local h = hook.new({ mem = mem, engine = "emerald", battler = 1, q = 0.4, draw = function(n) return n / 10 end })
  assert(not h:mixed_out(3, 4), "0.3 < 0.4: the hook decides")
  assert(h:mixed_out(4, 4), "0.4 is not below 0.4: native")
  assert(h:mixed_out(9, 4))
  h = hook.new({ mem = mem, engine = "emerald", battler = 1, q = 1, draw = function() return 0.999 end })
  assert(not h:mixed_out(1, 4), "q = 1: every decision is the hook's")
  h = hook.new({ mem = mem, engine = "emerald", battler = 1 })
  assert(not h:mixed_out(1, 4), "no q: every decision is the hook's")
  h = hook.new({ mem = mem, engine = "emerald", battler = 1, q = 0, draw = function() return 0 end })
  assert(h:mixed_out(1, 4), "q = 0: never the hook's")
end

local function expected(tbl, mode, level, hook, own, trainer, seed, turn)
  local row = (tbl[mode] or {})[level] or {}
  if level == "very_easy" or level == "easy" then return { flags = own, s = row.s or 0, hook = false } end
  if level == "extreme" then return { flags = own | 7, s = 0, hook = true, q = row.q } end
  local h = row.h or 0
  if h >= 1 then return { flags = own | 7, s = 0, hook = false } end
  if h <= 0 or own & 7 == 7 then return { flags = own, s = 0, hook = false } end
  return { flags = tune.u01(trainer, turn, 1, tune.SALT.flags, seed) < h and (own | 7) or own, s = 0, hook = false }
end

local TUNED = {
  version = 2, tuned = true,
  singles = { very_easy = { s = 1.42 }, easy = { s = 0.38 }, hard = { h = 0.93 }, extreme = { q = 1, short = true } },
  doubles = { very_easy = { s = 1.1 }, easy = { s = 0.3 }, hard = { h = 1 }, extreme = { q = 0.95 } },
}

function T.a_tuned_table_is_told_by_its_field()
  assert(tune.is_tuned(TUNED) and not tune.is_tuned({ version = 1 }) and not tune.is_tuned(nil) and not tune.is_tuned({ tuned = 1 }))
end

function T.tuned_resolve_follows_the_bench_seats()
  local v = tune.resolve(TUNED, "doubles", "extreme", true)
  assert(v.hook and v.orf == 7 and v.q == 0.95 and v.s == 0 and v.h == 0, "pair battle: Hard's flags and the search at q")
  v = tune.resolve(TUNED, "singles", "extreme", false)
  assert(v.hook and v.orf == 7 and v.q == 1 and v.s == 0 and v.h == 0, "singles: the same seat, the row as measured at q = 1 (the search runs when a phase wires it)")
  v = tune.resolve(TUNED, "singles", "extreme", true)
  assert(v.hook and v.q == 1, "q = 1 on a tuned table is the full search")
  assert(tune.resolve(TUNED, "singles", "easy").s == 0.38 and tune.resolve(TUNED, "singles", "hard").h == 0.93)
  assert(tune.resolve(TUNED, "singles", "original") == nil)
end

-- play `turns` turns of one battle through the production runner; returns the flag word the game would read at each turn
local function play(tbl, ctx, flags, turns_n, mode_flags, own)
  local writes = {}
  local r, mem, A = runner_env(tbl, writes)
  start_battle(mem, A, mode_flags, own or 0x101)
  local rec = A.trainers + 245 * tune.TR.bytes + tune.TR.ai
  local seen = {}
  for n = 1, turns_n do
    mem.write32(A.mainFunc, 0x08000001); r:frame(ctx)
    mem.write32(A.mainFunc, A.turnSel); r:frame(ctx)
    seen[n] = mem.read32(rec)
  end
  return seen, r, mem, A, writes
end

function T.the_runner_plays_every_tuned_level_as_the_bench_seat()
  local TR_ = sym.const.BT_TRAINER
  local cases = {}
  for _, mode in ipairs({ "singles", "doubles" }) do
    for _, level in ipairs({ "very_easy", "easy", "hard", "extreme" }) do
      for _, hook in ipairs({ false, true }) do
        for _, own in ipairs({ 0x101, 0x1, 0x107, 0x0 }) do cases[#cases + 1] = { mode, level, hook, own } end
      end
    end
  end
  for _, c in ipairs(cases) do
    local mode, level, hook, own = table.unpack(c)
    local seen, r = play(TUNED, { level = level, hook = hook }, nil, 40, TR_ | (mode == "doubles" and sym.const.BT_DOUBLE or 0), own)
    for n = 1, 40 do
      local e = expected(TUNED, mode, level, hook, own, 245, 0, n)
      assert(seen[n] == e.flags, string.format("%s %s hook=%s own=%X turn %d: flags %X, the bench seat plays %X", mode, level, tostring(hook), own, n, seen[n], e.flags))
    end
    local e = expected(TUNED, mode, level, hook, own, 245, 0, 1)
    assert((r.v and r.v.s or 0) == e.s, mode .. " " .. level .. ": the blunder rate")
    assert(tune.wants_search(r.v) == e.hook, mode .. " " .. level .. ": the hook")
    if e.hook then assert(r.v.q == e.q, "and its rate") end
  end
end

function T.custom_plays_each_categorys_own_level()
  local lv = { [245] = "easy", [246] = "extreme" }
  local ctx = { level = "custom", level_of = function(id) return lv[id] or "original" end, hook = true }
  local _, r = play(TUNED, ctx, nil, 3, sym.const.BT_TRAINER, 0x101)
  assert(r.level == "easy" and r.v.s == 0.38, "trainer 245 is in an Easy category")
  local writes = {}
  local r2, mem, A = runner_env(TUNED, writes)
  start_battle(mem, A, sym.const.BT_TRAINER | sym.const.BT_DOUBLE, 0x101)
  mem.write16(A.opponentA, 246)
  mem.write32(A.trainers + 246 * tune.TR.bytes + tune.TR.ai, 0x101)
  turns(r2, mem, A, 2, ctx)
  assert(r2.level == "extreme" and tune.wants_search(r2.v), "trainer 246 is in an Extreme category: the search mix runs")
  local _, r3 = play(TUNED, { level = "custom", level_of = function() return "original" end }, nil, 3, sym.const.BT_TRAINER, 0x101)
  assert(r3.t == nil and (r3.v == nil), "an Original category plays its own flags: nothing written")
end

-- A solo double against two trainers (Emerald): the game reads both flag words, so under Custom the second trainer's
-- category has to reach the second trainer's word
function T.custom_reaches_the_second_trainer_of_a_solo_double()
  local lv = { [246] = "extreme" }
  local ctx = { level = "custom", level_of = function(id) return lv[id] or "original" end, hook = true }
  local r, mem, A = runner_env(TUNED, {})
  local flags = sym.const.BT_TRAINER | sym.const.BT_DOUBLE | sym.const.BT_TWO_OPPONENTS
  start_battle(mem, A, flags, 0x101)
  mem.write16(sym.addr.gTrainerBattleOpponent_B, 246)
  local rec = A.trainers + 246 * tune.TR.bytes + tune.TR.ai
  mem.write32(rec, 0x1)
  turns(r, mem, A, 2, ctx)
  assert(mem.read32(rec) == 0x7, "trainer B is in an Extreme category")
  assert(mem.read32(A.trainers + 245 * tune.TR.bytes + tune.TR.ai) == 0x101, "trainer A's is Original: untouched")
  mem.write8(sym.addr.gMain + tune.GMAIN_INBATTLE, 0)
  r:frame(ctx)
  assert(mem.read32(rec) == 0x1, "and put back")
end

function T.extreme_plus_keeps_todays_flags_on_a_tuned_table_and_is_idle_on_a_placeholder()
  local writes = {}
  local r, mem, A = runner_env(TUNED, writes)
  r.env.ext_flags = 0x107
  start_battle(mem, A, sym.const.BT_TRAINER | sym.const.BT_DOUBLE, 0x101)
  turns(r, mem, A, 3, { level = "extreme", owned = true })
  assert(mem.read32(A.trainers + 245 * tune.TR.bytes + tune.TR.ai) == 0x101 | 0x107, "own | EXT_FLAGS, as tweaks.lua wrote them before")
  mem.write8(sym.addr.gMain + tune.GMAIN_INBATTLE, 0)
  r:frame({ level = "extreme", owned = true })
  assert(mem.read32(A.trainers + 245 * tune.TR.bytes + tune.TR.ai) == 0x101, "and put back")
  local w2 = {}
  local r2, m2, A2 = runner_env({ version = 1, doubles = { extreme = { q = 0.5 } } }, w2)
  start_battle(m2, A2, sym.const.BT_TRAINER | sym.const.BT_DOUBLE, 0x101)
  turns(r2, m2, A2, 3, { level = "extreme", owned = true })
  assert(#w2 == 0 and r2.t == nil, "a placeholder table: Extreme+ owns the battlers, nothing written")
end

function T.every_family_dump_plays_its_familys_rows()
  local function same(a, b, where)
    for k, v in pairs(a) do
      if type(v) == "table" then assert(type(b[k]) == "table", where .. "." .. k); same(v, b[k], where .. "." .. k)
      else assert(b[k] == v, where .. "." .. k .. " differs") end
    end
    for k in pairs(b) do assert(a[k] ~= nil, where .. "." .. k .. " is extra") end
  end
  for id, from in pairs(COPIES) do
    local t, f = tune.load(rec_of(id)), tune.load(rec_of(from))
    assert(t and tune.is_tuned(t), id .. " ships a tuned table of its own")
    same(f, t, id)
  end
  for _, id in ipairs({ "rr41" }) do
    assert(tune.load(rec_of(id)) == nil, id .. ": a hack has no table")
  end
end

-- A game with a table must give the runner every address and constant it reads, or the runner errors out of every battle (the
-- tick's pcall turns it off) and, the table being tuned, lib/tweaks.lua no longer writes the tuned levels' flags: every level would
-- silently play Original. gRngValue is the one optional name (the run seed is then 0).
function T.a_game_with_a_table_has_every_address_the_runner_reads()
  local ids = { "bpee", "bpre" }
  for id in pairs(COPIES) do ids[#ids + 1] = id end
  for _, id in ipairs(ids) do
    local r = rec_of(id)
    assert(tune.load(r), id .. " has a table")
    local path = assert(package.searchpath(r.dir and ("data." .. r.dir .. ".symbols") or "data.symbols", package.path))
    local s = dofile(path)
    for k, v in pairs(tune.addresses(s)) do assert(type(v) == "number", id .. ": " .. k) end
    for _, k in ipairs({ "mainFunc", "turnSel", "outcome", "exec", "bufA", "bufB", "comm", "mons", "moves", "absent", "partyIdx", "disable",
      "bstruct", "lastMoves", "statuses3", "trainers", "typeChart", "typeFlags", "opponentA" }) do
      assert(tune.addresses(s)[k], id .. " lacks the runner's " .. k)
    end
    assert(s.addr.gMain, id .. ": gMain")
    for _, k in ipairs({ "STATE_WAIT_ACTION_CONFIRMED_STANDBY", "BT_TRAINER", "BT_DOUBLE" }) do assert(s.const[k], id .. ": const " .. k) end
  end
end

function T.the_shipped_tables_load_and_resolve()
  local names = { "data.tune", "data.bpre.tune" }
  for id in pairs(COPIES) do names[#names + 1] = "data." .. id .. ".tune" end
  for _, name in ipairs(names) do
    local tbl = require(name)
    for _, mode in ipairs({ "singles", "doubles" }) do
      for _, level in ipairs({ "very_easy", "easy", "hard", "extreme" }) do
        local row = tbl[mode] and tbl[mode][level]
        assert(row, name .. " " .. mode .. " " .. level .. ": a row")
        local v = tune.resolve(tbl, mode, level, true)
        assert(v, name .. " " .. mode .. " " .. level .. ": resolves")
        if tune.is_tuned(tbl) then
          assert(row.s or row.h or row.q, "a calibrated row carries its knob")
        end
      end
    end
  end
end

-- the run seed is gRngValue where the symbols have it, else 0 (the English games' symbols carry none; two consoles must agree)
function T.the_run_seed_is_zero_without_gRngValue()
  local mem = { read32 = function(a) return a == 10 and 111 or 0 end }
  assert(tune.run_seed(mem, { rng = 10 }) == 111)
  assert(tune.run_seed(mem, {}) == 0)
  assert(tune.addresses(sym).rng == nil, "the shipped symbols have no gRngValue")
end

function T.policy_values_reads_and_clamps()
  local tbl = { singles = { very_easy = { s = 1, policy = "damage" }, easy = { s = 1.4, policy = "random" }, hard = { h = 1 } },
    doubles = { very_easy = { s = 1.7, policy = "mix" }, easy = { s = 0.5, policy = "bogus" } } }
  local v = tune.values(tbl, "singles", "very_easy")
  assert(v.policy == "damage" and v.s == 1, "damage with a gate rate")
  assert(tune.values(tbl, "singles", "easy").policy == nil and tune.values(tbl, "singles", "easy").s == 1.4, "random = the original blunder, s keeps 0..2")
  assert(tune.values(tbl, "doubles", "very_easy").s == 1 and tune.values(tbl, "doubles", "very_easy").policy == "mix", "with a policy s stops at 1")
  assert(tune.values(tbl, "doubles", "easy").policy == nil and tune.values(tbl, "doubles", "easy").s == 0.5, "an unknown policy is the original blunder")
  assert(tune.values(tbl, "singles", "hard").policy == nil)
  local r = tune.resolve({ tuned = true, singles = tbl.singles }, "singles", "very_easy")
  assert(r.policy == "damage" and r.s == 1 and r.h == 0 and not tune.is_zero(r), "resolve hands the policy on")
  assert(tune.resolve({ tuned = true, singles = tbl.singles }, "singles", "easy").policy == nil)
end

function T.pick_damage_takes_the_least_expected_damage()
  local all = legal(true, true, true, true)
  local dmg = function(slot) return ({ [0] = 28, 30.5, 0, 42 })[slot] end
  local slot, how = tune.pick(1, all, power, 0, 0.99, 0.0, "damage", dmg)
  assert(slot == 2 and how == "damage", "a status move (0) is the least")
  assert(tune.pick(1, legal(true, true, false, true), power, 0, 0.99, 0.0, "damage", dmg) == 0, "only the legal moves count")
  assert(tune.pick(0.5, all, power, 0.6, 0, 0, "damage", dmg) == nil, "the gate still gates")
  assert(tune.pick(0.5, all, power, 0.4, 0, 0, "damage", dmg) == 2, "under the gate it replaces")
  assert(tune.pick(2, all, power, 0.999, 0, 0, "damage", dmg) == 2, "s above 1 is the same gate")
  assert(tune.pick(0, all, power, 0, 0, 0, "damage", dmg) == nil, "s = 0 never replaces")
  assert(tune.pick(1, legal(false, false, false, false), power, 0, 0, 0, "damage", dmg) == nil, "no legal move: the game's choice")
  -- ties: broken by the third draw over the tied slots, all of them reachable
  local tie = function(slot) return slot == 1 and 9 or 0 end
  local seen = {}
  for i = 0, 99 do seen[tune.pick(1, all, power, 0, 0, i / 100, "damage", tie)] = true end
  assert(seen[0] and seen[2] and seen[3] and not seen[1], "ties go to every least-damage move, never to the stronger one")
end

function T.pick_mix_is_half_damage_half_random()
  local all = legal(true, true, true, true)
  local dmg = function(slot) return ({ [0] = 28, 30.5, 0, 42 })[slot] end
  local slot, how = tune.pick(1, all, power, 0, 0.49, 0.9, "mix", dmg)
  assert(slot == 2 and how == "damage", "u2 under a half: the damage replacement")
  slot, how = tune.pick(1, all, power, 0, 0.51, 0.3, "mix", dmg)
  assert(how == "random" and slot == 1, "else a uniform random legal move (0.3 of four = slot 1)")
  local seen = {}
  for i = 0, 99 do seen[tune.pick(1, legal(true, false, true, true), power, 0, 0.9, i / 100, "mix", dmg)] = true end
  assert(seen[0] and seen[2] and seen[3] and not seen[1], "random over the legal moves only")
  assert(tune.pick(0.5, all, power, 0.5, 0.1, 0.1, "mix", dmg) == nil, "the gate gates")
end

-- the type chart of the fake ROM: Normal against Rock is not very effective (5), Normal against Ghost has no effect (0)
local CHART = 0x08320000
local function put_chart(mem)
  local rows = { { 0, 5, 5 }, { 0, 7, 0 }, { 0xFF } }
  local i = 0
  for _, r in ipairs(rows) do for _, b in ipairs(r) do mem.write8(CHART + i, b); i = i + 1 end end
end

local function damage_battle()
  local mem, m = battle()
  put_chart(mem)
  mem.write8(m + BM.level, 50); mem.write16(m + BM.atk, 100); mem.write16(m + BM.spa, 100)
  mem.write8(m + BM.type1, 0); mem.write8(m + BM.type2, 0)
  local f = AD.mons + 0 * BM.bytes
  mem.write16(f + BM.def, 100); mem.write16(f + BM.spd, 100); mem.write8(f + BM.type1, 0); mem.write8(f + BM.type2, 0)
  for i = 0, 3 do
    mem.write8(AD.moves + (10 + i) * tune.MOVE.bytes + tune.MOVE.type, 0)
    mem.write8(AD.moves + (10 + i) * tune.MOVE.bytes + tune.MOVE.accuracy, 100)
  end
  mem.write8(AD.moves + 11 * tune.MOVE.bytes + tune.MOVE.accuracy, 50)
  return mem, m, f
end
local ADT = setmetatable({ typeChart = CHART }, { __index = AD })

function T.expected_damage_follows_the_pret_formula_accuracy_and_the_chart()
  local mem, m, f = damage_battle()
  local chart = require("lib.aiplus_search").chart(function(i) return mem.read8(CHART + i) end)
  local function ed(slot, double) return tune.expected_damage(mem, ADT, chart, 1, slot, double or false) end
  -- level 50, attack 100 against defence 100, STAB: power 40 -> 28, power 90 -> 61 (half accuracy: 30.5), power 60 -> 42, a status move 0
  assert(ed(0) == 28 and ed(1) == 30.5 and ed(2) == 0 and ed(3) == 42, string.format("%s %s %s %s", ed(0), ed(1), ed(2), ed(3)))
  mem.write8(f + BM.type1, 5); mem.write8(f + BM.type2, 5) -- Rock: not very effective
  assert(ed(0) == 14 and ed(3) == 21, "type chart halves it")
  mem.write8(f + BM.type1, 7); mem.write8(f + BM.type2, 7) -- Ghost: no effect
  assert(ed(0) == 0 and ed(3) == 0, "no effect is 0")
  mem.write8(f + BM.type1, 0); mem.write8(f + BM.type2, 0)
  mem.write8(AD.moves + 10 * tune.MOVE.bytes + tune.MOVE.accuracy, 0)
  assert(ed(0) == 28, "accuracy 0 never misses")
  mem.write16(m + BM.moves, 0)
  assert(ed(0) == 0, "an empty slot")
  -- doubles: the best over the live foes; a fainted foe is not one
  local f2 = AD.mons + 2 * BM.bytes
  mem.write16(f2 + BM.hp, 50); mem.write16(f2 + BM.def, 50); mem.write16(f2 + BM.spd, 50)
  assert(ed(3, true) > 42, "the foe with the lower defence takes more")
  mem.write16(f2 + BM.hp, 0)
  assert(ed(3, true) == 42, "a fainted foe is ignored")
end

function T.tuner_policy_damage_rewrites_the_answer_to_the_least_damage_move()
  local mem = damage_battle()
  local t = tune.new({ mem = mem, AD = ADT, standby = STANDBY, seed = 3401, trainer = function() return 245 end,
    double = function() return false end, values = function() return { [1] = { s = 1, h = 0, policy = "damage" } } end })
  mem.write32(AD.mainFunc, 0x08000001)
  open_turn(mem); t:frame()
  answer(mem, 1, 3) -- the native choice: the strongest move
  t:frame()
  assert(mem.read8(AD.bufB + 0x200 + 2) == 2, "the status move: no damage")
  -- slot 2 illegal (no PP): the least damage among the rest is power 40 -> slot 0
  mem.write8(AD.mons + 1 * BM.bytes + BM.pp + 2, 0)
  mem.write32(AD.mainFunc, 0x08000001); t:frame()
  open_turn(mem); t:frame()
  answer(mem, 1, 3); t:frame()
  assert(mem.read8(AD.bufB + 0x200 + 2) == 0, "the weakest legal damage")
  -- a rerun with the same seed and the same turn gives the same pick (the draw is a hash, never the game's RNG)
  local picks = {}
  for run = 1, 2 do
    local mem2 = damage_battle()
    mem2.write8(AD.mons + 1 * BM.bytes + BM.pp + 2, 0)
    mem2.write8(AD.moves + 10 * tune.MOVE.bytes + tune.MOVE.power, 60) -- slots 0 and 3 tie at 60 power, slot 0 accuracy 100
    mem2.write8(AD.moves + 11 * tune.MOVE.bytes + tune.MOVE.accuracy, 100)
    mem2.write8(AD.moves + 13 * tune.MOVE.bytes + tune.MOVE.power, 60)
    mem2.write8(AD.moves + 11 * tune.MOVE.bytes + tune.MOVE.power, 90)
    local t2 = tune.new({ mem = mem2, AD = ADT, standby = STANDBY, seed = 77, trainer = function() return 12 end,
      double = function() return false end, values = function() return { [1] = { s = 1, h = 0, policy = "damage" } } end })
    mem2.write32(AD.mainFunc, 0x08000001)
    open_turn(mem2); t2:frame(); answer(mem2, 1, 1); t2:frame()
    picks[run] = mem2.read8(AD.bufB + 0x200 + 2)
  end
  assert(picks[1] == picks[2] and (picks[1] == 0 or picks[1] == 3), "tied weakest moves: deterministic for the seed")
end

return T
