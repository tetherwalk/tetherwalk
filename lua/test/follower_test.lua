-- SPDX-License-Identifier: GPL-3.0-or-later

-- The partner's following Pokemon (Radical Red) as the other game draws it: behind the partner along the path walked, hidden
-- when their own game hides it; and a trio's surfing or biking partners, drawn as in a duo when their sprites allow it.
require("lib.coop")
local C = require("lib.coop.common")
local partner = require("lib.partner")
local F = require("test.fake")

local T = {}

local function walk(steps, rel)
  local r
  for _, s in ipairs(steps) do
    local new = { group = s[3] or 0, map = s[4] or 9, x = s[1], y = s[2], dir = s.dir or 1, fol = 50 }
    new.trail = partner.trail(r, new, rel)
    r = new
  end
  return r
end

local function target(r) return setmetatable({}, { __index = C.Coop }):_follower_target(r) end

function T.the_follower_stands_on_the_tile_the_partner_left()
  local t = target(walk({ { 5, 5 }, { 5, 6 }, { 6, 6, dir = 4 } }))
  assert(t.x == 5 and t.y == 6 and t.dir == 4 and t.fol == 50, "the tile just left, facing the partner")
end

function T.turning_on_the_spot_does_not_move_it()
  local t = target(walk({ { 5, 5 }, { 5, 6 }, { 5, 6, dir = 2 }, { 5, 6, dir = 3 } }))
  assert(t.x == 5 and t.y == 5, "where it was, whatever way the partner faces")
  assert(t.dir == 1, "it looks at the partner")
end

function T.no_step_seen_no_follower()
  assert(target(walk({ { 5, 5 } })) == nil, "first sight")
  assert(target(walk({ { 5, 5 }, { 5, 6 }, { 20, 20 } })) == nil, "a warp on the same map")
  assert(target(walk({ { 5, 5 }, { 5, 6 }, { 5, 7, 0, 10 } })) == nil, "another map that is not connected")
  assert(target(nil) == nil and target({ x = 1, y = 1 }) == nil)
end

function T.a_step_across_a_map_connection_keeps_it()
  local rel = function(a, b) if a.map == 10 and b.map == 9 then return 0, -1 end end
  local t = target(walk({ { 5, 18 }, { 5, 19 }, { 5, 0, 0, 10 } }, rel))
  assert(t.map == 10 and t.x == 5 and t.y == -1)
end

function T.the_offset_survives_the_move_to_this_maps_grid()
  local r = walk({ { 5, 5 }, { 6, 5 } })
  local seen = partner.on_grid({ group = 0, map = 8, x = 2, y = 2 }, r, function() return 3, 0 end, { w = 40, h = 40 })
  local t = target(seen)
  assert(t.x == 4 and t.y == 2)
end

-- a follower the game itself hides (in its ball after a warp, on a bike or surfing where the game hides it) is not told
function T.a_hidden_follower_is_not_told()
  local npcs = require("lib.npcs")
  local A = require("data.symbols").addr
  local mem = F.mem()
  local a = A.gObjectEvents + 3 * npcs.OBJ_SIZE
  mem.write8(a, 1); mem.write8(a + 5, 50)
  assert(npcs.object_gfx(mem, 3) == 50)
  mem.write8(a + 1, 0x20)
  assert(npcs.object_gfx(mem, 3) == nil, "invisible")
end

-- the trio: two ghosts of one graphics id cannot wear two sheets (the game reads the sheet by id)
function T.a_trio_draws_the_variant_when_the_sprites_allow_it()
  local c = setmetatable({ trio = true }, { __index = C.Coop })
  local function r(gender, var) return { gender = gender, var = var, x = 1, y = 1 } end
  local a, b = c:_trio_looks(r(0, "surf"), r(1, nil), "host", "host")
  assert(a.var == "surf" and b.var == nil, "two sheets: each as it is")
  a, b = c:_trio_looks(r(0, "surf"), r(0, "surf"), "host", "host")
  assert(a.var == "surf" and b.var == "surf", "the same sheet, the same state")
  local x, y = r(0, "surf"), r(0, nil)
  a, b = c:_trio_looks(x, y, "host", "host")
  assert(a.var == nil and b.var == nil, "one sheet, two states: both on foot")
  assert(x.var == "surf", "what the partner told is left as it was")
  a, b = c:_trio_looks(r(0, "bike"), nil, "host", "host")
  assert(a.var == "bike" and b == nil, "alone on this map")
end

return T
