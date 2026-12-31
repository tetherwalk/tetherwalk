-- SPDX-License-Identifier: GPL-3.0-or-later

-- The cage match (lib/cage.lua, lib/coop/cage.lua): after each badge, one Pokémon of each player at level 50; the loser's is dead.
-- Settings row, count, offer, battle, result, and a partner whose build knows nothing of it.
local F = require("test.fake")
local rules = require("lib.rules")
local save = require("lib.save")
local mon = require("lib.mon")
local pair = require("lib.pair")
local cage = require("lib.cage")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}

-- A party Pokémon: o = { species, hp, egg, otid, level, exp, ivs (u32), evs (6 bytes), item }
local function new_mon(pid, o)
  o = o or {}
  local subs = { G = string.pack("<I2I2I4I4", o.species or 25, o.item or 0, o.exp or 100, 0), A = ("\0"):rep(12),
    E = (o.evs or ("\0"):rep(6)) .. ("\0"):rep(6), M = "\0\16\0\0" .. string.pack("<I4", o.ivs or 0) .. ("\0"):rep(4) }
  local base = ("\0"):rep(8) .. "\187\188" .. ("\255"):rep(9) .. string.char(2 | (o.egg and 4 or 0)) .. ("\0"):rep(60) .. string.pack("<I4", o.status or 0)
    .. string.char(o.level or 5) .. "\0" .. string.pack("<I2", o.hp or 20) .. string.pack("<I2", 20) .. ("\0"):rep(10)
  return pair.mon_pack(base, pid, o.otid or 7, subs)
end
local function put(m, a, s) for k = 1, #s do m.write8(a + k - 1, s:byte(k)) end end
local function give(m, list)
  for i, p in ipairs(list) do put(m, A.gPlayerParty + (i - 1) * 100, p) end
  m.write8(A.gPlayerPartyCount, #list)
end
local function game()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  return env, save.new(env.mem)
end
local function badges(env, n) for i = 0, n - 1 do F.set_flag(env, K.BADGE1_FLAG + i) end end

-- ---- the rule and its count ------------------------------------------------------------------------------------

function T.cage_match_is_a_shared_locked_rule_off_by_default()
  assert(rules.defaults.cage_match == false and rules.is_shared("cage_match") and rules.is_locked("cage_match"))
  assert(rules.merge({}).cage_match == false and rules.merge({ cage_match = true }).cage_match == true)
end

function T.owed_is_badges_minus_matches_fought()
  local env, s = game()
  assert(cage.owed(s) == 0, "no badge, nothing owed")
  badges(env, 2)
  assert(cage.owed(s) == 2 and cage.fought(s) == 0)
  assert(cage.record(s, 0x1234) and cage.owed(s) == 1 and cage.fought(s) == 1)
  cage.record(s, 0x5678)
  assert(cage.owed(s) == 0 and cage.fought(s) == 2)
  cage.record(s, 0x5678)
  assert(cage.owed(s) == 0, "never below zero")
  for i = 1, 12 do cage.record(s, i) end
  assert(cage.fought(s) == cage.MAX, "never past the eight badges")
end

function T.an_old_save_with_junk_in_those_bytes_has_fought_none()
  local env, s = game()
  local home = s:home()
  for i = 0, cage.BYTES - 1 do env.mem.write8(home + cage.AT + i, 0xA5) end
  badges(env, 1)
  assert(cage.fought(s) == 0 and cage.entered(s, 0xA5A5A5A5) == 0 and cage.owed(s) == 1)
  cage.record(s, 9)
  assert(cage.fought(s) == 1 and cage.entered(s, 9) == 1 and cage.entered(s, 0xA5A5A5A5) == 0, "the junk is cleared")
end

function T.the_record_stays_inside_its_bytes()
  local env, s = game()
  local home = s:home()
  env.mem.write8(home + cage.AT - 1, 0x5A); env.mem.write8(home + cage.AT + cage.BYTES, 0x5A)
  for i = 1, 9 do cage.record(s, 0xFFFFFFFF) end
  assert(env.mem.read8(home + cage.AT - 1) == 0x5A and env.mem.read8(home + cage.AT + cage.BYTES) == 0x5A)
end

function T.the_first_fit_pokemon_enters_and_never_a_third_time()
  local env, s = game()
  local m = env.mem
  local fallen = new_mon(3)
  give(m, { new_mon(1, { egg = true }), new_mon(2, { hp = 0 }), fallen, new_mon(4), new_mon(5) })
  mon.mark_at(m, A.gPlayerParty + 200)
  local slot, raw = cage.entrant(s)
  assert(slot == 3 and raw == m.readRange(A.gPlayerParty + 300, 100), "egg, fainted and fallen are passed over: " .. tostring(slot))
  cage.record(s, 4)
  assert(cage.entrant(s) == 3, "a second match is allowed")
  cage.record(s, 4)
  assert(cage.entrant(s) == 4, "not a third")
  cage.record(s, 5); cage.record(s, 5)
  assert(cage.entrant(s) == nil, "nobody left to send")
end

-- ---- two games in one room -------------------------------------------------------------------------------------
-- o.host, o.guest: the versions (default this tree); o.off: without the rule; o.badges: of each player (default 1)

local function version(req, name)
  local y = req("data.symbols")
  return { name = name, F = req("test.fake"), Coop = req("lib.coop"), mailbox = req("lib.mailbox"), A = y.addr, K = y.const }
end
local NEW = version(require, "new")

-- The stub's side of our script (patches/coop.c tr_step): every step answered at once, a question with c.yes (nil: it stays open)
local function script(c)
  local v, m = c.v, c.env.mem
  local B, O, TR = v.mailbox.ADDR, v.mailbox.OFF, v.mailbox.TR
  local ui = m.read8(B + O.TR_UI)
  if m.read8(B + O.PB_ABORT) == 1 then m.write8(B + O.PB_ABORT, 2) end -- a cut battle: back in the field at once
  if m.read8(B + O.TR_ACTIVE) == 0 then return end
  m.write8(v.A.sGlobalScriptContextStatus, 1); m.write8(v.A.sLockFieldControls, 1)
  if ui == 0 or ui == TR.ASK and c.yes == nil then return end
  m.write8(B + O.TR_UI, 0)
  if ui == TR.END then
    m.write8(B + O.TR_ACTIVE, 0); m.write8(v.A.sLockFieldControls, 0); m.write8(v.A.sGlobalScriptContextStatus, 2)
    return
  end
  if ui == TR.ASK then c.asked = c.asked + 1 end
  m.write16(B + O.TR_ANS, ui == TR.ASK and c.yes and 1 or 0)
  m.write8(B + O.TR_SEQ, (m.read8(B + O.TR_SEQ) + 1) & 0xFF)
end

local function world(o)
  o = o or {}
  local relay = F.relay()
  local w = { relay = relay, sent = {} }
  local handle = relay.handle
  relay.handle = function(sock, msg)
    local from = w.a and sock == w.a.coop.sock and "a" or "b"
    if o.drop and o.drop(msg, from) then return end
    w.sent[#w.sent + 1] = { t = msg.t, k = msg.k, from = from, msg = msg }
    return handle(sock, msg)
  end
  local function client(v, seat)
    local env = v.F.rom_env()
    v.F.game_boot(env, 0, 9, 9 + seat, 10, 1, seat - 1)
    env.mem.write8(v.A.sGlobalScriptContextStatus, 2)
    env.socket, env.tr_auto = relay.socket, false
    local c = { v = v, env = env, seat = seat, yes = true, asked = 0 }
    for i = 0, (o.badges or 1) - 1 do v.F.set_flag(env, v.K.BADGE1_FLAG + i) end
    c.coop = v.Coop.new(env)
    if not o.off then c.coop.pair.rules = { cage_match = true } end
    give(env.mem, { new_mon(0x10 * seat + 1, { hp = 11 }), new_mon(0x10 * seat + 2, { hp = 12 }) })
    c.party = env.mem.readRange(A.gPlayerParty, 600)
    return c
  end
  w.a, w.b = client(o.host or NEW, 1), client(o.guest or NEW, 2)
  function w.frames(n)
    for _ = 1, n do
      relay.pump(w.a.coop.sock or { poll = function() end }, w.b.coop.sock or { poll = function() end })
      for _, c in ipairs({ w.a, w.b }) do
        for _ = 1, c.speed or 1 do -- c.speed: that game runs fast forward
          c.coop:on_frame()
          c.v.F.stub_frame(c.env)
          script(c)
        end
      end
    end
  end
  function w.count(t, k, from)
    local n = 0
    for _, s in ipairs(w.sent) do if s.t == t and (k == nil or s.k == k) and (from == nil or s.from == from) then n = n + 1 end end
    return n
  end
  assert(w.a.coop:host("127.0.0.1"))
  w.frames(1)
  assert(w.b.coop:join(w.a.coop.room, "127.0.0.1"))
  w.frames(30)
  return w
end

function T.with_the_rule_off_nothing_is_sent_and_nothing_is_asked()
  local w = world({ off = true, badges = 3 })
  local looks = 0
  w.a.coop._cage_tick = function() looks = looks + 1 end
  w.a.coop._cage_due = function() looks = looks + 1 end
  w.frames(600)
  assert(w.count("cg") == 0 and w.count("tq") == 0 and w.a.asked == 0 and looks == 0)
end

function T.both_owe_one_the_host_asks_then_the_partner()
  local w = world()
  w.a.yes = nil
  w.frames(300)
  assert(w.a.coop.trade:busy() and w.count("tq", "cage") == 0, "the host's player is asked first, before the partner hears of it")
  w.a.yes = true
  w.frames(60)
  assert(w.a.asked == 1 and w.b.asked == 1 and w.count("tq", "cage", "a") == 1 and w.count("ta") == 1 and w.count("tp") == 1)
  assert(w.count("tq", nil, "b") == 0, "only the host's game offers")
  local pb
  for _, s in ipairs(w.sent) do if s.t == "pb" then pb = s.msg end end
  assert(pb and pb.d == 1, "a single is asked for")
end

function T.a_no_of_either_is_no_block_and_asks_again_much_later()
  for _, who in ipairs({ "a", "b" }) do
    local w = world()
    w[who].yes = false
    w.frames(900)
    assert(w[who].asked == 1 and w.count("pb") == 0, who .. ": asked " .. w[who].asked .. " times")
    for _, c in ipairs({ w.a, w.b }) do
      assert(not c.coop.trade:busy() and c.env.mem.read8(A.sLockFieldControls) == 0, "free to go on")
      assert(c.env.mem.readRange(A.gPlayerParty, 600) == c.party, "the party is as it was")
    end
    local ch = w.a.coop.challenge
    assert(ch.cage_from - w.a.coop.frame > require("lib.coop").CAGE_NO_WAIT - 1000, "minutes, not seconds")
    ch.cage_from = 0 -- as if they had gone by
    w.frames(300)
    assert(w[who].asked == 2, who .. ": offered again later")
  end
end

function T.no_offer_apart_walking_busy_or_with_nothing_owed()
  local function quiet(o, change, why)
    local w = world(o)
    if change then change(w) end
    w.frames(400)
    assert(w.a.asked == 0 and w.b.asked == 0 and w.count("tq") == 0, why)
  end
  quiet({ badges = 0 }, nil, "no badge")
  quiet(nil, function(w) require("lib.cage").record(w.b.coop.save, 1) w.frames(40) end, "the partner owes none")
  quiet(nil, function(w) require("lib.cage").record(w.a.coop.save, 1) end, "the host owes none")
  quiet(nil, function(w) w.a.coop._peer_busy = function() return "battle" end end, "the partner is busy")
  quiet(nil, function(w) w.a.env.mem.write8(A.sLockFieldControls, 1) end, "the host's player is held")
  quiet(nil, function(w)
    local p = w.a.coop.save.position
    w.a.coop.save.position = function(s) local r = p(s) if r then r.map = r.map + 1 end return r end
  end, "on another map")
  quiet(nil, function(w)
    local p, n = w.a.coop.save.position, 0
    w.a.coop.save.position = function(s) local r = p(s) if r then n = n + 1; r.x = r.x + n // 40 % 2 end return r end
  end, "walking")
end

function T.three_players_are_refused_quietly()
  local c = world().a.coop
  assert(c.cage_on and c.challenge.cage_peer.d, "two players: on")
  c.challenge.cage_peer, c.trio = nil, true
  c:_cage_on_msg({ t = "cg", d = 1 })
  assert(c.challenge.cage_peer == nil and c:_cage_view() == nil)
end

-- 0.1.0-alpha.4 knows nothing of the rule: never asked, nothing hangs, and what it is told it ignores
function T.a_partner_on_alpha_4_is_never_asked_and_never_hangs()
  local OLD, why = require("test.oldnew_src").load("alpha4")
  if not OLD then return "skip: the old version is not available: " .. why end
  local old = version(OLD, "alpha4")
  for _, o in ipairs({ { host = NEW, guest = old }, { host = old, guest = NEW } }) do
    local w = world(o)
    w.frames(1500)
    local who = o.host.name .. " host"
    for _, c in ipairs({ w.a, w.b }) do
      assert(c.coop.in_room and c.coop.partner_present, who .. ": not together")
      assert(c.asked == 0, who .. ": " .. c.v.name .. " was asked")
      assert(not c.coop.trade:busy() and not c.coop.pair:busy() and not c.coop.pb_request, who .. ": " .. c.v.name .. " hangs")
      assert(c.env.mem.read8(c.v.A.sLockFieldControls) == 0, who .. ": " .. c.v.name .. " is held")
    end
    assert(w.count("tq") == 0 and w.count("pb") == 0, who .. ": something was asked")
    -- asked all the same (a request that should not exist), it answers at once and stays free
    local x = o.host == old and w.a or w.b
    x.coop:_handle({ t = "cg", d = 1 })
    x.coop:_handle({ t = "tq", s = 5, k = "cage", n = "BB" })
    w.frames(10)
    assert(w.count("tn") == 1 and not x.coop.trade:busy(), who .. ": answered, not hung")
  end
end

-- ---- the battle and its result ---------------------------------------------------------------------------------

-- The rows of the game's own tables the copy reads: species 1 and 25, growth rate 3
local function tables(env)
  local m, C = env.mem, require("lib.challenge")
  for _, species in ipairs({ 1, 25 }) do
    local row = C.INFO + species * C.INFO_BYTES
    for i, b in ipairs({ 45, 49, 49, 45, 65, 65 }) do m.write8(row + i - 1, b) end -- hp, atk, def, spe, spa, spd
    m.write8(row + 19, 3)
  end
  m.write32(A.gExperienceTables + 3 * 101 * 4 + 50 * 4, 117360)
end

function T.the_copy_is_level_50_healed_and_with_the_stats_the_game_would_give()
  local env = game()
  tables(env)
  local cage, mon = require("lib.cage"), require("lib.mon")
  -- nature 3 (Adamant: attack up, special attack down); every IV 31; 252 attack EVs, 6 HP
  local raw = new_mon(3, { species = 1, level = 7, hp = 1, ivs = 0x3FFFFFFF, evs = "\6\252\0\0\0\0", status = 8 })
  local c = cage.copy(env.mem, raw)
  assert(#c == mon.BYTES and mon.valid(c) and mon.species(c) == 1 and mon.exp(c) == 117360, "a valid Pokémon with the level's experience")
  local lv, _, hp, max, atk, def, spe, spa, spd = string.unpack("<BBI2I2I2I2I2I2I2", c, 85)
  local got = table.concat({ lv, hp, max, atk, def, spe, spa, spd }, " ")
  assert(got == "50 121 121 111 69 65 76 85", got)
  assert(string.unpack("<I4", c, 81) == 0, "no status")
  assert(c:sub(1, 28) == raw:sub(1, 28), "the same Pokémon")
end

-- both games said yes and the battle is under way
local function fighting(o)
  local w = world(o)
  for _, c in ipairs({ w.a, w.b }) do
    tables(c.env)
    c.env.mem.write32(require("lib.challenge").STORAGE_PTR, 0x02030000) -- the boxes, empty
  end
  w.frames(400)
  for _, c in ipairs({ w.a, w.b }) do
    assert(c.coop.pair:busy() and c.coop.pair.o.duel == 1 and c.coop.pair.o.cage, c.seat .. ": no battle, " .. tostring(c.coop.pair.state))
    local pump = c.coop.pair.pump
    c.coop.pair.pump = function(self, ...) -- the stub that ends the battle: c.ends = its outcome
      local e = c.ends
      if e then
        c.ends = nil
        self.box:set_u8("PB_DUEL_OUT", e)
        self:end_duel()
        c.env.mem.write8(A.sLockFieldControls, 0) -- the game's way back to the field
      end
      return pump(self, ...)
    end
  end
  return w
end
local function party(c) return c.env.mem.readRange(A.gPlayerParty, 600) end
local function n_party(c) return c.env.mem.read8(A.gPlayerPartyCount) end
local function has(c, pid)
  for i = 0, n_party(c) - 1 do if c.env.mem.read32(A.gPlayerParty + i * 100) == pid then return true end end
  return false
end

function T.each_side_sends_one_at_level_50_and_gets_its_party_back()
  local w = fighting()
  for _, c in ipairs({ w.a, w.b }) do
    local m = c.env.mem
    assert(n_party(c) == 1 and m.read8(A.gPlayerParty + 84) == 50 and m.read32(A.gPlayerParty) == 0x10 * c.seat + 1, "one, at level 50")
    assert(m.readRange(A.gPlayerParty + 100, 500) == ("\0"):rep(500), "nobody behind it")
  end
  w.a.ends, w.b.ends = 3, 3 -- a draw
  w.frames(3)
  for _, c in ipairs({ w.a, w.b }) do assert(party(c) == c.party and n_party(c) == 2, c.seat .. ": the party is as it was, byte for byte") end
end

function T.the_losers_pokemon_dies_and_nothing_of_the_final_duel_is_written()
  local duel, cage = require("lib.duel"), require("lib.cage")
  for _, ends in ipairs({ { 1, 2 }, { 2, 1 }, { 0x81, 0x82 } }) do
    local w = fighting()
    w.a.ends, w.b.ends = ends[1], ends[2]
    w.frames(400)
    local win, lose = w.a, w.b
    if ends[1] & 0x7F == 2 then win, lose = w.b, w.a end
    assert(party(win) == win.party, "the winner keeps everything")
    assert(n_party(lose) == 1 and not has(lose, 0x10 * lose.seat + 1), "the loser's went to the box of the fallen")
    local mon = require("lib.mon")
    local base, dead = lose.env.mem.read32(require("lib.challenge").STORAGE_PTR), 0
    for i = 0, 419 do
      local at = base + 4 + i * 80
      if lose.env.mem.read32(at) == 0x10 * lose.seat + 1 and mon.marked_at(lose.env.mem, at) then dead = dead + 1 end
    end
    assert(dead == 1, "in a box, marked")
    for _, c in ipairs({ win, lose }) do
      assert(cage.fought(c.coop.save) == 1 and cage.entered(c.coop.save, 0x10 * c.seat + 1) == 1, "counted")
      local p, n = duel.read(c.coop.save)
      assert(p == 0 and n == 0 and duel.crown(c.coop.save) == duel.crown(world({ off = true }).a.coop.save), "no record, no crown")
      assert(c.asked == 1, "nothing more owed, nothing more asked")
    end
  end
end

function T.a_draw_a_cut_a_reset_or_two_different_stories_kill_nobody()
  local cage = require("lib.cage")
  local function nobody(w, why)
    for _, c in ipairs({ w.a, w.b }) do
      if not c.gone then assert(party(c) == c.party, why .. ": the party of " .. c.seat .. " changed") end
      assert(cage.fought(c.coop.save) == 0, why .. ": counted in " .. c.seat)
      assert(next(c.coop.challenge.fell) == nil, why)
    end
  end
  for why, e in pairs({ draw = { 3, 3 }, both_won = { 1, 1 }, both_lost = { 2, 2 }, nothing = { 0, 0 }, half = { 1, 3 } }) do
    local w = fighting()
    w.a.ends, w.b.ends = e[1], e[2]
    w.frames(400)
    nobody(w, why)
    w.a.coop.challenge.cage_from = 0
    w.a.asked = 0
    w.frames(300)
    assert(w.a.asked == 1, why .. ": offered again")
  end
  local w = fighting() -- cut on both sides
  w.a.coop:_pair_lost("the partner is gone", true)
  w.frames(400)
  nobody(w, "cut")
  w = fighting() -- one ended, the other one cut
  w.a.ends = 1
  w.b.coop.pair:abort("cut")
  w.frames(400)
  nobody(w, "one ended, the other cut")
  w = fighting() -- the loser starts its game again before it ends: its party is what the save brings back
  w.b.coop.pair:forget()
  w.b.coop.challenge:reset()
  w.b.gone = true
  w.a.ends = 1
  w.frames(400)
  nobody(w, "reset")
end

function T.the_result_waits_for_the_other_game_over_a_cut()
  local cage = require("lib.cage")
  local held = true
  local w = fighting({ drop = function(msg, from) return held and from == "b" and msg.t == "cg" and msg.o ~= nil end })
  w.a.ends, w.b.ends = 2, 1
  w.frames(400)
  assert(cage.fought(w.a.coop.save) == 0 and party(w.a) == w.a.party, "the host has not heard the guest's result: nobody dies yet")
  held = false
  w.b.coop.challenge:hello() -- as after a reconnection
  w.frames(100)
  assert(cage.fought(w.a.coop.save) == 1 and not has(w.a, 0x11), "now both agree")
end

function T.the_partner_is_not_let_into_another_battle_than_the_agreed_one()
  local w = world()
  w.b.coop.duel_ok = nil
  w.b.coop:_on_pair_request({ t = "pb", a = 0, b = 0, tid = 1, s = 9, d = 1, cg = 1 })
  assert(not w.b.coop.pair:busy(), "a cage match nobody agreed to")
  w.b.coop:duel_allow(1)
  w.b.coop:_on_pair_request({ t = "pb", a = 0, b = 0, tid = 1, s = 9, d = 1, cg = 1 })
  assert(not w.b.coop.pair:busy(), "a Final Duel was agreed, not a cage match")
  w.b.coop:duel_allow(1, 0x21)
  w.b.coop:_on_pair_request({ t = "pb", a = 0, b = 0, tid = 1, s = 9, d = 1 })
  assert(not w.b.coop.pair:busy(), "a cage match was agreed, not a Final Duel")
  w.b.coop:duel_allow(1, 0x22)
  w.b.coop:_on_pair_request({ t = "pb", a = 0, b = 0, tid = 1, s = 9, d = 1, cg = 1 })
  assert(not w.b.coop.pair:busy(), "the Pokémon named to the player is no longer the one that would fight")
end

-- A Final Duel in a game with the rule on is still a Final Duel
function T.a_final_duel_is_not_a_cage_match()
  local w = world({ badges = 0 })
  w.b.coop:duel_allow(1)
  assert(w.a.coop:duel(1))
  w.frames(200)
  for _, c in ipairs({ w.a, w.b }) do
    assert(c.coop.pair:busy() and not c.coop.pair.o.cage and n_party(c) == 2, "the whole party goes")
    assert(c.coop.challenge.cage_last == nil)
  end
end

-- ---- what the second reading found -----------------------------------------------------------------------------

local function marked(c)
  local n = 0
  for i = 0, n_party(c) - 1 do if mon.marked_at(c.env.mem, A.gPlayerParty + i * 100) then n = n + 1 end end
  return n
end
-- The reset button: the title, without our code; and CONTINUE with `list` (bytes of six slots, n of them full) as the save's party
local function title(c)
  local m, B, O = c.env.mem, c.v.mailbox.ADDR, c.v.mailbox.OFF
  m.write32(B + O.MAGIC, 0); m.write32(A.gMain, 0); m.write32(A.gMain + 4, 0)
end
local function continue(c, list, n)
  local m = c.env.mem
  put(m, A.gPlayerParty, list); m.write8(A.gPlayerPartyCount, n)
  c.v.F.game_boot(c.env, 0, 9, 9 + c.seat, 10, 1, c.seat - 1)
  m.write8(A.sGlobalScriptContextStatus, 2); m.write8(A.sLockFieldControls, 0)
end

-- The loser resets before it hears the winner's result, which arrives at its title: the save of before the match lost nobody
function T.a_result_that_arrives_at_the_title_is_not_settled_in_the_game_loaded_next()
  for shift = 0, 29 do
    local held = true
    local w = fighting({ drop = function(msg, from) return held and from == "a" and msg.t == "cg" and msg.o ~= nil end })
    w.a.ends, w.b.ends = 1, 2
    w.frames(60)
    title(w.b)
    w.frames(20)
    held = false
    w.a.coop.challenge:hello()
    w.frames(40 + shift)
    continue(w.b, w.b.party, 2)
    w.a.yes, w.b.yes = nil, nil
    w.frames(120)
    assert(cage.fought(w.b.coop.save) == 0 and has(w.b, 0x21) and marked(w.b) == 0, "at " .. shift .. ": a match the loaded game never fought")
  end
end

-- who loses the Pokemon that faints on the road, in each game: "a", "b", "ab" or ""
local function faint(w)
  local out = ""
  for _, c in ipairs({ w.a, w.b }) do c.yes = nil; c.env.mem.write16(A.gPlayerParty + mon.HP, 0) end
  w.frames(60)
  for k, c in pairs({ a = w.a, b = w.b }) do if n_party(c) == 1 then out = k == "a" and k .. out or out .. k end end
  return out
end
local function boxes(w)
  for _, c in ipairs({ w.a, w.b }) do c.env.mem.write32(require("lib.challenge").STORAGE_PTR, 0x02030000) end
  return w
end

function T.a_faint_is_a_death_only_when_both_games_know_the_rule()
  assert(faint(boxes(world())) == "ab", "two games that know it: as with Permadeath")
  local OLD, why = require("test.oldnew_src").load("alpha4")
  if not OLD then return "skip: the old version is not available: " .. why end
  local old = version(OLD, "alpha4")
  for _, o in ipairs({ { host = NEW, guest = old }, { host = old, guest = NEW } }) do
    assert(faint(boxes(world(o))) == "", o.host.name .. " host: dead in one game only")
  end
  local w = boxes(world())
  w.a.coop.trio, w.b.coop.trio = true, true
  for _, c in ipairs({ w.a, w.b }) do
    assert(not c.coop.challenge:_dies(c.coop:_rules()), "three players: there is no cage match, so no death of its own")
  end
end

-- What both games agreed is of the saved game: a cut, a partner that left or this game loaded again alone change nothing
function T.the_death_rule_does_not_change_with_a_cut()
  local w = boxes(world())
  local c = w.b.coop
  local function dies() return c.challenge:_dies(c:_rules()) end
  assert(dies())
  c.sock:close(); w.frames(120)
  assert(dies(), "cut")
  c.challenge:forget()
  assert(dies(), "the partner left")
  c.challenge:reset()
  assert(dies(), "loaded again")
  assert(cage.fought(c.save) == 0 and cage.owed(c.save) == 1, "and no match is counted by it")
end

-- A is away from the field (a battle, or a menu) while B loads its save again, or comes back after a drop, and plays on for `secs`.
-- A sends its position in that time but is not asked for its "cg" again until it is back in the field, unless the tick says it
local AWAY = { battle = function() return A.BattleMainCB2 | 1 end, menu = function() return 0x08123457 end }
local function drop(c)
  c.may = c.coop._may_reconnect
  c.coop._may_reconnect = function() return false end
  c.coop.sock:close(); c.coop.sock = nil
end
local function rejoin(c)
  c.coop._may_reconnect = c.may
  c.coop.reconnect_at = c.coop.frame + 1
end
local BACK = {
  reload = function(w) title(w.b); w.frames(60); continue(w.b, w.b.party, 2) end,
  drop = function(w) drop(w.b); w.frames(200); rejoin(w.b) end,
  drop_reload = function(w) drop(w.b); w.frames(200); title(w.b); w.frames(30); rejoin(w.b); w.frames(200); continue(w.b, w.b.party, 2) end,
}
local function away_case(back, how, secs, speed)
  local w = boxes(world({ badges = 0 }))
  w.a.yes, w.b.yes = nil, nil
  w.frames(200)
  local ma = w.a.env.mem
  local field = ma.read32(A.gMain + 4)
  ma.write32(A.gMain + 4, AWAY[how]())
  w.frames(30)
  BACK[back](w)
  w.b.speed = speed
  w.frames(secs * 60)
  local at = back .. ", A in a " .. how .. " for " .. secs .. " s at x" .. (speed or 1)
  assert(w.b.coop.partner_present, at .. ": never linked again")
  local c = w.b.coop
  assert(c.challenge:_dies(c:_rules()), at .. ": B dropped the rule")
  w.b.speed = nil
  ma.write32(A.gMain + 4, field)
  w.frames(200)
  local dead = faint(w)
  assert(dead == "ab", at .. ": dead in " .. (dead == "" and "no game" or dead) .. " only")
end

function T.a_partner_that_loads_its_save_while_this_game_is_away_keeps_the_rule()
  away_case("reload", "battle", 25)
  away_case("reload", "menu", 60)
end

function T.a_partner_that_comes_back_after_a_drop_while_this_game_is_away_keeps_the_rule()
  away_case("drop_reload", "battle", 25)
  away_case("drop_reload", "menu", 60)
  away_case("drop", "battle", 60)
end

-- A game reset and left at its title is not "in the game": the partner keeps the rule
function T.a_partner_left_at_its_title_keeps_the_rule()
  local w = boxes(world({ badges = 0 }))
  w.frames(200)
  title(w.a); w.frames(3600)
  local c = w.b.coop
  assert(c.challenge:_dies(c:_rules()), "B dropped the rule")
end

-- The partner was already gone when this game left the field: it comes back to a game that was not looking for it
function T.a_partner_that_comes_back_to_a_game_that_left_the_field_alone_keeps_the_rule()
  local w = boxes(world({ badges = 0 }))
  w.a.yes, w.b.yes = nil, nil
  w.frames(200)
  drop(w.b)
  w.frames(200)
  assert(not w.a.coop.partner_present and not w.a.coop.cage_on, "A still counts on B")
  local ma = w.a.env.mem
  local field = ma.read32(A.gMain + 4)
  ma.write32(A.gMain + 4, AWAY.battle())
  w.frames(30)
  title(w.b); w.frames(30); rejoin(w.b); w.frames(200); continue(w.b, w.b.party, 2)
  w.frames(1500)
  local c = w.b.coop
  assert(c.challenge:_dies(c:_rules()), "B dropped the rule")
  ma.write32(A.gMain + 4, field)
end

function T.the_rule_holds_with_the_returning_game_at_x8()
  away_case("reload", "battle", 25, 8)
  away_case("drop_reload", "menu", 25, 8)
end

-- The same road with the rule off: not a "cg" and not a byte of the record
function T.with_the_rule_off_a_game_away_and_a_partner_back_write_and_send_nothing()
  local w = boxes(world({ off = true, badges = 3 }))
  local junk = ("Z"):rep(cage.BYTES)
  for _, c in ipairs({ w.a, w.b }) do put(c.env.mem, c.coop.save:home() + cage.AT, junk) end
  local ma = w.a.env.mem
  ma.write32(A.gMain + 4, AWAY.battle())
  BACK.drop_reload(w)
  w.frames(1800)
  assert(w.count("cg") == 0 and w.count("tq") == 0)
  for _, c in ipairs({ w.a, w.b }) do assert(c.env.mem.readRange(c.coop.save:home() + cage.AT, cage.BYTES) == junk, "written") end
end

-- Switched off while this game is away: not a word more of it
function T.a_rule_switched_off_while_this_game_is_away_sends_nothing_more()
  local w = boxes(world({ badges = 0 }))
  w.frames(100)
  w.a.env.mem.write32(A.gMain + 4, AWAY.menu())
  w.a.coop.pair.rules, w.b.coop.pair.rules = { cage_match = false }, { cage_match = false }
  w.frames(100)
  local n = w.count("cg", nil, "a") -- the other game keeps the host's rules until the host is in the field again
  w.a.coop.challenge:hello()
  w.frames(300)
  assert(w.count("cg", nil, "a") == n, "sent " .. (w.count("cg", nil, "a") - n))
end

-- The same saved game goes on with a partner whose build does not know the rule
function T.another_partner_without_the_rule_ends_the_agreement()
  local w = boxes(world({ drop = function(msg, from) return from == "a" and msg.t == "cg" end }))
  local c = w.b.coop
  cage.agree(c.save, true)
  w.b.yes, w.a.yes = nil, nil
  w.frames(600)
  assert(c.challenge:_dies(c:_rules()), "not at once: its word may be on the way")
  w.frames(1800)
  assert(not c.challenge:_dies(c:_rules()), "together all this time and it never said it knows the rule")
end

-- A game that loads its save says again what it owes, even when it is what it said before
function T.a_game_loaded_again_tells_the_partner_what_it_owes()
  local w = world()
  w.a.yes, w.b.yes = nil, nil
  title(w.a); w.frames(60)
  continue(w.a, w.a.party, 2)
  w.frames(200)
  assert(w.b.coop.challenge.cage_peer and w.b.coop.challenge.cage_peer.d, "the partner waits for a word that never comes")
end

-- The request can reach the partner in the same frame as the word that lets it in ("tp"), before its script has read it: seen in the
-- emulator on the three games. That "invalid request" is not the last word
function T.a_request_that_arrives_before_the_partner_let_it_in_is_asked_again()
  local w = world({ badges = 0 })
  local c, late = w.b.coop, nil
  c.duel_allow = function(self, f, pid) late = { f, pid } end
  for _, x in ipairs({ w.a, w.b }) do tables(x.env); F.set_flag(x.env, K.BADGE1_FLAG) end
  for _ = 1, 600 do
    w.frames(1)
    if w.count("pb_no") == 1 then break end
  end
  assert(late and w.count("pb_no") == 1, "never asked")
  c.duel_allow = nil
  c:duel_allow(late[1], late[2])
  w.frames(100)
  assert(w.a.coop.pair:busy() and c.pair:busy(), "both said yes and there is no battle")
end

-- A request that is really invalid stays so: asking again for ten seconds only holds the player
function T.a_request_refused_as_invalid_is_not_repeated_for_long()
  local w = world()
  tables(w.a.env); tables(w.b.env)
  local at
  for i = 1, 1500 do
    if not at and w.b.coop.duel_ok then at = i; w.b.env.mem.write16(A.gPlayerParty + mon.HP, 0) end -- the one it named faints
    w.frames(1)
    if at and i > at + 200 then break end
  end
  assert(at, "never agreed")
  assert(w.count("pb") == 3 and w.count("pb_no") == 3, "asked " .. w.count("pb") .. " times")
  assert(not w.a.coop.pb_request and w.a.env.mem.read8(A.sLockFieldControls) == 0, "the host is free")
end

-- The bag took the held item but the Pokemon still has it: a battle that began here would bring the item back with the party
function T.no_battle_begins_with_an_order_of_the_stub_half_done()
  local w = world({ badges = 0 })
  local m, c = w.b.env.mem, w.b.coop
  put(m, A.gPlayerParty, new_mon(0x21, { item = 13 }))
  for _, x in ipairs({ w.a, w.b }) do x.coop.pair.rules = { cage_match = true, no_held_items = true } end
  for _ = 1, 200 do
    w.frames(1)
    if c.pending and c.pending.what == "unheld" then break end
  end
  assert(c.pending and c.pending.what == "unheld", "the order never left")
  c:duel_allow(1)
  c:_on_pair_request({ t = "pb", a = 0, b = 0, tid = 1, s = 9, d = 1 })
  assert(not c.pair:busy(), "the backup of the party has the item the bag already took")
  w.frames(10)
  assert(mon.item(m.readRange(A.gPlayerParty, 100)) == 0 and c:_settled_for_battle(1), "a moment later it is free")
end

-- Only the same match counts, and never while a battle of this game runs
function T.only_the_same_match_out_of_battle_is_settled()
  local held = true
  local w = fighting({ drop = function(msg, from) return held and from == "a" and msg.t == "cg" end })
  local c = w.b.coop
  w.b.ends = 2
  w.frames(60)
  local s = c.challenge.cage_last.s
  c:_handle({ t = "cg", d = 1, s = s + 1, o = 1 })
  local busy = c.pair.busy
  c.pair.busy = function() return true end
  w.frames(60)
  assert(not c.challenge.cage_last.done, "in another battle: later")
  c.pair.busy = busy
  w.frames(60)
  assert(c.challenge.cage_last.done and cage.fought(c.save) == 0 and party(w.b) == w.b.party, "another match's result kills nobody here")
end

-- The partner speaks of another match (or, loaded again, of none): this one is void, it does not wait for a result for ever
function T.a_partner_that_no_longer_knows_the_match_makes_it_void()
  local w = fighting({ drop = function(msg, from) return from == "a" and msg.t == "cg" end })
  local c = w.b.coop
  w.b.ends = 2
  w.frames(60)
  c:_handle({ t = "cg", d = 1 })
  w.frames(60)
  assert(c.challenge.cage_last.done and cage.fought(c.save) == 0 and cage.owed(c.save) == 1 and party(w.b) == w.b.party)
end

-- A PC the mod does not write: the loser put away before the result came is dead when it comes out, also after a reset
function T.a_loser_in_a_packed_pc_is_dead_when_it_comes_out()
  local C = require("lib.challenge")
  local was = C.PACKED_PC
  local ok, err = pcall(function()
    C.PACKED_PC = true
    local held = true
    local w = fighting({ drop = function(msg, from) return held and from == "a" and msg.t == "cg" and msg.o ~= nil end })
    w.a.ends, w.b.ends = 1, 2
    w.frames(60)
    local m, p = w.b.env.mem, w.b.party
    put(m, A.gPlayerParty, p:sub(101, 200) .. ("\0"):rep(100)); m.write8(A.gPlayerPartyCount, 1) -- into the PC
    held = false
    w.a.coop.challenge:hello()
    w.frames(100)
    assert(cage.fought(w.b.coop.save) == 1 and marked(w.b) == 0, "counted; the other one lives")
    w.b.coop.challenge:reset()
    put(m, A.gPlayerParty, p:sub(101, 200) .. p:sub(1, 100)); m.write8(A.gPlayerPartyCount, 2)
    w.frames(60)
    assert(m.read16(A.gPlayerParty + 100 + mon.HP) == 0 and mon.marked_at(m, A.gPlayerParty + 100), "it came out alive")
    assert(m.read16(A.gPlayerParty + mon.HP) ~= 0 and marked(w.b) == 1, "only that one")
  end)
  C.PACKED_PC = was
  assert(ok, err)
end

function T.an_egg_is_never_the_one_that_fights()
  local w = world({ badges = 0 })
  for _, c in ipairs({ w.a, w.b }) do
    tables(c.env)
    put(c.env.mem, A.gPlayerParty, new_mon(0x10 * c.seat + 5, { egg = true }))
    F.set_flag(c.env, K.BADGE1_FLAG)
  end
  assert(w.b.coop:_cage_entry(0x25) == nil, "named by the partner")
  w.frames(400)
  for _, c in ipairs({ w.a, w.b }) do assert(c.coop.pair:busy() and c.env.mem.read32(A.gPlayerParty) == 0x10 * c.seat + 2, "the next one fights") end
end

return T
