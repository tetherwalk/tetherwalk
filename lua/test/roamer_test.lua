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

local function cfru_case(records, set, met)
  local g = require("data.rr41.roamers")
  local function read16(a)
    local slot = (a - g.records - g.species_at) // g.size
    return records[slot + 1] or 0
  end
  local m = roamer.next(g, read16, function(id) return set.flag == id and 1 or 0 end,
    function(idx) return set.var == idx and 1 or 0 end, function(s) return met and met[s] or false end)
  return m and m[1], m
end

function T.cfru_creates_only_what_the_adopted_story_released()
  assert(cfru_case({}, {}) == nil, "nothing released")
  local species, m = cfru_case({}, { var = 0x1056 })
  assert(species == 748 and m[2] == 80 and m[3] == 1 and m[4] == 0, "the script's first")
  assert(cfru_case({ 748, 749 }, { var = 0x1056 }) == 747, "one per command, the roaming ones skipped")
  assert(cfru_case({}, { var = 0x1056 }, { [748] = true }) == 749, "caught or lost: never again")
  assert(cfru_case({}, { flag = 0x106D }) == 1312, "Enamorus has its own mark")
  assert(cfru_case({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }, { var = 0x1056 }) == nil, "no free record")
end

function T.cfru_met_reads_both_dex_arrays()
  local K = { SB2_DEX_SEEN = 0x100, SB2_DEX_OWNED = 0x200 }
  local bytes = { [0x1000 + 0x100 + 1] = 0x01, [0x1000 + 0x200 + 2] = 0x01 } -- national 9 seen, 17 caught
  local mem = {
    read8 = function(a) return bytes[a] or 0 end,
    read16 = function(a) return ({ [0] = 9, [2] = 17, [4] = 25 })[a - 0x5000] or 0 end,
  }
  assert(roamer.met(K, mem, 0x1000, 0x5000, 1) and roamer.met(K, mem, 0x1000, 0x5000, 2))
  assert(not roamer.met(K, mem, 0x1000, 0x5000, 3))
  assert(roamer.met(K, mem, nil, 0x5000, 3), "cannot be told: not created")
end

return T
