-- SPDX-License-Identifier: GPL-3.0-or-later

local F = require("test.fake")
local Coop = require("lib.coop")
local challenge = require("lib.challenge")
local extras = require("lib.extras")
local gamerules = require("lib.gamerules")
local mailbox = require("lib.mailbox")
local mon_lib = require("lib.mon")
local options = require("lib.options")
local pair = require("lib.pair")
local rules = require("lib.rules")
local save = require("lib.save")
local screen = require("lib.screen")
local strings = require("lib.strings")
local tweaks = require("lib.tweaks")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}

local SB1, SB2 = 0x02025000, 0x02024000 -- test/fake.lua's save blocks
local STORAGE = 0x02029808
local LAST_BOX = STORAGE + 4 + 13 * 30 * 80 -- box 14, slot 0

-- A party Pokémon: o = { species, hp, egg, met, lvl (met level), otid }
local function mon(pid, o)
  o = o or {}
  local subs = { G = string.pack("<I2I2I4I4", o.species or 25, o.item or 0, 100, 0), A = ("\0"):rep(12), E = ("\0"):rep(12),
    M = "\0" .. string.char(o.met or 0x10) .. string.pack("<I2", o.lvl or 0) .. ("\0"):rep(8) }
  local base = ("\0"):rep(19) .. string.char(2 | (o.egg and 4 or 0)) .. ("\0"):rep(64) .. string.char(5) .. "\0"
    .. string.pack("<I2", o.hp or 20) .. ("\0"):rep(12)
  return pair.mon_pack(base, pid, o.otid or 7, subs)
end
local function put(m, a, s) for k = 1, #s do m.write8(a + k - 1, s:byte(k)) end end
local function party_pids(m)
  local out = {}
  for i = 0, m.read8(A.gPlayerPartyCount) - 1 do out[#out + 1] = m.read32(A.gPlayerParty + i * 100) end
  return table.concat(out, ",")
end

-- A game in the overworld, free (no script), with this party and a Poké Ball in the bag
local function world(list)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  local m = env.mem
  for i, p in ipairs(list or {}) do put(m, A.gPlayerParty + (i - 1) * 100, p) end
  m.write8(A.gPlayerPartyCount, #(list or {}))
  m.write8(A.sGlobalScriptContextStatus, 2)
  m.write32(challenge.STORAGE_PTR, STORAGE)
  m.write16(SB1 + 0x560, K.ITEM_POKE_BALL); m.write16(SB1 + 0x562, 5)
  local s = save.new(m)
  return env, challenge.new(m, s), s
end
local function battle(m, on, trainer)
  m.write32(A.gMain + 4, on and (A.BattleMainCB2 | 1) or (A.CB2_Overworld | 1))
  m.write32(A.gBattleTypeFlags, trainer and 8 or 0)
end
local function wild(m, species, area, pid, otid)
  put(m, A.gEnemyParty, mon(pid or 0x1234, { species = species, otid = otid }))
  m.write8(A.gMapHeader + challenge.MAPSEC, area)
end
local function dex_owned(m, species, nat)
  m.write16(challenge.NAT_DEX + (species - 1) * 2, nat)
  local a = SB2 + challenge.SB2_OWNED + (nat - 1) // 8
  m.write8(a, m.read8(a) | 1 << ((nat - 1) % 8))
end

-- Fairy (type 23) is Radical Red's own: a type a player may pick there, refused on a game whose data have no Fairy (it could
-- catch nothing), where the rules play "any"
function T.fairy_is_a_players_type_only_on_a_game_that_has_it()
  local romselect = require("lib.romselect")
  local was, data = romselect.current, package.loaded["data.symbols"]
  local env, c = world({ mon(5) })
  local mem = env.mem
  local ok, err = pcall(function()
    romselect.current = { id = "bpee" }
    assert(not rules.valid("mono_p1", "fairy") and not rules.valid("mono_p2", "fairy"), "an original game refuses Fairy")
    assert(rules.merge({ mono_p1 = "fairy" }).mono_p1 == "any" and rules.valid("mono_p1", "dark"))
    romselect.current, package.loaded["data.symbols"] = { id = "rr41" }, require("data.rr41.symbols")
    rules.touch()
    local r = rules.merge({ mono_p1 = "fairy" })
    assert(r.mono_p1 == "fairy", "Radical Red takes Fairy")
    mem.write8(A.gSpeciesInfo + 25 * 28 + 6, 13); mem.write8(A.gSpeciesInfo + 25 * 28 + 7, 13) -- Electric
    wild(mem, 25, 0x13); battle(mem, true)
    local note = c:tick(r, false, true, 0)
    assert(c.no_catch and note:find("type"), "not a Fairy: cannot be caught")
    battle(mem, false); c:tick(r, false, true, 8)
    mem.write8(A.gSpeciesInfo + 25 * 28 + 7, 23) -- Electric / Fairy
    battle(mem, true); c:tick(r, false, true, 16)
    assert(not c.no_catch, "a Fairy second type counts")
  end)
  romselect.current, package.loaded["data.symbols"] = was, data
  rules.touch()
  assert(ok, err)
end

function T.defaults_are_the_original_game()
  for _, k in ipairs({ "own_indoors", "own_text_speed", "own_text_auto", "own_battle_anim", "own_skin", "own_autorun", "own_repel_renew",
      "egg_hatch", "egg_rate", "safari_steps", "safari_balls", "permadeath", "first_encounter", "dupes_clause", "shiny_clause",
      "nickname", "wipe", "soul_link", "mono_p1", "mono_p2", "species_clause", "centers", "conv_candies" }) do
    assert(rules.defaults[k] ~= nil, k)
    assert(rules.is_shared(k) == not (k:find("^own_") or k:find("^conv_")), k .. ": who decides")
  end
  assert(rules.valid("mono_p1", "dragon") and not rules.valid("mono_p1", "mystery") and rules.valid("safari_steps", 0))
  assert(options.CONVENIENCE.candies == "conv_candies")
  -- with every rule at its default, the challenge rules write nothing, in the field or in a battle
  local env, c = world({ mon(1, { hp = 0 }), mon(2) })
  local before = {}
  for a, v in pairs(env.mem.bytes) do before[a] = v end
  local r = rules.merge({})
  for f = 0, 64, 8 do assert(c:tick(r, true, true, f) == nil) end
  wild(env.mem, 25, 0x10)
  for a, v in pairs(env.mem.bytes) do before[a] = v end
  battle(env.mem, true); c:tick(r, false, true, 72); battle(env.mem, false); c:tick(r, true, true, 80)
  before[A.gMain + 4], before[A.gMain + 5], before[A.gMain + 6], before[A.gMain + 7] = nil, nil, nil, nil
  for a, v in pairs(env.mem.bytes) do assert(before[a] == nil or before[a] == v, string.format("0x%08X written", a)) end
  assert(not c.no_catch and c:message(r) == nil)
end

function T.tweaks_write_and_restore()
  local env = F.rom_env()
  local m = env.mem
  for _, c in ipairs(tweaks.CODE) do m.write16(c[1], c[2]) end
  local t = tweaks.new(env)
  local want = { own_indoors = "both", own_autorun = true, egg_hatch = 200, egg_rate = 150, safari_balls = 60, safari_steps = 0,
    nickname = true }
  local r = rules.merge(want)
  r.candy_cap = 25
  t:apply(r, nil)
  assert(m.read16(0x0811A1EC) == 0x46C0 and m.read16(0x08085480) == 0x46C0 and m.read16(0x0808AF76) == 0xD11B)
  assert(m.read16(0x080722D6) == 0x2002 and m.read16(0x080722C4) == 0x2004 and m.read16(0x08070B22) == 0x2142)
  assert(m.read16(0x080FC0E6) == 0x203C and m.read16(0x080FC0EE) == 0x0052 and m.read16(0x080FC15E) == 0x3800)
  assert(m.read16(0x08056CC6) == 0x46C0 and m.read16(0x08056CE6) == 0x46C0)
  assert(m.read16(0x0806C17C) == 0x2819 and m.read16(0x0806C17E) == 0xD224, "Rare Candy: level >= 25 does nothing")
  r = rules.merge({ own_indoors = "run", safari_steps = 1000 }); r.candy_cap = 30
  t:apply(r, nil)
  assert(m.read16(0x0811A1EC) == 0x46C0 and m.read16(0x08085480) == 0xD004 and m.read16(0x080FC0EE) == 0x0092)
  assert(m.read16(0x080FC15E) == 0x3801 and m.read16(0x0806C17C) == 0x281E)
  r = rules.merge({}); r.candy_cap = 0
  t:apply(r, nil)
  for _, c in ipairs(tweaks.CODE) do assert(m.read16(c[1]) == c[2], string.format("0x%08X back", c[1])) end
end

function T.text_speed_and_battle_scene_kept()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  local m = env.mem
  local s = save.new(m)
  local g = gamerules.new(m, s, extras.new(s, function() return {} end))
  m.write8(SB2 + 0x14, 0x21); m.write8(SB2 + 0x15, 0x01) -- mid text, frame 4; sound on
  g:tick(rules.merge({}), true, 0)
  assert(m.read8(SB2 + 0x14) == 0x21 and m.read8(SB2 + 0x15) == 0x01, "the options menu decides")
  g:tick(rules.merge({ own_text_speed = "fast", own_battle_anim = "off" }), true, 8)
  assert(m.read8(SB2 + 0x14) == 0x22 and m.read8(SB2 + 0x15) == 0x05)
  m.write8(SB2 + 0x14, 0x20) -- the player chose slow in the menu: back to fast
  g:tick(rules.merge({ own_text_speed = "fast" }), true, 16)
  assert(m.read8(SB2 + 0x14) == 0x22)
end

function T.repel_renewed_from_the_bag_and_candies_up_to_the_cap()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  local m = env.mem
  local s = save.new(m)
  local own = { own_repel_renew = true }
  local x = extras.new(s, function() return own end)
  local VAR = K.VAR_REPEL_STEP_COUNT - 0x4000
  m.write16(SB1 + 0x560, 83); m.write16(SB1 + 0x562, 2) -- two Super Repels
  F.set_var(env, VAR, 200); x:tick() -- one was used: the kind is known
  F.set_var(env, VAR, 3); x:tick()
  local c = x:plan(true, 30)
  assert(c and c.cmd == mailbox.CMD.GIFT and c.arg == mailbox.GIFT.REMOVE and c.x == 83 and c.obj == 1)
  x:tick()
  assert(x:plan(true, 31) == nil, "one renewal at a time")
  assert(x:done(c, 0, 32) and F.var(env, VAR) == 200, "the counter set once the bag gave one")
  own.own_repel_renew = false
  F.set_var(env, VAR, 2); x:tick()
  assert(x:plan(true, 33) == nil, "off: nothing")
  -- only with the cap on, never flagging the save
  own.conv_candies = true
  assert(x:plan(true, 60) == nil, "no level cap: nothing")
  x.cap_on = true
  c = x:plan(true, 90)
  assert(c and c.x == K.ITEM_RARE_CANDY and c.obj == 99 and c.kind == "conv")
  x:done(c, 0, 91)
  assert(require("lib.cheats").on(s) == false, "the save is not flagged")
end

function T.text_goes_on_by_itself()
  local m = F.mem()
  m.write32(A.gMain + 4, screen.A.CB2_Overworld)
  m.write8(screen.A.ctx_status, 1)
  m.write32(screen.A.ctx + 8, 0x08123456)
  local s = screen.new(m)
  m.write8(screen.A.printer0 + 0x1B, 1); m.write8(screen.A.printer0 + 0x1C, 2) -- a box waiting for A
  s:scene_tick(1, false)
  assert(s:take_inject() == 0, "off")
  s.auto = 60
  s:scene_tick(2, false)
  s:scene_tick(61, false)
  assert(s:take_inject() == 0, "not before the delay")
  s:scene_tick(62, false)
  assert(s:take_inject() == 1, "A after it")
end

function T.permadeath_box_of_the_fallen()
  local env, c = world({ mon(1), mon(2), mon(3) })
  local m = env.mem
  local r = rules.merge({ permadeath = true })
  c:tick(r, true, true, 0)
  battle(m, true, true)
  m.write16(A.gPlayerParty + 100 + 86, 0) -- the second one fainted
  c:tick(r, false, true, 8)
  battle(m, false)
  m.write16(A.gPlayerParty + 100 + 86, 20) -- the whiteout healed it
  local note = c:tick(r, true, true, 16)
  assert(note and note:find("box of the fallen"), tostring(note))
  assert(party_pids(m) == "1,3" and m.read32(LAST_BOX) == 2 and m.read16(LAST_BOX + 30) == challenge.FALLEN)
  assert(m.read32(A.gPlayerParty + 200) == 0, "the last slot emptied")
  -- taken back from the PC: it goes again (the next free slot)
  put(m, A.gPlayerParty + 200, m.readRange(LAST_BOX, 80) .. ("\0"):rep(20)); m.write8(A.gPlayerPartyCount, 3)
  c:tick(r, true, true, 24)
  assert(party_pids(m) == "1,3" and m.read32(LAST_BOX + 80) == 2)
  -- not during a script
  m.write16(A.gPlayerParty + 86, 0); m.write8(A.sGlobalScriptContextStatus, 0)
  c:tick(r, true, true, 32)
  assert(party_pids(m) == "1,3")
end

-- Nincada leaves two Pokémon with one personality and one trainer id: the fall of one is not the other's, whoever comes first
for name, first in pairs({ ninjask = 302, shedinja = 303 }) do
  T["ninjask_and_its_shedinja_fall_apart_" .. name .. "_first"] = function()
    for _, falls in ipairs({ 0, 1 }) do
      local second = 605 - first
      local env, c = world({ mon(1, { species = first }), mon(1, { species = second }), mon(2) })
      local m = env.mem
      local r = rules.merge({ permadeath = true, lives = 5 })
      c:tick(r, true, true, 0)
      battle(m, true, true)
      m.write16(A.gPlayerParty + falls * 100 + 86, 0)
      c:tick(r, false, true, 200)
      assert(c.lives == 4, "one life: " .. tostring(c.lives))
      battle(m, false)
      m.write16(A.gPlayerParty + falls * 100 + 86, 1) -- healed: it stays fallen, the other never was
      c:tick(r, true, true, 400)
      c:tick(r, true, true, 600)
      assert(party_pids(m) == "1,2" and m.read32(LAST_BOX) == 1 and m.read32(LAST_BOX + 80) == 0, party_pids(m))
      local stays = require("lib.mon").species(m.readRange(A.gPlayerParty, 100))
      assert(stays == (falls == 0 and second or first), "the wrong one went: " .. stays .. " stays")
      assert(c.lives == 4, "still one life: " .. tostring(c.lives))
      -- and the other falls later: a life of its own
      battle(m, true, true)
      m.write16(A.gPlayerParty + 86, 0)
      c:tick(r, false, true, 800)
      assert(c.lives == 3, "two fell: " .. tostring(c.lives))
    end
  end
end

-- Every box full: the fallen one stays in the party, but a heal does not bring it back: it goes at the first free slot
function T.with_full_boxes_a_fallen_one_stays_fallen()
  local env, c = world({ mon(1), mon(2) })
  local m = env.mem
  local r = rules.merge({ permadeath = true })
  c:tick(r, true, true, 0)
  local free = c._free_slot
  c._free_slot = function() return nil end
  m.write16(A.gPlayerParty + 100 + 86, 0)
  c:tick(r, true, true, 8)
  assert(party_pids(m) == "1,2", "no room: nobody moves")
  m.write16(A.gPlayerParty + 100 + 86, 20) -- a Pokémon Center
  c:tick(r, true, true, 16)
  c._free_slot = free
  c:tick(r, true, true, 24)
  assert(party_pids(m) == "1" and m.read32(LAST_BOX) == 2, party_pids(m))
end

function T.the_party_is_never_left_empty()
  local env, c = world({ mon(1, { hp = 0 }), mon(9, { egg = true }) })
  local note = c:tick(rules.merge({ permadeath = true }), true, true, 0)
  assert(party_pids(env.mem) == "1,9" and note and note:find("Every Pokémon fell"))
  assert(env.mem.read16(A.gPlayerParty + 30) == challenge.FALLEN, "marked: it goes once another joins")
end

-- 5a: a game with the marks in SaveBlock1's unused area (data tweaks `areas`, FireRed): the same rule, a bit by section
function T.the_area_marks_as_a_bitmap()
  local env, c, s = world({ mon(1) })
  local m = env.mem
  local old = challenge.AREAS
  challenge.AREAS = { off = 0x40 }
  local ok, err = pcall(function()
    local r = rules.merge({ first_encounter = true })
    assert(challenge.area_seen(s, 0x41) == false and challenge.area_seen(s, 0xFF) == false)
    assert(challenge.area_seen(s, 0x100) == nil, "past the 32 bytes: not markable")
    wild(m, 25, 0x41)
    battle(m, true); assert(c:tick(r, false, true, 0) == nil and not c.no_catch, "the first one")
    assert(challenge.area_seen(s, 0x41) == true and challenge.area_seen(s, 0x42) == false and challenge.area_seen(s, 0x40) == false)
    assert(m.read8(SB1 + K.SB1_UNUSED + 0x40 + 8) == 0x02, "section 0x41: byte 8, bit 1")
    assert(s:flag(challenge.area_flag(0x41)) == 0, "no game flag is touched")
    battle(m, false); c:tick(r, true, true, 8)
    battle(m, true)
    local note = c:tick(r, false, true, 16)
    assert(c.no_catch and note:find("area"), "the second one there")
    battle(m, false); c:tick(r, false, true, 24)
    wild(m, 25, 0xC4); battle(m, true); assert(c:tick(r, false, true, 32) == nil and not c.no_catch, "another area")
    assert(challenge.area_seen(s, 0xC4) == true)
  end)
  challenge.AREAS = old
  assert(ok, err)
end

function T.one_encounter_per_area_and_the_clauses()
  local env, c, s = world({ mon(1) })
  local m = env.mem
  local r = rules.merge({ first_encounter = true })
  wild(m, 25, 0x11)
  battle(m, true); assert(c:tick(r, false, true, 0) == nil and not c.no_catch, "the first one")
  assert(s:flag(challenge.area_flag(0x11)) == 1)
  battle(m, false); c:tick(r, true, true, 8)
  battle(m, true)
  local note = c:tick(r, false, true, 16)
  assert(c.no_catch and note:find("area"), "the second one there")
  battle(m, false); c:tick(r, false, true, 24)
  assert(not c.no_catch, "cleared after the battle")
  battle(m, true, true); c:tick(r, false, true, 32)
  assert(not c.no_catch, "a trainer battle is not an encounter")
  battle(m, false); c:tick(r, false, true, 40)
  -- before the first Poké Ball nothing counts
  m.write16(SB1 + 0x562, 0)
  wild(m, 25, 0x12); battle(m, true); c:tick(r, false, true, 48)
  assert(not c.no_catch and s:flag(challenge.area_flag(0x12)) == 0)
  battle(m, false); c:tick(r, false, true, 56); m.write16(SB1 + 0x562, 5)
  -- a shiny counts never and can always be caught (pid ~ otid halves < 8)
  r = rules.merge({ first_encounter = true, shiny_clause = true })
  wild(m, 25, 0x11, 0x00070000, 0x00000000); battle(m, true); c:tick(r, false, true, 64)
  assert(not c.no_catch, "shiny")
  battle(m, false); c:tick(r, false, true, 72)
  -- a species already owned neither counts nor can be caught
  dex_owned(m, 25, 25)
  r = rules.merge({ first_encounter = true, dupes_clause = true })
  wild(m, 25, 0x13); battle(m, true); note = c:tick(r, false, true, 80)
  assert(c.no_catch and note:find("already caught") and s:flag(challenge.area_flag(0x13)) == 0)
  battle(m, false); c:tick(r, false, true, 88)
  -- Player 2 only catches Fire types
  m.write8(A.gSpeciesInfo + 25 * 28 + 6, 13); m.write8(A.gSpeciesInfo + 25 * 28 + 7, 13) -- Electric
  r = rules.merge({ mono_p2 = "fire" })
  battle(m, true); note = c:tick(r, false, false, 96)
  assert(c.no_catch and note:find("type"))
  battle(m, false); c:tick(r, false, true, 104)
  battle(m, true); c:tick(r, false, true, 112)
  assert(not c.no_catch, "Player 1 has no type")
  battle(m, false); c:tick(r, false, true, 120)
  -- what the partner owns ("cl")
  local _, b = world({ mon(5) })
  local rs = rules.merge({ species_clause = true })
  local msg = c:message(rs)
  assert(msg and msg.t == "cl" and msg.c and msg.f == nil and c:message(rs) == nil, "sent once")
  b:on_message(msg)
  wild(b.mem, 25, 0x20); b.mem.write16(challenge.NAT_DEX + 24 * 2, 25)
  battle(b.mem, true); note = b:tick(rs, false, true, 0)
  assert(b.no_catch and note:find("partner"))
end

function T.soul_link_takes_the_linked_one()
  local envA, a = world({ mon(1, { met = 0x11 }), mon(2, { met = 0x12 }) })
  local envB, b = world({ mon(5, { met = 0x11 }), mon(6, { met = 0x13 }) })
  local r = rules.merge({ soul_link = true })
  a:tick(r, true, true, 0)
  battle(envA.mem, true); envA.mem.write16(A.gPlayerParty + 86, 0); a:tick(r, false, true, 8)
  battle(envA.mem, false); a:tick(r, true, true, 200)
  assert(party_pids(envA.mem) == "2")
  local msg = a:message(r)
  assert(msg and msg.f, "the fallen areas go out")
  b:on_message(msg)
  local note = b:tick(r, true, false, 0)
  assert(party_pids(envB.mem) == "6" and envB.mem.read32(LAST_BOX) == 5 and note:find("Soul Link"), tostring(note))
end

function T.soul_link_failed_first_encounter_travels()
  local envA, a = world({ mon(1, { met = 0x11 }) })
  local envB, b = world({ mon(5, { met = 0x11 }), mon(6, { met = 0x13 }) })
  local r = rules.merge({ soul_link = true, first_encounter = true })
  a:tick(r, true, true, 0)
  wild(envA.mem, 25, 0x13, 0x777)
  battle(envA.mem, true); a:tick(r, false, true, 8)
  battle(envA.mem, false); a:tick(r, true, true, 16) -- fled or lost: nothing caught
  assert(challenge.area_failed(a.save, 0x13), "the area is failed")
  local msg = a:message(r)
  assert(msg and msg.f, "the failed area goes out")
  b:on_message(msg)
  b:tick(r, true, false, 0)
  assert(party_pids(envB.mem) == "5" and envB.mem.read32(LAST_BOX) == 6, "the partner's one from there is buried")
end

function T.soul_link_a_caught_first_encounter_is_not_failed()
  local envA, a = world({ mon(1, { met = 0x11 }) })
  local r = rules.merge({ soul_link = true, first_encounter = true })
  a:tick(r, true, true, 0)
  wild(envA.mem, 25, 0x13, 0x777)
  battle(envA.mem, true); a:tick(r, false, true, 8)
  put(envA.mem, A.gPlayerParty + 100, mon(0x777, { met = 0x13 })); envA.mem.write8(A.gPlayerPartyCount, 2) -- caught
  battle(envA.mem, false); a:tick(r, true, true, 16)
  assert(challenge.area_seen(a.save, 0x13), "the area is spent")
  assert(not challenge.area_failed(a.save, 0x13), "a catch must not fail the area for the pair")
end

function T.a_pair_capture_leaves_the_other_players_encounter_to_come()
  local env, c = world({ mon(1, { met = 0x11 }) })
  local r = rules.merge({ soul_link = true, first_encounter = true })
  c:tick(r, true, true, 0)
  wild(env.mem, 25, 0x13, 0x777)
  battle(env.mem, true); c:tick(r, false, true, 8)
  assert(challenge.area_seen(c.save, 0x13), "used while the battle runs")
  c:caught(false) -- the partner threw the Ball
  assert(not challenge.area_seen(c.save, 0x13), "this player's encounter is still to come")
  battle(env.mem, false); c:tick(r, true, true, 16)
  assert(not challenge.area_failed(c.save, 0x13))
  battle(env.mem, true); c:tick(r, false, true, 24)
  assert(not c.no_catch and challenge.area_seen(c.save, 0x13), "the next one there counts")
  c:caught(true) -- and this one threw it
  assert(challenge.area_seen(c.save, 0x13), "the thrower's area stays used")
end

-- Two players who just left Route 101 with their starters (met there at level 5): { env, challenge } each, and `talk` hands each one's "cl" over
local ROUTE_101 = 0x10
local function starters()
  local r = rules.merge({ soul_link = true, first_encounter = true })
  local out = { r = r, frame = 0 }
  for i, pid in ipairs({ 0xA1, 0xB1 }) do
    local env, c = world({ mon(pid, { met = ROUTE_101, lvl = 5, otid = i }) })
    out[i] = { m = env.mem, c = c, otid = i }
  end
  function out.walk() -- everybody free in the overworld, long enough for the slow look, then the messages
    for _ = 1, 3 do
      for i = 1, 2 do
        out.frame = out.frame + 200
        out[i].note = out[i].c:tick(r, true, i == 1, out.frame) or out[i].note
      end
      local a, b = out[1].c:message(r), out[2].c:message(r)
      if a then out[2].c:on_message(a) end
      if b then out[1].c:on_message(b) end
    end
  end
  function out.meet(i, area, pid, caught, lvl) -- a first wild battle there, with a catch or without
    local p = out[i]
    wild(p.m, 30, area, pid, p.otid)
    battle(p.m, true); p.c:tick(r, false, i == 1, out.frame)
    if caught then
      local n = p.m.read8(A.gPlayerPartyCount)
      put(p.m, A.gPlayerParty + n * 100, mon(pid, { species = 30, met = area, lvl = lvl or 3, otid = p.otid }))
      p.m.write8(A.gPlayerPartyCount, n + 1)
    end
    battle(p.m, false)
  end
  function out.faint(i, slot)
    local p = out[i]
    battle(p.m, true, true); p.m.write16(A.gPlayerParty + slot * 100 + 86, 0); p.c:tick(r, false, i == 1, out.frame)
    battle(p.m, false)
  end
  function out.pids(i) return party_pids(out[i].m) end
  function out.marked(i, slot) return mon_lib.marked_at(out[i].m, A.gPlayerParty + slot * 100) end
  out.walk()
  return out
end

function T.soul_link_a_failed_starter_area_leaves_both_starters()
  local w = starters()
  w.meet(1, ROUTE_101, 0xA2, false)
  w.walk()
  assert(challenge.area_failed(w[1].c.save, ROUTE_101), "the area is failed for the pair")
  for i = 1, 2 do assert(not w.marked(i, 0), "starter of player " .. i .. " marked as fallen") end
  w.meet(1, 0x11, 0xA3, true); w.walk()
  w.meet(2, 0x11, 0xB3, true); w.walk()
  assert(w.pids(1) == "161,163" and w.pids(2) == "177,179", "each keeps the starter and the catch: " .. w.pids(1) .. " / " .. w.pids(2))
  for i = 1, 2 do assert(not w.marked(i, 0) and not w.marked(i, 1), "player " .. i) end
end

function T.soul_link_a_catch_in_the_starter_area_still_falls()
  local w = starters()
  w.meet(2, ROUTE_101, 0xB2, true); w.walk()
  assert(w.pids(2) == "177,178")
  w.meet(1, ROUTE_101, 0xA2, false); w.walk()
  assert(w.pids(2) == "177" and w[2].m.read32(LAST_BOX) == 0xB2, "the partner's catch goes, the starter stays: " .. w.pids(2))
  assert(not w.marked(1, 0) and not w.marked(2, 0))
end

-- settings.md wild_level can bring the wild Pokémon of the first route up to the starter's level
function T.soul_link_a_level_5_catch_there_is_not_the_starter()
  local w = starters()
  w.meet(1, ROUTE_101, 0xA2, true, 5); w.meet(2, ROUTE_101, 0xB2, true, 5); w.walk()
  w.faint(1, 1); w.walk()
  assert(w.pids(1) == "161" and w.pids(2) == "177", "the two catches fall, the starters stay: " .. w.pids(1) .. " / " .. w.pids(2))
end

function T.soul_link_a_fallen_starter_takes_the_partners()
  local w = starters()
  w.meet(1, ROUTE_101, 0xA2, true); w.meet(2, ROUTE_101, 0xB2, true); w.walk()
  assert(w.pids(1) == "161,162" and w.pids(2) == "177,178")
  w.faint(1, 0); w.walk()
  assert(w.pids(1) == "162", w.pids(1))
  assert(w.pids(2) == "178" and w[2].m.read32(LAST_BOX) == 0xB1, "the starters are a pair, the two catches another: " .. w.pids(2))
  assert(w[2].note:find("Soul Link"), tostring(w[2].note))
end

-- Before the starter was told apart, a failed encounter there marked both: player 1 still has only the starter (it stays, marked),
-- player 2 caught another one and the starter went to box 14
local function old_save(w)
  challenge.mark_failed(w[1].c.save, ROUTE_101)
  for i = 1, 2 do
    w[i].c.save.mem.write8(w[i].c.save:home() + challenge.STARTER_OFF + 2, 0) -- not looked at yet
    mon_lib.mark_at(w[i].m, A.gPlayerParty)
    w[i].c:reset()
  end
  put(w[2].m, A.gPlayerParty + 100, mon(0xB3, { met = 0x11, otid = 2 })); w[2].m.write8(A.gPlayerPartyCount, 2)
  w[2].c:_to_box(0, LAST_BOX)
end

function T.soul_link_an_old_save_gets_its_starters_back()
  local w = starters()
  old_save(w)
  w.walk()
  assert(not w.marked(1, 0) and w[1].note:find("starter"), "in the party: " .. tostring(w[1].note))
  assert(w[2].m.read32(LAST_BOX) == 0xB1 and not mon_lib.marked_at(w[2].m, LAST_BOX) and w[2].note:find("starter"), "in the box: " .. tostring(w[2].note))
  put(w[2].m, A.gPlayerParty + 100, mon(0xB1, { met = ROUTE_101, lvl = 5, otid = 2 })); w[2].m.write8(A.gPlayerPartyCount, 2) -- taken out
  w.walk()
  assert(w.pids(2) == "179,177" and not w.marked(2, 1), "it stays in the party: " .. w.pids(2))
  w.faint(1, 0); w.walk() -- only once: from here on a fallen starter is a fallen starter
  assert(w.marked(1, 0) and w.pids(2) == "179", "the partner's falls with it: " .. w.pids(2))
end

function T.soul_link_an_old_save_keeps_a_starter_that_really_fell()
  local w = starters()
  old_save(w)
  w[1].m.write8(w[1].c.save:home() + challenge.FAILED_OFF + ROUTE_101 // 8, 0) -- no encounter failed there
  w[1].note, w[2].note = nil, nil
  w.walk()
  assert(w.marked(1, 0) and mon_lib.marked_at(w[2].m, LAST_BOX), "both stay fallen")
end

function T.every_game_knows_the_area_of_its_starter()
  assert(challenge.STARTER_SEC == ROUTE_101, "Emerald: Route 101")
  for id, code in pairs({ bpre = "BPR", bpge = "BPG", rr41 = "BPR" }) do
    assert(dofile("lua/data/" .. id .. "/expected.lua").gameCode:sub(1, 3) == code and challenge.STARTER_SECS[code] == 0x58, id .. ": Pallet Town")
  end
end

function T.a_trio_keeps_both_partners_rule_state()
  local envB, b = world({ mon(5, { met = 0x11 }), mon(6, { met = 0x13 }), mon(7, { met = 0x20 }) })
  local r = rules.merge({ soul_link = true })
  local function areas(sec)
    local t = {}
    for i = 1, 32 do t[i] = 0 end
    t[sec // 8 + 1] = 1 << (sec % 8)
    return pair.hex(string.char(table.unpack(t)))
  end
  b:on_message({ t = "cl", from = 1, f = areas(0x11), ty = 1 << 10 })
  b:on_message({ t = "cl", from = 2, f = areas(0x13), ty = 1 << 11 })
  assert(b.peer_t == (1 << 10 | 1 << 11), "both partners' types: " .. tostring(b.peer_t))
  b:tick(r, true, false, 0)
  assert(party_pids(envB.mem) == "7", "the fallen areas of both: " .. party_pids(envB.mem))
end

-- A pair wild battle cut by the connection is void: hold is set while the cable is still closing it
function T.a_cut_pair_battle_spends_no_area()
  local env, a = world({ mon(1, { met = 0x11 }) })
  local r = rules.merge({ soul_link = true, first_encounter = true })
  local function fight(sec, frame)
    wild(env.mem, 25, sec, 0x777)
    local before = challenge.area_failed(a.save, sec)
    battle(env.mem, true); a.hold = true; a:tick(r, false, true, frame)
    battle(env.mem, false); a:tick(r, false, true, frame + 8) -- home, the cable not closed yet
    assert(challenge.area_failed(a.save, sec) == before, "nothing is decided while the cable is open")
  end
  fight(0x13, 8)
  a:void(); a.hold = false; a:tick(r, true, true, 24)
  assert(not challenge.area_seen(a.save, 0x13) and not challenge.area_failed(a.save, 0x13), "the area is free again")
  -- the same battle not cut: it counts
  fight(0x13, 40)
  a.hold = false; a:tick(r, true, true, 56)
  assert(challenge.area_seen(a.save, 0x13) and challenge.area_failed(a.save, 0x13), "a finished battle counts")
  -- an area spent before stays spent when a later battle there is cut
  fight(0x20, 72); a.hold = false; a:tick(r, true, true, 88)
  fight(0x20, 104); a:void(); a.hold = false
  assert(challenge.area_seen(a.save, 0x20) and challenge.area_failed(a.save, 0x20), "only the cut battle's mark is undone")
end

-- A pair battle cut before it began has marked nothing: the area an earlier battle spent, finished long ago, stays spent
function T.a_cut_before_the_battle_frees_no_older_area()
  local env, a = world({ mon(1, { met = 0x11 }) })
  local r = rules.merge({ first_encounter = true })
  wild(env.mem, 25, 0x13, 0x777)
  battle(env.mem, true); a:tick(r, false, true, 8)
  battle(env.mem, false); a:tick(r, true, true, 16)
  assert(challenge.area_seen(a.save, 0x13), "the battle spends its area")
  a.hold = true; a:tick(r, false, true, 24) -- a pair battle is starting: the cable is open, no battle yet
  a:void(); a.hold = false; a:tick(r, true, true, 32)
  assert(challenge.area_seen(a.save, 0x13), "and it stays spent")
end

-- The departed take their rule state with them; a short drop (no forget) keeps it
function T.a_partner_who_left_stops_counting()
  local _, b = world({ mon(5) })
  b:on_message({ t = "cl", from = 1, ty = 1 << 10 })
  b:on_message({ t = "cl", from = 2, ty = 1 << 11 })
  b:forget(1)
  assert(b.peer_t == 1 << 11, "seat 1 left: " .. tostring(b.peer_t))
  b:forget()
  assert(b.peer_t == nil and next(b.peers) == nil, "a pair's partner left: " .. tostring(b.peer_t))
end

function T.centers_do_not_heal()
  local env, c, s = world({ mon(1, { hp = 3 }) })
  local m = env.mem
  local r = rules.merge({ centers = "none" })
  c:tick(r, true, true, 0)
  m.write8(A.sGlobalScriptContextStatus, 0) -- the nurse's script: the visit is counted, then the heal
  s:add_stat(challenge.STAT_CENTER, 1)
  c:tick(r, true, true, 8)
  m.write16(A.gPlayerParty + 86, 20)
  assert(c:tick(r, true, true, 16) == nil)
  m.write8(A.sGlobalScriptContextStatus, 2)
  local note = c:tick(r, true, true, 24)
  assert(note and m.read16(A.gPlayerParty + 86) == 3, "the heal undone")
  -- unlimited: the nurse heals
  s:add_stat(challenge.STAT_CENTER, 1); m.write16(A.gPlayerParty + 86, 20)
  c:tick(rules.merge({}), true, true, 32)
  assert(m.read16(A.gPlayerParty + 86) == 20)
end

function T.centers_one_per_town()
  local env, c, s = world({ mon(1, { hp = 3 }) })
  local m = env.mem
  local r = rules.merge({ centers = "city" })
  m.write8(A.gMapHeader + challenge.MAPSEC, 0x10)
  c:tick(r, true, true, 0)
  local function visit(frame)
    m.write16(A.gPlayerParty + 86, 3)
    m.write8(A.sGlobalScriptContextStatus, 0)
    s:add_stat(challenge.STAT_CENTER, 1)
    c:tick(r, true, true, frame)
    m.write16(A.gPlayerParty + 86, 20) -- the nurse heals
    m.write8(A.sGlobalScriptContextStatus, 2)
    return c:tick(r, true, true, frame + 8)
  end
  assert(visit(8) == nil and m.read16(A.gPlayerParty + 86) == 20, "the first visit to a town heals")
  assert(visit(24) and m.read16(A.gPlayerParty + 86) == 3, "the second one in the same town does not")
  m.write8(A.gMapHeader + challenge.MAPSEC, 0x11)
  assert(visit(40) == nil and m.read16(A.gPlayerParty + 86) == 20, "another town heals")
end

function T.a_fallen_mark_leaves_the_pair_battle()
  local env = world({ mon(1), mon(2), mon(3) })
  env.mem.write16(A.gPlayerParty + 100 + 30, challenge.FALLEN)
  assert(table.concat(pair.eligible(env.mem.readRange(A.gPlayerParty, 300), 3), ",") == "1,3")
end

function T.the_stub_refuses_balls_and_a_lost_pair_retries()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  local co = Coop.new(env)
  battle(env.mem, true) -- set at the battle's start by the challenge rules (lib/challenge.lua)
  co.challenge.no_catch = true
  co:_challenge_tick()
  assert(co.box:u8("XFLAGS") & 4 == 4, "XF_NO_CATCH")
  env.mem.write32(A.gMain + 4, 0x081AAD5D) -- the bag, opened from the battle (pret CB2_Bag): still refused
  co:_challenge_tick()
  assert(co.box:u8("XFLAGS") & 4 == 4, "XF_NO_CATCH in the bag")
  battle(env.mem, false)
  co:_challenge_tick()
  assert(co.box:u8("XFLAGS") == 0)
  -- a lost pair battle with no joint save: the whiteout stands, said once
  co.pair.rules = { wipe = "retry" }
  co.is_host, co.in_room, co.partner_present = true, true, true
  co._partner_ok = function() return true end
  co._cp_still = function() return true end
  co.pair.results[1] = { lost = true }
  co:_wipe_tick(co:_rules())
  assert(co.wipe_due == nil and env.notices[#env.notices] == require("lib.strings").get("note.cp_lost_nosave"), tostring(env.notices[#env.notices]))
  -- with one: the newest both have is loaded
  local loaded
  co.cp = { newest_of = function(_, _, both) return both.a3 and "a3" or both.a2 and "a2" end, find = function() return { t = 0 }, nil end }
  co.cp_pair, co.cp_both = "p", { a2 = true }
  co._cp_begin_load = function(_, id, _, auto) loaded = { id, auto }; return true end
  co.pair.results[2] = { lost = false }
  co:_wipe_tick(co:_rules())
  assert(loaded == nil, "a won battle does nothing")
  co.pair.results[3] = { lost = true }
  co:_wipe_tick(co:_rules())
  assert(loaded and loaded[1] == "a2" and loaded[2] == true)
end

--
function T.gifts_spend_their_area()
  local env, c, s = world({ mon(1, { met = 0x20 }) })
  local m = env.mem
  local r = rules.merge({ first_encounter = true, gifts_count = true })
  c:tick(r, true, true, 0)
  assert(s:flag(challenge.area_flag(0x20)) == 0, "the first look only learns the party")
  put(m, A.gPlayerParty + 100, mon(2, { met = 0x21 })); m.write8(A.gPlayerPartyCount, 2)
  c:tick(r, true, true, 8)
  assert(s:flag(challenge.area_flag(0x21)) == 1, "a gift spends its area")
  wild(m, 25, 0x21); battle(m, true)
  local note = c:tick(r, false, true, 16)
  assert(c.no_catch and note:find("area"))
  battle(m, false); c:tick(r, true, true, 24)
  -- off: nothing is marked
  put(m, A.gPlayerParty + 200, mon(3, { met = 0x22 })); m.write8(A.gPlayerPartyCount, 3)
  c:tick(rules.merge({ first_encounter = true }), true, true, 32)
  assert(s:flag(challenge.area_flag(0x22)) == 0)
end

function T.unique_primary_type_across_the_pair()
  local env, c = world({ mon(1, { species = 4 }) })
  local m = env.mem
  m.write8(A.gSpeciesInfo + 4 * 28 + 6, 10) -- Fire
  m.write8(A.gSpeciesInfo + 25 * 28 + 6, 13) -- Electric
  m.write8(A.gSpeciesInfo + 7 * 28 + 6, 11) -- Water
  local r = rules.merge({ unique_type = true })
  assert(c:party_types() == 1 << 10)
  wild(m, 25, 0x30); battle(m, true); assert(c:tick(r, false, true, 0) == nil and not c.no_catch, "Electric is free")
  battle(m, false); c:tick(r, true, true, 8)
  wild(m, 4, 0x31); battle(m, true)
  local note = c:tick(r, false, true, 16)
  assert(c.no_catch and note == require("lib.strings").get("note.nc_unique"), "Fire is taken by the own party")
  battle(m, false); c:tick(r, true, true, 24)
  -- the types of the other party come in "cl"
  local envB, b = world({ mon(5, { species = 7 }) })
  envB.mem.write8(A.gSpeciesInfo + 7 * 28 + 6, 11)
  local msg = b:message(r)
  assert(msg and msg.ty == 1 << 11, tostring(msg and msg.ty))
  c:on_message(msg)
  wild(m, 7, 0x32); battle(m, true); note = c:tick(r, false, true, 32)
  assert(c.no_catch and note == require("lib.strings").get("note.nc_unique"), "Water is taken by the partner")
  battle(m, false); c:tick(r, true, true, 40)
  c:on_message({ t = "cl", ty = "x" })
  assert(c.peer_t == nil, "a bad mask is dropped")
end

function T.lives_count_the_fallen()
  local env, c, s = world({ mon(1), mon(2) })
  local m = env.mem
  local r = rules.merge({ lives = 3, lives_badge = 1 })
  assert(rules.valid("lives", 20) and not rules.valid("lives", 51) and rules.valid("centers", "limit"))
  c:tick(r, true, true, 0)
  assert(c.lives == 3 and c.lives_max == 3)
  battle(m, true); c:tick(r, false, true, 8)
  m.write16(A.gPlayerParty + 86, 0); c:tick(r, false, true, 200)
  assert(c.lives == 2, "a fallen costs a life in the battle: " .. tostring(c.lives))
  battle(m, false); c:tick(r, true, true, 400)
  assert(party_pids(m) == "2" and m.read16(LAST_BOX + 30) == challenge.FALLEN, "lives turn permadeath on")
  c:tick(r, true, true, 600)
  assert(c.lives == 2, "the boxed one still counts")
  s:write_flag(K.BADGE1_FLAG, 1)
  c:tick(r, true, true, 800)
  assert(c.lives == 3 and c.lives_max == 4, "a badge gives one")
  -- a fresh object (a reload, a reconnection) counts the same
  local c2 = challenge.new(m, s)
  c2:tick(r, true, true, 0)
  assert(c2.lives == 3)
  local note = c2:tick(rules.merge({ lives = 1 }), true, true, 200)
  assert(c2.lives == 0 and note and note:find("No lives"), tostring(note))
  assert(c2:tick(rules.merge({ lives = 1 }), true, true, 400) == nil, "said once")
  c2:tick(rules.merge({}), true, true, 600)
  assert(c2.lives == nil, "off: no lives in the feed")
end

function T.centers_limit_counts_the_heals()
  local env, c, s = world({ mon(1, { hp = 3 }) })
  local m = env.mem
  local r = rules.merge({ centers = "limit", centers_max = 1 })
  c:tick(r, true, true, 0)
  m.write8(A.sGlobalScriptContextStatus, 0); s:add_stat(challenge.STAT_CENTER, 1)
  c:tick(r, true, true, 8); m.write16(A.gPlayerParty + 86, 20); m.write8(A.sGlobalScriptContextStatus, 2)
  assert(c:tick(r, true, true, 16) == nil and m.read16(A.gPlayerParty + 86) == 20, "the first heal is allowed")
  m.write16(A.gPlayerParty + 86, 3)
  m.write8(A.sGlobalScriptContextStatus, 0); s:add_stat(challenge.STAT_CENTER, 1)
  c:tick(r, true, true, 24); m.write16(A.gPlayerParty + 86, 20); m.write8(A.sGlobalScriptContextStatus, 2)
  local note = c:tick(r, true, true, 32)
  assert(note and m.read16(A.gPlayerParty + 86) == 3, "the second is undone")
end

function T.a_cancelled_battle_keeps_its_deaths()
  local env, c = world({ mon(1), mon(2), mon(3) })
  local m = env.mem
  local backup = m.readRange(A.gPlayerParty, 600)
  local r = rules.merge({ lives = 5 })
  c:tick(r, true, true, 0)
  battle(m, true, true)
  m.write16(A.gPlayerParty + 100 + 86, 0)
  c:tick(r, false, true, 8)
  battle(m, false)
  put(m, A.gPlayerParty, backup) -- the cancel: the party as it was before the battle, the fainted one at full HP
  m.write8(A.sGlobalScriptContextStatus, 0) -- not free yet (the pause box while the partner is away)
  c:tick(r, true, true, 200)
  assert(m.read16(A.gPlayerParty + 100 + 30) == challenge.FALLEN and c.lives == 4, "marked at once: " .. tostring(c.lives))
  m.write8(A.sGlobalScriptContextStatus, 2)
  c:tick(r, true, true, 300)
  assert(party_pids(m) == "1,3" and m.read32(LAST_BOX) == 2 and m.read16(LAST_BOX + 30) == challenge.FALLEN, party_pids(m))
  c:tick(r, true, true, 400)
  assert(c.lives == 4, tostring(c.lives))
end

-- A real client over this world, for the pieces that live in lib/coop (a load, the partner's "hi", the pair results)
local function client(env)
  local c = Coop.new(env)
  c.challenge.mem, c.challenge.save = env.mem, c.save
  return c
end

function T.a_load_forgets_the_deaths_it_undid()
  local env = world({ mon(1), mon(2) })
  local m, c = env.mem, client(env)
  local ch, r = c.challenge, rules.merge({ permadeath = true })
  ch:tick(r, true, true, 0)
  battle(m, true); m.write16(A.gPlayerParty + 86, 0); ch:tick(r, false, true, 8)
  c:_new_life() -- an older checkpoint is loaded mid-battle (a lost battle with "retry", or by hand)
  put(m, A.gPlayerParty, mon(1)); battle(m, false)
  ch:tick(r, true, true, 16)
  assert(party_pids(m) == "1,2" and m.read16(A.gPlayerParty + 30) ~= challenge.FALLEN, party_pids(m))
end

function T.a_load_forgets_what_the_partner_said_before_it()
  local env = world({ mon(5, { met = 0x11 }), mon(6, { met = 0x13 }) })
  local m, c = env.mem, client(env)
  local ch, r = c.challenge, rules.merge({ soul_link = true })
  ch:on_message({ t = "cl", f = ("00"):rep(2) .. "02" .. ("00"):rep(29) }) -- area 0x11 fell (byte 2, bit 1)
  assert(ch.peer_f)
  c:_new_life() -- both games go back to before that death
  ch:tick(r, true, false, 0)
  assert(party_pids(m) == "5,6", "a death the load undid is not applied again: " .. party_pids(m))
end

function T.the_partners_new_life_drops_its_old_fallen_and_hears_ours_again()
  local env = world({ mon(1) })
  local _, b = world({ mon(5) })
  local r = rules.merge({ species_clause = true })
  b:peer_life(nil, "aaaa0001")
  b:on_message({ t = "cl", ty = 4, l = "aaaa0001" })
  assert(b:message(r, "me") ~= nil and b:message(r, "me") == nil)
  b:peer_life(nil, "aaaa0001")
  assert(b.peer_t == 4 and b:message(r, "me") == nil, "the same life: nothing changes")
  b:peer_life(nil, "bbbb0002")
  assert(b.peer_t == nil, "the old game's word is gone")
  local msg = b:message(r, "me")
  assert(msg and msg.l == "me", "and theirs hears ours again")
  b:on_message({ t = "cl", ty = 8, l = "cccc0003" }) -- it came before the "hi" that names that life
  b:peer_life(nil, "cccc0003")
  assert(b.peer_t == 8)
  local c = client(env)
  c.challenge:on_message({ t = "cl", ty = 4, l = "aaaa0001" })
  c.in_room = true
  c:_on_hi({ l = "dddd0004" })
  assert(c.challenge.peer_t == nil, "Coop:_on_hi tells the tracker")
end

function T.a_last_one_that_fainted_of_poison_stays_dead_after_the_whiteout()
  local env, c = world({ mon(1), mon(2) })
  local m, r = env.mem, rules.merge({ permadeath = true })
  c:tick(r, true, true, 0)
  m.write8(A.sGlobalScriptContextStatus, 0) -- the poison message is up
  m.write16(A.gPlayerParty + 86, 0); c:tick(r, true, true, 8)
  m.write16(A.gPlayerParty + 86, 20); m.write8(A.sGlobalScriptContextStatus, 2) -- the whiteout healed the party
  c:tick(r, true, true, 16)
  assert(party_pids(m) == "2" and m.read32(LAST_BOX) == 1, party_pids(m))
end

function T.the_last_one_to_faint_in_a_lost_pair_battle_is_seen_before_the_heal()
  local env = world({ mon(1), mon(2) })
  local m, c = env.mem, client(env)
  local ch, p, r = c.challenge, c.pair, rules.merge({ permadeath = true, lives = 2 })
  c._rules = function() return r end
  ch:tick(r, true, true, 0)
  -- the battle's party comes back with both fainted and the heal follows in the next frame, between two looks of the rules
  p.o, p.sel, p.base, p.r, p.active_rules = { id = 1 }, { 1, 2 }, 0, { outcome = pair.OUTCOME.LOST, lost = true }, r
  p.backup = pair.party_bytes(m)
  for slot = 0, 1 do m.write16(A.gPlayerParty + slot * 100 + 86, 0) end
  p.battle = pair.party_bytes(m)
  p:merge()
  assert(p.state == "heal", tostring(p.state))
  for slot = 0, 1 do m.write16(A.gPlayerParty + slot * 100 + 86, 20) end
  ch:tick(r, true, true, 200)
  assert(party_pids(m) == "1" and m.read32(LAST_BOX) == 2 and ch.lives == 0, party_pids(m) .. " lives " .. tostring(ch.lives))
end

function T.a_friendly_duel_kills_nobody()
  local env, c = world({ mon(1), mon(2) })
  local m, r = env.mem, rules.merge({ permadeath = true, lives = 3 })
  c:tick(r, true, true, 0)
  c.friendly = true
  battle(m, true, true); m.write16(A.gPlayerParty + 86, 0); c:tick(r, false, true, 200)
  assert(c.lives == 3, tostring(c.lives))
  put(m, A.gPlayerParty, mon(1)); battle(m, false); c.friendly = false
  c:tick(r, true, true, 400)
  assert(party_pids(m) == "1,2", party_pids(m))
end

function T.the_partners_fainted_in_a_pair_battle_cost_no_life_here()
  local env, c = world({ mon(1) })
  local m, r = env.mem, rules.merge({ lives = 1 })
  c:tick(r, true, true, 0)
  battle(m, true, true)
  put(m, A.gPlayerParty + 100, mon(99, { hp = 0 })); m.write8(A.gPlayerPartyCount, 2) -- the battle party holds the partner's
  local note = c:tick(r, false, true, 200)
  assert(c.lives == 1 and note == nil, tostring(c.lives))
end

function T.a_catching_lesson_is_nobodys_encounter()
  local env, c = world({ mon(1) })
  local m, r = env.mem, rules.merge({ first_encounter = true, soul_link = true })
  for i, flag in ipairs({ 0x200, 0x8000, 0x10000 }) do -- Wally or the old man, the ghost, Teachy TV
    wild(m, 25, 0x11 + i, 0x500 + i)
    battle(m, true); m.write32(A.gBattleTypeFlags, flag); c:tick(r, false, true, 16 * i)
    battle(m, false); c:tick(r, true, true, 16 * i + 8)
    assert(not challenge.area_seen(c.save, 0x11 + i) and not challenge.area_failed(c.save, 0x11 + i), "flag " .. flag)
  end
end

function T.a_pair_capture_fails_the_area_for_neither_player()
  for _, mine in ipairs({ true, false }) do -- this player threw at the second wild Pokémon, or the partner caught
    local env = world({ mon(1) })
    local m, c = env.mem, client(env)
    local ch, r = c.challenge, rules.merge({ soul_link = true, first_encounter = true })
    ch:tick(r, true, true, 0)
    wild(m, 25, 0x13, 0x777); put(m, A.gEnemyParty + 300, mon(0x888, { met = 0x13 }))
    battle(m, true); ch:tick(r, false, true, 8)
    c.pair.pump = function() return { wild = true, outcome = pair.OUTCOME.CAUGHT, sent = 0, recv = 0 } end
    c:_pump_pair()
    if mine then put(m, A.gPlayerParty + 100, mon(0x888, { met = 0x13 })); m.write8(A.gPlayerPartyCount, 2) end
    battle(m, false); ch:tick(r, true, true, 16)
    assert(challenge.area_seen(ch.save, 0x13) and not challenge.area_failed(ch.save, 0x13), tostring(mine))
  end
end

function T.a_shiny_second_wild_pokemon_stays_catchable()
  local env, c = world({ mon(1) })
  local m, r = env.mem, rules.merge({ first_encounter = true, shiny_clause = true })
  challenge.area_mark(c.save, 0x14)
  wild(m, 25, 0x14, 0x12340000, 7)
  put(m, A.gEnemyParty + 300, mon(0x00070001, { species = 25, otid = 7 })) -- shiny: pid halves ^ otid halves < 8
  battle(m, true); c:tick(r, false, true, 8)
  assert(not c.no_catch, "the shiny one may be caught")
end

function T.a_fallen_one_with_no_hp_does_not_stop_the_whiteout()
  local env = world({ mon(1, { hp = 0 }), mon(2, { hp = 0 }) })
  local m, c = env.mem, client(env)
  m.write16(A.gPlayerParty + 30, challenge.FALLEN) -- the one permadeath kept: the last must not be boxed
  assert(c:_ko_none(), "nothing stands: the whiteout is due")
  m.write16(A.gPlayerParty + 86, 20) -- the marked one has HP: it still fights alone
  assert(not c:_ko_none() and c:_none_to_pair(), "but never in a pair battle")
  m.write16(A.gPlayerParty + 186, 20) -- a healthy one beside it
  assert(not c:_none_to_pair())
end

-- no_held_items: a held item goes back to the bag through the game's own AddBagItem (the stub's gift command), and only
-- leaves the Pokemon once the game says the bag took it
local function held(m, slot) return mon_lib.item(m.readRange(A.gPlayerParty + slot * 100, 100)) end
local function held_world(list)
  local env, c, s = world(list)
  c.orders = extras.new(s, function() return rules.merge({}) end)
  return env.mem, c, c.orders
end
local function answer(ex, result) return ex:done(table.remove(ex.q, 1), result, 16) end

function T.no_held_items_sends_a_held_item_to_the_bag()
  local m, c, ex = held_world({ mon(1), mon(2, { item = 200 }) })
  local r = rules.merge({ no_held_items = true })
  c:tick(r, true, true, 8)
  assert(#ex.q == 1 and ex.q[1].arg == mailbox.GIFT.ADD and ex.q[1].x == 200 and ex.q[1].obj == 1, "one of it into the bag")
  assert(held(m, 1) == 200, "still held until the bag took it")
  c:tick(r, true, true, 16)
  assert(#ex.q == 1, "asked once")
  assert(answer(ex, 0) == strings.get("note.held_off"))
  assert(held(m, 1) == 0 and mon_lib.valid(m.readRange(A.gPlayerParty + 100, 100)), "taken off, the Pokemon still whole")
end

function T.no_held_items_keeps_the_item_when_the_bag_is_full()
  local m, c, ex = held_world({ mon(1, { item = 200 }) })
  local r = rules.merge({ no_held_items = true })
  c:tick(r, true, true, 8)
  assert(answer(ex, 1) == strings.get("note.bag_full"))
  assert(held(m, 0) == 200)
  c:tick(r, true, true, 16)
  assert(#ex.q == 0, "not asked again at once")
  c:tick(r, true, true, 8 + challenge.HELD_RETRY + 8)
  assert(#ex.q == 1, "asked again later")
end

-- The order leaves the queue while the game runs it: the next look (every 8 frames) must not ask for the same item again
function T.no_held_items_asks_once_while_the_order_is_with_the_game()
  local m, c, ex = held_world({ mon(1, { item = 200 }) })
  local r = rules.merge({ no_held_items = true })
  c:tick(r, true, true, 8)
  local order = table.remove(ex.q, 1) -- sent to the stub, not answered yet
  c:tick(r, true, true, 16)
  assert(#ex.q == 0, "not asked twice")
  assert(ex:done(order, 0, 24) == strings.get("note.held_off"), "the player is told")
  assert(held(m, 0) == 0)
  c:tick(r, true, true, 32)
  assert(#ex.q == 0, "nothing left to ask, nothing said again")
end

function T.no_held_items_asks_again_after_the_order_was_dropped()
  for _, drop in ipairs({ "dropped", "forget_orders" }) do
    local _, c, ex = held_world({ mon(1, { item = 200 }) })
    local r = rules.merge({ no_held_items = true })
    c:tick(r, true, true, 8)
    table.remove(ex.q, 1)
    ex[drop](ex)
    c:tick(r, true, true, 16)
    assert(#ex.q == 1, "asked again after " .. drop)
  end
end

function T.no_held_items_a_full_pocket_does_not_hold_back_the_other_items()
  local m, c, ex = held_world({ mon(1, { item = 200 }), mon(2, { item = 139 }) })
  local r = rules.merge({ no_held_items = true })
  c:tick(r, true, true, 8)
  assert(answer(ex, 1) == strings.get("note.bag_full"))
  c:tick(r, true, true, 24)
  assert(#ex.q == 1 and ex.q[1].x == 139, "the other one is still offered to the bag")
  answer(ex, 0)
  assert(held(m, 0) == 200 and held(m, 1) == 0)
end

function T.no_held_items_takes_its_copy_back_when_the_item_moved()
  local m, c, ex = held_world({ mon(1, { item = 200 }) })
  c:tick(rules.merge({ no_held_items = true }), true, true, 8)
  put(m, A.gPlayerParty, mon(1))
  answer(ex, 0)
  assert(#ex.q == 1 and ex.q[1].arg == mailbox.GIFT.REMOVE and ex.q[1].x == 200, "the bag's extra one goes")
end

-- Radical Red (CFRU): AddBagItem says yes on a full pocket and the item is gone, so the pocket is looked at first
function T.no_held_items_never_asks_a_full_cfru_pocket()
  local m, c, ex = held_world({ mon(1, { item = 200 }) })
  local Save = require("lib.save")
  local was, rows, slots = Save.BAG_PTR, 0x02030000, 0x02030100
  Save.BAG_PTR = rows
  m.write8(A.gItems + 200 * 44 + 26, 1) -- the item goes in the first pocket
  m.write8(A.gItems + 14 * 44 + 26, 1) -- and so does the one that fills it
  m.write32(rows, slots); m.write16(rows + 4, 2)
  local key = m.read32(m.read32(A.gSaveBlock2Ptr) + Save.SB2_KEY) & 0xFFFF
  local function slot(i, id, q) m.write16(slots + 4 * i, id); m.write16(slots + 4 * i + 2, q ~ key) end
  slot(0, 14, 99); slot(1, 15, 99)
  local r = rules.merge({ no_held_items = true })
  local ok, err = pcall(function()
    local save = c.save
    assert(not save:bag_room(200) and save:bag_room(14, 900) and not save:bag_room(14, 901), "a stack takes up to 999")
    assert(c:tick(r, true, true, 8) == strings.get("note.bag_full"), "told")
    assert(#ex.q == 0 and held(m, 0) == 200, "never asked, still held")
    assert(c:tick(r, true, true, 16) == nil, "told once")
    slot(1, 200, 999) -- a full stack of the same one is no room either
    assert(c:tick(r, true, true, 8 + challenge.HELD_RETRY) == strings.get("note.bag_full") and #ex.q == 0)
    slot(1, 0, 0)
    c:tick(r, true, true, 16 + 2 * challenge.HELD_RETRY)
    assert(#ex.q == 1 and ex.q[1].x == 200, "a free slot: it is asked")
  end)
  Save.BAG_PTR = was
  assert(ok, err)
end

-- FireRed and LeafGreen's recap plays on CONTINUE with a bag and a party that are not the player's: nothing is moved then
function T.no_held_items_waits_for_the_recap_to_end()
  local m, c, ex = held_world({ mon(1, { item = 200 }) })
  local r = rules.merge({ no_held_items = true })
  c.recap = true
  c:tick(r, true, true, 8)
  assert(#ex.q == 0 and held(m, 0) == 200)
  c.recap = false
  c:tick(r, true, true, 16)
  assert(#ex.q == 1)
end

function T.no_held_items_off_mail_and_battle_leave_the_item()
  local m, c, ex = held_world({ mon(1, { item = 200 }), mon(2, { item = 121 }) })
  c:tick(rules.merge({}), true, true, 8)
  assert(#ex.q == 0 and held(m, 0) == 200, "off: nothing")
  local r = rules.merge({ no_held_items = true })
  c:tick(r, false, true, 16)
  assert(#ex.q == 0, "not while the player is busy")
  battle(m, true, true); c:tick(r, false, true, 24)
  assert(#ex.q == 0, "never in a battle")
  battle(m, false); put(m, A.gPlayerParty, mon(1))
  c:tick(r, true, true, 32)
  assert(#ex.q == 0, "Mail stays with its Pokemon")
end

function T.no_held_items_is_a_shared_locked_rule_off_by_default_and_wired()
  assert(rules.defaults.no_held_items == false and rules.is_shared("no_held_items") and rules.is_locked("no_held_items"))
  local c = client(world({ mon(1) }))
  assert(c.challenge.orders == c.extras, "the client gives the rules the bag orders")
end

return T
