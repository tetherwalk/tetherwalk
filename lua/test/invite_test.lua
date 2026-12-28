-- SPDX-License-Identifier: GPL-3.0-or-later

-- The story invitation and the partner indicator (lib/invite.lua, Coop's invite_* and _view_tick)
local F = require("test.fake")
local Coop = require("lib.coop")
local invite = require("lib.invite")
local trade = require("lib.trade")
local mailbox = require("lib.mailbox")
local T = {}

local function geo()
  local env = F.rom_env()
  F.game_boot(env, 1, 0, 5, 5, 1, 0)
  F.world(env, { 0, 9, 12, 8 })
  return invite.new(env.mem), env
end

function T.zone_names_come_from_the_rom_in_title_case()
  local g = geo()
  assert(g:zone({ group = 0, map = 18, x = 3, y = 3 }) == "Route 103")
  assert(g:zone({ group = 1, map = 0, x = 3, y = 3 }, { group = 0, map = 9, x = 12, y = 8 }) == "Littleroot Town", "indoors: the town's")
  assert(g:zone({ group = 5, map = 5, x = 0, y = 0 }) == "", "no such map: no name")
  assert(invite.title("MT. CHIMNEY") == "Mt. Chimney" and invite.title("S.S. TIDAL") == "S.S. Tidal")
  assert(invite.title("VILLA RA\195\141Z") == "Villa Ra\195\173z" and invite.title("\195\145U\195\145O") == "\195\145u\195\177o", "UTF-8 capitals lowercased, the first kept")
  assert(invite.title("TATE&LIZA") == "Tate&Liza" and invite.title("SAN \195\137LAN") == "San \195\137lan")
  assert(trade.untext(trade.text("POKé CENTER") .. "\255junk") == "POKé CENTER")
end

-- A new game's house: the escape warp is still all zero (map 0:0, Petalburg City in the ROM), so it is no anchor and the house
-- names its own place (the "ask" question once said "(Petalburg City)" there)
function T.a_new_games_zero_escape_warp_is_no_anchor()
  local env = F.rom_env()
  F.game_boot(env, 1, 0, 5, 5, 1, 0)
  F.world(env, { 0, 0, 0, 0 })
  local m = env.mem
  local groups = m.read32(invite.MAP_GROUPS)
  m.write32(groups, m.read32(groups + 9 * 4)) -- an outdoor map 0:0, as in the ROM
  local g = invite.new(m)
  local pos = { group = 1, map = 0, x = 5, y = 5 }
  local a = g:anchor(pos, 0x02025000)
  assert(a == nil, "zero escape warp: no anchor")
  assert(g:zone(pos, a) == "Littleroot Town", "the house's own place")
end

function T.directions_are_sixteen_clockwise_from_up()
  assert(invite.dir16(0, -1) == 0 and invite.dir16(1, 0) == 4 and invite.dir16(0, 1) == 8 and invite.dir16(-1, 0) == 12)
  assert(invite.dir16(1, -1) == 2 and invite.dir16(0, 0) == nil)
end

function T.same_map_and_connected_maps_use_tiles()
  local g = geo()
  local me = { group = 0, map = 9, x = 10, y = 10 }
  local h = g:hint(me, nil, { group = 0, map = 9, x = 17, y = 6 }, nil)
  assert(h.seen and h.dir, "7 right and 4 up is still on the screen")
  h = g:hint(me, nil, { group = 0, map = 9, x = 10, y = 16 }, nil)
  assert(not h.seen and h.dir == 8 and h.zone == "Littleroot Town", "6 down: off the screen, straight down")
  -- Route 101 lies north of Littleroot: its (10,18) is 2 tiles above Littleroot's (10,0)
  h = g:hint({ group = 0, map = 9, x = 10, y = 2 }, nil, { group = 0, map = 16, x = 10, y = 18 }, nil)
  assert(h.seen and h.dir == 0 and h.zone == "Route 101", "across the map border, 4 tiles up: on the screen")
end

function T.other_maps_use_the_region_map_and_indoor_maps_their_door()
  local g, env = geo()
  local me = { group = 0, map = 9, x = 10, y = 10 }
  local h = g:hint(me, nil, { group = 0, map = 18, x = 30, y = 10 }, nil)
  assert(not h.seen and h.zone == "Route 103" and h.dir == 2, "Route 103 is up and to the right of Littleroot: " .. tostring(h.dir))
  -- the partner in a house of this town: the arrow points at the house's door (the escape warp they sent)
  h = g:hint(me, nil, { group = 1, map = 0, x = 5, y = 5 }, { group = 0, map = 9, x = 16, y = 10 })
  assert(not h.seen and h.dir == 4 and h.zone == "Littleroot Town", "the door, to the right")
  -- this player inside the house, the partner outside: from the door this player went in by
  local a = g:anchor({ group = 1, map = 0, x = 5, y = 5 }, 0x02025000)
  assert(a and a.group == 0 and a.map == 9 and a.x == 12 and a.y == 8, "the escape warp is the anchor")
  h = g:hint({ group = 1, map = 0, x = 5, y = 5 }, a, { group = 0, map = 9, x = 12, y = 2 }, nil)
  assert(not h.seen and h.dir == 0)
  assert(g:anchor({ group = 0, map = 9, x = 1, y = 1 }, 0x02025000) == nil, "an outdoor map is its own place")
  assert(env)
end

-- two clients in the fake world: A (host) and B (guest) in Littleroot, far apart
local function pair(bx, by)
  local relay = F.relay()
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, 0, 9, 11, 1, 2, 0); F.world(envA)
  F.game_boot(envB, 0, 9, bx or 4, by or 18, 1, 1); F.world(envB)
  envA.socket, envB.socket = relay.socket, relay.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  local w = { envA = envA, envB = envB, a = a, b = b }
  function w.frames(n)
    for _ = 1, n do
      relay.pump(a.sock or { poll = function() end }, b.sock or { poll = function() end })
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(a:host("127.0.0.1")); w.frames(1)
  assert(b:join(a.room, "127.0.0.1")); w.frames(6)
  return w
end

local function block(w, n, ptr)
  local box = mailbox.new(w.envA.mem)
  box:set_u32("BLOCKED_ARG", ptr or 0x081E811F); box:set_u8("BLOCKED_KIND", 2); box:set_u32("BLOCKED_COUNT", n)
  w.frames(4)
end

-- A stop by the together rule says where the partner is, when that is another named place
function T.the_together_stop_says_where_the_partner_is()
  local strings = require("lib.strings")
  local w = pair()
  local a, pos = w.a, w.a.save:position()
  local far = { group = 0, map = 18, x = 3, y = 3 } -- Route 103
  local function stop(kind, n)
    a.last_notice = -1e9
    local box = mailbox.new(w.envA.mem)
    box:set_u32("BLOCKED_ARG", 0x081E811F); box:set_u8("BLOCKED_KIND", kind); box:set_u32("BLOCKED_COUNT", n)
    a:_stub_blocked(pos)
    return w.envA.notices[#w.envA.notices]
  end
  a.remote = far
  local text = stop(2, 1)
  assert(text == strings.get("note.together_at"):format("Player 2", "Route 103"), text)
  text = stop(1, 2)
  assert(text == strings.get("note.trainer_at"):format("Player 2", "Route 103"), text)
  a.last_notice = -1e9
  a:_moment_hit(pos, 0x081E811F, nil)
  assert(w.envA.notices[#w.envA.notices] == strings.get("note.together_at"):format("Player 2", "Route 103"), "a held story warp")
  a.remote = { group = 0, map = 9, x = 4, y = 18 } -- far, in the same place
  assert(stop(2, 3) == strings.get("note.together_on"))
  assert(stop(1, 4) == strings.get("note.trainer_together"))
  a.remote = { group = 5, map = 5, x = 0, y = 0 } -- a place with no name
  assert(stop(2, 5) == strings.get("note.together_on"))
  a.remote, a.partner_present = far, false -- not connected
  assert(stop(2, 6) == strings.get("note.together_on"))
end

function T.a_stopped_story_moment_invites_the_partner_once()
  local w = pair()
  local logs = {}
  w.envA.log = function(t) logs[#logs + 1] = t end
  block(w, 1)
  assert(w.a.view.invite and w.a.view.invite.out and w.a.view.invite.who == "Player 2", "A waits for Player 2")
  local i = w.b.view.invite
  assert(i and not i.out and i.who == "Player 1" and i.zone == "Littleroot Town" and not i.go, "B is invited to Littleroot Town")
  assert(w.b.view.hint == nil, "the indicator waits for Go (\"invite\" mode)")
  local s = w.b.invite_in.s
  block(w, 2) -- A steps on the same trigger again: no new invitation
  block(w, 3)
  assert(w.b.invite_in.s == s, "one invitation per moment")
  local n = 0
  for _, l in ipairs(logs) do if l:find("story invitation sent") then n = n + 1 end end
  assert(n == 1, "sent once, not " .. n)
  -- Go: B's indicator shows Player 1 in Littleroot Town, up and to the right of B
  assert(w.b:invite_answer(true)); w.frames(2)
  local h = w.b.view.hint
  assert(h and h.who == "Player 1" and h.zone == "Littleroot Town" and h.dir == 1, "hint " .. tostring(h and h.dir))
  -- B walks near: A is on B's screen, the indicator hides
  F.place_player(w.envB, 0, 9, 10, 4, 2); w.frames(4)
  assert(w.b.view.hint == nil and w.b.view.invite, "on the screen: no indicator, the invitation is still on")
  -- a story scene starts in A (both together): the invitation is over on both sides
  F.scene_start(w.envA, 0x081E811F); w.frames(4)
  assert(w.a.view.invite == nil and w.b.view.invite == nil, "the scene started: cleared")
  block(w, 4) -- a new attempt after it was cleared: a new invitation
  assert(w.b.invite_in and w.b.invite_in.s ~= s, "refreshed on a new attempt")
end

function T.walking_away_or_later_clears_the_invitation()
  local w = pair()
  block(w, 1)
  assert(w.b.invite_in)
  F.place_player(w.envA, 0, 9, 11, 9, 1); w.frames(4) -- 8 tiles from the moment
  assert(w.a.invite_out == nil and w.b.invite_in == nil, "walking away clears both")
  assert(w.envB.notices[#w.envB.notices]:find("Player 1 walked away"), w.envB.notices[#w.envB.notices])
  assert(w.envA.notices[#w.envA.notices]:find("You walked away"))
  F.place_player(w.envA, 0, 9, 11, 1, 2); w.frames(2)
  block(w, 2)
  assert(w.b.invite_in and w.a.invite_out)
  assert(w.b:invite_answer(false)); w.frames(3)
  assert(w.a.invite_out == nil and w.b.invite_in == nil, "Later clears both")
  assert(w.envA.notices[#w.envA.notices]:find("Player 2 can't come now"))
end

-- Each player stopped at a story moment of their own (two doors): both only read "Waiting for...", so both are told once
function T.two_moments_at_once_tell_both_players_to_meet()
  local w = pair()
  local text = require("lib.strings").get("note.invite_crossed")
  local function told(env, who)
    local n = 0
    for _, t in ipairs(env.notices) do if t == text:format(who) then n = n + 1 end end
    return n
  end
  block(w, 1); w.frames(4)
  assert(told(w.envA, "Player 2") == 0 and told(w.envB, "Player 1") == 0, "one waiting: nothing is crossed")
  w.b:_invite_send(w.b.save:position(), 0x081E8200); w.frames(200)
  assert(w.a.invite_out and w.a.invite_in and w.b.invite_out and w.b.invite_in, "both wait")
  assert(told(w.envA, "Player 2") == 1, "A is told once, not " .. told(w.envA, "Player 2"))
  assert(told(w.envB, "Player 1") == 1, "B is told once, not " .. told(w.envB, "Player 1"))
end

-- ...and in two places with names of their own, each notice says where the other one waits
function T.two_moments_in_two_places_name_the_place()
  local w = pair()
  local text = require("lib.strings").get("note.invite_crossed_at")
  F.place_player(w.envB, 0, 18, 10, 11, 1); w.frames(4)
  block(w, 1); w.frames(4)
  w.b:_invite_send(w.b.save:position(), 0x081E8200); w.frames(200)
  local a, b = table.concat(w.envA.notices, "|"), table.concat(w.envB.notices, "|")
  assert(a:find(text:format("Player 2", "Route 103"), 1, true), a)
  assert(b:find(text:format("Player 1", "Littleroot Town"), 1, true), b)
end

function T.the_indicator_modes()
  local w = pair()
  w.b:set_hint_mode("always"); w.frames(2)
  assert(w.b.view.hint and w.b.view.hint.zone == "Littleroot Town", "always: whenever the partner is off the screen")
  assert(not w.b:set_hint_mode("sometimes") and w.b.hint_mode == "always")
  w.b:set_hint_mode("never"); block(w, 1); w.b:invite_answer(true); w.frames(2)
  assert(w.b.view.hint == nil and w.b.view.invite, "never: no indicator, the invitation still comes")
  w.a:set_hint_mode("invite"); w.frames(1)
  assert(w.a.view.hint and w.a.view.hint.who == "Player 2", "the inviter sees where the partner is while waiting")
end

function T.no_invitation_alone_or_in_individual()
  local w = pair()
  w.a.pair.rules = { free_mode = true }
  w.frames(2)
  block(w, 1)
  assert(w.a.invite_out == nil and w.b.invite_in == nil, "individual: nothing is blocked, nobody is invited")
end

-- The group count is the record's own. The FireRed family has 43 groups (Emerald's 34 left groups 34-42 unseen: Radical
-- Red's map 40.0), read from the generated tweaks (rr41, the vanilla FireRed rows) or MAP_GROUP_COUNT; no data: 34
local function groups_of(tweaks_file, consts)
  local saved = { package.loaded["lib.invite"], package.loaded["data.tweaks"], package.loaded["data.symbols"] }
  local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
  package.loaded["lib.invite"] = nil
  package.loaded["data.tweaks"] = tweaks_file and dofile(here .. "/../data/" .. tweaks_file .. "/tweaks.lua") or nil
  if consts then
    local real = require("data.symbols")
    package.loaded["data.symbols"] = { addr = real.addr, const = setmetatable(consts, { __index = real.const }) }
  end
  local ok, inv = pcall(require, "lib.invite")
  package.loaded["lib.invite"], package.loaded["data.tweaks"], package.loaded["data.symbols"] = saved[1], saved[2], saved[3]
  assert(ok, inv)
  return inv
end

function T.the_group_count_is_the_records_own()
  assert(groups_of(nil).GROUPS == 34, "Emerald: 34")
  for _, id in ipairs({ "rr41", "bpre", "bpge" }) do
    assert(groups_of(id).GROUPS == 43, id .. " reads its measured group count")
  end
  assert(groups_of("rr41", { MAP_GROUP_COUNT = 57 }).GROUPS == 57, "a MAP_GROUP_COUNT const wins")
end

-- a map in group 40 (Radical Red's 40.0) has a header on a 43-group record and none on Emerald's count
function T.a_map_in_group_40_is_seen_on_the_firered_family()
  local follow = require("lib.follow")
  local env = F.rom_env()
  local m = env.mem
  F.world(env, { 0, 9, 12, 8 })
  m.write32(invite.MAP_GROUPS + 40 * 4, 0x08F20000)
  m.write32(0x08F20000, 0x08F21000)
  local saved = invite.GROUPS
  invite.GROUPS = 34
  assert(follow.header(m, 40, 0) == nil, "Emerald's count: group 40 is out of range")
  invite.GROUPS = groups_of("rr41").GROUPS
  assert(follow.header(m, 40, 0) == 0x08F21000, "rr41: group 40 resolves")
  invite.GROUPS = saved
end

-- the seat's secret (the relay's `vk`, what a battle picture is asked for with) is not the text the hint line is compared with
function T.walking_does_not_overwrite_the_seats_secret()
  local relay = F.relay()
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, 0, 9, 10, 10, 1, 0); F.game_boot(envB, 0, 9, 14, 10, 2, 1)
  envA.socket, envB.socket = relay.socket, relay.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  local function frames(n)
    for _ = 1, n do
      relay.pump(a.sock or { poll = function() end }, b.sock or { poll = function() end })
      a:on_frame(); F.stub_frame(envA); b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(a:host("127.0.0.1")); frames(1)
  assert(b:join(a.room, "127.0.0.1")); frames(30)
  assert(a.view_rev > 0 and b.view_rev > 0, "the hint line was worked out")
  assert(a.view_key == "k0" and b.view_key == "k1", tostring(a.view_key) .. " / " .. tostring(b.view_key))
end

return T
