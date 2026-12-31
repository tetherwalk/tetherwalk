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
    assert(not policy.var(80) and policy.base_var(80))
    local sync, st = flagsync.new(), { f = {}, v = {} }
    sync:scan(raw(st))
    setflag(st, BADGE1, true); st.v[80] = 4
    local fch, vch = sync:scan(raw(st))
    assert(#fch == 0 and #vch == 0, "nothing is sent in individual")
    assert(sync:apply({ { BADGE1, 1 } }, { { 80, 4 } }, { write_flag = error, write_var = error }) == 0)
  end)
  policy.individual = false
  assert(ok, err)
  assert(policy.flag(BADGE1) == 1 and policy.var(80))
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

-- A Leader's mark without its badge (a battle cut before the script gave it) would close the Leader in the other game for good
function T.a_leaders_mark_without_its_badge_is_not_part_of_the_story_copied()
  local K = require("data.symbols").const
  local none = state({ f = {}, v = {} })
  for n = 1, 8 do
    local mark, badge = K.TRAINER_FLAGS_START + K["GYM_LEADER_" .. n], K.BADGE1_FLAG + n - 1
    local st = { f = {}, v = {} }
    setflag(st, mark, true); setflag(st, CUT, true)
    local loose = state(st)
    local got = {}
    local fch = reunite.copy(none, loose)
    for _, c in ipairs(fch) do got[c[1]] = c[2] end
    assert(got[mark] == nil and got[CUT] == 1 and #fch == 1, "Leader " .. n .. ": the rest of the story, not the mark")
    st = { f = {}, v = {} }; setflag(st, CUT, true)
    local after = state(st)
    assert(reunite.digest(after.flags, after.vars) == reunite.digest(loose.flags, loose.vars), "the two stories are the same one after it")
    setflag(st, mark, true); setflag(st, badge, true)
    got = {}
    for _, c in ipairs((reunite.copy(none, state(st)))) do got[c[1]] = c[2] end
    assert(got[mark] == 1 and got[badge] == 1, "Leader " .. n .. ": with the badge both go")
    got = {}
    for _, c in ipairs((reunite.copy(loose, none))) do got[c[1]] = c[2] end
    assert(got[mark] == 0, "a loose mark of the game that adopts is cleared")
  end
end

-- With an older version in the room the mark is a flag like any other, in the copy and in the digest, with the last result kept apart
function T.a_leaders_mark_without_its_badge_goes_with_an_older_version()
  local K = require("data.symbols").const
  local mark, st = K.TRAINER_FLAGS_START + K.GYM_LEADER_1, { f = {}, v = {} }
  local none = state(st)
  setflag(st, mark, true)
  local loose = state(st)
  local fch = reunite.copy(none, loose, true)
  assert(#fch == 1 and fch[1][1] == mark and fch[1][2] == 1, "the mark is copied")
  assert(#reunite.copy(none, loose) == 0, "and not between two that know the rule")
  local new, old = reunite.digest(loose.flags, loose.vars), reunite.digest(loose.flags, loose.vars, true)
  assert(new ~= old and reunite.digest(loose.flags, loose.vars) == new, "each rule its own digest")
  assert(reunite.digest(none.flags, none.vars) == new and reunite.digest(none.flags, none.vars, true) ~= old, "only an older one sees the mark")
end

-- The cable car's var, like the ticket of Slateport's museum (0x40AA), was shared story up to 0.1.0-alpha.5: two builds agree on one story only if the newer one counts it with them
function T.a_ride_counts_as_story_only_with_an_older_version()
  local here, riding = state({ f = {}, v = {} }), state({ f = {}, v = { [0xA3] = 1 } })
  assert(#policy.once_shared == 2 and policy.once_shared[1] == 0x40A3 and policy.once_shared[2] == 0x40AA)
  assert(not policy.base_var(0xAA), "each player pays their own way into the museum")
  assert(reunite.digest(here.flags, here.vars) == reunite.digest(riding.flags, riding.vars), "each player's own")
  assert(reunite.digest(here.flags, here.vars, true) ~= reunite.digest(riding.flags, riding.vars, true), "counted as they do")
  local _, own = reunite.copy(here, riding)
  local _, old = reunite.copy(here, riding, true)
  assert(#own == 0 and #old == 1 and old[1][1] == 0xA3 and old[1][2] == 1)
end

-- What 0.1.0-alpha.5 itself answers for one made-up story, per game. A value that becomes each player's own goes in the game's
-- `onceShared` list (tools/games/): left out of it, a room with an older version sees two different stories for ever
function T.with_an_older_version_every_game_answers_as_that_version_does()
  local dir = (arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test") .. "/../data/"
  local names = { "data.flags", "data.symbols", "data.onetime", "lib.flagpolicy", "lib.reunite" }
  for game, want in pairs({ [""] = 91324374, ["bpre/"] = 1320761159, ["bpre1/"] = 1320761159, ["bpge/"] = 1320761159, ["bprs/"] = 1320761159,
    ["rr41/"] = 2477743079 }) do
    local kept = {}
    for _, n in ipairs(names) do kept[n] = package.loaded[n]; package.loaded[n] = nil end
    for _, n in ipairs({ "flags", "symbols", "onetime" }) do package.loaded["data." .. n] = dofile(dir .. game .. n .. ".lua") end
    local ok, got = pcall(function()
      local R, P = require("lib.reunite"), require("lib.flagpolicy")
      local f, v = {}, {}
      for i = 0, (P.FLAGS_COUNT + 7) // 8 - 1 do f[#f + 1] = string.char((i * 37 + 11) % 256) end
      for i = 1, P.VARS_COUNT do v[#v + 1] = string.pack("<I2", i) end
      return R.digest(table.concat(f), table.concat(v), true)
    end)
    for _, n in ipairs(names) do package.loaded[n] = kept[n] end
    assert(ok and got == want, (game == "" and "Emerald" or game) .. ": " .. tostring(got))
  end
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
  b.v[80] = 1; setflag(b, CUT, false); sb = state(b)
  assert(reunite.digest(sa.flags, sa.vars) ~= reunite.digest(sb.flags, sb.vars), "shared vars count")
end

function T.copy_makes_an_exact_story_and_leaves_the_rest()
  local a, b = { f = {}, v = {} }, { f = {}, v = {} }
  setflag(a, CUT, true); setflag(a, BADGE1, true); a.v[80] = 3
  setflag(b, 0x500, true); b.v[80] = 7; b.v[0] = 9  -- b's own trainer and story; var 0 is not story
  setflag(b, 0x1F4, true)                            -- a ground item: each player's own
  local fch, vch = reunite.copy(state(b), state(a))
  local f = {}
  for _, c in ipairs(fch) do f[c[1]] = c[2] end
  assert(f[CUT] == 1 and f[BADGE1] == 1 and f[0x500] == 0 and f[0x1F4] == nil)
  assert(#vch == 1 and vch[1][1] == 80 and vch[1][2] == 3)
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

-- Each item goes with the flag that says it was given, so that the two reach a save together
function T.every_item_comes_with_its_own_flag()
  for _, g in ipairs(reunite.emerald_items()) do
    local mine, theirs = { f = {}, v = {} }, { f = {}, v = {} }
    setflag(theirs, g[2], true)
    local out, marks = reunite.gifts(state(mine).flags, state(theirs).flags)
    assert(#out == 1 and out[1] == g[1] and marks[1] == g[2], "item " .. g[1])
  end
end

function T.a_leaders_tm_only_with_the_rule_and_only_with_proof()
  local K = require("data.symbols").const
  local function gives(list)
    for _, g in ipairs(list) do
      local mine, theirs = { f = {}, v = {} }, { f = {}, v = {} }
      setflag(theirs, g[2], true)
      reunite.leader_tms = false
      assert(#reunite.gifts(state(mine).flags, state(theirs).flags) == 0, "off: each player's own")
      reunite.leader_tms = true
      local out = reunite.gifts(state(mine).flags, state(theirs).flags)
      assert(#out == 1 and out[1] == g[1], "the TM of the flag")
      assert(#reunite.gifts(state(theirs).flags, state(mine).flags) == 0, "whoever has it gets no second one")
      setflag(mine, g[2], true)
      assert(#reunite.gifts(state(mine).flags, state(theirs).flags) == 0, "marked in both games: nobody knows who missed it")
    end
  end
  local ok, err = xpcall(function()
    gives(reunite.LEADER_TMS)
    for _, id in ipairs(FR_IDS) do
      if id ~= "rr41" then
        on_game(id, function() gives(reunite.LEADER_TMS_FRLG) end)
        local tm = {}
        for _, i in ipairs(require("data." .. id .. ".symbols").gifts.leader_tm) do tm[i] = true end
        for _, g in ipairs(reunite.LEADER_TMS_FRLG) do assert(tm[g[1]], id .. ": a Leader's TM") end
      end
    end
    K.CFRU_EXT_FLAGS = true -- a hack with flags of its own: no list
    local mine, theirs = { f = {}, v = {} }, { f = {}, v = {} }
    for _, g in ipairs(reunite.LEADER_TMS) do setflag(theirs, g[2], true) end
    assert(#reunite.gifts(state(mine).flags, state(theirs).flags) == 0)
  end, debug.traceback)
  K.CFRU_EXT_FLAGS, reunite.leader_tms = nil, false
  assert(ok, err)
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
