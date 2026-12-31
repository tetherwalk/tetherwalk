-- SPDX-License-Identifier: GPL-3.0-or-later

-- The message types the coop client exchanges with its partner, as lookup tables (used by Coop:_handle in coop/messages.lua).
--
-- Every message is one JSON line {t = <type>, ...}; the framing and the relay's own messages are in docs/protocol.md. A type is
-- two short letters because every frame of play can send several. What each key family carries:
--   pos state flags      the partner's position (with `ma` for a step that starts this frame and `f` for its following Pokemon), the
--                        hello state, and flag writes (lib/flagsync.lua)
--   hi                   hello of a game: build, ROM, run digest (dg, dl), party and joint save state; kl kp kn also carry the identity
--   pb pb_ok pb_no pc    a pair battle request, its answers, and its cancellation
--   vl ps pm iu lq la cs ct pk    the pair battle's turn traffic (lib/pair.lua); pk is its keepalive
--   tq ta tn tp tr tc tk tz       trades (lib/trade.lua); sg sr sv sx are the joint save's asks and answers (coop/save.lua)
--   tm ts th ig          the screen sync of a new game's intro (lib/screen.lua), with a `k` on "ta"; tb: a box pressed; te: a shared scene ended; td: what a seat of three back from a cut is told
--   gf                   a delivery for both players (lib/gifts.lua); rd: the story digest {h, p}; sd: the joint save counter
--   ru ro rt             the host's shared rules, its own-randomizer mode bits and seed, and its randomizer flags and trainer id
--   rq ra                a change of a shared setting asked of the host, and its answer
--   ck                   the partner's checkpoint label, applied once both games hold it
--   kl kp kq ky kg kn kd kw kz kx ku joint checkpoints (coop/checkpoint.lua)
--   kv kk                the proof that a partner is the one of a saved pair, and the pair's secret (coop/pairproof.lua)
--   sc sk                the starter screen's pick and the exclusive-pick claims
--   zq zr zg zx zn zu zb the story lock-step: shared scene k asked, answered, started, ended, and the rollback
--   zo                   the sender's copy of shared scene k is over: it will not go back to before it
--   iv iy ix sf sf_no    story invitations and the follow crossings through a story warp (coop/leash.lua)
--   lf                   the floor picked in a lift (coop/leash.lua)
--   nm ns nt ne sy fq tw tx    the NPC sync: states, services, obstacles, trainers and their exclaim (lib/npcs.lua)
--   xw px qs ac cl dx    extras: partner status, pair statistics, quick signals, the achievements' clean/assisted bit, challenge
--                        records (fallen areas and owned species) and the Pokedex "seen"
--   ff                   the sender's chosen fast-forward factor (k, and kx for one above 4)
--   bb bi ov bz bs rm    battle presence, the reserve's own view (ov), bubbles (bz) and the summary of a watched solo battle (bs)
--   wv wo                the watcher asks to see the fighter's screen, and the answer (lib/coop_watch.lua)
--   rf bc bk bw          the trio reserve's commands (lib/reserve.lua)
--   joined peer_joined peer_left promoted pong error trio    the relay's own messages
-- Short keys inside a message (for example `h`, `p`, `k`, `l`, `sid`) are defined next to the code that reads them. Type letters and
-- keys are part of the wire format of released builds and are never renamed.
local trade = require("lib.trade")


-- messages that come from the partner (the server only relays them): any of them says they are still there
local FROM_PEER = { pos = true, flags = true, state = true, pb = true, pb_ok = true, pb_no = true, vl = true, ps = true,
  pm = true, iu = true, pk = true, pc = true, lq = true, la = true, cs = true, ct = true, gf = true, ru = true, sc = true,
  hi = true, sd = true, ck = true, rq = true, ra = true, tm = true, ta = true, ts = true, th = true, ig = true,
  rd = true, iv = true, ix = true, iy = true, sf = true, sf_no = true, lf = true, zq = true, zr = true, zg = true, zx = true, zn = true,
  zu = true, zo = true, sk = true, dx = true, cl = true, xw = true, px = true, qs = true, ac = true,
  ff = true,
  nm = true, ns = true, nt = true, ne = true, sy = true, fq = true, bb = true, rm = true,
  rf = true, bc = true, bk = true, bw = true, bi = true, ov = true, bz = true, bs = true, wv = true, wo = true,
  cg = true, -- the cage match (lib/coop/cage.lua)
  away = true } -- the reserve's commands (lib/coop_reserve.lua)
for t in pairs(trade.TYPES) do FROM_PEER[t] = true end
-- joint checkpoints (Coop:_cp_on_msg)
local CP_TYPES = { kl = true, kp = true, kq = true, ky = true, kg = true, kn = true, kd = true, kw = true, kz = true, kx = true, ku = true, kr = true, kv = true,
  kk = true }
-- the messages that carry the sender's build and ROM (Coop:_peer_ident). With another ROM nothing else of the partner's
-- is taken; with another build the pair plays on with checkpoints off.
local IDENT = { hi = true, kl = true, kp = true, kn = true }
for t in pairs(CP_TYPES) do FROM_PEER[t] = true end
-- while a load is under way, what still gets through from the partner's game before its first "hi" after the load (anything
-- else came from the game that is being replaced)
local CP_THROUGH = { hi = true, pk = true, pos = true, ts = true, ru = true, ck = true, rd = true }
-- the host's own-randomizer state (Coop:_own_rnd_tick), a setting like "ru"; no other game sends it
FROM_PEER.ro, CP_THROUGH.ro = true, true
-- the host's own-randomizer flags and trainer ID (Coop:_own_tid_tick), a setting like "ru"; no other game sends it
FROM_PEER.rt, CP_THROUGH.rt = true, true
-- the sender's fast-forward factor, a setting too: it may arrive before the new game's "hi"
CP_THROUGH.ff = true
-- what a duo takes without the partner checks (the scene barrier's presses and ends) but a trio needs the seat of
local TRIO_SEAT = { tb = true, te = true, td = true }
return {
  FROM_PEER = FROM_PEER,
  CP_TYPES = CP_TYPES,
  IDENT = IDENT,
  CP_THROUGH = CP_THROUGH,
  TRIO_SEAT = TRIO_SEAT,
}
