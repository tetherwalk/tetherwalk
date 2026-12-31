-- SPDX-License-Identifier: GPL-3.0-or-later

-- The connection drops in the middle of a trade or a joint save, and the two players meet again (docs/protocol.md). Two whole
-- clients with checkpoints over the fake relay: the link is cut after each protocol message (that message arrives, nothing
-- after it does, in either direction), one side's connection then drops, and it comes back either as the same game or as a
-- game started again from its last save.
local F = require("test.fake")
local Coop = require("lib.coop")
local mailbox = require("lib.mailbox")
local trade = require("lib.trade")
local pair = require("lib.pair")
local syms = require("data.symbols")
local A, TR, O, B = syms.addr, mailbox.TR, mailbox.OFF, mailbox.ADDR

local T = {}

local function memfs()
  local files = {}
  return { files = files,
    read = function(p) local v = files[p]; return type(v) == "string" and v or nil end,
    write = function(p, d) files[p] = d; return true end,
    remove = function(p) files[p] = nil end,
    rename = function(a, b) if files[a] == nil then return false end files[b], files[a] = files[a], nil; return true end,
    exists = function(p) return files[p] ~= nil end }
end

local function mon(pid, species)
  local subs = { G = string.pack("<I2I2I4I4", species, 0, 100, 0), A = string.rep("\0", 12), E = string.rep("\0", 12),
    M = string.rep("\0", 12) }
  local base = string.rep("\0", 8) .. "NICK" .. string.rep("\255", 7) .. "\2" .. "OTNAME\255" .. string.rep("\0", 5)
    .. string.rep("\0", 48) .. string.rep("\0", 6) .. string.pack("<I2", 20) .. string.rep("\0", 12)
  return pair.mon_pack(base, pid, 0x00010002, subs)
end

-- The six Pokemon of the two players, by the personality value that names each one
local PIDS = { { 0x11, 0x12, 0x13 }, { 0x21, 0x22, 0x23 } }
local SPECIES = { { 277, 280, 283 }, { 252, 255, 261 } }
local SB1 = 0x02025000

-- ---- one game: its app, its memory and its battery save ----------------------------------------------------------

-- What the battery holds: the party and the save block (flags, vars)
local function battery(env)
  local m = env.mem
  return { party = m.readRange(A.gPlayerParty, 600), count = m.read8(A.gPlayerPartyCount), sb1 = m.readRange(SB1, 0x2000) }
end

local function put(env, at, s) for i = 1, #s do env.mem.write8(at + i - 1, s:byte(i)) end end
local function load_battery(env, b)
  put(env, A.gPlayerParty, b.party)
  env.mem.write8(A.gPlayerPartyCount, b.count)
  put(env, SB1, b.sb1)
end

local function states(env, fs)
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
    return true
  end
end

-- A started app: `c` keeps what survives it (the battery and the checkpoint files)
local function start(w, c)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 9 + c.seat, 10, 1, c.seat - 1)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  env.socket, env.tr_auto = w.relay.socket, false
  states(env, c.fs)
  c.env, c.coop, c.saves, c.reset = env, Coop.new(env), 0, nil
  load_battery(env, c.battery)
  c.coop:checkpoints("cp/", { fs = c.fs })
  c.coop._art = function() end -- the partner's icons from the ROM: most of the CPU time, nothing to do with this
end

-- The stub's side of our script (patches/coop.c tr_step), one step per frame
local function script(c)
  local m = c.env.mem
  local ui = m.read8(B + O.TR_UI)
  if m.read8(B + O.TR_ACTIVE) == 0 then return end
  m.write8(A.sGlobalScriptContextStatus, 1)
  if ui == 0 then return end
  if ui == TR.RESET then -- the title screen; the player picks CONTINUE a moment later
    m.write8(B + O.TR_UI, 0)
    m.write32(B + O.MAGIC, 0)
    m.write8(B + O.TR_ACTIVE, 0)
    m.write8(A.sLockFieldControls, 0)
    m.write8(A.sGlobalScriptContextStatus, 2)
    m.write32(A.gMain, A.CB1_Overworld | 1) -- the hook is gone with the reset
    m.write32(A.gMain + 4, 0)
    load_battery(c.env, c.battery)
    c.reset, c.resets = 20, (c.resets or 0) + 1
    return
  end
  m.write8(B + O.TR_UI, 0)
  if ui == TR.END then
    m.write8(B + O.TR_ACTIVE, 0); m.write8(A.sLockFieldControls, 0); m.write8(A.sGlobalScriptContextStatus, 2)
    return
  end
  local ans = 0
  local list = {}
  for i = 0, m.read8(A.gPlayerPartyCount) - 1 do list[#list + 1] = m.readRange(A.gPlayerParty + i * 100, 100) end
  local function party()
    for i = 0, 5 do put(c.env, A.gPlayerParty + i * 100, list[i + 1] or string.rep("\0", 100)) end
    m.write8(A.gPlayerPartyCount, #list)
  end
  if ui == TR.CHECK then
    ans = 7 -- room for it
  elseif ui == TR.ASK then
    ans = 1
  elseif ui == TR.STORE then
    list[#list + 1] = m.readRange(B + O.WILD_A, 100); party()
    m.write8(B + O.TR_ARG, TR.IN_PARTY); m.write8(B + O.TR_POS, #list - 1)
  elseif ui == TR.TAKE then
    table.remove(list, m.read8(B + O.TR_POS) + 1); party()
  elseif ui == TR.SCENE then
    list[m.read8(B + O.TR_ARG) + 1] = m.readRange(B + O.WILD_A, 100); party()
  elseif ui == TR.SAVE then
    ans, c.battery = 1, battery(c.env)
  end
  m.write16(B + O.TR_ANS, ans)
  m.write8(B + O.TR_SEQ, (m.read8(B + O.TR_SEQ) + 1) & 0xFF)
end

local function frames(w, n)
  for _ = 1, n do
    w.relay.pump(w.a.coop.sock or { poll = function() end }, w.b.coop.sock or { poll = function() end })
    for _, c in ipairs({ w.a, w.b }) do
      c.coop:on_frame()
      F.stub_frame(c.env)
      if (c.env.saves or 0) > c.saves then c.saves, c.battery = c.env.saves, battery(c.env) end -- the start menu's save
      script(c)
      if c.reset then
        c.reset = c.reset - 1
        if c.reset == 0 then c.env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1); c.reset = nil end
      end
    end
  end
end

-- Host and guest together, both loaded from joint save n, with the pair's first checkpoint taken
local function world(n, cut_at)
  local relay = F.relay()
  local w = { relay = relay, count = 0, cut = false }
  local handle = relay.handle
  relay.handle = function(sock, msg)
    if not (trade.TYPES[msg.t] or msg.t == "sd") or not w.counting then
      if w.cut and sock.room and msg.t ~= "join" then return end
      return handle(sock, msg)
    end
    if w.cut then return end
    w.count = w.count + 1
    w.types[#w.types + 1] = msg.t
    if cut_at == 0 then w.cut = true; return end
    handle(sock, msg)
    if w.count == cut_at then w.cut = true end
  end
  for seat, name in ipairs({ "a", "b" }) do
    local seed = { env = F.rom_env() }
    F.game_boot(seed.env, 0, 9, 9 + seat, 10, 1, seat - 1)
    for i = 1, 3 do put(seed.env, A.gPlayerParty + (i - 1) * 100, mon(PIDS[seat][i], SPECIES[seat][i])) end
    seed.env.mem.write8(A.gPlayerPartyCount, 3)
    F.set_var(seed.env, Coop.SAVE_VAR, n)
    w[name] = { seat = seat, fs = memfs(), battery = battery(seed.env) }
    start(w, w[name])
  end
  assert(w.a.coop:host("127.0.0.1"))
  frames(w, 1)
  w.room = w.a.coop.room
  assert(w.b.coop:join(w.room, "127.0.0.1"))
  frames(w, Coop.CP_RETRY + 30)
  assert(w.a.coop:_synced() and w.b.coop:_synced(), "together after the hello")
  w.types = {}
  w.counting = true
  return w
end

-- ---- the operations ----------------------------------------------------------------------------------------------

local function talk(w, who)
  local c = w[who]
  c.env.mem.write8(B + O.TR_ACTIVE, 1)
  c.env.mem.write8(A.sLockFieldControls, 1)
  c.env.mem.write8(A.sGlobalScriptContextStatus, 1)
  c.env.mem.write8(B + O.TR_TALK, 1)
end

local OPS = {
  first_trade = { n = 0, go = talk },
  later_trade = { n = 3, go = talk },
  joint_save = { n = 3, go = function(w, who) w[who].env.mem.write8(B + O.SV_STATE, mailbox.SV.ASK) end },
}

-- Who holds the player: a session other than the pause for an absent partner, a save message, or locked controls
local function locked(c)
  local s = c.coop.trade.s
  if s and s.role ~= "W" then return "session " .. s.role .. " " .. tostring(s.kind) end
  if c.env.mem.read8(B + O.SV_STATE) ~= mailbox.SV.IDLE then return "save message" end
  if not s and c.env.mem.read8(A.sLockFieldControls) ~= 0 then return "controls locked" end
end

local function until_(w, max, done)
  local quiet = 0
  for _ = 1, max do
    frames(w, 1)
    quiet = done() and quiet + 1 or 0
    if quiet >= 30 then return true end
  end
  return false
end

local function free(c) return not c.coop.trade:busy() and not c.coop.native_save and not c.reset and not c.coop.cp_load_out
  and c.env.mem.read8(A.sLockFieldControls) == 0 end

local function ids(c)
  local out = {}
  for i = 0, c.env.mem.read8(A.gPlayerPartyCount) - 1 do
    out[#out + 1] = string.format("%02x", c.env.mem.read32(A.gPlayerParty + i * 100))
  end
  return table.concat(out, ",")
end

-- The connection of one side goes, or with "restart" its whole app, and it comes back
local function drop_link(d)
  d.coop:disconnect("lost", "test")
  d.coop.reconnect_at = nil
end

local function come_back(w, d, back)
  if back == "restart" then
    d.coop.link = nil
    start(w, d)
    assert(d.coop:join(w.room, "127.0.0.1"))
  else
    d.coop.reconnect_at = d.coop.frame + 1
  end
  frames(w, 60)
  return until_(w, 3000, function() return free(w.a) and free(w.b) and w.a.coop.synced and w.b.coop.synced end)
end

local function numbers(w) return F.var(w.a.env, Coop.SAVE_VAR), F.var(w.b.env, Coop.SAVE_VAR) end

-- Both free after meeting again, and the six Pokemon there exactly once between the two
local function check_met(w, met, fail, when)
  if not met then
    for _, c in ipairs({ w.a, w.b }) do
      fail(string.format("%s%s not free: %s, synced %s", when, c.seat == 1 and "host" or "guest",
        locked(c) or "nothing locked", tostring(c.coop.synced)))
    end
  end
  local count = {}
  for _, c in ipairs({ w.a, w.b }) do for id in ids(c):gmatch("%x+") do count[id] = (count[id] or 0) + 1 end end
  for _, seat in ipairs(PIDS) do
    for _, pid in ipairs(seat) do
      local id = string.format("%02x", pid)
      if count[id] ~= 1 then fail(string.format("%sPokemon %s is there %d times", when, id, count[id] or 0)) end
    end
  end
end

-- One run. drop = the side whose connection goes ("a" host, "b" guest); back = "same" or "restart" (that side's game is
-- started again from its battery). after = what happens once they met: nil, "save" (a joint save), or "a"/"b" (that game is
-- started again from its battery). Returns what is wrong ({} = nothing) and the world.
local function run(op, who, cut_at, drop, back, after)
  local o = OPS[op]
  local w = world(o.n, cut_at)
  o.go(w, who)
  -- until the cut, or the whole operation when the cut point is past its end
  until_(w, 900, function() return w.cut or (free(w.a) and free(w.b)) end)
  local bad = {}
  local function fail(s) bad[#bad + 1] = s end
  frames(w, 5)
  w.cut = true
  local d, other = w[drop], drop == "a" and w.b or w.a
  drop_link(d)
  until_(w, 2000, function() return not locked(w.a) and not locked(w.b) end)
  assert(not other.coop.partner_present, "the partner is shown as gone")
  for _, c in ipairs({ w.a, w.b }) do
    if locked(c) then fail((c == d and "dropped" or "other") .. " side stays locked, partner gone: " .. locked(c)) end
  end
  w.cut, w.counting = false, false
  check_met(w, come_back(w, d, back), fail, "")
  -- Numbers left different by a lost "sg" are told to the players, and their next joint save makes them equal (max + 1,
  -- lua/lib/coop/save.lua)
  local function reconciled(when)
    local na, nb = numbers(w)
    if na == nb then return end
    OPS.joint_save.go(w, "a")
    frames(w, 5)
    until_(w, 900, function() return free(w.a) and free(w.b) and w.a.env.mem.read8(B + O.SV_STATE) == mailbox.SV.IDLE
      and w.b.env.mem.read8(B + O.SV_STATE) == mailbox.SV.IDLE end)
    local ma, mb = numbers(w)
    if ma ~= mb then fail(string.format("%sjoint save numbers %d and %d stay %d and %d after a new joint save", when, na, nb, ma, mb)) end
    check_met(w, true, fail, when .. "after a new joint save: ")
  end
  if after then
    frames(w, 5)
    drop_link(w[after])
    until_(w, 2000, function() return not locked(w.a) and not locked(w.b) end)
    check_met(w, come_back(w, w[after], "restart"), fail, "after a later restart: ")
    reconciled("after a later restart: ")
  else
    reconciled("")
  end
  if #bad > 0 then
    fail(string.format("host %s, guest %s, resets %d/%d, sent %s", ids(w.a), ids(w.b), w.a.resets or 0, w.b.resets or 0,
      table.concat(w.types, " ")))
  end
  return bad, w
end

-- Every cut point of an operation asked by either side. By default the side that asks and the side that drops alternate from
-- one cut point to the next (the whole product is some three minutes: CUT_ALL=1 runs it).
local ALL = os.getenv("CUT_ALL")
local function matrix(op)
  local faults, total = {}, {}
  for _, who in ipairs({ "a", "b" }) do
    total[who] = #select(2, run(op, who, 1000, "b", "same")).types
    assert(total[who] >= 3, op .. ": the operation did not happen")
  end
  local function one(who, cut_at, drop, back, after)
    local ok, bad = pcall(run, op, who, cut_at, drop, back, after)
    if not ok then bad = { tostring(bad) } end
    if #bad > 0 then
      faults[#faults + 1] = string.format("%s asks, cut after %d, %s drops, %s, then %s: %s", who == "a" and "host" or "guest",
        cut_at, drop == "a" and "host" or "guest", back, tostring(after), table.concat(bad, "; "))
    end
  end
  for cut_at = 0, total.a do
    for _, who in ipairs(ALL and { "a", "b" } or { cut_at % 2 == 0 and "a" or "b" }) do
      for _, drop in ipairs(ALL and { "a", "b" } or { cut_at % 4 < 2 and "a" or "b" }) do
        one(who, cut_at, drop, "same")
        one(who, cut_at, drop, "restart")
        -- after meeting again, a game started again from a battery that may be behind the other's
        for _, after in ipairs(ALL and { "a", "b" } or {}) do one(who, cut_at, drop, "same", after) end
      end
    end
  end
  assert(#faults == 0, #faults .. " faults\n" .. table.concat(faults, "\n"))
end

-- The point where one side has saved and the other has not (the "sr" arrives, the "sg" after it is lost): the numbers differ,
-- and then either game may be started again
local function saved_on_one_side_only(op, sr)
  for _, who in ipairs({ "a", "b" }) do
    for _, after in ipairs({ "a", "b" }) do
      local bad = run(op, who, sr, "b", "same", after)
      assert(#bad == 0, op .. " " .. who .. " asks, then " .. after .. " restarts: " .. table.concat(bad, "; "))
    end
  end
end

-- The "tr" that says yes to a trade is lost: the side that sent it does not know whether the trade was made. Nothing but its own
-- question ("tz") can tell it, the other side committed nothing and says nothing of it by itself
function T.a_trade_left_in_doubt_is_asked_about_and_settled()
  for _, back in ipairs({ "same", "restart" }) do
    local types = select(2, run("later_trade", "a", 1000, "b", "same")).types
    local tr
    for i, t in ipairs(types) do if t == "tr" then tr = i end end
    local w = world(3, tr - 1)
    talk(w, "a")
    assert(until_(w, 900, function() return w.cut end), "the yes was not sent")
    frames(w, 5)
    drop_link(w.b)
    until_(w, 2000, function() return not locked(w.a) and not locked(w.b) end)
    assert(next(w.b.coop.trade.doubts) ~= nil, "in doubt")
    w.cut, w.counting = false, false
    assert(come_back(w, w.b, back), back .. ": met again")
    frames(w, 300)
    assert(next(w.b.coop.trade.doubts) == nil and next(w.a.coop.trade.doubts) == nil, back .. ": the doubt stays")
    local before = ids(w.a) .. "|" .. ids(w.b)
    talk(w, "a")
    frames(w, 5)
    assert(until_(w, 900, function() return free(w.a) and free(w.b) end), back .. ": the next trade ends")
    assert(ids(w.a) .. "|" .. ids(w.b) ~= before, back .. ": and can be made")
  end
end

function T.a_cut_during_a_first_trade() matrix("first_trade") end
function T.a_cut_during_a_later_trade() matrix("later_trade") end
function T.a_cut_during_a_joint_save() matrix("joint_save") end
function T.a_restart_after_only_one_side_saved_in_a_first_trade() saved_on_one_side_only("first_trade", 13) end
function T.a_restart_after_only_one_side_saved_in_a_later_trade() saved_on_one_side_only("later_trade", 8) end
function T.a_restart_after_only_one_side_saved_in_a_joint_save() saved_on_one_side_only("joint_save", 2) end

return T
