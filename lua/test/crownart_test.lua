-- SPDX-License-Identifier: GPL-3.0-or-later

-- The crown's drawing (lib/crownart.lua): its rows, its colours, the tiles they pack into and what is written to the game.
local crownart = require("lib.crownart")

local T = {}

function T.drawing()
  assert(#crownart.COLOURS <= 15, "one sprite palette: 15 colours and the transparent one")
  local known = { ["."] = true }
  for _, c in ipairs(crownart.COLOURS) do
    assert(#c[1] == 1 and not known[c[1]], "one character per colour: " .. c[1])
    known[c[1]] = true
  end
  local used = {}
  for i, row in ipairs(crownart.ROWS) do
    assert(#row == #crownart.ROWS[1], "row " .. i .. " has another width")
    for ch in row:gmatch(".") do assert(known[ch], "row " .. i .. ": no colour " .. ch); used[ch] = true end
  end
  for _, c in ipairs(crownart.COLOURS) do assert(used[c[1]], "colour not drawn: " .. c[1]) end
  assert(crownart.LEFT + #crownart.ROWS[1] <= crownart.SIZE and crownart.TOP + #crownart.ROWS <= crownart.SIZE, "fits the sprite")
end

function T.tiles()
  local words = crownart.tiles()
  assert(#words == 256, "16 tiles of 32 bytes")
  -- the first row, "......kk......", lands on sprite row TOP (10), columns 15 and 16: tile (1,1) and tile (2,1)
  assert(crownart.TOP == 10 and crownart.LEFT == 9)
  local row = 2 * 2 -- the halfword of row 2 of a tile (10 = 8 + 2)
  assert(words[(1 * 4 + 1) * 16 + row + 1 + 1] == 0x1000, "column 15: the last pixel of the second halfword, colour 1")
  assert(words[(1 * 4 + 2) * 16 + row + 1] == 0x0001, "column 16: the first pixel, colour 1")
  assert(words[(1 * 4 + 0) * 16 + row + 1] == 0, "left of the crown: transparent")
end

function T.write()
  local mem, m = {}, {}
  function mem.read16(a) return m[a] or 0 end
  function mem.write16(a, v)
    assert(a % 2 == 0 and v >= 0 and v <= 0xFFFF, "halfwords only")
    m[a] = v
  end
  local sprite, fade = 100, 1000000
  m[sprite + 4] = 3 << 12 | 0x40 -- the OAM: palette 3, tile 0x40
  assert(not crownart.written(mem, sprite, fade), "the icon's picture is not ours")
  crownart.write(mem, sprite, fade)
  assert(crownart.written(mem, sprite, fade))
  assert(m[0x06010000 + 0x40 * 32 + (1 * 4 + 2) * 32 + 8] == 0x0001, "the tiles from the sprite's tile number")
  local gold = 255 >> 3 | (214 >> 3) << 5 | (66 >> 3) << 10
  for _, buffer in ipairs({ -0x8C0, -0x4C0 }) do -- unfaded and faded, so a fade keeps the colours
    assert(m[fade + buffer + 0x200 + 3 * 32 + 2 * 2] == gold, "sprite palette 3, colour 2")
  end
end

return T
