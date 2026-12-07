// SPDX-License-Identifier: GPL-3.0-or-later

// strength-dust: the Strength dust. When A pushes a boulder, B's copy walks to the
// tile (field-obstacles-sync) and now B's game also shows the game's own dust there (CMD_DUST: FldEff_Dust). Staged as in field-obstacles-sync: A's object is put
// on the push action. Seen as a sprite of the dust (one more sprite in use than the baseline, within a few frames of the replay) that
// is gone again afterwards (sprite count back to the baseline), and the control: the dust never appears in A (the pusher's game
// draws its own, the stage here is not that).
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { A, inOverworld } from '../lib/game.mjs';
import { objects } from './npc-sync-walkers.mjs';

export const title = 'the Strength dust: A pushes a boulder, B draws the game\'s dust at the tile it ends on';

const SPRITE = 0x44, MAX = 64;
const luaNum = (e, s) => e.lua(`return tostring(${s})`).then(Number);
const used = async (e) => {
  const b = await e.rr(A.gSprites, MAX * SPRITE);
  let n = 0;
  for (let i = 0; i < MAX; i++) if (b[i * SPRITE + 0x3E] & 1) n++;
  return n;
};
const objAddr = async (e, lid) => {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16; i++) if ((b[i * 0x24] & 1) && b[i * 0x24 + 8] === lid) return A.gObjectEvents + i * 0x24;
  return 0;
};

export default async function (t, states) {
  const st = ['littleroot', 'route102', 'viridian'].find((s) => states[s]);
  const d = await Duo.start({ stateA: states[st], stateB: states[st] });
  try {
    await d.connect(); await d.step(240);
    const hasFx = await d.B.lua('return tostring(require("data.symbols").addr.FldEff_Dust ~= nil)');
    if (hasFx !== 'true') { t.note('this ROM\'s data do not name FldEff_Dust: no dust, nothing to check'); return; }
    const acts = JSON.parse(await d.A.lua('local a = require("data.npc").actions; if not a then return "null" end return string.format(\'{"push":%d}\', a.push_down)'));
    if (!acts || !acts.push) { t.note('data.npc.actions.push is missing: the push cannot be staged'); return; }
    const liveA = await objects(d.A), liveB = await objects(d.B);
    const lids = Object.keys(liveA).map(Number).filter((l) => liveB[l]);
    if (!lids.length) { t.note(`no object on the map (${st})`); return; }
    const lid = lids[0], before = liveB[lid];
    const base = await used(d.B), baseA = await used(d.A);
    for (let i = 0; i < 6; i++) {
      const a = await objAddr(d.A, lid);
      if (a) {
        if (i === 0) await d.A.w16(a + 0x12, (await d.A.r16(a + 0x12)) + 1);
        await d.A.w8(a + 0x1C, acts.push);
      }
      await d.step(1);
    }
    let peak = base, peakA = baseA, first = -1, there = -1;
    for (let f = 0; f < 300; f++) {
      await d.step(1);
      const n = await used(d.B);
      if (n > peak) { peak = n; if (first < 0) first = f; }
      peakA = Math.max(peakA, await used(d.A));
      const o = (await objects(d.B))[lid];
      if (there < 0 && o && o.x === before.x && o.y === before.y + 1) there = f; // a wanderer may walk on afterwards
    }
    t.check('B\'s copy was on the tile A\'s boulder ended on', there >= 0, there >= 0 ? `${there} frames` : 'never');
    t.check('B asked for the dust', (await luaNum(d.B, 'coop.client.npcs.stats.dust or 0')) >= 1);
    t.check('B drew a dust sprite (one more sprite in use than the baseline)', peak > base, `baseline ${base}, peak ${peak}${first >= 0 ? `, first seen ${first} frames after the stage` : ''}`);
    t.check('the sprite is gone afterwards (count back to the baseline)', (await used(d.B)) <= base, `now ${await used(d.B)}, baseline ${base}`);
    t.note(`A: baseline ${baseA}, peak ${peakA} (no dust expected: the game that pushes draws its own)`);
  } finally { await d.close(); }
}
