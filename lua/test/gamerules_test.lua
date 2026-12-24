-- SPDX-License-Identifier: GPL-3.0-or-later

-- Settings: what lib/gamerules.lua writes into the save and the party.
local F = require("test.fake")
local gamerules = require("lib.gamerules")
local extras = require("lib.extras")
local pair = require("lib.pair")
local rules = require("lib.rules")
local save = require("lib.save")
local mailbox = require("lib.mailbox")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local GAME_CLEAR = require("data.flags").named.FLAG_SYS_GAME_CLEAR
local T = {}

local SB1, SB2 = 0x02025000, 0x02024000 -- test/fake.lua's save blocks

local function mon(pid, level, item, egg, species)
  local subs = { G = string.pack("<I2I2I4I4", species or 25, item or 0, 100, 0), A = ("\0"):rep(12), E = ("\0"):rep(12), M = ("\0"):rep(12) }
  local base = ("\0"):rep(19) .. string.char(2 | (egg and 4 or 0)) .. ("\0"):rep(64) .. string.char(level) .. ("\0"):rep(15)
  return pair.mon_pack(base, pid, 7, subs)
end

local function put(env, i, p) for k = 1, 100 do env.mem.write8(A.gPlayerParty + i * 100 + k - 1, p:byte(k)) end end

-- A game in the overworld with this party: env, the rules object, its save and its extras queue
local function world(list)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  list = list or {}
  for i, p in ipairs(list) do put(env, i - 1, p) end
  env.mem.write8(A.gPlayerPartyCount, #list)
  local s = save.new(env.mem)
  local x = extras.new(s, function() return {} end)
  return env, gamerules.new(env.mem, s, x), s, x
end

local function held(env, i) return string.unpack("<I2", pair.mon_subs(env.mem.readRange(A.gPlayerParty + i * 100, 100)).G, 3) end

function T.defaults_write_nothing()
  local env, g, _, x = world({ mon(1, 10, 13) })
  env.mem.write16(SB1 + 0x560, K.ITEM_MACH_BIKE); env.mem.write16(SB1 + 0x562, 1)
  local before = {}
  for a, v in pairs(env.mem.bytes) do before[a] = v end
  for f = 0, 240, 8 do g:tick(rules.merge({}), true, f) end
  for a, v in pairs(env.mem.bytes) do assert(before[a] == v, string.format("0x%08X written", a)) end
  assert(x:plan(true, 1) == nil and g.ref == nil)
end

function T.national_dex_on_and_back()
  local env, g, s = world()
  local m = env.mem
  local function on()
    return m.read8(SB2 + 0x1A) == 0xDA and s:var(gamerules.VAR_NATIONAL) == 0x302 and s:flag(gamerules.FLAG_NATIONAL) == 1
  end
  g:tick(rules.merge({ national_dex = true }), true, 0)
  assert(on() and m.read8(SB2 + 0x19) == 1, "enabled, in National mode")
  g:tick(rules.merge({}), true, 8)
  assert(m.read8(SB2 + 0x1A) == 0 and s:var(gamerules.VAR_NATIONAL) == 0 and s:flag(gamerules.FLAG_NATIONAL) == 0, "off: taken back")
  g:tick(rules.merge({ national_dex = true }), true, 16)
  s:write_flag(GAME_CLEAR, 1)
  g:tick(rules.merge({}), true, 24)
  assert(on(), "a save past the Hall of Fame keeps it")
end

function T.battle_style_set()
  local env, g = world()
  env.mem.write8(SB2 + 0x15, 0x01)
  g:tick(rules.merge({ battle_style = "set" }), true, 0)
  assert(env.mem.read8(SB2 + 0x15) == 0x03)
  g:tick(rules.merge({}), true, 8)
  assert(env.mem.read8(SB2 + 0x15) == 0x03, "back to the option: the player's menu decides")
end

function T.second_bike()
  local env, g, _, x = world()
  env.mem.write16(SB1 + 0x560, K.ITEM_MACH_BIKE); env.mem.write16(SB1 + 0x562, 1)
  g:tick(rules.merge({ both_bikes = true }), false, 0)
  assert(x:plan(true, 1) == nil, "never outside the overworld")
  g:tick(rules.merge({ both_bikes = true }), true, 0)
  local c = x:plan(true, 1)
  assert(c and c.cmd == mailbox.CMD.GIFT and c.arg == mailbox.GIFT.ADD and c.x == K.ITEM_ACRO_BIKE and c.obj == 1 and c.gfx == 1 and c.extra)
  env.mem.write16(SB1 + 0x564, K.ITEM_ACRO_BIKE); env.mem.write16(SB1 + 0x566, 1)
  g:tick(rules.merge({ both_bikes = true }), true, 120)
  assert(x:plan(true, 121) == nil, "both: nothing more")
end

function T.held_item_back_after_a_battle()
  local env, g = world({ mon(1, 10, 139), mon(2, 12, 0) }) -- an Oran Berry
  local r = rules.merge({ held_restore = true })
  g:tick(r, true, 0)
  env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
  g:watch() -- _tune does not run in a battle: the watcher sees it
  put(env, 0, mon(1, 10, 0)) -- eaten in the battle
  env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  g:tick(r, true, 16)
  assert(held(env, 0) == 139 and held(env, 1) == 0, "back on its Pokémon")
  assert(pair.mon_subs(env.mem.readRange(A.gPlayerParty, 100)).G:byte(1) == 25, "the rest untouched")
  put(env, 0, mon(1, 10, 0)) -- taken in the party menu: no battle
  g:tick(r, true, 24)
  assert(held(env, 0) == 0)
end

function T.a_load_after_a_battle_gives_nothing_back()
  local env, g = world({ mon(1, 10, 139) })
  local r = rules.merge({ held_restore = true })
  g:tick(r, true, 0)
  env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
  g:watch()
  g:reset() -- a reset in the battle: the loaded save has the berry in the bag, not on its Pokémon
  put(env, 0, mon(1, 10, 0))
  env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  g:tick(r, true, 16)
  assert(held(env, 0) == 0, "no second copy of the item")
end

-- Ninjask and its Shedinja share the personality: each gets back its own item, and the one with none is given nothing
function T.held_item_back_to_ninjask_or_its_shedinja()
  for _, first in ipairs({ 302, 303 }) do
    local env, g = world({ mon(1, 20, 139, false, first), mon(1, 20, 0, false, 605 - first) })
    local r = rules.merge({ held_restore = true })
    g:tick(r, true, 0)
    env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
    g:watch()
    put(env, 0, mon(1, 20, 0, false, first)) -- eaten in the battle
    env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
    g:tick(r, true, 16)
    assert(held(env, 0) == 139 and held(env, 1) == 0, first .. " first: " .. held(env, 0) .. " " .. held(env, 1))
  end
end

function T.party_reference_leaves_eggs_out()
  local env = world({ mon(1, 10), mon(2, 31), mon(3, 5, 0, true) })
  local ref = gamerules.party_ref(env.mem)
  assert(ref.average == 20 and ref.highest == 31)
  local _, g = world({ mon(1, 10), mon(2, 31) })
  g:tick(rules.merge({ level_scale = "average" }), true, 0)
  assert(g.ref and g.ref.highest == 31)
end

-- The rules are kept between calls (dozens a frame): the same table while nothing changes, and every change is seen on the next call.
function T.the_rules_in_force_are_kept_until_something_changes()
  local own = { hm_bag = true }
  local v = rules.view(own)
  assert(rules.view(own) == v and v.hm_bag == true, "nothing changed: the same table")
  local copy = rules.merge(own)
  copy.hm_bag = false
  assert(rules.view(own).hm_bag == true and rules.merge(own).hm_bag == true, "merge's copy is the caller's")
  own.hm_bag = false
  assert(rules.view(own).hm_bag == false, "a value changed in place")
  own.exp_mult = 150
  assert(rules.view(own).exp_mult == 150, "a key put in")
  own.exp_mult = nil
  assert(rules.view(own).exp_mult == rules.defaults.exp_mult, "a key taken out")

  local Coop = require("lib.coop")
  local c = Coop.new(F.rom_env())
  c.pair.rules, c.is_host = { hm_bag = true, conv_heal = true }, true
  local r = c:_rules()
  assert(c:_rules() == r and r.hm_bag and r.conv_heal)
  c.pair.rules.hm_bag = false
  assert(c:_rules().hm_bag == false, "this player's setting, changed in place")
  c.is_host, c.host_rules = false, rules.merge({ hm_bag = true, conv_heal = false })
  assert(c:_rules().hm_bag == true and c:_rules().conv_heal == true, "a guest: the host's shared ones, its own personal ones")
  c.host_rules.hm_bag = false
  assert(c:_rules().hm_bag == false, "the host's, changed in place")
  c.rnd_lock = { rnd_wild = "total" }
  assert(c:_rules().rnd_wild == "total", "the started game's randomizer")
  c.rnd_lock = nil
  assert(c:_rules().rnd_wild == rules.defaults.rnd_wild)
  c.host_rules.soul_link, c.trio = true, true
  assert(c:_rules().soul_link == false)
  c.trio = nil
  assert(c:_rules().soul_link == true)
  c.host_rules.free_mode, c.cp_solo = false, true
  assert(c:_rules().free_mode == true, "alone in an alone slot")
end

return T
