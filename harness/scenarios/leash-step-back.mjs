// SPDX-License-Identifier: GPL-3.0-or-later

// leash-step-back: the step back is always allowed. A stretched leash (A walked out with the leash off, as lag or a
// forced slide would leave it) never freezes anybody: A cannot stretch it further but can come back, one tile at a time, and
// the partner at N can step toward A but not away.
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { posStr, pos } from '../lib/game.mjs';
import { DIR, BACK, at, find, gather, leashOn, hold, once, gap, hits } from './leash-radius-stop.mjs';

export const title = 'L1: the leash: a stretched leash shrinks, the step back is allowed, the partner at N cannot step away';

const N = 3;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const line = await find(d.A, 'line', N + 7); // L .. L+N+6: B at S = L+2, room for B to step back twice and for A to go N+2 out
    if (!t.check(`a straight corridor of ${N + 7} tiles on the home town`, line, posStr(await pos(d.A)))) return;
    const g = line.g, s = at(line, g, 2);
    t.note(`corridor from (${line.x},${line.y}) going ${DIR[g]}, B at (${s.x},${s.y})`);
    await gather(d, [[d.A, at(s, g, 1)], [d.B, s]]);
    const show = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}, gap ${await gap(d.A, d.B)}`;

    // the leash off: A walks out to N+2 (today's game)
    for (let i = 0; i < N + 1; i++) await once(d, d.A, g);
    t.check(`leash off: A walks out to N+2 = ${N + 2}`, (await gap(d.A, d.B)) === N + 2, await show());

    await leashOn(d, N);
    const h0 = await hits(d.A);
    await hold(d, d.A, g, 2);
    t.check('stretched: A cannot go further out', (await gap(d.A, d.B)) === N + 2 && (await hits(d.A)) > h0, `${await show()}, hits ${await hits(d.A)}`);
    const back1 = await once(d, d.A, BACK[g]);
    t.check('stretched: the step back toward B is allowed (N+1)', back1.moved && (await gap(d.A, d.B)) === N + 1, await show());
    const back2 = await once(d, d.A, BACK[g]);
    t.check('and the next one (back at N)', back2.moved && (await gap(d.A, d.B)) === N, await show());
    const out = await once(d, d.A, g);
    t.check('at N, the step out again is refused', !out.moved && (await gap(d.A, d.B)) === N, await show());

    // B at N from A: away refused, toward allowed
    const hb = await hits(d.B);
    const away = await once(d, d.B, BACK[g]);
    t.check('B at N from A cannot step away', !away.moved && (await hits(d.B)) > hb, `${await show()}, B hits ${await hits(d.B)}`);
    const toward = await once(d, d.B, g);
    t.check('B steps toward A (N-1)', toward.moved && (await gap(d.A, d.B)) === N - 1, await show());
    const away2 = await once(d, d.B, BACK[g]);
    t.check('and back again to N', away2.moved && (await gap(d.A, d.B)) === N, await show());
    const away3 = await once(d, d.B, BACK[g]);
    t.check('but not one more', !away3.moved && (await gap(d.A, d.B)) === N, await show());
    const mask = Number(await d.A.lua('return tostring(coop.client.leash_off)'));
    t.check('at N, A\'s mask holds the step out only (sideways keeps the Chebyshev distance, back shrinks it)', mask === KEY[DIR[g]], `mask ${mask}`);
  } finally { await d.close(); }
}
