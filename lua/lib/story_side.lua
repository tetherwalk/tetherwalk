-- SPDX-License-Identifier: GPL-3.0-or-later

local loader = require("lib.loader")

local M = {}

M.SB2_GENDER, M.SB2_STORY = 8, 0x16 -- 0x16, 0x17: padding before the Pokédex in Emerald's SaveBlock2
M.FLAG_SET, M.FLAG_GIRL = 0x21, 0x22 -- FLAG_UNUSED_0x021 and 0x022: not synced (policy 0), so each player's own
M.VAR_INTRO = 0x92 -- VAR_LITTLEROOT_INTRO_STATE - 0x4000: 0 until the truck is left, which is when the houses are chosen
local ROM = loader.ROM_BASE
-- the rival's sheets (OBJ_EVENT_GFX_RIVAL_BRENDAN_*, _MAY_*): graphics ids, by the character
M.RIVAL = { [0] = { 100, 101, 102, 103, 104 }, [1] = { 105, 106, 107, 108, 109 } }

---@return integer halfword the load of the story's byte, with the registers of the load of the gender
function M.patched(hw) return hw & 0x3F | 0x7800 | M.SB2_STORY << 6 end

local function masked(h)
  if h & 0xF000 == 0xF000 then return 0xF000 end -- half of a BL
  if h & 0xF800 == 0x4800 then return h & 0xFF00 end -- a load from the literal pool
  return h
end

--- The hash of the window around a load at byte offset `at` (1-based into `s`), the load itself taken as the original.
local function hash(s, at, site)
  local x = 0x811C9DC5
  for o = at - site.before, at + site.after - 2, 2 do
    local h = o == at and site.hw or masked(string.unpack("<I2", s, o))
    x = ((x ~ (h & 0xFF)) * 0x01000193) & 0xFFFFFFFF
    x = ((x ~ (h >> 8)) * 0x01000193) & 0xFFFFFFFF
  end
  return x
end

local function fits(s, at, site)
  if at - site.before < 1 or at + site.after - 1 > #s then return false end
  local h = string.unpack("<I2", s, at)
  return (h == site.hw or h == M.patched(site.hw)) and hash(s, at, site) == site.hash
end

--- Every place of data/storyside.lua in this ROM: its address, in the order of the list; nil when one is not there as expected.
---@param mem table
---@param data table data/storyside.lua
---@return integer[]?
function M.locate(mem, data)
  local out, rom = {}, nil
  for i, site in ipairs(data.sites) do
    -- the US ROM: the place is where the list says
    local from = site.at - site.before
    local here = mem.readRange(from, site.before + site.after)
    if site.count == 1 and fits(here, site.before + 1, site) then
      out[i] = site.at
    else
      rom = rom or mem.readRange(ROM, data.code)
      local found = {}
      for _, h in ipairs({ site.hw, M.patched(site.hw) }) do
        local needle, p = string.pack("<I2", h), 1
        while true do
          local at = rom:find(needle, p, true)
          if not at then break end
          if at % 2 == 1 and fits(rom, at, site) then found[#found + 1] = at end
          p = at + 1
        end
      end
      table.sort(found)
      if #found ~= site.count then return nil end
      out[i] = ROM + found[site.nth] - 1
    end
  end
  return out
end

--- True once this game's places were found: the game can keep a boy and a girl (lib/screen.lua mixed_ok).
---@return boolean
function M.ready() return M.places ~= nil and M.rec == require("lib.romselect").current end

local function setup(env)
  local rec = require("lib.romselect").current
  if M.rec ~= rec then
    M.rec, M.places, M.data = rec, nil, nil
    if rec and rec.engine ~= "expansion" and rec.gameCode and rec.gameCode:match("^BPE") then
      local data = require("data.storyside")
      local places = M.locate(env.mem, data)
      if places then M.places, M.data = places, data
      elseif env.log then env.log("story side: this ROM's code is not the expected one: one character for both, as before") end
    end
  end
  return M.places
end

--- The loads in the ROM copy (again after the ROM was loaded anew).
local function patch(env)
  for i, site in ipairs(M.data.sites) do
    local at, want = M.places[i], M.patched(site.hw)
    if env.mem.read16(at) == site.hw then loader.write_rom(env, at, string.pack("<I2", want)) end
  end
end

--- The story's side this game plays now (0 boy's house, 1 girl's), or nil outside Emerald.
---@param mem table
---@param save table lib/save.lua
---@return integer?
function M.current(mem, save)
  if not M.ready() then return nil end
  if save:flag(M.FLAG_SET) == 1 then return save:flag(M.FLAG_GIRL) == 1 and 1 or 0 end
  local sb2 = save:sb2()
  return sb2 and mem.read8(sb2 + M.SB2_GENDER) or nil
end

--- Every frame, in a room or alone. `walking`: this game is on the field. `host_side`: the story's side of the room's host, for
--- a guest that knows it; nil otherwise. A new game still in the truck records its side: the host's for a guest, else its own.
---@param env table
---@param save table lib/save.lua
---@param walking boolean
---@param host_side integer?
function M.tick(env, save, walking, host_side)
  if not setup(env) then return end
  local mem, sb1 = env.mem, save:sb1()
  local sb2 = save:sb2()
  if not sb2 then return end
  local own = mem.read8(sb2 + M.SB2_GENDER)
  if walking and sb1 and own <= 1 and save:var(M.VAR_INTRO) == 0 then
    -- the host's word wins while the game is in the truck; with the host gone, a record stays as it is
    local side = host_side
    if side == nil and save:flag(M.FLAG_SET) ~= 1 then side = own end
    if side and (save:flag(M.FLAG_SET) ~= 1 or save:flag(M.FLAG_GIRL) ~= side) then
      save:write_flag(M.FLAG_GIRL, side)
      save:write_flag(M.FLAG_SET, 1)
    end
  end
  local side = M.current(mem, save)
  -- SaveBlock1.location, at +4: group, number
  if sb1 and M.data.own_maps[mem.read8(sb1 + 4) * 256 + mem.read8(sb1 + 5)] then side = own end
  if mem.read8(sb2 + M.SB2_STORY) ~= side then mem.write8(sb2 + M.SB2_STORY, side) end
  patch(env)
end

return M
