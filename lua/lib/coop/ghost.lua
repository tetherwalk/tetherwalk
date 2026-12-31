-- SPDX-License-Identifier: GPL-3.0-or-later

-- The partner's ghost in the overworld: where its follower stands, its look, the replay of its steps, and the objects the stub shows
-- for it (avatar, blob shadow, icon).
local syms = require("data.symbols")
local partner = require("lib.partner")
local mailbox = require("lib.mailbox")
local save = require("lib.save")
local loader = require("lib.loader")
local art = require("lib.art")
local skin = require("lib.skin")
local rom = require("lib.rom")
local follow = require("lib.follow")
local peers = require("lib.peers")
local bubble = require("lib.bubble")
local crownart = require("lib.crownart")
local duel = require("lib.duel")
local sprites = require("data.sprites")
local A, K = syms.addr, syms.const
local SPRITES, SPRITE_BYTES = 64, 0x44 -- gSprites, struct Sprite
local C = require("lib.coop.common")
local M, Coop = C.M, C.Coop

-- an elevation no player ever stands on (the game never stores 15 for one): objects on it collide with nobody
M.NO_COLLISION_ELEV = 0xF
M.FLOOR_ELEV = 3 -- ordinary floor (the game's ELEVATION_DEFAULT)

--- where a partner's follower stands: on the tile the partner walked off last (lib/partner.lua trail; kept behind their real tile
--- when the ghost is drawn elsewhere), looking at them. nil: no follower out, no ghost to follow, or no step seen yet. The table
--- has no avatar variant (the follower never rides or surfs; a game that puts it away sends no id). A trio uses it for each ghost.
---@param r table the partner's real position
---@return table? the follower's target position
function Coop:_follower_target(r)
  local t = r and r.fol and r.trail
  if not t then return nil end
  local dx, dy = -t[1], -t[2]
  local dir = math.abs(dx) > math.abs(dy) and (dx > 0 and 4 or 3) or (dy > 0 and 1 or 2)
  return { group = r.group, map = r.map, x = r.x + t[1], y = r.y + t[2], dir = dir, elev = r.elev, gender = r.gender, fol = r.fol }
end

--- A trio's two ghosts as they can be drawn. The game reads a sprite's sheet by graphics id, so two ghosts with the same one
--- (same viewer table, same gender) cannot show two avatar states: both walk then. Otherwise each keeps its own, as in a duo.
---@param r1 table?
---@param r2 table?
---@param v1 string?
---@param v2 string?
---@return table?
---@return table?
function Coop:_trio_looks(r1, r2, v1, v2)
  local function gfx(r, v) return sprites.partner_gfx[v or "host"][r.gender == 1 and 1 or 0] end
  if not (self.trio and r1 and r2) or r1.var == r2.var or gfx(r1, v1) ~= gfx(r2, v2) then return r1, r2 end
  local function on_foot(r)
    local out = {}
    for k, v in pairs(r) do out[k] = v end
    out.var = nil
    return out
  end
  return on_foot(r1), on_foot(r2)
end

--- Both players are the same character unless each keeps their own (the setting `siblings`): a partner who joins with the other one
--- takes ours a few frames later and is drawn as ours from the first. Emerald's two characters have different colours in one palette:
--- the other one, drawn for those frames, repainted our own character.
---@param pos table this player's position
---@param r table? position the ghost shows
---@return table? r
function Coop:_as_siblings(pos, r)
  if not r or not pos.gender or r.gender == pos.gender then return r end
  -- mixed: they are drawn as themselves; on Emerald only with a palette place of their own (`look`, _skin_tick), else as mine
  if self.screen.mixed and (not self:_two_palettes() or r.look) then return r end
  local out = {}
  for k, v in pairs(r) do out[k] = v end
  out.gender = pos.gender
  return out
end

--- Emerald: the two characters have different colours in one palette, so the other one needs a place of its own.
---@return boolean
function Coop:_two_palettes() return require("lib.story_side").ready() end

--- The rival's character can be mine (story side = the partner's character). Their sheet uses the special palette place, which
--- the partner of the other character needs: meanwhile the rival uses my own place, which holds the same colours. `apart`: such
--- a partner is in the room. Returns the graphics ids of the rival that need no place of their own.
---@param gender integer my character
---@param apart boolean
---@return table<integer, boolean>
function Coop:_rival_places(gender, apart)
  local mem, free = self.env.mem, {}
  local story = require("lib.story_side")
  local moved = self.rival_moved or {}
  for char = 0, 1 do
    local mine = apart and char == gender
    for _, id in ipairs(story.RIVAL[char]) do
      local info = mem.read32(sprites.GFX_INFO_PTRS + id * 4)
      if (mine or moved[id]) and rom.has(info) then
        local b = mem.read8(info + 0x0C)
        local want = b & 0xF0 | (mine and 0 or skin.PLACE_SPECIAL)
        if b ~= want then loader.write_rom(self.env, info + 0x0C, string.char(want)) end
        moved[id] = mine or nil
      end
      -- the partner's character: the rival's colours are theirs, the two can share the place
      free[id] = apart or nil
    end
  end
  self.rival_moved = moved
  if apart then -- the rivals already on the map, and the ones the game makes again
    for i = 0, save.OBJ_COUNT - 1 do
      local o = self.save:object(i)
      if o and o.active and moved[o.gfx] and not mailbox.is_ghost(o.local_id) then
        local at = A.gSprites + mem.read8(self.save:object_addr(i) + 4) * SPRITE_BYTES + 4
        local attr = mem.read16(at)
        if attr >> 12 == skin.PLACE_SPECIAL then mem.write16(at, attr & 0x0FFF) end
      end
    end
  end
  return free
end

--- The partner's avatar state on the ghost: the spare graphics id takes the graphics info of the variant (bike, surf,
--- dive; normal on foot) before the ghost is spawned, because the game reads the info when it creates the sprite (a trio: each ghost
--- as _trio_looks says). Without the art in place, or a variant the game has no sheet for, the normal info stays.
---@param gfx integer graphics id of the ghost
---@param var string? avatar variant (bike, surf, dive), nil on foot
---@param viewer table the sprite's viewer table
---@param slot integer? 2 for a trio's second ghost
---@param look integer? the look of their own to draw it with (lib/skin.lua look), nil = our character's palette
function Coop:_ghost_style(gfx, var, viewer, slot, look)
  if slot == 2 then self.ghost2_var, self.ghost2_look = var, look else self.ghost_var, self.ghost_look = var, look end
  local info = art.avatar_info(viewer, gfx, var) or art.avatar_info(viewer, gfx, nil)
  -- Two ghosts with one graphics id share this pointer, and the game reads it again when it comes back from a menu or a battle: while
  -- either has a look of their own it holds the special place, so that the game loads the palettes; _skin_places then sets each sprite.
  local other_look, other_gfx
  if slot == 2 then other_look, other_gfx = self.ghost_look, self.ghost_gfx else other_look, other_gfx = self.ghost2_look, self.ghost2_gfx end
  if slot == 2 then self.ghost2_gfx = gfx else self.ghost_gfx = gfx end
  if info and (look or other_look and other_gfx == gfx) then info = self.skin:dress(info, slot) end
  local addr = sprites.GFX_INFO_PTRS + gfx * 4
  if info and self.env.mem.read32(addr) ~= info then loader.write_rom(self.env, addr, string.pack("<I4", info)) end
end

--- The looks (lib/skin.lua: skin tone, clothes and hair colour): this player's own settings and what the partners say of theirs, put in force
--- in this game, and how the partners' ghosts are to be drawn (`look` on their positions). The map has the special characters' palette
--- place for one look besides ours and, when a room for three has three different ones, their reflection's place for the other.
---@param pos table this player's position
function Coop:_skin_tick(pos)
  local rules = self:_rules()
  local own = self.skin:worn(rules.own_skin, rules.own_clothes, rules.own_hair, pos.gender)
  local two = self.screen and self.screen.mixed and self:_two_palettes()
  local function look_of(r) -- as the character their ghost is drawn as (_as_siblings)
    if not r then return end
    local l = self.skin:worn(r.tone, r.clothes, r.hair, self.screen and self.screen.mixed and r.gender or pos.gender)
    if two and r.gender ~= pos.gender then l = skin.as(l, r.gender) end
    return l
  end
  local others, theirs = {}, nil
  local here = {} -- the partners whose ghost can be on this map, by ghost slot
  if self.trio then
    for _, s in ipairs(self:_trio_present()) do others[#others + 1] = self.peers[s].remote end
    theirs = look_of((self.peers[self:_trio_counterpart()] or {}).remote) -- the ally: whose picture a battle shows
    local dims = self.geo:map(pos.group, pos.map) or nil
    for slot = 1, 2 do
      local p = self.peers[peers.ghost_seat(self.seat, slot) or false]
      local r = p and p.present and partner.on_grid(pos, p.remote, self.geo_rel, dims)
      if r and r.group == pos.group and r.map == pos.map then here[slot] = p.remote end
    end
  elseif self.partner_present and self.remote then
    others[1] = self.remote
    theirs = look_of(self.remote)
  end
  local apart_chars = false
  if two then for _, r in ipairs(others) do if r.gender ~= pos.gender then apart_chars = true end end end
  local free = two and self:_rival_places(pos.gender, apart_chars) or {}
  if #others > 0 and self.frame % M.LOOK_RECHECK == 0 then
    local ids = {}
    for i = 0, save.OBJ_COUNT - 1 do
      local o = self.save:object(i)
      if o and o.active and o.gfx and not free[o.gfx] and not mailbox.is_ghost(o.local_id) then ids[#ids + 1] = o.gfx end
    end
    self.skin_taken = self.skin:taken(ids)
    self.skin_taken_third = self.trio and self.skin:taken(ids, skin.PLACE_THIRD) or false
  end
  -- `map`: the look in the special place (false = the game's colours); `third`: the second one's, nil = none
  local map, third = theirs or false, nil
  if self.trio then
    local shared = look_of(others[1])
    for i = 2, #others do if look_of(others[i]) ~= shared then shared = nil end end
    map = shared or false
    local apart = {} -- the ones on this map who do not look as I do
    for slot = 1, 2 do
      if here[slot] and look_of(here[slot]) ~= own then apart[#apart + 1] = { slot = slot, look = look_of(here[slot]) } end
    end
    if #apart == 1 then
      map = apart[1].look or false
    elseif #apart == 2 and apart[1].look == apart[2].look then
      map = apart[1].look or false
    elseif #apart == 2 then
      if self.skin_taken or self.skin_taken_third then
        map = false
      else
        map, third = apart[1].look or false, apart[2].look or false
      end
    end
  end
  local due = self.frame % 8 == 0 or own ~= self.skin.own or theirs ~= self.skin.theirs or (map or nil) ~= self.skin.map
    or third ~= self.skin.third
  -- on foot the game repaints the character at once (_story); on a bike or in the water it does at the next map or menu
  if due and self.skin:apply(pos.gender, own, theirs, #others > 0, map, third) then self.skin_paint = true end
  if #others == 0 then return end
  for _, r in ipairs(others) do r.look = self.skin:look(self.skin_taken, look_of(r) or false) end
  if self.skin.third ~= nil then
    -- the second place is filled by the game when it draws the first partner: until that one stands there so, the other wears mine
    local first = self.save:objects_with(mailbox.PARTNER_LOCAL_ID)[1]
    local loaded = first and here[1] and self.ghost_look == here[1].look
    if not loaded and here[2] and (here[2].look or 0) >= skin.THIRD then here[2].look = nil end
    if first then self:_hide_reflection(first) end
  end
  if self.trio then self:_skin_places(here) end
end

--- Each of a room for three's ghosts in the palette place of its look: the player's (mine), the special characters' or their
--- reflection's. Written on the sprite itself, every frame it differs, because the game makes the sprites again from the graphics info.
---@param here table the partners on this map, by ghost slot
function Coop:_skin_places(here)
  local any = (here[1] and here[1].look) or (here[2] and here[2].look)
  for slot, lid in ipairs({ mailbox.PARTNER_LOCAL_ID, mailbox.GHOST2_LOCAL_ID }) do
    local r, id = here[slot], self.save:objects_with(lid)[1]
    if r and id and (any or self.skin_placed) then
      local at = A.gSprites + self.env.mem.read8(self.save:object_addr(id) + 4) * SPRITE_BYTES + 4 -- its spriteId; attr2
      local want = not r.look and 0 or r.look >= skin.THIRD and skin.PLACE_THIRD or skin.PLACE_SPECIAL
      local attr = self.env.mem.read16(at)
      if attr >> 12 ~= want then self.env.mem.write16(at, attr & 0x0FFF | want << 12) end
    end
  end
  self.skin_placed = (self.skin_placed or any) and true or false -- from then on: a ghost made again may keep the special place
end

--- The first partner's reflection is drawn with the place the second one's colours are in: it is not drawn at all. The game keeps
--- the object's "has a reflection" bit and so makes no other one until the next time it steps into water.
---@param id integer object event of the first partner's ghost
function Coop:_hide_reflection(id)
  local mem = self.env.mem
  for i = 0, SPRITES - 1 do
    local at = A.gSprites + i * SPRITE_BYTES
    -- priority 3 and palette place 11, the event's id and local id in data[0] and data[1], in use
    if mem.read16(at + 4) & 0xFC00 == 0x0C00 | skin.PLACE_THIRD << 12 and mem.read16(at + 0x2E) == id
      and mem.read16(at + 0x30) == mailbox.PARTNER_LOCAL_ID then
      local flags = mem.read8(at + 0x3E)
      if flags & 1 == 1 then mem.write8(at + 0x3E, flags & ~1) end
    end
  end
end
M.LOOK_RECHECK = 15 -- frames between two looks at whether another character on the map needs the partner's palette place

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

-- ---- the slot a field move is waiting for ----
-- A field move's script (or the party menu) leaves the Pokemon's party slot in gFieldEffectArguments[0], asks, and the game reads it
-- later: after the answer, or after the player's pose. In the game alone nobody else moves meanwhile. A partner's ghost does, and
-- each footprint, rustle of grass, ripple or splash it makes puts its own place there; the game would then take that number for a
-- party slot and look for a Pokemon far past the party. Nothing else of the game's keeps a value there from one frame to the
-- next, so while a script runs or the controls are locked the word is always a party slot when a frame ends.
local PARTY_SIZE = 6
local SCRIPT_RUNNING, SCRIPT_NONE = 0, 2 -- sGlobalScriptContextStatus
local MODE_COMMANDS, MODE_WAIT = 1, 2 -- ScriptContext.mode (+1): goes through its commands, or waits for something (a text)
local PREVENT_STEP = 6 -- struct PlayerAvatar: set while the player's pose for a field move plays (24 frames), and all the time one fishes
local POSE_FRAMES = 120 -- longer than any pose: after them it is something else, and the partner's effects wait no more

--- Is there a script or a lock, so that a field move may be waiting for its slot?
---@param mem table
---@return boolean
local function slot_waits(mem)
  return mem.read8(A.sGlobalScriptContextStatus) ~= SCRIPT_NONE or mem.read8(A.sLockFieldControls) ~= 0
end

--- Every frame, before anything else: the slot a field move left is put back when an effect has written over it.
function Coop:_slot_tick()
  local mem, at = self.env.mem, A.gFieldEffectArguments
  if not at or self.test and self.test.failed then return end
  if not (self.save:overworld() and slot_waits(mem)) then self.move_slot, self.move_result, self.pose = nil, nil, nil return end
  self.pose = mem.read8(A.gPlayerAvatar + PREVENT_STEP) ~= 0 and (self.pose or 0) + 1 or 0
  if self:_mid_frame() then return end -- an effect may be reading its own arguments right now; the next call comes before anybody else reads
  local slot, res = mem.read32(at), mem.read16(A.gSpecialVar_Result)
  local fresh = res ~= self.move_result
  self.move_result = res
  if slot < PARTY_SIZE then self.move_slot = slot return end
  -- written over in the very frame it was set: the script has just found the slot (its result) and waits for its first text
  if res < PARTY_SIZE and (not self.move_slot or fresh and mem.read8(A.sGlobalScriptContextStatus) == SCRIPT_RUNNING
      and mem.read8(A.sGlobalScriptContext + 1) == MODE_WAIT) then self.move_slot = res end
  self.move_slot = self.move_slot or 0
  mem.write32(at, self.move_slot)
  local me = self.save:object(self.save:player_object_id())
  if me and me.active then mem.write32(at + 4, me.dir) end -- the other word the game keeps for a frame: where the player looks (Secret Power)
end

--- May the game read the slot in the next frame? The effects the stub makes (blob, icon, dust) write there just before, so they wait.
---@return boolean
function Coop:_slot_due()
  local mem = self.env.mem
  if not slot_waits(mem) then return false end
  return mem.read8(A.gPlayerAvatar + PREVENT_STEP) ~= 0 and (self.pose or 0) <= POSE_FRAMES or self:_mid_frame()
    or mem.read8(A.sGlobalScriptContextStatus) == SCRIPT_RUNNING and mem.read8(A.sGlobalScriptContext + 1) == MODE_COMMANDS
end

-- the sprite `sp` is a live surf blob that follows object `id` (the field effect's callback and data[2]; struct Sprite 0x44 bytes)
local function blob_live(mem, sp, id)
  local at = A.gSprites + sp * 0x44
  return mem.read8(at + 0x3E) & 1 == 1 and mem.read32(at + 0x1C) == A.UpdateSurfBlobFieldEffect | 1 and mem.read16(at + 0x32) == id
end
M.BLOB_RETRY = 30 -- frames before a refused blob (no free sprite) is asked again

--- the surf blob under each ghost whose partner surfs (the game's own effect, patches/coop.c CMD_BLOB), and away when not. The
--- blob is checked in the game every frame, never trusted to a remembered id: a map load or a battle frees every sprite.
--- nil on a game whose data do not name the effect (the ghost surfs without it).
---@param obj table? the first ghost object
---@param obj2 table? the second (a trio)
---@return table? a mailbox command
function Coop:_blob_cmd(obj, obj2)
  if not (A.FldEff_SurfBlob and A.UpdateSurfBlobFieldEffect and A.gSprites) then return nil end
  self.blobs, self.blob_at = self.blobs or {}, self.blob_at or {}
  for slot = 1, 2 do
    local o = slot == 1 and obj or obj2
    local b = self.blobs[slot]
    if b and not blob_live(self.env.mem, b.sp, b.obj) then b = nil; self.blobs[slot] = nil end
    local want = o and o.var == "surf"
    if want and not b and self.frame - (self.blob_at[slot] or -M.BLOB_RETRY) >= M.BLOB_RETRY and not self:_slot_due() then
      return { cmd = mailbox.CMD.BLOB, arg = 1, obj = o.id, x = o.x + K.MAP_OFFSET, y = o.y + K.MAP_OFFSET, slot = slot }
    elseif b and not (want and b.obj == o.id) then
      return { cmd = mailbox.CMD.BLOB, arg = 0, obj = b.sp, slot = slot }
    end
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

--- the icon (the game's question-mark effect, patches/coop.c CMD_ICON) over each ghost whose partner reports a kind (`bz`,
--- lib/bubble.lua). The sender's 10-frame hysteresis (own_view) decides when that starts and ends.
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
    local seat = self:_icon_seat(slot)
    local kind = o and not hide and seat and not shared and self.bz_peer and self.bz_peer[seat] or nil
    local want = kind and bubble.ICON[kind] or false
    local b = self.icons[slot]
    if b and not icon_live(self.env.mem, b.sp, b.obj, b.arg) then b = nil; self.icons[slot] = nil end
    if want and not b and self.frame - (self.icon_at[slot] or -M.ICON_RETRY) >= M.ICON_RETRY and not self:_slot_due() then
      return { cmd = mailbox.CMD.ICON, arg = want, obj = o.id, slot = slot }
    elseif b and not (want == b.arg and b.obj == o.id) then
      return { cmd = mailbox.CMD.ICON, arg = 0, obj = b.sp, slot = slot }
    end
  end
  return nil
end

--- The seat whose ghost carries the icon of that slot.
function Coop:_icon_seat(slot)
  if self.trio and self.seat then return peers.ghost_seat(self.seat, slot) end
  if slot == 1 then return self.is_host and 1 or peers.HOST_SEAT end
  return nil
end

--- Every frame: the icon of a partner in a menu blinks (lib/bubble.lua hidden), written on our own live sprite; no command.
function Coop:_icon_blink()
  if not (self.icons and A.gSprites) then return end
  local mem = self.env.mem
  for slot = 1, 2 do
    local b = self.icons[slot]
    if b and icon_live(mem, b.sp, b.obj, b.arg) then
      local seat = self:_icon_seat(slot)
      local at = A.gSprites + b.sp * 0x44 + 0x3E
      local flags = mem.read8(at)
      local want = bubble.hidden(seat and self.bz_peer and self.bz_peer[seat] or nil, self.frame) and flags | 4 or flags & ~4
      if want ~= flags then mem.write8(at, want) end -- bit 2: the sprite's `invisible`
    end
  end
end

M.CROWN_MARK = 0x4B5C -- patches/coop_field.h CROWN_MARK
M.CROWN_RETRY = 120 -- frames before a refused crown (a fade, no free sprite or palette) is asked again

--- The address of the crown sprite while it is still ours over the object it was made for, else nil.
local function crown_live(mem, c)
  local at = A.gSprites + c.sp * 0x44
  if mem.read8(at + 0x3E) & 1 == 1 and mem.read16(at + 0x3C) == M.CROWN_MARK and mem.read16(at + 0x2E) == c.obj then return at end
end

--- Every frame, and the moment the stub has made the sprite: our drawing over the icon's (lib/crownart.lua), and only then the
--- sprite brought from off the screen to the head (data[2], which the stub's callback adds to the character's x every frame).
function Coop:_crown_dress()
  local c = self.crown_sp
  if not (c and A.gSprites and A.gPaletteFade) then return end
  local mem = self.env.mem
  local at = crown_live(mem, c)
  if not at then return end
  if c.dressed and crownart.written(mem, at, A.gPaletteFade) then return end
  crownart.write(mem, at, A.gPaletteFade)
  mem.write16(at + 0x32, crownart.DX & 0xFFFF)
  c.dressed = true
end

--- The Final Duel's crown: our drawing over whoever this save says holds it (rule final_duel_crown), followed by the stub
--- (CMD_CROWN). Only on the field; the busy icon over the same ghost wins. Checked in the game every frame (a map load, a battle
--- or a menu frees every sprite). In a trio the other holder is only known as the rival of the last duel played here.
---@param obj table? first ghost object
---@param obj2 table? second ghost object
---@return table? a mailbox command
function Coop:_crown_cmd(obj, obj2)
  if not ((A.AddItemIconSprite or A.AddItemIconObject) and A.gSprites and A.gPlayerAvatar) then return nil end
  local mem, c = self.env.mem, self.crown_sp
  if c and not crown_live(mem, c) then c, self.crown_sp = nil, nil end
  if not self.save:overworld() then return nil end
  local want
  local holder = self:_rules().final_duel_crown and duel.crown(self.save) or duel.NOBODY
  if holder == duel.ME then
    want = self.save:player_object_id()
  elseif holder == duel.THEM and self.ghosts_shown ~= false then
    for slot = 1, 2 do
      local o = slot == 1 and obj or obj2
      local mine = not self.trio or (self.duel_rival ~= nil and self:_icon_seat(slot) == self.duel_rival)
      if o and mine and (slot == 1 or self.trio) then
        local b = self.icons and self.icons[slot]
        if not (b and b.obj == o.id) then want = o.id end
      end
    end
  end
  if c then
    if want ~= c.obj then return { cmd = mailbox.CMD.CROWN, arg = 0, obj = c.sp } end
  elseif want and self.frame - (self.crown_at or -M.CROWN_RETRY) >= M.CROWN_RETRY then
    -- the King's Rock is only what the sprite is made from: its picture is replaced before it is brought on screen
    local dy = A.AddItemIconObject and crownart.DY_FIRERED or crownart.DY_EMERALD
    return { cmd = mailbox.CMD.CROWN, arg = 1, obj = want, x = crownart.HIDDEN_X, y = dy, gfx = K.ITEM_KINGS_ROCK }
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
  -- A follower is a drawing and stops nobody: a trigger that steps a player back leaves the partner's follower on the tile in
  -- front, and as a solid object it held the player there until the partner moved. The game compares only the current elevation
  -- for collisions and writes it again on each step, so this is kept up every frame; the drawing priority is the other nibble.
  if keep and (lid == mailbox.FOLLOWER_LOCAL_ID or lid == mailbox.FOLLOWER2_LOCAL_ID) then
    local at = self.save:object_addr(keep) + 0x0B
    local b = self.env.mem.read8(at)
    if b & 0xF ~= M.NO_COLLISION_ELEV then self.env.mem.write8(at, b | M.NO_COLLISION_ELEV) end
  end
  local obj
  if keep then
    local o = self.save:object(keep)
    -- a movement that has ended is not one in progress: the stub releases it before running the next command
    obj = { id = keep, x = o.x, y = o.y, dir = o.dir, moving = o.moving and not o.finished, gfx = o.gfx,
      var = lid == mailbox.PARTNER_LOCAL_ID and self.ghost_var or lid == mailbox.GHOST2_LOCAL_ID and self.ghost2_var or nil,
      look = lid == mailbox.PARTNER_LOCAL_ID and self.ghost_look or lid == mailbox.GHOST2_LOCAL_ID and self.ghost2_look or nil }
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
  -- nobody on either ghost: the duo's ghost on self.remote, with no replay. With somebody on the second, self.remote is that same player:
  -- the first seat being away would draw them twice on one tile
  if out[1] == nil and out[2] == nil then out[1] = self.partner_present and self.remote or nil end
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
local WALKED = { 0x40, 0x80, 0x20, 0x10 } -- of the directions held, the game walks one: up, then down, left, right

--- A sprite drawn aside (both on one real tile) stands where nobody is: held towards, it lets the player through, so it cannot
--- shut a one-tile passage or keep them off a trigger tile. Solid otherwise: a talk finds it only at the player's elevation.
--- So does the sprite of a partner parked at a pick who waits for this player (`waits`, Coop:_waits_for_me), wherever it stands: the
--- tile may be the only way to what is left to choose, and they cannot step aside.
--- For a player at elevation 0 this is not enough: Coop:_ghost_lend below.
---@param pos table this player's position
---@param obj table? the live ghost object
---@param shown table? where the sprite is meant to stand
---@param r table? the partner's real position
---@param waits boolean?
function Coop:_ghost_pass(pos, obj, shown, r, waits)
  if not obj then return end
  local m = self.env.mem
  local at = self.save:object_addr(obj.id) + 0x0B
  local b, pass = m.read8(at), false
  if waits or shown and r and r.x == pos.x and r.y == pos.y and (shown.x ~= r.x or shown.y ~= r.y) then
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

--- The game takes elevation 0 as the same as every other, 15 included (AreElevationsCompatible), so a sprite of ours marked 15
--- (drawn aside and held towards, or a follower) still stops a player who stands at 0: moving floors, stairs, doorways, some gyms,
--- rocks and shores. While the game would walk such a player into one (the direction it reads, with the field controls free),
--- they are lent an elevation: the sprite's tile's (3, ordinary floor, where that tile has none). Only the current elevation,
--- which collisions read; drawing, talk and triggers read the other nibble. It is put back to 0 once released, or when a menu or
--- a dialog locks the controls, so a save made there holds 0. A step writes the new tile's own, except on or off a tile of 15.
---@param pos table this player's position
---@param ... table? the live ghost and follower objects
function Coop:_ghost_lend(pos, ...)
  local m, lent = self.env.mem, self.elev_lent
  local id = self.save:player_object_id()
  local me = self.save:object(id)
  if not me then return end
  if lent and (lent.group ~= pos.group or lent.map ~= pos.map) then lent, self.elev_lent = nil, nil end
  if me.elev ~= 0 and not lent then return end
  local at = self.save:object_addr(id) + 0x0B
  local b, want = m.read8(at), nil
  local keys, step = m.read16(A.gMain + HELD_KEYS), nil
  for _, mask in ipairs(WALKED) do
    if keys & mask ~= 0 then step = DPAD[mask]; break end
  end
  if step and m.read8(A.sLockFieldControls) ~= 0 then step = nil end -- a menu, a dialog, a save: the D-pad walks nobody
  for i = 1, step and select("#", ...) or 0 do
    local o = select(i, ...)
    if o and o.x == me.x + step[1] and o.y == me.y + step[2]
      and m.read8(self.save:object_addr(o.id) + 0x0B) & 0xF == M.NO_COLLISION_ELEV then
      local e = follow.elevation(m, o.x, o.y)
      want = (e == 0 or e == M.NO_COLLISION_ELEV) and M.FLOOR_ELEV or e
    end
  end
  if lent and (lent.x ~= me.x or lent.y ~= me.y) then -- stepped
    local kept = follow.elevation(m, me.x, me.y) == M.NO_COLLISION_ELEV
      or follow.elevation(m, lent.x, lent.y) == M.NO_COLLISION_ELEV
    if kept and b & 0xF == lent.elev then m.write8(at, b & 0xF0) end
    self.elev_lent = nil
  elseif want then
    if b & 0xF ~= want then m.write8(at, (b & 0xF0) | want) end
    self.elev_lent = { group = pos.group, map = pos.map, x = me.x, y = me.y, elev = want }
  elseif lent then
    if b & 0xF == lent.elev then m.write8(at, b & 0xF0) end
    self.elev_lent = nil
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
  if r == nil and slot == 1 and not self.trio then r = self.partner_present and self.remote or nil end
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
