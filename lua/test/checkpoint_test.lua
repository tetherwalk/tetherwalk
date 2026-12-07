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

-- The first checkpoint of a new pair is taken as soon as both are calm, under one id in both games
local function first_autosave(w)
  w.frames(Coop.CP_RETRY + 5)
  local ea, eb = newest(w.a), newest(w.b)
  assert(w.a.cp_pair and w.a.cp_pair == w.b.cp_pair, "one pair id in both")
  assert(ea and eb and ea.id == eb.id and w.a.cp:has(ea.id) and w.b.cp:has(eb.id), "the same checkpoint in both")
  return ea.id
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
  local t1 = c.cp.idx.solo[1].t
  assert(c.cp.idx.solo[1].id == "solo-1" and t1 > 0, "filed as the solo autosave")
  assert(c:cp_save_solo() == true and c.cp:has("solo-2") and c.cp.idx.solo[1].id == "solo-2", "free: saved at once, the newest")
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

return T
