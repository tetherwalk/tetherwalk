-- SPDX-License-Identifier: GPL-3.0-or-later

-- The trio paths of lib/coop.lua, the Lua peers core. A trio room (relay v3, `create
-- {n:3}`, docs/protocol.md "Trio rooms") has seats 0 (the host), 1 and 2; every message that reaches this game says who sent it
-- (`from`), and what this game sends goes to both others unless it names one (`to`). This file keeps one record per other seat
-- (lib/peers.lua) and derives from them the single partner the duo code reads (remote, peer_hi, seen, peer_n, partner_present,
-- peer_bad): the duo paths run unchanged in a pair room, where none of this is called (every entry point checks self.trio).
--
-- What each message class does here (lib/peers.lua M.CLASSES):
--   broadcast  goes to both; a receiver keeps it per seat where it is state (pos, ac) and as today otherwise.
--   addressed  goes to the counterpart of the exchange (Coop:_trio_out): the seat its session id names, else the ally (the seat of
--              the pairwise exchange under way), else the nearest present seat. gf with no `to` goes to both (today's deliveries).
--   barrier    all present seats: the joint save (one coordinator, the others follow: the two present save while one is away),
--              the checkpoints (the host coordinates the guests), the join merge (one pass over every state), the life rule (per peer).
local peers = require("lib.peers")
local flagsync = require("lib.flagsync")
local together = require("lib.together")
local checkpoint = require("lib.checkpoint")
local build = require("lib.build")
local tune = require("lib.tune")
local invite = require("lib.invite")
local partner = require("lib.partner")
local art = require("lib.art")
local A = require("data.symbols").addr
local policy = require("lib.flagpolicy")
local reunite = require("lib.reunite")
local guide = require("lib.guide")
local watch = require("lib.watch")
local K = require("data.symbols").const

local FIGHT_NOTE_AFTER = 180 -- frames the other two have fought before the third is told (their lend of its Pokemon comes first)
local LEFT_WAIT = 600 -- frames a game that is to load its partners' checkpoint says so (Coop:_trio_cp_leaving)
local SID_CAP = 64 -- session ids remembered (sid -> seat); a full table starts again (a session lives a few seconds)
local BAD_RANK = { build = 1, cfg = 2, rom = 3 }

return function(Coop, D)
  local int, say = D.int, D.say
  local CP_TYPES, CP_THROUGH = D.CP_TYPES, D.CP_THROUGH

  local function remember(t, k, v, self, count)
    if k == nil then return end
    if t[k] == nil then
      self[count] = (self[count] or 0) + 1
      if self[count] > SID_CAP then
        for key in pairs(t) do t[key] = nil end
        self[count] = 1
      end
    end
    t[k] = v
  end

  --- The seats present that this game plays with (a refused one, another ROM or run, is left out of every agreement).
  ---@return integer[] seats
  function Coop:_trio_present() return peers.present(self.peers, self.seat, true) end

  -- ---- the room ------------------------------------------------------------------------------------------------------------

  --- "joined": a trio room keeps its peers over a rejoin of the same room and seat (what each one last was, its life and the joint
  --- save numbers when together, survive a dropped connection); anything else starts them again.
  ---@param msg table the relay's "joined" message
  function Coop:_trio_joined(msg)
    self.trio = msg.n == 3
    self.screen:room_joined(self.trio)
    if not self.trio then self.peers, self.seat, self.story_players = nil, nil, nil; self.trade:room(); return end
    local seat = int(msg.seat)
    if not peers.valid_seat(seat) then seat = self.is_host and peers.HOST_SEAT or 1 end
    if not self.peers or self.peers_room ~= msg.room or self.seat ~= seat then self.peers, self.story_players = peers.table(), nil end
    self.seat, self.peers_room = seat, msg.room
    for s = 0, peers.SEATS - 1 do self.peers[s].present = false end
    self.trade:room() -- its journal of exchanges is a room of three's
  end

  --- The relay's `trio` news (after every join and leave): who is in the room.
  ---@param msg table
  function Coop:_trio_news(msg)
    if not self.peers or type(msg.seats) ~= "table" then return end
    for s = 0, peers.SEATS - 1 do
      if s ~= self.seat then
        local p, on = self.peers[s], msg.seats[s + 1] == true
        if on and not p.present then
          p.present, p.last = true, self.frame
        elseif not on and p.present then
          self:_trio_left(s, msg.why == "quit" and int(msg.who) == s)
        end
      end
    end
    self:_trio_aggregate()
  end

  --- This game's hello to one seat only (a newcomer): what the others already have does not go to them again.
  ---@param s integer the seat
  function Coop:_trio_hello(s)
    self.hello_to = s
    self:_hello()
    self.hello_to = nil
  end

  --- A seat joined the room: it counts as present and gets this game's hello.
  ---@param msg table the relay's "peer_joined" message
  function Coop:_trio_peer_joined(msg)
    local s = int(msg.seat)
    if not peers.valid_seat(s) or s == self.seat or not self.peers then return end
    local p = self.peers[s]
    if not self.partner_present then self.story_apart = true end
    p.present, p.last = true, self.frame
    if p.rd then p.rd.stale = true end -- it may have played on while away
    p.clear = nil -- and the host has to name it again
    p.said, p.two, p.wait = nil, nil, nil -- the game in that seat tells who it is
    self:_lang_apply()
    self.sync:met(s)
    self:_pp_reset(s)
    self:_away_drop(s)
    p.ff = nil -- it tells its own again; an older build never does
    self:_x_seat_reset(s)
    self.last_peer = self.frame
    self:_trio_aggregate()
    self:notify(say("note.seat_joined", say("note.player", s + 1)))
    self.last_sent = nil
    self:_trio_hello(s)
    self:_rc_joined(s) -- the choice that waited for it goes again
  end

  --- A seat left the room (`quit`: on purpose, nothing of it is kept). What was under way with it ends; the two still here go on.
  ---@param s integer
  ---@param quit? boolean
  function Coop:_trio_left(s, quit)
    local p = self.peers and self.peers[s]
    if not p then return end
    local was = p.present
    self:_bpk_left(s) -- a drop cancels the trainer pick
    self.sync:cut()
    p.present, p.remote, p.hi, p.state, p.pc, p.old_at = false, nil, nil, nil, nil, nil
    self.npcs:partner_at(s)
    self:_pieces_drop(s)
    p.bad, p.bbad, p.dg, p.b, p.bn, p.said, p.two, p.wait = nil, nil, nil, nil, nil, nil, nil, nil
    p.tells, p.clear = nil, nil
    if quit then p.marks = nil end
    if quit and self.lg_seats then self.lg_seats[s] = nil end
    p.bb = nil -- docs/protocol.md: a seat's bb is cleared by its peer_left
    p.ff = nil
    self:_x_seat_reset(s)
    self:_away_drop(s)
    self:_bz_drop(s)
    if self.is_host then -- a request does not outlive its asker (a request's id carries the seat)
      for i = #self.reqs, 1, -1 do
        if self.reqs[i].id % peers.SEATS == s then table.remove(self.reqs, i) end
      end
    end
    if self.ls_in and self.ls_in.from == s then self.ls_in = nil end -- its scene request goes with it
    if self.bs_peer then self.bs_peer[s] = nil end -- and its battle: whoever takes the seat sends its own
    if self.watching == s then self:watch_stop() end
    if self.cp_req and self.cp_req.from == s then self.cp_req, self.cp_rev = nil, self.cp_rev + 1 end -- nobody left to answer
    if quit then self.challenge:forget(s) end
    if quit then self:_ob_drop(function(it) return it.to == s end, "its receiver left the room", true) end
    self:_rc_left(s, quit) -- a reserve's drop holds the battle (`bw` away), its quit hands its Pokémon to the beaten fighter
    if quit then p.seen, p.with, p.n, p.cp_life, p.rd, p.sc = nil, nil, 0, nil, nil, nil end
    if quit then self:_claims_drop(s) end
    if s == peers.HOST_SEAT and quit then -- the host left for good: this guest's own settings apply again
      self.host_rules, self.reqs, self.mine, self.lock_batch = nil, {}, {}, nil
    elseif s == peers.HOST_SEAT and self.seat ~= s then
      self.reqs, self.mine = {}, {} -- the host's connection dropped: a request or its answer is lost with it (as in a duo)
    end
    self.rules_rev = self.rules_rev + 1
    -- the joint save it had not answered yet: cancelled for all (it is asked again with the two still here)
    local g = self.sv_lead
    if g and g.need[s] and not g.got[s] then self:_trio_save_cancel(g.s, "left") end
    -- a save it coordinated that this game follows, or a trade with it
    local ts = self.trade.s
    if ts and (self.sv_from[ts.sid] == s or self.sid_seat[ts.sid] == s) then self.trade:lost() end
    self:_pp_reset(s)
    if self.is_host then self:_trio_cp_gone(s) end
    local ally = self.ally == s
    if ally then self.ally = nil end
    self:_trio_aggregate()
    if not self.partner_present then -- the duo's pairwise state (a trio makes it per seat)
      self.peer_sc = nil
      self.screen.want, self.screen.peer, self.screen.peer_auto, self.screen.at = nil, nil, nil, {}
      self.screen:partner_left()
      self.invite_out, self.invite_in, self.invite_next = nil, nil, nil
      if self.cp_req then self.cp_req, self.cp_rev = nil, self.cp_rev + 1 end -- nobody left to answer, as with two
      self.follow, self.lead, self.follow_in = nil, nil, nil
    else
      self:_trio_seat_gone(s)
    end
    -- two languages, decided again without that seat (lib/coop/langs.lua): off once alone
    self:_lang_apply()
    if was then self:notify(say(quit and "note.seat_left" or "note.seat_lost", say("note.player", s + 1))) end
    if ally or not self.partner_present then
      self:_pair_lost("the partner has disconnected", nil, nil, not quit and "note.pair_cancelled_lost" or nil)
    end
  end

  --- Seat `s` left and another stays: of the screens, the invitations and the crossings only what was that seat's goes.
  ---@param s integer
  function Coop:_trio_seat_gone(s)
    self.screen:seat_left(s)
    local i = self.invite_in
    if i and i.also and (i.from == s or i.also.from == s) then -- two asked about the same moment: the one who stays still does
      if i.from == s then i.s, i.from = i.also.s, i.also.from end
      i.also = nil
    elseif i and i.from == s then
      self.invite_in = nil
    end
    if self.invite_next and self.invite_next.from == s then self.invite_next = nil end
    local o = self.invite_out
    if o and o.need and o.need[s] then -- the invitation goes on with those left; their Go may be all that was missing
      o.need[s] = nil
      if not next(o.need) then
        self.invite_out = nil
      elseif not o.ok then
        local all = true
        for f in pairs(o.need) do all = all and o.oks[f] == true end
        -- not told as accepted ("Go on!"): the story still waits for the one who left (_trio_gate), only a press says so
        if all then o.ok = true end
      end
    end
    if self.follow_in and self.follow_in.from == s then self.follow_in = nil end
    local l = self.lead
    if l and l.seats then
      l.seats[s] = nil
      if not next(l.seats) then self.follow, self.lead = nil, nil end
    end
  end

  --- The connection to the relay dropped: nobody is in the room for this game; what each peer was (its life, the joint numbers
  --- when together) is kept for the rejoin.
  function Coop:_trio_lost()
    if not self.peers then return end
    self:_bpk_left(nil)
    local here = self:_trio_present()
    for s = 0, peers.SEATS - 1 do
      local p = self.peers[s]
      p.present, p.remote, p.hi, p.state, p.pc, p.old_at = false, nil, nil, nil, nil, nil
      p.bad, p.bbad, p.dg, p.b, p.bn, p.said, p.two, p.wait = nil, nil, nil, nil, nil, nil, nil, nil
      p.bb, p.rd, p.tells, p.clear = nil, nil, nil, nil
    end
    self.story_clear = nil
    self.sv_lead, self.ally = nil, nil
    self.bb_key = nil
    -- this game's own connection is gone: a choice asked of it may be settled meanwhile, and that word would not reach it
    -- (the beaten fighter asks again when it is back and still wants one)
    self.rc_req, self.rc_bw = nil, nil
    -- a checkpoint's take or load does not wait for them, as when they are the ones cut off: back in the room, that wait would hide
    -- from this game that a partner went back to its save meanwhile (Coop:_trio_on_hi)
    if self.is_host then for _, s in ipairs(here) do self:_trio_cp_gone(s) end end
  end

  -- ---- the single partner the duo code reads -------------------------------------------------------------------------------

  --- The achievements' clean/assisted bit of the others: assisted when either is, unknown while either present one is unknown.
  ---@return boolean? assisted
  function Coop:_trio_pc()
    local out = nil
    for _, s in ipairs(self:_trio_present()) do
      local c = self.peers[s].pc
      if c == nil then return nil end
      out = math.max(out or 0, c)
    end
    return out
  end

  function Coop:_trio_aggregate()
    local ps, me = self.peers, self.seat
    if not ps then return end
    local pres = peers.present(ps, me)
    self.partner_present = #pres > 0
    -- the build and ROM: the worst of the present seats (checkpoints need every game of the trio on one build)
    local worst, ws, rank = nil, nil, 0
    for _, s in ipairs(pres) do
      local b = ps[s].bad
      if b and not ps[s].wait and BAD_RANK[b] > rank then worst, ws, rank = b, s, BAD_RANK[b] end
    end
    local main = peers.nearest(ps, me, self.trio_pos)
    local tell = ws or main
    self.peer_b, self.peer_bn, self.peer_bbad = tell and ps[tell].b, tell and ps[tell].bn, tell and ps[tell].bbad
    self.peer_dg = tell and ps[tell].dg or nil -- the status line's and the log's (a guest's digest is its host's: Coop:_digest_write)
    if worst ~= self.peer_bad then self:_set_peer_bad(worst, tell and ps[tell].r) end
    self.remote = (main and not self.peer_silent) and ps[main].remote or nil
    self.peer_hi = main and ps[main].hi or nil
    local n = 0
    for _, s in ipairs(self:_trio_present()) do n = math.max(n, ps[s].n or 0) end
    self.peer_n = n
    local seen = nil -- paired: any seat seen since this game's pair began, present or away
    for s = 0, peers.SEATS - 1 do
      if s ~= me and ps[s].seen then seen = ps[s].seen; break end
    end
    self.seen = seen
    self.x.pc = self:_trio_pc()
  end

  --- The seat a pairwise exchange goes to when nothing names one: the ally while it is here, else the nearest present seat.
  ---@return integer? seat
  function Coop:_trio_counterpart()
    if self.ally and self.peers[self.ally].present then return self.ally end
    return peers.nearest(self.peers, self.seat, self.trio_pos)
  end

  --- A pair battle, a request for one or a trade under way pins the ally: the other seat's messages never take it over.
  ---@return boolean
  function Coop:_trio_pinned()
    return self.pair:busy() or self.pb_request ~= nil or self.trade.s ~= nil
  end

  --- Makes seat `s` the ally unless the current one is pinned and still here.
  ---@param s integer
  function Coop:_trio_set_ally(s)
    if self.ally == nil or not self:_trio_pinned() or not self.peers[self.ally].present then self.ally = s end
  end

  --- The partners' seats: those here, and all of them (nil in a room of two: no seat to name).
  ---@return integer[]? here
  ---@return integer[]? all
  function Coop:_trio_seats()
    if not (self.trio and self.peers) then return nil end
    local here, all = {}, {}
    for s, p in pairs(self.peers) do
      all[#all + 1] = s
      if p.present then here[#here + 1] = s end
    end
    return here, all
  end

  --- The player talked to a ghost (the stub's TR_TALK says which): the exchange that follows is with that seat.
  ---@param slot integer the ghost's slot, 1 or 2
  function Coop:_trio_talked(slot)
    if not (self.trio and self.peers and self.seat) or self:_trio_pinned() then return end
    local s = peers.ghost_seat(self.seat, slot)
    if s and self.peers[s].present then self.ally = s end
  end

  -- ---- what goes out -------------------------------------------------------------------------------------------------------

  --- Coop:send's trio step: where `msg` goes (`to`), by class. Returns msg, or a copy with `to`.
  ---@param msg table
  ---@return table
  function Coop:_trio_out(msg)
    local t = msg.t
    if peers.RELAY[t] or msg.to ~= nil or msg.echo ~= nil then return msg end
    local host = self.seat == peers.HOST_SEAT
    local to, id
    if peers.TO_HOST[t] and not host then
      to = peers.HOST_SEAT
    elseif (t == "sr" or t == "sx") and msg.s ~= nil and self.sv_from[msg.s] ~= nil then
      to = self.sv_from[msg.s] -- a follower answers the coordinator of that save
    elseif t == "kz" then
      to = self.cp_kw_from
    elseif t == "ra" then
      if not host then to = peers.HOST_SEAT
      elseif int(msg.id) then to, id = msg.id % peers.SEATS, msg.id // peers.SEATS end -- as numbered on the way in
    elseif t == "rq" then
      to = nil -- the host's own request (a locked rule) asks both guests; the first answer decides until the host's own rule answers
    elseif peers.CLASSES[t] == "addressed" and not peers.route_both(msg) then
      to = (msg.s ~= nil and self.sid_seat[msg.s]) or self.hello_to or self:_trio_counterpart()
      if to ~= nil then
        remember(self.sid_seat, msg.s, to, self, "sid_n")
        self:_trio_set_ally(to)
      end
    elseif self.hello_to then
      to = self.hello_to
    end
    if t == "sv" then -- this game coordinates a joint save: every present seat must be ready ("sr") before the go
      self.sv_lead = peers.gather(msg.s, self:_trio_present())
    elseif (t == "sg" or t == "sx") and self.sv_lead and self.sv_lead.s == msg.s then
      self.sv_lead = nil
    end
    if to == nil then return msg end
    local m = {}
    for k, v in pairs(msg) do m[k] = v end
    m.to, m.id = to, id or m.id
    return m
  end

  -- The coordinator cancels its joint save sid: the followers let go ("sx") and this game's own wait ends
  function Coop:_trio_save_cancel(sid, why)
    local m = { t = "sx", s = sid, why = why }
    self:send(m)
    local ns, ts = self.native_save, self.trade.s
    if ns and ns.sid == sid then ns.answer = m
    elseif ts and ts.sid == sid then self.trade:on_msg(m) end
  end

  -- ---- what comes in -------------------------------------------------------------------------------------------------------

  --- The first step for a message of another game: its seat, its build and ROM, a load under way. Returns drop (true: nothing more
  --- is done with it) and the seat.
  ---@param t string the message type
  ---@param msg table
  ---@return boolean drop
  ---@return integer? seat
  function Coop:_trio_from(t, msg)
    local f = int(msg.from)
    if not (self.peers and peers.valid_seat(f)) or f == self.seat then return true end
    local p = self.peers[f]
    p.last = self.frame
    if D.IDENT[t] then self:_trio_ident(msg, f) end
    if peers.refused(p) then return true end
    -- a load under way: what a seat's game sent before its new game's first "hi" is from the game being replaced
    local x = self.cp_expect
    if x and not x.peer and not (x.got and x.got[f]) and not CP_THROUGH[t] and not CP_TYPES[t] then
      if t == "tq" then self:send({ t = "tn", s = msg.s, why = "busy", to = f }) end -- its player is told, not left waiting
      return true
    end
    return false, f
  end

  function Coop:_trio_cfg(b)
    local a = self.my_dg
    return a ~= nil and b ~= nil and not a.late and not b.late and a.value ~= b.value
  end

  --- Weighs seat `f`'s build, ROM and run (the identity in its hello) against this game's, as Coop:_peer_ident does for a pair.
  ---@param msg table
  ---@param f integer the seat
  function Coop:_trio_ident(msg, f)
    local p = self.peers[f]
    if msg.t == "hi" then
      local v = int(msg.dg)
      p.dg = v and v >= 0 and v <= 0xFFFFFFFF and { value = v, late = msg.dl == true } or nil
    end
    local was = p.bad
    p.said = { b = msg.b, r = msg.r, rc = msg.rc, lg = msg.lg }
    self:_lang_apply(f) -- two languages is decided first, from every seat's word
    local bn = math.tointeger(msg.bn)
    if bn ~= p.bn then p.bn = bn; self.cp_rev = self.cp_rev + 1 end
    self:_trio_weigh(f)
    self:_trio_aggregate()
    -- the first "hi" after a refusal ended: this game says hello to that seat again (what it sent then was dropped)
    if (was == "cfg" or was == "rom") and p.bad ~= "rom" and p.bad ~= "cfg" and msg.t == "hi" then self:_trio_hello(f) end
  end

  --- What seat `f` is to this game, from the identity it told last (Coop:_peer_weigh is the duo's).
  ---@param f integer the seat
  function Coop:_trio_weigh(f)
    local p = self.peers[f]
    local said, mine = p.said, self.build_key or build.key()
    local other = self:_rom_differs(said)
    local two = p.two -- in the room's two languages (Coop:_lang_trio): the same file or another one
    local out = self.lg_on and not two -- a third outside them: refused, and nothing of its build holds the pair back
    if two == "other" then p.b = mine else p.b = said.b end
    p.r = type(said.r) == "string" and said.r or said.rc
    p.bbad = not out and p.b ~= mine and "build" or nil
    local bad
    if out or (other and not two) then bad = "rom" elseif self:_trio_cfg(p.dg) then bad = "cfg" else bad = p.bbad end
    if (bad == "rom" or bad == "cfg") and p.bad ~= bad then p.remote, p.hi, p.seen, p.with, p.state = nil, nil, nil, nil, nil end
    if bad == "rom" and p.bad ~= "rom" then self:_trio_cannot(f) end
    p.bad = bad
  end

  --- Seat `f` cannot play with this game any more (two languages): what was under way with it ends.
  ---@param f integer
  function Coop:_trio_cannot(f)
    local ts = self.trade.s
    if ts and (self.sv_from[ts.sid] == f or self.sid_seat[ts.sid] == f) then self.trade:lost() end
    if self.ally ~= f then return end
    self.ally = nil
    self:_pair_lost("the partner cannot play on")
  end

  --- This game's run changed (Coop:_peer_recheck): every seat's digest is weighed again.
  function Coop:_trio_recheck()
    for _, s in ipairs(peers.present(self.peers, self.seat)) do
      local p = self.peers[s]
      if p.bad ~= "rom" and p.dg then
        local b = self:_trio_cfg(p.dg) and "cfg" or p.bbad
        if b == "cfg" and p.bad ~= "cfg" then p.remote, p.hi, p.seen, p.with, p.state = nil, nil, nil, nil, nil end
        p.bad = b
      end
    end
    self:_trio_aggregate()
  end

  --- The trio's own handling of a message from seat `f`. Returns true when nothing else is done with it.
  ---@param t string the message type
  ---@param msg table
  ---@param f integer the sender's seat
  ---@return boolean? handled
  function Coop:_trio_handle(t, msg, f)
    local p = self.peers[f]
    if t == "pos" then
      local g, m, x, y, d = int(msg.g), int(msg.m), int(msg.x), int(msg.y), int(msg.d)
      if g and m and x and y and d then
        self.npcs:partner_at(f, g, m)
        local prev = p.remote
        p.remote = { group = g, map = m, x = x, y = y, dir = d, elev = int(msg.e) or 3, gender = int(msg.s) == 1 and 1 or 0,
          var = art.variant_of(int(msg.v) or 0), -- bike, surf, dive: see Coop:_trio_looks
          fol = int(msg.f),
          tone = int(msg.k), clothes = int(msg.c), hair = int(msg.h), -- their look (lib/skin.lua)
          side = (int(msg.ss) == 0 or int(msg.ss) == 1) and int(msg.ss) or nil }
        p.remote.trail = partner.trail(prev, p.remote, self.geo_rel)
        p.steps = partner.take_step(p.steps, msg.ma, g, m) -- That seat's steps, replayed by its ghost (GQ1/GQ2)
        local a = type(msg.a) == "table" and msg.a
        if a and int(a[1]) and int(a[2]) and int(a[3]) and int(a[4]) then
          p.remote.anchor = { group = a[1], map = a[2], x = a[3], y = a[4] }
        end
      end
      self:_trio_aggregate()
      return true
    elseif t == "state" then -- the join merge weighs every seat's state in one pass (Coop:_trio_apply_states)
      if p.hi and p.hi.x == true then return true end -- its game is one it has to throw away (Coop:_trio_on_hi)
      self:_rb_heard(msg, f)
      p.state = msg
      p.tells = int(msg.r) ~= nil -- its build tells its story again when another's differs
      self.pending_state = msg
      self.sync:open(f, true)
      self.last_sent = nil
      return true
    elseif t == "hi" then
      self:_trio_on_hi(msg, f)
      return true
    elseif t == "rd" then -- That seat's story digest in "individual" (Reunite pair by pair)
      local h, pr = int(msg.h), int(msg.p)
      if h and pr then p.rd = { h = h, p = pr, old = msg.o == true } end
      return true
    elseif t == "bb" then -- That seat entered or left a battle (with: the partner seat of its double)
      p.bb = msg.on == true and { with = int(msg.with) } or nil
      return true
    elseif t == "sd" then
      p.n = int(msg.n) or p.n
      self:_trio_aggregate()
      return true
    elseif t == "sv" then -- a joint save that seat coordinates: this game's answers go to it
      remember(self.sv_from, msg.s, f, self, "svf_n")
      return false
    elseif t == "sr" or t == "sx" then
      local g = self.sv_lead
      if not (g and msg.s == g.s) then return false end
      if t == "sx" then -- one follower cannot: the other lets go too, then this game's own wait ends
        self:send({ t = "sx", s = msg.s, why = msg.why })
        return false
      end
      if not g.need[f] then return true end
      return not peers.gather_add(g, f) -- the go waits for every present seat's "sr"
    elseif t == "ac" then
      local c = int(msg.c)
      if c == 0 or c == 1 then p.pc = c end
      return false
    elseif t == "kl" then
      self:_trio_cp_hello(msg, f)
      return true
    elseif t == "ky" then
      self:_trio_cp_ky(msg, f)
      return true
    elseif t == "kd" then
      self:_trio_cp_kd(msg, f)
      return true
    elseif t == "kw" then
      self.cp_kw_from = f
      self:_cp_on_msg(t, msg)
      self.cp_kw_from = nil
      return true
    elseif t == "rq" then
      -- each guest numbers its requests from 1: the host keeps them apart by seat, and "ra" takes the number back apart
      if self.is_host and int(msg.id) then msg.id = msg.id * peers.SEATS + f end
      return false
    elseif t == "rm" then -- the reserve's Pokémon for this fighter (lib/coop_pick.lua); not this game's exchange partner
      self:_lend_on_rm(msg, f)
      return true
    elseif Coop.RC_TYPES[t] then -- the reserve's commands (lib/coop_reserve.lua); the reserve is no exchange partner
      return self:_rc_msg(t, msg, f)
    end
    if peers.CLASSES[t] == "addressed" and not peers.route_both(msg) then
      remember(self.sid_seat, msg.s, f, self, "sid_n")
      self:_trio_set_ally(f)
    end
    return false
  end

  -- ---- the life rule per peer (docs/protocol.md "Return to the last joint save") -------------------------------------------

  --- What this game's "hi" says it has seen of each seat (ss[seat + 1]; "" for none and for itself).
  ---@return string[]
  function Coop:_trio_ss()
    local out = {}
    for s = 0, peers.SEATS - 1 do
      out[s + 1] = s ~= self.seat and self.peers and self.peers[s].seen or ""
    end
    return out
  end

  --- Takes what seat `f`'s "hi" carries (its life, the joint numbers and what it has seen).
  ---@param h table the "hi" message
  ---@param f integer the sender's seat
  function Coop:_trio_on_hi(h, f)
    local l = type(h.l) == "string" and h.l
    if not l then return end
    local p = self.peers[f]
    if l ~= p.cp_life then self.dex_sent = nil end -- its new game may lack what was told the one it left (Coop:_on_hi)
    p.cp_life = l
    self.challenge:peer_life(f, l)
    if f == peers.HOST_SEAT then self.cp_peer_life = l end -- a guest's checkpoint hello names the host's game (Coop:_cp_hello)
    local x = self.cp_expect -- a checkpoint load in every game: their new games are not a return to a joint save
    local lo = self.cp_load_out -- its new game may greet before the other guest has answered: that is the one waited for too
    if x and h.f == true and (x.armed or lo and lo.said and lo.said[f]) then
      x.got = x.got or {}
      if not x.got[f] then self:_pieces_drop(f) end -- of the game it left (lib/coop/save.lua)
      x.got[f] = true
      local all = true
      for _, s in ipairs(self:_trio_present()) do if not x.got[s] then all = false end end
      if all then x.peer = true end
    end
    local n = int(h.n) or 0
    -- it loaded the checkpoint this game came from, after the others did (Coop:_trio_cp_bring), from another game or from joint saves
    -- made there without this one: nothing this game did is undone
    local caught_up = self.cp_from and h.ck == self.cp_from and not (p.hi and p.hi.ck == h.ck and (int(p.hi.n) or 0) <= n)
    local ending = self:_ending_left(h, p)
    if ending and not x then self.trade.owed = n end -- both save again as soon as all can (lib/coop/save.lua)
    if not x and not caught_up and not ending and peers.must_go_back(p, l, n, { clean = self.clean, ingame = self.ingame, n = self:_n() }) then
      if not self.must_reload then self:notify(say("note.cp_peer_back")) end
      self.must_reload = true
      self.trade:lost()
      p.state = nil -- its story snapshot still waiting (a battle) was the lost game's (lib/coop/save.lua)
    end
    if h.x == true then p.state = nil end -- that seat has to load: what waits from it is of the game it throws away
    if not x and self:_hi_left(p.hi, h, p.seen) then p.state = nil; self:_partner_game_left(f, p.hi) end
    if not x and p.seen and p.seen ~= l then
      self:_drop_held(f)
      self:_story_again()
    end
    p.seen, p.hi, p.n = l, h, n
    if p.old and l ~= p.old then -- it loaded too: what it wrote in the game it left never happened
      p.old, p.old_at, p.state = nil, nil, nil
      local held = {}
      for _, e in ipairs(self.ql_held) do if e.from ~= f then held[#held + 1] = e end end
      self.ql_held = held
    end
    if h.f == true then -- what that seat sent after the save it loaded never happened (the others' deliveries stay)
      local keep = {}
      for _, g in ipairs(self.gift_q) do
        -- one already written for the game stays (lib/coop/save.lua)
        if (g.c and g.c == self.pending) or not (g.msg and int(g.msg.from) == f and int(g.msg.b) and g.msg.b >= n) then keep[#keep + 1] = g end
      end
      self.gift_q = keep
    end
    self:_trio_aggregate()
  end

  -- Together with seat s and at the same point: in, neither going back (Coop:_synced's rule, with what s has seen of this seat)
  function Coop:_trio_peer_synced(s)
    local p = self.peers[s]
    local h = p.hi
    if not (p.present and h and h.g == true) or h.x == true or peers.refused(p) then return false end
    local sm = type(h.ss) == "table" and h.ss[self.seat + 1] or nil
    if sm == "" then sm = nil end
    return not (sm ~= nil and sm ~= self.life and h.c ~= true and (int(h.n) or 0) > 0)
  end

  -- Whether seat s still tells another partner's game before the one it loaded: it may have to go back for it, so nobody is together
  -- with s yet. Without this the three can go back one after another, each for the next, with no end.
  function Coop:_trio_behind(s, pres)
    local ss = type(self.peers[s].hi.ss) == "table" and self.peers[s].hi.ss
    for _, r in ipairs(pres) do
      local l = ss and r ~= s and ss[r + 1]
      if type(l) == "string" and l ~= "" and self.peers[r].seen and l ~= self.peers[r].seen then return true end
    end
    return false
  end

  --- Together with every present seat (an away seat never pauses the two still here).
  ---@return boolean
  function Coop:_trio_synced()
    if not (self.in_room and self.ingame and self.life) or self.must_reload then return false end
    local pres = self:_trio_present()
    if #pres == 0 then return false end
    for _, s in ipairs(pres) do
      if not self:_trio_peer_synced(s) or self:_trio_behind(s, pres) then return false end
    end
    return true
  end

  --- Every frame (Coop:_link_frame): the single partner, and the joint numbers with each seat this game is together with.
  function Coop:_trio_frame()
    local pos = self.ingame and self.save:position() -- where this player is (the nearest seat)
    if pos then self.trio_pos = pos end
    self:_trio_aggregate()
    self:_trio_bb()
    self:_trio_fight_note()
    if not (self.in_room and self.ingame and self.life) or self.must_reload then return end
    self:_bpk_tick()
    for _, s in ipairs(self:_trio_present()) do
      -- one still in the game a checkpoint load replaced is about to load it too: nothing done here goes with that game
      if self:_trio_peer_synced(s) and not self:_trio_old_story(s) then
        local p = self.peers[s]
        local w = p.with or {}
        w.mine, w.theirs = self:_n(), p.n
        p.with = w
      end
    end
  end

  --- A new life (a game loaded or started): it was never together with anyone yet.
  function Coop:_trio_new_life()
    if not self.peers then return end
    for s = 0, peers.SEATS - 1 do self.peers[s].with = nil end
  end

  --- Whether seat `f` came back in the game that the last checkpoint load replaced (its link was cut before the load reached it).
  --- The host asks it to load now; its story and writes wait for that, or they would bring back in all three what the load undid.
  --- At most RB_ANSWER frames: a game that does not load (it played alone, the host cannot ask) tells its story as at any join.
  ---@param f integer?
  ---@return boolean
  function Coop:_trio_old_story(f)
    local p = f and self.peers and self.peers[f]
    if not (p and p.old and (p.hi == nil or p.hi.l == p.old)) then return false end
    p.old_at = p.old_at or self.frame
    if self.frame - p.old_at <= D.RB_ANSWER then return true end
    p.old, p.old_at = nil, nil
    return false
  end

  --- A checkpoint load: every game of the trio is a new one. `only`: this game alone loads, the others did before.
  ---@param only? boolean
  function Coop:_trio_forget_peers(only)
    if not self.peers then return end
    for s = 0, peers.SEATS - 1 do
      local p = self.peers[s]
      p.old, p.old_at = not only and p.cp_life or nil, nil
      p.seen, p.hi, p.with, p.state = nil, nil, nil, nil
    end
  end

  -- ---- the join merge ------------------------------------------------------------------------------------------------------

  --- Every state that came in, weighed in one pass (lib/flagsync.lua reconcile_many): class-1 flags the union, the story furthest on.
  function Coop:_trio_apply_states()
    local f, v = self.save:flags_raw(), self.save:vars_raw()
    if not f or not v then return end
    self.pending_state = nil
    local theirs, waits, again = {}, nil, 0
    for s = 0, peers.SEATS - 1 do
      local p = self.peers[s]
      if s ~= self.seat and p.state and (self:_trio_old_story(s) or self:_story_unnamed(s, p.state)) then
        waits = p.state
      elseif s ~= self.seat and p.state then
        local msg = p.state
        p.state = nil
        local tf, tv = flagsync.unhex(msg.flags), flagsync.unhex(msg.vars)
        if tf and tv and not self:_peer_goes_back(s) then 
          theirs[#theirs + 1] = { seat = s, flags = tf, vars = tv }
          again = math.max(again, int(msg.r) or 0)
        end
      end
    end
    self.pending_state = waits
    if #theirs == 0 then return end
    if not self.story_apart then self:_story_scan(f, v) end -- as in Coop:_apply_state
    local as_told = {}
    for i, t in ipairs(theirs) do
      as_told[i] = { flags = t.flags, vars = t.vars }
      t.flags, t.vars = self.sync:settle(t.seat, t.flags, t.vars)
    end
    local line = again >= flagsync.AGAIN -- only when every game here weighs that way
    for _, s in ipairs(self:_trio_present()) do line = line and self.peers[s].tells end
    local before = self:_with_owed(f) -- (an item still to come is no change of the story: its mark was weighed as set)
    -- an item is owed once whatever the number of seats that had it
    local n, wrote = self:_story_join(f, v, theirs, function(mine, l) return flagsync.reconcile_many(mine, l, line) end)
    if not n then return end
    if n > 0 then
      self:dbg(string.format("story synced with %d seat(s) (%d changes)", #theirs, n))
      self:notify(say("note.story_synced"))
    end
    self:_story_compare(as_told, wrote > 0 or self:_with_owed(self.save:flags_raw() or f) ~= before)
  end

  -- ---- the world -----------------------------------------------------------------------------------------------------------

  --- This game's "in a battle" (docs/protocol.md `bb`): to both others when the game enters or leaves any battle, and
  --- again (`force`) on every hello, which a newcomer gets alone (Coop:_trio_hello). `with`: the seat of this game's pair battle. The
  --- battle bit of gMain stays set through the battle's bag and party screens. A duo never sends it: a pair room's traffic stays.
  ---@param force? boolean
  function Coop:_trio_bb(force)
    if not (self.trio and self.in_room and self.sock) then return end
    local on = self.ingame and (self.env.mem.read8(A.gMain + tune.GMAIN_INBATTLE) & tune.INBATTLE_BIT) ~= 0
    local with = on and self.pair:busy() and self.ally or nil
    local key = on and ("on:" .. tostring(with)) or "off"
    if key == self.bb_key and not force then return end
    self.bb_key = key
    self:send({ t = "bb", on = on, with = with })
  end

  --- The third player, on the map while the other two fight each other's battle together: told once who is fighting. Not
  --- while this game is in a battle of its own or lends its Pokemon to theirs (held a moment: the lend comes after the `bb`).
  function Coop:_trio_fight_note()
    if not (self.trio and self.in_room and self.ingame and self.peers and self.seat) then return end
    local a, b
    for s = 0, peers.SEATS - 1 do
      local p = s ~= self.seat and self.peers[s]
      local w = p and p.bb and p.bb.with
      if w and w > s and w ~= self.seat and self.peers[w] and self.peers[w].bb and self.peers[w].bb.with == s then a, b = s, w end
    end
    if not a then self.fight_since, self.fight_told = nil, nil return end
    if self.fight_told or self.lend or self.bb_key ~= "off" then self.fight_since = nil return end
    self.fight_since = self.fight_since or self.frame
    if self.frame - self.fight_since < FIGHT_NOTE_AFTER then return end
    self.fight_told = true
    self.env.notify(say("note.others_fighting", say("note.player", a + 1), say("note.player", b + 1)))
  end

  --- The status feed (coop-status, only in a trio room, a duo room's status stays as it was). The room card
  --- (portal/project/trio_room.gd): who is where and who is in a battle. No map names exist in Lua: `place` and `name` stay empty
  --- (the card says "Player N" and no place when the game did not say).
  ---@return table?
  function Coop:trio_view()
    if not (self.trio and self.in_room and self.peers and self.seat) then return nil end
    local seats = {}
    for s = 0, peers.SEATS - 1 do
      local p = self.peers[s]
      local state, bb, with = "empty", false, nil
      if s == self.seat then
        state = "here"
        bb = self.bb_key ~= nil and self.bb_key ~= "off"
        with = bb and self.pair:busy() and self.ally or nil
      elseif p and not peers.refused(p) and p.present then
        state = (self.peer_silent or not p.remote or (self.aways and self.aways[s])) and "away" or "here"
        bb, with = p.bb ~= nil, p.bb and p.bb.with or nil
      end
      seats[s + 1] = { state = state, place = "", name = "", bb = bb, with = with }
    end
    -- hold: the dropped reserve a battle waits for (`bw` "away") or one that does not answer ("slow"), -1 none; choosing: the reserve choosing now
    local w = self.rc_bw
    return { you = self.seat, seats = seats, split = self.free == true,
      hold = w and w.why ~= "choosing" and int(w.who) or -1, slow = w and w.why == "slow" or nil, choosing = w and w.why == "choosing" and int(w.who) or nil }
  end

  --- The battle picture's seam (portal/project/battle_link.gd): this game in a battle of a trio room is a fighter. A reserve
  --- whose Pokémon are out watches the first fighter's battle (`watch`, that seat; no picture of its own). nil outside a
  --- battle and in a duo room.
  ---@return table?
  function Coop:battle_view()
    if not (self.trio and self.in_room and self.ingame) then return nil end
    local l = self.lend
    if l and l.state == "out" and (self.bb_key == nil or self.bb_key == "off") then
      local p = self.peers and self.peers[l.f[1]]
      if p and p.bb then return { on = true, fight = false, seat = self.seat, watch = l.f[1] } end
      return nil
    end
    if self.bb_key == nil or self.bb_key == "off" then return nil end
    local m = self.env.mem
    local leads = watch.leads(m, A, K, self.pair:joined())
    local function side(x)
      if not x then return { name = "", hp = 0, max = 0 } end
      return { name = guide.species_name(m, x.sp), hp = x.h, max = x.x }
    end
    return { on = true, fight = true, seat = self.seat, fighter = side(leads[1]), foe = side(leads[2]) }
  end

  -- Can seat s play the story with this game now: here, its position known, near (together_tiles) and free (not in a
  -- battle of its own; a battle with this game does not count)
  function Coop:_trio_can(s, pos, tiles)
    local p = self.peers[s]
    if not (p.present and p.remote) or self.peer_silent then return false end
    if together.gate_closed(pos, p.remote, true, tiles) == 1 then return false end
    return not (p.bb and p.bb.with ~= self.seat)
  end

  -- The others this game plays with (a refused seat, another ROM or run, is left out of every agreement), split in two: the party
  -- (can play the story with this game now, lowest seat first) and the missing ones
  function Coop:_trio_near(pos, tiles)
    local party, miss = {}, {}
    for s = 0, peers.SEATS - 1 do
      if s ~= self.seat and not peers.refused(self.peers[s]) then
        if self:_trio_can(s, pos, tiles) then party[#party + 1] = s else miss[#miss + 1] = s end
      end
    end
    return party, miss
  end

  --- NPC sync for three (lib/npcs.lua): on when another seat this game plays with is on this map (and no pair battle runs); the
  --- lowest seat on a map drives its objects as the duo's host does, each other one replays what the seats below it hold (lower).
  ---@param pos table the player's position
  ---@return boolean on
  ---@return boolean driver true when no lower seat is on this map
  ---@return table<integer, boolean> lower the lower seats on this map
  function Coop:_trio_npc(pos)
    local on, lower = false, {}
    if self.peer_silent or self.pair:busy() then return false, true, {} end
    for _, s in ipairs(self:_trio_present()) do
      local r = self.peers[s].remote
      if r and r.group == pos.group and r.map == pos.map then
        on = true
        if s < self.seat then lower[s] = true end
      end
    end
    return on, next(lower) == nil, lower
  end

  -- ---- Reunite pair by pair --------------------------------------------------------------------------
  -- Split play ("individual") in a trio: each seat's story digest is kept apart (peers[s].rd). "Together" waits until every seat
  -- this game plays with has the same story; a reunite runs with one seat at a time (the seat of the exchange), so a trio settles
  -- in two reunites at most.

  --- Whether any present seat's story digest differs from this game's (split play only).
  ---@return boolean
  function Coop:_trio_stories_differ()
    if not policy.individual then return false end
    local f, v = self.save:flags_raw(), self.save:vars_raw()
    if not (f and v) then return false end
    local mine = reunite.digest(f, v, self:_reunite_old())
    for _, s in ipairs(self:_trio_present()) do
      local rd = self.peers[s].rd
      if rd and rd.h ~= mine then return true end
    end
    return false
  end

  --- The reunite menu's view with the seat of the exchange (the ghost talked to): pair positions by seat, the lower one 1, so both
  --- games of the pair agree on "tq c"; n = the two players' numbers (seat + 1) the text shows.
  ---@param any? boolean show it even when the stories already match
  ---@return table?
  function Coop:_trio_reunite_view(any)
    if not policy.individual then return nil end
    local s = self:_trio_counterpart()
    local rd = s and not peers.refused(self.peers[s]) and self.peers[s].rd
    if not rd then return nil end
    local f, v = self.save:flags_raw(), self.save:vars_raw()
    if not (f and v) or (not any and reunite.digest(f, v, self:_reunite_old()) == rd.h) then return nil end
    local me = self.seat < s and 1 or 2
    local n = me == 1 and { self.seat + 1, s + 1 } or { s + 1, self.seat + 1 }
    return { me = me, p = { [me] = reunite.progress(f), [3 - me] = rd.p }, n = n, seat = s }
  end

  --- The seat of the last gate's party nearest this player (a trainer's pair battle goes to it), nil when the party is empty.
  ---@return integer?
  function Coop:_trio_party_nearest()
    local best, bd
    local me = self.trio_pos
    for _, s in ipairs(self.gate_party or {}) do
      local r = self.peers[s].remote
      local d = (me and r) and math.max(math.abs(me.x - r.x), math.abs(me.y - r.y)) or math.huge
      if best == nil or d < bd then best, bd = s, d end
    end
    return best
  end

  --- The story gate is open only with both others here, near and free; an absent seat counts as far, and so does one
  --- in a battle of its own (the trio story does not advance unless all three can fight). Split play (the "individual" story
  --- mode in a trio): the gate looks at those together, open as soon as one other is in the party (their trainers are
  --- a pair battle with 3 each); one player alone is the individual mode. Keeps the party and the missing seats for the doors,
  --- story follow, the invitation and the trainer's partner.
  ---@param pos table the player's position
  ---@param tiles integer how near counts
  ---@param split? boolean split play
  ---@return integer gate 0 open, 1 closed
  function Coop:_trio_gate(pos, tiles, split)
    if not self.in_room then
      self.gate_party, self.gate_miss = {}, {}
      return 0
    end
    local party, miss = self:_trio_near(pos, tiles)
    self.gate_party, self.gate_miss = party, miss
    if #party == 0 then return 1 end
    if split then return 0 end
    return #miss == 0 and 0 or 1
  end

  --- "Player 3", or "Players 2 and 3" (seats, lowest first); nil for none.
  ---@param seats integer[]?
  ---@return string?
  function Coop:_trio_names(seats)
    if seats and #seats >= 2 then return say("note.players_two", seats[1] + 1, seats[2] + 1) end
    if seats and seats[1] then return say("note.player", seats[1] + 1) end
    return nil
  end

  local function on_screen(pos, r)
    if not (r and r.group == pos.group and r.map == pos.map) then return false end
    local dx, dy = r.x - pos.x, r.y - pos.y
    return math.abs(dx) <= invite.VIEW_X and dy >= -invite.VIEW_UP and dy <= invite.VIEW_DOWN
  end

  --- The partner of a wild double battle. The nearest other seat that is here, heard from, in a map position on this
  --- player's GBA screen and free (not in a battle of its own, `bb`); the distance is Chebyshev and a tie goes to the lower
  --- seat. nil: none, so the encounter is the original 1v1 (never a triple: a double battle has two players).
  ---@return integer? seat
  function Coop:_trio_wild_partner()
    local pos = self.trio_pos
    if not (self.trio and pos and not self.peer_silent) then return nil end
    local best, bd
    for s = 0, peers.SEATS - 1 do
      local p = self.peers[s]
      local r = p and p.remote
      if s ~= self.seat and not peers.refused(p) and p.present and not p.bb and r and on_screen(pos, r) then
        local d = math.max(math.abs(r.x - pos.x), math.abs(r.y - pos.y))
        if best == nil or d < bd then best, bd = s, d end -- ascending seats: a tie keeps the lower one
      end
    end
    return best
  end

  --- Story doors: every other seat this game plays with is here and on this player's GBA screen. self.unseen keeps the
  --- others (the door's notice and invitation name them).
  ---@param pos table the player's position
  ---@return boolean all true when every other seat is here and on the screen
  function Coop:_trio_seen(pos)
    local out, any = {}, false
    for s = 0, peers.SEATS - 1 do
      local p = self.peers[s]
      if s ~= self.seat and not peers.refused(p) then
        any = true
        if not (p.present and not self.peer_silent and on_screen(pos, p.remote)) then out[#out + 1] = s end
      end
    end
    self.unseen = out
    return any and #out == 0
  end

  --- A story warp `d` leads to the map another seat is on (another map than this one): walking toward them is never held.
  ---@param pos table
  ---@param d table the warp
  ---@return boolean
  function Coop:_trio_toward(pos, d)
    for _, s in ipairs(self:_trio_present()) do
      local r = self.peers[s].remote
      if r and self:_reaches(pos, d, r) then return true end
    end
    return false
  end

  --- Who a held story moment waits for (`why`: "ask", "screen", or nil when not together): their names.
  ---@param why string?
  ---@return string?
  function Coop:_trio_wait_name(why)
    local list = why == "ask" and self:_trio_present() or why == "screen" and self.unseen or self.gate_miss
    return self:_trio_names(list) or self:_partner_name()
  end

  --- The seats a story invitation goes to: asked (all the others here), or those not on the screen ("screen") or not near.
  --- o.need keeps them, o.oks their Go; returns the one seat it is addressed to, or nil for both.
  ---@param o table the invitation
  ---@param ask? boolean
  ---@param said? table<integer, boolean> the seats that said Go to this moment already: they are not asked again
  ---@return integer? seat
  function Coop:_trio_invite_to(o, ask, said)
    local want = {}
    if ask then
      for _, s in ipairs(self:_trio_present()) do
        if not (said and said[s]) then want[#want + 1] = s end
      end
    else
      local list = self.real_gate == 0 and self.unseen or self.gate_miss
      for _, s in ipairs(list or {}) do
        if self.peers[s].present then want[#want + 1] = s end
      end
    end
    o.need, o.oks, o.who = {}, said or {}, self:_trio_names(want)
    for _, s in ipairs(want) do o.need[s] = true end
    return #want == 1 and want[1] or nil
  end

  --- Seat `f` said Go to this player's invitation `o`: true once every seat it went to (and still here) did.
  ---@param o table
  ---@param f integer
  ---@return boolean
  function Coop:_trio_invite_ok(o, f)
    if not (f and o.need[f]) then return false end
    o.oks[f] = true
    for s in pairs(o.need) do
      if self.peers[s].present and not o.oks[s] then return false end
    end
    return true
  end

  --- Somebody here never said Go to this accepted invitation: its connection was lost before it answered, the other's Go was enough
  --- meanwhile, and it is back. The story does not take it along unasked.
  ---@param o table
  ---@return boolean
  function Coop:_trio_invite_lacks(o)
    if not (o.ask and o.oks) then return false end
    for _, s in ipairs(self:_trio_present()) do
      if not o.oks[s] then return true end
    end
    return false
  end

  --- Story follow: the leader crossed with the party (gate_party); its wait on the far side lasts until every one of them that is
  --- still here arrived.
  ---@return table<integer, boolean>
  function Coop:_trio_lead_seats()
    local out = {}
    for _, s in ipairs(self.gate_party or {}) do out[s] = true end
    return out
  end

  --- Whether every seat of the leader's wait `w` that is still here has arrived on the map it crossed to.
  ---@param w table
  ---@return boolean
  function Coop:_trio_wait_done(w)
    for s in pairs(w.seats) do
      local p = self.peers[s]
      if not p.present or peers.refused(p) then
        w.seats[s] = nil
      else
        local r = p.remote
        if not (r and r.group == w.g and r.map == w.m) then return false end
      end
    end
    return true
  end

  --- Seat `f`'s game could not follow this player's crossing: the crossing goes on with whoever else follows.
  ---@param msg table
  ---@param f integer
  function Coop:_trio_follow_no(msg, f)
    local l, w = self.lead, self.wait
    if l and l.seats then l.seats[f] = nil end
    if w and w.seats then w.seats[f] = nil end
    if l and l.seats and next(l.seats) == nil then self.follow, self.lead = nil, nil end
    if w and w.seats and next(w.seats) == nil then self.wait = nil end
    self:dbg("seat " .. tostring(f) .. "'s game could not follow: " .. tostring(msg.why))
    self:notify(say("note.cant_follow", say("note.player", f + 1)))
  end

  --- Lock-step: seat `f` answered "zr" to this game's request `o`. True once every needed seat answered.
  ---@param o table
  ---@param f integer
  ---@return boolean
  function Coop:_trio_ls_ready(o, f)
    return peers.gather_add(o.g8, f)
  end

  --- A seat this game's request `o` waits on is gone (left the room, or refused now): the request ends (the trio story does not
  --- advance without it). Returns that seat, or nil.
  ---@param o table
  ---@return integer? seat
  function Coop:_trio_ls_gone(o)
    for s in pairs(o.g8.need) do
      local p = self.peers[s]
      if not p.present or peers.refused(p) then return s end
    end
    return nil
  end

  --- Whom this game's request `o` still waits for: their names.
  ---@param o table
  ---@return string?
  function Coop:_trio_ls_waiting(o)
    local left = {}
    for s = 0, peers.SEATS - 1 do
      if o.g8 and o.g8.need[s] and not o.g8.got[s] then left[#left + 1] = s end
    end
    return self:_trio_names(left) or self:_partner_name()
  end

  -- ---- checkpoints keyed by the trio (the host coordinates; with the host away there are none) -----------------------------

  --- The ids every present guest shares with the host under cp_pair, and the highest number any of them used.
  ---@return string[] ids
  function Coop:_trio_cp_both()
    local cp, p = self.cp, self.cp_pair
    local both, seq = nil, 0
    for _, s in ipairs(self:_trio_present()) do
      local k = self.cp_guests[s]
      local theirs = (k and not self.peer_bad and type(k.p) == "table") and k.p or {}
      local sh = cp:shared(p, theirs)
      if both == nil then
        both = sh
      else
        for i in pairs(both) do if not sh[i] then both[i] = nil end end
      end
      for _, i in ipairs(type(theirs[p]) == "table" and theirs[p] or {}) do
        if checkpoint.valid_id(i) then seq = math.max(seq, tonumber(i:match("%d+$"))) end
      end
    end
    self.cp_both = both or {}
    self.cp_peer_seq = math.max(self.cp_peer_seq or 0, seq)
    local ids = {}
    for i in pairs(self.cp_both) do ids[#ids + 1] = i end
    table.sort(ids)
    return ids
  end

  -- Host: the pair and the ids all have, to every guest that showed to be of it (the others are told once they do)
  function Coop:_trio_cp_say_pair()
    local ids, here, to, bf = self:_trio_cp_both(), self:_trio_present(), {}, self:_wb_list()
    for _, s in ipairs(here) do if self:_pp_trusted(self.cp_pair, s) then to[#to + 1] = s end end
    local function say_to(s)
      self:send(self:_with_ident({ t = "kp", p = self.cp_pair, ids = ids, nw = self.pp_new == self.cp_pair or nil, bf = bf, to = s }))
    end
    if #to == #here then say_to(nil) else for _, s in ipairs(to) do say_to(s) end end
    self.cp_rev = self.cp_rev + 1
    return ids
  end

  -- A checkpoint every one of seats filed: the host's copy of their lists has it too (the next cp_both keeps it)
  function Coop:_trio_cp_note(id, seats)
    local p = self.cp_pair
    for s in pairs(seats) do
      local k = self.cp_guests[s]
      if k then
        if type(k.p) ~= "table" then k.p = {} end
        if type(k.p[p]) ~= "table" then k.p[p] = {} end
        table.insert(k.p[p], 1, id)
      end
    end
  end

  -- Host: a guest's checkpoint hello. The first guest in (the host alone until now) is the duo's hello: the pair, and a load of
  -- the newest checkpoint both have when either game changed. A guest joining two who are already together never loads the
  -- others' games (they played on without it): it catches up through the life rule and the join merge. But one that was here when
  -- a load was asked and lost its link before it loaded is brought to it, and so is one that comes back a moment after the first
  -- guest in, with whom this game loaded the newest checkpoint: it left the same game they did (Coop:_trio_cp_bring).
  function Coop:_trio_cp_hello(msg, f)
    if not (self.is_host and self.cp) then return end
    local others = 0
    for _, s in ipairs(self:_trio_present()) do if s ~= f then others = others + 1 end end
    self:_pp_hello(msg, f, others > 0, function(m) self:_trio_cp_hello_of(m, f, others) end)
  end

  -- The hello of a guest that is of the pair (cp_pair, lib/coop/pairproof.lua). others: the guests here when it came
  function Coop:_trio_cp_hello_of(msg, f, others)
    self.cp_guests[f] = msg
    if self:_trio_cp_was_cut(f) then msg.w = nil
    elseif others == 0 then
      self.cp_peer_life = self.peers[f].cp_life
      self.cp_kw_from = f -- a pick before entering is this guest's request
      self.cp_met = type(msg.s) == "string" and msg.s or nil
      self:_cp_on_hello(msg)
      self.cp_kw_from, self.cp_met = nil, nil
      return
    end
    if self:_trio_cp_bring(f) then msg.w = nil end
    local ids = self:_trio_cp_say_pair()
    if #ids == 0 and not self.peer_bad then self:_cp_due("start") end
    local w = type(msg.w) == "string" and msg.w or nil
    if w and self.cp_both[w] then -- a guest's pick before entering: asked as in a duo
      if self.cp_req and self.cp_req.from ~= f then -- the other guest's request still waits for its answer
        return self:send({ t = "kz", op = "load", id = w, why = "not possible now", to = f })
      end
      self.cp_kw_from = f
      self:_cp_ask(w)
      self.cp_kw_from = nil
    end
  end

  -- Host: every present guest answered the take (or left)
  function Coop:_trio_cp_took(o)
    local all = not o.no
    if o.yes and not all then self:send({ t = "kg", s = o.s, ok = false }) end -- the guests that took one drop it
    self:_cp_on_msg("ky", { t = "ky", s = o.s, ok = all })
    if all and self.cp_both[o.id] then self:_trio_cp_note(o.id, o.yes or {}) end
  end

  function Coop:_trio_cp_ky(msg, f)
    local o = self.cp_out
    if not (self.is_host and self.cp and o and o.g and int(msg.s) == o.s) then return end
    if msg.ok == true then o.yes = o.yes or {}; o.yes[f] = true else o.no = true end
    if peers.gather_add(o.g, f) then self:_trio_cp_took(o) end
  end

  -- Host: every present guest answered the load. One guest in its loaded game is enough for this one to load too; a guest that
  -- could not stays in its game, and its life rule takes it back to its joint save.
  function Coop:_trio_cp_loaded(lo)
    if lo.yes then
      local left = {}
      for s, l in pairs(self.cp_asked or {}) do if not lo.said[s] then left[s] = l end end
      self.cp_owed = { id = lo.id, label = lo.label, lives = left, was = self.cp_were, said = lo.said }
      self:_cp_on_msg("kd", { t = "kd", id = lo.id, ok = true })
    else
      self:_cp_on_msg("kd", { t = "kd", id = lo.id, ok = false, why = lo.bad or lo.why })
    end
  end

  -- Host: a load is asked of the games here now. Their lives are kept, and those still owed the load before: whoever answers
  -- nothing has not loaded it (its link was cut before the "kn" came).
  function Coop:_trio_cp_asked()
    local owed = self.cp_owed
    self.cp_cut = nil
    self.cp_asked = {}
    self.cp_were = { [self.life or ""] = true, [self.cp_met or ""] = true } -- this game's lives the load leaves behind
    if owed and owed.mine == self.life then for s, l in pairs(owed.lives) do self.cp_asked[s] = l end end
    for _, s in ipairs(self:_trio_present()) do self.cp_asked[s] = self.peers[s].cp_life end
  end

  -- This player went back to the battery save of the game the three had left for a checkpoint (a reset, or the app closed, and
  -- CONTINUE), and another is still in the game of that checkpoint: this one loads it too, alone. Its joint save is of the game nobody
  -- plays any more: played on from it, a Pokémon exchanged there is in two games or in none. nil: nothing to load
  function Coop:_trio_cp_left()
    if not self.synced or not self:_pp_proved() then return nil end
    local id, e, n, s = self:_trio_cp_left_for()
    if not id or not (self.trade.s == nil and self:_cp_can_load()) then return nil end -- tried again once it is free
    self.env.log("checkpoint: joint save " .. n .. " was left for " .. id .. ", where seat " .. s .. " still is: loaded here too")
    return { id = id, label = e.t and "auto:" .. math.tointeger(e.t) or "some", only = true }
  end

  -- What _trio_cp_left would load: its id and entry, this game's joint save number and the seat that is in it. nil: nothing. Told in
  -- the "hi" from the first one on, so also while the others are still showing that they are of the pair (pp.prev)
  function Coop:_trio_cp_left_for()
    local pair = self.cp and (self.cp_pair or self.pp.prev)
    if not (self.ingame and pair and not self.cp_from) then return nil end
    if self.cp_expect or self.cp_hold or self.cp_out or self.cp_in or self.cp_load_out or self.cp_mine then return nil end
    local n = self:_n()
    if not self:_cp_was_left(pair, n) then return nil end
    for _, s in ipairs(self:_trio_present()) do
      local hi = self.peers[s].hi
      local id = hi and checkpoint.valid_id(hi.ck) and hi.ck or nil
      local e = id and self.cp:has(id) and self.cp:find(pair, id)
      if e and e.n and e.n < n and int(hi.n) == e.n then return id, e, n, s end
    end
  end

  -- This game is about to be thrown away for that checkpoint: its "hi" says so (x), and nobody is together with it meanwhile. Said to
  -- be together, a partner that went back to the battery too had to go back again when this one loaded, this one then for that
  -- partner, and so on with no end. Not for longer than LEFT_WAIT: a load that cannot be made must not keep the three apart
  function Coop:_trio_cp_leaving()
    if self.left_life ~= self.life then self.left_life, self.left_at = self.life, nil end
    if self.must_reload or not self:_trio_cp_left_for() then return false end
    self.left_at = self.left_at or self.frame
    return self.frame - self.left_at <= LEFT_WAIT
  end

  -- Host: this game loaded `id` too. A seat that was owed it and is back already is asked now.
  function Coop:_trio_cp_here(id)
    local owed = self.cp_owed
    if not owed or owed.id ~= id or owed.mine then return end
    owed.mine = self.life
    for _, s in ipairs(self:_trio_present()) do self:_trio_cp_bring(s) end
  end

  -- Host: seat `f` never got the last load and did not play alone since: it is asked to load it now, alone. It is still in the game it
  -- had then (the same life), or it was not in the room and the last it saw of this game is what the load left behind. Only while this
  -- game is the one it loaded. True when it was asked.
  function Coop:_trio_cp_bring(f)
    local owed, k = self.cp_owed, self.cp_guests[f]
    local l = owed and owed.lives[f]
    if not (owed and k and owed.mine and owed.mine == self.life) or self.peer_bad or peers.refused(self.peers[f]) then return false end
    local late = type(k.l) == "string" and type(k.s) == "string" and k.s ~= "" and owed.was and owed.was[k.s] and not owed.said[f]
    if k.a == true or not (late or l and k.l == l) then owed.lives[f] = nil; return false end
    if not (self.cp:has(owed.id) and self.cp:shared(checkpoint.pair_of(owed.id), type(k.p) == "table" and k.p or {})[owed.id]) then return false end
    self.env.log("checkpoint: seat " .. f .. " missed the load of " .. owed.id .. ": asked again")
    self:_cp_say_load(owed.id, owed.label, nil, f)
    return true
  end

  -- Host: the load `lo` ends here without every answer: kept, for a seat that did load it (_trio_cp_was_cut)
  function Coop:_trio_cp_unsaid(lo)
    local lives = {}
    for s, l in pairs(self.cp_asked or {}) do lives[s] = l end
    self.cp_cut = { id = lo.id, label = lo.label, man = lo.man, mine = self.life, lives = lives }
  end

  -- Host: a link was cut with a load under way, and seat `f` comes back in another game than the one it was asked in: it loaded
  -- it, and only its "kd" was lost. This game loads it too, and whoever is still in the old game is asked again (_trio_cp_here).
  function Coop:_trio_cp_was_cut(f)
    local cut, k, lo = self.cp_cut, self.cp_guests[f], self.cp_load_out
    if lo and lo.g then -- back before the wait was over: its new game is the answer that was lost
      local l = self.cp_asked and self.cp_asked[f]
      if lo.g.need[f] and not lo.g.got[f] and l and k and k.l and k.l ~= l and k.a ~= true and not peers.refused(self.peers[f]) then
        self:_trio_cp_kd({ id = lo.id, ok = true }, f)
        return true
      end
      return false
    end
    if not cut or cut.mine ~= self.life then self.cp_cut = nil; return false end
    if not (k and k.l and cut.lives[f]) or k.l == cut.lives[f] or k.a == true or peers.refused(self.peers[f])
      or self.cp_load_now then return false end
    local id = cut.id
    self.cp_cut = nil
    if not (self.cp:has(id) and self.cp:shared(checkpoint.pair_of(id), type(k.p) == "table" and k.p or {})[id]) then return false end
    self.env.log("checkpoint: seat " .. f .. " loaded " .. id .. " while this game was cut off: loaded here too")
    cut.lives[f] = nil
    self.cp_owed = { id = id, label = cut.label, lives = cut.lives }
    self.cp_load_now = { id = id, label = cut.label, man = cut.man }
    return true
  end

  function Coop:_trio_cp_kd(msg, f)
    local owed = self.cp_owed
    if self.is_host and owed and owed.said and msg.id == owed.id and msg.ok == true then owed.said[f] = true end
    if self.is_host and owed and owed.lives[f] and msg.id == owed.id and msg.ok == true then
      owed.lives[f] = nil
      self.state_due = true -- the story the two made since goes to the game it just loaded
    end
    local lo = self.cp_load_out
    if not (self.is_host and self.cp and lo and lo.g and msg.id == lo.id) then return end
    lo.said[f] = true
    if msg.ok == true then lo.yes = true
    elseif msg.why == "refused" or msg.why == "broken" then lo.bad = lo.bad or msg.why
    else lo.why = msg.why end
    if peers.gather_add(lo.g, f) then self:_trio_cp_loaded(lo) end
  end

  -- Host: guest s left; a take or a load waiting for it goes on without it, and the shared ids are those of who is still here
  function Coop:_trio_cp_gone(s)
    if not self.cp then return end
    if self.peers[s].cp_life == nil then -- it left for good
      if self.cp_asked then self.cp_asked[s] = nil end
      if self.cp_owed then self.cp_owed.lives[s] = nil end
    end
    local o = self.cp_out
    if o and o.g and o.g.need[s] and not o.g.got[s] then
      o.no = true
      if peers.gather_add(o.g, s) then self:_trio_cp_took(o) end
    end
    local lo = self.cp_load_out
    if lo and lo.g and lo.g.need[s] and not lo.g.got[s] then
      lo.why = lo.why or "the partner left"
      if self.peers[s].cp_life then self:_trio_cp_unsaid(lo) end -- a cut, not a goodbye: it may have loaded it
      if peers.gather_add(lo.g, s) then self:_trio_cp_loaded(lo) end
    end
    if self.cp_pair and #self:_trio_present() > 0 then
      self:_trio_cp_say_pair()
    end
  end
end
