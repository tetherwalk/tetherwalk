-- SPDX-License-Identifier: GPL-3.0-or-later

-- Reading/writing the game state. The SaveBlock offsets that differ between games come from the ROM's data (const.SB1_*). The save blocks are located through a pointer on every read
-- (gSaveBlock1Ptr moves in every game:), never through a fixed address.
local syms = require("data.symbols")
local A, K = syms.addr, syms.const

local M = {
  HEAP = 0x02000000,     -- gHeap: the base of EWRAM in every one of these games
  SB1_POS = 0x00,        -- s16 x, s16 y (map coordinates, without MAP_OFFSET)
  SB1_LOCATION = 0x04,   -- s8 mapGroup, s8 mapNum
  SB1_FLAGS = K.SB1_FLAGS, -- flags_count / 8 bytes (Emerald 300, FireRed 288)
  SB1_VARS = K.SB1_VARS,   -- vars_count u16 (256; 258 on a hack with its own story var 0x4100)
  SB2_GENDER = 0x08,
  SB1_MONEY = K.SB1_MONEY, -- u32 encrypted with SaveBlock2.encryptionKey (XOR)
  SB2_KEY = K.SB2_KEY,
  SB1_GAME_STATS = K.SB1_GAME_STATS, -- 64 u32 encrypted with the same key
  MAX_STAT = 0xFFFFFF,   -- IncrementGameStat does not go past this
  SB1_BAG = K.SB1_BAG,   -- the 5 bag pockets (items, key items, Poké Balls, TMs/HMs, berries)
  BAG_BYTES = K.BAG_BYTES or 0x2E8, -- a rebuilt game's eight pockets are 0xB24 (its data); pret's five 0x2E8
  BAG_PTR = K.BAG_PTR,   -- CFRU's gBagPockets (the bag is five EWRAM arrays, not offsets into SaveBlock1): nil elsewhere
  MAX_MONEY = 999999,
  -- Pokédex "seen" (pret, reference: struct Pokedex at SaveBlock2+0x18, seen +0x44; the game keeps two more copies in
  -- SaveBlock1 and clears a bit the three do not agree on), by national number - 1
  -- (a game whose data leave SB2_DEX_SEEN false keeps its flags elsewhere: dex_seen() is nil, add_dex_seen() adds none)
  SB2_DEX_SEEN = K.SB2_DEX_SEEN or nil, SB1_SEEN1 = K.SB1_SEEN1, SB1_SEEN2 = K.SB1_SEEN2, DEX_BYTES = K.DEX_BYTES or 52,
  -- the block SB2_DEX_SEEN is an offset into: SaveBlock2 on pret's layout, SaveBlock1 where the data say DEX_IN_SB1 (1.9.2 keeps
  -- dexSeen and dexCaught there, and the header's two seen offsets are one array)
  DEX_IN_SB1 = (K.DEX_IN_SB1 or 0) ~= 0,
  -- the solo home (SB1_UNUSED, the bytes no vanilla code reads or writes): SaveBlock1's unused tail on pret's layout, SaveBlock2's
  -- hall-of-fame records where the data say HOME_SB2
  HOME_SB2 = (K.HOME_SB2 or 0) ~= 0,
  -- a home that is not zero in a new game (HOME_CLEAR, the offset of a u32 mark in it): 1.9.2's ClearRankingHallRecords writes EOS
  -- (0xFF) into every record's name[0], which the challenge's bitmaps would read as marks. Save:home() zeroes such a home once and
  -- writes the mark at HOME_CLEAR; a new game's clear breaks the mark again (its winStreak and name[0]), so that home is zeroed too
  HOME_CLEAR = K.HOME_CLEAR, HOME_BYTES = K.SB1_UNUSED_BYTES, HOME_MARK = 0x314D4F48, -- "HOM1"
  OBJ_SIZE = 0x24,
  OBJ_COUNT = 16,
  MAP_OFFSET = syms.const.MAP_OFFSET,
}

local function s16(v) return v >= 0x8000 and v - 0x10000 or v end
-- struct ObjectEvent's graphicsId: Emerald's u8 at +5, unless the game's data say otherwise (the expansion's u16 at +4)
local GFX_AT, GFX_BYTES = K.OBJ_GFX_AT, K.OBJ_GFX_BYTES
if GFX_AT == nil then GFX_AT = 5 end -- false = unresolved in a closed build: the graphics id is not read, not guessed
if GFX_BYTES == nil then GFX_BYTES = 1 end
local function ewram(p) return p >= 0x02000000 and p < 0x02040000 end

local Save = {}
Save.__index = Save

--- Creates the save-state accessor over a memory reader.
---@param mem table { read8, read16, read32, readRange, write8, write16, write32 } over absolute addresses
---@return table
function M.new(mem)
  return setmetatable({ mem = mem }, Save)
end

--- True while the engine is moving the save blocks (pret: MoveSaveBlocks_ResetHeap, at every map load and battle start). It copies some 50 KB
--- to the heap and back with the interrupts off, which takes longer than a frame, so a frame can end half way through: the pointers then
--- lead to blocks not written yet, and what is written into them (or was, after the copy to the heap) is lost. Told by the heap, which
--- opens with a block header (pret: struct MemBlock, magic 0xA3A3) at any other moment and with the player's name during the move.
---@return boolean
function Save:moving()
  if not ewram(self.mem.read32(A.gSaveBlock1Ptr)) then return false end
  local w = self.mem.read32(M.HEAP)
  return w ~= 0 and not (w >> 16 == 0xA3A3 and w & 0xFFFF <= 1)
end

--- The address of SaveBlock1, or nil when no game is loaded (the pointer is not in EWRAM).
---@return integer?
function Save:sb1()
  local p = self.mem.read32(A.gSaveBlock1Ptr)
  return ewram(p) and p or nil
end

---@return integer?
function Save:sb2()
  local p = self.mem.read32(A.gSaveBlock2Ptr)
  return ewram(p) and p or nil
end

--- The base of the solo home (SB1_UNUSED), through whichever save-block pointer the data name, or nil (no home, or the block is not in EWRAM). The pointers move at every map load and battle start, so it is read every time.
---@return integer?
function Save:home()
  if not K.SB1_UNUSED then return nil end
  local p = self.mem.read32(M.HOME_SB2 and A.gSaveBlock2Ptr or A.gSaveBlock1Ptr)
  if not ewram(p) then return nil end
  local h = p + K.SB1_UNUSED
  if M.HOME_CLEAR and self.mem.read32(h + M.HOME_CLEAR) ~= M.HOME_MARK then
    for i = 0, M.HOME_BYTES - 4, 4 do self.mem.write32(h + i, 0) end
    self.mem.write32(h + M.HOME_CLEAR, M.HOME_MARK)
  end
  return h
end

--- The address of the block the Pokédex flag arrays are in (see DEX_IN_SB1), or nil when it is not in EWRAM.
---@return integer?
function Save:dex_block()
  local p = self.mem.read32(M.DEX_IN_SB1 and A.gSaveBlock1Ptr or A.gSaveBlock2Ptr)
  return ewram(p) and p or nil
end

--- True when the game is in the overworld (callback2 = CB2_Overworld): the only state in which anything is touched.
---@return boolean
function Save:overworld()
  return self.mem.read32(A.gMain + 4) == (A.CB2_Overworld | 1)
end

--- The address of object event i of gObjectEvents.
---@param i integer 0-based object index
---@return integer
function Save:object_addr(i) return A.gObjectEvents + i * M.OBJ_SIZE end

--- The index of the player's own object event.
---@return integer
function Save:player_object_id() return self.mem.read8(A.gPlayerAvatar + 5) end

--- Object `i` of gObjectEvents.
---@param i integer object index
---@return table? object { active, moving (held movement in progress), finished (that movement has ended), act (movementActionId: the action running or last run), local_id, gfx, x, y, dir, elev }; nil if the index is out of range
function Save:object(i)
  if i < 0 or i >= M.OBJ_COUNT then return nil end
  -- one read of the whole struct: every emulator read is a script call that allocates, and this runs several times a frame
  local s = self.mem.readRange(self:object_addr(i), M.OBJ_SIZE)
  local flags = s:byte(1)
  return {
    active = flags & 1 == 1,
    moving = flags & 0x40 ~= 0, -- held movement in progress
    finished = flags & 0x80 ~= 0, -- that movement has ended (the game clears both on the next one)
    act = s:byte(0x1C + 1), -- movementActionId: the action running or last run (the partner's steps)
    local_id = s:byte(8 + 1),
    gfx = GFX_AT and ((GFX_BYTES == 2 and (string.unpack("<I2", s, GFX_AT + 1))) or s:byte(GFX_AT + 1)) or nil,
    x = string.unpack("<i2", s, 0x10 + 1) - M.MAP_OFFSET,
    y = string.unpack("<i2", s, 0x10 + 2 + 1) - M.MAP_OFFSET,
    dir = s:byte(0x18 + 1) & 0xF,
    elev = s:byte(0x0B + 1) & 0xF,
  }
end

--- Indexes (READ ONLY) of every active object whose local id is `local_id`, lowest first (a map's objects have their own ids; the partner's is 0xF1).
---@param local_id integer
---@return integer[]
function Save:objects_with(local_id)
  local size = M.OBJ_SIZE
  local all = self.mem.readRange(self:object_addr(0), M.OBJ_COUNT * size) -- one read of the table, as in Save:object
  -- asked several times a frame and the table rarely changes: the answer for the same bytes is kept (READ ONLY)
  local kept = self.scanned
  if not kept or kept.all ~= all then kept = { all = all, ids = {} }; self.scanned = kept end
  local ids = kept.ids[local_id]
  if ids then return ids end
  ids = {}
  for i = 0, M.OBJ_COUNT - 1 do
    local at = i * size + 1
    if all:byte(at) & 1 == 1 and all:byte(at + 8) == local_id then ids[#ids + 1] = i end
  end
  kept.ids[local_id] = ids
  return ids
end

--- The player's position.
---@return table? position { group, map, x, y, dir, elev, gender }; nil if it cannot be read safely
function Save:position()
  local sb1 = self:sb1()
  if not sb1 or not self:overworld() then return nil end
  local m = self.mem
  local obj = self:object(self:player_object_id())
  if not obj or not obj.active then return nil end
  local sb2 = m.read32(A.gSaveBlock2Ptr)
  return {
    x = s16(m.read16(sb1 + M.SB1_POS)), y = s16(m.read16(sb1 + M.SB1_POS + 2)),
    group = m.read8(sb1 + M.SB1_LOCATION), map = m.read8(sb1 + M.SB1_LOCATION + 1),
    dir = obj.dir, elev = obj.elev,
    gender = ewram(sb2) and m.read8(sb2 + M.SB2_GENDER) or 0,
  }
end

-- CFRU (Radical Red) keeps the flags 0x900..0x18FF and the vars 0x5000..0x51FF in EWRAM arrays of its own (K.CFRU_EXT_FLAGS, K.CFRU_EXT_VARS)
local EXT_FLAG_FIRST, EXT_FLAG_END = 0x900, 0x1900
local EXT_VAR_FIRST, EXT_VAR_END = 0x1000, 0x1200 -- as var indexes (id - 0x4000)
local function ext_flag(id) return K.CFRU_EXT_FLAGS and id >= EXT_FLAG_FIRST and id < EXT_FLAG_END end
local function ext_var(idx) return K.CFRU_EXT_VARS and idx >= EXT_VAR_FIRST and idx < EXT_VAR_END end

--- The story's flag block: SaveBlock1's, then (CFRU) the array of the flags past it, so a flag id is still its bit number.
---@return string? flags nil when no game is loaded
function Save:flags_raw()
  local sb1 = self:sb1()
  if not sb1 then return nil end
  local n = require("lib.flagpolicy").FLAGS_COUNT // 8
  if not K.CFRU_EXT_FLAGS then return self.mem.readRange(sb1 + M.SB1_FLAGS, n) end
  local own = EXT_FLAG_FIRST // 8
  return self.mem.readRange(sb1 + M.SB1_FLAGS, own) .. self.mem.readRange(K.CFRU_EXT_FLAGS, n - own)
end

--- The var block: SaveBlock1's vars, then (CFRU) zeros up to the extended array's first index and the array, so a var index is still id - 0x4000. The block is sparse: the hole is 7,680 bytes of zeros on the wire at the join, and a compact block would need a slot map in flagsync, follow and reunite.
---@return string? vars nil when no game is loaded
function Save:vars_raw()
  local sb1 = self:sb1()
  if not sb1 then return nil end
  local n = require("lib.flagpolicy").VARS_COUNT
  if not K.CFRU_EXT_VARS then return self.mem.readRange(sb1 + M.SB1_VARS, n * 2) end
  return self.mem.readRange(sb1 + M.SB1_VARS, 512) .. string.rep("\0", (EXT_VAR_FIRST - 256) * 2)
    .. self.mem.readRange(K.CFRU_EXT_VARS, (n - EXT_VAR_FIRST) * 2)
end

--- Sets or clears a story flag; false when the flag has no number in this game or no game is loaded.
---@param id integer? flag id
---@param v boolean|integer true or 1 sets it
---@return boolean ok
function Save:write_flag(id, v)
  local sb1 = self:sb1()
  if not sb1 or not id then return false end -- no id: the game's data have no number for that flag
  local a = sb1 + M.SB1_FLAGS + id // 8
  if ext_flag(id) then a = K.CFRU_EXT_FLAGS + (id - EXT_FLAG_FIRST) // 8 end
  local b = self.mem.read8(a)
  local mask = 1 << (id % 8)
  self.mem.write8(a, v == 1 and (b | mask) or (b & ~mask))
  return true
end

--- CFRU keeps the flags 0x900..0x18FF in its own array (K.CFRU_EXT_FLAGS): the Exp. Share 0x906 lives there
---@param id integer flag id
---@return integer? bit 0 or 1, nil when no game is loaded
function Save:flag(id)
  if ext_flag(id) then
    local d = id - 0x900
    return (self.mem.read8(K.CFRU_EXT_FLAGS + d // 8) >> (d % 8)) & 1
  end
  local sb1 = self:sb1()
  return sb1 and id and (self.mem.read8(sb1 + M.SB1_FLAGS + id // 8) >> (id % 8)) & 1 or nil
end

local function key(self) return self.mem.read32(self.mem.read32(A.gSaveBlock2Ptr) + M.SB2_KEY) end

--- The player's money (the game keeps it XORed with the save key), or nil when no game is loaded.
---@return integer?
function Save:money()
  local sb1 = self:sb1()
  return sb1 and self.mem.read32(sb1 + M.SB1_MONEY) ~ key(self) or nil
end

--- Sets the money, clamped to 0..M.MAX_MONEY.
---@param v integer
---@return boolean ok
function Save:set_money(v)
  local sb1 = self:sb1()
  if not sb1 then return false end
  v = math.max(0, math.min(M.MAX_MONEY, v))
  self.mem.write32(sb1 + M.SB1_MONEY, v ~ key(self))
  return true
end

--- The Pokédex "seen" bits (DEX_BYTES as a string), or nil when the game keeps none.
---@return string?
function Save:dex_seen()
  if not M.SB2_DEX_SEEN then return nil end
  local sb2 = self:dex_block()
  if not sb2 then return nil end
  return self.mem.readRange(sb2 + M.SB2_DEX_SEEN, M.DEX_BYTES)
end

--- Adds the "seen" bits of `s` to the three copies the game keeps.
---@param s string a `dex_seen` string
---@return integer new how many species are new
function Save:add_dex_seen(s)
  local m = self.mem
  local sb1, sb2 = self:sb1(), self:dex_block()
  if not M.SB2_DEX_SEEN or not sb1 or not sb2 or type(s) ~= "string" or #s ~= M.DEX_BYTES then return 0 end
  local new = 0
  for i = 0, M.DEX_BYTES - 1 do
    local have, add = m.read8(sb2 + M.SB2_DEX_SEEN + i), s:byte(i + 1)
    local v = have | add
    if v ~= have then
      for b = 0, 7 do if (v ~ have) >> b & 1 == 1 then new = new + 1 end end
      m.write8(sb2 + M.SB2_DEX_SEEN + i, v)
    end
    if not M.DEX_IN_SB1 then -- (the one array of SaveBlock1 was written above)
      m.write8(sb1 + M.SB1_SEEN1 + i, v)
      m.write8(sb1 + M.SB1_SEEN2 + i, v)
    end
  end
  return new
end

--- A game stat (a 32-bit counter XORed with the save key), or nil when no game is loaded.
---@param id integer
---@return integer?
function Save:stat(id)
  local sb1 = self:sb1()
  return sb1 and self.mem.read32(sb1 + M.SB1_GAME_STATS + id * 4) ~ key(self) or nil
end

--- Adds d to a game stat, clamped to 0..M.MAX_STAT.
---@param id integer
---@param d integer
---@return boolean ok
function Save:add_stat(id, d)
  local v = self:stat(id)
  if not v then return false end
  self.mem.write32(self:sb1() + M.SB1_GAME_STATS + id * 4, math.max(0, math.min(M.MAX_STAT, v + d)) ~ key(self))
  return true
end

-- The whole bag (copy and restore). Each slot is { u16 item, u16 quantity encrypted with the key }; the key changes
-- in every battle (MoveSaveBlocks_ResetHeap), so the copy keeps the quantities in the clear and they are encrypted on restore.
local function bag_xor(b, k)
  local out = {}
  for i = 1, #b, 4 do
    local id, q = string.unpack("<I2I2", b, i)
    out[#out + 1] = string.pack("<I2I2", id, q ~ k)
  end
  return table.concat(out)
end

-- CFRU's bag is not in SaveBlock1: gBagPockets (K.BAG_PTR) holds five { u32 pointer, u16 slots } rows that point at
-- the pockets' own EWRAM arrays (items, key items, Poke Balls, TMs/HMs, berries; K.BAG_*_N slots each). The copy is those five arrays in a
-- row, so it has the same shape as the vanilla one (slots of { u16 item, u16 quantity }), only longer
local POCKET_SLOTS = { K.BAG_ITEMS_N, K.BAG_KEY_N, K.BAG_BALLS_N, K.BAG_TMS_N, K.BAG_BERRIES_N }
local function pocket_base(self, i)
  local p = self.mem.read32(M.BAG_PTR + 8 * (i - 1))
  return ewram(p) and p or nil
end
local function pocket_bytes()
  local n = 0
  for _, s in ipairs(POCKET_SLOTS) do n = n + 4 * s end
  return n
end

--- The bag as one string of item and quantity pairs, decrypted. A game whose bag is not found (SB1_BAG false and no BAG_PTR) has none to copy: nil, and nothing to restore.
---@return string?
function Save:bag_raw()
  if M.BAG_PTR then
    local parts = {}
    for i, s in ipairs(POCKET_SLOTS) do
      local base = pocket_base(self, i)
      if not base then return nil end
      parts[i] = self.mem.readRange(base, 4 * s)
    end
    return bag_xor(table.concat(parts), key(self) & 0xFFFF)
  end
  local sb1 = M.SB1_BAG and self:sb1()
  return sb1 and bag_xor(self.mem.readRange(sb1 + M.SB1_BAG, M.BAG_BYTES), key(self) & 0xFFFF) or nil
end

--- How many of an item the bag holds, every slot of it together, or nil when there is no bag to read.
---@param item integer
---@return integer?
function Save:bag_count(item)
  local n, k = 0, nil
  local function add(at, bytes)
    local b = self.mem.readRange(at, bytes)
    for i = 1, #b, 4 do
      local id, q = string.unpack("<I2I2", b, i)
      if id == item then
        k = k or key(self) & 0xFFFF
        n = n + (q ~ k)
      end
    end
  end
  if M.BAG_PTR then
    for i, s in ipairs(POCKET_SLOTS) do
      local base = pocket_base(self, i)
      if not base then return nil end
      add(base, 4 * s)
    end
    return n
  end
  local sb1 = M.SB1_BAG and self:sb1()
  if not sb1 then return nil end
  add(sb1 + M.SB1_BAG, M.BAG_BYTES)
  return n
end

--- Writes the bag back from the string bag_raw returned.
---@param b string
---@return boolean ok
function Save:set_bag_raw(b)
  if M.BAG_PTR then
    if #b ~= pocket_bytes() then return false end
    b = bag_xor(b, key(self) & 0xFFFF)
    local at = 1
    for i, s in ipairs(POCKET_SLOTS) do
      local base = pocket_base(self, i)
      if not base then return false end
      for j = 0, 4 * s - 4, 4 do self.mem.write32(base + j, (string.unpack("<I4", b, at + j))) end
      at = at + 4 * s
    end
    return true
  end
  local sb1 = M.SB1_BAG and self:sb1()
  if not sb1 or #b ~= M.BAG_BYTES then return false end
  b = bag_xor(b, key(self) & 0xFFFF)
  for i = 0, #b - 4, 4 do self.mem.write32(sb1 + M.SB1_BAG + i, (string.unpack("<I4", b, i + 1))) end
  return true
end

-- A slot with no item always holds quantity 0: every function of the game that empties a slot clears both, and every pocket ends at its first
-- slot with no item. A version before this one could leave a mark in the quantity of an empty slot (only ever these three bits: the two of a
-- bad egg and the one of an egg, which the game had put past the party). The game then sorts that slot as if it were taken, so everything
-- behind it stops showing.
local GHOST_BITS = 0x4500

--- Clears the quantity of the slots with no item that were marked so. Nothing else is written, no slot is moved: the game closes the pocket up
--- by itself each time it is opened (pret: UpdatePocketItemList; TMCaseSetup_GetTMCount, Pocket_CalculateNItemsAndMaxShowed). Read back
--- afterwards: if the bag is not the same but for those slots, the bytes that were there return.
--- Only where the bag is in SaveBlock1. CFRU's arrays (BAG_PTR) are out of reach of that fault, so nothing is looked for there.
---@return integer cleared
---@return string? why nothing was cleared although some slot is not as it should be
---@return integer? odd slots with an item and more units than any pocket takes (999): the same fault. What they held is not known: left alone
function Save:mend_bag()
  local b = not M.BAG_PTR and not K.BAG_BYTES and self:bag_raw()
  if not b then return 0 end
  local at, hurt, good, odd = self:sb1() + M.SB1_BAG, {}, {}, 0
  for i = 1, #b, 4 do
    local id, q = string.unpack("<I2I2", b, i)
    if id == 0 and q ~= 0 then
      if q & ~GHOST_BITS ~= 0 then return 0, "a quantity of another kind" end -- not that fault: nothing is known of this bag
      hurt[#hurt + 1] = at + i + 1 -- (i counts from 1; the quantity is the slot's second halfword)
      good[#good + 1] = "\0\0\0\0"
    else
      if q > 999 then odd = odd + 1 end
      good[#good + 1] = b:sub(i, i + 3)
    end
  end
  if #hurt == 0 then return 0, nil, odd end
  local m, was, empty = self.mem, {}, key(self) & 0xFFFF
  for i, a in ipairs(hurt) do was[i] = m.read16(a); m.write16(a, empty) end
  if self:bag_raw() == table.concat(good) then return #hurt, nil, odd end
  for i, a in ipairs(hurt) do m.write16(a, was[i]) end
  return 0, "the bag did not read back"
end

--- CFRU (Radical Red) answers yes on a full pocket and writes the item just before it, over the last slot of the pocket before:
--- whether the pocket of `item` really takes `n` more, to be asked before adding them. True on every other game, whose
--- AddBagItem says it itself. Measured on Radical Red 4.1: a stack takes the units up to 999 (beyond, the engine says no, free
--- slots or not); another item needs a free slot.
---@param item integer
---@param n? integer units, 1 by default
---@return boolean
function Save:bag_room(item, n)
  if not M.BAG_PTR then return true end
  local row = M.BAG_PTR + 8 * (self.mem.read8(A.gItems + item * (K.ITEM_BYTES or 44) + 26) - 1) -- struct Item's pocket
  local base, k = self.mem.read32(row), key(self) & 0xFFFF
  if row < M.BAG_PTR or not ewram(base) then return false end
  local b, free = self.mem.readRange(base, 4 * self.mem.read16(row + 4)), false
  for i = 1, #b, 4 do
    local id, q = string.unpack("<I2I2", b, i)
    if id == item then return (q ~ k) + (n or 1) <= 999 end
    free = free or id == 0
  end
  return free
end

--- Takes one of an item out of the bag (the first slot that holds it; an emptied slot is cleared).
---@param id integer item id
---@return boolean ok false when the bag has none
function Save:remove_item(id)
  local b = self:bag_raw()
  if not b then return false end
  for i = 1, #b, 4 do
    local item, q = string.unpack("<I2I2", b, i)
    if item == id and q > 0 then
      b = b:sub(1, i - 1) .. string.pack("<I2I2", q > 1 and item or 0, q - 1) .. b:sub(i + 4)
      return self:set_bag_raw(b)
    end
  end
  return false
end

--- Puts back one item that remove_item took: on its own slot, or on the first free one of the items pocket.
---@param id integer item id (one of the items pocket)
---@return boolean ok false when there is no room
function Save:return_item(id)
  local b = self:bag_raw()
  if not b then return false end
  local free
  for i = 1, math.min(#b, 4 * (K.BAG_ITEMS_N or 0)), 4 do
    local item, q = string.unpack("<I2I2", b, i)
    if item == id and q > 0 and q ~= 99 then free = i break end -- 99: a full slot of Ruby, Sapphire and Emerald
    if item == 0 and not free then free = i end
  end
  if not free then return false end
  local item, q = string.unpack("<I2I2", b, free)
  return self:set_bag_raw(b:sub(1, free - 1) .. string.pack("<I2I2", id, item == id and q + 1 or 1) .. b:sub(free + 4))
end

--- Puts back one unit of an item that left the bag after `was` was read: on its own stack, or on the first free slot of the pocket that
--- held it then (it had a place there). Never more units than there were, and never an item that was not there.
---@param id integer item id
---@param was string? the bag before (bag_raw)
---@return boolean ok
function Save:put_back(id, was)
  local b = self:bag_raw()
  if not b or not was or #was ~= #b or id == 0 then return false end
  local at = 1
  for _, slots in ipairs(POCKET_SLOTS) do
    local had, most, has, own, free = 0, 0, 0, nil, nil
    for i = at, at + 4 * slots - 4, 4 do
      local item, q = string.unpack("<I2I2", was, i)
      if item == id then had, most = had + q, math.max(most, q) end
    end
    for i = at, at + 4 * slots - 4, 4 do
      local item, q = string.unpack("<I2I2", b, i)
      if item == id then
        has = has + q
        if q < most and not own then own = i end -- a stack no fuller than it was: a slot's limit is each game's own
      elseif item == 0 and not free then free = i end
    end
    if had > 0 then
      local i = own or free
      if has >= had or not i then return false end
      local q = own and select(2, string.unpack("<I2I2", b, i)) or 0
      return self:set_bag_raw(b:sub(1, i - 1) .. string.pack("<I2I2", id, q + 1) .. b:sub(i + 4))
    end
    at = at + 4 * slots
  end
  return false
end

--- Whether an item was in the Poke Balls pocket of a copy of the bag (bag_raw).
---@param id integer
---@param was string?
---@return boolean
function Save:is_ball_in(id, was)
  local from = 4 * ((K.BAG_ITEMS_N or 0) + (K.BAG_KEY_N or 0))
  for i = from + 1, math.min(from + 4 * (K.BAG_BALLS_N or 0), was and #was or 0) - 3, 4 do
    if string.unpack("<I2", was, i) == id then return id ~= 0 end
  end
  return false
end

--- Play time in minutes (SaveBlock2: hours u16 at +0x0E, minutes u8 at +0x10).
---@return integer? minutes nil when SaveBlock2 is not in EWRAM
function Save:play_minutes()
  local sb2 = self.mem.read32(A.gSaveBlock2Ptr)
  if not ewram(sb2) then return nil end
  return self.mem.read16(sb2 + 0x0E) * 60 + self.mem.read8(sb2 + 0x10)
end

--- How many of an item the bag holds (every pocket).
---@param id integer item id
---@return integer? count nil when the bag cannot be read
function Save:item_count(id)
  local b, n = self:bag_raw(), 0
  if not b then return nil end
  for i = 1, #b, 4 do
    local item, q = string.unpack("<I2I2", b, i)
    if item == id then n = n + q end
  end
  return n
end

--- The value of a story var, or nil when no game is loaded.
---@param idx integer var index (id - 0x4000)
---@return integer?
function Save:var(idx)
  if ext_var(idx) then return self.mem.read16(K.CFRU_EXT_VARS + (idx - EXT_VAR_FIRST) * 2) end
  local sb1 = self:sb1()
  return sb1 and self.mem.read16(sb1 + M.SB1_VARS + idx * 2) or nil
end

--- Writes a story var.
---@param idx integer var index (id - 0x4000)
---@param v integer
---@return boolean ok
function Save:write_var(idx, v)
  if ext_var(idx) then self.mem.write16(K.CFRU_EXT_VARS + (idx - EXT_VAR_FIRST) * 2, v); return true end
  local sb1 = self:sb1()
  if not sb1 then return false end
  self.mem.write16(sb1 + M.SB1_VARS + idx * 2, v)
  return true
end

-- ---------------------------------------------------------------------------------------------------------------------------------
-- The flash file (a .sav the emulator writes), read and written as whole sectors. A rebuilt game: SAVE_SLOTS slots of
-- SAVE_SECTORS sectors, each 4096 bytes: 4084 bytes of data, then the footer id u16, checksum u16, signature u32, counter u32. The
-- sector ids rotate on every save, so a sector's place in the file says nothing about what it holds: the id does. The three blocks
-- (SaveBlock2, SaveBlock1, PokemonStorage) are cut into consecutive ids of 4084 bytes (the last one shorter): SAVE_*_ID, SAVE_*_BYTES.
-- mGBA appends 16 bytes of clock to the file; only the whole sectors are read, and flash_file keeps whatever follows them.
local FLASH_SECTOR, FLASH_DATA = 4096, 4084 -- the signature is the game's own (K.SAVE_SIGNATURE)

--- The game's sector checksum of the data part of a flash sector.
---@param data string
---@return integer
function M.flash_sum(data)
  local sum = 0
  for i = 1, #data - 3, 4 do sum = sum + string.unpack("<I4", data, i) end
  sum = sum & 0xFFFFFFFF
  return ((sum >> 16) + (sum & 0xFFFF)) & 0xFFFF
end

local function blocks()
  return { sb2 = { K.SAVE_SB2_ID, K.SAVE_SB2_BYTES }, sb1 = { K.SAVE_SB1_ID, K.SAVE_SB1_BYTES }, pc = { K.SAVE_PC_ID, K.SAVE_PC_BYTES } }
end

--- Parses a flash save file: the slot with the highest counter whose every sector carries the signature, a checksum that matches and an id no other sector of the slot has.
---@param file string the save file
---@return table? img { slot, counter, order = { id -> position in the file }, data = { id -> 4084 bytes }, file = the file as read }
---@return string? reason when nil
function M.flash_read(file)
  local slots, per = K.SAVE_SLOTS, K.SAVE_SECTORS
  if not slots or not per then return nil, "this game's data carry no flash geometry (SAVE_SLOTS, SAVE_SECTORS)" end
  if #file < slots * per * FLASH_SECTOR then return nil, "the file is shorter than " .. slots * per .. " sectors" end
  local best, why
  for slot = 0, slots - 1 do
    local img, ok, counter = { slot = slot, order = {}, data = {}, file = file }, true, nil
    for i = 0, per - 1 do
      local at = (slot * per + i) * FLASH_SECTOR
      local data = file:sub(at + 1, at + FLASH_DATA)
      local id, sum, sig, cnt = string.unpack("<I2I2I4I4", file, at + FLASH_DATA + 1)
      if sig ~= K.SAVE_SIGNATURE then ok, why = false, "slot " .. slot .. " sector " .. i .. ": no signature"; break end
      if sum ~= M.flash_sum(data) then ok, why = false, "slot " .. slot .. " sector " .. i .. ": checksum"; break end
      if id >= per or img.order[id] then ok, why = false, "slot " .. slot .. " sector " .. i .. ": id " .. id .. " out of range or repeated"; break end
      img.order[id], img.data[id], counter = i, data, math.max(counter or 0, cnt)
    end
    if ok and (not best or counter > best.counter) then img.counter, best = counter, img end
  end
  if not best then return nil, why end
  return best
end

--- One block as one string, its sectors joined (a short last chunk is cut to size).
---@param img table flash image (see `flash_read`)
---@param name string "sb2", "sb1" or "pc"
---@return string? block nil when a sector is missing
function M.flash_block(img, name)
  local id, size = table.unpack(blocks()[name])
  local out, left = {}, size
  while left > 0 do
    local d = img.data[id + #out]
    if not d then return nil end
    out[#out + 1] = d:sub(1, math.min(left, FLASH_DATA))
    left = left - #out[#out]
  end
  return table.concat(out)
end

--- Puts a block back (the same length); the sector bytes beyond a short last chunk stay.
---@param img table flash image
---@param name string "sb2", "sb1" or "pc"
---@param bytes string the block, as long as `flash_block` returns
---@return table img
function M.flash_set_block(img, name, bytes)
  local id, size = table.unpack(blocks()[name])
  assert(#bytes == size, name .. ": " .. #bytes .. " bytes, not " .. size)
  local n = 0
  while n * FLASH_DATA < size do
    local part = bytes:sub(n * FLASH_DATA + 1, (n + 1) * FLASH_DATA)
    img.data[id + n] = part .. img.data[id + n]:sub(#part + 1)
    n = n + 1
  end
  return img
end

--- The file with every sector of the slot rewritten from `img.data` (checksum recomputed; signature, counter and the rotation kept).
---@param img table flash image
---@return string file
function M.flash_file(img)
  local per, parts, at0 = K.SAVE_SECTORS, {}, img.slot * K.SAVE_SECTORS * FLASH_SECTOR
  for id, i in pairs(img.order) do
    local d = img.data[id]
    parts[i] = d .. string.pack("<I2I2I4I4", id, M.flash_sum(d), K.SAVE_SIGNATURE, img.counter)
  end
  return img.file:sub(1, at0) .. table.concat(parts, "", 0, per - 1) .. img.file:sub(at0 + per * FLASH_SECTOR + 1)
end

--- The party: the Pokémon in SaveBlock1 (K.SB1_PARTY_COUNT, K.SB1_PARTY, K.POKEMON_SIZE bytes each).
---@param img table flash image
---@return string[] mons
function M.flash_party(img)
  local sb1, size = M.flash_block(img, "sb1"), K.POKEMON_SIZE
  local n, mons = string.unpack("<I4", sb1, K.SB1_PARTY_COUNT + 1), {}
  for i = 0, n - 1 do mons[#mons + 1] = sb1:sub(K.SB1_PARTY + i * size + 1, K.SB1_PARTY + (i + 1) * size) end
  return mons
end

--- Replaces party slot i of the image's SaveBlock1.
---@param img table flash image (see flash_read)
---@param i integer 0-based party slot
---@param mon string the party Pokemon struct
---@return table img
function M.flash_set_party_mon(img, i, mon)
  local sb1, size = M.flash_block(img, "sb1"), K.POKEMON_SIZE
  assert(#mon == size and i >= 0 and i < 6)
  local at = K.SB1_PARTY + i * size
  return M.flash_set_block(img, "sb1", sb1:sub(1, at) .. mon .. sb1:sub(at + size + 1))
end

-- A boxed Pokémon (the box struct, mon.BOX_BYTES bytes) of box b (0-based), slot s (0-based) in PokemonStorage
local function box_at(b, s)
  assert(b >= 0 and b < K.PC_BOXES and s >= 0 and s < K.PC_BOX_MONS)
  return K.PC_BOX_AT + (b * K.PC_BOX_MONS + s) * require("lib.mon").BOX_BYTES
end

--- The boxed Pokemon of box b, slot s.
---@param img table flash image
---@param b integer 0-based box
---@param s integer 0-based slot
---@return string
function M.flash_box_mon(img, b, s)
  local at = box_at(b, s)
  return M.flash_block(img, "pc"):sub(at + 1, at + require("lib.mon").BOX_BYTES)
end

--- Replaces the boxed Pokemon of box b, slot s.
---@param img table flash image
---@param b integer 0-based box
---@param s integer 0-based slot
---@param mon string box Pokemon struct
---@return table img
function M.flash_set_box_mon(img, b, s, mon)
  local pc, at, size = M.flash_block(img, "pc"), box_at(b, s), require("lib.mon").BOX_BYTES
  assert(#mon == size)
  return M.flash_set_block(img, "pc", pc:sub(1, at) .. mon .. pc:sub(at + size + 1))
end

--- The solo home (K.SB1_UNUSED, K.SB1_UNUSED_BYTES) of a game that keeps it in SaveBlock1.
---@param img table flash image
---@return string
function M.flash_home(img) return M.flash_block(img, "sb1"):sub(K.SB1_UNUSED + 1, K.SB1_UNUSED + K.SB1_UNUSED_BYTES) end

--- Replaces the solo home of the image.
---@param img table flash image
---@param bytes string K.SB1_UNUSED_BYTES bytes
---@return table img
function M.flash_set_home(img, bytes)
  local sb1 = M.flash_block(img, "sb1")
  assert(#bytes == K.SB1_UNUSED_BYTES)
  return M.flash_set_block(img, "sb1", sb1:sub(1, K.SB1_UNUSED) .. bytes .. sb1:sub(K.SB1_UNUSED + #bytes + 1))
end

return M
