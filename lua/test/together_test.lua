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

local function u32s(v) return v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF end

-- Pokemon Mansion's statues (kind 0): an older game asks for each press, and was refused once the switch was pressed
function T.an_older_games_statue_is_answered_too()
  local F, Coop, loader = require("test.fake"), require("lib.coop"), require("lib.loader")
  local STATUE, is_service = 0x0820DFF9, loader.is_service
  loader.is_service = function(p) return p == STATUE or is_service(p) end
  local ok, err = pcall(function()
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 10, 10, 1, 0)
    local c, sent = Coop.new(env), {}
    c.send = function(_, m) sent[#sent + 1] = m end
    c:_on_ls_request({ t = "zq", s = 7, p = STATUE, g = 0, m = 9, lt = 0, x = 14, y = 10, d = 1 })
    assert(sent[1] and sent[1].t == "zr" and sent[1].s == 7 and not c.ls_in, tostring(sent[1] and sent[1].why))
    -- it takes the statue for a scene of the two: its yes/no waits for this player's answer until this game says it has no scene
    local function told(m) sent = {}; c:_handle(m); return sent[1] and sent[1].t == "te" and #sent == 1 end
    assert(told({ t = "tb", k = "any wait", r = 0, n = 0 }), "the older game waits at its yes/no for ever")
    c.scene = { state = "shared" }
    assert(not told({ t = "tb", k = "any wait", r = 0, n = 0 }), "a scene of the two waits for both")
    c.scene = nil
    assert(not told({ t = "tb", k = "any wait", r = 0, n = 0 }), "and the statue is behind them")
  end)
  loader.is_service = is_service
  assert(ok, err)
end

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
