-- SPDX-License-Identifier: GPL-3.0-or-later

-- The world gates for three. The story gate (both others near and free, a battle
-- closes it: "bb"), the story doors (both others on the screen), story follow, the invitation, lock-step and the NPC sync for two
-- guests, split play (the "individual" story mode in a trio: the gate looks at those together) and Reunite pair by pair.
local F = require("test.fake")
local Coop = require("lib.coop")
local npcs = require("lib.npcs")
local tune = require("lib.tune")
local policy = require("lib.flagpolicy")
local reunite = require("lib.reunite")
local solo = require("lib.solo")
local mailbox = require("lib.mailbox")
local syms = require("data.symbols")
local A = syms.addr
local T = {}

local SAVE_VAR = Coop.SAVE_VAR
local NONE = { poll = function() end }
local POS = { group = 0, map = 9, x = 10, y = 10 }

-- A (host, seat 0), B (seat 1) and C (seat 2) on one map, two tiles apart, free (as test/trio_test.lua builds them)
local function trio()
  local relay = F.trio_relay()
  local w = { relay = relay, env = {}, c = {} }
  local spots = { { 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 }, { 0, 9, 14, 10, 1, 0 } }
  for i = 1, 3 do
    local env = F.rom_env()
    F.game_boot(env, table.unpack(spots[i]))
    env.socket, env.tr_auto = relay.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_var(env, SAVE_VAR, 0)
    w.env[i] = env
    w.c[i] = Coop.new(env)
  end
  w.a, w.b, w.cc = w.c[1], w.c[2], w.c[3]
  function w.frames(k)
    for _ = 1, k do
      for i = 1, 3 do relay.pump(w.c[i].sock or NONE) end
      for i = 1, 3 do w.c[i]:on_frame(); F.stub_frame(w.env[i]) end
    end
  end
  assert(w.a:host("127.0.0.1", nil, 3))
  w.frames(1)
  for i = 2, 3 do
    local c = w.c[i]
    assert(c:connect("127.0.0.1"))
    c.joining = { addr = "127.0.0.1", room = w.a.room }
    c:install()
    c:send({ t = "join", room = w.a.room, seat = i - 1 })
    w.frames(3)
  end
  w.frames(5)
  assert(w.b.seat == 1 and w.cc.seat == 2 and w.a.trio, "a trio room, seats 0, 1, 2")
  return w
end

-- What the relay forwarded of type t from seat `from` since log index i: its targets ("1,2") and the message, the last one
local function last_routed(w, t, from, i)
  local to, msg
  for k = i or 1, #w.relay.log do
    local e = w.relay.log[k]
    if e.msg.t == t and (from == nil or e.from == from) then
      table.sort(e.to)
      to, msg = table.concat(e.to, ","), e.msg
    end
  end
  return to, msg
end

local function at(c, s, x, y, map) c.peers[s].remote = { group = 0, map = map or 9, x = x, y = y, dir = 1 } end
local function battle(env, on) env.mem.write8(A.gMain + tune.GMAIN_INBATTLE, on and tune.INBATTLE_BIT or 0) end

-- A guest entering with a save picked does not take the place of the other guest's request still waiting for Player 1
function T.a_pick_on_entering_does_not_drop_the_other_guests_request()
  local w = trio()
  w.frames(200)
  local a = w.a
  a.cp = { find = function(_, _, id) return { id = id }, nil end, common = function() return "p" end, idx = { pairs = {} } }
  a:_pp_open({}) -- Coop:checkpoints opens both together
  a.cp_pair = "p"
  a._trio_cp_both = function() a.cp_both = { one = true, two = true }; return { "one", "two" } end
  a._trio_cp_bring = function() return false end
  a.gbox.on = false
  local mine = { id = "one", label = "one", from = 1 }
  a.cp_req = mine
  a:_trio_cp_hello_of({ t = "kl", w = "two", p = {} }, 2, 1) -- a guest that showed to be of the pair, with the other one here
  assert(a.cp_req == mine, "seat 1's request was replaced by " .. tostring(a.cp_req and a.cp_req.id))
end

-- The first seat is away: the one that is left is drawn once, on its own ghost (it was drawn on both, one over the other)
function T.with_a_seat_away_the_other_is_drawn_once()
  local w = trio()
  local pos = { group = 0, map = 9, x = 14, y = 10, dir = 1 }
  local function drawn()
    local r1, r2 = w.cc:_ghost_targets(pos)
    local s1, s2 = w.cc:_shown_remote(pos, r1, 1), w.cc:_shown_remote(pos, r2, 2)
    return (s1 and s1.x or "-") .. " " .. (s2 and s2.x or "-")
  end
  at(w.cc, 0, 10, 10); at(w.cc, 1, 12, 10)
  assert(drawn() == "10 12", drawn())
  w.relay.drop(w.a.sock)
  w.frames(5)
  at(w.cc, 1, 12, 10)
  w.cc.remote = w.cc.peers[1].remote
  assert(drawn() == "- 12", drawn())
end

-- A lock-step scene waits for both others, so its wait notice names both (it named the nearest only)
function T.a_lock_step_wait_names_the_two_others()
  local w = trio()
  w.frames(200)
  local a, said = w.a, {}
  a.notify = function(_, text) said[#said + 1] = text end
  a.last_notice = -100000
  a:_ls_blocked(POS, 0x08200000)
  local text = table.concat(said, "|")
  assert(a.ls_out and text:find("2", 1, true) and text:find("3", 1, true), "notice: " .. text)
end

-- Everybody takes Player 1's character, never that of whoever is nearest: the two guests side by side swapped theirs for ever
function T.the_character_is_player_1s_not_the_nearest_players()
  local w = trio()
  local function takes(c, gender)
    local pos = { group = 0, map = 9, x = 14, y = 10, dir = 1, gender = gender }
    c.env.mem.write8(A.gPlayerAvatar, 1)
    c.trio_pos = pos
    c:_trio_aggregate()
    local cmd = c:_story(pos)
    return cmd and cmd.cmd == mailbox.CMD.SET_GENDER and cmd.arg or "-"
  end
  for _, g in ipairs({ { 0, 1 }, { 1, 0 } }) do -- Player 1's, and the other guest's
    for s, c in ipairs({ w.b, w.cc }) do
      at(c, 0, 30, 30); at(c, 3 - s, 13, 10)
      c.peers[0].remote.gender, c.peers[3 - s].remote.gender = g[1], g[2]
      assert(takes(c, g[1]) == "-", "seat " .. s .. " has Player 1's already: " .. takes(c, g[1]))
      assert(takes(c, g[2]) == g[1], "seat " .. s .. " takes Player 1's: " .. takes(c, g[2]))
    end
  end
  w.relay.drop(w.a.sock)
  w.frames(5)
  at(w.cc, 1, 13, 10); w.cc.peers[1].remote.gender = 1
  assert(takes(w.cc, 0) == "-", "Player 1 is away: nobody changes")
end

-- One of the three is at another joint save: all are told, whoever stands nearest (only the nearest player's number was looked at)
function T.the_saves_that_differ_are_told_to_the_three()
  local w = trio()
  w.frames(200)
  for i, c in ipairs(w.c) do assert(c.synced and not c.differ_told, "seat " .. i - 1 .. " together, the same save") end
  F.set_var(w.env[1], SAVE_VAR, 2); F.set_var(w.env[2], SAVE_VAR, 2); F.set_var(w.env[3], SAVE_VAR, 1)
  for _ = 1, 40 do
    at(w.a, 1, 11, 10); at(w.a, 2, 30, 30); at(w.b, 0, 11, 10); at(w.b, 2, 30, 30); at(w.cc, 0, 30, 30); at(w.cc, 1, 30, 30)
    w.frames(10)
  end
  for i, c in ipairs(w.c) do assert(c.synced and c.differ_told, "seat " .. i - 1 .. " was not told") end
end

-- A cheat enabled by a player who is not the nearest flags the other saves too (only the nearest one's life was looked at)
function T.a_cheat_of_the_far_player_flags_this_save_too()
  local cheats = require("lib.cheats")
  local w = trio()
  w.frames(200)
  assert(w.a.synced and not cheats.on(w.a.save), "together, no cheats")
  assert(cheats.record(w.cc.save, "partner"))
  w.cc:_send_ck()
  for _ = 1, 40 do at(w.a, 1, 11, 10); at(w.a, 2, 30, 30); w.frames(10) end
  assert(cheats.on(w.a.save), "Player 1's save was not flagged")
end

-- ---- the gate: both near, one far, one away, one in a battle -----------------------------------------------------------------

function T.the_gate_opens_only_with_both_others_near()
  local w = trio()
  local a = w.a
  at(a, 1, 12, 10); at(a, 2, 14, 10)
  assert(a:_trio_gate(POS, 8) == 0, "both near: open")
  assert(#a.gate_party == 2 and #a.gate_miss == 0)
  at(a, 2, 40, 10)
  assert(a:_trio_gate(POS, 8) == 1, "one far: shut")
  assert(a.gate_miss[1] == 2 and a.gate_party[1] == 1, "the far one is missing, the near one is in the party")
  at(a, 2, 14, 10, 10)
  assert(a:_trio_gate(POS, 8) == 1, "one on another map: shut")
  at(a, 2, 14, 10)
  a.peers[2].present = false
  assert(a:_trio_gate(POS, 8) == 1, "one away: shut")
  a.peers[2].present = true
  assert(a:_trio_gate(POS, 8) == 0)
  a.in_room = false
  assert(a:_trio_gate(POS, 8) == 0, "not in a room: nothing to wait for")
end

-- The stop names the missing seat that is in another place, with the place
function T.the_together_stop_names_the_missing_seat_and_its_place()
  local strings = require("lib.strings")
  local w = trio()
  local a = w.a
  for _, env in ipairs(w.env) do F.world(env) end
  local function notice() return a:_apart_notice(POS, "note.together_on", "note.together_at") end
  at(a, 1, 12, 10); at(a, 2, 40, 10) -- C far, in the same place
  a:_trio_gate(POS, 8)
  assert(notice() == strings.get("note.together_on"), notice())
  at(a, 2, 3, 3, 18) -- C on Route 103
  a:_trio_gate(POS, 8)
  assert(notice() == strings.get("note.together_at"):format("Player 3", "Route 103"), notice())
  a.peers[2].present = false
  a:_trio_gate(POS, 8)
  assert(notice() == strings.get("note.together_on"), "an absent seat has no place")
end

-- The same through the games' frames: the stub's gate byte in A's game follows C's position and C's battle
function T.the_gate_byte_follows_the_third_player()
  local w = trio()
  local gate = function() return w.a.box:u8("GATE_CLOSED") end
  w.frames(10)
  assert(gate() == 0, "all three near: open")
  F.place_player(w.env[3], 0, 9, 40, 10, 1)
  w.frames(40)
  assert(gate() == 1 and w.b.box:u8("GATE_CLOSED") == 1, "C walked far: shut in A and B")
  assert(w.cc.box:u8("GATE_CLOSED") == 1, "and in C")
  F.place_player(w.env[3], 0, 9, 14, 10, 1)
  w.frames(40)
  assert(gate() == 0, "C came back: open")
  battle(w.env[3], true)
  w.frames(10)
  assert(gate() == 1 and w.b.box:u8("GATE_CLOSED") == 1, "C in a battle of its own: shut")
  battle(w.env[3], false)
  w.frames(10)
  assert(gate() == 0, "C out of it: open")
end

function T.a_battle_of_its_own_closes_the_gate_one_with_this_game_does_not()
  local w = trio()
  local a = w.a
  at(a, 1, 12, 10); at(a, 2, 14, 10)
  a.peers[2].bb = { with = nil } -- C fights alone (a wild battle, a trainer without a partner)
  assert(a:_trio_gate(POS, 8) == 1, "one in a battle: shut (Q28)")
  a.peers[2].bb = { with = 1 } -- C fights a pair battle with B
  assert(a:_trio_gate(POS, 8) == 1, "one in a battle with the other: shut too")
  a.peers[2].bb = { with = 0 } -- C fights with A: A is in it too
  assert(a:_trio_gate(POS, 8) == 0, "a battle with this game does not count")
  a.peers[2].bb = nil
  assert(a:_trio_gate(POS, 8) == 0, "out of the battle: open again")
end

function T.a_refused_seat_is_left_out_of_the_gate()
  local w = trio()
  local a = w.a
  at(a, 1, 12, 10); at(a, 2, 14, 10)
  a.peers[2].bad = "rom" -- another ROM: no agreement with it
  assert(a:_trio_gate(POS, 8) == 0, "the two who play together go on")
  at(a, 1, 40, 10)
  assert(a:_trio_gate(POS, 8) == 1, "and the one left still needs its partner")
end

-- Split play: those together play the story; one alone plays its own
function T.split_play_gates_on_those_together()
  local w = trio()
  local a = w.a
  at(a, 1, 12, 10); at(a, 2, 40, 10)
  assert(a:_trio_gate(POS, 8, true) == 0, "B near, C far: A and B together")
  assert(#a.gate_party == 1 and a.gate_party[1] == 1)
  at(a, 1, 40, 12)
  assert(a:_trio_gate(POS, 8, true) == 1, "alone: the real gate is shut (an individual trainer battle, no pair)")
end

function T.split_play_skips_the_gate_and_a_trainer_takes_the_nearest_partner()
  local w = trio()
  local a = w.a
  a.pair.rules = { free_mode = true }
  w.frames(30)
  assert(policy.individual and a.free and w.b.free and w.cc.free, "split play in all three")
  -- B two tiles away, C far: the game's gate stays open, the real one too (a pair trainer battle with B)
  at(a, 2, 40, 10)
  a.trio_pos = { group = 0, map = 9, x = 10, y = 10 }
  a:_trio_gate(POS, 8, true)
  assert(a:_trio_party_nearest() == 1, "the pair battle goes to B, the one together")
  at(a, 2, 11, 10)
  a:_trio_gate(POS, 8, true)
  assert(a:_trio_party_nearest() == 2, "C one tile away is the nearest")
end

-- ---- "bb": in a battle ---------------------------------------------------------------------------------------------------------

function T.bb_goes_out_on_entering_and_leaving_a_battle()
  local w = trio()
  local i = #w.relay.log + 1
  battle(w.env[2], true)
  w.frames(3)
  local to, m = last_routed(w, "bb", 1, i)
  assert(to == "0,2" and m.on == true and m.with == nil, "B entered a battle: both others hear it")
  assert(w.a.peers[1].bb and w.cc.peers[1].bb, "both keep it")
  local n = #w.relay.log
  w.frames(5)
  assert(last_routed(w, "bb", 1, n + 1) == nil, "once per change")
  battle(w.env[2], false)
  w.frames(3)
  to, m = last_routed(w, "bb", 1, n + 1)
  assert(to == "0,2" and m.on == false, "B left the battle")
  assert(w.a.peers[1].bb == nil and w.cc.peers[1].bb == nil)
end

function T.bb_names_the_partner_of_a_pair_battle()
  local w = trio()
  local b = w.b
  b.ally = 2
  b.pair.busy = function() return true end
  local i = #w.relay.log + 1
  b.env.mem.write8(A.gMain + tune.GMAIN_INBATTLE, tune.INBATTLE_BIT)
  b:_trio_bb()
  local _, m = last_routed(w, "bb", 1, i)
  assert(m and m.on == true and m.with == 2, "with = the seat of the double")
end

function T.bb_goes_again_on_every_hello_and_is_forgotten_when_the_seat_leaves()
  local w = trio()
  battle(w.env[3], true)
  w.frames(3)
  assert(w.a.peers[2].bb, "A knows C fights")
  local i = #w.relay.log + 1
  w.cc:_trio_hello(1)
  local to, m = last_routed(w, "bb", 2, i)
  assert(to == "1" and m.on == true, "the hello to one seat carries it, addressed")
  w.a:_trio_left(2, false)
  assert(w.a.peers[2].bb == nil, "a seat that left is not in a battle any more")
end

function T.the_third_player_is_told_once_that_the_others_fight()
  local w = trio()
  local told = string.format(require("lib.strings").get("note.others_fighting"), "Player 1", "Player 2")
  local function count() local n = 0 for _, t in ipairs(w.env[3].notices) do if t == told then n = n + 1 end end return n end
  w.cc.peers[0].bb, w.cc.peers[1].bb = { with = 1 }, { with = 0 }
  w.cc.bb_key = "off"
  local function tick(k) for _ = 1, k do w.cc.frame = w.cc.frame + 1; w.cc:_trio_fight_note() end end
  tick(100)
  assert(count() == 0, "not at once")
  tick(200)
  assert(count() == 1, "once: " .. count())
  w.cc.peers[0].bb = nil; tick(1)
  w.cc.peers[0].bb, w.cc.lend = { with = 1 }, { state = "out" }
  tick(300)
  assert(count() == 1, "not while this game's Pokemon fight in it")
end

function T.a_duo_sends_no_bb()
  local relay = F.relay()
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, 0, 9, 10, 10, 1, 0)
  F.game_boot(envB, 0, 9, 12, 10, 1, 1)
  envA.socket, envB.socket = relay.socket, relay.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  local sent = {}
  for _, c in ipairs({ a, b }) do
    local send = c.send
    c.send = function(self, m) sent[m.t] = true; return send(self, m) end
  end
  local function frames(n)
    for _ = 1, n do
      relay.pump(a.sock or NONE, b.sock or NONE)
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(a:host("127.0.0.1"))
  frames(1)
  assert(b:join(a.room, "127.0.0.1"))
  frames(5)
  battle(envB, true)
  frames(5)
  battle(envB, false)
  frames(5)
  assert(a.partner_present and not a.trio and not sent.bb, "a pair room's traffic stays as it was")
end

-- ---- story doors -----------------------------------------------------------------------------------------------------------

function T.a_story_door_needs_both_others_on_the_screen()
  local w = trio()
  local a = w.a
  at(a, 1, 12, 10); at(a, 2, 9, 12)
  assert(a:_trio_seen(POS) == true and #a.unseen == 0, "both on the screen")
  at(a, 2, 30, 10)
  assert(a:_trio_seen(POS) == false and a.unseen[1] == 2 and #a.unseen == 1, "C off the screen: held, C named")
  a.peers[1].present = false
  assert(a:_trio_seen(POS) == false and #a.unseen == 2, "and an absent B too")
  assert(a:_trio_wait_name("screen") == "Players 2 and 3")
  a.peers[1].present = true
  a:_trio_seen(POS)
  assert(a:_trio_wait_name("screen") == "Player 3")
end

function T.a_story_warp_toward_another_seats_map_is_never_held()
  local w = trio()
  local a = w.a
  at(a, 2, 5, 5, 1)
  assert(a:_trio_toward(POS, { g = 0, m = 1 }) == true, "toward C's map")
  assert(a:_trio_toward(POS, { g = 0, m = 2 }) == false)
  local follow = require("lib.follow")
  local leads = follow.leads
  follow.leads = function(_, g, m, tg, tm) return g == 0 and m == 2 and tg == 0 and tm == 1 end
  local ok = a:_trio_toward(POS, { g = 0, m = 2 })
  follow.leads = leads
  assert(ok == true, "toward a map with a door to C's")
end

-- ---- the invitation -------------------------------------------------------------------------------------------------------

function T.the_invitation_goes_to_the_one_missing_or_to_both()
  local w = trio()
  local a = w.a
  at(a, 1, 12, 10); at(a, 2, 40, 10)
  a.real_gate = a:_trio_gate(POS, 8)
  local o = {}
  assert(a:_trio_invite_to(o, false) == 2 and o.who == "Player 3" and o.need[2] and not o.need[1], "addressed to C")
  assert(a:_trio_invite_ok(o, 1) == false, "B's Go does not count")
  assert(a:_trio_invite_ok(o, 2) == true, "C's does")
  at(a, 1, 40, 12)
  a.real_gate = a:_trio_gate(POS, 8)
  o = {}
  assert(a:_trio_invite_to(o, false) == nil and o.who == "Players 2 and 3", "both far: to both")
  assert(a:_trio_invite_ok(o, 2) == false, "one Go: still waiting")
  assert(a:_trio_invite_ok(o, 1) == true, "both said Go")
  o = {}
  a:_trio_invite_to(o, false)
  a.peers[1].present = false
  assert(a:_trio_invite_ok(o, 2) == true, "a seat that left is not waited for")
end

-- C's network went before its answer and B's Go was enough: once C is back, only C is asked, and B's Go still counts
function T.a_seat_that_comes_back_without_its_go_is_asked()
  local w = trio()
  local a, o = w.a, {}
  assert(a:_trio_invite_to(o, true) == nil and o.need[1] and o.need[2], "both are asked")
  o.ask, a.invite_out = true, o
  assert(not a:_trio_invite_ok(o, 1), "C has not answered")
  a.peers[2].present = false
  a:_trio_seat_gone(2)
  assert(o.ok and not a:_trio_invite_lacks(o), "nobody else here")
  a.peers[2].present = true
  assert(a:_trio_invite_lacks(o), "C never said Go")
  local new = { ask = true }
  assert(a:_trio_invite_to(new, true, o.oks) == 2 and new.who == "Player 3" and not new.need[1], "only C is asked")
  assert(a:_trio_invite_ok(new, 2) and not a:_trio_invite_lacks(new), "and its Go is all it takes")
end

function T.the_invitation_reaches_only_the_seat_it_names()
  local w = trio()
  local a = w.a
  local i = #w.relay.log + 1
  a.invite_out = {}
  a.real_gate, a.gate_party, a.gate_miss = 1, { 1 }, { 2 }
  local to = a:_trio_invite_to(a.invite_out, false)
  a:send({ t = "iv", z = "x", to = to })
  assert(last_routed(w, "iv", 0, i) == "2", "the relay takes it to C alone")
end

-- ---- story follow ---------------------------------------------------------------------------------------------------------

function T.the_leader_waits_on_the_far_side_for_both()
  local w = trio()
  local a = w.a
  a.gate_party = { 1, 2 }
  local wt = { g = 0, m = 1, seats = a:_trio_lead_seats() }
  at(a, 1, 5, 5, 1); at(a, 2, 30, 10)
  assert(a:_trio_wait_done(wt) == false, "B is there, C not yet")
  at(a, 2, 6, 5, 1)
  assert(a:_trio_wait_done(wt) == true, "both arrived")
  wt = { g = 0, m = 1, seats = a:_trio_lead_seats() }
  at(a, 2, 30, 10)
  a.peers[2].present = false
  assert(a:_trio_wait_done(wt) == true and wt.seats[2] == nil, "a seat that left is not waited for")
end

function T.one_follower_that_cannot_follow_leaves_the_crossing_to_the_other()
  local w = trio()
  local a = w.a
  a.lead = { seats = { [1] = true, [2] = true } }
  a.follow = true
  a:_trio_follow_no({ why = "busy" }, 2)
  assert(a.lead and a.lead.seats[1] and not a.lead.seats[2], "B still follows")
  a:_trio_follow_no({ why = "busy" }, 1)
  assert(a.lead == nil and a.follow == nil, "nobody follows: the crossing is the leader's own")
end

-- ---- lock-step ----------------------------------------------------------------------------------------------------------

function T.lock_step_the_lower_seat_wins_and_the_go_waits_for_both()
  local w = trio()
  assert(w.b:_ls_wins(2) and not w.b:_ls_wins(0), "seat 1 beats seat 2, not the host")
  assert(w.a:_ls_wins(1) and w.a:_ls_wins(2))
  local peers = require("lib.peers")
  local o = { g8 = peers.gather(7, w.a:_trio_present()) }
  assert(not w.a:_trio_ls_ready(o, 1), "B ready, C not yet")
  assert(w.a:_trio_ls_waiting(o) == "Player 3")
  assert(w.a:_trio_ls_ready(o, 2), "both ready: go")
  o = { g8 = peers.gather(8, w.a:_trio_present()) }
  assert(w.a:_trio_ls_gone(o) == nil)
  w.a.peers[2].present = false
  assert(w.a:_trio_ls_gone(o) == 2, "C left: the request ends (Q28)")
end

-- ---- NPC sync with two guests ---------------------------------------------------------------------------------------------

function T.npc_sync_the_lowest_seat_on_the_map_drives()
  local w = trio()
  local pos = { group = 0, map = 9, x = 12, y = 10 }
  at(w.b, 0, 10, 10); at(w.b, 2, 14, 10)
  local on, host, lower = w.b:_trio_npc(pos)
  assert(on and not host and lower[0] and not lower[2], "B replays A's objects")
  at(w.b, 0, 10, 10, 1)
  on, host, lower = w.b:_trio_npc(pos)
  assert(on and host and next(lower) == nil, "A elsewhere: B drives for C")
  at(w.b, 2, 14, 10, 1)
  on = w.b:_trio_npc(pos)
  assert(not on, "alone on the map: no sync")
end

function T.npc_sync_a_guest_replays_the_union_of_the_seats_below_it()
  local S = npcs.new()
  S.g, S.m = 0, 9
  S:on_message("ns", { g = 0, m = 9, o = { { 1, 3, 3, 1 }, { 2, 4, 4, 1 } } }, false, 10, 0)
  S:on_message("ns", { g = 0, m = 9, o = { { 3, 5, 5, 1 } } }, false, 10, 1)
  assert(S.host_set[1] and S.host_set[2] and S.host_set[3], "C holds what A and B hold")
  assert(S:_owner(1) == 0 and S:_owner(3) == 1)
  S.q = {}
  S:on_message("nm", { g = 0, m = 9, o = { { 1, 3, 4, 1 } } }, false, 11, 1)
  assert(S.q[1] == nil, "B's move of A's object is not replayed (A's is)")
  S:on_message("nm", { g = 0, m = 9, o = { { 1, 3, 4, 1 } } }, false, 11, 0)
  assert(S.q[1] ~= nil, "A's move is")
  S:_keep_sets({ [1] = true })
  assert(not S.host_set[1] and S.host_set[3] and S.q[1] == nil, "A left the map: only B's set counts")
  local D = npcs.new()
  D.g, D.m = 0, 9
  D:on_message("ns", { g = 0, m = 9, o = { { 1, 3, 3, 1 } } }, false, 10)
  assert(D.host_set[1] and next(D.sets) == nil, "a duo keeps its one host set")
end

function T.npc_talks_are_numbered_per_talker()
  local w = trio()
  local S = w.cc.npcs
  local ctx = { frame = 1, box = w.cc.box, mem = w.env[3].mem, from = 0 }
  S.g, S.m = 0, 9
  S:on_talk("ne", { l = 4, g = 0, m = 9, s = 5 }, ctx)
  assert(S.ended[0][4] == 5)
  ctx.from = 1
  S:on_talk("ne", { l = 4, g = 0, m = 9, s = 2 }, ctx)
  assert(S.ended[1][4] == 2 and S.ended[0][4] == 5, "B's talk numbers do not mix with A's")
end

function T.a_refused_talk_names_who_talks_there()
  local w = trio()
  local S, told = w.cc.npcs, {}
  S.busy = { [4] = { from = 0, at = 1, s = 1 }, [5] = { from = 1, at = 1, s = 1 } }
  local objs = { [4] = { x = 5, y = 6 }, [5] = { x = 7, y = 5 } }
  local ctx = { pos = { x = 5, y = 5, dir = 1 }, refused = function(seat) told[#told + 1] = seat or "nobody" end }
  S.refused_seen = 0
  for n, dir in ipairs({ 1, 4, 2 }) do -- the first below, the second across a counter to the right, none above
    ctx.pos.dir = dir
    w.cc.box:set_u8("NPC_REFUSED_N", n)
    S:_refused(ctx, w.cc.box, objs)
  end
  assert(told[1] == 0 and told[2] == 1 and told[3] == "nobody", table.concat(told, " "))
end

-- ---- Reunite pair by pair ---------------------------------------------------------------------------------------------------

function T.reunite_runs_pair_by_pair_with_the_seat_of_the_exchange()
  local w = trio()
  for _, env in ipairs(w.env) do F.started(env) end
  local c = w.cc
  local was = policy.individual
  policy.individual = true
  local f, v = c.save:flags_raw(), c.save:vars_raw()
  local mine = reunite.digest(f, v)
  c.peers[0].rd = { h = mine, p = 10 }
  c.peers[1].rd = { h = mine ~ 1, p = 40 }
  assert(c:stories_differ(), "B's story differs: together waits")
  c.ally = 0
  assert(c:_reunite_view() == nil, "with A the stories are equal")
  local any = c:_reunite_view(true)
  assert(any and any.me == 2 and any.n[1] == 1 and any.n[2] == 3, "C is the higher of the pair A-C")
  c.ally = 1
  local r = c:_reunite_view()
  assert(r and r.me == 2 and r.n[1] == 2 and r.n[2] == 3 and r.p[1] == 40 and r.seat == 1, "the pair B-C: B is 1")
  local b = w.b
  b.peers[2].rd = { h = 7, p = 5 }
  b.ally = 2
  local rb = b:_reunite_view()
  assert(rb and rb.me == 1 and rb.n[1] == 2 and rb.n[2] == 3, "B sees the same numbers from its side")
  c.peers[1].rd = { h = mine, p = 10 }
  assert(not c:stories_differ(), "all equal: together may come back")
  policy.individual = was
end

-- Three stories made one by two reunites, then "together": each game merges the other two whole. What a giver still there keeps for each
-- player stays each player's own, and what nobody gives any more comes once, with its mark
function T.together_after_the_reunites_brings_no_mark_without_its_item()
  local COIN, EXP_SHARE, CAVE, CUT, HOUSE = 0x85, 0x8C, 0x60, 0x89, 0x2DF
  local fs = require("lib.flagsync")
  for _, reunited in ipairs({ true, false }) do
    local w = trio()
    for _, env in ipairs(w.env) do F.started(env) end
    w.a.pair.rules = { free_mode = true }
    w.frames(30)
    assert(policy.individual, "each their own story")
    F.set_flag(w.env[1], COIN); F.set_flag(w.env[2], EXP_SHARE); F.set_flag(w.env[3], HOUSE)
    F.set_flag(w.env[1], CAVE)
    if reunited then F.set_flag(w.env[1], CUT) end
    w.frames(30)
    if reunited then
      for i = 2, 3 do assert(w.c[i]:_reunite_apply(fs.hex(w.a.save:flags_raw()), fs.hex(w.a.save:vars_raw()))) end
      w.frames(60)
      for i = 1, 3 do assert(not w.c[i]:stories_differ(), "one story") end
      assert(w.a:set_rule("free_mode", false))
    else
      w.a.pair.rules.free_mode = false
      solo.set_mode(w.a.save, 0) -- a host's save without the mark (alpha 4's): merged unasked
    end
    w.frames(200)
    assert(not policy.individual, "together")
    for i = 1, 3 do w.c[i].state_due = true end -- and the merge again
    w.frames(100)
    for i = 1, 3 do
      local env = w.env[i]
      local function at_home(id, seat) assert(F.flag(env, id) == (i == seat and 1 or 0), string.format("mark %x in seat %d", id, i - 1)) end
      at_home(COIN, 1); at_home(EXP_SHARE, 2); at_home(HOUSE, 3)
      local n = 0
      for _, g in ipairs(env.gifts or {}) do if g.id == 331 then n = n + 1 end end
      assert(F.flag(env, CAVE) == 1 and n == (i == 1 and 0 or 1), string.format("seat %d has %d of the cave's TM", i - 1, n))
      assert(not w.c[i]:stories_differ(), "and one story")
    end
    policy.individual = false
  end
end

-- Two givers who do not read the mark: one player has the thing and is the furthest on or the furthest back, the other two lack it
function T.together_no_giver_stands_there_for_any_of_the_three()
  for holder = 1, 3 do
    for ahead = 1, 3 do
      local w = trio()
      for _, env in ipairs(w.env) do F.started(env) end
      w.a.pair.rules = { free_mode = true }
      w.frames(30)
      for _, id in ipairs({ 0x10D, 0x3C5, 0x14F, 0x3C3, 0x3C4 }) do F.set_flag(w.env[holder], id) end
      F.set_var(w.env[holder], 0xCB, 3)
      for _, id in ipairs({ 0x89, 0x6E, 0x7A, 0x6A, 0x6D }) do F.set_flag(w.env[ahead], id) end
      w.frames(30)
      w.a.pair.rules.free_mode = false
      solo.set_mode(w.a.save, 0) -- a host's save without the mark (alpha 4's): merged unasked
      w.frames(200)
      for i = 1, 3 do w.c[i].state_due = true end
      w.frames(100)
      for i = 1, 3 do
        local env, n = w.env[i], { [334] = 0, [286] = 0 }
        for _, g in ipairs(env.gifts or {}) do if n[g.id] then n[g.id] = n[g.id] + 1 end end
        local how = string.format("seat %d, seat %d has them, seat %d is ahead", i - 1, holder - 1, ahead - 1)
        for id, k in pairs(n) do assert(k == (i == holder and 0 or 1), how .. ": item " .. id .. " x" .. k) end
        for _, id in ipairs({ 0x10D, 0x3C5, 0x14F, 0x3C3, 0x3C4 }) do assert(F.flag(env, id) == 1, string.format("%s: %x", how, id)) end
        assert(F.var(env, 0xCB) == 3, how .. ": the fossils again")
        assert(not w.c[i]:stories_differ(), how .. ": one story")
      end
      policy.individual = false
    end
  end
end

-- ---- the double wild battle for three ---------------------------------------------------------------------------------

local WILD_PB = function(sid, wa) return { t = "pb", a = 0, b = 0, tid = 5, s = sid, w = true, wa = wa or string.rep("ab", 100),
  wb = string.rep("cd", 100), lone = false, keep_b = false } end

-- A at the origin of the screen, B and C placed by the caller, nobody in a battle
local function wild_world(bx, cx)
  local w = trio()
  w.a.trio_pos = { group = 0, map = 9, x = 10, y = 10 }
  at(w.a, 1, bx, 10); at(w.a, 2, cx, 10)
  return w
end

function T.wild_the_partner_is_the_nearest_free_seat_on_the_screen()
  local w = wild_world(12, 14)
  assert(w.a:_trio_wild_partner() == 1, "B is nearer")
  at(w.a, 1, 16, 10); at(w.a, 2, 13, 10)
  assert(w.a:_trio_wild_partner() == 2, "C is nearer now")
  at(w.a, 1, 12, 10); at(w.a, 2, 8, 10)
  assert(w.a:_trio_wild_partner() == 1, "a tie of distance goes to the lower seat")
  at(w.a, 1, 12, 12); at(w.a, 2, 9, 10)
  assert(w.a:_trio_wild_partner() == 2, "Chebyshev: B is two tiles away, C one")
end

function T.wild_a_busy_or_off_screen_seat_is_not_a_partner()
  local w = wild_world(12, 14)
  w.a.peers[1].bb = { with = 2 }
  assert(w.a:_trio_wild_partner() == 2, "B is in a battle: C")
  w.a.peers[2].bb = { }
  assert(w.a:_trio_wild_partner() == nil, "both busy: none")
  w.a.peers[1].bb, w.a.peers[2].bb = nil, nil
  at(w.a, 1, 10 + 40, 10); at(w.a, 2, 10, 10 + 30)
  assert(w.a:_trio_wild_partner() == nil, "both off the screen: none")
  at(w.a, 1, 12, 10, 4)
  assert(w.a:_trio_wild_partner() == nil, "another map: none")
  at(w.a, 2, 11, 10)
  w.a.peers[2].present = false
  assert(w.a:_trio_wild_partner() == nil, "a seat that left is not one")
end

function T.wild_the_story_gate_does_not_decide_it()
  local w = wild_world(30, 30) -- far for the story gate, still on the GBA screen? no: 20 tiles is off it
  assert(w.a:_trio_wild_partner() == nil)
  at(w.a, 1, 17, 10) -- 7 tiles: past the gate's reach, on the screen
  w.a.real_gate = 1
  w.frames(2)
  assert(w.a:_trio_wild_partner() == 1, "on the screen is enough")
end

function T.wild_the_encounter_asks_the_nearest_and_addresses_it()
  local w = wild_world(14, 12)
  local a = w.a
  w.frames(3)
  at(a, 1, 14, 10); at(a, 2, 12, 10)
  a.trio_pos = { group = 0, map = 9, x = 10, y = 10 }
  local i = #w.relay.log + 1
  a.box:set_u8("WB_REQ", 1)
  a:_on_wild_battle()
  local to, m = last_routed(w, "pb", 0, i)
  assert(to == "2" and m.w == true and m.init == true, "the request goes to C alone, the nearest")
  assert(a.pb_request and a.pb_request.wild and a.ally == 2)
  assert(a.pb_fallback == nil or a.pb_fallback == false)
end

function T.wild_no_partner_is_the_original_one_on_one()
  local w = wild_world(14, 12)
  local a = w.a
  a.peers[1].bb, a.peers[2].bb = { }, { }
  a:_on_wild_battle()
  assert(a.pb_fallback == "wild" and a.pb_request == nil, "both busy: the 1v1")
end

function T.wild_a_pinned_ally_that_is_not_the_pick_is_a_one_on_one()
  local w = wild_world(12, 14)
  local a = w.a
  a.ally = 2
  a.trade.s = 77 -- a trade under way with C pins the ally
  a:_on_wild_battle()
  assert(a.pb_fallback == "wild" and a.pb_request == nil, "the pick is B, the pinned ally C: not a double")
end

function T.wild_enabled_follows_the_pick()
  local w = wild_world(12, 14)
  w.frames(3)
  at(w.a, 1, 12, 10); at(w.a, 2, 14, 10)
  w.frames(2)
  assert(w.a.box:u8("WB_ENABLED") == 1, "a near free seat: wild doubles on")
  at(w.a, 1, 60, 10); at(w.a, 2, 60, 60)
  w.frames(2)
  assert(w.a.box:u8("WB_ENABLED") == 0, "none on the screen: off")
end

function T.wild_the_lower_seat_of_the_pair_is_link_id_0()
  local w = trio()
  local seen = {}
  for k, c in ipairs({ w.a, w.b, w.cc }) do
    c.pair.begin = function(_, o) seen[k] = o.id end
  end
  w.b:_pair_begin({ role = 1, a = 0, b = 0, wild = true, sid = 1 }, 5, 2) -- B with C
  w.cc:_pair_begin({ role = 0, a = 0, b = 0, wild = true, sid = 1 }, 5, 1) -- C with B
  w.cc:_pair_begin({ role = 0, a = 0, b = 0, wild = true, sid = 2 }, 5, 0)
  assert(seen[2] == 0, "B is the lower of B and C")
  assert(seen[3] == 1, "the last pair C with A: C is id 1")
end

function T.wild_crossing_is_pair_by_pair_and_the_lower_seat_wins()
  local w = trio()
  local sent = { {}, {}, {} }
  for k, c in ipairs({ w.a, w.b, w.cc }) do
    c.send = function(_, m) table.insert(sent[k], m); return true end
    c.pair.begin = function() end
  end
  -- B and C found a wild Pokémon at once and each asks the other
  w.b.ally, w.cc.ally = 2, 1
  w.b.pb_request = { a = 0, b = 0, role = 1, tries = 0, wild = true, wa = "x", wb = "y", sid = 11 }
  w.cc.pb_request = { a = 0, b = 0, role = 1, tries = 0, wild = true, wa = "x", wb = "y", sid = 22 }
  w.b:_on_pair_request(WILD_PB(22), 2)
  assert(sent[2][1].t == "pb_no" and sent[2][1].why == "crossed", "the lower seat (B) rejects the higher one's")
  w.cc:_on_pair_request(WILD_PB(11), 1)
  assert(sent[3][1].t == "pb_ok" and sent[3][1].s == 11 and w.cc.pb_request == nil, "the higher seat (C) accepts the lower one's")
  -- a request from a seat this one did not ask is no crossing: it is busy with its own
  sent[2] = {}
  w.b.pb_request = { a = 0, b = 0, role = 1, tries = 0, wild = true, wa = "x", wb = "y", sid = 33 }
  w.b.ally = 0
  w.b:_on_pair_request(WILD_PB(44), 2)
  assert(sent[2][1].t == "pb_no" and sent[2][1].why == "busy", "asked A, not C: C's request is busy, not crossed")
end

function T.wild_a_busy_partner_answers_busy_and_the_retries_end_in_the_one_on_one()
  local w = trio()
  local a = w.a
  a.send = function() return true end
  a.pb_request = { a = 0, b = 0, role = 1, tries = 0, wild = true, wa = "x", wb = "y", sid = 5 }
  for _ = 1, w.a.WB_RETRIES or 3 do a:_handle({ t = "pb_no", why = "busy", s = 5, from = 1 }) end
  a:_handle({ t = "pb_no", why = "busy", s = 5, from = 1 })
  assert(a.pb_request == nil and a.pb_fallback == "wild", "after the retries: the original battle")
end

function T.wild_the_third_player_waits_while_two_fight()
  local w = trio()
  at(w.cc, 0, 12, 10); at(w.cc, 1, 14, 10)
  local pos = { group = 0, map = 9, x = 13, y = 10 }
  assert(w.cc:_trio_gate(pos, 8) == 0, "the gate is open for C")
  w.a.pair.busy = function() return true end
  w.a.ally = 1
  w.b.pair.busy = function() return true end
  w.b.ally = 0
  battle(w.env[1], true); battle(w.env[2], true)
  w.frames(4)
  assert(w.cc.peers[0].bb and w.cc.peers[0].bb.with == 1 and w.cc.peers[1].bb.with == 0, "C hears the double of A and B")
  assert(w.cc:_trio_gate(pos, 8) == 1, "the story gate closes while they fight")
  assert(w.cc:_trio_wild_partner() == nil, "and C's own encounter would be a 1v1 (nobody free)")
  battle(w.env[1], false); battle(w.env[2], false)
  w.a.pair.busy, w.b.pair.busy = nil, nil
  w.frames(4)
  assert(w.cc:_trio_gate(pos, 8) == 0, "it opens again")
end

-- ---- the status feed ---------------------------------------------------------------------------------------------------

function T.status_a_trio_room_card_has_the_three_seats()
  local w = wild_world(12, 14)
  w.frames(3)
  local v = w.a:trio_view()
  assert(v and v.you == 0 and #v.seats == 3 and v.split == false and v.hold == -1 and v.choosing == nil) -- no battle waits for anyone
  assert(v.seats[1].state == "here" and v.seats[2].state == "here" and v.seats[3].state == "here")
  assert(v.seats[1].bb == false and v.seats[2].bb == false)
  battle(w.env[2], true)
  w.frames(4)
  v = w.a:trio_view()
  assert(v.seats[2].bb == true and v.seats[2].with == nil, "B is in a battle")
  w.a.peers[2].present = false
  assert(w.a:trio_view().seats[3].state == "empty", "a seat that left is empty")
  battle(w.env[1], true)
  w.a.pair.busy = function() return true end
  w.a.ally = 1
  w.frames(3)
  v = w.a:trio_view()
  assert(v.seats[1].bb == true and v.seats[1].with == 1, "this seat's own battle and its partner")
end

function T.status_a_fighter_sends_the_battle_block()
  local w = wild_world(12, 14)
  w.frames(3)
  assert(w.a:battle_view() == nil, "no battle, no block")
  local m = w.env[1].mem
  m.write8(A.gMain + tune.GMAIN_INBATTLE, tune.INBATTLE_BIT)
  w.frames(2)
  local b = w.a:battle_view()
  assert(b and b.on == true and b.fight == true and b.seat == 0 and b.watch == nil)
  assert(type(b.fighter) == "table" and type(b.foe) == "table" and b.fighter.hp and b.foe.max and b.fighter.name and b.foe.name)
  w.a.pair.state, w.a.pair.o = "battle", { id = 1, sid = 1 } -- it joined another's: battler 2 is its own
  local P = require("data.symbols").const.MULTI_PARTY_SIZE
  m.write16(A.gBattlerPartyIndexes + 4, P); m.write8(A.gBattlerPositions + 2, 2)
  local at = A.gPlayerParty + P * 100
  m.write8(at + 0x13, 2); m.write16(at + 0x56, 14); m.write16(at + 0x58, 30)
  b = w.a:battle_view()
  w.a.pair.state = nil
  assert(b.fighter.hp == 14 and b.fighter.max == 30, "the joined fighter's own, from the party")
end

function T.status_a_duo_has_neither_block()
  local relay = F.relay()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.socket = relay.socket
  local c = Coop.new(env)
  assert(c:host("127.0.0.1"))
  assert(c:trio_view() == nil and c:battle_view() == nil, "a pair room's status stays as it was")
end

-- ---- one speed while the players see each other: the lowest of those in view ------------------------------------------------

function T.a_trio_runs_at_the_lowest_speed_in_view()
  local w = trio()
  local function fm(c) local v = c:x_view(); return v and v.fm end
  w.a:set_extras({ ff = 4 }); w.b:set_extras({ ff = 3 }); w.cc:set_extras({ ff = 2 })
  w.frames(30)
  assert(fm(w.a) == 2 and fm(w.b) == 2 and fm(w.cc) == nil, "the lowest of the three: " .. tostring(fm(w.a)))
  F.game_boot(w.env[3], 0, 9, 40, 10, 1, 0) -- the third walks far away
  w.env[3].mem.write8(A.sGlobalScriptContextStatus, 2)
  w.frames(Coop.FF_SIGHT_CALM + 30)
  assert(fm(w.a) == 3 and fm(w.b) == nil, "the two still together: " .. tostring(fm(w.a)))
  w.b:leave()
  w.frames(30)
  assert(fm(w.a) == nil, "alone in view: its own choice")
end

return T
