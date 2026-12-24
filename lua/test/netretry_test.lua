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

function T.a_refusal_that_will_not_change_stops_the_retries()
  for _, code in ipairs({ "no_such_room", "room_full", "update_required", "queue_full" }) do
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
    local w = setup()
    w.refuse = code
    assert(w.c:join("R001", "127.0.0.1"))
    w.frames(3)
    local text = w.notes[#w.notes]
    assert(text and text ~= require("lib.strings").get("note.server_error"), code .. " has no text of its own")
    assert(not seen[text], code .. " shares its text")
    seen[text] = true
    local p = setup(); events(p)
    p.refuse = code
    p.c:join("R001", "127.0.0.1")
    p.frames(3)
    assert(#p.events == 1, code .. ": one event, got " .. #p.events)
  end
end

local function intervals(w, n)
  local list = {}
  for i = 1, n do list[i] = w.until_connect(5000) end
  return list
end

-- 5, 10, 20, 40, then 60 s, each with some spread downwards: the first is never slower than the fixed 5 s it replaces
function T.the_waits_double_up_to_a_minute_with_some_spread()
  local first, different = nil, false
  for _ = 1, 4 do
    local w = setup(); w.host()
    w.unreachable = true
    w.drop()
    local got = intervals(w, 6)
    for i, seconds in ipairs({ 5, 10, 20, 40, 60, 60 }) do
      local d = seconds * 60
      assert(got[i] and got[i] <= d and got[i] >= d * 3 // 4, "retry " .. i .. ": " .. tostring(got[i]))
    end
    local key = table.concat(got, ",")
    if first and key ~= first then different = true end
    first = first or key
  end
  assert(different, "the same waits for everybody")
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

local function times(list, what)
  local n = 0
  for _, v in ipairs(list) do if v == what then n = n + 1 end end
  return n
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

return T
