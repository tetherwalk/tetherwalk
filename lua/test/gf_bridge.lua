-- SPDX-License-Identifier: GPL-3.0-or-later

-- Two coop clients of the mod for lua/test/gf_bridge.test.mjs: their sockets are this process's stdin and stdout, so that Node can
-- join them to the real relay. One JSON line in per tick ({ events, host, join, give, story, lost }), one JSON line out.
local root = arg[0]:match("^(.*)/[^/]*$") .. "/.."
package.path = root .. "/?.lua;" .. package.path
local F = require("test.fake")
local Coop = require("lib.coop")
local json = require("lib.json")
local syms = require("data.symbols")

local ops, socks, count = {}, {}, 0
local got = {} -- what the second client took, in order

local function socket()
  count = count + 1
  local s = { id = count, data = "", callbacks = {} }
  socks[s.id] = s
  function s:add(ev, cb) self.callbacks[ev] = cb end
  function s:connect(_, port) ops[#ops + 1] = { op = "connect", id = self.id, port = port }; return true end
  function s:close() socks[self.id] = nil; ops[#ops + 1] = { op = "close", id = self.id } end
  function s:send(text) ops[#ops + 1] = { op = "send", id = self.id, data = text }; return #text end
  function s:receive()
    if self.data == "" then return nil, "again" end
    local d = self.data
    self.data = ""
    return d
  end
  return s
end

local env, c = {}, {}
for i = 1, 2 do
  env[i] = F.rom_env()
  F.game_boot(env[i], 0, 9, 8 + 2 * i, 10, 1, i % 2)
  env[i].socket = socket
  env[i].mem.write8(syms.addr.sGlobalScriptContextStatus, 2)
  F.set_var(env[i], Coop.SAVE_VAR, 5)
  c[i] = Coop.new(env[i])
end
local handle = c[2]._handle
c[2]._handle = function(self, msg)
  if msg.t == "gf" and msg.id > self.gift_last then got[#got + 1] = msg.i end
  return handle(self, msg)
end

local function read(i, ids) return F.flag(env[i], ids[1]) .. " " .. F.var(env[i], ids[2]) end

for line in io.lines() do
  local m = json.decode(line)
  for _, e in ipairs(m.events or {}) do
    local s = socks[e.id]
    if s then
      if e.data then s.data = s.data .. e.data; s.callbacks.received(s)
      else s.callbacks.error(s, "reset") end
    end
  end
  if m.host then c[1]:host("127.0.0.1", m.host) end
  if m.join then c[2]:join(m.join.room, "127.0.0.1", m.join.port) end
  if m.give then c[1]:send({ t = "gf", k = 1, i = m.give, n = 1, b = c[1]:_n() }) end
  if m.story then -- { client, flag, value, var, value }: this player's game writes
    local e = env[m.story[1]]
    if m.story[3] == 1 then F.set_flag(e, m.story[2]) else F.clear_flag(e, m.story[2]) end
    F.set_var(e, m.story[4], m.story[5])
  end
  if m.lost then c[m.lost]:disconnect("lost") end
  for i = 1, 2 do c[i]:on_frame(); F.stub_frame(env[i]) end
  io.write(json.encode({ ops = ops, got = got, room = c[1].room or "", waiting = #c[1].ob.items, stories = m.read and { read(1, m.read), read(2, m.read) } or nil,
    together = c[1].in_room and c[1].partner_present and c[2].in_room }), "\n")
  io.flush()
  ops = {}
end
