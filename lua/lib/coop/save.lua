-- SPDX-License-Identifier: GPL-3.0-or-later

-- The joint save: the counters that tell both games which save they share, the pause when one player saves, and the return to the
-- last joint save when a game starts from an older one.
local syms = require("data.symbols")
local mailbox = require("lib.mailbox")
local loader = require("lib.loader")
local trade = require("lib.trade")
local policy = require("lib.flagpolicy")
local build = require("lib.build")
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

--- The id of the last partner delivery given in this game.
---@return integer
function Coop:_qin() return self.save:var(M.QIN_VAR) or 0 end

--- A partner delivery was given in this game: its id goes into the game, so the next joint save says it is in
---@param g table the delivery that was applied
function Coop:_applied(g)
  local id = g and g.msg and int(g.msg.id)
  if id then self.save:write_var(M.QIN_VAR, id) end
end

--- A joint save: its number goes into the game
---@param n integer
function Coop:_set_n(n) self.save:write_var(M.SAVE_VAR, n) end

--- A joint save with number n was made: tells the partner and takes a checkpoint.
---@param n integer
function Coop:_saved(n)
  self.env.log("joint save " .. n)
  self:send({ t = "sd", n = n, q = self:_qin() })
  self:_cp_due("save")
end

--- A game was loaded (or started): a new life. Whatever this game had in memory from its previous life never happened.
function Coop:_new_life()
  self.life = string.format("%08x", math.random(0, 0x7FFFFFFF))
  self.ingame = true
  self.clean, self.must_reload, self.fresh_hi, self.hi_key = true, false, true, nil
  self.gift_q, self.fx_q, self.gift_last, self.native_save, self.sv_held = {}, {}, self:_qin(), nil, nil
  self.lend = nil -- a reserve's lend of the previous life (its `rb` comes again if it is after this save)
  self.trade:prune(self:_n())
  self.snap, self.rb_told = nil, nil -- a scene of another game
  self.npcs:healed() -- a load: copies saved with our movement types get their own back
  self:_trio_new_life()
end

--- The partner's "hi" (its game life, joint-save number and flags) arrived: notes it and, when the partner reloaded an older save, marks this game to go back too.
---@param h table the "hi" message
function Coop:_on_hi(h)
  local l = type(h.l) == "string" and h.l
  if not l then return end
  self.cp_peer_life = l
  local x = self.cp_expect -- both games are loading a checkpoint: the partner's new game is not a return to a joint save
  if x and x.armed and h.f == true then x.peer = true end
  -- the partner's game was loaded again while this one went on from the same joint save: this one goes back too
  if not x and self.seen and self.seen ~= l and not self.clean and self.ingame and self:_n() > 0 then
    if not self.must_reload then self:notify(say("note.cp_peer_back")) end
    self.must_reload = true
  end
  self.seen, self.peer_hi = l, h
  self.peer_n = int(h.n) or self.peer_n
  if h.f == true then -- what they sent after the save they loaded never happened
    local n, keep = int(h.n) or 0, {}
    for _, g in ipairs(self.gift_q) do
      if not (g.msg and int(g.msg.b) and g.msg.b >= n) then keep[#keep + 1] = g end
    end
    self.gift_q = keep
  end
end

--- Together and at the same point: both games in, neither about to go back to a joint save
---@return boolean
function Coop:_synced()
  if self.trio then return self:_trio_synced() end -- with every present seat
  local h = self.peer_hi
  if not (h and self.in_room and self.partner_present and self.ingame and h.g == true) then return false end
  if self.must_reload or h.x == true then return false end
  -- they have not seen this life yet and will go back themselves
  return not (h.s ~= nil and h.s ~= self.life and h.c ~= true and (int(h.n) or 0) > 0)
end

--- Per-frame bookkeeping of the link: whether this game is in, whether the pair is in sync and how long the two joint-save numbers differ.
function Coop:_link_frame()
  self.ingame = self.box:u32("MAGIC") == mailbox.MAGIC
  if self.trio then self:_trio_frame() end -- the single partner, and the joint numbers per seat
  if self.ingame and self.screen.saved == false and (self.last_n or 0) > 0 then self.screen.saved = true end -- a joint save made since
  local synced = self:_synced()
  if synced then
    self.clean = false
    local pn = int(self.peer_hi.n) or 0
    if not self.was_synced then self.differ_at, self.differ_told = nil, false end
    if pn == self:_n() then
      self.differ_at = nil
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
    local key = table.concat({ self.life, seen, self:_n(), tostring(self.clean), tostring(self.ingame),
      tostring(self.must_reload), dg and dg.value or "-", tostring(dg and dg.late), nm or "-" }, " ")
    if key ~= self.hi_key then
      self.hi_key = key
      self:send(self:_with_ident({ t = "hi", l = self.life, s = (not ss) and self.seen or nil, ss = ss, n = self:_n(), c = self.clean,
        g = self.ingame, x = self.must_reload, f = self.fresh_hi or nil, q = self.gift_last, dg = dg and dg.value or nil,
        dl = dg and dg.late or nil, nm = nm }))
      self.fresh_hi = false
    end
  end
  if not self.ingame or not loader.installed(self.env) then return end
  if self.marked ~= self.life then self.marked = self.life; build.mark_save(self.save) end -- the save layout
  self:_save_tick(synced)
  local s = self.trade.s
  if self.must_reload and self.seen then
    if s and s.role == "W" then self.trade:poke("reload") elseif not s then self.trade:link("reload") end
  elseif self.seen and not synced then
    if not s and not self.cp_expect then self.trade:link("pause") end
  elseif s and s.role == "W" then
    self.trade:poke("go")
  end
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
  self.native_save = { sid = msg.s, n = int(msg.n) or math.max(self:_n(), self.peer_n) + 1, state = "follow", lead = from,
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
      elseif self.seen then
        -- paired and no save running: an old 1, cleared so a later save alone shows. Not before the game has read it: FireRed's save
        -- dialog picks "saved" or "save error" from this status on the frame after the save, so a 1 cleared at once showed the error
        self.sv_stale = self.sv_stale or self.frame
        if self.frame - self.sv_stale >= SV_READ then self.env.mem.write16(A.gSaveAttemptStatus, 0) end
      elseif not self.sv_alone then
        self.sv_alone = true
        if self.cp then
          self.cp:mark_alone()
          self.env.log("native save made alone")
        end
      end
    end
    if st ~= SV.ASK then return end
    if synced and not self.peer_silent and not self.trade:busy() then
      ns = { sid = math.random(1, 0x7FFFFFFF), n = math.max(self:_n(), self.peer_n) + 1, state = "ask",
        until_ = self.frame + trade.OPEN_TIMEOUT + trade.REPLY_TIMEOUT }
      self.native_save = ns
      self:send({ t = "sv", s = ns.sid, n = ns.n })
    else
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
      self:_set_n(ns.n)
      self.env.mem.write16(A.gSaveAttemptStatus, 0)
      box:set_u8("SV_STATE", SV.GO)
      if lead then self:send({ t = "sg", s = ns.sid }) end
      ns.state = "go"
    elseif a or self.frame >= ns.until_ or not synced then
      box:set_u8("SV_STATE", SV.CANCEL)
      self.native_save = nil
      if not a then self:send({ t = "sx", s = ns.sid, why = "timeout" }) end
      self:dbg("joint save not possible: " .. (a and "the partner said " .. tostring(a.why) or synced and "no answer" or "not synced"))
      self:event("not_possible", { op = "save", why = "busy" }, "note.save_partner_cant")
    end
  elseif st ~= SV.GO then -- the native save ran
    self.native_save = nil
    -- the status stays: the game reads it after the save (the idle branch above clears it later, once the game has read it)
    if self.env.mem.read16(A.gSaveAttemptStatus) == 1 then self:_saved(ns.n) end
  end
end
