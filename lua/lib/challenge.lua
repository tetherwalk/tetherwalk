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
--      in one of them falls too. Soul Link includes permadeath.
--   Nurse heals, "none": the nurse's heal is undone (the party as it was when the game counted the visit is written back). "limit": the
--      same once the save's GAME_STAT_USED_POKECENTER is over centers_max (IronMON Survival's heal counter).
--
--   gifts_count: a Pokémon that joins the party outside a battle (a gift) spends the area it was met in. Statics and flees
--      always spend it already: the area is marked at the start of the wild battle.
--   unique_type: a wild Pokémon whose primary type a party Pokémon of this player or of the partner ("cl" t) has cannot be
--      caught (Soul Link's optional "no two pairs share a primary type").
--   lives: every fallen Pokémon (the box of the fallen, which lives turn on) costs a life; each badge gives lives_badge.
--      The lives are counted from the marks, never stored: a reload or a reconnection cannot give one back.
local N = require("lib.names")
local pair = require("lib.pair")
local mon = require("lib.mon")
local rules = require("lib.rules")
local strings = require("lib.strings")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const

local M = {}
-- pret labels and layouts, reference only
M.STORAGE_PTR = N("gPokemonStoragePtr") -- gPokemonStoragePtr: currentBox u8 (+3 pad), boxes[14][30] of BoxPokemon (80 bytes)
M.BOXES, M.SLOTS, M.BOX_MON = K.PC_BOXES or 14, K.PC_BOX_MONS or 30, mon.BOX_BYTES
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
M.BALLS = 12               -- items 1-12 are the Poké Balls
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
    peer_f = nil, peer_c = nil, peer_t = nil, sent = nil, center = nil, center_stat = nil, scan_at = 0, known = nil,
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
    out[#out + 1] = { a = a, pid = m.read32(a), egg = mon.egg_at(m, a), has = mon.has_at(m, a), hp = m.read16(a + mon.HP), marked = mon.marked_at(m, a) }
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
  local base = m.read32(M.STORAGE_PTR)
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

-- with the player free: the fallen (and Soul Link's linked) to the box. Returns a notice or nil.
function C:_bury(soul)
  local m, list = self.mem, self:_party()
  if not list then return nil end
  local go, alive, linked = {}, 0, false
  for i, p in ipairs(list) do
    local is_mon = p.has and not p.egg
    local dead = is_mon and (p.hp == 0 or self.fell[p.pid] or p.marked)
    if is_mon and not dead and soul and self.peer_f and bit(self.peer_f, met(m.readRange(p.a, MON))) then dead, linked = true, true end
    if dead then go[#go + 1] = i - 1 elseif is_mon then alive = alive + 1 end
  end
  self.fell = {}
  local kept = nil
  if #go > 0 and alive == 0 then -- every Pokémon fell: the game needs one, the first stays (marked: it goes once another joins)
    kept = table.remove(go, 1)
    mon.mark_at(m, A.gPlayerParty + kept * MON)
  end
  local boxed = 0
  for j = #go, 1, -1 do -- from the end: the slots before do not move
    local dst = self:_free_slot()
    if not dst then break end
    self:_to_box(go[j], dst)
    boxed = boxed + 1
  end
  self.own = {}
  for _, p in ipairs(self:_party() or {}) do if not p.egg then self.own[p.pid] = true end end
  if boxed == 0 then return kept and self:_said_kept() or nil end
  if kept then self:_said_kept() end
  if linked then return strings.get("note.soul_boxed") end
  return boxed == 1 and strings.get("note.boxed_one") or string.format(strings.get("note.boxed_many"), boxed)
end

-- the areas where this player's fallen were met (party and boxes) and, from the areas whose encounter failed: 32 bytes
function C:_fallen_areas()
  local m = self.mem
  local base = m.read32(M.STORAGE_PTR)
  if not ewram(base) then return nil end
  local t = {}
  for i = 1, 32 do t[i] = 0 end
  local home = M.HOME and self.save:home()
  if home then
    for i = 0, 31 do t[i + 1] = m.read8(home + M.FAILED_OFF + i) end
  end
  local function look(a, size)
    if mon.marked_at(m, a) and mon.has_at(m, a) then set_bit(t, met(m.readRange(a, size))) end
  end
  for i = 0, M.BOXES * M.SLOTS - 1 do look(base + 4 + i * M.BOX_MON, M.BOX_MON) end
  for i = 0, math.min(m.read8(A.gPlayerPartyCount), 6) - 1 do look(A.gPlayerParty + i * MON, MON) end
  return string.char(table.unpack(t))
end

function C:_has_ball()
  local b = self.save:bag_raw() or ""
  for i = 1, #b - 3, 4 do
    local id, q = string.unpack("<I2I2", b, i)
    if id >= 1 and id <= M.BALLS and q > 0 then return true end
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
  if m.read32(A.gBattleTypeFlags) & M.TRAINER ~= 0 then return nil end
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
      if r.soul_link then self.enc = { sec = sec, pid = pid } end -- the pair's encounter of this area: caught or failed at the battle's end
    end
  end
  if not why then return nil end
  self.no_catch = true
  return strings.get("note.nc_" .. why)
end

-- Is a Pokémon with this personality in the party or the boxes?
function C:_owns_pid(pid)
  local m = self.mem
  for _, p in ipairs(self:_party() or {}) do if p.has and p.pid == pid then return true end end
  local base = m.read32(M.STORAGE_PTR)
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
  if not self:_owns_pid(e.pid) and M.mark_failed(self.save, e.sec) then
    self.scan_at = 0 -- the partner hears of it at the next look
    return true
  end
  return false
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
  local m = self.mem
  local base = m.read32(M.STORAGE_PTR)
  local n = 0
  if ewram(base) then
    for i = 0, M.BOXES * M.SLOTS - 1 do
      local a = base + 4 + i * M.BOX_MON
      if mon.marked_at(m, a) and mon.has_at(m, a) then n = n + 1 end
    end
  end
  for _, p in ipairs(self:_party() or {}) do
    if p.has and not p.egg and (p.marked or p.hp == 0) then n = n + 1 end
  end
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
  local pd = r.permadeath or soul or r.lives > 0
  if inb and not self.battle and self:_enemy_pending() then -- the enemy is still being made: next tick
  elseif inb and not self.battle then
    self.wait = 0
    self.battle = true
    if r.first_encounter or r.dupes_clause or r.species_clause or r.unique_type or r.mono_p1 ~= "any" or r.mono_p2 ~= "any" then
      note = self:_encounter(r, p1)
    end
  elseif self.battle and self.save:overworld() then -- the bag and party screens of a battle are not BattleMainCB2: until home
    self.battle, self.no_catch = false, false
    if self.enc then self:_enc_done() end
  end
  if pd and inb then
    for _, p in ipairs(self:_party() or {}) do
      if self.own[p.pid] and p.hp == 0 and not p.egg then self.fell[p.pid] = true end
    end
  elseif pd and free and m.read8(A.sGlobalScriptContextStatus) == 2 then
    note = self:_bury(soul) or note
    if soul and frame >= self.scan_at then
      self.scan_at = frame + M.SCAN_EVERY
      self.areas = self:_fallen_areas() or self.areas
    end
  end
  if pd and not inb and next(self.fell) then -- 5 (5b): a battle cancelled by a disconnection puts the party from
    -- before it back (lib/pair.lua); the fallen keep their mark until the player is free to bury them (and the lives count it)
    for _, p in ipairs(self:_party() or {}) do
      if self.fell[p.pid] and p.has and not p.egg and not p.marked then mon.mark_at(m, p.a) end
    end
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

--- the message for the partner when what it needs changed (nil otherwise)
---@param r table the rules in force
---@return table|nil
function C:message(r)
  if M.OFF then return nil end
  if not (r.soul_link or r.species_clause or r.unique_type) then return nil end
  local f = r.soul_link and self.areas or nil
  local c = r.species_clause and self:owned_bits() or nil
  local ty = r.unique_type and self:party_types() or nil
  local key = (f or "") .. "|" .. (c or "") .. "|" .. tostring(ty)
  if key == self.sent then return nil end
  self.sent = key
  return { t = "cl", f = f and pair.hex(f) or nil, c = c and pair.hex(c) or nil, ty = ty }
end

--- Forgets the last message sent, so the next one is sent again.
function C:hello() self.sent = nil end

local function hexok(h, n) return type(h) == "string" and #h == n * 2 and not h:find("[^%x]") end
--- Stores the partner's rule state.
---@param msg table a "cl" message from the partner
function C:on_message(msg)
  self.peer_f = hexok(msg.f, 32) and pair.unhex(msg.f) or nil
  self.peer_c = hexok(msg.c, M.DEX_BYTES) and pair.unhex(msg.c) or nil
  self.peer_t = math.type(msg.ty) == "integer" and msg.ty >= 0 and msg.ty < (1 << 18) and msg.ty or nil
end

return M
