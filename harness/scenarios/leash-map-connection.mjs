// SPDX-License-Identifier: GPL-3.0-or-later

// leash-map-connection: the leash measures across a map connection (Geo:rel, the maps laid side by side as the game lays
// them). A crosses the edge onto the connected map and stops N tiles from B, who stayed behind; B, on the other map from A,
// cannot step away from A either; A crosses back.
import { posStr, pos } from '../lib/game.mjs';
import { DIR, BACK, at, pick, onPlace, gather, leashOn, hold, once, gap, hits } from './leash-radius-stop.mjs';

export const title = 'L1: the leash across a map connection';

const N = 2;

export default async function (t, states) {
  const where = await pick(states, 'edge');
  if (!t.check('a connected map edge with plain floor on both sides, on this ROM', where, Object.keys(states).join(' '))) return;
  const { spot: e, state, warp, wild } = where;
  const g = e.g;
  t.note(`${state}${warp ? ` -> warp ${warp.group}:${warp.map}` : ''}${wild ? ' (tall grass)' : ''}: edge (${e.x},${e.y}) going ${DIR[g]}`);
  const d = await onPlace(states, where);
  try {
    // A on the edge row, B one tile inside
    await gather(d, [[d.A, e], [d.B, at(e, BACK[g], 1)]], { wild });
    const home = await pos(d.B);
    const show = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}, gap ${await gap(d.A, d.B)}`;
    await leashOn(d, N);
    const h0 = await hits(d.A);
    const p = await hold(d, d.A, g, N + 3);
    t.check('A crossed onto the connected map', p.group !== home.group || p.map !== home.map, await show());
    t.check(`A stops at exactly N = ${N} from B, measured across the connection`, (await gap(d.A, d.B)) === N && (await gap(d.B, d.A)) === N, await show());
    t.check('the leash refused A\'s press there', (await hits(d.A)) > h0, `hits ${await hits(d.A)}`);
    const rel = await d.B.lua('local c = coop.client; local p = c.save:position(); local dx, dy = c.geo:rel(p, c.remote or p) return tostring(dx) .. "," .. tostring(dy)');
    t.check('B\'s game places A (its partner message) across the connection', rel !== 'nil,nil', `B sees A at offset ${rel}`);
    const hb = await hits(d.B);
    const away = await once(d, d.B, BACK[g]);
    t.check('B, on the other map, cannot step away from A', !away.moved && (await hits(d.B)) > hb, await show());
    const back = await once(d, d.A, BACK[g]);
    const q = await pos(d.A);
    t.check('A steps back across the edge onto B\'s map', back.moved && q.group === home.group && q.map === home.map && (await gap(d.A, d.B)) === N - 1, await show());
  } finally { await d.close(); }
}
