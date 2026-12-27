-- SPDX-License-Identifier: GPL-3.0-or-later

-- The connection when it fails or the server says no (lib/coop/net.lua, messages.lua): when the client goes back, how long it
-- waits, what it tells the player and what it does after each refusal. One client against the in-memory relay (test/fake.lua).
local F = require("test.fake")
local Coop = require("lib.coop")
local json = require("lib.json")
local T = {}

local function setup()
  local relay = F.relay()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local w = { relay = relay, env = env, notes = {}, events = {}, sent = {}, made = 0 }
  local real = relay.handle
  -- w.refuse: the relay answers create/join with this error; w.mute: it takes them and answers nothing
  relay.handle = function(s, msg)
    w.sent[#w.sent + 1] = msg
    if msg.t == "create" or msg.t == "join" then
      if w.mute then return end
      if w.refuse then s.inbox[#s.inbox + 1] = json.encode({ t = "error", code = w.refuse }) .. "\n"; return end
    end
    local code = s.room
    real(s, msg)
    -- as server.mjs: a room nobody is left in after a "leave" goes; after a mere drop it is kept
    if msg.t == "leave" and code and relay.rooms[code] and #relay.rooms[code] == 0 then relay.rooms[code] = nil end
  end
  env.socket = function()
    w.made = w.made + 1
    local s = relay.socket()
    if w.unreachable then s.connect = function() return false, "unreachable" end end
    return s
  end
  env.notify = function(text) w.notes[#w.notes + 1] = text end
  local c = Coop.new(env)
  w.c = c
  function w.frames(n)
    for _ = 1, n do
      if c.sock then c.sock:poll() end
      c:on_frame(); F.stub_frame(env)
    end
  end
  --- a clock that goes with w.seconds: `speed` times as many frames go by in each (fast-forward)
  function w.clocked(speed)
    local now = 1000
    env.time = function() return now end
    function w.seconds(n)
      for _ = 1, n do w.frames(60 * (speed or 1)); now = now + 1 end
    end
  end
  function w.host()
    assert(c:host("127.0.0.1"))
    w.frames(2)
    assert(c.in_room)
  end
  function w.drop() c:disconnect("lost", "test") end
  --- frames until the next connection is made (nil: none within `limit`)
  function w.until_connect(limit)
    local before = w.made
    for i = 1, limit do
      w.frames(1)
      if w.made > before then return i end
    end
  end
  function w.count(t)
    local n = 0
    for _, m in ipairs(w.sent) do if m.t == t then n = n + 1 end end
    return n
  end
  return w
end

function T.reconnecting_ends_with_a_join()
  local w = setup(); w.host(); w.drop()
  assert(w.c.reconnect_at, "going back")
  assert(w.until_connect(Coop.RECONNECT_EVERY + 5))
  w.frames(3)
  assert(w.c.in_room and w.c.reconnect_at == nil, "back in the room: not reconnecting any more")
end

-- "reconnecting" (the app's "This device lost the connection") is this client's own connection: a partner who says nothing for
-- minutes (choosing an attack) does not set it, at any game speed, while the server answers; a server gone silent does
function T.only_a_lost_connection_is_reconnecting()
  for _, speed in ipairs({ 1, 4 }) do
    local w = setup(); w.clocked(speed); w.host()
    local partner = w.relay.socket()
    partner:connect(); partner:send(json.encode({ t = "join", room = w.c.room }) .. "\n")
    w.frames(3)
    assert(w.c.partner_present, "the partner is in")
    local made = w.made
    for _ = 1, 180 do
      w.seconds(1)
      assert(w.c.in_room and w.c.reconnect_at == nil, "a silent partner is not a lost connection")
    end
    assert(w.made == made, "the same connection all along")
    w.relay.handle = function() end -- now the line is dead: nothing this client sends gets an answer
    w.seconds(40)
    assert(not w.c.in_room and w.c.reconnect_at, "a dead line is")
  end
end

-- A room nobody played in for two hours is put away by the relay, which tells its players and closes their lines: the game goes back
-- to its own seat by itself, and the notice is given once for each time
function T.a_room_put_away_as_idle_is_joined_again_by_itself()
  local w = setup(); w.host()
  local code = w.c.room
  for time = 1, 3 do
    w.c.sock.inbox[#w.c.sock.inbox + 1] = json.encode({ t = "error", code = "room_idle", msg = "x" }) .. "\n"
    w.frames(1)
    w.drop()
    assert(w.until_connect(Coop.RECONNECT_EVERY * 3), "asks again, time " .. time)
    w.frames(3)
    assert(w.c.in_room and w.c.room == code and w.sent[#w.sent].t ~= "create", "back in its room, time " .. time)
  end
  local n, text = 0, require("lib.strings").get("note.room_idle")
  for _, note in ipairs(w.notes) do if note == text then n = n + 1 end end
  assert(n == 3, "told once each time, not " .. n)
end

function T.leaving_stops_reconnecting()
  local w = setup(); w.host(); w.drop()
  w.c:leave()
  assert(w.c.reconnect_at == nil, "left: not reconnecting")
  assert(not w.until_connect(5000), "no connection after leaving")
  w.host(); w.c:leave() -- and from inside a room
  assert(w.c.reconnect_at == nil)
end

function T.a_room_that_is_gone_stops_reconnecting()
  local w = setup(); w.host(); w.drop()
  w.refuse = "no_such_room"
  assert(w.until_connect(Coop.RECONNECT_EVERY + 5))
  w.frames(3)
  assert(w.c.link == nil and w.c.reconnect_at == nil, "gone: not reconnecting")
  assert(not w.until_connect(5000))
end

local function events(w)
  w.env.event = function(e) w.events[#w.events + 1] = e end
end

-- the portal goes back by the pair key to the room the event names: a return that is refused names it too, not only a first join
function T.a_room_that_is_gone_is_named_on_a_return()
  local w = setup(); events(w); w.host()
  local room = w.c.room
  w.drop()
  w.refuse = "no_such_room"
  assert(w.until_connect(Coop.RECONNECT_EVERY + 5))
  w.frames(3)
  local said
  for _, e in ipairs(w.events) do if e.code == "no_room" then said = e.room end end
  assert(room and said == room, "the room is named: " .. tostring(said) .. " for " .. tostring(room))
end

local function times(list, what)
  local n = 0
  for _, v in ipairs(list) do if v == what then n = n + 1 end end
  return n
end

function T.a_refusal_that_will_not_change_stops_the_retries()
  for _, code in ipairs({ "no_such_room", "update_required", "queue_full" }) do
    local w = setup(); w.host(); w.drop()
    w.refuse = code
    assert(w.until_connect(Coop.RECONNECT_EVERY + 5), code)
    w.frames(3)
    assert(w.c.link == nil and w.c.joining == nil and w.c.reconnect_at == nil, code .. ": stops")
    assert(not w.until_connect(3000), code .. ": no more connections")
  end
  -- queue_full comes to a game that is in its room, just before the relay closes the connection
  local w = setup(); w.host()
  w.c.sock.inbox[1] = json.encode({ t = "error", code = "queue_full" }) .. "\n"
  w.frames(3)
  assert(not w.c.in_room and w.c.reconnect_at == nil and not w.until_connect(3000), "queue_full in the room: stops")
end

-- Closed and opened again at once: the relay still holds the seat of the game that went (a Local game's gives it back after 10 s
-- of silence), so the first answer is "room full" and it stops being true a moment later
function T.a_seat_not_given_back_yet_is_asked_for_again()
  for _, how in ipairs({ "join", "return" }) do
    local w = setup(); w.clocked()
    if how == "return" then w.host(); w.drop() else w.relay.handle(w.relay.socket(), { t = "create" }) end
    events(w)
    w.refuse = "room_full"
    if how == "join" then assert(w.c:join("R001", "127.0.0.1")) else assert(w.until_connect(Coop.RECONNECT_EVERY + 5)) end
    local asked
    for s = 1, 40 do
      if s == 11 then w.refuse = nil end
      w.seconds(1)
      if w.c.in_room then asked = s; break end
    end
    assert(asked and asked <= 14, how .. ": in by itself, " .. tostring(asked) .. " s after the refusal")
    assert(#w.events == 0, how .. ": nothing was wrong, so no notice")
    assert(times(w.notes, require("lib.strings").get("note.join_retry")) == 1, how .. ": told once that it is being tried")
  end
end

-- and a room that is really full says so, once, after a wait that does not come near the relay's limit of wrong codes (20 a minute)
function T.a_room_that_stays_full_says_so_and_stops()
  for _, speed in ipairs({ 1, 4 }) do -- fast-forward does not ask faster
    local w = setup(); w.clocked(speed); events(w)
    w.refuse = "room_full"
    assert(w.c:join("R001", "127.0.0.1"))
    local told
    for s = 1, 25 do
      w.seconds(1)
      if not told and #w.events > 0 then told = s end
    end
    assert(#w.events == 1 and w.events[1].code == "room_full", "one notice, got " .. #w.events)
    assert(told > 10 and told <= 20, "after " .. tostring(told) .. " s")
    assert(w.count("join") <= 6, w.count("join") .. " tries")
    assert(w.c.link == nil and w.c.joining == nil and w.c.reconnect_at == nil and not w.until_connect(1000), "stops")
    w.refuse = nil -- a try by hand starts over
    w.relay.handle(w.relay.socket(), { t = "create" })
    assert(w.c:join("R001", "127.0.0.1")); w.frames(3)
    assert(w.c.in_room)
  end
end

function T.a_not_now_refusal_is_asked_again_slowly()
  for _, code in ipairs({ "server_busy", "maintenance", "too_many_attempts", "too_many_connections", "too_many_rooms" }) do
    local w = setup()
    w.refuse = code
    assert(w.c:join("R001", "127.0.0.1"))
    w.frames(3)
    local after = w.until_connect(20000)
    assert(after and after > 1500, code .. ": asked again, much later: " .. tostring(after))
  end
end

function T.any_other_refusal_is_retried_as_a_drop_is()
  local w = setup(); w.host(); w.drop()
  w.refuse = "something_new"
  assert(w.until_connect(Coop.RECONNECT_EVERY + 5))
  w.frames(3)
  local after = w.until_connect(Coop.RECONNECT_EVERY * 2 + 5)
  assert(after, "asked again soon")
end

-- the portal gets an event (notices.gd words it); bare mGBA gets the text: each code has its own, with what to do next
function T.every_refusal_a_player_can_meet_has_its_own_text()
  local seen = {}
  for _, code in ipairs({ "no_such_room", "room_full", "update_required", "queue_full", "server_busy", "maintenance",
    "too_many_attempts", "too_many_connections", "too_many_rooms", "room_idle", "rate_limited" }) do
    local w = setup(); w.clocked()
    w.refuse = code
    local wait = code == "room_full" and 20 or 1 -- told once it stays full
    assert(w.c:join("R001", "127.0.0.1"))
    w.seconds(wait)
    local text = w.notes[#w.notes]
    assert(text and text ~= require("lib.strings").get("note.server_error"), code .. " has no text of its own")
    assert(not seen[text], code .. " shares its text")
    seen[text] = true
    local p = setup(); p.clocked(); events(p)
    p.refuse = code
    p.c:join("R001", "127.0.0.1")
    p.seconds(wait)
    assert(#p.events == 1, code .. ": one event, got " .. #p.events)
  end
end

local function intervals(w, n)
  local list = {}
  for i = 1, n do list[i] = w.until_connect(5000) end
  return list
end

-- 5, 10, then 20 s, each with some spread downwards: the first is never slower than the fixed 5 s it replaces
function T.the_waits_double_up_to_twenty_seconds_with_some_spread()
  local first, different = nil, false
  for _ = 1, 4 do
    local w = setup(); w.host()
    w.unreachable = true
    w.drop()
    local got = intervals(w, 6)
    for i, seconds in ipairs({ 5, 10, 20, 20, 20, 20 }) do
      local d = seconds * 60
      assert(got[i] and got[i] <= d and got[i] >= d * 3 // 4, "retry " .. i .. ": " .. tostring(got[i]))
    end
    local key = table.concat(got, ",")
    if first and key ~= first then different = true end
    first = first or key
  end
  assert(different, "the same waits for everybody")
end

-- Two of three turned their games off and on while the third had no network: when it came back, that game was still in a wait of up to
-- a minute, and the other two stood there. However long the cut, everybody is back within 20 s of its end
function T.a_long_cut_does_not_leave_a_long_wait_behind_it()
  for _, cut in ipairs({ 40, 80, 150 }) do
    local w = setup(); w.host()
    w.unreachable = true; w.drop()
    w.frames(cut * 60)
    w.unreachable = false
    local after = w.until_connect(5000)
    assert(after and after <= 1200, "a cut of " .. cut .. " s, and back " .. tostring(after) .. " frames after it")
    w.frames(3)
    assert(w.c.in_room)
  end
end

-- a server that answers "not now" is full or closed for repairs: that one is left alone for longer
function T.a_not_now_refusal_keeps_the_long_waits()
  local w = setup(); w.host(); w.drop()
  w.refuse = "server_busy"
  assert(w.until_connect(Coop.RECONNECT_EVERY + 5)); w.frames(3)
  for i, seconds in ipairs({ 40, 40, 40, 60, 60 }) do
    local got = w.until_connect(5000); w.frames(3)
    assert(got and got + 3 >= seconds * 45 and got <= seconds * 60, "wait " .. i .. ": " .. tostring(got))
  end
end

function T.a_success_or_a_try_by_hand_starts_the_waits_again()
  local w = setup(); w.host()
  w.unreachable = true; w.drop()
  intervals(w, 4)
  w.unreachable = false
  assert(w.until_connect(5000))
  w.frames(3)
  assert(w.c.in_room)
  w.drop()
  assert(w.until_connect(5000) <= 300, "after a success the first retry is quick again")
  w.frames(3)
  w.unreachable = true; w.drop()
  intervals(w, 4)
  w.unreachable = false
  assert(w.c:join("R001", "127.0.0.1")) -- by hand
  w.drop()
  assert(w.until_connect(5000) <= 300, "after a try by hand too")
end

-- the draws the game takes (battle and randomizer seeds) are not moved by a reconnect
function T.the_spread_leaves_the_random_generator_alone()
  local w = setup(); w.host()
  math.randomseed(42)
  local want = math.random(1, 1000000)
  math.randomseed(42)
  w.unreachable = true; w.drop()
  intervals(w, 3)
  assert(math.random(1, 1000000) == want)
end

-- a return that is refused is asked again and again: the player hears of it once, and again only after something changed
function T.a_refused_return_is_told_once()
  local w = setup(); w.host(); w.drop()
  local codes = {}
  w.env.event = function(e) codes[#codes + 1] = e.reason or e.code end
  w.refuse = "maintenance"
  for _ = 1, 4 do assert(w.until_connect(5000)); w.frames(3) end
  assert(times(codes, "maintenance") == 1, "told " .. times(codes, "maintenance") .. " times")
  w.refuse = "too_many_rooms" -- another kind is news
  assert(w.until_connect(5000)); w.frames(3)
  assert(times(codes, "too_many_rooms") == 1)
  w.refuse = nil
  assert(w.until_connect(5000)); w.frames(3)
  assert(w.c.in_room)
  w.drop(); w.refuse = "maintenance" -- another time it happens
  assert(w.until_connect(5000)); w.frames(3)
  assert(times(codes, "maintenance") == 2)
end

function T.a_join_that_keeps_losing_its_socket_says_so_once()
  local w = setup(); w.mute = true
  assert(w.c:join("R001", "127.0.0.1"))
  for _ = 1, 4 do w.drop(); assert(w.until_connect(5000)) end
  assert(times(w.notes, require("lib.strings").get("note.join_retry")) == 1)
end

local function rooms(w)
  local n = 0
  for _ in pairs(w.relay.rooms) do n = n + 1 end
  return n
end

function T.a_room_asked_for_on_a_dropped_socket_is_asked_for_again()
  local w = setup(); w.mute = true
  assert(w.c:host("127.0.0.1"))
  w.drop()
  w.mute = false
  assert(w.until_connect(Coop.RECONNECT_EVERY + 5))
  w.frames(3)
  assert(w.c.in_room and w.c.is_host and w.count("create") == 2 and rooms(w) == 1)
  assert(w.c.reconnect_at == nil)
end

-- the relay made the room and the answer never came: the client takes it back before asking again, so one room is left
function T.a_room_made_without_the_answer_arriving_is_not_left_behind()
  local w = setup()
  assert(w.c:host("127.0.0.1"))
  assert(rooms(w) == 1)
  w.c.sock.inbox = {} -- the answer is lost on the way
  w.c:disconnect("lost", "no answer")
  assert(rooms(w) == 0, "left behind")
  assert(w.until_connect(Coop.RECONNECT_EVERY + 5))
  w.frames(3)
  assert(w.c.in_room and rooms(w) == 1)
end

-- "Trying again..." is true of a first try too: the server could not even be reached
function T.a_first_try_that_cannot_connect_is_tried_again()
  for _, how in ipairs({ "host", "join" }) do
    local w = setup()
    if how == "join" then
      local other = w.relay.socket()
      w.relay.handle(other, { t = "create" })
    end
    w.unreachable = true
    if how == "host" then assert(not w.c:host("127.0.0.1")) else assert(not w.c:join("R001", "127.0.0.1")) end
    assert(w.notes[#w.notes] == require("lib.strings").get("note.join_retry") and w.c.reconnect_at, how)
    w.unreachable = false
    assert(w.until_connect(Coop.RECONNECT_EVERY + 5), how)
    w.frames(3)
    assert(w.c.in_room and w.c.reconnect_at == nil, how)
  end
end

-- a partner who left on purpose is not waited for, and the game does not say it is
function T.a_partner_who_left_is_not_said_to_be_waited_for()
  local w = setup(); w.host()
  local get = require("lib.strings").get
  w.c.partner_present = true
  w.c:_handle({ t = "peer_left", quit = true })
  assert(w.notes[#w.notes] == get("note.partner_quit"):format(w.c:_partner_name()), tostring(w.notes[#w.notes]))
  w.c.partner_present = true
  w.c:_handle({ t = "peer_left" })
  assert(w.notes[#w.notes] == get("note.partner_gone"))
end

-- An older relay does not know "pairkey" and forwards it like any game message: a partner could hand over a key of its own
local function key_from_partner(ga)
  local w = setup()
  w.relay.ga = ga
  local got = {}
  w.env.pair = function(e) if e.code == "pair_key" then got[#got + 1] = e.k end end
  w.c:pair_have("")
  w.host()
  local p = w.relay.socket()
  p:connect("127.0.0.1", 7777)
  p:send(json.encode({ t = "join", room = w.c.room, v = Coop.PROTO, ga = true }) .. "\n")
  w.frames(3)
  assert(w.c.partner_present, "the partner is in")
  local asked = 0
  for _, m in ipairs(w.sent) do if m.t == "pairkey" then asked = asked + 1 end end
  w.c:_handle({ t = "pairkey", k = ("ab"):rep(32) })
  w.c:_handle({ t = "pairkey", wait = 1 })
  return got, asked, w.c.pk_at
end

function T.a_pair_key_is_only_taken_from_a_relay_that_keeps_them()
  local got, asked, at = key_from_partner(false)
  assert(#got == 0, "an older relay forwarded the partner's own key and it was taken")
  assert(asked == 0 and at == nil, "nothing is asked of a relay that would only forward it")
  got, asked, at = key_from_partner(true)
  assert(#got == 1 and asked == 1 and at, "the relay's own answer is taken")
end

-- "ok" from the relay: both hold the same pair key, so the partner is the one of that entry of the friends list
function T.the_portal_is_told_that_both_hold_the_same_pair_key()
  for _, keeps in ipairs({ true, false }) do
    local w = setup()
    w.relay.ga = keeps
    local got = {}
    w.env.pair = function(e) got[#got + 1] = e.code .. ":" .. tostring(e.room) end
    w.c:pair_have(("ab"):rep(32))
    w.host()
    local p = w.relay.socket()
    p:connect("127.0.0.1", 7777)
    p:send(json.encode({ t = "join", room = w.c.room, v = Coop.PROTO, ga = true }) .. "\n")
    w.frames(3)
    got = {}
    w.c:_handle({ t = "pairkey", ok = true })
    assert(table.concat(got, ",") == (keeps and "pair_same:" .. w.c.room or ""), "an older relay would only forward the partner's word: " .. table.concat(got, ","))
  end
end

-- "Remove player" in an online room (docs/protocol.md "Removing a player"): only the host asks; the relay's answer drops the pair
-- key this game asked with and tells the portal the new invitation code
function T.only_the_host_removes_and_the_answer_drops_the_pair_key()
  local w = setup()
  local told = {}
  w.env.pair = function(e) told[#told + 1] = e end
  w.c:pair_have(("cd"):rep(32))
  assert(not w.c:remove(1), "no room yet")
  w.host()
  w.c.is_host = false
  assert(not w.c:remove(1) and w.count("remove") == 0, "a guest does not ask")
  w.c.is_host = true
  assert(w.c:remove(1) and w.count("remove") == 1 and w.sent[#w.sent].seat == 1)
  w.c:_handle({ t = "removed", seat = 1, invite = "NEWC" })
  local e = told[#told]
  assert(e and e.code == "removed" and e.invite == "NEWC" and e.seat == 1 and e.room == w.c.room, "the portal is told")
  assert(w.c.pk == "" and w.c.pk_at == nil, "the old pair key is not said again")
end

-- The removed player: nothing is retried, with or without the portal telling the client to leave
-- The mod keeps its usual retry: the app, which hears why, makes it leave (screens/game_flow.gd _removed_by_host)
function T.a_removed_player_does_not_come_back_once_the_app_leaves()
  local w = setup(); events(w); w.host()
  w.c.sock.inbox[1] = json.encode({ t = "error", code = "removed" }) .. "\n"
  w.frames(1)
  local said
  for _, e in ipairs(w.events) do if e.code == "server_refused" then said = e.reason end end
  assert(said == "removed", "the portal hears why: " .. tostring(said))
  w.c:leave()
  assert(not w.c.in_room and w.c.link == nil and w.c.reconnect_at == nil and not w.until_connect(3000), "stays out")
end

-- The host's app was closed: the seat secret it kept leads back into the room's own code, which alone answers no more
function T.a_join_can_show_the_seat_secret_kept_from_before()
  local w = setup()
  assert(w.c:join("AB23", "127.0.0.1", 7777, nil, "secret1"))
  w.frames(2)
  assert(w.sent[1].t == "join" and w.sent[1].k == "secret1", "the secret goes with the join")
end

return T
