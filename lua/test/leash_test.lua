-- SPDX-License-Identifier: GPL-3.0-or-later

local leash = require("lib.leash")
local T = {}
local function P(x, y) return { x = x, y = y } end

function T.the_rule()
  local rules = require("lib.rules")
  assert(rules.defaults.leash_tiles == 0, "off by default")
  assert(rules.valid("leash_tiles", 0) and rules.valid("leash_tiles", 2) and rules.valid("leash_tiles", 12) and rules.valid("leash_tiles", 6.0))
  assert(not rules.valid("leash_tiles", 1) and not rules.valid("leash_tiles", 13) and not rules.valid("leash_tiles", -1) and not rules.valid("leash_tiles", "6"))
  assert(rules.is_shared("leash_tiles"))
  local r = rules.merge({ leash_tiles = 1 })
  assert(r.leash_tiles == 0, "an invalid value falls back to off")
  assert(rules.merge({ leash_tiles = 8.0 }).leash_tiles == 8)
end

function T.off_allows_everything()
  assert(leash.step_ok(P(0, 0), P(99, 0), { P(0, 0) }, 0))
  assert(leash.step_ok(P(0, 0), P(99, 0), { P(0, 0) }, nil))
  assert(leash.step_ok(P(0, 0), P(99, 0), nil, 6))
  assert(next(leash.blocked(P(0, 0), { P(0, 0) }, 0)) == nil)
end

function T.two_players_monotone()
  local n = 6
  local other = { P(0, 0) }
  assert(leash.step_ok(P(5, 0), P(6, 0), other, n), "to exactly N is allowed")
  local ok, who = leash.step_ok(P(6, 0), P(7, 0), other, n)
  assert(not ok and who == 1, "past N and further away is refused")
  assert(leash.step_ok(P(6, 0), P(6, 1), other, n), "sideways at N does not change the Chebyshev distance")
  assert(leash.step_ok(P(6, 0), P(5, 0), other, n), "back toward the partner")
  assert(leash.step_ok(P(9, 0), P(8, 0), other, n), "a stretched leash shrinks")
  assert(leash.step_ok(P(9, 0), P(9, 1), other, n), "a stretched leash allows a step that is no further")
  assert(not leash.step_ok(P(9, 0), P(10, 0), other, n))
  local b = leash.blocked(P(6, 0), other, n)
  assert(b.right and not b.left and not b.up and not b.down)
end

function T.stretched_pair_always_shrinks()
  local n = 4
  for dx = -9, 9 do
    for dy = -9, 9 do
      local a, o = P(dx, dy), { P(0, 0) }
      local d = leash.cheb(a, o[1])
      if d > n then
        local walk = 0
        while leash.cheb(a, o[1]) > n do
          local moved = false
          for _, dir in ipairs({ "left", "right", "up", "down" }) do
            local to = leash.landing(a, dir)
            if leash.step_ok(a, to, o, n) and leash.cheb(to, o[1]) < leash.cheb(a, o[1]) then a, moved = to, true; break end
          end
          if not moved then -- equal axes: one step along an axis keeps the Chebyshev distance, then the next shrinks it
            for _, dir in ipairs({ "left", "right", "up", "down" }) do
              local to = leash.landing(a, dir)
              if leash.step_ok(a, to, o, n) and leash.cheb(to, o[1]) <= leash.cheb(a, o[1]) then a, moved = to, true; break end
            end
          end
          assert(moved, "frozen at " .. dx .. "," .. dy)
          walk = walk + 1
          assert(walk < 40)
        end
      end
    end
  end
end

function T.three_players_every_pair_within_n()
  local n = 5
  local seed = 12345
  local function rnd(k) seed = (seed * 1103515245 + 12345) % 2147483648; return seed % k + 1 end
  local dirs = { "up", "down", "left", "right" }
  local pos = { P(0, 0), P(3, -2), P(-2, 3) }
  for _ = 1, 4000 do
    local i = rnd(3)
    local others = {}
    for j = 1, 3 do if j ~= i then others[#others + 1] = pos[j] end end
    local to = leash.landing(pos[i], dirs[rnd(4)])
    if leash.step_ok(pos[i], to, others, n) then pos[i] = to end
    for a = 1, 3 do for b = a + 1, 3 do assert(leash.cheb(pos[a], pos[b]) <= n, "pair " .. a .. "-" .. b .. " stretched") end end
  end
end

function T.three_players_refuse_for_any_partner()
  local n = 6
  local a = P(0, 0)
  assert(not leash.step_ok(a, P(1, 0), { P(-6, 0), P(2, 0) }, n), "moving away from the partner at N is refused")
  local ok, who = leash.step_ok(a, P(1, 0), { P(2, 0), P(-6, 0) }, n)
  assert(not ok and who == 2, "the refusing partner is named")
  assert(leash.step_ok(a, P(-1, 0), { P(-6, 0), P(2, 0) }, n), "toward the far one, away from the near one: fine while the near one stays within N")
  -- between two partners at N on both sides, the middle player cannot move along the line either way, but a sideways step is free
  -- (up and down keep every Chebyshev distance at N)
  local mid = { P(-6, 0), P(6, 0) }
  local b = leash.blocked(P(0, 0), mid, n)
  assert(b.left and b.right and not b.up and not b.down, "at N from both: a step along the line leaves one of them past N and further")
  local far = { P(-10, 0), P(10, 0) }
  local bf = leash.blocked(P(0, 0), far, n)
  assert(bf.left and bf.right and not bf.up and not bf.down, "stuck on the line, but the two outer players can still close in")
  assert(leash.step_ok(P(-10, 0), P(-9, 0), { P(0, 0), P(10, 0) }, n), "the outer player steps toward both")
end

function T.some_player_can_always_move_in_a_stretched_trio()
  local seed = 777
  local function rnd(k) seed = (seed * 1103515245 + 12345) % 2147483648; return seed % k end
  for _ = 1, 3000 do
    local pos = {}
    for i = 1, 3 do pos[i] = P(rnd(25) - 12, rnd(25) - 12) end
    local free = false
    for i = 1, 3 do
      local others = {}
      for j = 1, 3 do if j ~= i then others[#others + 1] = pos[j] end end
      local b = leash.blocked(pos[i], others, 4)
      if not (b.up and b.down and b.left and b.right) then free = true end
    end
    assert(free, "all three frozen")
  end
end

function T.one_stale_step_each_gives_n_plus_one()
  local n = 6
  -- A at 0 and B at N-1 on the real map, but each still sees the other one step closer than it is (a stale position)
  local a, b = P(0, 0), P(n - 1, 0)
  local a_sees, b_sees = P(n - 2, 0), P(1, 0)
  local a_to, b_to = P(-1, 0), P(n, 0)
  assert(leash.step_ok(a, a_to, { a_sees }, n) and leash.step_ok(b, b_to, { b_sees }, n), "both steps look fine to their walkers")
  a, b = a_to, b_to
  assert(leash.cheb(a, b) == n + 1, "the real gap is N+1")
  -- now both see the truth: neither can stretch it any further, and each can come back
  assert(not leash.step_ok(a, P(-2, 0), { b }, n) and not leash.step_ok(b, P(n + 1, 0), { a }, n))
  assert(leash.step_ok(a, P(0, 0), { b }, n) and leash.step_ok(b, P(n - 1, 0), { a }, n))
end

function T.landing_tile()
  assert(leash.landing(P(5, 5), "down").y == 6)
  local l = leash.landing(P(5, 5), "down", leash.HOP)
  assert(l.x == 5 and l.y == 7)
  l = leash.landing(P(5, 5), "left", 2)
  assert(l.x == 3 and l.y == 5)
  assert(leash.landing(P(0, 0), "sideways") == nil)
  local other = { P(0, 0) }
  -- at 5 from the partner: a plain step to 6 is fine, a hop lands on 7: refused
  assert(leash.dir_ok(P(5, 0), "right", other, 6, 1))
  assert(not leash.dir_ok(P(5, 0), "right", other, 6, leash.HOP))
  local b = leash.blocked(P(5, 0), other, 6, function(dir) return dir == "right" and leash.HOP or 1 end)
  assert(b.right and not b.left)
  assert(not leash.blocked(P(5, 0), other, 6).right)
end

function T.unknown_partner_counts_for_nothing()
  assert(leash.step_ok(P(0, 0), P(50, 0), { nil, nil }, 3))
  assert(leash.farthest(P(0, 0), {}) == 0 and leash.farthest(P(0, 0), { P(3, -7), P(2, 2) }) == 7)
end

local function trio_cases(seed, count, span, f)
  local function rnd(k) seed = (seed * 1103515245 + 12345) % 2147483648; return seed % k end
  for _ = 1, count do
    local pos = {}
    for i = 1, 3 do pos[i] = P(rnd(2 * span + 1) - span, rnd(2 * span + 1) - span) end
    f(pos)
  end
end

local function others_of(pos, i)
  local out = {}
  for j = 1, 3 do if j ~= i then out[#out + 1] = pos[j] end end
  return out
end

function T.unstretched_trio_every_player_can_close_on_everyone()
  for _, n in ipairs({ 2, 3, 6, 12 }) do
    local tried = 0
    trio_cases(4242 + n, 6000, n, function(pos)
      for a = 1, 3 do for b = a + 1, 3 do if leash.cheb(pos[a], pos[b]) > n then return end end end
      tried = tried + 1
      for i = 1, 3 do
        local others = others_of(pos, i)
        for _, o in ipairs(others) do
          local dx, dy = o.x - pos[i].x, o.y - pos[i].y
          if dx ~= 0 then
            local to = P(pos[i].x + (dx > 0 and 1 or -1), pos[i].y)
            assert(leash.step_ok(pos[i], to, others, n), string.format("n=%d: player at %d,%d cannot close on %d,%d along x", n, pos[i].x, pos[i].y, o.x, o.y))
          end
          if dy ~= 0 then
            local to = P(pos[i].x, pos[i].y + (dy > 0 and 1 or -1))
            assert(leash.step_ok(pos[i], to, others, n), string.format("n=%d: player at %d,%d cannot close on %d,%d along y", n, pos[i].x, pos[i].y, o.x, o.y))
          end
        end
      end
    end)
    assert(tried > 100, "enough unstretched trios drawn for n=" .. n .. ": " .. tried)
  end
end

function T.stretched_trio_the_farthest_pair_can_always_close()
  local n = 4
  trio_cases(9001, 5000, 14, function(pos)
    local fa, fb, far = 1, 2, -1
    for a = 1, 3 do for b = a + 1, 3 do
      local d = leash.cheb(pos[a], pos[b])
      if d > far then fa, fb, far = a, b, d end
    end end
    if far <= n then return end
    local ok = false
    for _, pair in ipairs({ { fa, fb }, { fb, fa } }) do
      local me, to = pos[pair[1]], pos[pair[2]]
      local dx, dy = to.x - me.x, to.y - me.y
      local steps = {}
      if math.abs(dx) == far then steps[#steps + 1] = P(me.x + (dx > 0 and 1 or -1), me.y) end
      if math.abs(dy) == far then steps[#steps + 1] = P(me.x, me.y + (dy > 0 and 1 or -1)) end
      for _, s in ipairs(steps) do
        -- with both axes at the distance, one step keeps it (no further) and the next one shrinks it
        if leash.step_ok(me, s, others_of(pos, pair[1]), n) and leash.cheb(s, to) <= far then ok = true end
      end
    end
    assert(ok, string.format("farthest pair frozen: %d,%d %d,%d %d,%d", pos[1].x, pos[1].y, pos[2].x, pos[2].y, pos[3].x, pos[3].y))
  end)
  -- the reported line: the middle one waits, both ends can close in
  local line = { P(-10, 0), P(0, 0), P(10, 0) }
  assert(leash.step_ok(line[1], P(-9, 0), others_of(line, 1), 6) and leash.step_ok(line[3], P(9, 0), others_of(line, 3), 6))
end

-- The screen box (|dx| <= 6, -3 <= dy <= 4 around player 1)
function T.box_rule()
  local rules = require("lib.rules")
  assert(rules.defaults.leash_shape == "radius", "radius by default")
  assert(rules.valid("leash_shape", "radius") and rules.valid("leash_shape", "box") and not rules.valid("leash_shape", "square"))
  assert(rules.is_shared("leash_shape"))
  assert(rules.merge({ leash_shape = "bogus" }).leash_shape == "radius")
  assert(rules.merge({ leash_shape = "box" }).leash_shape == "box")
end

function T.box_excess()
  assert(leash.box_excess(0, 0) == 0 and leash.box_excess(6, 4) == 0 and leash.box_excess(-6, -3) == 0)
  assert(leash.box_excess(7, 0) == 1 and leash.box_excess(0, 5) == 1 and leash.box_excess(0, -4) == 1)
  assert(leash.box_excess(8, 6) == 2 + 2, "both axes add up")
end

function T.box_partner_seat()
  -- a non-player-1 seat at the right edge: out is refused, in and along are allowed
  local p1 = { P(0, 0) }
  assert(not leash.step_ok(P(6, 0), P(7, 0), p1, 2, "seat"))
  assert(leash.step_ok(P(6, 0), P(5, 0), p1, 2, "seat"))
  assert(leash.step_ok(P(6, 0), P(6, 1), p1, 2, "seat"))
  assert(not leash.step_ok(P(6, 4), P(6, 5), p1, 2, "seat"), "bottom edge is dy = 4")
  assert(leash.step_ok(P(6, -3), P(6, -2), p1, 2, "seat"))
  assert(not leash.step_ok(P(6, -3), P(6, -4), p1, 2, "seat"), "top edge is dy = -3")
  -- far past N but inside the box: free
  assert(leash.step_ok(P(5, 0), P(6, 0), p1, 2, "seat"))
  -- outside the box: stepping closer is allowed, further is not
  assert(leash.step_ok(P(8, 0), P(7, 0), p1, 2, "seat") and not leash.step_ok(P(8, 0), P(9, 0), p1, 2, "seat"))
end

function T.box_player_one()
  -- player 1 moves the box: held when the partner is at the trailing edge
  local part = { P(-6, 0) }
  assert(not leash.step_ok(P(0, 0), P(1, 0), part, 2, "p1"))
  assert(leash.step_ok(P(0, 0), P(-1, 0), part, 2, "p1"))
  assert(leash.step_ok(P(0, 0), P(0, 1), part, 2, "p1"))
  -- a partner above: the box reaches only 3 up, so moving down is held at dy = -3 behind
  assert(not leash.step_ok(P(0, 0), P(0, 1), { P(0, -3) }, 2, "p1"))
  assert(leash.step_ok(P(0, 0), P(0, -1), { P(0, -3) }, 2, "p1"))
  assert(not leash.step_ok(P(0, 0), P(0, -1), { P(0, 4) }, 2, "p1"), "a partner 4 below: moving up is held")
  -- every partner is checked
  assert(not leash.step_ok(P(0, 0), P(1, 0), { P(0, 0), P(-6, 0) }, 2, "p1"))
end

function T.box_blocked_and_farthest()
  local m = leash.blocked(P(6, 0), { P(0, 0) }, 2, nil, "seat")
  assert(m ~= nil)
  assert(leash.farthest(P(0, 0), { P(6, 3) }, "seat") == 0 and leash.farthest(P(0, 0), { P(6, 4) }, "seat") == 1 and leash.farthest(P(0, 0), { P(8, 0) }, "p1") == 2)
  assert(leash.farthest(P(0, 0), { P(8, 0) }) == 8, "the radius path is unchanged")
end

-- The screen box is One view's rule: the portal tells Lua the view (coop.one_view). Anywhere else (split screen, two PCs, a phone seat)
-- the shape falls back to the radius, whatever the shared rule says.
function T.box_applies_only_in_one_view()
  local F = require("test.fake")
  local Coop = require("lib.coop")
  local function mk(shape)
    local c = Coop.new(F.rom_env())
    c._rules = function() return { leash_shape = shape or "box", leash_tiles = 6 } end
    return c
  end
  local function seat(view, host, trio, seatno, shape)
    local c = mk(shape)
    c.trio, c.is_host, c.seat = trio, host, seatno
    if view ~= nil then c:set_one_view(view) end
    return c:_leash_mode()
  end
  assert(seat(true, true) == "p1" and seat(true, false) == "seat", "One view: the box applies")
  assert(seat(true, false, true, 2) == "seat" and seat(true, true, true, 0) == "p1", "One view, trio")
  assert(seat(false, true) == nil and seat(false, false) == nil, "split screen: the radius")
  assert(seat(nil, true) == nil and seat(nil, false) == nil, "never told (two PCs, a phone seat): the radius")
  assert(seat(false, false, true, 1) == nil, "a trio outside One view: the radius")
  assert(seat(true, true, nil, nil, "radius") == nil, "the radius shape stays the radius in One view")
end

return T
