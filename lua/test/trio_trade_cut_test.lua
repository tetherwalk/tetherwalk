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

-- The PC: the first PC_ROOM places of box 1, after currentBox
local STORAGE_PTR, PC, PC_ROOM = require("lib.names")("gPokemonStoragePtr"), 0x02030004, 6
local function pc(env)
  local list = {}
  for i = 0, PC_ROOM - 1 do
    local p = env.mem.readRange(PC + i * 80, 80)
    if p:sub(1, 8) ~= ("\0"):rep(8) then list[#list + 1] = p .. OWN.a[1]:sub(81) end -- as the game fills in what a box does not keep
  end
  return list
end
-- With `packed`, as on Radical Red: the game's PC is one of packed records behind a table of pointers, and only the test uses the other
local packed, K = false, require("data.symbols").const
local RR = dofile("lua/data/rr41/symbols.lua").const
local PACKED = { MON_PLAIN = 1, CFRU_PC_TABLE = 0x02035000, CFRU_PC_BOXES = 2, CFRU_PC_SLOTS = PC_ROOM, CFRU_PC_SIZE = RR.CFRU_PC_SIZE,
  CFRU_PC_SPECIES = RR.CFRU_PC_SPECIES }
local function set_packed(env, list)
  local m = env.mem
  for b = 0, 1 do
    local box = 0x02034000 + b * 0x400
    m.write32(PACKED.CFRU_PC_TABLE + b * 4, box)
    for i = 0, PC_ROOM - 1 do
      local p, a = b == 1 and list[i + 1], box + i * PACKED.CFRU_PC_SIZE
      local r = p and p:sub(1, 28) .. string.pack("<I2", require("lib.mon").species(p)) or ""
      r = r .. ("\0"):rep(PACKED.CFRU_PC_SIZE - #r)
      for k = 1, #r do m.write8(a + k - 1, r:byte(k)) end
    end
  end
end
local function set_pc(env, list)
  if packed then set_packed(env, list) end
  env.mem.write32(STORAGE_PTR, PC - 4)
  for i = 0, PC_ROOM - 1 do
    local p = list[i + 1] or ("\0"):rep(80)
    for k = 1, 80 do env.mem.write8(PC + i * 80 + k - 1, p:byte(k)) end
  end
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
  env.battery = { party = party(env), pc = pc(env), n = num(env), step = env.mem.read8(STEP) }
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
    if ui == TR.PARTY_MENU and #party(env) == 1 then -- the last one cannot be given: this player closes the menu
      m.write8(BOX + O.TR_UI, 0)
      m.write16(BOX + O.TR_ANS, 7)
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
      elseif ui == TR.CHECK then ans = w.to_pc and TR.ROOM_PC or TR.ROOM_PARTY
      elseif ui == TR.STORE and w.to_pc then
        local box = pc(env)
        box[#box + 1] = m.readRange(BOX + O.WILD_A, 100)
        set_pc(env, box)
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

local KEYS = { "a", "b", "c" } -- who plays: world(2) leaves out C
local function in_game(env) return env.mem.read32(A.gMain + 4) == A.CB2_Overworld | 1 end

local function continue(w, k) -- CONTINUE: the battery save is what comes back
  local env = w.env[k]
  local cb1 = env.mem.read32(A.gMain)
  F.game_boot(env, 0, 9, ({ a = 10, b = 12, c = 14 })[k], 10, 1, k == "b" and 1 or 0)
  if cb1 ~= 0 then env.mem.write32(A.gMain, cb1) end
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  env.mem.write8(A.sLockFieldControls, 0)
  set_party(env, env.battery.party)
  set_pc(env, env.battery.pc or {})
  F.set_var(env, Coop.SAVE_VAR, env.battery.n)
  env.mem.write8(STEP, env.battery.step)
end

local frame
function frame(w)
  for _, k in ipairs(KEYS) do
    if not w.dead[k] and w.c[k].sock then w.relay.pump(w.c[k].sock) end
  end
  for _, k in ipairs(KEYS) do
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
local function world(n)
  math.randomseed(7)
  KEYS = n == 2 and { "a", "b" } or { "a", "b", "c" }
  local relay = n == 2 and F.relay() or F.trio_relay()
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
  for _, k in ipairs(KEYS) do
    local env = fast(F.rom_env())
    w.env[k] = env
    F.game_boot(env, 0, 9, ({ a = 10, b = 12, c = 14 })[k], 10, 1, k == "b" and 1 or 0)
    env.socket, env.tr_auto = w.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_var(env, Coop.SAVE_VAR, 1)
    env.mem.write8(STEP, 1)
    set_party(env, OWN[k])
    set_pc(env, {})
    env.battery = { party = party(env), n = 1, step = 1 }
    with_states(env, memfs())
    w.c[k] = Coop.new(env)
    w.c[k]:checkpoints("cp/", { fs = env.fs })
  end
  assert(w.c.a:host("127.0.0.1", nil, n ~= 2 and 3 or nil))
  frames(w, 1)
  w.room = w.c.a.room
  if n == 2 then assert(w.c.b:join(w.room, "127.0.0.1")) end
  for i, k in ipairs(n == 2 and {} or { "b", "c" }) do
    local c = w.c[k]
    assert(c:connect("127.0.0.1")); c.joining = { addr = "127.0.0.1", room = w.room }; c:install(); c:send({ t = "join", room = w.room, seat = i }); frames(w, 5)
  end
  frames(w, Coop.CP_RETRY + 10)
  for _, k in ipairs(KEYS) do assert(w.c[k]:_synced(), k .. " is not together with the others") end
  assert(w.c.a.cp.idx.pairs[w.c.a.cp_pair].auto[1], "together, with a checkpoint")
  return w
end

-- Both players play on: a new moment in both games
local function play(w)
  for _, k in ipairs(KEYS) do
    if not w.dead[k] and in_game(w.env[k]) then w.env[k].mem.write8(STEP, w.env[k].mem.read8(STEP) + 1) end
  end
end

local function talk(w, k, ghost)
  local m = w.env[k].mem
  m.write8(A.sGlobalScriptContextStatus, 1)
  m.write8(BOX + O.TR_ACTIVE, 1)
  m.write8(BOX + O.TR_TALK, ghost or 1)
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

local function state(w)
  local out = {}
  for i, k in ipairs(KEYS) do out[i] = (busy(w, k) or "ok") .. "/" .. names(party(w.env[k])) .. "+" .. names(pc(w.env[k])) .. "/n" .. num(w.env[k]) .. "/s" .. w.env[k].mem.read8(STEP) end
  return table.concat(out, " ")
end
-- the pair p (who talks first) trades; at message k of the save (or trade) the seats of `cut` lose their link; rs resets meanwhile
-- shut: those seats' apps are closed and opened again, instead of a cut link
local function one(p, k, cut, len, rs, gift, again, shut, caught)
  local w = world()
  if caught then w.env.a.battery = { party = { OWN.a[2] }, pc = {}, n = 1, step = 1 } end -- caught since a's last save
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
local function case(p, k, who, len, rs, gift, again, shut, caught) return one(p, k, split(who), len, rs, gift, again, shut, caught) end

local function check(list)
  for _, c in ipairs(list) do
    local got = case(table.unpack(c, 1, 9))
    assert(got == "ok", string.format("%s, message %d, cut %s for %d, reset %s: %s", c[1], c[2], c[3], c[4], tostring(c[5]), tostring(got)))
  end
end

-- The partner leads the save after the trade: it has saved, its link goes, and the first player or the third one resets
function T.trade_kept_by_the_partner_only() check({ { "a", 10, "b", 60, "a" }, { "a", 10, "b", 60, "c" } }) end
-- The same with the room's host as the partner
function T.trade_kept_by_the_host_only() check({ { "b", 9, "a", 60, "a" }, { "b", 9, "a", 60, "b" }, { "b", 9, "a", 60, "c" } }) end
-- The two that are together load their checkpoint while the partner, whose save has the trade, is away
function T.trade_kept_by_a_partner_away() check({ { "a", 10, "ab", 60, "c" }, { "b", 10, "ac", 700, "c" }, { "a", 10, "bc", 700, "c" } }) end
-- What the first player gave was caught since its last save, and only the partner's save has the trade: made again, though the
-- game that was loaded does not have it (not made again, what the partner gave would be in no game at all)
function T.a_trade_of_a_pokemon_caught_since_the_save()
  local t = {}
  for i, k in ipairs({ 9, 10, 11, 12, 13 }) do t[i] = { "a", k, "ab", i % 2 == 0 and 60 or 700, "a", false, false, false, true } end
  check(t)
end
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
-- Player p asks for the first checkpoint (op "load") or a slot (op "save") after playing on; at the exchange's message k the seats of
-- `cut` lose their link for len frames and rs resets meanwhile. "ok": all three free, at one moment of the game and one joint number
local function checkpoint_cut(op, p, k, cut, len, rs)
  local w = world()
  frames(w, 700)
  local id = w.c.a.cp.idx.pairs[w.c.a.cp_pair].auto[1].id
  play(w)
  frames(w, 30)
  local n, hit = 0, false
  w.on = function(from, msg)
    if not hit then
      if msg.t:sub(1, 1) ~= "k" then return true end
      n = n + 1
      if n < k then return true end
      hit = msg.t .. ":" .. from
      for _, x in ipairs(cut) do w.c[x].sock.deaf = true end
    end
    for _, x in ipairs(cut) do if from == x then return false end end
    return true
  end
  local function step(count) -- the host says yes to a guest's request
    if w.c.a.cp_req then w.c.a:cp_answer(true) end
    frames(w, count)
  end
  local ok, why
  if op == "load" then ok, why = w.c[p]:cp_load(id) else ok, why = w.c[p]:cp_save(1) end
  assert(ok, why)
  for _ = 1, 900 do if hit then break end step(1) end
  if not hit then return nil end
  frames(w, 2)
  w.on = nil
  for _, x in ipairs(cut) do
    w.c[x]:gate_reconnects(true)
    w.relay.drop(w.c[x].sock); w.c[x]:disconnect("lost", "test")
  end
  if rs then frames(w, 30); w.env[rs].reset = true end
  for _ = 1, len do step(1) end
  for _, x in ipairs(cut) do w.c[x]:gate_reconnects(false) end
  local calm = 0
  for _ = 1, 400 do
    step(10)
    calm = (busy(w, "a") or busy(w, "b") or busy(w, "c")) and 0 or calm + 10
    if calm >= 300 then break end
  end
  local same = calm >= 300
  for _, x in ipairs(KEYS) do
    same = same and w.env[x].mem.read8(STEP) == w.env.a.mem.read8(STEP) and num(w.env[x]) == num(w.env.a)
  end
  return same and "ok" or hit .. " | " .. state(w)
end
-- The host's link goes as it prepares a load and a partner resets: the host goes back too once it returns, no load of its own waiting
function T.a_load_cut_before_it_was_asked()
  for _, c in ipairs({ { "a", 5, "b" }, { "a", 700, "c" }, { "b", 5, "c" } }) do
    local got = checkpoint_cut("load", c[1], 1, { "a" }, c[2], c[3])
    assert(got == "ok", string.format("load by %s, cut for %d, reset %s: %s", c[1], c[2], c[3], tostring(got)))
  end
end
-- Cut in the middle of the load, the players reset and come back one after another: the first two in go on from the newest checkpoint,
-- and the third is brought to it too, by itself, without sending the others back
function T.the_third_back_is_brought_to_the_same_checkpoint()
  for _, c in ipairs({ { "a", 4, { "b", "c" }, "a" }, { "a", 5, { "b", "c" }, "a" }, { "b", 7, { "b", "c" }, "a" } }) do
    local got = checkpoint_cut("load", c[1], c[2], c[3], 5, c[4])
    assert(got == "ok", string.format("load by %s, message %d, reset %s: %s", c[1], c[2], c[4], tostring(got)))
  end
end
-- The host's own link goes with a load asked: the load ends there, and does not hide a partner's reset from it on its return
function T.a_load_ends_with_the_hosts_own_link()
  for _, c in ipairs({ { "c", 5, { "a", "b" }, "c" }, { "b", 5, { "a", "c" }, "c" } }) do
    local got = checkpoint_cut("load", c[1], c[2], c[3], 5, c[4])
    assert(got == "ok", string.format("load by %s, message %d, reset %s: %s", c[1], c[2], c[4], tostring(got)))
  end
end
-- One loads an older save while the other two are ahead: they go back once, not one after another for ever
function T.going_back_ends() check({ { "c", 8, "b", 60, nil, false, false, true }, { "b", 8, "c", 60, nil, false, false, true } }) end

-- Players who went back to different joint saves by themselves are told to load one together (note.cp_differ): they do, the newest
-- checkpoint the three have
local function settle_numbers(w, pass)
  local c, best, top = w.c.a, nil, -1
  local d = c.cp_pair and c.cp.idx.pairs[c.cp_pair]
  for id in pairs(c.cp_both or {}) do
    local k, before = tonumber(id:match("(%d+)$")) or 0, false
    -- the copy of the three games kept before a load may hold the very mix they are getting out of
    for _, e in ipairs(d and d.auto or {}) do before = before or e.id == id and e.pre end
    if k > top and not before then best, top = id, k end
  end
  w.log[#w.log + 1] = "settle:" .. tostring(best)
  if best then c:cp_load(best); pass(1500) end
end

-- A long game of three (or of two: n) drawn from a seed: trades, gifts, saves, checkpoints and plain play, with cuts, resets and closed apps on top of
-- each other, `count` things in all. Then everybody stays connected and the games settle. "ok": each Pokémon in one game, nobody blocked
local function campaign(seed, count, only, n, boxes)
  local w = world(n)
  local s, trace = seed * 7919 + 13, {}
  local function r(n) s = (s * 1103515245 + 12345) & 0x7FFFFFFF; return (s >> 12) % n end
  local function step(n) -- the host says yes to a guest's request
    for _ = 1, n do
      if not w.dead.a and w.c.a.cp_req then w.c.a:cp_answer(true) end
      frames(w, 1)
    end
  end
  local away = {} -- seat -> frames until its link is back
  local function pass(n)
    for _ = 1, n, 5 do
      step(5)
      for _, x in ipairs(KEYS) do
        if away[x] then
          away[x] = away[x] - 5
          if away[x] <= 0 then away[x] = nil; if w.dead[x] then open(w, x) else w.c[x]:gate_reconnects(false) end end
        end
      end
    end
  end
  w.on = function(from) return not away[from] end
  local ops = {
    trade = function(x) if not busy(w, x) then w.gift = false; talk(w, x) end end,
    gift = function(x) if not busy(w, x) then w.gift, w.to_pc = true, boxes and r(2) == 0; talk(w, x) end end,
    box = function(x) -- a Pokémon of the party goes to the PC, or one of the PC to the party
      if busy(w, x) then return end
      local env, out = w.env[x], r(2) == 0
      local mons, stored = party(env), pc(env)
      if out and #stored > 0 then mons[#mons + 1] = table.remove(stored, 1 + r(#stored))
      elseif #mons > 1 then stored[#stored + 1] = table.remove(mons, 1 + r(#mons)) end
      set_party(env, mons); set_pc(env, stored)
    end,
    save = function(x) if not busy(w, x) then w.press = x end end,
    keep = function(x) if not w.dead[x] then w.c[x]:cp_save(1 + r(2)) end end,
    load = function(x)
      if w.dead[x] or not w.c[x].cp_pair then return end
      local d = w.c[x].cp.idx.pairs[w.c[x].cp_pair]
      local all = {}
      for _, e in ipairs(d and d.auto or {}) do all[#all + 1] = e.id end
      if #all > 0 then w.c[x]:cp_load(all[1 + r(#all)]) end
    end,
    play = function() play(w) end,
    cut = function(x)
      if w.dead[x] or away[x] or not w.c[x].sock then return end
      away[x] = ({ 10, 60, 300, 900 })[1 + r(4)]
      w.c[x].sock.deaf = true
      w.c[x]:gate_reconnects(true)
      w.relay.drop(w.c[x].sock); w.c[x]:disconnect("lost", "test")
    end,
    reset = function(x) if not w.dead[x] and not w.title[x] then w.env[x].reset = true end end,
    shut = function(x) if not w.dead[x] and not away[x] then close(w, x); away[x] = ({ 30, 200, 700 })[1 + r(3)] end end,
  }
  local bag = { "trade", "trade", "trade", "gift", "gift", "save", "save", "keep", "load", "play", "play", "cut", "cut", "cut", "reset", "reset", "shut" }
  if boxes then for _ = 1, 4 do bag[#bag + 1] = "box" end end
  local function differ()
    for _, x in ipairs(KEYS) do if num(w.env[x]) ~= num(w.env.a) then return true end end
    return false
  end
  local function told() -- the three together with different numbers, once the note is out
    for _, x in ipairs(KEYS) do if w.dead[x] or away[x] or not w.c[x].synced then return false end end
    if differ() then pass(200) end
    return differ()
  end
  for i = 1, count do
    local op, x, wait = bag[1 + r(#bag)], KEYS[1 + r(#KEYS)], ({ 3, 20, 60, 150, 400 })[1 + r(5)]
    if not only or only[i] then
      trace[#trace + 1] = string.format("%d %s %s +%d", i, op, x, wait)
      ops[op](x)
      pass(wait)
      if told() then settle_numbers(w, pass) end
    end
  end
  local calm = 0
  for _ = 1, 600 do
    pass(10)
    calm = calm + 10
    for _, x in ipairs(KEYS) do if busy(w, x) then calm = 0 end end
    if calm >= 300 then break end
  end
  if differ() then settle_numbers(w, pass) end
  local all, bad = "", {}
  for _, x in ipairs(KEYS) do all = all .. names(party(w.env[x])) .. names(pc(w.env[x])); if busy(w, x) then bad[#bad + 1] = "BLOCKED" end end
  for x in table.concat(KEYS):upper():gmatch("%a") do for _, x in ipairs({ x, x:lower() }) do
    local _, c = all:gsub(x, "")
    if c == 0 then bad[#bad + 1] = "LOST" .. x elseif c > 1 then bad[#bad + 1] = "DOUBLE" .. x end
  end end
  if #bad == 0 then return "ok" end
  return table.concat(bad, " ") .. " | " .. table.concat(trace, ", ") .. " | " .. state(w), w
end
-- The three load a checkpoint; A and B trade and `cut` loses its link at message k, before the save; `rs` resets (its battery save is
-- newer than the checkpoint, so it is brought back to it alone) and at once gives the Pokémon it has again to the third player
local function given_after_going_back(k, cut, rs)
  local w = world()
  local function calm(frames_calm)
    local q = 0
    for _ = 1, 400 do
      frames(w, 10)
      if w.c.a.cp_req then w.c.a:cp_answer(true) end
      q = q + 10
      for _, x in ipairs(KEYS) do if busy(w, x) then q = 0 end end
      if q >= frames_calm then return end
    end
    error("blocked: " .. state(w))
  end
  play(w); w.press = "a"; calm(100)
  local auto = w.c.a.cp.idx.pairs[w.c.a.cp_pair].auto
  w.c.a:cp_load(auto[#auto].id); calm(100)
  local n, hit = 0, nil
  w.on = function(from, msg)
    if not hit and msg.t:find("^[ts]") then
      n = n + 1
      if n == k then hit = msg.t .. ":" .. from; w.c[cut].sock.deaf = true end
    end
    return not hit or from ~= cut
  end
  talk(w, "a")
  for _ = 1, 1500 do if hit then break end frames(w, 1) end
  assert(hit, "no message " .. k)
  frames(w, 2); w.on = nil
  w.c[cut]:gate_reconnects(true); w.relay.drop(w.c[cut].sock); w.c[cut]:disconnect("lost", "test")
  frames(w, 30); w.env[rs].reset = true; frames(w, 60); w.c[cut]:gate_reconnects(false)
  calm(10)
  w.gift = true; talk(w, rs, 2); calm(10); w.gift = false
  w.press = "a"; calm(700)
  local all = ""
  for _, x in ipairs(KEYS) do all = all .. names(party(w.env[x])) end
  for x in ("AaBbCc"):gmatch(".") do
    local _, c = all:gsub(x, "")
    assert(c == 1, string.format("message %d (%s), cut %s, reset %s: %d of %s | %s", k, hit, cut, rs, c, x, state(w)))
  end
end
function T.a_pokemon_taken_back_is_not_given_before_its_trade_is_settled()
  given_after_going_back(5, "b", "a"); given_after_going_back(6, "a", "b"); given_after_going_back(8, "a", "b")
end
-- `away` misses the exchange of the other two and its joint save; the three load a checkpoint from before it, and `rs` resets. The
-- battery of `away` is that checkpoint's joint save and the others' is a later one, so these are brought back to the checkpoint: the
-- three end together, and nobody goes back time after time for the new game of another
local function back_from_two_saves(away, rs, late)
  local w = world()
  local function lives() local l = {}; for _, x in ipairs(KEYS) do l[x] = w.c[x].life end return l end
  local function calm(long)
    local q = 0
    for _ = 1, 300 do
      frames(w, 10)
      if w.c.a.cp_req then w.c.a:cp_answer(true) end
      q = q + 10
      for _, x in ipairs(KEYS) do if busy(w, x) then q = 0 end end
      if q >= long then return end
    end
    error("blocked: " .. state(w))
  end
  play(w); w.press = "a"; calm(200)
  local auto, rest = w.c.a.cp.idx.pairs[w.c.a.cp_pair].auto, away == "a" and "b" or "a"
  local id = auto[#auto].id
  talk(w, rest, away == "b" and 2 or 1); frames(w, 20)
  w.c[away]:gate_reconnects(true); w.relay.drop(w.c[away].sock); w.c[away]:disconnect("lost", "test")
  frames(w, 1500)
  assert(num(w.env[rest]) > num(w.env[away]), "the two did not save: " .. state(w))
  w.c[away]:gate_reconnects(false); calm(200)
  w.c.a:cp_load(id); calm(200)
  if late then -- the same checkpoint once more while `late` is away: it is asked to load it when it is back, and only that one loads
    w.c[late]:gate_reconnects(true); w.relay.drop(w.c[late].sock); w.c[late]:disconnect("lost", "test")
    frames(w, 400); w.c.a:cp_load(id); frames(w, 400)
    local before = lives()
    for s = 0, 2 do w.c[late].peers[s].seen = nil end -- the others left the room meanwhile: its first "hi" has seen nobody
    w.c[late]:gate_reconnects(false); calm(700)
    for _, x in ipairs(KEYS) do assert((w.c[x].life == before[x]) == (x ~= late), x .. ": went back, or never loaded: " .. state(w)) end
  end
  if rs then w.env[rs].reset = true; calm(700) end
  local before = lives()
  frames(w, 1500)
  for _, x in ipairs(KEYS) do assert(w.c[x].life == before[x] and w.c[x].synced, "still going back: " .. state(w)) end
end
function T.batteries_at_two_joint_saves_do_not_go_back_for_ever()
  for _, rs in ipairs(KEYS) do back_from_two_saves("c", rs) end
  back_from_two_saves("b", "b")
end
function T.a_seat_that_loads_the_same_checkpoint_later_sends_nobody_back()
  back_from_two_saves("c", nil, "b"); back_from_two_saves("b", nil, "c"); back_from_two_saves("c", "c", "b")
end
function T.long_games_with_everything_at_once()
  for seed = 1, 4 do
    local got = campaign(seed, 14)
    assert(got == "ok", string.format("seed %d: %s", seed, tostring(got)))
  end
end
function T.long_games_of_two_with_everything_at_once()
  for seed = 1, 4 do
    local got = campaign(seed, 14, nil, 2)
    assert(got == "ok", string.format("seed %d: %s", seed, tostring(got)))
  end
end
function T.long_games_that_use_the_pc()
  for seed = 1, 4 do
    local got = campaign(seed, 14, nil, 2 + seed % 2, true)
    assert(got == "ok", string.format("seed %d: %s", seed, tostring(got)))
  end
end
-- What the sweep below found, each cut down to the things that matter
local function found(seed, only, boxes)
  local keep = {}
  for _, i in ipairs(only) do keep[i] = true end
  local got = campaign(seed, 14, keep, nil, boxes)
  assert(got == "ok", string.format("seed %d: %s", seed, tostring(got)))
end
-- The app opened again and a checkpoint loaded from its title: the exchanges saved in that checkpoint are not made again
function T.a_checkpoint_loaded_from_the_title_keeps_its_trades() found(227, { 3, 4, 5, 6, 9, 10 }) end
-- A checkpoint loaded by the three: the first guest back is heard at once, not ten seconds later (its answer to a trade was lost)
function T.the_first_guest_back_from_a_load_is_heard() found(143, { 6, 8, 9, 10, 12 }) end
-- A checkpoint undid a trade, and a reset then went back to the battery save that has it: not made a second time
function T.a_reset_after_a_load_finds_its_trades_made() found(170, { 1, 2, 3, 4, 5, 7, 9, 10 }) end
-- A trade asked of a player whose game is loading a checkpoint: told "busy", nobody left waiting for an answer that was dropped
function T.no_trade_starts_while_a_checkpoint_loads() found(159, { 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13 }) end
-- A trade is made again only in the game it was made in: not in an older one, which does not have what it gave
function T.a_trade_is_not_made_again_in_an_older_game() found(33, { 1, 2, 3, 6, 7 }) end
-- The host closes its app after a load and continues the battery save the three had left: it goes to the others' checkpoint by itself
function T.the_game_left_for_a_checkpoint_does_not_come_back() found(191, { 2, 3, 4, 5, 6, 7 }) end
-- A gives C's Pokémon on to B, and all go back to when C had it: A not having it does not mean it gave it
function T.a_gift_of_a_game_left_is_not_given_again() found(76, { 1, 2, 3, 4, 5, 6, 7, 9, 10 }) end
-- The link went between an exchange and its save, and one of the two went back: saved by the other at once, and made again there
function T.an_exchange_in_no_save_is_kept_when_the_partner_goes_back() found(7, { 1, 2, 3, 4, 5, 6, 7, 9, 11, 13 }, true) end
--- An exchange whose Pokémon was given on afterwards is still known when the app is opened again: the gift after it is not repeated
function T.a_gift_after_an_exchange_undone_and_reopened() found(76, { 1, 2, 3, 4, 5, 10, 11, 12 }) end
-- The third seat went on in joint saves of its own and is brought back alone: the other two do not start going back for ever
function T.the_third_brought_back_twice_ends() found(526, { 1, 3, 5, 9, 10, 11, 12, 13, 14 }) end
-- Three games at different joint saves load one they have in common: no copy is kept of the mix, which somebody could load later
function T.a_mix_of_games_is_not_copied_before_a_load() found(515, { 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14 }) end
-- A trade cut before its save, after a load: the battery of the game that was left has a higher number and not the trade
function T.the_battery_of_a_game_left_does_not_have_a_later_trade() found(445, { 1, 3, 4, 5, 7, 9, 10, 11, 12, 13 }) end

-- CUT_SWEEP_RANDOM=1-200 [CUT_SWEEP_COUNT=14] [CUT_SWEEP_ONLY=2,5,7]: those seeds, of one only the things listed; CUT_SWEEP_DUO=1: a room of two; CUT_SWEEP_PC=1: the PC is used too
if os.getenv("CUT_SWEEP_RANDOM") then
  T = {}
  function T.random_sweep()
    local from, to = os.getenv("CUT_SWEEP_RANDOM"):match("(%d+)%-?(%d*)")
    local only, bad = nil, 0
    if os.getenv("CUT_SWEEP_ONLY") then only = {}; for n in os.getenv("CUT_SWEEP_ONLY"):gmatch("%d+") do only[tonumber(n)] = true end end
    for seed = tonumber(from), tonumber(to ~= "" and to or from) do
      local done, got, w = pcall(campaign, seed, tonumber(os.getenv("CUT_SWEEP_COUNT") or 14), only, os.getenv("CUT_SWEEP_DUO") and 2, os.getenv("CUT_SWEEP_PC") ~= nil)
      if not done or got ~= "ok" then
        bad = bad + 1
        print(string.format("SEED %d %s", seed, tostring(got)))
        if only and w then
          print(table.concat(w.log, " "))
          for _, x in ipairs(KEYS) do -- what each game believes
            local c, m, out = w.c[x], w.env[x].mem, {}
            for k, v in pairs(c) do if type(v) ~= "table" and type(v) ~= "function" and v ~= false then out[#out + 1] = k .. "=" .. tostring(v) end end
            for k, v in pairs(c.trade) do if type(v) ~= "function" and v ~= false then out[#out + 1] = "trade." .. k .. "=" .. tostring(v) end end
            for k, v in pairs(c.trade.s or {}) do out[#out + 1] = "s." .. k .. "=" .. (type(v) == "string" and #v > 20 and "..." or tostring(v)) end
            table.sort(out)
            print(x .. " ui " .. m.read8(BOX + O.TR_UI) .. " talk " .. m.read8(BOX + O.TR_TALK) .. " " .. table.concat(out, " "))
          end
        end
      end
    end
    assert(bad == 0, bad .. " seeds")
  end
end

-- A room of three, then one of two (a and b), then three again. b misses the commit of its exchange with a, and the pair ends it in the
-- room of two: they save it there ("save"), or both go back to before it ("reset", and "late": b alone, after a's part of the save).
-- shut: the apps are closed and opened again between the rooms. The journal of the first room must not make it again in the last one
local function rooms(act, mid, shut)
  local w, hit = world(), false
  w.gift = act == "gift" or nil
  play(w)
  w.on = function(_, msg)
    hit = hit or msg.t == "tc"
    return not hit
  end
  talk(w, "a")
  for _ = 1, 1500 do if hit then break end frames(w, 1) end
  assert(hit, "no commit")
  frames(w, 2)
  for _, x in ipairs(KEYS) do w.c[x]:gate_reconnects(true); w.relay.drop(w.c[x].sock); w.c[x]:disconnect("lost", "test") end
  frames(w, 600)
  w.on = nil
  local three, two = { relay = w.relay, socket = w.socket }, F.relay()
  local function move(relay, socket, keys)
    for _, x in ipairs(KEYS) do w.c[x]:gate_reconnects(false); w.c[x]:leave() end
    frames(w, 60)
    if shut then for _, x in ipairs(KEYS) do close(w, x) end end
    KEYS, w.relay = keys, relay
    for _, x in ipairs(keys) do
      if w.dead[x] then
        local env = fast(F.rom_env())
        env.tr_auto, env.battery = true, w.env[x].battery
        with_states(env, w.env[x].fs)
        w.env[x], w.c[x], w.dead[x], w.title[x] = env, Coop.new(env), nil, 20
        w.c[x]:checkpoints("cp/", { fs = env.fs })
      end
      w.env[x].socket = socket
    end
    frames(w, 60) -- CONTINUE
    assert(w.c.a:host("127.0.0.1", nil, #keys == 3 and 3 or nil))
    frames(w, 5)
    w.room = w.c.a.room
    if #keys == 2 then assert(w.c.b:join(w.room, "127.0.0.1")) end
    for i, x in ipairs(#keys == 2 and {} or { "b", "c" }) do
      local c = w.c[x]
      assert(c:connect("127.0.0.1")); c.joining = { addr = "127.0.0.1", room = w.room }; c:install(); c:send({ t = "join", room = w.room, seat = i }); frames(w, 5)
    end
  end
  move(two, two.socket, { "a", "b" })
  if mid ~= "save" then
    for _ = 1, 1500 do
      frames(w, 1)
      if names(party(w.env.b)):find("A") and (mid == "reset" or w.env.a.battery.n > 1) then break end
    end
    w.env.b.reset = true
    if mid == "reset" then w.env.a.reset = true end
  end
  frames(w, 1500)
  play(w); w.press = "a"
  frames(w, 1500)
  assert(not w.c.a.trio and not w.c.b.trio)
  move(three.relay, three.socket, { "a", "b", "c" })
  frames(w, 3000)
  w.press = "a"
  frames(w, 3000)
  local all = ""
  for _, x in ipairs(KEYS) do all = all .. names(party(w.env[x])) .. names(pc(w.env[x])) end
  for _, x in ipairs({ "A", "B", "C", "a", "b", "c" }) do
    local _, c = all:gsub(x, "")
    if c ~= 1 then return x .. " is in " .. c .. " places: " .. state(w) .. "\n  " .. table.concat(w.log, " ") end
  end
  return "ok"
end

function T.a_room_of_two_between_two_rooms_of_three()
  local bad = {}
  for _, act in ipairs({ "trade", "gift" }) do
    for _, mid in ipairs({ "save", "reset", "late" }) do
      for _, shut in ipairs({ false, true }) do
        local got = rooms(act, mid, shut)
        if got ~= "ok" then bad[#bad + 1] = string.format("%s %s shut=%s: %s", act, mid, tostring(shut), got) end
      end
    end
  end
  KEYS = { "a", "b", "c" }
  assert(#bad == 0, "\n" .. table.concat(bad, "\n"))
end

-- A gift that went to the PC, or that B left at a place of the day care, cut before the joint save, and then a checkpoint loaded:
-- it is not delivered a second time
local function to_the_pc_and_back(daycare)
  local w = world()
  w.gift, w.to_pc = true, not daycare
  local function there()
    local id = daycare and w.env.b.mem.readRange(daycare, 8)
    return daycare and NAME[id] or names(pc(w.env.b))
  end
  play(w)
  local cut = false
  w.on = function(_, msg)
    if msg.t:sub(1, 1) == "s" then cut = true end -- the joint save after the gift never happens
    return not cut
  end
  talk(w, "a")
  for _ = 1, 1500 do if cut then break end frames(w, 1) end
  assert(cut, "no save message")
  for _, x in ipairs(KEYS) do w.c[x]:gate_reconnects(true); w.relay.drop(w.c[x].sock); w.c[x]:disconnect("lost", "test") end
  frames(w, 700)
  w.on = nil
  for _, x in ipairs(KEYS) do w.c[x]:gate_reconnects(false) end
  frames(w, 1500)
  if daycare then
    local list = party(w.env.b)
    for i, p in ipairs(list) do
      if NAME[p:sub(1, 8)] == "A" then
        for k = 1, 80 do w.env.b.mem.write8(daycare + k - 1, p:byte(k)) end
        table.remove(list, i)
        break
      end
    end
    set_party(w.env.b, list)
  end
  assert((there() or ""):find("A"), "the gift is not where it was left: " .. state(w))
  assert(w.c.a:cp_save(1))
  frames(w, 600)
  local e = w.c.a.cp.idx.pairs[w.c.a.cp_pair]
  assert(w.c.a:cp_load((e.slots[1] or e.slots["1"]).id))
  for _ = 1, 600 do if w.c.a.cp_req then w.c.a:cp_answer(true) end frames(w, 10) end
  w.press = "a"
  frames(w, 3000)
  local all = ""
  for _, x in ipairs(KEYS) do all = all .. names(party(w.env[x])) .. names(pc(w.env[x])) end
  if daycare then all = all .. (there() or "") end
  for _, x in ipairs({ "A", "B", "C", "a", "b", "c" }) do
    local _, c = all:gsub(x, "")
    assert(c == 1, x .. " is in " .. c .. " places: " .. state(w))
  end
end

function T.a_gift_in_the_pc_is_not_given_again_after_a_checkpoint() to_the_pc_and_back() end

function T.nor_is_one_at_the_day_care()
  local sb1 = 0x02025000 -- as in fake.lua
  local at = { K.SB1_DAYCARE, K.SB1_DAYCARE + 0x8C, K.SB1_DAYCARE_5 }
  for _, o in ipairs(at) do to_the_pc_and_back(sb1 + o) end
end

function T.nor_is_one_in_a_packed_pc()
  local keep = {}
  for k, v in pairs(PACKED) do keep[k] = K[k] or false; K[k] = v end
  packed = true
  local ok, e = pcall(to_the_pc_and_back)
  packed = false
  for k in pairs(PACKED) do K[k] = keep[k] or nil end
  assert(ok, e)
end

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
