-- SPDX-License-Identifier: GPL-3.0-or-later

-- lib/sound_guard.lua: a false link in the lists of sound channels becomes the end of the list
local guard = require("lib.sound_guard")
local F = require("test.fake")
local T = {}

local HEAD, SI, CGB, P1, P2, T1, T2 = 0x03007FF0, 0x03005F50, 0x03007080, 0x03007300, 0x03007340, 0x030020C8, 0x030023E8
local WALK = 0x081DCA8E
local ON = { SOUND_CHAIN_WALK = WALK }
local CHANS = SI + 0x50

local function engine()
  local mem = F.mem()
  mem.write32(HEAD, SI)
  mem.write32(SI + 0x1C, CGB); mem.write32(SI + 0x24, P1)
  mem.write8(P1 + 8, 10); mem.write32(P1 + 0x2C, T1); mem.write32(P1 + 0x3C, P2)
  mem.write8(P2 + 8, 3); mem.write32(P2 + 0x2C, T2); mem.write32(P2 + 0x3C, 0)
  return mem
end

function T.a_good_list_is_left_alone()
  local mem = engine()
  mem.write32(T1 + 0x20, CHANS); mem.write32(CHANS + 0x34, CGB); mem.write32(CGB + 0x30, CHANS)
  local g = guard.new(mem, ON)
  g:frame()
  assert(g.fixed == 0 and mem.read32(T1 + 0x20) == CHANS and mem.read32(CHANS + 0x34) == CGB and mem.read32(CGB + 0x30) == CHANS)
end

function T.a_false_link_becomes_the_end_wherever_it_is()
  local mem, said = engine(), {}
  local g = guard.new(mem, ON, { log = function(l) said[#said + 1] = l end })
  g:frame()
  local bad = { T1 + 9 * 0x50 + 0x20, T2 + 2 * 0x50 + 0x20, CHANS + 11 * 0x40 + 0x34, CHANS + 0x30, CGB + 3 * 0x40 + 0x34 }
  for i, at in ipairs(bad) do mem.write32(at, i << 16) end
  g:frame()
  for _, at in ipairs(bad) do assert(mem.read32(at) == 0, string.format("%08x", at)) end
  assert(g.fixed == #bad and #said == #bad and said[1]:find("00010000", 1, true))
  g:frame()
  assert(g.fixed == #bad, "nothing left to clear")
end

function T.the_rest_of_a_track_and_a_channel_is_not_touched()
  local mem = engine()
  mem.write32(T1 + 0x24, 0x00050000); mem.write32(CHANS + 0x2C, 0x00050000); mem.write32(CHANS + 0x38, 0x08123456)
  guard.new(mem, ON):frame()
  assert(mem.read32(T1 + 0x24) == 0x00050000 and mem.read32(CHANS + 0x2C) == 0x00050000 and mem.read32(CHANS + 0x38) == 0x08123456)
end

function T.before_the_engine_is_set_up_nothing_is_written_and_later_it_works()
  local mem = F.mem()
  local g = guard.new(mem, ON)
  g:frame()
  assert(g.fixed == 0 and not g.blocks)
  local set = engine()
  g.mem = set
  set.write32(T1 + 0x20, 0x00040000)
  g:frame()
  assert(set.read32(T1 + 0x20) == 0)
end

local function cpu(pc, r4)
  local r = { pc = pc, r4 = r4 }
  return r, { reg = function(n) return r[n] end, set_reg = function(n, v) r[n] = v end }
end

function T.a_walk_already_lost_is_led_back_to_a_real_channel()
  local mem = engine()
  local r, env = cpu(WALK + 0x26, 0x05231808)
  local g = guard.new(mem, ON, env)
  g:frame()
  assert(r.r4 == CHANS + 11 * 0x40 and r.pc == WALK + 0x26 and g.led == 1)
  g:frame()
  assert(g.led == 1, "a real channel is left alone")
end

function T.a_good_walk_and_other_code_keep_their_registers()
  for _, c in ipairs({ { WALK, CHANS }, { WALK + 0x26, 0 }, { WALK - 2, 0x05231808 }, { WALK + 0x2A, 0x05231808 }, { 0x1C4, 7 } }) do
    local r, env = cpu(c[1], c[2])
    guard.new(engine(), ON, env):frame()
    assert(r.r4 == c[2], string.format("%08x", c[1]))
  end
end

function T.another_game_gets_nothing()
  assert(guard.new(F.mem(), {}) == nil)
end

return T
