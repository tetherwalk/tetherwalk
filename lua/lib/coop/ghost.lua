-- SPDX-License-Identifier: GPL-3.0-or-later

-- The partner's ghost in the overworld: where its follower stands, its look, the replay of its steps, and the objects the stub shows
-- for it (avatar, blob shadow, icon).
local syms = require("data.symbols")
local partner = require("lib.partner")
local mailbox = require("lib.mailbox")
local save = require("lib.save")
local loader = require("lib.loader")
local art = require("lib.art")
local follow = require("lib.follow")
local peers = require("lib.peers")
local bubble = require("lib.bubble")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local M, Coop = C.M, C.Coop

-- an elevation no player ever stands on (the game never stores 15 for one): objects on it collide with nobody
M.NO_COLLISION_ELEV = 0xF

--- where a partner's follower stands: one tile behind the partner's real tile `r` along the way he faces (when his ghost is drawn
--- elsewhere, the follower still keeps behind the real tile). nil: he has no follower out, or no ghost to follow. The table has no
--- avatar variant (the follower never rides or surfs). A trio uses it for each ghost (r1 or r2 of _ghost_targets).
---@param r table the partner's real position
---@return table? the follower's target position
function Coop:_follower_target(r)
  if not (r and r.fol) then return nil end
  local a = partner.AHEAD[partner.AHEAD[r.dir] and r.dir or 1]
  return { group = r.group, map = r.map, x = r.x - a[1], y = r.y - a[2], dir = r.dir, elev = r.elev, gender = r.gender, fol = r.fol }
end

--- The partner's avatar state on the ghost: the spare graphics id takes the graphics info of the variant (bike, surf,
--- dive; normal on foot) before the ghost is spawned, because the game reads the info when it creates the sprite. A duo only (a trio's
--- ghosts are not told apart by state). Without the art in place, or a variant the game has no sheet for, the normal info stays.
---@param gfx integer graphics id of the ghost
---@param var string? avatar variant (bike, surf, dive), nil on foot
---@param viewer table the sprite's viewer table
function Coop:_ghost_style(gfx, var, viewer)
  if self.trio then self.ghost_var = nil; return end
  self.ghost_var = var
  local info = art.avatar_info(viewer, gfx, var) or art.avatar_info(viewer, gfx, nil)
  local addr = require("data.sprites").GFX_INFO_PTRS + gfx * 4
  if info and self.env.mem.read32(addr) ~= info then loader.write_rom(self.env, addr, string.pack("<I4", info)) end
end

--- The partner's own steps on a ghost (lib/partner.lua replay): the next one goes into the stub's slot of that ghost
--- (one key for slot 1 and one for the trio's slot 2). Returns true when the ghost is the replay's this frame and the plan leaves it alone.
--- slot: 1 or 2; r: the position it shows on this map's grid (_ghost_targets); src: the table holding that partner's queued steps
--- (self in a duo, the seat's peers entry in a trio); view: the sprite's viewer table; other: the other ghost's target.
--- A ghost drawn away from the partner's real tile is the plan's (_shown_remote1: on the player's own tile, or the other ghost's, it
--- is drawn beside; behind in a scene). The test is _shown_remote1's own, on this frame's positions: the drawn tile it remembers is
--- the last frame's. A queued step on a connected map is placed on this map's grid through Geo:rel.
---@param pos table this player's position
---@param slot integer 1 or 2
---@param obj table? the ghost object in the game
---@param r table? position the ghost shows
---@param src table queued steps of that partner
---@param view table the sprite's viewer table
---@param other table? the other ghost's target
---@return boolean
function Coop:_replay(pos, slot, obj, r, src, view, other)
  local key = slot == 2 and "GQ2" or "GQ1"
  local scene = partner.SCENE_BEHIND and (self.scene or self.ls_out or self.ls_in)
  local function on(p) return p and p.x == r.x and p.y == r.y and p.group == r.group and p.map == r.map end
  if r and (scene or on(pos) or on(other)) then r = nil end
  local gq = self.box:u8(key)
  local run_anim = obj and obj.gfx and art.avatar_info(view or (self.is_host and "host" or "guest"), obj.gfx, nil) ~= nil
  local function here(s)
    if s.group == pos.group and s.map == pos.map then return s.x, s.y end
    local dx, dy = self.geo:rel(pos, s)
    if dx then return pos.x + dx, pos.y + dy end
  end
  local a, busy, off = partner.replay(src and src.steps, obj, pos, r, gq, run_anim, here)
  if a then self.box:set_u8(key, a) end
  if off then
    if src then src.steps = nil end -- somewhere else (another map, another avatar state, no ghost): nothing to replay
    if gq ~= 0 then self.box:set_u8(key, 0) end
  end
  return busy
end

-- the sprite `sp` is a live surf blob that follows object `id` (the field effect's callback and data[2]; struct Sprite 0x44 bytes)
local function blob_live(mem, sp, id)
  local at = A.gSprites + sp * 0x44
  return mem.read8(at + 0x3E) & 1 == 1 and mem.read32(at + 0x1C) == A.UpdateSurfBlobFieldEffect | 1 and mem.read16(at + 0x32) == id
end
M.BLOB_RETRY = 30 -- frames before a refused blob (no free sprite) is asked again

--- the surf blob under the duo's ghost while the partner surfs (the game's own effect, patches/coop.c CMD_BLOB), and away
--- when not. The blob is checked in the game every frame, never trusted to a remembered id: a map load or a battle frees every sprite.
--- nil on a game whose data do not name the effect (the ghost surfs without it).
---@param obj table? the partner's ghost object
---@return table? a mailbox command
function Coop:_blob_cmd(obj)
  if not (A.FldEff_SurfBlob and A.UpdateSurfBlobFieldEffect and A.gSprites) then return nil end
  local b = self.blob
  if b and not blob_live(self.env.mem, b.sp, b.obj) then b = nil; self.blob = nil end
  local want = obj and obj.var == "surf" and not self.trio
  if want and not b and self.frame - (self.blob_at or -M.BLOB_RETRY) >= M.BLOB_RETRY then
    return { cmd = mailbox.CMD.BLOB, arg = 1, obj = obj.id, x = obj.x + K.MAP_OFFSET, y = obj.y + K.MAP_OFFSET }
  elseif b and not (want and b.obj == obj.id) then
    return { cmd = mailbox.CMD.BLOB, arg = 0, obj = b.sp }
  end
  return nil
end

-- the sprite `sp` is a live busy icon of ours over object `id` (the stub's mark in data[7], the ghost's object id in data[0])
local function icon_live(mem, sp, id, arg)
  local at = A.gSprites + sp * 0x44
  return mem.read8(at + 0x3E) & 1 == 1 and mem.read16(at + 0x3C) == M.ICON_MARK and mem.read16(at + 0x2E) == id
    and (arg == nil or mem.read16(at + 0x30) == arg) -- data[1]: which icon (patches/coop.c CMD_ICON)
end
M.ICON_MARK = 0x4B5A -- patches/coop.c ICON_MARK
M.ICON_RETRY = 30 -- frames before a refused icon (no free sprite) is asked again

--- the "busy" icon (the game's question-mark effect, patches/coop.c CMD_ICON) over each ghost whose partner is reported as
--- busy (a menu, a talk, a sign: ov_peer holds "busy"). The sender's 10-frame hysteresis (own_view) decides when that starts and ends.
--- The icon follows its ghost in the stub and removes itself with the ghost; it is checked in the game every frame (a map load frees
--- every sprite). nil on a game whose data do not name the effect: no icon.
---@param obj table? first ghost object
---@param obj2 table? second ghost object
---@return table? a mailbox command
function Coop:_icon_cmd(obj, obj2)
  if not (A.FldEff_QuestionMarkIcon and A.gSprites) then return nil end
  self.icons = self.icons or {}
  self.icon_at = self.icon_at or {}
  local hide = self.ghosts_shown == false
  local shared = self.scene ~= nil and self.scene.state == "shared" or self.screen.sync == true -- both in the same dialogue: no bubble
  for slot = 1, 2 do
    local o = slot == 1 and obj or obj2
    local seat
    if self.trio and self.seat then seat = peers.ghost_seat(self.seat, slot)
    elseif slot == 1 then seat = self.is_host and 1 or peers.HOST_SEAT end
    local kind = o and not hide and seat and not shared and self.bz_peer and self.bz_peer[seat] or nil
    local want = kind and bubble.ICON[kind] or false
    local b = self.icons[slot]
    if b and not icon_live(self.env.mem, b.sp, b.obj, b.arg) then b = nil; self.icons[slot] = nil end
    if want and not b and self.frame - (self.icon_at[slot] or -M.ICON_RETRY) >= M.ICON_RETRY then
      return { cmd = mailbox.CMD.ICON, arg = want, obj = o.id, slot = slot }
    elseif b and not (want == b.arg and b.obj == o.id) then
      return { cmd = mailbox.CMD.ICON, arg = 0, obj = b.sp, slot = slot }
    end
  end
  return nil
end

--- The ghost object with local id `lid` in the game: the live one (never a remembered slot), the extra copy to remove and the slot kept.
--- `cur` is the slot this game remembers; it wins when it is one of the objects found.
---@param lid integer local id of the ghost object
---@param cur integer? the slot this game remembers
---@return table? obj the live ghost object (id, x, y, dir, moving, gfx, var)
---@return integer? extra id of a stray copy to remove
---@return integer? id the slot kept
function Coop:_ghost_obj(lid, cur)
  local ids = self.save:objects_with(lid)
  local keep, extra = ids[1], nil
  for _, id in ipairs(ids) do if id == cur then keep = id end end
  for _, id in ipairs(ids) do if id ~= keep then extra = id end end
  local obj
  if keep then
    local o = self.save:object(keep)
    -- a movement that has ended is not one in progress: the stub releases it before running the next command
    obj = { id = keep, x = o.x, y = o.y, dir = o.dir, moving = o.moving and not o.finished, gfx = o.gfx,
      var = lid == mailbox.PARTNER_LOCAL_ID and self.ghost_var or nil }
  end
  return obj, extra, keep
end

--- Where each ghost stands for: the position it shows and the viewer table of its sprite. A duo (and a trio left with one other)
--- keeps the duo's one ghost on self.remote; a trio puts each other seat on its own ghost (peers.ghost_slot, per-peer model).
--- each position is placed on this map's grid (lib/partner.lua on_grid: a partner on a connected map stays drawn across
--- the seam), and the fifth and sixth results are the tables holding each ghost's queued steps (nil: no replay, the plan follows).
---@param pos table this player's position
---@return table? r1
---@return table? r2
---@return table? v1
---@return table? v2
---@return table? src1
---@return table? src2
function Coop:_ghost_targets(pos)
  local dims = self.geo:map(pos.group, pos.map) or nil
  local function grid(r) return partner.on_grid(pos, r, self.geo_rel, dims) end
  if not (self.trio and self.peers and self.seat) then
    local r = self.partner_present and self.remote or nil
    return grid(r), nil, nil, nil, r and self or nil, nil
  end
  local out, view, src = {}, {}, {}
  for _, s in ipairs(peers.present(self.peers, self.seat, true)) do
    local k = peers.ghost_slot(self.seat, s)
    out[k] = (not self.peer_silent) and self.peers[s].remote or nil
    view[k] = s == peers.HOST_SEAT and "guest" or "host" -- the host's sprite is the "guest" viewer's partner (lua/data/sprites.lua)
    src[k] = out[k] and self.peers[s] or nil
  end
  -- a first slot with nobody keeps the duo's ghost on self.remote (as _shown_remote did), with no replay
  if out[1] == nil then out[1] = self.partner_present and self.remote or nil end
  return grid(out[1]), grid(out[2]), view[1], view[2], src[1], src[2]
end

--- A tile the partner's sprite may stand on: inside the current map (lib/follow.lua in_map: the live grid's border and a connection's
--- rows are not the map), walkable, and with no object on it (this player's included, the partner's own sprite aside).
---@param x integer
---@param y integer
---@return boolean
function Coop:_tile_free(x, y)
  local mem = self.env.mem
  if not follow.in_map(mem, A.gMapHeader, x, y) or not follow.walkable(mem, x, y) then return false end
  for i = 0, save.OBJ_COUNT - 1 do
    local o = self.save:object(i)
    if o and o.active and not mailbox.is_ghost(o.local_id) and o.x == x and o.y == y then return false end
  end
  return true
end

M.APART_RECHECK = 6 -- frames before a "no free tile" answer is asked again (a person may have moved away, a map may have just loaded)

local HELD_KEYS = 0x2C -- struct Main's heldKeys
local DPAD = { [0x10] = { 1, 0 }, [0x20] = { -1, 0 }, [0x40] = { 0, -1 }, [0x80] = { 0, 1 } } -- right, left, up, down

--- A sprite drawn aside (both on one real tile) stands where nobody is: held towards, it lets the player through, so it cannot
--- shut a one-tile passage or keep them off a trigger tile. Solid otherwise: a talk finds it only at the player's elevation.
---@param pos table this player's position
---@param obj table? the live ghost object
---@param shown table? where the sprite is meant to stand
---@param r table? the partner's real position
function Coop:_ghost_pass(pos, obj, shown, r)
  if not obj then return end
  local m = self.env.mem
  local at = self.save:object_addr(obj.id) + 0x0B
  local b, pass = m.read8(at), false
  if shown and r and r.x == pos.x and r.y == pos.y and (shown.x ~= r.x or shown.y ~= r.y) then
    local keys = m.read16(A.gMain + HELD_KEYS)
    for mask, d in pairs(DPAD) do
      if keys & mask ~= 0 and obj.x == pos.x + d[1] and obj.y == pos.y + d[2] then pass = true end
    end
  end
  if pass then
    if b & 0xF ~= M.NO_COLLISION_ELEV then m.write8(at, b | M.NO_COLLISION_ELEV) end
  elseif b & 0xF == M.NO_COLLISION_ELEV and b >> 4 ~= M.NO_COLLISION_ELEV then
    m.write8(at, (b & 0xF0) | (b >> 4)) -- the other nibble still holds the elevation it had
  end
end

--- Where the partner's sprite stands: their real position, except in two cases where it is drawn on a free tile instead. Only the sprite moves: neither real position does.
---   1. Both real tiles are the same (a shared arrival or warp, a game start, a state load, a scene): never on the player's tile; on the
---      first free tile beside the player (lib/partner.lua apart: in a scene first the one behind, then the tiles beside the player
---      for its facing). The one place the two share a tile is where no tile beside the player is free (a log line says where).
---   2. A shared scene (this game asks or follows one, or runs one) with the partner on its own tile: one tile behind it, along the
---      way it faced when it got there (lib/partner.lua behind), or on the real tile when that one is not free.
--- The tile is chosen once per real tile and kept while it stays free, so a turn on the spot does not send the sprite round the player;
--- when the two separate (or the scene ends) the real tile is the target again and the sprite walks there.
---@param pos table this player's position
---@param r table? the partner's real position
---@param slot? integer 1 or 2
---@return table? the position to draw
function Coop:_shown_remote(pos, r, slot)
  slot = slot or 1
  if r == nil and slot == 1 then r = self.partner_present and self.remote or nil end
  self.ghost_shown = self.ghost_shown or {}
  self.drawn_s = self.drawn_s or {}
  local out = self:_shown_remote1(pos, r, slot)
  self.ghost_shown[slot] = out and { x = out.x, y = out.y, map = out.map, group = out.group } or nil
  return out
end

function Coop:_shown_remote1(pos, r, slot)
  local function drop() self.drawn_s[slot] = nil end
  if not r or r.group ~= pos.group or r.map ~= pos.map then drop(); return r end
  local scene = partner.SCENE_BEHIND and (self.scene or self.ls_out or self.ls_in) and true or false
  local stacked = r.x == pos.x and r.y == pos.y
  -- the other ghost's tile is as taken as the player's
  local other = self.ghost_shown[3 - slot]
  if other and other.map == r.map and other.group == r.group and r.x == other.x and r.y == other.y and not stacked then stacked = true end
  if not (scene or stacked) then drop(); return r end
  local key = string.format("%d:%d:%d:%d:%s", pos.group, pos.map, r.x, r.y, scene and "s" or "b")
  local d = self.drawn_s[slot]
  local keep = d and d.key == key
  if keep then
    if d.sx == r.x and d.sy == r.y then keep = self.frame - d.at < M.APART_RECHECK -- the answer was "no free tile"
    else keep = self:_tile_free(d.sx, d.sy) end
  end
  if not keep then
    local free = function(fx, fy)
      if other and other.map == pos.map and other.group == pos.group and other.x == fx and other.y == fy then return false end
      return self:_tile_free(fx, fy)
    end
    local x, y
    if stacked then x, y = partner.apart(r.x, r.y, pos.dir, r.dir, scene, free)
    else x, y = partner.behind(r.x, r.y, r.dir, free) end
    if stacked and not x and not (d and d.key == key) then
      self.env.log(string.format("partner drawn on the player's tile: no free tile beside %d,%d on map %d.%d", pos.x, pos.y, pos.group, pos.map))
    end
    d = { key = key, at = self.frame, sx = x or r.x, sy = y or r.y }
    self.drawn_s[slot] = d
  end
  if d.sx == r.x and d.sy == r.y then return r end
  local s = {}
  for k, v in pairs(r) do s[k] = v end
  s.x, s.y = d.sx, d.sy
  return s
end
