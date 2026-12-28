-- SPDX-License-Identifier: GPL-3.0-or-later

-- The partner is missing or something is refused: the player reads why and how to go on (both clients, the in-memory relays).
local F = require("test.fake")
local Coop = require("lib.coop")
local strings = require("lib.strings")
local mailbox = require("lib.mailbox")
local trade = require("lib.trade")
local syms = require("data.symbols")
local A = syms.addr
local T = {}

local function boot(env, ...)
  F.game_boot(env, ...)
  env.tr_auto = true
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  F.set_var(env, Coop.SAVE_VAR, 0)
end

local function duo()
  local relay = F.relay()
  local envA, envB = F.rom_env(), F.rom_env()
  boot(envA, 0, 9, 10, 10, 1, 0)
  boot(envB, 0, 9, 12, 10, 1, 1)
  envA.socket, envB.socket = relay.socket, relay.socket
  local w = { relay = relay, envA = envA, envB = envB, a = Coop.new(envA), b = Coop.new(envB) }
  function w.frames(n)
    for _ = 1, n do
      relay.pump(w.a.sock or { poll = function() end }, w.b.sock or { poll = function() end })
      w.a:on_frame(); F.stub_frame(envA)
      w.b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(w.a:host("127.0.0.1"))
  w.frames(1)
  assert(w.b:join(w.a.room, "127.0.0.1"))
  w.frames(8)
  assert(w.a:_synced() and w.b:_synced(), "together after the hello")
  function w.drop_b() relay.drop(w.b.sock); w.b:disconnect() end
  return w
end

local function note(key, ...) return string.format(strings.get(key), ...) end
local function told(env, text, from)
  for i = (from or 0) + 1, #env.notices do if env.notices[i] == text then return true end end
  return false
end
local function has(env, key, from, ...) return told(env, note(key, ...), from) end

function T.a_partner_who_left_on_purpose_is_not_waited_for()
  local w = duo()
  local from = #w.envA.notices
  w.b:leave()
  w.frames(3)
  assert(has(w.envA, "note.partner_quit", from, "Player 2"), "says leave the room too")
  assert(not has(w.envA, "note.partner_gone", from), "not 'the game waits for them'")
end

function T.a_partner_who_left_a_free_story_is_just_gone()
  local w = duo()
  w.a.pair.rules = { free_mode = true }
  local from = #w.envA.notices
  w.b:leave()
  w.frames(3)
  assert(has(w.envA, "note.seat_left", from, "Player 2"), "nothing to leave for: only the news")
end

function T.a_dropped_partner_is_still_waited_for()
  local w = duo()
  local from = #w.envA.notices
  w.drop_b()
  w.frames(3)
  assert(has(w.envA, "note.partner_gone", from))
  -- a dropped link is not a partner who left: they may still be playing and come back by themselves
  assert(strings.get("note.partner_gone"):find("lost the connection", 1, true), strings.get("note.partner_gone"))
  local bytes = trade.text(strings.get("trade.away")) .. "\255"
  assert(w.envA.mem.readRange(mailbox.ADDR + mailbox.OFF.TR_TEXT, #bytes) == bytes, "the pause box says how to go on alone")
end

local function ask_save(w) w.envA.mem.write8(mailbox.ADDR + mailbox.OFF.SV_STATE, mailbox.SV.ASK) end

local function save_refused(key, prepare)
  local w = duo()
  local from = #w.envA.notices
  ask_save(w)
  prepare(w)
  assert(has(w.envA, key, from), key .. " not said: " .. tostring(w.envA.notices[#w.envA.notices]))
end

function T.a_joint_save_says_the_partner_is_busy()
  save_refused("note.save_partner_busy", function(w)
    w.frames(1)
    local s = assert(w.a.native_save, "asked")
    s.answer = { t = "sx", s = s.sid, why = "busy" }
    w.a:_save_tick(true)
  end)
end

function T.a_joint_save_says_no_answer()
  save_refused("note.save_no_answer", function(w)
    w.frames(1)
    w.a.native_save.until_ = 0
    w.a:_save_tick(true)
  end)
end

function T.a_joint_save_says_the_connection_was_lost()
  save_refused("note.save_lost", function(w)
    w.frames(1)
    w.drop_b()
    for _ = 1, 3 do w.relay.pump(w.a.sock); w.a:on_frame(); F.stub_frame(w.envA) end
  end)
end

local function go_refused(key, prepare)
  local w = duo()
  w.a.pair.rules = { leash_tiles = 3 }
  prepare(w)
  local from = #w.envA.notices
  assert(not w.a:go_partner())
  assert(has(w.envA, key, from, "Player 2"), key .. " not said: " .. tostring(w.envA.notices[#w.envA.notices]))
end

function T.go_to_partner_says_the_connection_was_lost()
  go_refused("note.go_partner_lost", function(w) w.drop_b(); w.frames(3) end)
end

function T.go_to_partner_says_their_game_does_not_answer()
  go_refused("note.go_partner_silent", function(w) w.a.peer_silent = true end)
end

function T.go_to_partner_says_this_game_is_busy()
  go_refused("note.go_partner_busy", function(w) w.a.follow = { g = 0, m = 8 } end)
end

local function cancelled(key, prepare)
  local w = duo()
  w.a.pb_request = { role = 1 }
  local from = #w.envA.notices
  prepare(w)
  assert(has(w.envA, key, from), key .. " not said: " .. tostring(w.envA.notices[#w.envA.notices]))
end

function T.a_cancelled_battle_says_the_connection_was_lost()
  cancelled("note.pair_cancelled_lost", function(w)
    w.relay.drop(w.b.sock)
    w.b:disconnect()
    for _ = 1, 3 do w.relay.pump(w.a.sock); w.a:on_frame() end
  end)
end

function T.a_cancelled_battle_says_the_games_stopped_answering()
  cancelled("note.pair_cancelled_silent", function(w)
    w.a.last_peer = w.a.frame - 100000
    w.a:on_frame()
  end)
  cancelled("note.pair_cancelled_silent", function(w)
    w.a:_handle({ t = "pc", s = w.a:_pair_sid(), why = "silent" })
  end)
end

-- ---- the game's wireless task that never ends (a Pokemon Center's ground floor, Pair:end_union_room) ----

local pair = require("lib.pair")
local U, ROOM = pair.UNION_ROOM, 0x02010000
local BEFORE = ("\7\1"):rep(50) -- the only Pokemon, with HP

local function radio(env, state, ptr)
  local m, task = env.mem, A.gTasks + 5 * 0x28
  m.write32(task, A.Task_InitUnionRoom | 1); m.write8(task + 4, 1)
  m.write32(A.sWirelessLinkMain, ptr or ROOM); m.write8((ptr or ROOM) + U.STATE, state)
end

-- The game around the pair battle that the fake stub does not play: PAIR_BATTLE leaves the world, PB_ABORT brings it back.
local function game(c, env, log)
  local box = c.pair.box
  local send = box.send
  box.send = function(self, cmd, ...)
    log[#log + 1] = cmd.cmd
    if cmd.cmd == mailbox.CMD.PAIR_BATTLE then env.fight = true; return true end
    return send(self, cmd, ...)
  end
  return function()
    if env.fight then env.mem.write32(A.gMain + 4, A.CB2_LinkError or 0x08000101); env.fight = nil end
    if c.box:u8("PB_ABORT") == 1 then c.box:set_u8("PB_ABORT", 2); env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1) end
  end
end

local function with(log, cmd) for _, c in ipairs(log) do if c == cmd then return true end end return false end

-- prepare(w): who has the task and in which state. Player 1 talked to the trainer; Player 2 has the task (or both).
local function never_ends(prepare)
  local w = duo()
  local la, lb = {}, {}
  local ga, gb = game(w.a, w.envA, la), game(w.b, w.envB, lb)
  for _, env in ipairs({ w.envA, w.envB }) do
    for k = 1, 100 do env.mem.write8(A.gPlayerParty + k - 1, BEFORE:byte(k)) end
    env.mem.write8(A.gPlayerPartyCount, 1)
  end
  local function begin(sid)
    w.a:_pair_begin({ a = 318, b = 615, keep_b = true, role = 1, sid = sid }, 2)
    w.b:_pair_begin({ a = 318, b = 615, keep_b = true, role = 0, sid = sid }, 1)
  end
  local function frames(n) for _ = 1, n do w.frames(1); ga(); gb() end end
  prepare(w)
  local na, nb = #w.envA.notices, #w.envB.notices
  begin(41)
  frames(pair.ROOM_WAIT - 60)
  assert(w.b.pair.state == "queued" and not with(lb, mailbox.CMD.PAIR_BATTLE), "waits with the task alive: " .. tostring(w.b.pair.state))
  frames(180)
  assert(not with(lb, mailbox.CMD.PAIR_BATTLE), "never goes on with the task alive")
  for who, c in pairs({ [1] = w.a, [2] = w.b }) do
    local env, log = who == 1 and w.envA or w.envB, who == 1 and la or lb
    assert(not c.pair:busy(), "player " .. who .. " is free: " .. tostring(c.pair.state))
    -- player 2 has one Pokemon: no menu, so nothing ever took the controls
    assert(who == 2 or with(log, mailbox.CMD.PAIR_RELEASE), "player 1 gets the controls back (the script ends without a battle)")
    assert(env.mem.read32(A.gMain + 4) == A.CB2_Overworld | 1 and c.box:u8("PB_ABORT") == 0 and c.box:u8("VL_ACTIVE") == 0)
    assert(c.pair.results[#c.pair.results].outcome == 0, "the trainer is not beaten")
    assert(env.mem.readRange(A.gPlayerParty, 100) == BEFORE and env.mem.read8(A.gPlayerPartyCount) == 1, "the party as before")
    assert(not c.peer_silent, "the partner still counts as there")
  end
  local function why(env, from) return has(env, "note.pair_cancelled", from) or has(env, "note.pair_cancelled_silent", from) end
  assert(why(w.envA, na) and why(w.envB, nb), "both read that it was cancelled")
  -- asked for again, with the task gone: it starts
  for _, env in ipairs({ w.envA, w.envB }) do env.mem.write8(A.gTasks + 5 * 0x28 + 4, 0) end
  la, lb = {}, {}
  begin(42)
  frames(10)
  assert(w.a.pair.state == "battle" and w.b.pair.state == "battle", "it can be asked for again: " .. tostring(w.b.pair.state))
  return w
end

function T.a_radio_that_never_listens_cancels_the_battle()
  never_ends(function(w) radio(w.envB, 1) end)
end

function T.a_radio_that_never_closes_cancels_the_battle()
  never_ends(function(w) radio(w.envB, U.LISTENING) end)
end

-- both in a center: neither is in the battle, so no heartbeat without a session ends the other's wait (Pair:on_pk)
function T.two_radios_that_never_listen_free_both()
  never_ends(function(w) radio(w.envA, 1); radio(w.envB, 1) end)
end

function T.two_radios_that_never_close_free_both()
  never_ends(function(w) radio(w.envA, U.LISTENING); radio(w.envB, U.LISTENING) end)
end

function T.a_radio_without_memory_is_neither_read_nor_written()
  never_ends(function(w)
    radio(w.envB, U.LISTENING, 0)
    local m = w.envB.mem
    local r8, w8 = m.read8, m.write8
    m.read8 = function(a) assert(a ~= U.STATE, "read through a null pointer"); return r8(a) end
    m.write8 = function(a, v) assert(a ~= U.STATE, "written through a null pointer"); return w8(a, v) end
  end)
end

-- ---- a trio ----

local NONE = { poll = function() end }
local function trio()
  local relay = F.trio_relay()
  local env, c = {}, {}
  local spots = { { 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 }, { 0, 9, 14, 10, 1, 0 } }
  for i = 1, 3 do
    env[i] = F.rom_env()
    boot(env[i], table.unpack(spots[i]))
    env[i].socket = relay.socket
    c[i] = Coop.new(env[i])
  end
  local w = { relay = relay, env = env, c = c }
  function w.frames(n)
    for _ = 1, n do
      for i = 1, 3 do relay.pump(c[i].sock or NONE) end
      for i = 1, 3 do c[i]:on_frame(); F.stub_frame(env[i]) end
    end
  end
  assert(c[1]:host("127.0.0.1", nil, 3))
  w.frames(1)
  for s = 1, 2 do
    local x = c[s + 1]
    assert(x:connect("127.0.0.1"))
    x.joining = { addr = "127.0.0.1", room = c[1].room }
    x:install()
    x:send({ t = "join", room = c[1].room, seat = s })
    w.frames(3)
  end
  w.frames(5)
  return w
end

function T.a_trio_seat_that_enters_is_named()
  local w = trio()
  assert(has(w.env[1], "note.seat_joined", 0, "Player 2"))
  assert(has(w.env[1], "note.seat_joined", 0, "Player 3"))
  assert(not has(w.env[1], "note.partner_joined", 0))
end

function T.a_trio_seat_that_quits_left_the_room()
  local w = trio()
  local from = #w.env[1].notices
  w.c[3]:leave()
  w.frames(3)
  assert(has(w.env[1], "note.seat_left", from, "Player 3"))
  assert(not has(w.env[1], "note.partner_gone", from))
end

function T.a_trio_seat_that_drops_keeps_its_place()
  local w = trio()
  local from = #w.env[1].notices
  w.relay.drop(w.c[2].sock)
  w.c[2]:disconnect()
  w.frames(3)
  assert(has(w.env[1], "note.seat_lost", from, "Player 2"))
end

-- A player resets in the middle of a pair battle and loads their save: that battle is not theirs any more. Back on the map, the
-- party is the save's, not the one copied before the battle.
function T.a_reset_mid_pair_battle_keeps_the_loaded_saves_party()
  local w = duo()
  local ga, gb = game(w.a, w.envA, {}), game(w.b, w.envB, {})
  local function fill(env, bytes)
    for k = 1, 100 do env.mem.write8(A.gPlayerParty + k - 1, bytes:byte(k)) end
    env.mem.write8(A.gPlayerPartyCount, 1)
  end
  fill(w.envA, BEFORE); fill(w.envB, BEFORE)
  local function frames(n) for _ = 1, n do w.frames(1); ga(); gb() end end
  w.a:_pair_begin({ a = 318, b = 615, keep_b = true, role = 1, sid = 7 }, 2)
  w.b:_pair_begin({ a = 318, b = 615, keep_b = true, role = 0, sid = 7 }, 1)
  frames(20)
  assert(w.a.pair.state == "battle" and w.b.pair.state == "battle", "in the battle: " .. tostring(w.b.pair.state))
  local m = w.envB.mem
  m.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0) -- the reset: the mailbox and our code are gone
  m.write32(A.gMain, A.CB1_Overworld | 1); m.write32(A.gMain + 4, 0); m.write8(A.sLockFieldControls, 0)
  frames(10)
  local SAVED = ("\9\2"):rep(50)
  fill(w.envB, SAVED)
  m.write32(A.gMain + 4, A.CB2_Overworld | 1) -- CONTINUE
  frames(30)
  assert(m.readRange(A.gPlayerParty, 100) == SAVED, "the loaded save's party stays")
  assert(not w.b.pair:busy(), "and no battle is left: " .. tostring(w.b.pair.state))
end

-- A Gym Leader's pair battle is won and the link dies while the two games come back to the world: whoever loses the end of the battle
-- battles again, and in no order does a game keep the Leader beaten without the badge only the script of the one who talked gives.
function T.a_leader_battle_cut_at_its_end_costs_nobody_the_badge()
  local C = require("data.symbols").const
  local MARK, BADGE = C.TRAINER_FLAGS_START + C.GYM_LEADER_1, C.BADGE1_FLAG
  local function both(w, what, want)
    for n, c in ipairs({ w.a, w.b }) do
      local got = c.save:flag(MARK) .. "/" .. c.save:flag(BADGE)
      assert(got == want, string.format("%s, Player %d: Leader/badge %s, not %s", what, n, got, want))
    end
  end
  -- ends: whose game is in the world when the link dies. drops: whose connection it is. resets: who goes back to the save meanwhile
  local function cut(ends, drops, resets)
    local what = string.format("%s back, %s cut, %s", ends, drops, resets and resets .. " reset" or "no reset")
    local w = duo()
    local la, lb = {}, {}
    local ga, gb = game(w.a, w.envA, la), game(w.b, w.envB, lb)
    for _, env in ipairs({ w.envA, w.envB }) do
      for k = 1, 100 do env.mem.write8(A.gPlayerParty + k - 1, BEFORE:byte(k)) end
      env.mem.write8(A.gPlayerPartyCount, 1)
    end
    local function frames(n) for _ = 1, n do w.frames(1); ga(); gb() end end
    w.a:_pair_begin({ a = C.GYM_LEADER_1, b = 320, keep_b = false, role = 1, sid = 41 }, 2)
    w.b:_pair_begin({ a = C.GYM_LEADER_1, b = 320, keep_b = false, role = 0, sid = 41 }, 1)
    frames(10)
    assert(w.a.pair.state == "battle" and w.b.pair.state == "battle", "the battle is on")
    local first, env = w[ends], ends == "a" and w.envA or w.envB
    local send = first.pair.send
    first.pair.send = function(m) if m.t == "pm" then return true end return send(m) end -- on the wire when the link dies
    env.mem.write8(A.gBattleOutcome, 1)
    env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
    if ends == "a" then w.a.save:write_flag(MARK, 1) end -- the game of the one who talked marks the Leader itself
    frames(1)
    w[drops]:gate_reconnects(true)
    w.relay.drop(w[drops].sock); w[drops]:disconnect("cut")
    frames(700)
    if resets then w[resets].save:write_flag(MARK, 0); w[resets].save:write_flag(BADGE, 0) end
    w[drops]:reach(true)
    for _ = 1, 3000 do if w.a.partner_present and w.b.partner_present then break end frames(1) end
    assert(w.a.partner_present and w.b.partner_present, "together again")
    frames(120)
    return w, frames, what
  end
  for _, drops in ipairs({ "a", "b" }) do
    for _, resets in ipairs({ false, "a", "b" }) do
      local w, _, what = cut("b", drops, resets)
      both(w, what, "0/0")
    end
    -- the other way round: the one who talked is back first with the Leader marked, and its script has not given the badge yet
    local w, frames, what = cut("a", drops, "b")
    assert(w.b.save:flag(MARK) == 0, what .. ": the mark came alone")
    w.a.save:write_flag(BADGE, 1); frames(60)
    both(w, what .. ", the script went on", "1/1")
    w, frames, what = cut("a", drops, "a")
    both(w, what, "0/0")
    w.a.save:write_flag(MARK, 1); frames(60)
    assert(w.b.save:flag(MARK) == 0, what .. ": battled again, not told before the badge")
    w.a.save:write_flag(BADGE, 1); frames(60)
    both(w, what .. ", battled again", "1/1")
  end
end

return T
