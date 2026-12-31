-- SPDX-License-Identifier: GPL-3.0-or-later

-- Empty slots of the player's bag that hold a quantity (Save:mend_bag, Coop:_bag_tick): cleared once per loaded game, in the field and
-- free, with nothing else of the save touched. The model of the game's own pocket is `shown`: what its list draws once it has closed the
-- pocket up, which tests the quantity (pret: CompactItemsInBagPocket) and ends at the first slot with no item.
local F = require("test.fake")
local Coop = require("lib.coop")
local save_lib = require("lib.save")
local mailbox = require("lib.mailbox")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const

local T = {}

local SB1, SB2, SB1_BYTES = 0x02025000, 0x02024000, 0x3D88
local BAG = SB1 + K.SB1_BAG
local TMS, TM_SLOTS, SLOTS = 76, 64, 186 -- Emerald: items 30, key items 30, balls 16, TMs and HMs 64, berries 46
local KEY, KEY2 = 0x5A5A1234, 0x13578ACE
local TM = 0x121 -- the first machine
local KINDS = { 0x0100, 0x0400, 0x0500, 0x4000, 0x4100, 0x4400, 0x4500 }

-- ---- a bag in memory; every reader below decodes with the key of that moment ------------------------------------------------

local function put(m, slot, id, q, base) base = (base or BAG) + slot * 4; m.write16(base, id); m.write16(base + 2, q ~ (m.read32(SB2 + K.SB2_KEY) & 0xFFFF)) end
local function get(m, slot) local a = BAG + slot * 4; return m.read16(a), m.read16(a + 2) ~ (m.read32(SB2 + K.SB2_KEY) & 0xFFFF) end
local function fill(m, tms) -- a bag as the game keeps it, and `tms` machines from the first slot on
  for i = 0, SLOTS - 1 do put(m, i, 0, 0) end
  put(m, 0, 13, 5); put(m, 1, 14, 99); put(m, 30, 259, 1); put(m, 60, 4, 12); put(m, 140, 133, 999)
  for i = 0, tms - 1 do put(m, TMS + i, TM + i % 58, 1 + i % 3) end
end
local function rekey(m, to) -- pret: ApplyNewEncryptionKeyToBagItems, at every map load
  local was = m.read32(SB2 + K.SB2_KEY)
  for i = 0, SLOTS - 1 do local a = BAG + i * 4 + 2; m.write16(a, m.read16(a) ~ (was & 0xFFFF) ~ (to & 0xFFFF)) end
  m.write32(SB2 + K.SB2_KEY, to)
end
local function shown(m)
  local s = {}
  for i = 0, TM_SLOTS - 1 do local id, q = get(m, TMS + i); s[i + 1] = { id, q } end
  for i = 1, TM_SLOTS do for j = i + 1, TM_SLOTS do if s[i][2] == 0 then s[i], s[j] = s[j], s[i] end end end
  local out = {}
  for i = 1, TM_SLOTS do if s[i][1] == 0 then break end; out[#out + 1] = s[i][1] .. "x" .. s[i][2] end
  return table.concat(out, " ")
end
local function sb1(m) return m.readRange(SB1, SB1_BYTES) end
local function same_but(a, b, slots, m) -- the two SaveBlock1 differ in the quantity of those slots and nowhere else
  local free = {}
  for _, s in ipairs(slots) do free[BAG - SB1 + s * 4 + 3], free[BAG - SB1 + s * 4 + 4] = true, true end
  for i = 1, #a do assert(free[i] or a:byte(i) == b:byte(i), ("byte 0x%X of SaveBlock1 changed"):format(i - 1)) end
  for _, s in ipairs(slots) do local id, q = get(m, s); assert(id == 0 and q == 0, "slot " .. s .. " is empty") end
end

local function memory(tms)
  local m = F.mem()
  m.write32(A.gSaveBlock1Ptr, SB1); m.write32(A.gSaveBlock2Ptr, SB2); m.write32(SB2 + K.SB2_KEY, KEY)
  for i = 0, SB1_BYTES - 4, 4 do m.write32(SB1 + i, i * 0x01000193) end
  fill(m, tms)
  return m, save_lib.new(m)
end
local function writes(m, fn) -- how many writes fn makes
  local n, was = 0, {}
  for _, f in ipairs({ "write8", "write16", "write32" }) do was[f] = m[f]; m[f] = function(...) n = n + 1; return was[f](...) end end
  fn()
  for f, v in pairs(was) do m[f] = v end
  return n
end

-- ---- the repair ---------------------------------------------------------------------------------------------------------------

function T.a_marked_slot_in_front_hides_the_machines_and_they_come_back()
  for _, q in ipairs(KINDS) do
    local m, s = memory(5)
    local whole = shown(m)
    for i = 5, 1, -1 do put(m, TMS + i, get(m, TMS + i - 1)) end -- the machine that came in went behind the mark
    put(m, TMS, 0, q)
    local a = sb1(m)
    assert(shown(m) == "", "the list ends at the mark")
    local n, why = s:mend_bag()
    assert(n == 1 and not why)
    same_but(a, sb1(m), { TMS }, m)
    assert(#shown(m) == #whole and shown(m):find("289x1", 1, true), "every machine shows again: " .. shown(m))
  end
end

function T.no_byte_of_a_healthy_bag_is_written()
  for _, tms in ipairs({ 0, 1, 5, 58, 64 }) do
    local m, s = memory(tms)
    local a = sb1(m)
    local n = writes(m, function() local k, why = s:mend_bag(); assert(k == 0 and why == nil) end)
    assert(n == 0 and sb1(m) == a)
    put(m, TMS + 3, 0, 0) -- an item used up leaves a hole, which is healthy
    assert(writes(m, function() assert(s:mend_bag() == 0) end) == 0)
  end
end

function T.one_machine_a_pocket_with_one_slot_left_two_together_and_the_last_slot()
  local cases = {
    { 1, { 1 } }, { 1, { 63 } }, { 63, { 63 } }, { 5, { 5, 6 } }, { 15, { 15, 29 } }, { 0, { 0, 1 } }, { 0, { 0 } },
  }
  for _, c in ipairs(cases) do
    local m, s = memory(c[1])
    local slots = {}
    for i, at in ipairs(c[2]) do slots[i] = TMS + at; put(m, TMS + at, 0, KINDS[1 + i % #KINDS]) end
    local a, before = sb1(m), nil
    assert(s:mend_bag() == #slots)
    same_but(a, sb1(m), slots, m)
    before = sb1(m)
    assert(writes(m, function() assert(s:mend_bag() == 0) end) == 0 and sb1(m) == before, "a second time finds nothing")
  end
end

function T.every_slot_of_every_pocket_and_an_item_is_never_touched()
  for slot = 0, SLOTS - 1 do
    local m, s = memory(3)
    if (get(m, slot)) == 0 then
      put(m, slot, 0, 0x500)
      local a = sb1(m)
      assert(s:mend_bag() == 1); same_but(a, sb1(m), { slot }, m)
    else -- a slot with an item keeps the quantity it has, whatever it is
      local id = get(m, slot)
      put(m, slot, id, 0x501)
      local a = sb1(m)
      assert(s:mend_bag() == 0 and sb1(m) == a)
    end
  end
end

function T.the_key_of_the_moment_counts()
  local m, s = memory(4)
  put(m, TMS + 4, 0, 0x4000)
  rekey(m, KEY2) -- saved, loaded, a door: the mark goes on, under another key
  local a = sb1(m)
  assert(s:mend_bag() == 1); same_but(a, sb1(m), { TMS + 4 }, m)
  rekey(m, KEY); assert(s:mend_bag() == 0 and get(m, TMS + 4) == 0 and select(2, get(m, TMS + 4)) == 0)
  m.write32(SB2 + K.SB2_KEY, 0); fill(m, 4); put(m, TMS + 4, 0, 0x100) -- a new game's key can be 0
  assert(s:mend_bag() == 1 and select(2, get(m, TMS + 4)) == 0)
end

function T.a_quantity_that_fault_cannot_leave_stops_the_whole_repair()
  for _, q in ipairs({ 1, 99, 0x200, 0x501, 0x4501, 0x8000, 0xFFFF }) do
    local m, s = memory(4)
    put(m, TMS + 4, 0, 0x500); put(m, 180, 0, q)
    local a = sb1(m)
    local n = writes(m, function() local k, why = s:mend_bag(); assert(k == 0 and why) end)
    assert(n == 0 and sb1(m) == a)
  end
  -- a bag read with the wrong key (half way through a key change) looks like that in every empty slot
  local m, s = memory(4)
  put(m, TMS + 4, 0, 0x500); m.write32(SB2 + K.SB2_KEY, KEY2)
  local a = sb1(m)
  assert(writes(m, function() assert(s:mend_bag() == 0) end) == 0 and sb1(m) == a)
end

-- An item whose quantity no healthy game can hold (more than 999) was marked by the same fault: it stays as it is, and the log says it
function T.an_item_with_an_impossible_quantity_is_only_told()
  local m, s = memory(4)
  assert(select(3, s:mend_bag()) == 0, "a healthy bag: 999 of a berry is the most there can be")
  put(m, TMS + 1, TM + 1, 0x501); put(m, 0, 13, 0x4005)
  local a = sb1(m)
  assert(writes(m, function() local n, why, odd = s:mend_bag(); assert(n == 0 and not why and odd == 2) end) == 0 and sb1(m) == a)
  put(m, TMS + 4, 0, 0x500)
  a = sb1(m)
  local n, why, odd = s:mend_bag()
  assert(n == 1 and not why and odd == 2)
  same_but(a, sb1(m), { TMS + 4 }, m)
end

function T.a_write_that_does_not_read_back_puts_the_bytes_back()
  local m, s = memory(4)
  put(m, TMS + 4, 0, 0x500); put(m, TMS + 6, 0, 0x4000)
  local a, w16, n = sb1(m), m.write16, 0
  m.write16 = function(at, v) n = n + 1; w16(at, n == 2 and v ~ 1 or v) end
  local k, why = s:mend_bag()
  m.write16 = w16
  assert(k == 0 and why and n == 4 and sb1(m) == a)
end

function T.nothing_is_read_or_written_with_no_game_loaded()
  local m, s = memory(1)
  put(m, TMS + 4, 0, 0x500); m.write32(A.gSaveBlock1Ptr, 0)
  assert(writes(m, function() local n, why = s:mend_bag(); assert(n == 0 and not why) end) == 0)
end

-- ---- the other games: each one's own data ------------------------------------------------------------------------------------

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local function with_data(id, fn) -- every lib.* and data.* loaded again from that game's data, then the loaded ones back
  local keep = {}
  for k, v in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then keep[k] = v end end
  for k in pairs(keep) do package.loaded[k] = nil end
  table.insert(package.searchers, 2, function(name)
    local sub = name:match("^data%.(.+)$")
    local p = sub and here .. "/../data/" .. id .. "/" .. sub .. ".lua"
    local f = p and io.open(p, "r")
    if f then f:close(); return function() return dofile(p) end, p end
  end)
  local ok, err = xpcall(fn, debug.traceback)
  table.remove(package.searchers, 2)
  for k in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then package.loaded[k] = nil end end
  for k, v in pairs(keep) do package.loaded[k] = v end
  if not ok then error(id .. ": " .. err, 0) end
end

function T.the_other_games_and_languages()
  for _, id in ipairs({ "bped", "bpef", "bpei", "bpes", "bpre", "bpre1", "bpge", "bpge1", "bprd", "bprf", "bpri", "bprs", "bpgd", "bpgf", "bpgi", "bpgs" }) do
    with_data(id, function()
      local sy, m = require("data.symbols"), F.mem()
      local k, bag = sy.const, SB1 + sy.const.SB1_BAG
      m.write32(sy.addr.gSaveBlock1Ptr, SB1); m.write32(sy.addr.gSaveBlock2Ptr, SB2); m.write32(SB2 + k.SB2_KEY, KEY)
      local function slot(i, item, q) m.write16(bag + i * 4, item); m.write16(bag + i * 4 + 2, q ~ (KEY & 0xFFFF)) end
      for i = 0, SLOTS - 1 do slot(i, 0, 0) end
      slot(0, 13, 5); slot(90, TM, 1)
      local s = require("lib.save").new(m)
      local clean = sb1(m)
      assert(writes(m, function() assert(s:mend_bag() == 0) end) == 0)
      slot(89, 0, 0x500); slot(185, 0, 0x4000)
      assert(s:mend_bag() == 2 and sb1(m) == clean, "back to the bag before the marks")
    end)
  end
end

function T.radical_red_keeps_its_bag_elsewhere_and_is_left_alone()
  with_data("rr41", function()
    local sy, m = require("data.symbols"), F.mem()
    m.write32(sy.addr.gSaveBlock1Ptr, SB1); m.write32(sy.addr.gSaveBlock2Ptr, SB2)
    for i = 0, 4 do m.write32(sy.const.BAG_PTR + 8 * i, 0x02030000 + i * 0x800) end
    m.write16(0x02030002, 0x500)
    local s = require("lib.save").new(m)
    assert(s:bag_raw(), "its bag can be read")
    assert(writes(m, function() local n, why = s:mend_bag(); assert(n == 0 and not why) end) == 0)
  end)
end

-- ---- when: once per loaded game, in the field and free ------------------------------------------------------------------------

local STATUS, LOCK, NONE = A.sGlobalScriptContextStatus, A.sLockFieldControls, 2
local function player(env)
  F.game_boot(env, 0, 9, 10, 10, 4)
  local m = env.mem
  m.write8(STATUS, NONE); m.write32(SB2 + K.SB2_KEY, KEY); fill(m, 4)
  env.lines = {}
  env.log = function(t) if tostring(t):find("^bag:") then env.lines[#env.lines + 1] = t end end
end
local function hurt(env) put(env.mem, TMS + 4, 0, 0x500) end
local function marked(env) return select(2, get(env.mem, TMS + 4)) ~= 0 end
local function game()
  local env = F.rom_env()
  player(env); hurt(env)
  local g = { env = env, m = env.mem, c = Coop.new(env) }
  function g.frames(n) for _ = 1, n do g.c:on_frame(); F.stub_frame(env) end end
  return g
end
local function reload(env) -- a reset and CONTINUE
  local m = env.mem
  m.write32(mailbox.ADDR + mailbox.OFF.MAGIC, 0); m.write32(A.gMain, A.CB1_Overworld | 1); m.write32(A.gMain + 4, 0)
  return function() m.write32(A.gMain + 4, A.CB2_Overworld | 1) end
end

function T.once_per_loaded_game_with_one_line_in_the_log_and_nothing_on_the_screen()
  local g = game()
  g.c:install()
  g.frames(20)
  assert(not marked(g.env) and #g.env.lines == 1, "put right")
  for _, t in ipairs(g.env.notices) do assert(not tostring(t):lower():find("bag"), t) end
  local calls, real = 0, g.c.save.mend_bag
  g.c.save.mend_bag = function(...) calls = calls + 1; return real(...) end
  g.frames(60)
  assert(calls == 0, "not looked at again in this game")
  local go = reload(g.env)
  hurt(g.env); g.frames(5)
  assert(marked(g.env), "not at the title")
  go(); g.frames(30)
  assert(not marked(g.env) and calls == 1 and #g.env.lines == 2, "the loaded game is looked at once")
end

function T.the_log_tells_an_impossible_quantity_once()
  local g = game()
  put(g.m, TMS + 1, TM + 1, 0x501)
  g.c:install()
  g.frames(60)
  assert(#g.env.lines == 2 and g.env.lines[2]:find("1 item", 1, true), table.concat(g.env.lines, " | "))
  assert(select(2, get(g.m, TMS + 1)) == 0x501, "left as it was")
end

-- A shared scene taken back loads the game as it was before it, which may be from before the repair (a scene that began as soon as the
-- game was loaded): the bag of that moment is looked at too.
function T.a_scene_taken_back_brings_the_mark_back_and_it_is_put_right_again()
  local g = game()
  g.c:install()
  g.frames(20)
  assert(not marked(g.env))
  g.env.state_mem_load = function() hurt(g.env); return true end
  g.c.snap = { st = "before", key = "k", s = 1, p = 0x08123456 }
  g.c:_rollback("a test")
  g.frames(Coop.ROLLBACK_FADE)
  assert(marked(g.env), "the game of before the scene")
  g.frames(400)
  assert(not marked(g.env) and #g.env.lines == 2, "put right")
end

function T.it_waits_while_the_player_is_not_free()
  local box = function(o) return mailbox.ADDR + mailbox.OFF[o] end
  local ways = {
    script = function(m) m.write8(STATUS, 0); return function() m.write8(STATUS, NONE) end end,
    locked = function(m) m.write8(LOCK, 1); return function() m.write8(LOCK, 0) end end,
    menu = function(m) m.write32(A.gMain + 4, A.CB2_Overworld + 0x1001); return function() m.write32(A.gMain + 4, A.CB2_Overworld | 1) end end,
    moving = function(m) local w = m.read32(save_lib.HEAP); m.write32(save_lib.HEAP, 0xBBC2CDBB); return function() m.write32(save_lib.HEAP, w) end end,
    joint_save = function(m) m.write8(box("SV_STATE"), 3); return function() m.write8(box("SV_STATE"), 0) end end,
    pair_battle = function(m) m.write8(box("PB_REQ"), 1); return function() m.write8(box("PB_REQ"), 0) end end,
    held_bag = function(_, c) c.onward = {}; return function() c.onward = nil end end, -- a story offer's copy of the bag
    own_save = function(_, c) c.native_save = {}; return function() c.native_save = nil end end,
    recap = function(_, c) c._ql_replaying = function() return true end; return function() c._ql_replaying = nil end end, -- FireRed, LeafGreen
  }
  for name, set in pairs(ways) do
    local g = game()
    g.c:install()
    local free = set(g.m, g.c)
    for _ = 1, 30 do g.c:_bag_tick() end
    assert(g.c.life and marked(g.env), name .. ": it waits")
    free()
    g.frames(10)
    assert(not marked(g.env), name .. ": and does it once the player is free")
  end
end

function T.three_players_each_their_own_bag_and_no_message()
  local relay = F.trio_relay()
  local env, c = {}, {}
  for i = 1, 3 do
    env[i] = F.rom_env(); player(env[i]); env[i].socket, env[i].tr_auto = relay.socket, true
    if i ~= 2 then hurt(env[i]) end
  end
  local clean = env[2].mem.readRange(BAG, SLOTS * 4)
  for i = 1, 3 do c[i] = Coop.new(env[i]) end
  local function frames(n)
    for _ = 1, n do
      for i = 1, 3 do relay.pump(c[i].sock or { poll = function() end }) end
      for i = 1, 3 do c[i]:on_frame(); F.stub_frame(env[i]) end
    end
  end
  assert(c[1]:host("127.0.0.1", nil, 3)); frames(1)
  for i = 2, 3 do
    assert(c[i]:connect("127.0.0.1")); c[i].joining = { addr = "127.0.0.1", room = c[1].room }
    c[i]:install(); c[i]:send({ t = "join", room = c[1].room, seat = i - 1 }); frames(3)
  end
  frames(60)
  for i = 1, 3 do assert(not marked(env[i]) and #env[i].lines == (i ~= 2 and 1 or 0), "player " .. i) end
  assert(env[2].mem.readRange(BAG, SLOTS * 4) == clean, "a healthy bag is not touched because of the others")
end

return T
