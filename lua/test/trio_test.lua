-- SPDX-License-Identifier: GPL-3.0-or-later

-- Three clients in a trio room (relay v3, test/fake.lua F.trio_relay), the peers core
-- of lib/coop.lua and lib/coop_trio.lua: the message classes, the routing, the joins and drops in every order, the joint save with
-- one coordinator and two followers (the two present saving while one is away), the life rule per peer, the join merge over
-- three, checkpoints keyed by the trio, the run digest, Soul Link and the achievements, the gate (an absent seat counts as far).
local F = require("test.fake")
local Coop = require("lib.coop")
local peers = require("lib.peers")
local flagsync = require("lib.flagsync")
local mailbox = require("lib.mailbox")
local trade = require("lib.trade")
local policy = require("lib.flagpolicy")
local challenge = require("lib.challenge")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local LIB = here .. "/../lib/"

local SAVE_VAR = Coop.SAVE_VAR
local NONE = { poll = function() end }

-- A (host, seat 0), B and C at three tiles of one map, free, our script answered at once; n = the joint save all three loaded from.
-- opts.no_join: only the clients; opts.order = { 2, 1 }: C takes seat 2 before B takes seat 1.
local function trio(n, opts)
  opts = opts or {}
  local relay = F.trio_relay()
  local w = { relay = relay, env = {}, c = {} }
  local spots = opts.spots or { { 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 }, { 0, 9, 14, 10, 1, 0 } }
  for i = 1, 3 do
    local env = F.rom_env()
    F.game_boot(env, table.unpack(spots[i]))
    env.socket, env.tr_auto = relay.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_var(env, SAVE_VAR, n or 0)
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
  -- client i asks for seat (nil: the first free one), as a rejoin does
  function w.join(i, seat)
    local c = w.c[i]
    assert(c:connect("127.0.0.1"))
    c.joining = { addr = "127.0.0.1", room = w.a.room }
    c:install()
    c:send({ t = "join", room = w.a.room, seat = seat })
  end
  function w.drop(i) -- the connection drops: the relay keeps the seat, the client comes back by itself
    w.relay.drop(w.c[i].sock)
    w.c[i]:disconnect()
  end
  function w.synced()
    for i = 1, 3 do if not w.c[i]:_synced() then return false end end
    return true
  end
  if opts.before then opts.before(w) end
  if opts.no_join then return w end
  assert(w.a:host("127.0.0.1", nil, 3))
  w.frames(1)
  assert(w.a.trio and w.a.seat == 0 and w.a.is_host and not w.a.partner_present, "a trio room, seat 0")
  local order = opts.order or { 1, 2 }
  for _, s in ipairs(order) do
    w.join(s + 1, s)
    w.frames(3)
  end
  w.frames(5)
  assert(w.b.seat == 1 and w.cc.seat == 2, "the seats asked for")
  assert(w.synced(), "all three together after the hellos")
  return w
end

local function ask_save(env) env.mem.write8(mailbox.ADDR + mailbox.OFF.SV_STATE, mailbox.SV.ASK) end
local function reset(env)
  env.mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0)
  env.mem.write8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE, 0)
  env.mem.write32(A.gMain, A.CB1_Overworld | 1)
  env.mem.write8(A.sLockFieldControls, 0)
  env.mem.write32(A.gMain + 4, 0)
  env.reset = nil
end
local function continue(env) env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1) end

-- ---- the class table ----------------------------------------------------------------------------------------------------

-- FROM_PEER of lib/coop/wire.lua, read from the client's sources (it is local there)
local function from_peer_types()
  local src = require("test.coop_src").text(function(name) return io.open(LIB .. name .. ".lua"):read("a") end)
  local body = src:match("local FROM_PEER = (%b{})")
  local out = {}
  for t in body:gmatch("([%w_]+) = true") do out[t] = true end
  for t in src:gmatch("FROM_PEER%.([%w_]+)") do out[t] = true end
  local cp = src:match("local CP_TYPES = (%b{})")
  for t in cp:gmatch("([%w_]+) = true") do out[t] = true end
  for t in pairs(trade.TYPES) do out[t] = true end
  return out
end

-- every message type a game sends ({ t = "..." } in lua/lib)
local function sent_types()
  local out = {}
  local function scan(dir, prefix)
    for f in io.popen('ls "' .. dir .. '"'):lines() do
      if f:match("%.lua$") then
        local src = io.open(dir .. f):read("a")
        for t in src:gmatch('{%s*t%s*=%s*"([%w_]+)"') do out[t] = prefix .. f end
      end
    end
  end
  scan(LIB, "")
  scan(LIB .. "coop/", "coop/")
  return out
end

function T.every_type_has_one_class_and_fo_has_none()
  local ok = { broadcast = true, addressed = true, barrier = true }
  for t, c in pairs(peers.CLASSES) do assert(ok[c], t .. ": " .. tostring(c)) end
  assert(peers.CLASSES.fo == nil, "the fight toggle fo is gone (G.1)")
  local got = from_peer_types()
  for t in pairs(got) do assert(peers.CLASSES[t], "a partner's " .. t .. " has no class") end
  for t, f in pairs(sent_types()) do
    assert(peers.CLASSES[t] or peers.RELAY[t], t .. " (sent in " .. f .. ") has no class")
  end
  -- and nothing else is classed: every class row is a type a game takes from a partner or sends one
  local sent = sent_types()
  for t in pairs(peers.CLASSES) do assert(got[t] or sent[t], t .. " is classed but no game sends or takes it") end
  for t in pairs(peers.TO_HOST) do assert(peers.CLASSES[t], t) end
  for t in pairs(peers.TO_ASKER) do assert(peers.CLASSES[t], t) end
end

-- What the relay forwarded of type t from seat `from` since log index i
local function routed(w, t, from, i)
  for k = i or 1, #w.relay.log do
    local e = w.relay.log[k]
    if e.msg.t == t and (from == nil or e.from == from) then
      table.sort(e.to)
      return table.concat(e.to, ","), e.msg
    end
  end
end

-- the host asks for a locked rule of a started game: one guest's word decides it for the three
function T.one_guests_answer_to_a_locked_rule_closes_the_others_question()
  for _, yes in ipairs({ true, false }) do
    local w = trio()
    for _, c in ipairs(w.c) do
      c.screen.where = "game"
      F.set_flag(c.env, K.FLAG_SYS_POKEMON_GET)
    end
    w.frames(10)
    assert(not w.a:set_rule("permadeath", true), "it needs a guest's yes")
    w.frames(5)
    assert(#w.b.reqs == 1 and #w.cc.reqs == 1, "both guests are asked")
    assert(w.b:answer_request(w.b.reqs[1].id, yes))
    w.frames(5)
    assert(#w.b.reqs == 0 and #w.cc.reqs == 0 and #w.a.mine == 0, "answered: nobody is left with the question")
    for i, c in ipairs(w.c) do
      assert((c:_rules().permadeath == true) == yes, "the same rule in game " .. i)
      assert(challenge.modified(c.save) == (yes and 1 or 0), ("game %d: modified %d"):format(i, challenge.modified(c.save)))
    end
    -- and a guest's own request that the host accepts counts in the three saves too
    local v = not yes
    assert(w.cc:request_rule("permadeath", v))
    w.frames(5)
    assert(w.a:answer_request(w.a.reqs[1].id, true))
    w.frames(5)
    for i, c in ipairs(w.c) do
      assert((c:_rules().permadeath == true) == v, "asked by a guest: game " .. i)
      assert(challenge.modified(c.save) == (yes and 2 or 1), ("asked by a guest, game %d: modified %d"):format(i, challenge.modified(c.save)))
    end
  end
end

-- the host asks for a locked rule; the two guests answer within the same moment, one no and one yes
function T.two_guests_answer_a_locked_rule_at_once()
  local out = {}
  for _, order in ipairs({ "no first", "yes first" }) do
    local w = trio()
    for _, c in ipairs(w.c) do
      c.screen.where = "game"
      F.set_flag(c.env, K.FLAG_SYS_POKEMON_GET)
    end
    w.frames(10)
    w.a:set_rule("permadeath", true)
    w.frames(5)
    assert(#w.b.reqs == 1 and #w.cc.reqs == 1, "both guests are asked")
    if order == "no first" then
      assert(w.cc:answer_request(w.cc.reqs[1].id, false))
      assert(w.b:answer_request(w.b.reqs[1].id, true))
    else
      assert(w.b:answer_request(w.b.reqs[1].id, true))
      assert(w.cc:answer_request(w.cc.reqs[1].id, false))
    end
    w.frames(10)
    local s = order .. ": rule"
    for i, c in ipairs(w.c) do s = s .. " " .. tostring(c:_rules().permadeath == true) end
    s = s .. " modified"
    for i, c in ipairs(w.c) do s = s .. " " .. challenge.modified(c.save) end
    out[#out + 1] = s
  end
  local all = table.concat(out, " | ")
  assert(all == "no first: rule false false false modified 0 0 0 | yes first: rule true true true modified 1 1 1", all)
end

function T.each_class_goes_where_its_row_says()
  local w = trio()
  local i = #w.relay.log + 1
  w.b:send({ t = "dx", s = "00" }) -- broadcast
  assert(routed(w, "dx", 1, i) == "0,2", "a broadcast reaches both others")
  w.b:send({ t = "kl", p = {} }) -- to the host
  assert(routed(w, "kl", 1, i) == "0", "a checkpoint hello goes to the host only")
  w.b:send({ t = "rq", id = 1, k = "x", v = 1 })
  assert(routed(w, "rq", 1, i) == "0", "a settings request goes to the host")
  w.a:send({ t = "ra", id = 1 * 3 + 2, k = "x", v = 1, ok = true }) -- the host's numbers carry the asker's seat
  assert(routed(w, "ra", 0, i) == "2", "its answer to the asker")
  w.a:send({ t = "rq", id = 5, k = "x", v = 1, lock = true })
  assert(routed(w, "rq", 0, i) == "1,2", "the host's own request asks both guests")
  -- addressed: the seat its session names, else the nearest
  w.cc.sid_seat[77] = 0
  w.cc:send({ t = "tq", s = 77 })
  assert(routed(w, "tq", 2, i) == "0", "a trade message goes to its session's seat")
  F.place_player(w.env[3], 0, 9, 11, 10, 1) -- C stands next to A, three tiles from B
  w.frames(3)
  w.cc.ally = nil
  w.cc:send({ t = "pb", s = 91 })
  assert(routed(w, "pb", 2, i) == "0", "a new pair request goes to the nearest seat (A at 10 and B at 12 from 11: the lowest)")
  assert(w.cc.sid_seat[91] == 0 and w.cc.ally == 0, "the session and the ally are noted")
  F.place_player(w.env[3], 0, 9, 13, 10, 1)
  w.frames(3)
  w.cc:send({ t = "pm", s = 91 })
  assert(routed(w, "pm", 2, i) == "0", "the session's seat, wherever C walked")
  -- deliveries for both: gf names nobody; a ta with k (a menu round) goes to both
  w.a:send({ t = "gf", k = 1, i = 1, n = 1, b = 0 })
  assert(routed(w, "gf", 0, i) == "1,2")
  w.a:send({ t = "ta", k = 3 })
  assert(routed(w, "ta", 0, i) == "1,2")
  -- a barrier: everyone
  w.a:send({ t = "kq", s = 5, id = "0000abcd-1" })
  assert(routed(w, "kq", 0, i) == "1,2")
end

function T.the_nearest_seat_is_on_the_same_map_and_ties_to_the_lowest()
  local ps = peers.table()
  ps[1].present, ps[2].present = true, true
  ps[1].remote = { group = 0, map = 9, x = 20, y = 10 }
  ps[2].remote = { group = 0, map = 9, x = 12, y = 10 }
  assert(peers.nearest(ps, 0, { group = 0, map = 9, x = 10, y = 10 }) == 2)
  ps[2].remote.map = 10
  assert(peers.nearest(ps, 0, { group = 0, map = 9, x = 10, y = 10 }) == 1, "another map is far")
  assert(peers.nearest(ps, 0, nil) == 1, "no position: the lowest")
  ps[1].present = false
  assert(peers.nearest(ps, 0, nil) == 2)
  ps[2].present = false
  assert(peers.nearest(ps, 0, nil) == nil)
end

-- ---- joins and drops ----------------------------------------------------------------------------------------------------

function T.join_in_seat_order_shows_both_others()
  local w = trio()
  for i, c in ipairs(w.c) do
    assert(#c:_trio_present() == 2 and c.partner_present, "client " .. i .. " sees both")
  end
  local pa = w.a.peers
  assert(pa[1].remote and pa[1].remote.x == 12 and pa[2].remote and pa[2].remote.x == 14, "one position per seat")
  F.place_player(w.env[3], 0, 9, 16, 11, 1)
  w.frames(3)
  assert(pa[2].remote.x == 16 and pa[2].remote.y == 11 and pa[1].remote.x == 12, "each seat's own")
  assert(w.a.peers[1].seen == w.b.life and w.a.peers[2].seen == w.cc.life, "the life of each")
end

function T.quick_signals_and_faints_say_whose_they_are()
  local w = trio()
  w.a:set_extras({ hp = true })
  w.frames(10)
  assert(w.b:send_signal(1) and w.cc:send_signal(2))
  w.frames(4)
  assert(w.a.x.sig and w.a.x.sig.n == 2, "two players signal at once and both arrive")
  assert(w.a.x.sig.s == 1 or w.a.x.sig.s == 2, "and the seat is told")
  w.a:_x_on_px({ f = 1 }, 1)
  w.a:_x_on_px({ f = 4 }, 2)
  local v = w.a:x_view()
  assert(v.fs["1"] == 1 and v.fs["2"] == 4, "each seat's count")
  assert(v.peer.s and v.peer.f == v.fs[tostring(v.peer.s)], "the one shown says whose it is")
end

function T.join_with_seat_2_first_is_the_same()
  local w = trio(0, { order = { 2, 1 } })
  assert(#w.b:_trio_present() == 2 and w.b.peers[2].seen == w.cc.life and w.cc.peers[1].seen == w.b.life)
end

function T.the_join_merge_takes_the_union_of_three()
  local ids, k = {}, 0
  for id = 0, policy.FLAGS_COUNT - 1 do
    if policy.flag(id) == 1 then k = k + 1; ids[k] = id end
    if k == 3 then break end
  end
  local w = trio(0, { no_join = true })
  for i = 1, 3 do F.set_flag(w.env[i], ids[i]) end
  assert(w.a:host("127.0.0.1", nil, 3))
  w.frames(1)
  w.join(2, 1); w.frames(3)
  w.join(3, 2); w.frames(20)
  for i = 1, 3 do
    for j = 1, 3 do assert(F.flag(w.env[i], ids[j]) == 1, ("game %d has flag %d"):format(i, ids[j])) end
  end
end

function T.reconcile_many_is_the_same_from_every_seat()
  local fb, vb = flagsync.FLAG_BYTES, flagsync.VAR_BYTES
  local function st(seat, set, var)
    local f = {}
    for i = 1, fb do f[i] = "\0" end
    for _, id in ipairs(set) do
      local b = id // 8 + 1
      f[b] = string.char(f[b]:byte() | (1 << (id % 8)))
    end
    local v = string.rep("\0", vb)
    if var then v = v:sub(1, var[1] * 2) .. string.char(var[2] & 0xFF, var[2] >> 8) .. v:sub(var[1] * 2 + 3) end
    return { seat = seat, flags = table.concat(f), vars = v }
  end
  local one, k = {}, 0
  for id = 0, policy.FLAGS_COUNT - 1 do
    if policy.flag(id) == 1 then k = k + 1; one[k] = id end
    if k == 4 then break end
  end
  local var
  for i = 0, policy.VARS_COUNT - 1 do if policy.var(i) then var = i; break end end
  local s = { st(0, { one[1] }, { var, 1 }), st(1, { one[2], one[3] }, { var, 7 }), st(2, { one[4] }, { var, 3 }) }
  -- every seat ends with the union and the vars of the one furthest on (seat 1: two flags)
  for me = 1, 3 do
    local theirs = {}
    for j = 1, 3 do if j ~= me then theirs[#theirs + 1] = s[j] end end
    local fch, vch = flagsync.reconcile_many(s[me], theirs)
    local want = me == 2 and 2 or 3
    assert(#fch == want, ("seat %d: %d flags"):format(me - 1, #fch))
    if me ~= 2 then assert(#vch == 1 and vch[1][2] == 7, "the furthest's var") else assert(#vch == 0) end
  end
  assert(flagsync.reconcile_many(s[1], { { seat = 1, flags = "x", vars = "y" } }) == nil, "an invalid state")
end

function T.a_guest_drop_leaves_the_other_two_together()
  local w = trio()
  w.drop(3)
  w.frames(3)
  assert(not w.a.peers[2].present and w.a.peers[2].seen == w.cc.life, "C's seat is away, its life kept")
  assert(w.a:_synced() and w.b:_synced(), "A and B play on: an away seat does not pause them")
  assert(not w.a.trade.s and not w.b.trade.s, "no pause")
  w.frames(Coop.RECONNECT_EVERY + 10)
  assert(w.cc.in_room and w.cc.seat == 2 and w.synced(), "C is back in its seat, all together")
end

-- The app of a player was closed: the portal remembers the seat and the join carries it, also when that join has to be tried again
function T.a_join_says_the_seat_the_app_remembers()
  local w = trio()
  local c, sent = w.c[3], {}
  c.send = function(_, m) sent[#sent + 1] = m; return true end
  assert(c:join("AB12", "127.0.0.1", nil, 2))
  assert(sent[1].t == "join" and sent[1].was == 2 and sent[1].seat == nil and c.joining.was == 2)
  assert(c:join("AB12", "127.0.0.1"))
  assert(sent[2].was == nil, "nothing remembered, nothing said")
end

function T.the_host_drop_leaves_the_guests_together()
  local w = trio()
  w.drop(1)
  w.frames(3)
  assert(w.b:_synced() and w.cc:_synced() and not w.b.trade.s, "B and C play on")
  w.frames(Coop.RECONNECT_EVERY + 10)
  assert(w.a.in_room and w.a.seat == 0 and w.a.is_host and w.synced(), "the host back at seat 0")
end

function T.drops_in_any_order_and_back_in_another()
  local w = trio(2)
  w.drop(2); w.frames(2)
  w.drop(3); w.frames(2)
  assert(not w.a:_synced())
  w.join(3, 2); w.frames(10) -- C first (by hand), then B by itself
  assert(w.a:_synced() and w.cc:_synced(), "A and C together while B is away")
  w.frames(Coop.RECONNECT_EVERY + 20)
  assert(w.synced() and w.b.seat == 1 and w.cc.seat == 2)
  ask_save(w.env[2])
  w.frames(60)
  for i = 1, 3 do assert(F.var(w.env[i], SAVE_VAR) == 3, "game " .. i) end
end

function T.both_others_away_pause_the_one_left()
  local w = trio()
  w.drop(2)
  w.drop(3)
  w.frames(3)
  assert(not w.a:_synced() and w.a.trade.s and w.a.trade.s.role == "W", "alone: A waits, as in a duo")
  w.frames(Coop.RECONNECT_EVERY + 20)
  assert(w.synced() and not w.a.trade.s, "both back: A goes on")
end

function T.a_quit_forgets_the_seat_a_drop_keeps_it()
  local w = trio()
  w.drop(2)
  w.frames(2)
  assert(w.a.peers[1].seen, "a drop keeps B's life")
  w.cc:leave()
  w.frames(2)
  assert(w.a.peers[2].seen == nil and not w.a.peers[2].present, "a quit forgets C")
  assert(not w.a:_synced(), "A waits for B, the one that may come back")
end

-- A write held from the room of three (a reset, the recap) is applied once the loaded game is in, even if the player is in a room of
-- two by then: that room keeps no seats, and asking about the writer's stopped the frame.
function T.a_write_held_from_a_room_of_three_survives_the_move_to_a_room_of_two()
  local w = trio(2)
  local V = 0x92
  F.set_var(w.env[1], V, 5)
  w.a.ql_held = { { msg = { t = "flags", f = {}, v = { [tostring(0x4000 + V)] = 6 } }, from = 2, n = 2 } }
  w.a:_trio_joined({ t = "joined", n = 2, room = "OTHER1" })
  assert(not w.a.trio and w.a.peers == nil, "a room of two")
  local got
  w.a._flags_in = function(_, msg) got = msg end
  w.a:_ql_release()
  assert(got and got.v and #w.a.ql_held == 0, "the write held before the move is still applied")
  assert(w.a:_peer_n_of(2) == 0 and not w.a:_peer_goes_back(2), "nothing is known of a seat of the room left")
end

function T.a_seat_with_another_rom_is_left_out_and_the_two_play_on()
  local w = trio(2, { no_join = true })
  w.cc.rom_crc = "0badc0de" -- C runs another image
  assert(w.a:host("127.0.0.1", nil, 3))
  w.frames(1)
  w.join(2, 1); w.frames(3)
  w.join(3, 2); w.frames(10)
  assert(w.a.peers[2].bad == "rom" and w.b.peers[2].bad == "rom" and w.a.peers[1].bad == nil, "C refused, per seat")
  assert(w.a.peer_bad == "rom", "the single partner's verdict is the worst (checkpoints off)")
  assert(w.a:_synced() and w.b:_synced(), "A and B together")
  assert(w.a.remote and w.a.remote.x == 12, "the ghost is B's")
  ask_save(w.env[1])
  w.frames(20)
  assert(w.env[1].saves == 1 and w.env[2].saves == 1 and (w.env[3].saves or 0) == 0, "A and B save, C is not asked to")
end

-- ---- the joint save -----------------------------------------------------------------------------------------------------

function T.three_save_at_once()
  local w = trio(2)
  ask_save(w.env[1])
  w.frames(20)
  for i = 1, 3 do
    assert(w.env[i].saves == 1 and F.var(w.env[i], SAVE_VAR) == 3, "game " .. i .. " saved as joint save 3")
  end
  assert(w.a.peers[1].n == 3 and w.a.peers[2].n == 3 and w.b.peer_n == 3)
  assert(w.a.sv_lead == nil)
end

function T.a_guest_coordinates_too()
  local w = trio(2)
  ask_save(w.env[3])
  w.frames(60)
  for i = 1, 3 do assert(w.env[i].saves == 1 and F.var(w.env[i], SAVE_VAR) == 3, "game " .. i) end
end

function T.two_save_while_one_is_away_and_the_third_comes_back()
  local w = trio(2)
  ask_save(w.env[1])
  w.frames(20)
  w.drop(3)
  w.frames(3)
  ask_save(w.env[1]) -- A and B save without C
  w.frames(20)
  assert(w.env[1].saves == 2 and w.env[2].saves == 2 and w.env[3].saves == 1, "the two present saved")
  assert(F.var(w.env[1], SAVE_VAR) == 4 and F.var(w.env[2], SAVE_VAR) == 4 and F.var(w.env[3], SAVE_VAR) == 3)
  w.frames(Coop.RECONNECT_EVERY + 20)
  assert(w.synced(), "C rejoins: together")
  for i = 1, 3 do assert(not w.c[i].must_reload, "nobody goes back: no game was loaded") end
  ask_save(w.env[2]) -- the next joint save numbers past both
  w.frames(60)
  for i = 1, 3 do assert(F.var(w.env[i], SAVE_VAR) == 5, "game " .. i .. " at 5") end
end

function T.the_guests_save_while_the_host_is_away()
  local w = trio(2)
  w.drop(1)
  w.frames(3)
  ask_save(w.env[2])
  w.frames(20)
  assert(w.env[2].saves == 1 and w.env[3].saves == 1 and (w.env[1].saves or 0) == 0)
  assert(F.var(w.env[2], SAVE_VAR) == 3 and F.var(w.env[3], SAVE_VAR) == 3)
end

-- The coordinator's "go" is lost for both others because its own link goes: they owe the same save, and had asked for it in the
-- same frame, each refusing the other, for ever
function T.a_save_two_games_missed_is_made_once_the_third_is_back()
  local w = trio(3)
  local handle, cut = w.relay.handle, false
  w.relay.handle = function(s, m)
    if m.t == "sg" and not cut then cut = true; return end
    return handle(s, m)
  end
  ask_save(w.env[1])
  for _ = 1, 90 do if cut then break end; w.frames(1) end
  assert(cut, "A said go")
  w.drop(1)
  w.frames(2500)
  local n = F.var(w.env[1], SAVE_VAR)
  assert(n >= 4 and F.var(w.env[2], SAVE_VAR) == n and F.var(w.env[3], SAVE_VAR) == n, "the three hold the same joint save")
  assert(not w.b.trade.owed and not w.cc.trade.owed, "nothing owed")
end

function T.a_follower_that_leaves_mid_save_cancels_it_for_all()
  local w = trio(2)
  ask_save(w.env[1])
  w.frames(1) -- A asked ("sv"); neither has answered
  assert(w.a.sv_lead and w.a.sv_lead.need[1] and w.a.sv_lead.need[2] and w.a.sv_lead.left == 2, "the go waits for B and C")
  w.drop(3)
  w.frames(10)
  assert(w.a.native_save == nil and w.env[1].mem.read8(mailbox.ADDR + mailbox.OFF.SV_STATE) ~= mailbox.SV.ASK, "A's save cancelled")
  assert((w.env[1].saves or 0) == 0 and (w.env[2].saves or 0) == 0, "nobody saved")
  assert(w.b.trade.last and w.b.trade.last.result == "unsaved", "B let go")
  w.frames(10)
  ask_save(w.env[1]) -- asked again: the two still here save
  w.frames(20)
  assert(w.env[1].saves == 1 and w.env[2].saves == 1 and F.var(w.env[1], SAVE_VAR) == 3)
end

function T.a_follower_that_cannot_cancels_it_for_the_other()
  local w = trio(2)
  w.cc.trade.s = { sid = 1, role = "R", inbox = {} } -- C is busy (a session of its own)
  ask_save(w.env[1])
  w.frames(20)
  w.cc.trade.s = nil
  assert((w.env[1].saves or 0) == 0 and (w.env[2].saves or 0) == 0 and (w.env[3].saves or 0) == 0, "nobody saved")
  assert(w.b.trade.last and w.b.trade.last.result == "unsaved", "B let go")
end

-- Crossing asks no longer both cancel. Three portal windows on one PC each read every pad,
-- so one START > SAVE asks in every game at once; a strict "busy" refused every save. The lowest seat that asks now leads (the
-- host's ask wins), the other askers join it, and a free seat waits a few frames (SV_GATHER) and follows the lowest ask.
function T.crossing_saves_the_lowest_seat_leads()
  local w = trio(2)
  ask_save(w.env[1])
  ask_save(w.env[2])
  w.frames(40)
  for i = 1, 3 do
    assert(w.env[i].saves == 1 and F.var(w.env[i], SAVE_VAR) == 3, "A and B crossing: game " .. i .. " saved as joint save 3")
  end
  w.frames(10)
  for i = 1, 3 do ask_save(w.env[i]) end
  w.frames(40)
  for i = 1, 3 do
    assert(w.env[i].saves == 2 and F.var(w.env[i], SAVE_VAR) == 4, "all three crossing: game " .. i .. " saved as joint save 4")
  end
  w.frames(10)
  ask_save(w.env[2])
  ask_save(w.env[3])
  w.frames(40)
  for i = 1, 3 do
    assert(w.env[i].saves == 3 and F.var(w.env[i], SAVE_VAR) == 5, "B and C crossing: game " .. i .. " saved as joint save 5")
  end
end

-- The two asks of a crossing can leave frames apart (a language whose save message prints at another pace, a network's jitter):
-- B's ask reaches the free seat C, and A's, the lower seat, 20 frames later. C keeps waiting for a lower ask (SV_GATHER) and so
-- follows A's, not B's; before, it followed B's and answered A's with "busy", which cancelled the save for all three.
function T.crossing_asks_that_leave_frames_apart_still_lead_by_the_lowest_seat()
  local w = trio(2)
  -- seat 0's line is slow: what it sends reaches the others 24 frames late, while seat 1's ask arrives at once
  local sock, send, held = w.c[1].sock, w.c[1].sock.send, {}
  function sock:send(line) held[#held + 1] = { at = 24, line = line }; return #line end
  local function release()
    for i = #held, 1, -1 do
      held[i].at = held[i].at - 1
      if held[i].at <= 0 then send(sock, held[i].line); table.remove(held, i) end
    end
  end
  ask_save(w.env[1])
  ask_save(w.env[2])
  for _ = 1, 90 do release(); w.frames(1) end
  for i = 1, 3 do
    assert(w.env[i].saves == 1 and F.var(w.env[i], SAVE_VAR) == 3, "seats 0 and 1 ask, seat 0's ask 24 frames late: game " .. i .. " saved as joint save 3")
  end
end

-- ---- the life rule per peer ---------------------------------------------------------------------------------------------

function T.a_reset_sends_both_others_back()
  local w = trio(3)
  w.frames(5)
  reset(w.env[2])
  w.frames(5)
  continue(w.env[2])
  w.frames(70)
  assert(w.a.must_reload and w.cc.must_reload, "A and C went on after save 3 with B: both go back")
  for _, i in ipairs({ 1, 3 }) do
    reset(w.env[i]); w.frames(5); continue(w.env[i])
  end
  w.frames(80)
  assert(w.synced() and not w.a.must_reload and not w.cc.must_reload, "all three from save 3, together")
end

-- B is in a battle, so C's story snapshot waits there with what A had just given C; A resets without saving. C is sent back
-- and so is B: the waiting snapshot (and any C sends until it has loaded) is the story of a game that is being thrown away
function T.a_waiting_snapshot_of_a_seat_sent_back_is_not_applied_to_the_loaded_save()
  local w = trio(3)
  local met = policy.named.FLAG_BADGE01_GET
  w.frames(30)
  w.env[2].mem.write32(A.gMain + 4, 0x08000001) -- B in a battle
  F.set_flag(w.env[1], met)
  w.frames(30)
  assert(F.flag(w.env[3], met) == 1, "C has the badge from A")
  w.cc.state_due = true
  w.frames(10)
  assert(w.b.peers[2] and w.b.peers[2].state, "C's snapshot waits in B")
  reset(w.env[1]); w.frames(5)
  F.clear_flag(w.env[1], met) -- A's save lacks it
  w.frames(30)
  continue(w.env[1]); w.frames(70)
  assert(w.b.must_reload and w.cc.must_reload, "B and C go back")
  w.cc.state_due = true -- a hello (someone reconnecting) asks C for its story again, before C has loaded
  w.frames(10)
  F.clear_flag(w.env[2], met); F.clear_flag(w.env[3], met) -- their saves lack it
  reset(w.env[2]); reset(w.env[3]); w.frames(5)
  continue(w.env[2]); continue(w.env[3]); w.frames(120)
  assert(F.flag(w.env[2], met) == 0, "the lost story did not come into B's loaded save")
  assert(F.flag(w.env[1], met) == 0, "nor into A's")
  assert(F.flag(w.env[3], met) == 0, "nor back into C's")
end

function T.a_seat_that_loads_a_save_the_others_passed_sends_nobody_back()
  local w = trio(2)
  w.drop(3)
  w.frames(3)
  ask_save(w.env[1]) -- A and B: joint save 3, C away (still at 2)
  w.frames(20)
  reset(w.env[3]); w.frames(5); continue(w.env[3]) -- C, away, loads its save 2
  w.frames(70)
  w.frames(Coop.RECONNECT_EVERY + 20)
  assert(w.cc.in_room, "C is back")
  assert(not w.a.must_reload and not w.b.must_reload, "A and B saved past what they did with C: they keep their games")
  assert(w.synced(), "together")
end

function T.the_rule_per_peer()
  local p = { seen = "aaaa", with = { mine = 3, theirs = 3 } }
  local me = { clean = false, ingame = true, n = 3 }
  assert(peers.must_go_back(p, "bbbb", 3, me), "the peer came back to our last joint save")
  assert(not peers.must_go_back(p, "aaaa", 3, me), "the same life")
  assert(not peers.must_go_back(p, "bbbb", 4, me), "the peer loaded a later save (saved without this one)")
  assert(not peers.must_go_back(p, "bbbb", 3, { clean = false, ingame = true, n = 4 }), "this one saved since (with the other)")
  assert(not peers.must_go_back({ seen = "aaaa" }, "bbbb", 3, me), "never together in this life")
  assert(not peers.must_go_back(p, "bbbb", 3, { clean = true, ingame = true, n = 3 }), "clean: nothing done since the load")
  assert(not peers.must_go_back({ with = p.with }, "bbbb", 3, me), "never seen")
end

-- ---- deliveries ---------------------------------------------------------------------------------------------------------

function T.a_delivery_reaches_both_numbered_for_each()
  local w = trio()
  local G, K = mailbox.GIFT, syms.const
  F.gift_note(w.env[2], G.ADD, K.ITEM_HM01, 0, 1, 3)
  w.frames(10)
  assert(#(w.env[1].gifts or {}) == 1 and #(w.env[3].gifts or {}) == 1, "both others got B's delivery")
  assert(#(w.env[2].gifts or {}) == 0)
  assert(w.a.gift_last == 1 and w.cc.gift_last == 1, "each receiver's own id")
  F.gift_note(w.env[3], G.ADD, K.ITEM_HM01, 0, 1, 3)
  w.frames(10)
  assert(w.a.gift_last == 2 and w.b.gift_last == 1, "A's second, B's first")
end

function T.a_reload_drops_only_that_senders_queued_deliveries()
  local w = trio()
  w.a.gift_q = { { msg = { from = 1, b = 0 } }, { msg = { from = 2, b = 0 } }, { msg = { from = 1, b = 5 } } }
  w.a:_trio_on_hi({ l = "feedbeef", n = 0, f = true, g = true }, 1)
  assert(#w.a.gift_q == 1 and w.a.gift_q[1].msg.from == 2, "B's dropped, C's kept")
end

-- ---- checkpoints keyed by the trio --------------------------------------------------------------------------------------

function T.the_shared_ids_are_those_every_present_guest_has()
  local w = trio()
  local a = w.a
  a.cp = { shared = function(_, p, theirs)
    local out = {}
    for _, i in ipairs(theirs[p] or {}) do out[i] = true end
    return out
  end }
  a.cp_pair = "0000abcd"
  a.cp_guests[1] = { p = { ["0000abcd"] = { "0000abcd-1", "0000abcd-2" } } }
  a.cp_guests[2] = { p = { ["0000abcd"] = { "0000abcd-2", "0000abcd-3" } } }
  local ids = a:_trio_cp_both()
  assert(#ids == 1 and ids[1] == "0000abcd-2" and a.cp_peer_seq == 3, "the intersection, the highest number")
  a.peers[2].present = false
  ids = a:_trio_cp_both()
  assert(#ids == 2, "C away: B's")
end

function T.a_take_waits_for_every_guest()
  local g = peers.gather(9, { 1, 2 })
  assert(not peers.gather_add(g, 1) and not peers.gather_add(g, 1), "one of two, twice")
  assert(not peers.gather_add(g, 0), "a seat not asked")
  assert(peers.gather_add(g, 2) and g.left == 0)
end

-- ---- rules, run, achievements, the gate ---------------------------------------------------------------------------------

function T.soul_link_is_off_in_a_trio_only()
  local w = trio()
  w.a.pair.rules = { soul_link = true }
  assert(w.a:_rules().soul_link == false, "a trio")
  local d = Coop.new(F.rom_env())
  d.pair.rules = { soul_link = true }
  assert(d:_rules().soul_link == true, "a duo keeps it")
end

function T.the_seats_are_1_2_3_in_the_run_record()
  local w = trio()
  assert(w.a:_run_seat() == 1 and w.b:_run_seat() == 2 and w.cc:_run_seat() == 3)
end

function T.the_achievements_partner_bit_is_either_partners()
  local w = trio()
  w.a.peers[1].pc, w.a.peers[2].pc = 0, 1
  assert(w.a:_trio_pc() == 1, "one assisted: assisted")
  w.a.peers[2].pc = 0
  assert(w.a:_trio_pc() == 0)
  w.a.peers[2].pc = nil
  assert(w.a:_trio_pc() == nil, "one unknown: unknown")
  w.a:_handle({ t = "ac", c = 1, from = 2 })
  assert(w.a.x.pc == 1, "C's assisted bit reaches the achievements")
end

function T.soul_link_achievements_are_void_in_a_trio()
  local achieve = require("lib.achieve")
  local src = io.open(LIB .. "achieve.lua"):read("a")
  assert(src:find('chal%("chal_soul_link", "soul_link", { room = true, duo = true }%)'), "the Soul Link row is a duo's")
  assert(src:find("rule.duo and f.ctx.trio"), "and void in a trio")
  assert(achieve)
end

function T.a_guest_takes_the_hosts_run_digest_only()
  local w = trio()
  local c = w.cc
  c.peers[0].dg = { value = 0x11111111, late = false }
  c.peers[1].dg = { value = 0x22222222, late = false }
  local got
  local runrec -- the module lib/coop.lua holds (another test file may have reloaded lib.*)
  for i = 1, 255 do
    local name, v = debug.getupvalue(c._digest_write, i)
    if name == nil then break end
    if name == "runrec" then runrec = v end
  end
  local set, of = runrec.set_digest, runrec.digest_of
  runrec.set_digest = function(_, _, late, v) got = { late = late, v = v } end
  runrec.digest_of = function() return 0 end
  c.run_saw_fresh = true
  c:_digest_write(c.save)
  runrec.set_digest, runrec.digest_of = set, of
  assert(got and got.v == 0x11111111, "the host's, never the other guest's")
end

function T.an_absent_seat_counts_as_far()
  local w = trio()
  local pos = { group = 0, map = 9, x = 10, y = 10 }
  assert(w.a:_trio_gate(pos, 8) == 0, "both near: open")
  w.a.peers[2].remote = { group = 0, map = 9, x = 40, y = 10 }
  assert(w.a:_trio_gate(pos, 8) == 1, "one far: shut")
  w.a.peers[2].remote = { group = 0, map = 9, x = 12, y = 10 }
  w.a.peers[2].present = false
  assert(w.a:_trio_gate(pos, 8) == 1, "one away: shut (T.5)")
end

-- Two ghosts. A seat keeps the same ghost slot for the whole session, and the slots are a bijection per game.
function T.ghost_slots_follow_the_seat_and_are_stable()
  for me = 0, 2 do
    local seen = {}
    for s = 0, 2 do
      if s ~= me then
        local k = peers.ghost_slot(me, s)
        assert(k == 1 or k == 2, "a slot is 1 or 2")
        assert(not seen[k], "two seats on one ghost")
        seen[k] = true
        assert(peers.ghost_seat(me, k) == s, "ghost_seat is the inverse")
      end
    end
    assert(peers.ghost_seat(me, 3) == nil)
  end
  assert(peers.ghost_slot(0, 1) == 1 and peers.ghost_slot(0, 2) == 2, "the host: guest 1 first, guest 2 second")
  assert(peers.ghost_slot(1, 0) == 1 and peers.ghost_slot(1, 2) == 2)
  assert(peers.ghost_slot(2, 0) == 1 and peers.ghost_slot(2, 1) == 2)
  assert(mailbox.is_ghost(0xF1) and mailbox.is_ghost(0xF2) and mailbox.is_ghost(mailbox.FOLLOWER_LOCAL_ID) and mailbox.is_ghost(mailbox.FOLLOWER2_LOCAL_ID) and not mailbox.is_ghost(0xF4) and not mailbox.is_ghost(1))
end

function T.a_spawn_names_its_ghost_and_never_leaves_a_stale_one()
  local w = trio()
  local box = w.a.box
  box:send({ cmd = mailbox.CMD.SPAWN, gfx = 1, x = 1, y = 1, elev = 0, dir = 1, lid = mailbox.GHOST2_LOCAL_ID })
  assert(box:u8("CMD_LID") == mailbox.GHOST2_LOCAL_ID)
  box:set_u8("CMD", 0)
  box:send({ cmd = mailbox.CMD.SPAWN, gfx = 1, x = 1, y = 1, elev = 0, dir = 1 })
  assert(box:u8("CMD_LID") == mailbox.PARTNER_LOCAL_ID, "a spawn without a lid is the first ghost")
end

-- Three players: the Menu's "not answering" is about the worst partner, the other one still being heard.
function T.one_quiet_seat_of_three_makes_the_room_quiet()
  local w = trio()
  w.frames(Coop.PEER_SILENCE + 60)
  assert(not w.a:partner_quiet())
  w.a.peers[2].last = w.a.frame - Coop.PEER_SILENCE - 1
  assert(w.a:partner_quiet(), "seat 2 is not heard, seat 1 is")
  w.a.aways = { [2] = { due = 0 } }
  assert(not w.a:partner_quiet(), "seat 2 said it is away")
end

-- The asker of a story scene leaves while the asked player is in a menu, the third one still in the room: the request goes with
-- the asker. Back in the field nobody walks to it or holds still for a "go" nobody sends.
function T.a_scene_request_goes_with_the_seat_that_asked_for_it()
  local w = trio()
  w.env[2].mem.write32(A.gMain + 4, 0x08000001) -- B opens a menu
  F.field_start(w.env[1], 0x081E811F) -- a story script
  w.frames(6)
  assert(w.b.ls_in and w.b.ls_in.from == 0, "B holds A's request")
  w.drop(1); w.frames(2)
  w.env[2].mem.write32(A.gMain + 4, A.CB2_Overworld | 1); w.frames(30)
  assert(w.b.ls_in == nil, "A's request left with A, not " .. tostring(w.b.ls_in and w.b.ls_in.state))
  assert(w.env[2].mem.read8(A.sLockFieldControls) == 0, "and nothing holds B")
end

-- The only friend missing from a story moment has left the room: the one standing here is not invited to come
function T.no_invitation_when_the_only_missing_seat_is_away()
  local w = trio()
  w.drop(3); w.frames(3)
  w.a.gate_miss, w.a.real_gate = { 2 }, 1
  w.a:_invite_send(w.a.peers[1].remote, 5)
  w.frames(3)
  assert(w.b.invite_in == nil, "the player already here is not invited")
  assert(w.a.invite_out == nil, "nothing pending: the absent one is invited once back")
end

-- "Ask first" with three players: two press into the same story door, the third answers once and both go on
local function two_ask_the_third()
  local w = trio()
  local at = { group = 0, map = 9, x = 12, y = 9 }
  w.a:_invite_send(at, 0x08123456, true); w.frames(3)
  assert(w.cc.invite_in and w.cc.invite_in.from == 0, "C is asked by A")
  w.b:_invite_send(at, 0x08123456, true); w.frames(3)
  assert(w.a.invite_in == nil and w.b.invite_in == nil, "A and B have answered each other")
  assert(w.a.invite_out and not w.a.invite_out.ok and w.b.invite_out and not w.b.invite_out.ok, "both still wait for C")
  return w
end

function T.one_go_answers_the_two_who_asked_about_the_same_moment()
  local w = two_ask_the_third()
  assert(w.cc:invite_answer(true)); w.frames(3)
  assert(w.a.invite_out.ok, "A goes on")
  assert(w.b.invite_out.ok, "B goes on")
  assert(w.cc.invite_in == nil, "nothing left to answer")
end

function T.the_first_question_comes_back_when_the_second_asker_walks_away()
  local w = two_ask_the_third()
  w.b:_invite_clear("away"); w.frames(3)
  assert(w.cc.invite_in and w.cc.invite_in.from == 0, "A's question is still there")
  assert(w.cc:invite_answer(false)); w.frames(3)
  assert(w.a.invite_out == nil, "A is told: later")
end

-- A request with a number no game could send is refused, and nothing of it reaches the game
function T.a_pair_request_out_of_range_is_refused()
  local w = trio()
  local sent = {}
  w.a.send = function(_, m) sent[#sent + 1] = m end
  for k, bad in ipairs({ { a = 70000, b = 0, tid = 5 }, { a = 1, b = -1, tid = 5 }, { a = 1, b = 0, tid = 1 << 40 } }) do
    bad.t, bad.s = "pb", k
    w.a:_on_pair_request(bad, 1)
    assert(sent[k] and sent[k].t == "pb_no" and sent[k].why == "invalid request", "refused: " .. k)
    assert(not w.a.pair:busy(), "no battle: " .. k)
  end
  -- the same for the trainer id in the answer to this game's own request
  local begun = false
  w.a._pair_begin = function() begun = true end
  w.a.pb_request = { sid = 9, a = 1, b = 0, role = 1, tries = 0 }
  w.a:_handle({ t = "pb_ok", s = 9, tid = 1 << 40, from = 1 })
  assert(w.a.pb_request == nil and not begun, "the answer is taken, the battle is not begun")
  w.a.pb_request = { sid = 10, a = 1, b = 0, role = 1, tries = 0 }
  w.a:_handle({ t = "pb_ok", s = 10, tid = 7, from = 1 })
  assert(begun, "a good id begins it")
end

-- A party of one in the fake RAM, with this much HP
local function lead(env, pid, hp)
  local m, at = env.mem, A.gPlayerParty
  m.write8(A.gPlayerPartyCount, 1)
  m.write32(at, pid); m.write8(at + 19, 2); m.write16(at + 86, hp); m.write16(at + 88, 100)
end

local function hp_of(c) local v = c:x_view(); return v and v.peer and v.peer.hp and v.peer.hp[1] end

function T.one_seats_extras_wish_does_not_replace_the_others()
  local w = trio()
  lead(w.env[2], 2, 50)
  w.a:set_extras({ hp = true }); w.frames(70)
  assert(hp_of(w.a) == 50, "the counterpart's HP arrived: " .. tostring(hp_of(w.a)))
  w.cc:set_extras({ pr = true }); w.frames(70) -- another seat wants something else
  lead(w.env[2], 2, 40); w.frames(70)
  assert(hp_of(w.a) == 40, "still sent after the third player's wish: " .. tostring(hp_of(w.a)))
end

function T.the_extras_shown_are_one_partners_not_a_mix_of_both()
  local w = trio()
  lead(w.env[2], 2, 50); lead(w.env[3], 3, 70)
  w.a:set_extras({ hp = true }); w.frames(70)
  local mine = w.a:_trio_counterpart() == 1 and 2 or 3
  local other = 5 - mine
  local shown = hp_of(w.a)
  assert(shown == (mine == 2 and 50 or 70), "the counterpart's: " .. tostring(shown))
  lead(w.env[other], other, 9); w.frames(70)
  assert(hp_of(w.a) == shown, "the other seat's party does not take its place: " .. tostring(hp_of(w.a)))
end

function T.a_seat_that_comes_back_learns_this_games_wishes()
  local w = trio()
  lead(w.env[2], 2, 50); lead(w.env[3], 3, 70)
  w.a:set_extras({ hp = true, ff = 4 }); w.frames(70)
  w.drop(2); w.frames(20); w.join(2, 1); w.frames(70)
  assert(w.b.x.pw.h, "the seat that came back was told what this one wants")
  assert(w.b.peers[0].ff == 4, "and its fast-forward choice: " .. tostring(w.b.peers[0].ff))
end

-- Each guest numbers its own settings requests from 1: the host's answer goes to the seat that asked for that setting.
function T.two_guests_settings_requests_are_answered_each_to_its_asker()
  local w = trio()
  assert(w.b:request_rule("seen", "shared"))
  w.frames(3)
  assert(w.cc:request_rule("exp", "half"))
  w.frames(3)
  assert(#w.a.reqs == 2, "the host has both: " .. #w.a.reqs)
  assert(w.a:answer_request(w.a.reqs[1].id, false))
  w.frames(5)
  assert(#w.b.mine == 0 and w.b.answer and w.b.answer.k == "seen", "the first asker has its answer")
  assert(#w.cc.mine == 1 and not w.cc.answer, "the other one still waits for its own")
end

-- Both guests ask for the same setting: neither request replaces the other, so both askers get an answer.
function T.two_guests_asking_for_the_same_setting_both_get_an_answer()
  for _, accept in ipairs({ true, false }) do
    local w = trio()
    assert(w.b:request_rule("exp", "half"))
    w.frames(3)
    assert(w.cc:request_rule("exp", "half"))
    w.frames(3)
    assert(#w.a.reqs == 2, "the host has both: " .. #w.a.reqs)
    assert(w.a:answer_request(w.a.reqs[1].id, accept))
    w.frames(30)
    if not accept then
      assert(#w.a.reqs == 1, "the second still waits for the host")
      assert(w.a:answer_request(w.a.reqs[1].id, false))
      w.frames(5)
    end
    assert(#w.a.reqs == 0, "nothing left for the host")
    assert(#w.b.mine == 0 and w.b.answer and w.b.answer.ok == accept, "the first asker has its answer")
    assert(#w.cc.mine == 0 and w.cc.answer and w.cc.answer.ok == accept, "the second too")
  end
end

-- A request does not outlive its asker: the host cannot accept a setting for a seat that left or dropped, and that seat
-- does not come back with a request nobody has any more.
function T.a_seat_that_goes_takes_its_settings_request_with_it()
  for _, how in ipairs({ "drop", "leave" }) do
    local w = trio()
    assert(w.b:request_rule("seen", "shared"))
    w.frames(3)
    assert(w.cc:request_rule("exp", "half"))
    w.frames(3)
    assert(#w.a.reqs == 2)
    if how == "drop" then w.drop(2) else w.b:leave() end
    w.frames(5)
    assert(#w.a.reqs == 1 and w.a.reqs[1].k == "exp", how .. ": only the request of the seat still here: " .. #w.a.reqs)
    assert(#w.b.mine == 0, how .. ": the seat that went waits for nothing")
    assert(#w.cc.mine == 1, how .. ": the other one still waits")
  end
end

-- A seat that leaves takes its battle with it: the panel watching it closes while the third player stays.
function T.watching_a_seat_that_leaves_closes_the_panel()
  local w = trio()
  w.a:_on_bs({ t = "bs", k = "no" }, 1)
  w.a.watching = 1
  assert(w.a:watch_view(), "the panel is open")
  w.drop(2)
  w.frames(5)
  assert(w.a.partner_present, "the third is still here")
  assert(w.a:watch_view() == nil and not (w.a.bs_peer and w.a.bs_peer[1]), "nothing of the seat that left is shown or offered")
end

-- Every game sends "pk" all the time: the third player's, idle, says nothing about the game the pair battle is with.
function T.the_third_players_heartbeats_do_not_end_the_pair_battle()
  local w = trio()
  local lost
  w.a._pair_lost = function() lost = true end
  w.a.pair.state, w.a.pair.o, w.a.sid_seat[77] = "battle", { sid = 77, id = 0 }, 1
  for _ = 1, 100 do w.a:_handle({ t = "pk", from = 2 }) end
  assert(not lost, "seat 2 is not in this battle")
  for _ = 1, 100 do w.a:_handle({ t = "pk", from = 1 }) end
  assert(lost, "the battle's own partner, out of it for 10 s, still ends it")
end

-- The seat this game was paired with drops in a shared scene: the answer the third already gave at the menu is kept
function T.a_paired_seat_that_drops_leaves_the_third_seat_s_answer_at_a_shared_menu()
  local SCR = require("lib.screen").A
  local w = trio()
  for i = 1, 3 do
    local m, t = w.env[i].mem, SCR.gTasks + 3 * 0x28
    m.write8(A.sGlobalScriptContextStatus, 1); m.write8(A.sLockFieldControls, 1); m.write32(SCR.ctx + 8, 0x08200000)
    m.write32(t, SCR.Task_HandleYesNoInput); m.write8(t + 4, 1); m.write16(t + 12, 5); m.write8(SCR.sMenu + 2, 0)
    w.c[i].scene = { p = 0x08200000, sid = 1, state = "shared", role = i == 1 and "lead" or "follow" }
  end
  w.frames(3)
  local function press(i) w.c[i].screen:filter(0); w.c[i].screen:filter(1); w.frames(3) end
  w.a.ally = 1
  press(3)
  w.drop(2)
  for _ = 1, 900 do
    if w.synced() then break end
    w.frames(1)
  end
  w.frames(30)
  press(2); press(1)
  w.frames(30)
  for i = 1, 3 do assert(not w.c[i].screen.waiting, "seat " .. (i - 1) .. " waits for ever at the menu") end
end

-- A request or its answer lost with the host's connection: the guest's does not stay waiting for ever
function T.a_settings_request_lost_with_the_host_s_connection_does_not_wait_for_ever()
  for _, lost in ipairs({ "rq", "ra" }) do
    local w = trio()
    local handle = w.relay.handle
    w.relay.handle = function(s, m) if m.t ~= lost then return handle(s, m) end end
    assert(w.b:request_rule("seen", "shared"))
    w.frames(5)
    if lost == "ra" then w.a:answer_request(w.a.reqs[1].id, false); w.frames(5) end
    assert(#w.b.mine == 1, lost .. ": waiting")
    w.relay.handle = handle
    w.drop(1)
    w.frames(900)
    assert(w.synced(), "back together")
    assert(#w.b.mine == 0, lost .. ": the guest waits for ever for an answer")
  end
end

-- A and B crossed at once, each taking C along: B follows A (the lower seat), so C goes with A in whichever order the two arrive
function T.two_crossings_at_once_take_the_third_with_the_one_that_leads()
  local function sf(from, g, m, lh)
    local eight = { 0, 0, 0, 0, 0, 0, 0, 0 }
    return { t = "sf", from = from, g0 = 0, m0 = 9, g = g, m = m, w = 1, x = 1, y = 1, dw = eight, ew = eight, lh = lh, ls = lh and { 0, 1, 2 } or nil }
  end
  for _, order in ipairs({ { 0, 1 }, { 1, 0 } }) do
    local c = trio().cc
    for _, s in ipairs(order) do c:_on_follow(sf(s, 1, s, true)) end
    assert(c.follow_in.from == 0, "C goes with A, order " .. table.concat(order, " "))
  end
  local c = trio().cc -- a story crossing goes before a leash one
  c:_on_follow(sf(1, 1, 1, nil)); c:_on_follow(sf(0, 1, 0, true))
  assert(c.follow_in.from == 1, "C follows B's story crossing")
  c = trio().cc -- C is already on its way with A when B's older crossing arrives
  local pos = c.save:position()
  local late = sf(1, 1, 1, true)
  late.g0, late.m0 = pos.group, pos.map
  c:_on_follow(sf(0, 1, 0, true))
  assert(c:_follow_start(pos), "C follows A")
  c:_on_follow(late)
  assert(c.follow_in == nil, "B's crossing, made from the map C is leaving, is not followed")
  c.follow, c.frame = nil, c.frame + 5000
  c:_on_follow(late)
  assert(c.follow_in and c.follow_in.from == 1, "a crossing made later is")
  c = trio().cc -- the same player crossing again: the newest counts
  c:_on_follow(sf(0, 1, 0, true)); c:_on_follow(sf(0, 1, 3, true))
  assert(c.follow_in.m == 3, "A's newest crossing")
end

-- What is the remaining partner's stays when the ally leaves
function T.the_allys_leaving_keeps_what_the_other_seat_said()
  local w = trio()
  local a = w.a
  a.ally = 1
  a.invite_in = { s = 5, go = false, from = 2 }
  a.follow_in = { from = 2 }
  a.screen.pp.k = { [1] = { by = { [1] = true, [2] = true } } }
  a:_handle({ t = "peer_left", seat = 1, quit = true })
  assert(a.partner_present, "C is still here")
  assert(a.invite_in and a.invite_in.from == 2, "C's invitation stays")
  assert(a.follow_in and a.follow_in.from == 2, "C's crossing stays")
  local q = a.screen.pp.k and a.screen.pp.k[1]
  assert(q and q.by[2] and not q.by[1], "C's press stays, B's goes")
end

function T.an_invitation_goes_through_when_the_seat_it_still_lacked_leaves()
  local w = trio()
  local a = w.a
  a.invite_out = { s = 5, need = { [1] = true, [2] = true }, oks = { [2] = true }, ask = true, who = "x" }
  local said = {}
  a.notify = function(_, t) said[#said + 1] = t end
  a:_handle({ t = "peer_left", seat = 1, quit = true })
  assert(a.invite_out and a.invite_out.ok, "everyone left had said Go")
  -- the story waits for the one who left, so nobody may be told to go on
  assert(#said == 1 and said[1]:find("Player 2", 1, true), "only that Player 2 left: " .. table.concat(said, " | "))
end

function T.crossed_moments_tell_a_trio_too()
  local w = trio()
  local a = w.a
  local pos = { g = 0, m = 9, x = 10, y = 10 }
  a.peers[1].remote = { g = 0, m = 9, x = 40, y = 40 }
  a.invite_out = { s = 5, need = { [1] = true }, oks = {}, at = pos }
  a.invite_in = { s = 6, go = false, from = 1 }
  local said = {}
  a.notify = function(_, t) said[#said + 1] = t end
  a:_invite_tick(pos)
  a:_invite_tick(pos)
  assert(#said == 1 and said[1]:find("Player 2", 1, true), "told once, naming the inviter: " .. tostring(said[1]))
end

-- The indicator and an invitation's zone are of the player the line names, not of the nearest one.
function T.the_indicator_points_at_the_player_it_names()
  local w = trio()
  local a = w.a
  a:set_hint_mode("always")
  F.place_player(w.env[2], 0, 9, 40, 10, 1) -- B, the nearest, to the right
  F.place_player(w.env[3], 0, 9, 10, 80, 1) -- C, further, below
  w.frames(5)
  local east = a.view.hint
  assert(east and east.who == "Player 2", "the nearest one: " .. tostring(east and east.who))
  local right = east.dir
  a.invite_in = { s = 5, go = true, from = 2 }
  w.frames(3)
  local h = a.view.hint
  assert(h.who == "Player 3" and a.view.invite.who == "Player 3", "the inviter is named: " .. tostring(h.who))
  assert(h.dir ~= right, "and the arrow goes to the inviter, not to the nearest: " .. tostring(h.dir))
  a.invite_in, a.ally = nil, 2
  w.frames(3)
  h = a.view.hint
  assert(h.who == "Player 3" and h.dir ~= right, "the seat of the exchange, its own direction: " .. tostring(h.dir))
end

-- A guest's request to load: the question names who asked, the no goes to that seat only, and it leaves with that seat.
function T.a_load_request_belongs_to_the_seat_that_asked()
  local w = trio()
  local a = w.a
  local id = "0000abcd-1"
  a.cp = { find = function() return { t = 0, place = "" }, nil end }
  a.cp_both = { [id] = true }
  local said = {}
  a.notify = function(_, t) said[#said + 1] = t end
  a:_handle({ t = "kw", op = "load", id = id, from = 2 })
  assert(a.cp_req, "asked")
  assert(said[#said]:find("Player 3", 1, true), "the one who asked is named: " .. tostring(said[#said]))
  local i = #w.relay.log + 1
  a:cp_answer(false)
  w.relay.pump(a.sock)
  assert(routed(w, "kz", 0, i) == "2", "the no goes to who asked: " .. tostring(routed(w, "kz", 0, i)))
  a:_handle({ t = "kw", op = "load", id = id, from = 2 })
  a.cp = nil
  a:_handle({ t = "peer_left", seat = 2, quit = true })
  assert(a.cp_req == nil, "nobody is left to answer")
end

-- Two players stopped at a story moment of their own ask the third one within the same second: the second question took the place of
-- the first, and whoever had asked first waited for an answer that could no longer be given.
function T.two_invitations_at_once_are_both_answered()
  local w = trio()
  w.a:_invite_send(w.a.last_ow_pos, 5, true)
  w.b:_invite_send(w.b.last_ow_pos, 6, true)
  w.frames(6)
  local c = w.cc
  assert(c.invite_in and c.invite_in.from == 0 and c.invite_in.ask, "the first one is asked")
  assert(c:invite_answer(true))
  w.frames(6)
  assert(w.a.invite_out and w.a.invite_out.oks[2], "Player 1 got the Go")
  assert(c.invite_in and c.invite_in.from == 1, "then the other one")
  assert(c:invite_answer(true))
  w.frames(6)
  assert(w.b.invite_out and w.b.invite_out.oks[2], "Player 2 got theirs")
end

-- The question that waits its turn is answered by walking into its moment too
function T.a_waiting_invitation_is_answered_by_walking_into_its_moment()
  local w = trio()
  w.a:_invite_send(w.a.last_ow_pos, 5, true)
  w.b:_invite_send(w.b.last_ow_pos, 6, true)
  w.frames(6)
  w.cc:_invite_send(w.cc.last_ow_pos, 6, true)
  w.frames(6)
  assert(w.b.invite_out and w.b.invite_out.oks[2], "Player 2 got the Go")
  assert(w.cc.invite_in and w.cc.invite_in.from == 0 and w.cc.invite_next == nil, "Player 1's question is still there")
end

-- Two players ask about the same moment and one of them leaves the room: the other one's question stays
function T.one_of_two_askers_leaves_and_the_other_still_asks()
  for gone = 0, 1 do
    local w = trio()
    w.a:_invite_send(w.a.last_ow_pos, 5, true); w.frames(3)
    w.b:_invite_send(w.b.last_ow_pos, 5, true); w.frames(3)
    local i = w.cc.invite_in
    assert(i and i.from == 1 and i.also and i.also.from == 0, "one question for both")
    w.cc:_trio_seat_gone(gone)
    i = w.cc.invite_in
    assert(i and i.from == 1 - gone and not i.also, "the one who stays still asks")
  end
end

-- A seat that resets to the title is in the room still, but its copy of the shared scene is gone: the others do not wait for it
-- at a per-player step, nor past a warp.
function T.a_seat_that_reset_is_not_waited_for_at_a_step()
  local w = trio()
  F.field_start(w.env[1], 0x081E811F); w.frames(12)
  for i = 1, 3 do if not w.c[i].scene then w.c[i].scene = { p = 0x081E811F, sid = 1, state = "shared" } end end
  local N, stand = require("lib.names"), mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  for i = 1, 3 do
    w.env[i].mem.write32(A.sGlobalScriptContext + 8, 0x08F16004); w.env[i].mem.write8(A.sGlobalScriptContextStatus, 0)
    w.env[i].mem.write32(A.gMain + 4, N("CB2_StartWallClock"))
  end
  w.frames(1)
  local function close(i)
    local env = w.env[i]
    env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
    env.mem.write32(A.sGlobalScriptContext + 8, stand + 1); env.mem.write8(A.sGlobalScriptContextStatus, 1)
  end
  close(2); w.frames(5)
  assert(w.env[2].mem.read8(A.sGlobalScriptContextStatus) ~= 0, "B waits for both others")
  reset(w.env[1]); w.frames(5); continue(w.env[1]); w.frames(30)
  assert(w.env[2].mem.read8(A.sGlobalScriptContextStatus) ~= 0, "B still waits for C")
  close(3); w.frames(90)
  for i = 2, 3 do assert(w.env[i].mem.read8(A.sGlobalScriptContextStatus) ~= 1, "seat " .. (i - 1) .. " goes on without A") end
end

function T.a_seat_that_reset_is_not_waited_for_past_a_warp()
  local w = trio()
  w.b.wait = { g = 0, m = 9, g0 = 0, m0 = 8, seats = { [0] = true, [2] = true } }
  w.b.lead = { seats = { [0] = true, [2] = true } }
  w.b.follow_in = { from = 0 }
  w.env[2].mem.write8(A.sLockFieldControls, 1) -- B is busy: the crossing waits
  reset(w.env[1])
  w.a:on_frame(); w.frames(1)
  w.frames(3)
  assert(not (w.b.wait and w.b.wait.seats[0]) and not (w.b.lead and w.b.lead.seats[0]) and w.b.follow_in == nil, "nothing of seat 0 left")
end

-- Three players: of what a reset leaves in the others, only seat 0's goes -- its waiting story snapshot and its battle
function T.a_reset_seat_takes_only_its_own_snapshot_and_battle()
  local w = trio(3)
  w.frames(30)
  w.env[2].mem.write32(A.gMain + 4, 0x08000001) -- B in a battle
  w.a.state_due, w.cc.state_due = true, true
  w.frames(10)
  local ps = w.b.peers
  assert(ps[0].state and ps[2].state, "both queued")
  local lost = ps[0].state
  local tune = require("lib.tune") -- A and C fight: their own `bz` says so (the summaries are put in by hand)
  for _, i in ipairs({ 1, 3 }) do w.env[i].mem.write8(A.gMain + tune.GMAIN_INBATTLE, tune.INBATTLE_BIT) end
  w.frames(30)
  assert(w.b.bz_peer[0] == "battle" and w.b.bz_peer[2] == "battle", "both in a battle")
  for _, s in ipairs({ 0, 2 }) do w.b:_handle({ t = "bs", k = "on", from = s }) end
  w.b.watching = 2
  reset(w.env[1]); w.frames(3) -- before C's own pause screen ends its bubble
  assert(w.b.bs_peer[0] == nil and w.b.bz_peer[0] == nil, "seat 0's battle is over")
  assert(w.b.watching == 2 and w.b.bs_peer[2] and w.b.bz_peer[2] == "battle", "seat 2's goes on")
  w.frames(60)
  w.b.watching = 0; w.b.bs_peer[0] = { k = "on" }
  w.b:_partner_game_left(0)
  assert(w.b.watching == nil, "the panel on seat 0 closes")
  continue(w.env[1]); w.frames(30)
  assert(w.b.must_reload, "B goes back")
  -- C was together with A too, so it goes back as well: what waits from it is of a game it throws away
  assert(w.cc.must_reload and ps[0].state ~= lost and ps[2].state == nil, "both waiting snapshots are of lost games")
  assert(ps[0].state, "seat 0 tells the story of the game it loaded")
end

-- The same with B the one who resets: C's snapshot waiting in B is not applied to the save B loads, before C even knows
function T.a_snapshot_waiting_in_the_seat_that_reset_is_not_applied_to_its_loaded_save()
  local w = trio(3)
  local met = policy.named.FLAG_BADGE01_GET
  w.frames(30)
  w.env[2].mem.write32(A.gMain + 4, 0x08000001) -- B in a battle
  F.set_flag(w.env[3], met)
  w.cc.state_due = true
  w.frames(10)
  assert(w.b.pending_state, "C's snapshot waits in B")
  reset(w.env[2]); w.frames(5)
  F.clear_flag(w.env[2], met) -- B's save lacks it
  continue(w.env[2]); w.frames(90)
  assert(w.a.must_reload and w.cc.must_reload, "A and C go back")
  assert(F.flag(w.env[2], met) == 0, "the lost story did not come into B's loaded save")
end

-- The story writes of a seat that is sent back do not enter the save another seat has just loaded, those of a seat that keeps
-- its game do
function T.the_story_writes_of_a_seat_sent_back_do_not_enter_the_loaded_save()
  local w = trio(3)
  local met = policy.named.FLAG_BADGE01_GET
  w.frames(30)
  reset(w.env[2]); w.frames(5)
  F.set_flag(w.env[3], met) -- C goes on while B loads
  w.frames(20)
  continue(w.env[2]); w.frames(90)
  assert(w.a.must_reload and w.cc.must_reload, "A and C go back")
  assert(F.flag(w.env[2], met) == 0, "C's lost story is not in B's loaded save")
  F.clear_flag(w.env[1], met); F.clear_flag(w.env[3], met) -- their saves lack it
  for _, i in ipairs({ 1, 3 }) do reset(w.env[i]); w.frames(5); continue(w.env[i]) end
  w.frames(90)
  assert(w.synced(), "all three from save 3")
  F.set_flag(w.env[3], met); w.frames(30)
  assert(F.flag(w.env[2], met) == 1 and F.flag(w.env[1], met) == 1, "together again, C's story arrives")
end

-- A story snapshot still waiting here (a battle) was for the game that is reset: a later one from the third player must not bring
-- it into the loaded game along with its own
function T.a_reset_drops_every_seats_waiting_snapshot()
  local w = trio()
  local met = policy.named.FLAG_BADGE01_GET
  w.frames(30)
  local send = w.b.send
  w.b.send = function(self, msg) -- B's story reaches seat 0 only, as a snapshot
    if msg.t == "flags" then return end
    if msg.t == "state" then msg.to = 0 end
    return send(self, msg)
  end
  w.env[1].mem.write32(A.gMain + 4, 0x08000001) -- A in a battle
  F.set_flag(w.env[2], met)
  w.b.state_due = true; w.frames(10)
  assert(w.a.pending_state and w.a.peers[1].state, "queued in A")
  reset(w.env[2]); w.frames(5) -- B leaves without saving and stays at the title: that badge is gone
  reset(w.env[1]); w.frames(5); continue(w.env[1]); w.frames(30)
  w.cc.state_due = true; w.frames(30)
  assert(F.flag(w.env[3], met) == 0, "C never had it")
  assert(F.flag(w.env[1], met) == 0, "the snapshot of before the reset entered the loaded game")
end

-- The owed joint save of a trade waits while the third player is in a battle: it would freeze both others in our script and fail,
-- over and over
function T.an_owed_save_waits_for_the_third_players_battle()
  local tune = require("lib.tune")
  local w = trio(3)
  w.frames(30)
  F.set_var(w.env[1], SAVE_VAR, 4) -- the coordinator of that save made it
  local m = w.env[3].mem
  m.write32(A.gMain + 4, 0x08000001)
  m.write8(A.gMain + tune.GMAIN_INBATTLE, m.read8(A.gMain + tune.GMAIN_INBATTLE) | tune.INBATTLE_BIT)
  w.frames(30)
  local asks, send = 0, w.b.send
  w.b.send = function(self, msg) if msg.t == "sv" then asks = asks + 1 end return send(self, msg) end
  w.b.trade.owed = 4
  w.frames(3000)
  assert(asks == 0, "B asked for the save " .. asks .. " times while C battles")
  m.write32(A.gMain + 4, A.CB2_Overworld | 1)
  m.write8(A.gMain + tune.GMAIN_INBATTLE, m.read8(A.gMain + tune.GMAIN_INBATTLE) & ~tune.INBATTLE_BIT)
  w.frames(1500)
  assert(asks == 1 and w.b.trade.owed == nil, "made once C is back: " .. asks)
  for i = 1, 3 do assert(F.var(w.env[i], SAVE_VAR) == 5, "seat " .. (i - 1) .. " saved") end
end

-- ...nor when it reset while this seat's own connection was down: the hello of before the drop is forgotten, the life is not
function T.a_seat_that_reset_while_this_one_was_away_is_not_waited_for_at_a_step()
  local w = trio()
  F.field_start(w.env[1], 0x081E811F); w.frames(12)
  for i = 1, 3 do if not w.c[i].scene then w.c[i].scene = { p = 0x081E811F, sid = 1, state = "shared" } end end
  local N, stand = require("lib.names"), mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  for i = 1, 3 do
    w.env[i].mem.write32(A.sGlobalScriptContext + 8, 0x08F16004); w.env[i].mem.write8(A.sGlobalScriptContextStatus, 0)
    w.env[i].mem.write32(A.gMain + 4, N("CB2_StartWallClock"))
  end
  w.frames(1)
  local function close(i)
    local env = w.env[i]
    env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
    env.mem.write32(A.sGlobalScriptContext + 8, stand + 1); env.mem.write8(A.sGlobalScriptContextStatus, 1)
  end
  w.drop(1); w.frames(3)
  reset(w.env[2]); w.frames(5); continue(w.env[2]); w.frames(30)
  close(3); w.frames(Coop.RECONNECT_EVERY + 30)
  assert(w.c[1].in_room, "A is back")
  close(1); w.frames(90)
  for _, i in ipairs({ 1, 3 }) do assert(w.env[i].mem.read8(A.sGlobalScriptContextStatus) ~= 1, "seat " .. (i - 1) .. " goes on without B") end
end

-- B went back to before a shared scene while it was cut off; A and C, whose copies had ended, told B their story at the join and go
-- back too once they hear it: B takes neither story in before both have answered.
function T.the_stories_after_a_scene_taken_back_stay_out_of_the_one_who_went_back()
  local V = 0x92 -- VAR_LITTLEROOT_INTRO_STATE: a shared story var
  local w = trio()
  for i = 1, 3 do F.set_var(w.env[i], V, 5) end
  w.frames(Coop.SYNC_EVERY + 2)
  w.b.rb_told = "1:1"
  for _, i in ipairs({ 1, 3 }) do
    local env, c, kept = w.env[i], w.c[i], {}
    env.state_mem_save = function()
      for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then kept[a] = v end end
      return "kept"
    end
    env.state_mem_load = function()
      for a in pairs(env.mem.bytes) do if a < 0x08000000 then env.mem.bytes[a] = nil end end
      for a, v in pairs(kept) do env.mem.bytes[a] = v end
      return true
    end
    c:_snap_take(1, 1)
    c.snap.started, c.snap.ended, c.state_due = true, c.frame, true
    F.set_var(env, V, 6)
  end
  w.frames(3)
  assert(w.b.rb_told and F.var(w.env[2], V) == 5, "B waits for both")
  w.frames(Coop.SYNC_EVERY + 60)
  for i = 1, 3 do assert(F.var(w.env[i], V) == 5, "game " .. i .. ": " .. F.var(w.env[i], V)) end
  assert(not w.b.rb_told, "both answered")
  F.set_var(w.env[3], V, 7); w.frames(Coop.SYNC_EVERY + 5)
  assert(F.var(w.env[2], V) == 7, "C's story reaches B again")
end

-- Two ask about the same moment; the one asked first takes its question back, then the other
function T.a_second_asker_that_takes_it_back_first_leaves_no_ghost()
  local w = two_ask_the_third()
  w.a:_invite_clear("away"); w.frames(3)
  assert(w.cc.invite_in and w.cc.invite_in.from == 1, "B's question stays")
  w.b:_invite_clear("away"); w.frames(3)
  assert(w.cc.invite_in == nil, "nobody asks any more")
end

-- The guests asked for a load and left the room: the question goes with them, as with two players
function T.a_load_question_goes_with_the_guests_who_left()
  local w = trio()
  w.a.cp_req = { id = "x", label = "x" }
  for s = 1, 2 do w.a:_handle({ t = "peer_left", seat = s, quit = true }) end
  assert(not w.a.partner_present and w.a.cp_req == nil, "no question left")
end

-- ---- a shared scene's menu with one seat cut off -------------------------------------------------------------------------

local SCR = require("lib.screen").A
-- Game i at a yes/no of a shared scene, at script position ptr
local function scene_menu(w, i, ptr)
  local m, t = w.env[i].mem, SCR.gTasks + 3 * 0x28
  m.write8(A.sGlobalScriptContextStatus, 1); m.write8(A.sLockFieldControls, 1); m.write32(SCR.ctx + 8, ptr)
  m.write32(t, SCR.Task_HandleYesNoInput); m.write8(t + 4, 1); m.write16(t + 12, 5); m.write8(SCR.sMenu + 2, 0)
  w.c[i].scene = w.c[i].scene or { p = ptr, sid = 1, state = "shared", role = i == 1 and "lead" or "follow" }
end
-- its player presses A; true when the menu took a press (the player's own or the client's)
local function scene_press(w, i)
  local s = w.c[i].screen
  s:filter(0)
  local through = s:filter(1) & 1 == 0
  w.frames(2)
  local inj = s:take_inject()
  return through or inj ~= 0
end
local function scene_close(w, i) -- the menu is gone, the script runs on
  w.env[i].mem.write8(SCR.gTasks + 3 * 0x28 + 4, 0)
  w.frames(2)
end
local function scene_end(w, i)
  w.env[i].mem.write8(SCR.gTasks + 3 * 0x28 + 4, 0)
  w.env[i].mem.write8(A.sGlobalScriptContextStatus, 2)
  w.env[i].mem.write8(A.sLockFieldControls, 0)
  w.c[i].scene = nil
  w.frames(2)
end
local function scene_back(w)
  for _ = 1, 900 do
    if w.synced() then break end
    w.frames(1)
  end
  assert(w.synced(), "back together")
  w.frames(30)
end

-- One seat is cut at a shared menu; the other two answer and their scenes end while it is away. Back, it answers its own menu:
-- nobody is left to answer with, so the answer has to go through.
function T.a_shared_menu_the_others_ended_while_a_seat_was_cut_is_still_answered()
  for v = 1, 3 do
    local w = trio()
    for i = 1, 3 do scene_menu(w, i, 0x08200000) end
    w.frames(3)
    w.drop(v); w.frames(2)
    for i = 1, 3 do if i ~= v then assert(scene_press(w, i)); scene_end(w, i) end end
    scene_back(w)
    assert(scene_press(w, v), "seat " .. (v - 1) .. " waits for ever for two scenes that are over")
  end
end

-- The same, but the other two are at their next menu when the seat comes back: nobody waits for ever
function T.a_shared_menu_the_others_passed_while_a_seat_was_cut_is_still_answered()
  for v = 1, 3 do
    local w = trio()
    for i = 1, 3 do scene_menu(w, i, 0x08200000) end
    w.frames(3)
    w.drop(v); w.frames(2)
    for i = 1, 3 do if i ~= v then assert(scene_press(w, i)); scene_close(w, i); scene_menu(w, i, 0x08200010) end end
    scene_back(w)
    for i = 1, 3 do if i ~= v then scene_press(w, i) end end -- the two ahead press and wait
    assert(scene_press(w, v), "the cut seat " .. (v - 1) .. " waits for ever at the first menu")
    scene_close(w, v); scene_menu(w, v, 0x08200010)
    w.frames(3)
    scene_press(w, v)
    w.frames(30)
    for i = 1, 3 do
      local s = w.c[i].screen
      assert(not s.waiting, "seat " .. (i - 1) .. " still waits at the second menu, cut " .. (v - 1))
    end
  end
end

-- The same menu a second time (talking to someone again): what was passed, and who ended, the first time says nothing about this
-- one. Each seat presses alone, with and without a cut before it (cut 0: none).
function T.a_menu_seen_before_waits_for_the_others_again()
  for v = 1, 3 do
    for _, cut in ipairs({ 0, v }) do
      local w = trio()
      for i = 1, 3 do scene_menu(w, i, 0x08200000) end
      w.frames(3)
      for i = 1, 3 do scene_press(w, i) end
      for i = 1, 3 do w.c[i].screen:take_inject(); scene_end(w, i) end
      w.frames(30)
      for i = 1, 3 do scene_menu(w, i, 0x08200000) end
      w.frames(3)
      if cut > 0 then w.drop(cut); scene_back(w) end
      assert(not scene_press(w, v), "seat " .. (v - 1) .. " goes on without the others' answer, cut " .. cut)
    end
  end
end

-- A seat's scene ended and its "te" was lost with its connection: the seat still at the menu does not wait for it for ever
function T.a_scene_end_lost_in_a_cut_is_told_again()
  for v = 1, 3 do
    local w = trio()
    for i = 1, 3 do scene_menu(w, i, 0x08200000) end
    w.frames(3)
    local handle = w.relay.handle
    w.relay.handle = function(s, m) if m.t ~= "te" or s.seat ~= v - 1 then return handle(s, m) end end
    scene_end(w, v)
    w.relay.handle = handle
    w.drop(v)
    scene_back(w)
    for i = 1, 3 do if i ~= v then scene_press(w, i) end end
    w.frames(30)
    for i = 1, 3 do
      if i ~= v then assert(not w.c[i].screen.waiting, "seat " .. (i - 1) .. " waits for the ended scene of " .. (v - 1)) end
    end
  end
end

-- A seat cut past the grace in the middle of a shared scene goes back to before it. The two that finished it and have made a joint
-- save since keep their game: what is in their battery is never taken back by the one who returns.
function T.a_joint_save_after_a_scene_is_not_taken_back_by_the_seat_that_returns()
  local CTX, VAR, P = require("lib.coop.common").CTX, 0x92, 0x081E811F
  local w = trio(3, { spots = { { 0, 9, 10, 10, 1, 0 }, { 0, 9, 10, 10, 1, 1 }, { 0, 9, 10, 10, 1, 0 } } })
  for i = 1, 3 do
    local env, kept = w.env[i], nil
    env.state_mem_save = function()
      kept = {}
      for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then kept[a] = v end end
      return "s"
    end
    env.state_mem_load = function()
      for a in pairs(env.mem.bytes) do if a < 0x08000000 then env.mem.bytes[a] = nil end end
      for a, v in pairs(kept) do env.mem.bytes[a] = v end
      return true
    end
    F.set_var(env, VAR, 5)
  end
  w.frames(Coop.SYNC_EVERY + 2)
  F.field_start(w.env[1], P)
  for _ = 1, 60 do if w.a.scene and w.b.scene and w.cc.scene then break end; w.frames(1) end
  assert(w.a.scene and w.b.scene and w.cc.scene, "the scene runs in all three")
  w.drop(3)
  w.cc:gate_reconnects(true)
  w.frames(60)
  for i = 1, 2 do
    F.set_var(w.env[i], VAR, 6)
    w.env[i].mem.write8(A.sGlobalScriptContextStatus, 2)
    w.env[i].mem.write8(A.sLockFieldControls, 0)
  end
  w.frames(20)
  ask_save(w.env[1])
  w.frames(60)
  assert(F.var(w.env[1], SAVE_VAR) == 4 and F.var(w.env[2], SAVE_VAR) == 4, "the two saved")
  w.frames(Coop.SCENE_GRACE)
  w.cc:reach(true)
  for _ = 1, 1200 do
    if w.cc.rbf and w.cc.rbf.loaded then w.env[3].mem.write32(CTX + 8, mailbox.ADDR + mailbox.OFF.FOLLOW + 6) end
    w.frames(1)
  end
  assert(w.synced(), "back together")
  for i = 1, 2 do
    assert(F.var(w.env[i], VAR) == 6 and F.var(w.env[i], SAVE_VAR) == 4,
      string.format("seat %d taken back past its own save: story %d, save %d", i - 1, F.var(w.env[i], VAR), F.var(w.env[i], SAVE_VAR)))
  end
  assert(F.var(w.env[3], VAR) == 6, "and the one that returns has the story of the two")
end

-- A giver who had no room for this player's thing, with two partners: the one who has theirs refuses, the other lets go, and the
-- scene plays in this game alone (lua/test/coop_test.lua has the pair's).
function T.a_giver_who_had_no_room_gives_to_one_of_three_alone()
  local GOT, at = 0x110, nil -- the Exp. Share
  for p, f in pairs(require("lib.coop.common").STORY) do if f == GOT then at = p end end
  for _, done in ipairs({ { 2 }, { 3 }, { 2, 3 } }) do
    local w = trio()
    for _, i in ipairs(done) do F.set_flag(w.env[i], GOT) end
    w.frames(Coop.SYNC_EVERY + 60)
    local told = "done in " .. table.concat(done, " and ")
    assert(F.flag(w.env[1], GOT) == 0, told .. ": the giver still has this player's")
    local sent = {}
    for i = 1, 3 do
      local send = w.c[i].box.send
      sent[i] = {}
      w.c[i].box.send = function(b, x) if x.cmd == mailbox.CMD.SCENE and x.go == at then table.insert(sent[i], x) end return send(b, x) end
    end
    F.field_start(w.env[1], at); w.frames(30)
    assert(#sent[1] == 1 and sent[1][1].side == "alone" and not w.c[1].ls_out, told .. ": " .. #sent[1] .. " started")
    for i = 2, 3 do assert(#sent[i] == 0 and not w.c[i].ls_in, string.format("%s: seat %d: %d started, asked %s", told, i - 1, #sent[i], w.c[i].ls_in and "still" or "no more")) end
  end
end

-- The join merge against live writes, three players (lua/test/coop_test.lua has the pair's): a flag cleared by the one who was out,
-- and one cleared by any of them while the snapshots are still on their way to the one who returns
-- One of three loses in the League with a line down, whoever loses and whoever is away: the League starts over for the three
function T.a_league_lost_with_a_line_down_starts_over_for_the_three()
  local STATE, BEATEN = 0x9C, { 0x4FB, 0x4FC, 0x4FD, 0x4FE }
  for loser = 1, 3 do
    for away = 1, 3 do
      local w = trio()
      w.frames(30); F.set_var(w.env[1], STATE, 3); F.set_flag(w.env[1], BEATEN[1]); F.set_flag(w.env[1], BEATEN[2]); w.frames(30)
      for i = 1, 3 do assert(F.var(w.env[i], STATE) == 3 and F.flag(w.env[i], BEATEN[2]) == 1, "before") end
      w.drop(away); w.frames(3)
      F.set_var(w.env[loser], STATE, 0); for _, id in ipairs(BEATEN) do F.clear_flag(w.env[loser], id) end
      w.frames(Coop.RECONNECT_EVERY + 120)
      assert(w.synced(), "back")
      for i = 1, 3 do
        local left = 0
        for _, id in ipairs(BEATEN) do left = left + F.flag(w.env[i], id) end
        assert(F.var(w.env[i], STATE) == 0 and left == 0, string.format("seat %d lost, %d away: seat %d has %d and %d flags",
          loser - 1, away - 1, i - 1, F.var(w.env[i], STATE), left))
      end
    end
  end
end

function T.a_rejoin_leaves_the_three_games_with_the_same_story()
  local FLAG, VAR = 0x500, 0x92
  local function same(w, what)
    local f, v = {}, {}
    for i = 1, 3 do f[i], v[i] = F.flag(w.env[i], FLAG), F.var(w.env[i], VAR) end
    assert(f[1] == f[2] and f[2] == f[3] and v[1] == v[2] and v[2] == v[3],
      what .. ": the games differ (flag " .. table.concat(f, "/") .. ", var " .. table.concat(v, "/") .. ")")
    return f[1], v[1]
  end
  local w = trio()
  w.frames(30); F.set_flag(w.env[1], FLAG); F.set_var(w.env[1], VAR, 2); w.frames(30)
  assert(same(w, "before") == 1)
  w.drop(3); w.frames(3)
  F.clear_flag(w.env[3], FLAG); F.set_var(w.env[3], VAR, 3); F.set_var(w.env[1], VAR, 5)
  w.frames(Coop.RECONNECT_EVERY + 60)
  assert(w.synced(), "back")
  local _, v = same(w, "written while away")
  assert(v == 5, "the story further on stays: " .. v)
  for writer = 1, 3 do
    w = trio()
    w.frames(30); F.set_flag(w.env[1], FLAG); F.set_var(w.env[1], VAR, 5); w.frames(30)
    same(w, "before")
    w.drop(3); w.frames(3)
    local late, holding, handle = {}, true, w.cc._handle
    w.cc._handle = function(self, msg)
      -- the first snapshot and all that follows it, in their order
      if holding and (late[1] or msg.t == "state") then late[#late + 1] = msg else handle(self, msg) end
    end
    w.frames(Coop.RECONNECT_EVERY + 60)
    F.clear_flag(w.env[writer], FLAG); F.set_var(w.env[writer], VAR, 4); w.frames(30)
    holding = false
    for _, m in ipairs(late) do w.cc:_handle(m) end
    w.frames(90)
    local f, x = same(w, "seat " .. writer - 1 .. " wrote")
    assert(f == 0 and x == 4, "seat " .. writer - 1 .. "'s write stands")
  end
end

-- What one of the two in the room writes in the moment between the relay letting the third in (or out) and the news of it: the write reaches
-- the others after that, and the writer has not been told yet. The three end with the same story, and the write made at the return stands.
function T.a_write_that_crosses_the_news_of_a_seat_is_the_same_in_the_three()
  local FLAG, OTHER, VAR, OWN = 0x500, 0x501, 0x92, 0x502
  for back = 1, 3 do
    for writer = 1, 3 do
      for _, at in ipairs(writer ~= back and { "return", "drop" } or {}) do
        local what = string.format("seat %d back, seat %d writes at its %s", back - 1, writer - 1, at)
        local w = trio()
        w.frames(30); F.set_flag(w.env[1], FLAG); F.set_var(w.env[1], VAR, 5); w.frames(30)
        local function write()
          local c, env = w.c[writer], w.env[writer]
          F.clear_flag(env, FLAG); F.set_flag(env, OTHER); F.set_var(env, VAR, 4)
          c:_story_scan(c.save:flags_raw(), c.save:vars_raw())
        end
        w.drop(back)
        if at == "drop" then write() end
        F.set_flag(w.env[back], OWN) -- the one who is out went further on: its story wins
        -- the news waits on the writer's line until the one who is back has told its story
        local handle, pump, met, held = w.relay.handle, w.relay.pump, false, false
        w.relay.pump = function(s) if not (held and s == w.c[writer].sock) then return pump(s) end end
        w.relay.handle = function(s, m)
          handle(s, m)
          if m.t == "join" then held = at == "return" end
          if m.t == "state" and s == w.c[back].sock and not met then
            met, held = true, false
            if at == "return" then write() end
          end
        end
        w.frames(Coop.RECONNECT_EVERY + 60)
        assert(met and w.synced(), what .. ": not back")
        for _, x in ipairs({ { "flag", F.flag, FLAG, 0 }, { "new flag", F.flag, OTHER, 1 }, { "var", F.var, VAR, 4 }, { "own flag", F.flag, OWN, 1 } }) do
          local v = {}
          for i = 1, 3 do v[i] = x[2](w.env[i], x[3]) end
          assert(v[1] == v[2] and v[2] == v[3], what .. ": " .. x[1] .. " " .. table.concat(v, "/"))
          assert(at == "drop" or v[1] == x[4], what .. ": the write does not stand, " .. x[1] .. " " .. v[1])
        end
      end
    end
  end
end

-- A write comes back to its sender in the relay's order: it is on its way no more, and changes nothing there
function T.a_write_the_relay_passed_on_is_no_longer_on_its_way()
  local w = trio()
  F.set_flag(w.env[2], 0x500); w.frames(Coop.SYNC_EVERY)
  assert(#w.b.sync.out <= 1, "one on its way at most")
  w.frames(3)
  assert(F.flag(w.env[1], 0x500) == 1 and #w.b.sync.out == 0, "it came back")
  assert(F.flag(w.env[2], 0x500) == 1, "and changed nothing here")
end

-- One of the three runs another version: nobody in the room keeps a shared checkpoint, so nobody trades, the two on one version neither.
-- It is what the notice says ("trades, gifts and shared saves are off").
function T.nobody_trades_in_a_room_with_two_versions()
  local w = trio(0, { no_join = true })
  w.cc.build_key = "0.0.0.0"
  assert(w.a:host("127.0.0.1", nil, 3))
  w.frames(1)
  w.join(2); w.frames(5)
  assert(not w.a.trade.peer.other_build() and not w.b.trade.peer.other_build(), "the two on one version alone in it: they trade")
  w.join(3); w.frames(20)
  for i = 1, 3 do
    assert(w.c[i].peer_bad == "build", "player " .. i .. " is told: " .. tostring(w.c[i].peer_bad))
    for seat = 0, 2 do assert(w.c[i].trade.peer.other_build(seat), "player " .. i .. " refuses seat " .. seat) end
  end
end

-- The story each one tells the room is one digest for both others: with a version in it that reads a Leader's mark without its badge as
-- any other flag, the three do, and go back to the rule of this one when it leaves
function T.a_room_with_two_versions_compares_the_stories_as_the_older_one()
  local policy = require("lib.flagpolicy")
  local w = trio(0, { no_join = true })
  w.cc.build_key = "0.0.0.0"
  assert(w.a:host("127.0.0.1", nil, 3))
  w.frames(1)
  w.a:set_rule("free_mode", true)
  w.join(2); w.frames(5)
  assert(not w.a:_reunite_old() and not w.b:_reunite_old(), "two on one version")
  w.join(3); w.frames(30)
  local ok, err = pcall(function()
    assert(policy.individual, "each its own story")
    for i = 1, 3 do assert(w.c[i]:_reunite_old(), "player " .. i) end
    F.set_flag(w.env[1], syms.const.TRAINER_FLAGS_START + syms.const.GYM_LEADER_1)
    w.frames(30)
    assert(w.a:stories_differ() and w.b:stories_differ() and w.cc:stories_differ(), "the mark counts for the three")
    w.cc:disconnect()
    w.frames(60)
    assert(not w.a:_reunite_old() and not w.b:_reunite_old(), "the older one is gone")
    assert(not w.a:stories_differ() and not w.b:stories_differ(), "the mark counts no more")
  end)
  policy.individual = false
  assert(ok, err)
end

-- The merge of three gives an HM the other two have, once, and its flag goes in with it: a game saved and closed while the HM still
-- waits for the field to be free says nothing of it
function T.an_hm_two_of_them_have_arrives_once_with_its_flag()
  local GOT_CUT, K = 0x89, syms.const
  local w = trio(0, { no_join = true })
  for i = 1, 2 do F.set_flag(w.env[i], GOT_CUT) end
  -- all three are past their starter: seat 2 of a game that is not gets the fourth starter's card first, and the HM after it
  for i = 1, 3 do F.set_flag(w.env[i], K.FLAG_SYS_POKEMON_GET) end
  local free, open = w.cc._free_for_pair, true
  w.cc._free_for_pair = function(s, ...) return not open and free(s, ...) end
  assert(w.a:host("127.0.0.1", nil, 3))
  w.frames(1)
  w.join(2); w.frames(5)
  w.join(3); w.frames(60)
  assert(#(w.env[3].gifts or {}) == 0 and #w.cc.gift_q == 1 and F.flag(w.env[3], GOT_CUT) == 0, "neither yet")
  open = false
  w.frames(60)
  assert(F.flag(w.env[3], GOT_CUT) == 1 and #w.cc.gift_q == 0, "both")
  local n = {}
  for i = 1, 3 do
    n[i] = 0
    for _, g in ipairs(w.env[i].gifts or {}) do
      assert(g.id == K.ITEM_HM01 and g.unique == 1, "only that HM, and only if it is not in the bag")
      n[i] = n[i] + 1
    end
  end
  assert(n[1] == 0 and n[2] == 0 and n[3] == 1, n[1] .. " " .. n[2] .. " " .. n[3])
end

function T.a_character_number_of_a_seat_is_cleaned()
  local w = trio(0)
  local handle, sent = w.relay.handle, 0
  w.relay.handle = function(s, m) if m.t == "pos" then m.s = sent end return handle(s, m) end
  for i, v in ipairs({ 1, 2, -1, 1 << 40, 0 }) do
    sent = v
    for n = 1, 3 do F.place_player(w.env[n], 0, 9, 8 + 2 * n + i, 10, 1) end
    w.frames(20)
    for _, seat in ipairs({ 1, 2 }) do assert(w.a.peers[seat].remote.gender == (v == 1 and 1 or 0), "s = " .. tostring(v)) end
  end
end

function T.a_shared_scene_of_three_runs_faster_only_while_all_three_ask()
  local w = trio()
  local c = { w.a, w.b, w.cc }
  local function choose(i, o) c[i]:set_extras(o) end
  for i = 1, 3 do
    choose(i, { ff = i == 3 and 2 or 4, fs = true })
    w.env[i].mem.write8(A.sGlobalScriptContextStatus, 1)
    c[i].scene = { p = 1, sid = 1, state = "shared" }
  end
  local function fast() local v = w.a:x_view(); return v ~= nil and v.ff == true, v and v.fm end
  w.frames(Coop.FF_CALM + 10)
  local ff, fm = fast()
  assert(ff and fm == 2, "all three: the slowest wish: " .. tostring(ff) .. " " .. tostring(fm))
  choose(3, { ff = 2 }) -- one seat takes the choice back
  w.frames(3)
  assert(not fast(), "x1 at once")
  choose(3, { ff = 2, fs = true })
  w.frames(Coop.FF_CALM + 10)
  assert(fast())
  w.cc:leave()
  w.frames(Coop.FF_CALM + 10)
  assert(not fast(), "one of the scene's players left: x1 to its end")
end

-- The same when the seat left while nobody was fast-forwarding yet: the scene knows who was in it anyway
function T.a_seat_that_leaves_a_shared_scene_before_anybody_speeds_it_up_holds_x1_too()
  local w = trio()
  local c = { w.a, w.b, w.cc }
  for i = 1, 3 do
    F.set_flag(w.env[i], K.FLAG_SYS_POKEMON_GET)
    c[i]:set_extras({ fs = true })
    w.env[i].mem.write8(A.sGlobalScriptContextStatus, 1)
    c[i].scene = { p = 1, sid = 1, state = "shared" }
  end
  w.frames(Coop.FF_CALM + 10)
  w.cc:leave()
  w.frames(10)
  w.a:set_extras({ ff = 4, fs = true }); w.b:set_extras({ ff = 4, fs = true })
  w.frames(Coop.FF_CALM + 10)
  local v = w.a:x_view()
  assert(v and v.ff == false, "one of the scene's players left: x1 to its end")
  assert(w.a.scene, "the scene still runs")
  w.a.scene, w.b.scene = nil, nil -- the next scene is the two's who are there
  w.a.scene, w.b.scene = { p = 2, sid = 2, state = "shared" }, { p = 2, sid = 2, state = "shared" }
  w.frames(Coop.FF_CALM + 10)
  assert(w.a:x_view().ff == true, "the two of them may speed up the next one")
end

-- The speed asked for comes back within a second of the last one's scene ending, and not before: a seat still in it may go back to
-- before it and take the others with it (lib/coop/lockstep.lua, "zo").
local function fast_scene(n)
  local w = trio(3, { spots = { { 0, 9, 10, 10, 1, 0 }, { 0, 9, 10, 10, 1, 1 }, { 0, 9, 10, 10, 1, 0 } } })
  for i = 1, 3 do
    local env, kept = w.env[i], nil
    env.state_mem_save = function()
      kept = {}
      for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then kept[a] = v end end
      return "s"
    end
    env.state_mem_load = function()
      for a in pairs(env.mem.bytes) do if a < 0x08000000 then env.mem.bytes[a] = nil end end
      for a, v in pairs(kept) do env.mem.bytes[a] = v end
      return true
    end
    F.set_flag(env, K.FLAG_SYS_POKEMON_GET)
    F.set_var(env, 0x92, 5)
    w.c[i]:set_extras({ ff = n })
  end
  w.frames(Coop.SYNC_EVERY + 2)
  F.field_start(w.env[1], 0x081E811F)
  for _ = 1, 60 do if w.a.scene and w.b.scene and w.cc.scene then break end; w.frames(1) end
  assert(w.a.scene and w.b.scene and w.cc.scene and w.a.snap and w.b.snap and w.cc.snap, "the scene runs in all three")
  function w.over(i)
    w.env[i].mem.write8(A.sGlobalScriptContextStatus, 2)
    w.env[i].mem.write8(A.sLockFieldControls, 0)
  end
  function w.fast(i) local v = w.c[i]:x_view(); return v ~= nil and v.ff == true end
  return w
end

function T.the_speed_comes_back_within_a_second_of_a_scene_of_three()
  for _, n in ipairs({ 1, 4, 8 }) do
    for last = 1, 3 do
      local w = fast_scene(n)
      local say = ("x%d, seat %d ends last"):format(n, last - 1)
      for i = 1, 3 do if i ~= last then w.over(i) end end
      w.frames(600)
      for i = 1, 3 do assert(w.c[i].snap and not w.fast(i), say .. ": kept, at x1, while one is still in its scene: game " .. i) end
      w.over(last)
      w.frames(60)
      for i = 1, 3 do
        assert(not w.c[i].snap, say .. ": nobody can go back any more: game " .. i)
        assert(n == 1 or w.fast(i), say .. ": the speed asked for is back: game " .. i)
      end
    end
  end
end

-- One seat drops right after the other two's scenes ended: it goes back to before it, and they, who did not run faster, follow
function T.a_seat_that_drops_right_after_a_scene_of_three_still_takes_all_back()
  local CTX = require("lib.coop.common").CTX
  for _, n in ipairs({ 1, 4, 8 }) do
    local w = fast_scene(n)
    local say = "x" .. n
    for i = 1, 3 do F.set_var(w.env[i], 0x92, 6) end
    w.over(1); w.over(2); w.frames(5)
    w.drop(3)
    w.cc:gate_reconnects(true)
    local ran_fast = false
    local function frames(k)
      for _ = 1, k do
        w.frames(1)
        for i = 1, 3 do
          if w.c[i].rbf and w.c[i].rbf.loaded then w.env[i].mem.write32(CTX + 8, mailbox.ADDR + mailbox.OFF.FOLLOW + 6) end
        end
        if (w.a.snap and w.fast(1)) or (w.b.snap and w.fast(2)) then ran_fast = true end
      end
    end
    frames(Coop.SCENE_GRACE + Coop.ROLLBACK_FADE + 5)
    assert(F.var(w.env[3], 0x92) == 5 and w.cc.rb_told and w.a.snap and w.b.snap, say .. ": seat 2 went back, the two keep theirs")
    w.cc:reach(true)
    for _ = 1, 700 do
      if not (w.a.snap or w.b.snap) then break end
      frames(1)
    end
    frames(Coop.ROLLBACK_FADE + 5)
    for i = 1, 3 do assert(F.var(w.env[i], 0x92) == 5, say .. ": game " .. i .. " before the scene: " .. F.var(w.env[i], 0x92)) end
    assert(not ran_fast, say .. ": never faster while it could still go back")
  end
end

-- ---- a floor puzzle's pieces over a joint load ----------------------------------------------------------------------------

-- A state is a copy of the RAM (as in lua/test/checkpoint_test.lua)
local function states(w)
  for i = 1, 3 do
    local env, files = w.env[i], {}
    local fs = { read = function(n) return type(files[n]) == "string" and files[n] or nil end,
      write = function(n, d) files[n] = d; return true end, remove = function(n) files[n] = nil end,
      rename = function(a, b) if files[a] == nil then return false end files[b], files[a] = files[a], nil; return true end,
      exists = function(n) return files[n] ~= nil end }
    env.state_save = function(path)
      local snap = {}
      for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then snap[a] = v end end
      files[path] = snap
      return true
    end
    env.state_load = function(path)
      local snap = files[path]
      if type(snap) ~= "table" then return false end
      for a in pairs(env.mem.bytes) do if a < 0x08000000 then env.mem.bytes[a] = nil end end
      for a, v in pairs(snap) do env.mem.bytes[a] = v end
      return true
    end
    w.c[i]:checkpoints("cp/", { fs = fs })
  end
end

-- A puzzle of flag 0x63 and var 0x93 on map 0.9
local function puzzled(fn)
  local puzzle, loader = require("lib.coop.puzzle"), require("lib.loader")
  local apply, puzzles = puzzle.apply, loader.puzzles
  puzzle.apply = function() end
  policy.puzzle_flags, policy.puzzle_vars = { [0x63] = true }, { [0x93] = true }
  policy.puzzle_maps = { ["0.9"] = { flags = { [0x63] = true }, vars = { [0x93] = true } } }
  local ok, err = pcall(fn)
  puzzle.apply, loader.puzzles = apply, puzzles
  policy.puzzle_flags, policy.puzzle_vars, policy.puzzle_maps = {}, {}, {}
  policy.individual = false
  assert(ok, err)
end

-- client `i` holds its load for some frames: the others' new games greet it and tell their story first
local function load_late(c, frames)
  local tick = c._cp_tick
  c._cp_tick = function(self)
    local now = self.cp_load_now
    if now and frames > 0 then
      frames, self.cp_load_now = frames - 1, nil
      tick(self)
      self.cp_load_now = now
      return
    end
    return tick(self)
  end
end

local function pieces_after_a_load(individual, late)
  puzzled(function()
    local w = trio(0, { before = states })
    if individual then
      w.a:set_rule("free_mode", true)
      w.frames(60)
      assert(policy.individual)
    end
    local function press(i, flag, var) w.c[i].save:write_flag(0x63, flag); w.c[i].save:write_var(0x93, var) end
    w.frames(Coop.CP_RETRY + 5)
    press(1, 0, 3); press(2, 1, 1); press(3, 1, 5)
    w.frames(40)
    assert(w.a:cp_save(1))
    w.frames(30)
    press(1, 1, 4); press(2, 0, 2); press(3, 0, 6) -- the games that are left
    w.frames(40)
    local slot = w.a.cp.idx.pairs[w.a.cp_pair].slots["1"].id
    if late then load_late(w.c[late], 8) end
    assert(w.a:cp_load(slot))
    w.frames(90)
    local saved = { { 0, 3 }, { 1, 1 }, { 1, 5 } }
    for i = 1, 3 do
      assert(w.c[i].cp_loaded_at and w.c[i].save:var(0x93) == saved[i][2], "loaded: " .. i)
      for j = 1, 3 do
        if i ~= j then
          local p = w.c[i]:_their_pieces(j - 1)
          assert(p.f[0x63] == saved[j][1] and p.v[0x93] == saved[j][2] and p.live,
            i .. " holds of " .. j .. ": " .. tostring(p.f[0x63]) .. " " .. tostring(p.v[0x93]))
        end
      end
    end
  end)
end

function T.a_trio_keeps_the_loaded_games_pieces() pieces_after_a_load(false) end
function T.a_trio_host_that_loads_last_keeps_the_guests_pieces() pieces_after_a_load(false, 1) end
function T.a_trio_guest_that_loads_after_the_other_keeps_its_pieces() pieces_after_a_load(false, 3) end
function T.in_individual_a_trio_keeps_the_loaded_games_pieces() pieces_after_a_load(true) end
function T.in_individual_a_trio_host_that_loads_last_keeps_the_guests_pieces() pieces_after_a_load(true, 1) end
function T.in_individual_a_trio_guest_that_loads_late_keeps_the_pieces() pieces_after_a_load(true, 3) end

-- One seat on an older build, which sends no `pz`: its pieces are not known in "individual"; the other seat's are
function T.a_trio_seat_without_pz_is_not_trusted_in_individual_the_other_is()
  local puzzle = require("lib.coop.puzzle")
  puzzled(function()
    local w = trio(0, { before = function(w)
      local send = w.cc.send
      w.cc.send = function(self, m, ...)
        if m.t == "state" then m.pz = nil end
        return send(self, m, ...)
      end
    end })
    local function press(i, flag, var) w.c[i].save:write_flag(0x63, flag); w.c[i].save:write_var(0x93, var) end
    local function taken(seat) return puzzle.take(w.a:_their_pieces(seat), "0.9", w.a:_flag_reader(), w.a:_var_reader()) end
    w.a:set_rule("free_mode", true)
    w.frames(60)
    assert(policy.individual)
    press(2, 1, 1); press(3, 1, 5); w.frames(40)
    local want = string.pack("<BI2BI2I2", 0x29, 0x63, 0x16, 0x4093, 1) -- setflag, setvar
    assert(taken(1) == want, "seat 1's pieces")
    assert(taken(2) == nil, "seat 2 is not known")
    press(1, 0, 0); press(2, 0, 0); press(3, 0, 0)
    w.frames(60)
    w.a:set_rule("free_mode", false)
    w.frames(60)
    assert(not policy.individual)
    press(3, 1, 2); w.frames(40)
    assert(taken(1) and taken(2), "in together both are")
  end)
end

return T
