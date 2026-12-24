-- SPDX-License-Identifier: GPL-3.0-or-later

-- The "no Ball yet" decision of the first-encounter rule on Radical Red 4.1, with its own data (data/rr41/symbols.lua): the bag is
-- CFRU's five EWRAM pockets, and the balls pocket holds items past id 12.
local T = {}
local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
local RR = here .. "/../data/rr41/symbols.lua"

local function mock()
  local b = {}
  local m = {}
  function m.read8(a) return b[a] or 0 end
  function m.read16(a) return m.read8(a) | m.read8(a + 1) << 8 end
  function m.read32(a) return m.read16(a) | m.read16(a + 2) << 16 end
  function m.write8(a, v) b[a] = v & 0xFF end
  function m.write16(a, v) m.write8(a, v); m.write8(a + 1, v >> 8) end
  function m.write32(a, v) m.write16(a, v); m.write16(a + 2, v >> 16) end
  function m.readRange(a, n)
    local t = {}
    for i = 1, n do t[i] = string.char(m.read8(a + i - 1)) end
    return table.concat(t)
  end
  return m
end

function T.rr41_any_item_of_the_balls_pocket_is_a_ball()
  local keep = {}
  for k, v in pairs(package.loaded) do if k:find("^lib%.") or k == "data.symbols" then keep[k] = v end end
  for k in pairs(keep) do package.loaded[k] = nil end
  local syms = dofile(RR)
  package.loaded["data.symbols"] = syms
  local ok, err = pcall(function()
    local A, K = syms.addr, syms.const
    local m = mock()
    local sb2, key = 0x02024000, 0x5A5A
    m.write32(A.gSaveBlock2Ptr, sb2)
    m.write32(sb2 + K.SB2_KEY, key)
    local pockets = {}
    for i = 1, 5 do
      pockets[i] = 0x02030000 + i * 0x1000
      m.write32(K.BAG_PTR + 8 * (i - 1), pockets[i])
    end
    local function slot(pocket, n, id, q)
      m.write16(pockets[pocket] + 4 * n, id)
      m.write16(pockets[pocket] + 4 * n + 2, q ~ key)
    end
    for p, n in ipairs({ K.BAG_ITEMS_N, K.BAG_KEY_N, K.BAG_BALLS_N, K.BAG_TMS_N, K.BAG_BERRIES_N }) do
      for i = 0, n - 1 do slot(p, i, 0, 0) end
    end
    local c = require("lib.challenge").new(m, require("lib.save").new(m))
    assert(not c:_has_ball(), "an empty bag")
    slot(1, 0, K.ITEM_PREMIER_BALL + 40, 3)
    slot(5, 0, K.ITEM_PREMIER_BALL + 40, 3)
    assert(not c:_has_ball(), "items of the other pockets are not balls")
    slot(3, K.BAG_BALLS_N - 1, K.ITEM_PREMIER_BALL + 40, 1)
    assert(c:_has_ball(), "a ball past id 12 in the balls pocket")
    slot(3, K.BAG_BALLS_N - 1, 0, 0)
    slot(3, 0, K.ITEM_POKE_BALL, 5)
    assert(c:_has_ball(), "a Poke Ball")
    slot(3, 0, K.ITEM_POKE_BALL, 0)
    assert(not c:_has_ball(), "none left")
  end)
  for k in pairs(package.loaded) do if k:find("^lib%.") or k == "data.symbols" then package.loaded[k] = nil end end
  for k, v in pairs(keep) do package.loaded[k] = v end
  assert(ok, err)
end

return T
