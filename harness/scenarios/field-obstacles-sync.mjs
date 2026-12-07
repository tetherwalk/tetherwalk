// SPDX-License-Identifier: GPL-3.0-or-later

// field-obstacles-sync: field obstacles. A cut tree, a smashed rock and a pushed boulder in
// A do the same in B's copy ("fq", the ring STEP with the cut, smash or slow-walk action, CMD_REMOVE_OBJ after the cut or smash).
// The bench has no tree, rock or boulder within reach of a fresh start, so the game's own held movement is staged: A's object is put on
// the obstacle action (what the field effect or the push task gives it); the mod reads the action, not the object's graphics.
//   - cut / smash: B's copy of the object is gone, stays gone, and no script is left stuck in B;
//   - push: B's copy walks to the tile A's boulder ended on, and the other objects stay.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { A, pos, inOverworld } from '../lib/game.mjs';
import { objects } from './npc-sync-walkers.mjs';

export const title = 'field obstacles: a cut tree, a smashed rock and a pushed boulder of A happen in B too';

const luaNum = (e, s) => e.lua(`return tostring(${s})`).then(Number);
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const objAddr = async (e, lid) => {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16; i++) if ((b[i * 0x24] & 1) && b[i * 0x24 + 8] === lid) return A.gObjectEvents + i * 0x24;
  return 0;
};
// puts A's object on the held action for a few frames (the game would clear it on its own after the action)
async function stage(d, lid, act, dx = 0, dy = 0) {
  for (let i = 0; i < 6; i++) {
    const a = await objAddr(d.A, lid);
    if (a) {
      if (i === 0 && (dx || dy)) { await d.A.w16(a + 0x10, (await d.A.r16(a + 0x10)) + dx); await d.A.w16(a + 0x12, (await d.A.r16(a + 0x12)) + dy); }
      await d.A.w8(a + 0x1C, act);
    }
    await d.step(1);
  }
}

export default async function (t, states) {
  const st = ['littleroot', 'route102', 'viridian'].find((s) => states[s]);
  const acts = JSON.parse(await (async () => { const d0 = await Duo.start({ stateA: states[st], stateB: states[st] }); try { return await d0.A.lua('local a = require("data.npc").actions; if not a then return "null" end return string.format(\'{"cut":%d,"smash":%d,"push":%d}\', a.cut_tree, a.smash_rock, a.push_down)'); } finally { await d0.close(); } })());
  if (!acts) { t.check('the game\'s data carries the obstacle actions', false, 'data.npc.actions is missing'); return; }
  for (const kind of ['cut', 'smash', 'push']) {
    const d = await Duo.start({ stateA: states[st], stateB: states[st] });
    try {
      await d.connect(); await d.step(240);
      const liveA = await objects(d.A), liveB = await objects(d.B);
      const lids = Object.keys(liveA).map(Number).filter((l) => liveB[l]);
      if (!lids.length) { t.note(`${kind}: no object on the map (${st})`); continue; }
      const lid = lids[0], others = lids.slice(1);
      if (kind === 'push') {
        // a push is staged on the object's free tile below it only if nothing is there: B must be able to walk the same way
        const before = liveB[lid];
        await stage(d, lid, acts.push, 0, 1);
        const n = await d.until(async () => { const o = (await objects(d.B))[lid]; return o && o.y === before.y + 1 && o.x === before.x; }, { max: 240 });
        t.check('push: B\'s copy ends on the tile A\'s boulder ended on', n >= 0, n >= 0 ? `${n} frames` : `B at ${JSON.stringify((await objects(d.B))[lid])}, wanted (${before.x},${before.y + 1})`);
      } else {
        await stage(d, lid, kind === 'cut' ? acts.cut : acts.smash);
        const n = await d.until(async () => !(await objects(d.B))[lid], { max: 400 });
        t.check(`${kind}: B's copy is removed`, n >= 0, n >= 0 ? `${n} frames` : 'B\'s copy stays');
        await d.step(120);
        t.check(`${kind}: it stays gone`, !(await objects(d.B))[lid]);
      }
      await d.step(60);
      const fo = (e, k) => luaNum(e, `coop.client.npcs.stats.${k} or 0`);
      t.check(`${kind}: A reported it ("fq") and B replayed it`, (await fo(d.A, 'fo_out')) >= 1 && (await fo(d.B, 'fo_in')) >= 1 && (await fo(d.B, 'fo_run')) >= 1,
        `A fo_out ${await fo(d.A, 'fo_out')}, B fo_in ${await fo(d.B, 'fo_in')}, fo_run ${await fo(d.B, 'fo_run')}`);
      t.check(`${kind}: no script is left stuck in B and its controls are free`, await free(d.B));
      const after = await objects(d.B);
      t.check(`${kind}: B's other objects stay`, others.every((l) => after[l]), `${others.length} others`);
    } finally { await d.close(); }
  }
}
