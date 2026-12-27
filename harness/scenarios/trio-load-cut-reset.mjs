// SPDX-License-Identifier: GPL-3.0-or-later

// trio-load-cut-reset: A, the host, asks to load the trio's checkpoint and its link is cut as it prepares the load, so the load has
// nobody left to answer it. B's and C's players reset and pick CONTINUE; A comes back while the load could still be waiting. A goes back
// to its save as after any partner's reset: the three play on from the same moment. The waiting load hid the resets from A, which stayed
// ahead of the other two.
import { lua, joint, saveFromMenu } from './joint-save.mjs';
import { inOverworld } from '../lib/game.mjs';
import { trioRoom, playOn, gate } from './trio-save-cut-reset.mjs';

export const title = "trio: the host's link cut as it asks for a load, and its partners reset: the host goes back to its save too";
export const unlocked = true;

const LIFE = 'coop.client.life';

export default async function (t, states) {
  const d = await trioRoom(states);
  try {
    const { A, B, C } = d;
    const first = await saveFromMenu(d, A);
    const ID = '(next(coop.client.cp_both or {}))';
    const filed = await d.until(async () => (await lua(A, ID)) !== 'nil', { max: 1200 });
    const nums = await Promise.all(d.all.map(joint));
    t.check('joint save 1 in the three games and a checkpoint of them (precondition)', first.frames >= 0 && filed >= 0 && nums.join() === '1,1,1',
      `${first.frames} frames; joint ${nums}; checkpoint after ${filed}`);
    const before = await Promise.all(d.all.map((e) => lua(e, LIFE)));

    const traps = [B, C].map((e) => d.net.trap(e, 'down', /"t":"kq"/));
    await d.until(async () => (await lua(A, 'coop.client:_cp_calm() == true')) === 'true', { max: 600 });
    const loaded = await lua(A, `coop.cp_load(${ID})`);
    await d.until(async () => traps.every((x) => x.hit), { max: 300 });
    await gate(A, true);
    d.net.cut(A);
    for (const e of [B, C]) d.net.heal(e, 'down');
    await d.step(30);
    await Promise.all([B.reset(), C.reset()]);
    const from = d.all.map((e) => e.logs.length);
    t.check("cut: A asked for the load and nobody heard it (precondition)", loaded === 'true' && traps.every((x) => x.hit), `cp_load ${loaded}`);

    const { ok, times } = await playOn(d, A, async () => {
      for (const [i, e] of [[1, B], [2, C]]) if (!(await inOverworld(e)) || (await lua(e, LIFE)) === before[i]) return false;
      return true;
    });
    const after = await Promise.all(d.all.map((e) => lua(e, LIFE)));
    t.check('the three are together again and each went back to its save, A too', ok && after.every((l, i) => l !== before[i]),
      `returns A/B/C ${times.join('/')}; new game A/B/C ${after.map((l, i) => l !== before[i]).join('/')}; joint ${await Promise.all(d.all.map(joint))}`);
    const next = await saveFromMenu(d, A);
    const last = await Promise.all(d.all.map(joint));
    t.check('the next save is one joint save of the three', next.frames >= 0 && last.every((n) => n === last[0]), `${next.frames} frames; joint ${last}`);
    t.note(d.all.map((e, i) => `${e.name}: ${e.logs.slice(from[i]).filter((l) => /joint save|checkpoint|lost/.test(l) && !l.startsWith('@@')).join(' | ')}`).join('\n').slice(0, 1200));
  } finally { await d.close(); }
}
