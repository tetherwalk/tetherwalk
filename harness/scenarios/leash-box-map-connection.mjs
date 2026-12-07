// SPDX-License-Identifier: GPL-3.0-or-later

// leash-box-map-connection: the box is measured across a map connection (Geo:rel). Player 1 crosses the edge with B one
// tile behind and is held when B reaches the trailing edge of the box; B (on the other map) is held at the box edge too.
import { posStr, pos } from '../lib/game.mjs';
import { DIR, BACK, at, pick, onPlace, gather, leashOn, hold, once, hits } from './leash-radius-stop.mjs';
import { N, LIM, boxOn, offset, vec } from './leash-box-shape.mjs';

export const title = 'OV5: the box leash across a map connection';

export default async function (t, states) {
  const where = await pick(states, 'edge');
  if (!t.check('a connected map edge with plain floor on both sides, on this ROM', where, Object.keys(states).join(' '))) return;
  const { spot: e, state, warp, wild } = where;
  const g = e.g, lim = LIM(g);
  t.note(`${state}${warp ? ` -> warp ${warp.group}:${warp.map}` : ''}${wild ? ' (tall grass)' : ''}: edge (${e.x},${e.y}) going ${DIR[g]}; the box reaches ${lim} tiles`);
  const d = await onPlace(states, where);
  try {
    await gather(d, [[d.A, e], [d.B, at(e, BACK[g], 1)]], { wild });
    const home = await pos(d.B);
    const show = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}, B is at ${await offset(d.A, d.B)}`;
    await leashOn(d, N);
    await boxOn(d);
    const h0 = await hits(d.A);
    const p = await hold(d, d.A, g, lim + 4);
    const off = (await offset(d.A, d.B)).split(',').map(Number);
    const ex = Math.max(0, Math.abs(off[0]) - 6) + Math.max(0, -3 - off[1], off[1] - 4);
    t.check('A crossed onto the connected map', p.group !== home.group || p.map !== home.map, await show());
    t.check('B stays inside the box, measured across the connection', off.length === 2 && !off.some(Number.isNaN) && ex === 0, await show());
    t.check('A went past N from B (the box, not the radius, holds it)', Math.max(Math.abs(off[0]), Math.abs(off[1])) > N, await show());
    t.check('the leash refused A\'s press', (await hits(d.A)) > h0, `hits ${await hits(d.A)}`);
    const hb = await hits(d.B);
    const away = await once(d, d.B, BACK[g]);
    t.check('B, on the other map, cannot step away from A', !away.moved && (await hits(d.B)) > hb, await show());
    const back = await once(d, d.A, BACK[g]);
    const q = await pos(d.A);
    t.check('A steps back toward B', back.moved, `${await show()} (${q.map})`);
  } finally { await d.close(); }
}
