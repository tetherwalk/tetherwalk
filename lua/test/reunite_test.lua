-- SPDX-License-Identifier: GPL-3.0-or-later

local policy = require("lib.flagpolicy")
local flagsync = require("lib.flagsync")
local reunite = require("lib.reunite")
local T = {}

local function raw(st)
  local f, v = {}, {}
  for i = 1, 300 do f[i] = string.char(st.f[i] or 0) end
  for i = 0, 255 do local x = st.v[i] or 0; v[#v + 1] = string.char(x & 0xFF, x >> 8) end
  return table.concat(f), table.concat(v)
end
local function setflag(st, id, on)
  local b = id // 8 + 1
  st.f[b] = ((st.f[b] or 0) & ~(1 << id % 8)) | ((on and 1 or 0) << id % 8)
end
local function state(st) local f, v = raw(st); return { flags = f, vars = v } end

local HM01, CUT = 339, 0x89
local BADGE1 = policy.named.FLAG_BADGE01_GET

function T.individual_turns_story_sync_off()
  policy.individual = true
  local ok, err = pcall(function()
    assert(policy.flag(BADGE1) == 0 and policy.base(BADGE1) == 1)
    assert(not policy.var(73) and policy.base_var(73))
    local sync, st = flagsync.new(), { f = {}, v = {} }
    sync:scan(raw(st))
    setflag(st, BADGE1, true); st.v[73] = 4
    local fch, vch = sync:scan(raw(st))
    assert(#fch == 0 and #vch == 0, "nothing is sent in individual")
    assert(sync:apply({ { BADGE1, 1 } }, { { 73, 4 } }, { write_flag = error, write_var = error }) == 0)
  end)
  policy.individual = false
  assert(ok, err)
  assert(policy.flag(BADGE1) == 1 and policy.var(73))
end

function T.progress_counts_story_scenes()
  assert(#reunite.DONE > 100)
  local st = { f = {}, v = {} }
  assert(reunite.progress(state(st).flags) == 0)
  for _, id in ipairs(reunite.DONE) do setflag(st, id, true) end
  assert(reunite.progress(state(st).flags) == 100)
  setflag(st, reunite.DONE[1], false)
  assert(reunite.progress(state(st).flags) == 99)
end

function T.digest_ignores_toggles_and_sees_story()
  local a, b = { f = {}, v = {} }, { f = {}, v = {} }
  local toggle
  for id = 0, policy.FLAGS_COUNT - 1 do if policy.base(id) == 2 then toggle = id break end end
  setflag(b, toggle, true)
  local sa, sb = state(a), state(b)
  assert(reunite.digest(sa.flags, sa.vars) == reunite.digest(sb.flags, sb.vars), "toggles do not count")
  setflag(b, CUT, true)
  sb = state(b)
  assert(reunite.digest(sa.flags, sa.vars) ~= reunite.digest(sb.flags, sb.vars))
  b.v[73] = 1; setflag(b, CUT, false); sb = state(b)
  assert(reunite.digest(sa.flags, sa.vars) ~= reunite.digest(sb.flags, sb.vars), "shared vars count")
end

function T.copy_makes_an_exact_story_and_leaves_the_rest()
  local a, b = { f = {}, v = {} }, { f = {}, v = {} }
  setflag(a, CUT, true); setflag(a, BADGE1, true); a.v[73] = 3
  setflag(b, 0x500, true); b.v[73] = 7; b.v[0] = 9  -- b's own trainer and story; var 0 is not story
  setflag(b, 0x1F4, true)                            -- a ground item: each player's own
  local fch, vch = reunite.copy(state(b), state(a))
  local f = {}
  for _, c in ipairs(fch) do f[c[1]] = c[2] end
  assert(f[CUT] == 1 and f[BADGE1] == 1 and f[0x500] == 0 and f[0x1F4] == nil)
  assert(#vch == 1 and vch[1][1] == 73 and vch[1][2] == 3)
end

function T.the_meteorite_only_until_cozmo_has_it()
  local a, b = { f = {}, v = {} }, { f = {}, v = {} }
  setflag(a, 0x73, true)
  local function has() for _, id in ipairs(reunite.gifts(state(b).flags, state(a).flags)) do if id == 280 then return true end end return false end
  assert(has(), "still to be handed over")
  setflag(a, 0xE5, true)
  assert(not has(), "Cozmo already has it")
end

function T.gifts_are_what_the_story_assumes()
  local a, b = { f = {}, v = {} }, { f = {}, v = {} }
  setflag(a, CUT, true); setflag(a, 0x8F, true); setflag(a, 0xBC, true); setflag(a, 0xBD, true)
  local g = reunite.gifts(state(b).flags, state(a).flags)
  assert(#g == 2 and g[1] == HM01 and g[2] == 269, "HM01 and the Devon Goods; the Letter was already delivered")
  setflag(b, CUT, true)
  g = reunite.gifts(state(b).flags, state(a).flags)
  assert(#g == 1 and g[1] == 269, "the adopter's own story already got HM01")
  assert(#reunite.gifts(state(a).flags, state(b).flags) == 0)
end

-- FireRed's family names its gift flags (data/<id>/flags.lua `named`). The whole table by game, so a game generated without one shows.
local FR_IDS = { "bpre", "bpre1", "bprs", "bprf", "bprd", "bpri", "bpge", "bpge1", "bpgs", "bpgf", "bpgd", "bpgi", "rr41" }

local function on_game(id, fn)
  local named = policy.named
  policy.named = require("data." .. id .. ".flags").named
  local ok, err = xpcall(fn, debug.traceback, policy.named)
  policy.named = named
  assert(ok, id .. ": " .. tostring(err))
end

function T.firered_gives_every_key_item_the_story_marks_as_given()
  local want = { { 360, "FLAG_GOT_BICYCLE" }, { 350, "FLAG_GOT_POKE_FLUTE" }, { 261, "FLAG_GOT_ITEMFINDER" }, { 362, "FLAG_GOT_VS_SEEKER" },
    { 339, "FLAG_GOT_HM01" }, { 265, "FLAG_GOT_SS_TICKET" } }
  for _, id in ipairs(FR_IDS) do
    on_game(id, function(named)
      for _, w in ipairs(want) do
        local mine, theirs = { f = {}, v = {} }, { f = {}, v = {} }
        setflag(theirs, assert(named[w[2]], w[2] .. " is not in the data"), true)
        local g = reunite.gifts(state(mine).flags, state(theirs).flags)
        assert(#g == 1 and g[1] == w[1], w[2])
        assert(#reunite.gifts(state(theirs).flags, state(theirs).flags) == 0, w[2] .. ": both had it")
      end
    end)
  end
end

function T.firered_silph_scope_needs_the_hideout_won()
  -- a new game hides the scope from the start, so its hide flag alone is no proof that the player holds it
  for _, id in ipairs(FR_IDS) do
    on_game(id, function(named)
      local scope, won = assert(named.FLAG_HIDE_SILPH_SCOPE), assert(named.FLAG_HIDE_CELADON_ROCKETS)
      local mine, theirs = { f = {}, v = {} }, { f = {}, v = {} }
      setflag(mine, scope, true); setflag(theirs, scope, true)
      assert(#reunite.gifts(state(mine).flags, state(theirs).flags) == 0, "neither has reached the hideout")
      setflag(theirs, won, true)
      local g = reunite.gifts(state(mine).flags, state(theirs).flags)
      assert(#g == 1 and g[1] == 359, "theirs picked it up")
      setflag(theirs, scope, false)
      assert(#reunite.gifts(state(mine).flags, state(theirs).flags) == 0, "it still lies on the floor in theirs")
      setflag(theirs, scope, true); setflag(mine, won, true)
      assert(#reunite.gifts(state(mine).flags, state(theirs).flags) == 0, "both have it")
    end)
  end
end

return T
