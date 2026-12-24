-- SPDX-License-Identifier: GPL-3.0-or-later

-- Deliveries named by their sender (lib/coop/outbox.lua, docs/protocol.md): a `gf` cut on its way up to the relay is sent again
-- and given once. The in-memory relays of test/fake.lua; files in memory.
local F = require("test.fake")
local Coop = require("lib.coop")
local json = require("lib.json")
local mailbox = require("lib.mailbox")
local syms = require("data.symbols")
local A = syms.addr
local T = {}
local NONE = { poll = function() end }
local ROOT = "/cp/"

--- A file system in memory, as lib/checkpoint.lua's
local function memfs()
  local files = {}
  return {
    files = files,
    read = function(p) return files[p] end,
    write = function(p, d) files[p] = d; return true end,
    remove = function(p) files[p] = nil end,
    rename = function(a, b) if not files[a] then return false end files[b], files[a] = files[a], nil; return true end,
    exists = function(p) return files[p] ~= nil end,
  }
end

--- One app: a client of its own on the game `env`, which was saved at the joint save `n`
local function app(w, i, n)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 8 + 2 * i, 10, 1, i % 2)
  env.socket = w.relay.socket
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  F.set_var(env, Coop.SAVE_VAR, n)
  local c = Coop.new(env)
  w.env[i], w.c[i], w.notes[i] = env, c, {}
  env.notify = function(text) w.notes[i][#w.notes[i] + 1] = text end
  return c
end

local function world(count, relay)
  local w = { relay = relay, env = {}, c = {}, notes = {}, got = {} }
  function w.frames(k)
    for _ = 1, k do
      for i = 1, count do
        local c = w.c[i]
        if c then
          relay.pump(c.sock or NONE)
          c:on_frame(); F.stub_frame(w.env[i])
        end
      end
    end
  end
  return w
end

--- Two apps together; the host keeps its files in w.fs
local function pair(n)
  local w = world(2, F.relay())
  w.fs = memfs()
  w.a, w.b = app(w, 1, n or 5), app(w, 2, n or 5)
  w.a:checkpoints(ROOT, { fs = w.fs })
  assert(w.a:host("127.0.0.1"))
  w.frames(2)
  assert(w.b:join(w.a.room, "127.0.0.1"))
  w.frames(10)
  assert(w.a.partner_present and w.b.partner_present)
  return w
end

local function give(c, i, more)
  local m = { t = "gf", k = mailbox.GIFT.ADD, i = i, n = 1, b = c:_n() }
  for k, v in pairs(more or {}) do m[k] = v end
  return c:send(m)
end

--- The things the relay passed on, in order
local function given(w)
  local out = {}
  for _, m in ipairs(w.relay.given) do out[#out + 1] = m.i end
  return table.concat(out, ",")
end

--- The host's connection is lost (both sides see it), without a quit
local function cut_line(w)
  w.relay.drop(w.a.sock)
  w.a:disconnect("lost", "test")
end

local function waiting(c) return #c.ob.items end

local function told(w, i, key, ...)
  local text = require("lib.strings").get(key):format(...)
  for _, t in ipairs(w.notes[i]) do if t == text then return true end end
  return false
end

--- The app is closed and opened again: a new client on the same files, its game loaded from the joint save `n`
local function reopen(w, n, room)
  cut_line(w)
  local c = app(w, 1, n)
  w.a = c
  c:checkpoints(ROOT, { fs = w.fs })
  assert(c:join(room, "127.0.0.1"))
  w.frames(30)
  return c
end

function T.a_delivery_is_named_and_dropped_on_ga()
  local w = pair()
  assert(w.a.ob.on, "the relay says ga")
  assert(give(w.a, 13))
  local it = w.a.ob.items[1]
  assert(it and it.uid:match("^%x+$") and #it.uid == 16 and it.line:find(it.uid, 1, true), "a name of 16 hex digits")
  assert(w.fs.files[ROOT .. "outbox.json"], "on disk before the answer")
  w.frames(3)
  assert(waiting(w.a) == 0 and not w.fs.files[ROOT .. "outbox.json"], "answered: forgotten")
  give(w.a, 14); give(w.a, 14)
  assert(w.a.ob.items[1].uid ~= w.a.ob.items[2].uid, "each its own")
end

function T.a_delivery_cut_on_its_way_up_is_sent_again()
  local w = pair()
  w.relay.cut = true
  give(w.a, 13); give(w.a, 14)
  cut_line(w)
  w.relay.cut = nil
  give(w.a, 15) -- made while away: behind them
  w.frames(500)
  assert(w.a.in_room, "back")
  assert(given(w) == "13,14,15", "once each, in order: " .. given(w))
  assert(waiting(w.a) == 0)
end

function T.a_lost_ga_does_not_give_twice()
  local w = pair()
  w.relay.mute_ga = true
  give(w.a, 13)
  w.frames(3)
  cut_line(w)
  w.relay.mute_ga = nil
  w.frames(500)
  assert(given(w) == "13" and waiting(w.a) == 0, given(w))
end

function T.the_app_closed_before_the_ga_and_saved_since_the_gift()
  local w = pair(5)
  local room = w.a.room
  w.relay.cut = true
  give(w.a, 13) -- after the joint save 5
  w.relay.cut = nil
  local c = reopen(w, 6, room) -- the joint save 6 has the giving in it
  assert(given(w) == "13" and waiting(c) == 0, given(w))
end

function T.the_app_closed_and_an_older_save_loaded()
  local w = pair(5)
  local room = w.a.room
  w.relay.cut = true
  give(w.a, 13)
  w.relay.cut = nil
  local c = reopen(w, 5, room) -- the game does not have the giving: the script runs again there
  assert(given(w) == "" and waiting(c) == 0, "not sent: " .. given(w))
  assert(not w.fs.files[ROOT .. "outbox.json"])
end

function T.an_older_save_loaded_after_giving_keeps_what_it_holds()
  local w = pair(5)
  w.relay.cut = true
  give(w.a, 13, { b = 4 }) -- before the joint save 5
  give(w.a, 14)            -- after it
  w.relay.cut = nil
  w.a:_new_life()          -- the game is loaded from the joint save 5
  assert(waiting(w.a) == 1)
  cut_line(w)
  w.frames(500)
  assert(given(w) == "13", given(w))
end

function T.an_old_relay_gets_no_name_and_nothing_is_kept()
  local w = world(2, F.relay())
  w.relay.ga = false
  w.a, w.b = app(w, 1, 5), app(w, 2, 5)
  w.a:host("127.0.0.1"); w.frames(2)
  w.b:join(w.a.room, "127.0.0.1"); w.frames(10)
  give(w.a, 13)
  w.frames(3)
  assert(given(w) == "13" and w.relay.given[1].uid == nil and waiting(w.a) == 0)
end

function T.a_relay_that_no_longer_says_ga_gets_no_copy()
  local w = pair(5)
  w.relay.cut = true
  give(w.a, 13)
  cut_line(w)
  w.relay.cut, w.relay.ga = nil, false
  w.frames(500)
  assert(given(w) == "" and waiting(w.a) == 0, "never twice: " .. given(w))
  assert(told(w, 1, "note.gift_dropped"), "said")
end

function T.the_relay_restarted_between_and_kept_the_room()
  local w = pair(5)
  w.relay.mute_ga = true
  give(w.a, 13)
  w.frames(3)
  w.relay.cut, w.relay.mute_ga = true, nil
  give(w.a, 14)
  local sa, sb = w.a.sock, w.b.sock
  w.relay.drop(sa); w.relay.drop(sb)
  w.a:disconnect("lost"); w.b:disconnect("lost")
  w.relay.cut = nil
  w.frames(800)
  assert(given(w) == "13,14" and waiting(w.a) == 0, given(w))
end

function T.the_relay_restarted_between_and_forgot_the_room()
  local w = pair(5)
  w.relay.cut = true
  give(w.a, 13)
  cut_line(w)
  w.relay.rooms[w.a.link.room], w.relay.cut = nil, nil
  w.frames(500)
  assert(given(w) == "" and waiting(w.a) == 0)
  assert(told(w, 1, "note.gift_dropped"), "said")
end

function T.another_room_does_not_get_what_waits()
  local w = pair(5)
  local room = w.a.room
  w.relay.cut = true
  give(w.a, 13)
  w.relay.cut = nil
  cut_line(w)
  local c = app(w, 1, 6)
  w.a = c
  c:checkpoints(ROOT, { fs = w.fs })
  w.relay.rooms.R999 = {}
  assert(c:join("R999", "127.0.0.1"))
  w.frames(30)
  assert(room ~= "R999" and given(w) == "" and waiting(c) == 0)
end

function T.leaving_or_a_new_room_forgets_what_waits()
  for _, how in ipairs({ "leave", "host", "switch" }) do
    local w = pair(5)
    w.relay.cut = true
    give(w.a, 13)
    w.relay.cut = nil
    if how == "leave" then w.a:leave()
    elseif how == "host" then w.a:host("127.0.0.1")
    else w.a:switch("R999", "127.0.0.1", 7777) end
    assert(waiting(w.a) == 0 and not w.fs.files[ROOT .. "outbox.json"], how)
  end
end

function T.the_partner_leaving_forgets_what_waits_for_them()
  local w = pair(5)
  w.relay.cut = true
  give(w.a, 13)
  w.relay.cut = nil
  w.b:leave()
  w.frames(3)
  assert(waiting(w.a) == 0 and told(w, 1, "note.gift_dropped"))
end

function T.a_full_queue_keeps_the_connection_and_is_tried_again()
  local w = pair(5)
  w.relay.full = true
  give(w.a, 13)
  w.frames(3)
  assert(w.a.in_room and w.a.link and waiting(w.a) == 1, "the pair goes on")
  assert(told(w, 1, "note.gift_waiting") and not told(w, 1, "note.queue_full"))
  give(w.a, 14) -- behind it
  w.relay.full = nil
  w.frames(3)
  assert(given(w) == "", "not yet: " .. given(w))
  w.frames(Coop.OB_RETRY)
  assert(given(w) == "13,14" and waiting(w.a) == 0, given(w))
end

function T.a_full_queue_without_a_name_still_ends_the_pair()
  local w = pair(5)
  w.a.sock.inbox[#w.a.sock.inbox + 1] = json.encode({ t = "error", code = "queue_full" }) .. "\n"
  w.frames(3)
  assert(not w.a.in_room and not w.a.link and told(w, 1, "note.queue_full"))
end

function T.what_waits_is_bounded_and_said()
  local w = pair(5)
  w.relay.cut = true
  for i = 1, Coop.OB_MAX do assert(give(w.a, i)) end
  assert(not told(w, 1, "note.gift_full"))
  assert(give(w.a, 999) == false)
  assert(waiting(w.a) == Coop.OB_MAX and told(w, 1, "note.gift_full"))
end

function T.none_new_goes_out_past_the_relays_memory()
  local w = pair(5)
  w.relay.cut = true
  give(w.a, 1) -- never answered
  w.relay.cut = nil
  for i = 2, Coop.OB_WINDOW do give(w.a, i); w.frames(1) end
  w.frames(3)
  assert(waiting(w.a) == 1 and #w.relay.given == Coop.OB_WINDOW - 1)
  give(w.a, 1000); give(w.a, 1001)
  w.frames(3)
  assert(#w.relay.given == Coop.OB_WINDOW and waiting(w.a) == 2, "one more, then it waits: " .. #w.relay.given)
  cut_line(w)
  w.frames(500)
  assert(waiting(w.a) == 0 and w.relay.given[#w.relay.given].i == 1001)
end

local function trio()
  local w = world(3, F.trio_relay())
  w.fs = memfs()
  w.a, w.b, w.cc = app(w, 1, 5), app(w, 2, 5), app(w, 3, 5)
  w.a:checkpoints(ROOT, { fs = w.fs })
  assert(w.a:host("127.0.0.1", nil, 3))
  w.frames(2)
  for _, c in ipairs({ w.b, w.cc }) do
    assert(c:join(w.a.room, "127.0.0.1"))
    w.frames(5)
  end
  w.frames(5)
  assert(w.a.trio and w.b.seat == 1 and w.cc.seat == 2)
  return w
end

--- What the relay passed on to each seat
local function seat_got(w, i)
  local out = {}
  for _, e in ipairs(w.relay.log) do
    if e.msg.t == "gf" then
      for _, s in ipairs(e.to) do if s == i then out[#out + 1] = e.msg.i end end
    end
  end
  return table.concat(out, ",")
end

function T.a_room_of_three_gets_it_once_each()
  local w = trio()
  w.relay.cut = true
  give(w.a, 13); give(w.a, 14, { to = 2 })
  cut_line(w)
  w.relay.cut = nil
  w.frames(500)
  assert(seat_got(w, 1) == "13" and seat_got(w, 2) == "13,14", seat_got(w, 1) .. " / " .. seat_got(w, 2))
  assert(waiting(w.a) == 0)
end

function T.a_third_leaving_takes_only_what_was_theirs_alone()
  local w = trio()
  w.relay.cut = true
  give(w.a, 13); give(w.a, 14, { to = 2 }); give(w.a, 15, { to = 1 })
  w.relay.cut = nil
  w.cc:leave(); w.c[3] = nil
  w.frames(5)
  assert(waiting(w.a) == 2, "the one for the seat that left is gone: " .. waiting(w.a))
  assert(told(w, 1, "note.gift_dropped"))
  assert(told(w, 1, "note.seat_left", require("lib.strings").get("note.player"):format(3)) and not told(w, 1, "note.partner_gone"), "what is true of a quit")
  cut_line(w)
  w.frames(500)
  assert(seat_got(w, 1) == "13,15", seat_got(w, 1))
end

--- A damaged file: its copy is read; without one the player is told that a gift was lost, and a game with none is told nothing
function T.a_damaged_file_is_read_from_its_copy_or_told()
  local FILE, line = ROOT .. "outbox.json", '{"count":1,"items":[{"uid":"00","line":"x","room":"AB","seat":1,"b":1}]}'
  for _, case in ipairs({ { nil, nil, 0, false }, { "", nil, 0, true }, { line:sub(1, 30), nil, 0, true },
    { line:sub(1, 30), line, 1, false }, { nil, line, 1, false }, { line, "", 1, false } }) do
    local w = { env = {}, c = {}, notes = {}, relay = { socket = {} } }
    local c = app(w, 1, 5)
    local fs = memfs()
    fs.files[FILE], fs.files[FILE .. ".tmp"] = case[1], case[2]
    c:checkpoints(ROOT, { fs = fs })
    assert(waiting(c) == case[3], "waiting: " .. waiting(c))
    assert(told(w, 1, "note.gift_dropped") == case[4], "told: " .. tostring(case[1]))
  end
end

return T
