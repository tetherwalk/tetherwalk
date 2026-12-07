-- SPDX-License-Identifier: GPL-3.0-or-later

-- What the coop client does with each message that arrives: Coop:_handle classifies the message by sender (a trio's seat, the
-- partner's build and ROM, a checkpoint load under way) and hands it to the handler registered for its type in `H`. A handler returns
-- false when the message is not its own (a trade's "ta", "sv"... with no pending ask), and the trade module then takes it.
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
local say, SERVER_NOTE, M, Coop, int = C.say, C.SERVER_NOTE, C.M, C.Coop, C.int
local W = require("lib.coop.wire")
local FROM_PEER, CP_TYPES, IDENT, CP_THROUGH, TRIO_SEAT = W.FROM_PEER, W.CP_TYPES, W.IDENT, W.CP_THROUGH, W.TRIO_SEAT


local H = {} -- message type -> handler(self, msg, from); false means "not mine": the trade tries it

H.joined = function(self, msg)
  self.joining = nil
  self.in_room, self.room, self.is_host = true, msg.room, msg.host == true
  self.partner_present = msg.peer == true
  self.last_peer = self.frame
  self:_trio_joined(msg) -- a trio room's seat and peers
  if self.target then
    local seat = self.trio and self.seat or (self.is_host and 0 or 1)
    self.link = { addr = self.target[1], port = self.target[2], room = msg.room, seat = seat }
  end
  self.hi_key = nil
  self:_art()
  -- "Play alone" makes a room of its own on the device's relay; "Room X. Share this code with your partner" in a game
  -- played alone is a box about a partner nobody expects (the portal's Room page lets the player invite one: unquiet)
  if self.partner_present or not self.quiet_room then
    -- the portal never prints the room code in a notice (a stream would show it): its Room page and the menu show the code on purpose
    if self:_portal() then
      self:notify(say(self.partner_present and "note.room_ready_nocode" or "note.room_wait_nocode"))
    else
      self:notify(say(self.partner_present and "note.room_ready" or "note.room_wait", tostring(msg.room)))
    end
  end
  if self.partner_present then self:_hello() end
end

H.trio = function(self, msg)
  if self.trio then self:_trio_news(msg) end
end

H.pong = function(self, msg)
  if self.ping_at then self.rtt, self.ping_at = self.frame - self.ping_at, nil end
end

H.promoted = function(self, msg)
  self.is_host, self.host_rules, self.mine = true, nil, {}
  self:_art()
end

H.error = function(self, msg)
  self:dbg("server error: " .. tostring(msg.code) .. " " .. tostring(msg.msg))
  local room = tostring(self.joining and self.joining.room or self.room or "")
  if msg.code == "no_such_room" then self:event("no_room", { room = room }, SERVER_NOTE.no_such_room)
  elseif msg.code == "room_full" then self:event("room_full", { room = room }, SERVER_NOTE.room_full)
  elseif msg.code == "server_busy" then self:event("server_full", nil, SERVER_NOTE.server_busy)
  else self:event("server_refused", { reason = tostring(msg.code) }, "note.server_error") end
  if not self.in_room and self.link then -- going back to the room
    if msg.code == "no_such_room" then self.link = nil; self:_unpair() else self:disconnect() end
  end
  self.joining = nil -- a join the server refused is not tried again
end

H.pos = function(self, msg)
  local g, m, x, y, d = int(msg.g), int(msg.m), int(msg.x), int(msg.y), int(msg.d)
  if g and m and x and y and d then
    self.remote = { group = g, map = m, x = x, y = y, dir = d, elev = int(msg.e) or 3, gender = int(msg.s) or 0,
      var = art.variant_of(int(msg.v) or 0), fol = int(msg.f) }  -- fol: the partner's follower graphics id, nil when none
    self.steps = partner.take_step(self.steps, msg.ma, g, m) -- the partner's step, replayed by the ghost
    local a = type(msg.a) == "table" and msg.a
    if a and int(a[1]) and int(a[2]) and int(a[3]) and int(a[4]) then
      self.remote.anchor = { group = a[1], map = a[2], x = a[3], y = a[4] }
    end
  end
end

H.flags = function(self, msg)
  -- In a shared scene the partner's writes wait for this game's copy of the scene to end (Coop:_scene_watch). Both run the
  -- same script a few frames apart: a flag the partner's copy has just set would send this copy down the other way of a
  -- check it has not reached yet (Rustboro's rival: FLAG_MET_RIVAL_RUSTBORO; the flower shop's FLAG_MET_PRETTY_PETAL_SHOP_OWNER),
  -- to another yes/no than the partner's, and each game would wait for ever for the other's answer to its own.
  -- Each held write keeps this game's own value of what it carries: one this game writes again before its copy ends is dropped
  -- (lib/flagsync.lua fresh).
  if self:_ql_replaying() then
    -- while this game replays its Quest Log the recap rewrites flags and vars and its end reloads the saved ones, so a
    -- write applied now would be lost: it waits for the recap to end (Coop:_ql_release). A plain list: the recap itself writes
    -- values, so a "fresh" mark (own writes) would drop every held write.
    self.ql_held[#self.ql_held + 1] = msg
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
  local c = gifts.command(msg)
  if c then self.gift_q[#self.gift_q + 1] = { c = c, msg = msg } end
end

H.hi = function(self, msg)
  self:_on_hi(msg)
end

-- (a trio keeps it per seat: Coop:_trio_handle)
H.rd = function(self, msg)
  local h, p = int(msg.h), int(msg.p)
  if h and p then self.peer_rd = { h = h, p = p } end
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
  self.bz_peer = self.bz_peer or {}
  self.bz_peer[seat] = bubble.valid(msg.k)
  if self.watching == seat then self:_watch_bump() end -- the watched battle began or ended
end

-- the summary of that seat's solo battle (lib/watch.lua), for the panel of whoever watches it
H.bs = function(self, msg, from)
  self:_on_bs(msg, from)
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
H.ts = function(self, msg)
  -- intro after its name's YES), "game"
  if screen.where_ok(msg.s) then self.screen.peer = msg.s end -- "named2": FireRed's second name (the rival's)
end

-- the partner's synced text prints fast (its own printer's sped-up state) or not
H.th = function(self, msg)
  self.screen:on_th(msg.h)
end

-- the partner confirmed boy (0) or girl (1) in a new game's intro
H.ig = function(self, msg)
  self.screen:on_ig(int(msg.g))
end

-- the partner's shared scene ended (a wait for both here goes on alone)
H.te = function(self, msg, from)
  self.screen:on_te(self.frame, self.trio and from or nil)
end

-- the partner pressed on a box ("both" dialogue mode)
H.tb = function(self, msg, from)
  self.screen:on_tb(msg.k, int(msg.r), self.frame, int(msg.n), self.trio and from or nil)
end

H.zq = function(self, msg, from)
  self:_on_ls_request(msg, from)
end

-- the partner went back to before the shared scene k: this game too, if it still keeps that state
H.zb = function(self, msg)
  if self.snap and self.snap.key == msg.k and not self.rbf then self:_rollback("the partner went back") end
end

H.iv = function(self, msg, from)
  local s = int(msg.s)
  if s and not self.free then self.invite_in = { s = s, go = false, ask = msg.a == true, from = from } end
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

H.sf_no = function(self, msg, from)
  self:_on_follow_no(msg, from)
end

H.ix = function(self, msg, from)
  self:_on_invite_clear(msg, from)
end

H.ru = function(self, msg)
  if not self.is_host then
    self.host_rules = rules.merge(msg.r) -- only the shared keys count (rules.over)
    -- the portal writes the agreed values (settings.shared) into this guest's game slot on every one (settings.host_cfg.n)
    self.ru_n = self.ru_n + 1
    self.rules_rev = self.rules_rev + 1
  end
end

-- the host's own-randomizer mode bits and seed (written here by _own_rnd_tick)
H.ro = function(self, msg)
  if not self.is_host and rnd.OWN_SYNC then self.own_rnd = { m = tonumber(msg.m), s = tonumber(msg.s), c = tonumber(msg.c), o = tonumber(msg.o) } end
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

H.xw = function(self, msg)
  self:_x_on_xw(msg)
end

H.px = function(self, msg)
  self:_x_on_px(msg)
end

H.qs = function(self, msg)
  self:_on_signal(msg)
end

-- the partner's clean/assisted bit for the pair achievements
H.ac = function(self, msg)
  self:_x_on_ac(msg)
end

-- the partner's fallen areas and owned species (Soul Link; lib/challenge.lua)
H.cl = function(self, msg)
  self.challenge:on_message(msg)
end

-- the partner's Pokédex "seen" (rule seen "shared"): kept until the next sync tick adds it here
H.dx = function(self, msg)
  if type(msg.s) == "string" and #msg.s == save.DEX_BYTES * 2 and not msg.s:find("[^%x]") then
    local s, old = pair.unhex(msg.s), self.dex_in
    if old then s = s:gsub("()(.)", function(i, c) return string.char(c:byte() | old:byte(i)) end) end
    self.dex_in = s
  end
end

H.state = function(self, msg)
  self.pending_state = msg
  self.last_sent = nil -- their hello: they may have dropped our avatar (a silence only they noticed), our position again
end

H.pb = function(self, msg, from)
  self:_on_pair_request(msg, from)
end

H.pb_ok = function(self, msg, from)
  local r = self.pb_request
  if not r or msg.s ~= r.sid then return end -- reply to another request (already cancelled)
  self.pb_request = nil
  if int(msg.tid) then self:_pair_begin(r, int(msg.tid), from) end
end

H.pb_no = function(self, msg)
  local r = self.pb_request
  if not r or msg.s ~= r.sid then return end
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
  elseif msg.why ~= "no_mons" and (r.role == 1 or r.duel) and r.tries < (r.wild and M.WB_RETRIES or M.PB_RETRIES) then
    r.tries = r.tries + 1
    self.pb_retry_at = self.frame + (r.wild and M.WB_RETRY_EVERY or M.PB_RETRY_EVERY)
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
  if type(msg.sp) == "table" and #msg.sp > 0 then -- (empty in the Final Duel: nothing is chosen)
    self:notify(self:_picks_note(msg.sp))
  end
end

H.pm = function(self, msg)
  self.pair:on_pm(msg)
end

H.iu = function(self, msg)
  self.pair:on_iu(msg)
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

H.pk = function(self, msg)
  if self.pair:on_pk(msg, M.KEEPALIVE_EVERY) then
    self:_pair_lost("the battle got stuck (10 s waiting for your partner's game)", true)
  end
end

H.sy = function(self, msg)
  self.npcs:on_service(msg, { frame = self.frame })
end

H.fq = function(self, msg)
  self.npcs:on_obstacle(msg, { frame = self.frame })
end

H.tw = function(self, msg)
  self.npcs:on_trainer(msg, { frame = self.frame })
end

H.tx = function(self, msg)
  self.npcs:on_exclaim(msg, { frame = self.frame })
end

H.pc = function(self, msg, from)
  if msg.s ~= self:_pair_sid() then return end -- from a previous battle
  self:_pair_lost("your partner cancelled it (" .. tostring(msg.why) .. ")", false)
end

H.peer_joined = function(self, msg)
  if self.trio then
    self:_trio_peer_joined(msg)
  else
    self.partner_present = true
    self.last_peer = self.frame
    self:notify(say("note.partner_joined"))
    self.last_sent = nil
    self:_hello()
  end
end

H.peer_left = function(self, msg)
  if self.trio then
    local s = math.tointeger(msg.seat)
    if s and self.peers and self.peers[s] and self.peers[s].present then self:_trio_left(s, msg.quit == true) end
  else
    self.partner_present, self.remote, self.host_rules, self.peer_sc = false, nil, nil, nil
    self.peer_bad, self.peer_bn, self.peer_dg, self.peer_bbad = nil, nil, nil, nil -- the next partner tells its own build (and its run)
    self.reqs, self.mine, self.lock_batch = {}, {}, nil -- a request does not outlive the pair
    self.rules_rev = self.rules_rev + 1
    self.peer_hi = nil
    self.screen.want, self.screen.peer = nil, nil
    self.screen:forget()
    self.invite_out, self.invite_in = nil, nil -- an invitation does not outlive the pair
    self.follow, self.lead, self.follow_in = nil, nil, nil -- nor a crossing to follow (a request or a wait lets go next frame)
    if msg.quit == true then self:_unpair() end -- they left on purpose: no pause
    self:notify(say("note.partner_gone"))
    self:_pair_lost("the partner has disconnected")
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
  if FROM_PEER[t] then
    self.last_peer = self.frame
    if self.peer_silent then -- something from them arrives again: together once more (position and story again)
      self.peer_silent = false
      self:notify(say("note.partner_back"))
      self.last_sent = nil
      self:_hello()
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
      if x and not x.peer and not CP_THROUGH[t] and not CP_TYPES[t] then return end
    end
  elseif self.trio and Coop.PICK_TYPES[t] then -- the trainer pick; its messages echo, so this game's own come back too
    return self:_bpk_on(t, msg)
  elseif self.trio and TRIO_SEAT[t] then -- the scene barrier's rounds count per seat, so they need the sender's seat
    local drop
    drop, from = self:_trio_from(t, msg)
    if drop then return end
  end
  if from and self:_trio_handle(t, msg, from) then return end
  if CP_TYPES[t] then return self:_cp_on_msg(t, msg) end
  local handler = H[t]
  if handler and handler(self, msg, from) ~= false then return end
  if trade.TYPES[t] then self.trade:on_msg(msg) end
end
