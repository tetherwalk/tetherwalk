-- SPDX-License-Identifier: GPL-3.0-or-later

-- The story follow and the leash: the one-window rule that keeps the two players within reach of each other, the crossings
-- through doors and map changes, and the follow requests (go to the partner) that go with them.
local syms = require("data.symbols")
local together = require("lib.together")
local partner = require("lib.partner")
local mailbox = require("lib.mailbox")
local save = require("lib.save")
local story = require("lib.story")
local invite = require("lib.invite")
local follow = require("lib.follow")
local peers = require("lib.peers")
local leash = require("lib.leash")
local again = require("lib.again")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local say, M, Coop, int, FACE = C.say, C.M, C.Coop, C.int, C.FACE

-- ---- lifts -----------------------------------------------------------------------------------
-- The floor picked in a lift is the picker's own SaveBlock1.dynamicWarp: without it the partner in the same car would walk out on
-- the floor it came from (and, on the leash, take the picker back there). Every change in a lift goes to the others ("lf"), the
-- leash on or off.

local function dynamic_warp(mem, sb1)
  local t = {}
  for i = 1, 8 do t[i] = mem.read8(sb1 + follow.SB1_DYNAMIC + i - 1) end
  return t
end

--- Every frame in the overworld. self.lift: nil not looked at yet on this map, false no lift, else the last dynamicWarp seen
---@param pos table this player's position
---@param lock integer sLockFieldControls (the map is looked at once its controls are free: it has loaded)
function Coop:_lift_tick(pos, lock)
  if self.lift == false or (self.lift == nil and lock ~= 0) then return end
  local mem, sb1 = self.env.mem, self.save:sb1()
  if not sb1 then return end
  if self.lift == nil then
    self.lift = follow.is_lift(mem, pos.group, pos.map, sb1) and dynamic_warp(mem, sb1)
    return
  end
  local now = dynamic_warp(mem, sb1)
  for i = 1, 8 do
    if now[i] ~= self.lift[i] then
      self.lift = now
      self:send({ t = "lf", g0 = pos.group, m0 = pos.map, dw = now })
      return
    end
  end
end

--- Another player picked a floor: taken when this game stands in that same car
function Coop:_on_lift(msg)
  local here, sb1 = self.at_map, self.save:sb1()
  local dw = msg.dw
  if not sb1 or not here or here.g ~= msg.g0 or here.m ~= msg.m0 or type(dw) ~= "table" or #dw ~= 8 then return end
  for i = 1, 8 do
    if math.type(dw[i]) ~= "integer" or dw[i] < 0 or dw[i] > 255 then return end
  end
  if not follow.is_lift(self.env.mem, here.g, here.m, sb1, dw[1], dw[2]) then return end -- only a floor with a door into this car
  for i = 1, 8 do self.env.mem.write8(sb1 + follow.SB1_DYNAMIC + i - 1, dw[i]) end
  if self.lift then self.lift = dynamic_warp(self.env.mem, sb1) end -- taken, not picked: nothing to send back
  self.env.log("lift: the partner picked a floor")
end

-- ---- story follow ----------------------------------------------------------------------------
-- A story warp: a warp whose arrival starts a story scene or changes the story (lib/follow.lua, story_warp). Together in "auto"
-- it can be crossed only with the partner on the screen; in "ask" only after the partner's Go. The crossing ("sf") takes the
-- partner's game along: it walks to the same tile by itself (applymovement through CMD_SCENE) and takes the same warp, or only
-- takes the warp when no walk is found. The one who crossed first waits on the far side, held, until the partner arrives.

M.STEP_FRAMES = 24 -- a step onto a tile ends (the field's warp check) this few frames after the tile changed, at most
M.LED = 300 -- a trio: a crossing made from the map this game left with another player this few frames ago was made at the same time
M.SHARED_WARP = 60 -- a shared scene that ran this few frames before a map change took both games there (its own warp)

--- The live objects a player can talk to: { x, y, local_id } (not the player, not the partner's avatar)
---@return table[] objects with x, y and local_id
function Coop:_objects()
  local out, me = {}, self.save:player_object_id()
  for i = 0, save.OBJ_COUNT - 1 do
    local o = self.save:object(i)
    if o.active and i ~= me and not mailbox.is_ghost(o.local_id) then out[#out + 1] = o end
  end
  return out
end

-- The partner is on this player's screen (same map, inside the GBA view); a trio: both others
function Coop:_partner_seen(pos)
  if self.trio then return self:_trio_seen(pos) end
  local r = self.remote
  if not (r and r.group == pos.group and r.map == pos.map) then return false end
  local dx, dy = r.x - pos.x, r.y - pos.y
  return math.abs(dx) <= invite.VIEW_X and dy >= -invite.VIEW_UP and dy <= invite.VIEW_DOWN
end

-- The keys a story warp ahead takes off the game's read, and that warp's story. Together in "auto": while the partner is not on
-- the screen. Together in "ask": until the partner accepted that moment. Not together (together mode): always (a trigger tile is
-- the stub's own block). Story scripts are the stub's (lock-step).
function Coop:_moment_keys(pos)
  if not self.in_room or self.free then return 0 end
  local together = self:_partner_ok() and self.real_gate == 0
  local ask = together and self:_rules().story_follow == "ask"
  if together and not ask and self:_partner_seen(pos) then return 0 end
  local mem, var, flag, o = self.env.mem, self:_var_reader(), self:_flag_reader(), self.invite_out
  local h = follow.header(mem, pos.group, pos.map)
  if not h then return 0 end
  local sb1 = self.save:sb1()
  local mask, moment = 0, nil
  -- walking toward the partner is never held: a story warp into the map the partner is on (another map) always opens, so the
  -- one behind can catch up whatever else went wrong (a lost "sf", a drop and rejoin). Only going on without them is held.
  local r = self.remote
  local away = r and (r.group ~= pos.group or r.map ~= pos.map)
  local function toward(d) -- a trio: the map of either other seat
    if self.trio then return self:_trio_toward(pos, d) end
    return away and d.g == r.group and d.m == r.map
  end
  -- a duo stopped twice: the partner waits at a story moment on another map (their invitation is in), so neither would ever
  -- reach the other. An arrival with no scene opens (a lost battle sent one home from Route 103, the other at Oldale's exit).
  -- The same under "ask" (apart, a Go opens nothing: the partner must come near first) and in a trio, by the seat that invites.
  if o and o.ok and self.trio and self:_trio_invite_lacks(o) then o = nil end -- accepted without somebody who is back now: asked
  local i = self.invite_in
  local from = i and not i.ask and (not self.trio and r or self.trio and i.from and self.peers[i.from].remote)
  local apart = from and (from.group ~= pos.group or from.map ~= pos.map)
  local function take(key, d)
    if d and not toward(d) and not (apart and d.quiet) and not (ask and o and o.p == d.p and o.ok) then
      mask, moment = mask | key, d.p
    end
  end
  local here = follow.arrow(mem, h, pos.x, pos.y) -- standing on an arrow warp: its direction takes the player through
  if here then take(follow.KEY[here], follow.story_warp(mem, h, pos.x, pos.y, sb1, var, flag)) end
  for dir = 1, 4 do
    local st = follow.STEP[dir]
    take(follow.KEY[dir], follow.story_warp(mem, h, pos.x + st[1], pos.y + st[2], sb1, var, flag))
  end
  return mask, moment, together and (ask and "ask" or "screen") or nil
end

-- ---- The leash ----------------------------
-- Game dirs (follow.STEP order: 1 south, 2 north, 3 west, 4 east) as lib/leash.lua's names, and the ledge each one jumps:
-- MB_JUMP_SOUTH/NORTH/WEST/EAST (pret metatile_behaviors.h, the same ids in Emerald and FireRed/LeafGreen). A ledge in the
-- direction of the step takes the player 2 tiles (GetLedgeJumpDirection): only the landing tile counts.
local LEASH_DIR = { "down", "up", "left", "right" }
local LEASH_GAME_DIR = { down = 1, up = 2, left = 3, right = 4 }
local LEDGE = { 0x3B, 0x3A, 0x39, 0x38 }

-- The other players' positions in this player's frame: a duo's partner, a trio's two others (lib/peers.lua records). A partner on a
-- connected map is mapped across the connection (Geo:rel), so the seamless edge between a route and a town is one more step. One
-- with no known position, silent, or on a map that is neither this one nor connected to it is left out (it counts for nothing).
-- one behind a door (on a map that is neither this one nor connected) counts at its anchor (Coop:_leash_track).
-- Each record carries the other's key (its seat, 0 in a duo).
function Coop:_leash_others(pos)
  local out = {}
  local mode = self:_leash_mode()
  for _, e in ipairs(self:_leash_list()) do
    local k, r = e[1], e[2]
    if mode == "seat" and k ~= 0 then goto skip end -- the box: a partner is checked against player 1 (seat 0), not against the other
    local dx, dy
    if r then dx, dy = self.geo:rel(pos, r) end
    local a = self.leash_anchor[k]
    if not dx and a then dx, dy = self.geo:rel(pos, a) end
    if dx then out[#out + 1] = { x = pos.x + dx, y = pos.y + dy, k = k } end
    ::skip::
  end
  return out
end

--- the shape the leash measures with. nil: the radius (leash_tiles). "p1": the box of player 1's screen and this
--- is player 1 (the host seat; the box follows it, every other is measured). "seat": the box and this is another seat (only player 1
--- is measured: in a duo the partner is key 0, in a trio seat 0 is key 0). The box needs the leash on (leash_tiles > 0).
---@return string? "p1", "seat", or nil for the radius
function Coop:_leash_mode()
  local r = self:_rules()
  if r.leash_shape ~= "box" or (r.leash_tiles or 0) <= 0 or self.one_view ~= true then return nil end -- the box is One view's rule
  local p1 = self.trio and (self.seat or 0) == 0 or not self.trio and self.is_host == true
  return p1 and "p1" or "seat"
end

-- The other players the leash ties this one to: { key, remote } (a duo's partner as key 0, a trio's present seats); none when the
-- leash is off or nobody is here
function Coop:_leash_list()
  local list = {}
  if (self:_rules().leash_tiles or 0) <= 0 or not self:_partner_ok() then return list end
  if self.trio and self.peers and self.seat then
    for _, s in ipairs(peers.present(self.peers, self.seat, true)) do list[#list + 1] = { s, self.peers[s].remote } end
  else
    list[1] = { 0, self.remote }
  end
  return list
end

M.LEASH_FAR = 600 -- the leash stretched this many frames (10 s): the Menu offers "Go to my partner" (status leash.far)

-- every frame in the overworld: who the leash measures now (leash_near: the ones a crossing takes along), and an anchor for
-- one it can no longer measure because a warp put a door between them. The other left this map: the anchor is where it was last
-- seen (the door it took). This player left them: the anchor is the tile it arrived on. An anchor stands in for the other in the
-- rule (monotone, as a position: the walk back to it is never refused) until the other can be measured again. Only an other measured
-- once gets one: the leash switched on while apart measures nobody. Then the status flag: stretched (beyond N, or someone
-- apart) for LEASH_FAR frames.
function Coop:_leash_track(pos)
  local seen, anchor, near, keep = self.leash_seen, self.leash_anchor, {}, {}
  local apart = false
  local list = self:_leash_list()
  for _, e in ipairs(list) do
    local k, r = e[1], e[2]
    keep[k] = true
    if r and self.geo:rel(pos, r) then
      seen[k], near[k] = { group = r.group, map = r.map, x = r.x, y = r.y }, true
      if anchor[k] then anchor[k] = nil; self.env.log(string.format("leash: %s measured again", k)) end
    elseif r then
      apart = true
      local a = anchor[k]
      if seen[k] and not (a and self.geo:rel(pos, a)) then
        a = self.geo:rel(pos, seen[k]) and seen[k] or { group = pos.group, map = pos.map, x = pos.x, y = pos.y }
        anchor[k] = a
        self.env.log(string.format("leash: %s apart, anchored at %d:%d (%d,%d)", k, a.group, a.map, a.x, a.y))
      end
    end
  end
  for k in pairs(seen) do if not keep[k] then seen[k] = nil end end
  for k in pairs(anchor) do if not keep[k] then anchor[k] = nil end end
  self.leash_near = near
  local n = self:_rules().leash_tiles or 0
  local mode = self:_leash_mode()
  local stretched = #list > 0 and (apart or leash.farthest(pos, self:_leash_others(pos), mode) > (mode and 0 or n))
  if not stretched then self.leash_far_at = nil elseif not self.leash_far_at then self.leash_far_at = self.frame end
  -- not offered while this game already goes somewhere or waits for the partner (go_partner would refuse it)
  local far = self.leash_far_at ~= nil and self.frame - self.leash_far_at >= M.LEASH_FAR
    and not (self.wait or self.follow or self.lead or self.follow_in)
  if far ~= self.leash_far then
    self.leash_far, self.leash_rev = far, self.leash_rev + 1
    self.env.log("leash: " .. (far and "stretched for a while, \"Go to my partner\" offered" or "not stretched"))
  end
  self.leash_at = { group = pos.group, map = pos.map, x = pos.x, y = pos.y } -- where a map change is measured from (_leash_map_pull)
end

--- The status line's leash (coop_main.lua): nil while off or alone; n = leash_tiles, far = stretched for a while (the Menu's button)
---@return table? { n = integer, far = boolean? }
function Coop:leash_view()
  local n = self:_rules().leash_tiles or 0
  if n <= 0 or not self:_partner_ok() then return nil end
  return { n = n, far = self.leash_far or nil }
end

-- The name of the other player a leash key stands for
function Coop:_leash_name(k)
  if self.trio and k then return say("note.player", k + 1) end
  return self:_partner_name()
end

-- This seat wins a crossing both games made at once: the host, in a trio the lower seat. The other one follows.
function Coop:_leash_wins(from)
  if self.trio then return (self.seat or 0) < (from or 0) end
  return self.is_host == true
end

-- The direction keys the leash takes off the game's read (ORed in on_keys_read): a step that would leave this player more than
-- leash_tiles from another player AND further from them than now (the monotone rule: a stretched leash can always shrink, and a
-- stale position over the network never freezes anybody). Called only while the controls are free: scripts, cutscenes, menus and
-- battles do not read the field keys. Off in a shared scene and while this client holds the controls (story follow). Forced
-- movement (ice, currents, spinners, a Mach Bike slowing down) does not read the keys: never blocked, the rule pulls it back.
-- A blocked direction whose next tile cannot be entered (a wall, a person) is left alone: the press only turns the player, so a
-- sign or a person at the end of the leash can still be faced and talked to.
function Coop:_leash_keys(pos)
  local n = self:_rules().leash_tiles or 0
  if n <= 0 or self.scene or self.holding then return 0 end
  local others = self:_leash_others(pos)
  if #others == 0 then return 0 end
  local mode = self:_leash_mode()
  local mem = self.env.mem
  local hops = {}
  local refused = leash.blocked(pos, others, n, function(dir)
    local g = LEASH_GAME_DIR[dir]
    local st = follow.STEP[g]
    if follow.behavior(mem, A.gMapHeader, pos.x + st[1], pos.y + st[2]) == LEDGE[g] then hops[dir] = true; return leash.HOP end
    return 1
  end, mode)
  local mask, objects = 0, nil
  local far, who = -1, nil -- the notice names the farthest one
  for _, o in ipairs(others) do
    local c = leash.farthest(pos, { o }, mode)
    if c > far then far, who = c, o.k end
  end
  self.leash_who = who
  for g, dir in ipairs(LEASH_DIR) do
    if refused[dir] then
      local st = follow.STEP[g]
      local x, y = pos.x + st[1], pos.y + st[2]
      local enters = hops[dir] or follow.walkable(mem, x, y)
      if enters and not hops[dir] then
        objects = objects or self:_objects()
        for _, o in ipairs(objects) do if o.x == x and o.y == y then enters = false; break end end
      end
      if enters then mask = mask | follow.KEY[g] end
    end
  end
  if mask ~= self.leash_said then
    self.leash_said = mask
    local held = {}
    for g, dir in ipairs(LEASH_DIR) do if mask & follow.KEY[g] ~= 0 then held[#held + 1] = dir end end
    self.env.log(string.format("leash: %s (N=%d, at %d:%d (%d,%d), farthest %d)", #held > 0 and "holding " .. table.concat(held, ",")
      or "free", n, pos.group, pos.map, pos.x, pos.y, leash.farthest(pos, others, mode)))
  end
  return mask
end

--- Every frame in the overworld (after the invitation's tick)
---@param pos table this player's position
function Coop:_follow_tick(pos)
  local mem = self.env.mem
  local lock, status = mem.read8(A.sLockFieldControls), mem.read8(A.sGlobalScriptContextStatus)
  if self.scene and self.scene.state == "shared" then self.shared_at = self.frame end
  local here = self.at_map
  if not here or here.g ~= pos.group or here.m ~= pos.map then
    self.at_map, self.calm, self.loaded_at = { g = pos.group, m = pos.map }, { x = pos.x, y = pos.y }, nil
    self.lift = nil
    if here then self:_arrive(pos, here) end
  end
  self:_lift_tick(pos, lock)
  if not self.loaded_at and lock == 0 and status == 2 then self.loaded_at = self.frame end -- the fade-in ended here
  self:_back_track(pos, lock, status)
  local s, r = self.sb_gave, self.remote
  -- back, or gone somewhere else: either way not behind that door any more
  if s and r and (r.group ~= s.g or r.map ~= s.m) then self.sb_gave = nil end
  self:_wait_tick(pos, lock, status)
  self:_leash_track(pos) -- after the arrival, which still needs who the leash measured on the map left
  -- this player crossed a story warp: the controls went to the field's warp (locked, no script) on a new tile (a door), at the
  -- end of a step onto a warp tile (stairs: the step starts with the controls free), or on the arrow warp they stand on
  local c = self.calm
  local moved, rose = c.x ~= pos.x or c.y ~= pos.y, lock ~= 0 and self.last_lock == 0
  self.last_lock = lock
  if lock ~= 0 and status == 2 and (moved or rose) and not self.holding then
    self.calm = { x = pos.x, y = pos.y } -- checked once per tile
    local h = follow.header(mem, pos.group, pos.map)
    -- K.FOLLOW_ARROW_KEY: the start menu locks the controls too, so on an arrow warp only a lock with
    -- the arrow's key held is the warp (opening the menu on the house's exit mat took both games out of the house)
    local arrow = follow.arrow(mem, h, pos.x, pos.y)
    if arrow and K.FOLLOW_ARROW_KEY == 1 and self.env.keys and self.env.keys.get() & follow.KEY[arrow] == 0 then arrow = nil end
    local stepped = moved or self.frame - self.stepped_at <= M.STEP_FRAMES or arrow
    local story = false
    if not self.free and not self.follow and self:_partner_ok() and self.real_gate == 0 and stepped then
      local sb1 = self.save:sb1()
      local d = follow.story_warp(mem, h, pos.x, pos.y, sb1, self:_var_reader(), self:_flag_reader())
      if d and sb1 then
        story = true
        if self.follow_in and self.follow_in.lh then self.follow_in = nil end -- a story crossing goes before a leash one
        local dw, ew = self:_warp_bytes(sb1)
        self.follow, self.lead = { g = d.g, m = d.m }, { g = d.g, m = d.m }
        if self.trio then self.lead.seats = self:_trio_lead_seats() end -- both others follow
        self:send({ t = "sf", g0 = pos.group, m0 = pos.map, g = d.g, m = d.m, w = d.w, x = d.x, y = d.y, dw = dw, ew = ew,
          fx = pos.x, fy = pos.y, fd = pos.dir })
        self.env.log(string.format("story follow: crossing to %d:%d, the partner's game follows", d.g, d.m))
      end
    end
    if not story and stepped then self:_leash_cross(pos, h, arrow, moved) end -- any other warp, with the leash on
  elseif lock == 0 then
    if moved then self.stepped_at = self.frame end
    self.calm = { x = pos.x, y = pos.y }
    if status == 2 then self.crossed = nil end -- the controls came back on this map: no warp was taken
  end
  -- the keys a story moment ahead holds (applied on the game's next read of the keys, on_keys_read)
  local mask, moment, why = 0, nil, nil
  if lock == 0 and status == 2 then mask, moment, why = self:_moment_keys(pos) end
  self.keys_off, self.moment = mask, moment
  -- the leash's keys, kept apart from the story's so a press into the leash sends no story invitation
  self.leash_off = (lock == 0 and status == 2) and self:_leash_keys(pos) or 0
  if self.leash_tug then -- a press the leash refused (on_keys_read): told now and then
    self.leash_tug = false
    if self.frame - self.leash_note_at >= M.NOTICE_EVERY then
      self.leash_note_at = self.frame
      if self:_leash_mode() then self:notify(say("note.leash_held_box", self:_leash_name(self.leash_who)))
      else self:notify(say("note.leash_held", self:_rules().leash_tiles or 0, self:_leash_name(self.leash_who))) end
    end
  end
  if self.keys_hit then
    self.keys_hit = false
    if moment then self:_moment_hit(pos, moment, why) end
  end
end

--- The notice of a stop by the together rule. A missing partner whose place has a name other than this player's is named with it
--- (`at`: "%s is in %s: ..."), so the player knows where to go; a trio names the first such missing seat. Otherwise (same place,
--- unknown name, partner not here) it is `plain`, whose text may name the partner.
---@param pos table the player's position
---@param plain string string key of the notice without a place
---@param at string string key of the notice with the partner's name and place
---@param seat integer? a trio: the seat it is about
---@return string text
function Coop:_apart_notice(pos, plain, at, seat)
  local mine = self.geo:zone(pos, self.geo:anchor(pos, self.save:sb1()))
  local function where(r, name)
    local zone = r and self.geo:zone(r, r.anchor) or ""
    if zone ~= "" and zone ~= mine then return say(at, name, zone) end
  end
  local text
  if seat then -- a trio: about that seat
    local name = say("note.player", seat + 1)
    return where(self.peers[seat].remote, name) or say(plain, name)
  elseif self.trio then
    for _, s in ipairs(not self.peer_silent and self.gate_miss or {}) do
      local p = self.peers[s]
      text = text or (p.present and where(p.remote, say("note.player", s + 1)) or nil)
    end
  elseif self:_partner_ok() then
    text = where(self.remote, self:_partner_name())
  end
  return text or say(plain, self:_partner_name())
end

-- The player pressed into a held story warp (why: "ask", "screen", or nil when not together)
function Coop:_moment_hit(pos, p, why)
  self:_invite_send(pos, p, why == "ask")
  if self.frame - self.last_notice < M.NOTICE_EVERY then return end
  self.last_notice = self.frame
  local who = self.trio and self:_trio_wait_name(why) or self:_partner_name() -- a trio: who is missing
  if why == "ask" then
    self:notify(say("note.wait_accept", who))
  elseif why == "screen" then
    self:notify(say("note.wait_screen", who))
  else
    self:notify(self:_apart_notice(pos, "note.together_on", "note.together_at"))
  end
end

-- ---- The leash through doors and map changes ------------------------------
-- A player never changes map alone while the leash is on: a warp tile (door, stairs, cave, arrow mat) sends "sf" with lh, and the
-- others the leash measured are taken along as a story door takes the partner (a walk to the tile, then the same warp; only the
-- warp from another map). A map change with no warp tile (Fly, Teleport, Dig, Escape Rope, a whiteout, a scripted warp) sends a
-- warp-only lh to the arrival tile. The one who went first waits there, held, until they arrive. Not a story moment: no story
-- continuation and no "door" autosave, and it works in free mode too. A game in a menu, a script or a battle follows once free.

-- SaveBlock1's dynamic and escape warps (what SetupWarp set), 8 bytes each, as "sf" carries them
function Coop:_warp_bytes(sb1)
  local mem, dw, ew = self.env.mem, {}, {}
  for i = 0, 7 do dw[i + 1], ew[i + 1] = mem.read8(sb1 + follow.SB1_DYNAMIC + i), mem.read8(sb1 + follow.SB1_ESCAPE + i) end
  return dw, ew
end

-- The others a map change of this player's to g:m takes along: the ones the leash measured on the map left (not an anchor: one
-- already behind another door stays there), and not one already on g:m. A duo: { 0 } or {}; a trio: their seats.
function Coop:_leash_pulled(g, m)
  local s = self.sb_gave
  -- a partner this game told to come back, not seen back yet: a crossing to where they waited takes them along again
  if s and not self.trio and s.g == g and s.m == m and #self:_leash_list() > 0 then
    self.sb_gave = nil
    return { 0 }
  end
  local out = {}
  for _, e in ipairs(self:_leash_list()) do
    local k, r = e[1], e[2]
    if self.leash_near[k] and not (r and r.group == g and r.map == m) then out[#out + 1] = k end
  end
  return out
end

-- The partner's crossing fi is still waiting here when this game takes a warp itself: does this one lead? A story crossing goes
-- before a leash one; of two leash crossings, the host's (a trio: the lower seat). The partner decides the same way (Coop:_on_follow).
function Coop:_leash_over(fi)
  if not fi or fi.go then
    if fi then self.follow_in = nil end -- this player's own "Go to my partner": the warp it took instead wins
    return true
  end
  if fi.lh and self:_leash_wins(fi.from) then
    self.follow_in = nil
    return true
  end
  return false -- this game follows the partner's crossing from where it arrives (warp only)
end

-- Send the leash crossing: from where this player stood to d { g, m, w, x, y }, taking seats along (fx/fy/fd: the tile to walk to)
function Coop:_leash_send(g0, m0, d, seats, fx, fy, fd)
  local dw, ew = self:_warp_bytes(self.save:sb1())
  local set
  if self.trio then
    set = {}
    for _, s in ipairs(seats) do set[s] = true end
  end
  self:send({ t = "sf", g0 = g0, m0 = m0, g = d.g, m = d.m, w = d.w, x = d.x, y = d.y, dw = dw, ew = ew, fx = fx, fy = fy, fd = fd,
    lh = true, ls = self.trio and seats or nil })
  self.env.log(string.format("leash: %s to %d:%d, taking the partner along", fx and "crossing" or "map change", d.g, d.m))
  return set
end

-- ---- the way back through a door ----------------------------------------------------------------
-- The one waiting on the far side of a leash crossing may hold B to go back (a duo of one build, an ordinary door or stairs).
-- It asks ("sb"): the partner's game, the only one that knows whether it has already started to follow, drops the crossing it
-- still holds and agrees ("sb_a"), or says no and arrives. Only an agreed return warps.

-- Metatile behaviours (pret metatile_behaviors.h) of an ordinary door or stairs: non-animated door / cave mouth, ladder, the four
-- arrow mats, animated door, the escalators, and 0x6C-0x6F (Emerald water door and deep warps, FireRed's stair warps). Left
-- out on purpose: cracked floor holes and fall warps (0x66), warp pads (0x67), gym warps.
local ORDINARY = {}
for _, b in ipairs({ 0x60, 0x61, 0x62, 0x63, 0x64, 0x65, 0x69, 0x6A, 0x6B, 0x6C, 0x6D, 0x6E, 0x6F }) do ORDINARY[b] = true end
-- FLAG_SYS_SAFARI_MODE (pret flags.h), told apart by the game's Hall of Fame flag: Emerald's, else FireRed/LeafGreen's
local SAFARI = require("data.flags").named.FLAG_SYS_GAME_CLEAR == 0x0864 and 0x088C or 0x0800

-- The last tile this player stood on with free controls that is no warp: where a way back through a door ends (never on the door)
function Coop:_back_track(pos, lock, status)
  if lock ~= 0 or status ~= 2 then return end
  local s = self.stood
  if s and s.g == pos.group and s.m == pos.map and s.x == pos.x and s.y == pos.y then return end
  local sb1, h = self.save:sb1(), follow.header(self.env.mem, pos.group, pos.map)
  if sb1 and h and not follow.warp_at(self.env.mem, h, pos.x, pos.y, sb1) then
    self.stood = { g = pos.group, m = pos.map, x = pos.x, y = pos.y }
  end
end

-- The way back of the crossing by the warp under pos to d, or nil: from an ordinary door or stairs (not a lift), next to the tile
-- this player walked in from. A trio: not offered (it would take every other seat's agreement).
function Coop:_back_of(pos, h, d)
  local s = self.stood
  if self.trio or self.lift or not s or s.g ~= pos.group or s.m ~= pos.map
    or math.abs(s.x - pos.x) + math.abs(s.y - pos.y) ~= 1
    or not ORDINARY[follow.behavior(self.env.mem, h, pos.x, pos.y) or 0] then return nil end
  return { g = s.g, m = s.m, x = s.x, y = s.y, w = d.w }
end

-- Asked once, when the wait takes the controls: is the warp arrived by two-way, and is this player still beside it (no walk-in
-- script took them on)? The partner's game must be this same build (an older one does not know "sb"); no lift, no Safari.
function Coop:_back_offered(w, pos)
  local b = w.back
  if not b or self.trio or not self.peer_hi or self.peer_bad then return false end
  local mem, sb1 = self.env.mem, self.save:sb1()
  local h = sb1 and follow.header(mem, pos.group, pos.map)
  local there = h and follow.warp_by_id(mem, h, b.w)
  return there ~= nil and there.g == b.g and there.m == b.m and math.abs(there.x - pos.x) + math.abs(there.y - pos.y) <= 1
    and not follow.is_lift(mem, pos.group, pos.map, sb1) and self.save:flag(SAFARI) ~= 1
end

--- The partner waits on the far side and asks to come back: agreed only while this game has not set out after them
---@param msg table "sb": g0/m0 the map they left, g/m the one they wait on
function Coop:_on_back(msg)
  local g0, m0, g, m = int(msg.g0), int(msg.m0), int(msg.g), int(msg.m)
  if not (g0 and m0 and g and m) then return end
  local fi, pos = self.follow_in, self.save:sb1() and self.save:position()
  -- on the door tile already, the field's warp running: going back now would swap the two
  local ok = not self.trio and pos and pos.group == g0 and pos.map == m0
    and not (self.crossed and self.env.mem.read8(A.sLockFieldControls) ~= 0)
    and not (self.follow or self.lead or self.wait or (fi and (fi.go or not fi.lh or fi.g ~= g or fi.m ~= m))) or false
  if ok then
    self.follow_in = nil
    self.sb_gave = { g0 = g0, m0 = m0, g = g, m = m } -- until they are seen back: a crossing of this game's takes them along
    self.env.log("leash: the partner comes back, not following")
  end
  self:send({ t = "sb_a", ok = ok, g = g, m = m })
end

--- The partner's answer to this game's "sb": agreed, the wait ends and this game warps to the tile it walked in from
---@param msg table "sb_a": ok, g/m the map this game waits on
function Coop:_on_back_answer(msg)
  local w = self.wait
  if not (w and w.asked and w.back and int(msg.g) == w.g and int(msg.m) == w.m) then return end
  w.asked = nil
  if msg.ok ~= true then
    self.env.log("leash: the partner is already on the way, waiting")
    return
  end
  local r, sb1 = self.remote, self.save:sb1()
  if not sb1 or (r and r.group == w.g and r.map == w.m) then return end
  local dw, ew = self:_warp_bytes(sb1)
  local b = w.back
  self.wait = nil
  self.follow_in = { g0 = w.g, m0 = w.m, g = b.g, m = b.m, w = 0xFF, x = b.x, y = b.y, dw = dw, ew = ew, lh = true, go = true }
  self.env.log(string.format("leash: going back to %d:%d (%d,%d)", b.g, b.m, b.x, b.y))
end

-- This player stepped on a warp tile (the controls locked at the end of the step; _follow_tick, after the story follow passed it)
function Coop:_leash_cross(pos, h, arrow, moved)
  local sb1 = self.save:sb1()
  local d = sb1 and h and follow.warp_at(self.env.mem, h, pos.x, pos.y, sb1)
  if not d then return end
  -- an arrow mat warps only with its key held: the start menu opened on one locks the controls too
  if arrow and not moved and self.env.keys and self.env.keys.get() & follow.KEY[arrow] == 0 then return end
  self.crossed = self.frame -- this game's own warp: its arrival is no map change to pull for
  if self.follow or self.lead or not self:_partner_ok() then return end
  local seats = self:_leash_pulled(d.g, d.m)
  if #seats == 0 or not self:_leash_over(self.follow_in) then return end
  local set = self:_leash_send(pos.group, pos.map, d, seats, pos.x, pos.y, pos.dir)
  self.lead = { g = d.g, m = d.m, lh = true, seats = set, back = self:_back_of(pos, h, d) }
end

-- This game arrived on a map with no crossing of its own and no shared scene: the others the leash measured come to the arrival
-- tile (warp only). A map connection walked across is no change (the leash measures through it).
function Coop:_leash_map_pull(pos, prev)
  if not self:_partner_ok() or (self:_rules().leash_tiles or 0) <= 0 or not self.save:sb1() then return end
  if self.frame - (self.shared_at or -1000) <= M.SHARED_WARP then return end
  -- a walk across a connection lands within a step or two of the last tile seen on the map left (a ledge jumped over the edge
  -- included); Fly or a whiteout to a town connected to the map left lands anywhere, and pulls
  local a = self.leash_at
  local dx, dy
  if a then dx, dy = self.geo:rel(a, pos)
  else dx, dy = self.geo:rel({ group = prev.g, map = prev.m, x = 0, y = 0 }, { group = pos.group, map = pos.map, x = 0, y = 0 }) end
  if dx and (not a or math.max(math.abs(dx), math.abs(dy)) <= leash.HOP) then return end
  local seats = self:_leash_pulled(pos.group, pos.map)
  if #seats == 0 or not self:_leash_over(self.follow_in) then return end
  local set = self:_leash_send(prev.g, prev.m, { g = pos.group, m = pos.map, w = 0xFF, x = pos.x, y = pos.y }, seats)
  self.wait = { g = pos.group, m = pos.map, locked = false, seats = set, lh = true }
end

--- "Go to my partner" (the in-game Menu, coop.go_partner): a warp to the partner's tile, for one-way terrain the leash cannot undo
--- (a ledge jumped, an ice puzzle) or a partner left behind a door. With the leash on only; a trio: the first other player who is
--- apart or beyond N. It runs as a followed crossing (warp only), once this game is free. false and the reason when it cannot.
---@return boolean ok
---@return string? why it cannot
function Coop:go_partner()
  local n = self:_rules().leash_tiles or 0
  local pos = self.save:overworld() and self.save:position()
  local why
  if n <= 0 then why = "the leash is off"
  elseif not self:_partner_ok() then why = "no partner in the room"
  elseif self.follow or self.lead or self.wait or self.follow_in then why = "already on the way"
  elseif not pos or not self.save:sb1() then why = "not in the overworld" end
  local r
  if not why then
    for _, e in ipairs(self:_leash_list()) do
      local o = e[2]
      if o and not r then r = o end
      if o then
        local dx, dy = self.geo:rel(pos, o)
        local far = not dx
        if dx then
          local mode = self:_leash_mode()
          far = mode and leash.farthest(pos, { { x = pos.x + dx, y = pos.y + dy } }, mode) > 0 or not mode and math.max(math.abs(dx), math.abs(dy)) > n
        end
        if far then r = o; break end
      end
    end
    if not r then why = "the partner's position is not known" end
  end
  if why then
    self.env.log("go to my partner: refused, " .. why)
    local note = "note.go_partner_cant"
    if why == "already on the way" or why == "not in the overworld" then note = "note.go_partner_busy"
    elseif why == "no partner in the room" then
      if self.partner_present and self.peer_silent then note = "note.go_partner_silent"
      elseif self.seen then note = "note.go_partner_lost" end
    end
    self:notify(say(note, self:_partner_name()))
    return false, why
  end
  local dw, ew = self:_warp_bytes(self.save:sb1())
  self.follow_in = { g0 = pos.group, m0 = pos.map, g = r.group, m = r.map, w = 0xFF, x = r.x, y = r.y, dw = dw, ew = ew,
    lh = true, go = true }
  self.env.log(string.format("go to my partner: to %d:%d (%d,%d)", r.group, r.map, r.x, r.y))
  return true
end

-- This game arrived on a new map. The one who crossed first waits here, held, until the partner arrives; a story start here
-- continues the crossing (or the shared scene whose warp brought both) and needs no new Go.
function Coop:_arrive(pos, prev)
  local f, l, crossed = self.follow, self.lead, self.crossed
  self.follow, self.lead, self.wait, self.cont, self.crossed = nil, nil, nil, nil, nil
  -- a leash crossing is an ordinary door, in free mode too: no story continuation, no "door" autosave
  if (f and f.lh) or (l and l.lh) then
    if l and l.lh and l.g == pos.group and l.m == pos.map and self:_partner_ok() then
      self.wait = { g = pos.group, m = pos.map, locked = false, seats = l.seats, lh = true, back = l.back }
      self.env.log("leash: arrived first, waiting for the partner")
    end
    return
  end
  if not (f or l or crossed) and prev then self:_leash_map_pull(pos, prev) end -- Fly, Teleport, Dig, a whiteout, a scripted warp
  if self.free or not self:_partner_ok() then return end
  local by_scene = self.frame - (self.shared_at or -1000) <= M.SHARED_WARP
  local led = l and l.g == pos.group and l.m == pos.map
  if (f and f.g == pos.group and f.m == pos.map) or led or by_scene then self.cont = { g = pos.group, m = pos.map } end
  if (f and f.g == pos.group and f.m == pos.map) or led then self:_cp_due("door") end -- a story door crossed together
  if led then
    self.wait = { g = pos.group, m = pos.map, locked = false, seats = l.seats }
    self.env.log("story follow: arrived first, waiting for the partner")
  end
end

-- The one who crossed first: once the game hands the controls back (loaded) they stay locked until the partner is on this map
function Coop:_wait_tick(pos, lock, status)
  local w = self.wait
  if not w then return end
  local r = self.remote
  local here = (w.seats and self:_trio_wait_done(w)) or (not w.seats and r and r.group == w.g and r.map == w.m)
  -- a leash wait lasts in free mode too, while the leash is on and somebody is here
  local live = w.lh and self:_partner_ok() and (self:_rules().leash_tiles or 0) > 0 or not w.lh and self:_lockstep()
  if not live or pos.group ~= w.g or pos.map ~= w.m or here then
    self.wait = nil
    if w.locked then self.env.log(w.lh and "leash: the partner arrived" or "story follow: the partner arrived") end
    return
  end
  if w.back_asked then -- B held (Coop:on_keys_read); released and held again, it asks again (a lost message)
    w.back_asked, w.b_at = nil, nil
    if self:_partner_ok() then
      w.asked = true
      self:send({ t = "sb", g0 = w.back.g, m0 = w.back.m, g = w.g, m = w.m })
    end
  end
  if w.locked and again.due(w.again, self.frame) and self:_partner_ok() then self:notify(w.text) end
  if not w.locked and lock == 0 and status == 2 then
    w.locked = true
    local left = {}
    for s in pairs(w.seats or {}) do left[#left + 1] = s end
    table.sort(left)
    w.offer = self:_back_offered(w, pos)
    w.text = say(w.offer and "note.wait_through_back" or "note.wait_through",
      w.seats and self:_trio_names(left) or self:_partner_name())
    w.again = again.new(self.frame, again.FIRST, again.EVERY)
    self:notify(w.text)
  end
end

local function bytes8(t)
  if type(t) ~= "table" or #t ~= 8 then return nil end
  for i = 1, 8 do if not (int(t[i]) and t[i] >= 0 and t[i] <= 255) then return nil end end
  return t
end

--- The partner crossed a story warp: this game follows through the same warp once it is free
---@param msg table the "follow" message with the warp the partner crossed
function Coop:_on_follow(msg)
  local d = { g0 = int(msg.g0), m0 = int(msg.m0), g = int(msg.g), m = int(msg.m), w = int(msg.w), x = int(msg.x), y = int(msg.y),
    dw = bytes8(msg.dw), ew = bytes8(msg.ew), fx = int(msg.fx), fy = int(msg.fy), fd = int(msg.fd) }
  for _, k in ipairs({ "g0", "m0", "g", "m", "w" }) do if not (d[k] and d[k] >= 0 and d[k] <= 255) then return end end
  if not (d.x and d.y and d.dw and d.ew) then return end
  d.from = int(msg.from) -- a trio: the leader's seat
  d.lh = msg.lh == true -- a leash crossing (an ordinary door, a map change), not a story one
  if d.lh and self.trio and type(msg.ls) == "table" then -- a trio: only the seats it takes along follow
    local mine = false
    for _, s in ipairs(msg.ls) do if s == self.seat then mine = true end end
    if not mine then return end
  end
  -- both games crossed at once and one of the crossings is a leash one: a story crossing goes first, else the host's (the lower
  -- seat); the other game drops its own crossing and follows from where it is (warp only). Two story crossings are not decided by this rule.
  local l, w = self.lead, self.wait
  local own_lh = (l and l.lh) or (w and w.lh)
  if (l or w) and (d.lh or own_lh) then
    if not own_lh or (d.lh and self:_leash_wins(d.from)) then
      self:send({ t = "sf_no", g = d.g, m = d.m, why = "crossed", to = self.trio and d.from or nil })
      self.env.log("leash: both crossed at once, this game leads")
      return
    end
    self.lead, self.wait, d.over = nil, nil, true
    self.env.log("leash: both crossed at once, this game follows the partner's")
  end
  -- a trio: another player's crossing is already waiting here, or just took this game along. Those two settle it between them by the same rule, so this game goes
  -- with the one that leads: a story crossing before a leash one, else the lower seat
  local fi, led = self.follow_in, self.led
  if not fi and led and self.frame - led.at <= M.LED and led.g0 == d.g0 and led.m0 == d.m0 then
    local pos = self.save:sb1() and self.save:position()
    if self.follow or pos and not (pos.group == led.g0 and pos.map == led.m0) then fi = led end
  end
  if self.trio and fi and not fi.go and fi.from and d.from and fi.from ~= d.from and d.lh and (not fi.lh or fi.from < d.from) then
    self:send({ t = "sf_no", g = d.g, m = d.m, why = "crossed", to = d.from })
    self.env.log(string.format("leash: two crossings at once, this game goes with seat %d", fi.from))
    return
  end
  if self.ls_out then -- this game's own request is on the map the partner left: dropped, this game follows instead
    self:send({ t = "zx", s = self.ls_out.s })
    self.ls_out = nil
  end
  self.follow_in = d
end

--- The partner declined or lost a crossing this game asked it to follow: clears the pending lead or wait.
---@param msg table the refusal; msg.why says why
---@param from integer? sending seat
function Coop:_on_follow_no(msg, from)
  if msg.why == "crossed" then -- the partner crossed at the same time and leads; this game follows it (no notice)
    local l, w = self.lead, self.wait
    if l and l.seats and from then l.seats[from] = nil end
    if w and w.seats and from then w.seats[from] = nil end
    if l and (not l.seats or next(l.seats) == nil) then self.lead = nil end
    if w and (not w.seats or next(w.seats) == nil) then self.wait = nil end
    self:dbg("the partner's game leads a crossing made at the same time")
    return
  end
  if self.trio and from then return self:_trio_follow_no(msg, from) end
  local f = self.follow
  if f and f.g == int(msg.g) and f.m == int(msg.m) then self.follow, self.lead = nil, nil end
  self.wait = nil
  self:dbg("the partner's game could not follow: " .. tostring(msg.why))
  self:notify(say("note.cant_follow", self:_partner_name()))
end

-- The script that takes this game to the partner's warp: a walk to the tile the partner crossed from (applymovement, facing the
-- way they faced) and the same warp, written into the mailbox (FOLLOW). Only the warp when there is no walk within PATH_MAX.
-- applymovement OBJ_EVENT_ID_PLAYER, moves; waitmovement 0; warp g m w x y; end; moves: walk..., face, step_end
function Coop:_follow_script(pos, d)
  local mem = self.env.mem
  local warp, dirs = follow.warp_script(d), nil
  if d.fx and d.fy and FACE[d.fd] then
    local blocked = {}
    for _, o in ipairs(self:_objects()) do blocked[o.x .. "," .. o.y] = true end
    dirs = follow.path(mem, pos.x, pos.y, d.fx, d.fy, blocked, M.PATH_MAX)
  end
  local base = mailbox.ADDR + mailbox.OFF.FOLLOW
  local bytes = warp
  if dirs then
    local moves = {}
    for _, dir in ipairs(dirs) do moves[#moves + 1] = partner.WALK[dir] end
    moves[#moves + 1] = FACE[d.fd]
    moves[#moves + 1] = 0xFE
    bytes = string.pack("<BI2I4BI2", 0x4F, 0xFF, base + 10 + #warp, 0x51, 0) .. warp .. string.char(table.unpack(moves))
  end
  for k = 1, #bytes do mem.write8(base + k - 1, bytes:byte(k)) end
  return base, dirs
end

--- The command that takes this game through the partner's story warp, or nil (it waits, or it is declined)
---@param pos table this player's position
---@return table? a mailbox command
function Coop:_follow_start(pos)
  local d = self.follow_in
  if not d then return nil end
  if pos.group == d.g and pos.map == d.m and not d.go then
    -- on the way back out of this map (_on_back_answer), its warp not taken yet: it follows once there
    local f = self.follow
    if not (f and (f.g ~= d.g or f.m ~= d.m)) then self.follow_in = nil end -- else both crossed at once: already there
    return nil
  end
  -- a leash crossing is followed in free mode too, and from another map by the warp alone (no walk)
  local lh = d.lh or d.over
  local walk = pos.group == d.g0 and pos.map == d.m0
  local why
  if not self:_partner_ok() or (not lh and (self.free or not walk)) then
    why = "not together"
  elseif self.ls_out or (self.ls_in and self.ls_in.state) or not self:_free_for_pair(false, true) then
    return nil -- a menu, a script or a battle: it waits
  end
  self.follow_in = nil
  if why and d.go then -- this player's own "Go to my partner": the partner left meanwhile
    self:notify(say("note.go_partner_cant", self:_partner_name()))
    return nil
  elseif why then
    self:send({ t = "sf_no", g = d.g, m = d.m, why = why, to = self.trio and d.from or nil }) -- a trio: to the leader
    return nil
  end
  if not walk and d.fx then -- another map: only the warp
    local c = {}
    for k, v in pairs(d) do c[k] = v end
    c.fx, d = nil, c
  end
  -- what the partner's crossing set (SetupWarp: the dynamic and escape warps), as if this player had crossed it too
  local mem, sb1 = self.env.mem, self.save:sb1()
  for i = 0, 7 do
    mem.write8(sb1 + follow.SB1_DYNAMIC + i, d.dw[i + 1])
    mem.write8(sb1 + follow.SB1_ESCAPE + i, d.ew[i + 1])
  end
  self.ls_in = nil -- a request left on the map both leave: over
  local at, dirs = self:_follow_script(pos, d)
  -- a warp on this same map ("Go to my partner") changes no map: nothing waits for an arrival
  if not (pos.group == d.g and pos.map == d.m) then self.follow = { g = d.g, m = d.m, lh = lh or nil } end
  self.env.log(string.format("%s: following the partner to %d:%d (%s)", d.go and "go to my partner" or lh and "leash" or "story follow",
    d.g, d.m, dirs and (#dirs .. " steps") or "warp, no walk"))
  if self.trio and d.from then self.led = { from = d.from, lh = lh, g0 = pos.group, m0 = pos.map, at = self.frame } end
  self:_hold_controls(true)
  return { cmd = mailbox.CMD.SCENE, go = at, follow = d }
end
