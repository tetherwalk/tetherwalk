// SPDX-License-Identifier: GPL-3.0-or-later

// save-past-checkpoint-continue: the pair saves in the game and no checkpoint of it is filed (one of the two had updated the app and the
// other had not, or an app died in between). The .sav of both hold a joint save newer than the newest checkpoint. As in the app, the two
// meet at the title and then press Continue: they go on from that save, not from the older checkpoint, and a checkpoint of it is filed.
//   (1) both apps restart   (2) only the guest's restarts while the host plays on: both go back to the save, not further
// Invented memory setup (it does not exist in the game): as in pair-trade; the missing checkpoint is made by turning the filing off.
import { join } from 'node:path';
import { copyFileSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { step, UI, tradeDuo, SHINY, ZIG, FILLER } from './pair-trade.mjs';
import { synced, joint, tap, saveFromMenu } from './joint-save.mjs';
import { inOverworld } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';

export const title = 'a joint save newer than the last checkpoint is what Continue goes on from';
export const unlocked = true;

export default async function (t, states) {
  let d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  const save = async (n) => {
    let r = { frames: -1 };
    for (let i = 0; i < 3 && (await joint(d.A)) < n; i++) { if (i) await d.step(300); r = await saveFromMenu(d, d.A); } // the field may be busy
    await d.step(300);
    return r.frames >= 0 && (await joint(d.A)) === n && (await joint(d.B)) === n;
  };
  const money = async () => [await d.A.lua('return coop.client.save:money()'), await d.B.lua('return coop.client.save:money()')].join('/');
  const setMoney = async (n) => { for (const e of [d.A, d.B]) await e.lua(`coop.client.save:set_money(${n}); return "ok"`); };
  const newest = (e) => e.lua('local c = coop.client; local e = c.cp_pair and c.cp.idx.pairs[c.cp_pair] and c.cp.idx.pairs[c.cp_pair].auto[1]; return e and (e.id .. " " .. e.n) or "none"');
  const filing = (on) => d.A.lua(`coop.client._cp_due = ${on ? 'nil' : 'function() end'}; coop.client.cp_due = nil; return "ok"`);
  const filedAt = (n) => d.until(async () => { const a = await newest(d.A); return a.endsWith(` ${n}`) && a === (await newest(d.B)); }, { max: 2400 });
  const now = async () => `joint ${await joint(d.A)}/${await joint(d.B)}, money ${await money()}, checkpoint ${await newest(d.A)}`;
  try {
    await d.until(() => synced(d), { max: 600 });
    await setMoney(1000);
    t.check('joint save 1 and its checkpoint', (await save(1)) && (await filedAt(1)) >= 0, await now());
    await filing(false);
    await setMoney(2000);
    t.check('joint save 2 with no checkpoint', (await save(2)) && (await newest(d.A)).endsWith(' 1'), await now());

    const sav = {};
    for (const w of ['A', 'B']) { sav[w] = join(d[w].dir, 'past.sav'); copyFileSync(d[w].sav, sav[w]); }
    await d.close();
    d = await Duo.start({ savA: sav.A, savB: sav.B, checkpoints: 'keep' });
    await d.connect(); // at the title, as the app does
    const back = await Promise.all([continueAndSettle(d, d.A), continueAndSettle(d, d.B)]);
    let ok = await d.until(() => synced(d), { max: 2400 });
    await d.step(600);
    t.check('both apps restart, meet at the title and press Continue: they go on from joint save 2', back[0] >= 0 && back[1] >= 0 && ok >= 0 && (await joint(d.A)) === 2 &&
      (await joint(d.B)) === 2 && (await money()) === '2000/2000', `back ${back}, together ${ok}; ${await now()}`);
    t.check('and a checkpoint of it is filed', (await filedAt(2)) >= 0, await now());

    await filing(false);
    await setMoney(3000);
    t.check('joint save 3 with no checkpoint', (await save(3)) && (await newest(d.A)).endsWith(' 2'), await now());
    await d.A.lua('coop.client.save:set_money(3333); return "ok"'); // the host plays on
    await filing(true);
    await d.B.lua('coop.client:leave(); return "ok"');
    await d.step(60);
    await d.B.reset();
    const code = await d.A.lua('return tostring(coop.client.room)');
    await d.B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.B)}); return "ok"`);
    const b = await continueGame(d, d.B);
    let told = -1;
    for (let i = 0; i < 90 && (await inOverworld(d.A)); i++) { // the text that says it, until the host's game goes back
      if ((await step(d.A))?.ui === UI.SAY) { told = i; await tap(d, d.A, KEY.A); }
      await d.step(20);
    }
    const a = (await inOverworld(d.A)) ? -2 : await continueGame(d, d.A);
    ok = await d.until(() => synced(d), { max: 2400 });
    await d.step(600);
    t.check('only the guest restarts: both go back to joint save 3 and no further', b >= 0 && ok >= 0 && (await joint(d.A)) === 3 && (await joint(d.B)) === 3 &&
      (await money()) === '3000/3000', `guest back ${b}, host told ${told}, host back ${a}, together ${ok}; ${await now()}`);
    t.check('and a checkpoint of it is filed too', (await filedAt(3)) >= 0, await now());
  } finally { await d.close(); }
}
