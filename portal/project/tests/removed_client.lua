-- SPDX-License-Identifier: GPL-3.0-or-later

-- The removed player's mod (portal/remove-player.test.mjs runs it): the relay says `error removed`, the app runs coop.leave()
-- (screens/game_flow.gd _removed_by_host), the relay closes. Nothing is joined or connected again, and the only thing said is the
-- one event the app turns into its dialog. Argument: the repository's lua folder.
package.path = arg[1] .. "/?.lua;" .. package.path
local F = require("test.fake")
local Coop = require("lib.coop")
local json = require("lib.json")

local function run(app_leaves)
  local relay = F.relay()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local made, sent, events, notes = 0, {}, {}, {}
  local real = relay.handle
  relay.handle = function(s, msg)
    sent[#sent + 1] = msg.t
    real(s, msg)
  end
  env.socket = function() made = made + 1; return relay.socket() end
  env.notify = function(text) notes[#notes + 1] = text end
  env.event = function(ev) events[#events + 1] = ev.code end
  local c = Coop.new(env)
  local function frames(n)
    for _ = 1, n do
      if c.sock then c.sock:poll() end
      c:on_frame(); F.stub_frame(env)
    end
  end
  assert(c:host("127.0.0.1"))
  frames(2)
  assert(c.in_room, "in the room")
  local before_made, before_sent, before_events, before_notes = made, #sent, #events, #notes
  local s = c.sock
  s.inbox[#s.inbox + 1] = json.encode({ t = "error", code = "removed" }) .. "\n"
  frames(1)
  if app_leaves then c:leave() else c:disconnect("lost", "test") end -- else the relay's close finds it still in the room
  frames(Coop.RECONNECT_EVERY * 4)
  local after = {}
  for i = before_sent + 1, #sent do after[#after + 1] = sent[i] end
  local said = {}
  for i = before_events + 1, #events do said[#said + 1] = events[i] end
  return made - before_made, table.concat(after, ","), table.concat(said, ","), table.concat(notes, "|", before_notes + 1)
end

local made, after, said, notes = run(true)
assert(made == 0, "no new connection: " .. made)
assert(not after:find("join") and not after:find("create"), "nothing asked again: " .. after)
assert(said == "server_refused", "one event, no lost_server: " .. said)
assert(notes == require("lib.strings").get("note.left_room"), "only the note of having left: " .. notes)
-- the check can fail: without the app's leave the same mod goes back to the room
made, after = run(false)
assert(made > 0 and after:find("join"), "control: " .. made .. " " .. after)
print("removed_client ok")
