-- SPDX-License-Identifier: GPL-3.0-or-later

-- An item the story owes. The flag that says "received" (a Leader's TM, an HM, a key item) and the item itself travel apart: whatever the
-- players do with menus, saves, cuts and closed apps, a game never holds the flag without the item, never gets the item twice, and is
-- owed it until it has it. Whole apps with a bag in their battery save, over a relay that keeps the deliveries as the real one does.
local F = require("test.fake")
local Coop = require("lib.coop")
local mailbox = require("lib.mailbox")
local syms = require("data.symbols")
local flagsync = require("lib.flagsync")
local A, K, TR, O, B = syms.addr, syms.const, mailbox.TR, mailbox.OFF, mailbox.ADDR
local SV = mailbox.SV

local T = {}
local SB1 = 0x02025000
local GOT, BAG = SB1 + 0x1F00, SB1 + 0x1F01 -- how many of the item this game ever received, and how many are in its bag now
local SECOND = SB1 + 0x1F02 -- 1: what it received is the second item of a choice
local BADGE = K.BADGE1_FLAG
local NONE = { poll = function() end }

-- What is given: the item, the flag its giver sets after the text, its pocket and whether the rule leader_tm_late speaks of it
local TM = { id = 327, mark = 0xA5, pocket = 4, leader = true }
local HM = { id = K.ITEM_HM01, mark = 0x89, pocket = 3 }
local KEY = { id = 288, mark = 0x11D, pocket = 5 } -- Devon Scope
-- Rydel's bikes: he sets the flag first and then asks which one
local BIKE = { id = K.ITEM_MACH_BIKE, other = K.ITEM_ACRO_BIKE, mark = 0x5A, pocket = 5 }

-- fake.lua's readRange builds one string per byte, and every frame reads the story flags: most of this file's CPU time
local function quick(mem)
  local b, char, unpack = mem.bytes, string.char, table.unpack
  mem.readRange = function(a, n)
    local out, rom = {}, a >= 0x08000000 and 0xFF or 0
    for from = 0, n - 1, 512 do
      local t = {}
      for i = from, math.min(from + 512, n) - 1 do t[i - from + 1] = b[a + i] or rom end
      out[#out + 1] = char(unpack(t))
    end
    return table.concat(out)
  end
end

local function memfs()
  local files = {}
  return { files = files,
    read = function(p) local v = files[p]; return type(v) == "string" and v or nil end,
    write = function(p, d) files[p] = d; return true end,
    remove = function(p) files[p] = nil end,
    rename = function(a, b) if files[a] == nil then return false end files[b], files[a] = files[a], nil; return true end,
    exists = function(p) return files[p] ~= nil end }
end

-- ---- one game ----------------------------------------------------------------------------------------------------------

-- A started app: `c` keeps what survives it (the battery save, the checkpoint files)
local function start(w, c)
  local env = F.rom_env()
  quick(env.mem)
  F.game_boot(env, 0, 9, 9 + c.seat, 10, 1, c.seat % 2)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  env.socket, env.tr_auto = w.relay.socket, false
  local coop = Coop.new(env)
  c.env, c.coop, c.saves, c.reset, c.talk, c.menu = env, coop, 0, nil, nil, false
  if c.fs then
    env.fs = c.fs
    env.state_save = function(path)
      local snap = {}
      for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then snap[a] = v end end
      c.fs.files[path] = snap
      return true
    end
    env.state_load = function(path)
      local snap = c.fs.files[path]
      if type(snap) ~= "table" then return false end
      for a in pairs(env.mem.bytes) do if a < 0x08000000 then env.mem.bytes[a] = nil end end
      for a, v in pairs(snap) do env.mem.bytes[a] = v end
      return true
    end
    coop:checkpoints("cp/", { fs = c.fs })
  end
  coop._art = function() end
  if TRACE then
    env.log = function(s) w.say(c, "log: " .. tostring(s)) end
    local handle = coop._handle
    coop._handle = function(self, msg, ...)
      if msg.t == "gf" then w.say(c, string.format("<- gf id %s b %s tm %s from %s", msg.id, msg.b, msg.tm, msg.from))
      elseif msg.t == "hi" or msg.t == "state" or msg.t == "peer_left" then
        w.say(c, string.format("<- %s from %s n %s q %s f %s", msg.t, msg.from, msg.n, msg.q, msg.f)) end
      return handle(self, msg, ...)
    end
  end
  if w.on ~= nil then coop.pair.rules = { leader_tm_late = w.on, free_mode = w.own } end
  env.on_gift = function(g)
    if g.kind ~= mailbox.GIFT.ADD or g.id ~= w.item.id and g.id ~= w.item.other then return 0 end
    local m = env.mem
    if g.unique == 1 and m.read8(BAG) > 0 then return 2 end
    if c.full then return 1 end
    m.write8(GOT, m.read8(GOT) + 1); m.write8(BAG, m.read8(BAG) + 1); m.write8(SECOND, g.id == w.item.other and 1 or 0)
    return 0
  end
  for i = 1, #c.battery do env.mem.write8(SB1 + i - 1, c.battery:byte(i)) end
end

local function got(c) return c.env.mem.read8(GOT) end
local function mark(w, c) return F.flag(c.env, w.item.mark) end

-- OWED_TRACE=1 with one seed: every step, delivery and story of the run, to find out how it went wrong
local TRACE = os.getenv("OWED_TRACE")
local function say_in(w) return function(c, s) if TRACE then print(string.format("%5d  %d  %s", w.frame, c.seat, s)) end end end

-- What no game and no save may show, whatever comes next
local function check(w, c, when)
  local n, f = got(c), mark(w, c)
  if TRACE and c.was ~= n * 2 + f then c.was = n * 2 + f; w.say(c, string.format("%s: received %d, flag %d", when, n, f)) end
  if n > 1 and w.strict then w.fail(string.format("%s: seat %d has received %d", when, c.seat, n)) end
  if f == 1 and n == 0 and w.strict and not (w.item.other and c.talk) then w.fail(string.format("%s: seat %d has the flag and not the item", when, c.seat)) end
end

local function save(w, c)
  c.battery = c.env.mem.readRange(SB1, 0x2000)
  check(w, c, "a save")
end

local function controls(c, locked, ctx)
  c.env.mem.write8(A.sLockFieldControls, locked)
  c.env.mem.write8(A.sGlobalScriptContextStatus, ctx or 2)
end

-- The stub's side of our script (patches/coop.c tr_step), one step per frame
local function script(w, c)
  local m = c.env.mem
  if m.read8(B + O.TR_ACTIVE) == 0 then return end
  m.write8(A.sGlobalScriptContextStatus, 1)
  local ui = m.read8(B + O.TR_UI)
  if ui == 0 then return end
  m.write8(B + O.TR_UI, 0)
  if ui == TR.RESET then -- the title screen; the player picks CONTINUE a moment later
    m.write32(B + O.MAGIC, 0)
    m.write8(B + O.TR_ACTIVE, 0)
    controls(c, 0)
    m.write32(A.gMain, A.CB1_Overworld | 1)
    m.write32(A.gMain + 4, 0)
    for i = 1, #c.battery do m.write8(SB1 + i - 1, c.battery:byte(i)) end
    c.reset, c.talk, c.menu = 20, nil, false
    return
  elseif ui == TR.END then
    m.write8(B + O.TR_ACTIVE, 0)
    controls(c, 0)
    return
  end
  if ui == TR.SAVE then save(w, c) end
  m.write16(B + O.TR_ANS, ui == TR.SAVE and 1 or 0)
  m.write8(B + O.TR_SEQ, (m.read8(B + O.TR_SEQ) + 1) & 0xFF)
end

local function free(c)
  local m = c.env.mem
  return not c.talk and not c.menu and not c.reset and m.read8(B + O.TR_ACTIVE) == 0 and m.read8(A.sLockFieldControls) == 0
    and m.read32(A.gMain + 4) ~= 0
end

-- The giver's script: it freezes the player (`lock`, a frame), asks whether the flag is set, gives the item, waits for its text to be read
-- and only then sets the flag. No game saves inside it
local function talk(w, c, text)
  if not free(c) or mark(w, c) == 1 then return false end
  F.set_flag(c.env, BADGE)
  controls(c, 1, 1)
  c.talk = { left = text }
  return true
end

local function talk_tick(w, c)
  local t, m = c.talk, c.env.mem
  if not t then return end
  if not t.asked then
    t.asked = true
    if mark(w, c) == 1 then controls(c, 0); c.talk = nil; return end
    if w.item.other then F.set_flag(c.env, w.item.mark); return end
    if w.item.leader or got(c) == 0 then -- an HM or a key item the partner's delivery brought before is given again, as it always was
      m.write8(GOT, m.read8(GOT) + 1); m.write8(BAG, m.read8(BAG) + 1)
    end
    F.gift_note(c.env, mailbox.GIFT.ADD, w.item.id, 0, 1, w.item.pocket)
    return
  end
  t.left = t.left - 1
  if t.left > 0 then return end
  if w.item.other then -- the second one is chosen
    if got(c) == 0 then m.write8(GOT, 1); m.write8(BAG, m.read8(BAG) + 1); m.write8(SECOND, 1) end -- (given again: as below)
    F.gift_note(c.env, mailbox.GIFT.ADD, w.item.other, 0, 1, w.item.pocket)
  end
  F.set_flag(c.env, w.item.mark)
  controls(c, 0)
  c.talk = nil
end

-- ---- the world ---------------------------------------------------------------------------------------------------------

local function frames(w, n)
  for _ = 1, n do
    w.frame = w.frame + 1
    local s = {}
    for i, c in ipairs(w.c) do s[i] = c.coop.sock or NONE end
    if #s == 2 then w.relay.pump(s[1], s[2]) else for _, x in ipairs(s) do w.relay.pump(x) end end
    for _, c in ipairs(w.c) do
      c.coop:on_frame()
      F.stub_frame(c.env)
      if (c.env.saves or 0) > c.saves then c.saves = c.env.saves; save(w, c) end -- the start menu's save
      script(w, c)
      talk_tick(w, c)
      if c.reset then
        c.reset = c.reset - 1
        if c.reset == 0 then c.env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1); c.reset = nil end
      end
      check(w, c, "a game")
    end
  end
end

local function join(w, c)
  if w.trio then
    assert(c.coop:connect("127.0.0.1"))
    c.coop.joining = { addr = "127.0.0.1", room = w.room }
    c.coop:install()
    c.coop:send({ t = "join", room = w.room, seat = c.seat })
  else
    assert(c.coop:join(w.room, "127.0.0.1"))
  end
end

-- opts: n players, item, on (the rule; nil for an item it does not speak of), own (each their own story), save (the joint save number they start from), cp
local function world(opts)
  require("lib.flagpolicy").individual = opts.own == true
  local w = { item = opts.item or TM, on = opts.on, own = opts.own, trio = opts.n == 3, c = {}, bad = {}, frame = 0 }
  w.say = say_in(w)
  w.relay = w.trio and F.trio_relay() or F.relay({ keep = true })
  w.strict = not w.item.leader or w.on == true -- with the rule off a Leader's TM is each player's own business, as it always was
  function w.fail(s) if not w.bad[s] then w.bad[s] = true; w.bad[#w.bad + 1] = s end end
  for seat = 0, (opts.n or 2) - 1 do
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 9 + seat, 10, 1, seat % 2)
    F.set_var(env, Coop.SAVE_VAR, opts.save or 3)
    local c = { seat = seat, battery = env.mem.readRange(SB1, 0x2000), fs = opts.cp and memfs() or nil }
    w.c[seat + 1] = c
    start(w, c)
  end
  assert(w.c[1].coop:host("127.0.0.1", nil, w.trio and 3 or nil))
  frames(w, 1)
  w.room = w.c[1].coop.room
  for i = 2, #w.c do join(w, w.c[i]); frames(w, 3) end
  frames(w, opts.cp and Coop.CP_RETRY + 30 or 30)
  for _, c in ipairs(w.c) do assert(c.coop:_synced(), "together after the hello") end
  return w
end

local function cut(c) c.coop:disconnect("lost", "test"); c.coop.reconnect_at = nil end
local function back(c) if not c.coop.sock and c.coop.link then c.coop.reconnect_at = c.coop.frame + 1 end end
local function close(w, c) cut(c); start(w, c) end -- the app closed and opened: its battery save, no memory of anything else
local function menu(c, on) c.menu = on; controls(c, on and 1 or 0) end
local function ask_save(w, c) -- START > SAVE
  if c.coop.seen then c.env.mem.write8(B + O.SV_STATE, SV.ASK)
  else save(w, c); c.env.mem.write16(A.gSaveAttemptStatus, 1) end
end

local function until_(w, max, done)
  for _ = 1, max do
    frames(w, 1)
    if done() then return true end
  end
  return false
end

local function together(w)
  for _, c in ipairs(w.c) do
    if not free(c) or c.coop.trade:busy() or c.coop.native_save or not c.coop:_synced() or #c.coop.gift_q > 0 or c.coop.pending_state then return false end
  end
  return true
end

-- Every menu shut, every text read, everybody in the room again: what each game has in the end
local function settle(w)
  for round = 1, 2 do
    for _, c in ipairs(w.c) do
      if c.menu and c.env.mem.read8(B + O.SV_STATE) == SV.IDLE then menu(c, false) end
      if c.talk then c.talk.left = 1 end
      c.full = nil
    end
    frames(w, 30)
    for _, c in ipairs(w.c) do if c.menu then menu(c, false) end end
    if round == 2 then -- a rejoin, which weighs the stories again
      for i = 2, #w.c do cut(w.c[i]) end
      frames(w, 5)
    end
    for _, c in ipairs(w.c) do if not c.coop.sock then if c.coop.link then back(c) else join(w, c) end end end
    if not until_(w, 4000, function() return together(w) end) then w.fail("not together in the end") end
    frames(w, 60)
    if round == 1 then
      local any = false
      for _, c in ipairs(w.c) do any = any or mark(w, c) == 1 end
      if not any then -- whoever got it left that game without saving: they talk to the giver again
        for _, c in ipairs(w.c) do if talk(w, c, 5) then break end end
        frames(w, 60)
      end
    end
  end
  for _, c in ipairs(w.c) do
    -- with the rule off nobody brings a missed TM, but the Leader still has this player's: each gets theirs once, and nobody a second
    -- (live, a full bag still loses it with the rule off, as ever)
    if mark(w, c) ~= 1 and w.item.leader and w.on == false and talk(w, c, 5) then frames(w, 60) end
    if mark(w, c) ~= 1 then w.fail(string.format("the end: seat %d has no flag", c.seat)) end
    if w.item.leader and w.on == false and got(c) ~= 1 and not (c.was_full and got(c) == 0) then w.fail(string.format("the end: seat %d has %d", c.seat, got(c))) end
    if w.strict and got(c) ~= 1 then w.fail(string.format("the end: seat %d has %d", c.seat, got(c))) end
  end
end

local function clean(w, why) assert(#w.bad == 0, (why and why .. ": " or "") .. table.concat(w.bad, "; ", 1, math.min(#w.bad, 4))) end

-- ---- the fault that started this file --------------------------------------------------------------------------------------

-- B has START open: the TM waits for the menu to close, and A's flag arrives meanwhile. B saves there, closes the app and opens it.
function T.a_flag_that_arrives_while_its_tm_waits_is_not_saved_without_it()
  local w = world({ on = true })
  local a, b = w.c[1], w.c[2]
  menu(b, true)
  frames(w, 5)
  assert(talk(w, a, 40))
  frames(w, 100)
  assert(#b.coop.gift_q == 1 and got(b) == 0, "the TM waits")
  ask_save(w, b)
  frames(w, 100)
  close(w, b)
  join(w, b)
  frames(w, 100)
  settle(w)
  clean(w)
end

-- ---- every road a mark comes in by ---------------------------------------------------------------------------------------------

-- The one door: a write of the partner's that does not go through Coop:_story_write would set marks whose item is owed. Besides it, only
-- the item's own delivery (Coop:_item_in) applies one, and Coop:_givers_gone the switches that hide a giver, which are no marks.
function T.the_partners_writes_have_one_door()
  local function count(path, what)
    local h = assert(io.open(path, "r")); local s = h:read("a"); h:close()
    return select(2, s:gsub(what, ""))
  end
  local p = assert(io.popen("find lua/lib -name '*.lua'"))
  local n = 0
  for path in p:lines() do
    if path ~= "lua/lib/flagsync.lua" then
      local k = count(path, "sync:apply%(")
      n = n + k
      assert(k == 0 or path == "lua/lib/coop/starters.lua", path .. " writes the partner's story by itself")
    end
  end
  p:close()
  assert(n == 3, "Coop:_story_write, Coop:_item_in and Coop:_givers_gone")
end

local function has(w, c, n, f) return got(c) == n and mark(w, c) == f end

-- Live, with nothing but the mark: the delivery was lost with the connection, or never was (an older partner away). It is owed, and comes.
function T.a_live_flag_whose_item_never_came_brings_it()
  for _, item in ipairs({ TM, HM, KEY }) do
    local w = world({ on = true, item = item })
    menu(w.c[2], true)
    w.c[1].env.mem.write8(GOT, 1)
    F.set_flag(w.c[1].env, item.mark)
    frames(w, 30)
    assert(has(w, w.c[2], 0, 0) and #w.c[2].coop.gift_q == 1, "owed: neither goes in with the menu open")
    menu(w.c[2], false)
    frames(w, 30)
    assert(has(w, w.c[2], 1, 1), "both at once")
  end
end

-- Some givers set the mark first and give the item after it (FireRed's Poké Flute): both come, one is given
function T.a_flag_that_comes_before_its_delivery_gives_one_item()
  for _, item in ipairs({ HM, KEY }) do
    for _, open in ipairs({ true, false }) do
      local w = world({ item = item })
      local a, b = w.c[1], w.c[2]
      menu(b, open)
      a.env.mem.write8(GOT, 1); a.env.mem.write8(BAG, 1) -- one script to its end: nobody sees the moment between the two
      F.set_flag(a.env, item.mark)
      frames(w, 5)
      F.gift_note(a.env, mailbox.GIFT.ADD, item.id, 0, 1, item.pocket)
      frames(w, 30)
      menu(b, false)
      frames(w, 60)
      assert(has(w, a, 1, 1) and has(w, b, 1, 1))
      clean(w)
    end
  end
end

-- Held during a shared scene: let go when it ends, and still not without the item
function T.a_flag_held_during_a_scene_is_owed_too()
  local w = world({ on = true })
  local a, b = w.c[1], w.c[2]
  b.coop.ls_pend = b.coop.frame + 100000 -- a shared scene is about to run here
  controls(b, 1, 1)
  a.env.mem.write8(GOT, 1)
  F.set_flag(a.env, TM.mark)
  frames(w, 20)
  assert(#b.coop.flags_held == 1 and has(w, b, 0, 0), "held")
  b.coop.ls_pend = nil
  controls(b, 1, 2) -- the scene is over, and a menu is open
  frames(w, 5)
  assert(#b.coop.flags_held == 0 and has(w, b, 0, 0) and #b.coop.gift_q == 1, "let go, and owed")
  controls(b, 0)
  frames(w, 30)
  assert(has(w, b, 1, 1))
  clean(w)
end

-- The merge at the join, two and three players: the menu is open, the game is saved and closed before the item goes in
function T.a_flag_merged_at_a_join_is_owed_through_a_save_and_a_close()
  for _, n in ipairs({ 2, 3 }) do
    for _, item in ipairs({ TM, HM, KEY }) do
      local w = world({ n = n, on = true, item = item })
      local a, b = w.c[1], w.c[2]
      b.coop:leave()
      assert(until_(w, 1000, function() return talk(w, a, 5) end), "A goes on alone")
      frames(w, 30)
      save(w, a)
      close(w, b)
      menu(b, true)
      join(w, b)
      frames(w, 100)
      assert(has(w, b, 0, 0), "owed")
      save(w, b)
      close(w, b)
      assert(has(w, b, 0, 0), "and the save says so")
      join(w, b)
      frames(w, 100)
      for _, c in ipairs(w.c) do assert(has(w, c, 1, 1), "seat " .. c.seat .. " of " .. n) end
      settle(w)
      clean(w)
    end
  end
end

-- "Individual", where the story comes only with a Reunite: B takes A's with the menu open, saves and closes; the second Reunite brings it
function T.a_flag_a_reunite_brings_is_owed_too()
  for _, item in ipairs({ HM, KEY, TM }) do
    local w = world({ on = true, item = item, own = true })
    local a, b = w.c[1], w.c[2]
    a.env.mem.write8(GOT, 1)
    F.set_flag(a.env, item.mark)
    frames(w, 20)
    assert(has(w, b, 0, 0), "each their own story")
    local function reunite()
      local s = a.coop.save
      F.started(a.env); F.started(b.env)
      assert(b.coop:_reunite_apply(flagsync.hex(s:flags_raw()), flagsync.hex(s:vars_raw())))
    end
    save(w, a) -- B comes back with a game closed since: A goes on from its save too
    menu(b, true)
    reunite()
    frames(w, 20)
    assert(has(w, b, 0, 0) and #b.coop.gift_q == 1, "owed")
    save(w, b)
    close(w, b)
    join(w, b)
    frames(w, 100)
    assert(has(w, b, 0, 0), "and the save says so")
    reunite()
    frames(w, 30)
    assert(has(w, b, 1, 1), "both at once")
    clean(w)
  end
  require("lib.flagpolicy").individual = false
end

-- A checkpoint loaded: what came after it never happened in either game, and it comes again once
function T.a_checkpoint_loaded_takes_the_item_and_its_flag_back_together()
  local w = world({ on = true, cp = true })
  local a, b = w.c[1], w.c[2]
  assert(until_(w, 3000, function() return a.coop:cp_save(1) == true end), "saved")
  frames(w, 60)
  local id = a.coop.cp.idx.pairs[a.coop.cp_pair].slots["1"].id
  assert(talk(w, a, 40))
  frames(w, 100)
  assert(has(w, a, 1, 1) and has(w, b, 1, 1))
  assert(a.coop:cp_load(id))
  frames(w, 30)
  b.coop:cp_answer(true)
  assert(until_(w, 3000, function() return has(w, a, 0, 0) and has(w, b, 0, 0) end), "both went back")
  assert(until_(w, 3000, function() return together(w) end))
  assert(talk(w, a, 40))
  frames(w, 200)
  assert(has(w, a, 1, 1) and has(w, b, 1, 1))
  clean(w)
end

-- A full bag: the mark stays out, so it is still owed; the next join brings it
function T.an_item_that_did_not_fit_is_still_owed()
  for _, item in ipairs({ TM, HM, KEY }) do
    local w = world({ on = true, item = item })
    local a, b = w.c[1], w.c[2]
    b.full = true
    assert(talk(w, a, 40))
    frames(w, 100)
    assert(has(w, a, 1, 1) and has(w, b, 0, 0), "no room")
    b.full = nil
    settle(w)
    assert(has(w, b, 1, 1))
    clean(w)
  end
end

-- An older partner's delivery says nothing of the Leader (no `tm`): given as ever, its flag goes in alone after it, and with the rule on a
-- delivery sent again once the flag is here gives no second one
function T.an_older_partners_leader_tm_is_given_once()
  local w = world({ on = true })
  local b = w.c[2]
  local function old(id) b.coop:_handle({ t = "gf", k = mailbox.GIFT.ADD, i = TM.id, n = 1, id = id, b = 0 }) end
  old(1)
  frames(w, 20)
  assert(has(w, b, 1, 0), "the TM")
  b.coop:_handle({ t = "flags", f = { { TM.mark, 1 } }, v = {} })
  frames(w, 20)
  assert(has(w, b, 1, 1), "and its flag")
  old(2)
  frames(w, 20)
  assert(has(w, b, 1, 1), "no second one")
  clean(w)
end

-- A mark that waits for its item is no step behind: B, who goes on alone with the item still to come (a menu open, a full bag), is the one
-- further on when it comes back, in both games, and keeps what it did
function T.a_player_who_goes_on_alone_while_owed_keeps_their_story()
  local policy, idx = require("lib.flagpolicy"), 90
  while not policy.var(idx) do idx = idx + 1 end
  for _, n in ipairs({ 2, 3 }) do
    for _, item in ipairs({ HM, KEY, TM, BIKE }) do
      for _, full in ipairs({ false, true }) do
        local w = world({ n = n, on = true, item = item })
        local a, b = w.c[1], w.c[2]
        if full then b.full = true else menu(b, true) end
        frames(w, 5)
        assert(talk(w, a, 5))
        frames(w, 100)
        assert(has(w, b, 0, 0), "owed")
        cut(b)
        frames(w, 700) -- longer than the live writes are remembered
        if b.menu then menu(b, false) end
        b.full = nil
        F.set_var(b.env, idx, 7)
        frames(w, 60)
        back(b)
        frames(w, 300)
        for _, c in ipairs(w.c) do
          assert(c.coop.save:var(idx) == 7, string.format("%d players, item %d: seat %d has the step undone", n, item.id, c.seat))
          assert(has(w, c, 1, 1), "and the item")
        end
        clean(w)
      end
    end
  end
end

-- Rydel's flag comes before the choice: B waits for the bike A picks, near or with a menu open, and gets that one; never the flag alone
function T.the_bike_that_was_chosen_is_the_one_delivered()
  for _, how in ipairs({ "near", "a menu open", "a menu shut before the choice" }) do
    local w = world({ item = BIKE })
    local a, b = w.c[1], w.c[2]
    menu(b, how ~= "near")
    assert(talk(w, a, 60))
    frames(w, 30)
    assert(mark(w, a) == 1 and has(w, b, 0, 0), "not chosen yet")
    if how ~= "a menu open" then menu(b, false) end
    frames(w, 100)
    menu(b, false)
    frames(w, 30)
    for _, c in ipairs(w.c) do assert(has(w, c, 1, 1) and c.env.mem.read8(SECOND) == 1, how .. ": seat " .. c.seat) end
    settle(w)
    clean(w)
  end
end

-- The choice never reached B (cut in the middle, B saves and closes): the join finds the flag clear, and brings a bike
function T.a_bike_whose_choice_never_came_is_owed_at_the_join()
  for _, closed in ipairs({ false, true }) do
    local w = world({ item = BIKE })
    local a, b = w.c[1], w.c[2]
    menu(b, true)
    assert(talk(w, a, 60))
    frames(w, 30)
    save(w, b)
    cut(b)
    frames(w, 100)
    if closed then -- B comes back with a game closed since: A goes on from its save too
      save(w, a)
      close(w, b)
      join(w, b)
    else
      menu(b, false)
      back(b)
    end
    frames(w, 200)
    assert(has(w, a, 1, 1) and has(w, b, 1, 1))
    settle(w)
    clean(w)
  end
end

-- A hands the item over while B's still waits: the story has no use for it any more, so only the flag goes in
function T.an_item_handed_over_while_it_waited_is_not_given()
  for _, item in ipairs({
    { id = 269, mark = 0x8F, ends = 0x95, pocket = 5 }, -- Devon Goods
    { id = 274, mark = 0xBC, ends = 0xBD, pocket = 5 }, -- Letter
    { id = 280, mark = 0x73, ends = 0xE5, pocket = 5 }, -- Meteorite
  }) do
    for _, sent in ipairs({ false, true }) do -- with nothing but the flag, and with its delivery
      for _, apart in ipairs({ false, true }) do -- handed over with B in a menu, and with B's connection cut
        local w = world({ item = item })
        local a, b = w.c[1], w.c[2]
        menu(b, true)
        frames(w, 5)
        a.env.mem.write8(GOT, 1)
        if sent then F.gift_note(a.env, mailbox.GIFT.ADD, item.id, 0, 1, item.pocket) end
        frames(w, 5)
        F.set_flag(a.env, item.mark)
        frames(w, 60)
        assert(has(w, b, 0, 0) and #b.coop.gift_q == 1, "owed")
        if apart then cut(b) end
        F.set_flag(a.env, item.ends)
        frames(w, 60)
        menu(b, false)
        if apart then back(b) end
        frames(w, 300)
        assert(has(w, b, 0, 1) and F.flag(b.env, item.ends) == 1, string.format("item %d, sent %s, apart %s", item.id, tostring(sent), tostring(apart)))
        assert(#b.coop.gift_q == 0 and b.coop.gift_last == b.coop:_qin(), "and the delivery is counted")
      end
    end
  end
end

-- With the rule off a Leader's flag is no debt: it goes in alone as it always did, and gives nothing
function T.a_leaders_flag_is_no_debt_with_the_rule_off()
  local w = world({ on = false })
  F.set_flag(w.c[1].env, TM.mark)
  frames(w, 30)
  assert(has(w, w.c[2], 0, 1))
end

-- ---- a gift the shared story gives to both, and one bag is full ---------------------------------------------------------------

local SHARE = { id = 182, mark = 0x110, pocket = 1 } -- any thing of the bag whose giver stays: the Exp. Share
local QUAKE = { id = 9, mark = 0x100, pocket = 1 } -- one whose giver goes away: with the mark, or never
local LATE = 700 -- frames in which an item that did not fit is asked again

-- The scene gave to the partner alone: the mark stays out, live, through a save, a closed app and a rejoin, and the giver still has it
function T.a_full_bag_leaves_the_mark_of_a_giver_who_stays_out()
  for _, n in ipairs({ 2, 3 }) do
    local w = world({ n = n, item = SHARE })
    local a, b = w.c[1], w.c[2]
    b.full = true
    assert(talk(w, a, 5))
    frames(w, 100)
    assert(has(w, a, 1, 1) and has(w, b, 0, 0), "the partner's mark did not close the giver")
    save(w, a); save(w, b)
    close(w, b)
    b.full = nil
    join(w, b)
    frames(w, 100)
    assert(has(w, a, 1, 1) and has(w, b, 0, 0), "nor at a rejoin")
    assert(talk(w, b, 5))
    frames(w, LATE)
    for _, c in ipairs(n == 2 and w.c or { a, b }) do assert(has(w, c, 1, 1), "one each") end
    clean(w)
  end
end

-- The giver is gone, or the item is delivered too: once there is room it comes by itself, with its mark, once, and no rejoin is needed
function T.a_full_bag_is_asked_again_without_a_rejoin()
  for _, item in ipairs({ QUAKE, HM, KEY, { id = 372, mark = 0x151, pocket = 5 } }) do
    for _, how in ipairs({ "room", "save" }) do
      local w = world({ item = item })
      local a, b = w.c[1], w.c[2]
      b.full = true
      assert(talk(w, a, 40))
      frames(w, 100)
      assert(has(w, a, 1, 1) and has(w, b, 0, 0), "no room")
      frames(w, LATE * 2)
      assert(has(w, b, 0, 0), "still none")
      if how == "save" then save(w, a); save(w, b); close(w, b) end
      b.full = nil
      if how == "save" then join(w, b) end
      frames(w, LATE)
      if how == "save" and item.id == 372 then -- its giver stays: the join leaves it to them
        assert(has(w, b, 0, 0) and talk(w, b, 5))
        frames(w, 60)
      end
      assert(has(w, a, 1, 1) and has(w, b, 1, 1), string.format("item %d after %s: %d, flag %d", item.id, how, got(b), mark(w, b)))
      frames(w, LATE)
      settle(w)
      clean(w)
    end
  end
end

-- A gift whose only mark is a scene's var (the Great Ball for the Devon Goods)
function T.a_scene_with_no_flag_owes_its_gift_to_a_full_bag()
  for _, mine in ipairs({ false, true }) do
    local w = world({ item = { id = 3, mark = 0x90, pocket = 2 } })
    w.strict = false
    local a, b = w.c[1], w.c[2]
    b.full = true
    if mine then -- this game's own script gave it, and its var is about to follow
      b.env.mem.write8(GOT, 1)
      F.gift_note(b.env, mailbox.GIFT.ADD, 3, 0, 1, 2)
      frames(w, 5)
    end
    F.set_var(a.env, 0x5A, 5)
    frames(w, 60)
    assert(b.coop.save:var(0x5A) == 5, "the story goes on")
    b.full = nil
    frames(w, LATE * 2)
    assert(got(b) == 1, "one: " .. got(b))
  end
end

-- What a live mark of a gift may be is said of flags the join tables hold
function T.the_live_gifts_are_marks_of_the_join_tables()
  local marks = require("lib.coop.continue_marks")
  for _, t in ipairs({ marks.EMERALD, marks.FRLG }) do
    local left = {}
    for _, id in ipairs(t.left) do left[id] = true end
    for id in pairs(t.left_until or {}) do left[id] = true end
    for _, g in ipairs(t.give) do assert(not left[g[1]], "one kind") end
    for _, id in ipairs(t.bag) do assert(left[id] and not t.things[id], string.format("0x%X", id)) end
    for id in pairs(t.things) do assert(left[id], string.format("0x%X", id)) end
  end
end

-- ---- anything in any order ---------------------------------------------------------------------------------------------------

-- One run: random steps, a random pause after each, and then what everybody has. Returns what is wrong and the steps taken
local function play(seed, opts)
  local r = seed * 2654435761 % 0x100000000
  local function rnd(n) r = (r * 1103515245 + 12345) & 0x7FFFFFFF; return (r >> 8) % n end
  math.randomseed(seed)
  local w = world(opts)
  local steps = {}
  local function any() return w.c[rnd(#w.c) + 1] end
  local ACTS = {
    { 5, "talks", function(c) return talk(w, c, 1 + rnd(120)) end },
    { 4, "opens the menu", function(c) return free(c) and (menu(c, true) or true) end },
    { 4, "shuts the menu", function(c) return c.menu and c.env.mem.read8(B + O.SV_STATE) == SV.IDLE and (menu(c, false) or true) end },
    { 5, "saves", function(c)
      if c.menu and c.env.mem.read8(B + O.SV_STATE) == SV.IDLE then ask_save(w, c); return true end
    end },
    { 3, "is closed and opened", function(c) close(w, c); return true end },
    { 2, "is cut", function(c) return c.coop.sock and (cut(c) or true) end },
    { 6, "comes back", function(c)
      if c.coop.sock then return false end
      if c.coop.link then back(c) else join(w, c) end
      return true
    end },
    { 1, "leaves", function(c) if c.seat == 0 or not c.coop.sock then return false end c.coop:leave(); return true end },
    { 1, "has a full bag", function(c) c.full = not c.full; c.was_full = true; return true end },
    { 1, "uses the TM", function(c)
      if w.item.leader and c.env.mem.read8(BAG) > 0 then c.env.mem.write8(BAG, c.env.mem.read8(BAG) - 1); return true end
    end },
  }
  local total = 0
  for _, a in ipairs(ACTS) do total = total + a[1] end
  for _ = 1, 6 + rnd(14) do
    for _ = 1, 10 do -- until one that can be done now
      local x, act = rnd(total), nil
      for _, a in ipairs(ACTS) do if x < a[1] then act = a; break end x = x - a[1] end
      local c = any()
      if act[3](c) then w.say(c, act[2]); steps[#steps + 1] = string.format("%d %s", c.seat, act[2]); break end
    end
    local wait = ({ 1, 3, 10, 30, 90 })[rnd(5) + 1]
    steps[#steps + 1] = "+" .. wait
    frames(w, wait)
  end
  settle(w)
  return w, table.concat(steps, " ")
end

-- OWED_SEEDS: how many runs of each kind (the everyday number is small: a run plays a few hundred frames of two or three whole apps)
local SEEDS = tonumber(os.getenv("OWED_SEEDS") or "") or 5
local FROM = tonumber(os.getenv("OWED_FROM") or "") or 1
local ONLY = os.getenv("OWED_ONLY") -- one kind alone
local function many(name, opts)
  if ONLY and ONLY ~= name then return end
  T["any_order_" .. name] = function()
    local bad, first = 0, nil
    for seed = FROM, FROM + SEEDS - 1 do
      local ok, w, steps = xpcall(play, debug.traceback, seed, opts)
      if not ok or #w.bad > 0 then
        bad = bad + 1
        first = first or string.format("seed %d: %s [%s]", seed, ok and table.concat(w.bad, "; ", 1, math.min(#w.bad, 3)) or w, tostring(steps))
      end
    end
    assert(bad == 0, string.format("%d of %d runs: %s", bad, SEEDS, tostring(first)))
  end
end
many("a_leaders_tm", { on = true })
many("a_leaders_tm_with_the_rule_off", { on = false })
many("a_leaders_tm_of_a_new_pair", { on = true, save = 0 })
many("a_leaders_tm_three_players", { on = true, n = 3 })
many("a_leaders_tm_three_players_with_the_rule_off", { on = false, n = 3 })
many("an_hm", { item = HM })
many("an_hm_three_players", { item = HM, n = 3 })
many("a_key_item", { item = KEY })
many("a_bike", { item = BIKE })
many("a_bike_three_players", { item = BIKE, n = 3 })

-- The story told to a game about to go back: A's app is closed and opened (its battery save is behind) and A plays on alone; B, still in
-- the game A left, hears A's story and is sent back to the shared save. What it heard goes with the game it leaves: A tells it again.
function T.a_story_told_to_a_game_that_goes_back_is_told_again()
  for _, n in ipairs({ 2, 3 }) do for _, live in ipairs({ false, true }) do
    local w = world({ item = HM, n = n })
    local a, b = w.c[1], w.c[2]
    F.set_var(a.env, 0x92, 5); frames(w, 40)
    if not live then cut(b) end
    close(w, a); frames(w, 10)
    F.set_flag(a.env, 0x500); F.set_flag(a.env, 0x501); F.set_var(a.env, 0x92, 8); frames(w, 60)
    if not live then back(b) end
    join(w, a)
    frames(w, 1200)
    for i, c in ipairs(w.c) do
      local got = F.flag(c.env, 0x500) .. F.flag(c.env, 0x501) .. F.var(c.env, 0x92)
      assert(got == "118" and c.coop:_synced(), n .. " players, " .. (live and "in the room" or "both back") .. ": game " .. i .. " has " .. got)
    end
  end end
end

return T
