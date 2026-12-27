-- SPDX-License-Identifier: GPL-3.0-or-later

-- The Final Duel's crown: our own drawing (gold, a ruby and sapphires). The stub makes the sprite with the game's item icon
-- function (CMD_CROWN, patches/coop_field.h), which gives it 16 tiles, a palette and the code that follows a character; this
-- module writes our picture and colours over what the icon loaded. Hardware addresses only: the game's are passed in.
local M = {}

-- the drawing, one string per row; "." is transparent, every other character names a colour of M.COLOURS
M.ROWS = {
  "......kk......",
  ".....krRk.....",
  ".kk..krrk..kk.",
  "kbBk.kyyk.kbBk",
  "kbbkkyYyokkbbk",
  "kyykyYyyoykyok",
  "kyYyyYyyyyyyok",
  "kyYyyyRryyyyok",
  "kyyBbyrryBbyok",
  "kyyyyyyyyyyook",
  ".kooooooooook.",
  "..kkkkkkkkkk..",
}
-- { character, red, green, blue }: the position in this list is the colour's index in the sprite's palette (0 is transparent)
M.COLOURS = {
  { "k", 66, 41, 16 }, -- outline
  { "y", 255, 214, 66 }, -- gold
  { "Y", 255, 247, 165 }, -- gold, lit
  { "o", 214, 148, 24 }, -- gold, shaded
  { "r", 222, 33, 49 }, -- ruby
  { "R", 255, 148, 156 }, -- ruby, lit
  { "b", 33, 99, 222 }, -- sapphire
  { "B", 148, 206, 255 }, -- sapphire, lit
}

-- the sprite is 32x32: where the drawing sits in it. Column 9 centres it on the sprite, and so on the character under it.
M.SIZE = 32
M.LEFT, M.TOP = 9, 10
-- The stub puts the sprite at the character's sprite plus (x, y). The last row of the drawing covers the top of the head: the
-- FireRed family draws its trainers' heads one row lower than Emerald.
M.DX = 0
M.DY_EMERALD, M.DY_FIRERED = -6, -5
-- Until the picture is ours the sprite holds the game's icon: it is made this far to the side (off a 240 wide screen)
M.HIDDEN_X = 256

local OBJ_TILES = 0x06010000 -- OBJ VRAM, 32 bytes per 4bpp tile
-- The game's palette buffers, from gPaletteFade (palette.c declares both just before it, in every Western Emerald and FireRed):
-- the fade redraws `faded` from `unfaded`, so ours is written in both. The sprite palettes are the second half.
local UNFADED, FADED, OBJ_HALF = -0x8C0, -0x4C0, 0x200

local tiles, first -- built once: the 256 halfwords of the sprite's tiles, and the index of the first one that is not zero

--- The colour index of each character.
local function indexes()
  local t = { ["."] = 0 }
  for i, c in ipairs(M.COLOURS) do t[c[1]] = i end
  return t
end

--- The sprite's tiles as halfwords, 1D mapping: 4x4 tiles row after row, each 8 rows of 2 halfwords, the left pixel lowest.
---@return integer[] words 256 halfwords
function M.tiles()
  if tiles then return tiles end
  local colour = indexes()
  local t = {}
  for i = 1, M.SIZE * M.SIZE // 4 do t[i] = 0 end
  for row, line in ipairs(M.ROWS) do
    local y = M.TOP + row - 1
    for col = 1, #line do
      local x = M.LEFT + col - 1
      local v = colour[line:sub(col, col)]
      local i = ((y // 8) * (M.SIZE // 8) + x // 8) * 16 + (y % 8) * 2 + (x % 8) // 4 + 1
      t[i] = t[i] | v << (x % 4) * 4
    end
  end
  for i = #t, 1, -1 do if t[i] ~= 0 then first = i end end
  tiles = t
  return tiles
end

--- The 16 palette entries as the game stores them (BGR555).
---@return integer[]
function M.palette()
  local p = {}
  for i = 1, 16 do p[i] = 0 end
  for i, c in ipairs(M.COLOURS) do p[i + 1] = c[2] >> 3 | (c[3] >> 3) << 5 | (c[4] >> 3) << 10 end
  return p
end

--- Where the sprite's tiles and its two palette copies are (its OAM holds the tile and palette numbers).
local function places(mem, sprite, palette_fade)
  local attr2 = mem.read16(sprite + 4)
  local at = OBJ_HALF + (attr2 >> 12) * 32
  return OBJ_TILES + (attr2 & 0x3FF) * 32, palette_fade + UNFADED + at, palette_fade + FADED + at
end

--- Is our picture in this sprite? (The first halfword of the drawing and the first colour.)
---@param mem table
---@param sprite integer address of the sprite
---@param palette_fade integer address of gPaletteFade
---@return boolean
function M.written(mem, sprite, palette_fade)
  local words = M.tiles()
  local vram, unfaded = places(mem, sprite, palette_fade)
  return mem.read16(vram + (first - 1) * 2) == words[first] and mem.read16(unfaded + 2) == M.palette()[2]
end

--- Writes our tiles and colours over the sprite's (halfwords: VRAM ignores single bytes).
---@param mem table
---@param sprite integer address of the sprite
---@param palette_fade integer address of gPaletteFade
function M.write(mem, sprite, palette_fade)
  local vram, unfaded, faded = places(mem, sprite, palette_fade)
  for i, v in ipairs(M.tiles()) do mem.write16(vram + (i - 1) * 2, v) end
  for i, v in ipairs(M.palette()) do
    mem.write16(unfaded + (i - 1) * 2, v)
    mem.write16(faded + (i - 1) * 2, v)
  end
end

return M
