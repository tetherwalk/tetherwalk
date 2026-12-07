-- SPDX-License-Identifier: GPL-3.0-or-later

-- Every notice the player sees is a string-table text: a `notify` call in lib/ passes say("key"), strings.get("key") or
-- T("key") (possibly inside string.format), never a literal, because a literal reaches the player in English only and is not
-- translated. Debug detail goes to Coop:dbg / env.log, which the portal keeps out of the player's sight.
-- A grep-style check on the sources: the argument of each notify call (parentheses matched, comments and strings skipped) may hold
-- a string literal only if it IS a key of the English table (or the start of a run-time key: "signal." .. n).
local T = {}
local en = require("data.text.en")

local function read(path)
  local f = assert(io.open("lua/" .. path, "rb") or io.open(path, "rb"), path)
  local s = f:read("a")
  f:close()
  return s
end

local function files()
  local list = {}
  -- io.popen runs cmd.exe on Windows, which has no `ls`; `dir /b` lists bare names
  local win = package.config:sub(1, 1) == "\\"
  local p = io.popen(win and 'dir /b "lua\\lib\\*.lua" 2>nul' or "ls lua/lib/*.lua 2>/dev/null")
  for line in p:lines() do list[#list + 1] = win and "lua/lib/" .. line or line end
  p:close()
  assert(#list > 20, "lib sources not found: run the tests from the repository root")
  return list
end

-- The text of the call's argument list starting right after the "(" at index i (nil if unbalanced)
local function args_at(src, i)
  local depth, j = 1, i
  while j <= #src do
    local c = src:sub(j, j)
    if c == '"' or c == "'" then
      local q = c
      j = j + 1
      while j <= #src and src:sub(j, j) ~= q do
        if src:sub(j, j) == "\\" then j = j + 1 end
        j = j + 1
      end
    elseif c == "-" and src:sub(j, j + 1) == "--" then
      while j <= #src and src:sub(j, j) ~= "\n" do j = j + 1 end
    elseif c == "(" then depth = depth + 1
    elseif c == ")" then
      depth = depth - 1
      if depth == 0 then return src:sub(i, j - 1) end
    end
    j = j + 1
  end
  return nil
end

local function key_like(lit)
  if en[lit] then return true end
  if lit:match("^%l+$") then return true end -- one lowercase word: a comparison (kind == "left"), not a sentence
  if lit:match("[._]$") then -- the start of a key built at run time
    for k in pairs(en) do if k:sub(1, #lit) == lit then return true end end
  end
  return false
end

-- Offending literals of a source: { { line, literal } }
local function literals_in_notify(src)
  local bad = {}
  for a, b in src:gmatch("()[:%.]notify%s*()%(") do
    local line_start = src:sub(1, a):match(".*()\n") or 0
    local before = src:sub(line_start + 1, a)
    if not before:match("^%s*function") and not before:match("^%s*%-%-") then
      local args = args_at(src, b + 1)
      assert(args, "unbalanced notify call")
      local line = select(2, src:sub(1, a):gsub("\n", "\n")) + 1
      local rest = args
      for lit in args:gmatch('"([^"\n]*)"') do
        if not key_like(lit) then bad[#bad + 1] = { line = line, lit = lit } end
      end
      local _ = rest
    end
  end
  return bad
end

function T.no_notify_in_lib_passes_a_literal()
  local all = {}
  for _, path in ipairs(files()) do
    local f = assert(io.open(path, "rb"))
    local src = f:read("a")
    f:close()
    for _, b in ipairs(literals_in_notify(src)) do all[#all + 1] = path .. ":" .. b.line .. ": " .. b.lit end
  end
  assert(#all == 0, "a notice must be a string-table key, not a literal:\n  " .. table.concat(all, "\n  "))
end

function T.the_check_catches_a_literal()
  local bad = literals_in_notify('local x = 1\nself:notify("Partner connected")\nself:notify(say("note.player", 1))\nenv.notify(string.format(strings.get("note.per_player"), 1, 2))\nself:notify(string.format("Room %s", r))\n')
  assert(#bad == 2 and bad[1].lit == "Partner connected" and bad[1].line == 2 and bad[2].lit == "Room %s", #bad)
  assert(#literals_in_notify('function Coop:notify(text)\n  self.env.notify(text)\nend\n') == 0, "definitions and variables pass")
end

-- UI3-lua: every code the client emits as an event (Coop:event("code", ...)) is one the portal knows (portal.gd EVENT_CODES), and
-- every `code` of a refused setting is one notices.gd words
function T.every_event_code_is_one_the_portal_handles()
  local src = require("test.coop_src").text(function(name)
    local f = assert(io.open("lua/lib/" .. name .. ".lua", "rb"))
    local text = f:read("a")
    f:close()
    return text
  end)
  local g = assert(io.open("portal/project/portal.gd", "rb"))
  local gd = g:read("a")
  g:close()
  local block = assert(gd:match("const EVENT_CODES := (%b{})"), "EVENT_CODES not found in portal.gd")
  local known = {}
  for code in block:gmatch('"([%w_]+)"%s*:') do known[code] = true end
  assert(known.no_room and known.load_failed, "the contract was not read")
  local n = 0
  for code in src:gmatch(':event%("([%w_]+)"') do
    n = n + 1
    assert(known[code], "the portal does not know the event code " .. code)
  end
  assert(n >= 10, "events found: " .. n)
  local refused_known = { host_only = true, rnd_fixed = true, reunite_first = true }
  for code in src:gmatch('why = [^\n]-, code = "([%w_]+)"') do assert(refused_known[code], "refused.code " .. code) end
end

return T
