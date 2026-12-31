-- SPDX-License-Identifier: GPL-3.0-or-later

local together = require("lib.together")
local T = {}
local me = { group = 0, map = 9, x = 10, y = 10 }

function T.near_rules()
  assert(together.near(me, { group = 0, map = 9, x = 16, y = 4 }))
  assert(not together.near(me, { group = 0, map = 9, x = 17, y = 10 }))
  assert(not together.near(me, { group = 0, map = 10, x = 10, y = 10 }))
  assert(not together.near(me, { group = 1, map = 9, x = 10, y = 10 }))
  assert(not together.near(me, nil))
  assert(together.near(me, { group = 0, map = 9, x = 12, y = 10 }, 2) and not together.near(me, { group = 0, map = 9, x = 13, y = 10 }, 2))
  assert(together.near(me, { group = 0, map = 9, x = 60, y = 1 }, 0), "0: same map, any distance")
  assert(not together.near(me, { group = 0, map = 8, x = 10, y = 10 }, 0))
end

function T.gate()
  assert(together.gate_closed(me, nil, false) == 0, "without a room the game is the original")
  assert(together.gate_closed(me, nil, true) == 1)
  assert(together.gate_closed(me, { group = 0, map = 9, x = 11, y = 10 }, true) == 0)
  assert(together.gate_closed(me, { group = 0, map = 9, x = 30, y = 10 }, true) == 1)
end

-- A floor switch (Emerald's Mauville gym in small): a trigger tile whose script marks which switch is pressed, redraws the
-- floor and toggles a flag; the map's one door leads to a town whose arrival script resets both
local function u32s(v) return v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF end
local function gym()
  local rom = {}
  local mem = { read8 = function(a) return rom[a] or 0 end }
  local function put(a, ...) for i, b in ipairs({ ... }) do rom[a + i - 1] = b end end
  local invite = require("lib.invite")
  local HEADERS, GYM, TOWN = 0x08100100, 0x08100200, 0x08100300
  local SWITCH, PRESS, ARRIVE = 0x08101000, 0x08101100, 0x08101200
  put(invite.MAP_GROUPS - 8, u32s(GYM)); put(invite.MAP_GROUPS - 4, u32s(TOWN)) -- one group of two maps, its list just before
  put(invite.MAP_GROUPS, u32s(invite.MAP_GROUPS - 8)); put(invite.MAP_GROUPS + 4, u32s(invite.MAP_GROUPS)) -- gMapGroups
  put(GYM + 4, u32s(HEADERS)) -- events: no objects, one warp, one trigger, no signs
  put(HEADERS, 0, 1, 1, 0); put(HEADERS + 8, u32s(HEADERS + 0x20)); put(HEADERS + 12, u32s(HEADERS + 0x40))
  put(HEADERS + 0x20 + 6, 1, 0) -- the door: map 1 of group 0
  put(HEADERS + 0x40 + 12, u32s(SWITCH))
  put(TOWN + 8, u32s(TOWN + 0x40)); put(TOWN + 0x40, 3); put(TOWN + 0x41, u32s(ARRIVE))
  put(ARRIVE, 0x2A, 0x63, 0x00, 0x16, 0x93, 0x40, 0x00, 0x00, 0x02) -- clearflag 0x63, setvar 0x4093 0
  put(SWITCH, 0x69, 0x16, 0x93, 0x40, 0x01, 0x00, 0x05, u32s(PRESS)) -- lockall, setvar 0x4093 1, goto
  put(PRESS, 0x25, 0x8F, 0x00, 0x29, 0x63, 0x00, 0x6B, 0x02) -- special PressSwitch, setflag 0x63, releaseall, end
  return { mem = mem, put = put, switch = SWITCH, press = PRESS, arrive = ARRIVE, gym = GYM, events = HEADERS }
end

local function found(g) return require("lib.coop.puzzle").scan(g.mem, { [0x8F] = true }) end

function T.a_floor_switch_is_no_story_moment()
  local g = gym()
  local out = found(g)
  assert(out.scripts[g.switch] and out.at[g.switch] == "0.0")
  assert(out.flags[0x63] and out.vars[0x93], "what it writes is each player's own")
  assert(out.maps["0.0"].flags[0x63] and out.maps["0.0"].vars[0x93], "the pieces of that map")
end

function T.a_script_that_does_more_stays_a_story_moment()
  local function stays(change, why)
    local g = gym()
    change(g)
    assert(not found(g).scripts[g.switch], why)
  end
  stays(function(g) g.put(g.press + 6, 0x0F) end, "it says something")
  stays(function(g) g.put(g.press + 6, 0x5C) end, "a battle")
  stays(function(g) g.put(g.press + 6, 0x39) end, "a warp")
  stays(function(g) g.put(g.press + 1, 0x8D) end, "a special that may do anything")
  stays(function(g) g.put(g.press, 0x28, 0x01, 0x00) end, "it moves no piece")
  stays(function(g) g.put(g.press + 4, 0x64) end, "a flag the town does not reset")
  stays(function(g) g.put(g.arrive, 0x02) end, "nothing is reset on arrival")
  stays(function(g) g.put(g.gym + 12, u32s(g.gym + 0x80)); g.put(g.gym + 0x80, 1) end, "the map has an open edge")
  stays(function(g) g.put(g.events + 0x26, 127, 127) end, "a door that leads anywhere")
  stays(function(g) g.put(g.events + 1, 0) end, "no door out to prove the reset")
  stays(function(g) g.put(g.switch + 7, 0, 0, 0, 0) end, "a branch that cannot be read")
end

-- Whoever patches the game first (a state being loaded patches before co-op's own first try) writes the same table
function T.the_first_patch_already_leaves_the_puzzles_out()
  local puzzle, scanned = require("lib.coop.puzzle"), nil
  local apply, loader = puzzle.apply, require("lib.loader")
  local verify = loader.verify_rom
  puzzle.apply = function(mem) scanned = mem end
  loader.verify_rom = function() return true, {} end
  local mem = { read8 = function() return 0 end }
  local ok = pcall(loader.patch_rom, { mem = mem })
  puzzle.apply, loader.verify_rom = apply, verify
  assert(scanned == mem, "patch_rom builds the table with no puzzle known" .. tostring(ok))
end

-- Leaving that gym after treading a switch: the town's arrival script puts the pieces back, and that alone is no story, or the
-- door is held for the partner and a player who wants a Pokemon Center is shut in with the puzzle half done
function T.the_door_out_of_a_puzzle_is_a_plain_door()
  local follow, policy = require("lib.follow"), require("lib.flagpolicy")
  local g = gym()
  local out = found(g)
  local flags, vars = {}, {}
  local function to_town()
    local d = follow.story_warp(g.mem, g.gym, 0, 0, 0, function(i) return vars[i] or 0 end, function(i) return flags[i] or 0 end)
    return d and d.p
  end
  policy.puzzle_flags, policy.puzzle_vars = out.flags, out.vars
  local before = to_town()
  flags[0x63], vars[0x93] = 1, 1
  local trodden = to_town()
  g.put(g.arrive, 0x2A, 0x64, 0x00) -- the town also clears a flag of the story
  flags[0x64] = 1
  local story = to_town()
  policy.puzzle_flags, policy.puzzle_vars = {}, {}
  assert(before == nil, "nothing to put back")
  assert(trodden == nil, "only the puzzle to put back")
  assert(story == g.arrive, "anything else it writes is still the story")
end

function T.a_puzzle_is_left_out_of_the_table_and_of_the_live_sync()
  local loader, policy = require("lib.loader"), require("lib.flagpolicy")
  local _, all = loader.table_image()
  local first
  for _, e in ipairs(require("data.onetime")) do
    if e[3] ~= 0 then first = e break end
  end
  loader.puzzles = { [first[1]] = true }
  local _, skip = loader.table_image()
  loader.puzzles = {}
  assert(skip == all - 1)
  local flag, var = policy.live_flag(0x63), policy.live_var(0x93)
  policy.puzzle_flags, policy.puzzle_vars = { [0x63] = true }, { [0x93] = true }
  local own_flag, own_var = policy.live_flag(0x63), policy.live_var(0x93)
  local same = policy.flag(0x63) == flag and policy.var(0x93) and policy.base_var(0x93)
  policy.puzzle_flags, policy.puzzle_vars = {}, {}
  assert(flag ~= 0 and var and own_flag == 0 and not own_var and same, "live only: the story fingerprint is unchanged")
end

-- ---- the partner's pieces: whoever we put where the partner is takes them ---------------------------------------------------
local SWITCH1 = 0x0820DFF9 -- a Mauville switch (Emerald): a one-time row on flag 0x63, and a puzzle
local function bytes(n)
  local mailbox, addr, out = require("lib.mailbox"), nil, {}
  return function(env)
    addr = mailbox.ADDR + mailbox.OFF.FOLLOW
    for k = 0, n - 1 do out[#out + 1] = string.format("%02X", env.mem.read8(addr + k)) end
    return table.concat(out, " ")
  end
end

-- Host (10,10) and guest (14,10) on map 0.9, which holds a puzzle: flag 0x63 and var 0x4093. `before` runs before they meet.
local function puzzled(before, fn)
  local F, Coop = require("test.fake"), require("lib.coop")
  local puzzle, policy, loader = require("lib.coop.puzzle"), require("lib.flagpolicy"), require("lib.loader")
  local apply = puzzle.apply
  puzzle.apply = function() end
  policy.puzzle_flags, policy.puzzle_vars = { [0x63] = true }, { [0x93] = true }
  policy.puzzle_maps = { ["0.9"] = { flags = { [0x63] = true }, vars = { [0x93] = true } } }
  loader.puzzles = { [SWITCH1] = true }
  local ok, err = pcall(function()
    local relay = F.relay()
    local envA, envB = F.rom_env(), F.rom_env()
    F.game_boot(envA, 0, 9, 10, 10, 1, 0)
    F.game_boot(envB, 0, 9, 14, 10, 2, 1)
    local status = require("data.symbols").addr.sGlobalScriptContextStatus
    envA.mem.write8(status, 2); envB.mem.write8(status, 2) -- no script running
    envA.socket, envB.socket = relay.socket, relay.socket
    local w = { a = Coop.new(envA), b = Coop.new(envB), envA = envA, envB = envB }
    function w.frames(n)
      for _ = 1, n do
        relay.pump(w.a.sock or { poll = function() end }, w.b.sock or { poll = function() end })
        w.a:on_frame(); F.stub_frame(envA)
        w.b:on_frame(); F.stub_frame(envB)
      end
    end
    before(w)
    assert(w.a:host("127.0.0.1")); w.frames(1)
    assert(w.b:join(w.a.room, "127.0.0.1")); w.frames(40)
    w.a.pair.rules = { leash_tiles = 3 }
    fn(w)
  end)
  puzzle.apply, loader.puzzles = apply, {}
  policy.puzzle_flags, policy.puzzle_vars, policy.puzzle_maps = {}, {}, {}
  policy.individual = false
  assert(ok, err)
end

local function press(game, flag, var)
  game.save:write_flag(0x63, flag)
  game.save:write_var(0x93, var)
end

function T.a_jump_takes_the_partners_pieces()
  puzzled(function() end, function(w)
    press(w.b, 1, 1); w.frames(40)
    assert(w.a.save:flag(0x63) == 0 and w.a.save:var(0x93) == 0, "nothing written while each walks on their own")
    assert(w.a:go_partner())
    w.frames(2)
    local got = bytes(16)(w.envA)
    assert(got == "29 63 00 16 93 40 01 00 39 00 09 FF 0E 00 0A 00", "setflag, setvar, then the warp: " .. got)
  end)
end

function T.a_jump_drops_the_pieces_the_partner_does_not_have()
  puzzled(function(w) press(w.a, 1, 2) end, function(w) -- the partner's come with their story snapshot, no live write
    assert(w.a.save:flag(0x63) == 1 and w.a:go_partner())
    w.frames(2)
    local got = bytes(9)(w.envA)
    assert(got == "2A 63 00 16 93 40 00 00 39", "clearflag, setvar 0, then the warp: " .. got)
  end)
end

function T.a_jump_is_refused_while_the_partners_pieces_are_unknown()
  puzzled(function() end, function(w)
    w.a.pieces = nil
    assert(w.a:go_partner())
    w.frames(2)
    assert(not w.a.follow_in and bytes(1)(w.envA) == "00", "not placed there")
  end)
end

local function older_game_asks(flag)
  puzzled(function() end, function(w)
    press(w.a, flag, flag); w.frames(40)
    local sent, send = {}, w.a.send
    w.a.send = function(self, m, ...) sent[#sent + 1] = m; return send(self, m, ...) end
    w.a:_on_ls_request({ t = "zq", s = 7, p = SWITCH1, g = 0, m = 9, lt = 0, x = 14, y = 10, d = 1 })
    assert(sent[1] and sent[1].t == "zr" and sent[1].s == 7, "its switch runs alone: " .. tostring(sent[1] and sent[1].why))
    assert(not w.a.ls_in, "and nobody is walked there")
  end)
end

function T.an_older_games_switch_is_answered_when_ours_is_already_pressed() older_game_asks(1) end
function T.an_older_games_switch_is_answered_without_walking_to_it() older_game_asks(0) end

-- Pokemon Mansion's statues (kind 0): an older game asked for each press and was refused once the switch was pressed
function T.an_older_games_statue_is_answered_too()
  local loader = require("lib.loader")
  local is_service = loader.is_service
  loader.is_service = function(p) return p == SWITCH1 or is_service(p) end
  local ok, err = pcall(puzzled, function() end, function(w)
    loader.puzzles = {}
    local sent = {}
    w.a.send = function(_, m) sent[#sent + 1] = m end
    w.a:_on_ls_request({ t = "zq", s = 7, p = SWITCH1, g = 0, m = 9, lt = 0, x = 14, y = 10, d = 1 })
    assert(sent[1] and sent[1].t == "zr" and sent[1].s == 7 and not w.a.ls_in, tostring(sent[1] and sent[1].why))
    -- it takes the statue for a scene of the two: its yes/no waits for this player's answer until this game says it has no scene
    local function told(m) sent = {}; w.a:_handle(m); return sent[1] and sent[1].t == "te" and #sent == 1 end
    assert(told({ t = "tb", k = "any wait", r = 0, n = 0 }), "the older game waits at its yes/no for ever")
    w.a.scene = { state = "shared" }
    assert(not told({ t = "tb", k = "any wait", r = 0, n = 0 }), "a scene of the two waits for both")
    w.a.scene = nil
    assert(not told({ t = "tb", k = "any wait", r = 0, n = 0 }), "and the statue is behind them")
  end)
  loader.is_service = is_service
  assert(ok, err)
end

function T.the_walk_to_a_scene_takes_the_pieces_and_loads_the_map_again()
  puzzled(function() end, function(w)
    press(w.a, 1, 1); w.frames(40)
    local i = { x = 10, y = 10, d = 1 }
    local c = w.b:_ls_move(w.b.save:position(), i)
    local got = bytes(18)(w.envB)
    assert(c and i.warped and got == "29 63 00 16 93 40 01 00 39 00 09 FF 0A 00 0A 00 27 02", got)
    press(w.b, 1, 1) -- the script ran: there, facing the reload's way
    w.envB.mem.write8(w.b.save:sb1(), 10)
    local turn = w.b:_ls_move(w.b.save:position(), i)
    assert(turn and bytes(1)(w.envB) ~= "29", "then only the turn")
  end)
end

-- A story flag that is shared when the story is, to see that nothing but the pieces travels in "individual"
local function story_flag()
  local policy = require("lib.flagpolicy")
  for id = 0x100, 0x400 do if policy.base(id) == 1 then return id end end
  error("no shared flag")
end

local function individual(w)
  w.a.pair.rules = { leash_tiles = 3, free_mode = true }
  w.frames(40)
  assert(require("lib.flagpolicy").individual)
end

function T.a_jump_in_individual_takes_the_pieces_pressed_since_the_join()
  puzzled(function() end, function(w)
    individual(w)
    local sent, send = {}, w.b.send
    w.b.send = function(self, m, ...)
      if m.t == "flags" then sent[#sent + 1] = m end
      return send(self, m, ...)
    end
    w.b.save:write_flag(story_flag(), 1)
    press(w.b, 1, 1); w.frames(40)
    local ids = {}
    for _, m in ipairs(sent) do
      for _, c in ipairs(m.f) do ids[#ids + 1] = "f" .. c[1] end
      for _, c in ipairs(m.v) do ids[#ids + 1] = "v" .. c[1] end
    end
    assert(table.concat(ids, " ") == "f99 v147", "only the pieces travel: " .. table.concat(ids, " "))
    assert(w.a.save:flag(0x63) == 0 and w.a.save:var(0x93) == 0 and w.a.save:flag(story_flag()) == 0, "nothing written")
    assert(w.a:go_partner())
    w.frames(2)
    local got = bytes(9)(w.envA)
    assert(got == "29 63 00 16 93 40 01 00 39", "their pieces of now: " .. got)
  end)
end

-- a build that does not send its pieces in "individual": its story snapshot is the only word on them, and an old one
local function older_partner(w)
  local send = w.b.send
  w.b.send = function(self, m, ...)
    if m.t == "state" then m.pz = nil end
    return send(self, m, ...)
  end
end

function T.in_individual_an_older_partners_pieces_are_not_trusted()
  puzzled(older_partner, function(w)
    individual(w)
    assert(w.a:go_partner())
    w.frames(2)
    assert(not w.a.follow_in and bytes(1)(w.envA) == "00", "not placed there")
  end)
end

function T.a_partners_pieces_go_with_its_game()
  puzzled(function() end, function(w)
    press(w.b, 1, 1); w.frames(40)
    assert(w.a.pieces[0].f[0x63] == 1)
    w.a:_partner_game_left(nil, w.a.peer_hi)
    assert(not (w.a.pieces and w.a.pieces[0]), "what the next game holds is not known yet")
  end)
end

-- Saved games for the two: a state is a copy of the RAM (as in lua/test/checkpoint_test.lua)
local function saves(w)
  local F, Coop = require("test.fake"), require("lib.coop")
  for _, p in ipairs({ { w.a, w.envA }, { w.b, w.envB } }) do
    local c, env, files = p[1], p[2], {}
    env.tr_auto = true
    F.set_var(env, Coop.SAVE_VAR, 0)
    local fs = { read = function(n) return type(files[n]) == "string" and files[n] or nil end,
      write = function(n, d) files[n] = d; return true end, remove = function(n) files[n] = nil end,
      rename = function(a, b) if files[a] == nil then return false end files[b], files[a] = files[a], nil; return true end,
      exists = function(n) return files[n] ~= nil end }
    env.state_save = function(path)
      local snap = {}
      for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then snap[a] = v end end
      files[path] = snap
      return true
    end
    env.state_load = function(path)
      local snap = files[path]
      if type(snap) ~= "table" then return false end
      for a in pairs(env.mem.bytes) do if a < 0x08000000 then env.mem.bytes[a] = nil end end
      for a, v in pairs(snap) do env.mem.bytes[a] = v end
      return true
    end
    c:checkpoints("cp/", { fs = fs })
  end
end

-- A joint load: the guest loads first and says so, then the host. The new game's "hi" and story snapshot reach the host either
-- before it loads (`held` = "load": its load waits) or after it ("news": they wait), and `seen` tells which happened.
local function load_slot(w, held)
  local seen, wait = {}, {}
  local tick, load, handle = w.a._cp_tick, w.a._cp_do_load, w.a._handle
  local frames = held == "load" and 8 or 0
  w.a._cp_tick = function(self)
    local now = self.cp_load_now
    if now and frames > 0 then
      frames, self.cp_load_now = frames - 1, nil
      tick(self)
      self.cp_load_now = now
      return
    end
    return tick(self)
  end
  w.a._cp_do_load = function(self, ...) seen[#seen + 1] = "load"; return load(self, ...) end
  w.a._handle = function(self, msg)
    if held == "news" and not seen[1] and self.cp_load_out == nil and self.cp_load_now and (msg.t == "hi" or msg.t == "state") then
      wait[#wait + 1] = msg
      return
    end
    if msg.t == "state" then seen[#seen + 1] = "state" end
    return handle(self, msg)
  end
  if held == "news" then
    w.a._cp_tick = function(self)
      tick(self)
      if seen[1] and #wait > 0 then
        local list = wait
        wait = {}
        for _, msg in ipairs(list) do self:_handle(msg) end
      end
    end
  end
  local slot = w.a.cp.idx.pairs[w.a.cp_pair].slots["1"].id
  assert(w.a:cp_load(slot))
  w.frames(60)
  w.a._cp_tick, w.a._cp_do_load, w.a._handle = tick, load, handle
  return table.concat(seen, " ")
end

local function jump_after_load(mode, held)
  puzzled(saves, function(w)
    if mode == "individual" then individual(w) end
    w.frames(require("lib.coop").CP_RETRY + 5)
    press(w.a, 0, 3); press(w.b, 1, 1); w.frames(40)
    assert(w.a:cp_save(1)); w.frames(30)
    press(w.a, 1, 4); press(w.b, 0, 2); w.frames(40) -- the games that are left
    local order = load_slot(w, held)
    assert(order:match(held == "load" and "^state.*load" or "^load.*state"), "the order: " .. order)
    assert(w.b.save:var(0x93) == 1 and w.a.save:var(0x93) == 3, "both loaded")
    for _, p in ipairs({ { w.a, w.envA, "29 63 00 16 93 40 01 00 39" }, { w.b, w.envB, "2A 63 00 16 93 40 03 00 39" } }) do
      assert(p[1]:go_partner())
      w.frames(2)
      local got = bytes(9)(p[2])
      assert(got == p[3], (p[1] == w.a and "host" or "guest") .. ": " .. got)
      w.frames(400)
    end
  end)
end

function T.a_jump_after_a_load_takes_the_loaded_games_pieces() jump_after_load("together", "news") end
function T.a_partners_loaded_pieces_heard_before_our_own_load_stay() jump_after_load("together", "load") end
function T.in_individual_a_jump_after_a_load_takes_the_loaded_games_pieces() jump_after_load("individual", "news") end
function T.in_individual_the_loaded_pieces_heard_before_our_own_load_stay() jump_after_load("individual", "load") end

-- Loaded, and the partner's new game has not told its pieces: what its old game told is not used. `quiet` names the messages of
-- the new game that never come; `held`: its "hi" comes before this game's own load
local function left_games_pieces_go(quiet, held)
  puzzled(saves, function(w)
    w.frames(require("lib.coop").CP_RETRY + 5)
    press(w.b, 1, 1); w.frames(40)
    assert(w.a:cp_save(1)); w.frames(30)
    press(w.b, 0, 2); w.frames(40)
    local send = w.b.send
    w.b.send = function(self, m, ...) if quiet[m.t] and self.cp_loaded_at then return true end return send(self, m, ...) end
    local tick, frames = w.a._cp_tick, held and 8 or 0
    w.a._cp_tick = function(self)
      local now = self.cp_load_now
      if now and frames > 0 then
        frames, self.cp_load_now = frames - 1, nil
        tick(self)
        self.cp_load_now = now
        return
      end
      return tick(self)
    end
    local slot = w.a.cp.idx.pairs[w.a.cp_pair].slots["1"].id
    assert(w.a:cp_load(slot))
    w.frames(60)
    assert(w.a.cp_loaded_at and w.b.cp_loaded_at, "both loaded")
    assert(not (w.a.pieces and w.a.pieces[0] and w.a.pieces[0].v[0x93]), "nothing of the game left")
  end)
end

function T.after_a_load_the_left_games_pieces_are_not_used_before_the_new_one_greets()
  left_games_pieces_go({ hi = true, state = true })
end
function T.a_greeting_heard_before_our_own_load_drops_the_left_games_pieces() left_games_pieces_go({ state = true }, true) end

-- The host's jump now takes these pieces
local function takes(w, flag, var, what)
  local mailbox = require("lib.mailbox")
  w.envA.mem.write8(mailbox.ADDR + mailbox.OFF.FOLLOW, 0) -- not what an earlier jump left there
  w.a.pending, w.a.follow_in = nil, nil -- the fake game runs no warp: an earlier jump is over, its controls given back
  local A = require("data.symbols").addr
  w.envA.mem.write8(A.sLockFieldControls, 0)
  w.envA.mem.write8(A.sGlobalScriptContextStatus, 2)
  assert(w.a:go_partner(), what)
  w.frames(2)
  -- this game's own are 0 and 0: only what differs is written
  local want = (flag == 1 and "29 63 00 " or "") .. string.format("16 93 40 %02X 00 39", var)
  local got = bytes(flag == 1 and 9 or 6)(w.envA)
  assert(got == want, what .. ": " .. got)
end

function T.switching_the_story_setting_inside_the_gym_keeps_the_pieces_true()
  puzzled(function() end, function(w)
    local policy = require("lib.flagpolicy")
    press(w.b, 1, 1); w.frames(40)
    individual(w)
    takes(w, 1, 1, "pressed before the switch to individual")
    press(w.b, 0, 2); w.frames(40)
    takes(w, 0, 2, "pressed in individual")
    w.a.pair.rules = { leash_tiles = 3 }; w.frames(40)
    assert(policy.individual, "together waits while the last switches differ: the var counts in the story digest")
    takes(w, 0, 2, "together asked for and waiting")
    press(w.a, 0, 2); w.frames(40)
    w.a.pair.rules = { leash_tiles = 3 }; w.frames(40) -- it was refused above: asked for again
    assert(not policy.individual, "the same switch in both: together")
    press(w.b, 1, 3); w.frames(40)
    takes(w, 1, 3, "pressed in together again")
    assert(w.a.save:flag(0x63) == 0 and w.a.save:var(0x93) == 2, "this game's own are untouched")
  end)
end

-- The partner resets and continues an older save: what the game it left had pressed is not used, the older one's is
local function partner_goes_back(mode)
  puzzled(function(w) w.envA.tr_auto, w.envB.tr_auto = true, true end, function(w) -- the wait for the partner is answered
    local F, mailbox = require("test.fake"), require("lib.mailbox")
    local A = require("data.symbols").addr
    if mode == "individual" then individual(w) end
    press(w.b, 1, 3); w.frames(40)
    assert(w.a.pieces[0].v[0x93] == 3, "told before the reset")
    local m = w.envB.mem
    m.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0)
    m.write32(A.gMain, A.CB1_Overworld | 1)
    m.write32(A.gMain + 4, 0) -- the title screen
    w.envB.reset = nil
    w.frames(60)
    assert(not (w.a.pieces and w.a.pieces[0] and w.a.pieces[0].v[0x93]), "nothing of the game left")
    press(w.b, 0, 2) -- what the older save holds
    F.set_var(w.envB, require("lib.coop").SAVE_VAR, 0)
    m.write32(A.gMain + 4, A.CB2_Overworld | 1) -- CONTINUE
    w.frames(400)
    takes(w, 0, 2, "the older game's")
  end)
end

function T.a_jump_after_the_partner_went_back_takes_the_older_pieces() partner_goes_back("together") end
function T.in_individual_a_jump_after_the_partner_went_back_takes_the_older_pieces() partner_goes_back("individual") end

-- ---- a door the partner opened (lib/coop/doors.lua) ------------------------------------------------------------------------
-- A small floor with one door of two tiles (1,1)-(2,1), open on the map itself: its load script shuts it while flag 0x64 is unset,
-- as Silph Co.'s do
local DOOR, WALL = 0x64, 0x0C00
local AT = { x = 0, y = 2 }
local function floor()
  local follow, A = require("lib.follow"), require("data.symbols").addr
  local bytes, H = {}, A.gMapHeader
  local LAYOUT, MAP, SCRIPTS, LOAD, SHUT, GRID = 0x08200000, 0x08200100, 0x08200200, 0x08200300, 0x08200400, 0x02030000
  local mem = { read8 = function(a) return bytes[a] or 0 end, write8 = function(a, v) bytes[a] = v end }
  mem.readRange = function(at, n)
    local out = {}
    for i = 1, n do out[i] = string.char(bytes[at + i - 1] or 0) end
    return table.concat(out)
  end
  local function put(a, ...) for i, b in ipairs({ ... }) do bytes[a + i - 1] = b end end
  local function script(a, s) put(a, s:byte(1, -1)) end
  put(H, u32s(LAYOUT)); put(H + 8, u32s(SCRIPTS))
  put(LAYOUT, u32s(4)); put(LAYOUT + 4, u32s(3)); put(LAYOUT + 12, u32s(MAP))
  put(SCRIPTS, 1, u32s(LOAD))
  put(A.sGlobalScriptContextStatus, 2) -- no script runs
  local side = 4 + 2 * follow.MAP_OFFSET + 1
  put(follow.BACKUP_LAYOUT, u32s(side)); put(follow.BACKUP_LAYOUT + 4, u32s(3 + 2 * follow.MAP_OFFSET)); put(follow.BACKUP_LAYOUT + 8, u32s(GRID))
  local f = { mem = mem, put = put, script = script, load = LOAD, shut = SHUT, h = H, flags = {}, vars = {} }
  local function cell(x, y) return GRID + ((y + follow.MAP_OFFSET) * side + x + follow.MAP_OFFSET) * 2 end
  function f.set(x, y, v) put(cell(x, y), v & 0xFF, v >> 8) end
  function f.get(x, y) return bytes[cell(x, y)] | bytes[cell(x, y) + 1] << 8 end
  for y = 0, 2 do for x = 0, 3 do
    put(MAP + (y * 4 + x) * 2, 0x10, 0x30) -- metatile 0x10 at elevation 3
    f.set(x, y, 0x3010)
  end end
  script(LOAD, string.pack("<BI2BBI4B", 0x2B, DOOR, 0x07, 0, SHUT, 0x02)) -- checkflag, call_if unset, end
  script(SHUT, string.pack("<BI2I2I2I2BI2I2I2I2B", 0xA2, 1, 1, 0x35, 1, 0xA2, 2, 1, 0x34, 1, 0x03))
  function f.flag(id) return f.flags[id] or 0 end
  function f.var(i) return f.vars[i] or 0 end
  -- the game's own setmetatile, for the script the client leaves in the mailbox
  function f.run(at)
    local special
    while bytes[at] ~= 0x02 do
      if bytes[at] == 0xA2 then
        local v = {}
        for i = 0, 3 do v[i] = bytes[at + 1 + i * 2] | bytes[at + 2 + i * 2] << 8 end
        f.set(v[0], v[1], f.get(v[0], v[1]) & 0xF000 | v[2] | (v[3] ~= 0 and WALL or 0))
        at = at + 9
      else assert(bytes[at] == 0x25); special = bytes[at + 1]; at = at + 3 end
    end
    return special
  end
  return f
end

local function client(f)
  local Coop = require("lib.coop.common").Coop
  require("lib.coop")
  local c = setmetatable({ env = { mem = f.mem, log = function() end }, free = true }, { __index = Coop })
  c.save = { flag = function(_, id) return f.flag(id) end, var = function(_, i) return f.var(i) end,
    write_flag = function(_, id, v) f.flags[id] = v end, write_var = function(_, i, v) f.vars[i] = v end }
  c._free_for_pair = function(self) return self.free end
  return c
end

function T.a_door_the_partner_opens_is_drawn_here_too()
  local f = floor()
  local c = client(f)
  f.set(1, 1, 0x3000 | WALL | 0x35); f.set(2, 1, 0x3000 | WALL | 0x34)
  c:_io().write_flag(DOOR, 1)
  c.free = false
  assert(c:_door_cmd(AT) == nil, "not while this player is busy")
  c.free = true
  local cmd = assert(c:_door_cmd(AT), "the partner's door stays shut here")
  assert(f.run(cmd.go) == 0x91, "the map is drawn again")
  assert(f.get(1, 1) == 0x3010 and f.get(2, 1) == 0x3010, "the map's own tiles, at their elevation")
  assert(c:_door_cmd(AT) == nil and c.doors == nil, "once")
end

function T.a_door_that_is_open_already_is_left_alone()
  local f = floor()
  local c = client(f)
  c:_io().write_flag(DOOR, 1) -- this player's own script had just drawn it
  assert(c:_door_cmd(AT) == nil and c.doors == nil)
  f.flags[DOOR] = 0; f.set(1, 1, 0x3000 | WALL | 0x35); f.set(2, 1, 0x3000 | WALL | 0x34)
  c:_io().write_flag(DOOR + 1, 1)
  assert(c:_door_cmd(AT) == nil and c.doors == nil, "another flag opens nothing")
  c:_io().write_flag(DOOR, 1)
  f.script(f.h, string.pack("<I4", 0x08200080)) -- another map by now
  assert(c:_door_cmd(AT) == nil and c.doors == nil, "that map drew itself on arrival")
end

function T.a_busy_stub_is_asked_again_and_a_door_that_never_opens_is_given_up()
  local f = floor()
  local c = client(f)
  f.set(1, 1, 0x3000 | WALL | 0x35); f.set(2, 1, 0x3000 | WALL | 0x34)
  c:_io().write_flag(DOOR, 1)
  assert(c:_door_cmd(AT) and c:_door_cmd(AT), "again while the tiles are not there")
  local n = 2
  while c:_door_cmd(AT) do n = n + 1; assert(n < 100) end
  assert(c.doors == nil)
end

-- A switch the partner presses (Pokemon Mansion's statues) moves walls about: the ones it brings are drawn too, but never round this
-- player. The floor here: the switch shuts (1,1) and (2,1), so (1,0) and (2,0) stay joined only by the sides.
local EVENTS, WARPS, SIGNS, PEOPLE = 0x08200500, 0x08200540, 0x08200580, 0x082005C0
local TILES, ATTRS, STAIRS = 0x08200800, 0x08200900, 0x61 -- the floor's tileset; every tile of the map itself is a ladder, 0x11 is plain
local function switched(body)
  local loader = require("lib.loader")
  local is_flag, is_service = loader.is_switch_flag, loader.is_service
  loader.is_switch_flag = function(id) return id == DOOR end
  loader.is_service = function(p) return p == 0x08200700 end
  local f = floor()
  f.flags[DOOR] = 1
  local K = require("data.symbols").const
  f.put(0x08200010, u32s(TILES)); f.put(TILES + K.TILESET_ATTRS, u32s(ATTRS)); f.put(ATTRS + 0x10 * K.METATILE_ATTR_BYTES, STAIRS)
  f.put(f.h + 4, u32s(EVENTS)); f.put(EVENTS + 8, u32s(WARPS)); f.put(EVENTS + 16, u32s(SIGNS))
  local ok, err = pcall(body, f, client(f))
  loader.is_switch_flag, loader.is_service = is_flag, is_service
  assert(ok, err)
end

function T.the_walls_of_the_partners_switch_are_drawn_once_this_player_is_clear_of_them()
  switched(function(f, c)
    f.put(EVENTS + 1, 1); f.put(WARPS, 0, 0, 0, 0) -- stairs at 0,0
    c:_io().write_flag(DOOR, 0)
    assert(c:_door_cmd({ x = 1, y = 1 }) == nil and c.doors, "not on the player")
    assert(c:_door_cmd({ x = 1, y = 2 }) == nil and c.doors, "nor where a step may have begun")
    assert(f.get(1, 1) == 0x3010, "nothing moved")
    local cmd = assert(c:_door_cmd({ x = 0, y = 2 }), "the walls are drawn once the player is away")
    f.run(cmd.go)
    assert(f.get(1, 1) == 0x3000 | WALL | 0x35 and f.get(2, 1) == 0x3000 | WALL | 0x34)
    assert(c:_door_cmd({ x = 0, y = 2 }) == nil and c.doors == nil, "once")
    c:_io().write_flag(DOOR, 1)
    f.run(assert(c:_door_cmd({ x = 0, y = 2 }), "pressed back").go)
    assert(f.get(1, 1) == 0x3010 and f.get(2, 1) == 0x3010)
  end)
end

function T.the_partners_switch_never_shuts_this_player_in()
  switched(function(f, c)
    -- the stairs at 0,1; from 3,1 the only way there is through the two tiles the switch shuts
    f.put(EVENTS + 1, 1); f.put(WARPS, 0, 0, 1, 0)
    for x = 0, 3 do for y = 0, 2, 2 do f.set(x, y, 0x3010 | WALL) end end
    f.set(3, 0, 0x3010)
    local here = { x = 3, y = 0 }
    c:_io().write_flag(DOOR, 0)
    for _ = 1, 50 do assert(c:_door_cmd(here) == nil and c.doors, "the way out stays") end
    c:_io().write_flag(DOOR, 1)
    assert(c:_door_cmd(here) == nil and c.doors == nil, "the partner pressed it back: nothing to draw")
    c:_io().write_flag(DOOR, 0)
    assert(c:_door_cmd(here) == nil and c.doors, "shut in again")
    f.put(EVENTS + 3, 1); f.put(SIGNS, 3, 0, 0, 0, 0, 0, 0, 0, u32s(0x08200700)) -- read from 3,1
    c:_io().write_flag(DOOR, 1); c:_io().write_flag(DOOR, 0)
    assert(c:_door_cmd(here), "a switch in the room is a way out")
  end)
end

-- Mansion 2F: the only warp of the room round (19,16) is where a hole of 3F lands, plain floor that takes nobody anywhere
function T.where_a_hole_lands_is_no_way_out_of_the_partners_walls()
  switched(function(f, c)
    f.put(EVENTS + 1, 1); f.put(WARPS, 3, 0, 1, 0)
    for x = 0, 3 do for y = 0, 2, 2 do f.set(x, y, 0x3010 | WALL) end end
    f.set(3, 0, 0x3010)
    f.set(3, 1, 0x3011)
    c:_io().write_flag(DOOR, 0)
    assert(c:_door_cmd({ x = 3, y = 0 }) == nil and c.doors, "shut in with a landing spot")
    f.set(3, 1, 0x3010) -- the same event on stairs
    c:_io().write_flag(DOOR, 1); c:_io().write_flag(DOOR, 0)
    assert(c:_door_cmd({ x = 3, y = 0 }), "stairs are a way out")
  end)
end

-- One script holds 6 tiles and a floor of the Mansion has up to 25: the partner may press again between two of them
function T.a_switch_pressed_back_while_its_walls_are_half_drawn_takes_them_back()
  local doors = require("lib.coop.doors")
  local per = doors.PER_SCRIPT
  doors.PER_SCRIPT = 1
  local ok, err = pcall(switched, function(f, c)
    f.put(EVENTS + 1, 1); f.put(WARPS, 0, 0, 0, 0)
    c:_io().write_flag(DOOR, 0)
    f.run(assert(c:_door_cmd(AT)).go)
    assert(f.get(1, 1) & WALL ~= 0 and f.get(2, 1) == 0x3010, "half of it")
    c:_io().write_flag(DOOR, 1)
    f.run(assert(c:_door_cmd(AT), "the half that was drawn stays for good").go)
    assert(f.get(1, 1) == 0x3010 and f.get(2, 1) == 0x3010, "the floor as the switch says")
    assert(c:_door_cmd(AT) == nil and c.doors == nil, "once")
    for _ = 1, 60 do -- however often it is pressed meanwhile, never given up
      c:_io().write_flag(DOOR, 0); f.run(assert(c:_door_cmd(AT)).go)
      c:_io().write_flag(DOOR, 1); c:_io().write_flag(DOOR, 0)
      f.run(assert(c:_door_cmd(AT)).go)
      assert(f.get(1, 1) & WALL ~= 0 and f.get(2, 1) & WALL ~= 0)
      c:_io().write_flag(DOOR, 1); f.run(assert(c:_door_cmd(AT)).go)
      c:_io().write_flag(DOOR, 0); c:_io().write_flag(DOOR, 1)
      f.run(assert(c:_door_cmd(AT)).go)
      assert(f.get(1, 1) == 0x3010 and f.get(2, 1) == 0x3010)
    end
  end)
  doors.PER_SCRIPT = per
  assert(ok, err)
end

-- Radical Red's Mansion 3F has a door in the room the statue shuts, with a person standing on it until their own story is done
function T.a_door_somebody_stands_on_is_no_way_out_of_the_partners_walls()
  switched(function(f, c)
    f.put(EVENTS + 1, 1); f.put(WARPS, 3, 0, 1, 0) -- stairs at 3,1, on this player's side of the walls
    for x = 0, 3 do for y = 0, 2, 2 do f.set(x, y, 0x3010 | WALL) end end
    f.set(3, 0, 0x3010)
    f.put(EVENTS, 1); f.put(EVENTS + 4, u32s(PEOPLE)); f.put(PEOPLE + 4, 3, 0, 1, 0)
    c:_io().write_flag(DOOR, 0)
    assert(c:_door_cmd({ x = 3, y = 0 }) == nil and c.doors, "the stairs are taken")
    f.put(PEOPLE + 4, 2) -- they stand elsewhere
    c:_io().write_flag(DOOR, 1); c:_io().write_flag(DOOR, 0)
    assert(c:_door_cmd({ x = 3, y = 0 }), "free stairs are a way out")
  end)
end

function T.a_wall_that_is_no_switchs_still_waits_for_the_next_load()
  local f = floor()
  local c = client(f)
  f.flags[DOOR] = 1
  c:_io().write_flag(DOOR, 0)
  assert(c:_door_cmd(AT) == nil and c.doors == nil and f.get(1, 1) == 0x3010)
end

-- The stub starts a script only over free controls (patches/coop_field.h CMD_SCENE), and this client holds them while a story scene
-- waits for the partner: the door between the two is drawn then, or the wait never ends
function T.a_door_is_drawn_while_this_client_holds_the_controls()
  local A = require("data.symbols").addr
  local loader = require("lib.loader")
  local f = floor()
  local c = client(f)
  c._free_for_pair, c.holding = nil, true -- the client's own
  c.save.overworld = function() return true end
  c._paused = function() return false end
  c.pair, c.trade = { busy = function() return false end }, { busy = function() return false end, replaying = function() return false end }
  c.box = { u8 = function() return 0 end }
  local was = loader.installed
  loader.installed = function() return true end
  local ok, err = pcall(function()
    f.set(1, 1, 0x3000 | WALL | 0x35); f.set(2, 1, 0x3000 | WALL | 0x34)
    c:_io().write_flag(DOOR, 1)
    f.mem.write8(A.sLockFieldControls, 1)
    f.mem.write8(A.sGlobalScriptContextStatus, 1) -- a warp of ours on its way out: its script waits in the same bytes
    assert(c:_door_cmd(AT) == nil and c.doors, "not over a script that waits")
    f.mem.write8(A.sGlobalScriptContextStatus, 2)
    local cmd = assert(c:_door_cmd(AT), "the door waits for the scene and the scene for the door")
    assert(f.mem.read8(A.sLockFieldControls) == 0, "the stub finds them free")
    -- a story scene of this player's own begins as the stub answers "busy": the door does not take it for its own
    local cleared
    c.pending, c.scene_seq, c.flags_held, c.ql_held, c.frame = cmd, 4, {}, {}, 1
    c.box.idle = function() return true end
    c.box.u8 = function(_, k) return k == "CMD_RESULT" and 1 or 0 end
    c.box.u32 = function() return 5 end
    c._invite_clear = function(_, why) cleared = why end
    c:_stub_collect_result()
    c:_scene_watch()
    assert(cleared == "start", "the partner's invitation to that scene is over")
  end)
  loader.installed = was
  assert(ok, err)
end

function T.nothing_shuts_around_a_player()
  local doors = require("lib.coop.doors")
  local f = floor()
  local function drawn() return doors.drawn(f.mem, f.load, f.flag, f.var) end
  local shut = drawn()
  f.flags[DOOR] = 1
  local open = drawn()
  assert(next(open) == nil and #doors.opened(f.mem, f.h, shut, open) == 2)
  assert(#doors.opened(f.mem, f.h, { [3] = WALL | 0x40 }, { [3] = WALL | 0x41 }) == 1, "a cabin door is a wall before and after")
  assert(doors.opened(f.mem, f.h, open, shut) == nil, "a door that shuts waits for the next load")
  assert(doors.opened(f.mem, f.h, shut, { [0 | 0 << 16] = WALL | 0x35 }) == nil, "and so does a switch that opens one and shuts another")
  f.set(1, 1, 0x3055) -- a way this player's own script made there, whatever the load script would draw
  assert(#doors.missing(f.mem, { { 1, 1, WALL | 0x41 }, { 2, 1, 0x10 } }) == 0, "nor a tile that is open on the live map")
end

function T.a_load_script_is_read_by_the_game_s_rules()
  local doors = require("lib.coop.doors")
  local K = require("data.symbols").const
  local f = floor()
  local function shuts(s)
    f.script(f.load, s)
    local t = doors.drawn(f.mem, f.load, f.flag, f.var)
    return t and next(t) ~= nil
  end
  local function call(cond) return string.pack("<BBI4B", 0x07, cond, f.shut, 0x02) end
  f.flags[K.TRAINER_FLAGS_START + 5] = 1
  assert(shuts(string.pack("<BI2", 0x60, 5) .. call(1)) and not shuts(string.pack("<BI2", 0x60, 6) .. call(1)), "a beaten guard")
  f.vars[0x64] = 100
  local function against(v) return string.pack("<BI2I2", 0x21, 0x4064, v) end
  assert(shuts(against(100) .. call(1)) and not shuts(against(100) .. call(5)), "equal, not equal")
  assert(shuts(against(200) .. call(0)) and not shuts(against(200) .. call(4)), "less, at least")
  assert(shuts(against(50) .. call(2)) and not shuts(against(50) .. call(3)), "greater, at most")
  assert(shuts(string.pack("<BI2I2BI2I2BI2I2", 0x16, 0x4001, 1, 0x17, 0x4001, 1, 0x21, 0x4001, 2) .. call(1)), "a count it keeps itself")
  assert(shuts(string.pack("<BI2I2", 0x21, 0x4001, 0) .. call(1)) == nil, "a temporary var it did not set is not the story's")
  assert(shuts(string.pack("<BI2", 0x25, 0x8F) .. call(1)) == nil, "a special may do anything: left to the next load")
end

return T
