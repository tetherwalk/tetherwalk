-- SPDX-License-Identifier: GPL-3.0-or-later

-- Settings: what lib/gamerules.lua writes into the save and the party.
local F = require("test.fake")
local gamerules = require("lib.gamerules")
local extras = require("lib.extras")
local pair = require("lib.pair")
local rules = require("lib.rules")
local save = require("lib.save")
local mailbox = require("lib.mailbox")
local policy = require("lib.flagpolicy")
local flagsync = require("lib.flagsync")
local Coop = require("lib.coop")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local GAME_CLEAR = require("data.flags").named.FLAG_SYS_GAME_CLEAR
local T = {}
local NONE = { poll = function() end }

local SB1, SB2 = 0x02025000, 0x02024000 -- test/fake.lua's save blocks

local function mon(pid, level, item, egg, species)
  local subs = { G = string.pack("<I2I2I4I4", species or 25, item or 0, 100, 0), A = ("\0"):rep(12), E = ("\0"):rep(12), M = ("\0"):rep(12) }
  local base = ("\0"):rep(19) .. string.char(2 | (egg and 4 or 0)) .. ("\0"):rep(64) .. string.char(level) .. ("\0"):rep(15)
  return pair.mon_pack(base, pid, 7, subs)
end

local function put(env, i, p) for k = 1, 100 do env.mem.write8(A.gPlayerParty + i * 100 + k - 1, p:byte(k)) end end

-- A game in the overworld with this party: env, the rules object, its save and its extras queue
local function world(list)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  list = list or {}
  for i, p in ipairs(list) do put(env, i - 1, p) end
  env.mem.write8(A.gPlayerPartyCount, #list)
  local s = save.new(env.mem)
  local x = extras.new(s, function() return {} end)
  return env, gamerules.new(env.mem, s, x), s, x
end

local function held(env, i) return string.unpack("<I2", pair.mon_subs(env.mem.readRange(A.gPlayerParty + i * 100, 100)).G, 3) end

-- Radical Red's START menu has no SAVE while a flag is set, from the new-game questions until the step on the bedroom stairs. A player
-- taken downstairs by the partner's crossing never steps on it (tools/games/rr41.mjs RR_FLAG_NO_SAVE), so the place decides, not the
-- step: past the bedroom SAVE is there. Here the bedroom is 0:9 and the ground floor 1:0.
local HIDE, STEP = 0x2F, 0x1B
local function no_save(fn)
  assert(policy.base(HIDE) == 0 and not policy.base_var(STEP), "each player's own, as in Radical Red's table")
  local was, tell = gamerules.NO_SAVE, flagsync.TELL_CLEAR
  gamerules.NO_SAVE = { flag = HIDE, group = 0, map = 9 }
  flagsync.TELL_CLEAR = HIDE
  local ok, err = pcall(fn)
  gamerules.NO_SAVE, flagsync.TELL_CLEAR = was, tell
  assert(ok, err)
end

-- 2 or 3 games in a room, all in the bedroom with the questions answered: SAVE hidden, the step not taken
local function bedroom(n)
  local w = { env = {}, c = {}, sent = {} }
  local relay = n == 3 and F.trio_relay() or F.relay()
  for i = 1, n do
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 8 + 2 * i, 10, 1, 0)
    env.socket, env.tr_auto = relay.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    w.env[i], w.c[i] = env, Coop.new(env)
  end
  function w.frames(k)
    for _ = 1, k do
      if n == 3 then for i = 1, 3 do relay.pump(w.c[i].sock or NONE) end
      else relay.pump(w.c[1].sock or NONE, w.c[2].sock or NONE) end
      for i = 1, n do w.c[i]:on_frame(); F.stub_frame(w.env[i]) end
    end
  end
  assert(w.c[1]:host("127.0.0.1", nil, n == 3 and 3 or nil))
  w.frames(1)
  for i = 2, n do
    if n == 3 then
      local c = w.c[i]
      assert(c:connect("127.0.0.1"))
      c.joining = { addr = "127.0.0.1", room = w.c[1].room }
      c:install()
      c:send({ t = "join", room = w.c[1].room, seat = i - 1 })
    else assert(w.c[2]:join(w.c[1].room, "127.0.0.1")) end
    w.frames(3)
  end
  w.frames(60)
  for i = 1, n do
    assert(w.c[i].partner_present, "player " .. i .. " is in the room")
    w.c[i].save:write_flag(HIDE, 1); w.c[i].save:write_var(STEP, 0)
  end
  w.frames(60)
  for i = 1, n do assert(w.c[i].save:flag(HIDE) == 1, "in the bedroom the game hides SAVE on purpose: player " .. i) end
  -- the game's own warp of player i: its script is over and it stands on the ground floor
  function w.arrive(i)
    F.place_player(w.env[i], 1, 0, 3 + i, 4, 1)
    w.env[i].mem.write8(A.sGlobalScriptContextStatus, 2)
    w.env[i].mem.write8(A.sLockFieldControls, 0)
  end
  return w
end

-- The first player steps on the stairs' tile and goes down; the others are taken after them by the script of lib/coop/leash.lua
local function taken_down(n, how)
  local w = bedroom(n)
  local a = w.c[1]
  a.save:write_flag(HIDE, 0); a.save:write_var(STEP, 1) -- the tile's script, in the first player's own game
  local eight = { 0, 0, 0, 0, 0, 0, 0, 0 }
  local d = { g0 = 0, m0 = 9, g = 1, m = 0, w = 2, x = 4, y = 4, dw = eight, ew = eight }
  if how == "go" then -- "Go to my partner": this player's own order
    for i = 2, n do
      local o = { go = true, over = true, from = n == 3 and 0 or nil }
      for k, v in pairs(d) do o[k] = v end
      w.c[i].follow_in = o
    end
  else
    d.t, d.lh, d.ls = "sf", how == "leash" or nil, how == "leash" and n == 3 and { 0, 1, 2 } or nil
    a:send(d)
  end
  w.arrive(1)
  w.frames(20)
  for i = 2, n do
    assert(w.env[i].scenes == 1, how .. ": player " .. i .. " was taken by script, " .. tostring(w.env[i].scenes))
    w.arrive(i)
  end
  w.frames(60)
  for i = 1, n do
    assert(w.c[i].save:flag(HIDE) == 0, string.format("%s, %d players: player %d is downstairs with no SAVE", how, n, i))
  end
end
function T.two_players_the_one_taken_downstairs_by_a_story_crossing_has_save() no_save(function() taken_down(2, "story") end) end
function T.three_players_the_two_taken_downstairs_by_a_story_crossing_have_save() no_save(function() taken_down(3, "story") end) end
function T.the_ones_the_leash_takes_downstairs_have_save() no_save(function() taken_down(2, "leash"); taken_down(3, "leash") end) end
function T.going_to_the_partner_out_of_the_bedroom_has_save() no_save(function() taken_down(2, "go"); taken_down(3, "go") end) end

-- The first step is not the others': what one player's tile did never shows SAVE to who is still in the bedroom
function T.the_partners_step_shows_no_save_in_the_bedroom()
  no_save(function()
    local w = bedroom(2)
    w.c[1].save:write_flag(HIDE, 0); w.c[1].save:write_var(STEP, 1)
    w.arrive(1); w.frames(60)
    assert(w.c[2].save:flag(HIDE) == 1, "the second player is still in the bedroom")
  end)
end

function T.the_start_menu_repair_is_by_place()
  no_save(function()
    local env, g, s = world()
    local r = rules.merge({})
    for _, step in ipairs({ 0, 1 }) do -- 1: a save whose step an earlier version counted, or the questions asked again
      F.place_player(env, 0, 9, 5, 5, 1)
      s:write_flag(HIDE, 1); s:write_var(STEP, step)
      g:tick(r, true, 0)
      assert(s:flag(HIDE) == 1, "in the bedroom the game hides SAVE on purpose, step " .. step)
      F.place_player(env, 1, 0, 5, 5, 1)
      g:tick(r, false, 0)
      assert(s:flag(HIDE) == 1, "nothing is written outside the free overworld")
      g:tick(r, true, 0)
      assert(s:flag(HIDE) == 0 and s:var(STEP) == step, "downstairs SAVE is back, and the tile stays as the game left it")
    end
  end)
end

-- Alone: the tile clears the flag before the stairs, so the repair never has anything to write
function T.a_healthy_start_is_never_written()
  no_save(function()
    local env, g, s = world()
    local function same(what)
      local before = {}
      for a, v in pairs(env.mem.bytes) do before[a] = v end
      for f = 0, 240, 8 do g:tick(rules.merge({}), true, f) end
      for a, v in pairs(env.mem.bytes) do assert(before[a] == v, string.format("%s: 0x%08X written", what, a)) end
    end
    same("before the questions")
    s:write_flag(HIDE, 1)
    same("the questions answered")
    s:write_flag(HIDE, 0); s:write_var(STEP, 1)
    same("on the stairs")
    F.place_player(env, 1, 0, 5, 5, 1)
    same("downstairs")
  end)
end

function T.defaults_write_nothing()
  local env, g, _, x = world({ mon(1, 10, 13) })
  env.mem.write16(SB1 + 0x560, K.ITEM_MACH_BIKE); env.mem.write16(SB1 + 0x562, 1)
  local before = {}
  for a, v in pairs(env.mem.bytes) do before[a] = v end
  for f = 0, 240, 8 do g:tick(rules.merge({}), true, f) end
  for a, v in pairs(env.mem.bytes) do assert(before[a] == v, string.format("0x%08X written", a)) end
  assert(x:plan(true, 1) == nil and g.ref == nil)
end

function T.national_dex_on_and_back()
  local env, g, s = world()
  local m = env.mem
  local function on()
    return m.read8(SB2 + 0x1A) == 0xDA and s:var(gamerules.VAR_NATIONAL) == 0x302 and s:flag(gamerules.FLAG_NATIONAL) == 1
  end
  g:tick(rules.merge({ national_dex = true }), true, 0)
  assert(on() and m.read8(SB2 + 0x19) == 1, "enabled, in National mode")
  g:tick(rules.merge({}), true, 8)
  assert(m.read8(SB2 + 0x1A) == 0 and s:var(gamerules.VAR_NATIONAL) == 0 and s:flag(gamerules.FLAG_NATIONAL) == 0, "off: taken back")
  g:tick(rules.merge({ national_dex = true }), true, 16)
  s:write_flag(GAME_CLEAR, 1)
  g:tick(rules.merge({}), true, 24)
  assert(on(), "a save past the Hall of Fame keeps it")
end

function T.randomizer_turns_national_dex_on()
  local env, g, s = world()
  local function on() return env.mem.read8(SB2 + 0x1A) == 0xDA and s:flag(gamerules.FLAG_NATIONAL) == 1 end
  local f = 0
  local function tick(t) f = f + 8; g:tick(rules.merge(t), true, f); return on() end
  for _, t in ipairs({ { rnd_wild = "total" }, { rnd_starters = "total" }, { rnd_evos = "random" }, { rnd_trades = "given" },
    { rnd_statics = "gifts" }, { starter_1 = 252 } }) do
    local k = next(t)
    assert(rules.merge(t)[k] == t[k], k .. ": not a legal value, the case tests nothing")
    assert(tick(t), k .. " turns it on with the setting off")
    assert(not tick({}), k .. " off: taken back")
  end
  assert(not tick({ rnd_trainers = "total", rnd_items = "total" }), "nothing for the player comes from outside: left as it is")
  assert(tick({ rnd_wild = "total" }))
  s:write_flag(GAME_CLEAR, 1)
  assert(tick({}), "a save past the Hall of Fame keeps it")
end

function T.battle_style_set()
  local env, g = world()
  env.mem.write8(SB2 + 0x15, 0x01)
  g:tick(rules.merge({ battle_style = "set" }), true, 0)
  assert(env.mem.read8(SB2 + 0x15) == 0x03)
  g:tick(rules.merge({}), true, 8)
  assert(env.mem.read8(SB2 + 0x15) == 0x03, "back to the option: the player's menu decides")
end

function T.second_bike()
  local env, g, _, x = world()
  env.mem.write16(SB1 + 0x560, K.ITEM_MACH_BIKE); env.mem.write16(SB1 + 0x562, 1)
  g:tick(rules.merge({ both_bikes = true }), false, 0)
  assert(x:plan(true, 1) == nil, "never outside the overworld")
  g:tick(rules.merge({ both_bikes = true }), true, 0)
  local c = x:plan(true, 1)
  assert(c and c.cmd == mailbox.CMD.GIFT and c.arg == mailbox.GIFT.ADD and c.x == K.ITEM_ACRO_BIKE and c.obj == 1 and c.gfx == 1 and c.extra)
  env.mem.write16(SB1 + 0x564, K.ITEM_ACRO_BIKE); env.mem.write16(SB1 + 0x566, 1)
  g:tick(rules.merge({ both_bikes = true }), true, 120)
  assert(x:plan(true, 121) == nil, "both: nothing more")
end

function T.held_item_back_after_a_battle()
  local env, g = world({ mon(1, 10, 139), mon(2, 12, 0) }) -- an Oran Berry
  local r = rules.merge({ held_restore = true })
  g:tick(r, true, 0)
  env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
  g:watch() -- _tune does not run in a battle: the watcher sees it
  put(env, 0, mon(1, 10, 0)) -- eaten in the battle
  env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  g:tick(r, true, 16)
  assert(held(env, 0) == 139 and held(env, 1) == 0, "back on its Pokémon")
  assert(pair.mon_subs(env.mem.readRange(A.gPlayerParty, 100)).G:byte(1) == 25, "the rest untouched")
  put(env, 0, mon(1, 10, 0)) -- taken in the party menu: no battle
  g:tick(r, true, 24)
  assert(held(env, 0) == 0)
end

function T.a_load_after_a_battle_gives_nothing_back()
  local env, g = world({ mon(1, 10, 139) })
  local r = rules.merge({ held_restore = true })
  g:tick(r, true, 0)
  env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
  g:watch()
  g:reset() -- a reset in the battle: the loaded save has the berry in the bag, not on its Pokémon
  put(env, 0, mon(1, 10, 0))
  env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  g:tick(r, true, 16)
  assert(held(env, 0) == 0, "no second copy of the item")
end

-- Ninjask and its Shedinja share the personality: each gets back its own item, and the one with none is given nothing
function T.held_item_back_to_ninjask_or_its_shedinja()
  for _, first in ipairs({ 302, 303 }) do
    local env, g = world({ mon(1, 20, 139, false, first), mon(1, 20, 0, false, 605 - first) })
    local r = rules.merge({ held_restore = true })
    g:tick(r, true, 0)
    env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
    g:watch()
    put(env, 0, mon(1, 20, 0, false, first)) -- eaten in the battle
    env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
    g:tick(r, true, 16)
    assert(held(env, 0) == 139 and held(env, 1) == 0, first .. " first: " .. held(env, 0) .. " " .. held(env, 1))
  end
end

function T.party_reference_leaves_eggs_out()
  local env = world({ mon(1, 10), mon(2, 31), mon(3, 5, 0, true) })
  local ref = gamerules.party_ref(env.mem)
  assert(ref.average == 20 and ref.highest == 31)
  local _, g = world({ mon(1, 10), mon(2, 31) })
  g:tick(rules.merge({ level_scale = "average" }), true, 0)
  assert(g.ref and g.ref.highest == 31)
end

-- The rules are kept between calls (dozens a frame): the same table while nothing changes, and every change is seen on the next call.
function T.the_rules_in_force_are_kept_until_something_changes()
  local own = { hm_bag = true }
  local v = rules.view(own)
  assert(rules.view(own) == v and v.hm_bag == true, "nothing changed: the same table")
  local copy = rules.merge(own)
  copy.hm_bag = false
  assert(rules.view(own).hm_bag == true and rules.merge(own).hm_bag == true, "merge's copy is the caller's")
  own.hm_bag = false
  assert(rules.view(own).hm_bag == false, "a value changed in place")
  own.exp_mult = 150
  assert(rules.view(own).exp_mult == 150, "a key put in")
  own.exp_mult = nil
  assert(rules.view(own).exp_mult == rules.defaults.exp_mult, "a key taken out")

  local Coop = require("lib.coop")
  local c = Coop.new(F.rom_env())
  c.pair.rules, c.is_host = { hm_bag = true, conv_heal = true }, true
  local r = c:_rules()
  assert(c:_rules() == r and r.hm_bag and r.conv_heal)
  c.pair.rules.hm_bag = false
  assert(c:_rules().hm_bag == false, "this player's setting, changed in place")
  c.is_host, c.host_rules = false, rules.merge({ hm_bag = true, conv_heal = false })
  assert(c:_rules().hm_bag == true and c:_rules().conv_heal == true, "a guest: the host's shared ones, its own personal ones")
  c.host_rules.hm_bag = false
  assert(c:_rules().hm_bag == false, "the host's, changed in place")
  c.rnd_lock = { rnd_wild = "total" }
  assert(c:_rules().rnd_wild == "total", "the started game's randomizer")
  c.rnd_lock = nil
  assert(c:_rules().rnd_wild == rules.defaults.rnd_wild)
  c.host_rules.soul_link, c.trio = true, true
  assert(c:_rules().soul_link == false)
  c.trio = nil
  assert(c:_rules().soul_link == true)
  c.host_rules.free_mode, c.cp_solo = false, true
  assert(c:_rules().free_mode == true, "alone in an alone slot")
end

-- The map scripts read "no National Pokedex" until the Hall of Fame, and past it until Bill's trip is over: Oak hands it over only to
-- who has been on One Island, and nobody leaves the islands before the trip ends, so the untouched game never says yes in it
function T.the_first_story_lasts_until_bills_trip_is_over()
  local _, g, s = world()
  local V, CELIO, TRIP = policy.VARS_START, 0x4076, 0x4071
  local was = gamerules.STORY
  local function first(clear, trip, celio)
    s:write_flag(GAME_CLEAR, clear and 1 or 0); s:write_var(TRIP - V, trip); s:write_var(CELIO - V, celio)
    return g:first_run()
  end
  local ok, err = pcall(function()
    gamerules.STORY = nil
    assert(first(false, 0, 0) == true and first(true, 0, 0) == false, "a game without the trip: the Hall of Fame alone")
    gamerules.STORY = { celio = CELIO, trip = TRIP, delivered = {} }
    assert(first(false, 4, 3) == true, "the League not beaten")
    assert(first(true, 0, 0) and first(true, 1, 0) and first(true, 2, 0), "the League beaten, the trip not begun")
    assert(first(true, 2, 1) and first(true, 2, 2), "the League beaten, in the middle of the trip")
    assert(not first(true, 3, 3) and not first(true, 4, 3) and not first(true, 4, 7), "the trip over: the game's own answer")
    assert(not first(true, 2, 5) and not first(true, 2, 7), "the quest done without the trip (an earlier version): not held back for ever")
  end)
  gamerules.STORY = was
  assert(ok, err)
end

-- A save in which an earlier version beat a trainer along with his partner, so his own script never ran (lib/gamerules.lua
-- _left_out): he counts as not beaten again, and as beaten once his flag is there
function T.a_trainer_beaten_along_fights_again()
  local env, g, s = world()
  local rs = require("lib.romselect")
  local was, f = rs.current, 0
  local beaten = K.TRAINER_FLAGS_START + 179
  local function tick() for _ = 1, 17 do f = f + 8; g:tick(rules.merge({}), true, f) end return s:flag(beaten) end
  local ok, err = pcall(function()
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    s:write_flag(beaten, 1)
    rs.current = { id = "bpee", gameCode = "BPEE" }
    assert(tick() == 1, "another game: its flags are not these")
    rs.current = { id = "other", gameCode = "BPRE", hack = true }
    assert(tick() == 1, "a hack built on FireRed: left alone")
    rs.current = { id = "bpre", gameCode = "BPRE" }
    env.mem.write8(A.sGlobalScriptContextStatus, 0)
    assert(tick() == 1, "while a script runs, his may be the one")
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    s:write_flag(0x826, 1)
    assert(tick() == 1, "the gym's badge: nothing is shut")
    s:write_flag(0x826, 0)
    g.reading = true
    assert(tick() == 1, "the partner's script still runs: his flag may be on its way")
    g.reading = false; f = f + 8; g:tick(rules.merge({}), true, f)
    assert(s:flag(beaten) == 1, "just over: not yet")
    assert(tick() == 0, "beaten and the door's flag unset: he fights again")
    s:write_flag(0x269, 1)
    assert(tick() == 1, "the flag arrived after all: beaten again")
    s:write_flag(beaten, 0)
    assert(tick() == 0, "and nothing more is written over him")
    rs.current = { id = "rr41", gameCode = "BPRE", hack = true }
    s:write_flag(K.TRAINER_FLAGS_START + 544, 1)
    tick()
    assert(s:flag(K.TRAINER_FLAGS_START + 544) == 0, "Radical Red, the warehouse")
  end)
  rs.current = was
  assert(ok, err)
end

-- A save that talked to Celio during Bill's first trip (lib/gamerules.lua _celio): his variable goes back to "delivered" (2)
function T.celio_asked_in_the_middle_of_bills_trip()
  local env, g, s = world()
  local V, CELIO, TRIP, DELIVERED = policy.VARS_START, 0x4076, 0x4071, { 0x02FB, 0x02FE }
  local was = gamerules.STORY
  gamerules.STORY = { celio = CELIO, trip = TRIP, delivered = DELIVERED }
  local f = 0
  local function after(celio, trip, delivered, clear)
    s:write_var(CELIO - V, celio); s:write_var(TRIP - V, trip)
    for _, id in ipairs(DELIVERED) do s:write_flag(id, id == delivered and 1 or 0) end
    s:write_flag(GAME_CLEAR, clear and 1 or 0)
    f = f + 8
    g:tick(rules.merge({}), true, f)
    return s:var(CELIO - V)
  end
  local ok, err = pcall(function()
    assert(after(4, 2, DELIVERED[1]) == 2 and after(4, 2, DELIVERED[2]) == 2, "stuck: put back")
    assert(after(4, 2) == 4, "the meteorite not delivered yet: the Game Corner sets 2 itself")
    assert(after(4, 4, DELIVERED[1]) == 4, "the trip done: the quest is the player's")
    assert(after(4, 2, DELIVERED[1], true) == 2, "past the Hall of Fame the trip needs him just the same: put back")
    assert(after(5, 2, DELIVERED[1]) == 5, "the Ruby delivered: left alone")
  end)
  gamerules.STORY = was
  assert(ok, err)
end

return T
