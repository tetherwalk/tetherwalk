-- SPDX-License-Identifier: GPL-3.0-or-later

-- The proof that a partner is the one of a saved pair. A pair's id is no secret (every partner is told it), so a stranger could name
-- it and be given the pair's place: its autosaves would push the friend's out of the list, and its name would take the friend's entry.
--
-- Each pair has a random secret of 32 bytes, kept in both devices' lists of saves (lib/checkpoint.lua Store:keys), so it goes where
-- the saves go. On every connection the two games show each other that they have it, and never the secret itself:
--   kl { p, q, v }     guest -> host: its pairs, a random number of its own, and v when it has not seen the host's proof on this link
--   kv { p, n, q, h }  host -> guest: the pair they would play as, the guest's number back, one of the host's own, and the proof with
--                      each secret the host has
--   kv { p, n, r, h }  guest -> host: r = ok (h: its proof), ask (its player is being asked), yes, or no
--   kk { p, k }        host -> guest: a new secret. Once, when it is made; it is never sent again
--   kk { p, h }        guest -> host: it is written here too (h: a proof with it)
-- A proof is an HMAC of who shows it, the pair, both numbers, the guest's seat and the room, so one cannot be shown again on another
-- connection, back to its sender, or in another room. What it does not stop: whoever runs the server of the room and answers for both.
--
-- A pair neither device has anything of needs no proof: its secret is made at once. A pair saved before there were secrets, or a partner
-- of an older version (its `kl` has no q, its `kp` comes with no `kv`), is the player's to say: "Is this <name>?". Until then this game
-- has no pair (cp_pair is nil): nothing is saved, loaded or told to the portal. The same when only one of the two still has the secret (a
-- device put back to a copy of before it): both players are asked, and the one whose device has it is told that the other could not show it.
-- No, on either side: a new pair, and everything of the old one stays as it is. The way back to it is lib/coop/pairback.lua.
local checkpoint = require("lib.checkpoint")
local peers = require("lib.peers")
local sha256 = require("lib.sha256")
local C = require("lib.coop.common")
local say, M, Coop, int, random_pair = C.say, C.M, C.Coop, C.int, C.random_pair

M.PP_RETRY = 600 -- frames before the host says its "kv" again to a guest that has not answered
M.PP_AGAIN = 1800 -- frames before a question about a partner that could not show the secret is put again (its link was cut meanwhile)
M.PP_ASKED = 5 -- times it is put with no answer, while the app runs: the next one is a No

local HOST, GUEST, ACK = "host", "guest", "ack"

-- The state of the proofs. ok: per seat (a guest's own: 0, the host's), the pairs it showed to be of, or that are new to both; wait:
-- the guests whose pair is not settled; nonce: the numbers of each guest's connection; names: the pairs its last hello named and its number; later: a hello that waits for a save or a load to end; asks: the questions to the player, the first is
-- the one shown; said: per seat, what the player answered on this link; old: what they answered about an older partner, kept while the
-- app runs; apart: the new pair of a guest that is not the partner of the one it named; prev: this game's pair, waiting aside (_pp_park);
-- owed: per seat, the partner's game (its life) as of the last hello that was gone through. A hello whose proof was cut off is still
-- owed its load: the next one is held against that game, not against the one the cut link told of. no: the pairs this player said No
-- about; shown: per pair, how often the question about a partner without the secret was put, and when; turned_down: the pair made after
-- a No, by the one it was about. They stay while the app runs: a
-- stranger must not get a Yes by asking until the player is tired of it. back_at, back: lib/coop/pairback.lua
local function new_state(old)
  old = old or {}
  return { ok = {}, said = {}, wait = {}, nonce = {}, names = {}, later = {}, asks = {}, apart = {}, old = old.old or {}, owed = old.owed or {},
    prev = old.prev, no = old.no or {}, shown = old.shown or {}, turned_down = old.turned_down or {},
    back_at = old.back_at or {} }
end

--- The portal's part of Coop:checkpoints: rand, 32 random bytes or more as text (the system's); known, { [pair] = name }, the friends
--- list; same, both games are on this device. Without rand (the bench) the numbers come from math.random.
---@param opts table
function Coop:_pp_open(opts)
  self.pp = new_state()
  self.pp_known, self.pp_same, self.pp_new = {}, opts.same == true, nil -- pp_new: the pair made because its partner was not the old one's
  for p, name in pairs(type(opts.known) == "table" and opts.known or {}) do
    if checkpoint.valid_pair(p) then self.pp_known[p] = type(name) == "string" and name or "" end
  end
  self.pp_hint = checkpoint.valid_pair(opts.pair) and opts.pair or nil
  local seed = { type(opts.rand) == "string" and opts.rand or "", tostring(os.time()), tostring(os.clock()), tostring(self) }
  for _ = 1, 8 do seed[#seed + 1] = tostring(math.random(0)) end
  self.pp_seed, self.pp_n = sha256.raw(table.concat(seed, "|")), 0
end

-- 32 new random bytes, as hex
function Coop:_pp_random()
  self.pp_n = self.pp_n + 1
  return sha256.hmac(self.pp_seed, tostring(self.pp_n))
end

-- The proof with secret `key` of `role` for pair p on this connection. nonce: { g = the guest's number, h = the host's }
function Coop:_pp_mac(key, role, p, nonce, seat)
  return sha256.hmac(key, table.concat({ "tetherwalk pair 1", role, p, nonce.g, nonce.h, tostring(seat), tostring(self.room) }, "|"))
end

-- The guest's seat: the sender's for the host, its own for the guest (a room of two has one guest)
function Coop:_pp_seat(f) return self.is_host and (f or 1) or self.trio and self.seat or 1 end

-- Pair p has something on this device that a stranger must not get to replace: a save, a secret, an entry of the friends list
function Coop:_pp_held(p) return self.cp:holds(p) or self.pp_known[p] ~= nil end

function Coop:_pp_trusted(p, f) local ok = self.pp and self.pp.ok[f or 0]; return ok ~= nil and ok[p] == true end

function Coop:_pp_trust(p, f)
  f = f or 0
  self.pp.ok[f] = self.pp.ok[f] or {}
  self.pp.ok[f][p] = true
end

--- Whether everybody here has shown to be of this game's pair: before that nothing is saved, loaded or told to the portal as theirs.
---@return boolean
function Coop:_pp_proved()
  if not self.pp then return true end
  if not self.cp_pair or self:_pp_waiting() then return false end
  if not self.is_host then return self:_pp_trusted(self.cp_pair) end
  if not self.trio then return self:_pp_trusted(self.cp_pair, 1) end
  for _, s in ipairs(self:_trio_present()) do if not self:_pp_trusted(self.cp_pair, s) then return false end end
  return true
end

--- A guest whose pair is not settled yet: no save or load of all the games of the room meanwhile.
---@return boolean
function Coop:_pp_waiting() return self.pp ~= nil and next(self.pp.wait) ~= nil end

--- The question to the player: { p, name, f, risk (this device has the secret and the partner could not show it) }, or nil.
---@return table?
function Coop:_pp_who()
  local w = self.pp and self.pp.asks[1]
  return w and not (w.due and self.frame < w.due) and w or nil
end

-- The questions about seat f's player (nil: every one) are over
function Coop:_pp_unask(f)
  local asks = self.pp.asks
  for i = #asks, 1, -1 do
    if f == nil or asks[i].f == f then table.remove(asks, i); self.cp_rev = self.cp_rev + 1 end
  end
  self:_pp_show()
end

--- The link with a partner (a trio: seat f's; nil: all) ended or began: what was shown on the last one says nothing now.
---@param f? integer
function Coop:_pp_reset(f)
  local pp = self.pp
  if not pp then return end
  self:_wb_reset(f)
  if f then
    self:_pp_unask(f)
    pp.ok[f], pp.said[f], pp.wait[f], pp.nonce[f], pp.apart[f], pp.names[f], pp.later[f] = nil, nil, nil, nil, nil, nil, nil
    self.cp_guests[f] = nil
    if f == 0 then pp.g, pp.q, pp.told = nil, nil, nil end
  else
    self:_pp_unask()
    self.cp_guests = {}
    self.pp = new_state(pp)
  end
  -- a guest's own pair waits for the host's proof alone
  if not self:_pp_waiting() and (self.is_host or f == nil or f == 0) then self:_pp_restore() end
end

-- This game's pair waits aside while its partner has not shown to be of it, and comes back when nobody is there to show it
function Coop:_pp_park()
  self.pp.prev = self.cp_pair or self.pp.prev
  if self.cp_pair then self.cp_pair, self.cp_both, self.cp_rev = nil, {}, self.cp_rev + 1 end
end
function Coop:_pp_restore()
  if self.cp_pair == nil and self.pp.prev then self.cp_pair, self.cp_rev = self.pp.prev, self.cp_rev + 1 end
  self.pp.prev = nil
end

--- "Is this <name>?": the player says whether the partner is the one of pair p. fn(yes) goes on. Asked once per link; the answer
--- about an older partner (who can show nothing on the next one either) is kept while the app runs. The portal asks from the status line
--- (saves.who); without it the game's own yes/no box or the console does.
--- A No stands while the app runs (the player's own way back lifts it: lib/coop/pairback.lua), and a question about a partner that could
--- not show the secret is not put again at once.
---@param p string pair id
---@param f integer the seat
---@param old boolean an older partner
---@param fn fun(yes: boolean)
function Coop:_pp_ask(p, f, old, fn)
  local pp, key = self.pp, tostring(self.room) .. "|" .. p
  local said, risk = pp.said[f] and pp.said[f][p], #self.cp:keys(p) > 0 or nil
  if said == nil and old then said = pp.old[key] end
  if said == nil and self:_pp_refused(p, f) then said = false end
  if said == nil and risk and pp.shown[p] and pp.shown[p].n >= M.PP_ASKED then said = false end
  if self.pp_same then said = true end
  if said ~= nil then return fn(said) end
  local w
  for _, a in ipairs(pp.asks) do if a.f == f and a.p == p then w = a end end
  if w then w.fn = fn; return end -- its hello came again: still the same question
  w = { p = p, f = f, fn = fn, name = self.pp_known[p] or "", risk = risk }
  w.done = function(yes)
    self.pp.said[f] = self.pp.said[f] or {}
    self.pp.said[f][p] = yes
    if old then self.pp.old[key] = yes end
    if not yes then self:_pp_refuse(p, f) end
    w.fn(yes)
  end
  self:_pp_put(w)
end

-- A question goes to the end of the list. One about a partner without the secret waits, if it was put a moment ago
function Coop:_pp_put(w)
  local shown = w.risk and self.pp.shown[w.p]
  if shown and self.frame - shown.at < M.PP_AGAIN then w.due = shown.at + M.PP_AGAIN end
  self.pp_q = (self.pp_q or 0) + (w.q and 0 or 1) -- its number, which an answer names (Coop:cp_who)
  w.q = w.q or self.pp_q
  self.pp.asks[#self.pp.asks + 1], self.cp_rev = w, self.cp_rev + 1
  self:_pp_show()
end

--- A question about the partner is open, here or in the partner's game: no save of the two is made meanwhile (Coop:_cp_away_tick).
---@return boolean
function Coop:_pp_open_question()
  local pp = self.pp
  return self.partner_present and pp ~= nil
    and (#pp.asks > 0 or pp.back ~= nil or self:_pp_waiting() or not self.is_host and pp.g ~= nil and not self:_pp_proved())
end

-- This player said No about pair p (a trio: with that seat there), and it stands while the app runs
function Coop:_pp_no_key(p, f) return self.trio and p .. "|" .. (f or 0) or p end
function Coop:_pp_refused(p, f) return self.pp.no[self:_pp_no_key(p, f)] == true end
function Coop:_pp_refuse(p, f) self.pp.no[self:_pp_no_key(p, f)] = true end

--- Every frame, host and guest: the first question is due.
function Coop:_pp_asks_tick()
  local w = self.pp and self.pp.asks[1]
  if not w or w.seen or w.due and self.frame < w.due then return end
  w.seen, self.cp_rev = true, self.cp_rev + 1
  if w.risk or w.back then
    local shown = self.pp.shown[w.p]
    self.pp.shown[w.p] = { n = (shown and shown.n or 0) + 1, at = self.frame }
  end
  self:_pp_show()
end

-- The words of a question in the game's own box
function Coop:_pp_text(w)
  if w.risk then return say(w.back and "box.wb_ask_risk" or "box.pp_ask_risk") end
  if w.back then return say("box.wb_ask") end
  return w.name ~= "" and say("box.pp_ask", w.name) or say("box.pp_ask_noname")
end

-- The first question is put to the player, once. The portal does it itself
function Coop:_pp_show()
  local w = self:_pp_who()
  if not w or w.shown or self:_portal() then return end
  w.shown = true
  local text = self:_pp_text(w)
  if self.gbox.on then
    self.gbox:push({ text = text, ask = "pp", valid = function() return self:_pp_who() == w end,
      answer = function(yes) if self:_pp_who() == w then self:cp_who(yes) end end }, self.frame)
  else
    self:notify(text)
  end
end

--- The player's answer to "Is this <name>?".
---@param yes boolean
---@param q integer? the number of the question answered (saves.who.q); an app from before it sends none and answers the one open
---@return boolean ok false when that was not being asked
function Coop:cp_who(yes, q)
  local w = self:_pp_who()
  if not w or q ~= nil and q ~= w.q then return false end
  table.remove(self.pp.asks, 1)
  self.cp_rev = self.cp_rev + 1
  self.pp.shown[w.p] = nil -- answered: what waits longer each time is a question left open
  w.done(yes == true)
  self:_pp_show()
  return true
end

-- A new secret for pair p to each guest that is of it and of a version that has them. In both lists once it answers
function Coop:_pp_give(p)
  local to = {}
  for f in pairs(self.pp.nonce) do if self:_pp_trusted(p, f) then to[#to + 1] = f end end
  if #to == 0 then return end
  table.sort(to)
  local k = self:_pp_random()
  if not self.cp:offer_key(p, k) then return end
  for _, f in ipairs(to) do
    local o = self.pp.nonce[f] -- a guest that was never sent a "kv" (it names nothing of this game's pair) has the two numbers from here
    self:send({ t = "kk", p = p, k = k, n = o.alone and o.g or nil, q = o.alone and o.h or nil, to = self.trio and f or nil })
  end
end

--- Host: this game's pair is a new one from now on (a NEW GAME's, or a stranger's): every guest here is of it, and gets its secret.
---@param p string
function Coop:_pp_fresh(p)
  if not self.pp then return end
  for f in pairs(self.pp.ok) do self:_pp_trust(p, f) end
  self:_pp_give(p)
end

-- ---- the host ------------------------------------------------------------------------------------------------------------

-- A trio's other guests that are of this game's pair already
function Coop:_pp_others(f)
  if not (self.trio and self.cp_pair) then return false end
  for s, ok in pairs(self.pp.ok) do if s ~= f and ok[self.cp_pair] and self.peers[s] and self.peers[s].present then return true end end
  return false
end

--- Host: a guest's checkpoint hello. `go(msg)` does what it always did (Coop:_cp_on_hello, or the trio's), once the guest showed that it
--- is of the pair, or with a new pair.
---@param msg table the "kl"
---@param f integer the guest's seat
---@param late boolean|string ("now": it has waited enough) a trio's guest that comes with another one here: this game's pair is not chosen again for it
---@param go fun(msg: table)
function Coop:_pp_hello(msg, f, late, go)
  local cp, pp, rec = self.cp, self.pp, self.trio and self.peers[f] or nil
  if not pp then return go(msg) end
  self:_wb_reset(f)
  local theirs = type(msg.p) == "table" and msg.p or {}
  local mine = self.cp_pair or pp.prev
  local p, id = nil, nil
  pp.names[f] = { p = theirs, q = checkpoint.valid_key(msg.q) and msg.q or nil }
  pp.later[f] = nil
  if late then
    p = mine
    if p and pp.names[f].q and type(theirs[p]) ~= "table" and self:_pp_held(p) then
      local other, busy = self:_pp_turn(f)
      if busy and late ~= "now" then pp.later[f] = { msg = msg, go = go, till = self.frame + M.PP_RETRY }; return end
      p = not busy and other or p
    end
  end
  if not p then
    p, id = cp:common(theirs)
    -- one of the two said No about that pair, and here is the same partner again: the pair they made then, not one more
    if p and mine and p ~= mine and type(theirs[mine]) == "table" and pp.turned_down[p] == mine then p, id = mine, nil end
  end
  if not p and mine == nil and self.pp_hint and type(theirs[self.pp_hint]) == "table" then p = self.pp_hint end
  p = p or mine or random_pair()
  if pp.apart[f] and p ~= pp.apart[f] and not late then p, id = pp.apart[f], nil end -- told already that it is another partner
  local w = { f = f, p = p, msg = msg, go = go, late = late, q = checkpoint.valid_key(msg.q) and msg.q or nil, hi = self.peer_hi }
  if not pp.owed[f] then pp.owed[f] = { life = self.cp_peer_life } if rec then pp.owed[f].life = rec.cp_life end end
  w.life = pp.owed[f].life
  pp.wait[f] = nil
  if self:_pp_trusted(p, f) and not (w.q and msg.v == true) then return self:_pp_go(w) end
  local held, joins = self:_pp_held(p), self:_pp_others(f)
  -- both before the game: what either picked in an earlier round says nothing, and what they pick from here on must not be lost
  if id and not (self.ingame or type(msg.l) == "string") then self.screen.chose, self.screen.peer_chose = nil, nil end
  if not w.q and not held then return self:_pp_go(w) end
  pp.wait[f] = w
  self.cp_guests[f] = nil
  if not joins then self:_pp_park() end
  if not w.q then -- an older version, which can show nothing
    if not self:_pp_bad(f) and #cp:keys(p) > 0 then return self:_pp_new(w) end -- this very version always says "q"
    self:_pp_ask(p, f, true, function(yes)
      if self.pp.wait[f] ~= w then return end
      if yes then self:_pp_go(w) else self:_pp_new(w) end
    end)
    w.asked = true -- unless answered before: then nothing waited
    return
  end
  -- it does not say it is of that pair: a new partner, unless the pair has nothing yet (a room of three filling up)
  if held and type(theirs[p]) ~= "table" and not (joins and cp:newest_t(p) == 0) then return self:_pp_new(w) end
  self:_pp_say(w)
end

-- Host: the first two of a trio share a pair for each third player they have had, and the newest of them was not the one of guest f that
-- just came. The newest that all name is this game's from now on, and the guests here show that they are of it as well. No game in play
-- is changed for it, as with any player that comes late; a load still held for CONTINUE is of the new pair's newest save.
-- Returns the pair (nil: none), and true when a save or a load of the pair of before has to end first
function Coop:_pp_turn(f)
  local pp, all, seats = self.pp, {}, {}
  for _, s in ipairs(self:_trio_present()) do if s ~= f then seats[#seats + 1] = s end end
  for p, ids in pairs(pp.names[f].p) do
    local every = checkpoint.valid_pair(p) and type(ids) == "table" and ids or nil
    for _, s in ipairs(seats) do
      local n = pp.names[s]
      local theirs = every and n and n.q and pp.nonce[s] and type(n.p[p]) == "table" and n.p[p]
      local set, left = {}, theirs and {} or nil
      for _, id in ipairs(theirs or {}) do set[id] = true end
      for _, id in ipairs(left and every or {}) do if set[id] then left[#left + 1] = id end end
      every = left
    end
    all[p] = every
  end
  local cp = self.cp
  local p, id = cp:common(all)
  if not p then return nil end
  if self.cp_out or self.cp_load_out or self.cp_load_now or self.cp_expect then return p, true end
  self:_pp_park()
  local held = self.cp_hold and { id = id, label = self:_cp_label(p, id) } or nil
  self.cp_hold, self.cp_prefer = held, nil
  for _, s in ipairs(seats) do
    self:_pp_unask(s)
    pp.ok[s], pp.apart[s] = nil, nil
    pp.wait[s] = { f = s, p = p, q = pp.names[s].q, late = true, asked = true, msg = { p = { [p] = pp.names[s].p[p] } },
      go = function(m) self.cp_guests[s] = m; self:_trio_cp_say_pair() end }
    self:_pp_say(pp.wait[s])
  end
  return p
end

-- What that seat's build is to this game (a trio keeps it per seat)
function Coop:_pp_bad(f) if self.trio and self.peers then return self.peers[f] and self.peers[f].bad end return self.peer_bad end

-- Host: the "kv" of a wait, the same one when it is said again
function Coop:_pp_say(w)
  if not w.nonce then
    w.nonce = { g = w.q, h = self:_pp_random() }
    self.pp.nonce[w.f] = w.nonce
    local keys, waiting = self.cp:keys(w.p)
    w.keys = {}
    for _, k in ipairs(waiting) do w.keys[#w.keys + 1] = k end
    for _, k in ipairs(keys) do w.keys[#w.keys + 1] = k end
    w.h = {}
    for i, k in ipairs(w.keys) do w.h[i] = self:_pp_mac(k, HOST, w.p, w.nonce, self:_pp_seat(w.f)) end
  end
  w.at = self.frame
  self:send({ t = "kv", p = w.p, n = w.nonce.g, q = w.nonce.h, h = w.h, to = self.trio and w.f or nil })
end

-- Host: the guest's answer to the "kv"
function Coop:_pp_on_kv(msg, f)
  local w = self.pp.wait[f]
  if not w or not w.nonce or w.said or msg.n ~= w.nonce.h or msg.p ~= w.p then return end
  local r = msg.r
  if r == "ask" then w.at, w.asked = nil, true; return end
  w.said, w.at = true, nil
  if r == "ok" then
    for _, k in ipairs(w.keys) do
      if msg.h == self:_pp_mac(k, GUEST, w.p, w.nonce, self:_pp_seat(f)) then
        local _, waiting = self.cp:keys(w.p)
        for _, o in ipairs(waiting) do if o == k then self.cp:add_key(w.p, k) break end end -- only its answer was lost
        return self:_pp_go(w)
      end
    end
  elseif r == "yes" then -- it has no secret of that pair, or another one, and its player says that this is the partner
    local function done(yes)
      if self.pp.wait[f] ~= w then return end
      w.give = yes
      if yes then self:_pp_go(w) else self:_pp_new(w) end
    end
    -- nothing of that pair is here, or only the secret made a moment ago with the other guest: there is nothing to ask about
    if not self:_pp_held(w.p) or self:_pp_others(f) and self.cp:newest_t(w.p) == 0 then return done(true) end
    self:_pp_ask(w.p, f, false, done)
    w.asked = true
    return
  end
  self:_pp_new(w)
end

-- A trio: the other guest settled this game's pair meanwhile, and it is not the one asked about here: this guest is asked about that one
function Coop:_pp_moved(w)
  if self.cp_pair == w.p or not self:_pp_others(w.f) then return false end
  self:_pp_hello(w.msg, w.f, true, w.go)
  return true
end

-- Host: not the partner of pair w.p. A pair of its own, and the old one's saves, secret and entry stay as they are
function Coop:_pp_new(w)
  if self:_pp_moved(w) then return end
  local p, joins = random_pair(), self:_pp_others(w.f)
  self.env.log("pair: this partner is not the one of " .. w.p .. ", whose saves stay as they are; a new pair, " .. p)
  self:notify(say("note.pp_new"))
  self.pp.apart[w.f], self.pp.turned_down[w.p] = p, p
  w.p, w.give = p, w.q ~= nil
  self.cp_hold, self.cp_both, self.cp_peer_seq, self.cp_prefer = nil, {}, 0, nil
  if joins then for s in pairs(self.pp.ok) do self:_pp_trust(p, s) end end
  self.pp_new = p
  self:_pp_go(w, true)
end

-- Host: the guest may share pair w.p: its hello goes on where it was. new: it is not the partner of the pair it (or this game) had
function Coop:_pp_go(w, new)
  if not new and self:_pp_moved(w) then return end
  local pp, f, msg, rec = self.pp, w.f, w.msg, self.trio and self.peers[w.f] or nil
  pp.wait[f], pp.owed[f] = nil, nil
  self:_pp_trust(w.p, f)
  if w.q and not pp.nonce[f] then pp.nonce[f] = { g = w.q, h = self:_pp_random(), alone = true } end
  local theirs = type(msg.p) == "table" and msg.p or {}
  msg.p = { [w.p] = not new and type(theirs[w.p]) == "table" and theirs[w.p] or nil } -- of its other pairs, nothing was shown
  if new then msg.w = nil end
  pp.prev = nil
  self.cp_pair, self.cp_rev = w.p, self.cp_rev + 1
  local keys, waiting = self.cp:keys(w.p)
  if w.give or w.q and #keys == 0 and #waiting == 0 then self:_pp_give(w.p) end
  -- the games as they were when the hello came: the "hi" of a new game that came meanwhile is not to look like one seen before
  local life, hi = self.cp_peer_life, self.peer_hi
  if rec then life = rec.cp_life end
  local was = w.life
  if w.asked then -- minutes may have gone by: what each game is now counts, and not what the hello said
    local now = hi
    if rec then now = rec.hi end
    if now then msg.l, msg.n = now.g == true and now.l or nil, int(now.n) end
    was = nil -- the newest save both have loads, as at any rejoin
    if self.ingame then self.cp:set_top(w.p, self:_n()) end -- a joint save the two made meanwhile had no pair to be written in
    local sc = self.screen
    if not sc.auto_new and sc.chose == "new" or not sc.peer_auto and sc.peer_chose == "new" then -- NEW GAME meanwhile: nothing loads over it
      self.cp_fresh, self.cp_fresh_saved, self.cp_prefer, msg.w = true, nil, nil, nil
      self:_cp_due("start")
    end
  else
    self.peer_hi = w.hi
  end
  msg.late = w.asked and self.ingame and type(msg.l) == "string" or nil -- both played on meanwhile: a load keeps that as a save of the two
  if rec then rec.cp_life = was else self.cp_peer_life = was end
  w.go(msg)
  if rec then rec.cp_life = life else self.cp_peer_life = life end
  if not w.asked then self.peer_hi = hi end
end

-- ---- the guest -----------------------------------------------------------------------------------------------------------

--- Guest: what its hello says of the pairs: its list, the one this game is of among them, and a new number to answer.
---@return table p
---@return string q
---@return boolean? v
function Coop:_pp_tell()
  local pp, also, p = self.pp, {}, self.cp_pair or self.pp.prev
  if p then also[p] = true end
  if self.pp_hint then also[self.pp_hint] = true end
  if self.cp_pair and not self:_pp_trusted(self.cp_pair) then self:_pp_park() end
  pp.q = self:_pp_random()
  return self.cp:announce(also), pp.q, not (self.cp_pair and pp.g) or nil
end

-- Guest: the host's "kv"
function Coop:_pp_ask_host(msg)
  local cp, pp, p = self.cp, self.pp, msg.p
  if not checkpoint.valid_pair(p) or not checkpoint.valid_key(msg.q) or msg.n ~= pp.q then return end -- an answer to an older hello
  local nonce, seat = { g = msg.n, h = msg.q }, self:_pp_seat()
  local g = { p = p, nonce = nonce }
  pp.g = g
  local function answer(r, h)
    if self.pp.g ~= g then return end
    g.r = r
    self:send({ t = "kv", p = p, n = msg.q, r = r, h = h })
  end
  local keys, waiting = cp:keys(p)
  local all = {} -- one this device gave as the host and never heard back about is as good: only the partner can show it
  for _, l in ipairs({ waiting, keys }) do for _, k in ipairs(l) do all[#all + 1] = k end end
  for i, k in ipairs(all) do
    local mac = self:_pp_mac(k, HOST, p, nonce, seat)
    for _, h in ipairs(type(msg.h) == "table" and msg.h or {}) do
      if h == mac then
        if i <= #waiting then cp:add_key(p, k) end
        self:_pp_trust(p)
        return answer("ok", self:_pp_mac(k, GUEST, p, nonce, seat))
      end
    end
  end
  if not self:_pp_held(p) then return answer("yes") end
  self:_pp_ask(p, 0, false, function(yes)
    if self.pp.g ~= g then return end
    if yes then self:_pp_trust(p) else self:_pp_stranger(p) end
    answer(yes and "yes" or "no")
  end)
  if not g.r then answer("ask") end
end

-- Guest: the host is not the partner of pair p, by this player's word. Told once per link; the host makes a new pair
function Coop:_pp_stranger(p)
  if self.pp.told then return end
  self.pp.told = true
  self.env.log("pair: this partner is not the one of " .. p .. ", whose saves stay as they are")
  self:notify(say("note.pp_new"))
end

--- Guest: whether the host's "kp" may be taken: a pair it showed to be of, or one this device has nothing of. An older host (no "kv" on
--- this link) that names a pair of this device: the player says who it is, and `go` takes the "kp" then.
---@param p string
---@param go fun()
---@return boolean
function Coop:_pp_may_take(p, go)
  local pp = self.pp
  if self:_pp_trusted(p) then return true end
  if not self:_pp_held(p) then self:_pp_trust(p); return true end
  if pp.g then return false end -- a version that shows proofs, and did not for this pair
  if not self.peer_bad and #self.cp:keys(p) > 0 then self:_pp_stranger(p); return false end -- this very version, with no proof
  local now = false -- answered already: the caller goes on by itself
  self:_pp_ask(p, 0, true, function(yes)
    if yes then
      self:_pp_trust(p)
      if now == nil then go() else now = true end
    else
      self:_pp_stranger(p)
    end
  end)
  if now then return true end
  now = nil
  return false
end

-- Guest: a new secret from the host, for the pair both just agreed on. Written first: the answer says it is here
function Coop:_pp_take_key(msg)
  local g, p, k = self.pp.g, msg.p, msg.k
  if not g and checkpoint.valid_key(msg.q) and checkpoint.valid_key(msg.n) and msg.n == self.pp.q then g = { p = p, nonce = { g = msg.n, h = msg.q } } end
  if not (g and checkpoint.valid_pair(p) and checkpoint.valid_key(k)) then return end
  if not (self:_pp_trusted(p) or not self:_pp_held(p)) then return end
  self.pp.g = g
  self:_pp_trust(p)
  if self.cp:keys(p)[1] ~= k and not self.cp:add_key(p, k) then return end
  self:send({ t = "kk", p = p, h = self:_pp_mac(k, ACK, p, g.nonce, self:_pp_seat()) })
end

-- ---- both ----------------------------------------------------------------------------------------------------------------

--- A "kv" or "kk" from the partner (f: a trio's seat).
---@param t string
---@param msg table
---@param f? integer
function Coop:_pp_on_msg(t, msg, f)
  if not self.pp then return end
  if not self.is_host then
    if self.trio and f ~= peers.HOST_SEAT then return end
    if t == "kv" then self:_pp_ask_host(msg) else self:_pp_take_key(msg) end
  elseif t == "kv" then self:_pp_on_kv(msg, f or 1)
  else
    f = f or 1
    local p, nonce = checkpoint.valid_pair(msg.p) and msg.p or "", self.pp.nonce[f]
    local _, waiting = self.cp:keys(p)
    for _, k in ipairs(waiting) do
      if nonce and msg.h == self:_pp_mac(k, ACK, p, nonce, self:_pp_seat(f)) then self.cp:add_key(p, k) break end
    end
  end
end

--- A checkpoint message from a partner that has not shown to be of the pair it is about: true, and it is not taken. The sender hears a
--- no where it waits for an answer.
---@param t string
---@param msg table
---@param f? integer a trio's seat
---@return boolean
function Coop:_pp_refuses(t, msg, f)
  if not (self.pp and self.cp) or t == "kv" or t == "kk" or t == "kr" or t == "kl" or t == "kz" then return false end
  local id = checkpoint.valid_id(msg.id) and msg.id or nil
  local p = id and checkpoint.pair_of(id)
  if self.is_host then
    f = f or 1
    if t == "kw" then
      if self.cp_pair and self:_pp_trusted(self.cp_pair, f) then return false end
      self:send({ t = "kz", op = msg.op == "load" and "load" or "save", id = id, why = "not possible now", to = self.trio and f or nil })
      return true
    end
    local o = t == "ky" and self.cp_out or t == "kd" and self.cp_load_out or nil
    if t ~= "ku" and not o then return false end
    if o then p = checkpoint.pair_of(o.id) end
    return not (p and self:_pp_trusted(p, f))
  end
  if t == "kp" then
    if not checkpoint.valid_pair(msg.p) then return true end
    return not self:_pp_may_take(msg.p, function() self:_cp_on_msg(t, msg) end)
  end
  if t == "kg" and self.cp_in and int(msg.s) == self.cp_in.s then p = checkpoint.pair_of(self.cp_in.id) end
  if p and self:_pp_trusted(p) then return false end
  if t == "kq" then self:send({ t = "ky", s = int(msg.s), ok = false })
  elseif t == "kn" then -- "busy" while the player is being asked: an older host asks for the same load again a moment later
    self:send({ t = "kd", id = msg.id, ok = false, why = #self.pp.asks > 0 and "busy" or "that save is not on this device" })
  end
  return true
end

--- Every frame of the host: a "kv" nobody answered is said again.
function Coop:_pp_tick()
  if not self.pp then return end
  for f, l in pairs(self.pp.later) do -- one a frame: the table changes under the loop
    local over = self.frame >= l.till
    if over or not (self.cp_out or self.cp_load_out or self.cp_load_now or self.cp_expect) then
      self.pp.later[f] = nil
      self:_pp_hello(l.msg, f, over and "now" or true, l.go)
      break
    end
  end
  for _, w in pairs(self.pp.wait) do
    if w.at and self.frame - w.at >= M.PP_RETRY and self:_partner_ok() then self:_pp_say(w) end
  end
end
