-- SPDX-License-Identifier: GPL-3.0-or-later

-- What a Reunite does with the marks that say "this player was given something" (lib/coop/continue_marks.lua, M.adopt): the game that adopts
-- a story never loses an item for good, never gets one twice, and both games hold one story after it. Two whole clients over the fake room
-- relay with the real tables of Emerald, one of them on 0.1.0-alpha.4 where that version can be read, and FireRed's own table by itself.
local OLD = require("test.oldnew_src").load("alpha4")

local function version(req)
  return { F = req("test.fake"), Coop = req("lib.coop"), policy = req("lib.flagpolicy"), hex = req("lib.flagsync").hex, reunite = req("lib.reunite"), solo = req("lib.solo") }
end
local new, old = version(require), OLD and version(OLD)
local gamerules = require("lib.gamerules")
local K = require("data.symbols").const
local SCRIPT = require("data.symbols").addr.sGlobalScriptContextStatus

local T = {}

local function world(gv, hv, rules)
  hv = hv or new
  local relay = new.F.relay() -- of this version: it takes two messages in one write
  local w = {}
  local function client(v, seat)
    local env = v.F.rom_env()
    v.F.game_boot(env, 0, 9, 9 + seat, 10, 1, seat - 1)
    new.F.started(env)
    env.mem.write8(SCRIPT, 2) -- no script open: the field is free for a delivery
    env.socket = relay.socket
    local c = { v = v, env = env, coop = v.Coop.new(env) }
    function c.set(...) for _, id in ipairs({ ... }) do v.F.set_flag(env, id) end end
    function c.flag(id) return v.F.flag(env, id) end
    function c.got(id)
      local n = 0
      for _, g in ipairs(env.gifts or {}) do if g.id == id then n = n + g.n end end
      return n
    end
    return c
  end
  w.a, w.b = client(hv, 1), client(gv or new, 2)
  function w.frames(n)
    for _ = 1, n do
      relay.pump(w.a.coop.sock or { poll = function() end }, w.b.coop.sock or { poll = function() end })
      for _, c in ipairs({ w.a, w.b }) do c.coop:on_frame(); c.v.F.stub_frame(c.env) end
    end
  end
  w.a.coop.pair.rules = rules or {}
  w.a.coop.pair.rules.free_mode = true
  assert(w.a.coop:host("127.0.0.1"))
  w.frames(1)
  assert(w.b.coop:join(w.a.coop.room, "127.0.0.1"))
  w.frames(40)
  assert(new.policy.individual, "not each their own story")
  -- B goes on from A's story
  function w.adopt()
    w.frames(30)
    assert(w.b.coop:_reunite_apply(w.a.v.hex(w.a.coop.save:flags_raw()), w.a.v.hex(w.a.coop.save:vars_raw())), "not adopted")
    w.frames(60)
  end
  -- As a game that joins a room already "together", with saves that never played apart (lib/solo.lua's mark): no reunite before
  function w.join_together()
    for _, c in ipairs({ w.a, w.b }) do c.v.solo.set_mode(c.coop.save, 0) end
    w.a.coop.pair.rules.free_mode = false
  end
  function w.one_story()
    local a, b = w.a.coop:stories_differ(), w.b.coop:stories_differ()
    assert(not a and not b, "one story, and it differs for " .. (a and "the host " or "") .. (b and "the guest" or ""))
  end
  return w
end

local function test(name, fn)
  T[name] = function()
    local ok, err = xpcall(fn, debug.traceback)
    new.policy.individual, new.reunite.leader_tms = false, false
    if old then old.policy.individual, old.reunite.leader_tms = false, false end
    assert(ok, err)
  end
end

local STORY = 0x89 -- FLAG_RECEIVED_HM_CUT: something of A's story that B lacks
local CAVE_TM, CAVE_MARK = 331, 0x60 -- given in a scene whose giver is gone after it
local COIN_MARK = 0x85 -- Mom's Amulet Coin: she stands there for good
local HOUSES = { 0x2DF, 0x2E0, 0x2F6, 0x2F7, 0x2F9, 0x2FA, 0x310, 0x311, 0x331, 0x332 }

-- Littleroot's two houses are laid out by the player's gender: A lives in one and B in the other
test("each_player_keeps_their_own_house", function()
  local w = world()
  for i, id in ipairs(HOUSES) do (i % 2 == 0 and w.a or w.b).set(id) end
  w.a.set(STORY)
  w.adopt()
  for i, id in ipairs(HOUSES) do assert(w.b.flag(id) == i % 2, string.format("switch %x of B's house went over to A's", id)) end
  w.one_story()
end)

test("an_item_whose_giver_is_gone_comes_with_its_mark_and_once", function()
  local w = world()
  w.a.set(STORY, CAVE_MARK)
  w.adopt()
  assert(w.b.got(CAVE_TM) == 1 and w.b.flag(CAVE_MARK) == 1, "the mark went in without the item")
  w.one_story()
  w.a.set(0x90)
  w.adopt()
  assert(w.b.got(CAVE_TM) == 1, "and never twice")
end)

test("a_giver_who_is_still_there_gives_each_player_theirs", function()
  local w = world()
  w.a.set(STORY, COIN_MARK)
  w.b.set(0x8C) -- something B was given and A was not
  w.adopt()
  assert(w.b.flag(COIN_MARK) == 0, "B can never get the Amulet Coin")
  assert(w.b.flag(0x8C) == 1, "and what B already has would be given again")
  w.one_story()
end)

test("a_leaders_tm_waits_with_the_leader_or_comes_with_the_rule", function()
  for _, late in ipairs({ false, true }) do
    local w = world(nil, nil, { leader_tm_late = late })
    w.a.set(K.BADGE1_FLAG, K.TRAINER_FLAGS_START + K.GYM_LEADER_1, 0xA5)
    w.adopt()
    assert(w.b.got(327) == (late and 1 or 0) and w.b.flag(0xA5) == (late and 1 or 0), "the rule " .. tostring(late))
    w.one_story()
    new.policy.individual, new.reunite.leader_tms = false, false
  end
end)

test("a_gift_with_no_mark_of_its_own_comes_with_the_scene", function()
  local w = world()
  w.a.v.F.set_var(w.a.env, 0x5A, 5) -- the Devon Goods are back: a Great Ball
  w.adopt()
  assert(w.b.got(3) == 1, "no Great Ball")
  w.one_story()
end)

test("the_pokedex_and_the_national_one_come_with_the_story_behind_it", function()
  local w = world()
  local clear = assert(new.policy.named.FLAG_SYS_GAME_CLEAR)
  w.a.set(0x861, clear, gamerules.FLAG_NATIONAL)
  w.adopt()
  assert(w.b.flag(0x861) == 1, "no Pokédex at all: its scene is the lab's")
  assert(w.b.flag(gamerules.FLAG_NATIONAL) == 1, "no National Pokédex, and its scene is behind that story")
  w.one_story()
end)

-- B took the Letter to Steven, and goes back to a story where he is still waiting for it
test("a_story_that_goes_back_brings_what_is_still_to_be_handed_over", function()
  local w = world()
  w.a.set(0xBC)
  w.b.set(0xBC, 0xBD)
  w.adopt()
  assert(w.b.got(274) == 1, "no Letter: the story is stuck")
  w.one_story()
end)

test("each_keeps_the_fossil_they_chose", function()
  local w = world()
  w.a.set(0x14F, STORY); w.b.set(0x150)
  w.adopt()
  assert(w.b.flag(0x150) == 1 and w.b.flag(0x14F) == 0 and w.b.got(286) == 0, "B's choice changed")
  w.one_story()
  w = world()
  w.a.set(0x14F)
  w.adopt()
  assert(w.b.flag(0x14F) == 1 and w.b.got(286) == 1, "B had none")
  w.one_story()
end)

test("a_full_bag_stops_nothing_and_loses_nothing", function()
  local w = world()
  w.a.set(STORY, CAVE_MARK)
  w.a.v.F.set_var(w.a.env, 0x5A, 5)
  local room, tries, said = false, 0, 0
  w.b.env.on_gift = function(g)
    if g.id ~= CAVE_TM and g.id ~= 3 then return 0 end
    if not room then tries = tries + 1; g.n = 0; return 1 end
    return 0
  end
  local notify = w.b.coop.notify
  w.b.coop.notify = function(self, text, ...) said = said + 1; return notify(self, text, ...) end
  w.adopt()
  assert(w.b.flag(STORY) == 1 and w.b.flag(CAVE_MARK) == 0 and tries == 2, "the rest of the story is in, the mark is not")
  local told = said
  w.frames(1300)
  assert(tries >= 4 and tries <= 8 and said == told, "asked again now and then, and nothing more is said: " .. tries .. ", " .. said - told)
  room = true
  w.frames(700)
  assert(said == told + 2, "both are told")
  assert(w.b.got(CAVE_TM) == 1 and w.b.got(3) == 1 and w.b.flag(CAVE_MARK) == 1, "with room both arrive")
  w.one_story()
  w.frames(1300)
  assert(w.b.got(CAVE_TM) == 1 and w.b.got(3) == 1, "once")
end)

-- An older version compares every mark: there they travel as they always did, but the item of a giver who is gone comes too
-- ---- then "together": the merge of a join ------------------------------------------------------------------------------------

-- The host goes to "together": each game merges the other's whole story into its own
local function together(w, frames)
  local ok, why = w.a.coop:set_rule("free_mode", false)
  assert(ok, why)
  w.frames(frames or 120)
  assert(not new.policy.individual, "not together")
end
local EXP_SHARE_MARK = 0x8C

test("together_after_a_reunite_brings_no_mark_without_its_item", function()
  for _, reunited in ipairs({ true, false }) do
    local w = world()
    w.a.set(COIN_MARK); w.b.set(EXP_SHARE_MARK)
    for i, id in ipairs(HOUSES) do (i % 2 == 0 and w.a or w.b).set(id) end
    if reunited then w.a.set(STORY); w.adopt() end
    w.frames(30)
    w.one_story()
    together(w)
    assert(w.b.flag(COIN_MARK) == 0 and w.a.flag(EXP_SHARE_MARK) == 0, "a mark went in alone: its giver has nothing left for that player")
    assert(w.a.flag(COIN_MARK) == 1 and w.b.flag(EXP_SHARE_MARK) == 1, "and what each was given stays given")
    assert(w.a.got(189) + w.b.got(189) == 0, "nor an item their giver still has")
    for i, id in ipairs(HOUSES) do assert(w.b.flag(id) == i % 2 and w.a.flag(id) == 1 - i % 2, string.format("house switch %x crossed over", id)) end
    w.one_story()
    new.policy.individual = false
  end
end)

test("together_brings_an_item_whose_giver_is_gone_with_its_mark_and_once", function()
  local w = world()
  w.a.set(CAVE_MARK)
  w.frames(30)
  w.join_together() -- as a game that joins a room already "together": no reunite before
  w.frames(200)
  assert(w.b.flag(CAVE_MARK) == 1 and w.b.got(CAVE_TM) == 1, "the mark " .. w.b.flag(CAVE_MARK) .. ", items " .. w.b.got(CAVE_TM))
  assert(w.a.got(CAVE_TM) == 0, "who had it gets no second one")
  for _ = 1, 3 do w.a.coop.state_due, w.b.coop.state_due = true, true; w.frames(60) end
  assert(w.b.got(CAVE_TM) == 1, "however many merges")
  w.one_story()
end)

test("together_leaves_each_player_the_fossil_they_chose", function()
  local w = world()
  w.a.set(0x14F, STORY); w.b.set(0x150)
  w.adopt()
  together(w)
  assert(w.a.flag(0x14F) == 1 and w.a.flag(0x150) == 0 and w.b.flag(0x14F) == 0 and w.b.flag(0x150) == 1, "both fossils taken in one game")
  w.one_story()
end)

-- With the rule off nobody brings a Leader's TM missed while apart: the Leader still has it. Told by the partner, a TM of one's own is
-- never followed by theirs
test("together_leaves_a_leaders_tm_with_the_leader_or_brings_it_with_the_rule", function()
  for _, late in ipairs({ false, true }) do
    local w = world(nil, nil, { leader_tm_late = late })
    for _, c in ipairs({ w.a, w.b }) do c.set(K.BADGE1_FLAG, K.TRAINER_FLAGS_START + K.GYM_LEADER_1) end
    w.a.set(0xA5)
    w.frames(30)
    together(w)
    local n = late and 1 or 0
    assert(w.b.flag(0xA5) == n and w.b.got(327) == n, "the rule " .. tostring(late) .. ": mark " .. w.b.flag(0xA5) .. ", TMs " .. w.b.got(327))
    w.one_story()
    if not late then -- B talks to the Leader: A, whose TM came long ago, is given nothing
      w.b.v.F.gift_note(w.b.env, require("lib.mailbox").GIFT.ADD, 327, 0, 1, 4)
      w.frames(5)
      w.b.set(0xA5)
      w.frames(60)
      assert(w.a.got(327) == 0, "a second TM for who had it")
      w.one_story()
    end
    new.policy.individual, new.reunite.leader_tms = false, false
  end
end)

test("together_with_an_older_partner_is_no_worse_than_before", function()
  if not old then return end
  for _, p in ipairs({ { old, new }, { new, old } }) do
    local w = world(p[1], p[2])
    w.a.set(STORY, CAVE_MARK, COIN_MARK); w.b.set(EXP_SHARE_MARK)
    w.adopt()
    w.one_story()
    assert(w.a.coop:set_rule("free_mode", false), "refused")
    w.frames(120)
    w.one_story()
    if w.b.v == new then assert(w.b.got(CAVE_TM) == 1, "the item whose giver is gone") end
    for _, c in ipairs({ w.a, w.b }) do c.set(0x90) end
    w.frames(60)
    w.one_story()
    new.policy.individual, old.policy.individual = false, false
  end
end)

-- The item of the first story did not fit; the game then takes a second one, or gives its own to the partner
test("a_late_item_never_parts_two_stories_again", function()
  for _, who in ipairs({ "takes another", "gives its own" }) do
    local w = world()
    w.a.set(STORY, CAVE_MARK)
    local room = false
    w.b.env.on_gift = function(g) if g.id == CAVE_TM and not room then g.n = 0; return 1 end; return 0 end
    w.adopt()
    assert(#w.b.coop.story_late == 1, "it waits")
    w.frames(30)
    if who == "takes another" then
      w.a.v.F.clear_flag(w.a.env, CAVE_MARK) -- a story from before the cave
      w.adopt()
    else
      assert(w.a.coop:_reunite_apply(w.b.coop.trade.peer.reunite_state()))
      w.frames(60)
      assert(w.a.flag(CAVE_MARK) == 1 and w.a.got(CAVE_TM) == 0, "who had the item keeps its mark")
    end
    room = true
    w.frames(1300)
    assert(w.b.got(CAVE_TM) == (who == "takes another" and 0 or 1), who .. ": " .. w.b.got(CAVE_TM))
    w.one_story()
    new.policy.individual = false
  end
end)

-- "The starter was given" is part of the story: a game with none would never get one
test("a_game_with_no_pokemon_takes_no_story", function()
  local addr = require("data.symbols").addr.gPlayerPartyCount
  for _, lacks in ipairs({ "Pokemon", "Pokedex" }) do
    local w = world()
    w.a.set(STORY)
    w.frames(30)
    assert(w.b.coop:_reunite_view(), "offered to a game under way")
    if lacks == "Pokemon" then w.b.env.mem.write8(addr, 0) else w.b.v.F.clear_flag(w.b.env, 0x861) end
    assert(not w.b.coop:_reunite_view() and not w.b.coop:_reunite_view(true), "offered with no " .. lacks)
    assert(not w.b.coop:_reunite_apply(w.a.v.hex(w.a.coop.save:flags_raw()), w.a.v.hex(w.a.coop.save:vars_raw())), "taken with no " .. lacks)
    assert(w.b.flag(STORY) == 0)
    new.policy.individual = false
  end
end)

test("with_an_older_partner_there_is_still_one_story", function()
  if not old then return "skip: the old version is not available" end
  for _, p in ipairs({ { old, new }, { new, old } }) do
    local w = world(p[2], p[1])
    w.a.set(STORY, CAVE_MARK, COIN_MARK, 0x14F)
    w.b.set(0x8C, 0x150)
    w.a.v.F.set_var(w.a.env, 0x5A, 5)
    for i, id in ipairs(HOUSES) do (i % 2 == 0 and w.a or w.b).set(id) end
    w.adopt()
    w.one_story()
    if p[2] == new then
      assert(w.b.got(CAVE_TM) == 1 and w.b.got(3) == 1 and w.b.got(286) == 1, "this version gives the items")
      assert(w.b.flag(HOUSES[1]) == 1 and w.b.flag(HOUSES[2]) == 0, "and keeps the house")
    end
    old.policy.individual, new.policy.individual = false, false
  end
end)

-- ---- a giver who does not read the mark -------------------------------------------------------------------------------------

-- Some givers never ask for the mark: a switch hides them after the scene, and a merge leaves each game's switches or brings the other's.
-- One player has the thing and the other lacks it, whoever is further on and whoever hosts
local FURTHER = { 0x6E, 0x7A, 0x6A, 0x6D, STORY } -- story enough to be the one ahead
local GIVERS = { { 0x60, 331, { 0x3C0 } }, { 0xBD, 335, { 0x341 } }, { 0x100, 9, { 0x3B3 } }, { 0x10D, 334, { 0x3C5 } }, { 0x14F, 286, { 0x3C3, 0x3C4 }, 3 } }

local function merges(w)
  w.frames(30)
  w.join_together() -- as a game that joins a room already "together"
  for _ = 1, 3 do w.a.coop.state_due, w.b.coop.state_due = true, true; w.frames(100) end
end

local function each_seat(fn, gv, hv)
  for _, ahead in ipairs({ "has it", "lacks it" }) do
    for _, host in ipairs({ "has it", "lacks it" }) do
      local w = world(gv, hv)
      local has_it, lacks = w.a, w.b
      if host == "lacks it" then has_it, lacks = w.b, w.a end
      ;(ahead == "has it" and has_it or lacks).set(table.unpack(FURTHER))
      fn(w, has_it, lacks, string.format("ahead: who %s, host: who %s", ahead, host))
      new.policy.individual = false
      if old then old.policy.individual = false end
    end
  end
end

for _, g in ipairs(GIVERS) do
  local mark, item, hides, var = table.unpack(g)
  test(string.format("together_no_giver_stands_there_for_who_has_%x", mark), function()
    each_seat(function(w, has_it, lacks, how)
      has_it.set(mark, table.unpack(hides))
      if var then new.F.set_var(has_it.env, 0xCB, var) end
      merges(w)
      assert(has_it.got(item) == 0 and has_it.flag(mark) == 1, how .. ": a second one for who had it")
      assert(lacks.got(item) == 1 and lacks.flag(mark) == 1, how .. ": none, or two, for who lacked it: " .. lacks.got(item))
      for _, c in ipairs({ has_it, lacks }) do
        for _, h in ipairs(hides) do assert(c.flag(h) == 1, string.format("%s: switch %x: the giver still stands there for who %s", how, h, c == lacks and "lacked it" or "had it")) end
        if var then assert(new.F.var(c.env, 0xCB) == var, how .. ": the fossils are there again") end
      end
      w.one_story()
    end)
  end)
end

-- The Oceanic Museum's scene shows Route 116's employee again to who has not played it yet
test("a_giver_shown_again_by_a_later_scene_goes", function()
  local w = world()
  w.a.set(0x100, 0x3B3); w.b.set(table.unpack(FURTHER))
  merges(w)
  w.b.v.F.clear_flag(w.b.env, 0x3B3)
  w.frames(120)
  assert(w.b.flag(0x3B3) == 1, "he gives the Repeat Ball again")
end)

test("a_giver_stays_until_the_item_fits", function()
  local w = world()
  w.a.set(0x10D, 0x3C5, table.unpack(FURTHER))
  local room = false
  w.b.env.on_gift = function(g) if g.id == 334 and not room then g.n = 0; return 1 end; return 0 end
  merges(w)
  assert(w.b.flag(0x10D) == 0 and w.b.flag(0x3C5) == 0, "no item yet, and its giver is gone")
  room = true
  w.frames(1300)
  assert(w.b.flag(0x10D) == 1 and w.b.flag(0x3C5) == 1 and w.b.got(334) == 1)
  w.one_story()
end)

test("no_giver_stands_there_beside_an_older_partner", function()
  if not old then return "skip: the old version is not available" end
  for _, p in ipairs({ { new, old }, { old, new } }) do
    each_seat(function(w, has_it, lacks, how)
      has_it.set(0x10D, 0x3C5)
      merges(w)
      for _, c in ipairs({ has_it, lacks }) do
        if c.v == new then assert(c.flag(0x10D) == 1 and c.flag(0x3C5) == 1 and c.got(334) == (c == lacks and 1 or 0), how .. ": " .. c.got(334)) end
      end
      w.one_story()
    end, p[1], p[2])
  end
end)

-- ---- a fossil Pokemon each -------------------------------------------------------------------------------------------------

local GIFT = require("lib.mailbox").GIFT
local ROOT, LILEEP, REVIVED = 286, 388, 0x10B

local function caught(c, species)
  local natdex, block = require("lib.names")("sSpeciesToNationalPokedexNum"), c.coop.save:dex_block()
  c.env.mem.write16(natdex + (species - 1) * 2, species - 25)
  local n = species - 26
  c.env.mem.write8(block + K.SB2_DEX_OWNED + (n >> 3), c.env.mem.read8(block + K.SB2_DEX_OWNED + (n >> 3)) | 1 << (n & 7))
end

-- One revived theirs before the merge; the other does it now
test("who_revived_their_fossil_gets_no_second_pokemon", function()
  each_seat(function(w, has_it, lacks, how)
    for _, c in ipairs({ has_it, lacks }) do c.set(0x14F, 0x3C3, 0x3C4) end
    has_it.set(REVIVED); caught(has_it, LILEEP)
    merges(w)
    new.F.gift_note(lacks.env, GIFT.MON, LILEEP, 0, 20, 0); lacks.set(REVIVED)
    w.frames(200)
    assert(has_it.got(LILEEP) == 0, how .. ": a second Lileep")
  end)
end)

test("who_has_not_revived_theirs_gets_the_partners", function()
  each_seat(function(w, has_it, lacks, how)
    merges(w)
    new.F.gift_note(has_it.env, GIFT.MON, LILEEP, 0, 20, 0); has_it.set(REVIVED) -- the mark is there before the Pokemon
    w.frames(200)
    assert(lacks.got(LILEEP) == 20, how .. ": level " .. lacks.got(LILEEP)) -- one of level 20
  end)
end)

-- The scientist has it, or it is revived: the partner's own fossil brings no other
test("a_fossil_handed_in_does_not_come_back", function()
  for _, stage in ipairs({ "being revived", "revived" }) do
    each_seat(function(w, has_it, lacks, how)
      has_it.set(0x14F, 0x3C3, 0x3C4)
      if stage == "revived" then has_it.set(REVIVED); caught(has_it, LILEEP)
      else new.F.set_var(has_it.env, 0xC4, 1); new.F.set_var(has_it.env, 0xC5, 1) end
      merges(w)
      has_it.env.gifts = {}
      new.F.gift_note(lacks.env, GIFT.ADD, ROOT, 0, 1, 5)
      w.frames(200)
      assert(has_it.got(ROOT) == 0, stage .. ", " .. how .. ": a second Root Fossil")
    end)
  end
end)

-- ---- FireRed's table -------------------------------------------------------------------------------------------------------

-- The bytes of a game's flag and var blocks: Emerald's and FireRed's, or a closed build's
local FLAG_BYTES, VAR_BYTES = 300, 512

-- The modules over another game's data, beside the ones this run uses
local function over(dir, data, fn)
  local names = { "data.symbols", "data.flags", "data.onetime", "data.giftmarks", "lib.flagpolicy", "lib.reunite", "lib.flagsync",
    "lib.coop.continue_marks" }
  local was = {}
  for _, n in ipairs(names) do was[n], package.loaded[n] = package.loaded[n], nil end
  for _, n in ipairs(data) do package.loaded["data." .. n] = require("data." .. dir .. "." .. n) end
  local flag_bytes, var_bytes = FLAG_BYTES, VAR_BYTES
  local ok, err = xpcall(function()
    local marks, reunite, fs = require("lib.coop.continue_marks"), require("lib.reunite"), require("lib.flagsync")
    FLAG_BYTES, VAR_BYTES = fs.FLAG_BYTES, fs.VAR_BYTES
    fn(marks, reunite, require("lib.flagpolicy"))
  end, debug.traceback)
  FLAG_BYTES, VAR_BYTES = flag_bytes, var_bytes
  for _, n in ipairs(names) do package.loaded[n] = was[n] end
  assert(ok, err)
end

local function firered(fn) over("bpre", { "symbols", "flags", "onetime" }, fn) end
local function radical_red(fn) over("rr41", { "symbols", "flags", "onetime", "giftmarks" }, fn) end

local function blocks(flags, vars)
  local f, v = {}, {}
  for i = 1, FLAG_BYTES do f[i] = 0 end
  for i = 1, VAR_BYTES do v[i] = 0 end
  for _, id in ipairs(flags) do f[id // 8 + 1] = f[id // 8 + 1] | 1 << id % 8 end
  for i, x in pairs(vars or {}) do v[i * 2 + 1], v[i * 2 + 2] = x & 0xFF, x >> 8 end
  return { flags = string.char(table.unpack(f)), vars = string.char(table.unpack(v)) }
end

local function listed(gives)
  local out = {}
  for _, g in ipairs(gives) do out[g.item] = g.mark or true end
  return out
end

function T.firereds_scene_gifts_and_marks()
  firered(function(marks, reunite)
    local none = blocks({})
    -- Daisy's Town Map and the old man's Teachy TV have no mark but their scene; the Fame Checker comes from a rival who is gone
    local theirs, gives = marks.adopt(none, blocks({ 0x2A5, 0x230 }, { [0x58] = 2, [0x51] = 2 }))
    local g = listed(gives)
    assert(g[361] == true and g[366] == true and g[356] == 0x2A5, "Town Map, Teachy TV and the third with its mark")
    local fch, vch = reunite.copy(none, theirs)
    assert(#fch == 0 and #vch == 2, "the marks do not go in alone: one comes with its item, the other giver is still there")
  end)
end

function T.firereds_bike_voucher_is_each_players_until_it_is_the_bicycle()
  firered(function(marks, reunite)
    local none, has, done = blocks({}), blocks({ 0x241 }), blocks({ 0x241, 0x271 })
    assert(#reunite.copy(none, (marks.adopt(none, has))) == 0, "the chairman still gives theirs")
    assert(reunite.digest(has.flags, has.vars) == reunite.digest(none.flags, none.vars), "and it is no difference")
    assert(reunite.digest(has.flags, has.vars, true) ~= reunite.digest(none.flags, none.vars, true), "it is one for an older version")
    assert(#reunite.copy(none, (marks.adopt(none, done))) == 2, "handed over: story like any other")
  end)
end

-- A gem handed over in the adopter's story and still wanted in the adopted one, and the other way round
function T.firereds_gems_follow_the_story()
  firered(function(marks)
    local wanted, over = blocks({ 0x2DD }), blocks({ 0x2DD, 0x846 })
    local _, gives = marks.adopt(over, wanted)
    assert(listed(gives)[373] == true and #gives == 1, "the Ruby again, its mark is in already")
    _, gives = marks.adopt(blocks({}), over)
    assert(listed(gives)[373] == nil and listed(gives)[368] == 0x846, "used up there: only what was given for it")
  end)
end

-- Every mark of a table, one by one: both games hold one story once the item is in, and no mark of a thing goes in alone
local function each(marks, reunite)
  local t = marks.of()
  local ids = {}
  for _, id in ipairs(t.left) do ids[#ids + 1] = id end
  for _, g in ipairs(t.give) do ids[#ids + 1] = g[1] end
  for id in pairs(t.left_until or {}) do ids[#ids + 1] = id end
  for _, h in ipairs(t.moved or {}) do ids[#ids + 1] = h[1] end
  for _, id in ipairs(ids) do
    for _, is_old in ipairs({ false, true }) do
      for _, p in ipairs({ { blocks({}), blocks({ id }) }, { blocks({ id }), blocks({}) }, { blocks({ id }), blocks({ id }) } }) do
        local theirs, gives = marks.adopt(p[1], p[2], is_old)
        local on = {}
        for i = 0, FLAG_BYTES - 1 do for b = 0, 7 do if p[1].flags:byte(i + 1) >> b & 1 == 1 then on[i * 8 + b] = true end end end
        for _, c in ipairs((reunite.copy(p[1], theirs, is_old))) do on[c[1]] = c[2] == 1 or nil end
        for _, g in ipairs(gives) do assert(not (g.mark and on[g.mark]), "its mark is already in"); if g.mark then on[g.mark] = true end end
        local list = {}
        for f in pairs(on) do list[#list + 1] = f end
        local after = blocks(list)
        assert(reunite.digest(after.flags, after.vars, is_old) == reunite.digest(p[2].flags, p[2].vars, is_old),
          string.format("mark %x, older partner %s: two stories", id, tostring(is_old)))
      end
    end
  end
end

function T.after_a_reunite_every_mark_leaves_one_story()
  each(require("lib.coop.continue_marks"), new.reunite)
  firered(each)
  radical_red(each)
end

local function sized(fs, flags, vars) -- as long as this game's
  local b = blocks(flags, vars)
  return { flags = b.flags:sub(1, fs.FLAG_BYTES), vars = b.vars:sub(1, fs.VAR_BYTES) }
end

-- Every entry of both tables whose giver does not read the mark: one player has the thing, the other lacks it, and either is further on. After
-- the merge and the item no giver stands there, no scene that gives it is to play again, and the item is one for who lacked it
function T.every_giver_of_both_games_is_gone_after_a_merge()
  local function each(marks)
    local t, fs, P = marks.of(), require("lib.flagsync"), require("lib.flagpolicy")
    local more = {}
    for id = 0, P.FLAGS_COUNT - 1 do -- story of no table: enough of it to be the one ahead
      if P.base(id) == 1 and #more < 12 and id < 0x500 then more[#more + 1] = id end
    end
    for _, g in ipairs(t.give) do
      for _, ahead in ipairs({ 1, 2 }) do
        for _, hosts in ipairs({ true, false }) do
          local f, v = { { g[1] }, {} }, { {}, {} }
          for _, h in ipairs(g.hide or {}) do f[1][#f[1] + 1] = h end
          if g.var then v[1][g.var] = 3 end
          for _, id in ipairs(more) do
            local own = false
            for _, o in ipairs(t.give) do own = own or o[1] == id or o.ends == id end
            if not own then f[ahead][#f[ahead] + 1] = id end
          end
          local st = { sized(fs, f[1], v[1]), sized(fs, f[2], v[2]) }
          for i = 1, 2 do
            local me, him = { seat = i - 1, flags = st[i].flags, vars = st[i].vars }, { seat = 2 - i, flags = st[3 - i].flags, vars = st[3 - i].vars }
            local mine, l = marks.apart(me, { him })
            local fch, vch = fs.reconcile(mine, l[1], (i == 1) == hosts)
            local gives = marks.met(me, him.flags, fch, vch, nil, { him })
            local on, var = {}, {}
            for _, id in ipairs(f[i]) do on[id] = 1 end
            for _, c in ipairs(fch) do on[c[1]] = c[2] end
            for x, y in pairs(v[i]) do var[x] = y end
            for _, c in ipairs(vch) do var[c[1]] = c[2] end
            local n = 0
            for _, x in ipairs(gives) do if x.item == g[2] then n = n + 1 end; if x.mark then on[x.mark] = 1 end end
            local how = string.format("mark %x, who %s, %s", g[1], i == 1 and "has it" or "lacks it", ahead == i and "ahead" or "behind")
            local late = marks.gone(function(id) return on[id] or 0 end, function(x) return var[x] or 0 end)
            assert(i == 2 or #late == 0, how .. ": the merge itself showed the giver again, and each merge would")
            for _, id in ipairs(late) do on[id] = 1 end
            assert(n == (i == 1 and 0 or on[g[1]] == 1 and require("lib.reunite").leader_flag(g[2]) ~= g[1] and 1 or 0), how .. ": items " .. n)
            for _, h in ipairs(g.hide or {}) do assert(on[h] == on[g[1]], how .. string.format(": switch %x", h)) end
            if g.var then assert(var[g.var] == 3, how .. ": its scene again") end
          end
        end
      end
    end
  end
  each(require("lib.coop.continue_marks"))
  firered(each)
end

-- Lostelle's Berry, Daisy's map: the var is their only mark
function T.firereds_scenes_do_not_play_again_for_who_had_them()
  firered(function(marks)
    local fs = require("lib.flagsync")
    for _, s in ipairs({ { 0x58, 2, 361 }, { 0x51, 2, 366 }, { 0x6B, 1, 110 }, { 0x79, 2, 147 } }) do
      local had, ahead = sized(fs, { 0x7A }, { [s[1]] = s[2] }), sized(fs, { 0x23A, 0x23B, 0x245, 0x75 })
      for _, p in ipairs({ { had, ahead, 0 }, { ahead, had, 1 } }) do
        local mine, l = marks.apart(p[1], { p[2] })
        local fch, vch = fs.reconcile(mine, l[1], true)
        local gives = marks.met(p[1], p[2].flags, fch, vch, nil, { p[2] })
        local now = p[1].vars:byte(s[1] * 2 + 1)
        for _, c in ipairs(vch) do if c[1] == s[1] then now = c[2] end end
        assert(now == s[2] and (listed(gives)[s[3]] and 1 or 0) == p[3], string.format("scene var %x: %d", s[1], now))
      end
    end
  end)
end

-- The Pokemon of a fossil the partner revives, for a player who has the species by other means (a trade, chance) and is reading a text
-- meanwhile: the partner's mark is here before the delivery is given, and is not this player's own
local LILEEP, REVIVED = 388, 0x10B
local function caught(c, species)
  local natdex, block = require("lib.names")("sSpeciesToNationalPokedexNum"), c.coop.save:dex_block()
  c.env.mem.write16(natdex + (species - 1) * 2, species - 25)
  local n = species - 26
  c.env.mem.write8(block + K.SB2_DEX_OWNED + (n >> 3), c.env.mem.read8(block + K.SB2_DEX_OWNED + (n >> 3)) | 1 << (n & 7))
end
for _, case in ipairs({ { "a_busy_partner_gets_the_fossils_pokemon", 1 }, { "their_own_revived_fossil_comes_once", 0, own = true },
  { "a_random_gift_of_a_fossils_species_is_given", 1, own = true, rules = { rnd_statics = "gifts" } } }) do
  test(case[1], function()
    local w = world(nil, nil, case.rules)
    w.join_together()
    for _ = 1, 3 do w.a.coop.state_due, w.b.coop.state_due = true, true; w.frames(100) end
    caught(w.b, LILEEP)
    if case.own then w.b.set(REVIVED); w.frames(30) end
    w.b.env.mem.write8(SCRIPT, 0)
    new.F.gift_note(w.a.env, require("lib.mailbox").GIFT.MON, LILEEP, 0, 20, 0)
    w.frames(240)
    w.a.set(REVIVED)
    w.frames(60)
    assert(w.b.flag(REVIVED) == 1 and w.b.got(LILEEP) == 0, "the mark first, the player still busy")
    w.b.env.mem.write8(SCRIPT, 2)
    w.frames(300)
    assert((w.b.got(LILEEP) > 0) == (case[2] == 1), "Lileep: " .. w.b.got(LILEEP))
  end)
end

-- While an item waits for a busy player its giver counts as gone, as in the partner's game: the stories do not look apart meanwhile
test("an_item_on_its_way_hides_its_giver_in_what_is_told", function()
  local w = world()
  w.join_together()
  for _ = 1, 3 do w.a.coop.state_due, w.b.coop.state_due = true, true; w.frames(100) end
  w.b.env.mem.write8(SCRIPT, 0)
  local save = w.b.coop.save
  w.b.coop.mark_wait[CAVE_MARK] = true
  local flags = save:flags_raw()
  local out = w.b.coop:_with_owed(flags)
  local marks = require("lib.coop.continue_marks")
  local function bit(raw) return function(id) return raw:byte(id // 8 + 1) >> id % 8 & 1 end end
  assert(bit(out)(CAVE_MARK) == 1, "the mark it owes")
  assert(#marks.gone(bit(out), function() return 0 end) == 0, "its giver still stands in what is told")
end)

-- Three gifts on Cinnabar's map: each is told by its species. The Old Amber and the Tea are handed over for good
function T.firereds_fossils_amber_and_tea_come_once()
  firered(function(marks)
    local function had(item, species, flags, vars, owned)
      return marks.had(item, species, function(id) return flags[id] or 0 end, function(i) return vars[i] or 0 end, function(s) return owned == s end)
    end
    for _, f in ipairs({ { 138, 0x2ED }, { 140, 0x2EC }, { 142, 0x2EE } }) do
      assert(had(nil, f[1], { [f[2]] = 1 }, {}, f[1]), "a second " .. f[1])
      assert(not had(nil, f[1], { [f[2]] = 1 }, {}, 0), "the mark comes first: theirs all the same")
      assert(not had(nil, f[1], {}, {}, f[1]), "caught or traded, the fossil still to come")
      assert(not had(nil, f[1] == 142 and 138 or 142, { [f[2]] = 1 }, {}, f[1]), "another one of the three")
    end
    assert(had(354, nil, {}, { [0x6A] = 1, [0x69] = 3 }), "the scientist has it")
    assert(not had(354, nil, {}, { [0x6A] = 1, [0x69] = 1 }), "he has the Helix")
    assert(had(354, nil, { [0x2EE] = 1 }, {}, 142), "it is Aerodactyl")
    assert(not had(354, nil, {}, {}))
    assert(had(369, nil, {}, { [0x62] = 1 }) and not had(369, nil, { [0x2A6] = 1 }, {}), "the Tea")
  end)
end

-- ---- any two or three stories -----------------------------------------------------------------------------------------------

local function has(raw, id) return raw:byte(id // 8 + 1) >> id % 8 & 1 == 1 end

-- What one game does with a merge or a reunite, its items given: the state after it. No mark of `give` may go in without its item, no
-- item may come twice, and nothing a giver still keeps for this player may change
local function after(marks, R, mine, fch, vch, gives, from)
  local f, v = { mine.flags:byte(1, -1) }, { mine.vars:byte(1, -1) }
  local items, own = R.gifts(mine.flags, from)
  local given, brought, late = {}, {}, {}
  for i, id in ipairs(items) do
    if own[i] then brought[own[i]] = true end
    assert(not given[id], "item " .. id .. " twice")
    given[id] = true
  end
  for _, g in ipairs(gives) do
    assert(not given[g.item], "item " .. g.item .. " twice")
    given[g.item] = true
    if g.mark then brought[g.mark], late[#late + 1] = true, { g.mark, 1 } end
  end
  for _, l in ipairs({ fch, late }) do
    for _, c in ipairs(l) do local i, m = c[1] // 8 + 1, 1 << c[1] % 8; f[i] = f[i] & ~m | (c[2] == 1 and m or 0) end
  end
  for _, c in ipairs(vch) do v[c[1] * 2 + 1], v[c[1] * 2 + 2] = c[2] & 255, c[2] >> 8 end
  local st = { flags = string.char(table.unpack(f)), vars = string.char(table.unpack(v)) }
  local t = marks.of()
  for _, id in ipairs(t.left) do assert(has(st.flags, id) == has(mine.flags, id), string.format("own mark %x changed", id)) end
  for _, g in ipairs(t.give) do
    local id, chosen = g[1], false
    for _, o in ipairs(t.one_of or {}) do if o == id then for _, p in ipairs(t.one_of) do chosen = chosen or has(mine.flags, p) end end end
    if has(st.flags, id) and not has(mine.flags, id) and not brought[id] then
      local o = t.over and t.over[g[2]] -- a key item of no use any more: its mark alone
      assert(chosen or o and marks.var(st.vars, o[1]) >= o[2] or g.ends and (has(st.flags, g.ends) or has(mine.flags, g.ends)) or R.leader_flag(g[2]) == id and R.leader_tms,
        string.format("mark %x without item %d", id, g[2]))
    end
  end
  -- no giver who does not read the mark stands there once it is in (marks.gone), nor is a scene to play again for who had its thing
  local on = {}
  for _, id in ipairs(marks.gone(function(id) return has(st.flags, id) and 1 or 0 end, function(i) return st.vars:byte(i * 2 + 1) end)) do on[id] = true end
  local out = { st.flags:byte(1, -1) }
  for id in pairs(on) do out[id // 8 + 1] = out[id // 8 + 1] | 1 << id % 8 end
  st.flags = string.char(table.unpack(out))
  return st
end

local function random_stories(marks, R, runs)
  local fs, P, t = require("lib.flagsync"), require("lib.flagpolicy"), marks.of()
  local C = require("data.symbols").const
  local hot, hv = {}, {}
  local function add(id) if id then hot[#hot + 1] = id end end
  for _, id in ipairs(t.left) do add(id) end
  for id, u in pairs(t.left_until or {}) do add(id); add(u) end
  for _, g in ipairs(t.give) do add(g[1]); add(g.ends) end
  for _, h in ipairs(t.moved or {}) do add(h[1]); hv[#hv + 1] = { h[2], h[3] } end
  for _, s in ipairs(t.scenes) do hv[#hv + 1] = { s[1], s[2] } end
  for _, i in ipairs(t.left_vars) do hv[#hv + 1] = { i, 1 } end
  for _, s in ipairs(R.story_list()) do add(s[2]); add(s[3]); add(s[4]) end
  for _, l in ipairs({ R.LEADER_TMS, R.LEADER_TMS_FRLG }) do for _, s in ipairs(l) do add(s[2]) end end
  for n = 1, 8 do add(C.BADGE1_FLAG + n - 1); add(C.TRAINER_FLAGS_START + C["GYM_LEADER_" .. n]) end
  table.sort(hot)
  local function story(p)
    local f, v = {}, {}
    for i = 1, fs.FLAG_BYTES do f[i] = 0; for b = 0, 7 do if math.random() < p then f[i] = f[i] | 1 << b end end end
    for _, id in ipairs(hot) do local m = 1 << id % 8; f[id // 8 + 1] = f[id // 8 + 1] & ~m | (math.random() < .5 and m or 0) end
    for n = 1, 8 do -- a badge comes with its Leader's mark (the mark alone is a battle cut short)
      local badge, won = C.BADGE1_FLAG + n - 1, C.TRAINER_FLAGS_START + C["GYM_LEADER_" .. n]
      if f[badge // 8 + 1] >> badge % 8 & 1 == 1 then f[won // 8 + 1] = f[won // 8 + 1] | 1 << won % 8 end
    end
    for i = 1, fs.VAR_BYTES do v[i] = math.random() < p and math.random(0, 9) or 0 end
    for _, h in ipairs(hv) do v[h[1] * 2 + 1], v[h[1] * 2 + 2] = math.random(0, h[2] + 1), 0 end
    return { flags = string.char(table.unpack(f)), vars = string.char(table.unpack(v)) }
  end
  local function same(all, what)
    local first = R.digest(all[1].flags, all[1].vars)
    for i = 2, #all do
      if R.digest(all[i].flags, all[i].vars) ~= first then
        local f, v = marks.plain(all[1].flags, all[1].vars)
        local g, w = marks.plain(all[i].flags, all[i].vars)
        local odd = {}
        for id = 0, P.FLAGS_COUNT - 1 do if P.base(id) == 1 and has(f, id) ~= has(g, id) then odd[#odd + 1] = string.format("flag %x", id) end end
        for k = 1, #v, 2 do if v:sub(k, k + 1) ~= w:sub(k, k + 1) and P.base_var(k // 2) then odd[#odd + 1] = "var " .. k // 2 end end
        error(what .. ": two stories: " .. table.concat(odd, ", "))
      end
    end
  end
  local function join(all)
    local out = {}
    for i, me in ipairs(all) do
      local mine, theirs, u = { seat = i - 1, flags = me.flags, vars = me.vars }, {}, ("\0"):rep(fs.FLAG_BYTES)
      for j, o in ipairs(all) do
        if j ~= i then
          local s = fs.snapshot_message(o.flags, o.vars) -- as the game tells it
          theirs[#theirs + 1] = { seat = j - 1, flags = fs.unhex(s.flags), vars = fs.unhex(s.vars) }
          u = u:gsub("()(.)", function(k, c) return string.char(c:byte() | o.flags:byte(k)) end)
        end
      end
      local m, l = marks.apart(mine, theirs)
      local fch, vch
      if #l == 1 then fch, vch = fs.reconcile(m, l[1], i == 1) else fch, vch = fs.reconcile_many(m, l) end
      local gives = marks.met(mine, u, fch, vch, nil, theirs)
      out[i] = after(marks, R, me, fch, vch, gives, u)
    end
    return out
  end
  math.randomseed(tonumber(os.getenv("REUNITE_FROM") or "") or 7)
  local rule = R.leader_tms
  for n = 1, runs do
    R.leader_tms = n % 2 == 0
    local all, p = {}, ({ 0, .1, .4 })[n % 3 + 1]
    for i = 1, n % 5 < 3 and 2 or 3 do all[i] = story(p) end
    if n % 4 ~= 0 then -- everybody takes the first one's story, then they go "together"
      for i = 2, #all do
        local s, gives = marks.adopt(all[i], all[1])
        local fch, vch = R.copy(all[i], s)
        all[i] = after(marks, R, all[i], fch, vch, gives, all[1].flags)
      end
      same(all, "run " .. n .. ", after the reunite")
    end
    all = join(all)
    same(all, "run " .. n .. ", together")
    local again = join(all)
    for i = 1, #all do assert(again[i].flags == all[i].flags and again[i].vars == all[i].vars, "run " .. n .. ": a second merge changes something") end
  end
  R.leader_tms = rule
end

-- REUNITE_RUNS: how many
local RUNS = tonumber(os.getenv("REUNITE_RUNS") or "") or 40
function T.any_stories_together_hold_no_mark_without_its_item() random_stories(require("lib.coop.continue_marks"), new.reunite, RUNS) end
function T.any_stories_of_firered_together_hold_no_mark_without_its_item() firered(function(marks, R) random_stories(marks, R, RUNS) end) end

-- ---- Radical Red's table (lua/data/rr41/giftmarks.lua) ---------------------------------------------------------------------

function T.rr41_each_kind_of_mark_adopted()
  radical_red(function(marks, reunite, P)
    -- own (hack's, FireRed's, until handed over), then item and mark together, the last three of givers bound to the story
    local classed = { 0x935, 0x230, 0x241, 0x2C8, 0x29B, 0x2A5, 0x2DC, 0x2FC, 0x96A, 0x2A6 }
    -- copied as today: not decided; FireRed's class not proved; its giver gives a Pokemon; bound to the story with no certain item
    local undecided = { 0x247, 0x920, 0x1003, 0x2DD, 0x845, 0x1019, 0x107B, 0x948, 0x958 }
    local ids = {}
    for _, list in ipairs({ classed, undecided }) do for _, id in ipairs(list) do ids[#ids + 1] = id end end
    local none, all = blocks({}), blocks(ids)
    for _, id in ipairs(classed) do assert(P.base(id) == 1, string.format("%x is no shared story: it proves nothing here", id)) end
    local theirs, gives = marks.adopt(none, all)
    local g = listed(gives)
    assert(#gives == 7 and g[415] == 0x2C8 and g[363] == 0x29B and g[356] == 0x2A5 and g[374] == 0x2DC and g[588] == 0x2FC
      and g[575] == 0x96A and g[369] == 0x2A6, "item and mark together")
    local copied = {}
    for _, c in ipairs((reunite.copy(none, theirs))) do copied[c[1]] = c[2] end
    for _, id in ipairs(classed) do assert(not copied[id], string.format("%x went in without its item", id)) end
    for _, id in ipairs(undecided) do assert(copied[id] == 1, string.format("undecided %x is not copied as before", id)) end
    -- who has them already gets nothing twice and keeps every mark of theirs
    local again, more = marks.adopt(all, all)
    assert(#more == 0 and #reunite.copy(all, again) == 0, "twice")
    for _, c in ipairs((reunite.copy(all, (marks.adopt(all, none))))) do
      assert(c[1] ~= 0x935 and c[1] ~= 0x230 and c[1] ~= 0x241, string.format("this player's own mark %x was cleared", c[1]))
    end
    -- the sapphire handed over in that story: its mark, no item
    local _, over_ = marks.adopt(none, blocks({ 0x2DC, 0x844 }))
    assert(#over_ == 0, "handed over there, and given again")
    -- the Tea is of no use once the guards had their drink: its mark goes in without it, and a late delivery of it is refused
    local open, late = marks.adopt(none, blocks({ 0x2A6 }, { [0x62] = 1 }))
    local tea = false
    for _, c in ipairs((reunite.copy(none, open))) do tea = tea or c[1] == 0x2A6 end
    assert(#late == 0 and tea, "the Tea's mark does not come alone")
    local function v(i) return i == 0x62 and 1 or 0 end
    assert(marks.had(369, nil, function() return 0 end, v, function() return false end), "a late Tea is taken")
    -- two games that differ only in marks of each player's own hold one story; an older version compares them, as on the other games
    local mine = blocks({ 0x935, 0x230, 0x241 })
    assert(reunite.digest(mine.flags, mine.vars) == reunite.digest(none.flags, none.vars), "read as two stories")
    assert(reunite.digest(mine.flags, mine.vars, true) ~= reunite.digest(none.flags, none.vars, true), "an older version's reading changed")
    local of = marks.of
    for _, id in ipairs(undecided) do
      local one = blocks({ id })
      local now = reunite.digest(one.flags, one.vars)
      marks.of = function() return nil end
      assert(now == reunite.digest(one.flags, one.vars), string.format("undecided %x is compared another way", id))
      marks.of = of
    end
  end)
end

function T.rr41_the_join_merge_brings_the_item_with_the_mark()
  radical_red(function(marks)
    local fs = require("lib.flagsync")
    local mine, theirs = blocks({}), blocks({ 0x935, 0x2C8, 0x2A5, 0x2FC })
    local m, l = marks.apart({ seat = 1, flags = mine.flags, vars = mine.vars }, { { seat = 0, flags = theirs.flags, vars = theirs.vars } })
    local fch, vch = fs.reconcile(m, l[1], false)
    local g = listed(marks.met(mine, theirs.flags, fch, vch, nil, { theirs }))
    assert(g[415] == 0x2C8 and g[356] == 0x2A5 and g[588] == 0x2FC, "no item for what the union brings")
    for _, c in ipairs(fch) do
      assert(c[1] ~= 0x935 and c[1] ~= 0x2C8 and c[1] ~= 0x2A5 and c[1] ~= 0x2FC, string.format("%x goes in alone", c[1]))
    end
    -- the Tea with the gates open: the mark comes, the item does not
    theirs = blocks({ 0x2A6 }, { [0x62] = 1 })
    m, l = marks.apart({ seat = 1, flags = mine.flags, vars = mine.vars }, { { seat = 0, flags = theirs.flags, vars = theirs.vars } })
    fch, vch = fs.reconcile(m, l[1], false)
    assert(listed(marks.met(mine, theirs.flags, fch, vch, nil, { theirs }))[369] == nil, "a Tea of no use is given")
    local marked = false
    for _, c in ipairs(fch) do marked = marked or c[1] == 0x2A6 and c[2] == 1 end
    assert(marked, "and its mark is left out")
  end)
end

function T.rr41_a_scenes_gift_reaches_who_lost_its_battle()
  radical_red(function(marks)
    for _, s in ipairs({ { 0x79, 2, 593 }, { 0x59, 1, 224 } }) do
      local over = marks.scenes_over({ { s[1], s[2] } }, function() return s[2] - 1 end)
      assert(#over == 1 and over[1].item == s[3] and over[1].n == nil, string.format("no late gift for var %x", s[1]))
      assert(#marks.scenes_over({ { s[1], s[2] + 1 } }, function() return s[2] end) == 0, "given twice to who played it")
    end
  end)
end

function T.any_stories_of_radical_red_together_hold_no_mark_without_its_item()
  radical_red(function(marks, R) random_stories(marks, R, RUNS) end)
end

-- A third table is not Emerald's: its Leaders' TM flags there say nothing here
function T.rr41_emeralds_leader_flags_stay_story()
  radical_red(function(marks, reunite)
    local none = blocks({})
    local emeralds = 0
    for i, list in ipairs({ reunite.LEADER_TMS, reunite.LEADER_TMS_FRLG }) do
      for _, leader in ipairs(list) do
        local has = blocks({ leader[2] })
        local today = #reunite.copy(none, has) -- the story as it is copied with no table
        assert(#reunite.copy(none, (marks.adopt(none, has))) == today, string.format("%x is not copied as before", leader[2]))
        if i == 1 then emeralds = emeralds + today end
      end
    end
    assert(emeralds > 0, "none of them is copied: the test proves nothing")
  end)
end

local function radical_reds()
  local t
  radical_red(function(marks) t = marks.of() end)
  return t
end

-- Radical Red's table in two whole clients (Emerald's data otherwise): for what only the table decides
local function with_table(t, fn)
  local marks = require("lib.coop.continue_marks")
  local was = marks.of
  marks.of = function() return t end
  local ok, err = xpcall(fn, debug.traceback)
  marks.of = was
  assert(ok, err)
end

test("rr41_reunite_reads_the_table_and_continue_stays_off", function()
  radical_red(function(marks) assert(marks.of() and not marks.continues(), "Continue my game by a table that reads no scene") end)
  firered(function(marks) assert(marks.continues() == marks.of()) end)
  local w = world()
  assert(w.b.coop:_continue_ok(), "no game offers it here: the test proves nothing")
  with_table(radical_reds(), function() assert(not w.b.coop:_continue_ok()) end)
end)

test("rr41_a_table_with_no_dex_flag_still_offers_the_reunite", function()
  local w, t = world(), radical_reds()
  local none = blocks({}).flags
  assert(t.dex == 0x829, "the Pokedex flag its scripts set and ask as FireRed's do")
  with_table(t, function() assert(w.b.coop:_story_early(none), "before the Pokedex") end)
  t.dex = nil
  with_table(t, function()
    assert(not w.b.coop:_story_early(none))
    w.a.set(STORY)
    w.adopt()
    assert(w.b.flag(STORY) == 1)
  end)
end)

test("rr41_a_reunite_writes_no_national_pokedex", function()
  local was, n = gamerules.national, 0
  gamerules.national = function() n = n + 1 end
  local ok, err = pcall(function()
    local function adopted()
      local w = world()
      w.a.set(gamerules.FLAG_NATIONAL, new.policy.named.FLAG_SYS_GAME_CLEAR)
      w.adopt()
    end
    adopted()
    assert(n == 1, "Emerald's writes it: " .. n)
    with_table(radical_reds(), adopted)
    assert(n == 1, "written for a hack")
  end)
  gamerules.national = was
  assert(ok, err)
end)

-- In "together" both get a gift Pokemon (lib/gifts.lua): a mark whose giver hands one out, were it each player's own after a Reunite,
-- would let the guest take theirs later and the host receive a second one. The two clients run Emerald's data: the mark stands on one
-- of its flags, classed as Radical Red's table classes it
test("rr41_no_second_pokemon_from_a_giver_after_a_reunite", function()
  local rr, proxy = radical_reds(), 0x85
  for _, id in ipairs({ 0x107B, 0x948, 0x101E, 0x1020, 0x107E, 0x1019 }) do
    local t = { dex = rr.dex, left = {}, left_until = {}, give = {}, scenes = {}, left_vars = {}, fossils = {}, spent = {},
      national = false, continues = false }
    for _, own in ipairs(rr.left) do if own == id then t.left = { proxy } end end
    if rr.left_until[id] then t.left = { proxy } end
    for _, g in ipairs(rr.give) do if g[1] == id then t.give = { { proxy, g[2], n = g.n } } end end
    with_table(t, function()
      local w = world()
      w.a.set(t.dex, proxy)
      w.b.set(t.dex)
      w.adopt()
      w.a.coop.pair.rules.free_mode = false
      for _ = 1, 3 do w.a.coop.state_due, w.b.coop.state_due = true, true; w.frames(100) end
      assert(not new.policy.individual, "not together again")
      if w.b.flag(proxy) == 0 then -- the giver still offers it to the guest
        new.F.gift_note(w.b.env, G.MON, 100, 0, 20, 0)
        w.frames(5)
        w.b.set(proxy)
        w.frames(400)
      end
      assert(w.a.got(100) == 0, string.format("%x: the host, who had theirs, receives a second Pokemon", id))
    end)
    new.policy.individual = false
  end
end)

-- Radical Red's engine takes an item into a full pocket and overwrites another (Save:bag_room): the mark waits with the item
test("rr41_a_full_bag_loses_nothing", function()
  local t, w = radical_reds(), world()
  local gifted = { { 0x29B, 363 }, { 0x2A5, 356 }, { 0x2DC, 374 }, { 0x2FC, 588 } }
  with_table(t, function()
    local room = false
    w.b.coop.save.bag_room = function() return room end
    w.a.set(t.dex)
    w.b.set(t.dex) -- under way, by Radical Red's flag
    for _, g in ipairs(gifted) do w.a.set(g[1]) end
    w.adopt()
    w.frames(1300)
    for _, g in ipairs(gifted) do assert(w.b.got(g[2]) == 0 and w.b.flag(g[1]) == 0, "given into a full pocket: " .. g[2]) end
    room = true
    w.frames(700)
    w.frames(1300)
    for _, g in ipairs(gifted) do assert(w.b.got(g[2]) == 1 and w.b.flag(g[1]) == 1, g[2] .. ": " .. w.b.got(g[2])) end
    w.one_story()
  end)
end)

-- A hack with flags of its own and no table generated for it: its Reunite is as it was
function T.a_game_with_no_table_is_as_before()
  local marks = require("lib.coop.continue_marks")
  K.CFRU_EXT_FLAGS = true
  local ok, err = pcall(function()
    local mine, all = blocks({}), blocks({ CAVE_MARK, COIN_MARK, HOUSES[1] })
    local theirs, gives = marks.adopt(mine, all)
    assert(theirs.flags == all.flags and theirs.vars == all.vars and #gives == 0)
    local d = new.reunite.digest
    for _, old in ipairs({ false, true }) do assert(d(all.flags, all.vars, old) ~= d(mine.flags, mine.vars, old), "the marks count") end
  end)
  K.CFRU_EXT_FLAGS = nil
  assert(ok, err)
end

return T
