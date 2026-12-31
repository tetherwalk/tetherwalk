-- SPDX-License-Identifier: GPL-3.0-or-later

-- Two players with separate stories never get them merged without being asked: not when the Story setting went back to "together"
-- while a partner was out of the room, not after a cut, not after the app was closed and opened (lib/coop/own.lua, "a story that
-- went its own way"). Each client keeps its own story mode here, as two processes do.
local F = require("test.fake")
local Coop = require("lib.coop")
local policy = require("lib.flagpolicy")
local solo = require("lib.solo")
local syms = require("data.symbols")
local A = syms.addr
local T = {}
local NONE = { poll = function() end }
local MINE = { 0x500, 0x501, 0x502 } -- a story flag per game: what only that game has done

-- every test leaves the module state as it found it
local function clean(fn)
  return function()
    local ind = policy.individual
    local ok, err = pcall(fn)
    policy.individual = ind
    if not ok then error(err, 0) end
  end
end

-- n games in one room, the host playing "each their own story" when `own`. old = { [i] = true }: that game runs 0.1.0-alpha.4
local function world(n, own, old)
  local relay = n == 3 and F.trio_relay() or F.relay()
  local w = { relay = relay, env = {}, c = {}, mode = {}, lib = {}, n = n }
  local OLD = old and require("test.oldnew_src").load("alpha4")
  for i = 1, n do
    local req = old and old[i] and OLD or require
    local lib = { F = req("test.fake"), Coop = req("lib.coop"), policy = req("lib.flagpolicy") }
    local env = lib.F.rom_env()
    lib.F.game_boot(env, 0, 9, 8 + 2 * i, 10, 1, i == 2 and 1 or 0)
    env.socket = relay.socket
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    lib.policy.individual = false
    w.env[i], w.lib[i], w.mode[i], w.c[i] = env, lib, false, lib.Coop.new(env)
  end
  -- runs f(client) with that game's own story mode in the module they share
  function w.on(i, f)
    local p = w.lib[i].policy
    p.individual = w.mode[i]
    local out = table.pack(f(w.c[i]))
    w.mode[i] = p.individual
    return table.unpack(out, 1, out.n)
  end
  function w.frames(k)
    for _ = 1, k do
      for i = 1, n do w.on(i, function(c) relay.pump(c.sock or NONE) end) end
      for i = 1, n do w.on(i, function(c) c:on_frame(); w.lib[i].F.stub_frame(w.env[i]) end) end
    end
  end
  function w.join(i, room)
    assert(w.on(i, function(c) return c:join(room or w.room, "127.0.0.1") end)); w.frames(8)
  end
  function w.host(i)
    assert(w.on(i, function(c) return c:host("127.0.0.1", nil, n == 3 and 3 or nil) end)); w.frames(1)
    w.room = w.c[i].room
  end
  function w.leave(i) w.on(i, function(c) c:leave() end); w.frames(8) end
  -- the connection dies and the game does not come back by itself
  function w.cut(i) w.on(i, function(c) c.link = nil; c:disconnect("lost") end); w.frames(8) end
  -- the app closed and opened again: a new client over the same game
  function w.restart(i, rules)
    w.mode[i], w.lib[i].policy.individual = false, false
    w.c[i] = w.lib[i].Coop.new(w.env[i])
    if rules then w.c[i].pair.rules = rules end
  end
  function w.rule(i, v) return w.on(i, function(c) return c:set_rule("free_mode", v) end) end
  function w.flag(i, id) return w.lib[i].F.flag(w.env[i], id) end
  function w.set(i) w.lib[i].F.set_flag(w.env[i], MINE[i]) end
  -- no game has another's flag, after `what`
  function w.apart(what)
    for i = 1, n do
      for j = 1, n do
        if i ~= j then assert(w.flag(i, MINE[j]) == 0, what .. ": game " .. i .. " was given game " .. j .. "'s story") end
      end
      assert(w.flag(i, MINE[i]) == 1, what .. ": game " .. i .. " lost its own")
    end
  end
  if own then w.c[1].pair.rules = { free_mode = true } end
  w.host(1)
  for i = 2, n do w.join(i) end
  w.frames(30)
  return w
end

-- each plays its own story, and they have come apart
local function separate(n, old)
  local w = world(n, true, old)
  for i = 1, n do assert(w.mode[i], "game " .. i .. " does not play its own story") end
  for i = 1, n do w.set(i) end
  w.frames(40)
  w.apart("playing apart")
  return w
end

-- the switch to "together" was refused to the host, in the words it gets with the partner there
local function refused(w, i, what)
  local c = w.c[i]
  assert(c:_rules().free_mode, what .. ": the story went back to together")
  assert(c.pair.rules.free_mode == true, what .. ": the setting stays on together")
  assert(c.refused and c.refused.code == "reunite_first" and c.refused.v == true, what .. ": nobody was told")
  for j = 1, w.n do assert(w.mode[j] or not w.c[j].in_room, what .. ": game " .. j .. " plays together") end
end

for _, gone in ipairs({ "leave", "cut" }) do
  T["switched_while_the_partner_was_away_(" .. gone .. ")"] = clean(function()
    local w = separate(2)
    w[gone](2)
    -- (a cut keeps the partner's story as last heard: the host's is made equal to it, as if the difference came later)
    if gone == "cut" then w.c[1].peer_rd = nil end
    assert(w.rule(1, false), "with nobody to ask the switch is taken")
    w.frames(30)
    w.join(2); w.frames(150)
    w.apart(gone)
    refused(w, 1, gone)
    assert(solo.mode(w.c[1].save) == 2 and solo.mode(w.c[2].save) == 2, "the saves do not say so")
  end)

  T["three_players_switched_while_two_were_away_(" .. gone .. ")"] = clean(function()
    local w = separate(3)
    w[gone](2); w[gone](3)
    assert(w.rule(1, false))
    w.frames(30)
    w.join(2); w.frames(100)
    w.join(3); w.frames(150)
    w.apart(gone)
    refused(w, 1, gone)
  end)
end

-- the partner plays on while cut off: the story it was heard with is not the one it comes back with
T.the_story_heard_before_a_cut_is_not_the_one_weighed = clean(function()
  local w = world(2, true)
  w.cut(2)
  assert(w.rule(1, false), "equal as far as known")
  w.set(1); w.set(2); w.frames(30)
  w.join(2); w.frames(150)
  w.apart("a cut")
  refused(w, 1, "a cut")
end)

T.the_host_closed_the_app_in_between = clean(function()
  local w = separate(2)
  w.leave(2); w.leave(1)
  w.restart(1, { free_mode = false }) -- the slot's setting, switched with the app closed
  w.host(1); w.frames(20)
  w.join(2); w.frames(150)
  w.apart("the host's app")
  refused(w, 1, "the host's app")
end)

T.the_partner_closed_the_app_in_between = clean(function()
  local w = separate(2)
  w.leave(2)
  assert(w.rule(1, false))
  w.frames(30)
  w.restart(2)
  w.join(2); w.frames(150)
  w.apart("the partner's app")
  refused(w, 1, "the partner's app")
end)

-- the one who was the partner is the one who changes: it hosts the next room, set to "together"
T.the_partner_hosts_the_next_room_and_changed_it = clean(function()
  local w = separate(2)
  w.leave(2); w.leave(1)
  w.restart(2, { free_mode = false }); w.restart(1)
  w.host(2); w.frames(20)
  w.join(1); w.frames(150)
  w.apart("the partner hosts")
  refused(w, 2, "the partner hosts")
end)

-- three players: the host and one of them reunite and go back together; the third comes back with its own story still
T.three_players_one_still_has_its_own_story = clean(function()
  local w = separate(3)
  w.leave(2); w.leave(3)
  assert(w.rule(1, false))
  w.frames(30)
  w.join(2); w.frames(100)
  refused(w, 1, "the first back")
  w.lib[1].F.set_flag(w.env[1], MINE[2]); w.lib[2].F.set_flag(w.env[2], MINE[1]) -- as a reunite leaves them: one story
  w.frames(60)
  assert(w.rule(1, false), "one story: together is taken")
  w.frames(100)
  assert(not w.mode[1] and not w.mode[2], "the two are not together")
  w.join(3); w.frames(150)
  assert(w.flag(1, MINE[3]) == 0 and w.flag(3, MINE[1]) == 0 and w.flag(2, MINE[3]) == 0 and w.flag(3, MINE[2]) == 0,
    "the third one's story was merged")
  refused(w, 1, "the third back")
end)

-- with one story still, the switch made while the partner was away takes effect by itself and nothing is asked
T.equal_stories_go_together_without_a_question = clean(function()
  for _, n in ipairs({ 2, 3 }) do
    for _, how in ipairs({ "leave", "cut", "restart", "present" }) do
      local w = world(n, true)
      if how == "restart" then w.cut(2); w.restart(2) elseif how ~= "present" then w[how](2) end
      assert(w.rule(1, false))
      w.frames(30)
      if how ~= "present" then w.join(2) end
      w.frames(150)
      for i = 1, n do
        assert(not w.mode[i], how .. ": game " .. i .. " of " .. n .. " still plays its own story")
        assert(not (w.c[i].refused and w.c[i].refused.code == "reunite_first"), how .. ": asked")
      end
      w.set(1); w.frames(60)
      for i = 2, n do assert(w.flag(i, MINE[1]) == 1, how .. ": not one story, game " .. i .. " of " .. n) end
      for i = 1, n do assert(solo.mode(w.c[i].save) ~= 2, how .. ": game " .. i .. " is still marked as apart") end
    end
  end
end)

-- a common story, however the connection goes: nothing is asked and what was done apart is merged, as before
T.a_reconnection_in_a_common_story_asks_nothing = clean(function()
  for _, n in ipairs({ 2, 3 }) do
    for _, how in ipairs({ "cut", "leave", "restart" }) do
      local w = world(n, false)
      if how == "restart" then w.cut(2); w.restart(2) else w[how](2) end
      w.set(1); w.set(2); w.frames(30)
      w.join(2); w.frames(150)
      assert(w.flag(1, MINE[2]) == 1 and w.flag(2, MINE[1]) == 1, how .. ": not merged with " .. n)
      for i = 1, n do
        assert(not w.mode[i] and not (w.c[i].refused and w.c[i].refused.code == "reunite_first"), how .. ": asked with " .. n)
      end
    end
  end
end)

-- from here on what `c` says and hears takes lag() frames more each way; extra(line) adds to one line and all after it
local function slow_line(w, c, lag, extra)
  local s, out, inn, now, more = c.sock, {}, {}, 0, 0
  local send = s.send
  s.send = function(self, l)
    if l:find('"join"', 1, true) then return send(self, l) end
    if extra then more = math.max(more, extra(l)) end
    out[#out + 1] = { at = now + lag + more, l = l }
    return #l
  end
  return function(k)
    for _ = 1, k do
      now = now + 1
      while out[1] and out[1].at <= now do send(s, table.remove(out, 1).l) end
      for i = 1, #s.inbox do inn[#inn + 1] = { at = now + lag, l = s.inbox[i] } end
      for i = #s.inbox, 1, -1 do s.inbox[i] = nil end
      while inn[1] and inn[1].at <= now do s.inbox[#s.inbox + 1] = table.remove(inn, 1).l end
      w.frames(1)
    end
  end
end

-- equal stories: once "together" took effect nothing said late holds it back again, however long the line is, and the rule stands still
T.a_late_hello_does_not_hold_together_again = clean(function()
  for _, lag in ipairs({ 1, 8, 20, 28 }) do
    for _, n in ipairs({ 2, 3 }) do
      local w = world(n, true)
      w.leave(n)
      assert(w.rule(1, false))
      w.frames(24) -- with these lags the hello came just after the release
      assert(w.on(n, function(c) return c:join(w.room, "127.0.0.1") end))
      local run = slow_line(w, w.c[n], lag)
      local flips, last = 0, w.mode[1]
      for _ = 1, 900 do
        run(1)
        if w.mode[1] ~= last then flips, last = flips + 1, w.mode[1] end
      end
      local what = "lag " .. lag .. ", " .. n .. " players: "
      assert(flips <= 2, what .. "the rule changed " .. flips .. " times")
      for i = 1, n do
        assert(not w.mode[i] and solo.mode(w.c[i].save) ~= 2, what .. "game " .. i .. " is not together")
        assert(not (w.c[i].refused and w.c[i].refused.code == "reunite_first"), what .. "asked")
      end
    end
  end
end)

-- three players: the third is cut, the switch is made, and it plays on before it comes back. What it told before the cut is not
-- weighed, though its new story comes some frames after its hello
T.the_third_one_plays_on_while_cut_off = clean(function()
  for _, gone in ipairs({ "cut", "leave" }) do
    for _, late in ipairs({ 0, 8 }) do
      local w = world(3, true)
      w[gone](3)
      assert(w.rule(1, false), "equal as far as known")
      w.frames(30)
      w.set(3); w.frames(20)
      assert(w.on(3, function(c) return c:join(w.room, "127.0.0.1") end))
      slow_line(w, w.c[3], 3, function(l) return l:find('"t":"rd"', 1, true) and late or 0 end)(250)
      assert(w.flag(1, MINE[3]) == 0 and w.flag(2, MINE[3]) == 0, gone .. ", " .. late .. " frames: its story was merged")
      refused(w, 1, gone)
    end
  end
end)

-- a story the players share, after having played apart: one that goes back to a save from before is asked nothing
T.a_shared_story_does_not_ask_when_one_goes_back_to_an_old_save = clean(function()
  for _, n in ipairs({ 2, 3 }) do
    for back = 1, n do
      local w = world(n, true)
      local old = {}
      for a, v in pairs(w.env[back].mem.bytes) do if a < 0x08000000 then old[a] = v end end
      assert(solo.mode(w.c[back].save) == 2, "the old save does not say it played apart")
      assert(w.rule(1, false)); w.frames(60)
      for i = 1, n do w.set(i); w.frames(30) end
      w.cut(back)
      local mem = w.env[back].mem.bytes -- the game is loaded again as it was saved then
      for a in pairs(mem) do if a < 0x08000000 then mem[a] = nil end end
      for a, v in pairs(old) do mem[a] = v end
      w.restart(back, back == 1 and { free_mode = false } or nil)
      if back == 1 then
        for i = 2, n do w.leave(i) end
        w.host(1); w.frames(20)
        for i = 2, n do w.join(i) end
      else
        w.join(back)
      end
      w.frames(200)
      for i = 1, n do
        local what = "game " .. back .. " of " .. n .. " went back, game " .. i .. ": "
        assert(not w.mode[i], what .. "plays apart")
        assert(not (w.c[i].refused and w.c[i].refused.code == "reunite_first"), what .. "asked")
        for j = 1, n do assert(w.flag(i, MINE[j]) == 1, what .. "lacks what game " .. j .. " did") end
      end
    end
  end
end)

-- a partner on 0.1.0-alpha.4 says nothing of its save, so "together" goes on with it as it does there: merged, and nobody is asked
T.a_partner_on_alpha4_goes_on_as_it_does_there = clean(function()
  if not require("test.oldnew_src").load("alpha4") then return "skip: the old version is not available" end
  local w = separate(2, { [2] = true })
  w.leave(2)
  assert(w.rule(1, false))
  w.frames(30)
  w.join(2); w.frames(150)
  assert(not w.mode[1] and not w.mode[2], "they are not together")
  assert(not w.c[1].refused, "asked")
  assert(w.flag(1, MINE[2]) == 1 and w.flag(2, MINE[1]) == 1, "not one story")
end)

-- and a host on 0.1.0-alpha.4 decides as before: its guest follows it
T.a_host_on_alpha4_decides_as_before = clean(function()
  if not require("test.oldnew_src").load("alpha4") then return "skip: the old version is not available" end
  local w = separate(2, { [1] = true })
  w.leave(2)
  assert(w.rule(1, false))
  w.frames(30)
  w.join(2); w.frames(150)
  assert(not w.mode[1] and not w.mode[2], "the guest does not follow")
end)

-- ---- three players: the host's word reaches the other guest late ---------------------------------------------------------

-- the host and game 2 reunited and play together; game 3 is away (gone: "leave", "cut", or "drop": its app comes back by itself) with
-- its own story, or with `one` the same one, its save still saying that it played apart
local function two_and_a_third(gone, one)
  local w = separate(3)
  -- the line drops and stays down until back(i)
  function w.drop(i) w.on(i, function(c) c:disconnect("lost"); c.reconnect_at = c.frame + 1000000 end); w.frames(20) end
  function w.back(i) w.c[i].reconnect_at = w.c[i].frame + 1 end
  if gone == "drop" then w.drop(3) else w[gone](3) end
  for i = 1, one and 3 or 2 do for j = 1, one and 3 or 2 do w.lib[i].F.set_flag(w.env[i], MINE[j]) end end
  w.frames(60)
  assert(w.rule(1, false), "one story: together is taken")
  w.frames(150)
  assert(not w.mode[1] and not w.mode[2], "the two are not together")
  function w.battle(on)
    local m = w.env[1].mem
    if on then w.map = m.read32(A.gMain + 4); m.write32(A.gMain + 4, 0) else m.write32(A.gMain + 4, w.map) end
  end
  function w.uncrossed(what)
    for _, e in ipairs({ { 1, 3 }, { 2, 3 }, { 3, 1 }, { 3, 2 } }) do
      assert(w.flag(e[1], MINE[e[2]]) == 0, what .. ": game " .. e[1] .. " was given game " .. e[2] .. "'s story")
    end
  end
  function w.one(what)
    for i = 1, 3 do
      for j = 1, 3 do assert(w.flag(i, MINE[j]) == 1, what .. ": game " .. i .. " lacks what game " .. j .. " did") end
      assert(not w.mode[i], what .. ": game " .. i .. " plays apart")
      assert(solo.mode(w.c[i].save) ~= 2, what .. ": game " .. i .. " is still marked as apart")
      assert(not w.c[i].pending_state, what .. ": a story still waits in game " .. i)
    end
    assert(not (w.c[1].refused and w.c[1].refused.code == "reunite_first"), what .. ": asked")
  end
  return w
end

T.three_players_the_third_comes_back_with_the_host_in_a_battle = clean(function()
  for _, gone in ipairs({ "leave", "cut" }) do
    local w = two_and_a_third(gone)
    w.battle(true); w.frames(20)
    w.join(3)
    for _ = 1, 20 do w.frames(10); w.uncrossed(gone .. ", in the battle") end
    w.battle(false); w.frames(200)
    w.uncrossed(gone .. ", after the battle")
    refused(w, 1, gone .. ", after the battle")
    assert(not w.c[2].pending_state, "its story still waits in game 2")
  end
end)

T.three_players_the_third_comes_back_on_unequal_lines = clean(function()
  for _, lags in ipairs({ { 1, 1 }, { 4, 4 }, { 4, 2 }, { 2, 4 }, { 6, 4 }, { 4, 6 }, { 30, 1 }, { 1, 30 } }) do
    for phase = 0, 2 do
      local w = two_and_a_third("leave")
      w.frames(phase)
      local run = w.frames
      local host = slow_line(w, w.c[1], lags[1])
      assert(w.on(3, function(c) return c:join(w.room, "127.0.0.1") end))
      local third = slow_line(w, w.c[3], lags[2])
      -- both lines in step: the third one's drives the frames, and each of them moves the host's too
      local function inner(k) w.frames = run; host(k) end
      local what = ("the host %d frames away, the third %d"):format(lags[1], lags[2])
      for _ = 1, 300 do w.frames = inner; third(1); w.frames = run; w.uncrossed(what) end
      refused(w, 1, what)
    end
  end
end)

T.three_players_the_third_comes_back_with_the_host_cut_off = clean(function()
  for _, gone in ipairs({ "leave", "cut", "drop" }) do
    local w = two_and_a_third(gone)
    w.drop(1)
    if gone == "drop" then
      w.back(3)
    else -- the relay keeps the host's seat for the host (server.mjs leaveTrio), the fake one gives the lowest free one
      local send = w.c[3].send
      w.c[3].send = function(self, m, ...) if m.t == "join" then m.seat = 2 end return send(self, m, ...) end
      w.join(3)
    end
    w.frames(200)
    assert(w.c[3].in_room and w.c[3].seat == 2, gone .. ": the third one is not back in its seat")
    w.uncrossed(gone .. ", the host away")
    w.back(1); w.frames(300)
    w.uncrossed(gone .. ", the host back")
    refused(w, 1, gone .. ", the host back")
  end
end)

-- the story that waits is merged as soon as the host names its seat, and with one story nobody is asked
T.three_players_the_third_with_the_same_story_waits_and_is_merged = clean(function()
  for _, how in ipairs({ "battle", "cut", "no" }) do
    local w = two_and_a_third("leave", true)
    if how == "battle" then w.battle(true) elseif how == "cut" then w.drop(1) end
    w.frames(20)
    w.join(3); w.frames(200)
    if how == "battle" then w.battle(false) elseif how == "cut" then w.back(1) end
    w.frames(300)
    w.one(how)
    w.lib[2].F.set_flag(w.env[2], 0x503); w.frames(60)
    assert(w.flag(1, 0x503) == 1 and w.flag(3, 0x503) == 1, how .. ": not one story from here on")
  end
end)

-- a player's name as the game keeps it ("hi" nm)
local function call(w, i, name)
  local p = w.env[i].mem.read32(A.gSaveBlock2Ptr)
  for k = 1, 8 do w.env[i].mem.write8(p + k - 1, name:byte(k) or 0xFF) end
end

-- the host and game 2 are together, game 3 is away with its own story (or, with `one`, the same); 2 leaves as well, so whoever comes
-- first gets seat 1. twins: 2 and 3 have one name. how: "open", the app of 3 stayed open; "closed", it was closed and opened (another life: only its name says who)
local function both_away(how, one, twins)
  local w = separate(3)
  for i, name in ipairs({ "\xBB\xBB", "\xBC\xBC", (twins or how == "same name") and "\xBC\xBC" or "\xBD\xBD" }) do call(w, i, name) end
  w.frames(20)
  w.leave(3)
  for i = 1, one and 3 or 2 do for j = 1, one and 3 or 2 do w.lib[i].F.set_flag(w.env[i], MINE[j]) end end
  w.frames(60)
  assert(w.rule(1, false)); w.frames(150)
  assert(not w.mode[1] and not w.mode[2], "the two are not together")
  w.leave(2); w.frames(60)
  if how ~= "open" then w.restart(3) end
  return w
end

-- "played apart" goes with the player, not with the seat
T.three_players_the_third_comes_back_in_anothers_seat = clean(function()
  for _, how in ipairs({ "open", "closed", "same name" }) do
    local w = both_away(how)
    local function uncrossed(what)
      for _, e in ipairs({ { 1, 3 }, { 2, 3 }, { 3, 1 }, { 3, 2 } }) do
        assert(w.flag(e[1], MINE[e[2]]) == 0, how .. ", " .. what .. ": game " .. e[1] .. " was given game " .. e[2] .. "'s story")
      end
    end
    w.join(3); w.frames(200)
    assert(w.c[3].seat == 1, "not in the other one's seat")
    uncrossed("3 back")
    local c = w.c[1]
    assert(c:_rules().free_mode and c.refused and c.refused.code == "reunite_first", how .. ": nobody was asked")
    w.join(2); w.frames(200)
    assert(w.c[2].seat == 2)
    uncrossed("2 back in the seat of 3")
  end
end)

-- another player in its seat is not asked for it, and does not make the host forget it either
T.three_players_another_one_in_the_thirds_seat = clean(function()
  for _, how in ipairs({ "open", "closed", "same name" }) do
    local w = both_away(how)
    local send = w.c[2].send
    w.c[2].send = function(self, m, ...) if m.t == "join" then m.seat = 2 end return send(self, m, ...) end
    w.join(2); w.frames(200)
    assert(w.c[2].seat == 2, "not in the seat of 3")
    assert(not w.mode[1] and not w.mode[2] and not w.c[1].refused, how .. ": asked for a story that is one")
    w.lib[2].F.set_flag(w.env[2], 0x503); w.frames(60)
    assert(w.flag(1, 0x503) == 1, how .. ": not one story")
    w.join(3); w.frames(200)
    assert(w.c[3].seat == 1)
    assert(w.flag(1, MINE[3]) == 0 and w.flag(2, MINE[3]) == 0 and w.flag(3, MINE[1]) == 0, how .. ": the stories were joined")
    assert(w.c[1].refused and w.c[1].refused.code == "reunite_first", how .. ": nobody was asked")
  end
end)

-- a name is no proof of who it is: whoever has the third one's name does not make the host forget what the third one's story is.
-- "saved": 2 comes back from a save that still says it played apart; "another": it is somebody whose save never did
T.three_players_a_name_of_two = clean(function()
  for _, who in ipairs({ "saved", "another" }) do for _, how in ipairs({ "open", "closed" }) do
    local what = who .. ", " .. how
    local w = both_away(how, false, who == "saved")
    if who == "saved" then solo.set_mode(w.c[2].save, 2) else call(w, 2, "\xBD\xBD") end
    w.restart(2)
    for i = 2, 3 do -- each one in its own seat
      local send = w.c[i].send
      w.c[i].send = function(self, m, ...) if m.t == "join" then m.seat = i - 1 end return send(self, m, ...) end
    end
    w.join(2); w.frames(200)
    assert(not w.mode[1] and not w.mode[2] and not w.c[1].refused, what .. ": asked for a story that is one")
    w.join(3); w.frames(200)
    assert(w.c[2].seat == 1 and w.c[3].seat == 2)
    for i = 1, 2 do assert(w.flag(i, MINE[3]) == 0 and w.flag(3, MINE[i]) == 0, what .. ": the stories were joined") end
    assert(w.c[1].refused and w.c[1].refused.code == "reunite_first", what .. ": nobody was asked")
  end end
end)

-- with one story nobody is asked in another's seat either
T.three_players_the_same_story_in_anothers_seat = clean(function()
  for _, how in ipairs({ "open", "closed", "same name" }) do
    local w = both_away(how, true)
    w.join(3); w.frames(200)
    w.join(2); w.frames(200)
    assert(w.c[3].seat == 1 and w.c[2].seat == 2)
    assert(not w.c[1].refused, how .. ": asked")
    w.lib[3].F.set_flag(w.env[3], 0x503); w.frames(60)
    for i = 1, 3 do assert(not w.mode[i] and w.flag(i, 0x503) == 1, how .. ": game " .. i .. " plays apart") end
  end
end)

-- a story never waits for ever
T.three_players_what_ends_the_wait = clean(function()
  for _, how in ipairs({ "the host quits", "the seat leaves", "each their own" }) do
    local w = two_and_a_third("leave")
    w.battle(true); w.frames(5)
    w.join(3); w.frames(60)
    assert(w.c[2].pending_state and w.c[2].peers[2].state, how .. ": nothing waits in game 2")
    if how == "the host quits" then w.leave(1)
    elseif how == "the seat leaves" then w.leave(3)
    else w.rule(1, true); w.battle(false) end
    w.frames(200)
    assert(not w.c[2].pending_state and not w.c[2].peers[2].state, how .. ": it still waits")
    w.uncrossed(how)
  end
end)

-- the third one loads its game again while its story waits: the one merged is that of the life the host names
T.three_players_a_new_life_while_it_waits = clean(function()
  local w = two_and_a_third("leave", true)
  w.battle(true); w.frames(5)
  w.join(3); w.frames(60)
  local was = w.c[3].life
  w.on(3, function(c) c.life_due = true end); w.frames(60)
  assert(w.c[3].life ~= was, "no new life")
  w.battle(false); w.frames(300)
  w.one("a new life")
end)

-- a host on 0.1.0-alpha.4 names nobody: two guests under it go on as they did
T.three_players_a_host_on_alpha4_decides_as_before = clean(function()
  if not require("test.oldnew_src").load("alpha4") then return "skip: the old version is not available" end
  local w = separate(3, { [1] = true })
  w.leave(3)
  assert(w.rule(1, false) or w.leave(2) or w.rule(1, false))
  w.frames(30)
  if not w.c[2].in_room then w.join(2) end
  w.join(3); w.frames(300)
  for i = 1, 3 do
    assert(not w.mode[i] and not w.c[i].pending_state, "game " .. i .. " does not follow")
    for j = 1, 3 do assert(w.flag(i, MINE[j]) == 1, "game " .. i .. " lacks game " .. j .. "'s story") end
  end
end)

-- with no save that played apart nothing new goes over the line
T.three_players_a_common_story_sends_nothing_new = clean(function()
  local w = world(3, false)
  local said = {}
  for i = 1, 3 do
    local send = w.c[i].send
    w.c[i].send = function(self, m, ...)
      if m.t == "ru" then said.ru = true; assert(m.cl == nil and m.hold == nil, "the rules say more") end
      if m.t == "state" then said.state = true; assert(m.sp == nil, "the story says more") end
      return send(self, m, ...)
    end
  end
  w.set(1); w.frames(30)
  w.on(3, function(c) c:disconnect("lost"); c.reconnect_at = c.frame + 20 end); w.set(3)
  w.frames(200)
  assert(said.ru and said.state, "nothing was said")
  w.lib[2].F.set_flag(w.env[2], MINE[2]); w.frames(60)
  for i = 1, 3 do for j = 1, 3 do assert(w.flag(i, MINE[j]) == 1, "not one story") end end
end)

-- ---- two different builds, and the guest's slot --------------------------------------------------------------------------

-- two builds that both say how the save was played: the digest of one story is written in another form between them (lib/reunite.lua), and
-- one told before the other's build was known is told again, not weighed
T.one_story_on_two_builds_is_not_asked = clean(function()
  local K = syms.const
  for _, how in ipairs({ "leave", "restart", "cut" }) do
    for _, lag in ipairs({ 0, 1, 3, 6, 10 }) do
      for phase = 0, 7 do
        local w = world(2, true)
        local function builds() w.c[1].build_key, w.c[2].build_key = "build A", "build B" end
        builds()
        for i = 1, 2 do w.on(i, function(c) c:_hello() end) end
        w.frames(40)
        for i = 1, 2 do w.lib[i].F.set_flag(w.env[i], K.TRAINER_FLAGS_START + K.GYM_LEADER_1) end -- the forms differ in this mark
        w.frames(60)
        if how == "restart" then w.leave(2); w.restart(2); builds() else w[how](2) end
        assert(w.rule(1, false)); w.frames(30 + phase)
        assert(w.on(2, function(c) return c:join(w.room, "127.0.0.1") end))
        slow_line(w, w.c[2], lag)(300)
        local what = ("%s, %d frames away, phase %d"):format(how, lag, phase)
        assert(not w.c[1].refused, what .. ": asked")
        assert(not w.c[1].story_held and not w.mode[1] and not w.mode[2], what .. ": still held back")
      end
    end
  end
end)

-- the portal writes what settings_view().shared holds into the guest's slot on every "ru": "individual" only while "together" is held back
-- is not in it, and what was decided is
T.a_held_story_setting_is_not_given_to_the_guests_slot = clean(function()
  for _, n in ipairs({ 2, 3 }) do
    for _, same in ipairs({ true, false }) do
      local w = world(n, true)
      if not same then for i = 1, n do w.set(i) end; w.frames(40) end
      w.leave(n)
      assert(w.rule(1, false) or not same or n == 3)
      if n == 3 then w.leave(2); assert(w.rule(1, false)); w.join(2) end
      w.frames(30)
      local slot, took, held = "before", 0, 0
      assert(w.on(n, function(c) return c:join(w.room, "127.0.0.1") end))
      local line = slow_line(w, w.c[n], 6)
      for _ = 1, 300 do
        line(1)
        local v = w.on(n, function(c) return c:settings_view() end)
        if v.host_cfg and v.host_cfg.n ~= took then -- as the portal's _take_host_cfg does
          took = v.host_cfg.n
          if v.shared.free_mode ~= nil then slot = v.shared.free_mode end
          if w.c[n].host_hold then held = held + 1; assert(slot == "before", "the slot was given a value held back") end
        end
      end
      assert(held > 0 or n == 3, "nothing was held back")
      assert(slot == (not same), ("%d players, one story %s: the slot ended with %s"):format(n, tostring(same), tostring(slot)))
    end
  end
end)

return T
