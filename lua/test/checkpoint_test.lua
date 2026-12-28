-- SPDX-License-Identifier: GPL-3.0-or-later

-- Joint checkpoints: the store (lib/checkpoint.lua) and the protocol between two clients
-- (Coop:_cp_*), with an in-memory file system and states that copy the fake RAM.
local F = require("test.fake")
local Coop = require("lib.coop")
local checkpoint = require("lib.checkpoint")
local mailbox = require("lib.mailbox")
local syms = require("data.symbols")
local A = syms.addr
local T = {}

local function memfs()
  local files = {}
  return { files = files,
    read = function(p) local v = files[p]; return type(v) == "string" and v or nil end,
    write = function(p, d) files[p] = d; return true end,
    remove = function(p) files[p] = nil end,
    rename = function(a, b) if files[a] == nil then return false end files[b], files[a] = files[a], nil; return true end,
    exists = function(p) return files[p] ~= nil end }
end

-- A state is a copy of the RAM (the ROM copy is not in a state, as in mGBA)
local function with_states(env, fs)
  env.fs = fs
  env.state_save = function(path)
    local snap = {}
    for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then snap[a] = v end end
    fs.files[path] = snap
    return true
  end
  env.state_load = function(path)
    local snap = fs.files[path]
    if type(snap) ~= "table" then return false end
    for a in pairs(env.mem.bytes) do if a < 0x08000000 then env.mem.bytes[a] = nil end end
    for a, v in pairs(snap) do env.mem.bytes[a] = v end
    return true
  end
end

local VAR = 0x20 -- a story var index of the fake game (lib/flagpolicy: any synced var would do; the test only reads it back)

-- Host A and guest B together, free, checkpoints on in both (n: the joint save both games were loaded from)
local function pair(n, host_opts)
  local relay = F.relay()
  local w = { relay = relay, envA = F.rom_env(), envB = F.rom_env() }
  F.game_boot(w.envA, 0, 9, 10, 10, 1, 0)
  F.game_boot(w.envB, 0, 9, 12, 10, 1, 1)
  for _, env in ipairs({ w.envA, w.envB }) do
    env.socket, env.tr_auto = relay.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_var(env, Coop.SAVE_VAR, n or 0)
    with_states(env, memfs())
  end
  w.a, w.b = Coop.new(w.envA), Coop.new(w.envB)
  local ao = { fs = w.envA.fs }
  for k, v in pairs(host_opts or {}) do ao[k] = v end
  w.a:checkpoints("cp/", ao)
  w.b:checkpoints("cp/", { fs = w.envB.fs })
  function w.frames(k)
    for _ = 1, k do
      relay.pump(w.a.sock or { poll = function() end }, w.b.sock or { poll = function() end })
      w.a:on_frame(); F.stub_frame(w.envA)
      w.b:on_frame(); F.stub_frame(w.envB)
    end
  end
  assert(w.a:host("127.0.0.1"))
  w.frames(1)
  assert(w.b:join(w.a.room, "127.0.0.1"))
  w.frames(5)
  assert(w.a:_synced() and w.b:_synced(), "together after the hello")
  return w
end

local function newest(c) return c.cp.idx.pairs[c.cp_pair].auto[1] end

-- the story var as checkpoint `id` holds it
local function var_in(c, env, id)
  local now = {}
  for a, v in pairs(env.mem.bytes) do now[a] = v end
  assert(env.state_load(c.cp:path(id)), "no state for " .. id)
  local v = F.var(env, VAR)
  for a in pairs(env.mem.bytes) do env.mem.bytes[a] = nil end
  for a, x in pairs(now) do env.mem.bytes[a] = x end
  return v
end

-- The first checkpoint of a new pair is taken as soon as both are calm, under one id in both games
local function first_autosave(w)
  w.frames(Coop.CP_RETRY + 5)
  local ea, eb = newest(w.a), newest(w.b)
  assert(w.a.cp_pair and w.a.cp_pair == w.b.cp_pair, "one pair id in both")
  assert(ea and eb and ea.id == eb.id and w.a.cp:has(ea.id) and w.b.cp:has(eb.id), "the same checkpoint in both")
  return ea.id
end

-- The relay had no room for a delivery: it waits in the giver's game. A checkpoint taken then would hold the giving without the
-- receiving, and its load drops what came at or after its joint save: nobody would deliver it again.
function T.no_checkpoint_while_a_delivery_waits_for_room_at_the_relay()
  local w = pair()
  local id = first_autosave(w)
  w.relay.full = true
  assert(w.a:send({ t = "gf", k = mailbox.GIFT.ADD, i = 13, n = 1, b = w.a:_n() }))
  w.a.gf_at = w.a.frame -- as Coop:_gifts_out does
  w.frames(Coop.CP_GIFT_QUIET + 30)
  assert(#w.a.ob.items == 1 and #w.relay.given == 0, "still waiting for room")
  w.a.cp_due = "timer"
  w.frames(Coop.CP_RETRY + 5)
  assert(newest(w.a).id == id, "no checkpoint with the delivery on its way")
  w.relay.full = false
  w.frames(1800 + Coop.CP_GIFT_QUIET + Coop.CP_RETRY) -- the retry gets through, and the autosave follows
  assert(#w.a.ob.items == 0 and #w.relay.given == 1, "delivered once")
  assert(newest(w.a).id ~= id, "then the checkpoint is taken")
end

function T.store_keeps_the_last_three_and_their_files()
  local fs = memfs()
  local s = checkpoint.open("cp/", fs)
  for i = 1, 5 do
    local id = s:next_id("0000abcd")
    fs.files[s:path(id)] = "state"
    s:add_auto("0000abcd", { id = id, t = i })
  end
  local d = s.idx.pairs["0000abcd"]
  assert(#d.auto == 3 and d.auto[1].id == "0000abcd-5" and d.auto[3].id == "0000abcd-3")
  assert(not fs.exists("cp/0000abcd-1.ss") and not fs.exists("cp/0000abcd-2.ss") and fs.exists("cp/0000abcd-3.ss"), "dropped files go")
  -- a slot keeps its file even when the history drops the same id
  s:set_slot("0000abcd", 2, { id = "0000abcd-3", t = 9 })
  for i = 6, 8 do local id = s:next_id("0000abcd"); fs.files[s:path(id)] = "state"; s:add_auto("0000abcd", { id = id, t = i }) end
  assert(fs.exists("cp/0000abcd-3.ss"), "still named by slot 2")
  -- the index on disk reads back the same (and from its .tmp when a crash came between the write and the rename)
  local again = checkpoint.open("cp/", fs)
  assert(again.idx.pairs["0000abcd"].slots["2"].id == "0000abcd-3" and #again.idx.pairs["0000abcd"].auto == 3)
  fs.files["cp/index.json.tmp"], fs.files["cp/index.json"] = fs.files["cp/index.json"], nil
  assert(checkpoint.open("cp/", fs).idx.pairs["0000abcd"].seq == 8)
end

-- the app killed at each step of an index write (and in the middle of the write itself): the next start has a whole index, the
-- one before or the new one. On Windows a rename removes its target first, one more step to die at
function T.a_cut_at_any_step_of_an_index_write_starts_from_a_whole_index()
  for _, windows in ipairs({ false, true }) do
    for cut = 1, windows and 5 or 3 do
      local fs = memfs()
      local s = checkpoint.open("cp/", fs)
      for i = 1, 2 do local id = s:next_id("0000abcd"); fs.files[s:path(id)] = "state"; s:add_auto("0000abcd", { id = id, t = i }) end
      local step, write, rename, remove = 0, fs.write, fs.rename, fs.remove
      local function live() step = step + 1; if step >= cut then error("cut", 0) end end
      fs.write = function(p, d) if step + 1 >= cut then fs.files[p] = d:sub(1, #d // 2) end; live(); return write(p, d) end
      fs.rename = function(a, b)
        if fs.files[a] == nil then return false end
        if windows then live(); fs.files[b] = nil end
        live()
        return rename(a, b)
      end
      local id = s:next_id("0000abcd"); fs.files[s:path(id)] = "state"
      local ok = pcall(s.add_auto, s, "0000abcd", { id = id, t = 3 })
      assert(not ok, "cut " .. cut .. " happened")
      fs.write, fs.rename, fs.remove = write, rename, remove
      local d = checkpoint.open("cp/", fs).idx.pairs["0000abcd"]
      assert(d and (d.seq == 2 or d.seq == 3) and #d.auto == d.seq and d.auto[1].id == "0000abcd-" .. d.seq,
        (windows and "windows " or "") .. "cut " .. cut .. ": " .. tostring(d and d.seq))
    end
  end
end

function T.ids_from_the_partner_cannot_name_other_files()
  for _, bad in ipairs({ "../x-1", "0000abcd-1/../../a", "0000abcd-", "ABCDEFGH-1", "solo-1.ss", ("1"):rep(30), 7 }) do
    assert(not checkpoint.valid_id(bad), tostring(bad))
  end
  assert(checkpoint.valid_id("0a1b2c3d-12") and checkpoint.valid_id("solo-3"))
  local s = checkpoint.open("cp/", memfs())
  s.fs.files["cp/x.json"] = "{}"
  s.fs.files["cp/index.json"] = '{"pairs":{"../evil":{"auto":[{"id":"../evil-1"}]},"0000abcd":{"auto":[{"id":"../a"},{"id":"0000abcd-2","t":5}]}}}'
  s:reload()
  assert(not s.idx.pairs["../evil"] and #s.idx.pairs["0000abcd"].auto == 1, "a bad index entry is dropped")
end

function T.both_games_autosave_under_one_id()
  local w = pair()
  local id = first_autosave(w)
  assert(w.envA.fs.files["cp/" .. id .. ".ss"] and w.envB.fs.files["cp/" .. id .. ".ss"])
  -- a shared scene that ends is the next one
  w.a.scene = { state = "shared" }
  w.frames(1)
  w.a.scene = nil
  w.frames(Coop.CP_RETRY + 5)
  assert(newest(w.a).id ~= id and newest(w.a).id == newest(w.b).id, "a new checkpoint after the scene")
  -- not while a delivery may still be on its way
  w.a.gf_at = w.a.frame
  w.a:_cp_due("timer")
  local before = newest(w.a).id
  w.frames(Coop.CP_RETRY * 2)
  assert(newest(w.a).id == before, "no checkpoint right after a delivery")
  w.frames(Coop.CP_GIFT_QUIET)
  assert(newest(w.a).id ~= before and newest(w.a).id == newest(w.b).id, "taken once it is surely there")
end

-- A case: before any in-game save, B's app closes and B joins again from the title screen. Both load the newest
-- checkpoint both have: B is back where both were, and A goes back with it (no pause left, no return to a joint save).
function T.a_rejoin_from_the_title_loads_the_last_checkpoint_in_both()
  local w = pair()
  local id = first_autosave(w)
  F.set_var(w.envA, VAR, 5); F.set_var(w.envB, VAR, 7) -- both went on after it
  F.place_player(w.envB, 0, 9, 20, 10, 1)
  w.frames(5)
  -- B's app closes (the connection drops) and opens again at the title screen with the same files
  w.relay.drop(w.b.sock)
  w.b.sock = nil
  w.frames(5)
  assert(w.a.trade.s and w.a.trade.s.role == "W", "A waits for B")
  local envB2 = F.rom_env()
  envB2.socket, envB2.tr_auto = w.relay.socket, true
  with_states(envB2, w.envB.fs)
  local b2 = Coop.new(envB2)
  b2:checkpoints("cp/", { fs = envB2.fs })
  assert(b2:join(w.a.room, "127.0.0.1"))
  w.b, w.envB = b2, envB2
  w.frames(30)
  assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0, "both games are back at the checkpoint")
  assert(w.envB.mem.read16(0x02025000) == 12, "B where it was")
  assert(newest(w.a).id == id and newest(w.b).id == id and newest(w.a).from, "the loaded checkpoint goes on as the newest")
  w.frames(20)
  assert(w.a:_synced() and w.b:_synced(), "together again")
  assert(not w.a.must_reload and not w.b.must_reload and not w.envA.reset and not w.envB.reset, "nobody goes back to a joint save")
  assert(not w.a.trade.s and not w.b.trade.s and not w.a.cp_expect and not w.b.cp_expect, "no pause left")
end

-- The time of a checkpoint and of a save made alone are whole seconds: a save alone and the pair's first checkpoint within one second
-- (fast-forward, a partner who joins at once) left that checkpoint "older" than the save, and a rejoin loaded nothing.
function T.a_checkpoint_in_the_same_second_as_a_save_alone_is_newer()
  local real, now = os.time, 1000
  os.time = function() return now end
  local ok, err = pcall(function()
    local w = pair()
    w.a.cp:mark_alone(); w.b.cp:mark_alone()
    first_autosave(w)
    local p = w.a.cp_pair
    assert(not w.a.cp:alone_since(p) and not w.b.cp:alone_since(p), "the pair's checkpoint is newer in both games")
    w.a.cp:mark_alone()
    assert(w.a.cp:alone_since(p), "a save alone right after it is newer again, in the same second")
    now = 500
    assert(w.a.cp:now() > w.a.cp.idx.alone, "also with a clock that went back")
    w.a.cp:mark_alone()
    assert(w.a.cp:alone_since(p), "and so is a save alone")
  end)
  os.time = real
  assert(ok, err)
end

-- The guest plays the shared game alone ("Play alone": no room, no rolling autosave of its own), saves with START > SAVE and
-- quits. Joining the host again from the title must keep that save: the pair's last checkpoint is older than the guest's game.
function T.a_guest_that_saved_alone_keeps_its_own_game_when_it_rejoins()
  local w = pair()
  local id = first_autosave(w)
  w.relay.drop(w.b.sock)
  w.b.sock = nil
  w.frames(5)
  -- B's app opens again alone, from the game's own save, and walks somewhere new
  local envS = F.rom_env()
  envS.socket, envS.tr_auto = w.relay.socket, true
  with_states(envS, w.envB.fs)
  F.game_boot(envS, 0, 9, 30, 30, 1, 1)
  envS.mem.write8(A.sGlobalScriptContextStatus, 2)
  F.set_var(envS, VAR, 9)
  local alone = Coop.new(envS)
  alone:checkpoints("cp/", { fs = envS.fs })
  assert(alone:host("127.0.0.1")) -- the guest's own relay and room: nobody joins it
  for _ = 1, 40 do alone:on_frame(); F.stub_frame(envS) end
  envS.mem.write16(A.gSaveAttemptStatus, 1) -- START > SAVE: the game saves by itself, nobody is paired
  for _ = 1, 5 do alone:on_frame(); F.stub_frame(envS) end
  -- the app closes; it opens at the title from that save and joins the host
  local envB2 = F.rom_env()
  envB2.socket, envB2.tr_auto = w.relay.socket, true
  with_states(envB2, w.envB.fs)
  F.game_boot(envB2, 0, 9, 30, 30, 1, 1)
  envB2.mem.write8(A.sGlobalScriptContextStatus, 2)
  F.set_var(envB2, VAR, 9)
  local b2 = Coop.new(envB2)
  b2:checkpoints("cp/", { fs = envB2.fs })
  assert(b2:join(w.a.room, "127.0.0.1"))
  w.b, w.envB = b2, envB2
  w.frames(60)
  assert(F.var(w.envB, VAR) == 9 and w.envB.mem.read16(0x02025000) == 30, "B keeps what it saved alone")
  assert(not w.a.cp_load_out and not w.b.cp_load_now, "no checkpoint was loaded")
  assert(w.a:_synced() and w.b:_synced(), "together again")
  assert(not w.a.must_reload and not w.b.must_reload and not w.envA.reset and not w.envB.reset, "nobody goes back to a joint save")
  assert(newest(w.a).id == id, "the pair's checkpoint is still the one from before, or a newer one of both games")
end

-- The mirror: the host stays after the guest left, saves with START > SAVE alone, and the guest comes back with a new life. The host's
-- game went on after the last joint save, but its own save is progress: it does not go back to the joint save.
function T.a_host_that_saved_alone_does_not_go_back_when_the_guest_returns()
  local w = pair(3)
  first_autosave(w)
  w.frames(5)
  assert(not w.a.clean, "the host went on after the joint save")
  w.b:leave()
  w.frames(5)
  assert(w.a.seen == nil, "the pair is over")
  F.set_var(w.envA, VAR, 8)
  w.envA.mem.write16(A.gSaveAttemptStatus, 1) -- START > SAVE alone
  w.frames(5)
  local envB2 = F.rom_env()
  envB2.socket, envB2.tr_auto = w.relay.socket, true
  with_states(envB2, w.envB.fs)
  F.game_boot(envB2, 0, 9, 12, 10, 1, 1)
  envB2.mem.write8(A.sGlobalScriptContextStatus, 2)
  F.set_var(envB2, Coop.SAVE_VAR, 3)
  local b2 = Coop.new(envB2)
  b2:checkpoints("cp/", { fs = envB2.fs })
  assert(b2:join(w.a.room, "127.0.0.1"))
  w.b, w.envB = b2, envB2
  w.frames(60)
  assert(not w.a.must_reload and not w.envA.reset, "the host does not go back")
  assert(F.var(w.envA, VAR) == 8, "the host keeps what it saved alone")
  assert(w.a:_synced() and w.b:_synced(), "together again")
end

-- A guest that only dropped (no leave) keeps its seat and the host's pair: the host's START > SAVE is a joint save that cannot be made
-- (the game says it needs the partner), so a save alone does not exist there to be lost.
function T.a_host_cannot_save_alone_while_the_pair_only_dropped()
  local w = pair(3)
  first_autosave(w)
  w.relay.drop(w.b.sock)
  w.b.sock = nil
  w.frames(5)
  w.envA.mem.write8(require("lib.mailbox").ADDR + require("lib.mailbox").OFF.SV_STATE, require("lib.mailbox").SV.ASK)
  w.frames(3)
  assert(w.envA.mem.read8(require("lib.mailbox").ADDR + require("lib.mailbox").OFF.SV_STATE) ~= require("lib.mailbox").SV.GO
    and (w.envA.saves or 0) == 0, "no save was run")
end

-- Both apps close and open again at the title with the same files: nothing loads before the players choose. NEW GAME starts a
-- fresh game in both, whose first checkpoint opens a pair of its own (the old saves stay as they were); CONTINUE loads the
-- newest checkpoint both have, as any rejoin does.
local function both_at_the_title(new_game)
  local w = pair()
  local id = first_autosave(w)
  local old = w.a.cp_pair
  w.relay.drop(w.a.sock); w.relay.drop(w.b.sock)
  local envA, envB = F.rom_env(), F.rom_env()
  for i, env in ipairs({ envA, envB }) do
    env.socket, env.tr_auto = w.relay.socket, true
    with_states(env, (i == 1 and w.envA or w.envB).fs)
  end
  w.envA, w.envB, w.a, w.b = envA, envB, Coop.new(envA), Coop.new(envB)
  w.a:checkpoints("cp/", { fs = envA.fs })
  w.b:checkpoints("cp/", { fs = envB.fs })
  assert(w.a:host("127.0.0.1"))
  w.frames(1)
  assert(w.b:join(w.a.room, "127.0.0.1"))
  w.frames(10)
  assert(w.a.cp_hold and w.a.cp_hold.id == id and not w.a.cp_load_out and not w.b.cp_load_now, "nothing loads at the title")
  if new_game then -- Birch's speech in A's game (the partner's follows it): the main menu's callback with a speech task in slot 0
    local S, I = require("lib.screen").A, require("lib.screen").I
    envA.mem.write32(S.gMain + 4, I.speech.cb2)
    envA.mem.write32(S.gTasks, I.speech.first); envA.mem.write8(S.gTasks + 4, 1)
    w.frames(3)
    assert(w.a.cp_fresh and not w.a.cp_hold, "a new game")
    envA.mem.write32(S.gMain + 4, 0); envA.mem.write8(S.gTasks + 4, 0)
  end
  for _, env in ipairs({ envA, envB }) do
    F.game_boot(env, 0, 9, env == envA and 10 or 12, 10, 1, env == envA and 0 or 1)
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
  end
  return w, id, old
end

-- The first checkpoint of a new pair is taken as soon as both are calm, under one id in both games
-- As both_at_the_title, on a game whose menu is not shown without a save (menu.auto): `drive(w, game)` plays the screens,
-- then `check(w, id)` looks at what became of checkpoint `id`
local function unshown(saved_a, saved_b, drive, check)
  local scr = require("lib.screen")
  local I, S = scr.I, scr.A
  local was = I.menu.auto
  I.menu.auto = true
  local ok, err = xpcall(function()
    local w = pair()
    local id = first_autosave(w)
    local old = w.a.cp_pair
    w.relay.drop(w.a.sock); w.relay.drop(w.b.sock)
    local envA, envB = F.rom_env(), F.rom_env()
    for i, env in ipairs({ envA, envB }) do
      env.socket, env.tr_auto = w.relay.socket, true
      with_states(env, (i == 1 and w.envA or w.envB).fs)
    end
    w.envA, w.envB, w.a, w.b = envA, envB, Coop.new(envA), Coop.new(envB)
    w.a:checkpoints("cp/", { fs = envA.fs, saved = saved_a })
    w.b:checkpoints("cp/", { fs = envB.fs, saved = saved_b })
    assert(w.a:host("127.0.0.1"))
    w.frames(1)
    assert(w.b:join(w.a.room, "127.0.0.1"))
    w.frames(10)
    assert(w.a.cp_hold and w.a.cp_hold.id == id, "held at the title")
    local game = {}
    local function task(env, func) env.mem.write32(S.gTasks, func); env.mem.write8(S.gTasks + 4, func ~= 0 and 1 or 0) end
    function game.menu(env) env.mem.write32(S.gMain + 4, 0x080AAEB9) end -- stage 4 (CB2_GoToMainMenu): the menu is coming
    function game.speech(env) env.mem.write32(S.gMain + 4, I.speech.cb2); task(env, I.speech.first) end
    function game.pick(env, item) -- the shown main menu, `item` confirmed
      env.mem.write32(S.gMain + 4, I.menu.cb2); task(env, I.menu.input)
      env.mem.write16(S.gTasks + 8, 1); env.mem.write16(S.gTasks + 10, item)
      w.frames(2)
      task(env, I.menu.pressed)
      w.frames(2)
    end
    drive(w, game)
    w.frames(30)
    check(w, id)
  end, debug.traceback)
  I.menu.auto = was
  assert(ok, err)
end

-- A loaded checkpoint goes on as the newest autosave, with the label it was loaded by (`from`)
local function loaded(w, id)
  assert(not w.a.cp_hold and not w.a.cp_fresh, "the pair's saves stay its own")
  for _, c in ipairs({ w.a, w.b }) do
    local e = newest(c)
    assert(e.id == id and e.from, "both games load the checkpoint")
  end
end
local function fresh(w)
  assert(w.a.cp_fresh and not w.a.cp_hold, "a new game")
  for _, c in ipairs({ w.a, w.b }) do assert(not newest(c).from, "nothing was loaded") end
end

function T.a_new_game_that_started_by_itself_gets_the_joint_checkpoint_back()
  unshown(false, false, function(w, g)
    g.menu(w.envA); g.menu(w.envB); w.frames(2)
    g.speech(w.envA); w.frames(3); g.speech(w.envB)
  end, loaded)
end

function T.one_side_without_a_sav_starting_by_itself_loads_in_both()
  for _, alone in ipairs({ "envA", "envB" }) do -- the host, then the guest, is the one without a .sav
    unshown(alone ~= "envA", alone ~= "envB", function(w, g)
      g.menu(w[alone]); w.frames(2); g.speech(w[alone])
    end, loaded)
  end
end

function T.continue_followed_by_a_side_without_a_sav_loads_in_both()
  for _, with in ipairs({ "envA", "envB" }) do
    local other = with == "envA" and "envB" or "envA"
    unshown(with == "envA", with == "envB", function(w, g)
      g.menu(w.envA); g.menu(w.envB); w.frames(2)
      g.pick(w[with], 0) -- CONTINUE
      g.speech(w[other])
    end, loaded)
  end
end

function T.new_game_picked_in_a_shown_menu_still_starts_fresh()
  for _, with in ipairs({ "envA", "envB" }) do
    local other = with == "envA" and "envB" or "envA"
    unshown(with == "envA", with == "envB", function(w, g)
      g.menu(w.envA); g.menu(w.envB); w.frames(2)
      g.pick(w[with], 1) -- NEW GAME
      g.speech(w[with]); w.frames(2); g.speech(w[other])
    end, fresh)
  end
end

function T.a_partner_that_reconnects_in_its_new_game_is_still_told_it_started_by_itself()
  unshown(true, false, function(w, g)
    g.menu(w.envB); w.frames(2); g.speech(w.envB)
    w.a.screen.peer_auto, w.a.screen.peer = nil, nil -- as when the partner left
    w.b.screen.told_new, w.b.ts_sent = nil, nil
  end, loaded)
end

function T.new_game_at_the_title_starts_fresh_and_keeps_the_old_saves()
  local w, id, old = both_at_the_title(true)
  F.set_var(w.envA, VAR, 6); F.set_var(w.envB, VAR, 6)
  local fresh = first_autosave(w)
  assert(F.var(w.envA, VAR) == 6 and F.var(w.envB, VAR) == 6, "nothing was loaded")
  assert(w.a.cp_pair ~= old and checkpoint.pair_of(fresh) == w.a.cp_pair, "the new game has a pair of its own")
  for _, c in ipairs({ w.a, w.b }) do
    local d = c.cp.idx.pairs[old]
    assert(d and #d.auto == 1 and d.auto[1].id == id and c.cp:has(id), "the old saves are untouched")
  end
end

function T.continue_at_the_title_loads_the_last_checkpoint()
  local w, id, old = both_at_the_title(false)
  F.set_var(w.envA, VAR, 6); F.set_var(w.envB, VAR, 6)
  w.frames(90) -- the patch goes in within 60 frames of the overworld, then the load
  assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0, "both games are back at the checkpoint")
  assert(w.a.cp_pair == old and newest(w.a).id == id and newest(w.b).id == id)
end

-- Saves made while only one of the two had updated file no checkpoint (the other build's are refused), and an app may die between the
-- game's save and its checkpoint. CONTINUE then goes on from that joint save when both games hold it, not from the older checkpoint.
function T.continue_at_the_title_keeps_a_newer_joint_save_of_both()
  local w, id, old = both_at_the_title(false)
  F.set_var(w.envA, VAR, 6); F.set_var(w.envB, VAR, 6)
  F.set_var(w.envA, Coop.SAVE_VAR, 4); F.set_var(w.envB, Coop.SAVE_VAR, 4)
  w.a.cp:find(old, id).n = 2
  w.frames(200)
  assert(F.var(w.envA, VAR) == 6 and F.var(w.envB, VAR) == 6, "both keep what they saved")
  assert(not w.a.cp_hold and w.a:_synced() and w.b:_synced(), "together again")
  assert(w.a.cp_pair == old and newest(w.a).id ~= id and newest(w.a).id == newest(w.b).id and newest(w.a).n == 4, "a checkpoint of them is filed")
end

-- The guest went in first and the host's game follows its CONTINUE: the host's number reads 0 until its save variable is there
function T.continue_at_the_title_waits_for_the_hosts_own_number()
  local w, id, old = both_at_the_title(false)
  w.envA.mem.write32(A.gMain + 4, 0) -- the host's game back at the title, the patch not there yet
  local magic = w.envA.mem.read32(mailbox.ADDR + mailbox.OFF.MAGIC)
  w.envA.mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0)
  F.set_var(w.envB, VAR, 6); F.set_var(w.envB, Coop.SAVE_VAR, 4); F.set_var(w.envA, Coop.SAVE_VAR, 0)
  w.a.cp:find(old, id).n = 2
  w.frames(60)
  assert(w.a.cp_hold and w.a.cp_hold.gn == 4 and not w.a.ingame, "the guest is in, the host is not")
  F.game_boot(w.envA, 0, 9, 10, 10, 1, 0)
  w.envA.mem.write8(A.sGlobalScriptContextStatus, 2)
  F.set_var(w.envA, VAR, 6)
  w.envA.mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, magic)
  for _ = 1, 100 do w.frames(1); if w.a.ingame then break end end
  assert(w.a.ingame and w.a:_n() == 0, "in, its number not read yet")
  w.frames(10)
  F.set_var(w.envA, Coop.SAVE_VAR, 4)
  w.frames(300)
  assert(F.var(w.envA, VAR) == 6 and F.var(w.envB, VAR) == 6, "both keep what they saved")
  assert(not w.a.cp_hold and newest(w.a).n == 4 and newest(w.a).id ~= id, "a checkpoint of them is filed")
end

-- The two .sav hold different joint saves: the last moment both share is the checkpoint
function T.continue_at_the_title_with_different_joint_saves_loads_the_checkpoint()
  local w, id, old = both_at_the_title(false)
  F.set_var(w.envA, VAR, 6); F.set_var(w.envB, VAR, 6)
  F.set_var(w.envA, Coop.SAVE_VAR, 4); F.set_var(w.envB, Coop.SAVE_VAR, 3)
  w.a.cp:find(old, id).n = 2
  w.frames(300)
  assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0, "both games are back at the checkpoint")
end

-- And a joint save left on purpose for an older one (Store:set_back) does not come back by itself
function T.continue_at_the_title_does_not_bring_back_a_joint_save_that_was_left()
  local w, id, old = both_at_the_title(false)
  F.set_var(w.envA, VAR, 6); F.set_var(w.envB, VAR, 6)
  F.set_var(w.envA, Coop.SAVE_VAR, 4); F.set_var(w.envB, Coop.SAVE_VAR, 4)
  w.a.cp:find(old, id).n = 2
  w.a.cp:set_back(old, 4)
  w.frames(300)
  assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0, "both games are back at the older save")
end

-- The same with a joint save that took number 5 and failed before: the older save was picked at the title, where the mark is that 5
function T.continue_at_the_title_does_not_bring_back_a_left_save_after_one_that_failed()
  for _, late in ipairs({ false, true }) do -- both in at once; the guest in, and the host's game back from a lost link
    local w, id, old = both_at_the_title(false)
    F.set_var(w.envA, VAR, 6); F.set_var(w.envB, VAR, 6)
    F.set_var(w.envA, Coop.SAVE_VAR, 4); F.set_var(w.envB, Coop.SAVE_VAR, 4)
    w.a.cp:find(old, id).n = 2
    w.a.cp:set_top(old, 5)
    w.a.cp:set_back(old, w.a.cp:top(old))
    if late then
      w.a.cp_hold = nil
      w.frames(30)
      w.b:disconnect("lost", "test")
    end
    w.frames(late and 1200 or 300)
    assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0, "both games are back at the older save")
  end
end

-- The host stays in with that joint save; only the guest's app opens again, at the title (it is the one that updated)
local function guest_at_the_title(guest_n)
  local w = pair(2)
  local id = first_autosave(w)
  w.relay.drop(w.b.sock); w.b.sock = nil
  F.set_var(w.envA, VAR, 6); F.set_var(w.envA, Coop.SAVE_VAR, 4)
  w.a.screen.chose, w.a.screen.peer_chose = "new", "new" -- how they began, long ago
  w.frames(5)
  local env = F.rom_env()
  env.socket, env.tr_auto = w.relay.socket, true
  with_states(env, w.envB.fs)
  w.b, w.envB = Coop.new(env), env
  w.b:checkpoints("cp/", { fs = env.fs })
  assert(w.b:join(w.a.room, "127.0.0.1"))
  w.frames(30)
  assert(F.var(w.envA, VAR) == 6 and w.a.cp_hold and not w.a.cp_load_out, "the host waits for the guest's game")
  F.game_boot(env, 0, 9, 12, 10, 1, 1)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  F.set_var(env, VAR, 6); F.set_var(env, Coop.SAVE_VAR, guest_n)
  w.frames(300)
  return w, id
end

function T.a_guest_back_from_the_title_with_the_same_newer_joint_save_keeps_it()
  local w = guest_at_the_title(4)
  assert(F.var(w.envA, VAR) == 6 and F.var(w.envB, VAR) == 6, "both keep what they saved")
  assert(w.a.must_reload and w.envA.reset and not w.b.must_reload, "the host went on after that save: its game goes back to it")
  w.envA.mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0)
  w.envA.mem.write8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE, 0)
  w.envA.mem.write32(A.gMain, A.CB1_Overworld | 1)
  w.envA.mem.write8(A.sLockFieldControls, 0)
  w.envA.mem.write32(A.gMain + 4, 0) -- the title screen
  w.envA.reset = nil
  w.frames(30)
  F.set_var(w.envA, VAR, 5) -- what its .sav holds
  w.envA.mem.write8(A.sGlobalScriptContextStatus, 2) -- no script runs
  w.envA.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  w.frames(300)
  assert(F.var(w.envA, VAR) == 5 and F.var(w.envB, VAR) == 6, "no checkpoint is loaded over them")
  assert(w.a:_synced() and w.b:_synced() and not w.a.must_reload and not w.b.must_reload and not w.a.cp_hold, "together again")
  assert(newest(w.a).n == 4 and newest(w.b).id == newest(w.a).id, "and a checkpoint of them is filed")
end

function T.a_guest_back_from_the_title_with_an_older_joint_save_loads_the_checkpoint()
  local w = guest_at_the_title(3)
  assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0, "both games are back at the checkpoint")
end

-- A restart asks for the same load twice (CONTINUE's and the partner's next hello): the second is not a failure
function T.the_load_already_on_its_way_is_not_refused_when_asked_again()
  local w = pair()
  local id = first_autosave(w)
  assert(w.a:_cp_begin_load(id, "x", true))
  local ok, why = w.a:_cp_begin_load(id, "x", true)
  assert(ok, why)
  assert(not w.a:_cp_begin_load("00000000-9", "x", true), "another load waits")
end

-- The partner restarted while this game is still on the screens of their trade: the load waits for the trade to end
-- instead of failing and telling the player the shared save could not be loaded
function T.a_held_load_waits_for_the_trade_screens()
  local w = pair()
  local id = first_autosave(w)
  local told = #w.envA.notices
  w.a.trade.s = { role = "I", sid = "x" }
  w.a.cp_hold, w.a.ingame = { id = id, label = "x" }, true
  w.a:_cp_tick()
  w.a:_cp_tick()
  assert(w.a.cp_hold and not (w.a.cp_load_out or w.a.cp_load_now), "held")
  assert(#w.envA.notices == told, "and not reported as a failed load: " .. tostring(w.envA.notices[told + 1]))
  w.a.trade.s = nil
  w.a:_cp_tick()
  assert(not w.a.cp_hold, "started once the trade is over")
end

-- A plain dropped connection (both games still running) loads nothing
function T.a_reconnect_with_both_games_running_loads_nothing()
  local w = pair()
  first_autosave(w)
  F.set_var(w.envA, VAR, 5)
  w.relay.drop(w.b.sock)
  w.b:disconnect()
  w.frames(Coop.RECONNECT_EVERY + 20)
  assert(w.a:_synced() and w.b:_synced(), "together again")
  assert(F.var(w.envA, VAR) == 5 and not w.a.cp_load_out and not w.b.cp_load_now, "nothing loaded")
end

-- A save by hand made after the last autosave is the newest one: a rejoin and a lost battle ("retry") go back to it, not past it. Once
-- an older one is loaded on purpose, that is the game that goes on.
function T.a_save_by_hand_newer_than_the_last_autosave_is_the_one_gone_back_to()
  local w = pair(3)
  first_autosave(w)
  local cp, p = w.a.cp, w.a.cp_pair
  local auto = newest(w.a).id
  assert(w.a:cp_save(1))
  w.frames(5)
  local slot = cp.idx.pairs[p].slots["1"].id
  assert(slot ~= auto and w.a.cp_both[slot], "both have the save by hand")
  local _, id = cp:common(w.b.cp:announce())
  assert(id == slot, "a rejoin goes back to " .. tostring(id) .. ", the save by hand is " .. slot)
  local went
  w.a._cp_begin_load = function(_, i) went = i; return true end
  w.a._cp_still = function() return true end
  w.a.wipe_due = true
  w.a:_wipe_tick(w.a:_rules())
  assert(went == slot, "a lost battle goes back to " .. tostring(went))
  w.a.cp_both[slot] = nil -- the partner does not have it: the autosave both have
  w.a.wipe_due = true
  w.a:_wipe_tick(w.a:_rules())
  assert(went == auto, "only one both have")
  w.a.cp_both[slot] = true
  cp:add_auto(p, { id = auto, t = cp:after(p), zone = "", n = 3, from = "auto" }) -- the older one loaded on purpose
  _, id = cp:common(w.b.cp:announce())
  assert(id == auto, "the game loaded goes on, not " .. tostring(id))
end

-- Which of them is the newest never depends on the clock of the device, which can be set back between two of them
function T.the_newest_save_is_told_without_the_clock()
  local real, shift = os.time, 0
  os.time = function(t) return t and real(t) or real() + shift end
  local ok, err = pcall(function()
    local function both_go(w, want, what)
      local _, id = w.a.cp:common(w.b.cp:announce())
      assert(id == want, what .. ": a rejoin goes to " .. tostring(id) .. ", not " .. want)
      local went
      local load, still = w.a._cp_begin_load, w.a._cp_still
      w.a._cp_begin_load = function(_, i) went = i; return true end
      w.a._cp_still = function() return true end
      w.a.wipe_due = true
      w.a:_wipe_tick(w.a:_rules())
      w.a._cp_begin_load, w.a._cp_still = load, still
      assert(went == want, what .. ": a lost battle goes to " .. tostring(went) .. ", not " .. want)
    end
    local function slot(w, k) return w.a.cp.idx.pairs[w.a.cp_pair].slots[tostring(k)].id end
    for _, back in ipairs({ 0, -3600 }) do
      shift = 0
      local w = pair(3)
      local auto = first_autosave(w)
      assert(w.a:cp_save(1)); w.frames(5)
      shift = back
      w.frames(30); assert(w.a:cp_load(auto)); w.frames(40)
      assert(newest(w.a).id == auto and newest(w.a).from, "the older one is loaded")
      both_go(w, auto, "an older one loaded on purpose, clock " .. back)
      w.a.cp:reload(); w.b.cp:reload() -- the app was closed
      both_go(w, auto, "the same after a restart, clock " .. back)
      shift = 2 * back
      assert(w.a:cp_save(2)); w.frames(5)
      both_go(w, slot(w, 2), "a slot saved after the load, clock " .. back)
      w.a.cp_both[slot(w, 2)] = nil
      local theirs = w.b.cp:announce()
      for i = #theirs[w.a.cp_pair], 1, -1 do if theirs[w.a.cp_pair][i] == slot(w, 2) then table.remove(theirs[w.a.cp_pair], i) end end
      local _, id = w.a.cp:common(theirs)
      assert(id == auto, "a slot only this game has does not count")
    end
  end)
  os.time = real
  assert(ok, err)
end

-- Manual slots: a save of both, then a load of both after joint save 3, with the game as it was kept in the history
function T.a_slot_saves_and_loads_both_and_keeps_the_autosave()
  local w = pair(3)
  first_autosave(w)
  assert(w.a:cp_save(1))
  w.frames(5)
  local sa, sb = w.a.cp.idx.pairs[w.a.cp_pair].slots["1"], w.b.cp.idx.pairs[w.b.cp_pair].slots["1"]
  assert(sa and sb and sa.id == sb.id and sa.n == 3, "slot 1 in both")
  F.set_var(w.envA, VAR, 9); F.set_var(w.envB, VAR, 9)
  w.frames(30)
  -- B asks; A decides
  assert(w.b:cp_load(sa.id))
  w.frames(3)
  assert(w.a.cp_req and w.a.cp_req.id == sa.id and w.b.cp_mine, "a request on the host's Saves screen")
  assert(w.a:saves_view().req.label == "slot:1", "the app gets the label's key and says it in its own language")
  assert(w.a:cp_answer(true))
  w.frames(15)
  assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0, "both loaded slot 1")
  for _, c in ipairs({ w.a, w.b }) do
    local auto = c.cp.idx.pairs[c.cp_pair].auto
    assert(auto[1].id == sa.id and auto[1].from == "slot:1", "the autosave goes on from the slot")
    assert(auto[2].pre and c.cp:has(auto[2].id), "the game before the load is in the history")
  end
  assert(w.a.cp.idx.pairs[w.a.cp_pair].auto[2].id == w.b.cp.idx.pairs[w.b.cp_pair].auto[2].id)
  w.frames(30)
  assert(not w.a.must_reload and not w.b.must_reload and not w.envA.reset and not w.envB.reset, "joint save 3 stays")
  assert(w.a:_synced() and w.b:_synced() and w.a:_n() == 3 and w.b:_n() == 3)
  -- the pre-load game loads back too
  local pre = w.a.cp.idx.pairs[w.a.cp_pair].auto[2].id
  assert(w.a:cp_load(pre))
  w.frames(30)
  assert(F.var(w.envA, VAR) == 9 and F.var(w.envB, VAR) == 9, "back to the game before the load")
  -- a refusal
  assert(w.b:cp_load(sa.id))
  w.frames(3)
  w.a:cp_answer(false)
  w.frames(3)
  assert(not w.b.cp_mine and F.var(w.envB, VAR) == 9, "refused: nothing loaded")
end

-- Both apps close and open again, and both games come back from their own battery save (joint save n)
---@param pick string? the save the host picked on the app's screen before entering: it loads over the title screen
local function restart_from_the_battery_save(w, n, pick)
  w.relay.drop(w.a.sock); w.relay.drop(w.b.sock)
  local envA, envB = F.rom_env(), F.rom_env()
  for i, env in ipairs({ envA, envB }) do
    env.socket, env.tr_auto = w.relay.socket, true
    with_states(env, (i == 1 and w.envA or w.envB).fs)
    if not pick then
      F.game_boot(env, 0, 9, i == 1 and 10 or 12, 10, 1, i - 1)
      env.mem.write8(A.sGlobalScriptContextStatus, 2)
      F.set_var(env, Coop.SAVE_VAR, n)
      F.set_var(env, VAR, 9) -- the story of the battery save
    end
  end
  w.envA, w.envB, w.a, w.b = envA, envB, Coop.new(envA), Coop.new(envB)
  w.a:checkpoints("cp/", { fs = envA.fs })
  w.b:checkpoints("cp/", { fs = envB.fs })
  if pick then w.a:cp_prefer_id(pick) end
  assert(w.a:host("127.0.0.1"))
  w.frames(1)
  assert(w.b:join(w.a.room, "127.0.0.1"))
  w.frames(pick and 90 or 40)
end

-- Slot 1 at joint save 3, then joint save 5; slot 1 is loaded on purpose
local function gone_back_to_slot_1()
  local w = pair(3)
  first_autosave(w)
  assert(w.a:cp_save(1))
  w.frames(5)
  for _, env in ipairs({ w.envA, w.envB }) do F.set_var(env, Coop.SAVE_VAR, 5); F.set_var(env, VAR, 9) end
  w.frames(30)
  assert(w.a:cp_load(w.a.cp.idx.pairs[w.a.cp_pair].slots["1"].id))
  w.frames(30)
  assert(w.a:_n() == 3 and w.b:_n() == 3 and F.var(w.envA, VAR) == 0, "both are in slot 1's game")
  return w
end

-- A joint save after the load: the battery save is the game played now, and a crash before its checkpoint keeps it as ever
function T.a_joint_save_after_loading_an_older_one_counts_again()
  local w = gone_back_to_slot_1()
  for _, c in ipairs({ w.a, w.b }) do c:_set_n(4); c:_saved(4) end
  assert(not w.a.cp.idx.pairs[w.a.cp_pair].back and not w.b.cp.idx.pairs[w.b.cp_pair].back)
  restart_from_the_battery_save(w, 5) -- a second joint save, its checkpoint never filed
  assert(F.var(w.envA, VAR) == 9 and w.a:_n() == 5 and w.b:_n() == 5, "the save both hold is kept")
end

-- The pair loads an older save on purpose and closes with no in-game save since: the battery save is still the game they left. Continue
-- goes on from what they loaded, and does not take that file for a newer save of theirs.
function T.an_older_save_loaded_on_purpose_is_still_the_game_after_a_restart()
  local w = gone_back_to_slot_1()
  restart_from_the_battery_save(w, 5)
  assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0 and w.a:_n() == 3 and w.b:_n() == 3, "both go on from the loaded save")
end

-- The same with the older save picked before entering: it is loaded over a game whose number is not in memory yet
function T.an_older_save_picked_before_entering_is_still_the_game_after_a_restart()
  local w = pair(3)
  first_autosave(w)
  assert(w.a:cp_save(1))
  w.frames(5)
  local slot = w.a.cp.idx.pairs[w.a.cp_pair].slots["1"].id
  for _, c in ipairs({ w.a, w.b }) do c:_set_n(5); c:_saved(5) end
  restart_from_the_battery_save(w, 5, slot)
  assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0 and w.a:_n() == 3 and w.b:_n() == 3, "both are in slot 1's game")
  restart_from_the_battery_save(w, 5)
  assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0 and w.a:_n() == 3 and w.b:_n() == 3, "both go on from the loaded save")
end

-- The guest sits at its title while the host is in, with a joint save that has no checkpoint: the two games may be of different
-- moments, and the shared save they will load is held. No checkpoint is taken of the pair until that is settled.
function T.no_checkpoint_is_taken_while_a_load_is_held_for_the_guests_continue()
  local w = pair(3)
  local id = first_autosave(w)
  w.b:leave(); w.frames(5)
  F.set_var(w.envA, Coop.SAVE_VAR, 5); F.set_var(w.envA, VAR, 8)
  w.a.cp_last = w.a.frame - 10 ^ 7 -- alone for longer than the time between two checkpoints
  local env = F.rom_env()
  env.socket, env.tr_auto = w.relay.socket, true
  with_states(env, w.envB.fs)
  w.b, w.envB = Coop.new(env), env
  w.b:checkpoints("cp/", { fs = env.fs })
  assert(w.b:join(w.a.room, "127.0.0.1"))
  w.frames(300)
  assert(w.a.cp_hold and w.a.cp_hold.id == id, "the shared save waits for the guest's CONTINUE")
  F.game_boot(env, 0, 9, 12, 10, 1, 1)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  F.set_var(env, Coop.SAVE_VAR, 3); F.set_var(env, VAR, 1)
  w.frames(600)
  assert(F.var(w.envA, VAR) == F.var(w.envB, VAR), "both are in the shared save")
  for _, e in ipairs(w.a.cp.idx.pairs[w.a.cp_pair].auto) do
    if w.b.cp:has(e.id) then assert(var_in(w.a, w.envA, e.id) == var_in(w.b, w.envB, e.id), "one moment in both: " .. e.id) end
  end
end

function T.a_busy_guest_refuses_and_nothing_loads()
  local w = pair()
  local id = first_autosave(w)
  F.set_var(w.envA, VAR, 4)
  w.b._cp_can_load = function() return false, "busy" end -- B is in the middle of a battle or a trade with A
  assert(w.a:cp_load(id))
  w.frames(10)
  assert(F.var(w.envA, VAR) == 4 and not w.a.cp_expect and not w.a.cp_load_out, "A did not load either")
end

function T.alone_save_now()
  local function count(env, key)
    local text, n = require("lib.strings").get(key), 0
    for _, t in ipairs(env.notices) do if t == text then n = n + 1 end end
    return n
  end
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  with_states(env, memfs())
  local c = Coop.new(env)
  c:checkpoints("cp/", { solo = true, fs = env.fs })
  c:install()
  c:on_frame(); F.stub_frame(env)
  assert(c:saves_view().can_solo == true, "the Saves screen offers Save now alone")
  -- a game that is not free at the press waits for the next free frame; the player is told only when none comes in time
  env.mem.write8(A.sGlobalScriptContextStatus, 1) -- a script is running (a door, a trigger, a text): not this frame
  assert(c:cp_save_solo() == true and not c.cp:has("solo-1"), "taken in, nothing written yet")
  assert(c:saves_view().busy == true, "the Saves screen shows it waiting")
  for _ = 1, 30 do c:on_frame(); F.stub_frame(env) end
  assert(not c.cp:has("solo-1") and count(env, "note.cp_no_save") == 0, "still waiting, nobody told")
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  c:on_frame(); F.stub_frame(env)
  assert(c.cp:has("solo-1") and not c.cp_solo_want and c:saves_view().busy == nil, "saved on the first free frame")
  assert(count(env, "note.cp_no_save") == 0, "and never refused")
  local t1 = c.cp.idx.hand[1].t
  assert(c.cp.idx.hand[1].id == "solo-1" and t1 > 0, "filed as the hand save")
  assert(c:cp_save_solo() == true and c.cp:has("solo-2") and c.cp.idx.hand[1].id == "solo-2", "free: saved at once, the newest")
  env.mem.write8(A.sGlobalScriptContextStatus, 1)
  assert(c:cp_save_solo() == true and c:cp_save_solo() == true, "a second press while one waits is the same wait")
  for _ = 1, Coop.CP_SOLO_WAIT + 2 do c:on_frame(); F.stub_frame(env) end
  assert(not c.cp_solo_want and count(env, "note.cp_no_save") == 1 and c.cp:has("solo-2") and not c.cp:has("solo-3"),
    "never free in the wait: told once, nothing written")
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  c:on_frame(); F.stub_frame(env)
  assert(not c.cp:has("solo-3"), "the given-up press is not taken later")
  assert(c:cp_load("solo-2"), "and it loads again")
  local joint = Coop.new(F.rom_env())
  joint:checkpoints("cp/", { fs = env.fs })
  assert(joint:cp_save_solo() == false, "a joint game has no Save now alone")
  assert(joint:saves_view().can_solo == nil, "and its Saves screen does not offer it")
end

-- The script a smashed rock leaves behind after its wild battle, and the waits that must still count as a script
local OP_END, OP_WAITSTATE, OP_RELEASEALL = 0x02, 0x27, 0x6B
local ROCK_TAIL = 0x08F20000 -- where the fake ROM holds `waitstate; releaseall; end` (and a wait with more script after it)

local function waiting_at(env, at, code)
  for i, b in ipairs(code) do env.mem.write8(at + i - 1, b) end
  env.mem.write8(A.sGlobalScriptContext + 1, 1) -- bytecode
  env.mem.write32(A.sGlobalScriptContext + 8, at + 1) -- past the waitstate
  env.mem.write8(A.sGlobalScriptContextStatus, 1)
end

local function alone()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  with_states(env, memfs())
  local c = Coop.new(env)
  c:checkpoints("cp/", { solo = true, fs = env.fs })
  c:install()
  c:on_frame(); F.stub_frame(env)
  return env, c
end

function T.save_now_after_a_smashed_rock_whose_script_was_left_waiting()
  local env, c = alone()
  waiting_at(env, ROCK_TAIL, { OP_WAITSTATE, OP_RELEASEALL, OP_END })
  env.mem.write8(A.sLockFieldControls, 0) -- back from the battle: the player walks
  c:on_frame(); F.stub_frame(env)
  assert(env.mem.read8(A.sGlobalScriptContextStatus) == 2, "nothing left of it: closed")
  assert(c:cp_save_solo() == true and c.cp:has("solo-1") and not c.cp_solo_want, "Save now saves on the spot")
end

function T.a_script_that_really_waits_still_counts_as_a_script()
  local tail = { OP_WAITSTATE, OP_RELEASEALL, OP_END }
  for _, case in ipairs({
    { "controls locked (a box, a movement, the battle about to start)", tail, lock = 1 },
    { "controls free but more script to come (a braille wait)", { OP_WAITSTATE, 0x21, 0x0D, 0x80 }, lock = 0 },
    { "not in the overworld (a menu over it)", tail, lock = 0, cb2 = 0x08000001 },
  }) do
    local env, c = alone()
    waiting_at(env, ROCK_TAIL, case[2])
    env.mem.write8(A.sLockFieldControls, case.lock)
    if case.cb2 then env.mem.write32(A.gMain + 4, case.cb2) end
    for _ = 1, 3 do c:on_frame(); F.stub_frame(env) end
    assert(env.mem.read8(A.sGlobalScriptContextStatus) == 1, case[1] .. ": left alone")
    assert(c:cp_save_solo() == true and not c.cp:has("solo-1"), case[1] .. ": Save now waits")
  end
end

-- follow-up: "Play alone" with a relay that cannot be reached (the portal never calls host()): the stub is installed all the same,
-- so Save now saves at once instead of waiting its 10 s and being refused
function T.alone_without_a_relay_installs_the_stub_and_saves()
  local function told(env)
    local text, n = require("lib.strings").get("note.cp_no_save"), 0
    for _, t in ipairs(env.notices) do if t == text then n = n + 1 end end
    return n
  end
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  with_states(env, memfs())
  local c = Coop.new(env)
  c:checkpoints("cp/", { solo = true, fs = env.fs }) -- no host(), no join(), no install(): nothing connected
  assert(c.sock == nil and not c.in_room, "no relay, no room")
  for _ = 1, 130 do c:on_frame(); F.stub_frame(env) end -- the tick installs it by itself (a retry every second)
  assert(require("lib.loader").installed(env), "the stub is in without a relay")
  env.mem.write8(A.sGlobalScriptContextStatus, 2) -- the game is free (a script context idle)
  assert(c:cp_save_solo() == true and c.cp:has("solo-1") and not c.cp_solo_want, "Save now saves on the spot")
  assert(told(env) == 0, "and nobody is told it was refused")
  -- a joint game that never connects does not get the stub by itself
  local env2 = F.rom_env()
  F.game_boot(env2, 0, 9, 10, 10, 1, 0)
  with_states(env2, memfs())
  local j = Coop.new(env2)
  j:checkpoints("cp/", { fs = env2.fs })
  for _ = 1, 130 do j:on_frame(); F.stub_frame(env2) end
  assert(not require("lib.loader").installed(env2), "together, the stub waits for the room")
end

function T.alone_a_rolling_autosave_of_its_own()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  with_states(env, memfs())
  local c = Coop.new(env)
  c:checkpoints("cp/", { solo = true, fs = env.fs })
  c:install()
  for _ = 1, Coop.CP_TIMER + 5 do c:on_frame(); F.stub_frame(env) end
  local s = c.cp.idx.solo[1]
  assert(s and s.id == "solo-1" and c.cp:has("solo-1"), "one solo autosave")
  F.set_var(env, VAR, 3)
  assert(c:cp_load("solo-1"))
  c:on_frame()
  assert(F.var(env, VAR) == 0 and env.mem.read32(A.gMain) == require("lib.loader").entry(), "loaded, the patch on")
  assert(not c:cp_load("0000abcd-1"), "a pair's save does not load alone")
  assert(c.box:u32("MAGIC") == mailbox.MAGIC)
end

-- ---- checkpoints of another build (lib/build.lua) -------------------------------------------------------------------

-- the state copies of the fake: a snapshot is one more of them, kept out of the files
local function with_snapshots(env)
  env.state_snapshot = function()
    local snap = {}
    for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then snap[a] = v end end
    return snap
  end
  env.state_restore = function(snap)
    for a in pairs(env.mem.bytes) do if a < 0x08000000 then env.mem.bytes[a] = nil end end
    for a, v in pairs(snap) do env.mem.bytes[a] = v end
    return true
  end
end

local function count(env, key)
  local text, n = require("lib.strings").get(key), 0
  for _, t in ipairs(env.notices) do if t == text then n = n + 1 end end
  return n
end

-- B's app closes and opens again (same files) and rejoins A; edit(fs_entries) changes both indexes first
local function rejoin(w, edit)
  w.relay.drop(w.b.sock)
  w.b.sock = nil
  w.frames(5)
  for _, c in ipairs({ w.a, w.b }) do
    if edit then
      for _, e in ipairs(c.cp.idx.pairs[c.cp_pair].auto) do edit(e, c) end
      c.cp:flush()
    end
  end
  local envB2 = F.rom_env()
  envB2.socket, envB2.tr_auto = w.relay.socket, true
  with_states(envB2, w.envB.fs)
  with_snapshots(envB2)
  local b2 = Coop.new(envB2)
  b2:checkpoints("cp/", { fs = envB2.fs })
  assert(b2:join(w.a.room, "127.0.0.1"))
  w.b, w.envB = b2, envB2
  w.frames(30)
end

local function another_build_pair()
  local w = pair()
  with_snapshots(w.envA); with_snapshots(w.envB)
  local id = first_autosave(w)
  F.set_var(w.envA, VAR, 5); F.set_var(w.envB, VAR, 7)
  w.frames(5)
  return w, id
end

function T.a_checkpoint_of_a_build_before_bt1_migrates_and_loads()
  local w, id = another_build_pair()
  assert(newest(w.a).fp and newest(w.a).fp.s, "a checkpoint records the build")
  rejoin(w, function(e) e.fp = nil end)
  assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0, "both games are back at the checkpoint")
  assert(newest(w.a).id == id and newest(w.a).fp == nil and newest(w.b).fp == nil, "the entry keeps the build that took it")
  assert(count(w.envA, "note.cp_old_refused") == 0 and count(w.envB, "note.cp_old_refused") == 0)
  w.frames(20)
  assert(w.a:_synced() and w.b:_synced(), "together again")
end

function T.a_checkpoint_of_another_mailbox_layout_is_refused_once_in_both()
  local w, id = another_build_pair()
  rejoin(w, function(e) e.fp.m = "00000000" end)
  -- B's app opened at the title: it goes on from its battery save (CONTINUE)
  assert(F.var(w.envA, VAR) == 5 and not w.b.ingame, "nothing loaded: A plays on, B is at the title")
  assert(count(w.envA, "note.cp_old_refused") == 1 and count(w.envB, "note.cp_old_refused") == 1, "both are told once")
  assert(newest(w.a).x and newest(w.b).x and not w.a.cp_both[id] and not w.b.cp_both[id], "refused in both")
  assert(not w.a.cp_expect and not w.b.cp_expect and not w.a.cp_load_out, "no load under way")
  rejoin(w) -- and again: it is never offered twice
  assert(F.var(w.envA, VAR) == 5 and not w.b.ingame, "still nothing loaded")
  assert(count(w.envA, "note.cp_old_refused") == 1 and count(w.envB, "note.cp_old_refused") == 0, "no second notice")
  assert(w.a.cp_due ~= nil or newest(w.a).id ~= id, "a checkpoint of this build is due")
end

function T.a_migrated_checkpoint_that_gives_a_broken_game_is_refused_and_the_game_comes_back()
  local w, id = another_build_pair()
  -- A's state of it was taken mid-script (the old build's): the game it gives is not sound
  local snap = w.envA.fs.files[w.a.cp:path(id)]
  snap[A.sGlobalScriptContextStatus] = 0
  rejoin(w, function(e) e.fp = nil end)
  assert(F.var(w.envA, VAR) == 5 and not w.b.ingame, "the games as they were (A's own came back after its try)")
  assert(count(w.envA, "note.cp_old_refused") == 1 and count(w.envB, "note.cp_old_refused") == 1, "both are told")
  assert(newest(w.a).x and newest(w.b).x, "refused in both")
end

function T.the_guest_refuses_a_checkpoint_its_own_state_cannot_give()
  local w, id = another_build_pair()
  local snap = w.envB.fs.files[w.b.cp:path(id)]
  snap[A.sLockFieldControls] = 1
  rejoin(w, function(e) e.fp = nil end)
  assert(F.var(w.envA, VAR) == 5 and not w.b.ingame, "neither game loaded")
  assert(count(w.envA, "note.cp_old_refused") == 1 and count(w.envB, "note.cp_old_refused") == 1, "both are told")
  assert(newest(w.a).x and newest(w.b).x, "refused in both")
end

function T.refusing_one_closes_the_older_checkpoints_of_that_build_too()
  local w = pair()
  with_snapshots(w.envA); with_snapshots(w.envB)
  local first = first_autosave(w)
  w.frames(Coop.CP_TIMER + Coop.CP_RETRY + 5)
  local second = newest(w.a).id
  assert(second ~= first, "two checkpoints")
  rejoin(w, function(e) e.fp.v = 99 end)
  for _, c in ipairs({ w.a, w.b }) do
    for _, e in ipairs(c.cp.idx.pairs[c.cp_pair].auto) do
      if e.id == first or e.id == second then assert(e.x, e.id .. " refused") end
    end
  end
  assert(count(w.envA, "note.cp_old_refused") == 1, "one notice")
end

function T.partners_on_another_build_are_told_and_share_no_checkpoint()
  local w = pair()
  require("lib.build").set_info({ build = 41 })
  first_autosave(w)
  w.b.build_key = "0.0.0.0" -- B updated, A did not
  w.relay.drop(w.b.sock)
  w.b:disconnect()
  w.frames(Coop.RECONNECT_EVERY + 20)
  assert(w.a.peer_bad == "build" and w.b.peer_bad == "build", "both know")
  assert(count(w.envA, "note.peer_build") == 1 and count(w.envB, "note.peer_build") == 1, "both are told once")
  assert(w.a:_synced() and w.b:_synced(), "they play on together")
  assert(w.a.peer_bn == 41 and w.a:saves_view().pb == w.a.peer_bn, "the status line carries the partner's build number (BT5b)")
  require("lib.build").set_info({})
  local n = #w.a.cp.idx.pairs[w.a.cp_pair].auto
  assert(not w.a:cp_save(1) and not w.b:cp_load(newest(w.b).id), "no save or load across builds")
  w.frames(Coop.CP_TIMER + Coop.CP_RETRY + 5)
  assert(#w.a.cp.idx.pairs[w.a.cp_pair].auto == n and not w.a.cp_out, "no autosave across builds")
  w.b.build_key = nil -- both updated
  w.relay.drop(w.b.sock)
  w.b:disconnect()
  w.frames(Coop.RECONNECT_EVERY + 20)
  assert(w.a.peer_bad == nil and w.b.peer_bad == nil, "the same build again")
end

function T.partners_on_another_rom_are_told_and_take_nothing_of_each_other()
  local w = pair()
  w.b.rom_crc = "00000000" -- another dump
  w.relay.drop(w.b.sock)
  w.b:disconnect()
  w.frames(Coop.RECONNECT_EVERY + 20)
  assert(w.a.peer_bad == "rom" and w.b.peer_bad == "rom", "both know")
  assert(count(w.envA, "note.peer_rom") == 1 and count(w.envB, "note.peer_rom") == 1, "both are told once")
  F.place_player(w.envB, 0, 9, 20, 10, 1)
  w.frames(30)
  assert(w.a.remote == nil and w.a.peer_hi == nil and w.b.remote == nil, "neither takes the other's game")
end

-- two modified copies the app accepted, but not the same one: each is told that both need the same file
function T.partners_on_two_different_modified_files_are_told_to_use_the_same_one()
  local romselect = require("lib.romselect")
  local old = romselect.modified
  local ok, err = pcall(function()
    local w = pair()
    romselect.modified = true
    w.b.rom_crc = "00000000"
    w.relay.drop(w.b.sock)
    w.b:disconnect()
    w.frames(Coop.RECONNECT_EVERY + 20)
    assert(w.a.peer_bad == "rom" and w.b.peer_bad == "rom", "both know")
    assert(count(w.envA, "note.peer_rom_file") == 1 and count(w.envB, "note.peer_rom_file") == 1, "both are told once")
    assert(count(w.envA, "note.peer_rom") == 0, "and only that")
  end)
  romselect.modified = old
  assert(ok, err)
end

-- a file is flushed before it is closed, and renamed only after the write said it was whole
function T.a_file_is_flushed_before_it_is_renamed_and_never_renamed_when_the_write_failed()
  local events, real_open, real_rename, real_remove = {}, io.open, os.rename, os.remove
  local function proxy(f, path)
    return setmetatable({}, { __index = function(_, k)
      return function(_, ...)
        events[#events + 1] = k .. ":" .. path:match("[^/]*$")
        return f[k](f, ...)
      end
    end })
  end
  io.open = function(path, mode) local f, err = real_open(path, mode); if not f then return f, err end return proxy(f, path) end
  os.rename = function(a, b) events[#events + 1] = "rename:" .. a:match("[^/]*$"); return real_rename(a, b) end
  local root = os.tmpname()
  os.remove(root)
  root = root .. "_cp/"
  local ok, err = pcall(function()
    -- portable like romselect_test.lua: cmd.exe has no "mkdir -p" and no single quotes (the path is quoted and its separators turned for the shell)
    local sep = package.config:sub(1, 1)
    local dir = '"' .. root:gsub("/", sep) .. '"'
    assert(os.execute((sep == "\\" and "mkdir " or "mkdir -p ") .. dir .. (sep == "\\" and " >nul 2>&1" or " 2>/dev/null")), "a folder")
    local store = checkpoint.open(root)
    assert(store:flush(), "the index is written")
    local at = {}
    for i, e in ipairs(events) do if not at[e:match("^(%a+)")] then at[e:match("^(%a+)")] = i end end
    assert(at.write and at.flush and at.close and at.rename, "all four steps happened: " .. table.concat(events, " "))
    local last_close
    for i, e in ipairs(events) do if e == "close:index.json.tmp" then last_close = i end end
    assert(at.write < at.flush and at.flush < last_close and last_close < at.rename, "write, flush, close, then rename: " .. table.concat(events, " "))
  end)
  io.open, os.rename = real_open, real_rename
  os.execute("rm -rf '" .. root .. "'")
  assert(ok, err)

  -- a write that fails: the index keeps its old file and the tmp is not renamed over it
  local fs = memfs()
  fs.files["cp/index.json"] = "{}"
  local renames = 0
  local rename = fs.rename
  fs.rename = function(a, b) renames = renames + 1; return rename(a, b) end
  fs.write = function() return false end
  local store = checkpoint.open("cp/", fs)
  assert(store:flush() == false and renames == 0 and fs.files["cp/index.json"] == "{}", "a failed write renames nothing")
end

function T.the_index_keeps_a_key_and_old_english_labels_still_read()
  local romselect = require("lib.romselect")
  local saved = romselect.current
  local ok, err = pcall(function()
    romselect.current = { lang = "en" }
    local en_slot, en_auto = Coop.label_text("slot:2"), Coop.label_text("auto:1700000000")
    assert(Coop.label_is_key("slot:2") and Coop.label_is_key("auto:17") and Coop.label_is_key("own") and not Coop.label_is_key("slot 2"))
    -- an old index (or an older partner) holds the English words: they read as the same thing
    assert(Coop.label_text("slot 2") == en_slot, "legacy slot label")
    assert(Coop.label_text("your own autosave") == Coop.label_text("own"), "legacy own label")
    assert(Coop.label_text("a save") == Coop.label_text("some"), "legacy unknown label")
    assert(Coop.label_text("something else") == "something else", "other text is shown as it is")
    -- the key is localized at display time
    romselect.current = { lang = "es" }
    local es_slot = Coop.label_text("slot:2")
    assert(es_slot ~= en_slot and Coop.label_text("slot 2") == es_slot, "the same key reads in the dump's language")
    assert(Coop.label_text("auto:1700000000") ~= en_auto)
  end)
  romselect.current = saved
  assert(ok, err)
end

-- The portal hands the host the game pair id at the start: a guest with nothing to share joins on it (no random pair at the first hello).
function T.portal_pair_kept()
  local w = pair(0, { pair = "0a1b2c3d" })
  assert(w.a:_synced() and w.b:_synced())
  assert(w.a.cp_pair == "0a1b2c3d" and w.b.cp_pair == "0a1b2c3d", "both games take the portal pair")
  local bad = pair(0, { pair = "not-hex!" })
  assert(bad.a.cp_pair ~= nil and bad.a.cp_pair ~= "not-hex!", "a bad value is ignored")
end

-- A full disk: the player of that device is told once, the partner is not blamed, the last save stays, and saving works again after
function T.full_disk_is_told_once_and_keeps_the_last_save()
  local w = pair(3)
  w.frames(5)
  assert(w.a:cp_save(1) == true)
  w.frames(10)
  local before = w.a.cp.idx.pairs[w.a.cp_pair].slots["1"].id
  local good = w.envA.state_save
  w.envA.state_save = function() return false end
  for _ = 1, 2 do w.a:cp_save(1); w.frames(10) end
  assert(count(w.envA, "note.cp_unwritten") == 1 and count(w.envB, "note.cp_unwritten") == 0, "told once, on the full device only")
  assert(count(w.envA, "note.cp_peer_busy") == 0, "the partner is not blamed")
  assert(w.a.cp.idx.pairs[w.a.cp_pair].slots["1"].id == before and w.a.cp:has(before) and w.b.cp:has(before), "the last save stays")
  w.envA.state_save = good
  w.a:cp_save(1); w.frames(10)
  local now = w.a.cp.idx.pairs[w.a.cp_pair].slots["1"].id
  assert(now ~= before and w.b.cp:has(now), "saves again")
end

-- The partner took its state and this game moved on while waiting (a menu, the help screen): the partner is not blamed
function T.a_save_this_game_missed_does_not_blame_the_partner()
  local w = pair(3)
  w.frames(5)
  w.a:cp_save(1)
  local n = 0
  while not w.a.cp_out and n < 30 do w.frames(1); n = n + 1 end
  assert(w.a.cp_out, "the partner has been asked")
  w.a._cp_still = function() return false end
  w.frames(10)
  assert(count(w.envA, "note.cp_no_save") == 1 and count(w.envA, "note.cp_peer_busy") == 0, "told that it was not possible, nobody blamed")
end

-- The index cannot be written: the state files the one on the disk names are not deleted
function T.unwritten_index_deletes_no_state()
  local fs = memfs()
  local s = checkpoint.open("cp/", fs)
  fs.files["cp/solo-1.ss"], fs.files["cp/solo-2.ss"] = "one", "two"
  assert(s:set_solo({ id = "solo-1", t = 1 }))
  local write = fs.write
  fs.write = function() return false end
  assert(not s:set_solo({ id = "solo-2", t = 2 }) and s:has("solo-1"), "the old state stays")
  fs.write = write
  assert(checkpoint.open("cp/", fs).idx.solo[1].id == "solo-1", "a restart finds the old one")
end

-- A load picked from the oldest autosave: the "before a load" save that goes into the history first must not push that very
-- save (and its file) out of it in either game
function T.loading_the_oldest_autosave_keeps_it()
  local w = pair()
  local oldest = first_autosave(w)
  for _ = 1, checkpoint.AUTO_KEEP - 1 do
    w.a:_cp_due("timer")
    w.frames(Coop.CP_RETRY + 10)
  end
  local auto = w.a.cp.idx.pairs[w.a.cp_pair].auto
  assert(#auto == checkpoint.AUTO_KEEP and auto[#auto].id == oldest, "three autosaves, the first one last")
  assert(w.a:cp_load(oldest))
  w.frames(20)
  assert(newest(w.a).id == oldest and newest(w.b).id == oldest, "both games loaded the save picked")
  assert(w.a.cp:has(oldest) and w.b.cp:has(oldest), "its file is still in both")
end

-- The guest asks for a load and the host's app restarts before answering: the request is gone with it, and the guest can
-- ask again once it has said hello to the new one
function T.a_request_the_host_lost_can_be_asked_again()
  local w = pair()
  local id = first_autosave(w)
  assert(w.b:cp_load(id))
  w.frames(5)
  assert(w.a.cp_req and w.b:saves_view().mine == id, "asked")
  w.a.cp_req = nil -- the host's new app knows nothing of it
  w.b:_hello() -- as on any new link with the host
  w.frames(5)
  assert(w.b:saves_view().mine == nil and w.b:cp_load(id), "asked again")
end

-- The pair's counters are not rolled back by a load: what the loaded game holds was counted when it happened, so neither a
-- member it was saved with fainted nor the steps of a newer save picked after an older one count again
function T.a_load_counts_nothing_again()
  local syms = require("data.symbols")
  local A, K = syms.addr, syms.const
  local w = pair()
  first_autosave(w) -- the pair's id
  local env = w.envA
  F.set_flag(env, K.FLAG_SYS_POKEMON_GET)
  env.mem.write8(A.gPlayerPartyCount, 2)
  for i = 1, 2 do
    local at = A.gPlayerParty + (i - 1) * 100
    env.mem.write32(at, 6 + i); env.mem.write8(at + 19, 2); env.mem.write16(at + 86, 30); env.mem.write16(at + 88, 40)
  end
  w.frames(40) -- the baselines
  local function slot(k)
    assert(w.a:cp_save(k))
    w.frames(60)
    return w.a.cp.idx.pairs[w.a.cp_pair].slots[tostring(k)].id
  end
  local early = slot(1)
  env.mem.write16(A.gPlayerParty + 86, 0)
  require("lib.save").new(env.mem):add_stat(Coop.STAT_STEPS, 25)
  w.frames(40)
  local later = slot(2) -- with the fainted member and the 25 steps
  local rec = w.a:_x_rec()
  assert(rec.steps == 25 and rec.faints == 1, ("counted: %d %d"):format(rec.steps, rec.faints))
  assert(w.a:cp_load(early))
  w.frames(60)
  assert(w.a:cp_load(later))
  w.frames(60)
  rec = w.a:_x_rec()
  assert(rec.steps == 25 and rec.faints == 1, ("counted again: steps %d, faints %d"):format(rec.steps, rec.faints))
end

local function two_autos(fs)
  local s = checkpoint.open("cp/", fs)
  for i = 1, 2 do
    local id = s:next_id("0000abcd")
    fs.files[s:path(id)] = "state"
    s:add_auto("0000abcd", { id = id, t = i })
  end
  s:set_slot("0000abcd", 2, { id = "0000abcd-1", t = 3 })
  return s
end

function T.a_truncated_index_falls_back_to_the_previous_copy()
  local fs = memfs()
  two_autos(fs)
  local cut = fs.files["cp/index.json"]:sub(1, 30)
  fs.files["cp/index.json"] = cut
  local s = checkpoint.open("cp/", fs)
  local d = s.idx.pairs["0000abcd"]
  assert(d and #d.auto == 2 and s.damaged, "the previous copy is read")
  assert(fs.files["cp/index.json.bad"] == cut, "the unreadable one is kept")
  s:add_auto("0000abcd", { id = "0000abcd-2", t = 4 })
  assert(fs.files["cp/index.json.bad"] == cut and checkpoint.open("cp/", fs).idx.pairs["0000abcd"], "and survives the next write")
end

function T.with_no_copy_left_the_index_is_rebuilt_from_the_state_files()
  local fs = memfs()
  two_autos(fs)
  fs.files["cp/index.json"], fs.files["cp/index.json.bak"] = "", nil
  fs.files["cp/solo-7.ss"] = "state"
  local s = checkpoint.open("cp/", fs, "0000abcd") -- the pair id the portal made
  assert(s.damaged and #s:ids("0000abcd") == 2 and s.idx.solo[1].id == "solo-7", "found again")
  assert(s:next_id("0000abcd") == "0000abcd-3", "no number is used twice")
  assert(require("lib.build").classify(s.idx.pairs["0000abcd"].auto[1].fp) == "migrate", "loaded only if it gives a sound game")
end

function T.a_cut_that_leaves_only_the_tmp_survives_a_failed_write()
  local fs = memfs()
  two_autos(fs)
  fs.files["cp/index.json.tmp"], fs.files["cp/index.json"], fs.files["cp/index.json.bak"] = fs.files["cp/index.json"], nil, nil
  local s = checkpoint.open("cp/", fs)
  fs.write = function(p) fs.files[p] = ""; return false end -- a full disk
  s:add_auto("0000abcd", { id = "0000abcd-2", t = 4 })
  assert(#checkpoint.open("cp/", fs).idx.pairs["0000abcd"].auto == 2, "the only copy is still there")
end

function T.every_cut_of_a_write_leaves_the_saves()
  for cut = 1, 3 do
    local fs = memfs()
    local s = two_autos(fs)
    local steps, write, rename = 0, fs.write, fs.rename
    local function alive() steps = steps + 1; return steps < cut end
    fs.write = function(p, d) if alive() then return write(p, d) end fs.files[p] = d:sub(1, 10); return false end
    fs.rename = function(a, b) if alive() then return rename(a, b) end return false end
    s:set_slot("0000abcd", 1, { id = "0000abcd-2", t = 5 })
    fs.write, fs.rename = write, rename
    local d = checkpoint.open("cp/", fs).idx.pairs["0000abcd"]
    assert(d and #d.auto == 2 and d.slots["2"], "cut " .. cut)
  end
end

function T.a_damaged_list_is_told_to_the_player()
  local w = pair()
  first_autosave(w)
  w.envA.fs.files["cp/index.json"], w.envA.fs.files["cp/index.json.bak"] = "{", nil
  w.a:checkpoints("cp/", { fs = w.envA.fs })
  assert(count(w.envA, "note.cp_index_damaged") == 1)
end

local function no_index(env)
  local write = env.fs.write
  env.fs.write = function(p, d) if p:match("index%.json") then return false end return write(p, d) end
  return function() env.fs.write = write end
end

function T.a_slot_whose_index_is_not_written_is_not_said_saved()
  local w = pair(3)
  w.frames(Coop.CP_RETRY + 5)
  local back = no_index(w.envA)
  assert(w.a:cp_save(1))
  w.frames(10)
  local key = require("lib.strings").get("note.cp_slot"):format(1)
  for _, env in ipairs({ w.envA, w.envB }) do
    for _, t in ipairs(env.notices) do assert(t ~= key, "nobody is told it was saved") end
  end
  assert(count(w.envA, "note.cp_unwritten") == 1, "the host is told it could not be written")
  assert(not w.a:saves_view().slots[1] and not w.b:saves_view().slots[1], "neither game shows the slot")
  back()
end

function T.a_solo_save_whose_index_is_not_written_says_so()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  with_states(env, memfs())
  local c = Coop.new(env)
  c:checkpoints("cp/", { fs = env.fs, solo = true })
  for _ = 1, 5 do c:on_frame(); F.stub_frame(env) end
  local back = no_index(env)
  assert(c:cp_save_solo())
  for _ = 1, 400 do c:on_frame(); F.stub_frame(env) end
  assert(not c.cp.idx.hand[1], "no entry the disk does not have")
  assert(count(env, "note.cp_unwritten") == 1, "the player is told, once")
  back()
  assert(c:cp_save_solo())
  for _ = 1, 400 do c:on_frame(); F.stub_frame(env) end
  assert(c.cp.idx.hand[1] and c.cp:has(c.cp.idx.hand[1].id), "saved once the disk takes it")
end

function T.a_damaged_state_on_the_host_loads_neither_game()
  local w = pair()
  with_snapshots(w.envA); with_snapshots(w.envB)
  local id = first_autosave(w)
  F.set_var(w.envA, VAR, 5); F.set_var(w.envB, VAR, 7)
  w.frames(5)
  w.envA.fs.files["cp/" .. id .. ".ss"] = "damaged"
  w.a:cp_load(id)
  w.frames(30)
  assert(F.var(w.envA, VAR) == 5 and F.var(w.envB, VAR) == 7, "neither game moved")
end

local function swallow(c, t)
  local send, n = c.send, 0
  c.send = function(self, msg) if msg.t == t then n = n + 1; return true end return send(self, msg) end
  return function() c.send = send; return n end
end

function T.a_rejoin_loads_with_an_autosave_in_flight()
  local w = pair()
  local id = first_autosave(w)
  F.set_var(w.envA, VAR, 5); F.set_var(w.envB, VAR, 7)
  w.frames(5)
  local back = swallow(w.b, "ky")
  w.a:_cp_due("timer")
  w.frames(Coop.CP_RETRY + 5)
  assert(w.a.cp_out, "in flight")
  back()
  with_snapshots(w.envA)
  rejoin(w)
  assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0, "both loaded " .. id)
end

function T.a_lost_kg_still_files_the_slot_in_both()
  local w = pair()
  first_autosave(w)
  local back = swallow(w.a, "kg")
  assert(w.a:cp_save(1))
  w.frames(10)
  assert(back() == 1)
  w.frames(Coop.CP_REPLY + 10)
  local a, b = w.a.cp.idx.pairs[w.a.cp_pair].slots["1"], w.b.cp.idx.pairs[w.b.cp_pair].slots["1"]
  assert(a and b and a.id == b.id and w.b.cp:has(b.id), "the guest's slot holds the same save")
end

-- the guest's app dies before the "kg": what it took is filed after the restart, if the host filed it
function T.a_guest_restarted_before_kg_files_the_slot_after_rejoining()
  local w = pair()
  first_autosave(w)
  local back = swallow(w.a, "kg")
  assert(w.a:cp_save(1))
  w.frames(10)
  back()
  local id = w.a.cp.idx.pairs[w.a.cp_pair].slots["1"].id
  rejoin(w)
  local b = w.b.cp.idx.pairs[w.a.cp_pair].slots["1"]
  assert(b and b.id == id and w.b.cp:has(id))
end

-- The date of an autosave is numbers in each language's order, never an English month name.
function T.an_autosave_label_has_a_numeric_date_in_every_language()
  local romselect = require("lib.romselect")
  local at = os.time({ year = 2026, month = 12, day = 23, hour = 23, min = 59 })
  local want = { en = "2026-12-23 23:59", es = "23/12 23:59", fr = "23/12 23:59", it = "23/12 23:59", de = "23.12. 23:59" }
  local saved = romselect.current
  for lang, date in pairs(want) do
    romselect.current = { lang = lang }
    local text = require("data.text." .. lang)["note.cp_auto_label"]
    local got = require("lib.coop.common").M.label_text("auto:" .. at)
    romselect.current = saved
    assert(got == text:format(date), lang .. ": " .. got)
  end
end

function T.a_new_game_left_by_a_reset_keeps_the_pair_on_continue()
  local w = pair()
  first_autosave(w)
  local p = w.a.cp_pair
  w.a.cp_fresh = true -- NEW GAME was picked
  w.a.screen.chose = "continue" -- a soft reset, then CONTINUE
  w.a:_cp_due("timer")
  w.frames(Coop.CP_RETRY + 5)
  assert(w.a.cp_pair == p and w.b.cp_pair == p, "no new pair")
end

-- ---- what a load must leave behind (the picks, the waits, what was held) ----------------------------------------------

-- Loads the first autosave again in both games, host first to ask
local function loaded_back()
  local w = pair()
  local id = first_autosave(w)
  local function load()
    local life = w.a.life
    assert(w.a:cp_load(id))
    w.frames(30)
    assert(w.a.life ~= life, "loaded")
  end
  return w, load
end

function T.a_load_forgets_the_claims_on_the_picks()
  local w, load = loaded_back()
  w.a:_claim({}, 0); w.b:_claim({}, 1); w.frames(5)
  assert(w.a.claims.h == 0 and w.a.claims.g == 1 and w.b.claims.g == 1, "both hold a ball")
  load()
  w.a:_claim({}, 1); w.frames(3)
  assert(w.a.claims.h == 1, "the ball the partner held before the load is free again: " .. tostring(w.a.claims.h))
end

function T.a_load_drops_the_story_writes_held_for_the_game_it_replaces()
  local w = pair()
  local id = first_autosave(w)
  w.a.flags_held = { { msg = { f = 1, v = 1 } } }
  w.a.ql_held = { { msg = { t = "fv", f = 1, v = 1 }, n = 0 } }
  w.a.ls_pend = w.a.frame
  local life = w.a.life
  assert(w.a:_cp_do_load(id, "some") and w.a.life ~= life, "loaded")
  assert(#w.a.flags_held == 0 and #w.a.ql_held == 0 and w.a.ls_pend == nil,
    "held for the undone game: " .. #w.a.flags_held .. " " .. #w.a.ql_held .. " " .. tostring(w.a.ls_pend))
end

-- The guest's request was about the game as it was: once both games loaded another save, the host is not asked about it any more
-- (the guest has forgotten it)
function T.a_load_withdraws_the_partners_pending_request()
  local w = pair()
  local id = first_autosave(w)
  assert(w.a:cp_save(1))
  w.frames(5)
  local slot = w.a.cp.idx.pairs[w.a.cp_pair].slots["1"].id
  w.frames(30)
  assert(w.b:cp_load(slot))
  w.frames(3)
  assert(w.a.cp_req and w.a.cp_req.id == slot, "asked")
  local ok, why = w.b:cp_load(id) -- a second, different request: not sent while the first waits for its answer
  assert(not ok and why == "your last request is still waiting", tostring(why))
  assert(w.a:cp_load(id))
  w.frames(30)
  assert(not w.b.cp_mine, "the guest forgot it on the host's load")
  assert(not w.a.cp_req, "no question left about " .. tostring(w.a.cp_req and w.a.cp_req.id))
end

function T.a_load_forgets_the_partners_finished_step_and_the_park()
  local w, load = loaded_back()
  w.a.step_peer[5], w.b.step_peer[5] = 1, 1 -- a pick's (or a scene's) finished step heard before the load
  w.a:_pst(1).ppark = { back = 0x08000100, stand = 0x02000000 }
  load()
  assert(not w.a:_step_released(5, 1), "the partner has not reached it since the load")
  assert(not w.b:_step_released(5, 1), "nor in the other game")
  assert(not w.a:_pst(1).ppark, "no park of the undone game")
end

function T.a_load_picked_by_hand_is_not_followed_by_a_lost_battles_go_back()
  local w, load = loaded_back()
  w.a.wipe_due = true -- a pair battle just lost: the game is not still yet
  load()
  assert(not w.a.wipe_due, "the load replaced the lost battle")
end

function T.a_load_closes_the_fourth_starter_card()
  local w, load = loaded_back()
  w.a.fourth = { life = w.a.life, orig = {}, card = {} } -- the card is on screen; the trade session that runs it goes with the load
  load()
  assert(not (w.a.fourth and w.a.fourth.card), "the card is shown again, not waited for forever")
end

function T.a_slot_save_the_partner_never_answers_is_said()
  local w = pair()
  first_autosave(w)
  local send = w.b.send
  w.b.send = function(self, m) if m.t == "ky" then return true end return send(self, m) end
  local before = #w.envA.notices
  assert(w.a:cp_save(2))
  w.frames(Coop.CP_REPLY + 5)
  assert(not w.a.cp_out, "given up")
  local said = false
  for i = before + 1, #w.envA.notices do
    if w.envA.notices[i] == require("lib.strings").get("note.cp_peer_busy") then said = true end
  end
  assert(said, "the player is told the slot was not saved")
end

function T.a_restarted_run_lets_its_old_ball_go()
  local w = pair()
  w.a:_claim({}, 0); w.b:_claim({}, 1); w.frames(5)
  assert(w.a.claims.h == 0 and w.a.claims.g == 1)
  for _, env in ipairs({ w.envA, w.envB }) do env.mem.write8(A.gPlayerPartyCount, 0) end -- NEW GAME: no starter yet
  w.a:_new_life(); w.b:_new_life(); w.frames(10)
  assert(w.a.claims.h == nil and w.a.claims.g == nil, "no ball held by a game with no starter: " ..
    tostring(w.a.claims.h) .. " " .. tostring(w.a.claims.g))
end

function T.a_reload_with_the_starter_keeps_the_claim()
  local w = pair()
  w.b:_claim({}, 1); w.frames(5)
  w.envB.mem.write8(A.gPlayerPartyCount, 1)
  w.b:_new_life(); w.frames(10)
  assert(w.a.claims.g == 1, "the pick stays the partner's")
end

-- ---- a load never throws away unsaved play: the copy of the game before it ("before"), and Save now's own entry ("hand") ------

-- B leaves the room (Menu > Leave room)
local function quit(w)
  w.b:leave()
  w.frames(5)
end

-- B's app opens again with its files and a new life, and joins A's room
local function come_back(w, build)
  local envB2 = F.rom_env()
  envB2.socket, envB2.tr_auto = w.relay.socket, true
  with_states(envB2, w.envB.fs)
  F.game_boot(envB2, 0, 9, 12, 10, 1, 1)
  envB2.mem.write8(A.sGlobalScriptContextStatus, 2)
  local b2 = Coop.new(envB2)
  b2:checkpoints("cp/", { fs = envB2.fs })
  b2.build_key = build -- another version of the app; nil: the same
  assert(b2:join(w.a.room, "127.0.0.1"))
  w.b, w.envB = b2, envB2
  w.frames(60)
end

-- B's app dies holding a ball it never took and opens again: it remembers no claim, so its game says it holds none
local function guest_app_again(party)
  local w = pair()
  w.a:_claim({}, 0); w.b:_claim({}, 1); w.frames(5)
  assert(w.a.claims.h == 0 and w.a.claims.g == 1)
  w.envA.mem.write8(A.gPlayerPartyCount, 1)
  w.relay.drop(w.b.sock)
  w.frames(5)
  local env = F.rom_env()
  env.socket, env.tr_auto = w.relay.socket, true
  with_states(env, w.envB.fs)
  F.game_boot(env, 0, 9, 12, 10, 1, 1)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  env.mem.write8(A.gPlayerPartyCount, party)
  w.b, w.envB = Coop.new(env), env
  w.b:checkpoints("cp/", { fs = env.fs })
  assert(w.b:join(w.a.room, "127.0.0.1"))
  w.frames(60)
  return w
end

function T.a_partner_app_opened_again_lets_go_of_the_ball_it_never_took()
  local w = guest_app_again(0)
  assert(w.a.claims.g == nil, "no ball held by a game with no starter: " .. tostring(w.a.claims.g))
end

function T.a_partner_app_opened_again_with_its_starter_keeps_it_held()
  local w = guest_app_again(1)
  assert(w.a.claims.g == 1, "the pick stays the partner's: " .. tostring(w.a.claims.g))
end

-- every state file on the disk is named by an entry of the index
local function no_stray_file(c, fs)
  local named = {}
  for id in pairs(c.cp:referenced()) do named[c.cp:path(id)] = true end
  for path in pairs(fs.files) do
    if path:match("%.ss$") or path:match("%.ss%.tmp$") then assert(named[path], path .. " is named by no entry") end
  end
end

function T.a_rejoin_load_keeps_the_hosts_unsaved_game()
  local w = pair()
  local id = first_autosave(w)
  quit(w)
  F.set_var(w.envA, VAR, 8) -- caught, trained: no START > SAVE
  w.frames(5)
  come_back(w)
  assert(F.var(w.envA, VAR) == 0 and F.var(w.envB, VAR) == 0, "both load as before")
  local kept = w.a:saves_view().before
  assert(kept and #kept == 1 and var_in(w.a, w.envA, kept[1].id) == 8, "the host's game as it was is in its list")
  assert(count(w.envA, "note.cp_kept") == 1, "and it is told where")
  assert(w.a.cp:has(id), "the loaded checkpoint is there")
  -- the host leaves the room too, takes its game back, and the guest returns again: nothing goes over it
  w.a:leave(); w.b:leave()
  w.frames(5)
  assert(w.a:cp_load(kept[1].id))
  w.frames(5)
  assert(F.var(w.envA, VAR) == 8, "the game is back")
  assert(count(w.envA, "note.cp_kept") == 1, "a load picked by hand needs no word about it")
  assert(w.a:host("127.0.0.1"))
  w.frames(5)
  come_back(w)
  assert(F.var(w.envA, VAR) == 8, "the host keeps the game it picked")
end

function T.four_drops_keep_three_copies_and_no_stray_file()
  local w = pair()
  local id = first_autosave(w)
  for i = 1, 4 do
    w.a.cp_loaded_at = nil -- a minute and more of play since the last load
    quit(w)
    F.set_var(w.envA, VAR, i)
    w.frames(5)
    come_back(w)
    assert(F.var(w.envA, VAR) == 0, "drop " .. i .. ": the checkpoint loaded")
    assert(w.a.cp:has(id), "the loaded id is never removed")
  end
  local kept = w.a:saves_view().before
  assert(#kept == 3, "three copies: " .. #kept)
  assert(var_in(w.a, w.envA, kept[1].id) == 4 and var_in(w.a, w.envA, kept[3].id) == 2, "the newest first")
  no_stray_file(w.a, w.envA.fs)
  no_stray_file(w.b, w.envB.fs)
end

-- "Play alone": a client in the overworld with the patch and a first rolling autosave
local function alone_client()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  with_states(env, memfs())
  local c = Coop.new(env)
  c:checkpoints("cp/", { solo = true, fs = env.fs })
  c:install()
  local function frames(n) for _ = 1, n do c:on_frame(); F.stub_frame(env) end end
  return c, env, frames
end

function T.alone_a_load_keeps_the_game_as_it_was()
  local c, env, frames = alone_client()
  frames(Coop.CP_TIMER + 5)
  F.set_var(env, VAR, 3)
  assert(c:cp_load("solo-1"))
  frames(2)
  assert(F.var(env, VAR) == 0, "the autosave loaded")
  local kept = c:saves_view().before
  assert(kept and #kept == 1 and var_in(c, env, kept[1].id) == 3, "the newer value is kept")
  assert(c:cp_load(kept[1].id))
  frames(2)
  assert(F.var(env, VAR) == 3, "and it comes back")
  assert(c.cp:has(kept[1].id), "the loaded copy stays")
  no_stray_file(c, env.fs)
end

function T.alone_save_now_is_not_replaced_by_the_timer()
  local c, env, frames = alone_client()
  frames(5)
  F.set_var(env, VAR, 1)
  assert(c:cp_save_solo())
  local hand = c:saves_view().hand
  assert(hand, "an entry of its own")
  F.set_var(env, VAR, 2)
  frames(Coop.CP_TIMER + Coop.CP_RETRY + 5)
  assert(c:saves_view().solo and c:saves_view().solo.id ~= hand.id, "the autosave rolls on")
  assert(c:saves_view().hand.id == hand.id and c.cp:has(hand.id), "the hand save is still there")
  assert(c:cp_load(hand.id))
  frames(2)
  assert(F.var(env, VAR) == 1, "and loads what was saved")
  no_stray_file(c, env.fs)
end

function T.a_load_whose_copy_cannot_be_listed_goes_on()
  local c, env, frames = alone_client()
  frames(Coop.CP_TIMER + 5)
  F.set_var(env, VAR, 3)
  local list = env.fs.files["cp/index.json"]
  local back = no_index(env)
  assert(c:cp_load("solo-1"))
  frames(2)
  back()
  assert(F.var(env, VAR) == 0, "loaded all the same")
  assert(env.fs.files["cp/index.json"] == list and #c:saves_view().before == 0, "the list as it was")
  no_stray_file(c, env.fs)
end

function T.a_load_that_fails_leaves_the_game_and_the_list()
  local c, env, frames = alone_client()
  frames(Coop.CP_TIMER + 5)
  F.set_var(env, VAR, 3)
  env.fs.files["cp/solo-1.ss"] = "cut short"
  assert(c:cp_load("solo-1"))
  frames(2)
  assert(F.var(env, VAR) == 3 and #c:saves_view().before == 0, "nothing changed")
  no_stray_file(c, env.fs)
end

function T.an_index_without_the_new_fields_reads_the_same()
  local fs = memfs()
  fs.files["cp/index.json"] = '{"v":1,"pairs":{},"solo":[{"id":"solo-2","t":5}]}'
  fs.files["cp/solo-2.ss"] = "state"
  local s = checkpoint.open("cp/", fs)
  local v = s:view(nil)
  assert(v.solo.id == "solo-2" and v.hand == false and #v.before == 0)
  assert(s:next_solo() == "solo-3")
  fs.files["cp/index.json"] = '{"v":1,"pairs":{},"solo":[{"id":"solo-2","t":5}],"hand":[{"id":"solo-4","t":6}],' ..
    '"before":[{"id":"solo-7","t":9},{"id":"solo-6","t":8}]}'
  fs.files["cp/solo-4.ss"], fs.files["cp/solo-6.ss"] = "state", "state"
  s = checkpoint.open("cp/", fs)
  v = s:view(nil)
  assert(v.solo.id == "solo-2" and v.hand.id == "solo-4" and #v.before == 1 and v.before[1].id == "solo-6", "only the missing one")
  assert(s:next_solo() == "solo-8", "a number no entry uses")
  s.idx.hand, s.idx.solo = {}, {}
  assert(not s:alone_since(), "a copy made before a load is not a save made alone")
end

-- A partner's story write held while a shared scene runs here belongs to the game it arrived in: a checkpoint loaded
-- meanwhile takes this game back, and the held write does not follow it.
function T.a_loaded_checkpoint_drops_the_partners_held_writes()
  local w = pair()
  local id = first_autosave(w)
  w.envA.mem.write8(A.sGlobalScriptContextStatus, 0)
  w.a.scene = { p = 1, sid = 1, state = "shared", role = "lead" }
  local V = 0x92 -- VAR_LITTLEROOT_INTRO_STATE: a shared story var
  F.set_var(w.envB, V, 6)
  w.frames(Coop.SYNC_EVERY * 2 + 2)
  assert(#w.a.flags_held > 0 and F.var(w.envA, V) == 0, "A holds B's write while the scene is shared")
  assert(w.a:cp_load(id))
  w.frames(200)
  assert(F.var(w.envB, V) == 0, "both games loaded the save: " .. F.var(w.envB, V))
  w.envA.mem.write8(A.sGlobalScriptContextStatus, 2) -- the loaded game is idle
  w.frames(Coop.SYNC_EVERY * 2 + 2)
  assert(F.var(w.envA, V) == 0 and F.var(w.envB, V) == 0,
    "a write from before the load is not applied: " .. F.var(w.envA, V) .. " " .. F.var(w.envB, V))
end

-- The same after a reset + CONTINUE with a write still held: the loaded save never had it. With a joint save the partner has to go back too
-- and tells nothing. With none yet the partner goes on, and tells its story again: both have it, not one of them for good.
function T.a_reset_drops_the_partners_held_writes()
  for _, n in ipairs({ 3, 0 }) do
    local w = pair(n)
    first_autosave(w)
    local V = 0x92
    w.envA.mem.write8(A.sGlobalScriptContextStatus, 0)
    w.a.scene = { p = 1, sid = 1, state = "shared", role = "lead" }
    F.set_var(w.envB, V, 6)
    w.frames(Coop.SYNC_EVERY * 2 + 2)
    assert(#w.a.flags_held > 0, "A holds B's write while the scene is shared")
    w.envA.mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0) -- the console's reset button
    w.frames(2)
    F.game_boot(w.envA, 0, 9, 10, 10, 1, 0)
    w.envA.mem.write8(A.sGlobalScriptContextStatus, 2)
    w.frames(120)
    assert(#w.a.flags_held == 0)
    assert(w.b.must_reload == (n > 0), "B goes back only to a joint save")
    local want = n > 0 and 0 or 6
    assert(F.var(w.envA, V) == want, "joint save " .. n .. ", A has " .. F.var(w.envA, V))
  end
end

-- ---- while the partner is away: one rolling copy in "before", and no copy of a game a load has only just put there -----------------

-- the partner leaves, this game changes, and the first rolling copy falls due
local function away(w, v)
  quit(w)
  F.set_var(w.envA, VAR, v)
  w.frames(Coop.CP_AWAY_FIRST + 10)
end

local function copies(w) return w.a:saves_view().before end

function T.a_partner_away_leaves_one_rolling_copy()
  local w = pair()
  first_autosave(w)
  w.frames(Coop.CP_AWAY_FIRST + 10)
  assert(#copies(w) == 0, "none with the partner there")
  quit(w)
  F.set_var(w.envA, VAR, 8)
  w.frames(Coop.CP_AWAY_FIRST + 10)
  assert(#copies(w) == 1 and var_in(w.a, w.envA, copies(w)[1].id) == 8, "one copy a minute after")
  assert(count(w.envA, "note.cp_kept") == 0, "no word about it")
  assert(w.a.cp_away_at - w.a.frame > Coop.CP_TIMER - 60, "the next one five minutes later")
  F.set_var(w.envA, VAR, 9)
  w.a.cp_away_at = w.a.frame + 5 -- five minutes gone
  w.frames(10)
  assert(#copies(w) == 1 and var_in(w.a, w.envA, copies(w)[1].id) == 9, "it replaces its own")
  assert(not w.a.cp:alone_since(), "it is not a save made alone")
  no_stray_file(w.a, w.envA.fs)
end

function T.a_return_on_a_still_game_takes_the_rolling_copys_place()
  local w = pair()
  first_autosave(w)
  away(w, 8)
  F.set_var(w.envA, VAR, 9)
  w.frames(5)
  come_back(w)
  assert(F.var(w.envA, VAR) == 0, "the checkpoint loaded")
  assert(#copies(w) == 1 and var_in(w.a, w.envA, copies(w)[1].id) == 9, "one entry, the newer game: " .. #copies(w))
  assert(count(w.envA, "note.cp_kept") == 1)
  no_stray_file(w.a, w.envA.fs)
end

function T.a_return_at_a_bad_moment_leaves_the_rolling_copy()
  local w = pair()
  first_autosave(w)
  away(w, 8)
  w.envA.mem.write8(A.sGlobalScriptContextStatus, 1) -- a text on the screen
  come_back(w)
  assert(F.var(w.envA, VAR) == 0, "the checkpoint loaded all the same")
  local kept = copies(w)
  assert(#kept == 1 and var_in(w.a, w.envA, kept[1].id) == 8, "the copy from a few minutes before is there")
  assert(count(w.envA, "note.cp_kept") == 1, "and it is told where")
  -- it is now the copy of a game that was replaced: the next rolling one does not take its place
  w.a.cp_loaded_at = nil
  w.envA.mem.write8(A.sGlobalScriptContextStatus, 2)
  away(w, 5)
  assert(#copies(w) == 2 and var_in(w.a, w.envA, copies(w)[2].id) == 8, "both listed: " .. #copies(w))
  no_stray_file(w.a, w.envA.fs)
end

function T.continue_three_times_in_a_row_keeps_the_good_copy()
  local w = pair()
  first_autosave(w)
  quit(w)
  F.set_var(w.envA, VAR, 8)
  w.frames(5)
  come_back(w)
  local good = copies(w)[1].id
  for _ = 1, 3 do
    quit(w)
    w.frames(5)
    come_back(w)
  end
  assert(#copies(w) == 1 and copies(w)[1].id == good, "nothing was played: no copy, " .. #copies(w))
  assert(var_in(w.a, w.envA, good) == 8)
end

-- A's app opens again with its files and a new life, and hosts: alone until the partner comes
local function host_again(w)
  w.a:leave()
  local env = F.rom_env()
  env.socket, env.tr_auto = w.relay.socket, true
  with_states(env, w.envA.fs)
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  local a2 = Coop.new(env)
  a2:checkpoints("cp/", { fs = env.fs, pair = "0000abcd" })
  assert(a2:host("127.0.0.1"))
  w.a, w.envA = a2, env
end

-- One of the two updated and the host's app opened again: its Saves screen still lists the copies they share (they looked lost)
function T.the_shared_saves_are_still_listed_while_only_one_has_updated()
  local w = pair()
  first_autosave(w)
  local id, p = newest(w.a).id, w.a.cp_pair
  quit(w)
  host_again(w)
  w.frames(60) -- its room is open
  come_back(w, "0.0.0.0")
  assert(w.a.peer_bad == "build" and w.b.peer_bad == "build", "both know")
  for who, c in pairs({ host = w.a, guest = w.b }) do
    local v = c:saves_view()
    assert(c.cp_pair == p, who .. ": the pair they share")
    assert(v.other == true and v.auto[1] and v.auto[1].id == id, who .. ": the copy is listed, and why it can't load")
  end
  assert(not w.a:cp_load(id) and not w.a:cp_save(1), "and it neither loads nor saves")
end

function T.what_the_host_plays_before_the_partner_arrives_has_its_copy()
  local w = pair()
  first_autosave(w)
  quit(w)
  host_again(w)
  F.set_var(w.envA, VAR, 8)
  w.frames(Coop.CP_AWAY_FIRST + 10)
  assert(#copies(w) == 1 and copies(w)[1].apart == true, "a copy although nobody has come yet: " .. #copies(w))
  w.envA.mem.write8(A.sGlobalScriptContextStatus, 1) -- a text on the screen when the partner comes in
  come_back(w)
  assert(F.var(w.envA, VAR) == 0, "the checkpoint loaded")
  assert(#copies(w) == 1 and var_in(w.a, w.envA, copies(w)[1].id) == 8, "what was played is in the list")
  no_stray_file(w.a, w.envA.fs)
end

function T.the_rolling_copy_never_pushes_a_copy_out()
  local fs = memfs()
  local s = checkpoint.open("cp/", fs)
  local function add(n, away_)
    fs.files["cp/solo-" .. n .. ".ss"] = "state"
    s:add_before({ id = "solo-" .. n, t = n, away = away_ }).done()
  end
  add(1); add(2); add(3)
  add(4, true)
  assert(#s.idx.before == 4, "three and the rolling one")
  add(5, true)
  assert(#s.idx.before == 4 and not fs.files["cp/solo-4.ss"] and fs.files["cp/solo-1.ss"], "it replaces only its own")
  s = checkpoint.open("cp/", fs)
  assert(#s.idx.before == 4 and s.idx.before[1].away == true, "read back with its mark")
  add(6)
  assert(#s.idx.before == 3 and not fs.files["cp/solo-5.ss"] and not fs.files["cp/solo-1.ss"], "a copy takes its place")
  add(7, true)
  assert(s:keep_away() and #s.idx.before == 3, "one of four leaves")
  assert(not s.idx.before[1].away and s.idx.before[1].id == "solo-7", "kept, as a copy like the others")
  assert(s:view().before[1].apart == true and not s:view().before[2].apart, "still named after the time the partner was away")
  assert(s.idx.before[2].id == "solo-6" and s.idx.before[3].id == "solo-3" and not fs.files["cp/solo-2.ss"], "the oldest left")
  assert(not s:keep_away())
end

-- The guest asked for a load and then left the room: the question goes with them (a trio already does this)
function T.a_load_question_goes_with_a_guest_who_left()
  for _, how in ipairs({ "drop", "leave" }) do
    local w = pair(3)
    local id = first_autosave(w)
    assert(w.b:cp_load(id))
    w.frames(3)
    assert(w.a.cp_req, "asked")
    if how == "drop" then w.relay.drop(w.b.sock); w.b:disconnect() else w.b:leave() end
    for _ = 1, 10 do
      w.relay.pump(w.a.sock, w.b.sock or { poll = function() end })
      w.a:on_frame(); F.stub_frame(w.envA)
    end
    assert(not w.a.partner_present, how .. ": the guest is gone")
    assert(not w.a.cp_req and not w.a:saves_view().req, how .. ": no question left")
  end
end

-- ---- a trade cut between the two battery saves ----
-- After a trade each game writes its own battery save. If one dies before its write while the other wrote, the two saves disagree:
-- one Pokémon is in both, the other in neither. A "battery" here is the party and the joint save number at the last native save.

local pair_lib = require("lib.pair")
local K = syms.const

local function mon(pid, species)
  local subs = { G = string.pack("<I2I2I4I4", species, 0, 100, 0), A = string.rep("\0", 12), E = string.rep("\0", 12),
    M = string.rep("\0", 12) }
  local base = string.rep("\0", 8) .. "NICK" .. string.rep("\255", 7) .. string.char(2) .. "OTNAME\255" .. string.rep("\0", 53)
    .. string.rep("\0", 6) .. string.pack("<I2", 10) .. string.rep("\0", 12)
  return pair_lib.mon_pack(base, pid, pid ~ 0x5A5A, subs)
end
local OF_A, OF_B, KEEP = mon(0x0A0A0A0A, 25), mon(0x0B0B0B0B, 64), mon(0x0C0C0C0C, 129)
local OWN = { a = OF_A, b = OF_B }

local function set_party(env, list)
  for i, p in ipairs(list) do
    for k = 1, 100 do env.mem.write8(A.gPlayerParty + (i - 1) * 100 + k - 1, p:byte(k)) end
  end
  env.mem.write8(A.gPlayerPartyCount, #list)
end

local function party(env)
  local list = {}
  for i = 1, env.mem.read8(A.gPlayerPartyCount) do list[i] = env.mem.readRange(A.gPlayerParty + (i - 1) * 100, 100) end
  return list
end

-- whose Pokémon is in slot 1 (compared by personality: the trade blanks the mail byte)
local function holds(env)
  local id = party(env)[1]:sub(1, 8)
  return id == OF_A:sub(1, 8) and "A's" or id == OF_B:sub(1, 8) and "B's" or "?"
end

-- The stub, with a party that trades: yes to every question, the scene swaps the slot, a save writes the battery
local function trade_stub(env)
  local m, O, TR = env.mem, mailbox.OFF, mailbox.TR
  local ui = m.read8(mailbox.ADDR + O.TR_UI)
  if ui ~= 0 and m.read8(mailbox.ADDR + O.TR_ACTIVE) == 1 then
    if ui == TR.ASK then
      m.write8(mailbox.ADDR + O.TR_UI, 0)
      m.write16(mailbox.ADDR + O.TR_ANS, 1)
      m.write8(mailbox.ADDR + O.TR_SEQ, (m.read8(mailbox.ADDR + O.TR_SEQ) + 1) & 0xFF)
      return
    end
    if ui == TR.SCENE then
      local list = party(env)
      list[m.read8(mailbox.ADDR + O.TR_ARG) + 1] = m.readRange(mailbox.ADDR + O.WILD_A, 100)
      set_party(env, list)
    elseif ui == TR.SAVE then
      env.battery = { party = party(env), n = F.var(env, Coop.SAVE_VAR) }
    end
  end
  F.stub_frame(env)
end

local function arm(env, c, n)
  env.tr_auto = true
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  F.set_var(env, Coop.SAVE_VAR, n)
  set_party(env, { OWN[c], KEEP })
  env.battery = { party = party(env), n = n }
end

-- A and B together, holding one Pokémon each and a second one, at joint save n. cp: joint checkpoints (the app: always on)
local function traders(n, cp)
  local relay = F.relay()
  local w = { relay = relay, cp = cp, title = {}, env = { a = F.rom_env(), b = F.rom_env() }, c = {}, dead = {}, notes = {} }
  for k, env in pairs(w.env) do
    F.game_boot(env, 0, 9, k == "a" and 10 or 12, 10, 1, k == "a" and 0 or 1)
    env.socket = relay.socket
    arm(env, k, n)
    with_states(env, memfs())
    w.c[k] = Coop.new(env)
    if cp then w.c[k]:checkpoints("cp/", { fs = env.fs }) end
  end
  function w.frames(count)
    for _ = 1, count do
      for _, k in ipairs({ "a", "b" }) do
        if not w.dead[k] and w.c[k].sock then relay.pump(w.c[k].sock) end
      end
      for _, k in ipairs({ "a", "b" }) do
        if not w.dead[k] then
          w.c[k]:on_frame()
          trade_stub(w.env[k])
          if w.env[k].reset then -- DoSoftReset: the title, our code and mailbox gone
            local env = w.env[k]
            env.reset, w.title[k] = nil, 5
            env.mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0)
            env.mem.write8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE, 0)
            env.mem.write8(mailbox.ADDR + mailbox.OFF.TR_UI, 0)
            env.mem.write32(A.gMain, A.CB1_Overworld | 1)
            env.mem.write8(A.sLockFieldControls, 0)
            env.mem.write32(A.gMain + 4, 0)
          elseif w.title[k] then
            w.title[k] = w.title[k] - 1
            if w.title[k] == 0 then -- CONTINUE: the battery save is what comes back
              local env = w.env[k]
              w.title[k] = nil
              env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
              env.mem.write8(A.sGlobalScriptContextStatus, 2)
              set_party(env, env.battery.party)
              F.set_var(env, Coop.SAVE_VAR, env.battery.n)
              w.reset = (w.reset or 0) + 1
            end
          end
        end
      end
    end
  end
  assert(w.c.a:host("127.0.0.1"))
  w.frames(1)
  w.room = w.c.a.room
  assert(w.c.b:join(w.room, "127.0.0.1"))
  w.frames(5)
  assert(w.c.a:_synced() and w.c.b:_synced(), "together after the hello")
  if cp then w.frames(Coop.CP_RETRY + 5); assert(newest(w.c.a) and newest(w.c.b), "a checkpoint from before the trade") end
  return w
end

-- A talks to B and trades; `victim` dies with its post-trade save still to be written, the other one writes
local function cut_trade(n, cp, victim)
  local w = traders(n, cp)
  local other = victim == "a" and "b" or "a"
  local TR = mailbox.TR
  w.env.a.mem.write8(A.sGlobalScriptContextStatus, 1) -- the talk's own script is running
  w.env.a.mem.write8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE, 1)
  w.env.a.mem.write8(mailbox.ADDR + mailbox.OFF.TR_TALK, 1)
  local function saving(k)
    local m = w.env[k].mem
    return m.read8(mailbox.ADDR + mailbox.OFF.TR_UI) == TR.SAVE and holds(w.env[k]) ~= (k == "a" and "A's" or "B's")
  end
  for _ = 1, 600 do
    -- dies the moment its own SAVE step is asked for, before the game runs it
    for _, k in ipairs({ "a", "b" }) do
      if not w.dead[k] then
        if w.c[k].sock then w.relay.pump(w.c[k].sock) end
        w.c[k]:on_frame()
        if k == victim and saving(k) then
          w.dead[k] = true
          w.relay.drop(w.c[k].sock)
        else
          trade_stub(w.env[k])
        end
      end
    end
    if w.dead[victim] and w.env[other].battery.n > n and holds({ mem = w.env[other].mem }) then break end
  end
  assert(w.dead[victim], "died at its save")
  return w, other
end

-- The dead app starts again (at the title) and joins the same room; the player then picks CONTINUE
local function restart(w, victim)
  local old = w.env[victim]
  local env = F.rom_env()
  env.socket, env.tr_auto, env.battery = w.relay.socket, true, old.battery
  with_states(env, old.fs)
  w.env[victim], w.c[victim], w.dead[victim] = env, Coop.new(env), nil
  if w.cp then w.c[victim]:checkpoints("cp/", { fs = env.fs }) end
  assert(w.c[victim]:join(w.room, "127.0.0.1"))
  w.frames(20)
  -- at the title the rejoin's checkpoint may already have replaced the game; only then is there nothing left to CONTINUE
  local loaded = env.mem.read32(A.gMain + 4) == A.CB2_Overworld | 1
  if not loaded then
    F.game_boot(env, 0, 9, victim == "a" and 10 or 12, 10, 1, victim == "a" and 0 or 1)
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    set_party(env, env.battery.party)
    F.set_var(env, Coop.SAVE_VAR, env.battery.n)
  end
  w.frames(400)
end

local function said_note(env, key)
  local text = require("lib.strings").get(key):match("^[^%%]+")
  for _, s in ipairs(env.notices or {}) do if s:find(text, 1, true) then return true end end
  return false
end

-- A talks to B and trades; the link of `dropped` goes down with the partner's `lost` message ("sr" or "sg") still on its
-- way. Both games keep running; returns once both sessions are over
local function link_cut_trade(n, lost, dropped)
  local w = traders(n, true)
  w.env.a.mem.write8(A.sGlobalScriptContextStatus, 1)
  w.env.a.mem.write8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE, 1)
  w.env.a.mem.write8(mailbox.ADDR + mailbox.OFF.TR_TALK, 1)
  local forward, cut = w.relay.handle, false
  w.relay.handle = function(s, msg)
    if msg.t == lost and not cut then cut = true; return end
    return forward(s, msg)
  end
  for _ = 1, 600 do
    w.frames(1)
    if cut then break end
  end
  assert(cut, "the " .. lost .. " was on its way")
  w.c[dropped]:disconnect("lost", "test")
  return w
end

--- Both games run again and are together
local function meet_again(w)
  w.frames(3000)
  assert(w.c.a:_synced() and w.c.b:_synced() and not w.reset, "together again, nobody reloaded")
  assert(holds(w.env.a) == "B's" and holds(w.env.b) == "A's", "the trade is in both games")
end

local function saved(env) return env.battery.party[1]:sub(1, 8) == OF_A:sub(1, 8) and "A's" or "B's" end

-- The link drops between "sr" and "sg": the leader has saved, the other has not, and both games go on. Together again, the
-- save that was owed is made, with no one doing anything
function T.a_link_cut_between_the_two_saves_is_saved_again_once_together()
  for _, dropped in ipairs({ "a", "b" }) do
    local w = link_cut_trade(1, "sg", dropped)
    meet_again(w)
    local a, b = w.env.a.battery, w.env.b.battery
    assert(saved(w.env.a) == "B's" and saved(w.env.b) == "A's",
      dropped .. " dropped: the batteries hold " .. saved(w.env.a) .. " / " .. saved(w.env.b))
    assert(a.n == b.n and a.n == F.var(w.env.a, Coop.SAVE_VAR), dropped .. " dropped: one number, got " .. a.n .. " / " .. b.n)
  end
end

-- The "sr" is what got lost: neither game saved, nothing is owed, no save is made behind the players' backs
function T.a_link_cut_before_either_save_leaves_both_batteries_before_the_trade()
  local w = link_cut_trade(1, "sr", "a")
  meet_again(w)
  assert(saved(w.env.a) == "A's" and saved(w.env.b) == "B's" and w.env.a.battery.n == 1 and w.env.b.battery.n == 1)
end

-- Never together again: nobody can START > SAVE while the partner is only dropped, so the batteries stay apart until the
-- next meeting, and there the checkpoint from before the trade is loaded in both
function T.a_link_cut_and_both_closed_apart_is_undone_by_the_checkpoint()
  local w = link_cut_trade(1, "sg", "a")
  w.c.a:gate_reconnects(true) -- A does not get back
  w.frames(100)
  w.c.a.box:set_u8("SV_STATE", mailbox.SV.ASK)
  w.frames(100)
  assert(saved(w.env.a) == "A's" and saved(w.env.b) == "A's", "A's Pokémon in both batteries, B's in neither")
  assert(w.env.a.battery.n == 1 and w.env.b.battery.n == 2)
  w.dead.a, w.dead.b = true, true
  w.relay.drop(w.c.b.sock)
  restart(w, "a")
  restart(w, "b")
  assert(holds(w.env.a) == "A's" and holds(w.env.b) == "B's", "got " .. holds(w.env.a) .. " / " .. holds(w.env.b))
  -- the next save does not take 2 again, the number B's undone trade was saved under
  w.c.a.box:set_u8("SV_STATE", mailbox.SV.ASK)
  w.frames(400)
  assert(F.var(w.env.a, Coop.SAVE_VAR) == 3 and w.env.b.battery.n == 3)
end

-- The game that saved is still on the last text of the trade when the other one is back on its save from before it: it cannot load
-- yet. The load is asked again until it can, so the Pokémon never stays in both games
function T.a_partner_still_on_the_trade_text_loads_the_checkpoint_when_it_closes()
  local w = link_cut_trade(1, "sg", "a")
  w.c.a:gate_reconnects(true)
  w.frames(100)
  local busy = true
  local can = w.c.b._cp_can_load
  w.c.b._cp_can_load = function(c) if busy then return false, "busy" end return can(c) end
  w.dead.a = true
  restart(w, "a")
  w.frames(900)
  assert(holds(w.env.a) == "A's" and holds(w.env.b) == "A's", "B is still in its trade: got " .. holds(w.env.a) .. " / " .. holds(w.env.b))
  busy = false
  w.frames(400)
  assert(holds(w.env.a) == "A's" and holds(w.env.b) == "B's", "got " .. holds(w.env.a) .. " / " .. holds(w.env.b))
end

-- After that repair B's battery still holds the undone trade, under the number the pair's next joint save would have had. That save
-- is cut too (A's battery written, B's not) and both apps close: two batteries of different games must not look like one joint save
function T.a_save_cut_after_a_repaired_trade_does_not_double_the_pokemon()
  local w = link_cut_trade(1, "sg", "a")
  w.c.a:gate_reconnects(true)
  w.frames(100)
  w.dead.a, w.dead.b = true, true
  w.relay.drop(w.c.b.sock)
  restart(w, "a"); restart(w, "b")
  assert(holds(w.env.a) == "A's" and holds(w.env.b) == "B's" and saved(w.env.b) == "A's", "repaired, and B's battery is still of the trade")
  local left, forward, cut = w.env.b.battery.n, w.relay.handle, false
  w.relay.handle = function(s, msg)
    if msg.t == "sg" then cut = true; return end
    return forward(s, msg)
  end
  w.c.a.box:set_u8("SV_STATE", mailbox.SV.ASK)
  for _ = 1, 100 do w.frames(1); if cut then break end end
  assert(cut, "A's half of the joint save is on its way")
  w.env.a.battery = { party = party(w.env.a), n = F.var(w.env.a, Coop.SAVE_VAR) } -- its own save, on GO
  assert(w.env.a.battery.n > left, "the number of the save that was left is not used again")
  w.dead.a, w.dead.b = true, true
  w.relay.drop(w.c.a.sock); w.relay.drop(w.c.b.sock)
  w.relay.handle = forward
  restart(w, "a"); restart(w, "b")
  w.frames(600)
  assert(holds(w.env.a) == "A's" and holds(w.env.b) == "B's", "got " .. holds(w.env.a) .. " / " .. holds(w.env.b))
end

-- Both die (one power cut in one house), one save written and the other not: the same repair once both are back
function T.a_trade_cut_with_both_games_lost_is_undone_by_the_checkpoint()
  local w, other = cut_trade(1, true, "b")
  w.frames(30)
  w.dead[other] = true
  w.relay.drop(w.c[other].sock)
  restart(w, "a")
  restart(w, "b")
  assert(holds(w.env.a) == "A's" and holds(w.env.b) == "B's", "got " .. holds(w.env.a) .. " / " .. holds(w.env.b))
end

-- With joint checkpoints (every game the app starts) the rejoin loads the one from before the trade in both games, whichever
-- game died, and also when the pair had no joint save yet (the save before the commit)
function T.a_trade_cut_between_the_two_saves_is_undone_by_the_checkpoint()
  for _, n in ipairs({ 1, 0 }) do
    for _, victim in ipairs({ "a", "b" }) do
      local w, other = cut_trade(n, true, victim)
      w.frames(30)
      local what = string.format("n=%d, %s dies: ", n, victim)
      assert(w.env[other].battery.n > w.env[victim].battery.n, what .. "the two battery saves disagree")
      assert(w.env[other].battery.party[1]:sub(1, 8) == OWN[victim]:sub(1, 8), what .. "the other one saved the trade")
      restart(w, victim)
      assert(holds(w.env.a) == "A's" and holds(w.env.b) == "B's",
        what .. "each has its own again, got " .. holds(w.env.a) .. " / " .. holds(w.env.b))
      assert(said_note(w.env[other], "note.cp_loaded"), what .. "the survivor is told a save was loaded")
    end
  end
end

-- Without joint checkpoints nothing puts it right: the survivor goes back to its own battery save (which has the trade), both
-- are told the numbers differ, and the next joint save keeps the doubled Pokémon
function T.a_trade_cut_between_the_two_saves_without_checkpoints_is_only_told()
  for _, victim in ipairs({ "a", "b" }) do
    local w, other = cut_trade(1, false, victim)
    restart(w, victim)
    -- the victim's Pokémon is now in both games, the survivor's in neither
    local twice = victim == "a" and "A's" or "B's"
    assert(holds(w.env.a) == twice and holds(w.env.b) == twice, "one Pokémon in both games: " .. holds(w.env.a) .. " / " .. holds(w.env.b))
    assert(w.reset == 1, "the survivor went back to its battery save")
    for _, k in ipairs({ "a", "b" }) do assert(said_note(w.env[k], "note.cp_differ"), k .. " is told the saves differ") end
    assert(said_note(w.env[other], "note.cp_peer_back"), "and the survivor that it goes back with the partner")
    -- the next joint save (START > SAVE, lib/coop/save.lua) makes it permanent: one number again, in both batteries
    local a, b = w.env.a, w.env.b
    w.c.a.box:set_u8("SV_STATE", mailbox.SV.ASK)
    w.frames(400) -- the fake stub plays the game's own save on GO: A's battery is its party and number then
    local n = F.var(a, Coop.SAVE_VAR)
    assert(n == 3 and b.battery.n == 3, "one joint number again, got " .. n .. " / " .. b.battery.n)
    local id = OWN[victim]:sub(1, 8)
    assert(party(a)[1]:sub(1, 8) == id and b.battery.party[1]:sub(1, 8) == id, "with the same Pokémon twice")
  end
end

-- Both players chose START > SAVE: the guest's game follows from its own save message. The link drops with the "sg" on its way
function T.a_link_cut_during_a_start_menu_save_is_saved_again_once_together()
  for _, dropped in ipairs({ "a", "b" }) do
    local w = traders(1, true)
    local forward, cut = w.relay.handle, false
    w.relay.handle = function(s, msg)
      if msg.t == "sg" and not cut then cut = true; return end
      return forward(s, msg)
    end
    w.c.a.box:set_u8("SV_STATE", mailbox.SV.ASK); w.c.b.box:set_u8("SV_STATE", mailbox.SV.ASK)
    for _ = 1, 600 do w.frames(1); if cut then break end end
    assert(cut)
    w.c[dropped]:disconnect("lost", "test")
    w.frames(3000)
    local a, b = F.var(w.env.a, Coop.SAVE_VAR), F.var(w.env.b, Coop.SAVE_VAR)
    assert(a == 3 and b == 3, dropped .. " dropped: " .. a .. " / " .. b)
  end
end

-- The link drops with the order to load ("kn") or the guest's answer to it ("kd") on its way: both games end on the loaded save
function T.a_link_cut_during_a_load_leaves_both_games_on_the_same_save()
  local V = 0x20
  for _, lost in ipairs({ "kn", "kd" }) do
    for _, dropped in ipairs({ "a", "b" }) do
      local w = pair()
      local id = first_autosave(w)
      w.frames(100)
      F.set_var(w.envA, V, 5); F.set_var(w.envB, V, 7)
      w.frames(5)
      local forward, cut = w.relay.handle, false
      w.relay.handle = function(s, msg)
        if msg.t == lost and not cut then cut = true; return end
        return forward(s, msg)
      end
      assert(w.a:cp_load(id))
      for _ = 1, 300 do w.frames(1); if cut then break end end
      assert(cut)
      w[dropped]:disconnect("lost", "test")
      w.frames(1500)
      local a, b = F.var(w.envA, V), F.var(w.envB, V)
      assert(a == 0 and b == 0, lost .. " lost, " .. dropped .. " dropped: " .. a .. " / " .. b)
    end
  end
end

-- The guest never got the order to load and leaves for good: whoever comes next without that save is not asked to load it
function T.a_load_nobody_answered_is_not_asked_of_another_guest()
  local w = pair()
  local id = first_autosave(w)
  w.frames(100)
  F.set_var(w.envA, 0x20, 5)
  w.frames(5)
  local forward, asked = w.relay.handle, 0
  w.relay.handle = function(s, msg)
    if msg.t == "kn" then asked = asked + 1; if asked == 1 then return end end
    return forward(s, msg)
  end
  assert(w.a:cp_load(id))
  for _ = 1, 300 do w.frames(1); if asked > 0 then break end end
  assert(asked == 1 and w.a.cp_load_out)
  w.b:leave(); w.frames(5)
  local envC = F.rom_env()
  envC.socket, envC.tr_auto = w.relay.socket, true
  F.game_boot(envC, 0, 9, 12, 10, 1, 1)
  envC.mem.write8(A.sGlobalScriptContextStatus, 2)
  with_states(envC, memfs())
  local c = Coop.new(envC); c:checkpoints("cp/", { fs = envC.fs })
  assert(c:join(w.a.room, "127.0.0.1")); w.b, w.envB = c, envC
  w.frames(60)
  assert(w.a.cp_pair and asked == 1 and not w.a.cp_load_out and not w.a.cp_expect, "asked " .. asked)
  assert(F.var(w.envA, 0x20) == 5, "this game stays where it was")
end

local STORY = 0x92 -- VAR_LITTLEROOT_INTRO_STATE: a story var the three games share (VAR above is each game's own)

local function trio_world(n)
  local relay = F.trio_relay()
  local none = { poll = function() end }
  local w = { env = {}, c = {} }
  for i = 1, 3 do
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 8 + 2 * i, 10, 1, 0)
    env.socket, env.tr_auto = relay.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_var(env, Coop.SAVE_VAR, n or 0)
    with_states(env, memfs())
    w.env[i], w.c[i] = env, Coop.new(env)
    w.c[i]:checkpoints("cp/", { fs = env.fs })
  end
  function w.frames(k)
    for _ = 1, k do
      for i = 1, 3 do relay.pump(w.c[i].sock or none) end
      for i = 1, 3 do w.c[i]:on_frame(); F.stub_frame(w.env[i]) end
    end
  end
  function w.vars(id)
    id = id or VAR
    return F.var(w.env[1], id) .. " " .. F.var(w.env[2], id) .. " " .. F.var(w.env[3], id)
  end
  assert(w.c[1]:host("127.0.0.1", nil, 3))
  w.frames(1)
  for s = 1, 2 do
    local c = w.c[s + 1]
    assert(c:connect("127.0.0.1"))
    c.joining = { addr = "127.0.0.1", room = w.c[1].room }
    c:install()
    c:send({ t = "join", room = w.c[1].room, seat = s })
    w.frames(3)
  end
  w.frames(Coop.CP_RETRY + 35)
  -- slot 2 with the story at 0, then the three go on to 6
  assert(w.c[1]:cp_save(2))
  w.frames(40)
  for i = 1, 3 do F.set_var(w.env[i], VAR, 6); F.set_var(w.env[i], STORY, 3) end
  w.frames(20)
  -- the host loads slot 2 and guest `v` loses its link `after` frames later, before the request gets to it
  function w.load_and_cut(v, after)
    local a = w.c[1]
    assert(a:cp_load(a.cp.idx.pairs[a.cp_pair].slots["2"].id))
    w.frames(after)
    relay.drop(w.c[v].sock)
    w.c[v]:disconnect()
    w.c[v]:gate_reconnects(true)
    w.frames(60)
  end
  function w.back(v)
    w.c[v]:reach(true)
    for _ = 1, 900 do
      if w.c[1].peers[v - 1].present then break end
      w.frames(1)
    end
    w.frames(200)
  end
  w.relay = relay
  return w
end

function T.a_guest_cut_before_a_load_reached_it_loads_when_it_is_back()
  for _, c in ipairs({ { 0, 2, 0 }, { 0, 3, 1 }, { 3, 2, 1 }, { 3, 3, 0 } }) do
    local w = trio_world(c[1])
    w.load_and_cut(c[2], c[3])
    local stays = c[2] == 2 and "0 6 0" or "0 0 6"
    assert(w.vars() == stays, "the two still here loaded: " .. w.vars())
    F.set_var(w.env[1], STORY, 1) -- what the two do meanwhile
    w.frames(60)
    w.back(c[2])
    assert(w.vars() == "0 0 0", "the three in the loaded game: " .. w.vars())
    assert(w.vars(STORY) == "1 1 1", "with what the two did since, and nothing of the story it undid: " .. w.vars(STORY))
    for i = 1, 3 do
      assert(w.c[i]:_synced() and not w.c[i].must_reload, "game " .. i .. " together, none sent back to a joint save")
    end
  end
end

function T.a_guest_that_went_on_by_itself_is_not_taken_to_the_load_it_missed()
  local w = trio_world()
  w.load_and_cut(2, 0)
  local life = w.c[2].life
  w.c[2].cp.alone_since = function() return true end
  w.back(2)
  assert(w.c[2].life == life, "it played alone: its game stays")
end

function T.a_load_missed_is_not_asked_again_once_the_host_is_in_another_game()
  local w = trio_world()
  w.load_and_cut(2, 0)
  local life = w.c[2].life
  w.c[1]:_new_life()
  w.back(2)
  assert(w.c[2].life == life, "the host left the loaded game: nobody is taken to it")
end

function T.an_older_guest_brought_to_a_load_it_missed_still_joins()
  local w = trio_world()
  local g = w.c[2]
  local tick = g._cp_tick
  g._cp_tick = function(self) -- an older game does not know the request was for it alone
    if self.cp_load_now then self.cp_load_now.only = nil end
    return tick(self)
  end
  w.load_and_cut(2, 0)
  w.back(2)
  w.frames(Coop.CP_EXPECT)
  assert(w.vars() == "0 0 0", w.vars())
  for i = 1, 3 do assert(w.c[i]:_synced() and not w.c[i].must_reload and not w.c[i].cp_expect, "game " .. i) end
end

-- A load held at the title is the host's: the same app, gone into the other's room as its guest, is not held by it for good
function T.a_load_held_as_host_does_not_hold_the_same_app_as_guest()
  local w = both_at_the_title()
  w.a:leave(); w.b:leave()
  assert(w.b:host("127.0.0.1"))
  w.frames(1)
  assert(w.a:join(w.b.room, "127.0.0.1"))
  w.frames(Coop.CP_RETRY + 60)
  assert(w.a.partner_present and not w.a.is_host, "in as the guest")
  assert(w.a.cp_hold == nil, "no load held by a guest")
  assert(w.a:_synced(), "the two are together")
end

-- Three games: the two guests loaded the save and the host's link goes with their answers on the way. It stayed in the game from
-- before the load with the other two in the loaded one, for a short cut without a word (away: how long it is cut off).
for name, away in pairs({ short = 0, long = 900 }) do
  T["a_host_cut_after_the_others_loaded_loads_too_" .. name] = function()
    local w = trio_world()
    local a, handle, lost = w.c[1], w.relay.handle, 0
    w.relay.handle = function(s, m)
      if m.t == "kd" and lost < 2 then lost = lost + 1; return end
      return handle(s, m)
    end
    assert(a:cp_load(a.cp.idx.pairs[a.cp_pair].slots["2"].id))
    for _ = 1, 90 do if lost == 2 then break end; w.frames(1) end
    assert(lost == 2 and w.vars() == "6 0 0", "both loaded, unheard: " .. w.vars())
    w.relay.drop(a.sock); a:disconnect()
    if away > 0 then a:gate_reconnects(true); w.frames(away); a:reach(true) end
    w.frames(1500)
    assert(w.vars() == "0 0 0", w.vars())
    for i = 1, 3 do assert(w.c[i]:_synced() and not w.c[i].must_reload, "game " .. i) end
  end
end

return T
