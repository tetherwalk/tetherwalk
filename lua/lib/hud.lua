-- SPDX-License-Identifier: GPL-3.0-or-later

-- The data the portal's extras need: the story progress, the party's HP, the quick signals.
-- Pure reads over the Save and the memory; nothing here writes to the game.
local syms = require("data.symbols")
local mon = require("lib.mon") -- the game's Pokémon layout: pret's 100 bytes, or a rebuilt game's flat 76 (mon.BYTES, mon.HP, mon.has_at, mon.egg_at)
local A, K = syms.addr, syms.const

local M = {}

M.SIGNALS = { "Come here", "Wait", "Let's go", "Look!", "Thanks" } -- the fixed set of quick signals (index = the "qs" message's k)
M.GAME_CLEAR = require("data.flags").named.FLAG_SYS_GAME_CLEAR
M.LEADERS = { "Roxanne in Rustboro", "Brawly in Dewford", "Wattson in Mauville", "Flannery in Lavaridge", "Norman in Petalburg",
  "Winona in Fortree", "Tate and Liza in Mossdeep", "Juan in Sootopolis" }

--- Story progress: 5 for the first Pokémon, 10 per Gym badge, 15 for the Champion's victory (FLAG_SYS_GAME_CLEAR): 0..100.
--- The next milestone is the text of the first step not done yet. Returns percent, milestone (nil without a loaded game).
---@param save table lib/save.lua object
---@return integer percent
---@return string? milestone
function M.progress(save)
  local first, clear = save:flag(K.FLAG_SYS_POKEMON_GET), save:flag(M.GAME_CLEAR)
  if first == nil or clear == nil then return nil end
  local badges = 0
  for i = 0, 7 do badges = badges + (save:flag(K.BADGE1_FLAG + i) or 0) end
  local pct = 5 * first + 10 * badges + 15 * clear
  local ms
  if first == 0 then ms = "Choose a starter"
  elseif badges < 8 then ms = "Badge " .. (badges + 1) .. ": " .. M.LEADERS[badges + 1]
  elseif clear == 0 then ms = "The Elite Four"
  else ms = "The story is done" end
  return pct, ms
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

--- How many party Pokémon were up at the last look and are down now. prev is { [personality] = hp }, updated here.
---@param mem table memory reader
---@param prev table<integer,integer> hp by personality
---@return integer fell
function M.faints(mem, prev)
  local n, fell = mem.read8(A.gPlayerPartyCount), 0
  if n < 1 or n > 6 then return 0 end
  local now = {}
  for i = 0, n - 1 do
    local a = A.gPlayerParty + i * mon.BYTES
    if mon.has_at(mem, a) and not mon.egg_at(mem, a) then
      local pid, hp = mem.read32(a), mem.read16(a + mon.HP)
      now[pid] = hp
      if prev[pid] and prev[pid] > 0 and hp == 0 then fell = fell + 1 end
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
