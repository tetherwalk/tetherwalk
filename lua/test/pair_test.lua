-- SPDX-License-Identifier: GPL-3.0-or-later

local pair = require("lib.pair")
local tbl = require("data.pairs")
local K = require("data.symbols").const
local T = {}

local ROXANNE, MARC, CALVIN, RICK, JOSH, TOMMY, WATTSON = 265, 571, 318, 615, 320, 321, 267
local never = function() return false end

-- A 100-byte Pokémon with personality, trainer id, species and experience (encrypted as in the game).
local ORD = { "GAEM", "GAME", "GEAM", "GEMA", "GMAE", "GMEA", "AGEM", "AGME", "AEGM", "AEMG", "AMGE", "AMEG",
  "EGAM", "EGMA", "EAGM", "EAMG", "EMGA", "EMAG", "MGAE", "MGEA", "MAGE", "MAEG", "MEGA", "MEAG" }
local function mon(pid, otid, species, exp, hp)
  local key = pid ~ otid
  local sec = {}
  for i = 0, 11 do sec[i] = 0 end
  local g = ORD[pid % 24 + 1]:find("G") - 1
  sec[g * 3] = species
  sec[g * 3 + 1] = exp
  local words = {}
  for i = 0, 11 do words[#words + 1] = string.pack("<I4", sec[i] ~ key) end
  local head = string.pack("<I4I4", pid, otid) .. string.rep("\255", 11) .. "\2" .. string.rep("\0", 12)
  local tail = string.rep("\0", 6) .. string.pack("<I2", hp or 10) .. string.rep("\0", 12)
  local m = head .. table.concat(words) .. tail
  assert(#m == 100, #m)
  return m
end
local EMPTY = string.rep("\0", 100)

function T.table_invariants()
  local n = 0
  for id, e in pairs(tbl) do
    n = n + 1
    local partner, kind, prize, count = e[1], e[2], e[3], e[4]
    assert(kind >= 1 and kind <= 5 and prize > 0 and count >= 1, id)
    if kind == pair.KIND.PAIR then
      assert(tbl[partner] and tbl[partner][2] == pair.KIND.PAIR, "pair " .. id)
      -- only a single-Pokémon loner can go with someone who already has another partner
      assert(tbl[partner][1] == id or count == 1, "symmetric pair " .. id)
    end
    if kind == pair.KIND.LEADER then assert(tbl[partner] and tbl[partner][2] ~= pair.KIND.LEADER and count <= 3, "helper " .. id) end
    if kind == pair.KIND.LEADER_ALONE then assert(partner == 0 and count >= 4, "leader with full party " .. id) end
    if kind == pair.KIND.ALONE or kind == pair.KIND.RIVAL then assert(partner == 0, id) end
  end
  assert(n == 541, n)
  assert(tbl[ROXANNE][1] == MARC and tbl[ROXANNE][2] == 1 and tbl[ROXANNE][3] == 1500)
  assert(tbl[MARC][2] == 3 and tbl[MARC][3] == 320, "Marc also battles alone")
  assert(tbl[CALVIN][1] == RICK and tbl[RICK][1] == CALVIN)
  assert(tbl[JOSH][1] == TOMMY and tbl[TOMMY][1] == JOSH and tbl[JOSH][4] == 1, "a single-Pokémon loner goes with another from their map")
  assert(tbl[WATTSON][1] == 0 and tbl[WATTSON][2] == 4 and tbl[WATTSON][4] == 4, "leader with 4: only with their full party")
end

function T.decide()
  local d = pair.decide({ a = ROXANNE, b = 0, flags = K.BT_TRAINER, mode = K.TB_CONTINUE_SCRIPT_NO_MUSIC }, never)
  assert(d.b == MARC and not d.lone and not d.keep_b, "leader with their helper, who is not left defeated")
  d = pair.decide({ a = ROXANNE, b = 0, flags = K.BT_TRAINER, mode = 1 }, function() return true end)
  assert(d.b == MARC, "the leader's helper comes out even if already beaten")
  d = pair.decide({ a = CALVIN, b = 0, flags = K.BT_TRAINER, mode = K.TB_SINGLE }, never)
  assert(d.b == RICK and d.keep_b)
  d = pair.decide({ a = CALVIN, b = 0, flags = K.BT_TRAINER, mode = K.TB_SINGLE }, function(id) return id == RICK end)
  assert(d.lone and d.b == 0, "route partner already defeated: alone")
  d = pair.decide({ a = MARC, b = 0, flags = K.BT_TRAINER, mode = K.TB_SINGLE }, never)
  assert(d.lone)
  d = pair.decide({ a = JOSH, b = 0, flags = K.BT_TRAINER, mode = K.TB_SINGLE }, never)
  assert(d.b == TOMMY and d.keep_b, "single-Pokémon loner: with another from their gym")
  d = pair.decide({ a = WATTSON, b = 0, flags = K.BT_TRAINER, mode = K.TB_CONTINUE_SCRIPT_NO_MUSIC }, never)
  assert(d.lone and d.b == 0, "leader with 4: alone, full party")
  d = pair.decide({ a = CALVIN, b = JOSH, flags = K.BT_TRAINER | K.BT_DOUBLE | K.BT_TWO_OPPONENTS, mode = K.TB_SINGLE }, never)
  assert(d.b == JOSH and d.keep_b and not d.lone, "two who see you at once battle together")
  assert(pair.decide({ a = CALVIN, b = 0, flags = 8, mode = 5 }, never) == nil, "rematch: the original")
  assert(pair.decide({ a = 9999, b = 0, flags = 8, mode = 0 }, never) == nil, "not in the table: the original")
  d = pair.decide({ a = CALVIN, b = 0, flags = 8, mode = K.TB_DOUBLE }, never)
  assert(d.lone, "original double: alone, sends out two")
end

-- The rival (trainerbattle_no_intro, mode TB_SINGLE_NO_INTRO_TEXT)
function T.decide_rival()
  local MAY_103, MAY_110 = 529, 530
  assert(tbl[MAY_103][2] == pair.KIND.RIVAL and tbl[MAY_103][4] == 1 and tbl[MAY_103][3] == 300)
  assert(tbl[MAY_110][2] == pair.KIND.RIVAL and tbl[MAY_110][4] == 3 and tbl[MAY_110][3] == 1200)
  local mode = K.TB_SINGLE_NO_INTRO_TEXT
  local d = pair.decide({ a = MAY_103, b = 0, flags = K.BT_TRAINER, mode = mode }, never)
  assert(d.lone and not d.split and d.b == 0, "one Pokémon: the rival battles alone")
  d = pair.decide({ a = MAY_110, b = 0, flags = K.BT_TRAINER, mode = mode }, never)
  assert(d.lone and d.split and d.b == 0, "split with the small rival")
  local none, why, release = pair.decide({ a = MAY_110, b = 0, flags = K.BT_TRAINER, mode = mode }, function() return true end)
  assert(none == nil and release == true, why)
  assert(pair.prize_share(MAY_110, 0, true) == 600)
  -- A game with no small rival picture (FireRed) never splits: the rival fights alone with the full party
  local sprites = require("data.sprites")
  local saved = sprites.small_rival_pic
  sprites.small_rival_pic = {}
  d = pair.decide({ a = MAY_110, b = 0, flags = K.BT_TRAINER, mode = mode }, never)
  sprites.small_rival_pic = saved
  assert(d.lone and not d.split and d.b == 0, "no small rival picture: the rival fights alone with the full party")
end

-- Route 111's Winstrates: Victor and Victoria are fought one after the other with trainerbattle_no_intro
function T.decide_scripted_sequence()
  local VICTOR, VICTORIA = 292, 299
  local mode = K.TB_SINGLE_NO_INTRO_TEXT
  local d = pair.decide({ a = VICTOR, b = 0, flags = K.BT_TRAINER, mode = mode }, never)
  assert(d.b == VICTORIA and d.keep_b, "the first battle takes the pair's other trainer with it")
  local none, why, release = pair.decide({ a = VICTORIA, b = 0, flags = K.BT_TRAINER, mode = mode }, function(id) return id == VICTORIA end)
  assert(none == nil and release == "continue", why) -- skipped: the script goes on to the rest of the sequence
  d = pair.decide({ a = VICTORIA, b = 0, flags = K.BT_TRAINER, mode = mode }, never)
  assert(d.b == VICTOR, "not defeated yet: the same rule as any pair")
end

function T.money()
  assert(pair.prize_share(ROXANNE, MARC, false) == 910)
  assert(pair.prize_share(JOSH, 0, true) == 80)
  assert(pair.prize_share(CALVIN, RICK, false) == 72)
  assert(pair.loss_money(3000) == 2250)  -- the original leaves 1500: each loses half of that 1500
  assert(pair.loss_money(101) == 76)     -- original 50 (loses 51); here it loses 25
  assert(pair.loss_money(3000, 0) == 3000 and pair.loss_money(3000, 25) == 2625 and pair.loss_money(3000, 100) == 1500) -- money_loss
  assert(pair.loss_money(0) == 0)
  -- prize_split: the host's (id 0) percent, the guest the rest; 50 is the half above
  assert(pair.prize_share(CALVIN, RICK, false, nil, 0, 50) == 72 and pair.prize_share(CALVIN, RICK, false, nil, 1, 50) == 72)
  assert(pair.prize_share(CALVIN, RICK, false, nil, 0, 70) == 100 and pair.prize_share(CALVIN, RICK, false, nil, 1, 70) == 43)
  assert(pair.split(100, 0, 0) == 0 and pair.split(100, 1, 0) == 100 and pair.split(7, 0, 50) == 3)
  -- a scaled row (a rebuilt game): prize of one level x (the player's highest level + offset), 1 to 100
  local scaled = { [1] = { 2, 2, 40, 2, 0, 2 }, [2] = { 1, 2, 20, 2, 0, -5 } }
  assert(pair.prize_share(1, 2, false, scaled, 0, 50, 10) == (40 * 12 + 20 * 5) // 2)
  assert(pair.prize_share(1, 0, true, scaled, 0, 100, 99) == 40 * 100)  -- clamped to 100
  assert(pair.prize_share(2, 0, true, scaled, 0, 100, 3) == 20)         -- clamped to 1
  assert(pair.prize_share(1, 2, false, scaled, 0, 50) == (40 * 3 + 20 * 1) // 2) -- no level known: 1
  local p = string.rep("\0", pair.MON_BYTES * 3)
  local function lv(str, s, v) local at = s * pair.MON_BYTES + pair.MON_LEVEL; return str:sub(1, at - 1) .. string.char(v) .. str:sub(at + 1) end
  p = lv(lv(p, 0, 7), 2, 31)
  assert(pair.top_level(p, 3) == 31 and pair.top_level(p, 2) == 7 and pair.top_level(p, 0) == 1)
end

function T.exp_and_pick()
  for _, pid in ipairs({ 0, 7, 23, 0x12345678, 0xFFFFFFFF }) do
    local m = mon(pid, 0xABCD1234, 277, 125000)
    assert(pair.mon_exp(m) == 125000, pid)
    assert(pair.species_of(m, { 1 })[1] == 277, pid)
  end
  -- PP in the Attacks substructure (third word), with the same key
  local m = mon(0, 0, 277, 1)
  local at = m:sub(1, 32 + 12 + 8) .. string.pack("<I4", 0x0A0B0C0D) .. m:sub(32 + 12 + 13)
  assert(#at == 100 and pair.mon_pp(at) == 0x0A0B0C0D)
  local a, b = mon(5, 9, 277, 1000), mon(5, 9, 277, 1500)
  assert(pair.pick(a, b) == b and pair.pick(b, a) == b and pair.pick(a, nil) == a)
  assert(pair.pick(a, mon(6, 9, 277, 9999)) == a, "another Pokémon: never taken")
end

function T.select_arrange_restore()
  local p = { mon(1, 1, 277, 100), mon(2, 1, 280, 100, 0), mon(3, 1, 283, 100), mon(4, 1, 252, 100), mon(5, 1, 255, 100), EMPTY }
  local party = table.concat(p)
  local elig = pair.eligible(party, 5)
  assert(table.concat(elig, ",") == "1,3,4,5", "the fainted one cannot battle")
  assert(table.concat(pair.normalize("\4\1\5\0", elig), ",") == "4,1,5")
  assert(table.concat(pair.normalize("\3\0\0\0", elig), ",") == "3")
  assert(#pair.normalize("\2\1\0\0", elig) == 0 and #pair.normalize("\1\1\0\0", elig) == 0)
  local sel = { 4, 1, 5 }
  local battle_mine = pair.arrange(party, sel)
  assert(battle_mine:sub(1, 100) == p[4] and battle_mine:sub(101, 200) == p[1] and battle_mine:sub(201, 300) == p[5])
  assert(battle_mine:sub(301) == string.rep("\0", 300))
  -- the slave (base 3): its Pokémon in 3-5 of the battle; no. 4 gained experience in the partner's game
  local battle = string.rep("\0", 300) .. battle_mine:sub(1, 300)
  local theirs = string.rep("\0", 300) .. mon(4, 1, 252, 900) .. p[1] .. p[5]
  assert(pair.restore(string.rep("x", 600), battle, sel, 3) == p[1] .. string.rep("x", 200) .. p[4] .. p[5] .. string.rep("x", 100),
    "each chosen one back to its own slot, the rest untouched")
  local kept, other = pair.pick(p[4], theirs:sub(301, 400))
  assert(other and pair.mon_exp(kept) == 900, "the copy with more experience stays")
end

-- The reserve's Pokémon rides after the two chosen ones (slot 2 of the master, 5 of the slave) and never comes back
-- through restore (it is the reserve's; `rb` takes it home); the prize of a trio battle is split in three
function T.trio_arrange_restore_split()
  local p = { mon(1, 1, 277, 100), mon(2, 1, 280, 100), mon(3, 1, 283, 100), EMPTY, EMPTY, EMPTY }
  local party = table.concat(p)
  local lent = mon(9, 7, 252, 300)
  local b = pair.arrange(party, { 3, 1 }, lent)
  assert(b:sub(1, 100) == p[3] and b:sub(101, 200) == p[1] and b:sub(201, 300) == lent, "the two chosen, then the lent one")
  assert(b:sub(301) == string.rep("\0", 300) and #b == 600)
  assert(pair.arrange(party, { 3, 1 }, nil) == pair.arrange(party, { 3, 1 }), "nothing lent: the party as in a plain trio pick")
  assert(pair.arrange(party, { 3, 1, 2 }, lent):sub(201, 300) == p[2], "three chosen: no room, the lent one stays out")
  assert(pair.arrange(party, { 2 }, lent):sub(101, 200) == lent, "one chosen: the lent one right after it")
  -- the master's battle with the lent one levelled up in slot 2: the own party comes back as before, the lent one not in it
  local battle = pair.arrange(party, { 3, 1 }, mon(9, 7, 252, 900))
  local out = pair.restore(party, battle, { 3, 1 }, 0)
  assert(out == party, "restore takes back the chosen ones only")
  -- the slave's (base 3): its chosen in 3-4, the lent one in 5
  local sb = string.rep("\0", 300) .. pair.arrange(party, { 1, 2 }, lent):sub(1, 300)
  assert(pair.restore(party, sb, { 1, 2 }, 3) == party)
  -- the three parts add up to the total; the master keeps the rounding
  for _, total in ipairs({ 0, 1, 2, 3, 910, 1000 }) do
    local a, s, r = pair.split3(total, 0), pair.split3(total, 1), pair.split3(total, 2)
    assert(a + s + r == total and s == r and a - s <= 2, "split3 " .. total)
  end
  assert(pair.split3(1000, 0) == 334 and pair.split3(1000, 1) == 333 and pair.split3(1000, 2) == 333)
  assert(pair.prize_total(ROXANNE, MARC, false) == pair.prize_share(ROXANNE, MARC, false) * 2, "the pair's total is both halves")
  assert(pair.prize_total(JOSH, 0, true) == pair.prize_share(JOSH, 0, true, nil, 0, 100), "lone: one trainer")
end

function T.stage_delta()
  local six = string.rep("\6", 8)
  local x = { [0] = { s = six, f = 0 }, [2] = { s = string.rep("\0", 8), f = 0 } }
  -- on the slave the levels are 0: what counts is what the item raises (X Attack: +1 Attack, index 2)
  local y = { [0] = { s = six, f = 0 }, [2] = { s = "\0\1" .. string.rep("\0", 6), f = 0 } }
  local d = pair.stage_delta(x, y)
  assert(#d == 1 and d[1].b == 2 and d[1].d[2] == 1 and d[1].d[1] == 0 and d[1].f == 0)
  y[0] = { s = six, f = 1 << 20 }
  d = pair.stage_delta(x, y)
  assert(#d == 2 and d[1].b == 0 and d[1].f == 1, "Direct Hit: Focus Energy")
  assert(#pair.stage_delta(x, x) == 0)
end

-- A battle cut while the two games are still meeting: the code gives callback1 back from gPreBattleCallback1, which the game has
-- not written yet (zero after a boot). It gets the callback1 the game has now; once the battle has taken callback1, it is left alone.
-- The game's link error screen leaves callback1 empty: without one the world comes back frozen, so it gets the mod's.
function T.abort_before_the_battle_keeps_callback1()
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local save = { money = function() return 0 end, bag_raw = function() return nil end }
  local overworld = A.CB1_Overworld | 1
  for _, c in ipairs({ { cb1 = overworld, want = overworld }, { cb1 = 0, want = require("lib.loader").entry() or overworld },
    { cb1 = 0x08000101, want = 0x1234 } }) do
    local env = { mem = F.mem() }
    local p = pair.new(env, function() end, save)
    p:begin({ id = 0, role = 0, a = 1, b = 2, lone = false, keep_b = true, tids = { [0] = 1, [1] = 2 }, sid = 1 })
    p.state = "starting"
    env.mem.write32(A.gMain, c.cb1)
    env.mem.write32(A.gPreBattleCallback1, c.want == 0x1234 and 0x1234 or 0)
    p:abort("the partner has disconnected")
    p:pump(false, false)
    assert(p.box:u8("PB_ABORT") == 1)
    assert(env.mem.read32(A.gPreBattleCallback1) == c.want, string.format("%08x", env.mem.read32(A.gPreBattleCallback1)))
  end
end

-- Whoever is asked for a battle has their controls held from the acceptance on: a script of theirs would go on under the battle's start.
-- A battle cancelled before it began gives them back; controls somebody else holds, or a script's, are not touched.
function T.asked_player_is_held_until_the_battle()
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local save = { money = function() return 0 end, bag_raw = function() return nil end, set_money = function() end, set_bag_raw = function() end }
  for _, c in ipairs({ { role = 0, lock = 0, status = 2, held = 1, after = 0 }, { role = 0, lock = 1, status = 1, held = 1, after = 1 },
    { role = 1, lock = 1, status = 1, held = 1, after = 1 }, { role = 0, lock = 0, status = 0, held = 0, after = 0 } }) do
    local env = { mem = F.mem() }
    local m, p = env.mem, pair.new(env, function() end, save)
    m.write8(A.sLockFieldControls, c.lock)
    m.write8(A.sGlobalScriptContextStatus, c.status)
    p:begin({ id = 1, role = c.role, a = 1, b = 2, lone = false, keep_b = true, tids = { [0] = 1, [1] = 2 }, sid = 1 })
    assert(m.read8(A.sLockFieldControls) == c.held, "held from the first frame")
    p:abort("the partner has disconnected")
    p:pump(true, true)
    assert(m.read8(A.sLockFieldControls) == c.after, "given back, and only what was held here")
  end
end

-- Each battle is a session; what comes from another session is dropped and the outgoing queue starts empty.
function T.session_id()
  local F = require("test.fake")
  local mailbox = require("lib.mailbox")
  local env, sent = { mem = F.mem() }, {}
  local save = { money = function() return 0 end, bag_raw = function() return nil end }
  local p = pair.new(env, function(m) sent[#sent + 1] = m end, save)
  p.box:vl_put_in(string.rep("", mailbox.VL_CMD_BYTES)) -- what a cut-off battle left behind
  p.box:set_u8("VL_OUT_HEAD", 2)
  p:begin({ id = 0, role = 0, a = 1, b = 2, lone = false, keep_b = true, tids = { [0] = 1, [1] = 2 }, sid = 77 })
  assert(#p.box:vl_take_out() == 0 and p.box:u8("VL_IN_HEAD") == 0, "queue empty at the start")
  local h = string.rep("ab", mailbox.VL_CMD_BYTES)
  assert(not p:on_vl({ c = { h }, s = 76 }) and #p.inbox == 0, "another session: dropped")
  assert(p:on_vl({ c = { h }, s = 77 }) and #p.inbox == 1)
  p:on_ps({ sel = { 1 }, s = 5 })
  assert(p.partner_sel == nil)
  p:tell({ t = "x" })
  assert(sent[1].s == 77)
end

-- On the slave, what arrives apart from the cable (lq, cs, ct) is applied after the commands that arrived
-- earlier have been handed to the game (the cable queue empty); on the master, or with nothing pending, at once.
function T.in_order_slave()
  local F = require("test.fake")
  local mailbox = require("lib.mailbox")
  local env = { mem = F.mem() }
  local save = { money = function() return 0 end, bag_raw = function() return nil end }
  local p = pair.new(env, function() end, save)
  p:begin({ id = 1, role = 0, a = 1, b = 2, lone = false, keep_b = true, tids = { [0] = 1, [1] = 2 }, sid = 9 })
  p.state = "battle"
  local got = {}
  local fn = function(self, msg) assert(self == p) got[#got + 1] = msg.k end
  p:in_order(fn, { k = 1 })
  assert(#got == 1 and #p.inbox == 0, "nothing pending: at once")
  local list = {}
  for i = 1, mailbox.VL_RING + 1 do list[i] = string.format("%032x", i) end
  assert(p:on_vl({ c = list, s = 9 }))
  p:in_order(fn, { k = 2 })
  assert(#got == 1 and #p.inbox == mailbox.VL_RING + 2, "behind the cable's commands")
  local function consume() p.box:set_u8("VL_IN_TAIL", p.box:u8("VL_IN_HEAD")) end
  p:pump(false, false)
  assert(#got == 1 and p.box:vl_in_space() == 0 and #p.inbox == 2, "cable queue full: waits")
  consume()
  p:pump(false, false)
  assert(#got == 1 and p.box:vl_in_space() == mailbox.VL_RING - 1 and #p.inbox == 1, "the last command goes in; the message waits for the game to pick it up")
  consume()
  p:pump(false, false)
  assert(#got == 2 and got[2] == 2 and #p.inbox == 0, "queue empty: it is applied")
  p.o.id = 0
  assert(p:on_vl({ c = { list[1] }, s = 9 }))
  p:in_order(fn, { k = 3 })
  assert(#got == 3, "the master does not wait")
  p.inbox = {}
  p.box:set_u8("VL_ACTIVE", 1)
  assert(p:on_vl({ c = { list[1], list[2] }, s = 9 }) and #p.inbox == 0 and p.box:vl_in_space() == mailbox.VL_RING - 2,
    "with the cable in place, queued as soon as it arrives")
end

-- The partner's item use ("iu") lands while this player has the bag or the party menu open, which holds the party in
-- battle order (own Pokémon first) until it closes: each of the partner's Pokémon is written where it is now, by personality.
function T.item_use_in_menu()
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local env = { mem = F.mem() }
  local save = { money = function() return 0 end, bag_raw = function() return nil end }
  local p = pair.new(env, function() end, save)
  p:begin({ id = 1, role = 0, a = 1, b = 2, lone = false, keep_b = true, tids = { [0] = 1, [1] = 2 }, sid = 4 })
  p.state = "battle"
  local hex = function(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
  local function put(list) for i, m in ipairs(list) do for k = 1, 100 do env.mem.write8(A.gPlayerParty + (i - 1) * 100 + k - 1, m:byte(k)) end end end
  local function slot(i) return env.mem.readRange(A.gPlayerParty + i * 100, 100) end
  local mine, theirs, healed = mon(0x1111, 2, 280, 100, 25), mon(0x2222, 1, 277, 100, 25), mon(0x2222, 1, 277, 100, 45)
  local msg = { t = "iu", s = 4, base = 0, p = hex(healed .. EMPTY .. EMPTY), st = {}, ip = {} }
  -- in the menu: the slave's own first, the partner's second
  env.mem.write32(A.gMain + 4, 0x08195285)
  put({ mine, theirs, EMPTY, EMPTY, EMPTY, EMPTY })
  p:on_iu(msg)
  assert(slot(0) == mine and slot(1) == healed and slot(2) == EMPTY and slot(3) == EMPTY, "by personality, empties nowhere")
  -- a personality of 0 names nobody: it goes nowhere, or two different Pokémon with it would be taken for one
  local zero, other = mon(0, 0, 283, 100, 25), mon(0, 0, 278, 100, 25)
  put({ zero, theirs, EMPTY, EMPTY, EMPTY, EMPTY })
  p:on_iu({ t = "iu", s = 4, base = 0, p = hex(other .. EMPTY .. EMPTY), st = {}, ip = {} })
  assert(slot(0) == zero and slot(1) == theirs, "personality 0: nowhere")
  -- in the battle: by position, as before
  env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
  put({ theirs, EMPTY, EMPTY, mine, EMPTY, EMPTY })
  p:on_iu(msg)
  assert(slot(0) == healed and slot(3) == mine and p.items_recv == 3)
end

-- Two games of one pair battle, their messages kept in a list: the party of six in each, both in the battle, with `own` and `partner`
-- (A's Pokémon in 0-2, B's in 3-5) on the field.
local function two_games(party)
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local save = { money = function() return 0 end, bag_raw = function() return nil end }
  local g = {}
  for id = 0, 1 do
    local env, sent = { mem = F.mem() }, {}
    local p = pair.new(env, function(msg) sent[#sent + 1] = msg end, save)
    p:begin({ id = id, role = 0, a = 1, b = 2, lone = false, keep_b = true, tids = { [0] = 1, [1] = 2 }, sid = 4 })
    p.state = "battle"
    local e = { p = p, sent = sent, m = env.mem }
    function e.put(i, one) pair.write_party_at(e.m, A.gPlayerParty + i * 100, one) end
    function e.at(i) return e.m.readRange(A.gPlayerParty + i * 100, 100) end
    function e.hp(i) return (string.unpack("<I2", e.at(i), 87)) end
    function e.bm(b, off) return e.m.read16(A.gBattleMons + b * pair.BM_BYTES + off) end
    function e.main() e.m.write32(A.gMain + 4, A.BattleMainCB2 | 1); p:watch_items() end
    function e.menu() e.m.write32(A.gMain + 4, 0x08195285); p:watch_items() end
    for i = 1, 6 do e.put(i - 1, party[i]) end
    e.m.write16(A.gBattlerPartyIndexes, 0); e.m.write16(A.gBattlerPartyIndexes + 4, 3)
    e.main()
    g[id == 0 and "a" or "b"] = e
  end
  return g.a, g.b, A
end
-- the same Pokémon with another HP, status and PP (max HP 200)
local function hurt(one, hp, status, pp)
  one = one:sub(1, 80) .. string.pack("<I4", status or 0) .. one:sub(85, 86) .. string.pack("<I2I2", hp, 200) .. one:sub(91)
  local lib = require("lib.mon")
  return pp and lib.pack(one, string.unpack("<I4", one), string.unpack("<I4", one, 5), lib.with_pp(lib.subs(one), pp)) or one
end

-- A Revive on the partner's Pokémon that fainted on the field: it was up only in the game of whoever used it, and lost if that was the guest
function T.revive_on_the_partner_reaches_its_game()
  local x, y = mon(0x1111, 1, 277, 100, 25), mon(0x2222, 2, 283, 100, 25)
  for _, who in ipairs({ "a", "b" }) do
    local down, up = who == "a" and 3 or 0, who == "a" and 0 or 3
    local party = { hurt(x, 100), EMPTY, EMPTY, hurt(y, 100), EMPTY, EMPTY }
    party[down + 1] = hurt(party[down + 1], 0, 0)
    local a, b, A = two_games(party)
    local user, owner = who == "a" and a or b, who == "a" and b or a
    local bit = who == "a" and 4 or 1
    owner.m.write8(A.gAbsentBattlerFlags, bit)
    owner.p.down_said = true
    user.menu()
    user.put(down, hurt(party[down + 1], 100))
    user.main()
    local msg = user.sent[#user.sent]
    assert(msg and msg.t == "iu" and #msg.o == 1 and msg.o[1].i == down and msg.o[1].h == 100, "the partner's Pokemon goes in the message")
    owner.p:on_iu(msg)
    assert(owner.hp(down) == 100 and owner.hp(up) == 100, "up in its owner's game too")
    assert(owner.bm(bit == 4 and 2 or 0, 0x28) == 100, "and in its battler")
    assert(owner.m.read8(A.gAbsentBattlerFlags) == 0 and not owner.p.down_said, "it is on the field again")
    -- the battle is drawn again, and no command of the cable goes in until the screen is whole
    -- (from step 4 on: the ones before make the windows again and, with the battle's own still there, the game never gets past them)
    local N = require("lib.names")
    local step = N("gBattleScripting") + 0x21
    assert(owner.m.read32(A.gMain + 4) == N("ResetSpriteData"), "the old sprites go first")
    owner.p.frame = owner.p.frame + 2
    owner.p:_draw_battle()
    assert(owner.m.read32(A.gMain + 4) == N("CB2_ReshowBattleScreenAfterMenu"), "the game draws its screen again")
    assert(owner.m.read8(step) == 4 and owner.m.read8(step + 1) == 0, "from the sprites on")
    owner.p.inbox = { string.rep("\1", 16) }
    owner.p:feed()
    assert(#owner.p.inbox == 1, "the cable waits")
    local n = #owner.sent
    owner.p:watch_items()
    owner.main()
    owner.p:feed()
    assert(#owner.p.inbox == 0 and #owner.sent == n, "and goes on; nothing is sent back")
  end
end

-- An X Attack from the guest's bag while it commands the host's Pokémon: spent for nothing if the game running the battle is not told
function T.x_item_on_the_partners_pokemon_reaches_the_battle()
  local one = function(id, sp) return hurt(mon(id, id & 3, sp, 100, 25), 100) end
  local a, b, A = two_games({ one(0x1111, 277), one(0x1112, 278), EMPTY, one(0x2221, 283), one(0x2222, 284), EMPTY })
  local STAGE = (require("data.symbols").const.BM_STAGES or 0x18) + 1
  for _, g in ipairs({ a, b }) do -- each one has the other's out
    g.m.write16(A.gBattlerPartyIndexes, 4); g.m.write16(A.gBattlerPartyIndexes + 4, 1)
    for id = 0, 2, 2 do g.m.write8(A.gBattleMons + id * pair.BM_BYTES + STAGE, 6) end
    g.main()
  end
  b.menu()
  b.m.write8(A.gBattleMons + 2 * pair.BM_BYTES + STAGE, 7)
  b.main()
  local msg = b.sent[#b.sent]
  assert(msg and msg.t == "iu" and #msg.st == 1 and msg.st[1].b == 2, "the guest's X Attack is told")
  a.p:on_iu(msg)
  assert(a.m.read8(A.gBattleMons + 2 * pair.BM_BYTES + STAGE) == 7, "one stage up where the battle runs")
  assert(a.m.read8(A.gBattleMons + STAGE) == 6, "and only there")
end

function T.medicine_on_the_partner_keeps_the_rest()
  local x, y = mon(0x1111, 1, 277, 100, 25), mon(0x2222, 2, 283, 100, 25)
  local lib = require("lib.mon")
  local a, b, A = two_games({ hurt(x, 100), EMPTY, EMPTY, hurt(y, 190, 8, 0x05050505), EMPTY, EMPTY })
  a.put(3, hurt(mon(0x2222, 2, 283, 90, 25), 190, 8, 0x05050505)) -- A's copy has older experience
  a.menu()
  a.put(3, hurt(mon(0x2222, 2, 283, 90, 25), 200, 0, 0x0505050F))
  a.main()
  local msg = a.sent[#a.sent]
  b.p:on_iu(msg)
  assert(b.at(3) == hurt(y, 200, 0, 0x0505050F), "HP, status and PP; its experience stays")
  assert(lib.valid(b.at(3)), "and its checksum is right")
  assert(b.m.read32(A.gMain + 4) == A.BattleMainCB2 | 1, "it was standing: nothing to draw again")
  -- what makes no sense does nothing
  local was = b.at(3)
  for _, o in ipairs({ { 1 }, { { i = 0, id = msg.o[1].id, h = 1, s = 0, pp = { 0, 0, 0, 0 } } }, { { i = 3, id = "00", h = 1, s = 0, pp = { 0, 0, 0, 0 } } },
    { { i = 3, id = msg.o[1].id, h = -5, s = 0, pp = { 0, 0, 0, 0 } } }, { { i = 3, id = msg.o[1].id, h = 1, s = 0, pp = { 0 } } }, "x" }) do
    msg.o = o
    b.p:on_iu(msg)
    assert(b.at(3) == was)
  end
end

-- Both players use a medicine at once: what the partner did reaches this one with the menu open, and neither takes the other's back
function T.medicines_that_cross_on_the_way()
  local x, y = mon(0x1111, 1, 277, 100, 25), mon(0x2222, 2, 283, 100, 25)
  local a, b = two_games({ hurt(x, 100), EMPTY, EMPTY, hurt(y, 100), EMPTY, EMPTY })
  a.menu(); b.menu()
  a.put(3, hurt(y, 120)); b.put(3, hurt(y, 150)) -- A heals B's by 20, B heals its own by 50
  a.main()
  b.main()
  local from_a, from_b = a.sent[#a.sent], b.sent[#b.sent]
  a.p:on_iu(from_b); b.p:on_iu(from_a)
  assert(a.hp(3) == 170 and b.hp(3) == 170, a.hp(3) .. " " .. b.hp(3))
  -- it lands with this player's own menu open: not taken for this player's doing when it closes
  b.menu()
  a.menu(); a.put(3, hurt(y, 190)); a.main()
  b.p:on_iu(a.sent[#a.sent])
  local n = #b.sent
  b.main()
  assert(b.hp(3) == 190 and #b.sent == n, "the menu closes with nothing used")
end

-- The partner's own item arrives when this player's medicine has worked but its menu is still open (the text of the party screen, one or
-- two seconds): the medicine is told only when the menu closes, and the partner's copy took it back before that, spent for nothing
function T.partner_item_lands_before_the_menu_closes()
  local x, y, z = mon(0x1111, 1, 277, 100, 25), mon(0x2222, 2, 283, 100, 25), mon(0x3333, 2, 284, 100, 25)
  for _, screen in ipairs({ "party", "back" }) do
    local a, b, A = two_games({ hurt(x, 100), EMPTY, EMPTY, hurt(y, 0), hurt(z, 100), EMPTY })
    a.menu(); b.menu()
    a.put(3, hurt(y, 100)) -- A's Revive on B's first
    b.put(4, hurt(z, 150)) -- B's Potion on its own second
    b.main()
    if screen == "back" then a.m.write32(A.gMain + 4, A.BattleMainCB2 | 1) end -- closed, and this frame's pump not run yet
    a.p:on_iu(b.sent[#b.sent])
    assert(a.hp(3) == 100 and a.hp(4) == 150, "both medicines in the user's game: " .. a.hp(3) .. " " .. a.hp(4))
    a.main()
    local msg = a.sent[#a.sent]
    assert(msg and msg.o and #msg.o == 1 and msg.o[1].h == 100, "and only this player's is told")
    b.p:on_iu(msg)
    assert(b.hp(3) == 100 and b.hp(4) == 150, "both in the owner's: " .. b.hp(3) .. " " .. b.hp(4))
  end
end

-- A transformed Pokemon (or one that used Mimic) has moves that are not its party's: their PP are the battle's and an item leaves them
function T.item_leaves_the_pp_of_copied_moves()
  local x, y = mon(0x1111, 1, 277, 100, 25), mon(0x2222, 2, 132, 100, 25)
  local lib = require("lib.mon")
  local own = lib.moves(hurt(y, 100, 0, 0x0000000A))
  for _, who in ipairs({ "partner's", "its owner's" }) do
    local a, b, A = two_games({ hurt(x, 100), EMPTY, EMPTY, hurt(y, 100, 0, 0x0000000A), EMPTY, EMPTY })
    local user, other = a, b
    if who == "its owner's" then user, other = b, a end
    local bm = A.gBattleMons + 2 * pair.BM_BYTES
    for i = 0, 3 do other.m.write16(bm + 0x0C + 2 * i, own[i + 1] ~ 0x20); other.m.write8(bm + 0x24 + i, 5) end
    user.menu(); user.put(3, hurt(y, 120, 0, 0x0000000A)); user.main()
    other.p:on_iu(user.sent[#user.sent])
    assert(other.hp(3) == 120 and other.bm(2, 0x28) == 120, "the HP")
    for i = 0, 3 do assert(other.m.read8(bm + 0x24 + i) == 5, who .. " item: the copied moves keep their PP") end
  end
end

-- Both use an Ether on the same move at once: together they pass what the move can have
function T.ethers_that_cross_stop_at_the_most()
  local x, y = mon(0x1111, 1, 277, 100, 25), mon(0x2222, 2, 283, 100, 25)
  local lib = require("lib.mon")
  local s = lib.subs(y)
  s.A = string.pack("<I2I2I2I2", 63, 63, 63, 63) .. s.A:sub(9)
  y = lib.pack(y, 0x2222, 2, s)
  local a, b = two_games({ hurt(x, 100), EMPTY, EMPTY, hurt(y, 100, 0, 0x05050500), EMPTY, EMPTY })
  for _, e in ipairs({ a, b }) do e.m.write8(require("lib.names")("gBattleMoves") + 63 * 12 + 4, 5) end -- 5 PP, with no PP Up
  a.menu(); b.menu()
  a.put(3, hurt(y, 100, 0, 0x05050505)); b.put(3, hurt(y, 100, 0, 0x05050505))
  a.main(); b.main()
  local from_a, from_b = a.sent[#a.sent], b.sent[#b.sent]
  a.p:on_iu(from_b); b.p:on_iu(from_a)
  assert(lib.pp(a.at(3)) == 0x05050505 and lib.pp(b.at(3)) == 0x05050505, string.format("%08x %08x", lib.pp(a.at(3)), lib.pp(b.at(3))))
end

-- With the last Pokemon chosen for in turns (last_mon_turns) a player with none standing has the bag, and revives its own: the partner's
-- game had it up in the party and absent from the field for the rest of the battle
function T.own_revive_with_none_standing_reaches_the_partner()
  local x, y = mon(0x1111, 1, 277, 100, 25), mon(0x2222, 2, 283, 100, 25)
  local a, b, A = two_games({ hurt(x, 100), EMPTY, EMPTY, hurt(y, 0), EMPTY, EMPTY })
  b.menu(); b.put(3, hurt(y, 100)); b.main() -- (A's flags say nothing: the joined game does not keep them)
  a.p:on_iu(b.sent[#b.sent])
  assert(a.hp(3) == 100 and a.bm(2, 0x28) == 100)
  assert(a.m.read32(A.gMain + 4) == require("lib.names")("ResetSpriteData"), "and drawn")
  a.p.frame = a.p.frame + 1; a.p:_draw_battle()
  assert(a.m.read32(A.gMain + 4) == require("lib.names")("ResetSpriteData"), "the message came before this frame's turn: not run yet")
  a.p.frame = a.p.frame + 1; a.p:_draw_battle()
  assert(a.m.read32(A.gMain + 4) == require("lib.names")("CB2_ReshowBattleScreenAfterMenu"), "drawn once the old sprites are gone")
end

-- No item is used in the Final Duel, where the six are this player's own: a message that says so writes nothing
function T.no_item_message_in_a_duel()
  local x, y = mon(0x1111, 1, 277, 100, 25), mon(0x2222, 1, 283, 100, 25)
  local a, b = two_games({ hurt(x, 100), EMPTY, EMPTY, hurt(y, 100), EMPTY, EMPTY })
  a.p.o.duel = 1
  b.menu(); b.put(3, hurt(y, 1)); b.main()
  a.p:on_iu(b.sent[#b.sent])
  assert(a.hp(3) == 100)
end

-- Ninjask and its Shedinja, both the partner's: an item used in the menu reaches each in its own slot
function T.item_use_in_menu_with_ninjask_and_its_shedinja()
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local env = { mem = F.mem() }
  local save = { money = function() return 0 end, bag_raw = function() return nil end }
  local p = pair.new(env, function() end, save)
  p:begin({ id = 1, role = 0, a = 1, b = 2, lone = false, keep_b = true, tids = { [0] = 1, [1] = 2 }, sid = 4 })
  p.state = "battle"
  local hex = function(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
  local function slot(i) return env.mem.readRange(A.gPlayerParty + i * 100, 100) end
  local mine, ninjask, shedinja = mon(0x1111, 2, 280, 100, 25), mon(0x2222, 1, 302, 100, 25), mon(0x2222, 1, 303, 100, 1)
  local healed = mon(0x2222, 1, 302, 100, 45)
  env.mem.write32(A.gMain + 4, 0x08195285)
  for i, x in ipairs({ mine, shedinja, ninjask, EMPTY, EMPTY, EMPTY }) do
    for k = 1, 100 do env.mem.write8(A.gPlayerParty + (i - 1) * 100 + k - 1, x:byte(k)) end
  end
  p:on_iu({ t = "iu", s = 4, base = 0, p = hex(healed .. shedinja .. EMPTY), st = {}, ip = {} })
  assert(slot(0) == mine and slot(1) == shedinja and slot(2) == healed, "each in its own slot")
  assert(pair.slot_of(mine .. shedinja .. ninjask .. EMPTY .. EMPTY .. EMPTY, ninjask, 2) == 3, "told apart when looked for")
end

-- One of our own commands that does not come back over the cable (bits 28-31) for 10 s in a row is a stuck battle: warn once.
function T.stuck_battle()
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local env = { mem = F.mem() }
  local save = { money = function() return 0 end, bag_raw = function() return nil end }
  local p = pair.new(env, function() end, save)
  p:begin({ id = 0, role = 0, a = 1, b = 2, lone = false, keep_b = true, tids = { [0] = 1, [1] = 2 }, sid = 1 })
  p.state = "battle"
  -- waiting for the partner (player 1) to finish battler 0: counted by heartbeats, and only with the cable still
  env.mem.write32(A.gBattleControllerExecFlags, 0x00000011)
  local n = pair.STUCK_FRAMES // 30
  local function beats(k, msg) local h = 0 for _ = 1, k do if p:on_pk(msg, 30) then h = h + 1 end end return h end
  assert(beats(n * 2, { t = "pk", s = 2, x = 0 }) == 0, "heartbeat from another session")
  assert(beats(n * 2, { t = "pk", s = 1, x = 1 }) == 0, "the partner is running it (a menu): not stuck")
  assert(beats(n * 2, { t = "pk", s = 1 }) == 0, "heartbeat without bits")
  assert(beats(n - 1, { t = "pk", s = 1, x = 4 }) == 0, "not yet")
  env.mem.write32(require("lib.mailbox").ADDR + require("lib.mailbox").OFF.VL_RECV, 7) -- the cable moves: starts over
  assert(beats(n, { t = "pk", s = 1, x = 4 }) == 0, "the cable moved")
  assert(beats(n, { t = "pk", s = 1, x = 4 }) == 1, "the partner is not running battler 0, which is awaited")
  assert(beats(n, { t = "pk", s = 1, x = 4 }) == 0, "only once")
  local k = p:keepalive()
  assert(k.t == "pk" and k.s == 1 and k.x == 1, "the heartbeat carries our own bits")
  p.state = "select"
  assert(p:keepalive().x == nil)
end

-- Battle lock: the partner's game ended its pair battle with 0 link commands (its Pair is
-- idle again) while ours stays in "battle". Its heartbeat then carries no session ("pk" without `s`), which on_pk used to ignore
-- as "from another session", so nothing ever cancelled our side: locked for good, the partner is connected so no 10 s silence either.
function T.stuck_battle_partner_gone()
  local F = require("test.fake")
  local env = { mem = F.mem() }
  local save = { money = function() return 0 end, bag_raw = function() return nil end }
  local p = pair.new(env, function() end, save)
  p:begin({ id = 0, role = 0, a = 1, b = 2, lone = false, keep_b = true, tids = { [0] = 1, [1] = 2 }, sid = 1 })
  p.state = "battle"
  local n = pair.STUCK_FRAMES // 30
  local function beats(k, msg) local h = 0 for _ = 1, k do if p:on_pk(msg, 30) then h = h + 1 end end return h end
  assert(beats(n - 1, { t = "pk" }) == 0, "not yet")
  assert(beats(1, { t = "pk", s = 1, x = 0 }) == 0, "a heartbeat from the battle starts the count over")
  assert(beats(n - 1, { t = "pk" }) == 0, "not yet, after the reset")
  assert(beats(1, { t = "pk" }) == 1, "10 s of heartbeats from a partner that is not in the battle: stuck")
  assert(beats(n, { t = "pk" }) == 0, "only once")
end

-- The empty opponent of a lone trainer with one Pokémon: kept invisible from the intro, absent only from the first menu on
function T.no_foe()
  local A = require("data.symbols").addr
  local env = { mem = require("test.fake").mem() }
  local m = env.mem
  local p = pair.new(env, function() end, {})
  p.state, p.o = "battle", { lone = true }
  local function sprite(id) return A.gSprites + id * 0x44 end
  local function hidden(id) return m.read8(sprite(id) + 0x3E) & 4 ~= 0 end
  for _, b in ipairs({ 1, 3 }) do
    local other = b ~ 2
    for i = 0, 5 do m.write8(A.gEnemyParty + i * pair.MON_BYTES + 84, 0) end
    m.write16(A.gBattlerPartyIndexes + 2 * other, 0)
    m.write16(A.gBattlerPartyIndexes + 2 * b, 3)
    m.write8(A.gEnemyParty + 84, 5)
    m.write8(A.gAbsentBattlerFlags, 0)
    m.write8(A.gBattlerSpriteIds + b, 7)
    m.write8(sprite(7) + 0x3E, 1)
    m.write16(sprite(7) + 0x2E, 2) -- the trainer's picture still sliding in: not the battler's sprite
    m.write16(sprite(7) + 0x20, 0)
    p:_no_foe_tick()
    assert(not hidden(7) and m.read16(sprite(7) + 0x20) == 0, "the trainer's picture stays")
    m.write16(sprite(7) + 0x2E, b)
    m.write16(sprite(7) + 0x32, 0)
    m.write32(A.gBattleMainFunc, 0)
    p:_no_foe_tick()
    assert(m.read16(sprite(7) + 0x20) == 304 and not hidden(7), "off the screen, its invisible bit untouched")
    assert(m.read8(A.gAbsentBattlerFlags) == 0, "not yet absent in the intro")
    m.write32(A.gBattleMainFunc, A.HandleTurnActionSelectionState | 1)
    m.write16(A.gBattleMons + other * pair.BM_BYTES, 277)
    m.write16(A.gBattleMons + b * pair.BM_BYTES, 0)
    p:_no_foe_tick()
    assert(m.read8(A.gAbsentBattlerFlags) == 1 << b, "absent from the first menu on")
  end
end

-- The battle's text: a page starts its count at Emerald's length, and a new press of A or B ends it; nothing else is touched
function T.page_wait()
  local m = require("test.fake").mem()
  local p = pair.new({ mem = m }, function() end, {})
  local A, P = require("data.symbols").addr, require("lib.names")("sTextPrinters")
  local WAITED, STATE, KEYS = P + 0x16, P + 0x1C, A.gMain + 0x2C
  local last = A.gQuestLogState and 120 or 49
  local function tick(n, keys) m.write8(WAITED, n); m.write16(KEYS, keys or 0); p:_page_tick(); return m.read8(WAITED) end
  m.write8(P + 0x1B, 1)
  m.write8(STATE, 1)
  assert(tick(0) == 0, "not in a battle: untouched")
  p.state = "battle"
  for st = 1, 3 do
    m.write8(STATE, st)
    assert(tick(0) == last - 49, "a page starts 49 counts from its end")
    assert(tick(last - 20) == last - 20, "a count under way goes on by itself")
    assert(tick(last - 20, 1) == last and tick(last - 20, 1) == last - 20, "a new press ends it, a held key does not")
    assert(tick(last - 20, 3) == last and tick(last - 20) == last - 20, "B too")
    assert(tick(last - 20, 0x40) == last - 20, "no other key")
    assert(tick(last) == last, "never past the end")
  end
  for _, st in ipairs({ 0, 4, 5, 6 }) do
    m.write8(STATE, st)
    assert(tick(0, 1) == 0 and tick(0) == 0, "typing, scrolling, a sound or a pause: untouched")
  end
  m.write8(STATE, 1)
  m.write8(P + 0x1B, 0)
  assert(tick(0, 1) == 0, "no text being printed")
end

-- The battle's sending task: the 100 frames it counts before its first block, for the other side of a real cable, end at once where
-- the cable carries whole blocks; only once the players are in, as without them it would go to a wait for four that never ends
function T.the_cable_starts_sending_at_once()
  local m = require("test.fake").mem()
  local p = pair.new({ mem = m }, function() end, {})
  local A = require("data.symbols").addr
  local send, recv = A.gTasks + 2 * 0x28, A.gTasks + 3 * 0x28
  local COUNT, STATE, PAUSE = send + 8 + 10 * 2, send + 8 + 11 * 2, send + 8 + 13 * 2
  m.write8(send + 4, 1)
  m.write8(recv + 4, 1)
  m.write8(recv + 5, 2)
  m.write32(recv, A.Task_HandleCopyReceivedLinkBuffersData | 1)
  local function tick(state, players)
    m.write16(COUNT, 80); m.write16(STATE, state); m.write16(PAUSE, 4); m.write8(A.gReceivedRemoteLinkPlayers, players)
    p:_cable_tick()
    return m.read16(COUNT), m.read16(PAUSE)
  end
  assert(tick(1, 1) == 80, "not in a battle: untouched")
  p.state = "battle"
  local own = rawget(A, "LinkMain2")
  rawset(A, "LinkMain2", nil)
  assert(tick(1, 1) == 80, "a cable of one command a frame: the start takes longer than the count anyway")
  rawset(A, "LinkMain2", 0x08009AB0)
  assert(tick(1, 1) == 1, "the next frame is the last of the count")
  assert(tick(1, 0) == 80, "the players are not in: untouched")
  assert(tick(0, 1) == 80 and tick(2, 1) == 80 and tick(4, 1) == 80, "no other state")
  local count, pause = tick(3, 1)
  assert(count == 80 and pause == 0, "between two blocks: the pause only")
  rawset(A, "LinkMain2", own)
end

-- Pair wild battle. No menu (the first 3 standing), the two wild Pokémon and the party sizes into the mailbox, no prize,
-- the caught one for whoever threw it, and evolution only for our own that levelled up on winning.
-- The partner may be on a Pokemon Center's ground floor: the game's wireless task there must have ended before the battle starts
function T.union_room_ends_first()
  local A = require("data.symbols").addr
  local env = { mem = require("test.fake").mem() }
  local m, U = env.mem, pair.UNION_ROOM
  local p = pair.new(env, function() end, {})
  assert(p:end_union_room() == true, "no such task: nothing to wait for")
  local task, room = A.gTasks + 5 * 0x28, 0x02010000
  m.write32(task, A.Task_InitUnionRoom | 1)
  assert(p:end_union_room() == true, "a slot that is not active does not count")
  m.write8(task + 4, 1)
  m.write32(A.sWirelessLinkMain, room)
  for s = 0, U.LISTENING - 1 do
    m.write8(room + U.STATE, s)
    assert(p:end_union_room() == false and m.read8(room + U.STATE) == s, "still starting: waits, touches nothing")
  end
  m.write8(room + U.STATE, U.LISTENING)
  assert(p:end_union_room() == false and m.read8(room + U.STATE) == U.CLOSE, "listening: asked to close")
  assert(p:end_union_room() == false and m.read8(room + U.STATE) == U.CLOSE, "the game has not closed it yet")
  m.write8(task + 4, 0)
  assert(p:end_union_room() == true, "gone: the battle may start")
end

-- Emerald's parade of both parties is left out only when the partner's "ps" says its build does it too
function T.parade_left_out_only_with_np()
  local F = require("test.fake")
  local A = require("data.symbols").addr
  for np, want in pairs({ [0] = 0, [1] = 1 }) do
    local env = { mem = F.mem() }
    local p = pair.new(env, function() end, { money = function() return 0 end, bag_raw = function() return nil end,
      var = function() return 0 end })
    for i = 1, 3 do local m = mon(i, 1, 277, 100); for k = 1, 100 do env.mem.write8(A.gPlayerParty + (i - 1) * 100 + k - 1, m:byte(k)) end end
    env.mem.write8(A.gPlayerPartyCount, 3)
    local hex = string.rep("00", 100)
    p:begin({ id = 1, role = 0, a = 0, b = 0, tids = { [0] = 1, [1] = 2 }, sid = 3, wild = true, wa = hex, wb = hex })
    p:pump(true, true)
    p.box:set_u8("PB_NOSHOW", 1 - want) -- left over from the battle before
    p:on_ps({ sel = { 1, 2, 3 }, sp = { 1, 2, 3 }, n = 3, s = 3, np = np == 1 and 1 or nil })
    p:pump(true, true)
    assert(p.state == "starting" and p.box:u8("PB_NOSHOW") == want, "np " .. np .. " -> " .. p.box:u8("PB_NOSHOW"))
  end
end

function T.wild_flow()
  local F = require("test.fake")
  local mailbox = require("lib.mailbox")
  local A = require("data.symbols").addr
  local env, sent = { mem = F.mem() }, {}
  local money = 500
  local stats = {}
  local save = { money = function() return money end, set_money = function(_, v) money = v end, bag_raw = function() return nil end,
    var = function() return 0 end,
    add_stat = function(_, id, d) stats[id] = (stats[id] or 0) + d end }
  local p = pair.new(env, function(m) sent[#sent + 1] = m end, save)
  local function lvl(m, l) return m:sub(1, 84) .. string.char(l) .. m:sub(86) end
  local party = { lvl(mon(1, 1, 277, 100), 5), mon(2, 1, 280, 100, 0), lvl(mon(3, 1, 283, 100), 5), mon(4, 1, 252, 100), mon(5, 1, 255, 100), EMPTY }
  for i, m in ipairs(party) do for k = 1, 100 do env.mem.write8(A.gPlayerParty + (i - 1) * 100 + k - 1, m:byte(k)) end end
  env.mem.write8(A.gPlayerPartyCount, 5)
  env.mem.write8(A.gWirelessCommType, 1) -- left by the title menu's adapter check
  local wa, wb = mon(9, 7, 261, 50), mon(10, 7, 263, 50)
  local hex = function(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
  p:begin({ id = 1, role = 0, a = 0, b = 0, lone = false, keep_b = false, tids = { [0] = 1, [1] = 2 }, sid = 3, wild = true,
    wa = hex(wa), wb = hex(wb) })
  p:pump(true, true)
  assert(p.state == "ready" and table.concat(p.sel, ",") == "1,3,4", "no menu: the first three standing")
  assert(sent[1].t == "ps" and sent[1].n == 5 and p.box:idle())
  assert(sent[1].r == nil, "the slave sends no rules")
  p:on_ps({ sel = { 1, 2, 3 }, sp = { 1, 2, 3 }, n = 6, s = 3, r = { capture = "one", exp = "half", free_mode = 7 } })
  p:pump(true, true)
  local box = p.box
  assert(p.state == "starting" and box:u8("PB_WILD") == 1 and box:u8("PB_ROLE") == 0)
  assert(sent[1].np == 1, "this build says it can leave the parade out")
  assert(sent[1].lm == 1, "and that it can send out the partner's reserves")
  assert(box:u8("PB_NOSHOW") == 0, "a partner that says nothing (an earlier build) parades, so this game does too")
  assert(env.mem.read8(A.gWirelessCommType) == 0, "the battle opens the cable link, never the wireless one")
  assert(box:u8("RULES") == 19 and p.active_rules.free_mode == false, "adopts the master's rules; a value of another type does not count")
  assert(box:u8("PARTY_N_A") == 6 and box:u8("PARTY_N_B") == 5, "the slave is B")
  assert(env.mem.readRange(mailbox.ADDR + mailbox.OFF.WILD_B, 100) == wb)
  p:pump(false, false)
  assert(p.state == "battle")
  -- box texts: the master's arrive ("ct") and are left for the Thumb code
  p:on_ct({ s = 3, c = 3, str1 = string.rep("bb", 10), str2 = string.rep("cc", 11), str3 = string.rep("dd", 10) })
  assert(box:u8("CATCH_STR_IN") == 1 and box:u8("CATCH_STR_C") == 3 and env.mem.read8(mailbox.ADDR + mailbox.OFF.STR2 + 10) == 0xcc)
  -- this game's (B threw, party full) go out once and without touching CATCH_STR_IN (it is the slave)
  box:set_u8("CATCH_STR_IN", 0); box:set_u8("CATCH_READY", 1)
  sent = {}
  p:pump(false, false)
  local ct
  for _, m in ipairs(sent) do if m.t == "ct" then ct = m end end
  assert(ct and ct.str1 == string.rep("bb", 10) and box:u8("CATCH_READY") == 2 and box:u8("CATCH_STR_IN") == 0)
  -- B (this game) catches; our first Pokémon levels up (slot 3 of the battle)
  local caught = mon(9, 2, 261, 50)
  for k = 1, 100 do env.mem.write8(A.gEnemyParty + k - 1, caught:byte(k)) end
  box:set_u8("CATCH_WHO", 2)
  env.mem.write8(A.gBattleOutcome, pair.OUTCOME.CAUGHT)
  local fought = pair.arrange(table.concat(party), p.sel) -- the party the stub leaves in the battle: the slave's in 3-5
  for k = 1, 300 do env.mem.write8(A.gPlayerParty + 300 + k - 1, fought:byte(k)) end
  env.mem.write8(A.gPlayerParty + 3 * 100 + 84, 6)
  p:pump(true, false)
  assert(p.state == "merge" and p.catch == caught and p.r.wild and p.r.catch_who == 2 and money == 500, "no prize")
  assert(stats[7] == 1 and stats[8] == 1 and stats[9] == nil and stats[11] == 1, "stats: wild battle and B's catch on B")
  p:merge()
  assert(p.state == "give" and #p.evo == 0, "caught: not a victory, no evolution")
  p.r.outcome = pair.OUTCOME.WON
  p:merge()
  assert(#p.evo == 1 and pair.next_evo(env.mem, p.evo) == 0, "slot 0 of our own party levelled up")
  assert(p.pickup and p.r.payday == 0, "on winning: Pickup; no Pay Day")
  p.partner_pd, p.amulet = 101, true
  p:merge()
  assert(p.r.payday == 100 and money == 600, "Pay Day: half the master's, double with the Amulet Coin")
end

-- The master of a trio battle carries the reserve's Pokemon after its two (slot 2), the slave its other one (slot 5).
-- The choice waits for the reserve's `rm`; after the battle the master builds what goes back (`rb`): each lent copy as the battle
-- left it (the one with more experience of both games), the reserve's third of the prize and Pay Day, and the loss.
function T.trio_lend_master_flow()
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local hex = function(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
  for _, won in ipairs({ true, false }) do
    local env, sent = { mem = F.mem() }, {}
    local money = 1000
    local save = { money = function() return money end, set_money = function(_, v) money = v end, bag_raw = function() return nil end,
      var = function() return 0 end, flag = function() return 0 end, add_stat = function() end }
    local p = pair.new(env, function(m) sent[#sent + 1] = m end, save)
    local own = { mon(1, 1, 277, 100), mon(2, 1, 280, 100) }
    for i, m in ipairs(own) do for k = 1, 100 do env.mem.write8(A.gPlayerParty + (i - 1) * 100 + k - 1, m:byte(k)) end end
    env.mem.write8(A.gPlayerPartyCount, 2)
    local lent_a, lent_b = mon(9, 7, 252, 300), mon(10, 7, 255, 300)
    p:begin({ id = 0, role = 1, a = ROXANNE, b = MARC, lone = false, keep_b = true, tids = { [0] = 1, [1] = 2 }, sid = 5,
      pick = true, lend = true, lent = nil, lk = 77, rs = 2 })
    for _ = 1, 3 do p:pump(true, true) end
    assert(p.state == "select" and #sent == 0, "the choice waits for the reserve's Pokemon")
    p.lent = lent_a -- its `rm` (Coop:_lend_set)
    p:pump(true, true)
    assert(p.state == "ready" and env.mem.read8(A.gPlayerPartyCount) == 3, "the two chosen and the lent one")
    assert(env.mem.readRange(A.gPlayerParty + 200, 100) == lent_a, "the reserve's Pokemon in slot 2")
    assert(sent[1].t == "ps" and sent[1].lt == 1 and p:trio3(), "the master tells it carries one")
    p:on_ps({ sel = { 1, 2 }, sp = { 280, 283 }, n = 2, s = 5, lt = 1 })
    p:pump(true, true)
    assert(p.state == "starting")
    p:pump(false, false)
    assert(p.state == "battle")
    -- the Amulet Coin of a lent Pokemon on the field is the reserve's (lamulet); a fighter's own is the fighter's (amulet)
    -- (read from the party: the joined game's gBattleMons is empty)
    local function hold(slot, one) for k = 1, 100 do env.mem.write8(A.gPlayerParty + slot * 100 + k - 1, one:byte(k)) end end
    local coin = K.ITEM_AMULET_COIN << 16
    env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
    env.mem.write16(A.gBattlerPartyIndexes, 1) -- battler 0: the master's own second Pokemon, no coin
    env.mem.write16(A.gBattlerPartyIndexes + 4, 2) -- battler 2: the reserve's, holding one
    hold(2, mon(9, 7, 252 | coin, 300))
    p:watch_items()
    assert(p.lamulet and not p.amulet, "a coin on the lent Pokemon doubles the reserve's third, not the fighter's prize")
    hold(2, lent_a); hold(1, mon(2, 1, 280 | coin, 100))
    p.lamulet = false
    p:watch_items()
    assert(p.amulet and not p.lamulet, "a coin on the fighter's own Pokemon is the fighter's")
    hold(1, own[2])
    p.amulet = false
    -- the battle: both lent ones gained experience; the slave's game drove slot 5 (more there)
    local a_after, b_here, b_there = mon(9, 7, 252, 700), mon(10, 7, 255, 400), mon(10, 7, 255, 800)
    for k = 1, 100 do
      env.mem.write8(A.gPlayerParty + 200 + k - 1, a_after:byte(k))
      env.mem.write8(A.gPlayerParty + 500 + k - 1, b_here:byte(k))
    end
    env.mem.write8(A.gBattleOutcome, won and pair.OUTCOME.WON or pair.OUTCOME.LOST)
    p:pump(true, false)
    assert(p.state == "merge")
    local total = pair.prize_total(ROXANNE, MARC, false, nil, pair.top_level(table.concat(own) .. string.rep("\0", 400), 2))
    if won then
      assert(money == 1000 + pair.split3(total, 0), "the master's third of the prize")
    else
      assert(money == pair.loss_money(1000), "a loss: the master pays as in a pair battle")
    end
    local theirs = string.rep("\0", 500) .. b_there
    p:on_pm({ s = 5, p = hex(theirs) })
    p:pump(true, false)
    local b = p.lend_back
    assert(b and #b.mons == 2, "both lent ones go back")
    assert(b.mons[1] == hex(a_after) and b.mons[2] == hex(b_there), "each as the battle left it, the copy with more experience")
    assert(b.won == won and b.lost == not won and b.ml == 50)
    assert(b.share == (won and pair.split3(total, 2) or 0), "the reserve's third on a win, nothing on a loss")
    if won then
      p.partner_lamulet = true -- the slave's lent Pokemon went out with a coin (`pm` am)
      p:_lend_back()
      assert(p.lend_back.share == 2 * pair.split3(total, 2), "the reserve's third is doubled by its Amulet Coin")
    end
    assert(env.mem.readRange(A.gPlayerParty, 200) == table.concat(own) and env.mem.read8(A.gPlayerPartyCount) == 2,
      "the master's own party as before, without the lent one")
  end
end

-- Round 2: the caught one goes to the thrower with nothing else changed, and its shininess never changes.
function T.retrain_keeps_mon()
  local function check(pid, old, new)
    local m = mon(pid, old, 261, 1234)
    m = m:sub(1, 80) .. "\50" .. m:sub(82) -- something outside the substructures, which is not touched
    local r = pair.retrain(m, new, "ABCDEFG", 1)
    local s0, s1 = pair.mon_subs(m), pair.mon_subs(r)
    local pid1, otid1 = string.unpack("<I4I4", r)
    assert(pid1 == pid and r:sub(21, 27) == "ABCDEFG" and r:sub(81) == m:sub(81) and r:sub(9, 20) == m:sub(9, 20))
    assert(s1.G == s0.G and s1.A == s0.A and s1.E == s0.E and s1.M:sub(5) == s0.M:sub(5), "substructures intact")
    assert(string.unpack("<I2", s1.M, 3) >> 15 == 1, "trainer gender")
    local sum = 0
    for _, k in ipairs({ "G", "A", "E", "M" }) do for i = 1, 12, 2 do sum = sum + string.unpack("<I2", s1[k], i) end end
    assert(string.unpack("<I2", r, 29) == sum & 0xFFFF, "checksum")
    assert((pair.shiny_value(pid, otid1) < 8) == (pair.shiny_value(pid, old) < 8), "same shininess")
    assert(otid1 & 0xFFFF == new & 0xFFFF, "thrower's public id")
    assert(pair.mon_exp(r) == 1234)
    return otid1
  end
  local A, B = 0x1111AAAA, 0x2222BBBB
  -- shiny with A (value 0), B throws: it would not be with B's id, so the secret changes
  local hi = 0x1234
  local shinyA = (hi << 16) | ((A & 0xFFFF) ~ (A >> 16) ~ hi)
  local o = check(shinyA, A, B)
  assert(o ~= B and pair.shiny_value(shinyA, o) == 0)
  -- normal with A and shiny with B: it cannot change either
  local flipB = (hi << 16) | ((B & 0xFFFF) ~ (B >> 16) ~ hi)
  assert(pair.shiny_value(flipB, A) >= 8)
  o = check(flipB, A, B)
  assert(o ~= B and pair.shiny_value(flipB, o) >= 8)
  -- normal with both: the thrower's full id
  assert(check(0x89ABCDEF, A, B) == B)
end

function T.rules_encode()
  local rules = require("lib.rules")
  assert(rules.encode(rules.merge(nil)) == 16 and rules.merge(nil).capture == "free" and rules.merge(nil).exp == "original") -- 16: KS's last_mon_turns off
  assert(rules.encode(rules.merge({ capture = "one" })) == 17 and rules.encode(rules.merge({ exp = "half" })) == 18)
end


-- items "wild_only": against trainers the link's items mask stays original (the game's own "can't use items")
function T.items_mask_kept_when_asked()
  local F = require("test.fake")
  local expected = require("data.expected")
  local env = F.rom_env()
  for _, l in ipairs(expected.literals) do
    for k = 1, 4 do env.mem.write8(l[2] + k - 1, tonumber(l[3]:sub(k * 2 - 1, k * 2), 16)) end
  end
  local p = pair.new(env, function() end, { money = function() return 0 end, bag_raw = function() return nil end })
  local function now(name)
    for _, l in ipairs(expected.literals) do if l[1] == name then return pair.hex(env.mem.readRange(l[2], 4)) == l[3] end end
  end
  assert(p:patch_literals(true, { items_mask = true }) and not now("getexp_mask") and now("items_mask"))
  assert(p:patch_literals(true) and not now("items_mask"))
  assert(p:patch_literals(false) and now("getexp_mask") and now("items_mask"))
end

-- An evening of battles: only the newest result is read, and each holds its battle's rules, so the older ones are let go
function T.old_results_are_let_go()
  local p = pair.new({ mem = {} }, function() end, {})
  for i = 1, 3 do
    p.r = { outcome = i }
    assert(p:close().outcome == i)
  end
  assert(#p.results == 3 and p.results[3].outcome == 3, "the count and the newest result stay")
  assert(p.results[1] == false and p.results[2] == false, "older results are not held")
end

-- A save that counts what a battle's ending does to the player's money and statistics
local function counting_save(money)
  local save = { cash = money, stats = 0, bags = 0 }
  function save.money() return save.cash end
  function save.set_money(_, v) save.cash = v end
  function save.bag_raw() return "bag" end
  function save.set_bag_raw() save.bags = save.bags + 1 end
  function save.add_stat() save.stats = save.stats + 1 end
  function save.flag() return false end
  return save
end

-- The partner drops just as the Final Duel returns to the field: the cut arrives too late and the battle ends by itself.
-- It ends as a duel: nothing paid, nothing counted, and the result goes to the duel record.
function T.a_duel_that_ended_before_the_cut_ends_as_a_duel()
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local save = counting_save(1000)
  local env = { mem = F.mem(), rom_write8 = function() end }
  local p = pair.new(env, function() end, save)
  p:begin({ id = 0, role = 0, a = 0, b = 0, lone = false, keep_b = false, duel = 1, tids = { [0] = 1, [1] = 2 }, sid = 1 })
  p.state, p.sel, p.partner_sel = "battle", {}, { sel = {}, sp = {} }
  p.active_rules = { money_loss = 50, prize_split = 50 }
  env.mem.write8(A.gBattleOutcome, pair.OUTCOME.LOST)
  p.box:set_u8("PB_DUEL_OUT", pair.OUTCOME.LOST)
  p:abort("the partner has disconnected")
  local r = p:pump(true, false) -- the cut is left for the code: the game is already in the field
  r = r or p:pump(true, false)
  assert(save.cash == 1000, "a lost duel costs nothing: " .. save.cash)
  assert(save.stats == 0, "a duel is in no statistic: " .. save.stats)
  assert(r, "the duel finished")
  assert(r.duel == 1 and r.outcome == pair.OUTCOME.LOST, "it goes to the duel record")
end

-- A partner lost once the battle ended here undoes nothing, so the abort reports nothing cancelled (the caller tells the player
-- "pair battle cancelled" when it does). The wait for the partner's party still ends.
function T.a_partner_lost_after_the_battle_cancels_nothing()
  local F = require("test.fake")
  local save = counting_save(0)
  for _, state in ipairs({ "closing", "merge", "heal", "give", "evolve", "done" }) do
    local p = pair.new({ mem = F.mem() }, function() end, save)
    p.state = state
    assert(p:abort("the partner has disconnected") == false, state)
    assert(p.aborting, "no longer waited for: " .. state)
  end
  for _, state in ipairs({ "select", "ready", "queued", "starting", "battle" }) do
    local p = pair.new({ mem = F.mem() }, function() end, save)
    p.state = state
    assert(p:abort("the partner has disconnected") == true, state)
  end
end

-- The rule "second_catch" (off by default): the other wild Pokemon is left to who did not catch, only while it still stands.
function T.the_other_wild_pokemon_is_left_to_who_did_not_catch()
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local function rest(on, who, hp, outcome)
    local env = { mem = F.mem(), rom_write8 = function() end, notify = function() end }
    local p = pair.new(env, function() end, counting_save(1000))
    p:begin({ id = 0, role = 1, a = 0, b = 0, wild = true, tids = { [0] = 1, [1] = 2 }, sid = 7 })
    p.state, p.sel, p.partner_sel = "battle", { 1 }, { sel = { 1 }, sp = {} }
    p.active_rules = require("lib.rules").merge({ second_catch = on })
    local left = mon(5, 1, 261, 50, hp)
    left = pair.mon_pack(left, 5, 1, pair.mon_subs(left)) -- with its checksum
    for k = 1, 100 do env.mem.write8(A.gEnemyParty + 300 + k - 1, left:byte(k)) end
    env.mem.write8(A.gBattleOutcome, outcome or pair.OUTCOME.CAUGHT)
    p.box:set_u8("CATCH_WHO", who)
    p:pump(true, false)
    return p.r.rest and (p.r.rest == left and "left" or "another")
  end
  assert(rest(true, 2, 9) == "left", "the partner caught, the other one stands")
  assert(rest(nil, 2, 9) == nil, "off by default")
  assert(rest(true, 1, 9) == nil, "this player caught")
  assert(rest(true, 2, 0) == nil, "the other one had fainted")
  assert(rest(true, 0, 9, pair.OUTCOME.WON) == nil, "no catch")
end

-- The partner's game ended the battle, sent its party and then went, while this one is still on its last texts: the partner keeps
-- what it won, so this battle ends by itself and counts too. A Pokemon this player caught is in no other game.
function T.a_partner_who_finished_first_and_left_takes_nothing_back()
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local function battle()
    local save, said = counting_save(1000), {}
    local env = { mem = F.mem(), rom_write8 = function() end, notify = function(s) said[#said + 1] = s end }
    local p = pair.new(env, function() end, save)
    p:begin({ id = 0, role = 1, a = 0, b = 0, wild = true, tids = { [0] = 1, [1] = 2 }, sid = 7 })
    p.state, p.sel, p.partner_sel = "battle", { 1 }, { sel = { 1 }, sp = {} }
    p.active_rules = { money_loss = 50, prize_split = 50 }
    return p, env.mem, save, said
  end
  local party = string.rep("00", 600)
  local p, m, save, said = battle()
  p:on_pm({ s = 7, p = party })
  assert(p.partner_pm, "their party is in")
  assert(p:abort("the partner has disconnected") == false, "nothing is cancelled")
  assert(p:pump(false, false) == nil and p.box:u8("PB_ABORT") == 0, "the battle is not cut")
  m.write8(A.gBattleOutcome, pair.OUTCOME.CAUGHT)
  p.box:set_u8("CATCH_WHO", 1) -- this player's ball
  p:pump(true, false)
  assert(p.catch and p.r.outcome == pair.OUTCOME.CAUGHT, "the caught Pokemon is kept")
  assert(save.bags == 0, "the bag is not put back")
  -- one that does not end is cut all the same, and the player is told
  p, m, save, said = battle()
  p:on_pm({ s = 7, p = party })
  p:abort("the partner has disconnected")
  for _ = 1, pair.FINISH_WAIT + 2 do p:pump(false, false) end
  assert(p.aborting and p.box:u8("PB_ABORT") == 1, "cut after a while")
  assert(#said == 1, "told once: " .. #said)
  -- without their party nobody knows how it ended there: cut at once, as always
  p = battle()
  assert(p:abort("the partner has disconnected") == true and p.aborting)
end

-- The battle is over and the player opens the menu at once: what still has to come (the partner's copy, an evolution) goes to the
-- Pokémon it is for, wherever it is by then.
local function after_battle(id, sel, mons)
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local save = counting_save(1000)
  local env = { mem = F.mem(), rom_write8 = function() end, notify = function() end }
  local p = pair.new(env, function() end, save)
  local m = env.mem
  local w = { p = p, m = m, A = A }
  function w.put(slot, s) for k = 1, 100 do m.write8(A.gPlayerParty + (slot - 1) * 100 + k - 1, s:byte(k)) end end
  function w.at(slot) return m.readRange(A.gPlayerParty + (slot - 1) * 100, 100) end
  function w.menu(order) -- the party screen: closed again, with the party in another order
    local was = {}
    for i = 1, #order do was[i] = w.at(order[i]) end
    m.write8(A.sLockFieldControls, 1)
    p:pump(false, true)
    for i = 1, #order do w.put(i, was[i]) end
    m.write8(A.sLockFieldControls, 0)
  end
  for i = 1, 6 do w.put(i, mons[i] or EMPTY) end
  m.write8(A.gPlayerPartyCount, #mons)
  p:begin({ id = id, role = 1, a = 0, b = 0, wild = true, tids = { [0] = 1, [1] = 2 }, sid = 7 })
  p.sel, p.partner_sel, p.active_rules = sel, { sel = { 1 }, sp = {} }, { money_loss = 50, prize_split = 50 }
  p.locked, p.held = false, false
  p.r, p.end_frame, p.state = { outcome = pair.OUTCOME.WON }, p.frame, "merge"
  m.write8(A.sLockFieldControls, 0); m.write8(A.sGlobalScriptContextStatus, 2)
  return w
end
-- A Ball or a Poke Doll leaves the bag when it is chosen. What the partner's catch or escape left without a turn goes back, once.
local function item_turn(id, items) -- a wild battle at the turn choice, `items` = { [battler] = item chosen }
  local w = after_battle(id, { 1 }, { mon(1, 1, 277, 100) })
  local p, m, A = w.p, w.m, w.A
  p.state, p.r, p.unused, p.save.back = "battle", nil, nil, {}
  function p.save:is_ball_in(i, was) assert(was == "bag"); return i <= 12 or i == 700 end
  function p.save:put_back(i, was) assert(was == "bag"); self.back[#self.back + 1] = i; return true end
  p.env.notify, p.said = nil, {}
  p.send = function(msg) p.said[#p.said + 1] = msg end
  function w.func(f) m.write32(A.gBattleMainFunc, f | 1); if p.watch_unused then p:watch_unused() end end
  function w.choose(list)
    w.func(A.HandleTurnActionSelectionState)
    for b = 0, 2, 2 do
      m.write8(A.gChosenActionByBattler + b, list[b] and 1 or 0)
      local at = A.gBattleBufferB + b * 0x200
      m.write8(at, list[b] and 35 or 33); m.write8(at + 1, (list[b] or 0) & 0xFF); m.write8(at + 2, (list[b] or 0) >> 8)
      m.write8(A.gBattlerByTurnOrder + b // 2, b)
    end
    w.func(0x08010000)
  end
  function w.act(n, script) -- the n-th action of the turn: its function, then its script
    m.write8(A.gCurrentTurnActionNumber, n)
    m.write8(A.gCurrentActionFuncId, 1); w.func(0x08010000)
    if script then m.write8(A.gCurrentActionFuncId, 10); w.func(0x08010000) end
  end
  function w.over(outcome, who, un)
    m.write8(A.gCurrentTurnActionNumber, 4); m.write8(A.gCurrentActionFuncId, 12); w.func(0x08010000)
    m.write8(A.gBattleOutcome, outcome); p.box:set_u8("CATCH_WHO", who)
    p:end_battle()
    p:on_pm({ s = 7, p = string.rep("0", 1200), un = un })
    p:pump(true, true)
    for _ = 1, 5 do if p.state then p:pump(true, true) end end
    return table.concat(p.save.back, ",")
  end
  w.choose(items)
  return w
end
local function said_un(w) for _, e in ipairs(w.p.said) do if e.t == "pm" then return e.un end end end

-- Radical Red's battle switches (0x900 and up, a table in its engine) go out in the game that did not run the battle too
function T.the_battle_switches_go_out_in_the_second_game()
  local was = { K.CFRU_BATTLE_CLEAR, K.CFRU_BATTLE_CLEAR_N, K.CFRU_EXT_FLAGS }
  local table_at, flags = 0x0203F000, 0x0203F100
  local function after(id)
    local w = item_turn(id, {})
    K.CFRU_BATTLE_CLEAR, K.CFRU_BATTLE_CLEAR_N, K.CFRU_EXT_FLAGS = table_at, 2, flags
    w.m.write16(table_at, 0x90E); w.m.write16(table_at + 2, 0x900)
    w.m.write8(flags, 0x03); w.m.write8(flags + 1, 0xC0) -- 0x900, 0x901, 0x90E and 0x90F are on
    w.over(4, 0)
    return w.m.read8(flags), w.m.read8(flags + 1)
  end
  local a, b = after(1)
  local c, d = after(0)
  K.CFRU_BATTLE_CLEAR, K.CFRU_BATTLE_CLEAR_N, K.CFRU_EXT_FLAGS = table.unpack(was, 1, 3)
  assert(a == 0x02 and b == 0x80, string.format("only the table's are put out: %02x %02x", a, b))
  assert(c == 0x03 and d == 0xC0, "the game that runs the battle has its own engine for it")
end
function T.an_item_chosen_and_never_used_goes_back_once()
  local CAUGHT, RAN = pair.OUTCOME.CAUGHT, 4
  -- the host's catch: its own Ball is used, the partner's never was
  local w = item_turn(0, { [0] = 1, [2] = 4 })
  w.act(0, true); w.act(1) -- the outcome is set: the second one's function never becomes its script
  assert(w.over(CAUGHT, 1) == "" and said_un(w) == 4, "the partner's Ball is named to them: " .. tostring(said_un(w)))
  -- the partner ran (a run goes first): the host's own goes back, here
  w = item_turn(0, { [0] = 1 })
  assert(w.over(RAN, 0) == "1" and said_un(w) == 0)
  w = item_turn(0, { [0] = 80 })
  assert(w.over(RAN, 0) == "80", "a Poke Doll too")
  -- both used: a miss, then a catch
  w = item_turn(0, { [0] = 1, [2] = 4 })
  w.act(0, true); w.act(1, true)
  assert(w.over(CAUGHT, 2) == "" and said_un(w) == 0, "what was used stays spent")
  -- used on a turn before; now both fight
  w = item_turn(0, { [0] = 1, [2] = 4 })
  w.act(0, true); w.act(1, true); w.choose({})
  assert(w.over(RAN, 0) == "" and said_un(w) == 0)
  -- a medicine or an X item works in the bag: spent, whatever comes after
  w = item_turn(0, { [0] = 13, [2] = 75 })
  assert(w.over(RAN, 0) == "")
  -- a Ball of a game that numbers them past the first twelve
  w = item_turn(0, { [0] = 700 })
  assert(w.over(RAN, 0) == "700")
end

function T.the_joined_player_gets_their_unused_item_back()
  local CAUGHT, RAN = pair.OUTCOME.CAUGHT, 4
  assert(item_turn(1, { [2] = 4 }).over(RAN, 0, 4) == "4", "told by the host")
  assert(item_turn(1, { [2] = 4 }).over(CAUGHT, 1, 4) == "4", "told and known: once")
  assert(item_turn(1, { [2] = 4 }).over(CAUGHT, 1) == "4", "a host that does not say it: the host acts first, so its catch left no turn")
  assert(item_turn(1, { [2] = 4 }).over(CAUGHT, 2) == "", "their own catch used it")
  assert(item_turn(1, { [2] = 4 }).over(CAUGHT, 1, 0) == "", "the host says nothing was left: a Ball missed a turn before stays spent")
  local gone = item_turn(1, { [2] = 4 })
  gone.m.write8(gone.A.gAbsentBattlerFlags, 4)
  assert(gone.over(CAUGHT, 1) == "", "nobody left standing: their last answer is of an earlier turn")
  assert(item_turn(1, { [2] = 4 }).over(RAN, 0) == "", "not told how it ended: nothing is guessed")
  assert(item_turn(1, {}).over(CAUGHT, 1) == "", "they fought")
  assert(item_turn(1, { [2] = 75 }).over(CAUGHT, 1, 75) == "", "an X item was used, whoever says otherwise")
  assert(item_turn(1, {}).over(RAN, 0, "x") == "", "not a number")
  -- a cancelled battle gives the whole bag back by itself
  local w = item_turn(1, { [2] = 4 })
  w.p.state = "cancel"
  w.p.aborting = "cut"
  for _ = 1, 5 do if w.p.state then w.p:pump(true, true) end end
  assert(#w.p.save.back == 0 and w.p.save.bags == 1, "restored once: " .. w.p.save.bags)
end
local function level(m, l) return m:sub(1, 84) .. string.char(l) .. m:sub(86) end
local function hexed(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
local NONE3 = string.rep("\0", 300)

function T.the_partners_copy_finds_a_pokemon_the_player_moved()
  local one, two, three = level(mon(1, 1, 277, 100), 15), level(mon(2, 1, 280, 100), 15), level(mon(3, 1, 283, 100), 7)
  local up = level(mon(1, 1, 277, 900), 16)
  local w = after_battle(1, { 1 }, { one, two, three })
  w.p.battle = NONE3 .. one .. string.rep("\0", 200)
  w.p:pump(true, true) -- the master's party is still on its way
  assert(w.p.state == "merge")
  w.menu({ 3, 2, 1 }) -- the first and the third, switched
  w.p:on_pm({ s = 7, p = hexed(NONE3 .. up .. string.rep("\0", 200)) })
  w.p:pump(true, false)
  assert(w.at(1) == three, "the Pokemon that is first now is not written over")
  assert(w.at(2) == two and w.at(3) == up, "the experience goes to the one that fought")
  assert(w.p.r.taken == 1 and w.p.r.exp[1] == 800)
  assert(#w.p.evo == 1 and pair.next_evo(w.m, w.p.evo) == 2, "and its evolution, to the slot it is in")
  -- left in the PC meanwhile: nobody takes its place, and nothing evolves in its name
  w = after_battle(1, { 1 }, { one, two, three })
  w.p.battle = NONE3 .. one .. string.rep("\0", 200)
  w.p:pump(true, true)
  w.put(1, two); w.put(2, three); w.put(3, EMPTY); w.m.write8(w.A.gPlayerPartyCount, 2)
  w.p:on_pm({ s = 7, p = hexed(NONE3 .. up .. string.rep("\0", 200)) })
  w.p:pump(true, false)
  assert(w.at(1) == two and w.at(2) == three and w.at(3) == EMPTY and w.p.r.taken == 0, "the party as the player left it")
  assert(pair.next_evo(w.m, w.p.evo) == nil)
end

function T.the_partners_copy_keeps_what_the_player_did_meanwhile()
  local mon_lib = require("lib.mon")
  local function holding(x, item)
    local pid, otid = string.unpack("<I4I4", x)
    return mon_lib.pack(x, pid, otid, mon_lib.with_item(mon_lib.subs(x), item))
  end
  local one, two = level(mon(1, 1, 277, 100), 15), level(mon(2, 1, 280, 100), 15)
  local up = level(mon(1, 1, 277, 900), 16)
  local w = after_battle(1, { 1, 2 }, { one, two })
  w.p.battle = NONE3 .. one .. two .. string.rep("\0", 100)
  w.p:pump(true, true)
  w.put(1, holding(one, 13)); w.put(2, holding(two, 14)) -- an item given to each from the bag
  w.p:on_pm({ s = 7, p = hexed(NONE3 .. up .. two .. string.rep("\0", 100)) })
  w.p:pump(true, false)
  assert(mon_lib.item(w.at(1)) == 13 and mon_lib.exp(w.at(1)) == 900, "the experience comes and the item stays")
  assert(w.at(2) == holding(two, 14), "nothing to take for the other: not written")
  -- a stone used meanwhile: the evolved one stays
  local stone = level(mon(1, 1, 278, 100), 15)
  w = after_battle(1, { 1 }, { one, two })
  w.p.battle = NONE3 .. one .. string.rep("\0", 200)
  w.p:pump(true, true)
  w.put(1, stone)
  w.p:on_pm({ s = 7, p = hexed(NONE3 .. up .. string.rep("\0", 200)) })
  w.p:pump(true, false)
  assert(w.at(1) == stone and w.p.r.taken == 0)
end

function T.an_evolution_waits_for_its_pokemon_and_not_for_its_slot()
  local mailbox = require("lib.mailbox")
  local one, two = level(mon(1, 1, 277, 100), 15), level(mon(2, 1, 280, 100), 15)
  local up = level(mon(1, 1, 277, 900), 16)
  local function walking() -- the battle over, the player still holding a direction
    local w = after_battle(0, { 1, 2 }, { one, two })
    w.p.battle = up .. two .. string.rep("\0", 400)
    w.put(1, up) -- as end_battle leaves it
    w.p.partner_pm = string.rep("\0", 600)
    w.m.write8(w.A.gPlayerAvatar + 2, 2)
    for _ = 1, 100 do w.p:pump(true, true) end
    assert(w.p.state == "evolve" and w.p.evolving == nil, "it waits for the player to stand still")
    return w
  end
  local w = walking()
  w.menu({ 2, 1 })
  w.m.write8(w.A.gPlayerAvatar + 2, 0)
  w.p:pump(true, true)
  assert(w.p.box:u8("CMD") == mailbox.CMD.EVOLVE and w.p.box:u8("CMD_ARG") == 1, "the one that levelled up, in slot 1 now")
  -- in the PC by then: nothing is asked, and the battle's end goes on
  w = walking()
  w.put(1, two); w.put(2, EMPTY)
  w.m.write8(w.A.gPlayerAvatar + 2, 0)
  w.p:pump(true, true); w.p:pump(true, true)
  assert(w.p.box:u8("CMD") ~= mailbox.CMD.EVOLVE and w.p.state ~= "evolve", "no evolution of another one")
end

-- A won battle whose Pokemon levelled up, with the script that started it still running: the state "evolve" waits for its end
local function levelled(o)
  o = o or {}
  local one, two = level(mon(1, 1, 277, 100), 15), level(mon(2, 1, 280, 100), 15)
  local up = level(mon(1, 1, 277, 900), 16)
  local w = after_battle(o.id or 1, { 1, 2 }, { one, two })
  w.one, w.two, w.up = one, two, up
  local m = w.m
  m.write8(w.A.sLockFieldControls, 1); m.write8(w.A.sGlobalScriptContextStatus, 1)
  local EVOLVE = require("lib.mailbox").CMD.EVOLVE
  function w.pumps(n) -- frames on the map; the stub runs every command but an evolution, which evolution() below answers
    for _ = 1, n do
      local r = w.p:pump(true, w.p.box:idle())
      if r then return r end
      if w.p.box:u8("CMD") ~= EVOLVE then w.p.box:set_u8("CMD", 0) end
    end
  end
  function w.free() m.write8(w.A.sLockFieldControls, 0); m.write8(w.A.sGlobalScriptContextStatus, 2) end
  function w.won(before, after, outcome) -- the battle's end, as end_battle leaves it
    w.p.battle = NONE3 .. after .. two .. string.rep("\0", 100)
    w.p.backup = before .. two .. string.rep("\0", 400)
    w.put(1, after)
    w.p.partner_pm = string.rep("\0", 600)
    w.p.r = { outcome = outcome or pair.OUTCOME.WON }
    w.p.state = "merge"
  end
  function w.again() -- the next battle of the same script
    w.p:begin({ id = 1, role = 1, a = 0, b = 0, wild = true, tids = { [0] = 1, [1] = 2 }, sid = 8 })
    w.p.sel, w.p.partner_sel, w.p.active_rules = { 1, 2 }, { sel = { 1 }, sp = {} }, { money_loss = 50, prize_split = 50 }
    w.p.locked, w.p.held, w.p.end_frame = false, false, w.p.frame
  end
  w.won(one, up)
  return w
end
-- The stub's answer to a command, and the evolution scene it opens (evolves: the species it becomes, none = it cannot evolve)
local function evolution(w, evolves)
  local mailbox = require("lib.mailbox")
  local box, m = w.p.box, w.m
  assert(box:u8("CMD") == mailbox.CMD.EVOLVE, "the evolution is asked for")
  local slot = box:u8("CMD_ARG") + 1
  box:set_u8("CMD", 0); box:set_u8("CMD_RESULT", evolves and 0 or 1)
  w.p:pump(true, true)
  if not evolves then return slot end
  w.p:pump(false, false)
  w.put(slot, evolves)
  w.p:pump(true, true)
  return slot
end

-- A script that battles two trainers in a row asks for the second while the evolution waits for that script to end: the first
-- battle closes with its result, and the evolution is owed. Any Pokemon that levelled up waits there, whether it can evolve or not.
function T.a_scripts_next_battle_goes_before_the_evolution()
  for _, req in ipairs({ "PB_REQ", "WB_REQ" }) do
    local w = levelled()
    assert(w.pumps(200) == nil and w.p.state ~= nil, "nobody asks for a battle: it waits for the script")
    w.p.box:set_u8(req, 1)
    local r = w.pumps(5)
    assert(r and r.outcome == pair.OUTCOME.WON and not w.p:busy(), req .. ": the battle closes with its result")
    assert(w.p:owes() and w.p.box:u8(req) == 1, req .. ": the evolution is owed, the request is for the client to answer")
    w.p.box:set_u8(req, 0); w.free()
    w.p:resume()
    assert(w.p:busy() and not w.p:owes())
    w.p:pump(true, true)
    assert(evolution(w, level(mon(1, 1, 278, 900), 16)) == 1)
    assert(w.pumps(5) == nil and not w.p:busy() and not w.p:owes(), "over, with no second result")
    assert(#w.p.results == 1 and r.evolved == 1, "counted in the battle's record")
  end
end

-- Pickup and the caught Pokemon to give come before the evolution, and wait for no script
function T.what_comes_before_the_evolution_does_not_wait_for_the_script()
  local mailbox = require("lib.mailbox")
  local w = levelled()
  w.p.catch = level(mon(9, 9, 283, 100), 7)
  w.p.box:set_u8("PB_REQ", 1)
  local seen, r = {}, nil
  for _ = 1, 40 do
    r = w.p:pump(true, w.p.box:idle())
    if r then break end
    local cmd = w.p.box:u8("CMD")
    if cmd ~= 0 then seen[#seen + 1] = cmd; w.p.box:set_u8("CMD", 0); w.p.box:set_u8("CMD_RESULT", 0) end
  end
  assert(seen[1] == mailbox.CMD.PICKUP and seen[2] == mailbox.CMD.GIVE_MON and #seen == 2, "both ran: " .. table.concat(seen, ","))
  assert(r and r.given == 0 and w.p:owes(), "then the battle gives way")
end

-- Several battles in a row: each Pokemon is offered its evolution once, as the last battle left it
function T.an_evolution_owed_is_offered_once_after_the_last_battle()
  local last = level(mon(1, 1, 277, 1500), 17)
  local function second(outcome, after)
    local w = levelled()
    w.p.box:set_u8("PB_REQ", 1)
    assert(w.pumps(5), "the first closes")
    w.p.box:set_u8("PB_REQ", 0)
    w.again()
    assert(#w.p.owed == 1, "the next battle keeps what is owed")
    w.won(w.up, after or w.up, outcome)
    return w
  end
  local w = second(nil, last) -- levelled up in both
  w.pumps(3)
  assert(w.p.state == "evolve" and #w.p.evo == 1 and w.p.evo[1].id == last and #w.p.owed == 0, "once, not twice")
  w = second() -- the second gave no level
  w.pumps(3)
  assert(w.p.state == "evolve" and #w.p.evo == 1, "the one of the first battle, after the second")
  w = second(pair.OUTCOME.LOST) -- lost: nothing new, but the first one was won
  for _ = 1, 10 do w.p:pump(true, w.p.box:idle()); w.p.box:set_u8("CMD", 0) end
  assert(not w.p:busy() and w.p:owes(), "still owed after a lost one")
  w = second()
  w.p.state = "ready"
  assert(w.p:abort("the partner has disconnected"))
  w.pumps(3)
  assert(not w.p:busy() and w.p:owes(), "and after a cancelled one")
  -- evolved meanwhile (a stone, a battle of the game's own): nothing more is asked
  w.put(1, level(mon(1, 1, 278, 1500), 17)); w.free()
  w.p:resume()
  w.p:pump(true, true)
  assert(w.p.box:u8("CMD") ~= require("lib.mailbox").CMD.EVOLVE, "it had its evolution")
  assert(w.pumps(5) == nil and not w.p:busy())
end

-- A level that brings no evolution waits like any other (only the game's own code can tell), and nothing is left behind when it says so
function T.a_level_without_an_evolution_does_not_hold_the_script_either()
  local w = levelled()
  w.p.box:set_u8("PB_REQ", 1)
  assert(w.pumps(5) and w.p:owes(), "the battle closes and the request can be answered")
  w.p.box:set_u8("PB_REQ", 0); w.free()
  w.p:resume(); w.p:pump(true, true)
  assert(evolution(w, nil) == 1)
  assert(w.pumps(5) == nil and not w.p:busy() and not w.p:owes(), "no scene, no result told again, nothing owed")
end

-- The script locks the controls again right after an evolution scene and asks for a battle: that scene is over all the same
function T.a_battle_asked_right_after_an_evolution_scene_is_not_left_waiting()
  local w = levelled()
  w.free()
  w.pumps(3)
  w.p.evo[#w.p.evo + 1] = { slot = 2, id = w.two } -- another one still to come
  local mailbox = require("lib.mailbox")
  assert(w.p.box:u8("CMD") == mailbox.CMD.EVOLVE)
  w.p.box:set_u8("CMD", 0); w.p.box:set_u8("CMD_RESULT", 0)
  w.p:pump(true, true); w.p:pump(false, false)
  w.m.write8(w.A.sLockFieldControls, 1)
  assert(w.pumps(20) == nil and w.p.evolving == "back", "locked and nothing asked: it waits")
  w.p.box:set_u8("PB_REQ", 1)
  local r = w.pumps(5)
  assert(r and r.evolved == 1 and #w.p.owed == 1, "the one seen counts, the other is owed")
end

-- The thrower's battle is cut before its end arrives, while the partner's game, which keeps no caught Pokemon, may have ended: the
-- catch stands. The other player's battle, or one with nothing caught, is cancelled as always.
function T.a_catch_already_made_stands_when_the_partner_goes()
  local F = require("test.fake")
  local A = require("data.symbols").addr
  for _, case in ipairs({ { id = 1, who = 2, keeps = true }, { id = 0, who = 1, keeps = true }, { id = 0, who = 2 }, { id = 1, who = 1 }, { id = 1, who = 0 } }) do
    local save, said = counting_save(1000), {}
    local env = { mem = F.mem(), rom_write8 = function() end, notify = function(s) said[#said + 1] = s end }
    local p, m = pair.new(env, function() end, save), env.mem
    p:begin({ id = case.id, role = case.id + 1, a = 0, b = 0, wild = true, tids = { [0] = 1, [1] = 2 }, sid = 7 })
    p.state, p.sel, p.partner_sel = "battle", { 1 }, { sel = { 1 }, sp = {} }
    p.active_rules = { money_loss = 50, prize_split = 50 }
    p.box:set_u8("CATCH_WHO", case.who)
    local tag = case.id .. "/" .. case.who
    assert(p:abort("the partner has disconnected") == not case.keeps, "cancelled is said only when it is: " .. tag)
    p:pump(false, false)
    assert(p.box:u8("PB_ABORT") == 1, "the battle is cut: " .. tag)
    p.box:set_u8("PB_ABORT", 2) -- the code took it, and leaves "ran"
    m.write8(A.gBattleOutcome, pair.OUTCOME.RAN)
    local r = p:pump(true, false) or p.r -- a cancelled one is over at once; the catch is still to be handed over
    assert((p.catch ~= nil) == (case.keeps == true), "who keeps it: " .. tag)
    assert(r.outcome == (case.keeps and pair.OUTCOME.CAUGHT or 0) and (r.aborted == nil) == (case.keeps == true), "result: " .. tag)
  end
end

-- The partner drops while the game walks from the battle back to the map: the trainer's mark is set already and the script gives the
-- badge on the map. The battle is not cut there; while it is fought, or when the map never comes, it is.
function T.a_partner_lost_on_the_way_back_to_the_map_cancels_nothing()
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local tune = require("lib.tune")
  for _, case in ipairs({ "left", "fought", "no map", "not begun" }) do
    local save = counting_save(1000)
    local env = { mem = F.mem(), rom_write8 = function() end }
    local p, m = pair.new(env, function() end, save), env.mem
    p:begin({ id = 0, role = 1, a = 1, b = 2, lone = false, keep_b = true, tids = { [0] = 1, [1] = 2 }, sid = 1 })
    p.state, p.sel, p.partner_sel = "battle", { 1 }, { sel = { 1 }, sp = {} }
    p.active_rules = { money_loss = 50, prize_split = 50 }
    local at = A.gMain + tune.GMAIN_INBATTLE
    if case ~= "not begun" then m.write8(at, tune.INBATTLE_BIT); p:pump(false, false) end
    if case ~= "fought" then m.write8(at, 0) end
    m.write8(A.gBattleOutcome, pair.OUTCOME.WON)
    p:pump(false, false)
    if case == "no map" then for _ = 1, pair.FINISH_WAIT + 1 do p:pump(false, false) end end
    local kept = case == "left"
    assert(p:abort("the partner has disconnected") == not kept, "cancelled is said only when it is: " .. case)
    p:pump(false, false)
    assert(p.box:u8("PB_ABORT") == (kept and 0 or 1), "cut or not: " .. case)
    if kept then
      for _ = 1, 3 do p:pump(true, false) end
      assert(p.r and p.r.outcome == pair.OUTCOME.WON and not p.r.aborted, "it ends as it was won")
      assert(p.box:u8("PB_ABORT") == 0, "nothing is left asked")
    end
  end
end

return T
