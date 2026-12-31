-- SPDX-License-Identifier: GPL-3.0-or-later

-- The peers of a trio room (relay v3, docs/protocol.md "Trio rooms"). Pure logic, no
-- memory: the message classes, one record per other seat, and the rules lib/coop.lua applies per peer (the nearest seat, the life
-- rule, the joint save's gather). A pair room never reaches this module's per-peer paths: its code is the duo's, unchanged.
local M = {}

M.SEATS = 3     -- a trio room's seats: 0 (the host, who made the room), 1 and 2
M.HOST_SEAT = 0 -- nobody is promoted in a trio: the host is seat 0, present or not

-- Every message a game sends another game, by class. The tests walk this table: every type the client
-- sends or takes from a partner has a class, and nothing else does.
-- broadcast: stateless, once to both others; each receiver keeps one state per seat.
-- addressed: pairwise, with `to` (the counterpart of the exchange; lib/coop.lua Coop:_trio_out).
-- barrier:   all present seats agree; one coordinator, the others follow (the joint save, the checkpoints, the join merge, the life
--            rule; the scenes and the menu rounds belong to a trio).
-- The fight toggle `fo` is gone (fifth pass, G.1): it has no class. `bb` (in a battle) is a trio's (the story gate reads it; a wild pick will too); the pick and reserve families are a trio's too: each adds its row with its handler.
M.CLASSES = {
  -- broadcast
  pos = "broadcast", flags = "broadcast", dx = "broadcast", px = "broadcast", ac = "broadcast", xw = "broadcast", qs = "broadcast", ff = "broadcast",
  nm = "broadcast", ns = "broadcast", nt = "broadcast", ne = "broadcast", sy = "broadcast",
  fq = "broadcast",
  tw = "broadcast",
  tx = "broadcast",
  ts = "broadcast", th = "broadcast", tm = "broadcast", ig = "broadcast", te = "broadcast", td = "broadcast",
  ru = "broadcast", ro = "broadcast", rt = "broadcast", rd = "broadcast", ck = "broadcast", cl = "broadcast", cg = "broadcast", sc = "broadcast",
  sk = "broadcast", iv = "broadcast", ix = "broadcast", iy = "broadcast", sf = "broadcast", sf_no = "broadcast", sb = "broadcast", sb_a = "broadcast", lf = "broadcast", pk = "broadcast",
  bb = "broadcast",
  away = "broadcast", -- this seat's app went to the background (on) or came back
  ov = "broadcast", -- this seat needs its own view (reason) or not (docs/protocol.md)
  bz = "broadcast", -- partner bubbles: what this seat is busy with (lib/bubble.lua), or nothing
  bs = "broadcast", -- watching the partner's battle: the summary of this seat's solo battle (lib/watch.lua)
  wv = "broadcast", wo = "broadcast", -- the partner asks to see this screen, and the answer (two players; lib/coop_watch.lua)
  bw = "broadcast",-- who the battle waits for ("choosing", "away")
  -- the trainer pick (docs/protocol.md): sent with `echo`, so every seat takes the same order
  bq = "broadcast", bj = "broadcast", bl = "broadcast", bg = "broadcast", bx = "broadcast", br = "broadcast",
  -- addressed: the battle family, trades, deliveries, settings requests (to the host) and their answers (to the asker)
  rq = "addressed", ra = "addressed",
  ax = "addressed", -- Extreme+ failed in the battle just fought: to the battle partner
  pb = "addressed", pb_ok = "addressed", pb_no = "addressed", vl = "addressed", ps = "addressed", pm = "addressed",
  iu = "addressed", pc = "addressed", lq = "addressed", la = "addressed", cs = "addressed", ct = "addressed",
  tq = "addressed", ta = "addressed", tn = "addressed", tp = "addressed", tr = "addressed", tc = "addressed", tk = "addressed",
  tz = "addressed", gf = "addressed",
  rm = "addressed", -- the reserve's Pokémon, to each fighter (its way back is a `gf` of kind `rb`)
  -- the reserve replaces a beaten fighter (lib/coop_reserve.lua): the claim to the slave, a choice to make, the answer
  rf = "addressed", bc = "addressed", bk = "addressed", bi = "addressed",
  -- barrier
  hi = "barrier", state = "barrier",
  sv = "barrier", sr = "barrier", sg = "barrier", sx = "barrier", sd = "barrier",
  kl = "barrier", kp = "barrier", kq = "barrier", ky = "barrier", kg = "barrier", kn = "barrier", kd = "barrier", kx = "barrier", ku = "barrier",
  kw = "barrier", kz = "barrier", kv = "barrier", kk = "barrier", kr = "barrier",
  zq = "barrier", zr = "barrier", zg = "barrier", zx = "barrier", zn = "barrier", zu = "barrier", zb = "barrier", zo = "barrier", tb = "barrier",
}
-- The relay's own messages: never classed (the relay answers them, they never reach a game)
M.RELAY = { create = true, join = true, leave = true, ping = true, view = true, meet = true, pairkey = true, remove = true }

-- What the host alone acts on: a guest sends these to seat 0 (the checkpoints' hello, take and load answers and requests; a
-- settings request; a pick's claim, )
M.TO_HOST = { kl = true, ky = true, kd = true, kw = true, ku = true, kv = true, kk = true, kr = true, rq = true, sk = true }
-- What the host alone says of the checkpoints: a guest does not take it from the other guest
M.OF_HOST = { kp = true, kq = true, kg = true, kn = true, kx = true, kz = true, kv = true, kk = true, kr = true }
-- Answers to the one seat that asked: the host's refusal of a checkpoint request (kz) and of a settings request (ra)
M.TO_ASKER = { kz = true, ra = true }

--- Note: `gf` is addressed but goes to both when it names nobody: today's deliveries are "for both" (a story item, a legendary);
--- the thrower's own caught Pokémon of a trio pick is the first one with a `to`. `ta` is a trade's ("ta {s}") and also the screen sync's
--- menu round ("ta {k}", a barrier of a trio): a `ta` that carries `k` goes to both.
---@param msg table
---@return boolean
function M.route_both(msg)
  return msg.t == "gf" or (msg.t == "ta" and msg.k ~= nil)
end

--- One record per other seat
---@return table
function M.peer()
  return {
    present = false, -- in the room now
    remote = nil,    -- its last position ({ group, map, x, y, dir, elev, gender, anchor }; a duo's partner also carries var, the avatar variant)
    hi = nil,        -- its last "hi"
    seen = nil,      -- its life last seen (kept over a drop, forgotten on a quit)
    with = nil,      -- the joint save numbers when this game and that one were last together: { mine, theirs }
    n = 0,           -- its joint save number
    dg = nil,        -- its run digest ({ value, late })
    bad = nil,       -- what its build and ROM are to this one (nil, "build", "rom", "cfg")
    bbad = nil,      -- "build" when only the build differs
    said = nil,      -- the identity it told last ({ b, r, rc, lg }, lib/coop/langs.lua)
    state = nil,     -- its "state" waiting for the join merge
    ff = nil,        -- its chosen fast-forward factor (1-4), nil while it never told one
    pc = nil,        -- its clean/assisted bit for the achievements (0/1, nil unknown)
    bb = nil,        -- Its "in a battle" ({ with = the partner seat of its double, or nil }), nil when not in one
    rd = nil,        -- Its story digest ("rd" { h, p }) for Reunite, pair by pair
    marks = nil,     -- its build says whether its save played its own story ("hi" sp); nil until its first hello
    who = nil,       -- the player in this seat, or the last one that was (Coop.story_players, lib/coop/own.lua)
    told = nil,      -- that player said who it is on the line it has now
    clear = nil,     -- the life of its game the host named: its story may be merged here (lib/coop/own.lua, "ru" cl)
    last = 0,        -- the frame of its last message
  }
end

--- A table of peer records, one per seat.
---@return table<integer,table>
function M.table()
  local t = {}
  for s = 0, M.SEATS - 1 do t[s] = M.peer() end
  return t
end

--- Whether s is a valid seat number.
---@param s any
---@return boolean
function M.valid_seat(s) return math.type(s) == "integer" and s >= 0 and s < M.SEATS end

function M.refused(p) return p.bad == "rom" or p.bad == "cfg" end

--- The other seats present, lowest first; playable: only those this game plays with (not refused)
---@param peers table<integer,table>
---@param me integer own seat
---@param playable boolean?
---@return integer[] seats
function M.present(peers, me, playable)
  local out = {}
  for s = 0, M.SEATS - 1 do
    local p = s ~= me and peers[s]
    if p and p.present and not (playable and M.refused(p)) then out[#out + 1] = s end
  end
  return out
end

--- Which of the two ghost objects shows `seat` to the game in seat `me`: 1 (local id 0xF1) for the lower other seat, 2 (0xF2) for
--- the higher. Stable for the whole session (a seat keeps its ghost whoever is present), and a duo only ever uses 1.
---@param me integer
---@param seat integer
---@return integer slot
function M.ghost_slot(me, seat) return seat < me and seat + 1 or seat end

--- The seat a ghost slot shows to the game in seat `me` (the inverse of ghost_slot), nil when none
---@param me integer
---@param slot integer
---@return integer? seat
function M.ghost_seat(me, slot)
  for s = 0, M.SEATS - 1 do if s ~= me and M.ghost_slot(me, s) == slot then return s end end
end

local function dist(a, b)
  if not (a and b) then return math.huge end
  if a.group ~= b.group or a.map ~= b.map then return 1e6 end
  return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y))
end

--- The present seat this game plays with nearest this player's position (same map first, then the lowest seat); nil when there is
--- none. pos may be nil.
---@param peers table<integer,table>
---@param me integer
---@param pos table? { group, map, x, y }
---@return integer? seat
function M.nearest(peers, me, pos)
  local best, bd
  for _, s in ipairs(M.present(peers, me, true)) do
    local d = dist(pos, peers[s].remote)
    if best == nil or d < bd then best, bd = s, d end
  end
  return best
end

--- The life rule per peer (docs/protocol.md "Return to the last joint save"). A peer's new life l with its save number n:
--- this game goes back to its last joint save when it went on from the save it last shared with that peer (no joint save of its own
--- since: my_n == with.mine) and the peer came back to a save at or before the one they last shared (n <= with.theirs). A peer that
--- loaded a later save (the other two saved while this one was away) keeps everything this game did with it, and so does one
--- this game was never together with in this life (with = nil: nothing they did together can be undone). In a duo with is always
--- { mine = n, theirs = n } from the first synced frame, and the rule is the duo's.
---@param p table peer record
---@param l any the peer's new life
---@param n integer the peer's save number
---@param me table this game's state
---@return boolean
function M.must_go_back(p, l, n, me)
  if not (p.seen and p.seen ~= l and not me.clean and me.ingame and me.n > 0) then return false end
  local w = p.with
  if not w then return false end
  return me.n == w.mine and n <= w.theirs
end

--- The joint save's gather (the coordinator): need = the seats that must answer "sr"; each answer is noted; done when all did
---@param sid integer session id
---@param need integer[] seats that must answer
---@return table gather
function M.gather(sid, need)
  local g = { s = sid, need = {}, got = {}, left = 0 }
  for _, s in ipairs(need) do g.need[s] = true; g.left = g.left + 1 end
  return g
end

--- Records a seat's answer; true once every needed seat has answered.
---@param g table gather from M.gather
---@param seat integer
---@return boolean complete
function M.gather_add(g, seat)
  if not g.need[seat] or g.got[seat] then return g.left == 0 end
  g.got[seat] = true
  g.left = g.left - 1
  return g.left == 0
end

return M
