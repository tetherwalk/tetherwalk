-- SPDX-License-Identifier: GPL-3.0-or-later

-- The Toxic Debris soft-lock of Radical Red 4.1, fixed in every battle of
-- the game, with Extreme+ on or off. CFRU's handler for the hazard command (opcode CFRU_HAZARD_OP, operand a script pointer) keeps a
-- 2-bit layer counter per side and, on its third trigger, ends in a bare pop: the script pointer is neither advanced nor moved, so the
-- same command runs every frame and the battle waits forever. Seen as the same pointer on that opcode with nothing executing
-- (gBattleControllerExecFlags 0) for STALL_FRAMES frames, the pointer is moved past the command (CFRU_HAZARD_LEN bytes), which is what
-- its first two triggers do. Nothing is invented: no ROM byte changes, and a game without the two consts (every other game) does nothing.
local M = {}
M.__index = M

M.STALL_FRAMES = 120 -- a command waiting on a script, an animation or a text box is never this long on one opcode with nothing executing

--- AD: { scriptPtr, exec, hazardOp, hazardLen } (addresses and consts of the game's data); nil when the game has no such command
---@param A table symbol addresses
---@param K table symbol constants
---@return table? AD
function M.addresses(A, K)
  if not (K.CFRU_HAZARD_OP and K.CFRU_HAZARD_LEN and A.gBattlescriptCurrInstr and A.gBattleControllerExecFlags) then return nil end
  return { scriptPtr = A.gBattlescriptCurrInstr, exec = A.gBattleControllerExecFlags, hazardOp = K.CFRU_HAZARD_OP, hazardLen = K.CFRU_HAZARD_LEN }
end

--- mem: read8/read32/write32; AD: M.addresses(...), or a table with the same four fields
---@param mem table memory reader
---@param AD table
---@return table
function M.new(mem, AD)
  return setmetatable({ mem = mem, AD = AD, n = 0, fixed = 0 }, M)
end

--- once a frame, in a battle only (the caller says so: outside one the pointer holds a stale address that is never read)
function M:frame()
  local AD, mem = self.AD, self.mem
  if not (AD and AD.scriptPtr) then return end
  local ip = mem.read32(AD.scriptPtr)
  if ip == self.ip and mem.read32(AD.exec) == 0 and mem.read8(ip) == AD.hazardOp then
    self.n = self.n + 1
    if self.n >= M.STALL_FRAMES then
      mem.write32(AD.scriptPtr, ip + AD.hazardLen)
      self.n, self.fixed = 0, self.fixed + 1
    end
  else
    self.ip, self.n = ip, 0
  end
end

--- when the battle ends
function M:reset() self.ip, self.n = nil, 0 end

return M
