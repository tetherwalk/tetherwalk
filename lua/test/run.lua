-- SPDX-License-Identifier: GPL-3.0-or-later

-- Runs the tests with standard Lua 5.4: lua lua/test/run.lua   (from any folder)
--   lua lua/test/run.lua trio coop    only those files
--   lua lua/test/run.lua 2/4          the second of four parts, to run the parts at the same time
local here = arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local root = here .. "/.."
package.path = root .. "/?.lua;" .. package.path

local files = { "json", "framing", "flagsync", "together", "partner", "mailbox", "data", "loader", "veneer", "romselect", "data_games", "bounds", "rr41", "closed_load", "cut_sweep", "strings", "coop", "entry", "mon", "pair", "gifts", "trade", "story", "rivalline", "art", "cheats", "duel", "options", "settings", "screen", "scene_rules", "solo", "reunite", "invite", "follow", "checkpoint", "build", "tweaks", "gamerules", "challenge", "randomizer", "randomizer_tables", "hud", "obs", "icons_cfru", "npcs", "race", "guide", "notices", "logline", "gamebox", "aiplus", "aiplus_play", "tune", "achieve", "runrec", "pair_cfg", "trio", "sibtext", "trio_world", "trio_starter", "trio_pick", "trio_reserve", "leash", "own_view", "bubble", "watch", "cfru_unstall", "netretry", "reason", "fuzz", "wait_notice", "deliveries", "away", "packed_pc" }
local part, parts = (arg[1] or ""):match("^(%d+)/(%d+)$")
if part then
  part, parts = tonumber(part), tonumber(parts)
  assert(part >= 1 and part <= parts, "run.lua: the part must be from 1 to " .. parts)
elseif arg[1] then
  files = { table.unpack(arg) }
end
local seen = 0 -- the parts share the tests out one by one, not the files: a few files hold most of the time
local pass, fail = 0, 0
for _, name in ipairs(files) do
  local tests = dofile(here .. "/" .. name .. "_test.lua")
  local keys = {}
  for k in pairs(tests) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do
    seen = seen + 1
    if not part or (seen - 1) % parts == part - 1 then
      local ok, err = xpcall(tests[k], debug.traceback)
      if ok then pass = pass + 1 else fail = fail + 1; print("FAIL " .. name .. "." .. k .. "\n" .. tostring(err)) end
    end
  end
end
print(string.format("lua tests: %d ok, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
