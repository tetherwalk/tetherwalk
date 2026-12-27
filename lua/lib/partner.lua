-- SPDX-License-Identifier: GPL-3.0-or-later

-- Decision on what to do with the partner's object this frame (pure logic).
-- Returns a command for the mailbox or nil. The object lives on the current map: the game deletes it when the map changes.
local syms = require("data.symbols")
local mailbox = require("lib.mailbox")
local sprites = require("data.sprites")
local K = syms.const
local CMD = mailbox.CMD

local M = {}
M.WARP_DISTANCE = 4 -- if farther away (Manhattan) or far on the diagonal, it is placed directly

-- game dir (1 south, 2 north, 3 west, 4 east) -> movement action when walking / running
local WALK = { [1] = K.WALK_DOWN, [2] = K.WALK_UP, [3] = K.WALK_LEFT, [4] = K.WALK_RIGHT }
local RUN = { [1] = K.RUN_DOWN, [2] = K.RUN_UP, [3] = K.RUN_LEFT, [4] = K.RUN_RIGHT }
M.WALK, M.RUN = WALK, RUN

local function valid_dir(d) return d == 1 or d == 2 or d == 3 or d == 4 end

--- me: { group, map }; remote: the partner's last position { group, map, x, y, dir, elev, gender } or nil;
--- remote.var: the partner's avatar variant (lib/art.lua variant_of; nil on foot); obj.var: the one the live object was spawned with.
--- obj: the partner's live object { id, x, y, dir, moving, gfx, var } or nil; moving = with a movement in progress.
--- viewer: "host" or "guest", who looks (the partner's graphics, lua/data/sprites.lua; default "host").
--- gfx_override: the graphics id to draw instead of the partner's avatar (the follower's).
--- extra: the slot of a second partner object, if the game holds one: it goes first, whatever the partner is doing (never two).
---@param me table { group, map }
---@param remote table? partner position
---@param obj table? partner live object
---@param viewer "host"|"guest"?
---@param extra integer? second partner object slot
---@param gfx_override integer?
---@return table? command
function M.plan(me, remote, obj, viewer, extra, gfx_override)
  if extra then return { cmd = CMD.REMOVE, obj = extra } end
  if not remote or remote.group ~= me.group or remote.map ~= me.map then
    if obj then return { cmd = CMD.REMOVE, obj = obj.id } end
    return nil
  end
  local dir = valid_dir(remote.dir) and remote.dir or 1
  local gfx = gfx_override or sprites.partner_gfx[viewer or "host"][remote.gender == 1 and 1 or 0]
  if not obj then
    return { cmd = CMD.SPAWN, x = remote.x + K.MAP_OFFSET, y = remote.y + K.MAP_OFFSET, arg = dir, gfx = gfx, elev = remote.elev or 3 }
  end
  if obj.gfx and obj.gfx ~= gfx then return { cmd = CMD.REMOVE, obj = obj.id } end -- another character: again
  if obj.var ~= remote.var then return { cmd = CMD.REMOVE, obj = obj.id } end -- another avatar state (bike, surf, dive): again, with its info
  if obj.look ~= remote.look then return { cmd = CMD.REMOVE, obj = obj.id } end -- another skin tone (lib/skin.lua): again, with its palette
  if obj.moving then return nil end
  local dx, dy = remote.x - obj.x, remote.y - obj.y
  local dist = math.abs(dx) + math.abs(dy)
  if dist == 0 then
    if obj.dir ~= dir then return { cmd = CMD.FACE, obj = obj.id, arg = dir } end
    return nil
  end
  if dist > M.WARP_DISTANCE then
    return { cmd = CMD.WARP, obj = obj.id, x = remote.x + K.MAP_OFFSET, y = remote.y + K.MAP_OFFSET }
  end
  -- one step along the axis with the greater distance; more than one tile -> fast step to catch up
  local d
  if math.abs(dx) >= math.abs(dy) then d = dx > 0 and 4 or 3 else d = dy > 0 and 1 or 2 end
  return { cmd = CMD.WALK, obj = obj.id, arg = (dist > 1 and RUN or WALK)[d] }
end

--- A game that is not on screen draws no ghosts. shown = false hides every partner:
--- the position a ghost stands for becomes nil, so the plan removes any object the game holds and spawns none. nil counts as shown.
---@param r table? partner position
---@param shown boolean?
---@return table?
function M.target(r, shown)
  if shown == false then return nil end
  return r
end

-- Shared arrival: with both players on one tile, the partner's sprite stands beside this one.
-- For the player's facing (game dir), the tiles tried in order: left side, right side, behind, in front.
M.BESIDE = {
  [1] = { { 1, 0 }, { -1, 0 }, { 0, -1 }, { 0, 1 } },  -- facing south
  [2] = { { -1, 0 }, { 1, 0 }, { 0, 1 }, { 0, -1 } },  -- north
  [3] = { { 0, 1 }, { 0, -1 }, { 1, 0 }, { -1, 0 } },  -- west
  [4] = { { 0, -1 }, { 0, 1 }, { -1, 0 }, { 1, 0 } },  -- east
}

--- The first free tile beside (x, y) for facing dir: x, y, or nil when none is. free(x, y) -> bool.
---@param x integer
---@param y integer
---@param dir integer
---@param free fun(x:integer,y:integer):boolean
---@return integer? x
---@return integer? y
function M.beside(x, y, dir, free)
  for _, d in ipairs(M.BESIDE[dir] or M.BESIDE[1]) do
    if free(x + d[1], y + d[2]) then return x + d[1], y + d[2] end
  end
  return nil
end

-- Shared scenes: both players stand on the asker's tile, so the partner's sprite is drawn one tile
-- behind the player along the way the partner faces (game dir), instead of on the same tile. Only the sprite: no real position moves.
-- M.SCENE_BEHIND false brings the old drawing back (the sprite on the player's own tile).
M.SCENE_BEHIND = true
M.AHEAD = { [1] = { 0, 1 }, [2] = { 0, -1 }, [3] = { -1, 0 }, [4] = { 1, 0 } } -- one tile along a game dir (south, north, west, east)

--- The tile one behind (x, y) for facing dir, or nil when dir is not a direction or it is not free. free(x, y) -> bool.
---@param x integer
---@param y integer
---@param dir integer
---@param free fun(x:integer,y:integer):boolean
---@return integer? x
---@return integer? y
function M.behind(x, y, dir, free)
  local a = M.AHEAD[dir]
  if not a then return nil end
  local bx, by = x - a[1], y - a[2]
  if free(bx, by) then return bx, by end
  return nil
end

M.APART = true

--- The tile to draw the partner on when both stand on the same tile: behind the player in a shared scene, else beside, or nil.
---@param x integer
---@param y integer
---@param my_dir integer
---@param partner_dir integer
---@param scene boolean?
---@param free fun(x:integer,y:integer):boolean
---@return integer? x
---@return integer? y
function M.apart(x, y, my_dir, partner_dir, scene, free)
  if scene and M.SCENE_BEHIND then
    local bx, by = M.behind(x, y, partner_dir, free)
    if bx then return bx, by end
  end
  if not M.APART then return nil end
  return M.beside(x, y, my_dir, free)
end

-- ---- the partner's own steps, replayed -------------------------------------
-- The frame a step starts, the sender puts it on `pos` as `ma` = { action, from x, from y }: the movement action the partner's
-- game runs (walk, run, bike speeds, ice, water current, a ledge jump), in Emerald's numbering on the wire (FireRed and its hacks
-- number every one of these 8 higher). The receiver queues the steps and the ghost replays each one from the tile it starts on,
-- through the stub's per-ghost slot (mailbox GQ1/GQ2, patches/coop.c settle_partner), started the frame the previous one ends.
-- Anything else the partner does (an Acro Bike trick, a scripted move, a warp) is not a step: the plan above follows it as before.
M.STEP_QUEUE = 16 -- steps kept per ghost; older ones are dropped (room for a stall's backlog on the bike, ~8 steps at 80/30)
-- the first id (DOWN; then UP, LEFT, RIGHT) of each action group a ghost replays, Emerald's numbering -> tiles it moves
local GROUPS = { [0x04] = 1, [0x08] = 1, [0x0C] = 2, [0x15] = 1, [0x29] = 1, [0x2D] = 1, [0x31] = 1, [0x35] = 1 }
M.JUMP_2, M.WALK_FAST, M.PLAYER_RUN = 0x0C, 0x15, 0x35
local DELTA = { { 0, 1 }, { 0, -1 }, { -1, 0 }, { 1, 0 } } -- game dir 1 south, 2 north, 3 west, 4 east
-- this game's ids are Emerald's + BASE (0 on Emerald and its expansion builds, 8 on FireRed); nil = the numbering is not one of
-- the two (the run is WALK_FAST: 13 above WALK_NORMAL in both), and no step is sent or replayed
local BASE = K.WALK_DOWN and K.RUN_DOWN and K.RUN_DOWN - K.WALK_DOWN == 13 and K.WALK_DOWN - 8 or nil

--- An Emerald-numbered action -> the first id of its group, its game dir (1-4) and the tiles it moves; nil when it is not a step.
---@param a integer action id
---@return integer? first
---@return integer? dir
---@return integer? tiles
function M.step_of(a)
  if math.type(a) ~= "integer" then return nil end
  for first, tiles in pairs(GROUPS) do
    if a >= first and a < first + 4 then return first, a - first + 1, tiles end
  end
  return nil
end

--- This game's action id <-> the wire's (Emerald's); nil when it is not a step.
---@param id integer
---@return integer?
function M.to_wire(id)
  if not BASE or math.type(id) ~= "integer" then return nil end
  local a = id - BASE
  return M.step_of(a) and a or nil
end
--- The wire action id as this game's id, or nil when it is not a step.
---@param a integer
---@return integer?
function M.to_local(a) return BASE and M.step_of(a) and a + BASE or nil end

--- The sender, once per overworld frame. w: this game's watch state (a table kept across frames); o: the player's object
--- { x, y, act } (save.lua object) or nil. Returns { action, from x, from y } the frame a step starts, else nil. A step starts
--- the frame the object's tile moves by one along the running action's direction (the game shifts the tile when the action
--- starts); a far jump moves it again halfway, which is the same step.
--- loc: the map { group, map } the object's tile is on this frame; rel: Geo:rel. A step across a map connection sees the
--- game move the tile onto the next map's grid in the same frame as the map changes: the previous tile is carried onto the new
--- map through rel first, so the crossing step is one step on the new map (from the old map's last row, as the new map lays it).
---@param w table
---@param o table?
---@param loc table
---@param rel function
---@return table? step
function M.step_watch(w, o, loc, rel)
  if not o then w.x, w.half = nil, nil; return nil end
  if M.map_shifting(o, loc) then return nil end -- the tile is still the old map's: the next frame tells
  local px, py = w.x, w.y
  if px and loc and (w.group ~= loc.group or w.map ~= loc.map) then
    local dx, dy
    if rel and w.group then
      dx, dy = rel({ group = loc.group, map = loc.map, x = 0, y = 0 }, { group = w.group, map = w.map, x = px, y = py })
    end
    px, py = dx, dy
  end
  w.x, w.y = o.x, o.y
  if loc then w.group, w.map = loc.group, loc.map end
  if px == nil or (px == o.x and py == o.y) then return nil end
  local a = M.to_wire(o.act)
  local first, d = M.step_of(a)
  if not first or o.x - px ~= DELTA[d][1] or o.y - py ~= DELTA[d][2] then w.half = nil; return nil end
  if w.half == a then w.half = nil; return nil end -- the jump's second tile
  w.half = first == M.JUMP_2 and a or nil
  return { a, px, py }
end

--- The receiver: adds the step `ma` of a `pos` message (nil or malformed: nothing) made on map group/map to the queue q.
---@param q table step queue, changed in place
---@param ma table?
---@param group integer
---@param map integer
---@return table q
function M.take_step(q, ma, group, map)
  if type(ma) ~= "table" then return q end
  local a, x, y = ma[1], ma[2], ma[3]
  if not (M.step_of(a) and math.type(x) == "integer" and math.type(y) == "integer") then return q end
  q = q or {}
  if #q >= M.STEP_QUEUE then table.remove(q, 1) end
  q[#q + 1] = { act = a, x = x, y = y, group = group, map = map }
  return q
end

--- The receiver, once per frame for the ghost. q: the queue (changed in place); obj: the live ghost (nil: none); me: { group,
--- map }; remote: the partner's position as the ghost shows it; gq: the stub slot's byte now; run_anim: the ghost's sheet has
--- the player's running frames (the art in place, on foot); here(s): a queued step's start tile on this player's map grid (x, y,
--- or nil when it is on no map laid beside this one, through Geo:rel), default: the step's own tile when it is on me's map.
--- Returns the action to write into the slot (this game's id) or nil,
--- and whether the ghost is the replay's (the plan leaves it alone); third, true when the replay is off (no ghost, the partner
--- elsewhere or in another avatar state): then the caller empties the queue and the slot. A step from a tile the ghost is not on
--- waits in the queue (the plan may bring the ghost there); the ones before the step taken are dropped.
---@param q table
---@param obj table?
---@param me table
---@param remote table?
---@param gq integer
---@param run_anim boolean?
---@param here function?
---@return integer? action
---@return boolean replaying
---@return boolean? reset
function M.replay(q, obj, me, remote, gq, run_anim, here)
  if not (obj and remote) or remote.group ~= me.group or remote.map ~= me.map or obj.var ~= remote.var or obj.look ~= remote.look then
    return nil, false, true
  end
  if not q then return nil, false end
  if gq ~= 0 then return nil, true end -- one is already waiting in the stub
  here = here or function(s) if s.group == me.group and s.map == me.map then return s.x, s.y end end
  for i, s in ipairs(q) do
    local x, y = here(s)
    if x == obj.x and y == obj.y then
      for _ = 1, i do table.remove(q, 1) end
      local a = M.catch_up(s.act, #q)
      -- the player's run needs the player's sheet: the same speed with the walking frames otherwise
      if a >= M.PLAYER_RUN and a < M.PLAYER_RUN + 4 and not (run_anim and obj.var == nil) then a = a - M.PLAYER_RUN + M.WALK_FAST end
      return M.to_local(a), true
    end
  end
  return nil, false
end

-- ---- catching up, and the ghost across a map connection -----------------------
-- After a network stall the steps arrive in a burst and the ghost, replaying each at the partner's own speed, would keep the
-- stall's delay until the partner stops. A step is taken faster when the steps still queued behind it (lead) add up to
-- M.CATCHUP_DELAY frames or more at that step's speed: one speed faster, or at the game's fastest (the ice slide's 2 frames a
-- tile) from M.CATCHUP_SLIDE frames. A jump stays a jump. In time, not in steps: one step queued is a walk's 16 frames behind
-- (caught up), but only 4 of the Mach Bike's, whose steps are shorter than an 80 ms trip (a lead of one or two is its normal).
M.CATCHUP_DELAY, M.CATCHUP_SLIDE = 12, 48
M.SLIDE = 0x31
-- per action group (Emerald numbering): its frames a tile and the next faster group
-- slow walk 32 -> walk 16 -> fast walk / run 8 -> water current 6 / fastest walk 4 -> slide 2
local SPEED = { [0x04] = 32, [0x08] = 16, [0x15] = 8, [0x35] = 8, [0x29] = 6, [0x2D] = 4, [0x31] = 2 }
local FASTER = { [0x04] = 0x08, [0x08] = 0x15, [0x15] = 0x2D, [0x35] = 0x2D, [0x29] = 0x2D, [0x2D] = 0x31, [0x31] = 0x31 }
--- The faster action id that closes the gap when the ghost lags behind the partner.
---@param a integer action id
---@param lead integer? steps behind
---@return integer
function M.catch_up(a, lead)
  local first, d = M.step_of(a)
  local behind = first and SPEED[first] and (lead or 0) * SPEED[first] or 0
  if behind < M.CATCHUP_DELAY then return a end
  local to = behind >= M.CATCHUP_SLIDE and M.SLIDE or FASTER[first]
  return to + d - 1
end

function M.map_shifting(o, loc)
  return o ~= nil and loc ~= nil and loc.x ~= nil and math.abs(o.x - loc.x) + math.abs(o.y - loc.y) > 2
end

-- The engine keeps an object only inside the camera's window (RemoveObjectEventIfOutsideView, both games): -9..+10 tiles across
-- and -7..+9 down from the player. The live grid holds MAP_OFFSET (7) tiles of the maps around this one.
M.GRID_MARGIN = K.MAP_OFFSET or 7
M.KEEP_X0, M.KEEP_X1, M.KEEP_Y0, M.KEEP_Y1 = -9, 10, -7, 9

--- Whether the two players can see each other: r is inside the engine's window around me, on me's map or across a connection (rel:
--- Geo:rel). The window leans one tile to a side; it is taken at its wider reach both ways, so both games answer the same.
---@param me table?
---@param r table?
---@param rel function?
---@return boolean
function M.in_sight(me, r, rel)
  if not (me and r) then return false end
  local dx, dy
  if r.group == me.group and r.map == me.map then dx, dy = r.x - me.x, r.y - me.y
  elseif rel then dx, dy = rel(me, r) end
  return dx ~= nil and math.abs(dx) <= math.max(-M.KEEP_X0, M.KEEP_X1) and math.abs(dy) <= math.max(-M.KEEP_Y0, M.KEEP_Y1)
end

--- Where the partner's following Pokemon stands, as an offset from their tile: the tile they walked off last (a turn keeps it;
--- two tiles are a ledge's jump). nil when no step led here (first sight, a warp, a map that is not connected). rel: Geo:rel.
---@param prev table? the position before, with its own `trail`
---@param new table
---@param rel function?
---@return integer[]?
function M.trail(prev, new, rel)
  if not prev then return nil end
  local dx, dy
  if prev.group == new.group and prev.map == new.map then dx, dy = prev.x - new.x, prev.y - new.y
  elseif rel then dx, dy = rel(new, prev) end
  if not dx or math.abs(dx) + math.abs(dy) > 2 then return nil end
  if dx == 0 and dy == 0 then return prev.trail end
  return { dx, dy }
end

--- The partner's position r as the ghost shows it on this player's grid: on a map connected to me's (rel: Geo:rel, the maps laid
--- side by side as the game lays them), inside the grid's margin and the engine's window around the player, a copy on me's map
--- with the tile there; otherwise r itself (on me's map already, or elsewhere: no ghost). dims: me's map { w, h } (Geo:map).
---@param me table
---@param r table?
---@param rel function?
---@param dims table?
---@return table?
function M.on_grid(me, r, rel, dims)
  if not r or (r.group == me.group and r.map == me.map) or not (rel and dims) then return r end
  local dx, dy = rel(me, r)
  if not dx then return r end
  local x, y, m = me.x + dx, me.y + dy, M.GRID_MARGIN
  if x < -m or y < -m or x >= dims.w + m or y >= dims.h + m then return r end
  if dx < M.KEEP_X0 or dx > M.KEEP_X1 or dy < M.KEEP_Y0 or dy > M.KEEP_Y1 then return r end
  local s = {}
  for k, v in pairs(r) do s[k] = v end
  s.group, s.map, s.x, s.y = me.group, me.map, x, y
  return s
end

return M
