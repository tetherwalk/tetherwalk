// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-pick-host-quits: a host who takes a fossil or a Dojo prize, leaves on purpose and comes back. The relay promotes the
// guest to host; the claim table is keyed "h"/"g", so the promoted game held the old host's claim as its own: its YES on the
// same object was granted and both players had it. Now the promoted game keeps only its own claim.
// Invented memory setup: frlg-dojo-pick's (two new games, a level 100 lead and a Repel, the trigger off, warped next to the
// objects). Only on a game with PLACE.dojo / PLACE.fossils (FireRed, LeafGreen; Radical Red).
import { KEY } from '../lib/emu.mjs';
import { flag, bagCount, partyMon } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { atThePlace, pickAlone, playOut, face } from './frlg-dojo-pick.mjs';
import { confirming, refusal, awaitConfirm, sayNo, st } from './frlg-starters-pick.mjs';

export const title = 'FireRed: a fossil or a Dojo prize stays its owner\'s after the host leaves and comes back';

async function run(t, states, P, what, label) {
  const d = await atThePlace(t, states, P, 0, 0, label, { late: true });
  const ask = (e, code) => e.lua(`return tostring(${code})`);
  try {
    const alone = (await pickAlone(d, d.A, 0)) && (await playOut(d, d.A, P));
    t.check(`${label} A, the host to be, takes the ${P.names[0]}`, alone && (await what.got(d.A, 0)), await what.show(d.A));
    await d.connect();
    await d.step(600);
    const code = await ask(d.A, 'coop.client.room');
    await d.A.lua('coop.leave(); return ""');
    const promoted = await d.until(async () => (await ask(d.B, 'coop.client.is_host')) === 'true', { max: 1200 });
    await d.step(300);
    await d.A.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.A)}); return ""`);
    const ok = await d.until(async () => (await ask(d.A, 'coop.client.partner_present')) === 'true' &&
      (await ask(d.B, 'coop.client.partner_present')) === 'true', { max: 1200 });
    await d.step(600);
    t.check(`${label} A leaves, B is promoted, A comes back as its guest`, promoted >= 0 && ok >= 0 && (await ask(d.A, 'coop.client.is_host')) === 'false',
      `promoted after ${promoted}, back after ${ok}`);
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
      `A ${await what.show(d.A)}; B ${await what.show(d.B)} ${await st(d.B)}`);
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
