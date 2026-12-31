-- SPDX-License-Identifier: GPL-3.0-or-later

-- NPC sync, (lib/npcs.lua): the pure parts (diff, plan, queue, templates) and two
-- fake games (test/fake.lua: the stub's ring, busy list and refusal) wired to each other message by message.
local F = require("test.fake")
local npcs = require("lib.npcs")
local mailbox = require("lib.mailbox")
local partner = require("lib.partner")
local json = require("lib.json")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local NPC = mailbox.NPC
local T = {}

local WANDER, SHUTTLE, LOOK, STATIC, COPY = 0x02, 0x1B, 0x01, K.MT_FACE_DOWN, 0x35
local OWN_FLAG = 0x20 -- a per-player flag in these tests
local OWN_SCRIPT = 0x08123456 -- each player's own script (kind 3: a pick's ball) in these tests
local STATUS, LOCK = A.sGlobalScriptContextStatus, A.sLockFieldControls

-- the default map: a walker (1), a shuttle (2), a static (3), a copy-player (4), a walker hidden by a per-player flag (5), a
-- look-around NPC in front of the player (7)
local TPL = { { 1, WANDER }, { 2, SHUTTLE }, { 3, STATIC }, { 4, COPY }, { 5, WANDER, OWN_FLAG }, { 6, WANDER }, { 7, LOOK } }
-- { slot, local id, x, y, facing, type }; nobody holds 6 (the hand-over tests spawn it)
local OBJS = { { 2, 1, 5, 5, 1, WANDER }, { 3, 2, 8, 5, 1, SHUTTLE }, { 4, 3, 12, 5, 1, STATIC }, { 5, 4, 3, 3, 1, COPY },
  { 6, 5, 6, 8, 1, WANDER }, { 7, 7, 10, 11, 2, LOOK } }

-- One fake game on map 0:9, the player at (10, 10) facing down. opts.skip: local ids it does not hold.
local function game(host, opts)
  opts = opts or {}
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.mem.write8(STATUS, 2)
  F.npc_map(env, opts.tpl or TPL)
  for _, o in ipairs(opts.objs or OBJS) do
    if not (opts.skip and opts.skip[o[2]]) then F.npc_add(env, o[1], o[2], 0, 9, o[3], o[4], o[5], o[6]) end
  end
  local g = { env = env, mem = env.mem, box = mailbox.new(env.mem), s = npcs.new(), host = host, frame = 0, out = {},
    refused = 0, on = true, paused = false, saving = false, ours = false, group = 0, map = 9 }
  function g.tick(over)
    g.frame = g.frame + 1
    local ctx = { frame = g.frame, host = g.host, pos = { group = g.group, map = g.map, x = 10, y = 10, dir = 1 }, mem = g.mem,
      box = g.box, on = g.on, field = not g.battle, paused = g.paused, saving = g.saving, script = g.mem.read8(STATUS) ~= 2, ours = g.ours, asking = g.asking,
      free = function(from) return g.free_since and g.free_since[from or 0] end,
      per_player = function(f) return f == OWN_FLAG end,
      own_script = function(a) return a == OWN_SCRIPT end,
      talk_check = function(objs) return g.talking end,
      refused = function() g.refused = g.refused + 1 end }
    for k, v in pairs(over or {}) do ctx[k] = v end
    for _, m in ipairs(g.s:tick(ctx)) do g.out[#g.out + 1] = json.decode(json.encode(m)) end
    if not g.battle then F.npc_frame(env) end -- in a battle the stub's overworld hook does not run
  end
  return g
end

-- delivers what `from` sent to `to` (in order, through JSON like the relay)
local function deliver(from, to)
  local out = from.out
  from.out = {}
  for _, m in ipairs(out) do
    if m.t == "nm" or m.t == "ns" then to.s:on_message(m.t, m, to.host, to.frame)
    else to.s:on_talk(m.t, m, { frame = to.frame, box = to.box, mem = to.mem }) end
  end
  return out
end

local function run(h, g, n, each)
  for i = 1, n do
    if each then each(i) end
    h.tick(); g.tick()
    deliver(h, g); deliver(g, h)
  end
end

local function same(a, b, lid)
  local x, y = F.npc_obj(a.env, lid), F.npc_obj(b.env, lid)
  return x and y and x.x == y.x and x.y == y.y and x.d == y.d
end

local function is_face(t) for _, v in pairs(F.NPC_FACE_MT) do if v == t then return true end end return false end

-- ---- pure parts ----------------------------------------------------------------------------------------------------------

function T.diff_lists_changed_objects_in_order()
  local prev = { [3] = { x = 1, y = 1, d = 1 }, [1] = { x = 5, y = 5, d = 1 }, [2] = { x = 0, y = 0, d = 2 } }
  local cur = { [3] = { x = 1, y = 2, d = 1 }, [1] = { x = 5, y = 5, d = 3 }, [2] = { x = 0, y = 0, d = 2 }, [9] = { x = 1, y = 1, d = 1 } }
  local d = npcs.diff(prev, cur)
  assert(#d == 2 and d[1][1] == 1 and d[1][4] == 3 and d[2][1] == 3 and d[2][3] == 2, json.encode(d))
end

function T.queue_drops_repeats_and_keeps_the_newest()
  local q = {}
  npcs.push(q, 1, 1, 1); npcs.push(q, 1, 1, 1)
  assert(#q == 1)
  for i = 1, npcs.QUEUE_MAX + 5 do npcs.push(q, i + 1, 1, 1) end
  assert(#q == npcs.QUEUE_MAX and q[#q].x == npcs.QUEUE_MAX + 6)
end

function T.plan_walks_runs_places_and_turns()
  local copy = { x = 5, y = 5, d = 1 }
  local q = { { x = 6, y = 5, d = 4 } }
  local e = npcs.plan(copy, q)
  assert(e.kind == NPC.STEP and e.arg == partner.WALK[4] and e.flags == 4, "one behind: a walk")
  q = { { x = 6, y = 5, d = 4 }, { x = 7, y = 5, d = 4 }, { x = 7, y = 6, d = 1 } }
  e = npcs.plan(copy, q)
  assert(e.kind == NPC.STEP and e.arg == partner.RUN[4], "three behind: a run")
  copy.x = 6
  e = npcs.plan(copy, q)
  assert(e.kind == NPC.STEP and e.arg == partner.RUN[4] and #q == 2, "the reached target goes")
  q = {}
  for i = 1, npcs.RUN_MAX + 1 do q[i] = { x = 6 + i, y = 5, d = 4 } end
  e = npcs.plan(copy, q)
  assert(e.kind == NPC.PLACE and e.x == 6 + npcs.RUN_MAX + 1 and e.arg == 4 and #q == 0, "more than RUN_MAX behind: one placement")
  q = { { x = 9, y = 9, d = 2 } }
  e = npcs.plan(copy, q)
  assert(e.kind == NPC.PLACE and e.x == 9 and e.y == 9, "off the path: a placement")
  q = { { x = 6, y = 5, d = 2 } }
  e = npcs.plan(copy, q)
  assert(e.kind == NPC.FACE and e.arg == 2 and #q == 0, "on the target: a turn")
  q = { { x = 6, y = 5, d = 1 } }
  assert(npcs.plan(copy, q) == nil and #q == 0, "on the target, facing it: nothing")
end

function T.plan_skips_an_excursion_the_copy_already_stands_past()
  local copy = { x = 34, y = 29, d = 1 }
  local q = { { x = 33, y = 29, d = 3 }, { x = 34, y = 29, d = 4 }, { x = 34, y = 29, d = 1 } }
  assert(npcs.plan(copy, q) == nil and #q == 0, "on the newest target, facing it: nothing (not a step to 33,29)")
  q = { { x = 33, y = 29, d = 3 }, { x = 34, y = 29, d = 4 }, { x = 35, y = 29, d = 4 } }
  local e = npcs.plan(copy, q)
  assert(e.kind == NPC.STEP and e.flags == 4 and #q == 1 and q[1].x == 35, "on to the next tile, not back to 33,29")
  q = { { x = 33, y = 29, d = 3 }, { x = 34, y = 29, d = 2 } }
  e = npcs.plan(copy, q)
  assert(e.kind == NPC.FACE and e.arg == 2 and #q == 0, "back on its tile: only the newest facing")
  copy = { x = 5, y = 5, d = 1 }
  q = { { x = 6, y = 5, d = 4 }, { x = 7, y = 5, d = 4 } }
  e = npcs.plan(copy, q)
  assert(e.kind == NPC.STEP and e.arg == partner.RUN[4] and #q == 2, "not on any target: the path as before")
end

function T.templates_classify_and_leave_per_player_and_copy_alone()
  local g = game(true)
  local t = npcs.templates(g.mem, function(f) return f == OWN_FLAG end)
  assert(t[1].synced and t[2].synced and t[7].synced, "walker, shuttle, look-around")
  assert(not t[3].synced, "static")
  assert(not t[4].synced, "copy-player (O7)")
  assert(not t[5].synced, "hidden by a per-player flag (O7)")
  assert(npcs.class(WANDER) == "wander" and npcs.class(COPY) == "copy")
end

-- Mossdeep's Gym, whole run 25: the statues turned in the guest's game went back to where the host's stood, and shut its way out
function T.people_the_floor_turns_stay_each_games_own()
  local npcdata = require("data.npc")
  local was = npcdata.turning
  for _, older in ipairs({ false, true }) do -- older: the host is a build that still tells of them
    npcdata.turning = { ["0:9"] = true }
    local h, g = game(true), game(false)
    run(h, g, 20)
    F.npc_self_step(g.env, 7, 4)
    if older then g.s:on_message("ns", { t = "ns", g = 0, m = 9, o = { { 7, 10, 11, 2 }, { 1, 5, 5, 1 } } }, false, g.frame) end
    run(h, g, 200)
    local mine, theirs = F.npc_obj(g.env, 7), F.npc_obj(h.env, 7)
    npcdata.turning = was
    assert(mine.x == 11 and mine.y == 11, "the guest's statue stays where its floor left it: " .. mine.x .. "," .. mine.y)
    assert(theirs.x == 10 and theirs.y == 11, "the host's too: " .. theirs.x .. "," .. theirs.y)
  end
end

function T.ring_push_waits_for_a_pending_flush()
  local g = game(true)
  g.box:set_u8("NPC_MAP", 9)
  g.box:set_u8("NPC_FLUSH", 1)
  assert(not npcs.ring_push(g.box, 1, { kind = NPC.FACE, arg = 2 }), "an entry written now would be dropped by the flush")
  F.npc_frame(g.env)
  assert(npcs.ring_push(g.box, 1, { kind = NPC.FACE, arg = 2 }) and npcs.ring_waits(g.box, 1))
  g.mem.write8(STATUS, 2)
  F.npc_frame(g.env)
  assert(not npcs.ring_waits(g.box, 1) and F.npc_obj(g.env, 1).d == 2 and npcs.ring_used(g.box) == 0)
end

-- ---- positions -------------------------------------------------------------------------------------------------------

function T.guest_copy_follows_the_hosts_walker()
  local h, g = game(true), game(false)
  run(h, g, 20)
  local o = F.npc_obj(g.env, 1)
  assert(is_face(o.type), "the guest's copy is taken over with a FACE type, not NONE: " .. o.type)
  assert(F.npc_obj(h.env, 1).type == WANDER, "the host's walker keeps its own type")
  assert(F.npc_obj(g.env, 3).type == STATIC and F.npc_obj(g.env, 4).type == COPY and F.npc_obj(g.env, 5).type == WANDER,
    "static, copy-player and per-player objects are not touched")
  for _, dir in ipairs({ 4, 4, 1, 3, 2 }) do
    assert(F.npc_self_step(h.env, 1, dir))
    run(h, g, 12)
  end
  run(h, g, 30)
  assert(same(h, g, 1), "positions equal after the walk")
  local walked = 0
  for _, s in ipairs(g.env.npc_steps or {}) do if s.lid == 1 then walked = walked + 1 end end
  assert(walked == 5, "replayed with five native steps, not placements: " .. walked)
  assert(not F.npc_self_step(g.env, 1, 3), "the copy no longer decides for itself")
end

function T.guest_behind_runs_then_places()
  local h, g = game(true), game(false)
  run(h, g, 20)
  -- the guest's game stalls (its messages pile up), then catches up: runs while 2-8 behind
  local held = {}
  for _, dir in ipairs({ 4, 4, 4 }) do
    assert(F.npc_self_step(h.env, 1, dir))
    for _ = 1, 9 do h.tick(); F.npc_frame(h.env); for _, m in ipairs(h.out) do held[#held + 1] = m end; h.out = {} end
  end
  h.out = held
  g.env.npc_steps = {}
  run(h, g, 40)
  assert(same(h, g, 1))
  local runs = 0
  for _, s in ipairs(g.env.npc_steps) do if s.run then runs = runs + 1 end end
  assert(runs >= 1, "it ran while behind")
  -- more than RUN_MAX behind: one placement (a staircase of new tiles: an out-and-back the copy already stands past is skipped)
  held = {}
  for k = 1, npcs.RUN_MAX + 2 do
    assert(F.npc_self_step(h.env, 1, k % 2 == 0 and 1 or 4) or true)
    for _ = 1, 9 do h.tick(); F.npc_frame(h.env); for _, m in ipairs(h.out) do held[#held + 1] = m end; h.out = {} end
  end
  h.out = held
  local places = g.s.stats.places
  run(h, g, 40)
  assert(same(h, g, 1))
  assert(g.s.stats.places > places, "a placement when too far behind")
end

function T.a_held_step_never_enters_the_players_tile()
  local h, g = game(true), game(false)
  run(h, g, 20)
  -- the walker goes up to the tile next to the guest's player (10, 10): from (5, 5) to (9, 10), then one more step right
  F.npc_add(h.env, 2, 1, 0, 9, 9, 10, 4, WANDER)
  run(h, g, 30)
  assert(same(h, g, 1))
  assert(F.npc_self_step(h.env, 1, 4)) -- in the host's game the tile is free (its player stands elsewhere there)
  run(h, g, 30)
  local o = F.npc_obj(g.env, 1)
  assert(o.x == 9 and o.y == 10, "held one tile short")
  assert(g.box:u16("NPC_HELD") > 0, "counted as held")
  -- the host's walker moves on: the stale step is cancelled and the copy follows again
  F.place_player(g.env, 0, 9, 10, 12, 1)
  run(h, g, 40)
  assert(same(h, g, 1), "after the player moved away")
end

function T.a_held_step_the_walker_undid_is_withdrawn()
  local h, g = game(true), game(false)
  run(h, g, 20)
  F.npc_add(h.env, 2, 1, 0, 9, 9, 10, 4, WANDER)
  run(h, g, 30)
  assert(same(h, g, 1))
  assert(F.npc_self_step(h.env, 1, 4)) -- onto (10, 10): free in the host's game, the guest's player stands there
  run(h, g, 30)
  assert(F.npc_obj(g.env, 1).x == 9 and npcs.ring_waits(g.box, 1), "held one tile short, the step waits in the ring")
  assert(F.npc_self_step(h.env, 1, 3)) -- and back to (9, 10)
  run(h, g, 30)
  assert(not npcs.ring_waits(g.box, 1) and g.s.stats.cancels == 1, "the stale step was withdrawn")
  assert(same(h, g, 1), "the copy stands and faces as the walker does")
  F.place_player(g.env, 0, 9, 10, 12, 1)
  local left = false
  run(h, g, 40, function() local o = F.npc_obj(g.env, 1); if o.x ~= 9 or o.y ~= 10 then left = true end end)
  assert(not left and same(h, g, 1), "after the player moved away the copy did not walk out and back")
end

function T.messages_for_another_map_are_dropped()
  local h, g = game(true), game(false)
  run(h, g, 10)
  g.s:on_message("nm", { t = "nm", g = 0, m = 10, o = { { 1, 1, 1, 1 } } }, false, g.frame)
  g.s:on_message("ns", { t = "ns", g = 1, m = 9, o = {} }, false, g.frame)
  assert(g.s.host_set[1], "the host's set kept")
  assert(not (g.s.q[1] and #g.s.q[1] > 0 and g.s.q[1][#g.s.q[1]].x == 1), "no target from another map")
end

function T.guest_only_object_moves_on_its_own_and_hands_over()
  local h, g = game(true, { skip = { [6] = true } }), game(false)
  F.npc_add(g.env, 8, 6, 0, 9, 14, 14, 1, WANDER)
  run(h, g, 20)
  assert(F.npc_obj(g.env, 6).type == WANDER, "what only the guest holds keeps its own movement")
  assert(F.npc_self_step(g.env, 6, 4))
  run(h, g, 20)
  local p = h.s.peer[6]
  assert(p and p.x == 15 and p.y == 14, "the guest reports it")
  -- it enters the host's view at its template's tile: the host's copy starts where the guest's stands
  F.npc_add(h.env, 8, 6, 0, 9, 14, 14, 1, WANDER)
  run(h, g, 20)
  assert(same(h, g, 6), "handed over to the host")
  assert(is_face(F.npc_obj(g.env, 6).type), "and the guest's copy follows the host from then on")
end

function T.host_object_entering_the_guests_view_is_placed()
  local h, g = game(true), game(false)
  F.npc_add(h.env, 8, 6, 0, 9, 6, 8, 1, WANDER) -- only the host holds it
  run(h, g, 20)
  for _ = 1, 3 do assert(F.npc_self_step(h.env, 6, 4)); run(h, g, 12) end
  F.npc_add(g.env, 8, 6, 0, 9, 6, 8, 1, WANDER) -- spawned at its template's tile in the guest's game
  run(h, g, 30)
  assert(same(h, g, 6), "the guest's late copy goes where the host's is")
end

function T.types_are_restored_inside_a_save_window_and_after_a_load()
  local h, g = game(true), game(false)
  run(h, g, 20)
  assert(is_face(F.npc_obj(g.env, 1).type))
  g.saving = true
  run(h, g, 2)
  assert(F.npc_obj(g.env, 1).type == WANDER and F.npc_obj(g.env, 2).type == SHUTTLE, "the save stores the original types")
  g.saving = false
  run(h, g, 10)
  assert(is_face(F.npc_obj(g.env, 1).type), "taken over again after the save")
  -- a save made without the window (the byte was ours): after the load the copy gets its own type back on the first tick
  local g2 = game(false)
  g2.mem.write8(A.gObjectEvents + 2 * 0x24 + 6, K.MT_FACE_LEFT)
  g2.s:healed()
  g2.on = false
  g2.tick(); g2.tick()
  assert(F.npc_obj(g2.env, 1).type == WANDER, "healed after a load: " .. F.npc_obj(g2.env, 1).type)
end

function T.partner_leaving_gives_every_copy_back()
  local h, g = game(true), game(false)
  run(h, g, 20)
  g.on = false
  run(h, g, 5)
  assert(F.npc_obj(g.env, 1).type == WANDER and F.npc_obj(g.env, 7).type == LOOK, "own movement back")
end

-- ---- talks ----------------------------------------------------------------------------------------------------------

local function talk(a, lid)
  assert(F.npc_talk(a.env, lid), "the talk starts")
  a.talking = lid
end
local function talk_end(a) F.npc_talk_end(a.env); a.talking = nil end
local function busy_lids(g)
  local out = {}
  for i = 0, mailbox.NPC_BUSY_MAX - 1 do
    local l = g.mem.read8(mailbox.ADDR + mailbox.OFF.NPC_BUSY + i * mailbox.NPC_BUSY_BYTES)
    if l ~= 0 then out[#out + 1] = l end
  end
  return out
end

function T.a_talk_holds_the_npc_busy_in_the_other_game()
  local h, g = game(true), game(false)
  run(h, g, 20)
  F.npc_add(g.env, 7, 7, 0, 9, 11, 11, 3, LOOK) -- off its tile in the guest's game (a look-around NPC turned elsewhere)
  talk(h, 7)
  run(h, g, 4)
  local sent = h.s.stats
  assert(g.s.busy[7] and #busy_lids(g) == 1 and busy_lids(g)[1] == 7, "busy in the guest's game")
  local o = F.npc_obj(g.env, 7)
  assert(o.x == 10 and o.y == 11, "on the talker's tile")
  assert(o.d == 2 and o.type == K.MT_FACE_UP, "faces the talker's ghost (up) and holds")
  -- a release in the guest's game cannot free it: the stub re-asserts the hold
  g.mem.write8(A.gObjectEvents + 7 * 0x24 + 6, LOOK)
  run(h, g, 1)
  assert(F.npc_obj(g.env, 7).type == K.MT_FACE_UP, "re-asserted")
  -- the guest's A on it is refused, with the notice
  assert(not F.npc_talk(g.env, 7), "refused")
  run(h, g, 1)
  assert(g.refused == 1 and g.box:u8("NPC_REFUSED") == 0, "the notice once, REFUSED cleared")
  assert(not F.npc_talk(g.env, 7))
  run(h, g, 1)
  assert(g.refused == 2, "a second refusal on the same NPC is seen too")
  -- the host's talk ends: released
  talk_end(h)
  run(h, g, 6)
  assert(not g.s.busy[7] and #busy_lids(g) == 0, "released by ne")
  assert(F.npc_talk(g.env, 7), "the guest may talk now")
  assert(sent.nt == 0 and h.s.talk == nil)
end

function T.a_talk_turns_a_copy_that_stepped_on_the_same_tile()
  local h, g = game(true), game(false)
  run(h, g, 20)
  for _, dir in ipairs({ 4, 4, 1, 3 }) do
    assert(F.npc_self_step(h.env, 1, dir))
    run(h, g, 12)
  end
  run(h, g, 30)
  local o = F.npc_obj(g.env, 1)
  assert(same(h, g, 1) and o.d == 3, "the copy stands on the host's tile, facing its last step (west)")
  assert(o.flags & 0xC0 == 0xC0, "its finished held step is still flagged")
  talk(h, 1)
  run(h, g, 4)
  assert(g.s.busy[1], "busy in the guest's game")
  assert(F.npc_obj(g.env, 1).d == 2, "faces the talker's ghost (up)")
  talk_end(h)
  run(h, g, 6)
end

function T.a_guest_talk_holds_the_host_npc_and_gives_its_type_back()
  local h, g = game(true), game(false)
  run(h, g, 20)
  talk(g, 7)
  run(h, g, 4)
  assert(h.s.busy[7] and F.npc_obj(h.env, 7).type == K.MT_FACE_UP, "held in the host's game")
  talk_end(g)
  run(h, g, 6)
  assert(not h.s.busy[7] and F.npc_obj(h.env, 7).type == LOOK, "its own type back")
end

-- Thirsty Girl, Celadon's department store roof: the guest talks to a walker and its request waits for the host. A step of the
-- host's walker already on its way must not move the copy meanwhile: the scene would start with it one tile off here.
function T.the_npc_a_scene_is_asked_for_stands_still_until_it_starts()
  local h, g = game(true), game(false)
  run(h, g, 20)
  local x = F.npc_obj(g.env, 1).x
  g.asking = 1
  assert(F.npc_self_step(h.env, 1, 4))
  run(h, g, 30)
  assert(F.npc_obj(g.env, 1).x == x and F.npc_obj(h.env, 1).x == x + 1, "the copy stays where it was talked to")
  g.asking = nil -- refused or cancelled: it follows the host again
  run(h, g, 40)
  assert(#busy_lids(g) == 0 and same(h, g, 1), "followed again after the wait")
  -- the host asks: its own walker stands still too, longer than a lost talk's timeout, and walks on after it
  h.asking = 1
  run(h, g, npcs.BUSY_TIMEOUT + 20)
  assert(not F.npc_self_step(h.env, 1, 4), "held in the host's own game")
  h.asking = nil
  run(h, g, 4)
  assert(F.npc_obj(h.env, 1).type == WANDER and F.npc_self_step(h.env, 1, 4), "its own type back")
  -- a static object needs no hold
  g.asking = 3
  run(h, g, 4)
  assert(#busy_lids(g) == 0 and F.npc_obj(g.env, 3).type == STATIC)
end

-- A hold that ends and starts again before the ring gave the type back (a script runs meanwhile) must not note our FACE type as
-- the object's own.
function T.a_second_hold_before_the_type_is_back_keeps_the_own_type()
  local h, g = game(true), game(false)
  run(h, g, 20)
  h.asking = 1
  run(h, g, 3)
  h.mem.write8(STATUS, 0) -- a script runs: the ring waits
  h.ours, h.asking = true, nil
  run(h, g, 3)
  h.asking = 1
  run(h, g, 3)
  h.asking = nil
  run(h, g, 3)
  h.mem.write8(STATUS, 2)
  run(h, g, 6)
  assert(F.npc_obj(h.env, 1).type == WANDER, "still a walker")
end

-- Over a connection and back within sight (a town's edge): the objects of the first map stay alive meanwhile, with our FACE types on.
function T.a_step_over_the_border_and_back_keeps_the_own_type()
  local h, g = game(true), game(false)
  run(h, g, 20)
  assert(is_face(F.npc_obj(g.env, 1).type))
  g.map, g.on = 10, false
  run(h, g, 5)
  g.map, g.on = 9, true
  run(h, g, 20)
  assert(is_face(F.npc_obj(g.env, 1).type), "replayed again")
  g.on = false
  run(h, g, 5)
  assert(F.npc_obj(g.env, 1).type == WANDER and F.npc_obj(g.env, 7).type == LOOK, "the partner left: their own movement back")
end

-- The host's NPC: the partner's talk ends while a script runs here (the ring waits), and that script saves: the flush drops the give-back.
function T.a_give_back_a_save_flushed_is_done_again()
  local h, g = game(true), game(false)
  run(h, g, 20)
  talk(g, 7)
  run(h, g, 4)
  assert(is_face(F.npc_obj(h.env, 7).type))
  h.mem.write8(STATUS, 0); h.ours = true
  run(h, g, 2)
  talk_end(g)
  run(h, g, 4)
  h.saving = true
  run(h, g, 3)
  assert(F.npc_obj(h.env, 7).type == LOOK, "the save stores its own type")
  h.saving = false
  h.mem.write8(STATUS, 2)
  run(h, g, 6)
  assert(F.npc_obj(h.env, 7).type == LOOK and #busy_lids(h) == 0 and not h.s.orig[7], "it looks around again")
end

-- The partner closed the game and came back: its talks count from 1 again.
function T.a_partner_back_from_a_restart_holds_an_npc_it_talked_to_before()
  local h, g = game(true), game(false)
  run(h, g, 20)
  for _ = 1, 3 do
    talk(h, 7); run(h, g, 4)
    talk_end(h); run(h, g, 4)
  end
  g.on = false
  run(h, g, 3)
  h, g.on = game(true), true
  run(h, g, 20)
  talk(h, 7)
  run(h, g, 4)
  assert(busy_lids(g)[1] == 7, "held for its first talk too")
end

-- A trainer that walked: the last step of the replay (its facing type) waits for a place in the ring.
function T.a_full_ring_does_not_lose_the_trainers_facing_type()
  local h, g = game(true), game(false)
  run(h, g, 20)
  g.s.tpl[7] = { type = LOOK, flag = 0, synced = false, trainer = true }
  g.s.host_set[7], g.s.orig[7] = nil, nil
  local push, full = npcs.ring_push, 2
  npcs.ring_push = function(box, lid, e)
    if lid == 7 and e.kind == NPC.TYPE and full > 0 then full = full - 1; return false end
    return push(box, lid, e)
  end
  local o = F.npc_obj(g.env, 7)
  g.mem.write8(A.gObjectEvents + o.slot * 0x24 + 6, LOOK)
  g.s:on_trainer({ g = 0, m = 9, l = 7, x = o.x, y = o.y, d = 3 }, { frame = g.frame })
  local ok, err = pcall(function() for _ = 1, 60 do g.tick() end end)
  npcs.ring_push = push
  assert(ok, err)
  assert(full == 0 and F.npc_obj(g.env, 7).type == K.MT_FACE_LEFT, "it keeps facing where the partner's stands: " .. F.npc_obj(g.env, 7).type)
end

-- A talk turns a trainer and he turns back: only a turn that is still there once the script is over is told
function T.a_trainer_turned_by_a_talk_is_not_told()
  local g, HERE = game(true), { here = true }
  g.tick(HERE)
  g.s.tpl[7] = { type = LOOK, flag = 0, synced = false, trainer = true }
  g.tick(HERE); g.tick(HERE)
  local o = F.npc_obj(g.env, 7)
  local function told()
    local n = {}
    for _, m in ipairs(g.out) do if m.t == "tw" then n[#n + 1] = m end end
    return n
  end
  local facing = g.mem.read8(A.gObjectEvents + o.slot * 0x24 + 0x18)
  local function turn(d) g.mem.write8(A.gObjectEvents + o.slot * 0x24 + 0x18, (facing & 0xF0) | d) end
  g.mem.write8(STATUS, 0) -- a script runs: the talk
  turn(3)
  for _ = 1, npcs.TW_STABLE * 3 do g.tick(HERE) end
  assert(#told() == 0, "a turn during a script waits: " .. #told())
  turn(facing & 0x0F); g.mem.write8(STATUS, 2) -- he turns back, the script is over
  for _ = 1, npcs.TW_STABLE * 3 do g.tick(HERE) end
  assert(#told() == 0, "nothing to tell of a talk: " .. #told())
  g.mem.write8(STATUS, 0); turn(3)
  for _ = 1, npcs.TW_STABLE * 3 do g.tick(HERE) end
  g.mem.write8(STATUS, 2) -- a sighting from the next tile: he stays turned
  for _ = 1, npcs.TW_STABLE * 3 do g.tick(HERE) end
  assert(#told() == 1 and told()[1].d == 3, "a turn that stays is told after the script: " .. #told())
end

-- The partner's turn waits for this game's script, which walks that trainer away: replayed after, it walked him back (the
-- stair guard again: an alpha 4 partner tells a talk's turn at once, and a slower reader's own words go on to move him)
function T.a_turn_waiting_for_a_script_does_not_walk_back_a_trainer_that_script_moved()
  local g, HERE = game(true), { here = true }
  g.tick(HERE)
  g.s.tpl[7] = { type = LOOK, flag = 0, synced = false, trainer = true }
  g.tick(HERE); g.tick(HERE)
  g.mem.write8(STATUS, 0) -- this player's words
  g.s:on_trainer({ t = "tw", g = 0, m = 9, l = 7, x = 10, y = 11, d = 3 }, { frame = g.frame })
  g.tick(HERE)
  local o = F.npc_obj(g.env, 7)
  g.mem.write16(A.gObjectEvents + o.slot * 0x24 + 0x10, 11 + K.MAP_OFFSET) -- they walk him aside
  for _ = 1, 30 do g.tick(HERE) end
  g.mem.write8(STATUS, 2)
  for _ = 1, npcs.TW_STABLE * 6 do g.tick(HERE) end
  local now = F.npc_obj(g.env, 7)
  assert(now.x == 11 and now.y == 11, "he stays where this game's script left him: " .. now.x)
  local told = {}
  for _, m in ipairs(g.out) do if m.t == "tw" then told[#told + 1] = m end end
  assert(#told >= 1 and told[#told].x == 11, "and the partner hears where that is: " .. #told)
end

-- A walking trainer that spots the guest is walked by its own game: the partner's steps are not replayed over that
function T.a_trainer_is_not_driven_while_a_script_runs_here()
  local h, g = game(true), game(false)
  run(h, g, 20)
  g.s.tpl[1].trainer = true
  local ho = F.npc_obj(h.env, 1)
  h.mem.write16(A.gObjectEvents + ho.slot * 0x24 + 0x12, ho.y + 1 + K.MAP_OFFSET)
  g.mem.write8(STATUS, 0)
  local was = F.npc_obj(g.env, 1)
  run(h, g, 40)
  local now = F.npc_obj(g.env, 1)
  assert(now.x == was.x and now.y == was.y, "held for the script: " .. now.y)
  g.mem.write8(STATUS, 2)
  run(h, g, 60)
  assert(F.npc_obj(g.env, 1).y == ho.y + 1, "driven again once it is over: " .. F.npc_obj(g.env, 1).y)
end

function T.busy_ends_on_map_change_partner_leaving_and_timeout()
  for _, how in ipairs({ "map", "leave", "timeout" }) do
    local h, g = game(true), game(false)
    run(h, g, 20)
    talk(h, 7)
    run(h, g, 4)
    assert(g.s.busy[7], how)
    if how == "map" then
      g.map = 10
      run(h, g, 3)
      g.map = 9
      run(h, g, 3)
    elseif how == "leave" then
      g.on = false
      run(h, g, 3)
    else
      for _ = 1, npcs.BUSY_TIMEOUT + 2 do g.tick() end
    end
    assert(not g.s.busy[7] and #busy_lids(g) == 0, how .. ": released")
  end
end

-- A lost "ne": the hold ends once the talker is known to be free for a moment, not 60 s later
function T.a_lost_ne_ends_when_the_talker_is_known_free()
  local h, g = game(true), game(false)
  run(h, g, 20)
  g.free_since = { [0] = g.frame } -- free since before the talk: that does not count
  run(h, g, npcs.FREE_GRACE)
  talk(h, 7)
  g.free_since = {} -- the talker says it is talking
  run(h, g, npcs.FREE_GRACE * 3)
  assert(g.s.busy[7], "held for as long as the talk goes on")
  g.free_since = { [0] = g.frame } -- the talk ended, its "ne" never came
  run(h, g, npcs.FREE_GRACE - 2)
  assert(g.s.busy[7], "a moment first")
  run(h, g, 4)
  assert(not g.s.busy[7] and #busy_lids(g) == 0, "released")
end

-- The trainer the partner talked to is still held after the pair battle that talk began, for as long as the words after it are read
function T.a_talk_goes_on_through_a_pair_battle_and_its_words()
  local h, g = game(true), game(false)
  run(h, g, 20)
  talk(h, 7)
  run(h, g, 4)
  assert(g.s.busy[7])
  for _ = 1, npcs.BUSY_TIMEOUT + 10 do g.tick({ on = false, here = true, fighting = true }) end -- the battle: told once, never again
  assert(g.s.busy[7], "held through the battle")
  local read = true
  for _ = 1, npcs.BUSY_TIMEOUT * 3 do g.tick({ reading = function() return read end }) end
  assert(g.s.busy[7] and #busy_lids(g) == 1, "and while the words are read")
  read = false
  g.tick({ reading = function() return read end })
  assert(not g.s.busy[7] and #busy_lids(g) == 0, "nobody known to read: released")
end

-- That hold leaves the person as they were: whoever turns or paces on their own does it again once the talk is over, in the game that
-- drives the objects and in the other one
function T.a_person_held_through_a_pair_battle_moves_again_after_it()
  for _, talker_hosts in ipairs({ true, false }) do
    local a, b = game(talker_hosts), game(not talker_hosts)
    run(a, b, 20)
    talk(a, 7)
    run(a, b, 6)
    assert(b.s.busy[7] and is_face(F.npc_obj(b.env, 7).type), "held")
    for _ = 1, 40 do b.tick({ on = false, here = true, fighting = true }) end
    talk_end(a)
    run(a, b, 200)
    assert(not b.s.busy[7], "the talk is over")
    b.on = false -- alone again: nobody drives the copy
    run(a, b, 30)
    assert(F.npc_obj(b.env, 7).type == LOOK, "its own movement is back: " .. F.npc_obj(b.env, 7).type)
  end
end

-- a free state heard just before the "nt" (it travelled first) holds for the grace too, and a trio asks the talker's own seat
function T.a_stale_free_and_another_seats_free_release_nothing()
  local h, g = game(true), game(false)
  run(h, g, 20)
  local ctx = { frame = g.frame, box = g.box, mem = g.mem, from = 2 }
  g.free_since = { [2] = g.frame - 1000 }
  g.s:on_talk("nt", { t = "nt", g = 0, m = 9, l = 7, x = 10, y = 11, f = 1, s = 1 }, ctx)
  g.tick()
  assert(g.s.busy[7], "not released on an old free")
  g.free_since = { [0] = 1, [1] = 1 }
  for _ = 1, npcs.FREE_GRACE * 2 do g.tick() end
  assert(g.s.busy[7], "seat 2 is not known free")
  g.free_since = { [2] = g.frame }
  for _ = 1, npcs.FREE_GRACE + 2 do g.tick() end
  assert(not g.s.busy[7], "seat 2 is free: released")
end

function T.crossed_talks_both_go_on()
  local h, g = game(true), game(false)
  run(h, g, 20)
  -- both press A on the same frame: each "nt" crosses the other's
  talk(h, 7); talk(g, 7)
  run(h, g, 6)
  assert(not h.s.busy[7] and not g.s.busy[7], "neither holds the other's: both talks go on")
  assert(h.s.talk and g.s.talk)
  talk_end(h); talk_end(g)
  run(h, g, 30)
  assert(not h.s.busy[7] and not g.s.busy[7] and #busy_lids(h) == 0 and #busy_lids(g) == 0, "nothing held after both")
  assert(F.npc_obj(h.env, 7).type == LOOK)
end

function T.a_reordered_ne_leaves_no_hold()
  local h, g = game(true), game(false)
  run(h, g, 20)
  local ctx = { frame = g.frame, box = g.box, mem = g.mem }
  g.s:on_talk("ne", { t = "ne", g = 0, m = 9, l = 7, s = 1 }, ctx)
  g.s:on_talk("nt", { t = "nt", g = 0, m = 9, l = 7, x = 10, y = 11, f = 1, s = 1 }, ctx)
  assert(not g.s.busy[7], "its end came first")
  g.s:on_talk("nt", { t = "nt", g = 0, m = 9, l = 7, x = 10, y = 11, f = 1, s = 2 }, ctx)
  assert(g.s.busy[7], "the next talk holds")
end

function T.a_talk_to_each_players_own_script_holds_nothing()
  -- the look-around NPC (7) runs each player's own script (an exclusive pick's ball): both may talk to it at once
  local tpl = { { 1, WANDER }, { 2, SHUTTLE }, { 3, STATIC }, { 4, COPY }, { 5, WANDER, OWN_FLAG }, { 6, WANDER },
    { 7, LOOK, 0, OWN_SCRIPT } }
  local h, g = game(true, { tpl = tpl }), game(false, { tpl = tpl })
  run(h, g, 20)
  assert(h.s.tpl[7].solo and not h.s.tpl[1].solo, "the template knows its script is each player's own")
  talk(h, 7)
  h.out = {}
  run(h, g, 4)
  assert(not g.s.busy[7] and #busy_lids(g) == 0, "not held in the partner's game")
  assert(F.npc_talk(g.env, 7), "the partner talks to it at the same time")
  assert(g.refused == 0)
end

function T.own_talk_sends_nt_and_ne()
  local h, g = game(true), game(false)
  run(h, g, 20)
  talk(h, 7)
  h.tick()
  local nt = h.out[#h.out]
  assert(nt.t == "nt" and nt.l == 7 and nt.x == 10 and nt.y == 11 and nt.f == 1 and nt.g == 0 and nt.m == 9, json.encode(nt))
  talk_end(h)
  h.tick()
  local ne = h.out[#h.out]
  assert(ne.t == "ne" and ne.l == 7 and ne.s == nt.s)
  -- a script of ours (a gift, a shared scene) is not a talk
  h.out = {}
  h.ours = true
  talk(h, 7)
  h.tick()
  for _, m in ipairs(h.out) do assert(m.t ~= "nt") end
end

-- ---- lock-step parts (zq.o, zg.n) ----------------------------------------------------------------------------------------

function T.snapshot_and_place_all()
  local h, g = game(true), game(false)
  run(h, g, 2)
  local n = h.s:snapshot(h.mem, { group = 0, map = 9 })
  local lids = {}
  for _, e in ipairs(n) do lids[#lids + 1] = e[1] end
  assert(table.concat(lids, ",") == "1,2,7", "the synced objects only: " .. table.concat(lids, ","))
  F.npc_add(h.env, 2, 1, 0, 9, 4, 4, 3, WANDER)
  n = h.s:snapshot(h.mem, { group = 0, map = 9 })
  local pos = { group = 0, map = 9 }
  assert(not g.s:place_all(g.box, g.mem, pos, n), "a placement waits")
  F.npc_frame(g.env)
  assert(g.s:place_all(g.box, g.mem, pos, n), "placed")
  assert(same(h, g, 1))
end

-- ---- services ------------------------------------------------------------------------------------------------------

function T.service_replay_needs_the_npc_on_screen_and_lets_go()
  local SVC = mailbox.SVC
  local h = game(false)
  h.s.g, h.s.m = 0, 9 -- the map the tick would have noted
  local ctx = function(over)
    local c = { frame = 100, pos = { group = 0, map = 9, x = 10, y = 10, dir = 1 }, mem = h.mem, box = h.box, on = true,
      paused = false, saving = false, script = false }
    for k, v in pairs(over or {}) do c[k] = v end
    return c
  end
  local objs = { [7] = { x = 10, y = 8 }, [9] = { x = 40, y = 40 } }
  local msg = function(l) return { k = SVC.HEAL, g = 0, m = 9, l = l, n = 3, x = 12, y = 9 } end
  -- another map: nothing is kept
  h.s:on_service({ k = SVC.HEAL, g = 0, m = 8, l = 7, n = 3, x = 1, y = 1 }, { frame = 100 })
  assert(h.s.svc_in == nil)
  -- the NPC is far away: dropped, nothing written
  h.s:on_service(msg(9), { frame = 100 })
  h.s:_svc_tick(ctx(), objs)
  assert(h.s.svc_in == nil and h.box:u8("SVC_REQ") == 0 and h.box:u8("SVC_HOLD") == 0)
  -- a script running here: it waits, then expires
  h.s:on_service(msg(7), { frame = 100 })
  h.s:_svc_tick(ctx({ script = true }), objs)
  assert(h.s.svc_in and h.box:u8("SVC_REQ") == 0)
  h.s:_svc_tick(ctx({ frame = 100 + npcs.SVC_WAIT + 1 }), objs)
  assert(h.s.svc_in == nil and h.box:u8("SVC_REQ") == 0)
  -- on screen: the request, the offset and the hold go out
  h.s:on_service(msg(7), { frame = 100 })
  h.s:_svc_tick(ctx(), objs)
  assert(h.box:u8("SVC_REQ") == (SVC.HEAL | (3 << 2)) and h.box:u8("SVC_HOLD") == npcs.SVC_HOLD)
  assert(h.box:u8("SVC_DX") == 2 and h.box:u8("SVC_DY") == 0xFF, "the talker's tile minus ours, as bytes")
  assert(h.s.svc and h.s.stats.sv_run == 1)
  -- the stub takes it and the task lives: the hold is renewed; the task ends: let go
  h.box:set_u8("SVC_REQ", 0); h.box:set_u8("SVC_STATE", 1); h.box:set_u8("SVC_HOLD", 3)
  h.s:_svc_tick(ctx({ frame = 110 }), objs)
  assert(h.box:u8("SVC_HOLD") == npcs.SVC_HOLD and h.s.svc)
  h.box:set_u8("SVC_STATE", 0)
  h.s:_svc_tick(ctx({ frame = 120 }), objs)
  assert(h.s.svc == nil and h.box:u8("SVC_HOLD") == 0)
  -- the hard timeout and a map change give control back (and ask the stub to recover the music)
  h.s:on_service(msg(7), { frame = 200 })
  h.s:_svc_tick(ctx({ frame = 200 }), objs)
  h.box:set_u8("SVC_REQ", 0); h.box:set_u8("SVC_STATE", 1)
  h.s:_svc_tick(ctx({ frame = 200 + npcs.SVC_MAX + 1 }), objs)
  assert(h.s.svc == nil and h.box:u8("SVC_HOLD") == 0 and h.box:u8("SVC_REQ") == SVC.ABORT)
end

function T.an_expansion_follower_is_not_read_as_an_npc()
  local h = game(true)
  F.npc_add(h.env, 8, 0xFE, 0, 9, 10, 11, 1, 0x51) -- the expansion's follower: local id 0xFE, on the current map
  F.npc_add(h.env, 9, 0xFD, 0, 9, 11, 11, 1, 0x51) -- its NPC follower
  local objs = npcs.read_objects(h.mem, 0, 9)
  assert(objs[0xFE] == nil and objs[0xFD] == nil, "no follower in the objects")
  assert(objs[1] and objs[7], "the map's NPCs are still read")
  talk(h, 0xFE)
  run(h, game(false), 4)
  assert(h.s.talk == nil and h.s.stats.nt == 0, "a talk to the follower sends no nt")
end

function T.a_cfru_follower_slot_is_skipped_only_while_a_follow_is_in_progress()
  local FS = 0x0203B818
  local saved_data, saved_npcs = package.loaded["data.cfru"], package.loaded["lib.npcs"]
  package.loaded["data.cfru"] = { follower_state = FS }
  package.loaded["lib.npcs"] = nil
  local ok, err = pcall(function()
    local cf = require("lib.npcs")
    local h = game(true)
    -- the follower keeps its template's local id and map: here lid 3's template (a static NPC) is the follower, in slot 4
    local mem = h.mem
    mem.write8(FS, 1); mem.write8(FS + 1, 4)
    local objs = cf.read_objects(mem, 0, 9)
    assert(objs[3] == nil, "the follower's object is skipped")
    assert(objs[1] and objs[2] and objs[7], "the other NPCs are read")
    mem.write8(FS, 0)
    assert(cf.read_objects(mem, 0, 9)[3], "no follow in progress: the object is an NPC again")
  end)
  package.loaded["data.cfru"], package.loaded["lib.npcs"] = saved_data, saved_npcs
  assert(ok, err)
end

function T.a_loaded_game_shows_no_busy_notice_for_the_refusals_before_it()
  local g = game(true)
  g.tick()
  g.box:set_u8("NPC_REFUSED_N", 1)
  g.tick()
  assert(g.refused == 1, "the refused talk is told once")
  g.box:set_u32("MAGIC", 0) -- a reset + CONTINUE: the install clears the whole mailbox
  F.game_boot(g.env, 0, 9, 10, 10, 1, 0)
  g.box:clear()
  g.s:healed() -- as Coop:_new_life does
  g.tick()
  assert(g.refused == 1, "no notice for a talk nobody tried: " .. g.refused)
  g.box:set_u8("NPC_REFUSED_N", 1)
  g.tick()
  assert(g.refused == 2, "a refusal of this game is still told")
end

-- ---- a boulder pushed while this game is busy ------------------------------------------------------------------------------

local ROCK = 3 -- object 3 at (12, 5) as a Strength boulder
local function push(g, x) g.s:on_obstacle({ t = "fq", g = 0, m = 9, l = ROCK, k = 3, d = 4, x = x, y = 5 }, { frame = g.frame }) end
local function rock(g) local o = F.npc_obj(g.env, ROCK) return o.x .. "," .. o.y end
local function ticks(g, n, over) for _ = 1, n do g.tick(over) end end

function T.a_boulder_pushed_during_a_long_script_ends_on_the_last_tile()
  local g = game(true)
  ticks(g, 2)
  g.mem.write8(STATUS, 0)
  push(g, 13); ticks(g, 40); push(g, 14); ticks(g, npcs.FO_WAIT + 60)
  assert(rock(g) == "12,5", "nothing under a script: " .. rock(g))
  g.mem.write8(STATUS, 2)
  ticks(g, 40)
  assert(rock(g) == "14,5", "placed at the last tile pushed: " .. rock(g))
end

function T.a_boulder_pushed_during_a_battle_is_moved_after_it()
  local g = game(true)
  ticks(g, 2)
  g.battle = true
  push(g, 13); ticks(g, npcs.FO_WAIT * 3)
  push(g, 14); ticks(g, npcs.FO_WAIT * 3)
  g.battle = false
  ticks(g, 40)
  assert(rock(g) == "14,5", "placed after the battle: " .. rock(g))
end

function T.a_boulder_queued_just_before_a_battle_is_not_lost()
  local g = game(true)
  ticks(g, 2)
  push(g, 13)
  g.battle = true
  g.tick({ field = true }) -- queued, and not yet applied when the battle starts
  push(g, 14); ticks(g, npcs.FO_WAIT * 3)
  g.battle = false
  ticks(g, 80)
  assert(rock(g) == "14,5", rock(g))
end

function T.a_boulder_is_never_put_on_a_player()
  local g = game(true)
  ticks(g, 2)
  local there = true
  local over = { stands = function(x, y) return there and x == 14 and y == 5 end }
  push(g, 14); ticks(g, npcs.FO_WAIT * 3, over)
  assert(rock(g) == "12,5", "a player stands where it goes: " .. rock(g))
  there = false
  ticks(g, 40, over)
  assert(rock(g) == "14,5", rock(g))
end

function T.a_boulder_pushed_by_one_who_then_left_the_map_still_arrives()
  local g = game(true)
  ticks(g, 2)
  g.mem.write8(STATUS, 0)
  push(g, 13); ticks(g, 5)
  g.on = false; ticks(g, npcs.FO_WAIT + 10)
  g.mem.write8(STATUS, 2)
  ticks(g, 40)
  assert(rock(g) == "13,5", rock(g))
end

function T.a_waiting_boulder_is_forgotten_with_its_map()
  local g = game(true)
  ticks(g, 2)
  g.mem.write8(STATUS, 0)
  push(g, 13); ticks(g, 5)
  g.map = 10; ticks(g, 3)
  g.map = 9 -- back: the game loads the map again, the boulder where it was
  g.mem.write8(STATUS, 2)
  ticks(g, 60)
  assert(rock(g) == "12,5", rock(g))
end

function T.a_push_made_here_drops_the_partners_waiting_one()
  local g = game(true)
  ticks(g, 2)
  local over = { stands = function(x, y) return x == 14 and y == 5 end }
  push(g, 14); ticks(g, 10, over)
  local o = F.npc_obj(g.env, ROCK)
  g.mem.write8(A.gObjectEvents + o.slot * npcs.OBJ_SIZE + 0x1C, require("data.npc").actions.push_down)
  ticks(g, 2, over)
  ticks(g, 40)
  assert(rock(g) == "12,5", "the newer push is the one that counts: " .. rock(g))
end

-- ---- a cut tree for who comes later ----------------------------------------------------------------------------------------

local TREE, TREE_FLAG, MAP = 3, 0x11, 9
local CUT_ACT = require("data.npc").actions.cut_tree

-- a game whose object 3 is a tree with a temporary flag: flags are its own, the removal is the game's (object gone, flag set)
local function tree_game(flag)
  flag = flag or TREE_FLAG
  local tpl = {}
  for i, t in ipairs(TPL) do tpl[i] = t[1] == TREE and { TREE, STATIC, flag } or t end
  local g = game(true, { tpl = tpl })
  g.flags = {}
  local function drop()
    local o = F.npc_obj(g.env, TREE)
    if o then g.mem.write8(A.gObjectEvents + o.slot * npcs.OBJ_SIZE, 0) end
  end
  function g.step(over)
    local ctx = { flag = function(f) return g.flags[f] == true end,
      remove = function(lid) if lid == TREE and F.npc_obj(g.env, TREE) then drop(); g.flags[flag] = true end end }
    for k, v in pairs(over or {}) do ctx[k] = v end
    g.tick(ctx)
  end
  -- this player cuts it: the object goes on the action, then the script removes it
  function g.cut()
    local o = F.npc_obj(g.env, TREE)
    g.mem.write8(A.gObjectEvents + o.slot * npcs.OBJ_SIZE + 0x1C, CUT_ACT)
    for _ = 1, 4 do g.step({ script = true }) end
    drop(); g.flags[flag] = true
    g.step()
  end
  -- away to another map and back: the game loads the map again, its temporary flags clear and the tree stands
  function g.away()
    g.map = MAP + 1
    g.step({ on = false })
  end
  function g.back()
    g.map, g.flags = MAP, {}
    drop()
    F.npc_add(g.env, 4, TREE, 0, MAP, 12, 5, 1, STATIC)
    g.step()
  end
  function g.stands() return F.npc_obj(g.env, TREE) ~= nil end
  g.step()
  return g
end

-- `from`'s messages reach every other game (a relay); `seat` names the sender in a trio, nil in a pair
local function relay(from, seat, ...)
  local out = from.out
  from.out = {}
  for _, to in ipairs({ ... }) do
    for _, m in ipairs(out) do
      if m.t == "fq" then to.s:on_obstacle(m, { frame = to.frame, from = seat }) end
    end
  end
  return out
end

local function retold(msgs)
  local n = 0
  for _, m in ipairs(msgs) do if m.t == "fq" and m.w then n = n + 1 end end
  return n
end

-- the partner's "fq" comes while this game cannot show it, and the partner then leaves the map
local function cut_and_leave(hold, free)
  local b = tree_game()
  hold(b)
  b.s:on_obstacle({ t = "fq", g = 0, m = MAP, l = TREE, k = 1, x = 12, y = 5 }, { frame = b.frame })
  for _ = 1, 20 do b.step() end
  b.on = false
  b.s:partner_at(nil, 0, MAP + 1)
  for _ = 1, npcs.FO_WAIT * 3 do b.step() end
  free(b)
  for _ = 1, 400 do b.step() end
  assert(not b.stands(), "the tree stayed")
end

function T.a_tree_cut_while_this_game_is_in_a_menu_falls_when_it_closes()
  cut_and_leave(function(b) b.battle = true end, function(b) b.battle = false end) -- a menu or a battle: not the overworld
end

function T.a_tree_cut_during_a_long_script_falls_after_it()
  cut_and_leave(function(b) b.mem.write8(STATUS, 0) end, function(b) b.mem.write8(STATUS, 2) end)
end

function T.a_cut_tree_is_told_again_to_a_partner_who_comes_back()
  local a, b = tree_game(), tree_game()
  a.s:partner_at(nil, 0, MAP); b.s:partner_at(nil, 0, MAP)
  a.step(); b.step()
  a.cut(); relay(a, nil, b)
  for _ = 1, 3 do b.step() end
  for _ = 1, npcs.FO_ACT + 2 do b.step() end
  assert(not b.stands() and b.flags[TREE_FLAG], "the cut happens for the partner there")
  b.away(); a.s:partner_at(nil, 0, MAP + 1)
  a.step({ on = false })
  b.back(); assert(b.stands(), "a tree grows again for who comes back")
  a.s:partner_at(nil, 0, MAP)
  a.step()
  assert(retold(relay(a, nil, b)) == 1, "told once")
  b.step()
  assert(not b.stands() and b.flags[TREE_FLAG], "gone for who comes back, with no action to wait for")
  a.s:partner_at(nil, 0, MAP)
  a.step()
  assert(retold(a.out) == 0, "a partner that stays is told nothing more")
end

function T.a_tree_cut_alone_is_told_to_the_partner_who_arrives_later()
  local a, b = tree_game(), tree_game()
  a.s:partner_at(nil, 0, MAP + 1)
  a.cut({ on = false })
  a.out = {}
  for _ = 1, 3 do a.step({ on = false }) end
  a.s:partner_at(nil, 0, MAP)
  a.step({ paused = true })
  assert(retold(a.out) == 0, "nothing is said while a shared scene holds the objects")
  a.step()
  assert(retold(relay(a, nil, b)) == 1)
  b.step({ script = true })
  assert(b.stands(), "never removed under a script")
  b.step()
  assert(not b.stands())
end

function T.a_tree_that_grew_again_here_is_not_told()
  local a = tree_game()
  a.s:partner_at(nil, 0, MAP)
  a.step()
  a.cut()
  a.out = {}
  a.flags = {} -- a warp on the same map: the game loaded it again
  F.npc_add(a.env, 4, TREE, 0, MAP, 12, 5, 1, STATIC)
  a.step()
  a.s:partner_at(nil, 0, MAP + 1); a.s:partner_at(nil, 0, MAP)
  a.step()
  assert(retold(a.out) == 0)
  a.cut(); a.out = {}
  a.away(); a.back()
  a.s:partner_at(nil, 0, MAP + 1); a.s:partner_at(nil, 0, MAP)
  a.step()
  assert(retold(a.out) == 0, "nor what was cut before this game left the map")
end

function T.a_reset_partner_is_told_again_when_its_game_is_back()
  local a = tree_game()
  a.s:partner_at(nil, 0, MAP)
  a.step()
  a.cut()
  a.out = {}
  a.s:talker_gone(nil)
  a.s:partner_at(nil, 0, MAP)
  a.step()
  assert(retold(a.out) == 1)
end

function T.three_players_the_one_who_stays_tells_what_the_one_who_left_cut()
  local a, b, c = tree_game(), tree_game(), tree_game()
  a.s:partner_at(1, 0, MAP); b.s:partner_at(0, 0, MAP)
  a.step(); b.step()
  a.cut(); relay(a, 0, b)
  for _ = 1, npcs.FO_ACT + 4 do b.step() end
  assert(not b.stands())
  a.away(); b.s:partner_at(0, 0, MAP + 1); b.step()
  b.out = {}
  b.s:partner_at(2, 0, MAP)
  b.step()
  assert(retold(relay(b, 1, c)) == 1, "the one who stayed tells the third")
  c.step()
  assert(not c.stands())
end

-- Rusturf Tunnel's rocks: a permanent story flag, whose removal is the game's story ("Strength" is given for smashing one)
local STORY_FLAG = 0x3A3

function T.a_rock_with_a_story_flag_is_not_told_on_arrival()
  local a, b = tree_game(STORY_FLAG), tree_game(STORY_FLAG)
  a.s:partner_at(nil, 0, MAP + 1)
  a.cut({ on = false })
  a.out = {}
  a.s:partner_at(nil, 0, MAP)
  a.step()
  assert(retold(a.out) == 0, "the flag travels with the story, or is each player's own: never a retell")
  b.s:on_obstacle({ t = "fq", g = 0, m = MAP, l = TREE, k = 1, x = 12, y = 5, w = true }, { frame = b.frame })
  for _ = 1, 3 do b.step() end
  assert(b.stands() and not b.flags[STORY_FLAG], "nor taken from a partner")
end

-- what the partner smashes while this player is there: replayed in "together", each player's own story in "individual"
function T.a_story_rock_is_not_taken_from_a_partner_in_individual()
  for _, apart in ipairs({ false, true }) do
    local b = tree_game(STORY_FLAG)
    b.s:on_obstacle({ t = "fq", g = 0, m = MAP, l = TREE, k = 1, x = 12, y = 5 }, { frame = b.frame, apart = apart })
    for _ = 1, npcs.FO_ACT + 4 do b.step() end
    assert(b.stands() == apart and (b.flags[STORY_FLAG] == true) == not apart, "apart: " .. tostring(apart))
  end
  local b = tree_game() -- a tree's temporary flag is nobody's story: replayed in "individual" too
  b.s:on_obstacle({ t = "fq", g = 0, m = MAP, l = TREE, k = 1, x = 12, y = 5 }, { frame = b.frame, apart = true })
  for _ = 1, npcs.FO_ACT + 4 do b.step() end
  assert(not b.stands())
end

-- three players, the newcomer too far to hold the tree: two tell it, the first of them leaves, the other still has it gone
function T.three_players_the_note_stays_while_another_teller_is_here()
  local a, c, b = tree_game(), tree_game(), tree_game()
  F.npc_obj(b.env, TREE) -- (held: taken away below, as for a player at the far end of the map)
  local o = F.npc_obj(b.env, TREE)
  b.mem.write8(A.gObjectEvents + o.slot * npcs.OBJ_SIZE, 0)
  b.s:partner_at(0, 0, MAP); b.s:partner_at(2, 0, MAP)
  local msg = { t = "fq", g = 0, m = MAP, l = TREE, k = 1, x = 12, y = 5, w = true }
  b.s:on_obstacle(msg, { frame = b.frame, from = 0 })
  b.s:on_obstacle(msg, { frame = b.frame, from = 2 })
  b.s:partner_at(0, 0, MAP + 1)
  b.step()
  F.npc_add(b.env, 4, TREE, 0, MAP, 12, 5, 1, STATIC)
  b.step()
  assert(not b.stands(), "seat 2 is here and has it gone")
  -- and once nobody who has it gone is here, the note goes
  b.away(); b.back()
  b.mem.write8(A.gObjectEvents + F.npc_obj(b.env, TREE).slot * npcs.OBJ_SIZE, 0)
  b.s:partner_at(0, 0, MAP); b.s:partner_at(2, 0, MAP)
  b.s:on_obstacle(msg, { frame = b.frame, from = 0 })
  b.s:partner_at(0, 0, MAP + 1); b.s:partner_at(2, 0, MAP + 1)
  F.npc_add(b.env, 4, TREE, 0, MAP, 12, 5, 1, STATIC)
  b.step()
  assert(b.stands())
end

return T
