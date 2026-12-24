-- SPDX-License-Identifier: GPL-3.0-or-later

-- The reserve replaces a beaten fighter. The pool rule's mirror (lib/reserve.lua, the
-- same rule as patches/coop.c trio_pool and pool_has_no_mons), the claim mirrored to the slave (`rf`), the requests to the
-- reserve (`bc`) and its answers (`bk`) through the mailbox reserve_ctrl reads, the stuck exemption, and the wait for a reserve
-- that drops (`bw` "away", the rejoin, the quit, "Go on without them").
local F = require("test.fake")
local Coop = require("lib.coop")
local pair = require("lib.pair")
local mailbox = require("lib.mailbox")
local reserve = require("lib.reserve")
local stub = require("data.stub")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}

local NONE = { poll = function() end }
local VICTOR = 299
local NOP = 0x2B -- CONTROLLER_TERMINATOR_NOP: what PlayerBufferExecCompleted leaves in buffer A in a link battle

-- ---- the pool rule (lib/reserve.lua, the stub's mirror) ----------------------------------------------------------------------

local function alive_set(dead)
  local d = {}
  for _, i in ipairs(dead) do d[i] = true end
  return function(i) return not d[i] end
end

function T.the_pools_before_and_after_the_claim()
  assert(table.concat(reserve.pool(true, 0, 0), ",") == "0,1" and table.concat(reserve.pool(true, 0, 2), ",") == "3,4",
    "before the claim each fighter has its own two, nobody the reserve's")
  assert(table.concat(reserve.pool(true, 1, 0), ",") == "2,5" and table.concat(reserve.pool(true, 1, 2), ",") == "3,4")
  assert(table.concat(reserve.pool(true, 3, 2), ",") == "2,5" and table.concat(reserve.pool(true, 3, 0), ",") == "0,1")
  assert(#reserve.pool(false, 0, 0) == 6 and #reserve.pool(false, 3, 2) == 6, "off (a duo, a wild double): the six")
  assert(not reserve.in_pool(true, 0, 0, 2) and not reserve.in_pool(true, 0, 2, 5), "the reserve's slots belong to nobody")
end

function T.fighter_one_beaten_first()
  local alive = alive_set({ 0, 1 })
  assert(reserve.claim(alive, 0, { [0] = true }) == 1, "battler 0's two are down: it claims")
  assert(reserve.claim(alive_set({ 0 }), 0, { [0] = true }) == 0, "one of its own still stands: no claim")
end

function T.fighter_two_beaten_first()
  assert(reserve.claim(alive_set({ 3, 4 }), 0, { [2] = true }) == 3, "battler 2's two are down: it claims")
  assert(reserve.claim(alive_set({ 3, 4 }), 0, { [0] = true }) == 0, "battler 0 fainted with one left: nothing")
end

function T.a_double_ko_goes_to_fighter_one()
  assert(reserve.claim(alive_set({ 0, 1, 3, 4 }), 0, { [0] = true, [2] = true }) == 1, "Q30: battler 0, asked first")
end

function T.the_second_beaten_after_the_claim_counts_nothing()
  local alive = alive_set({ 0, 1, 3, 4 })
  assert(reserve.claim(alive, 1, { [2] = true }) == 1, "the claim stands: the second fighter claims nothing")
  assert(not reserve.has_any(alive, true, 1, 2), "battler 2 has no one: the native absent flag follows")
  assert(reserve.has_any(alive, true, 1, 0), "the reserve fights on alone")
  assert(not reserve.has_any(alive_set({ 0, 1, 2, 3, 4, 5 }), true, 1, 0), "all six down: the side lost")
end

function T.a_choice_is_checked()
  local ctx = { moves = { { id = 33, pp = 10 }, { id = 45, pp = 0 }, { id = 0, pp = 0 }, { id = 0, pp = 0 } },
    field = { [0] = true, [2] = true }, foes = { [3] = true }, pool = { 2, 5 }, alive = alive_set({ 4 }) }
  local v, nx = reserve.check("action", { a = "move", m = 0 }, ctx)
  assert(v == reserve.ACTION_MOVE and nx.kind == "move" and nx.v == 0 | 3 << 8, "a move, its target the foe standing")
  assert(reserve.check("move", { m = 0, tg = 1 }, ctx) == 0 | 1 << 8, "a target chosen")
  assert(reserve.check("move", { m = 1 }, ctx) == nil, "no PP")
  assert(reserve.check("move", { m = 2 }, ctx) == nil and reserve.check("move", { m = 0, tg = 4 }, ctx) == nil)
  v, nx = reserve.check("action", { a = "switch", p = 5 }, ctx)
  assert(v == reserve.ACTION_SWITCH and nx.kind == "mon" and nx.v == 5, "a switch to the reserve's other")
  assert(reserve.check("mon", { p = 2 }, ctx) == nil, "the one on the field")
  assert(reserve.check("mon", { p = 3 }, ctx) == nil, "the other fighter's")
  assert(reserve.check("mon", { p = 5 }, ctx) == 5)
  ctx.alive = alive_set({ 5 })
  assert(reserve.check("mon", { p = 5 }, ctx) == nil, "fainted")
  ctx.cant = true
  assert(reserve.check("action", { a = "switch" }, ctx) == nil, "trapped: no switch")
  assert(reserve.check("action", { a = "run" }, ctx) == nil and reserve.check("action", nil, ctx) == nil)
  ctx.moves[1].pp = 0
  v, nx = reserve.check("action", { a = "move", m = 1 }, ctx)
  assert(v == reserve.ACTION_MOVE and nx == nil, "no PP left at all: Struggle, no move asked")
end

-- ---- three games ----------------------------------------------------------------------------------------------------------------

local ORD = { "GAEM", "GAME", "GEAM", "GEMA", "GMAE", "GMEA", "AGEM", "AGME", "AEGM", "AEMG", "AMGE", "AMEG",
  "EGAM", "EGMA", "EAGM", "EAMG", "EMGA", "EMAG", "MGAE", "MGEA", "MAGE", "MAEG", "MEGA", "MEAG" }
local function mon(pid, otid, species, level, hp, moves)
  local key = pid ~ otid
  local sec = {}
  for i = 0, 11 do sec[i] = 0 end
  local g = ORD[pid % 24 + 1]:find("G") - 1
  sec[g * 3], sec[g * 3 + 1] = species, 300
  local a = ORD[pid % 24 + 1]:find("A") - 1 -- the attacks: four move ids (u16), then their PP (one byte each)
  local mv = moves or {}
  local function id(k) return mv[k] and mv[k][1] or 0 end
  local function pp(k) return mv[k] and mv[k][2] or 0 end
  sec[a * 3], sec[a * 3 + 1] = id(1) | id(2) << 16, id(3) | id(4) << 16
  sec[a * 3 + 2] = pp(1) | pp(2) << 8 | pp(3) << 16 | pp(4) << 24
  local words = {}
  for i = 0, 11 do words[#words + 1] = string.pack("<I4", sec[i] ~ key) end
  local head = string.pack("<I4I4", pid, otid) .. string.rep("\255", 11) .. "\2" .. string.rep("\0", 12)
  local tail = string.rep("\0", 4) .. string.char(level or 10) .. "\0" .. string.pack("<I2I2", hp or 10, 30) .. string.rep("\0", 10)
  return head .. table.concat(words) .. tail
end
local function set_party(env, list)
  local m = env.mem
  for i, b in ipairs(list) do for k = 1, 100 do m.write8(A.gPlayerParty + (i - 1) * 100 + k - 1, b:byte(k)) end end
  m.write8(A.gPlayerPartyCount, #list)
end
local CARL = "\xBD\xBB\xCC\xC6\xFF\0\0\0" -- "CARL" in the game's charset, as SaveBlock2 keeps it

-- A (seat 0, the master) and B (seat 1, the slave) fight Victor; C (seat 2) is the reserve. In battle.
local function battle()
  local relay = F.trio_relay()
  local w = { relay = relay, env = {}, c = {}, off = {} }
  local spots = { { 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 }, { 0, 9, 14, 10, 1, 0 } }
  for i = 1, 3 do
    local env = F.rom_env()
    F.game_boot(env, table.unpack(spots[i]))
    env.socket, env.tr_auto = relay.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_var(env, Coop.SAVE_VAR, 0)
    env.events = {}
    env.event = function(e) env.events[#env.events + 1] = e end
    w.env[i] = env
    w.c[i] = Coop.new(env)
  end
  function w.frames(k)
    for _ = 1, k do
      for i = 1, 3 do if not w.off[i] then relay.pump(w.c[i].sock or NONE) end end
      for i = 1, 3 do if not w.off[i] then w.c[i]:on_frame(); F.stub_frame(w.env[i]) end end
    end
  end
  function w.join(i, seat)
    local c = w.c[i]
    assert(c:connect("127.0.0.1"))
    c.joining = { addr = "127.0.0.1", room = w.c[1].room }
    c:install()
    c:send({ t = "join", room = w.c[1].room, seat = seat })
  end
  assert(w.c[1]:host("127.0.0.1", nil, 3))
  w.frames(1)
  for i = 2, 3 do w.join(i, i - 1); w.frames(3) end
  w.frames(40)
  set_party(w.env[1], { mon(1, 1, 277), mon(2, 1, 280) })
  set_party(w.env[2], { mon(11, 5, 283), mon(12, 5, 286) })
  set_party(w.env[3], { mon(21, 9, 252), mon(22, 9, 255), mon(23, 9, 258) })
  local sb2 = w.env[3].mem.read32(A.gSaveBlock2Ptr)
  for i = 1, 8 do w.env[3].mem.write8(sb2 + i - 1, CARL:byte(i)) end
  w.frames(5)
  local m = w.env[1].mem
  m.write16(A.gTrainerBattleOpponent_A, VICTOR); m.write16(A.gTrainerBattleOpponent_B, 0)
  m.write32(A.gBattleTypeFlags, K.BT_TRAINER); m.write16(A.sTrainerBattleMode, K.TB_SINGLE)
  w.c[1].box:set_u8("PB_REQ", 1)
  w.frames(8)
  for i = 1, 3 do w.c[i]:pick_join(); w.frames(3) end
  w.frames(30)
  -- the link's party exchange: the same six in both games, the first fighter's three (its two and the reserve's first) in slots
  -- 0-2, the second's in 3-5 (both games number the battlers' slots alike, gBattlerPartyIndexes)
  local three = {}
  for i = 1, 2 do three[i] = w.env[i].mem.readRange(A.gPlayerParty, 3 * pair.MON_BYTES) end
  local six = three[1] .. three[2]
  for i = 1, 2 do for k = 1, #six do w.env[i].mem.write8(A.gPlayerParty + k - 1, six:byte(k)) end end
  for i = 1, 2 do w.env[i].mem.write32(A.gMain + 4, A.BattleMainCB2 | 1) end -- the battle runs
  w.frames(10)
  for i = 1, 2 do assert(w.c[i].pair.state == "battle", "fighter " .. i .. " in battle: " .. tostring(w.c[i].pair.state)) end
  assert(w.c[3].lend and w.c[3].lend.state == "out", "C lent its two")
  return w
end

local function sent(w, t, from)
  local n = 0
  for _, e in ipairs(w.relay.log) do if e.msg.t == t and (from == nil or e.from == from) then n = n + 1 end end
  return n
end
local function last_event(env, code)
  for i = #env.events, 1, -1 do if env.events[i].code == code then return env.events[i] end end
end

-- The beaten fighter's game: battler b's controller parked on reserve_ctrl and a command in its buffer A
local function command(w, i, b, cmd, case)
  local m = w.env[i].mem
  m.write32(A.gBattlerControllerFuncs + b * 4, stub.base + 0x101) -- inside the stub: reserve_ctrl, as turn_controllers parks it
  m.write8(A.gBattleBufferA + b * 0x200, cmd)
  m.write8(A.gBattleBufferA + b * 0x200 + 1, case or 0)
end
-- What reserve_ctrl does once it replied: RC_KIND back to 0, buffer A emptied (the link's NOP)
local function replied(w, i, b)
  w.c[i].box:set_u8("RC_KIND", 0)
  w.env[i].mem.write8(A.gBattleBufferA + b * 0x200, NOP)
end
-- The battle copy of battler b: its moves and PP; the party slots on the field
local RESERVE_PID = { [2] = 21, [5] = 22 } -- C's two, as lent (slot 2: the first, slot 5: the second)
local function on_field(w, b, slot, moves)
  local raw = mon(RESERVE_PID[slot] or 40 + slot, 9, 252, 10, 20, moves)
  local foe = { mon(31, 7, 261, 10, 30), mon(32, 7, 263, 10, 30) }
  for i = 1, 2 do
    local m = w.env[i].mem
    for k = 1, #raw do m.write8(A.gPlayerParty + slot * pair.MON_BYTES + k - 1, raw:byte(k)) end
    for f = 1, 2 do for k = 1, #foe[f] do m.write8(A.gEnemyParty + (f - 1) * pair.MON_BYTES + k - 1, foe[f]:byte(k)) end end
    m.write16(A.gBattlerPartyIndexes + b * 2, slot)
    m.write16(A.gBattlerPartyIndexes + 1 * 2, 0); m.write16(A.gBattlerPartyIndexes + 3 * 2, 1)
  end
end

-- The bits: XF_TRIO in both fighters' games, XF_RC with the reserve there; never in a wild double
function T.the_trio_bit_and_a_wild_double()
  local w = battle()
  local a, b = w.c[1], w.c[2]
  for i = 1, 2 do
    w.c[i]:_challenge_tick()
    assert(w.c[i].box:u8("XFLAGS") & 48 == 48, "fighter " .. i .. ": XF_TRIO and XF_RC")
    assert(w.c[i].box:u8("RULES") & 16 == 16, "fighter " .. i .. ": no C3 in a trio battle")
  end
  assert(w.c[3].box:u8("XFLAGS") & 48 == 0, "the reserve's own game runs no battle")
  a.pair.o.wild = true -- a wild double with a partner near (G.4): no reserve, no pool rule
  a:_challenge_tick()
  assert(a.box:u8("XFLAGS") & 48 == 0 and a:_rc_x() == 0, "a wild double leaves the trio bit off")
  a.pair.o.wild = nil
  b.pair.o.lend = nil -- a trio pair battle without a reserve
  b:_challenge_tick()
  assert(b.box:u8("XFLAGS") & 48 == 0)
end

-- The master's code claims for battler 2 (B, the slave, beaten): `rf` mirrors it before the command comes
function T.the_claim_is_mirrored_to_the_slave()
  local w = battle()
  local a, b = w.c[1], w.c[2]
  assert(a.rc and b.rc and a.rc.rf == 0 and b.box:u8("RESERVE_FOR") == 0)
  a.box:set_u8("RESERVE_FOR", 3) -- pool_has_no_mons on the master
  w.frames(3)
  assert(sent(w, "rf", 0) == 1, "the master sends the claim once")
  assert(b.box:u8("RESERVE_FOR") == 3 and b.rc.rf == 3 and b.rc.mine, "the slave mirrors it: its battler is the beaten one")
  assert(b.box:u8("RC_B") == 3, "the slave parks battler 2 for the reserve")
  assert(a.box:u8("RC_B") == 0 and not a.rc.mine, "the master's battler 2 is the slave's LinkPartner: nothing parked")
  for i = 1, 2 do
    local at = A.gLinkPlayers + 1 * pair.LINK_PLAYER_BYTES + 8
    assert(w.env[i].mem.readRange(at, 8) == CARL, "game " .. i .. ": the reserve's name for link player 1")
  end
  w.frames(5)
  assert(sent(w, "rf", 0) == 1 and b.box:u8("RESERVE_FOR") == 3, "once")
  assert(a.pair.state == "battle" and b.pair.state == "battle")
end

-- Fighter 1 (the master) beaten: its own code parked battler 0; the reserve's choices are the ones played
function T.the_reserves_choices_are_played()
  local w = battle()
  local a, c = w.c[1], w.c[3]
  a.box:set_u8("RESERVE_FOR", 1); a.box:set_u8("RC_B", 1) -- pool_has_no_mons with XF_RC
  w.frames(2)
  assert(a.rc.mine and a.rc.b == 0 and a.box:u8("RC_B") == 1)
  on_field(w, 0, 2, { { 33, 35 }, { 45, 0 } })
  -- the replacement first: the reserve's two to choose from
  command(w, 1, 0, reserve.CHOOSEPOKEMON, 1)
  w.frames(3)
  assert(c.rc_req and c.rc_req.kind == "mon" and c.rc_req.from == 0, "C is asked for the Pokemon to send out")
  assert(c.holding, "its controls are held while it chooses")
  local bc = last_event(w.env[3], "bc")
  assert(bc and #bc.mons == 2 and bc.mons[1].slot == 2 and bc.mons[2].slot == 5 and bc.mons[1].field, "its two, the first out")
  assert(last_event(w.env[2], "bw").who == 2 and last_event(w.env[2], "bw").why == "choosing", "B: Carl is choosing")
  assert(a.pair:keepalive().x & 1 == 1, "the parked battler is busy in pk.x")
  assert(c:reserve_choose({ p = 5 }))
  w.frames(3)
  assert(a.box:u8("RC_KIND") == reserve.CHOOSEPOKEMON and a.box:u16("RC_V") == 5, "the choice in the mailbox")
  assert(not c.rc_req and last_event(w.env[2], "bw").who == "", "the choice is in")
  replied(w, 1, 0)
  w.frames(2)
  assert(not a.rc.req)
  -- an action with its move: one question, the move answered without asking again
  command(w, 1, 0, reserve.CHOOSEACTION)
  w.frames(3)
  assert(c.rc_req and c.rc_req.kind == "action" and #last_event(w.env[3], "bc").mons[1].moves == 2)
  c:reserve_choose({ a = "move", m = 0, tg = 3 })
  w.frames(3)
  assert(a.box:u8("RC_KIND") == reserve.CHOOSEACTION and a.box:u16("RC_V") == reserve.ACTION_MOVE)
  replied(w, 1, 0)
  w.frames(1)
  local asked = sent(w, "bc", 0)
  command(w, 1, 0, reserve.CHOOSEMOVE)
  w.frames(2)
  assert(a.box:u8("RC_KIND") == reserve.CHOOSEMOVE and a.box:u16("RC_V") == 0 | 3 << 8, "the move and its target")
  assert(sent(w, "bc", 0) == asked, "no second question")
  replied(w, 1, 0)
  w.frames(2)
  -- a move with no PP is refused and asked again; a switch while trapped goes back to the action
  command(w, 1, 0, reserve.CHOOSEACTION)
  w.frames(3)
  c:reserve_choose({ a = "move", m = 1 })
  w.frames(3)
  assert(a.box:u8("RC_KIND") == 0 and c.rc_req and c.rc_req.bad, "refused: asked again")
  c:reserve_choose({ a = "switch", p = 5 })
  w.frames(3)
  assert(a.box:u16("RC_V") == reserve.ACTION_SWITCH)
  replied(w, 1, 0)
  w.frames(1)
  command(w, 1, 0, reserve.CHOOSEPOKEMON, 2) -- PARTY_ACTION_CANT_SWITCH
  w.frames(2)
  assert(a.box:u8("RC_KIND") == reserve.CHOOSEPOKEMON and a.box:u16("RC_V") == reserve.NO_MON, "trapped: back to the action")
  replied(w, 1, 0)
  w.frames(1)
  command(w, 1, 0, reserve.CHOOSEACTION)
  w.frames(3)
  assert(c.rc_req and c.rc_req.cant, "the reserve is told it cannot switch")
  -- a command the battle took back before the answer (the native controller ran it): the request ends
  w.env[1].mem.write8(A.gBattleBufferA, NOP)
  w.frames(3)
  assert(not a.rc.req and not c.rc_req, "gone: the reserve's card closes")
end

-- The stuck cut never fires while a choice waits, however long
function T.the_stuck_cut_is_exempt()
  local w = battle()
  local b, a = w.c[2], w.c[1]
  a.box:set_u8("RESERVE_FOR", 3)
  w.frames(3)
  command(w, 2, 2, reserve.CHOOSEACTION)
  w.frames(3)
  assert(b.rc.req and b.pair.rc_park == 4)
  -- the master waits for the slave's battler 2 (player 1's bit); the slave's own bit was already cleared by the master's
  -- LinkPartner "finished" (the reason reserve_ctrl checks no exec flag), but the park reports it busy
  w.env[1].mem.write32(A.gBattleControllerExecFlags, 1 << (2 + 4))
  w.env[2].mem.write32(A.gBattleControllerExecFlags, 0)
  local pk = b.pair:keepalive()
  assert(pk.x & 4 == 4)
  for _ = 1, pair.STUCK_FRAMES do assert(not a.pair:on_pk(pk, Coop.KEEPALIVE_EVERY), "never stuck") end
  pk.x = 0
  local stuck = false
  for _ = 1, pair.STUCK_FRAMES do stuck = stuck or a.pair:on_pk(pk, Coop.KEEPALIVE_EVERY) end
  assert(stuck, "without the park the cut would fire")
  w.frames(Coop.PEER_SILENCE + 10)
  assert(a.pair.state == "battle" and not a.pair.aborting, "the battle waits")
end

-- The reserve drops mid-choice: the battle waits ("away"), and on its rejoin the choice goes again, its controls held again
function T.a_reserve_that_drops_and_rejoins()
  local w = battle()
  local a, b, c = w.c[1], w.c[2], w.c[3]
  a.box:set_u8("RESERVE_FOR", 3)
  w.frames(3)
  on_field(w, 2, 2, { { 33, 35 } })
  command(w, 2, 2, reserve.CHOOSEACTION)
  w.frames(3)
  assert(c.rc_req and sent(w, "bc", 1) == 1)
  w.off[3] = true -- C's console is off: its connection drops, its game runs no more
  w.relay.drop(c.sock)
  w.frames(5)
  assert(a.pair.state == "battle" and b.pair.state == "battle" and not a.pair.aborting and not b.pair.aborting,
    "no abort on the reserve's leave")
  local ev = last_event(w.env[1], "bw")
  assert(ev and ev.who == 2 and ev.why == "away", "A: Carl is disconnected, the battle waits")
  assert(a:trio_view().hold == 2 and b:trio_view().hold == 2, "both fighters' room cards hold on the reserve")
  assert(b.rc.req and not b.rc.gone and b.box:u8("RC_B") == 3, "still parked")
  w.frames(Coop.PEER_SILENCE + 10)
  assert(a.pair.state == "battle" and b.pair.state == "battle", "no time limit")
  -- its game reloaded (nothing of the lend or the request left) and back in the room: the choice goes again
  w.off[3] = nil
  c = Coop.new(w.env[3])
  w.c[3] = c
  w.join(3, 2)
  w.frames(40)
  assert(sent(w, "bc", 1) == 2 and c.rc_req and c.rc_req.kind == "action", "the pending choice goes again")
  assert(c.holding, "its controls are held again")
  assert(a:trio_view().hold == -1 and a:trio_view().choosing == 2, "Carl is choosing")
  c:reserve_choose({ a = "move", m = 0 })
  w.frames(3)
  assert(b.box:u8("RC_KIND") == reserve.CHOOSEACTION, "its answer is played")
end

-- The reserve quits: the beaten fighter commands its Pokemon to the end of the battle
function T.a_reserve_that_quits()
  local w = battle()
  local a, b, c = w.c[1], w.c[2], w.c[3]
  a.box:set_u8("RESERVE_FOR", 3)
  w.frames(3)
  command(w, 2, 2, reserve.CHOOSEACTION)
  w.frames(3)
  assert(b.rc.req)
  w.off[3] = true
  w.relay.drop(c.sock, true) -- its "leave"
  w.frames(3)
  assert(b.rc.gone and b.box:u8("RC_B") == 0 and b.box:u8("RC_KIND") == 0, "unparked: reserve_ctrl lends it to the player's")
  b:_challenge_tick()
  assert(b.box:u8("XFLAGS") & 48 == 16, "the pool rule stays, XF_RC goes")
  assert(a:trio_view().hold == -1 and b.pair.state == "battle")
  command(w, 2, 2, reserve.CHOOSEACTION)
  w.frames(3)
  assert(not b.rc.req and b.pair.rc_park == nil, "nothing more is asked")
end

-- "Go on without them": on the other fighter's portal, for a reserve that dropped; not while it is here
function T.go_on_without_them()
  local w = battle()
  local a, b, c = w.c[1], w.c[2], w.c[3]
  a.box:set_u8("RESERVE_FOR", 3)
  w.frames(3)
  command(w, 2, 2, reserve.CHOOSEACTION)
  w.frames(3)
  assert(not a:reserve_go_on(2), "the reserve is here: no")
  w.off[3] = true
  w.relay.drop(c.sock)
  w.frames(3)
  assert(not a:reserve_go_on(1) and a:reserve_go_on(2), "the dropped reserve's seat")
  w.frames(3)
  assert(b.rc.gone and b.box:u8("RC_B") == 0, "the beaten fighter commands")
  assert(a:trio_view().hold == -1, "the hold ends")
  -- the fighter 1 beaten, its own button
  w = battle()
  a, c = w.c[1], w.c[3]
  a.box:set_u8("RESERVE_FOR", 1)
  w.frames(3)
  command(w, 1, 0, reserve.CHOOSEACTION)
  w.frames(3)
  w.off[3] = true
  w.relay.drop(c.sock)
  w.frames(3)
  assert(a:reserve_go_on(2) and a.rc.gone and a.box:u8("RC_B") == 0)
end

-- The reserve is connected and does not answer: after a minute the fighters may go on, and an answer still counts until they do
function T.a_reserve_that_does_not_answer()
  local w = battle()
  local a, b, c = w.c[1], w.c[2], w.c[3]
  a.box:set_u8("RESERVE_FOR", 3)
  w.frames(3)
  command(w, 2, 2, reserve.CHOOSEACTION)
  w.frames(3500)
  assert(a:trio_view().hold == -1 and not a:reserve_go_on(2), "not yet a minute")
  w.frames(200)
  local v = a:trio_view()
  assert(v.hold == 2 and v.slow and not v.choosing, "both fighters are told: " .. tostring(v.hold))
  assert(b:trio_view().hold == 2 and c:reserve_view(), "the reserve can still answer")
  assert(a:reserve_go_on(2), "the other fighter's button")
  w.frames(3)
  assert(b.rc.gone and b.box:u8("RC_B") == 0 and not c:reserve_view(), "the beaten fighter commands and the reserve's card closes")
  assert(a:trio_view().hold == -1 and not a:trio_view().slow, "the hold ends")
  -- it answers late: the battle goes on with its choice and nobody may leave it out
  w = battle()
  a, b, c = w.c[1], w.c[2], w.c[3]
  a.box:set_u8("RESERVE_FOR", 3)
  w.frames(3)
  command(w, 2, 2, reserve.CHOOSEACTION)
  w.frames(3700)
  assert(a:trio_view().slow and c:reserve_choose({ a = "move", m = 0, tg = 1 }))
  w.frames(3)
  assert(not a:trio_view().slow and not b.rc.gone and not a:reserve_go_on(2), "back to normal")
end

-- The reserve's own connection drops while it chooses, the fighters go on without it and it comes back: the word that closed
-- its card was lost on the way, so its controls are not held for a choice nobody waits for
function T.a_reserve_left_behind_walks_again()
  local w = battle()
  local a, c = w.c[1], w.c[3]
  a.box:set_u8("RESERVE_FOR", 3)
  w.frames(3)
  command(w, 2, 2, reserve.CHOOSEACTION)
  w.frames(3)
  assert(c.rc_req and c.holding)
  -- a short cut with nothing settled meanwhile: the same choice is asked again
  w.off[3] = true
  w.relay.drop(c.sock)
  c:disconnect("cut") -- its side of the cut
  w.frames(3)
  w.off[3] = nil
  w.join(3, 2)
  w.frames(40)
  assert(c.rc_req and c.rc_req.kind == "action" and c.holding, "still wanted: asked again")
  w.off[3] = true
  w.relay.drop(c.sock)
  c:disconnect("cut")
  w.frames(3)
  assert(a:reserve_go_on(2))
  w.frames(3)
  w.off[3] = nil
  w.join(3, 2)
  w.frames(40)
  assert(c.in_room and not c.rc_req and not c:reserve_view(), "no choice is pending for it")
  assert(not c:_rc_holds(), "no choice holds its controls (its Pokemon are still lent: _lend_holds is another thing)")
end

-- The reserve quits right after the bag used its item and before this game heard of it: the battle's flag, cleared so the
-- item's native code takes the field, is put back
function T.a_reserve_that_quits_as_its_item_is_used()
  local w = battle()
  local a, b, c = w.c[1], w.c[2], w.c[3]
  c.save.item_count = function() return 1 end -- a Potion in the reserve's bag
  a.box:set_u8("RESERVE_FOR", 3)
  w.frames(3)
  on_field(w, 2, 2, { { 33, 35 } })
  command(w, 2, 2, reserve.CHOOSEACTION)
  w.frames(3)
  local addr = require("data.symbols").addr.gMain + 0x439
  local before = w.env[2].mem.read8(addr) | 2 -- gMain.inBattle, as the battle has it
  w.env[2].mem.write8(addr, before)
  assert(c:reserve_choose({ a = "item", i = 13, p = 2 }))
  w.frames(3)
  replied(w, 2, 2)
  command(w, 2, 2, reserve.OPENBAG) -- the item chosen: the game opens the bag, answered with it
  w.frames(3)
  assert(b.rc.used and w.env[2].mem.read8(addr) & 2 == 0, "cleared while the stub uses it")
  w.off[3] = true
  w.relay.drop(c.sock, true)
  w.frames(3)
  assert(w.env[2].mem.read8(addr) == before, "the battle flag is back: " .. w.env[2].mem.read8(addr))
end

-- The reserve's connection drops as its item is used: the word that it applied reaches nobody, so it goes again when the reserve
-- is back, and the item leaves its bag once
function T.an_item_used_while_the_reserve_is_away_is_spent_on_its_return()
  local w = battle()
  local a, b, c = w.c[1], w.c[2], w.c[3]
  local removed = 0
  c.save.item_count = function() return 1 end
  c.save.remove_item = function() removed = removed + 1 end
  a.box:set_u8("RESERVE_FOR", 3)
  w.frames(3)
  on_field(w, 2, 2, { { 33, 35 } })
  command(w, 2, 2, reserve.CHOOSEACTION)
  w.frames(3)
  assert(c:reserve_choose({ a = "item", i = 13, p = 2 }))
  w.frames(3)
  replied(w, 2, 2)
  w.off[3] = true -- its connection drops, its game keeps its memory
  w.relay.drop(c.sock)
  w.frames(3)
  command(w, 2, 2, reserve.OPENBAG)
  w.frames(3)
  b.box:set_u8("RC_RES", 1) -- the stub: applied
  w.frames(3)
  assert(removed == 0)
  w.off[3] = nil
  w.join(3, 2)
  w.frames(40)
  assert(removed == 1, "spent once it is back: " .. removed)
  -- told again at a later return: nothing more leaves the bag, also with the same item chosen again meanwhile
  c.rc_item = { i = 13, from = 1, s = c.rc_item and c.rc_item.s or b.rc.sid, q = 99 }
  b:_rc_joined(2)
  w.frames(5)
  assert(removed == 1 and c.rc_item, "an old word spends no new choice: " .. removed)
end

-- The reserve's item is used and then the battle is cut: the fighters get everything back, and so does the reserve
function T.an_item_spent_in_a_cancelled_battle_comes_back()
  local w = battle()
  local a, b, c = w.c[1], w.c[2], w.c[3]
  local bag = 1
  c.save.item_count = function() return bag end
  c.save.remove_item = function() bag = bag - 1; return true end
  c.save.return_item = function(_, i) assert(i == 13); bag = bag + 1; return true end
  a.box:set_u8("RESERVE_FOR", 3)
  w.frames(3)
  on_field(w, 2, 2, { { 33, 35 } })
  command(w, 2, 2, reserve.CHOOSEACTION)
  w.frames(3)
  assert(c:reserve_choose({ a = "item", i = 13, p = 2 }))
  w.frames(3)
  replied(w, 2, 2)
  command(w, 2, 2, reserve.OPENBAG)
  w.frames(3)
  b.box:set_u8("RC_RES", 1) -- the stub: applied
  w.frames(3)
  assert(bag == 0, "spent")
  local k = c.lent_out.k
  c:_lend_free("test") -- the first fighter is gone: the battle is taken as cancelled
  assert(bag == 1, "back in the bag")
  c:_lend_free("test")
  assert(bag == 1, "once")
  -- the word that it did count comes later: spent after all; the word that it did not: nothing more
  local lent = c.lent_out
  c:_lend_on_rb({ s = k, mons = {}, won = true })
  assert(bag == 0 and not c.lent_out, "that battle counted after all")
  c.lent_out, c.lend_seen[k], lent.given = lent, nil, nil
  c:_lend_on_rb({ s = k, x = true })
  assert(bag == 1 and not c.lent_out, "cancelled: back")
end

-- The battle ends: the mailbox is clean and the reserve's card closes
function T.the_end_cleans_up()
  local w = battle()
  local a, b, c = w.c[1], w.c[2], w.c[3]
  a.box:set_u8("RESERVE_FOR", 3)
  w.frames(3)
  command(w, 2, 2, reserve.CHOOSEACTION)
  w.frames(3)
  assert(c.rc_req)
  b.pair.state, a.pair.state = nil, nil -- the pair's end (lib/pair.lua) is its own tests'
  w.frames(3)
  assert(not b.rc and not a.rc and b.box:u8("RC_B") == 0 and b.box:u8("RESERVE_FOR") == 0 and a.box:u8("RESERVE_FOR") == 0)
  assert(not c.rc_req and not c:_rc_holds(), "the reserve is free")
end

-- ---- the reserve's items (lib/reserve.lua check): the engine's own bag list, on one of the two lent Pokemon ---------------------

function T.an_item_choice_is_checked_against_the_list_and_the_pool()
  local ctx = { moves = {}, field = {}, foes = { true }, pool = { 2, 5 }, alive = alive_set({ 5 }), items = true }
  local v, why = reserve.check("action", { a = "item", i = 13, p = 2 }, ctx)
  assert(v == reserve.ACTION_ITEM and why.kind == "item" and why.v == (13 | 2 << reserve.SLOT_SHIFT), "a Potion on slot 2")
  assert(reserve.check("action", { a = "item" }, ctx) == reserve.ACTION_ITEM, "the bare action opens the bag")
  assert(reserve.check("item", { i = 13, p = 2 }, ctx) == (13 | 2 << reserve.SLOT_SHIFT), "the bag's own answer")
  assert(not reserve.check("action", { a = "item", i = 4, p = 2 }, ctx), "a Poke Ball is not on the list")
  assert(not reserve.check("action", { a = "item", i = 13, p = 5 }, ctx), "a fainted Pokemon takes no item")
  assert(not reserve.check("action", { a = "item", i = 13, p = 0 }, ctx), "a slot outside the reserve's pool")
  assert(reserve.check("action", { a = "item", i = 24, p = 5 }, ctx), "a Revive on the fainted lent Pokemon")
  assert(reserve.check("item", { i = 25, p = 5 }, ctx) == (25 | 5 << reserve.SLOT_SHIFT), "a Max Revive on the fainted one")
  assert(not reserve.check("action", { a = "item", i = 24, p = 2 }, ctx), "a Revive wants a fainted Pokemon")
  assert(not reserve.check("action", { a = "item", i = 24, p = 0 }, ctx), "a Revive outside the pool")
  ctx.items = false
  assert(not reserve.check("action", { a = "item" }, ctx), "no items where the stub cannot use them")
  assert(not reserve.check("action", { a = "item", i = 13, p = 2 }, ctx))
end

-- The main player resets or drops in the middle of the battle: the reserve gets its closing at once, not after the grace
local function freed(w, seat, limit)
  local c = w.c[seat]
  w.frames(limit)
  return c.lend == nil and not c:_lend_holds()
end

function T.the_masters_reset_closes_the_reserves_lend()
  local w = battle()
  w.env[1].mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0)
  assert(freed(w, 3, 120), "C is still held: " .. tostring(w.c[3].lend and w.c[3].lend.state))
end

function T.the_second_fighters_reset_closes_the_reserves_lend()
  local w = battle()
  w.env[2].mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0)
  w.frames(30) -- the cut reaches the master, whose game leaves the battle
  w.env[1].mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  assert(freed(w, 3, 600), "C is still held")
end

function T.the_masters_drop_and_quit_close_the_reserves_lend()
  for _, quit in ipairs({ false, true }) do
    local w = battle()
    w.relay.drop(w.c[1].sock, quit or nil)
    w.off[1] = true
    assert(freed(w, 3, 120), "C is still held, quit " .. tostring(quit))
  end
end

-- the master's connection alone falls and comes back: its battle is cut there and the reserve is let go
function T.the_masters_drop_with_rejoin_leaves_nothing_held()
  local w = battle()
  w.relay.drop(w.c[1].sock)
  w.frames(120)
  w.join(1, 0)
  assert(freed(w, 3, 120), "C is still held")
end

return T
