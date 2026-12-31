-- SPDX-License-Identifier: GPL-3.0-or-later

-- A write is not forgotten before it is known that the other game has it: whatever a line does while a story is told (its seat taken
-- over by a new connection, news that waits, a silence that ends), the games end with the same story, and the write stands.
local F = require("test.fake")
local Coop = require("lib.coop")
local flagsync = require("lib.flagsync")
local syms = require("data.symbols")
local A = syms.addr
local T = {}
local NONE = { poll = function() end }
local FLAG, OTHER, OWN, VAR = 0x500, 0x501, 0x502, 0x92

-- n games in one room, FLAG set and VAR at 5 in all of them
local function room(n)
  local relay = n == 3 and F.trio_relay() or F.relay()
  local w = { relay = relay, env = {}, c = {}, n = n }
  for i = 1, n do
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 8 + 2 * i, 10, 1, i == 2 and 1 or 0)
    env.socket = relay.socket
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    w.env[i], w.c[i] = env, Coop.new(env)
  end
  function w.frames(k)
    for _ = 1, k do
      for i = 1, n do relay.pump(w.c[i].sock or NONE) end
      for i = 1, n do w.c[i]:on_frame(); F.stub_frame(w.env[i]) end
    end
  end
  assert(w.c[1]:host("127.0.0.1", nil, n == 3 and 3 or nil)); w.frames(1)
  for i = 2, n do
    local c = w.c[i]
    assert(c:connect("127.0.0.1"))
    c.joining = { addr = "127.0.0.1", room = w.c[1].room }
    c:install()
    c:send({ t = "join", room = w.c[1].room, seat = n == 3 and i - 1 or nil })
    w.frames(3)
  end
  w.frames(30)
  F.set_flag(w.env[1], FLAG); F.set_var(w.env[1], VAR, 5); w.frames(30)
  -- game i clears the flag, sets another and takes the var back: a snapshot of another game cannot tell that this is the newer story
  function w.write(i)
    F.clear_flag(w.env[i], FLAG); F.set_flag(w.env[i], OTHER); F.set_var(w.env[i], VAR, 4)
    w.c[i]:_story_scan(w.c[i].save:flags_raw(), w.c[i].save:vars_raw())
  end
  -- the write stands in every game
  function w.stands(what)
    for i = 1, n do
      local got = F.flag(w.env[i], FLAG) .. F.flag(w.env[i], OTHER) .. F.var(w.env[i], VAR)
      assert(got == "014", what .. ": game " .. i .. " has " .. got)
      assert(w.c[i].in_room and w.c[i].partner_present and #w.c[i].sync.out == 0, what .. ": game " .. i .. " is not back")
    end
  end
  -- every line `lag()` frames late, both ways of the news in one queue per game
  function w.late(only, lag)
    local pump, q, now = relay.pump, {}, 0
    relay.pump = function(s)
      if s == NONE or only and s ~= only then return pump(s) end
      local mine = q[s] or {}
      q[s] = mine
      for _, l in ipairs(s.inbox) do mine[#mine + 1] = { at = lag(now), l = l } end
      s.inbox = {}
      while mine[1] and mine[1].at <= now do s.inbox[#s.inbox + 1] = table.remove(mine, 1).l end
      return pump(s)
    end
    return function() now = now + 1; w.frames(1); return now end
  end
  return w
end

-- The relay gives the seat to its player's new connection before it noticed that the old one died (server/server.mjs): the partner
-- hears "left" and "joined" together, and what it writes before that goes to the new connection.
function T.a_write_on_its_way_when_a_seat_is_taken_over()
  for back = 1, 2 do for _, after in ipairs({ 1, 3, 5 }) do
    local w = room(2)
    local writer, old = 3 - back, w.c[back].sock
    old.close = function(self) self.open = false end -- nobody tells the relay
    w.c[back]:disconnect("lost")
    F.set_flag(w.env[back], OWN)
    local handle, joined = w.relay.handle, nil
    local step = w.late(w.c[writer].sock, function(now) return now + 4 end)
    local now = 0
    w.relay.handle = function(s, m)
      if m.t == "join" then w.relay.drop(old); joined = now end
      return handle(s, m)
    end
    for _ = 1, Coop.RECONNECT_EVERY + 120 do
      now = step()
      if joined and now == joined + after then w.write(writer) end
    end
    w.stands("seat " .. back - 1 .. " taken over, a write " .. after .. " frames later")
  end end
end

-- Three players: the news of who came back waits on the writer's line for longer than any count of frames (fast-forward shortens them)
function T.a_write_long_before_the_news_of_a_return()
  local w = room(3)
  local back, writer = 2, 3
  w.relay.drop(w.c[back].sock); w.c[back]:disconnect("lost")
  F.set_flag(w.env[back], OWN)
  local handle, pump, met, held, left = w.relay.handle, w.relay.pump, false, false, nil
  w.relay.pump = function(s) if not (held and s == w.c[writer].sock) then return pump(s) end end
  w.relay.handle = function(s, m)
    handle(s, m)
    if m.t == "join" then held = true end
    if m.t == "state" and s == w.c[back].sock and not met then met = true; w.write(writer); left = flagsync.RECENT + 100 end
  end
  w.c[writer]._quiet_tick = function() end -- the line is slow, not dead
  for _ = 1, Coop.RECONNECT_EVERY + flagsync.RECENT + 300 do
    if left then left = left - 1; held = left > 0 end
    w.frames(1)
  end
  assert(met)
  w.stands("the news came late")
end

-- A battle or a trade was given up because the line went quiet; it was not dead, and each game tells its story again
function T.a_write_as_a_silence_ends()
  for _, n in ipairs({ 2, 3 }) do for _, after in ipairs({ 1, 4, 7 }) do
    local w = room(n)
    local step = w.late(nil, function(now) return math.max(now, 100) + 4 end)
    for i = 1, n do w.c[i].peer_silent, w.c[i].remote = true, nil end
    for _ = 1, 250 do if step() == 100 + after then w.write(n) end end
    w.stands(n .. " players, a write " .. after .. " frames after the line goes on")
  end end
end

-- The partner's app was closed and opened again: its first hello on the new line shows another game than the one last seen. A write
-- sent since it was let in is in that game, whose story, told a moment before, does not have it.
function T.a_write_as_a_reopened_app_says_hello()
  for _, n in ipairs({ 2, 3 }) do for _, unseen in ipairs({ true, false }) do for _, after in ipairs(unseen and { 1, 5, 9 } or { 9, 14, 19 }) do
    local w = room(n)
    local back, writer, lag = 2, n == 3 and 3 or 1, 8
    local old = w.c[back].sock
    old.close = function(self) self.open = false; if not unseen then w.relay.drop(self) end end -- unseen: nobody tells the relay
    w.c[back]:disconnect("lost"); w.frames(5)
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 12, 10, 1, 1)
    env.socket = w.relay.socket
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_flag(env, FLAG); F.set_var(env, VAR, 5); F.set_flag(env, OWN)
    local c, handle, q, now = Coop.new(env), w.relay.handle, {}, 0
    w.env[back], w.c[back] = env, c
    local step = w.late(nil, function(at) return at + lag end)
    w.relay.handle = function(s, m) q[#q + 1] = { at = now + lag, s = s, m = m } end -- late on the way to the relay too
    assert(c:connect("127.0.0.1"))
    c.joining = { addr = "127.0.0.1", room = w.c[1].room }
    c:install()
    c:send({ t = "join", room = w.c[1].room, seat = n == 3 and back - 1 or nil })
    for _ = 1, 260 do
      now = step()
      while q[1] and q[1].at <= now do 
        local e = table.remove(q, 1)
        if unseen and e.m.t == "join" then w.relay.drop(old) end
        handle(e.s, e.m)
      end
      if now == lag + after then w.write(writer) end
    end
    w.stands(n .. " players, a write " .. after .. " frames after it was let in" .. (unseen and " over its old line" or ""))
  end end end
end

-- What was written while a player was away was weighed as that player came back: a story it tells again later is not older than that
function T.a_story_told_again_is_no_older_than_what_was_written_while_its_player_was_away()
  for _, n in ipairs({ 2, 3 }) do for back = 1, n do
    local w = room(n)
    w.relay.drop(w.c[back].sock); w.c[back]:disconnect("lost")
    F.set_flag(w.env[back], OWN) -- further on: its var stands
    w.frames(2)
    F.set_var(w.env[back % n + 1], VAR, 9)
    w.frames(Coop.RECONNECT_EVERY + 60)
    for _ = 1, 2 do
      for i = 1, n do assert(F.var(w.env[i], VAR) == 5, n .. " players, back " .. back .. ": game " .. i .. " has " .. F.var(w.env[i], VAR)) end
      w.c[back].state_due = true
      w.frames(60)
    end
  end end
end

-- Three stories with the same flags, each further on than the next one and behind the third by their vars: played apart, then together
-- again. Which one a game ends with depends on the order they reach it in, so each game must hear what the others ended with; and
-- since any of them may change again on that, the telling has an end
function T.three_stories_that_beat_each_other_end_as_one_and_the_room_falls_silent()
  local STORY = { { 1, 2, 3 }, { 2, 3, 1 }, { 3, 1, 2 } }
  local most, limit = 0, Coop.TELL_AGAIN
  Coop.TELL_AGAIN = 1000 -- it is the way they are weighed that ends it, not the count
  for _, seed in ipairs({ 3, 7, 11, 15, 25, 30, 41, 52 }) do
    local w, r, told, quiet = room(3), seed, 0, 0
    local function rnd(k) r = (r * 1103515245 + 12345) & 0x7FFFFFFF; return (r >> 8) % k end
    local lag = {}
    for i = 1, 3 do
      w.relay.drop(w.c[i].sock); w.c[i]:disconnect("lost")
      for v = 1, 3 do F.set_var(w.env[i], VAR + v - 1, STORY[(i + seed) % 3 + 1][v]) end
      lag[i] = 1 + rnd(12)
    end
    for i = 1, 3 do -- each line with its own delay, each game back at its own time
      w.c[i].reconnect_at = w.c[i].frame + 1 + rnd(20)
      local send = w.c[i].send
      w.c[i].send = function(self, m, ...)
        if m.t == "state" and self.in_room then told, quiet = told + 1, 0 end
        return send(self, m, ...)
      end
    end
    local pump, q, now = w.relay.pump, {}, 0
    w.relay.pump = function(s)
      if s == NONE then return pump(s) end
      local i = s == w.c[1].sock and 1 or s == w.c[2].sock and 2 or 3
      q[s] = q[s] or {}
      for _, l in ipairs(s.inbox) do table.insert(q[s], { at = now + lag[i], l = l }) end
      s.inbox = {}
      while q[s][1] and q[s][1].at <= now do s.inbox[#s.inbox + 1] = table.remove(q[s], 1).l end
      return pump(s)
    end
    for _ = 1, 400 do now = now + 1; quiet = quiet + 1; w.frames(1) end
    local got = {}
    for i = 1, 3 do
      assert(w.c[i].in_room and w.c[i]:_synced())
      for v = 0, 2 do got[i] = (got[i] or "") .. F.var(w.env[i], VAR + v) end
    end
    assert(got[1] == got[2] and got[2] == got[3], "seed " .. seed .. ": " .. table.concat(got, " "))
    assert(quiet > 200, "seed " .. seed .. ": still telling, " .. told .. " told")
    most = math.max(most, told)
  end
  Coop.TELL_AGAIN = limit
  assert(most <= 45, "told " .. most) -- three hellos each at most, and a few answers to each
end

-- Two players go back to their saves, one while the other is still at the title: what the second one's save lacks is no write of
-- that player's, though the first one's new game has just asked for the story. The same when it loads again before it was in
function T.two_players_go_back_one_after_the_other()
  local mailbox = require("lib.mailbox")
  for _, n in ipairs({ 2, 3 }) do for _, gap in ipairs({ 4, 12, 30 }) do for _, twice in ipairs({ false, true }) do
    local w = room(n)
    local what = n .. " players, " .. gap .. " frames apart" .. (twice and ", loaded twice" or "")
    local wrote
    for i = 1, n do
      local send = w.c[i].send
      w.c[i].send = function(self, m, ...) if m.t == "flags" then wrote = i end return send(self, m, ...) end
    end
    local function title(i) -- a reset: its save, from before all this, is read at once and shown 20 frames later
      local m = w.env[i].mem
      m.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0)
      m.write32(A.gMain, A.CB1_Overworld | 1); m.write32(A.gMain + 4, 0)
      F.clear_flag(w.env[i], FLAG); F.set_var(w.env[i], VAR, 2)
    end
    local function continue(i) w.env[i].mem.write32(A.gMain + 4, A.CB2_Overworld | 1) end
    title(1); w.frames(gap)
    title(2)
    for k = 1, 40 do
      if k == 20 - gap then continue(1) end
      if k == 21 then continue(2) end
      if twice and k == 23 then title(2) end
      w.frames(1)
    end
    continue(1); continue(2)
    w.frames(120)
    assert(not wrote, what .. ": game " .. tostring(wrote) .. " told its save as a write")
    for i = 1, n do
      local got = F.flag(w.env[i], FLAG) .. F.var(w.env[i], VAR)
      assert(got == (n == 3 and "15" or "02"), what .. ": game " .. i .. " has " .. got)
    end
  end end end
end

-- Two players change the same thing before either has heard of the other's change: the write the relay passed on last stands in every game
-- (with a shared scene under way in the later one too, where the other's write waits for its end)
function T.two_writes_of_the_same_thing_that_cross()
  local TURNS = 0x56 -- a shared flag that goes on and off
  for _, n in ipairs({ 2, 3 }) do for first = 1, n do for second = 1, n do if first ~= second then
    for _, scene in ipairs({ false, true }) do for _, gap in ipairs({ 1, 2, 4, 7, 12 }) do
      local w = room(n)
      F.set_flag(w.env[1], TURNS); w.frames(30)
      local step = w.late(nil, function(now) return now + 6 end)
      local told = 0
      for i = 1, n do
        local send = w.c[i].send
        w.c[i].send = function(c, m, ...) if m.t == "state" then told = told + 1 end; return send(c, m, ...) end
      end
      local function write(i, var, ...)
        F.set_var(w.env[i], VAR, var)
        for _, on in ipairs({ ... }) do
          if on == 1 then F.set_flag(w.env[i], TURNS) else F.clear_flag(w.env[i], TURNS) end
          w.c[i]:_story_scan(w.c[i].save:flags_raw(), w.c[i].save:vars_raw())
          step()
        end
      end
      if scene then w.c[second].scene = { state = "shared" }; w.env[second].mem.write8(A.sGlobalScriptContextStatus, 0) end
      write(first, 7, 0)
      for _ = 2, gap do step() end
      write(second, 8, 0, 1)
      for _ = 1, 40 do step() end
      w.env[second].mem.write8(A.sGlobalScriptContextStatus, 2)
      for _ = 1, 40 do step() end
      local what = string.format("%d players, %d then %d, %d frames apart%s", n, first, second, gap, scene and ", in a scene" or "")
      for i = 1, n do
        local got = F.var(w.env[i], VAR) .. F.flag(w.env[i], TURNS)
        assert(got == "81", what .. ": game " .. i .. " has " .. got)
      end
      assert(told == 0, what .. ": settled without telling the stories again")
    end end
  end end end end
end

-- The same in a shared scene when the later write is still to be scanned as the other one comes in: it is as much a write on its way
function T.a_write_not_scanned_yet_that_crosses_in_a_scene()
  for _, n in ipairs({ 2, 3 }) do for phase = 0, Coop.SYNC_EVERY - 1, 3 do for _, gap in ipairs({ 5, 12, 17 }) do
    local w = room(n)
    local step = w.late(nil, function(now) return now + 4 end)
    for _ = 1, phase do step() end
    w.c[2].scene = { state = "shared" }; w.env[2].mem.write8(A.sGlobalScriptContextStatus, 0)
    F.set_var(w.env[1], VAR, 7)
    for _ = 1, gap do step() end
    F.set_var(w.env[2], VAR, 8)
    for _ = 1, 45 do step() end
    w.env[2].mem.write8(A.sGlobalScriptContextStatus, 2)
    for _ = 1, 45 do step() end
    for i = 2, n do
      local a, b = F.var(w.env[1], VAR), F.var(w.env[i], VAR)
      assert(a == b, string.format("%d players, phase %d, %d frames apart: game 1 has %d, game %d has %d", n, phase, gap, a, i, b))
    end
  end end end
end

-- Only a write on its way hides the partner's: not one the relay passed on, one of another thing, or one no relay ever answered
function T.a_partners_write_is_left_out_only_for_a_newer_one_on_its_way()
  local s = flagsync.new()
  s.now = 100
  s:sent(nil, 1, { { FLAG, 0 }, { OTHER, 1 } }, { { VAR, 5 } })
  s:sent(nil, 2, {}, { { VAR, 6 } })
  local function left(f, v)
    local a, b = s:unwritten(f, v)
    return #a .. #b
  end
  assert(left({ { FLAG, 1 } }, { { VAR, 9 } }) == "00")
  assert(left({ { FLAG, 0 }, { OTHER, 1 } }, { { VAR, 6 } }) == "21", "the same value goes on as it came")
  assert(left({ { OWN, 1 } }, { { VAR + 1, 9 }, { VAR, 5 } }) == "11")
  assert(left(nil, { "x", { "y", 1 }, {} }) == "03", "what is not valid is left to apply()")
  s:passed(1)
  assert(left({ { FLAG, 1 } }, { { VAR, 9 } }) == "10")
  s.now = 100 + flagsync.RECENT + 1
  assert(left({}, { { VAR, 9 } }) == "01")
end

-- What is on its way stays bounded while a line is dead, and nothing of it is lost
function T.what_is_on_its_way_stays_bounded()
  local s = flagsync.new()
  for i = 1, 1000 do s:sent(i, i, { { FLAG, i % 2 }, { 0x500 + i % 8, 1 } }, { { VAR, i } }) end
  assert(#s.out == flagsync.OUT_MAX)
  s:open()
  assert(s.live.p.v[VAR] == 1000 and s.live.p.f[FLAG] == 1 and s.live.p.f[0x507] == 1, "the last value stands")
  s:passed(1000 - flagsync.OUT_MAX); assert(#s.out == flagsync.OUT_MAX, "a part of the oldest is still on its way")
  s:back(999); assert(#s.out == 1)
  s:passed(1000); assert(#s.out == 0)
end

-- A partner that loads its game again is told this story again, unless this game goes back too: then the story it would tell is undone
function T.a_story_is_told_again_only_by_a_game_that_goes_on()
  for _, goes_back in ipairs({ false, true }) do
    local w = room(2)
    local a = w.c[1]
    if goes_back then F.set_var(w.env[1], Coop.SAVE_VAR, 3) end
    a.state_due = false
    a.clean = not goes_back
    a:_on_hi({ t = "hi", l = "another", n = goes_back and 3 or 0, g = true, c = true, f = true, dr = true })
    assert((a.must_reload == true) == goes_back and a.state_due == not goes_back)
  end
end

-- Three players, and the third comes back with an HM's mark: while the item waits in the other two (this field never takes it), it is no
-- change of the story, so they do not tell it to each other again and again
function T.an_item_still_to_come_is_not_told_again()
  local w, told = room(3), 0
  w.relay.drop(w.c[3].sock); w.c[3]:disconnect("lost")
  F.set_flag(w.env[3], 0x89); F.set_flag(w.env[3], 0x867)
  for i = 1, 3 do
    local send = w.c[i].send
    w.c[i].send = function(c, m, ...) if m.t == "state" and c.in_room then told = told + 1 end; return send(c, m, ...) end
  end
  w.frames(Coop.RECONNECT_EVERY + 600)
  assert(told >= 3 and told <= 8, told .. " stories told")
  for i = 1, 2 do assert(F.flag(w.env[i], 0x89) == 0 and #w.c[i].gift_q > 0, "game " .. i .. " no longer waits for the item") end
end

return T
