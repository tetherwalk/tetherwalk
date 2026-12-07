// SPDX-License-Identifier: GPL-3.0-or-later

// leash-ledge-hop: a ledge hop is checked at its landing tile, two tiles on. A stands in front of a ledge with B one
// tile behind: at N = 2 a plain step there would end at 2 (allowed), but the hop lands at 3, so it is refused; at N = 3 the same
// hop is allowed and A lands two tiles on.
import { KEY } from '../lib/emu.mjs';
import { posStr, pos } from '../lib/game.mjs';
import { DIR, BACK, at, pick, onPlace, gather, leashOn, hold, gap, hits } from './leash-radius-stop.mjs';

export const title = 'L1: the leash checks a ledge hop at its landing tile';

export default async function (t, states) {
  const where = await pick(states, 'ledge');
  if (!t.check('a ledge with floor in front and behind, on this ROM', where, Object.keys(states).join(' '))) return;
  const { spot: l, state, warp, wild } = where;
  const g = l.g;
  t.note(`${state}${warp ? ` -> warp ${warp.group}:${warp.map}` : ''}${wild ? ' (tall grass)' : ''}: in front of the ledge at (${l.x},${l.y}) going ${DIR[g]}`);
  const d = await onPlace(states, where);
  try {
    await gather(d, [[d.B, at(l, BACK[g], 1)], [d.A, l]], { wild }); // B first: the tile behind may be reachable through the front one only
    const show = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}, gap ${await gap(d.A, d.B)}`;
    await leashOn(d, 2);
    const h0 = await hits(d.A);
    const p = await hold(d, d.A, g, 3);
    t.check('N = 2: the hop (landing 3 from B) is refused', p.x === l.x && p.y === l.y && (await hits(d.A)) > h0, `${await show()}, hits ${await hits(d.A)}`);
    const mask = Number(await d.A.lua('return tostring(coop.client.leash_off)'));
    t.check('the mask holds the ledge\'s direction', (mask & KEY[DIR[g]]) !== 0, `mask ${mask}`);
    await leashOn(d, 3);
    const q = await hold(d, d.A, g, 1);
    const land = at(l, g, 2);
    t.check('N = 3: the same hop is allowed and lands two tiles on', q.x === land.x && q.y === land.y && (await gap(d.A, d.B)) === 3, await show());
  } finally { await d.close(); }
}
