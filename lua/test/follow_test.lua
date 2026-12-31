-- SPDX-License-Identifier: GPL-3.0-or-later

-- Story follow (lib/follow.lua, Coop's _follow_tick and the wait on the far side)
local F = require("test.fake")
local Coop = require("lib.coop")
local follow = require("lib.follow")
local mailbox = require("lib.mailbox")
local syms = require("data.symbols")
local A = syms.addr
local T = {}

local LOCK, STATUS = A.sLockFieldControls, A.sGlobalScriptContextStatus
local INTRO = 0x92            -- VAR_LITTLEROOT_INTRO_STATE - 0x4000: a story var
local MOM = 0x081F783C        -- the house's ON_FRAME scene for intro state 3
local SB1 = 0x02025000

-- The fake world's Littleroot (0,9; header 0x08F11100) gets a door at (5,8) into the house (1,0; header 0x08F11400) and a
-- dynamic warp at (1,1); the house gets an ON_FRAME table (a temp var first, then the intro state) and its mat (8,8) back out.
local function maps(env)
  local m = env.mem
  local function u8(a, v) m.write8(a, v) end
  local function u16(a, v) u8(a, v & 0xFF); u8(a + 1, v >> 8) end
  local function u32(a, v) u16(a, v & 0xFFFF); u16(a + 2, v >> 16) end
  -- Littleroot events: 0 objects, 2 warps, 0 coords
  local ev, warps = 0x08F14000, 0x08F14020
  u32(0x08F11100 + 4, ev); u8(ev, 0); u8(ev + 1, 2); u8(ev + 2, 0); u32(ev + 8, warps)
  u16(warps, 5); u16(warps + 2, 8); u8(warps + 5, 1); u8(warps + 6, 0); u8(warps + 7, 1)        -- (5,8) -> 1:0 #1
  u16(warps + 8, 1); u16(warps + 10, 1); u8(warps + 13, 0); u8(warps + 14, 127); u8(warps + 15, 127) -- (1,1) -> dynamic
  -- the house: map scripts at an odd address (the ROM's tables are not aligned)
  local ms, tab = 0x08F14101, 0x08F14111
  u32(0x08F11400 + 8, ms); u8(ms, 2); u32(ms + 1, tab); u8(ms + 5, 0)
  u16(tab, 0x4001); u16(tab + 2, 9); u32(tab + 4, 0x08F00001) -- VAR_TEMP_1 == 9: not a story var
  u16(tab + 8, 0x4000 + INTRO); u16(tab + 10, 3); u32(tab + 12, MOM)
  u16(tab + 16, 0)
  local hev, hw = 0x08F14200, 0x08F14220
  u32(0x08F11400 + 4, hev); u8(hev, 0); u8(hev + 1, 1); u8(hev + 2, 0); u32(hev + 8, hw)
  u16(hw, 8); u16(hw + 2, 8); u8(hw + 5, 0); u8(hw + 6, 9); u8(hw + 7, 0) -- the mat (8,8) -> 0:9 #0
end

local function var(env) return function(idx) return env.mem.read16(SB1 + 0x139C + idx * 2) end end

-- A lift: its dynamic door leads back where dynamicWarp says, and that map has a door into it. The house's mat is one once it is
-- made dynamic and dynamicWarp names Littleroot, whose door leads into the house; a dynamicWarp naming another map is none
-- (the moving truck)
function T.a_lift_is_a_dynamic_door_back_to_a_map_that_leads_in()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 9, 2, 0); F.world(env); maps(env)
  local m, b = env.mem, SB1 + follow.SB1_DYNAMIC
  m.write8(b, 0); m.write8(b + 1, 9)
  assert(not follow.is_lift(m, 1, 0, SB1), "a fixed mat: no lift")
  m.write8(0x08F14220 + 6, follow.DYNAMIC); m.write8(0x08F14220 + 7, follow.DYNAMIC)
  assert(follow.is_lift(m, 1, 0, SB1), "a dynamic mat back to the map with the door in")
  m.write8(b + 1, 10)
  assert(not follow.is_lift(m, 1, 0, SB1), "dynamicWarp names a map with no door into this one")
end

-- The partner's pick ("lf") is written only when it names a floor of this very car: any other map, a map that does not exist or
-- a pick for another car leaves dynamicWarp as it is
function T.a_picked_floor_is_taken_only_when_it_has_a_door_into_this_car()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 9, 2, 0); F.world(env); maps(env)
  local m, b = env.mem, SB1 + follow.SB1_DYNAMIC
  m.write8(0x08F14220 + 6, follow.DYNAMIC); m.write8(0x08F14220 + 7, follow.DYNAMIC)
  require("lib.coop")
  local here = { env = { mem = m, log = function() end }, at_map = { g = 1, m = 0 }, save = { sb1 = function() return SB1 end } }
  local function pick(m0, dg, dm)
    for i = 0, 7 do m.write8(b + i, 7) end
    require("lib.coop.common").Coop._on_lift(here, { t = "lf", g0 = 1, m0 = m0, dw = { dg, dm, 255, 0, 2, 0, 1, 0 } })
    return m.read8(b) == dg and m.read8(b + 1) == dm and m.read8(b + 4) == 2
  end
  assert(pick(0, 0, 9), "a floor of this car")
  assert(not pick(1, 0, 9), "another car's pick")
  assert(not pick(0, 0, 10), "a map with no door into this car")
  assert(not pick(0, 255, 255), "a map that does not exist")
end

function T.on_frame_takes_the_first_match_and_only_story_vars()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 9, 2, 0); F.world(env); maps(env)
  local h = follow.header(env.mem, 1, 0)
  assert(h == 0x08F11400, string.format("%X", h or 0))
  assert(follow.on_frame(env.mem, h, var(env)) == nil, "intro state 0: nothing fires")
  F.set_var(env, INTRO, 3)
  assert(follow.on_frame(env.mem, h, var(env)) == MOM, "intro state 3: Mom's scene")
  F.set_var(env, 1, 9) -- the temp var's entry comes first and wins, but it is not story
  assert(follow.on_frame(env.mem, h, var(env)) == nil, "the engine runs only the first match: not a story scene")
  assert(follow.header(env.mem, 40, 0) == nil and follow.on_frame(env.mem, nil, var(env)) == nil)
end

-- A story var's arrival script that shows nothing (Route 101's: a flag and a variable) runs in each game at once: held for the
-- partner it would run after the arriving step and the trigger under that step would be skipped
function T.a_silent_arrival_script_is_not_held()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 9, 2, 0); F.world(env); maps(env)
  local m, h, quiet = env.mem, follow.header(env.mem, 1, 0), 0x08F17040
  -- setflag 0x4000; setvar INTRO 5; end
  for i, b in ipairs({ 0x29, 0x00, 0x40, 0x16, 0x92, 0x40, 0x05, 0x00, 0x02 }) do m.write8(quiet + i - 1, b) end
  for i = 0, 3 do m.write8(0x08F14111 + 12 + i, (quiet >> (8 * i)) & 0xFF) end -- the story var's entry runs it
  F.set_var(env, INTRO, 3)
  local function flag() return 0 end
  assert(follow.on_frame(m, h, var(env), flag) == nil, "nothing on screen: not a scene")
  for _, p in ipairs(follow.story_scripts(m, h, var(env), flag, 8)) do assert(p ~= quiet, "the stub must not stop it") end
end

-- A scene on a temp var (cleared on every load: the Hall of Fame's, the Champion's room) is story when its script writes the
-- shared story now: on_frame (given a flag reader) and the map's story list take it
function T.a_temp_var_scene_that_writes_the_story_is_story()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 9, 2, 0); F.world(env); maps(env)
  local m, h, scene = env.mem, follow.header(env.mem, 1, 0), 0x08F17040
  local function flag() return 0 end
  for i, b in ipairs({ 0x16, 0x92, 0x40, 0x05, 0x00, 0x02 }) do m.write8(scene + i - 1, b) end -- setvar INTRO 5; end
  for i = 0, 3 do m.write8(0x08F14111 + 4 + i, (scene >> (8 * i)) & 0xFF) end -- the temp var's entry runs it
  F.set_var(env, 1, 9); F.set_var(env, INTRO, 3)
  assert(follow.on_frame(m, h, var(env)) == nil, "without a flag reader only story vars count")
  assert(follow.on_frame(m, h, var(env), flag) == scene, "it writes the intro state: a story scene")
  local list = follow.story_scripts(m, h, var(env), flag, 8)
  assert(list[1] == scene and list[2] == MOM, "listed, before the intro state's own scene")
  F.set_var(env, INTRO, 5)
  assert(follow.on_frame(m, h, var(env), flag) == nil, "the intro state is already 5: it changes nothing, not story")
  assert(follow.story_scripts(m, h, var(env), flag, 8)[1] == MOM)
end

-- A scene on a per-player state (lib/flagpolicy.lua own_var: the contest hall's and the lobby's) is each player's own: the
-- partner's game holds no such state, so it is never a shared scene (the artist painted an empty record in the partner's
-- game)
function T.a_per_player_state_scene_is_never_shared()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 9, 2, 0); F.world(env); maps(env)
  local m, h, scene, HALL = env.mem, follow.header(env.mem, 1, 0), 0x08F17040, 0x86 -- VAR_CONTEST_HALL_STATE - 0x4000
  local function flag() return 0 end
  assert(require("lib.flagpolicy").own_var(0x4000 + HALL), "the contest hall's state is a per-player state")
  for i, b in ipairs({ 0x29, 0x00, 0x01, 0x02 }) do m.write8(scene + i - 1, b) end -- setflag 0x100 (a shared flag); end
  m.write8(0x08F14111, HALL); m.write8(0x08F14112, 0x40); m.write8(0x08F14113, 1); m.write8(0x08F14114, 0) -- state == 1
  for i = 0, 3 do m.write8(0x08F14111 + 4 + i, (scene >> (8 * i)) & 0xFF) end
  F.set_var(env, HALL, 1); F.set_var(env, INTRO, 3)
  assert(follow.story_write(m, scene, var(env), flag), "its script writes the shared story")
  assert(follow.on_frame(m, h, var(env), flag) == nil, "the map's arrival scene is this player's own, not story")
  local list = follow.story_scripts(m, h, var(env), flag, 8)
  assert(#list == 1 and list[1] == MOM, "only the intro state's scene is listed")
end

-- FireRed's credits are a scene of the Plateau outside the League, on a state only the winner's own game sets, after its Hall of Fame:
-- shared, the winner of a title won alone waited there for the partner, whose door out of the League's Center was held for the
-- same scene, and the partner then saw credits they had not won
function T.the_credits_of_firered_are_each_players_own_scene()
  local CREDITS = 0x4085 -- VAR_MAP_SCENE_INDIGO_PLATEAU_EXTERIOR
  for _, id in ipairs({ "bpre", "bpre1", "bprd", "bprf", "bpri", "bprs", "bpge", "bpge1", "bpgd", "bpgf", "bpgi", "bpgs", "rr41" }) do
    local data, own = dofile("lua/data/" .. id .. "/flags.lua"), false
    for _, v in ipairs(data.own_vars) do own = own or v == CREDITS end
    assert(own, id .. ": the credits' scene is each player's own")
    assert(data.vars:sub(CREDITS - 0x4000 + 1, CREDITS - 0x4000 + 1) == "0", id .. ": its state is never sent to the partner")
  end
end

-- Which side of the S.S. Anne's ticket guard this player stands on is their own. Shared, a player who left the ship while the partner,
-- beaten aboard, was in the Pokemon Center could not step off the pier, and the partner could not go back aboard. The boarding that
-- both make from the city is a scene of the two as ever: with the partner on the ship's side the check runs alone.
function T.the_ticket_guard_of_the_ss_anne_never_stands_between_the_two()
  local LATCH, TICKET = 0x4053, 0x234
  -- the same for the side of the Cycling Road's gates (VAR_MAP_SCENE_ROUTE16) and of the counter of Pewter's museum
  local GATE, PAID = 0x405E, 0x4061
  local CITY, CENTER, HALL, PIER = { group = 3, map = 5 }, { group = 9, map = 1 }, { group = 1, map = 5 }, { group = 1, map = 4 }
  local kept = { package.loaded["data.flags"], package.loaded["lib.flagpolicy"], package.loaded["lib.follow"] }
  local function swap(d, p, f) package.loaded["data.flags"], package.loaded["lib.flagpolicy"], package.loaded["lib.follow"] = d, p, f end
  for _, id in ipairs({ "bpre", "bpre1", "bprd", "bprf", "bpri", "bprs", "bpge", "bpge1", "bpgd", "bpgf", "bpgi", "bpgs", "rr41" }) do
    local rows, fh = {}, assert(io.open("lua/data/" .. id .. "/onetime.lua"))
    for l in fh:lines() do
      local kind, name = l:match("^  { 0x%x+, 0x%x+, (%d) }, %-%- VermilionCity_EventScript_(%w+)$")
      if name then rows[name] = tonumber(kind) end
    end
    fh:close()
    swap(dofile("lua/data/" .. id .. "/flags.lua"))
    local ok, err = pcall(function()
      local pol, fol = require("lib.flagpolicy"), require("lib.follow")
      assert(not pol.base_var(LATCH - 0x4000), id .. ": each player's own side of the guard")
      assert(not pol.base_var(GATE - 0x4000), id .. ": who rides in on the Cycling Road rides alone")
      assert(not pol.base_var(PAID - 0x4000), id .. ": each player pays their own way into the museum")
      assert(#pol.once_shared == 4, id .. ": a room with an older version still compares it")
      assert(rows.ExitedTicketCheck == 0, id .. ": off the pier: nobody's scene")
      assert(rows.CheckTicketLeft == 4 and rows.CheckTicketRight == 4, id .. ": the check is a scene until she has left")
      local boat = assert(pol.ferries[1], id .. ": the ship is a shore")
      assert(boat.open[0x407E] == 3, id .. ": once she has left the pier only sails")
      assert(pol.apart(boat, CITY, HALL) and pol.apart(boat, CITY, PIER), id .. ": the partner aboard")
      assert(not pol.apart(boat, CITY, CENTER) and not pol.apart(boat, CITY, CITY), id .. ": the first boarding is still for both")
      local P = 0x08F20000
      local m, at = F.mem(), P -- lockall; compare the ship's state 3; goto_if ==; checkflag TICKET; goto_if unset; setvar LATCH 1; end
      for _, b in ipairs({ 0x69, 0x21, 0x7E, 0x40, 3, 0, 0x06, 1, 0, 0, 0, 0, 0x2B, 0x34, 0x02, 0x06, 0, 0, 0, 0, 0, 0x16, 0x53, 0x40, 1, 0, 0x6B, 0x02 }) do
        m.write8(at, b); at = at + 1
      end
      local story, own = fol.story_write(m, P, function() return 0 end, function(f) return f == TICKET and 1 or 0 end,
        nil, true, nil, boat.own)
      assert(not story and own, id .. ": the check changes the player's own side alone")
      for i, b in ipairs({ 0x69, 0x29, 0x34, 0x02, 0x16, 0x53, 0x40, 1, 0, 0x02 }) do m.write8(P + i - 1, b) end
      assert(fol.story_write(m, P, function() return 0 end, function() return 0 end, nil, true, nil, boat.own), id .. ": with the story in it, held")
    end)
    swap(table.unpack(kept, 1, 3))
    assert(ok, err)
  end
end

function T.warps_resolve_like_the_engine()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 9, 2, 0); F.world(env); maps(env)
  F.set_var(env, INTRO, 3)
  local h = follow.header(env.mem, 0, 9)
  local d = follow.warp_at(env.mem, h, 5, 8, SB1)
  assert(d.g == 1 and d.m == 0 and d.w == 1 and d.x == 0 and d.y == 0)
  local s = follow.story_warp(env.mem, h, 5, 8, SB1, var(env))
  assert(s and s.p == MOM, "the door leads to Mom's scene")
  assert(follow.story_warp(env.mem, h, 5, 9, SB1, var(env)) == nil, "no warp there")
  -- a dynamic warp goes where the save's dynamicWarp says (warpId 0xFF: to x, y)
  local dw = SB1 + follow.SB1_DYNAMIC
  env.mem.write8(dw, 0); env.mem.write8(dw + 1, 9); env.mem.write8(dw + 2, 0xFF); env.mem.write16(dw + 4, 3); env.mem.write16(dw + 6, 10)
  d = follow.warp_at(env.mem, h, 1, 1, SB1)
  assert(d.g == 0 and d.m == 9 and d.w == 0xFF and d.x == 3 and d.y == 10)
  assert(follow.warp_script({ g = 0, m = 9, w = 0xFF, x = 3, y = 10 }) == "\x39\x00\x09\xFF\x03\x00\x0A\x00\x02", "warp 0 9 255 3 10; end")
end

function T.arrow_warps_read_from_the_live_grid()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 4, 2, 4, 0); F.world(env); maps(env)
  local m, h = env.mem, follow.header(env.mem, 0, 9)
  local grid, lay, prim, sec = 0x02030000, 0x08F15000, 0x08F15100, 0x08F15200
  m.write32(follow.BACKUP_LAYOUT, 20); m.write32(follow.BACKUP_LAYOUT + 4, 20); m.write32(follow.BACKUP_LAYOUT + 8, grid)
  m.write32(h, lay); m.write32(lay + 0x10, prim); m.write32(lay + 0x14, sec)
  m.write32(prim + 0x10, 0x08F15300); m.write32(sec + 0x10, 0x08F15400)
  m.write16(0x08F15300 + 0x12 * 2, 0x1062)             -- primary metatile 0x12: east arrow warp
  m.write16(0x08F15400 + 0x05 * 2, 0x0069)             -- secondary metatile 0x205: a door
  m.write16(grid + ((2 + 7) * 20 + 4 + 7) * 2, 0xC012) -- (4,2): metatile 0x12 (with collision bits)
  m.write16(grid + ((8 + 7) * 20 + 5 + 7) * 2, 0x0205) -- (5,8): metatile 0x205
  assert(follow.behavior(m, h, 4, 2) == 0x62 and follow.arrow(m, h, 4, 2) == 4, "the truck's exit fires east")
  assert(follow.behavior(m, h, 5, 8) == 0x69 and follow.arrow(m, h, 5, 8) == nil, "a door is not an arrow warp")
  assert(follow.behavior(m, h, 30, 2) == nil, "off the grid")
end

-- two clients: A (host) and B (guest) in Littleroot, B at (bx, by)
local keep = false -- the relay keeps the deliveries for whoever has not saved them, as the real one does
local function pair(bx, by)
  local relay = F.relay({ keep = keep })
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, 0, 9, 5, 9, 2, 0); F.world(envA); maps(envA)
  F.game_boot(envB, 0, 9, bx, by, 2, 1); F.world(envB); maps(envB)
  for _, env in ipairs({ envA, envB }) do
    F.set_var(env, INTRO, 3)
    env.mem.write8(STATUS, 2)
    env.held = 0
    env.keys = { get = function() return env.held end, clear = function(k) env.held = env.held & ~k end, add = function(k) env.held = env.held | k end }
  end
  envA.socket, envB.socket = relay.socket, relay.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  local w = { envA = envA, envB = envB, a = a, b = b }
  function w.frames(n)
    for _ = 1, n do
      relay.pump(a.sock or { poll = function() end }, b.sock or { poll = function() end })
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(a:host("127.0.0.1")); w.frames(1)
  assert(b:join(a.room, "127.0.0.1")); w.frames(8)
  return w
end

-- What a game's arrival looks like: on the new map, the fade-in (locked, no script), then the controls back
local function arrive(env, g, m, x, y)
  F.place_player(env, g, m, x, y, 2)
  env.mem.write8(LOCK, 1); env.mem.write8(STATUS, 2)
end

-- an open 20x20 floor (gBackupMapLayout) in env's memory; solid tiles: { "x,y" = true }
local function floor(env, solid)
  local m, grid = env.mem, 0x02030000
  m.write32(follow.BACKUP_LAYOUT, 20); m.write32(follow.BACKUP_LAYOUT + 4, 20); m.write32(follow.BACKUP_LAYOUT + 8, grid)
  for k in pairs(solid or {}) do
    local x, y = k:match("(-?%d+),(-?%d+)")
    m.write16(grid + ((tonumber(y) + 7) * 20 + tonumber(x) + 7) * 2, 0x0C00)
  end
end

function T.together_a_door_takes_both_and_the_scene_starts_in_both()
  local w = pair(6, 9)
  assert(w.a.real_gate == 0 and w.a.keys_off == 0, "together, auto, partner on the screen: nothing held")
  floor(w.envB)
  -- A walks into the door: the field locks the controls and A stands on the door tile (no script)
  local dw = SB1 + follow.SB1_DYNAMIC
  w.envA.mem.write8(dw, 1); w.envA.mem.write8(dw + 1, 0); w.envA.mem.write8(dw + 2, 7)
  w.envA.mem.write8(LOCK, 1); w.frames(1)
  F.place_player(w.envA, 0, 9, 5, 8, 2); w.frames(3)
  assert(w.a.follow and w.a.follow.g == 1 and w.a.lead, "A's crossing is noted")
  assert(w.envB.scenes == 1, "B's game runs the follow script")
  -- applymovement PLAYER, moves; waitmovement 0; warp 1 0 1; end; moves: two steps to the door, face up, end
  local m, base = w.envB.mem, mailbox.ADDR + mailbox.OFF.FOLLOW
  assert(m.read8(base) == 0x4F and m.read16(base + 1) == 0xFF and m.read32(base + 3) == base + 19 and m.read8(base + 7) == 0x51)
  assert(m.readRange(base + 10, 9) == follow.warp_script({ g = 1, m = 0, w = 1, x = 0, y = 0 }), "warp 1 0 1")
  local K = syms.const
  local a, b = m.read8(base + 19), m.read8(base + 20)
  assert((a == K.WALK_UP and b == K.WALK_LEFT) or (a == K.WALK_LEFT and b == K.WALK_UP), a .. " " .. b)
  assert(m.read8(base + 21) == K.FACE_UP and m.read8(base + 22) == 0xFE)
  assert(m.read8(dw + 2) == 7, "B gets A's dynamic warp")
  -- A arrives first and loads: held on the far side
  arrive(w.envA, 1, 0, 8, 8); w.frames(3)
  w.envA.mem.write8(LOCK, 0); w.frames(2)
  assert(w.a.wait and w.a.wait.locked and w.envA.mem.read8(LOCK) == 1, "A waits for B, held")
  -- the house's ON_FRAME scene fires in A (the frame the controls came back): stopped (B is not here: the gate)
  assert(not F.field_start(w.envA, MOM), "a story scene never starts alone")
  w.frames(20)
  assert(w.envA.scenes == nil and w.envA.mem.read8(LOCK) == 1, "A still waits for B")
  -- B arrives: A is let go; the scene fires in both (stopped in both), the host's request counts, it starts in both
  arrive(w.envB, 1, 0, 8, 8); w.frames(3)
  w.envB.mem.write8(LOCK, 0); w.frames(2)
  assert(w.a.wait == nil and w.envA.mem.read8(LOCK) == 0, "B is here")
  assert(not F.field_start(w.envA, MOM) and not F.field_start(w.envB, MOM))
  w.frames(8)
  assert(w.envA.scenes == 1 and w.envB.scenes == 2, "the scene started in both")
  assert(w.envA.mem.read32(mailbox.ADDR + mailbox.OFF.SCENE_GO) == MOM)
  assert(w.a.wait == nil and w.a.scene.state == "shared" and w.b.scene.state == "shared", "a shared scene: boxes advance in both")
  assert(w.a.held_start and w.b.held_start, "start frames recorded")
end

function T.the_first_across_waits_as_long_as_it_takes()
  local w = pair(6, 9)
  w.envA.mem.write8(LOCK, 1); w.frames(1)
  F.place_player(w.envA, 0, 9, 5, 8, 2)
  w.envB.mem.write8(LOCK, 1) -- B is busy (a menu): it does not follow at once
  w.frames(3)
  arrive(w.envA, 1, 0, 8, 8); w.frames(2)
  w.envA.mem.write8(LOCK, 0); w.frames(2)
  assert(w.a.wait and w.a.wait.locked)
  w.frames(1000)
  assert(w.a.wait and w.envA.mem.read8(LOCK) == 1 and w.b.follow_in and w.envB.scenes == nil, "no timeout: A still waits")
  w.envB.mem.write8(LOCK, 0); w.frames(3)
  assert(w.envB.scenes == 1, "B free: it follows")
  w.b:leave(); w.frames(5)
  assert(w.a.wait == nil and w.envA.mem.read8(LOCK) == 0, "the partner left: A is let go")
end

-- FireRed's Quest Log recap ends with A or B. A key the screen sync injects (the follower's CONTINUE, a shared box) must not reach it.
function T.no_injected_key_reaches_the_quest_log_recap()
  local was = A.gQuestLogState
  A.gQuestLogState = 0x0203ADFA
  local ok, err = pcall(function()
    local w = pair(5, 5)
    for _, st in ipairs({ 2, 3 }) do
      w.envA.mem.write8(A.gQuestLogState, st)
      w.envA.held = 0
      w.a.screen:_press(1, 0); w.a:on_keys_read()
      assert(w.envA.held == 0, "no injected A in the recap")
    end
    w.envA.mem.write8(A.gQuestLogState, 0)
    w.a.screen:_press(1, 0); w.a:on_keys_read()
    assert(w.envA.held & 1 == 1, "outside the recap the injection goes through")
  end)
  A.gQuestLogState = was
  assert(ok, err)
end

function T.auto_holds_a_story_door_until_the_partner_is_on_the_screen()
  local w = pair(5, 15) -- near (the gate is open) but below the screen
  assert(w.a.real_gate == 0 and w.a.keys_off == 64, "UP into the story door is held")
  w.envA.held = 64; w.a:on_keys_read(); w.frames(3)
  assert(w.envA.notices[#w.envA.notices] == string.format(require("lib.strings").get("note.wait_screen"), "Player 2"), w.envA.notices[#w.envA.notices])
  assert(w.a.invite_out and not w.a.invite_out.ask and w.b.invite_in, "the partner is invited")
  F.place_player(w.envB, 0, 9, 5, 13, 2); w.frames(4)
  assert(w.a.keys_off == 0, "on the screen: the door is open")
end

function T.path_finds_the_way_around()
  local env = F.rom_env()
  local wall = {}
  for x = -7, 8 do wall[x .. ",5"] = true end
  wall["2,3"] = true -- the target itself may be solid (a warp tile)
  floor(env, wall)
  local d = follow.path(env.mem, 2, 7, 2, 3, {}, 40)
  assert(d and #d == 18, d and #d)
  local x, y = 2, 7
  for _, dir in ipairs(d) do
    x, y = x + follow.STEP[dir][1], y + follow.STEP[dir][2]
    assert(not wall[x .. "," .. y] or (x == 2 and y == 3), "through a wall at " .. x .. "," .. y)
  end
  assert(x == 2 and y == 3)
  assert(follow.path(env.mem, 2, 7, 2, 3, {}, 10) == nil, "too far: no walk")
  assert(#follow.path(env.mem, 0, 0, 2, 0, { ["1,0"] = true }, 40) == 4, "around an object")
  assert(#follow.path(env.mem, 1, 1, 1, 1, {}, 40) == 0, "already there")
end

-- A trigger whose script would only free the player now (Celadon's, before the Game Corner: with the badge it is `release; end`)
-- stops nobody: the stub's list leaves it out for as long as that is certain, read again on every frame
local BADGE, CORNER = 0x823, 0x08F17100
local function corner(env)
  local m = env.mem
  -- checkflag BADGE; goto_if eq +14; setvar INTRO 5 (the scene); end; (+14) release; end
  local to = CORNER + 15
  for i, b in ipairs({ 0x2B, BADGE & 0xFF, BADGE >> 8, 0x06, 0x01, to & 0xFF, (to >> 8) & 0xFF, (to >> 16) & 0xFF, to >> 24,
      0x16, 0x92, 0x40, 0x05, 0x00, 0x02, 0x6C, 0x02 }) do m.write8(CORNER + i - 1, b) end
  local ev, coords = 0x08F14000, 0x08F14040
  m.write8(ev + 2, 1); m.write32(ev + 12, coords)
  m.write16(coords + 6, 0x4000 + INTRO); m.write32(coords + 12, CORNER)
end

function T.a_trigger_that_would_do_nothing_now_stops_no_lone_player()
  local w = pair(6, 9)
  corner(w.envA); corner(w.envB)
  F.place_player(w.envB, 2, 0, 3, 3, 2); w.frames(40) -- the partner far away
  local function stopped()
    local started = F.field_start(w.envA, CORNER)
    w.envA.mem.write8(LOCK, 0); w.envA.mem.write8(STATUS, 2)
    return not started
  end
  assert(stopped(), "no badge: the scene waits for both")
  F.set_flag(w.envA, BADGE); w.frames(1) -- the very next frame, not at the next reading of the map
  assert(not stopped(), "with the badge the script only frees the player: it runs")
  F.clear_flag(w.envA, BADGE); w.frames(1)
  assert(stopped(), "the flag cleared again: held again")
end

function T.idle_is_only_what_surely_changes_nothing()
  local env = F.rom_env()
  local m, P, END = env.mem, 0x08F17000, 0x08F17080
  local flags, vars = {}, {}
  local function flag(id) return flags[id] end
  local function var(i) return vars[i] end
  local function idle(bytes)
    for i, b in ipairs(bytes) do m.write8(P + i - 1, b) end
    return follow.idle(m, P, var, flag)
  end
  m.write8(END, 0x6C); m.write8(END + 1, 0x02) -- release; end
  local a = { END & 0xFF, (END >> 8) & 0xFF, (END >> 16) & 0xFF, END >> 24 }
  local function on(cond, ...) -- the test's bytes, then goto_if cond END, then msgbox-ish loadword
    local t = { ... }
    for _, b in ipairs({ 0x06, cond, a[1], a[2], a[3], a[4], 0x0F, 0, 0, 0, 0, 0, 0x02 }) do t[#t + 1] = b end
    return idle(t)
  end
  assert(idle({ 0x02 }) and idle({ 0x6A, 0x6C, 0x02 }) and idle({ 0x69, 0x6B, 0x02 }), "frees the player and ends")
  assert(idle({ 0x05, a[1], a[2], a[3], a[4] }), "goto")
  assert(idle({ 0x04, a[1], a[2], a[3], a[4], 0x02 }) == true, "call of release; end")
  flags[0x23] = 1
  assert(on(1, 0x2B, 0x23, 0x00), "the flag is set")
  flags[0x23] = 0
  assert(not on(1, 0x2B, 0x23, 0x00), "not set: the other way shows text")
  assert(on(0, 0x2B, 0x23, 0x00), "goto_if unset")
  flags[0x23] = nil
  assert(not on(1, 0x2B, 0x23, 0x00) and not on(0, 0x2B, 0x23, 0x00), "a flag that cannot be read")
  vars[0x50] = 3
  assert(on(1, 0x21, 0x50, 0x40, 0x03, 0x00) and not on(1, 0x21, 0x50, 0x40, 0x04, 0x00), "a var")
  assert(not on(1, 0x21, 0x0D, 0x80, 0x00, 0x00), "a special var: not known before the script runs")
  assert(not on(1), "no comparison made yet: not known")
  for _, bytes in ipairs({ { 0x29, 0x00, 0x01, 0x02 }, { 0x2A, 0x00, 0x01, 0x02 }, { 0x16, 0x92, 0x40, 0x05, 0x00, 0x02 },
      { 0x25, 0x00, 0x00, 0x02 }, { 0x39, 0, 0, 0, 0, 0, 0, 0, 0x02 }, { 0x4F, 0, 0, 0, 0, 0, 0, 0x02 }, { 0x09, 0x02, 0x02 },
      { 0x5C, 0, 0 }, { 0x44, 0, 0, 0, 0, 0x02 }, { 0x28, 1, 0, 0x02 }, { 0xFF } }) do
    assert(not idle(bytes), "a command with an effect: " .. bytes[1])
  end
  assert(not idle({ 0x03 }), "a return with nowhere to go")
  assert(not idle({ 0x05, 0x00, 0x70, 0xF1, 0x08 }), "a loop")
  assert(not follow.idle(m, 0, var, flag), "not in the ROM")
end

-- An in-game trade: `setvar VAR_0x8004 6; special ChooseSendDaycareMon; waitstate; compare VAR_0x8004 6; goto_if >= <no>`. The special
-- answers in the var, so what the script put there before is no longer known: with the trade's own number 6 or more the reader took
-- only the way of whoever chose nobody, and the trade was no scene of both (Radical Red's Route 11: one player alone got it).
function T.a_special_may_change_the_scripts_own_vars()
  local env = F.rom_env()
  local m = env.mem
  local function put(a, bytes) for i, b in ipairs(bytes) do m.write8(a + i - 1, b) end end
  local function flag() return 0 end
  for _, number in ipairs({ 4, 6 }) do
    for _, call in ipairs({ { 0x25, 0x9F, 0x00, 0x27 }, { 0x26, 0x0D, 0x80, 0xFC, 0x00 }, { 0x23, 0x01, 0x00, 0x00, 0x08 } }) do
      local code = { 0x16, 0x04, 0x80, number, 0x00 }
      for _, b in ipairs(call) do code[#code + 1] = b end
      for _, b in ipairs({ 0x21, 0x04, 0x80, 0x06, 0x00, 0x06, 0x04, 0x00, 0x71, 0xF1, 0x08, 0x29, 0x51, 0x00, 0x02 }) do code[#code + 1] = b end
      put(0x08F17000, code)
      put(0x08F17100, { 0x02 })
      assert(follow.story_write(m, 0x08F17000, var(env), flag), "number " .. number .. ", command " .. call[1])
    end
  end
  -- nothing called in between: the script's own number is known
  put(0x08F17000, { 0x16, 0x04, 0x80, 6, 0, 0x21, 0x04, 0x80, 6, 0, 0x06, 0x04, 0x00, 0x71, 0xF1, 0x08, 0x29, 0x51, 0x00, 0x02 })
  assert(not follow.story_write(m, 0x08F17000, var(env), flag))
end

function T.story_write_reads_what_a_script_would_write()
  local env = F.rom_env()
  local m = env.mem
  local function put(a, bytes) for i, b in ipairs(bytes) do m.write8(a + i - 1, b) end end
  local flags = {}
  local function flag(id) return flags[id] end
  put(0x08F17000, { 0x16, 0x92, 0x40, 0x05, 0x00, 0x02 }) -- setvar VAR_LITTLEROOT_INTRO_STATE 5; end
  F.set_var(env, INTRO, 3)
  assert(follow.story_write(m, 0x08F17000, var(env), flag), "3 -> 5: the story moves")
  F.set_var(env, INTRO, 5)
  assert(not follow.story_write(m, 0x08F17000, var(env), flag), "already 5: nothing changes")
  put(0x08F17010, { 0x16, 0x89, 0x40, 0x01, 0x00, 0x02 }) -- a var each game keeps: not story
  assert(not follow.story_write(m, 0x08F17010, var(env), flag))
  -- checkflag 0x51; goto_if_set <end>; setvar INTRO 6; end
  put(0x08F17020, { 0x2B, 0x51, 0x00, 0x06, 0x01, 0x30, 0x70, 0xF1, 0x08, 0x16, 0x92, 0x40, 0x06, 0x00, 0x02 })
  put(0x08F17030, { 0x02 })
  flags[0x51] = 1
  assert(not follow.story_write(m, 0x08F17020, var(env), flag), "flag set: the view-only way")
  flags[0x51] = 0
  assert(follow.story_write(m, 0x08F17020, var(env), flag), "flag clear: it writes")
  flags[0x51] = nil
  assert(follow.story_write(m, 0x08F17020, var(env), flag), "unknown: either way")
end

function T.not_together_the_door_is_held_and_the_partner_invited()
  local w = pair(4, 18)
  assert(w.a.real_gate == 1 and w.a.keys_off == 64, "UP into the story door is taken off the keys")
  w.envA.held = 64; w.a:on_keys_read()
  assert(w.envA.held == 0, "the press does not reach the game")
  w.frames(3)
  assert(w.a.invite_out and not w.a.invite_out.ask and w.b.invite_in, "the partner is invited")
  assert(w.envA.notices[#w.envA.notices] == require("lib.strings").get("note.together_on"))
  -- no story behind the door (intro state past it): the door is free
  F.set_var(w.envA, INTRO, 7); w.frames(1)
  assert(w.a.keys_off == 0)
end

function T.a_story_door_into_the_partners_map_is_never_held()
  local w = pair(4, 18)
  assert(w.a.keys_off == 64, "B on this map, far: held")
  F.place_player(w.envB, 1, 0, 8, 8, 2); w.frames(4)
  assert(w.a.real_gate == 1 and w.a.keys_off == 0, "B is behind the door: A may catch up")
  w.a.pair.rules = { story_follow = "ask" }; w.frames(4)
  assert(w.a.keys_off == 0, "ask: no Go needed to catch up")
  F.place_player(w.envB, 2, 0, 3, 3, 2); w.frames(4)
  assert(w.a.keys_off == 64, "B elsewhere: going on without them is held")
end

-- The S.S. Anne's pier: the partner is behind the scene's map, not on it. That map has a door to theirs, so it is the way to them
function T.a_story_door_into_a_map_that_leads_to_the_partner_is_never_held()
  local w = pair(4, 18)
  F.place_player(w.envB, 2, 0, 3, 3, 2); w.frames(4)
  assert(w.a.keys_off == 64, "the house has no door to B's map: held")
  local m, hev, hw = w.envA.mem, 0x08F14200, 0x08F14228 -- the house's second warp: (1,8) -> 2:0 #0
  m.write8(hev + 1, 2); m.write16(hw, 1); m.write16(hw + 2, 8); m.write8(hw + 5, 0); m.write8(hw + 6, 0); m.write8(hw + 7, 2)
  w.frames(4)
  assert(w.a.real_gate == 1 and w.a.keys_off == 0, "now it has one: A may go to B")
  w.a.pair.rules = { story_follow = "ask" }; w.frames(4)
  assert(w.a.keys_off == 0, "ask: the same")
  F.place_player(w.envB, 0, 9, 18, 18, 2); w.frames(4)
  assert(w.a.keys_off == 64, "B back on this map, far: going on without them is held")
  assert(not w.a:_reaches({ group = 0, map = 9 }, { g = 1, m = 0, quiet = true }, { group = 2, map = 0 }), "a quiet arrival changes the story at once")
end

-- The house's second warp, (1,8) -> 2:0, with B on that map: the house is now the map between the two
local function through_the_house()
  local w = pair(4, 18)
  local m, hev, hw = w.envA.mem, 0x08F14200, 0x08F14228
  m.write8(hev + 1, 2); m.write16(hw, 1); m.write16(hw + 2, 8); m.write8(hw + 5, 0); m.write8(hw + 6, 0); m.write8(hw + 7, 2)
  F.place_player(w.envB, 2, 0, 3, 3, 2); w.frames(4)
  assert(w.a.keys_off == 0, "open toward B")
  return w
end

-- A map with both a scene and an arrival script that writes the story: the scene waits for the partner, the arrival script cannot
function T.a_story_door_through_a_map_whose_arrival_writes_the_story_is_held()
  local w = through_the_house()
  local m, p = w.envA.mem, 0x08F17040
  for i, b in ipairs({ 0x16, 0x92, 0x40, 0x05, 0x00, 0x02 }) do m.write8(p + i - 1, b) end -- setvar INTRO 5; end
  m.write8(0x08F14101 + 5, 3) -- ON_TRANSITION, after the ON_FRAME entry
  for i = 0, 3 do m.write8(0x08F14101 + 6 + i, (p >> (8 * i)) & 0xFF) end
  m.write8(0x08F14101 + 10, 0)
  w.frames(4)
  assert(w.a.keys_off == 64, "it would change the story with A alone there")
  F.place_player(w.envB, 1, 0, 8, 8, 2); w.frames(4)
  assert(w.a.keys_off == 0, "B on that map: never held")
end

-- Jagged Pass: the arrival looks for an item and writes the story when the bag has it. Without it the way is no story warp at all.
function T.an_arrival_that_looks_for_an_item_is_story_only_with_the_item()
  local w = through_the_house()
  local m, p, K = w.envA.mem, 0x08F17040, require("data.symbols").const
  local function put(at, b) for i, v in ipairs(b) do m.write8(at + i - 1, v) end end
  -- checkitem 375, 1; compare VAR_RESULT, 1; goto_if eq, p + 0x20; end ... setvar INTRO 5; end
  put(p, { 0x47, 0x77, 0x01, 0x01, 0x00, 0x21, 0x0D, 0x80, 0x01, 0x00, 0x06, 0x01, 0x60, 0x70, 0xF1, 0x08, 0x02 })
  put(p + 0x20, { 0x16, 0x92, 0x40, 0x05, 0x00, 0x02 })
  m.write8(0x08F14101 + 5, 3)
  for i = 0, 3 do m.write8(0x08F14101 + 6 + i, (p >> (8 * i)) & 0xFF) end
  m.write8(0x08F14101 + 10, 0)
  local h = follow.header(m, 1, 0)
  local function story() return follow.arrival_write(m, h, w.a:_var_reader(), w.a:_flag_reader()) end
  assert(w.a.save:bag_count(375) == 0 and story() == nil, "no item: nothing is written")
  local slot, key = w.a.save:sb1() + K.SB1_BAG + 4 * 7, m.read32(m.read32(require("data.symbols").addr.gSaveBlock2Ptr) + K.SB2_KEY)
  m.write16(slot, 375); m.write16(slot + 2, (1 ~ key) & 0xFFFF)
  assert(w.a.save:bag_count(375) == 1 and story() == p, "with it: the story moves on")
  assert(follow.arrival_write(m, h, function(i) if i < follow.ITEM then return w.a.save:var(i) end end, w.a:_flag_reader()) == p, "a bag that cannot be read: both ways")
end

function T.ask_holds_the_door_until_the_partner_accepts()
  local w = pair(6, 9)
  w.a.pair.rules = { story_follow = "ask" }; w.frames(4)
  assert(w.a.keys_off == 64 and w.b.keys_off == 0, "A is held at the door; B is not facing anything")
  w.envA.held = 64; w.a:on_keys_read(); w.frames(3)
  assert(w.a.invite_out and w.a.invite_out.ask, "asked")
  assert(w.a.view.invite.text == "Waiting for Player 2 to accept...", tostring(w.a.view.invite.text))
  local i = w.b.view.invite
  assert(i and not i.out and i.text == "Player 1 wants to go on with the story at Littleroot Town. Go on?", tostring(i and i.text))
  assert(w.b:invite_answer(true)); w.frames(3)
  assert(w.a.invite_out.ok and w.a.keys_off == 0, "accepted: the door is open")
  assert(w.b.invite_in == nil and w.b.view.invite == nil and w.a.view.invite == nil)
  -- through the door: both go, the invitation ends as "start" (no "walked away")
  w.envA.mem.write8(LOCK, 1); w.frames(1)
  F.place_player(w.envA, 0, 9, 5, 8, 2); w.frames(3)
  assert(w.envB.scenes == 1, "B follows")
  arrive(w.envA, 1, 0, 8, 8); w.frames(3)
  assert(w.a.invite_out == nil and not w.envA.notices[#w.envA.notices]:find("walked away"))
end


-- The map proper is the layout's width and height; the live grid's border and a connection's rows are not in it
function T.in_map_is_the_layouts_own_size()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 4, 2, 4, 0); F.world(env)
  local m, h = env.mem, 0x08F11200 -- the fake world's Littleroot header: a 20 x 20 layout
  m.write32(h, 0x08F11240); m.write32(0x08F11240, 20); m.write32(0x08F11244, 20)
  local w, ht = follow.map_size(m, h)
  assert(w == 20 and ht == 20)
  assert(follow.in_map(m, h, 0, 0) and follow.in_map(m, h, 19, 19), "the corners are inside")
  assert(not follow.in_map(m, h, -1, 5) and not follow.in_map(m, h, 20, 5) and not follow.in_map(m, h, 5, -1) and not follow.in_map(m, h, 5, 20),
    "one tile past each edge is the border, not the map")
  m.write32(h, 0x02001000) -- a header with no layout in the ROM
  assert(follow.map_size(m, h) == nil and not follow.in_map(m, h, 1, 1), "unreadable: nothing is in the map")
  m.write32(h, 0x08F11240); m.write32(0x08F11240, 0)
  assert(follow.map_size(m, h) == nil, "an empty layout is no layout")
end

-- ---- the way back through a door (the leash wait) ----------------------------------------------
-- The door (5,8) as an ordinary two-way door (behaviour `b`, arriving on the house's warp 0), no story in the house, leash on
local function leash_pair(b)
  local w = pair(6, 9)
  for _, env in ipairs({ w.envA, w.envB }) do
    local m, h = env.mem, follow.header(env.mem, 0, 9)
    local grid, lay, prim, sec = 0x02030000, 0x08F15000, 0x08F15100, 0x08F15200
    floor(env)
    m.write32(h, lay); m.write32(lay + 0x10, prim); m.write32(lay + 0x14, sec)
    m.write32(prim + 0x10, 0x08F15300); m.write32(sec + 0x10, 0x08F15400)
    m.write16(0x08F15300 + 0x12 * 2, b or 0x69)
    m.write16(grid + ((8 + 7) * 20 + 5 + 7) * 2, 0x12)
    m.write8(0x08F14020 + 5, 0) -- the door arrives on the house's warp 0, the mat back to Littleroot
    F.set_var(env, INTRO, 0)
  end
  w.a.pair.rules, w.b.pair.rules = { leash_tiles = 3 }, { leash_tiles = 3 }
  w.frames(4)
  function w.keys(n) -- the game reads its keys once a frame
    for _ = 1, n do w.a:on_keys_read(); w.frames(1) end
  end
  return w
end

-- A takes the door and is held in the house; B is busy (a menu) unless b_free
local function through(w)
  w.envB.mem.write8(LOCK, 1)
  w.envA.mem.write8(LOCK, 1); w.frames(1)
  F.place_player(w.envA, 0, 9, 5, 8, 2); w.frames(3)
  arrive(w.envA, 1, 0, 8, 8); w.frames(2)
  w.envA.mem.write8(LOCK, 0); w.frames(3)
  assert(w.a.wait and w.a.wait.locked, "A waits, held")
end

local function hold_b(w) w.envA.held = 0; w.keys(2); w.envA.held = 2; w.keys(60); w.envA.held = 0; w.keys(3) end
local function told(env, key)
  local text = string.format(require("lib.strings").get(key), "Player 2")
  for _, t in ipairs(env.notices) do if t == text then return true end end
  return false
end

function T.holding_b_goes_back_through_the_door_and_frees_both()
  local w = leash_pair()
  through(w)
  assert(told(w.envA, "note.wait_through_back"), "the notice says B")
  w.envA.held = 2; w.keys(20); w.envA.held = 0; w.keys(3)
  assert(w.a.wait and w.envA.scenes == nil, "a tap does nothing")
  hold_b(w)
  assert(w.a.wait == nil and w.envA.scenes == 1 and w.b.follow_in == nil, "A goes back, B no longer follows")
  local base = mailbox.ADDR + mailbox.OFF.FOLLOW
  assert(w.envA.mem.readRange(base, 9) == follow.warp_script({ g = 0, m = 9, w = 0xFF, x = 5, y = 9 }), "to the tile before the door")
  arrive(w.envA, 0, 9, 5, 9); w.frames(3)
  w.envA.mem.write8(LOCK, 0); w.envB.mem.write8(LOCK, 0); w.frames(10)
  assert(not (w.a.wait or w.a.follow or w.a.follow_in) and w.envA.mem.read8(LOCK) == 0, "A free")
  assert(not (w.b.wait or w.b.follow or w.b.follow_in or w.b.sb_gave) and w.envB.scenes == nil, "B free, on the same side")
end

function T.b_already_held_at_the_crossing_does_nothing()
  local w = leash_pair()
  w.envA.held = 2
  through(w)
  w.keys(200)
  assert(w.a.wait and w.envA.scenes == nil and w.b.follow_in, "B was never released")
  w.envA.held = 0; w.keys(2)
  hold_b(w)
  assert(w.a.wait == nil and w.envA.scenes == 1, "a new press counts")
end

function T.a_partner_already_on_the_way_is_waited_for()
  local w = leash_pair()
  through(w)
  w.envB.mem.write8(LOCK, 0); w.frames(3) -- B sets out before A asks
  assert(w.envB.scenes == 1 and w.b.follow)
  hold_b(w)
  assert(w.a.wait and w.envA.scenes == nil and w.a.follow_in == nil, "A stays: B is coming")
  arrive(w.envB, 1, 0, 8, 8); w.frames(3); w.envB.mem.write8(LOCK, 0); w.frames(4)
  assert(w.a.wait == nil and w.envA.mem.read8(LOCK) == 0 and not w.b.wait, "both in the house, free")
end

-- The other order: B agreed, then walks into the door itself before A is seen back: A goes back and follows B in again
function T.a_partner_who_agreed_and_takes_the_door_at_once_takes_the_other_along()
  local w = leash_pair()
  through(w)
  hold_b(w)
  assert(w.envA.scenes == 1 and w.b.sb_gave)
  w.envB.mem.write8(LOCK, 0); F.place_player(w.envB, 0, 9, 5, 9, 2); w.frames(2)
  w.envB.mem.write8(LOCK, 1); w.frames(1); F.place_player(w.envB, 0, 9, 5, 8, 2); w.frames(3)
  assert(w.b.lead and w.a.follow_in, "B's crossing takes A, still on the way back")
  arrive(w.envB, 1, 0, 8, 8); w.frames(2); w.envB.mem.write8(LOCK, 0)
  arrive(w.envA, 0, 9, 5, 9); w.frames(3); w.envA.mem.write8(LOCK, 0); w.frames(4)
  assert(w.envA.scenes == 2, "A follows B")
  arrive(w.envA, 1, 0, 8, 8); w.frames(3); w.envA.mem.write8(LOCK, 0); w.frames(5)
  assert(not (w.a.wait or w.a.follow or w.b.wait or w.b.follow), "both in the house")
  assert(w.envA.mem.read8(LOCK) == 0 and w.envB.mem.read8(LOCK) == 0, "both free")
end

-- B is already going in on their own (on the door tile, the field's warp running) when A asks: agreeing would swap the two
function T.a_partner_on_the_door_itself_does_not_send_the_other_out()
  local w = leash_pair()
  through(w)
  w.envB.mem.write8(LOCK, 0); F.place_player(w.envB, 0, 9, 5, 9, 2); w.envB.mem.write8(LOCK, 1); w.frames(2)
  F.place_player(w.envB, 0, 9, 5, 8, 2); w.frames(3)
  hold_b(w)
  assert(w.a.wait and w.envA.scenes == nil and w.a.follow_in == nil and not w.b.sb_gave, "A stays: B is coming in")
  arrive(w.envB, 1, 0, 8, 8); w.frames(3); w.envB.mem.write8(LOCK, 0); w.frames(4)
  assert(w.a.wait == nil and w.envA.mem.read8(LOCK) == 0, "both in the house, free")
end

-- "They are coming back" is forgotten once it cannot be true: a save loaded here, or the partner seen on a third map
function T.a_return_that_never_happens_is_forgotten()
  local w = leash_pair()
  through(w)
  hold_b(w)
  assert(w.b.sb_gave)
  w.b:_cp_forget()
  assert(not w.b.sb_gave, "forgotten with the loaded save")
  w = leash_pair()
  through(w)
  hold_b(w)
  w.frames(3)
  assert(w.b.sb_gave, "kept while the partner still is behind the door")
  arrive(w.envA, 1, 1, 4, 4); w.frames(4)
  assert(not w.b.sb_gave, "forgotten: the partner went somewhere else")
end

local function nothing_to_hold(w, why)
  assert(told(w.envA, "note.wait_through") and not told(w.envA, "note.wait_through_back"), why .. ": the plain notice")
  hold_b(w)
  assert(w.a.wait and w.a.wait.locked and w.envA.scenes == nil and w.b.follow_in, why .. ": B does nothing")
end

function T.a_partner_of_another_build_is_waited_for_as_before()
  local w = leash_pair()
  w.a.peer_bad = "build"
  through(w)
  nothing_to_hold(w, "another build")
end

function T.no_way_back_from_a_one_way_crossing_or_the_safari()
  local w = leash_pair(0x66) -- a cracked floor: a hole
  through(w)
  nothing_to_hold(w, "a hole")
  w = leash_pair()
  w.envA.mem.write8(0x08F14020 + 5, 1) -- arrives on a warp that does not lead back
  through(w)
  nothing_to_hold(w, "no door back")
  w = leash_pair()
  F.set_flag(w.envA, 0x88C)
  through(w)
  nothing_to_hold(w, "the Safari Zone")
end

function T.a_story_wait_ignores_b()
  local w = leash_pair()
  F.set_var(w.envA, INTRO, 3); F.set_var(w.envB, INTRO, 3); w.frames(2)
  w.envB.mem.write8(LOCK, 1)
  w.envA.mem.write8(LOCK, 1); w.frames(1)
  F.place_player(w.envA, 0, 9, 5, 8, 2); w.frames(3)
  w.envB.mem.write8(LOCK, 1)
  arrive(w.envA, 1, 0, 8, 8); w.frames(2); w.envA.mem.write8(LOCK, 0); w.frames(3)
  assert(w.a.wait and w.a.wait.locked and not w.a.wait.lh, "a story wait")
  nothing_to_hold(w, "story")
end

-- Both stopped at a story moment, on different maps: one sent home by a lost pair battle, whose door leads to an arrival that only
-- writes the story (Littleroot after Route 103's rival), the other at the triggers that same write takes away (Oldale's south
-- exit). Neither can reach the other: the silent arrival opens. A scene behind the door is still held.
-- "ask" is no way out: apart, the door is held as in "auto" and a Go does not open it
function T.a_silent_arrival_opens_when_both_are_stopped_on_different_maps()
  for _, rule in ipairs({ "auto", "ask" }) do
    local w = pair(4, 18)
    w.a.pair.rules = { story_follow = rule }; w.b.pair.rules = { story_follow = rule }
    F.place_player(w.envB, 2, 0, 3, 3, 2); w.frames(4)
    local box = mailbox.new(w.envB.mem)
    local function b_stopped(n)
      box:set_u32("BLOCKED_ARG", 0x081E811F); box:set_u8("BLOCKED_KIND", 2); box:set_u32("BLOCKED_COUNT", n); w.frames(4)
    end
    b_stopped(1)
    assert(w.a.invite_in and w.a.keys_off == 64, "a scene behind the door (Mom's): still held")
    w.b:_invite_clear("away"); w.frames(2)
    -- the house's arrival is now ON_TRANSITION: setvar INTRO 5; end
    for i, b in ipairs({ 0x16, 0x92, 0x40, 0x05, 0x00, 0x02 }) do w.envA.mem.write8(0x08F17040 + i - 1, b) end
    w.envA.mem.write8(0x08F14101, 3)
    for i = 0, 3 do w.envA.mem.write8(0x08F14102 + i, (0x08F17040 >> (8 * i)) & 0xFF) end
    w.frames(2)
    assert(w.a.invite_in == nil and w.a.keys_off == 64, "B is not stopped: going on without them is held")
    b_stopped(2)
    assert(w.a.invite_in and w.a.keys_off == 0, "both stopped apart: the silent arrival opens")
    F.place_player(w.envB, 0, 9, 4, 18, 2); w.frames(4)
    assert(w.a.keys_off == 64, "B on this map: B can walk over, held")
  end
end

-- Three players: A sent home, B stopped at a story moment on another map, C with either of them
function T.three_players_a_silent_arrival_opens_when_one_apart_is_stopped()
  local relay = F.trio_relay()
  local env, c, none = {}, {}, { poll = function() end }
  for i = 1, 3 do
    env[i] = F.rom_env()
    F.game_boot(env[i], 0, 9, i == 1 and 5 or 4, i == 1 and 9 or 8 + i, 2, i % 2); F.world(env[i]); maps(env[i])
    F.set_var(env[i], INTRO, 3); env[i].mem.write8(STATUS, 2)
    env[i].socket, env[i].tr_auto = relay.socket, true
    F.set_var(env[i], Coop.SAVE_VAR, 0)
    -- the house's arrival is ON_TRANSITION: setvar INTRO 5; end
    for k, b in ipairs({ 0x16, 0x92, 0x40, 0x05, 0x00, 0x02 }) do env[i].mem.write8(0x08F17040 + k - 1, b) end
    env[i].mem.write8(0x08F14101, 3)
    for k = 0, 3 do env[i].mem.write8(0x08F14102 + k, (0x08F17040 >> (8 * k)) & 0xFF) end
    c[i] = Coop.new(env[i])
  end
  local function frames(n)
    for _ = 1, n do
      for i = 1, 3 do relay.pump(c[i].sock or none) end
      for i = 1, 3 do c[i]:on_frame(); F.stub_frame(env[i]) end
    end
  end
  assert(c[1]:host("127.0.0.1", nil, 3)); frames(1)
  for i = 2, 3 do
    assert(c[i]:connect("127.0.0.1"))
    c[i].joining = { addr = "127.0.0.1", room = c[1].room }
    c[i]:install(); c[i]:send({ t = "join", room = c[1].room, seat = i - 1 }); frames(3)
  end
  frames(5)
  local box = mailbox.new(env[2].mem)
  for n, with_a in ipairs({ true, false }) do
    F.place_player(env[2], 2, 0, 3, 3, 2)
    F.place_player(env[3], with_a and 0 or 2, with_a and 9 or 0, 4, with_a and 10 or 3, 2); frames(6)
    assert(c[1].trio and c[1].invite_in == nil and c[1].keys_off == 64, "B is not stopped: held")
    box:set_u32("BLOCKED_ARG", 0x081E811F); box:set_u8("BLOCKED_KIND", 2); box:set_u32("BLOCKED_COUNT", n); frames(6)
    assert(c[1].invite_in and c[1].keys_off == 0, "B is stopped apart: the silent arrival opens")
    F.place_player(env[2], 0, 9, 4, 18, 2); frames(6)
    c[2]:_invite_clear("away"); frames(3)
  end
end

-- "ask" with both players pressing into the same door: each asking the other is the answer; nobody is left waiting
function T.ask_both_pressing_the_same_door_at_once_opens_it_in_both()
  local w = pair(5, 9)
  w.a.pair.rules = { story_follow = "ask" }; w.b.pair.rules = { story_follow = "ask" }; w.frames(4)
  assert(w.a.keys_off == 64 and w.b.keys_off == 64, "both held at the door")
  w.envA.held, w.envB.held = 64, 64
  w.a:on_keys_read(); w.b:on_keys_read(); w.frames(4)
  assert(w.a.invite_out and w.a.invite_out.ok, "A goes on")
  assert(w.b.invite_out and w.b.invite_out.ok, "B goes on")
  assert(w.a.view.invite == nil and w.b.view.invite == nil, "nobody is left waiting or asked")
end

function T.ask_walking_into_the_door_one_is_asked_about_is_the_go()
  local w = pair(5, 9)
  w.a.pair.rules = { story_follow = "ask" }; w.b.pair.rules = { story_follow = "ask" }; w.frames(4)
  w.envA.held = 64; w.a:on_keys_read(); w.envA.held = 0; w.frames(3)
  assert(w.b.view.invite and not w.b.view.invite.out, "B is asked")
  w.envB.held = 64; w.b:on_keys_read(); w.frames(4)
  assert(w.a.invite_out and w.a.invite_out.ok, "A goes on")
  assert(w.b.invite_out and w.b.invite_out.ok, "B goes on")
  assert(w.a.view.invite == nil and w.b.view.invite == nil)
end

-- two different moments asked at once: the partner's question outranks the own wait, so it can still be answered
function T.ask_the_partners_question_is_not_hidden_by_the_own_wait()
  local w = pair(5, 9)
  w.a.pair.rules = { story_follow = "ask" }; w.b.pair.rules = { story_follow = "ask" }; w.frames(4)
  w.envA.held = 64; w.a:on_keys_read(); w.envA.held = 0; w.frames(3)
  w.b:_invite_send({ group = 0, map = 9, x = 5, y = 9 }, 0x08123456, true); w.frames(3)
  local ia, ib = w.a.view.invite, w.b.view.invite
  assert(ia and not ia.out, "A still sees B's question")
  assert(ib and not ib.out, "B still sees A's question")
  assert(w.a:invite_answer(true) and w.b:invite_answer(true)); w.frames(4)
  assert(w.a.invite_out.ok and w.b.invite_out.ok, "both go on")
end

-- ---- a League put back to its start with one player inside (follow.put_back, Coop:_put_back_tick) ----
-- A stands outside at (4,18) and B in one of the League's rooms; the story var says how far the League is (1: nobody went in)
local function league(room, state, shut)
  local w = pair(4, 18)
  for _, env in ipairs({ w.envA, w.envB }) do F.league(env, INTRO, shut); F.set_var(env, INTRO, state) end
  F.place_player(w.envB, 1, room, 3, 3, 2)
  return w
end

-- Brought out within k frames: the warp's command ran and the follow names the partner's map
local function out(w, k)
  for _ = 1, k or 200 do
    w.frames(1)
    local f = w.b.follow or w.b.follow_in
    if f then return f.g == 0 and f.m == 9 and f.lh, f end
  end
  return false, nil
end

-- Taken nowhere at all in k frames
local function still(w, k)
  local _, f = out(w, k)
  return f == nil
end

-- Nothing here tells either game of a whiteout: what the rooms and the story say is enough, so a restart or a pair caught in an
-- older build is the same case
function T.inside_a_league_put_back_to_its_start_the_player_is_brought_out_to_the_partner()
  for room = 2, 4 do
    local w = league(room, 1)
    assert(out(w), "brought out of 1:" .. room)
    w.frames(6)
    assert(w.envB.scenes == 1 and w.a.follow_in == nil and w.a.follow == nil, "one warp, in the game inside only")
  end
end

function T.inside_the_first_room_the_player_is_brought_out_only_once_it_shut_behind_them()
  local w = league(1, 1, true)
  assert(out(w), "shut in, and the room's scene is due as if nobody had come")
  w = league(1, 1, false)
  assert(still(w), "just walked in ahead of the partner: the way out is open")
  w = league(1, 1, true)
  -- the room's own scene comes due under the player: the game asks the partner for it, and that request holds nobody back
  w.envB.mem.write32(A.gMapHeader, 0x08F18100); w.envB.mem.write32(A.gMapHeader + 8, 0x08F18190)
  w.b.ls_out = { s = 7, p = 0x08F18910, g = 1, m = 1, x = 3, y = 3, d = 2, state = "wait", lt = 0, walks = 0 }
  assert(out(w) and w.b.ls_out == nil, "the request is dropped")
end

-- The League going on as it should, seen from inside with the partner outside or on the way in
function T.inside_a_league_that_goes_on_nobody_is_moved()
  for _, c in ipairs({ { 1, 2 }, { 2, 2 }, { 3, 2 }, { 3, 3 }, { 4, 3 }, { 4, 0 }, { 3, 9 } }) do
    assert(still(league(c[1], c[2], true)), string.format("1:%d with the story at %d", c[1], c[2]))
  end
end

function T.put_back_moves_nobody_out_of_a_place_with_a_way_out()
  local w = league(3, 1)
  w.envB.mem.write32(0x08F18400 + 12, 0x08F12000) -- the room at the end joins another map
  assert(still(w), "a map joined to its neighbours")
  w = league(3, 1)
  w.envB.mem.write8(0x08F18450 + 7, 0); w.envB.mem.write8(0x08F18450 + 6, 9)
  assert(still(w), "a door out of the group")
  w = league(3, 1)
  w.envB.mem.write8(0x08F18450 + 7, follow.DYNAMIC); w.envB.mem.write8(0x08F18450 + 6, follow.DYNAMIC)
  assert(still(w), "a dynamic door")
  w = league(4, 1)
  w.envB.mem.write16(0x08F183A2, 1) -- the second room's scene waits for 1 too: no row of rooms told by the var
  assert(still(w), "a lone scene in the way in")
end

function T.put_back_follows_the_rules_and_the_room()
  local w = league(3, 1)
  w.a.pair.rules = { story_follow = "ask" }; w.b.pair.rules = { story_follow = "ask" }; w.frames(4)
  assert(still(w), "ask: nobody is moved without a word")
  w = league(3, 1)
  w.a.pair.rules = { free_mode = true }; w.b.pair.rules = { free_mode = true }; w.frames(4)
  assert(w.b.free and still(w), "individual: each their own League")
  w = league(3, 1)
  w.a:leave(); w.frames(8)
  assert(still(w), "no partner to go to")
  w = league(3, 1)
  F.place_player(w.envA, 1, 4, 3, 3, 2)
  assert(still(w), "the partner is shut in too")
end

-- Only with the game free: a battle, a script or the fade is waited out, and so is the save (a menu holds the controls)
function T.put_back_waits_for_the_game_to_be_free()
  local tune = require("lib.tune")
  local w = league(3, 1)
  w.envB.mem.write8(LOCK, 1); w.envB.mem.write8(STATUS, 1)
  assert(still(w), "a script, a menu or the save")
  w.envB.mem.write8(LOCK, 0); w.envB.mem.write8(STATUS, 2)
  w.envB.mem.write8(A.gMain + tune.GMAIN_INBATTLE, tune.INBATTLE_BIT); w.envB.mem.write32(A.gMain + 4, 0x08000001)
  assert(still(w), "a battle")
  w.envB.mem.write8(A.gMain + tune.GMAIN_INBATTLE, 0); w.envB.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  assert(still(w, 60), "not at once: the story may still be changing")
  assert(out(w), "then")
end

-- The Hall of Fame: the partner's whiteout put the story back while this player won the last battle. The scene of that room ends the
-- story (special GameClear): it is the end of their win, and no partner can come for it, so it plays alone
local function last_room(how, plain)
  local w = league(3, 1)
  local m, scene, names = w.envB.mem, 0x08F18940, require("lib.names")
  m.write32(names("gSpecials") + 3 * 4, names("GameClear") | 1)
  for i, b in ipairs(plain and { 0x29, 0x00, 0x01, 0x02 } or { 0x25, 0x03, 0x00, 0x02 }) do m.write8(scene + i - 1, b) end -- setflag 0x100, or special 3; end
  m.write8(0x08F18490, 2); m.write16(0x08F184A0, 0x4001); m.write16(0x08F184A2, 0); m.write32(0x08F184A4, scene) -- 1:4's, on a temp var
  if how ~= "loaded" then
    m.write8(STATUS, 1); w.frames(4)
    if how == "ours" then w.b.follow = { g0 = 1, m0 = 3, g = 1, m = 4, lh = true, go = true, at = w.b.frame } end
  end
  F.place_player(w.envB, 1, 4, 3, 3, 2); w.frames(how == "loaded" and 0 or 4)
  m.write8(STATUS, 2)
  return w
end

function T.the_hall_of_fame_of_a_won_league_plays_alone()
  local w = last_room()
  local box = w.b.box
  w.frames(4)
  assert(box:u8("GATE_CLOSED") == 1 and box:u8("LOCKSTEP") == 1, "as with any story away from the partner, until it is told apart")
  assert(still(w, 200), "not brought out")
  assert(box:u8("GATE_CLOSED") == 0 and box:u8("LOCKSTEP") == 0, "the room's scene waits for nobody")
  assert(w.a.box:u8("GATE_CLOSED") == 1 and w.a.box:u8("LOCKSTEP") == 1, "the partner's game: as before")
  F.place_player(w.envB, 1, 3, 3, 3, 2); w.frames(4)
  assert(box:u8("GATE_CLOSED") == 1 and box:u8("LOCKSTEP") == 1, "that room only")
  w = last_room()
  assert(still(w, 200) and out(w, 1200), "a scene that never came: brought out in the end")
end

-- A save made there, or a pair locked there by an older build: how the player came is not known any more
function T.the_hall_of_fame_plays_alone_after_a_restart_too()
  local w = last_room("loaded")
  assert(still(w, 200) and w.b.box:u8("GATE_CLOSED") == 0 and w.b.box:u8("LOCKSTEP") == 0, "the win is kept")
end

function T.no_other_scene_of_a_league_put_back_plays_alone()
  assert(out(last_room(nil, true)), "a scene on a temp var that does not end the story (the Champion's), though a script led there")
  assert(out(last_room("ours")), "taken there by our own warp to the partner")
end

-- "ask": nobody is moved, so the Menu's "Go to my partner" is offered, with the leash off too
local function asks(room, state)
  local w = league(room, state, true)
  w.a.pair.rules = { story_follow = "ask" }; w.b.pair.rules = { story_follow = "ask" }; w.frames(4)
  return w
end

function T.ask_offers_the_way_out_in_the_menu()
  local w = asks(3, 1)
  assert(w.b:leash_view() == nil, "not at once")
  local rev = w.b.leash_rev
  assert(still(w), "nobody is moved")
  assert(w.b:leash_view().far == true and w.b.leash_rev == rev + 1 and w.a:leash_view() == nil, "offered to the one inside, told once")
  w.envB.mem.write8(LOCK, 1); w.envB.mem.write8(STATUS, 1); w.frames(200)
  assert(w.b:leash_view().far == true, "a menu open keeps the offer")
  w.envB.mem.write8(LOCK, 0); w.envB.mem.write8(STATUS, 2)
  w.b.ls_out = { s = 7, p = 0x08F18910, g = 1, m = 3, x = 3, y = 3, d = 2, state = "wait", lt = 0, walks = 0 }
  assert(w.b:go_partner() and w.b.ls_out == nil, "pressed: a request of this game's does not hold it")
  assert(out(w), "brought out")
  F.place_player(w.envB, 0, 9, 4, 18, 2); w.b.follow = nil; w.frames(4)
  assert(w.b:leash_view() == nil and not w.b:go_partner(), "outside: nothing offered, and refused with the leash off")
  w = asks(3, 1)
  assert(still(w) and w.b.shut_in)
  w.envB.mem.write8(LOCK, 1); w.envB.mem.write8(STATUS, 1) -- the rule is changed with the menu still open
  w.a:set_rule("story_follow", "auto"); w.b:set_rule("story_follow", "auto"); w.frames(4)
  assert(w.b:leash_view() == nil, "no longer under ask: the offer goes at once")
end

function T.ask_offers_nothing_in_a_league_that_goes_on()
  local w = asks(3, 2)
  assert(still(w) and w.b:leash_view() == nil and not w.b:go_partner(), "the story is further on")
  w = asks(3, 1)
  assert(still(w) and w.b.shut_in)
  F.set_var(w.envA, INTRO, 2); F.set_var(w.envB, INTRO, 2)
  assert(not w.b:go_partner(), "the story moved on: refused at once")
  w.frames(200)
  assert(w.b:leash_view() == nil, "and the offer goes")
end

-- Two things at once: whatever began first goes on, and one warp at most
function T.put_back_gives_way_to_a_crossing_already_asked()
  local w = league(3, 1)
  w.frames(60)
  w.a:send({ t = "sf", g0 = 0, m0 = 9, g = 0, m = 9, w = 0xFF, x = 4, y = 18, dw = ("\0"):rep(8), ew = ("\0"):rep(8), lh = true })
  local seen = 0
  for _ = 1, 300 do w.frames(1); if w.b.follow_in then seen = seen + 1 end end
  assert(w.envB.scenes <= 1, "one warp")
  w = league(3, 1)
  w.frames(85)
  F.place_player(w.envA, 1, 1, 3, 3, 2) -- the partner walks in as the wait ends: to where they are now, not to where they were
  local f
  for _ = 1, 300 do w.frames(1); f = w.b.follow or w.b.follow_in; if f then break end end
  assert(f and f.g == 1 and f.m == 1, "to the first room")
end

-- ---- the title won alone becomes a joint save (Coop:_lone_tick) ----
local CTX, CLEAR = require("lib.names")("sGlobalScriptContext"), require("data.flags").named.FLAG_SYS_GAME_CLEAR
local STAND, SCENE = mailbox.ADDR + mailbox.OFF.UI_SCRIPT, 0x08F18940

-- B in the Hall of Fame, playing alone, its script in the fade before the special; both games at joint save n, A outside
local function title_alone(n)
  local w = last_room()
  for _, env in ipairs({ w.envA, w.envB }) do F.set_var(env, Coop.SAVE_VAR, n); env.tr_auto = true end
  assert(still(w, 200) and w.b.at_map.alone)
  local m = w.envB.mem
  m.write32(CTX + 8, SCENE); m.write8(STATUS, 0); m.write8(LOCK, 1); w.frames(1)
  return w
end

-- The fade is over: the script reads its next command. true when it is the special
local function fade_over(w)
  local m = w.envB.mem
  if m.read32(CTX + 8) == SCENE then return true end
  assert(m.read32(CTX + 8) == STAND)
  m.write32(CTX + 8, STAND + 1); m.write8(STATUS, 1)
  return false
end

-- Frames until the parked script goes on (nil: not in k)
local function goes_on(w, k, each)
  local m = w.envB.mem
  for t = 1, k do
    if each then each(t) end
    w.frames(1)
    if m.read8(STATUS) == 0 then
      local to = 0
      for i = 3, 0, -1 do to = to << 8 | m.read8(STAND + Coop.STAND_GOTO + i) end
      assert(to == SCENE, "to the special it was parked before")
      return t
    end
  end
end

function T.the_title_won_alone_is_a_joint_save_with_the_title_in_both()
  local w = title_alone(3)
  assert(not fade_over(w), "the save waits for the partner")
  local at_save
  assert(goes_on(w, 900, function() if (w.envA.saves or 0) > 0 and not at_save then at_save = F.flag(w.envA, CLEAR) end end), "it goes on")
  w.frames(60)
  assert(w.envA.saves == 1 and F.flag(w.envA, CLEAR) == 1, "the partner saved")
  assert(F.var(w.envA, Coop.SAVE_VAR) == 4 and F.var(w.envB, Coop.SAVE_VAR) == 4, "both under the same new number")
  if at_save then assert(at_save == 1, "with the title already in") end
  assert(F.flag(w.envB, CLEAR) == 0 and w.b.end_n == 4, "the special sets this game's own title, and its save is still to come")
  w.envB.mem.write16(A.gSaveAttemptStatus, 1); w.frames(4)
  assert(w.b.end_n == nil and w.a.peer_n == 4 and w.b.native_save == nil and not w.b.must_reload)
end

-- No joint save to go back to: nothing takes the partner anywhere, and their save file is not written for them
function T.the_title_won_alone_by_two_who_never_saved_together_saves_nothing_for_the_partner()
  local w = title_alone(0)
  assert(fade_over(w), "not parked")
  w.frames(300)
  assert((w.envA.saves or 0) == 0 and F.var(w.envA, Coop.SAVE_VAR) == 0 and F.var(w.envB, Coop.SAVE_VAR) == 0)
end

function T.the_title_won_alone_waits_for_a_busy_partner_and_not_for_ever()
  local w = title_alone(3)
  w.envA.mem.write8(LOCK, 1); w.envA.mem.write8(STATUS, 1) -- the partner in a menu, a talk
  fade_over(w)
  assert(not goes_on(w, 1500) and (w.envA.saves or 0) == 0, "waited for")
  w.envA.mem.write8(LOCK, 0); w.envA.mem.write8(STATUS, 2)
  assert(goes_on(w, 900), "free again")
  w.frames(60)
  assert(w.envA.saves == 1 and F.var(w.envA, Coop.SAVE_VAR) == 4 and F.var(w.envB, Coop.SAVE_VAR) == 4, "together")
  w = title_alone(3)
  w.envA.mem.write8(LOCK, 1); w.envA.mem.write8(STATUS, 1)
  fade_over(w)
  assert(goes_on(w, Coop.LONE_WAIT + 1300), "never free: this player's game goes on")
  assert((w.envA.saves or 0) == 0 and F.var(w.envA, Coop.SAVE_VAR) == 3 and F.var(w.envB, Coop.SAVE_VAR) == 4, "its save is under a number of its own")
  w.frames(10)
  assert(w.a.peer_n == 3, "not told while nobody knows that it was made")
  assert(w.b.lone_end == nil and w.b.native_save == nil)
end

function T.the_title_won_alone_with_the_partner_gone_waits_the_grace_only()
  local w = title_alone(3)
  w.envA.mem.write8(LOCK, 1); w.envA.mem.write8(STATUS, 1)
  fade_over(w); w.frames(30)
  w.a:leave()
  local t = goes_on(w, 3000)
  assert(t and t < Coop.LONE_WAIT and F.var(w.envB, Coop.SAVE_VAR) == 3, "alone after the grace")
  w = title_alone(3)
  w.envB.mem.write32(CTX + 8, 0x08F18950); w.frames(3) -- another script took its place: nothing is left parked
  assert(w.b.lone_end == nil)
end

-- The partner's game closes during the wait and goes on from its save: no joint save can be made with this game until it is loaded
-- too, so there is nothing left to wait for
function T.the_title_won_alone_does_not_wait_for_a_partner_whose_game_was_loaded_again()
  local w = title_alone(3)
  local m = w.envA.mem
  m.write8(LOCK, 1); m.write8(STATUS, 1)
  fade_over(w); w.frames(100)
  m.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0); m.write8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE, 0) -- reset: its title screen
  m.write32(A.gMain, A.CB1_Overworld | 1); m.write8(LOCK, 0); m.write32(A.gMain + 4, 0)
  assert(not goes_on(w, 120), "it may be back in a moment")
  m.write32(A.gMain + 4, A.CB2_Overworld | 1); m.write8(STATUS, 2) -- CONTINUE
  local t = goes_on(w, 6000)
  assert(w.b.must_reload, "this game is told to load its save (the last joint one)")
  assert(t and t < 200, "went on after " .. tostring(t))
  assert(F.var(w.envA, Coop.SAVE_VAR) == 3 and (w.envA.saves or 0) == 0, "nothing saved for the partner")
end

-- The partner loses the line or closes the room and is back within the grace: asked again, and both save
function T.the_title_won_alone_asks_again_a_partner_who_comes_back()
  local w = title_alone(3)
  w.envA.mem.write8(LOCK, 1); w.envA.mem.write8(STATUS, 1)
  fade_over(w); w.frames(50)
  w.a:leave()
  assert(not goes_on(w, 200), "the grace")
  assert(w.a:join(w.b.room, "127.0.0.1")); w.frames(60)
  w.envA.mem.write8(LOCK, 0); w.envA.mem.write8(STATUS, 2)
  assert(goes_on(w, 900), "it goes on"); w.frames(60)
  assert(w.envA.saves == 1 and F.flag(w.envA, CLEAR) == 1, "the partner saved, with the title")
  assert(F.var(w.envA, Coop.SAVE_VAR) == 4 and F.var(w.envB, Coop.SAVE_VAR) == 4)
end

-- The partner's own save, asked from its menu while this game is parked, is that same joint save
function T.the_title_won_alone_joins_the_save_the_partner_asks_for()
  local w = title_alone(3)
  local ma = w.envA.mem
  ma.write8(LOCK, 1); ma.write8(STATUS, 1) -- the partner is in its own save questions
  fade_over(w); w.frames(200)
  local at = mailbox.ADDR + mailbox.OFF.SV_STATE
  ma.write8(at, mailbox.SV.ASK)
  assert(goes_on(w, 900), "it goes on with it")
  w.frames(60)
  assert(F.var(w.envA, Coop.SAVE_VAR) == F.var(w.envB, Coop.SAVE_VAR) and F.var(w.envB, Coop.SAVE_VAR) > 3)
end

-- ---- a partner busy for over a minute: the title is saved alone, and what the partner plays meanwhile stays ----
local MAGIC_AT = mailbox.ADDR + mailbox.OFF.MAGIC

-- B's game is reset (its title screen) and goes on from its save, whose joint number is n
local function winner_back(w, n, between)
  local m = w.envB.mem
  m.write32(MAGIC_AT, 0); m.write8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE, 0); m.write8(mailbox.ADDR + mailbox.OFF.TR_UI, 0)
  m.write32(A.gMain, A.CB1_Overworld | 1); m.write8(LOCK, 0); m.write32(A.gMain + 4, 0)
  w.frames(60)
  if between then between() end
  F.set_var(w.envB, Coop.SAVE_VAR, n)
  F.place_player(w.envB, 3, 1, 5, 5, 2) -- home
  m.write32(A.gMain + 4, A.CB2_Overworld | 1); m.write8(STATUS, 2)
  w.envB.tr_auto = true
end

local function busy(w, on)
  w.envA.mem.write8(LOCK, on and 1 or 0); w.envA.mem.write8(STATUS, on and 1 or 2)
end

-- A is busy until B's game has gone on by itself; `cut`: B's game is cut before its save
local function finished_alone(cut)
  local w = title_alone(3)
  busy(w, true)
  fade_over(w)
  assert(goes_on(w, Coop.LONE_WAIT + 1300), "the winner is not kept for ever")
  assert(F.var(w.envA, Coop.SAVE_VAR) == 3 and (w.envA.saves or 0) == 0, "the partner has saved nothing")
  w.envB.mem.write8(LOCK, 1); w.envB.mem.write32(A.gMain + 4, 0x08000001) -- the Hall of Fame and the credits: no field
  w.envB.tr_auto = false -- nor a script of ours that could open
  if not cut then w.envB.mem.write16(A.gSaveAttemptStatus, 1) end
  w.frames(300)
  w.envB.mem.write32(A.gMain + 4, A.CB2_Overworld | 1); w.envB.mem.write8(LOCK, 0); w.envB.mem.write8(STATUS, 2)
  w.frames(60) -- FireRed's credits show the field, with no script
  w.envB.mem.write8(LOCK, 1); w.envB.mem.write32(A.gMain + 4, 0x08000001); w.frames(60)
  return w
end

function T.a_partner_busy_for_over_a_minute_keeps_what_they_played_when_the_winner_is_back()
  local w = finished_alone()
  local n = F.var(w.envB, Coop.SAVE_VAR)
  busy(w, false); w.frames(600) -- plays on while the credits roll
  local was = A.gQuestLogState
  A.gQuestLogState = 0x0203ADFA -- Emerald's symbols have none
  winner_back(w, n, function() -- FireRed's recap first: the loaded game is there, but not in play yet, and has no life of its own
    w.envB.mem.write8(A.gQuestLogState, 2); w.envB.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
    F.set_var(w.envB, Coop.SAVE_VAR, n); w.frames(120)
    assert(w.b.life_due, "the recap (the setup of this test)")
  end)
  w.envB.mem.write8(A.gQuestLogState, 0)
  w.frames(60)
  A.gQuestLogState = was
  assert(not w.a.must_reload and w.a.synced and w.b.synced, "not taken back to the older joint save")
  w.frames(1500)
  local a, b = F.var(w.envA, Coop.SAVE_VAR), F.var(w.envB, Coop.SAVE_VAR)
  assert(a == b and a > n and w.envA.saves == 1 and w.envB.saves == 1, "and both save together: " .. a .. ", " .. b)
  assert(not w.a.must_reload and not w.b.must_reload and w.a.trade.owed == nil)
  winner_back(w, b); w.frames(60) -- from here on a load is a load
  assert(w.a.must_reload, "back to the save of the two")
end

-- Busy still when the winner is back: nothing is taken, nobody is kept waiting, and the save comes when they are free
function T.a_partner_busy_until_the_winner_is_back_saves_when_free()
  local w = finished_alone()
  winner_back(w, F.var(w.envB, Coop.SAVE_VAR)); w.frames(1500)
  assert(not w.a.must_reload and w.a.synced and (w.envA.saves or 0) == 0 and w.b.trade.s == nil, "the winner plays on")
  busy(w, false); w.frames(900)
  assert(w.envA.saves == 1 and F.var(w.envA, Coop.SAVE_VAR) == F.var(w.envB, Coop.SAVE_VAR), "saved together once free")
end

-- The winner's power goes before the ending has saved: that game is back at the joint save, with no title, and the partner goes too
function T.a_winner_cut_before_the_ending_saves_takes_the_partner_back_as_ever()
  local w = finished_alone(true)
  busy(w, false)
  winner_back(w, 3); w.frames(60)
  assert(w.a.must_reload, "the same joint save for both")
end

-- The partner wins too, alone, while the first winner's credits roll: two endings saved, neither game goes back for the other's
function T.both_endings_saved_alone_take_nobody_back()
  for _, first in ipairs({ "b", "a" }) do
    local w = finished_alone()
    local nb = F.var(w.envB, Coop.SAVE_VAR)
    busy(w, false); w.a:_lone_number()
    local na, m = F.var(w.envA, Coop.SAVE_VAR), w.envA.mem
    assert(na > nb, "a number of its own")
    m.write8(LOCK, 1); m.write32(A.gMain + 4, 0x08000001); m.write16(A.gSaveAttemptStatus, 1); w.envA.tr_auto = false
    w.frames(300)
    local function a_back()
      m.write32(MAGIC_AT, 0); m.write8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE, 0)
      m.write32(A.gMain, A.CB1_Overworld | 1); m.write8(LOCK, 0); m.write32(A.gMain + 4, 0); w.frames(60)
      F.set_var(w.envA, Coop.SAVE_VAR, na); F.place_player(w.envA, 3, 1, 5, 5, 2)
      m.write32(A.gMain + 4, A.CB2_Overworld | 1); m.write8(STATUS, 2); w.envA.tr_auto = true
    end
    if first == "a" then a_back() else winner_back(w, nb) end
    w.frames(200)
    assert(not w.a.must_reload and not w.b.must_reload, first .. " back first: nobody goes back")
    if first == "a" then winner_back(w, nb) else a_back() end
    w.frames(1500)
    assert(not w.a.must_reload and not w.b.must_reload, first .. " back first, then the other: nobody goes back")
    assert(F.var(w.envA, Coop.SAVE_VAR) == F.var(w.envB, Coop.SAVE_VAR) and F.var(w.envA, Coop.SAVE_VAR) > na, "and one joint save")
  end
end

-- The partner's own game is loaded again from the joint save during the credits: as far back as its save goes, and the two agree again
function T.a_partner_loaded_again_during_the_credits_meets_the_winner()
  local w = finished_alone()
  local m = w.envA.mem
  m.write32(MAGIC_AT, 0); m.write8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE, 0)
  m.write32(A.gMain, A.CB1_Overworld | 1); m.write32(A.gMain + 4, 0); w.frames(60)
  m.write32(A.gMain + 4, A.CB2_Overworld | 1); busy(w, false); w.frames(300)
  winner_back(w, F.var(w.envB, Coop.SAVE_VAR), function() w.frames(700) end); w.frames(1500) -- (a while at its title)
  assert(not w.a.must_reload and not w.b.must_reload, "A " .. tostring(w.a.must_reload) .. " B " .. tostring(w.b.must_reload))
  assert(F.var(w.envA, Coop.SAVE_VAR) == F.var(w.envB, Coop.SAVE_VAR) and w.envA.saves == 1, "one joint save")
end

-- The partner leaves the room while the winner's game waits or rolls its credits, and joins again before it is back
function T.a_partner_who_leaves_and_joins_again_keeps_what_they_played()
  local w = finished_alone()
  busy(w, false); w.a:leave(); w.frames(200)
  assert(w.a:join(w.b.room, "127.0.0.1")); w.frames(120)
  winner_back(w, F.var(w.envB, Coop.SAVE_VAR)); w.frames(100)
  assert(not w.a.must_reload)
end

-- A second load of that save, with the two together in between and no joint save yet, is a load like any other
function T.the_ending_saved_alone_counts_for_one_return_only()
  local w = finished_alone()
  local n = F.var(w.envB, Coop.SAVE_VAR)
  winner_back(w, n); w.frames(300)
  assert(not w.a.must_reload and w.a.synced)
  winner_back(w, n); w.frames(60)
  assert(w.a.must_reload)
end

-- The line falls during the credits and comes back
function T.the_ending_saved_alone_is_known_after_a_lost_line()
  local w = title_alone(3)
  busy(w, true); fade_over(w)
  assert(goes_on(w, Coop.LONE_WAIT + 1300))
  w.b:disconnect() -- before a word of it is told
  w.envB.mem.write8(LOCK, 1); w.envB.mem.write32(A.gMain + 4, 0x08000001); w.envB.mem.write16(A.gSaveAttemptStatus, 1); w.frames(60)
  local n = F.var(w.envB, Coop.SAVE_VAR)
  for _ = 1, 40 do w.frames(30); if w.b.in_room and w.b.partner_present then break end end
  assert(w.b.in_room, "the line is back"); w.frames(60)
  winner_back(w, n); w.frames(60)
  assert(not w.a.must_reload, "kept")
end

-- A pair with a joint save made inside and the title won later by the one who is home: taken back to that save, the other is shut in
function T.inside_a_league_already_won_the_player_is_brought_out_to_the_partner()
  local w = league(3, 3, true)
  assert(still(w), "no title yet: the League goes on")
  F.set_flag(w.envA, CLEAR); F.set_flag(w.envB, CLEAR)
  assert(out(w), "won, with the partner outside: brought out")
  w = league(3, 3, true); F.set_flag(w.envA, CLEAR); F.set_flag(w.envB, CLEAR)
  F.place_player(w.envA, 1, 1, 3, 3, 2)
  assert(still(w), "a League played again: the partner is on the way in")
  w = league(1, 2, true); F.set_flag(w.envA, CLEAR); F.set_flag(w.envB, CLEAR)
  assert(out(w), "from the first room too")
  w = asks(3, 3); F.set_flag(w.envA, CLEAR); F.set_flag(w.envB, CLEAR)
  assert(still(w) and w.b.shut_in and w.b:go_partner() and out(w), "ask: offered in the Menu")
end

-- A save made inside brings back a League past its start after its title is won: no room lets anybody in until it is back at it
function T.a_won_league_with_nobody_in_it_is_put_back_to_its_start()
  local STATE, BEATEN = 0x9C, { 0x4FB, 0x4FC, 0x4FD, 0x4FE }
  local function world(clear, place)
    local w = pair(6, 9)
    if place then place(w) end
    for _, env in ipairs({ w.envA, w.envB }) do
      env.tr_auto = true
      F.set_var(env, STATE, 4); if clear then F.set_flag(env, CLEAR) end
      for _, id in ipairs(BEATEN) do F.set_flag(env, id) end
    end
    w.frames(300)
    local left = 0
    for _, id in ipairs(BEATEN) do left = left + F.flag(w.envA, id) + F.flag(w.envB, id) end
    return F.var(w.envA, STATE), F.var(w.envB, STATE), left, w
  end
  local a, b, left = world(true)
  assert(a == 0 and b == 0 and left == 0, string.format("%d %d, %d flags", a, b, left))
  a, b, left = world(false)
  assert(a == 4 and b == 4 and left == 8, "no title: the League goes on as it was")
  for _, map in ipairs({ 0, 4, 9, 11 }) do -- a partner in any of its rooms: played again
    a, b, left = world(true, function(w) w.a._others = function() return { { 0, { group = 16, map = map, x = 3, y = 3 } } } end; w.b._league_tick = function() end end)
    assert(a == 4 and b == 4 and left == 8, "the partner is in 16:" .. map)
  end
  a, b, left = world(true, function(w) w.a:leave() end)
  assert(a == 4 and b == 4 and left == 8, "nobody to ask where the others are")
end

-- ---- a League put back to its start with the line down (Coop:_league_fell, _league_tell) ----
-- Emerald's own var and flags over the fake rooms: 1:1 waits for 0 and 1:3 for 2. Two members beaten, B inside 1:3 and A too
local L_STATE, L_BEATEN = 0x9C, { 0x4FB, 0x4FC, 0x4FD, 0x4FE }
local function league_of(env, state, beaten)
  F.set_var(env, L_STATE, state);
  for i, id in ipairs(L_BEATEN) do (i <= beaten and F.set_flag or F.clear_flag)(env, id) end
end
local function told_league(env)
  local s = ""
  for _, id in ipairs(L_BEATEN) do s = s .. F.flag(env, id) end
  return s .. " " .. F.var(env, L_STATE)
end
local function in_league()
  local w = pair(4, 18)
  for _, env in ipairs({ w.envA, w.envB }) do
    env.tr_auto = true
    F.league(env, L_STATE, true); env.mem.write16(0x08F181A2, 0)
    league_of(env, 3, 2); F.place_player(env, 1, 3, 3, 3, 2)
  end
  w.frames(200)
  assert(told_league(w.envA) == "1100 3" and told_league(w.envB) == "1100 3" and not (w.b.follow_in or w.b.follow))
  return w
end
-- A's whole team fell: the game's own reset, and the heal place
local function whiteout(env) league_of(env, 0, 0); F.place_player(env, 0, 9, 4, 18, 2) end
local function back(w, k)
  for _ = 1, 60 do w.frames(30); if w.a.in_room and w.b.in_room and w.a.partner_present and w.b.partner_present then break end end
  assert(w.a.in_room and w.b.in_room and w.a.partner_present and w.b.partner_present, "the line is back")
  w.frames(k or 60)
end

function T.a_league_lost_with_the_line_down_starts_over_for_both()
  for _, c in ipairs({ "A's line, down before", "A's line, the word is lost with it", "B's line", "seen after the rejoin" }) do
    local w = in_league()
    if c == "B's line" then w.b:disconnect("lost"); w.frames(3); whiteout(w.envA)
    elseif c == "seen after the rejoin" then
      w.envA.mem.write32(A.gMain + 4, 0x08000001); w.a:disconnect("lost"); back(w, 30); whiteout(w.envA); w.envA.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
    elseif c == "A's line, down before" then w.a:disconnect("lost"); w.frames(3); whiteout(w.envA)
    else
      local send = w.a.send
      w.a.send = function(self, msg, ...) if msg.t ~= "flags" then return send(self, msg, ...) end end
      whiteout(w.envA); w.frames(60); w.a.send = nil; w.a:disconnect("lost")
    end
    back(w)
    assert(told_league(w.envA) == "0000 0" and told_league(w.envB) == "0000 0", c .. ": A " .. told_league(w.envA) .. ", B " .. told_league(w.envB))
    assert(out(w), c .. ": and the one inside is brought out")
  end
end

-- What is not such a reset is weighed as ever: the story further on
function T.only_a_league_put_back_and_not_told_wins_the_merge()
  local w = in_league() -- nobody lost: A was never told of B's third member
  w.a:disconnect("lost"); w.frames(3); league_of(w.envB, 4, 3); back(w)
  assert(told_league(w.envA) == "1110 4", "gone on inside: " .. told_league(w.envA))
  w = in_league() -- told long ago with the line up; B went in again on its own since
  whiteout(w.envA); F.place_player(w.envB, 0, 9, 4, 17, 2); w.frames(2400)
  assert(told_league(w.envB) == "0000 0")
  w.a:disconnect("lost"); w.frames(3); league_of(w.envB, 3, 2); back(w)
  assert(told_league(w.envA) == "1100 3" and told_league(w.envB) == "1100 3", "the reset both had: " .. told_league(w.envB))
  w = in_league() -- and the one who lost went in again alone: no longer at the start
  w.a:disconnect("lost"); w.frames(3); whiteout(w.envA); w.a.sync:scan(w.a.save:flags_raw(), w.a.save:vars_raw())
  league_of(w.envA, 1, 0); back(w)
  assert(told_league(w.envA) == "1100 3" and told_league(w.envB) == "1100 3", "B's is further on: " .. told_league(w.envB))
end

-- The one inside wins the title meanwhile, or both lose: the title stays, and both are at the start
function T.a_league_lost_with_the_line_down_takes_no_title_away()
  local w = in_league()
  w.a:disconnect("lost"); w.frames(3); whiteout(w.envA)
  league_of(w.envB, 4, 4); F.set_flag(w.envB, CLEAR); back(w)
  assert(F.flag(w.envA, CLEAR) == 1 and F.flag(w.envB, CLEAR) == 1, "the title, for both")
  assert(told_league(w.envA) == "0000 0" and told_league(w.envB) == "0000 0", told_league(w.envA) .. ", " .. told_league(w.envB))
  w = in_league()
  w.a:disconnect("lost"); w.frames(3); whiteout(w.envA); whiteout(w.envB); back(w, 300)
  assert(told_league(w.envA) == "0000 0" and told_league(w.envB) == "0000 0" and still(w), "both lost: nobody is moved")
end

-- The game started again in between: nothing remembers the reset, the partner's League is taken in and its first room has no scene for the
-- one outside, who is taken on to the partner
function T.a_player_shut_in_a_room_the_story_is_past_is_taken_on_to_the_partner()
  local function entered(place, ask)
    local w = in_league()
    if ask then w.a.pair.rules = { story_follow = "ask" }; w.b.pair.rules = { story_follow = "ask" } end
    w.a:disconnect("lost"); w.frames(3); whiteout(w.envA)
    w.a.sync = require("lib.flagsync").new(); back(w)
    assert(told_league(w.envA) == "1100 3" and told_league(w.envB) == "1100 3", "no memory of it: " .. told_league(w.envA))
    F.place_player(w.envA, 1, 1, 3, 3, 2); w.frames(4)
    if place then place(w) end
    local to
    for _ = 1, 200 do w.frames(1); to = to or w.a.follow_in or w.a.follow; assert(not (w.b.follow_in or w.b.follow), "the one further in stays") end
    return to and to.g .. ":" .. to.m, w
  end
  assert(entered() == "1:3", "taken to the partner")
  assert(not entered(function(w) F.league(w.envA, L_STATE, false); w.envA.mem.write16(0x08F181A2, 0) end), "a way out in reach: nobody is moved")
  assert(not entered(function(w) F.place_player(w.envB, 0, 9, 4, 18, 2) end), "the partner is outside")
  assert(not entered(function(w) league_of(w.envA, 0, 0); league_of(w.envB, 0, 0); F.place_player(w.envB, 1, 1, 4, 3, 2) end), "both in the first room")
  local to, w = entered(nil, true)
  assert(not to and w.a.shut_in and w.a:go_partner(), "ask: offered in the Menu")
  w.frames(20)
  local f = w.a.follow_in or w.a.follow
  assert(f and f.g == 1 and f.m == 3, "and it goes to the partner")
end

-- What the ending's script writes for each player (lib/title.lua): given once to who has the title without that script
function T.the_title_without_the_ending_brings_what_follows_it()
  local GET, DEX, MAY, BRENDAN, TICKET, DAD, BELDUM, BALL = 0x861, 0xD3, 0x82, 0x8C, 0x123, 0x2DE, 0x12A, 0x3C8
  local function world(set)
    local w = pair(6, 9)
    for _, id in ipairs({ DAD, BALL }) do F.set_flag(w.envA, id) end
    w.envA.tr_auto = true
    for _, id in ipairs(set) do F.set_flag(w.envA, id); F.set_flag(w.envB, id) end
    w.frames(200)
    return w.envA
  end
  local e = world({ GET, CLEAR })
  assert(F.var(e, DEX) == 1 and F.var(e, MAY) == 3 and F.var(e, BRENDAN) == 3 and F.flag(e, DAD) == 0 and F.flag(e, BALL) == 0)
  e = world({ GET, CLEAR, TICKET, BELDUM })
  assert(F.var(e, DEX) == 1 and F.var(e, MAY) == 0 and F.flag(e, DAD) == 1 and F.flag(e, BALL) == 1, "what was had is not offered again")
  e = world({ GET })
  assert(F.var(e, DEX) == 0 and F.var(e, MAY) == 0, "no title")
  e = world({ CLEAR })
  assert(F.var(e, DEX) == 0, "a new player with no Pokédex yet")
  local w = pair(6, 9)
  for _, id in ipairs({ GET, CLEAR }) do F.set_flag(w.envA, id); F.set_flag(w.envB, id) end
  w.envA.tr_auto = true; F.set_var(w.envA, DEX, 3); w.frames(200)
  assert(F.var(w.envA, DEX) == 3 and F.var(w.envA, MAY) == 0, "past it: never again")
end

-- The line of the partner falls once the winner's ending is saved, and the partner wins alone too before it is back: two stories,
-- never under one number
function T.two_endings_saved_alone_with_the_line_down_have_two_numbers()
  local w = finished_alone()
  local nb = F.var(w.envB, Coop.SAVE_VAR)
  busy(w, false); w.frames(60)
  w.a:disconnect()
  w.a:_lone_number()
  local na, m = F.var(w.envA, Coop.SAVE_VAR), w.envA.mem
  assert(na > nb, "A " .. na .. ", B " .. nb)
  m.write8(LOCK, 1); m.write32(A.gMain + 4, 0x08000001); m.write16(A.gSaveAttemptStatus, 1); w.envA.tr_auto = false
  for _ = 1, 40 do w.frames(30); if w.a.in_room and w.a.partner_present then break end end
  assert(w.a.in_room, "the line is back"); w.frames(60)
  winner_back(w, nb); w.frames(200)
  m.write32(MAGIC_AT, 0); m.write8(mailbox.ADDR + mailbox.OFF.TR_ACTIVE, 0)
  m.write32(A.gMain, A.CB1_Overworld | 1); m.write8(LOCK, 0); m.write32(A.gMain + 4, 0); w.frames(60)
  F.set_var(w.envA, Coop.SAVE_VAR, na); F.place_player(w.envA, 3, 1, 5, 5, 2)
  m.write32(A.gMain + 4, A.CB2_Overworld | 1); m.write8(STATUS, 2); w.envA.tr_auto = true; w.frames(1500)
  assert(not w.a.must_reload and not w.b.must_reload, "nobody goes back")
  local a, b = F.var(w.envA, Coop.SAVE_VAR), F.var(w.envB, Coop.SAVE_VAR)
  assert(a == b and a > na, "one joint save: " .. a .. ", " .. b)
end

-- What the partner got while the credits rolled reaches the winner's game once, and stays through the joint save: an item for both, a
-- step of the story
function T.what_the_partner_got_during_the_credits_reaches_the_winner_once()
  keep = true
  local done, w = pcall(finished_alone)
  keep = false
  assert(done, w)
  local QIN, STEP, HM = Coop.QIN_VAR, 0x82F, syms.const.ITEM_HM01
  local n, q, had = F.var(w.envB, Coop.SAVE_VAR), F.var(w.envB, QIN), F.flag(w.envB, STEP)
  assert(had == 0 and F.flag(w.envA, STEP) == 0, "the setup of this test")
  busy(w, false)
  assert(w.a:send({ t = "gf", k = mailbox.GIFT.ADD, i = HM, n = 1, b = w.a:_n() })); F.set_flag(w.envA, STEP)
  w.frames(120)
  w.envB.mem.write32(A.gMain + 4, A.CB2_Overworld | 1); w.envB.mem.write8(LOCK, 0); w.frames(120) -- the credits' field: it may be given there
  winner_back(w, n, function() -- the save is from before all of it
    w.envB.gifts = nil; F.set_var(w.envB, QIN, q); F.clear_flag(w.envB, STEP)
  end)
  w.frames(1500)
  assert(#(w.envB.gifts or {}) == 1 and w.envB.gifts[1].id == HM, "given once: " .. #(w.envB.gifts or {}))
  assert(#(w.envA.gifts or {}) == 0, "and nothing back")
  assert(F.flag(w.envB, STEP) == 1 and F.flag(w.envA, STEP) == 1, "the story of the partner")
  assert(F.var(w.envA, Coop.SAVE_VAR) == F.var(w.envB, Coop.SAVE_VAR) and F.var(w.envA, Coop.SAVE_VAR) > n and not w.a.must_reload)
  w.frames(600)
  assert(#w.envB.gifts == 1, "never again")
end

return T
