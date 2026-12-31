-- SPDX-License-Identifier: GPL-3.0-or-later

-- Script positions between two languages of one game (lib/scriptpos.lua) and the generated tables they come from
-- (lua/data/<id>/scriptranges.lua, tools/gen-script-ranges.mjs): the unknown is refused, what was walked goes there and back.
local scriptpos = require("lib.scriptpos")
local roms = require("data.roms")
local T = {}

local function recs(ref)
  local out = {}
  for _, r in ipairs(roms) do
    local ok, t = pcall(require, "data." .. tostring(r.dir) .. ".scriptranges")
    if ok and not r.hack and t.ref == ref then out[r.id] = t end
  end
  return out
end

local SMALL = { id = "x", ref = "y", { 0x08100000, 0x08100100, 0x10 }, { 0x08100013, 0x08100110, 0x20 } }

function T.a_position_outside_the_ranges_is_refused()
  local p = assert(scriptpos.open(SMALL))
  assert(p:to_ref(0x08100100) == 0x08100000 and p:from_ref(0x08100000) == 0x08100100)
  assert(p:to_ref(0x0810010F) == 0x0810000F and p:from_ref(0x08100032) == 0x0810012F)
  assert(p:from_ref(0x08100010) == nil, "three bytes the translation does not have")
  assert(p:from_ref(0x080FFFFF) == nil and p:from_ref(0x08100033) == nil)
  assert(p:to_ref(0x081000FF) == nil and p:to_ref(0x08100130) == nil)
  for _, bad in ipairs({ false, "0x08100000", 1.5, -1, 0 }) do assert(p:to_ref(bad) == nil and p:from_ref(bad) == nil) end
  assert(p:to_ref(nil) == nil and p:from_ref(nil) == nil)
  assert(scriptpos.open(nil) == nil and scriptpos.open({}) == nil and scriptpos.open({ id = "x", ref = "y" }) == nil)
end

-- a command one side has and the other does not: the position just before it must have an answer too
function T.a_position_before_a_known_difference_has_an_answer()
  -- five bytes only the own ROM has, at reference 0x10; one byte only the reference has, at 0x30
  local p = assert(scriptpos.open({ id = "x", ref = "y", { 0x08100000, 0x08100100, 0x10 }, { 0x08100010, 0x08100115, 0x10 },
    { 0x08100031, 0x08100140, 0x10 }, { 0x08100010, 0x08100110, 0x0 }, { 0x08100030, 0x08100140, 0x0 } }))
  assert(p:from_ref(0x08100010) == 0x08100110, "the command only this ROM has runs")
  assert(p:to_ref(0x08100110) == 0x08100010 and p:to_ref(0x08100115) == 0x08100010 and p:from_ref(0x08100011) == 0x08100116)
  assert(p:from_ref(0x08100030) == 0x08100140 and p:from_ref(0x08100031) == 0x08100140)
  assert(p:to_ref(0x08100140) == 0x08100031, "a position both sides hold wins towards the reference")
  assert(p:to_ref(0x08100111) == nil and p:from_ref(0x0810002F) == nil)
end

function T.the_table_must_be_the_running_rom_s_own()
  assert(scriptpos.current({ id = "bprs" }, function() return SMALL end) == nil, "another ROM's table")
  assert(scriptpos.current({ id = "x" }, function() return SMALL end))
  assert(scriptpos.current({ id = "x" }, function() error("no such module") end) == nil)
  assert(scriptpos.current(nil, function() return SMALL end) == nil)
end

function T.every_dump_of_firered_and_leafgreen_has_a_table_and_no_other_game_does()
  for ref, want in pairs({ bpre = { "bpre", "bpre1", "bprs", "bprf", "bprd", "bpri" }, bpge = { "bpge", "bpge1", "bpgs", "bpgf", "bpgd", "bpgi" } }) do
    local got = recs(ref)
    for _, id in ipairs(want) do
      assert(got[id] and got[id].id == id, id .. " has no table")
      assert(scriptpos.open(got[id]), id)
    end
  end
  assert(next(recs("bpee")) == nil)
end

function T.positions_only()
  for _, ref in ipairs({ "bpre", "bpge" }) do
    for id, t in pairs(recs(ref)) do
      local f = assert(io.open(require("lib.build").ROOT .. "data/" .. id .. "/scriptranges.lua", "rb"))
      local text = f:read("a")
      f:close()
      for line in text:gmatch("[^\n]+") do
        assert(line:match("^%-%-") or line == "return {" or line == "}" or line:match('^  id = "%w+", ref = "%w+",$')
          or line:match("^  { 0x%x+, 0x%x+, 0x%x+ },$"), id .. ": " .. line)
      end
      for i = 2, #t do
        assert(t[i][3] == 0 or (t[i - 1][3] > 0 and t[i][1] >= t[i - 1][1] + t[i - 1][3]), id .. ": the ranges overlap")
      end
    end
  end
end

-- tools/port-syms.mjs paired the one-time story scripts by another method (map order): the ranges must say the same
function T.the_story_scripts_the_port_tool_paired_land_where_it_says()
  local function onetime(id)
    local by = {}
    for _, e in ipairs(require("data." .. id .. ".onetime")) do by[e[2] .. ":" .. e[3]] = (by[e[2] .. ":" .. e[3]] or {}); table.insert(by[e[2] .. ":" .. e[3]], e[1]) end
    return by
  end
  for _, ref in ipairs({ "bpre", "bpge" }) do
    local en, all = require("data." .. ref .. ".onetime"), recs(ref)
    for id, t in pairs(all) do
      local p, there, n = scriptpos.open(t), {}, 0
      for _, e in ipairs(require("data." .. id .. ".onetime")) do there[e[1]] = true end
      for _, e in ipairs(en) do
        local own = p:from_ref(e[1])
        assert(own and there[own], string.format("%s: the story script 0x%08X is %s", id, e[1], own and string.format("0x%08X", own) or "unknown"))
        assert(p:to_ref(own) == e[1])
        n = n + 1
      end
      assert(n > 50, "story scripts seen: " .. n)
    end
  end
end

return T
