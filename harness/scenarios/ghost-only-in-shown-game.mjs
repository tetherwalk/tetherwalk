// SPDX-License-Identifier: GPL-3.0-or-later

// ghost-only-in-shown-game: ghosts only in the shown game. coop.shown(false) (what the
// shell calls when a seat's game is not on screen) makes that game draw no ghost: the live one goes and none is spawned, so there
// is no phantom block. A and B stand on a straight line of plain floor, A at the far end:
//   (1) both games draw their ghost of the other (the default is shown)
//   (2) control: B walks toward A with its ghost of A drawn: the ghost's tile blocks it, B stops short of A's tile
//   (3) B's game hidden: B holds no ghost within a few frames and keeps none for a second while A walks about; A's game still draws its own
//   (4) hidden, B walks onto A's tile: nothing blocks it (the phantom block is gone)
//   (5) shown again (B stepped back off A's tile): B's ghost of A is back, exactly on A's tile; A's ghost of B too
import { pos, posStr } from '../lib/game.mjs';
import { onPlace, pick, gather, once, at, BACK, DIR } from './leash-radius-stop.mjs';
import { frame, settled, view } from './ghost-across-map-connection.mjs';

export const title = 'OV3: a game that is not shown draws no ghosts (no phantom block); shown again, they are back on the partner\'s tile';

// B walks toward A one step at a time (a turn on the spot is not a step), 3 tries (the run's length); returns where it ends
const approach = async (d, g) => { let p; for (let i = 0; i < 3; i++) { const r = await once(d, d.B, g); p = r.p; if (!r.moved) break; } return p; };
const ghosts = async (e) => (await view(e, [])).ghosts.length;

export default async function (t, states) {
  const spot = await pick(states, 'line', 4);
  if (!t.check('a straight run of 4 plain floor tiles on this ROM', spot, Object.keys(states).join(' '))) return;
  const { spot: s, wild } = spot;
  const g = s.g;
  t.note(`${spot.state}: run from (${s.x},${s.y}) going ${DIR[g]}`);
  const d = await onPlace(states, spot);
  try {
    const far = at(s, g, 3);
    await gather(d, [[d.A, far], [d.B, s]], { wild });
    const ok1 = await settled(d);
    t.check('(1) shown by default: each game draws its ghost on the other\'s tile', ok1 >= 0, JSON.stringify(await frame(d)));

    const pA = await pos(d.A);
    const p1 = await approach(d, g);
    t.check('(2) control, ghost drawn: B is stopped short of A\'s tile by the ghost', !(p1.x === pA.x && p1.y === pA.y), `A ${posStr(pA)}, B ${posStr(p1)}`);
    for (let i = 0; i < 2; i++) await once(d, d.B, BACK[g]); // off the ghost's side, a step back
    await d.step(30);

    await d.B.lua('coop.shown(false); return "ok"');
    let seen = 0, k = 0;
    for (; k < 60; k += 6) { await d.step(6); seen = await ghosts(d.B); if (seen === 0) break; }
    let stale = 0;
    for (let i = 0; i < 60; i += 6) { await d.step(6); stale += await ghosts(d.B); }
    t.check('(3) B hidden: no ghost object in B\'s game, and none spawned for a second', seen === 0 && stale === 0 && (await ghosts(d.A)) === 1,
      `gone after ${k} frames; later ${stale}; A holds ${await ghosts(d.A)}`);

    const p2 = await approach(d, g);
    const pA2 = await pos(d.A);
    t.check('(4) hidden, B walks onto A\'s tile: nothing blocks it', p2.x === pA2.x && p2.y === pA2.y && (await ghosts(d.B)) === 0, `A ${posStr(pA2)}, B ${posStr(p2)}`);

    await once(d, d.B, BACK[g]);
    await d.B.lua('coop.shown(true); return "ok"');
    const ok5 = await settled(d, 400);
    t.check('(5) shown again: B\'s ghost of A is back on A\'s tile (and A\'s of B)', ok5 >= 0 && (await ghosts(d.B)) === 1, JSON.stringify(await frame(d)));
  } finally { await d.close(); }
}
