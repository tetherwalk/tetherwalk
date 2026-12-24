-- SPDX-License-Identifier: GPL-3.0-or-later

-- Lib/runrec.lua, the run record "RUN1" and the Extreme badge. Each test runs on the
-- four games' data (Emerald, FireRed, Radical Red 4.1, a second CFRU build) over a memory that takes writes (the module writes the record
-- into the save home). Every test names the branch it guards: take the branch out of lib/runrec.lua and it fails.
local F = require("test.fake")
local T = {}
local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
local DATA = here .. "/../data/"
local FAMILIES = {
  { fam = "em", dir = DATA }, { fam = "fr", dir = DATA .. "bpre/" }, { fam = "rr41", dir = DATA .. "rr41/" },
}

-- runs fn(rec) with every lib.* and data.* module loaded from that family's data, then puts the loaded game back
local function with_data(rec, fn)
  local keep = {}
  for k, v in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then keep[k] = v end end
  for k in pairs(keep) do package.loaded[k] = nil end
  local function searcher(name)
    local sub = name:match("^data%.(.+)$")
    local p = sub and rec.dir .. sub .. ".lua"
    local f = p and io.open(p, "r")
    if f then f:close(); return function() return dofile(p) end, p end
  end
  table.insert(package.searchers, 2, searcher)
  local ok, err = xpcall(fn, debug.traceback)
  table.remove(package.searchers, 2)
  for k in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then package.loaded[k] = nil end end
  for k, v in pairs(keep) do package.loaded[k] = v end
  if not ok then error(err, 0) end
end

local SB1, SB2 = 0x02025000, 0x02024000

-- A game in memory (no starter yet) with the module over it
local function world(rec)
  local syms, flags = require("data.symbols"), require("data.flags")
  local A, K = syms.addr, syms.const
  local save_lib = require("lib.save")
  local mem = F.mem()
  mem.write32(A.gSaveBlock1Ptr, SB1); mem.write32(A.gSaveBlock2Ptr, SB2)
  local save = save_lib.new(mem)
  local w = { mem = mem, save = save, A = A, K = K, syms = syms, named = flags.named, rr = require("lib.runrec"),
    achieve = require("lib.achieve"), fam = rec.fam }
  w.home = (save_lib.HOME_SB2 and SB2 or SB1) + K.SB1_UNUSED
  function w:starter(on) self.save:write_flag(K.FLAG_SYS_POKEMON_GET, on == false and 0 or 1) end
  function w:ledger() return self.achieve.ledger(self.mem) end
  function w:byte(off) return self.mem.read8(self.home + self.rr.OFF + off) end
  function w:cheat() self.save:write_var(K.VAR_COOP_CHEAT - require("lib.flagpolicy").VARS_START, 0x8000) end
  function w:bits() return self:byte(5) end
  -- a run born fresh with its first battle at the given rules
  function w:run(r, o)
    self.rr.ensure(self.save, o)
    self.rr.battle(self.save, r or { ai_level = "extreme" })
  end
  return w
end

local function each(fn)
  for _, rec in ipairs(FAMILIES) do
    with_data(rec, function() fn(world(rec), rec) end)
  end
end

-- Extreme+ is recorded (plus) only where the game can play it: the damage oracle exists on English Emerald and FireRed (X-RR5: and Radical Red 4.1)
local function has_plus(rec) return true end -- Radical Red 4.1 plays it too (its data says so)

-- Radical Red has no badge (its top real level is Original, the default); the badge tests run on the other three games
local function each_badged(fn)
  each(function(w, rec) if rec.fam ~= "rr41" then fn(w, rec) end end)
end

-- the level just under the game's top real one (the top is Hard, or Original on Radical Red)
local function below(rec) return rec.fam == "rr41" and "easy" or "original" end

local function eq(a, b, what) assert(a == b, (what or "") .. ": got " .. tostring(a) .. ", wanted " .. tostring(b)) end

-- creation: the magic, the version and the born-fresh bit exist only before the starter; an existing record is not written again
function T.creation_marks_a_game_born_fresh_only_before_the_starter()
  each(function(w, rec)
    local tag = rec.fam
    w:starter(false)
    assert(w.rr.ensure(w.save, { preset = 3, seat = 2 }), tag .. " created")
    local L = w:ledger()
    assert(L and L.born_fresh and L.ai == 0xFF and L.cat == 0xFF and L.loads == 0, tag .. " fresh record")
    eq(L.preset, 3, tag .. " preset"); eq(L.seat, 2, tag .. " seat")
    assert(not w.rr.ensure(w.save, { preset = 9 }), tag .. " not again")
    eq(w:ledger().preset, 3, tag .. " untouched")
    for i = w.rr.BYTES, w.rr.SIZE - 1 do eq(w:byte(i), 0, tag .. " reserved byte " .. i) end
    -- a game under way when the record appears is an old save: never fresh
    local w2 = world(rec)
    w2:starter(true)
    w2.rr.ensure(w2.save)
    assert(w2:ledger() and not w2:ledger().born_fresh, tag .. " old save")
  end)
end

-- the record sits at home + 0xC0 and is the one achieve.lua's reader parses (the format in save-home-map.md)
function T.the_record_is_where_the_map_says()
  each(function(w, rec)
    w:starter(false); w.rr.ensure(w.save)
    eq(w.mem.readRange(w.home + 0xC0, 4), "RUN1", rec.fam .. " magic at +0xC0")
    eq(w:byte(4), 1, rec.fam .. " version")
    eq(w.rr.OFF, 0xC0, "offset")
  end)
end

-- first battle: the AI the run started on is written once (Custom keeps its lowest category); later battles do not rewrite it
function T.the_first_battle_writes_the_start_and_only_once()
  each(function(w, rec)
    w:starter(false); w:run({ ai_level = "extreme", ai_plus = true })
    local L = w:ledger()
    local top = rec.fam == "rr41" and 2 or 4 -- Radical Red records its top level as Original, not as the badge's 4
    assert(L.first_battle and L.ai == top, rec.fam .. " extreme at the first battle")
    eq(L.plus, has_plus(rec) and 1 or 0, rec.fam .. " Extreme+ flag at the first battle")
    w.rr.battle(w.save, { ai_level = "easy" })
    eq(w:ledger().ai, top, rec.fam .. " first battle kept")
    local c = world({ fam = rec.fam, dir = rec.dir })
    c:starter(false); c:run({ ai_level = "custom", ai_cat_route = "extreme", ai_cat_gym = "extreme", ai_cat_leader = "extreme",
      ai_cat_rival = "extreme", ai_cat_evil = "extreme", ai_cat_elite = "original", ai_cat_post = "extreme" })
    local lc = c:ledger()
    eq(lc.ai, 5, rec.fam .. " custom"); eq(lc.cat, 2, rec.fam .. " lowest category")
  end)
end

-- the top real level is recorded as 4 whatever it is called: Hard on Emerald and FireRed; a level above it is the same; a level
-- below it is its own number. Radical Red has no badge, so there Hard, Extreme and Original are all recorded as Original (2), never 4
function T.the_top_real_level_is_recorded_as_extreme()
  each(function(w, rec)
    local cfru = rec.fam == "rr41"
    eq(w.achieve.top_value(), cfru and 2 or 3, rec.fam .. " top value")
    eq(w.achieve.badge_available(), not cfru, rec.fam .. " badge available")
    w:starter(false); w:run({ ai_level = "hard" })
    eq(w:ledger().ai, cfru and 2 or 4, rec.fam .. " hard recorded as the top")
    local o = world(rec)
    o:starter(false); o:run({ ai_level = "original" })
    eq(o:ledger().ai, 2, rec.fam .. " original recorded as")
    local e = world(rec)
    e:starter(false); e:run({ ai_level = "extreme" })
    eq(e:ledger().ai, cfru and 2 or 4, rec.fam .. " extreme recorded as")
    -- extreme -> hard is no change anywhere, and Extreme -> Original is a lowering except on Radical Red, where Original is the top
    local x = world(rec)
    x:starter(false); x:run({ ai_level = "extreme" })
    x.rr.battle(x.save, { ai_level = "hard" })
    eq(x:ledger().level_lowered, false, rec.fam .. " extreme to hard")
    x.rr.battle(x.save, { ai_level = "original" })
    eq(x:ledger().level_lowered, not cfru, rec.fam .. " extreme to original")
  end)
end

-- a record written before the badge rule stored Hard (3) as the top level on Emerald and FireRed: it earns the same
function T.an_older_record_at_the_top_counts()
  each_badged(function(w, rec)
    w:starter(false); w:run({ ai_level = "extreme" })
    w.mem.write8(w.home + w.rr.OFF + 6, 3) -- the AI byte as the old code left it
    w.save:write_flag(w.named.FLAG_SYS_GAME_CLEAR, 1); w.rr.credits(w.save)
    eq(w.rr.view(w.save).badge, "extreme", rec.fam .. " an older top record keeps the badge")
    w.mem.write8(w.home + w.rr.OFF + 6, 2) -- one under the top
    eq(w.rr.view(w.save), nil, rec.fam .. " one under the top: no badge")
  end)
end

-- Radical Red has no badge for a level (Original is the default). Its badge is earned by a run played with
-- Extreme+ the whole way (the record's Extreme+ key, as dif_extreme_plus_clear reads it); a record that already holds the old 4 keeps its badge
-- and its star; BADGE_ON_CAPPED stays false.
function T.radical_red_badge_needs_extreme_plus()
  for _, rec in ipairs(FAMILIES) do
    if rec.fam == "rr41" then
      with_data(rec, function()
        local function done(r)
          local x = world(rec)
          x:starter(false); x:run(r)
          x.save:write_flag(x.named.FLAG_SYS_GAME_CLEAR, 1); x.rr.credits(x.save)
          return x
        end
        eq(require("lib.achieve").BADGE_ON_CAPPED, false, "rr41 the level hook stays off")
        eq(require("lib.achieve").plus_badge(), true, "rr41 reads Extreme+ for its badge")
        -- (a) Original, Hard, Extreme without Extreme+, Original with the switch on: no badge, recorded as Original
        for _, r in ipairs({ { ai_level = "original" }, { ai_level = "hard" }, { ai_level = "extreme" },
          { ai_level = "extreme", ai_plus = false }, { ai_level = "original", ai_plus = true } }) do
          local x = done(r)
          eq(x.rr.view(x.save), nil, "rr41 " .. r.ai_level .. ": nothing to show")
          eq(x.rr.badge(x:ledger(), false), nil, "rr41 " .. r.ai_level .. ": no badge")
          eq(x:ledger().ai, 2, "rr41 " .. r.ai_level .. " is recorded as Original")
        end
        local cu = done({ ai_level = "custom", ai_plus = true, ai_cat_route = "extreme", ai_cat_gym = "hard", ai_cat_leader = "original",
          ai_cat_rival = "extreme", ai_cat_evil = "extreme", ai_cat_elite = "extreme", ai_cat_post = "extreme" })
        eq(cu.rr.view(cu.save), nil, "rr41 custom: no badge")
        -- (b) Extreme+ on for the whole run: the badge, and the record still says Original
        local p = done({ ai_level = "extreme", ai_plus = true })
        eq(p:ledger().ai, 2, "rr41 Extreme+ is recorded as Original (the level is clamped)")
        eq(p:ledger().plus, 1, "rr41 Extreme+ key")
        eq(p.rr.view(p.save).badge, "extreme", "rr41 Extreme+ the whole run: the badge")
        eq(p.rr.badge(p:ledger(), true), nil, "rr41 a cheat voids it")
        -- (c) Extreme+ off midway, or the level lowered: the same as dif_extreme_plus_clear (plus dropped = no badge)
        local d = done({ ai_level = "extreme", ai_plus = true })
        d.rr.battle(d.save, { ai_level = "extreme", ai_plus = false })
        eq(d:ledger().plus_dropped, true, "rr41 Extreme+ switched off: dropped")
        eq(d.rr.view(d.save), nil, "rr41 Extreme+ dropped midway: no badge")
        local l = done({ ai_level = "extreme", ai_plus = true })
        l.rr.battle(l.save, { ai_level = "hard", ai_plus = true })
        eq(l.rr.view(l.save), nil, "rr41 lowered to Hard (Extreme+ dropped): no badge")
        -- a run that began without Extreme+ and switched it on later never earns it
        local late = world(rec)
        late:starter(false); late:run({ ai_level = "extreme", ai_plus = false })
        late.rr.battle(late.save, { ai_level = "extreme", ai_plus = true })
        late.save:write_flag(late.named.FLAG_SYS_GAME_CLEAR, 1); late.rr.credits(late.save)
        eq(late.rr.view(late.save), nil, "rr41 Extreme+ switched on later: no badge")
        -- a record written by the earlier code (Hard was stored as 4 there) keeps showing, clean and starred
        local old = done({ ai_level = "original" })
        old.mem.write8(old.home + old.rr.OFF + 6, 4)
        eq(old.rr.view(old.save).badge, "extreme", "rr41 an earned badge keeps showing")
        old.rr.battle(old.save, { ai_level = "easy" })
        eq(old.rr.view(old.save).badge, "extreme*", "rr41 an earned badge keeps its star")
      end)
    end
  end
end

-- a lower AI at a later battle sets "lowered"; the same or a higher one does not; the old trainer_ai counts as the level it gives
function T.a_lower_ai_at_a_battle_start_sets_lowered()
  each(function(w, rec)
    w:starter(false); w:run({ ai_level = "extreme" })
    w.rr.battle(w.save, { ai_level = "extreme" })
    assert(not w:ledger().level_lowered, rec.fam .. " same level")
    w.rr.battle(w.save, { ai_level = below(rec) })
    assert(w:ledger().level_lowered, rec.fam .. " " .. below(rec) .. " after extreme")
    local r = world(rec)
    r:starter(false); r:run({ ai_level = "easy" })
    r.rr.battle(r.save, { ai_level = "extreme" })
    assert(not r:ledger().level_lowered, rec.fam .. " a raise is not a change")
    local s = world(rec)
    s:starter(false); s:run({ ai_level = "extreme" })
    s.rr.battle(s.save, { ai_level = "extreme", trainer_ai = "random" })
    assert(s:ledger().level_lowered and s:ledger().easier, rec.fam .. " legacy random")
    local c = world(rec)
    c:starter(false); c:run({ ai_level = "extreme" })
    c.rr.battle(c.save, { ai_level = "custom", ai_cat_gym = below(rec) })
    assert(c:ledger().level_lowered, rec.fam .. " custom with one category lower")
  end)
end

-- a pair rule below the level lowers it for the pair battles only
function T.a_pair_rule_lowers_the_pair_battles_only()
  each(function(w, rec)
    w:starter(false); w:run({ ai_level = "extreme" })
    w.rr.battle(w.save, { ai_level = "extreme", ai_pair = "easy" }, false)
    assert(not w:ledger().level_lowered, rec.fam .. " a solo battle ignores ai_pair")
    w.rr.battle(w.save, { ai_level = "extreme", ai_pair = "easy" }, true)
    assert(w:ledger().level_lowered, rec.fam .. " a pair battle follows ai_pair")
  end)
end

-- an easier option in force at a battle start sets "easier"; the defaults do not; a harder one never does
function T.an_easier_option_sets_easier()
  each(function(w, rec)
    local defaults = require("lib.rules").defaults
    w:starter(false); w:run(setmetatable({ ai_level = "extreme" }, { __index = defaults }))
    assert(not w:ledger().easier, rec.fam .. " defaults are not easier")
    w.rr.battle(w.save, setmetatable({ ai_level = "extreme", exp_mult = 50, level_cap = "boss", permadeath = true }, { __index = defaults }))
    assert(not w:ledger().easier, rec.fam .. " harder options")
    for k, v in pairs({ friendly_fire = false, catch_mult = 150, catch_min = "90", exp_mult = 200, evs = "double", money_loss = 25, shop_price = 50,
      held_restore = true, wipe = "retry", conv_heal = true, conv_pc = true, conv_repel = true, conv_candies = true }) do
      local x = world(rec)
      x:starter(false); x:run(setmetatable({ ai_level = "extreme" }, { __index = defaults }))
      x.rr.battle(x.save, setmetatable({ ai_level = "extreme", [k] = v }, { __index = defaults }))
      assert(x:ledger().easier, rec.fam .. " " .. k)
    end
  end)
end

function T.the_pairs_rules_are_not_easier_without_a_room()
  each(function(w, rec)
    local defaults = require("lib.rules").defaults
    local function rules_of(k, v) return setmetatable({ ai_level = "extreme", [k] = v }, { __index = defaults }) end
    local pair_keys = { exp_p1 = 150, exp_p2 = 150, exp_pair = 200, money_loss = 0, wipe = "retry" }
    for k, v in pairs(pair_keys) do
      assert(w.rr.PAIR_ONLY[k], rec.fam .. " " .. k .. " is listed as pair-only")
      local r = rules_of(k, v)
      assert(not w.rr.easier(r, false), rec.fam .. " no room: " .. k .. " does not count")
      assert(w.rr.easier(r, true) == true, rec.fam .. " a room: " .. k .. " counts")
      assert(w.rr.easier(r) == true, rec.fam .. " room unknown: " .. k .. " counts (as before)")
    end
    -- every other easier option counts alone
    for k, v in pairs({ friendly_fire = false, catch_mult = 150, catch_min = "90", exp_mult = 200, evs = "double", shop_price = 50, held_restore = true,
      conv_heal = true }) do
      assert(w.rr.easier(rules_of(k, v), false) == true, rec.fam .. " no room: " .. k .. " still counts")
    end
    -- through the battle start: solo ignores them, a room (or a pair battle) marks the run, and the mark is sticky
    local solo = world(rec); solo:starter(false); solo:run({ ai_level = "extreme" })
    solo.rr.battle(solo.save, rules_of("exp_p1", 150), false, false)
    assert(not solo:ledger().easier, rec.fam .. " a solo battle with exp_p1 150 is not easier")
    solo.rr.battle(solo.save, rules_of("wipe", "retry"), false, false)
    assert(not solo:ledger().easier, rec.fam .. " nor with wipe retry")
    solo.rr.battle(solo.save, rules_of("exp_p1", 150), false, true)
    assert(solo:ledger().easier, rec.fam .. " in a room it is")
    solo.rr.battle(solo.save, { ai_level = "extreme" }, false, false)
    assert(solo:ledger().easier, rec.fam .. " and it stays")
    local duo = world(rec); duo:starter(false); duo:run({ ai_level = "extreme" })
    duo.rr.battle(duo.save, rules_of("exp_pair", 200), true, false)
    assert(duo:ledger().easier, rec.fam .. " a pair battle implies a partner")
  end)
end

-- a battle in which Extreme+ failed: both games say so once, and the run keeps the key (the fault is not the players')
function T.a_battle_that_lost_extreme_plus_keeps_the_key_and_says_so()
  require("lib.coop")
  local C = require("lib.coop.common")
  local strings = require("lib.strings")
  with_data({ fam = "rr41", dir = DATA .. "rr41/" }, function()
    local w = world({ id = "BPRE_rr41", fam = "rr41" })
    w:run({ ai_level = "extreme", ai_plus = true })
    local c = setmetatable({ save = w.save, said = {} }, { __index = C.Coop })
    function c:notify(t) self.said[#self.said + 1] = t end
    c:_aiplus_heard()
    assert(#c.said == 1 and c.said[1] == strings.get("note.aiplus_counts"), "said once")
    assert(w:ledger().plus == 1 and not w:ledger().plus_dropped, "the key stays")
  end)
end

-- the hack's own mode differs from the first battle's: mode_changed; Extreme+ turned off: plus_dropped
function T.a_changed_hack_mode_and_a_dropped_plus_are_recorded()
  each(function(w, rec)
    local om = w.syms.own_mode
    w:starter(false)
    if om and om.flags and om.flags[1] then w.save:write_flag(om.flags[1], 1) end
    w:run({ ai_level = "extreme", ai_plus = true })
    if om and om.flags and om.flags[1] then
      eq(w:ledger().modebits, 1, rec.fam .. " mode at the first battle")
      assert(not w:ledger().mode_changed, rec.fam .. " not yet")
      w.save:write_flag(om.flags[1], 0)
      w.rr.battle(w.save, { ai_level = "extreme", ai_plus = true })
      assert(w:ledger().mode_changed, rec.fam .. " mode changed")
    else
      eq(w:ledger().modebits, 0, rec.fam .. " no mode on this game")
    end
    assert(not w:ledger().plus_dropped, rec.fam .. " plus kept")
    w.rr.battle(w.save, { ai_level = "extreme", ai_plus = false })
    -- a game that never ran Extreme+ has nothing to drop
    eq(w:ledger().plus_dropped and true or false, has_plus(rec), rec.fam .. " plus dropped")
  end)
end

-- the Extreme+ flag follows rules.extreme_plus: only Extreme itself on a game that has the oracle; a run that starts on a lower level
-- records none, and one that lowers the level after starting on Extreme+ drops it
function T.the_plus_flag_follows_the_rule_and_the_game()
  each(function(w, rec)
    local want = has_plus(rec) and 1 or 0
    for _, case in ipairs({
      { { ai_level = "extreme", ai_plus = true }, want },
      { { ai_level = "extreme", ai_plus = false }, 0 },
      { { ai_level = "hard", ai_plus = true }, 0 },
      { { ai_level = "custom", ai_plus = true, ai_cat_gym = "extreme" }, 0 },
      { { ai_level = "extreme", ai_plus = true, ai_pair = "hard" }, 0 },
      { { ai_level = "extreme", ai_plus = true, ai_pair = "extreme" }, want },
    }) do
      local x = world(rec)
      x:starter(false); x:run(case[1])
      eq(x:ledger().plus, case[2], rec.fam .. " " .. (case[1].ai_level) .. " plus " .. tostring(case[1].ai_plus) .. " pair " .. tostring(case[1].ai_pair))
    end
    -- started on Extreme+, then the level drops to Hard: dropped, where it was ever on
    w:starter(false); w:run({ ai_level = "extreme", ai_plus = true })
    w.rr.battle(w.save, { ai_level = "hard", ai_plus = true })
    eq(w:ledger().plus_dropped and true or false, has_plus(rec), rec.fam .. " level lowered")
  end)
end

-- the credits bit is set by the game clear flag, not before
function T.the_game_clear_sets_the_credits_bit()
  each(function(w, rec)
    w:starter(false); w:run()
    assert(not w.rr.credits(w.save) and not w:ledger().credits, rec.fam .. " not cleared")
    w.save:write_flag(w.named.FLAG_SYS_GAME_CLEAR, 1)
    assert(w.rr.credits(w.save) and w:ledger().credits, rec.fam .. " cleared")
    assert(not w.rr.credits(w.save), rec.fam .. " once")
  end)
end

-- the manual-load counter: +1 for a pick, 0 for an auto load, never below what the game as it was had, saturating at 255; the voiding
-- bits of the game as it was survive the load of an older copy
function T.a_manual_load_is_counted_into_the_loaded_save()
  each(function(w, rec)
    w:starter(false); w:run()
    local before = w.rr.before_load(w.save)
    eq(before.loads, 0, rec.fam .. " before")
    -- the loaded copy: a record of the same run, older (no first battle, no loads)
    local old = world(rec)
    old:starter(false); old.rr.ensure(old.save)
    eq(old.rr.after_load(old.save, before, false), 0, rec.fam .. " auto load adds nothing")
    eq(old:ledger().loads, 0, rec.fam .. " auto load")
    eq(old.rr.after_load(old.save, before, true), 1, rec.fam .. " manual load")
    eq(old:ledger().loads, 1, rec.fam .. " manual counted")
    local b2 = old.rr.before_load(old.save)
    eq(b2.loads, 1, rec.fam .. " before the next")
    local older = world(rec)
    older:starter(false); older.rr.ensure(older.save)
    eq(older.rr.after_load(older.save, b2, true), 2, rec.fam .. " an older copy does not erase the count")
    local sat = world(rec)
    sat:starter(false); sat.rr.ensure(sat.save)
    eq(sat.rr.after_load(sat.save, { loads = 255, sticky = 0 }, true), 255, rec.fam .. " saturates")
    -- a load into a state with no record creates one
    local bare = world(rec)
    bare:starter(true)
    eq(bare.rr.after_load(bare.save, { loads = 4, sticky = 0 }, true), 5, rec.fam .. " record created by the load")
    assert(bare:ledger() and not bare:ledger().born_fresh, rec.fam .. " ... and it is not fresh")
  end)
end

function T.the_voiding_bits_survive_a_load()
  each(function(w, rec)
    w:starter(false); w:run({ ai_level = "extreme" })
    w.rr.battle(w.save, { ai_level = "easy" })
    local before = w.rr.before_load(w.save)
    assert(before.sticky & w.rr.BIT.level_lowered ~= 0, rec.fam .. " sticky read")
    local old = world(rec)
    old:starter(false); old:run({ ai_level = "extreme" })
    assert(not old:ledger().level_lowered, rec.fam .. " the older copy was clean")
    old.rr.after_load(old.save, before, false)
    assert(old:ledger().level_lowered, rec.fam .. " lowered carried over")
  end)
end

-- the save that was open and the one loaded can be two runs (a slot kept from before a NEW GAME): the trainer id tells them
function T.the_marks_of_one_run_are_not_carried_into_another()
  each(function(w, rec)
    local function tid(x, v) for i = 0, 3 do x.mem.write8(SB2 + 0x0A + i, (v >> (8 * i)) & 0xFF) end end
    tid(w, 0x11223344)
    w:starter(false); w:run({ ai_level = "extreme" })
    w.rr.battle(w.save, { ai_level = "easy" })
    local before = w.rr.before_load(w.save)
    before.loads = 4
    local other = world(rec)
    tid(other, 0x55667788)
    other:starter(false); other:run({ ai_level = "extreme" })
    eq(other.rr.after_load(other.save, before, false), 0, rec.fam .. " another run keeps its own count")
    assert(not other:ledger().level_lowered, rec.fam .. " and its own marks")
    eq(other.rr.after_load(other.save, before, true), 1, rec.fam .. " the pick itself is still counted")
  end)
end

-- the setters: preset_broken, preset, measured options, leaders
function T.the_ledger_setters_write_their_fields()
  each(function(w, rec)
    w:starter(false); w.rr.ensure(w.save)
    assert(w.rr.preset_broken(w.save) and w:ledger().preset_broken, rec.fam .. " b4")
    assert(not w.rr.preset_broken(w.save), rec.fam .. " b4 once")
    w.rr.set_preset(w.save, w.rr.preset_index("nuzlocke"))
    eq(w:ledger().preset, 1, rec.fam .. " preset")
    eq(w.rr.preset_index("nope"), 0, rec.fam .. " unknown preset")
    assert(w.rr.note_measured(w.save, "conv_pc"), rec.fam .. " measured")
    assert(not w.rr.note_measured(w.save, "conv_pc"), rec.fam .. " measured once")
    w.rr.note_measured(w.save, "conv_repel")
    eq(w:ledger().measured, 2 | 8, rec.fam .. " measured bits")
    assert(not w.rr.note_measured(w.save, "nonsense"), rec.fam .. " unknown option")
    w.rr.set_leaders(w.save, 2)
    eq(w:ledger().leaders, 4, rec.fam .. " leaders")
  end)
end

-- a won pair battle marks the gym leader it was against, and nobody else
function T.a_leader_beaten_as_a_pair_is_marked()
  each(function(w, rec)
    local K = require("data.symbols").const
    assert(not w.rr.pair_leader(w.save, K.GYM_LEADER_1), rec.fam .. " no record yet")
    w:starter(false); w.rr.ensure(w.save)
    assert(not w.rr.pair_leader(w.save, nil) and not w.rr.pair_leader(w.save, 1), rec.fam .. " a wild battle, another trainer")
    eq(w:ledger().leaders, 0, rec.fam .. " none")
    local all = 0
    for n = 1, 8 do
      assert(w.rr.pair_leader(w.save, K["GYM_LEADER_" .. n]), rec.fam .. " leader " .. n)
      assert(not w.rr.pair_leader(w.save, K["GYM_LEADER_" .. n]), rec.fam .. " once " .. n)
      all = all | 1 << (n - 1)
      eq(w:ledger().leaders, all, rec.fam .. " bits " .. n)
    end
  end)
end

-- the badge: clean, starred, or none, for every way a run can lose it
function T.the_badge_follows_the_record()
  each_badged(function(w, rec)
    local function done(r, cheat)
      local x = world(rec)
      x:starter(false); x:run(r)
      x.save:write_flag(x.named.FLAG_SYS_GAME_CLEAR, 1); x.rr.credits(x.save)
      if cheat then x:cheat() end
      return x
    end
    local x = done({ ai_level = "extreme" })
    eq(x.rr.view(x.save).badge, "extreme", rec.fam .. " clean")
    local p = world(rec)
    p:starter(false); p:run({ ai_level = "extreme" })
    eq(p.rr.view(p.save).badge, nil, rec.fam .. " no credits yet")
    x.rr.battle(x.save, { ai_level = below(rec) })
    eq(x.rr.view(x.save).badge, "extreme*", rec.fam .. " lowered")
    local e = done({ ai_level = "extreme" })
    e.rr.battle(e.save, { ai_level = "extreme", exp_mult = 300 })
    eq(e.rr.view(e.save).badge, "extreme*", rec.fam .. " easier")
    local m = done({ ai_level = "extreme" })
    m.rr.after_load(m.save, m.rr.before_load(m.save), true)
    eq(m.rr.view(m.save).badge, nil, rec.fam .. " a manual load voids it")
    local a = done({ ai_level = "extreme" })
    a.rr.after_load(a.save, a.rr.before_load(a.save), false)
    eq(a.rr.view(a.save).badge, "extreme", rec.fam .. " an auto-reconnect load does not")
    local c = done({ ai_level = "extreme" }, true)
    eq(c.rr.view(c.save).badge, nil, rec.fam .. " a cheat voids it")
    local h = done({ ai_level = below(rec) })
    eq(h.rr.view(h.save), nil, rec.fam .. " not started on extreme: nothing on the status")
    local old = world(rec)
    old:starter(true); old:run({ ai_level = "extreme" })
    old.save:write_flag(old.named.FLAG_SYS_GAME_CLEAR, 1); old.rr.credits(old.save)
    eq(old.rr.badge(old:ledger(), false), nil, rec.fam .. " a game under way when the record appeared")
    assert(old:ledger().credits, rec.fam .. " ... still tells the credits")
    local cu = done({ ai_level = "custom", ai_cat_route = "extreme", ai_cat_gym = "extreme", ai_cat_leader = "extreme",
      ai_cat_rival = "extreme", ai_cat_evil = "extreme", ai_cat_elite = "extreme", ai_cat_post = "extreme" })
    eq(cu.rr.view(cu.save).badge, "extreme", rec.fam .. " custom all extreme")
    local cl = done({ ai_level = "custom", ai_cat_route = "extreme", ai_cat_gym = "easy", ai_cat_leader = "extreme",
      ai_cat_rival = "extreme", ai_cat_evil = "extreme", ai_cat_elite = "extreme", ai_cat_post = "extreme" })
    eq(cl.rr.view(cl.save), nil, rec.fam .. " custom with one category low: no badge to show")
  end)
end

-- nothing happens without a record: a battle, a load and the credits leave the home alone
function T.nothing_is_written_without_a_record()
  each(function(w, rec)
    w:starter(false)
    eq(w.rr.battle(w.save, { ai_level = "extreme" }), nil, rec.fam .. " battle")
    assert(not w.rr.credits(w.save) and not w.rr.preset_broken(w.save) and not w.rr.note_measured(w.save, "conv_pc"), rec.fam .. " setters")
    eq(w.rr.before_load(w.save), nil, rec.fam .. " before_load")
    eq(w.rr.view(w.save), nil, rec.fam .. " view")
    assert(not w.rr.exists(w.save), rec.fam .. " still none")
  end)
end


-- Extreme+ plays only in pair battles, so a run played all alone must not record plus = 1; a partner joining later still can
function T.t6c_a_solo_run_does_not_record_extreme_plus()
  each(function(w, rec)
    local r = { ai_level = "extreme", ai_plus = true }
    local want = has_plus(rec) and 1 or 0
    local pend = has_plus(rec) and w.rr.PLUS_PENDING or 0
    local function fresh() local x = world(rec); x:starter(false); x.rr.ensure(x.save); return x end
    -- (a) every battle in a room (and a pair battle with the room unknown-free flag): 1, unchanged
    local a = fresh(); a.rr.battle(a.save, r, false, true); a.rr.battle(a.save, r, true, true)
    eq(a:ledger().plus, want, rec.fam .. " (a) room"); assert(not a:ledger().plus_dropped, rec.fam .. " (a) not dropped")
    local a2 = fresh(); a2.rr.battle(a2.save, r, true, nil)
    eq(a2:ledger().plus, want, rec.fam .. " (a) pair, room unknown")
    -- (b) first battle alone, the partner joins, a battle in the room: 1 again, no drop
    local b = fresh(); b.rr.battle(b.save, r, false, false)
    eq(b:ledger().plus, pend, rec.fam .. " (b) pending after the solo battle")
    b.rr.battle(b.save, r, false, false); eq(b:ledger().plus, pend, rec.fam .. " (b) still pending")
    b.rr.battle(b.save, r, false, true)
    eq(b:ledger().plus, want, rec.fam .. " (b) joined"); assert(not b:ledger().plus_dropped, rec.fam .. " (b) not dropped")
    -- (b') pending, then Extreme+ switched off in the room: dropped, as it was when the byte was 1
    local b2 = fresh(); b2.rr.battle(b2.save, r, false, false)
    b2.rr.battle(b2.save, { ai_level = "extreme", ai_plus = false }, false, true)
    eq(b2:ledger().plus_dropped and true or false, has_plus(rec), rec.fam .. " (b') dropped")
    assert(b2:ledger().plus ~= 1, rec.fam .. " (b') not 1")
    -- (c) the whole run alone: never 1
    local c = fresh(); for _ = 1, 3 do c.rr.battle(c.save, r, false, false) end
    eq(c:ledger().plus, pend, rec.fam .. " (c) alone"); assert(c:ledger().plus ~= 1, rec.fam .. " (c) not Extreme+")
    local d = fresh(); d.rr.battle(d.save, r, false, nil)
    eq(d:ledger().plus, want, rec.fam .. " (d) unknown")
  end)
end

return T
