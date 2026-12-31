-- SPDX-License-Identifier: GPL-3.0-or-later

-- Deliveries for both players, the starters, the rival and the characters: what is given to each game, the exclusive starter picks
-- and the shared starter of FireRed, and the story and art loads that depend on them.
local syms = require("data.symbols")
local Save = require("lib.save")
local mailbox = require("lib.mailbox")
local loader = require("lib.loader")
local gifts = require("lib.gifts")
local guide = require("lib.guide")
local marks = require("lib.coop.continue_marks")
local policy = require("lib.flagpolicy")
local story = require("lib.story")
local art = require("lib.art")
local screen = require("lib.screen")
local rnd = require("lib.randomizer")
local peers = require("lib.peers")
local reunite = require("lib.reunite")
local flagsync = require("lib.flagsync")
local roamer = require("lib.roamer")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local say, LAST_TALKED, Coop, STARTER_VAR, RIVAL_OWN, starter_name = C.say, C.LAST_TALKED, C.Coop, C.STARTER_VAR, C.RIVAL_OWN, C.starter_name

local LATE_EVERY = 600 -- frames between two tries of an item a full bag had no room for

-- The map this player is on, as one number; nil when no game is loaded
function Coop:_map_key()
  local p = self.save:position()
  return p and p.group << 8 | p.map
end

--- What a script in this game gave or took away (gift_* hooks). In "together" the story happens in both games at once (shared
--- scenes: each game's own script gives its own), so a delivery for both only goes to a partner who was with us when the script began (or is now),
--- when their game did not run the script (it was
--- busy and declined the scene, never answered, or the script is not a shared scene, like a Gym Leader's TM after the pair
--- battle). In "individual" and alone nothing is delivered: each player gets their own in their own game.
function Coop:_gifts_out()
  self:_mon_got_tick()
  self:_won_now()
  if self.story_late[1] and #self.gift_q == 0 and (self.late_now or self.frame % LATE_EVERY == 0) then -- there may be room by now
    self.gift_q, self.story_late = self.story_late, {}
  end
  self.late_now = nil
  local s = self.scene
  local own -- the randomized starters are each player's own pick (built once, when a Pokemon gift shows up)
  for _, e in ipairs(self.box:gift_take()) do
    if e.kind == mailbox.GIFT.ADD then self.got_at[e.id] = self:_map_key() end
    if own == nil and (e.kind == mailbox.GIFT.MON or e.kind == mailbox.GIFT.CUSTOM) then
      own = rnd.starter_gifts(self.tweaks:_rnd_plan(self:_rules()))
      -- the species its own starter sites hold (a hack's region sets, story.site_species): each player's own pick too
      local m = self.env.mem
      for sp in pairs(story.site_species(rnd.starter_addrs(), function(a) return m.read8(a) | m.read8(a + 1) << 8 end)) do own[sp] = true end
      local f = self.fourth -- the third player's fourth starter is their own pick too
      if f and f.species then own[f.species] = true end
    end
    local sb1 = self.save:sb1()
    local g, mp
    if sb1 then g, mp = self.env.mem.read8(sb1 + Save.SB1_LOCATION), self.env.mem.read8(sb1 + Save.SB1_LOCATION + 1) end
    local once = sb1 and gifts.once_at(g, mp)
    local sold = e.kind == mailbox.GIFT.MON and sb1 and guide.sold_again(self.env.mem, g, mp, e.id, e.n)
    local m = gifts.share(e, own, once, sold, self.won_script == "on")
    if sold and not m then self.env.log(string.format("bought, the buyer's alone: type %d, %d", e.kind, e.id)) end
    self:_own_gift(m)
    if m and s then
      self.env.log(string.format("shared scene: the partner's game gives its own (type %d, %d)", m.k, m.i))
    elseif m and not self.free and (self.with_me or self:_partner_ok()
        and (self.real_gate == 0 or gifts.leader_tm(m) and self:_rules().leader_tm_late == true)) then -- the rule: away too
      m.b = self:_n() -- the joint save it comes after
      self:send(m)
      self.gf_at = self.frame -- no checkpoint until it is surely in the partner's game
      self.env.log(string.format("delivery for both: type %d, %d", m.k, m.i))
    elseif m then
      self.env.log(string.format("not delivered (each player gets their own): type %d, %d", m.k, m.i))
    end
  end
  if self.won_script == "on" and not self:_script_on() then self.won_script = "over" end
end

-- What the story owes. A giver's script (a Leader's TM, an HM, a key item) gives the item first and sets its flag, the "mark", only once
-- the text is read, and the two reach the partner apart: the item waits there for the field to be free, the mark is one more story write.
-- One rule keeps them together, whatever is saved, closed or cut in between: a mark that is the partner's never goes in alone. It is taken
-- out of the write (Coop:_owe, on every road into this game's story) and goes in with the item (Coop:_item_in). So a mark in this
-- game or in any save of it means that the item was received, and an item whose mark is clear is still owed: the next merge, the delivery
-- sent again or this game's own giver brings it. Until then the mark is owed too (Coop:_with_owed): this game's story is as far on as the
-- partner's, and is weighed so.

--- What a trainer hands over after a battle both players won is both players': the trainer's flag reaches the partner and the giver
--- leaves, and only the game of the one who talked runs the script. `won_script` changes with every pair battle that ends: "on" while the
--- script of this game that waited for it goes on, "over" once it ended, nil for the one who only helped and after any other result. Read
--- from the battle's result as soon as it is there: the pair engine closes it later, when the player is free, and the script has given by then.
function Coop:_won_now()
  local r = self.pair.r
  if r and r ~= self.won_seen then
    self.won_seen, self.won_script = r, nil
    local o = self.pair.o
    if r.outcome == 1 and not r.duel and not (o and o.wild) and self:_script_on() then self.won_script = "on" end -- 1: B_OUTCOME_WON
  end
end

function Coop:_script_on() return self.env.mem.read8(A.sGlobalScriptContextStatus) ~= 2 end

local BOTH_WAIT = 300 -- frames a partner may be seen free and still be in the same scene (between a battle and the words after it)
local function is_mon(m) return m.k == mailbox.GIFT.MON or m.k == mailbox.GIFT.EGG end
-- the same gift: an Egg's species may be drawn by each game
local function same_mon(a, b) return a.k == b.k and (a.k == mailbox.GIFT.EGG or a.i == b.i) end

--- A script of this game has just given a Pokemon. When both players had the giver's scene at once, each game gives its own and tells
--- the other of it: the partner's waiting here is that same gift, and one still to come from a scene they are in is too (_both_mon).
---@param m table the delivery
function Coop:_own_mon(m)
  for _, g in ipairs(self.gift_q) do if g.msg and same_mon(m, g.msg) then g.msg.had = true return end end
  self.mon_got = { k = m.k, i = m.i, free = nil }
  self.mon_got.free = self:_free_seat() and self.frame or nil
end

--- Whether a partner says they are in nothing now; a version that never says it counts as free.
---@return boolean
function Coop:_free_seat()
  local says = self.bz_says and next(self.bz_says)
  if not says then return true end
  for seat in pairs(self.bz_says) do if self.bz_free and self.bz_free[seat] then return true end end
  return false
end

--- Every frame: how long the partner has been out of the scene they were in when this game was given its Pokemon.
function Coop:_mon_got_tick()
  local g = self.mon_got
  if not g then return end
  if g.free and self.frame - g.free > BOTH_WAIT then self.mon_got = nil
  elseif not self:_free_seat() then g.free = nil
  else g.free = g.free or self.frame end
end

--- Whether a delivery of a Pokemon is the one this game's own script gave a moment ago, in the scene both had at once. Once each.
---@param msg table
---@return boolean
function Coop:_both_mon(msg)
  if not is_mon(msg) or not self.mon_got or not same_mon(self.mon_got, msg) then return false end
  self.mon_got = nil
  return true
end

--- A script of this game has just given an item: its mark may still come from the partner, and finds the item here. With the rule
--- leader_tm_late the delivery of a Leader's TM says whose it is. `tm` true: the Leader's own, whose mark goes in with it; false: the same TM
--- from somewhere else (a randomized item), always given. The badge comes before the TM: without it, or with the mark set, it is no
--- Leader's.
---@param m table? the delivery
function Coop:_own_gift(m)
  if not m or m.w then return end
  if is_mon(m) then return self:_own_mon(m) end
  if m.k ~= mailbox.GIFT.ADD then return end
  local flag, gym = nil, nil
  -- with the rule off too: a partner who has their own from the Leader is not given a second one. An older version reads it as the rule's
  if gifts.leader_tm(m) then flag, gym = reunite.leader_flag(m.i, not self:_other_build()) end
  if flag then m.tm = self.save:flag(K.BADGE1_FLAG + gym - 1) == 1 and self.save:flag(flag) == 0 end
  if m.tm ~= false then self.item_got[m.i] = true end
end

--- A delivery came in: only what the wire may say of it stays.
---@param msg table
function Coop:_gift_in(msg)
  msg.story, msg.mark = nil, nil
  if type(msg.tm) ~= "boolean" or not gifts.leader_tm(msg) then msg.tm = nil end
  if msg.w ~= true then msg.w = nil end
  -- a prize of the battle won together, when this game's own script gives it too (a scene both had): not twice
  msg.had = self:_gift_had(msg) or self:_both_mon(msg) or msg.w and self.won_script ~= nil -- asked now: by the time it is given, the partner's mark is here too and would read as this player's own
  if msg.k ~= mailbox.GIFT.ADD or msg.tm == false then return end
  for flag in pairs(self.mark_wait) do -- the item a mark waits for
    local item = reunite.mark_item(flag)
    if item and (msg.i == item or msg.i == gifts.other_choice(item)) and self.save:flag(flag) == 0 then
      msg.mark, self.mark_wait[flag] = flag, nil
    end
  end
end

--- The mark that goes in with a delivery: the one a story write left waiting for it, or its Leader's. A Leader's TM that says nothing of
--- itself (an older partner) has none, but with the rule on the Leader's tells whether it is here already.
---@param msg table?
---@return integer? flag
---@return boolean? only it only tells whether the item is here
function Coop:_gift_mark(msg)
  if not msg or msg.mark then return msg and msg.mark end
  if msg.tm == false or not gifts.leader_tm(msg) then return nil end
  return (reunite.leader_flag(msg.i, msg.tm)), msg.tm == nil
end

--- Whether this game has what this delivery brings: its mark is set by now (this game's own giver, the merge, the delivery sent before).
---@param msg table?
---@return boolean
function Coop:_gift_here(msg)
  local flag = self:_gift_mark(msg)
  return flag ~= nil and self.save:flag(flag) == 1
end

--- Whether what this delivery brings has no use any more: the story here has handed it over while it waited (the Devon Goods, the Letter,
--- the Meteorite), or is about to say so. Its mark goes in alone.
---@param msg table?
---@return boolean
function Coop:_gift_over(msg)
  local ends = msg and msg.k == mailbox.GIFT.ADD and reunite.item_ends(msg.i) or nil
  return ends ~= nil and self:_over(ends)
end

-- Whether the story here has set this flag, or owes it: what the item was handed over for (Steven's TM) may be waiting in the queue too
function Coop:_over(ends)
  if self.save:flag(ends) == 1 or self.mark_wait[ends] then return true end
  for _, g in ipairs(self.gift_q) do if g.msg and g.msg.mark == ends then return true end end
  return false
end

--- This game's raw flags with the marks it owes, those waiting in the queue and those with no item on its way: what it tells the partner
--- and is weighed by at a join. Without them a player who went on alone meanwhile would count as the one behind, and lose it.
---@param raw string
---@param story boolean? the whole story, for a reunite: in "individual" too
---@return string
function Coop:_with_owed(raw, story)
  local owed = {}
  for flag in pairs(self.mark_wait) do owed[flag] = true end
  for _, g in ipairs(self.gift_q) do if g.msg and g.msg.mark then owed[g.msg.mark] = true end end
  if not next(owed) then return raw end
  local out = (story and marks.with or flagsync.with)(raw, owed)
  if policy.individual and not story then return out end
  local hide = {} -- and their givers, whom each game hides when the item comes: the partner, who has it, has them hidden already
  for _, id in ipairs(marks.gone(function(id) return out:byte(id // 8 + 1) >> id % 8 & 1 end, function() return 0 end)) do hide[id] = true end
  return marks.with(out, hide)
end

--- A delivery was given, or this game turned out to have it: its mark goes in at the same moment, so no save can hold one without the
--- other. Not with a full bag: it is still owed. Not a write to send: the partner has the mark, or its giver is about to set it.
---@param msg table
---@param result integer CMD_RESULT: 0 given, 1 no room, 2 this game had it
function Coop:_item_in(msg, result)
  if msg.k ~= mailbox.GIFT.ADD then return end
  local flag, only = self:_gift_mark(msg)
  if result == 1 then
    if msg.mark then self.mark_wait[msg.mark] = true end
    if msg.mark or msg.w or msg.story and (policy.individual or msg.late) then -- nobody sends it again in this life, so it is asked again here
      msg.late = (msg.late or 0) + 1
      self.story_late[#self.story_late + 1] = { c = gifts.command(msg), msg = msg }
    end
    return
  end
  if not flag or only then
    if msg.tm == nil then self.item_got[msg.i] = true end -- its mark may be still to come: in this life it finds the item here
    return
  end
  self.mark_wait[flag] = nil
  if self.save:flag(flag) == 1 then return end
  if self.sync:apply({ { flag, 1 } }, {}, self:_io()) == 0 then self.save:write_flag(flag, 1) end -- "individual": after a reunite
  self:_take_objects({ { flag, 1 } })
  self:_givers_gone()
end

--- No giver stands here with a thing this game already has (marks.gone). Not a write to send: each game sees to its own.
function Coop:_givers_gone()
  local list = {}
  for _, id in ipairs(marks.gone(function(id) return self.save:flag(id) end, function(i) return self.save:var(i) end)) do list[#list + 1] = { id, 1 } end
  if #list == 0 then return end
  self.sync:apply(list, {}, self:_io())
  for _, c in ipairs(list) do if self.save:flag(c[1]) == 0 then self.save:write_flag(c[1], 1) end end -- "individual"
  self:_take_objects(list, true)
end

--- Whether this player had what a delivery of the partner's brings, and it is not to come again (marks.had). A story's own (an item the merge
--- found missing here) is never that.
---@param msg table?
---@return boolean
function Coop:_gift_had(msg)
  if not msg or msg.story or msg.mark then return false end
  local G = mailbox.GIFT
  local chance = rnd.on(self:_rules(), "rnd_statics") -- a species then says nothing of which gift it is
  return marks.had(msg.k == G.ADD and msg.i or nil, msg.k == G.MON and not chance and msg.i or nil, function(id) return self.save:flag(id) end,
    function(i) return self.save:var(i) end, function(species)
      local ok, natdex = pcall(require("lib.names"), "sSpeciesToNationalPokedexNum")
      return roamer.owned(K, self.env.mem, self.save:dex_block(), ok and natdex or nil, species)
    end)
end

--- Takes out of a story write of the partner's the marks whose item is not here, and sees that each item is on its way: the delivery that
--- waits in the queue brings the mark, or the item is queued with it. A mark goes in alone when its item came before it, when the story
--- has used the item up, and a Leader's with the rule off and no delivery waiting (each player got their own, or missed it).
--- Live, also the marks of what each player collects from the giver (marks.live): a scene both played gave nothing to a full bag, and that
--- player goes back for it, as in a game played alone. A join has taken those out by itself (marks.apart).
---@param fch any flag changes { flag, value }
---@param live boolean? the partner wrote it just now; not a merge
---@return table[] fch without the owed marks
function Coop:_owe(fch, live)
  local out, set = {}, {}
  for _, c in ipairs(type(fch) == "table" and fch or {}) do
    if type(c) == "table" and c[2] == 1 and math.type(c[1]) == "integer" then set[c[1]] = true end
  end
  for _, c in ipairs(type(fch) == "table" and fch or {}) do
    local flag = type(c) == "table" and set[c[1]] and c[2] == 1 and c[1]
    if not (flag and policy.flag(flag) ~= 0 and self.save:flag(flag) == 0 and self:_owed(flag, set, false, live)) then out[#out + 1] = c end
  end
  return out
end

--- With a choice of two (Emerald's bikes) the giver sets the mark before the player chooses: live, it waits for the delivery, which says
--- which one, and no item is queued for it. If none comes, the next join finds the mark clear and brings the first of the two.
---@param flag integer a mark, clear here
---@param set table<integer, boolean> the flags the same write sets
---@param join boolean? a merge or a reunite, not a live write
---@param live boolean? the partner wrote it just now
---@return boolean owed
function Coop:_owed(flag, set, join, live)
  local item, ends, leader = reunite.mark_item(flag)
  local n
  if not item and live then
    local own, thing = marks.live(flag, function(i) return self.save:var(i) end)
    if own then return true end
    if thing then item, ends, n = thing.item, thing.ends, thing.n end
  end
  if not item then return false end
  for _, g in ipairs(self.story_late) do if g.msg.mark == flag then self.late_now = true; return true end end -- there may be room by now
  local other = gifts.other_choice(item)
  self.mark_wait[flag] = nil
  for _, g in ipairs(self.gift_q) do
    local m = g.msg
    if m and m.k == mailbox.GIFT.ADD and (m.i == item or m.i == other) and m.tm ~= false and (m.mark or flag) == flag then
      m.mark = flag
      return true
    end
  end
  if self.item_got[item] or other and self.item_got[other] or ends and (set[ends] or self:_over(ends)) or leader and not reunite.leader_flag(item) then return false end
  if other and not join then self.mark_wait[flag] = true else self:_story_gift(item, flag, n) end
  return true
end

--- Queues an item this game's story assumes and it lacks (lib/reunite.lua), with its mark.
---@param item integer
---@param mark integer?
---@param n integer? how many of a thing one can have many of; none: one, and not with one in the bag
function Coop:_story_gift(item, mark, n)
  local msg = { t = "gf", k = mailbox.GIFT.ADD, i = item, n = n or 1, u = not n or nil, story = true, mark = mark, late = 0 }
  -- a clear mark says this game never got the Leader's TM: one in the bag is from elsewhere. An older partner's delivery left no mark
  if mark and gifts.leader_tm(msg) and not self:_other_build() then msg.u = nil end
  self.gift_q[#self.gift_q + 1] = { c = gifts.command(msg), msg = msg }
end

--- The same for what the join merge found (marks.met): once for each mark, whatever the number of merges, and asked again later when the
--- bag is full, for its giver is gone.
---@param g table { item, mark?, n? }
function Coop:_story_owes(g)
  for _, q in ipairs({ self.gift_q, self.story_late }) do
    for _, e in ipairs(q) do if g.mark and e.msg and e.msg.mark == g.mark then return end end
  end
  self:_story_gift(g.item, g.mark, g.n)
end

--- Another story is about to be taken whole: the marks this game still owed were of the one it leaves, and what the new one owes is
--- queued again. An item with no mark stays: its scene is behind, and no story brings it again.
function Coop:_story_drop()
  local function left(q)
    local keep = {}
    for _, e in ipairs(q) do if e.c == self.pending or not (e.msg and e.msg.story and e.msg.mark) then keep[#keep + 1] = e end end
    return keep
  end
  self.gift_q, self.story_late, self.mark_wait = left(self.gift_q), left(self.story_late), {}
end

--- Writes what the partner's story changes in this one: the only road from the partner's flags to this game's (but for a reunite, which
--- writes the whole story and asks Coop:_story_items first).
---@param fch any flag changes { flag, value }
---@param vch any var changes { index, value }
---@param live boolean? the partner wrote it just now; not a merge
---@return integer n how many were written
function Coop:_story_write(fch, vch, live)
  fch = self:_owe(fch, live)
  local function var(i) return self.save:var(i) end
  local over = live and marks.scenes_over(type(vch) == "table" and vch or {}, var) or {}
  local n = self.sync:apply(fch, vch, self:_io())
  for _, s in ipairs(over) do -- not what this game's own script gave on this map: its var is about to follow
    if var(s.var) >= s.value and self.got_at[s.item] ~= self:_map_key() then self:_story_gift(s.item, nil, s.n) end
  end
  self:_take_objects(fch) -- a gift ball or a "thrower" legendary the partner took, still on this map
  return n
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
