-- SPDX-License-Identifier: GPL-3.0-or-later

-- The data the portal's extras need: the story progress, the party's HP, the quick signals.
-- Pure reads over the Save and the memory; nothing here writes to the game.
local syms = require("data.symbols")
local mon = require("lib.mon") -- the game's Pokémon layout: pret's 100 bytes, or a rebuilt game's flat 76 (mon.BYTES, mon.HP, mon.has_at, mon.egg_at)
local A, K = syms.addr, syms.const

local M = {}

M.SIGNALS = { "Come here", "Wait", "Let's go", "Look!", "Thanks" } -- the fixed set of quick signals (index = the "qs" message's k)
M.GAME_CLEAR = require("data.flags").named.FLAG_SYS_GAME_CLEAR
-- The map section of the city of Gym 1..8, by the game's badges (K.BADGE_SET: 0 Hoenn, 1 Kanto): the ROM has its name, in its language
M.GYM_SECTIONS = { [0] = { 10, 2, 9, 3, 7, 11, 13, 14 }, [1] = { 90, 91, 93, 94, 95, 98, 96, 89 } }

--- The words of a milestone given as its number (0 the first Pokémon, 1..8 the Gym of that badge, 9 the Elite Four, 10 the story done),
--- in English around the names of this game's ROM (the portal translates it: extras_overlay.gd `milestone`). Between two languages
--- only the number travels and each game says it with its own names. nil for any other number.
---@param step integer?
---@param names? table lib/obs.lua object: the names of the Gym Leader and of the city, read from the ROM
---@return string?
function M.milestone(step, names)
  if math.type(step) ~= "integer" or step < 0 or step > 10 then return nil end
  if step == 0 then return "Choose a starter" end
  if step == 9 then return "The Elite Four" end
  if step == 10 then return "The story is done" end
  local who = names and names:leader_name(step)
  local at = names and M.GYM_SECTIONS[K.BADGE_SET]
  local city = at and names:area_name(at[step]) or ""
  return "Badge " .. step .. (who and ": " .. who .. (city ~= "" and " in " .. city or "") or "")
end

--- Story progress: 5 for the first Pokémon, 10 per Gym badge, 15 for the Champion's victory (FLAG_SYS_GAME_CLEAR): 0..100.
--- Returns percent, the words of the first step not done yet (M.milestone) and its number; nil without a loaded game.
---@param save table lib/save.lua object
---@param names? table lib/obs.lua object: the names of the Gym Leader and of the city, read from the ROM
---@return integer percent
---@return string? milestone
---@return integer? step
function M.progress(save, names)
  local first, clear = save:flag(K.FLAG_SYS_POKEMON_GET), save:flag(M.GAME_CLEAR)
  if first == nil or clear == nil then return nil end
  -- n: the first badge missing. A Gym may be skipped for a while (Brawly, Erika, Koga): the count says how far, not which is next.
  local badges, n = 0, nil
  for i = 0, 7 do
    local won = save:flag(K.BADGE1_FLAG + i) or 0
    badges = badges + won
    if won == 0 then n = n or i + 1 end
  end
  local pct = 5 * first + 10 * badges + 15 * clear
  local step = first == 0 and 0 or n or (clear == 0 and 9 or 10)
  return pct, M.milestone(step, names), step
end

--- The party's HP as a flat list { hp1, max1, hp2, max2, ... } (eggs and empty slots left out), or nil without a party
---@param mem table memory reader
---@return integer[]? hp
function M.party(mem)
  local n = mem.read8(A.gPlayerPartyCount)
  if n < 1 or n > 6 then return nil end
  local out = {}
  for i = 0, n - 1 do
    local a = A.gPlayerParty + i * mon.BYTES
    if mon.has_at(mem, a) and not mon.egg_at(mem, a) then
      out[#out + 1] = mem.read16(a + mon.HP)
      out[#out + 1] = mem.read16(a + mon.HP + 2)
    end
  end
  return #out > 0 and out or nil
end

--- How many party Pokémon were up at the last look and are down now. prev is { [mon.ident] = hp }, updated here.
---@param mem table memory reader
---@param prev table<string,integer> hp by identity
---@return integer fell
function M.faints(mem, prev)
  local n, fell = mem.read8(A.gPlayerPartyCount), 0
  if n < 1 or n > 6 then return 0 end
  local now = {}
  for i = 0, n - 1 do
    local a = A.gPlayerParty + i * mon.BYTES
    if mon.has_at(mem, a) and not mon.egg_at(mem, a) then
      local id, hp = mon.ident_at(mem, a), mem.read16(a + mon.HP)
      now[id] = hp
      if prev[id] and prev[id] > 0 and hp == 0 then fell = fell + 1 end
    end
  end
  for k in pairs(prev) do prev[k] = nil end
  for k, v in pairs(now) do prev[k] = v end
  return fell
end

--- A party list from the network, checked: up to 12 whole numbers 0..999, in pairs
---@param l any
---@return integer[]?
function M.valid_party(l)
  if type(l) ~= "table" or #l > 12 or #l % 2 ~= 0 then return nil end
  for i = 1, #l do
    if math.type(l[i]) ~= "integer" or l[i] < 0 or l[i] > 999 then return nil end
  end
  return l
end

return M
