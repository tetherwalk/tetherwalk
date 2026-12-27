-- SPDX-License-Identifier: GPL-3.0-or-later

-- The run record "RUN1" (the run ledger): 64 bytes at the save home + 0xC0 (the same offset on every engine: it sits in the
-- shared 384 bytes), 24 used (the creation digest is at +0x12). The record is the SAVE's: it is written into the game's own memory, so the START > SAVE and every
-- checkpoint carry it, and a save made before the record existed simply has no magic (an "old save": no badge, S/P/M achievements unaffected).
--
-- What it answers: was this run started on Extreme and kept there? From the first battle on, at every battle start, the rules in force
-- are compared with the ones of the first battle (lowered AI, an easier option, another mode); a manual load of a checkpoint is
-- counted into the loaded save; the game clear (credits) marks it done. The badge is read from the record, never kept anywhere else.
--
-- Ownership: this module writes creation, the first-battle fields, bits b0-b3 and b5-b7 and the manual-load counter; the setters of the
-- fields left to this module (preset +0x0D, seat +0x0E, randomizer +0x0F, measured options +0x11, preset_broken b4) are here
-- too, beside the creation, so there is ONE record. The leaders byte (+0x10) is set with M.set_leaders below. Reading is
-- lib/achieve.lua's M.ledger (one accessor); nothing here keeps state of its own.
local achieve = require("lib.achieve")
local cheats = require("lib.cheats")
local policy = require("lib.flagpolicy")
local rules = require("lib.rules")
local aiplus = require("lib.aiplus")
local syms = require("data.symbols")
local K = syms.const
local ok_flags, flags = pcall(require, "data.flags")

local M = {}
M.OFF, M.BYTES, M.MAGIC, M.VERSION = achieve.RUN.OFF, achieve.RUN.BYTES, achieve.RUN.MAGIC, achieve.RUN.VERSION
M.SIZE = 0x40 -- the whole reserved record (+0xC0..+0xFF); the bytes after M.BYTES stay zero
M.BIT, M.AI, M.MEASURED = achieve.BIT, achieve.AI, achieve.MEASURED
M.LOADS_MAX = 255

-- offsets inside the record
local F = { VERSION = 4, BITS = 5, AI = 6, CAT = 7, PLUS = 8, MODE = 9, MVAR = 10, LOADS = 12, PRESET = 13, SEAT = 14, RND = 15,
  LEADERS = 16, MEASURED = 17,
  DVER = 18, DFLAGS = 19, DIGEST = 20 } -- the creation digest (M.set_digest), in bytes that were reserved and zero
M.F = F
local NONE = 0xFF

-- The AI levels in order of strength. no game has a level of its own above its top real one (achieve.top_value: Hard, or
-- Original on Radical Red), so the record keeps the top level, and any level above it, as 4 (the badge's level); the portal sends
-- the top level for a pick of Extreme, and this keeps the record right for a client that still sends it. Where the game has no
-- badge (achieve.badge_available, Radical Red) a level at or above Original is stored as the top level itself (2), never 4, so no new
-- record earns it by its level; one that holds a 4 from before keeps its badge (achieve.is_top), and X-RR5: a run played with Extreme+ earns it
-- by the record's Extreme+ key (achieve.started_top, plus_badge).
M.LEVEL = { very_easy = 0, easy = 1, original = 2, hard = 3, extreme = 4 }
M.CATS = { "route", "gym", "leader", "rival", "evil", "elite", "post" }
local function level(name)
  local v = M.LEVEL[name]
  if v and v >= achieve.top_value() then
    return achieve.badge_available() and M.AI.extreme or achieve.top_value()
  end
  return v
end

-- ---- the record's place ---------------------------------------------------------------------------------------------------

-- the base of the record (Save:home() + OFF), or nil. Save:home() is the one that clears a home that is not ours yet.
local function base(save)
  local h = save:home()
  return h and h + M.OFF or nil
end

local function present(mem, a)
  return mem.readRange(a, 4) == M.MAGIC and mem.read8(a + F.VERSION) == M.VERSION
end

-- the record's base if there is one (the magic and the version), else nil
local function find(save)
  local a = base(save)
  if a and present(save.mem, a) then return a end
  return nil
end

--- Whether the loaded game holds a run record.
---@param save table lib/save.lua object
---@return boolean
function M.exists(save) return find(save) ~= nil end

local function put(mem, a, str)
  for i = 1, #str do mem.write8(a + i - 1, str:byte(i)) end
end

-- ---- creation ---------------------------------------------------------------------------------------------------------------

--- Writes the record when the home has none: the first look at a game that is in memory. o = { preset = index (0 none), seat = 0 solo / 1
--- host / 2 guest }. born_fresh is "no starter yet" (FLAG_SYS_POKEMON_GET clear): a game that is already under way when the record
--- appears can never earn the badge. Returns true when it created one.
---@param save table lib/save.lua object
---@param o table { present, ... } creation options
---@return boolean created
function M.ensure(save, o)
  local a = base(save)
  if not a or present(save.mem, a) then return false end
  o = o or {}
  local mem = save.mem
  for i = 0, M.SIZE - 4, 4 do mem.write32(a + i, 0) end
  local fresh = K.FLAG_SYS_POKEMON_GET and save:flag(K.FLAG_SYS_POKEMON_GET) == 0
  put(mem, a, M.MAGIC)
  mem.write8(a + F.VERSION, M.VERSION)
  mem.write8(a + F.BITS, fresh and M.BIT.born_fresh or 0)
  mem.write8(a + F.AI, NONE)
  mem.write8(a + F.CAT, NONE)
  mem.write8(a + F.PRESET, o.preset or 0)
  mem.write8(a + F.SEAT, o.seat or 0)
  return true
end

-- ---- what a battle start compares ---------------------------------------------------------------------------------------------

--- The rules' AI in one number: the effective level 0-4 (the weakest category with Custom), plus the record's two bytes (ai = the
--- ai_level index, cat = Custom's lowest category). The old trainer_ai wins while it is not "original" (lib/tweaks.lua ai_value).
---@param r table rules in force
---@return table level { ai, cat, eff }
function M.ai_of(r)
  local legacy = r.trainer_ai
  if legacy == "smart" then return { ai = 3, cat = NONE, eff = level("hard") } end
  if legacy == "random" then return { ai = 0, cat = NONE, eff = 0 } end
  local lv = r.ai_level or "original"
  if lv == "custom" then
    local low
    for _, c in ipairs(M.CATS) do
      local v = level(r["ai_cat_" .. c] or "original") or 2
      if not low or v < low then low = v end
    end
    return { ai = M.AI.custom, cat = low, eff = low }
  end
  local v = level(lv) or 2
  return { ai = v, cat = NONE, eff = v }
end

-- The easier options of the design: true when one is in force
local EASIER = {
  friendly_fire = function(v) return v == false end,
  catch_mult = function(v) return type(v) == "number" and v > 100 end,
  catch_min = function(v) return tonumber(v) ~= nil end,
  wild_level = function(v) return type(v) == "number" and v < 0 end,
  exp_mult = function(v) return type(v) == "number" and v > 100 end,
  exp_pair = function(v) return type(v) == "number" and v > 175 end,
  exp_p1 = function(v) return type(v) == "number" and v > 100 end,
  exp_p2 = function(v) return type(v) == "number" and v > 100 end,
  evs = function(v) return v == "double" end,
  money_mult = function(v) return type(v) == "number" and v > 100 end,
  money_loss = function(v) return type(v) == "number" and v < 50 end,
  shop_price = function(v) return type(v) == "number" and v < 100 end,
  held_restore = function(v) return v == true end,
  trainer_level = function(v) return type(v) == "number" and v < 0 end,
  trainer_ai = function(v) return v == "random" end,
  wipe = function(v) return v == "retry" end,
  conv_heal = function(v) return v == true end,
  conv_pc = function(v) return v == true end,
  conv_repel = function(v) return v == true end,
  conv_candies = function(v) return v == true end,
}
-- a chosen starter, whichever it is
for _, k in ipairs({ "starter_1", "starter_2", "starter_3" }) do EASIER[k] = function(v) return type(v) == "number" and v > 0 end end
M.EASIER = EASIER
M.PAIR_ONLY = { exp_p1 = true, exp_p2 = true, exp_pair = true, money_loss = true, wipe = true }
function M.easier(r, room)
  for k, f in pairs(EASIER) do
    if not (room == false and M.PAIR_ONLY[k]) and f(r[k]) then return true, k end
  end
  return false
end

-- Extreme+ is a second key the record keeps: 1 when the run plays it in its pair battles (rules.extreme_plus: the switch on, the
-- Extreme level, a game with the oracle), else 0. Turning it off, or lowering the level to Hard, later sets plus_dropped.
local function plus_of(r) return rules.extreme_plus(r, aiplus.capable()) and 1 or 0 end
-- Extreme+ plays only in pair battles (aiplus_play.SOLO = false), so a first battle played alone (room == false) must not record
-- plus = 1. It writes PLUS_PENDING (2, the same byte: no layout change) when the rule would say 1; the first battle that has a room (or a
-- pair) turns it into 1, so a run whose partner joins later still earns the badge, and a run played all alone ends on 2, which is not 1.
-- Readers that ask `plus == 1` (achieve.lua's D rule) treat 2 as not Extreme+. room nil (unknown) records the rule's value directly.
local PLUS_PENDING = 2
M.PLUS_PENDING = PLUS_PENDING
local function plus_first(r, pair, room)
  local p = plus_of(r)
  if p == 1 and room == false and not pair then return PLUS_PENDING end
  return p
end

--- The hack mode now: bit i = own_mode.flags[i + 1] and own_mode.vars[1]'s value (the games without an own_mode give 0, 0)
---@param save table lib/save.lua object
---@return integer bits
---@return integer vars
function M.mode_of(save)
  local om = syms.own_mode
  if type(om) ~= "table" then return 0, 0 end
  local bits = 0
  for i, id in ipairs(om.flags or {}) do
    if i <= 8 and save:flag(id) == 1 then bits = bits | (1 << (i - 1)) end
  end
  local v = 0
  local var = (om.vars or {})[1]
  if var then v = save:var(var - policy.VARS_START) or 0 end
  return bits, v
end

--- The randomizer now: on the CFRU games bit i = own_rnd.flags[i + 1]; on Emerald and FireRed bit 0 = an app randomizer option is on
---@param save table lib/save.lua object
---@param r table rules in force
---@return integer bits
function M.rnd_of(save, r)
  local own = syms.own_rnd
  if type(own) == "table" and own.flags then
    local bits = 0
    for i, id in ipairs(own.flags) do
      if i <= 8 and save:flag(id) == 1 then bits = bits | (1 << (i - 1)) end
    end
    return bits
  end
  for k, v in pairs(r or {}) do
    if type(k) == "string" and k:find("^rnd_") and k ~= "rnd_seed" and k ~= "rnd_room" and v ~= "off" and v ~= false and v ~= 0 and v ~= nil then
      return 1
    end
  end
  return 0
end

-- ---- the battle start --------------------------------------------------------------------------------------------------------

--- A battle has just begun (the main callback became BattleMainCB2). r = the rules in force, pair = a 2v2 battle with the partner,
--- room = the run is in a room (nil when the caller does not know; false: solo, the pair's rules do not count, see M.easier).
--- The first one writes the first-battle fields; every one compares. Returns the bits after, or nil when there is no record.
---@param save table lib/save.lua object
---@param r table
---@param pair boolean? a pair battle
---@param room boolean?
---@return integer? bits
function M.battle(save, r, pair, room)
  local a = find(save)
  if not a then return nil end
  local mem = save.mem
  local bits = mem.read8(a + F.BITS)
  local now = M.ai_of(r)
  local mode, mvar = M.mode_of(save)
  if bits & M.BIT.first_battle == 0 then
    mem.write8(a + F.AI, now.ai)
    mem.write8(a + F.CAT, now.cat)
    mem.write8(a + F.PLUS, plus_first(r, pair, room))
    mem.write8(a + F.MODE, mode)
    mem.write16(a + F.MVAR, mvar)
    mem.write8(a + F.RND, M.rnd_of(save, r))
    bits = bits | M.BIT.first_battle
  else
    local ai, cat = mem.read8(a + F.AI), mem.read8(a + F.CAT)
    local first = ai == M.AI.custom and cat or ai
    local eff = now.eff
    if pair and r.ai_pair and r.ai_pair ~= "level" then -- a pair rule can lower the AI of the pair battles only
      local p = level(r.ai_pair)
      if p and p < eff then eff = p end
    end
    if first < NONE and eff < first then bits = bits | M.BIT.level_lowered end
    if mode ~= mem.read8(a + F.MODE) or mvar ~= mem.read16(a + F.MVAR) then bits = bits | M.BIT.mode_changed end
    local pl, now_plus = mem.read8(a + F.PLUS), plus_of(r)
    if (pl == 1 or pl == PLUS_PENDING) and now_plus == 0 then bits = bits | M.BIT.plus_dropped end
    if pl == PLUS_PENDING and now_plus == 1 and (pair or room == true) then mem.write8(a + F.PLUS, 1) end
  end
  if M.easier(r, pair or room) then bits = bits | M.BIT.easier end
  mem.write8(a + F.BITS, bits)
  return bits
end

--- The game clear is on screen (FLAG_SYS_GAME_CLEAR set): the record has seen the credits. Returns true when it just set the bit.
---@param save table lib/save.lua object
---@return boolean changed
function M.credits(save)
  local a = find(save)
  local named = ok_flags and flags.named
  local id = named and named.FLAG_SYS_GAME_CLEAR
  if not (a and id) or save:flag(id) ~= 1 then return false end
  local bits = save.mem.read8(a + F.BITS)
  if bits & M.BIT.credits ~= 0 then return false end
  save.mem.write8(a + F.BITS, bits | M.BIT.credits)
  return true
end

-- ---- loads ------------------------------------------------------------------------------------------------------------------

-- What a load must not erase, read BEFORE the state is loaded: the manual-load count and the bits that only ever void
-- (lowered, easier, preset broken, mode changed, Extreme+ dropped). nil when there is no record in the game as it is.
local STICKY = M.BIT.level_lowered | M.BIT.easier | M.BIT.preset_broken | M.BIT.mode_changed | M.BIT.plus_dropped
-- The run a record belongs to: its trainer id (SaveBlock2 + 0x0A, four bytes, not 4-aligned).
local function run_id(save)
  local mem = save.mem
  local sb2 = mem.read32(syms.addr.gSaveBlock2Ptr)
  local id = 0
  for i = 3, 0, -1 do id = (id << 8) | mem.read8(sb2 + 0x0A + i) end
  return id
end

--- What a load must not erase, read before the state is loaded: the manual-load count and the sticky bits.
---@param save table lib/save.lua object
---@return table? sticky { loads, sticky, run }
function M.before_load(save)
  local a = find(save)
  if not a then return nil end
  return { loads = save.mem.read8(a + F.LOADS), sticky = save.mem.read8(a + F.BITS) & STICKY, run = run_id(save) }
end

--- A state was loaded. The counter is written into the loaded game's record (so loading an older copy cannot erase the loads): the
--- larger of the two counts, plus one when the load was a manual one (a pick on the Saves screen); the voiding bits of the game
--- as it was are carried over. An auto-reconnect load (the newest checkpoint both have, a retry after a wipe) adds nothing.
--- Nothing is carried into another run's state (another trainer id): a manual load of it still counts one.
--- The record is created first if the loaded state has none. Returns the loads written, or nil (no home).
---@param save table lib/save.lua object
---@param before table? result of M.before_load
---@param manual boolean? a manual load
---@param o table?
---@return integer? loads
function M.after_load(save, before, manual, o)
  M.ensure(save, o)
  local a = find(save)
  if not a then return nil end
  local mem = save.mem
  if before and before.run and before.run ~= run_id(save) then before = nil end
  local loads = math.max(before and before.loads or 0, mem.read8(a + F.LOADS))
  if manual then loads = math.min(loads + 1, M.LOADS_MAX) end
  mem.write8(a + F.LOADS, loads)
  if before and before.sticky ~= 0 then
    mem.write8(a + F.BITS, mem.read8(a + F.BITS) | before.sticky)
  end
  return loads
end

-- ---- the setters here --------------------------------------------------------------------------------------------

--- b4 `preset_broken`: a key a challenge preset set changed after the start
---@param save table lib/save.lua object
---@return boolean
function M.preset_broken(save)
  local a = find(save)
  if not a then return false end
  local bits = save.mem.read8(a + F.BITS)
  if bits & M.BIT.preset_broken ~= 0 then return false end
  save.mem.write8(a + F.BITS, bits | M.BIT.preset_broken)
  return true
end

--- +0x0D: the preset (an index of achieve.PRESETS, 0 none) of a record that was just created
---@param save table lib/save.lua object
---@param index integer
---@return boolean
function M.set_preset(save, index)
  local a = find(save)
  if not a then return false end
  save.mem.write8(a + F.PRESET, math.max(0, math.min(255, index or 0)))
  return true
end

--- The index of a preset id in achieve.PRESETS (append-only), 0 for none or an unknown id
---@param id string?
---@return integer
function M.preset_index(id)
  for i, p in ipairs(achieve.PRESETS) do
    if p == id then return i end
  end
  return 0
end

--- +0x11: a measured option acted (achieve.MEASURED key). True the first time.
---@param save table lib/save.lua object
---@param key string achieve.MEASURED key
---@return boolean first
function M.note_measured(save, key)
  local bit = M.MEASURED[key]
  local a = bit and find(save)
  if not a then return false end
  local v = save.mem.read8(a + F.MEASURED)
  if v & bit ~= 0 then return false end
  save.mem.write8(a + F.MEASURED, v | bit)
  return true
end

--- +0x10: the leaders beaten as a pair, bit i = badge i + 1's
---@param save table lib/save.lua object
---@param bit integer 0-7
---@return boolean
function M.set_leaders(save, bit)
  local a = find(save)
  if not a or bit < 0 or bit > 7 then return false end
  local v = save.mem.read8(a + F.LEADERS)
  save.mem.write8(a + F.LEADERS, v | (1 << bit))
  return v & (1 << bit) == 0
end

--- A pair battle won: when its trainer is one of the eight gym leaders, their bit is written (the achievement of the eight counts them)
---@param save table lib/save.lua object
---@param id integer? the trainer's id
---@return boolean first
function M.pair_leader(save, id)
  for n = 1, 8 do
    if id and K["GYM_LEADER_" .. n] == id then return M.set_leaders(save, n - 1) end
  end
  return false
end

-- ---- the creation digest (version 2 and the pairing) ---------------
-- +0x12 u8 the digest's version (0: none yet; 1: an older layout, bench builds only; 2: this one); +0x13 u8 bits: b0 the run was made under
-- "hack configuration" (rules hack_config), b1 late (the game had already started when this build first saw it, so the state hashed
-- is the one of that moment, not of the starter); +0x14 u32 FNV-1a over what fixed the run at its starter and that a save keeps: the
-- mod's randomizer (randomizer.encode of the save's RND2), the hack's own randomizer switches (own_rnd.flags bits) with, when one is
-- on, the trainer ID they draw with, the hack's WHOLE configuration state where data/hackcfg.lua has a record for it (every flag bit
-- and var value it names, randomizer.cfg_read) or else M.mode_of (own_mode's flag bits and first var), and b0. Two games that started
-- the same run (the guest takes all of these from the host until its starter: ru, rt) hold the same digest; lib/coop.lua sends it in
-- "hi" (dg) and refuses a partner whose started run holds another. Written once, at the first look at a started game; a record of
-- another version reads as none and is written again (late, as it is seen started).
M.DIGEST_VERSION = 2
M.DIGEST_BIT = { hack = 1, late = 2 }

local function fnv1a(str)
  local h = 0x811C9DC5
  for i = 1, #str do h = ((h ~ str:byte(i)) * 0x01000193) & 0xFFFFFFFF end
  return h
end
M.fnv1a = fnv1a

-- The hack configuration part of the digest: the whole hackcfg state packed (bits, then each var's value), or own_mode's subset
local function mode_part(save)
  local rnd = require("lib.randomizer")
  local st = rnd.cfg_read(save, rules.hack())
  if st then
    local bits, vals = rnd.cfg_pack(st)
    local out = { "C", string.pack("<I2I1", bits, #vals) }
    for _, x in ipairs(vals) do out[#out + 1] = string.pack("<I2", x) end
    return table.concat(out)
  end
  local mode, mvar = M.mode_of(save)
  return "M" .. string.pack("<I1I2", mode, mvar)
end

--- The digest of this game as it is now and the bits it is written with (r = the rules in force)
---@param save table lib/save.lua object
---@param r table? rules in force
---@return integer value
---@return integer bits
function M.digest_of(save, r)
  local rnd = require("lib.randomizer")
  local cfg = rnd.read(save) or rnd.decode("")
  local own, id = 0, 0
  if type(syms.own_rnd) == "table" and syms.own_rnd.flags then
    own = M.rnd_of(save, r)
    local t = own ~= 0 and rnd.TID_SYNC and rnd.tid_read(save)
    id = t and t.id or 0
  end
  local hack = r and r.hack_config == "hack" and 1 or 0
  local str = "G5D2" .. rnd.encode(cfg) .. string.pack("<I1I4", own, id) .. mode_part(save) .. string.pack("<I1", hack)
  return fnv1a(str), hack == 1 and M.DIGEST_BIT.hack or 0
end

--- The record's digest { value, hack, late }, or nil (no record, or none of this version written yet)
---@param save table lib/save.lua object
---@return table? digest
function M.digest(save)
  local a = find(save)
  if not a or save.mem.read8(a + F.DVER) ~= M.DIGEST_VERSION then return nil end
  local bits = save.mem.read8(a + F.DFLAGS)
  return { value = save.mem.read32(a + F.DIGEST), hack = bits & M.DIGEST_BIT.hack ~= 0, late = bits & M.DIGEST_BIT.late ~= 0 }
end

--- Whether the record carries a digest of the current version.
---@param save table lib/save.lua object
---@return boolean
function M.has_digest(save)
  local a = find(save)
  return a ~= nil and save.mem.read8(a + F.DVER) == M.DIGEST_VERSION
end

--- Writes the digest once (late: see above). True when it wrote it now. A record of another version (the older 1) is written over. value,
--- when given, is written instead of this game's own (a guest that started in its host's run takes the host's: lib/coop.lua _digest_write).
---@param save table lib/save.lua object
---@param r table?
---@param late boolean?
---@param value integer?
---@return boolean written
function M.set_digest(save, r, late, value)
  local a = find(save)
  if not a or save.mem.read8(a + F.DVER) == M.DIGEST_VERSION then return false end
  local own, bits = M.digest_of(save, r)
  value = value or own
  local mem = save.mem
  mem.write8(a + F.DFLAGS, bits | (late and M.DIGEST_BIT.late or 0))
  for i = 0, 3 do mem.write8(a + F.DIGEST + i, (value >> (8 * i)) & 0xFF) end
  mem.write8(a + F.DVER, M.DIGEST_VERSION)
  return true
end

-- ---- the badge ------------------------------------------------------------------------------------------------------------

--- The badge a ledger (achieve.ledger) earns: "extreme" (shown as "Hard"; kept to the end), "extreme*" (started at the top level, then lowered, made easier
--- or the hack mode changed), or nil. A run earns nothing when a cheat was ever on, when it was not born at the first frame of the
--- game, when no battle was seen or the credits have not rolled, or when any checkpoint was loaded by hand.
---@param L table? ledger from achieve.ledger
---@param cheat boolean?
---@return "extreme"|"extreme*"|nil badge
function M.badge(L, cheat)
  if cheat or not L or not L.born_fresh or not L.first_battle or not L.credits or L.loads ~= 0 then return nil end
  if not achieve.started_top(L) then return nil end
  if L.level_lowered or L.easier or L.mode_changed then return "extreme*" end
  return "extreme"
end

--- What the status line carries (x.run): the badge, if any, the AI the run started on and what changed. nil without a record or when
--- the run did not begin on Extreme (the status stays as it was at the defaults).
---@param save table lib/save.lua object
---@return table? status
function M.view(save)
  local L = achieve.ledger(save.mem)
  if not L then return nil end
  if not achieve.started_top(L) then return nil end -- only a run that began at the top level has a badge to show
  local v = { badge = M.badge(L, cheats.on(save)), ai = L.ai, loads = L.loads }
  if L.born_fresh then v.fresh = true end
  if L.level_lowered then v.lowered = true end
  if L.easier then v.easier = true end
  if L.credits then v.credits = true end
  return v
end

return M
