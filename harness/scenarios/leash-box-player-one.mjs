// SPDX-License-Identifier: GPL-3.0-or-later

// leash-box-player-one: player 1's own steps move the box, so player 1 is held too when a partner is at the
// trailing edge; the partner stepping up releases it.
import { Duo } from '../lib/duo.mjs';
import { posStr, pos } from '../lib/game.mjs';
import { DIR, BACK, at, find, gather, leashOn, hold, once, hits } from './leash-radius-stop.mjs';
import { N, LIM, boxOn, findLine, offset, vec } from './leash-box-shape.mjs';

export const title = 'OV5: the box leash holds player 1 when a partner is at the trailing edge of the box';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const line = await findLine(d.A);
    if (!t.check('a straight corridor of 7 or 8 tiles on the home town', line, posStr(await pos(d.A)))) return;
    const g = line.g, lim = LIM(BACK[g]); // the trailing side's reach
    t.note(`corridor from (${line.x},${line.y}) going ${DIR[g]}; the box reaches ${lim} tiles behind A`);
    // B behind at the corridor's start, A one tile ahead, A walks away
    await gather(d, [[d.B, line], [d.A, at(line, g, 1)]]);
    const show = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}, B is at ${await offset(d.A, d.B)}`;
    await leashOn(d, N);
    await boxOn(d);
    const h0 = await hits(d.A);
    await hold(d, d.A, g, 8);
    t.check(`A (player 1) walks on and is held when B reaches the trailing edge (B at ${vec(g, -lim)})`, (await offset(d.A, d.B)) === vec(g, -lim), await show());
    t.check('the leash refused A\'s press', (await hits(d.A)) > h0, `hits ${await hits(d.A)}`);
    const out = await once(d, d.A, g);
    t.check('A cannot take one more step away', !out.moved, await show());
    const up = await once(d, d.B, g);
    t.check('B steps up toward A', up.moved && (await offset(d.A, d.B)) === vec(g, -(lim - 1)), await show());
    const free = await once(d, d.A, g);
    t.check('and A is released: one more step, held again', free.moved && (await offset(d.A, d.B)) === vec(g, -lim), await show());
  } finally { await d.close(); }
}
