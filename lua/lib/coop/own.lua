-- SPDX-License-Identifier: GPL-3.0-or-later

-- The client's own copy of the rules and a game's own state: the individual-story mode and the reunite, the randomizer ticks,
-- and the host's own-randomizer, trainer id, mode and hack configuration written into a guest's game.
local syms = require("data.symbols")
local flagsync = require("lib.flagsync")
local strings = require("lib.strings")
local rules = require("lib.rules")
local policy = require("lib.flagpolicy")
local reunite = require("lib.reunite")
local rnd = require("lib.randomizer")
local peers = require("lib.peers")
local build = require("lib.build")
local solo = require("lib.solo")
local marks = require("lib.coop.continue_marks")
local gamerules = require("lib.gamerules")
local sibtext = require("lib.sibtext")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local say, M, Coop = C.say, C.M, C.Coop

-- ---- story mode "individual" and the reunite ---------------------------------------------------

--- Whether the stories are compared and copied as versions up to 0.1.0-alpha.4 do (lib/reunite.lua): somebody the story is shared with
--- runs another build, which each side reads in the other's "hi" (b), so both decide the same. Asked with the partner away too: the
--- digest it told is kept over a dropped connection, and so is peer_b.
---@return boolean
function Coop:_reunite_old()
  if self.trio then return self:_other_build() end -- one digest goes to the whole room
  return self.peer_bbad ~= nil or (self.peer_b ~= nil and self.peer_b ~= (self.build_key or build.key()))
end

--- The two stories differ (individual mode, the partner's digest known): a reunite is on offer and "together" waits for it
---@return boolean
function Coop:stories_differ()
  if self.trio then return not self:_ql_replaying() and self:_trio_stories_differ() end -- not during the recap
  if not (policy.individual and self.peer_rd) or self:_ql_replaying() then return false end
  local f, v = self.save:flags_raw(), self.save:vars_raw()
  return f ~= nil and v ~= nil and reunite.digest(f, v, self:_reunite_old()) ~= self.peer_rd.h
end

--- A game with no Pokémon would take "the starter was given" with another story and never get one, and one with no Pokédex the scene that
--- gives it (as Coop:_continue_plan).
---@param flags string? this game's raw flags
---@return boolean
function Coop:_story_early(flags)
  local t = marks.of()
  return self.env.mem.read8(A.gPlayerPartyCount) == 0 or t ~= nil and t.dex ~= nil and flags ~= nil and marks.bit(flags, t.dex) == 0
end

--- What the reunite menu shows: { me = this player's number (host 1, guest 2), p = { [1], [2] } progress }, or nil when there is
--- nothing to reunite (any: also with equal stories, for the partner's side of a reunite already asked) or this game is too early for it
---@param any? boolean also with equal stories
---@return table?
function Coop:_reunite_view(any)
  if self:_story_early(self.save:flags_raw()) then return nil end
  if self.trio then return not self:_ql_replaying() and self:_trio_reunite_view(any) or nil end -- not during the recap
  if not (policy.individual and self.peer_rd and self:_partner_ok()) or self:_ql_replaying() then return nil end
  local f, v = self.save:flags_raw(), self.save:vars_raw()
  if not (f and v) or (not any and reunite.digest(f, v, self:_reunite_old()) == self.peer_rd.h) then return nil end
  local me = self.is_host and 1 or 2
  return { me = me, p = { [me] = reunite.progress(f), [3 - me] = self.peer_rd.p } }
end

--- Both chose the partner's story: theirs (hex, as in "state") replaces this game's story, and the items it assumes are given. What each
--- player collects for themselves stays as it is here (marks.adopt), and no mark of an item goes in before it.
---@param fh string hex of the partner's flags
---@param vh string hex of the partner's vars
function Coop:_reunite_apply(fh, vh)
  local theirs = { flags = flagsync.unhex(fh), vars = flagsync.unhex(vh) }
  local f, v = self.save:flags_raw(), self.save:vars_raw()
  if not (f and v and theirs.flags and theirs.vars and #theirs.flags == flagsync.FLAG_BYTES
      and #theirs.vars == flagsync.VAR_BYTES) then
    return false
  end
  if self:_story_early(f) then return false end
  self:_story_drop()
  local mine, older = { flags = f, vars = v }, self:_reunite_old()
  local story, gives = marks.adopt(mine, theirs, older)
  local fch, vch = reunite.copy(mine, story, older)
  local items = self:_story_items(f, theirs.flags, fch) + #gives
  for _, g in ipairs(gives) do self:_story_gift(g.item, g.mark, g.n) end
  for _, c in ipairs(fch) do self.save:write_flag(c[1], c[2]) end
  for _, c in ipairs(vch) do self.save:write_var(c[1], c[2]) end
  local t = marks.of()
  if t then -- the Pokédex and the National one: their scenes are behind that story and their marks are no story flags
    if t.dex and marks.bit(theirs.flags, t.dex) == 1 then self.save:write_flag(t.dex, 1) end
    if t.national ~= false and marks.national(f, theirs.flags, gamerules.FLAG_NATIONAL) then gamerules.national(self.env.mem, self.save, true) end
  end
  self.env.log(string.format("reunite: this game continues the partner's story (%d flags, %d vars, %d items)", #fch, #vch, items))
  return true
end

-- ---- a story that went its own way -------------------------------------------------------------
-- "Together" is never switched on over two stories that came apart, however the partner was away when the switch was made (left,
-- cut, the app closed): joining must not merge them. Both saves carry the mark of having played apart (lib/solo.lua mode 2; "hi" sp).
-- The host's is the memory: while it is there and a partner says the same, the rules in force stay "individual" ("ru" hold) until the
-- host has compared the stories. Its mark goes when "together" takes effect, so nothing said late holds it again, and one player that
-- goes back to an old save with the mark is asked nothing.

--- What a partner's "hi" says of its save: true, it played its own story; false, it did not (or its build does not say); nil, not known
--- yet (no hello, or its game is not loaded)
---@param hi table?
---@return boolean?
local function says(hi)
  if not hi then return nil end
  if hi.sp == nil then return false end
  if hi.g ~= true then return nil end
  return hi.sp == true
end

-- Three players: only the host weighs the stories, and its word reaches the other guest late (it is in a battle, its line is slower than
-- the newcomer's, or it is away). So a guest puts no story that played apart together with another on its own word, neither its own nor
-- another guest's: it waits until the host has named that seat and the life of its game ("ru" cl). A host whose "hi" has no `sp` (an
-- older build) names nobody, and there the guests merge as they did.

--- The other guest here says its game played its own story, in its "hi" or in the story it just told ("state" sp)
---@return boolean
function Coop:_story_beside()
  for s = 1, peers.SEATS - 1 do
    local p = s ~= self.seat and self.peers[s]
    if p and p.present and not peers.refused(p) and (says(p.hi) or p.state and p.state.sp) then return true end
  end
  return false
end

--- Whether "together" is held back here. The host decides; a guest only keeps a story of its own to itself until the host's rules are in
--- (with three players, until the host has named it; and with no host's rules, also from another guest that played apart).
---@return boolean
function Coop:_story_split()
  if not (self.in_room and self.partner_present) then return false end
  local mark = solo.mode(self.save) == 2
  if not self.is_host then
    if not (self.trio and self.peers) then return mark and self.host_rules == nil end
    local older = self.peers[peers.HOST_SEAT].marks == false
    if self.host_rules == nil then return mark or not older and self:_story_beside() end
    return mark and not older and self.story_clear ~= self.life
  end
  if not self.trio then return mark and says(self.peer_hi) ~= false end
  for s = 0, self.peers and peers.SEATS - 1 or -1 do
    local p = s ~= self.seat and self.peers[s]
    if p and p.present and (mark or p.who and p.who.apart) and not peers.refused(p) and says(p.hi) ~= false then return true end
  end
  return false
end

--- "Together" is in the settings and held back (Coop:_rules_now): the host weighs what each partner that played apart has told of its
--- story in the game and on the line it has now. The same story: "together" takes effect. Another one: the switch is refused as with the
--- partner in front of it.
function Coop:_story_held_tick()
  if not (self.is_host and self.ingame and self:_partner_ok()) or self:_ql_replaying() then return end
  self:_rules()
  if not self.story_held then return end
  local f, v = self.save:flags_raw(), self.save:vars_raw()
  if not (f and v) then return end
  local mark, old = solo.mode(self.save) == 2, self:_reunite_old()
  local h = reunite.digest(f, v, old)
  local all, differ = true, false
  local function weigh(hi, rd)
    local own = says(hi)
    if own == false then return end
    -- a digest taken before the partner knew this game's version is in the other form (lib/reunite.lua): it is told again in this one
    if own == nil or not rd or rd.stale or rd.old ~= old then all = false elseif rd.h ~= h then differ = true end
  end
  if self.trio then
    for _, s in ipairs(self:_trio_present()) do
      local p = self.peers[s]
      if mark or p.who and p.who.apart then weigh(p.hi, p.rd) end
    end
  else
    weigh(self.peer_hi, self.peer_rd)
  end
  if differ then
    self.env.log("story: the stories came apart, \"together\" waits for a reunite")
    self.extras:set_rule("free_mode", true)
    self:_refuse_together()
  elseif all then
    self:_story_one()
  end
end

--- What the host of three tells of the seats whose game played its own story: { { seat, life }, ... } of those it is not holding, or nil.
--- Nobody while its own game is not loaded: whose story it has is not known yet.
---@return table? list
---@return string? key the same, to compare
function Coop:_story_clears()
  if not (self.trio and self.is_host and self.peers and self.ingame) or self.life_due then return nil end
  local list, key
  for s = 1, peers.SEATS - 1 do
    local p = self.peers[s]
    if p.present and says(p.hi) and not peers.refused(p) then
      if self:_rules().free_mode then return nil end
      list = list or {}
      list[#list + 1] = { s, p.hi.l }
      key = (key or "") .. s .. ":" .. tostring(p.hi.l) .. " "
    end
  end
  return list, key
end

--- Every frame, in a battle or a menu too: the others hear at once of a seat that is cleared, or no longer
function Coop:_story_clear_tick()
  if not (self.trio and self.is_host and self.ingame and self.partner_present) or self.life_due then return end
  local _, key = self:_story_clears()
  if key ~= self.sent_cl then self:_send_rules() end
end

--- The seats the host names in its last "ru" (nil: none): this game's own among them
---@param list any
function Coop:_story_named(list)
  if not (self.trio and self.peers) then return end
  self.story_clear = nil
  for s = 0, peers.SEATS - 1 do self.peers[s].clear = nil end
  for _, e in ipairs(type(list) == "table" and list or {}) do
    if type(e) == "table" and peers.valid_seat(e[1]) and type(e[2]) == "string" then
      if e[1] == self.seat then self.story_clear = e[2] else self.peers[e[1]].clear = e[2] end
    end
  end
end

--- Whether seat `s`'s story waits here for the host's word (a guest of three): it, or this game, played apart and the host has not named
--- it. With "each their own story" in force by the host's word, or with no host to wait for, it is taken as then: without its story.
---@param s integer
---@param msg table its "state"
---@return boolean
function Coop:_story_unnamed(s, msg)
  if self.is_host then return false end
  local host = self.peers[peers.HOST_SEAT]
  if host.marks == false then return false end
  local own = solo.mode(self.save) == 2 and self.story_clear ~= self.life
  local its = s ~= peers.HOST_SEAT and msg.sp ~= nil and self.peers[s].clear ~= msg.sp
  if not (own or its) then return false end
  if not policy.individual then return true end
  return not (self.host_rules and self.host_rules.free_mode) and (host.present or host.marks ~= nil)
end

-- Three players: whoever comes back may get another's seat, so what each one said of its story is kept by player and not by seat:
-- story_players, a list of { l, nm, sp, apart, twin } (its life and its name, both from its "hi"; what it said of its save last; still to
-- be weighed; another player here has its name). A seat's `who` is the entry of the player in it, or of the last one that was; `told`,
-- that it said so on this line.
local PLAYERS = 8 -- kept: those of the room, and a few whose game was loaded again

--- Whether a player sits in a seat other than `f` now, and said so
---@param e table its entry
---@param f integer?
---@return boolean
function Coop:_story_here(e, f)
  for s = 0, peers.SEATS - 1 do
    local p = self.peers[s]
    if s ~= f and p.present and p.hi and p.told and p.who == e then return true end
  end
  return false
end

--- The entry of the player that says hello from seat `f`: the same life; else a new one, with what the same name had to be weighed for
--- (first of all with the same word on its save), or else the seat. A name is no proof: the entry it was found by stays as it was, for the
--- life it had, and keeps the name too when it may be another player's: two here have it, or this one never played apart and that one did.
---@param hi table
---@param f integer
---@param own boolean what it says of its save
---@return table
function Coop:_story_player(hi, f, own)
  local list, seat = self.story_players or {}, self.peers[f].who
  self.story_players = list
  for _, e in ipairs(list) do if e.l == hi.l then return e end end
  local best, top
  for _, e in ipairs(sibtext.name_ok(hi.nm) and list or {}) do
    if e.nm == hi.nm and not self:_story_here(e, f) then
      local n = (e.sp == own and 4 or 0) + (own and e.apart and 2 or 0) + (e == seat and 1 or 0)
      if not top or n > top then best, top = e, n end
    end
  end
  local new = { twin = best and best.twin }
  if best then
    new.apart = best.apart
    if not (best.twin or best.apart and not own) then best.nm = nil end
  else
    new.apart = seat and seat.apart and not self:_story_here(seat, f) or nil
  end
  list[#list + 1] = new
  if #list > PLAYERS then -- the oldest with the least to lose
    local out, least
    for i = 1, #list - 1 do
      local e, used = list[i], false
      for s = 0, peers.SEATS - 1 do used = used or self.peers[s].who == e end
      local n = ((e.apart or e.sp) and 2 or 0) + (e.nm and 1 or 0)
      if not used and (not least or n < least) then out, least = i, n end
    end
    if out then table.remove(list, out) end
  end
  return new
end

--- The host's story is one with everybody's here: its mark goes. In a trio, a player that is away and played apart is still to be weighed
--- when it comes back, in whatever seat (for as long as this room is open here).
function Coop:_story_one()
  local mark = solo.mode(self.save) == 2
  if mark then solo.set_mode(self.save, 0) end
  for _, e in ipairs(self.trio and self.peers and self.story_players or {}) do
    e.apart = not self:_story_here(e) and (e.apart or mark and e.sp) or nil
  end
end

--- A partner's hello, before it takes the place of the last one: the story it told was of the game it had then, and in a trio what it
--- says of its save is kept while it is away
---@param hi table
---@param f integer? the seat in a trio
function Coop:_story_said(hi, f)
  local p = f and self.peers and self.peers[f] or nil
  local was, rd = self.peer_hi, self.peer_rd
  if self.trio then
    if not p then return end
    was, rd = p.hi, p.rd
  end
  if rd and was and was.l ~= hi.l then rd.stale = true end
  if not p then return end
  p.marks = hi.sp ~= nil
  local own = says(hi)
  if not p.hi then p.told = nil end -- the first one on this line: somebody else may have sat here
  if own == nil then return end
  if not p.told then p.who, p.told = self:_story_player(hi, f, own), true end
  local e = p.who
  e.l, e.nm, e.sp = hi.l, hi.nm or e.nm, own
  if own == false then e.apart = nil end
  for s = 0, peers.SEATS - 1 do
    local o = self.peers[s].who
    if o and o ~= e and e.nm and o.nm == e.nm and self:_story_here(o, f) then o.twin, e.twin = true, true end
  end
end

--- Whether a story waits here whose teller has not said hello yet, with "together" held back or somebody away still to be weighed
---@return boolean
function Coop:_story_unsaid()
  if not self.is_host then return false end
  if not self.trio then return self.story_held and self.peer_hi == nil or false end
  local away = false
  for _, e in ipairs(self.story_players or {}) do away = away or e.apart ~= nil end
  if not (self.story_held or away) then return false end
  for s = 0, self.peers and peers.SEATS - 1 or -1 do
    local p = self.peers[s]
    if p.state and (not p.hi or away and says(p.hi) == nil) then return true end
  end
  return false
end

--- The host's story as it waits to be merged here (a guest's), or nil
---@return table?
function Coop:_story_of_host()
  if self.is_host then return nil end
  if not self.trio then return self.pending_state end
  return self.peers and self.peers[peers.HOST_SEAT].state or nil
end

--- The story mode this save plays in while together. Not while "together" is held back: each save keeps what it says. A guest's own story
--- is over once the host's was merged into it (Coop:_story_met), not when the rules say so: the host's game may not be loaded yet.
---@param free boolean "individual" is in force
function Coop:_story_mark(free)
  if self:_story_waits() or not (self:_partner_ok() and (self.is_host or self.host_rules)) then return end
  local has, want = solo.mode(self.save), free and 2 or (self.is_host and 0 or 1)
  if has == want then return end
  if has == 2 and self.is_host then return self:_story_one() end
  if has ~= 2 then solo.set_mode(self.save, want) end
end

--- The host's story was merged into this game's
function Coop:_story_met()
  if not self.is_host and not policy.individual and solo.mode(self.save) == 2 then solo.set_mode(self.save, 1) end
end

--- "Together" is chosen and held back, here or by the host: nothing is merged, and the story still waits for the partner as it will
---@return boolean
function Coop:_story_waits()
  return self.story_held == true or not self.is_host and self.host_rules ~= nil and self.host_hold == true
end

--- "Together" refused while the stories differ: the portal puts its switch back, or the game says why
function Coop:_refuse_together()
  self:_refuse({ k = "free_mode", v = true, why = strings.get(M.REUNITE_FIRST), code = "reunite_first" })
  if not self:_portal() then self:notify(say("note.reunite_first")) end -- the portal words it from the status line's refused.code
end

-- ---- deliveries for both and unique legendaries -----------------------------------

--- The rules in force in this game (docs/settings.md, "Who decides"): the host's shared values once they have arrived (the
--- battle ones travel in each "ps" too), else this player's own. Personal keys are always this player's.
--- The same table on every call while nothing it depends on changes: read only (Coop:_tune adds candy_cap, a key of its own).
---@return table the rule table in force
function Coop:_rules()
  local own, host = rules.view(self.pair.rules), not self.is_host and self.host_rules or nil
  local alone, trio, c = self:_solo_run() and true or false, self.trio and true or false, self.rules_kept
  local other, split = self:_other_build(), self:_story_split()
  if c and c.own == own and c.alone == alone and c.trio == trio and c.other == other and c.split == split and rules.held(host, c.host) and rules.held(self.rnd_lock, c.lock) then
    return c.r
  end
  local r = self:_rules_now(host, split)
  self.rules_kept = { own = own, alone = alone, trio = trio, other = other, split = split, host = rules.hold(host), lock = rules.hold(self.rnd_lock), r = r }
  return r
end

-- A partner in the room runs another version of the app
function Coop:_other_build()
  if not self.in_room then return false end
  if not self.trio then return self.partner_present == true and self.peer_bbad ~= nil end
  for s = 0, self.peers and peers.SEATS - 1 or -1 do -- asked for with the rules, dozens of times a frame: no list is built
    local p = s ~= self.seat and self.peers[s]
    if p and p.bbad and p.present then return true end
  end
  return false
end

--- No trade and no gift in this room (lib/trade.lua refuses them, and says so): somebody in it runs another version of the app. In a
--- room of three that goes for the two on the same version too: with one of another version nobody in the room keeps a shared
--- checkpoint, so nothing could take their exchange back together after a cut. It is what the notice says (note.peer_build).
---@return boolean
function Coop:_trade_build() return self:_other_build() end

function Coop:_rules_now(host, split)
  local r = rules.over(self.pair.rules, host)
  -- the chosen starters are then in force for nobody until the game starts (a started game's come from its save, below); what
  -- was chosen still goes to the partner (Coop:_send_rules), whose game drops it the same way and says so
  self.picks_off = nil
  if self:_other_build() and rnd.picked(r) then
    self.picks_off = {}
    for _, k in ipairs(rnd.PICKS) do self.picks_off[k], r[k] = r[k], 0 end
  end
  if self.rnd_lock then for k, v in pairs(self.rnd_lock) do r[k] = v end end -- a started game's randomizer (_rnd_tick)
  if self:_solo_run() then r.free_mode = true end
  self.story_held = split and not r.free_mode -- stories that came apart stay apart (_story_split)
  if split then r.free_mode = true end
  if self.trio and r.soul_link then -- Soul Link links two players' areas; a trio has three, so it is off in one
    r.soul_link = false
    if not self.soul_told then self.soul_told = true; self.env.log("rules: Soul Link is off in a trio room") end
  end -- the alone slot's story never waits for a partner that is not here
  return r
end

-- A game started from an alone slot ("Play alone": the portal turned the solo checkpoints on) with nobody in it. Its story is individual
-- whatever the stored "Story" setting says: the alone slot hides that setting (Settings.ALONE_HIDDEN), so it could never be turned on,
-- and the room "Play alone" sits in has no partner, which closed the gate and left the player stuck at the first story trigger.
function Coop:_solo_run() return self.cp_solo and not self:_partner_ok() end

M.RND_FIXED = "note.rnd_fixed" -- the string-table key; the text goes out through strings.get
--- Whether this game has started (its first Pokémon is chosen), which fixes the randomizer's settings.
---@return boolean
function Coop:_rnd_started()
  return self.screen.where == "game" and self.save:flag(K.FLAG_SYS_POKEMON_GET) == 1
end

--- The randomizer's settings (lib/randomizer.lua), checked every 8 frames in a game: once it has
--- started (the first Pokémon, FLAG_SYS_POKEMON_GET) the configuration its save keeps is the one in force (all off with none);
--- before that the configuration in force is written into the save, and the host (or a player alone) draws the room's seed the
--- first time an option is on without a seed of the players' own.
function Coop:_rnd_tick()
  local was = self.rnd_lock ~= nil
  self:_rnd_tick0()
  if rnd.OWN_SYNC then self:_own_rnd_tick() end
  self:_own_set_tick() -- before _own_tid_tick, so the host sends the state the slot chose
  if rnd.TID_SYNC or rnd.MODE_SYNC then self:_own_tid_tick() end
  if rnd.GATED then self:_one_active() end
  if (self.rnd_lock ~= nil) ~= was then self.rules_rev = self.rules_rev + 1 end -- the portal's profiles read settings_view().rnd_fixed
end

function Coop:_rnd_tick0()
  if self.screen.where ~= "game" or not self.save:sb1() then
    self.rnd_lock = nil
    return
  end
  if self:_rnd_started() then
    local lock = rnd.read(self.save)
    local key = rnd.encode(lock)
    if key ~= self.rnd_key then
      self.rnd_key = key
      if rnd.any(lock) then
        self:notify(say("note.rnd_locked", tostring(rnd.seed(lock))))
        self.env.log("randomizer: fixed for this game, " .. rnd.signature(lock))
      elseif rnd.picked(lock) then
        self.env.log("starters: fixed for this game, " .. rnd.signature(lock))
      end
    end
    self.rnd_lock = lock
    return
  end
  self.rnd_lock, self.rnd_key = nil, nil
  local r = self:_rules()
  if not self.picks_off then self.picks_off_told = nil
  elseif not self.picks_off_told then
    self.picks_off_told = true
    self:notify(say("note.starters_off"))
  end
  if (self.is_host or not self.in_room) and rnd.any(r) and r.rnd_seed == 0 and r.rnd_room == 0 then
    local kept = rnd.read(self.save).rnd_room -- a reconnect before the start keeps the room's seed it already drew
    self.rnd_drawn = self.rnd_drawn or (kept ~= 0 and kept) or math.random(1, rnd.SEED_MAX)
    self.pair.rules = self.pair.rules or {}
    self.pair.rules.rnd_room = self.rnd_drawn -- kept for the session: the portal may replace the table before the game
    rules.touch()
    r = self:_rules()
  end
  rnd.write(self.save, r)
end

-- one randomizer at a time on a hack with its own (rnd.GATED, Radical Red).
-- While the rules in force turn the mod's on (rnd_ours "on"), the hack's own flags are cleared in this game, whoever set them (the
-- game's menu, an old save, the host's "rt"): last in _rnd_tick, so nothing written before it in the tick survives. Logged once
-- per clearing.
function Coop:_one_active()
  if self.screen.where ~= "game" or not self.save:sb1() then return end
  local n = rnd.one_active(self.save, self:_rules())
  if n > 0 then self.env.log(("randomizer: ours is on, the game's own randomizer turned off here (%d flags)"):format(n)) end
end

--- a game with a randomizer of its own (lib/randomizer.lua own_*). Its
--- result follows the mode bits and the seed alone (not the trainer ID), so the host's travel to the guest ("ro") and the guest
--- writes them into its game, every tick while in the room: the host's world is in force in both. With a mode on the host fixes
--- the seed first when its game has not drawn one (the game draws it lazily, at its first wild encounter), so the guest never
--- draws its own; with every mode off nothing follows the seed and the game's own draw is left alone (its RNG stream unchanged).
--- the same message carries the game's own level-cap choice and EXP option bits (c, o), so both games give EXP alike.
function Coop:_own_rnd_tick()
  if not self.in_room then self.own_rnd = nil end
  if self.screen.where ~= "game" or not self:_partner_ok() then self.own_rnd_sent = nil return end
  local st = rnd.own_read(self.save)
  if not st then return end
  if self.is_host then
    if st.m ~= 0 and st.s == 0 then
      st.s = rnd.own_draw()
      rnd.own_write(self.save, st)
      self.env.log(("randomizer: the game's own seed fixed for the room: %d"):format(st.s))
    end
    local key = ("%d:%d:%d:%d"):format(st.m, st.s, st.c or 0, st.o or 0)
    if key ~= self.own_rnd_sent then
      self.own_rnd_sent = key
      self:send({ t = "ro", m = st.m, s = st.s, c = st.c, o = st.o }) -- c, o the level-cap and EXP option bits
    end
  elseif self.own_rnd and rnd.own_write(self.save, self.own_rnd) then
    self.env.log(("randomizer: the host's own randomizer in force here (modes 0x%x, seed %d, level caps %d, EXP options 0x%x)"):format(
      self.own_rnd.m, self.own_rnd.s, self.own_rnd.c or -1, self.own_rnd.o or 0))
  end
end

--- the game slot's choice of the hack's own difficulty mode and randomizer (rules
--- hack_mode, hack_rnd; data/hackcfg.lua) is written into the host's game, or a player's alone, every tick until its starter
--- (FLAG_SYS_POKEMON_GET), so the hack's own new-game answer is overwritten whenever it comes; once the game has started nothing is
--- written and the hack's own menus are free. The guest takes the host's mode and switches through "rt" as before (_own_tid_tick).
--- With the defaults ("ask", -1) and on every game with no record in data/hackcfg.lua nothing is read or written.
function Coop:_own_set_tick()
  if self.screen.where ~= "game" or (self.in_room and not self.is_host) then return end
  local h = rules.hack()
  if not h then return end
  local r = self:_rules()
  if r.hack_mode == "ask" and r.hack_rnd < 0 then return end
  if not self.save:sb1() or self:_rnd_started() then return end
  if r.hack_mode ~= "ask" then
    if self.own_set_id ~= r.hack_mode then self.own_set_id, self.own_set_st = r.hack_mode, rnd.cfg_mode(h, r.hack_mode) end
    if not self.own_set_st then
      if self.own_set_said ~= r.hack_mode then
        self.own_set_said = r.hack_mode
        self.env.log(("hack: the mode %s is not one of %s's, nothing written"):format(r.hack_mode, h.name))
      end
    elseif rnd.cfg_write(self.save, self.own_set_st) then
      self.env.log(("hack: the slot's difficulty mode %s written (%s)"):format(r.hack_mode, h.name))
    end
  end
  if r.hack_rnd >= 0 and not (rnd.GATED and r.rnd_ours == "on") then -- ours on: one randomizer at a time (_one_active clears them)
    if not rnd.cfg_rnd_ok(h, r.hack_rnd) then
      if self.own_set_said ~= r.hack_rnd then
        self.own_set_said = r.hack_rnd
        self.env.log(("hack: the randomizer switches 0x%x are not a set %s's question can leave, nothing written"):format(r.hack_rnd, h.name))
      end
      return
    end
    local now = rnd.tid_read(self.save)
    if now and rnd.tid_write(self.save, { m = r.hack_rnd, id = now.id }) then
      self.env.log(("hack: the slot's own randomizer switches 0x%x written (%s)"):format(r.hack_rnd, h.name))
    end
  end
end

--- a game whose own randomizer follows the trainer ID (lib/randomizer.lua
--- tid_*). With the game's own randomizer on, both players get the same trainer ID and the same
--- options. In a room the host sends its flags and ID ("rt") when they change; the guest writes the host's flags and, with one of
--- them on, the host's ID into its game every tick until its game has started (its first Pokémon, FLAG_SYS_POKEMON_GET): its
--- Pokémon carry its ID from then on, so a started game keeps its own and a difference is logged once. The guest keeps what it
--- took after leaving the room (its game was built on it).
function Coop:_own_tid_tick()
  if not self.in_room then
    self.own_tid, self.own_tid_said = nil, nil; self.own_mode, self.own_mode_said = nil, nil
    self.own_cfg, self.own_cfg_said = nil, nil
    self.own_follow, self.own_follow_said = nil, nil
  end
  if self.screen.where ~= "game" or not self:_partner_ok() then self.own_tid_sent = nil return end
  local st = rnd.tid_read(self.save)
  if not st then return end
  if self.is_host then
    local md = rnd.mode_read(self.save) -- nil on a game with no mode of its own
    local cs = rnd.cfg_read(self.save, rules.hack()) -- the whole hack configuration, nil on a game with no record
    local hf, hv
    if cs then hf, hv = rnd.cfg_pack(cs) end
    local fv = rnd.follow_read(self.save, rules.hack()) -- the answers the guest follows (data/hackcfg.lua follow)
    local key = st.m .. ":" .. st.id .. (md and (":" .. md.m .. ":" .. table.concat(md.v, ",")) or "")
      .. (hf and (":" .. hf .. ":" .. table.concat(hv, ",")) or "")
      .. (fv and (":f" .. table.concat(fv, ",")) or "")
    if key ~= self.own_tid_sent then
      self.own_tid_sent = key
      self:send({ t = "rt", m = st.m, id = st.id, dm = md and md.m or nil, dv = md and md.v or nil, hf = hf, hv = hv, fv = fv })
    end
    return
  end
  self:_own_mode_apply()
  self:_own_follow_apply()
  local h = self.own_tid
  if not h then return end
  local want = { m = h.m, id = h.m ~= 0 and h.id or st.id }
  if rnd.GATED and h.m ~= 0 and self:_rules().rnd_ours == "on" then -- ours is on, the host's own flags are refused
    if self.own_tid_refused ~= h.m then
      self.own_tid_refused = h.m
      self.env.log(("randomizer: ours is on, the host's own randomizer (flags 0x%x) refused here"):format(h.m))
    end
    want = { m = 0, id = st.id }
  end
  if want.m == st.m and want.id == st.id then return end
  if self:_rnd_started() then
    local key = want.m .. ":" .. want.id
    if key ~= self.own_tid_said then
      self.own_tid_said = key
      self.env.log(("randomizer: this game has started with its own randomizer (flags 0x%x, trainer ID %08x), the host's is flags 0x%x, ID %08x: kept")
        :format(st.m, st.id, h.m, h.id))
      self:notify(say("note.own_world")) -- the guest learns why the worlds differ
    end
    return
  end
  if rnd.tid_write(self.save, want) then
    self.env.log(("randomizer: the host's own randomizer in force here (flags 0x%x, trainer ID %08x)"):format(want.m, want.id))
  end
end

-- the guest's side of the host's difficulty mode (Radical Red's mode flags
-- difficulty flag and var). The same rule as the randomizer's: until the guest's game has started (its first Pokémon) the host's mode is
-- written every tick; a started game keeps its own, says so once, and the master's mode decides pair battles.
function Coop:_own_mode_apply()
  if self.own_cfg then return self:_own_cfg_apply() end
  local h = self.own_mode
  if not h then return end
  local st = rnd.mode_read(self.save)
  if not st or rnd.mode_equal(st, h) then return end
  if self:_rnd_started() then
    local key = h.m .. ":" .. table.concat(h.v, ",")
    if key ~= self.own_mode_said then
      self.own_mode_said = key
      self.env.log(("randomizer: this game has started in its own difficulty mode (flags 0x%x), the host's is flags 0x%x: kept"):format(st.m, h.m))
      self:notify(say("note.own_mode"))
    end
    return
  end
  if rnd.mode_write(self.save, h) then
    self.env.log(("randomizer: the host's difficulty mode in force here (flags 0x%x, vars %s)"):format(h.m, table.concat(h.v, ",")))
  end
end

-- the answers the host's game holds that the guest follows ("rt" fv; data/hackcfg.lua follow: Radical Red's start region, which decides
-- the three starters the lab offers): the same rule as _own_mode_apply's, written every tick until this guest's starter; a started game
-- keeps its own and says so once in the log (it already took its starter from its own table)
function Coop:_own_follow_apply()
  local h, want = rules.hack(), self.own_follow
  if not want then return end
  local now = rnd.follow_read(self.save, h)
  if not now then return end
  local w = {} -- a 0 is a question the host has not answered yet: this game's answer stands until it does
  for i = 1, #want do w[i] = want[i] ~= 0 and want[i] or now[i] end
  want = w
  if rnd.follow_equal(now, want) then return end
  if self:_rnd_started() then
    local key = table.concat(now, ",") .. ">" .. table.concat(want, ",")
    if key ~= self.own_follow_said then
      self.own_follow_said = key
      self.env.log(("randomizer: this game has started with its own start answers (vars %s), the host's are %s: kept"):format(table.concat(now, ","), table.concat(want, ",")))
    end
    return
  end
  if rnd.follow_write(self.save, h, want) then
    self.env.log(("randomizer: the host's start answers in force here (vars %s)"):format(table.concat(want, ",")))
  end
end

-- the host's whole hack configuration ("rt" hf/hv), the same rule as _own_mode_apply's
-- above: written every tick until this guest's starter; a started game keeps its own and says so once (note.own_mode). Its log lines
-- start with "randomizer: ", never "hack: " (that is the host's and a player alone's _own_set_tick).
function Coop:_own_cfg_apply()
  local h = self.own_cfg
  local st = rnd.cfg_read(self.save, rules.hack())
  if not st or rnd.cfg_equal(st, h) then return end
  local bits, vals = rnd.cfg_pack(h)
  if self:_rnd_started() then
    local key = bits .. ":" .. table.concat(vals, ",")
    if key ~= self.own_cfg_said then
      self.own_cfg_said = key
      local mine = rnd.cfg_pack(st)
      self.env.log(("randomizer: this game has started in its own difficulty mode (hack configuration flags 0x%x), the host's is flags 0x%x, vars %s: kept")
        :format(mine, bits, table.concat(vals, ",")))
      self:notify(say("note.own_mode"))
    end
    return
  end
  if rnd.cfg_write(self.save, h) then
    self.env.log(("randomizer: the host's difficulty mode in force here (its whole hack configuration: flags 0x%x, vars %s)"):format(bits, table.concat(vals, ",")))
  end
end

--- A randomizer setting that differs from the started game's: refused, as the portal shows it (main.gd, coop.refused)
---@param k string setting key
---@param v any requested value
---@return string? the refusal text, or nil when the setting may change
function Coop:_rnd_refuse(k, v)
  if not rnd.is_key(k) or not self:_rnd_started() then return nil end
  local lock = rnd.read(self.save)
  if lock[k] == v then return nil end
  self:_refuse({ k = k, v = lock[k], why = strings.get(M.RND_FIXED), code = "rnd_fixed" })
  self.env.log("randomizer: " .. k .. " = " .. tostring(v) .. " refused, the game has started")
  if not self:_portal() then self:notify(say("note.rnd_fixed")) end -- the portal words it from the status line's refused.code
  return strings.get(M.RND_FIXED)
end
