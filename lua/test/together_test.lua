-- SPDX-License-Identifier: GPL-3.0-or-later

local together = require("lib.together")
local T = {}
local me = { group = 0, map = 9, x = 10, y = 10 }

function T.near_rules()
  assert(together.near(me, { group = 0, map = 9, x = 16, y = 4 }))
  assert(not together.near(me, { group = 0, map = 9, x = 17, y = 10 }))
  assert(not together.near(me, { group = 0, map = 10, x = 10, y = 10 }))
  assert(not together.near(me, { group = 1, map = 9, x = 10, y = 10 }))
  assert(not together.near(me, nil))
  assert(together.near(me, { group = 0, map = 9, x = 12, y = 10 }, 2) and not together.near(me, { group = 0, map = 9, x = 13, y = 10 }, 2))
  assert(together.near(me, { group = 0, map = 9, x = 60, y = 1 }, 0), "0: same map, any distance")
  assert(not together.near(me, { group = 0, map = 8, x = 10, y = 10 }, 0))
end

function T.gate()
  assert(together.gate_closed(me, nil, false) == 0, "without a room the game is the original")
  assert(together.gate_closed(me, nil, true) == 1)
  assert(together.gate_closed(me, { group = 0, map = 9, x = 11, y = 10 }, true) == 0)
  assert(together.gate_closed(me, { group = 0, map = 9, x = 30, y = 10 }, true) == 1)
end

return T
