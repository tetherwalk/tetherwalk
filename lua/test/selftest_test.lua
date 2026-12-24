-- SPDX-License-Identifier: GPL-3.0-or-later

-- The self-test of a modified game (lib/selftest.lua) as the client runs it (lib/coop.lua): it passes on a quiet game and ends
-- co-op, without a write to the save, when something else uses what co-op uses.
local F = require("test.fake")
local Coop = require("lib.coop")
local loader = require("lib.loader")
local mailbox = require("lib.mailbox")
local romselect = require("lib.romselect")
local selftest = require("lib.selftest")
local strings = require("lib.strings")
local build = require("lib.build")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}

local SB1 = 0x02025000
local HOME = SB1 + K.SB1_UNUSED

-- One game in the overworld with a client that knows it is a modified one.
local function game(modified)
  romselect.modified, loader.blocked = modified ~= false, nil
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  env.writes = 0
  local w8 = env.mem.write8
  env.mem.write8 = function(a, v)
    if a >= SB1 and a < SB1 + 0x4000 then env.writes = env.writes + 1 end
    w8(a, v)
  end
  local c = Coop.new(env)
  local function frames(n, poke, stuck)
    for i = 1, n do
      if poke then poke(env, i) end
      c:on_frame()
      if not stuck then F.stub_frame(env) end
    end
  end
  return env, c, frames
end

local function told(env)
  for _, t in ipairs(env.notices) do if t == strings.get("note.selftest_fail") then return true end end
  return false
end

local function done() romselect.modified, loader.blocked = false, nil end

-- after a failure: said once, the game's own callback and code are back, and the client leaves the game alone
local function assert_failed(env, c, frames, why)
  assert(c.test.failed == why, tostring(c.test.failed))
  assert(c:selftest_state() == "failed")
  assert(told(env), "the sentence was said")
  assert(env.mem.read32(A.gMain) == (A.CB1_Overworld | 1), "the game's own callback1")
  for _, s in ipairs(require("data.expected").sites) do
    assert(env.mem.readRange(s[2], 4) == env.original[s[2]], "the game's own bytes at " .. s[1])
  end
  local writes = env.writes
  frames(120)
  assert(env.writes == writes and env.mem.read32(A.gMain) == (A.CB1_Overworld | 1))
  assert(not c:install() and env.mem.read32(A.gMain) == (A.CB1_Overworld | 1), "it does not go in again")
end

local function originals(env)
  env.original = {}
  for _, s in ipairs(require("data.expected").sites) do env.original[s[2]] = env.mem.readRange(s[2], 4) end
end

function T.a_quiet_modified_game_passes()
  local env, c, frames = game()
  c:install()
  frames(selftest.FRAMES + 120)
  assert(c.test.passed and not c.test.failed and not told(env))
  assert(c:selftest_state() == "passed")
  assert(loader.installed(env))
  done()
end

function T.a_clean_game_is_not_tested()
  local env, c, frames = game(false)
  c:install()
  env.mem.write8(HOME + 3, 7)
  frames(selftest.FRAMES + 60)
  assert(not c.test and loader.installed(env) and not told(env))
  assert(c:selftest_state() == nil, "an ordinary game says nothing about it")
  done()
end

function T.a_mailbox_written_by_somebody_else_stops_it_before_it_goes_in()
  local env, c, frames = game()
  originals(env)
  env.mem.write8(mailbox.ADDR + 0x10, 9)
  c:install()
  assert(env.writes == 0, "nothing written to the save")
  assert_failed(env, c, frames, "mailbox")
  done()
end

function T.a_writer_of_the_free_ewram_is_seen()
  local env, c, frames = game()
  originals(env)
  c:install()
  frames(10)
  env.mem.write8(mailbox.ADDR + mailbox.SIZE + 40, 1)
  frames(selftest.EVERY + 1)
  assert_failed(env, c, frames, "mailbox")
  done()
end

function T.a_mailbox_overwritten_while_running_stops_it()
  local env, c, frames = game()
  originals(env)
  c:install()
  frames(selftest.FRAMES + 10)
  assert(c.test.passed)
  frames(selftest.EVERY + 1, function() env.mem.write32(mailbox.ADDR + mailbox.OFF.TABLE_COUNT, 3) end)
  assert_failed(env, c, frames, "mailbox")
  done()
end

function T.a_save_area_that_is_not_empty_nor_ours_stops_it()
  local env, c, frames = game()
  originals(env)
  env.mem.write8(HOME + 40, 5)
  local writes = env.writes
  c:install()
  assert(env.writes == writes, "nothing written to the save")
  assert_failed(env, c, frames, "save")
  done()
end

function T.our_own_notes_in_the_save_are_fine()
  local env, c, frames = game()
  env.mem.write16(HOME + build.MARK_OFF, build.MARK_MAGIC)
  env.mem.write8(HOME + 40, 5)
  c:install()
  frames(selftest.FRAMES + 10)
  assert(c.test.passed and not told(env))
  done()
end

function T.a_callback_that_does_not_run_stops_it()
  local env, c, frames = game()
  originals(env)
  c:install()
  frames(selftest.FRAMES + 5, nil, true)
  assert_failed(env, c, frames, "callbacks")
  done()
end

function T.a_failed_test_refuses_a_meeting_too()
  local env, c, frames = game()
  env.mem.write8(mailbox.ADDR + 0x10, 9)
  c:install()
  assert(c.test.failed)
  local ok, err = c:meet("key", 1, "sk", "CODE", "127.0.0.1")
  assert(ok == false and err and not c.joining, "refused like host and join")
  done()
end

return T
