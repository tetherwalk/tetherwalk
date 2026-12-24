-- SPDX-License-Identifier: GPL-3.0-or-later

-- A trade or a gift in a room of three, with link cuts and resets: at message k of the exchange and the save after it, the players in
-- `who` lose their link, one player may reset meanwhile, and everybody does what the games then ask. In the end each Pokémon is in
-- one game only and nobody is blocked. The regular run takes the cases that once doubled or lost one; the whole search:
--   CUT_SWEEP=ab lua lua/test/run.lua trio_trade_cut     (whose links are cut; CUT_SWEEP_GIFT=1: a gift instead of a trade)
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

local function memfs()
  local files = {}
  return { files = files,
    read = function(p) local v = files[p]; return type(v) == "string" and v or nil end,
    write = function(p, d) files[p] = d; return true end,
    remove = function(p) files[p] = nil end,
    rename = function(a, b) if files[a] == nil then return false end files[b], files[a] = files[a], nil; return true end,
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
local OWN = { a = { mon(0x0A0A0A0A, 25), mon(0x0C0C0C0C, 129) }, b = { mon(0x0B0B0B0B, 64), mon(0x0D0D0D0D, 129) }, c = { mon(0x0E0E0E0E, 66), mon(0x0F0F0F0F, 129) } }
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
  local b, o = env.battery, w.env[other(k)].battery or env.battery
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
  F.game_boot(env, 0, 9, ({ a = 10, b = 12, c = 14 })[k], 10, 1, k == "b" and 1 or 0)
  if cb1 ~= 0 then env.mem.write32(A.gMain, cb1) end
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  env.mem.write8(A.sLockFieldControls, 0)
  set_party(env, env.battery.party)
  F.set_var(env, Coop.SAVE_VAR, env.battery.n)
  env.mem.write8(STEP, env.battery.step)
end

local frame
function frame(w)
  for _, k in ipairs({ "a", "b", "c" }) do
    if not w.dead[k] and w.c[k].sock then w.relay.pump(w.c[k].sock) end
  end
  for _, k in ipairs({ "a", "b", "c" }) do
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
  local relay = F.trio_relay()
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
      if w.on and not w.on(({ [0] = "a", "b", "c" })[s.seat], msg) then return end
      if s.mute then return end
    end
    if r and msg.t ~= "join" and msg.t ~= "leave" then
      for _, o in ipairs(r) do if o ~= s and (o.deaf or not o.open) then return end end
    end
    return forward(s, msg)
  end
  for _, k in ipairs({ "a", "b", "c" }) do
    local env = fast(F.rom_env())
    w.env[k] = env
    F.game_boot(env, 0, 9, ({ a = 10, b = 12, c = 14 })[k], 10, 1, k == "b" and 1 or 0)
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
  assert(w.c.a:host("127.0.0.1", nil, 3))
  frames(w, 1)
  w.room = w.c.a.room
  for i, k in ipairs({ "b", "c" }) do
    local c = w.c[k]
    assert(c:connect("127.0.0.1")); c.joining = { addr = "127.0.0.1", room = w.room }; c:install(); c:send({ t = "join", room = w.room, seat = i }); frames(w, 5)
  end
  frames(w, Coop.CP_RETRY + 10)
  assert(w.c.a:_synced() and w.c.b:_synced() and w.c.c:_synced() and w.c.a.cp.idx.pairs[w.c.a.cp_pair].auto[1], "together, with a checkpoint")
  return w
end

-- Both players play on: a new moment in both games
local function play(w)
  for _, k in ipairs({ "a", "b", "c" }) do
    if not w.dead[k] and in_game(w.env[k]) then w.env[k].mem.write8(STEP, w.env[k].mem.read8(STEP) + 1) end
  end
end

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

local KEYS = { "a", "b", "c" }
local function state(w)
  local out = {}
  for i, k in ipairs(KEYS) do out[i] = (busy(w, k) or "ok") .. "/" .. names(party(w.env[k])) .. "/n" .. num(w.env[k]) .. "/s" .. w.env[k].mem.read8(STEP) end
  return table.concat(out, " ")
end
-- the pair p (who talks first) trades; at message k of the save (or trade) the seats of `cut` lose their link; rs resets meanwhile
-- shut: those seats' apps are closed and opened again, instead of a cut link
local function one(p, k, cut, len, rs, gift, again, shut)
  local w = world()
  w.gift = gift
  play(w)
  local n, hit = 0, false
  w.on = function(from, msg)
    if hit then if not shut then for _, x in ipairs(cut) do if from == x then return false end end end return true end
    if msg.t:sub(1, 1) ~= "t" and msg.t:sub(1, 1) ~= "s" then return true end
    n = n + 1
    if n < k then return true end
    hit = msg.t .. ":" .. from
    if shut then return true end
    for _, x in ipairs(cut) do w.c[x].sock.deaf = true end
    for _, x in ipairs(cut) do if from == x then return false end end
    return true
  end
  talk(w, p)
  for _ = 1, 1500 do if hit then break end frames(w, 1) end
  if not hit then return nil end
  frames(w, 2)
  w.on = nil
  for _, x in ipairs(cut) do
    if shut then close(w, x); goto next_seat end
    w.c[x]:gate_reconnects(true)
    w.relay.drop(w.c[x].sock); w.c[x]:disconnect("lost", "test")
    ::next_seat::
  end
  if rs then frames(w, 30); w.env[rs].reset = true end
  frames(w, len)
  for _, x in ipairs(cut) do if shut then open(w, x) else w.c[x]:gate_reconnects(false) end end
  local calm = 0
  for _ = 1, 400 do
    frames(w, 10)
    if again then -- reset once more in the middle of the exchange being made again
      for _, x in ipairs(KEYS) do
        local s = w.c[x].trade.s
        if s and s.role == "R" and s.kind then w.env[x].reset, again = true, false; break end
      end
    end
    calm = (busy(w, "a") or busy(w, "b") or busy(w, "c")) and 0 or calm + 10
    if calm >= 300 then break end
  end
  local all, bad = "", {}
  for _, x in ipairs(KEYS) do all = all .. names(party(w.env[x])); if busy(w, x) then bad[#bad + 1] = "BLOCKED" end end
  for _, x in ipairs({ "A", "B", "C", "a", "b", "c" }) do
    local _, c = all:gsub(x, "")
    if c == 0 then bad[#bad + 1] = "LOST" .. x elseif c > 1 then bad[#bad + 1] = "DOUBLE" .. x end
  end
  return #bad == 0 and "ok" or table.concat(bad, " ") .. " | " .. hit .. " | " .. state(w)
end
local function split(s) local t = {}; for c in s:gmatch("%a") do t[#t + 1] = c end return t end
-- What went wrong in the case, or "ok"; nil: the exchange has no message k
local function case(p, k, who, len, rs, gift, again, shut) return one(p, k, split(who), len, rs, gift, again, shut) end

local function check(list)
  for _, c in ipairs(list) do
    local got = case(table.unpack(c, 1, 8))
    assert(got == "ok", string.format("%s, message %d, cut %s for %d, reset %s: %s", c[1], c[2], c[3], c[4], tostring(c[5]), tostring(got)))
  end
end

-- The partner leads the save after the trade: it has saved, its link goes, and the first player or the third one resets
function T.trade_kept_by_the_partner_only() check({ { "a", 10, "b", 60, "a" }, { "a", 10, "b", 60, "c" } }) end
-- The same with the room's host as the partner
function T.trade_kept_by_the_host_only() check({ { "b", 9, "a", 60, "a" }, { "b", 9, "a", 60, "b" }, { "b", 9, "a", 60, "c" } }) end
-- The two that are together load their checkpoint while the partner, whose save has the trade, is away
function T.trade_kept_by_a_partner_away() check({ { "a", 10, "ab", 60, "c" }, { "b", 10, "ac", 700, "c" }, { "a", 10, "bc", 700, "c" } }) end
function T.a_reset_while_it_is_made_again() check({ { "a", 10, "b", 60, "a", false, true }, { "b", 9, "a", 60, "b", true, true } }) end
-- A commit that came while this game was at its title: made once by the game loaded, not twice
function T.a_commit_heard_before_the_load() for _ = 1, 4 do check({ { "b", 5, "ab", 60, "c" } }) end end
function T.gift_kept_by_the_partner_only() check({ { "a", 10, "b", 60, "a", true }, { "b", 9, "a", 60, "b", true } }) end
-- The app closed between the two saves and opened again: the exchange is remembered in the checkpoint folder
function T.trade_with_the_app_closed()
  local t = {}
  for i, c in ipairs({ { "a", 9, "a" }, { "b", 10, "a" }, { "a", 10, "b" }, { "c", 9, "c" } }) do
    t[i] = { c[1], c[2], c[3], 60, nil, i == 4, false, true }
  end
  check(t)
end
-- A journal cut short or full of nonsense: nothing is read from it, and the app opens
function T.a_damaged_journal_is_ignored()
  for _, text in ipairs({ "{", "[]", '{"made":[7,{"s":"x"}],"open":[{"s":3,"kind":"mon","mon":"zz","at":1}]}', '{"made":{"a":1},"open":[]}' }) do
    local w = world()
    w.env.a.fs.write("cp2/trades.json", text)
    w.c.a.trade:open("cp2/", w.env.a.fs)
    assert(next(w.c.a.trade.made) == nil and next(w.c.a.trade.undone) == nil, text)
  end
end
-- The same game in a room of two afterwards: the journal closes as it is on disk, and a room of three opens it again
function T.the_journal_is_a_room_of_threes()
  local w = world()
  local c, fs = w.c.a, w.env.a.fs
  local t = c.trade
  assert(c.trio and t.path == "cp/trades.json")
  t:_note_made(5, { kind = "item", item = 13, name = "\1\255", gives = true })
  assert(t.made[5] and t.dirty, "three: noted")
  c.trio = false
  t:room()
  local kept = fs.read("cp/trades.json")
  assert(kept and next(t.made) == nil and t.path == nil, "two: closed, with what it had on disk")
  t:_note_made(6, { kind = "item", item = 13, name = "\1\255", gives = true })
  t:saved(9); t:went_back(1); t:prune(1); t:open("cp/", fs)
  assert(next(t.made) == nil and next(t.undone) == nil and not t.dirty and t.went == nil and fs.read("cp/trades.json") == kept, "two: nothing noted")
  c.trio = true
  t:room()
  assert((t.made[5] or t.undone[5]) and not (t.made[6] or t.undone[6]), "three again: read back")
end
-- One loads an older save while the other two are ahead: they go back once, not one after another for ever
function T.going_back_ends() check({ { "c", 8, "b", 60, nil, false, false, true }, { "b", 8, "c", 60, nil, false, false, true } }) end

if os.getenv("CUT_SWEEP") and os.getenv("CUT_SWEEP") ~= "all" then
  function T.sweep()
    local who, bad = os.getenv("CUT_SWEEP"), {}
    for _, p in ipairs(KEYS) do
      for k = 1, 60 do
        for _, len in ipairs({ 60, 700 }) do
          for _, rs in ipairs({ "", "a", "b", "c" }) do
            local got = case(p, k, who, len, rs ~= "" and rs or nil, os.getenv("CUT_SWEEP_GIFT") == "1", false, os.getenv("CUT_SWEEP_SHUT") == "1")
            if not got then goto next_p end
            if got ~= "ok" then bad[#bad + 1] = string.format("%s k=%d len=%d rs=%s %s", p, k, len, rs, got) end
          end
        end
      end
      ::next_p::
    end
    assert(#bad == 0, "\n" .. table.concat(bad, "\n"))
  end
end

return T
