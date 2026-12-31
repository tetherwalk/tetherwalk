-- SPDX-License-Identifier: GPL-3.0-or-later

-- NPC sync and the story lock-step: shared scenes start in both games together, and when the partner drops mid-scene this game
-- goes back to a snapshot taken before it (rollback).
local syms = require("data.symbols")
local rom = require("lib.rom")
local partner = require("lib.partner")
local mailbox = require("lib.mailbox")
local loader = require("lib.loader")
local puzzle = require("lib.coop.puzzle")
local trade = require("lib.trade")
local strings = require("lib.strings")
local policy = require("lib.flagpolicy")
local follow = require("lib.follow")
local npcs = require("lib.npcs")
local peers = require("lib.peers")
local marks = require("lib.coop.continue_marks")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local QUIET_CMD, say, STORY, OWN_SCRIPT, SELECTED_OBJECT, LAST_TALKED, FACING, M, Coop, int, FACE = C.QUIET_CMD, C.say, C.STORY, C.OWN_SCRIPT, C.SELECTED_OBJECT, C.LAST_TALKED, C.FACING, C.M, C.Coop, C.int, C.FACE
local CTX = C.CTX
local DONE = "already done here" -- the refusal ("zn") of a partner who has played it
local LEFT = "the map was left" -- the refusal ("zn") of a partner who is not on the scene's map any more
local PARKED = "waits for the partner's choice" -- the refusal ("zn") of a partner parked in a pick

-- ---- NPC sync (lib/npcs.lua) ----------------------------------------------------------------------
-- Every overworld frame with the stub in: positions while both players are on this map (the host drives, the guest's copies
-- follow), this player's talks ("nt"/"ne"), the partner's busy holds and the notice of a refused talk.
local AHEAD = { [1] = { 0, 1 }, [2] = { 0, -1 }, [3] = { -1, 0 }, [4] = { 1, 0 } }
-- the partner (a pair) was on this map and now is on another one while this player stayed: if the tile it left from is a door,
-- the game's own door animation opens and closes it here (CMD_DOOR), as it did in the partner's game. A tile that is no door starts
-- nothing (the game's function says so), so stairs, caves and map edges cost one command.
function Coop:_door_watch(pos, r)
  local last = self.door_last
  local same = r ~= nil and self:_partner_ok() and r.group == pos.group and r.map == pos.map
  if same then
    self.door_last = { g = pos.group, m = pos.map, x = r.x, y = r.y, d = r.dir, at = self.frame }
  elseif last then
    self.door_last = nil
    if not self.trio and last.g == pos.group and last.m == pos.map and self.frame - last.at <= 30 and r ~= nil
        and A.FieldAnimateDoorOpen and A.FieldAnimateDoorClose and #self.fx_q < 4 then
      self.fx_q[#self.fx_q + 1] = { c = { cmd = mailbox.CMD.DOOR, arg = 1 | ((last.d or 0) << 4), x = last.x, y = last.y, door = 1 },
        at = self.frame }
    end
  end
end

--- The notice that the partner is with the person this player talked to.
---@param seat? integer the partner's seat (a trio)
function Coop:_npc_refused(seat)
  if self.frame - self.npc_notice < M.NOTICE_EVERY then return end
  self.npc_notice = self.frame
  self:notify(string.format(strings.get("npc.busy"), seat and string.format(strings.get("note.player"), seat + 1) or self:_partner_name()))
end

--- Whether this player, or a partner last heard on this map (`pos`), stands on the tile (x, y).
function Coop:_stands(pos, x, y)
  if pos.x == x and pos.y == y then return true end
  local function at(r) return r ~= nil and r.group == pos.group and r.map == pos.map and r.x == x and r.y == y end
  if not self.trio then return at(self.remote) end
  for _, p in pairs(self.peers) do
    if at(p.remote) then return true end
  end
  return false
end

--- Per-frame NPC sync (lib/npcs.lua): tells the stub which story scripts and objects the partner holds busy and reports this player's talks.
---@param pos table this player's position
function Coop:_npc_tick(pos)
  local mem, r, i = self.env.mem, self.remote, self.ls_in
  local on = self:_partner_ok() and r ~= nil and r.group == pos.group and r.map == pos.map and not self.pair:busy()
  local host, lower = self.is_host, nil
  if self.trio then on, host, lower = self:_trio_npc(pos) end -- every other seat on this map
  self:_door_watch(pos, r)
  -- the partner is on this map, also while a pair battle runs (the trainer's tile is told then)
  local here = on or (not self.trio and self.pair:busy() and self:_partner_ok() and r ~= nil and r.group == pos.group and r.map == pos.map)
  local ctx = {
    frame = self.frame, host = host, lower = lower, pos = pos, mem = mem, box = self.box, on = on, here = here,
    per_player = function(f) return policy.base(f) == 0 end,
    flag = function(f) return self.save:flag(f) == 1 end,
    free = function(from) return self:_free_since(from) end,
    -- a pair battle: whoever talked to its trainer before it is still with them after it
    fighting = self.pair:busy() and self:_partner_ok(),
    reading = function(from) return self:_won_read(from) end,
    own_script = function(a) return OWN_SCRIPT[a] == true end,
    -- a shared scene runs (both games run the same script), or one is about to start here
    paused = self.scene ~= nil or (i ~= nil and i.state ~= nil),
    -- this player talked to an object whose shared scene waits for the partner: it stands still until the scene starts
    asking = self.ls_out and self.ls_out.lt ~= 0 and self.ls_out.lt or nil,
    saving = self.native_save ~= nil or self.box:u8("SV_STATE") ~= 0 or self.trade.s ~= nil,
    -- a partner's push waits for the overworld, and for the tile it ends on to have no player
    field = self.save:overworld(),
    stands = function(x, y) return self:_stands(pos, x, y) end,
    script = mem.read8(A.sGlobalScriptContextStatus) ~= 2,
    -- a script one of our commands started (a gift, a walk, a shared scene) is not a talk
    ours = (self.pending ~= nil and (self.pending.extra or not QUIET_CMD[self.pending.cmd])) or self.frame - self.cmd_done_at <= 2 or self.scene ~= nil or self.ls_out ~= nil or i ~= nil
      or self.trade.s ~= nil,
    -- what a talk sets (gSelectedObjectEvent, gSpecialVar_LastTalked), with the object in front of the player (or two tiles
    -- ahead: a counter)
    talk_check = function(objs)
      local lt = mem.read16(LAST_TALKED)
      local o, a = objs[lt], AHEAD[pos.dir]
      if not (o and a) or o.slot ~= mem.read8(SELECTED_OBJECT) then return nil end
      local dx, dy = o.x - pos.x, o.y - pos.y
      if (dx == a[1] and dy == a[2]) or (dx == 2 * a[1] and dy == 2 * a[2]) then return lt end
      return nil
    end,
    -- the partner's cut tree or smashed rock is gone here too (the removal also sets the object's flag)
    remove = function(lid)
      self.gift_q[#self.gift_q + 1] = { c = { cmd = mailbox.CMD.REMOVE_OBJ, obj = lid, x = pos.map, y = pos.group } }
    end,
    -- the dust of a boulder the partner pushed (the game's FldEff_Dust through the stub, patches/coop.c CMD_DUST); a ROM
    -- whose data do not name the effect shows none
    dust = function(x, y)
      if not A.FldEff_Dust then return end
      local q = self.fx_q
      if #q < 4 then q[#q + 1] = { c = { cmd = mailbox.CMD.DUST, x = x, y = y }, at = self.frame } end
    end,
    -- the "!" a trainer shows when it spots the partner's player (CMD_ICON arg 3 over the copy's object slot)
    exclaim = function(slot)
      if not A.FldEff_QuestionMarkIcon or not A.gSprites then return end
      local q = self.fx_q
      if #q < 4 then q[#q + 1] = { c = { cmd = mailbox.CMD.ICON, arg = 3, obj = slot, fx = true }, at = self.frame } end
    end,
    refused = function(seat)
      self.env.log("npc: a talk to a busy NPC was refused")
      self:_npc_refused(seat)
    end,
  }
  for _, m in ipairs(self.npcs:tick(ctx)) do self:send(m) end
end

-- ---- story lock-step ------------------------------------------------------------------------
-- The rule: while together (story mode "together", partner connected) a story moment runs as one shared scene in both games at
-- once, or it does not start. A story script is a one-time story script (kind 2 of the one-time table) or any script of the
-- current map that lib/follow.lua lists (story_scripts: ON_FRAME on a story var, a trigger tile on a story var, a trigger, sign
-- or person whose script writes the shared story now). The stub stops such a start (BLOCKED_KIND 4) unless it is our own
-- CMD_SCENE. Then:
--   this game asks ("zq") and holds still;
--   the partner, once on the same map and free (and, with story_follow "ask", once its player said Go), holds still too and
--   answers ready ("zr");
--   this game starts the script and says go ("zg"); the partner starts it.
-- The scene runs on the asker's temporary state: its temp vars and temp flags (cleared by the game on every map load, so each game
-- holds its own) travel with "zq" and are written in the partner's game before it starts. Without that the two games take
-- different branches of one script (Lt. Surge's trash cans: each game rolls its own two cans when the gym loads).
-- Nobody starts first alone. Until it hears "zr" the asker can cancel ("zx", the B button); the partner can refuse ("zn", Later).
-- Both asking at once: the host's request counts and the guest drops its own. A partner that leaves stops all of it.

M.TEMP_VARS = 16  -- VAR_TEMP_0..F: var indexes 0..15
M.TEMP_FLAGS = 15 -- FLAG_TEMP_1..F: flag ids 1..15 (the ids above hide temporary objects on some games: left alone)
M.LIST_EVERY = 30 -- frames between two readings of the current map's story scripts (the vars and flags they depend on move)
M.PATH_MAX = 40   -- steps of the follower's walk to the partner's warp at most; further away it takes the warp (no walk)
M.KEY_B = 2 -- the GBA B button (mGBA's key mask)
M.BACK_WAIT = 600  -- frames a refused player waits for the tile behind to clear (someone stands there) before they are let go
M.CANCEL_HOLD = 45 -- frames a new press of B lasts before it stops the wait
M.SCENE_ROW = 3 -- steps between two trigger tiles of one scene (a row of up to four tiles, a script each)

--- Lock-step is on: together with a connected partner
---@return boolean
function Coop:_lockstep() return self:_partner_ok() and not self.free end

--- A reader of this game's variables.
---@return fun(idx: integer): integer?
function Coop:_var_reader()
  return function(idx)
    if idx >= follow.ITEM then return self.save:bag_count(idx - follow.ITEM) end
    return self.save:var(idx)
  end
end
--- A reader of this game's flags.
---@return fun(id: integer): integer?
function Coop:_flag_reader()
  return function(id) if id < policy.FLAGS_COUNT then return self.save:flag(id) end return nil end
end

-- The object the player talked to, if p is its script (a talk, not a step on a trigger): its localId and the facing.
function Coop:_talked(p)
  local m = self.env.mem
  local lt, ev = m.read16(LAST_TALKED), m.read32(A.gMapHeader + 4)
  if ev < 0x08000000 or ev >= 0x0A000000 then return 0, 0 end
  local base = m.read32(ev + 4)
  for i = 0, m.read8(ev) - 1 do -- struct ObjectEventTemplate: 24 bytes; localId +0, script +0x10
    if m.read8(base + i * 24) == lt and m.read32(base + i * 24 + 0x10) == p then return lt, m.read16(FACING) end
  end
  return 0, 0
end

--- The character of the map next door that runs one-time story script p: its object stays when the player walks over the border, and the
--- game lets the player talk to it from there. The current map lists no such script, so the talk was taken for a trigger tile and the
--- partner refused it ("not of this map").
---@param g integer the player's map group
---@param mp integer the player's map
---@param p integer script address
---@return table? person { lid, g, m }
function Coop:_next_door(g, mp, p)
  local here = STORY[p] ~= nil and self.geo:map(g, mp)
  local m = self.env.mem
  for _, c in ipairs(here and here.conns or {}) do
    local h = follow.header(m, c.group, c.map)
    local ev = h and m.read32(h + 4)
    if ev and rom.has(ev) then
      local base = m.read32(ev + 4)
      for i = 0, m.read8(ev) - 1 do
        if m.read32(base + i * 24 + 0x10) == p then return { lid = m.read8(base + i * 24), g = c.group, m = c.map } end
      end
    end
  end
end

-- A shared scene of a character next door starts here: what the field sets when the player talks to it. Not on this game's field (it came
-- another way): a slot with nobody in it, or the script would turn and wait for whoever this player talked to last.
function Coop:_select_next_door(n, dir)
  local m, at, empty = self.env.mem, nil, nil
  for i = 0, 15 do
    local a = A.gObjectEvents + i * 0x24
    if m.read8(a) & 1 == 0 then empty = empty or i
    elseif m.read8(a + 8) == n.lid and m.read8(a + 9) == n.m and m.read8(a + 10) == n.g then at = i break end
  end
  if not (at or empty) then return end
  m.write8(SELECTED_OBJECT, at or empty)
  m.write16(LAST_TALKED, n.lid)
  m.write16(FACING, dir or 0)
end

-- Is p's one-time scene already done in this game (its flag set)?
function Coop:_story_done(p)
  local f = STORY[p]
  return f ~= nil and f ~= 0 and self.save:flag(f) == 1
end

-- Is p's one-time scene a giver who keeps each player's own thing for them (lib/coop/continue_marks.lua, M.keeps)?
function Coop:_ls_own_gift(p)
  local f = STORY[p]
  return f ~= nil and f ~= 0 and marks.keeps(f)
end

--- Every frame in the overworld: the current map's story scripts, for the stub (STORY_LIST), read again on a new map and every
--- LIST_EVERY frames; and the lock-step switch (LOCKSTEP). A script that would do nothing now (follow.idle) is left out, asked on
--- every frame: flags change between two readings of the map.
---@param pos table this player's position
function Coop:_list_tick(pos)
  local box = self.box
  local ls = self:_lockstep() and not self:_won_alone(pos) and 1 or 0
  if box:u8("LOCKSTEP") ~= ls then box:set_u8("LOCKSTEP", ls) end
  local key = pos.group .. ":" .. pos.map .. ":" .. ls
  local mem = self.env.mem
  local var, flag = self:_var_reader(), self:_flag_reader()
  local fresh = self.list_key ~= key or self.frame >= self.list_at
  if fresh then
    self.list_key, self.list_at = key, self.frame + M.LIST_EVERY
    local list = {}
    if ls == 1 then -- alone (no partner, or free mode) the story is the game's own, as before
      list = follow.story_scripts(mem, follow.header(mem, pos.group, pos.map), var, flag, mailbox.STORY_MAX)
    end
    self.list = {}
    for _, p in ipairs(list) do
      -- a unique legendary is each player's own by its rule, and a service (a nurse, a shop) is every player's own: not shared
      -- scenes. An exclusive pick's root too (OWN_SCRIPT): FireRed's are kind 3 already; a hack's starter table has no one-time
      -- row, and once its keyed map groups were read the scan listed it, the lock-step held the partner's yes/no
      if not loader.is_own(p) and not loader.is_service(p) and not OWN_SCRIPT[p] and not loader.puzzles[p] then
        self.list[#self.list + 1] = p
      end
    end
  end
  local out = {}
  for _, p in ipairs(self.list) do
    if not follow.idle(mem, p, var, flag) then out[#out + 1] = p end
  end
  local same = table.concat(out, ",")
  if not fresh and same == self.list_out then return end
  self.list_out = same
  for i, p in ipairs(out) do mem.write32(mailbox.ADDR + mailbox.OFF.STORY_LIST + (i - 1) * 4, p) end
  box:set_u8("STORY_N", #out)
end

-- A story start continues the last one (no new Go in "ask"): the map's own scene on arrival (ON_FRAME), and this game arrived
-- here by a story warp both took, or by the warp of a shared scene, with no scene started here since. A talk, a sign or a
-- trigger is a new moment: it asks.
function Coop:_continues(pos, p)
  local c, mem = self.cont, self.env.mem
  return c ~= nil and c.g == pos.group and c.m == pos.map
    and follow.on_frame(mem, follow.header(mem, pos.group, pos.map), self:_var_reader(), self:_flag_reader()) == p
end

--- Is request r (`ls_in`, `ls_out`) for the scene that script p starts at x, y? The same script, or a trigger tile a few steps from
--- r's: a scene's row of tiles often has a script per tile (Emerald's running shoes). A talk (lt, or nd: a character next door) is
--- only itself.
local function same_scene(r, p, g, m, x, y, lt, nd)
  if not r or r.g ~= g or r.m ~= m then return false end
  if r.p == p then return true end
  if r.nd or nd then return false end
  return lt == 0 and r.lt == 0 and r.x and r.y and x and y and math.abs(r.x - x) + math.abs(r.y - y) <= M.SCENE_ROW or false
end

-- This game's temporary state for a shared scene: the temp vars, then the temp flags as bits; nil when no game is loaded
function Coop:_temps()
  local t, bits = {}, 0
  for i = 1, M.TEMP_VARS do
    t[i] = self.save:var(i - 1)
    if not t[i] then return nil end
  end
  for id = 1, M.TEMP_FLAGS do bits = bits | ((self.save:flag(id) or 0) << id) end
  t[M.TEMP_VARS + 1] = bits
  return t
end

-- The asker's temporary state, written here; anything but the list `_temps` makes is left alone (an older partner sends none)
function Coop:_temps_put(t)
  if type(t) ~= "table" then return end
  for i = 1, M.TEMP_VARS + 1 do
    local v = math.type(t[i]) == "integer" and t[i] or nil
    if not v or v < 0 or v > 0xFFFF then return end
  end
  for i = 1, M.TEMP_VARS do self.save:write_var(i - 1, t[i]) end
  for id = 1, M.TEMP_FLAGS do self.save:write_flag(id, (t[M.TEMP_VARS + 1] >> id) & 1) end
end

--- Is p a boat's scene (lib/loader.lua boat_scenes) that now only sails, by the var of its boat (lib/flagpolicy.lua ferries `open`)?
---@param p integer script address
---@return boolean
function Coop:_boat_sails(p)
  if not loader.boat_scenes[p] then return false end
  for _, f in ipairs(policy.ferries) do
    for id, v in pairs(f.open or {}) do
      if self.save:var(id - policy.VARS_START) == v then return true end
    end
  end
  return false
end

--- The stub stopped script p here. A boat's (lib/flagpolicy.lua ferries), with its sea between this player and every other one, that
--- changes nothing of the shared story but the boat's own state, starts alone: held for them, nobody could ever cross to the others.
--- What it writes of the boat reaches them as any flag does. The first sailing, which is story, waits as ever.
--- And a boat that now only sails (_boat_sails) starts alone wherever the others are: each player picks where to go.
---@param pos table this player's position
---@param p integer script address
---@return boolean started
function Coop:_ls_ferry(pos, p)
  if self.ls_out or self.follow_in then return false end
  local function alone()
    self.ls_again = { cmd = mailbox.CMD.SCENE, go = p, side = "alone", ferry = true, ls = { p = p, g = pos.group, m = pos.map } }
    return true
  end
  if self:_boat_sails(p) then return alone() end
  local others = self:_others()
  for _, f in ipairs(#others > 0 and policy.ferries or {}) do
    local apart = true
    for _, o in ipairs(others) do apart = apart and o[2] ~= nil and o[2].group ~= nil and policy.apart(f, pos, o[2]) end
    if apart then
      local story, boat = follow.story_write(self.env.mem, p, self:_var_reader(), self:_flag_reader(), nil, true, nil, f.own)
      if boat and not story then return alone() end
    end
  end
  return false
end

--- The stub stopped story script p here (kind 4): ask the partner
---@param pos table this player's position
---@param p table the script the stub stopped
function Coop:_ls_blocked(pos, p)
  local i = self.ls_in
  if self.ls_out or self.follow_in then return end -- already asking (an ON_FRAME scene fires on every free frame), or following
  local lt, f = self:_talked(p)
  local nd = lt == 0 and self:_next_door(pos.group, pos.map, p) or nil
  local same = same_scene(i, p, pos.group, pos.map, pos.x, pos.y, lt, nd)
  if i and not self:_ls_wins(i.from) then -- the host's request counts: this game answers it instead
    if same then i.go = true end -- asked ("ask") and walked into that very scene: that is the Go
    return
  end
  local w = self.frame_wait
  if w and w.p == p and w.rest and self.frame < w.rest and not i then return end -- refused just now: it rests (Coop:_frame_refused)
  local rp = self:_lang_ref(p) -- two languages: the script's name for the partner
  if self.two_languages and not rp then -- the reference does not know it: the partner could not run it, so nothing is asked
    if self.frame - self.last_notice >= M.NOTICE_EVERY then
      self.last_notice = self.frame
      self.env.log(string.format("story lock-step: 0x%08X has no name in the other language, not asked", p))
      self:notify(say("note.cant_go_on", self:_partner_name()))
    end
    return
  end
  self.ls_in = nil -- the host's own counts: the guest drops its request on hearing this one
  self.ls_n = self.ls_n + 1
  local ask = self:_rules().story_follow == "ask" and not self:_continues(pos, p) and not (same and i.ask) -- the other asked for it too
  self:_step_fresh(self.ls_n)
  -- a scene of the map that waited for the partner runs from the tile where it came due (Coop:_frame_stopped): both go there
  local at = w and w.p == p and w or { x = pos.x, y = pos.y, d = pos.dir }
  self.ls_out = { s = self.ls_n, p = p, g = pos.group, m = pos.map, x = at.x, y = at.y, d = at.d, ask = ask, state = "wait", lt = lt, nd = nd,
    walks = at == w and 2 or 0 }
  if self.trio then self.ls_out.g8 = peers.gather(self.ls_n, self:_trio_present()) end -- both others answer
  local id = lt ~= 0 and self.save:objects_with(lt)[1]
  local ob = id and self.save:object(id)
  self:send({ t = "zq", s = self.ls_n, p = not rp and p or nil, rp = rp, g = pos.group, m = pos.map, lt = lt, f = f, a = ask or nil,
    x = at.x, y = at.y, d = at.d, o = ob and { ob.x, ob.y, ob.dir } or nil, -- o: the talked NPC's tile (NPC sync)
    tv = self:_temps() })
  self.env.log(string.format("story lock-step: 0x%08X stopped, asking %s%s", p, self:_partner_name(), ask and " (ask)" or ""))
  if self.frame - self.last_notice >= M.NOTICE_EVERY then
    self.last_notice = self.frame
    local who = self.trio and self:_trio_wait_name("ask") or self:_partner_name() -- a trio: both others are waited for
    self:notify(say(ask and "note.wait_accept" or "note.wait_partner", who))
  end
end

--- Two requests at once: this game's beats seat f's. A duo: the host's; a trio: the lower seat's (seat 0 is the host)
---@param f integer? the other seat
---@return boolean
function Coop:_ls_wins(f)
  if self.trio and f and self.seat then return self.seat < f end
  return self.is_host
end

--- An older build's player waits at a question of the script it runs alone (_on_ls_request): it takes that for a scene of the two, and
--- would wait for this player's answer for ever. Told that this game's scene is over ("te"), it goes on by its own player's.
---@param from integer? a trio's seat
function Coop:_ls_own_run(from)
  if not (self.own_run and self.own_run[from or 0]) then return end
  if self.scene and self.scene.state == "shared" then self.own_run = nil return end
  self:send({ t = "te", to = from })
end

--- The partner's request ("zq"); from: a trio's asker seat (its answers go to it alone)
---@param msg table the "zq" request
---@param from integer? asking seat
function Coop:_on_ls_request(msg, from)
  local s, p, g, m = int(msg.s), int(msg.p), int(msg.g), int(msg.m)
  -- between two languages the script comes by its name in the reference ("rp") and nothing else is read as its address
  local named = self.two_languages or msg.rp ~= nil
  if named then p = self:_lang_own(msg.rp) end
  if not (s and g and m) then return end
  -- A puzzle's script is no shared scene here (our stub never stops it), but an older build still asks for it: "ready" at once,
  -- so theirs runs on alone, whatever our own flags say and without taking this player anywhere. A switch (kind 0: Pokemon
  -- Mansion's statues) the same: an older build holds it, and refused it once it was pressed. So is a ride (the cable car's attendant)
  -- and the walk out of it, which waits on a var that is each player's own.
  self.own_run = self.own_run or {} -- by seat
  self.own_run[from or 0] = p and (loader.puzzles[p] or loader.is_service(p) or self:_boat_sails(p)
    or rom.has(p) and g and m and follow.own_frame(self.env.mem, follow.header(self.env.mem, g, m), p)) or nil
  if self.own_run[from or 0] then
    return self:send({ t = "zr", s = s, to = from })
  end
  if not (p and rom.has(p)) then -- p: the script this game would run
    -- a name this game cannot run: answered "later", so the asker does not wait (the host's own request still counts)
    if named and self:_lockstep() and not (self.ls_out and self:_ls_wins(from)) then
      self.ls_out = nil
      self.env.log("story lock-step: a script this game cannot name, refused")
      self:send({ t = "zn", s = s, why = "later", to = from })
    end
    return
  end
  if not self:_lockstep() then return self:send({ t = "zn", s = s, why = "not together", to = from }) end
  -- This game holds its own script until the partner has chosen (Oak's lab): it cannot join a scene before that, and the partner
  -- cannot choose while it waits for this answer. The request is refused at once, so neither waits for the other.
  if self:_field_parked() then return self:send({ t = "zn", s = s, why = PARKED, to = from }) end
  if not self.ls_out and self:_frame_mine(p) then -- it came due here: this game asks, from its tile, as soon as the player is free
    return self:send({ t = "zn", s = s, why = "due here", to = from })
  end
  local i = self.ls_in
  if self.trio and i and i.from ~= from and i.from ~= nil and i.from < (from or 0) then return end -- a lower seat's is held
  local mine = self.ls_out
  local nd = (int(msg.lt) or 0) == 0 and self:_next_door(g, m, p) or nil
  local both = same_scene(mine, p, g, m, int(msg.x), int(msg.y), int(msg.lt) or 0, nd) -- both walked into the same scene: nobody is asked
  if mine then
    if self:_ls_wins(from) then return end -- this game's request counts: the guest drops its own on hearing it
    self.env.log("story lock-step: both asked at once, the host's request counts")
    self.ls_out = nil
  end
  if i and i.state == "ready" then self:send({ t = "zx", s = i.s, to = i.from }) end
  local o = type(msg.o) == "table" and int(msg.o[1]) and int(msg.o[2]) and msg.o or nil
  self:_step_fresh(s)
  self.ls_in = { s = s, p = p, g = g, m = m, lt = int(msg.lt) or 0, f = int(msg.f) or 0, ask = msg.a == true, go = both,
    x = int(msg.x), y = int(msg.y), d = int(msg.d), o = o, from = from, tv = msg.tv, nd = nd }
end

--- Is the scene of request o one to play alone while the partner waits for this player's choice? A trigger tile or a talk whose
--- script writes the shared story now or battles a trainer. A scene the map starts rests after a refusal and lets the player walk.
---@param o table the request refused (ls_out)
---@return boolean
function Coop:_ls_in_the_way(o)
  if o.lt == 0 and not self:_coord_script(o.p) then return false end
  return follow.story_write(self.env.mem, o.p, self:_var_reader(), self:_flag_reader(), nil, true)
end

--- Handles the replies of a lock-step scene: "zr" (ready), "zg" (go), "zx" (let go), "zn" (refused) and "zu" (a per-player step is done).
---@param t string message type
---@param msg table
---@param from integer? sending seat
function Coop:_on_ls(t, msg, from)
  local s, o, i = int(msg.s), self.ls_out, self.ls_in
  local g8 = o and o.g8 -- a trio: the go waits for both others' "zr"
  local mine = not self.trio or (i and i.from == from) -- a trio: the asker of the request this game holds
  if t == "zr" and o and o.s == s and o.state == "wait" then
    if not g8 or self:_trio_ls_ready(o, from) then o.state = "go" end
  elseif t == "zg" and i and i.s == s and i.state == "ready" and mine then
    i.state = "go"
    i.n = type(msg.n) == "table" and msg.n or nil -- the asker's self-moving objects: the scene's actors start there (NPC sync)
  elseif t == "zx" and i and i.s == s and mine then
    self.ls_in = nil
  elseif t == "zx" and g8 and o.s == s and g8.need[from] then -- a trio: a follower that was ready let go
    if g8.got[from] then g8.got[from], g8.left = nil, g8.left + 1 end
  elseif t == "zn" and o and o.s == s and (not g8 or g8.need[from]) then
    self.ls_out = nil
    self:_frame_refused(o)
    -- a trigger tile guards the way on (Oak's lab: nobody leaves without a starter): refused, the player goes back the way they
    -- came, as the game's own script does. The other refusals move nobody: the partner's Later is only an answer.
    -- But a scene that moves the story on may stand on the way to the very choice the partner waits for (Mt. Moon's trainer before
    -- the fossils): sent back, both would wait for ever. This player plays it alone; what it writes reaches the partner as usual.
    -- And a giver who had no room for this player's thing gives it to them alone, the partner has theirs (marks.keeps).
    if msg.why == PARKED and self:_ls_in_the_way(o) or msg.why == DONE and self:_ls_own_gift(o.p) and not self:_story_done(o.p) then
      self.ls_again = { cmd = mailbox.CMD.SCENE, go = o.p, ls = o, side = "alone" }
      if g8 then self:send({ t = "zx", s = o.s }) end
      return
    end
    if (msg.why == PARKED or msg.why == LEFT) and o.d and self:_coord_script(o.p) then
      self.back = { dir = o.d, x = o.x, y = o.y, g = o.g, m = o.m, ls = true, at = self.frame }
    end
    if msg.why == DONE then self.late_now = true end -- what its giver still owes here is tried at once (Coop:_gifts_out)
    self:dbg("the partner cannot go on: " .. tostring(msg.why))
    if g8 then self:send({ t = "zx", s = o.s }) end -- the other follower lets go too
    self:notify(say("note.cant_go_on", (self.trio and from) and say("note.player", from + 1) or self:_partner_name()))
  elseif t == "zu" and s then -- the partner finished its per-player step n of shared scene s (the barrier)
    self:_step_number(s, int(msg.e))
    if not msg.c then
      self:_park_heard(s, from)
      self:_field_answer(s)
      local done = self.step_done and self.step_done[s]
      if done and done >= (int(msg.n) or 1) then self:send({ t = "zu", s = s, n = done, c = 1, e = self.step_end[s], to = from }) end
    end
    self.step_peer[s] = math.max(self.step_peer[s] or 0, int(msg.n) or 1)
    if self.trio and from then -- one record per seat
      local got = self.step_seat[from] or {}
      got[s], self.step_seat[from] = math.max(got[s] or 0, int(msg.n) or 1), got
    end
  end
end

--- Every frame, also outside the field: with no partner to go on with, the requests end. A player in a menu or a battle when the
--- partner left would otherwise keep one until the partner is back, then walk to it and hold still for a "go" nobody sends.
function Coop:_ls_gone()
  if self:_lockstep() then return end
  if (self.ls_out or self.ls_in) and not self.free then self:notify(say("note.story_free")) end
  self.ls_out, self.ls_in = nil, nil
  -- a start refused on the last frame and not tried yet goes too: nothing starts "with" a partner who is not there
  if self.ls_again then self.ls_again, self.ls_pend = nil, nil end
end

--- May the partner's request start script p here? Only what the partner's stub can have stopped on this map: a script the map starts, or a
--- story character of the map next door.
--- A map that cannot be read leaves the one-time story scripts.
---@param pos table this player's position
---@param p integer script address
---@return boolean
function Coop:_ls_known(pos, p)
  local mem = self.env.mem
  local here = follow.starts_here(mem, follow.header(mem, pos.group, pos.map), p)
  if here == nil then return STORY[p] ~= nil end
  return here or self:_next_door(pos.group, pos.map, p) ~= nil
end

--- The partner's puzzle pieces as kept aside, per seat in a trio (lib/coop/puzzle.lua)
function Coop:_their_pieces(seat)
  self.pieces = self.pieces or {}
  local k = self.trio and seat or 0
  self.pieces[k] = self.pieces[k] or { f = {}, v = {} }
  return self.pieces[k]
end

--- That partner is gone, or its game is: what it holds now is not known until it tells its story again
function Coop:_pieces_drop(seat)
  if self.pieces then self.pieces[self.trio and seat or 0] = nil end
end

--- A request belongs to the map it was made on. A warp already under way can load the next map under it (a script that ends right
--- after its `warp`); kept, the asker held still for an answer nobody could give, and a follower that was ready ran the old map's
--- scene on the new one, whose page waited for the asker's press while the asker waited for the new map's own scene.
---@param pos table this player's position
function Coop:_ls_map_left(pos)
  local function left(r) return r and (r.g ~= pos.group or r.m ~= pos.map) end
  local o, i, again = self.ls_out, self.ls_in, self.ls_again
  if left(o) then
    self.ls_out = nil
    self.env.log(string.format("story lock-step: 0x%08X dropped, its map was left", o.p))
    self:send({ t = "zx", s = o.s })
  end
  -- the asker's side: a request not answered yet waits for this player to come to its map, but not once its asker has left it. An
  -- older build keeps it there and holds still for good; refused, it lets go and asks for the new map's own scene.
  local r, dead = self.remote, i and i.state and left(i)
  if i and self.trio then r = self.peers[i.from or 0] and self.peers[i.from or 0].remote end
  if i and r then
    local there = r.group == i.g and r.map == i.m
    i.seen = i.seen or there -- its position may come after its request
    dead = dead or i.seen and not there and not i.state
  end
  -- ...nor once this player walked off that map with a trigger tile's request unanswered: the asker stood still on the tile until they
  -- came back. Refused, it steps back off it, as it does when this player was on another map from the start.
  if i and not i.state and i.lt == 0 and (not i.ask or i.go) then
    if not left(i) then i.tile = i.tile or self:_coord_script(i.p) else dead = dead or i.tile end
  end
  if dead then
    self.ls_in = nil
    self.env.log(string.format("story lock-step: the partner's 0x%08X dropped, its map was left", i.p))
    self:send({ t = "zn", s = i.s, why = LEFT, to = i.from })
    -- it may have started already: its pages wait for nobody. No `to`: in a trio the third seat may be running it too
    if i.state then self:send({ t = "te" }) end
  end
  if again and left(again.ls) then -- a start not taken yet: the partner's copy may be running by now
    self.ls_again, self.ls_pend = nil, nil
    self:send({ t = "te" })
  end
end

--- Every frame in the overworld: the requests' state and the controls they hold. Returns the command that starts the scene, or
--- nil.
---@param pos table this player's position
---@return table? a mailbox command
function Coop:_ls_start(pos)
  self:_ls_gone()
  self:_ls_map_left(pos)
  if self.ls_solo and self.env.mem.read8(A.sGlobalScriptContextStatus) == 2 then self.ls_solo = nil end -- that scene is over
  local o, i = self.ls_out, self.ls_in
  local gone = o and o.g8 and self:_trio_ls_gone(o) -- a trio: a seat it waits on left; the request ends
  if gone then
    self.ls_out, o = nil, nil
    self:send({ t = "zx", s = self.ls_n })
    self:notify(say("note.cant_go_on", say("note.player", gone + 1)))
  end
  if o and o.state == "wait" and self.cancel_ls then -- the B button: this player gives up waiting
    self:_frame_refused(o)
    self.ls_out, o = nil, nil
    self:send({ t = "zx", s = self.ls_n })
    self:notify(say("note.stopped_waiting"))
  end
  self.cancel_ls = false
  -- the request came before this game's script parked (`_on_ls_request` refuses the ones that come after): refused now
  if i and not i.state and self:_field_parked() then
    self.ls_in = nil
    self:send({ t = "zn", s = i.s, why = PARKED, to = i.from })
    i = nil
  end
  local c
  if self.ls_again then -- the start the game refused for an instant (busy): again
    c, self.ls_again = self.ls_again, nil
  elseif o and o.state == "go" and o.walks > 0 and (pos.x ~= o.x or pos.y ~= o.y or pos.dir ~= o.d) then
    if self.env.mem.read8(A.sGlobalScriptContextStatus) == 2 then -- back to the tile where the scene came due first
      c, o.walks, o.walked = self:_ls_move(pos, { x = o.x, y = o.y, d = o.d, own = true }), o.walks - 1, true
    end
  elseif o and o.state == "go" and o.walked and self.env.mem.read8(A.sGlobalScriptContextStatus) ~= 2 then
    c = nil -- that walk's last frames
  elseif o and o.state == "go" then -- the partner holds still, ready: start here and tell it to go
    self.ls_out = nil
    self:_snap_take(o.p, o.s, o.lt)
    self:send({ t = "zg", s = o.s, n = self.npcs:snapshot(self.env.mem, pos) })
    c = { cmd = mailbox.CMD.SCENE, go = o.p, ls = o, side = "lead" }
  elseif i and i.state == "go" and not self:_ls_placed(pos, i) then
    c = nil -- the scene's actors are still being put where the asker's stand (held still meanwhile)
  elseif i and i.state == "go" then
    self.ls_in = nil
    if not (self.snap and self.snap.key == i.p .. ":" .. i.s) then self:_snap_take(i.p, i.s, i.lt) end
    self:_temps_put(i.tv) -- after the state kept for a rollback: going back gives this game its own again
    local id = i.lt ~= 0 and self.save:objects_with(i.lt)[1]
    if id then -- a talk: what the field sets when the player talks to that object (lock and faceplayer use it)
      local m = self.env.mem
      m.write8(SELECTED_OBJECT, id)
      m.write16(LAST_TALKED, i.lt)
      m.write16(FACING, i.f)
    elseif i.nd then self:_select_next_door(i.nd, i.d) end
    c = { cmd = mailbox.CMD.SCENE, go = i.p, ls = i, side = "follow" }
    self.ls_pend = self.frame -- the lead's scene writes wait until this copy runs (`_scene_holds`)
  elseif i and not i.state and self:_ls_own_gift(i.p) and self:_story_done(i.p) then -- wherever this player is
    self.ls_in = nil
    self:send({ t = "zn", s = i.s, why = DONE, to = i.from })
  elseif i and not i.state and (not i.ask or i.go) and pos.group == i.g and pos.map == i.m
      and not self.follow_in and self:_free_for_pair(false, true) then
    if self:_story_done(i.p) then
      self.ls_in = nil
      self:send({ t = "zn", s = i.s, why = DONE, to = i.from })
    elseif not self:_ls_known(pos, i.p) then
      self.ls_in = nil
      self.env.log(string.format("story lock-step: 0x%08X is no story script of this map, refused", i.p))
      self:send({ t = "zn", s = i.s, why = "not of this map", to = i.from })
    else
      self:_snap_take(i.p, i.s, i.lt) -- before the walk: going back puts this player on their own tile again
      local mv, n, fade = self:_ls_move(pos, i)
      if mv then
        i.state, c = "moving", mv
        self.env.log(string.format("story lock-step: to the partner's tile first (%d steps%s)", n, fade and ", faded" or ""))
      else
        self:_ls_ready(i)
      end
    end
  elseif i and i.state == "moving" and i.moved and self.env.mem.read8(A.sGlobalScriptContextStatus) == 2 then
    local mv
    if i.warped then -- the reload left this player facing its own way: turned as the partner next
      i.warped, i.moved = nil, nil
      mv = self:_ls_move(pos, i)
    end
    if mv then c = mv else self:_ls_ready(i) end -- on the partner's tile, facing their way
  end
  self:_hold_controls(c ~= nil)
  return c
end

-- NPC sync: before a shared scene starts in the follower's game, its copies of the scene's actors go
-- where the asker's stand: the talked NPC (zq's `o`) and the map's self-moving objects (zg's `n`). True once placed (or after
-- npcs.PLACE_WAIT frames: the scene starts anyway).
function Coop:_ls_placed(pos, i)
  local list, seen = {}, false
  if type(i.n) == "table" then
    for _, e in ipairs(i.n) do
      list[#list + 1] = e
      seen = seen or (type(e) == "table" and e[1] == i.lt)
    end
  end
  -- the talked NPC's tile when the asker asked, only when the start's own list (newer) does not say where it stands
  if i.o and i.lt ~= 0 and not seen then list[#list + 1] = { i.lt, i.o[1], i.o[2], i.o[3] } end
  if #list == 0 then return true end
  if not i.place_at then -- first the ring's stale entries go (a step held back would keep a placement waiting behind it)
    i.place_at = self.frame
    self.box:set_u8("NPC_FLUSH", 1)
    return false
  end
  if self.frame - i.place_at >= npcs.PLACE_WAIT then return true end
  return self.npcs:place_all(self.box, self.env.mem, pos, list)
end

function Coop:_ls_ready(i)
  i.state = "ready"
  self:send({ t = "zr", s = i.s, to = i.from })
  self.env.log(string.format("story lock-step: ready for the partner's 0x%08X", i.p))
end

-- Before a shared scene starts, this player goes to the asker's tile and facing (zq x, y, d): the scene's actors come to "the
-- player", so both games must have it in the same place. A walk when one is found within PATH_MAX; otherwise a fade to black,
-- a straight walk (a scripted move ignores collisions) and a fade back, within PATH_MAX steps. Returns the CMD_SCENE that runs
-- it (FOLLOW: applymovement OBJ_EVENT_ID_PLAYER, moves; waitmovement 0; end), its steps and whether it fades; nil when this
-- player is already there (or too far). i.own: back to a tile of this player's own (Coop:_frame_stopped), nobody's pieces to take.
function Coop:_ls_move(pos, i)
  if not (i.x and i.y and FACE[i.d]) then return nil end
  local mem = self.env.mem
  local base = mailbox.ADDR + mailbox.OFF.FOLLOW
  local function command(bytes)
    for k = 1, #bytes do mem.write8(base + k - 1, bytes:byte(k)) end
    return { cmd = mailbox.CMD.SCENE, go = base, move = i }
  end
  local dx, dy = i.x - pos.x, i.y - pos.y
  -- each one by itself too: two absurd distances from the network add up past the largest integer
  local far = math.abs(dx) > M.PATH_MAX or math.abs(dy) > M.PATH_MAX or math.abs(dx) + math.abs(dy) > M.PATH_MAX
  -- Pieces that differ: a walk or a fade would leave this player behind barriers the partner does not have. The partner's are
  -- taken and the map is loaded again on their tile (the script waits, so it ends with the load: then the turn).
  local key = pos.group .. "." .. pos.map
  local pieces = i.own and "" or puzzle.take(self:_their_pieces(i.from), key, self:_flag_reader(), self:_var_reader())
  if pieces and pieces ~= "" then
    if far or i.x < 0 or i.y < 0 then return nil end
    i.warped = true
    local warp = follow.warp_script({ g = pos.group, m = pos.map, w = 0xFF, x = i.x, y = i.y })
    return command(pieces .. warp:sub(1, -2) .. string.char(0x27, 0x02)), 0, true -- waitstate; end
  end
  if pos.x == i.x and pos.y == i.y and pos.dir == i.d then return nil end
  local blocked = {}
  for _, o in ipairs(self:_objects()) do blocked[o.x .. "," .. o.y] = true end
  local dirs = follow.path(mem, pos.x, pos.y, i.x, i.y, blocked, M.PATH_MAX)
  local fade = dirs == nil
  if fade then
    -- theirs not known: no walk through whatever stands between, this player stays
    if far or not pieces then return nil end
    dirs = {}
    for _ = 1, math.abs(dx) do dirs[#dirs + 1] = dx > 0 and 4 or 3 end
    for _ = 1, math.abs(dy) do dirs[#dirs + 1] = dy > 0 and 1 or 2 end
  end
  local pre = fade and string.char(0x97, 1) or "" -- fadescreen FADE_TO_BLACK
  local post = (fade and string.char(0x97, 0) or "") .. string.char(0x02) -- fadescreen FADE_FROM_BLACK; end
  local moves = {}
  for _, dir in ipairs(dirs) do moves[#moves + 1] = partner.WALK[dir] end
  moves[#moves + 1] = FACE[i.d]
  moves[#moves + 1] = 0xFE
  local bytes = pre .. string.pack("<BI2I4BI2", 0x4F, 0xFF, base + #pre + 10 + #post, 0x51, 0) .. post
    .. string.char(table.unpack(moves))
  return command(bytes), #dirs, fade
end

-- ---- going back when the partner drops in a shared scene ---------------------------------------------------------------
-- Each game keeps an in-memory state from just before a lock-step scene (the asker at its start, the partner before it walks to
-- the asker's tile). If the partner is lost while it is kept (past SCENE_GRACE frames: two reconnections; at once when they
-- left on purpose), the screen fades out, the state is loaded (the scene's dialogue, vars and flags, and each player's own tile
-- and facing are as they were) and the game says so in its own text box. The moment is then gated as usual (the save pause
-- until the partner is back, or the story waiting for them) and replays together through the normal lock-step start.
-- Not a new life: the partner's game must not take it as a return to the last joint save; the life, the joint save number and
-- the deliveries stay (the deliveries applied after the state are asked again from the server with the state's last one, `q`).
-- The partner, once back, is told ("zb"): a game that still keeps the same scene's state (it did not see the loss) goes back too.
-- A kept state holds fast-forward at x1 (going back undoes what was played since), so it is let go of as soon as nobody can go back:
-- a game whose copy ran to its end with the partner there never does on its own again, and says so ("zo"); once this game's copy is
-- over too and every player who ran the scene beside it has said it, the state goes. Without that word (an older build, a link
-- down) it is kept SCENE_KEEP frames.
-- Its answer is its story again (a "state" that carries the same `zb`), told after going back if it does. Until then its story
-- waits here (Coop:_rb_waits): what it tells at the join is still the story after the scene, and taken in, that would stay in this
-- game alone once the partner has gone back.
-- frames without the partner before a shared scene they were in goes back: 16 s, so that the second try to come back (up to 5 + 10 s
-- after the loss, Coop:_retry_delay) still finds the scene
M.SCENE_GRACE = 960
M.SCENE_KEEP = 1800 -- frames the state is kept after the scene ended here without everybody's "zo" (a "zb" may still come)
M.ROLLBACK_FADE = 16
M.CUT_LATE = 60      -- frames after a scene's end in which the cut of its battle may still be told (its script ends a moment before)
M.RB_ANSWER = 300 -- frames the partner's story waits for its answer to "zb" (an older game goes back within them but never says it)
local REG_BLDCNT, REG_BLDY = 0x04000050, 0x04000054

-- An in-memory state (flags 0, as the checkpoints): the env's own, else mGBA's
function Coop:_state_mem(st)
  local env = self.env
  if st == nil then
    if env.state_mem_save then return env.state_mem_save() end
    return emu and emu:saveStateBuffer(0) or nil
  end
  if env.state_mem_load then return env.state_mem_load(st) == true end
  return emu ~= nil and emu:loadStateBuffer(st, 0) == true
end

--- lt: the person the scene was asked by a talk to (0: a trigger tile, a script of the map)
---@param p integer script address
---@param s integer the request's number
---@param lt integer?
function Coop:_snap_take(p, s, lt)
  local st = self:_state_mem()
  if type(st) ~= "string" or #st == 0 then return end
  -- over: who said "zo"; seats: a trio's others who were there while the scene ran
  self.snap = { st = st, p = p, s = s, key = p .. ":" .. s, over = {}, seats = {} }
  if lt and lt ~= 0 then self.snap.still = self:_scene_look() end
end

--- What a scene may have changed before its battle, as one string: the flags and vars (not the temporary ones, which the follower takes
--- from the asker) and the tiles of the map's people but those who walk by themselves.
---@return string
function Coop:_scene_look()
  local out = { (self.save:flags_raw() or ""):sub(M.TEMP_FLAGS // 8 + 2), (self.save:vars_raw() or ""):sub(M.TEMP_VARS * 2 + 1) }
  local types = npcs.templates(self.env.mem, function() return false end, function() return false end)
  local who = {}
  for _, o in ipairs(self:_objects()) do
    local t = types[o.local_id]
    if not (t and t.synced) then who[#who + 1] = string.format("%d@%d,%d", o.local_id, o.x, o.y) end
  end
  table.sort(who)
  out[3] = table.concat(who, " ")
  return table.concat(out)
end

--- The trainer battle of the shared scene that runs will not be fought to its end (the partner is gone, or cancelled it), so the scene's
--- script ends there: its people stay where it had taken them, its var is not set and the players stand on its trigger tile, where nothing
--- starts it again. Both games go back to before it (Coop:_snap_tick), once the battle is out of the way. A person talked to whose
--- script has changed nothing yet (a Gym Leader) is simply there to be talked to again: nothing is taken back.
function Coop:_scene_cut()
  local sn = self.snap
  if not (sn and sn.started) or sn.cut then return end
  if sn.ended and self.frame - sn.ended > M.CUT_LATE then return end -- not of that scene: it is long over
  if sn.still and sn.still == self:_scene_look() then return end
  sn.cut = "its battle was cut"
end

--- There is a state to go back to for the scene under way. Without one (a scene of this player's story only, or one the partner came
--- back to) a scene whose battle is cut goes on: the player fights it alone.
---@return boolean
function Coop:_scene_kept() return self.snap ~= nil and self.snap.started == true and not self.snap.ended end

--- The battle ended by itself before the cut arrived: the scene's script goes on with its result.
function Coop:_scene_goes_on()
  if self.snap then self.snap.cut = nil end
end

--- True once every player whose copy of the kept state's scene ran beside this one said theirs is over ("zo")
---@param sn table the kept state
---@return boolean
function Coop:_snap_done(sn)
  if not self.trio then return sn.over.p == true end
  for seat in pairs(sn.seats) do
    if not sn.over[seat] then return false end
  end
  return next(sn.seats) ~= nil
end

--- The partner's story (a trio: seat from's) came while this game waits for the answer to its "zb": the writes held before it are in
--- it, or were undone with the scene.
---@param msg table the "state" message
---@param from integer? the seat in a trio
function Coop:_rb_heard(msg, from)
  if not self.rb_told then return end
  local keep = {}
  for _, e in ipairs(self.ql_held) do if e.from ~= from then keep[#keep + 1] = e end end
  self.ql_held = keep
  local echo = msg.zb
  if self.rb_wire then echo = msg.rzb end -- two languages: asked by the reference's name, answered by it
  if self.rb_sent and echo == (self.rb_wire or self.rb_told) then self.rb_ans[from or "p"] = true end
end

--- True while the partner's story waits: this game went back to before a shared scene and does not know yet whether the partner does
--- too. The wait ends here, so the story is taken in on that same frame and the writes held after it on the next one.
---@return boolean
function Coop:_rb_waits()
  if not self.rb_told then return false end
  if not self.rb_sent then return true end
  local all = self.frame - self.rb_sent > M.RB_ANSWER
  if not all then
    all = true
    for _, s in ipairs(self.trio and self:_trio_present() or { "p" }) do all = all and self.rb_ans[s] == true end
  end
  if all then self.rb_told, self.rb_sent = nil, nil end
  return not all
end

--- Every frame: the kept state's fate. Returns true on the frame the state was loaded.
---@return boolean
function Coop:_snap_tick()
  if self.rbf then return self:_rb_frame() end
  if self.rb_told and not self:_partner_ok() then
    self.rb_sent = nil -- the link was cut again before the answer: told again
  elseif self.rb_told and not self.rb_sent and self.synced then
    self.rb_wire = nil
    if self.two_languages then
      local p, n = self.rb_told:match("^(%d+):(%d+)$")
      self.rb_wire = self:_lang_key(math.tointeger(tonumber(p)), n)
    end
    if self.two_languages and not self.rb_wire then
      self.rb_told = nil -- no name the partner could read: nothing to tell, nothing to wait for
    else
      self:send({ t = "zb", k = not self.rb_wire and self.rb_told or nil, rk = self.rb_wire })
      self.rb_sent, self.rb_ans = self.frame, {}
    end
  end
  local sn = self.snap
  if not sn then return false end
  if sn.back or sn.cut then -- as soon as no battle is in the way; until then the partner is not told that the scene is over ("zo")
    self:_rollback(sn.back or sn.cut)
    return false
  end
  local sc = self.scene
  if sc and sc.sid == sn.s and sc.p == sn.p then
    sn.started = true
    if self.trio then
      for _, seat in ipairs(self:_trio_present()) do sn.seats[seat] = true end
    end
  elseif sn.started and not sn.ended then sn.ended = self.frame end
  if sn.ended and self.frame - sn.ended > M.SCENE_KEEP then self.snap = nil; return false end
  if sn.started and sc and self:_step_holds() and self.seen then -- at the ending's door: kept however long a partner is away...
    sn.lost = nil
    if sc.gone then self:_rollback("the partner's game was left") end -- ...unless its game was reset or loaded again
    return false
  end
  if not self:_partner_ok() then
    sn.lost = sn.lost or self.frame
    sn.told = nil -- the word may have gone with the link: said again
    if not sn.started then
      self.snap = nil -- nothing ran yet: nothing to take back
    elseif not (sn.ended and sn.ended < sn.lost) and (self.frame - sn.lost >= M.SCENE_GRACE or not self.seen) then
      self:_rollback("the partner is gone") -- (a scene over before the partner was lost stays done: kept only for a "zb")
    end
    return false
  end
  sn.lost = nil
  if sn.ended then
    sn.told = sn.told or self:send({ t = "zo", k = sn.key })
    if sn.told and self:_snap_done(sn) then self.snap = nil; return false end
  end
  local p, again = self.pending, self.ls_again
  local asked = (self.ls_in and self.ls_in.s == sn.s) or (p and p.ls and p.ls.s == sn.s) or (p and p.move)
    or (again and again.ls and again.ls.s == sn.s)
  if not sn.started and not asked then self.snap = nil end
  return false
end

--- Goes back to the snapshot taken before the shared scene, because the partner dropped mid-scene.
---@param why string reason, for the log
function Coop:_rollback(why)
  local sn = self.snap
  if self.pair:busy() or self.pb_request or self.pb_release then -- not under a battle: Coop:_snap_tick asks again
    if why ~= sn.cut then sn.back = why end
    return
  end
  self.snap = nil
  self.rbf = { n = 0, st = sn.st, key = sn.key }
  self.sync:forget() -- the live writes noted (lib/flagsync.lua) are of the story that is undone
  self.env.log(string.format("shared scene 0x%08X: %s, back to before it", sn.p, why))
end

-- The going back, one frame at a time: the screen darkens (ROLLBACK_FADE frames), the state is loaded, and the message script
-- starts (lockall; fadescreen FADE_TO_BLACK; delay; fadescreen FADE_FROM_BLACK; message; waitmessage; waitbuttonpress;
-- releaseall; end). The darkening is kept until the script's own fade has made the screen black.
function Coop:_rb_frame()
  local r, mem, env = self.rbf, self.env.mem, self.env
  r.n = r.n + 1
  mem.write16(REG_BLDCNT, 0xFF) -- every layer darkened (brightness decrease)...
  mem.write16(REG_BLDY, math.min(r.n * 16 // M.ROLLBACK_FADE, 16)) -- ...by this much
  local base = mailbox.ADDR + mailbox.OFF.FOLLOW
  if r.loaded then
    local ptr = mem.read32(CTX + 8)
    if (ptr >= base + 6 and ptr < base + mailbox.FOLLOW_BYTES) or r.n > 300 then -- in the delay: black on its own
      mem.write16(REG_BLDCNT, r.bld)
      mem.write16(REG_BLDY, 0)
      self.rbf = nil
    end
    return false
  end
  if r.n < M.ROLLBACK_FADE then return false end
  local ok, err = loader.patch_rom(env)
  if ok and not self:_state_mem(r.st) then ok, err = false, "the state could not be loaded" end
  if ok then ok, err = loader.install(env) end
  if not ok then
    self.rbf = nil
    mem.write16(REG_BLDY, 0)
    self:dbg("could not go back to before the scene: " .. tostring(err))
    self:notify(say("note.scene_back_fail"))
    return false
  end
  self.install_err, self.was_installed, self.want_stub = nil, true, true
  self:_cp_forget()
  self.gift_q, self.gift_last, self.hi_key = {}, self:_qin(), nil -- deliveries after the state: sent again (hi q)
  self.item_got, self.got_at, self.mark_wait = {}, {}, {}
  self.mon_got, self.won_script = nil, nil
  self.pair.owed, self.won_wait, self.champion_won = {}, nil, nil -- of a battle that is undone (this player's own may have been won)
  self.bag_seen = nil -- the bag of that moment, which may be from before it was looked at (Coop:_bag_tick)
  -- The partner's story writes held during the scene (Coop:_handle "flags") were its copy of the scene: they go back with it.
  -- Applied after the load they left the scene's first writes behind (a bedroom trigger's intro var and hide flags).
  self.flags_held, self.ql_held = {}, {}
  r.loaded, r.n, r.bld = true, 0, mem.read16(REG_BLDCNT)
  mem.write16(REG_BLDCNT, 0xFF)
  mem.write16(REG_BLDY, 16)
  self.rb_told, self.rb_sent = r.key, nil
  local tb = mailbox.ADDR + mailbox.OFF.TR_TEXT
  local text = trade.text(strings.get("rollback.1")) .. "\xFB" .. trade.text(strings.get("rollback.2")) .. "\xFF"
  for k = 1, #text do mem.write8(tb + k - 1, text:byte(k)) end
  local script = string.char(0x69, 0x97, 1) .. string.pack("<BI2", 0x28, 16) .. string.char(0x97, 0)
    .. string.pack("<BI4", 0x67, tb) .. string.char(0x66, 0x6D, 0x6B, 0x02)
  for k = 1, #script do mem.write8(base + k - 1, script:byte(k)) end
  self.rb_msg = { cmd = mailbox.CMD.SCENE, go = base, rb = true }
  self.back, self.rb_off = nil, true -- off the scene's trigger once the message is read (Coop:_rb_step_off)
  self:notify(say("note.scene_back"))
  return true
end

--- The controls this client holds: while asking, while ready for the partner's start, while waiting on the far side of a story
--- warp for the partner. Let go when none of these is left (a start unlocks them too: CMD_SCENE locks them again).
---@param starting boolean true on the frame a scene starts
function Coop:_hold_controls(starting)
  local o, i, w = self.ls_out, self.ls_in, self.wait
  local bp = self.bp -- a free seat on the trainer card holds its controls until the battle begins or the card is cancelled
  local want = not starting and (o ~= nil or (i ~= nil and i.state ~= nil) or (w ~= nil and w.locked)
    or (self.back ~= nil and self.back.ls) or self.rb_off -- refused on a trigger tile, or back on it: held until the step back
    or (bp ~= nil and bp.hold_me and not bp.began) or self:_lend_holds() -- a reserve whose Pokémon are out
    or self:_rc_holds()) -- a choice waits for the reserve (also after a reload)
  local m = self.env.mem
  if want then
    m.write8(A.sLockFieldControls, 1)
    self.holding = true
  elseif self.holding or starting then
    self.holding = false
    m.write8(A.sLockFieldControls, 0)
  end
end

--- The start of a lock-step scene ran (CMD_SCENE's result)
---@param p table the start command that ran
function Coop:_ls_started(p)
  self.scene_seq = self.box:u32("SCENE_SEQ") -- noted by the stub as any start: ours, nothing to send
  if self.box:u8("CMD_RESULT") ~= 0 then
    self.ls_again = p -- busy for an instant: again on the next frame
    return
  end
  self.ls_pend = nil
  if p.side == "alone" then
    self.ls_solo = p.ls.p
    self.env.log(string.format("story lock-step: 0x%08X played alone", p.ls.p))
    return
  end
  self:_invite_clear("start")
  self.cont = nil
  self.scene = { p = p.ls.p, sid = p.ls.s, state = "shared", role = p.side }
  self.held_start = { loaded = self.loaded_at or self.frame, start = self.frame, p = p.ls.p } -- for the bench
  self.env.log(string.format("story lock-step: 0x%08X starts in both games (%s)", p.ls.p, p.side))
end
