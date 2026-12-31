-- SPDX-License-Identifier: GPL-3.0-or-later

-- Fake environment for the tests: GBA memory, a minimal "game", an in-memory room relay and a simulated stub.
local syms = require("data.symbols")
local expected = require("data.expected")
local loader = require("lib.loader")
local mailbox = require("lib.mailbox")
local json = require("lib.json")
local A = syms.addr

local F = {}

-- ---- memoria ------------------------------------------------------------------------------------------------

-- Every frame of a test reads the object table and other long ranges, and those reads were most of the CPU time of the slow
-- lists. So a range is read once and kept until a byte of one of its 256-byte pages changes. For that to hold, every write has to
-- pass through here: write8, or an assignment to `bytes`, which is a view of the store that notes what it is given (tests put a
-- whole RAM back through it). rawset on `bytes` would slip past: do not use it.
local PAGE, KEEP_FROM = 8, 32 -- a page is 1 << PAGE bytes; a shorter read than KEEP_FROM is cheaper to do again
local CHUNK = 512 -- bytes per table.unpack, far under the limit of Lua's stack

function F.mem()
  local b, version, kept, clock = {}, {}, {}, 0
  local char, unpack, buf = string.char, table.unpack, {}
  local function touch(a) clock = clock + 1; version[a >> PAGE] = clock end
  local view = setmetatable({}, {
    __index = b,
    __newindex = function(_, a, v) b[a] = v; touch(a) end,
    __pairs = function() return next, b, nil end,
  })
  local m = { bytes = view }
  local function rd(a) local v = b[a]; if v == nil then return a >= 0x08000000 and 0xFF or 0 end return v end
  -- written out, without a call per byte: reads of one, two and four bytes are the next most of a frame
  function m.read8(a) return b[a] or (a >= 0x08000000 and 0xFF or 0) end
  function m.read16(a)
    if a >= 0x08000000 then return (b[a] or 0xFF) | (b[a + 1] or 0xFF) << 8
    elseif a < 0x07FFFFFF then return (b[a] or 0) | (b[a + 1] or 0) << 8 end
    return rd(a) | rd(a + 1) << 8
  end
  function m.read32(a)
    if a >= 0x08000000 then return (b[a] or 0xFF) | (b[a + 1] or 0xFF) << 8 | (b[a + 2] or 0xFF) << 16 | (b[a + 3] or 0xFF) << 24
    elseif a < 0x07FFFFFD then return (b[a] or 0) | (b[a + 1] or 0) << 8 | (b[a + 2] or 0) << 16 | (b[a + 3] or 0) << 24 end
    return rd(a) | rd(a + 1) << 8 | rd(a + 2) << 16 | rd(a + 3) << 24
  end
  local function chunk(a, n)
    if a >= 0x08000000 then for i = 1, n do buf[i] = b[a + i - 1] or 0xFF end
    elseif a + n <= 0x08000000 then for i = 1, n do buf[i] = b[a + i - 1] or 0 end
    else for i = 1, n do buf[i] = rd(a + i - 1) end end
    return char(unpack(buf, 1, n))
  end
  local function read(a, n)
    if n <= 0 then return "" end
    if n <= CHUNK then return chunk(a, n) end
    local out = {}
    for from = 0, n - 1, CHUNK do out[#out + 1] = chunk(a + from, math.min(n - from, CHUNK)) end
    return table.concat(out)
  end
  function m.readRange(a, n)
    if n < KEEP_FROM then return read(a, n) end
    local key = a << 24 | n
    local e = kept[key]
    if e then
      local at = e.at
      for p = a >> PAGE, (a + n - 1) >> PAGE do
        if (version[p] or 0) > at then e = nil; break end
      end
      if e then return e.v end
    end
    local v = read(a, n)
    kept[key] = { v = v, at = clock }
    return v
  end
  function m.write8(a, v)
    v = v & 0xFF
    if b[a] ~= v then b[a] = v; touch(a) end
  end
  -- the GBA bus aligns a halfword / word access down (an unaligned write32 overwrites the bytes before it): so does the fake
  local function w16(a, v) m.write8(a, v); m.write8(a + 1, v >> 8) end
  function m.write16(a, v) w16(a & ~1, v) end
  function m.write32(a, v) a = a & ~3; w16(a, v); w16(a + 2, v >> 16) end
  return m
end

-- Fake ROM: only what the loader checks (revision and the first 4 bytes of each function).
function F.rom_env(opts)
  opts = opts or {}
  local mem = F.mem()
  for _, s in ipairs(expected.sites) do
    local want = s[3]
    for i = 1, 4 do mem.write8(s[2] + i - 1, tonumber(want:sub(i * 2 - 1, i * 2), 16)) end
  end
  local function put(addr, hex)
    for i = 1, #hex // 2 do mem.write8(addr + i - 1, tonumber(hex:sub(i * 2 - 1, i * 2), 16)) end
  end
  for _, h in ipairs(expected.hooks) do put(h[3], h[4]) end
  put(expected.veneer.base, expected.veneer.head)
  mem.write8(0x080000BC, expected.revision)
  local env = {
    mem = mem,
    rom_write8 = function(off, v) mem.write8(0x08000000 + off, v) end,
    checksum = function() return string.pack(">I4", opts.crc or expected.crc32) end,
    game_code = function() return opts.code or ("AGB-" .. expected.gameCode) end,
    again = "again",
    notices = {}, logs = {},
  }
  env.notify = function(t) env.notices[#env.notices + 1] = t end
  env.log = function() end
  return env
end

-- ---- minimal game -------------------------------------------------------------------------------------------

local SB1, SB2 = 0x02025000, 0x02024000

-- Puts the game in the overworld, with the player at (group, map, x, y).
function F.game_boot(env, group, map, x, y, dir, gender)
  local m = env.mem
  m.write32(A.gSaveBlock1Ptr, SB1)
  m.write32(A.gSaveBlock2Ptr, SB2)
  m.write8(SB2 + 8, gender or 0)
  m.write32(A.gMain, A.CB1_Overworld | 1)
  m.write32(A.gMain + 4, A.CB2_Overworld | 1)
  m.write8(A.gPlayerAvatar + 5, 0)
  F.place_player(env, group, map, x, y, dir or 1)
end

function F.place_player(env, group, map, x, y, dir)
  local m = env.mem
  m.write16(SB1, x); m.write16(SB1 + 2, y)
  m.write8(SB1 + 4, group); m.write8(SB1 + 5, map)
  local o = A.gObjectEvents
  m.write8(o, 1)
  m.write16(o + 0x10, x + 7); m.write16(o + 0x12, y + 7)
  m.write8(o + 0x18, dir)
  m.write8(o + 0x0B, 3)
end

function F.flag(env, id) return (env.mem.read8(SB1 + 0x1270 + id // 8) >> (id % 8)) & 1 end
function F.set_flag(env, id) local a = SB1 + 0x1270 + id // 8; env.mem.write8(a, env.mem.read8(a) | (1 << (id % 8))) end
function F.clear_flag(env, id) local a = SB1 + 0x1270 + id // 8; env.mem.write8(a, env.mem.read8(a) & ~(1 << (id % 8))) end
-- The player has a Pokémon and the Pokédex: only such a game may take another story (Coop:_story_early)
function F.started(env)
  env.mem.write8(A.gPlayerPartyCount, 1)
  local t = require("lib.coop.continue_marks").of()
  if t then F.set_flag(env, t.dex) end
end
function F.var(env, idx) return env.mem.read16(SB1 + 0x139C + idx * 2) end
function F.set_var(env, idx, v) env.mem.write16(SB1 + 0x139C + idx * 2, v) end

-- Simulates, in one frame, what patches/coop.c does with the mailbox (only the commands part).
function F.stub_frame(env)
  local m = env.mem
  if m.read32(A.gMain) ~= loader.entry() then return end
  local B = mailbox.ADDR
  local O = mailbox.OFF
  m.write32(B + O.HEARTBEAT, m.read32(B + O.HEARTBEAT) + 1)
  F.npc_frame(env)
  -- FireRed's save dialog picks "saved" or "save error" on the frame after the save, from gSaveAttemptStatus (env.save_read is what it read)
  if env.save_read_due then env.save_read, env.save_read_due = m.read16(A.gSaveAttemptStatus), nil end
  -- The start menu's save, once Lua says go (save_wait)
  if m.read8(B + O.SV_STATE) == mailbox.SV.GO then
    env.saves = (env.saves or 0) + 1
    env.save_read_due = true
    m.write16(A.gSaveAttemptStatus, 1)
    m.write8(B + O.SV_STATE, mailbox.SV.IDLE)
  elseif m.read8(B + O.SV_STATE) == mailbox.SV.CANCEL then
    m.write8(B + O.SV_STATE, mailbox.SV.IDLE)
  end
  -- env.tr_auto: our script answers every step at once (SAVE succeeds; END releases the player; RESET is noted), but env.tr_hold:
  -- that step is taken and not answered (a message still being printed)
  local ui = m.read8(B + O.TR_UI)
  if env.tr_auto and ui ~= 0 and m.read8(B + O.TR_ACTIVE) == 1 then
    env.tr_steps = env.tr_steps or {}
    env.tr_steps[#env.tr_steps + 1] = ui
    if ui == mailbox.TR.RESET then env.reset = true; return end
    m.write8(B + O.TR_UI, 0)
    if ui == env.tr_hold then return end
    if ui == mailbox.TR.END then
      m.write8(B + O.TR_ACTIVE, 0)
      m.write8(A.sLockFieldControls, 0)
      m.write8(A.sGlobalScriptContextStatus, 2)
    else
      if ui == mailbox.TR.SAVE then env.saves = (env.saves or 0) + 1 end
      m.write16(B + O.TR_ANS, ui == mailbox.TR.SAVE and 1 or 0)
      m.write8(B + O.TR_SEQ, (m.read8(B + O.TR_SEQ) + 1) & 0xFF)
    end
  end
  local cmd = m.read8(B + O.CMD)
  if cmd == 0 then return end
  local objs = A.gObjectEvents
  local function slot(i) return objs + i * 0x24 end
  local res = 1
  if cmd == mailbox.CMD.ICON then -- A sprite of ours over the ghost (the icon's mark in data[7], the object in data[0])
    local sp = A.gSprites
    if sp and m.read8(B + O.CMD_ARG) ~= 0 then
      for i = 63, 1, -1 do
        local at = sp + i * 0x44
        if m.read8(at + 0x3E) & 1 == 0 then
          m.write8(at + 0x3E, 1); m.write16(at + 0x2E, m.read8(B + O.CMD_OBJ)); m.write16(at + 0x3C, 0x4B5A); m.write16(at + 0x30, m.read8(B + O.CMD_ARG))
          m.write8(B + O.CMD_OBJ, i)
          res = 0
          break
        end
      end
    elseif sp then
      local at = sp + m.read8(B + O.CMD_OBJ) * 0x44
      for o = 0, 0x43 do m.write8(at + o, 0) end
      res = 0
    end
  elseif cmd == mailbox.CMD.GIFT then -- Note what would have been given
    env.gifts = env.gifts or {}
    env.gifts[#env.gifts + 1] = { kind = m.read8(B + O.CMD_ARG), id = m.read16(B + O.CMD_X), other = m.read16(B + O.CMD_Y),
      n = m.read8(B + O.CMD_OBJ), unique = m.read8(B + O.CMD_GFX) }
    res = env.on_gift and env.on_gift(env.gifts[#env.gifts]) or 0 -- a test with a bag of its own answers CMD_RESULT
  elseif cmd == mailbox.CMD.SCENE then -- shared scenes: started as the field starts a script, and noted like any start
    if m.read8(A.sLockFieldControls) == 0 and m.read8(A.sGlobalScriptContextStatus) ~= 0 then
      env.scenes = (env.scenes or 0) + 1
      F.scene_start(env, m.read32(B + O.SCENE_GO))
      res = 0
    end
  elseif cmd == mailbox.CMD.HEAL_PARTY then --
    env.heals = (env.heals or 0) + 1
    res = 0
  elseif cmd == mailbox.CMD.PC then
    env.pcs = env.pcs or {}
    env.pcs[#env.pcs + 1] = m.read8(B + O.CMD_ARG)
    res = 0
  elseif cmd == mailbox.CMD.TRADE_OPEN then -- Our trade script, if nothing holds the controls
    if m.read8(A.sLockFieldControls) == 0 then
      m.write8(B + O.TR_ACTIVE, 1)
      m.write8(A.sLockFieldControls, 1)
      if env.tr_auto then m.write8(A.sGlobalScriptContextStatus, 1) end -- our script runs (waiting on each step)
      res = 0
    end
  elseif cmd == mailbox.CMD.SPAWN then
    for i = 1, 15 do
      if m.read8(slot(i)) & 1 == 0 then
        local a = slot(i)
        m.write8(a, 1)
        m.write8(a + 8, m.read8(B + O.CMD_LID) == mailbox.GHOST2_LOCAL_ID and mailbox.GHOST2_LOCAL_ID or mailbox.PARTNER_LOCAL_ID)
        m.write8(a + 5, m.read8(B + O.CMD_GFX))
        m.write16(a + 0x10, m.read16(B + O.CMD_X)); m.write16(a + 0x12, m.read16(B + O.CMD_Y))
        m.write8(a + 0x18, m.read8(B + O.CMD_ARG))
        m.write8(B + O.CMD_OBJ, i)
        res = 0
        break
      end
    end
  elseif cmd == mailbox.CMD.REMOVE_OBJ then -- the engine's own removal by local id and map: nothing for an object not loaded
    res = 0
    for i = 0, 15 do
      local a = slot(i)
      if m.read8(a) & 1 == 1 and m.read8(a + 8) == m.read8(B + O.CMD_OBJ) and m.read8(a + 9) == m.read16(B + O.CMD_X)
        and m.read8(a + 0x0A) == m.read16(B + O.CMD_Y) then
        m.write8(a, 0)
        env.removed_objs = env.removed_objs or {}
        env.removed_objs[#env.removed_objs + 1] = m.read8(a + 8)
      end
    end
  else
    local a = slot(m.read8(B + O.CMD_OBJ))
    if m.read8(a) & 1 == 1 and (m.read8(a + 8) == mailbox.PARTNER_LOCAL_ID or m.read8(a + 8) == mailbox.GHOST2_LOCAL_ID) then
      res = 0
      if cmd == mailbox.CMD.REMOVE then
        m.write8(a, 0)
      elseif cmd == mailbox.CMD.WARP then
        m.write16(a + 0x10, m.read16(B + O.CMD_X)); m.write16(a + 0x12, m.read16(B + O.CMD_Y))
      elseif cmd == mailbox.CMD.FACE then
        m.write8(a + 0x18, m.read8(B + O.CMD_ARG))
      elseif cmd == mailbox.CMD.WALK then
        local act = m.read8(B + O.CMD_ARG)
        local k = syms.const
        local dx, dy = 0, 0
        if act == k.WALK_DOWN or act == k.RUN_DOWN then dy = 1 elseif act == k.WALK_UP or act == k.RUN_UP then dy = -1
        elseif act == k.WALK_LEFT or act == k.RUN_LEFT then dx = -1 else dx = 1 end
        m.write16(a + 0x10, (m.read16(a + 0x10) + dx) & 0xFFFF); m.write16(a + 0x12, (m.read16(a + 0x12) + dy) & 0xFFFF)
      end
    end
  end
  m.write8(B + O.CMD_RESULT, res)
  m.write8(B + O.CMD, 0)
end

-- ---- NPC sync (patches/coop.c npc_apply, npc_hold, trade_talk; lib/npcs.lua) -------------------------------------------------

local OBJ = 0x24
local function obj_addr(i) return A.gObjectEvents + i * OBJ end
local K = syms.const
local FACE_MT = { [1] = K.MT_FACE_DOWN, [2] = K.MT_FACE_UP, [3] = K.MT_FACE_LEFT, [4] = K.MT_FACE_RIGHT }
local DELTA = { [1] = { 0, 1 }, [2] = { 0, -1 }, [3] = { -1, 0 }, [4] = { 1, 0 } }
local ACTION = {} -- held-movement action -> { dir, frames }
for d = 1, 4 do
  ACTION[({ K.WALK_DOWN, K.WALK_UP, K.WALK_LEFT, K.WALK_RIGHT })[d]] = { d, 8 }
  ACTION[({ K.RUN_DOWN, K.RUN_UP, K.RUN_LEFT, K.RUN_RIGHT })[d]] = { d, 4 }
end
for d, n in ipairs({ "push_down", "push_up", "push_left", "push_right" }) do ACTION[require("data.npc").actions[n]] = { d, 16 } end
F.NPC_FACE_MT = FACE_MT
F.NPC_EVENTS, F.NPC_TEMPLATES = 0x08F30000, 0x08F30100

-- The current map's object templates (gMapHeader.events): list of { local id, movement type, flag }
function F.npc_map(env, list)
  local m = env.mem
  m.write32(A.gMapHeader + 4, F.NPC_EVENTS)
  m.write8(F.NPC_EVENTS, #list); m.write32(F.NPC_EVENTS + 4, F.NPC_TEMPLATES)
  for i, t in ipairs(list) do
    local a = F.NPC_TEMPLATES + (i - 1) * 24
    m.write8(a, t[1]); m.write8(a + 9, t[2]); m.write32(a + 0x10, t[4] or 0); m.write16(a + 0x14, t[3] or 0)
  end
end

-- An object of the map in slot i (what the field spawns from a template)
function F.npc_add(env, i, lid, group, map, x, y, dir, mtype)
  local m, a = env.mem, obj_addr(i)
  m.write8(a, 1); m.write8(a + 6, mtype); m.write8(a + 8, lid); m.write8(a + 9, map); m.write8(a + 0x0A, group)
  m.write16(a + 0x10, x + 7); m.write16(a + 0x12, y + 7); m.write16(a + 0x14, x + 7); m.write16(a + 0x16, y + 7)
  m.write8(a + 0x18, dir)
end

local function s16(v) return v >= 0x8000 and v - 0x10000 or v end
-- { slot, x, y, d, type, flags } of the active object with this local id, or nil
function F.npc_obj(env, lid)
  local m = env.mem
  for i = 0, 15 do
    local a = obj_addr(i)
    if m.read8(a) & 1 == 1 and m.read8(a + 8) == lid then
      return { slot = i, x = s16(m.read16(a + 0x10)) - 7, y = s16(m.read16(a + 0x12)) - 7, d = m.read8(a + 0x18) & 0xF,
        type = m.read8(a + 6), flags = m.read8(a) }
    end
  end
  return nil
end

local function move(env, a, dir, frames, bit)
  local m, dl = env.mem, DELTA[dir]
  m.write16(a + 0x14, m.read16(a + 0x10)); m.write16(a + 0x16, m.read16(a + 0x12))
  m.write16(a + 0x10, (m.read16(a + 0x10) + dl[1]) & 0xFFFF); m.write16(a + 0x12, (m.read16(a + 0x12) + dl[2]) & 0xFFFF)
  m.write8(a + 0x18, dir)
  m.write8(a, m.read8(a) | bit)
  env.npc_moving = env.npc_moving or {}
  env.npc_moving[a] = { left = frames, bit = bit }
end

-- The object's own movement type takes a step (a walker): only while that type is not one of the FACE types (the sync's
-- take-over or a busy hold) and nothing else moves it. Returns whether it stepped.
function F.npc_self_step(env, lid, dir)
  local o = F.npc_obj(env, lid)
  if not o then return false end
  for _, t in pairs(FACE_MT) do if o.type == t then return false end end
  if o.flags & 0x42 ~= 0 then return false end
  move(env, obj_addr(o.slot), dir, 8, 0x02)
  return true
end

-- The player talks to the object lid (A in front of it): the stub refuses a busy NPC (trade_talk); otherwise its script starts
-- (lock, faceplayer). Returns whether the talk started.
function F.npc_talk(env, lid)
  local m, B, O, N = env.mem, mailbox.ADDR, mailbox.OFF, require("lib.names")
  local o = F.npc_obj(env, lid)
  if not o then return false end
  for i = 0, mailbox.NPC_BUSY_MAX - 1 do
    if m.read8(B + O.NPC_BUSY + i * mailbox.NPC_BUSY_BYTES) == lid then
      m.write8(B + O.NPC_REFUSED, lid)
      m.write8(B + O.NPC_REFUSED_N, (m.read8(B + O.NPC_REFUSED_N) + 1) & 0xFF)
      return false
    end
  end
  local pd = m.read8(obj_addr(m.read8(A.gPlayerAvatar + 5)) + 0x18) & 0xF
  m.write8(N("gSelectedObjectEvent"), o.slot)
  m.write16(N("gSpecialVar_LastTalked"), lid)
  m.write16(N("gSpecialVar_Facing"), pd)
  m.write8(obj_addr(o.slot) + 0x18, ({ 2, 1, 4, 3 })[pd]) -- faceplayer
  m.write8(A.sLockFieldControls, 1)
  m.write8(A.sGlobalScriptContextStatus, 0)
  return true
end

-- The talk's script ends (release, end)
function F.npc_talk_end(env)
  env.mem.write8(A.sLockFieldControls, 0)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
end

-- One frame of the stub's NPC part (patches/coop.c npc_apply with npc_hold), and the engine finishing steps (a walk takes 8
-- frames here, a run 4). env.npc_steps notes every applied STEP { lid, dir, run }.
function F.npc_frame(env)
  local m, B, O = env.mem, mailbox.ADDR, mailbox.OFF
  local NPC = mailbox.NPC
  for a, mv in pairs(env.npc_moving or {}) do
    mv.left = mv.left - 1
    if mv.left <= 0 then
      env.npc_moving[a] = nil
      if mv.bit == 0x02 then m.write8(a, m.read8(a) & ~0x02) else m.write8(a, m.read8(a) | 0x80) end
    end
  end
  local gm, gg = m.read8(B + O.NPC_MAP), m.read8(B + O.NPC_GROUP)
  local function find(lid)
    for i = 0, 15 do
      local a = obj_addr(i)
      if m.read8(a) & 1 == 1 and m.read8(a + 8) == lid and lid ~= mailbox.PARTNER_LOCAL_ID and lid ~= mailbox.GHOST2_LOCAL_ID and m.read8(a + 9) == gm
          and m.read8(a + 0x0A) == gg then
        return a, i
      end
    end
    return nil
  end
  local function busy(lid)
    for i = 0, mailbox.NPC_BUSY_MAX - 1 do if m.read8(B + O.NPC_BUSY + i * mailbox.NPC_BUSY_BYTES) == lid then return true end end
    return false
  end
  for i = 0, mailbox.NPC_BUSY_MAX - 1 do -- npc_hold
    local e = B + O.NPC_BUSY + i * mailbox.NPC_BUSY_BYTES
    local lid, dir = m.read8(e), m.read8(e + 1)
    local a = lid ~= 0 and find(lid)
    if a then
      if m.read8(a + 6) ~= FACE_MT[dir] then
        m.write8(a + 6, FACE_MT[dir] or K.MT_FACE_DOWN)
        env.npc_holds = (env.npc_holds or 0) + 1
      end
      if m.read8(a + 0x18) & 0xF ~= dir and m.read8(a) & 0xC2 == 0 then m.write8(a + 0x18, dir) end
    end
  end
  local head, tail = m.read8(B + O.NPC_HEAD), m.read8(B + O.NPC_TAIL)
  if m.read8(B + O.NPC_FLUSH) ~= 0 then
    m.write8(B + O.NPC_TAIL, head); m.write8(B + O.NPC_FLUSH, 0)
    return
  end
  if head == tail or m.read8(A.sGlobalScriptContextStatus) == 0 then return end
  local n = (head - tail) & 0xFF
  if n > mailbox.NPC_RING then m.write8(B + O.NPC_TAIL, head); return end
  local blocked = {}
  local function count(off) m.write16(B + off, (m.read16(B + off) + 1) & 0xFFFF) end
  for k = 0, n - 1 do
    local e = B + O.NPC_RING + ((tail + k) % mailbox.NPC_RING) * mailbox.NPC_BYTES
    local kind, lid, arg, flags = m.read8(e), m.read8(e + 1), m.read8(e + 2), m.read8(e + 3)
    if flags & NPC.DONE == 0 then
      local a, idx = find(lid)
      if not a or kind < NPC.STEP or kind > NPC.TYPE then
        count(O.NPC_DROPPED)
        m.write8(e + 3, flags | NPC.DONE)
      elseif not blocked[idx] then
        local done = true
        if kind == NPC.STEP then
          if m.read8(a) & 0x80 ~= 0 then m.write8(a, m.read8(a) & ~0xC0) end
          local dir, p = flags & 7, obj_addr(m.read8(A.gPlayerAvatar + 5))
          local dl = DELTA[dir]
          if m.read8(a) & 0x42 ~= 0 or busy(lid) then
            done = false
          elseif dl and ((m.read16(a + 0x10) + dl[1] == m.read16(p + 0x10) and m.read16(a + 0x12) + dl[2] == m.read16(p + 0x12))
              or (m.read16(a + 0x10) + dl[1] == m.read16(p + 0x14) and m.read16(a + 0x12) + dl[2] == m.read16(p + 0x16))) then
            count(O.NPC_HELD)
            done = false
          else
            local act = ACTION[arg]
            if act then
              move(env, a, act[1], act[2], 0x40)
              env.npc_steps = env.npc_steps or {}
              env.npc_steps[#env.npc_steps + 1] = { lid = lid, dir = act[1], run = act[2] == 4 }
            end
          end
        elseif kind == NPC.PLACE then
          m.write16(a + 0x10, m.read16(e + 4)); m.write16(a + 0x12, m.read16(e + 6))
          m.write16(a + 0x14, m.read16(e + 4)); m.write16(a + 0x16, m.read16(e + 6))
          if arg ~= 0 then m.write8(a + 0x18, arg) end
        elseif kind == NPC.FACE then
          m.write8(a + 0x18, arg)
        else
          m.write8(a + 6, arg)
        end
        if done then
          count(O.NPC_APPLIED)
          m.write8(e + 3, flags | NPC.DONE)
        else
          blocked[idx] = true
        end
      end
    end
  end
  while m.read8(B + O.NPC_TAIL) ~= head
      and m.read8(B + O.NPC_RING + (m.read8(B + O.NPC_TAIL) % mailbox.NPC_RING) * mailbox.NPC_BYTES + 3) & NPC.DONE ~= 0 do
    m.write8(B + O.NPC_TAIL, (m.read8(B + O.NPC_TAIL) + 1) & 0xFF)
  end
end

-- A one-time story script starts in this game (patches/coop.c notes it in SCENE_PTR / SCENE_SEQ)
function F.scene_start(env, ptr)
  local m, B, O = env.mem, mailbox.ADDR, mailbox.OFF
  m.write8(A.sLockFieldControls, 1)
  m.write8(A.sGlobalScriptContextStatus, 0)
  m.write32(B + O.SCENE_PTR, ptr)
  m.write32(B + O.SCENE_SEQ, m.read32(B + O.SCENE_SEQ) + 1)
end

-- The field starts script ptr (a talk, a trigger, a sign, a map script): patches/coop.c stops a story script (a one-time story
-- entry, or one Lua listed in STORY_LIST) with the gate closed (kind 2) or in lock-step (kind 4). Returns whether it started.
local ONETIME = {}
for _, e in ipairs(require("data.onetime")) do if e[3] == 2 then ONETIME[e[1]] = true end end
function F.field_start(env, ptr)
  local m, B, O = env.mem, mailbox.ADDR, mailbox.OFF
  local story = ONETIME[ptr]
  for i = 0, m.read8(B + O.STORY_N) - 1 do if m.read32(B + O.STORY_LIST + i * 4) == ptr then story = true end end
  local kind = story and (m.read8(B + O.GATE_CLOSED) == 1 and 2 or m.read8(B + O.LOCKSTEP) == 1 and 4) or nil
  if not kind then
    F.scene_start(env, ptr)
    return true
  end
  m.write8(B + O.BLOCKED_KIND, kind)
  m.write32(B + O.BLOCKED_ARG, ptr)
  m.write32(B + O.BLOCKED_COUNT, m.read32(B + O.BLOCKED_COUNT) + 1)
  m.write8(A.sGlobalScriptContextStatus, 2)
  m.write8(A.sLockFieldControls, 0)
  return false
end

-- What a gift_* hook would note (patches/coop.c, gift_note)
function F.gift_note(env, kind, id, item, n, pocket)
  local m, B, O = env.mem, mailbox.ADDR, mailbox.OFF
  local head = m.read8(B + O.GIFT_HEAD)
  local a = B + O.GIFT + (head % mailbox.GIFT_RING) * mailbox.GIFT_BYTES
  m.write16(a, id); m.write16(a + 2, item); m.write8(a + 4, kind); m.write8(a + 5, n); m.write8(a + 6, pocket)
  m.write8(B + O.GIFT_HEAD, (head + 1) & 0xFF)
end

-- ---- in-memory room relay (imitates docs/protocol.md) --------------------------------------------------------

-- A small Hoenn in the fake ROM (lib/invite.lua): Littleroot Town (0,9; 20x20, region 4,11) with Route 101 (0,16; 20x20, region
-- 4,10) connected to its north, Route 103 (0,18; 40x20, region 4,8 width 4) on its own, and a house (1,0; indoor) whose zone is
-- Littleroot's. esc: the escape warp written into the save, { group, map, x, y }.
function F.world(env, esc)
  local m, inv, trade = env.mem, require("lib.invite"), require("lib.trade")
  local groups, maps = 0x08F10000, { { 0, 9, 0, 1, 20, 20 }, { 0, 16, 0x10, 3, 20, 20 }, { 0, 18, 0x12, 3, 40, 20 }, { 1, 0, 0, 8, 11, 9 } }
  m.write32(inv.MAP_GROUPS, groups); m.write32(inv.MAP_GROUPS + 4, groups + 0x100)
  for i, e in ipairs(maps) do
    local h, lay = 0x08F11000 + i * 0x100, 0x08F11000 + i * 0x100 + 0x40
    m.write32(groups + e[1] * 0x100 + e[2] * 4, h)
    m.write32(h, lay); m.write32(lay, e[5]); m.write32(lay + 4, e[6])
    m.write8(h + 0x14, e[3]); m.write8(h + 0x17, e[4]); m.write32(h + 12, 0)
  end
  local function conn(i, at, dir, g, mp) -- one connection of map i
    local h = 0x08F11000 + i * 0x100
    m.write32(h + 12, at); m.write32(at, 1); m.write32(at + 4, at + 8)
    m.write8(at + 8, dir); m.write32(at + 12, 0); m.write8(at + 16, g); m.write8(at + 17, mp)
  end
  conn(1, 0x08F12000, 2, 0, 16) -- Littleroot: Route 101 to the north
  conn(2, 0x08F12100, 1, 0, 9)  -- Route 101: Littleroot to the south
  for _, e in ipairs({ { 0, 4, 11, 1, 1, "LITTLEROOT TOWN" }, { 0x10, 4, 10, 1, 1, "ROUTE 101" }, { 0x12, 4, 8, 4, 1, "ROUTE 103" } }) do
    local a, name = inv.REGION_ENTRIES + e[1] * 8, 0x08F13000 + e[1] * 0x20
    m.write8(a, e[2]); m.write8(a + 1, e[3]); m.write8(a + 2, e[4]); m.write8(a + 3, e[5]); m.write32(a + 4, name)
    local t = trade.text(e[6]) .. string.char(0xFF)
    for k = 1, #t do m.write8(name + k - 1, t:byte(k)) end
  end
  if esc then
    local w = SB1 + inv.ESCAPE_WARP
    m.write8(w, esc[1]); m.write8(w + 1, esc[2]); m.write16(w + 4, esc[3]); m.write16(w + 6, esc[4])
  end
end

-- A League behind the fake world (F.world first): 1:1 is its first room (a way out to 0:9 and a door on), 1:2 a corridor, 1:3 the
-- second room, 1:4 a room of the end with no scene. The walk-in scenes of 1:1 and 1:3 wait for story var idx at 1 and at 2, so
-- idx at 1 is the League nobody has entered. In the live grid the first room's way out is open, or shut behind the player.
function F.league(env, idx, shut)
  local m = env.mem
  local rooms = { { 1, { 0, 9 }, { 1, 2 } }, { false, { 1, 1 }, { 1, 3 } }, { 2, { 1, 2 }, { 1, 4 } }, { false, { 1, 3 } } }
  for map, r in ipairs(rooms) do
    local h = 0x08F18000 + map * 0x100
    local lay, ev, warps, ms, tab = h + 0x20, h + 0x40, h + 0x50, h + 0x90, h + 0xA0
    m.write32(m.read32(require("lib.invite").MAP_GROUPS + 4) + map * 4, h)
    m.write32(h, lay); m.write32(lay, 11); m.write32(lay + 4, 9); m.write32(lay + 0x10, 0x08F18800)
    m.write32(h + 4, ev); m.write8(ev, 0); m.write8(ev + 1, #r - 1); m.write8(ev + 2, 0); m.write32(ev + 8, warps)
    for i = 2, #r do -- the way back at (5,8), the way on at (5,0)
      local a = warps + (i - 2) * 8
      m.write16(a, 5); m.write16(a + 2, i == 2 and 8 or 0); m.write8(a + 5, 0); m.write8(a + 6, r[i][2]); m.write8(a + 7, r[i][1])
    end
    m.write32(h + 8, ms); m.write8(ms, r[1] and 2 or 0)
    for i = 0, 3 do m.write8(ms + 1 + i, (tab >> (8 * i)) & 0xFF) end
    m.write8(ms + 5, 0)
    m.write16(tab, 0x4000 + idx); m.write16(tab + 2, r[1] or 0); m.write32(tab + 4, 0x08F18900 + map * 0x10); m.write16(tab + 8, 0)
  end
  local follow, grid = require("lib.follow"), 0x02030000
  m.write32(0x08F18800 + 0x10, 0x08F18840); m.write16(0x08F18840 + 2, 0x65) -- metatile 1: an arrow warp to the south
  m.write32(follow.BACKUP_LAYOUT, 26); m.write32(follow.BACKUP_LAYOUT + 4, 23); m.write32(follow.BACKUP_LAYOUT + 8, grid)
  m.write16(grid + ((8 + 7) * 26 + 5 + 7) * 2, shut and 0 or 1)
end

-- Deliveries named by their sender (docs/protocol.md), shared by both relays. relay.ga = false: an older relay, which never
-- says `ga` and forwards `uid` unread. For a `gf`: relay.cut: it never arrives (cut on its way up); relay.full: no room for it;
-- relay.mute_ga: taken, its `ga` lost. Returns false when the `gf` is not to be forwarded.
local function take(relay, deliver, s, msg)
  if relay.cut then return false end
  if relay.ga == false or msg.uid == nil then return true end
  if relay.full then deliver(s, { t = "error", code = "queue_full", uid = msg.uid }); return false end
  local key = s.room .. " " .. tostring(s.seat) .. " " .. msg.uid
  local again = relay.seen[key]
  relay.seen[key] = true
  if not relay.mute_ga then deliver(s, { t = "ga", uid = msg.uid }) end
  msg.uid = nil
  return not again
end

-- opts.net (the race tests, lua/test/race_test.lua): a controlled network. net.delay(from, to) gives the frames a message from
-- one socket waits before it reaches the other (both legs through the server); net.now() is the clock. Like TCP (and
-- harness/lib/netsim.mjs), one direction never reorders: a message leaves no earlier than the one before it on that link;
-- messages of the two directions cross freely.
function F.relay(opts)
  local rooms, n = {}, 0
  local relay = { rooms = rooms, ids = {}, seen = {}, given = {} } -- given: every `gf` passed on
  local net = opts and opts.net
  local sender -- the socket whose message is being handled

  local function deliver(sock, msg)
    local line = json.encode(msg) .. "\n"
    if not (net and sender and sender ~= sock) then sock.inbox[#sock.inbox + 1] = line; return end
    sock.wire = sock.wire or {}
    local at = net.now() + net.delay(sender, sock)
    local last = sock.wire[#sock.wire]
    if last and last.at > at then at = last.at end
    sock.wire[#sock.wire + 1] = { at = at, line = line }
  end
  function relay.due(sock) -- the messages whose time came reach the socket's inbox
    local w = sock.wire
    while w and w[1] and w[1].at <= net.now() do sock.inbox[#sock.inbox + 1] = table.remove(w, 1).line end
  end

  function relay.socket()
    local s = { inbox = {}, callbacks = {}, open = false }
    function s:add(ev, cb) self.callbacks[ev] = cb end
    function s:connect() self.open = true; return true end
    function s:close() self.open = false; relay.drop(self) end
    function s:receive()
      if #self.inbox == 0 then return nil, "again" end
      return table.remove(self.inbox, 1)
    end
    function s:send(line)
      if not self.open then return nil, "closed" end
      sender = self
      for l in line:gmatch("[^\n]+") do relay.handle(self, json.decode(l)) end -- two messages may leave in one write
      sender = nil
      return #line
    end
    function s:poll() -- what mGBA does on every frame
      if net then relay.due(self) end
      if #self.inbox > 0 and self.callbacks.received then self.callbacks.received(self) end
    end
    return s
  end

  -- opts.keep: the deliveries wait for their receiver as the real server's do (server/server.mjs: a queue and its numbers per seat,
  -- a `hi` asks for them again, one with `f` forgets what its sender gave after that save, a joint save's `sd` ends them)
  relay.kept = {}
  local function kept(room)
    relay.kept[room] = relay.kept[room] or { q = { [0] = {}, {} }, next = { [0] = 0, 0 } }
    return relay.kept[room]
  end
  local function kept_gf(s, msg)
    local k, to = kept(s.room), 1 - s.seat
    k.next[to] = k.next[to] + 1
    msg.id = k.next[to]
    k.q[to][#k.q[to] + 1] = msg
    for _, o in ipairs(rooms[s.room]) do if o ~= s and o.greeted then deliver(o, msg) end end
  end
  local function kept_told(s, msg)
    if msg.t ~= "hi" and msg.t ~= "sd" then return end
    local k, me = kept(s.room), s.seat
    local function only(seat, stays)
      local out = {}
      for _, it in ipairs(k.q[seat]) do if stays(it) then out[#out + 1] = it end end
      k.q[seat] = out
    end
    if msg.t == "sd" then only(me, function(it) return it.id > (msg.q or 0) end); return end
    if msg.f == true then only(1 - me, function(it) return not (it.b and it.b >= (msg.n or 0)) end) end
    local from = msg.q or 0
    if from > k.next[me] then
      k.next[me] = from
      for _, it in ipairs(k.q[me]) do k.next[me] = k.next[me] + 1; it.id = k.next[me] end
    end
    for _, it in ipairs(k.q[me]) do if it.id > from then deliver(s, it) end end
    s.greeted = true
  end

  -- who holds each seat, as the real server names them to the other one (`pid`): the same with the seat's `vk`, somebody else without it
  local holders, named = {}, 0
  local function sit(s, back)
    local h = holders[s.room] or {}
    holders[s.room] = h
    if not (back and h[s.seat]) then named = named + 1; h[s.seat] = string.format("%016x", named) end
  end
  local function pid(s) return s.ga and relay.pid ~= false and holders[s.room][1 - s.seat] or nil end

  function relay.handle(s, msg)
    if msg.t == "create" then
      n = n + 1
      local code = string.format("R%03d", n)
      rooms[code] = { s }
      s.room, s.seat, s.ga = code, 0, msg.ga and relay.ga ~= false
      sit(s)
      deliver(s, { t = "joined", room = code, host = true, peer = false, ga = s.ga or nil, vk = s.ga and "k0" or nil })
    elseif msg.t == "join" then
      local r = rooms[msg.room]
      if not r then deliver(s, { t = "error", code = "no_such_room" }); return end
      if #r >= 2 then deliver(s, { t = "error", code = "room_full" }); return end
      -- the seat of a `vk` it gave goes back to its holder; without one, the lowest free seat
      local host = msg.k == "k0"
      if msg.k == nil then host = not (r[1] and r[1].seat == 0) and not (r[2] and r[2].seat == 0) end
      r[#r + 1] = s
      s.room, s.seat, s.ga = msg.room, host and 0 or 1, msg.ga and relay.ga ~= false
      sit(s, msg.k ~= nil)
      deliver(s, { t = "joined", room = msg.room, host = host, peer = #r > 1, ga = s.ga or nil, vk = s.ga and ("k" .. s.seat) or nil,
        pid = #r > 1 and pid(s) or nil })
      if #r > 1 then deliver(r[1], { t = "peer_joined", pid = pid(r[1]) }) end
    elseif msg.t == "ping" then
      deliver(s, { t = "pong" }) -- the real server always answers: a test on a slow machine is not a server gone silent
    elseif msg.t == "leave" then
      relay.drop(s, true)
    elseif s.room then
      if msg.t == "gf" then -- the server numbers the deliveries for each player
        if not take(relay, deliver, s, msg) then return end
        relay.given[#relay.given + 1] = msg
        if opts and opts.keep then return kept_gf(s, msg) end
        relay.ids[s.room] = (relay.ids[s.room] or 0) + 1
        msg.id = relay.ids[s.room]
      elseif opts and opts.keep then
        kept_told(s, msg)
      end
      for _, o in ipairs(rooms[s.room]) do if o ~= s then deliver(o, msg) end end
    end
  end

  function relay.drop(s, quit)
    local r = s.room and rooms[s.room]
    if not r then return end
    if quit then relay.kept[s.room] = nil end -- the pair is over: what was kept for it goes
    s.room, s.greeted = nil, nil
    for i, o in ipairs(r) do if o == s then table.remove(r, i); break end end
    for _, o in ipairs(r) do deliver(o, { t = "peer_left", quit = quit or nil }) end
  end

  function relay.pump(...) -- delivers what is pending to the given sockets
    for _, s in ipairs({ ... }) do s:poll() end
  end
  return relay
end

-- Relay v3's trio rooms (server/server.mjs; docs/protocol.md "Trio rooms"), for lua/test/trio_test.lua. Seats 0-2 (0
-- made the room), `from` on everything a game sends, `to` and `echo`, the per-receiver delivery queues (gf ids, hi q and f, sd),
-- peer_joined / peer_left with the seat and then `trio` news to every seat, and a rejoin to the seat asked for. relay.log keeps
-- every game message the relay forwarded ({ from, to = { seats }, msg }) for the routing rows. A pair room is F.relay's.
function F.trio_relay()
  local rooms, n = {}, 0
  local relay = { rooms = rooms, log = {} }
  relay.seen = {}

  local function deliver(sock, msg)
    if sock then sock.inbox[#sock.inbox + 1] = json.encode(msg) .. "\n" end
  end
  local function occupied(r)
    local out = {}
    for i = 0, 2 do if r.seats[i] then out[#out + 1] = i end end
    return out
  end
  local function news(r, why, who)
    for _, i in ipairs(occupied(r)) do
      deliver(r.seats[i], { t = "trio", seats = { r.seats[0] ~= nil, r.seats[1] ~= nil, r.seats[2] ~= nil }, you = i, why = why,
        who = who })
    end
  end
  local function join(s, code, r, seat)
    r.seats[seat] = s
    s.room, s.seat = code, seat
    local others, saved = {}, math.huge
    for _, i in ipairs(occupied(r)) do
      if i ~= seat then others[#others + 1] = i end
      saved = math.min(saved, r.saved[i])
    end
    deliver(s, { t = "joined", room = code, host = seat == 0, peer = #others > 0, saved = saved, n = 3, seat = seat, ga = s.ga or nil })
    for _, i in ipairs(others) do deliver(r.seats[i], { t = "peer_joined", seat = seat }) end
    news(r, "joined", seat)
  end

  function relay.socket()
    local s = { inbox = {}, callbacks = {}, open = false }
    function s:add(ev, cb) self.callbacks[ev] = cb end
    function s:connect() self.open = true; return true end
    function s:close() self.open = false; relay.drop(self) end
    function s:receive()
      if #self.inbox == 0 then return nil, "again" end
      return table.remove(self.inbox, 1)
    end
    function s:send(line)
      if not self.open then return nil, "closed" end
      for l in line:gmatch("[^\n]+") do relay.handle(self, json.decode(l)) end -- two messages may leave in one write
      return #line
    end
    function s:poll()
      if #self.inbox > 0 and self.callbacks.received then self.callbacks.received(self) end
    end
    return s
  end

  local function int(v) return math.type(v) == "integer" and v or nil end

  function relay.handle(s, msg)
    local t = msg.t
    if t == "create" or t == "join" then s.ga = msg.ga and relay.ga ~= false end
    if t == "create" then
      n = n + 1
      local code = string.format("T%03d", n)
      rooms[code] = { seats = {}, saved = { [0] = 0, 0, 0 }, q = { [0] = {}, {}, {} }, next = { [0] = 0, 0, 0 } }
      return join(s, code, rooms[code], 0)
    elseif t == "join" then
      local r = rooms[msg.room]
      if not r then return deliver(s, { t = "error", code = "no_such_room" }) end
      local want = int(msg.seat)
      local seat = (want and want >= 0 and want < 3 and not r.seats[want]) and want or nil
      if not seat then for i = 0, 2 do if not r.seats[i] then seat = i; break end end end
      if not seat then return deliver(s, { t = "error", code = "room_full" }) end
      return join(s, msg.room, r, seat)
    elseif t == "ping" then
      return deliver(s, { t = "pong" })
    elseif t == "leave" then
      return relay.drop(s, true)
    end
    local r = s.room and rooms[s.room]
    if not r then return end
    local me = s.seat
    local to = {}
    if msg.echo == true then to = { 0, 1, 2 }
    elseif int(msg.to) and msg.to ~= me and msg.to >= 0 and msg.to < 3 then to = { msg.to }
    else for i = 0, 2 do if i ~= me then to[#to + 1] = i end end end
    if t == "gf" and not take(relay, deliver, s, msg) then return end
    local out = {}
    for k, v in pairs(msg) do out[k] = v end
    out.from = me
    relay.log[#relay.log + 1] = { from = me, to = to, msg = out }
    if t == "gf" then
      for _, i in ipairs(to) do
        local item = {}
        for k, v in pairs(out) do item[k] = v end
        r.next[i] = r.next[i] + 1
        item.id = r.next[i]
        r.q[i][#r.q[i] + 1] = item
        deliver(r.seats[i], item)
      end
      return
    end
    if t == "hi" then
      local hn = int(msg.n) or 0
      if msg.f == true then
        for i = 0, 2 do
          if i ~= me then
            local keep = {}
            for _, it in ipairs(r.q[i]) do if not (it.from == me and int(it.b) and it.b >= hn) then keep[#keep + 1] = it end end
            r.q[i] = keep
          end
        end
      end
      local from = int(msg.q) or 0
      for _, it in ipairs(r.q[me]) do if it.id > from then deliver(s, it) end end
      if from > r.next[me] then r.next[me] = from end
    elseif t == "sd" then
      r.saved[me] = int(msg.n) or r.saved[me]
      local upto = int(msg.q)
      if upto then
        local keep = {}
        for _, it in ipairs(r.q[me]) do if it.id > upto then keep[#keep + 1] = it end end
        r.q[me] = keep
      end
    end
    for _, i in ipairs(to) do deliver(r.seats[i], out) end
  end

  -- quit: the seat left on purpose (a "leave"); otherwise its connection dropped (the room keeps what it had for it)
  function relay.drop(s, quit)
    local r = s.room and rooms[s.room]
    if not r then return end
    local seat = s.seat
    s.room = nil
    r.seats[seat] = nil
    if #occupied(r) == 0 then return end
    if quit then r.saved[seat], r.q[seat], r.next[seat] = 0, {}, 0 end
    for _, i in ipairs(occupied(r)) do deliver(r.seats[i], { t = "peer_left", quit = quit or nil, seat = seat }) end
    news(r, quit and "quit" or "left", seat)
  end

  function relay.pump(...)
    for _, s in ipairs({ ... }) do s:poll() end
  end
  return relay
end

return F
