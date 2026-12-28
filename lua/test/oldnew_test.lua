-- SPDX-License-Identifier: GPL-3.0-or-later

-- A player on a published version (0.1.0-alpha.1; 0.1.0-alpha.2 from oldnew2_test.lua) and a player on this tree, together: two whole clients over the fake
-- room relay, the host's version running the relay (as on a local network). Every case also runs old with old, which is the
-- measure: a mixed pair must not lose or double anything, and must not stay busy where two old clients do not.
local OLD, REV = require("test.oldnew_src").load(... or "alpha1")
if not OLD then
  local why = REV
  return { old_version_available = function() return "skip: the old version is not available: " .. why end }
end

local function version(req, name)
  local syms = req("data.symbols")
  return { name = name, req = req, F = req("test.fake"), Coop = req("lib.coop"), mailbox = req("lib.mailbox"),
    trade = req("lib.trade"), pair = req("lib.pair"), wire = req("lib.coop.wire"), A = syms.addr, K = syms.const }
end
local old, new = version(OLD, "old"), version(require, "new")

local T = {}
local PAIRINGS = { { old, old }, { old, new }, { new, old } } -- host, guest; the first is the measure
local function label(h, g) return h.name .. " host, " .. g.name .. " guest" end

local function mon(v, pid, species)
  local subs = { G = string.pack("<I2I2I4I4", species, 0, 100, 0), A = string.rep("\0", 12), E = string.rep("\0", 12),
    M = string.rep("\0", 12) }
  local base = string.rep("\0", 8) .. "NICK" .. string.rep("\255", 7) .. "\2" .. "OTNAME\255" .. string.rep("\0", 5)
    .. string.rep("\0", 48) .. string.rep("\0", 6) .. string.pack("<I2", 20) .. string.rep("\0", 12)
  return v.pair.mon_pack(base, pid, 0x00010002, subs)
end

-- The six Pokemon of the two players, by the personality value that names each one
local PIDS = { { 0x11, 0x12, 0x13 }, { 0x21, 0x22, 0x23 } }
local SPECIES = { { 277, 280, 283 }, { 252, 255, 261 } }

local function give_party(c, seat)
  local v, m = c.v, c.env.mem
  for i = 1, 3 do
    local p = mon(v, PIDS[seat][i], SPECIES[seat][i])
    for k = 1, 100 do m.write8(v.A.gPlayerParty + (i - 1) * 100 + k - 1, p:byte(k)) end
  end
  m.write8(v.A.gPlayerPartyCount, 3)
end

local function pids(c)
  local out, m = {}, c.env.mem
  for i = 0, m.read8(c.v.A.gPlayerPartyCount) - 1 do out[#out + 1] = string.format("%02x", m.read32(c.v.A.gPlayerParty + i * 100)) end
  return table.concat(out, ",")
end

-- Host and guest side by side in one room. o.saved = their last joint save (0: never saved together).
local function world(hv, gv, o)
  o = o or {}
  local relay = hv.F.relay()
  local w = { relay = relay, sent = {} }
  local handle = relay.handle
  relay.handle = function(sock, msg)
    local from = w.a and sock == w.a.coop.sock and w.a or w.b
    w.sent[#w.sent + 1] = { t = msg.t, from = from }
    if o.drop and o.drop(msg, from) then return end
    return handle(sock, msg)
  end
  local function client(v, seat)
    local env = v.F.rom_env()
    v.F.game_boot(env, 0, 9, 9 + seat, 10, 1, seat - 1)
    env.mem.write8(v.A.sGlobalScriptContextStatus, 2)
    env.socket, env.tr_auto = relay.socket, true
    local c = { v = v, env = env, seat = seat, answers = {}, saves = 0 }
    c.coop = v.Coop.new(env)
    give_party(c, seat)
    if o.saved then v.F.set_var(env, v.Coop.SAVE_VAR, o.saved) end
    return c
  end
  w.a, w.b = client(hv, 1), client(gv, 2)
  function w.frames(n)
    for _ = 1, n do
      relay.pump(w.a.coop.sock or { poll = function() end }, w.b.coop.sock or { poll = function() end })
      for _, c in ipairs({ w.a, w.b }) do
        c.coop:on_frame()
        c.v.F.stub_frame(c.env)
        if c.ui then c.ui(c) end
      end
    end
  end
  assert(w.a.coop:host("127.0.0.1"))
  w.frames(1)
  assert(w.b.coop:join(w.a.coop.room, "127.0.0.1"))
  w.frames(30)
  return w
end

-- ---- connecting ------------------------------------------------------------------------------------------------

function T.connects_and_each_learns_the_other_version()
  for _, p in ipairs(PAIRINGS) do
    local w = world(p[1], p[2])
    local who = label(p[1], p[2])
    for _, c in ipairs({ w.a, w.b }) do
      assert(c.coop.in_room and c.coop.partner_present, who .. ": not together")
      assert(c.coop.peer_hi, who .. ": no hello from the partner")
      local want = p[1] ~= p[2] and "build" or nil
      assert(c.coop.peer_bbad == want, who .. ": " .. c.v.name .. " says " .. tostring(c.coop.peer_bbad) .. " about the partner")
      assert(c.coop:_synced(), who .. ": " .. c.v.name .. " not in step")
    end
  end
end

-- ---- deliveries ------------------------------------------------------------------------------------------------

local function gifts_of(c)
  local out = {}
  for _, g in ipairs(c.env.gifts or {}) do out[#out + 1] = g.kind .. ":" .. g.id end
  return table.concat(out, ",")
end

local function deliveries(w, who)
  local function note(c, ...) c.v.F.gift_note(c.env, ...) end
  local G, GB = w.a.v.mailbox.GIFT, w.b.v.mailbox.GIFT
  note(w.a, G.ADD, w.a.v.K.ITEM_HM01, 0, 1, 3)    -- an HM: for both
  note(w.a, G.ADD, 13, 0, 1, 1)                   -- a Potion: only the host's
  note(w.a, G.MON, 374, 0, 5, 0)                  -- a Pokemon: for both
  w.frames(120)
  note(w.b, GB.ADD, w.b.v.K.ITEM_TM39, 0, 1, 3)   -- a Gym TM won by the guest: for both
  note(w.b, GB.EGG, 360, 0, 0, 0)
  w.frames(200)
  local hm, tm = w.a.v.K.ITEM_HM01, w.b.v.K.ITEM_TM39
  assert(gifts_of(w.b) == G.ADD .. ":" .. hm .. "," .. G.MON .. ":374", who .. ": the guest got " .. gifts_of(w.b))
  assert(gifts_of(w.a) == GB.ADD .. ":" .. tm .. "," .. GB.EGG .. ":360", who .. ": the host got " .. gifts_of(w.a))
end

function T.deliveries_arrive_exactly_once()
  for _, p in ipairs(PAIRINGS) do deliveries(world(p[1], p[2]), label(p[1], p[2])) end
end

-- ---- trades ----------------------------------------------------------------------------------------------------

-- The stub's side of a trade (patches/coop.c tr_step), one step per frame, with this client's own addresses
local function trade_ui(c)
  local v, m = c.v, c.env.mem
  local B, O, TR = v.mailbox.ADDR, v.mailbox.OFF, v.mailbox.TR
  local ui = m.read8(B + O.TR_UI)
  if m.read8(B + O.TR_ACTIVE) == 0 then return end
  m.write8(v.A.sGlobalScriptContextStatus, 1) -- our script runs
  if ui == 0 then return end
  m.write8(B + O.TR_UI, 0)
  if ui == TR.END then
    m.write8(B + O.TR_ACTIVE, 0); m.write8(v.A.sLockFieldControls, 0); m.write8(v.A.sGlobalScriptContextStatus, 2)
    c.ended = true
    return
  end
  local q, ans = c.answers[ui], 0
  if q and #q > 0 then ans = table.remove(q, 1) end
  local list = {}
  for i = 0, m.read8(v.A.gPlayerPartyCount) - 1 do list[#list + 1] = m.readRange(v.A.gPlayerParty + i * 100, 100) end
  local function put()
    for i = 0, 5 do
      local p = list[i + 1] or string.rep("\0", 100)
      for k = 1, 100 do m.write8(v.A.gPlayerParty + i * 100 + k - 1, p:byte(k)) end
    end
    m.write8(v.A.gPlayerPartyCount, #list)
  end
  if ui == TR.CHECK then
    ans = 7 -- room for it
  elseif ui == TR.STORE then
    list[#list + 1] = m.readRange(B + O.WILD_A, 100); put()
    m.write8(B + O.TR_ARG, TR.IN_PARTY); m.write8(B + O.TR_POS, #list - 1)
  elseif ui == TR.TAKE then
    table.remove(list, m.read8(B + O.TR_POS) + 1); put()
  elseif ui == TR.SCENE then
    list[m.read8(B + O.TR_ARG) + 1] = m.readRange(B + O.WILD_A, 100); put()
  elseif ui == TR.SAVE then
    c.saves, ans = c.saves + 1, 1
  elseif ui == TR.ADD_ITEM or ui == TR.REMOVE_ITEM then
    ans = 1
  end
  m.write16(B + O.TR_ANS, ans)
  m.write8(B + O.TR_SEQ, (m.read8(B + O.TR_SEQ) + 1) & 0xFF)
end

-- The longest wait that ends by itself (a lost tc) is over before this; a lost tq or ta waits for the player for ever
local SETTLE = 1500
local QUIET = 150 -- frames with no trade on either side after which its outcome is settled

-- One trade asked for by `from` ("a" host, "b" guest). Returns what each game holds afterwards.
local function trade(hv, gv, from, saved, drop_type)
  local dropped = false
  local w = world(hv, gv, { saved = saved, drop = function(msg)
    if msg.t ~= drop_type or dropped then return false end
    dropped = true
    return true
  end })
  local x, y = w[from], w[from == "a" and "b" or "a"]
  local TX, TY = x.v.mailbox.TR, y.v.mailbox.TR
  x.answers = { [TX.MENU] = { 0 }, [TX.PARTY_MENU] = { 0 }, [TX.ASK] = { 1 } }
  y.answers = { [TY.ASK] = { 1 }, [TY.PARTY_MENU] = { 0 } }
  x.ui, y.ui = trade_ui, trade_ui
  x.env.tr_auto, y.env.tr_auto = false, false -- this file answers the script's steps itself
  local first = #w.sent + 1
  local B, O = x.v.mailbox.ADDR, x.v.mailbox.OFF
  x.env.mem.write8(B + O.TR_ACTIVE, 1)
  x.env.mem.write8(x.v.A.sLockFieldControls, 1)
  x.env.mem.write8(x.v.A.sGlobalScriptContextStatus, 1)
  x.env.mem.write8(B + O.TR_TALK, 1)
  -- to the end of the trade and its joint save; a trade that waits for the player runs out the whole time
  local quiet = 0
  for _ = 1, SETTLE do
    w.frames(1)
    local idle = not w.a.coop.trade:busy() and not w.b.coop.trade:busy()
    quiet = idle and quiet + 1 or 0
    if quiet >= QUIET then break end
  end
  local types = {}
  for i = first, #w.sent do if x.v.trade.TYPES[w.sent[i].t] then types[w.sent[i].t] = true end end
  local r = { types = types, count = {}, dropped = dropped }
  for _, c in ipairs({ w.a, w.b }) do
    r[c.seat] = { party = pids(c), busy = c.coop.trade:busy() and true or false, result = c.coop.trade.last and c.coop.trade.last.result,
      saves = c.saves, lock = c.env.mem.read8(c.v.A.sLockFieldControls), reload = c.coop.must_reload and true or false,
      number = c.v.F.var(c.env, c.v.Coop.SAVE_VAR) }
    for id in pids(c):gmatch("%x+") do r.count[id] = (r.count[id] or 0) + 1 end
  end
  return r
end

local function show(r)
  local out = {}
  for i, s in ipairs({ r[1], r[2] }) do
    out[#out + 1] = string.format("%s party %s busy %s lock %d result %s saves %d number %d reload %s", i == 1 and "host" or "guest",
      s.party, tostring(s.busy), s.lock, tostring(s.result), s.saves, s.number, tostring(s.reload))
  end
  return table.concat(out, "; ")
end

-- What must hold against the same trade between two old clients
local function no_worse(r, base, who)
  local at = who .. "\n  mixed:   " .. show(r) .. "\n  old-old: " .. show(base)
  for _, seat in ipairs(PIDS) do
    for _, pid in ipairs(seat) do
      local id = string.format("%02x", pid)
      local n, was = r.count[id] or 0, base.count[id] or 0
      assert(n == was or n == 1, at .. "\n  Pokemon " .. id .. " is there " .. n .. " times")
    end
  end
  for i = 1, 2 do
    assert(base[i].busy or not r[i].busy, at .. "\n  stays in the trade")
    assert(base[i].lock == 1 or r[i].lock == 0, at .. "\n  controls stay locked")
    assert(base[i].reload or not r[i].reload, at .. "\n  is sent back to the joint save")
  end
  assert(base[1].number ~= base[2].number or r[1].number == r[2].number, at .. "\n  the joint save numbers differ")
end

local function trade_or_refusal(saved)
  local most = saved == 0 and 2 or 1 -- since 0.1.0-alpha.2 two who never saved together may do it before the trade as well
  for _, from in ipairs({ "a", "b" }) do
    for _, p in ipairs(PAIRINGS) do
      local r = trade(p[1], p[2], from, saved)
      local who = label(p[1], p[2]) .. ", asked by " .. (from == "a" and "the host" or "the guest")
      if p[1] ~= p[2] then -- two versions do not trade (Coop:_trade_build): nothing moves, nothing is saved, both are free
        assert(r[1].party == "11,12,13" and r[2].party == "21,22,23", who .. ": " .. show(r))
        for i = 1, 2 do
          assert(r[i].result ~= "done" and not r[i].busy and r[i].lock == 0, who .. ": " .. show(r))
          assert(r[i].saves == 0 and r[i].number == saved and not r[i].reload, who .. ": " .. show(r))
        end
      else
        assert(r[1].party == "21,12,13" and r[2].party == "11,22,23", who .. ": " .. show(r))
        for i = 1, 2 do
          assert(r[i].result == "done" and not r[i].busy and r[i].lock == 0, who .. ": " .. show(r))
          assert(r[i].saves >= 1 and r[i].saves <= most and r[i].saves == r[1].saves, who .. ": wrong joint saves: " .. show(r))
          assert(r[i].number == r[1].number and r[i].number > saved, who .. ": no joint save: " .. show(r))
        end
      end
    end
  end
end

function T.first_trade_without_a_joint_save() trade_or_refusal(0) end
function T.trade_after_a_joint_save() trade_or_refusal(3) end

-- Only the host asks, which still covers both versions since each pairing swaps them. Every trade here has a joint save: the
-- same matrix on the first trade behaved the same and cost as much again.
local function lossy_trades(saved)
  local failures, runs = {}, 0
  local types = {}
  for t in pairs(trade(old, old, "a", saved).types) do types[#types + 1] = t end
  table.sort(types)
  assert(#types >= 4, "the trade's messages were not seen: " .. table.concat(types, ","))
  for _, t in ipairs(types) do
    local base = trade(old, old, "a", saved, t)
    assert(base.dropped, t .. " was not sent")
    for i = 2, #PAIRINGS do
      local p = PAIRINGS[i]
      local r = trade(p[1], p[2], "a", saved, t)
      runs = runs + 1
      local who = label(p[1], p[2]) .. ", asked by the host, " .. t .. " lost"
      local ok, err = pcall(no_worse, r, base, who)
      if not ok then failures[#failures + 1] = tostring(err) end
    end
  end
  assert(#failures == 0, #failures .. " of " .. runs .. " lossy trades are worse than old with old:\n" .. table.concat(failures, "\n"))
end

function T.trade_with_each_message_lost_once() lossy_trades(3) end

-- ---- the joint save --------------------------------------------------------------------------------------------

function T.joint_save_asked_by_either()
  for _, p in ipairs(PAIRINGS) do
    for _, from in ipairs({ "a", "b" }) do
      local w = world(p[1], p[2], { saved = 3 })
      local c = w[from]
      local M = c.v.mailbox
      c.env.mem.write8(M.ADDR + M.OFF.SV_STATE, M.SV.ASK)
      w.frames(300)
      local who = label(p[1], p[2]) .. ", asked by " .. (from == "a" and "the host" or "the guest")
      for _, s in ipairs({ w.a, w.b }) do
        assert((s.env.saves or 0) == 1, who .. ": " .. s.v.name .. " saved " .. tostring(s.env.saves) .. " times")
        assert(s.v.F.var(s.env, s.v.Coop.SAVE_VAR) == 4, who .. ": " .. s.v.name .. " number " .. s.v.F.var(s.env, s.v.Coop.SAVE_VAR))
        assert(not s.coop.must_reload, who .. ": sent back")
      end
    end
  end
end

-- ---- pair battle -----------------------------------------------------------------------------------------------

-- From the request to both games free again. The battle itself is the game's: here only that the screen leaves the overworld
-- and comes back won, and that the virtual link cable carries both ways in between.
local function battle(hv, gv, from)
  local w = world(hv, gv, { saved = 3 })
  local who = label(hv, gv) .. ", asked by " .. (from == "a" and "the host" or "the guest")
  local function both(state) return w.a.coop.pair.state == state and w.b.coop.pair.state == state end
  local function until_(cond, what)
    for _ = 1, 900 do
      if cond() then return end
      w.frames(1)
    end
    error(who .. ": " .. what .. " (host " .. tostring(w.a.coop.pair.state) .. ", guest " .. tostring(w.b.coop.pair.state) .. ")")
  end
  assert(w[from].coop:pair_battle(1, 2), who .. ": refused")
  until_(function() return both("starting") end, "the battle does not start")
  for _, c in ipairs({ w.a, w.b }) do c.env.mem.write32(c.v.A.gMain + 4, 0) end
  until_(function() return both("battle") end, "not in battle")
  -- the game's multi battle keeps the guest's party in slots 3-5
  local g = w.b.env.mem
  local own = g.readRange(w.b.v.A.gPlayerParty, 300)
  for i = 1, 300 do g.write8(w.b.v.A.gPlayerParty + 299 + i, own:byte(i)); g.write8(w.b.v.A.gPlayerParty + i - 1, 0) end
  for _, c in ipairs({ { w.a, w.b }, { w.b, w.a } }) do
    local x, y = c[1], c[2]
    local Mx, My = x.v.mailbox, y.v.mailbox
    local cmd = string.rep(string.char(x.seat), Mx.VL_CMD_BYTES)
    local head = x.env.mem.read8(Mx.ADDR + Mx.OFF.VL_OUT_HEAD)
    local at = Mx.ADDR + Mx.OFF.VL_OUT + (head % Mx.VL_RING) * Mx.VL_CMD_BYTES
    for i = 1, #cmd do x.env.mem.write8(at + i - 1, cmd:byte(i)) end
    x.env.mem.write8(Mx.ADDR + Mx.OFF.VL_OUT_HEAD, (head + 1) & 0xFF)
    w.frames(5)
    local got = y.env.mem.readRange(My.ADDR + My.OFF.VL_IN, My.VL_CMD_BYTES)
    assert(got == cmd, who .. ": the cable from " .. x.v.name .. " to " .. y.v.name .. " lost a command")
  end
  for _, c in ipairs({ w.a, w.b }) do
    c.env.mem.write8(c.v.A.gBattleOutcome, c.v.pair.OUTCOME.WON)
    c.env.mem.write32(c.v.A.gMain + 4, c.v.A.CB2_Overworld | 1)
  end
  -- the battle's script ends and frees the player (the stub's part)
  for _, c in ipairs({ w.a, w.b }) do c.env.mem.write8(c.v.A.sLockFieldControls, 0) end
  until_(function() return not w.a.coop.pair:busy() and not w.b.coop.pair:busy() end, "the battle does not end")
  w.frames(30)
  assert(pids(w.a) == "11,12,13" and pids(w.b) == "21,22,23", who .. ": parties " .. pids(w.a) .. " / " .. pids(w.b))
  for _, c in ipairs({ w.a, w.b }) do
    assert(c.env.mem.read8(c.v.A.sLockFieldControls) == 0, who .. ": " .. c.v.name .. " stays locked")
    assert(c.coop.last_pair and not c.coop.last_pair.aborted, who .. ": " .. c.v.name .. " cancelled the battle")
  end
end

function T.pair_battle_starts_and_ends()
  for _, p in ipairs(PAIRINGS) do
    battle(p[1], p[2], "a")
    battle(p[1], p[2], "b")
  end
end

-- ---- what the old side does not know ---------------------------------------------------------------------------

-- Every message type of this tree that the old version has no name for, one that nobody has, and a field nobody has on every
-- message this side sends: the old client goes on, and a delivery still arrives once.
function T.the_old_side_ignores_what_it_does_not_know()
  local unknown = { "zz_later" }
  for t in pairs(new.wire.FROM_PEER) do if not old.wire.FROM_PEER[t] then unknown[#unknown + 1] = t end end
  table.sort(unknown)
  for i = 2, #PAIRINGS do
    local p = PAIRINGS[i]
    local w = world(p[1], p[2], { saved = 3 })
    local who = label(p[1], p[2])
    local newer = p[1] == new and w.a or w.b
    local send = newer.coop.sock.send
    newer.coop.sock.send = function(sock, line) return send(sock, (line:gsub("^{", '{"zz_field":[1,{"a":"b"}],'))) end
    local older = newer == w.a and w.b or w.a
    local party, number = pids(older), older.v.F.var(older.env, older.v.Coop.SAVE_VAR)
    for _, t in ipairs(unknown) do
      assert(newer.coop:send({ t = t, k = 99, id = 99, s = 99 }), who .. ": " .. t .. " not sent")
      w.frames(3)
    end
    w.frames(60)
    assert(older.coop.in_room and older.coop.partner_present and older.coop:_synced(), who .. ": the old side left the pair")
    assert(pids(older) == party and older.v.F.var(older.env, older.v.Coop.SAVE_VAR) == number, who .. ": the old side's game changed")
    assert(not older.env.gifts and not older.coop.trade:busy() and not older.coop.pair:busy() and not older.coop.must_reload,
      who .. ": the old side acted on it")
    assert(older.env.mem.read8(older.v.A.sLockFieldControls) == 0, who .. ": the old side is held")
    deliveries(w, who .. ", with a field the old side does not know")
  end
end

return T
