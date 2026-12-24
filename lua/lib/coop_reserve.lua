-- SPDX-License-Identifier: GPL-3.0-or-later

-- The reserve replaces a beaten fighter
--
-- The stub keeps the pool rule (patches/coop.c trio_pool) while XF_TRIO is on: Lua sets it in a trio pick battle with a reserve's
-- Pokemon lent, never in a wild battle. The master's HasNoMonsToSwitch claims the reserve's two for the first fighter beaten
-- (RESERVE_FOR); the master's Lua sends the claim to the slave (`rf`) before the cable carries the command that follows, and the
-- slave's Lua writes it into its own mailbox. From the claim on, the beaten fighter's game parks that battler on the stub's
-- reserve_ctrl (RC_B; the master's code parks its own at the claim) and asks the reserve for each choice:
--   bc {s, q, b, kind, mons, foes, ally, cant, bad}  the beaten fighter's game -> the reserve (addressed): one choice to make
--   bk {s, q, c}                                     the reserve -> that game: the choice ({a, m, tg, p}, lib/reserve.lua)
--   bk {s, go = true}                                the other fighter -> that game: "Go on without them"
--   bw {s, who, why}                                 that game -> both others (broadcast): "choosing", "slow" or "away"; who "" ends it
--   rf {s, b}                                        the master -> the slave (addressed): the claim, battler b
--   bi {s, q, i, ok}                                 that game -> the reserve: its item of choice q applied, or did not
-- After SLOW frames without an answer the fighters may go on without the reserve ("slow"): their choice, it can still answer.
-- No time limit: the battle waits, the parked battler is busy in `pk.x` so the stuck cut never fires. A reserve that drops
-- holds the battle (`bw` "away"); on its rejoin the pending `bc` goes again and its controls are held again. Only its `quit`, or
-- a fighter's "Go on without them" while it is away, hands its Pokemon to the beaten fighter to the end of the battle (unparked).
-- On the expansion-based builds the stub has no reserve_ctrl: the beaten fighter commands them.
--
-- State, the fighters' (self.rc, one pair battle):
--   sid      the pair session          rs   the reserve's seat     rf  RESERVE_FOR as this game knows it (battler + 1, 0 none)
--   b        the claimed battler       mine this game is the beaten fighter's (link id b >> 1)
--   gone     the reserve quit, or the fighters went on without it: the beaten fighter commands
--   q        the last request's number    req  { cmd, q, kind, msg, answered } the request under way
--   next     the follow-up of an action (its move or Pokemon), answered without asking again
--   cant     the last switch was refused (trapped): the next `bc` says so
-- The reserve's: self.rc_req (the newest `bc`, with `from`), held until it answers. Everyone's: self.rc_bw (the last `bw`).
local reserve = require("lib.reserve")
local pair = require("lib.pair")
local mon = require("lib.mon")
local guide = require("lib.guide")
local tune = require("lib.tune")
local stub = require("data.stub")
local A = require("data.symbols").addr

return function(Coop, D)
  local int = D.int

  Coop.RC_TYPES = { rf = true, bc = true, bk = true, bw = true, bi = true }
  local SLOW = 60 * 60 -- a minute of battle with one choice unanswered
  local CTRL_BUFFER_SIZE = 0x200 -- one controller buffer (pret: gBattleBufferA[MAX_BATTLERS_COUNT][0x200])
  -- Only the master runs the battle engine: the slave's gBattleMons stays empty in a link battle, so both games read the parties,
  -- which every controller's SETMONDATA keeps current (HP, PP), and gBattlerPartyIndexes, which both keep
  local function party_mon(m, base, i)
    if not (i and i >= 0 and i < 6) then return nil end
    local raw = m.readRange(base + i * pair.MON_BYTES, pair.MON_BYTES)
    if mon.has(raw) and not mon.egg(raw) then return raw end
  end
  local function moves_of(raw)
    local ids, pps, out = mon.moves(raw), mon.pp(raw), {}
    for k = 1, 4 do out[k] = { id = ids[k], pp = (pps >> 8 * (k - 1)) & 0xFF } end
    return out
  end
  local function index_of(m, x) return m.read16(A.gBattlerPartyIndexes + x * 2) end

  -- The stub answers for a battler only where it has reserve_ctrl: the vanilla engines and CFRU (gBattleBufferA in the data)
  local function can_command() return A.gBattleBufferA ~= nil end
  Coop.RC_CAN = can_command
  -- ... and uses a bag item only where the stub can run the native effect (PokemonUseItemEffects: vanilla and CFRU)
  local function can_items() return can_command() and A.PokemonUseItemEffects ~= nil end

  -- The trio pick battle with a reserve's Pokemon lent (lib/pair.lua Pair:trio3), never a wild one
  function Coop:_rc_on()
    local p = self.pair
    local o = p:busy() and p.o
    return o and o.pick and o.lend and not o.wild and not o.duel and p:trio3() or false
  end

  --- XFLAGS' 16 (XF_TRIO) and 32 (XF_RC: the reserve answers for a beaten fighter), for Coop:_tune and Coop:_challenge_tick.
  ---@return integer
  function Coop:_rc_x()
    if not self:_rc_on() then return 0 end
    local rc = self.rc
    return 16 | ((can_command() and not (rc and rc.gone)) and 32 or 0)
  end

  local function alive_at(m, i)
    local a = A.gPlayerParty + i * pair.MON_BYTES
    local b = m.readRange(a, pair.MON_BYTES)
    return mon.has(b) and not mon.egg(b) and mon.hp(b) > 0
  end

  local function present(self, s)
    local p = self.peers and self.peers[s]
    return p ~= nil and p.present == true
  end

  function Coop:_rc_bw(who, why)
    self:send({ t = "bw", s = self.rc and self.rc.sid, who = who, why = why })
    self.rc_bw = who ~= "" and { who = who, why = why } or nil
    self:event("bw", { who = who, why = why })
  end

  -- The claim of battler b, in both fighters' games: the slave's own RESERVE_FOR, the reserve's name in that battler's
  -- gLinkPlayers entry (the battle says "<reserve> sent out ..."; the trainer id stays), and the park in the beaten one's game
  function Coop:_rc_claim(b)
    local rc, o, box, m = self.rc, self.pair.o, self.box, self.env.mem
    rc.rf, rc.b = b + 1, b
    if o.id ~= 0 then box:set_u8("RESERVE_FOR", b + 1) end
    if type(o.rn) == "string" and #o.rn == 16 then
      local at = A.gLinkPlayers + (b >> 1) * pair.LINK_PLAYER_BYTES + 8
      local name = pair.unhex(o.rn)
      for i = 1, 8 do m.write8(at + i - 1, name:byte(i)) end
    end
    rc.mine = o.id == b >> 1
    if rc.mine then
      box:set_u8("RC_KIND", 0)
      box:set_u8("RC_B", (can_command() and not rc.gone) and b + 1 or 0)
    end
    self.env.log(string.format("trio battle: the reserve takes battler %d's place%s", b, rc.mine and " (this game)" or ""))
  end

  -- gMain.inBattle (bit 1 of one byte) on or off: an item's effect, in battle, also sends a GETMONDATA over the cable, which here
  -- would land behind the answer. The stub has no room to switch it itself.
  local function in_battle(self, on)
    local m, at = self.env.mem, A.gMain + tune.GMAIN_INBATTLE
    local v = m.read8(at)
    m.write8(at, on and (v | tune.INBATTLE_BIT) or (v & ~tune.INBATTLE_BIT))
  end

  -- The beaten fighter commands from now on (the reserve quit, or "Go on without them")
  function Coop:_rc_give_up(why)
    local rc = self.rc
    if not rc or rc.gone then return end
    rc.gone, rc.req, rc.next = true, nil, nil
    if rc.mine then
      self.box:set_u8("RC_B", 0)
      self.box:set_u8("RC_KIND", 0)
      if rc.used then -- an item was on its way: nothing reads its result any more, the battle flag goes back here
        rc.used = nil
        in_battle(self, true)
        self.box:set_u8("RC_RES", 0)
      end
    end
    self.env.log("trio battle: the beaten fighter commands the reserve's Pokemon: " .. why)
    if rc.rf ~= 0 and rc.mine then self:_rc_bw("", "") end
  end

  -- What the reserve sees to choose: its two (slots 2 and 5), the foes and the ally
  function Coop:_rc_request_msg(kind, cmd_at)
    local rc, m = self.rc, self.env.mem
    local b = rc.b
    local function battler(x)
      local raw = party_mon(m, x & 1 == 1 and A.gEnemyParty or A.gPlayerParty, index_of(m, x))
      local sp = raw and mon.species(raw) or 0
      return { b = x, species = sp, name = sp > 0 and guide.species_name(m, sp) or "", hp = raw and mon.hp(raw) or 0,
        max = raw and (string.unpack("<I2", raw, mon.HP + 3)) or 0 }
    end
    local on = index_of(m, b)
    local mons = {}
    for _, i in ipairs(reserve.RESERVE_SLOTS) do
      local raw = party_mon(m, A.gPlayerParty, i)
      if raw then
        local sp = mon.species(raw)
        local e = { slot = i, species = sp, name = guide.species_name(m, sp) or "", hp = mon.hp(raw),
          max = (string.unpack("<I2", raw, mon.HP + 3)), lvl = raw:byte(mon.LEVEL + 1), moves = {}, field = i == on }
        for _, mv in ipairs(moves_of(raw)) do if mv.id ~= 0 then e.moves[#e.moves + 1] = mv end end
        mons[#mons + 1] = e
      end
    end
    return { t = "bc", s = rc.sid, q = rc.q, b = b, kind = kind, to = rc.rs, mons = mons, foes = { battler(1), battler(3) },
      ally = battler(b ~ 2), cant = rc.cant or nil, items = can_items() or nil, bad = rc.refused or nil }
  end

  -- The context a choice is checked against (lib/reserve.lua M.check)
  function Coop:_rc_ctx(cmd_at)
    local rc, m = self.rc, self.env.mem
    local b = rc.b
    local raw = party_mon(m, A.gPlayerParty, index_of(m, b))
    local moves = raw and moves_of(raw) or {}
    local field = { [index_of(m, b)] = true, [index_of(m, b ~ 2)] = true }
    local foes = {}
    for _, x in ipairs({ 1, 3 }) do
      local f = party_mon(m, A.gEnemyParty, index_of(m, x))
      foes[x] = f and mon.hp(f) > 0 or nil
    end
    return { moves = moves, field = field, foes = foes, pool = reserve.pool(true, rc.rf, b),
      alive = function(i) return i ~= nil and i >= 0 and i < 6 and alive_at(m, i) end,
      cant = cmd_at and reserve.CANT_SWITCH[m.read8(cmd_at + 1) & 0xF] or rc.cant, items = can_items() }
  end

  -- The answer goes into the mailbox; reserve_ctrl replies with it as the native handler would
  local function answer(self, req, v)
    if req.kind == "item" then
      self.rc.used = v & ((1 << reserve.SLOT_SHIFT) - 1) -- spent once the code says it applied
      in_battle(self, false) -- the effect runs out of "in battle" (patches/coop.c reserve_ctrl); back on when it has run
    end
    self.box:set_u16("RC_V", v)
    self.box:set_u8("RC_KIND", req.cmd)
    req.answered = true
  end

  --- Every frame, before the pair's pump (Coop:on_frame): the claim and the requests.
  function Coop:_rc_tick()
    local rc = self.rc
    if not (self.trio and self:_rc_on()) then
      if rc then self:_rc_end() end
      return
    end
    local o, box, m = self.pair.o, self.box, self.env.mem
    if not rc or rc.sid ~= o.sid then
      if rc then self:_rc_end() end
      rc = { sid = o.sid, rs = o.rs, rf = 0, q = 0 }
      self.rc = rc
      box:set_u8("RESERVE_FOR", 0); box:set_u8("RC_B", 0); box:set_u8("RC_KIND", 0); box:set_u8("RC_RES", 0) -- nothing left of an earlier battle
    end
    if self.pair.state ~= "battle" then return end
    if o.id == 0 and rc.rf == 0 then
      local rf = box:u8("RESERVE_FOR")
      if rf == 1 or rf == 3 then
        self:send({ t = "rf", s = o.sid, b = rf - 1 }) -- before this frame's cable: the slave knows before the command comes
        self:_rc_claim(rf - 1)
      end
    end
    if not (rc.mine and not rc.gone and can_command()) then self.pair.rc_park = nil; return end
    local b = rc.b
    if box:u8("RC_B") ~= b + 1 then box:set_u8("RC_B", b + 1) end -- the master's code may not have (XF_RC lagged a frame)
    local at = A.gBattleBufferA + b * CTRL_BUFFER_SIZE
    local cmd = m.read8(at)
    local f = m.read32(A.gBattlerControllerFuncs + b * 4) & ~1
    local parked = f >= stub.base and f < stub.base + stub.size
    local res = box:u8("RC_RES") -- the code's verdict on the item (1 applied, 2 refused): the reserve spends it only if applied
    if res ~= 0 then
      box:set_u8("RC_RES", 0)
      in_battle(self, true)
      if rc.used then
        -- the relay keeps nothing for a seat that is away: told again at every return (Coop:_rc_joined) until the next item
        self.rc_owed = { t = "bi", s = rc.sid, to = rc.rs, q = rc.used_q, i = rc.used, ok = res == 1 }
        self:send(self.rc_owed)
        if res ~= 1 then rc.refused = true end
        rc.used = nil
      end
    end
    local req = rc.req
    if req then
      if req.answered then
        if box:u8("RC_KIND") == 0 then rc.req = nil end -- replied (reserve_ctrl cleared it)
      elseif cmd ~= req.cmd then -- gone without an answer (the battle moved on)
        rc.req = nil
        box:set_u8("RC_KIND", 0)
        self:_rc_bw("", "")
      elseif req.at and self.frame - req.at >= SLOW and present(self, rc.rs) then
        req.at = nil
        self:_rc_bw(rc.rs, "slow")
      end
      self.pair.rc_park = rc.req and (1 << b) or nil
      return
    end
    self.pair.rc_park = nil
    local kind = reserve.KIND[cmd]
    if not (kind and parked and box:u8("RC_KIND") == 0) then return end
    rc.q = rc.q + 1
    req = { cmd = cmd, q = rc.q, kind = kind }
    rc.req = req
    self.pair.rc_park = 1 << b
    if kind == "action" then rc.next = nil end
    if kind == "mon" and reserve.CANT_SWITCH[m.read8(at + 1) & 0xF] then
      -- the switch is refused (trapped): back, as the native screen's cancel; the action is asked again, saying so
      rc.next, rc.cant = nil, true
      return answer(self, req, reserve.NO_MON)
    end
    local nx = rc.next
    if nx and nx.kind == kind then -- the action's follow-up came with it
      rc.next = nil
      return answer(self, req, nx.v)
    end
    req.msg = self:_rc_request_msg(kind, at)
    rc.cant, rc.refused = nil, nil
    self:_rc_ask()
  end

  -- The pending request to the reserve (again on its rejoin), and who the battle waits for
  function Coop:_rc_ask()
    local rc = self.rc
    local req = rc and rc.req
    if not (req and req.msg and not req.answered) then return end
    req.at = self.frame
    if present(self, rc.rs) then
      self:send(req.msg)
      self:_rc_bw(rc.rs, "choosing")
    else
      self:_rc_bw(rc.rs, "away")
    end
  end

  -- The battle is over (or this is no longer a trio battle): the mailbox clean, the others told
  function Coop:_rc_end()
    local rc = self.rc
    self.rc = nil
    self.pair.rc_park = nil
    self.box:set_u8("RESERVE_FOR", 0); self.box:set_u8("RC_B", 0); self.box:set_u8("RC_KIND", 0); self.box:set_u8("RC_RES", 0)
    if rc and rc.mine and rc.rf ~= 0 and not rc.gone then self:_rc_bw("", "") end
    if rc then self.rc_bw = nil end
  end

  -- A choice the reserve sent (bk), in the beaten fighter's game
  function Coop:_rc_on_bk(msg, f)
    local rc = self.rc
    if not (rc and rc.sid == msg.s and rc.mine) then return end
    if msg.go == true then -- "Go on without them" on the other fighter's portal
      if f == self.sid_seat[rc.sid] then self:reserve_go_on(rc.rs) end
      return
    end
    local req = rc.req
    if rc.gone or f ~= rc.rs or not req or req.answered or int(msg.q) ~= req.q then return end
    local v, nx = reserve.check(req.kind, msg.c, self:_rc_ctx(nil))
    if v == nil then
      self.env.log("trio battle: the reserve's choice is refused: " .. tostring(nx))
      req.msg.bad = true
      return self:_rc_ask()
    end
    if type(msg.c) == "table" and msg.c.i ~= nil then
      rc.used_q, self.rc_owed = req.q, nil -- "bi" names the choice it answers: a copy told again spends no later one
    end
    rc.next = nx
    answer(self, req, v)
    self:_rc_bw("", "")
  end

  --- The trio's handling of rf, bc, bk and bw from seat `f` (Coop:_trio_handle). True: nothing else is done with it.
  ---@param t string the message type
  ---@param msg table
  ---@param f integer the sender's seat
  ---@return boolean? handled
  function Coop:_rc_msg(t, msg, f)
    if t == "rf" then
      local rc, b = self.rc, int(msg.b)
      if rc and rc.sid == msg.s and rc.rf == 0 and (b == 0 or b == 2) and self.pair.o.id ~= 0 then self:_rc_claim(b) end
    elseif t == "bk" then
      self:_rc_on_bk(msg, f)
    elseif t == "bi" then
      -- the fighter's game ran the item I chose: one leaves my bag only if it applied (once per item I sent)
      local sent = self.rc_item
      local i = int(msg.i)
      if not (sent and sent.from == f and sent.i == i and sent.s == msg.s and (msg.q == nil or sent.q == int(msg.q))) then return true end -- no q: an older build
      self.rc_item = nil
      if reserve.ITEMS[i] and msg.ok == true and self.save:remove_item(i) and self.lent_out then
        table.insert(self.lent_out.items, i) -- back in the bag if the battle is cancelled (Coop:_lend_items)
      end
      self:event("bi", { i = i, ok = msg.ok == true })
    elseif t == "bc" then
      if self.pair:busy() then return true end -- a fighter is never the reserve of a battle
      local r, q = self.rc_req, int(msg.q)
      if not q or (r and r.from == f and r.s == msg.s and r.q >= q) then return true end -- only the newest
      msg.from = f
      self.rc_req = msg
      self:event("bc", { from = f, q = q, kind = msg.kind, b = msg.b, mons = msg.mons, foes = msg.foes, ally = msg.ally,
        cant = msg.cant, bad = msg.bad, can_items = msg.items == true })
    elseif t == "bw" then
      local who = msg.who
      self.rc_bw = who ~= "" and who ~= nil and { who = who, why = msg.why } or nil
      if not self.rc_bw and self.rc_req and self.rc_req.from == f then self.rc_req = nil end
      self:event("bw", { who = who or "", why = msg.why or "" })
    end
    return true
  end

  -- ---- the API (lua/coop_main.lua) --------------------------------------------------------------------------------------------

  --- The reserve's command card answers: { a = "move", m, tg } / { a = "switch", p } for an action, { m, tg } for a move,
  --- { p } for a Pokemon (party slots 2 and 5). The beaten fighter's game checks it (lib/reserve.lua M.check).
  ---@param c table the answer
  ---@return boolean ok false when there is no request or the answer is not valid
  function Coop:reserve_choose(c)
    local r = self.rc_req
    if not (r and type(c) == "table") then return false end
    if c.i ~= nil then -- an item: the reserve's own bag has to hold it (the answer's item is spent once it is confirmed, "bi")
      local i = math.tointeger(c.i)
      if not (i and reserve.ITEMS[i] and (self.save:item_count(i) or 0) > 0) then return false end
      self.rc_item = { i = i, from = r.from, s = r.s, q = r.q }
    end
    self:send({ t = "bk", s = r.s, q = r.q, to = r.from, c = c })
    self.rc_req = nil
    return true
  end

  --- "Go on without them": a fighter's portal, for the reserve `seat` that holds the battle: dropped, or a minute without an answer.
  ---@param seat integer
  ---@return boolean ok
  function Coop:reserve_go_on(seat)
    local rc = self.rc
    if not (rc and rc.rs == int(seat) and not rc.gone) then return false end
    if present(self, rc.rs) and not (self.rc_bw and self.rc_bw.why == "slow") then return false end
    if rc.mine then
      self:_rc_give_up("the fighters go on without the reserve")
    else
      self:send({ t = "bk", s = rc.sid, go = true })
    end
    return true
  end

  --- The status line's `rc` (the reserve's command card): the request it has to answer, nil when none.
  ---@return table?
  function Coop:reserve_view()
    local r = self.rc_req
    if not r then return nil end
    local items
    if r.items then -- the reserve's own bag: what it may use, how many of each
      items = {}
      for _, id in ipairs(reserve.ITEM_LIST) do
        local n = self.save:item_count(id) or 0
        if n > 0 then items[#items + 1] = { i = id, n = n } end
      end
    end
    return { from = r.from, q = r.q, kind = r.kind, b = r.b, mons = r.mons, foes = r.foes, ally = r.ally, cant = r.cant,
      bad = r.bad, can_items = r.items == true, items = items }
  end

  --- The reserve's controls are held while a choice waits for it (also after a reload: its lend is gone then, Coop:_lend_holds).
  ---@return boolean
  function Coop:_rc_holds() return self.rc_req ~= nil and self.in_room == true end

  --- Seat `s` left the room (Coop:_trio_left); `quit` is true when it left for good.
  ---@param s integer
  ---@param quit? boolean
  function Coop:_rc_left(s, quit)
    local r = self.rc_req
    if r and r.from == s then self.rc_req = nil end -- the beaten fighter's game is gone: nothing to answer
    if self.rc_bw and self.rc_bw.who == s and quit then self.rc_bw = nil end
    local rc = self.rc
    if not (rc and rc.rs == s) then return end
    if quit then
      self:_rc_give_up("the reserve left the room")
    elseif rc.mine and rc.req and not rc.req.answered and not rc.gone then
      self:_rc_bw(s, "away")
    end
  end

  --- Seat `s` is back (Coop:_trio_peer_joined): the word on its last item and the pending choice go to it again.
  ---@param s integer
  function Coop:_rc_joined(s)
    local rc = self.rc
    if self.rc_owed and self.rc_owed.to == s then self:send(self.rc_owed) end
    if rc and rc.rs == s and rc.mine and not rc.gone then self:_rc_ask() end
  end
end
