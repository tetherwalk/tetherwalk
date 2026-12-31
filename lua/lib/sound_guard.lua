-- SPDX-License-Identifier: GPL-3.0-or-later

-- A freeze of Radical Red 4.1 in its sound engine, stopped before it happens. Each track of a song keeps the list of the sound channels
-- that play its notes: a pointer to the first one, and in each channel a pointer to the next, 0 at the end. Seen three times in long
-- games: a false value (a small number in the high half, 0x00050000) stands where the 0 should be. The engine follows it out of the
-- list and never comes back: picture, keys and music stop for good. The value is inherited from note to note for many frames before
-- the engine walks that far, so once a frame every link that is not an address of the fast RAM (where all of them live) becomes the 0
-- it should have been. A walk that is already lost (it read the value in the very frame it was written) is led back to a real channel,
-- whose list ends. No ROM byte changes, and a game without the const SOUND_CHAIN_WALK does nothing.
local M = {}
M.__index = M

-- the sound engine every Gen 3 game carries (pret m4a_internal.h, reference only): SoundInfo and its players, tracks and channels
local HEAD = 0x03007FF0 -- the address of SoundInfo, at the same place in every game that uses the engine
local INFO = { CGB = 0x1C, PLAYER = 0x24, CHANS = 0x50, CHAN = 0x40, MAX = 12 }
local PLAYER = { COUNT = 0x08, TRACKS = 0x2C, NEXT = 0x3C, MAX = 8 }
local TRACK = { SIZE = 0x50, CHAN = 0x20, MAX = 16 }
local PREV, NEXT = 0x30, 0x34 -- of a channel, the four of the old hardware included
local CGB_CHANS = 4
local WALK_LEN = 0x28 -- the walk's code: from its first instruction to the last, with r4 = the channel
local IWRAM = 3 -- the high byte of every address of the fast RAM
local SAID = 20 -- lines in the log at most

local function iwram(p) return p >> 24 == IWRAM end

---@param mem table memory access (read8/read32/readRange/write32)
---@param K table symbol constants
---@param env? table log, reg(name) and set_reg(name, value)
---@return table? nil in a game that does not need it
function M.new(mem, K, env)
  if not K.SOUND_CHAIN_WALK then return nil end
  env = env or {}
  return setmetatable({ mem = mem, walk = K.SOUND_CHAIN_WALK, log = env.log, reg = env.reg, set_reg = env.set_reg, fixed = 0, led = 0 }, M)
end

--- the blocks to look at, worked out once: { base, count, size, offsets }; nil while the engine is not set up yet
function M:layout()
  local mem = self.mem
  local si = mem.read32(HEAD)
  if not iwram(si) then return nil end
  local cgb, p, blocks = mem.read32(si + INFO.CGB), mem.read32(si + INFO.PLAYER), {}
  if not (iwram(cgb) and iwram(p)) then return nil end
  for _ = 1, PLAYER.MAX do
    if not iwram(p) then break end
    local n, tracks = mem.read8(p + PLAYER.COUNT), mem.read32(p + PLAYER.TRACKS)
    if n > 0 and n <= TRACK.MAX and iwram(tracks) then blocks[#blocks + 1] = { tracks, n, TRACK.SIZE, { TRACK.CHAN } } end
    p = mem.read32(p + PLAYER.NEXT)
  end
  blocks[#blocks + 1] = { si + INFO.CHANS, INFO.MAX, INFO.CHAN, { PREV, NEXT } }
  blocks[#blocks + 1] = { cgb, CGB_CHANS, INFO.CHAN, { PREV, NEXT } }
  return blocks
end

--- once a frame
function M:frame()
  local mem = self.mem
  local si = mem.read32(HEAD)
  if si ~= self.si or not self.blocks then -- a game that has just started, or restarted
    self.blocks = self:layout()
    self.si = self.blocks and si or nil
    if not self.blocks then return end
  end
  for _, b in ipairs(self.blocks) do
    local base, count, size = b[1], b[2], b[3]
    local raw = mem.readRange(base, count * size)
    for i = 0, count - 1 do
      for _, off in ipairs(b[4]) do
        local at = i * size + off
        local top = raw:byte(at + 4)
        if top ~= IWRAM then
          local v = string.unpack("<I4", raw, at + 1)
          if v ~= 0 then
            mem.write32(base + at, 0)
            self.fixed = self.fixed + 1
            if self.log and self.fixed <= SAID then self.log(string.format("sound: a false link %08x at %08x, cleared", v, base + at)) end
          end
        end
      end
    end
  end
  self:lost()
end

--- the processor inside the walk with a channel that is none: it would never come out
function M:lost()
  if not (self.reg and self.set_reg) then return end
  local pc = self.reg("pc") & 0xFFFFFFFF
  if pc < self.walk or pc > self.walk + WALK_LEN then return end
  local r4 = self.reg("r4") & 0xFFFFFFFF
  if r4 == 0 or iwram(r4) then return end
  self.set_reg("r4", self.si + INFO.CHANS + (INFO.MAX - 1) * INFO.CHAN)
  self.led = self.led + 1
  if self.log and self.led <= SAID then self.log(string.format("sound: the engine was lost at %08x, led back", r4)) end
end

return M
