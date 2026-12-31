-- SPDX-License-Identifier: GPL-3.0-or-later

-- Writes lua/test/fuzz_corpus.lua, the input of lua/test/fuzz_test.lua: it runs the whole Lua suite with two things watched:
--   * every message line a client sends or receives (up to SHAPES different shapes per type, the shortest of each), and
--   * every address code under lua/lib writes, merged into ranges (what "normal play" writes).
-- Run it again when a message type is added (fuzz_test says so): lua lua/test/fuzz_record.lua
-- With test file names (lua lua/test/fuzz_record.lua pair trade) only those run and their findings join the corpus there is.
local here = arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local root = here .. "/.."
package.path = root .. "/?.lua;" .. package.path

local SHAPES, MAX_LINE, GAP = 6, 3000, 64
local json = require("lib.json")
local framing = require("lib.framing")
local F = require("test.fake")

local seen = {} -- type -> shape -> the shortest line
local encode_json = json.encode
-- the server's own types, and hand-written examples (docs/protocol.md) of what no test sends through a socket or a sender
local SERVER = { joined = true, peer_joined = true, peer_left = true, pong = true, error = true, promoted = true, trio = true, ga = true, removed = true }
local HAND = {
  '{"t":"ax"}', '{"t":"removed","seat":1,"invite":"AB23CD"}',
  '{"t":"joined","room":"AB12","host":false,"peer":true,"saved":3}', '{"t":"joined","room":"AB12","host":true,"peer":false,"saved":0,"n":3,"seat":0}',
  '{"t":"peer_joined","seat":1}', '{"t":"peer_left","quit":true,"seat":1}', '{"t":"pong"}', '{"t":"promoted"}', '{"t":"ga","uid":"00112233445566ff"}',
  '{"t":"pairkey","ok":true}', '{"t":"pairkey","k":"' .. ("0123456789abcdef"):rep(4) .. '"}', '{"t":"pairkey","wait":45}',
  '{"t":"error","code":"room_full","msg":"full"}', '{"t":"trio","seats":[true,true,false],"you":0,"why":"join","who":1}',
  '{"t":"bi","s":1,"to":2,"i":13,"ok":true}', '{"t":"bx","s":1,"why":"no","echo":true}',
  '{"t":"cl","s":1,"f":"0000000000000000000000000000000000000000000000000000000000000001","c":"01000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000","ty":1}',
  '{"t":"cs","w":1,"sw":0,"p0":"00","p3":"00","s":1}', '{"t":"fq","g":1,"m":2,"l":3,"k":3,"d":1,"x":5,"y":6}',
  '{"t":"ig","g":1}', '{"t":"lf","g0":13,"m0":22,"dw":[13,17,255,0,2,0,1,0]}', '{"t":"iu","base":3,"p":"00","st":[{"b":0,"d":[0,0,0,0,0,0,0,0],"f":0}],"ip":1}',
  '{"t":"la","q":1,"a":0}', '{"t":"lq","k":1,"q":1,"mon":3,"p":"00","mv":15,"st":[20,10,10,10,10,10]}',
  '{"t":"pc","why":"stuck","s":1}', '{"t":"ro","m":1,"s":12345,"c":0,"o":0}', '{"t":"sf_no","g":1,"m":2,"why":"not together"}',
  '{"t":"sy","k":1,"g":1,"m":2,"l":3,"n":2,"x":5,"y":6}', '{"t":"th","h":true}', '{"t":"tm","a":"continue"}',
  '{"t":"tm","a":"ask","pick":"new"}', '{"t":"tw","g":1,"m":2,"l":3,"x":5,"y":6,"d":2}', '{"t":"tx","g":1,"m":2,"l":3}',
  '{"t":"vl","c":["ff5f0000000000000000000000000000"]}', '{"t":"zb","k":"134217728:4"}',
  '{"t":"wv","on":true}', '{"t":"wv","on":false}', '{"t":"wo","k":"on"}', '{"t":"wo","k":"no"}',
}
local peers -- only the types of the protocol (a test hands other tables to the JSON writer too)
local function note(line)
  local msg = json.decode((line:gsub("\n$", "")))
  if type(msg) ~= "table" or type(msg.t) ~= "string" or #line > MAX_LINE then return end
  if not (peers.CLASSES[msg.t] or peers.RELAY[msg.t] or SERVER[msg.t]) then return end
  msg.to, msg.echo = nil, nil -- routing, not part of the message a game takes
  local keys = {}
  for k, v in pairs(msg) do keys[#keys + 1] = k .. ":" .. type(v) end
  table.sort(keys)
  local shape, out = table.concat(keys, ","), encode_json(msg)
  seen[msg.t] = seen[msg.t] or {}
  local old = seen[msg.t][shape]
  if not old or #out < #old or (#out == #old and out < old) then seen[msg.t][shape] = out end
end

local encode = framing.encode
framing.encode = function(msg) local line = encode(msg); note(line); return line end
peers = require("lib.peers")
-- tests that hand a module its messages without a socket (lib/pair.lua, lib/trade.lua, lib/npcs.lua) still go through these
json.encode = function(v)
  local out = encode_json(v)
  if type(v) == "table" and type(v.t) == "string" then note(out) end
  return out
end
local function offer(msg)
  if type(msg) == "table" and type(msg.t) == "string" then
    local ok, line = pcall(encode_json, msg)
    if ok then note(line) end
  end
end
local Coop = require("lib.coop")
local handle = Coop._handle
Coop._handle = function(self, msg) offer(msg); return handle(self, msg) end
local pair_new = require("lib.pair").new
require("lib.pair").new = function(env, send, ...)
  return pair_new(env, function(msg, ...) offer(msg); return send(msg, ...) end, ...)
end

local written = {}
local mem = F.mem
F.mem = function()
  local m = mem()
  local w8 = m.write8
  m.write8 = function(a, v)
    for level = 2, 6 do
      local info = debug.getinfo(level, "S")
      if not info then break end
      local src = info.source
      if not src:find("fake.lua", 1, true) then
        if src:find("/lib/", 1, true) then written[a] = true end
        break
      end
    end
    w8(a, v)
  end
  return m
end

local function wrap(make)
  return function(...)
    local relay = make(...)
    local socket = relay.socket
    relay.socket = function()
      local s = socket()
      local receive = s.receive
      s.receive = function(...)
        local line, err = receive(...)
        if line then note(line) end
        return line, err
      end
      return s
    end
    return relay
  end
end
F.relay, F.trio_relay = wrap(F.relay), wrap(F.trio_relay)

os.exit = (function(real) -- write the corpus before run.lua ends
  return function(code)
    local types = {}
    for t in pairs(seen) do types[#types + 1] = t end
    table.sort(types)
    local out = { "-- SPDX-License-Identifier: GPL-3.0-or-later", "",
      "-- Written by lua/test/fuzz_record.lua from the fake world of the Lua suite: do not edit.",
      "return {", "  messages = {" }
    for _, t in ipairs(types) do
      local lines = {}
      for _, line in pairs(seen[t]) do lines[#lines + 1] = line end
      table.sort(lines, function(a, b) return #a < #b or (#a == #b and a < b) end)
      for i = 1, math.min(#lines, SHAPES) do out[#out + 1] = "    " .. string.format("%q", lines[i]) .. "," end
    end
    out[#out + 1] = "  },"
    out[#out + 1] = "  writes = {"
    local addrs = {}
    for a in pairs(written) do addrs[#addrs + 1] = a end
    table.sort(addrs)
    local lo, hi
    local function flush() if lo then out[#out + 1] = string.format("    { 0x%08X, 0x%08X },", lo, hi) end end
    for _, a in ipairs(addrs) do
      if lo and a - hi <= GAP then hi = a else flush(); lo, hi = a, a end
    end
    flush()
    out[#out + 1] = "  },"
    out[#out + 1] = "}"
    local f = assert(io.open(here .. "/fuzz_corpus.lua", "w"))
    f:write(table.concat(out, "\n"), "\n")
    f:close()
    print(string.format("corpus: %d types, %d written addresses", #types, #addrs))
    real(code)
  end
end)(os.exit)

if arg[1] then -- join the corpus there is
  local old = dofile(here .. "/fuzz_corpus.lua")
  for _, line in ipairs(old.messages) do note(line) end
  for _, range in ipairs(old.writes) do for a = range[1], range[2] do written[a] = true end end
end
for _, line in ipairs(HAND) do note(line) end
arg = { [0] = here .. "/run.lua", table.unpack(arg) }
dofile(here .. "/run.lua")
