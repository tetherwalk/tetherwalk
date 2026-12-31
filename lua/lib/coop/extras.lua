-- SPDX-License-Identifier: GPL-3.0-or-later

-- The optional extras the portal switches on: progress and the partner's party HP, pair statistics, quick signals, fast-forward,
-- achievements, the run record and the difficulty digest. Everything here is off until the portal asks (Coop:set_extras).
local syms = require("data.symbols")
local save = require("lib.save")
local pair = require("lib.pair")
local strings = require("lib.strings")
local cheats = require("lib.cheats")
local checkpoint = require("lib.checkpoint")
local challenge = require("lib.challenge")
local guide = require("lib.guide")
local hud = require("lib.hud")
local obs = require("lib.obs")
local achieve = require("lib.achieve")
local rnd = require("lib.randomizer")
local runrec = require("lib.runrec")
local peers = require("lib.peers")
local partner = require("lib.partner")
local tune = require("lib.tune")
local json = require("lib.json")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local say, SIGNAL_NOTE, M, Coop, int, QUIET_CMD = C.say, C.SIGNAL_NOTE, C.M, C.Coop, C.int, C.QUIET_CMD

-- ---- extras: progress, the partner's party HP, pair statistics, quick signals, fast-forward ------------------------------------
-- Everything here is off until the portal asks (set_extras): nothing is sent, counted for the
-- portal or shown by default. The messages: "xw" (what a player wants of the other: h = party HP, g = progress, s = counters),
-- "px" (the data, only what the partner wants, only when it changed, at most M.X_EVERY frames apart) and "qs" (a quick signal).
-- The one message that goes without being asked for is "ff": each game's chosen fast-forward factor, 1 included.
-- A shared story scene is never cut: each game runs its script whole. With the choice "fs" (off by default) it runs it faster, while
-- every player in it asks for that too (_ff_scene).
-- Coop:set_two_languages (the partner's game is the same one in another language; off until identity says so): no game text crosses.
-- "px" sends the milestone's number (mn) instead of its words and the OBS view without its name tables, its honor list and the names
-- nobody chose, and "bs" (coop_watch.lua) has no text lines and no such name; this game reads its own ROM's names for what comes,
-- and drops what it had kept in the partner's words.
M.X_EVERY = 15      -- frames between two looks at the counters and at what the partner wants (4 a second)
M.SIGNAL_GAP = 120  -- a player sends a quick signal this often at most (and a received one is shown 60 frames apart)
M.STAT_STEPS = 5    -- GAME_STAT_STEPS (pret constants/game_stat.h)
M.FF_CALM = 20      -- frames of calm before the fast-forward is allowed
M.FF_ASKED = 180    -- frames at normal speed after telling a partner "busy": they ask again (PB_RETRY_EVERY, CP_BUSY_RETRY), so they wait
M.FF_SIGHT_CALM = 60 -- frames a player out of view still holds the other's fast-forward down, so the edge does not flicker
M.FF_PAIR_QUIET = 150 -- frames with nothing from a partner before a fast pair battle or scene (there: x1 frames) drops to x1 ("pk": 30)
M.X_FLUSH = 1800    -- frames between two writes of the pair's counters to the checkpoint index

-- The extras state (self.x). Short keys, kept short because they also name fields of the "xw" and "px" messages:
--   o        what this player's portal switched on: hp (partner's party HP), pr (progress), st (statistics page), ob (OBS view),
--            rg (route guide), ac (achievements), ff (fast-forward factor 1-4 or 8), fs (shared scenes run faster too)
--   pw, peer what the partner wants of this game (pw) and the data it last sent (peer; peer.hp and peer.f: its party HP and flags)
--   me_g, me_m, me_ob   this game's last sent progress, map and OBS view; ob_key, ob_n, obs: the OBS view's change tracking
--   sig, sig_at, sig_in_at   a quick signal in or out and the frame it happened (in: by the sender's seat, 0 in a room of two)
--   want_sent, px_sent, rev  the last "xw" and "px" sent, and the revision counter that forces a new look
--   rg, rg_view, rg_key, rg_at   the route guide, its last view, its cache key, and {group, map} it was computed for
--   ach, ach_err, ac_sent, ac_told, ac_q_at   the achievements tracker, its failure, and the clean/assisted bit exchange
--   ac_p, ac_sig, ac_at                       the counts on the status line, their signature and the frame they changed
--   pc, pc_at            the pair's counters and the frame they were last stored in the checkpoint index
--   ff_sent, peer_ff, sight, fm   the factor this game last told, a duo partner's (a trio keeps it on its peer record, with pb and fs:
--        what its build and player say it can speed up; a duo's are peer_pb and peer_fs), the frame
--        each partner was last in view, and the factor in force while it is below the player's own choice (else nil)
--   calm_at, ff, faint_prev, base, mem, dirty, flush_at, was_ok, sec_acc, trade_seen   fast-forward, faint and counter bookkeeping
function M.x_new()
  return { o = { hp = false, pr = false, st = false, ob = false, rg = false, ac = false, ff = 1, fs = false }, pw = {}, me_ob = nil, ob_key = nil, ob_n = 0, obs = nil, peer = {}, pws = {}, seats = {}, rev = 0, sig = nil, sig_at = -1000,
    sig_in_at = {}, want_sent = "", px_sent = nil, faint_prev = {}, base = {}, calm_at = 0, ff = false, ff_sent = nil, peer_ff = nil, sight = {}, fm = nil, me_g = nil,
    me_m = nil, dirty = false, flush_at = 0, was_ok = false, sec_acc = 0, mem = nil, rg = nil, rg_view = nil, rg_key = nil,
    rg_at = nil, ach = nil, ach_err = nil, pc = nil, pc_at = nil, ac_sent = nil, ac_told = false, ac_q_at = -1000, trade_seen = nil }
end

-- a fast-forward factor there is (the portal's, or a partner's): 1-4 or 8, else nil
local function speed(n)
  if n and (n == 8 or (n >= 1 and n <= 4)) then return n end
end

-- The portal's choices: hp (draw or alert on the partner's party HP), pr (show the progress), st (the statistics page is
-- on), ob (the OBS view is on: lib/obs.lua), rg (the route guide is open or the OBS view may show it: lib/guide.lua), ff
-- (fast-forward factor 1-4 or 8), ac (the portal shows achievements: lib/achieve.lua; off = no look, nothing on the status line), fs
-- (this player wants shared scenes to run at their fast-forward too)
function Coop:set_extras(o)
  o = type(o) == "table" and o or {}
  local x, ff = self.x, int(o.ff)
  if (o.fs == true) ~= x.o.fs then x.ff_sent = nil end -- the partner hears it at once
  x.o = { hp = o.hp == true, pr = o.pr == true, st = o.st == true, ob = o.ob == true, rg = o.rg == true, ac = o.ac == true,
    ff = speed(ff) or 1, fs = o.fs == true }
  if not x.o.rg then x.rg_view, x.rg_key = nil, nil end
  if not x.o.pr then x.me_g, x.me_m = nil, nil end
  if x.o.ff == 1 then x.ff, x.fm = false, nil end
  if not x.o.ob and not x.pw.o then x.me_ob, x.ob_key, x.obs = nil, nil, nil end
  x.rev = x.rev + 1
end

-- This pair's counters: in the checkpoint index when it is on (and the pair known), else in memory for the session
function Coop:_x_rec()
  local x = self.x
  if self.cp and self.cp_pair then
    local rec = self.cp:stats(self.cp_pair)
    if x.mem then -- counted before the pair was known: they join the pair's
      for _, k in ipairs(checkpoint.STATS) do rec[k] = rec[k] + x.mem[k] end
      x.mem, x.dirty = nil, true
    end
    return rec
  end
  x.mem = x.mem or checkpoint.new_stats()
  return x.mem
end

-- What the status line carries for the portal (nil = nothing to show: the status stays as it was before extras were switched on)
function Coop:x_view()
  local x, o = self.x, self.x.o
  local v, p = {}, x.peer
  if o.pr and x.me_g then v.me = { g = x.me_g, m = x.me_m } end
  local peer = {}
  if o.hp then peer.hp, peer.f = p.hp, p.f end
  if o.pr then peer.g, peer.m = p.g, p.m end
  if o.st then peer.c, peer.f = p.c, p.f end
  if next(peer) then
    v.peer = peer
    if self.trio and self.peers then -- whose numbers these are, and every seat's faints: the one shown changes as they walk
      peer.s = x.peer_s
      if o.hp or o.st then
        v.fs = {}
        for s, q in pairs(x.seats) do v.fs[tostring(s)] = q.f end
      end
    end
  end
  if o.st then v.st = self:_x_rec() end
  if o.ob then v.ob = { me = x.me_ob, peer = p.o, ic = x.ob_ic, as = x.ob_as } end
  if o.rg and x.rg_view then v.rg = x.rg_view end
  if o.ff > 1 then
    v.ff = x.ff
    if x.fm and x.fm < o.ff then v.fm = x.fm end -- the players in view hold this one's choice down
  end
  v.sig = x.sig
  if o.ac and x.ach then -- the achievements unlocked this session and how far the counting ones are (lib/achieve.lua)
    v.ach = x.ach:view()
    if x.ac_p then
      v.ach = v.ach or { fam = x.ach.family }
      v.ach.p = x.ac_p
    end
  end
  if x.run then v.run = x.run end -- the run record's badge (lib/runrec.lua)
  return next(v) and v or nil
end

-- A battle this game fights alone: gMain.inBattle, from the battle's start to the way back to the field (its bag and party screens,
-- an evolution after it), with no pair battle (_ff_busy closes those, a scene's battle and the rest). The title after a reset in a
-- battle is none.
function Coop:_own_battle()
  return self.ingame and self.env.mem.read8(A.gMain + tune.GMAIN_INBATTLE) & tune.INBATTLE_BIT ~= 0
end

--- This game told a partner "busy" and they will ask again: until they stop, they are waiting for this player.
function Coop:_ff_asked() self.x.asked_at = self.frame end

-- Whether anything that fast-forward must not speed up is under way.
function Coop:_ff_busy()
  local own = self:_own_battle()
  -- a shared scene every player in it wants faster too: the scene itself, the state kept from before it (snap: it goes back there if
  -- the partner drops, which is x1 again) and the partner's sprite being moved (QUIET_CMD) do not hold it then
  local scene, p = self:_ff_scene(), self.pending
  return not (own or self.save:overworld()) or self.sv_held
    or (self.x.asked_at and self.frame - self.x.asked_at < M.FF_ASKED) or (self.scene and not scene) or (self.snap and not scene)
    or self.rbf or self.ls_out or self.ls_in or self.cancel_ls
    or self.holding or (self.pair:busy() and not self:_ff_pair()) or self.pb_request or self.trade:trading() or self.native_save or self.cp_out
    or self.cp_in or self.cp_load_out or self.cp_load_now or self.cp_expect or self.follow or self.lead or self.follow_in
    or self.wait or self.invite_in or self.invite_out or self.moment or self.back or self.screen.waiting or self.must_reload
    or (self.in_room and self.partner_present and self.peer_silent)
    -- a battle keeps the field's last command open to its end: the one that opened it (a trainer's)
    or (p ~= nil and not own and not (scene and QUIET_CMD[p.cmd] and not p.extra))
end

-- The slowest wish of the partners (a trio: of every other seat present), nil unless each one asked for more than x1 (chosen or
-- held), with a build that says it can do it here (can = "pb": in a pair battle; "fs": in a shared scene, which is also their
-- player's choice) and was heard from lately: a partner that stops, or a stalled connection, brings x1 back long before the 10 s
-- that call a battle off.
function Coop:_ff_wishes(can)
  -- in a shared scene the silence is counted in x1 time, as a partner's "pk" comes: 30 of its frames are up to 240 of a game at x8,
  -- so while this game runs n times faster n of its frames count as one. A pair battle keeps the plain count: the 10 s that call it
  -- off are reckoned from it (pb_grace)
  local x, low = self.x, nil
  local quiet = M.FF_PAIR_QUIET * (can == "fs" and x.ff and (x.fm or x.o.ff) or 1)
  local function weigh(wish, says, last)
    if not (wish and says and wish > 1) or self.frame - last > quiet then return false end
    low = math.min(low or wish, wish)
    return true
  end
  if not self.trio then
    if self.partner_away or not weigh(self.x.peer_ff, self.x["peer_" .. can], self.last_peer) then return nil end
  else
    for _, s in ipairs(self.peers and self.seat and peers.present(self.peers, self.seat, true) or {}) do
      local p = self.peers[s]
      if (self.aways and self.aways[s]) or not weigh(p.ff, p[can], p.last or 0) then return nil end
    end
  end
  return low
end

-- The speed the partners let a pair battle run at, nil when it stays at x1. It runs faster only while its battle is on and every
-- partner in the room asked for it (_ff_wishes). The slowest wish wins.
function Coop:_ff_pair()
  if self.x.o.ff <= 1 or self.pair.state ~= "battle" or not (self:_own_battle() and self:_partner_ok()) then return nil end
  return self:_ff_wishes("pb")
end

-- The speed a shared story scene runs at, nil when it stays at x1 or none runs. The script is never jumped over: each game runs it
-- whole, and the two keep step as at x1, by the presses at its boxes and menus (lib/screen.lua), never by the clock. So x1 too
-- whenever this game is in one of the scene's waits: a player's own screen (step), a press the partner or this player owes
-- (screen.lua's waits count frames: at x1 they keep their length), a partner whose copy is gone, sharing ended by a drop (split).
function Coop:_ff_scene()
  local x, s, sc = self.x, self.scene, self.screen
  if not (x.o.fs and x.o.ff > 1 and s and s.state == "shared" and self:_partner_ok()) then return nil end
  if s.step or s.gone or self.split or sc.waiting or (sc.held and sc.last and sc.held.key == sc.last.key)
    or self.pair:busy() or not self.save:overworld() then return nil end
  if self.trio then -- a seat that was in this scene and left (_ff_seats): x1 while it is away
    local here = {}
    for _, seat in ipairs(self.peers and self.seat and peers.present(self.peers, self.seat, true) or {}) do here[seat] = true end
    for seat in pairs(s.ff_seats or {}) do if not here[seat] then return nil end end
  end
  return self:_ff_wishes("fs")
end

-- A trio's shared scene notes who was in it on every frame, whatever anybody's fast-forward is then
function Coop:_ff_seats()
  local s = self.scene
  if not (s and s.state == "shared" and self.trio and self.peers and self.seat) then return end
  s.ff_seats = s.ff_seats or {}
  for _, seat in ipairs(peers.present(self.peers, self.seat, true)) do s.ff_seats[seat] = true end
end

-- Fast-forward is allowed (the portal reads x.ff) in the overworld, in a battle fought alone, and in a pair battle or a shared scene
-- every partner wants faster too (_ff_pair, _ff_scene): never in a lock-step, a trade, a checkpoint or a save under way, a story
-- crossing, an invitation, while the partner waits for this player or is silent; and only after FF_CALM calm frames.
function Coop:ff_ok()
  if self:_ff_busy() then self.x.calm_at = self.frame; return false end
  return self.frame - self.x.calm_at >= M.FF_CALM
end

-- ---- one speed while the players see each other ------------------------------------------------------------------------------
-- A ghost replayed at another speed than its player's jerks and jumps. So while two players are in view of each other both run at
-- the lower of their two choices; apart, each runs its own. A partner that never told its choice (an older build) puts no limit.

function Coop:_x_on_ff(msg, from)
  -- kx: the true choice when it is above what k can carry (older builds refuse k > 4)
  local n, k = speed(int(msg.kx)), int(msg.k)
  if not n then
    if not k or k < 1 or k > 4 then return end
    n = k
  end
  local pb, fs = int(msg.pb) == 1, int(msg.fs) == 1
  if not self.trio then self.x.peer_ff, self.x.peer_pb, self.x.peer_fs = n, pb, fs
  elseif from and self.peers and self.peers[from] then
    local p = self.peers[from]
    p.ff, p.pb, p.fs = n, pb, fs
  end
end

-- Tells this game's choice when it changed (and again after every hello), and works out the factor the players in view impose.
function Coop:_x_speed()
  local x = self.x
  local ok = self:_partner_ok()
  if not ok then x.sight = {} -- away: no limit, at once
  elseif x.ff_sent ~= x.o.ff and self:send({ t = "ff", k = math.min(x.o.ff, 4), kx = x.o.ff > 4 and x.o.ff or nil, pb = 1, fs = x.o.fs and 1 or nil })
  then x.ff_sent = x.o.ff end
  local low
  if ok and x.o.ff > 1 then
    local me = self.save:position() -- nil out of the overworld: a battle or a menu shows nobody
    local function weigh(seat, theirs, r)
      if not theirs then return end
      if partner.in_sight(me, r, self.geo_rel) then x.sight[seat] = self.frame end
      if x.sight[seat] and self.frame - x.sight[seat] < M.FF_SIGHT_CALM then low = math.min(low or theirs, theirs) end
    end
    if self.trio then
      for _, s in ipairs(self.peers and self.seat and peers.present(self.peers, self.seat, true) or {}) do
        weigh(s, self.peers[s].ff, self.peers[s].remote)
      end
    elseif not peers.refused({ bad = self.peer_bad }) then
      weigh(0, x.peer_ff, self.remote)
    end
    -- in a pair battle nobody is "in view", and a shared scene may put a player out of it: the partners' wishes themselves
    low = self:_ff_pair() or self:_ff_scene() or low
    if low and low >= x.o.ff then low = nil end
  end
  if low ~= x.fm then x.fm, x.rev = low, x.rev + 1 end
end

function Coop:_x_count(ok)
  local x, save = self.x, self.save
  local rec = self:_x_rec()
  local steps, caught = save:stat(M.STAT_STEPS), save:stat(pair.STAT.POKEMON_CAPTURES)
  local b = x.base
  local ds = (steps and b.steps and steps > b.steps) and steps - b.steps or 0
  local dc = (caught and b.caught and caught > b.caught) and caught - b.caught or 0
  b.steps, b.caught = steps or b.steps, caught or b.caught
  local fell = hud.faints(self.env.mem, x.faint_prev)
  if not ok then return end
  local changed = ds > 0 or dc > 0 or fell > 0
  rec.steps, rec.caught, rec.faints = rec.steps + ds, rec.caught + dc, rec.faints + fell
  x.sec_acc = x.sec_acc + M.X_EVERY
  if x.sec_acc >= 60 then
    rec.secs, x.sec_acc = rec.secs + x.sec_acc // 60, x.sec_acc % 60
    changed = changed or rec.secs % 10 == 0 -- the page shows the clock every 10 s
    x.dirty = true
  end
  if changed then
    x.dirty = true
    if x.o.st then x.rev = x.rev + 1 end
  end
end

-- Pair achievements: each host tells the other its clean/assisted bit (its own save's cheat mode, ever
-- on) and keeps the partner's in x.pc (nil = not known). Same code on the host and the guest. A host whose portal shows achievements
-- (x.o.ac) asks for the partner's bit when the pair forms ("q") and tells its own whenever it changes; a host that was asked answers and
-- keeps its partner told. At the defaults (no extra on) nothing is sent. An old peer never answers: after M.AC_GRACE frames it counts as clean.
M.AC_GRACE = 300   -- frames a pair achievement waits for the partner's bit before taking an old peer for clean
M.AC_RETRY = 90    -- frames between two asks for it

function Coop:_x_mybit() return (self.save:sb1() and cheats.on(self.save)) and 1 or 0 end

function Coop:_x_on_ac(msg)
  local x, c = self.x, int(msg.c)
  if c ~= 0 and c ~= 1 then return end
  x.pc = c
  if self.trio then x.pc = self:_trio_pc() end -- assisted when either partner is
  if x.pc then x.with = x.pc == 1 end -- kept when they drop: a pair event may be noted or looked at after that
  if int(msg.q) == 1 and self:_partner_ok() then
    x.ac_told = true
    self:send({ t = "ac", c = self:_x_mybit() })
  end
end

function Coop:_x_ac_sync(ok)
  local x = self.x
  if not ok then x.pc, x.pc_at, x.ac_sent, x.ac_told = nil, nil, nil, false; return end
  if not x.pc_at then x.with = nil end -- a pairing starts: the bit of the one before is not theirs
  x.pc_at = x.pc_at or self.frame
  if not (x.o.ac or x.ac_told) then return end
  local mine = self:_x_mybit()
  if x.ac_sent ~= mine or (x.pc == nil and x.o.ac and self.frame - x.ac_q_at >= M.AC_RETRY and self.frame - x.pc_at < M.AC_GRACE) then
    x.ac_sent, x.ac_q_at, x.ac_told = mine, self.frame, true
    self:send({ t = "ac", c = mine, q = (x.pc == nil and x.o.ac) and 1 or nil })
  end
end

-- A pair event for the achievements (kind and o as Achieve:note); only while the portal shows achievements
function Coop:_x_note(kind, o)
  local x = self.x
  if not x.o.ac or x.ach_err then return end
  local good, err = pcall(function()
    x.ach = x.ach or achieve.new(self.env.mem, self.save, {})
    o = o or {}
    o.with = x.with
    x.ach:note(kind, o)
  end)
  if not good then x.ach_err = tostring(err) end
end

-- A trade, mon gift or item gift of lib/trade.lua that just completed (its `last` record is a new table when one ends)
function Coop:_x_trade_note()
  local x, last = self.x, self.trade.last
  if last == x.trade_seen then return end
  x.trade_seen = last
  if last and last.result == "done" then
    if last.kind == "trade" then self:_x_note("trade") elseif last.kind == "mon" or last.kind == "item" then self:_x_note("gift") end
  end
end

M.AC_PROGRESS = 600 -- frames (10 s) between two changes of the counts on the status line

-- Achievements (lib/achieve.lua): a read-only look every achieve.EVERY frames while the game is in the overworld. Unlocks go
-- on the status line (x_view().ach) and move its key. A failure turns the look off for the session (x.ach_err) and never reaches the game.
function Coop:_x_ach(ok)
  local x = self.x
  if not x.o.ac or x.ach_err or self.frame % achieve.EVERY ~= 0 or not self.save:sb1() or not self.save:overworld() then return end
  if self:_rules().own_achievements == false then return end
  local good, err = pcall(function()
    x.ach = x.ach or achieve.new(self.env.mem, self.save, {})
    local rec = self:_x_rec()
    local wait = ok and x.pc == nil and self.frame - (x.pc_at or self.frame) < M.AC_GRACE
    local ev = x.ach:tick({ room = ok and true or false, seat = self.trio and self.seat and self.seat + 1 or (self.is_host and 1 or 2),
      trio = self.trio or nil, partner_cheat = x.pc == 1, hold = wait,
      pair = { won = rec.won, caught = rec.caught, minutes = rec.secs // 60 } })
    if #ev > 0 then x.rev = x.rev + 1 end
    local p, sig = x.ach:progress()
    if sig ~= x.ac_sig and (not x.ac_at or self.frame - x.ac_at >= M.AC_PROGRESS) then
      x.ac_p, x.ac_sig, x.ac_at, x.rev = p, sig, self.frame, x.rev + 1
    end
  end)
  if not good then x.ach_err = tostring(err) end
end

-- ---- the run record (lib/runrec.lua) ------------------------------------------------

-- The preset the run record carries (a portal setting).
function Coop:set_preset(id)
  self.run_preset = type(id) == "string" and id ~= "" and id:match("^[%w_]+$") and id or nil
end

-- a trio's seats are 1, 2 and 3
function Coop:_run_seat()
  if not self.in_room then return 0 end
  if self.trio and self.seat then return self.seat + 1 end
  return self.is_host and 1 or 2
end

-- Every 8 frames while the game is up: the record exists (created at the first look at a game), a battle start compares the rules in
-- force with the first battle's, the game clear marks the credits, and the badge goes on the status line (x.run). Pure memory work in
-- the save home; a failure turns it off for the session (run_err) and never reaches the game.
function Coop:_run_tick()
  local save, x = self.save, self.x
  if not save:sb1() then self.run_saw_fresh = nil; self:_my_dg(nil) end
  if self.run_err or not save:sb1() then return end
  local good, err = pcall(function()
    local idx = runrec.preset_index(self.run_preset)
    runrec.ensure(save, { preset = idx, seat = self:_run_seat() })
    -- the creation digest, once, at the first look at a started game; "late" unless this session saw it before its starter
    local got = K.FLAG_SYS_POKEMON_GET and save:flag(K.FLAG_SYS_POKEMON_GET)
    if got == 0 then self.run_saw_fresh = true
    elseif got == 1 and not runrec.has_digest(save) then self:_digest_write(save) end
    self:_my_dg(got == 1 and runrec.digest(save) or nil) -- what "hi" tells the partner
    local L = achieve.ledger(self.env.mem)
    if L and L.born_fresh and not L.first_battle and L.preset ~= idx then runrec.set_preset(save, idx) end -- picked before the first battle
    local inb = A.BattleMainCB2 ~= nil and self.env.mem.read32(A.gMain + 4) == (A.BattleMainCB2 | 1)
    if inb and not self.run_in_battle then runrec.battle(save, self:_rules(), self.pair:busy(), self.in_room) end
    self:_ms_tick(got == 1, inb)
    self.run_in_battle = inb
    runrec.credits(save)
    local v = runrec.view(save)
    local key = v and json.encode(v) or ""
    if key ~= x.run_key then
      x.run_key, x.run, x.rev = key, v, x.rev + 1
      if v then self.cp_rev = self.cp_rev + 1 end -- the Saves screen carries it too
    end
  end)
  if not good then self.run_err = tostring(err); self.env.log("run record: " .. self.run_err) end
end

-- A pair battle against the trainer `id` was won: a gym leader's bit goes to the run record, whatever the portal shows
function Coop:_run_leader(id)
  if self.run_err or not self.save:sb1() then return end
  local good, err = pcall(runrec.pair_leader, self.save, id)
  if not good then self.run_err = tostring(err); self.env.log("run record: " .. self.run_err) end
end

-- The milestone that lets a guest open the shared game on its own (docs/protocol.md "al"): the starter is chosen and a battle was seen to
-- end after it (the first rival battle follows the starter in every game, so in practice that is it). Sticky for the session; the portal
-- keeps it on the slot's record. `bt` says a battle is on now (the portal holds its "join" notice until it ends).
function Coop:_ms_tick(starter, inb)
  if not starter then self.ms_battle, inb = nil, false -- a reset in a battle ends it: the portal offers no room while one is on
  elseif inb then self.ms_battle = true
  elseif self.ms_battle and not self.ms_done then
    self.ms_done = true
    self.rules_rev = self.rules_rev + 1 -- the status line carries it
  end
  if (inb == true) ~= (self.ms_bt == true) then self.ms_bt = inb == true; self.rules_rev = self.rules_rev + 1 end
end

--- What the status line says of the alone entry: { ms = the milestone is reached, bt = a battle is on }
---@return table
function Coop:alone_view()
  return { ms = self.ms_done == true, bt = self.ms_bt == true }
end

-- the digest, once. A guest that reached its starter in its host's room, from before it, joined the host's run: it takes the host's
-- digest when the host's started run told one (not late), so a later change of the host's game after its own starter (a hack's
-- Options menu, a setting changed by consent) never splits the pair; a state that hashes otherwise here is logged.
function Coop:_digest_write(save)
  local r, late = self:_rules(), not self.run_saw_fresh
  local h, bad = self.peer_dg, self.peer_bad
  if self.trio then -- a guest's run is its host's (seat 0), whatever the other guest's
    local hp = self.peers and self.peers[peers.HOST_SEAT]
    h, bad = hp and hp.present and hp.dg or nil, hp and hp.bad
  end
  if not late and not self.is_host and self:_partner_ok() and h and not h.late and bad ~= "rom" and bad ~= "cfg" then
    local own = runrec.digest_of(save, r)
    runrec.set_digest(save, r, false, h.value)
    if own ~= h.value then self.env.log(("run: the host's run taken (digest %08x; this game's state hashes %08x)"):format(h.value, own)) end
    return
  end
  runrec.set_digest(save, r, late)
end

function Coop:_my_dg(d)
  local a = self.my_dg
  if (a and a.value) == (d and d.value) and (a and a.late) == (d and d.late) then return end
  self.my_dg = d
  self.rules_rev = self.rules_rev + 1 -- the status line's settings.run_hack
  self:_peer_recheck()
end

-- A checkpoint was loaded (Coop:_cp_do_load): the count of manual loads goes into the loaded game's record
function Coop:_run_after_load(before, manual)
  self.run_in_battle, self.run_saw_fresh = nil, nil
  if self.run_err then return end
  local good, err = pcall(function() runrec.after_load(self.save, before, manual, { preset = runrec.preset_index(self.run_preset), seat = self:_run_seat() }) end)
  if not good then self.run_err = tostring(err); self.env.log("run record: " .. self.run_err) end
end

function Coop:_x_won()
  local x, rec = self.x, self:_x_rec()
  rec.won = rec.won + 1
  x.dirty = true
  if x.o.st then x.rev = x.rev + 1 end
end

-- The reader of this ROM's names (it keeps what it has read)
function Coop:_x_names()
  local x = self.x
  x.names = x.names or obs.new(self.env.mem, self.save, self.geo)
  return x.names
end

-- The story percent, the next milestone and its number; the names in it are read from the ROM once each badge
function Coop:_x_progress()
  return hud.progress(self.save, self:_x_names())
end

function Coop:_x_send(pw)
  local rec, m = self:_x_rec(), { t = "px" }
  if pw.h then m.h = hud.party(self.env.mem); m.f = rec.faints end
  if pw.g then
    local step
    m.g, m.m, step = self:_x_progress()
    if self.two_languages then m.m, m.mn = nil, step end
  end
  if pw.s then m.c, m.f = rec.caught, rec.faints end
  if pw.o and self.x.me_ob then m.o = self.two_languages and obs.numbers_only(self.x.me_ob) or self.x.me_ob end
  local key = json.encode(m)
  if key ~= self.x.px_sent then
    self.x.px_sent = key
    self:send(m)
  end
end

function Coop:_x_tick()
  local x = self.x
  self:_ff_seats()
  if x.o.ff > 1 then
    local f = self:ff_ok()
    if f ~= x.ff then x.ff, x.rev = f, x.rev + 1 end
  end
  self:_x_speed()
  if not self.pair:busy() then x.pb_grace = 0
  elseif x.ff and self.pair.state == "battle" then -- the frames a quiet partner costs while fast: the 10 s cancel stays 10 s
    x.pb_grace = math.floor(M.FF_PAIR_QUIET * (1 - 1 / (x.fm or x.o.ff)))
  end
  -- in the Quest Log recap the save's flags and vars are an old scene's: nothing is counted, unlocked or told from them
  if self.frame % M.X_EVERY ~= 0 or self:_ql_replaying() then return end
  local ok = self:_partner_ok()
  if self.save:sb1() and self.save:flag(K.FLAG_SYS_POKEMON_GET) == 1 then self:_x_count(ok) end
  self:_x_ac_sync(ok)
  self:_x_ach(ok)
  if x.o.pr then
    local g, m = self:_x_progress()
    if g ~= x.me_g or m ~= x.me_m then x.me_g, x.me_m, x.rev = g, m, x.rev + 1 end
  end
  if x.o.ob or x.pw.o then self:_x_obs() elseif x.me_ob then x.me_ob, x.ob_key, x.obs = nil, nil, nil end
  if x.o.rg and self.frame % M.RG_EVERY == 0 then self:_x_guide() end
  if ok ~= x.was_ok then -- the partner came or went: what they wanted and sent is theirs of that time
    x.was_ok = ok
    if not ok then self:_x_partner_reset() end
  end
  if self.trio and self.peers then self:_x_partner() end
  if x.dirty and self.cp and self.frame >= x.flush_at then
    x.flush_at, x.dirty = self.frame + M.X_FLUSH, false
    self.cp:flush()
  end
  if not ok then return end
  local w = (x.o.hp and "h" or "") .. (x.o.pr and "g" or "") .. (x.o.st and "s" or "") .. (x.o.ob and "o" or "")
  if w ~= x.want_sent then
    x.want_sent = w
    self:send({ t = "xw", h = x.o.hp, g = x.o.pr, s = x.o.st, o = x.o.ob })
  end
  local pw = x.pw
  if pw.h or pw.g or pw.s or pw.o then self:_x_send(pw) end
end

-- The route guide (lib/guide.lua): the map the player stands on (the last one seen while not in the overworld: a battle
-- or a menu keeps the page where it was), its items with the collected marks, its wild tables and the spent mark of Challenge
-- Mode's one encounter per area. Only reads; never sent to the partner. A change moves the status line's key.
M.RG_EVERY = M.X_EVERY * 2
function Coop:_x_guide()
  local x = self.x
  local pos = self.save:position()
  if pos then x.rg_at = { pos.group, pos.map } end
  if not x.rg_at then return end
  -- the reader keeps each map's ROM data: the settings rewriting the ROM (randomizer, levels) starts it over
  if x.rg_rom ~= self.tweaks.last then x.rg, x.rg_rom = nil, self.tweaks.last end
  x.rg = x.rg or guide.new(self.env.mem, self.save)
  local r = self:_rules()
  -- a game with a species randomizer of its own (Radical Red's switches 1 and 2) draws past the tables the guide reads
  local own = rnd.TID_SYNC and rnd.tid_read(self.save)
  local v = x.rg:view(x.rg_at[1], x.rg_at[2], { first = r.first_encounter == true, even = r.wild_even == true,
    own = own and own.m & 3 ~= 0 or false })
  local key = v and json.encode(v) or ""
  if key ~= x.rg_key then x.rg_key, x.rg_view, x.rev = key, v, x.rev + 1 end
end

-- The OBS view (lib/obs.lua): this player's snapshot, every 30 frames (the boxes every 120), for the portal and for a partner whose
-- OBS view is on. A change moves the status line's key and is sent again.
function Coop:_x_obs()
  local x = self.x
  if not self.save:sb1() then return end
  x.obs = x.obs or obs.new(self.env.mem, self.save, self.geo)
  x.ob_n = x.ob_n + 1
  if x.ob_n % 2 ~= 1 then return end
  if x.ob_n % 8 == 1 then x.obs:refresh_boxes() end
  local snap = x.obs:snapshot()
  if snap and self.challenge.lives then snap.lives, snap.lives_max = self.challenge.lives, self.challenge.lives_max end
  if snap then -- the save is marked modified (rule-lock) and the honor checklist of the applied named challenge
    if challenge.modified(self.save) > 0 then snap.modified = 1 end
    if self.honor and #self.honor > 0 then snap.honor = self.honor end
  end
  local key = json.encode(snap)
  if key ~= x.ob_key then x.ob_key, x.me_ob, x.px_sent, x.rev = key, snap, nil, x.rev + 1 end
  -- the party icons for the portal's own page only (lib/obs.lua O:icons): a few new ones per tick, never sent to the partner
  x.ob_ic = x.o.ob and x.obs:icons(snap, x.peer.o) or nil
  if x.ob_ic then x.rev = x.rev + 1 end
  -- the pixel styles' font, badges and Gym Leaders (O:assets), one piece a tick and never on a tick that carries icons
  x.ob_as = x.o.ob and not x.ob_ic and x.obs:assets() or nil
  if x.ob_as then x.rev = x.rev + 1 end
end

-- Three players: each of the other two asks and tells for itself (x.pws, x.seats, by seat). One "px" goes to both, so it carries
-- all that either asks (x.pw); the portal shows one partner, this game's counterpart (x.peer).
function Coop:_x_wishes()
  local pw = {}
  for _, w in pairs(self.x.pws) do
    for k, on in pairs(w) do pw[k] = pw[k] or on end
  end
  self.x.pw, self.x.px_sent = pw, nil
end

function Coop:_x_partner()
  local x = self.x
  local s = self:_trio_counterpart()
  local p = s and x.seats[s]
  if p then
    if p ~= x.peer then x.peer, x.peer_s, x.rev = p, s, x.rev + 1 end
  elseif next(x.peer) then x.peer, x.peer_s, x.rev = {}, nil, x.rev + 1 end
end

--- The partner went, or came back: what they wanted and sent is theirs of that time, and this game's wish goes to them again.
function Coop:_x_partner_reset()
  local x = self.x
  x.pw, x.want_sent, x.px_sent, x.peer, x.pws, x.seats = {}, "", nil, {}, {}, {}
  x.rev, x.dirty = x.rev + 1, true
end

--- Seat `s` came or left: what it asked for and told is gone, and this game's own wish is told again.
---@param s integer
function Coop:_x_seat_reset(s)
  local x = self.x
  x.pws[s], x.seats[s], x.want_sent = nil, nil, ""
  self:_x_wishes()
  self:_x_partner()
end

function Coop:_x_on_xw(msg, from)
  local w = { h = msg.h == true, g = msg.g == true, s = msg.s == true, o = msg.o == true }
  if self.trio and from then
    self.x.pws[from] = w
    self:_x_wishes()
  else
    self.x.pw, self.x.px_sent = w, nil
  end
end

--- Takes the partner's own words out of what is kept of it and writes this game's (two languages).
---@param p table x.peer or a seat's row
function Coop:_x_foreign(p)
  local names = self:_x_names()
  p.m = hud.milestone(p.mn, names)
  if p.o then names:name_all(p.o, p.words) end
  p.words = nil
end

--- Whether the partner's game is the same one in another language. Turned on, what was already told either way in words is dropped
--- here, and what this game tells goes again without them.
---@param on boolean
function Coop:set_two_languages(on)
  on = on == true
  if on == (self.two_languages == true) then return end
  self.two_languages = on
  self.pair.two_languages = on
  self.screen:set_languages(on)
  local x = self.x
  x.px_sent = nil
  if self.bs_sent and self.bs_sent.k == "on" then self.bs_sent = nil end
  if not on then return end
  for _, snap in pairs(self.bs_peer or {}) do self:_bs_foreign(snap, true) end
  self:_x_foreign(x.peer)
  for _, p in pairs(x.seats) do
    if p ~= x.peer then self:_x_foreign(p) end
  end
  self:_watch_bump()
  x.rev = x.rev + 1
end

function Coop:_x_on_px(msg, from)
  local x = self.x
  local p = x.peer
  if self.trio and from then
    p = x.seats[from] or {}
    x.seats[from] = p
  end
  local rec, was = self:_x_rec(), json.encode(p)
  local hp, g, f, c = hud.valid_party(msg.h), int(msg.g), int(msg.f), int(msg.c)
  if hp then p.hp = hp end
  if g and g >= 0 and g <= 100 then p.g = g end
  local ob = obs.valid(msg.o)
  if self.two_languages then -- words that come are the other language's: only numbers are read
    if p.words then self:_x_foreign(p) end -- and words kept from before the flag go
    local mn = int(msg.mn)
    local ms = hud.milestone(mn, self:_x_names())
    if ms then p.mn, p.m = mn, ms end
    if ob then p.o = self:_x_names():name_all(ob) end
  else
    if type(msg.m) == "string" and #msg.m <= 60 then p.m, p.mn, p.words = (msg.m:gsub("%c", "")), nil, true end
    if ob then p.o, p.words = ob, true end
  end
  if f and f >= 0 and f <= 1000000 then p.f, rec.pfaints = f, math.max(rec.pfaints, f) end
  if c and c >= 0 and c <= 1000000 then p.c, rec.pcaught = c, math.max(rec.pcaught, c) end
  if json.encode(p) ~= was then x.rev, x.dirty = x.rev + 1, true end
  if self.trio and self.peers then self:_x_partner() end
end

-- A quick signal (index into hud.SIGNALS) to the partner. Says on screen what happened (sent, or why not).
function Coop:send_signal(i)
  i = int(i)
  local ok, why = false, "no such signal"
  if i and i >= 1 and i <= #hud.SIGNALS then
    if not self:_partner_ok() then
      why = "no partner"
    elseif self.frame - self.x.sig_at < M.SIGNAL_GAP then
      why = "wait a moment"
    else
      self.x.sig_at = self.frame
      ok = self:send({ t = "qs", k = i })
    end
  end
  if not ok then self:dbg("signal not sent: " .. tostring(why)) end
  local no = SIGNAL_NOTE[why] or "note.signal_fail"
  self:notify(ok and say("note.signal_sent", strings.get("signal." .. i)) or say(no))
  return ok, why
end

-- from: the sender's seat in a room of three (each has its own wait, and the portal names the one who sent it), else nil
function Coop:_on_signal(msg, from)
  local x, k, seat = self.x, int(msg.k), self.trio and from or 0
  if not k or k < 1 or k > #hud.SIGNALS or self.frame - (x.sig_in_at[seat] or -1000) < 60 then return end
  x.sig_in_at[seat] = self.frame
  x.sig = { n = (x.sig and x.sig.n or 0) + 1, k = k, s = self.trio and from or nil }
  x.rev = x.rev + 1
end
