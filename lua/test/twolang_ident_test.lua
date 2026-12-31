-- SPDX-License-Identifier: GPL-3.0-or-later

-- When the two-languages mode is switched on (lib/coop/langs.lua): each game says which of the listed ROMs it runs and only then,
-- with everybody's word, the mode goes on. Off unless chosen; every other case is the refusal of always.
local F = require("test.fake")
local Coop = require("lib.coop")
local build = require("lib.build")
local romselect = require("lib.romselect")
local policy = require("lib.flagpolicy")
local syms = require("data.symbols")
local A = syms.addr
local T = {}

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local RECS, RANGES = {}, {}
for _, r in ipairs(require("data.roms")) do
  RECS[r.id] = r
  local path = here .. "/../data/" .. r.id .. "/scriptranges.lua"
  local f = io.open(path)
  if f then f:close(); RANGES[r.id] = dofile(path) end
end

-- The ROM a client runs is module state (lib/romselect.lua and the data folder it routes to): each client puts its own on before it
-- does anything; so is whether the story is each player's own
local worn
local function wear(c)
  if worn then worn.test_own = policy.individual end
  worn = c; policy.individual = c.test_own or false
  romselect.current, romselect.modified = c.test_rec, c.test_modified or false
  package.loaded["data.scriptranges"] = RANGES[c.test_rec.id]
end

local function client(env, id)
  local c = Coop.new(env)
  c.test_rec = RECS[id]
  c.rom_crc = string.format("%08x", RECS[id].crc32)
  c.build_key = "build of " .. id -- the fingerprint differs from one language's data to the next
  c.test_sent, c.test_notes = {}, {}
  local send, notify = c.send, c.notify
  c.send = function(self, msg)
    local json = require("lib.json").encode(msg)
    self.test_sent[#self.test_sent + 1] = json
    return send(self, msg)
  end
  c.notify = function(self, text, ...) self.test_notes[#self.test_notes + 1] = text; return notify(self, text, ...) end
  return c
end

local function env_at(x)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, x, 10, 1, 0)
  env.tr_auto = true
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  return env
end

-- every test leaves the module state as it found it
local function clean(fn)
  return function()
    worn = nil
    local rec, modified, ranges, ind = romselect.current, romselect.modified, package.loaded["data.scriptranges"], policy.individual
    local ok, err = pcall(fn)
    romselect.current, romselect.modified, package.loaded["data.scriptranges"], policy.individual = rec, modified, ranges, ind
    if not ok then error(err, 0) end
  end
end

-- Two clients in a room; own = which of them chose "each player in their own language"
local function duo(ida, idb, own, opts)
  opts = opts or {}
  local relay = F.relay()
  local w = { relay = relay }
  local envA, envB = env_at(10), env_at(12)
  envA.socket, envB.socket = relay.socket, relay.socket
  w.a, w.b = client(envA, ida), client(envB, idb)
  w.envB = envB
  function w.frames(n)
    for _ = 1, n do
      for _, c in ipairs({ w.a, w.b }) do
        wear(c)
        if c.sock then relay.pump(c.sock) end
        c:on_frame(); F.stub_frame(c == w.a and envA or envB)
      end
    end
  end
  function w.option(c, on) wear(c); c:set_own_language(on) end
  function w.join(c) wear(c); assert(c:join(w.a.room, "127.0.0.1")); w.frames(6) end
  for i, c in ipairs({ w.a, w.b }) do if own[i] then w.option(c, true) end end
  if opts.prepare then opts.prepare(w) end
  wear(w.a); assert(w.a:host("127.0.0.1"))
  w.frames(1)
  w.join(w.b)
  assert(w.a.partner_present and w.b.partner_present, "both in the room")
  return w
end

local function carries_lg(c)
  for _, line in ipairs(c.test_sent) do if line:find('"lg"', 1, true) then return true end end
  return false
end

local function two(c)
  wear(c)
  return c.two_languages == true and c.peer_bad == nil and c.screen.langs == true and c.screen.pos.id == c.test_rec.id
    and c.pair.two_languages == true and c:_rules().free_mode ~= true
end

local function refused(c, bad)
  return not c.two_languages and c.peer_bad == (bad or "rom") and not c.screen.langs and not c.pair.two_languages
end

T.off_by_default_nothing_goes_on_the_wire_and_the_other_game_is_refused = function()
  local w = duo("bpre", "bprs", {})
  assert(refused(w.a) and refused(w.b))
  assert(not carries_lg(w.a) and not carries_lg(w.b))
  local same = duo("bpre", "bpre", {})
  assert(same.a.peer_bad == nil and not same.a.two_languages and not carries_lg(same.a) and not carries_lg(same.b))
end

function T.two_languages_that_both_chose_play_together()
  local w = duo("bpre", "bprs", { true, true })
  assert(two(w.a), "A: " .. tostring(w.a.peer_bad))
  assert(two(w.b), "B: " .. tostring(w.b.peer_bad))
  for _, c in ipairs({ w.a, w.b }) do
    wear(c)
    assert(not c:_other_build() and not c:_reunite_old(), "the partner is on this version")
    assert(c:_partner_ok())
    for _, note in ipairs(c.test_notes) do assert(not note:lower():find("another", 1, true), note) end
  end
  local g = duo("bpge", "bpgf", { true, true })
  assert(two(g.a) and two(g.b), "LeafGreen")
end

-- an app before this one has no option: it is the side that did not choose
function T.one_side_alone_is_the_refusal_of_always()
  for _, own in ipairs({ { true }, { false, true } }) do
    local w = duo("bpre", "bprs", own)
    assert(refused(w.a) and refused(w.b), tostring(w.a.peer_bad) .. " " .. tostring(w.b.peer_bad))
    assert(w.a:_rules().free_mode ~= true)
  end
end

function T.one_language_stays_as_it_was_with_the_option_on()
  local w = duo("bpre", "bpre", { true, true })
  assert(carries_lg(w.a) and w.a.peer_bad == nil and w.b.peer_bad == nil)
  assert(not w.a.two_languages and not w.b.two_languages)
  wear(w.a)
  assert(w.a:_rules().free_mode ~= true)
end

function T.only_one_game_with_position_tables()
  for _, pair in ipairs({
    { "bpee", "bpes" }, -- Emerald has no table
    { "bpre", "bpgs" }, -- two games
    { "bpre", "bpee" },
    { "bpre", "bpre1" }, -- one language in two files
  }) do
    local w = duo(pair[1], pair[2], { true, true })
    assert(refused(w.a) and refused(w.b), pair[1] .. " " .. pair[2])
  end
  local w = duo("bpee", "bpes", { true, true })
  assert(not carries_lg(w.a) and not carries_lg(w.b), "a game without a table says nothing")
  -- a hack has one language and says nothing
  local rr = duo("rr41", "bprs", { true, true })
  assert(refused(rr.a) and refused(rr.b) and not carries_lg(rr.a))
  -- the later revision's table walks the same reference: its players may be of another language
  local rev = duo("bpre1", "bprs", { true, true })
  assert(two(rev.a) and two(rev.b), "rev 1 with Spanish")
end

function T.a_modified_copy_and_another_app_version_are_refused()
  local w = duo("bpre", "bprs", { true, true }, { prepare = function(w) w.b.test_modified = true end })
  assert(refused(w.a) and refused(w.b))
  w = duo("bpre", "bprs", { true, true }, { prepare = function(w)
    local ident = w.b._lang_ident
    w.b._lang_ident = function(self) local lg = ident(self); if lg then lg.k = lg.k .. "0" end; return lg end
  end })
  assert(refused(w.a), "another version's compatibility key")
end

function T.a_crafted_identity_is_refused_quietly()
  local w = duo("bpre", "bprs", { true, true })
  local c = w.a
  wear(c)
  local good = c.peer_said
  assert(good.lg.i == "bprs")
  local function with(k, v, out)
    local lg = {}
    for key, val in pairs(good.lg) do lg[key] = val end
    local msg = { t = "hi", b = good.b, r = good.r, rc = good.rc, lg = lg }
    if out then msg[k] = v else lg[k] = v end
    return msg
  end
  local huge = string.rep("x", 200000)
  local bad = { with("i", "bpxx"), with("i", huge), with("i", 7), with("i", {}), with("i", "bpee"), with("i", "rr41"), with("i", "bpgs"),
    with("i", "bprf"), -- not the image it runs
    with("v", 2), with("v", "1"), with("r", "bpge"), with("r", huge), with("r", 0 / 0), with("k", huge), with("k", {}), with("k", false),
    with("lg", "bprs", true), with("lg", 3, true), with("lg", true, true), with("lg", {}, true), with("rc", 12, true),
    with("rc", "-", true), with("r", "0000000000000000000000000000000000000000", true) }
  local notes = #c.test_notes
  for n, msg in ipairs(bad) do
    c:_peer_ident(msg)
    assert(not c.two_languages and not c.screen.langs and not policy.individual, "case " .. n)
    c:_peer_ident(with("v", 1))
    assert(c.two_languages and c.peer_bad == nil and not policy.individual, "back after case " .. n)
  end
  for i = notes + 1, #c.test_notes do assert(#c.test_notes[i] < 200, "no words of the partner's in a notice") end
end

function T.the_hello_of_checkpoints_carries_it_too()
  local w = duo("bpre", "bprs", { true, true })
  wear(w.b)
  local kl = w.b:_with_ident({ t = "kl" })
  assert(kl.lg.i == "bprs" and kl.lg.r == "bpre" and kl.lg.v == 1 and kl.lg.k == build.compat_key(RECS.bprs))
  w.option(w.b, false)
  assert(w.b:_with_ident({ t = "kl" }).lg == nil)
end

function T.the_option_changed_in_a_room_is_decided_again()
  local w = duo("bpre", "bprs", { true })
  assert(refused(w.a) and refused(w.b))
  w.option(w.b, true); w.frames(6)
  assert(two(w.a), "A: " .. tostring(w.a.peer_bad))
  assert(two(w.b), "B: " .. tostring(w.b.peer_bad))
  w.option(w.a, false); w.frames(6)
  assert(refused(w.a) and refused(w.b), tostring(w.a.peer_bad) .. " " .. tostring(w.b.peer_bad))
  assert(w.a:_rules().free_mode ~= true)
end

function T.a_player_who_rejoins_is_decided_again()
  local w = duo("bpre", "bprs", { true, true })
  w.b.link = nil; wear(w.b); w.b:disconnect("cut"); w.frames(3)
  assert(not w.a.two_languages and not w.a.screen.langs and not w.b.two_languages, "nobody there")
  w.join(w.b)
  assert(two(w.a) and two(w.b), "back")
  -- back without the option: nothing is left on
  w.b.link = nil; wear(w.b); w.b:disconnect("cut"); w.frames(3)
  w.option(w.b, false)
  w.join(w.b)
  assert(refused(w.a) and refused(w.b))
  wear(w.a)
  assert(w.a:_rules().free_mode ~= true)
end

function T.a_partner_who_leaves_takes_the_mode_with_them()
  local w = duo("bpre", "bprs", { true, true })
  wear(w.b); w.b:leave(); w.frames(3)
  wear(w.a)
  assert(not w.a.two_languages and not w.a.screen.langs and w.a:_rules().free_mode ~= true and not policy.individual)
  assert(w.b:_rules().free_mode ~= true)
  -- the next one plays in this game's language
  w.b.test_rec, w.b.rom_crc, w.b.build_key = w.a.test_rec, w.a.rom_crc, w.a.build_key
  w.join(w.b)
  assert(w.a.peer_bad == nil and not w.a.two_languages)
end

-- ---- three seats: decided seat by seat ----

local function trio(ids, own)
  local relay = F.trio_relay()
  local w = { relay = relay, c = {}, env = {} }
  for i = 1, 3 do
    local env = env_at(8 + 2 * i)
    env.socket = relay.socket
    w.env[i], w.c[i] = env, client(env, ids[i])
    if own[i] then wear(w.c[i]); w.c[i]:set_own_language(true) end
  end
  function w.frames(n)
    for _ = 1, n do
      for i, c in ipairs(w.c) do
        wear(c)
        if c.sock then relay.pump(c.sock) end
        c:on_frame(); F.stub_frame(w.env[i])
      end
    end
  end
  function w.join(i)
    local c = w.c[i]
    wear(c)
    assert(c:join(w.c[1].room, "127.0.0.1"))
    w.frames(8)
  end
  wear(w.c[1]); assert(w.c[1]:host("127.0.0.1", nil, 3))
  w.frames(1)
  w.join(2)
  return w
end

local function bad_of(c, other) return c.peers[other.seat].bad end

local function all_two(w, n)
  for i = 1, n do
    local c = w.c[i]
    wear(c)
    assert(c.two_languages and c.screen.langs and c:_rules().free_mode ~= true, "seat " .. i)
    assert(c.peer_bad == nil, "seat " .. i .. " " .. tostring(c.peer_bad))
  end
end

function T.three_games_that_all_chose()
  local w = trio({ "bpre", "bprs", "bprf" }, { true, true, true })
  w.join(3)
  all_two(w, 3)
  -- no refusal is announced while the mode waits for the third to say who it is
  for i, x in ipairs(w.c) do
    wear(x)
    local notes = table.concat(x.test_notes, " / ")
    assert(not notes:find(require("lib.coop.common").say("note.peer_rom"), 1, true), "seat " .. i .. ": " .. notes)
  end
  -- two of one language and one of another: the mode is for the room
  w = trio({ "bpre", "bpre", "bprs" }, { true, true, true })
  wear(w.c[1])
  assert(not w.c[1].two_languages, "two games in one language")
  w.join(3)
  all_two(w, 3)
end

-- Seats i and j refuse each other or neither does, and two that play together have the same mode
local function agree(w, what)
  for i, x in ipairs(w.c) do
    for j, y in ipairs(w.c) do
      if i < j and x.in_room and y.in_room then
        local out = bad_of(x, y) == "rom"
        assert(out == (bad_of(y, x) == "rom"), what .. ": seats " .. i .. " and " .. j .. " disagree " .. tostring(bad_of(x, y))
          .. " " .. tostring(bad_of(y, x)))
        if not out then assert((x.two_languages == true) == (y.two_languages == true), what .. ": modes " .. i .. " " .. j) end
      end
    end
  end
end

-- A and B play in two languages and C is refused, by both and both ways; nothing of C's holds the two back
local function pair_and_a_third(w, what)
  local a, b, c = w.c[1], w.c[2], w.c[3]
  agree(w, what)
  for _, x in ipairs({ a, b }) do
    wear(x)
    assert(x.two_languages and x.screen.langs and x.pair.two_languages and x:_rules().free_mode ~= true, what)
    assert(not x:_other_build(), what .. ": the third's build does not stop a trade between the two")
  end
  assert(bad_of(a, b) == nil and bad_of(b, a) == nil, what .. " " .. tostring(bad_of(a, b)))
  assert(bad_of(a, c) == "rom" and bad_of(b, c) == "rom" and bad_of(c, a) == "rom" and bad_of(c, b) == "rom", what)
  assert(not c.two_languages and not c.screen.langs, what)
end

-- The thirds that cannot play in it: the same file as one of the two without the option, another language without it, another
-- game, and the English game's other file
local OUTSIDERS = { { "bpre" }, { "bprs" }, { "bprf" }, { "bpee", true }, { "bpre1", true } }

function T.a_third_that_cannot_is_the_only_one_refused()
  for _, one in ipairs(OUTSIDERS) do
    local w = trio({ "bpre", "bprs", one[1] }, { true, true, one[2] })
    all_two(w, 2)
    w.join(3)
    w.frames(30)
    pair_and_a_third(w, one[1])
    wear(w.c[3]) -- the words are in this game's language
    local notes = table.concat(w.c[3].test_notes, " / ")
    assert(notes:find(require("lib.coop.common").say("note.peer_rom"), 1, true), "it is told why: " .. notes)
    wear(w.c[3]); w.c[3]:leave(); w.frames(8)
    all_two(w, 2)
  end
end

function T.three_in_any_order_agree()
  local FILES = { { "bpre", true }, { "bprs", true }, { "bpre" } }
  for _, o in ipairs({ { 1, 2, 3 }, { 1, 3, 2 }, { 2, 1, 3 }, { 2, 3, 1 }, { 3, 1, 2 }, { 3, 2, 1 } }) do
    local ids, own = {}, {}
    for i, k in ipairs(o) do ids[i], own[i] = FILES[k][1], FILES[k][2] end
    local name = table.concat(o)
    -- one after another: what the first two settled stays
    local w = trio(ids, own)
    w.join(3); w.frames(30)
    agree(w, name)
    if own[1] and own[2] then pair_and_a_third(w, name) end
    -- all three before any has heard another
    local relay = F.trio_relay()
    local x = { relay = relay, c = {}, env = {} }
    for i = 1, 3 do
      local env = env_at(8 + 2 * i)
      env.socket = relay.socket
      x.env[i], x.c[i] = env, client(env, ids[i])
      if own[i] then wear(x.c[i]); x.c[i]:set_own_language(true) end
    end
    wear(x.c[1]); assert(x.c[1]:host("127.0.0.1", nil, 3))
    w.c, w.env, w.relay = x.c, x.env, relay
    for i, c in ipairs(x.c) do wear(c); if c.sock then relay.pump(c.sock) end; c:on_frame(); F.stub_frame(x.env[i]) end
    for i = 2, 3 do wear(x.c[i]); assert(x.c[i]:join(x.c[1].room, "127.0.0.1")) end
    w.frames(60)
    for i = 1, 3 do assert(x.c[i].in_room, name .. " in") end
    agree(w, name .. " at once")
  end
end

-- Three in a room before any of them has heard another
local function at_once(ids, own)
  local relay = F.trio_relay()
  local w = { relay = relay, c = {}, env = {} }
  for i = 1, 3 do
    local env = env_at(8 + 2 * i)
    env.socket = relay.socket
    w.env[i], w.c[i] = env, client(env, ids[i])
    if own[i] then wear(w.c[i]); w.c[i]:set_own_language(true) end
  end
  function w.frames(n)
    for _ = 1, n do
      for i, c in ipairs(w.c) do
        wear(c)
        if c.sock then relay.pump(c.sock) end
        c:on_frame(); F.stub_frame(w.env[i])
      end
    end
  end
  wear(w.c[1]); assert(w.c[1]:host("127.0.0.1", nil, 3))
  w.frames(1)
  for i = 2, 3 do wear(w.c[i]); assert(w.c[i]:join(w.c[1].room, "127.0.0.1")) end
  w.frames(60)
  return w
end

function T.three_at_once_wait_for_each_other()
  -- with a third that did not choose nobody starts before it is heard, whoever is heard first
  for _, ids in ipairs({ { "bpre", "bprs", "bpre" }, { "bpre", "bpre", "bprs" } }) do
    local own = { true, ids[2] == "bprs" or nil, ids[3] == "bprs" or nil }
    local w = at_once(ids, own)
    agree(w, "at once")
    for i, x in ipairs(w.c) do
      assert(x.in_room and not x.two_languages, "seat " .. i)
      for j, y in ipairs(w.c) do
        if i ~= j then assert((bad_of(x, y) == "rom") == (ids[i] ~= ids[j]), "seats " .. i .. " " .. j .. " " .. tostring(bad_of(x, y))) end
      end
    end
  end
  -- all chose: nobody is told of a refusal while the third is not heard yet
  local w = at_once({ "bpre", "bprs", "bprf" }, { true, true, true })
  all_two(w, 3)
  for i, x in ipairs(w.c) do
    wear(x)
    local notes = table.concat(x.test_notes, " / ")
    assert(not notes:find(require("lib.coop.common").say("note.peer_rom"), 1, true), "seat " .. i .. ": " .. notes)
  end
end

function T.a_newcomer_never_takes_the_place_of_one_that_was_in_it()
  local w = trio({ "bprs", "bprf", "bpre" }, { true, true, true })
  w.join(3)
  local a, b, c = w.c[1], w.c[2], w.c[3]
  all_two(w, 3)
  -- the lower seat is free: the English game's other file takes it
  local seat = b.seat
  wear(b); b:leave(); w.frames(8)
  b.test_rec, b.rom_crc, b.build_key = RECS.bpre1, string.format("%08x", RECS.bpre1.crc32), "build of bpre1"
  wear(b); b:set_own_language(true)
  w.join(2)
  w.frames(30)
  assert(b.seat == seat, "the same seat")
  agree(w, "a newcomer")
  wear(a); assert(a.two_languages and bad_of(a, c) == nil and bad_of(c, a) == nil, "the two stay")
  assert(bad_of(a, b) == "rom" and bad_of(c, b) == "rom" and bad_of(b, a) == "rom" and bad_of(b, c) == "rom")
end

-- a battle of the first two as the heartbeat test puts it; the pump is left out (no game under it)
local function fighting(w)
  local a, b = w.c[1], w.c[2]
  local seen = { beats = 0, trades = {} }
  for i, x in ipairs({ a, b }) do
    x.pair.pump, x.pair.room_stuck = function() end, function() end
    x.pair.state, x.pair.o, x.sid_seat[77] = "battle", { sid = 77, id = i - 1 }, i == 1 and b.seat or a.seat
  end
  a.ally, b.ally = b.seat, a.seat
  local on_pk, on_msg = a.pair.on_pk, b.trade.on_msg
  a.pair.on_pk = function(self, ...) seen.beats = seen.beats + 1; return on_pk(self, ...) end
  b.trade.on_msg = function(self, m) seen.trades[#seen.trades + 1] = m.t; return on_msg(self, m) end
  w.frames(120)
  return a, b, seen
end

function T.a_third_that_cannot_stops_neither_a_battle_nor_a_trade()
  for _, one in ipairs(OUTSIDERS) do
    local w = trio({ "bpre", "bprs", one[1] }, { true, true, one[2] })
    local a, b, seen = fighting(w)
    assert(seen.beats > 0)
    w.join(3); w.frames(600)
    seen.beats = 0; w.frames(600)
    assert(a.pair:busy() and b.pair:busy() and seen.beats > 0, one[1] .. ": the battle goes on")
    for _, t in ipairs({ "tp", "tc", "tk" }) do
      wear(a); a.sid_seat[55] = b.seat; b.sid_seat[55] = a.seat; a:send({ t = t, s = 55, to = b.seat })
    end
    w.frames(5)
    assert(#seen.trades == 3, one[1] .. ": the trade's messages arrive " .. #seen.trades)
  end
end

function T.a_partner_that_stops_being_able_ends_what_was_under_way()
  local w = trio({ "bpre", "bprs", "bpee" }, { true, true })
  local a, b = fighting(w)
  wear(a); a.trade.s = { sid = 55 }; a.sid_seat[55] = b.seat
  wear(b); b:set_own_language(false); w.frames(30)
  assert(bad_of(a, b) == "rom" and bad_of(b, a) == "rom")
  assert(a.pair.aborting and b.pair.aborting, "the battle is cancelled")
  assert(a.trade.s == nil or a.trade.s.lost, "and the trade")
  -- with two the same
  local d = duo("bpre", "bprs", { true, true })
  local lost = {}
  d.a._pair_lost = function(_, why) lost[#lost + 1] = why end
  d.option(d.b, false); d.frames(30)
  assert(d.a.peer_bad == "rom" and #lost == 1, "duo " .. #lost)
end

function T.a_member_cut_off_keeps_its_place_from_the_third()
  local w = trio({ "bpre", "bprs", "bpre" }, { true, true })
  w.join(3)
  local a, b, c = w.c[1], w.c[2], w.c[3]
  for _, restarted in ipairs({ false, true }) do
    w.relay.drop(b.sock); wear(b); b:disconnect("cut")
    if restarted then b.lg_seats, b.lg_story, b.test_own = nil, nil, false end
    w.frames(3)
    wear(a)
    assert(a.two_languages and bad_of(a, c) == "rom" and bad_of(c, a) == "rom", "while it is away")
    w.frames(400)
    assert(b.in_room, "back by itself")
    pair_and_a_third(w, restarted and "after a restart" or "after a cut")
  end
  -- it leaves for good: decided again, and the two of one file play as ever
  wear(b); b:leave(); w.frames(30)
  assert(not a.two_languages and not c.two_languages and bad_of(a, c) == nil and bad_of(c, a) == nil,
    tostring(bad_of(a, c)) .. " " .. tostring(bad_of(c, a)))
  assert(a.peers[c.seat].remote and c.peers[a.seat].remote, "and see each other")
end

function T.a_game_back_while_another_is_still_away_joins_the_mode_that_waits()
  local w = trio({ "bpre", "bprs", "bpre" }, { true, true, true })
  w.join(3)
  local a, b, c = w.c[1], w.c[2], w.c[3]
  all_two(w, 3)
  -- the one of the other language is cut off and stays away
  w.relay.drop(b.sock); wear(b); b:disconnect("cut")
  b.reconnect_at = b.frame + 1000000
  w.frames(3)
  -- the third's app restarts and takes its seat back before the server has seen it leave
  w.relay.rooms[a.room].seats[c.seat], c.sock.room = nil, nil
  wear(c); c:disconnect("cut")
  c.lg_seats, c.lg_story = nil, nil
  w.frames(600)
  assert(c.in_room and c.seat == 2 and not b.in_room)
  a.hi_key = nil -- the first one says hello again, as it does on any change of its own
  w.frames(30)
  for _, x in ipairs({ a, c }) do
    wear(x)
    assert(x.two_languages and x.screen.langs, "seat " .. x.seat)
  end
  assert(bad_of(a, c) == nil and bad_of(c, a) == nil, tostring(bad_of(a, c)))
  b.reconnect_at = b.frame
  w.frames(600)
  all_two(w, 3)
end

function T.the_two_find_each_other_again_after_every_connection_dropped()
  -- the third drops with them, or stays: then the first one back is alone with it and has to remember the other
  for n, who in ipairs({ { 2, 3, 1 }, { 1, 2 } }) do
    local w = trio({ "bpre", "bprs", "bpre" }, { true, true })
    w.join(3)
    pair_and_a_third(w, "before " .. n)
    for _, i in ipairs(who) do w.relay.drop(w.c[i].sock); wear(w.c[i]); w.c[i]:disconnect("cut") end
    w.frames(1500)
    for i, x in ipairs(w.c) do assert(x.in_room, "seat " .. i .. " back") end
    pair_and_a_third(w, "after " .. n)
  end
end

local function flag()
  for id = 0x60, 0x700 do if policy.base(id) ~= 0 and not policy.legend[id] then return id end end
end
local function bit(c, id) local f = c.save:flags_raw(); return (f:byte(id // 8 + 1) >> (id % 8)) & 1 end

-- Each player's own story by the host's rules, a flag written by each of the first two: whatever happens to the mode, neither ever
-- gets the other's, and the story cannot be made shared while they differ.
local function story_rig(w, ids)
  local a, b = w.c[1], w.c[2]
  wear(a); assert(a:set_rule("free_mode", true))
  w.frames(60)
  local one = flag()
  local two = one + 1
  while policy.base(two) == 0 or policy.legend[two] do two = two + 1 end
  wear(a); a.save:write_flag(one, 1)
  wear(b); b.save:write_flag(two, 1)
  w.frames(200)
  return function(what)
    w.frames(200)
    wear(a); assert(bit(a, two) == 0 and bit(a, one) == 1, ids .. ", " .. what .. ": the host got the other's story")
    wear(b); assert(bit(b, one) == 0 and bit(b, two) == 1, ids .. ", " .. what .. ": the guest got the other's story")
  end
end

function T.stories_apart_are_never_joined_by_two_languages()
  for _, ids in ipairs({ { "bpre", "bprs" }, { "bpre", "bprs", "bprf" }, { "bpre", "bprs", "bpre" }, { "bpre", "bpre", "bprs" },
    { "bpre", "bprs", "bpee" } }) do
    local name, three = table.concat(ids, "+"), ids[3] ~= nil
    local w
    if three then
      w = trio(ids, { true, true, true })
      w.join(3); w.frames(60)
    else
      w = duo(ids[1], ids[2], { true, true })
      w.c, w.relay = { w.a, w.b }, w.relay
      w.frames(60)
    end
    local a, b, c = w.c[1], w.c[2], w.c[3]
    local apart = story_rig(w, name)
    local function no_merge(what)
      apart(what)
      wear(a)
      if a.two_languages or ids[2] == ids[1] then assert(not a:set_rule("free_mode", false), name .. ", " .. what .. ": shared while apart") end
      apart(what .. ", asked")
    end
    no_merge("playing")
    wear(b); b:set_own_language(false); no_merge("the option off")
    wear(b); b:set_own_language(true); no_merge("the option on again")
    if three then
      w.relay.drop(b.sock); wear(b); b:disconnect("cut"); no_merge("a cut")
      wear(c); c:leave(); no_merge("the third left")
      wear(c); assert(c:join(a.room, "127.0.0.1")); no_merge("the third back")
      wear(b); b:leave(); w.frames(30)
      wear(b); assert(b:join(a.room, "127.0.0.1")); no_merge("the second back after leaving")
    end
  end
end

function T.alone_in_a_room_of_three_the_mode_is_off()
  for _, quit in ipairs({ true, false }) do
    local w = trio({ "bpre", "bprs", "bprf" }, { true, true, true })
    all_two(w, 2)
    local a, b = w.c[1], w.c[2]
    wear(b)
    if quit then b:leave() else w.relay.drop(b.sock); b.joining, b.link = nil, nil; b:disconnect("cut") end
    w.frames(60)
    wear(a)
    assert(not a.two_languages and not a.screen.langs and not a.pair.two_languages, quit and "quit" or "cut")
    end
end

function T.a_seat_handed_to_another_language_is_decided_again()
  local w = trio({ "bpre", "bpre", "bpre" }, { true, true, true })
  w.join(3)
  for i, x in ipairs(w.c) do assert(not x.two_languages, "seat " .. i) end
  local third = w.c[3]
  local seat = third.seat
  wear(third); third:leave(); w.frames(6)
  third.test_rec, third.rom_crc, third.build_key = RECS.bprs, string.format("%08x", RECS.bprs.crc32), "build of bprs"
  w.join(3)
  assert(third.seat == seat, "the same seat")
  all_two(w, 3)
  wear(third); third:leave(); w.frames(6)
  for i = 1, 2 do assert(not w.c[i].two_languages and not w.c[i].screen.langs, "seat " .. i .. " after it left") end
  third.own_language = nil
  w.join(3)
  for i, x in ipairs(w.c) do assert(not x.two_languages, "seat " .. i .. " without the option") end
  assert(bad_of(w.c[1], third) == "rom")
end

function T.a_cut_off_seat_of_three()
  local w = trio({ "bpre", "bprs", "bprf" }, { true, true, true })
  w.join(3)
  local b = w.c[2]
  w.relay.drop(b.sock); wear(b); b:disconnect("cut")
  assert(not b.two_languages, "the one cut off")
  w.frames(3)
  all_two({ c = { w.c[1], w.c[3] } }, 2)
  w.frames(400)
  assert(b.in_room, "back by itself")
  all_two(w, 3)
end

-- ---- the scenes: a script position travels as the reference's ("rp", "rk", "rzb"), never as one language's own address

local POS = { group = 0, map = 9, x = 10, y = 10, dir = 1 }

-- One script both games run: the address in English FireRed (the reference) and in Spanish, where it has moved
local function script_pair()
  for _, r in ipairs(RANGES.bprs) do
    if r[1] ~= r[2] and r[3] >= 16 then return r[1] + 4, r[2] + 4 end
  end
end

local function sent(c, t)
  local out, json = {}, require("lib.json")
  for _, line in ipairs(c.test_sent) do
    local m = json.decode(line)
    if m.t == t then out[#out + 1] = m end
  end
  return out
end

-- what c's game holds of the last request it took, seen as it takes it (the next frame may already have answered it)
local function watch_requests(c)
  local got = {}
  local real = c._on_ls_request
  c._on_ls_request = function(self, msg, from)
    real(self, msg, from)
    got.n, got.p = (got.n or 0) + 1, self.ls_in and self.ls_in.p or nil
  end
  return got
end

local function kept(c, p) c.snap = { st = "x", p = p, s = 3, key = p .. ":3" } end

local function watch_rollback(c)
  local seen = { n = 0 }
  c._rollback = function(self) seen.n, self.snap = seen.n + 1, nil end
  return seen
end

local function send(w, c, msg) wear(c); c:send(msg); w.frames(3) end

function T.a_scene_request_names_its_script_for_the_other_language()
  local en, es = script_pair()
  for _, way in ipairs({ { "a", "b", en, es }, { "b", "a", es, en } }) do
    local w = duo("bpre", "bprs", { true, true })
    local asker, other = w[way[1]], w[way[2]]
    local got = watch_requests(other)
    wear(asker); asker:_ls_blocked(POS, way[3]); w.frames(3)
    local q = sent(asker, "zq")[1]
    assert(q, "asked")
    assert(q.p == nil and q.rp == en, "the reference's position: " .. tostring(q.p) .. " " .. tostring(q.rp))
    assert(got.p == way[4], string.format("its own address, %x not %s", way[4], tostring(got.p)))
  end
end

function T.a_script_the_reference_does_not_know_is_not_asked_about()
  local w = duo("bpre", "bprs", { true, true })
  wear(w.b); w.b:_ls_blocked(POS, 0x08000010) -- test address: in no script range
  w.frames(3)
  assert(#sent(w.b, "zq") == 0 and w.b.ls_out == nil)
  assert(w.b.test_notes[#w.b.test_notes]:find("no puede seguir", 1, true), "and the player hears it, in Spanish")
end

function T.a_cut_link_names_the_scene_to_go_back_to()
  local en, es = script_pair()
  local w = duo("bpre", "bprs", { true, true })
  local back = watch_rollback(w.b)
  wear(w.b); kept(w.b, es)
  w.a.rb_told = en .. ":3"
  w.frames(10)
  local z = sent(w.a, "zb")[1]
  assert(z and z.k == nil and z.rk == en .. ":3", "the reference's key")
  assert(back.n == 1, "the partner went back too")
end

function T.the_answer_to_it_is_read_in_the_same_names()
  local en, es = script_pair()
  local w = duo("bpre", "bprs", { true, true })
  watch_rollback(w.b)
  wear(w.b); kept(w.b, es)
  w.a.rb_told = en .. ":3"
  w.frames(10)
  local answer
  for _, m in ipairs(sent(w.b, "state")) do answer = m.rzb or m.zb and error("an own-form echo") or answer end
  assert(answer == en .. ":3", "echoed: " .. tostring(answer))
  assert(w.a.rb_told == nil, "and the story stopped waiting, long before an old game's time is up")
end

function T.an_invitation_names_its_moment_for_the_other_language()
  local en, es = script_pair()
  local w = duo("bpre", "bprs", { true, true })
  wear(w.a); w.a:_invite_send(POS, en); w.frames(3)
  local v = sent(w.a, "iv")[1]
  assert(v and v.p == nil and v.rp == en)
  assert(w.b.invite_in and w.b.invite_in.p == es, "its own address")
  -- both ask about one moment: each asking is the other's Go, though each game has it elsewhere
  local g = duo("bpre", "bprs", { true, true })
  wear(g.b); g.b:_invite_send(POS, es, true); g.frames(3)
  wear(g.a); g.a:_invite_send(POS, en, true); g.frames(3)
  assert(g.a.invite_out.ok and g.b.invite_out.ok, "one moment")
end

function T.a_crafted_position_runs_nothing()
  local en, es = script_pair()
  local w = duo("bpre", "bprs", { true, true })
  local got, back = watch_requests(w.b), watch_rollback(w.b)
  local bad = { false, 0, -1, 1.5, tostring(en), true, {}, { en }, math.maxinteger, math.mininteger, 0x08000010 }
  for n, rp in ipairs(bad) do
    local refused = #sent(w.b, "zn")
    if rp == false then rp = nil end
    send(w, w.a, { t = "zq", s = n, rp = rp, g = 0, m = 9, lt = 0, f = 0, x = 10, y = 10, d = 1 })
    assert(got.n == n and got.p == nil, "case " .. n)
    local no = sent(w.b, "zn")[refused + 1]
    assert(no and no.s == n and no.why == "later", "refused, case " .. n)
  end
  -- an own address, the receiver's or the sender's, is not read between two languages
  for i, p in ipairs({ es, en }) do
    send(w, w.a, { t = "zq", s = 20 + i, p = p, g = 0, m = 9, lt = 0, f = 0 })
    assert(got.p == nil)
  end
  for _, msg in ipairs({ { k = es .. ":3" }, { rk = en }, { rk = {} }, { rk = "x:3" }, { rk = en .. ":3x" }, { rk = string.rep("1", 50) .. ":3" },
      { rk = en .. ":4" }, { rk = es .. ":3" } }) do
    wear(w.b); kept(w.b, es)
    msg.t = "zb"
    send(w, w.a, msg)
    assert(back.n == 0, "went back for " .. tostring(msg.k or msg.rk))
  end
  for n, rp in ipairs({ false, tostring(en), 0x08000010, {} }) do
    if rp == false then rp = nil end
    wear(w.b); w.b.invite_in = nil
    send(w, w.a, { t = "iv", s = 30 + n, rp = rp, p = es })
    assert(w.b.invite_in and math.type(w.b.invite_in.p) ~= "integer", "invitation case " .. n)
  end
end

function T.one_language_keeps_its_own_addresses_on_the_wire()
  local en = script_pair()
  local w = duo("bpre", "bpre", { true, true })
  local got = watch_requests(w.b)
  wear(w.a); w.a:_ls_blocked(POS, en); w.frames(3)
  local q = sent(w.a, "zq")[1]
  assert(q.p == en and q.rp == nil and got.p == en)
  w.a.rb_told = en .. ":3"
  w.frames(10)
  local z = sent(w.a, "zb")[1]
  assert(z.k == en .. ":3" and z.rk == nil and w.a.rb_told == nil)
  -- and the forms of two languages mean nothing to it
  local back = watch_rollback(w.b)
  wear(w.b); kept(w.b, en)
  send(w, w.a, { t = "zb", rk = en .. ":3" })
  assert(back.n == 0)
  send(w, w.a, { t = "zq", s = 9, rp = en, g = 0, m = 9 })
  assert(got.p == nil and sent(w.b, "zn")[#sent(w.b, "zn")].why == "later")
end

-- With the option off nothing new leaves the game: an app without the option would read these fields differently (protocol.md).
function T.with_the_option_off_no_message_takes_the_form_of_two_languages()
  local en = script_pair()
  local w = duo("bpre", "bpre", {})
  wear(w.a); w.a:_ls_blocked(POS, en); w.frames(3)
  w.a.rb_told = en .. ":3"
  w.frames(10)
  local q, z = sent(w.a, "zq")[1], sent(w.a, "zb")[1]
  assert(q.p == en and z.k == en .. ":3")
  local json = require("lib.json")
  for _, c in ipairs({ w.a, w.b }) do
    for _, line in ipairs(c.test_sent) do
      local m = json.decode(line)
      assert(m.lg == nil and m.rp == nil and m.rk == nil and m.rzb == nil and m.mn == nil, line)
      assert(type(m.rc) ~= "string" or m.rc:sub(1, 2) ~= "2:", line)
    end
  end
end

for name, fn in pairs(T) do T[name] = clean(fn) end
return T
