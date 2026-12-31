-- SPDX-License-Identifier: GPL-3.0-or-later

-- Emerald's fifth Leader fights only at exactly 6 of his gym's counter, and the first four Leaders' scripts add 1 each: two players who
-- beat the same Leader apart added twice for one badge (lib/gamerules.lua _fifth_gym puts the counter right).
local F = require("test.fake")
local Coop = require("lib.coop")
local gamerules = require("lib.gamerules")
local policy = require("lib.flagpolicy")
local save = require("lib.save")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}
local NONE = { poll = function() end }
local VAR, BADGE = K.GYM5_VAR - policy.VARS_START, K.BADGE1_FLAG
local BEATEN, NO_GUIDE, MART = K.GYM5_BEATEN, K.GYM5_HIDE_GUIDE, K.GYM5_MART
local WAIT = 120 + 30

-- one frame of the game's own scripts
local function leader(env, i) -- 1-4: badge, addvar, and at 6 what the fourth opens
  F.set_flag(env, BADGE + i - 1)
  F.set_var(env, VAR, F.var(env, VAR) + 1)
  if F.var(env, VAR) == 6 then F.clear_flag(env, NO_GUIDE); F.set_flag(env, MART) end
end
local function fifth(env) F.set_flag(env, BEATEN); F.set_var(env, VAR, 7); F.set_flag(env, BADGE + 4) end

local function badges(env, n) for i = 0, 7 do (i < n and F.set_flag or F.clear_flag)(env, BADGE + i) end end

-- a game with this counter and these badges, the lesson done
local function boot(env, var, n) F.set_var(env, VAR, var); badges(env, n); F.set_flag(env, NO_GUIDE) end

-- n games in one room. old: { [i] = true } the games of the published version
local function room(n, old)
  local relay = n == 3 and F.trio_relay() or F.relay()
  local w = { relay = relay, env = {}, c = {}, n = n }
  local OLD = old and require("test.oldnew_src").load("alpha4")
  local lib = {}
  for i = 1, n do
    local req = old and old[i] and OLD or require
    lib[i] = { F = req("test.fake"), Coop = req("lib.coop") }
    local env = lib[i].F.rom_env()
    lib[i].F.game_boot(env, 0, 9, 8 + 2 * i, 10, 1, i == 2 and 1 or 0)
    env.socket = relay.socket
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    boot(env, 2, 0)
    w.env[i], w.c[i] = env, lib[i].Coop.new(env)
  end
  function w.frames(k)
    for _ = 1, k do
      for i = 1, n do relay.pump(w.c[i].sock or NONE) end
      for i = 1, n do w.c[i]:on_frame(); lib[i].F.stub_frame(w.env[i]) end
    end
  end
  function w.join(i)
    local c = w.c[i]
    assert(c:join(w.c[1].room, "127.0.0.1"))
    w.frames(8)
  end
  function w.start()
    assert(w.c[1]:host("127.0.0.1", nil, n == 3 and 3 or nil)); w.frames(1)
    for i = 2, n do w.join(i) end
    w.frames(30)
  end
  function w.all(want, what)
    for i = 1, n do
      local got = F.var(w.env[i], VAR)
      assert(got == want, what .. ": game " .. i .. " counts " .. got .. ", not " .. want)
    end
  end
  return w
end

-- the counter of each game along k frames: how many times it changed
local function changes(w, k)
  local n, was = 0, {}
  for i = 1, w.n do was[i] = F.var(w.env[i], VAR) end
  for _ = 1, k do
    w.frames(1)
    for i = 1, w.n do local v = F.var(w.env[i], VAR); if v ~= was[i] then n, was[i] = n + 1, v end end
  end
  return n
end

function T.both_beat_the_same_leader_apart()
  for _, n in ipairs({ 2, 3 }) do for _, between in ipairs({ 0, 1, 4, 40 }) do
    local w = room(n); w.start()
    for i = 1, n do leader(w.env[i], 1); w.frames(between) end
    w.frames(WAIT * 2)
    w.all(3, n .. " players, " .. between .. " frames between them")
    for k = 2, 4 do
      for i = 1, n do leader(w.env[i], k); w.frames(between) end
      w.frames(WAIT * 4)
    end
    w.all(6, "four badges")
    for i = 1, n do assert(F.flag(w.env[i], NO_GUIDE) == 0 and F.flag(w.env[i], MART) == 1, "the guide at the door, the shop filled") end
    fifth(w.env[n]); w.frames(WAIT * 3)
    w.all(7, "the fifth Leader beaten")
  end end
end

-- the saves that hold the fault: four badges and 7, the fifth Leader not beaten
function T.a_save_past_the_fifth_leader_goes_back()
  for _, n in ipairs({ 2, 3 }) do
    local w = room(n)
    for i = 1, n do boot(w.env[i], 7, 4) end
    w.start(); w.frames(WAIT * 2)
    w.all(6, "four badges and 7")
    for i = 1, n do assert(F.flag(w.env[i], NO_GUIDE) == 0 and F.flag(w.env[i], MART) == 1) end
    assert(changes(w, 1500) == 0, "and it stays")
  end
end

-- a partner of the published version repairs nothing: it takes ours, and an add of its own is put right again
function T.a_partner_of_an_earlier_version()
  for old = 1, 2 do
    local w = room(2, { [old] = true })
    for i = 1, 2 do boot(w.env[i], 7, 4) end
    w.start(); w.frames(WAIT * 2)
    w.all(6, "game " .. old .. " older")
    assert(changes(w, 1500) == 0, "game " .. old .. " older: no coming and going")
    fifth(w.env[old]); w.frames(WAIT * 2)
    w.all(7, "beaten in the older game")
  end
end

-- one that holds on to its number (a badge the other game does not have) is not fought over
function T.two_games_that_never_agree_calm_down()
  local w = room(2); w.start()
  badges(w.env[1], 3); w.frames(WAIT * 3)
  local n = 0
  for _ = 1, 8000 do -- the other side writes its 7 as soon as it sees another number
    w.frames(1)
    if F.var(w.env[2], VAR) ~= 7 then F.set_var(w.env[2], VAR, 7); n = n + 1 end
  end
  assert(n <= 16, "written over " .. n .. " times")
end

-- ---- one game ------------------------------------------------------------------------------------------------

local function solo(var, n)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  boot(env, var, n)
  local g, f = gamerules.new(env.mem, save.new(env.mem), {}), 0
  local function run(frames, free)
    for _ = 1, frames // 8 do f = f + 8; g:_fifth_gym(f) end
    return F.var(env, VAR)
  end
  return env, g, run
end

function T.what_the_badges_say()
  for n = 0, 4 do for var = 2, 10 do
    local env, _, run = solo(var, n)
    assert(run(WAIT) == n + 2, n .. " badges and " .. var)
    assert(F.flag(env, NO_GUIDE) == (n == 4 and 0 or 1) and (n < 4 or F.flag(env, MART) == 1), n .. " badges and " .. var .. ": the guide")
  end end
  for n = 0, 4 do for var = 0, 1 do
    local _, _, run = solo(var, n)
    assert(run(WAIT * 4) == var, "before the lesson nothing is touched")
  end end
end

function T.the_guide_shown_too_early_goes_back()
  local env, _, run = solo(6, 3)
  F.clear_flag(env, NO_GUIDE); F.set_flag(env, MART)
  assert(run(WAIT) == 5 and F.flag(env, NO_GUIDE) == 1 and F.flag(env, MART) == 1, "what the shop sells is not taken back")
  leader(env, 4)
  assert(run(WAIT * 4) == 6 and F.flag(env, NO_GUIDE) == 0)
end

function T.a_beaten_fifth_leader_stays_beaten()
  for _, by in ipairs({ { BEATEN }, { BADGE + 4 }, { BEATEN, BADGE + 4 } }) do
    for var = 2, 10 do
      local env, _, run = solo(var, 4)
      for _, id in ipairs(by) do F.set_flag(env, id) end
      assert(run(WAIT * 4) == (var == 8 and 8 or 7), "beaten and " .. var)
      assert(F.flag(env, NO_GUIDE) == 1 and F.flag(env, MART) == 0, "no flag is touched")
    end
  end
  -- his trainer mark alone (no flag, no badge): the script that writes the three never ran, so he must fight
  local env, _, run = solo(7, 4)
  F.set_flag(env, K.TRAINER_FLAGS_START + 269)
  assert(run(WAIT) == 6)
end

-- while a script runs here or a partner reads or fights, a badge may be on its way
function T.never_in_the_middle_of_a_script()
  local env, g, run = solo(7, 4)
  env.mem.write8(A.sGlobalScriptContextStatus, 0)
  assert(run(2000) == 7, "a script runs")
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  g.reading = true
  assert(run(2000) == 7, "the partner's runs")
  policy.individual = true
  local ok, got = pcall(run, WAIT)
  policy.individual = false
  assert(ok and got == 6, "each their own story: the partner's script writes nothing here")
  F.set_var(env, VAR, 7); g.reading = false; g:reset()
  assert(run(64) == 7, "just over: not yet")
  assert(run(WAIT) == 6)
end

function T.a_game_without_that_gym_runs_nothing()
  local was = gamerules.GYM5
  gamerules.GYM5 = nil
  local _, _, run = solo(7, 4)
  local ok, got = pcall(run, 2000)
  gamerules.GYM5 = was
  assert(ok and got == 7)
end

return T
