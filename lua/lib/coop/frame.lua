-- SPDX-License-Identifier: GPL-3.0-or-later

-- The core of the per-frame loop: Coop:_run_stub runs the patch stub's mailbox each frame (what the game asks of the mod and what
-- the mod asks of the game) and decides what the frame does next. Coop:_run_stub is the only entry point (called from coop.lua);
-- the Coop:_stub_<step> methods are its steps, kept separate so each reads on its own. The Coop class is created in
-- coop/common.lua; this module adds the methods.
local syms = require("data.symbols")
local together = require("lib.together")
local partner = require("lib.partner")
local mailbox = require("lib.mailbox")
local loader = require("lib.loader")
local gifts = require("lib.gifts")
local rules = require("lib.rules")
local duel = require("lib.duel")
local roamer = require("lib.roamer")
local follow = require("lib.follow")
local peers = require("lib.peers")
local A, K = syms.addr, syms.const
local SIGHT_LEFT = 30 -- frames on the map without a stop: the player is out of that trainer's sight
local C = require("lib.coop.common")
local QUIET_CMD, say, M, Coop = C.QUIET_CMD, C.say, C.M, C.Coop

-- ---- per-frame loop ------------------------------------------------------------------------------------------

--- Is `ptr` the script of one of the current map's coord events (a trigger tile)?
--- Layout read from ROM: gMapHeader.events holds coordEventCount at +2 and the coordEvents pointer at +12; a CoordEvent is
--- 16 bytes with its script pointer at +12.
---@param ptr integer script pointer
---@return boolean
function Coop:_coord_script(ptr)
  local m = self.env.mem
  local ev = m.read32(A.gMapHeader + 4)
  if ev < 0x08000000 or ev >= 0x0A000000 then return false end
  local base = m.read32(ev + 12)
  for i = 0, m.read8(ev + 2) - 1 do
    if m.read32(base + i * 16 + 12) == ptr then return true end
  end
  return false
end

-- sGlobalScriptContextStatus (pret script.c): 1 waiting, 2 no script; ScriptContext.mode 1 is bytecode, its scriptPtr at +8
local SCRIPT_WAITING, SCRIPT_NONE, MODE_BYTECODE = 1, 2, 1
local OP_END, OP_WAITSTATE, OP_RELEASEALL = 0x02, 0x27, 0x6B

--- Every frame, before anything reads the script status: closes a script the game walked away from. A smashed rock's script does
--- `special RockSmashWildEncounter; waitstate; releaseall; end`, and a wild battle returns to the field without resuming it (only a
--- trainer's or a scripted battle does): the status stays "waiting" with the controls free until another script starts or the map
--- reloads, so save checkpoints, Save now and the challenge rules would take the player for busy. Recognised strictly: waiting, the
--- controls free, in the overworld, and a ROM script with nothing left but releaseall and end. A live script waits with the controls
--- locked. The game itself cannot tell 1 from 2 (both run nothing; ScriptContext_Enable resumes whatever the status).
function Coop:_leftover_script_tick()
  local m = self.env.mem
  if m.read8(A.sGlobalScriptContextStatus) ~= SCRIPT_WAITING or m.read8(A.sLockFieldControls) ~= 0 or not self.save:overworld() then
    return
  end
  local ctx = A.sGlobalScriptContext
  local at = m.read32(ctx + 8)
  if m.read8(ctx + 1) ~= MODE_BYTECODE or at <= 0x08000000 or at >= 0x0A000000 then return end
  if m.read8(at - 1) ~= OP_WAITSTATE or m.read8(at) ~= OP_RELEASEALL or m.read8(at + 1) ~= OP_END then return end
  m.write8(A.sGlobalScriptContextStatus, SCRIPT_NONE)
  self.env.log("a script the game left waiting (nothing left but its release): closed")
end

local HELD_KEYS = 0x2C -- struct Main's heldKeys
local WAY_BACK = { { 0, -1, 0x40 }, { 0, 1, 0x80 }, { 1, 0, 0x10 }, { -1, 0, 0x20 } } -- facing 1 south .. 4 east: dx, dy, D-pad key

--- Stopped on the first tile of a map entered on foot (the step back would leave the map): the player is not sent back, or the two
--- would have to cross within the same few frames. The game takes the stopped step again on every frame, so the player waits on
--- the tile and the scene starts when the partner crosses too; holding the way they came goes back.
---@param pos table the player's position this frame
---@return boolean
function Coop:_waits_at_the_edge(pos)
  local w, m = WAY_BACK[pos.dir], self.env.mem
  return w ~= nil and follow.map_size(m, A.gMapHeader) ~= nil and not follow.in_map(m, A.gMapHeader, pos.x + w[1], pos.y + w[2])
    and m.read16(A.gMain + HELD_KEYS) & w[3] == 0
end

--- Completes the command the stub just finished: reads its result and updates the mod's bookkeeping (ghost object ids, queues,
--- the held blob and icon sprites, the trade and scene state).
---@return boolean busy true while the stub is still busy and the frame must end
function Coop:_stub_collect_result()
  local box = self.box
  if self.pending then
    if not box:idle() then return true end
    local p = self.pending
    self.pending = nil
    if p.extra or not QUIET_CMD[p.cmd] then self.cmd_done_at = self.frame end
    if p.extra then
      local text = self.extras:done(p, box:u8("CMD_RESULT"), self.frame)
      if text then self:notify(text) end
    elseif p.cmd == mailbox.CMD.SPAWN then
      if box:u8("CMD_RESULT") ~= 0 then self.spawn_failures = self.spawn_failures + 1
      elseif p.lid == mailbox.GHOST2_LOCAL_ID then self.obj_id2 = box:u8("CMD_OBJ")
      elseif p.lid == mailbox.FOLLOWER_LOCAL_ID then self.obj_id3 = box:u8("CMD_OBJ")
      elseif p.lid == mailbox.FOLLOWER2_LOCAL_ID then self.obj_id4 = box:u8("CMD_OBJ")
      else self.obj_id = box:u8("CMD_OBJ") end
    elseif p.cmd == mailbox.CMD.REMOVE then
      if p.obj == self.obj_id then self.obj_id = nil end
      if p.obj == self.obj_id2 then self.obj_id2 = nil end
      if p.obj == self.obj_id3 then self.obj_id3 = nil end
      if p.obj == self.obj_id4 then self.obj_id4 = nil end
    elseif p.cmd == mailbox.CMD.GIFT then
      self:_gift_done(box:u8("CMD_RESULT"))
    elseif p.cmd == mailbox.CMD.BLOB then -- the blob sprite (see Coop:_blob_cmd)
      self.blobs[p.slot] = p.arg == 1 and box:u8("CMD_RESULT") == 0 and { sp = box:u8("CMD_OBJ"), obj = p.obj } or nil
      if p.arg == 1 and not self.blobs[p.slot] then self.blob_at[p.slot] = self.frame end -- no free sprite: asked again later
    elseif p.cmd == mailbox.CMD.DOOR then -- an open that found a door is followed by its close
      table.remove(self.fx_q, 1)
      local res = box:u8("CMD_RESULT")
      if p.door == 1 and res ~= 1 then
        self.door_n = (self.door_n or 0) + 1
        local d = p.arg >> 4
        local x, y = p.x, p.y
        if res == 2 then x, y = x + (d == 3 and -1 or d == 4 and 1 or 0), y + (d == 1 and 1 or d == 2 and -1 or 0) end
        self.fx_q[#self.fx_q + 1] = { c = { cmd = mailbox.CMD.DOOR, arg = 2, x = x, y = y, door = 2 }, at = self.frame + 40, due = self.frame + 40 }
      end
    elseif p.fx then -- a one-shot effect from fx_q
      table.remove(self.fx_q, 1)
    elseif p.cmd == mailbox.CMD.ICON then -- an icon sprite (see Coop:_icon_cmd)
      self.icons = self.icons or {}
      local ok = p.arg ~= 0 and box:u8("CMD_RESULT") == 0
      self.icons[p.slot] = ok and { sp = box:u8("CMD_OBJ"), obj = p.obj, arg = p.arg } or nil
      if p.arg ~= 0 and not ok then self.icon_at = self.icon_at or {}; self.icon_at[p.slot] = self.frame end -- no free sprite: later
    elseif p.cmd == mailbox.CMD.CROWN then -- the Final Duel's crown (see Coop:_crown_cmd)
      local ok = p.arg ~= 0 and box:u8("CMD_RESULT") == 0
      self.crown_sp = ok and { sp = box:u8("CMD_OBJ"), obj = p.obj } or nil
      if p.arg ~= 0 and not ok then self.crown_at = self.frame end
      self:_crown_dress() -- the frame the sprite exists: our picture before the game draws it on screen
    elseif p.cmd == mailbox.CMD.DUST then
      table.remove(self.fx_q, 1)
    elseif p.cmd == mailbox.CMD.REMOVE_OBJ then
      table.remove(self.gift_q, 1)
      self.env.log(string.format("object %d removed: the partner already took it", p.obj))
    elseif p.cmd == mailbox.CMD.TRADE_OPEN then
      self.trade:opened(box:u8("CMD_RESULT") == 0)
    elseif p.cmd == mailbox.CMD.SCENE and p.roamer then
      self.scene_seq = box:u32("SCENE_SEQ") -- ours: nothing to tell (busy: the next check sends it again)
    elseif p.cmd == mailbox.CMD.SCENE and p.back then
      if box:u8("CMD_RESULT") ~= 0 then self.back = p.back -- busy for an instant: tried again while still on the tile
      elseif p.back.ls then self.scene_seq = box:u32("SCENE_SEQ") end -- ours: no story scene started
    elseif p.cmd == mailbox.CMD.SCENE and p.follow then
      -- busy for an instant: again, unless the partner who made the crossing left their game meanwhile
      if box:u8("CMD_RESULT") ~= 0 then self.follow_in, self.follow = not p.follow.gone and p.follow or nil, nil end
    elseif p.cmd == mailbox.CMD.SCENE and p.ls then
      self:_ls_started(p)
    elseif p.cmd == mailbox.CMD.SCENE and p.move then -- the walk to the asker's tile
      self.scene_seq = box:u32("SCENE_SEQ") -- ours: nothing to tell
      if self.ls_in == p.move then
        if box:u8("CMD_RESULT") ~= 0 then p.move.state = nil else p.move.moved = true end -- busy: decided again
      end
    elseif p.lend then -- the reserve's evolution or heal (lib/coop_pick.lua)
      self:_lend_cmd_done(p, box:u8("CMD_RESULT"))
    elseif p.ko then -- the heal of a game with no Pokémon that can fight (lib/coop_ko.lua)
      self:_ko_cmd_done()
    elseif p.cmd == mailbox.CMD.SCENE and p.rb then -- the message after going back
      self.scene_seq = box:u32("SCENE_SEQ")
      if box:u8("CMD_RESULT") ~= 0 then self.rb_msg = p end
    end
  end
  return false
end

--- Sends the message held while a go-back ran.
---@return boolean sent true when it was sent and the frame ends
function Coop:_stub_resend_rb()
  local box = self.box
  if self.rb_msg then
    local c = self.rb_msg
    self.rb_msg = nil
    self.env.mem.write8(A.sLockFieldControls, 0) -- the state was taken with them held (CMD_SCENE locks them again)
    box:send(c)
    self.pending = c
    return true
  end
  return false
end

--- Updates the story gate byte the stub reads and runs the scene and list watchers.
---@param pos table the player's position this frame
function Coop:_stub_gate(pos)
  local box = self.box
  local tiles = self:_rules().together_tiles
  self.free = self:_free_effective()
  local gate = self.trio and self:_trio_gate(pos, tiles, self.free) -- a trio's split play: only those together
    or together.gate_closed(pos, self.remote, self.in_room, tiles)
  self.real_gate = gate
  -- who was with us when the script now running began (lib/coop/starters.lua: a delivery goes to them). Held while it runs:
  -- they may walk off or drop while we are still reading, and the flags of what it gives are shared either way
  local mem = self.env.mem
  if mem.read8(A.sGlobalScriptContextStatus) == 2 and mem.read8(A.sLockFieldControls) == 0 then
    self.with_me = not self.free and gate == 0 and self:_partner_ok()
  end
  if self.free then gate = 0 end -- free mode: the story does not wait for the partner
  if gate ~= self.last_gate then
    box:set_u8("GATE_CLOSED", gate)
    self.last_gate = gate
  end
  self:_scene_watch(pos)
  self:_list_tick(pos)
end

--- Forgets the trainer's sight already told: the partner is back, or the player walked out of it (no stop for a while with
--- the player free on the map; a menu holds the controls and counts for nothing).
---@param count integer the stub's blocked counter
function Coop:_sight_tick(count)
  if not self.sight_told then return end
  if self.real_gate == 0 then self.sight_told = nil return end
  if count ~= self.blocked_seen or not self.save:overworld() or self.env.mem.read8(A.sLockFieldControls) ~= 0 then
    self.sight_quiet = 0
    return
  end
  self.sight_quiet = (self.sight_quiet or 0) + 1
  if self.sight_quiet >= SIGHT_LEFT then self.sight_told = nil end
end

--- Reacts to a story script or trigger the stub stopped (the stub's blocked counter changed).
---@param pos table the player's position this frame
function Coop:_stub_blocked(pos)
  local box = self.box
  local count = box:u32("BLOCKED_COUNT")
  self:_sight_tick(count)
  if count ~= self.blocked_seen then
    self.blocked_seen = count
    local kind = box:u8("BLOCKED_KIND")
    if kind == 4 then
      -- a story script this game may not start alone (lock-step): the player stands still, the partner is asked
      self.env.mem.write8(A.gPlayerAvatar + 2, 0)
      self:_ls_blocked(pos, box:u32("BLOCKED_ARG"))
    elseif kind == 2 then
      -- a story trigger under the player's feet was stopped: the player stands still (runningState NOT_MOVING, or the field
      -- takes the stopped step again on every frame and the trigger fires again) and steps back the way they came
      local coord = self:_coord_script(box:u32("BLOCKED_ARG"))
      if not (coord and self:_waits_at_the_edge(pos)) then
        self.env.mem.write8(A.gPlayerAvatar + 2, 0)
        if coord then self.back = { dir = pos.dir, x = pos.x, y = pos.y } end
      end
      if not (self.follow or self.wait) then self:_invite_send(pos, box:u32("BLOCKED_ARG")) end
    end
    -- a crossing both make (this game following, or waiting on the far side): the partner is on the way, nothing to tell
    local coming = kind == 2 and (self.follow or self.wait)
    -- a trainer's sight stops the game on every frame spent in it: said once per stay (_sight_tick)
    local sight = kind == 1 and box:u32("BLOCKED_ARG") or nil
    if kind ~= 4 and not coming and not (sight and sight == self.sight_told) and self.frame - self.last_notice >= M.NOTICE_EVERY then
      self.last_notice, self.sight_told = self.frame, sight
      if kind == 1 then self:notify(self:_apart_notice(pos, "note.trainer_together", "note.trainer_at"))
      else self:notify(self:_apart_notice(pos, "note.together_on", "note.together_at")) end
    end
  end
end

--- May a refused player step back off the trigger tile now? A scripted step ignores collisions, so the tile is looked at first.
---@param pos table the player's position this frame
---@param b table the step back (Coop:_on_ls, "zn")
---@return boolean? true: go; false: someone stands there, wait; nil: no way back (a wall, a ledge, the map's edge)
function Coop:_back_clear(pos, b)
  local w, m = WAY_BACK[b.dir], self.env.mem
  local x, y = pos.x + w[1], pos.y + w[2]
  if not (follow.in_map(m, A.gMapHeader, x, y) and follow.walkable(m, x, y)) then return nil end
  for _, o in ipairs(self:_objects()) do if o.x == x and o.y == y then return false end end
  local others = { self:_partner_ok() and self.remote or nil }
  if self.trio then
    others = {}
    for _, s in ipairs(peers.present(self.peers, self.seat, true)) do others[#others + 1] = self.peers[s].remote end
  end
  for _, r in ipairs(others) do
    if r.group == pos.group and r.map == pos.map and r.x == x and r.y == y then return false end
  end
  return true
end

--- Sends the step back off a stopped trigger tile.
---@param pos table the player's position this frame
---@return boolean sent true when it was sent and the frame ends
function Coop:_stub_step_back(pos)
  local box = self.box
  local b = self.back
  if b and (b.x ~= pos.x or b.y ~= pos.y or not loader.BACK[b.dir] or b.ls and (b.g ~= pos.group or b.m ~= pos.map)) then
    self.back = nil
  elseif b then
    if b.ls then
      local clear = self:_back_clear(pos, b)
      if clear == false and self.frame - b.at < M.BACK_WAIT then return false end -- held (`_hold_controls`) until they move away
      if not clear then self.back = nil; return false end
      self:_hold_controls(true) -- the script takes the controls itself and gives them back
    end
    self.back = nil
    local c = { cmd = mailbox.CMD.SCENE, go = loader.BACK[b.dir], back = b }
    box:send(c)
    self.pending = c
    return true
  end
  return false
end

--- The help screen of FireRed and LeafGreen (L or R) is open, by the game's own byte: 1 from its opening until it has closed.
--- Emerald has no such screen, and a hack may use the byte for something else.
---@return boolean
function Coop:_help_open()
  return A.sInHelpSystem ~= nil and not rules.hack() and self.env.mem.read8(A.sInHelpSystem) == 1
end

--- Says once why the stub's heartbeat does not advance: the game's help screen halts its code (one notice per game session), or
--- nothing explains it and the patch is not running (one notice per stop). The time with the help open does not count as a stop,
--- and neither does the native save, which writes the cartridge without leaving its own loop (M.HEARTBEAT_STALLED).
function Coop:_stub_heartbeat()
  local hb, now = self.box:u32("HEARTBEAT"), self.frame
  if hb ~= self.last_hb then
    self.last_hb, self.last_hb_frame, self.hb_still, self.hb_warned = hb, now, now, false
  elseif self:_help_open() then
    self.hb_still = now
    if now - self.last_hb_frame > M.HEARTBEAT_TIMEOUT and not self.help_noted then
      self.help_noted = true
      self:notify(say("note.help_open"))
    end
  elseif now - self.hb_still > M.HEARTBEAT_STALLED and not self.hb_warned then
    self.hb_warned = true
    self:notify(say("note.patch_stalled"))
  end
end

--- The patch is in place but the game has stopped calling it: the help screen of FireRed and LeafGreen, which halts every other
--- callback while memory still says "free on the map". The player can take part in nothing until it closes.
---@return boolean
function Coop:_paused()
  return self.last_hb ~= nil and self.frame - self.last_hb_frame > M.HEARTBEAT_PAUSED
    and self.box:u32("HEARTBEAT") == self.last_hb -- read now: _stub_heartbeat does not run on every frame
end

--- Looks up the partner ghosts' and followers' objects in the game.
---@return table found fields obj/obj2 (the ghosts), obj3/obj4 (the followers) and extra..extra4 (stray duplicates to remove)
function Coop:_stub_lookup_ghosts()
  -- The partner's object is looked up in the game itself, never trusted to a remembered slot: the game keeps the object when
  -- it only resets callback1 (a battle, a menu screen, a loaded save) and the memory of the slot goes with the stub, and its
  -- own duplicate check lets a second one in when the map ids differ. One object is kept, any other is removed.
  local obj, extra, id1 = self:_ghost_obj(mailbox.PARTNER_LOCAL_ID, self.obj_id)
  self.obj_id = id1 -- nil: none (the game deleted it on a map change)
  -- the trio's second ghost: the same lookup under its own local id; a duo never holds one (a stray is removed)
  local obj2, extra2, id2 = self:_ghost_obj(mailbox.GHOST2_LOCAL_ID, self.obj_id2)
  self.obj_id2 = id2
  -- the partner's following Pokemon: its own local id, one tile behind the partner's ghost. A trio draws the follower of each
  -- other seat: the first ghost's under 0xF3 and the second ghost's under 0xF0 (a duo never holds a 0xF0: a stray is removed)
  local obj3, extra3, id3 = self:_ghost_obj(mailbox.FOLLOWER_LOCAL_ID, self.obj_id3)
  self.obj_id3 = id3
  local obj4, extra4, id4 = self:_ghost_obj(mailbox.FOLLOWER2_LOCAL_ID, self.obj_id4)
  self.obj_id4 = id4
  return { obj = obj, extra = extra, obj2 = obj2, extra2 = extra2, obj3 = obj3, extra3 = extra3, obj4 = obj4, extra4 = extra4 }
end

--- No ghost is drawn by a game that is not on screen (self.ghosts_shown, nil = shown), nor inside the Quest Log recap: it
--- replays a past scene, where the partner's position of now has no place.
---@return boolean
function Coop:_ghosts_hidden()
  return self.ghosts_shown == false or self:_ql_replaying()
end

--- Computes each ghost's target (stored in `gh`) and replays the partner's steps; sets self.replaying and self.replaying2.
---@param pos table the player's position this frame
---@param gh table the lookup from Coop:_stub_lookup_ghosts; gains r1, r2, v1, v2
function Coop:_stub_replay_ghosts(pos, gh)
  local obj, obj2 = gh.obj, gh.obj2
  -- each ghost's target on this map's grid (a partner on a connected map too) and the steps it replays (the trio's second ghost too)
  local r1, r2, v1, v2, src1, src2 = self:_ghost_targets(pos)
  if self:_ghosts_hidden() then r1, r2, src1, src2 = partner.target(r1, false), partner.target(r2, false), nil, nil end -- nothing to replay either
  if partner.map_shifting(self.save:object(self.save:player_object_id()), pos) then
    self.replaying, self.replaying2 = true, true -- the objects are still on the old map's grid; the ghosts wait a frame
  else
    self.replaying = self:_replay(pos, 1, obj, r1, src1, v1, r2)
    self.replaying2 = self:_replay(pos, 2, obj2, r2, src2, v2, r1)
  end
  gh.r1, gh.r2, gh.v1, gh.v2 = r1, r2, v1, v2
end

--- Sets the stub's wild-pair-enabled byte and, outside a pair battle, its rules byte.
function Coop:_stub_battle_bytes()
  local box = self.box
  -- wild pair encounter: only together and with no other pair battle in progress or requested
  -- A trio: the choice is the nearest free seat on this GBA screen, not the story gate
  local wb_on = ((self.trio and self:_trio_wild_partner() ~= nil or not self.trio and self:_partner_ok() and self.real_gate == 0)
    and not self.pair:busy() and not self.pb_request and self:_rules().wild_pairs > 0) and 1 or 0
  if box:u8("WB_ENABLED") ~= wb_on then box:set_u8("WB_ENABLED", wb_on) end
  if not self.pair:busy() then -- outside a pair battle the rules byte only carries the cheat (a pair battle writes all of it)
    local flee = rules.encode({ cheat_flee = self.extras:effective().cheat_flee })
    if box:u8("RULES") ~= flee then box:set_u8("RULES", flee) end
  end
end

--- Handles the pending pair-battle requests (trainer and wild), the duel invitation and the fallbacks to the original battle.
---@return boolean ended true when the frame ends
function Coop:_stub_pair_requests()
  local box = self.box
  -- pending trainer battle
  -- also with the partner's connection just dropped, for a trainer that waits for its word (Coop:_won_word)
  local pb_on = (self:_partner_ok() or self.won_wait and self.frame < self.won_wait.till) and 1 or 0
  if box:u8("PB_ENABLED") ~= pb_on then box:set_u8("PB_ENABLED", pb_on) end
  if box:u8("PB_REQ") == 1 and not self.pb_request then self:_on_trainer_battle() end
  if box:u8("WB_REQ") == 1 and not self.pb_request then self:_on_wild_battle() end
  if self.second then self:_second_wild() end
  local r = self.pb_request
  local go = self.duel_go
  if go and (r or self.frame > go.till) then
    self.duel_go = nil -- another battle came first, or the partner never got free: the invitation is over
  elseif go and self:_free_for_pair() then
    self.duel_go = nil
    self:_ask_pair({ a = 0, b = 0, lone = false, keep_b = false, role = 0, tries = 0, duel = go.f })
  end
  r = self.pb_request
  if r and self.pb_retry_at and self.frame >= self.pb_retry_at then
    self.pb_retry_at = nil
    self:_ask_pair(r)
  end
  if self.pb_continue and not self.pending then
    self.pb_continue = false
    self:_battle_skip()
  end
  if self.pb_release and not self.pending then
    -- request cancelled (the partner left or does not answer): the trainer's script ends without a battle
    self.pb_release = false
    local c = { cmd = mailbox.CMD.PAIR_RELEASE }
    box:send(c)
    self.pending = c
    return true
  end
  if self.pb_fallback == "wild" and not self.pending then
    -- the original wild battle, 1v1, with the encounter's Pokémon (WILD_A)
    self.pb_fallback = false
    local c = { cmd = mailbox.CMD.WILD_BATTLE }
    box:send(c)
    self.pending = c
    return true
  end
  if self.pb_fallback and not self.pending then
    -- the game's original trainer battle, then its end-of-battle callback
    self.pb_fallback = false
    self.env.mem.write32(A.gMain + 8, A.CB2_EndTrainerBattle | 1)
    local c = { cmd = mailbox.CMD.TRAINER_BATTLE }
    box:send(c)
    self.pending = c
    return true
  end
  if self.pb_request then return true end
  return false
end

--- Starts the next lend, heal, door (lib/coop/doors.lua), follow, lock-step or trade command.
---@param pos table the player's position this frame
---@return boolean sent true when one was sent and the frame ends
function Coop:_stub_start_command(pos)
  local box = self.box
  local lc = self:_lend_cmd() or self:_ko_cmd() -- the reserve's evolution after a trio win; the heal in place
  if lc then
    box:send(lc)
    self.pending = lc
    return true
  end
  local dc = self:_door_cmd(pos) -- before a story scene's walk: it goes through that door
  if dc then
    box:send(dc)
    self.pending = dc
    return true
  end
  local sf = self:_follow_start(pos)
  if sf then
    box:send(sf)
    self.pending = sf
    return true
  end
  local ss = self:_ls_start(pos)
  if ss then
    box:send(ss)
    self.pending = ss
    return true
  end
  -- a trade waits for its script to open in this game
  if self.trade.want_open and self:_free_for_pair(true) then
    self.trade.want_open = false
    local c = { cmd = mailbox.CMD.TRADE_OPEN }
    box:send(c)
    self.pending = c
    return true
  end
  return false
end

--- A save that adopted the story past the roamer's release has none: the game's own `special InitRoamer` (lib/roamer.lua).
--- CFRU (several roamers, data.roamers) takes one per command, its arguments in VAR_0x8000..0x8003.
---@return boolean sent
function Coop:_stub_roamer_command()
  local g = roamer.game(K)
  if not g or self.frame % 60 ~= 0 or (self.seen and not self.synced) or self.cp_expect then return false end
  local sb1, mem = self.save:sb1(), self.env.mem
  if not sb1 then return false end
  local m
  if g.releases then
    local ok, natdex = pcall(require("lib.names"), "sSpeciesToNationalPokedexNum")
    local block = self.save:dex_block()
    m = roamer.next(g, mem.read16, self:_flag_reader(), self:_var_reader(),
      function(species) return roamer.met(K, mem, block, ok and natdex or nil, species) end)
    if not m then return false end
  elseif not roamer.due(g, mem.read8(sb1 + g.at + roamer.LEVEL_OFF), self:_flag_reader(), self:_var_reader()) then
    return false
  end
  if not self:_free_for_pair() then return false end
  local at = mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  for i, b in ipairs(roamer.script(g)) do mem.write8(at + i - 1, b) end
  -- the arguments are free to write: no script is using them
  if g.kind then mem.write16(A.gSpecialVar_0x8004, self.save:var(g.kind) or 0) end
  for i, v in ipairs(m or {}) do mem.write16(g.args + (i - 1) * 2, v) end
  local c = { cmd = mailbox.CMD.SCENE, go = at, roamer = true }
  self.box:send(c)
  self.pending = c
  self.env.log("roamer: the story released it and this game has none, InitRoamer" .. (m and " " .. m[1] or ""))
  return true
end

--- Whether the bag has no place for what the command c would add. Asked before c goes out: Radical Red's engine says yes on a full
--- pocket and writes the item outside it (Save:bag_room; true on every other game, which answers it itself).
---@param c table command
---@return boolean
function Coop:_no_room(c)
  if c.cmd ~= mailbox.CMD.GIFT or c.arg ~= mailbox.GIFT.ADD then return false end
  local function has(id) return id ~= 0 and (self.save:item_count(id) or 0) > 0 end
  if c.gfx == 1 and (has(c.x) or has(c.y)) then return false end -- "only if they lack it": nothing is added
  return not self.save:bag_room(c.x, c.obj)
end

--- The delivery at the head of the queue was answered: 0 given, 1 no room, 2 already here.
---@param res integer
function Coop:_gift_done(res)
  local g = table.remove(self.gift_q, 1)
  self:_applied(g)
  self:_item_in(g.msg, res)
  if g.msg.story then -- an item the story this game continues assumes (lib/reunite.lua)
    self.env.log(string.format("story item: %d -> %d", g.msg.i, res))
    if res ~= 2 and not (res == 1 and g.msg.late and g.msg.late > 1) then self:notify(gifts.story_text(g.msg.i, res, self:_names())) end
  else
    self.env.log(string.format("partner delivery: type %d, %d -> %d", g.msg.k, g.msg.i, res))
    self:_once_got(g.msg, res)
    local text = gifts.describe(g.msg, res, self:_names())
    if text then self:notify(text) end
  end
end

--- Sends the next queued effect, delivery or extras command.
---@return boolean sent true when one was sent and the frame ends
function Coop:_stub_queued_command()
  local box = self.box
  local fx = self.fx_q[1]
  while fx and self.frame - fx.at > 60 do table.remove(self.fx_q, 1); fx = self.fx_q[1] end -- too late to be seen
  if fx and (fx.due or 0) <= self.frame and self:_free_for_remove() then -- a short effect of the game's own, no script, no object (CMD_DUST)
    box:send(fx.c)
    self.pending = fx.c
    return true
  end
  if self:_stub_roamer_command() then return true end
  local g = self.gift_q[1]
  if g and g.c and (not self.seen or self.synced) and not self.cp_expect
    and (self:_free_for_pair() or g.c.cmd == mailbox.CMD.REMOVE_OBJ and self:_free_for_remove()) then
    local done = g.msg and gifts.once_flags(g.msg)
    if self:_gift_here(g.msg) or self:_gift_over(g.msg) then
      self:_applied(table.remove(self.gift_q, 1))
      self:_item_in(g.msg, 2)
      self.env.log(string.format("item %d not given twice", g.msg.i))
    elseif done and self.save:flag(done) == 1 or g.msg and g.msg.had then -- this player already had theirs: nobody gets it twice
      self:_applied(table.remove(self.gift_q, 1))
      self.env.log(string.format("partner delivery: type %d, %d not given (already received)", g.msg.k, g.msg.i))
    elseif g.msg and self:_no_room(g.c) then -- answered as the other games' engines do; waiting would hold every joint save
      self:_gift_done(1)
    else
      box:send(g.c)
      self.pending = g.c
      return true
    end
  end
  local ec = self.extras:plan(self:_free_for_pair(), self.frame) -- convenience and cheat commands
  if ec and self:_no_room(ec) then -- answered here as Emerald's engine answers it: told, kept or asked again by who asked
    local text = self.extras:done(ec, 1, self.frame)
    if text then self:notify(text) end
  elseif ec then
    box:send(ec)
    self.pending = ec
    return true
  end
  return false
end

--- Sends the next story or blob command.
---@param pos table the player's position this frame
---@param obj table|nil the partner ghost's object, as found by Coop:_stub_lookup_ghosts
---@param obj2 table|nil the trio's second one
---@return boolean sent true when one was sent and the frame ends
function Coop:_stub_story_command(pos, obj, obj2)
  local box = self.box
  local sc = self:_story(pos)
  if sc then
    box:send(sc)
    self.pending = sc
    return true
  end
  local bc = self:_blob_cmd(obj, obj2)
  if bc then
    box:send(bc)
    self.pending = bc
    return true
  end
  return false
end

--- Plans and sends the next ghost, follower or icon command; the last step of the frame.
---@param pos table the player's position this frame
---@param gh table the lookup and targets from Coop:_stub_lookup_ghosts and Coop:_stub_replay_ghosts
function Coop:_stub_ghost_plan(pos, gh)
  local box = self.box
  local r1, r2, v1, v2 = gh.r1, gh.r2, gh.v1, gh.v2
  local obj, extra, obj2, extra2 = gh.obj, gh.extra, gh.obj2, gh.extra2
  local obj3, extra3, obj4, extra4 = gh.obj3, gh.extra3, gh.obj4, gh.extra4
  local viewer = self.is_host and "host" or "guest"
  local hide = self:_ghosts_hidden() -- the plan below then removes any it holds
  r1, r2 = self:_as_siblings(pos, r1), self:_as_siblings(pos, r2)
  local l1, l2 = self:_trio_looks(r1, r2, v1 or viewer, v2 or viewer) -- a trio: the avatar states its sprites can show
  local shown1 = not hide and self:_shown_remote(pos, l1, 1) or nil
  self:_ghost_pass(pos, obj, shown1, l1)
  local cmd = (extra or not self.replaying) and partner.plan(pos, shown1, obj, v1 or viewer, extra) or nil -- a replayed step goes on
  if cmd and cmd.cmd == mailbox.CMD.SPAWN then self:_ghost_style(cmd.gfx, shown1 and shown1.var, v1 or viewer, 1, shown1 and shown1.look) end
  if not cmd then
    local shown2 = not hide and self:_shown_remote(pos, l2, 2) or nil
    self:_ghost_pass(pos, obj2, shown2, l2)
    cmd = (extra2 or not self.replaying2) and partner.plan(pos, shown2, obj2, v2 or viewer, extra2) or nil
    if cmd and cmd.cmd == mailbox.CMD.SPAWN then
      cmd.lid = mailbox.GHOST2_LOCAL_ID
      self:_ghost_style(cmd.gfx, shown2 and shown2.var, v2 or viewer, 2, shown2 and shown2.look)
    end
  end
  -- the followers come after both ghosts, so a crowded object table (16 slots; Radical Red fills 13) spends its last slots on people
  local function follower(r, o, ex, view, lid)
    local shown = not hide and self:_follower_target(r) or nil
    local fx = shown and shown.fol
    if fx and fx > 0xFF then fx = nil end -- the stub's spawn reads the lower byte only: a larger id is not drawn
    local c = partner.plan(pos, fx and shown or nil, o, view or viewer, ex, fx) -- never a replay: it walks to its tile like the plan's ghost
    if c and c.cmd == mailbox.CMD.SPAWN then c.lid = lid end
    return c
  end
  cmd = cmd or follower(r1, obj3, extra3, v1, mailbox.FOLLOWER_LOCAL_ID)
  cmd = cmd or follower(self.trio and r2 or nil, obj4, extra4, v2, mailbox.FOLLOWER2_LOCAL_ID)
  cmd = cmd or self:_icon_cmd(obj, obj2) or self:_crown_cmd(obj, obj2) -- the icon waits for a frame the ghosts need nothing
  self:_icon_blink() -- a menu's icon blinks, whatever this frame sends
  self:_crown_dress() -- and the crown keeps our picture
  if cmd then
    box:send(cmd)
    self.pending = cmd
  end
end

--- Runs the stub's mailbox for one frame, one step after another; a step that returns true ends the frame, and nothing runs
--- while a pair battle owns the mailbox.
---@param pos table the player's position this frame
function Coop:_run_stub(pos)
  -- first: a game stopped with a command of ours unanswered (its help screen opened) never gets past the next step
  self:_stub_heartbeat()
  if self:_stub_collect_result() then return end
  if self:_stub_resend_rb() then return end
  self:_stub_gate(pos)
  self:_stub_blocked(pos)
  if self:_stub_step_back(pos) then return end
  self:_skin_tick(pos)
  local gh = self:_stub_lookup_ghosts()
  self:_stub_replay_ghosts(pos, gh)
  self:_stub_battle_bytes()
  if self.pair:busy() then return end -- the mailbox belongs to the pair battle
  if self:_stub_pair_requests() then return end
  if self:_stub_start_command(pos) then return end
  if self:_stub_queued_command() then return end
  if self:_stub_story_command(pos, gh.obj, gh.obj2) then return end
  self:_stub_ghost_plan(pos, gh)
end
