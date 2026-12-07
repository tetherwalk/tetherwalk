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
  local out, taken = pair.restore(party, battle, sel, 3, theirs)
  assert(taken == 1 and pair.mon_exp(out:sub(301, 400)) == 900, "the copy with more experience stays")
  assert(out:sub(1, 300) == party:sub(1, 300) and out:sub(401) == party:sub(401), "the rest, as before")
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
  local out = pair.restore(party, battle, { 3, 1 }, 0, nil)
  assert(out == party, "restore takes back the chosen ones only")
  -- the slave's (base 3): its chosen in 3-4, the lent one in 5
  local sb = string.rep("\0", 300) .. pair.arrange(party, { 1, 2 }, lent):sub(1, 300)
  assert(pair.restore(party, sb, { 1, 2 }, 3, nil) == party)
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
  -- in the battle: by position, as before
  env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
  put({ theirs, EMPTY, EMPTY, mine, EMPTY, EMPTY })
  p:on_iu(msg)
  assert(slot(0) == healed and slot(3) == mine and p.items_recv == 2)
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

-- Pair wild battle. No menu (the first 3 standing), the two wild Pokémon and the party sizes into the mailbox, no prize,
-- the caught one for whoever threw it, and evolution only for our own that levelled up on winning.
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
  env.mem.write8(A.gPlayerParty + 3 * 100 + 84, 6)
  p:pump(true, false)
  assert(p.state == "merge" and p.catch == caught and p.r.wild and p.r.catch_who == 2 and money == 500, "no prize")
  assert(stats[7] == 1 and stats[8] == 1 and stats[9] == nil and stats[11] == 1, "stats: wild battle and B's catch on B")
  p:merge()
  assert(p.state == "give" and #p.evo == 0, "caught: not a victory, no evolution")
  p.r.outcome = pair.OUTCOME.WON
  p:merge()
  assert(#p.evo == 1 and p.evo[1] == 0, "slot 0 of our own party levelled up")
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
    local bm_item = K.BM_ITEM or 0x2E
    env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
    env.mem.write16(A.gBattlerPartyIndexes, 1) -- battler 0: the master's own second Pokemon, no coin
    env.mem.write16(A.gBattlerPartyIndexes + 4, 2) -- battler 2: the reserve's, holding one
    env.mem.write16(A.gBattleMons + 2 * pair.BM_BYTES + bm_item, K.ITEM_AMULET_COIN)
    p:watch_items()
    assert(p.lamulet and not p.amulet, "a coin on the lent Pokemon doubles the reserve's third, not the fighter's prize")
    env.mem.write16(A.gBattleMons + 2 * pair.BM_BYTES + bm_item, 0)
    env.mem.write16(A.gBattleMons + 0 * pair.BM_BYTES + bm_item, K.ITEM_AMULET_COIN)
    p.lamulet = false
    p:watch_items()
    assert(p.amulet and not p.lamulet, "a coin on the fighter's own Pokemon is the fighter's")
    env.mem.write16(A.gBattleMons + bm_item, 0)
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

return T
