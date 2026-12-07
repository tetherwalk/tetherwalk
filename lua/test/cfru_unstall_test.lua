-- SPDX-License-Identifier: GPL-3.0-or-later

-- lib/cfru_unstall.lua: the Toxic Debris soft-lock of Radical Red, undone in any battle
local un = require("lib.cfru_unstall")
local F = require("test.fake")
local T = {}

local AD = { scriptPtr = 0x1000, exec = 0x1100, hazardOp = 0xB0, hazardLen = 5 }
local IP = 0x08000100

local function setup(op)
  local mem = F.mem()
  mem.write32(AD.scriptPtr, IP)
  mem.write8(IP, op or 0xB0)
  return mem, un.new(mem, AD)
end

function T.the_pointer_moves_past_the_command_after_the_wait()
  local mem, u = setup()
  for _ = 1, un.STALL_FRAMES - 1 do u:frame() end
  assert(mem.read32(AD.scriptPtr) == IP, "not yet")
  u:frame(); u:frame()
  assert(mem.read32(AD.scriptPtr) == IP + 5 and u.fixed == 1)
end

function T.another_opcode_or_a_running_controller_is_left_alone()
  local mem, u = setup(0x10)
  for _ = 1, 3 * un.STALL_FRAMES do u:frame() end
  assert(mem.read32(AD.scriptPtr) == IP, "not the hazard opcode")
  local mem2, u2 = setup()
  mem2.write32(AD.exec, 1)
  for _ = 1, 3 * un.STALL_FRAMES do u2:frame() end
  assert(mem2.read32(AD.scriptPtr) == IP, "a controller is executing")
end

function T.a_pointer_that_moves_restarts_the_count()
  local mem, u = setup()
  for _ = 1, un.STALL_FRAMES - 5 do u:frame() end
  mem.write32(AD.scriptPtr, IP + 5); mem.write8(IP + 5, 0xB0)
  for _ = 1, un.STALL_FRAMES - 5 do u:frame() end
  assert(mem.read32(AD.scriptPtr) == IP + 5 and u.fixed == 0)
end

function T.a_game_without_the_command_gets_nothing()
  assert(un.addresses({ gBattlescriptCurrInstr = 1, gBattleControllerExecFlags = 2 }, {}) == nil)
  local ad = un.addresses({ gBattlescriptCurrInstr = 1, gBattleControllerExecFlags = 2 }, { CFRU_HAZARD_OP = 0xB0, CFRU_HAZARD_LEN = 5 })
  assert(ad and ad.hazardOp == 0xB0)
end

return T
