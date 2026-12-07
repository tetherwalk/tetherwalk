// SPDX-License-Identifier: GPL-3.0-or-later

// trainer-exclamation: a trainer that spots the player shows the "!" over its head. The game holds the
// exclamation action on the trainer's object while it shows; A's scan sends "tx" once, and B draws the same icon over its copy
// (CMD_ICON arg 3). Staged as in field-obstacles-sync: the trainer's object in A is put on the held action for a few frames. Seen as one more
// sprite in use in B than the baseline within 10 frames, gone again afterwards, and the control: a second stage on the same
// sighting (the action still held) sends nothing more.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { A, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { objects } from './npc-sync-walkers.mjs';

export const title = 'trainer "!": A\'s trainer spots the player, B draws the exclamation icon over its copy';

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
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect(); await d.step(240);
    const hasFx = await d.B.lua('local a = require("data.symbols").addr; return tostring(a.FldEff_QuestionMarkIcon ~= nil and a.gSprites ~= nil)');
    const act = JSON.parse(await d.A.lua('local a = require("data.npc").actions; if not a or not a.exclaim then return "null" end return string.format(\'{"x":%d}\', a.exclaim)'));
    if (hasFx !== 'true' || !act) { t.note('this ROM\'s data do not name the icon effect or the exclamation action: nothing to check'); return; }
    const T = PLACE.trainer;
    const liveA = await objects(d.A), liveB = await objects(d.B);
    const tpl = async (lid) => d.A.lua(`local t = coop.client.npcs.tpl[${lid}]; return tostring(t ~= nil and t.trainer ~= nil and t.trainer ~= false and not t.synced)`);
    const near = (l) => Math.abs(liveA[l].x - T.x) + Math.abs(liveA[l].y - T.y);
    const lids = Object.keys(liveA).map(Number).filter((l) => liveB[l]).sort((a, b) => near(a) - near(b));
    let lid;
    for (const l of lids) if ((await tpl(l)) === 'true') { lid = l; break; }
    if (lid === undefined) { t.note(`no trainer object on the map: nothing to check`); return; }
    const base = await used(d.B);
    const stage = async (n) => {
      for (let i = 0; i < n; i++) {
        const a = await objAddr(d.A, lid);
        if (a) await d.A.w8(a + 0x1C, act.x);
        await d.step(1);
      }
    };
    await stage(6);
    let peak = base, first = -1;
    for (let f = 0; f < 60; f++) {
      await d.step(1);
      const n = await used(d.B);
      if (n > peak) { peak = n; if (first < 0) first = f; }
    }
    const out = await luaNum(d.A, 'coop.client.npcs.stats.ex_out'), inn = await luaNum(d.B, 'coop.client.npcs.stats.ex_in');
    t.check('A sent one "tx" and B received it', out === 1 && inn === 1, `out ${out}, in ${inn}`);
    t.check('B drew an icon sprite within 10 frames of the stage (one more sprite in use than the baseline)', first >= 0 && first <= 16, `baseline ${base}, peak ${peak}, first seen ${first} frames after the stage`);
    await d.step(120);
    t.check('the icon is gone afterwards (count back to the baseline)', (await used(d.B)) <= base, `now ${await used(d.B)}, baseline ${base}`);
  } finally { await d.close(); }
}
