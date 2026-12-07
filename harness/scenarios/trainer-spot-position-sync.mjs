// SPDX-License-Identifier: GPL-3.0-or-later

export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { PLACE, REC } from '../lib/addr.mjs';
import { objects } from './npc-sync-walkers.mjs';
import { fight } from './npc-sync-gaps-measured.mjs';

export const title = 'NPC sync: a trainer that walked to the spotted player stands on the same tile, facing the same way, in both games';

const tw = (e) => e.lua('local s = coop.client.npcs.stats; return string.format("%d,%d,%d", s.tw_out, s.tw_in, s.tw_run)').then((v) => v.split(',').map(Number));

export default async function (t, states) {
  const T = PLACE.trainer;
  for (const who of ['host', 'guest']) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect(); await d.step(60);
      const live0 = await objects(d.A);
      const near = (l) => Math.abs(live0[l].x - T.x) + Math.abs(live0[l].y - T.y);
      const lid = Object.keys(live0).map(Number).sort((a, b) => near(a) - near(b))[0];
      if (lid === undefined) { t.note(`${who}: no object near the player`); continue; }
      const fe = who === 'host' ? d.A : d.B, other = who === 'host' ? d.B : d.A;
      const r = await fight(d, fe, T);
      t.check(`${who} spots: the pair battle ran to its end and ${T.name} is beaten`, r.pair && r.beaten === 1, `pair ${r.pair}, beaten ${r.beaten}`);
      await d.step(120);
      const of = (await objects(fe))[lid], oo = (await objects(other))[lid];
      t.check(`${who} spots: the trainer's tile and facing are the same in both games`,
        !!of && !!oo && of.x === oo.x && of.y === oo.y && of.d === oo.d && of.type === oo.type,
        `fighter ${JSON.stringify(of)}, partner ${JSON.stringify(oo)}, started at (${live0[lid].x},${live0[lid].y})`);
      const walked = !!of && (of.x !== live0[lid].x || of.y !== live0[lid].y);
      const [so] = await tw(fe), [, si, sr] = await tw(other);
      if (!walked) t.note(`${who} spots: the trainer was already at the player's tile on ${REC.id}: nothing to replay (out ${so}, in ${si})`);
      else t.check(`${who} spots: one "tw" went out and the partner replayed it`, so >= 1 && si >= 1 && sr >= 1, `out ${so}, in ${si}, run ${sr}`);
    } finally { await d.close(); }
  }
}
