-- SPDX-License-Identifier: GPL-3.0-or-later

-- Sampling profiler for the client (harness/prof_run.mjs): every 100 VM instructions it counts the running function and line
-- while PROF.on is true; PROF.dump(n) logs the top n. Load it after lua/coop_main.lua.
PROF = { fn = {}, ln = {}, n = 0, on = false }
local P = PROF
local getinfo = debug.getinfo
local function hook()
  if not P.on then return end
  local i = getinfo(2, "Sl")
  if not i then return end
  local k = i.short_src:match([[[^/\]*$]]) .. ":" .. (i.currentline or 0)
  P.ln[k] = (P.ln[k] or 0) + 1
  local f = getinfo(2, "Sn")
  local fk = f.short_src:match([[[^/\]*$]]) .. ":" .. (f.name or "?") .. ":" .. (f.linedefined or 0)
  P.fn[fk] = (P.fn[fk] or 0) + 1
  P.n = P.n + 1
end
debug.sethook(hook, "", 100)
P.dump = function(top)
  for _, t in ipairs({ { "FUNCTIONS", P.fn }, { "LINES", P.ln } }) do
    local arr = {}
    for k, v in pairs(t[2]) do arr[#arr + 1] = { k, v } end
    table.sort(arr, function(a, b) return a[2] > b[2] end)
    console:log("PROF " .. t[1] .. " (samples " .. P.n .. ")")
    for i = 1, math.min(top, #arr) do console:log(string.format("PROF %6d %s", arr[i][2], arr[i][1])) end
  end
end
