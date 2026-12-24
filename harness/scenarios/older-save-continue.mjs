// SPDX-License-Identifier: GPL-3.0-or-later

// older-save-continue: the pair loads an older save on purpose (the Saves screen), walks on with no in-game save, and both apps close.
// The .sav still holds the game that was left, with a higher joint save in both. Continue goes on from what was loaded and played, not
// from the game the players had left. Then an in-game save makes the .sav the game played again: a second restart goes on from it.
// Invented memory setup (it does not exist in the game): as in pair-trade.
import { join } from 'node:path';
import { copyFileSync } from 'node:fs';
import { pos, posStr } from '../lib/game.mjs';
import { Duo } from '../lib/duo.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';
import { step, UI, tradeDuo, SHINY, ZIG, FILLER } from './pair-trade.mjs';
import { synced, joint, tap, saveFromMenu } from './joint-save.mjs';
import { KEY } from '../lib/emu.mjs';

export const title = 'an older save loaded on purpose is still the game after both apps restart';
export const unlocked = true;

export default async function (t, states) {
  let d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  const walk = async () => {
    const at = await pos(d.A);
    for (const dir of ['LEFT', 'RIGHT', 'DOWN', 'UP']) { const p = await d.walk(d.A, dir, 1); if (p.x !== at.x || p.y !== at.y) return; }
  };
  const save = async (n) => {
    let r;
    for (let i = 0; i < 3 && (await joint(d.A)) < n; i++) { if (i) await d.step(300); r = await saveFromMenu(d, d.A); } // the field may be busy
    await d.step(300);
    return r.frames >= 0 && (await joint(d.A)) === n && (await joint(d.B)) === n;
  };
  const money = async () => [await d.A.lua('return coop.client.save:money()'), await d.B.lua('return coop.client.save:money()')].join('/');
  const setMoney = async (n) => { for (const e of [d.A, d.B]) await e.lua(`coop.client.save:set_money(${n}); return "ok"`); };
  const newest = (e) => e.lua('local c = coop.client; local e = c.cp_pair and c.cp.idx.pairs[c.cp_pair].auto[1]; return e and (e.id .. " " .. e.n) or "none"');
  const restart = async (k) => {
    const sav = {};
    for (const w of ['A', 'B']) { sav[w] = join(d[w].dir, `older${k}.sav`); copyFileSync(d[w].sav, sav[w]); }
    await d.close();
    d = await Duo.start({ savA: sav.A, savB: sav.B, checkpoints: 'keep' });
    const back = await Promise.all([continueAndSettle(d, d.A), continueAndSettle(d, d.B)]);
    const file = `joint ${await joint(d.A)}/${await joint(d.B)}, money ${await money()}`;
    await d.connect();
    const ok = await d.until(() => synced(d), { max: 2400 });
    await d.step(600);
    return { ok: back[0] >= 0 && back[1] >= 0 && ok >= 0, file };
  };
  try {
    await d.until(() => synced(d), { max: 600 });
    for (const n of [1, 2, 3]) {
      if (n > 1) await walk();
      await setMoney(1000 * n);
      t.check(`joint save ${n}`, await save(n), `joint ${await joint(d.A)}/${await joint(d.B)}, money ${await money()}`);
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
    t.check('both load it', (await joint(d.A)) === 1 && (await joint(d.B)) === 1 && (await money()) === '1000/1000' && (await synced(d)), `joint ${await joint(d.A)}/${await joint(d.B)}, money ${await money()}`);
    await walk();
    await setMoney(1500);
    const had = await newest(d.A);
    await d.A.lua('coop.client:_cp_due("time"); return "ok"'); // the autosave of every few minutes, now
    const filed = await d.until(async () => { const a = await newest(d.A); return a !== had && a === (await newest(d.B)); }, { max: 1200 });
    const at = posStr(await pos(d.A));
    t.check('they walk on and an autosave is taken', filed >= 0, `${await newest(d.A)} at ${at}`);

    let r = await restart(1);
    t.check('after a restart of both apps, Continue goes on from the loaded game', r.ok && (await joint(d.A)) === 1 && (await joint(d.B)) === 1 && (await money()) === '1500/1500' && posStr(await pos(d.A)) === at,
      `the .sav: ${r.file}; now joint ${await joint(d.A)}/${await joint(d.B)}, money ${await money()} at ${posStr(await pos(d.A))}`);

    await setMoney(1700);
    // a joint save number is never used twice: 2 and 3 are taken by the game that was left
    t.check('an in-game save there', await save(4), `joint ${await joint(d.A)}/${await joint(d.B)}`);
    r = await restart(2);
    t.check('after a second restart, Continue goes on from that save', r.ok && (await joint(d.A)) === 4 && (await joint(d.B)) === 4 && (await money()) === '1700/1700',
      `the .sav: ${r.file}; now joint ${await joint(d.A)}/${await joint(d.B)}, money ${await money()}`);
  } finally { await d.close(); }
}
