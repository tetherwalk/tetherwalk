-- SPDX-License-Identifier: GPL-3.0-or-later

local framing = require("lib.framing")
local T = {}

function T.split_chunks()
  local f = framing.new()
  local line = framing.encode({ t = "pos", x = 1 })
  assert(#f:push(line:sub(1, 5)) == 0)
  local msgs = f:push(line:sub(6))
  assert(#msgs == 1 and msgs[1].t == "pos" and msgs[1].x == 1)
end

function T.many_in_one()
  local f = framing.new()
  local msgs = f:push(framing.encode({ t = "a" }) .. framing.encode({ t = "b" }) .. '{"t":"c"')
  assert(#msgs == 2 and msgs[2].t == "b")
  msgs = f:push('}\n')
  assert(#msgs == 1 and msgs[1].t == "c")
end

function T.bad_lines_counted()
  local f = framing.new()
  local msgs = f:push('nonsense\n{"x":1}\n[1]\n\n{"t":"ok"}\n')
  assert(#msgs == 1 and msgs[1].t == "ok" and f.bad == 3)
end

function T.oversize_resync()
  local f = framing.new(100)
  assert(#f:push(string.rep("a", 150)) == 0 and f.bad == 1)
  local msgs = f:push(string.rep("b", 10) .. '\n{"t":"ok"}\n')
  assert(#msgs == 1 and msgs[1].t == "ok")
end

return T
