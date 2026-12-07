-- SPDX-License-Identifier: GPL-3.0-or-later

-- The pure rules of the three-player starter (pick order, the left-over ball, the fourth's sites and list).
local story = require("lib.story")
local F = require("test.fake")
local Coop = require("lib.coop")
local rnd = require("lib.randomizer")
local runrec = require("lib.runrec")
local mailbox = require("lib.mailbox")
local syms = require("data.symbols")
local A = syms.addr
local T = {}

local function eq(a, b, m) assert(a == b, (m or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

function T.pick_order_host_first()
  eq(story.trio_waits({}, 1), true, "seat 1 waits for the host")
  eq(story.trio_waits({ [0] = 0 }, 1), false, "seat 1 free once seat 0 holds")
  eq(story.trio_waits({ [0] = 0 }, 2), true, "seat 2 waits for seat 1")
  eq(story.trio_waits({ [0] = 0, [1] = 1 }, 2), false, "seat 2 free once both hold")
  eq(story.trio_waits({}, 0), false, "host never waits")
end

function T.leftover_is_the_third_ball()
  eq(story.trio_leftover({ [0] = 0 }), nil, "not yet")
  eq(story.trio_leftover({ [0] = 0, [1] = 1 }), 2, "third ball")
  eq(story.trio_leftover({ [0] = 2, [1] = 0 }), 1, "third ball")
end

function T.seat2_only_gets_the_leftover()
  local claims = { [0] = 0, [1] = 1 }
  local taken = story.trio_pick_box(claims, 2, false, nil, true)
  eq(taken, 3, "balls 0 and 1 shown as taken")
  local _, refuse = story.trio_pick_box(claims, 2, false, { yes = true, sel = 0 }, true)
  eq(refuse, 2, "another ball refused")
end

function T.fourth_lists_by_family()
  eq(#story.fourth_set({ id = "rr41", hack = true }), 3)
  eq(story.fourth_set({ id = "otherhack", hack = true, gameCode = "BPR" }), nil, "other games get none")
  eq(story.fourth_set({ gameCode = "BPRE" })[2].id, 133)
  eq(story.fourth_set({ gameCode = "BPEE" })[1].id, 392, "Emerald internal id")
  eq(story.fourth_set({ gameCode = "BPEE", engine = "expansion" })[1].id, 280, "national id")
end

function T.fourth_default_is_the_first_row()
  -- RR-trio: Radical Red keeps the FireRed species but leads with Eevee
  local rr = story.fourth_set({ id = "rr41", hack = true })
  eq(rr[1].name, "eevee", "Radical Red: Eevee first, the default row")
  eq(rr[1].id, 133); eq(rr[2].id, 25); eq(rr[3].id, 56)
  eq(story.fourth_set({ gameCode = "BPRE" })[1].name, "pikachu")
  eq(story.fourth_set({ gameCode = "BPGE" })[1].name, "pikachu")
  eq(story.fourth_set({ gameCode = "BPEE" })[1].name, "ralts")
  eq(story.fourth_set({ gameCode = "BPEE", engine = "expansion" })[1].name, "ralts")
end

function T.fourth_sites_per_family()
  eq(#story.fourth_sites(3, { 1, 2, 3 }, 3), 1, "Emerald: one site")
  local fr = story.fourth_sites(6, { 1, 2, 3, 1, 2, 3 }, 2)
  eq(#fr, 1, "FireRed: only the player's entry"); eq(fr[1], 2)
  local nine = story.fourth_sites(9, { 1, 1, 1, 2, 2, 2, 3, 3, 3 }, 1)
  eq(#nine, 2, "nine entries: pick and name, never the rival's"); eq(nine[1], 1); eq(nine[2], 3)
  local rr = story.fourth_sites(6 * 9, (function() local s = {} for i = 1, 54 do s[i] = (i - 1) // 18 + 1 end return s end)(), 1)
  eq(#rr, 18, "rr41: every entry of the slot")
end

function T.settle_and_line_for_three()
  -- Emerald: the rival takes the ball seats 0 and 1 left, in all three games (seat 2's own pick is that same ball)
  eq(story.trio_settle({ p = 0 }, { [1] = { p = 1 } }, 0), 2, "seat 0 with seat 1 known")
  eq(story.trio_settle({ p = 2 }, { [0] = { p = 0 }, [1] = { p = 1 } }, 2), 2, "seat 2: the ball it took")
  eq(story.trio_settle({ p = 2 }, { [0] = { p = 0 } }, 2), nil, "seat 1 unknown: not yet")
  eq(story.trio_settle({ p = 1 }, { [0] = { r = 2 } }, 1), 2, "a settled seat wins")
  eq(story.trio_settle({ r = 2 }, { [0] = { p = 0 } }, 1), nil, "settled already")
  -- FireRed: the line gives the rival third(b0, b1); seat 2's own ball is that one
  eq(story.ball_of_line(story.trio_line(0, 0, { [1] = 1 }, nil)), 2, "seat 0")
  eq(story.ball_of_line(story.trio_line(2, 2, { [0] = 0, [1] = 1 }, nil)), 2, "seat 2")
  eq(story.ball_of_line(story.trio_line(2, 2, {}, 2)), 2, "seat 2 takes a line on its own ball")
  eq(story.ball_of_line(story.trio_line(1, 1, { [0] = 0 }, 1)), 2, "seat 1 drops a line on its own ball")
  -- the gate: seat 1 after seat 0's starter, seat 2 after both
  eq(story.trio_gate_open(1, {}), false); eq(story.trio_gate_open(1, { [0] = { p = 0 } }), true)
  eq(story.trio_gate_open(2, { [0] = { p = 0 } }), false); eq(story.trio_gate_open(2, { [0] = { p = 0 }, [1] = { p = 1 } }), true)
end

-- ---- the wiring in coop.lua, three clients on one relay --------------------------------------------------------------------

local NONE = { poll = function() end }
local function trio()
  local relay = F.trio_relay()
  local w = { relay = relay, env = {}, c = {} }
  for i = 1, 3 do
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 8 + 2 * i, 10, 1, 0)
    env.socket, env.tr_auto = relay.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_var(env, Coop.SAVE_VAR, 0)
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

local function routed(w, t, from, i)
  local to
  for k = i or 1, #w.relay.log do
    local e = w.relay.log[k]
    if e.msg.t == t and e.from == from then table.sort(e.to); to = table.concat(e.to, ",") end
  end
  return to
end

function T.trio_claims_go_to_the_host_and_its_table_to_both()
  local w = trio()
  local i = #w.relay.log + 1
  local pb = {}
  w.b:_claim(pb, 1)
  w.frames(3)
  eq(routed(w, "sk", 1, i), "0", "seat 1's request goes to the host alone")
  eq(routed(w, "sk", 0, i), "1,2", "the host's table goes to both")
  eq(w.a.claims[1], 1, "host table"); eq(w.b.claims[1], 1, "seat 1 granted"); eq(w.cc.claims[1], 1, "seat 2 sees it")
  -- seat 2 asks for ball 0 before the host holds one: refused (only the left-over can be its)
  local pc = {}
  w.cc:_claim(pc, 0)
  w.frames(3)
  eq(w.a.claims[2], nil, "seat 2 refused while the left-over is unknown")
  -- seat 1's YES on a free ball waits for the host's (host first)
  local _, refuse = w.b:_pick_box(nil, 1, { sel = 1, yes = true })
  eq(refuse, 1, "seat 1 waits for seat 0")
  local pa = {}
  w.a:_claim(pa, 1)
  eq(w.a.claims[0], nil, "the host cannot take seat 1's ball")
  w.a:_claim(pa, 0)
  w.frames(3)
  eq(w.a.claims[0], 0, "host takes ball 0")
  _, refuse = w.b:_pick_box(nil, 1, { sel = 1, yes = true })
  eq(refuse, 0, "seat 1 goes through once the host holds")
  eq(w.cc:_trio_leftover(), 2, "seat 2 knows the left-over")
  local taken
  taken, refuse = w.cc:_pick_box(nil, 0, { sel = 0, yes = true })
  eq(taken, 3, "seat 2: balls 0 and 1 shown taken"); eq(refuse, 2, "seat 2's YES on ball 0 refused")
  w.cc:_claim(pc, 2)
  w.frames(4)
  eq(w.a.claims[2], 2, "seat 2 granted the left-over"); eq(w.cc.claims[2], 2)
  _, refuse = w.cc:_pick_box(nil, 2, { sel = 2, yes = true })
  eq(refuse, 0, "seat 2 takes it")
  -- a duo's table shape never reaches a trio's guest: the old { h, g } message changes nothing
  w.cc:_on_claim({ t = "sk", from = 0, h = 1, g = 0 })
  eq(w.cc.claims[2], 2, "an { h, g } table is ignored in a trio")
end

function T.trio_sc_is_kept_per_seat()
  local w = trio()
  w.cc:_handle({ t = "sc", from = 0, p = 0 })
  w.cc:_handle({ t = "sc", from = 1, p = 1 })
  eq(w.cc.peers[0].sc.p, 0); eq(w.cc.peers[1].sc.p, 1)
  eq(w.cc.peer_sc, nil, "no shared record in a trio")
  eq(w.cc:_trio_leftover(), 2, "the starters seats 0 and 1 have give the left-over without claims")
end

-- seat 2's card (the game's multichoice: tr_auto answers the first row) and the fourth in its own ROM copy (Emerald's sStarterMon)
function T.fourth_card_and_write_on_seat_2()
  local w = trio()
  local c, m = w.cc, w.env[3].mem
  for _, x in ipairs(w.c) do x.fourth_set = story.FOURTH.emerald end
  local s0 = { m.read16(rnd.STARTERS), m.read16(rnd.STARTERS + 2), m.read16(rnd.STARTERS + 4) }
  local before = runrec.digest_of(c.save, c:_rules())
  w.frames(20)
  eq(c.fourth and c.fourth.pick, 1, "the card was shown and answered (first row)")
  eq(c.fourth.species, nil, "nothing written before the left-over is known")
  -- the flag sync brings FLAG_SYS_POKEMON_GET from the first partner with a starter while this player still chooses (measured,
  -- on Emerald): only this game's own party ends the write
  F.set_flag(w.env[3], syms.const.FLAG_SYS_POKEMON_GET)
  c:_handle({ t = "sc", from = 0, p = 0 })
  c:_handle({ t = "sc", from = 1, p = 2 })
  w.frames(2)
  eq(m.read16(rnd.STARTERS + 2), story.FOURTH.emerald[1].id, "ball 1 (the left-over) gives the fourth in seat 2's game")
  eq(m.read16(rnd.STARTERS), s0[1], "the others untouched"); eq(m.read16(rnd.STARTERS + 4), s0[3])
  eq(w.env[1].mem.read16(rnd.STARTERS + 2), s0[2], "seat 0's game keeps its own")
  eq(w.a.fourth, nil, "seats 0 and 1 never have one"); eq(w.b.fourth, nil)
  eq(runrec.digest_of(c.save, c:_rules()), before, "the run digest reads the run's rules, not the ROM copy")
  -- the gift hook: the fourth is this player's own pick, never delivered
  m.write8(A.gPlayerPartyCount, 1)
  w.frames(2)
  eq(m.read16(rnd.STARTERS + 2), s0[2], "given: the site holds its own species again")
  eq(c.fourth.species, story.FOURTH.emerald[1].id, "kept for the gift rule")
  local i = #w.relay.log + 1
  F.gift_note(w.env[3], mailbox.GIFT.MON, c.fourth.species, 0, 5, 0)
  F.gift_note(w.env[3], mailbox.GIFT.MON, 1, 0, 5, 0) -- a control: another species is delivered as before
  w.frames(4)
  local gf = {}
  for k = i, #w.relay.log do local e = w.relay.log[k]; if e.msg.t == "gf" and e.from == 2 then gf[#gf + 1] = e.msg.i end end
  eq(#gf, 1, "one delivery"); eq(gf[1], 1, "the fourth is never delivered to the others")
end

-- a game loaded already past its starter (the flag set when first seen, even with no party: a bench state) never shows the card
function T.fourth_never_on_a_save_past_its_starter()
  local w = trio()
  local c, m = w.cc, w.env[3].mem
  c.fourth_set = story.FOURTH.emerald
  local s0 = m.read16(rnd.STARTERS + 2)
  F.set_flag(w.env[3], syms.const.FLAG_SYS_POKEMON_GET)
  c.life = "another load"
  w.frames(20)
  assert(c.fourth and c.fourth.past and c.fourth.pick == nil and c.fourth.card == nil, "no card")
  c:_handle({ t = "sc", from = 0, p = 0 })
  c:_handle({ t = "sc", from = 1, p = 2 })
  w.frames(2)
  eq(m.read16(rnd.STARTERS + 2), s0, "nothing written")
end

function T.fourth_never_in_a_duo_or_on_other_seats()
  local w = trio()
  w.a.fourth_set, w.b.fourth_set = story.FOURTH.frlg, story.FOURTH.frlg
  w.frames(10)
  eq(w.a.fourth, nil); eq(w.b.fourth, nil)
end

-- the scene barrier's presses and ends carry the seat that sent them (a duo takes them as before, without one)
function T.trio_scene_rounds_carry_the_seat()
  local w = trio()
  w.b:send({ t = "tb", k = "box", r = 1, n = 0 })
  w.frames(2)
  for _, c in ipairs({ w.a, w.cc }) do
    local p = c.screen.pp.box
    assert(p and p[0] and p[0].by and p[0].by[1] and p[0].by[1].r == 1, "seat " .. c.seat .. " keeps seat 1's press as seat 1's")
  end
  w.cc:send({ t = "te" })
  w.frames(2)
  assert(w.a.screen.seat_end and w.a.screen.seat_end[2] and not w.a.screen.peer_end, "seat 2's end is seat 2's, not everyone's")
end

-- a per-player step for three waits for every seat present; a seat that dropped is no longer present, so the others go on
function T.step_release_for_three_and_a_drop()
  local got = { [1] = { [7] = 2 }, [2] = { [7] = 1 } }
  eq(story.step_release_seats(7, 2, { 1, 2 }, got, nil, 300), false, "seat 2 is still on step 1")
  got[2][7] = 2
  eq(story.step_release_seats(7, 2, { 1, 2 }, got, nil, 300), true, "both finished step 2")
  got[2][7] = 1
  eq(story.step_release_seats(7, 2, { 1 }, got, nil, 300), true, "seat 2 dropped: seat 1 alone is waited for")
  eq(story.step_release_seats(7, 2, {}, got, 10, 300), false, "nobody left: the duo's grace")
  eq(story.step_release_seats(7, 2, {}, got, 300, 300), true, "and after it")
end

return T
