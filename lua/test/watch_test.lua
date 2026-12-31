-- SPDX-License-Identifier: GPL-3.0-or-later

-- Watching the partner's battle: the feed's rules (lib/watch.lua) and the viewer's view of it.
local watch = require("lib.watch")
local trade = require("lib.trade")
local peers = require("lib.peers")
local strings = require("lib.strings")
local rules = require("lib.rules")

local T = {}

-- a fake memory with one 88-byte BattlePokemon per battler at 0x1000 and a text buffer at 0x2000
local function fake(mons, text)
  local bytes = {}
  local function put(at, s) for i = 1, #s do bytes[at + i - 1] = s:byte(i) end end
  for b, m in pairs(mons) do
    local base = 0x1000 + b * 0x58
    put(base, string.pack("<I2", m.sp))
    put(base + 0x28, string.pack("<I2", m.h))
    put(base + 0x2A, string.char(m.l))
    put(base + 0x2C, string.pack("<I2", m.x))
    put(base + 0x30, trade.text(m.n) .. "\255")
    put(base + 0x4C, string.pack("<I4", m.st or 0))
  end
  put(0x2000, text or "\255")
  local mem = {}
  local function rd(at, n) local v = 0; for i = n - 1, 0, -1 do v = v << 8 | (bytes[at + i] or 0) end return v end
  function mem.read8(a) return rd(a, 1) end
  function mem.read16(a) return rd(a, 2) end
  function mem.read32(a) return rd(a, 4) end
  function mem.readRange(a, n) local t = {}; for i = 0, n - 1 do t[#t + 1] = string.char(bytes[a + i] or 0) end return table.concat(t) end
  return mem
end
local SYMS = { gBattleMons = 0x1000, gDisplayedStringBattle = 0x2000 }

function T.leads_read_only_the_field()
  local mem = fake({ [0] = { sp = 277, h = 12, l = 5, x = 20, n = "Mudkip" }, [1] = { sp = 263, h = 7, l = 3, x = 15, n = "Zigzagoon", st = 0x40 } })
  local l = watch.leads(mem, SYMS, {})
  assert(l[1].n == "Mudkip" and l[1].l == 5 and l[1].h == 12 and l[1].x == 20 and l[1].st == nil, "ours")
  assert(l[2].n == "Zigzagoon" and l[2].st == "par", "the foe's, paralysed")
  assert(watch.leads(fake({}), SYMS, {})[1] == nil, "an empty slot is nothing")
  -- the second and third battlers (a double's) are never read: only 0 and 1
  assert(#watch.message(l, {}).m == 2)
end

-- The game that joined the battle: gBattleMons holds an old battle's, the parties hold this one's (its own battler is 2, or 1 in a duel)
function T.the_joined_game_reads_the_field_from_the_parties()
  local F, A, K, mon = require("test.fake"), require("data.symbols").addr, require("data.symbols").const, require("lib.mon")
  local mem = F.mem()
  local function put(at, s) for i = 1, #s do mem.write8(at + i - 1, s:byte(i)) end end
  local function one(name, species, level, hp, max, status) -- pid 0, otid 0: no encryption, the growth words come first
    return string.rep("\0", 8) .. (trade.text(name) .. string.rep("\255", 10)):sub(1, 10) .. "\2\2" .. string.rep("\0", 12)
      .. string.pack("<I2", species) .. string.rep("\0", 46) .. string.pack("<I4BBI2I2", status or 0, level, 255, hp, max) .. string.rep("\0", 10)
  end
  mem.write16(A.gBattleMons, 25); mem.write16(A.gBattleMons + 0x28, 9); mem.write16(A.gBattleMons + 0x2C, 99) -- an earlier battle's
  put(A.gPlayerParty, one("Torchic", 280, 6, 21, 21))
  put(A.gPlayerParty + 3 * mon.BYTES, one("Mudkip", 283, 5, 12, 20, 0x40))
  put(A.gEnemyParty + mon.BYTES, one("Zigzagoon", 288, 3, 7, 15))
  for b, p in pairs({ [0] = { 0, 0 }, [1] = { 1, 1 }, [2] = { 2, 3 }, [3] = { 3, 4 } }) do
    mem.write8(A.gBattlerPositions + b, p[1]); mem.write16(A.gBattlerPartyIndexes + 2 * b, p[2])
  end
  local l = watch.leads(mem, A, K, { 2, 1 })
  assert(l[1].n == "Mudkip" and l[1].sp == 283 and l[1].l == 5 and l[1].h == 12 and l[1].x == 20 and l[1].st == "par", "ours")
  assert(l[2].n == "Zigzagoon" and l[2].h == 7 and l[2].x == 15 and l[2].st == nil, "the foe's")
  mem.write16(A.gBattlerPartyIndexes + 2, 5)
  assert(watch.leads(mem, A, K, { 2, 1 })[2] == nil, "nothing in that slot")
end

function T.text_lines()
  local mem = fake({}, trade.text("Wild ZIGZAGOON appeared!") .. "\254" .. trade.text("Go!") .. "\255")
  assert(watch.shown(mem, SYMS) == "Wild ZIGZAGOON appeared! Go!", watch.shown(mem, SYMS))
  local log = {}
  assert(watch.push(log, "a") and not watch.push(log, "a") and not watch.push(log, ""), "a repeat and an empty line are not news")
  for _, s in ipairs({ "b", "c", "d", "e", "f" }) do watch.push(log, s) end
  assert(#log == watch.LINES and log[1] == "c" and log[#log] == "f", "the last four")
end

-- A pause or a tune inside a battle line (0xFC, the code, its arguments) is not text: a pause of 32 frames read as a character
-- was "î" in the watching player's panel.
function T.control_codes_and_their_arguments_are_not_text()
  local function code(...) return string.char(0xFC, ...) end
  local line = code(0x08, 32) .. trade.text("1, ") .. code(0x08, 15) .. trade.text("2, and") .. "\254"
    .. code(0x0A) .. code(0x0B, 0xB8, 0x01) .. trade.text("Poof!") .. code(0x10, 0x1B, 0x00) .. code(0x04, 0x1B, 0x1B, 0x1B) .. "\255"
  assert(watch.text(line) == "1, 2, and Poof!", watch.text(line))
end

function T.message_and_same()
  local a = watch.message({ { n = "A", sp = 1, l = 2, h = 3, x = 4 } }, { "x" }, nil)
  local b = watch.message({ { n = "A", sp = 1, l = 2, h = 3, x = 4 } }, { "x" }, nil)
  assert(watch.same(a, b) and not watch.same(a, nil))
  b.m[1].h = 2
  assert(not watch.same(a, b), "HP changed")
  assert(watch.message({}, {}, 1).o == "won" and watch.message({}, {}, 7).o == "caught" and watch.message({}, {}, 99).o == nil)
end

function T.sanitize_bounds_a_hostile_message()
  assert(watch.sanitize(nil) == nil and watch.sanitize({ k = "x" }) == nil and watch.sanitize("bs") == nil)
  assert(watch.sanitize({ k = "no" }).k == "no" and watch.sanitize({ k = "off" }).k == "off")
  local huge = {}
  for i = 1, 40 do huge[i] = { b = i % 2, n = ("N"):rep(300), s = 99999, l = 1e9, h = 5000, x = 10, t = "zzz" } end
  local s = watch.sanitize({ k = "on", m = huge, tx = { ("t"):rep(900), "", 5, "b", "c", "d", "e", "f" }, o = "bogus" })
  assert(#s.m == 2 and #s.m[1].n <= watch.MAX_NAME and s.m[1].s <= 2047 and s.m[1].l == 100 and s.m[1].h == 10 and s.m[1].t == nil, "values are bounded")
  assert(#s.tx <= watch.LINES and #s.tx[1] <= watch.MAX_LINE and s.o == nil, "lines and outcome are bounded")
  assert(#watch.sanitize({ k = "on", m = { { b = 7, x = 5 }, { b = 1 } } }).m == 0, "a row with no battler or no max HP is dropped")
end

function T.a_long_text_with_accents_is_not_cut_inside_a_letter()
  local row = { sp = 25, l = 9, h = 9, x = 9, n = "ÑÑÑÑÑÑÑÑÑa" }
  local mem = fake({ [0] = row, [1] = row }, trade.text(("a"):rep(79) .. "ñoño") .. "\255")
  local line = watch.shown(mem, SYMS)
  assert(utf8.len(line) and #line == 79, line)
  local name = watch.leads(mem, SYMS, {})[1].n
  assert(utf8.len(name) == 8, name)
  local kept = watch.sanitize({ k = "on", m = {}, tx = { ("a"):rep(79) .. "ñoño" } })
  assert(utf8.len(kept.tx[1]) == 79)
end

function T.the_panel_view()
  local snap = watch.sanitize({ k = "on", m = { { b = 0, n = "A", s = 1, l = 5, h = 3, x = 9 } }, tx = { "hi" } })
  assert(watch.view("Bea", snap, true).state == "on" and watch.view("Bea", snap, true).m[1].n == "A")
  local ended = watch.view("Bea", snap, false)
  assert(ended.state == "ended" and ended.tx[1] == "hi", "the battle over: the last picture stays")
  snap.o = "won"
  assert(watch.view("Bea", snap, true).state == "ended" and watch.view("Bea", snap, true).o == "won", "the outcome ends it")
  assert(watch.view("Bea", watch.sanitize({ k = "no" }), true).state == "refused")
  assert(watch.view("Bea", nil, true).state == "waiting" and watch.view("Bea", nil, false).state == "ended", "nothing arrived (a lost message)")
end

-- a trio: the panel names the seat it shows, also after another seat became the exchange's ally
function T.the_view_names_the_watched_seat()
  local Coop = {}
  require("lib.coop_watch")(Coop, {})
  local ally = 2
  local c = setmetatable({ trio = true, peers = {}, seat = 0, in_room = true, partner_present = true,
    _partner_name = function() return "Player " .. ally + 1 end, _trio_counterpart = function() return ally end }, { __index = Coop })
  c:_watch_open()
  ally = 1
  assert(c:watch_view().who == string.format(strings.get("note.player"), 3), c:watch_view().who)
end

-- The partner's screen (`wv`, `wo`): two games wired to each other. `mine` fights (seat 0, the host), `theirs` watches it.
local function pair_of(opts)
  local F, A, tune = require("test.fake"), require("data.symbols").addr, require("lib.tune")
  local Coop = {}
  require("lib.coop_watch")(Coop, {})
  local w = { t = 1000, sent = {}, wire = {} }
  local function game(is_host, rule)
    return setmetatable({ is_host = is_host, in_room = true, partner_present = true, frame = 0, view_key = is_host and "k0" or "k1",
      bz_peer = {}, env = { time = function() return w.t end, mem = F.mem() }, _rules = function() return rule end,
      _partner_name = function() return is_host and "Player 2" or "Player 1" end }, { __index = Coop })
  end
  w.rules = { own_watchable = true, own_screen = opts == nil or opts.screen ~= false }
  w.mine, w.theirs = game(true, w.rules), game(false, { own_watchable = true, own_screen = false })
  local function wire(from, to)
    from.send = function(_, m)
      local what = m.on
      if what == nil then what = m.k end
      w.sent[#w.sent + 1] = m.t .. " " .. tostring(what)
      local function arrive() if m.t == "wv" then to:_on_wv(m) elseif m.t == "wo" then to:_on_wo(m) end end
      if w.lag then w.wire[#w.wire + 1] = arrive else arrive() end
    end
  end
  wire(w.mine, w.theirs); wire(w.theirs, w.mine)
  function w.battle(on)
    w.mine.env.mem.write8(A.gMain + tune.GMAIN_INBATTLE, on and tune.INBATTLE_BIT or 0)
    w.mine.bz_sent = on and "battle" or "off"
    w.theirs.bz_peer[0] = on and "battle" or nil
  end
  -- the watcher fights too, and lets its screen be seen
  function w.both()
    w.theirs.env.mem.write8(A.gMain + tune.GMAIN_INBATTLE, tune.INBATTLE_BIT)
    w.theirs.bz_sent, w.mine.bz_peer[1] = "battle", "battle"
    w.theirs._rules = function() return w.rules end
  end
  function w.frame(quiet)
    local came = w.wire
    w.wire = {}
    for _, arrive in ipairs(came) do arrive() end
    w.mine:_screen_tick()
    if not quiet then w.theirs:_screen_tick() end
  end
  -- `n` seconds, sixty frames each; the watcher's messages stop when `quiet`
  function w.run(n, quiet)
    for _ = 1, n do
      w.t = w.t + 1
      for _ = 1, 60 do w.frame(quiet) end
    end
  end
  function w.count(what)
    local c = 0
    for _, s in ipairs(w.sent) do if s == what then c = c + 1 end end
    return c
  end
  w.battle(true)
  return w
end

function T.no_request_no_picture()
  local w = pair_of()
  w.run(10)
  assert(w.mine:screen_view() == nil and w.theirs:screen_view() == nil and #w.sent == 0, "nobody watches: nothing is sent or published")
end

function T.the_picture_is_asked_for_and_given()
  local w = pair_of()
  w.theirs:_watch_open()
  local before = w.theirs:watch_key()
  w.run(10)
  local pub, view = w.mine:screen_view(), w.theirs:screen_view()
  assert(pub and pub.role == "pub" and pub.seat == 0 and pub.vk == "k0" and pub.who == "Player 2", "the fighter publishes its own seat")
  assert(view and view.role == "view" and view.seat == 0 and view.vk == "k1", "the watcher views that seat with its own secret")
  assert(w.theirs:watch_key() ~= before, "the status line moves")
  assert(w.count("wv true") == 5 and w.count("wo on") == 1, "asked every 2 seconds, answered once: " .. table.concat(w.sent, ", "))
  w.theirs:watch_stop()
  w.run(1)
  assert(w.mine:screen_view() == nil and w.theirs:screen_view() == nil and w.count("wv false") == 1, "the panel closed")
end

function T.permission_off_answers_no()
  local w = pair_of({ screen = false })
  w.theirs:_watch_open()
  w.run(10)
  assert(w.mine:screen_view() == nil and w.theirs:screen_view() == nil, "no picture")
  assert(w.count("wv true") == 1 and w.count("wo no") == 1, "one question, one answer: " .. table.concat(w.sent, ", "))
  w.rules.own_screen, w.rules.own_watchable = true, false -- watching refused altogether: the screen too
  w.theirs:watch_stop(); w.run(1); w.theirs:_watch_open(); w.run(6)
  assert(w.mine:screen_view() == nil, "`own_watchable` off keeps the screen off")
end

function T.six_seconds_without_a_request_stop_it()
  local w = pair_of()
  w.theirs:_watch_open()
  w.run(4)
  w.run(3, true)
  assert(w.mine:screen_view(), "still there 5 seconds after the last request")
  w.run(2, true)
  assert(w.mine:screen_view() == nil, "6 seconds of silence end it")
end

-- frames, not the clock: a clock set back must not keep the picture going, and one that jumps must not end it
function T.the_clock_has_no_say_in_it()
  local w = pair_of()
  w.theirs:_watch_open()
  w.run(4)
  w.t = w.t - 3600
  w.run(8, true)
  assert(w.mine:screen_view() == nil, "an hour back: the silence still ends it")
  w.run(3)
  w.t = w.t + 3600
  w.frame()
  assert(w.mine:screen_view(), "an hour on: nothing happened")
end

-- a fighter at 4x runs four frames for each of the watcher's: its patience is in seconds of play all the same
function T.fast_forward_does_not_cut_it()
  local w = pair_of()
  w.mine.x = { ff = true, o = { ff = 4 } }
  w.theirs:_watch_open()
  for _ = 1, 1200 do
    for _ = 1, 3 do w.mine:_screen_tick() end
    w.frame()
    assert(_ < 5 or w.mine:screen_view(), "cut at frame " .. _)
  end
  assert(w.count("wo on") == 1, "answered once")
end

function T.a_flood_of_requests_starts_one_publisher()
  local w = pair_of()
  local moved = 0
  for _ = 1, 500 do w.mine:_on_wv({ t = "wv", on = true }) end
  local rev = w.mine:watch_key()
  w.mine:_screen_tick()
  if w.mine:watch_key() ~= rev then moved = moved + 1 end
  for _ = 1, 500 do w.mine:_on_wv({ t = "wv", on = true }); w.mine:_screen_tick() end
  assert(w.count("wo on") == 1 and w.count("wo no") == 0 and moved == 1 and w.mine:screen_view().role == "pub")
end

function T.stop_holds_until_the_next_battle()
  local w = pair_of()
  w.theirs:_watch_open()
  w.run(4)
  w.mine:screen_stop()
  assert(w.mine:screen_view() == nil and w.theirs:screen_view() == nil, "at once, on both")
  w.theirs:watch_stop(); w.run(1); w.theirs:_watch_open(); w.run(8) -- asking again changes nothing
  assert(w.mine:screen_view() == nil and w.theirs:screen_view() == nil)
  w.mine.partner_present = false; w.run(1); w.mine.partner_present = true; w.run(4) -- nor does a partner who drops and comes back
  assert(w.mine:screen_view() == nil, "still the same battle")
  w.battle(false); w.run(2); w.battle(true); w.run(4)
  assert(w.mine:screen_view() and w.theirs:screen_view(), "the next battle")
end

-- Stop holds whatever the watcher does around it: withdrawing the request first must not leave the press without effect
function T.stop_cannot_be_dodged()
  local w = pair_of()
  w.mine:_on_wv({ on = true }); w.frame(true)
  w.mine:_on_wv({ on = false })
  w.mine:screen_stop() -- the notice was still there
  w.mine:_on_wv({ on = true }); w.frame(true)
  assert(w.mine:screen_view() == nil, "pressed while the request was withdrawn")
  for i = 1, 300 do
    w.mine:_on_wv({ on = i % 2 == 1 }); w.frame(true)
    assert(w.mine:screen_view() == nil, "until the next battle")
  end
end

-- `bz` says "battle" ten frames longer than the battle lasts: the picture does not, and Stop is not forgotten in between
function T.nothing_goes_out_once_the_battle_is_over()
  for _, stop in ipairs({ false, true }) do
    local w = pair_of()
    w.mine:_on_wv({ on = true }); w.frame(true)
    assert(w.mine:screen_view())
    if stop then w.mine:screen_stop() end
    w.battle(false)
    w.mine.bz_sent = "battle"
    for _ = 1, 10 do
      assert(w.mine:screen_view() == nil, "out of the battle, before the frame's own look")
      w.frame(true); w.mine:_on_wv({ on = true })
      assert(w.mine:screen_view() == nil, "out of the battle")
    end
    assert(stop == (w.mine.sv_stopped == true), "Stop lasts as long as the battle's bubble")
    w.mine.bz_sent = "off"; w.frame(true)
    assert(not w.mine.sv_stopped, "then the next battle starts afresh")
  end
end

-- somebody else in the seat never asked: left and joined between two frames
function T.a_new_partner_does_not_inherit_the_request()
  local H = require("lib.coop")
  for _, how in ipairs({ { "peer_left", "peer_joined" }, { "peer_joined" } }) do
    local a = H.new(require("test.fake").rom_env())
    local A, tune = require("data.symbols").addr, require("lib.tune")
    a._rules = function() return setmetatable({ own_watchable = true, own_screen = true }, { __index = rules.defaults }) end
    a.is_host, a.in_room, a.partner_present, a.bz_sent = true, true, true, "battle"
    a.env.mem.write8(A.gMain + tune.GMAIN_INBATTLE, tune.INBATTLE_BIT)
    a.send = function() return true end
    a:_on_wv({ t = "wv", on = true })
    a.watching, a.sv_asked, a.sv_answer = 1, 0, "on"
    assert(a:screen_view() and a:screen_view().role == "pub")
    for _, t in ipairs(how) do a:_handle({ t = t }) end
    assert(a.partner_present and a:screen_view() == nil and not a.watching, table.concat(how, ", "))
  end
end

-- both fight and both watch: one picture travels, never two that nobody sees
function T.two_fighters_watching_each_other()
  for _, order in ipairs({ "both", "mine", "theirs" }) do
    local w = pair_of()
    w.lag = true
    w.both()
    if order ~= "theirs" then w.mine:_watch_open() end
    if order == "both" then w.theirs:_watch_open() end
    w.run(1)
    w.mine:_watch_open(); w.theirs:_watch_open()
    local steady = 0
    for _ = 1, 600 do
      w.frame()
      local a, b = w.mine:screen_view(), w.theirs:screen_view()
      if a and b and a.role ~= b.role and a.seat == b.seat then steady = steady + 1 end
    end
    assert(steady > 590, order .. ": a publisher and its viewer, " .. steady .. " of 600 frames")
    assert(#w.sent < 20, order .. ": no quarrel over it: " .. #w.sent)
  end
end

function T.the_end_of_the_battle_and_a_permission_taken_back_stop_it()
  local w = pair_of()
  w.theirs:_watch_open()
  w.run(4)
  w.rules.own_screen = false
  w.run(1)
  assert(w.mine:screen_view() == nil and w.theirs:screen_view() == nil and w.count("wo no") == 1, "the setting turned off mid-watch")
  w = pair_of()
  w.theirs:_watch_open()
  w.run(4)
  w.battle(false)
  w.run(1)
  assert(w.mine:screen_view() == nil and w.theirs:screen_view() == nil and w.count("wv false") == 1, "the battle over")
  w.run(6)
  assert(w.count("wv true") <= 2 and w.count("wv false") == 1, "nothing more is asked")
end

function T.wrong_types_an_older_partner_and_three_players()
  local w = pair_of()
  for _, on in ipairs({ "yes", 1, {}, "true" }) do w.mine:_on_wv({ t = "wv", on = on }) end
  w.mine:_on_wv({ t = "wv" })
  w.mine:_screen_tick()
  assert(w.mine:screen_view() == nil and #w.sent == 0, "not a request")
  w.theirs:_watch_open()
  w.theirs:_on_wo({ t = "wo", k = "on" }) -- an answer nobody asked for
  assert(w.theirs:screen_view() == nil)
  w.mine._on_wv = function() end -- an older partner: no answer ever
  w.run(9)
  assert(w.theirs:screen_view() == nil and w.count("wv true") >= 3, "the panel stays as it is")
  for _, k in ipairs({ "yes", true, 1, {} }) do w.theirs:_on_wo({ t = "wo", k = k }) end
  assert(w.theirs:screen_view() == nil)
  w = pair_of()
  w.mine.trio, w.theirs.trio = true, true
  w.theirs.watching = 0
  w.mine:_on_wv({ t = "wv", on = true })
  w.run(4)
  assert(w.mine:screen_view() == nil and w.theirs:screen_view() == nil and #w.sent == 0, "a room of three has no screen")
end

-- Two whole games in one room of the relay, walking about before anybody fights: nothing here is set by hand but the setting and the battle
local function room_of_two()
  local F, A, tune = require("test.fake"), require("data.symbols").addr, require("lib.tune")
  local Coop = require("lib.coop")
  local w = { relay = F.relay(), envs = { F.rom_env(), F.rom_env() }, games = {} }
  local idle = { poll = function() end }
  for i, env in ipairs(w.envs) do
    F.game_boot(env, 0, 9, 6 + 4 * i, 10, i, i - 1)
    env.socket = w.relay.socket
    w.games[i] = Coop.new(env)
  end
  function w.frames(n)
    for _ = 1, n do
      w.relay.pump(w.games[1].sock or idle, w.games[2].sock or idle)
      for i, g in ipairs(w.games) do g:on_frame(); F.stub_frame(w.envs[i]) end
    end
  end
  function w.meet()
    assert(w.games[1]:host("127.0.0.1")); w.frames(1)
    assert(w.games[2]:join(w.games[1].room, "127.0.0.1")); w.frames(30)
  end
  function w.fight(i) w.envs[i].mem.write8(A.gMain + tune.GMAIN_INBATTLE, tune.INBATTLE_BIT); w.frames(30) end
  -- somebody else's game (a new one, without the seat's secret) in the place of the guest
  function w.another_guest()
    local room = w.games[1].room
    if w.games[2].sock then w.relay.drop(w.games[2].sock); w.frames(5) end
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 14, 10, 7, 1)
    env.socket = w.relay.socket
    w.envs[2], w.games[2] = env, Coop.new(env)
    assert(w.games[2]:join(room, "127.0.0.1")); w.frames(30)
  end
  return w
end

function T.two_games_that_walked_share_the_screen_with_the_seats_secrets()
  local w = room_of_two()
  w.meet()
  local host, guest = w.games[1], w.games[2]
  assert(host.view_rev > 0 and guest.view_rev > 0, "both walked: the hint line was worked out")
  assert(guest:set_rule("own_screen", true))
  w.fight(2)
  host:_watch_open(); w.frames(10)
  local pub, sees = guest:screen_view(), host:screen_view()
  assert(pub and pub.role == "pub" and pub.seat == 1 and pub.vk == "k1", "the fighter publishes its own seat with its own secret: " .. tostring(pub and pub.vk))
  assert(sees and sees.role == "view" and sees.seat == 1 and sees.vk == "k0", "the watcher asks for the other's with its own: " .. tostring(sees and sees.vk))
  assert(pub.to and pub.to == guest.peer_id and pub.to:match("^%x+$"), "the sender names whom the picture is for: " .. tostring(pub.to))
end

function T.the_screen_is_shared_only_with_whom_it_was_switched_on_for()
  local w = room_of_two()
  w.meet()
  local host = w.games[1]
  assert(host:set_rule("own_screen", true)) -- with the partner here
  w.frames(5)
  local chosen = host:settings_view().screen_for
  assert(host:_rules().own_screen == true and chosen and chosen:match("^%x+$"), "the first partner: " .. tostring(chosen))
  w.relay.drop(w.games[2].sock); w.games[2]:disconnect("lost"); w.frames(30)
  assert(not host.partner_present, "gone")
  w.frames(900) -- a dropped connection: the same partner is back with the seat's secret
  assert(host.partner_present and host:_rules().own_screen == true and host:settings_view().screen_for == chosen, "the same partner")
  host.refused = nil
  w.another_guest()
  assert(host.partner_present and host:_rules().own_screen == false, "somebody else in the seat")
  local r = host:settings_view().refused
  assert(r and r.k == "own_screen" and r.v == false and r.code == "new_partner", "the portal is told why")
  assert(host:settings_view().screen_for == nil)
  assert(host:set_rule("own_screen", true)) -- on again, with this one here: for this one
  assert(host:settings_view().screen_for ~= nil and host:settings_view().screen_for ~= chosen)
end

function T.switched_on_with_nobody_there_it_waits_for_nobody_new()
  local w = room_of_two()
  assert(w.games[1]:set_rule("own_screen", true)) -- before anybody came
  w.meet()
  local host = w.games[1]
  assert(host.partner_present and host:_rules().own_screen == false, "not on for whoever walks in")
  local r = host:settings_view().refused
  assert(r and r.k == "own_screen" and r.code == "new_partner", "the player is asked to switch it on again")
  assert(host:set_rule("own_screen", true) and host:_rules().own_screen == true, "with them here it holds")
  -- switched on while the one who was here is away: theirs when they are back, nobody else's
  for _, back in ipairs({ true, false }) do
    w = room_of_two()
    w.meet()
    host = w.games[1]
    w.relay.drop(w.games[2].sock); w.games[2]:disconnect("lost"); w.frames(30)
    assert(not host.partner_present and host:set_rule("own_screen", true))
    if back then w.frames(900) else w.another_guest() end
    assert(host.partner_present and host:_rules().own_screen == back, back and "the one who was here" or "a stranger")
  end
end

function T.the_portal_says_whom_the_screen_was_shared_with_last_time()
  local H = require("lib.coop")
  local function back(kept, pid, before)
    local a = H.new(require("test.fake").rom_env())
    a.is_host, a.in_room = true, true
    assert(a.extras:set_rule("own_screen", true)) -- as the saved settings come in
    if before then a:screen_for(kept) end
    a:_handle({ t = "peer_joined", pid = pid })
    if not before then a:screen_for(kept) end
    return a:_rules().own_screen, a:settings_view().screen_for
  end
  assert(back("00ab", "00ab", true) == true, "the same partner, the game started again")
  assert(back("00ab", "00cd", true) == false, "another one, or another room")
  assert(back("00ab", nil, true) == false, "a partner nobody can tell apart")
  assert(back("?", nil, true) == false, "nor is that one the same as the last")
  local on, whom = back("", "00cd", true)
  assert(on == false and whom == nil, "switched on with nobody there: not for whoever comes")
  assert(back("00ab", "00cd", false) == false, "said after the partner came")
end

function T.wired()
  assert(peers.CLASSES.bs == "broadcast", "bs has a class")
  assert(peers.CLASSES.wv == "broadcast" and peers.CLASSES.wo == "broadcast", "wv and wo have a class")
  local from_peer = require("lib.coop.wire").FROM_PEER
  assert(from_peer.wv and from_peer.wo, "they come from the partner: its build and ROM are looked at first, and they say it is there")
  assert(rules.defaults.own_screen == false and not rules.is_shared("own_screen"), "a personal setting, off by default")
  assert(rules.defaults.own_watchable == true and not rules.is_shared("own_watchable"), "a personal setting, on by default")
  for _, k in ipairs({ "menu.watch", "bubble.watch_no" }) do assert(strings.get(k) ~= k, k) end
  assert(strings.get("bubble.watch_no"):find("%%s"))
end

return T
