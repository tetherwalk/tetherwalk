-- SPDX-License-Identifier: GPL-3.0-or-later

-- The entry script (lua/coop_main.lua) is loaded with a fake mGBA and exposes the console calls.
local F = require("test.fake")
local T = {}

local function entry(portal)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local logs, printed, frame_cb = {}, {}, nil
  local saved = { console = console, emu = emu, callbacks = callbacks, socket = socket, coop = coop, sync = coop_sync_file }
  coop_sync_file = portal and function() return true end or nil
  console = {
    createBuffer = function() return { print = function(_, t) printed[#printed + 1] = t end } end,
    log = function(_, t) logs[#logs + 1] = t end,
    error = function() end,
  }
  emu = {
    read8 = function(_, a) return env.mem.read8(a) end, read16 = function(_, a) return env.mem.read16(a) end,
    read32 = function(_, a) return env.mem.read32(a) end, readRange = function(_, a, n) return env.mem.readRange(a, n) end,
    write8 = function(_, a, v) env.mem.write8(a, v) end, write16 = function(_, a, v) env.mem.write16(a, v) end,
    write32 = function(_, a, v) env.mem.write32(a, v) end,
    checksum = function() return env.checksum() end, getGameCode = function() return env.game_code() end,
    memory = { cart0 = { write8 = function(_, off, v) env.rom_write8(off, v) end } },
  }
  callbacks = { add = function(_, ev, fn) if ev == "frame" then frame_cb = fn end end }
  socket = { ERRORS = { AGAIN = "again" }, tcp = function() error("not used without a server") end }
  local ok, err = pcall(dofile, (arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or ".") .. "/../coop_main.lua")
  local c = coop
  local ok2, err2 = pcall(function()
  assert(ok, err)
  assert(frame_cb, "it must register the frame callback")
  assert(c.status():find("no room"))
  -- UI3-lua: only the portal's core (it sets coop_sync_file) turns refusals into "@@coop-event" lines; bare mGBA keeps the notices
  assert((c.client.env.event ~= nil) == (portal == true), "the event channel follows the portal")
  if portal then
    c.client:event("lost_no_save", { fail = false }, "note.cp_lost_nosave")
    local last = logs[#logs]
    assert(last:find("^@@coop%-event ") and require("lib.json").decode(last:sub(14)).code == "lost_no_save", last)
    assert(#printed == 0 or not printed[#printed]:find("shared save"), "no notice beside the event")
  else
    c.client:event("lost_no_save", { fail = false }, "note.cp_lost_nosave")
    assert(printed[#printed]:find("shared save", 1, true) and not logs[#logs]:find("@@coop-event", 1, true), printed[#printed])
  end
  -- a notice is a "@@coop-notice " line (the only kind the portal puts on screen) beside the game's own box; debug text is a "@@coop-debug " line
  c.client.env.notify("Your partner joined.")
  assert(logs[#logs] == "@@coop-notice Your partner joined." and printed[#printed] == "Your partner joined.\n", logs[#logs])
  c.client.env.log("hello")
  assert(logs[#logs] == "@@coop-debug hello")
  frame_cb()
  frame_cb()
  -- the portal's status channel: one line on the first frame, none while nothing changes, one on request
  local lines = {}
  for _, l in ipairs(logs) do if l:find("^@@coop%-status ") then lines[#lines + 1] = l end end
  assert(#lines == 1, "one status line, got " .. #lines)
  local st = require("lib.json").decode(lines[1]:sub(15))
  assert(st.v == 1 and st.room == "" and st.in_room == false and st.partner == false and st.paused == false, lines[1])
  c.client.room, c.client.in_room, c.client.partner_present = "ABCD", true, true
  frame_cb()
  assert(#logs > 0 and logs[#logs]:find('"room":"ABCD"') and logs[#logs]:find('"partner":true'), logs[#logs])
  -- a partner that goes quiet changes the line once, and a steady session sends none: a minute of frames
  local before = #logs
  for _ = 1, 3600 do c.client.last_peer = c.client.frame; frame_cb() end
  local sent = 0
  for i = before + 1, #logs do if logs[i]:find("^@@coop%-status ") then sent = sent + 1 end end
  assert(sent == 0, "status lines in a quiet minute: " .. sent)
  c.client.partner_quiet = function() return true end
  frame_cb()
  assert(logs[#logs]:find('"quiet":true', 1, true), logs[#logs])
  c.client.partner_quiet = nil
  c.client.room, c.client.in_room, c.client.partner_present = nil, false, false
  frame_cb()
  -- a trio room with the pick card open outside a battle: battle is nil beside the card, and the status still goes out
  do
    local cl = c.client
    cl.trio_view = function() return { you = 0, seats = {} } end
    cl.battle_view = function() return nil end
    cl.pick_view = function() return { phase = "open", queue = {}, hold = { 0 } } end
    cl.trio = true
    local ok3, err3 = pcall(c.portal_status) -- the status line alone (a trio's frame needs its peers)
    cl.trio, cl.trio_view, cl.battle_view, cl.pick_view = nil, nil, nil, nil
    assert(ok3, err3)
    assert(logs[#logs]:find('"pick":{', 1, true), logs[#logs])
  end
  local n = #logs
  c.portal_status()
  assert(#logs == n + 1 and logs[#logs]:find("^@@coop%-status "))
  -- a status line past the core's 4095-byte cut goes out as numbered pieces the portal puts back together, never as one line that would be cut
  do
    local L = require("lib.logline")
    local before = #logs
    local saved_view = c.client.view
    c.client.view = { hint = { who = string.rep("ab ", 3000), kind = "x" } }
    c.client.view_rev = (c.client.view_rev or 0) + 1
    c.portal_status()
    local pieces = {}
    for i = before + 1, #logs do
      assert(#logs[i] <= 4095, "a console line over the core's limit: " .. #logs[i])
      if logs[i]:find("^@@coop%-part ") then pieces[#pieces + 1] = logs[i] end
    end
    assert(#pieces >= 3, "a long status goes out in pieces, got " .. #pieces)
    local whole = assert(L.join(pieces))
    assert(whole:find("^@@coop%-status {") and require("lib.json").decode(whole:sub(15)).hint.kind == "x")
    c.client.view = saved_view
  end
  assert(c.getflag(2151) == 0)
  assert(c.setflag(2151) and c.getflag(2151) == 1)
  assert(c.pointers():find("SaveBlock1 0x02025000"))
  assert(c.ramcheck():find("zero"))
  env.mem.write8(0x02024000, 0xBB); env.mem.write8(0x02024001, 0xD6); env.mem.write8(0x02024002, 0xA2); env.mem.write8(0x02024003, 0xFF)
  assert(c.name() == "Ab1")
  assert(c.install(), "with the right ROM and the game in the overworld, it installs")
  assert(c.status():find("patch active"))
  c.uninstall()
  assert(c.status():find("patch NOT active"))
  end)
  console, emu, callbacks, socket, coop = saved.console, saved.emu, saved.callbacks, saved.socket, saved.coop
  coop_sync_file = saved.sync
  assert(ok2, err2)
end

function T.entry_loads_and_helpers_work() entry(false) end
function T.entry_with_a_portal_logs_events() entry(true) end

return T
