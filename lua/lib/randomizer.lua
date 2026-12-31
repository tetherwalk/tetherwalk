-- SPDX-License-Identifier: GPL-3.0-or-later

-- Settings, the randomizer. Pure: from the original ROM tables (lib/tweaks.lua
-- keeps them and writes the result into the in-memory ROM copy) and the shared seed it plans the new values, the same in both
-- games: a small PRNG of its own (never the game's Random()), one stream per table, tables walked in ROM order (never pairs()).
-- The configuration of a game lives in its save (SaveBlock1's unused area, after lib/solo.lua's byte): once the game has
-- started (FLAG_SYS_POKEMON_GET) the save's configuration is the one in force, whatever the room says.
-- Addresses: asked by pret name (lib/names.lua), from the active ROM's own data; pret is reference only.
local N = require("lib.names")
local syms = require("data.symbols")
local A = syms.addr
-- This ROM's table sizes and layouts where they differ from Emerald's (generated: lua/data/<rom>/tweaks.lua `rnd`); Emerald's own
-- need none, so a ROM without the file plays exactly as before.
local has_x, X = pcall(require, "data.tweaks")
local RX = has_x and X.rnd or nil
-- 1.9.2's packed tables (RX.packed, : the hack tool tweaks rnd): national species ids, gSpeciesInfo rows of
-- info.bytes (u16 abilities, the legendary flags, a pointer to each species' evolutions), trainers of trainer.bytes with
-- TrainerMon rows; the tables it has no address for (levelUpLearnset pairs, teachable lists, items) stay off (M.ABSENT)
local PK = RX and RX.packed or nil
-- CFRU's tables (Radical Red, RX.cfru): FireRed's species ids extended past 412,
-- gSpeciesInfo's 28-byte rows (u8 types and abilities as FireRed's), FireRed's trainers and wild headers, CFRU's own evolution table
-- (16 entries a species), and the draw's lists (types with Fairy, the abilities, the legendaries, the pool) computed by the generator
local CF = RX and RX.cfru or nil

local M = {}

-- The options (all "off" by default) and their values, in this order (the save keeps the index of each)
M.KEYS = { "rnd_wild", "rnd_starters", "rnd_trainers", "rnd_abilities", "rnd_types", "rnd_moves", "rnd_tms", "rnd_evos",
  "rnd_stats", "rnd_items", "rnd_wild_style", "rnd_legend", "rnd_leaders", "rnd_held", "rnd_start_moves", "rnd_ban_moves",
  "rnd_metronome", "rnd_evo_type", "rnd_evo_stages", "rnd_evo_change", "rnd_trades", "rnd_tm_moves", "rnd_statics", "rnd_shops",
  "rnd_evolved" }
-- Keys of M.KEYS that build no table of their own: they change how another key's table is drawn (D and E added more).
-- They count in the plan's signature. A configuration with only the pure ones on plans nothing (M.any is false); M.HOSTS are the
-- modifiers that do plan alone, in the table they edit (themed leaders in the trainers' parties, held items in the items' table, the
-- move rules in the level-up lists): an original stays as it is except where the key acts.
M.MODIFIERS = { rnd_wild_style = true, rnd_legend = true, rnd_leaders = true, rnd_held = true, rnd_start_moves = true,
  rnd_ban_moves = true, rnd_metronome = true, rnd_evo_type = true, rnd_evo_stages = true, rnd_evo_change = true,
  rnd_evolved = true,
  rnd_ours = true } -- rnd_ours only lets the others run on a hack with its own randomizer; on its own it randomizes nothing
M.HOSTS = { rnd_leaders = "rnd_trainers", rnd_held = "rnd_items", rnd_start_moves = "rnd_moves", rnd_ban_moves = "rnd_moves",
  rnd_metronome = "rnd_moves", rnd_evolved = "rnd_trainers" }
M.VALUES = {
  rnd_wild = { "off", "total", "similar", "scaled" }, -- each species of a wild table becomes another (similar: base stat total within 10 %;
                                                    -- scaled: one whose base stat total fits the table's level band)
  rnd_starters = { "off", "total", "types" },      -- Birch's three (types: a Grass, a Fire and a Water first stage that evolves)
  rnd_trainers = { "off", "total", "similar" },    -- every trainer Pokémon (the rival's starter follows the starters)
  rnd_abilities = { "off", "total", "family" },    -- (family: an evolution line keeps the same pair)
  rnd_types = { "off", "total", "family" },        -- (a single-type Pokémon stays single-type)
  rnd_moves = { "off", "total", "type" },          -- level-up moves (type: half of them of the Pokémon's own types)
  rnd_tms = { "off", "random", "full" },           -- TM and move tutor compatibility (HMs never change)
  rnd_evos = { "off", "random" },                  -- evolution targets (similar base stat total; same method and level)
  rnd_stats = { "off", "shuffle", "random" },      -- shuffle within an evolution line, or random with the same total
  rnd_items = { "off", "balls", "hidden" },        -- items on the ground (balls; hidden: hidden items too), shuffled
  -- Keys of features not released yet: hidden in the portal (settings.gd live: false), so it never sends them and they stay
  -- "off". They are kept in the save (M.SAVED) and refused once the game has started like the others, but they are not in
  -- M.KEYS until the feature that implements them moves them there.
  rnd_wild_style = { "off", "zone_type", "global", "all" }, -- one type per zone; a 1:1 global map; every species at least once
  rnd_legend = { "off", "on" },                    -- a legendary is replaced only by a legendary
  rnd_leaders = { "off", "type" },                 -- gym leaders keep a type theme
  rnd_held = { "off", "on" },                      -- trainer held items
  rnd_start_moves = { "off", "damaging" },         -- four damaging moves at level 1
  rnd_ban_moves = { "off", "on" },                 -- no "broken" move (OHKO, Dragon Rage, Sonic Boom) drawn
  rnd_metronome = { "off", "on" },                 -- Metronome only
  rnd_evo_type = { "off", "on" },                  -- an evolution shares a type with what it evolves from
  rnd_evo_stages = { "off", "on" },                -- keep the number of stages of a line
  rnd_evo_change = { "off", "on" },                -- impossible evolutions (trade, items) made reachable
  rnd_trades = { "off", "given", "both" },         -- in-game trades (what they give; both sides)
  rnd_tm_moves = { "off", "on" },                  -- the moves the TMs teach
  rnd_statics = { "off", "gifts", "all" },         -- gift and static encounters
  rnd_shops = { "off", "on" },                     -- shop contents
  rnd_ours = { "off", "on" },                      -- the mod's randomizer instead of the hack's own
  rnd_evolved = { "off", "level", "30", "40", "50" }, -- trainers' Pokémon evolve with their level (a number: fully evolved from it on)
}
-- Every key the save keeps, in a fixed order that never changes (the save keeps the index of each value): append, never insert
M.SAVED = { "rnd_wild", "rnd_starters", "rnd_trainers", "rnd_abilities", "rnd_types", "rnd_moves", "rnd_tms", "rnd_evos",
  "rnd_stats", "rnd_items", "rnd_wild_style", "rnd_legend", "rnd_leaders", "rnd_held", "rnd_start_moves", "rnd_ban_moves",
  "rnd_metronome", "rnd_evo_type", "rnd_evo_stages", "rnd_evo_change", "rnd_trades", "rnd_tm_moves", "rnd_statics", "rnd_shops",
  "rnd_ours", "rnd_evolved" }
M.BANNED_MOVES = { [12] = true, [32] = true, [90] = true, [329] = true, -- the one-hit KOs (Guillotine, Horn Drill, Fissure, Sheer Cold)
  [82] = true, [49] = true } -- Dragon Rage, Sonic Boom: fixed damage that ignores everything
M.METRONOME = 118
M.SEED_MAX = 999 -- rnd_seed 0 = the room's (rnd_room, drawn by the host), else this one

-- ---- ROM tables ------------------------------------------------------------------------------------------------------

M.STARTERS = N("sStarterMon")   -- sStarterMon: u16 x 3 (Treecko, Torchic, Mudkip)
M.LEARNSETS = N("gLevelUpLearnsets")  -- gLevelUpLearnsets: a pointer per species to { u16 level << 9 | move } until 0xFFFF
M.TMHM = N("gTMHMLearnsets")       -- gTMHMLearnsets: u64 per species, bits 0-49 TM01-50, 50-57 HM01-08
M.TUTOR = N("sTutorLearnsets")      -- sTutorLearnsets: u32 per species, bits 0-29
M.EVO = N("gEvolutionTable")        -- gEvolutionTable: 5 x { u16 method, param, target, 0 } per species
M.MOVES = N("gBattleMoves")      -- gBattleMoves: 12 bytes, power +1, type +2
M.NAMES = N("gSpeciesNames")      -- gSpeciesNames: 11 bytes
M.WILD_HEADERS = N("gWildMonHeaders") -- gWildMonHeaders: 20 bytes { group, map, pad, land, water, rock, fish } until group 0xFF
-- (an expansion-based game: 24 bytes, the rods at +20; the data's WILD_HEADER_BYTES / WILD_FISH_AT): the four tables' pointers in the entry
M.WILD_BYTES = syms.const.WILD_HEADER_BYTES or 20
M.WILD_AT = { 4, 8, 12, syms.const.WILD_FISH_AT or 16 }
M.MAP_GROUPS = N("gMapGroups") -- gMapGroups: 34 pointers to lists of MapHeader pointers, the lists one after the other
local INFO, ITEMS, TRAINERS = A.gSpeciesInfo, A.gItems, A.gTrainers
local SPECIES, LAST_MOVE, STRUGGLE, NINCADA = RX and RX.species or 412, 354, 165, PK and PK.nincada or 301
local TRAINER_COUNT = RX and RX.trainers or 855
local POOL_AT = syms.const.TRAINER_POOL_AT -- a trainer's party pool size (struct Trainer +33 on some hacks), or nil
local MAP_GROUP_COUNT = RX and RX.groups or 34
local ITEM_BALL_GFX, ITEM_MAX, KEY_POCKET = RX and RX.itemGfx or 59, RX and RX.itemMax or 376, RX and RX.keyPocket or 5
-- 1.9.2: its own item ids (ITEMS_COUNT, ITEM_HM01) and struct ItemInfo rows (ITEM_BYTES, the pocket at ITEM_POCKET_AT)
local KC = require("data.symbols").const
local CATS = (function()
  local ok, c = pcall(require, "data.trainer_cats")
  return ok and type(c) == "table" and c or nil
end)()
if PK then ITEM_MAX = (KC.ITEMS_COUNT or 377) - 1 end
local ITEM_BYTES, POCKET_AT, HM01 = KC.ITEM_BYTES or 44, KC.ITEM_POCKET_AT or 26, KC.ITEM_HM01 or 339
local TUTOR_MASK = RX and RX.tutorMask or { 0xFF, 0xFF, 0xFF, 0x3F } -- a byte per 8 tutor moves, a species each
local GRASS, FIRE, WATER = 12, 10, 11
local INFO_BYTES = PK and PK.info.bytes or 28
local T_BYTES, T_N, T_PARTY, T_CLASS = 40, 32, 36, 1 -- struct Trainer: size, partySize, party, trainerClass
if PK then T_BYTES, T_N, T_PARTY, T_CLASS = PK.trainer.bytes, PK.trainer.n, PK.trainer.party, PK.trainer.class end
M.ABIL_SIZE = PK and 2 or 1 -- the bytes of one ability (1.9.2: u16)
M.ABSENT = PK and PK.absent or (CF and RX.absent) or {} -- { key = why }: an option this game's tables do not carry yet
local STARTER_TYPES = RX and RX.starterTypes or { GRASS, FIRE, WATER } -- the order of the game's starters
-- The game's own texts that name a starter (data/<rom>/startertexts.lua, tools/gen-starter-texts.mjs). A ROM without the file
-- (other languages so far, Radical Red, hacks) falls back to Emerald's, which names its image: nothing is rewritten there.
local has_st, ST = pcall(require, "data.startertexts")
if not (has_st and ST.species_names == M.NAMES) then ST = nil end
M.STARTER_TEXTS = ST and ST.texts
local TYPE_NAME_AT = ST and N("gTypeNames") -- 7 bytes per type
-- The chosen starters: national Pokédex numbers, 0 = the game's own; box N is the game's starter slot N
M.PICKS = { "starter_1", "starter_2", "starter_3" }
local IS_PICK = { starter_1 = true, starter_2 = true, starter_3 = true }
local NATIONAL_MAX = 386
local NATDEX = N("sSpeciesToNationalPokedexNum")
-- the rival's starter lines in the trainer table: Emerald's 277-285 are only his; another game says which species (slots) and which
-- trainer classes (trainerClass is the byte at +1 of a trainer)
-- (stage is the line's step of each species when the lines are not three consecutive ids, as on CFRU hacks)
local RIVAL = RX and { slots = RX.rival.slots, classes = {}, first = RX.rival.first or 1, stage = RX.rival.stage }
if RIVAL then for _, c in ipairs(RX.rival.classes) do RIVAL.classes[c] = true end end

local in_rom = require("lib.rom").has -- this game's ROM range (lib/rom.lua)
local function valid(s) return (s >= 1 and s <= 251) or (s >= 277 and s <= 411) end -- 252-276 are placeholders
if PK then valid = function(s) return s >= 1 and s < SPECIES end end -- national ids; the forms after them are not walked
if CF then valid = function(s) return s >= 1 and s < SPECIES end end -- every row; the plan leaves the empty ones (no stats) as they are
M.valid = valid

-- legendaries and Shedinja never come out of a draw (their own data is still randomized)
local LEGEND = { [303] = true }
for _, s in ipairs({ 144, 145, 146, 150, 151, 243, 244, 245, 249, 250, 251 }) do LEGEND[s] = true end
for s = 401, 410 do LEGEND[s] = true end
if CF then LEGEND = { [303] = true }; for _, s in ipairs(CF.legend) do LEGEND[s] = true end end -- CFRU: every form of a legendary
M.LEGEND = LEGEND -- (read only: Shedinja's 303 is in it as well; the bench reads it)
local POOL = {}
if CF then
  for _, run in ipairs(CF.pool) do for s = run[1], run[2] do POOL[#POOL + 1] = s end end -- the base forms (the generator's runs)
else
  for s = 1, RX and RX.poolMax or 411 do if valid(s) and not LEGEND[s] then POOL[#POOL + 1] = s end end
end
M.POOL = POOL

-- ---- addresses (mem -> list[, group of each]) ---------------------------------------------------------------------------

local function fields(offs)
  return function()
    local t, g = {}, {}
    for s = 0, SPECIES - 1 do
      for _, o in ipairs(offs) do t[#t + 1] = INFO + s * INFO_BYTES + o; g[#g + 1] = s end
    end
    return t, g
  end
end
M.types_addrs = fields({ 6, 7 })
M.abilities_addrs = fields(PK and { PK.info.abilities, PK.info.abilities + 2 } or { 22, 23 })
M.stats_addrs = fields({ 0, 1, 2, 3, 4, 5 })

-- Emerald: sStarterMon, three u16. Another game keeps them where its scripts do (RX.starters: an address and the starter it stands
-- for, several addresses of one starter, e.g. FireRed's player and rival species in each ball's script); M.STARTER_SLOT[i] is it
M.STARTER_SLOT = { 1, 2, 3 }
--- ROM addresses of the starter species of the active game.
---@return integer[] addrs empty where the game has none known
function M.starter_addrs()
  if RX and RX.starters then
    local out = {}
    M.STARTER_SLOT = {}
    for i, s in ipairs(RX.starters) do out[i], M.STARTER_SLOT[i] = s[1], s[2] end
    return out
  end
  return M.STARTERS and { M.STARTERS, M.STARTERS + 2, M.STARTERS + 4 } or {} -- false: not on this game yet
end
--- The species the starter scripts give while rnd_starters is on, as a set. Empty where the game keeps its starters elsewhere (Emerald's sStarterMon is no script gift, so lib/gifts.lua never sees it) or the option is off. lib/gifts.lua treats them as each player's own pick, like the original starters.
---@param P table? `M.plan`'s result
---@return table<integer,boolean> species
function M.starter_gifts(P)
  local out = {}
  if RX and RX.starters and P and P.rnd_starters then
    for _, sp in ipairs(P.rnd_starters) do out[sp] = true end
  end
  return out
end
--- Every byte of the starters' texts, box after box; group: the box. Empty where the game has none known.
function M.starter_text_addrs()
  local t, g = {}, {}
  for box, x in ipairs(M.STARTER_TEXTS or {}) do
    for i = 0, x[2] - 1 do t[#t + 1], g[#g + 1] = x[1] + i, box end
  end
  return t, g
end

-- a name of the ROM, up to its terminator
local function rom_word(mem, at, max)
  local t = {}
  for i = 0, max - 1 do
    local b = mem.read8(at + i)
    if b == 0xFF then break end
    t[#t + 1] = string.char(b)
  end
  return table.concat(t)
end
local function swap(s, old, new) -- plain bytes, no patterns
  local out, at = {}, 1
  while true do
    local i, j = s:find(old, at, true)
    if not i then break end
    out[#out + 1] = s:sub(at, i - 1) .. new
    at = j + 1
  end
  return table.concat(out) .. s:sub(at)
end

-- The planned bytes of the starters' texts, from the originals `was`: a box whose species changed names the new one. "drop"
-- (Oak's lab): the old type word and its space go. "retype" (the talk about types in Petalburg): a new first type takes the old one's place and
-- the text ends at its first page, the advice being false; so does a text the longer name no longer fits. A text that cannot
-- be rewritten within its own bytes stays.
local function starter_texts(was, own, new, types, planned, mem)
  local t, base = {}, 0
  for i = 1, #was do t[i] = was[i] end
  for box, x in ipairs(M.STARTER_TEXTS) do
    local size, o, s = x[2], own[box], new[box]
    if o and s and s ~= o then
      local bytes = {}
      for i = 1, size do bytes[i] = string.char(was[base + i]) end
      local text = table.concat(bytes):match("^[^\xFF]*")
      local old, name = rom_word(mem, M.NAMES + o * 11, 11), rom_word(mem, M.NAMES + s * 11, 11)
      if old ~= "" and name ~= "" and text:find(old, 1, true) then
        local ot, nt = types[o * 2 + 1], planned[s * 2 + 1]
        local old_type = rom_word(mem, TYPE_NAME_AT + ot * 7, 7)
        local page = false
        if ST.style == "drop" then
          if old_type ~= "" then text = swap(text, old_type .. "\0", "") end
        elseif nt ~= ot then
          if old_type ~= "" then text = swap(text, old_type, rom_word(mem, TYPE_NAME_AT + nt * 7, 7)) end
          page = true
        end
        text = swap(text, old, name)
        if ST.style == "retype" and (page or #text >= size) then text = text:match("^[^\xFB]*") end
        if #text < size then
          for i = 1, size do t[base + i] = text:byte(i) or 0xFF end
        end
      end
    end
    base = base + size
  end
  return t
end

-- the value of each starter slot from a list of that many addresses' values (the first address of the slot)
local function by_slot(list)
  local out = {}
  for i, slot in ipairs(M.STARTER_SLOT) do if out[slot] == nil then out[slot] = list[i] end end
  return out
end

-- the species (+2) of every wild slot, each table once; group: the table
local WILD_N = { 12, 5, 5, 10 }
-- CFRU's time of day (night, morning, evening) keeps more header tables of the same rows (X.wild_more); they are walked
-- after the daytime one, a table shared with an earlier one once (lib/tweaks.lua wild_level_addrs walks the same heads)
local function wild_heads()
  local heads = { M.WILD_HEADERS }
  for _, t in ipairs(has_x and X.wild_more or {}) do heads[#heads + 1] = t end
  return heads
end
--- ROM addresses of every wild encounter slot species, grouped by encounter table.
---@param mem table memory reader: { read8, read16, read32 } over absolute addresses
---@return integer[] addrs ROM addresses of the values to randomize
---@return integer[] groups group number of each address
function M.wild_addrs(mem)
  local out, grp, seen = {}, {}, {}
  for _, h in ipairs(wild_heads()) do
    for _ = 1, 400 do
      if mem.read8(h) == 0xFF then break end
      for k = 1, 4 do
        local info = mem.read32(h + M.WILD_AT[k])
        local list = in_rom(info) and mem.read32(info + 4) or 0
        if in_rom(list) and not seen[list] then
          seen[list] = true
          for i = 0, WILD_N[k] - 1 do out[#out + 1] = list + i * 4 + 2; grp[#grp + 1] = list end
        end
      end
      h = h + M.WILD_BYTES
    end
  end
  return out, grp
end

--- the base stat total a wild table of highest level h may reach (the ceiling of its band) and the floor under which a species
--- is too weak for it. Early routes (level 3) allow up to 264, a level 30 table up to 480, a level 50 one up to 640.
---@param h integer highest level of the wild table
---@return integer
function M.wild_top(h) return 240 + 8 * h end
--- The base stat total under which a species is too weak for a wild table of highest level h.
---@param h integer
---@return integer
function M.wild_floor(h) return M.wild_top(h) * 55 // 100 end

--- The zone of each wild table: the index of the first map entry that uses it, by the table's address, as `wild_addrs` walks them.
---@param mem table memory reader
---@return table<integer,integer> zone
function M.wild_zone(mem)
  local zone, base = {}, 0
  for _, h in ipairs(M.WILD_HEADERS and wild_heads() or {}) do
    local last = 0
    for n = 1, 400 do
      if mem.read8(h) == 0xFF then break end
      for k = 1, 4 do
        local info = mem.read32(h + M.WILD_AT[k])
        local list = in_rom(info) and mem.read32(info + 4) or 0
        if in_rom(list) and zone[list] == nil then zone[list] = base + n end
      end
      h = h + M.WILD_BYTES
      last = n
    end
    base = base + last
  end
  return zone
end

--- the species (+4 in the four party layouts) of every trainer Pokémon, each party once (a pool's every one); group: the trainer
---@param mem table memory reader: { read8, read16, read32 } over absolute addresses
---@return integer[] addrs
---@return integer[] groups
function M.trainer_addrs(mem)
  local out, grp, seen = {}, {}, {}
  for i = 0, TRAINER_COUNT - 1 do
    local t = TRAINERS + i * T_BYTES
    local size, party = mem.read8(t + T_N), mem.read32(t + T_PARTY)
    if size >= 1 and size <= 6 and in_rom(party) and not seen[party] then
      seen[party] = true
      local stride, at = mem.read8(t) & 1 == 1 and 16 or 8, 4
      if PK then stride, at = PK.trainer.mon, PK.trainer.species end -- one TrainerMon layout, no party flags
      -- a party pool: the battle picks size Pokemon out of the pool's, so every one is randomized (as lib/tweaks.lua's levels)
      local pool = POOL_AT and mem.read8(t + POOL_AT) or 0
      if pool > size and pool <= 16 then size = pool end
      for k = 0, size - 1 do out[#out + 1] = party + k * stride + at; grp[#grp + 1] = i end
    end
  end
  return out, grp
end

-- Hand-written moves. A party with the custom-moves flag (bit 0) holds four move ids a Pokémon, which the engine writes over the
-- ones the species is born with: a replaced species would fight with the original's. Those slots follow the species (below)

--- The move slots (four u16 each, in a row) of every trainer Pokémon with hand-written moves; group: its place in trainer_addrs'
--- list. None on a layout with no party flags (PK), nor on CFRU's tables without its level-up lists (CF.learnsets).
---@param mem table memory reader: { read8, read16, read32 } over absolute addresses
---@return integer[] addrs
---@return integer[] groups
function M.trainer_move_addrs(mem)
  local out, grp = {}, {}
  if PK or (CF and not CF.learnsets) then return out, grp end
  local species, owner = M.trainer_addrs(mem)
  for i, a in ipairs(species) do
    local flags = mem.read8(TRAINERS + owner[i] * T_BYTES)
    if flags & 1 == 1 then
      local at = a + (flags & 2 ~= 0 and 4 or 2) -- after the species, and the held item where the party has one
      for j = 0, 3 do out[#out + 1] = at + 2 * j; grp[#grp + 1] = i end
    end
  end
  return out, grp
end

--- The moves a new Pokémon of this species and level is born with, from the level-up lists as the ROM holds them now: the
--- engine's own rule (in order up to the level, a known move skipped, the oldest dropped past four). pret's lists are u16
--- { level << 9 | move } until 0xFFFF; CFRU's are { u16 move, u8 level } until level 0xFF, its level 0 entries (learnt on
--- evolving) not being given to a new Pokémon.
---@param mem table memory reader
---@param species integer
---@param level integer
---@return integer[] moves up to four
function M.default_moves(mem, species, level)
  local out, known = {}, {}
  local list = mem.read32((CF and CF.learnsets or M.LEARNSETS) + 4 * species)
  if not in_rom(list) then return out end
  for j = 0, 127 do
    local move, at
    if CF then
      local e = list + 3 * j
      move, at = mem.read8(e) | mem.read8(e + 1) << 8, mem.read8(e + 2)
      if at == 0xFF then break end
    else
      local e = mem.read16(list + 2 * j)
      if e == 0xFFFF then break end
      move, at = e & 0x1FF, e >> 9
    end
    if at > level then break end
    if at > 0 and not known[move] then
      known[move] = true
      out[#out + 1] = move
      if #out > 4 then known[table.remove(out, 1)] = nil end
    end
  end
  return out
end

--- What the slots of trainer_move_addrs hold now that the trainers' species and levels are written: a replaced Pokémon takes
--- the moves it would be born with, one whose species is the original keeps the hand-written ones.
---@param mem table memory reader
---@param species integer[] trainer_addrs' list
---@param was integer[] its original species, in the same order
---@param slots integer[] trainer_move_addrs' list
---@param groups integer[] its groups
---@param written integer[] the hand-written moves, in the slots' order
---@return integer[]|false moves false: no species with hand-written moves was replaced
function M.trainer_moves(mem, species, was, slots, groups, written)
  local out, born, replaced = {}, {}, false
  for i = 1, #slots do
    local n = groups[i]
    local a = species[n]
    local s = mem.read8(a) | mem.read8(a + 1) << 8
    if s == was[n] then out[i] = written[i]
    else
      replaced = true
      born[n] = born[n] or M.default_moves(mem, s, mem.read8(a - 2)) -- (the level: two bytes before the species)
      out[i] = born[n][(i - 1) % 4 + 1] or 0
    end
  end
  return replaced and out
end

-- every level-up entry, each list once; group: the first species with that list.
-- 1.9.2 (PK.info.learnset): each species' own list through gSpeciesInfo, { u16 move, u16 level } until move 0xFFFF; the address
-- is the move's and the level goes to M.LEARN_LEVEL (by entry, for the plan: the u16 written is the move alone)
M.LEARN_LEVEL = {}
--- ROM addresses of every learnset entry (move and level share one group per species).
---@param mem table memory reader: { read8, read16, read32 } over absolute addresses
---@return integer[] addrs ROM addresses of the values to randomize
---@return integer[] groups group number of each address
function M.learnset_addrs(mem)
  local out, grp, seen = {}, {}, {}
  if PK then
    if not PK.info.learnset then return out, grp end
    M.LEARN_LEVEL = {}
    for s = 1, SPECIES - 1 do
      local p = mem.read32(INFO + s * INFO_BYTES + PK.info.learnset)
      if in_rom(p) and not seen[p] then
        seen[p] = true
        for j = 0, 63 do
          if mem.read16(p + j * 4) == 0xFFFF then break end
          out[#out + 1] = p + j * 4; grp[#grp + 1] = s; M.LEARN_LEVEL[#out] = mem.read16(p + j * 4 + 2)
        end
      end
    end
    return out, grp
  end
  for s = 0, SPECIES - 1 do
    local p = mem.read32(M.LEARNSETS + s * 4)
    if in_rom(p) and not seen[p] then
      seen[p] = true
      for j = 0, 63 do
        if mem.read16(p + j * 2) == 0xFFFF then break end
        out[#out + 1] = p + j * 2; grp[#grp + 1] = s
      end
    end
  end
  return out, grp
end

--- ROM addresses of the TM/HM and tutor compatibility bytes: 12 bytes a species, the 8 of its TM/HM bits, then the 4 of its tutor bits.
---@return integer[] addrs
---@return integer[] groups the species of each address
function M.tm_addrs()
  local out, grp = {}, {}
  for s = 0, M.TMHM and SPECIES - 1 or -1 do -- false: not on this game yet
    for k = 0, 7 do out[#out + 1] = M.TMHM + s * 8 + k; grp[#grp + 1] = s end
    for k = 0, #TUTOR_MASK - 1 do out[#out + 1] = M.TUTOR + s * #TUTOR_MASK + k; grp[#grp + 1] = s end
  end
  return out, grp
end

--- ROM addresses of the target of every evolution in use.
---@param mem table memory reader
---@param skip table<integer,boolean> skip[species * 5 + entry]: the entries lib/tweaks.lua adds itself
---@return integer[] addrs
---@return integer[] groups the species that evolves, for each address
function M.evo_addrs(mem, skip)
  local out, grp = {}, {}
  if PK then -- each species' own list through gSpeciesInfo (evos.bytes a entry, the target at +4) until EVOLUTIONS_END; EVO_NONE
    -- (0xFFFE) and 0 are no evolution
    local seen = {}
    for s = 0, SPECIES - 1 do
      local p = mem.read32(INFO + s * INFO_BYTES + PK.info.evos)
      if in_rom(p) and not seen[p] then
        seen[p] = true
        for e = 0, 15 do
          local a = p + e * PK.info.evo_bytes
          local m = mem.read16(a)
          if m == 0xFFFF then break end
          if m ~= 0 and m ~= 0xFFFE then out[#out + 1] = a + 4; grp[#grp + 1] = s end
        end
      end
    end
    return out, grp
  end
  if CF then -- CFRU: per entries of bytes each a species; a skipped method (a mega evolution) is left
    local E = CF.evo
    for s = 0, SPECIES - 1 do
      for e = 0, E.per - 1 do
        local a = E.base + (s * E.per + e) * E.bytes
        local m = mem.read16(a)
        if m ~= 0 and not E.skip[m] then out[#out + 1] = a + 4; grp[#grp + 1] = s end
      end
    end
    return out, grp
  end
  for s = 0, SPECIES - 1 do
    for e = 0, 4 do
      local a = M.EVO + s * 40 + e * 8
      if not skip[s * 5 + e] and mem.read16(a) ~= 0 then out[#out + 1] = a + 4; grp[#grp + 1] = s end
    end
  end
  return out, grp
end

-- the NPC trades (struct InGameTrade, 60 bytes: nickname[11] +0, species +12, requestedSpecies +56, the OT's name +43 and the
-- rest are left). The table has no pret name in this project's data, so it is found from the trade scene's own code: the literal pool
-- after CB2_InGameTrade holds a pointer to it (Emerald: 4 trades; FireRed: 9). The first pooled pointer that opens a run of valid
-- records is the table (a record: a nickname and an OT name that end in 0xFF within 11 bytes, a species and a requested species that
-- exist, the ability index and the gender 0 or 1). A game whose scene is not there (no symbol) or whose pool shows no such table has
-- no trades to change: the address list is empty.
M.TRADE_BYTES, M.TRADE_MAX = 60, 16
-- the bytes of one trade the plan owns: the nickname (11), the species (2), the requested species (2), in this order
M.TRADE_FIELDS = 15
local TRADE_SCAN = 0x800
local function trade_record(mem, p)
  local function u16(a) return mem.read8(a) | mem.read8(a + 1) << 8 end
  local sp, rq = u16(p + 12), u16(p + 56)
  if not (valid(sp) and valid(rq)) or mem.read8(p + 20) > 1 or mem.read8(p + 54) > 1 then return false end
  local nick, ot = false, false
  for i = 0, 10 do
    nick = nick or mem.read8(p + i) == 0xFF
    ot = ot or mem.read8(p + 43 + i) == 0xFF
  end
  return nick and ot
end
--- Locates the in-game trade table in the ROM, or nil when this game has none.
---@param mem table memory reader: { read8, read16, read32 } over absolute addresses
---@return integer? base address of the first trade record
---@return integer? count number of records
function M.trade_table(mem)
  if PK or not A.CB2_InGameTrade then return nil end
  local f = ((A.CB2_InGameTrade & ~1) + 3) & ~3
  for a = f, f + TRADE_SCAN, 4 do
    local w = mem.read32(a)
    if in_rom(w) and in_rom(w + 2 * M.TRADE_BYTES) and trade_record(mem, w) and trade_record(mem, w + M.TRADE_BYTES) then
      local n = 2
      while n < M.TRADE_MAX and in_rom(w + (n + 1) * M.TRADE_BYTES) and trade_record(mem, w + n * M.TRADE_BYTES) do n = n + 1 end
      return w, n
    end
  end
  return nil
end
--- ROM addresses of the randomizable fields of every in-game trade record.
---@param mem table memory reader: { read8, read16, read32 } over absolute addresses
---@return integer[] addrs ROM addresses of the values to randomize
---@return integer[] groups group number of each address
function M.trade_addrs(mem)
  local out, grp = {}, {}
  local base, n = M.trade_table(mem)
  if not base then return out, grp end
  for i = 0, n - 1 do
    local b = base + i * M.TRADE_BYTES
    for _, off in ipairs({ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 13, 56, 57 }) do
      out[#out + 1] = b + off; grp[#grp + 1] = i + 1
    end
  end
  return out, grp
end

-- the moves the TMs teach. pret's sTMHMMoves (u16[58]: TM01-50, then HM01-08) has no name in
-- this project's data, and the ROM holds an unused copy of it besides (pret's sTMHMMoves_Duplicate), so the table is the one IsMoveHm's own
-- literal pool points at, checked by the eight HM moves at +100. The bag's "No01 MOVE", the TM case and "It contained MOVE" all read it
-- (ItemIdToBattleMoveId); the item's description is gItems[TM].description (+20). Changed: the 50 TM moves (group 1) and the two
-- halfwords of each TM's description pointer (group 2); HMs never. A hack's data list IsMoveHm+0x18 as false: nothing there.
M.TM_COUNT = 50
local HM_RUN = { 15, 19, 57, 70, 148, 249, 127, 291 } -- Cut, Fly, Surf, Strength, Flash, Rock Smash, Waterfall, Dive
local DESC_AT = 20 -- struct Item: description
--- Locates the TM/HM move table in the ROM, or nil when it cannot be found.
---@param mem table memory reader: { read8, read16, read32 } over absolute addresses
---@return integer? base address of the table
function M.tm_move_table(mem)
  local site = N("IsMoveHm+0x18")
  if PK or not site or not ITEMS then return nil end
  local from = site & ~3
  for a = from, from + 0x20, 4 do
    local p = mem.read32(a)
    if in_rom(p) and in_rom(p + 116) then
      local ok = true
      for i, m in ipairs(HM_RUN) do if mem.read16(p + 98 + i * 2) ~= m then ok = false; break end end
      if ok then return p end
    end
  end
  return nil
end
--- ROM addresses of the TM move table and of the TM descriptions.
---@param mem table memory reader: { read8, read16, read32 } over absolute addresses
---@return integer[] addrs ROM addresses of the values to randomize
---@return integer[] groups group number of each address
function M.tm_move_addrs(mem)
  local out, grp = {}, {}
  local t = M.tm_move_table(mem)
  if not t then return out, grp end
  for i = 0, M.TM_COUNT - 1 do out[#out + 1] = t + i * 2; grp[#grp + 1] = 1 end
  for i = 0, M.TM_COUNT - 1 do
    local d = ITEMS + (HM01 - M.TM_COUNT + i) * ITEM_BYTES + DESC_AT
    out[#out + 1] = d; grp[#grp + 1] = 2
    out[#out + 1] = d + 2; grp[#grp + 1] = 2
  end
  return out, grp
end

-- the gift Pokémon, gift eggs and static encounters. Their species are arguments inside map-script
-- bytecode, one scene each, so the routed ROM's own list says where (lua/data/<rom>/statics.lua, generated by a private spike
-- gen.mjs from the ROM's scripts): per scene and original species, the kind and every command whose species argument names it (the
-- give or battle command, and the scene's cry, picture, name buffer and the setvar its "sent to the PC" / "flew away" name reads). The
-- list belongs to one ROM record (`id`): a routed ROM without a list of its own falls back to Emerald's file, which must change nothing
-- there. Read when this module loads (the require trap of CATS above). Each command byte is checked before its argument is listed; one
-- that is not there empties the list (the ROM differs). Group i: the list's entry i.
M.STATICS = (function()
  local ok, s = pcall(require, "data.statics")
  return ok and type(s) == "table" and s or nil
end)()
M.STATIC_GIFT, M.STATIC_EGG, M.STATIC_BATTLE = 1, 2, 3
-- the offset of the species halfword after each command byte: givemon, giveegg, setwildbattle, showmonpic, playmoncry (+1);
-- bufferspeciesname (+2); setvar (+3)
local SPECIES_ARG = { [0x79] = 1, [0x7A] = 1, [0xB6] = 1, [0x75] = 1, [0xA1] = 1, [0x7D] = 2, [0x16] = 3 }
--- ROM addresses of the species arguments of every scripted static encounter and gift.
---@param mem table memory reader: { read8, read16, read32 } over absolute addresses
---@return integer[] addrs ROM addresses of the values to randomize
---@return integer[] groups group number of each address
function M.static_addrs(mem)
  local out, grp = {}, {}
  local S, cur = M.STATICS, require("lib.romselect").current
  if PK or not S or not cur or cur.id ~= S.id then return out, grp end
  for gi, e in ipairs(S) do
    for _, c in ipairs(e[3]) do
      local at = SPECIES_ARG[mem.read8(c)]
      if not at then return {}, {} end
      out[#out + 1] = c + at; grp[#grp + 1] = gi
    end
  end
  return out, grp
end

-- what each Poké Mart sells. A mart's clerk runs `pokemart list` (0x86, a u32 operand, not
-- aligned) and the list is the u16 item ids up to a 0; the same statics file names every pokemart command (`marts`). Each command byte
-- is checked and each list read up to its 0 (at most MART_MAX items, every id a real item): one that is not so empties the whole list.
-- The plan never writes a 0, so a changed list reads to the same length. Group i: the file's mart i (a list two marts share, once).
M.MART_MAX = 64
local MART_OP, PRICE_AT = 0x86, 16 -- struct Item's price (u16 at +16, as lib/tweaks.lua's shop_price)
M.POKE_BALL = KC.ITEM_POKE_BALL or 4
M.EVO_ITEM = 7 -- gEvolutionTable's method "use an item on it": its parameter is the item

--- The evolution stones: every item the evolution table evolves a species with when used on it (the originals: the randomizer
--- only changes targets). Read from the game, so no item id is written here; empty on a game with another table layout.
---@param mem table memory reader
---@return table<integer, boolean> stones item id -> true
function M.stones(mem)
  local out = {}
  if PK or CF or not M.EVO then return out end
  for a = M.EVO, M.EVO + SPECIES * 40 - 8, 8 do
    local item = mem.read16(a + 2)
    if mem.read16(a) == M.EVO_ITEM and item > 0 and item <= ITEM_MAX then out[item] = true end
  end
  return out
end
--- ROM addresses of the item lists of the marts.
---@param mem table memory reader: { read8, read16, read32 } over absolute addresses
---@return integer[] addrs ROM addresses of the values to randomize
---@return integer[] groups group number of each address
function M.shop_addrs(mem)
  local out, grp, seen = {}, {}, {}
  local S, cur = M.STATICS, require("lib.romselect").current
  if PK or not S or not S.marts or not cur or cur.id ~= S.id then return out, grp end
  local function u16(a) return mem.read8(a) | mem.read8(a + 1) << 8 end
  for gi, c in ipairs(S.marts) do
    if mem.read8(c) ~= MART_OP then return {}, {} end
    local list = u16(c + 1) | u16(c + 3) << 16
    if not in_rom(list) then return {}, {} end
    if not seen[list] then
      seen[list] = true
      local k = 0
      while u16(list + k * 2) ~= 0 do
        local item = u16(list + k * 2)
        if item > ITEM_MAX or k >= M.MART_MAX then return {}, {} end
        out[#out + 1] = list + k * 2; grp[#grp + 1] = gi
        k = k + 1
      end
    end
  end
  return out, grp
end
--- What a mart may sell: every item with a price that is not a key item or an HM. It uses the game's own pockets and prices, so the pool is the same on both hosts; unused ids and the Master Ball cost 0. `shop_price` scales the prices but never to 0 (50 % of a vanilla price is at least 5).
---@param mem table memory reader
---@return integer[] items item ids
function M.shop_pool(mem)
  local out = {}
  local key = KC.POCKET_KEY_ITEMS or KEY_POCKET
  for item = 1, ITEM_MAX do
    local a = ITEMS + item * ITEM_BYTES
    if (mem.read8(a + PRICE_AT) | mem.read8(a + PRICE_AT + 1) << 8) > 0 and mem.read8(a + POCKET_AT) ~= key
      and not (item >= HM01 and item <= HM01 + 7) then
      out[#out + 1] = item
    end
  end
  return out
end

-- FireRed/LeafGreen's shop (pret pokefirered src/shop.c GetMartTypeFromItemList) runs a whole mart as a TM mart when ANY item it lists is
-- in the TM case: LoadTmHmNameInMart then copies every item's "move name" from gMoveNames[ItemIdToBattleMoveId(item)], so a ball or a potion
-- in that list reads past the table into gStringVar4 and the save blocks after it (the
-- money and the save key are overwritten, the mart sells nothing). Emerald's shop has no such mode. On FRLG a mart that listed only TMs keeps
-- only TMs and every other mart gets none. The TM case is the pocket of HM01 in the game's own item table.
M.TM_MART = KC.POCKET_KEY_ITEMS == 2
--- True when `item` is in the same pocket as the TMs and HMs.
---@param mem table memory reader: { read8, read16, read32 } over absolute addresses
---@param item integer item id
---@return boolean
function M.shop_is_tm(mem, item)
  return mem.read8(ITEMS + item * ITEM_BYTES + POCKET_AT) == mem.read8(ITEMS + HM01 * ITEM_BYTES + POCKET_AT)
end

M.ITEM_LIST_MAX = 1024 -- the halfwords the items' backup block (lib/tweaks.lua) holds
--- ROM addresses of the items on the ground: an item ball (an object with graphics 59 whose script is the finditem one: setvar 0x8000 item; setvar 0x8001 1; callstd 1, the item at +3, not aligned) and a hidden item (a bg event of kind 7, the item at +8). Group 1 is a ball, 2 a hidden item. Script bytes are read one at a time: the bus aligns a halfword read. The pokeemerald-expansion build has one item-ball script for every ball (callnative GetItemBallIdAndAmountFromTemplate; finditem VAR_RESULT VAR_0x8009, as lib/guide.lua reads it): the item is the object's own trainerRange_berryTreeId, the u16 at +14 of its template.
---@param mem table memory reader
---@return integer[] addrs
---@return integer[] groups 1 for a ball, 2 for a hidden item
function M.item_addrs(mem)
  local out, grp, seen = {}, {}, {}
  local function u16(a) return mem.read8(a) | mem.read8(a + 1) << 8 end
  local function pk_ball(s)
    return mem.read8(s) == 0x23 and mem.read8(s + 5) == 0x1A and u16(s + 6) == 0x8000 and u16(s + 8) == 0x800D
      and mem.read8(s + 10) == 0x1A and u16(s + 11) == 0x8001 and u16(s + 13) == 0x8009 and mem.read8(s + 15) == 0x09 and mem.read8(s + 16) == 1
  end
  local function add(a, g) if not seen[a] then seen[a] = true; out[#out + 1] = a; grp[#grp + 1] = g end end
  local groups = {}
  -- CFRU hacks keep each group's pointer XOR a key (MAP_GROUPS_KEY, lib/invite.lua group_list reads them the same way); 0 elsewhere
  local gkey = KC.MAP_GROUPS_KEY or 0
  for g = 0, MAP_GROUP_COUNT - 1 do groups[g] = mem.read32(M.MAP_GROUPS + g * 4) ~ gkey end
  groups[MAP_GROUP_COUNT] = M.MAP_GROUPS
  for g = 0, MAP_GROUP_COUNT - 1 do
    -- the lists are back to back on the vanilla games (a list ends where the next begins); a list the next one does not follow (Radical
    -- Red moved groups 1 and 2 elsewhere) ends at its first pointer out of the ROM, 256 maps at most (lib/guide.lua's bound).
    -- Without this bound a list would read past its end through open bus, and the list would change between two walks.
    local list, nxt = groups[g], groups[g + 1]
    local back = nxt > list and nxt - list <= 256 * 4
    for m = 0, (back and (nxt - list) // 4 or 256) - 1 do
      local hdr = mem.read32(list + m * 4)
      if not in_rom(hdr) then break end
      local ev = mem.read32(hdr + 4)
      if in_rom(ev) then
        local objs, bgs = mem.read32(ev + 4), mem.read32(ev + 16)
        for i = 0, in_rom(objs) and mem.read8(ev) - 1 or -1 do
          local o = objs + i * 24
          local s = mem.read32(o + 16)
          if PK then
            if mem.read8(o + 1) == ITEM_BALL_GFX and in_rom(s) and pk_ball(s) then add(o + 14, 1) end
          elseif mem.read8(o + 1) == ITEM_BALL_GFX and in_rom(s) and mem.read8(s) == 0x1A and u16(s + 1) == 0x8000
            and mem.read8(s + 5) == 0x1A and u16(s + 6) == 0x8001 and mem.read8(s + 10) == 0x09 and mem.read8(s + 11) == 1 then
            add(s + 3, 1)
          end
        end
        for i = 0, in_rom(bgs) and mem.read8(ev + 3) - 1 or -1 do
          local b = bgs + i * 12
          if mem.read8(b + 5) == 7 then add(b + 8, 2) end
        end
      end
    end
  end
  -- the held item (+6 of a party Pokémon, 8 bytes a Pokémon, 16 with custom moves) of every party whose flags (partyFlags bit 1)
  -- say it carries one, each party once: group 3, after the items on the ground (the table of the ground items keeps its places).
  -- Emerald's blocks hold 1024 of these halfwords in all; the rest of a game's list is cut at that.
  if not PK then
    local seen_party = {}
    for i = 0, TRAINER_COUNT - 1 do
      local t = TRAINERS + i * T_BYTES
      local size, party, flags = mem.read8(t + T_N), mem.read32(t + T_PARTY), mem.read8(t)
      if flags & 2 == 2 and size >= 1 and size <= 6 and in_rom(party) and not seen_party[party] then
        seen_party[party] = true
        local stride = flags & 1 == 1 and 16 or 8
        local pool = POOL_AT and mem.read8(t + POOL_AT) or 0
        if pool > size and pool <= 16 then size = pool end
        for k = 0, size - 1 do
          if #out >= M.ITEM_LIST_MAX then break end
          add(party + k * stride + 6, 3)
        end
      end
    end
  end
  return out, grp
end

-- the held-item pool: every item with a hold effect (struct Item's holdEffect, byte +18) that is not a key item or an HM.
-- The effects are the game's own data, so the pool is the same on both hosts and needs no list of item ids.
M.HOLD_AT = KC.ITEM_HOLD_AT or 18
--- The item ids that can be given as a held item.
---@param mem table memory reader: { read8, read16, read32 } over absolute addresses
---@return integer[]
function M.held_pool(mem)
  local out = {}
  local key = KC.POCKET_KEY_ITEMS or KEY_POCKET -- the game's own key-item pocket (FireRed's is 2; 5 is its berry pouch)
  for item = 1, ITEM_MAX do
    local a = ITEMS + item * ITEM_BYTES
    if mem.read8(a + M.HOLD_AT) ~= 0 and mem.read8(a + POCKET_AT) ~= key and not (item >= HM01 and item <= HM01 + 7) then
      out[#out + 1] = item
    end
  end
  return out
end

-- ---- the PRNG ----------------------------------------------------------------------------------------------------------

-- xorshift32 from a hash of (seed, table): R(n) is 0..n-1
local function rng(seed, salt)
  local x = (seed * 0x9E3779B1 + salt * 0x85EBCA77 + 0x165667B1) & 0xFFFFFFFF
  x = ((x ~ (x >> 16)) * 0x45D9F3B) & 0xFFFFFFFF
  x = ((x ~ (x >> 16)) * 0x45D9F3B) & 0xFFFFFFFF
  x = x ~ (x >> 16)
  if x == 0 then x = 0x6D2B79F5 end
  return function(n)
    x = x ~ ((x << 13) & 0xFFFFFFFF)
    x = x ~ (x >> 17)
    x = x ~ ((x << 5) & 0xFFFFFFFF)
    return x % n
  end
end
M.rng = rng

local function pick(R, list) return list[R(#list) + 1] end
local function copy(t) local o = {} for i = 1, #t do o[i] = t[i] end return o end

-- ---- the rules -------------------------------------------------------------------------------------------------------

--- True when option `k` is set in the rules `r` and not "off".
---@param r table rules
---@param k string option key
---@return boolean
function M.on(r, k) return r[k] ~= nil and r[k] ~= "off" end
-- A hack with a randomizer of its own (RX.ours: Radical Red) runs the mod's only when the rules ask for it
-- (rnd_ours "on"; one randomizer active at a time: M.one_active turns the hack's off meanwhile). Off, every option is off here.
M.GATED = CF ~= nil and RX.ours == true
--- The rules as this game applies them: on CFRU's tables an absent option (M.ABSENT) is off, and on a gated game every option is off
--- unless rnd_ours is on. Every other game's rules are returned as they are.
---@param r table rules
---@return table rules as this game applies them
function M.effective(r)
  if not CF then return r end
  local o = {}
  for k, v in pairs(r) do o[k] = v end
  for k in pairs(M.ABSENT) do if IS_PICK[k] then o[k] = 0 else o[k] = "off" end end
  if M.GATED and r.rnd_ours ~= "on" then for _, k in ipairs(M.KEYS) do o[k] = "off" end end
  return o
end
--- True when at least one randomizer option is on in the rules `r`.
---@param r table rules
---@return boolean
function M.any(r)
  r = M.effective(r)
  for _, k in ipairs(M.KEYS) do if (not M.MODIFIERS[k] or M.HOSTS[k]) and M.on(r, k) then return true end end
  return false
end
local function choice(r)
  local t, any = {}, false
  for i, k in ipairs(M.PICKS) do
    local n = math.tointeger(r[k]) or 0
    if n < 0 or n > NATIONAL_MAX then n = 0 end
    t[i], any = n, any or n ~= 0
  end
  return any and t or nil
end
--- The chosen starters in force as { box 1, box 2, box 3 } (0 = empty), or nil when every box is empty.
---@param r table rules
---@return integer[]?
function M.picked(r) return choice(M.effective(r)) end
--- True when there is something to plan: a randomizer option or a chosen starter.
---@param r table rules
---@return boolean
function M.plans(r) return M.any(r) or M.picked(r) ~= nil end
-- The options that can hand the player a species from outside the region's own Pokedex (the trainers' ones never do)
local OUTSIDE = { "rnd_wild", "rnd_starters", "rnd_evos", "rnd_trades", "rnd_statics" }
--- True when the randomizer or a chosen starter can give the player a species from outside the region: lib/gamerules.lua then turns the
--- National Pokedex on, with the player's own setting left as it is.
---@param r table rules
---@return boolean
function M.outside(r)
  local e = M.effective(r)
  for _, k in ipairs(OUTSIDE) do if M.on(e, k) then return true end end
  return M.picked(r) ~= nil
end
--- The seed in force: the explicit seed, else the room seed, else 0.
---@param r table rules
---@return integer
function M.seed(r) return (r.rnd_seed or 0) ~= 0 and r.rnd_seed or (r.rnd_room or 0) end
--- True when `k` is a randomizer rule key.
---@param k string
---@return boolean
function M.is_key(k) return k == "rnd_seed" or k == "rnd_room" or M.VALUES[k] ~= nil or IS_PICK[k] == true end

--- what the plan depends on
---@param r table rules
---@return string
function M.signature(r)
  r = M.effective(r)
  local t = { tostring(M.seed(r)) }
  for _, k in ipairs(M.KEYS) do t[#t + 1] = tostring(r[k]) end
  local picks = choice(r)
  if picks then t[#t + 1] = "p:" .. table.concat(picks, ",") end
  return table.concat(t, ",")
end

-- this game's species of a national number; an unknown one is an empty box
local function internal(n, mem)
  if n == 0 then return nil end
  if PK then return valid(n) and n or nil end
  for s = 1, SPECIES - 1 do
    if valid(s) and mem.read16(NATDEX + (s - 1) * 2) == n then return s end
  end
end

-- ---- the plan --------------------------------------------------------------------------------------------------------

-- rnd_evolved: the level a trainer's Pokémon needs for each kind of gEvolutionTable method (pret EVO_*). The level methods
-- take the table's own parameter; the others need something a trainer's Pokémon has no level for, so each kind counts as one level.
-- A method not listed is never followed (14: the Shedinja Nincada leaves behind).
local LEVEL_METHODS = { [4] = true, [8] = true, [9] = true, [10] = true, [11] = true, [12] = true, [13] = true }
M.EVOLVE_AT = {
  [1] = 25, [2] = 25, [3] = 25, -- friendship (any time, by day, by night)
  [5] = 37, [6] = 37,           -- trade, trade holding an item (the level trade_evo asks in lib/tweaks.lua)
  [7] = 32,                     -- an item used on it (the stones)
  [15] = 30,                    -- beauty
}

local ABILITIES = {} -- 1-77 but Wonder Guard (25) and Cacophony (76, unused)
for a = 1, 77 do if a ~= 25 and a ~= 76 then ABILITIES[#ABILITIES + 1] = a end end
local TYPES = {}
for t = 0, 17 do if t ~= 9 then TYPES[#TYPES + 1] = t end end
if PK then TYPES = PK.types end -- 1.9.2: TYPE_NONE first, and Fairy
if CF then TYPES, ABILITIES = CF.types, CF.abilities end -- CFRU: Fairy is 23; the abilities the species hold, but the banned ones

-- Fewer than 5 candidates even at the widest band: ok still holds (a zone keeps its type, the 1:1 map stays 1:1).
-- c: the fitting species of the widest band; when it is empty, every fitting one of the pool.
local function fitting(c, ok)
  if #c > 0 then return c end
  for _, s in ipairs(POOL) do if ok(s) then c[#c + 1] = s end end
  return #c > 0 and c or POOL
end
--- r: the rules in force; get(key) -> the originals of that table and their groups (lib/tweaks.lua); mem: the rest of the ROM
--- (move power and type, item pockets), which nothing here changes. Returns { [key] = the new values, as many as the originals }.
---@param r table rules in force
---@param get fun(key: string): integer[]?, integer[]? originals of a table and their groups
---@param mem table memory reader
---@return table plan { [key] = new values }
function M.plan(r, get, mem)
  r = M.effective(r)
  local P, seed = {}, M.seed(r)
  local stats = get("rnd_stats")
  local types = get("rnd_types")
  local evo, evo_from = get("rnd_evos")
  local BST = {}
  for s = 0, SPECIES - 1 do
    local t = 0
    for j = 1, 6 do t = t + stats[s * 6 + j] end
    BST[s] = t
  end
  -- A row with stats and no national number (CF.holes) is no species: left as it is, never drawn
  if CF and CF.holes then for _, s in ipairs(CF.holes) do BST[s] = 0 end end
  local POOL = POOL
  if PK then -- the species this game has (a base stat total), without its legendary and mythical ones (the flags) and Shedinja
    POOL = {}
    for s = 1, SPECIES - 1 do
      if BST[s] > 0 and s ~= PK.shedinja and mem.read32(INFO + s * INFO_BYTES + PK.info.flags) & PK.info.legend == 0 then POOL[#POOL + 1] = s end
    end
  end
  -- 1.9.2: a national id this game has no data for (a total of 0) is left as it is, as a form after the national ones is
  local valid = (PK or CF) and function(s) return valid(s) and BST[s] > 0 end or valid
  -- evolution lines, from the original evolutions
  local parent = {}
  for i = 1, #evo do if parent[evo[i]] == nil then parent[evo[i]] = evo_from[i] end end
  local function root(s)
    for _ = 1, 4 do
      if parent[s] == nil then break end
      s = parent[s]
    end
    return s
  end
  -- ok (optional): a test every candidate must pass (the zone type and 1:1 map); without it the draws are the ones of
  local function near(R, b, not_this, ok)
    local c
    for pct = 10, 100, 10 do
      c = {}
      for _, s in ipairs(POOL) do
        if s ~= not_this and math.abs(BST[s] - b) * 100 <= b * pct and (not ok or ok(s)) then c[#c + 1] = s end
      end
      if #c >= 5 then return pick(R, c) end
    end
    if ok then return pick(R, fitting(c, ok)) end
    return pick(R, POOL)
  end
  local function per_line(variant, s) return variant == "family" and root(s) or s end

  if M.on(r, "rnd_types") then -- types
    local R, t, drawn = rng(seed, 17), copy(types), {}
    for s = 0, SPECIES - 1 do
      if valid(s) then
        local key = per_line(r.rnd_types, s)
        local d = drawn[key]
        if not d then
          local a, b = pick(R, TYPES), nil
          repeat b = pick(R, TYPES) until b ~= a
          d = { a, b }; drawn[key] = d
        end
        t[s * 2 + 1] = d[1]
        t[s * 2 + 2] = types[s * 2 + 1] == types[s * 2 + 2] and d[1] or d[2]
      end
    end
    P.rnd_types = t
  end
  local tin = P.rnd_types or types

  if M.on(r, "rnd_abilities") then -- abilities
    local ab = get("rnd_abilities")
    local R, t, drawn = rng(seed, 16), copy(ab), {}
    for s = 0, SPECIES - 1 do
      if valid(s) and ab[s * 2 + 1] ~= 0 then
        local key = per_line(r.rnd_abilities, s)
        local d = drawn[key]
        if not d then
          local a, b = pick(R, ABILITIES), nil
          repeat b = pick(R, ABILITIES) until b ~= a
          d = { a, b }; drawn[key] = d
        end
        t[s * 2 + 1] = d[1]
        t[s * 2 + 2] = ab[s * 2 + 2] ~= 0 and d[2] or 0
      end
    end
    P.rnd_abilities = t
  end

  if M.on(r, "rnd_stats") then -- base stats
    local R, t, perm = rng(seed, 21), copy(stats), {}
    for s = 0, SPECIES - 1 do
      if valid(s) then
        local base = s * 6
        if r.rnd_stats == "shuffle" then
          local key = root(s)
          local p = perm[key]
          if not p then
            p = { 1, 2, 3, 4, 5, 6 }
            for i = 6, 2, -1 do
              local j = R(i) + 1
              p[i], p[j] = p[j], p[i]
            end
            perm[key] = p
          end
          for j = 1, 6 do t[base + j] = stats[base + p[j]] end
        else
          local w, sum = {}, 0
          for j = 1, 6 do w[j] = R(100) + 1; sum = sum + w[j] end
          local spare = math.max(0, BST[s] - 60)
          local left = BST[s]
          for j = 1, 6 do
            t[base + j] = math.min(255, 10 + spare * w[j] // sum)
            left = left - t[base + j]
          end
          for _ = 1, 1530 do -- what rounding and the 255 cap left out, a point at a time: the same total
            if left <= 0 then break end
            for j = 1, 6 do
              if left > 0 and t[base + j] < 255 then t[base + j] = t[base + j] + 1; left = left - 1 end
            end
          end
        end
      end
    end
    P.rnd_stats = t
  end

  if M.on(r, "rnd_evos") then -- evolutions (Nincada's two, Ninjask and the Shedinja it leaves, stay)
    local R, t = rng(seed, 20), copy(evo)
    -- The evolution variants, on the originals' lines: a target shares a type with what evolves into it (rnd_evo_type), has as many stages
    -- left after it as the original target had (rnd_evo_stages: the line keeps its length), is never the original target (rnd_evo_change)
    local want_type, want_stages, want_change = M.on(r, "rnd_evo_type"), M.on(r, "rnd_evo_stages"), M.on(r, "rnd_evo_change")
    local depth, kids = {}, {}
    for i = 1, #evo do
      kids[evo_from[i]] = kids[evo_from[i]] or {}
      kids[evo_from[i]][#kids[evo_from[i]] + 1] = evo[i]
    end
    local function stages_after(s, guard)
      if depth[s] then return depth[s] end
      local d = 0
      if guard < 6 then for _, k in ipairs(kids[s] or {}) do d = math.max(d, 1 + stages_after(k, guard + 1)) end end
      depth[s] = d
      return d
    end
    for i = 1, #evo do
      if evo_from[i] ~= NINCADA and valid(evo[i]) then
        if not (want_type or want_stages or want_change) then
          t[i] = near(R, BST[evo[i]], evo_from[i])
        else
          local from, orig = evo_from[i], evo[i]
          local function shares(x) return tin[x * 2 + 1] == tin[from * 2 + 1] or tin[x * 2 + 1] == tin[from * 2 + 2]
            or tin[x * 2 + 2] == tin[from * 2 + 1] or tin[x * 2 + 2] == tin[from * 2 + 2] end
          local function fits(x, use_type, use_stages)
            if x == from or (want_change and x == orig) then return false end
            if use_type and want_type and not shares(x) then return false end
            if use_stages and want_stages and stages_after(x, 0) ~= stages_after(orig, 0) then return false end
            return true
          end
          local done
          -- the nearest base stat totals first; when too few fit, the type goes, then the stages (never the change)
          for _, level in ipairs({ { true, true }, { false, true }, { false, false } }) do
            for pct = 10, 100, 10 do
              local c = {}
              for _, x in ipairs(POOL) do
                if math.abs(BST[x] - BST[orig]) * 100 <= BST[orig] * pct and fits(x, level[1], level[2]) then c[#c + 1] = x end
              end
              if #c >= 5 then done = pick(R, c); break end
            end
            if done then break end
            local c = {}
            for _, x in ipairs(POOL) do if fits(x, level[1], level[2]) then c[#c + 1] = x end end
            if #c > 0 then done = pick(R, c); break end
          end
          t[i] = done or orig
        end
      end
    end
    P.rnd_evos = t
  end
  local first_evo = {}
  for i, target in ipairs(P.rnd_evos or evo) do
    if first_evo[evo_from[i]] == nil then first_evo[evo_from[i]] = target end
  end

  -- (gBattleMoves' power and type: a game with no address for it leaves the option off, M.ABSENT; 1.9.2: X.layout.moves, the u16
  -- type:5 category:2 power:9, every move below its count but those of no effect yet, EFFECT_PLACEHOLDER 0)
  local MV = has_x and X.layout and X.layout.moves
  -- The move rules run on the pret layouts only (not 1.9.2's): the banned moves, four damaging moves at the start, Metronome only
  local extra = M.MOVES and not PK and (M.on(r, "rnd_start_moves") or M.on(r, "rnd_ban_moves") or M.on(r, "rnd_metronome"))
  local banned = extra and M.on(r, "rnd_ban_moves") and M.BANNED_MOVES or {}
  if (M.on(r, "rnd_moves") and (M.MOVES or PK and MV)) or extra then -- no move twice in a list, the first one and those up to level 5
    -- deal damage (a starter at 5 knows one that hurts), the levels stay
    local lm, owner = get("rnd_moves")
    local all, dmg, typed, typed_dmg = {}, {}, {}, {}
    for _, ty in ipairs(TYPES) do typed[ty], typed_dmg[ty] = {}, {} end
    local power_of = {}
    local function move(m)
      if M.MOVES then return mem.read8(M.MOVES + m * 12 + 1), mem.read8(M.MOVES + m * 12 + 2), true end
      local a = MV.base + m * MV.bytes
      local w = mem.read16(a + MV.word)
      return w >> 7, w & 0x1F, mem.read16(a + MV.effect) ~= 0
    end
    for m = 1, M.MOVES and LAST_MOVE or MV.count - 1 do
      local power, ty, real = move(m)
      power_of[m] = power
      if m ~= STRUGGLE and real and not banned[m] then
        all[#all + 1] = m
        if typed[ty] then typed[ty][#typed[ty] + 1] = m end
        if power > 1 then
          dmg[#dmg + 1] = m
          if typed_dmg[ty] then typed_dmg[ty][#typed_dmg[ty] + 1] = m end
        end
      end
    end
    local t = copy(lm)
    if M.on(r, "rnd_moves") then
      local R, used = rng(seed, 18), {}
      for i = 1, #lm do
        local s = owner[i]
        local first = i == 1 or owner[i - 1] ~= s
        if first then used = {} end
        local level = PK and M.LEARN_LEVEL[i] or lm[i] >> 9
        local strong = first or level <= 5
        local list = strong and dmg or all
        if r.rnd_moves == "type" and R(2) == 0 then
          local l = (strong and typed_dmg or typed)[tin[s * 2 + 1 + R(2)]]
          if l and #l > 0 then list = l end
        end
        local m = pick(R, list)
        for _ = 1, 20 do
          if not used[m] then break end
          m = pick(R, list)
        end
        used[m] = true
        t[i] = PK and m or (lm[i] & 0xFE00) | m
      end
    end
    if extra and M.on(r, "rnd_metronome") then -- every move of every list is Metronome (levels stay; a Pokémon learns it once)
      for i = 1, #lm do t[i] = (lm[i] & 0xFE00) | M.METRONOME end
    elseif extra then
      -- the banned moves left in a list (the originals, when the move rules are off) become another move of the same type, damaging if the banned one dealt damage
      local RB, used = rng(seed, 307), {}
      for i = 1, #t do
        if i == 1 or owner[i - 1] ~= owner[i] then used = {} end
        local m = t[i] & 0x1FF
        if banned[m] then
          local _, ty = move(m)
          local list = (typed_dmg[ty] and #typed_dmg[ty] > 0) and typed_dmg[ty] or dmg
          local n = pick(RB, list)
          for _ = 1, 20 do
            if not used[n] then break end
            n = pick(RB, list)
          end
          t[i] = (t[i] & 0xFE00) | n
          m = n
        end
        used[m] = true
      end
      if M.on(r, "rnd_start_moves") then -- the first four entries of every list deal damage and are known at level 1; what else came by level 5
        -- waits for level 6, so a level 5 Pokémon holds the four (the list stays sorted: the levels of the rest only rise)
        local RS = rng(seed, 306)
        local i = 1
        while i <= #t do
          local j = i
          while j < #t and owner[j + 1] == owner[i] do j = j + 1 end
          local own, n, seen = owner[i], 0, {}
          for k = i, j do
            n = n + 1
            if n <= 4 then
              local m = t[k] & 0x1FF
              if not ((power_of[m] or 0) > 1 and not banned[m] and not seen[m]) then
                local l = typed_dmg[tin[own * 2 + 1 + RS(2)]]
                local list = l and #l > 0 and l or dmg
                m = pick(RS, list)
                for _ = 1, 20 do
                  if not seen[m] then break end
                  m = pick(RS, list)
                end
              end
              seen[m] = true
              t[k] = 1 << 9 | m
            elseif (t[k] >> 9) < 6 then
              t[k] = 6 << 9 | (t[k] & 0x1FF)
            end
          end
          i = j + 1
        end
      end
    end
    P.rnd_moves = t
  end

  if M.on(r, "rnd_tms") and M.TMHM then -- the bits of TM01-50 (bytes 0-6) and of the 30 tutor moves (8-11); HM bits as they are
    local tm = get("rnd_tms")
    local MASK = { [0] = 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x03, 0x00 }
    for k, m in ipairs(TUTOR_MASK) do MASK[7 + k] = m end
    local W = #MASK + 1
    local R, t = rng(seed, 19), copy(tm)
    for s = 0, SPECIES - 1 do
      if valid(s) then
        for k = 0, W - 1 do
          local i, mask = s * W + k + 1, MASK[k]
          local bits = r.rnd_tms == "full" and 0xFF or R(256)
          t[i] = (tm[i] & ~mask & 0xFF) | (bits & mask)
        end
      end
    end
    P.rnd_tms = t
  end

  -- the 50 TM moves shuffled among the TMs (stream 310); each TM's description goes with its move, and so does every species'
  -- compatibility bit (the TM-move draw when it is on, else the originals), so a Pokémon learns by TM the same moves as before
  local tmm = M.on(r, "rnd_tm_moves") and get("rnd_tm_moves") or {}
  if #tmm == 3 * M.TM_COUNT then
    local n, R, perm, t = M.TM_COUNT, rng(seed, 310), {}, {}
    for i = 1, n do perm[i] = i end
    for i = n, 2, -1 do local j = R(i) + 1; perm[i], perm[j] = perm[j], perm[i] end
    for i = 1, n do
      local k = perm[i]
      t[i], t[n + 2 * i - 1], t[n + 2 * i] = tmm[k], tmm[n + 2 * k - 1], tmm[n + 2 * k]
    end
    P.rnd_tm_moves = t
    if M.TMHM then
      local tm = P.rnd_tms or get("rnd_tms")
      local W, c = 8 + #TUTOR_MASK, copy(tm)
      for b = 1, #tm - W + 1, W do
        for i = 1, n do
          local k, j = perm[i] - 1, i - 1
          local bit = (tm[b + k // 8] >> (k % 8)) & 1
          c[b + j // 8] = (c[b + j // 8] & ~(1 << (j % 8)) & 0xFF) | (bit << (j % 8))
        end
      end
      P.rnd_tms = c
    end
  end

  local starters = by_slot(get("rnd_starters"))
  local rolled, picks, chosen = M.on(r, "rnd_starters"), M.picked(r), {}
  for i = 1, picks and #picks or 0 do chosen[i] = internal(picks[i], mem) end
  if rolled or next(chosen) then -- (three, or a hack's own screen's nine), never one twice
    local R, t, taken = rng(seed, 13), {}, {}
    local function place(i, s) t[i], taken[s] = s, true end
    local function first_own()
      for i = 1, #STARTER_TYPES do if not taken[starters[i]] then return starters[i] end end
    end
    for i = 1, #STARTER_TYPES do -- the filled boxes come first
      if chosen[i] and not taken[chosen[i]] then place(i, chosen[i]) end
    end
    for i, ty in ipairs(STARTER_TYPES) do
      if not t[i] then
        if chosen[i] then place(i, first_own()) -- a repeated box
        elseif not rolled then place(i, not taken[starters[i]] and starters[i] or first_own())
        else
          local c = {}
          if r.rnd_starters == "types" then
            for _, s in ipairs(POOL) do
              if root(s) == s and first_evo[s] and (tin[s * 2 + 1] == ty or tin[s * 2 + 2] == ty)
                and not taken[s] then c[#c + 1] = s end
            end
          end
          if #c == 0 then for _, s in ipairs(POOL) do if not taken[s] then c[#c + 1] = s end end end
          place(i, pick(R, c))
        end
      end
    end
    P.rnd_starters = {} -- one value per address (a starter can have several: M.STARTER_SLOT)
    for i, slot in ipairs(M.STARTER_SLOT) do P.rnd_starters[i] = t[slot] end
    starters = t
    if rolled then
      -- The third player's card in a trio room (lib/story.lua FOURTH) on a stream of its own: three first stages, none of
      -- the starters above (the other streams draw what they drew before)
      local RF, f = rng(seed, 313), {}
      for _ = 1, 3 do
        local c = {}
        for _, s in ipairs(POOL) do if root(s) == s and not taken[s] then c[#c + 1] = s end end
        if #c == 0 then for _, s in ipairs(POOL) do if not taken[s] then c[#c + 1] = s end end end
        f[#f + 1] = pick(RF, c)
        taken[f[#f]] = true
      end
      P.rnd_fourth = f
    end
  end
  local sin = starters

  if M.STARTER_TEXTS and P.rnd_starters then -- the game's own texts name the new ones
    local ok, was = pcall(get, "rnd_starter_texts") -- (no such row in a plan over made-up originals)
    if ok then
      P.rnd_starter_texts = starter_texts(was, by_slot(get("rnd_starters")), starters, types, P.rnd_types or types, mem)
    end
  end

  if M.on(r, "rnd_wild") then -- Wild Pokémon (including scaled, styles and legendaries)
    local ws, tbl = get("rnd_wild")
    local R, t = rng(seed, 12), copy(ws)
    local mode, style, keep_legend = r.rnd_wild, r.rnd_wild_style or "off", r.rnd_legend == "on"
    local top = {} -- scaled: the highest original level of each table (by the table's address), from the originals of wild_level
    if mode == "scaled" then
      local okl, lv, lg = pcall(get, "wild_level")
      if okl and lv then for i = 1, #lv do top[lg[i]] = math.max(top[lg[i]] or 0, lv[i]) end
      else
        -- a game that lacks wild_level (data/<rom>/tweaks.lua off) has no such row; nothing writes its levels, so the
        -- max level byte just before each species is the original (without this, scaled was the plain draw there)
        local wa, wg = M.wild_addrs(mem)
        for i, a in ipairs(wa) do top[wg[i]] = math.max(top[wg[i]] or 0, mem.read8(a - 1)) end
      end
    end
    -- a legendary: by the game's own flags on 1.9.2, else the list above; Shedinja never counts as one
    local function is_legend(s)
      if PK then return s ~= PK.shedinja and mem.read32(INFO + s * INFO_BYTES + PK.info.flags) & PK.info.legend ~= 0 end
      return LEGEND[s] == true and s ~= 303
    end
    local LEGENDS = {}
    if keep_legend then for s = 1, SPECIES - 1 do if valid(s) and is_legend(s) then LEGENDS[#LEGENDS + 1] = s end end end
    -- scaled: the species of the table's level band, widening it (the floor first, then the ceiling) while fewer than 5 fit
    local function banded(R2, h, ok)
      local hi, c = M.wild_top(h), nil
      for k = 0, 5 do
        local lo, up = M.wild_floor(h) * (5 - k) // 5, hi * (5 + k) // 5
        c = {}
        for _, s in ipairs(POOL) do if BST[s] >= lo and BST[s] <= up and (not ok or ok(s)) then c[#c + 1] = s end end
        if #c >= 5 then return pick(R2, c) end
      end
      if ok then return pick(R2, fitting(c, ok)) end
      return pick(R2, POOL)
    end
    -- the new species for the original s of a table whose highest level is h; ok: the zone's type and the 1:1 map's "not taken"
    local function choose(s, h, ok)
      if keep_legend and #LEGENDS > 0 and is_legend(s) then
        local c = {}
        for _, l in ipairs(LEGENDS) do if not ok or ok(l, true) then c[#c + 1] = l end end
        return pick(R, #c > 0 and c or LEGENDS)
      end
      local f = ok and function(x) return ok(x, false) end
      if mode == "scaled" and h then return banded(R, h, f) end
      if mode == "similar" then return near(R, BST[s], nil, f) end
      if not f then return pick(R, POOL) end
      local c = {}
      for _, x in ipairs(POOL) do if f(x) then c[#c + 1] = x end end
      return pick(R, #c > 0 and c or POOL)
    end
    -- the ok of the "global" style: one new species per original in the whole game, never twice
    local function never_twice(taken)
      return function(x) return not taken[x] end
    end

    if style == "global" then -- a 1:1 map: the same species becomes the same new one in every table, and no two become one
      local order, low, seen = {}, {}, {}
      for i = 1, #ws do
        local s, h = ws[i], top[tbl[i]]
        if valid(s) then
          if not seen[s] then seen[s] = true; order[#order + 1] = s end
          if h and (low[s] == nil or h < low[s]) then low[s] = h end
        end
      end
      local map, taken = {}, {}
      for _, s in ipairs(order) do
        map[s] = choose(s, low[s], never_twice(taken))
        taken[map[s]] = true
      end
      for i = 1, #ws do if valid(ws[i]) then t[i] = map[ws[i]] end end
    else
      -- per table, the same species of one table becomes the same new one (the original behaviour); entries: one per (table, species)
      local entries, maps, map, zone, ztype = {}, {}, {}, nil, {}
      local RZ = rng(seed, 302)
      local bytype, ztypes = {}, {}
      if style == "zone_type" then
        zone = M.wild_zone(mem)
        for _, ty in ipairs(TYPES) do
          bytype[ty] = 0
          for _, s in ipairs(POOL) do if tin[s * 2 + 1] == ty or tin[s * 2 + 2] == ty then bytype[ty] = bytype[ty] + 1 end end
          if bytype[ty] >= 6 then ztypes[#ztypes + 1] = ty end
        end
        if #ztypes == 0 then zone = nil end
      end
      for i = 1, #ws do
        if i == 1 or tbl[i] ~= tbl[i - 1] then map = {} end
        local s = ws[i]
        if valid(s) then
          if not map[s] then
            local ok
            if zone then
              local z = zone[tbl[i]] or tbl[i]
              if ztype[z] == nil then ztype[z] = pick(RZ, ztypes) end
              local ty = ztype[z]
              ok = function(x, legend) return legend or tin[x * 2 + 1] == ty or tin[x * 2 + 2] == ty end
            end
            map[s] = { s = s, n = choose(s, top[tbl[i]], ok), h = top[tbl[i]] }
            entries[#entries + 1] = map[s]
          end
          t[i] = map[s].n
          maps[#maps + 1] = { i, map[s] }
        end
      end
      if style == "all" then -- every species of the pool at least once: a species no slot got takes the place of a repeated one
        local count = {}
        for _, e in ipairs(entries) do count[e.n] = (count[e.n] or 0) + 1 end
        local RA = rng(seed, 303)
        for _, m in ipairs(POOL) do
          if not count[m] then
            local c, fit = {}, {}
            for _, e in ipairs(entries) do
              if count[e.n] > 1 and not (keep_legend and is_legend(e.s)) then
                c[#c + 1] = e
                if mode ~= "scaled" or not e.h or (BST[m] >= M.wild_floor(e.h) and BST[m] <= M.wild_top(e.h)) then fit[#fit + 1] = e end
              end
            end
            local list = #fit > 0 and fit or c
            if #list == 0 then break end -- more species than slots: the rest stay out
            local e = pick(RA, list)
            count[e.n] = count[e.n] - 1
            e.n, count[m] = m, 1
          end
        end
        for _, w in ipairs(maps) do t[w[1]] = w[2].n end
      end
    end
    P.rnd_wild = t
  end

  local evolve = not (PK or CF) and M.EVO and M.on(r, "rnd_evolved")
  local restage = M.on(r, "rnd_trainers") or rolled or M.on(r, "rnd_leaders") or next(chosen) ~= nil
  if restage or evolve then -- the rival's starter line follows the three starters
    local ts, owner = get("rnd_trainers")
    local R, t = rng(seed, 14), copy(ts)
    -- a leader, an Elite Four member or the Champion (lua/data/trainer_cats.lua `person`) keeps one type for the whole party;
    -- every id of one person shares it. Drawn on streams of their own (304), so no other trainer's draw moves.
    local person, theme, RL, by_type, ttypes, party_seen = nil, {}, nil, {}, {}, {}
    if M.on(r, "rnd_leaders") and not PK then
      local cats = package.loaded["data.trainer_cats"]
      if type(cats) ~= "table" then cats = CATS end
      person = type(cats) == "table" and cats.person or nil
      RL = rng(seed, 304)
      for _, ty in ipairs(TYPES) do
        by_type[ty] = {}
        for _, x in ipairs(POOL) do if tin[x * 2 + 1] == ty or tin[x * 2 + 2] == ty then by_type[ty][#by_type[ty] + 1] = x end end
        if #by_type[ty] >= 6 then ttypes[#ttypes + 1] = ty end
      end
      if #ttypes == 0 then person = nil end
    end
    -- rnd_evolved: after the species is chosen, by the game's own level (never the one trainer_level or level_scale write) and
    -- the evolution table in force. Branched lines draw on a stream of their own (320), so no other draw moves.
    local forms, levels, RE = {}, nil, nil
    if evolve then
      local ok, lv = pcall(get, "trainer_level")
      if ok and lv and #lv == #ts then levels = lv
      else -- a game without that row: nothing writes its levels, the byte two before each species is the original
        levels = {}
        for i, a in ipairs((M.trainer_addrs(mem))) do levels[i] = mem.read8(a - 2) end
      end
      RE = rng(seed, 320)
      -- the k-th target of a species in the list is its k-th entry in use (the entries trade_evo adds come after the game's own)
      local targets, at = P.rnd_evos or evo, {}
      for i = 1, #evo do
        local from = evo_from[i]
        local e = at[from] or 0
        while e < 4 and mem.read16(M.EVO + from * 40 + e * 8) == 0 do e = e + 1 end
        local a = M.EVO + from * 40 + e * 8
        at[from] = e + 1
        forms[from] = forms[from] or {}
        local method = mem.read16(a)
        local need = M.EVOLVE_AT[method]
        if LEVEL_METHODS[method] then need = mem.read16(a + 2) end
        if need then forms[from][#forms[from] + 1] = { to = targets[i], need = need } end
      end
    end
    -- s as far as `level` takes it: at most two steps, no species twice (random evolutions loop); a leader's type is kept
    local function evolved(s, level, ty)
      local full = tonumber(r.rnd_evolved)
      local seen = { [s] = true }
      for _ = 1, 2 do
        local keep = ty and (tin[s * 2 + 1] == ty or tin[s * 2 + 2] == ty)
        local c = {}
        for _, f in ipairs(forms[s] or {}) do
          local to = f.to
          if (level >= f.need or (full and level >= full)) and not seen[to] and valid(to)
            and (not keep or tin[to * 2 + 1] == ty or tin[to * 2 + 2] == ty) then c[#c + 1] = to end
        end
        if #c == 0 then break end
        s = #c == 1 and c[1] or pick(RE, c)
        seen[s] = true
      end
      return s
    end
    for i = 1, #ts do
      local s = ts[i]
      local slot, stage
      if not RIVAL then
        if s >= 277 and s <= 285 then slot, stage = (s - 277) // 3 + 1, (s - 277) % 3 end -- Brendan's and May's starters
      elseif RIVAL.slots[s] and RIVAL.classes[mem.read8(TRAINERS + owner[i] * T_BYTES + T_CLASS)] then -- the rival's lines (trainerClass)
        slot, stage = RIVAL.slots[s], RIVAL.stage and RIVAL.stage[s] or (s - RIVAL.first) % 3
      end
      local who = person and not slot and valid(s) and person[owner[i]]
      if slot then
        if restage then -- its own staging: rnd_evolved never moves it
          local n = sin[slot]
          for _ = 1, stage do n = first_evo[n] or n end
          t[i] = n
        end
      elseif M.on(r, "rnd_trainers") and valid(s) then
        t[i] = r.rnd_trainers == "similar" and near(R, BST[s], nil) or pick(R, POOL)
      end
      if who then -- the themed party: the person's type, a species of it near the original's strength (total: any), none twice in a party
        if theme[who] == nil then theme[who] = pick(RL, ttypes) end
        local group = owner[i]
        if party_seen[group] == nil then party_seen[group] = {} end
        local list, n = by_type[theme[who]], nil
        for _ = 1, 12 do
          if r.rnd_trainers == "total" then
            n = pick(RL, list)
          else
            local c = {}
            for pct = 20, 100, 20 do
              c = {}
              for _, x in ipairs(list) do if math.abs(BST[x] - BST[s]) * 100 <= BST[s] * pct then c[#c + 1] = x end end
              if #c >= 3 then break end
            end
            n = pick(RL, #c > 0 and c or list)
          end
          if not party_seen[group][n] then break end
        end
        party_seen[group][n] = true
        t[i] = n
      end
      if evolve and not slot and valid(s) then t[i] = evolved(t[i], levels[i], who and theme[who]) end
    end
    P.rnd_trainers = t
  end

  if M.on(r, "rnd_items") or M.on(r, "rnd_held") then -- Held items (the group 3 of the list, never shuffled with the ground items)
    local it, kind = get("rnd_items")
    local t = copy(it)
    if M.on(r, "rnd_items") then -- a shuffle of what lies on the ground; key items and HMs stay where they are
      local idx, vals = {}, {}
      for i = 1, #it do
        local item = it[i]
        if item > 0 and item <= ITEM_MAX and not (item >= HM01 and item <= HM01 + 7) and mem.read8(ITEMS + item * ITEM_BYTES + POCKET_AT) ~= KEY_POCKET
          and kind[i] ~= 3 and (kind[i] == 1 or r.rnd_items == "hidden") then
          idx[#idx + 1] = i; vals[#vals + 1] = item
        end
      end
      local R = rng(seed, 22)
      for i = #vals, 2, -1 do
        local j = R(i) + 1
        vals[i], vals[j] = vals[j], vals[i]
      end
      for n, i in ipairs(idx) do t[i] = vals[n] end
    end
    if M.on(r, "rnd_held") then -- every held item of a trainer's Pokémon is drawn from the held-item pool
      local pool = M.held_pool(mem)
      local R = rng(seed, 305)
      if #pool > 0 then for i = 1, #it do if kind[i] == 3 then t[i] = pick(R, pool) end end end
    end
    P.rnd_items = t
  end

  if M.on(r, "rnd_trades") then -- what each NPC trade gives (given), and what it asks for as well (both)
    local tb = get("rnd_trades")
    local t = copy(tb)
    local RG, RQ = rng(seed, 308), rng(seed, 309) -- the given species and the requested one on streams of their own
    local F = M.TRADE_FIELDS
    -- what the run's wild Pokémon are (randomized or not): a request outside them could not be met. Such a one is drawn again on
    -- a stream of its own, so every other draw of a seed stays as it was. A game with no wild table here keeps the plain draw
    local RW, offered, wild = rng(seed, 390), {}, P.rnd_wild
    if not wild then
      local found, ws = pcall(get, "rnd_wild")
      wild = found and ws
    end
    for _, s in ipairs(wild or {}) do offered[s] = true end
    for base = 1, #tb - F + 1, F do
      local give, ask = tb[base + 11] | tb[base + 12] << 8, tb[base + 13] | tb[base + 14] << 8
      -- both draws are made for every trade, so "given" and "both" give the same Pokémon and only "both" changes the request
      local ng = valid(give) and near(RG, BST[give], nil) or give
      local nr = valid(ask) and near(RQ, BST[ask], ng) or ask
      if valid(ask) and not offered[nr] then
        local function ok(s) return offered[s] and s ~= ng end
        for _, s in ipairs(POOL) do
          if ok(s) then nr = near(RW, BST[ask], ng, ok); break end
        end
      end
      t[base + 11], t[base + 12] = ng & 0xFF, ng >> 8
      if r.rnd_trades == "both" then t[base + 13], t[base + 14] = nr & 0xFF, nr >> 8 end
      if ng ~= give and M.NAMES then -- the nickname is the new species' name (the original one names the old Pokémon)
        for i = 0, 10 do t[base + i] = mem.read8(M.NAMES + ng * 11 + i) end
      end
    end
    P.rnd_trades = t
  end

  -- one new species per entry of the ROM's statics list (stream 311), drawn for every entry in list order whatever the mode, so
  -- "gifts" and "all" give the same gifts. Never a species a player picks for themselves (lib/gifts.lua shares every other gift by its
  -- species) and never a legendary or Shedinja; a legendary static is replaced by a legendary when rnd_legend is on. A gift or an egg
  -- changes with "gifts" and "all", a static encounter only with "all".
  local sts, stg = {}, nil
  if M.on(r, "rnd_statics") then sts, stg = get("rnd_statics") end
  if #sts > 0 and M.STATICS then
    local R, t, new = rng(seed, 311), copy(sts), {}
    local own = {}
    for _, s in ipairs(syms.gifts and syms.gifts.own_choice or {}) do own[s] = true end
    local gift_pool, legends = {}, {}
    for _, s in ipairs(POOL) do if not own[s] then gift_pool[#gift_pool + 1] = s end end
    for s = 1, SPECIES - 1 do if valid(s) and LEGEND[s] and s ~= 303 and not own[s] then legends[#legends + 1] = s end end
    for gi, e in ipairs(M.STATICS) do
      local kind, was = e[1], e[2]
      local n = (r.rnd_legend == "on" and LEGEND[was] and was ~= 303 and #legends > 0) and pick(R, legends) or pick(R, gift_pool)
      if kind ~= M.STATIC_BATTLE or r.rnd_statics == "all" then new[gi] = n end
    end
    for i = 1, #sts do t[i] = new[stg[i]] or sts[i] end
    P.rnd_statics = t
  end

  -- every mart's list drawn from the shop pool (stream 312), list by list in the file's order, without a repeat inside a list.
  -- A Poké Ball or an evolution stone a mart sold stays where it was, so no mart that sold one stops selling it.
  local shp, shg = {}, nil
  if M.on(r, "rnd_shops") then shp, shg = get("rnd_shops") end
  if #shp > 0 then
    local R, t, pool = rng(seed, 312), copy(shp), M.shop_pool(mem)
    local stones = M.stones(mem)
    local function stays(it) return it == M.POKE_BALL or stones[it] end
    local i = 1
    while i <= #shp do
      local j = i
      while j < #shp and shg[j + 1] == shg[i] do j = j + 1 end
      local used, left = {}, {}
      for k = i, j do if stays(shp[k]) then used[shp[k]] = true end end
      -- FRLG: a TM mart stays a TM mart and no other mart gets a TM (M.TM_MART)
      local tm = nil
      if M.TM_MART then
        tm = true
        for k = i, j do if not M.shop_is_tm(mem, shp[k]) then tm = false end end
      end
      for _, it in ipairs(pool) do
        if not used[it] and (tm == nil or M.shop_is_tm(mem, it) == tm) then left[#left + 1] = it end
      end
      for k = i, j do
        if not stays(shp[k]) and #left > 0 then
          local n = R(#left) + 1
          t[k] = left[n]
          left[n] = left[#left]; left[#left] = nil
        end
      end
      i = j + 1
    end
    P.rnd_shops = t
  end
  return P
end

-- ---- the spoiler log -------------------------------------------------------------------------------------------------
-- A pure function of the rules, the plan and the originals: the same inputs give the same bytes on every host, so both players
-- can read the same text. r: the rules in force; P: the plan (M.plan's result); get(key) -> the originals and their groups (lib/tweaks.lua
-- T:_orig); species(id) -> the species' name (default "#id"). A table the plan does not hold is not listed. Lines end with "\n".
local TYPE_NAMES = { [0] = "Normal", "Fighting", "Flying", "Poison", "Ground", "Rock", "Bug", "Ghost", "Steel", "???", "Fire", "Water",
  "Grass", "Electric", "Psychic", "Ice", "Dragon", "Dark" }
if CF then TYPE_NAMES[23] = "Fairy" end -- CFRU's Fairy
M.LOG_TITLE = "Randomizer spoiler log"

--- Builds the spoiler log of a plan as a list of lines.
---@param r table rules in force
---@param P table the plan: { [key] = new values }
---@param get fun(key: string): integer[]?, integer[]? the originals of a table and their groups
---@param species? fun(s: integer): string species names (defaults to "#id")
---@return string[] lines
function M.log(r, P, get, species)
  species = species or function(s) return "#" .. s end
  local function nm(s) return s == 0 and "-" or species(s) end
  local out = { M.LOG_TITLE, "Seed " .. M.seed(r) }
  local function section(t) out[#out + 1] = ""; out[#out + 1] = t end
  if P.rnd_starters then
    section("Starters")
    local was, now = by_slot(get("rnd_starters")), by_slot(P.rnd_starters)
    for slot = 1, 3 do
      if now[slot] then out[#out + 1] = string.format("Starter %d: %s -> %s", slot, nm(was[slot] or 0), nm(now[slot])) end
    end
  end
  if P.rnd_trades then
    section("Trades")
    local was, now, F = get("rnd_trades"), P.rnd_trades, M.TRADE_FIELDS
    for base = 1, #now - F + 1, F do
      local function sp(t, o) return t[base + o] | t[base + o + 1] << 8 end
      out[#out + 1] = string.format("Trade %d: gives %s (was %s), wants %s (was %s)", (base - 1) // F + 1, nm(sp(now, 11)), nm(sp(was, 11)),
        nm(sp(now, 13)), nm(sp(was, 13)))
    end
  end
  if P.rnd_tm_moves then -- move numbers (the data name no move-name table)
    section("TM moves")
    local was = get("rnd_tm_moves")
    for i = 1, M.TM_COUNT do
      out[#out + 1] = string.format("TM%02d: move %d (was %d)", i, P.rnd_tm_moves[i], was[i])
    end
  end
  if P.rnd_statics then -- per entry of the ROM's statics list, its first site's value
    section("Gifts and static encounters")
    local was, grp = get("rnd_statics")
    local KIND = { [M.STATIC_GIFT] = "Gift", [M.STATIC_EGG] = "Egg", [M.STATIC_BATTLE] = "Static" }
    local done = {}
    for i, g in ipairs(grp or {}) do
      if not done[g] then
        done[g] = true
        local e = M.STATICS and M.STATICS[g]
        out[#out + 1] = string.format("%s: %s (was %s)", e and KIND[e[1]] or "?", nm(P.rnd_statics[i]), nm(was[i]))
      end
    end
  end
  if P.rnd_shops then -- per mart of the ROM's list, its item numbers (the data name no item-name table)
    section("Shops")
    local was, grp = get("rnd_shops")
    local n, now, old = 0, {}, {}
    for i = 1, #grp + 1 do
      if i > #grp or (i > 1 and grp[i] ~= grp[i - 1]) then
        n = n + 1
        out[#out + 1] = string.format("Shop %d: items %s (was %s)", n, table.concat(now, ", "), table.concat(old, ", "))
        now, old = {}, {}
      end
      if i <= #grp then now[#now + 1] = P.rnd_shops[i]; old[#old + 1] = was[i] end
    end
  end
  if P.rnd_wild then
    section("Wild Pokémon, by encounter table")
    local _, tbl = get("rnd_wild")
    local order, seen, list = {}, {}, {}
    for i, v in ipairs(P.rnd_wild) do
      local g = tbl[i]
      if not seen[g] then seen[g] = true; order[#order + 1] = g; list[g] = {} end
      list[g][#list[g] + 1] = nm(v)
    end
    for n, g in ipairs(order) do out[#out + 1] = string.format("Table %d: %s", n, table.concat(list[g], ", ")) end
  end
  if P.rnd_trainers then
    section("Trainers' parties, by trainer")
    local _, grp = get("rnd_trainers")
    local order, seen, list = {}, {}, {}
    for i, v in ipairs(P.rnd_trainers) do
      local g = grp[i]
      if not seen[g] then seen[g] = true; order[#order + 1] = g; list[g] = {} end
      list[g][#list[g] + 1] = nm(v)
    end
    for _, g in ipairs(order) do out[#out + 1] = string.format("Trainer %d: %s", g, table.concat(list[g], ", ")) end
  end
  if P.rnd_types then
    section("Types")
    local was = get("rnd_types")
    for s = 0, #P.rnd_types // 2 - 1 do
      local a, b, c, d = was[s * 2 + 1], was[s * 2 + 2], P.rnd_types[s * 2 + 1], P.rnd_types[s * 2 + 2]
      if a ~= c or b ~= d then
        local function ty(x, y) return (TYPE_NAMES[x] or ("#" .. x)) .. (x == y and "" or "/" .. (TYPE_NAMES[y] or ("#" .. y))) end
        out[#out + 1] = string.format("%s: %s -> %s", nm(s), ty(a, b), ty(c, d))
      end
    end
  end
  if P.rnd_evos then
    section("Evolutions")
    local was, from = get("rnd_evos")
    for i, v in ipairs(P.rnd_evos) do
      if was[i] ~= v then out[#out + 1] = string.format("%s evolves into %s (was %s)", nm(from[i]), nm(v), nm(was[i])) end
    end
  end
  return table.concat(out, "\n") .. "\n"
end

--- The log of a running game: tw is the client's lib/tweaks object (its plan and its originals), mem the game's memory; the names are
--- read from the ROM's species table in the game's charset. "" when no option is on or the game has no randomizer tables.
---@param tw table lib/tweaks.lua object
---@param r table rules
---@param mem table memory reader
---@return string
function M.log_text(tw, r, mem)
  if not M.any(r) then return "" end
  local trade, invite = require("lib.trade"), require("lib.invite")
  local names = {}
  local function species(s)
    if names[s] == nil then
      local bytes = {}
      if M.NAMES and s > 0 then for i = 0, 10 do bytes[#bytes + 1] = string.char(mem.read8(M.NAMES + s * 11 + i)) end end
      names[s] = invite.title(trade.untext(table.concat(bytes)))
    end
    return names[s]
  end
  return M.log(r, tw:_rnd_plan(r), function(key) return tw:_orig(key) end, species)
end

-- ---- the configuration in the save ---------------------------------------------------------------------------------
-- The solo home (Save:home(): SaveBlock1 + 0x3598 on Emerald) + 0x168, 24 bytes to the end of Emerald's 384 (the map of the home:
--. 's layout, "RND2": u32 "RND2", u16 room seed, u16 seed, 16 bytes of nibbles (the
-- index of M.SAVED[i]'s value in nibble i - 1, the low nibble of a byte first; 32 slots, 25 used, the rest 0). The old layout,
-- "RND1" (until): u32 "RND1", u16, u16, a byte per one of the first ten keys; a game started with it is still read (the
-- keys it does not carry are off) and is never rewritten once started. No magic: the game has no randomizer.

-- A game without the unused area (SB1_UNUSED false, lib/solo.lua) keeps no configuration: read() gives all off, write() does nothing.
local UNUSED = require("data.symbols").const.SB1_UNUSED
M.SAVE = UNUSED and 0x168 or nil -- from the home's base (Save:home())
local MAGIC1, MAGIC2 = 0x31444E52, 0x32444E52
local SLOTS = 32
M.SIZE = 8 + SLOTS // 2 -- 24: the whole record (RND1 is 18 of them)
assert(#M.SAVED <= SLOTS)
for _, k in ipairs(M.SAVED) do assert(#M.VALUES[k] <= 16, k) end
-- The chosen starters, a record of their own: u32 "STR1", three u16 national numbers. Without the magic the bytes there are
-- not ours (legacy data) and are left as they are.
M.PICK_SAVE = UNUSED and 0x100 or nil
local PICK_MAGIC, PICK_SIZE = "STR1", 10

local function pick_record(r)
  local t = choice(r)
  return t and PICK_MAGIC .. string.pack("<I2I2I2", t[1], t[2], t[3]) or ""
end

local function index(r, k)
  for i, v in ipairs(M.VALUES[k]) do if v == r[k] then return i - 1 end end
  return 0
end

--- Packs the rules `r` into the fixed-size record kept in the save.
---@param r table rules
---@return string
function M.encode(r)
  local nib = {}
  for i = 1, SLOTS // 2 do
    local lo, hi = M.SAVED[i * 2 - 1], M.SAVED[i * 2]
    nib[i] = string.char((lo and index(r, lo) or 0) | (hi and index(r, hi) or 0) << 4)
  end
  return string.pack("<I4I2I2", MAGIC2, r.rnd_room or 0, r.rnd_seed or 0) .. table.concat(nib) .. pick_record(r)
end

--- Encodes the configuration in the RND1 layout, kept for saves started with it; tests build one with it.
---@param r table rules
---@return string
function M.encode_v1(r)
  local t = { string.pack("<I4I2I2", MAGIC1, r.rnd_room or 0, r.rnd_seed or 0) }
  for i = 1, 10 do t[#t + 1] = string.char(index(r, M.SAVED[i])) end
  return table.concat(t)
end

--- Unpacks a record made by M.encode (or by the older layout); all options are off when the magic does not match.
---@param s string
---@return table rules
function M.decode(s)
  local out = { rnd_room = 0, rnd_seed = 0 }
  for _, k in ipairs(M.SAVED) do out[k] = "off" end
  for _, k in ipairs(M.PICKS) do out[k] = 0 end
  if #s >= M.SIZE + PICK_SIZE and s:sub(M.SIZE + 1, M.SIZE + 4) == PICK_MAGIC then
    local t = { string.unpack("<I2I2I2", s, M.SIZE + 5) }
    if math.max(t[1], t[2], t[3]) <= NATIONAL_MAX then
      for i, k in ipairs(M.PICKS) do out[k] = t[i] end
    end
  end
  local magic = #s >= 8 and string.unpack("<I4", s)
  local v1, v2 = magic == MAGIC1 and #s >= 18, magic == MAGIC2 and #s >= M.SIZE
  if not (v1 or v2) then return out end
  local room, seed = string.unpack("<I2I2", s, 5)
  out.rnd_room, out.rnd_seed = math.min(room, M.SEED_MAX), math.min(seed, M.SEED_MAX)
  for i, k in ipairs(M.SAVED) do
    local n
    if v1 then n = i <= 10 and s:byte(8 + i) or 0
    else n = s:byte(8 + (i + 1) // 2) >> ((i - 1) % 2 * 4) & 0xF end
    out[k] = M.VALUES[k][n + 1] or "off"
  end
  return out
end

--- The save's configuration (all off without one), or nil with no save loaded
---@param save table lib/save.lua object
---@return table rules
function M.read(save)
  local home = save:home()
  if not M.SAVE then return save:sb1() and M.decode("") or nil end
  return home and M.decode(save.mem.readRange(home + M.SAVE, M.SIZE) .. save.mem.readRange(home + M.PICK_SAVE, PICK_SIZE))
end

local function any_saved(r)
  for _, k in ipairs(M.SAVED) do if M.on(r, k) then return true end end
  return false
end

--- Before the game starts: keeps the configuration in force in the save (cleared when everything is off).
---@param save table lib/save.lua object
---@param r table rules
function M.write(save, r)
  local home = save:home()
  if not (home and M.SAVE) then return end
  local m = save.mem
  local function put(at, want)
    if m.readRange(at, #want) == want then return end
    for i = 1, #want do m.write8(at + i - 1, want:byte(i)) end
  end
  put(home + M.SAVE, any_saved(r) and M.encode(r):sub(1, M.SIZE) or string.rep("\0", M.SIZE))
  if M.ABSENT.starter_1 then return end
  local at, want = home + M.PICK_SAVE, pick_record(r)
  if want ~= "" then put(at, want)
  elseif m.readRange(at, #PICK_MAGIC) == PICK_MAGIC then put(at, string.rep("\0", PICK_SIZE)) end
end

-- The table walks above are pret's: its species ids, row sizes and party layouts. A game whose data say MON_PACKED (1.9.2: another
-- id for every species, rows of INFO_BYTES, packed Pokémon) changes nothing in the ROM until maps them: the settings
-- are kept in the save and shown, their effects are not applied (lib/coop.lua's off_here() says so)
-- A rebuilt game (MON_FLAT) has a randomizer of its own (SaveBlock2's mode bits and VAR_RANDOMIZED_SEED): the mod's stays off
-- there by choice, not for a missing address (M.OWN; lib/coop.lua's off_here() does not list it), until the orchestrator chooses
--
M.OWN = nil
M.EFFECTS = not (KC.MON_PACKED or KC.MON_FLAT) or PK ~= nil
if not M.EFFECTS then
  for _, name in ipairs({ "types_addrs", "abilities_addrs", "stats_addrs", "starter_addrs", "wild_addrs", "trainer_addrs",
                          "trainer_move_addrs", "learnset_addrs", "tm_addrs", "evo_addrs", "item_addrs" }) do
    M[name] = function() return {}, {} end
  end
end
-- CFRU: the tables the data list as absent are never walked (several of their pret names still hold FireRed's addresses)
if CF then
  for k, name in pairs({ rnd_moves = "learnset_addrs", rnd_tms = "tm_addrs", rnd_trades = "trade_addrs", rnd_tm_moves = "tm_move_addrs",
                         rnd_statics = "static_addrs", rnd_shops = "shop_addrs" }) do
    if M.ABSENT[k] then M[name] = function() return {}, {} end end
  end
end


-- The game's own randomizer state where the data name it (a rebuilt game: SaveBlock2's
-- mode bits at K.SB2_RND_MODES, the bits K.SB2_RND_MODES_MASK, and the seed var K.VAR_RND_SEED; nil on every other game). Its
-- per-Pokemon randomizers read only the mode bits, the species and the personality; its wild and starter species read the seed too
-- (the map's tier and the base species besides). The trainer ID is read by none, so two games randomize alike once both hold the
-- same bits and the same seed: the host's travel to the guest (lib/coop.lua _own_rnd_tick).
local OWN_AT, OWN_MASK, OWN_SEED = KC.SB2_RND_MODES, KC.SB2_RND_MODES_MASK, KC.VAR_RND_SEED
M.OWN_SYNC = (OWN_AT and OWN_MASK and OWN_SEED) and true or false
-- The game's own EXP rules travel the same way (the level-cap bits of the same halfword, K.SB2_LEVEL_CAPS_MASK, and
-- the options byte's Auto Exp Gain and evolutions bits at K.SB2_AUTO_EXP_GAIN): the pair battle's master gives the EXP for both
-- players' Pokemon, so both games hold the host's choice. 0 masks where the data name none (nothing written).
local CAP_MASK = KC.SB2_LEVEL_CAPS_MASK or 0
local OPT_AT = KC.SB2_AUTO_EXP_GAIN
local OPT_MASK = OPT_AT and ((KC.SB2_AUTO_EXP_GAIN_MASK or 0) | (KC.SB2_EVOLUTIONS_MASK or 0)) or 0
-- SaveBlock2, or nil: its pointer is trusted when it lies in the same 256 KiB RAM block as SaveBlock1's (lib/save.lua checks that one)
local function own_sb2(save)
  local sb1 = save:sb1()
  local p = sb1 and save.mem.read32(A.gSaveBlock2Ptr)
  return p and p ~= 0 and (p >> 18) == (sb1 >> 18) and p or nil
end
local function own_seed_idx() return OWN_SEED - require("lib.flagpolicy").VARS_START end
--- { m = the mode bits (masked), s = the seed } of this game, or nil (no such randomizer, or no save loaded)
---@param save table lib/save.lua object
---@return table? st
function M.own_read(save)
  if not M.OWN_SYNC then return nil end
  local sb2 = own_sb2(save)
  if not sb2 then return nil end
  local half = save.mem.read16(sb2 + OWN_AT)
  return { m = half & OWN_MASK, s = save:var(own_seed_idx()) or 0, c = half & CAP_MASK,
    o = OPT_MASK ~= 0 and (save.mem.read8(sb2 + OPT_AT) & OPT_MASK) or 0 }
end
--- Writes the mode bits (only the masked ones) and the seed of `st` into this game; true if something changed
---@param save table lib/save.lua object
---@param st table
---@return boolean changed
function M.own_write(save, st)
  local now = M.own_read(save)
  if not (now and st and st.m and st.s) then return false end
  local c, o = (st.c or now.c) & CAP_MASK, (st.o or now.o) & OPT_MASK
  if now.m == (st.m & OWN_MASK) and now.s == st.s and now.c == c and now.o == o then return false end
  local sb2 = own_sb2(save)
  local at, keep = sb2 + OWN_AT, ~(OWN_MASK | CAP_MASK) & 0xFFFF
  save.mem.write16(at, (save.mem.read16(at) & keep) | (st.m & OWN_MASK) | c)
  if OPT_MASK ~= 0 then save.mem.write8(sb2 + OPT_AT, (save.mem.read8(sb2 + OPT_AT) & ~OPT_MASK & 0xFF) | o) end
  save:write_var(own_seed_idx(), st.s & 0xFFFF)
  return true
end
--- The seed the host fixes for the room when its game has not drawn one yet (that game draws it lazily with Random() at the first wild encounter, modes on or off, or the first starter): any nonzero value, as the game's own draw would be.
---@return integer seed
function M.own_draw() return math.random(1, 0xFFFF) end

-- ---- a hack's own randomizer that follows the trainer ID -------------------------
-- CFRU's (TryRandomizeSpecies, reference only) builds every Pokémon from its species, its own flags and SaveBlock2's
-- trainer ID, not the timing: two games with the same flags and the same ID meet the same randomized world. The game's data
-- name the flags (data.symbols own_rnd, generated from tools/games/<id>.mjs ownRandomizer); without them TID_SYNC is false and
-- lib/coop.lua sends and writes nothing. State: { m = bit i - 1 for own_rnd.flags[i] on, id = the trainer ID (u32) }.
local OWN = syms.own_rnd
M.TID_SYNC = OWN ~= nil and OWN.tid == true and #(OWN.flags or {}) > 0
M.TID_FLAGS = M.TID_SYNC and OWN.flags or {}
M.SB2_TRAINER_ID = 0x0A -- u8[4]: not 4-aligned, so read and written byte by byte (a 32-bit write lands on +0x8)

--- Reads the trainer-ID-linked switches and the ID of this game, or nil when no game is loaded.
---@param save table lib/save.lua object
---@return table? st
function M.tid_read(save)
  if not save:sb1() then return nil end -- no game loaded (both blocks' pointers are set together)
  local sb2 = save.mem.read32(A.gSaveBlock2Ptr)
  local m = 0
  for i, f in ipairs(M.TID_FLAGS) do
    local v = save:flag(f)
    if v == nil then return nil end
    if v == 1 then m = m | (1 << (i - 1)) end
  end
  local id = 0
  for i = 3, 0, -1 do id = (id << 8) | save.mem.read8(sb2 + M.SB2_TRAINER_ID + i) end
  return { m = m, id = id }
end

--- Keeps one randomizer at a time. On a gated game (`M.GATED`) whose rules turn the mod's on (rnd_ours "on"), the hack's own flags are cleared.
---@param save table lib/save.lua object
---@param r table? rules
---@return integer cleared how many flags were on (0: nothing written)
function M.one_active(save, r)
  if not (M.GATED and M.TID_SYNC and r and r.rnd_ours == "on") then return 0 end
  local n = 0
  for _, f in ipairs(M.TID_FLAGS) do
    if save:flag(f) == 1 then save:write_flag(f, 0); n = n + 1 end
  end
  return n
end

--- Writes what differs from st (the flags, then the ID byte by byte); true when something changed
---@param save table lib/save.lua object
---@param st table
---@return boolean changed
function M.tid_write(save, st)
  local now = M.tid_read(save)
  if not now or (now.m == st.m and now.id == st.id) then return false end
  for i, f in ipairs(M.TID_FLAGS) do
    local v = (st.m >> (i - 1)) & 1
    if ((now.m >> (i - 1)) & 1) ~= v then save:write_flag(f, v) end
  end
  if now.id ~= st.id then
    local sb2 = save.mem.read32(A.gSaveBlock2Ptr)
    for i = 0, 3 do save.mem.write8(sb2 + M.SB2_TRAINER_ID + i, (st.id >> (8 * i)) & 0xFF) end
  end
  return true
end

-- ---- a hack's own difficulty mode that follows the host -------------------------
-- Radical Red keeps its modes (Min Grinding, Easy, Hardcore, Restricted) in flags, other CFRU games their difficulty in a flag and a var; none of
-- them travels with the story (the option flags are "own", the difficulty var has policy 0), so each player kept theirs and the master's decided
-- a pair battle. The game's data name them (data.symbols own_mode, generated from tools/games/<id>.mjs ownMode); without them MODE_SYNC
-- is false and lib/coop.lua sends and writes nothing. State: { m = bit i - 1 for own_mode.flags[i] on, v = { the own_mode.vars' values } }.
local MODE = syms.own_mode
M.MODE_SYNC = MODE ~= nil and (#(MODE.flags or {}) + #(MODE.vars or {})) > 0
M.MODE_FLAGS = M.MODE_SYNC and MODE.flags or {}
M.MODE_VARS = M.MODE_SYNC and MODE.vars or {}

--- Reads the game's own mode flags and vars, or nil when this game has none or no game is loaded.
---@param save table lib/save.lua object
---@return table? st { m = flag bits, v = var values }
function M.mode_read(save)
  if not M.MODE_SYNC or not save:sb1() then return nil end
  local m, v = 0, {}
  for i, f in ipairs(M.MODE_FLAGS) do
    local b = save:flag(f)
    if b == nil then return nil end
    if b == 1 then m = m | (1 << (i - 1)) end
  end
  local base = require("lib.flagpolicy").VARS_START
  for i, id in ipairs(M.MODE_VARS) do
    local x = save:var(id - base)
    if x == nil then return nil end
    v[i] = x
  end
  return { m = m, v = v }
end

--- true when st is a state mode_write can apply here: m an integer within the flags, v the right number of 16-bit values
---@param st table
---@return boolean
function M.mode_valid(st)
  if not (M.MODE_SYNC and type(st) == "table" and math.type(st.m) == "integer" and type(st.v) == "table") then return false end
  if st.m < 0 or st.m >= (1 << #M.MODE_FLAGS) or #st.v ~= #M.MODE_VARS then return false end
  for i = 1, #M.MODE_VARS do
    local x = st.v[i]
    if math.type(x) ~= "integer" or x < 0 or x > 0xFFFF then return false end
  end
  return true
end

--- Writes what differs from st; true when something changed
---@param save table lib/save.lua object
---@param st table
---@return boolean changed
function M.mode_write(save, st)
  local now = M.mode_read(save)
  if not now or not M.mode_valid(st) then return false end
  local base, changed = require("lib.flagpolicy").VARS_START, false
  for i, f in ipairs(M.MODE_FLAGS) do
    local b = (st.m >> (i - 1)) & 1
    if ((now.m >> (i - 1)) & 1) ~= b then save:write_flag(f, b); changed = true end
  end
  for i, id in ipairs(M.MODE_VARS) do
    if now.v[i] ~= st.v[i] then save:write_var(id - base, st.v[i]); changed = true end
  end
  return changed
end

--- True when two mode states hold the same flags and vars.
---@param a table
---@param b table
---@return boolean
function M.mode_equal(a, b)
  if a.m ~= b.m then return false end
  for i = 1, #M.MODE_VARS do if a.v[i] ~= b.v[i] then return false end end
  return true
end

-- ---- the game slot's own configuration of the hack ---------------------------
-- data/hackcfg.lua names, per hack, the WHOLE state each answer of its new-game difficulty question leaves (a superset of own_mode
-- above where the answer writes more: the Expert and Hardest modes of some hacks). M.cfg_mode compiles one mode into { flags = { { id, bit } },
-- vars = { { id, value } } } in a fixed order; M.cfg_write writes what differs (lib/coop.lua _own_set_tick, every tick until the
-- starter); M.cfg_rnd_ok checks a rules hack_rnd mask against the hack's own randomizer switches (TID_FLAGS above).

--- The state of mode `id` of hack record h (lib/rules.lua M.hack()), or nil when h has no such mode
---@param h table hack record (lib/rules.lua M.hack())
---@param id string mode id
---@return table? st
function M.cfg_mode(h, id)
  if type(h) ~= "table" or type(id) ~= "string" then return nil end
  for _, m in ipairs(h.modes or {}) do
    if m.id == id then
      local on = {}
      for _, f in ipairs(m.set or {}) do on[f] = true end
      local st = { flags = {}, vars = {} }
      for _, f in ipairs(h.flags or {}) do st.flags[#st.flags + 1] = { f, on[f] and 1 or 0 } end
      local vals, ids = {}, {}
      for v, x in pairs(h.vars or {}) do vals[v] = x end
      for v, x in pairs(m.vars or {}) do vals[v] = x end
      for v in pairs(vals) do ids[#ids + 1] = v end
      table.sort(ids)
      for _, v in ipairs(ids) do st.vars[#st.vars + 1] = { v, vals[v] } end
      return st
    end
  end
  return nil
end

--- Writes what differs from `st` (`M.cfg_mode`'s shape).
---@param save table lib/save.lua object
---@param st table
---@return boolean? changed true when something changed, false when nothing had to, nil when a flag or var of it cannot be read here (no game loaded): then nothing at all is written
function M.cfg_write(save, st)
  if type(st) ~= "table" or not save:sb1() then return nil end
  local base = require("lib.flagpolicy").VARS_START
  for _, p in ipairs(st.flags) do if save:flag(p[1]) == nil then return nil end end
  for _, p in ipairs(st.vars) do if save:var(p[1] - base) == nil then return nil end end
  local changed = false
  for _, p in ipairs(st.flags) do
    if save:flag(p[1]) ~= p[2] then save:write_flag(p[1], p[2]); changed = true end
  end
  for _, p in ipairs(st.vars) do
    if save:var(p[1] - base) ~= p[2] then save:write_var(p[1] - base, p[2]); changed = true end
  end
  return changed
end

--- true when mask (rules hack_rnd) is a set of hack h's own randomizer switches its question can leave: within TID_FLAGS, h names
--- as many, and no pair of h.rnd.exclusive both on
---@param h table hack record
---@param mask integer
---@return boolean
function M.cfg_rnd_ok(h, mask)
  if not (M.TID_SYNC and type(h) == "table" and type(h.rnd) == "table" and math.type(mask) == "integer") then return false end
  if mask < 0 or mask >= (1 << #M.TID_FLAGS) or #(h.rnd.names or {}) ~= #M.TID_FLAGS then return false end
  for _, p in ipairs(h.rnd.exclusive or {}) do
    if mask & (1 << (p[1] - 1)) ~= 0 and mask & (1 << (p[2] - 1)) ~= 0 then return false end
  end
  return true
end

-- ---- the whole hack configuration across a pair ---------------------------------------
-- The host carries its WHOLE hackcfg state in "rt" (hf: bit i - 1 = h.flags[i]; hv: the values of h.vars' ids in ascending order),
-- so a guest gets what its own_mode subset misses (the Expert and Hardest modes: 0x16EC, 0x16EB, 0x50E6). The same state feeds RUN1's
-- digest v2 (lib/runrec.lua digest_of). Shapes are M.cfg_mode's.

local function var_ids(h)
  local ids = {}
  for v in pairs(h.vars or {}) do ids[#ids + 1] = v end
  table.sort(ids)
  return ids
end

--- The hack's whole configuration state in this game now (every flag and var h names), nil when one cannot be read
---@param save table lib/save.lua object
---@param h table hack record
---@return table? st { flags, vars }
function M.cfg_read(save, h)
  if type(h) ~= "table" or not save:sb1() then return nil end
  local base = require("lib.flagpolicy").VARS_START
  local st = { flags = {}, vars = {} }
  for _, f in ipairs(h.flags or {}) do
    local b = save:flag(f)
    if b == nil then return nil end
    st.flags[#st.flags + 1] = { f, b }
  end
  for _, v in ipairs(var_ids(h)) do
    local x = save:var(v - base)
    if x == nil then return nil end
    st.vars[#st.vars + 1] = { v, x }
  end
  return st
end

--- st as message fields: bits (flag i on = bit i - 1) and the vars' values in order
---@param st table
---@return integer bits
---@return integer[] vals
function M.cfg_pack(st)
  local bits, vals = 0, {}
  for i, p in ipairs(st.flags) do if p[2] == 1 then bits = bits | (1 << (i - 1)) end end
  for i, p in ipairs(st.vars) do vals[i] = p[2] end
  return bits, vals
end

--- The state message fields carry for hack h, or nil when they are not one (a peer's data of another shape: nothing is written)
---@param h table hack record
---@param bits integer
---@param vals integer[]
---@return table? st
function M.cfg_unpack(h, bits, vals)
  if type(h) ~= "table" or math.type(bits) ~= "integer" or type(vals) ~= "table" then return nil end
  local flags, ids = h.flags or {}, var_ids(h)
  if bits < 0 or bits >= (1 << #flags) or #vals ~= #ids then return nil end
  local st = { flags = {}, vars = {} }
  for i, f in ipairs(flags) do st.flags[i] = { f, (bits >> (i - 1)) & 1 } end
  for i, v in ipairs(ids) do
    local x = vals[i]
    if math.type(x) ~= "integer" or x < 0 or x > 0xFFFF then return nil end
    st.vars[i] = { v, x }
  end
  return st
end

--- True when two configuration states hold the same flags and vars.
---@param a table
---@param b table
---@return boolean
function M.cfg_equal(a, b)
  if #a.flags ~= #b.flags or #a.vars ~= #b.vars then return false end
  for i, p in ipairs(a.flags) do if b.flags[i][1] ~= p[1] or b.flags[i][2] ~= p[2] then return false end end
  for i, p in ipairs(a.vars) do if b.vars[i][1] ~= p[1] or b.vars[i][2] ~= p[2] then return false end end
  return true
end

-- ---- the answers a guest takes from the host (data/hackcfg.lua `follow`) ------------------
-- Vars of the hack that are NOT a mode (so they stay out of cfg_mode, cfg_equal and the run digest) but that two games must hold alike
-- until the guest's own game has started: Radical Red's "other region's starters" question (var 0x5123) decides which three starters
-- the lab's balls give, so a pair whose players answered differently would be offered different three. `follow` lists the var ids;
-- the host's values travel in "rt" as `fv` (the values in the list's order).

--- The var ids hack h makes the guest follow, in data order (empty when it has none)
---@param h table? hack record
---@return integer[] ids
function M.follow_ids(h)
  local ids = {}
  if type(h) == "table" and type(h.follow) == "table" then
    for _, v in ipairs(h.follow) do ids[#ids + 1] = v end
  end
  return ids
end

--- The values of h's follow vars in this game now, or nil when h has none or one cannot be read
---@param save table lib/save.lua object
---@param h table? hack record
---@return integer[]? vals
function M.follow_read(save, h)
  local ids = M.follow_ids(h)
  if #ids == 0 or not save:sb1() then return nil end
  local base = require("lib.flagpolicy").VARS_START
  local vals = {}
  for i, v in ipairs(ids) do
    local x = save:var(v - base)
    if x == nil then return nil end
    vals[i] = x
  end
  return vals
end

--- vals as a message carries it, or nil when it is not h's list of values (a peer's data of another shape: nothing is written)
---@param h table? hack record
---@param vals any
---@return integer[]? vals
function M.follow_valid(h, vals)
  local ids = M.follow_ids(h)
  if #ids == 0 or type(vals) ~= "table" or #vals ~= #ids then return nil end
  local out = {}
  for i = 1, #ids do
    local x = vals[i]
    if math.type(x) ~= "integer" or x < 0 or x > 0xFFFF then return nil end
    out[i] = x
  end
  return out
end

--- true when two value lists are equal
---@param a integer[]
---@param b integer[]
---@return boolean
function M.follow_equal(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do if a[i] ~= b[i] then return false end end
  return true
end

--- Writes the follow vars that differ from vals: true when something changed, false when nothing had to, nil when none can be written here
---@param save table lib/save.lua object
---@param h table hack record
---@param vals integer[]
---@return boolean? changed
function M.follow_write(save, h, vals)
  local ids = M.follow_ids(h)
  if #ids == 0 or not save:sb1() then return nil end
  local base = require("lib.flagpolicy").VARS_START
  for _, v in ipairs(ids) do if save:var(v - base) == nil then return nil end end
  local changed = false
  for i, v in ipairs(ids) do
    if save:var(v - base) ~= vals[i] then save:write_var(v - base, vals[i]); changed = true end
  end
  return changed
end

--- The id of h's first mode whose whole state is st, or nil (the hack's own Options menu left a mix no answer of its question does)
---@param h table hack record
---@param st table
---@return string? id
function M.cfg_mode_id(h, st)
  if type(h) ~= "table" or type(st) ~= "table" then return nil end
  for _, m in ipairs(h.modes or {}) do
    local want = M.cfg_mode(h, m.id)
    if want and M.cfg_equal(want, st) then return m.id end
  end
  return nil
end

return M
