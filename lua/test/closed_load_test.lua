-- SPDX-License-Identifier: GPL-3.0-or-later

-- Every lua/lib module loads with each record's data routed (lib/romselect.lua, under the bench-only unlock where the record
-- is not playable yet), as the entry point loads them, for every record with a stub: the closed builds and the vanilla ports. The client
-- on a CFRU hack first crashed at require time (lib/tweaks.lua wrote into a gEvolutionTable its data had no address for); the other
-- tests run on Emerald's data and could not see it. Each record runs in its own interpreter (require caches the data modules, so one
-- process routes one record only).
local T = {}
local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
local root = here .. "/.."
local win = package.config:sub(1, 1) == "\\"

local function interpreter()
  local i = -1
  while arg and arg[i - 1] do i = i - 1 end
  return arg and arg[i] or "lua"
end
local function q(s) return '"' .. (win and s:gsub("/", "\\") or s) .. '"' end

-- the lib modules (io.popen runs cmd.exe on Windows, which has no `ls`: `dir /b` lists bare names)
local function modules()
  local list = {}
  local p = io.popen(win and ("dir /b " .. q(root .. "/lib/*.lua") .. " 2>nul") or ("ls " .. q(root .. "/lib") .. " 2>/dev/null"))
  for f in p:lines() do
    local m = f:match("^(.-)%.lua$")
    if m then list[#list + 1] = m end
  end
  p:close()
  assert(#list > 20, "lua/lib not listed")
  return list
end

local CHILD = [[
local root, id = ...
package.path = root .. "/?.lua;" .. package.path
COOP_BENCH_UNLOCK = id
local rs = require("lib.romselect")
local rec
for _, r in ipairs(require("data.roms")) do if r.id == id then rec = r end end
rs.route(rec)
if not rs.current or rs.current.id ~= id then print("not routed") return end
local n, bad = 0, {}
for i = 3, select("#", ...) do
  local m = select(i, ...)
  local ok, err = pcall(require, "lib." .. m)
  if ok then n = n + 1 else bad[#bad + 1] = m .. ": " .. tostring(err) end
end
print(#bad == 0 and ("ok " .. n) or table.concat(bad, " | "))
]]

local LATER = {}

function T.every_lib_module_loads_on_every_record_with_a_stub()
  local ids, seen = {}, {}
  for _, r in ipairs(dofile(root .. "/data/roms.lua")) do
    local s = r.dir and io.open(root .. "/data/" .. r.dir .. "/stub.lua", "r")
    if s then s:close(); ids[#ids + 1] = r.id; seen[r.id] = true end
  end
  assert(seen.bpre and seen.rr41, "the records with a stub: " .. table.concat(ids, " "))
  local mods = modules()
  local script = os.tmpname()
  local w = assert(io.open(script, "w"))
  w:write(CHILD)
  w:close()
  local args = {}
  for i, m in ipairs(mods) do args[i] = m end
  local fails = {}
  for _, id in ipairs(ids) do
    local cmd = table.concat({ q(interpreter()), q(script), q(root), id, table.concat(args, " ") }, " ") .. " 2>&1"
    local p = assert(io.popen(win and ('"' .. cmd .. '"') or cmd)) -- cmd.exe drops the outer quotes of a line that starts with one
    local out = p:read("a")
    p:close()
    if LATER[id] then out = out:gsub("[%w_]+: [^|\n]-attempt to perform arithmetic on a boolean value %(field '[%w_]+'%)[ |]*", "") end
    if out ~= "ok " .. #mods .. "\n" and not (LATER[id] and out:match("^%s*$")) then fails[#fails + 1] = id .. ": " .. out end
  end
  os.remove(script)
  assert(#fails == 0, table.concat(fails, "\n"))
end

-- In play the mod cannot count on reading a file: mGBA keeps the mod's folder on package.path only inside require, and once a second
-- script has run its require looks in that script's folder. So what a battle needs is read with the mod: the tuned difficulty table
-- (without it FireRed's and LeafGreen's levels played the untuned flags) and Extreme+'s hook.
local PLAY = [[
local root, id = ...
local path = package.path
package.path = root .. "/?.lua;" .. path
local rs = require("lib.romselect")
for _, r in ipairs(require("data.roms")) do if r.id == id then rs.route(r) end end
if not rs.current or rs.current.id ~= id then print("not routed") return end
require("lib.coop")
package.path = path
local out = {}
if not require("lib.tweaks").tuned() then out[#out + 1] = "the difficulty table is not found in play" end
local mem = setmetatable({}, { __index = function() return function() return 0 end end })
local why = "no team"
local p = require("lib.aiplus_play").new({ mem = mem, log = function(t) why = t end })
p:frame(true)
if p.failed and why:find("not found", 1, true) then out[#out + 1] = why:match("^[^\n]*") end
print(#out == 0 and "ok" or table.concat(out, " | "))
]]

function T.a_battle_needs_no_file_read_in_play()
  local script = os.tmpname()
  local w = assert(io.open(script, "w"))
  w:write(PLAY)
  w:close()
  local fails = {}
  for _, id in ipairs({ "bpee", "bpes", "bpre", "bpge", "bprs" }) do
    local cmd = table.concat({ q(interpreter()), q(script), q(root), id }, " ") .. " 2>&1"
    local p = assert(io.popen(win and ('"' .. cmd .. '"') or cmd))
    local out = p:read("a")
    p:close()
    if out ~= "ok\n" then fails[#fails + 1] = id .. ": " .. out end
  end
  os.remove(script)
  assert(#fails == 0, table.concat(fails, "\n"))
end

return T
