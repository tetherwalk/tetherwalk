// SPDX-License-Identifier: GPL-3.0-or-later

// shared-flag-removes-object: when a shared flag arrives set, the partner's copy of the object
// whose template carries it is removed too. The same staged end state as npc-sync-gaps-measured (b): A sets the object's own persistent flag and
// removes the object the way a script's removeobject does; before the sync B's copy stayed (the measured gap).
//   - the object goes in B within a few frames of the flag, and B's other objects stay;
//   - an object with the flag of a Poke Ball or an NPC alike (any object whose template flag is shared).
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { A, pos, flag, warpVia } from '../lib/game.mjs';
import { REC, K } from '../lib/addr.mjs';
import { objects } from './npc-sync-walkers.mjs';
import { polOf, templates, removeInA } from './npc-sync-gaps-measured.mjs';

export const title = 'a shared flag that arrives set removes the partner\'s copy of its object';

// maps of the games whose start states have no object with a shared flag: [group, map, x, y] (the maps of the NPC sync study's
// removal list, tools/npc-removers.mjs; the warp lands anywhere on the map, the objects are read from the templates)
const WARPS = { bpre: [[3, 2, 20, 20], [3, 3, 20, 20], [4, 3, 6, 10], [14, 2, 5, 5]], rr41: [[3, 2, 20, 20]] };

export default async function (t, states) {
  let site = null;
  const tries = [...['littleroot', 'route102', 'viridian'].filter((s) => states[s]).map((s) => [s]), ...(WARPS[REC.id] ?? []).map((w) => ['littleroot', w])];
  for (const [st, w] of tries) {
    const d = await Duo.start({ stateA: states[st], stateB: states[st] });
    try {
      await d.connect(); await d.step(60);
      if (w) {
        const ps = [];
        for (const e of [d.A, d.B]) ps.push(await warpVia(e, w[0], w[1], w[2], w[3], { adv: (n) => d.step(n) }).catch((err) => err));
        if (ps.some((p) => p instanceof Error)) { t.note(`${w.join(':')}: the warp failed (${ps.find((p) => p instanceof Error).message})`); continue; }
        await d.step(120);
      }
      const tp = await templates(d.A), liveA = await objects(d.A), liveB = await objects(d.B);
      const cands = [];
      for (const x of tp) if (x.flag >= 0x20 && x.gfx !== 0 && x.gfx !== K.OBJ_EVENT_GFX_ITEM_BALL && liveA[x.lid] && liveB[x.lid] && (await polOf(d.A, x.flag)) > 0) cands.push(x);
      if (!cands.length) { t.note(`${w ? w.join(':') : st}: no object with a shared flag on the map (${REC.id})`); continue; }
      const tpl = cands.find((x) => x.script) ?? cands[0];
      site = w ? w.join(':') : st;
      const pol = await polOf(d.A, tpl.flag), here = await pos(d.A);
      const others = Object.keys(liveB).map(Number).filter((l) => l !== tpl.lid && !cands.some((c) => c.flag === tpl.flag && c.lid === l));
      t.note(`the object is live in both games before: ${site}: lid ${tpl.lid} flag 0x${tpl.flag.toString(16)} policy ${pol}`);
      await removeInA(d, tpl.lid, tpl.flag, here);
      const n = await d.until(async () => (await flag(d.B, tpl.flag)) === 1 && !(await objects(d.B))[tpl.lid], { max: 300 });
      t.check('B has the flag and the copy of the object is gone', n >= 0, n >= 0 ? `${n} frames` : 'B\'s copy stays');
      await d.step(120);
      const after = await objects(d.B);
      t.check('B\'s other objects stay', others.every((l) => after[l]), `${others.length} others`);
    } finally { await d.close(); }
    break;
  }
  if (!site) t.note(`no site found on ${REC.id}: nothing to measure`);
}
