-- SPDX-License-Identifier: GPL-3.0-or-later

local solo = require("lib.solo")
local F = require("test.fake")
local save = require("lib.save")
local T = {}

function T.mode_roundtrip()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10)
  local s = save.new(env.mem)
  assert(solo.mode(s) == 0, "a new game: none")
  solo.set_mode(s, 1)
  assert(solo.mode(s) == 1)
end

-- A home that is not zero in a new game (HOME_CLEAR, 1.9.2's hall records with EOS in each name[0]): zeroed once and marked; the
-- game's clear breaks the mark, and the next look zeroes it again; a home without HOME_CLEAR is never written
function T.home_clear()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10)
  local s = save.new(env.mem)
  local h = s:home()
  local m = env.mem
  for i = 6, save.HOME_BYTES or 384, 16 do m.write8(h + i, 0xFF) end
  assert(s:home() == h and m.read8(h + 6) == 0xFF, "no HOME_CLEAR on this data: the home is left as it is")
  local was = { save.HOME_CLEAR, save.HOME_BYTES }
  save.HOME_CLEAR, save.HOME_BYTES = 0x174, 384
  local ok, err = pcall(function()
    assert(s:home() == h, "the same base")
    for i = 0, 383 do if i < 0x174 or i > 0x177 then assert(m.read8(h + i) == 0, "zeroed at +" .. i) end end
    assert(m.read32(h + 0x174) == save.HOME_MARK, "the mark")
    m.write8(h + 0x40, 1)
    s:home()
    assert(m.read8(h + 0x40) == 1, "a marked home is not zeroed again")
    m.write16(h + 0x174, 0); m.write8(h + 0x176, 0xFF) -- the game's clear (winStreak 0, name[0] EOS)
    s:home()
    assert(m.read8(h + 0x40) == 0 and m.read32(h + 0x174) == save.HOME_MARK, "a new game's home is zeroed again")
  end)
  save.HOME_CLEAR, save.HOME_BYTES = was[1], was[2]
  assert(ok, err)
end

return T
