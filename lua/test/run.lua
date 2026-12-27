-- SPDX-License-Identifier: GPL-3.0-or-later

-- Runs the tests with standard Lua 5.4: lua lua/test/run.lua   (from any folder)
--   lua lua/test/run.lua trio coop    only those files
--   lua lua/test/run.lua 2/4          the second of four parts, to run the parts at the same time
local here = arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local root = here .. "/.."
package.path = root .. "/?.lua;" .. package.path

local files = { "json", "framing", "flagsync", "together", "partner", "skin", "mailbox", "data", "loader", "veneer", "romselect", "data_games", "bounds", "rr41", "closed_load", "cut_sweep", "strings", "coop", "entry", "mon", "packed_pc", "rr41_balls", "pair", "gifts", "trade", "story", "rivalline", "art", "cheats", "duel", "options", "settings", "screen", "scene_rules", "solo", "reunite", "invite", "follow", "checkpoint", "pairproof", "build", "tweaks", "crownart", "gamerules", "challenge", "randomizer", "randomizer_tables", "chosen_starters", "hud", "obs", "icons_cfru", "npcs", "race", "guide", "notices", "logline", "gamebox", "aiplus", "aiplus_play", "tune", "achieve", "runrec", "pair_cfg", "trio", "sibtext", "trio_world", "trio_starter", "trio_pick", "trio_reserve", "trio_trade_cut", "leash", "own_view", "bubble", "follower", "watch", "cfru_unstall", "reason", "fuzz", "wait_notice", "netretry", "deliveries", "away", "roamer", "selftest", "oldnew", "oldnew2", "cut" }
local part, parts = (arg[1] or ""):match("^(%d+)/(%d+)$")
if part then
  part, parts = tonumber(part), tonumber(parts)
  assert(part >= 1 and part <= parts, "run.lua: the part must be from 1 to " .. parts)
elseif arg[1] then
  files = { table.unpack(arg) }
end
local seen = 0 -- the parts share the tests out one by one, not the files: a few files hold most of the time
local pass, fail, skip = 0, 0, 0 -- a test that returns "skip: why" could not run here
for _, name in ipairs(files) do
  local tests = dofile(here .. "/" .. name .. "_test.lua")
  local keys = {}
  for k in pairs(tests) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do
    seen = seen + 1
    if not part or (seen - 1) % parts == part - 1 then
      local ok, err = xpcall(tests[k], debug.traceback) -- err: the message, or what the test returned
      if ok and type(err) == "string" and err:find("^skip:") then skip = skip + 1; print("SKIP " .. name .. "." .. k .. ": " .. err:sub(7))
      elseif ok then pass = pass + 1 else fail = fail + 1; print("FAIL " .. name .. "." .. k .. "\n" .. tostring(err)) end
    end
  end
end
print(string.format("lua tests: %d ok, %d failed", pass, fail) .. (skip > 0 and ", " .. skip .. " skipped" or ""))
os.exit(fail == 0 and 0 or 1)
