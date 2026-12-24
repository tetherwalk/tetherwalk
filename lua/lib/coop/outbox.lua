-- SPDX-License-Identifier: GPL-3.0-or-later

-- Deliveries named by their sender (docs/protocol.md "Deliveries named by their sender"): every `gf` this game sends to a relay
-- that answers `ga` carries a `uid` and is kept, on disk too, until that answer. It is sent again after the `hi` of a return. The
-- rules that drop a copy unsent all say the same: better not given than given twice.
local framing = require("lib.framing")
local json = require("lib.json")
local C = require("lib.coop.common")
local say, M, Coop, int = C.say, C.M, C.Coop, C.int

M.OB_MAX = 256       -- deliveries that may wait at once: the next one is refused, and the player is told
M.OB_WINDOW = 255    -- none new is sent while this many went out after the oldest unanswered one (the relay remembers 256)
M.OB_RETRY = 1800    -- frames before a delivery the relay had no room for is tried again: 30 s
M.OB_FILE = "outbox.json" -- in the folder of the joint checkpoints of this game (the portal's, one per save file)

--- 16 hex digits of this client's own: math.random draws the game's seeds and is not touched. Seeded from the time and from where
--- this run has things in memory, so that two apps, or one app twice, do not repeat each other.
---@return string
function Coop:_ob_uid()
  local o = self.ob
  if not o.state then
    local function addr(v) return tonumber(tostring(v):match("(%x+)$"), 16) or 0 end
    o.state = (os.time() << 32) ~ math.floor(os.clock() * 1e6) ~ (addr({}) << 20) ~ addr(self) ~ (self.env.seed or 0)
  end
  o.state = o.state + 0x9E3779B97F4A7C15
  local z = o.state
  z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
  z = (z ~ (z >> 27)) * 0x94D049BB133111EB
  return string.format("%016x", z ~ (z >> 31))
end

--- What waits goes to disk (or its file goes when nothing does): the app may be closed at any moment.
function Coop:_ob_store()
  local o = self.ob
  if #o.items == 0 then o.count = 0 end
  if not o.fs then return end
  local path = o.root .. M.OB_FILE
  if #o.items == 0 then
    o.fs.remove(path); o.fs.remove(path .. ".tmp")
    return
  end
  if not (o.fs.write(path .. ".tmp", json.encode({ count = o.count, items = o.items })) and o.fs.rename(path .. ".tmp", path)) then
    self.env.log("deliveries: what waits could not be written to disk")
  end
end

--- Reads back what an earlier run of the app left waiting. The portal names the folder before the game is in a room.
---@param root string the folder, ending in "/"
---@param fs table as lib/checkpoint.lua's
function Coop:_ob_open(root, fs)
  local o = self.ob
  if o.root == root then return end
  o.root, o.fs = root, fs
  local data, damaged
  for _, ext in ipairs({ "", ".tmp" }) do -- the copy beside it when the file is gone or damaged
    local text = fs.read(root .. M.OB_FILE .. ext)
    local ok, t = pcall(json.decode, text or "")
    if ok and type(t) == "table" and type(t.items) == "table" then data = t; break end
    damaged = damaged or text ~= nil
  end
  if not data then
    if damaged then -- a file is only there while something waits: something was lost, and the partner does not have it
      self.env.log("deliveries: what an earlier run left waiting could not be read")
      self:notify(say("note.gift_dropped"))
    end
    return
  end
  o.count = int(data.count) or 0
  for _, it in ipairs(data.items) do
    if #o.items < M.OB_MAX and type(it) == "table" and type(it.uid) == "string" and type(it.line) == "string"
      and type(it.room) == "string" then
      o.items[#o.items + 1] = it
    end
  end
  if self.life then self:_ob_loaded() end
end

--- Drops the waiting deliveries for which `gone` says true.
---@param gone fun(it: table): boolean?
---@param why string for the log
---@param tell? boolean the player is told: the partner does not have them
function Coop:_ob_drop(gone, why, tell)
  local o, keep = self.ob, {}
  for _, it in ipairs(o.items) do
    if not gone(it) then keep[#keep + 1] = it end
  end
  local n = #o.items - #keep
  if n == 0 then return end
  o.items = keep
  self:_ob_store()
  self.env.log(string.format("deliveries: %d dropped unsent (%s)", n, why))
  if tell then self:notify(say("note.gift_dropped")) end
end

--- Leaving on purpose, or a new room: nothing of the old one waits.
function Coop:_ob_forget()
  self.ob.hold, self.ob.await_hi = nil, false
  self:_ob_drop(function() return true end, "the room was left")
end

--- The game was loaded from its joint save n: a delivery that came after that save never happened (the relay drops its queued
--- ones by the same rule on `hi` with `f`). One from before it is inside the save and goes on waiting.
function Coop:_ob_loaded()
  local n = self:_n() or 0
  self:_ob_drop(function(it) return (int(it.b) or 0) >= n end, "they came after the save that was loaded")
end

--- Sends one waiting delivery, unless too many went out after the oldest one that is still unanswered.
---@param it table
---@return boolean sent
function Coop:_ob_post(it)
  local o = self.ob
  if not it.at then
    local oldest = o.items[1].at
    if oldest and o.count - oldest >= M.OB_WINDOW then return false end
    o.count = o.count + 1
    it.at = o.count
    self:_ob_store()
  end
  self.outq = self.outq .. it.line
  return self:_flush()
end

--- Sends everything that waits, in the order it was given.
function Coop:_ob_flush()
  local o = self.ob
  o.hold, o.await_hi = nil, false
  for _, it in ipairs(o.items) do
    if not (self.sock and self.in_room and self:_ob_post(it)) then return end
  end
end

--- Coop:send's way for a `gf`: with a relay that answers `ga`, named, kept and sent; with any other, sent once.
---@param msg table
---@return boolean taken false when it is neither sent nor kept
function Coop:_ob_give(msg)
  local o, l = self.ob, self.link
  if not (o.on and l) then
    if not self.sock then return false end
    self.outq = self.outq .. framing.encode(msg)
    return self:_flush()
  end
  if #o.items >= M.OB_MAX then
    self.env.log("deliveries: too many are waiting, this one is not sent")
    self:notify(say("note.gift_full"))
    return false
  end
  local named = {}
  for k, v in pairs(msg) do named[k] = v end
  named.uid = self:_ob_uid()
  local it = { uid = named.uid, line = framing.encode(named), room = l.room, seat = l.seat, to = msg.to,
    b = int(msg.b) or self:_n() }
  o.items[#o.items + 1] = it
  self:_ob_store()
  -- behind the ones that wait for the `hi` or for room at the relay: the order given is the order sent
  if self.sock and self.in_room and not (o.await_hi or o.hold) then self:_ob_post(it) end
  return true
end

--- "joined": only a relay that says `ga` is sent named deliveries again. What was made for another room or seat is not sent.
---@param msg table
function Coop:_ob_joined(msg)
  local o, l = self.ob, self.link
  o.on, o.hold = msg.ga == true, nil
  if not o.on then
    -- it forwards `uid` unread and remembers nothing: sending a copy again could give it twice
    self:_ob_drop(function() return true end, "this server does not confirm deliveries", true)
  elseif l then
    self:_ob_drop(function(it) return it.room ~= l.room or it.seat ~= l.seat end, "another room or seat", true)
  end
  o.await_hi = o.on and #o.items > 0
end

--- The relay holds the delivery.
---@param uid any
function Coop:_ob_ga(uid)
  local o = self.ob
  for i, it in ipairs(o.items) do
    if it.uid == uid then
      table.remove(o.items, i)
      self:_ob_store()
      return
    end
  end
end

--- `queue_full` naming a delivery: not yet. It waits, and everything is tried again later or after the next `hi`.
function Coop:_ob_full()
  self.ob.hold = self.frame + M.OB_RETRY
  if self:first_time("gift_waiting") then self:notify(say("note.gift_waiting")) end
end

--- Once a frame: the retry after a full queue, and what the window held back.
function Coop:_ob_tick()
  local o = self.ob
  if not (self.sock and self.in_room and o.on) or o.await_hi then return end
  if o.hold then
    if self.frame >= o.hold then self:_ob_flush() end
  elseif #o.items > 0 and not o.items[#o.items].at then
    for _, it in ipairs(o.items) do
      if not it.at and not self:_ob_post(it) then return end
    end
  end
end
