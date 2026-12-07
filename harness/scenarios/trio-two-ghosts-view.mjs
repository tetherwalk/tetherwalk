// SPDX-License-Identifier: GPL-3.0-or-later

// trio-two-ghosts-view: the trio's two ghosts. Three hosts in one trio room on a
// connected map edge (the place leash-map-connection finds), in single file: A on the edge row, B one tile behind, C two. Each game must draw both
// others (the first ghost, local id 0xF1, and the second, 0xF2), each on its player's tile. A walks 2 tiles across the seam and
// back: on every frame each game holds both ghosts, at most GAP tiles behind their players (B's and C's ghost of A on the map
// laid beside theirs), and on the tiles at the end. C then steps back and forward (C is the second ghost in A's and B's games,
// peers.ghost_slot). Each walking ghost replays its player's steps (A's through the slot GQ1, C's through GQ2), with no WARP.
import { posStr } from '../lib/game.mjs';
import { DIR, BACK, at, pick, onPlace, gather } from './leash-radius-stop.mjs';
import { NET_SLACK } from '../lib/duo.mjs';
import { GAP, frame, leg, sum, fmt, settled, countCmds, cmds, cmdStr, where, walked } from './ghost-across-map-connection.mjs';

export const title = 'OV2: the trio\'s two ghosts drawn in each game, across a map connection too';

export default async function (t, states) {
  const spot = await pick(states, 'edge');
  if (!t.check('a connected map edge with plain floor on both sides, on this ROM', spot, Object.keys(states).join(' '))) return;
  const { spot: e, state, warp, wild } = spot;
  const g = e.g;
  t.note(`${state}${warp ? ` -> warp ${warp.group}:${warp.map}` : ''}${wild ? ' (tall grass)' : ''}: edge (${e.x},${e.y}) going ${DIR[g]}`);
  const d = await onPlace(states, spot, { trio: true });
  try {
    await gather(d, [[d.A, e], [d.B, at(e, BACK[g], 1)], [d.C, at(e, BACK[g], 2)]], { wild });
    const ok = (await settled(d)) >= 0;
    const f0 = await frame(d);
    t.check('each game draws both others, each on its tile', ok, Object.entries(f0).map(([n, x]) => `${n}: ${x.view.ghosts.length} ghosts, worst ${x.worst}`).join('; '));
    d.chunk = 1;
    for (const x of d.all) await countCmds(x);
    const debug = !!process.env.GHOST_ACROSS_MAP_CONNECTION_DEBUG;
    let out = 2; // the tiles A walked out, walked back the same (ghost-across-map-connection.mjs walked)
    for (const [what, dir] of [['A crosses the seam (B and C stay behind)', g], ['A crosses back', BACK[g]]]) {
      const p0 = await where(d.A);
      const s = sum(await leg(d, d.A, dir, dir === g ? 2 : out, { debug }));
      const p1 = await where(d.A);
      if (dir === g) out = Math.max(2, await walked(d.A, p0));
      t.check(`${what}: both ghosts drawn in every game on every frame, at most ${GAP} tile behind, on the tiles at the end`,
        (p0.group !== p1.group || p0.map !== p1.map) && s.lost === 0 && s.gap <= GAP && s.end === 0, `A ${posStr(p0)} -> ${posStr(p1)}; ${fmt(s)}`);
    }
    // C (the second ghost in A's and B's games: peers.ghost_slot) steps back and forward again
    for (const dir of [BACK[g], g]) {
      const s = sum(await leg(d, d.C, dir, 1, { debug }));
      t.check(`C steps ${DIR[dir]}: both ghosts drawn in every game on every frame, at most ${GAP} tile behind, on the tiles at the end`,
        s.lost === 0 && s.gap <= GAP && s.end === 0, fmt(s));
    }
    const c = {};
    for (const x of d.all) c[x.name] = await cmds(x);
    const made = Object.values(c).reduce((n, x) => n + x.spawn + x.remove + x.warp, 0);
    // A walks at least 4 tiles; with a simulated network a step that arrives while the ghost is off its start tile is skipped (the
    // plan walks the ghost there instead: lib/partner.lua replay), so one may be missing from the count
    const most = 4 - (NET_SLACK ? 1 : 0);
    t.check('each ghost walks its player\'s steps (A\'s on the first slot GQ1, C\'s on the second GQ2), none removed, spawned again or warped',
      made === 0 && c.B.gq1 >= most && c.C.gq1 >= most && c.A.gq2 >= 2 && c.B.gq2 >= 2, Object.entries(c).map(([n, x]) => `${n}: ${cmdStr(x)}`).join('; '));
  } finally { await d.close(); }
}
