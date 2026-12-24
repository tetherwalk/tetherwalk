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
local function pair(bx, by)
  local relay = F.relay()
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

return T
