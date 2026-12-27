-- SPDX-License-Identifier: GPL-3.0-or-later

-- The siblings' pages. At a few story beats the game's own adult speaks to
-- the player (Mom at the truck, Birch on Route 101, Wallace; Oak with the three balls, with the Pokedex, in the Hall of Fame); while a
-- partner is present, one page of ours is appended to that text, naming the sibling(s). Alone, the text is the game's own.
--
-- How: the text is read from the in-memory ROM (never copied into the repo), 0xFB (wait for a press, clear the box), our page and
-- 0xFF are put after it in a fixed slot of the top 64 KiB block, and the 4-byte pointer of the script's `loadword 0, <ptr>`
-- (lua/data/<id>/sibs.lua, tools/gen-sibs.mjs) is swapped to the slot. The .gba file is never written.
--   - Both games use the same slot address (the shared boxes' wait key holds the message pointer) and the same page count
--     (every page fits two lines at the widest name, tools/text-width.mjs), so a box and its wait key are alike in both.
--   - A beat is patched only while its bytes are the recorded ones (the opcode before the pointer, and the pointer: the original or
--     our slot); a hack that moved the script leaves the vanilla line, once logged.
--   - The pointer flips only while no script runs (sGlobalScriptContextStatus == 2): a box already open never changes under the player.
local loader = require("lib.loader")
local rom = require("lib.rom")
local trade = require("lib.trade")
local T = require("lib.strings").get

local M = {}
M.PAGE_BREAK, M.END = "\xFB", "\xFF"

--- A name from a partner's "hi": 1-7 bytes of the game's charset (hex), none a control byte
---@param hex string game-charset bytes in hex
---@return boolean
local names, named = {}, 0 -- the answer by hex: asked every frame for the same names
function M.name_ok(hex)
  local kept = names[hex or false]
  if kept then return kept end
  if type(hex) ~= "string" or #hex < 2 or #hex > 14 or #hex % 2 ~= 0 or hex:find("[^%x]") then return nil end
  local b = {}
  for i = 1, #hex, 2 do
    local v = tonumber(hex:sub(i, i + 1), 16)
    if v >= 0xF7 or v == 0xFB then return nil end -- 0xF7 and on: controls, the page break, the end
    b[#b + 1] = string.char(v)
  end
  if named >= 32 then names, named = {}, 0 end
  names[hex], named = table.concat(b), named + 1
  return names[hex]
end

--- The page of a beat for these names (game-charset bytes, in seat order): one name (a duo) or two (a trio), the strings' own keys
---@param beat table
---@param names string[] game-charset names, in seat order
---@return string? page
function M.page(beat, names)
  local n = #names
  if n < 1 or n > 2 then return nil end
  return trade.fmt(T("sib." .. beat .. (n == 2 and "_trio" or "")), table.unpack(names))
end

--- The beats that are the League's last words (Emerald: Wallace; the FireRed family: Oak in the Hall of Fame)
M.LEAGUE = { wallace = true, hof = true }

--- The hint of the Final Duel after the siblings' page of a League beat: two more pages, the second naming the home town
---@param town string the town's name in the game's charset
---@return string pages
function M.league_hint(town) return M.PAGE_BREAK .. trade.fmt(T("duel.hint2")) .. M.PAGE_BREAK .. trade.fmt(T("duel.hint3"), town) end

--- The records' data for this game or nil: the ROM's own sibs.lua (a record without one would get Emerald's from data/sibs.lua)
---@return table? data
function M.load()
  local ok, d = pcall(require, "data.sibs")
  local cur = require("lib.romselect").current
  if not ok or type(d) ~= "table" or (cur and cur.id and d.id ~= cur.id) then return nil end
  return d
end

--- The first byte of the slot of beat i (1-based)
---@param data table
---@param i integer beat index, 1-based
---@return integer address
function M.slot_of(data, i) return rom.TOP + data.block + (i - 1) * data.slot end

local Sib = {}
Sib.__index = Sib

--- Creates the sibling-text patcher for a game, or nil without data.
---@param env table emulator environment
---@param data table? records of this game
---@return table? sib
function M.new(env, data)
  if not data then return nil end
  return setmetatable({ env = env, data = data, bad = {}, on = {}, hexed = {}, built = {} }, Sib)
end

local function rd32(env, a) return string.unpack("<I4", env.mem.readRange(a, 4)) end
local function hexs(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end

--- "orig" or "ours" (what the script's pointer holds now), or nil with a log once when the site is not the recorded one
---@param i integer
---@return "orig"|"ours"|nil
function Sib:state(i)
  local b = self.data.beats[i]
  local n = #b.pre // 2
  local pre = self.env.mem.readRange(b.at - n, n)
  local cur = rd32(self.env, b.at)
  local kept = self.hexed[i] -- the site's bytes as hex, built again only when they change
  if not kept or kept.pre ~= pre then kept = { pre = pre, hex = hexs(pre) }; self.hexed[i] = kept end
  if kept.hex == b.pre and cur == b.orig then return "orig" end
  if kept.hex == b.pre and cur == M.slot_of(self.data, i) then return "ours" end
  if not self.bad[i] then
    self.bad[i] = true
    self.env.log(string.format("siblings page %s: the script is not the one expected: left as it is", b.id))
  end
  return nil
end

--- The slot's bytes for a page: the game's own text, the break, our page, the end; nil when the original is not the recorded one
---@param i integer
---@param page string
---@return string? bytes
function Sib:payload(i, page)
  local b = self.data.beats[i]
  local orig = self.env.mem.readRange(b.orig, b.len + 1)
  if #orig ~= b.len + 1 or orig:byte(b.len + 1) ~= 0xFF then return nil end
  local kept = self.built[i]
  if not kept or kept.orig ~= orig or kept.page ~= page then
    kept = { orig = orig, page = page, out = orig:sub(1, b.len) .. M.PAGE_BREAK .. page .. M.END }
    self.built[i] = kept
  end
  if #kept.out > self.data.slot then return nil end
  return kept.out
end

--- Does beat i's slot take the game's own text and this page?
---@param i integer
---@param page string
---@return boolean
function Sib:fits(i, page) return self.data.beats[i].len + 2 + #page <= self.data.slot end

--- Beat i shows `page` (bytes): true when it does (or already did)
---@param i integer
---@param page string
---@return boolean
function Sib:apply(i, page)
  local st = self:state(i)
  if not st then return false end
  local want = self:payload(i, page)
  if not want then return false end
  local at = M.slot_of(self.data, i)
  if self.env.mem.readRange(at, #want) ~= want and not loader.write_rom(self.env, at, want) then return false end
  if st == "orig" and not loader.write_rom(self.env, self.data.beats[i].at, string.pack("<I4", at)) then return false end
  return true
end

--- Beat i shows the game's own text again
---@param i integer
---@return boolean
function Sib:restore(i)
  local st = self:state(i)
  if st ~= "ours" then return st == "orig" end
  return loader.write_rom(self.env, self.data.beats[i].at, string.pack("<I4", self.data.beats[i].orig))
end

--- Every frame: pages = { [beat id] = bytes } for the beats to show, or nil for none (a partner is missing, or a name is not known
--- yet); idle = no script runs. Flips on a change only, and only when idle. Returns the number of beats showing a page.
---@param pages table<integer,string>?
---@param idle boolean
---@return integer? changed
function Sib:tick(pages, idle)
  if not idle then return nil end
  local n = 0
  for i, b in ipairs(self.data.beats) do
    local p = pages and pages[b.id]
    if p then
      if self:apply(i, p) then n = n + 1 end
    else
      self:restore(i)
    end
  end
  return n
end

--- How many beats show a page now (a read, no write)
---@return integer
function Sib:showing()
  local n = 0
  for i = 1, #self.data.beats do
    if self:state(i) == "ours" then n = n + 1 end
  end
  return n
end

return M
