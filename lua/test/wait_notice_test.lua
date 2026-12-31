-- SPDX-License-Identifier: GPL-3.0-or-later

-- A wait is said again while it lasts (the story step, the door, a pair battle's idle partner), and the level cap says once
-- what it costs in EXP.
local F = require("test.fake")
local Coop = require("lib.coop")
local strings = require("lib.strings")
local mailbox = require("lib.mailbox")
local mon = require("lib.mon")
local tune = require("lib.tune")
local N = require("lib.names")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}

local P = 0x081E811F -- a story script of the one-time table (LittlerootTown's trigger)

local function duo()
  local relay = F.relay()
  local envA, envB = F.rom_env(), F.rom_env()
  for i, env in ipairs({ envA, envB }) do
    F.game_boot(env, 0, 9, 10, 10, 1, i - 1)
    env.tr_auto = true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_var(env, Coop.SAVE_VAR, 0)
  end
  envA.socket, envB.socket = relay.socket, relay.socket
  local w = { envA = envA, envB = envB, a = Coop.new(envA), b = Coop.new(envB) }
  function w.frames(n)
    for _ = 1, n do
      relay.pump(w.a.sock or { poll = function() end }, w.b.sock or { poll = function() end })
      w.a:on_frame(); F.stub_frame(envA)
      w.b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(w.a:host("127.0.0.1"))
  w.frames(1)
  assert(w.b:join(w.a.room, "127.0.0.1"))
  w.frames(8)
  assert(w.a:_synced() and w.b:_synced(), "together after the hello")
  return w
end

local function note(key, ...) return string.format(strings.get(key), ...) end
local function count(env, text)
  local n = 0
  for _, t in ipairs(env.notices) do if t == text then n = n + 1 end end
  return n
end

-- From the first time `text` is said: again after `first` frames, then every `every`
local function repeats(w, env, text, first, every)
  assert(count(env, text) == 1, "said once: " .. count(env, text) .. " " .. text)
  w.frames(first - 10)
  assert(count(env, text) == 1, "not before its time")
  w.frames(20)
  assert(count(env, text) == 2, "said again: " .. count(env, text))
  w.frames(every - 20)
  assert(count(env, text) == 2, "not before its time")
  w.frames(20)
  assert(count(env, text) == 3, "and again: " .. count(env, text))
end

function T.a_story_step_says_again_whom_it_waits_for()
  local w = duo()
  for _, env in ipairs({ w.envA, w.envB }) do env.mem.write8(A.sLockFieldControls, 0) end
  local CTX, stand = A.sGlobalScriptContext, mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  F.field_start(w.envA, P); w.frames(10)
  assert(w.a.scene and w.a.scene.state == "shared", "a shared scene")
  w.envA.mem.write32(CTX + 8, 0x08F16004); w.envA.mem.write8(A.sGlobalScriptContextStatus, 0)
  w.envA.mem.write32(A.gMain + 4, N("CB2_StartWallClock")); w.frames(1)
  assert(w.a.scene.step, "a step is open")
  w.envA.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  w.envA.mem.write32(CTX + 8, stand + 1); w.envA.mem.write8(A.sGlobalScriptContextStatus, 1)
  w.frames(1)
  local text = note(w.a.scene.step.text, "Player 2")
  repeats(w, w.envA, text, 600, 1200)
  w.envB.mem.write32(A.gMain + 4, N("CB2_StartWallClock")); w.frames(1)
  w.envB.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  w.envB.mem.write32(CTX + 8, stand + 1); w.envB.mem.write8(A.sGlobalScriptContextStatus, 1)
  local before = count(w.envA, text)
  w.frames(2500)
  assert(not w.a.scene or not w.a.scene.step, "the wait is over")
  assert(count(w.envA, text) == before, "and nothing more is said")
end

-- FireRed's picks in the field (Oak's lab, the Dojo, the fossils) park the script before the choice closes (Coop:_field_park)
function T.a_pick_in_the_field_says_again_whom_it_waits_for()
  local w = duo()
  local CTX, stand = A.sGlobalScriptContext, mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  local frames, group = w.frames, { park = {} }
  w.a:_pst(1).ppark = { back = P, stand = stand }
  function w.frames(n)
    for _ = 1, n do
      w.envA.mem.write32(CTX + 8, stand + 1); w.envA.mem.write8(A.sGlobalScriptContextStatus, 1)
      frames(1)
      w.a:_field_park(1, group)
    end
  end
  w.frames(1)
  repeats(w, w.envA, note("story.wait_choice", "Player 2"), 600, 1200)
end

-- A partner who resets there chooses nothing until this game is back at the save too, and the way back needs a free player
function T.a_pick_in_the_field_is_let_go_when_a_partner_goes_back_to_the_save()
  local w = duo()
  local CTX, stand = A.sGlobalScriptContext, mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  local pp = { back = P, stand = stand }
  w.a:_pst(1).ppark = pp
  local function turn()
    w.envA.mem.write32(CTX + 8, stand + 1); w.envA.mem.write8(A.sGlobalScriptContextStatus, 1)
    w.a:_field_park(1, { park = {} })
  end
  turn()
  assert(not pp.done and w.a:_field_parked(), "it waits for the partner's choice")
  w.a.must_reload = true
  turn()
  assert(pp.done and not w.a:_field_parked(), "it waits no more")
  assert(w.envA.mem.read8(A.sGlobalScriptContextStatus) == 0, "the scene runs on")
end

function T.the_first_through_a_door_is_told_again()
  local w = duo()
  w.a.pair.rules = { leash_tiles = 3 }
  F.place_player(w.envB, 1, 0, 8, 8, 1); w.frames(10)
  w.envA.mem.write8(A.sLockFieldControls, 0)
  w.a.wait = { g = 0, m = 9, lh = true, locked = false }
  w.frames(1)
  assert(w.a.wait and w.a.wait.locked, "held on the far side")
  local text = note("note.wait_through", "Player 2")
  repeats(w, w.envA, text, 600, 1200)
  F.place_player(w.envB, 0, 9, 12, 10, 1); w.frames(10)
  assert(not w.a.wait, "the partner arrived")
  local before = count(w.envA, text)
  w.frames(2500)
  assert(count(w.envA, text) == before, "nothing more is said")
end

-- The exec flags of a link battle: bits 0-3 player 0's controllers still running, 4-7 player 1's
local function battle(w, c, id)
  c.pair.state, c.pair.o = "battle", { id = id, duel = true, sid = 1 }
end
local function exec(env, v) env.mem.write32(A.gBattleControllerExecFlags, v) end
local function pair_frames(c, n) for _ = 1, n do c.pair:pump(false, false) end end

function T.a_partner_who_does_not_choose_is_named_after_a_minute()
  local w = duo()
  battle(w, w.a, 0); battle(w, w.b, 1)
  exec(w.envA, 0x20); exec(w.envB, 0x20) -- player 1's controller of battler 1 runs: they are choosing
  local text = note("note.wait_partner", "Player 2")
  pair_frames(w.a, 3590); pair_frames(w.b, 3590)
  assert(count(w.envA, text) == 0, "not before a minute")
  pair_frames(w.a, 20); pair_frames(w.b, 20)
  assert(count(w.envA, text) == 1, "the one who waits is told")
  assert(count(w.envB, note("note.wait_partner", "Player 1")) == 0, "never the one who is choosing")
  pair_frames(w.a, 3600)
  assert(count(w.envA, text) == 2, "again a minute later")
  exec(w.envA, 0); pair_frames(w.a, 1) -- they chose
  exec(w.envA, 0x20); pair_frames(w.a, 3590)
  assert(count(w.envA, text) == 2, "a new wait starts its own minute")
  exec(w.envA, 0x21); pair_frames(w.a, 4000) -- both are choosing
  assert(count(w.envA, text) == 2, "not while this game chooses too")
end

local ORD = mon.ORDERS
local function a_mon(pid, level, exp, hp)
  local key = pid ~ 7
  local sec = {}
  for i = 0, 11 do sec[i] = 0 end
  local g = ORD[pid % 24 + 1]:find("G") - 1
  sec[g * 3], sec[g * 3 + 1] = 25, exp
  local words = {}
  for i = 0, 11 do words[#words + 1] = string.pack("<I4", sec[i] ~ key) end
  local head = string.pack("<I4I4", pid, 7) .. string.rep("\255", 11) .. "\2" .. string.rep("\0", 12)
  return head .. table.concat(words) .. string.rep("\0", 4) .. string.char(level, 0) .. string.pack("<I2", hp) .. string.rep("\0", 12)
end
local function put(env, at, m) for i = 1, #m do env.mem.write8(at + i - 1, m:byte(i)) end end
-- A battle runs its own main callback: the field stub's is not there (loader.installed is false), as on the real games
local field_cb1 = setmetatable({}, { __mode = "k" })
local function in_battle(env, on)
  field_cb1[env] = field_cb1[env] or env.mem.read32(A.gMain)
  env.mem.write32(A.gMain, on and 0x08038001 or field_cb1[env])
  env.mem.write8(A.gMain + tune.GMAIN_INBATTLE, on and tune.INBATTLE_BIT or 0)
end

-- Together, with the boss cap (Lv. 15 with no badge): in A, one Pokemon of this level out against one rival
local function capped(effect, level)
  local w = duo()
  local env, c = w.envA, w.a
  c.pair.rules = { level_cap = "boss", level_cap_effect = effect }
  put(env, A.gPlayerParty, a_mon(11, level, 1000, 30))
  env.mem.write8(A.gPlayerPartyCount, 1)
  put(env, A.gEnemyParty, a_mon(99, 5, 100, 20))
  env.mem.write8(A.gBattlersCount, 2)
  env.mem.write8(A.gBattlerPositions, 0); env.mem.write8(A.gBattlerPositions + 1, 1)
  env.mem.write16(A.gBattlerPartyIndexes, 0)
  w.frames(16)
  assert(c.box:u8("CAP") == 15, "cap " .. c.box:u8("CAP"))
  in_battle(env, true); w.frames(16)
  return env, w.frames
end

local function gains(env, level) put(env, A.gPlayerParty, a_mon(11, level, 1100, 30)) end
local function beats_rival(env) put(env, A.gEnemyParty, a_mon(99, 5, 100, 0)) end

function T.the_cap_is_said_once_when_it_costs_exp()
  for effect, key in pairs({ half = "note.cap_half", quarter = "note.cap_quarter" }) do
    local env, frames = capped(effect, 16)
    assert(count(env, note(key, 15)) == 0, "nothing before EXP is earned")
    gains(env, 16); frames(16)
    assert(count(env, note(key, 15)) == 1, effect .. " said")
    in_battle(env, false); frames(16); in_battle(env, true); frames(16)
    beats_rival(env); frames(16)
    assert(count(env, note(key, 15)) == 1, "once in a session")
  end
end

function T.a_hard_cap_is_said_when_a_pokemon_at_it_earns_nothing()
  local env, frames = capped("hard", 15)
  beats_rival(env); frames(16)
  assert(count(env, note("note.cap_hard", 15)) == 1)
end

function T.a_hard_cap_is_said_when_a_pokemon_reaches_it()
  local env, frames = capped("hard", 14)
  gains(env, 15); frames(16)
  assert(count(env, note("note.cap_hard", 15)) == 1)
end

function T.nothing_is_said_under_the_cap()
  for _, effect in ipairs({ "half", "quarter", "hard" }) do
    local env, frames = capped(effect, 10)
    gains(env, 11); beats_rival(env); frames(16)
    for _, key in ipairs({ "note.cap_half", "note.cap_quarter", "note.cap_hard" }) do
      assert(count(env, note(key, 15)) == 0, key)
    end
  end
end

-- Both picked the same Pokemon of the team: the game throws out the later choice and shows that player's action menu again,
-- with nothing said. The controller commands of this player's battler: 18 action menu, 22 party screen, 34 its answer (the slot)
function T.a_choice_the_partner_took_first_says_so()
  local w = duo()
  local env = w.envA
  w.a.pair.state, w.a.pair.o = "battle", { id = 0, sid = 1 }
  local bufA, bufB = A.gBattleBufferA, A.gBattleBufferB
  put(env, A.gPlayerParty + 3 * mon.BYTES, a_mon(31, 20, 8000, 30))
  put(env, A.gPlayerParty + 3 * mon.BYTES + 8, string.char(0xC7, 0xCF, 0xBE, 0xC5, 0xC3, 0xCA, 0xFF)) -- "MUDKIP"
  local function cmd(c) env.mem.write8(bufA, c); w.a.pair:_switch_tick() end
  local function answer(slot) env.mem.write8(bufB, 34); env.mem.write8(bufB + 1, slot); w.a.pair:_switch_tick() end
  local text = note("note.switch_taken", "Player 2", "MUDKIP")

  cmd(18); cmd(22); answer(3); cmd(53) -- accepted: the game goes on to "Link standby..."
  cmd(18)
  assert(count(env, text) == 0, "nothing on a choice that was taken")
  cmd(22); answer(6); cmd(18) -- the player closed the party screen
  assert(count(env, text) == 0, "nothing on a cancelled screen, even with an earlier answer in the buffer")
  cmd(22); answer(3); cmd(18)
  assert(count(env, text) == 1, "the later choice is told why it was undone")
  cmd(18)
  assert(count(env, text) == 1, "once")
  cmd(22); answer(3); answer(6); cmd(56); cmd(18) -- the host's game overwrites its own answer before the menu comes back
  assert(count(env, text) == 2, "told on the host too")
  cmd(10); cmd(22); answer(3); cmd(18) -- a replacement after a faint: no action menu before the party screen
  assert(count(env, text) == 2, "not for a party screen that was not a switch from the menu")
end

-- The partner (battler 2 for player 0) choosing a replacement, or choosing to run: said once each time.
function T.what_the_partner_is_doing_is_said()
  local w = duo()
  local env = w.envA
  w.a.pair.state, w.a.pair.o = "battle", { id = 0, sid = 1, wild = true }
  local bufA, bufB = A.gBattleBufferA + 0x400, A.gBattleBufferB + 0x400
  -- its Pokemon is in the second slot of its half, both games know; gBattleMons is stale: only the battle's own game fills it in
  local slot = K.MULTI_PARTY_SIZE + 1
  local function hp(n) put(env, A.gPlayerParty + slot * mon.BYTES, a_mon(31, 20, 8000, n)) end
  local stale = A.gBattleMons + 2 * require("lib.pair").BM_BYTES + (K.BM_HP or 0x28)
  env.mem.write16(A.gBattlerPartyIndexes + 4, slot)
  local function cmd(c) env.mem.write8(bufA, c); w.a.pair:_partner_tick() end
  local function answer(action) env.mem.write8(bufB, 33); env.mem.write8(bufB + 1, action); w.a.pair:_partner_tick() end
  local choosing, ran = note("note.partner_choosing", "Player 2"), note("note.partner_ran", "Player 2")

  hp(40); env.mem.write16(stale, 0)
  cmd(18); answer(0); cmd(22)
  assert(count(env, choosing) == 0, "a switch from the menu is not a faint")
  hp(0); env.mem.write16(stale, 40)
  cmd(22); cmd(22)
  assert(count(env, choosing) == 1, "the replacement after a faint is said once")
  cmd(18); cmd(56); answer(3); cmd(56)
  assert(count(env, ran) == 1, "choosing Run is said once, with the empty command after the answer")
  w.a.pair.o.wild = false
  answer(0); answer(3)
  assert(count(env, ran) == 1, "not in a trainer battle, where nobody can run")
end

-- The partner's item, this player's team all down, and the wild one the partner caught: a line each, once.
function T.the_partners_item_is_named()
  local w = duo()
  local env = w.envA
  local pair = w.a.pair
  pair.state, pair.o, pair.base = "battle", { id = 0, sid = 1 }, 0
  pair.items_recv = 0
  local guide = require("lib.guide")
  local real = guide.item_name
  guide.item_name = function(_, id) return id == 13 and "POTION" or nil end
  local p = string.rep("00", K.MULTI_PARTY_SIZE * mon.BYTES)
  pair:on_iu({ t = "iu", s = 1, base = K.MULTI_PARTY_SIZE, p = p, it = 13 })
  pair:on_iu({ t = "iu", s = 1, base = K.MULTI_PARTY_SIZE, p = p })
  guide.item_name = real
  assert(count(env, note("note.partner_used", "Player 2", "POTION")) == 1)
end

function T.a_team_all_down_is_told_once_while_the_partner_stands()
  local w = duo()
  local env = w.envA
  local pair = w.a.pair
  pair.state, pair.o, pair.base = "battle", { id = 0, sid = 1 }, 0
  env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
  local text = note("note.all_down", "Player 2")
  put(env, A.gPlayerParty, a_mon(31, 20, 8000, 0))
  put(env, A.gPlayerParty + K.MULTI_PARTY_SIZE * mon.BYTES, a_mon(31, 20, 8000, 30))
  pair:_down_tick(); pair:_down_tick()
  assert(count(env, text) == 1, "once: " .. count(env, text))
  pair.down_said = false
  put(env, A.gPlayerParty + K.MULTI_PARTY_SIZE * mon.BYTES, a_mon(31, 20, 8000, 0))
  pair:_down_tick()
  assert(count(env, text) == 1, "not when both are down: the battle is over")
end

-- The partner's Pokémon this player sent out keeps it playing with its own three down: it commands that battler every turn (issue 32)
function T.who_commands_the_partners_pokemon_is_not_told_all_down()
  for id = 0, 1 do
    local w = duo()
    local env = w.envA
    local pair = w.a.pair
    local half, b = id * K.MULTI_PARTY_SIZE, 2 * id
    local theirs = K.MULTI_PARTY_SIZE - half
    pair.state, pair.o, pair.base = "battle", { id = id, sid = 1 }, half
    env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
    local text = note("note.all_down", "Player 2")
    put(env, A.gPlayerParty + half * mon.BYTES, a_mon(31, 20, 8000, 0))
    put(env, A.gPlayerParty + theirs * mon.BYTES, a_mon(31, 20, 8000, 30))
    put(env, A.gPlayerParty + (theirs + 1) * mon.BYTES, a_mon(31, 20, 8000, 30))
    env.mem.write16(A.gBattlerPartyIndexes + 2 * (2 - b), theirs)
    env.mem.write16(A.gBattlerPartyIndexes + 2 * b, theirs + 1)
    pair:_down_tick()
    assert(count(env, text) == 0, "seat " .. id .. " is told the partner fights on while it commands a Pokemon")
    put(env, A.gPlayerParty + (theirs + 1) * mon.BYTES, a_mon(31, 20, 8000, 0))
    pair:_down_tick(); pair:_down_tick()
    assert(count(env, text) == 1, "seat " .. id .. " told " .. count(env, text) .. " times once that one is down too")
  end
end

-- The party menu holds the party in battle order: a player's half then has other Pokémon in it, the partner's among them
function T.nobody_is_told_all_down_from_inside_the_party_menu()
  local w = duo()
  local env = w.envA
  local pair = w.a.pair
  pair.state, pair.o, pair.base = "battle", { id = 1, sid = 1 }, K.MULTI_PARTY_SIZE
  -- slots 0-5 in the menu: the partner's reserve just picked, B's own last one, the partner's lead; then B's fainted lead
  for i, hp in ipairs({ 30, 30, 30, 0 }) do put(env, A.gPlayerParty + (i - 1) * mon.BYTES, a_mon(31, 20, 8000, hp)) end
  env.mem.write16(A.gBattlerPartyIndexes + 4, 3)
  env.mem.write32(A.gMain + 4, A.BattleMainCB2 + 0x101) -- any screen but the battle
  pair:_down_tick()
  assert(count(env, note("note.all_down", "Player 2")) == 0 and not pair.down_said, "told while choosing")
end

-- The joined game: gBattleMons still holds an earlier battle's HP and never changes, the party does
function T.the_guest_is_told_all_down_whatever_its_gbattlemons_says()
  local w = duo()
  local env = w.envA
  local pair = w.a.pair
  pair.state, pair.o, pair.base = "battle", { id = 1, sid = 1 }, K.MULTI_PARTY_SIZE
  env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
  put(env, A.gPlayerParty, a_mon(31, 20, 8000, 30))
  put(env, A.gPlayerParty + K.MULTI_PARTY_SIZE * mon.BYTES, a_mon(31, 20, 8000, 12))
  env.mem.write16(A.gBattlerPartyIndexes + 4, K.MULTI_PARTY_SIZE) -- both games number the battlers' slots alike
  env.mem.write16(A.gBattleMons + 2 * require("lib.pair").BM_BYTES + (K.BM_HP or 0x28), 25)
  local text = note("note.all_down", "Player 2")
  pair:_down_tick()
  assert(count(env, text) == 0, "not while its last one stands")
  put(env, A.gPlayerParty + K.MULTI_PARTY_SIZE * mon.BYTES, a_mon(31, 20, 8000, 0))
  pair:_down_tick(); pair:_down_tick()
  assert(count(env, text) == 1, "told " .. count(env, text) .. " times")
end

-- The guest at the battle's start: its Pokemon are in slots 0-2 until the games trade parties, gBattleMons still empty
function T.the_guest_is_not_told_all_down_before_the_parties_are_traded()
  local w = duo()
  local env = w.envA
  local pair = w.a.pair
  pair.state, pair.o, pair.base = "battle", { id = 1, sid = 1 }, K.MULTI_PARTY_SIZE
  env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
  put(env, A.gPlayerParty, a_mon(31, 20, 8000, 30))
  env.mem.write16(A.gBattleMons + 2 * require("lib.pair").BM_BYTES + (K.BM_HP or 0x28), 0)
  pair:_down_tick()
  assert(count(env, note("note.all_down", "Player 2")) == 0 and not pair.down_said, "told before the battle began")
end

-- A partner's item use with entries that are no tables is ignored, not an error
function T.an_item_use_with_odd_entries_is_ignored()
  local w = duo()
  local pair = w.a.pair
  pair.state, pair.o, pair.base = "battle", { id = 0, sid = 1 }, 0
  pair.items_recv = 0
  local p = string.rep("00", K.MULTI_PARTY_SIZE * mon.BYTES)
  pair:on_iu({ t = "iu", s = 1, base = K.MULTI_PARTY_SIZE, p = p, st = { 1, "x" }, ip = { 1, "x" } })
  assert(pair.items_recv == 1)
end

function T.a_trainers_sight_is_told_once_per_stay()
  local w = duo()
  local env = w.envA
  local c = w.a
  local box = mailbox.new(env.mem)
  local text = note("note.trainer_together")
  env.mem.write8(A.sLockFieldControls, 0)
  c.real_gate = 1
  local n = box:u32("BLOCKED_COUNT")
  local function stop() n = n + 1; box:set_u32("BLOCKED_COUNT", n); c.frame = c.frame + Coop.NOTICE_EVERY; c:_stub_blocked({}) end
  local function walk(k) for _ = 1, k do c:_stub_blocked({}) end end
  box:set_u8("BLOCKED_KIND", 1); box:set_u32("BLOCKED_ARG", 0x520)
  stop(); stop(); stop()
  assert(count(env, text) == 1, "once while in sight: " .. count(env, text))
  walk(40); stop()
  assert(count(env, text) == 2, "again after leaving the sight")
  c.real_gate = 0; walk(1); c.real_gate = 1; stop()
  assert(count(env, text) == 3, "again after the partner was back")
end

-- A soft reset while parked: the script is gone without a release, and the next pick must park again
function T.a_park_whose_script_is_gone_is_forgotten()
  local w = duo()
  w.a:_pst(1).ppark = { back = P, stand = mailbox.ADDR + mailbox.OFF.UI_SCRIPT }
  w.envA.mem.write8(A.sGlobalScriptContextStatus, 2)
  w.a:_field_park(1, { park = {} })
  assert(not w.a:_pst(1).ppark, "forgotten")
end

return T
