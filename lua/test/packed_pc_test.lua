-- SPDX-License-Identifier: GPL-3.0-or-later

-- A CFRU game's PC (Radical Red) holds 58-byte packed records, not 80-byte BoxPokemon: its boxes are neither read nor written.
local F = require("test.fake")
local challenge = require("lib.challenge")
local mon_lib = require("lib.mon")
local obs = require("lib.obs")
local pair = require("lib.pair")
local rules = require("lib.rules")
local save = require("lib.save")
local strings = require("lib.strings")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}
local STORAGE = 0x02010000

local function put(m, a, s) for k = 1, #s do m.write8(a + k - 1, s:byte(k)) end end
local function mon(pid, hp)
  local subs = { G = string.pack("<I2I2I4I4", 25, 0, 100, 0), A = ("\0"):rep(12), E = ("\0"):rep(12), M = "\0\16" .. ("\0"):rep(10) }
  local base = ("\0"):rep(19) .. "\2" .. ("\0"):rep(64) .. "\5\0" .. string.pack("<I2", hp) .. ("\0"):rep(12)
  return pair.mon_pack(base, pid, 7, subs)
end

-- as on Radical Red: the rule taken from that game's own data
local function packed(fn)
  local rr = dofile("lua/data/rr41/symbols.lua").const
  assert(mon_lib.packed_pc == nil or mon_lib.packed_pc(rr), "rr41 is a packed PC")
  assert(mon_lib.packed_pc == nil or not mon_lib.packed_pc(K), "Emerald is not")
  local a, b = challenge.PACKED_PC, obs.PACKED_PC
  challenge.PACKED_PC, obs.PACKED_PC = true, true
  local ok, e = pcall(fn)
  challenge.PACKED_PC, obs.PACKED_PC = a, b
  assert(ok, e)
end

local function world()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  local m = env.mem
  put(m, A.gPlayerParty, mon(1, 20)); put(m, A.gPlayerParty + 100, mon(2, 20))
  m.write8(A.gPlayerPartyCount, 2)
  m.write8(A.sGlobalScriptContextStatus, 2)
  m.write32(challenge.STORAGE_PTR, STORAGE)
  return env, m
end

function T.a_fallen_pokemon_is_not_written_into_a_packed_pc()
  packed(function()
    local env, m = world()
    local c = challenge.new(m, save.new(m))
    local r = rules.merge({ permadeath = true })
    c:tick(r, true, true, 0)
    m.write16(A.gPlayerParty + 100 + 86, 0)
    local before = m.readRange(STORAGE, 4 + 14 * 30 * 80)
    c:tick(r, true, true, 8)
    assert(m.readRange(STORAGE, #before) == before, "the PC was written")
    assert(m.read8(A.gPlayerPartyCount) == 2 and m.read32(A.gPlayerParty + 100) == 2, "the fallen one left the party")
    assert(mon_lib.marked_at(m, A.gPlayerParty + 100), "marked")
  end)
end

-- What marks a fallen one is the 0 HP it is kept at: a heal does not bring it back, nor a stay in the PC, which loses the mark
function T.a_healed_fallen_pokemon_goes_back_to_0_hp()
  packed(function()
    local env, m = world()
    local c = challenge.new(m, save.new(m))
    local r = rules.merge({ permadeath = true })
    local slot = A.gPlayerParty + 100
    c:tick(r, true, true, 0)
    m.write16(slot + 86, 0)
    assert(c:tick(r, true, true, 8) == strings.get("note.laid"), "the player is told")
    m.write16(slot + 86, 20) -- the nurse
    assert(c:tick(r, true, true, 16) == nil, "told once")
    assert(m.read16(slot + 86) == 0 and m.read16(A.gPlayerParty + 86) == 20, "the healed fallen one fights again")
    put(m, slot, mon(2, 20)) -- out of the PC: healed and without its mark
    c:tick(r, true, true, 24)
    assert(m.read16(slot + 86) == 0 and mon_lib.marked_at(m, slot), "back from the PC, it fights again")
  end)
end

function T.with_every_pokemon_fallen_the_first_one_stays_up()
  packed(function()
    local env, m = world()
    local c = challenge.new(m, save.new(m))
    local r = rules.merge({ permadeath = true })
    c:tick(r, true, true, 0)
    m.write16(A.gPlayerParty + 86, 0); m.write16(A.gPlayerParty + 186, 0)
    c:faints(r) -- in the lost battle
    m.write16(A.gPlayerParty + 86, 20); m.write16(A.gPlayerParty + 186, 20) -- the whiteout heals both
    assert(c:tick(r, true, true, 8), "the player is told")
    assert(m.read16(A.gPlayerParty + 86) == 20 and m.read16(A.gPlayerParty + 186) == 0, "one can walk, the other is down")
  end)
end

-- Soul Link: the partner hears of the area where a fallen one was met, also once it was put in the PC; the lives count it too
function T.the_partner_and_the_lives_still_know_the_fallen()
  packed(function()
    local env, m = world()
    local c = challenge.new(m, save.new(m))
    local r = rules.merge({ soul_link = true, lives = 5, lives_badge = 0 })
    local sec = mon_lib.met_area(m.readRange(A.gPlayerParty + 100, 100))
    local function heard()
      local f = pair.unhex(c:message(r).f)
      return (f:byte(sec // 8 + 1) >> (sec % 8)) & 1 == 1
    end
    c:tick(r, true, true, 0)
    assert(not heard() and c.lives == 5, "nobody fell yet")
    m.write16(A.gPlayerParty + 186, 0)
    c:tick(r, true, true, 200)
    assert(heard() and c.lives == 4, "the fallen one: " .. tostring(c.lives))
    m.write8(A.gPlayerPartyCount, 1) -- put in the PC by hand
    c:hello()
    c:tick(r, true, true, 400)
    assert(heard() and c.lives == 4, "in the PC: " .. tostring(c.lives))
  end)
end

-- A fallen starter is told to the partner as such, not as its area, also once it was put in the PC
function T.a_fallen_starter_is_not_its_areas_encounter()
  packed(function()
    local env, m = world()
    local sec = challenge.STARTER_SEC
    local subs = { G = string.pack("<I2I2I4I4", 25, 0, 100, 0), A = ("\0"):rep(12), E = ("\0"):rep(12), M = "\0" .. string.char(sec) .. "\5" .. ("\0"):rep(9) }
    put(m, A.gPlayerParty + 100, pair.mon_pack(mon(2, 20), 2, 7, subs))
    local c = challenge.new(m, save.new(m))
    local r = rules.merge({ soul_link = true })
    c:on_message({ t = "cl", f = ("00"):rep(32) })
    c:tick(r, true, true, 0)
    m.write16(A.gPlayerParty + 186, 0)
    c:tick(r, true, true, 200)
    m.write8(A.gPlayerPartyCount, 1) -- put in the PC by hand
    c:hello()
    c:tick(r, true, true, 400)
    local msg = c:message(r)
    assert(msg.s == 1 and msg.f == ("00"):rep(32), "s " .. tostring(msg.s) .. " f " .. msg.f)
    assert(not challenge.area_failed(c.save, sec), "the area did not fail")
  end)
end

function T.a_catch_sent_to_a_packed_pc_does_not_fail_the_area()
  packed(function()
    local env, m = world()
    local c = challenge.new(m, save.new(m))
    m.write8(A.gBattleOutcome, 7) -- B_OUTCOME_CAUGHT
    c.enc = { sec = 16, pid = 99 } -- caught with a full party: in the PC, where it cannot be found
    assert(c:_enc_done() == false, "the area was marked as failed")
    m.write8(A.gBattleOutcome, 4) -- ran
    c.enc = { sec = 16, pid = 99 }
    assert(c:_enc_done() == true, "a flee still fails the area")
  end)
end

function T.the_obs_snapshot_does_not_read_a_packed_pc_as_boxed_structs()
  packed(function()
    local _, m = world()
    put(m, STORAGE + 4 + 80, mon(9, 20):sub(1, 80)) -- bytes of the packed records that look like a BoxPokemon at 80-byte steps
    assert(#obs.new(m, save.new(m)):box_mons() == 0, "read as a box")
  end)
end

-- Radical Red's Fairy is type 23: the partner's mask of primary types must survive the message
function T.a_partner_with_a_fairy_type_keeps_its_whole_type_mask()
  local fairy = dofile("lua/data/rr41/symbols.lua").const.AIPLUS_TYPE_FAIRY
  local env, m = world()
  local c = challenge.new(m, save.new(m))
  local ty = 1 << fairy | 1 << 11
  c:on_message({ t = "cl", from = 1, ty = ty })
  assert(c.peer_t == ty, "the partner's types: " .. tostring(c.peer_t))
end

-- Another game loaded (a checkpoint from before the fall): what this session knew of the fallen is not true there
function T.a_loaded_game_forgets_the_fallen_of_the_one_before()
  packed(function()
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 5, 5)
    local c = require("lib.coop").new(env)
    c.challenge.laid = { [2] = true }
    c:_new_life()
    assert(c.challenge.laid == nil, "a living Pokemon of the loaded game would be put at 0 HP")
  end)
end

return T
