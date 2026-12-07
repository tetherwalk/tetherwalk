-- SPDX-License-Identifier: GPL-3.0-or-later

-- The rule and its hysteresis (lib/own_view.lua).
local ov = require("lib.own_view")

local T = {}

function T.rule()

  -- the rule
  assert(ov.frame_reason({ free = true }) == nil, "free on player 1's map: covered")
  assert(ov.frame_reason({ free = false }) == "busy", "a menu or a script")
  assert(ov.frame_reason({ free = false, battle = true }) == "battle", "a battle of its own")
  assert(ov.frame_reason({ free = true, apart = true }) == "map", "another map")
  assert(ov.frame_reason({ free = true, panel = true }) == "panel", "a portal panel")
  assert(ov.frame_reason({ free = false, battle = true, panel = true, apart = true }) == "panel", "the panel wins")
  assert(ov.frame_reason({ free = false, apart = true }) == "busy", "busy wins over the map")
  assert(ov.frame_reason({ p1 = true, free = false, battle = true, panel = true }) == nil, "player 1 never needs another view")
  assert(ov.frame_reason({ alone = true, free = false }) == nil, "nobody to share a window with")

end

function T.valid()
  -- valid
  assert(ov.valid("map") == "map" and ov.valid("busy") == "busy" and ov.valid("x") == nil and ov.valid(3) == nil and ov.valid(nil) == nil)

end

function T.hysteresis()
  -- hysteresis: on after HOLD frames, a short lock never shows
  local t = ov.new()
  for _ = 1, ov.HOLD - 1 do
    local r, ch = t:step("busy")
    assert(r == nil and not ch, "not yet")
  end
  local r, ch = t:step("busy")
  assert(r == "busy" and ch, "on at frame HOLD")
  r, ch = t:step("busy")
  assert(r == "busy" and not ch, "stays, no change")

  -- off after HOLD free frames; a blip of free resets the count
  for _ = 1, ov.HOLD - 1 do t:step(nil) end
  r = t:step("busy")
  assert(r == "busy", "a gap shorter than HOLD does not turn it off")
  for _ = 1, ov.HOLD - 1 do assert(t:step(nil) == "busy") end
  r, ch = t:step(nil)
  assert(r == nil and ch, "off after HOLD free frames")

  -- a one-frame lock never turns it on
  t = ov.new()
  for i = 1, 100 do
    local rr = t:step(i % 20 == 0 and "busy" or nil)
    assert(rr == nil, "a one-frame lock blinked a view at " .. i)
  end

  -- a change of reason while on takes HOLD frames too
  t = ov.new()
  for _ = 1, ov.HOLD do t:step("busy") end
  for _ = 1, ov.HOLD - 1 do assert(t:step("battle") == "busy") end
  assert(t:step("battle") == "battle")

  t:reset()
  assert(t.cur == nil)

end

return T
