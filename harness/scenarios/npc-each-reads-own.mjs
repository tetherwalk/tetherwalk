// SPDX-License-Identifier: GPL-3.0-or-later

// npc-each-reads-own: both players talk to the same NPC, one after the other and then at once. It is no shared scene, so each reads
// and answers for themselves: no page turns, no menu is answered and nothing closes in a game whose player did not press.
// The talk is screen-sync-shared-scene's script (written into free RAM, it does not exist in the game), started as an NPC's.
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { A } from '../lib/game.mjs';
import { writeScene, startScene, where } from './screen-sync-shared-scene.mjs';

export const title = 'two players talk to the same NPC: each one reads and answers for themselves';

const WAITS = ['page', 'button', 'yesno', 'button'];

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const tap = async (e, key, after = 16) => { await e.keys(KEY[key]); await d.step(4); await e.keys(0); await d.step(after); };
  const reach = async (e, w) => (await d.until(async () => (await where(e)) === w, { max: 600 })) >= 0;
  // A goes through the whole talk answering NO; `watch` runs at each of its waits
  const readsAll = async (watch) => {
    for (const w of WAITS) {
      if (!(await reach(d.A, w))) return false;
      await d.step(20);
      if (w === 'yesno') await tap(d.A, 'DOWN', 10);
      await tap(d.A, 'A');
      if (watch) await watch();
    }
    return reach(d.A, 'end');
  };
  // B alone, waiting a second at each wait before pressing: what moved without a press
  let answer = null; // what B's game took at the yes/no (read there: a hack clears the variable when the talk ends)
  const readsSlowly = async () => {
    const moved = [];
    for (const w of WAITS) {
      if (!(await reach(d.B, w))) return [...moved, `never at ${w} (${await where(d.B)})`];
      await d.step(60);
      if ((await where(d.B)) !== w) { moved.push(w); continue; }
      await tap(d.B, 'A');
      if (w === 'yesno') answer = await d.B.r16(A.gSpecialVar_Result);
    }
    return (await reach(d.B, 'end')) ? moved : [...moved, 'never ended'];
  };
  try {
    await d.connect(); await d.step(60);
    for (const mode of ['both', 'either']) {
      await d.A.lua(`coop.client:set_rule("dialogue", "${mode}")`); await d.step(60);
      await writeScene(d.A); await writeScene(d.B);
      await startScene(d.A, false);
      const first = await readsAll();
      await startScene(d.B, false);
      const moved = await readsSlowly();
      t.check(`"${mode}": B talks right after A: every page and menu waits for B's own press, and B's YES counts, not A's NO`,
        first && moved.length === 0 && answer === 1, `A done ${first}; moved without a press: ${moved.join(', ') || 'none'}; B's answer ${answer}`);
      await d.step(60);
      await Promise.all([startScene(d.A, false), startScene(d.B, false)]);
      const there = await reach(d.B, 'page');
      const seen = [];
      const done = there && await readsAll(async () => { seen.push(await where(d.B)); });
      await d.step(120);
      const b = await where(d.B);
      t.check(`"${mode}": both talk at once: A reads to the end and B's first page is still there`,
        done && b === 'page' && seen.every((x) => x === 'page'), `A done ${done}; B at ${b} (${seen.join(', ')})`);
      const rest = await readsSlowly();
      t.check(`"${mode}": B then reads the rest alone and gets the controls back`, rest.length === 0 && (await d.B.r8(A.sLockFieldControls)) === 0,
        rest.join(', ') || 'none moved');
      await d.step(60);
    }
  } finally { await d.close(); }
}
