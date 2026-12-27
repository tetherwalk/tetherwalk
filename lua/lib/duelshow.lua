-- SPDX-License-Identifier: GPL-3.0-or-later

-- The Final Duel's opening. The game's mugshot transition (B_TRANSITION_CHAMPION / BLUE) puts the Champion's own portrait over
-- the player's; for the duel that table entry shows the partner instead: the game's front picture of the boy or the girl, with
-- that picture's banner colours. Changed in the in-memory copy of the ROM just before the duel and put back after it, so the
-- League's Champion looks as always.

local syms = require("data.symbols")
local loader = require("lib.loader")
local A, K = syms.addr, syms.const

local M = {}

-- pret battle_transition.c: the u8 picture ids (5 mugshots, the Champion's the last), then s16[5][2] rotation scales and
-- s16[5][2] coords; sPlayerMugshotsPals[2] follows the opponents' five palette pointers. The top banner's own colours are
-- entries 5 to 9 of the opponent's palette (10 to 15 are replaced by the player's, whose first five are a banner's too)
local CHAMPION = 4
local IDS, SCALES, COORDS, PLAYER_PALS = CHAMPION, 6 + CHAMPION * 4, 0x1A + CHAMPION * 4, 0x14
local PAL, BANNER, BANNER_BYTES = CHAMPION * 4, 5 * 2, 5 * 2

local function write(env, addr, bytes)
  for i, b in ipairs(bytes) do env.rom_write8(addr - loader.ROM_BASE + i - 1, b) end
end

--- Shows the partner in the transition. gender: the partner's (0 boy, 1 girl).
--- Returns what M.restore puts back, or nil when this ROM's table is not the game's own (then the duel opens as before).
---@param env table { mem, rom_write8 }
---@param gender? integer
---@return table?
function M.apply(env, gender)
  local ids, pals = A.sMugshotsTrainerPicIDsTable, A.sOpponentMugshotsPals
  local pic = gender == 1 and K.TRAINER_PIC_PARTNER_F or K.TRAINER_PIC_PARTNER_M
  if not (ids and pals and pic) then return nil end
  if K.CFRU_EXT_FLAGS then return nil end -- CFRU (Radical Red) draws its own mugshot: the table changes the banner only
  local mem = env.mem
  -- the first mugshot's scale as both games ship it (0x200): anything else and this is not the table we know
  if mem.read16(ids + 6) ~= 0x200 or mem.read16(ids + 8) ~= 0x200 then return nil end
  local pal = mem.read32(pals + PLAYER_PALS + (gender == 1 and 4 or 0))
  local top = mem.read32(pals + PAL)
  if (pal >> 25) ~= (loader.ROM_BASE >> 25) or (top >> 25) ~= (loader.ROM_BASE >> 25) then return nil end
  -- byte by byte: the two tables are halfword-aligned
  local function read(addr, n)
    local b = {}
    for i = 1, n do b[i] = mem.read8(addr + i - 1) end
    return { addr, b }
  end
  local saved = { read(ids + IDS, 1), read(ids + SCALES, 4), read(ids + COORDS, 4), read(top + BANNER, BANNER_BYTES) }
  local banner = read(pal, BANNER_BYTES)[2]
  -- a plain portrait's size and place: the Champion's are made for his own picture
  write(env, ids + IDS, { pic })
  write(env, ids + SCALES, { 0, 2, 0, 2 }) -- 0x200 twice
  write(env, ids + COORDS, { 0, 0, 0, 0 })
  write(env, top + BANNER, banner)
  return saved
end

---@param env table { mem, rom_write8 }
---@param saved table what M.apply returned
function M.restore(env, saved)
  for _, s in ipairs(saved) do write(env, s[1], s[2]) end
end

return M
