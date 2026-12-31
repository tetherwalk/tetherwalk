-- SPDX-License-Identifier: GPL-3.0-or-later

-- The connection of the coop client: socket, framing, reconnects, the relay's room (host / join / leave), the hello and the
-- position broadcast. The Coop class is created in coop/common.lua; this module adds the methods.
local flagsync = require("lib.flagsync")
local framing = require("lib.framing")
local mailbox = require("lib.mailbox")
local loader = require("lib.loader")
local pair = require("lib.pair")
local C = require("lib.coop.common")
local say, M, Coop = C.say, C.M, C.Coop

-- The notice for a failed install (loader.install's reason is for the log): a ROM the mod does not know, the game not on the map
-- yet, or anything else (it tries again by itself)
local selftest = require("lib.selftest")
local puzzle = require("lib.coop.puzzle")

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

M.RETRY_MAX = 1200 -- the longest wait between two tries to come back: 20 s, what a partner waits at most once the network is there again
M.RETRY_SLOW_MAX = 3600 -- and to a server that answered "not now": 60 s

--- Frames to wait before the next try: 5, 10, then 20 s, up to a fifth less by chance, so that a restarted server
--- does not get everybody back in the same second. `slow` (the server said "not now"): 40, then 60 s. The dice are this
--- client's own: math.random draws the game's seeds (battles, randomizer) and is not touched.
---@param slow? boolean
---@return integer
function Coop:_retry_delay(slow)
  local n = math.min(math.max(self.retries, slow and 3 or 0), 4)
  local d = math.min(M.RECONNECT_EVERY << n, slow and M.RETRY_SLOW_MAX or M.RETRY_MAX)
  self.dice = (self.dice * 1103515245 + 12345) & 0x7FFFFFFF
  return d - (self.dice >> 8) % (d // 5 + 1)
end

--- True the first time each kind of trouble comes up: a return that is refused, or keeps failing, is asked again and
--- again and the player is told once. A "joined" or something the player does (join, create, leave) starts over.
---@param kind string
---@return boolean
function Coop:first_time(kind)
  if self.told[kind] then return false end
  self.told[kind] = true
  return true
end

--- kind: "lost" (the connection dropped) or "left" (this player left the room) for the notice, detail for the log
---@param kind? string "lost" or "left"
---@param detail? any
function Coop:disconnect(kind, detail)
  -- a room asked for and not answered yet may exist on the server: taken back first, so that asking again leaves one, not two
  if self.sock and self.joining and self.joining.create and self.outq == "" then self.sock:send(framing.encode({ t = "leave" })) end
  local had = self.sock ~= nil
  if had then
    local s = self.sock
    self.sock = nil
    close_socket(s)
  end
  local was = self.in_room
  self.outq = ""
  self.ping_at, self.pings, self.pongs = nil, 0, 0 -- the pings of this connection and their answers, which come in order
  self.in_room, self.partner_present, self.remote, self.room = false, false, nil, nil
  self.sync:cut()
  self.npcs:partner_at()
  self.aways, self.partner_away, self.away_sent = nil, false, nil
  self:_pp_reset()
  self.peer_hi, self.peer_bad, self.peer_bn, self.peer_dg, self.peer_bbad = nil, nil, nil, nil, nil
  self.peer_said = nil
  self.pending_state = nil -- the partner's story still waiting: its game may be another one by the rejoin, where it tells it again
  if self.peer_rd then self.peer_rd.stale = true end -- it may have played on: not weighed before it tells its story again
  self.mine = {} -- the host drops a request whose asker goes: nothing of ours waits for an answer any more
  if self.trio then self:_trio_lost() end -- what each seat was is kept for the rejoin
  self.pieces = nil -- told again with the story at the rejoin
  if self.link then
    if had or not self.reconnect_at then self.reconnect_at = self.frame + self:_retry_delay() end -- back by itself
  else
    self.host_rules, self.reqs, self.mine, self.lock_batch = nil, {}, {}, nil -- out of the room for good: this player's own settings apply again
    self.trio, self.peers, self.seat = false, nil, nil
    -- a join still on its way (no "joined" yet) that lost its socket tries again by itself, like a dropped room (the
    -- fresh socket of a rejoin reported a network error before the server answered and the player stayed out, told nothing)
    if self.joining and (had or not self.reconnect_at) then self.reconnect_at = self.frame + self:_retry_delay() end
  end
  if not (self.link or self.joining) then self.reconnect_at = nil end -- nothing to go back to
  self:_lang_apply()
  self.framer = framing.new()
  if kind then self:dbg("disconnected (" .. kind .. "): " .. tostring(detail)) end
  if kind and was then
    if kind == "left" then self:notify(say("note.left_room")) else self:event("lost_server", nil, "note.lost_server") end
  elseif kind and self.joining and self:first_time("join_retry") then self:notify(say("note.join_retry")) end
  self:_pair_lost("lost the connection to the server", nil, nil, kind and kind ~= "left" and "note.pair_cancelled_lost" or nil)
end

--- Lines go to an output queue: a non-blocking send can take only part of it (or nothing, AGAIN); the rest goes on the
--- next frames, so a line is never cut. Any other send error is a real disconnect.
---@param msg table the message; its type goes in msg.t
---@return boolean false when there is no connection or the send failed
---@param more boolean? the next message goes with it: it waits for that one, and the two leave in one write
function Coop:send(msg, more)
  -- a delivery is kept until the relay answers, connection or not (coop/outbox.lua)
  if not (self.sock or msg.t == "gf") then return false end
  if self.trio then msg = self:_trio_out(msg) end -- who it goes to (lib/peers.lua M.CLASSES)
  if msg.t == "gf" then return self:_ob_give(msg) end
  if msg.t == "ping" then self.pings = (self.pings or 0) + 1 end
  self.outq = self.outq .. framing.encode(msg)
  return more == true or self:_flush()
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
  self.heard, self.asked = self.frame, nil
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
  local full = self.told.full
  if full and (self.env.time or os.time)() - full.t < M.FULL_SECONDS then return false end
  return not self.gated or (self.reach_at ~= nil and self.frame - self.reach_at <= M.REACH_FRESH)
end

--- "Room full" to a game that is going in: one closed and opened again at once meets its own old seat, which the relay gives back
--- after some seconds of silence. So the answer is believed only when it stays. The count goes with `told`: a "joined" or something
--- the player does starts over.
---@return boolean asked false when it has been asked enough (or this game is not going in)
function Coop:_ask_full_again()
  local n = self.told.full and self.told.full.n or 0
  if self.in_room or not (self.link or self.joining) or n >= M.FULL_TRIES then return false end
  self:disconnect()
  self.reconnect_at = self.frame + M.FULL_EVERY
  self.told.full = { n = n + 1, t = (self.env.time or os.time)() }
  if self:first_time("join_retry") then self:notify(say("note.join_retry")) end
  return true
end

--- Tries to load the stub into the running game and tells the player once when it works or why not.
---@return boolean ok
---@return string? err
-- The self-test of a modified game (lib/selftest.lua): nil for a game that is not one.
function Coop:_selftest()
  if self.test == nil then
    self.test = require("lib.romselect").modified and selftest.new(self.env.mem, select(2, loader.table_image())) or false
  end
  return self.test or nil
end

-- For the app's status line (coop_main.lua): "failed" or "passed" for a modified game whose self-test is settled, nil otherwise.
function Coop:selftest_state()
  local t = self.test
  return t and (t.failed and "failed" or t.passed and "passed") or nil
end

-- It failed: co-op ends with one sentence and the game goes on alone, with its own code back. Nothing is written to the save, and
-- this client does nothing more to this game (Coop:on_frame).
function Coop:_selftest_fail(why)
  self.test.failed = why
  self:dbg("self-test failed: " .. why)
  self:leave()
  -- nothing of co-op runs after this: controls a wait was holding are let go here, or nobody ever does
  if self.holding then
    self.holding = false
    self.env.mem.write8(require("data.symbols").addr.sLockFieldControls, 0)
  end
  self.want_stub = false
  loader.blocked = true
  loader.unpatch(self.env)
  self:notify(say("note.selftest_fail"))
end

function Coop:_try_install()
  puzzle.apply(self.env.mem) -- before the self-test counts the table's entries
  local test = self:_selftest()
  if test then
    if test.failed then return false, "the self-test of this modified game failed" end
    if not test.checked and self.save:overworld() and self.save:sb1() then
      local why = selftest.before(self.env.mem)
      if why then self:_selftest_fail(why); return false, "the self-test of this modified game failed" end
      test.checked = true
    end
  end
  local fresh = self.box:u32("MAGIC") ~= mailbox.MAGIC -- a game loaded (or started) since the last install
  local ok, err = loader.install(self.env)
  if ok then
    self.install_err, self.was_installed = nil, true
    -- a game started again (a reset, an older save): the flag scan's snapshot is of the game before it, and what the loaded save
    -- lacks is not a write to send the partner. Except a game sent back, next to an older build: there the difference is what
    -- takes its lost writes out of the partner's game.
    if fresh and self.life and not (self.must_reload and self:_old_peer()) then self.sync = flagsync.new() end
    if fresh or not self.life then
      -- in the Quest Log recap what the save holds is not the player's yet: Coop:_link_frame starts the life after it
      if self:_ql_replaying() then self.life_due = true; self:_lost_game(not self.life) else self:_new_life() end
    end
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
  if self.test and self.test.failed then self:notify(say("note.selftest_fail")); return false, "the self-test of this modified game failed" end
  self.retries, self.told = 0, {} -- a try by hand: the waits and the notices start again
  if self.link then self.link = nil; self:_unpair() end -- a new room: the old one is not gone back to
  self:_ob_forget()
  self.joining, self.reconnect_at = nil, nil
  local asked = { addr = addr, port = port, create = true, n = n == 3 and 3 or nil } -- until the server answers
  local ok, err = self:connect(addr, port)
  self.joining = asked
  if not ok then return self:_first_try_failed(err) end
  self:install()
  return self:send({ t = "create", n = asked.n, v = M.PROTO, ga = true })
end

--- A join or a create whose server could not even be reached: tried again like a dropped one (what was asked for is in
--- self.joining).
---@return false ok
---@return string? err
function Coop:_first_try_failed(err)
  self:dbg("connect failed: " .. tostring(err))
  self.reconnect_at = self.frame + self:_retry_delay()
  self:install() -- the frame loop is what tries again
  if self:first_time("join_retry") then self:notify(say("note.join_retry")) end
  return false, err
end

--- Joins the room with the given code.
---@param code string|integer room code
---@param addr? string
---@param port? integer
---@param was? integer the seat this app had in that trio room before it was closed (the portal remembers it)
---@param sk? string the seat secret given in this room before the app was closed: with it the room's own code still works after
---the host removed somebody (docs/protocol.md "Removing a player")
---@return boolean ok
---@return string? err
function Coop:join(code, addr, port, was, sk)
  if self.test and self.test.failed then self:notify(say("note.selftest_fail")); return false, "the self-test of this modified game failed" end
  local prev = self.link
  self.retries, self.told = 0, {} -- a try by hand: the waits and the notices start again
  self.joining, self.reconnect_at = nil, nil
  local ok, err = self:connect(addr, port)
  -- the seat secret of this very room, if this game is still in it (leaving on purpose drops the link and with it the secret)
  local k = sk or prev and prev.room == tostring(code) and prev.addr == addr and prev.port == port and prev.k or nil
  self.joining = { addr = addr, port = port, room = tostring(code), was = was, k = k } -- until the server answers (see disconnect)
  if not ok then return self:_first_try_failed(err) end
  self:install()
  return self:send({ t = "join", room = tostring(code), was = was, k = k, v = M.PROTO, ga = true })
end

--- The portal, before it connects to an online relay: the SHA-256 (hex) of the key it holds for the partner of that room, "" for
--- none (docs/protocol.md "Pair key and meet"). Without this call no "pairkey" is sent and no key is handed to the portal.
---@param have string
function Coop:pair_have(have) self.pk = have end

--- "Play again": the pair's key instead of a room code. `code` is the last room's, joined instead when the relay does not know
--- "meet" (Coop:_meet_refused). The key is never logged.
---@param key string 64 hex digits
---@param seat? integer the seat remembered from that room
---@param sk? string the seat secret given there
---@param code string
---@param addr string
---@param port integer
---@return boolean ok
---@return string? err
function Coop:meet(key, seat, sk, code, addr, port)
  if self.test and self.test.failed then self:notify(say("note.selftest_fail")); return false, "the self-test of this modified game failed" end
  self.retries, self.told = 0, {} -- a try by hand: the waits and the notices start again
  if self.link then self.link = nil; self:_unpair() end
  self.joining, self.reconnect_at = nil, nil
  local asked = { addr = addr, port = port, room = tostring(code), meet = { t = "meet", k = key, seat = seat, sk = sk, v = M.PROTO, ga = true } }
  local ok, err = self:connect(addr, port)
  self.joining = asked
  if not ok then return self:_first_try_failed(err) end
  self:install()
  return self:send(asked.meet)
end

--- A relay with no "meet" (an older one says not_in_room): the last room's code, on the same connection
function Coop:_meet_refused()
  local j = self.joining
  self.joining = { addr = j.addr, port = j.port, room = j.room }
  return self:send({ t = "join", room = j.room, v = M.PROTO, ga = true })
end

--- With both seats taken: the key held for this partner, so both end with the same one. Not said to a relay with no `ga`: it is older
--- than the pair keys and would only forward it
function Coop:_pk_ask()
  self.pk_at = nil
  if self.pk and self.ob.on and not self.trio then self:send({ t = "pairkey", have = self.pk }) end
end

--- The relay said "wait" (a new key less than a minute ago): asked again when the time is up
function Coop:_pk_tick()
  if self.pk_at and self.frame >= self.pk_at and self.in_room and self.partner_present then self:_pk_ask() end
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
  self:_ob_forget()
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
  self.link, self.joining, self.told = nil, nil, {}
  self:_unpair()
  self:_ob_forget()
  self:_claims_forget()
  self:disconnect("left")
end

--- The host takes the player of a guest seat out of the room, for good; the relay answers "removed" (coop/messages.lua)
---@param seat integer
---@return boolean sent
function Coop:remove(seat)
  if not (self.in_room and self.is_host) then return false end
  return self:send({ t = "remove", seat = seat })
end

--- The pair is over (a "leave"): no pause, no return to a joint save
function Coop:_unpair()
  self.seen, self.peer_hi, self.must_reload = nil, nil, false
  self:_lang_forget()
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
    self.ping_n = self.pings
  end
  return self.rtt
end

--- True when a partner in the room has not been heard from for PEER_SILENCE frames (10 s, what a pair battle already tolerates; a
--- partner sends a "pk" twice a second). One that said it is away is not that. In a trio, any present seat: the worst partner counts.
--- Only for the portal's Menu: nothing in the game depends on it.
---@return boolean
function Coop:partner_quiet()
  if not (self.sock and self.in_room and self.partner_present) then return false end
  if self.trio then
    for _, s in ipairs(self:_trio_present()) do
      if not (self.aways and self.aways[s]) and self.frame - (self.peers[s].last or self.frame) > M.PEER_SILENCE then return true end
    end
    return false
  end
  return not self.partner_away and self.frame - self.last_peer > M.PEER_SILENCE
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
-- While the save blocks are on the move nothing is read: the data stays in the socket, which is still readable at the next frame.
function Coop:_on_received()
  if self:_blocks_moving() then return end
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
    self.heard, self.asked = self.frame, nil
    for _, msg in ipairs(self.framer:push(data)) do self:_handle(msg) end
  end
end

--- A path that goes dead tells nobody (a router that restarts, a phone between two networks): the system may take a quarter of an hour to
--- report it. So a server that says nothing for a while is asked (it always answers a ping), and one that does not answer is a lost
--- connection, with its notice and its reconnect. Both the frames and the clock have to pass: a paused game is not a silent server, nor is
--- fast-forward.
function Coop:_quiet_tick()
  local quiet = self.frame - self.heard
  if not self.asked then
    if quiet >= M.QUIET_FRAMES then
      self.asked = { frame = self.frame, t = (self.env.time or os.time)() }
      self:send({ t = "ping" })
    end
  elseif self.frame - self.asked.frame >= M.QUIET_FRAMES and (self.env.time or os.time)() - self.asked.t >= M.QUIET_SECONDS then
    self:disconnect("lost", "the server does not answer")
  end
end

-- ---- messages ------------------------------------------------------------------------------------------------

--- A snapshot of the partner's (a trio: of the seat greeted, or of every one) is on its way: what is written live until it is merged
--- is newer than it.
---@param same boolean? the line did not change (Sync:open)
function Coop:_story_open(same)
  if not self.trio then self.sync:open(nil, same)
  elseif self.hello_to then self.sync:open(self.hello_to, same)
  else for s in pairs(self.peers or {}) do if s ~= self.seat then self.sync:open(s, same) end end end -- the relay has not told yet who is in
end

--- Marks everything this game sent about itself to be sent again, after the room (re)joined or the partner changed.
---@param same boolean? a silence is over: the line is the one there was, and a write from just before may still be on it
function Coop:_hello(same)
  self.hi_key = nil -- our "hi" again
  if not self.hello_to then self.sent_ru = nil end -- the host's shared rules are sent again
  self.own_tid_sent, self.own_rnd_sent = nil, nil -- and its hack's own randomizer and mode ("rt", "ro"): a third player has none
  self.dex_sent = nil -- and our Pokédex "seen" (rule seen "shared")
  self.challenge:hello() -- and what the challenge rules tell the partner ("cl")
  if self.is_host then self:_send_rules() end
  self.x.ff_sent = nil -- and our fast-forward factor
  self.sent_sc = nil -- our starters again on the next frame in the overworld
  self:_claims_hello() -- and the balls claimed in a choice
  self:_send_ck() -- and the cheat flag
  local pos = self.save:position()
  if pos then self:_send_pos(pos) end
  -- our story goes on the first frame in the overworld: before that the save block holds no game in progress (the title
  -- screen, the new-game intro, an old save before NEW GAME) and the partner would take it as ours
  self.state_due, self.tell_again = true, nil
  self:_story_open(same)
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
  if self:_ql_replaying() then return end -- the recap's end reloads the save: what arrived waits for it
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
  -- the Quest Log recap walks old places: nobody is sent after them, and the real place goes out once it is over
  if self:_ql_replaying() then self.last_sent = nil return end
  local a = self.geo:anchor(pos, self.save:sb1()) -- indoors or in a cave: the outdoor place it belongs to (the indicator)
  self:send({ t = "pos", g = pos.group, m = pos.map, x = pos.x, y = pos.y, d = pos.dir, e = pos.elev, s = pos.gender,
    a = a and { a.group, a.map, a.x, a.y } or nil, v = pos.v, ma = pos.ma, f = pos.f, k = pos.k, c = pos.c, h = pos.h,
    ss = require("lib.story_side").current(self.env.mem, self.save) }) -- Emerald: the side this game's story is on
  self.last_sent = pos
  self.last_pos_frame = self.frame
end
