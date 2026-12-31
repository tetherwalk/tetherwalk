-- SPDX-License-Identifier: GPL-3.0-or-later

-- Two clients (host and guest) with an in-memory room relay and the simulated stub (test/fake.lua).
local F = require("test.fake")
local Coop = require("lib.coop")
local strings = require("lib.strings")
local mailbox = require("lib.mailbox")
local policy = require("lib.flagpolicy")
local loader = require("lib.loader")
local syms = require("data.symbols")
local flagsync = require("lib.flagsync")
local A = syms.addr
local T = {}

local function setup(pa, pb)
  local relay = F.relay()
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, table.unpack(pa))
  F.game_boot(envB, table.unpack(pb))
  envA.socket, envB.socket = relay.socket, relay.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  local w = { relay = relay, envA = envA, envB = envB, a = a, b = b }
  function w.frames(n)
    for _ = 1, n do
      relay.pump(a.sock or { poll = function() end }, b.sock or { poll = function() end })
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  function w.connect()
    assert(a:host("127.0.0.1"))
    w.frames(1)
    assert(a.in_room and a.is_host and not a.partner_present)
    assert(b:join(a.room, "127.0.0.1"))
    w.frames(3)
    assert(b.in_room and not b.is_host and a.partner_present and b.partner_present)
  end
  return w
end

local function partner_obj(env)
  for i = 1, 15 do
    local a = A.gObjectEvents + i * 0x24
    if env.mem.read8(a) & 1 == 1 and env.mem.read8(a + 8) == mailbox.PARTNER_LOCAL_ID then
      return i, env.mem.read16(a + 0x10) - 7, env.mem.read16(a + 0x12) - 7
    end
  end
end

-- A tree cut (or a rock smashed) by one player while the other, on the same map, is too far to hold the object: the engine's
-- removal does nothing there, so it is remembered and sent again when the object comes into view (lib/npcs.lua _gone_tick).
local TREE, TREE_SLOT = 3, 10
local function far_tree(action)
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  local K, acts = syms.const, require("data.npc").actions
  for _, env in ipairs({ w.envA, w.envB }) do
    F.npc_map(env, { { TREE, K.MT_FACE_DOWN, 0x13 } }) -- a temporary flag, as every tree's
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
  end
  function w.tree(env) F.npc_add(env, TREE_SLOT, TREE, 0, 9, 30, 30, 1, K.MT_FACE_DOWN) end
  function w.standing() return F.npc_obj(w.envB, TREE) ~= nil end
  w.tree(w.envA) -- only A holds it
  w.connect()
  w.frames(10)
  w.envA.mem.write8(A.gObjectEvents + TREE_SLOT * 0x24 + 0x1C, acts[action or "cut_tree"])
  w.frames(4)
  w.envA.mem.write8(A.gObjectEvents + TREE_SLOT * 0x24, 0) -- A's script removes it
  w.frames(20)
  return w
end

function T.a_tree_the_partner_cut_out_of_sight_is_gone_when_it_comes_into_view()
  for _, action in ipairs({ "cut_tree", "smash_rock" }) do
    local w = far_tree(action)
    w.tree(w.envB) -- B walks up: the game spawns it, its flag unset
    w.frames(6)
    assert(not w.standing(), action .. ": it must be removed in B once loaded")
    assert(#w.envB.removed_objs == 1, "one removal, not one a frame: " .. #w.envB.removed_objs)
    w.tree(w.envB) -- a warp onto the same map brings it back in B's game only: A's is still gone
    w.frames(6)
    assert(not w.standing(), action .. ": removed again")
  end
end

-- Rusturf Tunnel's rocks have a story flag: where each player has their own story ("individual"), the partner's smash is
-- not this player's, whose rock stays (removing it would set the flag here, and smashing one is what opens the tunnel)
function T.a_story_rock_the_partner_smashed_stays_in_individual()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  local K = syms.const
  for _, env in ipairs({ w.envA, w.envB }) do
    F.npc_map(env, { { TREE, K.MT_FACE_DOWN, 0x3A3 } })
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.npc_add(env, TREE_SLOT, TREE, 0, 9, 14, 12, 1, K.MT_FACE_DOWN)
  end
  w.connect()
  w.a.pair.rules = { free_mode = true }
  w.frames(40)
  w.envA.mem.write8(A.gObjectEvents + TREE_SLOT * 0x24 + 0x1C, require("data.npc").actions.smash_rock)
  w.frames(4)
  w.envA.mem.write8(A.gObjectEvents + TREE_SLOT * 0x24, 0)
  w.frames(400)
  local apart, standing = policy.individual, F.npc_obj(w.envB, TREE) ~= nil
  policy.individual = false
  assert(apart, "the host's rule is in force")
  assert(standing and #(w.envB.removed_objs or {}) == 0, "B keeps its rock")
end

function T.a_far_cut_waits_while_a_script_is_open()
  local w = far_tree()
  w.envB.mem.write8(A.sGlobalScriptContextStatus, 0) -- B is talking to it
  w.tree(w.envB)
  w.frames(30)
  assert(w.standing(), "not removed under an open script")
  w.envB.mem.write8(A.sGlobalScriptContextStatus, 2)
  w.frames(6)
  assert(not w.standing(), "removed once the script ended")
end

function T.a_far_cut_is_forgotten_when_either_player_leaves_the_map()
  for _, who in ipairs({ "envA", "envB" }) do
    local w = far_tree()
    F.place_player(w[who], 0, 10, 3, 3, 1) -- the game brings it back in the cutter's game; the other starts its map over
    w.frames(20)
    F.place_player(w[who], 0, 9, 11, 10, 3)
    w.frames(20)
    w.tree(w.envB)
    w.frames(20)
    assert(w.standing(), who .. " left the map: the tree stands, as the game has it")
  end
  local w = far_tree()
  w.a:leave()
  w.frames(10)
  w.tree(w.envB)
  w.frames(20)
  assert(w.standing(), "the partner left the room: nothing is removed")
end

-- FireRed/LeafGreen CONTINUE replays past scenes ("Previously on your quest..."): the partner's live position may be on the
-- replayed map, and their sprite is not drawn into it. It is back when the recap is over.
function T.no_partner_sprite_inside_the_quest_log_recap()
  local was = A.gQuestLogState
  A.gQuestLogState = 0x0203ADFA -- FireRed's (lua/data/bpre/symbols.lua); the fake memory has it as plain RAM
  local ok, err = pcall(function()
    local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
    w.connect()
    w.frames(10)
    assert(partner_obj(w.envB), "B sees A before the recap")
    for _, st in ipairs({ 2, 3 }) do -- QL_STATE_PLAYBACK, QL_STATE_PLAYBACK_LAST
      w.envB.mem.write8(A.gQuestLogState, st)
      w.frames(10)
      F.place_player(w.envA, 0, 9, 10 + st, 10, 4)
      w.frames(10)
      assert(not partner_obj(w.envB), "no partner sprite inside the recap, state " .. st)
    end
    w.envB.mem.write8(A.gQuestLogState, 0)
    w.frames(20)
    local i, x = partner_obj(w.envB)
    assert(i and x == 13, "the partner is back where they stand once the recap is over")
  end)
  A.gQuestLogState = was
  assert(ok, err)
end

function T.partner_appears_and_follows()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  w.frames(10)
  local i, x, y = partner_obj(w.envA)
  assert(i and x == 14 and y == 10, "A must see B at (14,10)")
  local j, bx = partner_obj(w.envB)
  assert(j and bx == 10, "B must see A at (10,10)")
  -- B walks three tiles: A's object follows without teleporting at every step
  for step = 15, 17 do
    F.place_player(w.envB, 0, 9, step, 10, 4)
    w.frames(4)
  end
  _, x, y = partner_obj(w.envA)
  assert(x == 17 and y == 10)
  -- B goes to another map: A's object disappears
  F.place_player(w.envB, 0, 10, 3, 3, 1)
  w.frames(10)
  assert(not partner_obj(w.envA))
  -- and comes back: it reappears
  F.place_player(w.envB, 0, 9, 11, 10, 3)
  w.frames(10)
  _, x = partner_obj(w.envA)
  assert(x == 11)
end

-- A shared arrival (a warp that leaves both on one tile, no shared scene): the partner's sprite stands beside, on the first free
-- tile for this player's facing; nobody's real position moves. Walking apart, it goes back to the partner's real tile. Two games
-- that only load on one tile get the same (never on the player's own tile, before, they kept the sprite there).
function T.shared_arrival_puts_the_partner_beside()
  local follow = require("lib.follow")
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 10, 10, 1, 1 })
  for _, env in ipairs({ w.envA, w.envB }) do -- the map proper: a 30 x 30 layout inside the 40 x 40 grid below
    env.mem.write32(A.gMapHeader, 0x08F11240); env.mem.write32(0x08F11240, 30); env.mem.write32(0x08F11244, 30)
    env.mem.write32(follow.BACKUP_LAYOUT, 45); env.mem.write32(follow.BACKUP_LAYOUT + 4, 44); env.mem.write32(follow.BACKUP_LAYOUT + 8, 0x02030000)
  end
  w.connect()
  w.frames(10)
  local _, x, y = partner_obj(w.envA)
  assert(x == 11 and y == 10, "loaded on one tile: beside (east of a player who faces south), not on the player's tile")
  F.place_player(w.envA, 0, 8, 10, 10, 1) -- both go through a warp and arrive on one tile of map 0:9
  F.place_player(w.envB, 0, 8, 10, 10, 1)
  w.frames(10)
  F.place_player(w.envA, 0, 9, 10, 10, 1)
  F.place_player(w.envB, 0, 9, 10, 10, 1)
  for _, env in ipairs({ w.envA, w.envB }) do -- a 45 x 44 grid, all floor, but (11, 10) is a wall in A's game
    env.mem.write32(follow.BACKUP_LAYOUT, 45); env.mem.write32(follow.BACKUP_LAYOUT + 4, 44)
    env.mem.write32(follow.BACKUP_LAYOUT + 8, 0x02030000)
  end
  w.envA.mem.write16(0x02030000 + ((10 + 7) * 45 + 11 + 7) * 2, 0x0C00)
  w.frames(10)
  _, x, y = partner_obj(w.envA)
  assert(x == 9 and y == 10, "A faces south: east is a wall, so west")
  _, x, y = partner_obj(w.envB)
  assert(x == 11 and y == 10, "B faces south: east")
  assert(w.a.save:position().x == 10 and w.b.save:position().x == 10, "nobody moved")
  F.place_player(w.envB, 0, 9, 10, 11, 1)
  w.frames(8)
  _, x, y = partner_obj(w.envA)
  assert(x == 10 and y == 11, "apart again: the real tile")
end

-- A shared scene: the partner's sprite stands one tile behind the partner's real tile, along the way the partner faced when
-- it got there; a wall behind keeps it on the real tile; the tile is not chosen again on a turn on the spot; nobody's real position
-- moves; after the scene it is back on the real tile.
function T.shared_scene_draws_the_partner_behind()
  local follow = require("lib.follow")
  local w = setup({ 0, 9, 10, 10, 2, 0 }, { 0, 9, 10, 10, 2, 1 })
  w.connect()
  w.frames(10)
  for _, env in ipairs({ w.envA, w.envB }) do -- a 30 x 30 map in a 45 x 44 grid, all floor
    env.mem.write32(A.gMapHeader, 0x08F11240); env.mem.write32(0x08F11240, 30); env.mem.write32(0x08F11244, 30)
    env.mem.write32(follow.BACKUP_LAYOUT, 45); env.mem.write32(follow.BACKUP_LAYOUT + 4, 44)
    env.mem.write32(follow.BACKUP_LAYOUT + 8, 0x02030000)
  end
  w.a.scene = { p = 1, sid = 1, state = "shared", role = "lead" }
  w.b.scene = { p = 1, sid = 1, state = "shared", role = "follow" }
  w.frames(10)
  local _, x, y = partner_obj(w.envA)
  assert(x == 10 and y == 11, "B faces north: A draws it one tile south")
  _, x, y = partner_obj(w.envB)
  assert(x == 10 and y == 11, "A faces north: B draws it one tile south")
  -- B walks to (12, 10) facing east: behind it is (11, 10); in A's game that tile is a wall: the sprite stays on the real tile
  w.envA.mem.write16(0x02030000 + ((10 + 7) * 45 + 11 + 7) * 2, 0x0C00)
  F.place_player(w.envB, 0, 9, 12, 10, 4)
  w.frames(12)
  _, x, y = partner_obj(w.envA)
  assert(x == 12 and y == 10, "a wall behind: the real tile")
  w.envA.mem.write16(0x02030000 + ((10 + 7) * 45 + 11 + 7) * 2, 0)
  F.place_player(w.envB, 0, 9, 14, 10, 4)
  w.frames(12)
  _, x, y = partner_obj(w.envA)
  assert(x == 13 and y == 10, "B at (14,10) facing east: one tile west of it")
  w.a.scene, w.b.scene = nil, nil
  w.frames(30)
  _, x, y = partner_obj(w.envA)
  assert(x == 14 and y == 10, "the scene is over: the partner's real tile")
  assert(w.a.save:position().x == 10 and w.a.save:position().y == 10, "nobody's real position moved")
end

-- The partner's object is never made twice: the client forgets its slot (the game kept the object when it reset callback1, or a
-- save brought it back) -> it takes the object it finds; a second one that gets in anyway is removed.
function T.never_two_partner_objects()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  w.frames(10)
  local function count(env)
    local n = 0
    for i = 0, 15 do
      local a = A.gObjectEvents + i * 0x24
      if env.mem.read8(a) & 1 == 1 and env.mem.read8(a + 8) == mailbox.PARTNER_LOCAL_ID then n = n + 1 end
    end
    return n
  end
  assert(count(w.envA) == 1)
  local i0 = partner_obj(w.envA)
  w.a.obj_id = nil -- what a stub reinstall does
  w.frames(10)
  assert(count(w.envA) == 1 and w.a.obj_id == i0, "the object that was there is taken again")
  -- a copy made behind the client's back (another slot, other map ids)
  local m, a = w.envA.mem, A.gObjectEvents + 9 * 0x24
  m.write8(a, 1); m.write8(a + 8, mailbox.PARTNER_LOCAL_ID); m.write16(a + 0x10, 20); m.write16(a + 0x12, 20)
  w.frames(10)
  assert(count(w.envA) == 1, "the extra object is removed")
  -- and the one left still follows
  F.place_player(w.envB, 0, 9, 15, 10, 4)
  w.frames(6)
  local _, x = partner_obj(w.envA)
  assert(x == 15, "the one left follows B")
end

-- The partner's follower is a drawing: nobody may be stopped by it (a story trigger can push a player back and leave it on the
-- tile in front). The game compares only the current elevation (low nibble) for collisions; the drawing priority (high) stays.
function T.the_partners_follower_blocks_nobody()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  w.frames(10)
  local m = w.envA.mem
  for k, lid in ipairs({ mailbox.FOLLOWER_LOCAL_ID, mailbox.FOLLOWER2_LOCAL_ID }) do
    local at = A.gObjectEvents + (8 + k) * 0x24
    m.write8(at, 1); m.write8(at + 8, lid); m.write8(at + 0x0B, 0x33)
  end
  local i = partner_obj(w.envA)
  m.write8(A.gObjectEvents + i * 0x24 + 0x0B, 0x33)
  w.a:_stub_lookup_ghosts()
  assert(m.read8(A.gObjectEvents + 9 * 0x24 + 0x0B) == 0x3F, "the follower is out of every collision")
  assert(m.read8(A.gObjectEvents + 10 * 0x24 + 0x0B) == 0x3F, "a trio's second follower too")
  assert(m.read8(A.gObjectEvents + i * 0x24 + 0x0B) == 0x33, "the partner's ghost stays as solid as it was")
end

-- A heard nothing from B for a while (one direction of the network down) and dropped B's avatar; B never noticed. When B's
-- news arrive again A says hello, and B answers with its position although it has not moved: the avatar comes back.
function T.partner_back_from_silence_reappears()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  w.frames(10)
  assert(partner_obj(w.envA))
  w.a:_pair_lost("test", false, true)
  w.frames(10)
  assert(w.a.peer_silent and not partner_obj(w.envA), "silent: avatar gone")
  w.frames(Coop.KEEPALIVE_EVERY + 20)
  assert(not w.a.peer_silent and partner_obj(w.envA), "B's position again without B moving")
end

function T.gate_follows_distance()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  local box = mailbox.new(w.envA.mem)
  w.connect()
  w.frames(5)
  assert(box:u8("GATE_CLOSED") == 0, "together: open")
  F.place_player(w.envB, 0, 9, 40, 10, 1)
  w.frames(5)
  assert(box:u8("GATE_CLOSED") == 1, "far: closed")
  F.place_player(w.envB, 0, 9, 12, 12, 1)
  w.frames(5)
  assert(box:u8("GATE_CLOSED") == 0)
  w.b:leave()
  w.frames(5)
  assert(not w.a.partner_present and box:u8("GATE_CLOSED") == 1, "no partner in the room: closed")
  w.a:leave()
  w.frames(5)
  assert(box:u8("GATE_CLOSED") == 0, "no room: original game")
end

function T.flags_and_vars_sync_live()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  w.connect()
  w.frames(25)
  local badge = policy.named.FLAG_BADGE01_GET
  F.set_flag(w.envA, badge)
  F.set_var(w.envA, 80, 3)
  F.set_flag(w.envA, 5) -- temporary: not shared
  w.frames(50)
  assert(F.flag(w.envB, badge) == 1 and F.var(w.envB, 80) == 3)
  assert(F.flag(w.envB, 5) == 0)
  -- and the other way round; no endless echo. This one says that an item was received: it goes in with the bike (test/owed_test.lua)
  w.envA.mem.write8(A.sGlobalScriptContextStatus, 2) -- no script running: A is free to be given it
  F.set_flag(w.envB, policy.named.FLAG_RECEIVED_BIKE)
  w.frames(50)
  assert(F.flag(w.envA, policy.named.FLAG_RECEIVED_BIKE) == 0 and not w.envA.gifts, "B has not chosen which one yet")
  F.gift_note(w.envB, mailbox.GIFT.ADD, syms.const.ITEM_ACRO_BIKE, 0, 1, syms.const.POCKET_KEY_ITEMS)
  w.frames(50)
  assert(F.flag(w.envA, policy.named.FLAG_RECEIVED_BIKE) == 1 and #w.envA.gifts == 1)
  w.frames(100)
  assert(F.flag(w.envA, badge) == 1 and F.flag(w.envB, badge) == 1)
end

-- An HM that a script gives A also reaches B (GIFT command, only if B lacks it); a Potion does not
function T.gifts_reach_partner()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  w.connect()
  w.frames(5)
  local K, G = syms.const, mailbox.GIFT
  w.envB.mem.write8(A.sGlobalScriptContextStatus, 2) -- no script running (CONTEXT_SHUTDOWN): B is free
  F.gift_note(w.envA, G.ADD, 13, 0, 1, 1)                -- Potion: only A
  F.gift_note(w.envA, G.ADD, K.ITEM_HM01, 0, 1, 3)       -- HM01: both
  F.gift_note(w.envA, G.MON, 374, 0, 5, 0)               -- Beldum: both
  w.frames(10)
  local g = w.envB.gifts or {}
  assert(#g == 2, "B receives the HM and the Pokémon, not the Potion: " .. #g)
  assert(g[1].kind == G.ADD and g[1].id == K.ITEM_HM01 and g[1].n == 1 and g[1].unique == 1)
  assert(g[2].kind == G.MON and g[2].id == 374 and g[2].n == 5)
  assert(not w.envA.gifts, "no echo: A receives nothing")
end

-- A Pokemon sold as often as the player pays for it (a prize counter's) is the buyer's alone; one a script gives once, paid or not,
-- still reaches both (lib/guide.lua sold_again reads the map's own scripts)
local function counter(m)
  local S = require("data.scriptops")
  local op, EVENTS, OBJS = S.op, 0x08F16000, 0x08F16100
  local function script(at, ...)
    for _, c in ipairs({ ... }) do
      m.write8(at, c[1])
      local len = S.len[c[1] + 1]
      for i = 1, len - 1 do m.write8(at + i, c[i + 1] or 0) end
      at = at + len
    end
  end
  local function w(v) return v & 0xFF, v >> 8 end
  m.write32(0x08F11100 + 4, EVENTS) -- F.world's header of (0, 9)
  m.write8(EVENTS, 2); m.write32(EVENTS + 4, OBJS)
  m.write32(OBJS + 16, 0x08F16200); m.write32(OBJS + 24 + 16, 0x08F16300)
  -- the counter: the species from a var, coins taken, nothing marked
  local lo, hi = w(0x4001)
  -- (a flag of its own screen, set and cleared again: Radical Red's counters)
  local x, y = w(0x913)
  script(0x08F16200, { op.setflag, x, y }, { op.setvar, lo, hi, w(63) }, { op.givemon, lo, hi, 9 }, { op.removecoins, w(180) },
    { op.clearflag, x, y }, { op["end"] })
  -- the seller of one: money taken, and the flag that says it was bought
  local a, b = w(129)
  script(0x08F16300, { op.givemon, a, b, 5 }, { op.removemoney, w(500) }, { op.setflag, w(0x246) }, { op["end"] })
end

function T.a_pokemon_sold_again_and_again_is_the_buyers_alone()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  F.world(w.envA); F.world(w.envB); counter(w.envA.mem); counter(w.envB.mem)
  w.connect()
  w.frames(5)
  local G = mailbox.GIFT
  w.envB.mem.write8(A.sGlobalScriptContextStatus, 2)
  F.gift_note(w.envA, G.MON, 63, 0, 9, 0) -- a prize, the species the counter's var holds
  F.gift_note(w.envA, G.MON, 63, 0, 9, 0) -- and again
  w.frames(20)
  assert(not w.envB.gifts, "a prize is the buyer's alone: " .. #(w.envB.gifts or {}))
  F.gift_note(w.envA, G.MON, 129, 0, 5, 0) -- sold once
  F.gift_note(w.envA, G.MON, 374, 0, 5, 0) -- given by no script of this map: as before
  w.frames(20)
  local g = w.envB.gifts or {}
  assert(#g == 2 and g[1].id == 129 and g[2].id == 374, "what is had once reaches both: " .. #g)
end

-- Story lock-step: a story script the field starts in A is stopped there; it starts in both games
-- at once (A asks, B holds still and says ready, both start), and each game gives its own gifts. A script that is not story runs
-- alone. A busy partner makes A wait (never alone); B cancels the wait; both at once: the host's counts; a disconnect lets go.
local P = 0x081E811F -- LittlerootTown_EventScript_GoSaveBirchTrigger (story, in the one-time table)
local function ls_pair(pb)
  local w = setup({ 0, 9, 10, 10, 1, 0 }, pb or { 0, 9, 10, 10, 1, 1 }) -- B on A's tile, facing its way: no walk first
  w.connect()
  w.frames(5)
  for _, env in ipairs({ w.envA, w.envB }) do
    env.held = 0
    env.keys = { get = function() return env.held end, clear = function(k) env.held = env.held & ~k end,
      add = function(k) env.held = env.held | k end }
  end
  function w.idle(env) env.mem.write8(A.sGlobalScriptContextStatus, 2); env.mem.write8(A.sLockFieldControls, 0) end
  function w.hold(c, env, keys, n) for _ = 1, n do env.held = keys; c:on_keys_read(); w.frames(1) end end
  w.idle(w.envA); w.idle(w.envB)
  w.frames(2)
  return w
end

-- B is also the key that runs and that skips text: held since before the request, or tapped again and again, it cancels nothing (the
-- question vanished from the partner's screen at once and the story stayed where it was)
function T.a_held_or_mashed_b_does_not_cancel_the_request()
  local w = ls_pair()
  w.a.pair.rules = { story_follow = "ask" }; w.frames(3)
  w.hold(w.a, w.envA, 2, 5) -- running
  F.field_start(w.envA, P); w.hold(w.a, w.envA, 2, 200)
  assert(w.a.ls_out and w.b.view.invite and w.b.view.invite.text:find("wants to go on"), "B held since before: the question stays")
  for _ = 1, 40 do w.hold(w.a, w.envA, 0, 4); w.hold(w.a, w.envA, 2, 6) end
  assert(w.a.ls_out and w.b.view.invite, "B tapped: the question stays")
  assert(w.b:invite_answer(true)); w.envA.held = 0; w.frames(6)
  assert(w.envA.scenes == 1 and w.envB.scenes == 1, "Go: the scene starts in both")
end

-- "ask", and the asked player walks into the same scene: both want it, so it starts (the two questions replaced each other)
function T.both_walking_into_the_same_scene_need_no_go()
  for _, first in ipairs({ "envA", "envB" }) do -- the host asks first, then the guest
    local w = ls_pair()
    w.a.pair.rules = { story_follow = "ask" }; w.frames(3)
    F.field_start(w[first], P); w.frames(20)
    assert(w.envA.scenes == nil and w.envB.scenes == nil, "asked, not started")
    F.field_start(w[first == "envA" and "envB" or "envA"], P); w.frames(10)
    assert(w.envA.scenes == 1 and w.envB.scenes == 1, first .. " asked first: it starts once in each game")
  end
  local w = ls_pair()
  w.a.pair.rules = { story_follow = "ask" }; w.frames(3)
  F.field_start(w.envA, P); F.field_start(w.envB, P); w.frames(10)
  assert(w.envA.scenes == 1 and w.envB.scenes == 1, "both at once")
end

-- A row of trigger tiles with a script per tile (the running shoes) is one scene; the same scripts further apart are not
function T.the_next_tile_of_a_scene_answers_the_question_too()
  local Q = 0x081E81ED -- LittlerootTown_EventScript_GiveRunningShoesTrigger3
  for _, first in ipairs({ "envA", "envB" }) do
    for _, far in ipairs({ 3, 4 }) do
      local w = ls_pair()
      local second = first == "envA" and "envB" or "envA"
      w.a.pair.rules = { story_follow = "ask" }
      F.place_player(w[second], 0, 9, 10 + far, 10, 1); w.frames(3)
      F.field_start(w[first], P); w.frames(20)
      F.field_start(w[second], Q); w.frames(10)
      local ran = w.envA.scenes ~= nil or w.envB.scenes ~= nil or w.a.ls_out == nil and w.b.ls_out == nil
      assert(ran == (far == 3), string.format("%s asked first, %d steps apart", first, far))
    end
  end
end

-- One tile per actor: where the asker's stand at the start (zg's `n`) wins over the talked NPC's tile at the ask (zq's `o`); two
-- different ones for the same NPC took turns until PLACE_WAIT ran out.
function T.the_talked_npc_is_placed_once_where_it_stands_at_the_start()
  local w, got = ls_pair(), nil
  w.b.npcs.place_all = function(_, _, _, _, list) got = list return true end
  local i = { lt = 2, o = { 5, 4, 2 }, n = { { 1, 9, 9, 1 }, { 2, 4, 4, 3 } }, place_at = w.b.frame }
  assert(w.b:_ls_placed({ group = 0, map = 9 }, i))
  assert(#got == 2 and got[2][1] == 2 and got[2][2] == 4, "the start's tile only")
  i.n = { { 1, 9, 9, 1 } }
  w.b:_ls_placed({ group = 0, map = 9 }, i)
  assert(#got == 2 and got[2][1] == 2 and got[2][2] == 5, "not in the start's list: the ask's tile")
end

-- FireRed's lab: one player has their starter and is parked until the other has chosen; the other walks to the exit instead, a story
-- moment. Each would wait for the other for good, so the parked game refuses and the one at the door can go and choose.
function T.a_parked_pick_never_leaves_the_partner_waiting_at_the_door()
  local w = ls_pair()
  local ctx, stand = A.sGlobalScriptContext, mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  w.b:_pst(1).ppark = { back = P, stand = stand }
  w.envB.mem.write32(ctx + 8, stand + 1); w.envB.mem.write8(A.sGlobalScriptContextStatus, 1)
  assert(not F.field_start(w.envA, P), "the field's own start is stopped")
  w.frames(1)
  assert(w.a.ls_out, "A asks at the door")
  w.frames(6)
  assert(w.a.ls_out == nil and w.b.ls_in == nil, "refused at once")
  assert(w.envA.mem.read8(A.sLockFieldControls) == 0, "A can walk back and choose")
  local said = string.format(require("lib.strings").get("note.cant_go_on"), "Player 2")
  local n = 0
  for _, t in ipairs(w.envA.notices) do if t == said then n = n + 1 end end
  assert(n == 1, "A is told that the partner cannot go on now: " .. n)
  w.b:_pst(1).ppark.done = true
  assert(not w.b:_field_parked(), "parked no more once both have chosen")
end

-- Three at Mt. Moon's fossils: the two parked ones stand on the only tiles below them. Their word that they wait makes their sprites
-- ones to walk through: not an answer, not a shared scene's step, not for a pick this player has made, not once they say it no more.
function T.a_partner_parked_at_a_pick_is_known_to_wait_for_this_player()
  local common = require("lib.coop.common")
  local groups = common.FIELD_PICKS
  assert(#groups == 0, "a game with field picks of its own")
  local w = ls_pair()
  local SID, FLAG = 0x08000001, 0x20
  groups[1] = { roots = {}, confirm = {}, done_flag = FLAG }
  w.a._pick_sid = function() return SID end
  local ok, err = pcall(function()
    w.a:_on_ls("zu", { s = SID, n = 1, c = 1 }, 1)
    w.a:_on_ls("zu", { s = 5, n = 1 }, 1)
    assert(not w.a:_waits_for_me(1), "an answer and a scene's step are no wait")
    w.a:_on_ls("zu", { s = SID, n = 1 }, 1)
    assert(w.a:_waits_for_me(1), "parked, and this player has not chosen")
    w.a.frame = w.a.frame + common.M.PARK_HEARD + 1
    assert(not w.a:_waits_for_me(1), "not said again: not waiting")
    F.set_flag(w.envA, FLAG)
    w.a:_on_ls("zu", { s = SID, n = 1 }, 1)
    assert(not w.a:_waits_for_me(1), "this player has chosen")
  end)
  groups[1] = nil
  assert(ok, err)
end

-- The same door as a real trigger tile, for the game that asks: an open floor whose tiles in `solid` ("x,y") are walls. A stands at
-- (10,10), facing south on the trigger; B stands at (bx, by) and is parked by w.park().
local function lab_door(solid, bx, by)
  local w = ls_pair({ 0, 9, bx or 14, by or 10, 1, 1 })
  local m, ev, coords, lay, grid = w.envA.mem, 0x08F00000, 0x08F00100, 0x08F00200, 0x02030000
  local follow = require("lib.follow")
  m.write32(A.gMapHeader, lay); m.write32(lay, 20); m.write32(lay + 4, 20)
  m.write32(A.gMapHeader + 4, ev); m.write8(ev + 2, 1); m.write32(ev + 12, coords); m.write32(coords + 12, P)
  m.write32(follow.BACKUP_LAYOUT, 35); m.write32(follow.BACKUP_LAYOUT + 4, 35); m.write32(follow.BACKUP_LAYOUT + 8, grid)
  for k in pairs(solid or {}) do
    local x, y = k:match("(%d+),(%d+)")
    m.write16(grid + ((tonumber(y) + 7) * 35 + tonumber(x) + 7) * 2, 0x0C00)
  end
  w.back = {}
  local orig = w.a.box.send
  w.a.box.send = function(b, c)
    if c.back then w.back[#w.back + 1] = { go = c.go, lock = m.read8(A.sLockFieldControls) } end
    return orig(b, c)
  end
  function w.park()
    local ctx, stand = A.sGlobalScriptContext, mailbox.ADDR + mailbox.OFF.UI_SCRIPT
    w.b:_pst(1).ppark = { back = P, stand = stand }
    w.envB.mem.write32(ctx + 8, stand + 1); w.envB.mem.write8(A.sGlobalScriptContextStatus, 1)
  end
  return w
end

-- Refused at the door, the player is stepped back off the trigger as Oak does: left on it, they walked on out without a starter
function T.a_refused_player_steps_back_off_the_trigger()
  for _, late in ipairs({ false, true }) do
    local w = lab_door()
    if late then w.envB.mem.write8(A.sGlobalScriptContextStatus, 1); w.envB.mem.write8(A.sLockFieldControls, 1) else w.park() end
    assert(not F.field_start(w.envA, P), "the field's own start is stopped")
    w.frames(late and 90 or 6)
    if late then
      assert(w.a.ls_out and #w.back == 0, "held while the answer is on the way")
      w.park(); w.frames(6)
    end
    assert(w.a.ls_out == nil and #w.back == 1, "one step back: " .. #w.back)
    assert(w.back[1].go == loader.BACK[1], "north, the way they came")
    assert(w.back[1].lock == 0, "the step's own script takes the controls")
    w.idle(w.envA); w.frames(5)
    assert(w.a.back == nil and w.envA.mem.read8(A.sLockFieldControls) == 0 and #w.back == 1, "free, once")
  end
end

-- Mt. Moon: the trainer's scene stands on the way to the fossil the parked partner waits for. Sent back, both would wait for ever,
-- so a scene that battles or moves the story on is played alone: no shared scene, and its battle is this player's at once.
function T.a_scene_on_the_way_to_the_choice_is_played_alone()
  local scenes = { battle = { 0x69, 0x5C }, story = { 0x69, 0x16, 0x50, 0x40, 0x63, 0x00, 0x02 } } -- lockall, trainerbattle / setvar
  for name, bytes in pairs(scenes) do
    local w = lab_door(); w.park()
    local m, sent, orig = w.envA.mem, {}, w.a.box.send
    for k, b in ipairs(bytes) do m.write8(P + k - 1, b) end
    w.a.box.send = function(b, c) if c.cmd == mailbox.CMD.SCENE then sent[#sent + 1] = c end return orig(b, c) end
    F.field_start(w.envA, P); w.frames(8)
    assert(#w.back == 0 and w.a.back == nil, name .. ": not stepped back")
    assert(#sent == 1 and sent[1].go == P and sent[1].side == "alone", name .. ": started here, once: " .. #sent)
    assert(not w.a.ls_out and not (w.a.scene and w.a.scene.state == "shared") and not w.a.snap, name .. ": no scene of the two")
    assert(w.b:_field_parked() and not w.b.ls_in, name .. ": the partner still waits for the choice")
    m.write8(A.sGlobalScriptContextStatus, 1); w.a.ls_solo = P
    m.write16(A.gTrainerBattleOpponent_A, 170); w.a:_on_trainer_battle()
    assert(w.a.pb_fallback and not w.a.pb_request, name .. ": the original battle, the partner is not asked")
    w.idle(w.envA); w.a.pb_fallback = false; w.a:_ls_start(w.a.save:position())
    assert(not w.a.ls_solo, name .. ": over with its script")
  end
end

-- A pair battle that starts half way through a step takes the step's end away, and with it the trigger of that tile: the player came
-- back on it and walked on past the scene. The request waits for the step (refused as busy, it is asked again).
function T.a_battle_does_not_take_a_step_onto_a_due_trigger()
  local w = lab_door()
  local m, sent, mon = w.envA.mem, {}, string.rep("cd", 100)
  local e, V = m.read32(m.read32(A.gMapHeader + 4) + 12), 0x50
  m.write16(e, 10); m.write16(e + 2, 10); m.write16(e + 6, 0x4000 + V); m.write16(e + 8, 3)
  w.a.send = function(_, x) sent[#sent + 1] = x; return true end
  local function ask(moving, var, sid)
    m.write8(A.gPlayerAvatar + 3, moving); m.write16(w.a.save:sb1() + syms.const.SB1_VARS + V * 2, var)
    w.a:_on_pair_request({ t = "pb", a = 0, b = 0, tid = 5, s = sid, w = true, wa = mon, wb = mon, lone = false, keep_b = false })
    return sent[#sent]
  end
  local no = ask(1, 3, 41)
  assert(no.t == "pb_no" and no.why == "busy" and not w.a.pair:busy(), "half way onto a due trigger: asked again later")
  m.write8(A.gPlayerAvatar + 2, 2)
  assert(ask(0, 3, 45).t == "pb_no", "the first frame of a step from a standstill: on the tile, its transition not started")
  m.write8(A.gPlayerAvatar + 2, 0)
  w.a.back = { dir = 1, x = 10, y = 10 }
  assert(ask(0, 3, 42).t == "pb_no", "about to be stepped off it")
  w.a.back = nil
  assert(ask(1, 4, 43).t == "pb_ok", "a trigger that is not due stops nothing")
  w = lab_door(); m, sent = w.envA.mem, {}
  w.a.send = function(_, x) sent[#sent + 1] = x; return true end
  assert(ask(0, 3, 44).t == "pb_ok", "standing on it: nothing is lost")
end

-- The step ignores collisions, so it is never sent into a wall or off the map, nor onto someone: that waits, for so long at most
function T.a_refused_player_is_not_stepped_into_anything()
  local w = lab_door({ ["10,9"] = true }); w.park()
  F.field_start(w.envA, P); w.frames(20)
  assert(#w.back == 0 and w.a.back == nil and w.envA.mem.read8(A.sLockFieldControls) == 0, "a wall behind: let go where they stand")
  w = lab_door(nil, 10, 9); w.park() -- the partner stands behind
  F.field_start(w.envA, P); w.frames(100)
  assert(#w.back == 0 and w.a.back and w.envA.mem.read8(A.sLockFieldControls) == 1, "held while the partner stands there")
  w.a.remote.x = 14; w.b.save:position(); w.envB.mem.write16(w.b.save:sb1(), 14); w.frames(20)
  assert(#w.back == 1, "stepped back once the tile is clear: " .. #w.back)
  w = lab_door(nil, 10, 9); w.park()
  F.field_start(w.envA, P); w.frames(Coop.BACK_WAIT + 40)
  assert(#w.back == 0 and w.a.back == nil and w.envA.mem.read8(A.sLockFieldControls) == 0, "never held for good")
end

-- Every other refusal leaves the player where they stand, free: the partner's Later, one who has done it already or is not together
function T.only_a_partner_parked_in_a_pick_steps_the_player_back()
  for _, why in ipairs({ "later", "already done here", "not together" }) do
    local w = lab_door()
    w.envB.mem.write8(A.sGlobalScriptContextStatus, 1); w.envB.mem.write8(A.sLockFieldControls, 1)
    F.field_start(w.envA, P); w.frames(6)
    w.a:_on_ls("zn", { s = w.a.ls_out.s, why = why }); w.frames(6)
    assert(#w.back == 0 and w.a.back == nil and w.envA.mem.read8(A.sLockFieldControls) == 0, why .. ": " .. #w.back)
  end
end

-- The giver keeps a thing for this player, whose bag was full when the scene gave to both: the partner has theirs, so it is played alone.
-- One whose thing comes by itself (an HM) is refused as ever.
function T.a_giver_who_had_no_room_gives_to_this_player_alone()
  local STORY = require("lib.coop.common").STORY
  for flag, alone in pairs({ [0x110] = true, [0x89] = false }) do -- the Exp. Share, HM01
    local at
    for p, f in pairs(STORY) do if f == flag then at = p end end
    for _, bx in ipairs(alone and { 12, 40 } or { 12 }) do
      local w = ls_pair()
      F.set_flag(w.envB, flag)
      if bx == 40 then w.envB.mem.write8(w.b.save:sb1() + 5, 11) end -- the partner is on another map
      local sent, box = {}, w.a.box.send
      w.a.box.send = function(b, x) if x.cmd == mailbox.CMD.SCENE then sent[#sent + 1] = x end return box(b, x) end
      F.field_start(w.envA, at); w.frames(10)
      local told = string.format("0x%X, partner at %d: %d started", flag, bx, #sent)
      if alone then assert(#sent == 1 and sent[1].go == at and sent[1].side == "alone" and not w.a.ls_out, told)
      else assert(#sent == 0, told) end
      assert((w.envB.scenes or 0) == 0 and not w.b.ls_in, told .. ": nothing in the partner's game")
    end
  end
end

-- A scene the map starts by itself (Rusturf Tunnel's, once the rock is gone): the engine tries it before it reads the keys, on every
-- free frame, so while the partner is away it must not be tried again and again (neither player could walk or open the menu).
-- w.field(env): what the game does with one free frame; true when the player's keys are read.
local function frame_scene(ax, bx)
  local w = ls_pair({ 0, 9, bx or 12, 10, 1, 1 })
  local V, h, tab, ent = 0x9A, 0x08F11100, 0x08F14001, 0x08F14101
  local function put32(m, a, v) for k = 0, 3 do m.write8(a + k, (v >> (8 * k)) & 0xFF) end end
  for _, env in ipairs({ w.envA, w.envB }) do
    local m = env.mem
    F.world(env)
    m.write32(h + 8, tab); m.write8(tab, 2); put32(m, tab + 1, ent); m.write8(tab + 5, 0)
    m.write8(ent, V); m.write8(ent + 1, 0x40); m.write8(ent + 2, 4); m.write8(ent + 3, 0); put32(m, ent + 4, P)
    m.write8(ent + 8, 0); m.write8(ent + 9, 0)
    m.write32(A.gMapHeader + 8, tab)
  end
  w.tab, w.V, w.ran, w.walks = tab, V, {}, {}
  for _, c in ipairs({ w.a, w.b }) do -- the game runs what Coop sends: a walk ends on its tile, the scene moves the var on
    local send, env = c.box.send, c.env
    c.box.send = function(b, cmd)
      if cmd.move or cmd.ls then
        c.on_ran = function()
          if cmd.move then
            F.place_player(env, 0, 9, cmd.move.x, cmd.move.y, cmd.move.d)
            w.walks[#w.walks + 1] = c == w.a and "A" or "B"
          else
            w.ran[c], w.at = (w.ran[c] or 0) + 1, w.at or {}
            w.at[c] = c.save:position().x
            w.due(c, 6)
          end
          w.idle(env)
        end
      end
      return send(b, cmd)
    end
  end
  function w.scripts(env) return env.mem.read32(A.gMapHeader + 8) end
  function w.due(c, v) c.env.mem.write16(c.save:sb1() + syms.const.SB1_VARS + V * 2, v or 4) end
  function w.field(env, c)
    local m = env.mem
    if m.read8(A.sLockFieldControls) ~= 0 or m.read8(A.sGlobalScriptContextStatus) ~= 2 then return false end
    if w.scripts(env) == 0 or c.save:var(V) ~= 4 then return true end
    F.field_start(env, P)
    return false
  end
  function w.play(n) -- n frames of both games; how many of them each player's keys were read
    local a, b = 0, 0
    for _ = 1, n do
      if w.field(w.envA, w.a) then a = a + 1 end
      if w.field(w.envB, w.b) then b = b + 1 end
      w.frames(1)
      for _, c in ipairs({ w.a, w.b }) do
        if c.on_ran and c.env.mem.read8(A.sGlobalScriptContextStatus) == 0 then
          local f = c.on_ran
          c.on_ran = nil; f()
        end
      end
    end
    return a, b
  end
  if ax then F.place_player(w.envA, 0, 9, ax, 10, 1) end
  w.frames(3)
  return w
end

function T.a_map_scene_that_waits_for_the_partner_leaves_the_controls()
  local w = frame_scene(1, 18)
  w.due(w.a) -- A's step made it due; the var reaches B as any other
  w.play(20)
  assert(w.b.save:var(w.V) == 4, "due in both games")
  local a, b = w.play(60)
  assert(a > 50 and b > 50, "both can walk and open the menu: " .. a .. " and " .. b .. " of 60 frames")
  assert(not w.ran[w.a] and not w.ran[w.b], "the scene still waits")
  -- a menu or a battle needs the map's scripts: they are back while the controls are locked
  w.envA.mem.write8(A.sLockFieldControls, 1); w.play(2)
  assert(w.scripts(w.envA) == w.tab, "put back for whatever locks the controls")
  w.idle(w.envA)
  assert(w.play(20) > 15, "and the controls stay after it")
  -- they meet, away from the tile where it came due: it plays from that tile, once in each game
  F.place_player(w.envA, 0, 9, 9, 10, 3); F.place_player(w.envB, 0, 9, 10, 10, 1)
  w.play(200)
  assert(w.ran[w.a] == 1 and w.ran[w.b] == 1, "once in each game: " .. tostring(w.ran[w.a]) .. ", " .. tostring(w.ran[w.b]))
  assert(w.at[w.a] == 1 and w.at[w.b] == 1, "both on the tile where it came due: " .. w.at[w.a] .. ", " .. w.at[w.b])
  assert(w.scripts(w.envA) == w.tab and w.scripts(w.envB) == w.tab, "the map has its scripts again")
  assert(w.play(20) == 20 and not w.a.frame_wait and not w.b.frame_wait, "over")
end

-- Nobody to wait for any more ("individual"): the scene plays alone, from its tile
function T.a_waiting_map_scene_plays_alone_in_individual()
  local w = frame_scene(1, 18)
  w.due(w.a); w.play(20)
  F.place_player(w.envA, 0, 9, 5, 10, 4); w.play(5)
  assert(w.a.frame_wait and w.a.frame_wait.x == 1, "it waits, and its tile is kept")
  local at
  local start = F.field_start
  F.field_start = function(env, p)
    if start(env, p) and env == w.envA then at = at or w.a.save:position().x end
  end
  w.a.pair.rules = { free_mode = true }
  w.play(8)
  F.field_start = start
  assert(at == 1, "started by the game itself, with the player back on its tile: " .. tostring(at))
end

-- The partner it waits for leaves the room: the player keeps the controls, the scene goes on waiting as Together does (their
-- seat may be taken again), and "individual" plays it
function T.a_waiting_map_scene_of_a_partner_who_left_keeps_the_controls_and_plays_in_individual()
  local w = frame_scene(1, 18)
  w.due(w.a); w.play(20)
  assert(w.a.frame_wait and not w.ran[w.a], "it waits")
  w.b.link = nil
  w.a:_handle({ t = "peer_left", quit = true })
  local played = false
  local start = F.field_start
  F.field_start = function(env, p) if env == w.envA then played = true end return start(env, p) end
  local function alone(n)
    local read = 0
    for _ = 1, n do
      if w.field(w.envA, w.a) then read = read + 1 end
      w.a:on_frame(); F.stub_frame(w.envA)
      if w.a.on_ran and w.envA.mem.read8(A.sGlobalScriptContextStatus) == 0 then local f = w.a.on_ran; w.a.on_ran = nil; f() end
    end
    return read
  end
  local read = alone(300)
  assert(read > 250 and not played, "controls, and no scene alone: " .. read)
  w.a.pair.rules = { free_mode = true }
  alone(30)
  F.field_start = start
  assert(played and w.scripts(w.envA) == w.tab, "individual: the scripts are back and the scene plays")
end

-- "ask", side by side: the partner's Later (or a B) ended the request, and the engine tried the scene again on the next frame, so the
-- player could never walk nor open the menu. The refused scene rests for a while and is asked again after it.
function T.a_refused_map_scene_leaves_the_controls_for_a_while()
  local w = frame_scene(10, 12)
  w.a.pair.rules = { story_follow = "ask" }; w.frames(3)
  local function later() return w.b.ls_in ~= nil and w.b:invite_answer(false) end
  w.due(w.a); w.envB.mem.write8(A.sLockFieldControls, 1) -- B reads a menu: only A's game tries the scene
  local asked, free = 0, 0
  for _ = 1, 200 do
    free = free + w.play(1)
    if later() then asked = asked + 1 end
  end
  assert(free > 150, "A walks after a Later: " .. free .. " of 200 frames, asked " .. asked .. " times")
  assert(asked == 1, "and B is not asked at once again: " .. asked)
  for _ = 1, 700 do w.play(1); if later() then asked = asked + 1 end end
  assert(asked == 2, "asked again later: " .. asked)
end

-- A walk is no way from the water to a tile on land (the player would surf on the ground): the scene waits until they are ashore
function T.a_waiting_map_scene_does_not_walk_a_surfer_ashore()
  local w = frame_scene(1, 18)
  w.due(w.a); w.play(20)
  F.place_player(w.envA, 0, 9, 9, 10, 3); w.envA.mem.write8(A.gPlayerAvatar, 8)
  F.place_player(w.envB, 0, 9, 10, 10, 1); w.play(100)
  assert(#w.walks == 0 and not w.ran[w.a], "surfing: it waits, " .. #w.walks .. " walks")
  w.envA.mem.write8(A.gPlayerAvatar, 1); w.play(400)
  assert(w.ran[w.a] == 1 and w.at[w.a] == 1, "ashore: it plays from its tile")
end

-- A state saved while the map's scripts were out, loaded by a client that knows nothing of it
function T.a_state_saved_while_a_map_scene_waited_gets_the_scripts_back()
  local w = frame_scene(1, 18)
  w.due(w.a); w.play(20)
  assert(w.scripts(w.envA) == 0, "out")
  w.a.frame_wait = nil; w.frames(1)
  assert(w.scripts(w.envA) == w.tab, "back")
end

-- The partner's whole story comes again (a load, a new connection) and says what this game already had: the scene is still its own
function T.a_map_scene_told_again_is_still_of_whose_step_made_it_due()
  local w = frame_scene(1, 18)
  w.due(w.a); w.play(20)
  w.a.sync:apply({}, { { w.V, 4 } }, w.a:_io())
  assert(w.a.sync.told[w.V] ~= 4 and w.b.sync.told[w.V] == 4, "told only to the partner")
end

-- After a load both games may take it for their own: neither waits for the other for ever
function T.a_map_scene_both_take_for_their_own_still_plays()
  local w = frame_scene(1, 18)
  w.due(w.a); w.play(20)
  w.a.frame_wait.theirs, w.b.frame_wait.theirs = false, false
  F.place_player(w.envA, 0, 9, 16, 10, 4); w.play(1500)
  assert(w.ran[w.a] == 1 and w.ran[w.b] == 1, "once in each game")
end

-- The player whose step made it due opens a menu beside the partner: the partner's game, tired of waiting, asks from ITS tile
function T.a_map_scene_runs_from_the_tile_of_whose_step_made_it_due()
  for _, who in ipairs({ "a", "b" }) do -- the host's step, then the guest's
    local w = frame_scene(who == "a" and 1 or 18, who == "a" and 18 or 1)
    local own, other = w[who], w[who == "a" and "b" or "a"]
    w.due(own); w.play(20)
    F.place_player(own.env, 0, 9, 16, 10, 4)
    own.env.mem.write8(A.sLockFieldControls, 1); w.play(400)
    w.idle(own.env); w.play(400)
    assert(w.ran[own] == 1 and w.ran[other] == 1, who .. ": once in each game")
    assert(w.at[own] == 1 and w.at[other] == 1, who .. ": both on its tile: " .. w.at[own] .. ", " .. w.at[other])
  end
end

-- The same with the request first: it reaches the other game while its script still runs, and only then does that script park.
function T.a_request_held_when_the_pick_parks_is_refused_then()
  local w = ls_pair()
  local ctx, stand = A.sGlobalScriptContext, mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  w.envB.mem.write8(A.sGlobalScriptContextStatus, 1); w.envB.mem.write8(A.sLockFieldControls, 1) -- B's own scene, not parked yet
  assert(not F.field_start(w.envA, P), "the field's own start is stopped")
  w.frames(6)
  assert(w.a.ls_out and w.b.ls_in and not w.b.ls_in.state, "B holds the request")
  w.b:_pst(1).ppark = { back = P, stand = stand }
  w.envB.mem.write32(ctx + 8, stand + 1)
  w.frames(6)
  assert(w.a.ls_out == nil and w.b.ls_in == nil, "refused once B is parked")
  assert(w.envA.mem.read8(A.sLockFieldControls) == 0, "A can walk back and choose")
end

function T.story_starts_in_both_or_not_at_all()
  local w = ls_pair()
  local K, G = syms.const, mailbox.GIFT
  assert(w.a.box:u8("LOCKSTEP") == 1 and w.b.box:u8("LOCKSTEP") == 1, "together with a partner: lock-step on")
  assert(not F.field_start(w.envA, P), "the field's own start is stopped")
  w.frames(1)
  assert(w.a.ls_out and w.envA.mem.read8(A.sLockFieldControls) == 1, "A asks and holds still")
  w.frames(6)
  assert(w.envA.scenes == 1 and w.envB.scenes == 1, "the scene starts in both games")
  assert(w.a.scene.role == "lead" and w.b.scene.role == "follow" and w.b.scene.state == "shared")
  assert(w.a.held_start and w.b.held_start and w.a.held_start.p == P)
  F.gift_note(w.envA, G.ADD, K.ITEM_HM01, 0, 1, 3)
  F.gift_note(w.envB, G.ADD, K.ITEM_HM01, 0, 1, 3)
  w.frames(5)
  assert(not w.envA.gifts and not w.envB.gifts, "each game gave its own: no delivery either way")
  w.idle(w.envA); w.idle(w.envB)
  w.frames(2)
  assert(w.a.scene == nil and w.b.scene == nil and w.envB.scenes == 1, "over, no echo")
  -- a script that is not story (NPC chatter) runs alone
  assert(F.field_start(w.envA, 0x081E8022))
  w.frames(6)
  assert(w.envB.scenes == 1 and w.a.ls_out == nil)
  w.idle(w.envA); w.frames(2)
  -- B busy (talking to someone): A waits, held, as long as it takes; nothing runs alone
  w.envB.mem.write8(A.sLockFieldControls, 1); w.envB.mem.write8(A.sGlobalScriptContextStatus, 0)
  F.field_start(w.envA, P)
  w.frames(1000)
  assert(w.envA.scenes == 1 and w.envB.scenes == 1 and w.a.ls_out, "nothing starts while B is busy")
  assert(w.envA.mem.read8(A.sLockFieldControls) == 1 and w.a.view.invite.text == "Waiting for Player 2...")
  w.idle(w.envB)
  w.frames(6)
  assert(w.envA.scenes == 2 and w.envB.scenes == 2, "B free: it starts in both")
  w.idle(w.envA); w.idle(w.envB); w.frames(2)
  -- B busy again; A gives up with the B button: both let go
  w.envB.mem.write8(A.sLockFieldControls, 1); w.envB.mem.write8(A.sGlobalScriptContextStatus, 0)
  F.field_start(w.envA, P); w.frames(3)
  w.hold(w.a, w.envA, 0, 1); w.hold(w.a, w.envA, 2, 50); w.envA.held = 0
  w.frames(3)
  assert(w.a.ls_out == nil and w.b.ls_in == nil and w.envA.mem.read8(A.sLockFieldControls) == 0, "cancelled")
  w.idle(w.envB); w.frames(5)
  assert(w.envB.scenes == 2, "a cancelled request never starts later")
  -- both press at once: the host's request counts, the scene starts once in each game
  F.field_start(w.envA, P); F.field_start(w.envB, P)
  w.frames(8)
  assert(w.envA.scenes == 3 and w.envB.scenes == 3, "once each")
  assert(w.a.scene.role == "lead" and w.b.scene.role == "follow", "the host leads")
  w.idle(w.envA); w.idle(w.envB); w.frames(2)
  -- B leaves while A waits: A lets go
  w.envB.mem.write8(A.sLockFieldControls, 1); w.envB.mem.write8(A.sGlobalScriptContextStatus, 0)
  F.field_start(w.envA, P); w.frames(3)
  w.b:leave(); w.frames(5)
  assert(w.a.ls_out == nil and w.envA.mem.read8(A.sLockFieldControls) == 0, "the partner left: nothing holds A")
  assert(w.a.box:u8("LOCKSTEP") == 0)
end

-- Probe: the "zx" a ready follower sends when a newer request arrives carries the ASKER's counter
-- (i.s); the asker's `zx` handler compares it with its own ls_in.s, which counts the PARTNER's requests. The counters differ here.
-- Reachable flow: the asker's request is dropped silently and asked again; nothing may break, the new request goes through.
-- (A stale zx under the asker's counter that met a partner request with the same number would drop it: not reachable in a duo, see the notes.)
function T.zx_counters_follower_ready_then_newer_request()
  local w = ls_pair()
  w.a.ls_n = 4 -- A's counter runs ahead of B's (B has never asked): s = 5 against 0
  local sent = {}
  local bsend = w.b.send
  w.b.send = function(self, m) if m.t == "zx" then sent[#sent + 1] = m end return bsend(self, m) end
  w.envB.mem.write8(A.sLockFieldControls, 1); w.envB.mem.write8(A.sGlobalScriptContextStatus, 0) -- B busy: A waits
  F.field_start(w.envA, P); w.frames(3)
  assert(w.a.ls_out and w.a.ls_out.s == 5 and w.b.ls_n == 0)
  w.b.ls_in = { s = 5, p = P, g = 0, m = 9, lt = 0, f = 0, ask = false, go = false, state = "ready", from = nil } -- B had answered ready
  -- A's side forgets its request without a word (what a lock-step flicker does), then asks again: s = 6
  w.a.ls_out = nil
  w.envB.mem.write8(A.sLockFieldControls, 0); w.envB.mem.write8(A.sGlobalScriptContextStatus, 2)
  F.field_start(w.envA, P); w.frames(2)
  assert(#sent == 1 and sent[1].s == 5, "B lets go of the old request, under the ASKER's counter 5, not its own 0")
  w.frames(12)
  assert(w.envA.scenes == 1 and w.envB.scenes == 1, "the newer request goes through in both games")
  assert(w.a.ls_out == nil and w.b.ls_in == nil)
end

-- A start the game refused for an instant is dropped when the partner goes in that very frame: nothing runs "with" nobody.
function T.a_refused_scene_start_is_dropped_when_the_partner_goes_in_that_frame()
  local w = ls_pair()
  local stub, refused = F.stub_frame, false
  F.stub_frame = function(env)
    local at = mailbox.ADDR + mailbox.OFF.CMD
    if not refused and env == w.envA and env.mem.read8(at) == mailbox.CMD.SCENE then
      refused = true
      env.mem.write8(mailbox.ADDR + mailbox.OFF.CMD_RESULT, 1); env.mem.write8(at, 0)
    end
    stub(env)
  end
  F.field_start(w.envA, P)
  for _ = 1, 60 do -- the refusal is read on A's next frame, the same one that would try again
    w.frames(1)
    if refused then break end
  end
  assert(refused and not w.envA.scenes)
  w.b:leave(); w.frames(5)
  F.stub_frame = stub
  assert(refused, "the start was refused once")
  assert(w.a.ls_again == nil and w.envA.scenes == nil, "the partner is gone: no start, not " .. tostring(w.envA.scenes))
  assert(w.a.ls_pend == nil and w.envA.mem.read8(A.sLockFieldControls) == 0, "and nothing holds A")
end

-- A script that ends right after its `warp` gives the controls back while the old map still fades out: held until the load, and never
-- for ever (a load that does not come frees the player).
function T.the_controls_are_held_while_a_warp_fades_out_and_only_then()
  local w = ls_pair()
  local m = w.envA.mem
  local function lock() return m.read8(A.sLockFieldControls) end
  m.write32(A.gFieldCallback, 0x08000001); w.frames(2)
  assert(lock() == 1, "held while the load is due")
  m.write32(A.gFieldCallback, 0); m.write8(A.sLockFieldControls, 0); w.frames(5) -- the load, which frees them itself
  assert(lock() == 0, "free on the new map")
  m.write32(A.gFieldCallback, 0x08000001); w.frames(100)
  assert(lock() == 1, "held again for the next warp")
  m.write8(A.sLockFieldControls, 0); w.frames(1)
  assert(lock() == 1, "a release in the middle does not end it")
  w.frames(300); m.write8(A.sLockFieldControls, 0); w.frames(5)
  assert(lock() == 0, "nothing loaded in all that time: the player walks")
end

-- A warp already under way loads the next map under a request: the asker gives it up (it held still in the new map for an answer
-- nobody could give).
function T.a_scene_request_is_dropped_when_its_map_is_left()
  local w = ls_pair()
  w.envB.mem.write8(A.sLockFieldControls, 1) -- B reads a box: the request waits
  F.field_start(w.envA, P); w.frames(6)
  assert(w.a.ls_out and w.b.ls_in and w.a.holding, "A asks and holds still")
  F.place_player(w.envA, 0, 10, 5, 5, 1); w.frames(6)
  assert(w.a.ls_out == nil and w.b.ls_in == nil, "the request ended in both games")
  assert(w.envA.mem.read8(A.sLockFieldControls) == 0, "and A walks")
  w.envB.mem.write8(A.sLockFieldControls, 0); w.frames(30)
  assert(not w.envA.scenes and not w.envB.scenes, "and it starts nowhere")
end

-- An older build keeps its request on the next map and holds still for the answer: it is refused there, and lets go.
function T.a_request_an_older_partner_took_to_another_map_is_refused()
  local w = ls_pair()
  w.a._ls_map_left = function() end -- alpha 4
  w.envB.mem.write8(A.sLockFieldControls, 1)
  F.field_start(w.envA, P); w.frames(6)
  assert(w.a.ls_out and w.b.ls_in, "A asks")
  w.frames(60)
  assert(w.a.ls_out and w.b.ls_in, "and it stands while A is on its map")
  F.place_player(w.envA, 0, 10, 5, 5, 1); w.frames(30)
  assert(w.a.ls_out == nil and w.b.ls_in == nil, "refused once A is seen elsewhere")
  assert(w.envA.mem.read8(A.sLockFieldControls) == 0, "and A walks")
end

-- Asked for a trigger tile's scene while busy, the partner takes the stairs: refused, and the asker steps back off the tile. It stood
-- still on it until the partner came back. A talk's request still waits for them.
function T.an_asked_partner_who_leaves_the_map_refuses_a_trigger_tile()
  for _, tile in ipairs({ true, false }) do
    local w = lab_door()
    for _, o in ipairs({ 0, 2, 12 }) do w.envB.mem.write32(0x08F00000 + o, w.envA.mem.read32(0x08F00000 + o)) end
    w.envB.mem.write32(A.gMapHeader + 4, 0x08F00000); w.envB.mem.write32(0x08F0010C, tile and P or P + 4)
    w.envB.mem.write8(A.sGlobalScriptContextStatus, 1); w.envB.mem.write8(A.sLockFieldControls, 1) -- on the way to the stairs
    F.field_start(w.envA, P); w.frames(10)
    assert(w.a.ls_out and w.b.ls_in and #w.back == 0, "asked, no answer yet")
    F.place_player(w.envB, 0, 10, 5, 5, 1); w.frames(10)
    if tile then assert(not w.a.ls_out and not w.b.ls_in and #w.back == 1, "refused, one step back: " .. #w.back)
    else assert(w.a.ls_out and w.b.ls_in and #w.back == 0, "it waits for them to come") end
  end
end

-- The follower was ready when the next map loaded under it, and the go came after: the old map's scene ran on the new one, and its
-- page waited for the partner's press for ever.
function T.a_go_that_comes_after_the_map_was_left_starts_nothing()
  local w = ls_pair()
  local go, sent = nil, {}
  local asend, bsend = w.a.send, w.b.send
  w.a.send = function(self, m) if m.t == "zg" then go = m return end return asend(self, m) end -- late
  w.b.send = function(self, m) sent[#sent + 1] = m.t .. (m.why or "") return bsend(self, m) end
  F.field_start(w.envA, P)
  for _ = 1, 60 do w.frames(1); if go then break end end
  assert(go and w.b.ls_in and w.b.ls_in.state == "ready" and w.b.holding, "B is ready and A said go")
  F.place_player(w.envB, 0, 10, 5, 5, 1); w.frames(1)
  asend(w.a, go); w.frames(30)
  assert(w.b.ls_in == nil and not w.envB.scenes, "the old map's scene does not start on the new one")
  assert(w.envB.mem.read8(A.sLockFieldControls) == 0, "and B walks")
  local all = table.concat(sent, " ")
  assert(all:find("znthe map was left", 1, true) and all:find(" te", 1, true), "A hears that B is not in it: " .. all)
end

-- Three players: a follower that drops a request under way tells both others that its part is over. The third seat may be running the
-- scene by now, and its pages would wait for a press of this one.
function T.a_scene_dropped_for_its_map_is_told_to_every_seat_of_a_trio()
  local sent = {}
  local c = setmetatable({ trio = true, peers = {}, env = { log = function() end },
    send = function(_, m) sent[#sent + 1] = m end,
    ls_in = { s = 1, p = P, g = 0, m = 9, state = "ready", from = 0 } }, getmetatable(Coop.new(F.rom_env())))
  c:_ls_map_left({ group = 0, map = 10 })
  local by = {}
  for _, m in ipairs(sent) do by[m.t] = m end
  assert(c.ls_in == nil and by.zn and by.zn.to == 0, "the asker is refused")
  assert(by.te and by.te.to == nil, "and everybody hears that this seat is not in it, not seat " .. tostring(by.te and by.te.to))
end

-- The asker's position can come after its request: the one this game holds is then of the map before, and ends nothing.
function T.a_position_that_comes_after_its_request_ends_nothing()
  local w = ls_pair()
  F.place_player(w.envA, 0, 10, 5, 5, 1); w.frames(10)
  assert(w.b.remote.map == 10, "B knows A elsewhere")
  local send, held = w.a.send, {}
  w.a.send = function(self, m) if m.t == "pos" then held[#held + 1] = m return end return send(self, m) end
  F.place_player(w.envA, 0, 9, 10, 10, 1); w.frames(1) -- A's own gate and list are those of the new map
  w.envB.mem.write8(A.sLockFieldControls, 1) -- B reads a box
  F.field_start(w.envA, P); w.frames(30)
  assert(w.b.remote.map == 10 and w.a.ls_out and w.b.ls_in, "the request stands")
  w.a.send = send
  for _, m in ipairs(held) do send(w.a, m) end
  w.frames(10)
  w.envB.mem.write8(A.sLockFieldControls, 0); w.frames(30)
  assert(w.envA.scenes == 1 and w.envB.scenes == 1, "and runs in both games")
end

-- A scene dropped with a map was never run: nothing of the story moved, and it is asked again and played at once, whichever of the
-- two left.
function T.a_dropped_scene_is_asked_again_and_played()
  for _, who in ipairs({ "asker", "ready partner" }) do
    local w = ls_pair()
    local story = { w.a.save:vars_raw(), w.a.save:flags_raw(), w.b.save:vars_raw(), w.b.save:flags_raw() }
    local bsend = w.b.send
    w.b.send = function(self, m) if m.t == "zr" then return end return bsend(self, m) end -- B's "ready" is on its way
    F.field_start(w.envA, P); w.frames(6)
    assert(w.a.ls_out and w.b.ls_in and w.b.ls_in.state == "ready", who .. ": B is ready")
    local env = who == "asker" and w.envA or w.envB
    F.place_player(env, 0, 10, 5, 5, 1); w.frames(10)
    w.b.send = bsend
    assert(not w.a.ls_out and not w.b.ls_in and not w.envA.scenes and not w.envB.scenes, who .. ": dropped in both games")
    assert(w.envA.mem.read8(A.sLockFieldControls) == 0 and w.envB.mem.read8(A.sLockFieldControls) == 0, who .. ": both walk")
    local now = { w.a.save:vars_raw(), w.a.save:flags_raw(), w.b.save:vars_raw(), w.b.save:flags_raw() }
    for k = 1, 4 do assert(now[k] == story[k], who .. ": the story is untouched") end
    F.place_player(env, 0, 9, 10, 10, 1); w.frames(3)
    F.field_start(w.envA, P); w.frames(30)
    assert(w.envA.scenes == 1 and w.envB.scenes == 1, who .. ": asked again, it plays in both games")
  end
end

-- A request held by a player who is in a menu goes with the partner who made it: back in the field, after the partner returned,
-- nobody walks to the old request or holds the controls for it.
function T.a_scene_request_goes_with_the_asker_while_the_asked_player_is_in_a_menu()
  local w = ls_pair()
  w.envA.tr_auto, w.envB.tr_auto = true, true
  w.envB.mem.write32(A.gMain + 4, 0x08000001) -- B opens a menu
  F.field_start(w.envA, P); w.frames(6)
  assert(w.a.ls_out and w.b.ls_in, "B holds the request")
  w.relay.drop(w.a.sock); w.a:disconnect()
  w.frames(Coop.RECONNECT_EVERY + 10)
  assert(w.a:_synced() and w.b:_synced(), "together again")
  w.envB.mem.write32(A.gMain + 4, A.CB2_Overworld | 1); w.frames(30)
  assert(w.a.ls_out == nil, "A gave its request up")
  assert(w.b.ls_in == nil, "the request left with its asker, not " .. tostring(w.b.ls_in and w.b.ls_in.state))
  assert(w.envB.mem.read8(A.sLockFieldControls) == 0, "and nothing holds B")
end

-- A story character of the map next door, talked to from this side of the border: its script is in no list of this map. The partner
-- refused it ("can't go on right now"), and two players at two such characters were taken for one scene.
function T.a_story_character_next_door_is_a_shared_scene()
  local w = ls_pair()
  local STORY = require("lib.coop.common").STORY
  local P2
  for p in pairs(STORY) do if p ~= P and (P2 == nil or p < P2) then P2 = p end end
  for _, env in ipairs({ w.envA, w.envB }) do
    F.world(env)
    local m, ev, list = env.mem, 0x08F14000, 0x08F14100
    m.write32(0x08F11100 + 4, 0x08F14800) -- Littleroot, where both are: nobody
    m.write32(0x08F11200 + 4, ev); m.write8(ev, 2); m.write32(ev + 4, list) -- Route 101, next door: two characters
    m.write8(list, 3); m.write32(list + 0x10, P)
    m.write8(list + 24, 4); m.write32(list + 24 + 0x10, P2)
  end
  w.a.geo.maps, w.b.geo.maps = {}, {}
  F.field_start(w.envA, P); w.frames(8)
  assert(w.envA.scenes == 1 and w.envB.scenes == 1, "both see it: " .. tostring(w.envA.scenes) .. " " .. tostring(w.envB.scenes)
    .. " " .. tostring(w.envA.notices[#w.envA.notices]))
  assert(w.envB.mem.read16(require("lib.coop.common").LAST_TALKED) == 3, "B's game knows who is talking")
  w.idle(w.envA); w.idle(w.envB); w.frames(2)
  F.field_start(w.envA, P); F.field_start(w.envB, P2) -- two characters at once: the host's, and the guest is not taken for having asked it too
  local taken
  for _ = 1, 9 do w.frames(1); taken = taken or (w.b.ls_in and w.b.ls_in.go == true) end
  assert(not taken, "another character is another scene")
  assert(w.envA.scenes == 2 and w.envB.scenes == 2 and w.b.scene.p == P, "the host's runs in both")
  for _, n in ipairs(w.envA.notices) do assert(not n:find("can't go on", 1, true), n) end
end

-- "ask": nothing story starts without the partner's Go; Later refuses it and lets the asker go
function T.ask_waits_for_the_partners_go()
  local w = ls_pair()
  w.a.pair.rules = { story_follow = "ask" }; w.frames(3)
  F.field_start(w.envA, P); w.frames(4)
  assert(w.a.view.invite.text == "Waiting for Player 2 to accept...", tostring(w.a.view.invite.text))
  local i = w.b.view.invite
  assert(i and not i.out and i.text:find("wants to go on with the story"), tostring(i and i.text))
  w.frames(300)
  assert(w.envA.scenes == nil and w.envB.scenes == nil, "no Go, no scene")
  assert(w.b:invite_answer(false)); w.frames(3)
  assert(w.a.ls_out == nil and w.envA.mem.read8(A.sLockFieldControls) == 0, "Later: A is let go")
  assert(w.envA.notices[#w.envA.notices]== string.format(strings.get("note.cant_go_on"), "Player 2"), w.envA.notices[#w.envA.notices])
  F.field_start(w.envA, P); w.frames(4)
  assert(w.b:invite_answer(true)); w.frames(6)
  assert(w.envA.scenes == 1 and w.envB.scenes == 1, "Go: both start")
end

-- The partner is not where the scene expects "the player": its game walks it to the asker's tile and facing first (here no
-- walk is found on the fake map: a fade, a straight walk, a fade back), and only then says ready
function T.the_partner_goes_to_the_askers_tile_first()
  local w = ls_pair({ 0, 9, 12, 10, 2, 1 })
  F.field_start(w.envA, P); w.frames(4)
  assert(w.envB.scenes == 1 and w.envA.scenes == nil, "B walks first; A still waits")
  local base, m = mailbox.ADDR + mailbox.OFF.FOLLOW, w.envB.mem
  assert(m.read8(base) == 0x97 and m.read8(base + 1) == 1 and m.read8(base + 2) == 0x4F and m.read16(base + 3) == 0xFF)
  local moves = m.read32(base + 5)
  assert(m.read8(base + 9) == 0x51 and m.read8(base + 12) == 0x97 and m.read8(base + 13) == 0 and m.read8(base + 14) == 0x02)
  local W, K = require("lib.partner").WALK, syms.const
  assert(m.read8(moves) == W[3] and m.read8(moves + 1) == W[3] and m.read8(moves + 2) == K.FACE_DOWN and m.read8(moves + 3) == 0xFE,
    "two steps left, then A's facing")
  assert(w.b.ls_in.state == "moving")
  w.frames(30)
  assert(w.envA.scenes == nil, "not ready while it walks")
  m.write8(A.sGlobalScriptContextStatus, 2) -- the walk ended (the controls stay held)
  w.frames(6)
  assert(w.envA.scenes == 1 and w.envB.scenes == 2, "then the scene starts in both")
  assert(w.a.scene.role == "lead" and w.b.scene.role == "follow")
end

-- A copy of the RAM as an in-memory state (the ROM copy is not in a state, as in mGBA)
local function mem_states(env)
  local kept, n = {}, 0
  env.state_mem_save = function()
    local snap = {}
    for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then snap[a] = v end end
    n = n + 1
    kept["s" .. n] = snap
    return "s" .. n
  end
  env.state_mem_load = function(id)
    local snap = kept[id]
    if not snap then return false end
    for a in pairs(env.mem.bytes) do if a < 0x08000000 then env.mem.bytes[a] = nil end end
    for a, v in pairs(snap) do env.mem.bytes[a] = v end
    return true
  end
end

-- The partner drops in the middle of a shared scene: after SCENE_GRACE frames the game goes back to just before the scene (its
-- vars, the player's tile), says so in its own box, and keeps its life (no return to the last joint save). A quit: at once.
function T.a_partner_lost_in_a_shared_scene_takes_the_game_back()
  local w = ls_pair()
  mem_states(w.envA); mem_states(w.envB)
  F.set_var(w.envA, 0x20, 5)
  F.field_start(w.envA, P); w.frames(7)
  assert(w.a.scene and w.a.snap and w.b.snap and w.a.snap.key == w.b.snap.key, "both keep the same scene's state")
  F.set_var(w.envA, 0x20, 6) -- what the scene does
  local life = w.a.life
  w.b.link = nil; w.b:disconnect("cut") -- a drop, not a leave
  w.frames(Coop.SCENE_GRACE - 10)
  assert(F.var(w.envA, 0x20) == 6 and w.a.snap, "within the grace: nothing yet")
  w.frames(10 + Coop.ROLLBACK_FADE + 2)
  assert(F.var(w.envA, 0x20) == 5 and not w.a.snap, "back to before the scene")
  assert(w.a.scene == nil and w.a.life == life and not w.a.must_reload, "the same life")
  local tb = mailbox.ADDR + mailbox.OFF.TR_TEXT
  local want = require("lib.trade").text("Your partner is no longer with you.")
  assert(w.envA.mem.readRange(tb, #want) == want, "the message is in the mailbox")
  w.frames(3)
  assert(w.envA.scenes == 2 and w.envA.mem.read8(mailbox.ADDR + mailbox.OFF.FOLLOW) == 0x69, "and its script runs")
  -- B went back too (its own grace) and is told nothing new when they meet again
  assert(not w.b.snap)
  -- a leave: at once
  local w2 = ls_pair()
  mem_states(w2.envA); mem_states(w2.envB)
  F.field_start(w2.envA, P); w2.frames(7)
  F.set_var(w2.envA, 0x20, 6)
  w2.b:leave(); w2.frames(Coop.ROLLBACK_FADE + 2)
  assert(F.var(w2.envA, 0x20) ~= 6 and not w2.a.snap, "the partner left on purpose: back at once")
  -- the scene ends with the partner there: nothing goes back
  local w3 = ls_pair()
  mem_states(w3.envA); mem_states(w3.envB)
  F.field_start(w3.envA, P); w3.frames(7)
  w3.idle(w3.envA); w3.idle(w3.envB); w3.frames(Coop.SCENE_KEEP + 5)
  assert(not w3.a.snap and not w3.b.snap, "dropped once the scene is long over")
  -- the scene ended with the partner there, and then the partner drops: it stays done
  local w4 = ls_pair()
  mem_states(w4.envA); mem_states(w4.envB)
  F.field_start(w4.envA, P); w4.frames(7)
  w4.idle(w4.envA); w4.idle(w4.envB); w4.frames(5)
  F.set_var(w4.envA, 0x20, 6)
  w4.b.link = nil; w4.b:disconnect("cut")
  w4.frames(Coop.SCENE_GRACE + Coop.ROLLBACK_FADE + 5)
  assert(F.var(w4.envA, 0x20) == 6 and not w4.a.rbf, "a scene over before the drop is not taken back")
end

-- The scene's trainer battle is cancelled and the partner is back at once: its script ends with it, half done (the people moved, its var
-- not set). Both games go back to before it, so that walking starts it again. Nothing is told as over ("zo") meanwhile.
function T.a_shared_scene_whose_battle_is_cut_goes_back_to_before_it()
  local function scene(lt)
    local w = ls_pair()
    mem_states(w.envA); mem_states(w.envB)
    F.set_var(w.envA, 0x20, 5); F.set_var(w.envB, 0x20, 5)
    w.frames(3)
    F.field_start(w.envA, P); w.frames(7)
    assert(w.a.scene and w.b.scene and w.a.snap and w.b.snap, "the scene runs in both")
    if lt then w.a.snap.still, w.b.snap.still = w.a:_scene_look(), w.b:_scene_look() end
    return w
  end
  local function cut(w, wild)
    w.a.pb_request = { a = 10, b = 0, role = 1, tries = 0, sid = 7, wild = wild }
    w.b.pb_request = { a = 10, b = 0, role = 0, tries = 0, sid = 7, wild = wild }
    w.a:_pair_lost("cut", false); w.b:_pair_lost("cut", false)
    w.idle(w.envA); w.idle(w.envB) -- the script ends there
    w.frames(Coop.ROLLBACK_FADE + 10)
  end
  local w = scene()
  F.set_var(w.envA, 0x20, 6); F.set_var(w.envB, 0x20, 6) -- what the scene did before its battle
  cut(w)
  assert(w.a.partner_present and w.b.partner_present, "the partner never left for long")
  assert(F.var(w.envA, 0x20) == 5 and F.var(w.envB, 0x20) == 5, "both are back to before the scene")
  assert(not w.a.snap and not w.b.snap and not w.a.pb_request and not w.b.pb_request)
  -- the battle ended by itself before the cut arrived: the scene goes on
  local w2 = scene()
  F.set_var(w2.envA, 0x20, 6)
  w2.a.snap.cut = "its battle was cut"; w2.a:_scene_goes_on()
  w2.frames(Coop.ROLLBACK_FADE + 10)
  assert(F.var(w2.envA, 0x20) == 6 and not w2.a.rbf, "its result stands")
  -- a person talked to whose script changed nothing: as it was, free and not beaten
  local w3 = scene(true)
  local n = w3.envA.scenes
  cut(w3)
  assert(w3.envA.scenes == n and not w3.a.rbf, "no going back")
  -- ...and one that had already changed the story
  local w4 = scene(true)
  F.set_var(w4.envA, 0x20, 6); F.set_var(w4.envB, 0x20, 6)
  cut(w4)
  assert(F.var(w4.envA, 0x20) == 5 and F.var(w4.envB, 0x20) == 5, "taken back")
  -- a wild Pokémon is battled alone by whoever found it: the script goes on
  local w5 = scene()
  F.set_var(w5.envA, 0x20, 6)
  cut(w5, true)
  assert(F.var(w5.envA, 0x20) == 6, "nothing is taken back")
end

-- The state gone back to has the player ON the trigger's tile: walked on from there, the scene never came again (the S.S. Anne's
-- rival). Once the message is read they are stepped back off it: the way they came, or to a side when the partner stands there, and
-- never onto another tile of the same trigger.
function T.gone_back_to_before_a_scene_the_player_steps_off_its_trigger()
  local function gone_back(bx, by, side)
    local w = lab_door(nil, bx, by)
    mem_states(w.envA); mem_states(w.envB)
    local m, coords = w.envA.mem, 0x08F00100
    for k, t in ipairs({ { 10, 10 }, { side or 9, 10 } }) do -- two tiles of one trigger, due while var 0x4020 holds 5
      local e = coords + (k - 1) * 16
      m.write16(e, t[1]); m.write16(e + 2, t[2]); m.write16(e + 6, 0x4020); m.write16(e + 8, 5); m.write32(e + 12, P)
    end
    m.write8(0x08F00000 + 2, 2)
    F.set_var(w.envA, 0x20, 5); F.set_var(w.envB, 0x20, 5); w.frames(3)
    w.a.snap = { p = P, s = 1, key = P .. ":1", st = w.a:_state_mem(), started = true, seats = {} }
    w.a:_rollback("the partner is gone")
    w.frames(Coop.ROLLBACK_FADE + 10)
    assert(not w.a.rbf or w.a.rbf.loaded, "the state is loaded")
    m.write8(A.sGlobalScriptContextStatus, 1); m.write8(A.sLockFieldControls, 1); w.frames(20) -- the message is up
    assert(#w.back == 0 and w.a.rb_off, "not under the message")
    w.idle(w.envA); w.frames(6)
    return w
  end
  local w = gone_back()
  assert(#w.back == 1 and w.back[1].go == loader.BACK[1] and w.back[1].lock == 0, "one step, the way they came: " .. #w.back)
  w.idle(w.envA); F.place_player(w.envA, 0, 9, 10, 9, 1); w.frames(5)
  assert(#w.back == 1 and not w.a.back and not w.a.rb_off and w.envA.mem.read8(A.sLockFieldControls) == 0, "free, once")
  w = gone_back(10, 9) -- the partner stands behind; the tile to the west is the trigger's too
  assert(#w.back == 1 and w.back[1].go == loader.BACK[3], "to the free side")
  w = gone_back(10, 9, 11)
  assert(#w.back == 1 and w.back[1].go == loader.BACK[4], "to the other one")
end

-- Without a kept state (two stories apart) the scene's battle that was asked for and is cancelled is fought alone: the script goes on.
-- An ordinary trainer's script still ends without a battle.
function T.a_scene_with_no_kept_state_goes_on_alone_when_its_battle_is_cancelled()
  for _, orig in ipairs({ false, { a = 10, b = 0, flags = 8, mode = 3 } }) do
    local w = ls_pair()
    assert(not w.a.snap)
    w.a.pb_request = { a = 10, b = 0, role = 1, tries = 0, sid = 7, orig = orig or nil }
    w.a:_pair_lost("cut", false)
    assert((w.a.pb_fallback == true) == (orig ~= false) and (w.a.pb_release == true) == (orig == false))
  end
end

-- ---- the speed asked for comes back after a shared scene ---------------------------------------------------------------------
-- The state kept from before the scene holds x1: going back to it would undo whatever was played faster since. It is let go of as
-- soon as nobody can go back to it any more, which is when every player's copy of the scene ran to its end with the others there.

-- a and b in the same shared scene, started by the lock-step, both at fast-forward n
local function fast_scene(n)
  local w = ls_pair()
  mem_states(w.envA); mem_states(w.envB)
  for _, p in ipairs({ { w.a, w.envA }, { w.b, w.envB } }) do
    F.set_flag(p[2], syms.const.FLAG_SYS_POKEMON_GET)
    p[1]:set_extras({ ff = n })
  end
  F.set_var(w.envA, 0x20, 5)
  F.field_start(w.envA, P); w.frames(7)
  assert(w.a.scene and w.b.scene and w.a.snap and w.b.snap, "the scene runs in both, each keeps its state")
  return w
end

-- the message script of a going back runs up to its delay
local function script_over(env) env.mem.write32(require("lib.coop.common").CTX + 8, mailbox.ADDR + mailbox.OFF.FOLLOW + 6) end

local function fast(c) local v = c:x_view(); return v ~= nil and v.ff == true end

-- A second (60 frames) after the last one's scene ended both run at their speed again, and nothing is left to go back to
function T.the_speed_comes_back_within_a_second_of_a_shared_scene()
  for _, n in ipairs({ 1, 4, 8 }) do
    for _, last in ipairs({ "both", "envA", "envB" }) do
      local w = fast_scene(n)
      local say = ("x%d, %s ends last"):format(n, last)
      if last == "both" then w.idle(w.envA); w.idle(w.envB)
      else
        w.idle(w[last == "envA" and "envB" or "envA"])
        w.frames(600)
        assert(w.a.snap and w.b.snap, say .. ": one still in its scene: both keep the state")
        assert(not fast(w.a) and not fast(w.b), say .. ": and both stay at x1")
        w.idle(w[last])
      end
      w.frames(60)
      assert(not w.a.snap and not w.b.snap, say .. ": nobody can go back any more")
      if n > 1 then assert(fast(w.a) and fast(w.b), say .. ": the speed asked for is back") end
    end
  end
end

-- The partner drops right after this game's scene ended, while theirs still runs: they go back to before it and so does this game,
-- which has not run faster meanwhile (there would be that much more to undo)
function T.a_partner_who_drops_right_after_a_scene_still_takes_both_back()
  for _, n in ipairs({ 1, 4, 8 }) do
    local w = fast_scene(n)
    local say = "x" .. n
    F.set_var(w.envA, 0x20, 6)
    w.idle(w.envA); w.frames(5)
    w.b:gate_reconnects(true); w.b:disconnect("cut")
    local ran_fast = false
    local function frames(k)
      for _ = 1, k do
        w.frames(1)
        if w.b.rbf and w.b.rbf.loaded then script_over(w.envB) end
        if w.a.rbf and w.a.rbf.loaded then script_over(w.envA) end
        if w.a.snap and fast(w.a) then ran_fast = true end
      end
    end
    frames(Coop.SCENE_GRACE + Coop.ROLLBACK_FADE + 5)
    assert(F.var(w.envB, 0x20) ~= 6 and w.b.rb_told, say .. ": B went back")
    assert(w.a.snap, say .. ": A keeps its state for that")
    w.b:reach(true); w.idle(w.envB)
    for _ = 1, 900 do
      if not w.a.snap then break end
      frames(1)
    end
    frames(Coop.ROLLBACK_FADE + 5)
    assert(F.var(w.envA, 0x20) == 5 and not w.a.snap, say .. ": A went back too")
    assert(not ran_fast, say .. ": never faster while it could still go back")
  end
end

-- Both copies ran to their end, then the partner drops: the scene stays done, as before
function T.a_drop_after_both_ends_takes_nothing_back()
  for _, n in ipairs({ 1, 4, 8 }) do
    local w = fast_scene(n)
    F.set_var(w.envA, 0x20, 6)
    w.idle(w.envA); w.idle(w.envB); w.frames(10)
    w.b.link = nil; w.b:disconnect("cut")
    w.frames(Coop.SCENE_GRACE + Coop.ROLLBACK_FADE + 5)
    assert(F.var(w.envA, 0x20) == 6 and not w.a.rbf and not w.b.rb_told, "x" .. n .. ": nothing goes back")
  end
end

-- A partner who never says its scene ran to its end (an older build): the state is kept as long as it always was, at x1
function T.without_the_partners_word_the_state_is_kept_as_long_as_before()
  local w = fast_scene(4)
  local send = w.b.send
  w.b.send = function(self, msg) if msg.t == "zo" then return true end return send(self, msg) end
  w.idle(w.envA); w.idle(w.envB); w.frames(Coop.SCENE_KEEP - 20)
  assert(w.a.snap and not fast(w.a), "kept, at x1")
  assert(not w.b.snap, "B, which heard A's, let its own go")
  w.frames(100)
  assert(not w.a.snap and fast(w.a), "and then dropped")
end

-- The word is lost with the link: said again once they are together, by a game that still keeps its state
function T.the_word_lost_with_the_link_is_said_again()
  local w = fast_scene(8)
  local send = w.b.send
  local lose = true
  w.b.send = function(self, msg) if lose and msg.t == "zo" then return true end return send(self, msg) end
  local sa = w.a.send
  w.a.send = function(self, msg) if lose and msg.t == "zo" then return true end return sa(self, msg) end
  w.idle(w.envA); w.idle(w.envB); w.frames(10)
  assert(w.a.snap and w.b.snap, "neither heard the other")
  w.b:gate_reconnects(true); w.b:disconnect("cut"); w.frames(30)
  lose = false
  w.b:reach(true); w.idle(w.envB)
  for _ = 1, 900 do
    if not (w.a.snap or w.b.snap) then break end
    w.frames(1)
  end
  assert(not w.a.snap and not w.b.snap, "heard once together again")
end

-- The partner's copy of the scene writes the story first (a hack's bedroom trigger: its intro state and hide
-- flags at the first command). Its "flags" are held here while the scene is shared; going back takes the scene back, so they go
-- too. They are not applied on the first frame after the state load: the going back would leave the partner's writes behind.
function T.going_back_drops_the_partners_held_writes()
  local V = 0x92 -- VAR_LITTLEROOT_INTRO_STATE: a shared story var
  local w = ls_pair()
  mem_states(w.envA); mem_states(w.envB)
  F.set_var(w.envA, V, 5); F.set_var(w.envB, V, 5)
  w.frames(Coop.SYNC_EVERY + 1) -- both games have scanned their story once: what changes next is sent
  F.field_start(w.envA, P); w.frames(7)
  assert(w.a.scene and w.a.snap, "the scene runs and A keeps its state")
  F.set_var(w.envB, V, 6) -- B's copy writes the story first; A's copy has not reached that command yet
  w.frames(Coop.SYNC_EVERY + 2)
  assert(#w.a.flags_held > 0 and F.var(w.envA, V) == 5, "A holds B's write while the scene is shared")
  w.b.link = nil; w.b:disconnect("cut")
  w.frames(Coop.SCENE_GRACE + Coop.ROLLBACK_FADE + 2)
  assert(not w.a.snap and w.a.scene == nil, "A went back to before the scene")
  w.frames(Coop.SYNC_EVERY + 5)
  assert(F.var(w.envA, V) == 5, "B's write from the scene taken back is not applied: " .. tostring(F.var(w.envA, V)))
  assert(#w.a.flags_held == 0)
end

-- A shared scene whose copy ended in A only, and B lost past the grace: B goes back alone. back(): B returns
local function one_copy_over()
  local V = 0x92 -- VAR_LITTLEROOT_INTRO_STATE: a shared story var
  local w = ls_pair()
  mem_states(w.envA); mem_states(w.envB)
  local frames, CTX = w.frames, require("lib.coop.common").CTX
  function w.frames(n)
    for _ = 1, n do
      frames(1)
      for c, env in pairs({ [w.a] = w.envA, [w.b] = w.envB }) do -- the message script of a going back runs up to its delay
        if c.rbf and c.rbf.loaded then env.mem.write32(CTX + 8, mailbox.ADDR + mailbox.OFF.FOLLOW + 6) end
      end
    end
  end
  F.set_var(w.envA, V, 5); F.set_var(w.envB, V, 5)
  w.frames(Coop.SYNC_EVERY + 2)
  F.field_start(w.envA, P); w.frames(7)
  assert(w.a.snap and w.b.snap, "the scene runs in both")
  F.set_var(w.envA, V, 6); w.idle(w.envA); w.frames(3)
  function w.cut() w.b:gate_reconnects(true); w.b:disconnect("cut") end
  function w.back()
    w.b:reach(true); w.idle(w.envB)
    for _ = 1, 900 do if w.a.partner_present then break end; w.frames(1) end -- (each try waits longer than the one before)
    w.frames(60)
  end
  function w.vars() return F.var(w.envA, V), F.var(w.envB, V) end
  function w.same(v, why)
    local x, y = w.vars()
    assert(x == v and y == v, string.format("%s: A %s, B %s, not %d", why, x, y, v))
    assert(not w.b.rb_told and not w.a.rb_told, why .. ": nobody waits any more")
  end
  w.cut(); w.frames(Coop.SCENE_GRACE + Coop.ROLLBACK_FADE + 5)
  local x, y = w.vars()
  assert(x == 6 and y == 5 and w.a.snap and w.b.rb_told, "over in A, taken back in B")
  return w, V
end

-- A tells its story at the join, before it hears that B went back ("zb") and goes back too. B took that story in, and kept for good
-- what the scene, now undone in both, had written.
function T.the_story_after_a_scene_taken_back_does_not_stay_in_one_game()
  local w = one_copy_over()
  w.back()
  assert(w.a.partner_present and not w.a.snap, "A went back too")
  w.same(5, "both before the scene")
end

-- The "zb" is lost with a second cut: said again at the next join
function T.a_going_back_lost_with_the_link_is_told_again()
  local w = one_copy_over()
  local send, lost = w.b.send, false
  w.b.send = function(self, msg)
    if msg.t == "zb" and not lost then lost = true end
    if lost then return true end
    return send(self, msg)
  end
  w.b:reach(true); w.idle(w.envB)
  for _ = 1, 60 do w.frames(1); if lost then break end end
  assert(lost and w.a.snap, "B said it, and A never heard it")
  w.cut(); w.b.send = send; w.frames(30)
  w.back()
  w.same(5, "both before the scene")
end

-- A no longer keeps the state from before the scene: it stays done, and B, which waited for the answer, takes A's story in
function T.a_scene_long_over_in_the_partner_comes_to_the_one_who_went_back()
  local w = one_copy_over()
  w.frames(Coop.SCENE_KEEP)
  assert(not w.a.snap, "A's state is gone")
  w.back()
  w.same(6, "the scene stays done in both")
end

-- A partner's game from before the answer existed: it goes back, or not, and never says so. Its last story counts after the wait, and
-- what it wrote since comes after it.
function T.an_older_partner_that_does_not_answer_a_going_back()
  for _, long in ipairs({ false, true }) do
    local w, V = one_copy_over()
    if long then w.frames(Coop.SCENE_KEEP) end
    local send, told = w.a.send, 0
    w.a.send = function(self, msg)
      if msg.t == "state" then
        if long and msg.zb then return true end -- it did not go back: nothing new to tell
        msg.zb = nil; told = told + 1
      end
      return send(self, msg)
    end
    w.b:reach(true); w.idle(w.envB); w.frames(100)
    assert(told > 0 and w.b.rb_told, "B waits")
    if long then F.set_var(w.envA, V, 4); w.frames(Coop.SYNC_EVERY + 5) end
    assert(select(2, w.vars()) == 5, "and takes nothing in meanwhile")
    w.frames(Coop.RB_ANSWER)
    w.same(long and 4 or 5, long and "not back" or "back")
  end
end

-- The per-player step barrier (the wall clock, the starter choice): both games open their own screen; the first one back parks
-- on the stand-in, says so and waits; both go on together once the partner is back too
function T.per_player_step_barrier()
  local w = ls_pair()
  local N = require("lib.names")
  local CTX = A.sGlobalScriptContext
  local back = 0x08F16004 -- the command after the screen (the script waits natively there: `delay`)
  F.field_start(w.envA, P); w.frames(7)
  assert(w.a.scene and w.b.scene and w.b.scene.state == "shared")
  local stand = mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  for _, env in ipairs({ w.envA, w.envB }) do
    env.mem.write32(CTX + 8, back); env.mem.write8(A.sGlobalScriptContextStatus, 0)
    env.mem.write32(A.gMain + 4, N("CB2_StartWallClock")) -- both open their own clock
  end
  w.frames(2)
  for _, env in ipairs({ w.envA, w.envB }) do
    assert(env.mem.read32(CTX + 8) == stand, "the script goes on at the stand-in after the screen")
    assert(env.mem.read8(stand) == 0x27 and env.mem.read8(stand + 1) == 0x05 and env.mem.read32(stand + 2) == stand,
      "waitstate; goto itself")
  end
  assert(w.a.scene.step.n == 1 and w.b.scene.step.n == 1)
  -- A sets the clock first: back on the field its script parks on the stand-in's waitstate
  w.envA.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  w.envA.mem.write32(CTX + 8, stand + 1); w.envA.mem.write8(A.sGlobalScriptContextStatus, 1)
  w.frames(60)
  assert(w.envA.mem.read8(A.sGlobalScriptContextStatus) == 1 and w.a.scene.step, "A waits while B is still in its clock")
  assert(w.envA.notices[#w.envA.notices]:find("to set the clock", 1, true), tostring(w.envA.notices[#w.envA.notices]))
  assert(w.b.step_peer[w.b.scene.sid] == 1, "B heard A's zu")
  -- B is done too: both go on
  w.envB.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  w.envB.mem.write32(CTX + 8, stand + 1); w.envB.mem.write8(A.sGlobalScriptContextStatus, 1)
  w.frames(3)
  for _, env in ipairs({ w.envA, w.envB }) do
    assert(env.mem.read8(A.sGlobalScriptContextStatus) == 0, "the scene goes on")
    assert(env.mem.read32(stand + 2) == back, "the stand-in's goto now leads to the command after the screen")
  end
  assert(not w.a.scene.step and not w.b.scene.step)
end

-- The barrier on a drop: the waiting game goes on alone once the partner is gone past SCENE_GRACE
function T.step_barrier_goes_on_alone_after_the_grace()
  local w = ls_pair()
  local N = require("lib.names")
  local CTX = A.sGlobalScriptContext
  F.field_start(w.envA, P); w.frames(7)
  local stand = mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  w.envA.mem.write32(CTX + 8, 0x08F16004)
  w.envA.mem.write32(A.gMain + 4, N("CB2_StarterChoose")); w.frames(1)
  assert(w.a.scene.step and w.a.scene.step.text == "story.wait_choice")
  w.envA.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  w.envA.mem.write32(CTX + 8, stand + 1); w.envA.mem.write8(A.sGlobalScriptContextStatus, 1)
  w.frames(5)
  assert(w.envA.notices[#w.envA.notices]:find("choice", 1, true))
  w.a.scene.sid = 999 -- (the rollback of a dropped scene is tested above; here only the barrier's own grace)
  w.a.snap = nil
  w.b.link = nil; w.b:disconnect("cut")
  w.frames(Coop.SCENE_GRACE - 10)
  assert(w.envA.mem.read8(A.sGlobalScriptContextStatus) == 1, "still waiting within the grace")
  w.frames(20)
  assert(w.envA.mem.read8(A.sGlobalScriptContextStatus) == 0, "gone past the grace: on alone")
end

-- The ending's door (`special GameClear`: the Hall of Fame, the save, the credits, the reset) with the network cut there. ls_pair, both in the
-- scene; w.park(env): that game's script comes to the special and parks; w.on(env): it was let through
local function ending_pair()
  local w = ls_pair()
  mem_states(w.envA); mem_states(w.envB)
  local N, at, idx = require("lib.names"), 0x08F16010, 275
  local ctx, stand = A.sGlobalScriptContext, mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  F.field_start(w.envA, P); w.frames(7)
  assert(w.a.snap and w.b.snap and w.a.scene.state == "shared" and w.b.scene.state == "shared", "the scene runs in both")
  function w.park(env)
    local m = env.mem
    m.write8(at, 0x25); m.write8(at + 1, idx & 0xFF); m.write8(at + 2, idx >> 8)
    m.write32(N("gSpecials") + 4 * idx, N("GameClear"))
    m.write8(A.sGlobalScriptContextStatus, 0); m.write32(ctx + 8, at); w.frames(1)
    assert(m.read32(ctx + 8) == stand, "stopped before the special")
    m.write32(ctx + 8, stand + 1); m.write8(A.sGlobalScriptContextStatus, 1)
  end
  function w.on(env) return env.mem.read8(A.sGlobalScriptContextStatus) == 0 end
  function w.cut() w.b.link = nil; w.b:disconnect("cut") end
  return w
end

-- In together: each game's own save there is a joint one, with the same number, and nothing is kept to go back to: a partner lost in the
-- credits takes nobody out of them
function T.a_partner_lost_in_the_credits_takes_nobody_out_of_the_ending()
  local w = ending_pair()
  w.park(w.envA); w.park(w.envB); w.frames(4)
  assert(w.on(w.envA) and w.on(w.envB), "both go in")
  assert(w.a.end_n and w.a.end_n == w.b.end_n and w.a:_n() == w.a.end_n and w.b:_n() == w.a.end_n, "one number")
  w.envA.mem.write16(A.gSaveAttemptStatus, 1); w.frames(1)
  assert(w.a.end_n == nil and w.b.end_n, "A's own save is made")
  w.cut(); w.frames(Coop.SCENE_GRACE + 60)
  assert(not w.a.rbf and not w.b.rbf and w.a.rb_told == nil and w.b.rb_told == nil, "nobody goes back")
end

-- One parked alone and the network gone: it neither goes in alone nor back, whatever the time, until the partner says which
function T.the_endings_door_waits_for_the_partner_however_long()
  local w = ending_pair()
  w.park(w.envA); w.cut(); w.frames(3 * Coop.SCENE_GRACE)
  assert(not w.on(w.envA) and w.a.snap and not w.a.rbf, "still at the door")
  w.a:_on_ls("zu", { s = w.a.scene.sid, n = 1, e = 40 }); w.frames(2) -- the partner had gone in, with number 40
  assert(w.on(w.envA) and w.a.end_n == 40 and w.a:_n() == 40, "in, with the number the partner took")
  w = ending_pair()
  w.park(w.envA); w.cut(); w.frames(100)
  w.a:_partner_game_left(); w.frames(1)
  assert(w.a.rbf or w.a.rb_told, "the partner's game was reset: back to before the scene, not in alone")
  w = ending_pair()
  w.park(w.envA); w.cut(); w.frames(100)
  w.a:_unpair(); w.frames(1)
  assert(w.a.rbf or w.a.rb_told, "the room was left: back to before the scene")
end

-- A game loaded (or reset) while the rule for a party with nothing standing ran: what it remembered belongs to the life before.
-- It does not put that life's money on the loaded game, and it does not stay half-done for the rest of the session.
function T.a_load_forgets_the_fainted_party_rule()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  w.connect()
  w.frames(5)
  for _, state in ipairs({ "whiting", "healing" }) do
    w.a.ko = { state = state, money0 = 5000, bld = 0, wf = w.a.frame }
    -- a reset, then the save loaded again: the mailbox is gone, the game's own callback1 is back
    w.envA.mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0)
    F.game_boot(w.envA, 0, 9, 10, 10, 1, 0)
    w.a.save:set_money(100) -- what the loaded game has
    w.frames((Coop.WHITEOUT_FRAMES or 120) + 70)
    assert(loader.installed(w.envA), "the patch is in again")
    assert(w.a.ko == nil, state .. ": still " .. tostring(w.a.ko and w.a.ko.state))
    assert(w.a.save:money() == 100, state .. ": the money of the loaded game, not " .. w.a.save:money())
  end
end

-- A reset during the whiteout: the loaded game is in the world for some frames before the patch is in again (and the new life
-- known). The old rule writes nothing on it meanwhile.
function T.a_reset_mid_whiteout_keeps_the_saved_money_before_the_patch_is_back()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  w.connect()
  w.frames(5)
  w.a.ko = { state = "whiting", money0 = 5000, bld = 0, wf = w.a.frame - 1000 }
  w.envA.mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0) -- reset and CONTINUE: the mailbox is gone
  F.game_boot(w.envA, 0, 9, 10, 10, 1, 0)
  w.a.save:set_money(100)
  w.a:_ko_tick()
  assert(w.a.ko == nil, "the rule of the life before is dropped")
  assert(w.a.save:money() == 100, "the money of the loaded game, not " .. w.a.save:money())
end

-- The exclusive pick: both at the balls; the host's claim of Torchic makes it taken for the guest, YES on it is refused
function T.exclusive_pick_claims()
  local w = ls_pair()
  local N = require("lib.names")
  local choose, confirm = N("Task_HandleStarterChooseInput"), N("Task_HandleConfirmStarterInput")
  local menu = N("sMenu#3")
  local function screen(env, f, sel, cursor)
    env.mem.write32(A.gMain + 4, N("CB2_StarterChoose"))
    local t = A.gTasks + 2 * 0x28
    env.mem.write32(t, f); env.mem.write8(t + 4, 1); env.mem.write16(t + 8, sel)
    env.mem.write8(menu + 2, cursor or 0)
  end
  local function box(c) return c.box:u8("STARTER_TAKEN") .. "," .. c.box:u8("PICK_REFUSE") end
  screen(w.envA, choose, 1); screen(w.envB, choose, 1)
  w.frames(3)
  assert(box(w.a) == "0,0" and box(w.b) == "0,0", "nobody claimed: all three free")
  -- both press A on Torchic on the same frame
  screen(w.envA, confirm, 1); screen(w.envB, confirm, 1)
  w.frames(4)
  assert(w.a.claims.h == 1 and w.a.claims.g == nil, "the host's own claim came first")
  assert(box(w.a) == "0,0", "the host's YES goes through")
  assert(box(w.b) == "2,2", "the guest's YES on Torchic is refused (SE_FAILURE) and Torchic shows taken")
  -- the guest backs out with B and goes to Mudkip
  screen(w.envB, choose, 1); w.frames(3)
  assert(box(w.b) == "2,0")
  screen(w.envB, confirm, 2); w.frames(1)
  assert(box(w.b) == "2,1", "Mudkip's YES waits for the host's grant")
  w.frames(3)
  assert(w.a.claims.g == 2 and box(w.b) == "2,0", "granted: the guest's YES goes through")
  assert(box(w.a) == "4,0", "Mudkip taken for the host now")
  -- the host backs out: Torchic is free for the guest again; the host's own claim is gone
  screen(w.envA, choose, 1); w.frames(4)
  assert(w.a.claims.h == nil and w.b.claims.h == nil and box(w.a) == "4,0")
  -- leaving the screen keeps the claim (the pick is final)
  w.envB.mem.write32(A.gMain + 4, A.CB2_Overworld | 1); w.frames(2)
  assert(box(w.b) == "0,0" and w.a.claims.g == 2 and not w.b.pick)
end

-- A cut in the middle of the choice: the partner's ball stays taken while it lasts, and is free only for a partner who left on purpose
function T.a_cut_in_the_choice_frees_no_ball()
  local w = ls_pair()
  local N = require("lib.names")
  w.envB.mem.write32(A.gMain + 4, N("CB2_StarterChoose"))
  w.envB.mem.write32(A.gTasks, N("Task_HandleStarterChooseInput")); w.envB.mem.write8(A.gTasks + 4, 1)
  w.a.claims.h = 1
  w.a:_claims_send()
  w.frames(3)
  assert(w.b.box:u8("STARTER_TAKEN") == 2, "Torchic is the host's")
  w.b:_handle({ t = "peer_left" })
  w.b:on_frame()
  assert(not w.b:_partner_ok() and w.b.box:u8("STARTER_TAKEN") == 2, "still, with the partner cut off")
  w.b:_handle({ t = "peer_left", quit = true })
  w.b:on_frame()
  assert(w.b.box:u8("STARTER_TAKEN") == 0, "free once the partner left on purpose")
end

-- A guest that leaves the room for good holds nothing in the host's table: the next guest may be a game that never asked for a ball (it says
-- nothing about them), and the host was refused for good one that nobody has
function T.a_guest_that_quits_leaves_its_balls_free()
  local w = ls_pair()
  w.b:_claim({}, 1); w.b:_claim({}, 0, 2)
  w.frames(4)
  assert(w.a.claims.g == 1 and w.a:_pst(2).claims.g == 0, "the guest holds a ball in both groups")
  w.a:_handle({ t = "peer_left" })
  assert(w.a.claims.g == 1 and w.a:_pst(2).claims.g == 0, "a cut frees nothing")
  w.a:_claim({}, 2)
  w.a:_handle({ t = "peer_left", quit = true })
  assert(w.a.claims.g == nil and w.a:_pst(2).claims.g == nil, "a guest that left on purpose holds nothing")
  assert(w.a.claims.h == 2, "the host's own stays")
end

-- The stub refuses the press with a sound only: the player is told why, once per press, on the ball and on its YES
function T.refused_pick_is_told_once_per_press()
  local w = ls_pair()
  local N = require("lib.names")
  local choose, confirm = N("Task_HandleStarterChooseInput"), N("Task_HandleConfirmStarterInput")
  local menu = N("sMenu#3")
  local function screen(env, f, sel)
    env.mem.write32(A.gMain + 4, N("CB2_StarterChoose"))
    local t = A.gTasks + 2 * 0x28
    env.mem.write32(t, f); env.mem.write8(t + 4, 1); env.mem.write16(t + 8, sel)
    env.mem.write8(menu + 2, 0)
  end
  local function hold(env, down) env.mem.write16(A.gMain + 0x2C, down and 1 or 0) end
  local function told(env)
    local n = 0
    for _, s in ipairs(env.notices) do if s:find("already has that one", 1, true) then n = n + 1 end end
    return n
  end
  screen(w.envA, choose, 1); screen(w.envB, choose, 1)
  w.frames(3)
  screen(w.envA, confirm, 1)
  w.frames(6)
  assert(told(w.envB) == 0, "nothing said before a press")
  hold(w.envB, true); w.frames(5)
  assert(told(w.envB) == 1, "A on the taken ball: told once while held")
  hold(w.envB, false); w.frames(2); hold(w.envB, true); w.frames(2)
  assert(told(w.envB) == 2, "the next press is told again")
  hold(w.envB, false); screen(w.envB, confirm, 1); w.frames(2); hold(w.envB, true); w.frames(3)
  assert(told(w.envB) == 3, "YES on the taken ball: told")
  hold(w.envB, false); screen(w.envB, choose, 2); w.frames(2); hold(w.envB, true); w.frames(3)
  assert(told(w.envB) == 3, "a free ball says nothing")
  hold(w.envA, true); w.frames(3)
  assert(told(w.envA) == 0, "the one who has it hears nothing")
end

-- Pick groups: each group has its
-- own claim table, arbitrated by the host through "sk" with the group in k; a claim in group 2 never touches group 1's
function T.pick_groups_claims()
  local w = ls_pair()
  w.b:_claim({}, 1, 2) -- the guest asks for index 1 of group 2
  w.frames(4)
  assert(w.a:_pst(2).claims.g == 1 and w.b:_pst(2).claims.g == 1, "the host granted the guest's claim in group 2")
  assert(w.a.claims.g == nil and w.b.claims.g == nil, "group 1 is untouched")
  local mine, other = w.a:_claimed(2)
  assert(mine == nil and other == 1, "group 2: the partner holds index 1")
  w.a:_claim({}, 1, 2) -- the host on the same index of group 2 is refused
  assert(w.a:_pst(2).claims.h == nil, "the host cannot take the guest's index in group 2")
  w.a:_claim({}, 1) -- the same index in group 1 is free
  w.frames(4)
  assert(w.a.claims.h == 1 and w.b.claims.h == 1, "group 1: the host's claim, seen by the guest")
  assert(w.b:_pst(2).claims.h == nil and w.b:_pst(2).claims.g == 1, "group 2 keeps its own table")
  -- the guest lets group 2 go: index 1 is free for the host there
  w.b:_claim(w.b:_pst(2).pick or { want = 1 }, nil, 2)
  w.frames(4)
  w.a:_claim({}, 1, 2)
  assert(w.a:_pst(2).claims.h == 1 and w.a:_pst(2).claims.g == nil, "released in group 2: the host takes index 1")
end

-- The host's app opened again has no claim on a field pick (the Fighting Dojo, the fossils: no "sc" tells it): the guest's copy
-- gives both back. Emerald has no such group, so two stand in for FireRed's; `made`: the host's game took its ball
local function host_app_again(made)
  local groups = require("lib.coop.common").FIELD_PICKS
  assert(#groups == 0, "a game with field picks of its own")
  local w = ls_pair()
  local FLAG = 0x20
  for k = 1, 2 do groups[k] = { roots = {}, confirm = {}, done_flag = FLAG } end
  local ok, err = pcall(function()
    w.a:_claim({}, 0, 2); w.b:_claim({}, 1, 2); w.frames(5)
    assert(w.a:_pst(2).claims.h == 0 and w.b:_pst(2).claims.h == 0 and w.a:_pst(2).claims.g == 1)
    if made then F.set_flag(w.envA, FLAG) end
    F.set_flag(w.envB, FLAG)
    w.a.pgs = nil -- the new app remembers no claim
    w.b:_claims_hello()
    w.frames(10)
  end)
  groups[1], groups[2] = nil, nil
  assert(ok, err)
  return w
end

function T.a_host_app_opened_again_has_its_field_pick_back()
  local w = host_app_again(true)
  local c = w.a:_pst(2).claims
  assert(c.h == 0 and c.g == 1 and w.b:_pst(2).claims.h == 0, "both claims: " .. tostring(c.h) .. " " .. tostring(c.g))
end

function T.a_host_app_opened_again_lets_go_of_a_pick_it_never_made()
  local w = host_app_again(false)
  local c = w.a:_pst(2).claims
  assert(c.h == nil and c.g == 1 and w.b:_pst(2).claims.h == nil, "nothing held for the host: " .. tostring(c.h))
end

-- The out-of-battle legendary rule is the host's
function T.legend_rule_from_host()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  w.connect()
  w.frames(5)
  local REGIROCK = 0x1BB
  F.set_flag(w.envA, REGIROCK)
  w.frames(50)
  assert(F.flag(w.envB, REGIROCK) == 0, "each: Regirock is still B's to find")
  w.a.pair.rules = { legendaries = "thrower" }
  w.b.pair.rules = { legendaries = "each" } -- the guest follows the host
  w.frames(5)
  assert(w.b.host_rules and w.b.host_rules.legendaries == "thrower")
  F.set_flag(w.envA, 0x1BC) -- Regice
  w.frames(50)
  assert(F.flag(w.envB, 0x1BC) == 1, "thrower: closed for both")
  policy.legend_shared = false
end

-- With "thrower" from the start, the merge on joining already shares the legendary flags: the host sends "ru" before
-- "state" and the guest adopts the rule before merging.
function T.join_with_thrower_merges_legends()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  w.a.pair.rules = { legendaries = "thrower" }
  F.set_flag(w.envA, 0x1BB) -- Regirock
  w.connect()
  w.frames(10)
  assert(F.flag(w.envB, 0x1BB) == 1, "thrower on joining: Regirock closed for B too")
  policy.legend_shared = false
end

function T.join_merges_existing_progress()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  local x, y = policy.named.FLAG_BADGE01_GET, policy.named.FLAG_BADGE02_GET
  F.set_flag(w.envA, x)
  F.set_flag(w.envB, y)
  F.set_var(w.envA, 80, 8)
  F.set_var(w.envB, 80, 2)
  w.connect()
  w.frames(10)
  for _, env in ipairs({ w.envA, w.envB }) do
    assert(F.flag(env, x) == 1 and F.flag(env, y) == 1, "union of the policy 1 flags")
    assert(F.var(env, 80) == 8, "the host sets the vars")
  end
end

function T.join_from_the_title_sends_no_story()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  local hidden, x = 0x2E9, policy.named.FLAG_BADGE01_GET -- the rival on the door mat (host wins), a badge (union)
  F.set_flag(w.envB, hidden)
  w.envA.mem.write32(A.gMain + 4, 0) -- A on the title: its flags are all clear
  w.connect()
  w.frames(30)
  assert(F.flag(w.envB, hidden) == 1, "the title's empty flags are not the host's story")
  F.set_flag(w.envA, hidden); F.set_flag(w.envA, x) -- A's game is loaded
  w.envA.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  w.frames(10)
  assert(F.flag(w.envB, hidden) == 1 and F.flag(w.envB, x) == 1, "the host's story arrives from the overworld")
end

function T.blocked_notice_and_rate_limit()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  w.connect()
  w.frames(3)
  local box = mailbox.new(w.envA.mem)
  local before = #w.envA.notices
  box:set_u8("BLOCKED_KIND", 1)
  box:set_u32("BLOCKED_COUNT", 1)
  w.frames(2)
  assert(#w.envA.notices == before + 1 and w.envA.notices[#w.envA.notices]:find("trainer"))
  w.envA.mem.write8(A.gPlayerAvatar + 2, 2) -- runningState MOVING: the step the stopped story trigger interrupted
  box:set_u8("BLOCKED_KIND", 2)
  box:set_u32("BLOCKED_COUNT", 2)
  w.frames(2)
  assert(#w.envA.notices == before + 1, "the notice is not repeated within three seconds")
  assert(w.envA.mem.read8(A.gPlayerAvatar + 2) == 0, "a stopped story trigger leaves the player standing still")
  w.frames(Coop.NOTICE_EVERY)
  box:set_u32("BLOCKED_COUNT", 3)
  w.frames(2)
  assert(#w.envA.notices == before + 2 and w.envA.notices[#w.envA.notices] == strings.get("note.together_on"))
end

-- A story trigger tile stopped alone in "together": the player is stepped back the way they came (the native script commands,
-- loader.BACK); an NPC's stopped script (not a coord event) steps nobody back
function T.a_stopped_trigger_steps_the_player_back()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  local m, ev, coords = w.envA.mem, 0x08F00000, 0x08F00100
  local TRIGGER, NPC = 0x081E811F, 0x081E8200
  m.write32(A.gMapHeader + 4, ev); m.write8(ev + 2, 1); m.write32(ev + 12, coords); m.write32(coords + 12, TRIGGER)
  m.write8(A.sGlobalScriptContextStatus, 2)
  w.connect()
  w.frames(3)
  local box = mailbox.new(m)
  local dir = w.a.save:position().dir
  local sent = {}
  local orig = w.a.box.send
  w.a.box.send = function(b, c) sent[#sent + 1] = c; return orig(b, c) end
  box:set_u32("BLOCKED_ARG", NPC); box:set_u8("BLOCKED_KIND", 2); box:set_u32("BLOCKED_COUNT", 1)
  w.frames(3)
  for _, c in ipairs(sent) do assert(not c.back, "an NPC's script: no step back") end
  box:set_u32("BLOCKED_ARG", TRIGGER); box:set_u32("BLOCKED_COUNT", 2)
  w.frames(3)
  local back
  for _, c in ipairs(sent) do if c.back then back = c end end
  assert(back and back.cmd == mailbox.CMD.SCENE and back.go == loader.BACK[dir], "the step back for the player's direction")
  assert(m.readRange(loader.BACK_BASE, 64) == loader.back_image(), "the scripts are in the ROM copy")
end

-- The trigger on a map's first tile, reached on foot from the next map (Birch's rescue on Route 101): sent back at once, the two
-- would have to cross in the same instant. The player waits there, the invitation stays, and holding the way back goes back.
function T.a_trigger_on_the_maps_edge_waits_for_the_partner()
  local w = setup({ 0, 9, 10, 19, 2, 0 }, { 0, 9, 10, 10, 1, 1 })
  local m, ev, coords, lay = w.envA.mem, 0x08F00000, 0x08F00100, 0x08F00200
  local TRIGGER = 0x081E811F
  m.write32(A.gMapHeader, lay); m.write32(lay, 20); m.write32(lay + 4, 20) -- 20x20: (10,20) is the next map's
  m.write32(A.gMapHeader + 4, ev); m.write8(ev + 2, 1); m.write32(ev + 12, coords); m.write32(coords + 12, TRIGGER)
  m.write8(A.sGlobalScriptContextStatus, 2)
  w.connect()
  w.frames(3)
  local box, pos = mailbox.new(m), w.a.save:position()
  assert(pos.y == 19 and pos.dir == 2, "A came in from the south")
  local sent, orig = {}, w.a.box.send
  w.a.box.send = function(b, c) sent[#sent + 1] = c; return orig(b, c) end
  m.write8(A.gPlayerAvatar + 2, 2)
  box:set_u32("BLOCKED_ARG", TRIGGER); box:set_u8("BLOCKED_KIND", 2); box:set_u32("BLOCKED_COUNT", 1)
  w.frames(3)
  for _, c in ipairs(sent) do assert(not c.back, "nobody is sent back to the other map") end
  assert(m.read8(A.gPlayerAvatar + 2) == 2, "the game takes the step again: the trigger fires when the partner is there")
  assert(w.a.invite_out and w.b.invite_in, "the partner is asked and the invitation stays")
  m.write16(A.gMain + 0x2C, 0x80) -- holds down
  box:set_u32("BLOCKED_COUNT", 2)
  w.frames(3)
  local back
  for _, c in ipairs(sent) do if c.back then back = c end end
  assert(back and back.go == loader.BACK[2], "holding the way back goes back")
end

-- UI3-lua: with a portal attached (env.event) a refusal is an event, not a notice; without one the notice stays
function T.a_portal_gets_events_instead_of_notices()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  local evs = {}
  w.envB.event = function(p) evs[#evs + 1] = p end
  assert(w.b:join("NOPE", "127.0.0.1"))
  w.frames(2)
  assert(#evs == 1 and evs[1].code == "no_room" and evs[1].room == "NOPE", #evs)
  local nn = #w.envB.notices
  for _, t in ipairs(w.envB.notices) do assert(t ~= strings.get("note.server_no_room"), "no notice: the portal has the dialog") end
  w.b:cp_refused("save", "no such slot")
  w.b:cp_refused("load", "a save or a load is already under way")
  assert(evs[2].code == "not_possible" and evs[2].op == "save" and evs[2].why == "no_save", evs[2].why)
  assert(evs[3].code == "not_possible" and evs[3].op == "load" and evs[3].why == "busy", evs[3].why)
  w.b:event("lost_no_save", { fail = true }, "note.cp_lost_fail")
  assert(evs[4].code == "lost_no_save" and evs[4].fail == true and #w.envB.notices == nn)
  -- the same call without a portal says it in the game
  w.envB.event = nil
  w.b:event("lost_no_save", { fail = true }, "note.cp_lost_fail")
  assert(w.envB.notices[#w.envB.notices] == strings.get("note.cp_lost_fail"))
end

-- A server that refuses: its own sentence in the game, the reason (never shown) to a portal; a too-old app stops trying
function T.server_refusals_have_their_own_sentence()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  assert(w.b:join("NOPE", "127.0.0.1"))
  w.frames(2)
  for code, key in pairs({ update_required = "note.update_required", maintenance = "note.maintenance", too_many_attempts = "note.too_many_attempts", whatever = "note.server_error" }) do
    w.b:_handle({ t = "error", code = code, msg = "relay words" })
    assert(w.envB.notices[#w.envB.notices] == strings.get(key), code .. ": " .. tostring(w.envB.notices[#w.envB.notices]))
  end
  local evs = {}
  w.envB.event = function(p) evs[#evs + 1] = p end
  w.b.link = { addr = "127.0.0.1", port = 7777, room = "NOPE", seat = 1 }
  w.b:_handle({ t = "error", code = "update_required" })
  assert(evs[1].code == "server_refused" and evs[1].reason == "update_required")
  assert(w.b.link == nil, "no reconnecting with an app the server does not take")
end

function T.errors_are_reported_not_fatal()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  assert(w.b:join("NOPE", "127.0.0.1"))
  w.frames(2)
  assert(not w.b.in_room and w.envB.notices[#w.envB.notices] == strings.get("note.server_no_room"))
  -- garbage from a broken server: it does not break the client
  w.b.sock.inbox[#w.b.sock.inbox + 1] = "{{{\n" .. '{"t":"pos","g":"x"}\n' .. '{"t":"flags","f":"x"}\n' .. '{"t":"state","flags":1}\n'
  w.frames(2)
end

function T.status_text()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  assert(w.a:status():find("no room"))
  w.connect()
  assert(w.a:status():find("host") and w.a:status():find("partner connected"))
end

function T.stub_not_loaded_still_syncs_flags()
  -- different ROM: the patch is not loaded (it warns), but the client keeps working
  local relay = F.relay()
  local envA, envB = F.rom_env({ crc = 1 }), F.rom_env({ crc = 1 })
  F.game_boot(envA, 0, 9, 10, 10, 1, 0)
  F.game_boot(envB, 0, 9, 12, 10, 1, 1)
  envA.socket, envB.socket = relay.socket, relay.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  assert(a:host("x"))
  relay.pump(a.sock)
  assert(b:join(a.room, "x"))
  for _ = 1, 60 do relay.pump(a.sock, b.sock); a:on_frame(); b:on_frame() end
  local warned = false
  for _, n in ipairs(envA.notices) do warned = warned or n == strings.get("note.patch_fail") or n == strings.get("note.patch_overworld") or n == strings.get("note.patch_unsupported") end
  assert(warned)
  F.set_flag(envA, policy.named.FLAG_BADGE01_GET)
  for _ = 1, 60 do relay.pump(a.sock, b.sock); a:on_frame(); b:on_frame() end
  assert(F.flag(envB, policy.named.FLAG_BADGE01_GET) == 1)
  assert(envA.mem.read32(mailbox.ADDR) == 0, "without the patch the mailbox is not touched")
end

-- A repel renewed just as the map changes: the stub ran the command, the game then takes callback1 back
function T.repel_renewal_survives_a_map_change()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  w.frames(5)
  local a, m, K = w.a, w.envA.mem, syms.const
  m.write8(A.sGlobalScriptContextStatus, 2) -- no script running: the player is free
  assert(a.extras:set_rule("own_repel_renew", true))
  local sb1 = m.read32(A.gSaveBlock1Ptr)
  m.write16(sb1 + K.SB1_BAG, 83); m.write16(sb1 + K.SB1_BAG + 2, 2) -- two Super Repels
  local VAR = K.VAR_REPEL_STEP_COUNT - 0x4000
  local function renewal()
    for _ = 1, 120 do
      w.frames(1)
      if a.pending and a.pending.what == "renew" then return true end
    end
  end
  F.set_var(w.envA, VAR, 200); w.frames(130)
  F.set_var(w.envA, VAR, 2)
  assert(renewal(), "the renewal is asked for")
  F.stub_frame(w.envA)
  m.write32(A.gMain, A.CB1_Overworld | 1) -- the map reloads before the answer is read
  w.frames(3)
  assert(F.var(w.envA, VAR) == 200, "the steps are set: " .. F.var(w.envA, VAR))
  F.set_var(w.envA, VAR, 2)
  assert(renewal(), "and the next repel is renewed too")
end

-- An item chosen in a battle and never used: back where the bag had it, never more units than there were
function T.an_unused_item_goes_back_to_its_pocket()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  local save, m, K = w.a.save, w.envA.mem, syms.const
  m.write32(m.read32(A.gSaveBlock2Ptr) + K.SB2_KEY, 0x5A5A1234)
  local B = K.BAG_ITEMS_N + K.BAG_KEY_N -- the slots before the Balls
  local function bag(slots)
    local b = {}
    for i = 1, #save:bag_raw() // 4 do b[i] = slots[i] and string.pack("<I2I2", slots[i][1], slots[i][2]) or "\0\0\0\0" end
    return table.concat(b)
  end
  local function back(id, was, now, want)
    assert(save:set_bag_raw(bag(now)))
    local ok = save:put_back(id, bag(was))
    assert(ok == (want ~= nil) and save:bag_raw() == bag(want or now), "item " .. id)
  end
  local full = {}
  for i = 1, K.BAG_BALLS_N do full[B + i] = { i, 9 } end
  back(4, { [B + 1] = { 4, 3 } }, { [B + 1] = { 4, 2 } }, { [B + 1] = { 4, 3 } })
  back(4, { [B + 1] = { 4, 3 } }, { [B + 1] = { 4, 1 } }, { [B + 1] = { 4, 2 } }) -- one used, one not
  back(1, { [B + 1] = { 1, 1 }, [B + 2] = { 4, 9 } }, { [B + 1] = { 4, 9 } }, { [B + 1] = { 4, 9 }, [B + 2] = { 1, 1 } }) -- its place closed up
  back(80, { { 13, 1 }, { 80, 1 } }, { { 13, 1 } }, { { 13, 1 }, { 80, 1 } })
  back(4, { [B + 1] = { 4, 100 } }, { [B + 1] = { 4, 99 } }, { [B + 1] = { 4, 100 } }) -- one stack, where a slot holds more than 99
  back(4, { [B + 1] = { 4, 99 }, [B + 2] = { 4, 1 } }, { [B + 1] = { 4, 99 } }, { [B + 1] = { 4, 99 }, [B + 2] = { 4, 1 } }) -- and where not
  back(4, { [B + 1] = { 4, 3 } }, { [B + 1] = { 4, 3 } }) -- nothing left the bag
  back(4, {}, {}) -- it was never there
  back(0, {}, {})
  local other = {}
  for k, v in pairs(full) do other[k] = v end
  other[B + 3] = { 12 + 88, 1 }
  back(3, full, other) -- its place was taken meanwhile: no other pocket is touched
  assert(save:put_back(4, nil) == false and save:put_back(4, "short") == false)
  local b = bag({ { 13, 1 }, [B + 1] = { 4, 3 } })
  assert(save:is_ball_in(4, b) and not save:is_ball_in(13, b) and not save:is_ball_in(0, b) and not save:is_ball_in(4, nil))
end

-- An item a cancelled battle gives back: on its own slot, or on the first free one of the items pocket, never beyond it. The bag's
-- quantities are stored under the save's key
function T.a_returned_item_goes_to_its_slot_or_a_free_one()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  local save, m, K = w.a.save, w.envA.mem, syms.const
  local bag = m.read32(A.gSaveBlock1Ptr) + K.SB1_BAG
  m.write32(m.read32(A.gSaveBlock2Ptr) + K.SB2_KEY, 0x5A5A1234)
  local function fill(slots)
    local b, blank = {}, string.pack("<I2I2", 0, 0)
    for i = 1, #save:bag_raw() // 4 do b[i] = slots[i] and string.pack("<I2I2", slots[i][1], slots[i][2]) or blank end
    assert(save:set_bag_raw(table.concat(b)))
  end
  local function slot(i) return string.unpack("<I2I2", save:bag_raw(), 4 * i - 3) end
  fill({ { 13, 2 }, false, { 22, 5 } })
  assert(m.read16(bag + 2) == 2 ~ 0x1234, "stored under the key")
  assert(save:return_item(22))
  assert(select(2, slot(3)) == 6 and slot(2) == 0, "on its own slot, past a free one")
  assert(save:return_item(21))
  local id, n = slot(2)
  assert(id == 21 and n == 1, "the last one had left its slot: the first free one")
  local full = {}
  for i = 1, K.BAG_ITEMS_N do full[i] = { 100 + i, 1 } end
  fill(full)
  local before = save:bag_raw()
  assert(save:return_item(13) == false and save:bag_raw() == before, "no room: the next pocket is not touched")
end

-- A pair battle this player did not start is won, and the write of the partner's game (the one that marks the trainers) is on its way or
-- never comes: nothing is marked here before it, and until it comes the same trainers are not battled again.
function T.the_trainers_of_a_won_pair_battle_wait_for_the_partners_word()
  local syms = require("data.symbols")
  local A, C, pair = syms.addr, syms.const, require("lib.pair")
  local FLAGS = C.TRAINER_FLAGS_START
  local function won(o, r)
    local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
    w.connect()
    local b, m = w.b, w.envB.mem
    local d = { id = 1, role = 0, a = 318, b = 615, lone = false, keep_b = true }
    for k, v in pairs(o or {}) do d[k] = v end
    r = r or { outcome = 1 }
    r.sent, r.recv, r.share = 0, 0, 0
    b.pair.o, b.pair.pump = d, function() return r end
    b:_pump_pair()
    b.pair.pump, b.pair.o = function() end, nil
    assert(b.save:flag(FLAGS + 318) == 0 and b.save:flag(FLAGS + 615) == 0, "nothing marked ahead of the partner's word")
    -- a trainer asks for a battle; what this game does with it
    local function asks(id)
      b.pb_release, b.pb_fallback, b.pb_request, b.asked = false, false, nil, nil
      b._ask_pair = function(self, q) self.asked = q.a end
      b._none_to_pair = function() return false end
      m.write16(A.gTrainerBattleOpponent_A, id); m.write16(A.sTrainerBattleMode, C.TB_SINGLE or 0)
      b.box:set_u8("PB_REQ", 1)
      return function()
        if b.box:u8("PB_REQ") == 1 then b:_on_trainer_battle() end
        return b.pb_release and "ends" or (b.asked or b.pb_fallback) and "battle" or b.box:u8("PB_REQ") == 1 and "waits" or "?"
      end
    end
    return b, asks
  end
  for _, id in ipairs({ 318, 615 }) do
    local b, asks = won()
    local look = asks(id)
    assert(look() == "waits", "asked again: waits for the word, " .. look())
    b:_story_take({ { FLAGS + 318, 1 }, { FLAGS + 615, 1 } }, {})
    assert(look() == "ends", "beaten: no second battle, " .. look())
  end
  local b, asks = won()
  local look = asks(318)
  look(); b.frame = b.frame + 601
  assert(look() == "battle", "the word never came: it can be battled again")
  b, asks = won(); b.partner_present = false -- its connection dropped: waited for too, up to the limit
  look = asks(318)
  assert(look() == "waits", "it may come back with the word")
  b.frame = b.frame + 601
  assert(look() == "battle", "it did not come back")
  b, asks = won(); b:_cp_forget()
  assert(asks(318)() == "battle", "another game loaded: nothing of the one left behind")
  b, asks = won()
  assert(asks(100)() == "battle", "any other trainer")
  b, asks = won({ keep_b = false })
  assert(asks(615)() == "battle", "a leader's assistant was not beaten")
  b, asks = won(nil, { outcome = 2 })
  assert(asks(318)() == "battle", "lost")
  b, asks = won({ role = 1 })
  assert(asks(318)() == "battle", "who talked: the game marks them itself")
end

-- A Leader's mark comes with the badge, and the badge with the words that player reads after the battle: however long they take, the
-- Leader is not battled again here. The script that asks ends with a notice, so this player is free to walk away.
function T.a_leader_beaten_together_waits_for_as_long_as_the_partner_reads()
  local syms = require("data.symbols")
  local A, C = syms.addr, syms.const
  local FLAG = C.TRAINER_FLAGS_START + 318
  local function world(old_client)
    local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
    w.connect()
    local b, m = w.b, w.envB.mem
    m.write8(A.sGlobalScriptContextStatus, 2)
    b._ask_pair = function(self, q) self.asked = q.a end
    b._none_to_pair = function() return false end
    b.notify = function(self, text) self.told = text end
    b._stub_pair_requests = function() end -- the test asks by itself
    b.bz_says, b.bz_free = nil, nil
    if not old_client then b:_heard_bz(0, { f = true }) end
    b:_heard_bz(0, {}) -- in the battle, and then in its words
    local pump = b.pair.pump
    b.pair.o = { id = 1, role = 0, a = 318, b = 0, lone = true, keep_b = false }
    b.pair.pump = function() return { outcome = 1, sent = 0, recv = 0, share = 0 } end
    b:_pump_pair()
    b.pair.pump, b.pair.o = pump, nil
    local function pass(n) for _ = 1, n do b.frame = b.frame + 1; if b.won_wait then b:_won_tick() end end end
    local function asks() -- talks to the Leader: what comes of it, and after how many frames
      b.pb_release, b.pb_fallback, b.pb_request, b.asked, b.told = false, false, nil, nil, nil
      m.write16(A.gTrainerBattleOpponent_A, 318); m.write16(A.sTrainerBattleMode, C.TB_SINGLE or 0)
      b.box:set_u8("PB_REQ", 1)
      for n = 0, 700 do
        b:_on_trainer_battle()
        if b.pb_release then return "ends", n end
        if b.asked or b.pb_fallback then return "battle", n end
        pass(1)
      end
      return "waits"
    end
    return b, pass, asks
  end
  local b, pass, asks = world()
  for _, n in ipairs({ 0, 601, 36000 }) do -- at once, past the limit, ten minutes later
    pass(n)
    local got, after = asks()
    assert(got == "ends" and after <= 200, n .. ": " .. got)
    assert(b.told and b.told:find("is talking to this person", 1, true), "and says why: " .. tostring(b.told))
    b.box:set_u8("PB_REQ", 0); pass(200)
  end
  b.partner_present = false; pass(300); b.partner_present = true; pass(1000)
  assert(asks() == "ends", "a connection that came back: still reading")
  b:_story_take({ { FLAG, 1 } }, {})
  assert(asks() == "ends", "the badge came: beaten")

  b, pass, asks = world(); pass(3000)
  b:_heard_bz(0, { f = true }); pass(130)
  b:_heard_bz(0, {}); pass(601) -- it talks to somebody else now
  assert(asks() == "battle", "it read to the end and no word came: only the limit is left")

  b, pass, asks = world(); pass(3000)
  b:_partner_game_left(nil, nil)
  assert(asks() == "battle", "its game was left with the badge not given")

  b, pass, asks = world(); pass(3000); b.partner_present = false; pass(601)
  assert(asks() == "battle", "it left and did not come back")

  b, pass, asks = world(true); pass(601)
  assert(asks() == "battle", "an older client never says when it is free: the limit")
end

-- A trainer whose own script opens the way sets his flag a few texts after he is marked beaten (lib/gamerules.lua _left_out). The partner's
-- game gets the mark long before the flag: to take it for a save left shut in and clear it would clear it in the winner's game as well.
function T.a_trainer_beaten_a_moment_ago_is_not_taken_for_one_left_out()
  local rs, gr, policy = require("lib.romselect"), require("lib.gamerules"), require("lib.flagpolicy")
  local STATUS, MARK = syms.addr.sGlobalScriptContextStatus, syms.const.TRAINER_FLAGS_START + 318
  local FLAG, BADGE
  for id = 0x100, 0x4FF do if policy.flag(id) == 1 then if not FLAG then FLAG = id elseif not BADGE then BADGE = id end end end
  local list, cur = gr.LEFT_OUT, rs.current
  local function world(marked, before)
    local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
    for _, env in ipairs({ w.envA, w.envB }) do env.mem.write8(STATUS, 2) end
    if marked then w.a.save:write_flag(MARK, 1); w.b.save:write_flag(MARK, 1) end
    if before then before(w) end
    rs.current = { id = "bpre", gameCode = "BPRE" }
    w.connect(); w.frames(30)
    return w, function() return w.a.save:flag(MARK) .. w.b.save:flag(MARK) end
  end
  local ok, err = pcall(function()
    gr.LEFT_OUT = { { trainer = 318, flag = FLAG, unless = BADGE } }
    local w, marks = world()
    w.envA.mem.write8(STATUS, 1); w.frames(10)
    w.a.save:write_flag(MARK, 1) -- the battle is won; the player reads what the trainer says
    w.frames(900)
    assert(marks() == "11", "while the winner reads, nobody clears the mark: " .. marks())
    w.a.save:write_flag(FLAG, 1); w.frames(10)
    w.envA.mem.write8(STATUS, 2); w.frames(400)
    assert(marks() == "11" and w.b.save:flag(FLAG) == 1, "read to the end: beaten in both games: " .. marks())

    w, marks = world()
    w.envA.mem.write8(STATUS, 1); w.frames(10)
    w.a.save:write_flag(MARK, 1); w.frames(60)
    w.a.save:write_flag(FLAG, 1); w.envA.mem.write8(STATUS, 2)
    for _ = 1, 400 do w.frames(1); assert(w.a.save:flag(MARK) == 1, "the winner's own mark never moves") end

    w, marks = world(true); w.frames(400)
    assert(marks() == "00", "both left shut in: he fights again in both games: " .. marks())
    local sent, send = 0, w.a.send
    w.a.send = function(self, msg) if msg.t == "flags" then sent = sent + 1 end; return send(self, msg) end
    w.frames(900)
    assert(marks() == "00" and sent == 0, "and it stays so with nothing more to tell: " .. marks() .. ", " .. sent)

    for _, side in ipairs({ "a", "b" }) do
      local other = side == "a" and "b" or "a"
      w, marks = world(false, function(x) x[side].save:write_flag(MARK, 1) end); w.frames(400)
      assert(marks() == "00", side .. " alone left shut in, the other never there: " .. marks())
      w, marks = world(false, function(x) x[side].save:write_flag(MARK, 1); x[other].save:write_flag(MARK, 1); x[other].save:write_flag(FLAG, 1) end)
      w.frames(400)
      assert(marks() == "11" and w[side].save:flag(FLAG) == 1, side .. " alone left shut in, the other past him: open to both " .. marks())
      w, marks = world(false, function(x) x[side].save:write_flag(MARK, 1); x[other].save:write_flag(FLAG, 1) end); w.frames(400)
      assert(marks() == "11", side .. " left shut in, the other opened the door without him: " .. marks())
      w, marks = world(true, function(x) x[side].save:write_flag(BADGE, 1) end); w.frames(400)
      local settled = marks()
      assert((settled == "11") == (w[other].save:flag(BADGE) == 1), "the badge in one: both have it and nothing moves, " .. settled)
      w.frames(900); assert(marks() == settled, "and it stays: " .. marks())
      -- the repair comes while the other is in a battle or a script of its own: it waits for it
      w, marks = world(false, function(x) x[side].save:write_flag(MARK, 1) end)
      local env = side == "a" and w.envB or w.envA
      env.mem.write8(STATUS, 1); w.frames(900)
      assert(marks() == "11", "the other's script runs: nothing moves under it " .. marks())
      env.mem.write8(STATUS, 2); w.frames(400)
      assert(marks() == "00", "over: he fights again " .. marks())
    end
  end)
  gr.LEFT_OUT, rs.current = list, cur
  assert(ok, err)
end

-- A partner whose game was left (a reset) talks to nobody: whoever it talked to is not held until it loads a game again
function T.a_partner_who_resets_holds_nobody()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  for _, env in ipairs({ w.envA, w.envB }) do
    F.npc_map(env, { { 7, syms.const.MT_FACE_DOWN, 0x13 } })
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.npc_add(env, 10, 7, 0, 9, 10, 11, 1, syms.const.MT_FACE_DOWN)
  end
  w.connect(); w.frames(30)
  local b = w.b
  b.npcs:on_talk("nt", { g = 0, m = 9, l = 7, x = 10, y = 11, f = 1, s = 1 }, { frame = b.frame, box = b.box, mem = w.envB.mem })
  w.frames(5)
  assert(b.npcs.busy[7], "held")
  b:_partner_game_left(nil, nil)
  b.bz_free = nil -- at its title: it says nothing
  w.frames(3)
  assert(not b.npcs.busy[7], "released")
end

-- That wait is over once the word came and the battle is behind: the Elite Four, whose script never looks at the trainer's mark, can be
-- challenged again after the pair lost to the next one, and a script that battles two trainers in a row goes on past both.
function T.a_trainer_beaten_together_can_be_battled_again_later()
  local syms = require("data.symbols")
  local A, C, pair, policy = syms.addr, syms.const, require("lib.pair"), require("lib.flagpolicy")
  local FLAGS, NO_INTRO = C.TRAINER_FLAGS_START, C.TB_SINGLE_NO_INTRO_TEXT
  local SIDNEY, PHOEBE, VICTOR, VICTORIA = 261, 262, 292, 299
  local function world()
    local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
    w.connect()
    w.envB.mem.write8(A.sGlobalScriptContextStatus, 2) -- no script
    return w, w.b, w.envB.mem
  end
  local function fought(b, d, outcome) -- a pair battle the partner began ends here
    local o, pump = { id = 1, role = 0, b = 0, lone = true, keep_b = false }, b.pair.pump
    for k, v in pairs(d) do o[k] = v end
    b.pair.o, b.pair.pump = o, function() return { outcome = outcome, sent = 0, recv = 0, share = 0 } end
    b:_pump_pair()
    b.pair.pump, b.pair.o = pump, nil
  end
  local function asks(b, m, id, mode) -- the trainer's script asks for the battle; what this game does with it now, and later
    b.pb_release, b.pb_fallback, b.pb_continue, b.pb_request, b.asked = false, false, false, nil, nil
    b._ask_pair = function(self, q) self.asked = q.a end
    b._none_to_pair = function() return false end
    m.write8(A.sGlobalScriptContextStatus, 1)
    m.write16(A.gTrainerBattleOpponent_A, id); m.write16(A.sTrainerBattleMode, mode)
    b.box:set_u8("PB_REQ", 1)
    return function()
      if b.box:u8("PB_REQ") == 1 then b:_on_trainer_battle() end
      return b.pb_release and "ends" or b.pb_continue and "goes on" or (b.asked or b.pb_fallback) and "battle" or "waits"
    end
  end
  local function later(w, b, n) b.frame = b.frame + n; w.frames(5) end

  -- Sidney beaten together, the word comes, the pair loses to the next one, and this player talks to Sidney
  local w, b, m = world()
  fought(b, { a = SIDNEY }, 1)
  b:_story_take({ { FLAGS + SIDNEY, 1 } }, {})
  assert(asks(b, m, SIDNEY, NO_INTRO)() == "ends", "just beaten, before the script's own mark of it came")
  m.write8(A.sGlobalScriptContextStatus, 2)
  later(w, b, 700)
  assert(asks(b, m, SIDNEY, NO_INTRO)() == "battle", "long after: challenged again")
  w, b, m = world()
  fought(b, { a = SIDNEY }, 1)
  b:_story_take({ { FLAGS + SIDNEY, 1 } }, {})
  fought(b, { a = PHOEBE }, 2)
  assert(asks(b, m, SIDNEY, NO_INTRO)() == "battle", "the pair lost to the next one: challenged again")

  -- a practice battle (its row gives no money: Radical Red's Coach, paid each time) is fought again at once
  local rows = require("data.pairs")
  local row = rows[SIDNEY]
  rows[SIDNEY] = { 0, 3, 0, 6, 0 }
  w, b, m = world()
  fought(b, { a = SIDNEY }, 1)
  b:_story_take({ { FLAGS + SIDNEY, 1 } }, {})
  local paid = asks(b, m, SIDNEY, NO_INTRO)()
  rows[SIDNEY] = row
  assert(paid == "battle", "paid for: fought, however soon")

  -- however long this player takes with the trainer's words, a mark that came after they began is a trainer already beaten
  w, b, m = world()
  fought(b, { a = 318, b = 615, lone = false, keep_b = true }, 1)
  m.write8(A.sGlobalScriptContextStatus, 1)
  later(w, b, 700)
  b:_story_take({ { FLAGS + 318, 1 }, { FLAGS + 615, 1 } }, {})
  w.frames(5)
  assert(asks(b, m, 318, C.TB_SINGLE)() == "ends", "beaten while the words were read")
  m.write8(A.sGlobalScriptContextStatus, 2); w.frames(5)
  assert(b.won_wait == nil, "nothing left of it")

  -- the Winstrates: the second one's battle was won with the first one's, and the script goes on
  for _, id in ipairs({ VICTOR, VICTORIA }) do
    w, b, m = world()
    fought(b, { a = VICTOR, b = VICTORIA, lone = false, keep_b = true }, 1)
    local look = asks(b, m, id, NO_INTRO)
    assert(look() == "waits", "the word first")
    b:_story_take({ { FLAGS + VICTOR, 1 }, { FLAGS + VICTORIA, 1 } }, {})
    assert(look() == "goes on", id .. ": the script goes on")
  end

  -- Emerald's Champion, beaten together from the room below: only his script opens the Hall's door and he has nothing to say afterwards,
  -- so the script of the player who walks in later goes on, with the partner's word or before it
  local WALLACE = 335
  for _, told in ipairs({ true, false }) do
    w, b, m = world()
    fought(b, { a = WALLACE }, 1)
    if told then b:_story_take({ { FLAGS + WALLACE, 1 } }, {}) end
    local at = b.save.position
    b.save.position = function() return { group = 16, map = 4, x = 6, y = 6 } end
    local got = asks(b, m, WALLACE, NO_INTRO)()
    b.save.position = at
    assert(got == "goes on", "the Champion's scene goes on, not " .. got)
  end

  -- a rematch is a battle of its own: never waited for, never skipped
  local REMATCH = 5 -- pret include/constants/battle_setup.h
  w, b, m = world()
  fought(b, { a = 318, b = 615, lone = false, keep_b = true }, 1)
  assert(asks(b, m, 318, REMATCH)() == "battle", "a rematch does not wait")
  b:_story_take({ { FLAGS + 318, 1 }, { FLAGS + 615, 1 } }, {})
  assert(asks(b, m, 318, REMATCH)() == "battle", "nor is it skipped")

  -- each player with a story of their own: no word will come
  w, b, m = world()
  policy.individual = true
  local ok, err = pcall(function()
    fought(b, { a = 318, b = 615, lone = false, keep_b = true }, 1)
    assert(asks(b, m, 318, C.TB_SINGLE)() == "battle", "nothing to wait for")
  end)
  policy.individual = false
  assert(ok, err)
end

-- FireRed's Champion has a row for each player's starter, so two games ask for the same battle by different ids. Emerald's data with
-- FireRed's layout: Wallace's row twice more, the last room (16:3), his (16:4) and the Hall (16:11).
function T.a_champion_with_a_row_for_each_starter_is_one_champion()
  local A, C = require("data.symbols").addr, require("data.symbols").const
  local rows, title = require("data.pairs"), require("lib.title")
  local FLAGS, ONE, TWO, THREE = C.TRAINER_FLAGS_START, 335, 852, 853
  local l = title.LEAGUES[C.SB1_FLAGS]
  local function world(map_a, map_b)
    local w = setup({ 16, map_a, 6, 6, 1, 0 }, { 16, map_b, 6, 7, 2, 1 })
    w.connect()
    for _, env in ipairs({ w.envA, w.envB }) do env.mem.write8(A.sGlobalScriptContextStatus, 2) end
    for _, c in ipairs({ w.a, w.b }) do
      c._ask_pair = function(self, q) self.asked = q.a end
      c._none_to_pair = function() return false end
    end
    w.frames(10)
    return w
  end
  local function won(c, role, a) -- a pair battle won ends here
    local pump = c.pair.pump
    c.pair.o = { id = role, role = role, a = a, b = 0, lone = true, keep_b = false }
    c.pair.pump = function() return { outcome = 1, sent = 0, recv = 0, share = 0 } end
    c:_pump_pair()
    c.pair.pump, c.pair.o = pump, nil
  end
  local function asks(c, m, id)
    c.pb_release, c.pb_fallback, c.pb_continue, c.pb_request, c.asked = false, false, false, nil, nil
    m.write16(A.gTrainerBattleOpponent_A, id); m.write16(A.sTrainerBattleMode, C.TB_SINGLE_NO_INTRO_TEXT)
    c.box:set_u8("PB_REQ", 1)
    c:_on_trainer_battle()
    return c.pb_release and "ends" or c.pb_continue and "goes on" or c.asked and "together" or c.pb_fallback and "alone" or "waits"
  end
  local function marks(c)
    local s = ""
    for _, id in ipairs({ ONE, TWO, THREE }) do s = s .. c.save:flag(FLAGS + id) end
    return s
  end
  local ok, err = pcall(function()
    rows[TWO], rows[THREE], l.hall = { table.unpack(rows[ONE]) }, { table.unpack(rows[ONE]) }, 11

    -- B a room below, A's script asked: the word of A's row makes every row beaten in B's game, and no battle is asked for
    local w = world(4, 3)
    won(w.b, 0, TWO)
    w.frames(5)
    assert(marks(w.b) == "000", "nothing before the word: A's own battle may still be cut")
    w.b:_story_take({ { FLAGS + TWO, 1 } }, {})
    w.frames(3)
    assert(marks(w.b) == "111", "beaten together: one Champion, not " .. marks(w.b))

    -- B gets there before the word: its scene goes on, as after its own battle
    w = world(4, 4)
    won(w.b, 0, TWO)
    assert(asks(w.b, w.envB.mem, ONE) == "goes on", "the one just beaten together, by another id")

    -- A's own game does the same once its row is marked: a partner with an older client is let through by it
    w = world(4, 3)
    won(w.a, 1, TWO)
    w.a.save:write_flag(FLAGS + TWO, 1)
    w.frames(3)
    assert(marks(w.a) == "111", "the asker's game too, not " .. marks(w.a))

    -- out of the League before the word (the whole team fell): that game's League begins again, and nothing is marked late
    w = world(4, 3)
    won(w.b, 0, TWO)
    w.b.save:write_flag(FLAGS + TWO, 0)
    local at = w.envB.mem.read32(A.gSaveBlock1Ptr) + 4
    w.envB.mem.write8(at + 1, 10)
    w.frames(3)
    w.b:_story_take({ { FLAGS + TWO, 1 } }, {})
    w.frames(3)
    assert(marks(w.b) == "010", "only what the partner said, not " .. marks(w.b))

    -- the partner won alone and is in the Hall: this player's Champion is fought alone, and never asks for them
    w = world(11, 4)
    w.b:_story_take({ { FLAGS + TWO, 1 } }, {})
    w.frames(3)
    assert(asks(w.b, w.envB.mem, ONE) == "alone", "nobody is called out of the Hall")
    -- an older client asks all the same: refused
    local sent
    w.a.send = function(_, msg) if msg.t == "pb_ok" or msg.t == "pb_no" then sent = msg end end
    w.a:_on_pair_request({ t = "pb", a = ONE, b = 0, lone = true, keep_b = false, tid = 1, s = 7 })
    assert(sent and sent.t == "pb_no" and sent.why == "busy", "refused from the Hall")
    -- and from the room below it is accepted, as ever
    w = world(3, 4)
    w.a.send = function(_, msg) if msg.t == "pb_ok" or msg.t == "pb_no" then sent = msg end end
    w.a._mid_frame, w.a._onto_trigger = function() return false end, function() return false end
    w.a:_on_pair_request({ t = "pb", a = ONE, b = 0, lone = true, keep_b = false, tid = 1, s = 8 })
    assert(sent.t == "pb_ok", "a room below: together, not " .. tostring(sent.why))
    assert(asks(w.b, w.envB.mem, ONE) == "together")
  end)
  rows[TWO], rows[THREE], l.hall = nil, nil, nil
  assert(ok, err)

  -- the rows as the games have them
  local pair = require("lib.pair")
  local fr = dofile((package.searchpath("data.pairs", package.path):gsub("pairs%.lua$", "bpre/pairs.lua")))
  assert(table.concat(pair.other_rows(439, fr), ",") == "438,440" and table.concat(pair.other_rows(740, fr), ",") == "739,741")
  for _, id in ipairs({ 410, 411, 412, 413, 735, 738 }) do assert(#pair.other_rows(id, fr) == 0, id .. ": a member has one row") end
  assert(#pair.other_rows(ONE) == 0, "Emerald's Champion has one row")
end

-- The rule "second_catch": what the partner's catch left standing is met alone, once this game is free
function T.the_wild_pokemon_a_catch_left_is_met_alone()
  local A = require("data.symbols").addr
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  local b, m = w.b, w.envB.mem
  local left, none, free = string.rep("\x5a", 100), false, false
  b._none_to_pair = function() return none end
  b._free_for_pair = function() return free end
  local function caught()
    b.pair.o = { id = 1, role = 0, a = 0, b = 0, wild = true }
    b.pair.pump = function() return { outcome = 7, wild = true, catch_who = 1, rest = left, sent = 0, recv = 0 } end
    b:_pump_pair()
    b.pair.pump, b.pair.o, b.pb_fallback = function() end, nil, false
    m.write8(A.gEnemyParty + 300, 1)
  end
  caught()
  free = true
  b:_second_wild()
  assert(b.second and not b.pb_fallback, "not at once")
  free, b.frame = false, b.frame + 30
  b:_second_wild()
  assert(b.second and not b.pb_fallback, "a script or a menu first")
  free = true
  for _, at in ipairs({ 2, 3 }) do -- walking or turning, and mid-step: the battle would start between two tiles
    m.write8(A.gPlayerAvatar + at, 1)
    b:_second_wild()
    assert(b.second and not b.pb_fallback, "standing still first")
    m.write8(A.gPlayerAvatar + at, 0)
  end
  b:_second_wild()
  local mb = require("lib.mailbox")
  assert(b.second == nil and b.pb_fallback == "wild", "the game's own 1v1")
  assert(m.readRange(mb.ADDR + mb.OFF.WILD_A, 100) == left, "with the one that was left")
  assert(m.read8(A.gEnemyParty + 300) == 0, "alone")
  caught(); none, b.frame = true, b.frame + 30
  b:_second_wild()
  assert(b.second == nil and not b.pb_fallback, "with nothing that can fight there is no battle")
  -- a menu left open keeps it waiting, however long; another map does not
  caught(); none, free = false, false
  local at = { group = 1, map = 2 }
  b.save.position = function() return at end
  b:_second_wild()
  at, b.frame = nil, b.frame + 5000
  b:_second_wild()
  assert(b.second and not b.pb_fallback, "a menu open for long loses nothing")
  at = { group = 1, map = 3 }
  b:_second_wild()
  assert(b.second == nil and not b.pb_fallback, "it stays on its map")
  none = false; caught()
  b:_cp_forget()
  assert(b.second == nil, "a loaded game does not meet the one the game left behind was waiting for")
end

-- The same through the client's own frame: nobody else starts that battle
function T.the_second_wild_battle_starts_by_itself()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  local b, mb = w.b, require("lib.mailbox")
  local left = string.rep("\x5a", 100)
  b._none_to_pair = function() return false end
  b.pair.pump = function() end
  w.envB.mem.write8(require("data.symbols").addr.sGlobalScriptContextStatus, 2) -- no script running
  b.second = { mon = left, from = b.frame + 5 }
  w.frames(3)
  assert(b.second, "not before its time")
  w.frames(6)
  assert(b.second == nil and w.envB.mem.readRange(mb.ADDR + mb.OFF.WILD_A, 100) == left, "the frame starts it")
end

-- The wiring of the rules to the room: who left is forgotten, a drop is not; a cut battle is voided
function T.challenge_state_follows_the_room()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  local a = w.a
  local function said() a:_handle({ t = "cl", ty = 1024 }); assert(a.challenge.peer_t == 1024) end
  said(); a:_handle({ t = "peer_left" }); assert(a.challenge.peer_t == 1024, "a drop keeps it")
  a:_handle({ t = "joined", room = a.room, host = true, peer = true }); assert(a.challenge.peer_t == 1024, "the same room keeps it")
  said(); a:_handle({ t = "peer_left", quit = true }); assert(a.challenge.peer_t == nil, "quit: forgotten")
  said(); a:_handle({ t = "joined", room = "ZZZZ", host = true }); assert(a.challenge.peer_t == nil, "another room: forgotten")
  local voided = 0
  a.challenge.void = function() voided = voided + 1 end
  local r
  a.pair.pump = function() return r end
  r = { aborted = "lost", at = "battle" }; a:_pump_pair()
  r = { aborted = "lost", at = "select" }; a:_pump_pair() -- not started: the 1v1 that follows counts
  assert(voided == 1, "voided " .. voided)
end

function T.stub_reinstalled_on_first_frame_after_map_change()
  -- A map change gives callback1 back to the game's. The patch must return on the next frame, not up to a
  -- second later: in that gap the gate is open and a one-time trainer would see the player on arrival (finding of the
  -- test bench.
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  w.frames(5)
  local loader = require("lib.loader")
  assert(loader.installed(w.envA))
  local function oks()
    local n = 0
    for _, m in ipairs(w.envA.notices) do if m == strings.get("note.patch_ok") then n = n + 1 end end
    return n
  end
  assert(oks() == 1, "the 'co-op is on' notice shows once at the start: " .. oks())
  assert(not strings.get("note.patch_ok"):find("game file", 1, true) and strings.get("note.patch_ok"):find("ROM", 1, true),
    "it says the ROM is not modified (the player's file is the save)")
  for _ = 1, 3 do
    w.envA.mem.write32(A.gMain, A.CB1_Overworld | 1) -- the game reloads the map
    assert(not loader.installed(w.envA))
    w.frames(1)
    assert(loader.installed(w.envA), "the patch must be reinstalled on the first frame")
    w.frames(2) -- misaligns with the frame counter
  end
  assert(oks() == 1, "reinstalling does not repeat the notice: " .. oks())
  -- a ROM that could never be patched does not retry every frame (only every 60)
  local envC = F.rom_env({ crc = 1 })
  F.game_boot(envC, 0, 9, 10, 10, 1, 0)
  local c = Coop.new(envC)
  c:install()
  local n = #envC.notices
  for _ = 1, 59 do c:on_frame() end
  assert(not c.was_installed and #envC.notices == n)
end

-- Round 2: both meet a wild Pokémon at the same time (crossing). A single 2v2, the host's: the host rejects the guest's
-- request with "crossed" and carries on with its own; the guest drops its own, accepts and keeps its wild Pokémon in case it is cancelled.
function T.wild_crossing_one_battle()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 2, 1 })
  w.connect()
  w.frames(5)
  local mine, theirs = string.rep("cd", 100), string.rep("ab", 100)
  local sent = { [w.a] = {}, [w.b] = {} }
  for c, sid in pairs({ [w.a] = 11, [w.b] = 22 }) do
    c.pb_request = { a = 0, b = 0, lone = false, keep_b = false, role = 1, tries = 0, wild = true, wa = c == w.a and theirs or mine,
      wb = theirs, sid = sid }
    c.send = function(_, m) table.insert(sent[c], m); return true end
  end
  local function pb(sid, wa) return { t = "pb", a = 0, b = 0, tid = 5, s = sid, w = true, wa = wa, wb = theirs, lone = false, keep_b = false } end
  w.a:_on_pair_request(pb(22, mine))
  assert(sent[w.a][1].t == "pb_no" and sent[w.a][1].why == "crossed" and w.a.pb_request.sid == 11, "the host carries on with its own")
  w.b:_on_pair_request(pb(11, theirs))
  assert(sent[w.b][1].t == "pb_ok" and sent[w.b][1].s == 11 and w.b.pb_request == nil, "the guest accepts the host's")
  local o = w.b.pair.o
  assert(w.b.pair:busy() and o.role == 1 and o.wa == theirs and o.own_wa == mine and o.sid == 11)
  -- the "crossed" that reaches the guest late does not count: its request no longer exists
  w.b:_handle({ t = "pb_no", why = "crossed", s = 22 })
  assert(w.b.pb_request == nil and not w.b.pb_fallback)
end

-- Whoever asks for the Final Duel is free to move: held from the request to its answer, so that no talk starts under the duel's start.
-- However the request ends without a duel, the controls come back; a yes hands them to the battle, which gives them back if it is
-- cancelled. Held by something else (a script), they are not touched, and a loaded state brings its own.
function T.who_asks_for_the_duel_stands_still_until_the_answer()
  local SID = 7
  local function no(why) return function(w) w.a:_handle({ t = "pb_no", why = why, s = w.a.pb_request.sid }) end end
  local function lock(w) return w.envA.mem.read8(A.sLockFieldControls) end
  local ends = {
    { "no Pokémon left", no("no_mons") },
    { "ten refusals", function(w)
      for i = 1, Coop.PB_RETRIES do
        no("busy")(w); w.frames(3)
        assert(w.a.pb_request and lock(w) == 1, "refusal " .. i .. ": still asking, still held")
      end
      no("busy")(w)
    end },
    { "a request the partner calls invalid", function(w) for _ = 1, 1 + Coop.PB_INVALID_RETRIES do no("invalid request")(w) end end },
    { "the partner cancels", function(w) w.a:_pair_lost("cancelled by the partner", false) end },
    { "no news for ten seconds", function(w) w.a.last_peer = w.a.frame - Coop.PEER_SILENCE - 1 end },
    -- the lost-connection box opens at once: it only does over free controls, and takes them for itself
    { "A's connection drops", function(w) w.a:disconnect("lost") end, 1 },
    { "A leaves the room", function(w) w.a:leave() end },
    { "the partner leaves the room", function(w) w.b:leave() end },
    { "yes, and cancelled before the battle", function(w)
      w.a:_handle({ t = "pb_ok", tid = 5, s = w.a.pb_request.sid })
      assert(w.a.pair:busy() and w.a.pair.held and not w.a.ask_held and lock(w) == 1, "the battle holds the controls now")
      w.a:_pair_lost("cancelled by the partner", false)
    end },
  }
  for _, e in ipairs(ends) do
    local w = ls_pair()
    local send = w.a.send
    w.a.send = function(c, m) if m.t == "pb" then return true end return send(c, m) end -- the answer is given by hand
    assert(w.a:duel(1))
    assert(lock(w) == 1, e[1] .. ": held from the frame it asks")
    w.frames(5)
    assert(w.a.pb_request and lock(w) == 1, e[1] .. ": held while it waits")
    e[2](w)
    w.frames(5)
    assert(not w.a.pb_request and not w.a.pair:busy() and not w.a.ask_held and lock(w) == (e[3] or 0), e[1] .. ": free again")
  end
  local w = ls_pair()
  w.a.send = function() return true end
  -- a trainer's own script holds its player: this never touches the controls
  w.envA.mem.write8(A.sLockFieldControls, 1); w.envA.mem.write8(A.sGlobalScriptContextStatus, 1)
  w.a:_ask_pair({ a = 1, b = 0, role = 1, tries = 0, sid = SID })
  w.frames(2)
  w.a.pb_request = nil
  w.frames(2)
  assert(not w.a.ask_held and lock(w) == 1, "the script's own lock stays")
  -- a loaded state: the hold is forgotten, and the controls are as the state left them
  w.idle(w.envA)
  assert(w.a:duel(1) and w.a.ask_held)
  w.a:_cp_forget()
  assert(not w.a.ask_held and not w.a.pb_request and lock(w) == 1, "forgotten without a write")
end

-- The request lands while this game is still creating a wild Pokemon of its own (public issue 7): nothing in memory says so yet but
-- the frame's work, which is not done. It is refused, and accepted once the frame is over.
function T.a_request_half_way_through_a_frame_is_refused()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 2, 1 })
  w.connect()
  w.frames(5)
  local sent, mon, m = {}, string.rep("cd", 100), w.envB.mem
  w.b.send = function(_, x) table.insert(sent, x); return true end
  m.write8(A.sGlobalScriptContextStatus, 2) -- no script running
  local function ask(intr, sid)
    m.write16(A.gMain + 0x1C, intr)
    w.b:_on_pair_request({ t = "pb", a = 0, b = 0, tid = 5, s = sid, w = true, wa = mon, wb = mon, lone = false, keep_b = false })
    return sent[#sent]
  end
  local no = ask(1, 31)
  assert(no.t == "pb_no" and no.why == "busy" and not w.b.pair:busy(), "half way through the frame: asked again later")
  local yes = ask(0, 31)
  assert(yes.t == "pb_ok" and w.b.pair:busy(), "the frame's work done: accepted, not " .. tostring(yes.why))
end

-- The partner is busy when a trainer battle starts: it is asked again every second for ten. The screen stands still meanwhile, so
-- the second refusal says who it waits for, once; a wild encounter (one second at most) says nothing.
function T.a_trainer_battle_that_waits_for_a_busy_partner_says_so()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 2, 1 })
  w.connect()
  w.frames(5)
  w.a.send = function() return true end
  local wait = string.format(strings.get("note.wait_partner"), w.a:_partner_name())
  local function said() local n = 0; for _, x in ipairs(w.envA.notices) do if x == wait then n = n + 1 end end return n end
  local function refuse() w.a:_handle({ t = "pb_no", why = "busy", s = 7 }) end
  w.a.pb_request = { a = 1, b = 0, role = 1, tries = 0, sid = 7 }
  refuse()
  assert(said() == 0, "a partner free within a second needs no word")
  refuse()
  assert(said() == 1, "the second refusal says who the battle waits for")
  refuse(); refuse()
  assert(said() == 1 and w.a.pb_request, "said once, and still asking")
  w.a.pb_request = { a = 0, b = 0, role = 1, tries = 0, sid = 7, wild = true }
  refuse(); refuse()
  assert(said() == 1, "a wild encounter says nothing")
end

-- A scripted sequence (the Space Center's three Magma grunts, the Winstrates) asks for a trainer already beaten with its pair:
-- no battle and no PAIR_RELEASE (which ends the script); the script goes on from the command after dotrainerbattle, through a
-- stand-in that gives the map its music back
function T.a_skipped_sequence_battle_goes_on_with_the_script()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 2, 1 })
  w.connect()
  w.frames(5)
  local K, m = syms.const, w.envA.mem
  local VICTORIA = 299 -- Route 111: Victor's pair (lua/data/pairs.lua)
  F.set_flag(w.envA, K.TRAINER_FLAGS_START + VICTORIA)
  local ctx, next_cmd = A.sGlobalScriptContext, 0x08F17080
  m.write32(ctx + 8, next_cmd); m.write8(A.sGlobalScriptContextStatus, 1) -- stopped after dotrainerbattle
  m.write16(A.gTrainerBattleOpponent_A, VICTORIA); m.write16(A.gTrainerBattleOpponent_B, 0)
  m.write32(A.gBattleTypeFlags, K.BT_TRAINER); m.write16(A.sTrainerBattleMode, K.TB_SINGLE_NO_INTRO_TEXT)
  local cmds = {}
  local send = w.a.box.send
  w.a.box.send = function(box, c) cmds[#cmds + 1] = c.cmd; return send(box, c) end
  w.a.box:set_u8("PB_REQ", 1)
  w.frames(2)
  local stand = mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  assert(#cmds == 0, "no command to the stub: " .. tostring(cmds[1]))
  assert(m.read32(ctx + 8) == stand and m.read8(A.sGlobalScriptContextStatus) == 0, "the script runs on, from the stand-in")
  assert(m.read8(stand) == 0x35 and m.read8(stand + 1) == 0x05, "fadedefaultbgm; goto")
  local to = 0
  for k = 0, 3 do to = to | (m.read8(stand + 2 + k) << (8 * k)) end
  assert(to == next_cmd, string.format("back to the command after the battle: %X", to))
  assert(not w.a.pb_request and not w.a.pb_release)
end

-- The same sequence with a Pokemon that levelled up in the first battle (it need not be one that evolves): its evolution waits for the
-- script to end, and the script for the answer to its second battle. The battle is answered, and the evolution comes afterwards.
function T.a_scripts_second_battle_is_answered_with_an_evolution_waiting()
  local pair, mon = require("lib.pair"), require("lib.mon")
  local function waiting() -- the first battle won, its evolution waiting for the script
    local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 2, 1 })
    w.connect()
    w.frames(5)
    local c, m = w.a, w.envA.mem
    local none = string.rep("\0", 12)
    local blank = string.rep("\0", 19) .. "\2" .. string.rep("\0", 64) .. string.char(16) .. "\0" .. string.pack("<I2", 10) .. none
    local up = mon.pack(blank, 7, 7, { G = string.pack("<I2I2I4I4", 277, 0, 900, 0), A = none, E = none, M = none })
    for k = 1, 100 do m.write8(A.gPlayerParty + k - 1, up:byte(k)) end
    m.write8(A.gPlayerPartyCount, 1)
    c.pair:begin({ id = 0, role = 1, a = 318, b = 615, tids = { [0] = 1, [1] = 2 }, sid = 7 })
    c.pair.locked, c.pair.held = false, false
    c.pair.r, c.pair.state, c.pair.evo = { outcome = pair.OUTCOME.WON, sent = 0, recv = 0, share = 0 }, "evolve", { { slot = 1, id = up } }
    m.write8(A.sLockFieldControls, 1); m.write8(A.sGlobalScriptContextStatus, 1)
    w.frames(5)
    assert(c.pair:busy() and not c.last_pair, "it waits for the script")
    return w, c, m
  end
  local function evolves(w, c, m, tag) -- the player free again
    local asked = 0
    local send = c.pair.box.send
    c.pair.box.send = function(box, q) if q.cmd == mailbox.CMD.EVOLVE then asked = asked + 1 end return send(box, q) end
    m.write8(A.sLockFieldControls, 1)
    w.frames(5)
    assert(asked == 0 and not c.pair:busy(), tag .. ": not while a script runs")
    m.write8(A.sLockFieldControls, 0); m.write8(A.sGlobalScriptContextStatus, 2)
    w.frames(10)
    assert(asked == 1, tag .. ": asked for once, " .. asked)
  end
  local K = syms.const
  local w, c, m = waiting()
  local notes = 0
  local notify = c.notify
  c.notify = function(self, s, ...) if s == strings.get("note.pair_won") then notes = notes + 1 end return notify(self, s, ...) end
  local asks
  c._ask_pair = function(_, q) asks = q.a end
  m.write16(A.gTrainerBattleOpponent_A, 100); m.write16(A.gTrainerBattleOpponent_B, 0)
  m.write32(A.gBattleTypeFlags, K.BT_TRAINER); m.write16(A.sTrainerBattleMode, K.TB_SINGLE_NO_INTRO_TEXT)
  c.box:set_u8("PB_REQ", 1)
  w.frames(5)
  assert(c.box:u8("PB_REQ") == 0 and asks == 100, "the second battle is asked of the partner")
  assert(c.last_pair and c.last_pair.outcome == pair.OUTCOME.WON and notes == 1, "the first one's result, told once: " .. notes)
  evolves(w, c, m, "after the second battle")
  assert(notes == 1 and #c.pair.results == 1, "and no other result")
  -- a game started again owes nothing: neither with the mailbox gone nor with another save loaded
  for _, how in ipairs({ "reset", "load" }) do
    w, c, m = waiting()
    c._ask_pair = function() end
    m.write32(A.gBattleTypeFlags, K.BT_TRAINER)
    c.box:set_u8("PB_REQ", 1)
    w.frames(3)
    assert(c.pair:owes(), how)
    if how == "reset" then m.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0); c:_pump_pair() else c:_new_life() end
    assert(not c.pair:owes(), how .. ": nothing of the game left behind")
  end
end

-- Risk 3 of 4a.5: a non-blocking send can take part of a line, or nothing (AGAIN). The rest goes on the next frames and the
-- partner gets whole lines; any other send error is a disconnect.
function T.output_queue_keeps_lines_whole()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  w.connect()
  w.frames(3)
  local s = w.a.sock
  local real, buf, budget = s.send, "", { 7, false, 3, 0, 1000 }
  s.send = function(self, data) -- 7 bytes, AGAIN, 3 bytes, 0 bytes, then the rest
    local b = table.remove(budget, 1)
    if b == nil then b = #data end
    if b == false then return nil, "again" end
    b = math.min(b, #data)
    buf = buf .. data:sub(1, b)
    while buf:find("\n", 1, true) do
      local line = buf:sub(1, buf:find("\n", 1, true))
      buf = buf:sub(#line + 1)
      real(self, line)
    end
    return b
  end
  w.b.remote = nil
  assert(w.a:send({ t = "pos", g = 0, m = 9, x = 33, y = 10, d = 1 }))
  assert(#w.a.outq > 0, "the rest waits in the queue")
  w.frames(4)
  assert(w.a.outq == "" and w.b.remote and w.b.remote.x == 33, "the line arrived whole")
  s.send = function() return nil, "reset" end
  w.a:send({ t = "pk" })
  assert(not w.a.sock and w.a.outq == "" and not w.a.in_room, "a real error disconnects and empties the queue")
end

-- A request opens our script in the partner's game (CMD_TRADE_OPEN); busy, it is refused and nothing opens
function T.trade_request_opens_or_refuses()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  w.connect()
  w.frames(5)
  local mB, TR = w.envB.mem, mailbox.TR
  local seen = {}
  local real = w.relay.handle
  w.relay.handle = function(s, msg) if msg.t == "tn" then seen[#seen + 1] = msg.why end; real(s, msg) end
  mB.write8(A.sLockFieldControls, 1) -- B is talking to someone
  w.b:_handle({ t = "tq", s = 7, k = "item", i = 13, n = "bbcc" })
  w.frames(3)
  assert(seen[1] == "busy" and not w.b.trade:busy() and mB.read8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE) == 0)
  mB.write8(A.sLockFieldControls, 0)
  mB.write8(A.sGlobalScriptContextStatus, 1)
  w.b:_handle({ t = "tq", s = 8, k = "item", i = 13, n = "bbcc" })
  w.frames(3)
  assert(w.b.trade:busy() and mB.read8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE) == 1, "opened")
  assert(mB.read8(mailbox.ADDR + mailbox.OFF.TR_UI) == TR.CHECK and mB.read16(mailbox.ADDR + mailbox.OFF.TR_ITEM) == 13)
  w.a:leave()
  w.frames(3)
  assert(w.b.trade.s.lost, "the partner left: the session cancels at its next wait")
end

-- ---- joint save, pause and return to the last joint save ------------------------------------------------

local SAVE_VAR, QIN_VAR = Coop.SAVE_VAR, Coop.QIN_VAR

-- Both together, free, with our script answered at once; n = the joint save both games were loaded from
local function linked(n)
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  for _, env in ipairs({ w.envA, w.envB }) do
    env.tr_auto = true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_var(env, SAVE_VAR, n or 0)
  end
  w.connect()
  w.frames(5)
  assert(w.a:_synced() and w.b:_synced(), "together after the hello")
  return w
end

-- The queue is cut (the partner loaded an older save) while a delivery of it is already written for the game: its result, read
-- afterwards, takes nothing else off the queue and stops nothing.
function T.a_queue_cut_while_a_delivery_is_with_the_game_stops_nothing()
  local G, K = mailbox.GIFT, syms.const
  for _, more in ipairs({ false, true }) do
    local w = linked()
    local b = w.b
    b:_handle({ t = "gf", k = G.ADD, i = K.ITEM_HM01, n = 1, u = true, id = b.gift_last + 1, b = 5 })
    for _ = 1, 60 do
      if b.pending and b.pending.cmd == mailbox.CMD.GIFT then break end
      w.frames(1)
    end
    assert(b.pending and b.pending.cmd == mailbox.CMD.GIFT, "the delivery is with the game")
    local h = {}
    for k, v in pairs(b.peer_hi) do h[k] = v end
    h.f, h.n = true, 0 -- the partner's new game: what it sent after its save never happened
    b:_on_hi(h)
    if more then b:_handle({ t = "gf", k = G.ADD, i = K.ITEM_HM01 + 1, n = 1, u = true, id = b.gift_last + 1, b = -1 }) end
    local kept = #b.gift_q
    w.frames(1)
    assert(b.pending == nil or b.pending.cmd ~= mailbox.CMD.GIFT or b.gift_q[1].c == b.pending, "the result was read")
    w.frames(30)
    assert(#b.gift_q == 0, "the queue drains (" .. kept .. " kept)")
    if more then
      local got = w.envB.gifts
      assert(got and got[#got].id == K.ITEM_HM01 + 1, "the newer one is given, not dropped")
    end
  end
end

-- What a reset to the title and CONTINUE does to the client: the mailbox and our code are gone, then the game loads
local function reset(env)
  env.mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0)
  env.mem.write8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE, 0)
  env.mem.write32(A.gMain, A.CB1_Overworld | 1)
  env.mem.write8(A.sLockFieldControls, 0)
  env.mem.write32(A.gMain + 4, 0) -- the title screen
  env.reset = nil
end
local function continue(env) env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1) end

-- A reset to the title and CONTINUE from an older save: what the old save lacks is not a write of this player's story, the
-- partner's game keeps it
function T.a_reset_to_an_older_save_does_not_undo_the_partners_story()
  local w = linked()
  local met = policy.named.FLAG_BADGE01_GET
  w.frames(30)
  F.set_flag(w.envA, met)
  w.frames(30)
  assert(F.flag(w.envB, met) == 1, "B has the badge")
  reset(w.envA); w.frames(5)
  F.clear_flag(w.envA, met) -- the older save: from before the badge
  continue(w.envA); w.frames(90)
  assert(loader.installed(w.envA), "the patch is in again")
  assert(F.flag(w.envB, met) == 1, "B keeps the badge")
end

-- The host's own-randomizer message is kept only with whole numbers: anything else would raise on every tick after it
function T.a_malformed_randomizer_message_is_dropped()
  local rnd = require("lib.randomizer")
  local w, keep = linked(), rnd.OWN_SYNC
  rnd.OWN_SYNC = true
  local ok, err = pcall(function()
    for _, bad in ipairs({ { m = 1.5, s = 7 }, { m = 1, s = 7.5 }, { m = 1, s = 7, c = 2.5 }, { m = 1, s = 7, o = "x" }, { s = 7 }, { m = 1 } }) do
      bad.t = "ro"
      w.b:_handle(bad)
      assert(w.b.own_rnd == nil, "kept a bad one")
    end
    w.b:_handle({ t = "ro", m = 1, s = 7 })
    assert(w.b.own_rnd and w.b.own_rnd.m == 1 and w.b.own_rnd.s == 7 and w.b.own_rnd.c == nil)
  end)
  rnd.OWN_SYNC, w.b.own_rnd = keep, nil
  assert(ok, err)
end

-- A shared scene in two whole games whose script asks two yes/no questions. play(n, who) runs n frames in which the players
-- of the games in `who` tap A; at[env] is the question each game is at (3: both answered).
local function two_questions()
  local w = ls_pair()
  local N = require("lib.names")
  local task, func = N("gTasks") + 3 * 0x28, N("Task_HandleYesNoInput")
  F.field_start(w.envA, P); w.frames(7)
  assert(w.a.scene and w.b.scene and w.b.scene.state == "shared", "the scene runs in both")
  local at = { [w.envA] = 1, [w.envB] = 1 }
  local function ask(env)
    local m, q = env.mem, at[env]
    m.write8(A.sGlobalScriptContextStatus, q <= 2 and 1 or 2)
    m.write8(A.sLockFieldControls, q <= 2 and 1 or 0)
    m.write32(A.sGlobalScriptContext + 8, 0x08200000 + q * 16)
    m.write32(task, func); m.write8(task + 4, q <= 2 and 1 or 0); m.write16(task + 8 + 4, 5)
  end
  ask(w.envA); ask(w.envB)
  local function play(n, who)
    for i = 1, n do
      for _, p in ipairs({ { w.a, w.envA }, { w.b, w.envB } }) do
        local c, env = p[1], p[2]
        env.held = (who[env] and i % 20 < 4) and 1 or 0
        local was = env.pressed
        c:on_keys_read()
        env.pressed = env.held & 1 ~= 0
        if env.pressed and not was and at[env] <= 2 then at[env] = at[env] + 1; ask(env) end
        env.held, c.keys_added = 0, 0
      end
      w.frames(1)
    end
  end
  play(10, {})
  return w, at, play
end

local function both_finish(w, at, play)
  play(600, { [w.envA] = true, [w.envB] = true })
  assert(at[w.envA] == 3 and at[w.envB] == 3, ("both reach the end: A at %d, B at %d"):format(at[w.envA], at[w.envB]))
end

-- The same, through the lock-step's own start (its kept state, its commands): with the choice in both games the scene runs faster
-- in both, and ends with the fast-forward closed to the one who did not choose it
function T.a_locked_step_scene_runs_faster_in_both_games()
  local w = ls_pair()
  w.envA.state_mem_save = function() return "kept" end
  w.a:set_extras({ ff = 4, fs = true })
  w.b:set_extras({ ff = 4, fs = true })
  w.frames(30)
  F.field_start(w.envA, P); w.frames(7)
  assert(w.a.scene and w.b.scene and w.b.scene.state == "shared", "the scene runs in both")
  w.frames(60)
  assert(w.a.snap, "the state from before it is kept")
  assert(w.a:x_view().ff == true and w.b:x_view().ff == true,
    "faster in both: " .. tostring(w.a:x_view().ff) .. " " .. tostring(w.b:x_view().ff))
  w.b:set_extras({ ff = 1, fs = true })
  w.frames(3)
  assert(w.a:x_view().ff == false, "B lets go: x1 in A")
end

-- A warp inside a shared scene puts A on the new map before B: an answer A gives then must not be A's alone, or B waits at
-- that question for ever and A at the next one
function T.a_warp_in_a_shared_scene_leaves_nobody_waiting_at_a_yes_no()
  local w, at, play = two_questions()
  F.place_player(w.envA, 0, 10, 3, 3, 1); w.frames(10)
  play(15, { [w.envA] = true })
  F.place_player(w.envB, 0, 10, 3, 3, 1); w.frames(10)
  both_finish(w, at, play)
end

-- The connection drops in the middle of a shared scene, A answers alone and the connection is back before the next question:
-- the sharing ends for the rest of that script, so neither waits for an answer that was never sent
function T.a_drop_in_a_shared_scene_leaves_nobody_waiting_at_a_yes_no()
  local w, at, play = two_questions()
  w.relay.drop(w.b.sock)
  w.b:disconnect()
  w.frames(3)
  play(15, { [w.envA] = true })
  assert(at[w.envA] == 2 and at[w.envB] == 1, "A answered the first question alone")
  w.frames(Coop.RECONNECT_EVERY + 5)
  assert(w.a:_partner_ok() and w.b:_partner_ok(), "together again")
  both_finish(w, at, play)
end

function T.pause_while_the_partner_is_away()
  local w = linked()
  w.relay.drop(w.b.sock) -- B's connection drops: the server keeps the seat
  w.b:disconnect()
  w.frames(3)
  local s = w.a.trade.s
  assert(s and s.role == "W" and w.envA.mem.read8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE) == 1, "A waits in our script")
  assert(w.b.trade.s and w.b.trade.s.role == "W", "B too (no connection)")
  assert(w.b.link and w.b.reconnect_at, "B goes back by itself")
  w.frames(Coop.RECONNECT_EVERY + 5)
  assert(w.a:_synced() and w.b:_synced(), "together again")
  assert(not w.a.trade.s and w.a.trade.last.result == "resumed" and w.b.trade.last.result == "resumed", "both resume")
end

-- The pause box says why: a partner who reset is still connected and only waited for; once the link goes too, the box says that
function T.the_pause_box_tells_a_reset_from_a_lost_connection()
  local w = linked()
  local function box_says(key)
    local bytes = require("lib.trade").text(strings.get(key)) .. "\255"
    return w.envA.mem.readRange(mailbox.ADDR + mailbox.OFF.TR_TEXT, #bytes) == bytes
  end
  reset(w.envB); w.frames(5)
  assert(w.a.trade.s and w.a.trade.s.role == "W" and w.a.partner_present, "A waits; B is at the title, still in the room")
  assert(box_says("trade.away_here"), "not told as a lost connection")
  w.relay.drop(w.b.sock)
  w.b:disconnect()
  w.frames(3)
  assert(w.a.trade.s and box_says("trade.away"), "now it is one")
  w.frames(Coop.RECONNECT_EVERY + 40) -- B is back in the room, its game still at the title
  assert(w.a.partner_present and w.a.trade.s and box_says("trade.away_here"), "back in the room: waited for again")
end

-- The partner is back while the pause box is still being printed (slow text): the text ends there, the controls do not wait for it
function T.the_pause_box_does_not_finish_its_text_once_the_partner_is_back()
  local w = linked()
  local m, N = w.envA.mem, require("lib.names")
  local printer, text = N("sTextPrinters"), N("gStringVar4")
  w.relay.drop(w.b.sock)
  w.b:disconnect()
  w.envA.tr_hold = mailbox.TR.SHOW -- A's box stays mid-text
  w.frames(3)
  for i = 0, 30 do m.write8(text + i, 0xBB) end
  m.write32(printer, text + 10)
  m.write8(printer + 0x1B, 1)
  w.frames(2)
  assert(w.a.trade.s and w.a.trade.s.role == "W" and m.read8(text + 10) == 0xBB, "still away: the text goes on")
  w.frames(Coop.RECONNECT_EVERY + 5)
  assert(w.a:_synced(), "together again")
  assert(m.read8(text + 10) == 0xFF and m.read8(text + 9) == 0xBB, "the text ends where the printer is")
  local seq = mailbox.ADDR + mailbox.OFF.TR_SEQ
  m.write8(seq, (m.read8(seq) + 1) & 0xFF) -- the text has ended: the step is answered
  w.frames(3)
  assert(not w.a.trade.s and w.a.trade.last.result == "resumed", "A resumes")
end

-- The portal's gate on the automatic reconnect (Coop:gate_reconnects): socket:connect blocks the app while the host is unreachable, so
-- the client opens no socket at all until the portal says it saw the host's port open.
function T.a_gated_reconnect_connects_only_to_a_host_the_portal_saw()
  local w = linked()
  local made = 0
  w.envB.socket = function() made = made + 1; return w.relay.socket() end
  w.b:gate_reconnects(true)
  w.relay.drop(w.b.sock)
  w.b:disconnect()
  w.frames(3)
  assert(w.b.link and w.b.reconnect_at, "B wants to go back")
  w.frames(Coop.RECONNECT_EVERY * 3) -- the host is unreachable: no verdict at all
  assert(made == 0 and not w.b.sock, "no connect attempt without a verdict")
  w.b:reach(false)
  w.frames(Coop.RECONNECT_EVERY * 2)
  assert(made == 0 and not w.b.sock, "none after an 'unreachable' verdict either")
  assert(w.b.reconnect_at, "it keeps waiting")
  w.b:reach(true)
  w.frames(1)
  assert(made == 1 and w.b.sock, "one attempt as soon as the host is reachable")
  w.frames(5)
  assert(w.a:_synced() and w.b:_synced(), "together again")
  -- a verdict is one attempt: the next drop waits for a new one
  w.relay.drop(w.b.sock)
  w.b:disconnect()
  w.frames(Coop.RECONNECT_EVERY * 2)
  assert(made == 1 and not w.b.sock, "the old verdict is spent")
  -- a verdict that is too old is not trusted either
  w.b:reach(true)
  w.frames(Coop.REACH_FRESH + 10)
  assert(made == 2, "it was fresh when the tick came")
  w.b:disconnect()
  w.b:gate_reconnects(true) -- (also clears the verdict)
  w.b:reach(true)
  w.b.reconnect_at = w.b.frame + Coop.REACH_FRESH + 50
  w.frames(Coop.REACH_FRESH + 60)
  assert(made == 2 and not w.b.sock, "a verdict older than REACH_FRESH is not trusted")
end

function T.without_the_gate_the_reconnect_is_unchanged()
  local w = linked()
  local made = 0
  w.envB.socket = function() made = made + 1; return w.relay.socket() end
  w.relay.drop(w.b.sock)
  w.b:disconnect()
  w.frames(Coop.RECONNECT_EVERY + 5)
  assert(made == 1 and w.b.sock, "it connects by itself, as always")
end

-- A relay with no record of the pair (the Local game's relay lives in the host's portal and starts empty each time): both games went
-- on after their joint save 3 and are together; the relay is lost and a new room is made. Nothing goes back: there is no record to go
-- back to, and a room is not what defines the joint save (each game carries its own number).
function T.a_new_relay_with_no_record_sends_nobody_back()
  local w = linked(3)
  assert(not w.a.clean and not w.b.clean, "both went on from joint save 3")
  for code in pairs(w.relay.rooms) do w.relay.rooms[code] = nil end -- the host's portal was closed and opened again
  w.a:disconnect(); w.b:disconnect()
  w.frames(Coop.RECONNECT_EVERY + 5) -- both try to go back to the room that is gone
  assert(not w.a.link and not w.b.link and not w.a.seen and not w.b.seen, "the pair is forgotten")
  assert(not w.a.must_reload and not w.b.must_reload)
  w.connect() -- a new room: A hosts, B joins by scanning
  w.frames(10)
  assert(not w.a.must_reload and not w.b.must_reload and not w.envA.reset and not w.envB.reset, "nobody goes back")
  assert(w.a:_synced() and w.b:_synced() and w.a:_n() == 3 and w.b:_n() == 3, "together, both at joint save 3")
  assert(not w.a.trade.s and not w.b.trade.s, "no pause either")
end

function T.leave_is_not_a_pause()
  local w = linked()
  w.b:leave()
  w.frames(5)
  assert(w.a.seen == nil and w.b.seen == nil and not w.a.trade.s and not w.b.trade.s and not w.b.link)
end

function T.a_partner_reset_brings_both_back_to_the_joint_save()
  local w = linked(3)
  reset(w.envB)
  w.frames(1)
  assert(not w.b.ingame)
  w.frames(5)
  assert(w.a.trade.s and w.a.trade.s.role == "W", "A waits while B is at the title")
  local old = w.b.life
  continue(w.envB)
  w.frames(60) -- B loads its save (the client reinstalls by itself): a new life
  assert(w.b.life ~= old and w.b.clean)
  w.frames(5)
  assert(w.a.must_reload and w.envA.reset, "A, which went on after save 3, goes back to it")
  assert(not w.b:_synced(), "B waits for A")
  reset(w.envA)
  w.frames(5)
  continue(w.envA)
  w.frames(70)
  assert(not w.a.must_reload and w.a:_synced() and w.b:_synced(), "both from save 3, together")
  assert(not w.a.trade.s and not w.b.trade.s)
end

function T.both_games_save_from_the_start_menu()
  local w = linked(2)
  w.envA.mem.write8(mailbox.ADDR + mailbox.OFF.SV_STATE, mailbox.SV.ASK) -- A chose SAVE (the save_message hook)
  w.frames(20)
  assert(w.envA.saves == 1 and w.envB.saves == 1, "both saved once")
  assert(F.var(w.envA, SAVE_VAR) == 3 and F.var(w.envB, SAVE_VAR) == 3, "as joint save 3")
  assert(not w.a.native_save and w.b.trade.last.result == "saved" and w.a.peer_n == 3 and w.b.peer_n == 3)
  -- FireRed's dialog reads gSaveAttemptStatus on the frame after the save: still the game's own 1, so it says "saved", not "save error"
  assert(w.envA.save_read == 1, "the game still read its own success status after the joint save, read " .. tostring(w.envA.save_read))
  w.frames(10)
  assert(w.envA.mem.read16(A.gSaveAttemptStatus) == 0, "an old success status is cleared once the game has read it")
  -- alone (the partner is away) the native save is refused
  w.relay.drop(w.b.sock)
  w.b:disconnect()
  w.frames(2)
  w.envA.mem.write8(mailbox.ADDR + mailbox.OFF.SV_STATE, mailbox.SV.ASK)
  w.frames(2)
  assert(w.envA.saves == 1 and w.envA.mem.read8(mailbox.ADDR + mailbox.OFF.SV_STATE) == mailbox.SV.IDLE, "cancelled")
end

function T.deliveries_are_numbered_once_and_go_into_the_save()
  local w = linked()
  local G = mailbox.GIFT
  local K = syms.const
  F.gift_note(w.envA, G.ADD, K.ITEM_HM01, 0, 1, 3)
  w.frames(10)
  assert(#(w.envB.gifts or {}) == 1 and F.var(w.envB, QIN_VAR) == 1 and w.b.gift_last == 1, "applied and noted in the game")
  w.b:_handle({ t = "gf", k = G.ADD, i = K.ITEM_HM01, n = 1, u = true, id = 1, b = 0 }) -- the server sends it again
  w.frames(10)
  assert(#w.envB.gifts == 1, "an id already received is not applied twice")
end

-- Both talk to the giver at once and each has its own battle with him first: each game's script gives its own, and nobody gets two. Later,
-- the same Pokemon from somebody else reaches both again.
-- The prize a trainer's script hands over after a battle both players won: only the one who talked runs that script
function T.what_a_trainer_gives_after_a_battle_won_together_is_for_both()
  local pair = require("lib.pair")
  local G = mailbox.GIFT
  local POTION, REPEL = 13, 86
  local function won(c, outcome, script)
    c.env.mem.write8(A.sGlobalScriptContextStatus, script and 1 or 2)
    c.pair.r = { outcome = outcome, sent = 0, recv = 0, share = 0 }
  end
  for _, case in ipairs({ { pair.OUTCOME.WON, false, 1 }, { pair.OUTCOME.LOST, false, 0 }, { pair.OUTCOME.WON, true, 0 } }) do
    local w = linked()
    w.frames(10)
    won(w.a, case[1], true)
    won(w.b, case[1], case[2]) -- the partner only helped, or had the same scene and gets its own
    w.frames(5)
    F.gift_note(w.envA, G.ADD, POTION, 0, 1, 1)
    if case[2] then F.gift_note(w.envB, G.ADD, POTION, 0, 1, 1) end
    w.frames(60)
    assert(#(w.envB.gifts or {}) == case[3] and #(w.envA.gifts or {}) == 0,
      string.format("outcome %d, own script %s: %d", case[1], tostring(case[2]), #(w.envB.gifts or {})))
    for _, e in ipairs({ w.envA, w.envB }) do e.mem.write8(A.sGlobalScriptContextStatus, 2) end
    w.frames(5)
    F.gift_note(w.envA, G.ADD, REPEL, 0, 1, 1) -- a later one, of another script, stays with whoever got it
    w.frames(60)
    assert(#(w.envB.gifts or {}) == case[3], "the script is over")
  end
end

function T.a_pokemon_both_were_given_at_once_is_not_given_twice()
  local G = mailbox.GIFT
  for _, kind in ipairs({ G.MON, G.EGG }) do
    for _, gap in ipairs({ 0, 5, 900 }) do -- the partner's battle ends so many frames later
      local w = linked()
      w.frames(10)
      local id2 = kind == G.EGG and 175 or 133
      for _, e in ipairs({ w.envA, w.envB }) do e.mem.write8(A.sGlobalScriptContextStatus, 0) end
      w.frames(30)
      F.gift_note(w.envA, kind, 133, 0, 5, 0)
      w.frames(gap)
      F.gift_note(w.envB, kind, id2, 0, 5, 0)
      for _, e in ipairs({ w.envA, w.envB }) do e.mem.write8(A.sGlobalScriptContextStatus, 2) end
      w.frames(120)
      assert(#(w.envA.gifts or {}) == 0 and #(w.envB.gifts or {}) == 0, "each has the one of its own script, " .. gap)
      w.frames(400)
      F.gift_note(w.envA, kind, 133, 0, 5, 0)
      w.frames(60)
      assert(#(w.envB.gifts or {}) == 1 and #(w.envA.gifts or {}) == 0, "another one: both again, " .. gap)
      w.frames(400)
      F.gift_note(w.envB, kind, 133, 0, 5, 0)
      w.frames(60)
      assert(#(w.envA.gifts or {}) == 1, "and the partner's, long after")
    end
  end
end

-- Items belong to each player: a delivery for both only goes while together in "together"
function T.no_delivery_in_individual_mode_or_apart()
  local w = linked()
  local G = mailbox.GIFT
  local K = syms.const
  w.a.pair.rules = { free_mode = true } -- the host plays "individual"
  w.frames(10)
  F.gift_note(w.envA, G.ADD, K.ITEM_HM01, 0, 1, 3)
  w.frames(10)
  assert(#(w.envB.gifts or {}) == 0 and w.b.gift_last == 0, "individual: B gets nothing")
  w.a.pair.rules = { free_mode = false }
  w.frames(10)
  w.a.remote.x = w.a.remote.x + 20 -- "together", but the partner is far away
  w.frames(2)
  assert(w.a.real_gate == 1)
  F.gift_note(w.envA, G.ADD, K.ITEM_HM01 + 1, 0, 1, 3)
  w.frames(2)
  assert(#(w.envB.gifts or {}) == 0, "apart: B gets nothing")
end

-- The rule leader_tm_late: a Leader's TM reaches a partner who is away, and one who joins after it was won, once in each bag
local ROCK_TOMB, GOT_ROCK_TOMB = 327, 0xA5
function T.a_leaders_tm_reaches_a_partner_who_is_away_only_with_the_rule()
  for _, on in ipairs({ false, true }) do
    local w = linked()
    local G = mailbox.GIFT
    w.a.pair.rules = { leader_tm_late = on }
    w.frames(10)
    w.a.remote.x = w.a.remote.x + 20
    w.frames(2)
    assert(w.a.real_gate == 1)
    F.gift_note(w.envA, G.ADD, 13, 0, 1, 1) -- a Potion stays with whoever got it, rule or no rule
    F.gift_note(w.envA, G.ADD, ROCK_TOMB, 0, 1, 4)
    w.frames(10)
    local g = w.envB.gifts or {}
    assert(#g == (on and 1 or 0) and (not on or g[1].id == ROCK_TOMB), "the TM, only with the rule: " .. #g)
  end
end

function T.a_leaders_tm_won_before_joining_is_handed_over_only_with_the_rule()
  for _, on in ipairs({ false, true }) do
    for _, who in ipairs({ "envA", "envB" }) do -- the host won it, or the guest
      local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
      for _, env in ipairs({ w.envA, w.envB }) do
        env.tr_auto = true
        env.mem.write8(A.sGlobalScriptContextStatus, 2)
        F.set_var(env, SAVE_VAR, 0)
      end
      w.a.pair.rules = { leader_tm_late = on }
      F.set_flag(w[who], GOT_ROCK_TOMB)
      w.connect()
      w.frames(30)
      local other = who == "envA" and "envB" or "envA"
      assert(F.flag(w[other], GOT_ROCK_TOMB) == (on and 1 or 0), "the mark comes with the TM, or the Leader still has it")
      assert(not w.a:stories_differ() and not w.b:stories_differ(), "and it is no difference")
      local g = w[other].gifts or {}
      assert(#g == (on and 1 or 0) and (not on or g[1].id == ROCK_TOMB and g[1].unique == 0), who .. ": " .. #g)
      assert(#(w[who].gifts or {}) == 0, "whoever has it gets no second one")
      w.a.state_due, w.b.state_due = true, true -- the merge again
      w.frames(30)
      assert(#(w[other].gifts or {}) == (on and 1 or 0), "once")
    end
  end
end

function T.a_leaders_tm_is_never_given_twice_after_a_cut()
  local G = mailbox.GIFT
  local function gf(id) return { t = "gf", k = G.ADD, i = ROCK_TOMB, n = 1, id = id, b = 0 } end
  local function story(w)
    local mine = w.b.save:flags_raw()
    local theirs = mine:sub(1, GOT_ROCK_TOMB // 8) .. string.char(mine:byte(GOT_ROCK_TOMB // 8 + 1) | 1 << GOT_ROCK_TOMB % 8)
      .. mine:sub(GOT_ROCK_TOMB // 8 + 2)
    w.b.pending_state = { t = "state", flags = flagsync.hex(theirs), vars = flagsync.hex(w.b.save:vars_raw()) }
  end
  for _, first in ipairs({ "story", "delivery" }) do
    local w = linked()
    w.a.pair.rules = { leader_tm_late = true }
    w.frames(10)
    if first == "story" then story(w); w.frames(10); w.b:_handle(gf(1))
    else w.b:_handle(gf(1)); w.frames(10); story(w) end
    w.frames(10)
    assert(#(w.envB.gifts or {}) == 1, first .. " first: one TM, not " .. #(w.envB.gifts or {}))
    assert(#w.b.gift_q == 0 and w.b.gift_last == 1 and F.var(w.envB, QIN_VAR) == 1, "the other is counted as received")
    w.b:_new_life() -- another game loaded: what was given in the last one never happened
    assert(next(w.b.item_got) == nil)
  end
end

-- A Leader's script gives the TM, waits for the text and only then sets its flag. A cut in between, with either game saved, closed and
-- opened again before the rejoin, leaves one TM in each bag: the flag goes in with the TM.
function T.a_leaders_tm_and_its_flag_are_never_parted_by_a_cut_or_a_restart()
  local G, K = mailbox.GIFT, syms.const
  local function count(env) local n = 0 for _, g in ipairs(env.gifts or {}) do if g.id == ROCK_TOMB then n = n + 1 end end return n end
  for _, restart in ipairs({ "nobody", "B", "both" }) do
    for _, text in ipairs({ "read while apart", "still open at the rejoin" }) do
      local w = linked()
      w.a.pair.rules = { leader_tm_late = true }
      w.frames(10)
      F.set_flag(w.envA, K.BADGE1_FLAG)
      w.frames(20)
      F.gift_note(w.envA, G.ADD, ROCK_TOMB, 0, 1, 4)
      w.envA.mem.write8(A.sLockFieldControls, 1) -- the text is open
      w.frames(20)
      assert(count(w.envB) == 1 and F.flag(w.envB, GOT_ROCK_TOMB) == 1, "the TM and its flag together")
      w.relay.drop(w.b.sock); w.b.link = nil; w.b:disconnect("cut")
      w.frames(2)
      if text == "read while apart" then F.set_flag(w.envA, GOT_ROCK_TOMB); w.envA.mem.write8(A.sLockFieldControls, 0) end
      w.frames(20)
      if restart ~= "nobody" then w.b:_new_life() end -- saved (the bag, the flags and the counter), closed and opened
      if restart == "both" and text == "read while apart" then w.a:_new_life() end -- no game saves inside a text
      assert(w.b:join(w.a.room, "127.0.0.1"))
      w.frames(200)
      F.set_flag(w.envA, GOT_ROCK_TOMB)
      w.envA.mem.write8(A.sLockFieldControls, 0)
      w.frames(60)
      local why = restart .. " restarted, " .. text .. ": "
      assert(count(w.envB) == 1, why .. "B has " .. count(w.envB))
      assert(count(w.envA) == 0, why .. "A was given another")
      assert(#w.a.gift_q == 0 and #w.b.gift_q == 0, why .. "nothing waits")
    end
  end
end

-- The delivery lost in the cut, sent again once the merge gave the TM and the game was closed and opened: the flag says it is here
function T.a_leaders_tm_sent_again_after_the_merge_gave_it_is_not_given()
  local G = mailbox.GIFT
  local w = linked()
  w.a.pair.rules = { leader_tm_late = true }
  w.frames(10)
  F.set_flag(w.envB, GOT_ROCK_TOMB)
  w.b:_handle({ t = "gf", k = G.ADD, i = ROCK_TOMB, n = 1, tm = true, id = 1, b = 0 })
  w.frames(20)
  assert(#(w.envB.gifts or {}) == 0 and #w.b.gift_q == 0 and F.var(w.envB, QIN_VAR) == 1, "counted as received")
  -- the flag that comes while the TM waits for a battle or a menu to end is the partner's own write: the TM is still due
  w.b:_handle({ t = "gf", k = G.ADD, i = 296, n = 1, tm = true, id = 2, b = 0 })
  w.b:_handle({ t = "flags", f = { { 0xA6, 1 } }, v = {} })
  assert(F.flag(w.envB, 0xA6) == 0, "and the flag waits with it")
  w.frames(20)
  assert(#(w.envB.gifts or {}) == 1 and F.flag(w.envB, 0xA6) == 1, "given")
end

-- The same TM out of an item ball the randomizer filled is no Leader's: his flag stays clear, or his own would never be given
function T.a_leaders_tm_found_elsewhere_leaves_the_leaders_flag_alone()
  local w = linked()
  w.a.pair.rules = { leader_tm_late = true }
  w.frames(10)
  F.gift_note(w.envA, mailbox.GIFT.ADD, ROCK_TOMB, 0, 1, 4)
  w.frames(30)
  assert(F.flag(w.envB, GOT_ROCK_TOMB) == 0 and F.flag(w.envA, GOT_ROCK_TOMB) == 0)
  assert(#w.envB.gifts == 1, "it is given")
  F.set_flag(w.envA, GOT_ROCK_TOMB) -- and the Leader still owes his own
  w.frames(30)
  assert(#w.envB.gifts == 2 and F.flag(w.envB, GOT_ROCK_TOMB) == 1)
end

-- Radical Red's engine says yes on a full pocket and writes the item over another one (Save:bag_room): what finds no room is never
-- written for the game. It is told and counted as the other games' refusals are, and holds nothing behind it (a joint save waits
-- for an empty queue).
function T.a_delivery_that_finds_no_room_is_told_and_never_sent()
  local G = mailbox.GIFT
  local w = linked()
  w.b.save.bag_room = function(_, id) return id ~= 265 end
  local said = string.format(strings.get("note.gift_add_full"), strings.get("gift.what_key"))
  local function told() local n = 0 for _, t in ipairs(w.envB.notices) do if t == said then n = n + 1 end end return n end
  w.b:_handle({ t = "gf", k = G.ADD, i = 265, n = 1, u = true, id = 1, b = 0 })
  w.b:_handle({ t = "gf", k = G.ADD, i = 13, n = 1, id = 2, b = 0 })
  w.frames(60)
  assert(#w.envB.gifts == 1 and w.envB.gifts[1].id == 13, "only the one with room goes out")
  assert(#w.b.gift_q == 0 and F.var(w.envB, QIN_VAR) == 2, "both are answered")
  assert(told() == 1, "told once, not " .. told())
end

-- The same for what the player's own settings give: answered as a game whose engine refuses it
function T.an_extra_that_finds_no_room_is_never_sent()
  local w = linked()
  local room = false
  w.b.save.bag_room = function() return room end
  local function told() local n = 0 for _, t in ipairs(w.envB.notices) do if t == strings.get("note.bag_full") then n = n + 1 end end return n end
  w.b.extras:_queue({ cmd = mailbox.CMD.GIFT, arg = mailbox.GIFT.ADD, x = 13, y = 0, obj = 3, gfx = 0, what = "give", item = 13 })
  w.frames(30)
  assert(#(w.envB.gifts or {}) == 0 and #w.b.extras.q == 0 and told() == 1, "told, not sent")
  w.b.extras:_queue({ cmd = mailbox.CMD.GIFT, arg = mailbox.GIFT.REMOVE, x = 13, y = 0, obj = 1, gfx = 0, what = "unheld_back", item = 13 })
  w.frames(30)
  assert(#(w.envB.gifts or {}) == 1, "what takes away needs no room")
  room = true
  w.b.extras:_queue({ cmd = mailbox.CMD.GIFT, arg = mailbox.GIFT.ADD, x = 13, y = 0, obj = 3, gfx = 0, what = "give", item = 13 })
  w.frames(30)
  assert(#w.envB.gifts == 2 and w.envB.gifts[2].n == 3 and told() == 1)
end

-- The wire says neither which flag a delivery sets nor that it is the merge's
function T.a_delivery_cannot_name_the_flag_it_sets()
  local w = linked()
  w.b:_handle({ t = "gf", k = mailbox.GIFT.ADD, i = 13, n = 1, id = 1, b = 0, mark = 0x89, story = true, late = true })
  w.frames(20)
  assert(#(w.envB.gifts or {}) == 1 and F.flag(w.envB, 0x89) == 0)
end

-- The merge brings an HM's flag and the HM, and the HM waits for the field to be free. The start menu is open: its player saves there
-- and closes the app. Flag and HM go in together, so the next merge brings both.
function T.an_hm_the_merge_still_owes_is_not_lost_with_a_save_and_a_close()
  local GOT_CUT, HM01 = 0x89, syms.const.ITEM_HM01
  local w = linked()
  local other = {}
  for i = 1, #w.b.save:flags_raw() do other[i] = w.b.save:flags_raw():sub(i, i) end
  other[GOT_CUT // 8 + 1] = string.char(other[GOT_CUT // 8 + 1]:byte() | 1 << GOT_CUT % 8)
  local function state() return { t = "state", flags = flagsync.hex(table.concat(other)), vars = flagsync.hex(w.b.save:vars_raw()) } end
  local free, open = w.b._free_for_pair, true
  w.b._free_for_pair = function(s, ...) return not open and free(s, ...) end
  w.b.pending_state = state()
  w.frames(30)
  assert(#(w.envB.gifts or {}) == 0 and #w.b.gift_q == 1, "it waits for the menu to close")
  assert(F.flag(w.envB, GOT_CUT) == 0, "a save made now says nothing of an HM that is not in the bag")
  w.b:_new_life()
  open = false
  w.b.pending_state = state()
  w.frames(30)
  assert(#w.envB.gifts == 1 and w.envB.gifts[1].id == HM01 and F.flag(w.envB, GOT_CUT) == 1, "the next merge brings both")
  w.b.pending_state = state()
  w.frames(30)
  assert(#w.envB.gifts == 1, "once")
end

-- Two games of one pair that went apart (one played on alone) come back to one story by joining, and nobody's team pays for it: a
-- whole saved game sent across would bring its party, its bag and its money with it.
function T.the_story_of_the_game_further_on_arrives_without_touching_the_team()
  local SB1 = 0x02025000 -- lua/test/fake.lua
  for _, ahead in ipairs({ "envA", "envB" }) do
    local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
    local behind = ahead == "envA" and "envB" or "envA"
    for n, env in ipairs({ w.envA, w.envB }) do
      env.tr_auto = true
      env.mem.write8(A.sGlobalScriptContextStatus, 2)
      F.set_var(env, SAVE_VAR, 0)
      for i = 0, 599 do env.mem.write8(A.gPlayerParty + i, (i * 7 + n) & 0xFF) end
      for i = 0x234, 0x497 do env.mem.write8(SB1 + i, (i * 5 + n) & 0xFF) end -- the save's own party and the money
    end
    local function team(env)
      local t = {}
      for i = 0, 599 do t[#t + 1] = env.mem.read8(A.gPlayerParty + i) end
      for i = 0x234, 0x497 do t[#t + 1] = env.mem.read8(SB1 + i) end
      return table.concat(t, ",")
    end
    local before = { envA = team(w.envA), envB = team(w.envB) }
    for id = 0x867, 0x86A do F.set_flag(w[ahead], id) end -- four badges
    F.set_flag(w[ahead], 0x89) -- and HM01 taken
    w.connect()
    w.frames(30)
    for id = 0x867, 0x86A do assert(F.flag(w[behind], id) == 1, "the badge " .. id) end
    local g = w[behind].gifts or {}
    assert(#g == 1 and g[1].id == syms.const.ITEM_HM01, "and the HM the story assumes")
    assert(team(w.envA) == before.envA and team(w.envB) == before.envB, ahead .. " ahead: both teams as they were")
  end
end

-- The portal's performance overlay asks for the relay round trip: a ping goes out once, the pong stops the clock (in frames).
function T.ping_now_measures_the_round_trip()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  assert(w.a:ping_now() == nil, "not connected: nothing to measure")
  w.connect()
  assert(w.a:ping_now() == nil and w.a.ping_at, "the ping is out")
  local at = w.a.ping_at
  w.a:ping_now() -- one at a time
  assert(w.a.ping_at == at)
  for _ = 1, 4 do w.a:on_frame() end
  w.relay.pump(w.a.sock)
  assert(w.a.rtt == w.a.frame - at and w.a.rtt >= 4 and w.a.ping_at == nil, "the pong closes it")
  assert(w.a:ping_now() == w.a.rtt and w.a.ping_at, "the last answer is kept while the next ping is out")
  w.a:disconnect()
  assert(w.a.ping_at == nil)
end

-- However slowly the frames go by (a loaded machine), a server that answers is never taken for a silent one
function T.a_server_that_answers_is_never_a_lost_connection()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  local now = 1000
  w.envA.time = function() now = now + 1; return now end
  w.connect()
  w.b:leave() -- nothing else is heard while the partner is away
  for _ = 1, Coop.QUIET_FRAMES * 3 do
    w.frames(1)
    assert(w.a.in_room and not w.a.reconnect_at, "still in the room") -- every frame: a lost one goes back by itself
  end
end

-- A path that goes dead reports nothing for minutes: a server that does not answer a ping of its own is a lost connection, and only then.
function T.a_server_that_goes_silent_is_a_lost_connection()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  local now = 1000
  w.envA.time = function() return now end
  w.connect()
  local function quiet(n) -- frames of A alone: nothing reaches it
    for _ = 1, n do w.a:on_frame() end
  end
  w.a.heard, w.a.asked = w.a.frame, nil
  quiet(Coop.QUIET_FRAMES - 1)
  assert(w.a.in_room and not w.a.asked, "a short silence is nothing")
  quiet(1)
  assert(w.a.asked, "asked")
  quiet(Coop.QUIET_FRAMES * 3)
  assert(w.a.in_room, "fast-forward: the clock has not passed")
  now = now + Coop.QUIET_SECONDS
  w.a.heard, w.a.asked = w.a.frame, nil -- what any data does
  quiet(Coop.QUIET_FRAMES)
  now = now + 3600
  quiet(1)
  assert(w.a.in_room, "back from an hour's pause: the frames have not passed")
  quiet(Coop.QUIET_FRAMES)
  assert(not w.a.in_room and not w.a.sock and w.a.reconnect_at, "no answer: lost, and it goes back by itself")
end

-- The portal's Menu says a partner is not answering after 10 s with no news from it (Coop:partner_quiet), not before.
function T.a_partner_with_no_news_for_ten_seconds_is_quiet()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  assert(w.a:partner_quiet() == false, "alone")
  w.connect()
  w.frames(Coop.PEER_SILENCE * 2)
  assert(not w.a:partner_quiet() and not w.b:partner_quiet(), "a healthy pair, standing still")
  local function alone(n) for _ = 1, n do w.a:on_frame() end end -- nothing of B's reaches A
  w.a.last_peer = w.a.frame
  alone(Coop.PEER_SILENCE)
  assert(not w.a:partner_quiet(), "10 s is still waited out")
  alone(1)
  assert(w.a:partner_quiet())
  w.a.partner_away = true
  assert(not w.a:partner_quiet(), "it said it is away: that is what is shown")
  w.a.partner_away = false
  w.frames(Coop.KEEPALIVE_EVERY + 2)
  assert(not w.a:partner_quiet(), "heard again")
end

-- Solo play and rejoin ---------------------------------------------------------------------
local solo = require("lib.solo")

-- A guest whose host plays the story together keeps it together alone, whatever its own setting says
function T.alone_a_guest_keeps_the_hosts_story_mode()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  w.b.pair.rules = { free_mode = true } -- B's own setting: individual
  w.connect()
  w.frames(10)
  assert(solo.mode(w.b.save) == 1 and solo.mode(w.a.save) == 0, "the host's mode is in B's save")
  assert(not w.b:_free_effective())
  w.b:leave()
  w.frames(2)
  assert(w.b:host("127.0.0.1"))
  w.frames(5)
  assert(not w.b:_free_effective() and w.b.mode_noted, "alone: still together")
  solo.set_mode(w.b.save, 2) -- a host that played individual: B's own setting counts alone
  assert(w.b:_free_effective())
end

-- Ground items are per player: the partner's ball taken while apart is not merged, the ball stays
function T.join_keeps_a_ground_item_the_partner_took()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  F.set_flag(w.envB, 0x3E8) -- B picked up the Potion alone
  F.set_flag(w.envB, 0x1F4) -- and a hidden item
  w.connect()
  w.frames(15)
  assert(F.flag(w.envA, 0x3E8) == 0 and F.flag(w.envA, 0x1F4) == 0, "A keeps its own")
  F.set_flag(w.envA, 0x3E9) -- live: A picks up another one
  w.frames(30)
  assert(F.flag(w.envB, 0x3E9) == 0, "not sent to B")
end

-- Story mode "individual" and the reunite ------------------------------------------------------

local CUT = 0x89 -- FLAG_RECEIVED_HM_CUT

local function individual()
  local w = linked()
  w.a.pair.rules = { free_mode = true }
  w.frames(30)
  assert(policy.individual and w.b:_rules().free_mode, "both play individual")
  return w
end

-- Each player has their own story: no story flag or var travels, live or at the join, and no scene is shared
function T.individual_keeps_the_stories_apart()
  local w = individual()
  assert(not w.a:stories_differ() and not w.b:stories_differ() and w.a.peer_rd and w.b.peer_rd, "equal so far")
  F.set_flag(w.envA, CUT); F.set_var(w.envA, 80, 5)
  w.frames(30)
  assert(F.flag(w.envB, CUT) == 0 and F.var(w.envB, 80) == 0, "not live")
  assert(w.a:stories_differ() and w.b:stories_differ(), "both see the difference")
  w.b:_handle({ t = "state", flags = require("lib.flagsync").hex(w.a.save:flags_raw()), vars = require("lib.flagsync").hex(w.a.save:vars_raw()) })
  w.frames(2)
  assert(F.flag(w.envB, CUT) == 0, "not at the join")
  for _, env in ipairs({ w.envA, w.envB }) do
    env.mem.write8(A.sGlobalScriptContextStatus, 2); env.mem.write8(A.sLockFieldControls, 0)
  end
  local send, asked = w.a.send, 0
  w.a.send = function(self, m) if m.t == "zq" then asked = asked + 1 end; return send(self, m) end
  F.scene_start(w.envA, 0x081E811F) -- Birch's trigger in Littleroot Town (story)
  w.frames(6)
  assert(asked == 0 and w.a.scene == nil and not w.envB.scenes, "no shared scene")
  policy.individual = false
end

-- Back to "together" while the stories differ is refused (the portal hears why); after a reunite it is accepted
function T.together_waits_for_a_reunite()
  local w = individual()
  F.started(w.envA); F.started(w.envB)
  F.set_flag(w.envA, CUT)
  w.frames(30)
  local ok, why = w.a:set_rule("free_mode", false)
  assert(not ok and why == strings.get("note.reunite_first") and w.a:_rules().free_mode, "refused")
  local v = w.a:settings_view()
  assert(v.refused and v.refused.n == 1 and v.refused.k == "free_mode" and v.refused.v == true)
  -- B adopts A's story: A's flags, and HM01 through the delivery queue
  local view = w.b:_reunite_view()
  assert(view and view.me == 2 and view.p[1] == w.a:_reunite_view().p[1])
  local fs = require("lib.flagsync")
  assert(w.b:_reunite_apply(fs.hex(w.a.save:flags_raw()), fs.hex(w.a.save:vars_raw())))
  w.frames(30)
  assert(F.flag(w.envB, CUT) == 1 and #(w.envB.gifts or {}) == 1 and w.envB.gifts[1].id == 339, "B has A's story and HM01")
  assert(not w.a:stories_differ() and not w.b:stories_differ() and not w.b:_reunite_view())
  assert(w.a:set_rule("free_mode", false))
  w.frames(30)
  assert(not policy.individual, "together again")
  assert(not w.b:_reunite_apply("zz", "zz"), "never a story that is not one")
end

-- A save that went on alone in "individual" joins a host that plays together: the union gives its "received" flags, and the
-- items they stand for come with them
function T.together_join_gives_the_items_the_story_assumes()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  F.set_flag(w.envB, CUT)
  for _, env in ipairs({ w.envA, w.envB }) do env.mem.write8(A.sGlobalScriptContextStatus, 2) end
  w.connect()
  w.frames(30)
  assert(F.flag(w.envA, CUT) == 1 and #(w.envA.gifts or {}) == 1 and w.envA.gifts[1].id == 339, "A gets HM01 with the flag")
  assert(#(w.envB.gifts or {}) == 0)
end

-- In a shared scene the partner's story writes wait for this game's copy to end: both games run the same script a few frames
-- apart, and a flag the other copy has just set must not send this one down another way of a check it has not reached yet
-- (Rustboro's rival: each game at another yes/no, each waiting for the other's answer)
function T.a_shared_scene_holds_the_partners_flags_until_it_ends()
  local w = ls_pair()
  local met = policy.named.FLAG_BADGE01_GET
  w.frames(30) -- the flag sync's first scan only takes the snapshot
  F.field_start(w.envA, P); w.frames(7)
  assert(w.a.scene and w.b.scene and w.b.scene.state == "shared", "the scene runs in both")
  F.set_flag(w.envA, met)
  w.frames(50)
  assert(F.flag(w.envB, met) == 0, "B's copy of the scene does not see A's write yet")
  w.idle(w.envA); w.frames(50)
  assert(F.flag(w.envB, met) == 0, "A's scene is over, B's is not: still held")
  w.idle(w.envB); w.frames(3)
  assert(w.b.scene == nil and F.flag(w.envB, met) == 1, "B's scene over: A's write is applied")
end


-- The follower's copy starts a few frames after the lead's: a write of the lead's script that comes in between (Mr. Briney's
-- `FLAG_MR_BRINEY_SAILING_INTRO`, the Route 104 rival's `FLAG_REGISTER_RIVAL_POKENAV`) is held too
function T.the_partners_writes_are_held_while_this_games_scene_is_about_to_start()
  local w = ls_pair()
  local met = policy.named.FLAG_BADGE01_GET
  w.frames(30)
  assert(w.b.scene == nil)
  w.b.ls_pend = w.b.frame -- the start command is on its way (the lead said go); the copy has not started yet
  F.set_flag(w.envA, met)
  w.frames(50)
  assert(F.flag(w.envB, met) == 0 and #w.b.flags_held > 0, "held before the copy starts")
  w.b.ls_pend = nil
  w.frames(3)
  assert(F.flag(w.envB, met) == 1, "applied once nothing is about to start")
end

-- A held write this game makes again before its copy of the scene ends is stale. Radical
-- Red clears its scene NPC flag 0x200 at a scene's start and sets it at the end; the partner's held clear, applied after the end, put
-- the flag back to 0 (in both games at the same pace, in one only when a scan of the set came in between: FLAG_DIFF:512).
function T.a_held_write_this_game_made_again_is_dropped()
  local w = ls_pair()
  local f = policy.named.FLAG_BADGE01_GET
  local function clear(env) -- lua/test/fake.lua's SB1 and F.set_flag, the other way
    local a = 0x02025000 + 0x1270 + f // 8
    env.mem.write8(a, env.mem.read8(a) & ~(1 << (f % 8)))
  end
  F.set_flag(w.envA, f); F.set_flag(w.envB, f)
  w.frames(30) -- the snapshots hold the flag set
  F.field_start(w.envA, P); w.frames(7)
  assert(w.b.scene and w.b.scene.state == "shared", "the scene runs in both")
  clear(w.envA); clear(w.envB) -- each copy's clearflag
  w.frames(50)
  assert(#w.b.flags_held > 0, "B holds A's clear")
  while w.a.frame % Coop.SYNC_EVERY ~= 1 do w.frames(1) end -- just after a flag read: the scene ends before the next one
  F.set_flag(w.envA, f); F.set_flag(w.envB, f) -- each copy's setflag as its last step
  w.idle(w.envA); w.idle(w.envB); w.frames(5)
  assert(w.b.scene == nil and w.a.scene == nil and w.a.frame % Coop.SYNC_EVERY ~= 0, "over before the next flag read")
  w.frames(50)
  assert(w.b.scene == nil and w.a.scene == nil)
  assert(F.flag(w.envA, f) == 1 and F.flag(w.envB, f) == 1, "the stale clears are dropped: both keep the scene's last write")
end

function T.a_held_write_this_game_wrote_and_wrote_back_is_dropped()
  local w = ls_pair()
  local f = policy.named.FLAG_BADGE01_GET
  local function clear(env)
    local a = 0x02025000 + 0x1270 + f // 8
    env.mem.write8(a, env.mem.read8(a) & ~(1 << (f % 8)))
  end
  F.set_flag(w.envA, f); F.set_flag(w.envB, f)
  w.frames(30)
  F.field_start(w.envA, P); w.frames(7)
  assert(w.a.scene and w.b.scene and w.a.scene.state == "shared" and w.b.scene.state == "shared", "the scene runs in both")
  clear(w.envA)
  w.frames(30)
  assert(#w.b.flags_held > 0 and F.flag(w.envB, f) == 1, "B holds A's clear before its own copy clears")
  clear(w.envB); w.frames(30) -- B's own clear, after the hold
  F.set_flag(w.envA, f); F.set_flag(w.envB, f) -- each copy's set
  w.frames(30)
  assert(#w.b.flags_held > 1, "B holds A's set too")
  w.idle(w.envA); w.idle(w.envB); w.frames(50)
  assert(w.a.scene == nil and w.b.scene == nil)
  assert(F.flag(w.envA, f) == 1 and F.flag(w.envB, f) == 1, "both keep the scene's last write")
end

-- ---- where the partner's sprite is drawn ------------------------------------------------
-- A 6 x 5 map whose live grid (with the 7-tile border and the +15/+14 of the real game) is walkable everywhere: only the layout's own
-- size keeps the sprite inside. blocked: "x,y" -> true marks collision bits on a tile.
local function drawn_world(px, py, dir, blocked)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, px, py, dir or 1, 0)
  local m, follow = env.mem, require("lib.follow")
  local lay, W, H, grid = 0x08F11240, 6, 5, 0x02030000
  m.write32(A.gMapHeader, lay); m.write32(lay, W); m.write32(lay + 4, H)
  local bw, bh = W + 15, H + 14
  m.write32(follow.BACKUP_LAYOUT, bw); m.write32(follow.BACKUP_LAYOUT + 4, bh); m.write32(follow.BACKUP_LAYOUT + 8, grid)
  for y = -7, H + 6 do for x = -7, W + 7 do
    m.write16(grid + ((y + 7) * bw + x + 7) * 2, (blocked or {})[x .. "," .. y] and 0x0C00 or 0)
  end end
  local c = Coop.new(env)
  c.partner_present, c.frame = true, 100
  c.remote = { group = 0, map = 9, x = px, y = py, dir = 2 }
  return c, env
end
local function shown(c, px, py, dir) local s = c:_shown_remote({ group = 0, map = 9, x = px, y = py, dir = dir or 1 }); return s.x .. "," .. s.y end

function T.a_tile_outside_the_map_is_never_free()
  local c = drawn_world(0, 0, 1)
  assert(not c:_tile_free(-1, 0) and not c:_tile_free(0, -1) and not c:_tile_free(6, 2) and not c:_tile_free(2, 5), "the border is not the map")
  assert(c:_tile_free(1, 0) and c:_tile_free(0, 1), "inside and walkable")
  assert(not c:_tile_free(0, 0), "this player's own tile is not free")
end

function T.two_players_on_one_tile_are_drawn_apart_inside_the_map()
  local c = drawn_world(0, 0, 1) -- the map's corner, facing south: east of it is the first side tried
  assert(shown(c, 0, 0, 1) == "1,0", "beside the player, inside the map")
  c = drawn_world(0, 0, 4) -- facing east: left (north) and right (south): north is off the map, south is inside
  assert(shown(c, 0, 0, 4) == "0,1")
  c = drawn_world(5, 4, 1)
  assert(shown(c, 5, 4, 1) == "4,4", "east is off the map: west")
end

function T.a_sprite_drawn_aside_lets_the_player_through_while_held_towards()
  local c, env = drawn_world(2, 2, 1)
  local at = 0x02040000 + 0x0B
  c.save = { object_addr = function() return 0x02040000 end }
  local me, obj = { group = 0, map = 9, x = 2, y = 2, dir = 1 }, { id = 3, x = 3, y = 2 }
  local function elev(keys, r, waits)
    env.mem.write16(require("data.symbols").addr.gMain + 0x2C, keys)
    c:_ghost_pass(me, obj, obj, r or c.remote, waits)
    return env.mem.read8(at)
  end
  env.mem.write8(at, 0x33)
  assert(elev(0) == 0x33, "solid with nothing held: a talk still finds it")
  assert(elev(0x10) == 0x3F, "held towards it: walked through")
  assert(elev(0x20) == 0x33, "held away: solid again")
  assert(elev(0x10, { x = 3, y = 2 }) == 0x33, "the partner's real tile: solid")
  assert(elev(0x10, { x = 3, y = 2 }, true) == 0x3F, "parked at a pick, waiting for this player: walked through on its real tile")
  assert(elev(0, { x = 3, y = 2 }, true) == 0x33, "nothing held: solid, a talk still finds it")
end

-- The game's own answer for a step from the player onto the tile of object `obj` (pret, IsElevationMismatchAt and
-- AreElevationsCompatible, reference only): elevation 0 goes with every other one, 15 included.
function T.a_player_at_elevation_0_walks_through_a_sprite_of_ours_while_held_towards()
  local A, follow = require("data.symbols").addr, require("lib.follow")
  local c, env = drawn_world(2, 2, 1)
  local m, grid = env.mem, 0x02030000
  local function tile(x, y, e) m.write16(grid + ((y + 7) * (6 + 15) + x + 7) * 2, e << 12) end
  local me_at, obj_at = A.gObjectEvents, A.gObjectEvents + 0x24
  local function place(at, x, y, b) m.write8(at, 1); m.write16(at + 0x10, x + 7); m.write16(at + 0x12, y + 7); m.write8(at + 0x0B, b) end
  m.write8(A.gPlayerAvatar + 5, 0)
  local me, obj = { group = 0, map = 9, x = 2, y = 2, dir = 1 }, { id = 1, x = 3, y = 2 }
  local function frame(keys, o)
    m.write16(A.gMain + 0x2C, keys)
    c:_ghost_pass(me, o or obj, o or obj, c.remote)
    c:_ghost_lend(me, o or obj)
  end
  local function blocked()
    local a, b, t = m.read8(me_at + 0x0B) & 0xF, m.read8(obj_at + 0x0B) & 0xF, follow.elevation(m, obj.x, obj.y)
    local mismatch = a ~= 0 and t ~= 0 and t ~= 15 and t ~= a
    return mismatch or a == 0 or b == 0 or a == b
  end
  for _, case in ipairs({ { floor = 0, to = 0, was = 0x00 }, { floor = 0, to = 3, was = 0x30 }, { floor = 0, to = 4, was = 0x40 },
    { floor = 0, to = 15, was = 0x30 } }) do
    tile(2, 2, case.floor); tile(3, 2, case.to)
    place(me_at, 2, 2, case.was); place(obj_at, 3, 2, 0x33)
    frame(0)
    assert(blocked() and m.read8(me_at + 0x0B) == case.was, "nothing held: solid, the player untouched")
    frame(0x10); frame(0x10)
    assert(not blocked(), "held towards it: walked through, to elevation " .. case.to)
    assert(m.read8(me_at + 0x0B) >> 4 == case.was >> 4, "the drawing priority is kept")
    frame(0x20)
    assert(blocked() and m.read8(me_at + 0x0B) == case.was, "held away: the player is put back")
  end
  -- a partner's follower is marked for good and is walked through the same way
  tile(2, 2, 0); tile(3, 2, 0)
  place(me_at, 2, 2, 0x00); place(obj_at, 3, 2, 0x3F)
  m.write16(A.gMain + 0x2C, 0x10); c:_ghost_lend(me, nil, obj)
  assert(not blocked(), "a follower stops nobody at elevation 0 either")
  -- the step: the game writes the elevation of the new tile, except on or off a tile of 15, where it keeps what it finds
  place(me_at, 3, 2, m.read8(me_at + 0x0B)); tile(3, 2, 15)
  m.write16(A.gMain + 0x2C, 0); c:_ghost_lend(me, nil, obj)
  assert(m.read8(me_at + 0x0B) & 0xF == 0, "stepped onto a tile of 15: ours is taken back")
  -- an elevation the game wrote with the step stays
  tile(3, 2, 3)
  place(me_at, 2, 2, 0x00); place(obj_at, 3, 2, 0x3F)
  m.write16(A.gMain + 0x2C, 0x10); c:_ghost_lend(me, nil, obj)
  place(me_at, 3, 2, 0x33); m.write16(A.gMain + 0x2C, 0); c:_ghost_lend(me, nil, obj)
  assert(m.read8(me_at + 0x0B) == 0x33, "the game's own after a step")
end

-- The game walks one direction of those held (up, down, left, right), and reads none while the field controls are locked (a menu, a
-- dialog, a save): nothing is lent for a sprite the player cannot be walking into.
function T.an_elevation_is_lent_only_towards_where_the_game_walks()
  local A = require("data.symbols").addr
  local c, env = drawn_world(2, 2, 1)
  local m, grid = env.mem, 0x02030000
  local function tile(x, y, e) m.write16(grid + ((y + 7) * (6 + 15) + x + 7) * 2, e << 12) end
  local me_at, obj_at = A.gObjectEvents, A.gObjectEvents + 0x24
  local function place(at, x, y, b) m.write8(at, 1); m.write16(at + 0x10, x + 7); m.write16(at + 0x12, y + 7); m.write8(at + 0x0B, b) end
  m.write8(A.gPlayerAvatar + 5, 0)
  local me, obj = { group = 0, map = 9, x = 2, y = 2, dir = 1 }, { id = 1, x = 3, y = 2 }
  tile(2, 1, 4); tile(3, 2, 3)
  place(me_at, 2, 2, 0x00); place(obj_at, 3, 2, 0x3F)
  local function lent(keys)
    m.write16(A.gMain + 0x2C, keys)
    c:_ghost_lend(me, obj)
    return m.read8(me_at + 0x0B) & 0xF
  end
  assert(lent(0x10) == 3, "right, towards the sprite")
  for _, k in ipairs({ 0x40, 0x80, 0x20 }) do
    assert(lent(0x10 | k) == 0, "the game walks the other direction held: nothing lent, key " .. k)
  end
  assert(lent(0x10) == 3)
  m.write8(A.sLockFieldControls, 1)
  assert(lent(0x10) == 0, "a menu or a save dialog is open: given back at once")
  m.write8(A.sLockFieldControls, 0)
  assert(lent(0x10) == 3, "and lent again once it closes")
end

-- The same through the frame loop: without its call there, nothing is lent.
function T.a_frame_lends_the_elevation_and_takes_it_back()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  w.frames(10)
  local m = w.envA.mem
  local me_at = A.gObjectEvents + m.read8(A.gPlayerAvatar + 5) * 0x24
  local i = partner_obj(w.envA)
  local ghost_at = A.gObjectEvents + i * 0x24
  m.write16(me_at + 0x10, 13 + 7); m.write16(me_at + 0x12, 10 + 7)
  F.place_player(w.envA, 0, 9, 13, 10, 4)
  m.write8(me_at + 0x0B, 0x30)
  m.write8(ghost_at + 0x0B, 0x3F)
  m.write16(A.gMain + 0x2C, 0x10)
  w.frames(1)
  assert(m.read8(me_at + 0x0B) == 0x33, "lent by the frame loop")
  m.write16(A.gMain + 0x2C, 0)
  w.frames(1)
  assert(m.read8(me_at + 0x0B) == 0x30, "and taken back by it")
end

function T.the_sprite_stays_on_the_players_tile_only_when_no_tile_is_free()
  local walls = { ["1,0"] = true, ["0,1"] = true }
  local c, env = drawn_world(0, 0, 1, walls) -- the corner: the other two sides are off the map, these two are walls
  assert(shown(c, 0, 0, 1) == "0,0", "no free tile: on the same tile")
  env.mem.write16(0x02030000 + ((0 + 7) * (6 + 15) + 1 + 7) * 2, 0) -- a way opens: asked again after the recheck period
  c.frame = c.frame + 5
  assert(shown(c, 0, 0, 1) == "0,0", "not asked again at once (stability)")
  c.frame = c.frame + require("lib.coop").APART_RECHECK
  assert(shown(c, 0, 0, 1) == "1,0", "asked again later: now beside")
end

function T.the_drawn_tile_stays_while_nothing_changes_and_returns_when_they_separate()
  local c, env = drawn_world(2, 2, 1)
  local first = shown(c, 2, 2, 1)
  assert(first ~= "2,2")
  for dir = 1, 4 do c.frame = c.frame + 1; assert(shown(c, 2, 2, dir) == first, "a turn on the spot does not move the sprite") end
  -- the partner's real tile moves away: the real tile is the target again
  c.remote.x, c.remote.y = 4, 2
  assert(shown(c, 2, 2, 1) == "4,2", "separated: the real tile")
  c.remote.x, c.remote.y = 2, 2
  assert(shown(c, 2, 2, 1) ~= "2,2", "together again: beside")
end

function T.a_cached_tile_that_stops_being_free_is_chosen_again()
  local c, env = drawn_world(2, 2, 1)
  local first = shown(c, 2, 2, 1)
  local fx, fy = first:match("(%d+),(%d+)")
  local o = A.gObjectEvents + 3 * 0x24 -- a person walks onto the sprite's tile
  env.mem.write8(o, 1); env.mem.write8(o + 8, 7); env.mem.write16(o + 0x10, tonumber(fx) + 7); env.mem.write16(o + 0x12, tonumber(fy) + 7)
  c.frame = c.frame + 1
  local second = shown(c, 2, 2, 1)
  assert(second ~= first and second ~= "2,2", "another free tile, never the player's")
end

function T.in_a_scene_the_sprite_is_behind_and_never_on_the_players_tile()
  local c = drawn_world(2, 2, 1)
  c.scene = { state = "shared" }
  c.remote.dir = 2 -- the partner faces north: behind it is south
  assert(shown(c, 2, 2, 1) == "2,3", "behind the partner")
  -- behind is a wall: beside the player instead (never the same tile while any side is free)
  c = drawn_world(2, 2, 1, { ["2,3"] = true })
  c.scene = { state = "shared" }
  assert(shown(c, 2, 2, 1) ~= "2,2" and shown(c, 2, 2, 1) ~= "2,3", "beside")
  -- the partner on another tile whose tile behind is the player's: the real tile
  c = drawn_world(2, 3, 1)
  c.scene = { state = "shared" }
  c.remote.x, c.remote.y, c.remote.dir = 2, 2, 1 -- faces south: behind it is north (2,1), free
  assert(shown(c, 2, 3, 1) == "2,1")
  c.remote.dir = 2 -- faces north: behind is (2,3): the player's tile, not free: the real tile
  c.frame = c.frame + 1; c.remote.x = 3; c.remote.y = 3; c.remote.dir = 4 -- another real tile, behind is (2,3): the player's tile
  assert(shown(c, 2, 3, 1) == "3,3", "behind would be the player's tile: the real tile")
end

function T.a_closed_socket_forgets_its_descriptor_number()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local made = {}
  env.socket = function()
    local raw = { calls = {} }
    raw.close = function(self) self.calls[#self.calls + 1] = "close" end
    raw.open = function(self, addr, port) self.calls[#self.calls + 1] = "open " .. addr .. ":" .. port end
    local s = { _s = raw, add = function() end, connect = function() return true end, close = function(self) self._s:close() end,
      send = function(_, line) return #line end, receive = function() return nil, "again" end, poll = function() end }
    made[#made + 1] = s
    return s
  end
  local c = Coop.new(env)
  assert(c:join("ABCD", "127.0.0.1"))
  c:disconnect("lost", "test")
  assert(table.concat(made[1]._s.calls, ",") == "close,open 192.0.2.1:0",
    "after close, a bind that fails sets the number to none: " .. table.concat(made[1]._s.calls, ","))
  assert(c:join("ABCD", "127.0.0.1"))
  assert(c.sock == made[2] and #made[2]._s.calls == 0, "the live socket is untouched")
  -- a host whose sockets have no inner object only gets the close
  env.socket = function() return { add = function() end, connect = function() return true end, close = function() end,
    send = function(_, line) return #line end, receive = function() return nil, "again" end, poll = function() end } end
  local c2 = Coop.new(env)
  assert(c2:join("ABCD", "127.0.0.1"))
  c2:disconnect("lost", "test")
  assert(c2.sock == nil)
end

-- NET1: the relay closes the connection with a plain FIN: the socket is readable but mGBA's receive answers "again" (stale errno).
-- Two such wake-ups in a row are a lost server (the same notice and state as a reset); one alone, or an "again" after data, is not.
function T.a_clean_close_of_the_relay_is_a_lost_server()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  w.connect()
  w.frames(3)
  local s = w.a.sock
  assert(w.a.sock and w.a.in_room, "connected")
  -- no data waiting: the host never wakes the callback, nothing happens however many frames pass
  w.frames(30)
  assert(w.a.sock == s, "an ordinary empty poll does not fire")
  -- one odd wake-up that reads nothing is not enough
  s.callbacks.received(s)
  assert(w.a.sock == s, "one empty wake-up is not a close")
  -- data arrives (and its trailing 'again' is the normal end of the bytes): the count starts over
  s.inbox[#s.inbox + 1] = '{"t":"pong"}\n'
  s.callbacks.received(s)
  assert(w.a.sock == s and w.a.eof_calls == 0, "data resets the count")
  s.callbacks.received(s)
  assert(w.a.sock == s, "one again, after the reset, is still not a close")
  -- the FIN: readable, nothing to read, twice
  s.callbacks.received(s)
  assert(not w.a.sock, "the second empty wake-up is the server's close")
  assert(not w.a.in_room, "same state as a lost connection")
end

-- Solo story play: a game started from the alone slot ("Play alone": checkpoints with solo) sits in a
-- room with no partner. With the stored "Story" setting at its default (together) that room closed the gate and the player could not take
-- the starter ("Together mode is on"). The alone slot's story is individual: the gate is open, the setting reads individual, and a save
-- that was a guest of a host playing together (solo.mode 1) does not keep it together there. A game that is not solo is unchanged.
local function alone_game(solo_opt)
  local relay = F.relay()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.socket = relay.socket
  local a = Coop.new(env)
  if solo_opt then a:checkpoints("cp/", { fs = env.fs, solo = true }) end
  assert(a:host("127.0.0.1"))
  for _ = 1, 4 do relay.pump(a.sock); a:on_frame(); F.stub_frame(env) end
  assert(a.in_room and not a.partner_present)
  return a, env
end

function T.solo_story_never_waits_for_a_partner()
  local a, env = alone_game(true)
  assert(a:_rules().free_mode == true, "the alone game's story reads individual with the default setting")
  assert(a.free == true and a.real_gate == 1, "individual in force; the room's gate would be closed")
  assert(mailbox.new(env.mem):u8("GATE_CLOSED") == 0, "the story gate is open: nothing waits for a partner")
  assert(policy.individual == true, "the flag policy plays the story individually")
  for _, n in ipairs(env.notices) do assert(n ~= strings.get("note.together_on"), "no 'together mode' notice") end
  -- a save that was the guest of a host playing together keeps nothing of it in the alone slot
  solo.set_mode(a.save, 1)
  assert(a:_free_effective() == true and not a.mode_noted, "the host's together mode is not kept alone in the alone slot")
end

function T.a_game_that_is_not_solo_keeps_the_gate_shut_without_a_partner()
  local a, env = alone_game(false)
  assert(a:_rules().free_mode == false and a.free == false, "together slot, nobody here: the story waits")
  assert(mailbox.new(env.mem):u8("GATE_CLOSED") == 1, "the gate is closed in a room with no partner")
end

-- a game played alone ("Play alone": checkpoints with solo) does not announce its room to a partner nobody expects;
-- going to find one (unquiet) or a partner arriving makes it announce itself as in any other game
function T.solo_game_keeps_quiet_about_its_room()
  local relay = F.relay()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.socket = relay.socket
  local a = Coop.new(env)
  a:checkpoints("cp/", { fs = env.fs, solo = true })
  assert(a:host("127.0.0.1"))
  for _ = 1, 3 do relay.pump(a.sock); a:on_frame(); F.stub_frame(env) end
  assert(a.in_room and not a.partner_present)
  for _, n in ipairs(env.notices) do
    assert(not n:find(a.room, 1, true), "a solo game announced its room: " .. n)
  end
  -- the same game after the player went to find a partner
  a:unquiet()
  a:leave()
  env.notices = {}
  assert(a:host("127.0.0.1"))
  for _ = 1, 3 do relay.pump(a.sock); a:on_frame(); F.stub_frame(env) end
  local told = false
  for _, n in ipairs(env.notices) do
    if n:find(a.room, 1, true) then told = true end
  end
  assert(told, "after unquiet the room is announced")
end

function T.the_run_record_ignores_the_pairs_rules_without_a_room()
  local achieve = require("lib.achieve")
  local function battle(host_it, r)
    local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
    local env, c = w.envA, w.a
    w.frames(2)
    if host_it then assert(c:host("127.0.0.1")); w.frames(1); assert(c.in_room) end
    c.run_err = nil
    c.pair.rules = r
    env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
    c.run_in_battle = false
    c:_run_tick()
    env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
    local L = achieve.ledger(env.mem)
    assert(L, "the record exists")
    return L, c
  end
  local pairs_rules = { exp_p1 = 150, exp_p2 = 150, exp_pair = 200, money_loss = 0, wipe = "retry" }
  local L, c = battle(false, pairs_rules)
  assert(not c.in_room and L.first_battle, "alone, the battle was seen")
  assert(not L.easier, "the pair's rules alone do not mark the run")
  L = battle(false, { friendly_fire = false })
  assert(L.easier, "an option that is not the pair's still does")
  L, c = battle(true, pairs_rules)
  assert(c.in_room and L.easier, "in a room they mark it")
end

-- The busy icon over the ghost follows what the partner's `bz` kind says, and goes with the ghost
function T.busy_icon_follows_the_partner()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  w.frames(10)
  local function icons(env)
    local n = 0
    for i = 1, 63 do
      local at = A.gSprites + i * 0x44
      if env.mem.read8(at + 0x3E) & 1 == 1 and env.mem.read16(at + 0x3C) == Coop.ICON_MARK then n = n + 1 end
    end
    return n
  end
  w.a:_handle({ t = "bz", k = "talk" })
  w.frames(40)
  assert(icons(w.envA) == 1, "the partner is busy: one icon, " .. icons(w.envA))
  w.frames(40)
  assert(icons(w.envA) == 1, "and it stays one")
  w.a:_handle({ t = "bz" })
  w.frames(40)
  assert(icons(w.envA) == 0, "the partner is free: the icon goes")
  w.a:_handle({ t = "bz", k = "talk" })
  w.frames(40)
  assert(icons(w.envA) == 1)
  w.a:set_shown(false)
  w.frames(40)
  assert(icons(w.envA) == 0, "no ghost drawn: no icon")
  w.a:set_shown(true)
  w.frames(60)
  assert(icons(w.envA) == 1, "the ghost is back, and the icon with it")
  w.a:_handle({ t = "bz" })
  w.a:_handle({ t = "ov", r = "busy" })
  w.frames(40)
  assert(icons(w.envA) == 0, "the own-view reason is not this icon: only the bubble kind is")
  -- partner bubbles: a battle has its own icon (the exclamation mark, arg 2), a kind that changes swaps it, a shared dialogue has none
  local function kind_of(env)
    for i = 1, 63 do
      local at = A.gSprites + i * 0x44
      if env.mem.read8(at + 0x3E) & 1 == 1 and env.mem.read16(at + 0x3C) == Coop.ICON_MARK then return env.mem.read16(at + 0x30) end
    end
  end
  w.a:_handle({ t = "bz", k = "battle" })
  w.frames(40)
  assert(icons(w.envA) == 1 and kind_of(w.envA) == 2, "a battle: one icon, the exclamation mark, " .. tostring(kind_of(w.envA)))
  w.a:_handle({ t = "bz", k = "busy" })
  w.frames(40)
  assert(icons(w.envA) == 1 and kind_of(w.envA) == 1, "a menu: the question mark replaces it")
  w.a.scene = { state = "shared" }
  w.frames(40)
  assert(icons(w.envA) == 0, "both in the same dialogue: no icon")
  w.a.scene = nil
  w.frames(40)
  assert(icons(w.envA) == 1, "the dialogue is over: the icon is back")
  w.a:_handle({ t = "bz", k = "nonsense" })
  w.frames(40)
  assert(icons(w.envA) == 0, "an unknown kind is no kind")
end

-- The Quest Log recap (FireRed/LeafGreen CONTINUE) copies recorded flags and vars into SaveBlock1 and reloads the
-- saved ones at its end. Nothing derived from them may reach the partner, and the partner's writes wait for the end of the recap.
local QL_ADDR = 0x0203ADFA -- FireRed's gQuestLogState (lua/data/bpre/symbols.lua); the fake memory has it as plain RAM
local function with_ql(fn)
  local was = A.gQuestLogState
  A.gQuestLogState = QL_ADDR
  local ok, err = pcall(fn)
  A.gQuestLogState = was
  assert(ok, err)
end

function T.quest_log_recap_sends_no_story()
  with_ql(function()
    local V = 0x92
    local w = ls_pair()
    F.set_var(w.envA, V, 5); F.set_var(w.envB, V, 5)
    w.frames(Coop.SYNC_EVERY + 1) -- both baselines taken
    local sent = {}
    local send = w.a.send
    w.a.send = function(self, msg)
      if msg.t == "flags" or msg.t == "state" or msg.t == "rd" then sent[#sent + 1] = msg.t end
      return send(self, msg)
    end
    w.envA.mem.write8(QL_ADDR, 2) -- QL_STATE_PLAYBACK: the recap writes what it recorded
    F.set_var(w.envA, V, 3); F.set_flag(w.envA, 0x70)
    w.a.state_due = true
    w.frames(Coop.SYNC_EVERY * 3)
    assert(#sent == 0, "a recap that writes vars sends nothing: " .. table.concat(sent, ","))
    assert(F.var(w.envB, V) == 5, "and B is untouched")
    w.envA.mem.write8(QL_ADDR, 3) -- PLAYBACK_LAST: the real values are back
    F.set_var(w.envA, V, 5); F.clear_flag(w.envA, 0x70)
    w.frames(Coop.SYNC_EVERY * 2)
    w.envA.mem.write8(QL_ADDR, 0)
    w.frames(Coop.SYNC_EVERY * 3)
    local only_state = true
    for _, t in ipairs(sent) do if t ~= "state" then only_state = false end end
    assert(only_state, "the scan after the recap sees no false change: " .. table.concat(sent, ","))
    F.set_var(w.envA, V, 6) -- a real change after the recap
    w.frames(Coop.SYNC_EVERY + 2)
    assert(F.var(w.envB, V) == 6, "a real change after the recap is sent: " .. F.var(w.envB, V))
  end)
end

function T.quest_log_recap_holds_the_partners_writes()
  with_ql(function()
    local V = 0x92
    local w = ls_pair()
    F.set_var(w.envA, V, 5); F.set_var(w.envB, V, 5)
    w.frames(Coop.SYNC_EVERY + 1)
    w.envA.mem.write8(QL_ADDR, 2)
    F.set_var(w.envB, V, 7) -- B's real progress arrives while A replays
    w.frames(Coop.SYNC_EVERY + 3)
    assert(F.var(w.envA, V) == 5 and #w.a.ql_held > 0, "A holds B's write during its recap")
    w.envA.mem.write8(QL_ADDR, 3)
    w.frames(Coop.SYNC_EVERY)
    assert(F.var(w.envA, V) == 5, "and still holds it in the last scene")
    w.envA.mem.write8(QL_ADDR, 0)
    w.frames(Coop.SYNC_EVERY)
    assert(F.var(w.envA, V) == 7 and #w.a.ql_held == 0, "applied once the recap is over: " .. F.var(w.envA, V))
  end)
end

--- A reset with the Quest Log recap: the partner's snapshot that arrives during the recap (it said hello again) is for the game
--- being loaded and waits for it, as its writes do
function T.a_snapshot_that_arrives_during_the_recap_waits_for_the_loaded_game()
  with_ql(function()
    local w = linked()
    local met = policy.named.FLAG_BADGE01_GET
    local send = w.b.send
    w.b.send = function(self, msg) if msg.t ~= "flags" then return send(self, msg) end end -- only the snapshot can bring it
    F.set_flag(w.envB, met)
    w.frames(30)
    assert(F.flag(w.envA, met) == 0, "A lacks it")
    w.envA.mem.write8(QL_ADDR, 2)
    reset(w.envA); w.frames(5)
    continue(w.envA); w.frames(30) -- the recap plays
    w.b.state_due = true; w.frames(30)
    assert(w.a.pending_state, "waiting in A")
    w.envA.mem.write8(QL_ADDR, 0); w.frames(90)
    assert(F.flag(w.envA, met) == 1, "A has it")
  end)
end

-- A loads the joint save while B still plays the game it is about to be sent back from: what B writes there is thrown away by B,
-- so it must not enter the save A has just loaded (B's own load would lack it, and no later message corrects A).
function T.the_story_of_a_game_sent_back_does_not_enter_the_loaded_one()
  for _, recap in ipairs({ false, true }) do
    with_ql(function()
      local w = linked(3)
      local V, FL = 0x92, 0x70
      for _, e in ipairs({ w.envA, w.envB }) do F.set_var(e, V, 5) end
      w.frames(Coop.SYNC_EVERY + 2)
      reset(w.envA); w.frames(5)
      if recap then w.envA.mem.write8(QL_ADDR, 2) end
      continue(w.envA)
      F.set_var(w.envB, V, 7); F.set_flag(w.envB, FL) -- the end of a battle, written before B learns of the load
      w.frames(70)
      if recap then
        reset(w.envB); F.set_var(w.envB, V, 5); F.clear_flag(w.envB, FL); w.frames(5); continue(w.envB)
        w.frames(90)
        w.envA.mem.write8(QL_ADDR, 0)
        w.frames(150)
      else
        assert(w.b.must_reload, "B is sent back")
        F.set_var(w.envB, V, 8); w.frames(Coop.SYNC_EVERY + 5) -- and after it: still the same game
        reset(w.envB); F.set_var(w.envB, V, 5); F.clear_flag(w.envB, FL); w.frames(5); continue(w.envB)
        w.frames(150)
      end
      local what = recap and " (recap)" or ""
      assert(F.var(w.envA, V) == 5, "B's lost var is not in A" .. what .. ": " .. F.var(w.envA, V))
      assert(F.flag(w.envA, FL) == 0, "nor its flag" .. what)
      F.set_var(w.envB, V, 6) -- a write of the game both are in now
      w.frames(Coop.SYNC_EVERY + 40)
      assert(F.var(w.envA, V) == 6, "what B writes from here on arrives" .. what)
    end)
  end
end

-- As its story, what the game sent back tells of its Pokédex ("dx") and its fallen ("cl") never happened: a species seen there
-- would stay seen in A's loaded game, and a fall there would bury A's linked Pokémon for good. What B tells once it has loaded counts.
function T.the_pokedex_and_the_fallen_of_a_game_sent_back_do_not_enter_the_loaded_one()
  local w = linked(3)
  w.a.pair.rules = { seen = "shared" }
  local seen = 0x02024000 + require("data.symbols").const.SB2_DEX_SEEN -- the fake game's SaveBlock2
  w.frames(Coop.SYNC_EVERY + 2)
  reset(w.envA); w.frames(5)
  continue(w.envA)
  w.envB.mem.write8(seen, 0x10) -- a species B sees before it learns of the load
  w.frames(70)
  assert(w.b.must_reload and w.a:_peer_goes_back(), "B is sent back")
  w.a:_handle({ t = "cl", ty = 1024 })
  assert(w.a.challenge.peer_t == nil, "B's lost game tells nothing of its fallen")
  reset(w.envB); w.envB.mem.write8(seen, 0); w.frames(5); continue(w.envB)
  w.frames(150)
  assert(w.envA.mem.read8(seen) == 0, "B's lost species is not in A: " .. w.envA.mem.read8(seen))
  w.a:_handle({ t = "cl", ty = 1024 })
  assert(w.a.challenge.peer_t == 1024, "what B's loaded game tells counts")
  w.envB.mem.write8(seen, 0x20) -- a species of the game both are in now
  w.frames(Coop.SYNC_EVERY * 3)
  assert(w.envA.mem.read8(seen) == 0x20, "arrives: " .. w.envA.mem.read8(seen))
end

-- With no joint save the partner keeps its game: a reset to an older save that lacks a species the partner told gets it again
function T.a_reset_gets_the_partners_pokedex_seen_again()
  local w = linked()
  w.a.pair.rules = { seen = "shared" }
  local seen = 0x02024000 + require("data.symbols").const.SB2_DEX_SEEN
  w.frames(Coop.SYNC_EVERY + 2)
  w.envB.mem.write8(seen, 0x10)
  w.frames(Coop.SYNC_EVERY * 3)
  assert(w.envA.mem.read8(seen) == 0x10, "A has B's species")
  reset(w.envA); w.frames(5)
  w.envA.mem.write8(seen, 0) -- the save A loads, from before it
  continue(w.envA); w.frames(90 + Coop.SYNC_EVERY * 3)
  assert(not w.b.must_reload and w.envA.mem.read8(seen) == 0x10, "B tells it again: " .. w.envA.mem.read8(seen))
end

-- The relay gives a seat back to its new connection (a dead Wi-Fi link) with peer_left and peer_joined at once, between two
-- extras ticks: the partner, out of the room meanwhile, forgot this game's wish, so the wish goes again or its data stays frozen
function T.a_partner_back_at_once_is_told_the_extras_wish_again()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  local m = w.envB.mem
  m.write8(A.gPlayerPartyCount, 1)
  m.write32(A.gPlayerParty, 11); m.write8(A.gPlayerParty + 19, 2); m.write16(A.gPlayerParty + 86, 30); m.write16(A.gPlayerParty + 88, 40)
  w.a:set_extras({ hp = true })
  w.frames(60)
  assert(w.a:x_view().peer.hp[1] == 30, "B's HP: " .. tostring(w.a:x_view().peer.hp[1]))
  w.a:_handle({ t = "peer_left" }); w.a:_handle({ t = "peer_joined" })
  w.b:_x_partner_reset() -- as B's own tick did while it was out of the room
  m.write16(A.gPlayerParty + 86, 7)
  w.frames(60)
  local hp = w.a:x_view().peer.hp
  assert(hp and hp[1] == 7, "B's HP now: " .. tostring(hp and hp[1]))
end

-- With no joint save the partner keeps its game: what it wrote while this one was loading arrives once the loaded game is in
function T.the_story_written_while_a_game_loads_arrives_after_it()
  local w = linked()
  local V = 0x92
  for _, e in ipairs({ w.envA, w.envB }) do F.set_var(e, V, 5) end
  w.frames(Coop.SYNC_EVERY + 2)
  reset(w.envA); w.frames(5)
  F.set_var(w.envB, V, 7); w.frames(Coop.SYNC_EVERY + 5)
  F.set_var(w.envA, V, 5) -- the save A loads, from before B's write
  continue(w.envA); w.frames(90)
  assert(not w.b.must_reload and F.var(w.envA, V) == 7, "B's write is in A's loaded game: " .. F.var(w.envA, V))
end

-- The recap's vars are an old scene's: the joint save number read there (0, from before the first joint save) went out in this game's
-- "hi", so the partner threw away deliveries that were good, the trades in doubt were forgotten and both could be told that their
-- saves do not match. The game is in, with its new life, once the real save is back.
function T.quest_log_recap_is_not_a_game_with_joint_save_0()
  with_ql(function()
    local w = ls_pair()
    for _, env in ipairs({ w.envA, w.envB }) do F.set_var(env, Coop.SAVE_VAR, 3); F.set_var(env, Coop.QIN_VAR, 9) end
    w.frames(10)
    assert(w.b.peer_n == 3, "B knows A's joint save: " .. tostring(w.b.peer_n))
    local life = w.a.life
    w.a.trade.doubts[77] = { n = 2 } -- a trade whose end is not known yet, from before joint save 3
    local his = {}
    local send = w.a.send
    w.a.send = function(self, msg)
      if msg.t == "hi" and msg.g then his[#his + 1] = msg end
      return send(self, msg)
    end
    w.envA.mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0) -- A reset and pressed CONTINUE: the recap plays
    F.game_boot(w.envA, 0, 9, 10, 10, 1, 0)
    w.envA.mem.write8(QL_ADDR, 2)
    F.set_var(w.envA, Coop.SAVE_VAR, 0); F.set_var(w.envA, Coop.QIN_VAR, 0)
    w.frames(200)
    assert(#his == 0 and w.a.life == life, "no new life while the recap plays")
    assert(not w.b.differ_told and not w.a.differ_told, "nobody is told that the saves differ")
    F.set_var(w.envA, Coop.SAVE_VAR, 3); F.set_var(w.envA, Coop.QIN_VAR, 9) -- its end loads the real save
    w.envA.mem.write8(QL_ADDR, 0)
    w.frames(20)
    assert(w.a.life ~= life and w.a.ingame, "the new life starts after it")
    assert(his[1] and his[1].n == 3 and his[1].q == 9 and his[1].f, "and its first hello says what the save says")
    assert(w.a.trade.doubts[77], "a trade in doubt from before the joint save is still remembered")
  end)
end

-- The recap's end reloads the save, so what was added to it meanwhile is gone: the partner's Pokédex "seen" waits for that end.
function T.quest_log_recap_keeps_the_partners_pokedex_seen()
  with_ql(function()
    local w = ls_pair()
    w.a.pair.rules = { seen = "shared" }
    local a = 0x02024000 + require("data.symbols").const.SB2_DEX_SEEN -- the fake game's SaveBlock2
    w.frames(Coop.SYNC_EVERY + 2)
    w.envA.mem.write8(QL_ADDR, 2)
    w.envB.mem.write8(a, 0x10) -- B sees a species while A replays
    w.frames(Coop.SYNC_EVERY * 3)
    w.envA.mem.write8(a, 0) -- the recap's end loads the saved game again
    w.envA.mem.write8(QL_ADDR, 0)
    w.frames(Coop.SYNC_EVERY * 2)
    assert(w.envA.mem.read8(a) == 0x10, "A has B's species after its recap: " .. w.envA.mem.read8(a))
  end)
end

-- A cheat of the portal's settings marks the save: applied during the recap, the mark went with the reload and was never made again.
function T.quest_log_recap_holds_the_portals_settings()
  with_ql(function()
    local cheats = require("lib.cheats")
    local w = ls_pair()
    w.envA.mem.write8(QL_ADDR, 2)
    w.a.options = { cheats = { rare_candies = true } }
    w.frames(30)
    assert(w.a.options_applied == nil and not cheats.on(w.a.save), "nothing is written into a save the recap will reload")
    w.envA.mem.write8(QL_ADDR, 0)
    w.frames(30)
    assert(w.a.options_applied and cheats.on(w.a.save), "applied to the real save")
  end)
end

-- The recap shows older flags: a first look at them made the real save's champion flag look like a champion beaten just now.
function T.quest_log_recap_is_no_achievement_baseline()
  with_ql(function()
    local achieve = require("lib.achieve")
    local CLEAR = require("data.flags").named.FLAG_SYS_GAME_CLEAR
    local w = ls_pair()
    w.envA.mem.write8(QL_ADDR, 2) -- an old scene, from before the champion
    w.a:set_extras({ ac = true })
    w.frames(achieve.EVERY * 4)
    F.set_flag(w.envA, CLEAR) -- the real save, long since cleared
    w.envA.mem.write8(QL_ADDR, 0)
    w.frames(Coop.AC_GRACE + achieve.EVERY * 4)
    assert(w.a.x.ach and not w.a.x.ach_err, tostring(w.a.x.ach_err))
    assert(not w.a.x.ach.fired.coop_champion_pair, "no champion beaten together just now")
  end)
end

-- The recap walks the player through old places: the partner is not sent after them.
function T.quest_log_recap_sends_no_position()
  with_ql(function()
    local w = ls_pair()
    w.frames(30)
    assert(w.b.remote and w.b.remote.x == 10, "B sees A")
    w.envA.mem.write8(QL_ADDR, 2)
    F.place_player(w.envA, 0, 9, 15, 15, 1)
    w.frames(60)
    w.a:_hello() -- the partner joins while the recap plays
    w.frames(5)
    assert(w.b.remote.x == 10 and w.b.remote.y == 10, "B's picture of A stays: " .. w.b.remote.x .. "," .. w.b.remote.y)
    F.place_player(w.envA, 0, 9, 12, 11, 1) -- the real save
    w.envA.mem.write8(QL_ADDR, 0)
    w.frames(30)
    assert(w.b.remote.x == 12 and w.b.remote.y == 11, "and then A is where the save says")
  end)
end

function T.emerald_has_no_quest_log()
  local w = ls_pair()
  assert(A.gQuestLogState == nil and not w.a:_ql_replaying())
end

-- The guest that played alone on its own relay goes into its host's room live: the same client and emulator, nothing reloaded.
function T.switch_moves_a_running_game_into_the_hosts_room()
  local hostr, own = F.relay(), F.relay()
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, 0, 9, 10, 10, 1, 0)
  F.game_boot(envB, 0, 9, 12, 10, 1, 1)
  envA.socket, envB.socket = hostr.socket, own.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  local idle = { poll = function() end }
  local function frames(n)
    for _ = 1, n do
      hostr.pump(a.sock or idle, b.sock or idle)
      own.pump(b.sock or idle)
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(a:host("127.0.0.1")); assert(b:host("127.0.0.1"))
  frames(3)
  assert(b.in_room and b.is_host and not b.partner_present, "alone in its own room")
  local was_frames, boot = b.frame, envB.mem.read8(mailbox.BASE or 0)
  envB.socket = hostr.socket -- the portal reaches the host's relay at another address: the same fake, a different one
  assert(b:switch(a.room, "127.0.0.1", 1))
  frames(4)
  assert(b.in_room and not b.is_host and b.room == a.room, "in the host's room as its guest")
  assert(a.partner_present and b.partner_present, "both see each other")
  assert(b.frame > was_frames and loader.installed(envB) and boot == envB.mem.read8(mailbox.BASE or 0), "the same running game")
  assert(b.link and b.link.room == a.room, "a drop goes back to the host's room")
  assert(not b.quiet_room, "no more an alone room")
end

-- The milestone the portal reads: the starter is chosen and a battle ended after it; sticky; a battle on holds `bt`.
function T.alone_milestone_is_starter_then_one_battle()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  local c = w.b
  c:_ms_tick(false, true)
  c:_ms_tick(false, false)
  assert(not c:alone_view().ms, "a battle before the starter (the first wild one) does not count")
  c:_ms_tick(true, false)
  assert(not c:alone_view().ms and not c:alone_view().bt, "the starter alone is not it")
  c:_ms_tick(true, true)
  assert(c:alone_view().bt and not c:alone_view().ms, "the battle is on")
  c:_ms_tick(true, false)
  assert(c:alone_view().ms and not c:alone_view().bt, "the battle ended: reached")
  c:_ms_tick(true, true); c:_ms_tick(true, false)
  assert(c:alone_view().ms, "sticky")
end

-- A reset in the middle of a battle ends it for the portal: with `bt` left on, it offered no way into the partner's room from the title,
-- nor in a whole new game until its starter.
function T.a_reset_in_a_battle_leaves_no_battle_on()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 12, 10, 1, 1 })
  local c = w.b
  c._run_tick = function() end -- the battle is set by hand
  c:_ms_tick(true, true)
  assert(c:alone_view().bt, "the battle is on")
  c.env.mem.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0) -- the title: the game's memory is wiped
  local rev = c.rules_rev
  c:_link_frame()
  assert(not c:alone_view().bt and c.rules_rev > rev, "no battle on in the title, and the status line says it")
  c:_ms_tick(true, true)
  c:_ms_tick(false, false)
  assert(not c:alone_view().bt, "nor before the starter of a new game")
end

-- A request with a tile missing its y (another version, a broken message) is no scene of ours, never a Lua error.
function T.a_scene_request_without_a_y_is_not_an_error()
  local w = ls_pair()
  w.b.ls_out = { s = 1, p = 0, g = 0, m = 9, lt = 0, x = 5, y = 5 }
  w.b:_on_ls_request({ t = "zq", s = 1, p = P, g = 0, m = 9, lt = 0, x = 5 })
  assert(w.b.ls_in == nil or w.b.ls_in.go == false, "not the same scene")
end

-- The script of a request is one this map starts (a trigger, a person, a sign, an ON_FRAME entry): a partner that names any other
-- address of the ROM gets a no, and nothing runs here.
function T.a_scene_request_runs_only_a_script_of_this_map()
  local HEADER, LIST, EVENTS, SCRIPTS, ELSEWHERE = 0x08F20000, 0x08F20100, 0x08F20200, 0x08F20300, 0x081E9999
  for _, c in ipairs({ { ELSEWHERE, false }, { P, true }, { 0x081E8201, true }, { 0x081E8202, true }, { 0x081E8203, true } }) do
    local w = ls_pair()
    local m = w.envB.mem
    m.write32(require("lib.invite").MAP_GROUPS, LIST); m.write32(LIST + 9 * 4, HEADER)
    m.write32(HEADER + 4, EVENTS); m.write32(HEADER + 8, SCRIPTS)
    m.write8(EVENTS, 1); m.write32(EVENTS + 4, EVENTS + 0x20); m.write32(EVENTS + 0x20 + 0x10, 0x081E8201)
    m.write8(EVENTS + 2, 1); m.write32(EVENTS + 12, EVENTS + 0x40); m.write32(EVENTS + 0x40 + 12, P)
    m.write8(EVENTS + 3, 1); m.write32(EVENTS + 16, EVENTS + 0x60); m.write32(EVENTS + 0x60 + 8, 0x081E8202)
    m.write8(SCRIPTS, 2)
    for k = 0, 3 do m.write8(SCRIPTS + 1 + k, ((SCRIPTS + 0x40) >> (8 * k)) & 0xFF) end
    m.write16(SCRIPTS + 0x40, 0x4050); m.write32(SCRIPTS + 0x44, 0x081E8203)
    local said
    local send = w.b.send
    w.b.send = function(self, msg) if msg.t == "zn" or msg.t == "zr" then said = msg.t end; return send(self, msg) end
    w.a:send({ t = "zq", s = 1, p = c[1], g = 0, m = 9, lt = 0, f = 0, x = 10, y = 10, d = 1 })
    w.frames(6)
    w.a:send({ t = "zg", s = 1 })
    w.frames(6)
    assert(said == (c[2] and "zr" or "zn"), string.format("0x%08X: %s", c[1], tostring(said)))
    assert((w.envB.scenes or 0) == (c[2] and 1 or 0), string.format("0x%08X: %d scenes", c[1], w.envB.scenes or 0))
  end
end

-- The cable car: whoever talks to its attendant rides, and the walk out waits on that player's own var. An older build still asks for both.
function T.the_cable_car_takes_whoever_asks()
  local loader, policy = require("lib.loader"), require("lib.flagpolicy")
  local HEADER, LIST, SCRIPTS, WALK = 0x08F20000, 0x08F20100, 0x08F20300, 0x081E8203
  assert(not policy.base_var(0xA3) and policy.own_var(0x40A3), "the travel state is each player's own")
  assert(not loader.is_switch_flag(0), "a ride has no flag")
  for _, p in ipairs({ 0x0822AB17, 0x0822AC4B, WALK }) do
    assert(p == WALK or loader.is_service(p), "never held")
    local w = ls_pair()
    local m = w.envB.mem
    m.write32(require("lib.invite").MAP_GROUPS, LIST); m.write32(LIST + 9 * 4, HEADER)
    m.write32(HEADER + 8, SCRIPTS); m.write8(SCRIPTS, 2)
    for k = 0, 3 do m.write8(SCRIPTS + 1 + k, ((SCRIPTS + 0x40) >> (8 * k)) & 0xFF) end
    m.write16(SCRIPTS + 0x40, 0x40A3); m.write16(SCRIPTS + 0x42, 1); m.write32(SCRIPTS + 0x44, WALK)
    local said
    local send = w.b.send
    w.b.send = function(self, msg) if msg.t == "zn" or msg.t == "zr" then said = msg.t end; return send(self, msg) end
    w.a:send({ t = "zq", s = 1, p = p, g = 0, m = 9, lt = 0, f = 0, x = 10, y = 10, d = 1 })
    w.frames(6)
    w.a:send({ t = "zg", s = 1 })
    w.frames(6)
    assert(said == "zr" and (w.envB.scenes or 0) == 0, string.format("0x%08X: %s, %d scenes", p, tostring(said), w.envB.scenes or 0))
  end
end

-- A boat with the sea between the two (Mr. Briney's, the S.S. Tidal): it takes whoever asks, alone and unasked, when its script changes
-- nothing but the boat's own state. With the story in it, or in a script of no boat, it waits; on one shore both are asked as ever.
function T.a_boat_takes_whoever_asks_with_the_sea_between()
  local BOAT, HIDE = { 0x16, 0x8E, 0x40, 0x01, 0x00 }, { 0x2A, 0xE4, 0x02 } -- setvar 0x408E 1; clearflag 0x2E4
  local STORY, SHIP = { 0x29, 0x93, 0x00 }, { 0x21, 0xB4, 0x40, 0x04, 0x00 } -- setflag 0x93; compare 0x40B4 4
  local HOME, DEWFORD, ABOARD = { 0, 9 }, { 0, 11 }, { 25, 41 }
  for name, c in pairs({ sails = { HOME, DEWFORD, "alone", BOAT, HIDE }, back = { DEWFORD, HOME, "alone", BOAT, HIDE },
    first = { HOME, DEWFORD, "held", BOAT, STORY }, together = { HOME, HOME, "asked", BOAT, HIDE }, other = { HOME, DEWFORD, "held", { 0x69 } },
    lands = { ABOARD, HOME, "alone", SHIP }, both_aboard = { ABOARD, ABOARD, "asked", SHIP } }) do
    local w = setup({ c[1][1], c[1][2], 10, 10, 1, 0 }, { c[2][1], c[2][2], 10, 10, 1, 1 })
    w.connect(); w.frames(5)
    for _, env in ipairs({ w.envA, w.envB }) do env.mem.write8(A.sGlobalScriptContextStatus, 2); env.mem.write8(A.sLockFieldControls, 0) end
    w.frames(2)
    local at, asked, sent, send, box = P, 0, {}, w.a.send, w.a.box.send
    for k = 4, #c do for _, b in ipairs(c[k]) do w.envA.mem.write8(at, b); at = at + 1 end end
    w.envA.mem.write8(at, 0x02)
    w.a.send = function(self, msg) if msg.t == "zq" then asked = asked + 1 end return send(self, msg) end
    w.a.box.send = function(b, x) if x.cmd == mailbox.CMD.SCENE then sent[#sent + 1] = x end return box(b, x) end
    F.field_start(w.envA, P); w.frames(8)
    local told = name .. ": " .. asked .. " asked, " .. #sent .. " started"
    if c[3] == "alone" then
      assert(asked == 0 and #sent == 1 and sent[1].go == P and sent[1].side == "alone", told)
      assert(not w.a.ls_out and not w.a.scene and (w.envB.scenes or 0) == 0, name .. ": no scene of the two")
    elseif c[3] == "held" then assert(asked == 0 and #sent == 0 and (w.envA.scenes or 0) == 0, told)
    else assert(asked == 1 and not (sent[1] and sent[1].side == "alone"), told) end
  end
end

--- A boat that has become a ride (the FireRed pier once the S.S. Anne has left): its pier scene takes whoever asks, alone, with the
--- partner beside them or far. Until the var says so it is the scene of the two it was.
function T.a_boat_that_now_only_sails_takes_whoever_asks()
  local OPEN = 0x4050
  local NEAR, FAR = { 0, 9 }, { 0, 11 }
  for name, c in pairs({ shut_together = { NEAR, 2, "asked" }, shut_far = { FAR, 2, "held" },
    open_together = { NEAR, 3, "alone" }, open_far = { FAR, 3, "alone" } }) do
    local w = setup({ NEAR[1], NEAR[2], 10, 10, 1, 0 }, { c[1][1], c[1][2], 10, 10, 1, 1 })
    w.connect(); w.frames(5)
    for _, env in ipairs({ w.envA, w.envB }) do env.mem.write8(A.sGlobalScriptContextStatus, 2); env.mem.write8(A.sLockFieldControls, 0) end
    w.frames(2)
    local ferries, scenes = policy.ferries, loader.boat_scenes
    policy.ferries, loader.boat_scenes = { { own = {}, shore = {}, open = { [OPEN] = 3 } } }, { [P] = true }
    w.a.save:write_var(OPEN - policy.VARS_START, c[2])
    local asked, sent, send, box = 0, {}, w.a.send, w.a.box.send
    w.a.send = function(self, msg) if msg.t == "zq" then asked = asked + 1 end return send(self, msg) end
    w.a.box.send = function(b, x) if x.cmd == mailbox.CMD.SCENE then sent[#sent + 1] = x end return box(b, x) end
    F.field_start(w.envA, P); w.frames(8)
    policy.ferries, loader.boat_scenes = ferries, scenes
    local told = name .. ": " .. asked .. " asked, " .. #sent .. " started"
    if c[3] == "alone" then
      assert(asked == 0 and #sent == 1 and sent[1].go == P and sent[1].side == "alone", told)
      assert(not w.a.ls_out and not w.a.scene and (w.envB.scenes or 0) == 0, name .. ": no scene of the two")
    elseif c[3] == "held" then assert(asked == 0 and #sent == 0 and (w.envA.scenes or 0) == 0, told)
    else assert(asked == 1 and not (sent[1] and sent[1].side == "alone"), told) end
  end
end

--- FireRed's family: the Vermilion harbour sailor is a service (each player's own, never held), and the pier's two ticket tiles are
--- the boat's scene, shared until the S.S. Anne has left. Read from each game's table by the row's label, where it has one.
function T.the_vermilion_harbour_is_no_scene_of_the_two()
  local here, seen = debug.getinfo(1, "S").source:match("^@(.*)/test/[^/]*$") or "lua", 0
  for _, id in ipairs({ "bpre", "bpre1", "bpge", "bpge1", "bprs", "bprf", "bprd", "bpri", "bpgs", "bpgf", "bpgd", "bpgi", "rr41" }) do
    local f = io.open(here .. "/data/" .. id .. "/onetime.lua")
    if f then
      for kind, name in f:read("a"):gmatch("0x%x+, (%d) }, %-%- VermilionCity_EventScript_(%w+)") do
        local want = ({ FerrySailor = "0", CheckTicketLeft = "4", CheckTicketRight = "4" })[name]
        if want then
          seen = seen + 1
          assert(kind == want, id .. " " .. name .. ": kind " .. kind .. ", not " .. want)
        end
      end
      f:close()
    end
  end
  assert(seen == 0 or seen >= 13 * 3, "rows seen: " .. seen)
end

-- A scene is done for the partner when the flag that ends it is set, not the one its first talk sets: Steven in Mossdeep's Space
-- Center (first talk 0xCD, won 0x75), Mr. Briney's house, which nothing ends (0x93: his introduction), and the berry master's wife, who
-- gives another berry on another day (0xF8: the first of her five).
function T.a_scene_that_goes_on_after_its_first_talk_is_not_done()
  local STEVEN, BRINEY, WIFE = 0x08223F7A, 0x08229D67, 0x0826F8C0
  for _, c in ipairs({ { STEVEN, 0xCD, "zr" }, { STEVEN, 0x75, "zn" }, { BRINEY, 0x93, "zr" }, { WIFE, 0xF8, "zr" } }) do
    local w = ls_pair()
    local said, why
    local send = w.b.send
    w.b._ls_known = function() return true end
    w.b.save.flag = function(_, f) return f == c[2] and 1 or 0 end
    w.b.send = function(self, msg) if msg.t == "zn" or msg.t == "zr" then said, why = msg.t, msg.why end; return send(self, msg) end
    w.a:send({ t = "zq", s = 1, p = c[1], g = 0, m = 9, lt = 0, f = 0, x = 10, y = 10, d = 1 })
    w.frames(6)
    assert(said == c[3], string.format("0x%08X with 0x%X set: %s (%s)", c[1], c[2], tostring(said), tostring(why)))
    assert(said == "zr" or why == "already done here", tostring(why))
  end
end

-- A modified game trips the self-test while it waits for the partner: the controls are the player's again, not held for ever.
function T.a_selftest_failing_during_a_wait_lets_the_controls_go()
  local romselect, loader, mailbox = require("lib.romselect"), require("lib.loader"), require("lib.mailbox")
  romselect.modified = true
  local w = ls_pair()
  w.frames(400)
  w.envB.mem.write8(A.sLockFieldControls, 1); w.envB.mem.write8(A.sGlobalScriptContextStatus, 0)
  F.field_start(w.envA, P); w.frames(3)
  local held = w.a.ls_out ~= nil and w.envA.mem.read8(A.sLockFieldControls) == 1
  w.envA.mem.write32(mailbox.ADDR + mailbox.OFF.TABLE_COUNT, 3)
  w.frames(200)
  local failed, lock = w.a.test.failed, w.envA.mem.read8(A.sLockFieldControls)
  romselect.modified, loader.blocked = false, nil
  assert(held and failed, "A was waiting, then the test failed")
  assert(lock == 0, "the controls are let go")
end

-- FireRed and LeafGreen: L or R opens a help screen that stops every callback of the game, ours too, while memory still says "free on
-- the map" (found by the random presses scenario). The game's own byte tells it from a game that has really stopped.
local HELP = 0x0203F177
local function with_help_screen(body)
  local was_ql, was_help = A.gQuestLogState, A.sInHelpSystem
  A.gQuestLogState, A.sInHelpSystem = 0x0203ADFA, HELP
  local ok, err = pcall(function()
    local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
    w.connect()
    w.frames(40)
    w.envB.mem.write8(A.sGlobalScriptContextStatus, 2) -- no script running
    assert(w.b:_free_for_pair(), "B walks about: free")
    body(w, {
      told = function(key)
        local n = 0
        for _, m in ipairs(w.envB.notices) do if m == strings.get(key) then n = n + 1 end end
        return n
      end,
      stop = function(n) for _ = 1, n do w.a:on_frame(); F.stub_frame(w.envA); w.b:on_frame() end end, -- B's game runs no code
      help = function(open) w.envB.mem.write8(HELP, open and 1 or 0) end,
    })
  end)
  A.gQuestLogState, A.sInHelpSystem = was_ql, was_help
  assert(ok, err)
end

function T.the_games_help_screen_pauses_co_op()
  -- the player is told what it is, and counts as busy for the partner
  with_help_screen(function(w, b)
    b.help(true)
    b.stop(30)
    assert(loader.installed(w.envB) and w.b.save:overworld(), "memory still says it is on the map with the patch in")
    assert(not w.b:_free_for_pair(), "B reads the help: not free")
    b.stop(200)
    assert(b.told("note.help_open") == 1, "told what it is: " .. b.told("note.help_open"))
    assert(b.told("note.patch_stalled") == 0, "not told that co-op stopped responding")
    b.help(false)
    b.stop(2) -- the game needs a moment to go on
    assert(b.told("note.patch_stalled") == 0, "closing a help read for long is no stall")
    w.frames(3)
    assert(w.b:_free_for_pair(), "the help is closed: free again")
    b.help(true)
    b.stop(300)
    assert(b.told("note.help_open") == 1, "once per game session")
    assert(b.told("note.patch_stalled") == 0, "a second look at the help is no stall either")
  end)
end

function T.a_game_that_really_stops_still_warns_where_there_is_a_help_screen()
  with_help_screen(function(w, b)
    b.stop(300) -- the native save writes the cartridge for some 270 frames, and nothing of the game's code runs meanwhile
    assert(b.told("note.patch_stalled") == 0, "a save is no stall")
    w.frames(3)
    b.stop(730)
    assert(b.told("note.patch_stalled") == 1, "the help is closed and the game runs nothing: " .. b.told("note.patch_stalled"))
    assert(b.told("note.help_open") == 0, "no help screen is named")
    b.stop(300)
    assert(b.told("note.patch_stalled") == 1, "said once per stop")
    w.frames(3)
    b.help(true)
    b.stop(400)
    assert(b.told("note.patch_stalled") == 1 and b.told("note.help_open") == 1, "then the help screen, named as such")
    b.help(false)
    b.stop(730) -- closed, and the game never goes on
    assert(b.told("note.patch_stalled") == 2, "a game that stays stopped after its help closes warns: " .. b.told("note.patch_stalled"))
  end)
end

-- A command sent just before the help opened stays unanswered for as long as the help is read: the notice must not wait for it
function T.the_help_screen_is_named_with_a_command_still_unanswered()
  with_help_screen(function(w, b)
    F.place_player(w.envA, 0, 9, 13, 10, 3) -- the partner steps: a frame of B's sends a command for the ghost
    local n = 0
    repeat
      w.relay.pump(w.a.sock, w.b.sock)
      b.stop(1) -- B's game does not run it: the help opens in that very frame
      n = n + 1
    until w.b.pending or n > 60
    assert(w.b.pending, "a command is on its way to B's game")
    b.help(true)
    b.stop(300)
    assert(b.told("note.help_open") == 1, "told what it is: " .. b.told("note.help_open"))
    assert(not w.b:_free_for_pair(), "B reads the help: not free")
  end)
end

-- ---- the step barrier across scenes and lost messages -----------------------------------------------------------------

local function step_stand() return mailbox.ADDR + mailbox.OFF.UI_SCRIPT end
-- This game's script opens the wall clock (a per-player step)
local function open_clock(w, env)
  local N = require("lib.names")
  env.mem.write32(A.sGlobalScriptContext + 8, 0x08F16004); env.mem.write8(A.sGlobalScriptContextStatus, 0)
  env.mem.write32(A.gMain + 4, N("CB2_StartWallClock"))
  w.frames(1)
end
-- ...and closes it: back on the field, parked on the stand-in
local function close_clock(env)
  env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  env.mem.write32(A.sGlobalScriptContext + 8, step_stand() + 1); env.mem.write8(A.sGlobalScriptContextStatus, 1)
end
local function went_on(env) return env.mem.read8(A.sGlobalScriptContextStatus) == 0 end

local function stepping_pair()
  local w = ls_pair()
  F.field_start(w.envA, P); w.frames(7)
  assert(w.a.scene and w.b.scene and w.b.scene.state == "shared")
  return w
end

function T.a_later_scene_with_the_same_number_still_waits_for_the_partner()
  local w = stepping_pair()
  for _, env in ipairs({ w.envA, w.envB }) do open_clock(w, env) end
  close_clock(w.envA); close_clock(w.envB); w.frames(5)
  assert(went_on(w.envA) and went_on(w.envB))
  w.idle(w.envA); w.idle(w.envB); w.frames(5)
  assert(not w.a.scene and not w.b.scene, "the first scene is over")
  local Q = 0x081E81ED -- another story script, asked by B: B's own counter starts at 1 too
  F.field_start(w.envB, Q); w.frames(10)
  assert(w.a.scene and w.b.scene and w.a.scene.sid == 1, "the same number again")
  open_clock(w, w.envA); close_clock(w.envA); w.frames(5)
  assert(not went_on(w.envA) and w.a.scene.step, "A waits for B's clock of THIS scene")
end

function T.a_lost_step_message_does_not_leave_the_partner_waiting()
  local w = stepping_pair()
  local send, lost = w.a.send, false
  w.a.send = function(self, m) if m.t == "zu" and not lost then lost = true; return true end return send(self, m) end
  open_clock(w, w.envA); open_clock(w, w.envB)
  close_clock(w.envA); w.frames(3)
  close_clock(w.envB); w.frames(5)
  assert(lost and went_on(w.envA), "A had B's and went on")
  w.frames(2500)
  assert(went_on(w.envB), "B goes on too")
end

function T.a_step_parked_while_the_partner_is_silent_is_told_later()
  local w = stepping_pair()
  open_clock(w, w.envA); open_clock(w, w.envB)
  local ok = w.a._partner_ok
  w.a._partner_ok = function() return false end -- B's messages stopped for a moment
  close_clock(w.envA); w.frames(30)
  w.a._partner_ok = ok; w.frames(30)
  close_clock(w.envB); w.frames(30)
  assert(went_on(w.envA) and went_on(w.envB), "both go on")
end

function T.an_old_absence_does_not_cut_the_next_wait_short()
  local w = stepping_pair()
  open_clock(w, w.envA)
  w.a.step_lost = w.a.frame - 10000 -- left over from a wait that ended long ago
  open_clock(w, w.envB)
  w.a.scene.step = nil; open_clock(w, w.envA) -- a new step
  w.a._partner_ok = function() return false end
  close_clock(w.envA); w.frames(30)
  assert(not went_on(w.envA), "the grace counts from now")
end

-- A "pc" that names no battle (another version's, or a damaged one) cancels nothing: a trade under way goes on.
function T.a_pair_cancel_without_a_battle_number_is_ignored()
  local w = ls_pair()
  w.a.trade.s = { sid = 5, role = 1, inbox = {}, lost = false }
  w.a:_handle({ t = "pc" })
  assert(not w.a.trade.s.lost, "the trade is not lost")
end

-- A scene's tile far beyond any map: no walk and no fade there (two such distances add up past the largest integer).
function T.a_scene_tile_beyond_any_map_is_not_walked_to()
  local w = ls_pair()
  debug.sethook(function() error("still counting steps after millions of instructions") end, "", 5000000)
  local ok, move = pcall(w.a._ls_move, w.a, { x = 10, y = 10, dir = 1, group = 0, map = 9 },
    { x = 5000000000000000000, y = 5000000000000000000, d = 1 })
  debug.sethook()
  assert(ok, move)
  assert(move == nil, "too far: nothing to run")
end

-- A reset without saving while this game's story request waits: the script of the game that was left never runs in the loaded one
function T.a_reset_drops_the_lost_games_story_request()
  local w = ls_pair()
  w.a.pair.rules = { story_follow = "ask" }; w.frames(3)
  F.field_start(w.envA, P); w.frames(10)
  assert(w.a.ls_out and w.b.view.invite, "asked")
  assert(w.b:invite_answer(true)) -- the partner says Go and the player resets at that moment
  reset(w.envA); w.frames(5)
  w.idle(w.envA); continue(w.envA); w.frames(90)
  assert(w.envA.scenes == nil, "the lost game's script started in the loaded one")
end

-- The partner's story already ready to start here: a reset drops it, and the "go" that was on its way starts nothing
function T.a_reset_drops_the_partners_scene_under_way()
  local w = ls_pair()
  F.field_start(w.envB, P)
  for _ = 1, 30 do
    if w.a.ls_in and w.a.ls_in.state == "ready" then break end
    w.frames(1)
  end
  assert(w.a.ls_in and w.a.ls_in.state == "ready", "this game is ready")
  reset(w.envA); w.frames(5)
  w.idle(w.envA); continue(w.envA); w.frames(90)
  assert(w.envA.scenes == nil, "the partner's script started in the loaded game")
end

-- The partner's park at a field step, told to the lost game, does not release the same step in the loaded one
function T.a_reset_forgets_the_partners_park()
  local w = linked()
  w.a:_handle({ t = "zu", s = 5, n = 1 })
  assert(w.a:_step_released(5, 1), "the partner is there")
  reset(w.envA); w.frames(5)
  continue(w.envA); w.frames(30)
  assert(not w.a:_step_released(5, 1), "still released after the load")
end

-- The stubs' block counter restarts with the mailbox: no "together" notice for a block of the game that was left
function T.a_reset_gives_no_notice_for_an_old_block()
  local w = linked()
  w.envA.mem.write32(mailbox.ADDR + mailbox.OFF.BLOCKED_COUNT, 1)
  w.envA.mem.write8(mailbox.ADDR + mailbox.OFF.BLOCKED_KIND, 2)
  w.frames(700)
  local n = #w.envA.notices
  reset(w.envA); w.frames(5)
  continue(w.envA); w.frames(30)
  for i = n + 1, #w.envA.notices do
    local text = tostring(w.envA.notices[i].text or w.envA.notices[i])
    assert(not text:find("Together mode"), "notice after the load: " .. text)
  end
end

-- A crossing the partner asked the lost game to follow does not warp the loaded one
function T.a_reset_drops_the_lost_games_crossing()
  local w = linked()
  w.envA.mem.write8(A.sLockFieldControls, 1) -- busy: the crossing waits
  w.a:_handle({ t = "sf", g0 = 0, m0 = 9, g = 1, m = 2, w = 0, x = 3, y = 3, lh = true,
    dw = { 0, 0, 0, 0, 0, 0, 0, 0 }, ew = { 0, 0, 0, 0, 0, 0, 0, 0 } })
  w.frames(10)
  assert(w.envA.scenes == nil, "it waits")
  reset(w.envA); w.frames(5)
  continue(w.envA); w.frames(60)
  assert(w.envA.scenes == nil, "the loaded game was warped")
end

-- The partner's game is left in the very frame this game was too busy for its crossing: the retry does not bring it back
function T.a_crossing_refused_as_busy_is_not_retried_once_the_partner_reset()
  local w = linked()
  local env, m = w.envA, w.envA.mem
  env.tr_auto = true -- the pause box of an absent partner
  w.a:_handle({ t = "sf", g0 = 0, m0 = 9, g = 1, m = 2, w = 0, x = 3, y = 3,
    dw = { 0, 0, 0, 0, 0, 0, 0, 0 }, ew = { 0, 0, 0, 0, 0, 0, 0, 0 } })
  w.a:on_frame()
  assert(w.a.pending and w.a.pending.follow, "the crossing is with the game")
  reset(w.envB); w.b:on_frame() -- the partner is at the title
  m.write8(A.sGlobalScriptContextStatus, 0) -- this game is busy for an instant
  F.stub_frame(env)
  m.write8(A.sGlobalScriptContextStatus, 2)
  w.frames(30)
  continue(w.envB); w.frames(300)
  assert(w.a.synced, "together again")
  assert(env.scenes == nil, "this game was warped after a partner who had reset")
end

-- FireRed's CONTINUE plays its recap before the loaded game's life begins: the lost game's script does not start inside it either
function T.a_reset_drops_the_story_request_before_the_recap()
  local w = ls_pair()
  w.a.pair.rules = { story_follow = "ask" }; w.frames(3)
  F.field_start(w.envA, P); w.frames(10)
  assert(w.a.ls_out, "asked")
  local was = A.gQuestLogState
  A.gQuestLogState = QL_ADDR
  local ok, why = pcall(function()
    assert(w.b:invite_answer(true))
    reset(w.envA); w.frames(5)
    w.envA.mem.write8(QL_ADDR, 2) -- QL_STATE_PLAYBACK
    w.idle(w.envA); continue(w.envA); w.frames(60)
    assert(w.a.life_due, "the recap is still playing")
    assert(w.envA.scenes == nil, "the lost game's script started in the recap")
    w.envA.mem.write8(QL_ADDR, 0)
    w.frames(60)
    assert(w.envA.scenes == nil, "the lost game's script started after the recap")
  end)
  A.gQuestLogState = was
  assert(ok, why)
end

-- The loaded game standing on another map is not a Fly of this player's: with the leash on the partner is not warped to it, and an
-- invitation of the lost game is not left on the partner's screen
function T.a_reset_onto_another_map_does_not_pull_the_partner()
  local w = linked()
  w.a.pair.rules, w.b.pair.rules = { leash_tiles = 6 }, { leash_tiles = 6 }
  w.a.pair.host_rules, w.b.pair.host_rules = { leash_tiles = 6 }, { leash_tiles = 6 }
  F.place_player(w.envA, 0, 9, 10, 10, 1); F.place_player(w.envB, 0, 9, 11, 10, 1)
  w.frames(60)
  assert(w.a.at_map and w.a:_rules().leash_tiles == 6, "the leash is on")
  w.b.invite_in = { s = 77 }
  w.a.invite_out = { s = 77, at = { group = 0, map = 9, x = 10, y = 10 } }
  reset(w.envA); w.frames(5)
  F.place_player(w.envA, 1, 2, 3, 3, 1) -- saved in a house
  local sent = {}
  local send = w.a.send
  w.a.send = function(c, m) if m.t == "sf" then sent[#sent + 1] = m end; return send(c, m) end
  continue(w.envA); w.frames(60)
  assert(w.a.at_map.g == 1 and w.a.at_map.m == 2, "in the loaded game")
  assert(#sent == 0, "the partner was told to follow the load: " .. tostring(sent[1] and sent[1].m))
  assert(w.a.wait == nil and w.a.invite_out == nil and w.b.invite_in == nil, "nothing of the lost game waits")
end

-- What was asked for in the game that is lost (a heal from the app while a menu was up) is not done in the save loaded next
function T.a_reset_drops_the_queued_orders()
  local w = linked()
  w.frames(30)
  assert(w.a:set_rule("conv_heal", true))
  w.envA.mem.write8(A.sLockFieldControls, 1) -- the game is busy: the order waits
  assert(w.a:heal_party())
  w.frames(10)
  assert(not w.envA.heals, "waiting")
  reset(w.envA); w.frames(10)
  continue(w.envA); w.frames(90)
  assert(loader.installed(w.envA), "the patch is in again")
  assert(not w.envA.heals, "the order of the lost game is not run in the loaded one")
end

-- The heal's wait was counted by the lost game: the loaded one has not used it
function T.a_reset_ends_the_heal_cooldown()
  local w = linked()
  w.frames(30)
  assert(w.a:set_rule("conv_heal", true))
  assert(w.a:set_rule("conv_heal_cooldown", 10))
  assert(w.a:heal_party())
  w.frames(10)
  reset(w.envA); w.frames(10)
  continue(w.envA); w.frames(90)
  assert(w.a:heal_party(), "a heal in the loaded game is not refused for one of the lost game")
end

-- "Save now" pressed while the game was busy, then a reset: the save it waited for was of the lost game
function T.a_reset_drops_a_save_now_that_was_waiting()
  local w = linked()
  w.frames(30)
  w.a.cp_solo_want = { till = w.a.frame + 100000 }
  local rev = w.a.cp_rev
  w.a:_lost_game() -- what a reset runs (with a partner here the wait would end by itself, so no frames)
  assert(w.a.cp_solo_want == nil and w.a.cp_rev > rev, "nothing waits in the loaded game, and the app is told")
end

-- A game seen before its starter, then a reset and CONTINUE of another save that already has one: that run is a late one
function T.a_reset_forgets_that_the_game_was_seen_before_its_starter()
  local runrec = require("lib.runrec")
  local got = require("data.symbols").const.FLAG_SYS_POKEMON_GET
  local w = linked()
  w.frames(30)
  assert(w.a.run_saw_fresh and not runrec.has_digest(w.a.save), "seen with no starter yet")
  reset(w.envA); w.frames(10)
  F.set_flag(w.envA, got) -- the save loaded next already has its starter, and no digest
  continue(w.envA); w.frames(90)
  assert(runrec.has_digest(w.a.save) and runrec.digest(w.a.save).late, "a run this session did not see begin")
end

-- A reset in a shared scene, then the partner is gone while this player is at the title: the lost game's state is not loaded back
function T.a_reset_drops_the_state_kept_for_the_shared_scene()
  for _, fading in ipairs({ false, true }) do
    local w = ls_pair()
    mem_states(w.envA); mem_states(w.envB)
    F.set_var(w.envA, 0x20, 5)
    F.field_start(w.envA, P); w.frames(7)
    assert(w.a.snap, "the scene's state is kept")
    if fading then w.b:leave(); w.frames(2); assert(w.a.rbf, "going back") end
    reset(w.envA)
    F.set_var(w.envA, 0x20, 9) -- what is in RAM now is not the lost game's
    w.frames(1)
    if not fading then w.b:leave() end
    w.frames(Coop.ROLLBACK_FADE + 10)
    assert(F.var(w.envA, 0x20) == 9, "nothing was loaded over the game after the reset")
    assert(not w.a.snap and not w.a.rbf)
  end
end

-- The message of a go-back, asked again while the game is busy, is the lost game's: after a reset or a checkpoint load it would
-- unlock the loaded game's controls and run a script whose text is gone
function T.a_reset_drops_the_message_of_the_going_back()
  local w = linked()
  w.frames(30)
  local sent, real = 0, w.a.box.send
  w.a.box.send = function(box, c) if c.rb then sent = sent + 1 end; return real(box, c) end
  local function held() w.a.rb_msg = { cmd = mailbox.CMD.SCENE, go = mailbox.ADDR + mailbox.OFF.FOLLOW, rb = true } end
  held(); reset(w.envA); w.frames(5); continue(w.envA); w.frames(60)
  assert(sent == 0 and not w.a.rb_msg, "not sent into the game loaded after a reset")
  held(); w.a:_cp_forget()
  assert(not w.a.rb_msg, "nor into a loaded checkpoint")
end

-- An evolution owed from the scene's first battle belongs to the game left behind: after a go-back or a loaded save its level is
-- undone, and sent it took the mailbox from the go-back's message (both players stood still from then on)
function T.a_going_back_drops_the_evolutions_owed()
  local w = linked()
  w.frames(30)
  local resumed, real = 0, w.a.pair.resume
  w.a.pair.resume = function(p) resumed = resumed + 1; return real(p) end
  w.a.pair.owed = { { slot = 0, id = "x", lv = 15 } }
  w.a:_cp_forget()
  w.a.rb_msg = { cmd = mailbox.CMD.SCENE, go = mailbox.ADDR + mailbox.OFF.FOLLOW, rb = true }
  assert(not w.a.pair:owes(), "nothing owed in the game gone back to")
  w.frames(60)
  assert(resumed == 0 and not w.a.pair:busy(), "and nothing played")
end

-- ---- the partner leaves their game (a reset to the title, then maybe CONTINUE): what this game still waits on goes ----

function T.a_reset_partner_is_not_waited_for_at_a_per_player_step()
  for _, back in ipairs({ false, true }) do
    local w = stepping_pair()
    for _, env in ipairs({ w.envA, w.envB }) do open_clock(w, env) end
    close_clock(w.envB); w.frames(5)
    assert(not went_on(w.envB), "B waits at the step")
    reset(w.envA); w.frames(5)
    if back then continue(w.envA) end
    w.frames(90)
    assert(went_on(w.envB), "A's game is gone: B's scene goes on" .. (back and " (A continued)" or ""))
  end
end

-- ...also when B gets to the step after A left
function T.a_reset_partner_is_not_waited_for_at_a_step_reached_later()
  local w = stepping_pair()
  for _, env in ipairs({ w.envA, w.envB }) do open_clock(w, env) end
  reset(w.envA); w.frames(5); continue(w.envA); w.frames(30)
  close_clock(w.envB); w.frames(90)
  assert(went_on(w.envB), "B's scene goes on alone")
end

function T.a_reset_partner_releases_the_one_waiting_past_a_warp()
  local w = linked()
  F.place_player(w.envA, 0, 8, 10, 10, 1); w.frames(5) -- the partner is still on the other side
  w.b.wait = { g = 0, m = 9, g0 = 0, m0 = 8 }
  w.frames(30)
  assert(w.b.wait and w.b.wait.locked and w.b.holding, "B waits, held, for A to come through")
  reset(w.envA); w.frames(5)
  assert(w.b.wait == nil and not w.b.holding, "A's game is gone: B is let go")
end

function T.a_crossing_of_the_game_left_behind_is_not_followed()
  local w = linked()
  w.envB.mem.write8(A.sLockFieldControls, 1) -- B is in a menu
  w.b:_handle({ t = "sf", g0 = 0, m0 = 9, g = 1, m = 0, w = 1, x = 0, y = 0, lh = true, dw = { 0, 0, 0, 0, 0, 0, 0, 0 }, ew = { 0, 0, 0, 0, 0, 0, 0, 0 } })
  assert(w.b.follow_in, "the crossing waits for B")
  reset(w.envA); w.frames(5); continue(w.envA); w.frames(5)
  assert(w.b.follow_in == nil, "A loaded again: that crossing never happened")
end

-- A reset sends no "te": this game's dialogue no longer waits for that copy of the scene (lua/lib/screen.lua, "both")
function T.a_reset_partner_ends_its_side_of_the_dialogue()
  local w = stepping_pair()
  assert(w.b.screen.peer_end == nil)
  reset(w.envA); w.frames(5)
  assert(w.b.screen.peer_end, "A's scene is over for B's boxes")
end

-- Asked for a shared scene and ready, this player is held until the asker's "go": a reset sends none until CONTINUE
function T.a_scene_request_of_a_reset_partner_lets_go()
  local w = ls_pair()
  F.field_start(w.envA, P); w.frames(2)
  assert(w.b.ls_in and w.b.ls_in.state == "ready" and w.b.holding, "B is held for A's go")
  reset(w.envA); w.frames(30) -- A stays on the title
  assert(w.b.ls_in == nil and not w.b.holding, "A's game is gone: B is let go")
end

-- The other player was busy with the request held when they reset: the loaded game still holds it and answers it
function T.a_busy_partner_who_reset_still_answers_the_request()
  local w = ls_pair()
  w.envA.mem.write8(A.sGlobalScriptContextStatus, 0) -- A is busy
  F.field_start(w.envB, P); w.frames(30)
  assert(w.b.ls_out and w.b.ls_out.state == "wait" and w.a.ls_in and not w.a.ls_in.state, "held while A is busy")
  reset(w.envA); w.frames(60)
  continue(w.envA); w.frames(30)
  w.idle(w.envA); w.frames(200)
  assert(w.b.ls_out == nil, "B is free or its scene started")
  assert(w.envA.scenes and w.envB.scenes, "both ran it")
end

-- A story snapshot of the partner's lost game, still waiting here (a battle) while this game is sent back to the joint save
function T.a_sent_back_game_drops_the_snapshot_of_the_partners_lost_game()
  local w = linked(3)
  w.frames(30)
  local met = policy.named.FLAG_BADGE01_GET
  w.envB.mem.write32(A.gMain + 4, 0x08000001) -- B in a battle
  F.set_flag(w.envA, met)
  w.a.state_due = true; w.frames(10)
  assert(w.b.pending_state, "queued")
  reset(w.envA); w.frames(5)
  F.clear_flag(w.envA, met)
  w.frames(30)
  continue(w.envA); w.frames(30)
  assert(w.b.must_reload, "B goes back")
  F.clear_flag(w.envB, met)
  reset(w.envB); w.frames(5); continue(w.envB); w.frames(90)
  assert(F.flag(w.envB, met) == 0, "the lost story did not come into B's loaded save")
end

-- A partner on an older build (no `dr` in its "hi") applies what a sent-back game writes: this game takes it back, as it did
function T.a_sent_back_game_takes_its_lost_writes_out_of_an_older_partner()
  local w = linked(3)
  local V = 0x92
  w.a._peer_goes_back = function() return false end
  local send = w.a.send
  w.a.send = function(self, msg) if msg.t == "hi" then msg.dr = nil end return send(self, msg) end
  w.b.peer_hi.dr = nil
  for _, e in ipairs({ w.envA, w.envB }) do F.set_var(e, V, 5) end
  w.frames(Coop.SYNC_EVERY + 2)
  reset(w.envA); w.frames(5); continue(w.envA)
  F.set_var(w.envB, V, 7) -- written before B learns of the load
  w.frames(70)
  assert(w.b.must_reload, "B is sent back")
  reset(w.envB); F.set_var(w.envB, V, 5); w.frames(5); continue(w.envB); w.frames(150)
  assert(F.var(w.envA, V) == 5, "B's lost var is not left in A: " .. F.var(w.envA, V))
end

-- The game that is sent back still sends its story when it is asked (a hello): it is the story it has to throw away
function T.the_snapshot_of_a_game_sent_back_is_not_applied_by_the_one_that_reset()
  local w = linked(3)
  w.frames(30)
  local met = policy.named.FLAG_BADGE01_GET
  F.set_flag(w.envA, met)
  w.frames(30)
  assert(F.flag(w.envB, met) == 1, "B has the badge")
  reset(w.envA); w.frames(5)
  F.clear_flag(w.envA, met) -- A's save lacks it
  continue(w.envA); w.frames(70)
  assert(w.b.must_reload, "B goes back")
  w.b.state_due = true
  w.frames(30)
  assert(F.flag(w.envA, met) == 0, "A's lost story did not come back through B")
end

-- The partner played on alone (a badge) and came back while this game is at the title after a reset: that story is for the game
-- loaded next, and it is sent only once
function T.story_that_arrives_at_the_title_reaches_the_game_loaded_next()
  for _, n in ipairs({ 0, 3 }) do
    local w = linked(n)
    local met = policy.named.FLAG_BADGE01_GET
    w.frames(30)
    reset(w.envA); w.frames(5)
    w.b.partner_present = false
    F.set_flag(w.envB, met); w.frames(Coop.SYNC_EVERY + 2)
    w.b.partner_present = true; w.b.clean = true; w.b.state_due = true; w.frames(10) -- a game loaded again: it tells its story
    assert(w.a.pending_state and F.flag(w.envA, met) == 0, "n=" .. n .. ": waits at the title")
    continue(w.envA); w.frames(400)
    assert(not w.a.must_reload and not w.b.must_reload, "n=" .. n .. ": nobody is sent back")
    assert(F.flag(w.envA, met) == 1, "n=" .. n .. ": the loaded game has the partner's badge")
  end
end

-- That story goes with the partner's game: B leaves the room, is lost, or resets without saving while A is still at the title. What it
-- told was never saved, and A's next game (another save, a new game) must not take it in
function T.a_story_waiting_at_the_title_goes_with_the_partners_game()
  local met = policy.named.FLAG_BADGE01_GET
  local ways = {
    leaves = function(w) w.b:leave() end,
    ["is lost"] = function(w) w.relay.drop(w.b.sock); w.b.sock, w.b.reconnect_at = nil, nil end,
    ["resets without saving"] = function(w) reset(w.envB) end,
  }
  for how, go in pairs(ways) do
    for _, n in ipairs({ 0, 3 }) do
      local w = linked(n)
      w.frames(30)
      reset(w.envA); w.frames(5)
      w.b.partner_present = false
      F.set_flag(w.envB, met); w.frames(Coop.SYNC_EVERY + 2)
      w.b.partner_present = true; w.b.state_due = true; w.frames(10)
      assert(w.a.pending_state, "it waits at the title")
      go(w); w.frames(30)
      continue(w.envA); w.frames(400)
      assert(F.flag(w.envA, met) == 0, "B " .. how .. " (joint save " .. n .. "): a story nobody saved entered A's game")
    end
  end
end

-- And the game B loads after its reset tells its own: A, still at the title, hears it when it goes in
function T.a_game_loaded_after_a_reset_tells_its_story_again()
  local met = policy.named.FLAG_BADGE01_GET
  for _, n in ipairs({ 0, 3 }) do
    local w = linked(n)
    w.frames(30)
    reset(w.envA); w.frames(5)
    reset(w.envB); w.frames(5)
    F.set_flag(w.envB, met) -- its save has a badge A's lacks
    continue(w.envB); w.frames(60)
    continue(w.envA); w.frames(400)
    assert(F.flag(w.envA, met) == 1, "joint save " .. n .. ": A has the badge of B's save")
  end
end

-- A's snapshot waits in B (a battle) and it is B who resets without saving: A is sent back, so what waits is A's lost game
function T.a_waiting_snapshot_is_dropped_when_the_one_who_reset_sends_its_sender_back()
  local w = linked(3)
  w.frames(30)
  local met = policy.named.FLAG_BADGE01_GET
  w.envB.mem.write32(A.gMain + 4, 0x08000001) -- B in a battle
  F.set_flag(w.envA, met)
  w.a.state_due = true; w.frames(10)
  assert(w.b.pending_state, "queued")
  reset(w.envB); w.frames(5)
  F.clear_flag(w.envB, met)
  continue(w.envB); w.frames(90)
  assert(w.a.must_reload, "A goes back")
  F.clear_flag(w.envA, met) -- A's save lacks it
  reset(w.envA); w.frames(5); continue(w.envA); w.frames(90)
  assert(F.flag(w.envA, met) == 0 and F.flag(w.envB, met) == 0, "the lost story is in neither game")
end

-- A's battle was being watched when A reset: it is over for B, also while A sits at the title
function T.a_reset_ends_the_watched_battle()
  local w = linked()
  local tune = require("lib.tune") -- A fights: its own `bz` says so (the summary is put in by hand)
  w.envA.mem.write8(A.gMain + tune.GMAIN_INBATTLE, tune.INBATTLE_BIT)
  w.frames(30)
  assert(w.b:_peer_busy() == "battle" or w.b.bz_peer[0] == "battle", "A is in a battle")
  w.b:_handle({ t = "bs", k = "on" })
  w.b.watching = w.b:_watch_seat()
  assert(w.b:watch_view(), "open")
  w.envA.mem.write8(A.gMain + tune.GMAIN_INBATTLE, 0)
  reset(w.envA); w.frames(60)
  assert(w.b.watching == nil and w.b:watch_view() == nil, "the panel closed")
  assert(w.b:_watch_offer() == nil and w.b:_peer_busy() == nil, "nothing offered, nothing busy")
end

-- ...and when the reset happened while the connection between them was down: the drop forgets the partner's hello, not its life
function T.a_partner_that_reset_during_a_drop_is_not_waited_for_at_a_step()
  for _, who in ipairs({ "a", "b" }) do
    local w = stepping_pair()
    for _, env in ipairs({ w.envA, w.envB }) do open_clock(w, env) end
    local c = w[who]
    w.relay.drop(c.sock); c:disconnect("lost"); w.frames(3)
    reset(w.envA); w.frames(5); continue(w.envA); w.frames(30)
    w.frames(Coop.RECONNECT_EVERY + 30) -- back by itself
    assert(w.a.in_room and w.b.in_room and w.b.partner_present, who .. " is back")
    close_clock(w.envB); w.frames(90)
    assert(went_on(w.envB), "the drop of " .. who .. ": B's scene goes on alone")
  end
end

-- ---- the join merge against live writes (story-flag-while-moving) ---------------------------------------------------------

local TOWER = 0x500 -- a trainer's flag: class 1, one that scripts also clear (the Elite Four's, at each new challenge)
local STEP = 0x92 -- a shared var

local function cut(w, c) w.relay.drop(c.sock); c:disconnect("lost"); w.frames(3) end
local function rejoined(w)
  w.frames(Coop.RECONNECT_EVERY + 60)
  assert(w.a.in_room and w.b.in_room and w.a.partner_present and w.b.partner_present, "back by itself")
end
local function same(w, what)
  local fa, fb, va, vb = F.flag(w.envA, TOWER), F.flag(w.envB, TOWER), F.var(w.envA, STEP), F.var(w.envB, STEP)
  assert(fa == fb and va == vb, string.format("%s: the games differ (flag %d/%d, var %d/%d)", what, fa, fb, va, vb))
  return fa, va
end

-- What a game wrote while out of the room is told by its snapshot, once, and weighed with the partner's. It also went out as live
-- writes, which the partner takes as they come, while the partner's older snapshot was merged here: the two games ended swapped, and
-- each agreed with its own last scan, so nothing put them right.
function T.what_was_written_during_a_drop_does_not_swap_the_two_games()
  for case = 0, 9 do
    local who = case % 2 == 0 and "a" or "b"
    local w = linked()
    local c, env, other = w[who], who == "a" and w.envA or w.envB, who == "a" and w.envB or w.envA
    local function back() -- the scan of the one who returns falls on each frame of the rejoin in turn
      c.reconnect_at = (c.frame // Coop.SYNC_EVERY + 3) * Coop.SYNC_EVERY - case // 2
      w.frames(120)
      assert(w.a.partner_present and w.b.partner_present, "back by itself")
    end
    w.frames(30); F.set_flag(w.envA, TOWER); F.set_var(w.envA, STEP, 2); w.frames(30)
    assert(same(w, "before") == 1)
    cut(w, c)
    F.clear_flag(env, TOWER)
    back()
    same(w, who .. " cleared a flag while away")
    cut(w, c)
    F.set_var(env, STEP, 3); F.set_var(other, STEP, 5) -- both went on, the other one further
    back()
    local _, v = same(w, who .. " and its partner moved the same var")
    assert(v == 5, "the story further on stays: " .. v)
  end
end

-- After the rejoin a game goes on writing while the partner's snapshot is still on its way (a slow connection) or waits for the end of a
-- battle here: the live write is the newer one, whichever of the two made it.
function T.a_snapshot_older_than_a_live_write_does_not_undo_it()
  for _, writer in ipairs({ "a", "b" }) do
    for _, how in ipairs({ "slow", "battle" }) do
      local w = linked()
      w.frames(30); F.set_flag(w.envA, TOWER); F.set_var(w.envA, STEP, 5); w.frames(30)
      same(w, "before")
      cut(w, w.b)
      local late, handle, holding = {}, w.b._handle, how == "slow"
      w.b._handle = function(self, msg) -- all of A's messages to B, in their order
        if holding and self.in_room and self.partner_present then late[#late + 1] = msg else handle(self, msg) end
      end
      if how == "battle" then w.envB.mem.write32(A.gMain + 4, 0x08000001) end
      rejoined(w)
      local env = writer == "a" and w.envA or w.envB
      if not (how == "battle" and writer == "b") then
        F.clear_flag(env, TOWER); F.set_var(env, STEP, 4)
      end
      w.frames(30)
      if how == "battle" then
        assert(w.b.pending_state, "A's snapshot waits for the end of B's battle")
        w.envB.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
      end
      holding = false
      for _, m in ipairs(late) do w.b:_handle(m) end
      w.frames(60)
      local f, v = same(w, writer .. " wrote, " .. how)
      if not (how == "battle" and writer == "b") then assert(f == 0 and v == 4, writer .. "'s write stands (" .. how .. ")") end
    end
  end
end

-- A write the scan has not seen yet (it reads every SYNC_EVERY frames) when the snapshot is merged is a live write too
function T.a_write_just_before_the_merge_is_not_lost()
  local w = linked()
  w.frames(30); F.set_var(w.envA, STEP, 5); w.frames(30)
  same(w, "before")
  local old = require("lib.flagsync").snapshot_message(w.a.save:flags_raw(), w.a.save:vars_raw())
  while w.b.frame % Coop.SYNC_EVERY ~= 2 do w.frames(1) end
  F.set_var(w.envB, STEP, 4) -- with the same flags the higher var says which story is further on: A's snapshot
  w.b:_handle(old)
  w.frames(60)
  local _, v = same(w, "a write between two scans")
  assert(v == 4, "it stands: " .. v)
end

-- A game also tells its whole story with nobody having dropped (a change of rules, a game loaded again). What this player writes while that
-- is on its way reaches the teller, and must not be taken back here by the older snapshot.
function T.a_story_told_in_mid_session_does_not_undo_what_crossed_it()
  for _, who in ipairs({ "a", "b" }) do
    local w = linked()
    local teller, c = w[who], who == "a" and w.b or w.a
    local env, other = c == w.b and w.envB or w.envA, c == w.b and w.envA or w.envB
    w.frames(30); F.set_flag(w.envA, TOWER); F.set_var(w.envA, STEP, 5); w.frames(60)
    same(w, "before")
    local late, handle, holding = {}, c._handle, true
    c._handle = function(self, msg) if holding then late[#late + 1] = msg else handle(self, msg) end end
    teller.state_due = true
    w.frames(5)
    F.clear_flag(env, TOWER); F.set_var(env, STEP, 4)
    w.frames(Coop.SYNC_EVERY + 5)
    assert(F.var(other, STEP) == 4, "it reached the teller")
    holding = false
    local told
    for _, m in ipairs(late) do told = told or m.t == "state"; c:_handle(m) end
    assert(told, "the story was on its way")
    w.frames(60)
    local f, v = same(w, who .. " told its story")
    assert(f == 0 and v == 4, "the later write stands")
  end
end

-- Going back to before a shared scene undoes its writes: the partner's next snapshot is weighed without them
function T.a_scene_taken_back_takes_its_live_writes_with_it()
  local w = linked()
  F.set_var(w.envA, STEP, 5); w.frames(60)
  w.b.sync:open()
  F.set_var(w.envB, STEP, 7); w.frames(Coop.SYNC_EVERY + 5) -- the scene's own write, sent
  assert(w.b.sync.live.p.v[STEP] == 7, "noted")
  w.b.snap = { st = "none", key = "k", s = 1, p = 0x08123456 }
  w.b:_rollback("a test")
  w.b.rbf = nil
  local flags, vars = w.b.save:flags_raw(), w.b.save:vars_raw()
  local at = STEP * 2 + 1
  local older = vars:sub(1, at - 1) .. "\5\0" .. vars:sub(at + 2)
  for _, arrived in ipairs({ false, true }) do -- one expected since the hello, and one told in mid session (the last writes are put in)
    w.b.sync:open(nil, arrived)
    local _, v = w.b.sync:settle(nil, flags, older)
    assert(v:byte(at) == 5, "the partner's snapshot is weighed as it was sent: " .. v:byte(at))
  end
end

-- The partner's character number is 0 or 1; anything else is taken as 0 when it arrives.
function T.a_partner_character_number_is_cleaned()
  local w = setup({ 0, 9, 5, 5, 1, 0 }, { 0, 9, 7, 5, 1, 0 })
  local handle, sent = w.relay.handle, 0
  w.relay.handle = function(s, m) if m.t == "pos" then m.s = sent end return handle(s, m) end
  w.connect()
  for i, v in ipairs({ 1, 2, -1, 7, 1 << 40, "1", 0 }) do
    sent = v
    F.place_player(w.envA, 0, 9, 5 + i, 5, 4)
    F.place_player(w.envB, 0, 9, 7 + i, 5, 4)
    w.frames(20)
    assert(w.a.remote.gender == (v == 1 and 1 or 0) and w.b.remote.gender == w.a.remote.gender, "s = " .. tostring(v))
  end
end

return T
