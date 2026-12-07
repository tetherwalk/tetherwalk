-- SPDX-License-Identifier: GPL-3.0-or-later

-- Cheat mode. Pure rules plus the storage inside the save.
--
-- The flag lives in the save itself, in the unused script vars 0x40F7-0x40FF (saved with the game, not synced as story),
-- so it survives reloads and the joint save / return to the last joint save of
--   VAR_COOP_CHEAT      0x8000 = cheat mode was enabled (permanent); bit k-1 = cheat kind k was used at some point
--   VAR_COOP_CHEAT_LOG  .. +6   ring of the last 7 uses: (kind << 12) | (play time in 5-minute units, 12 bits)
--   VAR_COOP_CHEAT_N    number of uses logged so far (the ring position)
-- A game whose data leave VAR_COOP_CHEAT_LOG false (no 7 free vars in a row on an expansion-based game) keeps
-- no ring: the flag, the mask of kinds used and the count still live in the save; the log of times is empty.
-- A game whose data leave VAR_COOP_CHEAT or VAR_COOP_CHEAT_N false (no free var at all on a rebuilt game)
-- has no room for the flag: cheat mode is off there (VAR nil, on() false, record() refuses).
local syms = require("data.symbols")
local policy = require("lib.flagpolicy")
local K = syms.const

local M = {}
M.CONFIRM = "enable cheat mode"
M.ON = 0x8000
M.RING = 7 -- entries of the ring, on a game whose data give it room
M.LOG_SIZE = K.VAR_COOP_CHEAT_LOG and M.RING or 0
M.UNIT = 5 -- minutes per unit of the time in a log entry
M.KINDS = { enable = 1, candies = 2, money = 3, flee = 4, balls = 5, items = 6, badges = 7, partner = 8 }
M.NAMES = {}
for name, k in pairs(M.KINDS) do M.NAMES[k] = name end

M.VAR = K.VAR_COOP_CHEAT and K.VAR_COOP_CHEAT - policy.VARS_START or nil
M.LOG_VAR = K.VAR_COOP_CHEAT_LOG and K.VAR_COOP_CHEAT_LOG - policy.VARS_START or nil
M.N_VAR = K.VAR_COOP_CHEAT_N and K.VAR_COOP_CHEAT_N - policy.VARS_START or nil
if not M.N_VAR then M.VAR, M.LOG_VAR = nil, nil end

-- ---- pure rules ----------------------------------------------------------------------------------------------

--- The activation: the exact text, and the warning accepted. The portal calls it; the UI is
---@param text string
---@param accepted boolean
---@return boolean ok
---@return string? reason
function M.confirm(text, accepted)
  if accepted ~= true then return false, "the warning was not accepted" end
  if text ~= M.CONFIRM then return false, "the confirmation text must be exactly: " .. M.CONFIRM end
  return true
end

--- True when the cheat-mode flag variable says cheat mode was ever on.
---@param v integer? the flag variable
---@return boolean
function M.enabled(v) return v ~= nil and v & M.ON ~= 0 end

--- The flag variable after cheat kind k was used
---@param v integer? the flag variable
---@param k integer cheat kind (1-based)
---@return integer
function M.mark(v, k) return (v or 0) | M.ON | (1 << (k - 1)) end

--- The names of the kinds used according to the flag variable
---@param v integer? the flag variable
---@return string[]
function M.used(v)
  local out = {}
  for k = 1, 15 do
    if (v or 0) & (1 << (k - 1)) ~= 0 and M.NAMES[k] then out[#out + 1] = M.NAMES[k] end
  end
  return out
end

--- Packs a cheat kind and a duration into one 16-bit log entry (kind in the top 4 bits, duration in units of M.UNIT).
---@param k integer cheat kind
---@param minutes integer
---@return integer
function M.entry(k, minutes) return (k << 12) | ((minutes // M.UNIT) & 0xFFF) end
--- Unpacks an entry made by M.entry.
---@param e integer
---@return string? name
---@return integer minutes
function M.decode(e) return M.NAMES[e >> 12], (e & 0xFFF) * M.UNIT end

--- Where the next use goes: the slot, the entry and the new count; nil if it is the same as the last one (same kind in the
--- same 5 minutes: top-ups every few seconds would flood the ring).
---@param n integer entries so far
---@param last table?
---@param k string kind
---@param minutes integer
---@return integer? slot
---@return table? entry
---@return integer? count
function M.push(n, last, k, minutes)
  local e = M.entry(k, minutes)
  if n > 0 and last == e then return nil end
  return n % M.RING, e, (n + 1) & 0xFFFF
end

--- How many to add to bring a stock up to target: only once it is down to half (so the bag is not written at every use).
--- Never more than a command carries (255).
---@param have integer
---@param target integer
---@return integer
function M.topup(have, target)
  if have * 2 > target then return 0 end
  return math.min(target - have, 255)
end

-- ---- storage in the save -------------------------------------------------------------------------------------

--- save = lib/save.lua object. true when this game's save has the flag.
---@param save table lib/save.lua object
---@return boolean
function M.on(save) return M.VAR ~= nil and M.enabled(save:var(M.VAR)) end

--- { on, used = {names}, log = { { what, minutes }, ... oldest first } }
---@param save table lib/save.lua object
---@return table
function M.status(save)
  if not M.VAR then return { on = false, used = {}, log = {} } end
  local v = save:var(M.VAR)
  local st = { on = M.enabled(v), used = M.used(v), log = {} }
  if not st.on or not M.LOG_VAR then return st end
  local n = save:var(M.N_VAR) or 0
  for i = math.max(0, n - M.LOG_SIZE), n - 1 do
    local what, minutes = M.decode(save:var(M.LOG_VAR + i % M.LOG_SIZE) or 0)
    if what then st.log[#st.log + 1] = { what = what, minutes = minutes } end
  end
  return st
end

--- Marks the save and logs the use of a kind (a name in M.KINDS). Returns false if there is no game loaded.
---@param save table lib/save.lua object
---@param what string a name in M.KINDS
---@return boolean
function M.record(save, what)
  if not M.VAR then return false end
  local k = M.KINDS[what]
  local v, minutes = save:var(M.VAR), save:play_minutes()
  if not (k and v and minutes) then return false end
  save:write_var(M.VAR, M.mark(v, k))
  local n = save:var(M.N_VAR) or 0
  if not M.LOG_VAR then save:write_var(M.N_VAR, (n + 1) & 0xFFFF); return true end -- no ring on this game: only the count
  local slot, e, n2 = M.push(n, n > 0 and save:var(M.LOG_VAR + (n - 1) % M.LOG_SIZE) or nil, k, minutes)
  if slot then
    save:write_var(M.LOG_VAR + slot, e)
    save:write_var(M.N_VAR, n2)
  end
  return true
end

return M
