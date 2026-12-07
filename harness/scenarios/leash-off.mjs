// SPDX-License-Identifier: GPL-3.0-or-later

// leash-off: the leash off is today's game. With leash_tiles at its default 0 nobody is ever held, the mask stays
// empty on both players and nothing is counted; switched on and then off again, the walk is free again.
import { Duo } from '../lib/duo.mjs';
import { posStr, pos } from '../lib/game.mjs';
import { DIR, at, find, gather, leashOn, once, gap, hits } from './leash-radius-stop.mjs';

export const title = 'L1: the leash off (leash_tiles 0, the default) changes nothing';

const N = 3;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const rule = await Promise.all(d.all.map((e) => e.lua('return tostring(coop.client:_rules().leash_tiles)')));
    t.check('leash_tiles is 0 by default on both players', rule.every((r) => r === '0'), rule.join(' '));
    const line = await find(d.A, 'line', 9); // B at L, A at L+1 and out to L+7
    if (!t.check('a straight corridor of 9 tiles on the home town', line, posStr(await pos(d.A)))) return;
    const g = line.g;
    t.note(`corridor from (${line.x},${line.y}) going ${DIR[g]}`);
    await gather(d, [[d.A, at(line, g, 1)], [d.B, line]]);
    const show = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}, gap ${await gap(d.A, d.B)}`;
    const masks = async () => (await Promise.all(d.all.map((e) => e.lua('return tostring(coop.client.leash_off)')))).map(Number);
    let free = true;
    for (let i = 0; i < N + 1; i++) free = (await once(d, d.A, g)).moved && free;
    t.check(`off: A walks out past N to ${N + 2} tiles, every step taken`, free && (await gap(d.A, d.B)) === N + 2, await show());
    t.check('off: nothing counted and no mask on either player', (await hits(d.A)) === 0 && (await hits(d.B)) === 0 && (await masks()).every((m) => m === 0),
      `hits ${await hits(d.A)}/${await hits(d.B)}, masks ${(await masks()).join('/')}`);
    // on: the stretched leash holds A; off again: A walks on
    await leashOn(d, N);
    const out = await once(d, d.A, g);
    t.check(`on at N = ${N}: the next step out is refused`, !out.moved && (await hits(d.A)) > 0, await show());
    await leashOn(d, 0);
    const h = await hits(d.A);
    let free2 = true;
    for (let i = 0; i < 2; i++) free2 = (await once(d, d.A, g)).moved && free2;
    t.check('off again: A walks two more tiles, nothing more counted', free2 && (await gap(d.A, d.B)) === N + 4 && (await hits(d.A)) === h, `${await show()}, hits ${await hits(d.A)}`);
    t.check('off again: both masks empty', (await masks()).every((m) => m === 0), (await masks()).join('/'));
  } finally { await d.close(); }
}
