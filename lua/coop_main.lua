-- SPDX-License-Identifier: GPL-3.0-or-later

-- Entry point for mGBA 0.10.5: Tools > Scripting > File > Load script... and pick this file.
-- Leaves a global variable `coop` to use from the Scripting console:
--   coop.host()                 creates a room and shows the code
--   coop.join("ABCD")           joins a room
--   coop.status()  coop.leave()  coop.install()  coop.portal_status()
-- Settings in case the server is not on this machine: coop.host("192.168.1.20", 7777).
-- Pick the ROM's data folder before anything requires a data module (lib/romselect.lua).
local romselect = require("lib.romselect")
local rom = romselect.select_and_route({
  checksum = function() return emu:checksum() end,
  game_code = function() return emu:getGameCode() end,
  mem = { read8 = function(a) return emu:read8(a) end },
})
-- A ROM outside data/roms.lua, or one recognised but not playable yet (a ROM hack known by name), gets
-- no client at all: the per-frame code reads and writes through the data of the ROM it was built for, which in another game
-- lands in that game's own memory (a stub written at another build's addresses crashes the game within seconds). Nothing is registered or written.
if not rom or not romselect.playable(rom) then
  local why = rom and (rom.title .. " is recognised but not playable yet")
    or "the ROM is not a supported one (the CRC32, game code or revision do not match)"
  local text = "Coop not started: " .. why .. ". Supported: " .. romselect.supported()
  console:createBuffer("Coop"):print(text .. "\n")
  console:log(text)
  coop = { status = function() console:log(text); return text end }
  return
end
local Coop = require("lib.coop")
local logline = require("lib.logline")

local buffer = console:createBuffer("Coop")
local mem = {
  read8 = function(a) return emu:read8(a) end,
  read16 = function(a) return emu:read16(a) end,
  read32 = function(a) return emu:read32(a) end,
  readRange = function(a, n) return emu:readRange(a, n) end,
  write8 = function(a, v) emu:write8(a, v) end,
  write16 = function(a, v) emu:write16(a, v) end,
  write32 = function(a, v) emu:write32(a, v) end,
}

local c = Coop.new({
  socket = function() return socket.tcp() end,
  again = socket.ERRORS.AGAIN,
  mem = mem,
  rom_write8 = function(offset, v) emu.memory.cart0:write8(offset, v) end,
  checksum = function() return emu:checksum() end,
  game_code = function() return emu:getGameCode() end,
  -- a notice is shown to the player (the buffer, and a "@@coop-notice " line: the only kind of line the portal puts on screen, so a
  -- stray console line never reaches the player); debug detail is a log line with the "@@coop-debug " prefix, which the portal only
  -- prints
  notify = function(text) buffer:print(text .. "\n"); console:log(logline.NOTICE_PREFIX .. text) end,
  log = function(text) console:log("@@coop-debug " .. text) end,
  -- UI3-lua: only the portal's own core sets the global coop_sync_file (portal/src/mgba_core.cpp); then a refusal, a loss or a failed load
  -- is a "@@coop-event {json}" line the portal turns into a dialog (portal.gd EVENT_CODES), not a notice. Bare mGBA, the bench: no event, the
  -- player reads the notice in the game's own console (Coop:event)
  event = type(coop_sync_file) == "function" and function(payload) console:log("@@coop-event " .. require("lib.json").encode(payload)) end or nil,
  -- the pair key of an online duo (docs/protocol.md "Pair key and meet"): a secret, on its own line that the portal takes and never logs
  pair = type(coop_sync_file) == "function" and function(payload) console:log("@@coop-pair " .. require("lib.json").encode(payload)) end or nil,
  -- the screen sync's presses (lib/screen.lua): added on the game's own read of the keys, released on the next frame
  keys = {
    get = function() return emu:getKeys() end,
    add = function(m) emu:addKeys(m) end,
    clear = function(m) emu:clearKeys(m) end,
  },
  -- joint checkpoints (lib/checkpoint.lua): a raw state, flags 0 (no screenshot, no battery save: the .sav stays the game's own).
  -- Through a buffer and Lua's own files: mGBA 0.10.5's saveStateFile maps a file it opened write-only, which Windows refuses
  -- (a zero-filled file and false), so the file functions cannot write a raw state there.
  state_save = function(path)
    local s = emu:saveStateBuffer(0)
    if type(s) ~= "string" or #s == 0 then return false end
    local f = io.open(path, "wb")
    if not f then return false end
    local ok = f:write(s) ~= nil
    ok = (f:flush() ~= nil) and ok -- out of the library's buffer before the close; the caller renames only after a true
    ok = f:close() and ok
    if ok and type(coop_sync_file) == "function" then ok = coop_sync_file(path) == true end -- the portal's fsync (portal/src/sync_file.c)
    return ok == true
  end,
  state_load = function(path)
    local f = io.open(path, "rb")
    if not f then return false end
    local s = f:read("a")
    f:close()
    if type(s) ~= "string" or #s == 0 then return false end
    -- the game counts its saves in RAM and the state holds the count of its own moment: the count of now is kept, or the next save
    -- is numbered under one the load left behind (CONTINUE gives that one back) or over it with its number (a cut then mixes both)
    local N = require("lib.names")
    local counter, sector = N("gSaveCounter"), N("gLastWrittenSector")
    local saves, last = emu:read32(counter), emu:read16(sector)
    if emu:loadStateBuffer(s, 0) ~= true then return false end
    if saves > 0 then -- 0 = nothing saved, or a game so new that it has not read its save yet: the state's own count is the better one
      emu:write32(counter, saves)
      emu:write16(sector, last)
    end
    return true
  end,
  -- the game as it is, kept in memory, and back to it: a checkpoint of another build that gives no sound game
  state_snapshot = function()
    local s = emu:saveStateBuffer(0)
    return type(s) == "string" and #s > 0 and s or nil
  end,
  state_restore = function(s) return emu:loadStateBuffer(s, 0) == true end,
  reg = function(name) return emu:readRegister(name) end, -- a CPU register ("pc", "lr", "sp", "cpsr")
  set_reg = function(name, v) return emu:writeRegister(name, v) end,
})

local STATUS_PREFIX = "@@coop-status "
local json = require("lib.json")
local last_status
local last_key
local status_seq = 0
local function emit_status(force)
  local room, host, connected = c.room and tostring(c.room) or "", c.is_host == true, c.sock ~= nil
  local in_room, partner, silent = c.in_room == true, c.partner_present == true, c.peer_silent == true
  local paused, reconnecting = c.seen ~= nil and c.synced ~= true, c.reconnect_at ~= nil
  local away, quiet = c.partner_away == true, c:partner_quiet()
  local waiting = c.screen ~= nil and c.screen.waiting == true
  local test = c:selftest_state()
  -- runs every frame: the JSON is built only when a field changed (it was a quarter of the client's remaining frame cost)
  local key = string.format("%s|%s|%s|%s|%s|%s|%s|%s|%d|%s|%d|%d|%d|%d|%d|%d|%s|%s|%s", room, host, connected, in_room, partner, silent, paused,
    reconnecting, c.rules_rev or 0, waiting, c.view_rev or 0, c.cp_rev or 0, c.x and c.x.rev or 0, c.ov_rev or 0, c.leash_rev or 0, c:watch_key(), away, quiet, test)
  -- a trio room: the room card and the battle picture; a duo room has neither, key and line as before
  local trio, battle, pick, rc
  if c.trio then
    trio, battle, pick = c:trio_view(), c:battle_view(), c:pick_view() -- pick: the trainer card, nil when closed
    if battle then battle.vk = c.view_key end -- the portal views the battle picture with this seat's secret
    rc = c:reserve_view() -- the reserve's command card: the choice it has to make, nil when none
    -- keyed, not a list: battle is nil outside a battle while the pick card is open, and a list with a hole does not encode
    key = key .. "|" .. json.encode({ trio = trio, battle = battle, pick = pick, rc = rc })
  end
  if key == last_key and not force then return end
  last_key = key
  -- the spoiler log does not ride the line (the console cuts a line at 4095 bytes): chunk lines first, the portal puts them together
  local view, log_lines = c:status_settings()
  for _, l in ipairs(log_lines or {}) do console:log(l) end
  local s = json.encode({
    v = 1, room = room, host = host, connected = connected, in_room = in_room, partner = partner, silent = silent, away = away, quiet = quiet,
    paused = paused, reconnecting = reconnecting, waiting = waiting, settings = view,
    invite = c.view and c.view.invite, hint = c.view and c.view.hint, saves = c:saves_view(), x = c:x_view(),
    trio = trio, battle = battle, pick = pick, rc = rc, al = c:alone_view(), ov = c:ov_view(), leash = c:leash_view(), watch = c:watch_view(), screen = c:screen_view(), selftest = test,
  })
  if force or s ~= last_status then
    last_status = s
    -- the line can pass the console's 4095 bytes (the OBS icons alone are ~2 KB): then it goes out as numbered pieces (lib/logline.lua)
    status_seq = status_seq + 1
    for _, l in ipairs(logline.lines(STATUS_PREFIX .. s, status_seq)) do console:log(l) end
  end
end

callbacks:add("frame", function() if c:on_frame() ~= false then emit_status() end end)
callbacks:add("keysRead", function() c:on_keys_read() end)
callbacks:add("shutdown", function() c:uninstall(); c:disconnect() end)

coop = {
  host = function(addr, port, n) return c:host(addr, port, n) end, -- n = 3: a trio room
  join = function(code, addr, port, was, sk) return c:join(code, addr, port, was, sk) end,
  remove = function(seat) return c:remove(seat) end, -- the host of an online room: "Remove ... from the game"
  switch = function(code, addr, port) return c:switch(code, addr, port) end, -- live, from this device's own room to the host's
  leave = function() c:leave() end,
  pick_join = function() return c:pick_join() end, -- X on the trainer card
  pick_leave = function() return c:pick_leave() end, -- Circle on it
  -- The reserve's command card answers (a table: lib/coop_reserve.lua Coop:reserve_choose); a fighter's
  -- "Go on without them" for the dropped reserve's seat
  reserve_choose = function(choice) return c:reserve_choose(choice) end,
  reserve_go_on = function(seat) return c:reserve_go_on(seat) end,
  gate = function(on) c:gate_reconnects(on) end, -- the portal: reconnect only to a host it has seen answer (Coop:gate_reconnects)
  reach = function(ok) c:reach(ok) end,
  install = function() return c:install() end,
  uninstall = function() c:uninstall() end,
  status = function() local s = c:status(); console:log(s); return s end,
  perf = function() -- the portal's performance overlay, once a second: the last relay round trip (frames, -1 = none yet)
    local rtt = c:ping_now()
    console:log("@@coop-perf " .. json.encode({ rtt = rtt or -1 }))
  end,
  extras = function(o) c:set_extras(o) end, -- the portal's extras: { hp, pr, st, ob, rg, ff, fs } (Coop:set_extras)
  away = function(on) return c:away(on) end, -- the app went to the background (true) or came back (false)
  watch_stop = function() c:watch_stop() end, -- the portal's watch panel was closed
  screen_stop = function() c:screen_stop() end, -- "Stop" on "… is watching your screen": no picture until the next battle
  panel = function(on) c:set_panel(on) end, -- a portal panel of this seat's is open (true) or closed: it needs its own view
  own_language = function(on) c:set_own_language(on == true) end, -- "Each player in their own language" (off by default)
  shown = function(on) c:set_shown(on) end, -- this seat's game is on screen (true) or not (false: it draws no ghosts)
  one_view = function(on) c:set_one_view(on) end, -- the session is in One view (true) or not: the leash's screen box needs it
  signal = function(i) return c:send_signal(i) end, -- a quick signal to the partner (index 1-5 of lib/hud.lua SIGNALS)
  portal_status = function() emit_status(true) end, -- the portal asks for the status line again
  pair_battle = function(a, b) return c:pair_battle(a, b) end, -- pair battle against trainers a and b
  duel = function(format) return c:duel(format) end, -- the Final Duel against the partner: 1 single, 2 double
  -- joint checkpoints: root = this ROM's folder, ending in "/" (the portal makes it)
  checkpoints = function(root, opts) c:checkpoints(root, opts) end,
  -- save both games in slot k (1-3); load a checkpoint (both games; alone, the solo autosave). A refusal is told on screen.
  cp_save = function(k) local ok, why = c:cp_save(k); if not ok then c:cp_refused("save", why) end; return ok end,
  cp_save_solo = function() local ok, why = c:cp_save_solo(); if not ok then c:cp_refused("save", why) end; return ok end, -- "Save now" alone
  cp_load = function(id) local ok, why = c:cp_load(id); if not ok then c:cp_refused("load", why) end; return ok end,
  cp_answer = function(yes) return c:cp_answer(yes) end, -- host: the answer to the guest's load request
  cp_who = function(yes, q) return c:cp_who(yes == true, q) end, -- the player's answer to "Is this <name>?" (the status line's saves.who)
  cp_back = function(p) local ok, why = c:cp_back(p); if not ok then c:cp_refused("back", why) end; return ok end, -- the player asks to go back to the saves of an older pair (the status line's saves.backs)
  cp_prefer = function(id) c:cp_prefer_id(id) end,       -- a save picked before entering (the Local screen)
  go_partner = function() return c:go_partner() end,      -- The Menu's "Go to my partner" (a warp to the partner's tile)
  -- TXT1 (lib/gamebox.lua): the texts in the game's own message box. textbox(on): the setting (the portal's Settings; bare mGBA: type
  -- coop.textbox(true) in the scripting console, for this session); box(text): a notice of the portal's, in the box when it is on
  -- and the player free soon, else back as a plain log line (the portal's panel)
  textbox = function(on) c:textbox(on == true) end,
  box = function(text) if type(text) == "string" and text ~= "" then c:to_box(text) end end,
  -- the portal's build and ROM (docs/protocol.md): { build = the export's number, rom = the ROM file's sha1 }
  build_info = function(t) require("lib.build").set_info(t) end,
  client = c, -- to inspect from the console
}
-- Helpers for manual testing.
local A = require("data.symbols").addr
local CHARS = {}
for i = 0, 9 do CHARS[0xA1 + i] = string.char(48 + i) end
for i = 0, 25 do CHARS[0xBB + i] = string.char(65 + i); CHARS[0xD5 + i] = string.char(97 + i) end

coop.getflag = function(id)
  local raw = c.save:flags_raw()
  return raw and ((raw:byte(id // 8 + 1) >> (id % 8)) & 1) or nil
end
coop.setflag = function(id) return c.save:write_flag(id, 1) end
coop.pointers = function()
  local s = string.format("SaveBlock1 0x%08X  SaveBlock2 0x%08X", emu:read32(A.gSaveBlock1Ptr), emu:read32(A.gSaveBlock2Ptr))
  console:log(s)
  return s
end
coop.name = function()
  local p, out = emu:read32(A.gSaveBlock2Ptr), {}
  for i = 0, 7 do
    local b = emu:read8(p + i)
    if b == 0xFF then break end
    out[#out + 1] = CHARS[b] or "?"
  end
  local s = table.concat(out)
  console:log(s)
  return s
end
coop.ramcheck = function()
  local K = require("data.symbols").const
  local mb, from = require("lib.mailbox"), K.FREE_EWRAM
  local skip, skip_end = K.RAMCHECK_SKIP or 0, K.RAMCHECK_SKIP_END or 0
  for a = from, 0x0203FFFF do
    if (a < mb.ADDR or a >= mb.ADDR + mb.SIZE) and (a < skip or a >= skip_end) and emu:read8(a) ~= 0 then
      local s = string.format("Free EWRAM OCCUPIED at 0x%08X (value 0x%02X)", a, emu:read8(a))
      console:log(s)
      return s
    end
  end
  local s = string.format("EWRAM 0x%08X-0x0203FFFF zero except the mailbox", from)
  if skip_end > skip then s = s .. string.format(" and the game's slot 0x%08X-0x%08X", skip, skip_end - 1) end
  console:log(s)
  return s
end

buffer:print("Coop ready. In the Scripting console: coop.host()  or  coop.join(\"CODE\")\n")
