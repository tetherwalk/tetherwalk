// SPDX-License-Identifier: GPL-3.0-or-later

// save-power-cut: the phone dies while the game is saving. The .sav is mapped by the emulator, so the file on disk at any frame is
// exactly what a killed app leaves. Joint save 1, A walks a tile, joint save 2 runs frame by frame and every state the file goes
// through is kept. (1) Alone: a fresh emulator on the cut after the first sector, half way, before the last one and in the middle
// of a sector picks CONTINUE: the old save or the new one, never "new game" and never a mix of the two. (2) Pair: a joint save is
// cut half way in one of the two apps (killed; the host once, the guest once); the two games end at the same joint save.
// COOP_CUT_DIR=<dir> also keeps the cut .sav files (for portal/save-peek checks).
// Invented memory setup (it does not exist in the game): as in pair-trade.
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { pos, posStr, inOverworld } from '../lib/game.mjs';
import { Duo } from '../lib/duo.mjs';
import { step, last, UI, tradeDuo, SHINY, ZIG, FILLER } from './pair-trade.mjs';
import { synced, joint, lua, tap, saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { fingerprint, fingerStr, fingerDiff, sameFinger, continueAndSettle } from '../lib/continue-bench.mjs';
import { respawn } from './crash-resume.mjs';
import { KEY } from '../lib/emu.mjs';

export const title = 'a cut while saving: the previous save or the new one, never a new game, and the pair ends on one joint save';
export const unlocked = true;

const SECTOR = 4096, SECTORS = 32;
const sectorOf = (buf, i) => buf.subarray(i * SECTOR, (i + 1) * SECTOR);
const read = (e) => readFileSync(e.sav);

// Runs `act` one frame at a time and keeps every state A's and B's .sav go through. `stop(shots)` true ends it there (CUT).
const CUT = Symbol('cut');
async function filmed(d, act, stop) {
  const shots = { A: [read(d.A)], B: [read(d.B)] };
  const whole = d.step;
  d.step = async function (n) {
    for (let i = 0; i < n; i++) {
      await whole.call(this, 1);
      for (const e of [d.A, d.B]) {
        const now = read(e);
        if (!now.equals(shots[e.name].at(-1))) shots[e.name].push(now);
      }
      if (stop?.(shots)) throw CUT;
    }
  };
  let result = null;
  try { result = await act(); } catch (x) { if (x !== CUT) throw x; result = CUT; } finally { delete d.step; }
  return { shots, result };
}

// What a snapshot taken during the write from `before` to `after` holds: sectors already written, and ones cut in the middle
function progress(shot, before, after) {
  let done = 0, torn = 0, total = 0;
  for (let i = 0; i < SECTORS; i++) {
    const a = sectorOf(before, i), b = sectorOf(after, i), s = sectorOf(shot, i);
    if (a.equals(b)) continue;
    total++;
    if (s.equals(b)) done++;
    else if (!s.equals(a)) torn++;
  }
  return { done, torn, total };
}

export default async function (t, states) {
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  const out = process.env.COOP_CUT_DIR;
  if (out) mkdirSync(out, { recursive: true });
  try {
    await d.until(() => synced(d), { max: 600 });
    const first = await saveFromMenu(d, d.A);
    t.check('joint save 1', first.frames >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1, `${first.frames} frames`);
    const oldSave = read(d.A);
    const old = await fingerprint(d.A);

    const at = await pos(d.A);
    let moved = at;
    for (const dir of ['LEFT', 'RIGHT', 'DOWN', 'UP']) { moved = await d.walk(d.A, dir, 1); if (moved.x !== at.x || moved.y !== at.y) break; }
    const { shots, result } = await filmed(d, () => saveFromMenu(d, d.A));
    t.check('A walks a tile and joint save 2 runs, frame by frame', result.frames >= 0 && (await joint(d.A)) === 2 && (moved.x !== at.x || moved.y !== at.y),
      `${result.frames} frames; A ${posStr(at)} -> ${posStr(moved)}; ${shots.A.length} states of A's file`);
    const newSave = read(d.A);
    const fresh = await fingerprint(d.A);

    const seen = shots.A.map((s) => ({ s, ...progress(s, oldSave, newSave) }));
    const total = seen.at(-1).total;
    t.note(`A's file: ${total} sectors change; states (written/torn): ${seen.map((x) => `${x.done}/${x.torn}`).join(' ')}`);
    const pick = (want) => seen.find((x) => x.done >= want);
    const cuts = [
      ['after the first sector', pick(1)],
      ['half way', pick(Math.floor(total / 2))],
      ['before the last sector', seen.filter((x) => x.done < total).at(-1)],
      ['a torn sector', seen.find((x) => x.torn && x.done >= 2) ?? seen.find((x) => x.torn)],
    ];
    t.check('the write was caught in the middle: each of the four cuts exists', total > 2 && cuts.every(([, c]) => c && !c.s.equals(newSave)),
      cuts.map(([n, c]) => `${n}: ${c ? `${c.done} of ${total} written, ${c.torn} torn` : 'none'}`).join('; '));

    // (1) each cut in a fresh emulator, alone
    for (const [name, cut] of cuts) {
      if (!cut) continue;
      const file = join(out ?? d.A.dir, `cut-${name.replace(/ /g, '-')}.sav`);
      writeFileSync(file, cut.s);
      const solo = await Duo.start({ savA: file, savB: join(d.B.dir, 'unused.sav'), checkpoints: false });
      try {
        const back = await continueGame(solo, solo.A);
        await solo.step(300);
        const now = back >= 0 ? await fingerprint(solo.A) : null;
        const isOld = now && !sameFinger(now, old).length, isNew = now && !sameFinger(now, fresh).length;
        t.check(`(1) cut ${name}: CONTINUE loads the previous save or the new one, whole`, !!(isOld || isNew),
          !now ? 'no game to continue' : isOld ? 'the previous save' : isNew ? 'the new save' : `neither: from old ${fingerDiff(old, now)}; from new ${fingerDiff(fresh, now)}; ${fingerStr(now)}`);
      } finally { await solo.close(); }
    }

    // (2) the pair: one of the two apps is killed half way through a joint save; the other finishes its own. The killed one starts
    // again, picks CONTINUE and the pair is made again: the two moments are noticed and both end at one joint save.
    let n = 2;
    for (const who of ['A', 'B']) {
      await d.until(() => synced(d), { max: 1200 });
      const e0 = d[who];
      const at3 = await pos(e0);
      for (const dir of ['RIGHT', 'LEFT', 'UP', 'DOWN']) { const p = await d.walk(e0, dir, 1); if (p.x !== at3.x || p.y !== at3.y) break; }
      const before = read(e0);
      const changed = (b) => { let k = 0; for (let i = 0; i < SECTORS; i++) if (!sectorOf(b, i).equals(sectorOf(before, i))) k++; return k; };
      const cut = await filmed(d, () => saveFromMenu(d, d.A), (all) => changed(all[who].at(-1)) >= 3);
      const sav = e0.sav;
      e0.proc.kill('SIGKILL');
      await e0.exited;
      n++;
      t.check(`(2) joint save ${n} cut half way: ${who}'s app dies`, cut.result === CUT, `${changed(readFileSync(sav))} sectors written`);
      const other = who === 'A' ? d.B : d.A;
      for (const x of [d.A, d.B]) if (x !== e0) await x.keys(0);
      await d.solo(other, 900); // the survivor finishes its own write and hears nothing more from the other
      const from = other.logs.length;
      const e = await respawn(d, who, sav);
      const back = await continueAndSettle(d, e);
      if (who === 'A') {
        await d.B.lua('coop.client:leave()');
        await d.step(60);
        await d.A.lua(`coop.host("127.0.0.1", ${d.ports.get(d.A)})`);
        await d.until(async () => (await lua(d.A, 'coop.client.room')) !== 'nil', { max: 300 });
      }
      await d.B.lua(`coop.join("${await lua(d.A, 'coop.client.room')}", "127.0.0.1", ${d.ports.get(d.B)})`);
      // whatever the rejoin asks (a text, the title after a return to a shared save): answered as a player would
      let resets = 0;
      for (let i = 0; i < 300; i++) {
        for (const x of [d.A, d.B]) {
          if ((await step(x))?.ui === UI.SAY) await tap(d, x, KEY.A);
          if (!(await inOverworld(x))) { resets++; await continueGame(d, x); }
        }
        if (i > 60 && (await synced(d)) && (await joint(d.A)) === (await joint(d.B))) break;
        await d.step(20);
      }
      await d.step(600);
      const ja = await joint(d.A), jb = await joint(d.B), together = await synced(d);
      t.check(`(2) ${who} comes back with a game and the two end at the same joint save, together`, back >= 0 && together && ja === jb && ja >= n - 1,
        `back ${back}; joint save A ${ja}, B ${jb}; together ${together}; returns to the title ${resets}; A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
      const said = (x, k) => x.logs.slice(k).filter((l) => !/^(__EVAL|@@coop-status)/.test(l)).slice(-14).join(' | ');
      t.note(`(2) ${who} died: survivor says: ${said(other, from)}`);
      t.note(`(2) ${who} died: restarted says: ${said(d[who], 0)}`);
      n = ja;
    }
  } finally { await d.close(); }
}
