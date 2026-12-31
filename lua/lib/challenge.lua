-- SPDX-License-Identifier: GPL-3.0-or-later

-- Settings, the challenge rules: plain reads and writes of this
-- game's own party, boxes, Pokédex and flags, from Coop:_challenge_tick every 8 frames (also in battle) with the rules in
-- force. The one thing the stub does is refuse Poké Balls while no_catch is set (MB XFLAGS bit 2, XF_NO_CATCH). With every
-- rule at its default nothing is read or written.
--   permadeath: an own Pokémon seen with 0 HP (in a battle or in the field) is marked fallen (BoxPokemon's unused u16 at +30)
--      and, once the player is free, moved to the last free box slot (the box of the fallen, searched from box 14 down). A
--      marked Pokémon taken back to the party goes back to the box. The party is never left without a Pokémon.
--   one encounter per area: at the start of a wild battle, once the player has a Poké Ball, the area (the map's region map
--      section) is used; a later wild Pokémon there cannot be caught. One flag per area, in flags no script uses (never synced).
--   a species this player owns, one of another type than the player's or one the partner owns does
--      not count and cannot be caught; a shiny always counts and can be caught.
--   Soul Link: the areas where this player's fallen were met go to the partner ("cl"); a party Pokémon of the partner's met
--      in one of them falls too. Soul Link includes permadeath. The two starters are a pair of their own ("cl" s): a failed or
--      fallen encounter in the area they were received in leaves them alone, and theirs leaves that area's encounters alone.
--   Nurse heals, "none": the nurse's heal is undone (the party as it was when the game counted the visit is written back). "limit": the
--      same once the save's GAME_STAT_USED_POKECENTER is over centers_max (IronMON Survival's heal counter).
--
--   gifts_count: a Pokémon that joins the party outside a battle (a gift) spends the area it was met in. Statics and flees
--      always spend it already: the area is marked at the start of the wild battle.
--   unique_type: a wild Pokémon whose primary type a party Pokémon of this player or of the partner ("cl" t) has cannot be
--      caught (Soul Link's optional "no two pairs share a primary type").
--   lives: every fallen Pokémon (the box of the fallen, which lives turn on) costs a life; each badge gives lives_badge.
--      The lives are counted from the marks, never stored: a reload or a reconnection cannot give one back.
--   no_held_items: with the player free, what a party Pokemon holds goes back to the bag (the game's own AddBagItem, through
--      the stub's gift command). It leaves the Pokemon only once the bag took it; Mail stays where it is.
local N = require("lib.names")
local pair = require("lib.pair")
local mon = require("lib.mon")
local mailbox = require("lib.mailbox")
local rules = require("lib.rules")
local strings = require("lib.strings")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const

local M = {}
-- pret labels and layouts, reference only
M.STORAGE_PTR = N("gPokemonStoragePtr") -- gPokemonStoragePtr: currentBox u8 (+3 pad), boxes[14][30] of BoxPokemon (80 bytes)
M.BOXES, M.SLOTS, M.BOX_MON = K.PC_BOXES or 14, K.PC_BOX_MONS or 30, mon.BOX_BYTES
-- A packed PC (lib/mon.lua) is not touched: the fallen stay in the party, marked and at 0 HP (_lay)
M.PACKED_PC = mon.packed_pc(K)

-- The PC's storage pointer; 0 (not in EWRAM) when its boxes cannot be read
local function storage(m)
  if M.PACKED_PC then return 0 end
  return m.read32(M.STORAGE_PTR)
end
-- marked fallen: BoxPokemon +30 (pret: the unused u16, value 0xFA11; 1.9.2: its unused bit 15), not in the checksum and copied
-- with the Pokémon (lib/mon.lua marked / mark_at); M.FALLEN is the u16 of an unmarked 0 once marked
M.FALLEN = mon.mark16(0)
M.NAT_DEX = N("sSpeciesToNationalPokedexNum")     -- sSpeciesToNationalPokedexNum: u16 per species - 1 (read by SpeciesToNationalPokedexNum)
-- 1.9.2 has no such table: the national number is a field of gSpeciesInfo's row (INFO_NATDEX in the row of INFO_BYTES bytes)
M.INFO_BYTES, M.INFO_NATDEX = K.INFO_BYTES or 28, K.INFO_NATDEX
-- the species table the type readers take: gSpeciesInfo, or the table a game's data name by address (a rebuilt game: its gBaseStats, rows of 44 bytes)
M.INFO = A.gSpeciesInfo or K.INFO_TABLE
-- A rebuilt game: the table has NAT_DEX_COUNT entries (the identity for its first 1028 species); a species past it is a form that
-- reaches the table through its base species, which the client does not read, so it counts as not in the dex. Absent: no limit
M.NAT_DEX_N = K.NAT_DEX_COUNT
M.SB2_OWNED, M.DEX_BYTES = K.SB2_DEX_OWNED, K.DEX_BYTES or 52 -- Pokedex.owned (SaveBlock2 + 0x28 on pret; SaveBlock1 where DEX_IN_SB1)
M.MAPSEC = 0x14            -- gMapHeader.regionMapSectionId
M.SPECIES = K.SPECIES_EGG or K.SPECIES_COUNT or 412 -- NUM_SPECIES (the same on Emerald and FireRed); 1.9.2's ids run to SPECIES_EGG
M.TYPE_BASE = K.TYPE_BASE or 0     -- the game's number of TYPE_NORMAL (1.9.2 adds TYPE_NONE = 0 before it)
M.STAT_CENTER = 15         -- GAME_STAT_USED_POKECENTER (counted when the nurse takes the party, before the heal)
-- A game whose data leave one of these false (an expansion-based game: no unused SaveBlock1 tail, the Pokédex flags and the national number
-- table elsewhere runs no challenge rule: tick and message do nothing, the area marks read
-- nil. M.OFF names what is missing (lib/coop.lua logs it once).
M.HOME = K.SB1_UNUSED or nil -- (a base from Save:home(): SaveBlock1's unused tail, or SaveBlock2's hall records on 1.9.2)
local missing = {}
for _, k in ipairs({ { "SB1_UNUSED", M.HOME }, { "SB2_DEX_OWNED", M.SB2_OWNED }, { "sSpeciesToNationalPokedexNum", M.NAT_DEX or (M.INFO_NATDEX and A.gSpeciesInfo) } }) do
  if not k[2] then missing[#missing + 1] = k[1] end
end
M.OFF = #missing > 0 and table.concat(missing, ", ") or nil
M.TRAINER = 8              -- BATTLE_TYPE_TRAINER
-- battles nobody can catch in, not the player's encounter: Wally's / the old man's catching lesson (bit 9), FireRed's
-- unidentified ghost (bit 15) and Teachy TV (bit 16). On Emerald bits 15 and 16 only come with BATTLE_TYPE_TRAINER
M.NO_ENCOUNTER = 0x200 | 0x8000 | 0x10000
M.BALLS = 12               -- items 1-12 are the Poké Balls
M.MAIL_FIRST, M.MAIL_LAST = K.ITEM_ORANGE_MAIL or 121, K.ITEM_RETRO_MAIL or 132 -- the same ids on every Gen 3 game
M.HELD_RETRY = 1800        -- frames before a full bag is offered the held item again
M.SCAN_EVERY = 120         -- frames between two looks at the boxes (Soul Link's own fallen areas)
--- area -> flag: MAPSEC 0x00-0x57 (Hoenn) at 0x264-0x2BB, 0xC4-0xD4 (Emerald's own) at 0x493-0x4A3 (lua/data/flags.lua: unused)
---@param sec integer map section id
---@return integer|nil flag id
function M.area_flag(sec)
  if sec <= 0x57 then return 0x264 + sec end
  if sec >= 0xC4 and sec <= 0xD4 then return 0x493 + sec - 0xC4 end
  return nil
end
-- A game with too few spare flags for its map sections (FireRed: Kanto and Sevii sections are 0x58-0xC4, flags named UNUSED are
-- nine) keeps the marks as a bitmap by section in SaveBlock1's unused area instead (data/<game>/tweaks.lua `areas`): saved with the
-- game and never synced, as the flags are. Both give: area_seen(save, sec) -> true / false / nil (a section that cannot be marked).
local has_tw, TW = pcall(require, "data.tweaks")
-- (or the data's own AREAS_OFF: a game with no tweaks.lua yet whose flags 0x264.. are real ones, 1.9.2's)
M.AREAS = has_tw and TW.areas or (K.AREAS_OFF and { off = K.AREAS_OFF }) or nil
M.AREA_BYTES = 32
local function area_addr(save, sec)
  local home = M.HOME and save:home()
  if not (home and sec < M.AREA_BYTES * 8) then return nil end
  return home + M.AREAS.off + sec // 8, 1 << (sec % 8)
end
--- True when an encounter was already used in the map section.
---@param save table save-data reader
---@param sec integer map section id
---@return boolean|nil nil when the section has no mark
function M.area_seen(save, sec)
  if M.AREAS then
    local a, bitv = area_addr(save, sec)
    if not a then return nil end
    return save.mem.read8(a) & bitv ~= 0
  end
  local f = M.area_flag(sec)
  if not f then return nil end
  return save:flag(f) == 1
end
--- Marks the map section's first encounter as used.
---@param save table save-data reader
---@param sec integer map section id
function M.area_mark(save, sec)
  if M.AREAS then
    local a, bitv = area_addr(save, sec)
    if a then save.mem.write8(a, save.mem.read8(a) | bitv) end
    return
  end
  local f = M.area_flag(sec)
  if f then save:write_flag(f, 1) end
end
local function area_unmark(save, sec)
  if M.AREAS then
    local a, bitv = area_addr(save, sec)
    if a then save.mem.write8(a, save.mem.read8(a) & ~bitv) end
    return
  end
  local f = M.area_flag(sec)
  if f then save:write_flag(f, 0) end
end
-- The "modified" mark (rule-lock): SaveBlock1.unused + 0x20, u16 magic 0x4D44 then a u8 count of the Challenge rule
-- changes both players accepted after the game started. The magic keeps an old save's leftovers from reading as a mark.
M.MOD_OFF, M.MOD_MAGIC = 0x20, 0x4D44
--- Returns how many rule changes both players accepted after the game started.
---@param save table save-data reader
---@return integer
function M.modified(save)
  local home = M.HOME and save:home()
  if not home then return 0 end
  local a = home + M.MOD_OFF
  return save.mem.read16(a) == M.MOD_MAGIC and save.mem.read8(a + 2) or 0
end
--- Counts one more accepted rule change in the save.
---@param save table save-data reader
---@return boolean true when the mark could be written
function M.mark_modified(save)
  local home = M.HOME and save:home()
  if not home then return false end
  local a = home + M.MOD_OFF
  local n = M.modified(save)
  save.mem.write16(a, M.MOD_MAGIC)
  save.mem.write8(a + 2, math.min(n + 1, 255))
  return true
end
-- The first encounter per pair (Soul Link): the areas where THIS player's encounter ended without a catch (fled, fainted,
-- the ball failed, or a whiteout) are kept in the save, a bitmap by map section at SaveBlock1.unused + 0x80 (32 bytes, nothing
-- else uses it), and go to the partner with the fallen areas: the partner's Pokémon met there is not usable either.
M.FAILED_OFF = 0x80
local function failed_at(save, sec)
  local home = M.HOME and save:home()
  if not (home and sec < M.AREA_BYTES * 8) then return nil end
  return home + M.FAILED_OFF + sec // 8, 1 << (sec % 8)
end
--- True when this player's encounter in the map section ended without a catch.
---@param save table save-data reader
---@param sec integer map section id
---@return boolean
function M.area_failed(save, sec)
  local a, bitv = failed_at(save, sec)
  return a ~= nil and save.mem.read8(a) & bitv ~= 0
end
--- Marks the map section's encounter as ended without a catch.
---@param save table save-data reader
---@param sec integer map section id
---@return boolean true when the mark could be written
function M.mark_failed(save, sec)
  local a, bitv = failed_at(save, sec)
  if a then save.mem.write8(a, save.mem.read8(a) | bitv) end
  return a ~= nil
end
-- One Pokémon Center per town: the map sections where the nurse healed, a bitmap at SaveBlock1.unused + 0xA0
-- (32 bytes, nothing else uses it). A Center's inside belongs to its town's map section, so no per-ROM nurse table is needed.
M.CENTER_OFF = 0xA0
--- True when the nurse already healed in the map section's Pokemon Center.
---@param save table save-data reader
---@param sec integer map section id
---@return boolean|nil nil when the save has no home
function M.center_used(save, sec)
  local home = M.HOME and save:home()
  if not (home and sec < M.AREA_BYTES * 8) then return nil end
  return save.mem.read8(home + M.CENTER_OFF + sec // 8) & (1 << (sec % 8)) ~= 0
end
--- Marks the map section's Pokemon Center as used.
---@param save table save-data reader
---@param sec integer map section id
function M.center_mark(save, sec)
  local home = M.HOME and save:home()
  if not (home and sec < M.AREA_BYTES * 8) then return end
  local a = home + M.CENTER_OFF + sec // 8
  save.mem.write8(a, save.mem.read8(a) | (1 << (sec % 8)))
end
M.STARTER_OFF, M.STARTER_MAGIC, M.STARTER_LEVEL = 0x60, 0x4C53, 5
M.STARTER_FELL, M.STARTER_SETTLED, M.STARTER_KNOWN = 1, 2, 4
local has_ex, EX = pcall(require, "data.expected")
-- map section of the starter by game family: MAPSEC_ROUTE_101, MAPSEC_PALLET_TOWN
M.STARTER_SECS = { BPE = 0x10, BPR = 0x58, BPG = 0x58 }
M.STARTER_SEC = has_ex and M.STARTER_SECS[(EX.gameCode or ""):sub(1, 3)] or nil
local function starter_flags(save)
  local home = M.HOME and save:home()
  if not home then return nil end
  local a = home + M.STARTER_OFF
  return save.mem.read16(a) == M.STARTER_MAGIC and save.mem.read8(a + 2) or 0, a
end
local function starter_flag(save, v)
  local flags, a = starter_flags(save)
  if not flags or flags & v ~= 0 then return end
  if save.mem.read16(a) ~= M.STARTER_MAGIC then
    for k = 0, 8, 4 do save.mem.write32(a + k, 0) end -- an old save's leftovers
    save.mem.write16(a, M.STARTER_MAGIC)
  end
  save.mem.write8(a + 2, flags | v)
end
local MON = pair.MON_BYTES

local function ewram(p) return p >= 0x02000000 and p < 0x02040000 end
local function bit(s, i) return s and #s > i // 8 and (s:byte(i // 8 + 1) >> (i % 8)) & 1 == 1 end
local function set_bit(t, i) t[i // 8 + 1] = t[i // 8 + 1] | (1 << (i % 8)) end
local met = mon.met_area

local C = {}
C.__index = C

--- Creates the Challenge rules tracker of a loaded game.
---@param mem table memory accessor
---@param save table save-data reader
---@return table
function M.new(mem, save)
  return setmetatable({ mem = mem, save = save, own = {}, fell = {}, no_catch = false, battle = false, areas = nil,
    peer_f = nil, peer_c = nil, peer_t = nil, peer_s = false, starter_fell = nil, peers = {}, seen_lives = {}, sent = nil, center = nil, center_stat = nil, scan_at = 0, known = nil,
    lives = nil, lives_max = nil, zero_said = false }, C)
end

-- The party: { a, pid, egg, has, hp, mark } per slot, or nil
function C:_party()
  local m = self.mem
  local n = m.read8(A.gPlayerPartyCount)
  if n > 6 then return nil end
  local out = {}
  for i = 0, n - 1 do
    local a = A.gPlayerParty + i * MON
    out[#out + 1] = { a = a, id = mon.ident_at(m, a), pid = m.read32(a), egg = mon.egg_at(m, a), has = mon.has_at(m, a), hp = m.read16(a + mon.HP), marked = mon.marked_at(m, a) }
  end
  return out
end

--- Reads the Pokedex owned bitmap of the save.
---@return string|nil
function C:owned_bits()
  local sb2 = self.save:dex_block()
  return sb2 and self.mem.readRange(sb2 + M.SB2_OWNED, M.DEX_BYTES) or nil
end

function C:_dex_bit(bits, species)
  if species < 1 or species >= M.SPECIES or (M.NAT_DEX_N and species > M.NAT_DEX_N) then return false end
  local n = M.NAT_DEX and self.mem.read16(M.NAT_DEX + (species - 1) * 2)
    or self.mem.read16(A.gSpeciesInfo + species * M.INFO_BYTES + M.INFO_NATDEX)
  return n > 0 and bit(bits, n - 1)
end

-- The first free box slot from the last box down, or nil
function C:_free_slot()
  local m = self.mem
  local base = storage(m)
  if not ewram(base) then return nil end
  for b = M.BOXES - 1, 0, -1 do
    for s = 0, M.SLOTS - 1 do
      local a = base + 4 + (b * M.SLOTS + s) * M.BOX_MON
      if not mon.has_at(m, a) then return a end
    end
  end
  return nil
end

local function copy(m, dst, src, n) for k = 0, n - 4, 4 do m.write32(dst + k, m.read32(src + k)) end end

-- Moves party slot i (0-based) to the box slot at dst, marked fallen, and closes the gap in the party
function C:_to_box(i, dst)
  local m = self.mem
  local a = A.gPlayerParty + i * MON
  mon.mark_at(m, a)
  copy(m, dst, a, M.BOX_MON)
  local n = m.read8(A.gPlayerPartyCount)
  for k = i, n - 2 do copy(m, A.gPlayerParty + k * MON, A.gPlayerParty + (k + 1) * MON, MON) end
  for k = 0, MON - 4, 4 do m.write32(A.gPlayerParty + (n - 1) * MON + k, 0) end
  m.write8(A.gPlayerPartyCount, n - 1)
end

function C:_said_kept()
  if self.kept_said then return nil end
  self.kept_said = true
  return strings.get("note.kept_party")
end

-- Is this Pokémon (party or box bytes) a starter, this player's or a traded one?
function C:_is_starter(raw)
  if met(raw) ~= M.STARTER_SEC or mon.origins(raw) & 0x7F ~= M.STARTER_LEVEL then return false end
  local flags, at = starter_flags(self.save)
  if (flags or 0) & M.STARTER_KNOWN == 0 then return true end
  local pid, otid = string.unpack("<I4I4", raw)
  return pid == self.mem.read32(at + 4) or otid ~= self.mem.read32(at + 8)
end

-- The starter alone in the party, before the first Poké Ball: note which one it is. Not on a packed PC's game (Radical Red):
-- its items change a Pokémon's personality.
function C:_note_starter()
  local m = self.mem
  if M.PACKED_PC or m.read8(A.gPlayerPartyCount) ~= 1 then return end
  local flags = starter_flags(self.save)
  if not flags or flags & M.STARTER_KNOWN ~= 0 then return end
  local raw = m.readRange(A.gPlayerParty, MON)
  if not mon.has(raw) or not self:_is_starter(raw) or self:_has_ball() then return end
  starter_flag(self.save, M.STARTER_KNOWN)
  local _, at = starter_flags(self.save)
  m.write32(at + 4, m.read32(A.gPlayerParty)); m.write32(at + 8, m.read32(A.gPlayerParty + 4))
end

-- Once per save. In the first versions a failed or fallen encounter in the starter's area took both starters: they are still marked in
-- those saves. When that area did fail for the pair, the mark is taken off (in the box too: the player takes it out). It waits until
-- the partner told its areas. Not on a packed PC's game: there a starter that really fell had failed its area as well.
-- Returns a notice or nil.
function C:_settle_starter()
  local flags = starter_flags(self.save)
  if not (flags and M.STARTER_SEC) or flags & M.STARTER_SETTLED ~= 0 then return nil end
  if not (self.peer_f or M.area_failed(self.save, M.STARTER_SEC)) then return nil end
  local m, back = self.mem, false
  local base = storage(m)
  if not M.PACKED_PC and not ewram(base) then return nil end
  if not M.PACKED_PC and (bit(self.peer_f, M.STARTER_SEC) or bit(self:_fallen_areas(), M.STARTER_SEC)) then
    local function look(a, size)
      if mon.has_at(m, a) and mon.marked_at(m, a) and self:_is_starter(m.readRange(a, size)) then
        mon.unmark_at(m, a)
        back = true
      end
    end
    for i = 0, M.BOXES * M.SLOTS - 1 do look(base + 4 + i * M.BOX_MON, M.BOX_MON) end
    for i = 0, math.min(m.read8(A.gPlayerPartyCount), 6) - 1 do look(A.gPlayerParty + i * MON, MON) end
  end
  starter_flag(self.save, M.STARTER_SETTLED)
  self.scan_at = 0
  -- told once while this app runs: a joint checkpoint loaded on joining takes the save back, and it is settled again
  if not back or self.starter_told then return nil end
  self.starter_told = true
  return strings.get("note.starter_back")
end

-- A game whose boxes the mod does not write (PACKED_PC): the fallen stay where they are, marked, and at 0 HP whatever healed them.
-- The player may put them in the PC by hand; its records may not keep the mark (not measured), so this session also
-- knows them by identity (self.laid; mon.ident), and Soul Link's area is kept in the save.
function C:_lay(list, go, kept, soul, linked)
  local m, new = self.mem, 0
  if not self.laid then -- the first look at this game: the ones marked before are old news
    self.laid = {}
    for _, p in ipairs(list) do if p.marked and p.has and not p.egg then self.laid[p.id] = true end end
  end
  local function lay(i)
    local p = list[i + 1]
    if not self.laid[p.id] then
      self.laid[p.id] = true
      if i ~= kept then new = new + 1 end
      local raw = soul and m.readRange(p.a, MON)
      if raw and self:_is_starter(raw) then starter_flag(self.save, M.STARTER_FELL)
      elseif raw then M.mark_failed(self.save, met(raw)) end
    end
  end
  if kept then lay(kept) end
  for _, i in ipairs(go) do
    lay(i)
    local a = list[i + 1].a
    if not list[i + 1].marked then mon.mark_at(m, a) end
    if m.read16(a + mon.HP) ~= 0 then m.write16(a + mon.HP, 0) end
  end
  self.own = {}
  for _, p in ipairs(list) do if not p.egg then self.own[p.id] = true end end
  local said = kept and self:_said_kept() or nil
  if new == 0 then return said end
  return strings.get(linked and "note.soul_laid" or "note.laid")
end

-- with the player free: the fallen (and Soul Link's linked) to the box. Returns a notice or nil.
function C:_bury(soul)
  local m, list = self.mem, self:_party()
  if not list then return nil end
  local go, alive, linked = {}, 0, false
  for i, p in ipairs(list) do
    local is_mon = p.has and not p.egg
    local dead = is_mon and (p.hp == 0 or self.fell[p.id] or p.marked
      or M.PACKED_PC and (self.laid and self.laid[p.id] or self.cage_lost and self.cage_lost(p.pid)))
    if is_mon and not dead and soul and self.peer_f then
      local raw = m.readRange(p.a, MON)
      if self:_is_starter(raw) then dead = self.peer_s else dead = bit(self.peer_f, met(raw)) end
      linked = linked or dead
    end
    if dead then go[#go + 1] = i - 1 elseif is_mon then alive = alive + 1 end
  end
  self.fell = {}
  local kept = nil
  if #go > 0 and alive == 0 then -- every Pokémon fell: the game needs one, the first stays (marked: it goes once another joins)
    kept = table.remove(go, 1)
    mon.mark_at(m, A.gPlayerParty + kept * MON)
  end
  if M.PACKED_PC then return self:_lay(list, go, kept, soul, linked) end
  local boxed = 0
  for j = #go, 1, -1 do -- from the end: the slots before do not move
    local dst = self:_free_slot()
    if not dst then -- every box is full: they stay in the party, marked (a healed one is still fallen), and go once there is room
      for k = 1, j do mon.mark_at(m, A.gPlayerParty + go[k] * MON) end
      break
    end
    self:_to_box(go[j], dst)
    boxed = boxed + 1
  end
  self.own = {}
  for _, p in ipairs(self:_party() or {}) do if not p.egg then self.own[p.id] = true end end
  if boxed == 0 then return kept and self:_said_kept() or nil end
  if kept then self:_said_kept() end
  if linked then return strings.get("note.soul_boxed") end
  return boxed == 1 and strings.get("note.boxed_one") or string.format(strings.get("note.boxed_many"), boxed)
end

-- the areas where this player's fallen were met (party and boxes) and, from the areas whose encounter failed: 32 bytes.
-- A fallen starter is told apart from its area (self.starter_fell), once the save is settled (_settle_starter).
function C:_fallen_areas()
  local m = self.mem
  local base = storage(m)
  if not ewram(base) and not M.PACKED_PC then return nil end
  local t = {}
  for i = 1, 32 do t[i] = 0 end
  local home = M.HOME and self.save:home()
  if home then
    for i = 0, 31 do t[i + 1] = m.read8(home + M.FAILED_OFF + i) end
  end
  local flags = starter_flags(self.save) or M.STARTER_SETTLED
  local fell = flags & M.STARTER_FELL ~= 0
  local function look(a, size)
    if not (mon.marked_at(m, a) and mon.has_at(m, a)) then return end
    local raw = m.readRange(a, size)
    if self:_is_starter(raw) then fell = true else set_bit(t, met(raw)) end
  end
  if not M.PACKED_PC then for i = 0, M.BOXES * M.SLOTS - 1 do look(base + 4 + i * M.BOX_MON, M.BOX_MON) end end
  for i = 0, math.min(m.read8(A.gPlayerPartyCount), 6) - 1 do look(A.gPlayerParty + i * MON, MON) end
  self.starter_fell = fell and flags & M.STARTER_SETTLED ~= 0
  return string.char(table.unpack(t))
end

function C:_has_ball()
  local b = self.save:bag_raw() or ""
  local from, to, last = 1, #b - 3, M.BALLS
  if K.BAG_PTR then -- CFRU (Radical Red) has ball items past id 12: anything in its balls pocket is one
    from = 4 * (K.BAG_ITEMS_N + K.BAG_KEY_N) + 1
    to, last = math.min(to, from + 4 * (K.BAG_BALLS_N - 1)), 0xFFFF
  end
  for i = from, to, 4 do
    local id, q = string.unpack("<I2I2", b, i)
    if id >= 1 and id <= last and q > 0 then return true end
  end
  return false
end

-- BattleMainCB2 can already run while CreateMon is still writing gEnemyParty (BPGS): the substructures are not encrypted yet,
-- the checksum does not match and the species reads as garbage. True while a wild battle should wait for the next tick
-- (at most 40 ticks, then it is read as it is).
function C:_enemy_pending()
  local m = self.mem
  if m.read32(A.gBattleTypeFlags) & M.TRAINER ~= 0 then return false end
  self.wait = (self.wait or 0) + 1
  if self.wait > 40 then return false end
  return not mon.valid(m.readRange(A.gEnemyParty, MON))
end

-- at the start of a wild battle: sets no_catch; returns a notice or nil
function C:_encounter(r, p1)
  local m = self.mem
  if m.read32(A.gBattleTypeFlags) & (M.TRAINER | M.NO_ENCOUNTER) ~= 0 then return nil end
  local raw = m.readRange(A.gEnemyParty, MON)
  local species, shiny = mon.species(raw), mon.shiny(raw)
  if r.shiny_clause and shiny then return nil end
  local why
  local mono = p1 and r.mono_p1 or r.mono_p2
  if mono ~= "any" then
    local info = M.INFO + species * M.INFO_BYTES
    if rules.TYPES[m.read8(info + 6) - M.TYPE_BASE] ~= mono and rules.TYPES[m.read8(info + 7) - M.TYPE_BASE] ~= mono then
      why = "type"
    end
  end
  if not why and r.unique_type then
    local t = m.read8(M.INFO + species * M.INFO_BYTES + 6)
    if ((self:party_types() | (self.peer_t or 0)) >> t) & 1 == 1 then why = "unique" end
  end
  if not why and r.dupes_clause and self:_dex_bit(self:owned_bits(), species) then why = "dupes" end
  if not why and r.species_clause and self.peer_c and self:_dex_bit(self.peer_c, species) then why = "species" end
  if not why and r.first_encounter and self:_has_ball() then
    local sec = m.read8(A.gMapHeader + M.MAPSEC)
    local seen = M.area_seen(self.save, sec)
    if seen then why = "area"
    elseif seen == false then
      M.area_mark(self.save, sec)
      self.marked = sec -- by this battle: undone if it turns out void
      if r.soul_link then self.enc = { sec = sec, pid = string.unpack("<I4", raw) } end -- the pair's encounter of this area: caught or failed at the battle's end
    end
  end
  if not why then return nil end
  -- a pair wild battle has a second wild Pokémon (slot 3) and one Ball switch for both: a shiny there must stay catchable
  if r.shiny_clause then
    local other = m.readRange(A.gEnemyParty + 3 * MON, MON)
    if mon.has(other) and mon.valid(other) and mon.shiny(other) then return nil end
  end
  self.no_catch = true
  return strings.get("note.nc_" .. why)
end

-- Is a Pokémon with this personality in the party or the boxes?
function C:_owns_pid(pid)
  local m = self.mem
  for _, p in ipairs(self:_party() or {}) do if p.has and p.pid == pid then return true end end
  local base = storage(m)
  if ewram(base) then
    for i = 0, M.BOXES * M.SLOTS - 1 do
      local a = base + 4 + i * M.BOX_MON
      if mon.has_at(m, a) and m.read32(a) == pid then return true end
    end
  end
  return false
end

-- A Soul Link wild battle that spent its area is over: without a catch the area is failed for the pair (kept in the save)
function C:_enc_done()
  local e = self.enc
  self.enc = nil
  -- a packed PC cannot be searched for a catch sent to it: the battle's own outcome says it
  if M.PACKED_PC and A.gBattleOutcome and self.mem.read8(A.gBattleOutcome) == 7 then return false end -- B_OUTCOME_CAUGHT
  if not self:_owns_pid(e.pid) and M.mark_failed(self.save, e.sec) then
    self.scan_at = 0 -- the partner hears of it at the next look
    return true
  end
  return false
end

--- A pair wild battle ended in a capture, by either player. Nobody's area is failed by it. Only one of the two wild
--- Pokémon can be caught, so it is the thrower's encounter of the area: the other player's is still to come (each player
--- has a first encounter of their own, and with Soul Link the caught one gets its partner or falls with that one)
---@param mine boolean this player threw the Ball that caught
function C:caught(mine)
  if not mine and self.marked then area_unmark(self.save, self.marked) end
  self.marked, self.enc = nil, nil
end

--- A game was loaded (or started): what this tracker held in memory belongs to the game before it, the partners' too
--- (both games load together: each tells the other again, Coop:_on_hi)
function C:reset()
  self.own, self.fell, self.battle, self.no_catch, self.marked, self.enc = {}, {}, false, false, nil, nil
  self.starter_fell = nil
  self.areas, self.sent, self.known, self.center, self.center_stat, self.scan_at = nil, nil, nil, nil, nil, 0
  self.laid = nil -- the fallen known by identity (_lay)
  self.lives, self.lives_max, self.lives_at, self.zero_said, self.wait = nil, nil, nil, false, nil
  self.held_wait = {}
  self.cage_last, self.cage_from, self.cage_sent, self.cage_quiet = nil, nil, nil, nil -- the cage match (lib/coop/cage.lua)
  self:forget()
end

--- The partner's "hi" named life `l` of its game (seat nil: a pair's only partner). A new one: it has not had this
--- game's state yet, and what it told of an earlier game no longer holds
---@param seat? integer
---@param l string
function C:peer_life(seat, l)
  if self.seen_lives[seat or 0] == l then return end
  self.seen_lives[seat or 0] = l
  self.sent, self.cage_sent, self.cage_peer = nil, nil, nil
  for s, p in pairs(self.peers) do
    if (seat == nil or s == seat) and p.l and p.l ~= l then self.peers[s] = nil end
  end
  self:_combine()
end

--- The battle that just spent an area was cut by the connection (a pair wild battle): it spends and fails nothing
function C:void()
  if self.marked then area_unmark(self.save, self.marked) end
  self.marked, self.enc = nil, nil
end

--- the primary types of the party as a bit mask (bit = the game's type number)
---@return integer
function C:party_types()
  local mask = 0
  for _, p in ipairs(self:_party() or {}) do
    if p.has and not p.egg then
      local sp = mon.species(self.mem.readRange(p.a, MON))
      if sp >= 1 and sp < M.SPECIES then mask = mask | (1 << self.mem.read8(M.INFO + sp * M.INFO_BYTES + 6)) end
    end
  end
  return mask
end

-- gifts_count with the player free: a Pokémon new to the party spends the area it was met in (one already caught there
-- spent it at its battle's start; the first look only learns the party)
function C:_gifts()
  local list = self:_party()
  if not list then return end
  local first = self.known == nil or not self:_has_ball() -- the starter and the gifts before the first Poké Ball never count
  self.known = self.known or {}
  for _, p in ipairs(list) do
    if p.has and not p.egg and not self.known[p.pid] then
      self.known[p.pid] = true
      if not first then
        local sec = met(self.mem.readRange(p.a, MON))
        if M.area_seen(self.save, sec) == false then M.area_mark(self.save, sec) end
      end
    end
  end
end

--- the fallen of this game (marked in the boxes and the party, or at 0 HP in the party)
---@return integer
function C:fallen_count()
  -- in a pair battle the party also holds the partner's: their fainted ones are not this game's (by self.own)
  local m = self.mem
  local base = storage(m)
  local n = 0
  if ewram(base) then
    for i = 0, M.BOXES * M.SLOTS - 1 do
      local a = base + 4 + i * M.BOX_MON
      if mon.marked_at(m, a) and mon.has_at(m, a) then n = n + 1 end
    end
  end
  local here = {}
  for _, p in ipairs(self:_party() or {}) do
    here[p.id] = true
    if p.has and not p.egg and (p.marked or p.hp == 0 and (not self.battle or self.own[p.id] and not self.friendly)) then n = n + 1 end
  end
  for id in pairs(M.PACKED_PC and self.laid or {}) do if not here[id] then n = n + 1 end end -- put away by hand
  return n
end

-- lives and lives_max from the rules, the badges and the fallen; a notice the first time they reach 0
function C:_lives(r)
  local badges = 0
  for i = 0, 7 do badges = badges + (self.save:flag(K.BADGE1_FLAG + i) or 0) end
  self.lives_max = r.lives + badges * r.lives_badge
  self.lives = math.max(0, self.lives_max - self:fallen_count())
  if self.lives > 0 then self.zero_said = false return nil end
  if self.zero_said then return nil end
  self.zero_said = true
  return strings.get("rules.lives_out")
end

-- Nurse heals "none" (or "limit" over the count): the visit counted -> the party as it is; the nurse's script over -> written back
function C:_centers(none, city)
  local st = self.save:stat(M.STAT_CENTER)
  if not st then return nil end
  local m = self.mem
  if city and self.center_stat and st > self.center_stat then -- "city": the first visit to a town heals, the next ones do not
    local sec = m.read8(A.gMapHeader + M.MAPSEC)
    none = M.center_used(self.save, sec) == true
    if not none then M.center_mark(self.save, sec) end
  end
  if none and self.center_stat and st > self.center_stat then
    local n = m.read8(A.gPlayerPartyCount)
    if n <= 6 then self.center = { n = n, raw = m.readRange(A.gPlayerParty, n * MON) } end
  end
  self.center_stat = st
  local c = self.center
  if c and self.save:overworld() and m.read8(A.sGlobalScriptContextStatus) == 2 then
    self.center = nil
    if m.read8(A.gPlayerPartyCount) ~= c.n then return nil end
    for i = 0, c.n - 1 do
      if m.read32(A.gPlayerParty + i * MON) ~= string.unpack("<I4", c.raw, i * MON + 1) then return nil end
    end
    for k = 0, #c.raw - 4, 4 do m.write32(A.gPlayerParty + k, (string.unpack("<I4", c.raw, k + 1))) end
    return strings.get("note.centers_off")
  end
  return nil
end

-- The party slot's address of the Pokemon `id` while it still holds `item`
function C:_holder(id, item)
  for _, p in ipairs(self:_party() or {}) do
    if p.id == id and p.has and not p.egg and mon.item(self.mem.readRange(p.a, MON)) == item then return p.a end
  end
  return nil
end

-- no_held_items: one held item at a time is put in the bag (self.orders: lib/extras.lua's queue, set by the client). The order
-- leaves that queue while the game runs it (q.unholding): asked twice, the bag would take the item twice.
function C:_unhold(frame)
  local q = self.orders
  if not q or q.unholding or q:_queued("unheld") then return end
  self.held_wait = self.held_wait or {} -- item -> the frame a full pocket is offered it again
  for _, p in ipairs(self:_party() or {}) do
    local item = p.has and not p.egg and mon.item(self.mem.readRange(p.a, MON)) or 0
    if item ~= 0 and (item < M.MAIL_FIRST or item > M.MAIL_LAST) and frame >= (self.held_wait[item] or 0) then
      if not self.save:bag_room(item) then -- never asked: the item would be lost
        self.held_wait[item] = frame + M.HELD_RETRY
        return strings.get("note.bag_full")
      end
      q.unholding = true
      q:_queue({ cmd = mailbox.CMD.GIFT, arg = mailbox.GIFT.ADD, x = item, y = 0, obj = 1, gfx = 0, what = "unheld", item = item,
        done = function(result) return self:_unheld(p.id, item, result, frame) end })
      return
    end
  end
end

-- The bag answered: took the item (it leaves the Pokemon) or is full (it stays, asked again later)
function C:_unheld(id, item, result, frame)
  self.orders.unholding = nil
  if result ~= 0 then
    self.held_wait[item] = frame + M.HELD_RETRY
    return strings.get("note.bag_full")
  end
  local a = self:_holder(id, item)
  if not a then -- it moved meanwhile: the bag's copy is one too many
    self.orders:_queue({ cmd = mailbox.CMD.GIFT, arg = mailbox.GIFT.REMOVE, x = item, y = 0, obj = 1, gfx = 0, what = "unheld_back", item = item })
    return nil
  end
  local m = self.mem
  local raw = m.readRange(a, MON)
  local pid, otid = string.unpack("<I4I4", raw)
  local s = mon.pack(raw, pid, otid, mon.with_item(mon.subs(raw), 0))
  for k = 0, MON - 4, 4 do m.write32(a + k, (string.unpack("<I4", s, k + 1))) end
  return strings.get("note.held_off")
end

--- A Pokémon that faints is dead. The cage match brings it too, once both games play it (self.cage_agreed, set by lib/coop.lua).
---@param r table the rules in force
---@return boolean
function C:_dies(r)
  return r.permadeath or r.soul_link or r.lives > 0 or r.cage_match and self.cage_agreed ~= nil and self.cage_agreed()
end

--- Notes which of the player's own Pokémon lie fainted in the party now. Every tick does it; whoever is about to heal the party between
--- two ticks (the end of a lost pair battle) calls it first, or the last faint would never have been seen.
---@param r table the rules in force
function C:faints(r)
  if M.OFF or self.friendly or not self:_dies(r) then return end -- friendly: a duel between the players, whose faints are not deaths
  for _, p in ipairs(self:_party() or {}) do
    if self.own[p.id] and p.hp == 0 and p.has and not p.egg then self.fell[p.id] = true end
  end
end

--- Every 8 frames. r: the rules in force; free: in the overworld, outside a pair battle; p1: this player is Player 1; frame.
--- Returns a notice for the player or nil. self.no_catch: the stub refuses Poké Balls.
---@param r table the rules in force
---@param free boolean in the overworld, outside a pair battle
---@param p1 boolean this player is Player 1
---@param frame integer
---@return string|nil
function C:tick(r, free, p1, frame)
  if M.OFF then return nil end
  local m, note = self.mem, nil
  local inb = m.read32(A.gMain + 4) == (A.BattleMainCB2 | 1)
  local soul = r.soul_link
  local pd = self:_dies(r)
  if inb and not self.battle and self:_enemy_pending() then -- the enemy is still being made: next tick
  elseif inb and not self.battle then
    self.wait = 0
    self.battle, self.marked = true, nil
    if r.first_encounter or r.dupes_clause or r.species_clause or r.unique_type or r.mono_p1 ~= "any" or r.mono_p2 ~= "any" then
      note = self:_encounter(r, p1)
    end
  elseif self.battle and self.save:overworld() then -- the bag and party screens of a battle are not BattleMainCB2: until home
    self.battle, self.no_catch = false, false
  end
  if not self.battle and not self.hold then -- hold: the cable may still call it void
    self.marked = nil -- a finished battle's area is spent for good: a later void is another battle's
    if self.enc then self:_enc_done() end
  end
  -- in and out of battle: a last Pokémon that faints of poison is healed by the whiteout before the player is free again
  self:faints(r)
  if pd and not inb and free and m.read8(A.sGlobalScriptContextStatus) == 2 then
    if soul then
      self:_note_starter()
      note = self:_settle_starter() or note
    end
    note = self:_bury(soul) or note
    if soul and frame >= self.scan_at then
      self.scan_at = frame + M.SCAN_EVERY
      self.areas = self:_fallen_areas() or self.areas
    end
  end
  if pd and not inb and next(self.fell) then -- 5 (5b): a battle cancelled by a disconnection puts the party from
    -- before it back (lib/pair.lua); the fallen keep their mark until the player is free to bury them (and the lives count it)
    for _, p in ipairs(self:_party() or {}) do
      if self.fell[p.id] and p.has and not p.egg and not p.marked then mon.mark_at(m, p.a) end
    end
  end
  if r.no_held_items and free and not inb and not self.recap and m.read8(A.sGlobalScriptContextStatus) == 2 then
    note = self:_unhold(frame) or note
  end
  if r.gifts_count and r.first_encounter and free and not inb then self:_gifts() elseif not r.gifts_count then self.known = nil end
  if r.lives > 0 and frame >= (self.lives_at or 0) then -- every SCAN_EVERY frames (the boxes are read), also in a battle
    self.lives_at = frame + M.SCAN_EVERY
    note = self:_lives(r) or note
  elseif r.lives == 0 then self.lives, self.lives_max = nil, nil end
  if r.centers ~= "unlimited" or self.center then
    local undo = r.centers == "none" or (r.centers == "limit" and (self.save:stat(M.STAT_CENTER) or 0) > r.centers_max)
    note = self:_centers(undo, r.centers == "city") or note
  else self.center_stat = nil end
  return note
end

--- The Pokémon that lost a cage match is dead: the next look buries it as any other that fell (_bury); one put away since is marked
--- where it is. PACKED_PC: its record is not written; the save's own record (self.cage_lost) lays it down when it comes out.
---@param id string its identity (mon.ident)
function C:kill(id)
  self.fell[id] = true
  for _, p in ipairs(self:_party() or {}) do if p.id == id then return end end
  self.fell[id] = nil
  if M.PACKED_PC then return end
  local m, base = self.mem, storage(self.mem)
  if not ewram(base) then return end
  for i = 0, M.BOXES * M.SLOTS - 1 do
    local a = base + 4 + i * M.BOX_MON
    if mon.has_at(m, a) and mon.ident_at(m, a) == id then return mon.mark_at(m, a) end
  end
end

--- the message for the partner when what it needs changed (nil otherwise)
---@param r table the rules in force
---@return table|nil
---@param life? string this game's life (the partner drops it once that life is over)
function C:message(r, life)
  if M.OFF then return nil end
  if not (r.soul_link or r.species_clause or r.unique_type) then return nil end
  local f = r.soul_link and self.areas or nil
  local c = r.species_clause and self:owned_bits() or nil
  local ty = r.unique_type and self:party_types() or nil
  local s = r.soul_link and self.starter_fell and 1 or nil
  local key = (f or "") .. "|" .. (c or "") .. "|" .. tostring(ty) .. "|" .. tostring(s)
  if key == self.sent then return nil end
  self.sent = key
  return { t = "cl", f = f and pair.hex(f) or nil, c = c and pair.hex(c) or nil, ty = ty, s = s, l = life }
end

--- Forgets the last message sent, so the next one is sent again.
function C:hello() self.sent, self.cage_sent = nil, nil end

local function hexok(h, n) return type(h) == "string" and #h == n * 2 and not h:find("[^%x]") end
-- Bytewise OR of two bit maps of the same length (either may be nil)
local function union(a, b)
  if not (a and b) then return a or b end
  return (a:gsub("()(.)", function(i, x) return string.char(x:byte() | b:byte(i)) end))
end
--- Stores the partner's rule state.
---@param msg table a "cl" message from the partner
function C:on_message(msg)
  local from = math.type(msg.from) == "integer" and msg.from >= 0 and msg.from < 3 and msg.from or 0 -- the sender's seat
  self.peers[from] = {
    l = type(msg.l) == "string" and msg.l or nil,
    f = hexok(msg.f, 32) and pair.unhex(msg.f) or nil,
    c = hexok(msg.c, M.DEX_BYTES) and pair.unhex(msg.c) or nil,
    t = math.type(msg.ty) == "integer" and msg.ty >= 0 and msg.ty < (1 << 24) and msg.ty or nil, -- types 0..23: CFRU adds Fairy 23
    s = msg.s == 1, -- its starter fell
  }
  self:_combine()
end

--- A partner left for good: what they said stops counting (nil: everybody's, another room or the pair's only partner)
---@param seat? integer
function C:forget(seat)
  if seat then self.peers[seat] = nil else self.peers = {} end
  self.cage_peer = nil
  self:_combine()
end

function C:_combine()
  -- a room of three has two partners: what either of them says counts
  local f, c, t
  local s = false
  for _, p in pairs(self.peers) do
    s = s or p.s
    f, c = union(f, p.f), union(c, p.c)
    if p.t then t = (t or 0) | p.t end
  end
  self.peer_f, self.peer_c, self.peer_t, self.peer_s = f, c, t, s
end

return M
