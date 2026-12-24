-- SPDX-License-Identifier: GPL-3.0-or-later

local roamer = require("lib.roamer")
local T = {}

local function yes() return 1 end
local function zero() return 0 end

function T.due_only_for_a_released_roamer_this_save_never_had()
  local e = roamer.GAMES[0x1270]
  assert(roamer.due(e, 0, yes, zero), "released, never created")
  assert(not roamer.due(e, 40, yes, zero), "it has one (roaming, caught or fainted)")
  assert(not roamer.due(e, 0, function() return 0 end, zero), "not released")
  assert(not roamer.due(e, 0, yes, function(i) return i == 0x8C and 3 or 0 end), "its own TV scene is still to come")
  assert(roamer.due(roamer.GAMES[0x0EE0], 0, yes, function() return 3 end), "FireRed has no house scene")
end

function T.cfru_keeps_its_own()
  assert(roamer.game({ SB1_FLAGS = 0x0EE0 }))
  assert(not roamer.game({ SB1_FLAGS = 0x0EE0, CFRU_EXT_FLAGS = 1 }))
end

function T.script_runs_the_games_own_special()
  local g = roamer.game(require("data.symbols").const)
  local s = roamer.script(g)
  assert(#s <= 8, "fits UI_SCRIPT, the field after it is the follower's walk")
  assert(s[1] == 0x25 and s[2] == (g.special & 0xFF) and s[3] == g.special >> 8 and s[4] == 0x02)
end

function T.special_is_the_index_of_this_games_list()
  if not package.searchpath("data.storyscan", package.path) then return "skip: lua/data/storyscan.lua is not in this tree (tool-only data)" end
  local g = roamer.game(require("data.symbols").const)
  assert(require("data.storyscan").specials[g.special + 1] == "InitRoamer", "the index of this game's list")
end

return T
