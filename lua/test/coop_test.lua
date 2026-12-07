-- SPDX-License-Identifier: GPL-3.0-or-later

-- Two clients (host and guest) with an in-memory room relay and the simulated stub (test/fake.lua).
local F = require("test.fake")
local Coop = require("lib.coop")
local strings = require("lib.strings")
local mailbox = require("lib.mailbox")
local policy = require("lib.flagpolicy")
local loader = require("lib.loader")
local syms = require("data.symbols")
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
  F.set_var(w.envA, 73, 3)
  F.set_flag(w.envA, 5) -- temporary: not shared
  w.frames(50)
  assert(F.flag(w.envB, badge) == 1 and F.var(w.envB, 73) == 3)
  assert(F.flag(w.envB, 5) == 0)
  -- and the other way round; no endless echo
  F.set_flag(w.envB, policy.named.FLAG_RECEIVED_BIKE)
  w.frames(50)
  assert(F.flag(w.envA, policy.named.FLAG_RECEIVED_BIKE) == 1)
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
  w.idle(w.envA); w.idle(w.envB)
  w.frames(2)
  return w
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
  w.envA.held = 2; w.a:on_keys_read(); w.envA.held = 0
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
  F.set_var(w.envA, 73, 8)
  F.set_var(w.envB, 73, 2)
  w.connect()
  w.frames(10)
  for _, env in ipairs({ w.envA, w.envB }) do
    assert(F.flag(env, x) == 1 and F.flag(env, y) == 1, "union of the policy 1 flags")
    assert(F.var(env, 73) == 8, "the host sets the vars")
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

-- The portal's performance overlay asks for the relay round trip: a ping goes out once, the pong stops the clock (in frames).
function T.ping_now_measures_the_round_trip()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  assert(w.a:ping_now() == nil, "not connected: nothing to measure")
  w.connect()
  assert(w.a:ping_now() == nil and w.a.ping_at, "the ping is out")
  local at = w.a.ping_at
  w.a:ping_now() -- one at a time
  assert(w.a.ping_at == at)
  w.frames(4)
  w.a:_handle({ t = "pong" })
  assert(w.a.rtt == w.a.frame - at and w.a.ping_at == nil, "the pong closes it")
  assert(w.a:ping_now() == w.a.rtt and w.a.ping_at, "the last answer is kept while the next ping is out")
  w.a:disconnect()
  assert(w.a.ping_at == nil)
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
  F.set_flag(w.envA, CUT); F.set_var(w.envA, 73, 5)
  w.frames(30)
  assert(F.flag(w.envB, CUT) == 0 and F.var(w.envB, 73) == 0, "not live")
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

return T
