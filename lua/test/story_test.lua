-- SPDX-License-Identifier: GPL-3.0-or-later

local story = require("lib.story")
local T = {}

function T.rival_gets_the_third()
  for a = 0, 2 do
    for b = 0, 2 do
      local c = story.rival_of(a, b)
      assert(c >= 0 and c <= 2)
      if a ~= b then assert(c ~= a and c ~= b, a .. b) else assert(c == (a + 1) % 3, "same pick: the game's own rival") end
      assert(story.rival_of(b, a) == c, "both games compute the same")
      assert(story.rival_of_var(story.var_for(c)) == c)
    end
  end
  assert(story.var_for(0) == 2, "rival Treecko: the trainer named after Mudkip")
end

function T.shared_starter_line()
  for a = 0, 2 do
    for b = 0, 2 do
      if a ~= b then
        local t = story.third(a, b)
        assert(t ~= a and t ~= b and t >= 0 and t <= 2)
        assert(story.ball_of_line(story.line_of(t)) == t, "the line gives the rival that ball")
        assert(story.decide_line(a, b, nil) == story.line_of(t), "both balls known")
        assert(story.decide_line(a, b, t) == story.line_of(t), "the partner's line agrees")
      end
    end
    assert(story.decide_line(a, nil, nil) == story.line_of((a + 2) % 3), "alone: the third in the row")
    assert(story.decide_line(a, a, nil) == story.line_of((a + 2) % 3), "same ball: ignored")
    assert(story.decide_line(a, nil, a) == story.line_of((a + 2) % 3), "a line on my own ball cannot be")
    local l = (a + 1) % 3
    assert(story.ball_of_line(story.decide_line(a, nil, l)) == l, "the partner's line is adopted")
  end
  assert(story.ball_of_line(story.line_of(2)) == 2 and story.line_of(2) == 0)
end

function T.gate_holds_only_in_the_choosing_phase_before_the_hosts_pick()
  local roots = { [0x100] = 0, [0x200] = 1 }
  assert(story.gate_holds(2, 2, nil, 0x200, roots) == 0x200, "no news from the host: holds")
  assert(story.gate_holds(2, 2, {}, 0x201, roots) == 0x200, "the host has no starter yet: holds")
  assert(story.gate_holds(2, 2, { p = nil, l = 1 }, 0x100, roots) == 0x100)
  assert(story.gate_holds(2, 2, { p = 0 }, 0x100, roots) == nil, "the host gave its starter: released")
  assert(story.gate_holds(1, 2, nil, 0x100, roots) == nil, "before the choosing phase: vanilla's own message")
  assert(story.gate_holds(3, 2, nil, 0x100, roots) == nil, "after it: the root goes to LastPokeBall")
  assert(story.gate_holds(2, 2, nil, 0x102, roots) == nil, "past the lock")
  assert(story.gate_holds(2, 2, nil, 0x0FF, roots) == nil)
end

function T.settle()
  assert(story.settle({ p = 1 }, nil) == nil, "no news from the partner")
  assert(story.settle({ p = 1 }, {}) == nil, "the partner has no starter yet")
  assert(story.settle({ p = 1 }, { p = 2 }) == 0)
  assert(story.settle({ p = 2 }, { p = 1 }) == 0)
  assert(story.settle({ p = 1 }, { r = 2 }) == 2, "the partner already settled: theirs")
  assert(story.settle({ r = 0 }, { p = 1 }) == nil, "already settled")
  assert(story.settle({}, { r = 2 }) == nil, "no starter yet")
end

function T.claim_first_come()
  local c = {}
  assert(story.claim(c, "h", 1) and c.h == 1, "the host claims Torchic")
  assert(not story.claim(c, "g", 1) and c.g == nil, "the guest cannot have it too (same frame: the host's own came first)")
  assert(story.claim(c, "g", 2) and c.g == 2, "the guest takes Mudkip")
  assert(not story.claim(c, "h", 2) and c.h == 1, "the host cannot move to the guest's ball: its claim stays")
  assert(story.claim(c, "h", nil) and c.h == nil, "the host backs out with B")
  assert(story.claim(c, "g", 1) and c.g == 1, "a guest may move to a released ball")
  assert(story.claim(c, "g", 1), "asking again for one's own claim is granted")
end

function T.pick_box()
  local function pb(...) return table.concat({ story.pick_box(...) }, ",") end
  assert(pb(nil, false, nil, nil) == "0,0", "alone on the balls: nothing refused")
  assert(pb(nil, false, 1, nil) == "2,0", "the partner holds Torchic: A on it is refused (taken = bit 1)")
  assert(pb(2, true, 1, { sel = 2, yes = true }) == "2,0", "own granted claim on YES: goes through")
  assert(pb(2, false, 1, { sel = 2, yes = true }) == "2,1", "claim not granted yet: YES waits")
  assert(pb(nil, false, 1, { sel = 1, yes = true }) == "2,2", "YES on the partner's ball: refused")
  assert(pb(nil, false, 1, { sel = 1, yes = false }) == "2,0", "cursor on NO: B / NO back out natively")
  assert(pb(0, true, nil, { sel = 0, yes = true }) == "0,0")
  assert(pb(nil, false, { 0, 2 }, nil) == "5,0", "a trio: the two others hold balls 0 and 2 (mask 5)")
  assert(pb(nil, false, { 0, 2 }, { sel = 2, yes = true }) == "5,2", "YES on the second other's ball is refused")
  assert(pb(1, true, { 0, 2 }, { sel = 1, yes = true }) == "5,0", "the free ball goes through")
end

function T.step_release()
  local peer = {}
  assert(not story.step_release(5, 1, peer, nil, 600), "the partner is still in its own step")
  peer[5] = 1
  assert(story.step_release(5, 1, peer, nil, 600), "the partner is back from step 1")
  assert(not story.step_release(5, 2, peer, nil, 600), "not from step 2")
  assert(not story.step_release(6, 1, peer, nil, 600), "another scene")
  assert(not story.step_release(6, 1, peer, 599, 600) and story.step_release(6, 1, peer, 600, 600), "gone past the grace")
end

function T.steps_have_texts()
  local en = require("data.text.en")
  for _, st in ipairs(story.STEPS) do
    assert(((st.cb2 and #st.cb2 > 0) or type(st.special) == "string") and en[st.text], st.text) -- a screen, or a special it precedes
    assert(en[st.text]:find("%s", 1, true), "the partner's name goes in the text")
  end
  for _, k in ipairs({ "screen", "choose", "confirm" }) do assert(type(story.PICK[k]) == "string", k) end
end

function T.site_species_skips_rival_slots()
  local mem = { [10] = 152, [20] = 158, [30] = 155, [40] = 7, [50] = 4, [60] = 1, [70] = 0, [80] = 3000 }
  local function rd(a) return mem[a] or 0 end
  local six = story.site_species({ 10, 20, 30, 40, 50, 60 }, rd)
  assert(six[152] and six[158] and six[155] and not six[7] and not six[4] and not six[1], "six sites: the last three are the rival's")
  local nine = story.site_species({ 10, 40, 20, 30, 50, 60, 70, 80, 70 }, rd)
  assert(nine[152] and nine[155] and not nine[7] and not nine[4], "nine sites: the middle of each group is the rival's")
  assert(not nine[0] and not nine[3000], "values outside 1..2047 are no species")
end

return T
