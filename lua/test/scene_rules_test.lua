-- SPDX-License-Identifier: GPL-3.0-or-later

-- The dialogue mode is the same in both games also when the host's rule table is sparse (no setting ever touched): the
-- defaults fill it on both sides, so nobody waits for a press the other game never asks for.
local F = require("test.fake")
local T = {}

local function pair(host_rules)
  local relay = F.relay()
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, 0, 9, 10, 10, 1, 0)
  F.game_boot(envB, 0, 9, 12, 10, 1, 1)
  envA.socket, envB.socket = relay.socket, relay.socket
  local Coop = require("lib.coop")
  local a, b = Coop.new(envA), Coop.new(envB)
  a._run_tick, b._run_tick = function() end, function() end
  a.pair.rules = host_rules
  local function frames(n)
    for _ = 1, n do
      relay.pump(a.sock or { poll = function() end }, b.sock or { poll = function() end })
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(a:host("127.0.0.1")); frames(1)
  assert(b:join(a.room, "127.0.0.1")); frames(20)
  assert(a.partner_present and b.partner_present)
  a:_scene_tick(); b:_scene_tick()
  return a.screen, b.screen, a, b
end

function T.a_host_that_never_changed_a_setting_plays_the_guests_mode()
  local def = require("lib.rules").defaults.dialogue
  for _, r in ipairs({ false, {} }) do
    local a, b = pair(r or nil)
    assert(a.mode == def and b.mode == def, ("host %s, guest %s, default %s"):format(a.mode, b.mode, def))
    assert(a.conflict == b.conflict and a.mixed == b.mixed, "the other scene rules too")
  end
end

function T.the_hosts_choice_counts_in_both()
  local a, b = pair({ dialogue = "either", answer_conflict = "host" })
  assert(a.mode == "either" and b.mode == "either", a.mode .. " " .. b.mode)
  assert(a.conflict == "host" and b.conflict == "host")
end

-- A Pokémon that gained a level is looked at for its evolution once the trainer's script ends. Until then the boxes that follow the battle
-- are shared like the ones before it: a game that counted as busy read them alone, and the partner waited for presses never sent.
function T.the_talk_after_a_battle_is_shared_while_an_evolution_waits()
  local sa, _, a = pair()
  assert(sa.together, "both here")
  a.pair.state = "battle"; a:_scene_tick()
  assert(not sa.together, "in the battle nothing is shared")
  a.pair.state, a.pair.evolving = "evolve", nil; a:_scene_tick()
  assert(sa.together, "the battle is over: the script's boxes are both players'")
  a.pair.evolving = "in"; a:_scene_tick()
  assert(not sa.together, "the evolution itself is this game's")
end

-- The script's text goes on as soon as the game is back on the field, while the pair still waits for the partner's party, heals
-- or hands over a catch
function T.the_talk_right_after_a_battle_is_shared_while_the_pair_settles()
  local sa, _, a = pair()
  for _, st in ipairs({ "merge", "heal", "give", "done" }) do
    a.pair.state = st; a:_scene_tick()
    assert(sa.together, "shared in the pair state " .. st)
  end
end

local function shared_scene(a) a.scene = { state = "shared", sid = 1 } end

-- A warp inside a shared scene: one game is on the new map before the other's position says so
function T.a_shared_scene_stays_shared_when_the_positions_part()
  local sa, _, a = pair()
  a.real_gate = 1; a:_scene_tick()
  assert(not sa.together, "apart and no scene: each their own")
  shared_scene(a); a:_scene_tick()
  assert(sa.together, "both run the script: its boxes are both players'")
end

-- The pause asked after a short drop cannot open while the script runs: it holds nothing
function T.a_session_waiting_to_open_does_not_stop_the_sharing()
  local sa, _, a = pair()
  a.trade.s = { role = "W", y = { open = true } }; a:_scene_tick()
  assert(sa.together, "nothing of ours is on screen")
  a.trade.s = { role = "W", y = {} }; a:_scene_tick()
  assert(not sa.together, "our own text is up")
end

-- A box passed while the partner was away never reaches them: once back they are told, and neither game waits again in this script
function T.a_box_passed_while_the_partner_was_away_ends_the_sharing()
  local sa, _, a = pair()
  local sent, send = {}, a.send
  a.send = function(self, m) sent[#sent + 1] = m.t; return send(self, m) end
  local running, wait = true, nil
  sa.scene_tick = function(sc, _, together) -- the screen's part, without a game behind it
    sc.together, sc.was_running, sc.ran_shared = together, running, running
    if sc.last and not wait then sc.passed[sc.last.key] = true end
    sc.last = wait
  end
  shared_scene(a)
  wait = { key = "k1" }; a:_scene_tick()
  a.partner_present, wait = false, nil; a:_scene_tick() -- read alone
  assert(#sent == 0 or sent[#sent] ~= "te", "nobody to tell yet")
  a.partner_present, wait = true, { key = "k2" }; a:_scene_tick()
  assert(sent[#sent] == "te", "they hear it")
  a:_scene_tick()
  assert(not sa.together, "and this game no longer waits for them")
  running, wait = false, nil; a:_scene_tick(); a:_scene_tick()
  running = true; a:_scene_tick()
  assert(sa.together, "the next script is shared again")
end

-- The partner drops while this player's answer waits for theirs: the answer is not lost with what was the partner's
function T.a_press_given_before_the_partner_dropped_is_kept()
  local sa, _, a = pair()
  sa.mine = { key = "k", r = 0, n = 0 }
  a:_handle({ t = "peer_left" })
  assert(sa.mine and sa.mine.key == "k", "the player's own press survives the drop (screen.lua _both lets it through)")
end

-- Inside one client entry a rules table is walked once (lib/rules.lua enter); a write is still seen: outside an entry at once,
-- inside one after touch()
function T.a_rule_written_in_place_is_seen()
  local rules = require("lib.rules")
  local t = { dialogue = "either" }
  assert(rules.view(t).dialogue == "either")
  t.dialogue = "both"
  assert(rules.view(t).dialogue == "both", "outside an entry every call compares")
  rules.enter()
  assert(rules.view(t).dialogue == "both")
  t.dialogue = "either"; rules.touch()
  assert(rules.view(t).dialogue == "either", "touch() inside an entry")
  t.dialogue = "both"
  rules.enter()
  assert(rules.view(t).dialogue == "both", "the next entry compares again")
  rules.leave()
end

return T
