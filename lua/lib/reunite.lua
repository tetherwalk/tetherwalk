-- SPDX-License-Identifier: GPL-3.0-or-later

-- Reunite: in story mode "individual" each player has their own story;
-- a reunite copies one of the two stories onto the other game. Pure logic over the raw SaveBlock1 strings (300 bytes of
-- flags, 512 of vars, as lib/flagsync.lua): progress, a digest to tell whether the stories differ, the copy, and the
-- progression items the adopted story assumes.
local policy = require("lib.flagpolicy")
local K = require("data.symbols").const

local M = {}

local function bit(raw, id) return (raw:byte(id // 8 + 1) >> (id % 8)) & 1 end
local function var(raw, idx) return raw:byte(idx * 2 + 1) | (raw:byte(idx * 2 + 2) << 8) end

-- Progress: the share of the story's one-time scenes done, i.e. the distinct "done" flags of the one-time story scripts
-- (kind 2 of data/onetime.lua) that belong to the story (policy ~= 0). floor(100 * set / total).
M.DONE = {}
do
  local seen = {}
  for _, e in ipairs(require("data.onetime")) do
    if e[3] == 2 and e[2] ~= 0 and not seen[e[2]] and policy.base(e[2]) ~= 0 then
      seen[e[2]] = true
      M.DONE[#M.DONE + 1] = e[2]
    end
  end
  table.sort(M.DONE)
end

--- Story progress, 0..100: the share of the milestone flags that are set.
---@param flags string raw flag block
---@return integer percent
function M.progress(flags)
  local n = 0
  for _, id in ipairs(M.DONE) do n = n + bit(flags, id) end
  return #M.DONE > 0 and (100 * n) // #M.DONE or 0
end

-- The badge of each Gym Leader's mark, by flag (as lib/flagsync.lua). A mark without its badge is a battle cut before the script gave
-- it: no part of a story, it would close the Leader for good in the game that takes it. Versions up to 0.1.0-alpha.4 read it like any
-- other flag: with one of them in the room (`old`, Coop:_reunite_old) both sides do, or the two would never agree on having one story.
local BADGE_OF = {}
for n = 1, 8 do
  local id = K["GYM_LEADER_" .. n]
  if id then BADGE_OF[K.TRAINER_FLAGS_START + id] = K.BADGE1_FLAG + n - 1 end
end
local function story_bit(raw, id, old)
  local badge = not old and BADGE_OF[id]
  return badge and bit(raw, badge) == 0 and 0 or bit(raw, id)
end

-- Radical Red's step on the bedroom stairs is each player's own since then; those versions hold it as shared story
-- (and so are Emerald's cable car and FireRed's credits, shared up to 0.1.0-alpha.5)
local ONCE_SHARED = {}
if K.RR_VAR_NO_SAVE_DONE then ONCE_SHARED[K.RR_VAR_NO_SAVE_DONE - policy.VARS_START] = true end
for _, id in ipairs(policy.once_shared) do ONCE_SHARED[id - policy.VARS_START] = true end
local ONCE_FLAGS = {}
for _, id in ipairs(policy.once_flags) do ONCE_FLAGS[id] = true end
local function story_flag(id, old) return policy.base(id) == 1 or (old and ONCE_FLAGS[id] == true) end
local function story_var(i, old) return policy.base_var(i) or (old and ONCE_SHARED[i] == true) end

-- Takes out of the two blocks what is each player's own (lib/coop/continue_marks.lua sets it: M.plain)
M.plain = nil

local last_in, last_old, last_out
--- The story's fingerprint: FNV-1a (32 bit) over the one-time flags (policy 1) and the shared vars. Policy 2 toggles are left out: they flip with map changes and would make two equal stories look different; and so are a Leader's mark without its badge, which M.copy leaves behind, and what each player collects for themselves (M.plain). The last result is cached.
---@param flags string raw flag block
---@param vars string raw var block
---@param old? boolean as versions up to 0.1.0-alpha.4 compute it
---@return integer hash 32-bit FNV-1a
function M.digest(flags, vars, old)
  local key = flags .. vars
  old = old and true or false
  if key == last_in and old == last_old then return last_out end
  if M.plain and not old then flags, vars = M.plain(flags, vars) end
  local h = 0x811C9DC5
  local function mix(b) h = ((h ~ b) * 0x01000193) & 0xFFFFFFFF end
  for id = 0, policy.FLAGS_COUNT - 1 do
    if story_flag(id, old) then mix(story_bit(flags, id, old)) end
  end
  for i = 0, policy.VARS_COUNT - 1 do
    if story_var(i, old) then local v = var(vars, i); mix(v & 0xFF); mix(v >> 8) end
  end
  last_in, last_old, last_out = key, old, h
  return h
end

--- What to write so `mine` holds exactly the story of `theirs`: every story flag (policy ~= 0, set and clear) and every shared var that differs. Badges are story flags, so they travel too; a Leader's mark without its badge counts as clear.
---@param mine table { flags, vars } raw blocks of this game
---@param theirs table { flags, vars } raw blocks of the story to adopt
---@param old? boolean as versions up to 0.1.0-alpha.4 copy it: the mark too
---@return table[] flags list of { id, value }
---@return table[] vars list of { index, value }
function M.copy(mine, theirs, old)
  local fch, vch = {}, {}
  for id = 0, policy.FLAGS_COUNT - 1 do
    if policy.base(id) ~= 0 or story_flag(id, old) then
      local tb = story_bit(theirs.flags, id, old)
      if tb ~= bit(mine.flags, id) then fch[#fch + 1] = { id, tb } end
    end
  end
  for i = 0, policy.VARS_COUNT - 1 do
    if story_var(i, old) then
      local tv = var(theirs.vars, i)
      if tv ~= var(mine.vars, i) then vch[#vch + 1] = { i, tv } end
    end
  end
  return fch, vch
end

--- What to write so `mine` goes on from the story of `theirs` and undoes nothing of its own ("Continue from my game"): the one-time flags
--- only theirs has, the shared vars theirs holds further on, and theirs' toggles (who stands where), which are only right as a whole.
--- So a game whose own scenes are not all in `theirs` is refused: its toggles and the other's cannot both be in one world.
--- What the two games already keep in step live (`policy.flag` / `policy.var`) is left alone.
---@param mine table { flags, vars } raw blocks of this game
---@param theirs table { flags, vars } raw blocks of the story on offer
---@return table[]? flags list of { id, value }; empty when theirs has nothing new; nil when each story has scenes the other lacks
---@return table[] vars list of { index, value }
function M.onward(mine, theirs)
  local fch, vch, toggles = {}, {}, {}
  for id = 0, policy.FLAGS_COUNT - 1 do
    local p = policy.base(id)
    if p ~= 0 and policy.flag(id) == 0 then
      local tb = bit(theirs.flags, id)
      if tb ~= bit(mine.flags, id) then
        if p == 2 then toggles[#toggles + 1] = { id, tb }
        elseif tb == 1 then fch[#fch + 1] = { id, 1 } end
      end
    end
  end
  local behind = false
  for i = 0, policy.VARS_COUNT - 1 do
    if policy.base_var(i) and not policy.var(i) then
      local tv, mv = var(theirs.vars, i), var(mine.vars, i)
      if tv > mv then vch[#vch + 1] = { i, tv } elseif tv < mv then behind = true end
    end
  end
  if #fch == 0 and #vch == 0 then return {}, {} end
  for _, id in ipairs(M.DONE) do
    if policy.flag(id) == 0 and bit(mine.flags, id) == 1 and bit(theirs.flags, id) == 0 then behind = true end
  end
  if behind then return nil, {} end
  for _, c in ipairs(toggles) do fch[#fch + 1] = c end
  return fch, vch
end

-- The progression items a story assumes: { Emerald's item id, the flag set when the NPC gives it, optional flag that ends the
-- need, the item's name }. pret flags.h / items.h (reference only). HMs and key items only: no TMs, money or Pokémon. A game
-- that renumbered its items (pokeemerald-expansion: ITEM_HM01 682) takes each id from its data by the name; flags
-- are Emerald's on both (1.9.2's flags.h keeps them).
M.ITEMS = {
  { 339, 0x89, nil, "ITEM_HM01" }, -- HM01 Cut (FLAG_RECEIVED_HM_CUT)
  { 340, 0x6E, nil, "ITEM_HM02" }, -- HM02 Fly
  { 341, 0x7A, nil, "ITEM_HM03" }, -- HM03 Surf
  { 342, 0x6A, nil, "ITEM_HM04" }, -- HM04 Strength
  { 343, 0x6D, nil, "ITEM_HM05" }, -- HM05 Flash
  { 344, 0x6B, nil, "ITEM_HM06" }, -- HM06 Rock Smash
  { 345, 0x138, nil, "ITEM_HM07" }, -- HM07 Waterfall
  { 346, 0x7B, nil, "ITEM_HM08" }, -- HM08 Dive
  { 259, 0x5A, nil, "ITEM_MACH_BIKE" }, -- Mach Bike (FLAG_RECEIVED_BIKE; the Acro Bike counts as having it, lib/gifts.lua)
  { 262, 0x101, nil, "ITEM_OLD_ROD" }, -- Old Rod
  { 263, 0xE3, nil, "ITEM_GOOD_ROD" }, -- Good Rod
  { 264, 0x98, nil, "ITEM_SUPER_ROD" }, -- Super Rod
  { 268, 0x5E, nil, "ITEM_WAILMER_PAIL" }, -- Wailmer Pail
  { 273, 0x5F, nil, "ITEM_POKEBLOCK_CASE" }, -- Pokéblock Case
  { 279, 0xDD, nil, "ITEM_GO_GOGGLES" }, -- Go-Goggles
  { 288, 0x11D, nil, "ITEM_DEVON_SCOPE" }, -- Devon Scope
  { 265, 0x123, nil, "ITEM_SS_TICKET" }, -- S.S. Ticket
  { 260, 0x102, nil, "ITEM_COIN_CASE" }, -- Coin Case
  { 271, 0xD0, nil, "ITEM_BASEMENT_KEY" }, -- Basement Key (FLAG_GOT_BASEMENT_KEY_FROM_WATTSON)
  { 280, 0x73, 0xE5, "ITEM_METEORITE" }, -- Meteorite, until handed to Prof. Cozmo (he gives TM27: data/onetime.lua)
  { 375, 0xD4, nil, "ITEM_MAGMA_EMBLEM" }, -- Magma Emblem (set with FLAG_RECEIVED_RED_OR_BLUE_ORB at Mt. Pyre's summit)
  { 269, 0x8F, 0x95, "ITEM_DEVON_PARTS" }, -- Devon Goods, until delivered to Capt. Stern
  { 274, 0xBC, 0xBD, "ITEM_LETTER" }, -- Letter (with the PokéNav), until delivered to Steven
}

-- The same for games whose flags come from data/flags.lua `named` (FireRed): { item id, flag name, optional flag name that ends the
-- need, optional second flag name }. Names the game does not have are skipped, so Emerald (which uses ITEMS) is untouched. The second
-- flag must be set too for the item to count as given: a new game hides the Silph Scope from the start, so its hide flag says "picked
-- up" only once the Rocket Hideout is won. Items whose scripts ask for the flag and not the bag (Tea, Card Key, Secret Key, Gold Teeth)
-- are not here: nobody is stopped without them.
M.ITEMS_NAMED = {
  { 339, "FLAG_GOT_HM01" }, { 340, "FLAG_GOT_HM02" }, { 341, "FLAG_GOT_HM03" }, { 342, "FLAG_GOT_HM04" }, { 343, "FLAG_GOT_HM05" },
  { 344, "FLAG_GOT_HM06" }, { 262, "FLAG_GOT_OLD_ROD" }, { 263, "FLAG_GOT_GOOD_ROD" }, { 264, "FLAG_GOT_SUPER_ROD" },
  { 260, "FLAG_GOT_COIN_CASE" }, { 265, "FLAG_GOT_SS_TICKET" }, { 360, "FLAG_GOT_BICYCLE" }, { 350, "FLAG_GOT_POKE_FLUTE" },
  { 261, "FLAG_GOT_ITEMFINDER" }, { 362, "FLAG_GOT_VS_SEEKER" }, { 359, "FLAG_HIDE_SILPH_SCOPE", nil, "FLAG_HIDE_CELADON_ROCKETS" },
}

-- The Gym Leaders' TMs: { item id, the flag set when the Leader gives it }, only with the rule leader_tm_late (M.leader_tms, set
-- by lib/coop/rules.lua with the host's rule). Read off each Leader's script in the ROMs. Radical Red's Leaders set other flags, so
-- it has no list: there only the delivery while both are connected (Coop:_gifts_out) reaches a partner who is away.
M.leader_tms = false
M.LEADER_TMS = { -- Emerald
  { 327, 0xA5 }, { 296, 0xA6 }, { 322, 0xA7 }, { 338, 0xA8 }, { 330, 0xA9 }, { 328, 0xAA }, { 292, 0xAB }, { 291, 0xAC },
}
M.LEADER_TMS_FRLG = {
  { 327, 0x254 }, { 291, 0x297 }, { 322, 0x231 }, { 307, 0x293 }, { 294, 0x259 }, { 292, 0x29A }, { 326, 0x24E }, { 314, 0x298 },
}
local function leader_list(any)
  if not (any or M.leader_tms) or K.CFRU_EXT_FLAGS then return {} end
  if policy.named.FLAG_GOT_HM01 then return M.LEADER_TMS_FRLG end
  return (K.ITEM_HM01 == nil or K.ITEM_HM01 == M.ITEMS[1][1]) and M.LEADER_TMS or {}
end

--- The flag a Gym Leader sets once their TM is given, and which Gym it is (1..8); nil with the rule off, for any other item, and in a
--- game with no list. The lists go in the order of the Gyms.
---@param item integer
---@param any boolean? with the rule off too
---@return integer? flag
---@return integer? gym
function M.leader_flag(item, any)
  for i, g in ipairs(leader_list(any)) do if g[1] == item then return g[2], i end end
  return nil
end

--- `M.ITEMS` with this game's ids: the data's `K.ITEM_<name>` where it has one, or the base game's id where the game keeps its numbering. An item the data does not name on a renumbered game is left out rather than given as another item.
---@return table[] items list of { item id, flag, optional flag that ends the need }
function M.emerald_items()
  local out, same = {}, K.ITEM_HM01 == nil or K.ITEM_HM01 == M.ITEMS[1][1]
  for _, g in ipairs(M.ITEMS) do
    local id = K[g[4]] or (same and g[1]) or nil
    if id then out[#out + 1] = { id, g[2], g[3] } end
  end
  return out
end

-- The items this game's story gives, { item id, flag, optional flag that ends the need, optional second flag }: a game with named gift
-- flags uses those (ITEMS holds Emerald's literal ids, wrong on FireRed); else ITEMS
---@return table[]
function M.story_list()
  local list = {}
  for _, g in ipairs(M.ITEMS_NAMED) do
    local id = policy.named[g[2]]
    if id then list[#list + 1] = { g[1], id, g[3] and policy.named[g[3]], g[4] and policy.named[g[4]] } end
  end
  return #list > 0 and list or M.emerald_items()
end

--- The item a one-time flag says "received" of: the HMs, the key items and the Leaders' TMs, whatever the rule. An object's hide flag
--- (the Silph Scope's) says more than that and is none.
---@param flag integer
---@return integer? item
---@return integer? ends the flag that ends the need
---@return boolean? leader a Leader's TM: only owed with the rule leader_tm_late
function M.mark_item(flag)
  if policy.base(flag) ~= 1 then return nil end
  for _, g in ipairs(M.story_list()) do if g[2] == flag and not g[4] then return g[1], g[3], false end end
  for _, g in ipairs(leader_list(true)) do if g[2] == flag then return g[1], nil, true end end
  return nil
end

--- The flag that says the story has used an item up (it was handed over), or nil.
---@param item integer
---@return integer?
function M.item_ends(item)
  for _, g in ipairs(M.story_list()) do if g[1] == item then return g[3] end end
  return nil
end

--- Item ids to give a game that adopts `theirs`: the story says the NPC gave it (flag set in theirs), the adopter's own story never got it (flag clear in mine) and the story does not already use it up (the end flag is clear in theirs).
---@param mine_flags string raw flag block of the adopter
---@param theirs_flags string raw flag block of the adopted story
---@return integer[] items item ids
---@return table<integer, integer> marks by position in `items`: the one-time flag that says this game has the item (none when
--- it is set already, or is an object's hide flag, which goes both ways: left clear here it could come back clear in the partner's game)
function M.gifts(mine_flags, theirs_flags)
  local out, marks = {}, {}
  local function add(g)
    out[#out + 1] = g[1]
    if bit(mine_flags, g[2]) == 0 and policy.base(g[2]) == 1 then marks[#out] = g[2] end
  end
  local function given(flags, g) return bit(flags, g[2]) == 1 and (not g[4] or bit(flags, g[4]) == 1) end
  for _, g in ipairs(M.story_list()) do
    if given(theirs_flags, g) and not given(mine_flags, g) and not (g[3] and bit(theirs_flags, g[3]) == 1) then
      add(g)
    end
  end
  -- a flag set in both games says nothing of who got the TM (used up, tossed, missed before the rule was on): never given again
  for _, g in ipairs(leader_list()) do
    if given(theirs_flags, g) and not given(mine_flags, g) then add(g) end
  end
  return out, marks
end

return M
