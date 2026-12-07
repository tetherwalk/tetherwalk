-- SPDX-License-Identifier: GPL-3.0-or-later

-- Pair play over game slots. lib/coop.lua tells its run's RUN1 digest in "hi" (dg, dl) and
-- refuses a partner whose started run holds another (peer_bad "cfg", note.peer_cfg); a guest that starts in its host's room takes the
-- host's digest; the host carries its whole hack configuration in "rt" (hf, hv) and the guest writes it until its starter; the status
-- line's settings carry rnd_cfg, run_hack, host_cfg and peer_cfg. Older peers (no dg, no hf/hv) behave as before.
local F = require("test.fake")
local T = {}

local function setup()
  local relay = F.relay()
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, 0, 9, 10, 10, 1, 0)
  F.game_boot(envB, 0, 9, 12, 10, 1, 1)
  envA.socket, envB.socket = relay.socket, relay.socket
  for _, e in ipairs({ envA, envB }) do e.log = function(t) e.logs[#e.logs + 1] = t end end
  local Coop = require("lib.coop")
  local a, b = Coop.new(envA), Coop.new(envB)
  -- the run record is not this test's: the digests are set by hand (Coop:_my_dg, as _run_tick does)
  a._run_tick, b._run_tick = function() end, function() end
  local w = { a = a, b = b, envA = envA, envB = envB, relay = relay }
  function w.frames(n)
    for _ = 1, n do
      relay.pump(a.sock or { poll = function() end }, b.sock or { poll = function() end })
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(a:host("127.0.0.1")); w.frames(1)
  assert(b:join(a.room, "127.0.0.1")); w.frames(3)
  assert(a.partner_present and b.partner_present)
  return w
end

local function count(env, key)
  local text, n = require("lib.strings").get(key), 0
  for _, t in ipairs(env.notices) do if t == text then n = n + 1 end end
  return n
end

local function logged(env, pat)
  local n = 0
  for _, l in ipairs(env.logs) do if l:find(pat, 1, true) then n = n + 1 end end
  return n
end

function T.the_same_run_pairs_and_another_started_run_is_refused()
  local w = setup()
  w.frames(20)
  assert(w.a.peer_bad == nil and w.b.peer_bad == nil, "before the starters")
  -- the same run in both: nothing changes
  w.a:_my_dg({ value = 0x11112222, late = false }); w.b:_my_dg({ value = 0x11112222, late = false })
  w.frames(20)
  assert(w.a.peer_dg and w.a.peer_dg.value == 0x11112222 and w.b.peer_dg.value == 0x11112222, "hi carries the digest")
  assert(w.a.peer_bad == nil and w.b.peer_bad == nil, "the same run")
  -- B's game is another started run: both refuse, are told once, take nothing of the other
  w.b:_my_dg({ value = 0x33334444, late = false })
  w.frames(20)
  assert(w.a.peer_bad == "cfg" and w.b.peer_bad == "cfg", ("refused: %s %s"):format(tostring(w.a.peer_bad), tostring(w.b.peer_bad)))
  assert(count(w.envA, "note.peer_cfg") == 1 and count(w.envB, "note.peer_cfg") == 1, "both are told once")
  assert(w.a.remote == nil and w.b.remote == nil and w.a.peer_hi == nil, "nothing of the partner's is kept")
  local v = w.a:settings_view()
  assert(v.peer_cfg and v.peer_cfg.mine == "11112222" and v.peer_cfg.theirs == "33334444", "the status line says which")
  assert(logged(w.envA, "partner: another run (theirs 33334444, this game's 11112222)") == 1)
  w.frames(40)
  assert(count(w.envA, "note.peer_cfg") == 1 and count(w.envB, "note.peer_cfg") == 1, "once")
  -- B goes back to before its starter (another game): pairing is allowed again, by itself, and the pair says hello again
  w.b:_my_dg(nil)
  w.frames(20)
  assert(w.a.peer_bad == nil and w.b.peer_bad == nil, "a game before its starter pairs")
  assert(w.a:settings_view().peer_cfg == nil)
  assert(logged(w.envA, "partner: the same run again") == 1 and logged(w.envB, "partner: the same run again") == 1)
  assert(w.a.peer_hi ~= nil and w.b.peer_hi ~= nil, "the partner's hi is taken again")
end

function T.a_late_digest_or_an_older_peer_never_refuses()
  local w = setup()
  w.a:_my_dg({ value = 0x11112222, late = false }); w.b:_my_dg({ value = 0x33334444, late = true })
  w.frames(20)
  assert(w.b.peer_dg and w.b.peer_dg.late == false and w.a.peer_dg.late == true, "dl travels")
  assert(w.a.peer_bad == nil and w.b.peer_bad == nil, "late: not refused")
  -- an older partner (from the join on): its hi has no dg, and it reads none of ours
  local w2 = setup()
  local send = w2.b.send
  w2.b.send = function(self, m) if m.t == "hi" then m.dg, m.dl = nil, nil end return send(self, m) end
  local handle = w2.b._handle
  w2.b._handle = function(self, m) m.dg, m.dl, m.hf, m.hv = nil, nil, nil, nil return handle(self, m) end
  w2.b.hi_key = nil
  w2.frames(5)
  w2.a:_my_dg({ value = 0x11112222, late = false }); w2.b:_my_dg({ value = 0x33334444, late = false })
  w2.frames(20)
  assert(w2.a.peer_dg == nil and w2.b.peer_dg == nil, "no digest travels")
  assert(w2.a.peer_bad == nil and w2.b.peer_bad == nil, "an older partner: never refused")
end

function T.refused_messages_are_dropped_but_ident_still_reweighs()
  local w = setup()
  w.a:_my_dg({ value = 1, late = false }); w.b:_my_dg({ value = 2, late = false })
  w.frames(20)
  assert(w.b.peer_bad == "cfg")
  local n = w.b.ru_n
  w.a:_send_rules()
  w.frames(5)
  assert(w.b.ru_n == n, "the host's rules are not taken from another run")
  -- the host loads the guest's run (a checkpoint, another slot): its next hi clears it on both sides
  w.a:_my_dg({ value = 2, late = false })
  w.frames(20)
  assert(w.a.peer_bad == nil and w.b.peer_bad == nil)
  assert(w.b.ru_n > n, "the host's hello again sends its rules")
end

function T.the_guest_counts_the_host_rules_for_the_portal()
  local w = setup()
  w.frames(10)
  local v = w.b:settings_view()
  assert(v.guest and v.host_cfg and v.host_cfg.n >= 1 and v.host_cfg.fresh == true, "the guest's status says it took the host's rules")
  assert(w.a:settings_view().host_cfg == nil, "not on the host")
  local n, rev = v.host_cfg.n, w.b.rules_rev
  w.a.pair.rules = w.a.pair.rules or {}
  assert(w.a:set_rule("exp_mult", 200))
  w.frames(5)
  assert(w.b:settings_view().host_cfg.n > n and w.b.rules_rev > rev, "every ru moves n and the status line")
  assert(w.b:settings_view().shared.exp_mult == 200, "the agreed value is in settings.shared")
  assert(w.b:settings_view().run_hack == nil and w.b:settings_view().rnd_cfg == nil, "nothing of a run before the starter")
  w.b:_my_dg({ value = 0xABCDEF01, late = true })
  local rh = w.b:settings_view().run_hack
  assert(rh and rh.digest == "abcdef01" and rh.late == true and rh.hack_config == "portal" and rh.hack_mode == nil, "the vanilla run's report")
end

-- the host's whole hack configuration in "rt": the guest writes it until its starter; an older host's dm/dv only still works
function T.the_guest_takes_the_whole_hack_configuration()
  local rnd, rules = require("lib.randomizer"), require("lib.rules")
  local H = { name = "Test", flags = { 1, 2, 3 }, vars = { [0x50DF] = 0, [0x50E6] = 0 },
    modes = { { id = "a", set = {} }, { id = "b", set = { 1, 2, 3 }, vars = { [0x50DF] = 2, [0x50E6] = 1 } } } }
  local keep = { rnd.TID_SYNC, rnd.MODE_SYNC, rnd.MODE_FLAGS, rnd.MODE_VARS, rnd.mode_read, rnd.mode_write, rnd.cfg_read, rnd.cfg_write,
    rules.hack, rnd.tid_read }
  local cfg, mode = {}, {}
  rnd.MODE_SYNC, rnd.MODE_FLAGS, rnd.MODE_VARS = true, { 1 }, { 0x50DF }
  rnd.tid_read = function() return { m = 0, id = 7 } end
  rules.hack = function() return H end
  -- each game's state: the whole configuration; its own_mode subset is flag 1 and var 0x50DF of it
  local function whole(mem) return cfg[mem] end
  rnd.cfg_read = function(save, h)
    local s = whole(save.mem)
    if not s or h ~= H then return nil end
    return { flags = { { 1, s.f[1] }, { 2, s.f[2] }, { 3, s.f[3] } }, vars = { { 0x50DF, s.v[1] }, { 0x50E6, s.v[2] } } }
  end
  rnd.cfg_write = function(save, st)
    local s = whole(save.mem)
    local before = s.f[1] .. s.f[2] .. s.f[3] .. ":" .. s.v[1] .. "," .. s.v[2]
    s.f = { st.flags[1][2], st.flags[2][2], st.flags[3][2] }; s.v = { st.vars[1][2], st.vars[2][2] }
    return before ~= s.f[1] .. s.f[2] .. s.f[3] .. ":" .. s.v[1] .. "," .. s.v[2]
  end
  rnd.mode_read = function(save) local s = whole(save.mem); return s and { m = s.f[1], v = { s.v[1] } } end
  rnd.mode_write = function(save, st)
    local s = whole(save.mem)
    if s.f[1] == st.m and s.v[1] == st.v[1] then return false end
    s.f[1], s.v[1] = st.m, st.v[1]
    mode[save.mem] = (mode[save.mem] or 0) + 1
    return true
  end
  local ok, err = pcall(function()
    local w = setup()
    cfg[w.a.save.mem] = { f = { 1, 1, 1 }, v = { 2, 1 } } -- the host: mode "b"
    cfg[w.b.save.mem] = { f = { 0, 0, 0 }, v = { 0, 0 } } -- the guest: mode "a"
    w.frames(40)
    local sb = cfg[w.b.save.mem]
    assert(sb.f[1] == 1 and sb.f[2] == 1 and sb.f[3] == 1 and sb.v[1] == 2 and sb.v[2] == 1, "the guest holds the host's whole state")
    assert(w.b.own_cfg ~= nil and (mode[w.b.save.mem] or 0) == 0, "through hf/hv, not dm/dv")
    assert(logged(w.envB, "randomizer: the host's difficulty mode in force here (its whole hack configuration") >= 1)
    for _, l in ipairs(w.envB.logs) do assert(not l:find("^hack: "), "the guest writes nothing of its own slot: " .. l) end
    -- the guest's report: the mode its whole state is
    w.b:_my_dg({ value = 5, late = false })
    local rh = w.b:settings_view().run_hack
    assert(rh.hack_mode == "b", tostring(rh.hack_mode))
    -- started: kept and said once
    w.b._rnd_started = function() return true end
    cfg[w.a.save.mem] = { f = { 0, 0, 0 }, v = { 0, 0 } }
    w.frames(40)
    assert(sb.f[2] == 1, "a started guest keeps its own")
    assert(count(w.envB, "note.own_mode") == 1, "said once")
    w.b._rnd_started = nil
    -- an older host: rt with dm/dv only; the guest takes the subset as before
    local w2 = setup()
    local send = w2.a.send
    w2.a.send = function(self, m) if m.t == "rt" then m.hf, m.hv = nil, nil end return send(self, m) end
    cfg[w2.a.save.mem] = { f = { 1, 1, 1 }, v = { 2, 1 } }
    cfg[w2.b.save.mem] = { f = { 0, 0, 0 }, v = { 0, 0 } }
    w2.frames(40)
    local s2 = cfg[w2.b.save.mem]
    assert(w2.b.own_cfg == nil and s2.f[1] == 1 and s2.v[1] == 2 and s2.f[2] == 0 and s2.v[2] == 0, "an older host: own_mode's subset only")
    -- malformed fields from a peer: nothing is taken
    w2.b:_handle({ t = "rt", m = 0, id = 7, hf = 99, hv = { 1, 2 } })
    w2.b:_handle({ t = "rt", m = 0, id = 7, hf = 1, hv = { 1 } })
    assert(w2.b.own_cfg == nil, "malformed: ignored")
  end)
  rnd.TID_SYNC, rnd.MODE_SYNC, rnd.MODE_FLAGS, rnd.MODE_VARS, rnd.mode_read, rnd.mode_write, rnd.cfg_read, rnd.cfg_write, rules.hack, rnd.tid_read =
    table.unpack(keep, 1, 10)
  if not ok then error(err, 0) end
end

-- the answers the guest follows (data/hackcfg.lua follow, "rt" fv): the host's start region reaches the guest until its starter
function T.the_guest_follows_the_hosts_start_answers()
  local rnd, rules = require("lib.randomizer"), require("lib.rules")
  local VAR = 0x4010 -- a plain save var stands for the hack's region var (lib/randomizer.lua follow_* only read and write its slot)
  local H = { name = "Test", flags = {}, vars = {}, modes = {}, follow = { VAR } }
  local keep_hack, keep_tid, keep_sync = rules.hack, rnd.tid_read, rnd.TID_SYNC
  rnd.TID_SYNC = true
  rules.hack = function() return H end
  rnd.tid_read = function() return { m = 0, id = 7 } end
  local ok, err = pcall(function()
    local base = require("lib.flagpolicy").VARS_START
    local w = setup()
    local function get(g) return g.save:var(VAR - base) end
    w.a.save:write_var(VAR - base, 4); w.b.save:write_var(VAR - base, 2)
    w.frames(40)
    assert(get(w.b) == 4 and get(w.a) == 4, ("the guest holds the host's answer: A %s B %s"):format(tostring(get(w.a)), tostring(get(w.b))))
    assert(logged(w.envB, "randomizer: the host's start answers in force here (vars 4)") >= 1)
    -- the host changes its answer before the starter: followed
    w.a.save:write_var(VAR - base, 7)
    w.frames(40)
    assert(get(w.b) == 7, "a changed answer is followed")
    -- a question the host has not answered (0): the guest's own stays
    w.a.save:write_var(VAR - base, 0)
    w.frames(40)
    w.b.save:write_var(VAR - base, 3)
    w.frames(40)
    assert(get(w.b) == 3, "an unanswered host question leaves the guest answer: B " .. tostring(get(w.b)) .. " follow " .. tostring(w.b.own_follow and w.b.own_follow[1]))
    -- started: kept, said once in the log
    w.a.save:write_var(VAR - base, 5)
    w.b._rnd_started = function() return true end
    w.frames(40)
    assert(get(w.b) == 3, "a started guest keeps its own")
    assert(logged(w.envB, "this game has started with its own start answers") == 1, "said once")
    w.b._rnd_started = nil
    assert(get(w.a) == 5, "the host's answer stays")
    -- an older host (no fv) and malformed values: nothing is taken
    local w2 = setup()
    w2.a.save:write_var(VAR - base, 4); w2.b.save:write_var(VAR - base, 2)
    local send = w2.a.send
    w2.a.send = function(self, m) if m.t == "rt" then m.fv = nil end return send(self, m) end
    w2.frames(40)
    assert(get(w2.b) == 2 and w2.b.own_follow == nil, "an older host: nothing followed")
    w2.b:_handle({ t = "rt", m = 0, id = 7, fv = { 1, 2 } })
    w2.b:_handle({ t = "rt", m = 0, id = 7, fv = { -1 } })
    w2.b:_handle({ t = "rt", m = 0, id = 7, fv = { 70000 } })
    w2.b:_handle({ t = "rt", m = 0, id = 7, fv = "x" })
    assert(w2.b.own_follow == nil, "malformed: ignored")
  end)
  rules.hack, rnd.tid_read, rnd.TID_SYNC = keep_hack, keep_tid, keep_sync
  if not ok then error(err, 0) end
end

return T
