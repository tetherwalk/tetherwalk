-- SPDX-License-Identifier: GPL-3.0-or-later

-- The extras of story progress, the partner's party HP, pair statistics, quick signals,
-- the fast-forward verdict. Two clients on the fake relay; the party and the flags are written into the fake RAM.
local F = require("test.fake")
local Coop = require("lib.coop")
local checkpoint = require("lib.checkpoint")
local hud = require("lib.hud")
local save = require("lib.save")
local syms = require("data.symbols")
local tune = require("lib.tune")
local A, K = syms.addr, syms.const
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

-- Host a and guest b together; seen counts the message types that went through the room
local function setup()
  local relay = F.relay()
  local seen = {}
  local handle = relay.handle
  relay.handle = function(s, msg) seen[msg.t] = (seen[msg.t] or 0) + 1; return handle(s, msg) end
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, 0, 9, 10, 10, 1, 0)
  F.game_boot(envB, 0, 9, 12, 10, 2, 1)
  envA.mem.write8(A.sGlobalScriptContextStatus, 2)
  envB.mem.write8(A.sGlobalScriptContextStatus, 2)
  envA.socket, envB.socket = relay.socket, relay.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  local w = { relay = relay, a = a, b = b, envA = envA, envB = envB, seen = seen }
  function w.frames(n)
    for _ = 1, n do
      relay.pump(a.sock or { poll = function() end }, b.sock or { poll = function() end })
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(a:host("127.0.0.1"))
  w.frames(1)
  assert(b:join(a.room, "127.0.0.1"))
  w.frames(5)
  assert(a.partner_present and b.partner_present)
  return w
end

-- A party in the fake RAM: list of { pid, hp, max }
local function party(env, list)
  local m = env.mem
  m.write8(A.gPlayerPartyCount, #list)
  for i, p in ipairs(list) do
    local at = A.gPlayerParty + (i - 1) * 100
    m.write32(at, p[1]); m.write8(at + 19, 2); m.write16(at + 86, p[2]); m.write16(at + 88, p[3])
  end
end

function T.progress_formula()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local s = save.new(env.mem)
  local g, m = hud.progress(s)
  assert(g == 0 and m == "Choose a starter", tostring(g) .. tostring(m))
  F.set_flag(env, K.FLAG_SYS_POKEMON_GET)
  g, m = hud.progress(s)
  assert(g == 5 and m == "Badge 1", tostring(m))
  for i = 0, 2 do F.set_flag(env, K.BADGE1_FLAG + i) end
  g, m = hud.progress(s)
  assert(g == 35 and m == "Badge 4")
  -- the names are the ROM's: this game's own leader and city, in its language
  local names = { leader_name = function(_, n) return "Leader" .. n end, area_name = function(_, sec) return "City" .. sec end }
  local set = K.BADGE_SET
  K.BADGE_SET = 0
  assert(select(2, hud.progress(s, names)) == "Badge 4: Leader4 in City3", "Lavaridge")
  K.BADGE_SET = 1
  local kanto = select(2, hud.progress(s, names))
  K.BADGE_SET = set
  assert(kanto == "Badge 4: Leader4 in City94", "Celadon")
  names.area_name = function() return "" end
  assert(select(2, hud.progress(s, names)) == "Badge 4: Leader4", "no city name")
  -- a Gym skipped for now: the next one is the first missing, never one already won
  F.set_flag(env, K.BADGE1_FLAG + 4)
  g, m = hud.progress(s)
  assert(g == 45 and m == "Badge 4", tostring(m))
  F.set_flag(env, K.BADGE1_FLAG + 3)
  assert(select(2, hud.progress(s)) == "Badge 6")
  for i = 5, 7 do F.set_flag(env, K.BADGE1_FLAG + i) end
  g, m = hud.progress(s)
  assert(g == 85 and m == "The Elite Four")
  F.set_flag(env, hud.GAME_CLEAR)
  g, m = hud.progress(s)
  assert(g == 100 and m == "The story is done")
end

function T.party_list_skips_eggs_and_checks_the_network()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  party(env, { { 1, 30, 40 }, { 2, 0, 50 }, { 3, 9, 9 } })
  env.mem.write8(A.gPlayerParty + 200 + 19, 6) -- the third is an egg
  local l = hud.party(env.mem)
  assert(#l == 4 and l[1] == 30 and l[2] == 40 and l[3] == 0 and l[4] == 50)
  assert(hud.valid_party({ 1, 2 }) and not hud.valid_party({ 1 }) and not hud.valid_party({ 1, 1000 })
    and not hud.valid_party({ 1.5, 2 }) and not hud.valid_party("x") and not hud.valid_party({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14 }))
  local prev = {}
  assert(hud.faints(env.mem, prev) == 0)
  env.mem.write16(A.gPlayerParty + 86, 0) -- the first one faints
  assert(hud.faints(env.mem, prev) == 1 and hud.faints(env.mem, prev) == 0, "counted once")
end

function T.defaults_send_and_show_nothing()
  local w = setup()
  party(w.envA, { { 1, 30, 40 } })
  F.set_flag(w.envA, K.FLAG_SYS_POKEMON_GET)
  w.frames(200)
  assert(not w.seen.xw and not w.seen.px and not w.seen.qs, "no extras message at the defaults")
  assert(w.a:x_view() == nil and w.b:x_view() == nil, "the status carries nothing")
end

function T.the_partners_hp_and_progress_travel_only_when_wanted()
  local w = setup()
  party(w.envB, { { 11, 30, 40 }, { 12, 50, 50 } })
  F.set_flag(w.envB, K.FLAG_SYS_POKEMON_GET)
  for i = 0, 2 do F.set_flag(w.envB, K.BADGE1_FLAG + i) end
  w.a:set_extras({ hp = true, pr = true })
  w.frames(60)
  local v = w.a:x_view()
  assert(v and v.peer and v.peer.hp[1] == 30 and v.peer.hp[2] == 40 and v.peer.hp[3] == 50, "the partner's HP arrived")
  assert(v.peer.g == 35 and v.peer.m == "Badge 4", "and their progress")
  -- badges are shared story, so the partner's three count here too, also when won right after the join; the starter is each player's own
  assert(v.me.g == 30 and v.me.m == "Choose a starter", "own progress: the shared badges, no starter")
  assert(w.b:x_view() == nil, "the partner (all off) sees nothing")
  -- a change goes once, within a few frames
  local before = w.seen.px
  w.envB.mem.write16(A.gPlayerParty + 86, 12)
  w.frames(20)
  assert(w.a:x_view().peer.hp[1] == 12, "the change arrived")
  assert(w.seen.px == before + 1, "one message for one change")
  w.frames(200)
  assert(w.seen.px == before + 1, "nothing while nothing changes")
  -- turned off: nothing more goes, and the partner's data is dropped
  w.a:set_extras({})
  w.frames(30)
  local after = w.seen.px
  w.envB.mem.write16(A.gPlayerParty + 86, 5)
  w.frames(60)
  assert(w.seen.px == after, "an unwanted change is not sent")
  assert(w.a:x_view() == nil or w.a:x_view().peer == nil, "and no longer shown")
end

function T.the_partner_leaving_clears_what_it_sent()
  local w = setup()
  party(w.envB, { { 11, 30, 40 } })
  w.a:set_extras({ hp = true })
  w.frames(60)
  assert(w.a:x_view().peer.hp)
  w.b:leave()
  w.frames(60)
  assert(w.a:x_view() == nil or w.a:x_view().peer == nil, "the HP of a partner who left is not shown")
end

-- ---- one speed while the players see each other -----------------------------------------------------------------------------

local function stand(env, x, y) F.game_boot(env, 0, 9, x, y, 1, 0); env.mem.write8(A.sGlobalScriptContextStatus, 2) end

local function fm(c) local v = c:x_view(); return v and v.fm end

-- a chooses x4, b x1, both in view
local function speeds(a, b)
  local w = setup()
  w.a:set_extras({ ff = a })
  w.b:set_extras({ ff = b })
  w.frames(30)
  return w
end

function T.a_player_in_view_holds_the_other_at_the_lower_speed()
  local w = speeds(4, 1)
  assert(fm(w.a) == 1, "held at once: " .. tostring(fm(w.a)))
  assert(fm(w.b) == nil, "nothing holds the slower one")
  w.b:set_extras({ ff = 2 })
  w.frames(5)
  assert(fm(w.a) == 2 and fm(w.b) == nil)
  w.b:set_extras({ ff = 4 })
  w.frames(5)
  assert(fm(w.a) == nil, "the same speed: no limit")
    assert(w.seen.ff == 5, "one message per change, after each game's first: " .. tostring(w.seen.ff))
end

function T.the_limit_lifts_only_after_a_calm_out_of_view()
  local w = speeds(4, 1)
  stand(w.envB, 25, 10) -- 15 tiles away: out of the window
  w.frames(10)
  assert(fm(w.a) == 1, "still held")
  w.frames(Coop.FF_SIGHT_CALM)
  assert(fm(w.a) == nil, "lifted")
  stand(w.envB, 20, 10) -- 10 tiles: the window's wider edge
  w.frames(3)
  assert(fm(w.a) == 1, "held again at once")
  stand(w.envB, 10, 20)
  w.frames(Coop.FF_SIGHT_CALM + 5)
  assert(fm(w.a) == nil, "10 tiles down is out")
  w.b:leave()
  w.frames(3)
  assert(fm(w.a) == nil)
end

function T.a_partner_that_leaves_lifts_the_limit_at_once()
  local w = speeds(4, 1)
  w.b:leave()
  w.frames(3)
  assert(fm(w.a) == nil)
end

function T.a_partner_that_never_tells_its_speed_puts_no_limit()
  local w = setup()
  local handle = w.relay.handle
  w.relay.handle = function(s, msg) if msg.t ~= "ff" then return handle(s, msg) end end -- an older build
  w.a.x.peer_ff = nil
  w.a:set_extras({ ff = 4 })
  w.frames(30)
  assert(fm(w.a) == nil)
end

function T.an_invalid_speed_is_ignored()
  local w = speeds(4, 1)
  for _, bad in ipairs({ 0, 5, -1, 2.5, "2", true }) do
    w.a:_handle({ t = "ff", k = bad })
  end
  w.a:_handle({ t = "ff" })
  w.frames(3)
  assert(fm(w.a) == 1)
end

-- x8 travels as k = 4 plus kx = 8: a build that refuses k > 4 reads 4, never keeps an older, lower choice
function T.x8_is_told_so_that_an_older_build_reads_x4()
  local w, told = setup(), {}
  local handle = w.relay.handle
  w.relay.handle = function(s, msg)
    if msg.t == "ff" then told[#told + 1] = { k = msg.k, kx = msg.kx } end
    return handle(s, msg)
  end
  w.a:set_extras({ ff = 8 })
  w.b:set_extras({ ff = 4 })
  w.frames(30)
  local eight
  for _, m in ipairs(told) do
    assert(m.k >= 1 and m.k <= 4, "an older build would refuse k = " .. tostring(m.k))
    if m.kx then eight = m end
  end
  assert(eight and eight.k == 4 and eight.kx == 8, "the true choice travels beside it")
  assert(fm(w.a) == 4 and fm(w.b) == nil, "x8 is held at the partner's x4: " .. tostring(fm(w.a)))
  w.b:set_extras({ ff = 8 })
  w.frames(5)
  assert(fm(w.a) == nil and fm(w.b) == nil, "both at x8: no limit")
  w.a:set_extras({ ff = 4 }) -- the brake of a slow device
  w.frames(5)
  assert(fm(w.b) == 4 and fm(w.a) == nil, "the partner's limit follows: " .. tostring(fm(w.b)))
end

function T.the_speed_of_an_older_build_is_read_from_k()
  local w = speeds(8, 2)
  w.b.x.ff_sent = w.b.x.o.ff -- it says nothing more by itself
  w.a:_handle({ t = "ff", k = 3 })
  w.frames(3)
  assert(fm(w.a) == 3, "no kx: " .. tostring(fm(w.a)))
  for _, bad in ipairs({ 0, 5, 16, "8", true, 2.5 }) do
    w.a:_handle({ t = "ff", k = 2, kx = bad })
    assert(w.a.x.peer_ff == 2, "a bad kx falls back to k: " .. tostring(bad))
  end
  w.a:_handle({ t = "ff", k = 4, kx = 8 })
  assert(w.a.x.peer_ff == 8)
  w.a:_handle({ t = "ff", k = 8 }) -- never sent: k stays within 1-4
  assert(w.a.x.peer_ff == 8, "ignored")
end

function T.only_the_factors_there_are_are_taken_from_the_portal()
  local w = setup()
  w.a:set_extras({ ff = 8 })
  assert(w.a.x.o.ff == 8)
  for _, bad in ipairs({ 0, 5, 7, 9, 16, "8" }) do
    w.a:set_extras({ ff = bad })
    assert(w.a.x.o.ff == 1, tostring(bad))
  end
end

function T.the_speed_is_told_again_after_a_rejoin()
  local w = speeds(4, 2)
  assert(fm(w.a) == 2)
  local room = w.a.room
  w.b:leave()
  w.frames(3)
  assert(w.a.x.peer_ff == nil, "what the partner who left chose is forgotten")
  assert(w.b:join(room, "127.0.0.1"))
  w.frames(30)
  assert(fm(w.a) == 2, "told again: " .. tostring(fm(w.a)))
end

function T.quick_signals()
  local w = setup()
  assert(w.a:send_signal(2))
  w.frames(3)
  assert(w.b.x.sig and w.b.x.sig.k == 2 and w.b.x.sig.n == 1 and w.b:x_view().sig.k == 2)
  assert(not w.a:send_signal(3), "the sender waits between two signals")
  w.frames(Coop.SIGNAL_GAP + 1)
  assert(w.a:send_signal(5))
  w.frames(3)
  assert(w.b.x.sig.n == 2 and w.b.x.sig.k == 5)
  assert(not w.a:send_signal(0) and not w.a:send_signal(6) and not w.a:send_signal("x") and #hud.SIGNALS == 5)
  w.frames(70)
  w.relay.handle(w.a.sock, { t = "qs", k = 99 }) -- from the network: out of range
  w.frames(3)
  assert(w.b.x.sig.n == 2 and w.b.x.sig.k == 5, "a signal outside the set is dropped")
  assert(w.a.x.sig == nil, "the sender's own client never shows it")
  w.b:leave()
  w.frames(3)
  assert(select(2, w.a:send_signal(1)) == "no partner")
end

function T.pair_statistics_are_counted_and_kept_per_pair()
  local w = setup()
  local fs = memfs()
  w.a:checkpoints("cp/", { fs = fs })
  w.a.cp_pair = "1a2b3c4d"
  for _, e in ipairs({ w.envA, w.envB }) do F.set_flag(e, K.FLAG_SYS_POKEMON_GET); party(e, { { 1, 30, 40 }, { 2, 20, 40 } }) end
  w.b:set_extras({ st = true })
  w.a:set_extras({ st = true })
  w.frames(30) -- baselines
  local sa, sb = save.new(w.envA.mem), save.new(w.envB.mem)
  sa:add_stat(Coop.STAT_STEPS, 25)
  sa:add_stat(11, 2) -- two captures
  w.envA.mem.write16(A.gPlayerParty + 86, 0) -- a faint
  sb:add_stat(11, 1)
  w.envB.mem.write16(A.gPlayerParty + 100 + 86, 0)
  w.envB.mem.write16(A.gPlayerParty + 86, 0)
  w.a:_x_won()
  w.frames(130)
  local rec = w.a.cp.idx.pairs["1a2b3c4d"].stats
  assert(rec.steps == 25 and rec.caught == 2 and rec.faints == 1 and rec.won == 1, "own counters")
  assert(rec.secs >= 2, "time together " .. rec.secs)
  assert(rec.pcaught == 1 and rec.pfaints == 2, "the partner's counters came over: " .. rec.pcaught .. " " .. rec.pfaints)
  assert(w.a:x_view().st.steps == 25, "the page reads them from the status")
  -- on disk after the flush, and read back by a new store
  w.frames(Coop.X_FLUSH + Coop.X_EVERY)
  local again = checkpoint.open("cp/", fs).idx.pairs["1a2b3c4d"].stats
  assert(again.steps == 25 and again.won == 1 and again.pcaught == 1)
  -- alone nothing is counted
  w.b:leave()
  w.frames(30)
  sa:add_stat(Coop.STAT_STEPS, 10)
  w.frames(60)
  assert(w.a.cp.idx.pairs["1a2b3c4d"].stats.steps == 25, "steps alone are not steps together")
end

function T.statistics_before_the_pair_is_known_join_it()
  local w = setup()
  F.set_flag(w.envA, K.FLAG_SYS_POKEMON_GET); party(w.envA, { { 1, 30, 40 } })
  w.frames(30)
  save.new(w.envA.mem):add_stat(Coop.STAT_STEPS, 7)
  w.frames(30)
  assert(w.a.x.mem and w.a.x.mem.steps == 7, "kept in memory without checkpoints")
  w.a:checkpoints("cp/", { fs = memfs() })
  w.a.cp_pair = "00000001"
  assert(w.a:_x_rec().steps == 7 and w.a.x.mem == nil, "moved into the pair's record")
end

function T.fast_forward_verdict()
  local w = setup()
  F.set_flag(w.envA, K.FLAG_SYS_POKEMON_GET)
  w.a:set_extras({ ff = 2 })
  assert(w.a:x_view().ff == false, "starts closed")
  w.frames(Coop.FF_CALM + 5)
  assert(w.a:x_view().ff == true, "open after a calm stretch")
  w.a.pb_request = { sid = 1 } -- a pair battle being asked for
  w.frames(1)
  assert(w.a:x_view().ff == false, "closed at once")
  w.a.pb_request = nil
  w.frames(Coop.FF_CALM - 5)
  assert(w.a:x_view().ff == false, "and closed still, until the calm has lasted")
  w.frames(10)
  assert(w.a:x_view().ff == true)
  w.a.invite_in = { s = 1 } -- the partner invites this player
  w.frames(1)
  assert(w.a:x_view().ff == false)
  w.a.invite_in = nil
  w.a:set_extras({ ff = 1 })
  assert(w.a:x_view() == nil, "off again: nothing in the status")
end

-- A battle this player fights alone: the overworld is not the main callback and gMain.inBattle is set
local OVERWORLD = A.CB2_Overworld | 1
local function battle(env, on)
  env.mem.write32(A.gMain + 4, on and A.BattleMainCB2 | 1 or OVERWORLD)
  local at = A.gMain + tune.GMAIN_INBATTLE
  local v = env.mem.read8(at)
  env.mem.write8(at, on and v | tune.INBATTLE_BIT or v & ~tune.INBATTLE_BIT)
end

function T.fast_forward_in_a_battle_of_ones_own()
  local w = setup()
  F.set_flag(w.envA, K.FLAG_SYS_POKEMON_GET)
  w.a:set_extras({ ff = 4 })
  w.frames(Coop.FF_CALM + 5)
  battle(w.envA, true)
  w.frames(Coop.FF_CALM + 5)
  assert(w.a:x_view().ff == true, "a battle fought alone runs at the chosen speed")
  w.frames(Coop.FF_SIGHT_CALM)
  assert(w.a:x_view().fm == nil, "and the partner's x1, beside this player, stops holding it back: a battle shows nobody")
  local function closed_by(what, put, clear)
    put()
    w.frames(1)
    assert(w.a:x_view().ff == false, what .. " closes it at once")
    clear()
    w.frames(Coop.FF_CALM + 5)
    assert(w.a:x_view().ff == true, what .. " over: open again")
  end
  local a = w.a
  closed_by("a pair battle", function() a.pair.busy = function() return true end end, function() a.pair.busy = nil end)
  closed_by("a scene's battle", function() a.scene = { sid = 1, state = "shared" } end, function() a.scene = nil end)
  closed_by("a silent partner", function() a.peer_silent = true end, function() a.peer_silent = false end)
  closed_by("a partner's save that waits", function() a.sv_held = { msg = { s = 1 }, until_ = a.frame + 1000 } end,
    function() a.sv_held = nil end)
  -- the command that opened a trainer's battle: the field's code answers it only when the battle is over
  local idle, opened = a.box.idle, { cmd = require("lib.mailbox").CMD.TRAINER_BATTLE }
  a.pending, a.box.idle = opened, function() return false end
  w.frames(Coop.FF_CALM + 5)
  assert(a.pending == opened and w.a:x_view().ff == true, "the command that opened the battle is nobody's wait")
  battle(w.envA, false)
  w.frames(1)
  assert(a.pending == opened and w.a:x_view().ff == false, "in the field a command under way is")
  battle(w.envA, true)
  a.pending, a.box.idle = nil, idle
  w.frames(Coop.FF_SIGHT_CALM + 1)
  battle(w.envA, false)
  w.frames(1)
  assert(w.a:x_view().fm == 1, "back in the field beside the partner: their x1 counts from the first frame")
  w.envA.mem.write32(A.gMain + 4, A.CB2_ReturnToField | 1) -- neither the overworld nor a battle
  w.frames(1)
  assert(w.a:x_view().ff == false, "any other screen: normal speed")
end

function T.fast_forward_waits_for_a_partner_who_waits_for_the_battle()
  local w = setup()
  F.set_flag(w.envA, K.FLAG_SYS_POKEMON_GET)
  w.a:set_extras({ ff = 4 })
  battle(w.envA, true)
  w.frames(Coop.FF_CALM + 5)
  assert(w.a:x_view().ff == true)
  local n = w.seen.pb_no or 0
  assert(w.b:send({ t = "pb", a = 1, b = 0, tid = 1, s = 9 })) -- the partner asks for a pair battle: "busy"
  w.frames(3)
  assert((w.seen.pb_no or 0) == n + 1 and w.a:x_view().ff == false, "the partner is waiting: normal speed")
  w.frames(Coop.PB_RETRY_EVERY)
  assert(w.a:x_view().ff == false, "and still when they ask again")
  w.frames(Coop.FF_ASKED + Coop.FF_CALM)
  assert(w.a:x_view().ff == true, "they stopped asking")
end

-- ---- a shared scene runs faster while both ask for it ------------------------------------------------------------------------
-- The scene is never cut: its script runs whole in each game. These are about who may run it faster, and when not.

local function scripting(env) env.mem.write8(A.sGlobalScriptContextStatus, 1) end -- a script runs: the scene stays open

-- a and b stand together, in the same shared scene, with these extras
local function in_scene(a, b)
  local w = setup()
  w.a:set_extras(a)
  w.b:set_extras(b)
  for _, p in ipairs({ { w.a, w.envA }, { w.b, w.envB } }) do
    F.set_flag(p[2], K.FLAG_SYS_POKEMON_GET)
    scripting(p[2])
    p[1].scene = { p = 1, sid = 1, state = "shared" }
  end
  w.frames(Coop.FF_CALM + 10)
  return w
end

local function fast(c) local v = c:x_view(); return v ~= nil and v.ff == true end

function T.a_shared_scene_stays_at_x1_unless_both_chose_to_speed_it_up()
  for _, c in ipairs({
    { { ff = 4 }, { ff = 4 }, "nobody chose it" },
    { { ff = 4, fs = true }, { ff = 4 }, "the partner did not" },
    { { ff = 4 }, { ff = 4, fs = true }, "this player did not" },
    { { ff = 4, fs = true }, { ff = 1, fs = true }, "the partner has no fast-forward on" },
  }) do
    local w = in_scene(c[1], c[2])
    assert(not fast(w.a), c[3])
  end
end

function T.a_shared_scene_runs_at_the_slowest_wish_of_the_two()
  local w = in_scene({ ff = 4, fs = true }, { ff = 2, fs = true })
  assert(fast(w.a) and fast(w.b), "both faster: " .. tostring(fast(w.a)) .. " " .. tostring(fast(w.b)))
  assert(fm(w.a) == 2 and fm(w.b) == nil, "the slowest wish wins: " .. tostring(fm(w.a)))
  w.b:set_extras({ ff = 8, fs = true })
  w.frames(5)
  assert(fast(w.a) and fm(w.a) == nil and fm(w.b) == 4)
  stand(w.envB, 25, 10) -- the other copy of a scene may take its player out of view
  scripting(w.envB)
  w.b:set_extras({ ff = 2, fs = true })
  w.frames(Coop.FF_SIGHT_CALM + 5)
  assert(fast(w.a) and fm(w.a) == 2, "out of view too: " .. tostring(fm(w.a)))
end

function T.with_the_scene_choice_off_the_fast_forward_message_is_the_old_one()
  local w = setup()
  local told = {}
  local handle = w.relay.handle
  w.relay.handle = function(s, msg)
    if msg.t == "ff" then local keys = {}; for k in pairs(msg) do keys[#keys + 1] = k end; table.sort(keys); told[#told + 1] = table.concat(keys, " ") end
    return handle(s, msg)
  end
  w.a:set_extras({ ff = 4 }); w.frames(10)
  w.a:set_extras({ ff = 4, fs = false }); w.frames(10)
  assert(#told == 1 and told[1] == "k pb t", "one message, no new field: " .. table.concat(told, " | "))
  w.a:set_extras({ ff = 4, fs = true }); w.frames(10)
  assert(#told == 2 and told[2] == "fs k pb t", "chosen: said at once: " .. table.concat(told, " | "))
  w.a:set_extras({ ff = 4 }); w.frames(10)
  assert(#told == 3 and told[3] == "k pb t", "taken back: said at once: " .. table.concat(told, " | "))
end

function T.a_shared_scene_drops_to_x1_the_moment_a_partner_stops()
  local on = { ff = 4, fs = true }
  local function case(what, stop, frames)
    local w = in_scene(on, on)
    assert(fast(w.a), what .. ": fast before")
    stop(w)
    w.frames(frames or 3)
    assert(not fast(w.a), what .. ": x1 at once")
  end
  case("lets go", function(w) w.b:set_extras({ ff = 1, fs = true }) end)
  case("takes the choice back", function(w) w.b:set_extras({ ff = 4 }) end)
  case("leaves", function(w) w.b:leave() end)
  case("loses the connection", function(w) w.relay.drop(w.b.sock); w.b:disconnect() end)
  case("goes silent", function(w) w.b.on_frame = function() end end, Coop.FF_PAIR_QUIET * 4 + 3)
end

-- The silence counts in x1 time: the partner's keepalive comes every 30 frames of its own game, which are 240 of a game at x8.
-- B is held at x1 by its own menu and makes one frame for every eight of A's.
function T.a_partner_at_x1_does_not_make_the_speed_come_and_go()
  for _, n in ipairs({ 8, 4, 2 }) do
    local on = { ff = n, fs = true }
    local w = in_scene(on, on)
    w.envB.mem.write32(A.gMain + 4, A.CB2_ReturnToField | 1)
    local slow = 0
    for i = 1, 2400 do
      w.relay.pump(w.a.sock, w.b.sock)
      w.a:on_frame(); F.stub_frame(w.envA)
      if i % n == 0 then w.b:on_frame(); F.stub_frame(w.envB) end
      if not fast(w.a) then slow = slow + 1 end
    end
    assert(slow == 0, ("x%d: %d of 2400 frames at x1"):format(n, slow))
  end
end

-- and a partner that stops still brings x1 back after the same time, whatever the speed: 2.5 s
function T.a_silent_partner_brings_x1_back_after_the_same_time_at_every_speed()
  for _, n in ipairs({ 2, 8 }) do
    local w = in_scene({ ff = n, fs = true }, { ff = n, fs = true })
    w.b.on_frame = function() end
    w.frames(Coop.FF_PAIR_QUIET * n - 40)
    assert(fast(w.a), ("x%d: still fast before it"):format(n))
    w.frames(80)
    assert(not fast(w.a), ("x%d: x1 after it"):format(n))
    w.frames(Coop.FF_PAIR_QUIET * n)
    assert(not fast(w.a), ("x%d: and it stays"):format(n))
  end
end

function T.a_partner_on_an_older_build_leaves_the_scene_at_x1()
  local w = setup()
  local handle = w.relay.handle
  w.relay.handle = function(s, msg)
    if msg.t == "ff" and s == w.b.sock then msg.fs = nil end
    return handle(s, msg)
  end
  w.a:set_extras({ ff = 4, fs = true })
  w.b:set_extras({ ff = 4, fs = true }) -- as a build that never says it
  F.set_flag(w.envA, K.FLAG_SYS_POKEMON_GET)
  scripting(w.envA); scripting(w.envB)
  w.a.scene, w.b.scene = { p = 1, sid = 1, state = "shared" }, { p = 1, sid = 1, state = "shared" }
  w.frames(Coop.FF_CALM + 10)
  assert(not fast(w.a))
  w.a:_handle({ t = "ff", k = 4, pb = 1, something = "new" }) -- and what it does with a field it does not know: nothing
  assert(w.a.x.peer_ff == 4)
end

-- What else holds fast-forward down still does, scene or not
function T.what_holds_fast_forward_down_still_does_in_a_shared_scene()
  local on = { ff = 4, fs = true }
  local w = in_scene(on, on)
  local a = w.a
  local function held(what, field, value)
    assert(not a:_ff_busy(), "open before " .. what)
    local was = a[field]
    a[field] = value
    assert(a:_ff_busy(), what .. " holds x1")
    a[field] = was
  end
  held("a partner's save that waits", "sv_held", { msg = { s = 1 } })
  a.x.asked_at = a.frame
  assert(a:_ff_busy(), "a partner told busy holds x1")
  a.x.asked_at = nil
  held("a pair battle asked for", "pb_request", { sid = 1 })
  held("a save under way", "native_save", true)
  held("a joint save", "cp_out", {})
  held("a load", "cp_load_now", {})
  held("a lock-step ask", "ls_out", {})
  held("the partner's lock-step ask", "ls_in", {})
  held("a story crossing", "wait", {})
  held("following", "follow", {})
  held("an invitation", "invite_in", {})
  held("controls held", "holding", true)
  held("going back to before a scene", "rbf", {})
  held("a game that must reload", "must_reload", true)
  held("a partner who says they are away", "partner_away", true)
  held("sharing that ended with a drop", "split", true)
  held("a command that is no ghost's", "pending", { cmd = require("lib.mailbox").CMD.GIFT })
  local sc = a.scene
  for what, field in pairs({ ["a player's own screen"] = "step", ["a partner whose copy is gone"] = "gone" }) do
    sc[field] = {}
    assert(a:_ff_busy(), what .. " holds x1")
    sc[field] = nil
  end
  local screen = a.screen
  local function screen_holds(what, set, clear)
    set(); assert(a:_ff_busy(), what .. " holds x1"); clear()
    assert(not a:_ff_busy(), "open again after " .. what)
  end
  screen_holds("waiting for the partner's press", function() screen.waiting = true end, function() screen.waiting = false end)
  screen_holds("the partner waiting for this press", function() screen.last, screen.held = { key = "k" }, { key = "k" } end,
    function() screen.last, screen.held = nil, nil end)
  screen.last, screen.held = { key = "later" }, { key = "k" } -- a wait that is over
  assert(not a:_ff_busy(), "an old wait holds nothing")
  screen.last, screen.held = nil, nil
  a.pair.busy = function() return true end
  assert(a:_ff_busy(), "a pair battle's way in holds x1")
  a.pair.busy = nil
  battle(w.envA, true)
  assert(a:_ff_busy(), "a battle of the scene holds x1")
  battle(w.envA, false)
  w.envA.mem.write32(A.gMain + 4, A.CB2_ReturnToField | 1)
  assert(a:_ff_busy(), "another screen holds x1")
  w.envA.mem.write32(A.gMain + 4, OVERWORLD)
  -- what a scene itself brings does not: the state kept from before it, and the partner's sprite being moved
  a.snap = { s = 1, p = 1 }
  a.pending = { cmd = require("lib.mailbox").CMD.WALK }
  assert(not a:_ff_busy(), "the scene's own kept state and a ghost's step do not")
  a.scene = nil
  assert(a:_ff_busy(), "outside a scene they still do")
end

function T.randomizer_lock_shows_in_the_settings_view()
  local w = setup()
  w.a.screen.where = "game"
  F.set_flag(w.envA, K.FLAG_SYS_POKEMON_GET)
  local rev = w.a.rules_rev
  w.frames(10)
  assert(w.a:settings_view().rnd_fixed == true and w.a.rules_rev > rev, "the lock flips the view and the status key")
end

return T
