// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { pos, posStr, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { freeNow } from './leash-radius-stop.mjs';
import { atDoor, holdUntilMap, same } from './leash-doors.mjs';
import { benchWarp } from './leash-map-change-no-warp.mjs';

export const title = 'L2: with the leash off a door and a Fly take nobody along (as before)';

const leashLines = (e, from) => e.logsSince(from).filter((l) => /^leash:/.test(l));

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await atDoor(d, 0);
    t.check('the leash is off', (await d.B.lua('return tostring(coop.client:_rules().leash_tiles)')) === '0');
    const la = d.A.logs.length, lb = d.B.logs.length;
    const out = await pos(d.B);
    t.check('A walks through the door', await holdUntilMap(d, d.A, 'UP'), posStr(await pos(d.A)));
    const free = await d.until(async () => (await inOverworld(d.A)) && (await freeNow(d.A)), { max: 300 });
    await d.step(240);
    const pb = await pos(d.B);
    t.check('B is not taken along and A is free inside (no wait)', free >= 0 && same(pb, out) && pb.x === out.x && pb.y === out.y
      && (await d.A.lua('return tostring(coop.client.wait)')) === 'nil', `A ${posStr(await pos(d.A))} free after ${free}; B ${posStr(pb)}`);
    const G = PLACE.grass;
    await benchWarp(d.A, G.group, G.map, G.x, G.y);
    await d.until(async () => (await pos(d.A))?.map === G.map && (await pos(d.A))?.group === G.group, { max: 600 });
    await d.step(240);
    const pb2 = await pos(d.B);
    t.check('a Fly takes nobody along either', same(pb2, out) && pb2.x === out.x && pb2.y === out.y, `A ${posStr(await pos(d.A))}, B ${posStr(pb2)}`);
    t.check('no leash line in either game', leashLines(d.A, la).length === 0 && leashLines(d.B, lb).length === 0,
      [...leashLines(d.A, la), ...leashLines(d.B, lb)].join(' | '));
  } finally { await d.close(); }
}
