-- SPDX-License-Identifier: GPL-3.0-or-later

local F = require("test.fake")
local Coop = require("lib.coop")
local mailbox = require("lib.mailbox")
local screen = require("lib.screen")
local N = require("lib.names")
local syms = require("data.symbols")
local A = syms.addr
local SA = screen.A
local loader = require("lib.loader")
local art = require("lib.art")
local T = {}

-- Speed: every case boots two games and installs the stub in both (about 20 KB written byte by byte into the fake ROM, the
-- characters' art too). The first install is real and its writes are recorded; a later install into a game in the same state
-- (the fresh boot every case starts from) replays them. T.install_replay_is_the_install checks that the two are the same.
-- The art is not part of any race. Both are put back after each test (other test files run in the same process).
local real_install, real_art = loader.install, art.apply
local recorded -- { pre = { cb1, cb2 }, writes = { [addr] = byte } }
local function fast_install(env)
  local m = env.mem
  local pre = { m.read32(A.gMain), m.read32(A.gMain + 4) }
  if recorded and recorded.pre[1] == pre[1] and recorded.pre[2] == pre[2] then
    local b = m.bytes
    for a, v in pairs(recorded.writes) do b[a] = v end
    return true
  end
  local w8, rec = m.write8, {}
  m.write8 = function(a, v) rec[a] = v & 0xFF; w8(a, v) end
  local ok, err = real_install(env)
  m.write8 = w8
  if ok and not recorded then recorded = { pre = pre, writes = rec } end
  return ok, err
end
-- The rules in force are merged from the defaults several times a frame (a third of the time of a fake frame): within one frame
-- of the race clock, for the same rule tables, the merge is the same, so it is kept for that frame. (Only a rule table changed
-- in place within a frame would differ; no race case changes the rules while it runs.)
local probe = Coop.new(F.rom_env())
local Class, XClass = getmetatable(probe).__index, getmetatable(probe.extras).__index -- the client's and its extras' methods
local real_rules, real_eff = Class._rules, XClass.effective
local clock = 0
local function memo_rules(self)
  local c = self._race_rules
  if c and c.at == clock and c.p == self.pair.rules and c.h == self.host_rules and c.l == self.rnd_lock then return c.r end
  local r = real_rules(self)
  self._race_rules = { at = clock, p = self.pair.rules, h = self.host_rules, l = self.rnd_lock, r = r }
  return r
end
local function memo_eff(self)
  local c, t = self._race_eff, self.tbl()
  if c and c.at == clock and c.t == t then return c.r end
  local r = real_eff(self)
  self._race_eff = { at = clock, t = t, r = r }
  return r
end
local function fast(fn)
  return function()
    loader.install, art.apply, Class._rules, XClass.effective = fast_install, function() return true end, memo_rules, memo_eff
    local ok, err = xpcall(fn, debug.traceback)
    loader.install, art.apply, Class._rules, XClass.effective = real_install, real_art, real_rules, real_eff
    if not ok then error(err, 0) end
  end
end

local P = 0x081E811F -- LittlerootTown_EventScript_GoSaveBirchTrigger (story, in the one-time table)
local CTX, STATUS, LOCK = A.sGlobalScriptContext, A.sGlobalScriptContextStatus, A.sLockFieldControls
local KEY_A, KEY_B = 1, 2

-- a small deterministic generator (xorshift32)
local function rng(seed)
  local x = (seed * 2654435761 + 1) & 0xFFFFFFFF
  if x == 0 then x = 1 end
  return function(n) -- an integer in [0, n)
    x = x ~ ((x << 13) & 0xFFFFFFFF); x = x ~ (x >> 17); x = x ~ ((x << 5) & 0xFFFFFFFF)
    return x % n
  end
end

-- the network profiles: frames a message takes from one game to the other (both legs)
local NETS = {
  N0 = function() return 0 end,
  N1 = function(r) -- 80 ms one way + up to 30 ms jitter, at 60 frames a second; one message in 40 waits behind a 400 ms stall
    local f = (80 + r(31)) * 60 // 1000
    if r(40) == 0 then f = f + 24 end
    return f
  end,
}
local MAX_DELAY = 6 + 24

-- Two games connected through the fake relay with the network `net`; both in the overworld on the same tile (no walk first).
-- setup(env): what each game holds besides (the map's objects), before the first frame
local function world(seed, net, setup)
  local r = rng(seed)
  local now = 0
  local relay = F.relay({ net = { now = function() return now end, delay = function() return NETS[net](r) end } })
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, 0, 9, 10, 10, 1, 0)
  F.game_boot(envB, 0, 9, 10, 10, 1, 1)
  if setup then setup(envA); setup(envB) end
  envA.socket, envB.socket = relay.socket, relay.socket
  local w = { r = r, envA = envA, envB = envB, frame = 0, errors = {} }
  for _, env in ipairs({ envA, envB }) do
    env.held = 0
    env.keys = { get = function() return env.held end, clear = function(k) env.held = env.held & ~k end,
      add = function(k) env.held = env.held | k end }
    local notices = env.notices
    env.notify = function(t) notices[#notices + 1] = { at = w.frame, t = t } end
  end
  w.a, w.b = Coop.new(envA), Coop.new(envB)
  w.games = { { c = w.a, env = envA }, { c = w.b, env = envB } }
  -- one frame: the network, then the two games in a random order (each: our frame callback, the stub, the keys read and the
  -- game's answer to what it read), then the players' presses are released
  function w.step(game)
    T.frames = (T.frames or 0) + 1
    clock = clock + 1
    now = now + 1
    w.frame = now
    local first = r(2) + 1
    for k = 0, 1 do
      local g = w.games[(first + k - 1) % 2 + 1]
      if g.c.sock then g.c.sock:poll() end
      g.c:on_frame(); F.stub_frame(g.env)
      g.c:on_keys_read()
      if game then game(g, g.env.held) end
      g.env.held = 0
    end
  end
  function w.run(n, game) for _ = 1, n do w.step(game) end end
  function w.idle(env) env.mem.write8(STATUS, 2); env.mem.write8(LOCK, 0) end
  -- connect: host, join, and wait until both are in lock-step
  assert(w.a:host("127.0.0.1")); w.step()
  assert(w.b:join(w.a.room, "127.0.0.1"))
  for _ = 1, 400 do
    w.step()
    if w.a.box:u8("LOCKSTEP") == 1 and w.b.box:u8("LOCKSTEP") == 1 and w.a.partner_present and w.b.partner_present then break end
  end
  assert(w.a.box:u8("LOCKSTEP") == 1 and w.b.box:u8("LOCKSTEP") == 1, "both in lock-step")
  T.connect = (T.connect or 0) + now
  w.idle(envA); w.idle(envB)
  w.run(2)
  return w
end

local function case_name(...) return table.concat({ ... }, " ") end
local function check(ok, name, what) if not ok then error(name .. ": " .. what, 2) end end

-- ---- the lock-step start -----------------------------------------------------------------------------------------------
-- The scene starts in both games exactly once, at about the same time (the "go" message's delay), whoever triggered first, and
-- a trigger refused while the request is out (the field fires again, a player presses A again) changes nothing.
local function lockstep_case(order, net, d, seed)
  local w = world(seed, net)
  local name = case_name("lockstep", order, net, "d=" .. d, "seed=" .. seed)
  local eA, eB = w.envA, w.envB
  local busyB, farB = 0, 0
  if order == "O4" then F.place_player(eB, 0, 16, 5, 5, 1); w.run(5); farB = 20 + (d + 6) * 4 end
  if order == "O5" then eB.mem.write8(LOCK, 1); busyB = 30 + (d + 6) * 6 end -- the start menu: the field controls held
  local startA, startB
  local tA = 0
  if order == "O2" then tA = nil end
  local tB = order == "O2" and 0 or order == "O3" and math.max(0, d) or nil
  if order == "O3" and d < 0 then tA, tB = -d, 0 end
  for t = 0, 900 do
    if t == farB and order == "O4" then F.place_player(eB, 0, 9, 10, 10, 1) end
    if t == busyB and order == "O5" then eB.mem.write8(LOCK, 0) end
    -- triggers: the first at its frame, and again every 60 frames while that game is free (the bot presses A again)
    for _, g in ipairs({ { env = eA, at = tA }, { env = eB, at = tB } }) do
      local m = g.env.mem
      if g.at and t >= g.at and (t - g.at) % 60 == 0 and m.read8(LOCK) == 0 and m.read8(STATUS) == 2
          and (g.env.scenes or 0) == 0 then
        F.field_start(g.env, P)
      end
    end
    w.step()
    if not startA and (eA.scenes or 0) > 0 then startA = t end
    if not startB and (eB.scenes or 0) > 0 then startB = t end
    if startA and startB and t > math.max(startA, startB) + 3 then break end
  end
  check(startA and startB, name, string.format("the scene started in both (A %s, B %s)", tostring(startA), tostring(startB)))
  check((eA.scenes or 0) == 1 and (eB.scenes or 0) == 1, name, "once in each game: " .. (eA.scenes or 0) .. "/" .. (eB.scenes or 0))
  check(math.abs(startA - startB) <= MAX_DELAY + 4, name, "at about the same time: A " .. startA .. " B " .. startB)
  local lead = order == "O2" and w.b or w.a
  if order ~= "O3" then check(lead.scene and lead.scene.role == "lead", name, "the one who triggered leads") end
  check(w.a.scene and w.b.scene and w.a.scene.role ~= w.b.scene.role, name, "one leads, one follows")
  return w
end

local ORDERS = { "O1", "O2", "O3", "O4", "O5" }
local OFFSETS = { -6, -3, -1, 0, 1, 2, 3, 6 }

T.lockstep_start_in_every_order_and_network = fast(function()
  local n = 0
  for _, order in ipairs(ORDERS) do
    for _, net in ipairs({ "N0", "N1" }) do
      for _, d in ipairs(OFFSETS) do
        for seed = 1, net == "N0" and 1 or 2 do lockstep_case(order, net, d, seed); n = n + 1 end
      end
    end
  end
  assert(n == 120, n)
end)

-- ---- the per-player step barrier -----------------------------------------------------------------------------------------
-- Both games open their own clock (story.STEPS) and close it at their own frames (one of them up to 1200 frames later): nobody
-- goes on before both are back, and both go on soon after the second one is.
-- kind: nil the wall clock; "battle" a wild battle of the scene (BattleMainCB2, each player fights in their own game); "whiteout"
-- the same battle, and the game of A loses it: its script is replaced by the whiteout's, so it never parks on the stand-in and
-- the partner must not wait for it
local function barrier_case(order, net, oA, oB, fA, fB, seed, kind)
  local w = lockstep_case(order, net, 0, seed)
  local name = case_name(kind or "barrier", order, net, oA, oB, fA, fB, "seed=" .. seed)
  local screen_cb2 = kind and (A.BattleMainCB2 | 1) or N("CB2_StartWallClock")
  local text = kind and "'s battle" or "to set the clock"
  local stand = mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  local back = 0x08F16004
  local open, done, released = { [w.envA] = oA, [w.envB] = oB }, { [w.envA] = fA, [w.envB] = fB }, {}
  local last = math.max(oA + fA, oB + fB)
  for t = 0, last + 200 do
    for _, env in ipairs({ w.envA, w.envB }) do
      local m = env.mem
      if t == open[env] then -- the scene's special opens the clock: the script waits natively, the screen is the game's own
        m.write32(CTX + 8, back); m.write8(STATUS, 0); m.write32(A.gMain + 4, screen_cb2)
        if kind then m.write32(A.gBattleTypeFlags, 0) end
      elseif t == open[env] + done[env] then -- the clock is set: back on the field, the script parks on the stand-in's waitstate
        check(m.read32(CTX + 8) == stand, name, "the script was pointed at the stand-in")
        m.write32(A.gMain + 4, A.CB2_Overworld | 1)
        if kind == "whiteout" and env == w.envA then
          m.write32(CTX + 8, 0x08F20000); m.write8(STATUS, 0) -- the whiteout's script (pret EventScript_WhiteOut) instead
        else
          m.write32(CTX + 8, stand + 1); m.write8(STATUS, 1)
        end
      end
    end
    w.step()
    for _, env in ipairs({ w.envA, w.envB }) do
      if not released[env] and t > open[env] + done[env] and env.mem.read8(STATUS) == 0 then released[env] = t end
    end
  end
  if kind == "whiteout" then -- B goes on as soon as it is back itself: A's lost battle left no step to wait for
    check(released[w.envB], name, "B goes on")
    check(released[w.envB] >= oB + fB, name, "B went on before it was back")
    check(released[w.envB] <= oB + fB + MAX_DELAY + 4, name, "B waited for a step that A never parks: " .. tostring(released[w.envB]))
    return
  end
  for _, env in ipairs({ w.envA, w.envB }) do
    local who = env == w.envA and "A" or "B"
    check(released[env], name, who .. " goes on")
    check(released[env] >= last, name, who .. " went on at " .. tostring(released[env]) .. " before the partner was back at " .. last)
    check(released[env] <= last + MAX_DELAY + 4, name, who .. " goes on soon after both are back: " .. released[env] .. " vs " .. last)
    check(env.mem.read8(stand + 2) | env.mem.read8(stand + 3) << 8 | env.mem.read8(stand + 4) << 16 | env.mem.read8(stand + 5) << 24
      == back, name, "the stand-in's goto leads back")
  end
  -- the first one back was told to wait (the step's text), the second one was not
  local first = (oA + fA <= oB + fB) and w.envA or w.envB
  local told = false
  for _, n in ipairs(first.notices) do if type(n) == "table" and n.t:find(text, 1, true) then told = true end end
  if oA + fA ~= oB + fB then check(told, name, "the first one back is told it waits") end
end

local function barrier_matrix(kind, seed0)
  local n = 0
  local R = rng(seed0)
  for _, order in ipairs(ORDERS) do
    for _, net in ipairs({ "N0", "N1" }) do
      for k = 1, 6 do
        local oA, oB = R(4), R(4)
        local fA, fB = 10 + R(90), 10 + R(90)
        if k == 1 and order == "O1" then fB = 1200 end -- one stays in its clock 1200 frames
        if k == 2 then fA, fB, oB = 50, 50, oA end -- both back on the same frame
        barrier_case(order, net, oA, oB, fA, fB, k, kind)
        n = n + 1
      end
    end
  end
  assert(n == 60)
end

T.step_barrier_in_every_order_and_network = fast(function() barrier_matrix(nil, 7) end)

-- A battle the scene starts is each player's own, in their own game: the same barrier after it, in every order and network
T.battle_barrier_in_every_order_and_network = fast(function() barrier_matrix("battle", 11) end)

-- A lost battle (whiteout) replaces the script: that player never parks and the partner is not kept waiting for it
T.battle_barrier_after_a_whiteout = fast(function()
  for _, order in ipairs(ORDERS) do
    for _, net in ipairs({ "N0", "N1" }) do
      barrier_case(order, net, 2, 3, 40, 900, 1, "whiteout") -- B stays in its battle long after A's whiteout
    end
  end
end)

-- A battle that is not the barrier's: a trainer battle (the pair engine's, or the original) and a pair battle in progress
T.battle_barrier_ignores_pair_and_trainer_battles = fast(function()
  local w = lockstep_case("O1", "N0", 0, 1)
  for _, env in ipairs({ w.envA, w.envB }) do
    env.mem.write32(CTX + 8, 0x08F16004); env.mem.write8(STATUS, 0)
    env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
    env.mem.write32(A.gBattleTypeFlags, 8) -- BATTLE_TYPE_TRAINER
  end
  for _ = 1, 20 do w.step() end
  assert(not w.a.scene.step and not w.b.scene.step, "a trainer battle is not a step")
  for _, env in ipairs({ w.envA, w.envB }) do env.mem.write32(A.gBattleTypeFlags, 0) end
  w.a.pb_request = { role = 1 } -- a pair battle asked and not over
  for _ = 1, 20 do w.step() end
  assert(not w.a.scene.step, "a pair battle in the making is not a step either")
  w.a.pb_request = nil
  for _ = 1, 20 do w.step() end
  assert(w.a.scene.step and w.a.scene.step.text == "story.wait_battle", "the same wild battle is a step")
end)

-- the Hall of Fame: its `special GameClear` never comes back to the script
-- (the Hall of Fame screen, the save, the credits, the reset), so the barrier is taken BEFORE it. Each game reaches the fade in
-- front of the special at its own frame (one of them up to 1200 frames later): neither runs GameClear before both are there, and
-- both run it soon after the second one is. drop: B leaves the room before it gets there; A runs it alone after the grace.
local function clear_case(order, net, oA, oB, seed, drop)
  local w = lockstep_case(order, net, 0, seed)
  local name = case_name(drop and "clear-drop" or "clear", order, net, oA, oB, "seed=" .. seed)
  local stand = mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  local at = 0x08F16010 -- the script's `special GameClear` (opcode, halfword index), and gSpecials[idx] pointing at GameClear
  local idx, specials, fade = 275, N("gSpecials"), 24
  local arrive, cleared = { [w.envA] = oA, [w.envB] = oB }, {}
  for _, env in ipairs({ w.envA, w.envB }) do
    local m = env.mem
    m.write8(at, 0x25); m.write8(at + 1, idx & 0xFF); m.write8(at + 2, idx >> 8)
    m.write32(specials + 4 * idx, N("GameClear"))
  end
  local last = drop and oA or math.max(oA, oB)
  for t = 0, last + (drop and 1200 or 200) do
    if drop and t == 5 then w.b:leave() end
    for _, env in ipairs({ w.envA, w.envB }) do
      local m = env.mem
      if not (drop and env == w.envB) and not cleared[env] then
        if t == arrive[env] then -- the fade before the special: a native wait, the next command is the special
          m.write32(CTX + 8, at); m.write8(STATUS, 0)
        elseif t == arrive[env] + fade then -- the fade is over: the script reads its next command
          local pc = m.read32(CTX + 8)
          if pc == at then cleared[env] = t -- nobody stopped it: GameClear runs now
          else check(pc == stand, name, "the script was pointed at the stand-in"); m.write32(CTX + 8, stand + 1); m.write8(STATUS, 1) end
        elseif t > arrive[env] + fade and m.read8(STATUS) == 0 and m.read32(CTX + 8) == stand + 1 then
          -- released: the stand-in's goto leads to the special
          local to = m.read8(stand + 2) | m.read8(stand + 3) << 8 | m.read8(stand + 4) << 16 | m.read8(stand + 5) << 24
          check(to == at, name, string.format("the stand-in's goto leads to the special: 0x%08X", to))
          cleared[env] = t
        end
      end
    end
    w.step()
  end
  if drop then
    check(cleared[w.envA], name, "A runs GameClear alone once B is gone")
    check(cleared[w.envA] >= oA + fade + 600 - MAX_DELAY - 8, name, "A waited the grace first: " .. tostring(cleared[w.envA]))
    return
  end
  local both = math.max(oA, oB) + fade
  for _, env in ipairs({ w.envA, w.envB }) do
    local who = env == w.envA and "A" or "B"
    check(cleared[env], name, who .. " runs GameClear")
    check(cleared[env] >= both, name, who .. " ran GameClear at " .. tostring(cleared[env]) .. " before the partner was in at " .. both)
    check(cleared[env] <= both + MAX_DELAY + 4, name, who .. " runs it soon after both are in: " .. cleared[env] .. " vs " .. both)
  end
  local first = oA <= oB and w.envA or w.envB
  local told = false
  for _, n in ipairs(first.notices) do if type(n) == "table" and n.t:find("Hall of Fame", 1, true) then told = true end end
  if oA ~= oB then check(told, name, "the first one in is told it waits") end
end

T.gameclear_waits_for_both_in_every_order_and_network = fast(function()
  local R, n = rng(13), 0
  for _, order in ipairs(ORDERS) do
    for _, net in ipairs({ "N0", "N1" }) do
      for k = 1, 4 do
        local oA, oB = 5 + R(60), 5 + R(60)
        if k == 1 then oB = oA + 1200 end -- B reaches the Hall of Fame's end 1200 frames after A
        if k == 2 then oB = oA end
        clear_case(order, net, oA, oB, k)
        n = n + 1
      end
    end
  end
  assert(n == 40)
  clear_case("O1", "N0", 30, 0, 1, true)
  clear_case("O1", "N1", 30, 0, 2, true)
end)

T.pair_wild_battle_outside_a_scene_is_never_a_step = fast(function()
  for _, net in ipairs({ "N0", "N1" }) do
    for seed = 1, 2 do
      local w = world(seed, net)
      local name = case_name("pair wild outside a scene", net, "seed=" .. seed)
      for _, env in ipairs({ w.envA, w.envB }) do
        env.mem.write32(CTX + 8, 0x08F16004); env.mem.write8(STATUS, 0)
        env.mem.write32(A.gMain + 4, A.BattleMainCB2 | 1)
        env.mem.write32(A.gBattleTypeFlags, 0) -- a wild battle
      end
      w.a.pb_request = { role = 1 }
      w.run(30)
      w.a.pb_request = nil -- the partner dropped: the pair battle is cancelled, the game is still in its battle callback
      w.run(60)
      for _, g in ipairs(w.games) do
        check(not (g.c.scene and g.c.scene.step), name, "no step without a story scene")
        check(g.env.mem.read32(CTX + 8) == 0x08F16004, name, "the script is not parked on the stand-in")
      end
    end
  end
end)

-- (defensive): a dropped socket that still reports an event after the player is back in the room on a new socket
-- must not close the new connection; neither may a late "received" from it act on the new one (mGBA's close() drops the
-- callbacks; the fake relay's does not, like any host that would not)
T.stale_socket_events_never_close_the_rejoined_connection = fast(function()
  for _, net in ipairs({ "N0", "N1" }) do
    for seed = 1, 2 do
      local w = world(seed, net)
      local name = case_name("stale socket", net, "seed=" .. seed)
      local old = w.b.sock
      w.b:disconnect("Network error: reset") -- the drop: the client goes back to the same room by itself
      for _ = 1, 2000 do
        w.step()
        if w.b.sock and w.b.in_room and w.b.partner_present and w.a.partner_present then break end
      end
      check(w.b.sock and w.b.sock ~= old and w.b.in_room, name, "B is back in the room on a new socket")
      local new = w.b.sock
      old.inbox[#old.inbox + 1] = '{"t":"peer_left"}\n'
      old.callbacks.received(old) -- late events of the dropped socket
      old.callbacks.error(old, "late reset")
      w.run(60)
      check(w.b.sock == new and w.b.in_room, name, "the new connection survives the old socket's late error")
      check(w.b.partner_present, name, "the old socket's late lines are not read")
    end
  end
end)

T.join_whose_socket_fails_before_joined_tries_again = fast(function()
  for _, net in ipairs({ "N0", "N1" }) do
    for seed = 1, 2 do
      local w = world(seed, net)
      local name = case_name("join retried", net, "seed=" .. seed)
      local room = w.a.room
      w.b:leave() -- out of the room for good: no link, nothing brings it back by itself
      w.run(30)
      check(not w.b.in_room and not w.b.link, name, "B is out")
      assert(w.b:join(room, "127.0.0.1"))
      local s = w.b.sock
      s.callbacks.error(s, "unknown error") -- before the server's answer is read
      check(not w.b.sock, name, "the failed socket is closed")
      for _ = 1, 1200 do
        w.step()
        if w.b.in_room and w.b.partner_present and w.a.partner_present then break end
      end
      check(w.b.in_room and w.b.partner_present and w.a.partner_present, name, "B is back in the room by itself")
      check(not w.b.joining, name, "the join is over once the server answered")
    end
  end
end)

-- ---- the exclusive pick (Birch's bag) ------------------------------------------------------------------------------------
-- Both at the balls of their own bag. Each player wants a ball (the same one or not), presses A on it at a frame of their own,
-- then YES; a refused A (the ball shows taken) or a refused YES (SE_FAILURE) sends them back with B to another ball; a YES that
-- waits for the host's grant is pressed again. The two picks always differ and both pick.
local CHOOSE, CONFIRM = N("Task_HandleStarterChooseInput"), N("Task_HandleConfirmStarterInput")
local MENU = N("sMenu#3")
local function pick_case(order, net, wantA, wantB, tA, tB, seed, fickle)
  local w = lockstep_case(order, net, 0, seed)
  local name = case_name("pick", order, net, wantA, wantB, tA, tB, fickle and "fickle" or "", "seed=" .. seed)
  local task = A.gTasks + 2 * 0x28
  local st = {}
  for _, g in ipairs(w.games) do
    local m = g.env.mem
    m.write32(A.gMain + 4, N("CB2_StarterChoose"))
    m.write32(task, CHOOSE); m.write8(task + 4, 1); m.write16(task + 8, 0); m.write8(MENU + 2, 0)
    st[g.env] = { want = g.env == w.envA and wantA or wantB, next = g.env == w.envA and tA or tB, pick = nil, backs = 0 }
  end
  local function game(g, held) -- the starter screen, as the game and the stub run it
    local s, m, box = st[g.env], g.env.mem, g.c.box
    if s.pick or held == 0 then return end
    if m.read32(task) == CHOOSE and held & KEY_A ~= 0 then
      if box:u8("STARTER_TAKEN") == 1 << s.want then s.want = (s.want + 1) % 3; return end -- refused: shown taken
      m.write32(task, CONFIRM); m.write16(task + 8, s.want); m.write8(MENU + 2, 0)
    elseif m.read32(task) == CONFIRM and held & KEY_B ~= 0 then
      m.write32(task, CHOOSE)
    elseif m.read32(task) == CONFIRM and held & KEY_A ~= 0 then
      local refuse = box:u8("PICK_REFUSE")
      if refuse == 0 then -- the pick is made: the screen goes on (to the first battle)
        s.pick = m.read16(task + 8); m.write8(task + 4, 0); m.write32(A.gMain + 4, A.CB2_Overworld | 1)
      elseif refuse == 2 then s.refused = true end -- SE_FAILURE: the partner holds this ball
    end
  end
  for t = 0, 1500 do
    for _, g in ipairs(w.games) do -- the players: a press every few frames from their first one on
      local s, m = st[g.env], g.env.mem
      if not s.pick and t >= s.next then
        s.next = t + 3 + w.r(6)
        if m.read32(task) == CHOOSE then g.env.held = KEY_A
        elseif s.refused or (fickle and g.env == w.envA and s.backs < 2 and w.r(3) == 0) then
          s.refused = nil; s.backs = s.backs + 1; s.want = (m.read16(task + 8) + 1) % 3; g.env.held = KEY_B
        else g.env.held = KEY_A end
      end
    end
    w.step(game)
    -- never both holding the same ball, as the host sees it
    local c = w.a.claims
    check(not (c.h and c.g and c.h == c.g), name, "the host granted the same ball to both")
    if st[w.envA].pick and st[w.envB].pick then break end
  end
  check(st[w.envA].pick and st[w.envB].pick, name, string.format("both picked (A %s, B %s)", tostring(st[w.envA].pick), tostring(st[w.envB].pick)))
  check(st[w.envA].pick ~= st[w.envB].pick, name, "the two picks differ: both took " .. st[w.envA].pick)
end

T.exclusive_pick_in_every_order_and_network = fast(function()
  local n = 0
  local DT = { { 0, 0 }, { 0, 3 }, { 5, 0 }, { 0, 12 } }
  for _, order in ipairs(ORDERS) do
    for _, net in ipairs({ "N0", "N1" }) do
      for _, wants in ipairs({ { 0, 0 }, { 1, 1 }, { 0, 2 }, { 2, 1 } }) do
        for _, fickle in ipairs({ false, true }) do
          local dt = DT[n % #DT + 1]
          pick_case(order, net, wants[1], wants[2], dt[1], dt[2], n % 5 + 1, fickle)
          n = n + 1
        end
      end
    end
  end
  assert(n == 80)
end)

-- The adversarial pick: the guest holds a granted ball, backs out with B and at once presses A on it again and YES, while the
-- host presses A on that ball the first frame it shows free and YES. The guest's view of the host's table is then old (it still
-- says "granted"): the two picks must still differ.
local function steal_case(net, seed, gap)
  local w = lockstep_case("O1", net, 0, seed)
  local name = case_name("pick steal", net, "gap=" .. gap, "seed=" .. seed)
  local task = A.gTasks + 2 * 0x28
  for _, g in ipairs(w.games) do
    local m = g.env.mem
    m.write32(A.gMain + 4, N("CB2_StarterChoose"))
    m.write32(task, CHOOSE); m.write8(task + 4, 1); m.write16(task + 8, 1); m.write8(MENU + 2, 0)
  end
  local mA, mB = w.envA.mem, w.envB.mem
  local pick, phase, at, hostAt = {}, "claim", 0, 0
  local function yes(env, m, who)
    if m.read32(task) == CONFIRM and env == w.envA and w.a.box:u8("PICK_REFUSE") == 0
        or m.read32(task) == CONFIRM and env == w.envB and w.b.box:u8("PICK_REFUSE") == 0 then
      pick[who] = m.read16(task + 8); m.write8(task + 4, 0); m.write32(A.gMain + 4, A.CB2_Overworld | 1)
    end
  end
  for t = 0, 900 do
    if phase == "claim" and t >= 2 then -- the guest (once the screen saw the balls: the task is found by its choose state): A on Torchic
      mB.write32(task, CONFIRM); mB.write16(task + 8, 1); phase, at = "granted?", t
    elseif phase == "granted?" and w.b.claims.g == 1 then
      phase, at = "back", t + gap
    elseif phase == "back" and t >= at then -- B back to the balls, then A on Torchic again `gap` frames later
      mB.write32(task, CHOOSE); phase, at = "again", t + gap
    elseif phase == "again" and t >= at then
      mB.write32(task, CONFIRM); mB.write16(task + 8, 1); phase, at = "yes", t + 1
    end
    -- YES reads PICK_REFUSE, which our frame sets once it saw the confirm open: never the frame the confirm opens
    if phase == "yes" and t >= at and not pick.B then yes(w.envB, mB, "B") end
    -- the host: A on Torchic the first frame it is not shown taken, then YES
    local hostWant = t > 300 and 0 or 1 -- refused for good: another ball
    if not pick.A and mA.read32(task) == CHOOSE and phase ~= "claim" and phase ~= "granted?" and w.a.box:u8("STARTER_TAKEN") ~= 1 << hostWant then
      mA.write32(task, CONFIRM); mA.write16(task + 8, hostWant); hostAt = t + 1
    elseif not pick.A and mA.read32(task) == CONFIRM and t >= hostAt then
      yes(w.envA, mA, "A")
    end
    w.step()
    if pick.A and pick.B then break end
    -- a player who is refused for good moves on to another ball (so that both finish)
    if t > 300 and not pick.A and mA.read32(task) == CONFIRM and mA.read16(task + 8) ~= 0 then mA.write32(task, CHOOSE) end
    if t > 300 and not pick.B and mB.read32(task) == CONFIRM and mB.read16(task + 8) ~= 2 then mB.write32(task, CHOOSE); phase, at = "again2", t + 1 end
    if phase == "again2" and t >= at then mB.write32(task, CONFIRM); mB.write16(task + 8, 2); phase, at = "yes", t + 1 end
  end
  check(pick.A and pick.B, name, string.format("both picked (A %s, B %s) phase %s cl %s/%s %s/%s taken %d %d ref %d %d", tostring(pick.A), tostring(pick.B), phase, tostring(w.a.claims.h), tostring(w.a.claims.g), tostring(w.b.claims.h), tostring(w.b.claims.g), w.a.box:u8("STARTER_TAKEN"), w.b.box:u8("STARTER_TAKEN"), w.a.box:u8("PICK_REFUSE"), w.b.box:u8("PICK_REFUSE")))
  check(pick.A ~= pick.B, name, "the two picks differ: both took " .. tostring(pick.A))
end

T.exclusive_pick_survives_an_old_grant = fast(function()
  for _, net in ipairs({ "N0", "N1" }) do
    for gap = 0, 3 do
      for seed = 1, 3 do steal_case(net, seed, gap) end
    end
  end
end)

-- ---- the menus of a shared scene ---------------------------------------------------------------------------------------
-- A story menu (a yes/no whose answers take the story different ways) waits for both answers and applies one answer in both
-- games: the same one ("agree", asked again while they differ) or the host's ("host"). An own menu (screen.OWN) is each
-- player's alone; the ways after it are private until the join's wait, which both pass together.
local MENU_PTR, NEXT = 0x08300200, 0x08300210
local function menu_world(order, net, seed, rules)
  local w = lockstep_case(order, net, 0, seed)
  for _, c in ipairs({ w.a, w.b }) do
    for k, v in pairs(rules) do c.pair.rules[k] = v end
  end
  w.run(30)
  return w
end
local function open_menu(m, ptr, kind)
  m.write32(SA.ctx + 8, ptr); m.write8(SA.ctx_status, 1); m.write8(SA.ctx, 0)
  local t = SA.gTasks + 3 * 0x28
  m.write32(t, kind == "multi" and SA.Task_HandleMultichoiceInput or SA.Task_HandleYesNoInput); m.write8(t + 4, 1)
  for i = 0, 4 do m.write16(t + 8 + i * 2, 5) end
  m.write8(SA.sMenu + 2, 0)
end
local function menu_open(m) return m.read8(SA.gTasks + 3 * 0x28 + 4) == 1 end
local function close(m, ptr, r) m.write8(SA.gTasks + 3 * 0x28 + 4, 0); m.write8(SA.ctx_status, 0); m.write16(SA.gSpecialVar_Result, r); m.write32(SA.ctx + 8, ptr) end

-- one story yes/no: A answers a (1 YES, 0 NO) from frame tA, B answers b from tB (after a mismatch both answer again: B takes
-- A's answer); dialogue mode, answer_conflict
local function story_menu_case(order, net, mode, conflict, a, b, tA, tB, seed)
  local w = menu_world(order, net, seed, { dialogue = mode, answer_conflict = conflict })
  local name = case_name("story menu", order, net, mode, conflict, "A=" .. a, "B=" .. b, tA, tB, "seed=" .. seed)
  local st = { [w.envA] = { ans = a, at = tA }, [w.envB] = { ans = b, at = tB } }
  for _, g in ipairs(w.games) do open_menu(g.env.mem, MENU_PTR, "yesno") end
  local function game(g, held)
    local m, s = g.env.mem, st[g.env]
    if menu_open(m) and held & KEY_A ~= 0 then
      local r = m.read8(SA.sMenu + 2) == 0 and 1 or 0
      s.result, s.closed = r, w.frame
      close(m, NEXT, r)
    end
  end
  for t = 0, 1600 do
    for _, g in ipairs(w.games) do
      local s, m = st[g.env], g.env.mem
      if not s.closed and t >= s.at and menu_open(m) then
        if not s.pressed or (t - s.pressed) % 40 == 0 then -- presses again a while later (a mismatch: answer again)
          if s.pressed and g.env == w.envB then s.ans = a end -- after being told they differ, B takes A's answer
          m.write8(SA.sMenu + 2, s.ans == 1 and 0 or 1)
          g.env.held = KEY_A
          s.pressed = s.pressed or t
        end
      end
    end
    w.step(game)
    if st[w.envA].closed and st[w.envB].closed then break end
  end
  local sa, sb = st[w.envA], st[w.envB]
  check(sa.closed and sb.closed, name, "the menu closed in both")
  check(sa.result == sb.result, name, "the same answer in both games: " .. tostring(sa.result) .. " / " .. tostring(sb.result))
  if conflict == "host" then check(sa.result == a, name, "the host's answer counts") end
  if conflict == "agree" then check(sa.result == a, name, "the answer both gave") end
  local lateB = tB + 0
  check(sa.closed >= lateB, name, "A's menu waited for B's answer (A closed at " .. sa.closed .. ", B answered from " .. lateB .. ")")
  local told = 0
  for _, env in ipairs({ w.envA, w.envB }) do
    for _, n in ipairs(env.notices) do if type(n) == "table" and n.t == require("lib.strings").get("note.answer_differ") then told = told + 1 end end
  end
  if conflict == "agree" and a ~= b then check(told >= 1, name, "told they must answer the same") end
  if a == b then check(told == 0, name, "no mismatch notice for equal answers") end
end

T.story_menus_in_every_order_and_network = fast(function()
  local n = 0
  local DT = { { 0, 0 }, { 0, 7 }, { 9, 0 } }
  for _, order in ipairs(ORDERS) do
    for _, net in ipairs({ "N0", "N1" }) do
      for _, mode in ipairs({ "either", "both" }) do
        for _, conflict in ipairs({ "agree", "host" }) do
          for _, ab in ipairs({ { 1, 1 }, { 1, 0 }, { 0, 1 } }) do
            local dt = DT[n % #DT + 1]
            story_menu_case(order, net, mode, conflict, ab[1], ab[2], dt[1], dt[2], n % 4 + 1)
            n = n + 1
          end
        end
      end
    end
  end
  -- one answers, the other idles 600 frames at the menu
  for _, net in ipairs({ "N0", "N1" }) do
    for _, conflict in ipairs({ "agree", "host" }) do story_menu_case("O1", net, "either", conflict, 1, 0, 0, 600, 1); n = n + 1 end
  end
  assert(n == 124)
end)

-- One pressed and the other does not: after ten seconds each side is told once, the slow one that the partner waits, the quick
-- one whom the game waits for. An answer that comes sooner is never commented on.
T.a_long_wait_at_a_shared_menu_is_told_on_both_sides = function()
  local S = require("lib.strings")
  local late, quick = S.get("note.waits_for_you"):gsub("%%s", ""), S.get("story.wait_partner"):gsub("%%s.*", "")
  local function told(env, text)
    local n = 0
    for _, x in ipairs(env.notices) do if type(x) == "table" and x.t and x.t:find(text, 1, true) then n = n + 1 end end
    return n
  end
  for _, net in ipairs({ "N0", "N1" }) do
    for _, idle in ipairs({ 300, 1500 }) do
      local w = menu_world("O1", net, 1, { dialogue = "either", answer_conflict = "agree" })
      for _, g in ipairs(w.games) do open_menu(g.env.mem, MENU_PTR, "yesno") end
      local base = { [w.envA] = told(w.envA, quick), [w.envB] = told(w.envB, quick) }
      local closed = 0
      local function game(g, held)
        local m = g.env.mem
        if menu_open(m) and held & KEY_A ~= 0 then closed = closed + 1; close(m, NEXT, m.read8(SA.sMenu + 2) == 0 and 1 or 0) end
      end
      for t = 0, idle + 200 do
        if t == 5 then w.envA.held = KEY_A elseif t == idle then w.envB.held = KEY_A end
        w.step(game)
        if closed == 2 then break end
      end
      local want, name = idle > screen.HELD and 1 or 0, net .. " idle " .. idle
      assert(closed == 2, name .. ": both menus closed")
      assert(told(w.envB, late) == want, name .. ": the slow player told " .. told(w.envB, late))
      assert(told(w.envA, late) == 0, name .. ": the quick player is not told to press")
      assert(told(w.envA, quick) - base[w.envA] == want, name .. ": the quick player told " .. told(w.envA, quick) - base[w.envA])
      assert(told(w.envB, quick) == base[w.envB], name .. ": the slow player waits for nobody")
    end
  end
end

-- an own multiple choice: each player picks an item (a way of 1-3 private boxes), then the join's wait (a box) both pass together
local OWN_JOIN, OWN_WAIT = 0x08300300, 0x08300308
local function own_menu_case(order, net, mode, a, b, tA, tB, seed)
  local w = menu_world(order, net, seed, { dialogue = mode, answer_conflict = "agree" })
  local name = case_name("own menu", order, net, mode, "A=" .. a, "B=" .. b, tA, tB, "seed=" .. seed)
  screen.OWN[MENU_PTR] = { join = OWN_JOIN, wait = OWN_WAIT }
  local st = { [w.envA] = { ans = a, at = tA }, [w.envB] = { ans = b, at = tB } }
  local function printer(m, state) m.write8(SA.printer0 + 0x1B, state and 1 or 0); m.write8(SA.printer0 + 0x1C, state or 0) end
  for _, g in ipairs(w.games) do open_menu(g.env.mem, MENU_PTR, "multi") end
  local function game(g, held)
    local m, s = g.env.mem, st[g.env]
    if held & KEY_A == 0 then return end
    if menu_open(m) then
      s.result, s.closed, s.way = m.read8(SA.sMenu + 2), w.frame, 0
      close(m, 0x08300400 + s.result * 0x40, s.result)
      m.write8(SA.ctx_status, 1); printer(m, 2) -- the way's first box
    elseif s.closed and not s.joined and m.read8(SA.ctx_status) == 1 then
      local ptr = m.read32(SA.ctx + 8)
      printer(m, 0)
      if ptr == OWN_WAIT then s.joined = w.frame; m.write32(SA.ctx + 8, OWN_WAIT + 0x20); m.write8(SA.ctx_status, 0); return end
      s.way = s.way + 1
      if s.way > s.result then m.write32(SA.ctx + 8, OWN_WAIT); s.at_wait = s.at_wait or w.frame -- this way's boxes are over
      else m.write32(SA.ctx + 8, ptr + 4) end
      w.pending = w.pending or {}
      w.pending[g.env] = true
    end
  end
  for t = 0, 1600 do
    for _, g in ipairs(w.games) do
      local s, m = st[g.env], g.env.mem
      if w.pending and w.pending[g.env] then w.pending[g.env] = nil; m.write8(SA.ctx_status, 1); printer(m, 2) end -- the next box
      if t >= s.at and not s.joined and (t - s.at) % 5 == 0 then
        if menu_open(m) then m.write8(SA.sMenu + 2, s.ans) end
        g.env.held = KEY_A
      end
    end
    w.step(game)
    if st[w.envA].joined and st[w.envB].joined then break end
  end
  screen.OWN[MENU_PTR] = nil
  local sa, sb = st[w.envA], st[w.envB]
  check(sa.closed and sb.closed, name, "each closed its own menu")
  check(sa.result == a and sb.result == b, name, "each game took its own answer: " .. tostring(sa.result) .. " / " .. tostring(sb.result))
  check(sa.joined and sb.joined, name, "both passed the join")
  local both = math.max(sa.at_wait, sb.at_wait)
  check(sa.joined >= both and sb.joined >= both, name, string.format("nobody passed the join before both were there (A %d, B %d, both at %d)", sa.joined, sb.joined, both))
  for _, env in ipairs({ w.envA, w.envB }) do
    local n = 0
    for _, x in ipairs(env.notices) do if type(x) == "table" and (x.t == string.format(require("lib.strings").get("note.wait_partner"), "Player 1") or x.t == string.format(require("lib.strings").get("note.wait_partner"), "Player 2")) and x.at >= math.min(sa.at_wait, sb.at_wait) then n = n + 1 end end
    check(n <= 1, name, "the join's wait text is shown at most once")
  end
end

T.own_menus_in_every_order_and_network = fast(function()
  local n = 0
  local DT = { { 0, 0 }, { 0, 9 }, { 13, 0 } }
  for _, order in ipairs(ORDERS) do
    for _, net in ipairs({ "N0", "N1" }) do
      for _, mode in ipairs({ "either", "both" }) do
        for _, ab in ipairs({ { 0, 0 }, { 0, 2 }, { 2, 0 }, { 1, 2 } }) do
          local dt = DT[n % #DT + 1]
          own_menu_case(order, net, mode, ab[1], ab[2], dt[1], dt[2], n % 4 + 1)
          n = n + 1
        end
      end
    end
  end
  -- one answers, the other idles 600 frames at the menu: the first goes its own way and waits at the join
  for _, net in ipairs({ "N0", "N1" }) do
    for _, mode in ipairs({ "either", "both" }) do own_menu_case("O1", net, mode, 2, 0, 0, 600, 1); n = n + 1 end
  end
  assert(n == 84)
end)

-- ---- per-player services (kind 0: the nurses) ----------------------------------------------------------------------------
-- A service runs in the game that asked for it, at once, in every order and network: no lock-step request is sent, the
-- partner's game never starts the scene (the partner is not pulled to the counter), and the service's script is never in the
-- stub's story list (so the stub never holds it as a lock-step scene or gates it).
local SERVICE
for _, e in ipairs(require("data.onetime")) do if e[3] == 0 then SERVICE = e[1]; break end end

local function service_case(order, net, d, seed)
  local w = world(seed, net)
  local name = case_name("service", order, net, "d=" .. d, "seed=" .. seed)
  local eA, eB = w.envA, w.envB
  if order == "O4" then F.place_player(eB, 0, 16, 5, 5, 1); w.run(5) end
  if order == "O5" then eB.mem.write8(LOCK, 1) end
  local asks = { A = true, B = order == "O3" or order == "O2" }
  if order == "O2" then asks.A = false end
  local started = {}
  for t = 0, 200 do
    if t == d + 6 or t == 0 then
      for _, g in ipairs({ { "A", eA }, { "B", eB } }) do
        local m = g[2].mem
        if asks[g[1]] and not started[g[1]] and m.read8(LOCK) == 0 and m.read8(STATUS) == 2 then
          check(F.field_start(g[2], SERVICE), name, g[1] .. ": the service starts at once, never held")
          started[g[1]] = true
        end
      end
    end
    w.step()
    for _, g in ipairs({ { "A", w.a }, { "B", w.b } }) do
      check(not g[2].scene, name, g[1] .. ": no lock-step scene around a service")
    end
  end
  -- the scene Lua starts in the other game (a CMD_SCENE, what pulls a partner to the counter) never happens; each game's own
  -- start is the field's (SCENE_SEQ), once for whoever asked
  check((eA.scenes or 0) == 0 and (eB.scenes or 0) == 0, name, "no shared scene: " .. tostring(eA.scenes) .. "/" .. tostring(eB.scenes))
  for _, g in ipairs({ { "A", eA }, { "B", eB } }) do
    local seq = g[2].mem.read32(mailbox.ADDR + mailbox.OFF.SCENE_SEQ)
    check(seq == (asks[g[1]] and 1 or 0), name, g[1] .. ": its own start only, SCENE_SEQ " .. seq)
  end
  for _, e in ipairs({ eA, eB }) do
    local m, B, O = e.mem, mailbox.ADDR, mailbox.OFF
    check(m.read8(B + O.BLOCKED_KIND) == 0, name, "the stub never blocked the service")
    for i = 0, m.read8(B + O.STORY_N) - 1 do
      check(m.read32(B + O.STORY_LIST + i * 4) ~= SERVICE, name, "the service is not in the stub's story list")
    end
  end
end

T.service_never_locksteps_in_every_order_and_network = fast(function()
  assert(SERVICE, "the one-time table has a kind 0 row")
  local n = 0
  for _, order in ipairs(ORDERS) do
    for _, net in ipairs({ "N0", "N1" }) do
      for _, d in ipairs({ -3, 0, 5 }) do service_case(order, net, d, 100 + n); n = n + 1 end
    end
  end
  assert(n == 30)
end)

-- ---- NPC sync (lib/npcs.lua) ---------------------------------------------------------------
-- Both games on the same map with a walker (local id 1) and a look-around NPC in front of both players (7). Positions: the
-- host's walker wanders, the guest's copy ends on the same tile soon after it stops, whatever the network and the order the two
-- games run in. Talks: a talk in one game holds the NPC in the other (facing the talker's ghost); the other's A on it is refused
-- with the notice while held, or both talks go on when the two A presses cross; nothing stays held after both end.
local WANDER, LOOK = 0x02, 0x01
local function npc_setup(env)
  F.npc_map(env, { { 1, WANDER }, { 7, LOOK } })
  F.npc_add(env, 4, 1, 0, 9, 5, 5, 1, WANDER)
  F.npc_add(env, 5, 7, 0, 9, 10, 11, 2, LOOK)
end

local function npc_walk_case(net, seed)
  local w = world(seed, net, npc_setup)
  local name = case_name("npc walk", net, "seed=" .. seed)
  check(w.a.is_host, name, "A hosts")
  local h, g, r = w.envA, w.envB, w.r
  local DIRS = { { 0, 1 }, { 0, -1 }, { -1, 0 }, { 1, 0 } }
  local steps, last_step = 0, 0
  for t = 1, 420 do
    if t <= 300 and r(5) == 0 then
      local o, d = F.npc_obj(h, 1), r(4) + 1
      local x, y = o.x + DIRS[d][1], o.y + DIRS[d][2]
      if x >= 3 and x <= 8 and y >= 3 and y <= 8 and F.npc_self_step(h, 1, d) then steps, last_step = steps + 1, t end
    end
    w.step()
  end
  check(steps > 10, name, "the walker walked: " .. steps)
  local a, b = F.npc_obj(h, 1), F.npc_obj(g, 1)
  check(a.x == b.x and a.y == b.y and a.d == b.d, name, string.format("the same tile and facing: host (%d,%d,%d) guest (%d,%d,%d)",
    a.x, a.y, a.d, b.x, b.y, b.d))
  -- and soon after the last step: the guest is at most a network delay and a few steps behind
  local w2 = world(seed, net, npc_setup)
  local h2, g2 = w2.envA, w2.envB
  for _ = 1, 3 do F.npc_self_step(h2, 1, 4); for _ = 1, 9 do w2.step() end end
  local settled
  for t = 1, 200 do
    w2.step()
    local p, q = F.npc_obj(h2, 1), F.npc_obj(g2, 1)
    if p.x == q.x and p.y == q.y and p.d == q.d then settled = t; break end
  end
  check(settled and settled <= MAX_DELAY + 40, name, "equal within " .. (MAX_DELAY + 40) .. " frames: " .. tostring(settled))
  for _, env in ipairs({ h, g }) do
    check(env.mem.read16(mailbox.ADDR + mailbox.OFF.NPC_DROPPED) == 0, name, "no ring entry dropped")
  end
end

T.npc_positions_in_every_network = fast(function()
  for _, net in ipairs({ "N0", "N1" }) do
    for seed = 1, 3 do npc_walk_case(net, seed) end
  end
end)

-- tA, tB: the frames A and B first press A on NPC 7 (nil: never); each presses again every 30 frames while not talking and not
-- done; a talk lasts lenA / lenB frames.
local function npc_talk_case(net, seed, tA, tB, lenA, lenB)
  local w = world(seed, net, npc_setup)
  local name = case_name("npc talk", net, "tA=" .. tostring(tA), "tB=" .. tostring(tB), "seed=" .. seed)
  w.run(60) -- the partner's position known in both (the sync runs only with the partner on the same map)
  local G = { { env = w.envA, c = w.a, at = tA, len = lenA, who = "A" }, { env = w.envB, c = w.b, at = tB, len = lenB, who = "B" } }
  local OBJ7 = function(env) return F.npc_obj(env, 7) end
  for t = 0, 480 do
    for i, x in ipairs(G) do
      local other = G[3 - i]
      if x.at and not x.done and not x.talk_at and t >= x.at and (t - x.at) % 30 == 0 then
        if F.npc_talk(x.env, 7) then
          x.talk_at = t
          if other.talk_at and not other.end_at then x.crossed = true end
        else
          x.refused = (x.refused or 0) + 1
          check(other.talk_at, name, x.who .. " refused while nobody talked")
          check(not other.end_at or t <= other.end_at + MAX_DELAY + 4, name, x.who .. " refused long after the other's talk ended")
        end
      end
      if x.talk_at and not x.end_at and t == x.talk_at + x.len then
        F.npc_talk_end(x.env)
        x.end_at, x.done = t, true
      end
      -- held in the other game while this one talks (once the "nt" had time to arrive): facing up, at the talker's ghost
      if x.talk_at and not x.end_at and not other.talk_at and t > x.talk_at + MAX_DELAY + 4 then
        local o = OBJ7(other.env)
        check(o.d == 2 and o.type == syms.const.MT_FACE_UP, name, other.who .. " holds the NPC facing " .. x.who .. "'s ghost: d=" .. o.d
          .. " type=" .. o.type)
      end
    end
    w.step()
  end
  for i, x in ipairs(G) do
    local other = G[3 - i]
    if x.at then check(x.talk_at, name, x.who .. " talked at last") end
    -- pressed while the other's hold was surely there: refused, and told so
    if x.at and other.talk_at and x.at >= other.talk_at + MAX_DELAY + 4 and x.at < other.talk_at + other.len then
      check((x.refused or 0) >= 1, name, x.who .. " was refused")
    end
    local told = 0
    for _, n in ipairs(x.env.notices) do if type(n) == "table" and n.t:find("is talking to this person", 1, true) then told = told + 1 end end
    check((x.refused or 0) == 0 or told >= 1, name, x.who .. " is told why")
    check(told == 0 or (x.refused or 0) >= 1, name, x.who .. " told without a refusal")
    local B, O = mailbox.ADDR, mailbox.OFF
    for k = 0, mailbox.NPC_BUSY_MAX - 1 do
      check(x.env.mem.read8(B + O.NPC_BUSY + k * mailbox.NPC_BUSY_BYTES) == 0, name, x.who .. ": nothing held after both talks")
    end
  end
  check(OBJ7(w.envA).type == LOOK, name, "the host's NPC has its own movement back: " .. OBJ7(w.envA).type)
end

T.npc_talks_in_every_order_and_network = fast(function()
  local n = 0
  for _, net in ipairs({ "N0", "N1" }) do
    for seed = 1, 1 do
      local r = rng(seed * 31)
      for _, c in ipairs({ { 0, 60 }, { 0, MAX_DELAY + 8 }, { 0, 0 }, { 0, 1 }, { 2, 0 }, { 60, 0 }, { 0, nil }, { nil, 40 } }) do
        npc_talk_case(net, seed, c[1], c[2], 90 + r(60), 90 + r(60))
        n = n + 1
      end
    end
  end
  assert(n == 16)
end)

-- the speed-up above is sound: a replayed install leaves the fake memory exactly as the real one does
function T.install_replay_is_the_install()
  local function boot() local e = F.rom_env(); F.game_boot(e, 0, 9, 10, 10, 1, 0); return e end
  local e1, e2, e3 = boot(), boot(), boot()
  recorded = nil
  assert(fast_install(e1) and recorded, "the first install is real and recorded")
  assert(fast_install(e2), "the second is replayed")
  assert(real_install(e3), "a real one to compare with")
  local n = 0
  for a, v in pairs(e3.mem.bytes) do n = n + 1; assert(e2.mem.bytes[a] == v, string.format("byte 0x%08X", a)) end
  for a, v in pairs(e2.mem.bytes) do assert(e3.mem.bytes[a] == v, string.format("byte 0x%08X", a)) end
  assert(n > 10000 and loader.installed(e2))
end

return T
