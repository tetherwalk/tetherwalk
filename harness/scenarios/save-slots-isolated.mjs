// SPDX-License-Identifier: GPL-3.0-or-later

// save-slots-isolated: the two save slots of a game never touch each other.
//   (1) A pair plays and saves in slot 1 (a joint save: A.sav and B.sav of the pair).
//   (2) One player then plays alone in slot 2 (what "Play alone" does: its own .sav, here a copy of the pair's game, as the first
//       solo start offers) and saves. The portal hands the core slot 2's file (saves/<sha1>.solo.sav); the bench stands the same
//       two paths in.
//   (3) Slot 1's .sav bytes are exactly what they were after (1); slot 2's changed.
//   (4) The pair reopens slot 1 and joins: nothing says the shared saves differ (note.cp_differ) and both games are in step.
// Invented setup: the bench boots from a saved state (littleroot), and the "copy of the pair's game" is a file copy.
import { copyFileSync, readFileSync, existsSync, mkdirSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { createHash } from 'node:crypto';
import { Duo } from '../lib/duo.mjs';
import { LOCAL } from '../lib/emu.mjs';
import { pos } from '../lib/game.mjs';
import { synced, lua, saveFromMenu, joint } from './joint-save.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'save slots: a pair saves in slot 1, one plays alone and saves in slot 2; slot 1 stays byte for byte and the pair reopens it with no mismatch';

const sha = (p) => createHash('sha1').update(readFileSync(p)).digest('hex');
const written = (p) => (existsSync(p) ? readFileSync(p).filter((b) => b !== 0xff).length : 0);

export default async function (t, states) {
  const dir = join(LOCAL, ...(process.env.COOP_JOB ? [`job${process.env.COOP_JOB}`] : []), 'slots');
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const s1A = join(dir, 'together-A.sav'), s1B = join(dir, 'together-B.sav'), s2 = join(dir, 'alone.solo.sav');
  let d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, savA: s1A, savB: s1B });
  let n1;
  try {
    // ---- (1) the pair saves in slot 1
    await d.connect();
    await d.until(() => synced(d), { max: 600 });
    const r = await saveFromMenu(d, d.A);
    await d.step(120);
    n1 = Number(await joint(d.A));
    t.check('(1) the pair saves in slot 1: a joint save, both .sav written', r.frames >= 0 && written(s1A) > 0 && written(s1B) > 0 && n1 >= 1,
      `frames ${r.frames}; bytes ${written(s1A)} / ${written(s1B)}; joint save ${n1}`);
  } finally {
    await d.close();
  }
  const before = { A: sha(s1A), B: sha(s1B) };

  // ---- (2) one player alone, in slot 2: a copy of the pair's game, then its own save
  copyFileSync(s1A, s2);
  const copied = sha(s2) === before.A;
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, savA: s2, savB: join(dir, 'idle-B.sav') });
  let n2, w2;
  try {
    await d.step(60);
    const alone = (await lua(d.A, 'coop.client.in_room')) !== 'true';
    const r = await saveFromMenu(d, d.A);
    await d.step(120);
    n2 = Number(await joint(d.A));
    w2 = sha(s2);
    t.check('(2) alone in slot 2 (no room), the game saves into its own file', copied && alone && r.frames >= 0 && w2 !== before.A,
      `copy equal ${copied}; alone ${alone}; frames ${r.frames}; slot 2 ${before.A.slice(0, 8)} -> ${w2.slice(0, 8)}; joint save ${n1} -> ${n2}`);
  } finally {
    await d.close();
  }
  t.check('(3) slot 1 is byte for byte what it was; slot 2 is another file', sha(s1A) === before.A && sha(s1B) === before.B && w2 !== sha(s1A),
    `A ${before.A.slice(0, 8)} -> ${sha(s1A).slice(0, 8)}; B ${before.B.slice(0, 8)} -> ${sha(s1B).slice(0, 8)}`);

  // ---- (4) the pair reopens slot 1 and joins: no "saves differ" note
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, savA: s1A, savB: s1B });
  try {
    const from = { A: d.A.logs.length, B: d.B.logs.length };
    await d.connect();
    const ok = await d.until(() => synced(d), { max: 900 });
    await d.step(300);
    const differ = msgRe('note.cp_differ');
    const said = d.A.logs.slice(from.A).concat(d.B.logs.slice(from.B)).filter((l) => differ.test(l));
    t.check('(4) the pair reopens slot 1: joined, in step, and nothing says the saves differ', ok >= 0 && said.length === 0 && (await synced(d)),
      `synced after ${ok}; differ notes ${said.length}; joint save A ${await joint(d.A)} B ${await joint(d.B)} (was ${n1}); A at ${JSON.stringify(await pos(d.A))}`);
  } finally {
    await d.close();
  }
}
