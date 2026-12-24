-- SPDX-License-Identifier: GPL-3.0-or-later

-- A player's app goes to the background (docs/protocol.md "away"): the partner is told at once and when it is back, at most one
-- pair of notices every 30 s, and any later message of that partner ends it too.
local F = require("test.fake")
local Coop = require("lib.coop")
local strings = require("lib.strings")
local T = {}

local SAY, EVERY = 30, 1800 -- frames before the notice is shown; between two announcements

local function room(n)
  local relay = n == 3 and F.trio_relay() or F.relay()
  local w = { c = {}, env = {}, stopped = {} }
  for i = 1, n do
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 8 + 2 * i, 10, 1, (i - 1) % 2)
    env.socket = relay.socket
    env.mem.write8(require("data.symbols").addr.sGlobalScriptContextStatus, 2)
    F.set_var(env, Coop.SAVE_VAR, 0)
    w.env[i], w.c[i] = env, Coop.new(env)
  end
  -- a stopped game runs no frame (the app is paused); what was sent to it waits in its socket
  function w.frames(k)
    for _ = 1, k do
      if n == 3 then
        for i = 1, n do relay.pump(w.c[i].sock or { poll = function() end }) end
      else
        relay.pump(w.c[1].sock or { poll = function() end }, w.c[2].sock or { poll = function() end })
      end
      for i = 1, n do
        if not w.stopped[i] then w.c[i]:on_frame(); F.stub_frame(w.env[i]) end
      end
    end
  end
  assert(w.c[1]:host("127.0.0.1", nil, n == 3 and 3 or nil))
  w.frames(2)
  for i = 2, n do
    if n == 3 then
      local c = w.c[i]
      assert(c:connect("127.0.0.1"))
      c.joining = { addr = "127.0.0.1", room = w.c[1].room }
      c:install()
      c:send({ t = "join", room = w.c[1].room, seat = i - 1 })
    else
      assert(w.c[i]:join(w.c[1].room, "127.0.0.1"))
    end
    w.frames(4)
  end
  w.frames(20)
  for i = 1, n do assert(w.c[i].partner_present, "together " .. i) end
  return w
end

local function count(env, key, ...)
  local text, n = string.format(strings.get(key), ...), 0
  for _, t in ipairs(env.notices) do if t == text then n = n + 1 end end
  return n
end

function T.the_partner_is_told_once_and_told_when_it_is_back()
  local w = room(2)
  local a, b = w.c[1], w.c[2]
  assert(b:away(true), "sent")
  assert(not b:away(true), "once per change")
  w.stopped[2] = true
  w.frames(SAY + 20)
  assert(a.partner_away == true, "away")
  assert(count(w.env[1], "note.partner_away", "Player 2") == 1, "told")
  w.stopped[2] = false
  assert(b:away(false))
  assert(not b:away(false), "once per change")
  w.frames(5)
  assert(a.partner_away == false, "back")
  assert(count(w.env[1], "note.partner_resumed", "Player 2") == 1, "told back")
  assert(b.partner_away == false, "nothing about itself")
end

function T.five_looks_at_a_message_are_one_pair_of_notices()
  local w = room(2)
  local a, b = w.c[1], w.c[2]
  local function look()
    b:away(true); w.stopped[2] = true
    w.frames(SAY + 10)
    assert(a.partner_away, "the status follows every time")
    b:away(false); w.stopped[2] = false
    w.frames(10)
    assert(not a.partner_away)
  end
  for _ = 1, 5 do look() end
  assert(count(w.env[1], "note.partner_away", "Player 2") == 1, "one away: " .. count(w.env[1], "note.partner_away", "Player 2"))
  assert(count(w.env[1], "note.partner_resumed", "Player 2") == 1, "one back")
  w.frames(EVERY)
  look()
  assert(count(w.env[1], "note.partner_away", "Player 2") == 2, "again after 30 s")
  assert(count(w.env[1], "note.partner_resumed", "Player 2") == 2)
end

function T.back_before_the_notice_says_nothing()
  local w = room(2)
  local a, b = w.c[1], w.c[2]
  b:away(true); b:away(false)
  w.frames(SAY + 20)
  assert(not a.partner_away)
  assert(count(w.env[1], "note.partner_away", "Player 2") == 0 and count(w.env[1], "note.partner_resumed", "Player 2") == 0)
end

function T.any_later_message_ends_it()
  local w = room(2)
  local a, b = w.c[1], w.c[2]
  b:away(true); w.stopped[2] = true
  w.frames(SAY + 20)
  assert(a.partner_away)
  w.stopped[2] = false -- it came back without saying so
  w.frames(Coop.KEEPALIVE_EVERY + 20)
  assert(not a.partner_away, "a keepalive ends it")
  assert(count(w.env[1], "note.partner_resumed", "Player 2") == 1)
end

function T.away_after_silence_is_said_as_one_thing()
  local w = room(2)
  local a, b = w.c[1], w.c[2]
  b:away(true); w.stopped[2] = true
  w.frames(SAY + 20)
  a:_pair_lost("test", false, true) -- a wait let go of the silent partner meanwhile
  b:away(false); w.stopped[2] = false
  w.frames(10)
  assert(not a.partner_away and not a.peer_silent)
  assert(count(w.env[1], "note.partner_resumed", "Player 2") == 1)
  assert(count(w.env[1], "note.partner_back") == 0, "not said twice")
end

function T.nothing_without_a_partner_and_a_leave_ends_it()
  local w = room(2)
  local a, b = w.c[1], w.c[2]
  local lone = Coop.new(F.rom_env())
  assert(not lone:away(true), "no room")
  b:away(true); w.stopped[2] = true
  w.frames(SAY + 20)
  b:leave()
  w.frames(10)
  assert(not a.partner_away, "left")
  assert(not a:away(true), "no partner")
  assert(count(w.env[1], "note.partner_resumed", "Player 2") == 0)
end

function T.a_trio_keeps_it_per_seat()
  local w = room(3)
  local a, b, c = w.c[1], w.c[2], w.c[3]
  assert(b:away(true)); w.stopped[2] = true
  w.frames(SAY + 20) -- the third seat goes on sending: that does not end seat 2's
  assert(a.partner_away and c.partner_away)
  w.frames(Coop.KEEPALIVE_EVERY + 20)
  assert(a.partner_away, "another seat's messages do not end it")
  assert(count(w.env[1], "note.partner_away", "Player 2") == 1 and count(w.env[3], "note.partner_away", "Player 2") == 1)
  assert(a:trio_view().seats[2].state == "away", "the room card")
  b:away(false); w.stopped[2] = false
  w.frames(10)
  assert(not a.partner_away and not c.partner_away)
  assert(count(w.env[1], "note.partner_resumed", "Player 2") == 1)
end

-- What a partner was busy with leaves with them: back in the same kind of menu, its time starts again.
local function busy_is_forgotten(n)
  local w = room(n)
  local a = w.c[1]
  a:_heard_bz(1, { t = "bz", k = "busy", f = true })
  assert(a.bz_peer[1] == "busy" and a.bz_since[1] and a:_free_since(1))
  w.stopped[2] = true
  w.c[2]:leave()
  w.frames(10)
  assert(a.bz_peer[1] == nil and a.bz_since[1] == nil and a:_free_since(1) == nil, "forgotten")
end

function T.busy_is_forgotten_when_the_partner_leaves() busy_is_forgotten(2) end

function T.busy_is_forgotten_when_a_third_seat_leaves() busy_is_forgotten(3) end

return T
