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
local syms = require("data.symbols")
local A = syms.addr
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
  local spots = { { 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 }, { 0, 9, 14, 10, 1, 0 } }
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

return T
