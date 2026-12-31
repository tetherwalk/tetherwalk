-- SPDX-License-Identifier: GPL-3.0-or-later

-- The cage match (rule cage_match, off by default): after each gym badge the two players fight one Pokémon against one Pokémon at
-- level 50, and the loser's Pokémon is dead under the permadeath rules. This file: the count kept in the save, who enters and the
-- Pokémon that fights. The offer, the battle and the result between the two games are lib/coop/cage.lua.
local mon = require("lib.mon")
local challenge = require("lib.challenge")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const

local M = {}
M.BADGES = 8
M.MAX = M.BADGES   -- matches a save can owe: one per badge
M.ENTRIES = 2      -- matches one Pokémon may enter
M.LEVEL = 50
-- The record in the save's home (Save:home(), private map of its bytes): u32 magic, u8 matches fought, u8 1 when the partner's
-- game plays them too, u8 matches lost (bit 0: the first), 0, then the personality of this player's Pokémon in each match, u32 each. Without the magic the bytes are an old save's leftovers: none fought.
M.AT, M.MAGIC, M.HEAD = 0x110, 0x31474143, 8 -- "CAG1"
M.BYTES = M.HEAD + M.MAX * 4

-- A game whose tables or Pokémon the copy cannot read plays no cage match
M.OFF = not (K.SB1_UNUSED and A.gExperienceTables and challenge.INFO and mon.with_exp)

local function home(save) return K.SB1_UNUSED and save:home() or nil end

--- Cage matches this save has fought.
---@param save table save-data reader
---@return integer
function M.fought(save)
  local h = home(save)
  if not h or save.mem.read32(h + M.AT) ~= M.MAGIC then return 0 end
  return math.min(save.mem.read8(h + M.AT + 4), M.MAX)
end

--- Matches the Pokémon with this personality has entered in this save.
---@param save table save-data reader
---@param pid integer personality
---@return integer
function M.entered(save, pid)
  local n, h = 0, home(save)
  for i = 0, M.fought(save) - 1 do
    if save.mem.read32(h + M.AT + M.HEAD + i * 4) == pid then n = n + 1 end
  end
  return n
end

-- The record's address with its magic in place, whatever was there cleared; nil without a home
local function open(save)
  local h = home(save)
  if not h then return nil end
  local m = save.mem
  if m.read32(h + M.AT) ~= M.MAGIC then
    for i = 0, M.BYTES - 1 do m.write8(h + M.AT + i, 0) end
    m.write32(h + M.AT, M.MAGIC)
  end
  return h
end

--- The two games of this save play cage matches: a faint is a death only then, or it would be one in one game alone.
---@param save table save-data reader
---@return boolean
function M.agreed(save)
  local h = home(save)
  return h ~= nil and save.mem.read32(h + M.AT) == M.MAGIC and save.mem.read8(h + M.AT + 5) == 1
end

--- Keeps in the save whether the partner's game plays them.
---@param save table save-data reader
---@param on boolean
function M.agree(save, on)
  if M.agreed(save) == on then return end
  local h = open(save)
  if h then save.mem.write8(h + M.AT + 5, on and 1 or 0) end
end

--- The Pokémon with this personality lost a match in this save.
---@param save table save-data reader
---@param pid integer personality
---@return boolean
function M.lost(save, pid)
  local n, h = M.fought(save), home(save)
  if n == 0 then return false end
  local bits = save.mem.read8(h + M.AT + 6)
  for i = 0, n - 1 do
    if bits >> i & 1 == 1 and save.mem.read32(h + M.AT + M.HEAD + i * 4) == pid then return true end
  end
  return false
end

--- Counts one finished match, entered with the Pokémon of this personality.
---@param save table save-data reader
---@param pid integer personality
---@param lost? boolean this player lost it
---@return boolean true when it could be written
function M.record(save, pid, lost)
  local n, h = M.fought(save), open(save)
  if not h then return false end
  local m = save.mem
  if n >= M.MAX then return true end
  m.write32(h + M.AT + M.HEAD + n * 4, pid)
  if lost then m.write8(h + M.AT + 6, m.read8(h + M.AT + 6) | 1 << n) end
  m.write8(h + M.AT + 4, n + 1)
  return true
end

--- Matches this save still owes: its badges minus the matches fought.
---@param save table save-data reader
---@return integer
function M.owed(save)
  local n = 0
  for i = 0, M.BADGES - 1 do n = n + (save:flag(K.BADGE1_FLAG + i) or 0) end
  return math.max(0, n - M.fought(save))
end

--- Who enters: the first Pokémon of the party that can fight, is not marked fallen and has entered fewer than two matches.
---@param save table save-data reader
---@return integer? slot 0-based; nil when nobody can enter
---@return string? raw the Pokémon's bytes
function M.entrant(save)
  local m = save.mem
  for i = 0, math.min(m.read8(A.gPlayerPartyCount), K.PARTY_SIZE) - 1 do
    local raw = m.readRange(A.gPlayerParty + i * mon.BYTES, mon.BYTES)
    if mon.has(raw) and not mon.egg(raw) and mon.hp(raw) > 0 and not mon.marked(raw)
      and M.entered(save, (string.unpack("<I4", raw))) < M.ENTRIES then return i, raw end
  end
  return nil
end

local GROWTH = 19 -- the species row: six base stats in the order of the values (mon.ivs), growth rate at +19
local EXP_ROW = 101 * 4 -- gExperienceTables: a u32 per level 0-100 for each growth rate

--- The Pokémon that fights: the same one at level 50, healed, with the experience and the stats the game gives that level (pokemon.c
--- CalculateMonStats). Only the battle sees it; the party gets its own bytes back.
---@param m table memory reader
---@param raw string the Pokémon's bytes
---@return string copy the same length
function M.copy(m, raw)
  local row = challenge.INFO + mon.species(raw) * challenge.INFO_BYTES
  local pid, otid = string.unpack("<I4I4", raw)
  local ivs, evs, st = mon.ivs(raw), mon.evs(raw), {}
  for i = 0, 5 do
    local base = m.read8(row + i)
    local n = (2 * base + ((ivs >> (5 * i)) & 31) + evs:byte(i + 1) // 4) * M.LEVEL // 100
    st[i] = i > 0 and n + 5 or base == 1 and 1 or n + M.LEVEL + 10 -- one base HP (Shedinja): always 1
  end
  local up, down = pid % 25 // 5 + 1, pid % 25 % 5 + 1 -- the nature
  if up ~= down then st[up], st[down] = st[up] * 110 // 100, st[down] * 90 // 100 end
  local s = mon.with_exp(mon.subs(raw), m.read32(A.gExperienceTables + m.read8(row + GROWTH) * EXP_ROW + M.LEVEL * 4))
  local c = mon.pack(raw, pid, otid, s)
  return c:sub(1, mon.STATUS) .. string.pack("<I4B", 0, M.LEVEL) .. c:sub(mon.STATUS + 6, mon.HP)
    .. string.pack("<I2I2I2I2I2I2I2", st[0], st[0], st[1], st[2], st[3], st[4], st[5]) .. c:sub(mon.HP + 15)
end

return M
