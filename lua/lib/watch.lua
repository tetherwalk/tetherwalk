-- SPDX-License-Identifier: GPL-3.0-or-later

-- Watch the partner's battle: the feed `bs` a game in a solo battle broadcasts, and the view the
-- watching player's portal panel draws from it. Pure rules plus one reader of the battle's memory (given the mem and the symbols, so a
-- test can fake both); lib/coop.lua owns the clock, the socket and the state.
--
-- What travels is the light summary, never the engine: the two lead Pokémon of the battle (battlers 0 and 1: the player's and the foe's),
-- the last few lines of battle text, and at the end the outcome. A snapshot is complete (the next one repairs a lost one) and a trainer's
-- party never leaves the game: only the Pokémon on the field are read, so hidden information stays hidden.
local trade = require("lib.trade")
local mon = require("lib.mon")
local clip = require("lib.logline").clip

local M = {}

M.POLL = 4          -- frames between two reads of the battle
M.MIN_GAP = 6       -- frames between two messages
M.LINES = 4         -- battle text lines a snapshot carries
M.MAX_LINE = 80     -- characters of one line
M.MAX_NAME = 16     -- characters of a Pokémon's name
M.TEXT_BYTES = 0x100 -- gDisplayedStringBattle

-- struct BattlePokemon (pret): species +0, hp +0x28, level +0x2A, maxHP +0x2C, nickname +0x30 (11 bytes), status1 +0x4C. The data's K.BM_*
-- override the defaults where a build moves them (pair.lua reads the same keys).
local BM_BYTES, BM_HP, BM_STATUS1 = 0x58, 0x28, 0x4C
local BM_LEVEL, BM_MAXHP, BM_NICK = 0x2A, 0x2C, 0x30

-- status1: sleep is the low 3 bits; then poison, burn, freeze, paralysis, toxic (pret STATUS1_*)
M.STATUS = { { 0x07, "slp" }, { 0x08, "psn" }, { 0x10, "brn" }, { 0x20, "frz" }, { 0x40, "par" }, { 0x80, "tox" } }
local STATUS_OK = {}
for _, s in ipairs(M.STATUS) do STATUS_OK[s[2]] = true end

-- gBattleOutcome (pret B_OUTCOME_*): 1 won, 2 lost, 3 draw, 4 the player ran, 5 the foe ran, 6 forfeited, 7 caught
M.OUTCOMES = { [1] = "won", [2] = "lost", [3] = "draw", [4] = "ran", [5] = "foe_ran", [6] = "lost", [7] = "caught" }
local OUTCOME_OK = {}
for _, v in pairs(M.OUTCOMES) do OUTCOME_OK[v] = true end

--- The short name of the first status condition set in a status word, or nil.
---@param v integer status bits
---@return string?
function M.status_of(v)
  for _, s in ipairs(M.STATUS) do if v & s[1] ~= 0 then return s[2] end end
  return nil
end

-- The engine's control codes inside a text (pret EXT_CTRL_CODE_*, after 0xFC): their length, code byte included, where it is not 2
local CTRL_LEN = { [0x04] = 4, [0x07] = 1, [0x09] = 1, [0x0A] = 1, [0x0B] = 3, [0x0F] = 1, [0x10] = 3, [0x15] = 1, [0x16] = 1,
  [0x17] = 1, [0x18] = 1 }

-- The text up to its 0xFF end without the control codes: the battle's own lines carry pauses and music, whose arguments are
-- not characters (a pause of 32 frames read as one is "î")
local function printed(raw)
  local out, i, from = {}, 1, 1
  while i <= #raw and raw:byte(i) ~= 0xFF do
    if raw:byte(i) == 0xFC then
      out[#out + 1] = raw:sub(from, i - 1)
      i = i + 1 + (CTRL_LEN[raw:byte(i + 1)] or 2)
      from = i
    else
      i = i + 1
    end
  end
  out[#out + 1] = raw:sub(from, i - 1)
  return table.concat(out)
end

--- Converts battle text in the game's charset to plain text: line breaks and scroll marks become spaces, control codes are left
--- out with their arguments, the rest is `lib/trade.lua`'s `untext`.
---@param raw string the game's text bytes
---@return string
function M.text(raw)
  local s = printed(raw):gsub("[\250\251\254]", "\0")
  local t = trade.untext(s .. "\255"):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
  return clip(t, M.MAX_LINE)
end

-- One battler: { n = name, sp = species, l = level, h = hp, x = max hp, st = status code } or nil when nothing stands there
local function battler(mem, A, K, b)
  local bytes = K.BM_BYTES or BM_BYTES
  local base = A.gBattleMons + b * bytes
  local sp = mem.read16(base)
  if sp == 0 or sp > 0x7FF then return nil end
  local hp, mhp = mem.read16(base + (K.BM_HP or BM_HP)), mem.read16(base + (K.BM_MAXHP or BM_MAXHP))
  if mhp == 0 then return nil end
  local nick = trade.untext(mem.readRange(base + (K.BM_NICK or BM_NICK), 11))
  return { n = clip(nick, M.MAX_NAME), sp = sp, l = mem.read8(base + (K.BM_LEVEL or BM_LEVEL)),
    h = math.min(hp, mhp), x = mhp, st = M.status_of(mem.read32(base + (K.BM_STATUS1 or BM_STATUS1))) }
end

--- The party struct of battler `b`, or nil when this game cannot say.
---@param mem table memory reader
---@param A table address table
---@param K table constants table
---@param b integer battler
---@return string?
function M.party_mon(mem, A, K, b)
  if not (A.gBattlerPartyIndexes and A.gBattlerPositions) then return nil end
  local slot = mem.read16(A.gBattlerPartyIndexes + 2 * b)
  if slot >= K.PARTY_SIZE then return nil end
  local party = mem.read8(A.gBattlerPositions + b) & 1 == 0 and A.gPlayerParty or A.gEnemyParty
  local one = mem.readRange(party + slot * mon.BYTES, mon.BYTES)
  return mon.has(one) and one or nil
end

-- The same row from the parties: in the game that joined a link battle nothing fills in gBattleMons, the parties are kept up to date
local function in_party(mem, A, K, b)
  local one = M.party_mon(mem, A, K, b)
  local mhp = one and string.unpack("<I2", one, mon.HP + 3) or 0
  if mhp == 0 then return nil end
  return { n = clip(trade.untext(one:sub(9, 18) .. "\255"), M.MAX_NAME), sp = mon.species(one), l = one:byte(mon.LEVEL + 1),
    h = math.min(mon.hp(one), mhp), x = mhp, st = M.status_of((string.unpack("<I4", one, mon.STATUS + 1))) }
end

--- The two lead Pokémon of the battle in progress (battlers 0 and 1: the player's and the foe's).
---@param mem table memory reader
---@param A table address table
---@param K table constants table
---@param joined? integer[] this player's battler and the foe's in a battle this game joined (`Pair:joined`): read from the parties
---@return table leads { [1] = ours, [2] = the foe's }; each is { n = name, sp = species, l = level, h = hp, x = max hp, st = status code } or nil when nothing stands there
function M.leads(mem, A, K, joined)
  if joined then return { in_party(mem, A, K, joined[1]), in_party(mem, A, K, joined[2]) } end
  return { battler(mem, A, K, 0), battler(mem, A, K, 1) }
end

--- The line the battle is showing now, or "" (the game clears the buffer between messages).
---@param mem table memory reader
---@param A table address table
---@return string
function M.shown(mem, A)
  return M.text(mem.readRange(A.gDisplayedStringBattle, M.TEXT_BYTES))
end

--- Appends a line to the list of the last `M.LINES` lines of text.
---@param log string[] list kept by the caller
---@param line string the text shown now
---@return boolean added true when a line was added (an empty or repeated line is not)
function M.push(log, line)
  if line == "" or log[#log] == line then return false end
  log[#log + 1] = line
  while #log > M.LINES do table.remove(log, 1) end
  return true
end

--- Builds the `bs` message for a snapshot: kind "on", `m` the leads (a missing one is dropped, `b` says which battler a row is), `tx` the text lines and `o` the outcome name.
--- The text lines are the game's own, so a partner whose game is in another language gets no `tx`.
---@param leads table from `M.leads`
---@param log string[] the last lines of text
---@param outcome integer? gBattleOutcome value
---@param no_text? boolean leave the text lines out (two languages)
---@return table msg
function M.message(leads, log, outcome, no_text)
  local m = {}
  for b = 1, 2 do
    local x = leads[b]
    if x then m[#m + 1] = { b = b - 1, n = x.n, s = x.sp, l = x.l, h = x.h, x = x.x, t = x.st } end
  end
  local tx
  if not no_text then
    tx = {}
    for i, l in ipairs(log) do tx[i] = l end
  end
  return { t = "bs", k = "on", m = m, tx = tx, o = outcome and M.OUTCOMES[outcome] or nil }
end

--- True when two messages have the same content (the sender sends on change only).
---@param a table?
---@param b table?
---@return boolean
function M.same(a, b)
  if a == nil or b == nil then return a == b end
  if a.k ~= b.k or a.o ~= b.o or #(a.m or {}) ~= #(b.m or {}) or #(a.tx or {}) ~= #(b.tx or {}) then return false end
  for i, x in ipairs(a.m or {}) do
    local y = b.m[i]
    for _, f in ipairs({ "b", "n", "s", "l", "h", "x", "t" }) do if x[f] ~= y[f] then return false end end
  end
  for i, l in ipairs(a.tx or {}) do if l ~= b.tx[i] then return false end end
  return true
end

local function int(v, lo, hi)
  v = math.tointeger(v)
  if not v then return nil end
  return math.max(lo, math.min(hi, v))
end

local function str(v, max)
  if type(v) ~= "string" then return nil end
  return clip((v:gsub("[%c]", " ")), max)
end

--- What a game keeps of a partner's `bs` message: only known kinds and bounded values, so a hostile or old client cannot make the panel misbehave. Kinds: "on" (a battle, with m, tx and maybe o), "no" (the fighter refuses to be watched), "off" (the battle is over, forget it).
---@param msg any the received message
---@return table? msg the sanitized message, nil when it is not a valid `bs`
function M.sanitize(msg)
  if type(msg) ~= "table" then return nil end
  local k = msg.k
  if k ~= "on" and k ~= "no" and k ~= "off" then return nil end
  local out = { k = k, m = {}, tx = {} }
  if k ~= "on" then return out end
  for _, x in ipairs(type(msg.m) == "table" and msg.m or {}) do
    if #out.m >= 2 then break end
    local b, mhp = type(x) == "table" and math.tointeger(x.b), int(type(x) == "table" and x.x, 1, 9999)
    if b ~= 0 and b ~= 1 then b = nil end
    if b and mhp then
      local t = str(x.t, 3)
      out.m[#out.m + 1] = { b = b, n = str(x.n, M.MAX_NAME) or "", s = int(x.s, 0, 2047) or 0, l = int(x.l, 0, 100) or 0,
        h = math.min(int(x.h, 0, 9999) or 0, mhp), x = mhp, t = STATUS_OK[t] and t or nil }
    end
  end
  for _, l in ipairs(type(msg.tx) == "table" and msg.tx or {}) do
    if #out.tx >= M.LINES then break end
    local s = str(l, M.MAX_LINE)
    if s and s ~= "" then out.tx[#out.tx + 1] = s end
  end
  out.o = OUTCOME_OK[msg.o] and msg.o or nil
  return out
end

--- The panel's view (the status line's `watch`).
---@param who string? the fighter's name
---@param snap table? the last sanitized `bs` of that seat
---@param live boolean whether the fighter's game still says it is in a battle
---@return table view { who, state = "on" | "ended" (the battle is over; `o` the result, if it arrived) | "refused" (the fighter does not allow it) | "waiting" (nothing arrived yet), m?, tx?, o? }
function M.view(who, snap, live)
  local v = { who = who or "" }
  if snap and snap.k == "no" then v.state = "refused"
  elseif not snap or snap.k == "off" then v.state = live and "waiting" or "ended"
  else
    v.state = (live and not snap.o) and "on" or "ended"
    v.m, v.tx, v.o = snap.m, snap.tx, snap.o
  end
  return v
end

return M
