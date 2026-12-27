// SPDX-License-Identifier: GPL-3.0-or-later

import { copyFileSync } from 'node:fs';
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { flag, bagCount, partyMon } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';
import { atThePlace, pickAlone, playOut, face } from './frlg-dojo-pick.mjs';
import { confirming, refusal, awaitConfirm, sayNo, st } from './frlg-starters-pick.mjs';
import { saveFromMenu, joint, synced } from './joint-save.mjs';

export const title = 'FireRed: a fossil or a Dojo prize stays its owner\'s after both apps are opened again';

async function run(t, states, P, what, label) {
  let d = await atThePlace(t, states, P, 0, 0, label, { late: true });
  try {
    const alone = (await pickAlone(d, d.A, 0)) && (await playOut(d, d.A, P));
    t.check(`${label} A, not connected, takes the ${P.names[0]}`, alone && (await what.got(d.A, 0)), await what.show(d.A));
    await d.connect();
    await d.step(600);
    const saved = await saveFromMenu(d, d.A);
    await d.step(300);
    t.check(`${label} B joins and the two save`, saved.frames >= 0 && (await joint(d.A)) === (await joint(d.B)) && (await joint(d.A)) > 0,
      `joint ${await joint(d.A)}/${await joint(d.B)}`);
    const sav = {};
    for (const w of ['A', 'B']) { sav[w] = join(d[w].dir, `pick.sav`); copyFileSync(d[w].sav, sav[w]); }
    await d.close();
    d = await Duo.start({ savA: sav.A, savB: sav.B, checkpoints: 'keep' });
    const back = await Promise.all([continueAndSettle(d, d.A), continueAndSettle(d, d.B)]);
    await d.connect();
    const ok = await d.until(() => synced(d), { max: 2400 });
    await d.step(600);
    t.check(`${label} both apps opened again, Continue, connected`, back[0] >= 0 && back[1] >= 0 && ok >= 0 && (await what.got(d.A, 0)) && !(await what.got(d.B, 0)),
      `continue ${back}; A ${await what.show(d.A)}; B ${await what.show(d.B)}`);
    await face(d, d.B, P.b[0]);
    await d.B.press(KEY.A, 4, 4);
    const n = await awaitConfirm(d, [[d.B, 0]]);
    await d.step(30);
    await d.B.press(KEY.A, 4, 40);
    const c = await confirming(d.B), r = await refusal(d.B);
    t.check(`${label} B's YES on the ${P.names[0]} is refused: it is A's`, n >= 0 && c === '0' && r === 2 && !(await what.got(d.B, 0)),
      `confirm after ${n}; yes/no ${c} refuse ${r}; B ${await what.show(d.B)} ${await st(d.B)}`);
    if (c === '0') await sayNo(d, d.B);
    for (let k = 0; k < 6; k++) await d.B.press(KEY.B, 4, 30);
    await face(d, d.B, P.b[1]);
    const picked = (await pickAlone(d, d.B, 1)) && (await playOut(d, d.B, P));
    t.check(`${label} B takes the ${P.names[1]} instead`, picked && (await what.got(d.B, 1)) && !(await what.got(d.B, 0)) && (await what.got(d.A, 0)) && !(await what.got(d.A, 1)),
      `A ${await what.show(d.A)}; B ${await what.show(d.B)} ${await st(d.B)} ${d.B.logs.filter((l) => /field pick/.test(l)).slice(-4).join(' | ')}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (!PLACE.dojo && !PLACE.fossils) { t.note('not on this game: no exclusive pick in the field'); return; }
  t.note('invented setup: two new games with a level 100 lead and a Repel, the trigger off, warped next to the objects');
  const only = process.env.COOP_CASE;
  const species = async (e) => { const s = []; for (let i = 0; i < 6; i++) s.push((await partyMon(e, i)).species); return s; };
  if (PLACE.dojo && (!only || only === 'dojo')) {
    await run(t, states, PLACE.dojo, { got: async (e, i) => (await species(e)).includes(PLACE.dojo.species[i]), show: async (e) => `party ${(await species(e)).join(',')}` }, '(dojo)');
  }
  const F = PLACE.fossils;
  if (F && (!only || only === 'fossils')) {
    await run(t, states, F, {
      got: async (e, i) => (await bagCount(e, F.items[i])) === 1 && (await flag(e, F.own[i])) === 1,
      show: async (e) => `bag ${await bagCount(e, F.items[0])}/${await bagCount(e, F.items[1])}`,
    }, '(fossils)');
  }
}
