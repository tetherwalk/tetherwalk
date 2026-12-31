-- SPDX-License-Identifier: GPL-3.0-or-later

-- Runs the tests with standard Lua 5.4: lua lua/test/run.lua   (from any folder)
--   lua lua/test/run.lua trio coop    only those files
--   lua lua/test/run.lua 2/4          the second of four parts
-- With nothing said it starts the four parts itself, at the same time: one after another they no longer fit in the 15 minutes the
-- public repository's check has.
local here = arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local root = here .. "/.."
package.path = root .. "/?.lua;" .. package.path

local files = { "sound_guard", "json", "framing", "flagsync", "together", "partner", "skin", "mailbox", "data", "loader", "veneer", "romselect", "data_games", "bounds", "rr41", "closed_load", "cut_sweep", "strings", "coop", "entry", "mon", "packed_pc", "rr41_balls", "pair", "gifts", "trade", "story", "rivalline", "art", "cheats", "duel", "options", "settings", "screen", "scene_rules", "solo", "reunite", "reunite_marks", "continue", "reunite_old", "invite", "follow", "checkpoint", "pairproof", "build", "scriptpos", "tweaks", "crownart", "gamerules", "gym5", "challenge", "randomizer", "randomizer_tables", "chosen_starters", "hud", "obs", "icons_cfru", "npcs", "race", "guide", "notices", "logline", "gamebox", "aiplus", "aiplus_play", "tune", "achieve", "runrec", "pair_cfg", "trio", "sibtext", "trio_world", "trio_starter", "trio_pick", "trio_reserve", "trio_trade_cut", "leash", "own_view", "bubble", "moveslot", "bagmend", "follower", "watch", "twolang", "twolang_waits", "twolang_ident", "cfru_unstall", "reason", "fuzz", "wait_notice", "netretry", "deliveries", "away", "roamer", "selftest", "oldnew", "oldnew2", "story_side", "cut", "owed", "converge", "separate", "cage" }
if not arg[1] then
  local quoted = function(s) return '"' .. s .. '"' end
  local command = quoted(arg[-1]) .. " " .. quoted(arg[0]) .. " "
  local windows = package.config:sub(1, 1) == "\\" -- cmd.exe takes off the outer pair of quotes
  local running, good = {}, true
  for i = 1, 4 do
    local line = command .. i .. "/4 2>&1"
    running[i] = assert(io.popen(windows and quoted(line) or line))
  end
  for i, p in ipairs(running) do
    for line in p:lines() do print(line) end
    local ok = p:close()
    if not ok then good = false; print("FAIL part " .. i .. "/4") end
  end
  os.exit(good and 0 or 1)
end
local part, parts = (arg[1] or ""):match("^(%d+)/(%d+)$")
if part then
  part, parts = tonumber(part), tonumber(parts)
  assert(part >= 1 and part <= parts, "run.lua: the part must be from 1 to " .. parts)
elseif arg[1] then
  files = { table.unpack(arg) }
end
-- The parts share the tests out one by one, not the files: a few files hold most of the time. The slowest tests are placed first,
-- by what each one took (CPU seconds, 2026-12), each in the part with the least so far; every other test then goes to the part with
-- the least. All parts work this out alike, so each test runs in exactly one. A name that is gone or a time that is old only makes
-- the parts less even.
local SLOW = { -- heaviest first
  { "trio_trade_cut.a_room_of_two_between_two_rooms_of_three", 69 },
  { "oldnew2.trade_with_each_message_lost_once", 26 },
  { "pairproof.a_cut_at_any_step_of_the_way_back_leaves_the_two_in_one_game", 21 },
  { "oldnew.trade_with_each_message_lost_once", 19 },
  { "trio_trade_cut.nor_is_one_at_the_day_care", 13 },
  { "pairproof.three_players_go_back_only_when_the_three_say_yes", 12 },
  { "pairproof.a_new_game_that_does_not_get_there_is_not_written_over_the_pair_it_left", 11 },
  { "pairproof.a_question_nobody_answers_ends_by_itself", 11 },
  { "trio_trade_cut.a_seat_that_loads_the_same_checkpoint_later_sends_nobody_back", 10 },
  { "trio_trade_cut.batteries_at_two_joint_saves_do_not_go_back_for_ever", 10 },
  { "netretry.only_a_lost_connection_is_reconnecting", 8 },
  { "race.story_menus_in_every_order_and_network", 8 },
  { "trio_trade_cut.long_games_with_everything_at_once", 8 },
  { "trio_trade_cut.nor_is_one_in_a_packed_pc", 8 },
  { "race.gameclear_waits_for_both_in_every_order_and_network", 7 },
  { "trio_trade_cut.a_gift_in_the_pc_is_not_given_again_after_a_checkpoint", 7 },
  { "checkpoint.refusing_one_closes_the_older_checkpoints_of_that_build_too", 6 },
  { "cut_sweep.cut_sweep_sample", 6 },
  { "pairproof.both_say_yes_and_the_two_go_back_and_lose_nothing", 6 },
  { "race.battle_barrier_in_every_order_and_network", 6 },
  { "race.step_barrier_in_every_order_and_network", 6 },
  { "checkpoint.partners_on_another_build_are_told_and_share_no_checkpoint", 5 },
  { "cut.a_cut_during_a_first_trade", 5 },
  { "pairproof.a_relay_in_the_middle_cannot_say_yes_for_anybody", 5 },
  { "pairproof.with_no_calm_moment_they_stay_where_they_are", 5 },
  { "trio_trade_cut.long_games_that_use_the_pc", 5 },
  { "race.own_menus_in_every_order_and_network", 4 },
}
local load, placed = {}, {}
for i = 1, parts or 1 do load[i] = 0 end
local function place(seconds)
  local to = 1
  for i = 2, #load do if load[i] < load[to] then to = i end end
  load[to] = load[to] + seconds
  return to
end
for _, s in ipairs(SLOW) do placed[s[1]] = place(s[2]) end
local pass, fail, skip = 0, 0, 0 -- a test that returns "skip: why" could not run here
for _, name in ipairs(files) do
  local tests = dofile(here .. "/" .. name .. "_test.lua")
  local keys = {}
  for k in pairs(tests) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do
    local to = placed[name .. "." .. k] or place(0.1) -- 0.1 s: about what a test not named above takes
    if not part or to == part then
      local ok, err = xpcall(tests[k], debug.traceback) -- err: the message, or what the test returned
      if ok and type(err) == "string" and err:find("^skip:") then skip = skip + 1; print("SKIP " .. name .. "." .. k .. ": " .. err:sub(7))
      elseif ok then pass = pass + 1 else fail = fail + 1; print("FAIL " .. name .. "." .. k .. "\n" .. tostring(err)) end
    end
  end
end
print(string.format("lua tests: %d ok, %d failed", pass, fail) .. (skip > 0 and ", " .. skip .. " skipped" or ""))
os.exit(fail == 0 and 0 or 1)
