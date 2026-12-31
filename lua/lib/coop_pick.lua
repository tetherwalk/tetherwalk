-- SPDX-License-Identifier: GPL-3.0-or-later

-- Who fights a trainer battle in a trio room. The challenged player's game asks (`bq`),
-- every seat queues with X (`bj`) or leaves with Circle (`bl`), and once the third is in the challenged game sends the order
-- (`bg`): the first two in the queue fight, the third is the reserve. Every message travels with `echo`, so the relay's order is
-- the queue everywhere. There is no time limit: the card waits for a seat that is busy (a menu, a trade) and for the third press.
--
-- State (self.bp, "battle pick"; self.pick is the starter pick):
--   ch        the challenged seat (the one whose script asked for the battle)
--   kind, a, b, lone, kb, sp   what the pair battle needs (the trainers, as pair.decide gave them)
--   hold      the seats whose game waits on the card: the challenged one from the start, a free seat once it says `bl {ready}`
--   q         the queue (seats, in the relay's order); after `bg` it is { first, second, reserve }
--   go        `bg` arrived: the order is fixed
--   mine      this game's script asked (it waits, held, until the pair battle or a release)
--   hold_me   this game holds its own controls for the card
--   began     the pair battle of this game's pick began (fighters)
--   vs_done   the `vs` event went out: the card closes
-- The fighters run the usual pair battle (lib/pair.lua) between them: the first in the queue is link id 0 and asks (`pb`, marked
-- `bp`), the second accepts through the bypass in Coop:_on_pair_request. A fighter that is the challenged player goes on as the
-- one who talked to the trainer (role 1); the other fighter ends as a wild battle (role 0), the duo's rule. A challenged player
-- who sat out waits and takes the result (`br`) as a stand-in: won = the trainer's flags and the script goes on, lost = it ends.
--
-- The reserve's party. On `bg` the reserve lends its first two Pokémon that can fight
-- (`rm`, one to each fighter; a reserve with one lends it to the first fighter only, with none it is no reserve and the battle is
-- a plain pair battle). Each fighter's battle party carries it after its two chosen ones (slots 2 and 5, lib/pair.lua M.arrange). After the
-- battle the master sends what goes back (`gf` kind `rb`, queued by the relay, so a reserve that dropped gets it on rejoin): each
-- lent Pokémon as the battle left it, the reserve's third of the prize and the loss. The reserve's own copies never leave its
-- party: `rb` overwrites them (matched by personality and trainer id), evolves the ones that levelled up on a win and, on a loss,
-- runs the native whiteout (CB2_WhiteOut) and pays as the fighters do. State (self.lend, the reserve's game):
--   k         the lend key (`rm` and `rb` carry it as `s`)
--   f         the fighters { first, second } (the first is the battle's master, who sends `rb`)
--   money0    the money right before the whiteout (a loss pays from it)
--   state     "out" (lent, held), "white" (a loss, the whiteout is due), "whiting", "evolve"
--   evo, ev   the party slots to evolve, and the one under way ("sent", "in", "back")
local peers = require("lib.peers")
local pair = require("lib.pair")
local mon = require("lib.mon")
local mailbox = require("lib.mailbox")
local tune = require("lib.tune")
local N = require("lib.names")
local A = require("data.symbols").addr
local K = require("data.symbols").const
local REG_BLDCNT, REG_BLDY = 0x04000050, 0x04000054 -- hardware: the whiteout's fade to black (as the rollback's, lib/coop.lua)

return function(Coop, D)
  local int = D.int

  Coop.PICK_REVEAL_FRAMES = 120 -- a seat that does not fight sees the order this long before the card closes
  Coop.PICK_TYPES = { bq = true, bj = true, bl = true, bg = true, bx = true, br = true }

  local function copy(t)
    local o = {}
    for i, v in ipairs(t) do o[i] = v end
    return o
  end

  local function seat_of(v)
    local s = int(v)
    return s ~= nil and peers.valid_seat(s) and s or nil
  end

  local function in_queue(bp, s)
    for _, x in ipairs(bp.q) do if x == s then return true end end
    return false
  end

  --- Three stand together and this game can ask: the trio's rules (also in split play).
  ---@return boolean
  function Coop:_bpk_ready()
    return self.trio and self.bp == nil and self.bp_mine == nil and self.gate_party ~= nil and #self.gate_party == 2
      and self:_partner_ok()
  end

  --- The challenged game: ask the pick. The script stays waiting (PB_REQ is clear, no fallback is set) until the pair battle,
  --- a stand-in result or a release.
  ---@param d table what the pair battle needs (the trainers, as pair.decide gave them)
  function Coop:_bpk_open(d)
    self.bp_mine = d
    self.env.log(string.format("trainer battle %d: the pick (who fights) is open", d.a))
    self:send({ t = "bq", s = self.seat, kind = "trainer", a = d.a, b = d.b, lone = d.lone or nil, kb = d.keep_b, sp = d.split,
      hold = { self.seat }, echo = true })
  end

  --- What the portal's card shows (the status line's `pick`), or nil when there is none.
  ---@return { phase: string, challenged: integer, kind: string, queue: integer[], hold: table }?
  function Coop:pick_view()
    local bp = self.bp
    if not bp or bp.vs_done then return nil end
    local hold = {}
    for s = 0, peers.SEATS - 1 do if bp.hold[s] then hold[#hold + 1] = s end end
    return { phase = bp.go and "reveal" or "open", challenged = bp.ch, kind = bp.kind, queue = copy(bp.q), hold = hold }
  end

  --- X on the card (the portal's join button): this seat takes the next place.
  ---@return boolean sent
  function Coop:pick_join()
    local bp = self.bp
    if not (bp and not bp.go and bp.hold[self.seat] and not in_queue(bp, self.seat)) then return false end
    return self:send({ t = "bj", s = self.seat, echo = true })
  end

  --- Circle on the card: this seat leaves its place.
  ---@return boolean sent
  function Coop:pick_leave()
    local bp = self.bp
    if not (bp and not bp.go and in_queue(bp, self.seat)) then return false end
    return self:send({ t = "bl", s = self.seat, echo = true })
  end

  --- A pick message (all of them echo, so this game's own comes back too, in the relay's order).
  ---@param t string the message type
  ---@param msg table
  function Coop:_bpk_on(t, msg)
    local f = seat_of(msg.from)
    if not (f and self.peers) then return end
    if f ~= self.seat and peers.refused(self.peers[f]) then return end
    local bp = self.bp
    if t == "bq" then
      if bp then
        -- two challenged players asked at once: the first in the relay's order counts; the other's script ends
        if f == self.seat and bp.ch ~= self.seat and self.bp_mine then
          self.bp_mine = nil
          self.pb_release = true
        end
        return
      end
      local mine = nil
      if f == self.seat then
        mine = self.bp_mine
        if not mine then return end
      end
      local nb = { ch = f, kind = msg.kind, a = int(msg.a) or 0, b = int(msg.b) or 0, lone = msg.lone == true,
        kb = msg.kb ~= false, sp = msg.sp == true or nil, hold = {}, q = {}, go = false,
        mine = mine ~= nil, held_script = mine ~= nil, frame = self.frame }
      if type(msg.hold) == "table" then
        for _, x in ipairs(msg.hold) do
          local s = seat_of(x)
          if s then nb.hold[s] = true end
        end
      end
      nb.hold[f] = true
      self.bp, self.bp_mine = nb, nil
    elseif not bp then
      return
    elseif t == "bj" then
      if bp.go or not bp.hold[f] or in_queue(bp, f) or #bp.q >= peers.SEATS then return end
      bp.q[#bp.q + 1] = f
      if #bp.q == peers.SEATS and bp.ch == self.seat and not bp.bg_sent then
        bp.bg_sent = true
        self:send({ t = "bg", s = self.seat, f = { bp.q[1], bp.q[2] }, r = bp.q[3], echo = true })
      end
    elseif t == "bl" then
      if bp.go then return end
      if msg.ready == true then -- this seat's game is free and waits on the card
        bp.hold[f] = true
      else
        for i, x in ipairs(bp.q) do if x == f then table.remove(bp.q, i); break end end
      end
    elseif t == "bg" then
      if bp.go or f ~= bp.ch then return end
      local fl = type(msg.f) == "table" and msg.f or {}
      local a, b, r = seat_of(fl[1]), seat_of(fl[2]), seat_of(msg.r)
      if not (a and b and r) or a == b or a == r or b == r then return end
      bp.go, bp.q, bp.go_frame = true, { a, b, r }, self.frame
      local fighter = a == self.seat or b == self.seat
      if not fighter then bp.vs_at = self.frame + Coop.PICK_REVEAL_FRAMES end
      if r == self.seat then self:_lend_out(bp) end -- the reserve's Pokémon go to the fighters
    elseif t == "bx" then
      self:_bpk_clear(tostring(msg.why or "cancelled"), false, true)
    elseif t == "br" then
      if not bp.go or f ~= bp.q[1] or bp.q[1] == self.seat or bp.q[2] == self.seat then return end
      self:_bpk_result(msg.won == true)
    end
  end

  -- The result for a seat that did not fight. The challenged one that sat out stands in for the trainer's script.
  function Coop:_bpk_result(won)
    local bp = self.bp
    if bp.held_script then
      bp.held_script = false
      if won then
        for _, id in ipairs({ bp.a, bp.b }) do
          if id and id ~= 0 then self.save:write_flag(K.TRAINER_FLAGS_START + id, 1) end
        end
        self.pb_continue = true
        self.env.log("trainer battle: won by the two fighters, the script goes on")
      else
        self.pb_release = true
        self.env.log("trainer battle: lost by the two fighters, the script ends (the trainer stays)")
      end
    end
    if won and bp.ch ~= self.seat then -- this seat did not fight: as for the fighter who did not talk (Coop:_won_hold)
      self:_won_hold({ bp.a, bp.kb and not bp.lone and bp.b or 0 }, bp.ch)
    end
    if won then self:_champion_beaten(bp.a or 0) end
    self:event("br", { won = won })
    self.bp = nil
  end

  --- The result of a pick the challenged reserve did not see (gf kind `br`, from the queue). Still waiting on it: the same as the
  --- echo. Its script already ended (this game dropped and lost the pick): a win writes the trainers' flags now, so they stay beaten.
  --- Not a Leader's or the rival's: what comes after them (the badge, the scene) is the script's, so they battle again.
  ---@param msg table
  function Coop:_bpk_late(msg)
    local won = msg.won == true
    local bp = self.bp
    if bp and bp.go and bp.held_script and bp.ch == self.seat then
      self:_bpk_result(won)
      return
    end
    if won then
      for _, id in ipairs({ int(msg.ta) or 0, int(msg.tb) or 0 }) do
        if id ~= 0 and not pair.script_gives(id) then self.save:write_flag(K.TRAINER_FLAGS_START + id, 1) end
      end
    end
    self.env.log("trainer battle: the result came late (" .. (won and "won" or "lost") .. ")")
    self:event("br", { won = won, late = true })
  end

  --- The pick ends without a result: cancelled by a seat, or a drop. The script of the challenged game ends and the trainer stays.
  --- `inside`: called from Coop:_pair_lost (do not enter it again). `told`: it came from a `bx` (nothing more to send).
  --- Not while the battle goes on here without the other fighter (Pair:goes_on): it ends by itself and its result still counts
  --- (Coop:_bpk_finished); one that is cut in the end closes the pick then.
  ---@param why string
  ---@param inside? boolean
  ---@param told? boolean
  function Coop:_bpk_clear(why, inside, told)
    local bp = self.bp
    if not bp then return end
    if bp.began and self.pair:goes_on() then self.pair:abort(why); return end
    self.bp = nil
    if not told then self:send({ t = "bx", s = self.seat, why = why, echo = true }) end
    local pr = self.pb_request
    if pr and pr.pick then self.pb_request, self.pb_retry_at = nil, nil end
    if bp.held_script then self.pb_release = true; self:_scene_cut() end
    if not inside and self.pair:busy() and self.pair.o.pick then self:_pair_lost(why, false) end
    -- closed after the order and before the pair battle: the reserve already lent, and only the first fighter can say that
    -- nothing comes back (from the battle on it is _lend_pump's). Without it the reserve would be held for LEND_GRACE.
    if bp.go and bp.q[1] == self.seat and not bp.began and not (self.pair:busy() and self.pair.o.pick) then
      if bp.lk then self:_lend_none(bp.q[3], bp.lk) else self.bp_shut = { rs = bp.q[3], frame = self.frame } end
    end
    self.env.log("trainer pick cancelled: " .. why)
    self:event("bx", { why = why })
  end

  --- This game was loaded (or started) again with the card open: the script that asked is gone, and the seat with it, so the card
  --- closes for the three. With the order fixed, a reserve's load stops nobody; a battle that began ends by the pair's own way.
  function Coop:_bpk_loaded()
    local bp = self.bp
    if bp and bp.began then return end
    if bp and bp.go and bp.q[3] == self.seat then self.bp = nil; return end
    if bp then
      bp.held_script = false -- no script waits in the loaded game: nothing to release
      self:_bpk_clear("a game was loaded")
    elseif self.bp_mine then
      self:send({ t = "bx", s = self.seat, why = "a game was loaded", echo = true }) -- after our own "bq", still on its way
    end
    self.bp_mine = nil
  end

  function Coop:_bpk_drop(why)
    if self.bp_mine then
      -- our "bq" may have reached the others before its echo was lost: the card it opened there closes with ours
      self:send({ t = "bx", s = self.seat, why = why, echo = true })
      self.bp_mine = nil
      self.pb_release = true
    end
    if self.bp then self:_bpk_clear(why, false, true) end
  end

  --- This game's pair battle of the pick began: the card closes (the native VS screen is next).
  ---@param role integer 1 when this player talked to the trainer
  function Coop:_bpk_began(role)
    local bp = self.bp
    if not bp then return end
    bp.began, bp.hold_me, bp.vs_done = true, false, true
    if role == 1 then bp.held_script = false end
    self:event("vs", { a = bp.a, b = bp.b })
  end

  --- The pair battle of this game ended.
  ---@param r table the pair battle's result (lib/pair.lua)
  function Coop:_bpk_finished(r)
    local bp = self.bp
    if not (bp and bp.began) then return end
    local won = r.outcome == pair.OUTCOME.WON
    if bp.q[1] == self.seat then
      self:send({ t = "br", s = self.seat, won = won, echo = true })
      -- the challenged reserve may be away (its game dropped): the echo is lost to it, the delivery queue keeps the result
      if bp.q[3] and bp.q[3] == bp.ch and bp.ch ~= self.seat then
        self:send({ t = "gf", k = "br", s = self.seat, to = bp.ch, won = won or nil, ta = bp.a, tb = bp.b, b = self:_n() })
      end
    end
    self:event("br", { won = won })
    self.bp = nil
  end

  --- Every frame in a trio: the card's waiting seats, the order once the third is in and the cancels.
  function Coop:_bpk_tick()
    local bp = self.bp
    if not bp then return end
    -- a free seat waits on the card: it holds its own controls and tells the others it can join
    if self.seat ~= bp.ch and not bp.ready_sent and not bp.go and self:_free_for_pair(false, true) then
      bp.ready_sent, bp.hold_me = true, true
      self:send({ t = "bl", s = self.seat, ready = true, echo = true })
    end
    if bp.go and bp.vs_at and not bp.vs_done and self.frame >= bp.vs_at then
      bp.vs_done = true
      self:event("vs", { a = bp.a, b = bp.b })
    end
    if bp.go and bp.q[1] == self.seat and not bp.sent then
      bp.sent, bp.sent_at = true, self.frame
      self.ally = bp.q[2]
      self:_ask_pair({ a = bp.a, b = bp.b, lone = bp.lone, keep_b = bp.kb, split = bp.sp, tries = 0, pick = true, id = 0,
        role = bp.ch == self.seat and 1 or 0 })
    elseif bp.sent and not bp.began and not self.pb_request and not self.pair:busy() then
      self:_bpk_clear("the second fighter did not answer", false)
    end
  end

  --- A seat of the pick is gone (nil: this game lost the server).
  ---@param s integer?
  function Coop:_bpk_left(s)
    local bp = self.bp
    -- the reserve's drop does not stop the fighters; what they owe it waits in the relay's queue for its rejoin
    if s ~= nil and bp and bp.go and s == bp.q[3] and s ~= self.seat then
      if bp.lent == nil then self:_lend_set(false, nil) end
      return
    end
    local l = self.lend
    -- (only "out" names the fighters: once `rb` came nothing more is owed)
    if l and s ~= nil and l.state == "out" and s == l.f[1] then -- the master left before it sent `rb`: nothing comes back
      self:_lend_free("the first fighter left")
    end
    if self.bp or self.bp_mine then self:_bpk_drop("a player left") end
  end

  function Coop:_bpk_forget()
    self.bp, self.bp_mine = nil, nil
  end

  -- ---- the reserve's party --------------------------------------------------------------------------------------------

  Coop.LEND_GRACE = 1200   -- frames a reserve back in the room waits for `rb` once the first fighter is out of any battle
  Coop.WHITEOUT_FRAMES = 120 -- CB2_WhiteOut counts gMain.state to this before it warps (pret overworld.c)

  local function mon_of(party, slot) return party:sub((slot - 1) * pair.MON_BYTES + 1, slot * pair.MON_BYTES) end

  -- The reserve, on `bg`: its first two Pokémon that can fight go out, the first to the first fighter (slot 2 of the battle), the
  -- second to the second (slot 5). The party is not touched: the copies come back through `rb`.
  function Coop:_lend_out(bp)
    local m = self.env.mem
    local party = pair.party_bytes(m)
    local elig = pair.eligible(party, math.min(m.read8(A.gPlayerPartyCount), K.PARTY_SIZE))
    local k = math.random(1, 0x7FFFFFFF)
    local mons = {}
    for i = 1, 2 do
      local slot = elig[i]
      mons[i] = slot and mon_of(party, slot) or nil
      -- nm: the reserve's name (8 bytes, as gLinkPlayers keeps it), for the battle's texts once it comes in
      self:send({ t = "rm", s = k, to = bp.q[i], mon = slot and pair.hex(mons[i]) or nil,
        nm = pair.hex(m.readRange(m.read32(A.gSaveBlock2Ptr), 8)) })
    end
    if #elig == 0 then
      self.env.log("trainer pick: the reserve has no Pokemon that can fight, it lends none")
      return
    end
    self.pair:owe(self.lend and self.lend.evo) -- the evolutions of the last lend that did not get their turn
    self.lend = { k = k, f = { bp.q[1], bp.q[2] }, mons = mons, state = "out", frame = self.frame }
    self.lent_out = { k = k, mons = mons, items = {} } -- what went out: outlives the hold (a late `rb` is compared with it)
    self.env.log(string.format("trainer pick: the reserve lends %d Pokemon", math.min(#elig, 2)))
    self:event("rm", { n = math.min(#elig, 2) })
  end

  --- A fighter: the reserve's Pokémon for this battle (bytes), or false for none.
  ---@param lent string|false
  ---@param k? integer the lend key
  ---@param rn? string the reserve's name
  function Coop:_lend_set(lent, k, rn)
    local bp = self.bp
    if bp then bp.lent, bp.lk, bp.rn = lent, k or bp.lk, rn or bp.rn end
    local p = self.pair
    if p:busy() and p.o.pick and p.o.lend then
      if p.lent == nil then p.lent = lent end
      p.o.lk = p.o.lk or k
      p.o.rn = p.o.rn or rn
    end
  end

  --- The first fighter: no battle came of this lend, the reserve gets its Pokémon back as they are.
  ---@param rs integer the reserve's seat
  ---@param k integer the lend key
  function Coop:_lend_none(rs, k)
    self:send({ t = "gf", k = "rb", s = k, to = rs, x = true, b = self:_n() })
  end

  --- `rm` from the reserve to this fighter.
  ---@param msg table
  ---@param f integer the sender's seat
  function Coop:_lend_on_rm(msg, f)
    local bp, shut = self.bp, self.bp_shut
    if shut and not bp and f == shut.rs and int(msg.s) and self.frame - shut.frame < 600 then -- lent to a pick that closed meanwhile
      self.bp_shut = nil
      return self:_lend_none(f, int(msg.s))
    end
    if not (bp and bp.go and f == bp.q[3] and (bp.q[1] == self.seat or bp.q[2] == self.seat) and bp.lent == nil) then return end
    local k = int(msg.s)
    if not k then return end
    local h, lent = msg.mon, false
    if type(h) == "string" and #h == pair.MON_BYTES * 2 and not h:find("[^%x]") then
      local b = pair.unhex(h)
      if #pair.eligible(b, 1) == 1 then lent = b end
    end
    local nm = type(msg.nm) == "string" and #msg.nm == 16 and not msg.nm:find("[^%x]") and msg.nm or nil
    self:_lend_set(lent, k, nm)
    self.env.log(lent and "trainer pick: the reserve's Pokemon is in this fighter's party" or "trainer pick: no Pokemon from the reserve")
  end

  --- The master, as its pair battle goes: what goes back to the reserve once the merge built it, or the cancel if the battle ended
  --- without it (cancelled, or the reserve's Pokémon never arrived). Once per lend key.
  ---@param r table? the pair battle's result this frame
  function Coop:_lend_pump(r)
    local p = self.pair
    local o = p.o
    if not (o and o.pick and o.lend and o.id == 0 and o.lk and o.rs ~= nil) or o.lb_sent then return end
    local b = p.lend_back
    if b then
      o.lb_sent, p.lend_back = true, nil
      self:send({ t = "gf", k = "rb", s = o.lk, to = o.rs, mons = b.mons, share = b.share, lost = b.lost or nil, ml = b.ml,
        won = b.won or nil, b = self:_n() }) -- b: the joint save it comes after, as every delivery (a load before it drops it)
    elseif r then
      o.lb_sent = true
      self:send({ t = "gf", k = "rb", s = o.lk, to = o.rs, x = true, b = self:_n() })
    end
  end

  -- Whether this game's own Pokémon changed since it was lent: experience, species, held item or moves. `sent`: the bytes that went
  -- out (two may be alike), nil when this game has no record of the loan: then the one with more experience counts.
  local function trained(old, sent, back)
    if not sent then return pair.mon_exp(old) > pair.mon_exp(back) end
    local function sum_up(b)
      return string.format("%d %d %d %s", pair.mon_exp(b), mon.subs_species(mon.subs(b)), mon.item(b), table.concat(mon.moves(b), ","))
    end
    for i = 1, 2 do
      if sent[i] and pair.same_mon(old, sent[i]) and sum_up(sent[i]) == sum_up(old) then return false end
    end
    return true
  end

  --- The items the reserve spent in a battle that then counted for nothing go back into its bag, once; and out again if the
  --- battle turns out to count (its `rb` came after this game had given it up).
  ---@param give boolean
  function Coop:_lend_items(give)
    local lo = self.lent_out
    if not lo or #lo.items == 0 or (lo.given or false) == give then return end
    lo.given = give
    for _, i in ipairs(lo.items) do
      if give then self.save:return_item(i) else self.save:remove_item(i) end
    end
    self.env.log(string.format("trainer pick: %d item(s) of the reserve %s", #lo.items, give and "back in the bag" or "spent after all"))
  end

  --- `rb` (a delivery, so the relay keeps it until this game takes it): the reserve's Pokémon and its part. A late one (after
  --- the hold let go) is still taken: the copies are this game's own Pokémon, found by personality and trainer id.
  ---@param msg table
  function Coop:_lend_on_rb(msg)
    local k = int(msg.s)
    self.lend_seen = self.lend_seen or {}
    if not k or self.lend_seen[k] then return end
    self.lend_seen[k] = true
    local l = self.lend
    if l and l.k ~= k then l = nil end
    if l then self.lend = nil end
    local lo = self.lent_out and self.lent_out.k == k and self.lent_out or nil
    if lo then
      self:_lend_items(msg.x == true)
      self.lent_out = nil
    end
    if msg.x == true then
      if lo then self.rc_item = nil end -- a word about an item of that battle that is still to come spends nothing
      self.env.log("trainer pick: the battle ended without the reserve's Pokemon, nothing comes back")
      self:event("rb", { x = true })
      return
    end
    local m = self.env.mem
    local party = pair.party_bytes(m)
    local count = math.min(m.read8(A.gPlayerPartyCount), K.PARTY_SIZE)
    local evo, back, used = {}, 0, {}
    for _, h in ipairs(type(msg.mons) == "table" and msg.mons or {}) do
      if type(h) == "string" and #h == pair.MON_BYTES * 2 and not h:find("[^%x]") then
        local b = pair.unhex(h)
        for slot = 1, count do -- in the lend's order: two alike (the same personality and id) go back to their own slots
          local old = mon_of(party, slot)
          if not used[slot] and pair.same_mon(old, b) then
            used[slot] = true
            -- this game went on without the others meanwhile (its connection dropped) and its Pokémon gained something: it stays
            if trained(old, lo and lo.mons, b) then break end
            pair.write_party_at(m, A.gPlayerParty + (slot - 1) * pair.MON_BYTES, b)
            back = back + 1
            if msg.won == true and b:byte(pair.MON_LEVEL) > old:byte(pair.MON_LEVEL) then evo[#evo + 1] = { slot = slot, id = b } end
            break
          end
        end
      end
    end
    local share = math.max(0, int(msg.share) or 0)
    if msg.won == true and share > 0 then self.save:set_money(self.save:money() + share) end
    self.env.log(string.format("trainer pick: %d of the reserve's Pokemon back%s", back,
      msg.lost == true and ", the trio lost" or (", +" .. share)))
    self.challenge:faints(self:_rules()) -- before the heal below: the rules look only every 8 frames
    if self.lend then self.pair:owe(self.lend.evo) end -- a late one, over the evolutions of another
    if msg.lost == true then
      self.lend = { k = k, state = "white", ml = int(msg.ml) or 50, frame = self.frame }
    elseif #evo > 0 then
      self.lend = { k = k, state = "evolve", evo = self.pair:collect(evo), frame = self.frame }
    end
    self:event("rb", { back = back, share = share, lost = msg.lost == true })
  end

  --- The reserve's lend ends without `rb` (a cancel, the master gone): the hold lets go; a late `rb` is still taken.
  ---@param why string
  function Coop:_lend_free(why)
    if not self.lend then return end
    self.env.log("trainer pick: the reserve's lend ends: " .. why)
    self.lend = nil
    self:_lend_items(true)
  end

  --- Whether the reserve's lend holds this game's controls (Coop:_hold_controls). Out and back in the room: until `rb`. Not while a
  --- challenged reserve's own trainer script waits for the stand-in result: that script holds the controls, and letting go of
  --- ours would clear its lock under it (the script then runs on unlocked and the trainer approaches again).
  ---@return boolean
  function Coop:_lend_holds()
    local l, bp = self.lend, self.bp
    return l ~= nil and self.in_room and (l.state == "out" or l.state == "white") and not (bp and bp.held_script)
  end

  --- Every frame (Coop:on_frame): the reserve's lend, step by step.
  function Coop:_lend_tick()
    while self.gift_q[1] and self.gift_q[1].lent do self:_applied(table.remove(self.gift_q, 1)) end -- `rb` in its turn
    local l = self.lend
    if not l then return end
    local m = self.env.mem
    if l.state == "out" then
      -- back in the room and the first fighter out of any battle, with nothing from it for a while: the battle is over for it
      local p = self.peers and self.peers[l.f[1]]
      local idle = self.in_room and not self.bp and p and p.present and p.remote and not p.bb
      l.idle = idle and (l.idle or self.frame) or nil
      if l.idle and self.frame - l.idle > Coop.LEND_GRACE then self:_lend_free("no word from the first fighter") end
    elseif l.state == "white" then
      if self.save:overworld() and not self.bp and not self.pending and not self.pb_release and not self.pb_continue
        and self.box:idle() and m.read8(A.sGlobalScriptContextStatus) ~= 0 then
        local cb = N("CB2_WhiteOut")
        if not cb then -- a game without the routine in its data: healed where it stands (Coop:_lend_cmd), and it pays
          l.state = "heal"
          return
        end
        l.money0 = self.save:money()
        l.bld = m.read16(REG_BLDCNT)
        m.write16(REG_BLDCNT, 0xFF) -- every layer darkened while the routine counts
        m.write16(REG_BLDY, 0)
        m.write8(A.gMain + tune.GMAIN_STATE, 0)
        m.write32(A.gMain + 4, cb)
        self.holding = false -- CB2_WhiteOut lets the controls go itself (UnlockPlayerFieldControls)
        l.state, l.wf = "whiting", self.frame
        self.env.log("trainer pick: the trio lost, the reserve whites out")
      end
    elseif l.state == "whiting" then
      local n = self.frame - l.wf
      if n <= Coop.WHITEOUT_FRAMES then m.write16(REG_BLDY, math.min(16, n * 16 // 60)) end
      if n > Coop.WHITEOUT_FRAMES and self.save:overworld() then
        m.write16(REG_BLDY, 0)
        m.write16(REG_BLDCNT, l.bld or 0)
        self.save:set_money(pair.loss_money(l.money0, l.ml)) -- the native routine took half: the trio's rule instead
        self.lend = nil
        self:event("whiteout", {})
      end
    elseif l.state == "evolve" then
      -- a win: each lent Pokémon that levelled up evolves in the reserve's game, as Pair:_pump_evolve does in the fighters'
      local ow = self.save:overworld()
      if l.ev == "in" then
        if not ow then l.ev = "back" end
      elseif l.ev == "back" then
        if ow and m.read8(A.sLockFieldControls) == 0 then l.ev = nil end
      elseif l.ev == nil and #l.evo == 0 then
        self.lend = nil
      end
    end
  end

  --- The reserve's next mailbox command (Coop:_run_stub, which owns the mailbox): an evolution, or the heal of a game without the
  --- whiteout routine. nil when there is none now.
  ---@return table? cmd
  function Coop:_lend_cmd()
    local l = self.lend
    if not l then return nil end
    local m = self.env.mem
    if l.state == "heal" then
      l.state = "healing"
      return { cmd = mailbox.CMD.HEAL_PARTY, arg = 0, lend = "heal" }
    elseif l.state == "evolve" and l.ev == nil and #l.evo > 0 and not self.bp and not self.pb_continue and self:_free_for_pair()
      and m.read8(A.gPlayerAvatar + 2) == 0 and m.read8(A.gPlayerAvatar + 3) == 0 then
      local slot = pair.next_evo(m, l.evo) -- where that Pokémon is now: the reserve may have reordered its party
      if not slot then return nil end
      l.ev = "sent"
      return { cmd = mailbox.CMD.EVOLVE, arg = slot, lend = "evolve" }
    end
    return nil
  end

  --- That command ran (Coop:_run_stub's completion).
  ---@param p table the command that ran
  ---@param res any its result
  function Coop:_lend_cmd_done(p, res)
    local l = self.lend
    if not l then return end
    if p.lend == "heal" then
      self.save:set_money(pair.loss_money(self.save:money(), l.ml))
      self.lend = nil
    elseif p.lend == "evolve" then
      l.ev = res == 0 and "in" or nil -- 1: it does not evolve
    end
  end
end
