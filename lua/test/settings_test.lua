-- SPDX-License-Identifier: GPL-3.0-or-later

-- Who decides the settings (docs/settings.md, "Who decides"): the host's shared values are in force in both games, the guest
-- can only ask (request "rq", answer "ra"), personal settings stay personal.
local F = require("test.fake")
local Coop = require("lib.coop")
local json = require("lib.json")
local policy = require("lib.flagpolicy")
local rules = require("lib.rules")
local syms = require("data.symbols")
local K = syms.const
local challenge = require("lib.challenge")
local T = {}

local function setup()
  local relay = F.relay()
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, 0, 9, 10, 10, 1, 0)
  F.game_boot(envB, 0, 9, 12, 10, 2, 1)
  envA.mem.write8(syms.addr.sGlobalScriptContextStatus, 2)
  envB.mem.write8(syms.addr.sGlobalScriptContextStatus, 2)
  envA.socket, envB.socket = relay.socket, relay.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  local w = { relay = relay, a = a, b = b }
  function w.frames(n)
    for _ = 1, n do
      relay.pump(a.sock or { poll = function() end }, b.sock or { poll = function() end })
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(a:host("127.0.0.1"))
  w.frames(1)
  assert(b:join(a.room, "127.0.0.1"))
  w.frames(5)
  assert(a.partner_present and b.partner_present)
  return w
end

-- a newcomer's text is never skipped, so the shared boxes wait for both players by default
function T.the_dialogue_default_is_wait_for_both()
  assert(rules.defaults.dialogue == "both", rules.defaults.dialogue)
  assert(rules.merge({}).dialogue == "both")
  assert(rules.valid("dialogue", "either") and rules.valid("dialogue", "both"))
end

function T.shared_and_personal_keys()
  assert(rules.is_shared("capture") and rules.is_shared("free_mode") and rules.is_shared("final_duel_first_double"))
  assert(not rules.is_shared("conv_heal") and not rules.is_shared("cheat_flee") and not rules.is_shared("nonsense"))
  local r = rules.over({ capture = "free", conv_pc = true }, rules.merge({ capture = "one", conv_pc = false }))
  assert(r.capture == "one" and r.conv_pc == true, "the host's shared value in, the player's own personal one kept")
  assert(rules.merge({ friendly_fire = false }).friendly_fire == false, "false is a value, not a missing one")
end

function T.the_hosts_values_are_in_force_in_both_games()
  local w = setup()
  w.b.pair.rules = { capture = "free", exp = "original" } -- the guest's own preferences
  w.a:set_rule("capture", "one")
  w.a:set_rule("exp", "half")
  w.frames(5)
  assert(w.a:_rules().capture == "one" and w.b:_rules().capture == "one", "the host's capture rule in both")
  assert(w.b:_rules().exp == "half" and w.b.pair.host_rules.exp == "half", "also what a battle starts from")
  assert(rules.over(w.b.pair.rules, w.b.pair.host_rules).capture == "one")
  assert(w.b.pair.rules.capture == "free", "the guest's own preference is kept for when they play alone")
  local v = w.b:settings_view()
  assert(v.guest and v.shared.capture == "one" and #v.mine == 0 and #w.a:settings_view().reqs == 0)
  assert(not w.a:settings_view().guest)
  w.b:leave()
  w.frames(5)
  assert(w.b:_rules().capture == "free", "out of the room, the guest's own settings apply again")
end

function T.a_request_is_accepted()
  local w = setup()
  assert(w.b:request_rule("capture", "one"))
  assert(w.b:_rules().capture == "free", "asking changes nothing")
  w.frames(5)
  assert(w.b:_rules().capture == "free" and w.a:_rules().capture == "free", "still pending")
  assert(#w.b:settings_view().mine == 1 and w.b.mine[1].k == "capture" and w.b.mine[1].v == "one")
  local reqs = w.a:settings_view().reqs
  assert(#reqs == 1 and reqs[1].k == "capture" and reqs[1].v == "one")
  assert(json.decode(json.encode(w.a:settings_view())).reqs[1].v == "one", "it goes through the status line")
  assert(w.a:answer_request(reqs[1].id, true))
  w.frames(5)
  assert(w.a:_rules().capture == "one" and w.b:_rules().capture == "one", "accepted: applied in both games")
  assert(#w.b.mine == 0 and #w.a.reqs == 0)
  assert(w.b.answer.ok == true and w.b.answer.k == "capture" and w.b.answer.n == 1, "the guest is told")
end

function T.a_request_is_rejected()
  local w = setup()
  assert(w.b:request_rule("exp", "half"))
  w.frames(5)
  assert(w.a:answer_request(w.a.reqs[1].id, false))
  w.frames(5)
  assert(w.a:_rules().exp == "original" and w.b:_rules().exp == "original", "rejected: nothing changes")
  assert(#w.b.mine == 0 and #w.a.reqs == 0)
  assert(w.b.answer.ok == false and w.b.answer.k == "exp", "the guest is told")
  assert(not w.a:answer_request(99, true), "no such request")
end

function T.requests_are_one_per_setting_and_can_be_withdrawn()
  local w = setup()
  assert(w.b:request_rule("capture", "one") and w.b:request_rule("exp", "half"))
  w.frames(3)
  assert(#w.a.reqs == 2)
  assert(w.b:request_rule("capture", "free"), "asking for the value in force withdraws the request")
  w.frames(3)
  assert(#w.a.reqs == 1 and w.a.reqs[1].k == "exp" and #w.b.mine == 1)
  w.a:set_rule("exp", "half") -- the host does it by hand: nothing left to decide
  w.frames(3)
  assert(#w.a.reqs == 0 and #w.b.mine == 0 and w.b.answer.ok == true)
end

function T.only_a_guest_in_a_room_asks_and_only_for_shared_settings()
  local w = setup()
  assert(not w.b:request_rule("conv_heal", true), "personal: the guest changes it themselves")
  assert(not w.b:request_rule("capture", 3) and not w.b:request_rule("nonsense", true), "wrong type or unknown")
  assert(not w.a:request_rule("capture", "one"), "the host does not ask")
  local lone = Coop.new(F.rom_env())
  assert(not lone:request_rule("capture", "one"), "nobody to ask when playing alone")
  w.b:send({ t = "rq", id = 5, k = "conv_heal", v = true }) -- a client that does not follow the rules
  w.frames(3)
  assert(#w.a.reqs == 0, "the host ignores a request for a personal setting")
end

function T.personal_settings_stay_personal()
  local w = setup()
  w.b:set_rule("conv_repel", true)
  w.b:set_rule("conv_heal_cooldown", 10)
  w.frames(5)
  assert(w.b:_rules().conv_repel and not w.a:_rules().conv_repel, "the guest's convenience is the guest's alone")
  w.a:set_rule("conv_pc", true)
  w.frames(5)
  assert(w.a:_rules().conv_pc and not w.b:_rules().conv_pc and w.b:_rules().conv_heal_cooldown == 10)
  assert(#w.a.reqs == 0 and #w.b.mine == 0, "nothing was asked")
end

function T.requests_do_not_outlive_the_pair()
  local w = setup()
  assert(w.b:request_rule("capture", "one"))
  w.frames(3)
  assert(#w.a.reqs == 1)
  w.b:leave()
  w.frames(5)
  assert(#w.a.reqs == 0 and #w.b.mine == 0)
end

function T.shared_changes_reach_the_status_counter()
  local w = setup()
  local rev = w.b.rules_rev
  w.a:set_rule("legendaries", "thrower")
  w.frames(5)
  assert(w.b.rules_rev > rev, "the guest's status line follows the host's change")
  assert(policy.legend_shared == true)
  policy.legend_shared = false
end

-- The fixed rules made settings: only their values pass, numbers on their grid
function T.rule_values_are_validated()
  assert(rules.merge(nil).last_mon_turns == false and rules.merge(nil).final_duel == true, "no table: the defaults, true and false ones")
  local r = rules.merge({ per_player = 2, together_tiles = 0, prize_split = 70.0, items = "wild_only", pair_flee = "both", seen = "shared" })
  assert(r.per_player == 2 and r.together_tiles == 0 and r.prize_split == 70 and math.type(r.prize_split) == "integer")
  assert(r.items == "wild_only" and r.pair_flee == "both" and r.seen == "shared")
  r = rules.merge({ per_player = 4, together_tiles = -1, prize_split = 55, items = "no", pair_flee = "never", seen = 1, capture = "x" })
  assert(r.per_player == 3 and r.together_tiles == 6 and r.prize_split == 50 and r.items == "yes" and r.pair_flee == "anyone"
    and r.seen == "viewer" and r.capture == "free", "a value outside the setting's list or grid is the default")
  assert(rules.valid("prize_split", 100) and not rules.valid("prize_split", 110) and not rules.valid("per_player", 2.5))
  assert(not rules.valid("nonsense", 1) and rules.valid("friendly_fire", false))
  assert(rules.encode(rules.merge(nil)) == 16) -- KS: last_mon_turns is off by default (bit 4)
  assert(rules.encode(rules.merge({ friendly_fire = false, last_mon_turns = true })) == 8 and rules.encode(rules.merge({ last_mon_turns = true })) == 0)
  assert(rules.encode(rules.merge({ pair_flee = "both" })) == 48 and rules.encode({ cheat_flee = true }) == 4)
end

function T.a_request_needs_one_of_the_values()
  local w = setup()
  assert(not w.b:request_rule("per_player", 6) and not w.b:request_rule("prize_split", 45))
  assert(w.b:request_rule("prize_split", 60))
  w.frames(3)
  assert(#w.a:settings_view().reqs == 1)
  assert(not w.a:set_rule("together_tiles", 13) and w.a:set_rule("together_tiles", 2))
end

-- The "together" radius is the host's: the gate (story, one-time trainers, wild 2v2) follows it in both games
function T.together_radius_follows_the_host()
  local w = setup() -- A at x 10, B at x 12: two tiles apart
  w.frames(3)
  assert(w.a.real_gate == 0 and w.b.real_gate == 0)
  w.a:set_rule("together_tiles", 1)
  w.frames(5)
  assert(w.a.real_gate == 1 and w.b.real_gate == 1, "one tile: too far in both games")
  F.place_player(w.b.env, 0, 9, 40, 30, 1)
  w.a:set_rule("together_tiles", 0)
  w.frames(5)
  assert(w.a.real_gate == 0 and w.b.real_gate == 0, "0: the same map is enough")
end

-- seen "shared": what one Pokédex saw, the other gets in its three copies; "viewer" sends nothing
function T.pokedex_seen_is_shared()
  local w = setup()
  local SB1, SB2 = 0x02025000, 0x02024000
  w.a.env.mem.write8(SB2 + 0x5C + 3, 0x05) -- national #25 and #27 seen in A
  w.frames(45)
  assert(w.b.env.mem.read8(SB2 + 0x5C + 3) == 0, "viewer: nothing shared")
  w.a:set_rule("seen", "shared")
  w.b.env.mem.write8(SB2 + 0x5C + 0, 0x80) -- #8 seen in B
  w.frames(65)
  for _, at in ipairs({ SB2 + 0x5C, SB1 + 0x988, SB1 + 0x3B24 }) do
    assert(w.b.env.mem.read8(at + 3) == 0x05 and w.a.env.mem.read8(at + 0) == 0x80, string.format("%x", at))
  end
end

-- The rule-lock: before the game starts a Challenge rule changes as any other; after it, both players must consent
local function started(w)
  for _, c in ipairs({ w.a, w.b }) do
    c.screen.where = "game"
    F.set_flag(c.env, K.FLAG_SYS_POKEMON_GET)
  end
  w.frames(10)
end

function T.locked_rules_change_freely_before_the_start()
  local w = setup()
  assert(w.a:set_rule("permadeath", true))
  w.frames(5)
  assert(w.a:_rules().permadeath and w.b:_rules().permadeath and challenge.modified(w.a.save) == 0, "no mark before the start")
end

function T.the_hosts_change_of_a_locked_rule_needs_the_guest()
  local w = setup()
  started(w)
  local ok = w.a:set_rule("permadeath", true)
  assert(not ok and not w.a:_rules().permadeath, "not applied yet")
  assert(w.a.refused.k == "permadeath" and w.a.refused.v == false, "the portal puts its own value back")
  w.frames(5)
  local reqs = w.b:settings_view().reqs
  assert(#reqs == 1 and reqs[1].k == "permadeath" and reqs[1].v == true and reqs[1].lock == true, "the guest sees it in the request box")
  assert(not w.b:_rules().permadeath and #w.a:settings_view().mine == 1)
  assert(w.b:answer_request(reqs[1].id, true))
  w.frames(5)
  assert(w.a:_rules().permadeath and w.b:_rules().permadeath, "accepted: in force in both games")
  assert(#w.b.reqs == 0 and #w.a.mine == 0)
  assert(challenge.modified(w.a.save) == 1 and challenge.modified(w.b.save) == 1, "both saves are marked modified")
  assert(w.a:settings_view().modified == 1 and w.b:settings_view().modified == 1)
  assert(w.a.refused.v == true and w.a.refused.k == "permadeath", "the host's portal takes the new value")
end

-- a profile sends several locked rules in one frame; the status line names every refusal, so the host's portal puts each back
function T.a_profiles_locked_rules_are_each_put_back()
  local w = setup()
  started(w)
  local n0 = w.a.refused and w.a.refused.n or 0
  for _, k in ipairs({ "permadeath", "first_encounter", "dupes_clause" }) do assert(not w.a:set_rule(k, true)) end
  local log = w.a:settings_view().refused.log
  local seen = {}
  for _, e in ipairs(log) do if e.n > n0 then seen[#seen + 1] = e.k .. "=" .. tostring(e.v) end end
  assert(table.concat(seen, ",") == "permadeath=false,first_encounter=false,dupes_clause=false", table.concat(seen, ","))
  w.frames(5)
  assert(#w.b:settings_view().reqs == 1 and #w.b:settings_view().reqs[1].items == 3, "the guest is asked once, for the three rules")
end

-- NIGHT-avisos: a profile applied mid-game with the partner here is ONE request that lists the rules, accepted or refused as a whole
function T.a_profile_is_one_request_accepted_as_a_whole()
  local w = setup()
  started(w)
  for _, k in ipairs({ "permadeath", "first_encounter", "dupes_clause" }) do assert(not w.a:set_rule(k, true)) end
  w.frames(5)
  local reqs = w.b:settings_view().reqs
  assert(#reqs == 1 and reqs[1].lock == true and #reqs[1].items == 3, "one request, three rules")
  assert(#w.a:settings_view().mine == 1 and #w.a:settings_view().mine[1].items == 3)
  assert(not w.b:_rules().permadeath, "nothing applied before the answer")
  assert(w.b:answer_request(reqs[1].id, true))
  w.frames(5)
  for _, k in ipairs({ "permadeath", "first_encounter", "dupes_clause" }) do
    assert(w.a:_rules()[k] and w.b:_rules()[k], k .. " in force in both games")
  end
  assert(challenge.modified(w.a.save) == 3 and challenge.modified(w.b.save) == 3, "each rule counts in the save")
  assert(#w.b.reqs == 0 and #w.a.mine == 0)
  local seen = {}
  for _, e in ipairs(w.a.refused.log) do if e.v == true then seen[e.k] = true end end
  assert(seen.permadeath and seen.first_encounter and seen.dupes_clause, "the host's portal takes every new value")
end

function T.a_profile_refused_as_a_whole_changes_nothing()
  local w = setup()
  started(w)
  for _, k in ipairs({ "permadeath", "first_encounter", "dupes_clause" }) do assert(not w.a:set_rule(k, true)) end
  w.frames(5)
  assert(w.b:answer_request(w.b.reqs[1].id, false))
  w.frames(5)
  for _, k in ipairs({ "permadeath", "first_encounter", "dupes_clause" }) do
    assert(not w.a:_rules()[k] and not w.b:_rules()[k], k .. " unchanged")
  end
  assert(challenge.modified(w.a.save) == 0 and #w.a.mine == 0 and #w.b.reqs == 0)
end

function T.asks_in_different_frames_are_separate_requests()
  local w = setup()
  started(w)
  assert(not w.a:set_rule("permadeath", true))
  w.frames(3)
  assert(not w.a:set_rule("lives", 5))
  w.frames(5)
  assert(#w.b:settings_view().reqs == 2 and w.b.reqs[1].items == nil and w.b.reqs[2].items == nil)
end

-- a change the client's own table refuses (a cheat with cheat mode off) is in the refusal log too, so the portal does not keep it
function T.a_rule_the_client_refuses_goes_back_to_the_portal()
  local w = setup()
  w.a._portal = function() return true end
  local n0 = w.a.refused and w.a.refused.n or 0
  assert(not w.a:set_rule("cheat_candies", true), "cheat mode is off")
  local r = w.a:settings_view().refused
  assert(r and r.n == n0 + 1 and r.k == "cheat_candies" and r.v == false and r.log[#r.log].k == "cheat_candies", "named for the portal")
end

function T.the_guest_can_reject_the_hosts_change()
  local w = setup()
  started(w)
  w.a:set_rule("soul_link", true)
  w.frames(5)
  assert(w.b:answer_request(w.b.reqs[1].id, false))
  w.frames(5)
  assert(not w.a:_rules().soul_link and not w.b:_rules().soul_link and challenge.modified(w.a.save) == 0 and challenge.modified(w.b.save) == 0)
  assert(#w.a.mine == 0 and #w.b.reqs == 0)
end

function T.the_guests_request_for_a_locked_rule_is_both_consents()
  local w = setup()
  started(w)
  assert(w.b:request_rule("lives", 5))
  w.frames(5)
  assert(w.a:answer_request(w.a.reqs[1].id, true))
  w.frames(5)
  assert(w.a:_rules().lives == 5 and w.b:_rules().lives == 5, "one accept from the host applies it")
  assert(challenge.modified(w.a.save) == 1 and challenge.modified(w.b.save) == 1)
end

function T.a_locked_rule_waits_for_the_partner_to_be_here()
  local w = setup()
  started(w)
  w.b:leave()
  w.frames(5)
  local ok, why = w.a:set_rule("permadeath", true)
  assert(not ok and why == require("lib.strings").get(Coop.LOCK_AWAY) and not w.a:_rules().permadeath)
  assert(w.a:set_rule("capture", "one"), "the other rules are not locked")
end

function T.playing_alone_needs_no_consent_but_marks_the_save()
  local lone = Coop.new(F.rom_env())
  F.game_boot(lone.env, 0, 9, 10, 10, 1, 0)
  lone.screen.where = "game"
  F.set_flag(lone.env, K.FLAG_SYS_POKEMON_GET)
  assert(lone:set_rule("first_encounter", true) and lone:_rules().first_encounter)
  assert(challenge.modified(lone.save) == 1)
  assert(lone:set_rule("first_encounter", true) and challenge.modified(lone.save) == 1, "the same value is no change")
end

function T.the_mark_ignores_an_old_saves_leftovers()
  local lone = Coop.new(F.rom_env())
  F.game_boot(lone.env, 0, 9, 10, 10, 1, 0)
  local at = lone.save:sb1() + K.SB1_UNUSED + challenge.MOD_OFF
  lone.env.mem.write8(at + 2, 7) -- a count without the magic
  assert(challenge.modified(lone.save) == 0)
end

function T.the_siblings_default_is_same_gender_and_mixed_is_a_valid_shared_value()
  assert(rules.defaults.siblings == "same" and rules.merge({}).siblings == "same")
  assert(rules.valid("siblings", "same") and rules.valid("siblings", "mixed") and not rules.valid("siblings", "other"))
  assert(rules.is_shared("siblings"), "the host decides")
  assert(rules.merge({ siblings = "mixed" }).siblings == "mixed" and rules.merge({ siblings = "x" }).siblings == "same")
end

-- The partner resets and starts a new game again: the boy/girl they confirmed in the intro they threw away no longer holds
-- this game's choice. A Continue keeps it: that gender is the one in their save.
function T.a_partner_new_intro_drops_the_gender_of_the_one_before()
  local w = setup()
  w.frames(10)
  local function says(msg) w.b:send(msg); w.frames(3) end
  says({ t = "ts", s = "pre" }); says({ t = "ts", s = "speech" }); says({ t = "ig", g = 1 })
  assert(w.a.screen.gender_peer == 1)
  says({ t = "ts", s = "named" }); says({ t = "ts", s = "game" })
  says({ t = "ts", s = "pre" }); says({ t = "ts", s = "game" }) -- a reset and Continue
  assert(w.a.screen.gender_peer == 1, "their save holds it")
  says({ t = "ts", s = "pre" })
  assert(w.a.screen.gender_peer == 1, "at the title: nothing new chosen yet")
  says({ t = "ts", s = "speech" })
  assert(w.a.screen.gender_peer == nil, "their new intro: they choose again")
  says({ t = "ig", g = 0 }); says({ t = "ts", s = "named" })
  assert(w.a.screen.gender_peer == 0)
end

return T
