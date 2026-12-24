-- SPDX-License-Identifier: GPL-3.0-or-later

-- Client CPU profiler (harness/client-cpu.mjs). Load it BEFORE lua/coop_main.lua: it wraps the frame and keysRead callbacks
-- the client registers. Never shipped. Times are os.clock (CPU seconds of the emulator process).
--   CPU.start(mode)  "total": client time per frame and whole frame time (two clock reads a callback, the honest numbers)
--                    "funcs": self time per client function (the clock reads inflate it: use for shares only)
--                    "alloc": Lua memory allocated per frame by function (collector stopped; keep it short)
--                    "reads": emu calls per frame and repeated reads of one address, by function (no times)
--   CPU.stop() / CPU.report(top)
CPU = { on = false }
local P = CPU
local clock = os.clock
local real_cb, real_emu = callbacks, emu
local acc, last_end = 0, nil

local function wrap_cb(name, fn)
  return function(...)
    if not P.on then return fn(...) end
    local t = clock()
    local kb = P.mode == "total" and collectgarbage("count")
    fn(...)
    local e = clock()
    acc = acc + (e - t)
    if kb then
      local d = collectgarbage("count") - kb
      if d > 0 then P.kb = P.kb + d end
    end
    if name == "frame" then
      P.client[#P.client + 1] = acc
      if last_end then P.whole[#P.whole + 1] = e - last_end end
      last_end, acc = e, 0
      P.frames = P.frames + 1
      P.seen = {}
    end
  end
end
local wrapped = {} -- only the client's own, registered first; a later one is the bench's and is not measured
callbacks = {
  add = function(_, name, fn)
    if (name == "frame" or name == "keysRead") and not wrapped[name] then
      wrapped[name] = true
      fn = wrap_cb(name, fn)
    end
    return real_cb:add(name, fn)
  end,
  remove = function(_, id) return real_cb:remove(id) end,
}

-- ---- per function --------------------------------------------------------------------------------------------------
local depth, child, names = 0, {}, {}
local kbchild = {}
local function done(name, d, t, ...)
  local dt, kb = clock() - t, 0
  if P.mode == "alloc" then
    local whole = collectgarbage("count") - names[d + 100]
    kb = whole - (kbchild[d] or 0)
    if d > 1 then kbchild[d - 1] = (kbchild[d - 1] or 0) + whole end
  end
  local s = P.fn[name]
  if not s then s = { self = 0, n = 0, reads = 0, dup = 0, kb = 0 }; P.fn[name] = s end
  s.kb = s.kb + kb
  s.self = s.self + dt - child[d]
  s.n = s.n + 1
  depth = d - 1
  if depth > 0 then child[depth] = child[depth] + dt end
  return ...
end
local function wrap(name, f)
  return function(...)
    if not P.on or P.mode == "total" then return f(...) end
    local d = depth + 1
    depth, child[d], names[d] = d, 0, name
    if P.mode == "alloc" then kbchild[d], names[d + 100] = 0, collectgarbage("count") end
    return done(name, d, clock(), f(...))
  end
end

local function instrument()
  local seen = {}
  local function mod(t, label)
    if type(t) ~= "table" or seen[t] then return end
    seen[t] = true
    local keys = {}
    for k, v in pairs(t) do
      if type(k) == "string" and type(v) == "function" and k:sub(1, 2) ~= "__" and k ~= "new" then keys[#keys + 1] = k end
    end
    for _, k in ipairs(keys) do t[k] = wrap(label .. "." .. k, t[k]) end
  end
  local mods = {}
  for n in pairs(package.loaded) do if type(n) == "string" and n:match("^lib%.") then mods[#mods + 1] = n end end
  table.sort(mods)
  for _, n in ipairs(mods) do
    local m = package.loaded[n]
    if type(m) == "table" then
      mod(m, n:sub(5))
      for k, v in pairs(m) do
        if type(v) == "table" and rawget(v, "__index") == v then mod(v, n:sub(5) .. ":" .. tostring(k)) end
      end
    end
  end
  -- class tables reached only through the client's objects
  local visited = {}
  local function walk(o, label, lvl)
    if type(o) ~= "table" or visited[o] or lvl > 3 then return end
    visited[o] = true
    local mt = getmetatable(o)
    if mt and type(mt.__index) == "table" then mod(mt.__index, label) end
    for k, v in pairs(o) do if type(v) == "table" then walk(v, label .. "." .. tostring(k), lvl + 1) end end
  end
  walk(coop.client, "client", 0)
end

-- ---- emu calls -----------------------------------------------------------------------------------------------------
local methods = {}
local proxy = setmetatable({}, { __index = function(_, k)
  if k == "memory" then return real_emu.memory end
  local f = methods[k]
  if not f then
    local read = k == "read8" or k == "read16" or k == "read32" or k == "readRange"
    f = function(_, a, b)
      P.calls[k] = (P.calls[k] or 0) + 1
      if read then
        local name = depth > 0 and names[depth] or "(callback)"
        local s = P.fn[name]
        if not s then s = { self = 0, n = 0, reads = 0, dup = 0, kb = 0 }; P.fn[name] = s end
        s.reads = s.reads + 1
        local key = k .. ":" .. a .. ":" .. (b or "")
        if P.seen[key] then s.dup = s.dup + 1; P.dups = P.dups + 1 else P.seen[key] = true end
        P.addr[key] = (P.addr[key] or 0) + 1
      end
      if b ~= nil then return real_emu[k](real_emu, a, b) end
      if a ~= nil then return real_emu[k](real_emu, a) end
      return real_emu[k](real_emu)
    end
    methods[k] = f
  end
  return f
end })

local instrumented = false
P.start = function(mode)
  P.mode, P.fn, P.client, P.whole, P.calls, P.addr, P.seen = mode, {}, {}, {}, {}, {}, {}
  P.frames, P.dups, P.kb = 0, 0, 0
  acc, last_end, depth = 0, nil, 0
  if mode ~= "total" and not instrumented then instrument(); instrumented = true end
  if mode == "reads" then emu = proxy end
  if mode == "alloc" then collectgarbage("collect"); collectgarbage("stop") end
  P.on = true
end
P.stop = function() P.on = false; emu = real_emu; collectgarbage("restart") end

local function stat(t)
  if #t == 0 then return 0, 0, 0 end
  local s, c = 0, {}
  for i, v in ipairs(t) do s = s + v; c[i] = v end
  table.sort(c)
  return s / #t * 1e6, c[math.max(1, math.floor(#c * 0.95))] * 1e6, c[#c] * 1e6
end
P.report = function(top)
  local out = {}
  if P.mode == "total" then
    local m, p95, max = stat(P.client)
    local w = stat(P.whole)
    out[#out + 1] = string.format("frames %d  client us/frame mean %.1f p95 %.1f max %.1f  whole frame mean %.1f  client share %.1f%%  alloc %.2f KB/frame",
      P.frames, m, p95, max, w, w > 0 and m / w * 100 or 0, P.kb / math.max(1, P.frames))
  else
    local arr, total = {}, 0
    for k, s in pairs(P.fn) do arr[#arr + 1] = { k, s }; total = total + s.self end
    local f = math.max(1, P.frames)
    if P.mode == "alloc" then
      table.sort(arr, function(a, b) return a[2].kb > b[2].kb end)
      for i = 1, math.min(top, #arr) do
        local s = arr[i][2]
        out[#out + 1] = string.format("%7.2f KB/frame  %6.2f calls/frame  %s", s.kb / f, s.n / f, arr[i][1])
      end
    elseif P.mode == "funcs" then
      table.sort(arr, function(a, b) return a[2].self > b[2].self end)
      for i = 1, math.min(top, #arr) do
        local s = arr[i][2]
        out[#out + 1] = string.format("%5.1f%%  %6.2f us/frame  %6.2f calls/frame  %s", s.self / total * 100, s.self / f * 1e6, s.n / f, arr[i][1])
      end
    else
      local calls = {}
      for k, v in pairs(P.calls) do calls[#calls + 1] = string.format("%s %.1f", k, v / f) end
      table.sort(calls)
      out[#out + 1] = "emu calls/frame: " .. table.concat(calls, ", ") .. string.format("; repeated reads/frame %.1f", P.dups / f)
      table.sort(arr, function(a, b) return a[2].reads > b[2].reads end)
      for i = 1, math.min(top, #arr) do
        local s = arr[i][2]
        if s.reads > 0 then out[#out + 1] = string.format("%7.1f reads/frame (%.1f repeated)  %s", s.reads / f, s.dup / f, arr[i][1]) end
      end
      local ad = {}
      for k, v in pairs(P.addr) do ad[#ad + 1] = { k, v } end
      table.sort(ad, function(a, b) return a[2] > b[2] end)
      for i = 1, math.min(top, #ad) do
        local k, a, b = ad[i][1]:match("^(%w+):(%d+):(%d*)$")
        out[#out + 1] = string.format("  addr %s 0x%08X %s  x%.2f/frame", k, tonumber(a), b, ad[i][2] / f)
      end
    end
  end
  return table.concat(out, "\n")
end
