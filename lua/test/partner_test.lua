-- SPDX-License-Identifier: GPL-3.0-or-later

local partner = require("lib.partner")
local mailbox = require("lib.mailbox")
local syms = require("data.symbols")
local CMD, K = mailbox.CMD, syms.const
local SMALL_BRENDAN, SMALL_MAY = 76, 77 -- the spare graphics ids (lua/data/sprites.lua)
local T = {}
local me = { group = 0, map = 9 }
local remote = { group = 0, map = 9, x = 10, y = 10, dir = 2, elev = 3, gender = 0 }

function T.spawn_when_absent()
  local c = partner.plan(me, remote, nil)
  assert(c.cmd == CMD.SPAWN and c.x == 17 and c.y == 17 and c.arg == 2 and c.gfx == SMALL_BRENDAN)
  remote.gender = 1
  assert(partner.plan(me, remote, nil).gfx == SMALL_MAY)
  remote.gender = 0
end

-- The partner took another character (Player 2 takes Player 1's): the object is made again
function T.respawn_on_other_graphics()
  local obj = { id = 3, x = 10, y = 10, dir = 2, gfx = SMALL_MAY }
  assert(partner.plan(me, remote, obj).cmd == CMD.REMOVE)
  obj.gfx = SMALL_BRENDAN
  assert(partner.plan(me, remote, obj) == nil)
end

-- the partner's avatar state changed (a bike, surf, dive): the ghost is made again, with the matching info
function T.respawn_on_other_avatar()
  local obj = { id = 3, x = 10, y = 10, dir = 2, gfx = SMALL_BRENDAN }
  remote.var = "surf"
  assert(partner.plan(me, remote, obj).cmd == CMD.REMOVE, "a surfing partner, a ghost spawned on foot")
  obj.var = "surf"
  assert(partner.plan(me, remote, obj) == nil, "the same state: nothing to do")
  remote.var = nil
  assert(partner.plan(me, remote, obj).cmd == CMD.REMOVE, "back on land: again")
  obj.var = nil
  assert(partner.plan(me, remote, obj) == nil)
end

-- never two: a second object is removed first, even if the partner is on this map and the first is fine
function T.second_object_goes_first()
  local obj = { id = 3, x = 10, y = 10, dir = 2 }
  local c = partner.plan(me, remote, obj, nil, 5)
  assert(c.cmd == CMD.REMOVE and c.obj == 5)
  assert(partner.plan(me, nil, nil, nil, 5).obj == 5)
end

function T.remove_on_other_map_or_gone()
  local obj = { id = 3, x = 10, y = 10, dir = 2 }
  assert(partner.plan(me, { group = 0, map = 8, x = 1, y = 1, dir = 1 }, obj).cmd == CMD.REMOVE)
  assert(partner.plan(me, nil, obj).cmd == CMD.REMOVE)
  assert(partner.plan(me, nil, nil) == nil)
end

function T.walk_warp_face()
  local obj = { id = 3, x = 10, y = 10, dir = 2, moving = false }
  assert(partner.plan(me, remote, obj) == nil, "already in place")
  obj.dir = 1
  assert(partner.plan(me, remote, obj).cmd == CMD.FACE)
  obj.dir = 2
  remote.x = 11
  local c = partner.plan(me, remote, obj)
  assert(c.cmd == CMD.WALK and c.arg == K.WALK_RIGHT)
  remote.x = 12
  assert(partner.plan(me, remote, obj).arg == K.RUN_RIGHT, "more than one tile away: fast step")
  remote.x, remote.y = 10, 9
  assert(partner.plan(me, remote, obj).arg == K.WALK_UP)
  remote.x, remote.y = 30, 30
  local w = partner.plan(me, remote, obj)
  assert(w.cmd == CMD.WARP and w.x == 37)
  obj.moving = true
  assert(partner.plan(me, remote, obj) == nil, "nothing is sent while it walks")
end

-- Shared arrival: the first free tile beside the player for their facing (left, right, behind, in front)
function T.beside_the_player()
  local all = function() return true end
  local x, y = partner.beside(10, 10, 1, all) -- facing south: their left is east
  assert(x == 11 and y == 10)
  x, y = partner.beside(10, 10, 2, function(a) return a ~= 9 end) -- north: west taken, east next
  assert(x == 11 and y == 10)
  x, y = partner.beside(10, 10, 4, function(a, b) return a == 9 end) -- east: only behind is free
  assert(x == 9 and y == 10)
  assert(partner.beside(10, 10, 3, function() return false end) == nil)
end

-- The sprite one tile behind the player in a shared scene: along the way the player faces, nil on a blocked tile or no dir
function T.behind_is_one_tile_against_the_facing()
  local yes = function() return true end
  local x, y = partner.behind(10, 10, 2, yes) -- north: behind is south
  assert(x == 10 and y == 11)
  x, y = partner.behind(10, 10, 1, yes) -- south: behind is north
  assert(x == 10 and y == 9)
  x, y = partner.behind(10, 10, 3, yes) -- west: behind is east
  assert(x == 11 and y == 10)
  x, y = partner.behind(10, 10, 4, yes) -- east: behind is west
  assert(x == 9 and y == 10)
  assert(partner.behind(10, 10, 2, function(fx, fy) return not (fx == 10 and fy == 11) end) == nil, "a wall behind: nil")
  assert(partner.behind(10, 10, 0, yes) == nil and partner.behind(10, 10, nil, yes) == nil, "no direction: nil")
end


-- Where the sprite goes while both real tiles are the same: behind first in a scene, then beside the player's facing;
-- nil when nothing is free
function T.apart_prefers_behind_in_a_scene_and_beside_outside()
  local yes = function() return true end
  local x, y = partner.apart(10, 10, 1, 2, true, yes) -- scene, partner faces north: behind is south
  assert(x == 10 and y == 11, "a scene: one tile behind the partner")
  x, y = partner.apart(10, 10, 1, 2, false, yes) -- no scene: beside the player (facing south: east)
  assert(x == 11 and y == 10, "outside a scene: beside the player")
  -- the tile behind is a wall: the other sides, the same order as a shared arrival
  x, y = partner.apart(10, 10, 1, 2, true, function(fx, fy) return not (fx == 10 and fy == 11) end)
  assert(x == 11 and y == 10, "behind taken: beside the player")
  x, y = partner.apart(10, 10, 1, 0, true, yes) -- no partner direction: beside
  assert(x == 11 and y == 10)
  assert(partner.apart(10, 10, 1, 2, true, function() return false end) == nil, "nothing free: nil")
end

function T.apart_off_keeps_only_the_scene_behind()
  local yes = function() return true end
  partner.APART = false
  local x, y = partner.apart(10, 10, 1, 2, true, yes)
  local bx, by = partner.apart(10, 10, 1, 2, false, yes)
  local sx, sy = partner.apart(10, 10, 1, 2, true, function(fx, fy) return not (fx == 10 and fy == 11) end)
  partner.APART = true
  assert(x == 10 and y == 11, "a scene: behind still")
  assert(bx == nil and by == nil, "outside a scene: nothing beside")
  assert(sx == nil and sy == nil, "behind taken: nothing beside")
end

-- The partner's steps, sent the frame each starts and replayed by the ghost
function T.step_of_groups()
  local first, d, tiles = partner.step_of(0x0B) -- WALK_NORMAL right
  assert(first == 0x08 and d == 4 and tiles == 1)
  first, d, tiles = partner.step_of(partner.JUMP_2 + 1)
  assert(first == 0x0C and d == 2 and tiles == 2, "a ledge jump moves two tiles")
  assert(partner.step_of(0x10) == nil and partner.step_of(nil) == nil and partner.step_of(1.5) == nil, "not a step")
  assert(partner.to_wire(K.WALK_DOWN) == 0x08 and partner.to_local(0x08) == K.WALK_DOWN)
  assert(partner.to_wire(0x00) == nil and partner.to_local(0x00) == nil, "a face action is not a step")
end

function T.step_watch_walk_and_jump()
  local w = {}
  assert(partner.step_watch(w, { x = 5, y = 5, act = 0 }) == nil, "the first frame only records the tile")
  assert(partner.step_watch(w, { x = 5, y = 5, act = 0 }) == nil, "standing still: nothing")
  local ma = partner.step_watch(w, { x = 5, y = 6, act = partner.to_local(0x08) }) -- WALK_NORMAL down
  assert(ma and ma[1] == 0x08 and ma[2] == 5 and ma[3] == 5, "the step, from the tile it left")
  assert(partner.step_watch(w, { x = 5, y = 6, act = partner.to_local(0x08) }) == nil, "the same step, mid-way: nothing")
  ma = partner.step_watch(w, { x = 5, y = 7, act = partner.to_local(partner.JUMP_2) }) -- a ledge, down
  assert(ma and ma[1] == partner.JUMP_2 and ma[2] == 5 and ma[3] == 6)
  assert(partner.step_watch(w, { x = 5, y = 8, act = partner.to_local(partner.JUMP_2) }) == nil, "the jump's second tile")
  ma = partner.step_watch(w, { x = 5, y = 9, act = partner.to_local(partner.PLAYER_RUN) })
  assert(ma and ma[1] == partner.PLAYER_RUN and ma[3] == 8, "a run step right after the jump")
end

function T.step_watch_ignores_warps_and_others()
  local w = {}
  partner.step_watch(w, { x = 5, y = 5, act = 0 })
  assert(partner.step_watch(w, { x = 20, y = 3, act = partner.to_local(0x08) }) == nil, "a warp is not a step")
  assert(partner.step_watch(w, { x = 20, y = 4, act = partner.to_local(0x09) }) == nil, "the tile moved against the action")
  assert(partner.step_watch(w, { x = 21, y = 4, act = 0x50 }) == nil, "not a replayed action")
  assert(partner.step_watch(w, nil) == nil and w.x == nil, "no object: the watch starts over")
end

function T.take_step_caps_and_checks()
  assert(partner.take_step(nil, nil, 0, 9) == nil)
  assert(partner.take_step(nil, { 0x10, 1, 1 }, 0, 9) == nil, "not a step")
  assert(partner.take_step(nil, { 0x08, "1", 1 }, 0, 9) == nil, "malformed")
  local q
  for i = 1, partner.STEP_QUEUE + 2 do q = partner.take_step(q, { 0x08, i, 1 }, 0, 9) end
  assert(#q == partner.STEP_QUEUE and q[1].x == 3, "the oldest steps are dropped")
end

function T.replay_from_the_ghost_tile()
  local r = { group = 0, map = 9, x = 7, y = 5 }
  local q = partner.take_step(nil, { 0x0B, 4, 5 }, 0, 9)
  q = partner.take_step(q, { 0x0B, 5, 5 }, 0, 9)
  q = partner.take_step(q, { 0x0B, 6, 5 }, 0, 9)
  local obj = { x = 5, y = 5 }
  local a, busy, off = partner.replay(q, obj, me, r, 0, true)
  -- (one more step queued behind it: a walk's 16 frames behind, so the catch-up's fast walk)
  assert(a == partner.to_local(0x15 + 3) and busy and not off and #q == 1, "the step from the ghost tile; the older one dropped")
  a, busy = partner.replay(q, obj, me, r, a, true)
  assert(a == nil and busy, "the slot is full: wait")
  obj.x = 6
  a = partner.replay(q, obj, me, r, 0, true)
  assert(a == partner.to_local(0x0B) and #q == 0)
  a, busy, off = partner.replay(q, obj, me, r, 0, true)
  assert(a == nil and not busy and not off, "nothing queued: the plan leads")
  q = partner.take_step(q, { 0x0B, 1, 1 }, 0, 9)
  a, busy = partner.replay(q, obj, me, r, 0, true)
  assert(a == nil and not busy and #q == 1, "a step from another tile waits")
end

function T.replay_off_and_run_fallback()
  local r = { group = 0, map = 9, x = 7, y = 5 }
  local q = partner.take_step(nil, { partner.PLAYER_RUN, 5, 5 }, 0, 9)
  local obj = { x = 5, y = 5 }
  assert(partner.replay(q, obj, me, r, 0, false) == partner.to_local(partner.WALK_FAST), "no running frames: the same speed walking")
  q = partner.take_step(nil, { partner.PLAYER_RUN + 3, 5, 5 }, 0, 9)
  assert(partner.replay(q, obj, me, r, 0, true) == partner.to_local(partner.PLAYER_RUN + 3), "the run, with its frames")
  local _, _, off = partner.replay(q, nil, me, r, 0, true)
  assert(off, "no ghost")
  _, _, off = partner.replay(q, obj, me, { group = 0, map = 10 }, 0, true)
  assert(off, "the partner on another map")
  _, _, off = partner.replay(q, { x = 5, y = 5, var = "surf" }, me, r, 0, true)
  assert(off, "the ghost in another avatar state than the partner")
end

-- Catching up after a stall, and the ghost across a map connection
function T.catch_up_tiers()
  assert(partner.catch_up(0x0B, 0) == 0x0B, "nothing behind: the partner's own speed")
  assert(partner.catch_up(0x0B, 1) == 0x15 + 3, "a walk one step behind (16 frames): fast walk")
  assert(partner.catch_up(0x0B, 3) == partner.SLIDE + 3, "a walk three behind (48 frames): the slide")
  assert(partner.catch_up(partner.PLAYER_RUN + 1, 1) == partner.PLAYER_RUN + 1, "a run one behind (8 frames): its own speed")
  assert(partner.catch_up(partner.PLAYER_RUN + 1, 2) == 0x2D + 1, "a run two behind: the fastest walk")
  assert(partner.catch_up(0x2D + 2, 2) == 0x2D + 2, "the Mach Bike two behind (8 frames): its own speed")
  assert(partner.catch_up(0x2D + 2, 3) == partner.SLIDE + 2, "the Mach Bike three behind: the slide")
  assert(partner.catch_up(partner.JUMP_2 + 1, 9) == partner.JUMP_2 + 1, "a jump stays a jump")
  assert(partner.catch_up(0x50, 9) == 0x50, "not a step")
end

function T.replay_catches_up_with_a_backlog()
  local r = { group = 0, map = 9, x = 9, y = 5 }
  local q
  for x = 5, 8 do q = partner.take_step(q, { 0x0B, x, 5 }, 0, 9) end
  local obj = { x = 5, y = 5 }
  assert(partner.replay(q, obj, me, r, 0, true) == partner.to_local(partner.SLIDE + 3) and #q == 3, "three behind: the slide")
  obj.x = 6
  assert(partner.replay(q, obj, me, r, 0, true) == partner.to_local(0x15 + 3), "two behind: one speed faster")
  obj.x = 8
  assert(partner.replay(q, obj, me, r, 0, true) == partner.to_local(0x0B), "the last one: its own speed")
end

-- two maps: 9 (20 x 20) with 10 laid east of it, 3 tiles lower
local function rel(a, b)
  local function abs(p) if p.map == 10 then return p.x + 20, p.y + 3 end return p.x, p.y end
  if a.group ~= 0 or b.group ~= 0 then return nil end
  local ax, ay = abs(a)
  local bx, by = abs(b)
  return bx - ax, by - ay
end

function T.on_grid_across_a_connection()
  local dims = { w = 20, h = 20 }
  local p = { group = 0, map = 9, x = 18, y = 6 }
  local r = { group = 0, map = 10, x = 1, y = 2, dir = 4, var = "bike" }
  local s = partner.on_grid(p, r, rel, dims)
  assert(s ~= r and s.map == 9 and s.x == 21 and s.y == 5 and s.dir == 4 and s.var == "bike", "on this grid, the rest kept")
  assert(r.map == 10 and r.x == 1, "the partner's own position is untouched")
  assert(partner.on_grid(p, { group = 0, map = 9, x = 3, y = 3 }, rel, dims).x == 3, "the same map: as it is")
  local far = { group = 0, map = 10, x = 7, y = 2 }
  assert(partner.on_grid(p, far, rel, dims) == far, "past the grid's margin: left on its map (no ghost)")
  local p2 = { group = 0, map = 9, x = 10, y = 6 }
  assert(partner.on_grid(p2, r, rel, dims) == r, "outside the engine's window around the player: no ghost")
  local other = { group = 1, map = 0, x = 1, y = 1 }
  assert(partner.on_grid(p, other, rel, dims) == other, "not connected: as it is")
  assert(partner.on_grid(p, nil, rel, dims) == nil and partner.on_grid(p, r, nil, dims) == r)
end

function T.step_watch_across_a_connection()
  local w = {}
  partner.step_watch(w, { x = 19, y = 6, act = 0 }, { group = 0, map = 9 }, rel)
  -- the step east starts: the game moves the tile onto map 10's grid in the same frame
  local ma = partner.step_watch(w, { x = 0, y = 3, act = partner.to_local(0x0B) }, { group = 0, map = 10 }, rel)
  assert(ma and ma[1] == 0x0B and ma[2] == -1 and ma[3] == 3, "one step, from the old tile as map 10 lays it")
  assert(partner.step_watch(w, { x = 0, y = 3, act = partner.to_local(0x0B) }, { group = 0, map = 10 }, rel) == nil)
  partner.step_watch(w, { x = 0, y = 3, act = 0 }, { group = 0, map = 10 }, rel)
  assert(partner.step_watch(w, { x = 4, y = 4, act = partner.to_local(0x0B) }, { group = 3, map = 1 }, rel) == nil, "a warp: no step")
end

function T.replay_a_step_from_a_connected_map()
  local p = { group = 0, map = 9, x = 18, y = 6 }
  local q = partner.take_step(nil, { 0x0B, 0, 2 }, 0, 10) -- from (0,2) on map 10 = (20,5) on map 9
  local obj = { x = 20, y = 5 }
  local here = function(s) local dx, dy = rel(p, s) if dx then return p.x + dx, p.y + dy end end
  local r = { group = 0, map = 9, x = 21, y = 5 }
  assert(partner.replay(q, obj, p, r, 0, true) == nil, "without the grid: the step waits")
  assert(partner.replay(q, obj, p, r, 0, true, here) == partner.to_local(0x0B) and #q == 0, "placed through rel: replayed")
end

function T.step_watch_waits_for_the_shift()
  local w = {}
  partner.step_watch(w, { x = 19, y = 6, act = 0 }, { group = 0, map = 9, x = 19, y = 6 }, rel)
  -- the place is on map 10 already, the object still on map 9's grid: nothing read
  assert(partner.step_watch(w, { x = 19, y = 6, act = 0 }, { group = 0, map = 10, x = -1, y = 3 }, rel) == nil and w.map == 9)
  assert(partner.map_shifting({ x = 19, y = 6 }, { x = -1, y = 3 }) and not partner.map_shifting({ x = 1, y = 3 }, { x = 0, y = 3 }))
  local ma = partner.step_watch(w, { x = 0, y = 3, act = partner.to_local(0x0B) }, { group = 0, map = 10, x = 0, y = 3 }, rel)
  assert(ma and ma[1] == 0x0B and ma[2] == -1 and ma[3] == 3, "then the step, from the old tile as map 10 lays it")
end

-- A game not on screen draws no ghosts: hidden, the target is nil, so the plan removes a held ghost and spawns none
function T.hidden_game_draws_no_ghost()
  assert(partner.target(remote, true) == remote and partner.target(remote, nil) == remote, "shown is the default")
  assert(partner.target(remote, false) == nil)
  assert(partner.plan(me, partner.target(remote, false), nil) == nil, "no ghost, none spawned")
  local c = partner.plan(me, partner.target(remote, false), { id = 3, x = 10, y = 10, dir = 2 })
  assert(c.cmd == CMD.REMOVE and c.obj == 3, "a held ghost is removed")
  assert(partner.plan(me, partner.target(remote, true), nil).cmd == CMD.SPAWN, "shown again: back")
end

return T
