// SPDX-License-Identifier: GPL-3.0-or-later

// ghost-catch-up-after-stall: the ghost catches up after a network stall. On the home
// town A walks its longest free line there and back without stopping while what A sends is held for STALL frames (the simulated
// network's blackhole on A's way up, then healed: the held messages arrive at once). B's ghost of A falls behind by the stall's
// steps; with the catch-up (lib/partner.lua catch_up: a step with others queued behind it goes faster) the gap must be back to
// at most GAP tiles before A stops. The same walk with the catch-up off (CATCHUP_DELAY out of reach) is printed beside it: there
// the ghost keeps the stall's delay until A stops. The Duo advances one frame at a time; GHOST_ACROSS_MAP_CONNECTION_DEBUG=1 prints every frame.
import { KEY } from '../lib/emu.mjs';
import { A as SYM } from '../lib/addr.mjs';
import { holdFrames } from '../lib/game.mjs';
import { onPlace } from './leash-radius-stop.mjs';
import { netConfig } from '../lib/netsim.mjs';
import { GAP, frame } from './ghost-across-map-connection.mjs';

export const title = 'OV2: the ghost catches up after a network stall';

const STALL = 48; // frames A's messages are held (3 steps of a walk)
// the ghost's normal lag behind A, in frames: ghost-mirrors-partner's 3, plus a simulated network's delay and jitter (not its random stall, which
// NET_SLACK adds: 400 ms would hide most of this scenario's own stall)
const NET = netConfig(process.env);
const LAG = 3 + (NET ? Math.ceil((NET.delay + NET.jitter) * 60 / 1000) : 0);
const DIRS = [['DOWN', 0, 1], ['UP', 0, -1], ['LEFT', -1, 0], ['RIGHT', 1, 0]];
const OPP = { DOWN: 'UP', UP: 'DOWN', LEFT: 'RIGHT', RIGHT: 'LEFT' };

// the longest free line from A's tile (inside the map, the live grid's collision): [dir name, tiles] (as ghost-mirrors-partner)
async function freeLine(d) {
  const s = await d.A.lua(`local f = require("lib.follow"); local s = coop.client.save; local p = s:object(s:player_object_id())
    local out = {}
    for _, v in ipairs({ { 0, 1 }, { 0, -1 }, { -1, 0 }, { 1, 0 } }) do
      local n = 0
      while n < 8 and f.in_map(s.mem, ${SYM.gMapHeader}, p.x + v[1] * (n + 1), p.y + v[2] * (n + 1))
        and f.walkable(s.mem, p.x + v[1] * (n + 1), p.y + v[2] * (n + 1)) do n = n + 1 end
      out[#out + 1] = n
    end
    return table.concat(out, ",")`);
  const n = s.split(',').map(Number);
  let best = 0;
  for (let i = 1; i < 4; i++) if (n[i] > n[best]) best = i;
  return [DIRS[best][0], n[best]];
}

// A walks `tiles` along dir and back with no stop; A's way up held from frame `from` for STALL frames. Returns { heal, stop, close,
// worst }: the frame the stall ends, the frame A's tile last changes, the first frame after the heal from which B's ghost stays at
// most GAP tiles from A's tile LAG frames before (-1: never), the largest such gap after the heal
async function walk(d, dir, tiles, debug) {
  const h = holdFrames(tiles), from = 16, heal = from + STALL, frames = 2 * h + 90;
  const seen = [], places = [];
  for (let i = 0; i < frames; i++) {
    const k = i < h ? KEY[dir] : i < 2 * h ? KEY[OPP[dir]] : 0;
    await d.A.keys(k);
    if (i === from) d.net.blackhole(d.A, 'up');
    if (i === heal) d.net.heal(d.A, 'up');
    await d.step(1);
    const f = await frame(d);
    seen.push({ ghost: f.B.view.ghosts[0], want: f.B.view.want[0] });
    places.push(`${f.A.me.x},${f.A.me.y}`);
    const qs = debug ? await d.B.lua('local c = coop.client; local o = {} for _, s in ipairs(c.steps or {}) do o[#o + 1] = s.x .. ":" .. s.act end return "GQ1 " .. c.box:u8("GQ1") .. " q " .. table.concat(o, " ")') : '';
    if (debug) console.log(`    f${i} ${qs} A ${places.at(-1)} B's ghost of A ${f.B.view.ghosts.map((t) => `${t.x},${t.y}`).join(' ')} want ${f.B.view.want.map((t) => `${t.x},${t.y}`).join(' ')}${i >= from && i < heal ? ' (held)' : ''}`);
  }
  await d.A.keys(0);
  let stop = 0;
  for (let i = 1; i < places.length; i++) if (places[i] !== places[i - 1]) stop = i;
  // the gap to A's tile LAG frames before (the ghost's normal lag: ghost-mirrors-partner), so that only the stall's delay counts
  const gaps = seen.map((x, i) => {
    const w = seen[Math.max(0, i - LAG)].want;
    return x.ghost && w ? Math.abs(x.ghost.x - w.x) + Math.abs(x.ghost.y - w.y) : Infinity;
  });
  let close = -1;
  for (let i = gaps.length - 1; i >= heal; i--) { if (gaps[i] > GAP) break; close = i; }
  return { heal, stop, close, worst: Math.max(...gaps.slice(heal)) };
}
const fmt = (w) => `held frames ${w.heal - STALL}-${w.heal}, gap after it at most ${w.worst}, back to ${GAP} or less at frame ${w.close} (${w.close < 0 ? 'never' : `${w.close - w.heal} after the heal`}), A stops at frame ${w.stop}`;

export default async function (t, states) {
  const d = await onPlace(states, { state: 'littleroot' });
  try {
    await d.step(120);
    const [dir, n] = await freeLine(d);
    await d.walk(d.B, OPP[dir], 1); // B off A's line
    await d.step(60);
    const tiles = Math.min(n, 6);
    t.note(`A's line: ${tiles} tiles ${dir} and back`);
    if (!t.check('a free line of 4 tiles or more', tiles >= 4, `${tiles}`)) return;
    d.chunk = 1;
    const debug = !!process.env.GHOST_ACROSS_MAP_CONNECTION_DEBUG;
    const on = await walk(d, dir, tiles, debug);
    t.check(`with the catch-up the gap is back to ${GAP} tile or less before A stops`, on.close >= 0 && on.close < on.stop, fmt(on));
    await d.step(60);
    const was = await d.B.lua('return tostring(require("lib.partner").CATCHUP_DELAY)');
    await d.B.lua('require("lib.partner").CATCHUP_DELAY = 1000000; return "ok"');
    const off = await walk(d, dir, tiles, debug);
    await d.B.lua(`require("lib.partner").CATCHUP_DELAY = ${was}; return "ok"`);
    t.note(`the same walk with the catch-up off: ${fmt(off)}`);
  } finally { await d.close(); }
}
