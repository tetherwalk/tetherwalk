-- SPDX-License-Identifier: GPL-3.0-or-later

local policy = require("lib.flagpolicy")
local flagsync = require("lib.flagsync")
local T = {}

local BADGE1 = policy.named.FLAG_BADGE01_GET
local function blank() return { f = {}, v = {} } end
local function raw(st)
  local f, v = {}, {}
  for i = 1, 300 do f[i] = string.char(st.f[i] or 0) end
  for i = 0, 255 do local x = st.v[i] or 0; v[#v + 1] = string.char(x & 0xFF, x >> 8) end
  return table.concat(f), table.concat(v)
end
local function setflag(st, id, on)
  local b = id // 8 + 1
  st.f[b] = ((st.f[b] or 0) & ~(1 << id % 8)) | ((on and 1 or 0) << id % 8)
end
local function first(pred, max) for i = 0, max do if pred(i) then return i end end end

function T.policy_classes()
  assert(policy.flag(BADGE1) == 1)
  assert(policy.flag(5) == 0, "temporary flags are not shared")
  assert(policy.flag(0x500) == 1, "trainer flag")
  assert(first(function(i) return policy.flag(i) == 2 end, 2399), "there must be policy 2 flags")
  assert(policy.flag(-1) == 0 and policy.flag(2400) == 0)
  assert(policy.var(80) and not policy.var(0))
end

function T.scan_reports_only_shared_changes()
  local sync, st = flagsync.new(), blank()
  local f, v = raw(st)
  local a, b = sync:scan(f, v)
  assert(#a == 0 and #b == 0, "the first read only sets the baseline")
  setflag(st, BADGE1, true)
  setflag(st, 5, true)      -- not shared
  st.v[80] = 4              -- shared
  st.v[0] = 9               -- not shared
  f, v = raw(st)
  a, b = sync:scan(f, v)
  assert(#a == 1 and a[1][1] == BADGE1 and a[1][2] == 1)
  assert(#b == 1 and b[1][1] == 80 and b[1][2] == 4)
  a, b = sync:scan(f, v)
  assert(#a == 0 and #b == 0, "with no changes there is nothing to send")
  setflag(st, BADGE1, false)
  f, v = raw(st)
  a = sync:scan(f, v)
  assert(#a == 1 and a[1][2] == 0, "clears are propagated too")
end

function T.apply_does_not_echo()
  local sync, st = flagsync.new(), blank()
  sync:scan(raw(st))
  local written = {}
  local io_ = {
    write_flag = function(id, v) written[#written + 1] = { id, v }; setflag(st, id, v == 1) end,
    write_var = function(idx, v) st.v[idx] = v end,
  }
  local n = sync:apply({ { BADGE1, 1 }, { 5, 1 }, { "x", 1 }, { 3000, 1 }, { BADGE1 + 1, 2 }, "garbage" }, { { 80, 7 }, { 0, 1 }, { 80, -1 } }, io_)
  assert(n == 2 and #written == 1 and written[1][1] == BADGE1 and st.v[80] == 7 and not st.v[0])
  local a, b = sync:scan(raw(st))
  assert(#a == 0 and #b == 0, "what was received is not sent back")
  assert(sync:apply(nil, "x", io_) == 0)
end

-- Flag 512: a held partner write is dropped once this game writes what it carries, even when the value comes back to
-- the one it had when held; anything this game did not touch is kept
function T.held_writes_drop_what_this_game_wrote()
  local mem = { f = { [BADGE1] = 1, [BADGE1 + 1] = 0 }, v = { [80] = 2 } }
  local io = { read_flag = function(id) return mem.f[id] end, read_var = function(idx) return mem.v[idx] end }
  local msg = { f = { { BADGE1, 0 }, { BADGE1 + 1, 1 } }, v = { { 80, 5 } } }
  local h = { mark = flagsync.mark(msg.f, msg.v, io) }
  mem.f[BADGE1] = 0; mem.v[80] = 3 -- this game's own clear and var write
  flagsync.watch({ h }, io)
  mem.f[BADGE1] = 1; mem.v[80] = 2 -- and back
  flagsync.watch({ h }, io)
  local f, v = flagsync.fresh(msg.f, msg.v, h.mark)
  assert(#f == 1 and f[1][1] == BADGE1 + 1 and f[1][2] == 1, "the flag written and written back is dropped, the other kept")
  assert(#v == 0, "the var written and written back is dropped")
  local h2 = { mark = flagsync.mark(msg.f, msg.v, io) }
  mem.f[BADGE1] = nil -- no save block in memory: not a move
  flagsync.watch({ h2 }, io)
  mem.f[BADGE1] = 1
  f, v = flagsync.fresh(msg.f, msg.v, h2.mark)
  assert(#f == 2 and #v == 1, "nothing written since this mark: all kept")
end

function T.hex_roundtrip()
  local s = "\0\1\254\255abc"
  assert(flagsync.unhex(flagsync.hex(s)) == s)
  assert(flagsync.unhex("zz") == nil and flagsync.unhex("abc") == nil and flagsync.unhex(5) == nil)
end

function T.reconcile_union_and_host_wins()
  local two = first(function(i) return policy.flag(i) == 2 end, 2399)
  local mine, theirs = blank(), blank()
  setflag(mine, BADGE1, true)             -- only me
  setflag(theirs, BADGE1 + 1, true)       -- only them
  setflag(mine, two, true)                -- policy 2: the host wins (a tie: neither is further on)
  local x = first(function(i) return i ~= 80 and policy.var(i) end, 255)
  theirs.v[80] = 5; mine.v[80] = 1        -- shared vars: one further on each side, a tie too
  theirs.v[x] = 1; mine.v[x] = 5
  local mf, mv = raw(mine)
  local tf, tv = raw(theirs)
  -- I am the guest: I copy their 2 and their var, and take the union of the 1s
  local fch, vch = flagsync.reconcile({ flags = mf, vars = mv }, { flags = tf, vars = tv }, false)
  local got = {}
  for _, c in ipairs(fch) do got[c[1]] = c[2] end
  assert(got[BADGE1 + 1] == 1 and got[BADGE1] == nil and got[two] == 0)
  assert(#vch == 2 and vch[1][1] == math.min(80, x))
  -- I am the host: only the union of the 1s
  fch, vch = flagsync.reconcile({ flags = mf, vars = mv }, { flags = tf, vars = tv }, true)
  got = {}
  for _, c in ipairs(fch) do got[c[1]] = c[2] end
  assert(got[BADGE1 + 1] == 1 and got[two] == nil and #vch == 0)
  -- invalid state
  assert(flagsync.reconcile({ flags = mf, vars = mv }, { flags = "x", vars = tv }, true) == nil)
end

-- Solo play and rejoin: the game further on in the story decides the host-wins part, so a guest
-- who went on alone is not sent back. Ground and hidden items do not count as story.
function T.reconcile_the_game_further_on_wins()
  local two = first(function(i) return policy.flag(i) == 2 end, 2399)
  local host, guest = blank(), blank()
  setflag(guest, 0x500, true)             -- a trainer beaten alone: the guest is further on
  setflag(guest, two, true)
  guest.v[80] = 4
  setflag(host, 0x3E8, true); setflag(host, 0x1F4, true) -- two items picked up: per player, not story
  local hf, hv = raw(host)
  local gf, gv = raw(guest)
  local H, G = { flags = hf, vars = hv }, { flags = gf, vars = gv }
  assert(flagsync.theirs_ahead(H, G, true) and not flagsync.theirs_ahead(G, H, false), "both agree: the guest")
  local fch, vch = flagsync.reconcile(H, G, true)
  local got = {}
  for _, c in ipairs(fch) do got[c[1]] = c[2] end
  assert(got[0x500] == 1 and got[two] == 1 and #vch == 1 and vch[1][2] == 4, "the host takes the guest's story")
  fch, vch = flagsync.reconcile(G, H, false)
  got = {}
  for _, c in ipairs(fch) do got[c[1]] = c[2] end
  assert(got[0x3E8] == nil and got[0x1F4] == nil and got[two] == nil and #vch == 0, "the guest keeps its own; items are per player")
end

-- The flags of the unique legendaries are only shared under the "thrower" rule
function T.legend_flags_follow_rule()
  local REGIROCK = 0x1BB -- FLAG_DEFEATED_REGIROCK
  assert(policy.legend[REGIROCK] and policy.legend[0x3A7], "Regirock and its item are in the list")
  assert(not policy.legend_shared and policy.flag(REGIROCK) == 0, "each: not shared")
  local sync, st = flagsync.new(), blank()
  sync:scan(raw(st))
  setflag(st, REGIROCK, true)
  local a = sync:scan(raw(st))
  assert(#a == 0, "each: nothing is sent")
  policy.legend_shared = true
  local ok, err = pcall(function()
    assert(policy.flag(REGIROCK) == 1)
    setflag(st, REGIROCK, false); sync:scan(raw(st)); setflag(st, REGIROCK, true)
    local b = sync:scan(raw(st))
    assert(#b == 1 and b[1][1] == REGIROCK, "thrower: it is sent")
  end)
  policy.legend_shared = false
  assert(ok, err)
end

-- A held write from the wire reads only this game's flags and vars, whatever numbers it carries
function T.a_held_write_never_reads_outside_the_flags_and_vars()
  local policy = require("lib.flagpolicy")
  local read = {}
  local io = {
    read_flag = function(id) assert(id >= 0 and id < policy.FLAGS_COUNT, "flag " .. id); read[#read + 1] = id; return 0 end,
    read_var = function(i) assert(i >= 0 and i < policy.VARS_COUNT, "var " .. i); read[#read + 1] = i; return 0 end,
  }
  local f = { { -5, 1 }, { policy.FLAGS_COUNT, 1 }, { math.maxinteger, 1 }, { 1.5, 1 }, { "3", 1 }, 4, { 3, 1 } }
  local v = { { -1, 3 }, { policy.VARS_COUNT, 1 }, { math.mininteger, 1 }, {}, { 2, 9 } }
  local m = flagsync.mark(f, v, io)
  flagsync.watch({ { mark = m } }, io)
  assert(m.f[3] == 0 and m.v[2] == 0 and m.f[-5] == nil and m.v[-1] == nil)
end

-- The partner's snapshot is weighed with the live writes that are newer than it, and only with those noted for its sender
-- A flag that is each player's own but was shared by earlier versions (Radical Red's, lib/flagsync.lua TELL_CLEAR): its clear is told,
-- so a partner on one of those is not left with it; its set never is, and this version takes neither
function T.the_clear_of_a_flag_earlier_versions_shared_is_told()
  local OWN, was, flag = 0x2F, flagsync.TELL_CLEAR, policy.flag
  local ok, err = pcall(function()
    assert(policy.flag(OWN) == 0)
    local st, sync = blank(), flagsync.new()
    flagsync.TELL_CLEAR = OWN
    sync:scan(raw(st))
    setflag(st, OWN, true)
    assert(#sync:scan(raw(st)) == 0, "the set is this player's own")
    setflag(st, OWN, false)
    local f, v = sync:scan(raw(st))
    assert(#f == 1 and f[1][1] == OWN and f[1][2] == 0 and #v == 0, "the clear is told")
    local wrote = {}
    local io = { write_flag = function(id, x) wrote[#wrote + 1] = { id, x } end, write_var = function() end }
    assert(flagsync.new():apply(f, v, io) == 0 and #wrote == 0, "this version keeps its own")
    policy.flag = function(id) return id == OWN and 2 or flag(id) end -- a partner on an earlier version: shared
    assert(flagsync.new():apply(f, v, io) == 1 and wrote[1][1] == OWN and wrote[1][2] == 0, "that one takes it")
    policy.flag = flag
    setflag(st, OWN, true); sync:scan(raw(st)); setflag(st, OWN, false)
    policy.individual = true
    assert(#sync:scan(raw(st)) == 0, "each their own story: nothing is told")
  end)
  flagsync.TELL_CLEAR, policy.flag, policy.individual = was, flag, false
  assert(ok, err)
end

function T.a_snapshot_is_settled_with_the_live_writes_noted_for_it()
  local sync, st = flagsync.new(), blank()
  setflag(st, BADGE1, true); st.v[80] = 5
  local f, v = raw(st)
  sync:note({ { BADGE1, 0 } }, {}) -- nothing is on its way: nothing is noted
  local sf, sv = sync:settle(nil, f, v)
  assert(sf == f and sv == v)
  sync:open(); sync:open(2)
  sync:note({ { BADGE1, 1 }, { 5, 1 }, { "x", 1 }, "garbage" }, { { 80, 6 }, { 0, 1 }, { 80, 70000 } })
  sync:note({ { BADGE1, 0 } }, { { 80, 4 } }) -- the last one stands
  sync:open() -- a second hello forgets nothing
  setflag(st, BADGE1, false); st.v[80] = 4
  local wf, wv = raw(st)
  sf, sv = sync:settle(nil, f, v)
  assert(sf == wf and sv == wv, "both live writes are in, nothing else")
  sf, sv = sync:settle(nil, f, v)
  assert(sf == f and sv == v, "once merged, nothing is noted any more")
  sync:close(2)
  sf = sync:settle(2, f, v)
  assert(sf == f, "forgotten")
  sync:open()
  sync:note({ { BADGE1, 0 } }, {})
  assert(sync:settle(nil, "short", v) == "short", "a snapshot that is not valid is left for the merge to refuse")
end

-- A Leader's mark and the badge are written one after the other by the same script. Alone (a game reset or cut in between) the mark would
-- close the Leader for good with no badge: it is not told, not sent in a snapshot and not taken from one.
function T.a_leaders_mark_never_travels_without_its_badge()
  local K = require("data.symbols").const
  for n = 1, 8 do
    local mark, badge = K.TRAINER_FLAGS_START + K["GYM_LEADER_" .. n], K.BADGE1_FLAG + n - 1
    local none, loose, both = blank(), blank(), blank()
    setflag(loose, mark, true); setflag(both, mark, true); setflag(both, badge, true)
    local nf, nv = raw(none)
    local lf, bf = raw(loose), raw(both)
    local s = flagsync.new()
    s:scan(nf, nv)
    assert(#s:scan(lf, nv) == 0, "told alone")
    local got = {}
    for _, c in ipairs(s:scan(bf, nv)) do got[c[1]] = c[2] end
    assert(got[mark] == 1 and got[badge] == 1, "both at once")
    s = flagsync.new()
    s:scan(nf, nv); s:scan(lf, nv)
    assert(#s:scan(nf, nv) == 0, "the game went back before the badge: nothing to undo")
    s = flagsync.new()
    s:scan(lf, nv)
    assert(#s:scan(bf, nv) == 2, "a first look with the mark alone")
    assert(#flagsync.reconcile({ flags = nf, vars = nv }, { flags = lf, vars = nv }, true) == 0, "taken alone at the join")
    assert(#flagsync.reconcile({ flags = nf, vars = nv }, { flags = bf, vars = nv }, true) == 2)
    assert(#flagsync.reconcile_many({ seat = 0, flags = nf, vars = nv }, { { seat = 1, flags = lf, vars = nv } }) == 0, "taken alone in a trio")
    assert(#flagsync.reconcile_many({ seat = 0, flags = nf, vars = nv }, { { seat = 1, flags = bf, vars = nv } }) == 2)
    assert(flagsync.unhex(flagsync.snapshot_message(lf, nv).flags) == nf, "sent alone: an older partner would take it")
    assert(flagsync.unhex(flagsync.snapshot_message(bf, nv).flags) == bf)
  end
  local other = blank()
  setflag(other, K.TRAINER_FLAGS_START + 318, true)
  local f, v = raw(other)
  assert(flagsync.unhex(flagsync.snapshot_message(f, v).flags) == f, "any other trainer goes as ever")
end

-- An older partner sends such a mark and counts it. This game's own never goes out, so nobody else can count it. Both games have to weigh
-- the same two stories, or each keeps (or takes) the other's vars.
function T.a_leaders_mark_alone_weighs_as_the_partner_weighs_it()
  local K = require("data.symbols").const
  local MARK, V = K.TRAINER_FLAGS_START + K.GYM_LEADER_1, 80
  local function game(vv, ...)
    local st = blank()
    st.v[V] = vv
    for _, id in ipairs({ ... }) do setflag(st, id, true) end
    local f, v = raw(st)
    return { flags = f, vars = v }
  end
  local function takes(mine, theirs, host)
    local _, vch = flagsync.reconcile(mine, theirs, host)
    mine.seat, theirs.seat = host and 0 or 1, host and 1 or 0
    local _, vmany = flagsync.reconcile_many(mine, { theirs })
    assert(#vch == #vmany, "two players and three weigh alike")
    return #vch == 1
  end
  for _, host in ipairs({ true, false }) do
    assert(takes(game(5), game(2, MARK), host), "theirs is one flag ahead, as its own game counts it")
    assert(not takes(game(5, K.TRAINER_FLAGS_START + 318), game(2, MARK), host), "level: the vars say")
    assert(takes(game(2, MARK), game(5), host), "this game's own mark was not told: level, the vars say")
  end
end

-- Alone the mark is not told; the first look may be of a story played alone, where no flag is shared.
function T.a_leaders_mark_seen_while_playing_alone_is_told_with_its_badge()
  local K = require("data.symbols").const
  local st, s = blank(), flagsync.new()
  policy.individual = true
  setflag(st, K.TRAINER_FLAGS_START + K.GYM_LEADER_1, true)
  local ok, err = pcall(s.scan, s, raw(st))
  policy.individual = false
  assert(ok, err)
  assert(#s:scan(raw(st)) == 0, "told alone")
  setflag(st, K.BADGE1_FLAG, true)
  assert(#s:scan(raw(st)) == 2, "the badge and the mark")
end

return T
