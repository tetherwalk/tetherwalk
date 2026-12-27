-- SPDX-License-Identifier: GPL-3.0-or-later

-- Deliveries for both players, the starters, the rival and the characters: what is given to each game, the exclusive starter picks
-- and the shared starter of FireRed, and the story and art loads that depend on them.
local syms = require("data.symbols")
local Save = require("lib.save")
local mailbox = require("lib.mailbox")
local loader = require("lib.loader")
local gifts = require("lib.gifts")
local policy = require("lib.flagpolicy")
local story = require("lib.story")
local art = require("lib.art")
local screen = require("lib.screen")
local rnd = require("lib.randomizer")
local peers = require("lib.peers")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local say, LAST_TALKED, Coop, STARTER_VAR, RIVAL_OWN, starter_name = C.say, C.LAST_TALKED, C.Coop, C.STARTER_VAR, C.RIVAL_OWN, C.starter_name

--- What a script in this game gave or took away (gift_* hooks). In "together" the story happens in both games at once (shared
--- scenes: each game's own script gives its own), so a delivery for both only goes to a partner who was with us when the script began (or is now),
--- when their game did not run the script (it was
--- busy and declined the scene, never answered, or the script is not a shared scene, like a Gym Leader's TM after the pair
--- battle). In "individual" and alone nothing is delivered: each player gets their own in their own game.
function Coop:_gifts_out()
  local s = self.scene
  local own -- the randomized starters are each player's own pick (built once, when a Pokemon gift shows up)
  for _, e in ipairs(self.box:gift_take()) do
    if own == nil and (e.kind == mailbox.GIFT.MON or e.kind == mailbox.GIFT.CUSTOM) then
      own = rnd.starter_gifts(self.tweaks:_rnd_plan(self:_rules()))
      -- the species its own starter sites hold (a hack's region sets, story.site_species): each player's own pick too
      local m = self.env.mem
      for sp in pairs(story.site_species(rnd.starter_addrs(), function(a) return m.read8(a) | m.read8(a + 1) << 8 end)) do own[sp] = true end
      local f = self.fourth -- the third player's fourth starter is their own pick too
      if f and f.species then own[f.species] = true end
    end
    local sb1 = self.save:sb1()
    local once = sb1 and gifts.once_at(self.env.mem.read8(sb1 + Save.SB1_LOCATION), self.env.mem.read8(sb1 + Save.SB1_LOCATION + 1))
    local m = gifts.share(e, own, once)
    if m and s then
      self.env.log(string.format("shared scene: the partner's game gives its own (type %d, %d)", m.k, m.i))
    elseif m and not self.free and (self.with_me or self:_partner_ok() and self.real_gate == 0) then
      m.b = self:_n() -- the joint save it comes after
      self:send(m)
      self.gf_at = self.frame -- no checkpoint until it is surely in the partner's game
      self.env.log(string.format("delivery for both: type %d, %d", m.k, m.i))
    elseif m then
      self.env.log(string.format("not delivered (each player gets their own): type %d, %d", m.k, m.i))
    end
  end
end

--- The partner set flags: if one is that of a gift Poké Ball (Beldum's) or a unique legendary (only shared with "thrower") still
--- on this player's map, it is removed, so it is not taken twice. Objects on other maps do not appear on load (their flag is already set).
---@param fch table[] flag changes {flag, value} the partner set
---@param own boolean? they are this player's own flags, set here: not synced ones count too
function Coop:_take_objects(fch, own)
  local set, any = {}, false
  for _, c in ipairs(type(fch) == "table" and fch or {}) do
    if type(c) == "table" and c[2] == 1 and math.type(c[1]) == "integer" and (own or policy.flag(c[1]) ~= 0) then
      set[c[1]], any = true, true
    end
  end
  local here = any and self.save:position()
  if not here then return end
  local m = self.env.mem
  local ev = m.read32(A.gMapHeader + 4) -- gMapHeader.events (ROM)
  if ev < 0x08000000 or ev >= 0x0A000000 then return end
  local templates, objects, base = {}, {}, m.read32(ev + 4)
  for i = 0, m.read8(ev) - 1 do -- struct ObjectEventTemplate: 24 bytes; localId +0, flagId +0x14
    local a = base + i * 24
    templates[#templates + 1] = { local_id = m.read8(a), gfx = m.read8(a + 1), flag = m.read16(a + 0x14) }
  end
  for i = 0, 15 do
    local a = self.save:object_addr(i)
    objects[#objects + 1] = { active = m.read8(a) & 1 == 1, local_id = m.read8(a + 8), map = m.read8(a + 9), group = m.read8(a + 10) }
  end
  -- the object a running local script talks to (VAR_LAST_TALKED) is that script's own business
  local busy = m.read8(A.sGlobalScriptContextStatus) ~= 2 and { [m.read16(LAST_TALKED)] = true } or nil
  for _, lid in ipairs(gifts.taken_objects(templates, objects, set, here, busy)) do
    self.gift_q[#self.gift_q + 1] = { c = { cmd = mailbox.CMD.REMOVE_OBJ, obj = lid, x = here.map, y = here.group } }
  end
end

--- A one-time gift from the partner arrived (result 0 party, 1 PC): this player's own flags say so, and its object goes. With
--- no room (any other result) they stay clear and the player can fetch it from the giver.
---@param msg table
---@param result integer CMD_RESULT
function Coop:_once_got(msg, result)
  local done, hide = gifts.once_flags(msg)
  if not done or (result ~= 0 and result ~= 1) then return end
  self.save:write_flag(done, 1)
  if hide then
    self.save:write_flag(hide, 1)
    self:_take_objects({ { hide, 1 } }, true)
  end
end

--- The hidden object of a one-time gift the game would show by now is shown again (gifts.unhide). In the overworld only.
function Coop:_once_unhide()
  if not self.save:position() then return end
  for _, id in ipairs(gifts.unhide(function(id) return self.save:flag(id) end)) do self.save:write_flag(id, 0) end
end

-- ---- starters, rival and characters -------------------------------------------

-- This player's starters: { p = own pick } until settled, then { r = the rival's }; {} with no starter yet.
function Coop:_starters()
  local s = self.save
  if K.PICK_TABLE then -- a hack's own starter screen: { k = the row picked } once VAR_STARTER_MON holds its species
    local v, m = s:var(STARTER_VAR), self.env.mem
    for i = 0, (v and v > 0) and K.PICK_COUNT - 1 or -1 do
      if m.read16(K.PICK_TABLE + i * K.PICK_ROW) == v then return { k = i } end
    end
    return {}
  end
  if s:flag(K.FLAG_SYS_POKEMON_GET) ~= 1 or self.env.mem.read8(A.gPlayerPartyCount) == 0 then return {} end
  local v = s:var(STARTER_VAR)
  if not v or v > 2 then return {} end
  if s:flag(story.SETTLED_FLAG) == 1 then return { r = story.rival_of_var(v) } end
  return { p = v }
end

-- Tells the partner our starters (and the rival's ball) when they changed
function Coop:_sc_send(me, l)
  local key = tostring(me.p) .. "/" .. tostring(me.r) .. "/" .. tostring(me.k) .. "/" .. tostring(l)
  if self:_partner_ok() and key ~= self.sent_sc then
    self.sent_sc = key
    self:send({ t = "sc", p = me.p, r = me.r, k = me.k, l = l })
  end
end

--- Fallback for the host's timing: the host's starter is told the frame it holds it, also while its give's script still runs (the
--- planner above only speaks in the free overworld, and the guest's gate waits for this message)
function Coop:_sc_early()
  if not self.rival or not (self.is_host or (self.trio and self.seat == 1)) then return end -- a trio: seat 2's gate waits for seat 1 too
  local line = self.save:var(K.VAR_COOP_RIVAL - policy.VARS_START) or 0
  self:_sc_send(self:_starters(), line > 0 and story.ball_of_line(line - 1) or nil)
end

--- Every frame in the overworld with the patch: tells the partner our starters, settles the rival's and gives Player 2 Player 1's
--- character. Returns a command for the mailbox or nil. (Birch's bag is a shared scene both open at once: Coop:_pick_tick.)
---@param pos table this player's position
---@return table? a mailbox command, or nil
function Coop:_story(pos)
  local me = self:_starters()
  local partner_ok = self:_partner_ok()
  local line = self.rival and self.save:var(K.VAR_COOP_RIVAL - policy.VARS_START) or 0
  local l = line and line > 0 and story.ball_of_line(line - 1) or nil -- the rival's ball once a line is held
  self:_sc_send(me, l)
  local free = self:_free_for_pair()
  -- a game whose rival counters each player's own starter (a pick group's rival "own": FireRed's lab) never settles it
  local c = free and not RIVAL_OWN and (self.trio and story.trio_settle(me, self:_trio_scs(), self.seat)
    or not self.trio and story.settle(me, self.peer_sc)) -- a trio: the ball seats 0 and 1 left
  if c then
    self.save:write_var(STARTER_VAR, story.var_for(c))
    self.save:write_flag(story.SETTLED_FLAG, 1)
    self:notify(say("note.rival_keeps", starter_name(self.env.mem, c)))
  end
  if self.skin_paint and free and pos.gender and self.env.mem.read8(A.gPlayerAvatar) & 1 == 1 then -- another skin tone, on foot
    self.skin_paint = nil
    return { cmd = mailbox.CMD.SET_GENDER, arg = pos.gender } -- the character it already is: the game loads its palette again
  end
  -- Player 2 is the small version of Player 1's character: the same gender (the rival is then the same in both games)
  -- (a trio: self.remote is the nearest player's, which may be the other guest's)
  local r = self.remote
  if self.trio then
    local p1 = self.peers and self.peers[peers.HOST_SEAT]
    r = p1 and p1.present and p1.remote or nil
  end
  local rr = not self.is_host and self.host_rules or self.pair.rules
  local mixed = rr ~= nil and rr.siblings == "mixed" and screen.mixed_ok() -- Player 2 keeps their own gender
  local sg = r and screen.sibling_gender(r.gender, mixed)
  if not self.is_host and partner_ok and sg and sg ~= pos.gender and free
      and self.env.mem.read8(A.gPlayerAvatar) & 1 == 1 then
    self.env.log("Player 2 takes Player 1's character (gender " .. r.gender .. ")")
    return { cmd = mailbox.CMD.SET_GENDER, arg = sg }
  end
  return nil
end

--- The small characters' art for this player's role (lib/art.lua).
function Coop:_art()
  if not self.in_room or not loader.installed(self.env) then return end
  local ok, err = art.apply(self.env, self.is_host and "host" or "guest")
  if not ok then self:dbg("art not loaded: " .. tostring(err)); self:notify(say("note.art_fail")) end
end
