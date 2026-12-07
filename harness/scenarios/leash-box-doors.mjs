// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { pos, posStr } from '../lib/game.mjs';
import { atDoor, holdUntilMap, together, same, trail, TRAIL } from './leash-doors.mjs';
import { boxOn } from './leash-box-shape.mjs';

export const title = 'OV5: an ordinary door with the box leash takes the partner along (the L2 path)';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const b = await atDoor(d);
    await boxOn(d);
    t.check('the box shape is on in both games', (await d.A.lua('return tostring(coop.client:_rules().leash_shape)')) === 'box' && (await d.B.lua('return tostring(coop.client:_rules().leash_shape)')) === 'box');
    t.note(`B at (${b.x},${b.y})`);
    const la = d.A.logs.length, lb = d.B.logs.length;
    const out = await pos(d.A);
    t.check('A walks through the door', await holdUntilMap(d, d.A, 'UP'), posStr(await pos(d.A)));
    const inside = await pos(d.A);
    const f = await together(d);
    const [pa, pb] = [await pos(d.A), await pos(d.B)];
    const story = d.A.hasLog(/story follow: crossing/, la);
    if (story) t.note('the door is a story warp on this ROM: the story follow took it');
    t.check('A\'s game sent a leash crossing', story || d.A.hasLog(/leash: crossing to/, la), trail(d.A, la));
    t.check('B\'s game took B along through the same door', f >= 0 && same(pa, pb) && same(pa, inside) && !same(pb, out),
      `after ${f} frames: A ${posStr(pa)}, B ${posStr(pb)}; B: ${trail(d.B, lb)}`);
    if (!story) t.check('A arrived first and waited held for B, then went free', d.A.hasLog(/leash: arrived first/, la) && d.A.hasLog(/leash: the partner arrived/, la), trail(d.A, la));
    void TRAIL;
  } finally { await d.close(); }
}
