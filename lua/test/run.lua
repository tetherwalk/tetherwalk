-- SPDX-License-Identifier: GPL-3.0-or-later

-- Runs the tests with standard Lua 5.4: lua lua/test/run.lua   (from any folder)
local here = arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local root = here .. "/.."
package.path = root .. "/?.lua;" .. package.path

local files = { "json", "framing", "flagsync", "together", "partner", "mailbox", "data", "loader", "veneer", "romselect", "data_games", "bounds", "rr41", "closed_load", "strings", "coop", "entry", "mon", "pair", "gifts", "trade", "story", "rivalline", "art", "cheats", "duel", "options", "settings", "screen", "solo", "reunite", "invite", "follow", "checkpoint", "build", "tweaks", "gamerules", "challenge", "randomizer", "randomizer_tables", "hud", "obs", "icons_cfru", "npcs", "race", "guide", "notices", "logline", "gamebox", "aiplus", "aiplus_play", "tune", "achieve", "runrec", "pair_cfg", "trio", "sibtext", "trio_world", "trio_starter", "trio_pick", "trio_reserve", "leash", "own_view", "bubble", "watch", "cfru_unstall" }
local pass, fail = 0, 0
for _, name in ipairs(files) do
  local tests = dofile(here .. "/" .. name .. "_test.lua")
  local keys = {}
  for k in pairs(tests) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do
    local ok, err = xpcall(tests[k], debug.traceback)
    if ok then pass = pass + 1 else fail = fail + 1; print("FAIL " .. name .. "." .. k .. "\n" .. tostring(err)) end
  end
end
print(string.format("lua tests: %d ok, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
