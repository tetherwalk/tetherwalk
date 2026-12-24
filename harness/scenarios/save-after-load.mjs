// SPDX-License-Identifier: GPL-3.0-or-later

// save-after-load: a save made after an earlier point of the pair was loaded is the one the .sav gives back. Three joint saves, the
// host loads the point of the first one (the Saves screen), both walk on and save: the .sav's newest copy is that save, on both
// devices, and a fresh emulator that CONTINUEs on it is where the player saved. The game counts its saves in RAM, so a loaded
// state must not take that count back.
// Invented memory setup (it does not exist in the game): as in pair-trade.
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { pos, posStr } from '../lib/game.mjs';
import { Duo } from '../lib/duo.mjs';
import { parseSave } from '../lib/save-image.mjs';
import { step, UI, tradeDuo, SHINY, ZIG, FILLER } from './pair-trade.mjs';
import { synced, joint, lua, tap, saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { KEY } from '../lib/emu.mjs';

export const title = 'a save made after an earlier point was loaded is the one CONTINUE gives back';
export const unlocked = true;

const file = (e) => parseSave(readFileSync(e.sav));
const counters = (e) => file(e).slots.map((s) => (s.valid ? s.counter : '-')).join('/');

export default async function (t, states) {
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  const walk = async () => {
    const at = await pos(d.A);
    for (const dir of ['LEFT', 'RIGHT', 'DOWN', 'UP']) { const p = await d.walk(d.A, dir, 1); if (p.x !== at.x || p.y !== at.y) return; }
  };
  try {
    await d.until(() => synced(d), { max: 600 });
    for (const n of [1, 2, 3]) {
      if (n > 1) await walk();
      let r;
      for (let i = 0; i < 3 && (await joint(d.A)) < n; i++) { if (i) await d.step(300); r = await saveFromMenu(d, d.A); } // the field may be busy
      await d.step(300);
      t.check(`joint save ${n}`, r.frames >= 0 && (await joint(d.A)) === n && (await joint(d.B)) === n, `${r.frames} frames; copies in A's file ${counters(d.A)}, B's ${counters(d.B)}`);
    }
    const id = await d.A.lua(`local c = coop.client; for _, i in ipairs(c.cp:ids(c.cp_pair)) do local e = c.cp:find(c.cp_pair, i); if e.n == 1 then return i end end; return "none"`);
    t.check('the pair keeps a point at joint save 1', id !== 'none', id);
    await d.A.lua(`coop.cp_load("${id}"); return "ok"`);
    for (let i = 0; i < 200; i++) {
      for (const x of [d.A, d.B]) if ((await step(x))?.ui === UI.SAY) await tap(d, x, KEY.A);
      if (i > 20 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1 && (await synced(d))) break;
      await d.step(20);
    }
    await d.step(600);
    t.check('both load it', (await joint(d.A)) === 1 && (await joint(d.B)) === 1 && (await synced(d)), `joint A ${await joint(d.A)}, B ${await joint(d.B)}`);
    await walk();
    const want = posStr(await pos(d.A));
    const before = { A: file(d.A), B: file(d.B) };
    const r = await saveFromMenu(d, d.A);
    await d.step(300);
    // a joint save number is never used twice: 2 and 3 are taken by the game that was left
    t.check('both walk on and save', r.frames >= 0 && (await joint(d.A)) === 4 && (await joint(d.B)) === 4, `${r.frames} frames at ${want}`);
    for (const x of [d.A, d.B]) {
      const now = file(x);
      t.check(`${x.name}'s file: the newest copy is the save just made`, now.ok && now.counter > before[x.name].counter,
        `newest copy ${now.counter} (was ${before[x.name].counter}); copies ${counters(x)}`);
    }
    const copy = join(d.A.dir, 'after.sav');
    writeFileSync(copy, readFileSync(d.A.sav));
    const solo = await Duo.start({ savA: copy, savB: join(d.B.dir, 'unused.sav'), checkpoints: false });
    try {
      const back = await continueGame(solo, solo.A);
      await solo.step(300);
      const got = back >= 0 ? posStr(await pos(solo.A)) : 'no game';
      const n = back >= 0 ? await joint(solo.A) : -1;
      t.check('CONTINUE on that file is where the player saved', got === want && n === 4, `joint save ${n} at ${got}; saved joint save 4 at ${want}`);
    } finally { await solo.close(); }
  } finally { await d.close(); }
}
