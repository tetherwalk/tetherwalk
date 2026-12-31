-- SPDX-License-Identifier: GPL-3.0-or-later

-- One reader and writer of a Pokémon's data (struct Pokemon, 100 bytes; its first 80 bytes are the BoxPokemon a box keeps).
--
-- Every module that reads or writes a Pokémon goes through here, never through offsets of its own. The layout comes from the
-- data (lua/data/<id>/symbols.lua const), pret's by default:
--   pret (Emerald, FireRed): four encrypted 12-byte substructures (Growth, Attacks, EVs, Misc) at +0x20, XOR key personality ^
--     otId, order personality % 24; the checksum (+0x1C) is the sum of their 24 decrypted u16; +0x1E is an unused u16 (the
--     challenge's fallen mark lives there).
--   pokeemerald-expansion 1.9.2 (MON_PACKED): the same encryption, order and checksum, but packed fields: the
--     species is 11 bits of Growth +0 (the Tera type above it), the held item 10 bits of +2, the experience 21 bits of +4, the
--     moves 11 bits, the PP 7 bits (the hyper-training bit above); +0x1E holds hpLost (14 bits), the shiny modifier (bit 14) and
--     one unused bit (15: the fallen mark).
--   A rebuilt game (MON_FLAT): a flat 76-byte struct, no encryption, no checksum, no substructures. The 52-byte BoxPokemon is little-endian
--     bit fields: move1 (11) + experience (21) at +8, move2 (11), move3 (11), friendship (8) at +12, species (16) + move4 (11) at +16,
--     held item (10), nature, isEgg (bit 15), metLevel (bits 19-25), isShiny (bits 26-27, a stored field) at +20, met location +30,
--     OT gender bit 6 of +50, markings the low nibble of +51; then pp[4] +52, status +56, level +60, hp +62. The fallen mark takes the
--     spare high nibble of +51 (MON_MARK_AT = 50, MON_MARK_MASK = 0xF000).
-- The constants (MON_*_MASK, MON_MARK*, MON_SHINY_BIT) are the engine's own and sit beside their reason in tools/games/<id>.mjs.
-- The rest of the struct (personality +0, otId +4, nickname +8, flags +0x13, OT name +0x14, status +0x50, level +0x54, HP +0x56)
-- is the same in both.
local M = {}
M.BYTES = 100          -- sizeof(struct Pokemon)
M.BOX_BYTES = 80       -- sizeof(struct BoxPokemon)
--- True when this game's PC does not hold BoxPokemon structs: a CFRU build (MON_PLAIN) keeps 58-byte packed records behind a
--- pointer table, so its boxes must be neither read nor written as 80-byte structs (M.in_packed_pc finds a Pokémon in them).
---@param const table symbols.lua `const` of the game
---@return boolean
function M.packed_pc(const) return (const.MON_PLAIN or 0) ~= 0 end
M.FLAGS = 19           -- +0x13: isBadEgg bit 0, hasSpecies bit 1, isEgg bit 2 (1-based position 20 in a string)
M.MARK_AT = 30         -- +0x1E: the u16 holding the fallen mark
M.HP = 86              -- +0x56: current HP (u16)
M.STATUS = 80          -- +0x50: status condition (u32)
M.OT_NAME = 20         -- +0x14: the original trainer's name (7 bytes; the flat layout: 31)
M.LEVEL = 84           -- +0x54: level (u8, 0-based); the mail byte is the next one, max HP is HP + 2 (the flat layout: 60, 61, 62 + 2)

local ORDERS = { "GAEM", "GAME", "GEAM", "GEMA", "GMAE", "GMEA", "AGEM", "AGME", "AEGM", "AEMG", "AMGE", "AMEG",
  "EGAM", "EGMA", "EAGM", "EAMG", "EMGA", "EMAG", "MGAE", "MGEA", "MAGE", "MAEG", "MEGA", "MEAG" }
M.ORDERS = ORDERS

-- The 4 substructures in the clear, by name (G, A, E, M)
local function subs(mon)
  local pid, otid = string.unpack("<I4I4", mon)
  local key, order, out = pid ~ otid, ORDERS[pid % 24 + 1], {}
  for i = 1, 4 do
    local w = {}
    for k = 0, 2 do w[k + 1] = string.pack("<I4", string.unpack("<I4", mon, 33 + (i - 1) * 12 + k * 4) ~ key) end
    out[order:sub(i, i)] = table.concat(w)
  end
  return out
end

-- The checksum the engine writes: the sum of the 24 decrypted u16 of the substructures
local function sum_of(s)
  local sum = 0
  for _, k in ipairs({ "G", "A", "E", "M" }) do
    for q = 0, 5 do sum = sum + string.unpack("<I2", s[k], q * 2 + 1) end
  end
  return sum & 0xFFFF
end

-- Back again: new personality, OT id, checksum recomputed and encryption
local function pack(mon, pid, otid, s)
  local key, order, data = pid ~ otid, ORDERS[pid % 24 + 1], {}
  for i = 1, 4 do
    local t = s[order:sub(i, i)]
    for k = 0, 2 do data[#data + 1] = string.pack("<I4", string.unpack("<I4", t, k * 4 + 1) ~ key) end
  end
  return string.pack("<I4I4", pid, otid) .. mon:sub(9, 28) .. string.pack("<I2", sum_of(s)) .. mon:sub(31, 32)
    .. table.concat(data) .. mon:sub(81)
end

--- Builds the accessors of one game's Pokémon layout. The module itself carries the layout of the game loaded.
---@param const table symbols.lua `const` of the game
---@return table layout reader and writer functions plus the layout's masks and offsets
function M.layout(const)
  local L = {}
  local SPECIES = const.MON_SPECIES_MASK or 0xFFFF
  local ITEM = const.MON_ITEM_MASK or 0xFFFF
  local EXP = const.MON_EXP_MASK or 0xFFFFFFFF
  local MOVE = const.MON_MOVE_MASK or 0xFFFF
  local PP = const.MON_PP_MASK or 0xFF
  local MARK_MASK, MARK = const.MON_MARK_MASK or 0xFFFF, const.MON_MARK or 0xFA11
  local SHINY_BIT = const.MON_SHINY_BIT -- a bit of +0x1E that flips the shiny test (1.9.2's shinyModifier), or nil
  if (const.MON_FLAT or 0) ~= 0 then return M.flat_layout(const, L, MARK_MASK, MARK) end
  local PLAIN = const.MON_PLAIN -- CFRU: no encryption, no shuffle (always G, A, E, M), checksum left 0
  local subs, pack, sum_of = subs, pack, sum_of
  if PLAIN then
    local PLAIN_ORDER = { "G", "A", "E", "M" }
    function subs(mon)
      local out = {}
      for i, k in ipairs(PLAIN_ORDER) do out[k] = mon:sub(33 + (i - 1) * 12, 32 + i * 12) end
      return out
    end
    function pack(mon, pid, otid, s)
      return string.pack("<I4I4", pid, otid) .. mon:sub(9, 32) .. s.G .. s.A .. s.E .. s.M .. mon:sub(81)
    end
    function sum_of() return 0 end
  end
  L.ORDERS, L.subs, L.pack, L.sum = ORDERS, subs, pack, sum_of
  L.SPECIES_MASK, L.ITEM_MASK, L.MOVE_MASK, L.PP_MASK = SPECIES, ITEM, MOVE, PP

  local function field(mon, sub, at)
    local pid, otid = string.unpack("<I4I4", mon)
    if PLAIN then return string.unpack("<I4", mon, 33 + ("GAEM"):find(sub) * 12 - 12 + at) end
    local i = ORDERS[pid % 24 + 1]:find(sub) - 1
    return string.unpack("<I4", mon, 33 + i * 12 + at) ~ (pid ~ otid)
  end
  -- a u16 of a decrypted substructure with its mask, and the same substructure with that field replaced (the other bits kept)
  local function get16(s, at, mask) return string.unpack("<I2", s, at + 1) & mask end
  local function set16(s, at, mask, v)
    local old = string.unpack("<I2", s, at + 1)
    return s:sub(1, at) .. string.pack("<I2", (old & ~mask & 0xFFFF) | (v & mask)) .. s:sub(at + 3)
  end

  --- Species id of a Pokémon.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.species(mon) return field(mon, "G", 0) & SPECIES end
  --- Held item id of a Pokémon.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.item(mon) return (field(mon, "G", 0) >> 16) & ITEM end
  --- Experience points of a Pokémon.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.exp(mon) return field(mon, "G", 4) & EXP end
  --- The six individual values, 5 bits each in the order HP, Attack, Defense, Speed, Special Attack, Special Defense (bits 0-29).
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.ivs(mon) return field(mon, "M", 4) & 0x3FFFFFFF end
  --- The six effort values, one byte each, in the order of `L.ivs`.
  ---@param mon string the Pokémon's bytes
  ---@return string
  function L.evs(mon) return string.pack("<I4I2", field(mon, "E", 0), field(mon, "E", 4) & 0xFFFF) end
  --- The four PP values as one u32, one byte per move, with the layout's extra bits cleared.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.pp(mon)
    local v, out = field(mon, "A", 8), 0
    for i = 0, 3 do out = out | ((((v >> (8 * i)) & 0xFF) & PP) << (8 * i)) end
    return out
  end
  --- Sets the four PP values in decrypted substructures, keeping the layout's extra bits.
  ---@param s table substructures from `L.subs`
  ---@param v integer one byte per move, as `L.pp` gives them
  ---@return table s the same table
  function L.with_pp(s, v)
    local all = PP * 0x01010101
    s.A = s.A:sub(1, 8) .. string.pack("<I4", (string.unpack("<I4", s.A, 9) & ~all & 0xFFFFFFFF) | (v & all))
    return s
  end
  --- The four move ids of a Pokémon.
  ---@param mon string the Pokémon's bytes
  ---@return integer[] moves four ids
  function L.moves(mon)
    local a, b = field(mon, "A", 0), field(mon, "A", 4)
    return { a & MOVE, (a >> 16) & MOVE, b & MOVE, (b >> 16) & MOVE }
  end
  --- Species id read from decrypted substructures (`L.subs`).
  ---@param s table substructures from `L.subs`
  ---@return integer
  function L.subs_species(s) return get16(s.G, 0, SPECIES) end
  --- Held item id read from decrypted substructures (`L.subs`).
  ---@param s table substructures from `L.subs`
  ---@return integer
  function L.subs_item(s) return get16(s.G, 2, ITEM) end
  --- Sets the held item in decrypted substructures, keeping the bits around it.
  ---@param s table substructures from `L.subs`
  ---@param v integer item id
  ---@return table s the same table
  function L.with_item(s, v) s.G = set16(s.G, 2, ITEM, v); return s end
  --- Sets the species in decrypted substructures, keeping the bits around it.
  ---@param s table substructures from `L.subs`
  ---@param v integer species id
  ---@return table s the same table
  function L.with_species(s, v) s.G = set16(s.G, 0, SPECIES, v); return s end
  --- Sets the experience in decrypted substructures, keeping the bits around it.
  ---@param s table substructures from `L.subs`
  ---@param v integer experience points
  ---@return table s the same table
  function L.with_exp(s, v)
    local old = string.unpack("<I4", s.G, 5)
    s.G = s.G:sub(1, 4) .. string.pack("<I4", (old & ~EXP & 0xFFFFFFFF) | (v & EXP)) .. s.G:sub(9)
    return s
  end
  --- Map section where the Pokémon was met.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.met_area(mon) return (field(mon, "M", 0) >> 8) & 0xFF end
  --- The origins word: met level in bits 0-6, origin game in bits 7-10, OT gender in bit 15.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.origins(mon) return (field(mon, "M", 0) >> 16) & 0xFFFF end -- metLevel 0-6, metGame 7-10, OT gender 15
  --- Sets the original trainer's gender bit (bit 15 of the origins word) in decrypted substructures.
  ---@param s table substructures from `L.subs`
  ---@param g integer 0 or 1
  ---@return table s the same table
  function L.with_ot_gender(s, g)
    local o = string.unpack("<I2", s.M, 3)
    s.M = s.M:sub(1, 2) .. string.pack("<I2", (o & 0x7FFF) | ((g & 1) << 15)) .. s.M:sub(5)
    return s
  end
  --- The shiny value of a personality and trainer id; below 8 is shiny. Where the layout has a shiny modifier bit it flips the answer (see `L.shiny`).
  ---@param pid integer personality
  ---@param otid integer full trainer id
  ---@return integer
  function L.shiny_value(pid, otid) return (otid & 0xFFFF) ~ (otid >> 16) ~ (pid & 0xFFFF) ~ (pid >> 16) end
  --- True when the Pokémon is shiny.
  ---@param mon string the Pokémon's bytes
  ---@return boolean
  function L.shiny(mon)
    local pid, otid = string.unpack("<I4I4", mon)
    local s = L.shiny_value(pid, otid) < 8
    if SHINY_BIT and (string.unpack("<I2", mon, M.MARK_AT + 1) >> SHINY_BIT) & 1 == 1 then s = not s end
    return s
  end
  --- True when the stored checksum matches the substructures, that is, the game has finished writing the Pokémon.
  ---@param mon string the Pokémon's bytes
  ---@return boolean
  function L.valid(mon) return PLAIN or sum_of(subs(mon)) == string.unpack("<I2", mon, 29) end
  --- True when the slot holds a Pokémon (the hasSpecies flag).
  ---@param mon string the Pokémon's bytes
  ---@return boolean
  function L.has(mon) return mon:byte(M.FLAGS + 1) & 2 ~= 0 end
  --- True when the Pokémon is an egg.
  ---@param mon string the Pokémon's bytes
  ---@return boolean
  function L.egg(mon) return mon:byte(M.FLAGS + 1) & 4 ~= 0 end
  --- `L.has` read from the game's memory at the struct's address.
  ---@param m table memory object with read8, read16 and read32
  ---@param a integer address of the struct
  ---@return boolean
  function L.has_at(m, a) return m.read8(a + M.FLAGS) & 2 ~= 0 end
  --- `L.egg` read from the game's memory at the struct's address.
  ---@param m table memory object with read8, read16 and read32
  ---@param a integer address of the struct
  ---@return boolean
  function L.egg_at(m, a) return m.read8(a + M.FLAGS) & 4 ~= 0 end
  --- Current HP of a Pokémon.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.hp(mon) return (string.unpack("<I2", mon, M.HP + 1)) end
  --- True when a u16 carries the fallen mark (see lib/challenge.lua).
  ---@param v integer the u16 that holds the mark
  ---@return boolean
  function L.marked16(v) return v & MARK_MASK == MARK end
  --- True when the Pokémon carries the fallen mark.
  ---@param mon string the Pokémon's bytes
  ---@return boolean
  function L.marked(mon) return L.marked16((string.unpack("<I2", mon, M.MARK_AT + 1))) end
  --- The u16 with the fallen mark set and the other bits kept.
  ---@param v integer the u16 that holds the mark
  ---@return integer
  function L.mark16(v) return (v & ~MARK_MASK & 0xFFFF) | MARK end
  --- Sets the fallen mark on the Pokémon at an address in the game's memory.
  ---@param m table memory object with read16 and write16
  ---@param a integer address of the struct
  function L.mark_at(m, a) m.write16(a + M.MARK_AT, L.mark16(m.read16(a + M.MARK_AT))) end
  --- Takes the fallen mark off the Pokémon at an address in the game's memory; the other bits stay.
  ---@param m table memory object with read16 and write16
  ---@param a integer address of the struct
  function L.unmark_at(m, a) m.write16(a + M.MARK_AT, m.read16(a + M.MARK_AT) & ~MARK_MASK & 0xFFFF) end
  --- True when the Pokémon at an address in the game's memory carries the fallen mark.
  ---@param m table memory object with read16
  ---@param a integer address of the struct
  ---@return boolean
  function L.marked_at(m, a) return L.marked16(m.read16(a + M.MARK_AT)) end
  return L
end

--- Fills `L` with the accessors of the flat 76-byte layout (no encryption, no checksum); see the header. Its `s` arguments are `{ raw = the whole Pokémon }`.
---@param const table symbols.lua `const` of the game
---@param L table layout table to fill
---@param MARK_MASK integer mask of the fallen mark bits
---@param MARK integer value of the fallen mark
---@return table L
function M.flat_layout(const, L, MARK_MASK, MARK)
  local MARK_AT = const.MON_MARK_AT or 50
  local function u32(mon, at) return (string.unpack("<I4", mon, at + 1)) end
  local function u16(mon, at) return (string.unpack("<I2", mon, at + 1)) end
  local function put32(raw, at, v) return raw:sub(1, at) .. string.pack("<I4", v & 0xFFFFFFFF) .. raw:sub(at + 5) end
  L.BYTES, L.BOX_BYTES, L.HP, L.LEVEL, L.STATUS, L.MARK_AT, L.FLAT = const.POKEMON_SIZE or 76, 52, 62, 60, 56, MARK_AT, true
  L.OT_NAME = 31 -- otName[7] at +31 (the catch's new trainer name went into the +20 word, nature and isShiny)
  L.ORDERS = ORDERS
  L.SPECIES_MASK, L.ITEM_MASK, L.MOVE_MASK, L.PP_MASK = const.MON_SPECIES_MASK or 0xFFFF, 0x3FF, 0x7FF, 0xFF
  --- The flat layout has no substructures: wraps the whole Pokémon as `{ raw }`.
  ---@param mon string the Pokémon's bytes
  ---@return table s
  function L.subs(mon) return { raw = mon } end
  --- The flat layout has no checksum.
  ---@return integer zero
  function L.sum() return 0 end
  --- Rebuilds a flat Pokémon with a new personality and trainer id.
  ---@param mon string the Pokémon's bytes
  ---@param pid integer personality
  ---@param otid integer full trainer id
  ---@param s table substructures from `L.subs`
  ---@return string
  function L.pack(mon, pid, otid, s) return string.pack("<I4I4", pid, otid) .. s.raw:sub(9) end
  --- Species id of a Pokémon.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.species(mon) return u16(mon, 16) & L.SPECIES_MASK end
  --- Held item id of a Pokémon.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.item(mon) return u32(mon, 20) & 0x3FF end
  --- Experience points of a Pokémon.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.exp(mon) return u32(mon, 8) >> 11 end
  --- The four PP values as one u32, one byte per move, with the layout's extra bits cleared.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.pp(mon) return u32(mon, 52) end
  --- Sets the four PP values in decrypted substructures.
  ---@param s table substructures from `L.subs`
  ---@param v integer one byte per move
  ---@return table s the same table
  function L.with_pp(s, v) s.raw = put32(s.raw, 52, v); return s end
  --- The four move ids of a Pokémon.
  ---@param mon string the Pokémon's bytes
  ---@return integer[] moves four ids
  function L.moves(mon)
    local a, b, c = u32(mon, 8), u32(mon, 12), u32(mon, 16)
    return { a & 0x7FF, b & 0x7FF, (b >> 11) & 0x7FF, (c >> 16) & 0x7FF }
  end
  --- Species id read from decrypted substructures (`L.subs`).
  ---@param s table substructures from `L.subs`
  ---@return integer
  function L.subs_species(s) return u16(s.raw, 16) & L.SPECIES_MASK end
  --- Held item id read from decrypted substructures (`L.subs`).
  ---@param s table substructures from `L.subs`
  ---@return integer
  function L.subs_item(s) return u32(s.raw, 20) & 0x3FF end
  --- Sets the held item in decrypted substructures, keeping the bits around it.
  ---@param s table substructures from `L.subs`
  ---@param v integer item id
  ---@return table s the same table
  function L.with_item(s, v) s.raw = put32(s.raw, 20, (u32(s.raw, 20) & ~0x3FF) | (v & 0x3FF)); return s end
  --- Sets the species in decrypted substructures, keeping the bits around it.
  ---@param s table substructures from `L.subs`
  ---@param v integer species id
  ---@return table s the same table
  function L.with_species(s, v) s.raw = s.raw:sub(1, 16) .. string.pack("<I2", v & 0xFFFF) .. s.raw:sub(19); return s end
  --- Map section where the Pokémon was met.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.met_area(mon) return mon:byte(31) end
  --- The origins word: met level in bits 0-6, origin game in bits 7-10, OT gender in bit 15.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.origins(mon) return ((u32(mon, 20) >> 19) & 0x7F) | (((mon:byte(51) >> 6) & 1) << 15) end
  --- Sets the original trainer's gender bit (bit 15 of the origins word) in decrypted substructures.
  ---@param s table substructures from `L.subs`
  ---@param g integer 0 or 1
  ---@return table s the same table
  function L.with_ot_gender(s, g)
    local b = (s.raw:byte(51) & ~0x40) | ((g & 1) << 6)
    s.raw = s.raw:sub(1, 50) .. string.char(b) .. s.raw:sub(52)
    return s
  end
  --- The shiny value of a personality and trainer id; below 8 is shiny. Where the layout has a shiny modifier bit it flips the answer (see `L.shiny`).
  ---@param pid integer personality
  ---@param otid integer full trainer id
  ---@return integer
  function L.shiny_value(pid, otid) return (otid & 0xFFFF) ~ (otid >> 16) ~ (pid & 0xFFFF) ~ (pid >> 16) end
  --- True when the Pokémon is shiny. The flat layout stores the state (isShiny: 0 none, 1 shiny, 2 rare, 3 legendary); the personality does not decide it.
  ---@param mon string the Pokémon's bytes
  ---@return boolean
  function L.shiny(mon) return (u32(mon, 20) >> 26) & 3 ~= 0 end
  function L.valid() return true end
  --- True when the slot holds a Pokémon (the hasSpecies flag).
  ---@param mon string the Pokémon's bytes
  ---@return boolean
  function L.has(mon) return u16(mon, 16) ~= 0 end
  --- True when the Pokémon is an egg.
  ---@param mon string the Pokémon's bytes
  ---@return boolean
  function L.egg(mon) return (u32(mon, 20) >> 15) & 1 == 1 end
  --- `L.has` read from the game's memory at the struct's address.
  ---@param m table memory object with read8, read16 and read32
  ---@param a integer address of the struct
  ---@return boolean
  function L.has_at(m, a) return m.read16(a + 16) ~= 0 end
  --- `L.egg` read from the game's memory at the struct's address.
  ---@param m table memory object with read8, read16 and read32
  ---@param a integer address of the struct
  ---@return boolean
  function L.egg_at(m, a) return (m.read32(a + 20) >> 15) & 1 == 1 end
  --- Current HP of a Pokémon.
  ---@param mon string the Pokémon's bytes
  ---@return integer
  function L.hp(mon) return u16(mon, 62) end
  --- True when a u16 carries the fallen mark (see lib/challenge.lua).
  ---@param v integer the u16 that holds the mark
  ---@return boolean
  function L.marked16(v) return v & MARK_MASK == MARK end
  --- True when the Pokémon carries the fallen mark.
  ---@param mon string the Pokémon's bytes
  ---@return boolean
  function L.marked(mon) return L.marked16(u16(mon, MARK_AT)) end
  --- The u16 with the fallen mark set and the other bits kept.
  ---@param v integer the u16 that holds the mark
  ---@return integer
  function L.mark16(v) return (v & ~MARK_MASK & 0xFFFF) | MARK end
  --- Sets the fallen mark on the Pokémon at an address in the game's memory.
  ---@param m table memory object with read16 and write16
  ---@param a integer address of the struct
  function L.mark_at(m, a) m.write16(a + MARK_AT, L.mark16(m.read16(a + MARK_AT))) end
  --- Takes the fallen mark off the Pokémon at an address in the game's memory; the other bits stay.
  ---@param m table memory object with read16 and write16
  ---@param a integer address of the struct
  function L.unmark_at(m, a) m.write16(a + MARK_AT, m.read16(a + MARK_AT) & ~MARK_MASK & 0xFFFF) end
  --- True when the Pokémon at an address in the game's memory carries the fallen mark.
  ---@param m table memory object with read16
  ---@param a integer address of the struct
  ---@return boolean
  function L.marked_at(m, a) return L.marked16(m.read16(a + MARK_AT)) end
  return L
end

local const = require("data.symbols").const
local L = M.layout(const)
for k, v in pairs(L) do M[k] = v end

-- Nincada leaves two Pokémon with one personality and one trainer id: Ninjask and a Shedinja. Whoever looks for a Pokémon by those
-- must tell the two apart. Only Shedinja is set apart, as it never evolves: Nincada, and any other, keeps its identity as it evolves
local SHEDINJA = const.SPECIES_SHEDINJA or 303
--- What tells a Pokémon from the others of its game, kept as it evolves: personality, trainer id, and whether it is the Shedinja.
---@param mon string the Pokémon's bytes
---@return string
function M.ident(mon) return mon:sub(1, 8) .. (M.has(mon) and M.species(mon) == SHEDINJA and "S" or "") end
--- The identity (M.ident) of the Pokémon at an address in the game's memory.
---@param m table memory object with readRange
---@param a integer address of the struct
---@return string
function M.ident_at(m, a) return M.ident(m.readRange(a, M.BOX_BYTES)) end

--- Is this Pokémon in the boxes of a packed PC (M.packed_pc)? A record keeps the personality, the OT id and the species.
---@param m table memory object with read16 and read32
---@param c table symbols.lua `const` of the game
---@param mon string the Pokémon's bytes
---@return boolean
function M.in_packed_pc(m, c, mon)
  local pid, ot = string.unpack("<I4I4", mon)
  local shed = M.species(mon) == SHEDINJA
  for b = 0, (c.CFRU_PC_BOXES or 0) - 1 do
    local box = m.read32(c.CFRU_PC_TABLE + b * 4)
    for i = 0, c.CFRU_PC_SLOTS - 1 do
      local a = box + i * c.CFRU_PC_SIZE
      if m.read32(a) == pid and m.read32(a + 4) == ot then
        local species = m.read16(a + c.CFRU_PC_SPECIES)
        if species ~= 0 and (species == SHEDINJA) == shed then return true end
      end
    end
  end
  return false
end

return M
