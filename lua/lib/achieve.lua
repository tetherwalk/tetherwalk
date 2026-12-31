-- SPDX-License-Identifier: GPL-3.0-or-later

-- Achievements: the detection. It reads
-- this player's game (flags, bag, dex, party, game stats, the run ledger) and says which achievements of the catalogue just became
-- true, as unlock events for the status line. Pure reads, like lib/obs.lua: nothing here writes to the game, to the save or to a
-- file, and the module keeps no store (the unlock store, `user://achievements.json`, is the portal's).
--
-- What an event carries (the status line's x.ach, see Coop:_x_ach):
--   seq  how many unlocks this session produced; ev  the last M.KEEP of them (all of one look's if more), oldest first:
--   { id, n = sequence number, as = 1 when assisted (a cheat was ever on), seat = 0 solo / 1 host / 2 guest,
--     mode = the hack mode bits of the ledger at the first battle and mv = its var (D achievements only) }
--
-- Rule classes: S always; P a pair achievement (the two saves are in a room); M(keys) as S unless a measured
-- option was used; X(preset) a challenge completion (cheats void it); D(level) a difficulty badge (cheats void it). A trigger that
-- is true while its verdict is "void" fires nothing.
--
-- The run ledger "RUN1" (design, "The run ledger") is written by lib/runrec.lua (creation, the first-battle fields, the manual-load
-- counter, and the setters of the fields it owns: +0x0D preset, +0x0E seat, +0x0F randomizer bits, +0x11 measured options, flag b4
-- preset_broken) and the leaders byte (+0x10 leaders, runrec.set_leaders). It is only READ here, through the one accessor M.ledger. A save without
-- the ledger reads as "old save" (nil): S, P and M achievements still unlock, X and D never do.
local pair = require("lib.pair")
local mon_lib = require("lib.mon")
local policy = require("lib.flagpolicy")
local save_lib = require("lib.save")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
-- Game stat indices (pret include/constants/game_stat.h, the same engine enum in every Gen 3 build; lib/pair.lua and Coop keep theirs the
-- same way). The CFRU hacks are taken to keep it, which a real run confirms
local BIKES = (syms.gifts or {}).bikes or {}      -- Emerald's Mach and Acro Bike items
local JOHTO = (syms.gifts or {}).own_choice or {} -- Emerald's own picks: the Johto starters
local STAT = { STEPS = 5, TOTAL_BATTLES = 7, POKEMON_CAPTURES = 11, EVOLVED_POKEMON = 14, USED_POKECENTER = 15 }
local CLEAR = require("data.flags").named.FLAG_SYS_GAME_CLEAR

local M = {}
M.KEEP = 16     -- unlock events kept for the status line, more when one look unlocks more (older ones are gone)
M.EVERY = 60    -- frames between two full looks (Coop:_x_tick calls on its own beat and this module is cheap, but a look reads the bag, dex and flags)

-- Challenge presets, by the ledger's index (+0x0D, 0 = none). APPEND-ONLY: a saved run keeps its number for ever. portal/project/profiles.gd
-- owns the ids; lua/test/achieve_test.lua checks that every `challenge: true` preset there is in this list.
-- lib/runrec.lua writes the index at creation (runrec.preset_index); profiles.gd needs no change, the test is the one check.
M.PRESETS = { "nuzlocke", "hardcore_nuzlocke", "soul_link", "soul_link_random", "randomlocke", "monolocke", "super_nuzlocke",
  "ironmon_standard", "ironmon_ultimate", "ironmon_kaizo", "ironmon_survival", "cagelocke" }

-- ---- the run ledger (read only) ----------------------------------------------------------------------------------

M.RUN = { OFF = 0xC0, BYTES = 0x12, MAGIC = "RUN1", VERSION = 1 }
M.BIT = { born_fresh = 1, first_battle = 2, level_lowered = 4, easier = 8, preset_broken = 16, credits = 32, mode_changed = 64,
  plus_dropped = 128 }
M.MEASURED = { conv_heal = 1, conv_pc = 2, conv_candies = 4, conv_repel = 8 }
M.AI = { very_easy = 0, easy = 1, original = 2, hard = 3, extreme = 4, custom = 5 }

--- The top real opponent level of this game: the highest AI level that plays
--- differently from the one below it. Emerald and FireRed: Hard. Radical Red: Original (every trainer already plays flags 7, so
--- Hard and Extreme add nothing: the data carries the ai_table site that makes that so). No game has a level of its own above it.
--- The run record stores a run that began at it (or above) as M.AI.extreme, whatever its name; the badge is called "Hard".
---@return integer
function M.top_value()
  local ok, tw = pcall(require, "data.tweaks")
  if ok and type(tw) == "table" then
    for _, a in ipairs(tw.add or {}) do
      if a[3] == "ai_table" then return M.AI.original end
    end
  end
  return M.AI.hard
end

-- a game whose top real level is Original (Radical Red 4.1) has NO badge for a level: Original is the default, so
-- the badge would reward a normal game. the harder level that game has is Extreme+ (pair battles), so there the badge is earned by
-- a run played with Extreme+ the whole way, read from the record's Extreme+ key (the one dif_extreme_plus_clear reads), not from the level byte
-- (runrec clamps that to Original). M.BADGE_ON_CAPPED stays false: setting it would give the badge to the plain top level again.
M.BADGE_ON_CAPPED = false
--- True when the game's top real level is below Hard (no badge for a level).
---@return boolean
function M.capped() return M.top_value() < M.AI.hard end
--- True when the badge is earned by a level byte on this game.
---@return boolean
function M.badge_available() return not M.capped() or M.BADGE_ON_CAPPED end

--- True on a capped game that has Extreme+ (the game's data says so: lib/aiplus capable): its badge is earned by the Extreme+ key, not by a level.
--- Emerald and FireRed are not capped, so they never ask; a capped game without Extreme+ keeps no badge.
---@return boolean
function M.plus_badge()
  if not M.capped() then return false end
  local ok, ap = pcall(require, "lib.aiplus")
  return ok and type(ap) == "table" and ap.capable() == true
end

--- True when a level byte of the record (0-4) earns the badge. With a badge on the game: the top real level or above (records written before
--- stored Hard on Emerald and FireRed as such). Without one (Radical Red): only a 4, which no new record gets (runrec
--- clamps the levels there) but a record earned before this rule has, and keeps showing.
---@param v any a level byte of the run record
---@return boolean
function M.is_top(v)
  if type(v) ~= "number" or v > M.AI.extreme then return false end
  if M.badge_available() then return v >= M.top_value() end
  return v == M.AI.extreme
end

--- Did the run of this ledger begin at the top real level (its lowest Custom category, with Custom)?
--- hack_mode: the row is a hack-mode achievement ("hardest mode"): the mode is what makes it hard, so on a game without a badge (Radical Red) it
--- keeps asking for the top real level (Original) instead of the badge's rule.
---@param L table the run ledger (see M.ledger)
---@param hack_mode? boolean the row is a hack-mode achievement
---@return boolean
function M.started_top(L, hack_mode)
  local v = L.ai == M.AI.custom and L.cat or L.ai
  if hack_mode and not M.badge_available() then return type(v) == "number" and v >= M.top_value() and v <= M.AI.extreme end
  if M.is_top(v) then return true end
  -- a capped game with Extreme+ (Radical Red): the run began at the top level AND played Extreme+ in its pair battles the whole way
  -- (the same key and drop bit as dif_extreme_plus_clear: plus == 1, never dropped)
  return M.plus_badge() and type(v) == "number" and v >= M.top_value() and v <= M.AI.extreme and L.plus == 1 and not L.plus_dropped
end

-- EWRAM is the 256 KiB region whose address bits above 18 read 128 (GBA hardware, the same on every ROM)
local function ewram(p) return (p >> 18) == 128 end

-- The home (the same block lib/save.lua's Save:home finds) WITHOUT its clearing write, or nil
local function home_ro(mem)
  if not K.SB1_UNUSED then return nil end
  local p = mem.read32(save_lib.HOME_SB2 and A.gSaveBlock2Ptr or A.gSaveBlock1Ptr)
  if not ewram(p) then return nil end
  return p + K.SB1_UNUSED
end

--- The ledger of the loaded save as a table, or nil (no home, no magic, another version = an old save: S, P and M still unlock)
---@param mem table memory accessor (read8, readRange, ...)
---@return table|nil
function M.ledger(mem)
  local home = home_ro(mem)
  if not home then return nil end
  local raw = mem.readRange(home + M.RUN.OFF, M.RUN.BYTES)
  if type(raw) ~= "string" or #raw < M.RUN.BYTES then return nil end
  local magic, ver, bits, ai, cat, plus, modebits, mvar, loads, preset, seat, rnd, leaders, measured =
    string.unpack("<c4BBBBBBI2BBBBBB", raw)
  if magic ~= M.RUN.MAGIC or ver ~= M.RUN.VERSION then return nil end
  local L = { bits = bits, ai = ai, cat = cat, plus = plus, modebits = modebits, mvar = mvar, loads = loads, preset = preset,
    seat = seat, rnd = rnd, leaders = leaders, measured = measured }
  for name, b in pairs(M.BIT) do L[name] = bits & b ~= 0 end
  return L
end

-- the save's "modified" mark (lib/challenge.lua, rule-lock) read without Save:home: the count of Challenge rule changes after the start
local function modified(mem)
  local home = home_ro(mem)
  if not home then return 0 end
  local ch = require("lib.challenge")
  local a = home + ch.MOD_OFF
  return mem.read16(a) == ch.MOD_MAGIC and mem.read8(a + 2) or 0
end

-- ---- facts: what a look reads, once per look, only when a trigger asks -------------------------------------------

local MON = pair.MON_BYTES
local LAZY = {}

local function bit_of(s, n) return s and ((s:byte(n // 8 + 1) or 0) >> (n % 8)) & 1 or 0 end

function LAZY.flags(f) return f.save:flags_raw() end
function LAZY.cheat(f)
  if not K.VAR_COOP_CHEAT then return false end
  local v = f.save:var(K.VAR_COOP_CHEAT - policy.VARS_START)
  return v ~= nil and v & 0x8000 ~= 0
end
function LAZY.ledger(f) return M.ledger(f.mem) end
function LAZY.modified(f) return modified(f.mem) end
function LAZY.minutes(f) return f.save:play_minutes() end
function LAZY.bag(f)
  local raw, out = f.save:bag_raw(), {}
  if not raw then return false end
  for i = 1, #raw, 4 do
    local item, q = string.unpack("<I2I2", raw, i)
    if item ~= 0 and q > 0 then out[item] = (out[item] or 0) + q end
  end
  return out
end
function LAZY.dex(f)
  local base = f.save:dex_block()
  if not (base and K.SB2_DEX_OWNED) then return false end
  return f.mem.readRange(base + K.SB2_DEX_OWNED, save_lib.DEX_BYTES)
end
function LAZY.dex_count(f)
  local d, n = f.dex, 0
  if not d then return 0 end
  for i = 1, #d do
    local b = d:byte(i)
    while b > 0 do n = n + (b & 1); b = b >> 1 end
  end
  return n
end
function LAZY.party_count(f) local n = f.mem.read8(A.gPlayerPartyCount); return n <= 6 and n or 0 end
function LAZY.party(f)
  local out = {}
  for i = 0, f.party_count - 1 do
    local a = A.gPlayerParty + i * MON
    if mon_lib.has_at(f.mem, a) then
      out[#out + 1] = { addr = a, level = f.mem.read8(a + mon_lib.LEVEL), egg = mon_lib.egg_at(f.mem, a) }
    end
  end
  return out
end
function LAZY.any_shiny(f)
  for _, p in ipairs(f.party) do
    if mon_lib.shiny(f.mem.readRange(p.addr, MON)) then return true end
  end
  return false
end
function LAZY.won_trainer(f)
  return K.B_OUTCOME_WON and K.BT_TRAINER and A.gBattleOutcome and A.gBattleTypeFlags
    and f.mem.read8(A.gBattleOutcome) == K.B_OUTCOME_WON and f.mem.read32(A.gBattleTypeFlags) & K.BT_TRAINER ~= 0 or false
end

-- a national dex number (1 based) -> its owned bit
local function owned(f, nat) return nat and nat >= 1 and bit_of(f.dex, nat - 1) == 1 end

local FACT = {}
FACT.__index = function(t, k)
  local fn = LAZY[k]
  if fn then
    local v = fn(t)
    if v == nil then v = false end
    rawset(t, k, v)
    return v
  end
  return FACT[k]
end
--- True when the save flag is set.
---@param id integer|nil
---@return boolean
function FACT:flag(id) return id ~= nil and bit_of(self.flags, id) == 1 end
--- A game stat of the save, 0 when unknown.
---@param id integer|nil
---@return integer
function FACT:stat(id) if id == nil then return 0 end return self.save:stat(id) or 0 end
--- True when the bag holds the item.
---@param item integer|nil
---@return boolean
function FACT:has(item) return item ~= nil and self.bag and (self.bag[item] or 0) > 0 end
--- A script variable of the save, 0 when unknown.
---@param id integer|nil absolute variable id
---@return integer
function FACT:var(id) return id and self.save:var(id - policy.VARS_START) or 0 end

-- ---- verdicts ---------------------------------------------------------------------------------------------------

-- "clean", "assisted" or nil (void), for a rule of the design's table
local function verdict(f, rule)
  local c, cheat = rule.class, f.cheat
  if c == "S" then return cheat and "assisted" or "clean" end
  if c == "P" then
    if f.ctx.hold then return nil end
    local theirs = f.ctx.partner_cheat
    if not f.ctx.room then
      -- a pair event noted with the partner there, who may have dropped before this look: their bit as it was noted
      if not rule.event or f.self.q.with == nil then return nil end
      theirs = f.self.q.with
    end
    return (cheat or theirs) and "assisted" or "clean"
  end
  if c == "M" then
    local L = f.ledger
    if L then for _, key in ipairs(rule.keys) do if L.measured & M.MEASURED[key] ~= 0 then return nil end end end
    return cheat and "assisted" or "clean"
  end
  -- X and D: cheats void them, and so does a save without the ledger or not born fresh
  local L = f.ledger
  if cheat or not (L and L.born_fresh) then return nil end
  if c == "X" then
    if L.preset_broken or f.modified ~= 0 then return nil end
    if rule.preset and M.PRESETS[L.preset] ~= rule.preset then return nil end
    if rule.unchanged and L.mode_changed then return nil end
    if rule.room and (f.ctx.hold or not (f.ctx.room and not f.ctx.partner_cheat)) then return nil end
    if rule.duo and f.ctx.trio then return nil end -- Soul Link is off in a trio room (Coop:_rules)
    return "clean"
  end
  if c == "D" then
    if not M.started_top(L, rule.mode) or L.level_lowered or L.easier or L.loads ~= 0 then return nil end
    if rule.level == "extreme+" and not (L.plus == 1 and not L.plus_dropped) then return nil end
    -- Extreme+ plays only in pair battles, so its badge also wants the partner in the room (as X's room rows do)
    if rule.room and (f.ctx.hold or not (f.ctx.room and not f.ctx.partner_cheat)) then return nil end
    return "clean"
  end
end

-- ---- the catalogue -----------------------------------------------------------------------------------------------

local S_, P_ = { class = "S" }, { class = "P" }
local P_EV = { class = "P", event = true } -- noted while together (Ach:note): the partner may be gone at the look
local function X(preset, o)
  local r = { class = "X", preset = preset }
  for k, v in pairs(o or {}) do r[k] = v end
  return r
end
local function D(level, room) return { class = "D", level = level, room = room } end

local function dex_values(kind) return kind == "fr" and { 25, 50, 100 } or { 25, 50, 100, 200 } end

-- The hack families' data catalogue: lua/data/<id>/achieve.lua = { fam, dex = {...}, rows = {...} }, or nil (Emerald, FireRed)
local function hack_data(fam)
  local ok, d = pcall(require, "data.achieve")
  return ok and type(d) == "table" and d.fam == fam and d or nil
end

--- Which family this data belongs to: "em" (Emerald), "fr" (FireRed and LeafGreen), "rr41" (Radical Red, a CFRU hack); nil = no catalogue
--- (any game the design does not cover)
---@param S table the loaded game's symbol and constant table
---@param flags table the flag data (`flags.named`)
---@return string|nil
function M.family(S, flags)
  local k = S.const
  if (k.DEX_IN_SB1 or 0) ~= 0 and k.CFRU_EXT_FLAGS then return S.own_mode_restricted ~= nil and "rr41" or nil end
  local cur = require("lib.romselect").current
  if cur and (cur.engine or cur.hack) then return nil end
  if k.ITEM_BICYCLE and flags.named.FLAG_GOT_COIN_CASE then return "fr" end
  if #BIKES == 2 and flags.named.FLAG_RECEIVED_BIKE then return "em" end
  return nil
end

-- national number of an internal species id (Emerald's table, the data's names) or nil
local function national_of(f, species)
  local ok, base = pcall(require("lib.names"), "sSpeciesToNationalPokedexNum")
  if not (ok and base and species) then return nil end
  return f.mem.read16(base + (species - 1) * 2)
end

--- Builds the achievement catalogue of a game family.
---@param fam? string "em", "fr" or "rr41"
---@return table[] entries `{ id, group, shown, rule, test, edge, mode }`
function M.catalogue(fam)
  local flags, prs = require("data.flags"), require("data.pairs")
  local named, cat = flags.named, {}
  local hack = fam == "rr41"
  local extras = hack and hack_data(fam) or nil
  local function add(id, group, shown, rule, test, o)
    cat[#cat + 1] = { id = id, group = group, shown = shown, rule = rule, test = test, edge = o and o.edge, mode = o and o.mode }
  end
  -- An achievement that counts something: unlocked at `goal`, and while locked its count is shown (Ach:progress). `key` names the
  -- counter on the status line (achievements_catalog.gd COUNTS says the same). Never for a hidden row
  local function counted(id, group, rule, key, goal, get)
    add(id, group, "visible", rule, function(f) return get(f) >= goal end)
    cat[#cat].count = { key = key, goal = goal, get = get }
  end
  local function badges(f)
    local n = 0
    for i = 0, 7 do if f:flag(K.BADGE1_FLAG + i) then n = n + 1 end end
    return n
  end
  local function stat(id) return function(f) return f:stat(id) end end

  -- trainers: the flag of a trainer is TRAINER_FLAGS_START + its id; the family's pairs.lua says who is a leader or the rival
  local rivals, leaders, trainers, kinds = {}, {}, {}, hack and fam == "rr41" and { [4] = true } or { [1] = true, [4] = true }
  for id, row in pairs(prs) do
    trainers[#trainers + 1] = id
    if row[2] == 5 then rivals[#rivals + 1] = id end
    if kinds[row[2]] then leaders[id] = true end
  end
  table.sort(trainers); table.sort(rivals)
  local function trainer_flag(f, id) return f:flag(K.TRAINER_FLAGS_START + id) end
  local function trainers_beaten(f)
    local n = 0
    for _, id in ipairs(trainers) do if trainer_flag(f, id) then n = n + 1 end end
    return n
  end

  -- story
  add("story_starter", "St", "hidden", S_, function(f) return f:flag(K.FLAG_SYS_POKEMON_GET) end)
  for n = 1, 8 do
    add("story_badge_" .. n, "St", "hidden", S_, function(f) return f:flag(K.BADGE1_FLAG + n - 1) end)
  end
  add("story_champion", "St", "hidden", S_, function(f) return f:flag(CLEAR) end)
  add("story_running_shoes", "St", "hidden", S_, function(f) return f:flag(named.FLAG_SYS_B_DASH) end)
  add("story_rival_first", "St", "hidden", S_, function(f)
    for _, id in ipairs(rivals) do if trainer_flag(f, id) then return true end end
    return false
  end)

  -- collection
  for _, n in ipairs(extras and extras.dex or dex_values(fam)) do
    counted("dex_owned_" .. n, "Co", S_, "dx", n, function(f) return f.dex_count end)
  end
  add("col_full_party", "Co", "visible", S_, function(f) return f.mem.read8(A.gPlayerPartyCount) == 6 end)
  add("col_level_100", "Co", "visible", S_, function(f)
    for _, p in ipairs(f.party) do if p.level == 100 and not p.egg then return true end end
    return false
  end)
  add("col_shiny", "Co", "visible", S_, function(f) return f.any_shiny end)
  add("col_legendary", "Co", "visible", S_, function(f)
    for _, nat in ipairs(syms.legend_dex or {}) do if owned(f, nat) then return true end end
    return false
  end)

  -- battle
  add("bat_first_win", "Ba", "visible", S_, function(f)
    if f.won_trainer then return true end
    for _, id in ipairs(trainers) do if trainer_flag(f, id) then return true end end
    return false
  end)
  counted("bat_trainers_50", "Ba", S_, "tr", 50, trainers_beaten)
  counted("bat_battles_500", "Ba", S_, "bt", 500, stat(STAT.TOTAL_BATTLES))
  counted("bat_catch_100", "Ba", S_, "ct", 100, stat(STAT.POKEMON_CAPTURES))
  counted("bat_evolve_10", "Ba", S_, "ev", 10, stat(STAT.EVOLVED_POKEMON))
  counted("bat_steps_20k", "Ba", S_, "st", 20000, stat(STAT.STEPS))

  -- fun
  add("fun_play_10h", "Fu", "hidden", S_, function(f) return (f.minutes or 0) >= 600 end)
  add("fun_master_ball_kept", "Fu", "hidden", S_, function(f) return f:has(K.ITEM_MASTER_BALL) end, { edge = true })
  add("fun_one_mon_champion", "Fu", "hidden", S_, function(f) return f.mem.read8(A.gPlayerPartyCount) == 1 end, { edge = true })
  add("fun_no_center_clear", "Fu", "hidden", { class = "M", keys = { "conv_heal", "conv_pc" } },
    function(f) return f:stat(STAT.USED_POKECENTER) == 0 end, { edge = true })

  -- co-op (P): the room, and the pair's counters (ctx.pair when the caller keeps them, else counted here)
  add("coop_first_pair_win", "Cp", "visible", P_, function(f) return f.self:pair_won() >= 1 end)
  counted("coop_pair_win_100", "Cp", P_, "pw", 100, function(f) return f.self:pair_won() end)
  counted("coop_caught_25", "Cp", P_, "pc", 25, function(f) return f.self:pair_caught() end)
  counted("coop_hours_10", "Cp", P_, "pm", 600, function(f) return f.self:pair_minutes() end) -- minutes (the page says hours)
  add("coop_first_trade", "Cp", "visible", P_EV, function(f) return f.self.q.trade end)
  add("coop_first_gift", "Cp", "visible", P_EV, function(f) return f.self.q.gift end)
  add("coop_duel_win", "Cp", "visible", P_, function(f) return f.duel_up end)
  add("coop_badge_pair", "Cp", "visible", P_EV, function(f) return f.self.q.leader end)
  counted("coop_all_leaders_pair", "Cp", P_, "lb", 8, function(f)
    local n, l = 0, f.ledger and f.ledger.leaders or 0
    for i = 0, 7 do
      local id = K["GYM_LEADER_" .. (i + 1)]
      -- Radical Red saves written while the mod took Giovanni for the eighth leader: the pair beat Clair beside her other row,
      -- which left no eighth bit but marked both rows, and she cannot be fought again
      local old = i == 7 and K.LEADER_8_OLD_MATE and trainer_flag(f, id) and trainer_flag(f, K.LEADER_8_OLD_MATE)
      if (l >> i) & 1 == 1 or old then n = n + 1 end
    end
    return n
  end)
  add("coop_champion_pair", "Cp", "hidden", P_, function() return true end, { edge = true })

  -- challenges (X): at the game clear, the ledger says which preset the run began with
  local rnd_on = function(f) return f.ledger and f.ledger.rnd ~= 0 end
  local function chal(id, preset, o)
    o = o or {}
    add(id, "Ch", "visible", X(preset, { room = o.room, duo = o.duo }), o.rnd and rnd_on or function() return true end, { edge = true })
  end
  chal("chal_nuzlocke", "nuzlocke")
  chal("chal_hardcore_nuzlocke", "hardcore_nuzlocke")
  chal("chal_soul_link", "soul_link", { room = true, duo = true })
  chal("chal_monolocke", "monolocke")
  chal("chal_super_nuzlocke", "super_nuzlocke", { rnd = true })
  for _, p in ipairs({ "standard", "ultimate", "kaizo", "survival" }) do chal("chal_ironmon_" .. p, "ironmon_" .. p, { rnd = true }) end

  -- difficulty (D)
  counted("dif_extreme_badges_4", "Di", D("extreme"), "bg", 4, badges)
  add("dif_extreme_clear", "Di", "visible", D("extreme"), function() return true end, { edge = true })
  add("dif_extreme_plus_clear", "Di", "visible", D("extreme+", true), function() return true end, { edge = true })

  -- family rows (design, "Family tables")
  if fam == "em" or fam == "fr" then
    chal("chal_randomlocke", "randomlocke", { rnd = true })
    chal("chal_soul_link_random", "soul_link_random", { rnd = true, room = true, duo = true })
    add("story_national_dex", "St", "hidden", S_, function(f)
      if not f:flag(CLEAR) then return false end -- before it only a setting or the randomizer turns the Pokedex on
      if not (K.NAT_FLAG and K.NAT_VAR and K.NAT_MAGIC and K.NAT_VALUE and K.SB2_DEX_MAGIC) then return false end
      local sb2 = f.mem.read32(A.gSaveBlock2Ptr)
      return ewram(sb2) and f.mem.read8(sb2 + K.SB2_DEX_MAGIC) == K.NAT_MAGIC
        and f:var(K.NAT_VAR) == K.NAT_VALUE and f:flag(K.NAT_FLAG)
    end)
    add("story_hm_all", "St", "hidden", S_, function(f)
      if not (K.ITEM_HM01 and K.ITEM_HM08) then return false end
      for item = K.ITEM_HM01, K.ITEM_HM08 do if not f:has(item) then return false end end
      return true
    end)
  end
  if fam == "em" then
    add("story_bike", "St", "hidden", S_, function(f) return f:flag(named.FLAG_RECEIVED_BIKE) end)
    add("col_both_bikes", "Co", "visible", S_, function(f) return f:has(BIKES[1]) and f:has(BIKES[2]) end)
    add("col_feebas", "Co", "visible", S_, function(f) return owned(f, national_of(f, K.SPECIES_FEEBAS)) end)
    add("col_johto_starter", "Co", "hidden", S_, function(f)
      for _, sp in ipairs(JOHTO) do
        if owned(f, national_of(f, sp)) then return true end
      end
      return false
    end)
  end
  if fam == "fr" then
    add("dex_kanto_complete", "Co", "visible", S_, function(f)
      for n = 1, 150 do if not owned(f, n) then return false end end
      return true
    end)
    add("story_bike", "St", "hidden", S_, function(f) return f:has(K.ITEM_BICYCLE) end)
    add("fun_coin_case", "Fu", "hidden", S_, function(f) return f:flag(named.FLAG_GOT_COIN_CASE) end)
  end
  if fam == "fr" then
    add("story_ss_ticket", "St", "hidden", S_, function(f) return f:flag(named.FLAG_GOT_SS_TICKET) end)
    add("col_rods", "Co", "visible", S_, function(f)
      return f:flag(named.FLAG_GOT_OLD_ROD) and f:flag(named.FLAG_GOT_GOOD_ROD) and f:flag(named.FLAG_GOT_SUPER_ROD)
    end)
  end
  -- the hack's own rows: lua/data/<id>/achieve.lua, generated by tools/gen-achieve.mjs from tools/games/<id>.mjs `achieve`.
  -- The ledger keeps bit i = own_mode.flags[i + 1] at the first battle; syms.own_mode_* are 1-based indexes (or false)
  local function mode_on(f, idx) return type(idx) == "number" and f.ledger and f.ledger.modebits & (1 << (idx - 1)) ~= 0 end
  for _, row in ipairs(extras and extras.rows or {}) do
    local rule = S_
    if row.rule == "X" then rule = X(row.preset, { unchanged = row.unchanged })
    elseif row.rule == "D" then rule = D(row.level); rule.mode = row.mode end
    add(row.id, row.group, row.shown, rule, function(f)
      for _, name in ipairs(row.flags or {}) do
        if not (named[name] and f:flag(named[name])) then return false end
      end
      if row.rnd and not rnd_on(f) then return false end
      if row.mode then
        local idx = syms["own_mode_" .. row.mode]
        if row.steady then
          if type(idx) ~= "number" then return false end
          if f.ledger then return mode_on(f, idx) and not f.ledger.mode_changed end
          local flag = syms.own_mode and syms.own_mode.flags and syms.own_mode.flags[idx]
          return flag ~= nil and f:flag(flag) -- an old save has no ledger: the mode as it is now
        end
        return mode_on(f, idx)
      end
      return true
    end, { edge = row.edge, mode = row.label })
  end
  return cat
end

-- ---- the looker --------------------------------------------------------------------------------------------------

local Ach = {}
Ach.__index = Ach

--- opts.family forces a family ("em", "fr", "rr41"); the default is the loaded game's (M.family)
---@param mem table memory accessor
---@param save table save-data reader
---@param opts? table
---@return table tracker
function M.new(mem, save, opts)
  opts = opts or {}
  local fam = opts.family or M.family(syms, require("data.flags"))
  local self = setmetatable({ mem = mem, save = save, family = fam, fired = {}, events = {}, seq = 0, q = {}, base = {}, wins = 0,
    caught = 0, minutes = 0, ident = nil, prev_clear = nil, last_min = nil, last_caught = nil }, Ach)
  self.cat = fam and M.catalogue(fam) or {}
  self.by_id = {}
  for _, e in ipairs(self.cat) do self.by_id[e.id] = e end
  return self
end

--- Lists the achievement ids of the catalogue in order.
---@return string[]
function Ach:ids()
  local out = {}
  for _, e in ipairs(self.cat) do out[#out + 1] = e.id end
  return out
end

--- A pair event the caller saw (the caller wires these): kind "pair_win" ({ opponent = trainer id }), "trade", "gift". They count at the
--- next look and only if the two saves are in a room then (P rules).
---@param kind string "pair_win", "trade" or "gift"
---@param o? table event data (`opponent` for "pair_win")
function Ach:note(kind, o)
  -- o.with: the partner's cheat bit (true / false) when the caller knows the event happened with them
  if o and o.with ~= nil then self.q.with = o.with end
  if kind == "pair_win" then
    self.wins = self.wins + 1
    self.q.win = true
    local prs = require("data.pairs")
    local row = o and o.opponent and prs[o.opponent]
    -- (a leader is told by the pairing's kind; one with no pairing is never fought in a pair battle)
    if row and (row[2] == 4 or (row[2] == 1 and self.family ~= "rr41")) then self.q.leader = true end
  elseif kind == "trade" or kind == "gift" then
    self.q[kind] = true
  end
end

--- Pair battles won, from the noted events or the caller's counters.
---@return integer
function Ach:pair_won() return math.max(self.wins, self.ctx and self.ctx.pair and self.ctx.pair.won or 0) end
--- Pokemon caught together, from the noted events or the caller's counters.
---@return integer
function Ach:pair_caught() return math.max(self.caught, self.ctx and self.ctx.pair and self.ctx.pair.caught or 0) end
--- Minutes played together, from the noted events or the caller's counters.
---@return integer
function Ach:pair_minutes() return math.max(self.minutes, self.ctx and self.ctx.pair and self.ctx.pair.minutes or 0) end

-- who the save is: name and trainer id; another save (or an older copy of this one) starts the edge baselines again
local function identity(mem)
  local sb2 = mem.read32(A.gSaveBlock2Ptr)
  if not ewram(sb2) then return nil end
  return mem.readRange(sb2, 8) .. string.format("%04x%04x", mem.read16(sb2 + 0x0A), mem.read16(sb2 + 0x0C))
end

function Ach:_reset(first)
  self.prev_clear, self.last_min, self.last_caught, self.base = nil, nil, nil, {}
  if first then return end -- the first look: events the caller noted before it belong to this save
  self.wins, self.caught, self.minutes = 0, 0, 0
  self.q = {}
end

--- One look. ctx (all optional): room (true when this save and the partner's are together in a room), partner_cheat (the partner's
--- clean/assisted bit: Coop's "ac" message), hold (true while that bit is still on its way: a pair rule fires nothing and the
--- noted pair events are kept for the next look), seat (0/1/2),
--- pair = { won, caught, minutes } (the pair's counters when the caller keeps them). Returns the new events (a list, maybe empty).
---@param ctx? table
---@return table[] the new unlock events
function Ach:tick(ctx)
  local out = {}
  if #self.cat == 0 then return out end
  ctx = ctx or {}
  self.ctx = ctx
  local f = setmetatable({ self = self, ctx = ctx, mem = self.mem, save = self.save }, FACT)
  if not f.flags then return out end -- no game loaded
  local id, minutes = identity(self.mem), f.minutes
  if id ~= self.ident or (minutes and self.last_min and minutes < self.last_min) then self:_reset(self.ident == nil) end
  self.ident = id
  -- the name and the visible trainer ID of the save the counts come from
  local sb2 = self.mem.read32(A.gSaveBlock2Ptr)
  self.who = ewram(sb2) and { name = require("lib.trade").untext(self.mem.readRange(sb2, 7):match("^[^\255]*")),
    tid = self.mem.read16(sb2 + 0x0A) } or nil

  -- edges: the game clear, the duel wins, and what the pair did while together
  local clear = f:flag(CLEAR) and 1 or 0
  f.clear_edge = self.prev_clear == 0 and clear == 1
  -- held (the partner's bit is not here yet): the edge is still there at the next look
  if not ctx.hold then self.prev_clear = clear end
  local duel = K.VAR_COOP_DUEL_WINS and f:var(K.VAR_COOP_DUEL_WINS) or 0
  f.duel_up = self.base.duel ~= nil and duel > self.base.duel
  if not ctx.hold or self.base.duel == nil then self.base.duel = duel end -- held: a win is kept too; the first look is the baseline
  local caught = f:stat(STAT.POKEMON_CAPTURES)
  if ctx.room then
    if minutes and self.last_min and minutes > self.last_min and minutes - self.last_min <= 5 then
      self.minutes = self.minutes + minutes - self.last_min
    end
    if self.last_caught and caught > self.last_caught and caught - self.last_caught <= 6 then
      self.caught = self.caught + caught - self.last_caught
    end
  end
  self.last_min, self.last_caught = minutes, caught

  for _, e in ipairs(self.cat) do
    if not self.fired[e.id] and (f.clear_edge or not e.edge) and e.test(f) then
      local v = verdict(f, e.rule)
      if v then
        self.fired[e.id] = true
        self.seq = self.seq + 1
        local ev = { id = e.id, n = self.seq, as = v == "assisted" and 1 or nil, seat = ctx.seat or (f.ledger and f.ledger.seat) or 0 }
        if e.rule.class == "D" and f.ledger then ev.mode, ev.mv = f.ledger.modebits, f.ledger.mvar end
        out[#out + 1] = ev
        self.events[#self.events + 1] = ev
        -- the window never drops an event of this look: a save met far into the game unlocks dozens at once
        while #self.events > math.max(M.KEEP, #out) do table.remove(self.events, 1) end
      end
    end
  end
  self.counts = self:_counts(f)
  if not ctx.hold then self.q = {} end -- hold: the partner's bit is not here yet, the pair events wait for the next look
  return out
end

-- The counters of the still locked counting achievements, each cut at the largest goal that still waits for it. A difficulty one
-- counts only in a run that can still earn it, and the pair's own counters only while the two are together (apart, this game has
-- none of them and the portal keeps the last ones it was told).
local PAIR_KEY = { pw = true, pc = true, pm = true }
function Ach:_counts(f)
  local n = {}
  for _, e in ipairs(self.cat) do
    local c = e.count
    if c and not self.fired[e.id] and (f.ctx.room or not PAIR_KEY[c.key]) and (e.rule.class ~= "D" or verdict(f, e.rule)) then
      n[c.key] = math.max(n[c.key] or 0, math.max(0, math.min(math.floor(c.get(f) or 0), c.goal)))
    end
  end
  return n
end

--- How far the locked counting achievements are, as of the last look: `{ n = { key = count }, who, tid }` and a string that
--- changes exactly when it does; nil before the first look of a game.
---@return table|nil progress
---@return string|nil signature
function Ach:progress()
  if not (self.who and self.counts and next(self.counts)) then return nil end
  local keys, sig = {}, {}
  for k in pairs(self.counts) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do sig[#sig + 1] = k .. self.counts[k] end
  return { n = self.counts, who = self.who.name, tid = self.who.tid }, self.who.name .. self.who.tid .. " " .. table.concat(sig, " ")
end

--- What the status line carries: nil until something unlocked this session
---@return table|nil `{ seq, ev, fam }`
function Ach:view()
  if self.seq == 0 then return nil end
  local ev = {}
  for i, e in ipairs(self.events) do ev[i] = e end
  return { seq = self.seq, ev = ev, fam = self.family }
end

return M
