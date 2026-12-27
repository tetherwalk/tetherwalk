-- SPDX-License-Identifier: GPL-3.0-or-later

local F = require("test.fake")
local Coop = require("lib.coop")
local json = require("lib.json")
local peers = require("lib.peers")
local mailbox = require("lib.mailbox")
local save = require("lib.save")
local art = require("lib.art")
local trade = require("lib.trade")
local syms = require("data.symbols")
local A = syms.addr
local corpus = require("test.fuzz_corpus")
local T = {}

local SCALE = math.max(1, tonumber(os.getenv("COOP_FUZZ") or "") or 1)
local SEED = tonumber(os.getenv("COOP_FUZZ_SEED") or "") or 1222
local ONLY = tonumber(os.getenv("COOP_FUZZ_ONLY") or "")
local ALL = os.getenv("COOP_FUZZ_ALL") == "1"
local WORLDS, STEPS = 8, 30 -- of the normal run

-- ---- random numbers (our own, so a seed means the same on every Lua) -------------------------------------------

local function prng(seed)
  local x = (seed * 0x9E3779B97F4A7C15 + 0x632BE59BD9B4E019) | 1
  local r = {}
  function r.next()
    x = x ~ (x << 13); x = x ~ (x >> 7); x = x ~ (x << 17)
    return (x >> 1) & 0x7FFFFFFFFFFF
  end
  function r.int(lo, hi) return lo + r.next() % (hi - lo + 1) end
  function r.chance(p) return r.next() % 1000 < p * 1000 end
  function r.pick(list) return list[1 + r.next() % #list] end
  return r
end

-- ---- JSON with the values lib/json.lua cannot write -----------------------------------------------------------

local NULL = {} -- "null"
local function raw(text) return { [NULL] = text } end -- a number literal as it stands ("1e999")

local function put(v, out, depth)
  if v == NULL then out[#out + 1] = "null"
  elseif type(v) ~= "table" then out[#out + 1] = json.encode(v)
  elseif v[NULL] then out[#out + 1] = v[NULL]
  elseif #v > 0 or next(v) == nil then
    out[#out + 1] = "["
    for i = 1, #v do if i > 1 then out[#out + 1] = "," end; put(v[i], out, depth + 1) end
    out[#out + 1] = "]"
  else
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    out[#out + 1] = "{"
    for i, k in ipairs(keys) do
      if i > 1 then out[#out + 1] = "," end
      out[#out + 1] = json.encode(k) .. ":"
      put(v[k], out, depth + 1)
    end
    out[#out + 1] = "}"
  end
end
local function line_of(v) local out = {}; put(v, out, 0); return table.concat(out) end

-- ---- the types and their examples -------------------------------------------------------------------------------

local EXAMPLES, FIELDS, ENUMS = {}, {}, {}
for _, line in ipairs(corpus.messages) do
  local msg = assert(json.decode(line), line)
  EXAMPLES[msg.t] = EXAMPLES[msg.t] or {}
  EXAMPLES[msg.t][#EXAMPLES[msg.t] + 1] = line
  for k, v in pairs(msg) do
    if k ~= "t" then
      FIELDS[k] = true
      if type(v) == "string" and #v <= 24 then ENUMS[v] = true end
    end
  end
end
local function sorted(set)
  local out = {}
  for k in pairs(set) do out[#out + 1] = k end
  table.sort(out)
  return out
end
local FIELD_LIST, ENUM_LIST = sorted(FIELDS), sorted(ENUMS)

-- every type a game takes: peers.CLASSES (trio_test checks that nothing a partner sends is missing there) and the relay's
local function all_types()
  local set = {}
  for t in pairs(peers.CLASSES) do set[t] = true end
  for t in pairs(peers.RELAY) do set[t] = true end
  for t in pairs(trade.TYPES) do set[t] = true end
  for t in pairs(EXAMPLES) do set[t] = true end
  return sorted(set)
end
-- what only goes to the relay (no client takes it)
local TO_RELAY = { create = true, join = true, leave = true, ping = true, view = true, meet = true, remove = true }

-- every type the dispatch names, read from its source (the table is local there)
local function handled_types()
  local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
  local src = io.open(here .. "/../lib/coop/messages.lua"):read("a")
  local set = {}
  for t in src:gmatch("\nH%.([%w_]+) =") do set[t] = true end
  for list in src:gmatch("\nfor _, ty in ipairs%(%{([^}]*)%}%)") do
    for t in list:gmatch('"([%w_]+)"') do set[t] = true end
  end
  return sorted(set)
end

function T.every_message_type_has_a_valid_example()
  local missing = {}
  local handled = handled_types()
  assert(#handled > 40, "the handlers were not found in coop/messages.lua")
  local set = {}
  for _, t in ipairs(all_types()) do set[t] = true end
  for _, t in ipairs(handled) do set[t] = true end
  for _, t in ipairs(sorted(set)) do
    if not EXAMPLES[t] and not TO_RELAY[t] then missing[#missing + 1] = t end
  end
  assert(#missing == 0, "no example for: " .. table.concat(missing, " ") ..
    " (add an exchange to a test, then: lua lua/test/fuzz_record.lua)")
end

-- ---- mutation ---------------------------------------------------------------------------------------------------

local function junk(r, depth)
  local n = r.int(1, 30)
  if n == 1 then return NULL
  elseif n == 2 then return r.pick({ -1, 0, 1, 2, 3, 4, 5, 6, 7, 15, 16 })
  elseif n == 3 then return r.pick({ 255, 256, 32767, 32768, 65535, 65536, 0x7FFFFFFF, 0x80000000, 0xFFFFFFFF, 0x100000000 })
  elseif n == 4 then return r.pick({ raw("1e999"), raw("-1e999"), raw("1e308"), raw("9223372036854775807"),
      raw("-9223372036854775808"), raw("18446744073709551616"), raw("-0"), raw("4294967296.0") })
  elseif n == 5 then return r.pick({ 0.5, -1.5, 1.0, 3.25 })
  elseif n == 6 then return r.int(-100000, 100000)
  elseif n == 7 then return ""
  elseif n == 8 then return r.pick({ "1", "0", "x", "true", "null", "-1", "%s%n", "\0\0", "\255\255\255", "é漢" })
  elseif n == 9 then return string.rep(r.pick({ "a", "0", "f", "\255" }), r.pick({ 9, 17, 33, 64, 200, 201, 577, 5000, 20000 }))
  elseif n == 10 then return {}
  elseif n == 11 then return { junk(r, 3) }
  elseif n == 12 then
    local t = {}
    for i = 1, r.pick({ 2, 3, 4, 6, 7, 8, 16, 100, 400 }) do t[i] = r.int(-2, 70000) end
    return t
  elseif n == 13 and depth < 3 then return { a = junk(r, depth + 1), [r.pick(FIELD_LIST)] = junk(r, depth + 1) }
  elseif n == 14 and depth < 3 then return { junk(r, depth + 1), junk(r, depth + 1), junk(r, depth + 1) }
  elseif n == 15 then return r.chance(0.5)
  elseif n <= 18 then return r.pick(ENUM_LIST)
  elseif n == 19 then
    local v = "x"
    for _ = 1, r.pick({ 5, 20, 30 }) do v = { v } end
    return v
  end
  return r.int(0, 40)
end

-- another value near v: the same type, out of range, or a damaged hex string / list
local function near(r, v, depth)
  if type(v) == "number" then
    return r.pick({ v + 1, v - 1, -v, v * 1000, v + 0x10000, v + 0x100000000, v + 0.5, r.int(0, 8), r.pick({ 65535, 65536, 0x7FFFFFFF }) })
  elseif type(v) == "string" then
    local n = r.int(1, 7)
    if n == 1 then return v:sub(1, r.int(0, #v))
    elseif n == 2 then return v .. v
    elseif n == 3 then return v .. r.pick({ "0", "00", "z", "ff" })
    elseif n == 4 and #v > 0 then local i = r.int(1, #v); return v:sub(1, i - 1) .. r.pick({ "g", "f", "0", " ", "~" }) .. v:sub(i + 1)
    elseif n == 5 then return string.rep("f", #v)
    elseif n == 6 then return string.rep("0", #v)
    else
      return (v:gsub(".", function(c) if r.chance(0.2) and c:find("%x") then return ("0123456789abcdef"):sub(r.int(1, 16)):sub(1, 1) end end))
    end
  elseif type(v) == "table" and depth < 4 and v ~= NULL and not v[NULL] then
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    if #keys == 0 then return { junk(r, depth + 1) } end
    table.sort(keys, function(x, y) return tostring(x) < tostring(y) end)
    local k = r.pick(keys)
    local n = r.int(1, 6)
    if n == 1 then v[k] = junk(r, depth + 1)
    elseif n == 2 then v[k] = NULL
    elseif n == 3 and #v > 0 then table.remove(v)
    elseif n == 4 and #v > 0 then for _ = 1, r.pick({ 1, 5, 50 }) do v[#v + 1] = v[r.int(1, #v)] end
    else v[k] = near(r, v[k], depth + 1) end
    return v
  end
  return junk(r, depth)
end

-- the values this client has just sent, by field: a mutated answer that names them reaches the pending ask behind them
local LIVE = { "s", "id", "n", "k", "i", "r", "seat", "p", "sid" }

local function mutate(r, msg, sent)
  for _, k in ipairs(LIVE) do
    if msg[k] ~= nil and sent[k] ~= nil and r.chance(0.5) then msg[k] = sent[k] end
  end
  local keys = {}
  for k in pairs(msg) do if k ~= "t" then keys[#keys + 1] = k end end
  table.sort(keys)
  local times = r.pick({ 0, 1, 1, 1, 1, 2, 2, 3, 6 })
  for _ = 1, times do
    local n = r.int(1, 12)
    if n <= 2 and #keys > 0 then msg[r.pick(keys)] = nil
    elseif n == 3 and #keys > 0 then msg[r.pick(keys)] = NULL
    elseif n <= 6 and #keys > 0 then local k = r.pick(keys); msg[k] = junk(r, 1)
    elseif n <= 10 and #keys > 0 then local k = r.pick(keys); if msg[k] ~= nil then msg[k] = near(r, msg[k], 1) end
    elseif n == 11 then local k = r.pick(FIELD_LIST); if k ~= "t" then msg[k] = junk(r, 1) end
    else msg.from = r.pick({ 0, 1, 2, 3, 4, -1, "1", 0.5, NULL }) end
  end
  return msg
end

local function wholly_random(r, types)
  local msg = { t = r.pick(types) }
  for _ = 1, r.int(0, 6) do
    local k = r.pick(FIELD_LIST)
    if k ~= "t" then msg[k] = junk(r, 0) end
  end
  return msg
end

local GARBAGE = { "", "{", "}", "[]", "null", "{\"t\":1}", "{\"t\":null}", "{\"t\":\"pos\",}", "{\"t\":\"\\u12\"}",
  "\"pos\"", "{\"t\":\"pos\"}{}", string.rep("[", 200), string.rep("{\"a\":", 40), "{\"t\":\"" .. string.rep("z", 70000) .. "\"}" }

-- ---- the worlds -------------------------------------------------------------------------------------------------

local MONS = {} -- 100-byte party structs, from the corpus
for _, line in ipairs(corpus.messages) do
  for hex in line:gmatch('"(' .. string.rep("%x", 40) .. '%x+)"') do
    if #hex == 200 then MONS[#MONS + 1] = hex:gsub("..", function(h) return string.char(tonumber(h, 16)) end) end
  end
end

-- structures of normal play of which the suite writes only some entries: every entry is a right place to write
local SB1 = 0x02025000 -- test/fake.lua
local stub = require("data.stub")
local WHOLE = {
  { stub.base, stub.base + stub.size - 1 }, -- the whole stub as built now: it grows with patches/ and the corpus only knows an older size
  { SB1 + save.SB1_FLAGS, SB1 + save.SB1_FLAGS + 0x12B },
  { SB1 + save.SB1_VARS, SB1 + save.SB1_VARS + 0x1FF },
  { SB1 + save.SB1_BAG, SB1 + save.SB1_BAG + save.BAG_BYTES - 1 },
  { A.gSelectedOrderFromParty, A.gSelectedOrderFromParty + 3 },
  { A.gSpecialVar_0x8004, A.gSpecialVar_0x8004 + 1 }, -- which of the two roamers InitRoamer releases (lib/coop/frame.lua)
}

-- the graphics info of the partner's spare ids (lib/coop/ghost.lua _ghost_style), written once the art is in place: whether it is
-- depends on the tests that ran before in this process
local function spare_info(a)
  local id = (a - require("data.sprites").GFX_INFO_PTRS) // 4
  return art.applied and art.variants and art.variants[id] ~= nil
end

-- the `invisible` byte of a sprite: the icon of a partner in a menu blinks (lib/coop/ghost.lua _icon_blink, our own live icon only)
local function sprite_flags(a)
  local off = a - A.gSprites
  return off >= 0 and off < 64 * 0x44 and off % 0x44 == 0x3E
end

-- what lib/ wrote outside the addresses of normal play, noted by the fake memory
local function watch_writes(env, wild)
  local w8 = env.mem.write8
  env.mem.write8 = function(a, v)
    local ok = false
    local lo, hi = 1, #corpus.writes
    while lo <= hi do
      local mid = (lo + hi) // 2
      local range = corpus.writes[mid]
      if a < range[1] then hi = mid - 1 elseif a > range[2] then lo = mid + 1 else ok = true; break end
    end
    for i = 1, #WHOLE do ok = ok or (a >= WHOLE[i][1] and a <= WHOLE[i][2]) end
    if not (ok or spare_info(a) or sprite_flags(a)) then
      for level = 2, 6 do
        local info = debug.getinfo(level, "Sl")
        if not info then break end
        if not info.source:find("fake.lua", 1, true) then
          if info.source:find("/lib/", 1, true) then
            wild[#wild + 1] = string.format("write 0x%08X from %s:%d", a, info.short_src:match("lib/.*$") or info.short_src, info.currentline)
          end
          break
        end
      end
    end
    w8(a, v)
  end
end

-- the game's memory as mGBA takes it: an address or a value that is no whole number raises there (the fake would not)
local function strict(mem)
  for _, name in ipairs({ "read8", "read16", "read32", "readRange", "write8", "write16", "write32" }) do
    local f = mem[name]
    if f then
      mem[name] = function(a, b)
        if not math.tointeger(a) or (b ~= nil and not math.tointeger(b)) then
          error(string.format("%s(%s, %s): not a whole number", name, tostring(a), tostring(b)), 2)
        end
        return f(a, b)
      end
    end
  end
end

-- a pair (kind "pair") or a trio; `t` is the client that gets the fuzzed lines
local function build(r, kind, target)
  local n = kind == "trio" and 3 or 2
  local relay = n == 3 and F.trio_relay() or F.relay()
  local w = { target = target, relay = relay, env = {}, c = {}, n = n, wild = {}, logged = {}, sent = {}, clock = 1000 }
  for i = 1, n do
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 8 + i * 2, 10, 1, i % 2)
    env.socket = relay.socket
    env.time = function() return w.clock end
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    if #MONS > 0 then
      local count = r.int(1, 6)
      for m = 1, count do
        local mon = r.pick(MONS)
        for k = 1, 100 do env.mem.write8(A.gPlayerParty + (m - 1) * 100 + k - 1, mon:byte(k)) end
      end
      env.mem.write8(A.gPlayerPartyCount, count)
    end
    env.pair = function() end
    w.env[i], w.c[i] = env, Coop.new(env)
    if kind ~= "trio" then w.c[i]:pair_have("") end -- an online pair: it takes the relay's pairkey
  end
  w.t, w.tenv = w.c[target], w.env[target]
  w.tenv.log = function(text) -- an error that a module caught (the fake ROM has no character art: that one is expected)
    if (text:find("%.lua:%d+:") or text:find("^tune: off")) and not text:find("art not loaded", 1, true) then w.logged[#w.logged + 1] = text end
  end
  watch_writes(w.tenv, w.wild)
  strict(w.tenv.mem)
  local send = w.t.send
  w.t.send = function(self, msg) -- what the client says about itself, for mutate
    for _, k in ipairs(LIVE) do if msg[k] ~= nil then w.sent[k] = msg[k] end end
    return send(self, msg)
  end
  return w
end

local function frames(w, k)
  for _ = 1, k do
    for i = 1, w.n do w.relay.pump_one(w.c[i]) end
    for i = 1, w.n do w.c[i]:on_frame(); F.stub_frame(w.env[i]) end
    w.clock = w.clock + 1 / 60
  end
end

local function join(w, r)
  w.relay.pump_one = function(c) if c.sock then c.sock:poll() end end
  assert(w.c[1]:host("127.0.0.1", nil, w.n == 3 and 3 or nil))
  frames(w, 2)
  for i = 2, w.n do
    assert(w.c[i]:join(w.c[1].room, "127.0.0.1"))
    frames(w, 3)
  end
  frames(w, r.pick({ 0, 1, 10, 40 }))
end

local O = mailbox.OFF
local function box(env, name, v) env.mem.write8(mailbox.ADDR + O[name], v) end

-- what a player or the game does, so that messages arrive at many moments: a save, a talk to the partner, a battle, a load...
local ACTIONS = {
  function(w, r) box(w.env[r.int(1, w.n)], "SV_STATE", mailbox.SV.ASK) end,
  function(w, r) local e = w.env[r.int(1, w.n)]; box(e, "TR_ACTIVE", 1); box(e, "TR_TALK", 1); e.tr_auto = true end,
  function(w, r) -- answer the step on screen with any choice
    local e = w.env[r.int(1, w.n)]
    local B = mailbox.ADDR
    if e.mem.read8(B + O.TR_UI) ~= 0 and e.mem.read8(B + O.TR_ACTIVE) == 1 then
      e.mem.write16(B + O.TR_ANS, r.int(0, 5)); box(e, "TR_UI", 0); box(e, "TR_SEQ", (e.mem.read8(B + O.TR_SEQ) + 1) & 0xFF)
    end
  end,
  function(w, r) local c = w.c[r.int(1, w.n)]; c:pair_battle(r.int(1, 5), r.int(1, 5)) end,
  function(w, r) local c = w.c[r.int(1, w.n)]; c:duel(r.pick({ "single", "double" })) end,
  function(w, r) w.c[r.int(1, w.n)]:send_signal(r.int(1, 4)) end,
  function(w, r) w.c[r.int(1, w.n)]:go_partner() end,
  function(w, r) w.c[r.int(1, w.n)]:invite_answer(r.chance(0.7)) end,
  function(w, r) w.c[r.int(1, w.n)]:request_rule(r.pick({ "trades", "seen", "ai_level" }), r.pick({ "both", "off", 1 })) end,
  function(w, r) w.c[r.int(1, w.n)]:answer_request(w.sent.id or 1, r.chance(0.5)) end,
  function(w, r) w.c[r.int(1, w.n)]:set_panel(true); w.c[r.int(1, w.n)]:watch_key() end,
  function(w, r) local i = r.int(1, w.n); F.place_player(w.env[i], 0, r.pick({ 9, 10, 16 }), r.int(3, 20), r.int(3, 15), r.int(1, 4)) end,
  function(w, r) -- a reset, then CONTINUE
    local e = w.env[r.int(1, w.n)]
    e.mem.write32(mailbox.ADDR + O.MAGIC, 0); box(e, "TR_ACTIVE", 0); e.mem.write32(A.gMain + 4, 0)
    frames(w, 5)
    e.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  end,
  function(w, r) local e = w.env[r.int(1, w.n)]; e.mem.write8(A.sLockFieldControls, r.int(0, 1)); e.mem.write8(A.sGlobalScriptContextStatus, r.pick({ 0, 1, 2 })) end,
  function(w, r) F.gift_note(w.env[r.int(1, w.n)], r.int(1, 3), r.int(1, 300), r.int(1, 300), r.int(1, 3), r.int(1, 4)) end,
  function(w, r) local i = r.int(2, w.n); if w.c[i].sock then w.relay.drop(w.c[i].sock, r.chance(0.5)) end end,
}

-- lines on the target's socket, as the relay puts them there; after it left the room, what was still in its framer
local function deliver(w, line)
  local t = w.t
  if t.sock then
    t.sock.inbox[#t.sock.inbox + 1] = line .. "\n"
    t.sock:poll()
  else
    for _, msg in ipairs(t.framer:push(line .. "\n")) do t:_handle(msg) end
  end
end

local function check(w)
  if #w.wild > 0 then error(w.wild[1], 0) end
  if #w.logged > 0 then error("caught and logged: " .. w.logged[1], 0) end
  if w.t.x.ach_err then error("achievements: " .. w.t.x.ach_err, 0) end
  if w.t.run_err then error("run record: " .. w.t.run_err, 0) end
end

-- one world: build it, then STEPS messages and actions
local function episode(seed, index, types, trace, count)
  local r = prng(seed * 1000003 + index)
  local kind = r.chance(0.4) and "trio" or "pair"
  local target = r.int(1, kind == "trio" and 3 or 2)
  local w = build(r, kind, target)
  local moment = r.int(1, 12)
  local function say(what) if trace then io.write(what:sub(1, 400), "\n") end end
  say(string.format("-- world %d: %s, target %d, moment %d", index, kind, target, moment))
  w.relay.pump_one = function(c) if c.sock then c.sock:poll() end end
  if moment == 1 then -- connected, in no room yet
    assert(w.t:connect("127.0.0.1")); w.t:install()
  else
    join(w, r)
    if moment == 2 then w.t:leave() end
  end
  check(w)
  for step = 1, STEPS do
    local what = r.int(1, 100)
    local line
    -- the types in turn over the whole run, so each gets its share of mutations
    local ty = types[1 + (index * STEPS + step) % #types]
    if what <= 45 then
      local msg = json.decode(r.pick(EXAMPLES[ty]))
      line = line_of(mutate(r, msg, w.sent))
    elseif what <= 65 then -- a valid message at whatever moment this is, its ids the live ones
      local msg = json.decode(r.pick(EXAMPLES[r.chance(0.5) and ty or r.pick(types)]))
      for _, k in ipairs(LIVE) do if msg[k] ~= nil and w.sent[k] ~= nil and r.chance(0.5) then msg[k] = w.sent[k] end end
      if kind == "trio" and msg.from == nil and r.chance(0.8) then msg.from = r.int(0, 2) end
      line = line_of(msg)
    elseif what <= 70 then line = line_of(wholly_random(r, types))
    elseif what <= 71 then line = r.pick(GARBAGE)
    else
      local i = r.int(1, #ACTIONS)
      say("action " .. i)
      ACTIONS[i](w, r)
    end
    if line then
      say(line)
      count.messages = count.messages + 1
      deliver(w, line)
    end
    check(w)
    if r.chance(0.02) then -- the timeouts: every client's clock jumps, then it goes on
      local jump = r.pick({ 130, 700, 2000, 7000 })
      for i = 1, w.n do w.c[i].frame = w.c[i].frame + jump end
      w.clock = w.clock + jump / 60
    end
    local before = w.t.frame
    local k = r.pick({ 0, 1, 1, 2, 3, 5 })
    frames(w, k)
    check(w)
    assert(w.t.frame == before + k, "the client stopped ticking")
    if moment > 2 and not w.t.sock and not w.t.reconnect_at then break end -- out for good: a new world
  end
  frames(w, 30)
  check(w)
end

local function hang() error("the client hangs: too many instructions in one world", 2) end

function T.no_message_breaks_the_client()
  local types = {}
  for _, t in ipairs(all_types()) do if EXAMPLES[t] then types[#types + 1] = t end end
  local seen, failures, count = {}, {}, { messages = 0 }
  for index = ONLY or 1, ONLY or WORLDS * SCALE do
    math.randomseed(SEED, index) -- the client draws session ids from math.random
    debug.sethook(hang, "", 500000000)
    local ok, err = xpcall(episode, debug.traceback, SEED, index, types, ONLY ~= nil, count)
    debug.sethook()
    if not ok then
      local key = err:match("^[^\n]*")
      if not seen[key] then
        seen[key] = true
        failures[#failures + 1] = string.format("COOP_FUZZ_SEED=%d COOP_FUZZ_ONLY=%d\n%s", SEED, index, err)
      end
      if not ALL then break end
    end
  end
  math.randomseed()
  if os.getenv("COOP_FUZZ") then io.write(string.format("fuzz: seed %d, %d worlds, %d messages\n", SEED, WORLDS * SCALE, count.messages)) end
  assert(#failures == 0, string.format("%d different failures\n%s", #failures, table.concat(failures, "\n\n")))
end

-- ---- the sweep: every field of every example with every bad value, in the states that reach deep handlers ------------

local BAD = { NULL, -1, 0, 1, 4, 255, 65535, 0x7FFFFFFF, raw("1e999"), raw("-9223372036854775808"), 0.5, "", "1", "x",
  string.rep("f", 600), string.rep("a", 5000), true, false, {}, { 1 }, { "x" }, { {} }, { NULL, NULL }, { a = 1 },
  { 70000, -1, 0, 0, 0, 0, 0, 0 } }
local SID = 77

-- a battle of the pair as the target would be in it, forced: the handlers behind "is this my session?" are reached
local function battle(state)
  return function(w)
    local p, id = w.t.pair, w.target == 1 and 0 or 1
    if not p.state then p:begin({ id = id, role = 1, a = 1, b = 1, sid = SID, tids = { [0] = 1, [1] = 2 }, lend = false }) end
    p.state, p.o.sid, p.partner_sel = state, SID, p.partner_sel or nil
    w.tenv.mem.write32(A.gMain + 4, state == "battle" and (A.BattleMainCB2 | 1) or (A.CB2_Overworld | 1))
  end
end
local STATES = {
  { "joined", function() end },
  { "select", battle("select") },
  { "ready", battle("ready") },
  { "battle", battle("battle") },
  { "in the bag", function(w) battle("battle")(w); w.tenv.mem.write32(A.gMain + 4, 0) end },
  { "ending", function(w) -- the battle over: the merge takes what the partner said
    battle("battle")(w)
    local p = w.t.pair
    p.sel, p.partner_sel = p.sel or { 1 }, p.partner_sel or { sel = {}, sp = {} }
    w.tenv.mem.write32(A.gMain + 4, A.CB2_Overworld | 1)
  end },
  { "trio", function() end, "trio" },
}

-- every place of a message: its fields, and what hangs from them (the first two entries of a list)
local function places(v, path, out)
  local keys = {}
  for k in pairs(v) do if not (#path == 0 and k == "t") and (type(k) ~= "number" or k <= 2) then keys[#keys + 1] = k end end
  table.sort(keys, function(x, y) return tostring(x) < tostring(y) end)
  for _, k in ipairs(keys) do
    local at = { table.unpack(path) }
    at[#at + 1] = k
    out[#out + 1] = at
    if type(v[k]) == "table" and #at < 3 then places(v[k], at, out) end
  end
  return out
end

local function put_at(msg, path, value)
  for i = 1, #path - 1 do msg = msg[path[i]] end
  msg[path[#path]] = value
end

-- what the fuzzer found, kept as cases of their own
function T.a_species_id_that_is_no_whole_number_names_nothing()
  local w = build(prng(SEED), "pair", 2)
  join(w, prng(SEED))
  for _, sp in ipairs({ "0.5", "1e999", "-1e999", "1e308", "9223372036854775807" }) do
    deliver(w, '{"t":"ps","s":1,"sel":[],"sp":[' .. sp .. ']}')
    check(w)
  end
end

function T.a_scene_outside_the_rom_is_never_run()
  local w = build(prng(SEED), "pair", 2)
  join(w, prng(SEED))
  for _, p in ipairs({ 0, -1, 0x02025000, 0x03000000, 0x0A000000, 0x100000000 }) do
    deliver(w, string.format('{"t":"zq","s":1,"p":%d,"g":0,"m":9}', p))
    assert(not w.t.ls_in, "a script at " .. p .. " was taken")
  end
end

function T.every_field_with_every_bad_value()
  local failures, seen, sent, since = {}, {}, 0, 0
  local stride = math.max(1, 601 // SCALE) -- every 601st case in the normal run (another seed, another slice); all from COOP_FUZZ=601
  local case = SEED % stride
  local only = os.getenv("COOP_FUZZ_STATE")
  for _, st in ipairs(STATES) do
  if not only or only:find(st[1], 1, true) then
    local w
    if ALL then io.write("== state ", st[1], " after ", sent, " messages, ", os.clock(), " s\n"); io.flush() end
    for _, ty in ipairs(sorted(EXAMPLES)) do
      local shapes, n = {}, 0
      for _, line in ipairs(EXAMPLES[ty]) do
        local msg = json.decode(line)
        local keys = {}
        for k in pairs(msg) do keys[#keys + 1] = k end
        table.sort(keys)
        local shape = table.concat(keys, ",")
        if not shapes[shape] and n < 3 then
          shapes[shape], n = true, n + 1
          for _, path in ipairs(places(msg, {}, {})) do
            for b = 1, #BAD do
              case = case + 1
              if case % stride == 0 then
                if not w then
                  w = build(prng(SEED), st[3] or "pair", 1 + case // stride % (st[3] and 3 or 2))
                  join(w, prng(SEED))
                end
                local m = json.decode(line)
                if m.s ~= nil and math.type(m.s) == "integer" then m.s = SID end
                put_at(m, path, BAD[b])
                local what = line_of(m)
                local ok, err = xpcall(function()
                  st[2](w); deliver(w, what); check(w); frames(w, 1); check(w)
                end, debug.traceback)
                sent = sent + 1
                since = since + 1
                if not ok then
                  local key = err:match("^[^\n]*")
                  if not seen[key] then
                    seen[key] = true
                    failures[#failures + 1] = string.format("state %s, %s\n%s", st[1], what:sub(1, 300), ALL and key or err)
                    if ALL then io.write(failures[#failures], "\n"); io.flush() end
                  end
                  w = nil
                  if not ALL then error(failures[1], 0) end
                elseif not w.t.sock then
                  w = nil
                end
              end
            end
          end
        end
      end
      if since >= 100 then w, since = nil, 0 end -- a fresh world now and then
    end
  end
  end
  if os.getenv("COOP_FUZZ") then io.write(string.format("fuzz sweep: %d messages\n", sent)) end
  assert(#failures == 0, string.format("%d different failures\n%s", #failures, table.concat(failures, "\n\n")))
end

return T
