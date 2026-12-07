// SPDX-License-Identifier: GPL-3.0-or-later

// leash-doors-trio: nobody more than N tiles from anybody, the trio included. Three in one room on the home town, B and C
// beside the house door: A takes the door, both others' games follow through it (the crossing names their seats), and A waits held
// inside until both arrived. Then C takes the exit mat: A and B are taken out with it.
import { pos, posStr } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { trioStart, travel, leashOn, freeNow, install } from './leash-radius-stop.mjs';
import { holdUntilMap, exitMat, toMat, same, trail, N } from './leash-doors.mjs';

export const title = 'L2: a trio: a door takes both others along, and the one who went first waits for both';

const BESIDE = [[-2, 1], [2, 1], [-1, 2], [1, 2], [0, 2], [-2, 2], [2, 2], [-3, 1], [3, 1], [0, 3]];

async function allIn(d, max = 1500) {
  return d.until(async () => {
    const ps = await Promise.all(d.all.map(pos));
    if (!ps.every((p) => same(p, ps[0]))) return false;
    for (const e of d.all) if (!(await freeNow(e))) return false;
    return true;
  }, { max });
}

export default async function (t, states) {
  const d = await trioStart(states.littleroot);
  try {
    await d.connectRoom();
    await install(...d.all);
    const [x, y] = PLACE.door;
    const taken = [];
    for (const e of [d.B, d.C]) {
      let ok = false;
      for (const [dx, dy] of BESIDE) {
        if (taken.includes(`${dx},${dy}`)) continue;
        if (await travel(d, e, x + dx, y + dy, { max: 60 })) { taken.push(`${dx},${dy}`); ok = true; break; }
      }
      if (!ok) throw new Error(`${e.name} finds no tile beside the door: at ${posStr(await pos(e))}`);
    }
    if (!(await travel(d, d.A, x, y))) throw new Error(`A cannot reach the door front: at ${posStr(await pos(d.A))}`);
    await leashOn(d, N);
    t.note(`B and C at offsets ${taken.join(' and ')} of the door front (${x},${y})`);
    const l = d.all.map((e) => e.logs.length);
    t.check('A walks through the door', await holdUntilMap(d, d.A, 'UP'), posStr(await pos(d.A)));
    const house = await pos(d.A);
    const f = await allIn(d);
    const ps = await Promise.all(d.all.map(pos));
    t.check('both others\' games followed through the door; A waited for both', f >= 0 && ps.every((p) => same(p, house))
      && d.A.hasLog(/leash: arrived first/, l[0]) && d.A.hasLog(/leash: the partner arrived/, l[0])
      && d.B.hasLog(/leash: following the partner to/, l[1]) && d.C.hasLog(/leash: following the partner to/, l[2]),
      `after ${f} frames: ${ps.map(posStr).join(', ')}; A: ${trail(d.A, l[0])}; B: ${trail(d.B, l[1])}; C: ${trail(d.C, l[2])}`);

    const mat = await exitMat(d.C);
    if (!t.check('the house has an exit mat', mat)) return;
    if (!(await toMat(d, d.C, mat))) { t.check('C reaches the exit mat', false, posStr(await pos(d.C))); return; }
    const l2 = d.all.map((e) => e.logs.length);
    t.check('C leaves by the mat', await holdUntilMap(d, d.C, mat.key), posStr(await pos(d.C)));
    const out = await pos(d.C);
    const f2 = await allIn(d);
    const qs = await Promise.all(d.all.map(pos));
    t.check('C\'s crossing took A and B out too', f2 >= 0 && qs.every((p) => same(p, out)) && d.C.hasLog(/leash: crossing to/, l2[2]),
      `after ${f2} frames: ${qs.map(posStr).join(', ')}; A: ${trail(d.A, l2[0])}; B: ${trail(d.B, l2[1])}; C: ${trail(d.C, l2[2])}`);
  } finally { await d.close(); }
}
