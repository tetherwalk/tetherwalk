-- SPDX-License-Identifier: GPL-3.0-or-later

-- Shared rules and settings: which rules apply (own, host's, solo), the per-frame rule tick, the boss-level and capture tuning,
-- and the request/answer exchange by which a player asks the host to change a shared setting (docs/settings.md).
local syms = require("data.symbols")
local strings = require("lib.strings")
local rules = require("lib.rules")
local policy = require("lib.flagpolicy")
local cheats = require("lib.cheats")
local duel = require("lib.duel")
local solo = require("lib.solo")
local challenge = require("lib.challenge")
local rnd = require("lib.randomizer")
local json = require("lib.json")
local tune = require("lib.tune")
local mon = require("lib.mon")
local peers = require("lib.peers")
local reunite = require("lib.reunite")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local say, M, Coop, int, q_items, q_has = C.say, C.M, C.Coop, C.int, C.q_items, C.q_has

-- Settings from the rules in force: the ROM tweaks (lib/tweaks.lua) and what the stub
-- reads for EXP, the level cap and the shiny rolls (MB XP_A..XFLAGS; 0 = the original). In a pair battle side A (slots 0-2)
-- is the player of battle id 0; Player 1 is the host. Alone (no room) only exp_mult counts.
-- the next leader's strongest Pokémon by badges; 8: the Champion's. Emerald's are the default; the other games' come from
-- data/<game>/tweaks.lua `boss` (tools/games/*.mjs, read from pret's trainer parties)
local has_tw, TW = pcall(require, "data.tweaks")
M.BOSS_LEVELS = has_tw and TW.boss or { [0] = 15, 19, 24, 29, 31, 33, 42, 46, 58 }
local CAP_FX = { half = 0, quarter = 1, hard = 2 }
local SHINY_ROLLS = { gen3 = 0, gen6 = 1, charm = 5 } -- 1 - (8191/8192)^(n+1): 1/4096 and 1/1365

-- XFLAGS bit 8 (XF_SHARE_B, Radical Red's Exp. Share per player): in the master of a pair battle, the partner's share
-- flag as its "ps" sent it (patches/games/frlg.c share_flag, share_mon)
function Coop:_share_b()
  local p = self.pair
  return p:busy() and p.o and p.o.id == 0 and p.partner_sel and p.partner_sel.xs == 1 and 8 or 0
end

-- XFLAGS bit 64 (XF_LENT): in the master of a pair battle, the partner's build can send out one of the master's Pokémon while the
-- master is using its last one ("ps" lm). An older one would open a party screen with nobody to choose and hang the battle
function Coop:_lent_x()
  local p = self.pair
  return p:busy() and p.o and p.o.id == 0 and p.partner_sel and p.partner_sel.lm == 1 and 64 or 0
end

-- Settings (lib/challenge.lua), every 8 frames while in the game: also in a battle, where the stub's overworld
-- hook is not gMain's callback1 and _tune does not run. XFLAGS bits 4 (XF_NO_CATCH), 8 (XF_SHARE_B) and 64 are written here for the
-- same reason.
function Coop:_challenge_tick()
  self.challenge.hold = self.pair:busy()
  self.challenge.friendly = self.pair:busy() and self.pair.o ~= nil and self.pair.o.duel ~= nil
  self.challenge.recap = self:_ql_replaying() -- the recap's bag and party are not the player's
  local note = self.challenge:tick(self:_rules(), self.save:overworld() and not self.pair:busy(), self.is_host or not self.in_room,
    self.frame)
  if note then self:notify(note) end
  local x = self.box:u8("XFLAGS")
  local want = (self.challenge.no_catch and x | 4 or x & ~4) & ~(8 | 16 | 32 | 64) | self:_share_b() | self:_rc_x() | self:_lent_x()
  if want ~= x then self.box:set_u8("XFLAGS", want) end
end

function Coop:_tune()
  local r, p, box = self:_rules(), self.pair, self.box
  local free = self.save:overworld() and not p:busy()
  self.gamerules.reading = self:_someone_reads()
  self.gamerules:tick(r, free, self.frame) -- settings (lib/gamerules.lua)
  self:_wipe_tick(r)
  self.screen.auto = r.own_text_auto > 0 and r.own_text_auto * 60 or nil -- (lib/screen.lua)
  local ar = p:busy() and p.o and not p.o.duel and p.active_rules
  local xa, xb
  if ar then
    local a_host = (p.o.id == 0) == self.is_host
    local base = ar.exp_mult * ar.exp_pair
    xa = base * (a_host and ar.exp_p1 or ar.exp_p2) // 10000
    xb = base * (a_host and ar.exp_p2 or ar.exp_p1) // 10000
  else
    xa = r.exp_mult * (self.in_room and (self.is_host and r.exp_p1 or r.exp_p2) or 100) // 100
    xb = xa
  end
  local rr, cap = ar or r, 0
  if rr.level_cap == "boss" and self.save:flag(duel.FLAG_GAME_CLEAR) ~= 1 then
    local n = 0
    for i = 1, 8 do if self.save:flag(K.FLAG_BADGE08_GET - 8 + i) == 1 then n = n + 1 end end
    cap = math.max(1, math.min(100, M.BOSS_LEVELS[n] + rr.level_cap_margin + (rr.trainer_level or 0))) -- the trainer level moves the bosses too
  end
  self.extras.cap_on = cap > 0 -- the Rare Candies of Convenience, and their cap (lib/tweaks.lua candy_cap)
  r.candy_cap = r.conv_candies and cap or 0
  r.first_run = self.gamerules:first_run() -- (lib/tweaks.lua _story)
  self.tweaks:apply(r, self.gamerules.ref)
  local want = { XP_A = xa == 100 and 0 or xa, XP_B = xb == 100 and 0 or xb, CAP = cap, CAP_FX = CAP_FX[rr.level_cap_effect] or 0,
    SHINY = SHINY_ROLLS[rr.shiny] or 0,
    -- 1: XF_NO_TRADED, also in a trio battle with the reserve's Pokémon lent, not traded; the battle sees another trainer id)
    XFLAGS = ((rr.traded_bonus == false or p:busy() and p.o and p.o.lend) and 1 or 0) | (r.hm_bag and 2 or 0) -- 2: XF_HM_BAG (set in the field: r)
      | (self.challenge.no_catch and 4 or 0) -- 4: XF_NO_CATCH
      | self:_share_b() -- 8: XF_SHARE_B (Radical Red's Exp. Share, set by _challenge_tick)
      | self:_lent_x() -- 64: XF_LENT (also in _challenge_tick)
      | self:_rc_x() } -- 16, 32: XF_TRIO and XF_RC (lib/coop_reserve.lua; also in _challenge_tick, which runs in a battle)
  for k, v in pairs(want) do
    if k:find("^XP") then
      if box:u16(k) ~= v then box:set_u16(k, v) end
    elseif box:u8(k) ~= v then
      box:set_u8(k, v)
    end
  end
end

-- The level cap cuts EXP in the stub (patches/coop_ball_exp.h exp_tune) without a word of its own.
local CAP_NOTE = { [0] = "note.cap_half", [1] = "note.cap_quarter", [2] = "note.cap_hard" } -- by CAP_FX

local function party_at(m, addr) -- the six of a party: id (personality and trainer id), level, EXP and HP
  local out, raw = {}, m.readRange(addr, K.PARTY_SIZE * mon.BYTES)
  for i = 1, K.PARTY_SIZE do
    local p = raw:sub((i - 1) * mon.BYTES + 1, i * mon.BYTES)
    if mon.has(p) then out[i] = { id = p:sub(1, 8), level = p:byte(mon.LEVEL + 1), exp = mon.exp(p), hp = mon.hp(p) } end
  end
  return out
end

-- The first time in a session that the cap costs a Pokemon of this player EXP, say which cap and what it does. Two signs, in
-- a battle: one at or over the cap gains EXP ("hard": it reaches the cap, where the gain was clipped), or a rival faints while
-- one at or over it is out (it gets less, or with "hard" nothing at all).
function Coop:_cap_tick()
  if self.cap_said then return end
  local m, p = self.env.mem, self.pair
  local cap, pair_on = self.box:u8("CAP"), p:busy()
  if cap == 0 or cap >= 100 or m.read8(A.gMain + tune.GMAIN_INBATTLE) & tune.INBATTLE_BIT == 0
    or pair_on and (p.state ~= "battle" or p.o.duel) then
    self.cap_seen = nil
    return
  end
  local base, count = 0, K.PARTY_SIZE -- this player's slots of the battle party
  if pair_on then base, count = p.base, K.MULTI_PARTY_SIZE end
  local fx = self.box:u8("CAP_FX")
  local own, foes, was = party_at(m, A.gPlayerParty), party_at(m, A.gEnemyParty), self.cap_seen
  self.cap_seen = { own = own, foes = foes }
  if not was then return end
  local hit = false
  for i = base + 1, base + count do
    local now, old = own[i], was.own[i]
    if now and old and now.id == old.id and now.exp > old.exp and (fx == 2 and now.level or old.level) >= cap then hit = true end
  end
  local fainted = false
  for i = 1, K.PARTY_SIZE do
    local now, old = foes[i], was.foes[i]
    if now and old and now.id == old.id and old.hp > 0 and now.hp == 0 then fainted = true end
  end
  if fainted then
    for b = 0, math.min(m.read8(A.gBattlersCount), 4) - 1 do
      local slot = m.read16(A.gBattlerPartyIndexes + 2 * b)
      local me = m.read8(A.gBattlerPositions + b) & 1 == 0 and slot >= base and slot < base + count and own[slot + 1]
      if me and me.hp > 0 and me.level >= cap then hit = true end
    end
  end
  if hit then
    self.cap_said = true
    self:notify(say(CAP_NOTE[fx] or CAP_NOTE[0], cap))
  end
end

function Coop:_send_rules()
  local r = self:_rules() -- with a started game's randomizer
  local shared, picks, hold = rules.pick_shared(r), self.picks_off or {}, self.story_held or nil
  -- told to a newcomer alone (a trio), the others still have the last one: _rules_tick compares with that
  if not self.hello_to then self.sent_ru, self.sent_picks, self.sent_hold = r, picks, hold end
  local clears, key = self:_story_clears()
  if not self.hello_to then self.sent_cl = key elseif key ~= self.sent_cl then self.sent_cl = false end -- false: everybody is told again
  for k, v in pairs(picks) do shared[k] = v end
  -- hold: "individual" only until the stories are compared; cl: three players, whose story is no longer held (lib/coop/own.lua)
  self:send({ t = "ru", r = shared, hold = hold, cl = clears })
end

-- The cheat flag goes to the partner with the life of this game: if this game goes back to a joint save from before the cheat
-- (or is loaded again), what it enabled never happened and the partner does not take the flag.
function Coop:_send_ck()
  if self.life and self.sock and cheats.on(self.save) then self:send({ t = "ck", on = true, l = self.life }) end
end

-- Story mode "individual" (free_mode): the story does not need both players. It is a shared setting: the value in
-- force is the host's, with or without the partner here.
-- Alone, a save whose last host played the story together keeps it together: a guest's own setting does not open what that
-- host chose to wait for.
function Coop:_free_effective()
  local free = self:_rules().free_mode
  if free and self:_story_waits() then return false end
  if free and not self:_partner_ok() and not self.host_rules and not self.cp_solo and solo.mode(self.save) == 1 then
    if not self.mode_noted then
      self.mode_noted = true
      self:notify(say("note.free_kept"))
    end
    return false
  end
  return free
end

local function differs(a, b)
  if not b then return true end
  if a == b then return false end -- _rules gives the same table while nothing changes
  for _, k in ipairs(rules.SHARED) do
    if a[k] ~= b[k] then return true end
  end
  return false
end

--- The story goes each player's own way, or is shared again.
---@param ind boolean
function Coop:_story_mode(ind)
  if ind == policy.individual then return end
  policy.individual = ind
  self.rd_sent = nil
  self.sync:forget() -- each story goes its own way from here, or is weighed anew
  self.sync:league(false)
  -- back to "together": the join merge again (only allowed with equal stories, so it settles the map toggles)
  if not ind and self:_partner_ok() then self.state_due = true end
end

function Coop:_rules_tick()
  self:_story_held_tick()
  local r = self:_rules()
  self:_story_mark(r.free_mode)
  policy.legend_shared = r.legendaries == "thrower"
  reunite.leader_tms = r.leader_tm_late == true
  self:_story_mode(r.free_mode == true)
  self.pair.host_rules = not self.is_host and self.host_rules or nil -- a pair battle's rules start from the host's too
  if differs(r, self.shown) then
    self.rules_rev = self.rules_rev + 1
  end
  self.shown = r -- also when it says the same: the next comparison is then with this very table
  if not self.is_host then return end
  for i = #self.reqs, 1, -1 do -- the host already has the value that was asked: nothing left to decide
    local q = self.reqs[i]
    if r[q.k] == q.v then self:_close_request(i, true) end
  end
  if self:_partner_ok() then
    -- a chosen starter dropped for a partner on another version reads the same in `r`: what was chosen is compared too
    if differs(r, self.sent_ru) or differs(self.picks_off or {}, self.sent_picks or {}) or (self.story_held or nil) ~= self.sent_hold then self:_send_rules() else self.sent_ru = r end
  end
end

-- ---- who decides the shared settings (docs/settings.md; messages "rq" and "ra" in docs/protocol.md) -----------------------

-- The guest asks the host to change a shared setting. Nothing changes here until the host accepts (the new value comes back in
-- "ru"). Asking for the value already in force withdraws an earlier request for that setting. ok[, reason]
function Coop:request_rule(k, v)
  if not rules.is_shared(k) or not rules.valid(k, v) then return false, "not a shared setting or not one of its values" end
  local fixed = self:_rnd_refuse(k, v)
  if fixed then return false, fixed end
  if self.is_host or not self.host_rules or not self:_partner_ok() then return false, "there is no host to ask" end
  for i = #self.mine, 1, -1 do
    if self.mine[i].k == k then table.remove(self.mine, i) end
  end
  self.req_n = self.req_n + 1
  if self.host_rules[k] ~= v then self.mine[#self.mine + 1] = { id = self.req_n, k = k, v = v } end
  self.rules_rev = self.rules_rev + 1
  self:send({ t = "rq", id = self.req_n, k = k, v = v })
  return true
end

-- The host receives a request: one per setting is kept, the newest (with three players, one per setting and guest)
function Coop:_on_request(msg)
  local k, v, id = msg.k, msg.v, int(msg.id)
  if msg.done == true then return self:_on_lock_settled(msg, id) end
  if not self.is_host and msg.lock == true and id and type(msg.items) == "table" then
    -- the host asks for several locked rules at once (a profile): one request lists them, answered as a whole
    local items = {}
    for _, it in ipairs(msg.items) do
      if type(it) == "table" and type(it.k) == "string" and rules.is_locked(it.k) and rules.valid(it.k, it.v) and self:_rules()[it.k] ~= it.v then
        items[#items + 1] = { k = it.k, v = it.v }
      end
    end
    for i = #self.reqs, 1, -1 do -- one per setting: an older request that names any of these rules is replaced
      for _, it in ipairs(items) do
        if q_has(self.reqs[i], it.k) then table.remove(self.reqs, i); break end
      end
    end
    if #items > 0 then
      self.reqs[#self.reqs + 1] = { id = id, k = items[1].k, v = items[1].v, lock = true, items = #items > 1 and items or nil }
      self:notify(strings.get(#items > 1 and M.LOCK_ASK_IN_N or M.LOCK_ASK_IN))
    end
    self.rules_rev = self.rules_rev + 1
    return
  end
  if not self.is_host and msg.lock == true and id and type(k) == "string" and rules.is_locked(k) and rules.valid(k, v) then
    for i = #self.reqs, 1, -1 do -- the host asks for a change of a locked rule: kept for this player to answer (one per setting)
      if q_has(self.reqs[i], k) then table.remove(self.reqs, i) end
    end
    if self:_rules()[k] ~= v then
      self.reqs[#self.reqs + 1] = { id = id, k = k, v = v, lock = true }
      self:notify(strings.get(M.LOCK_ASK_IN))
    end
    self.rules_rev = self.rules_rev + 1
    return
  end
  if not self.is_host or not id or type(k) ~= "string" or not rules.is_shared(k) or not rules.valid(k, v) then return end
  for i = #self.reqs, 1, -1 do
    -- a trio's ids carry the asker's seat (lib/coop_trio.lua): the other guest's request stays, since replacing it unanswered
    -- left it pending on that guest's screen for ever
    if self.reqs[i].k == k and not (self.trio and self.reqs[i].id % peers.SEATS ~= id % peers.SEATS) then table.remove(self.reqs, i) end
  end
  if rules.merge(self.pair.rules)[k] ~= v then
    self.reqs[#self.reqs + 1] = { id = id, k = k, v = v }
    self:notify(say("note.setting_asked"))
  end
  self.rules_rev = self.rules_rev + 1
end

-- Three players: one guest's word decides a locked rule for the room. The host tells it to the other one, whose copy of the question
-- closes (left open, it could still be accepted, and that save was marked modified for a change that never came) and whose save is
-- marked too when the rules did change. `by` is the seat that decided or asked.
function Coop:_lock_settled(id, by, set, ok)
  if self.trio and self.is_host then self:send({ t = "rq", done = true, id = id, by = by, set = set, ok = ok }) end
end

function Coop:_on_lock_settled(msg, id)
  if self.is_host then return end
  for i = #self.reqs, 1, -1 do
    if self.reqs[i].lock and self.reqs[i].id == id then table.remove(self.reqs, i) end
  end
  -- the one who asked (no id) counted it when the host said yes; the one who answered the host's question counts it here
  if msg.ok == true and (id ~= nil or msg.by ~= self.seat) and type(msg.set) == "table" and self:_rnd_started() then
    for _, it in ipairs(msg.set) do
      if type(it) == "table" and type(it.k) == "string" and rules.is_locked(it.k) then self:_mark_modified() end
    end
  end
  self.rules_rev = self.rules_rev + 1
end

-- Closes the host's i-th request (accepted or not) and tells the guest
function Coop:_close_request(i, accepted)
  local q = table.remove(self.reqs, i)
  self.rules_rev = self.rules_rev + 1
  self:send({ t = "ra", id = q.id, k = q.k, v = q.v, ok = accepted })
  return q
end

-- The host answers request id: accepted, it is applied here and reaches the guest in "ru". ok[, reason]
function Coop:answer_request(id, accept)
  for i, q in ipairs(self.reqs) do
    if q.id == id then
      if accept and self.is_host then
        local ok, why = self:set_rule(q.k, q.v, true) -- the guest asked and the host says yes: both consent
        if not ok then return false, why end
        if rules.is_locked(q.k) and self:_rnd_started() then self:_lock_settled(nil, q.id % peers.SEATS, { { k = q.k, v = q.v } }, true) end
      elseif accept and q.lock and not self.trio and self:_rnd_started() then -- in a trio the other guest's "no" may have come first
        for _ = 1, #q_items(q) do self:_mark_modified() end -- the guest says yes to the host's change (the host applies it when it hears the "ra")
      end
      self:_close_request(i, accept == true)
      return true
    end
  end
  return false, "no such request"
end

-- The guest hears the answer
function Coop:_on_answer(msg)
  local id = int(msg.id)
  for i, q in ipairs(self.mine) do
    if q.id == id then
      table.remove(self.mine, i)
      if q.lock and self.is_host then -- the guest answered the host's change of a locked rule (or of all the rules of a batch)
        self.rules_rev = self.rules_rev + 1
        local many = q.items ~= nil
        if msg.ok == true then
          local any, set = false, {}
          for _, it in ipairs(q_items(q)) do
            local ok = self:set_rule(it.k, it.v, true)
            if ok then
              any, set[#set + 1] = true, { k = it.k, v = it.v }
              self:_refuse({ k = it.k, v = it.v, why = strings.get(M.LOCK_ACCEPTED) }) -- the portal takes the new value
            end
          end
          self:_lock_settled(id, int(msg.from), set, any)
          self:notify(strings.get(any and (many and M.LOCK_ACCEPTED_N or M.LOCK_ACCEPTED) or M.LOCK_ASKED))
        else
          self:_lock_settled(id, int(msg.from), nil, false)
          self:notify(strings.get(many and M.LOCK_REJECTED_N or M.LOCK_REJECTED))
        end
        return
      end
      if msg.ok == true and rules.is_locked(q.k) and self:_rnd_started() then self:_mark_modified() end
      self.answer = { n = (self.answer and self.answer.n or 0) + 1, k = q.k, v = q.v, ok = msg.ok == true }
      self.rules_rev = self.rules_rev + 1
      self:notify(say(msg.ok == true and "note.request_yes" or "note.request_no"))
      return
    end
  end
end

-- What the portal needs to draw the settings (coop_main.lua puts it in the status line): guest = this player is the guest of a
-- room with a host that has answered; shared = the values in force; reqs (host) and mine (guest) = requests waiting;
-- answer = the last one answered ({ n counts them, k, v, ok }).
-- rnd_cfg = the started game's
-- randomizer as its save keeps it (the rnd_* keys, rnd_ours, rnd_room, rnd_seed); run_hack = what fixed the run, from digest
-- (Coop:_run_hack); host_cfg = on a guest that has its host's rules, { n = how many "ru" it took (the portal writes settings.shared into the
-- guest's game slot whenever n moves), fresh = its game has not reached its starter (an empty slot takes the host's whole configuration) };
-- peer_cfg = { mine, theirs } (the two digests in hex) while the partner's started run is refused (note.peer_cfg).
function Coop:settings_view()
  local r, shared = self:_rules(), {}
  for _, k in ipairs(rules.SHARED) do shared[k] = r[k] end
  local guest = not self.is_host and self.host_rules ~= nil
  -- the portal writes these into the guest's game slot: "individual" while "together" is held back is no choice of anybody's, and a cut
  -- there would leave the slot on it. The next "ru" brings what was decided
  if guest and self.host_hold then shared.free_mode = nil elseif guest and self.story_held then shared.free_mode = self.host_rules.free_mode end
  local dg = self.my_dg
  return { guest = guest, shared = shared, reqs = self.reqs, mine = self.mine, answer = self.answer,
    refused = self.refused, rnd_fixed = self.rnd_lock ~= nil or nil, modified = challenge.modified(self.save), -- rnd_fixed: the randomizer's keys are closed (the game started)
    screen_for = r.own_screen and self.sv_for or nil, -- whom the screen is shared with (lib/coop_watch.lua), for the portal to keep
    rnd_log = self:_rnd_log(r),
    rnd_cfg = self.rnd_lock, run_hack = self:_run_hack(),
    host_cfg = guest and { n = self.ru_n, fresh = not self:_rnd_started() } or nil,
    peer_cfg = self.peer_bad == "cfg" and dg and self.peer_dg and { mine = ("%08x"):format(dg.value), theirs = ("%08x"):format(self.peer_dg.value) } or nil }
end

-- the run's configuration as its save holds it, for the portal's game slot (repair, Settings.run_report_of): nil before the
-- starter. digest (8 hex digits) and late are the run record's; hack_config ("hack" / "portal") the digest's bit; on a game with a record in
-- data/hackcfg.lua, hack_mode = the mode whose whole state the game holds now (left out when no answer of the hack's question leaves
-- it: its own Options menu mixed them) and hack_rnd = its own randomizer switches (own_rnd.flags bits).
function Coop:_run_hack()
  local dg = self.my_dg
  if not dg then return nil end
  local out = { digest = ("%08x"):format(dg.value), late = dg.late, hack_config = dg.hack and "hack" or "portal" }
  local h = rules.hack()
  local st = h and rnd.cfg_read(self.save, h)
  if st then
    out.hack_mode = rnd.cfg_mode_id(h, st)
    local t = rnd.TID_SYNC and rnd.tid_read(self.save)
    out.hack_rnd = t and t.m or nil
  end
  return out
end

-- the randomizer's spoiler log for the portal's settings (view.rnd_log;). It
-- runs to ~68 KB, so it is built once per configuration (rnd.signature of the rules in force) and kept; the status line carries the
-- kept text, and coop_main.lua rebuilds that line only when its key changes. nil (no button) outside a game or with every option off.
function Coop:_rnd_log(r)
  if self.screen.where ~= "game" or not self.save:sb1() or not rnd.any(r) then return nil end
  local sig = rnd.signature(r)
  if self.rnd_log_sig ~= sig then
    self.rnd_log_sig = sig
    self.rnd_log_text = rnd.log_text(self.tweaks, r, self.env.mem)
    if self.rnd_log_text == "" then self.rnd_log_text = nil end
  end
  return self.rnd_log_text
end

-- the portal's console cuts a line at 4095 bytes (portal/src/mgba_core.cpp on_log), and the log runs to ~130 KB, so it cannot
-- ride the status line: the cut line is not JSON, the portal drops it and shows it as a notice. status_settings() is the view the status
-- line carries: the log left out, its signature in view.rnd_log_sig, and, the first time a signature is seen, the log as chunk lines
-- ("@@coop-debug rndlog {sig, i, n, t}", whole lines of text, each under RNDLOG_LINE bytes). The portal (portal.gd parse_status) puts
-- the chunks together and hands the settings screen the text again as view.rnd_log, so the screen is as it was.
M.RNDLOG_PREFIX = "@@coop-debug rndlog "
M.RNDLOG_LINE = 3500 -- bytes of one chunk line, JSON escapes and prefix included (the console's cut is 4095)

function M.rnd_log_lines(sig, text)
  local parts, cur, size = {}, {}, 0
  local room = M.RNDLOG_LINE - #M.RNDLOG_PREFIX - #json.encode({ sig = sig, i = 999, n = 999, t = "" })
  for line in text:gmatch("[^\n]*\n?") do
    if line ~= "" then
      local w = #json.encode(line) - 2 -- the line as the chunk's string holds it (escapes, without the quotes)
      assert(w <= room, "a log line longer than a chunk")
      if size + w > room then parts[#parts + 1] = table.concat(cur); cur, size = {}, 0 end
      cur[#cur + 1] = line
      size = size + w
    end
  end
  if #cur > 0 then parts[#parts + 1] = table.concat(cur) end
  local out = {}
  for i, t in ipairs(parts) do out[i] = M.RNDLOG_PREFIX .. json.encode({ sig = sig, i = i, n = #parts, t = t }) end
  return out
end

-- The settings part of the status line, and the chunk lines to log before it (nil when there is nothing new to send)
function Coop:status_settings()
  local v = self:settings_view()
  local log = v.rnd_log
  if log == nil then return v end
  v.rnd_log = nil
  local sig = (self.rnd_log_sig or "") .. ":" .. #log
  v.rnd_log_sig = sig
  if self.rnd_log_sent == sig then return v end
  self.rnd_log_sent = sig
  return v, M.rnd_log_lines(sig, log)
end
