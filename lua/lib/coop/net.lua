-- SPDX-License-Identifier: GPL-3.0-or-later

-- The connection of the coop client: socket, framing, reconnects, the relay's room (host / join / leave), the hello and the
-- position broadcast. The Coop class is created in coop/common.lua; this module adds the methods.
local framing = require("lib.framing")
local mailbox = require("lib.mailbox")
local loader = require("lib.loader")
local pair = require("lib.pair")
local C = require("lib.coop.common")
local say, M, Coop = C.say, C.M, C.Coop

-- The notice for a failed install (loader.install's reason is for the log): a ROM the mod does not know, the game not on the map
-- yet, or anything else (it tries again by itself)
local function patch_note(err)
  err = tostring(err)
  if err:find("supported", 1, true) or err:find("recognised", 1, true) or err:find("another ROM", 1, true) then return "note.patch_unsupported" end
  if err:find("overworld", 1, true) then return "note.patch_overworld" end
  return "note.patch_fail"
end

-- Closes a socket for good. mGBA 0.10.5's close() closes the descriptor but keeps its number, and the socket's finaliser
-- closes that number again when the Lua collector frees the object. By then the number usually belongs to the connection made after
-- it (or to a file the emulator opened), which dies at whatever frame the collector chose: after a reconnect the room flapped (the
-- partner saw "left" and "joined" again). After the close, a bind that cannot succeed (192.0.2.1 is never this
-- machine's) makes mGBA set the number to "none", so the finaliser has nothing to close: the portal's SOCKET_CLOSE_FIX does the same
-- for every script (a second time is harmless). A host without the inner `_s` object only gets the close.
local function close_socket(s)
  pcall(s.close, s)
  local raw = type(s) == "table" and rawget(s, "_s") or nil
  if raw ~= nil then pcall(function() raw:open("192.0.2.1", 0) end) end
end

-- ---- network --------------------------------------------------------------------------------------------------

--- kind: "lost" (the connection dropped) or "left" (this player left the room) for the notice, detail for the log
---@param kind? string "lost" or "left"
---@param detail? any
function Coop:disconnect(kind, detail)
  if self.sock then
    local s = self.sock
    self.sock = nil
    close_socket(s)
  end
  local was = self.in_room
  self.outq = ""
  self.ping_at = nil
  self.in_room, self.partner_present, self.remote, self.room = false, false, nil, nil
  self.peer_hi, self.peer_bad, self.peer_bn, self.peer_dg, self.peer_bbad = nil, nil, nil, nil, nil
  if self.trio then self:_trio_lost() end -- what each seat was is kept for the rejoin
  if self.link then
    self.reconnect_at = self.frame + M.RECONNECT_EVERY -- back to the room by itself
  else
    self.host_rules, self.reqs, self.mine, self.lock_batch = nil, {}, {}, nil -- out of the room for good: this player's own settings apply again
    self.trio, self.peers, self.seat = false, nil, nil
    -- a join still on its way (no "joined" yet) that lost its socket tries again by itself, like a dropped room (the
    -- fresh socket of a rejoin reported a network error before the server answered and the player stayed out, told nothing)
    if self.joining then self.reconnect_at = self.frame + M.RECONNECT_EVERY end
  end
  self.framer = framing.new()
  if kind then self:dbg("disconnected (" .. kind .. "): " .. tostring(detail)) end
  if kind and was then
    if kind == "left" then self:notify(say("note.left_room")) else self:event("lost_server", nil, "note.lost_server") end
  elseif kind and self.joining then self:notify(say("note.join_retry")) end
  self:_pair_lost("lost the connection to the server")
end

--- Lines go to an output queue: a non-blocking send can take only part of it (or nothing, AGAIN); the rest goes on the
--- next frames, so a line is never cut. Any other send error is a real disconnect.
---@param msg table the message; its type goes in msg.t
---@return boolean false when there is no connection or the send failed
function Coop:send(msg)
  if not self.sock then return false end
  if self.trio then msg = self:_trio_out(msg) end -- who it goes to (lib/peers.lua M.CLASSES)
  self.outq = self.outq .. framing.encode(msg)
  return self:_flush()
end

--- Sends as much of the output queue as the socket takes.
---@return boolean false when the connection was lost
function Coop:_flush()
  while self.sock and #self.outq > 0 do
    local n, err = self.sock:send(self.outq)
    if n == true then n = #self.outq end
    if not n then
      if err == self.env.again then return true end
      self:disconnect("lost", err)
      return false
    end
    if n <= 0 then return true end
    self.outq = self.outq:sub(n + 1)
  end
  return self.sock ~= nil
end

--- Opens the connection to the relay, closing any previous one.
---@param addr? string host (default 127.0.0.1)
---@param port? integer port (default M.DEFAULT_PORT)
---@return boolean ok
---@return string? err
function Coop:connect(addr, port)
  self:disconnect()
  local s = self.env.socket()
  -- a socket's events count only while it is this client's socket: an old one that still reported (mGBA's close() drops its
  -- callbacks, a host that does not would) must never close the connection made after it
  s:add("received", function() if self.sock == s then self:_on_received() end end)
  s:add("error", function(_, err) if self.sock == s then self:disconnect("lost", err) end end)
  local ok, err = s:connect(addr or "127.0.0.1", port or M.DEFAULT_PORT)
  if not ok then
    close_socket(s)
    return false, "could not connect to " .. tostring(addr) .. ": " .. tostring(err)
  end
  self.sock = s
  self.eof_calls = 0
  self.target = { addr, port }
  return true
end

--- socket:connect blocks the whole emulator until the host answers or the system gives up. In the Godot portal that is the app's main
--- thread: an unreachable host freezes it (Android then reports "not responding"). The portal calls gate_reconnects(true): the
--- automatic reconnect then only connects after the portal has seen the host's port open (reach(true), checked without blocking) in
--- the last REACH_FRESH frames, and goes on waiting otherwise. A first connect (host/join) is the portal's to check before it calls.
--- Without the gate (mGBA's own scripting window, the bench) nothing changes.
---@param on boolean
function Coop:gate_reconnects(on)
  self.gated = on and true or false
  self.reach_at = nil
end

--- The portal's verdict on whether the host's port is open: lets a gated reconnect go ahead (see gate_reconnects).
---@param ok boolean
function Coop:reach(ok)
  self.reach_at = ok and self.frame or nil
end

--- Whether an automatic reconnect may connect now.
---@return boolean
function Coop:_may_reconnect()
  return not self.gated or (self.reach_at ~= nil and self.frame - self.reach_at <= M.REACH_FRESH)
end

--- Tries to load the stub into the running game and tells the player once when it works or why not.
---@return boolean ok
---@return string? err
function Coop:_try_install()
  local fresh = self.box:u32("MAGIC") ~= mailbox.MAGIC -- a game loaded (or started) since the last install
  local ok, err = loader.install(self.env)
  if ok then
    self.install_err, self.was_installed = nil, true
    if fresh or not self.life then self:_new_life() end
    if not self.patch_noted then -- once per game session: a reinstall (map change, battle, loaded state) does not repeat it
      self.patch_noted = true
      self:notify(say("note.patch_ok"))
    end
    self:_art()
  elseif err ~= self.install_err then
    self.install_err = err
    self:dbg("patch not loaded: " .. tostring(err))
    self:notify(say(patch_note(err)))
  end
  return ok, err
end

--- Loads the Thumb code. You have to be in the overworld. If the game restarts it tries again by itself.
---@return boolean ok
---@return string? err
function Coop:install()
  self.want_stub = true
  return self:_try_install()
end

--- Removes the stub and stops installing it again.
function Coop:uninstall()
  self.want_stub = false
  loader.uninstall(self.env)
end

--- Creates a new room; the server gives the code (it is shown and stays in status()). n = 3 makes a trio room (relay v3).
---@param addr? string
---@param port? integer
---@param n? integer 3 for a trio room, else a pair room
---@return boolean ok
---@return string? err
function Coop:host(addr, port, n)
  local ok, err = self:connect(addr, port)
  if not ok then self:dbg("connect failed: " .. tostring(err)); self:notify(say("note.join_retry")); return false, err end
  self:install()
  return self:send({ t = "create", n = n == 3 and 3 or nil })
end

--- Joins the room with the given code.
---@param code string|integer room code
---@param addr? string
---@param port? integer
---@return boolean ok
---@return string? err
function Coop:join(code, addr, port)
  local ok, err = self:connect(addr, port)
  if not ok then self:dbg("connect failed: " .. tostring(err)); self:notify(say("note.join_retry")); return false, err end
  self.joining = { addr = addr, port = port, room = tostring(code) } -- until the server answers (see disconnect)
  self:install()
  return self:send({ t = "join", room = tostring(code) })
end

--- Moves this running game into another room, live (the guest that played alone on this device's relay goes into its host's room): the
--- room it was in is left without a notice, then the join goes out. The emulator, the save and the stub are not touched, so nothing of
--- the game in RAM is lost. `joining` makes a join that lost its socket try again by itself (see disconnect).
---@param code string|integer room code (with its "~KEY" secret when the host sent one)
---@param addr string
---@param port integer
---@return boolean ok
---@return string? err
function Coop:switch(code, addr, port)
  if self.sock then self:send({ t = "leave" }) end
  self.link, self.joining = nil, nil
  self:_unpair()
  self:disconnect() -- no kind: no "you left" notice for a move the player asked for
  self.quiet_room = false -- the room it goes to is a pair's
  return self:join(code, addr, port)
end

--- the player went to find a partner (the Menu's Join or Create a room): the room announces itself again
function Coop:unquiet()
  self.quiet_room = false
end

--- Leaves the room and closes the connection.
function Coop:leave()
  if self.sock then self:send({ t = "leave" }) end
  self.link, self.joining = nil, nil
  self:_unpair()
  self:disconnect("left")
end

--- The pair is over (a "leave"): no pause, no return to a joint save
function Coop:_unpair()
  self.seen, self.peer_hi, self.must_reload = nil, nil, false
  if self.peers then self:_trio_forget_peers() end
  self.peer_rd = nil -- a partner's story is only remembered while the pair lasts (kept over a dropped connection)
end

--- Round trip to the relay, in frames (the portal's performance overlay asks): sends a ping unless one is waiting; self.rtt keeps the
--- last answer. Frames, not milliseconds: the client has no wall clock, and the game only sees the answer on a frame anyway.
---@return integer? last round trip in frames
function Coop:ping_now()
  if self.sock and not self.ping_at then
    self.ping_at = self.frame
    self:send({ t = "ping" })
  end
  return self.rtt
end

--- A one-line summary of the connection for the console: room, partner and stub state.
---@return string
function Coop:status()
  local parts = {}
  parts[#parts + 1] = self.in_room and ("room " .. tostring(self.room) .. (self.is_host and " (host)" or "")) or "no room"
  parts[#parts + 1] = self.partner_present and "partner connected" or "no partner"
  parts[#parts + 1] = loader.installed(self.env) and "patch active" or "patch NOT active"
  return table.concat(parts, ", ")
end

-- NET1: "received" fires only when the socket is readable, and a peer's clean close (FIN) is readable too, but mGBA's receive then
-- answers "again" from a stale errno. So "again" on the FIRST read of a call, with no data
-- before it, is an end of stream; it is confirmed by a second such call (the next frame: select stays readable at EOF) so one odd
-- wake-up never drops the connection. "again" after data in the same call is the ordinary end of the pending bytes.
function Coop:_on_received()
  local got = false
  while self.sock do
    local data, err = self.sock:receive(4096)
    if not data then
      if err ~= self.env.again then self:disconnect("lost", err); return end
      if not got then
        self.eof_calls = (self.eof_calls or 0) + 1
        if self.eof_calls >= 2 then self:disconnect("lost", "closed by the server") end
      end
      return
    end
    got = true
    self.eof_calls = 0
    for _, msg in ipairs(self.framer:push(data)) do self:_handle(msg) end
  end
end

-- ---- messages ------------------------------------------------------------------------------------------------

--- Marks everything this game sent about itself to be sent again, after the room (re)joined or the partner changed.
function Coop:_hello()
  self.hi_key = nil -- our "hi" again
  self.sent_ru = nil -- the host's shared rules are sent again
  self.dex_sent = nil -- and our Pokédex "seen" (rule seen "shared")
  self.challenge:hello() -- and what the challenge rules tell the partner ("cl")
  if self.is_host then self:_send_rules() end
  self.sent_sc = nil -- our starters again on the next frame in the overworld
  self:_send_ck() -- and the cheat flag
  local pos = self.save:position()
  if pos then self:_send_pos(pos) end
  -- our story goes on the first frame in the overworld: before that the save block holds no game in progress (the title
  -- screen, the new-game intro, an old save before NEW GAME) and the partner would take it as ours
  self.state_due = true
  self.rd_sent = nil -- and our story digest in "individual"
  self.ts_sent = nil -- and where this game is (the screens before the game, the intro)
  self.trade:hello()
  self:_cp_hello() -- and the checkpoints this guest has (the host may load one in both games)
  if self.trio then self:_trio_bb(true) end -- and whether this game is in a battle
  self.ov_sent = nil -- and whether it needs its own view
  self.bz_sent = nil -- and what it is busy with (partner bubbles)
  self.bs_sent = nil -- and, in a battle of its own, its summary (watching the partner's battle)
end

--- The Pokédex rule seen "shared" (lib/rules.lua): what either player has seen, both have. Every SYNC_EVERY frames in the
--- overworld: the partner's bits are added here and ours go out when they changed (on hello, again).
--- Known limit: Spinda's and Unown's first-seen personality is not carried (their Pokédex page shows the default pattern/letter).
function Coop:_dex_tick()
  if not (self.partner_present and self:_rules().seen == "shared") then return end
  if self.dex_in then
    local n = self.save:add_dex_seen(self.dex_in)
    self.dex_in = nil
    if n > 0 then self.env.log("Pokédex: " .. n .. " species seen by your partner") end
  end
  local d = self.save:dex_seen()
  if d and d ~= self.dex_sent then
    self.dex_sent = d
    self:send({ t = "dx", s = pair.hex(d) })
  end
end

--- Broadcasts this player's position.
---@param pos table position record from save:position()
function Coop:_send_pos(pos)
  local a = self.geo:anchor(pos, self.save:sb1()) -- indoors or in a cave: the outdoor place it belongs to (the indicator)
  self:send({ t = "pos", g = pos.group, m = pos.map, x = pos.x, y = pos.y, d = pos.dir, e = pos.elev, s = pos.gender,
    a = a and { a.group, a.map, a.x, a.y } or nil, v = pos.v, ma = pos.ma, f = pos.f })
  self.last_sent = pos
  self.last_pos_frame = self.frame
end
