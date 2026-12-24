-- SPDX-License-Identifier: GPL-3.0-or-later

-- The self-test of a modified game (romselect.modified): what the client can see cheaply that the app's check of the image cannot.
-- M.before() runs before the stub ever goes in: the free EWRAM our mailbox lives in is empty (or holds our own mailbox, a loaded
-- state), and the save block's unused area, where co-op keeps its notes, is empty or ours. Test:frame() runs on every overworld
-- frame with the stub in: its callback advances, and nobody else writes the mailbox or the free EWRAM around it. It only reads.
local mailbox = require("lib.mailbox")
local syms = require("data.symbols")
local expected = require("data.expected")
local save = require("lib.save")
local build = require("lib.build")
local A, K = syms.addr, syms.const

local M = {
  FRAMES = 300,  -- overworld frames with the stub in before the test is passed
  BEATS = 150,   -- the stub's heartbeat must have advanced at least this much over them
  EVERY = 60,    -- how often the mailbox and the free EWRAM are looked at, also after passing
}
local END = 0x02040000 -- the end of EWRAM
local ORACLE_BYTES = 64

local function zero(mem, from, to)
  return to <= from or mem.readRange(from, to - from) == string.rep("\0", to - from)
end

-- The free EWRAM outside our own mailbox (and the two blocks the data may name in it) is all zero.
local function free_ewram(mem)
  if not K.FREE_EWRAM then return true end
  local holes = { { mailbox.ADDR, mailbox.ADDR + mailbox.SIZE } }
  if K.ORACLE then holes[#holes + 1] = { K.ORACLE, K.ORACLE + ORACLE_BYTES } end
  if K.RAMCHECK_SKIP then holes[#holes + 1] = { K.RAMCHECK_SKIP, K.RAMCHECK_SKIP_END } end
  table.sort(holes, function(a, b) return a[1] < b[1] end)
  local at = K.FREE_EWRAM
  for _, h in ipairs(holes) do
    if not zero(mem, at, h[1]) then return false end
    at = math.max(at, h[2])
  end
  return zero(mem, at, END)
end

-- The save block's unused area: all zero, or with a mark this mod writes (the layout marker, or the randomizer's record).
local function home_ours(mem)
  if not K.SB1_UNUSED then return true end
  local p = mem.read32(save.HOME_SB2 and A.gSaveBlock2Ptr or A.gSaveBlock1Ptr)
  if p < 0x02000000 or p >= END then return true end -- no game loaded
  local h = p + K.SB1_UNUSED
  if zero(mem, h, h + K.SB1_UNUSED_BYTES) then return true end
  if mem.read16(h + build.MARK_OFF) == build.MARK_MAGIC then return true end
  local rnd = K.SB1_UNUSED_BYTES > 0x16C and mem.read32(h + 0x168)
  return rnd == 0x31444E52 or rnd == 0x32444E52
end

--- What is wrong before the stub goes in (in the overworld): nil, "mailbox" or "save".
---@param mem table memory accessors
---@return string?
function M.before(mem)
  if mem.read32(mailbox.ADDR) ~= mailbox.MAGIC and not zero(mem, mailbox.ADDR, mailbox.ADDR + mailbox.SIZE) then return "mailbox" end
  if not free_ewram(mem) then return "mailbox" end
  if not home_ours(mem) then return "save" end
end

local Test = {}
Test.__index = Test

--- A test for one run of the game. table_count: the entries of the one-time table the install writes to the mailbox.
---@param mem table memory accessors
---@param table_count integer
function M.new(mem, table_count)
  return setmetatable({ mem = mem, count = table_count, frames = 0, checked = false, passed = false, failed = nil }, Test)
end

-- What the install wrote in the mailbox and nothing of ours ever changes.
function Test:_mailbox_ok()
  local function u32(k) return self.mem.read32(mailbox.ADDR + mailbox.OFF[k]) end
  return u32("MAGIC") == mailbox.MAGIC and u32("SAVED_CB1") == (A.CB1_Overworld | 1) and u32("TABLE_ADDR") == expected.tableBase
    and u32("TABLE_COUNT") == self.count and free_ewram(self.mem)
end

--- One frame. running: the stub is in and the game is in the overworld. Returns the reason once something is wrong: "callbacks"
--- or "mailbox".
---@param running boolean
---@return string?
function Test:frame(running)
  if not running then
    if not self.passed then self.frames = 0 end
    return nil
  end
  local beat = self.mem.read32(mailbox.ADDR + mailbox.OFF.HEARTBEAT)
  if self.frames == 0 then self.beat = beat end
  if self.frames % M.EVERY == 0 and not self:_mailbox_ok() then return "mailbox" end
  self.frames = self.frames + 1
  if not self.passed and self.frames >= M.FRAMES then
    if ((beat - self.beat) & 0xFFFFFFFF) < M.BEATS then return "callbacks" end
    if not self:_mailbox_ok() then return "mailbox" end
    self.passed = true
  end
end

return M
