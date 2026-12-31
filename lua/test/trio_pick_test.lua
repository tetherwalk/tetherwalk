-- SPDX-License-Identifier: GPL-3.0-or-later

-- Who fights a trainer battle in a trio room. The challenged player's game opens
-- the card (`bq`), every seat presses X (`bj`) or Circle (`bl`), the third press makes the challenged game send the order (`bg`),
-- the first two fight and the third is the reserve; the stand-in result (`br`), a cancel on any drop (`bx`).
local F = require("test.fake")
local Coop = require("lib.coop")
local pair = require("lib.pair")
local mailbox = require("lib.mailbox")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local N = require("lib.names")
local T = {}

local NONE = { poll = function() end }
local VICTOR, VICTORIA = 299, 292 -- Route 111's pair, Victoria first (lua/data/pairs.lua)

-- A (host, seat 0), B (seat 1) and C (seat 2) on one map, two tiles apart, free
local function trio()
  local relay = F.trio_relay()
  local w = { relay = relay, env = {}, c = {} }
  local spots = { { 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 }, { 0, 9, 14, 10, 1, 0 } }
  for i = 1, 3 do
    local env = F.rom_env()
    F.game_boot(env, table.unpack(spots[i]))
    env.socket, env.tr_auto = relay.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_var(env, Coop.SAVE_VAR, 0)
    w.env[i] = env
    if os.getenv('DBG') then env.log = function(m) print(i, m) end end
    w.c[i] = Coop.new(env)
  end
  function w.frames(k)
    for _ = 1, k do
      for i = 1, 3 do relay.pump(w.c[i].sock or NONE) end
      for i = 1, 3 do w.c[i]:on_frame(); F.stub_frame(w.env[i]) end
    end
  end
  assert(w.c[1]:host("127.0.0.1", nil, 3))
  w.frames(1)
  for i = 2, 3 do
    local c = w.c[i]
    assert(c:connect("127.0.0.1"))
    c.joining = { addr = "127.0.0.1", room = w.c[1].room }
    c:install()
    c:send({ t = "join", room = w.c[1].room, seat = i - 1 })
    w.frames(3)
  end
  w.frames(40)
  assert(w.c[2].seat == 1 and w.c[3].seat == 2 and w.c[1].trio, "a trio room, seats 0, 1, 2")
  return w
end

-- Seat `s` (0-based) talks to Victor: the stub's trainer hook, as the games' scripts do it
local function challenge(w, s)
  local m = w.env[s + 1].mem
  m.write16(A.gTrainerBattleOpponent_A, VICTOR); m.write16(A.gTrainerBattleOpponent_B, 0)
  m.write32(A.gBattleTypeFlags, K.BT_TRAINER); m.write16(A.sTrainerBattleMode, K.TB_SINGLE)
  w.c[s + 1].box:set_u8("PB_REQ", 1)
end

local function press(w, s) w.c[s + 1]:pick_join(); w.frames(3) end
local function circle(w, s) w.c[s + 1]:pick_leave(); w.frames(3) end
local function queue_of(c) return table.concat(c.bp and c.bp.q or {}, ",") end

-- The card is open in the three games (challenger `s`) and the other two hold their controls
local function open_card(w, s)
  w.frames(5)
  challenge(w, s)
  w.frames(8)
  if os.getenv('DBG') then local c=w.c[1]; print('ready',c.trio,c.bp,c.bp_mine,c.gate_party and #c.gate_party,c:_partner_ok(),c:_trio_pinned(),c.pb_request,c.pb_continue,c.pb_fallback,c.pb_release,w.c[1].box:u8('PB_REQ')) end
  for i = 1, 3 do assert(w.c[i].bp and w.c[i].bp.ch == s, "the card is open in game " .. i) end
  return w
end

local PERMS = { { 0, 1, 2 }, { 0, 2, 1 }, { 1, 0, 2 }, { 1, 2, 0 }, { 2, 0, 1 }, { 2, 1, 0 } }

-- All six press orders: the first two fight, the third is the reserve; nothing starts before the third press
function T.the_six_press_orders_pick_the_fighters()
  for _, order in ipairs(PERMS) do
    local w = open_card(trio(), 0)
    local tag = table.concat(order, "")
    press(w, order[1]); press(w, order[2])
    for i = 1, 3 do
      assert(not w.c[i].pair:busy() and not w.c[i].bp.go, tag .. ": nothing starts before the third press")
      assert(queue_of(w.c[i]) == order[1] .. "," .. order[2], tag .. ": the same queue everywhere")
    end
    press(w, order[3])
    w.frames(30)
    for i = 1, 3 do
      local c = w.c[i]
      local s = i - 1
      local fighter = s == order[1] or s == order[2]
      assert(c.pair:busy() == fighter, tag .. ": seat " .. s .. (fighter and " fights" or " is the reserve"))
      if fighter then
        assert(c.pair.o.pick and c.pair.o.id == (s == order[1] and 0 or 1), tag .. ": the first in the queue is link id 0")
        assert(c.pair.o.role == (s == 0 and 1 or 0), tag .. ": the challenged player talked to the trainer")
        assert(c.pair.per == 2, tag .. ": two Pokemon each, no menu")
      end
    end
    -- the reserve waits and holds its controls (until its Pokemon come in)
    local rs = order[3]
    if rs ~= 0 then assert(w.c[rs + 1].holding, tag .. ": the reserve holds its controls") end
  end
end

-- Circle gives the place up; the next press goes to the back
function T.circle_leaves_the_place()
  local w = open_card(trio(), 0)
  press(w, 1); press(w, 2)
  assert(queue_of(w.c[1]) == "1,2")
  circle(w, 1)
  for i = 1, 3 do assert(queue_of(w.c[i]) == "2", "B left: the queue is C alone") end
  press(w, 1)
  for i = 1, 3 do assert(queue_of(w.c[i]) == "2,1", "B pressed again: at the back") end
  assert(not w.c[1].pair:busy(), "two in the queue: nothing starts")
  press(w, 0); w.frames(30)
  assert(w.c[1].bp.go and w.c[1].bp.q[1] == 2 and w.c[1].bp.q[3] == 0, "C first, B second, A the reserve")
  -- once the order is fixed Circle does nothing
  assert(w.c[2]:pick_leave() == false)
end

-- The challenged seat is not busy: a seat in a menu cannot join until it is free again (no time limit)
function T.a_busy_partner_waits_and_joins_when_free()
  local w = trio()
  w.frames(5)
  w.env[3].mem.write8(A.sLockFieldControls, 1) -- C is in a menu when the card opens
  challenge(w, 0)
  w.frames(10)
  assert(w.c[1].bp and w.c[2].bp and w.c[3].bp, "the card opens everywhere")
  assert(not w.c[3].bp.hold_me and w.c[3]:pick_join() == false, "C is busy: it cannot press")
  assert(w.c[1]:pick_view().hold[1] == 0 and #w.c[1]:pick_view().hold == 2, "A and B hold, C does not")
  press(w, 0); press(w, 1); w.frames(200)
  assert(not w.c[1].bp.go and not w.c[1].pair:busy(), "no time limit: the card waits for C")
  w.env[3].mem.write8(A.sLockFieldControls, 0)
  w.frames(10)
  assert(w.c[1]:pick_view().hold[3] == 2, "C is free: in the hold list")
  press(w, 2); w.frames(30)
  assert(w.c[1].bp.go and w.c[1].pair:busy() and w.c[2].pair:busy(), "the three are in: A and B fight")
end

-- A drop cancels at every step and leaves the trainer undefeated
local function dropped(w, why)
  for i = 1, 3 do
    assert(not w.c[i].bp, why .. ": the card is gone in game " .. i)
    assert(not w.c[i].pair:busy(), why .. ": no pair battle in game " .. i)
  end
  assert(w.c[1].save:flag(K.TRAINER_FLAGS_START + VICTOR) == 0, why .. ": the trainer stays")
end

function T.a_drop_at_each_step_cancels()
  -- right after the card opens
  local w = open_card(trio(), 0)
  w.c[3]:_trio_left(2, true); w.c[1]:_trio_left(2, true); w.c[2]:_trio_left(2, true)
  w.frames(10)
  assert(w.c[1].pb_release or not w.c[1].bp, "the challenged script is released")
  for i = 1, 2 do assert(not w.c[i].bp, "no card in game " .. i) end
  -- after one press, after two
  for n = 1, 2 do
    w = open_card(trio(), 0)
    for k = 1, n do press(w, k) end
    w.c[1]:_trio_left(1, true); w.c[3]:_trio_left(1, true)
    w.frames(10)
    assert(not w.c[1].bp and not w.c[3].bp, "a drop after " .. n .. " presses")
  end
  -- after the order, in the battle: the reserve's drop does not stop it, a fighter's does
  w = open_card(trio(), 0)
  press(w, 0); press(w, 1); press(w, 2); w.frames(30)
  assert(w.c[1].pair:busy() and w.c[2].pair:busy())
  w.c[1]:_trio_left(2, true); w.c[2]:_trio_left(2, true)
  w.frames(20)
  for i = 1, 2 do assert(w.c[i].pair:busy() and not w.c[i].pair.aborting and w.c[i].bp, "the reserve's drop: game " .. i .. " battles on") end
  w.c[1]:_trio_left(1, true)
  w.frames(20)
  -- the pair battle is aborted (the stub is asked, PB_ABORT; the fake stub does not answer it)
  assert(w.c[1].pair.aborting and w.c[1].box:u8("PB_ABORT") == 1 and not w.c[1].bp, "the battle is cancelled in game 1")
end

-- One of the three resets (or loads a save) with the card open: the card closes for all and nobody stays held
function T.a_reset_with_the_card_open_closes_it_for_the_three()
  for s = 0, 2 do
    for n = 0, 1 do -- before and after a press
      local w = open_card(trio(), 0)
      if n == 1 then press(w, s) end
      w.c[s + 1]:_new_life()
      w.frames(10)
      for i = 1, 3 do assert(not w.c[i].bp and not w.c[i].holding, "seat " .. s .. " reset: no card in game " .. i) end
      if s == 0 then assert(not w.c[1].pb_release, "the loaded game has no script to release") end
    end
  end
  -- right after the challenge, before our own "bq" came back
  local w = trio()
  w.frames(5); challenge(w, 0)
  for _ = 1, 8 do if w.c[1].bp_mine then break end; w.c[1]:on_frame(); F.stub_frame(w.env[1]) end
  assert(w.c[1].bp_mine, "asked, not back yet")
  w.c[1]:_new_life()
  w.env[1].mem.write32(A.gBattleTypeFlags, 0); w.c[1].box:set_u8("PB_REQ", 0)
  w.frames(10)
  for i = 1, 3 do assert(not w.c[i].bp and not w.c[i].bp_mine, "a card asked just before the reset stays open in game " .. i) end
end

-- A challenged player who sat out: the fighters' result stands in for the battle
function T.the_stand_in_result_for_the_player_who_sat_out()
  for _, won in ipairs({ true, false }) do
    local w = open_card(trio(), 0)
    press(w, 1); press(w, 2); press(w, 0); w.frames(30) -- A is the reserve
    local a = w.c[1]
    assert(a.bp.held_script and not a.pair:busy() and w.c[2].pair:busy(), "A waits, B and C fight")
    w.c[2]:_bpk_finished({ outcome = won and pair.OUTCOME.WON or pair.OUTCOME.LOST, wild = false })
    w.frames(5)
    assert(not a.bp and not w.c[2].bp, "the pick is over for A (the stand-in) and for the first fighter")
    if won then
      assert(a.save:flag(K.TRAINER_FLAGS_START + VICTOR) == 1 and a.save:flag(K.TRAINER_FLAGS_START + VICTORIA) == 1,
        "won: the trainers' flags")
    else
      assert(a.save:flag(K.TRAINER_FLAGS_START + VICTOR) == 0, "lost: the trainer stays")
    end
  end
end

-- A challenged reserve whose game dropped while the others fought: it missed the `br` echo; the result waits in the relay's
-- delivery queue (`gf` kind `br`) and a win writes the trainers' flags when it comes back
function T.the_result_reaches_a_challenged_reserve_that_dropped()
  for _, won in ipairs({ true, false }) do
    local w = open_card(trio(), 0)
    press(w, 1); press(w, 2); press(w, 0); w.frames(30) -- A is the reserve
    local a = w.c[1]
    assert(a.bp.held_script, "A stands in")
    a:_bpk_left(nil) -- its game lost the server: the script is released, the pick is gone
    assert(not a.bp and a.pb_release, "A dropped out of the pick")
    a.pb_release = nil
    -- the echo is lost to a game that is away
    local got = {}
    for _, e in ipairs(w.relay.log) do if e.msg.t == "gf" and e.msg.k == "br" then got[#got + 1] = e.msg end end
    assert(#got == 0, "nothing queued before the battle ends")
    w.c[2]:_bpk_finished({ outcome = won and pair.OUTCOME.WON or pair.OUTCOME.LOST, wild = false })
    w.frames(5)
    for _, e in ipairs(w.relay.log) do if e.msg.t == "gf" and e.msg.k == "br" then got[#got + 1] = e.msg end end
    assert(#got == 1 and got[1].to == 0 and got[1].s == 1 and (got[1].won == true) == won, "one queued result for the reserve")
    if won then
      assert(a.save:flag(K.TRAINER_FLAGS_START + VICTOR) == 1 and a.save:flag(K.TRAINER_FLAGS_START + VICTORIA) == 1,
        "won: the trainers' flags written when it came back")
    else
      assert(a.save:flag(K.TRAINER_FLAGS_START + VICTOR) == 0, "lost: the trainer stays")
    end
    assert(not a.bp and not a.pb_continue, "no script left to continue")
  end
end

-- A reserve still in the pick gets both the echo and the queued result: the stand-in runs once
function T.the_queued_result_does_not_repeat_the_stand_in()
  local w = open_card(trio(), 0)
  press(w, 1); press(w, 2); press(w, 0); w.frames(30)
  local a = w.c[1]
  w.c[2]:_bpk_finished({ outcome = pair.OUTCOME.WON, wild = false })
  w.frames(5)
  assert(not a.bp and a.save:flag(K.TRAINER_FLAGS_START + VICTOR) == 1, "the echo ran the stand-in")
  a.pb_continue = nil
  a:_bpk_late({ won = true, ta = VICTOR, tb = VICTORIA })
  assert(not a.pb_continue, "the late copy does not continue a script again")
end

-- The script of the reserve who talked ended with the drop: a Leader's mark written now would close them with no badge. They stay.
function T.a_leader_won_while_the_one_who_talked_was_away_stays()
  local w = trio()
  local a, rival = w.c[1], nil
  for id, row in pairs(require("data.pairs")) do if row[2] == pair.KIND.RIVAL then rival = id break end end
  for _, id in ipairs({ K.GYM_LEADER_1, rival }) do
    a:_bpk_late({ won = true, ta = id, tb = VICTORIA })
    assert(a.save:flag(K.TRAINER_FLAGS_START + id) == 0, "no mark without what the script gives")
  end
  assert(a.save:flag(K.TRAINER_FLAGS_START + VICTORIA) == 1, "any other trainer is beaten")
end

-- Won: neither the fighter who did not talk nor the reserve battles that trainer again while the one who talked (seat `ch`) still
-- reads the words after it, and it is that seat's word that counts, not the other's.
function T.a_trainer_won_waits_for_the_seat_that_talked()
  local FLAG = K.TRAINER_FLAGS_START + VICTOR
  for _, ch in ipairs({ 0, 1 }) do
    local w = open_card(trio(), ch)
    local other = 1 - ch
    press(w, ch); press(w, other); press(w, 2); w.frames(30) -- C is the reserve
    for i = 1, 2 do
      local c = w.c[i]
      local o, pump = { id = 1, role = i - 1 == ch and 1 or 0, a = VICTOR, b = VICTORIA, keep_b = true, pick = true }, c.pair.pump
      c.pair.o, c.pair.pump = o, function() return { outcome = pair.OUTCOME.WON, sent = 0, recv = 0, share = 0 } end
      c:_pump_pair()
      c.pair.pump, c.pair.o, c.pair.state = pump, nil, nil
    end
    w.frames(5)
    assert(w.c[ch + 1].won_wait == nil, "who talked waits for nobody")
    for _, s in ipairs({ other, 2 }) do
      local c = w.c[s + 1]
      assert(c.won_wait and c.won_wait.who == ch, "seat " .. s .. " waits for seat " .. ch)
      c:_heard_bz(ch, { f = true }); c:_heard_bz(ch, {})
      c:_heard_bz(s == 2 and other or 2, { f = true }) -- the third one is free: that says nothing
      for _ = 1, 2000 do c.frame = c.frame + 1; for _, p in pairs(c.peers) do p.last = c.frame end; c:_won_tick() end
      assert(c:_won_word(VICTOR) == "wait", "still reading")
      c:_partner_game_left(s == 2 and other or 2, nil)
      assert(c:_won_word(VICTOR) == "wait", "another seat's game was left")
      c.save:write_flag(FLAG, 1)
      assert(c:_won_word(VICTOR) == "beaten", "the word came")
      c.save:write_flag(FLAG, 0)
      c:_partner_game_left(ch, nil)
      assert(c:_won_word(VICTOR) == nil, "the game that had to say it was left")
    end
  end
end

-- Seat 0 reads the words after a Leader won with seat 1. What happens to the third seat meanwhile does not let seat 1 battle the
-- Leader again: a battle seat 1 wins with it, or the connection of seat 0 dropping for a moment.
local function reading_trio()
  local w = trio()
  local c = w.c[2]
  local function won_with(seat, id)
    local pump = c.pair.pump
    c.ally = seat
    c.pair.o = { id = 1, role = 0, a = id, b = 0, lone = true, keep_b = false }
    c.pair.pump = function() return { outcome = pair.OUTCOME.WON, sent = 0, recv = 0, share = 0 } end
    c:_pump_pair()
    c.pair.pump, c.pair.o, c.pair.state = pump, nil, nil
  end
  local function pass(n) for _ = 1, n do c.frame = c.frame + 1; if c.won_wait then c:_won_tick() end end end
  for _, s in ipairs({ 0, 2 }) do c:_heard_bz(s, { f = true }) end
  c:_heard_bz(0, {})
  won_with(0, VICTOR)
  pass(1000)
  assert(c:_won_word(VICTOR) == "wait", "seat 0 reads")
  return c, won_with, pass
end

function T.a_battle_won_with_the_third_seat_keeps_the_leader_waiting()
  local c, won_with, pass = reading_trio()
  won_with(2, VICTORIA)
  assert(c:_won_word(VICTORIA) == "wait", "the new one waits for its word too")
  pass(1000)
  assert(c:_won_word(VICTOR) == "wait", "seat 0 still reads")
  c.save:write_flag(K.TRAINER_FLAGS_START + VICTORIA, 1)
  assert(c:_won_word(VICTORIA) == "beaten", "its word came")
  c:_heard_bz(0, { f = true }); pass(800)
  assert(c:_won_word(VICTOR) == nil, "and the wait ends with seat 0's words")
end

function T.the_reader_of_a_trio_may_drop_for_a_moment()
  local c, _, pass = reading_trio()
  c.peers[0].present = false
  pass(100)
  c.peers[0].present = true
  pass(1000)
  assert(c:_won_word(VICTOR) == "wait", "back, and still reading")
  c.peers[0].present = false
  pass(601)
  assert(c:_won_word(VICTOR) == nil, "gone for good: only the limit")
end

-- ---- the reserve's party ----------------------------------------------------------------------------------------------

-- A 100-byte Pokemon (encrypted as the game keeps it: personality, trainer id, species, experience, level, HP)
local ORD = { "GAEM", "GAME", "GEAM", "GEMA", "GMAE", "GMEA", "AGEM", "AGME", "AEGM", "AEMG", "AMGE", "AMEG",
  "EGAM", "EGMA", "EAGM", "EAMG", "EMGA", "EMAG", "MGAE", "MGEA", "MAGE", "MAEG", "MEGA", "MEAG" }
local function mon(pid, otid, species, exp, level, hp)
  local key = pid ~ otid
  local sec = {}
  for i = 0, 11 do sec[i] = 0 end
  local g = ORD[pid % 24 + 1]:find("G") - 1
  sec[g * 3], sec[g * 3 + 1] = species, exp
  local words = {}
  for i = 0, 11 do words[#words + 1] = string.pack("<I4", sec[i] ~ key) end
  local head = string.pack("<I4I4", pid, otid) .. string.rep("\255", 11) .. "\2" .. string.rep("\0", 12)
  local tail = string.rep("\0", 4) .. string.char(level or 5) .. "\0" .. string.pack("<I2", hp or 10) .. string.rep("\0", 12)
  return head .. table.concat(words) .. tail
end
local function hex(b) return (b:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
local function set_party(w, s, list)
  local m = w.env[s + 1].mem
  for i, b in ipairs(list) do for k = 1, 100 do m.write8(A.gPlayerParty + (i - 1) * 100 + k - 1, b:byte(k)) end end
  m.write8(A.gPlayerPartyCount, #list)
end
local function slot(w, s, i) return w.env[s + 1].mem.readRange(A.gPlayerParty + (i - 1) * 100, 100) end
local function rbs(w)
  local n = 0
  for _, e in ipairs(w.relay.log) do if e.msg.t == "gf" and e.msg.k == "rb" then n = n + 1 end end
  return n
end

-- A and B fight, C is the reserve with three Pokemon: its first two go out, one to each fighter, slot 2 of each battle party
local C1, C2, C3 = mon(21, 9, 252, 300, 10), mon(22, 9, 255, 300, 10), mon(23, 9, 258, 300, 10)
local function lend_trio(c_party)
  local w = trio()
  set_party(w, 0, { mon(1, 1, 277, 100), mon(2, 1, 280, 100) })
  set_party(w, 1, { mon(11, 5, 283, 100), mon(12, 5, 286, 100) })
  set_party(w, 2, c_party or { C1, C2, C3 })
  w.c[3].save:set_money(1000)
  open_card(w, 0)
  press(w, 0); press(w, 1); press(w, 2); w.frames(30)
  return w
end

function T.the_reserve_lends_its_first_two()
  local w = lend_trio()
  local a, b, c = w.c[1], w.c[2], w.c[3]
  assert(c.lend and c.lend.state == "out" and not c.pair:busy(), "C lent, it does not fight")
  assert(c.holding and c:_lend_holds(), "the reserve's controls are held while its Pokemon are out")
  -- a challenged reserve: its own trainer script holds the controls (ours would clear its lock when it lets go)
  local bp0 = c.bp
  c.bp = { held_script = true }
  assert(not c:_lend_holds(), "a challenged reserve's script keeps its own lock")
  c.bp = bp0
  assert(slot(w, 2, 1) == C1 and slot(w, 2, 2) == C2 and slot(w, 2, 3) == C3, "the reserve's party is not touched")
  assert(a.pair.lent == C1 and b.pair.lent == C2, "the first to the first fighter, the second to the second")
  for s = 0, 1 do
    assert(w.env[s + 1].mem.read8(A.gPlayerPartyCount) == 3 and slot(w, s, 3) == (s == 0 and C1 or C2),
      "fighter " .. s .. ": the two chosen and the reserve's in slot 2")
    assert(w.c[s + 1].pair:trio3(), "fighter " .. s .. " knows the battle is the trio's")
    assert(w.c[s + 1].box:u8("XFLAGS") & 1 == 1, "fighter " .. s .. ": no traded bonus in a trio battle")
  end
  -- the status line: the reserve watches the first fighter's battle
  c.peers[0].bb = c.peers[0].bb or { with = 1 }
  local v = c:battle_view()
  assert(v and v.on and v.fight == false and v.watch == 0 and v.seat == 2, "the reserve's watch is the first fighter")
  local C1b, C2b = mon(21, 9, 252, 900, 11), mon(22, 9, 255, 500, 10)
  a.pair.lend_back = { mons = { hex(C1b), hex(C2b) }, share = 303, lost = false, ml = 50, won = true }
  w.frames(5)
  assert(rbs(w) == 1, "the master sends it once")
  assert(slot(w, 2, 1) == C1b and slot(w, 2, 2) == C2b and slot(w, 2, 3) == C3, "the copies come home, in their own slots")
  assert(c.save:money() == 1303, "the reserve's third of the prize")
  w.frames(5)
  assert(rbs(w) == 1)
  assert(not (c.lend and c.lend.state == "out") and not c:_lend_holds(), "the hold lets go")
  assert(c:battle_view() == nil, "no watch once its Pokemon are back")
end

-- The second fighter's game ended the battle, sent its party and dropped while the first one still reads the last messages: the
-- battle is over for both, so the first one's ends by itself and the pick stays until it does (the reserve gets its result).
function T.a_fighter_who_finished_first_and_dropped_cancels_nothing()
  local function last_messages()
    local w = lend_trio()
    local a = w.c[1]
    assert(a.bp and a.bp.began and a.bp.q[1] == 0, "the first fighter's battle is under way")
    w.env[1].mem.write32(A.gMain + 4, 1) -- the battle is still on the screen
    a.pair.state, a.pair.partner_pm = "battle", string.rep("\0", 600)
    return w, a
  end
  for _, how in ipairs({ "drop", "bx" }) do
    local w, a = last_messages()
    local said = {}
    local event = a.event
    function a.event(s, kind, d, key) said[#said + 1] = kind; return event(s, kind, d, key) end
    if how == "drop" then a:_trio_left(1) else a:_bpk_clear("aborted", false, true) end
    w.frames(5)
    assert(a.bp and not a.pair.aborting and a.box:u8("PB_ABORT") == 0, how .. ": the pick and the battle go on")
    assert(not table.concat(said, ","):find("bx"), how .. ": nothing is announced as cancelled")
    local n = 0
    a:_bpk_finished({ outcome = pair.OUTCOME.WON })
    w.frames(3)
    for _, e in ipairs(w.relay.log) do if e.msg.t == "br" and e.msg.won == true then n = n + 1 end end
    assert(n == 1 and not a.bp, how .. ": the result goes to the others")
  end
  -- one that never ends is cut after the wait, and the pick closes with it
  local w, a = last_messages()
  a:_trio_left(1)
  a.pair.finishing.from = a.pair.finishing.from - pair.FINISH_WAIT
  w.frames(5)
  assert(a.pair.aborting and a.box:u8("PB_ABORT") == 1 and a.bp, "cut after the wait")
  a.box:set_u8("PB_ABORT", 2) -- the stub answers: back on the map
  w.env[1].mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  w.frames(10)
  assert(not a.pair:busy() and not a.bp, "nothing is left open")
end

-- A fighter's game was reset while the other one's battle goes on to its end: that one cancels nothing, so the reset game closes the
-- pick for itself and for the reserve (a card left open would hold the trainer's script and let nobody open another)
function T.a_fighter_who_was_reset_after_the_other_finished_leaves_no_card()
  for who = 0, 1 do
    local w = lend_trio()
    local me, other, c = w.c[who + 1], w.c[2 - who], w.c[3]
    for s = 0, 1 do
      w.env[s + 1].mem.write32(A.gMain + 4, 1)
      w.c[s + 1].pair.state = "battle"
    end
    other.pair.partner_pm = string.rep("\0", 600)
    w.env[who + 1].mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0)
    w.frames(10)
    assert(not me.bp and not me.pair:busy(), "fighter " .. who .. ": nothing of the battle is left in the reset game")
    assert(not c.bp, "fighter " .. who .. ": the reserve's card is closed")
    assert(other.bp and other.pair.finishing and not other.pair.aborting, "fighter " .. who .. ": the other one's battle goes on")
    other:_bpk_finished({ outcome = pair.OUTCOME.WON })
    assert(not other.bp, "fighter " .. who .. ": and closes with its end")
  end
end

-- The reserve's evolution still waits when its Pokemon go out to another battle: it is owed, and comes with the next one's end
function T.the_reserves_evolution_outlives_its_next_lend()
  local C1b, C1c = mon(21, 9, 252, 900, 11), mon(21, 9, 252, 1500, 12)
  local function lent_again()
    local w = lend_trio()
    local a, c = w.c[1], w.c[3]
    a.pair.lend_back = { mons = { hex(C1b), hex(C2) }, share = 0, lost = false, ml = 50, won = true }
    c._free_for_pair = function() return false end
    w.frames(5)
    assert(c.lend and c.lend.state == "evolve")
    c:_lend_out({ q = { 0, 1 } })
    assert(c.lend.state == "out" and #c.pair.owed == 1, "lent again: the evolution is owed")
    return c
  end
  local c = lent_again()
  c:_lend_on_rb({ s = c.lend.k, mons = { hex(C1c) }, won = true })
  assert(c.lend.state == "evolve" and #c.lend.evo == 1 and c.lend.evo[1].id == C1c and not c.pair:owes(), "once, as the last battle left it")
  c = lent_again()
  c:_lend_on_rb({ s = c.lend.k, mons = { hex(C1b) }, lost = true })
  assert(c.lend.state == "white" and c.pair:owes(), "a lost one leaves it owed")
end

-- The reserve moved its party around while it was waiting to evolve: the evolution goes to the one that levelled up
function T.the_reserves_evolution_follows_its_pokemon()
  local w = lend_trio()
  local a, c = w.c[1], w.c[3]
  local C1b = mon(21, 9, 252, 900, 11)
  a.pair.lend_back = { mons = { hex(C1b), hex(C2) }, share = 0, lost = false, ml = 50, won = true }
  c._free_for_pair = function() return false end -- busy: the evolution waits
  w.frames(5)
  assert(c.lend and c.lend.state == "evolve" and #c.lend.evo == 1 and slot(w, 2, 1) == C1b)
  set_party(w, 2, { C3, C2, C1b })
  c._free_for_pair = function() return true end
  c.bp = nil -- the first fighter's result came
  local cmd = c:_lend_cmd()
  assert(cmd and cmd.arg == 2, "the slot it is in now")
  -- not in the party any more: nothing to ask, and the lend ends
  c.lend.ev, c.lend.evo = nil, { { slot = 1, id = C1b } }
  set_party(w, 2, { C3, C2 })
  for k = 0, 99 do w.env[3].mem.write8(A.gPlayerParty + 200 + k, 0) end
  assert(c:_lend_cmd() == nil and #c.lend.evo == 0)
  w.frames(2)
  assert(not c.lend, "nothing is waited for")
end

-- A loss: the reserve's game whites out with the native routine and pays as the fighters do (a quarter of its money by default)
function T.a_loss_whites_the_reserve_out()
  local w = lend_trio()
  local a, c = w.c[1], w.c[3]
  local m = w.env[3].mem
  c.save:set_money(1200) -- what it has when its game whites out counts, not what it had when it lent (1000)
  a.pair.lend_back = { mons = { hex(C1), hex(C2) }, share = 0, lost = true, ml = 50, won = false }
  w.frames(5)
  assert(c.lend and c.lend.state == "white", "lost: the whiteout is due")
  assert(c.bp, "the order is still open (the first fighter's result is not in)")
  a:send({ t = "br", s = 0, won = false, echo = true })
  w.frames(5)
  assert(not c.bp and c.lend.state == "whiting", "free: the routine runs")
  assert(m.read32(A.gMain + 4) == N("CB2_WhiteOut"), "the game's own whiteout")
  w.frames(c.WHITEOUT_FRAMES + 2)
  assert(c.lend and c.save:money() == 1200, "it pays once the routine is done")
  m.write32(A.gMain + 4, A.CB2_Overworld | 1) -- the routine warped to the last heal spot and the field runs again
  w.frames(3)
  assert(not c.lend and c.save:money() == pair.loss_money(1200, 50), "the trio's loss, once")
  assert(m.read16(0x04000054) == 0, "the fade is cleared")
end

-- The reserve whites out alone in a League's second room: the game's own reset puts the League back for the three, and the two
-- still inside are brought out to it, each by its own game (lib/coop/leash.lua, Coop:_put_back_tick)
local function reserve_whited_out(ask)
  local STATE = 0x92 -- a shared story var
  local w = lend_trio()
  local a, c = w.c[1], w.c[3]
  local m = w.env[3].mem
  for i = 1, 3 do
    F.world(w.env[i]); F.league(w.env[i], STATE, true); F.set_var(w.env[i], STATE, 3)
    F.place_player(w.env[i], 1, 3, 2 + i, 3, 2)
  end
  a.pair.lend_back = { mons = { hex(C1), hex(C2) }, share = 0, lost = true, ml = 50, won = false }
  w.frames(5)
  a:send({ t = "br", s = 0, won = false, echo = true })
  w.frames(c.WHITEOUT_FRAMES + 7)
  assert(c.lend.state == "whiting", "the routine runs")
  w.c[1].pair.state, w.c[2].pair.state = nil, nil -- the fighters' battle, which this world does not play, is over
  w.frames(120)
  assert(not (w.c[1].follow_in or w.c[1].follow or w.c[2].follow_in or w.c[2].follow), "nobody moves before the reset")
  if ask then for i = 1, 3 do w.c[i]:_rules().story_follow = "ask" end end
  F.set_var(w.env[3], STATE, 1); F.place_player(w.env[3], 0, 9, 4, 18, 2) -- the reset, and the heal place
  m.write32(A.gMain + 4, A.CB2_Overworld | 1)
  local to = {}
  for _ = 1, 200 do
    w.frames(1)
    for i = 1, 3 do local f = w.c[i].follow_in or w.c[i].follow; to[i] = to[i] or f and f.g .. ":" .. f.m end
  end
  assert(F.var(w.env[1], STATE) == 1 and F.var(w.env[2], STATE) == 1, "the reset reached the two inside")
  return w, to
end

function T.a_reserve_whited_out_of_a_league_brings_the_other_two_out()
  local _, to = reserve_whited_out(false)
  assert(to[1] == "0:9" and to[2] == "0:9" and not to[3], tostring(to[1]) .. " " .. tostring(to[2]) .. " " .. tostring(to[3]))
end

-- Under "ask" the two inside are offered it, and it takes each to the one outside, never to the other one inside
function T.a_reserve_whited_out_under_ask_the_other_two_are_offered_the_way_out()
  local w, to = reserve_whited_out(true)
  assert(not (to[1] or to[2] or to[3]), "nobody is moved")
  assert(w.c[1]:leash_view().far and w.c[2]:leash_view().far and not w.c[3]:leash_view(), "offered to the two inside")
  for i = 1, 2 do
    assert(w.c[i]:go_partner(), "pressed " .. i)
    local f
    for _ = 1, 60 do f = w.c[i].follow or w.c[i].follow_in; if f then break end w.frames(1) end
    assert(f and f.g == 0 and f.m == 9, "to the one outside")
  end
end

-- The first fighter leaves after it returned the lent Pokémon and before its result closes the order: nothing more is owed, the
-- order goes and the whiteout still runs (the lend names no fighters by then: this was an error on every frame)
function T.the_first_fighter_leaving_after_the_return_closes_the_order()
  local w = lend_trio()
  local a, c = w.c[1], w.c[3]
  a.pair.lend_back = { mons = { hex(C1), hex(C2) }, share = 0, lost = true, ml = 50, won = false }
  w.frames(5)
  assert(c.lend and c.lend.state == "white" and c.bp, "returned, the order still open")
  w.relay.drop(a.sock); a:disconnect(); w.frames(5)
  assert(not c.bp and not c.holding, "the order goes and the hold with it")
  assert(c.lend and c.lend.state == "whiting", "and the reserve still whites out")
end

-- The order is out and the reserve lent, but the second fighter drops before the battle begins: nothing comes back and the first
-- fighter says so, in whatever order the drop and the reserve's `rm` reach it. The reserve is not held until LEND_GRACE
function T.a_battle_that_never_began_frees_the_reserve_at_once()
  for n = 0, 4 do
    local w = trio()
    for s = 0, 2 do set_party(w, s, { mon(10 * s + 1, s, 252, 500, 10), mon(10 * s + 2, s, 255, 500, 10) }) end
    open_card(w, 0)
    press(w, 0); press(w, 1)
    w.c[3]:pick_join(); w.frames(n)
    local b = w.c[2]
    w.relay.drop(b.sock); b:disconnect()
    w.frames(60)
    local c = w.c[3]
    if not w.c[1].pair:busy() then -- a battle already under way is cut by the code, which this fake game does not have
      assert(not c.lend and not c.holding, n .. ": the reserve is held, lend " .. tostring(c.lend and c.lend.state))
      assert(rbs(w) <= 1, n .. ": told once")
    end
    if n == 1 then assert(rbs(w) == 1, "the case itself: lent, and told that nothing comes back") end
  end
end

-- a hold taken before the battle is forgotten once the game leaves the
-- overworld, never released later under the engine's own lock (FireRed's whiteout locks the field and waits for a press)
function T.a_hold_from_before_the_battle_is_never_released_under_the_engines_lock()
  local w = open_card(trio(), 0)
  local b, m = w.c[2], w.env[2].mem
  press(w, 1)
  assert(b.holding and m.read8(A.sLockFieldControls) == 1, "B pressed: its controls are held while it waits")
  m.write32(A.gMain + 4, N("CB2_WhiteOut")) -- the battle is over and lost: the game's own whiteout
  w.frames(1)
  assert(not b.holding, "out of the overworld: the hold is forgotten")
  b.bp = nil -- the order is over
  m.write32(A.gMain + 4, A.CB2_Overworld | 1)
  m.write8(A.sLockFieldControls, 1) -- the field callback locks while its message waits for a press
  w.frames(3)
  assert(m.read8(A.sLockFieldControls) == 1, "the engine's lock is not cleared by a stale release")
end

-- A reserve with one Pokemon that can fight lends it to the first fighter only; with none it is no reserve
function T.a_reserve_with_one_or_none()
  local w = lend_trio({ C1, mon(22, 9, 255, 300, 10, 0) })
  assert(w.c[1].pair.lent == C1 and w.c[2].pair.lent == false, "one: the first fighter's slot only")
  assert(w.c[3].lend and w.c[1].pair:trio3() and w.c[2].pair:trio3(), "still the trio's battle (thirds)")
  assert(w.env[2].mem.read8(A.gPlayerPartyCount) == 2, "the second fighter's party: its two")
  w = lend_trio({ mon(22, 9, 255, 300, 10, 0) })
  assert(w.c[1].pair.lent == false and w.c[2].pair.lent == false and not w.c[3].lend, "none: no reserve")
  assert(not w.c[1].pair:trio3() and not w.c[3]:_lend_holds(), "a pair battle as in a plain trio pick")
  w.frames(5)
  assert(w.c[1].pair:busy(), "the battle goes on")
end

-- The reserve drops: the battle goes on; what comes back waits in the relay and is taken late, even after the hold let go
function T.a_late_rb_is_still_taken()
  local w = lend_trio()
  local a, c = w.c[1], w.c[3]
  c:_lend_free("test")
  assert(not c.lend and not c:_lend_holds())
  local C1b = mon(21, 9, 252, 900, 10)
  a.pair.lend_back = { mons = { hex(C1b) }, share = 10, lost = false, ml = 50, won = true }
  w.frames(5)
  assert(slot(w, 2, 1) == C1b and c.save:money() == 1010, "the late copy and share")
  -- the relay sends it again (a hello asks for what is after QIN): taken once
  local again = nil
  for _, e in ipairs(w.relay.log) do if e.msg.t == "gf" and e.msg.k == "rb" then again = e.msg end end
  c:_lend_on_rb(again)
  assert(c.save:money() == 1010, "once per key")
end

-- The reserve's connection drops and it plays on alone; the battle's result reaches it later
local function played_on(w)
  local c = w.c[3]
  local k = c.lend.k
  w.relay.drop(c.sock, true)
  c:disconnect()
  w.frames(5)
  return c, k
end

function T.a_late_rb_leaves_what_the_reserve_trained_alone()
  for _, forgot in ipairs({ false, true }) do -- with the record of the loan, and without it
    local w = lend_trio()
    local c, k = played_on(w)
    local trained = mon(21, 9, 252, 5000, 20)
    set_party(w, 2, { trained, C2, C3 })
    if forgot then c.lent_out = nil end
    local fought = mon(22, 9, 255, 900, 11)
    c:_lend_on_rb({ s = k, mons = { hex(mon(21, 9, 252, 900, 11)), hex(fought) }, won = true, share = 0 })
    assert(slot(w, 2, 1) == trained, "what it trained alone stays")
    assert(slot(w, 2, 2) == fought, "the other comes back as the battle left it")
  end
end

function T.a_late_loss_is_paid_from_the_money_of_that_moment()
  for _, now in ipairs({ 400, 3000 }) do
    local w = lend_trio()
    local c, k = played_on(w)
    c.save:set_money(now) -- spent or won alone since the loan (1000 then)
    c:_lend_on_rb({ s = k, mons = { hex(C1), hex(C2) }, lost = true, ml = 50, share = 0 })
    c.bp, c.pending = nil, nil
    w.frames(5)
    local m = w.env[3].mem
    assert(c.lend and c.lend.state == "whiting", "the routine runs")
    c.save:set_money(now // 2) -- the native routine takes half
    w.frames(c.WHITEOUT_FRAMES + 2)
    m.write32(A.gMain + 4, A.CB2_Overworld | 1)
    w.frames(3)
    assert(c.save:money() == pair.loss_money(now, 50), now .. " -> " .. c.save:money())
  end
end

-- A duo room never opens the card
function T.a_duo_never_opens_the_card()
  local c = Coop.new(F.rom_env())
  assert(c:_bpk_ready() == false and c:pick_view() == nil and c:pick_join() == false)
end

-- The second of the pick has nothing that can fight (its whiteout is held back by the open card): no battle with an empty team
function T.a_second_fighter_with_nothing_to_fight_does_not_accept()
  local w = open_card(trio(), 0)
  set_party(w, 1, { mon(11, 5, 283, 100, 10, 0), mon(12, 5, 286, 100, 10, 0) })
  press(w, 0); press(w, 1); press(w, 2)
  w.frames(30)
  assert(not w.c[2].pair:busy(), "B began a pair battle with no Pokemon")
  w.frames(3000) -- A's few tries, then the card closes
  assert(not w.c[1].pair:busy() and not w.c[1].pb_request, "A is not left waiting")
end

-- A reset with no pair battle and no request under way still drops what was waiting to be written into the game
function T.a_reset_drops_what_waited_for_the_game_that_is_gone()
  local w = open_card(trio(), 0)
  local c = w.c[2]
  c.pb_fallback, c.pb_release, c.pb_continue, c.duel_go = true, true, true, { f = 1, till = c.frame + 600 }
  w.env[2].mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0)
  c:_pump_pair()
  assert(not c.pb_fallback and not c.pb_release and not c.pb_continue and not c.duel_go,
    string.format("left over: %s %s %s %s", c.pb_fallback, c.pb_release, c.pb_continue, c.duel_go))
end

-- "ps" of a session that is over is not announced
function T.a_choice_from_an_old_session_is_not_announced()
  local w = open_card(trio(), 0)
  local c, said = w.c[1], 0
  c.notify = function() said = said + 1 end
  press(w, 0); press(w, 1); press(w, 2); w.frames(30)
  assert(c.pair:busy(), "the pair battle runs")
  said = 0
  c:_handle({ t = "ps", sel = { 1, 2 }, sp = { 283, 286 }, s = c.pair.o.sid + 1, from = 1 })
  assert(said == 0, "announced " .. said)
  c:_handle({ t = "ps", sel = { 1, 2 }, sp = { 283, 286 }, s = c.pair.o.sid, from = 1 })
  assert(said == 1, "this session's choice is announced: " .. said)
end

-- The last battle of a League won by `inside` (seats from 0) with the others' teams fallen: they are at the heal place, the story put
-- back; each winner's Hall of Fame script is in the fade before the special. Three games at joint save 3
local names = require("lib.names")
local CTX, STAND, SCENE = names("sGlobalScriptContext"), mailbox.ADDR + mailbox.OFF.UI_SCRIPT, 0x08F18940
local STATUS, LOCK, CLEAR = A.sGlobalScriptContextStatus, A.sLockFieldControls, require("data.flags").named.FLAG_SYS_GAME_CLEAR
local function title_won_by(inside)
  local STATE, w = 0x92, trio()
  for i = 1, 3 do
    local env = w.env[i]
    F.world(env); F.league(env, STATE); F.set_var(env, STATE, 1); F.set_var(env, Coop.SAVE_VAR, 3)
    F.place_player(env, 0, 9, 4, 14 + 2 * i, 2)
  end
  for _, s in ipairs(inside) do
    local env, m = w.env[s + 1], w.env[s + 1].mem
    m.write32(names("gSpecials") + 3 * 4, names("GameClear") | 1)
    for k, b in ipairs({ 0x25, 0x03, 0x00, 0x02 }) do m.write8(SCENE + k - 1, b) end -- special 3; end
    m.write8(0x08F18490, 2); m.write16(0x08F184A0, 0x4001); m.write16(0x08F184A2, 0); m.write32(0x08F184A4, SCENE)
    m.write8(STATUS, 1)
    F.place_player(env, 1, 3, 3 + s, 3, 2)
  end
  w.frames(6)
  for _, s in ipairs(inside) do F.place_player(w.env[s + 1], 1, 4, 3 + s, 3, 2) end
  w.frames(6)
  for _, s in ipairs(inside) do w.env[s + 1].mem.write8(STATUS, 2) end
  w.frames(200)
  for _, s in ipairs(inside) do
    local m = w.env[s + 1].mem
    assert(w.c[s + 1].at_map.alone, "its scene plays alone")
    m.write32(CTX + 8, SCENE); m.write8(STATUS, 0); m.write8(LOCK, 1)
  end
  w.frames(1)
  for _, s in ipairs(inside) do
    local m = w.env[s + 1].mem
    assert(m.read32(CTX + 8) == STAND, "parked")
    m.write32(CTX + 8, STAND + 1); m.write8(STATUS, 1)
  end
  return w
end

local function joint_numbers(w)
  local t = {}
  for i = 1, 3 do t[i] = F.var(w.env[i], Coop.SAVE_VAR) end
  return table.concat(t, ",")
end

-- Whoever wins, alone or two of them, ends in one joint save of the three, and the ones outside save with the title in
function T.a_title_won_by_one_or_two_of_three_is_one_joint_save_of_all()
  for _, inside in ipairs({ { 0 }, { 1 }, { 2 }, { 0, 1 }, { 1, 2 }, { 0, 2 } }) do
    local w, won, who = title_won_by(inside), {}, "won by " .. table.concat(inside, ",")
    for _, s in ipairs(inside) do won[s + 1] = true end
    w.frames(900)
    assert(joint_numbers(w) == "4,4,4", who .. ": " .. joint_numbers(w))
    for i = 1, 3 do
      local c, env = w.c[i], w.env[i]
      assert(not c.lone_end and not c.must_reload and not c.native_save, who .. ": nobody left waiting")
      if won[i] then assert(env.mem.read8(STATUS) == 0, who .. ": the winner's scene goes on")
      else assert(env.saves == 1 and F.flag(env, CLEAR) == 1, who .. ": saved once, with the title") end
    end
  end
end

function T.a_title_won_by_one_of_three_waits_for_the_busy_one_and_not_for_the_one_who_left()
  local w = title_won_by({ 0 })
  local m = w.env[3].mem
  m.write8(LOCK, 1); m.write8(STATUS, 1) -- in a menu
  w.frames(600)
  assert(joint_numbers(w) == "3,3,3" and w.c[1].lone_end, "waited for: " .. joint_numbers(w))
  m.write8(LOCK, 0); m.write8(STATUS, 2); w.frames(300)
  assert(joint_numbers(w) == "4,4,4" and not w.c[1].lone_end, "free again: " .. joint_numbers(w))
  w = title_won_by({ 1 })
  w.relay.drop(w.c[3].sock); w.c[3]:disconnect(); w.frames(900)
  assert(joint_numbers(w) == "4,4,3" and not w.c[2].lone_end, "the two who are there: " .. joint_numbers(w))
end

-- One wins, another is busy for over a minute: whoever played on stays when the winner is back, and the three save together
function T.a_title_saved_alone_by_one_of_three_takes_nobody_back()
  local w = title_won_by({ 0 })
  local m, mw = w.env[3].mem, w.env[1].mem
  m.write8(LOCK, 1); m.write8(STATUS, 1)
  w.frames(4200)
  assert(joint_numbers(w) == "4,3,3" and not w.c[1].lone_end, "alone: " .. joint_numbers(w))
  mw.write32(A.gMain + 4, 0x08000001); mw.write16(A.gSaveAttemptStatus, 1); w.frames(300) -- saved; the credits
  local magic = mailbox.ADDR + mailbox.OFF.MAGIC
  mw.write32(magic, 0); mw.write8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE, 0)
  mw.write32(A.gMain, A.CB1_Overworld | 1); mw.write8(LOCK, 0); mw.write32(A.gMain + 4, 0); w.frames(60)
  F.place_player(w.env[1], 3, 1, 5, 5, 2)
  mw.write32(A.gMain + 4, A.CB2_Overworld | 1); mw.write8(STATUS, 2); w.frames(300)
  assert(not w.c[2].must_reload and not w.c[3].must_reload, "nobody goes back")
  m.write8(LOCK, 0); m.write8(STATUS, 2); w.frames(2500)
  local a, b, c = joint_numbers(w):match("(%d+),(%d+),(%d+)")
  assert(a == b and b == c and tonumber(a) > 4, "one joint save of the three: " .. joint_numbers(w))
  for i = 1, 3 do assert(not w.c[i].must_reload and w.c[i].trade.owed == nil) end
end

-- The winner drops during the credits and the other two save together meanwhile: their save is not the winner's
function T.a_save_of_the_other_two_never_takes_the_number_of_a_title_saved_alone()
  local w = title_won_by({ 0 })
  local m, mw = w.env[3].mem, w.env[1].mem
  m.write8(LOCK, 1); m.write8(STATUS, 1)
  w.frames(4200)
  assert(joint_numbers(w) == "4,3,3", "alone: " .. joint_numbers(w))
  mw.write32(A.gMain + 4, 0x08000001); mw.write16(A.gSaveAttemptStatus, 1); w.frames(300)
  w.relay.drop(w.c[1].sock); w.c[1]:disconnect(); w.c[1].reconnect_at = nil
  m.write8(LOCK, 0); m.write8(STATUS, 2); w.frames(60)
  w.env[2].mem.write8(mailbox.ADDR + mailbox.OFF.SV_STATE, mailbox.SV.ASK); w.frames(600)
  local a, b, c = joint_numbers(w):match("(%d+),(%d+),(%d+)")
  assert(a == "4" and b == c and tonumber(b) > 4, "the two saved under another number: " .. joint_numbers(w))
end

return T
