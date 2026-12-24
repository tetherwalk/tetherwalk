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

-- The story's fingerprint: FNV-1a (32 bit) over the one-time flags (policy 1) and the shared vars. Policy 2 toggles are left
-- out: they flip with map changes and would make two equal stories look different.
local last_in, last_out
--- The story's fingerprint: FNV-1a (32 bit) over the one-time flags (policy 1) and the shared vars. Policy 2 toggles are left out: they flip with map changes and would make two equal stories look different. The last result is cached.
---@param flags string raw flag block
---@param vars string raw var block
---@return integer hash 32-bit FNV-1a
function M.digest(flags, vars)
  local key = flags .. vars
  if key == last_in then return last_out end
  local h = 0x811C9DC5
  local function mix(b) h = ((h ~ b) * 0x01000193) & 0xFFFFFFFF end
  for id = 0, policy.FLAGS_COUNT - 1 do
    if policy.base(id) == 1 then mix(bit(flags, id)) end
  end
  for i = 0, policy.VARS_COUNT - 1 do
    if policy.base_var(i) then local v = var(vars, i); mix(v & 0xFF); mix(v >> 8) end
  end
  last_in, last_out = key, h
  return h
end

--- What to write so `mine` holds exactly the story of `theirs`: every story flag (policy ~= 0, set and clear) and every shared var that differs. Badges are story flags, so they travel too.
---@param mine table { flags, vars } raw blocks of this game
---@param theirs table { flags, vars } raw blocks of the story to adopt
---@return table[] flags list of { id, value }
---@return table[] vars list of { index, value }
function M.copy(mine, theirs)
  local fch, vch = {}, {}
  for id = 0, policy.FLAGS_COUNT - 1 do
    if policy.base(id) ~= 0 then
      local tb = bit(theirs.flags, id)
      if tb ~= bit(mine.flags, id) then fch[#fch + 1] = { id, tb } end
    end
  end
  for i = 0, policy.VARS_COUNT - 1 do
    if policy.base_var(i) then
      local tv = var(theirs.vars, i)
      if tv ~= var(mine.vars, i) then vch[#vch + 1] = { i, tv } end
    end
  end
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

--- Item ids to give a game that adopts `theirs`: the story says the NPC gave it (flag set in theirs), the adopter's own story never got it (flag clear in mine) and the story does not already use it up (the end flag is clear in theirs).
---@param mine_flags string raw flag block of the adopter
---@param theirs_flags string raw flag block of the adopted story
---@return integer[] items item ids
function M.gifts(mine_flags, theirs_flags)
  local out = {}
  -- a game with named gift flags uses those (ITEMS holds Emerald's literal ids, wrong on FireRed); else ITEMS
  local list = {}
  for _, g in ipairs(M.ITEMS_NAMED) do
    local id = policy.named[g[2]]
    if id then list[#list + 1] = { g[1], id, g[3] and policy.named[g[3]], g[4] and policy.named[g[4]] } end
  end
  if #list == 0 then list = M.emerald_items() end
  local function given(flags, g) return bit(flags, g[2]) == 1 and (not g[4] or bit(flags, g[4]) == 1) end
  for _, g in ipairs(list) do
    if given(theirs_flags, g) and not given(mine_flags, g) and not (g[3] and bit(theirs_flags, g[3]) == 1) then
      out[#out + 1] = g[1]
    end
  end
  return out
end

return M
