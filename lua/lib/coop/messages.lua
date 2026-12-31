-- SPDX-License-Identifier: GPL-3.0-or-later

-- What the coop client does with each message that arrives: Coop:_handle classifies the message by sender (a trio's seat, the
-- partner's build and ROM, a checkpoint load under way) and hands it to the handler registered for its type in `H`. A handler returns
-- false when the message is not its own (a trade's "ta", "sv"... with no pending ask), and the trade module then takes it.
local puzzle = require("lib.coop.puzzle")
local policy = require("lib.flagpolicy")
local syms = require("data.symbols")
local partner = require("lib.partner")
local save = require("lib.save")
local pair = require("lib.pair")
local gifts = require("lib.gifts")
local trade = require("lib.trade")
local rules = require("lib.rules")
local art = require("lib.art")
local screen = require("lib.screen")
local rnd = require("lib.randomizer")
local peers = require("lib.peers")
local own_view = require("lib.own_view")
local bubble = require("lib.bubble")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local say, M, Coop, int = C.say, C.M, C.Coop, C.int
local W = require("lib.coop.wire")
local FROM_PEER, CP_TYPES, IDENT, CP_THROUGH, TRIO_SEAT = W.FROM_PEER, W.CP_TYPES, W.IDENT, W.CP_THROUGH, W.TRIO_SEAT


local H = {} -- message type -> handler(self, msg, from); false means "not mine": the trade tries it

H.joined = function(self, msg)
  local met = self.joining and self.joining.meet and msg.peer ~= true -- the portal says who is awaited, not the room's code
  self.pk_at = nil
  self.joining, self.reconnect_at, self.retries, self.told = nil, nil, 0, {}
  self.in_room, self.room, self.is_host = true, msg.room, msg.host == true
  if not self.is_host then self.cp_hold = nil end -- a load held as a host: a guest holds none, and it would never end
  if self.challenge_room ~= msg.room then self.challenge_room = msg.room; self.challenge:forget() end
  self.partner_present = msg.peer == true
  self.story_apart = true; self.sync:forget() -- the story written while out of the room (coop.lua, "state")
  self.x.peer_ff = nil -- as the peer's own hello will tell it again
  self.last_peer = self.frame
  self:_trio_joined(msg) -- a trio room's seat and peers
  self:_pp_reset()
  self.view_key = msg.vk -- nil on a relay that gives none
  self.peer_id = nil
  if self.partner_present then self:_screen_meets(msg.pid) end
  if self.target then
    local seat = self.trio and self.seat or (self.is_host and 0 or 1)
    self.link = { addr = self.target[1], port = self.target[2], room = msg.room, seat = seat, k = msg.vk }
  end
  self:_ob_joined(msg)
  -- an online duo (the portal called pair_have): the portal keeps this seat with the partner, and both ask for the pair's key
  if self.pk and self.env.pair then -- a trio has no pair key: _pk_ask sends none, the portal keeps only the seat
    self.env.pair({ code = "pair_seat", room = msg.room, seat = msg.seat or (self.is_host and 0 or 1), vk = msg.vk, peer = self.partner_present })
    if self.partner_present then self:_pk_ask() end
  end
  self.hi_key = nil
  self:_art()
  -- "Play alone" makes a room of its own on the device's relay; "Room X. Share this code with your partner" in a game
  -- played alone is a box about a partner nobody expects (the portal's Room page lets the player invite one: unquiet)
  if self.partner_present or not (self.quiet_room or met) then
    -- the portal never prints the room code in a notice (a stream would show it): its Room page and the menu show the code on purpose
    if self:_portal() then
      self:notify(say(self.partner_present and "note.room_ready_nocode" or "note.room_wait_nocode"))
    else
      self:notify(say(self.partner_present and "note.room_ready" or "note.room_wait", tostring(msg.room)))
    end
  end
  if self.partner_present then self:_hello() end
end

-- The relay's answer to "pairkey". A relay that keeps pair keys never forwards one, and it is newer than `ga` (self.ob.on); an older
-- one forwards what the partner writes, so there a key would be the partner's own and is not taken.
H.pairkey = function(self, msg)
  if msg.have ~= nil or self.pk == nil or not self.ob.on then return end
  if type(msg.k) == "string" and self.env.pair then self.env.pair({ code = "pair_key", room = self.room, k = msg.k })
  elseif msg.ok == true and self.env.pair then self.env.pair({ code = "pair_same", room = self.room })
  elseif int(msg.wait) then self.pk_at = self.frame + int(msg.wait) * 60 end
end

H.trio = function(self, msg)
  if self.trio then self:_trio_news(msg) end
end

H.pong = function(self, msg)
  self.pongs = (self.pongs or 0) + 1
  self.sync:passed(self.pongs) -- what this game wrote before that ping is on its way to the others
  if self.ping_at and self.pongs >= (self.ping_n or 0) then self.rtt, self.ping_at = self.frame - self.ping_at, nil end
end

H.promoted = function(self, msg)
  self.is_host, self.host_rules, self.mine = true, nil, {}
  self:_pp_reset()
  if self.link and not self.trio then self.link.seat = 0 end -- the seat that is now this game's
  self:_claims_promoted()
  self:_art()
end

-- The relay took the guest of `seat` out (Coop:remove): from now on the room is joined with `invite`, and its pair key is gone
H.removed = function(self, msg)
  if type(msg.invite) ~= "string" or not int(msg.seat) then return end
  if self.pk then self.pk = "" end -- the removed player holds the old key: a new one is asked for the next partner
  self.pk_at = nil
  if self.env.pair then self.env.pair({ code = "removed", room = self.room, seat = msg.seat, invite = msg.invite }) end
end

-- The relay's error codes (server/server.mjs, docs/protocol.md) a player can meet: the notice each one gets and what the client
-- does with it. stop: asking again gives the same answer, so it does not. slow: the server says "not now", ask again much later.
-- A code with neither, or not listed (note.server_error), is retried as a lost connection is.
local REFUSAL = {
  no_such_room = { note = "note.server_no_room", stop = true },
  room_full = { note = "note.server_full", stop = true },
  update_required = { note = "note.update_required", stop = true },
  queue_full = { note = "note.queue_full", stop = true },
  server_busy = { note = "note.server_busy", slow = true },
  maintenance = { note = "note.maintenance", slow = true },
  too_many_attempts = { note = "note.too_many_attempts", slow = true },
  too_many_connections = { note = "note.too_many_connections", slow = true },
  too_many_rooms = { note = "note.too_many_rooms", slow = true },
  room_idle = { note = "note.room_idle" },
  rate_limited = { note = "note.rate_limited" },
}

H.error = function(self, msg)
  self:dbg("server error: " .. tostring(msg.code) .. " " .. tostring(msg.msg))
  local code = tostring(msg.code)
  if self.joining and self.joining.meet and not self.in_room and (code == "not_in_room" or code == "not_available") then
    return self:_meet_refused()
  end
  if code == "not_available" and self.in_room and self.pk then self.pk = nil; return end -- a relay with no pair keys
  -- about one delivery, which the relay has no room for yet: the connection stays (coop/outbox.lua)
  if code == "queue_full" and msg.uid ~= nil then return self:_ob_full() end
  if code == "room_full" and self:_ask_full_again() then return end
  local r = REFUSAL[code] or { note = "note.server_error" }
  local room = tostring(self.joining and self.joining.room or self.room or self.link and self.link.room or "")
  if not r.stop and not self:first_time(code) then -- asked again and again: said already
  elseif code == "no_such_room" then self:event("no_room", { room = room }, r.note)
  elseif code == "room_full" then self:event("room_full", { room = room }, r.note)
  elseif code == "server_busy" then self:event("server_full", nil, r.note)
  else self:event("server_refused", { reason = code }, r.note) end
  if code == "no_such_room" then self:_ob_drop(function() return true end, "the room is gone", true) end
  if r.stop then
    if self.in_room or self.link then self:_unpair() end -- no pause for a partner this game is not going back to
    self.link, self.joining, self.reconnect_at = nil, nil, nil
    if self.in_room then self:disconnect() end
  elseif not self.in_room and (self.link or self.joining) then -- the refused join (or return) is asked again
    self:disconnect()
    if r.slow then self.reconnect_at = self.frame + self:_retry_delay(true) end
  end
end

H.ga = function(self, msg)
  self:_ob_ga(msg.uid)
end

H.pos = function(self, msg)
  local g, m, x, y, d = int(msg.g), int(msg.m), int(msg.x), int(msg.y), int(msg.d)
  if g and m and x and y and d then
    self.npcs:partner_at(nil, g, m)
    local prev = self.remote
    self.remote = { group = g, map = m, x = x, y = y, dir = d, elev = int(msg.e) or 3, gender = int(msg.s) == 1 and 1 or 0,
      var = art.variant_of(int(msg.v) or 0), fol = int(msg.f), tone = int(msg.k),
      clothes = int(msg.c), hair = int(msg.h),
      side = (int(msg.ss) == 0 or int(msg.ss) == 1) and int(msg.ss) or nil }  -- side: their story's side (lib/story_side.lua); fol: the partner's follower graphics id, nil when none; the last three: their look (lib/skin.lua)
    self.remote.trail = partner.trail(prev, self.remote, self.geo_rel)
    self.steps = partner.take_step(self.steps, msg.ma, g, m) -- the partner's step, replayed by the ghost
    local a = type(msg.a) == "table" and msg.a
    if a and int(a[1]) and int(a[2]) and int(a[3]) and int(a[4]) then
      self.remote.anchor = { group = a[1], map = a[2], x = a[3], y = a[4] }
    end
  end
end

H.flags = function(self, msg, from)
  if self:_peer_goes_back(from) then return end -- written in a game its player is sent back from: it never happened
  -- both changed the same thing at once: asked now, before it waits below, while this game's write is still on its way
  msg.f, msg.v = self.sync:unwritten(msg.f, msg.v)
  -- In a shared scene the partner's writes wait for this game's copy of the scene to end (Coop:_scene_watch). Both run the
  -- same script a few frames apart: a flag the partner's copy has just set would send this copy down the other way of a
  -- check it has not reached yet (Rustboro's rival: FLAG_MET_RIVAL_RUSTBORO; the flower shop's FLAG_MET_PRETTY_PETAL_SHOP_OWNER),
  -- to another yes/no than the partner's, and each game would wait for ever for the other's answer to its own.
  -- Each held write keeps this game's own value of what it carries: one this game writes again before its copy ends is dropped
  -- (lib/flagsync.lua fresh).
  if self:_ql_replaying() or (self.life and not self.ingame) or self.rb_told or self.trio and self:_trio_old_story(from) then
    -- between a reset and the loaded game's new life there is no telling yet whether the partner keeps its own (_ql_release);
    -- while this game replays its Quest Log the recap rewrites flags and vars and its end reloads the saved ones, so a
    -- write applied now would be lost: it waits for the recap to end (Coop:_ql_release). A plain list: the recap itself writes
    -- values, so a "fresh" mark (own writes) would drop every held write.
    -- rb_told: this game went back to before a shared scene, and what the partner writes may be of a story it is about to undo.
    -- _trio_old_story: that seat is still in the game a checkpoint load replaced here.
    self.ql_held[#self.ql_held + 1] = { msg = msg, from = from, n = self:_peer_n_of(from) }
  else
    self:_flags_in(msg)
  end
end

H.gf = function(self, msg, from)
  local id = int(msg.id)
  if id and id <= self.gift_last then return end -- already here (the server sends again what is not in a joint save)
  if id then self.gift_last = id end
  if msg.k == "rb" then -- the reserve's Pokémon back from a trio battle (lib/coop_pick.lua); taken now, counted in turn
    if self.trio then self:_lend_on_rb(msg) end
    if #self.gift_q == 0 then self:_applied({ msg = msg }) else self.gift_q[#self.gift_q + 1] = { lent = true, msg = msg } end
    return
  end
  if msg.k == "br" then -- leftovers: the result of a trainer pick the challenged reserve missed (lib/coop_pick.lua)
    self:_bpk_late(msg)
    self:_applied({ msg = msg })
    return
  end
  self:_gift_in(msg)
  local c = gifts.command(msg)
  if c then self.gift_q[#self.gift_q + 1] = { c = c, msg = msg } end
end

H.hi = function(self, msg)
  self:_on_hi(msg)
end

-- (a trio keeps it per seat: Coop:_trio_handle)
H.rd = function(self, msg)
  local h, p = int(msg.h), int(msg.p)
  if h and p then self.peer_rd = { h = h, p = p, old = msg.o == true } end
end

H.sd = function(self, msg)
  self.peer_n = int(msg.n) or self.peer_n
end

H.sk = function(self, msg)
  self:_on_claim(msg)
end

H.sc = function(self, msg, from)
  local p, r, k = int(msg.p), int(msg.r), int(msg.k)
  local l = int(msg.l) -- the rival's ball (0-2) once this game holds a line
  local sc = { p = p and p >= 0 and p <= 2 and p or nil, r = r and r >= 0 and r <= 2 and r or nil,
    k = k and K.PICK_COUNT and k >= 0 and k < K.PICK_COUNT and k or nil, -- k: a hack's starter screen's row
    l = l and l >= 0 and l <= 2 and l or nil }
  -- a trio keeps one per seat (the rival and the gate read seats 0 and 1); a duo's one partner
  if self.trio then
    local f = int(msg.from)
    if self.peers and peers.valid_seat(f) and f ~= self.seat then self.peers[f].sc = sc end
  else
    self.peer_sc = sc
  end
end

-- that seat needs its own view (reason) or no longer does
H.ov = function(self, msg, from)
  local seat = from or (self.is_host and 1 or peers.HOST_SEAT)
  self.ov_peer = self.ov_peer or {}
  self.ov_peer[seat] = own_view.valid(msg.r)
  self.ov_rev = (self.ov_rev or 0) + 1
end

-- partner bubbles: what that seat is busy with (lib/bubble.lua), or nothing
H.bz = function(self, msg, from)
  local seat = from or (self.is_host and 1 or peers.HOST_SEAT)
  self:_heard_bz(seat, msg)
  if self.watching == seat then self:_watch_bump() end -- the watched battle began or ended
end

--- Keeps what a seat's `bz` says: its kind and since when, and since when it has said it is free (`f`: an older client never
--- does).
function Coop:_heard_bz(seat, msg)
  self.bz_free = self.bz_free or {}
  self.bz_free[seat] = msg.f == true and (self.bz_free[seat] or self.frame) or nil
  self.bz_says = self.bz_says or {}
  self.bz_says[seat] = self.bz_says[seat] or msg.f == true -- this client says when it is free
  self.bz_peer = self.bz_peer or {}
  local k = bubble.valid(msg.k)
  self.bz_since = self.bz_since or {}
  if k ~= self.bz_peer[seat] then self.bz_since[seat] = self.frame end -- a hello resends the same kind: its time stays
  self.bz_peer[seat] = k
end

--- A seat left: what it was busy with goes with it (a kind kept would keep its old time when it comes back busy).
---@param seat integer
function Coop:_bz_drop(seat)
  if self.bz_peer then self.bz_peer[seat] = nil end
  if self.bz_since then self.bz_since[seat] = nil end
  if self.bz_free then self.bz_free[seat] = nil end
end

--- Since when the seat has been free (no battle, no script, no talk), or nil. `from` nil: the duo's partner.
function Coop:_free_since(from)
  local seat = from or (self.is_host and 1 or peers.HOST_SEAT)
  return self.bz_free and self.bz_free[seat] or nil
end

--- A partner in the room is in a battle, a script or a talk, by what its `bz` says (one that never says when it is free: not known, no).
---@return boolean
function Coop:_someone_reads()
  if not self:_partner_ok() then return false end
  for seat in pairs(self.bz_says or {}) do
    local here = not self.trio or self.peers ~= nil and self.peers[seat] ~= nil and self.peers[seat].present == true
    if here and not self:_free_since(seat) then return true end
  end
  return false
end

-- the summary of that seat's solo battle (lib/watch.lua), for the panel of whoever watches it
H.bs = function(self, msg, from)
  self:_on_bs(msg, from)
end

-- the partner asks to see this screen, and the answer (lib/coop_watch.lua; the picture itself never passes through scripts)
H.wv = function(self, msg)
  self:_on_wv(msg)
end

H.wo = function(self, msg)
  self:_on_wo(msg)
end

H.ck = function(self, msg)
  if msg.on == true and type(msg.l) == "string" then self.ck_in = msg.l end -- applied in on_frame, once together
end

H.rq = function(self, msg)
  self:_on_request(msg)
end

H.ra = function(self, msg)
  self:_on_answer(msg)
end

H.tm = function(self, msg)
  self.screen:on_tm(msg.a, msg.pick, msg.ns == true)
end

-- where the partner's game is: "pre" (before the game), "speech" (a new game's intro), "named" (the
H.ts = function(self, msg, from)
  -- intro after its name's YES), "game"
  if screen.where_ok(msg.s) then self.screen:on_ts(msg.s, not self.trio, self.trio and from or nil, msg.lm == true, msg.sg == true) end -- "named2": FireRed's second name (the rival's)
end

-- Extreme+ failed in the pair battle just fought (lib/coop/ticks.lua)
H.ax = function(self)
  self:_aiplus_heard()
end

-- the partner's synced text prints fast (its own printer's sped-up state) or not
H.th = function(self, msg, from)
  self.screen:on_th(msg.h, self.trio and from or nil)
end

-- the partner confirmed boy (0) or girl (1) in a new game's intro
H.ig = function(self, msg, from)
  self.screen:on_ig(int(msg.g), self.trio and from or nil)
end

-- the partner's shared scene ended (a wait for both here goes on alone)
H.te = function(self, msg, from)
  self.screen:on_te(self.frame, self.trio and from or nil)
end

-- the waits of a shared scene the partner's game is past: none of them gets a press of theirs
H.td = function(self, msg, from)
  self.screen:on_td(msg.k, msg.e, self.frame, self.trio and from or nil)
end

-- the partner pressed on a box ("both" dialogue mode)
H.tb = function(self, msg, from)
  self.screen:on_tb(msg.k, int(msg.r), self.frame, int(msg.n), self.trio and from or nil)
  self:_ls_own_run(from)
end

H.zq = function(self, msg, from)
  self:_on_ls_request(msg, from)
end

-- the partner went back to before the shared scene k: this game too, if it still keeps that state. Either way it tells its story
-- again (once it is back), marked with the same k: the partner waits for it before taking this game's story in (Coop:_rb_waits)
H.zb = function(self, msg)
  local two, k = self.two_languages == true, msg.k
  if two then k = msg.rk end -- the script's position as the reference names it (lib/coop/langs.lua)
  if type(k) ~= "string" or #k > 40 then return end
  local snap, mine = self.snap, nil
  if snap then
    if two then mine = self:_lang_key(snap.p, snap.s) else mine = snap.key end
  end
  if mine == k and not self.rbf then self:_rollback("the partner went back") end
  self.sync:forget() -- of the story that is undone
  self.state_due = true
  if two then self.state_rzb = k else self.state_zb = k end
end

-- the sender's copy of shared scene k ran to its end with its partners there: it will not go back to before it on its own
H.zo = function(self, msg, from)
  local sn = self.snap
  if sn and sn.key == msg.k then sn.over[from or "p"] = true end
end

H.iv = function(self, msg, from)
  local s = int(msg.s)
  if not s or self.free then return end
  local p = msg.p
  -- two languages: the moment comes by its name ("rp"); an unknown one matches no moment of this game
  if self.two_languages or msg.rp ~= nil then p = self:_lang_own(msg.rp) or {} end
  local o = self.invite_out
  if o and o.ask and msg.a == true and o.p == p then -- both asked about the same moment: each asking is the other's Go
    return self:send({ t = "iy", s = s, to = from })
  end
  local new, i = { s = s, p = p, go = false, ask = msg.a == true, from = from }, self.invite_in
  if i and i.also and i.also.from == from then i.also = nil end -- their newer question counts
  if i and i.from ~= from and not i.go then -- a trio: the other two ask, and each waits for this player's answer
    if i.ask and new.ask and i.p == new.p then -- about the same moment: one answer for both
      new.also = { s = i.s, from = i.from }
      self.invite_in = new
    else -- about two moments: one question after the other
      self.invite_next = new
    end
  else
    self.invite_in = new
    if self.invite_next and self.invite_next.from == from then self.invite_next = nil end
  end
end

-- the partner said Go to this player's invitation (or accepted the "ask")
H.iy = function(self, msg, from)
  local o = self.invite_out
  if o and o.s == int(msg.s) and not o.ok and (not o.need or self:_trio_invite_ok(o, from)) then -- a trio: all it went to
    o.ok = true
    if o.ask then self:notify(say("note.partner_accepted", o.who or self:_partner_name())) end
  end
end

H.sf = function(self, msg)
  self:_on_follow(msg)
end

H.lf = function(self, msg)
  self:_on_lift(msg)
end

H.sb = function(self, msg)
  self:_on_back(msg)
end

H.sb_a = function(self, msg)
  self:_on_back_answer(msg)
end

H.sf_no = function(self, msg, from)
  self:_on_follow_no(msg, from)
end

H.ix = function(self, msg, from)
  self:_on_invite_clear(msg, from)
end

H.ru = function(self, msg)
  if not self.is_host then
    self.host_rules = rules.merge(msg.r) -- only the shared keys count (rules.over)
    self.host_hold = msg.hold == true
    self:_story_named(msg.cl)
    -- the portal writes the agreed values (settings.shared) into this guest's game slot on every one (settings.host_cfg.n)
    self.ru_n = self.ru_n + 1
    self.rules_rev = self.rules_rev + 1
  end
end

-- the host's own-randomizer mode bits and seed (written here by _own_rnd_tick)
H.ro = function(self, msg)
  -- whole numbers only: the state is applied on every tick from here on (lib/coop/own.lua), and anything else raises there
  local m, s = int(msg.m), int(msg.s)
  if not self.is_host and rnd.OWN_SYNC and m and s and (msg.c == nil or int(msg.c)) and (msg.o == nil or int(msg.o)) then
    self.own_rnd = { m = m, s = s, c = int(msg.c), o = int(msg.o) }
  end
end

-- the host's own-randomizer flags and trainer ID (written here by _own_tid_tick)
H.rt = function(self, msg)
  local m, id = int(msg.m), int(msg.id)
  if not self.is_host and rnd.TID_SYNC and m and id and id >= 0 and id <= 0xFFFFFFFF then self.own_tid = { m = m, id = id } end
  -- the host's difficulty mode (dm = the flags' bits, dv = the vars' values) rides on the same message; a host without
  -- them (an older build) or a malformed pair leaves the guest's own mode alone
  if not self.is_host and rnd.MODE_SYNC then
    local d = { m = int(msg.dm), v = msg.dv }
    if rnd.mode_valid(d) then self.own_mode = d end
  end
  -- the host's WHOLE hack configuration (hf = its flags' bits, hv = its vars' values; data/hackcfg.lua), which the guest
  -- writes instead of dm/dv's subset; a host without them (an older build) leaves the guest on dm/dv
  if not self.is_host and msg.hf ~= nil then
    local st = rnd.cfg_unpack(rules.hack(), int(msg.hf), msg.hv)
    if st then self.own_cfg = st end
  end
  -- the host's answers the guest follows (fv; data/hackcfg.lua follow); a host without them, or a malformed list, leaves the guest's own
  if not self.is_host and msg.fv ~= nil then
    local fv = rnd.follow_valid(rules.hack(), msg.fv)
    if fv then self.own_follow = fv end
  end
end

-- the partner's chosen fast-forward factor
H.ff = function(self, msg, from)
  self:_x_on_ff(msg, from)
end

H.xw = function(self, msg, from)
  self:_x_on_xw(msg, from)
end

H.px = function(self, msg, from)
  self:_x_on_px(msg, from)
end

H.qs = function(self, msg, from)
  self:_on_signal(msg, from)
end

-- the partner's clean/assisted bit for the pair achievements
H.ac = function(self, msg)
  self:_x_on_ac(msg)
end

-- the partner's fallen areas and owned species (Soul Link; lib/challenge.lua)
H.cl = function(self, msg, from)
  -- as H.flags: what a game its player is sent back from tells never happened. A fall there would bury this game's linked
  -- Pokémon for good; the loaded game's new life tells its own again (lib/challenge.lua peer_life)
  if self:_peer_goes_back(from) then return end
  self.challenge:on_message(msg)
end

-- the partner owes a cage match, and how the last one ended in its game (lib/coop/cage.lua)
H.cg = function(self, msg)
  self:_cage_on_msg(msg)
end

-- the partner's Pokédex "seen" (rule seen "shared"): kept until the next sync tick adds it here
H.dx = function(self, msg, from)
  if self:_peer_goes_back(from) then return end -- as H.flags: a species seen in a game that is thrown away was never seen
  if type(msg.s) == "string" and #msg.s == save.DEX_BYTES * 2 and not msg.s:find("[^%x]") then
    local s, old = pair.unhex(msg.s), self.dex_in
    if old then s = s:gsub("()(.)", function(i, c) return string.char(c:byte() | old:byte(i)) end) end
    self.dex_in = s
  end
end

H.state = function(self, msg, from)
  if self.peer_hi and self.peer_hi.x == true then return end -- the partner has to load: the story of the game it throws away
  self:_rb_heard(msg, from)
  self.pending_state = msg
  self.sync:open(nil, true)
  self.last_sent = nil -- their hello: they may have dropped our avatar (a silence only they noticed), our position again
end

H.pb = function(self, msg, from)
  self:_on_pair_request(msg, from)
end

H.pb_ok = function(self, msg, from)
  local r = self.pb_request
  if not r or msg.s ~= r.sid then return end -- reply to another request (already cancelled)
  self.pb_request = nil
  local tid = int(msg.tid)
  if tid and tid >= 0 and tid <= 0xFFFFFFFF then self:_pair_begin(r, tid, from) end
end

H.pb_no = function(self, msg)
  local r = self.pb_request
  if not r or msg.s ~= r.sid then return end
  local invalid = msg.why == "invalid request"
  if invalid then r.invalid = (r.invalid or 0) + 1 end
  if msg.why == "crossed" then -- both found a wild Pokémon at once: the host decides (theirs wins); does not count
    self.pb_retry_at = self.frame + M.WB_RETRY_EVERY
  elseif r.pick then -- the second fighter is not ready yet (its game is still finishing something): a few tries, then cancel
    if r.tries < M.PB_RETRIES then
      r.tries = r.tries + 1
      self.pb_retry_at = self.frame + M.PB_RETRY_EVERY
    else
      self.pb_request = nil
      self:_bpk_clear("refused", false)
    end
  elseif msg.why ~= "no_mons" and not (invalid and r.invalid > M.PB_INVALID_RETRIES) and (r.role == 1 or r.duel) and r.tries < (r.wild and M.WB_RETRIES or M.PB_RETRIES) then
    r.tries = r.tries + 1
    self.pb_retry_at = self.frame + (r.wild and M.WB_RETRY_EVERY or M.PB_RETRY_EVERY)
    if r.tries == 2 and not r.wild then self:notify(say("note.wait_partner", self:_partner_name())) end -- up to ten seconds of a still screen: why
  else
    self.pb_request = nil
    if r.role == 1 then self.pb_fallback = r.wild and "wild" or "trainer" end
    self:dbg("pair battle refused by the partner: " .. tostring(msg.why))
    if msg.why == "no_mons" then self:notify(say("note.pb_no_mons")) else self:notify(say("note.pb_refused")) end
  end
end

H.vl = function(self, msg)
  self.pair:on_vl(msg)
end

H.ps = function(self, msg)
  self.pair:on_ps(msg)
  -- (empty in the Final Duel: nothing is chosen; one of a session that is over says nothing)
  if self.pair:mine(msg) and type(msg.sp) == "table" and #msg.sp > 0 then
    self:notify(self:_picks_note(msg.sp))
  end
end

H.pm = function(self, msg)
  self.pair:on_pm(msg)
end

H.iu = function(self, msg)
  self.pair:in_order(self.pair.on_iu, msg)
end

H.lq = function(self, msg)
  self.pair:in_order(self.pair.on_lq, msg)
end

H.la = function(self, msg)
  self.pair:on_la(msg)
end

H.cs = function(self, msg)
  self.pair:in_order(self.pair.on_cs, msg)
end

H.ct = function(self, msg)
  self.pair:in_order(self.pair.on_ct, msg)
end

H.pk = function(self, msg, from)
  -- a trio: every game heartbeats, so only the one this battle is with says whether it is still in it
  local with = self.trio and self.pair.o and self.sid_seat[self.pair.o.sid]
  if with and from ~= with then return end
  if self.pair:on_pk(msg, M.KEEPALIVE_EVERY) then
    self:_pair_lost("the battle got stuck (10 s waiting for your partner's game)", true, nil, "note.pair_cancelled_silent")
  end
end

H.sy = function(self, msg)
  self.npcs:on_service(msg, { frame = self.frame })
end

H.fq = function(self, msg, from)
  self.npcs:on_obstacle(msg, { frame = self.frame, from = from, apart = policy.individual })
end

H.tw = function(self, msg)
  self.npcs:on_trainer(msg, { frame = self.frame })
end

H.tx = function(self, msg)
  self.npcs:on_exclaim(msg, { frame = self.frame })
end

H.pc = function(self, msg, from)
  if msg.s ~= self:_pair_sid() then return end -- from a previous battle
  if msg.s == nil and not self.pb_request then return end -- names none, and there is none: a trade under way is left alone
  -- (a partner only tells this when its game stopped hearing this one: see the `tell` callers of _pair_lost)
  self:_pair_lost("your partner cancelled it (" .. tostring(msg.why) .. ")", false, nil, "note.pair_cancelled_silent")
end

H.away = function(self, msg, from)
  if msg.on == true then self:_away_on(from or 0) else self:_away_back(from or 0) end
end

H.peer_joined = function(self, msg)
  if self.trio then
    self:_trio_peer_joined(msg)
  else
    if not self.partner_present then self.story_apart = true end
    self.partner_present = true
    if self.peer_rd then self.peer_rd.stale = true end -- it may have played on while away
    self.sync:met()
    self.peer_said = nil -- the game that comes tells who it is
    self:_lang_apply()
    self:_pp_reset()
    self:_away_drop(0)
    self:_screen_drop() -- whoever comes has not asked to see this screen
    self:_screen_meets(msg.pid)
    self.x.peer_ff = nil -- it tells its own again; an older build never does
    -- A seat taken back over a dead connection comes as peer_left and peer_joined at once, between two extras ticks: the tick
    -- never sees the partner gone, so this game would never tell its wish again while the partner, which was out of the room,
    -- forgot it (and its data would stay frozen on the portal)
    self:_x_partner_reset()
    self.last_peer = self.frame
    self:notify(say("note.partner_joined"))
    self.last_sent = nil
    self:_hello()
    self:_pk_ask() -- a new arrival makes the relay forget what was asked before
  end
end

H.peer_left = function(self, msg)
  if self.trio then
    local s = math.tointeger(msg.seat)
    if s and self.peers and self.peers[s] and self.peers[s].present then self:_trio_left(s, msg.quit == true) end
  else
    self.partner_present, self.remote, self.peer_sc = false, nil, nil
    self.sync:cut()
    self.npcs:partner_at()
    if msg.quit == true then self.host_rules = nil end -- a host that drops leaves the room's rules in force (a trio: _trio_left)
    self:_pp_reset()
    self:_away_drop(0)
    self:_bz_drop(self.is_host and 1 or peers.HOST_SEAT)
    self:_screen_drop()
    self.peer_bad, self.peer_bn, self.peer_dg, self.peer_bbad = nil, nil, nil, nil -- the next partner tells its own build (and its run)
    self.peer_said = nil
    self:_lang_apply()
    self.reqs, self.mine, self.lock_batch = {}, {}, nil -- a request does not outlive the pair
    self.rules_rev = self.rules_rev + 1
    self.peer_hi = nil
    self.pending_state = nil -- its story still waiting (this game at the title, or in a battle): told again if it comes back
    self:_pieces_drop()
    if self.cp_req then self.cp_req, self.cp_rev = nil, self.cp_rev + 1 end -- nobody left to answer (a trio: _trio_left)
    self.x.peer_ff = nil
    if msg.quit == true then self.x.with = nil end -- they left the room: nothing from now on happened with them (a drop keeps it)
    self.screen.want, self.screen.peer, self.screen.peer_auto = nil, nil, nil
    self.screen:partner_left()
    self.invite_out, self.invite_in, self.invite_next = nil, nil, nil -- an invitation does not outlive the pair
    self.follow, self.lead, self.follow_in, self.sb_gave = nil, nil, nil, nil -- nor a crossing to follow (a request or a wait lets go next frame)
    local lost
    if msg.quit == true then
      self:_claims_quit() -- the balls it held in a choice are free
      self.challenge:forget(); self:_unpair() -- they left on purpose: no pause, and nothing waits for them
      self:_ob_drop(function() return true end, "the partner left the room", true)
      -- the story still waits for a partner while this game stays in the room (lib/together.lua), unless it is played freely
      self:notify(say(self:_rules().free_mode and "note.seat_left" or "note.partner_quit", self:_partner_name()))
    else
      lost = "note.pair_cancelled_lost"
      self:notify(say("note.partner_gone"))
    end
    self:_pair_lost("the partner has disconnected", nil, nil, lost)
  end
end

-- the answer to this game's own save ask (Coop:_save_tick reads it); another type or sid falls through
H.sr = function(self, msg)
  if self.native_save and msg.s == self.native_save.sid then
    self.native_save.answer = msg
    return
  end
  return false
end

-- the answer to this game's own save ask (Coop:_save_tick reads it); another type or sid falls through
H.sg = function(self, msg)
  if self.native_save and msg.s == self.native_save.sid then
    self.native_save.answer = msg
    return
  end
  return false
end

-- a save answer: this game's own ask first, then the held ask of the partner (the partner gave it up)
H.sx = function(self, msg)
  if self.native_save and msg.s == self.native_save.sid then
    self.native_save.answer = msg
    return
  end
  if self.sv_held and msg.s == self.sv_held.msg.s then
    self.sv_held = nil -- the partner gave that save up
    return
  end
  return false
end

-- a partner's save ask: this game's own ask, a held ask, a lower seat's ask; otherwise the trade's message of the same type
H.sv = function(self, msg, from)
  if self.native_save then
    -- both asked at once one controller plays both windows): the host's ask goes on and the guest's game joins it
    local ns = self.native_save
    if self.trio then
      -- in a trio the lowest seat that asks leads (the host's ask wins). A game that asks, or follows a higher seat's ask,
      -- joins a lower seat's. It says nothing to a higher seat's ask while it follows another: that seat joins the same lower ask
      -- when it reaches it, and a "busy" from here could reach it first and cancel its ask for everyone. The leader itself still
      -- answers busy: its own "sv" went out first, so the higher seat has joined it by the time the busy arrives (and ignores it).
      local lead, open = ns.lead or self.seat, ns.state ~= "go" and not ns.answer
      if open and from and from < lead then self:_save_join(msg, ns.state == "ask" and "both asked" or "a lower seat asked", from)
      elseif not (open and from and from > lead and lead ~= self.seat) then self:send({ t = "sx", s = msg.s, why = "busy" }) end
    elseif ns.state == "ask" and not ns.answer and not self.is_host then self:_save_join(msg, "both asked")
    else self:send({ t = "sx", s = msg.s, why = "busy" }) end
  elseif not self.trade.s and (self.trio or not self:_free_for_pair()) then
    -- this game may be in its own save questions; the ask waits (Coop:_save_tick). In a trio: a free game waits too, for
    -- SV_GATHER frames, when a present seat lower than the asker could be asking as well (two windows of one PC pressed together:
    -- the asks cross on their way). Of the asks that reach it, it keeps the lowest seat's (the one the others join) and says
    -- nothing to the higher ones (their seats join it as well). An ask no lower seat can cross is followed at once.
    local h = self.sv_held
    if self.trio and h and h.from and from and from > h.from then
      -- a higher seat's ask: the held one leads it
    elseif self.trio and self:_free_for_pair() and not self:_sv_lower(from) then
      self.sv_held = nil
      self:_sv_follow(msg, from) -- the lowest seat that can ask: it leads, this game follows it now
    else
      local gather = self.trio and self:_free_for_pair()
      self.sv_held = { msg = msg, from = from, gather = gather, until_ = self.frame + (gather and M.SV_GATHER or M.SV_HOLD) }
    end
  elseif self.trio and self:_sv_follows_lower(from) then
    -- our script already follows a lower seat's ask; this higher seat joins that ask too when it reaches it, and a "busy"
    -- from here could reach it first and cancel the save for everyone. Nothing is said.
  else
    return false
  end
end

-- the screen sync's (with k); a trade's "ta" (no k) goes to the trade
H.ta = function(self, msg, from)
  if msg.k == nil then return false end
  self.screen:on_ta(msg.k, int(msg.r), self.frame, self.trio and from or nil)
end

for _, ty in ipairs({ "zr", "zg", "zx", "zn", "zu" }) do
  H[ty] = function(self, msg, from)
    self:_on_ls(ty, msg, from)
  end
end

for _, ty in ipairs({ "nm", "ns" }) do
  H[ty] = function(self, msg, from)
    -- a trio: a sender below this seat is "the host" for this game; from names the sender
    local host = self.is_host
    if self.trio then host = not (from ~= nil and from < self.seat) end
    self.npcs:on_message(ty, msg, host, self.frame, from)
  end
end

for _, ty in ipairs({ "nt", "ne" }) do
  H[ty] = function(self, msg, from)
    self.npcs:on_talk(ty, msg, { frame = self.frame, box = self.box, mem = self.env.mem, from = from })
  end
end

--- A partner's or the relay's message: classify it by sender (seat, build, a load under way), then hand it to the handler of its type.
---@param msg table the decoded message; `t` is its type
function Coop:_handle(msg)
  local t, from = msg.t, nil
  if t == "flags" and self.trio and int(msg.from) == self.seat then return self.sync:back(msg.w) end -- this game's own write, passed on
  if FROM_PEER[t] then
    self.last_peer = self.frame
    -- something from them arrives again: together once more (position and story again). Their going away is not that.
    if self.peer_silent and not (t == "away" and msg.on == true) then
      self.peer_silent = false
      local e = self.aways and self.aways[self.trio and int(msg.from) or 0]
      if not (e and e.said) then self:notify(say("note.partner_back")) end -- else "back at the game" says it
      self.last_sent = nil
      self:_hello(true)
    end
    if self.trio then -- the same, per seat (lib/coop_trio.lua)
      local drop
      drop, from = self:_trio_from(t, msg)
      if drop then return end
    else
      -- the partner's build and ROM; with another ROM nothing of theirs is taken but what tells it again
      if IDENT[t] then self:_peer_ident(msg) end
      if self.peer_bad == "rom" or self.peer_bad == "cfg" then return end -- another run started is refused like another ROM
      -- a load under way: what the partner's game sent before its new game's first "hi" is from the game being replaced
      local x = self.cp_expect
      if x and not x.peer and not CP_THROUGH[t] and not CP_TYPES[t] then
        if t == "tq" then self:send({ t = "tn", s = msg.s, why = "busy" }) end -- its player is told, not left waiting
        return
      end
    end
  elseif self.trio and Coop.PICK_TYPES[t] then -- the trainer pick; its messages echo, so this game's own come back too
    return self:_bpk_on(t, msg)
  elseif self.trio and TRIO_SEAT[t] then -- the scene barrier's rounds count per seat, so they need the sender's seat
    local drop
    drop, from = self:_trio_from(t, msg)
    if drop then return end
  end
  -- any later message of a partner that put the game down ends that (an app that comes back without saying so)
  if t ~= "away" and (FROM_PEER[t] or TRIO_SEAT[t]) then self:_away_back(from or 0) end
  if self.trio and not self.is_host and peers.OF_HOST[t] and from ~= peers.HOST_SEAT then return end
  if CP_TYPES[t] and self:_pp_refuses(t, msg, from) then return end -- a partner that has not shown to be of the pair
  if t == "flags" or t == "state" then puzzle.note(self:_their_pieces(from or int(msg.from)), msg) end
  if t == "hi" and type(msg.l) == "string" then self:_story_said(msg, from) end
  if from and self:_trio_handle(t, msg, from) then return end
  if CP_TYPES[t] then return self:_cp_on_msg(t, msg) end
  local handler = H[t]
  if handler and handler(self, msg, from) ~= false then return end
  if trade.TYPES[t] then self.trade:on_msg(msg) end
end
