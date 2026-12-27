-- SPDX-License-Identifier: GPL-3.0-or-later

-- The way back to the saves of before. Two players that share an older pair (one of them said No to "Is this <name>?", or a NEW GAME made
-- a pair of its own) go back to it when both want to. Nothing of either pair is taken away: the game they leave is first saved in both
-- devices, in the pair it is of, and that pair is then the one they can go back to.
--
-- Either player asks for it (Coop:cp_back). The host leads, each step in a "kr" { s, p }:
--   want           guest -> host: its player asks for pair p
--   ask { q }      host -> guest: a number of the host's own
--   hi { n, q, h } guest -> host: that number back, one of its own, and a proof with each secret of the pair it has
--   who { n, h }   host -> guest: its number back, and the host's proofs
--   yes { n, h }   guest -> host: its player's word (h: a proof of it with the secret both showed, when they did)
--   no { n, why }
--   end { n, q, ok, h, why } host -> guest: all said yes and they go back (h as in "yes"), or not
-- The guests' players say yes first and the host's last. Asking for it is a yes, except on a device that has the secret of the pair when
-- another one could not show it: that player is told so, and asked. Until the last answer this game has no pair (Coop:_pp_park), so
-- nothing is saved, loaded or told to the portal, and a question nobody answers ends by itself.
--
-- With the last yes the pair they are in comes back, both games are saved in it, and only then the host names the older one ("kp") and
-- both load its newest save. With no moment to save both games, or a save that does not load, they stay where they were.
local checkpoint = require("lib.checkpoint")
local build = require("lib.build")
local peers = require("lib.peers")
local C = require("lib.coop.common")
local say, M, Coop = C.say, C.M, C.Coop

M.WB_ANSWER = 7200 -- frames each player has to answer (2 minutes)
M.WB_AGAIN = 3600  -- frames before the partner may ask again
M.WB_CALM = 3600   -- frames both games have to be still at the same time, once all said yes
M.WB_RETRY = 120   -- a save or a load the partner could not do now is asked again every 2 s
M.WB_LIST = 3      -- older pairs offered (the newest ones)

local HOST, GUEST, YES, GO = "back host", "back guest", "back yes", "back go"

function Coop:_wb_send(s, p, f, more)
  local msg = { t = "kr", s = s, p = p, to = self.trio and self.is_host and f or nil }
  for k, v in pairs(more or {}) do msg[k] = v end
  self:send(msg)
end

-- The guests' seats that are here
function Coop:_wb_seats() return self.trio and self:_trio_present() or { 1 } end

-- What this player's seat says of the partners' build: across builds nothing is loaded
function Coop:_wb_bad()
  if self.peer_bad then return true end
  for _, s in ipairs(self.trio and self:_trio_present() or {}) do if self.peers[s].bad then return true end end
  return false
end

-- Host: the ids of pair p that everybody here has, the newest first
function Coop:_wb_ids(p)
  local out = self.cp:ids(p)
  for _, f in ipairs(self:_wb_seats()) do
    local n, set, left = self.pp.names[f], {}, {}
    for _, id in ipairs(n and type(n.p[p]) == "table" and n.p[p] or {}) do set[id] = true end
    for _, id in ipairs(out) do if set[id] then left[#left + 1] = id end end
    out = left
  end
  return out
end

--- Host: the older pairs everybody here has a save of, newest first. The guests are told with the "kp".
---@return string[]
function Coop:_wb_list()
  local cp, pp, out = self.cp, self.pp, {}
  pp.backs = out
  if self:_wb_bad() then return out end
  for p in pairs(cp.idx.pairs) do
    if p ~= self.cp_pair and #self:_wb_ids(p) > 0 then out[#out + 1] = p end
  end
  table.sort(out, function(a, b)
    local ta, tb = cp:newest_t(a), cp:newest_t(b)
    if ta ~= tb then return ta > tb end
    return a < b
  end)
  while #out > M.WB_LIST do out[#out] = nil end
  return out
end

--- Guest: the host's list, of the pairs this device has a save of.
---@param list any
function Coop:_wb_told(list)
  local out = {}
  for _, p in ipairs(type(list) == "table" and list or {}) do
    if checkpoint.valid_pair(p) and p ~= self.cp_pair and #out < M.WB_LIST and #self.cp:ids(p) > 0 then out[#out + 1] = p end
  end
  self.pp.backs = out
end

--- The Saves screen's part: backs, the older pairs the players here can go back to, { p, name, t, zone }; back, what waits: "asked" (the
--- partner's answer) or "going" (all said yes: the games are being saved and loaded).
---@param v table
---@param together boolean
function Coop:_wb_view(v, together)
  local pp = self.pp
  if not pp then return end
  if pp.back and (pp.back.mine or pp.back.said) and not self:_pp_who() then v.back = "asked" elseif pp.turn then v.back = "going" end
  if not together or self:_wb_bad() then return end
  for _, p in ipairs(pp.backs or {}) do
    local newest
    for _, id in ipairs(self.cp:ids(p)) do
      local e = self.cp:find(p, id)
      if e and (not newest or e.t > newest.t) then newest = e end
    end
    if newest then
      v.backs = v.backs or {}
      v.backs[#v.backs + 1] = { p = p, name = self.pp_known[p] or "", t = newest.t, zone = newest.zone }
    end
  end
end

-- Whether a question may start now: no save or load under way, and no other question
function Coop:_wb_free()
  local pp = self.pp
  return not (pp.back or pp.turn or self:_pp_waiting() or #pp.asks > 0 or self.cp_out or self.cp_in or self.cp_load_out or self.cp_load_now or self.cp_expect
    or self.cp_req or self.cp_mine)
end

--- The player asks to go back to pair p's saves (the portal has told what it means).
---@param p string
---@return boolean ok
---@return string? why
function Coop:cp_back(p)
  local pp, offered = self.pp, false
  if not (self.cp and pp and checkpoint.valid_pair(p)) then return false, "no such saves" end
  for _, o in ipairs(pp.backs or {}) do offered = offered or o == p end
  if not offered then return false, "no such saves" end
  if not self:_partner_ok() or not self:_pp_proved() then return false, "play with your partner" end
  if self:_wb_bad() then return false, "your partner runs another version" end
  if not self:_wb_free() then return false, "a save or a load is already under way" end
  self:_wb_unrefuse(p) -- what this player said before no longer stands
  if self.is_host then return self:_wb_start(p, nil) end
  pp.back = { p = p, mine = true, till = self.frame + M.WB_ANSWER }
  self.cp_rev = self.cp_rev + 1
  self:_wb_send("want", p)
  return true
end

function Coop:_wb_unrefuse(p)
  for f = 0, peers.SEATS - 1 do self.pp.no[self:_pp_no_key(p, f)] = nil end
  self.pp.shown[p], self.pp.turned_down[p] = nil, nil
end

-- Pair p is this game's and the partner's (seat f) again: what was said against it on this link is over
function Coop:_wb_joined(p, f)
  local pp = self.pp
  f = f or 0
  self:_wb_unrefuse(p)
  self:_pp_trust(p, f)
  pp.said[f] = pp.said[f] or {}
  pp.said[f][p], pp.apart[f], pp.told = true, nil, nil
end

-- The proofs of pair p's secrets by `role`, and the secret that one of theirs shows (nil: none)
function Coop:_wb_macs(role, p, nonce, seat)
  local keys, waiting = self.cp:keys(p)
  local out = {}
  for _, l in ipairs({ waiting, keys }) do for _, k in ipairs(l) do out[#out + 1] = self:_pp_mac(k, role, p, nonce, seat) end end
  return out
end
function Coop:_wb_shown(theirs, role, p, nonce, seat)
  local keys, waiting = self.cp:keys(p)
  for _, l in ipairs({ keys, waiting }) do
    for _, k in ipairs(l) do
      local mac = self:_pp_mac(k, role, p, nonce, seat)
      for _, h in ipairs(type(theirs) == "table" and theirs or {}) do if h == mac then return k end end
    end
  end
  return nil
end

-- The question, always put to the player: what was answered on this link was about another thing. fn(yes)
function Coop:_wb_ask(p, f, risk, fn)
  local w = { p = p, f = f, back = true, name = self.pp_known[p] or "", risk = risk or nil, fn = fn }
  w.done = function(yes)
    if not yes then self:_pp_refuse(p, f) end
    fn(yes)
  end
  self:_pp_put(w)
end

-- Whether the partner of seat f may put the question to this player now
function Coop:_wb_may_ask(p, f)
  local pp, at = self.pp, self.pp.back_at[f]
  local shown = pp.shown[p]
  return not self:_pp_refused(p, f) and not (at and self.frame - at < M.WB_AGAIN) and not (shown and shown.n >= M.PP_ASKED)
end

-- The question is over here: this game's pair comes back
function Coop:_wb_close()
  local pp = self.pp
  local b = pp.back
  pp.back = nil
  if not b then return end
  for i = #pp.asks, 1, -1 do if pp.asks[i].back then table.remove(pp.asks, i) end end
  if b.parked then self:_pp_restore() end
  self.cp_rev = self.cp_rev + 1
  self:_pp_show()
end

local WHY = { no = "note.wb_no", late = "note.wb_late", busy = "note.wb_busy" }

-- ---- the host ------------------------------------------------------------------------------------------------------------

-- by: the seat whose player asks (nil: this one)
function Coop:_wb_start(p, by)
  if #self:_wb_ids(p) == 0 then return false, "no such saves" end
  local b = { p = p, by = by, mine = by == nil, n = self:_pp_random(), seats = {}, key = {}, nonce = {}, yes = {}, till = self.frame + M.WB_ANSWER, parked = true }
  self.pp.back = b
  self:_pp_park()
  self.cp_rev = self.cp_rev + 1
  for _, f in ipairs(self:_wb_seats()) do
    b.seats[#b.seats + 1] = f
    self:_wb_send("ask", p, f, { q = b.n })
  end
  return true
end

-- Host: they do not go back. Every guest hears why
function Coop:_wb_stop(why)
  local b = self.pp.back
  if not b then return end
  for _, f in ipairs(b.seats) do
    self:_wb_send("end", b.p, f, { q = b.n, ok = false, why = why })
    if b.by == f then self.pp.back_at[f] = self.frame end
  end
  self:_wb_close()
  self:notify(say(WHY[why] or WHY.busy))
end

-- Host: a guest's "kr"
function Coop:_wb_on_guest(msg, f)
  local pp, b, p = self.pp, self.pp.back, msg.p
  if msg.s == "want" then
    if b and b.p == p then return end -- both asked at once: its yes comes with the "ask" this game sent
    local may = self:_pp_proved() and self:_pp_trusted(self.cp_pair, f) and not self:_wb_bad() and #self:_wb_ids(p) > 0
    local why = not may and "busy" or not self:_wb_may_ask(p, f) and "no" or not self:_wb_free() and "busy" or nil
    if why then return self:_wb_send("end", p, f, { ok = false, why = why }) end
    self:_wb_start(p, f)
    return
  end
  local here = false
  for _, s in ipairs(b and b.seats or {}) do here = here or s == f end
  if not (here and b.p == p and msg.n == b.n) then return end
  local seat = self:_pp_seat(f)
  if msg.s == "hi" and not b.nonce[f] and checkpoint.valid_key(msg.q) then
    b.nonce[f] = { g = msg.q, h = b.n }
    b.key[f] = self:_wb_shown(msg.h, GUEST, p, b.nonce[f], seat)
    b.till = self.frame + M.WB_ANSWER
    self:_wb_send("who", p, f, { n = msg.q, h = self:_wb_macs(HOST, p, b.nonce[f], seat) })
  elseif msg.s == "no" then
    self:_wb_stop(msg.why == "busy" and "busy" or msg.why == "late" and "late" or "no")
  elseif msg.s == "yes" and b.nonce[f] and not b.yes[f] then
    -- who showed the secret signs the yes with it: nobody on the way can say it for them
    local signed = b.key[f] and self:_wb_shown({ msg.h }, YES, p, b.nonce[f], seat)
    if b.key[f] and not signed then return end
    b.key[f] = signed
    b.yes[f] = true
    b.till = self.frame + M.WB_ANSWER
    local unshown = nil
    for _, s in ipairs(b.seats) do
      if not b.yes[s] then return end
      if not b.key[s] then unshown = unshown or s end
    end
    local risk = unshown ~= nil and #self.cp:keys(p) > 0
    if b.mine and not risk then return self:_wb_go(b) end
    self:_wb_ask(p, unshown or b.by or f, risk, function(yes)
      if self.pp.back ~= b then return end
      if yes then self:_wb_go(b) else self:_wb_stop("no") end
    end)
  end
end

-- Host: everybody said yes. They are all of pair p too from now on, with a new secret that all have
function Coop:_wb_go(b)
  local pp, p = self.pp, b.p
  for _, f in ipairs(b.seats) do
    self:_wb_joined(p, f)
    pp.nonce[f] = b.nonce[f]
    self:_wb_send("end", p, f, { n = b.nonce[f].g, ok = true, h = b.key[f] and self:_pp_mac(b.key[f], GO, p, b.nonce[f], self:_pp_seat(f)) or nil })
  end
  self:_wb_close()
  self.env.log("pair: all said yes, back to the saves of " .. p)
  self:_pp_give(p)
  pp.turn = { p = p, from = self.cp_pair, at = self.frame, till = self.frame + M.WB_CALM }
  self:notify(say("note.wb_go"))
end

-- ---- the guest -----------------------------------------------------------------------------------------------------------

-- Guest: the host's "kr"
function Coop:_wb_on_host(msg)
  local pp, b, p = self.pp, self.pp.back, msg.p
  local seat = self:_pp_seat()
  if msg.s == "ask" then
    if not checkpoint.valid_key(msg.q) then return end
    local mine = b ~= nil and b.p == p and b.mine == true
    if b and not b.nonce then self:_wb_close(); b = nil end -- its own, not answered yet: the host's goes first
    local may = b == nil and self:_pp_proved() and not self:_wb_bad() and #self.cp:ids(p) > 0
    if may and not mine and not self:_wb_may_ask(p, 0) then return self:_wb_send("no", p, nil, { n = msg.q, why = "no" }) end
    if not may or not self:_wb_free() then return self:_wb_send("no", p, nil, { n = msg.q, why = "busy" }) end
    b = { p = p, mine = mine, nonce = { g = self:_pp_random(), h = msg.q }, till = self.frame + 3 * M.WB_ANSWER, parked = true }
    pp.back = b
    self:_pp_park()
    self.cp_rev = self.cp_rev + 1
    return self:_wb_send("hi", p, nil, { n = msg.q, q = b.nonce.g, h = self:_wb_macs(GUEST, p, b.nonce, seat) })
  end
  if not (b and b.p == p) then return end
  if msg.s == "end" and msg.ok ~= true then -- no proof with it: it only ends a question, of this very one
    if b.nonce and msg.q ~= b.nonce.h then return end
    if not b.mine then pp.back_at[0] = self.frame end
    self:_wb_close()
    return self:notify(say(WHY[msg.why] or WHY.busy))
  end
  if not b.nonce or msg.n ~= b.nonce.g then return end
  if msg.s == "who" and not b.who then
    b.who, b.key = true, self:_wb_shown(msg.h, HOST, p, b.nonce, seat)
    local risk = b.key == nil and #self.cp:keys(p) > 0
    local function answer(yes)
      if self.pp.back ~= b then return end
      if yes then
        b.said, self.cp_rev = true, self.cp_rev + 1
        self:_wb_send("yes", p, nil, { n = b.nonce.h, h = b.key and self:_pp_mac(b.key, YES, p, b.nonce, seat) or nil })
      else
        self:_wb_send("no", p, nil, { n = b.nonce.h, why = "no" })
        self:_wb_close()
      end
    end
    if b.mine and not risk then return answer(true) end
    self:_wb_ask(p, 0, risk, answer)
  elseif msg.s == "end" then
    if not b.said or b.key and not self:_wb_shown({ msg.h }, GO, p, b.nonce, seat) then return end
    self:_wb_joined(p)
    pp.g = { p = p, nonce = b.nonce }
    self:_wb_close()
    self:notify(say("note.wb_go"))
  end
end

-- ---- both ----------------------------------------------------------------------------------------------------------------

--- A "kr" from the partner (f: its seat).
---@param msg table
---@param f integer
function Coop:_wb_on_msg(msg, f)
  if not (self.cp and self.pp and checkpoint.valid_pair(msg.p)) then return end
  if self.is_host then self:_wb_on_guest(msg, f) else self:_wb_on_host(msg) end
end

--- The link with a partner (a trio: seat f's; nil: all) ended or began, or somebody comes in: a question is over, and a way back under
--- way is not gone on with. They are in the pair they were in, whose newest save has the two games.
---@param f? integer
function Coop:_wb_reset(f)
  local pp = self.pp
  if pp.back then
    if self.is_host and self.trio and f then self:_wb_stop("busy") else self:_wb_close() end
  end
  local t = pp.turn
  if not t then return end
  -- a trio whose load is on its way goes on with it: the one that left comes back to it (Coop:_trio_cp_gone)
  if self.trio and f and self.cp_pair == t.p and #self:_trio_present() > 0 then return end
  pp.turn = nil
  if self.cp_load_out and checkpoint.pair_of(self.cp_load_out.id) == t.p then self.cp_load_out, self.cp_expect = nil, nil end
  if self.cp_pair == t.p then self.cp_pair, self.cp_both = t.from, {}; self:_wb_owed(t) end
  self.cp_rev = self.cp_rev + 1
end

-- Host: the pair this game is of, told to the guests. ids: what each has of it, by its last hello and what came since
function Coop:_wb_name(p)
  local pp = self.pp
  if pp.turn and p == pp.turn.p then pp.turn.hold, pp.turn.fresh = self.cp_hold, self.cp_fresh end
  self.cp_pair, self.cp_hold, self.cp_due, self.cp_peer_seq = p, nil, nil, 0
  self.cp_both = {}
  if self.trio then
    for _, f in ipairs(self:_trio_present()) do
      local k = self.cp_guests[f] or {}
      k.p = { [p] = pp.names[f] and pp.names[f].p[p] or nil }
      self.cp_guests[f] = k
    end
    self:_trio_cp_say_pair()
  else
    local theirs, ids = pp.names[1] and pp.names[1].p or {}, {}
    self.cp_both = self.cp:shared(p, theirs)
    for id in pairs(self.cp_both) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(type(theirs[p]) == "table" and theirs[p] or {}) do
      if checkpoint.valid_id(id) then self.cp_peer_seq = math.max(self.cp_peer_seq, tonumber(id:match("%d+$"))) end
    end
    self:send(self:_with_ident({ t = "kp", p = p, ids = ids, nw = self.pp_new == p or nil, bf = self:_wb_list() }))
  end
  self.cp_rev = self.cp_rev + 1
end

-- Host: back in the pair they were in, with what it still had to do: a load of both games, or a NEW GAME that has no pair of its own
-- yet (it would be saved over the game they left)
function Coop:_wb_owed(t)
  self.cp_hold = t.hold
  if t.fresh then self.cp_fresh = true; self:_cp_due("start") end
end

-- Host: they do not get there. The pair they were in goes on
function Coop:_wb_fail(note)
  local t = self.pp.turn
  self.pp.turn = nil
  if t.from and self.cp_pair ~= t.from then self:_wb_name(t.from); self:_wb_owed(t) end
  self.cp_rev = self.cp_rev + 1
  self:notify(say(note))
end

-- Host: the newest save of the older pair that this game can load (tried first, as before any load of both games)
function Coop:_wb_pick(t)
  for _, id in ipairs(self:_wb_ids(t.p)) do
    local label = self:_cp_label(t.p, id)
    local e = self.cp:find(t.p, id)
    if not (e.x or build.classify(e.fp) ~= "same" or self.env.state_snapshot) then return id, label end
    local ok, why = self:_cp_do_load(id, label, true)
    if ok then return id, label end
    if why == "refused" or why == "broken" then self:send({ t = "kx", id = id }) end
  end
  return nil
end

-- Whether all the games of the room are being played, by what each last said
function Coop:_wb_playing()
  local all = self.ingame == true
  for _, f in ipairs(self:_wb_seats()) do
    local hi = self.peer_hi
    if self.trio then hi = self.peers[f].hi end
    all = all and hi ~= nil and hi.g == true
  end
  return all
end

--- Host: the take before the load ended (Coop:_cp_on_msg "ky"): filed in all games, or asked again a moment later.
---@param o table the take
---@param filed boolean
function Coop:_wb_filed(o, filed)
  local t = self.pp and self.pp.turn
  if not t then return end
  t.busy = nil
  if not filed then t.at = self.frame + M.WB_RETRY; return end
  t.filed, t.from = true, checkpoint.pair_of(o.id)
end

--- Host: checkpoint `id` was filed by everybody here: theirs too, as the ones their hello told of.
---@param id string
function Coop:_wb_note(id)
  local p = checkpoint.pair_of(id)
  for _, f in ipairs(p and self.pp and self:_wb_seats() or {}) do
    local n = self.pp.names[f]
    if n then
      n.p[p] = type(n.p[p]) == "table" and n.p[p] or {}
      table.insert(n.p[p], 1, id)
    end
  end
end

--- Host: the load of the older pair's save ended. why: nil when both games loaded it
---@param why? string
function Coop:_wb_loaded(why)
  local t = self.pp and self.pp.turn
  if not t then return end
  t.busy = nil
  if not why then self.pp.turn = nil; self.cp_rev = self.cp_rev + 1; return end
  t.at = self.frame + M.WB_RETRY
  if why == "busy" or why == "no answer" then return end
  for _, f in ipairs(self:_wb_seats()) do -- a game has not got it, or cannot load it: the one before it is next
    local ids = self.pp.names[f] and self.pp.names[f].p[t.p]
    for i = type(ids) == "table" and #ids or 0, 1, -1 do if ids[i] == t.id then table.remove(ids, i) end end
  end
end

--- Every frame, host and guest: a question nobody answers ends; once all said yes, both games are saved where they are and then loaded.
function Coop:_wb_tick()
  local pp, f = self.pp, self.frame
  if not pp then return end
  local b, t = pp.back, pp.turn
  if b and f > b.till then
    if self.is_host then return self:_wb_stop("late") end
    if b.nonce then self:_wb_send("no", b.p, nil, { n = b.nonce.h, why = "late" }) end
    self:_wb_close()
    return self:notify(say("note.wb_late"))
  end
  if not (t and self.is_host) or t.busy or f < t.at then return end
  if self.cp_out or self.cp_load_out or self.cp_load_now or self.cp_expect then return end
  if f > t.till then return self:_wb_fail("note.wb_busy") end
  if not self:_partner_ok() or not self:_pp_proved() then return end
  local all = self:_wb_playing()
  local h = self.cp_hold
  -- a load of both games still owed: this game is held for it (the pause box), and may be loaded all the same
  if self.ingame and not (h and self:_cp_can_load() or self:_cp_still(true)) then return end
  if all and h and self:_cp_hold_keeps(h) then return end
  -- With one owed they are of two moments, which are no save of both. And once the room is in the older pair (a load that has to be
  -- asked for again), this game is none of that pair's
  local take = all and not h and not t.filed and self.cp_pair ~= t.p
  if take and not self:_cp_calm() then return end
  local id, label = self:_wb_pick(t)
  if not id then return self:_wb_fail("note.wb_unreadable") end
  t.busy, t.id = true, id
  if take then
    self:_cp_take({ pre = true, load = { id = id, label = label, man = true, back = true } })
    t.from = self.cp_pair -- a NEW GAME got a pair of its own with it, filed or not
    return
  end
  if self.cp_pair ~= t.p then self:_wb_name(t.p) end
  self.cp_fresh = nil
  if self.trio then self:_trio_cp_asked() end
  self:_cp_send_load(id, label, true)
end
