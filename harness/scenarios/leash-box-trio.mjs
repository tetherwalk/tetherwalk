// SPDX-License-Identifier: GPL-3.0-or-later

// leash-box-trio: a trio. Each partner is checked against player 1, not against each other: C at the edge
// of the box is held, while B, far from C (past any radius), may step toward player 1 and away from C.
import { Duo } from '../lib/duo.mjs';
import { posStr, pos } from '../lib/game.mjs';
import { DIR, BACK, at, find, gather, leashOn, once, gap, hits, trioStart } from './leash-radius-stop.mjs';
import { N, LIM, boxOn, findLine, offset, vec } from './leash-box-shape.mjs';

export const title = 'OV5: the box leash in a trio: each partner is checked against player 1, not against each other';

export default async function (t, states) {
  const d = await trioStart(states.littleroot);
  try {
    await d.connectRoom();
    const line = await findLine(d.A);
    if (!t.check('a straight corridor of 7 or 8 tiles on the home town', line, posStr(await pos(d.A)))) return;
    const g = line.g, lim = LIM(g);
    t.note(`corridor from (${line.x},${line.y}) going ${DIR[g]}; the box reaches ${lim} tiles`);
    await gather(d, [[d.A, line], [d.B, at(line, g, 2)], [d.C, at(line, g, lim)]]);
    const show = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}, C ${posStr(await pos(d.C))}; B ${await offset(d.A, d.B)}, C ${await offset(d.A, d.C)}, B-C gap ${await gap(d.B, d.C)}`;
    await leashOn(d, N);
    await boxOn(d);
    t.check('B and C are further apart than N (where the box is wide enough), both inside the box of A', lim < 5 || (await gap(d.B, d.C)) > N, await show());
    const hc = await hits(d.C);
    const out = await once(d, d.C, g);
    t.check('C, at the edge of the box, cannot step out', !out.moved && (await hits(d.C)) > hc, await show());
    const mid = await once(d, d.B, BACK[g]);
    t.check('B steps toward A, away from C (past N from C where the box is wide: the radius would refuse)', mid.moved && (await offset(d.A, d.B)) === vec(g, 1), await show());
    const inC = await once(d, d.C, BACK[g]);
    t.check('C steps back in', inC.moved && (await offset(d.A, d.C)) === vec(g, lim - 1), await show());
    const outC = await once(d, d.C, g);
    t.check('and out to the edge again, but no further', outC.moved && (await offset(d.A, d.C)) === vec(g, lim) && !(await once(d, d.C, g)).moved, await show());
  } finally { await d.close(); }
}
