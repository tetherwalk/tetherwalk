-- SPDX-License-Identifier: GPL-3.0-or-later

-- Settings: the rules Lua keeps with plain writes into this game's own save and
-- party, from Coop:_tune with the rules in force: the National Pokédex, the Set battle style, the second bike,
-- held items back after a battle, and the party levels the scaled levels follow (lib/tweaks.lua). Every write is
-- in the overworld, outside a pair battle. With every rule at its default nothing is written.
local mailbox = require("lib.mailbox")
local pair = require("lib.pair")
local mon_lib = require("lib.mon")
local policy = require("lib.flagpolicy")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local GAME_CLEAR = require("data.flags").named.FLAG_SYS_GAME_CLEAR

local M = {}
-- pret labels, reference only (EnableNationalPokedex / IsNationalPokedexEnabled)
M.FLAG_NATIONAL = K.NAT_FLAG                -- FLAG_SYS_NATIONAL_DEX
M.VAR_NATIONAL = K.NAT_VAR and K.NAT_VAR - policy.VARS_START -- VAR_NATIONAL_DEX (false: not read on a rebuilt game)
M.NATIONAL_MAGIC, M.NATIONAL_VAR = K.NAT_MAGIC, K.NAT_VALUE -- per game (Emerald 0xDA / 0x302, FireRed 0xB9 / 0x6258)
local BIKES = syms.gifts.bikes
M.SB2_DEX_MODE, M.SB2_DEX_MAGIC = 0x19, K.SB2_DEX_MAGIC -- SaveBlock2.pokedex (+0x18): mode (1 = National), nationalMagic
                                            -- (per game: Emerald +0x1A, FireRed +0x1B)
M.SB2_OPTIONS = 0x15                        -- the high byte of the options halfword: bit 1 optionsBattleStyle (1 = Set),
                                            -- bit 2 optionsBattleSceneOff
M.SB2_TEXT = 0x14                           -- the low byte: bits 0-2 optionsTextSpeed (0 slow, 1 mid, 2 fast)
M.TEXT_SPEED = { slow = 0, mid = 1, fast = 2 }
M.BIKE_EVERY = 60                           -- frames between two looks at the bikes
local MON = pair.MON_BYTES

local function ewram(p) return p >= 0x02000000 and p < 0x02040000 end

local G = {}
G.__index = G

--- extras: lib/extras.lua (its queue gives the bike through the stub's GIFT command)
---@param mem table memory reader
---@param save table
---@param extras table
---@return table
function M.new(mem, save, extras)
  return setmetatable({ mem = mem, save = save, extras = extras, ref = nil, held = nil, battled = false }, G)
end

--- The levels of this game's party (eggs left out): { average, highest }, or nil with no Pokémon
---@param mem table memory reader
---@return table? levels { average, highest }
function M.party_ref(mem)
  local n, sum, top, k = mem.read8(A.gPlayerPartyCount), 0, 0, 0
  if n > 6 then return nil end
  for i = 0, n - 1 do
    local a = A.gPlayerParty + i * MON
    if not mon_lib.egg_at(mem, a) then
      local l = mem.read8(a + mon_lib.LEVEL)
      sum, top, k = sum + l, math.max(top, l), k + 1
    end
  end
  if k == 0 then return nil end
  return { average = sum // k, highest = top }
end

-- on, the National Pokédex is enabled as the game's own EnableNationalPokedex does; off, it is taken back only before the
-- Hall of Fame (the game gives it after), so a save that earned it keeps it.
function G:_national(on)
  local m, s = self.mem, self.save
  if not (M.FLAG_NATIONAL and M.VAR_NATIONAL and M.NATIONAL_MAGIC and M.NATIONAL_VAR) then return end
  local sb2 = m.read32(A.gSaveBlock2Ptr)
  if not M.SB2_DEX_MAGIC or not ewram(sb2) or not s:sb1() then return end -- a game whose dex arrays are not placed (Radical Red until its dex arrays are placed): nothing to switch
  local enabled = m.read8(sb2 + M.SB2_DEX_MAGIC) == M.NATIONAL_MAGIC and s:var(M.VAR_NATIONAL) == M.NATIONAL_VAR
    and s:flag(M.FLAG_NATIONAL) == 1
  if on and not enabled then
    m.write8(sb2 + M.SB2_DEX_MAGIC, M.NATIONAL_MAGIC)
    s:write_var(M.VAR_NATIONAL, M.NATIONAL_VAR)
    s:write_flag(M.FLAG_NATIONAL, 1)
    m.write8(sb2 + M.SB2_DEX_MODE, 1)
  elseif not on and enabled and s:flag(GAME_CLEAR) ~= 1 then
    m.write8(sb2 + M.SB2_DEX_MAGIC, 0)
    s:write_var(M.VAR_NATIONAL, 0)
    s:write_flag(M.FLAG_NATIONAL, 0)
    m.write8(sb2 + M.SB2_DEX_MODE, 0)
  end
end

-- "set" keeps the option on Set (the Options menu shows it); back to "option", the player's menu decides again
function G:_style(set)
  local sb2 = self.mem.read32(A.gSaveBlock2Ptr)
  if not set or not ewram(sb2) then return end
  local b = self.mem.read8(sb2 + M.SB2_OPTIONS)
  if b & 2 == 0 then self.mem.write8(sb2 + M.SB2_OPTIONS, b | 2) end
end

function G:_options(r)
  local m = self.mem
  local sb2 = m.read32(A.gSaveBlock2Ptr)
  if not ewram(sb2) then return end
  local sp = M.TEXT_SPEED[r.own_text_speed]
  local b = m.read8(sb2 + M.SB2_TEXT)
  if sp and b & 7 ~= sp then m.write8(sb2 + M.SB2_TEXT, (b & ~7) | sp) end
  b = m.read8(sb2 + M.SB2_OPTIONS)
  if r.own_battle_anim == "off" and b & 4 == 0 then m.write8(sb2 + M.SB2_OPTIONS, b | 4) end
end

-- a player with one bike gets the other (taking it back when the rule is turned off would take a bike they may have
-- chosen; they keep it)
function G:_bikes(on, frame)
  if not on or #BIKES ~= 2 or frame % M.BIKE_EVERY >= 8 or self.extras:_queued("bike") then return end
  local mach, acro = self.save:item_count(BIKES[1]), self.save:item_count(BIKES[2])
  if not (mach and acro) or (mach > 0) == (acro > 0) then return end
  self.extras:_queue({ cmd = mailbox.CMD.GIFT, arg = mailbox.GIFT.ADD, x = mach > 0 and BIKES[2] or BIKES[1],
    y = 0, obj = 1, gfx = 1, what = "bike" })
end

-- the held items as they were before the last battle come back on the Pokémon (by mon.ident) that ended it with none.
-- Only a battle counts: an item taken in the party menu stays taken.
local held_of = mon_lib.item
function G:_held(on, free)
  local m = self.mem
  if m.read32(A.gMain + 4) == (A.BattleMainCB2 | 1) then self.battled = true; return end
  if not on then self.held, self.battled = nil, false; return end
  if not free then return end
  local n = m.read8(A.gPlayerPartyCount)
  if n > 6 then return end
  local now = {}
  for i = 0, n - 1 do
    local a = A.gPlayerParty + i * MON
    local mon = m.readRange(a, MON)
    local pid, otid = string.unpack("<I4I4", mon)
    local want = self.battled and self.held and self.held[mon_lib.ident(mon)]
    if want and want ~= 0 and held_of(mon) == 0 then
      local s = mon_lib.pack(mon, pid, otid, mon_lib.with_item(mon_lib.subs(mon), want))
      for k = 0, MON - 4, 4 do m.write32(a + k, (string.unpack("<I4", s, k + 1))) end
      mon = s
    end
    now[mon_lib.ident(mon)] = held_of(mon)
  end
  self.held, self.battled = now, false
end

--- A game was loaded (or started): what was seen of the party belongs to the game before it (an item given back now could be
--- one the loaded save has in the bag)
function G:reset()
  self.held, self.battled, self.ref = nil, false, nil
end

--- A battle is seen from outside _tune too: the stub's hook is not in gMain during one, so tick (inside _tune) never runs then.
function G:watch()
  if self.mem.read32(A.gMain + 4) == (A.BattleMainCB2 | 1) then self.battled = true end
end

--- Every few frames. r: the rules in force; free: in the overworld and not in a pair battle. Sets self.ref.
---@param r table rules in force
---@param free boolean
---@param frame integer
function G:tick(r, free, frame)
  self:_held(r.held_restore, free)
  if not free then return end
  if r.level_scale ~= "off" or r.wild_scaled ~= "off" then self.ref = M.party_ref(self.mem) end
  self:_national(r.national_dex)
  self:_style(r.battle_style == "set")
  self:_options(r)
  self:_bikes(r.both_bikes, frame)
end

return M
