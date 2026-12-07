-- SPDX-License-Identifier: GPL-3.0-or-later

-- The shared starter of FireRed/LeafGreen: the rival takes the third ball in both games.
-- His ball is read from VAR_STARTER_MON by 30 compares in the rival scripts (`compare VAR_STARTER_MON, n; goto_if/call_if EQ`). While
-- a save holds a line (VAR_COOP_RIVAL = R + 1) those compares read VAR_COOP_RIVAL instead, rewritten in the in-memory ROM (never the
-- .gba file); VAR_STARTER_MON itself stays the player's own pick, so the roamer, the tutor and Oak's text keep following it.
-- No address is written here: the window, the count and the vars come from the picks data (tools/games/bpre.mjs story.picks).
local loader = require("lib.loader")

local M = {}
local BLOCK = 4096
local OP_CALLSTD, OP_LOADWORD, OP_GOTO_IF, OP_CALL_IF, OP_SETVAR, OP_LOCK, OP_FACEPLAYER = 0x09, 0x0F, 0x06, 0x07, 0x16, 0x6A, 0x5A
local OP_BUFFERSPECIES = 0x7D -- bufferspeciesname <buffer>, <var>: 4 bytes

local Line = {}
Line.__index = Line

--- env: the emulator environment (mem, rom_write8, log); g: group 1 of the picks data (rival = "third"); K: the game's constants
--- slot: 8 free ROM bytes (loader.WALK_SLOT, below the step-back scripts) for the rival's own walk, or nil (then he keeps the game's walk)
---@param env table emulator environment
---@param g table group 1 of the picks data
---@param K table game constants
---@param slot integer ROM address of 8 free bytes
---@return table line
function M.new(env, g, K, slot)
  return setmetatable({ env = env, g = g, own = K.VAR_STARTER_MON, coop = K.VAR_COOP_RIVAL, slot = slot }, Line)
end

local function lowest_root(g)
  local lo
  for a in pairs(g.roots) do lo = math.min(lo or a, a) end
  return lo
end

-- A site is `compare_var_to_value <var16>, <n>` followed by `goto_if` or `call_if` with the condition EQ (1) and a ROM pointer.
-- Returns the var and the value when the bytes at i (1-based in s) are one, else nil.
local function site_at(s, i)
  if s:byte(i) ~= 0x21 or s:byte(i + 4) ~= 0x00 then return nil end
  local op = s:byte(i + 5)
  if (op ~= OP_GOTO_IF and op ~= OP_CALL_IF) or s:byte(i + 6) ~= 0x01 or s:byte(i + 10) ~= 0x08 then return nil end
  return s:byte(i + 1) | s:byte(i + 2) << 8, s:byte(i + 3)
end

--- Finds the sites in the window [lowest root - rival_window, lowest root): the original ones (VAR_STARTER_MON == n, n 0-2) and the
--- ones already redirected (VAR_COOP_RIVAL == n + 1, a Lua reload keeps the ROM copy patched). Cached: the ROM does not move.
---@return table[] sites
function Line:scan()
  if self.sites then return self.sites end
  local g, m = self.g, self.env.mem
  -- a hack whose roots lie far from the original script area names it (rival_from, rival_to); else the window below the lowest root
  local hi = g.rival_to or lowest_root(g)
  local lo = g.rival_from or hi - g.rival_window
  local parts = {}
  for a = lo, hi - 1, BLOCK do parts[#parts + 1] = m.readRange(a, math.min(BLOCK, hi - a)) end
  local s = table.concat(parts)
  local sites = {}
  for i = 1, #s - 10 do
    local var, val = site_at(s, i)
    if var == self.own and val <= 2 then
      sites[#sites + 1] = { addr = lo + i - 1, n = val }
    elseif var == self.coop and val >= 1 and val <= 3 then
      sites[#sites + 1] = { addr = lo + i - 1, n = val - 1 }
    end
  end
  self.sites = sites
  return sites
end

-- The variable a site compares (bytes: the site is at an odd address half of the time and a 16-bit read there is rotated)
local function var_at(env, addr)
  local b = env.mem.readRange(addr + 1, 2)
  return b:byte(1) | b:byte(2) << 8
end

--- How many sites read VAR_COOP_RIVAL now
---@return integer
function Line:patched()
  local c, m = 0, self.env.mem
  for _, st in ipairs(self:scan()) do
    if var_at(self.env, st.addr) == self.coop then c = c + 1 end
  end
  return c
end

local function set_site(self, st, var, val)
  local ok = loader.write_rom(self.env, st.addr + 1, string.char(var & 0xFF, var >> 8, val, 0))
  return ok
end

--- The sites read VAR_COOP_RIVAL (n + 1). Refuses (and logs once) when their count is not the data's: the game keeps its rival.
---@return boolean
function Line:apply()
  local sites = self:scan()
  if #sites ~= self.g.rival_sites then
    if not self.refused then
      self.refused = true
      self.env.log(string.format("rival line: %d sites, expected %d: left as it is", #sites, self.g.rival_sites))
    end
    return false
  end
  for _, st in ipairs(sites) do
    if var_at(self.env, st.addr) ~= self.coop and not set_site(self, st, self.coop, st.n + 1) then return false end
  end
  return true
end

--- Back to the game's own bytes (VAR_STARTER_MON == n)
function Line:restore()
  for _, st in ipairs(self:scan()) do
    if var_at(self.env, st.addr) ~= self.own then set_site(self, st, self.own, st.n) end
  end
  return true
end

-- ---- the rival's walk round a player on Bulbasaur's tile ----------------------------------------------------------------------
-- The rival takes Squirtle (line 3) while this player has Bulbasaur (own 0): the game's walk to Squirtle's ball (down 1, right 4 along
-- row 5) crosses the tile below Bulbasaur's ball, where this player stands, and a script's movement ignores collisions, so he walks
-- through the player. His own list goes round by row 6 (down 2, right 4, up 1) and ends where the game's ends, the tile below
-- Squirtle's ball facing up. RivalWalksToSquirtle's `applymovement 8, <list>` points at it (the ROM copy only, like the compares);
-- every other case keeps the game's walk. Nothing is written when the bytes are not the ones read from the ROM.
local WALK_OP, WALK_ID = 0x4F, 8
local WALK_GAME = "\x10\x13\x13\x13\x13\x2e\xfe"
local WALK_AROUND = "\x10\x10\x13\x13\x13\x13\x11\xfe"
M.WALK_AROUND = WALK_AROUND
local WALK_LINE, WALK_OWN, WALK_GROUP = 3, 0, 3 -- VAR_COOP_RIVAL, the player's own VAR_STARTER_MON, park[3] = the walk to ball 2 (Squirtle)

--- { at = the list pointer's address, orig = the game's list } or false. Cached: the ROM does not move.
---@return table|false site
function Line:walk_site()
  if self.walk ~= nil then return self.walk end
  self.walk = false
  local r = self.g.park[WALK_GROUP]
  if not (r and self.slot) then return false end
  local m = self.env.mem
  local s = m.readRange(r[1], 16)
  if #s < 16 or s:byte(1) ~= WALK_OP or s:byte(2) ~= WALK_ID or s:byte(3) ~= 0 or s:byte(7) ~= 0x08 then return false end
  local ptr = string.unpack("<I4", s, 4)
  local near = m.readRange(r[2], 0x100)
  local i = near:find(WALK_GAME, 1, true)
  local orig = i and r[2] + i - 1
  if not orig or (ptr ~= orig and ptr ~= self.slot) then
    self.env.log("rival walk: the script is not the one expected: left as it is")
    return false
  end
  self.walk = { at = r[1] + 3, orig = orig }
  return self.walk
end

local function walk_ptr(self, w) return string.unpack("<I4", self.env.mem.readRange(w.at, 4)) end

--- Whether the rival's script points at the own list now
---@return boolean
function Line:walking_around()
  local w = self:walk_site()
  return w and walk_ptr(self, w) == self.slot or false
end

--- Points the rival's walk script at the own list.
---@return boolean
function Line:walk_apply()
  local w = self:walk_site()
  if not w then return false end
  local cur = self.env.mem.readRange(self.slot, #WALK_AROUND)
  if cur ~= WALK_AROUND and cur ~= string.rep("\xFF", #WALK_AROUND) then
    if not self.walk_busy then self.walk_busy = true; self.env.log("rival walk: the slot is not free: left as it is") end
    return false
  end
  return loader.write_rom(self.env, self.slot, WALK_AROUND) and loader.write_rom(self.env, w.at, string.pack("<I4", self.slot))
end

--- Puts the game's own walk list back.
---@return boolean
function Line:walk_restore()
  local w = self:walk_site()
  if not w then return true end
  if not loader.write_rom(self.env, w.at, string.pack("<I4", w.orig)) then return false end
  if self.env.mem.readRange(self.slot, #WALK_AROUND) == WALK_AROUND then loader.write_rom(self.env, self.slot, string.rep("\xFF", #WALK_AROUND)) end
  return true
end

--- Every frame with the save's VAR_COOP_RIVAL (nil = no save) and this player's own VAR_STARTER_MON: applies or restores on a change only.
---@param v integer? VAR_COOP_RIVAL, nil without a save
---@param own integer? VAR_STARTER_MON
function Line:tick(v, own)
  if v == nil then return end
  local want = v ~= 0
  if self.on == nil then -- first look: what the ROM copy holds is the state
    local n = #self:scan()
    self.on = n > 0 and self:patched() == n
    self.around = self:walking_around()
  end
  if want ~= self.on then
    if want then self.on = self:apply() else self:restore(); self.on = false end
  end
  local around = self.on and v == WALK_LINE and own == WALK_OWN
  if around ~= self.around then
    if around then self.around = self:walk_apply() else self.around = not self:walk_restore() end
  end
end

--- The `setvar VAR_TEMP_1..4, <value>` of a ball's root (after lock and faceplayer): { { var, val } x4 } in TEMP_1..4 order, or nil.
--- Other commands of the prefix are skipped when they are a plain setvar or a bufferspeciesname (Radical Red's root also sets its
--- own species vars between the four); the prefix ends at the first other command.
---@param addr integer
---@return table[]? vars
function Line:root_setvars(addr)
  local s = self.env.mem.readRange(addr, 48)
  local i, out, n = 1, {}, 0
  while s:byte(i) == OP_LOCK or s:byte(i) == OP_FACEPLAYER do i = i + 1 end
  while true do
    local op = s:byte(i)
    if op == OP_SETVAR then
      local var = s:byte(i + 1) | s:byte(i + 2) << 8
      if var >= 0x4001 and var <= 0x4004 and not out[var - 0x4000] then
        out[var - 0x4000] = { var, s:byte(i + 3) | s:byte(i + 4) << 8 }
        n = n + 1
      end
      i = i + 5
    elseif op == OP_BUFFERSPECIES then
      i = i + 4
    else
      break
    end
  end
  return n == 4 and out or nil
end

--- The root's `callstd MSGBOX_DEFAULT` (loadword 0, <ptr>; callstd 4): its address, found within 128 bytes of the root
---@param addr integer
---@return integer? address
function Line:root_callstd(addr)
  local s = self.env.mem.readRange(addr, 128)
  for i = 1, #s - 7 do
    if s:byte(i) == OP_LOADWORD and s:byte(i + 1) == 0 and (s:byte(i + 5) == 0x08 or s:byte(i + 5) == 0x09) and s:byte(i + 6) == OP_CALLSTD and s:byte(i + 7) == 4 then
      return addr + i - 1 + 6
    end
  end
  return nil
end

--- ChoseStarter (the script that gives the Pokemon): the target of the first `goto_if EQ` inside the first ball's confirm
---@return integer? address
function Line:chose_starter()
  local r = self.g.confirm[1]
  local s = self.env.mem.readRange(r[1], r[2] - r[1])
  for i = 1, #s - 5 do
    if s:byte(i) == OP_GOTO_IF and s:byte(i + 1) == 1 and s:byte(i + 5) == 0x08 then
      return string.unpack("<I4", s, i + 2)
    end
  end
  return nil
end

--- The first native wait after the give: [ChoseStarter, the lowest RivalWalksTo start)
---@return integer[]? range { first, last }
function Line:give_range()
  local lo = self:chose_starter()
  if not lo then return nil end
  local hi
  for _, p in ipairs(self.g.park) do hi = math.min(hi or p[1], p[1]) end
  if hi <= lo then return nil end
  return { lo, hi }
end

return M
