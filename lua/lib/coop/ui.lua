-- SPDX-License-Identifier: GPL-3.0-or-later

-- What the portal drives: the story invitation and the partner indicator, convenience actions and cheat mode, the rule lock, and
-- the setting changes a player makes while playing.
local together = require("lib.together")
local strings = require("lib.strings")
local rules = require("lib.rules")
local story = require("lib.story")
local cheats = require("lib.cheats")
local options = require("lib.options")
local invite = require("lib.invite")
local challenge = require("lib.challenge")
local obs = require("lib.obs")
local runrec = require("lib.runrec")
local peers = require("lib.peers")
local C = require("lib.coop.common")
local say, M, Coop, int, q_has = C.say, C.M, C.Coop, C.int, C.q_has

-- ---- a game put down (docs/protocol.md "away") ----------------------------------------------

--- This player's app went to the background (on) or came back: the partner is told at once, once per change. The portal calls it
--- as it pauses and resumes; a paused game runs no frame, and the message leaves without one.
---@param on boolean
---@return boolean sent
function Coop:away(on)
  on = on == true
  if on == (self.away_sent == true) then return false end
  if on and not (self.in_room and self.partner_present) then return false end
  self.away_sent = on or nil
  return self:send({ t = "away", on = on })
end

-- What is known of a partner that is away, by seat (a duo's partner: 0). partner_away is the status line's: anyone.
function Coop:_away_on(k)
  self.aways = self.aways or {}
  if not self.aways[k] then self.aways[k] = { due = self.frame + M.AWAY_SAY } end
  self.partner_away = true
end

local function away_name(self, k)
  if self.trio then return say("note.player", k + 1) end
  return self:_partner_name()
end

--- The partner at seat k is here again (it said so, or sent anything else): told only if its leaving was.
function Coop:_away_back(k)
  local e = self.aways and self.aways[k]
  if not e then return end
  self:_away_drop(k)
  if e.said then self:notify(say("note.partner_resumed", away_name(self, k))) end
end

--- Forgets it without a word (the seat left or joined anew).
function Coop:_away_drop(k)
  if not self.aways then return end
  self.aways[k] = nil
  self.partner_away = next(self.aways) ~= nil
end

function Coop:_away_tick()
  if not self.partner_away then return end
  for k, e in pairs(self.aways) do
    if e.due and self.frame >= e.due then
      e.due = nil
      self.away_noted = self.away_noted or {}
      local last = self.away_noted[k]
      if not last or self.frame - last >= M.AWAY_EVERY then
        self.away_noted[k], e.said = self.frame, true
        self:notify(say("note.partner_away", away_name(self, k)))
      end
    end
  end
end

-- ---- the story invitation and the partner indicator ----------------------------------------

-- "Player 1" (the host) or "Player 2": the partner of this player
function Coop:_partner_name()
  if self.trio and self.peers then -- the seat of the exchange (players 1-3)
    local s = self:_trio_counterpart()
    if s then return say("note.player", s + 1) end
  end
  return say("note.player", self.is_host and 2 or 1)
end

-- A story moment stopped here because the partner is not near (together mode): the partner is invited. One invitation per moment:
-- stopping again at the moment already pending sends nothing; a new one is sent only after it was cleared.
-- ask: the story follow's "ask" setting held this player at a story moment with the partner near: the partner is asked to accept;
-- their Go ("iy") lets this player go on.
function Coop:_invite_send(pos, p, ask)
  if self.free or not self:_partner_ok() then return end
  local o = self.invite_out
  local said -- a trio: accepted while a seat was away that is back and never answered; only that one is asked
  if o and o.p == p and o.ok and ask and self.trio and self:_trio_invite_lacks(o) then said = o.oks
  elseif o and o.p == p and (o.ask == (ask == true) or o.ok) then return end
  local new = { s = self.invite_n + 1, p = p, at = { group = pos.group, map = pos.map, x = pos.x, y = pos.y }, ask = ask == true }
  local to = self.trio and self:_trio_invite_to(new, ask, said) or nil -- a trio: those missing
  -- a trio's only missing seat is not in the room: an "iv" with no `to` would invite the one already here
  if self.trio and not next(new.need) then return end
  self.invite_n, self.invite_out = new.s, new
  local i = self.invite_in
  if ask and i and i.ask and i.p == p then self:_invite_reply(i, "iy") end -- walked into the moment asked about: that is the Go
  local n = self.invite_next
  if ask and n and n.ask and n.p == p then -- the same for the question that waits its turn
    self.invite_next = nil
    self:send({ t = "iy", s = n.s, to = n.from })
  end
  local rp = self:_lang_ref(p) -- two languages: the moment by its name (lib/coop/langs.lua)
  self:send({ t = "iv", s = self.invite_n, p = not self.two_languages and p or nil, rp = rp, a = ask == true or nil, to = to })
  self.env.log((ask and "story follow: asked " or "story invitation sent to ") .. (self.invite_out.who or self:_partner_name()))
end

-- This player's invitation is over (why: "away", "start", "mode"); the partner's copy goes too
function Coop:_invite_clear(why)
  local o = self.invite_out
  if not o then return end
  self.invite_out = nil
  self:send({ t = "ix", s = o.s, why = why })
  if why == "away" then self:notify(say("note.invite_away_me", o.who or self:_partner_name())) end
end

function Coop:_on_invite_clear(msg, from)
  local s = int(msg.s)
  local who = self.trio and from and say("note.player", from + 1) or self:_partner_name() -- a trio: the sender's seat
  if msg.why == "later" then -- the partner's answer to this player's invitation
    local o = self.invite_out
    if o and o.s == s and not (o.need and not o.need[from]) then
      self.invite_out = nil
      self:notify(say("note.invite_cant", who))
    end
  elseif self.invite_in and self.invite_in.s == s and self.invite_in.from == from then -- the inviter cleared theirs
    local i = self.invite_in
    self.invite_in = i.also and { s = i.also.s, p = i.p, go = false, ask = true, from = i.also.from } or nil -- the other one still asks
    if msg.why == "away" then self:notify(say("note.invite_away_them", who)) end
  elseif self.invite_in and self.invite_in.also and self.invite_in.also.s == s and self.invite_in.also.from == from then
    self.invite_in.also = nil -- a trio: the other of the two askers took its question back
  elseif self.invite_next and self.invite_next.s == s and self.invite_next.from == from then -- not shown yet
    self.invite_next = nil
  end
end

-- The portal's Go (true) or Later (false) on the partner's invitation. Go only turns the indicator on: nobody is moved.
function Coop:invite_answer(go)
  local q = self.ls_in
  if q and q.ask and not q.go and not q.state then -- the partner's story request ("ask"): Go lets it start in both
    if go == true then
      q.go = true
    else
      self.ls_in = nil
      self:send({ t = "zn", s = q.s, why = "later", to = q.from })
    end
    return true
  end
  local i = self.invite_in
  if not i then return false end
  if go == true and not i.ask then
    i.go = true
    self:send({ t = "iy", s = i.s, to = i.from })
  elseif go == true then
    self:_invite_reply(i, "iy") -- the inviter waits for it; accepted: nothing more to show (both are on the same screen)
  else
    self:_invite_reply(i, "ix", "later")
  end
  return true
end

-- The answer to an invitation goes to whoever sent it (in a trio, to both players who asked about the same moment); it is over here
function Coop:_invite_reply(i, t, why)
  self.invite_in = nil
  self:send({ t = t, s = i.s, why = why, to = i.from })
  if i.also then self:send({ t = t, s = i.also.s, why = why, to = i.also.from }) end
end

-- When the indicator shows: "invite" (while an invitation is on), "always" (whenever the partner is off the screen) or "never"
function Coop:set_hint_mode(m)
  if not M.HINT_MODES[m] then return false end
  self.hint_mode = m
  return true
end

-- Every frame in the overworld: the inviter walking away (off the map, or further than together_tiles from the moment) clears it
function Coop:_invite_tick(pos)
  if not self:_partner_ok() then
    self.invite_out, self.invite_in, self.invite_next = nil, nil, nil
    return
  end
  if self.free then self.invite_in, self.invite_next = nil, nil end
  if self.invite_next and (not self.invite_in or self.invite_in.go) then -- the first one is answered: the other's turn
    self.invite_in, self.invite_next = self.invite_next, nil
  end
  local o = self.invite_out
  if not o then return end
  if self.free then return self:_invite_clear("mode") end
  local a = o.at
  if not together.near(pos, a, self:_rules().together_tiles) then
    -- through the story moment with the partner (an accepted "ask", or followed): the moment started, nobody walked away. A
    -- plain invitation's Go only guides the partner: walking away from it is still "away".
    return self:_invite_clear(((o.ok and o.ask) or self.follow or self.lead) and "start" or "away")
  end
  -- each player stopped at a moment of their own and waits for the other: neither would ever move, so both are told, once
  local i = self.invite_in
  if not i or o.crossed then return end
  local r, seat = self.remote, nil
  if self.trio then -- a moment of its own only if the inviter is one this player waits for
    seat = i.from
    r = o.need and o.need[seat] and self.peers[seat].present and self.peers[seat].remote
  end
  if r and not together.near(pos, r, self:_rules().together_tiles) then
    o.crossed = true
    self:notify(self:_apart_notice(pos, "note.invite_crossed", "note.invite_crossed_at", seat))
  end
end

-- "<partner> wants to go on with the story at <zone>. Go on?" in the dump's language (string table, never a literal here)
function M.invite_ask_text(who, zone)
  if zone ~= "" then return say("note.invite_ask_zone", who, zone) end
  return say("note.invite_ask", who)
end

-- What the portal draws (the status line's "invite" and "hint"), worked out every frame in the overworld; view_rev moves when it
-- changes. invite: { out = true, who } while this player waits, { out = false, who, zone, go } while the partner's is pending.
-- hint: { who, zone, dir (0-15, 0 = up, clockwise; nil = no direction) } while the indicator shows: the mode allows it and the
-- partner is not in this player's GBA view.
function Coop:_view_tick(pos)
  local r, who, inv, hint = self.remote, self:_partner_name(), nil, nil
  local lo, li = self.ls_out, self.ls_in
  -- a trio: self.remote is the nearest seat's, which need not be the one the line names. The zone and the arrow are of whoever's
  -- invitation or request is pending, else of the seat of the exchange, under that seat's name
  if self.trio and self.peers then
    local s
    if not lo and li and li.ask and not li.go and not li.state then s = li.from
    elseif not lo and self.invite_in and not (self.invite_out and not (self.invite_out.ask and self.invite_out.ok)) then
      s = self.invite_in.from
    end
    s = s or self:_trio_counterpart()
    if s and self.peers[s] then r, who = not self.peer_silent and self.peers[s].remote or nil, say("note.player", s + 1) end
  end
  local h = r and self:_partner_ok() and self.geo:hint(pos, self.geo:anchor(pos, self.save:sb1()), r, r.anchor)
  local zone = h and h.zone or ""
  -- a trio: an invitation names who sent it, and a wait names who it waits for
  local function seat(f) return (self.trio and f) and say("note.player", f + 1) or who end
  if lo then -- this player's story moment waits for the partner (lock-step)
    local w = self.trio and self:_trio_ls_waiting(lo) or who
    inv = { out = true, who = w, text = say(lo.ask and "note.wait_accept" or "note.wait_partner", w) }
  elseif li and li.ask and not li.go and not li.state then
    inv = { out = false, who = seat(li.from), zone = zone, go = false,
      text = M.invite_ask_text(seat(li.from), zone) }
  -- an accepted "ask" is not waited on any more; the partner's question outranks the own wait, or neither could answer
  elseif self.invite_out and not (self.invite_out.ask and self.invite_out.ok) and not (self.invite_in and self.invite_in.ask) then
    local w = self.invite_out.who or who
    inv = { out = true, who = w, text = self.invite_out.ask and say("note.wait_accept", w) or nil }
  elseif self.invite_in then
    local w = seat(self.invite_in.from)
    inv = { out = false, who = w, zone = zone, go = self.invite_in.go, text = self.invite_in.ask
      and M.invite_ask_text(w, zone) or nil }
  end
  local on = self.hint_mode == "always" or (self.hint_mode == "invite" and (self.invite_out ~= nil or (self.invite_in and self.invite_in.go)))
  if h and on and not h.seen then hint = { who = who, zone = h.zone, dir = h.dir } end
  -- a trio: one indicator per other seat out of the player's view, in seat order (`hint` above stays the one of the seat of the
  -- exchange, so the duo's portal reads the same); nil outside a trio
  local hints, hk = nil, ""
  if self.trio and self.peers and self.seat and on and self:_partner_ok() then
    hints = {}
    local anchor = self.geo:anchor(pos, self.save:sb1())
    for _, s in ipairs(peers.present(self.peers, self.seat, true)) do
      local pr = self.peers[s].remote
      local hh = pr and self.geo:hint(pos, anchor, pr, pr.anchor)
      if hh and not hh.seen then
        hints[#hints + 1] = { seat = s, who = say("note.player", s + 1), zone = hh.zone, dir = hh.dir }
        hk = hk .. string.format("%d:%s:%s;", s, hh.zone or "", tostring(hh.dir))
      end
    end
  end
  local key = string.format("%s|%s|%s|%s|%s|%s|%s|%s", inv and tostring(inv.out) or "-", inv and tostring(inv.go) or "-",
    inv and inv.zone or "", hint and hint.zone or "-", hint and tostring(hint.dir) or "-", inv and inv.who or who, inv and inv.text or "",
    hk)
  if key ~= self.view_text then -- not `view_key`: that is the seat's secret
    self.view_text = key
    self.view = { invite = inv, hint = hint, hints = hints }
    self.view_rev = self.view_rev + 1
  end
end

-- ---- convenience and cheat mode: what the portal calls -----------------------------

-- Change a setting of this player (lib/rules.lua keys). A cheat setting needs cheat mode. ok[, reason]
-- Story mode back to "together" while the two stories differ would overwrite one of them at the join merge: refused until a
-- reunite. The portal hears it in settings_view().refused.
M.REUNITE_FIRST = "note.reunite_first" -- the string-table key
M.REFUSED_LOG = 16
-- A setting change this client did not take (or took later, with consent): the status line's `refused` is the last one, and its `log`
-- the last REFUSED_LOG of them ({ n, k, v }), so a portal that sent several changes in one frame (a profile: five locked rules at
-- once) puts every one of them back, not only the last
function Coop:_refuse(r)
  local log = self.refused and self.refused.log or {}
  r.n = (self.refused and self.refused.n or 0) + 1
  log[#log + 1] = { n = r.n, k = r.k, v = r.v }
  while #log > M.REFUSED_LOG do table.remove(log, 1) end
  r.log = log
  self.refused = r
  self.rules_rev = self.rules_rev + 1
end

function Coop:set_rule(k, v, consented)
  local fixed = self:_rnd_refuse(k, v)
  if fixed then return false, fixed end
  if k == "free_mode" and v == false and self:_rules().free_mode and self:stories_differ() then
    self:_refuse_together()
    return false, strings.get(M.REUNITE_FIRST)
  end
  local forced = rules.forced(self:_rules(), k) -- a key the hack decides changes nothing in force: no consent, no mark
  if rules.is_locked(k) and not forced and self:_rnd_started() and self:_rules()[k] ~= v and not consented then
    if self.in_room and not self:_partner_ok() then -- the rule-lock needs the partner's yes: nobody to ask
      local r = strings.get(M.LOCK_AWAY)
      self:_refuse({ k = k, v = self:_rules()[k], why = r })
      self:notify(r)
      return false, r
    end
    if self.in_room then return self:_ask_partner(k, v) end
  end
  local before = self:_rules()[k]
  local ok, why = self.extras:set_rule(k, v)
  if ok and k == "own_screen" and before ~= v then self:_screen_chosen() end
  if not ok and self:_portal() and before ~= nil then self:_refuse({ k = k, v = before, why = why }) end -- the portal puts it back too
  if ok and before ~= v and rules.is_locked(k) and not forced and self:_rnd_started() then self:_mark_modified() end
  return ok, why
end

-- ---- the rule-lock ----------------------------------------------------
-- A started game's Challenge rules (rules.LOCKED) change only when both players say yes. The guest's request (request_rule) is
-- answered by the host, which is the consent of both; the host's own change goes the other way: an "rq" with lock = true that the
-- guest answers in the same request box. Alone (no room) there is nobody to ask. Every accepted change counts in the save's
-- "modified" byte (lib/challenge.lua) on both sides and the OBS feed says so.
M.LOCK_ASKED = "rules.lock_asked" -- a key of the string table
M.LOCK_ASK_IN = "rules.lock_ask_in" -- a key of the string table
M.LOCK_ACCEPTED = "rules.lock_accepted" -- a key of the string table
M.LOCK_REJECTED = "rules.lock_rejected" -- a key of the string table
M.LOCK_AWAY = "rules.lock_away" -- a key of the string table
M.LOCK_ASK_IN_N = "rules.lock_ask_in_n" -- the same for a batch of rules (a profile)
M.LOCK_ACCEPTED_N = "rules.lock_accepted_n"
M.LOCK_REJECTED_N = "rules.lock_rejected_n"
function Coop:_mark_modified()
  if challenge.mark_modified(self.save) then
    self.rules_rev = self.rules_rev + 1
    if self.run_preset then runrec.preset_broken(self.save) end -- a preset's key changed after the start (lib/runrec.lua)
    self.env.log("rule-lock: the save is marked modified")
  end
end

-- The host asks the guest to accept a change of a locked rule. The portal puts its own value back (refused) and says so
-- The asks made in the same frame (a profile applied mid-game sends one set_rule per rule) leave together, on the next
-- frame, as one request that lists the rules: the guest accepts or refuses them as a whole.
function Coop:_ask_partner(k, v)
  local b = self.lock_batch
  if not b then b = { at = self.frame, items = {} }; self.lock_batch = b end
  for i = #b.items, 1, -1 do
    if b.items[i].k == k then table.remove(b.items, i) end
  end
  b.items[#b.items + 1] = { k = k, v = v }
  local why = strings.get(M.LOCK_ASKED)
  self:_refuse({ k = k, v = self:_rules()[k], why = why })
  return false, why
end

-- Every frame: the batch of asks of an earlier frame goes out
function Coop:_lock_batch_tick()
  local b = self.lock_batch
  if not b or self.frame <= b.at then return end
  self.lock_batch = nil
  if not self:_partner_ok() then self:notify(strings.get(M.LOCK_AWAY)); return end -- the partner left meanwhile: nothing was asked
  for i = #self.mine, 1, -1 do
    for _, it in ipairs(b.items) do
      if q_has(self.mine[i], it.k) then table.remove(self.mine, i); break end
    end
  end
  self.req_n = self.req_n + 1
  local q = { id = self.req_n, k = b.items[1].k, v = b.items[1].v, lock = true, items = #b.items > 1 and b.items or nil }
  self.mine[#self.mine + 1] = q
  self:send({ t = "rq", id = q.id, k = q.k, v = q.v, lock = true, items = q.items })
  self:notify(strings.get(M.LOCK_ASKED))
  self.rules_rev = self.rules_rev + 1
end

-- Convenience, never flags the save (each needs its setting on). ok[, reason[, seconds left]]
function Coop:heal_party()
  local ok, why, left = self.extras:heal(self.frame)
  if ok then runrec.note_measured(self.save, "conv_heal") end -- the option acted: the run record notes it (lib/runrec.lua)
  return ok, why, left
end
function Coop:open_pc(items)
  local ok, why = self.extras:pc(items == true)
  if ok then runrec.note_measured(self.save, "conv_pc") end
  return ok, why
end

-- The portal's Menu entries for the two conveniences above (what = "heal" | "pc" | "items"): the call, and a notice when it is
-- refused (the setting turned off meanwhile, the heal still cooling down). The done notice comes from Extras:done.
function Coop:convenience_act(what)
  local ok, why, left
  if what == "heal" then ok, why, left = self:heal_party() else ok, why = self:open_pc(what == "items") end
  if not ok then
    if why == "off" then self:notify(say("note.conv_off"))
    elseif why == "cooldown" then self:notify(say("note.heal_wait", left or 0)) end
  end
  return ok
end

-- Cheat mode. The UI shows the warning and asks for the text; this checks both and flags the save (this one and the
-- partner's, now or when they are next here). ok[, reason]
function Coop:enable_cheat_mode(text, accepted)
  local ok, why = cheats.confirm(text, accepted)
  if not ok then return false, why end
  if cheats.on(self.save) then return true, "already enabled" end
  if not cheats.record(self.save, "enable") then return false, "no game loaded" end
  self:_send_ck()
  self:notify(say("note.cheat_on"))
  return true
end

-- The portal's settings table (coop.client.options, lib/options.lua): applied through the calls above whenever it changes and
-- in every loaded game, once it is running (the cheat flag lives in the save). A call that fails is logged once and not retried until the table changes.
function Coop:_options_tick()
  -- during the Quest Log recap (FireRed/LeafGreen) what is written into the save goes with its reload: the settings wait
  if self.options == nil or self:_ql_replaying() then return end
  local p = options.plan(self.options)
  if p.key == self.options_applied then return end
  self.options_applied = p.key
  local money = p.money
  p.money = money and not self.options_money -- once per loaded game: another setting changed later does not refill the wallet
  self.options_money = money
  for _, why in ipairs(options.apply(self, p)) do self.env.log("settings from the portal: " .. why) end
end

-- { on, used = { names }, log = { { what, minutes (play time) }, oldest first, the last 7 } }
function Coop:cheat_status() return cheats.status(self.save) end

-- The portal tells the client the honor checklist of the named challenge applied last (profiles.gd), for the OBS feed: a list of
-- short plain strings, kept as it came after the same checks the partner's copy gets (lib/obs.lua M.valid_honor)
function Coop:set_honor(list)
  self.honor = obs.valid_honor(list)
  return true
end

-- Cheat actions (cheat mode must be on): ok[, reason]. The toggles (cheat_flee, cheat_candies, cheat_balls) go through set_rule.
function Coop:cheat_give_item(id, n) return self.extras:give_item(id, n) end
function Coop:cheat_money(amount, add) return self.extras:money(amount, add) end
function Coop:cheat_badge(i, on) return self.extras:badge(i, on) end

-- mGBA's keysRead callback: the press the screen sync asked for is added to this read of the keys (one frame). A key the
-- player already holds is left alone, and only what was added here is released on the next frame.
-- The "both" dialogue mode first takes the player's A/B off the read at a shared box (lib/screen.lua, S:filter).
function Coop:on_keys_read()
  local k = self.env.keys
  if not k or (self.test and self.test.failed) then return end
  local held = k.get()
  local off = self.screen:filter(held & ~self.keys_added) -- the player's own keys (a second read this frame sees ours)
  local replay = self.trade:replaying() -- FireRed's Quest Log recap: only the player's own skip button may end it
  if replay then off = 0 end
  local lo, w = self.ls_out, self.wait
  local b = lo or (w and w.offer and w) -- or goes back through the door (lib/coop/leash.lua)
  if b then -- the B button stops waiting for the partner: a new press, held (B also runs and skips text: neither may cancel)
    if held & ~self.keys_added & M.KEY_B == 0 then b.b_at = self.frame -- up: the last frame without it
    elseif b.b_at and self.frame - b.b_at >= M.CANCEL_HOLD then
      if lo then self.cancel_ls = true else w.back_asked = true end
    end
  end
  local story = held & self.keys_off -- a held story warp ahead (story follow)
  if story ~= 0 then self.keys_hit, off = true, off | story end
  local tied = held & self.leash_off -- a step the leash refuses
  if tied ~= 0 then self.leash_hits, self.leash_tug, off = self.leash_hits + 1, true, off | tied end
  if off ~= 0 then k.clear(off) end
  local m = self.screen:take_inject()
  if m == 0 or replay then return end -- an injected A/B (the follower's CONTINUE, a shared box) would skip the recap
  local add = m & ~k.get()
  if add ~= 0 then
    k.add(add)
    self.keys_added = self.keys_added | add
  end
end
