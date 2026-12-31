-- SPDX-License-Identifier: GPL-3.0-or-later

-- The joint save: the counters that tell both games which save they share, the pause when one player saves, and the return to the
-- last joint save when a game starts from an older one.
local syms = require("data.symbols")
local mailbox = require("lib.mailbox")
local loader = require("lib.loader")
local peers = require("lib.peers")
local trade = require("lib.trade")
local policy = require("lib.flagpolicy")
local build = require("lib.build")
local solo = require("lib.solo")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local say, M, Coop, int = C.say, C.M, C.Coop, C.int

-- ---- joint save, pause and return to the last joint save ----------------------

M.SAVE_VAR = K.VAR_COOP_SAVE - policy.VARS_START -- the joint save number, saved with the game
M.QIN_VAR = K.VAR_COOP_QIN - policy.VARS_START   -- the last partner delivery applied in this game

--- This game's joint save number (the one it was loaded from, or the last joint save since)
---@return integer? number of the last joint save
function Coop:_n()
  if self.ingame then self.last_n = self.save:var(M.SAVE_VAR) or self.last_n end
  return self.last_n
end

--- The number this game tells the partner: its own, but for an ending being saved alone (Coop:_lone_number)
---@return integer
function Coop:_told_n() return self.end_told and self.end_told.told or self:_n() end

--- The id of the last partner delivery given in this game.
---@return integer
function Coop:_qin() return self.save:var(M.QIN_VAR) or 0 end

--- A partner delivery was given in this game: its id goes into the game, so the next joint save says it is in
---@param g table the delivery that was applied
function Coop:_applied(g)
  local id = g and g.msg and int(g.msg.id)
  if id then self.save:write_var(M.QIN_VAR, id) end
end

--- The pair a joint save made now is of. A question about older saves (lib/coop/pairback.lua) leaves the game without one while it
--- waits, and the two play on: the save is of the pair they come back to.
---@return string?
function Coop:_save_pair() return self.cp and (self.cp_pair or self.pp and self.pp.back and self.pp.prev) or nil end

--- A joint save: its number goes into the game, and into the list of saves (it outlives a checkpoint that takes the game back)
---@param n integer
function Coop:_set_n(n)
  self.save:write_var(M.SAVE_VAR, n)
  local p = self:_save_pair()
  if p then self.cp:set_top(p, n) end
end

--- The highest joint save number this device has made with this pair (lib/checkpoint.lua Store:top); nil with none
---@return integer?
function Coop:_top_n()
  local p = self.cp and (self.cp_pair or self.pp.prev)
  local n = p and self.cp:top(p) or 0
  return n > 0 and n or nil
end

--- The number of the next joint save: past both games' and past every one either device ever made. A checkpoint takes both games
--- back, and one of them may hold a save the other never made (a link cut between the two): its number given again to another save
--- would pass for the same one, and each game would keep its own (Coop:_cp_hold_keeps). A partner who is away counts by the last it
--- told (Coop:_ending_left): it may have saved its own ending under a number nobody else has.
---@return integer
function Coop:_next_n()
  local n = math.max(self:_n(), self.peer_n or 0, self:_top_n() or 0)
  local function heard(p, hi)
    n = math.max(n, hi and int(hi.m) or 0, p.nums and p.nums.n or 0, p.nums and p.nums.m or 0)
  end
  if self.trio then
    for s = 0, peers.SEATS - 1 do if s ~= self.seat and self.peers[s] then heard(self.peers[s], self.peers[s].hi) end end
  else
    heard(self, self.peer_hi)
  end
  return n + 1
end

--- A joint save with number n was made: tells the partner and takes a checkpoint.
---@param n integer
function Coop:_saved(n)
  self.env.log("joint save " .. n)
  self.trade:saved(n)
  self:send({ t = "sd", n = n, q = self:_qin() })
  if self.cp_fresh then self.cp_fresh_saved = true end -- the new game is in the battery save now
  local p = self:_save_pair()
  if p then self.cp:set_back(p, nil) end -- the battery save is this game again
  -- a trio: two save while the third is away from a scene they finished; going back for it would rewind them behind their save
  if self.snap and self.snap.ended then self.snap = nil end
  self:_cp_due("save")
end

--- What the client still owed or had heard for the game that was left (a reset; a checkpoint load forgot it already): a story
-- request or crossing never runs in the loaded game, the partner is told, and the stubs' counters restart with the mailbox.
---@param first boolean? no game was played before this one in this run: a "Save now" already waiting is for it
function Coop:_lost_game(first)
  local o, i, d = self.ls_out, self.ls_in, self.follow_in
  if o then self:send({ t = "zx", s = o.s }) end
  if i and (i.state or (i.ask and i.go)) then
    self:send({ t = "zn", s = i.s, why = "reset", to = i.from })
    self.ls_in = nil
  end
  if d and not d.go then self:send({ t = "sf_no", g = d.g, m = d.m, why = "reset", to = self.trio and d.from or nil }) end
  self.ls_out, self.ls_again, self.ls_pend, self.follow_in, self.ls_solo = nil, nil, nil, nil, nil
  self:_invite_clear("reset")
  -- where the lost game stood: the loaded one standing elsewhere is no crossing of this player's (the leash would pull the partner)
  self.follow, self.lead, self.wait, self.back, self.cont, self.crossed, self.rb_off = nil, nil, nil, nil, nil, nil, nil
  self.lone_end, self.end_alone = nil, nil
  self.at_map, self.calm, self.loaded_at, self.sb_gave = nil, nil, nil, nil
  self.leash_seen, self.leash_anchor, self.leash_near, self.leash_at = {}, {}, {}, nil
  self.blocked_seen, self.sight_told = self.box:u32("BLOCKED_COUNT"), nil
  local want = first and self.cp_solo_want or nil
  self:_cp_forget_load()
  if want then self.cp_solo_want = want end
  self.run_saw_fresh = nil -- the save loaded next may already have its starter: that run was not seen to begin
end

--- A game was loaded (or started): a new life. Whatever this game had in memory from its previous life never happened.
function Coop:_new_life()
  local first = not self.life
  if self.life then self.extras.heal_at = nil end -- the loaded game has not used the heal
  self.state_due, self.tell_again = true, nil -- the story of the game loaded: a partner at its title let go of the one this player told before the reset
  self.life = string.format("%08x", math.random(0, 0x7FFFFFFF))
  self.ingame, self.life_due = true, nil
  self.cp_from = nil -- the checkpoint this game was loaded from (Coop:_cp_do_load)
  self.clean, self.must_reload, self.fresh_hi, self.hi_key = true, false, true, nil
  self.rd_sent = nil -- a digest counts for the game it was told from (Coop:_story_said)
  self.gift_q, self.fx_q, self.gift_last, self.native_save, self.sv_held = {}, {}, self:_qin(), nil, nil
  self.item_got, self.got_at, self.mark_wait, self.story_late = {}, {}, {}, {}
  self.mon_got, self.won_script = nil, nil
  self:_lost_game(first)
  -- the save the loaded game comes from, if the ending made it. Not in _lost_game: that comes first alone under FireRed's recap, with the
  -- number of the old life still to be told (the partner would take it for one played on to)
  self.own_end, self.end_due, self.end_told = self.end_told, self.end_told and self.end_told.n, nil
  self.lend, self.lent_out = nil, nil -- a reserve's lend of the previous life (its `rb` comes again if it is after this save)
  self.pair.owed = {} -- nor the evolutions of its battles
  self:_bpk_loaded() -- the trio's card of who fights: its script is not running in this game
  self.ko, self.ko_since = nil, nil -- a fainted party of the previous life: its money and its heal are not this game's
  self.flags_held = {} -- held during a scene of the previous life (a reset): not this game's
  self.dex_in = nil -- nor the partner's Pokédex "seen" not added yet: it tells it again once it sees this life's "hi" (Coop:_on_hi)
  self.gamerules:reset() -- the held items seen before a load are not this game's
  self.challenge:reset() -- the fallen, the areas and the partner's lists of the previous life
  -- the portal's settings again: a save from before the cheats were turned on has no cheat mark, and they only count in a marked one
  self.options_applied, self.options_money = nil, nil
  self.trade:prune(self:_n())
  self.snap, self.rb_told, self.rb_sent, self.end_n = nil, nil, nil, nil -- a scene of another game
  self.claims_check = true -- on the field: claims on picks this game has not made are let go (Coop:_claims_recheck)
  self.npcs:healed() -- a load: copies saved with our movement types get their own back
  if self.x then self.x.base, self.x.faint_prev = {}, {} end -- the pair's counters start from the loaded game: nothing twice
  self:_trio_new_life()
  self:_ob_loaded()
end

--- Whether the partner's game of this "hi" was loaded from the save its own ending made, with nothing of the two since. Its last game told
--- a highest number (m) that rose past its joint save number while it was played, which only an ending saved alone does
--- (Coop:_lone_number), and the loaded one has that number. Nobody plays between that save and the load: nothing this game did with
--- the partner is undone, so it does not go back. Once only: the loaded game tells its number, and a later load of it is any load.
---@param h table the "hi"
---@param p table where its numbers are kept: this client, or the seat of a trio
---@return boolean
function Coop:_ending_left(h, p)
  local n, m, w = int(h.n) or 0, int(h.m) or 0, p.nums
  if w and w.l == h.l then
    if n > w.n then w.last = nil -- played on, or saved with somebody
    -- (m is absent until the pair is known, and may then be any older save's: from none it has to be the very next of the two)
    elseif m > n and m > w.m and (w.m > 0 or m == math.max(n, self:_n()) + 1) then w.last = m end
    w.n, w.m = n, m
    return false
  end
  p.nums = { l = h.l, n = n, m = m }
  -- (above whatever this game had with the partner; the number of an ending of its own, saved alone too, says nothing of that)
  local had = self.end_told and self.end_told.had or self.own_end and self.own_end.n == self:_n() and self.own_end.had
  return w ~= nil and p.seen == w.l and w.last == n and n > (had or math.max(self:_n(), self:_top_n() or 0))
end

--- The partner's "hi" (its game life, joint-save number and flags) arrived: notes it and, when the partner reloaded an older save, marks this game to go back too.
---@param h table the "hi" message
function Coop:_on_hi(h)
  local l = type(h.l) == "string" and h.l
  if not l then return end
  -- its story still waiting here (this game at the title, or in a battle) was of the game it left: the one it loads tells its own
  if not self.cp_expect and self:_hi_left(self.peer_hi, h, self.seen) then self.pending_state = nil; self:_partner_game_left(nil, self.peer_hi) end
  -- the game it loaded may lack species this game told the one it left: our Pokédex "seen" again, as "cl" does (peer_life)
  if l ~= self.cp_peer_life then self.dex_sent = nil end
  self.cp_peer_life = l
  self.challenge:peer_life(nil, l)
  local x = self.cp_expect -- both games are loading a checkpoint: the partner's new game is not a return to a joint save
  if x and x.armed and h.f == true then
    if not x.peer then self:_pieces_drop() end -- of the game it left; its loaded one tells its own after this "hi"
    x.peer = true
  end
  local ending = self:_ending_left(h, self)
  if ending and not x then self.trade.owed = int(h.n) end -- both save again as soon as both can (Trade:tick)
  -- the partner's game was loaded again while this one went on from the same joint save: this one goes back too
  if not x and not ending and self.seen and self.seen ~= l and not self.clean and self.ingame and self:_n() > 0 then
    if not self.must_reload then self:notify(say("note.cp_peer_back")) end
    self.must_reload = true
    self.trade:lost() -- an exchange under way was with the game that is gone
    self.pending_state = nil -- and so was a story snapshot still waiting (a battle): never applied to the save loaded next
  end
  if not x and self.seen and self.seen ~= l then
    self:_drop_held()
    self:_story_again()
  end
  if h.x == true then self.pending_state = nil end -- the partner has to load: what waits is of the game it throws away
  self.seen, self.peer_hi = l, h
  self.peer_n = int(h.n) or self.peer_n
  if h.f == true then -- what they sent after the save they loaded never happened
    local n, keep = int(h.n) or 0, {}
    for _, g in ipairs(self.gift_q) do
      -- one already written for the game stays: it is being given, and its result is still to be read
      if (g.c and g.c == self.pending) or not (g.msg and int(g.msg.b) and g.msg.b >= n) then keep[#keep + 1] = g end
    end
    self.gift_q = keep
  end
end

--- The partner's game was loaded again and this one goes on: what it heard of this story went with the game it left, so it is told
--- again. A game that has to go back too tells nothing: the one it loads does (Coop:_new_life).
function Coop:_story_again()
  if not self.must_reload then self.state_due, self.tell_again = true, nil end
end

--- Whether the hello h says that the game the hello `was` came from is gone (a reset to the title, another load)
---@param was table? the seat's previous hello
---@param h table its new one
---@param seen string? the life last seen of that seat: a dropped connection (either one's) forgets the hello but not this, so a
--- game left while they were apart is still noticed at the rejoin
---@return boolean
function Coop:_hi_left(was, h, seen)
  if was == nil then return seen ~= nil and (h.g == false or seen ~= h.l) end
  return was ~= nil and was.g == true and (h.g == false or was.l ~= h.l)
end

--- The partner's game (a trio: seat f's) was left while this one goes on: what this one waits for from it, or was about to do
--- after it, goes. What that player's own client had offered or asked is withdrawn by it (Coop:_lost_game).
---@param f integer? the seat in a trio
---@param was table? its hello before this one on the same line. With none it was let in with the game it now tells of, and what is noted
--- since then (Sync:met) is of that game
function Coop:_partner_game_left(f, was)
  -- its story still waiting here (this game at the title, or in a battle) was that game's: the one it loads tells its own
  if f then self.peers[f].state = nil else self.pending_state = nil end
  self:_pieces_drop(f)
  if was then self.sync:left(f) end
  local s = self.scene
  if s then -- its copy of the shared scene is gone: no per-player step waits for it, now or later in this scene
    s.gone = s.gone or {}
    s.gone[f or "p"] = true
    -- a reset sends no "te" (the screen forgets its waits): a box waiting for both (screen.lua, "both") goes on without it
    if s.state == "shared" then self.screen:on_te(self.frame, f) end
  end
  local i = self.ls_in -- its request for a shared scene: the "go" never comes, and a request held for it has no cancel
  if i and (not f or i.from == f) then self.ls_in = nil end
  local d = self.follow_in -- its crossing never happened (go: this player's own way back)
  if d and not d.go and (not f or d.from == f) then self.follow_in = nil end
  local p = self.pending -- or it is with the game right now: refused as busy, it is not tried again (lib/coop/frame.lua)
  if p and p.follow and not p.follow.go and (not f or p.follow.from == f) then p.follow.gone = true end
  -- its battle: a reset says no `bz` until a game is loaded, so the bubble and the watch panel would show it meanwhile
  local seat = f or (self.is_host and 1 or peers.HOST_SEAT)
  self:_drop_held(f) -- its story writes still held here
  if self.won_wait and self.won_wait.who == f then self.won_wait = nil end -- nor the badge of a battle won with it
  self.npcs:talker_gone(f)
  self:_bz_drop(seat)
  if self.bs_peer then self.bs_peer[seat] = nil end
  if self.watching == seat then self:watch_stop() end
  local l, w = self.lead, self.wait
  if f then
    if l and l.seats then l.seats[f] = nil; if next(l.seats) == nil then self.lead = nil end end
    if w and w.seats then w.seats[f] = nil; if next(w.seats) == nil then self.wait = nil end end
  else
    self.lead, self.wait = nil, nil
  end
end

--- Together and at the same point: both games in, neither about to go back to a joint save
---@return boolean
function Coop:_synced()
  if self.trio then return self:_trio_synced() end -- with every present seat
  local h = self.peer_hi
  if not (h and self.in_room and self.partner_present and self.ingame and h.g == true) then return false end
  if self.must_reload or h.x == true or self.cp_hold then return false end -- cp_hold: a load of both games is about to come
  -- they have not seen this life yet and will go back themselves
  return not (h.s ~= nil and h.s ~= self.life and h.c ~= true and (int(h.n) or 0) > 0)
end

--- The last hello of the partner (a trio: of seat f); nil for a seat of a room of three this game has left since.
---@param f integer? the seat in a trio
---@return table?
function Coop:_peer_hi_of(f)
  if not f then return self.peer_hi end
  local p = self.peers and self.peers[f]
  return p and p.hi
end

--- The joint save number in the last hello of the partner (a trio: of seat f), 0 when it has none
---@param f integer? the seat in a trio
---@return integer
function Coop:_peer_n_of(f)
  local h = self:_peer_hi_of(f)
  return h and int(h.n) or 0
end

--- The partner's game (a trio: seat f's) was loaded again: its story writes still held here since its last joint save never
--- happened (with no joint save at all, both keep theirs).
---@param f integer? the seat in a trio
function Coop:_drop_held(f)
  local n, keep = self:_peer_n_of(f), {}
  for _, e in ipairs(self.ql_held) do if e.from ~= f or n == 0 or e.n ~= n then keep[#keep + 1] = e end end
  self.ql_held = keep
end

--- Whether the partner's game (a trio: seat f's) is one it throws away: it was sent back to the joint save, or will be as soon
--- as it sees this game's new life (the rule of Coop:_synced). What it writes until then is not this game's story.
---@param f integer? the seat in a trio
---@return boolean
function Coop:_peer_goes_back(f)
  local h = self:_peer_hi_of(f)
  if not h then return false end
  if h.x == true then return true end
  local n, s = self:_peer_n_of(f), h.s
  if f then
    s = type(h.ss) == "table" and h.ss[self.seat + 1] or nil
    if s == "" or n > self:_n() then s = nil end -- it saved again since (with the third player): it keeps its game (lib/peers.lua)
  end
  return s ~= nil and s ~= self.life and h.c ~= true and n > 0
end

--- Whether a player here runs a build whose "hi" lacks `dr`: it applies what a sent-back game wrote, so it needs that taken back.
---@return boolean
function Coop:_old_peer()
  for _, q in pairs(self.trio and self.peers or { { hi = self.peer_hi } }) do
    if q.hi and q.hi.dr ~= true then return true end
  end
  return false
end

--- Per-frame bookkeeping of the link: whether this game is in, whether the pair is in sync and how long the two joint-save numbers differ.
function Coop:_link_frame()
  -- The Quest Log recap (FireRed/LeafGreen CONTINUE) is still the way in: its vars are an old scene's, the joint save number and
  -- the deliveries included, so this game is not in (and its new life waits) until the recap has loaded the real save back.
  local was_in = self.ingame
  self.ingame = self.box:u32("MAGIC") == mailbox.MAGIC and not self:_ql_replaying()
  -- The game was left (a reset): a story snapshot still waiting (a battle) was for it, and goes. One that arrives from here on, with
  -- this game at the title, is for the game loaded next (Coop:_apply_state) and is not sent twice.
  if was_in and not self.ingame then
    self.pending_state = nil
    for _, p in pairs(self.peers or {}) do p.state = nil end -- a trio keeps one per seat (lib/coop_trio.lua)
  end
  if self.ingame and self.life_due then self:_new_life() end
  if not self.ingame then self:_ms_tick(false, false) end -- a reset in a battle: the title has none on
  if self.trio then self:_trio_frame() end -- the single partner, and the joint numbers per seat
  if self.ingame and self.screen.saved == false and (self.last_n or 0) > 0 then self.screen.saved = true end -- a joint save made since
  local synced = self:_synced()
  if synced then
    self.clean = false
    local pn = int(self.peer_hi.n) or 0
    for _, s in ipairs(self.trio and self:_trio_present() or {}) do -- a trio: peer_hi is the nearest player's; any other counts too
      local n = self:_peer_n_of(s)
      if n ~= self:_n() then pn = n; break end
    end
    if not self.was_synced then self.differ_at, self.differ_told = nil, false end
    -- (an ending saved alone: the two save together as soon as both can, there is nothing for the players to do)
    if pn == self:_told_n() or self.trade.owed or self.end_due == self:_n() then
      self.differ_at = nil
      if self.end_due == self:_n() and pn > self:_n() then self.trade.owed = pn end -- the partner's own ending is the later one
    elseif not self.differ_told then
      -- the partner's number reads 0 for a moment when it follows the other's CONTINUE (its save variable is not read yet): the
      -- note is told only when the two numbers still differ a couple of seconds after they were synced
      self.differ_at = self.differ_at or self.frame
      if self.frame - self.differ_at >= 120 then
        self.differ_told = true
        self:event("saves_differ", { mine = self:_n(), theirs = pn }, "note.cp_differ", self:_n(), pn)
      end
    end
  end
  self.was_synced, self.synced = synced, synced
  if self.in_room and self.life then
    local dg = self.my_dg -- this game's run, once it started (Coop:_run_tick)
    -- a trio's "hi" says what this game has seen of each seat (ss), not of one partner (s)
    local ss = self.trio and self:_trio_ss() or nil
    local seen = ss and table.concat(ss, ",") or tostring(self.seen)
    local nm = self:_my_nm() -- this player's name, once it is chosen: the siblings' pages name the partner
    -- (the ending ends in a reset; a field with no script says nothing before it: FireRed's credits show maps like that)
    if self.end_told and self:_n() ~= self.end_told.n then self.end_told = nil end
    local n, top = self:_told_n(), self:_top_n()
    if self.end_told then top = math.max(top or 0, self.end_told.n) end
    local x = self.must_reload or self.trio and self:_trio_cp_leaving() or false
    local sp = solo.mode(self.save) == 2 -- this save last played its own story (lib/coop/own.lua)
    local key = table.concat({ self.life, seen, n, tostring(self.clean), tostring(self.ingame),
      tostring(x), dg and dg.value or "-", tostring(dg and dg.late), nm or "-", top or "-", tostring(sp) }, " ")
    if key ~= self.hi_key then
      self.hi_key = key
      self:send(self:_with_ident({ t = "hi", dr = true, l = self.life, s = (not ss) and self.seen or nil, ss = ss, n = n, c = self.clean,
        g = self.ingame, x = x, f = self.fresh_hi or nil, q = self.gift_last, dg = dg and dg.value or nil,
        dl = dg and dg.late or nil, nm = nm, m = top, ck = self.trio and self.cp_from or nil, sp = sp }))
      self.fresh_hi = false
      -- after the "hi" of a return (or of a partner who came back): what still waits for its `ga`, before anything new
      if self.ob.await_hi or self.ob.hold then self:_ob_flush() end
    end
    self:_story_clear_tick()
  end
  if not self.ingame or not loader.installed(self.env) then return end
  if self.marked ~= self.life then self.marked = self.life; build.mark_save(self.save) end -- the save layout
  self:_save_tick(synced)
  if self.bag_seen ~= self.life then self:_bag_tick() end
  local s = self.trade.s
  if self.must_reload and self.seen then
    if s and s.role == "W" then self.trade:poke("reload") elseif not s then self.trade:link("reload") end
  elseif self.seen and not synced then
    if not s and not self.cp_expect then self.trade:link("pause") end
  elseif s and s.role == "W" then
    self.trade:poke("go")
  end
end

--- Once per loaded game, on its first free moment in the field: the empty slots of this player's bag that an older version marked are
--- cleared (Save:mend_bag). Never while a story offer holds a copy of the bag to go back to (lib/coop/continue.lua).
function Coop:_bag_tick()
  if self.onward or self:_mid_frame() or self.save:moving() or not self:_cp_still() then return end
  self.bag_seen = self.life
  local n, why, odd = self.save:mend_bag()
  if n > 0 then self.env.log("bag: " .. n .. " empty slot(s) put right") end
  if why then self.env.log("bag: left as it is (" .. why .. ")") end
  if (odd or 0) > 0 then self.env.log("bag: " .. odd .. " item(s) with an impossible quantity, left as they are") end
end

-- The start menu's save (the save_message hook): with a partner, both games save at once.
-- when both games ask together (one controller playing both windows of one PC, where every window reads every pad) each
-- ask met a partner that was not free (its own save questions) or already asking, and both were refused, every time. Now the
-- game whose save message is up joins the partner's ask instead: it answers "sr" from its own message and saves on the "sg".
-- Both asking: the guest joins the host's. The partner's ask before this game's message: held up to SV_HOLD frames.
M.SV_HOLD = 180 -- frames a partner's ask waits while this game is not free (3 s: its own save questions reach the message)
-- frames a free trio game waits before it follows an ask, so that a crossing ask of a lower seat still reaches it (two
-- windows of one PC pressed together: the asks leave on the same frame and arrive within the network's jitter of each other;
-- with 80/30 ms latency the second ask was measured arriving more than 12 frames after the first, so 12 cancelled the save)
M.SV_GATHER = 36
local SV_READ = 3 -- frames a game's save status stays after its save, for the game's own dialog to read

--- whether a present seat other than this one, lower than `from`, could still be asking (its ask would lead)
---@param from integer? seat number
---@return boolean
function Coop:_sv_lower(from)
  if from == nil then return false end
  for _, s in ipairs(self:_trio_present()) do if s < from then return true end end
  return false
end

--- from: the seat whose ask this game joins (a trio: the ask's leader, the lowest seat leads; nil in a duo)
---@param msg table the partner's "sv" ask
---@param why string reason, for the log
---@param from integer? seat whose ask this game joins
function Coop:_save_join(msg, why, from)
  self:dbg("joint save: this game joins the partner's ask (" .. why .. ")")
  local old = self.native_save
  -- this game gave its own ask up; its gather goes too, so a late answer to it is dropped instead of cancelling for all
  if old and self.sv_lead and self.sv_lead.s == old.sid then self.sv_lead = nil end
  self.native_save = { sid = msg.s, n = int(msg.n) or self:_next_n(), state = "follow", lead = from, lone = self:_lone_parked(),
    until_ = self.frame + trade.REPLY_TIMEOUT }
  self:send({ t = "sr", s = msg.s })
end

--- A partner's ask goes to our script (the partner's save if this game is free, else "busy"). a trio remembers whose ask
--- that session follows (Coop:_sv_follows_lower)
---@param msg table the "sv" message
---@param from integer? sending seat
function Coop:_sv_follow(msg, from)
  self.trade:on_msg(msg)
  local s = self.trade.s
  self.sv_follow = self.trio and s and s.role == "S" and s.sid == msg.s and { s = msg.s, from = from } or nil
end

--- whether our script follows the ask of a seat lower than `from` (a trio)
---@param from integer? seat number
---@return boolean
function Coop:_sv_follows_lower(from)
  local f, s = self.sv_follow, self.trade.s
  return f ~= nil and s ~= nil and s.role == "S" and s.sid == f.s and from ~= nil and f.from ~= nil and from > f.from
end

--- Per-frame joint-save machine: pauses this game while the partner saves, asks the partner when this player saves and ends the pause.
---@param synced boolean whether the pair is in sync
function Coop:_save_tick(synced)
  local box, SV = self.box, mailbox.SV
  local paired = self.seen and 1 or 0
  if box:u8("SV_PAIRED") ~= paired then box:set_u8("SV_PAIRED", paired) end
  local st, ns = box:u8("SV_STATE"), self.native_save
  local lone = self:_lone_parked() -- the ending won alone (lib/coop/pick.lua) is parked: it asks as the save message does
  if lone or ns and ns.lone then st = lone and SV.ASK or SV.IDLE end
  local held = self.sv_held
  -- (a trio's gather, is not cut short by this game being free: that is what it waits in)
  if held and (ns or st == SV.ASK or self.frame >= held.until_ or not held.gather and self:_free_for_pair()) then
    self.sv_held = nil
    -- the partner asked while this game was still in its own save questions (one controller plays both windows): it joins
    if not ns and st == SV.ASK and synced and not self.peer_silent then return self:_save_join(held.msg, "held", held.from) end
    self:_sv_follow(held.msg, held.from) -- as if it came now: the partner's save in our script if this game is free, else "busy"
  end
  if not ns then
    -- START > SAVE with nobody paired: the game saved by itself (SV_PAIRED 0), so this game is newer than the pair's checkpoints
    -- The game's status is left as it wrote it (the game and the bench read it after a save): sv_alone marks the 1 as counted
    if st == SV.IDLE then
      if self.env.mem.read16(A.gSaveAttemptStatus) ~= 1 then
        self.sv_alone, self.sv_stale = nil, nil
      elseif self.end_n then -- the ending saved by itself, with the number every game took at its door (Coop:_ending_starts)
        self.trade:saved(self.end_n)
        local p = self:_save_pair()
        if p then self.cp:set_back(p, nil) end
        self.env.log("joint save " .. self.end_n .. " (the ending)")
        if self.end_alone then self:send({ t = "sd", n = self.end_n, q = self:_qin() }) end
        self.end_n, self.end_alone, self.sv_alone = nil, nil, true
      elseif self.seen then
        -- paired and no save running: an old 1, cleared so a later save alone shows. Not before the game has read it: FireRed's save
        -- dialog picks "saved" or "save error" from this status on the frame after the save, so a 1 cleared at once showed the error
        self.sv_stale = self.sv_stale or self.frame
        if self.frame - self.sv_stale >= SV_READ then self.env.mem.write16(A.gSaveAttemptStatus, 0) end
      elseif not self.sv_alone then
        self.sv_alone = true
        self.trade:saved(self:_n(), true)
        if self.cp then
          self.cp:mark_alone()
          self.env.log("native save made alone")
        end
      end
    end
    if st ~= SV.ASK then return end
    if lone and self.frame < self.lone_end.ask then return end
    if synced and not self.peer_silent and not self.trade:busy() then
      ns = { sid = math.random(1, 0x7FFFFFFF), n = self:_next_n(), state = "ask", lone = lone,
        until_ = self.frame + trade.OPEN_TIMEOUT + trade.REPLY_TIMEOUT }
      self.native_save = ns
      self:send({ t = "sv", s = ns.sid, n = ns.n })
    elseif not lone then
      box:set_u8("SV_STATE", SV.CANCEL)
      self:notify(say("note.save_needs_partner"))
    end
    return
  end
  if ns.state == "ask" or ns.state == "follow" then
    local a, lead = ns.answer, ns.state == "ask"
    if st ~= SV.ASK then -- B on the message
      self.native_save = nil
      self:send({ t = "sx", s = ns.sid, why = "cancel" })
    elseif a and a.t == (lead and "sr" or "sg") then -- the partner's game waits (our script, or its own save message): both save now
      if lead then self:send({ t = "sg", s = ns.sid }) end
      if ns.lone then
        self.native_save = nil
        return self:_lone_go(ns.n)
      end
      self:_set_n(ns.n)
      self.env.mem.write16(A.gSaveAttemptStatus, 0)
      box:set_u8("SV_STATE", SV.GO)
      ns.state = "go"
    elseif a or self.frame >= ns.until_ or not synced then
      if not ns.lone then box:set_u8("SV_STATE", SV.CANCEL) end
      self.native_save = nil
      if not a then
        self:send({ t = "sx", s = ns.sid, why = "timeout" })
        if not lead then self.trade.owed = ns.n end -- the "sg" may be what got lost: the partner has saved then (Trade:tick)
      end
      if ns.lone then self.lone_end.ask = self.frame + M.LONE_AGAIN return end -- asked again, up to M.LONE_WAIT
      self:dbg("joint save not possible: " .. (a and "the partner said " .. tostring(a.why) or synced and "no answer" or "not synced"))
      -- why nothing was saved, as far as this game knows it ("busy": no more than that)
      local reason, note = "busy", "note.save_partner_cant"
      if a then
        if a.why == "busy" then reason, note = "partner_busy", "note.save_partner_busy" end
      elseif self.seen and not self.partner_present then
        reason, note = "lost", "note.save_lost"
      elseif self.peer_silent or self.frame >= ns.until_ then
        reason, note = "no_answer", "note.save_no_answer"
      end
      self:event("not_possible", { op = "save", why = reason }, note)
    end
  elseif st ~= SV.GO then -- the native save ran
    self.native_save = nil
    -- the status stays: the game reads it after the save (the idle branch above clears it later, once the game has read it)
    if self.env.mem.read16(A.gSaveAttemptStatus) == 1 then self:_saved(ns.n) end
  end
end
