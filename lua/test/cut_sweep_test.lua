-- SPDX-License-Identifier: GPL-3.0-or-later

-- A search for link cuts that lose or double a Pokémon, or leave a player blocked: the joint save, the trade and CONTINUE are played
-- in the simulated world (test.fake) and the link is cut at every message, in each direction, short, long or silent, also closing a
-- game at that point. What must hold afterwards is in `faults`. The regular run takes a sample; the whole search:
--   CUT_SWEEP=all lua lua/test/run.lua cut_sweep        (CUT_SWEEP=<phase>: one phase; CUT_SWEEP_PART=1/4: a part of the cases)
local F = require("test.fake")
local Coop = require("lib.coop")
local mailbox = require("lib.mailbox")
local pair_lib = require("lib.pair")
local loader = require("lib.loader")
local A = require("data.symbols").addr
local T = {}

local O, TR, SV, BOX = mailbox.OFF, mailbox.TR, mailbox.SV, mailbox.ADDR
local STEP = 0x02000100 -- unused RAM of the fake game: how far this player has played (never synced: it tells two moments apart)
-- what the games say all the time and no save, trade or checkpoint hangs on: not a place to cut
local NOISE = { pos = true, ns = true, ov = true, bz = true, ff = true, sc = true, state = true, ts = true, ru = true, pk = true, ck = true, rd = true, ping = true, create = true, join = true, leave = true }

local TAKE = { kq = true, ky = true, kg = true } -- an autosave of both: the timer's never end

-- The journal of exchanges (lib/trade.lua) is a room of three's: two who never were three may look for its file and never write it
local function pair_file(p) assert(not p:find("trades.json", 1, true), "a room of two wrote the journal: " .. p); return p end

local function memfs()
  local files = {}
  return { files = files,
    read = function(p) local v = files[p]; return type(v) == "string" and v or nil end,
    write = function(p, d) files[pair_file(p)] = d; return true end,
    remove = function(p) files[p] = nil end,
    rename = function(a, b) pair_file(b); if files[a] == nil then return false end files[b], files[a] = files[a], nil; return true end,
    exists = function(p) return files[p] ~= nil end }
end

local function with_states(env, fs)
  env.fs = fs
  env.state_save = function(path)
    local snap = {}
    for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then snap[a] = v end end
    fs.files[path] = snap
    return true
  end
  env.state_load = function(path)
    local snap = fs.files[path]
    if type(snap) ~= "table" then return false end
    for a in pairs(env.mem.bytes) do if a < 0x08000000 then env.mem.bytes[a] = nil end end
    for a, v in pairs(snap) do env.mem.bytes[a] = v end
    env.forget()
    return true
  end
end

-- The fake memory reads long ranges byte by byte, most of a frame's cost here: a range nobody wrote to since is not read again
local function fast(env)
  local m, bytes = env.mem, env.mem.bytes
  local read, clock, page, kept = m.readRange, 1, {}, {}
  function m.write8(a, v)
    v = v & 0xFF
    if bytes[a] ~= v then
      bytes[a] = v
      clock = clock + 1
      page[a >> 8] = clock
    end
  end
  function m.readRange(a, n)
    if n < 32 then return read(a, n) end
    local key = a << 16 | n
    local e = kept[key]
    if e then
      local ok = true
      for p = a >> 8, (a + n - 1) >> 8 do if (page[p] or 0) > e.at then ok = false break end end
      if ok then return e.v end
    end
    e = { v = read(a, n), at = clock }
    kept[key] = e
    return e.v
  end
  env.forget = function() kept = {} end -- the bytes were replaced behind its back
  return env
end

local function mon(pid, species)
  local z = string.rep("\0", 12)
  local base = string.rep("\0", 8) .. "NICK" .. string.rep("\255", 7) .. string.char(2) .. "OTNAME\255" .. string.rep("\0", 53)
    .. string.rep("\0", 6) .. string.pack("<I2", 10) .. string.rep("\0", 12)
  return pair_lib.mon_pack(base, pid, pid ~ 0x5A5A, { G = string.pack("<I2I2I4I4", species, 0, 100, 0), A = z, E = z, M = z })
end
-- one unique Pokémon to trade and one that stays, for each player
local OWN = { a = { mon(0x0A0A0A0A, 25), mon(0x0C0C0C0C, 129) }, b = { mon(0x0B0B0B0B, 64), mon(0x0D0D0D0D, 129) } }
local NAME = {}
for k, l in pairs(OWN) do NAME[l[1]:sub(1, 8)], NAME[l[2]:sub(1, 8)] = k:upper(), k end

local function set_party(env, list)
  for i, p in ipairs(list) do
    for k = 1, 100 do env.mem.write8(A.gPlayerParty + (i - 1) * 100 + k - 1, p:byte(k)) end
  end
  env.mem.write8(A.gPlayerPartyCount, #list)
end

local function party(env)
  local list = {}
  for i = 1, env.mem.read8(A.gPlayerPartyCount) do list[i] = env.mem.readRange(A.gPlayerParty + (i - 1) * 100, 100) end
  return list
end

local function names(list) -- "Ab": A's traded Pokémon and the one of B that stays
  local s = {}
  for i, p in ipairs(list) do s[i] = NAME[p:sub(1, 8)] or "?" end
  return table.concat(s)
end

local function num(env) return F.var(env, Coop.SAVE_VAR) end
local function other(k) return k == "a" and "b" or "a" end

-- What the game's own save writes
local function write_battery(w, k)
  local env = w.env[k]
  env.battery = { party = party(env), n = num(env), step = env.mem.read8(STEP) }
  local b, o = env.battery, w.env[other(k)].battery
  w.log[#w.log + 1] = k .. ":SAVED" .. b.n .. names(b.party)
  if o.n == b.n and o.step == b.step then -- both have it: nobody may go back past this one
    w.floor = { step = b.step, traded = NAME[(k == "a" and b or o).party[1]:sub(1, 8)] ~= "A" }
  end
end

-- The stub with a party: yes to every question, the scene swaps the slot, a save writes the battery
local function stub(w, k)
  local env = w.env[k]
  local m = env.mem
  local ui = m.read8(BOX + O.TR_UI)
  if ui ~= 0 and m.read8(BOX + O.TR_ACTIVE) == 1 then
    if ui == TR.ASK then
      m.write8(BOX + O.TR_UI, 0)
      m.write16(BOX + O.TR_ANS, 1)
      m.write8(BOX + O.TR_SEQ, (m.read8(BOX + O.TR_SEQ) + 1) & 0xFF)
      return
    end
    if ui == TR.SCENE then
      local list = party(env)
      list[m.read8(BOX + O.TR_ARG) + 1] = m.readRange(BOX + O.WILD_A, 100)
      set_party(env, list)
    elseif ui == TR.MENU or ui == TR.CHECK or ui == TR.STORE or ui == TR.TAKE then
      local list, ans = party(env), 0
      if ui == TR.MENU then ans = w.gift and 1 or 0 -- the second line gives a Pokémon
      elseif ui == TR.CHECK then ans = TR.ROOM_PARTY
      elseif ui == TR.STORE then list[#list + 1] = m.readRange(BOX + O.WILD_A, 100)
      else table.remove(list, m.read8(BOX + O.TR_POS) + 1) end
      set_party(env, list)
      m.write8(BOX + O.TR_UI, 0)
      m.write16(BOX + O.TR_ANS, ans)
      m.write8(BOX + O.TR_SEQ, (m.read8(BOX + O.TR_SEQ) + 1) & 0xFF)
      return
    elseif ui == TR.SAVE then
      write_battery(w, k)
    end
  end
  if m.read32(A.gMain) == loader.entry() and m.read8(BOX + O.SV_STATE) == SV.GO then write_battery(w, k) end
  F.stub_frame(env)
end

local function in_game(env) return env.mem.read32(A.gMain + 4) == A.CB2_Overworld | 1 end

local function continue(w, k) -- CONTINUE: the battery save is what comes back
  local env = w.env[k]
  local cb1 = env.mem.read32(A.gMain)
  F.game_boot(env, 0, 9, k == "a" and 10 or 12, 10, 1, k == "a" and 0 or 1)
  if cb1 ~= 0 then env.mem.write32(A.gMain, cb1) end
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  env.mem.write8(A.sLockFieldControls, 0)
  set_party(env, env.battery.party)
  F.set_var(env, Coop.SAVE_VAR, env.battery.n)
  env.mem.write8(STEP, env.battery.step)
end

local frame
function frame(w)
  for _, k in ipairs({ "a", "b" }) do
    if not w.dead[k] and w.c[k].sock then w.relay.pump(w.c[k].sock) end
  end
  for _, k in ipairs({ "a", "b" }) do
    local env = w.env[k]
    if not w.dead[k] then
      w.c[k]:on_frame()
      stub(w, k)
      if env.reset then -- DoSoftReset: the title, our code and mailbox gone
        env.reset, w.title[k] = nil, 20
        env.mem.write32(BOX + O.MAGIC, 0)
        env.mem.write8(BOX + O.TR_ACTIVE, 0)
        env.mem.write8(BOX + O.TR_UI, 0)
        env.mem.write32(A.gMain, A.CB1_Overworld | 1)
        env.mem.write8(A.sLockFieldControls, 0)
        env.mem.write32(A.gMain + 4, 0)
        w.log[#w.log + 1] = k .. ":RESET"
      elseif w.title[k] then
        w.title[k] = w.title[k] - 1
        if in_game(env) then w.title[k] = nil; w.log[#w.log + 1] = k .. ":CHECKPOINT"
        elseif w.title[k] <= 0 then w.title[k] = nil; continue(w, k); w.log[#w.log + 1] = k .. ":CONTINUE" .. env.battery.n end
      end
    end
  end
end

local step_frame = frame
function frame(w)
  step_frame(w)
  local k = w.press
  if k and not w.dead[k] and not w.title[k] and in_game(w.env[k]) and w.c[k].sock then
    local m = w.env[k].mem
    if m.read8(BOX + O.TR_ACTIVE) == 0 and m.read8(A.sLockFieldControls) == 0 and m.read8(BOX + O.SV_STATE) == SV.IDLE
      and m.read32(BOX + O.MAGIC) ~= 0 and m.read8(BOX + O.SV_PAIRED) == 1 then
      w.press = nil
      w.log[#w.log + 1] = k .. ":PRESS"
      w.c[k].box:set_u8("SV_STATE", SV.ASK)
    end
  end
end

local function frames(w, n) for _ = 1, n do frame(w) end end

local function close(w, k)
  if w.dead[k] then return end
  w.dead[k] = true
  w.log[#w.log + 1] = k .. ":CLOSED"
  if w.c[k].sock then w.relay.drop(w.c[k].sock) end
end

-- The app opened again: the title, the same room, and CONTINUE after `title` frames unless a checkpoint was loaded meanwhile
local function open(w, k, title)
  local old = w.env[k]
  local env = fast(F.rom_env())
  env.socket, env.tr_auto, env.battery = w.socket, true, old.battery
  with_states(env, old.fs)
  w.env[k], w.c[k], w.dead[k], w.title[k] = env, Coop.new(env), nil, title or 20
  w.c[k]:checkpoints("cp/", { fs = env.fs })
  assert(w.c[k]:join(w.room, "127.0.0.1"))
end

-- A and B together with a first checkpoint, at joint save 1. Every message that matters goes through w.on(sender, msg): false loses it
local function world()
  math.randomseed(7)
  local relay = F.relay()
  local w = { relay = relay, title = {}, dead = {}, env = {}, c = {}, log = {}, floor = { step = 1, traded = false }, sent = 0 }
  local forward = relay.handle
  function w.socket()
    local s = relay.socket()
    local shut = s.close
    -- half: the server has not noticed yet; it does when the player comes back for the seat (server.mjs, a join with its key)
    function s:close() if self.half then self.open = false else shut(self) end end
    return s
  end
  function relay.handle(s, msg)
    if msg.t == "join" then
      for _, o in ipairs({ table.unpack(relay.rooms[msg.room] or {}) }) do if o.half and o ~= s and not o.open then relay.drop(o) end end
    end
    if s.mute then return end
    local r = s.room and relay.rooms[s.room]
    if not NOISE[msg.t] and r then
      if w.on and not w.on(s.seat == 0 and "a" or "b", msg) then return end
      if s.mute then return end
    end
    if r and msg.t ~= "join" and msg.t ~= "leave" then
      for _, o in ipairs(r) do if o ~= s and (o.deaf or not o.open) then return end end
    end
    return forward(s, msg)
  end
  for _, k in ipairs({ "a", "b" }) do
    local env = fast(F.rom_env())
    w.env[k] = env
    F.game_boot(env, 0, 9, k == "a" and 10 or 12, 10, 1, k == "a" and 0 or 1)
    env.socket, env.tr_auto = w.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_var(env, Coop.SAVE_VAR, 1)
    env.mem.write8(STEP, 1)
    set_party(env, OWN[k])
    env.battery = { party = party(env), n = 1, step = 1 }
    with_states(env, memfs())
    w.c[k] = Coop.new(env)
    w.c[k]:checkpoints("cp/", { fs = env.fs })
  end
  assert(w.c.a:host("127.0.0.1"))
  frames(w, 1)
  w.room = w.c.a.room
  assert(w.c.b:join(w.room, "127.0.0.1"))
  frames(w, Coop.CP_RETRY + 10)
  assert(w.c.a:_synced() and w.c.b:_synced() and w.c.a.cp.idx.pairs[w.c.a.cp_pair].auto[1], "together, with a checkpoint")
  return w
end

-- Both players play on: a new moment in both games
local function play(w)
  for _, k in ipairs({ "a", "b" }) do
    if not w.dead[k] and in_game(w.env[k]) then w.env[k].mem.write8(STEP, w.env[k].mem.read8(STEP) + 1) end
  end
end

local function ask_save(w, k) w.c[k].box:set_u8("SV_STATE", SV.ASK) end
local function talk(w, k)
  local m = w.env[k].mem
  m.write8(A.sGlobalScriptContextStatus, 1)
  m.write8(BOX + O.TR_ACTIVE, 1)
  m.write8(BOX + O.TR_TALK, 1)
end

local function busy(w, k) -- why this player cannot go on, or nil
  local c, env = w.c[k], w.env[k]
  if w.dead[k] or w.title[k] then return "closed" end
  local m = env.mem
  if m.read8(BOX + O.TR_ACTIVE) ~= 0 then return "script" end
  if m.read8(BOX + O.SV_STATE) ~= SV.IDLE then return "saving" end
  if m.read8(A.sLockFieldControls) ~= 0 then return "locked" end
  if c.native_save then return "native_save" end
  if c.must_reload then return "must_reload" end
  if c.cp_hold then return "cp_hold" end
  if not c:_synced() then return "not synced" end
  if not c:_free_for_pair() then return "not free" end
end

-- Runs until both are free and nothing was said for a while (longer than every retry of the protocol)
local function settle(w, limit, enough)
  local quiet, last = 0, w.sent
  for _ = 1, limit or 9000, 10 do
    frames(w, 10)
    if w.sent ~= last or busy(w, "a") or busy(w, "b") then quiet, last = 0, w.sent else quiet = quiet + 10 end
    if quiet >= (enough or 720) then return true end
  end
  return false
end

-- What is wrong now, one word each
local function faults(w)
  local out = {}
  for _, k in ipairs({ "a", "b" }) do
    local t = w.c[k] and w.c[k].trade
    if t and (next(t.made) or next(t.undone)) then out[#out + 1] = "JOURNAL" end
  end
  local ba, bb = busy(w, "a"), busy(w, "b")
  if ba or bb then out[#out + 1] = "BLOCKED(" .. (ba or "-") .. "/" .. (bb or "-") .. ")" end
  if in_game(w.env.a) and in_game(w.env.b) and not (w.dead.a or w.dead.b) then
    local pa, pb = names(party(w.env.a)), names(party(w.env.b))
    local all = pa .. pb
    for _, n in ipairs({ "A", "B", "a", "b" }) do
      local _, c = all:gsub(n, "")
      if c == 0 then out[#out + 1] = "LOST" elseif c > 1 then out[#out + 1] = "DOUBLE" end
    end
    local sa, sb = w.env.a.mem.read8(STEP), w.env.b.mem.read8(STEP)
    if sa ~= sb or num(w.env.a) ~= num(w.env.b) then out[#out + 1] = "MOMENT" end
    if math.min(sa, sb) < w.floor.step or (w.floor.traded and pa:sub(1, 1) == "A") then out[#out + 1] = "WENT_BACK" end
    if #out > 0 then
      out[#out + 1] = string.format("[%s/%s step %d/%d n %d/%d]", pa, pb, sa, sb, num(w.env.a), num(w.env.b))
    end
  end
  return out
end

-- Cut the link at this moment. V: whose link goes; way: "out" (V's messages are lost first), "in" (what V should get is) or "both";
-- len: short (V notices and is back by itself; the partner hears of it only then), long (the partner is told and V stays away for
-- 2500 frames) or silent (nothing arrives for 700 frames before anyone notices)
local function cut_link(w, V, way, len)
  local s = w.c[V].sock
  if not s then return end
  s.half = len ~= "long"
  s.mute, s.deaf = way ~= "in", way ~= "out"
  w.cut = { V = V, len = len, sock = s, at = len == "silent" and 700 or 2 }
end

local function run_cut(w, apart) -- the frames until the link is back (apart: until the partner's waits are over)
  local c = w.cut
  if not c then return end
  w.cut = nil
  frames(w, c.at)
  c.sock.mute, c.sock.deaf = true, true
  if c.len == "long" or apart then w.c[c.V]:gate_reconnects(true) end
  if w.c[c.V].sock == c.sock then w.c[c.V]:disconnect("lost", "test") end
  if apart then frames(w, 1300) return end
  if c.len == "long" then
    frames(w, 2500)
    w.c[c.V]:gate_reconnects(false)
  end
end

-- Both apps opened again. how: "ab", "ba" (who comes first, long before the other) or "together"
local function reopen(w, how, title)
  if how == "together" then open(w, "a", title); open(w, "b", title)
  else
    open(w, how:sub(1, 1), title); frames(w, 420); open(w, how:sub(2, 2), title)
  end
end

--- One case. phase = { setup, go }; cut = { i (the message), V, way, len, kill, after, how }.
--- Returns nil when the phase has no message i, else the list of faults and the world
local function try(phase, cut)
  local w = world()
  if phase.setup then phase.setup(w) end
  w.log = {}
  local n, hit = 0, false
  function w.on(from, msg)
    if not TAKE[msg.t] then w.sent = w.sent + 1 end
    if hit then return true end
    n = n + 1
    if n < cut.i then w.log[#w.log + 1] = from .. ":" .. msg.t return true end
    hit = true
    w.log[#w.log + 1] = "CUT@" .. from .. ":" .. msg.t
    w.lost = from .. ":" .. msg.t
    if cut.V then cut_link(w, cut.V, cut.way, cut.len) end
    if cut.V and ((cut.way ~= "in" and cut.V == from) or (cut.way ~= "out" and cut.V ~= from)) then return false end
    return true
  end
  phase.go(w)
  for _ = 1, phase.span or 1500 do
    if hit then break end
    frame(w)
  end
  if not hit then return nil end
  -- the message got through all the same: that is the cut at the next one
  if cut.V and ((cut.way == "in" and w.lost:sub(1, 1) == cut.V) or (cut.way == "out" and w.lost:sub(1, 1) ~= cut.V)) then return false, w end
  local bad = {}
  local function check(at)
    for _, f in ipairs(faults(w)) do bad[#bad + 1] = at .. " " .. f end
    return #bad == 0
  end
  if cut.kill then
    if w.cut and w.cut.V == cut.kill then w.cut = nil end
    close(w, cut.kill)
  end
  if cut.after == "apart" then -- never together again: both close, then CONTINUE
    run_cut(w, true)
    close(w, "a"); close(w, "b")
    reopen(w, cut.how, 20)
  else
    run_cut(w)
    if cut.kill then frames(w, cut.len == "short" and 60 or 1300); open(w, cut.kill, 20) end
  end
  settle(w)
  if check(cut.after == "apart" and "continued" or "met") and cut.after ~= "apart" then
    play(w)
    close(w, "a"); close(w, "b")
    reopen(w, cut.how, 20)
    settle(w, nil, 320)
    check("then closed")
  end
  if #bad == 0 then -- and the next joint save works, and is the one both come back to
    play(w)
    ask_save(w, "a")
    settle(w, nil, 120)
    if w.floor.step ~= w.env.a.mem.read8(STEP) then bad[#bad + 1] = "next save not in both" end
    check("next save")
    if #bad == 0 then
      close(w, "b"); close(w, "a")
      reopen(w, "together", 20)
      settle(w, nil, 200)
      check("last")
    end
  end
  return bad, w
end

-- ---- the phases ------------------------------------------------------------------------------------------------

local function saved(w) -- both have a joint save of what they have now
  play(w); ask_save(w, "a"); settle(w)
  assert(w.floor.step == 2, "a joint save before the phase")
  play(w)
end

local function lose(w, kind, V, len) -- the next message of this kind is lost, and V's link with it
  local hit
  function w.on(from, msg)
    w.sent = w.sent + 1
    if hit or msg.t ~= kind then return true end
    hit = true
    cut_link(w, V, "both", len)
    return false
  end
  for _ = 1, 1500 do frame(w); if hit then break end end
  assert(hit, kind .. " was on its way")
end

-- A trade whose link went down at `kind`; both closed apart from each other
local function trade_apart(kind, V)
  return function(w)
    talk(w, "a"); lose(w, kind, V, "long")
    run_cut(w, true)
    close(w, "a"); close(w, "b")
  end
end

local function both_open(how) return function(w) reopen(w, how, 20) end end
local function one_open(k) return function(w) close(w, k); frames(w, 300); open(w, k, 20) end end

local PHASES = {
  { name = "save host", go = function(w) play(w); ask_save(w, "a") end },
  { name = "save guest", go = function(w) play(w); ask_save(w, "b") end },
  { name = "save both at once", go = function(w) play(w); ask_save(w, "a"); ask_save(w, "b") end },
  { name = "trade host", go = function(w) play(w); talk(w, "a") end },
  { name = "trade guest", go = function(w) play(w); talk(w, "b") end },
  { name = "gift host", go = function(w) w.gift = true; play(w); talk(w, "a") end },
}
for _, how in ipairs({ "ab", "ba", "together" }) do
  PHASES[#PHASES + 1] = { name = "continue " .. how, setup = function(w) saved(w); close(w, "a"); close(w, "b") end, go = both_open(how) }
  PHASES[#PHASES + 1] = { name = "continue after a cut trade " .. how, setup = trade_apart("sg", "a"), go = both_open(how) }
end
for _, k in ipairs({ "a", "b" }) do
  PHASES[#PHASES + 1] = { name = "continue only " .. k, setup = saved, go = one_open(k) }
  PHASES[#PHASES + 1] = { name = "continue only " .. k .. " after a cut trade", go = one_open(k),
    setup = function(w) play(w); talk(w, "a"); lose(w, "sr", "a", "short"); run_cut(w); settle(w) end }
end
-- a checkpoint from before a trade both saved, loaded by agreement
local function load_by(k)
  return function(w)
    w.floor = { step = 0, traded = false }
    local list = w.c.a.cp.idx.pairs[w.c.a.cp_pair].auto
    local id = list[#list].id
    assert(w.c[k]:cp_load(id))
    if k == "b" then
      for _ = 1, 60 do frame(w); if w.c.a.cp_req then break end end
      if w.c.a.cp_req then w.c.a:cp_answer(true) end
    end
  end
end
for _, k in ipairs({ "a", "b" }) do
  PHASES[#PHASES + 1] = { name = "load by " .. k, go = load_by(k),
    setup = function(w) play(w); talk(w, "a"); settle(w); assert(w.floor.traded, "traded and saved"); play(w) end }
end

-- every cut at message i (from: who sends it is not known before, so both ends are tried)
local function cuts(i, full)
  local out = {}
  for _, V in ipairs({ "a", "b" }) do
    for _, way in ipairs({ "out", "in", "both" }) do
      for _, len in ipairs({ "short", "long", "silent" }) do
        out[#out + 1] = { i = i, V = V, way = way, len = len, after = "meet", how = i % 2 == 0 and "ab" or "ba" }
      end
      out[#out + 1] = { i = i, V = V, way = way, len = "long", after = "apart", how = i % 2 == 0 and "ab" or "ba" }
      if full then out[#out + 1] = { i = i, V = V, way = way, len = "long", after = "apart", how = "together" } end
    end
    out[#out + 1] = { i = i, kill = V, len = "short", after = "meet", how = "ab" }
    out[#out + 1] = { i = i, kill = V, len = "long", after = "meet", how = "ba" }
  end
  return out
end

local function show(c)
  return string.format("i%d %s %s", c.i, c.kill and "kill " .. c.kill .. " " .. c.len or c.V .. " " .. c.way .. " " .. c.len, c.after .. " " .. c.how)
end

-- pairs of cuts: a trade cut at one message and the save (or the trade back) after it cut at another
local function second(first, go, name)
  return { name = name, go = function(w) play(w); go(w) end, setup = function(w)
    play(w); talk(w, "a")
    local n, hit = 0, false
    function w.on(_, _)
      w.sent = w.sent + 1
      if hit then return true end
      n = n + 1
      if n < first.i then return true end
      hit = true
      cut_link(w, first.V, "both", first.len)
      return false
    end
    for _ = 1, 1500 do frame(w); if hit then break end end
    if first.after == "apart" then
      run_cut(w, true); close(w, "a"); close(w, "b"); reopen(w, "ab", 20)
    else run_cut(w) end
    settle(w)
    w.floor.traded = false -- a second trade undoes the first; what is in one game only is still looked for
  end }
end

-- a second cut while the first is still being repaired: j counts the messages after the link is back. press: this player saves with
-- START > SAVE the moment the game lets them
local function repair(first, start, press)
  return { name = string.format("repair %s i%d %s %s press %s", start, first.i, first.V, first.len, press or "-"), span = 1500,
    go = function(w) w.press = press end,
    setup = function(w)
      play(w)
      local n, hit = 0, false
      function w.on(_, _)
        if hit then return true end
        n = n + 1
        if n < first.i then return true end
        hit = true
        cut_link(w, first.V, "both", first.len)
        return false
      end
      if start:sub(1, 5) == "trade" then talk(w, start:sub(7)) else ask_save(w, start:sub(6)) end
      for _ = 1, 1500 do frame(w); if hit then break end end
      run_cut(w)
      play(w)
    end }
end

-- CONTINUE with two batteries of different joint saves (or of the same), and a player who starts something `delay` frames after being
-- back: act "save" (START > SAVE) or "talk" (a trade)
local function hurried(c)
  local w = world()
  if c.setup == "trade" then trade_apart("sg", "a")(w) else saved(w); close(w, "a"); close(w, "b") end
  w.log = {}
  function w.on(from, msg)
    w.sent = w.sent + 1
    if #w.log < 60 and not TAKE[msg.t] and msg.t ~= "hi" then w.log[#w.log + 1] = from .. ":" .. msg.t end
    return true
  end
  if c.how == "together" then open(w, "a", 20); open(w, "b", 20)
  else open(w, c.how:sub(1, 1), 20); frames(w, 420); open(w, c.how:sub(2, 2), 20) end
  local back
  for i = 1, 700 do
    frame(w)
    if not back and not w.title[c.who] then back = i end
    if back and i == back + c.delay then
      w.log[#w.log + 1] = c.who .. ":" .. c.act:upper()
      if c.act == "save" then ask_save(w, c.who) else talk(w, c.who) end
    end
  end
  settle(w, nil, 320)
  return faults(w), w
end

local WIDE, PART = os.getenv("CUT_SWEEP"), os.getenv("CUT_SWEEP_PART") or "1/1"
local part, parts = PART:match("^(%d+)/(%d+)$")
part, parts = tonumber(part) or 1, tonumber(parts) or 1

local function phase(name)
  for _, p in ipairs(PHASES) do if p.name == name then return p end end
  error("no phase " .. name)
end

local function clean(name, cut)
  local bad, w = try(phase(name), cut)
  assert(bad ~= nil, name .. ", " .. show(cut) .. ": no such message")
  assert(not bad or #bad == 0, bad and name .. ", " .. show(cut) .. " (" .. tostring(w.lost) .. "): " .. table.concat(bad, " ") .. "\n  " .. table.concat(w.log, " "))
end

-- A red whose cause is known and not fixed yet. It must still fail: once the fix is in, this says so and the mark goes (known -> green)
local function known(cause, bad, w)
  assert(#bad > 0, "no longer fails, take the known mark off: " .. cause)
  assert(table.concat(bad, " "):find("DOUBLE", 1, true) or table.concat(bad, " "):find("WENT_BACK", 1, true), table.concat(w.log, " "))
end

function T.cut_sweep_sample()
  clean("save host", { i = 3, V = "a", way = "out", len = "long", after = "meet", how = "ba" })
  clean("save guest", { i = 3, V = "b", way = "both", len = "short", after = "apart", how = "ab" })
  clean("trade host", { i = 9, V = "a", way = "in", len = "short", after = "meet", how = "ba" })
  clean("trade guest", { i = 9, V = "b", way = "both", len = "long", after = "apart", how = "ba" })
  clean("gift host", { i = 5, V = "a", way = "both", len = "long", after = "meet", how = "ab" })
  clean("continue after a cut trade ab", { i = 4, V = "b", way = "both", len = "short", after = "meet", how = "ab" })
  clean("load by a", { i = 1, V = "a", way = "both", len = "short", after = "meet", how = "ab" })
end

local function green(bad, w) assert(#bad == 0, table.concat(bad, " ") .. "\n  " .. table.concat(w.log, " ")) end

-- The host waits up to 120 frames for the partner's joint-save number with its CONTINUE already played (Coop:_cp_hold_keeps): a save
-- or a trade meanwhile would save the two moments together, one Pokémon doubled and the other gone for good
function T.no_save_or_trade_while_the_load_is_held()
  for _, act in ipairs({ "save", "talk" }) do green(hurried({ setup = "trade", how = "ba", delay = 100, who = "a", act = act })) end
end

-- The guest's trade menu is open when the host asks for the load ("kn"): "kd" says busy, and it is asked again
function T.a_load_refused_by_a_busy_guest_is_asked_again()
  green(hurried({ setup = "trade", how = "together", delay = 5, who = "b", act = "talk" }))
end

-- A room of two journals nothing: the whole trade, both saves, the app closed and opened again, and a gift (memfs and faults watch it)
function T.two_players_keep_no_journal()
  for _, act in ipairs({ "trade", "gift" }) do
    for _, shut in ipairs({ 5, 40, 700 }) do -- frames from the talk to closing the app: before, during and after the exchange
      local w = world()
      play(w)
      w.gift = act == "gift" or nil
      talk(w, "a")
      frames(w, shut)
      for _, k in ipairs({ "a", "b" }) do close(w, k) end
      reopen(w, "together", 20)
      settle(w)
      for _, k in ipairs({ "a", "b" }) do
        local t = w.c[k].trade
        assert(w.c[k].trio == false and next(t.made) == nil and next(t.undone) == nil and t.path == nil and t.fs == nil, k)
        for p in pairs(w.env[k].fs.files) do pair_file(p) end
      end
      green(faults(w), w)
    end
  end
end

-- A checkpoint from before a trade is loaded by one game only, and both are closed before saving: CONTINUE goes back to the save that
-- has the trade. The journal made it again there, one Pokémon doubled
function T.a_trade_undone_by_a_checkpoint_is_not_made_again_on_the_save_that_has_it()
  green(try(phase("load by a"), { i = 5, V = "a", way = "in", len = "long", after = "apart", how = "together" }))
  green(try(phase("load by a"), { i = 5, V = "b", way = "both", len = "silent", after = "meet", how = "ba" }))
  green(try(phase("load by a"), { i = 3, kill = "a", len = "long", after = "meet", how = "ba" }))
end

-- The link dies unnoticed for longer than the host waits for the load's answer: the load is still owed, though the next hello finds
-- the same two lives as before
function T.a_load_given_up_on_a_silent_link_is_asked_again()
  green(try(phase("continue after a cut trade ab"), { i = 4, V = "a", way = "out", len = "silent", after = "meet", how = "ab" }))
end

-- The checkpoint after a cut trade was not filed yet when the next save was cut too: both go back to before the trade. Nothing is
-- lost or doubled, the trade both had saved is undone
function T.known_back_past_a_trade_both_saved()
  known("no checkpoint of the save both have", try(repair({ i = 12, V = "b", len = "long" }, "trade a", "b"),
    { i = 7, V = "a", way = "both", len = "long", after = "apart", how = "ab" }))
end

-- The whole search: every phase, every message, every kind of cut; then CONTINUE with a hurried player. Reds are listed, not raised
if WIDE then
  function T.wide_sweep()
    local at, red = 0, 0
    local function mine() at = at + 1; return at % parts == part % parts end
    local function say(...) print(table.concat({ ... }, " | ")); io.stdout:flush() end
    for _, p in ipairs(PHASES) do
      if WIDE == "all" or WIDE == p.name then
        local tried, bads = 0, 0
        for i = 1, 40 do
          local reached = false
          for _, c in ipairs(cuts(i, true)) do
            if mine() then
              local bad, w = try(p, c)
              if bad ~= nil then reached = true end
              if bad then
                tried = tried + 1
                if #bad > 0 then bads = bads + 1; say("RED", p.name, show(c), w.lost, table.concat(bad, " ")) end
              end
            end
          end
          if not reached and parts < 8 then break end
        end
        red = red + bads
        say("PHASE", p.name, tried .. " cuts", bads .. " red")
      end
    end
    if WIDE == "all" or WIDE == "hurried" then
      local tried, bads = 0, 0
      for _, setup in ipairs({ "trade", "save" }) do
        for _, how in ipairs({ "ba", "ab", "together" }) do
          for _, delay in ipairs({ 0, 20, 42, 59, 90, 160, 183 }) do
            for _, who in ipairs({ "a", "b" }) do
              for _, act in ipairs({ "save", "talk" }) do
                if mine() then
                  local bad = hurried({ setup = setup, how = how, delay = delay, who = who, act = act })
                  tried = tried + 1
                  if #bad > 0 then bads = bads + 1; say("RED", "hurried", setup, how, delay, who, act, table.concat(bad, " ")) end
                end
              end
            end
          end
        end
      end
      red = red + bads
      say("PHASE", "hurried", tried .. " cases", bads .. " red")
    end
    say("TOTAL", red .. " red")
  end
end

if CUT_SWEEP_TOOLS then T._ = { hurried = hurried, repair = repair, world = world, try = try, frames = frames, settle = settle, faults = faults, ask_save = ask_save, talk = talk, play = play,
  cut_link = cut_link, run_cut = run_cut, close = close, reopen = reopen, open = open, party = party, names = names, busy = busy,
  PHASES = PHASES, cuts = cuts, show = show, second = second, lose = lose, saved = saved } end

return T
