-- SPDX-License-Identifier: GPL-3.0-or-later

-- The reunite between a player on 0.1.0-alpha.4 and one on this tree, two whole clients over the fake room relay. In the story there
-- is a Gym Leader's mark without its badge, which that version copies and compares like any other flag and this one leaves out
-- (lib/reunite.lua): after a reunite both must still hold one story, or "together" stays refused (lib/coop/ui.lua).
local OLD, REV = require("test.oldnew_src").load("alpha4")
if not OLD then
  local why = REV
  return { old_version_available = function() return "skip: the old version is not available: " .. why end }
end

local function version(req, name)
  local syms = req("data.symbols")
  return { name = name, F = req("test.fake"), Coop = req("lib.coop"), policy = req("lib.flagpolicy"), hex = req("lib.flagsync").hex,
    MARK = syms.const.TRAINER_FLAGS_START + syms.const.GYM_LEADER_1 }
end
local old, new = version(OLD, "old"), version(require, "new")
local SCENE = 80 -- a shared story var

local T = {}

local function world(hv, gv)
  local relay = hv.F.relay()
  local w = {}
  local function client(v, seat)
    local env = v.F.rom_env()
    v.F.game_boot(env, 0, 9, 9 + seat, 10, 1, seat - 1)
    new.F.started(env)
    env.socket = relay.socket
    return { v = v, env = env, coop = v.Coop.new(env) }
  end
  w.a, w.b = client(hv, 1), client(gv, 2)
  function w.frames(n)
    for _ = 1, n do
      relay.pump(w.a.coop.sock or { poll = function() end }, w.b.coop.sock or { poll = function() end })
      for _, c in ipairs({ w.a, w.b }) do c.coop:on_frame(); c.v.F.stub_frame(c.env) end
    end
  end
  w.a.coop.pair.rules = { free_mode = true }
  assert(w.a.coop:host("127.0.0.1"))
  w.frames(1)
  assert(w.b.coop:join(w.a.coop.room, "127.0.0.1"))
  w.frames(40)
  return w
end

-- Each its own story: the mark in one game and a scene only the other has done; then one of them adopts the other's
local function reunite(hv, gv, marked, adopts)
  local w = world(hv, gv)
  local other = { a = "b", b = "a" }
  local x, y, to, from = w[marked], w[other[marked]], w[adopts], w[other[adopts]]
  assert(hv.policy.individual and gv.policy.individual, "not each their own story")
  assert(not w.a.coop:stories_differ() and not w.b.coop:stories_differ(), "equal so far")
  x.v.F.set_flag(x.env, x.v.MARK); y.v.F.set_var(y.env, SCENE, 5)
  w.frames(30)
  assert(w.a.coop:stories_differ() and w.b.coop:stories_differ(), "both see the difference")
  assert(to.coop:_reunite_apply(from.v.hex(from.coop.save:flags_raw()), from.v.hex(from.coop.save:vars_raw())), "not adopted")
  w.frames(30)
  local mark = to.v.F.flag(to.env, to.v.MARK)
  assert(mark == (adopts ~= marked and (hv == old or gv == old) and 1 or 0), "the mark is " .. mark .. " in the game that adopts")
  local a, b = w.a.coop:stories_differ(), w.b.coop:stories_differ()
  assert(not a and not b, "one story, and it differs for " .. (a and "the host " or "") .. (b and "the guest" or ""))
  -- the connection drops: the partner's story is still known, and compared as before
  w.b.coop:disconnect()
  w.frames(3)
  assert(not w.a.coop.partner_present and not w.a.coop:stories_differ(), "it differs for the host with the partner away")
  assert(w.a.coop:set_rule("free_mode", false), "together is refused")
end

local function all(pairings)
  local failures, runs = {}, 0
  for _, p in ipairs(pairings) do
    for _, marked in ipairs({ "a", "b" }) do
      for _, adopts in ipairs({ "a", "b" }) do
        runs = runs + 1
        local ok, err = pcall(reunite, p[1], p[2], marked, adopts)
        old.policy.individual, new.policy.individual = false, false
        if not ok then
          failures[#failures + 1] = string.format("%s host, %s guest, the mark in %s, adopted by %s: %s", p[1].name, p[2].name, marked, adopts, err)
        end
      end
    end
  end
  assert(#failures == 0, #failures .. " of " .. runs .. ":\n" .. table.concat(failures, "\n"))
end

function T.a_reunite_with_the_old_version_leaves_one_story() all({ { old, new }, { new, old } }) end
function T.and_so_does_one_between_two_on_the_same_version() all({ { new, new }, { old, old } }) end

return T
