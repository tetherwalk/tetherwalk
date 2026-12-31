-- SPDX-License-Identifier: GPL-3.0-or-later

-- Settings that change what the game reads from its ROM: written into the in-memory copy of
-- the ROM (cart0; the .gba on disk is never touched), from the rules in force (lib/rules.lua), and put back when a setting
-- returns to its default. Two kinds:
--   code: single Thumb halfwords where the game computes (the encounter roll, the table slot roll, Exp. Share, EVs). Each one is
--         written only over its original or over a value this file writes, so an unknown ROM is never patched.
--   data: tables the game reads (catch rates, wild levels, trainer money, item prices) are rewritten from a copy of the
--         originals kept in free ROM (BACKUP) the first time one changes: a script loaded again in the same emulator still
--         knows them. Trade evolutions are fixed byte patches over known originals.
-- Addresses: asked by pret name (lib/names.lua), from the active ROM's own data; pret is reference only.
local N = require("lib.names")
local syms = require("data.symbols")
local rnd = require("lib.randomizer")
local rom = require("lib.rom")
local A, K = syms.addr, syms.const
-- What differs from Emerald's rules on this ROM besides the address (generated: lua/data/<rom>/tweaks.lua from tools/games/<id>.mjs
-- `tweaks`); Emerald's own rules need none, so a ROM without the file plays exactly as before.
local has_x, X = pcall(require, "data.tweaks")
if not has_x then X = nil end

local M = {}
M.ROM = rom.START
M.BACKUP = rom.TOP -- free ROM (0xFF in the original; the last 64 KiB of this game's ROM, lib/rom.lua); lib/art.lua stops before it
local MARK = M.BACKUP + 0x1F00 -- one byte per data block: 1 = its originals are kept

-- ---- code ----------------------------------------------------------------------------------------------------------

-- DoWildEncounterRateDiceRoll does Random() % 2880 (movs r1, #180; lsls r1, r1, #4). The divisor 2880 * 100 / pct, as
-- imm8 << k (exact but for 175 % and 275 %, within 0.2 %).
M.RATE = { [25] = { 180, 6 }, [50] = { 180, 5 }, [75] = { 240, 4 }, [125] = { 144, 4 }, [150] = { 240, 3 },
  [175] = { 206, 3 }, [200] = { 180, 3 }, [225] = { 160, 3 }, [250] = { 144, 3 }, [275] = { 131, 3 }, [300] = { 240, 2 } }
if X and X.rate then -- another divisor (FireRed: MAX_ENCOUNTER_RATE 1600): the same rule, imm8 << k with the smallest k that fits
  M.RATE = {}
  for _, pct in ipairs({ 25, 50, 75, 125, 150, 175, 200, 225, 250, 275, 300 }) do
    local v, k = X.rate.div * 100 / pct, 0
    while math.floor(v / 2 ^ k + 0.5) > 255 do k = k + 1 end
    M.RATE[pct] = { math.floor(v / 2 ^ k + 0.5), k }
  end
end
local rate_movs, rate_lsls = {}, {}
for pct, d in pairs(M.RATE) do rate_movs[pct], rate_lsls[pct] = 0x2100 | d[1], (d[2] << 6) | 0x09 end

-- every slot equally likely. ChooseWildMonIndex_Land: Random() % 12 is the slot (movs r1, #12; adds r0, r1, #0; b to the
-- return). _WaterRock: % 5 the same way. _Fishing: the rod's own slots split evenly (old 2, good 3, super 5).
local EVEN = {
  { N("ChooseWildMonIndex_Land+0xa"), 0x2164, 0x210C }, { N("ChooseWildMonIndex_Land+0x14"), 0x2913, 0x1C08 }, { N("ChooseWildMonIndex_Land+0x16"), 0xD801, 0xE04E },
  { N("ChooseWildMonIndex_WaterRock+0xa"), 0x2164, 0x2105 }, { N("ChooseWildMonIndex_WaterRock+0x14"), 0x1C0A, 0x1C08 }, { N("ChooseWildMonIndex_WaterRock+0x16"), 0x293B, 0xE01B },
  { N("ChooseWildMonIndex_Fishing+0x32"), 0x2945, 0x2931 },
  { N("ChooseWildMonIndex_Fishing+0x3a"), 0x293B, 0x2920 }, { N("ChooseWildMonIndex_Fishing+0x42"), 0x383C, 0x3821 }, { N("ChooseWildMonIndex_Fishing+0x48"), 0x2813, 0x2820 },
  { N("ChooseWildMonIndex_Fishing+0x50"), 0x3850, 0x3842 }, { N("ChooseWildMonIndex_Fishing+0x56"), 0x2813, 0x2821 },
  { N("ChooseWildMonIndex_Fishing+0x5e"), 0x2927, 0x2913 }, { N("ChooseWildMonIndex_Fishing+0x66"), 0x3828, 0x3814 }, { N("ChooseWildMonIndex_Fishing+0x6c"), 0x2827, 0x2813 },
  { N("ChooseWildMonIndex_Fishing+0x74"), 0x3850, 0x3828 }, { N("ChooseWildMonIndex_Fishing+0x7a"), 0x280E, 0x2813 }, { N("ChooseWildMonIndex_Fishing+0x82"), 0x385F, 0x383C },
  { N("ChooseWildMonIndex_Fishing+0x88"), 0x2803, 0x2813 }, { N("ChooseWildMonIndex_Fishing+0x8e"), 0x2963, 0x294F }, { N("ChooseWildMonIndex_Fishing+0x90"), 0xD100, 0xD900 },
}

-- { address, original, rule key, { [value] = halfword }[, { second key, { [value] = halfword } }] }: a second key's halfword, when
-- its value names one, wins over the first's (one instruction both rules rewrite: the Safari steps of an expansion-based game, computed from the Balls)
M.CODE = {
  { N("EncounterOddsCheck+0x10"), X and X.rate and X.rate.orig[1] or 0x21B4, "encounter_rate", rate_movs },
  { N("EncounterOddsCheck+0x12"), X and X.rate and X.rate.orig[2] or 0x0109, "encounter_rate", rate_lsls },
  { N("Cmd_getexp+0x154"), 0x2C19, "exp_share", { none = 0x2CFF, party = 0x42A4 } },
  { N("Cmd_getexp+0x25a"), 0x2C19, "exp_share", { none = 0x2CFF, party = 0x42A4 } },
  { N("Cmd_getexp+0x33e"), 0x2C19, "exp_share", { none = 0x2CFF, party = 0x42A4 } },
  -- MonGainEVs' multiplier (movs r2, #1; with Pokerus movs r2, #2)
  { N("MonGainEVs+0x42"), 0x2201, "evs", { none = 0x2200, double = 0x2202 } },
  { N("MonGainEVs+0x48"), 0x2202, "evs", { none = 0x2200, double = 0x2204 } },
  -- Settings
  -- Task_LearnedMove removes the TM unless its id is past ITEM_TM50 (bhi over RemoveBagItem): the branch always taken
  { N("Task_LearnedMove+0x32"), 0xD803, "tm_reusable", { [true] = 0xE003 } },
  -- IsHMMove2 (battle and evolution move learning) and IsMoveHm (summary screen) answer "not an HM" (movs r0, #0)
  { N("IsHMMove2+0x1e"), 0x2001, "hm_forget", { [true] = 0x2000 } },
  { N("IsMoveHm+0x18"), 0x2001, "hm_forget", { [true] = 0x2000 } },
  -- one-hit KO clause: Cmd_tryKO's two ways to its success path (Lock-On, then the level and accuracy roll) go to its fail
  -- path ("It missed" / "unaffected", as against a higher level target)
  { N("Cmd_tryKO+0x198"), 0xD23B, "clause_ohko", { [true] = 0x46C0 } },
  { N("Cmd_tryKO+0x210"), 0xD062, "clause_ohko", { [true] = 0xE062 } },
}
for _, e in ipairs(EVEN) do M.CODE[#M.CODE + 1] = { e[1], e[2], "wild_even", { [true] = e[3] } } end

-- Settings
local cap_cmp, cap_bcs = {}, {}
for c = 1, 100 do cap_cmp[c], cap_bcs[c] = 0x2800 | c, 0xD224 end
for _, c in ipairs({
  -- IsRunningDisallowed's "the map does not allow running" branch, and Overworld_IsBikingAllowed's "it does not allow
  -- cycling", never taken (nop): the map's own flag stops neither
  { N("IsRunningDisallowed+0x10"), 0xD006, "own_indoors", { run = 0x46C0, both = 0x46C0 } },
  { N("Overworld_IsBikingAllowed+0xc"), 0xD004, "own_indoors", { both = 0x46C0 } },
  -- PlayerNotOnBikeMoving walks when B is not held (beq); auto-run walks when it is (bne)
  { N("PlayerNotOnBikeMoving+0x76"), 0xD01B, "own_autorun", { [true] = 0xD11B } },
  -- GetEggCyclesToSubtract returns 1 (2 with Flame Body or Magma Armor); doubled. TryProduceOrHatchEgg rolls
  -- Random() * 100 / 0xFFFF against the compatibility (20/50/70); a roll of 0-66 is x1.5 (70 always)
  { N("GetEggCyclesToSubtract+0x4a"), 0x2001, "egg_hatch", { [200] = 0x2002 } },
  { N("GetEggCyclesToSubtract+0x38"), 0x2002, "egg_hatch", { [200] = 0x2004 } },
  { N("TryProduceOrHatchEgg+0x5e"), 0x2164, "egg_rate", { [150] = 0x2142 } },
  -- EnterSafariMode sets 30 Balls (movs r0, #30) and 500 steps (movs r2, #250; lsls r2, #1); SafariZoneTakeStep
  -- subtracts 1 a step (subs r0, #1): 0 never ends the steps
  { N("EnterSafariMode+0x12"), 0x201E, "safari_balls", { [60] = 0x203C } },
  { N("EnterSafariMode+0x1a"), 0x0052, "safari_steps", { [1000] = 0x0092 } },
  { N("SafariZoneTakeStep+0x12"), 0x3801, "safari_steps", { [0] = 0x3800 } },
  -- Cmd_trygivecaughtmonnick: A on "No" and B no longer skip the naming screen (the branches to its "no" state, nop)
  { N("Cmd_trygivecaughtmonnick+0xda"), 0xD114, "nickname", { [true] = 0x46C0 } },
  { N("Cmd_trygivecaughtmonnick+0xfa"), 0xD100, "nickname", { [true] = 0x46C0 } },
  -- PokemonUseItemEffects' Rare Candy check (cmp level, #100; beq: no effect) becomes level >= the cap (bcs).
  -- candy_cap is not a setting: Coop:_tune puts the level cap there while conv_candies is on (0 otherwise)
  { N("PokemonUseItemEffects+0x454"), 0x2864, "candy_cap", cap_cmp },
  { N("PokemonUseItemEffects+0x456"), 0xD024, "candy_cap", cap_bcs },
}) do M.CODE[#M.CODE + 1] = c end
-- another original halfword or values on this ROM (X.sites, by Emerald's site name), and sites only this ROM has (X.add)
if X and X.sites then
  local over = {}
  for name, o in pairs(X.sites) do local a = N(name); if a then over[a] = o end end
  for _, c in ipairs(M.CODE) do
    local o = over[c[1]]
    if o then c[2], c[4] = o.orig, o.map end
  end
  for _, a in ipairs(X.add or {}) do M.CODE[#M.CODE + 1] = { a[1], a[2], a[3], a[4], a[5] } end
end
-- a site this game's data has no address for (data/<rom>/names.lua false): that rule is not on this game yet
for i = #M.CODE, 1, -1 do if not M.CODE[i][1] then table.remove(M.CODE, i) end end

M.EVO = N("gEvolutionTable")
local EVO_ADD = { -- species, entry, method, param, target
  { 61, 2, 7, 187, 186 }, { 64, 1, 4, 37, 65 }, { 67, 1, 4, 37, 68 }, { 75, 1, 4, 37, 76 }, { 79, 2, 7, 187, 199 },
  { 93, 1, 4, 37, 94 }, { 95, 1, 7, 199, 208 }, { 117, 1, 7, 201, 230 }, { 123, 1, 7, 199, 212 }, { 137, 1, 7, 218, 233 },
  { 373, 2, 7, 192, 374 }, { 373, 3, 7, 193, 375 },
}
local EVO_SKIP = {}
for _, e in ipairs(EVO_ADD) do EVO_SKIP[e[1] * 5 + e[2]] = true end
local STONE_USE, CANT_USE = N("ItemUseOutOfBattle_EvolutionStone"), N("ItemUseOutOfBattle_CannotUse")
M.BYTES = {} -- { address, original, new, rule key, the rule's value that writes new }
for _, e in ipairs(STONE_USE and CANT_USE and EVO_ADD or {}) do -- is not on a game without both callbacks yet
  M.BYTES[#M.BYTES + 1] = { M.EVO + e[1] * 40 + e[2] * 8, string.rep("\0", 8), string.pack("<I2I2I2I2", e[3], e[4], e[5], 0),
    "trade_evo", "also" }
end
for _, item in ipairs(STONE_USE and CANT_USE and { 187, 192, 193, 199, 201, 218 } or {}) do -- King's Rock, Deep Sea Tooth and Scale, Metal Coat, Dragon Scale, Up-Grade
  M.BYTES[#M.BYTES + 1] = { A.gItems + item * 44 + 27, "\4", "\1", "trade_evo", "also" }
  M.BYTES[#M.BYTES + 1] = { A.gItems + item * 44 + 28, string.pack("<I4", CANT_USE), string.pack("<I4", STONE_USE), "trade_evo", "also" }
end
-- evasion clause: Double Team (EFFECT_EVASION_UP) and Minimize (EFFECT_MINIMIZE) take Splash's effect ("But nothing happened!")
M.MOVES = N("gBattleMoves") -- gBattleMoves: 12 bytes per move, the effect first (false on a game without it: no clause yet)
if M.MOVES then
  M.BYTES[#M.BYTES + 1] = { M.MOVES + 104 * 12, "\16", "\85", "clause_evasion", true }
  M.BYTES[#M.BYTES + 1] = { M.MOVES + 107 * 12, "\108", "\85", "clause_evasion", true }
end
-- another engine's move table (X.layout.moves, 1.9.2's gMovesInfo): { move, its effect } take the u16 effect of Splash
local MV = X and X.layout and X.layout.moves
if not M.MOVES and MV then
  for _, e in ipairs(MV.evasion) do
    M.BYTES[#M.BYTES + 1] = { MV.base + e[1] * MV.bytes + MV.effect, string.pack("<I2", e[2]), string.pack("<I2", MV.nothing), "clause_evasion", true }
  end
end

-- ---- data ------------------------------------------------------------------------------------------------------------

-- Another engine's table layouts (X.layout, pokeemerald-expansion 1.9.2): item size and price, struct Trainer and
-- TrainerMon, the prize money in gTrainerClasses, and the backups of the tables too large for Emerald's blocks
local L = X and X.layout or {}
local IT, TR, MO = L.items or {}, L.trainers or {}, L.money
M.MONEY = MO and MO.base or N("gTrainerMoneyTable") -- gTrainerMoneyTable: { u8 class, u8 value, u16 } until class 0xFF (whose value is the default)
M.WILD_HEADERS = N("gWildMonHeaders") -- gWildMonHeaders: 20 bytes { group, map, pad, land, water, rock, fish } until group 0xFF
-- CFRU's other header tables of the same rows (the night, morning and evening ones: X.wild_more); none elsewhere
M.WILD_MORE = X and X.wild_more or {}
-- (an expansion-based game: 24 bytes, the rods at +20; the data's WILD_HEADER_BYTES / WILD_FISH_AT): the four tables' pointers in the entry
M.WILD_BYTES, M.WILD_AT = K.WILD_HEADER_BYTES or 20, { 4, 8, 12, K.WILD_FISH_AT or 16 }
local WILD_N = { 12, 5, 5, 10 }

local function clamp(v, lo, hi) return v < lo and lo or v > hi and hi or v end
local in_rom = rom.has

-- The level bytes (min, max) of every wild table entry, each table once (some maps share one), and the table of each one (for
-- the scaling). Feebas is left out: its first bytes are one of the loader's checked sites.
local function wild_level_addrs(mem)
  local out, grp, seen = {}, {}, {}
  if not M.WILD_HEADERS then return out, grp end -- a game whose table is not located (data/<rom>/tweaks.lua off lists the rules)
  local heads = { M.WILD_HEADERS }
  for _, t in ipairs(M.WILD_MORE) do heads[#heads + 1] = t end
  for _, first in ipairs(heads) do
    local h = first
    for _ = 1, 400 do
      if mem.read8(h) == 0xFF then break end
      for k = 1, 4 do
        local info = mem.read32(h + M.WILD_AT[k])
        local list = in_rom(info) and mem.read32(info + 4) or 0
        if in_rom(list) and not seen[list] then
          seen[list] = true
          for i = 0, WILD_N[k] - 1 do
            out[#out + 1] = list + i * 4; out[#out + 1] = list + i * 4 + 1
            grp[#grp + 1] = list; grp[#grp + 1] = list
          end
        end
      end
      h = h + M.WILD_BYTES
    end
  end
  return out, grp
end

-- the level byte (+2 in all four party layouts: 8 bytes a Pokémon, 16 with custom moves, partyFlags bit 0) of every
-- trainer's party, each party once, and the trainer of each one. gTrainers: 855 entries of 40 bytes (partyFlags +0, aiFlags +28,
-- partySize +32, party +36). 1.9.2 (TR): 36 bytes (aiFlags +0, party +4, partySize +32), one TrainerMon layout (lvl at +26).
local COUNT = X and X.counts or {}
M.TRAINERS, M.TRAINER_COUNT = A.gTrainers, COUNT.trainers or 855
local T_BYTES, T_SIZE, T_PARTY = TR.bytes or 40, TR.n or 32, TR.party or 36
local function trainer_level_addrs(mem)
  local out, grp, seen = {}, {}, {}
  if not M.TRAINERS then return out, grp end
  for i = 0, M.TRAINER_COUNT - 1 do
    local t = M.TRAINERS + i * T_BYTES
    local size, party = mem.read8(t + T_SIZE), mem.read32(t + T_PARTY)
    if size >= 1 and size <= 6 and in_rom(party) and not seen[party] then
      seen[party] = true
      local stride = TR.mon or (mem.read8(t) & 1 == 1 and 16 or 8)
      -- a party pool (K.TRAINER_POOL_AT): the battle picks size Pokemon out of the pool's, so every one is raised
      local pool = K.TRAINER_POOL_AT and mem.read8(t + K.TRAINER_POOL_AT) or 0
      if pool > size and pool <= 16 then size = pool end
      for k = 0, size - 1 do out[#out + 1] = party + k * stride + (TR.lvl or 2); grp[#grp + 1] = i end
    end
  end
  return out, grp
end

-- levels added (v, a number), or with the scaling on ({ add, ref }) also the gap between the reference (this game's
-- party) and the strongest original level of the table or party (gm), when the reference is higher: never lowered by it.
local function level(o, v, gm)
  if type(v) == "table" then return clamp(o + v.add + math.max(0, v.ref - gm), 1, 100) end
  return clamp(o + v, 1, 100)
end
local function scaled(add, scale)
  return function(r, ctx)
    local ref = r[scale] ~= "off" and ctx and ctx[r[scale]]
    if ref then return { add = r[add], ref = ref } end
    return r[add]
  end
end
-- the low byte of aiFlags (CHECK_BAD_MOVE 1, TRY_TO_FAINT 2, CHECK_VIABILITY 4...): "smart" adds the three; "random"
-- clears them, so every move scores the same and the pick is random, as a wild Pokémon's
local AI = { smart = function(o) return o | 7 end, random = function(o) return o & ~0xFF end }

-- ai_level (very_easy, easy, original, hard, extreme, custom) and the seven ai_cat_* of Custom, written per trainer into the
-- 32-bit aiFlags of gTrainers (the category of each trainer: data/trainer_cats.lua; an id not listed is a route trainer).
-- Flags by engine: Emerald and FireRed: CHECK_BAD_MOVE 1, TRY_TO_FAINT 2, CHECK_VIABILITY 4,
-- HP_AWARE 0x100; CFRU: CHECK_BAD_MOVE 1, SEMI_SMART 2, GOOD_MOVE 4 and nothing above 7, so its Hard is its Extreme. Ordered by
-- strength per trainer: very_easy (no flags: a random move) <= easy (only the bad-move check, if the trainer had it) <= original
-- (its own) <= hard (the three standard flags added) <= extreme (also HP_AWARE where the engine has it).
local CFRU_AI = X and X.refuse
local EXT_FLAGS = CFRU_AI and 0x7 or 0x107
local LEVEL_AI = {
  very_easy = function() return 0 end,
  easy = function(o) return o & 1 end,
  original = function(o) return o end,
  hard = function(o) return o | 7 end,
  extreme = function(o) return o | EXT_FLAGS end,
}
M.EXT_FLAGS = EXT_FLAGS -- lib/tune.lua plays them under Extreme+ on a tuned ROM
-- on a ROM whose tune table is calibrated (tune.lua is_tuned: Emerald, FireRed and LeafGreen in every
-- language, ; no hack) the four
-- tuned levels write nothing but the trainer's own flags here; lib/tune.lua plays what the bench measured at battle time (Original's
-- flags plus the blunder s for Very Easy and Easy, the mix h for Hard, Hard's flags and the search mix q for Extreme). A ROM with no
-- table, or the neutral placeholder, keeps the mapping above exactly. Looked up when first needed (the ROM is routed by then).
local tuned_cache
local function tuned()
  if tuned_cache == nil then
    local rec = require("lib.romselect").current
    if rec == nil then return false end
    local tune = require("lib.tune")
    tuned_cache = tune.is_tuned(tune.load(rec))
  end
  return tuned_cache
end
M.tuned = tuned
--- Drops the cached "is this ROM tuned" answer; for tests, when the ROM changed under the cache.
function M.reset_tuned() tuned_cache = nil end -- tests: the ROM changed under the cache
local AI_CATS = { "route", "gym", "leader", "rival", "evil", "elite", "post" }
local has_cats, TCATS = pcall(require, "data.trainer_cats")
local CAT_OF = has_cats and TCATS.cat or {}
-- Radical Red's GetAIFlags answers 7 to every trainer battle before it reads the table (tools/games/rr41.mjs tweaksLight add, key
-- ai_table): its originals are 7 and the table decides only with the branch removed, which is while a level is not original
local TABLE_IGNORED = false
for _, c in ipairs(M.CODE) do if c[3] == "ai_table" then TABLE_IGNORED = true end end
local function ai_value(r)
  if r.trainer_ai ~= "original" then return { legacy = r.trainer_ai } end
  local lv = r.ai_level or "original"
  if lv == "original" then return "original" end
  local cats, any = {}, lv ~= "custom"
  for _, c in ipairs(AI_CATS) do
    cats[c] = lv
    if lv == "custom" then cats[c] = r["ai_cat_" .. c] or "original" end
    if cats[c] ~= "original" then any = true end
  end
  return any and { cats = cats } or "original"
end
local function ai_new(o, v, _, i)
  if v.legacy then return AI[v.legacy](o) end
  local lv = v.cats[CAT_OF[i - 1] or "route"]
  if tuned() and lv ~= "original" then return o end -- lib/tune.lua plays the tuned level at battle time
  return LEVEL_AI[lv](TABLE_IGNORED and 7 or o)
end

--- The level a trainer plays: `level` (ai_level, or the pair battles' level), or for Custom the level its category is set to (ai_cat_*). It reads the same category table as `ai_new`, so a battle-time reader (lib/tune.lua) and the written flags agree on the trainer's level.
---@param r table the rules in force
---@param level string the AI level setting
---@param id integer trainer id
---@return string level
function M.level_of(r, level, id)
  if level ~= "custom" then return level end
  return r["ai_cat_" .. (CAT_OF[id] or "route")] or "original"
end

local function every(base, n, stride, off)
  return function()
    local t = {}
    if not base then return t end -- a table this game's data has no address for (names.lua false): that setting writes nothing
    for i = 0, n - 1 do t[#t + 1] = base + i * stride + off end
    return t
  end
end

-- { key, default, backup offset, size (1 or 2), addresses(mem) -> list[, group of each], new(original, value, the group's
--   strongest original, index), value(rules, ctx, tweaks) (left out: the rule `key`) }. Backups: one 0x100 block or more
--   each, never in MARK's 0x1F00-0x1FFF.
M.DATA = {
  { "catch_mult", 100, L.catch and L.catch.backup or 0x0000, 1, every(A.gSpeciesInfo, COUNT.species or K.SPECIES_EGG or 412, K.INFO_BYTES or 0x1C, 8),
    function(o, v) return math.min(255, math.max(v // 1000, o * (v % 1000) // 100)) end,
    -- catch_mult and catch_min share this row and its backup: the floor in the thousands, the percent below them
    function(r) return (tonumber(r.catch_min) or 0) * 1000 + (r.catch_mult or 100) end },
  { "money_mult", 100, 0x0200, 1, every(M.MONEY, COUNT.money or 56, MO and MO.bytes or 4, MO and MO.at or 1), function(o, v) return clamp((o * v + 50) // 100, 1, 255) end },
  { "shop_price", 100, IT.backup or 0x0300, IT.size or 2, every(A.gItems, COUNT.items or 377, IT.bytes or 44, IT.price or 16),
    function(o, v) return math.min(IT.size == 4 and 0x7FFFFFFF or 0xFFFF, o * v // 100) end },
  -- 3950 and 1825 bytes on Emerald; a game whose tables outgrow those blocks gives other offsets (TWEAKS_*_BACKUP)
  { "wild_level", 0, L.wild and L.wild.backup or K.TWEAKS_WILD_BACKUP or 0x0800, 1, wild_level_addrs, level, scaled("wild_level", "wild_scaled") },
  { "trainer_level", 0, K.TWEAKS_TRAINER_BACKUP or 0x2000, 1, trainer_level_addrs, level, scaled("trainer_level", "level_scale") },
  { "trainer_ai", "original", 0x2800, 1, every(M.TRAINERS, M.TRAINER_COUNT, T_BYTES, TR.ai or 28), function(o, v) return AI[v](o) end },
}
-- the whole 32-bit aiFlags of every trainer on the engines whose struct is Emerald's or FireRed's (a 36-byte struct, 1.9.2's, keeps
-- the byte entry above and no ai_level: those hacks lack the keys); the same rules key, so a game that lists trainer_ai in off keeps neither
if TR.bytes == nil or TR.bytes == 40 then
  for i, d in ipairs(M.DATA) do
    if d[1] == "trainer_ai" then
      M.DATA[i] = { "trainer_ai", "original", L.ai and L.ai.backup or 0xB200, 4, every(M.TRAINERS, M.TRAINER_COUNT, T_BYTES, TR.ai or 28), ai_new,
        function(r) return ai_value(r) end }
    end
  end
end
-- Settings, the randomizer (lib/randomizer.lua): the value is the planned table (false: the
-- originals), the same plan for every entry of one configuration
local function planned(_, v, _, i) return v[i] end
local RB = X and X.rnd and X.rnd.backup or {} -- another backup offset on this game (a bigger table)
local function plan_of(key) return function(r, _, self) return self:_rnd_plan(r)[key] or false end end
for _, e in ipairs({
  { "rnd_starters", 0x0600, 2, rnd.starter_addrs },   -- 6 bytes
  { "rnd_types", 0x2C00, 1, rnd.types_addrs },         -- 824
  { "rnd_wild", 0xA000, 2, rnd.wild_addrs },           -- 3950 (FireRed 4352: more than the 0x1000 it had at 0x3000)
  { "rnd_trainers", 0x4000, 2, rnd.trainer_addrs },    -- 3650
  { "rnd_abilities", 0x5000, rnd.ABIL_SIZE, rnd.abilities_addrs }, -- 824 (1.9.2: 1026 x 2 u16)
  { "rnd_stats", 0x5400, 1, rnd.stats_addrs },         -- 2472
  { "rnd_moves", 0x6000, 2, rnd.learnset_addrs },      -- 7944
  { "rnd_tms", 0x8000, 1, rnd.tm_addrs },              -- 4944
  { "rnd_evos", 0x9400, 2, function(mem) return rnd.evo_addrs(mem, EVO_SKIP) end }, -- 368
  { "rnd_items", 0x9800, 2, rnd.item_addrs },          -- 548
  -- the free run 0xB200..0xFFFF of save-home-map.md: the trainer_ai table holds 0xB200..0xBF5B (855 trainers x 4), so the randomizer's
  -- blocks start at 0xC000, each in a 0x100 block of its own (the MARK byte is per block)
  { "rnd_trades", 0xC000, 1, rnd.trade_addrs },        -- 60 (Emerald, 4 trades) or 135 (FireRed, 9)
  { "rnd_tm_moves", 0xC200, 2, rnd.tm_move_addrs },    -- 300, 50 moves and 50 description pointers
  { "rnd_statics", 0xC400, 2, rnd.static_addrs },      -- 100 (Emerald, 50 sites) or 90 (FireRed, 45)
  { "rnd_shops", 0xC800, 2, rnd.shop_addrs },          -- 466 (Emerald, 27 marts, 233 items) or 314 (FireRed, 23, 157)
}) do
  -- a key the CFRU block lists absent has no row (no address list, no backup offset over another block's: rr41's rnd_moves 0x6000
  -- lies in its rnd_stats' 0x4C00..0x6C3F)
  if not (X and X.rnd and X.rnd.absent and X.rnd.absent[e[1]]) then
    M.DATA[#M.DATA + 1] = { e[1], false, RB[e[1]] or e[2], e[3], e[4], planned, plan_of(e[1]) }
  end
end
-- the game's own texts that name a starter, part of the plan of the two starter rules (no setting of their own); only where
-- this ROM's data has them
if rnd.STARTER_TEXTS then
  M.DATA[#M.DATA + 1] = { "rnd_starter_texts", false, 0xCA00, 1, rnd.starter_text_addrs, planned, plan_of("rnd_starter_texts") }
end
-- the settings whose sites this game's data leave for (data/<rom>/tweaks.lua off): { key = why }; none on vanilla
M.OFF = X and X.off or {}
-- A key the data list in `off` is never written, whatever tables the code would walk: a game whose structs are not Emerald's (struct Trainer
-- 68 bytes, struct Item 52) must not get Emerald's layout over its tables. Empty on every other game.
local function kept(list, key_of)
  for i = #list, 1, -1 do
    local e = list[i]
    if M.OFF[key_of(e)] or (e[5] and type(e[5]) == "table" and e[5][1] and M.OFF[e[5][1]]) then table.remove(list, i) end
  end
end
if next(M.OFF) then
  kept(M.CODE, function(c) return c[3] end)
  kept(M.BYTES, function(b) return b[4] end)
  -- (the randomizer's rows stay: their address lists are empty where its tables are absent, and its plan reads them by key)
  for i = #M.DATA, 1, -1 do if M.OFF[M.DATA[i][1]] and not M.DATA[i][1]:find("^rnd_") then table.remove(M.DATA, i) end end
end
-- a game that lists a rule in off and sets X.refuse (a hack on CFRU's tables, data/<rom>/tweaks.lua) writes nothing for it, whoever sets it
if X and X.refuse then
  for _, list in ipairs({ M.CODE, M.BYTES, M.DATA }) do
    for i = #list, 1, -1 do
      local k = list[i][list == M.CODE and 3 or list == M.BYTES and 4 or 1]
      if M.OFF[k] then table.remove(list, i) end
    end
  end
end
local BY_KEY = {}
for _, d in ipairs(M.DATA) do BY_KEY[d[1]] = d end
-- The hand-written moves of the trainer Pokémon the randomizer replaced (no setting of its own: it follows rnd_trainers, the
-- rival's starter and the evolved teams). The last row: it reads the species, levels and level-up lists as the rows above left
-- them. Its backup: 0xCC00, up to 3488 bytes (Emerald, 436 Pokémon; FireRed 3304); CFRU's data name another offset
if BY_KEY.rnd_trainers then
  local row = { "rnd_trainer_moves", false, X and X.rnd and X.rnd.cfru and X.rnd.cfru.trainer_moves_backup or 0xCC00, 2,
    rnd.trainer_move_addrs, planned, function(r, _, self)
      if not self:_rnd_plan(r).rnd_trainers then return false end
      local was, _, species = self:_orig("rnd_trainers")
      local written, groups, slots = self:_orig("rnd_trainer_moves")
      return rnd.trainer_moves(self.env.mem, species, was, slots, groups, written)
    end }
  M.DATA[#M.DATA + 1], BY_KEY[row[1]] = row, row
end

-- ---- applying them ---------------------------------------------------------------------------------------------------

local T = {}
T.__index = T

--- Creates a tweaks writer that patches the ROM image at runtime.
---@param env table { mem, rom_write8, log }
---@return table tweaks
function M.new(env)
  return setmetatable({ env = env, addrs = {}, groups = {}, refused = {} }, T)
end

function T:_w8(a, v) self.env.rom_write8(a - M.ROM, v & 0xFF) end
function T:_w16(a, v) self:_w8(a, v); self:_w8(a + 1, v >> 8) end
function T:_r(a, size) -- byte by byte: a halfword need not be aligned (an item ball's item), and the bus would align it
  local m = self.env.mem
  if size == 4 then return m.read8(a) | m.read8(a + 1) << 8 | m.read8(a + 2) << 16 | m.read8(a + 3) << 24 end
  return size == 2 and m.read8(a) | m.read8(a + 1) << 8 or m.read8(a)
end
function T:_w(a, v, size)
  if size == 4 then self:_w16(a, v & 0xFFFF); self:_w16(a + 2, v >> 16)
  elseif size == 2 then self:_w16(a, v) else self:_w8(a, v) end
end

function T:_refuse(what)
  if not self.refused[what] then
    self.refused[what] = true
    if self.env.log then self.env.log("settings: " .. what .. " left as it is (the ROM differs)") end
  end
end

function T:_code(r)
  local m = self.env.mem
  for _, c in ipairs(M.CODE) do
    local addr, orig, key, map, also = c[1], c[2], c[3], c[4], c[5]
    local want = also and also[2][r[also[1]]] or map[r[key]] or orig
    local cur = m.read16(addr)
    if cur ~= want then
      local known = cur == orig
      for _, v in pairs(map) do known = known or cur == v end
      if also then for _, v in pairs(also[2]) do known = known or cur == v end end
      if known then self:_w16(addr, want) else self:_refuse(key) end
    end
  end
end

function T:_bytes(r)
  local m = self.env.mem
  for _, b in ipairs(M.BYTES) do
    local addr, orig, new, key, on = b[1], b[2], b[3], b[4], b[5]
    local cur, want = m.readRange(addr, #orig), r[key] == on and new or orig
    if cur ~= want then
      if cur == orig or cur == new then
        for i = 1, #want do self:_w8(addr + i - 1, want:byte(i)) end
      else
        self:_refuse(key)
      end
    end
  end
end

-- The National Pokedex during a first playthrough (FireRed family). On a yes to IsNationalPokedexEnabled before the Hall of
-- Fame the map scripts move a guard before the Elite Four's door, open Celio's quest in the middle of Bill's trip and skip
-- Oak's scene. While r.first_run (lib/gamerules.lua) the special's slot in gSpecials holds a special that only answers FALSE, as the untouched
-- game would there. The game's own code calls the function directly, so evolutions and the Pokedex screen keep the dex.
M.STORY = X and X.dexStory
function T:_story(r)
  local d = M.STORY
  if not d then return end
  local m = self.env.mem
  local orig, none = string.pack("<I4", d.orig), m.readRange(d.none, 4)
  local cur, want = m.readRange(d.slot, 4), r.first_run and none or orig
  if cur == want then return end
  if cur ~= orig and cur ~= none then return self:_refuse("first_run") end
  for i = 1, 4 do self:_w8(d.slot + i - 1, want:byte(i)) end
end

function T:_addrs(d)
  local key = d[1]
  if not self.addrs[key] then self.addrs[key], self.groups[key] = d[5](self.env.mem) end
  return self.addrs[key], self.groups[key]
end

function T:_data(d, v)
  local m = self.env.mem
  local key, default, off, size, new = d[1], d[2], d[3], d[4], d[6]
  local mark = MARK + off // 0x100
  if m.read8(mark) ~= 1 then
    if v == default then return end -- never changed in this ROM copy: nothing to put back
    for i, a in ipairs((self:_addrs(d))) do self:_w(M.BACKUP + off + (i - 1) * size, self:_r(a, size), size) end
    self:_w8(mark, 1)
  end
  local list, grp = self:_addrs(d)
  local orig, gmax = {}, {}
  for i = 1, #list do
    orig[i] = self:_r(M.BACKUP + off + (i - 1) * size, size)
    if grp then gmax[grp[i]] = math.max(gmax[grp[i]] or 0, orig[i]) end
  end
  for i, a in ipairs(list) do
    local want = v == default and orig[i] or new(orig[i], v, grp and gmax[grp[i]], i)
    if self:_r(a, size) ~= want then self:_w(a, want, size) end
  end
end

--- The originals of a data entry: its backup once kept, else the ROM as it is (never changed yet); its groups and addresses
function T:_orig(key)
  local d, m = BY_KEY[key], self.env.mem
  local list, grp = self:_addrs(d)
  local off, size, out = d[3], d[4], {}
  local kept = m.read8(MARK + off // 0x100) == 1
  for i, a in ipairs(list) do out[i] = self:_r(kept and M.BACKUP + off + (i - 1) * size or a, size) end
  return out, grp, list
end

-- The randomizer's plan for the rules in force, computed once per configuration ({} with every option off)
function T:_rnd_plan(r)
  local sig = rnd.signature(r)
  if self.rnd_sig ~= sig then
    self.rnd_sig = sig
    self.rnd = not (X and X.refuse and not X.rnd) and rnd.plans(r) and rnd.plan(r, function(key) return self:_orig(key) end, self.env.mem) or {}
  end
  return self.rnd
end

M.KEYS = { "encounter_rate", "wild_even", "exp_share", "evs", "trade_evo", "catch_mult", "catch_min", "money_mult", "shop_price", "wild_level",
  "tm_reusable", "hm_forget", "clause_ohko", "clause_evasion", "trainer_level", "level_scale", "wild_scaled", "trainer_ai",
  "first_run", "own_indoors", "own_autorun", "egg_hatch", "egg_rate", "safari_balls", "safari_steps", "nickname", "candy_cap", "rnd_seed",
  "rnd_room", "ai_level", "ai_cat_route", "ai_cat_gym", "ai_cat_leader", "ai_cat_rival", "ai_cat_evil", "ai_cat_elite", "ai_cat_post" }
for _, k in ipairs(rnd.KEYS) do M.KEYS[#M.KEYS + 1] = k end
for _, k in ipairs(rnd.PICKS) do M.KEYS[#M.KEYS + 1] = k end

--- Writes the ROM tweaks the rules ask for. It writes only when something the tweaks depend on changed since the last call.
---@param r table the rules in force (merged)
---@param ctx table? { average, highest } levels of this game's party, the reference of the scaled levels (nil: no party yet)
---@return boolean changed true when it wrote
function T:apply(r, ctx)
  local sig = {}
  for _, k in ipairs(M.KEYS) do sig[#sig + 1] = tostring(r[k]) end
  for _, k in ipairs({ "level_scale", "wild_scaled" }) do sig[#sig + 1] = tostring(ctx and ctx[r[k]]) end
  sig = table.concat(sig, ",")
  if sig == self.last then return false end
  -- the derived key ai_table (Radical Red's GetAIFlags site): on while the AI rules write anything
  local rc = r
  if TABLE_IGNORED then rc = setmetatable({ ai_table = ai_value(r) ~= "original" and "on" or "off" }, { __index = r }) end
  self:_code(rc)
  self:_bytes(r)
  self:_story(r)
  for _, d in ipairs(M.DATA) do
    local v
    if d[7] then v = d[7](r, ctx, self) else v = r[d[1]] end
    self:_data(d, v)
  end
  self.last = sig
  return true
end

return M
