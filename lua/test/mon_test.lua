-- SPDX-License-Identifier: GPL-3.0-or-later

-- lib/mon.lua: one reader and writer of a Pokémon in pret's layout and in 1.9.2's
-- packed one, with the checksum recomputed as the engine does.
local mon = require("lib.mon")
local T = {}

local PRET = mon.layout({})
local PACKED = mon.layout({ MON_SPECIES_MASK = 0x7FF, MON_ITEM_MASK = 0x3FF, MON_EXP_MASK = 0x1FFFFF, MON_MOVE_MASK = 0x7FF,
  MON_PP_MASK = 0x7F, MON_MARK_MASK = 0x8000, MON_MARK = 0x8000, MON_SHINY_BIT = 14 })

-- A Pokémon from its decrypted substructures (u16 lists of 6), personality and OT id; +0x1E = w1e
local function make(L, pid, otid, g, a, e, m, w1e)
  local s = {}
  for k, list in pairs({ G = g, A = a, E = e, M = m }) do
    local t = {}
    for i = 1, 6 do t[i] = string.pack("<I2", list[i] or 0) end
    s[k] = table.concat(t)
  end
  local base = string.pack("<I4I4", pid, otid) .. string.rep("\xFF", 10) .. "\x02\x02" .. string.rep("\xFF", 7) .. "\0"
    .. "\0\0" .. string.pack("<I2", w1e or 0) .. string.rep("\0", 48) .. string.rep("\0", 20)
  return L.pack(base, pid, otid, s)
end

function T.pret_fields_are_whole_u16()
  local x = make(PRET, 0x12345678, 0x0BADF00D, { 277, 13, 135 }, { 10, 45 }, {}, { 0x1000, 5 | (1 << 15) })
  assert(#x == 100 and PRET.valid(x))
  assert(PRET.species(x) == 277 and PRET.item(x) == 13 and PRET.exp(x) == 135, PRET.species(x))
  assert(PRET.met_area(x) == 0x10 and PRET.origins(x) == 5 | (1 << 15))
  assert(PRET.moves(x)[1] == 10 and PRET.moves(x)[2] == 45)
  assert(not PRET.marked(x))
  assert(PRET.mark16(0) == 0xFA11 and PRET.marked16(0xFA11) and not PRET.marked16(0xFA10))
end

function T.packed_masks_keep_the_bits_around()
  -- species 252 with Tera type 13 above it; item 28 with 6 high bits set; exp 135 with the 11th nickname letter above
  local g = { 252 | (13 << 11), 28 | (0x3F << 10), 135, (0xAB << 5) }
  local a = { 33 | (3 << 11), 45, 0, 0, 35 | (0x80 << 8) | 0x80 }
  local x = make(PACKED, 0x89ABCDEF, 0x01234567, g, a, {}, { 0x2000, 5 }, 120 | (1 << 14))
  assert(PACKED.valid(x))
  assert(PACKED.species(x) == 252 and PACKED.item(x) == 28 and PACKED.exp(x) == 135)
  local mv = PACKED.moves(x)
  assert(mv[1] == 33 and mv[2] == 45)
  assert(PACKED.pp(x) == 35 | (0 << 8), string.format("%x", PACKED.pp(x))) -- the hyper-training bits are cleared
  -- with_item changes the 10 bits only, and the checksum is the engine's again
  local s = PACKED.with_item(PACKED.subs(x), 4)
  local y = PACKED.pack(x, 0x89ABCDEF, 0x01234567, s)
  assert(PACKED.valid(y) and PACKED.item(y) == 4 and PACKED.species(y) == 252)
  assert(string.unpack("<I2", PACKED.subs(y).G, 3) >> 10 == 0x3F, "the high bits stay")
  -- what pret's layout would read: the Tera type inside the species
  assert(PRET.species(x) == 252 | (13 << 11))
end

function T.packed_fallen_mark_is_one_bit_beside_hp_lost()
  local x = make(PACKED, 1, 2, { 252 }, {}, {}, {}, 120 | (1 << 14))
  assert(not PACKED.marked(x))
  local v = PACKED.mark16(string.unpack("<I2", x, 31))
  assert(v == 120 | (1 << 14) | (1 << 15) and PACKED.marked16(v), "hpLost and the shiny modifier are kept")
  local m = { w = { [30] = 120 } }
  local mem = { read16 = function(a) return m.w[a] end, write16 = function(a, x2) m.w[a] = x2 end }
  PACKED.mark_at(mem, 0)
  assert(m.w[30] == 120 | 0x8000 and PACKED.marked_at(mem, 0))
end

function T.packed_shiny_modifier_flips_the_test()
  local pid, otid = 0x00010002, 0x00030004 -- shiny value 2 ~ 1 ~ 4 ~ 3 = 4: shiny
  local plain = make(PACKED, pid, otid, { 252 }, {}, {}, {}, 0)
  local flipped = make(PACKED, pid, otid, { 252 }, {}, {}, {}, 1 << 14)
  assert(PACKED.shiny(plain) and not PACKED.shiny(flipped))
  assert(PRET.shiny(flipped), "pret has no modifier")
end

function T.retrain_and_ot_gender_through_the_layout()
  local x = make(PACKED, 7, 9, { 252 }, {}, {}, { 0, 5 })
  local s = PACKED.with_ot_gender(PACKED.subs(x), 1)
  local y = PACKED.pack(x, 7, 9, s)
  assert(PACKED.origins(y) == 5 | (1 << 15) and PACKED.valid(y))
end

-- A CFRU game's PC (Radical Red): records of 58 bytes, each box behind a pointer of a table, and Shedinja told from its Ninjask
function T.a_pokemon_is_found_in_a_packed_pc()
  local C = dofile("lua/data/rr41/symbols.lua").const
  assert(mon.packed_pc(C) and C.CFRU_PC_BOXES == 25 and C.CFRU_PC_SLOTS == 30 and C.CFRU_PC_SIZE == 58)
  local at = {}
  local m = { read16 = function(a) return at[a] or 0 end, read32 = function(a) return at[a] or 0 end }
  for b = 0, 24 do at[C.CFRU_PC_TABLE + b * 4] = 0x02010000 + b * 0x1000 end
  local function put(b, i, pid, ot, species)
    local a = 0x02010000 + b * 0x1000 + i * 58
    at[a], at[a + 4], at[a + 28] = pid, ot, species
  end
  local x, shed = make(mon, 5, 7, { 25 }, {}, {}, {}), make(mon, 9, 7, { 303 }, {}, {}, {})
  local ninjask = make(mon, 9, 7, { 302 }, {}, {}, {})
  assert(not mon.in_packed_pc(m, C, x), "an empty PC")
  put(24, 29, 5, 7, 26) -- the last place, and it has evolved
  assert(mon.in_packed_pc(m, C, x))
  put(24, 29, 5, 7, 0)
  assert(not mon.in_packed_pc(m, C, x), "an emptied place")
  put(3, 0, 5, 8, 25)
  assert(not mon.in_packed_pc(m, C, x), "another trainer's")
  put(0, 1, 9, 7, 302)
  assert(mon.in_packed_pc(m, C, ninjask) and not mon.in_packed_pc(m, C, shed), "only the Ninjask is there")
  put(0, 2, 9, 7, 303)
  assert(mon.in_packed_pc(m, C, shed))
end

return T
