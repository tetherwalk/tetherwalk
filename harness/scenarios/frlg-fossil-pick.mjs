// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-fossil-pick: Mt. Moon's Dome and Helix fossils are an exclusive pick in the field,
// like Oak's balls (frlg-starters-pick) and the dojo's (frlg-dojo-pick): both choose at the same time, the first to confirm a fossil has it, the partner's
// YES on it is refused and they take the other one. The give is inline in each fossil's script, after its yes/no: both wait for
// each other at the short delay after "obtained", before Miguel walks to the other fossil and the shared
// FLAG_GOT_FOSSIL_FROM_MT_MOON is set (the park, after this player's YES only). FLAG_GOT_DOME_FOSSIL / FLAG_GOT_HELIX_FOSSIL are
// each player's own (Cinnabar's lab reads which fossil this player has).
// Two runs, as frlg-dojo-pick: (1) the same fossil (Dome) on the same frame; (2) both at once on the two fossils.
// Pass = both get control back with the done flag set, each has its fossil (bag and own flag) and not the other one, someone
// parked and both went on together, the fossils' hide flags and the done flag equal in both games.
// Invented memory setup (it does not exist in the game): two new games, each with a level 100 lead and a Repel, Mt. Moon B2F's
// var 1 (Miguel's trigger off), warped next to the fossils. Only on a game with PLACE.fossils (FireRed).
import { flag, bagCount } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { pickRuns, atThePlace } from './frlg-dojo-pick.mjs';
import { KEY } from '../lib/emu.mjs';
import { awaitConfirm } from './frlg-starters-pick.mjs';

export const title = 'FireRed Mt. Moon: the Dome / Helix fossils picked like the starters, each player keeps their own';

export default async function (t, states) {
  const P = PLACE.fossils;
  if (!P) { t.note('not on this game: no PLACE.fossils (Emerald has no Mt. Moon pick)'); return; }
  t.note('invented setup: two new games with a level 100 lead and a Repel, Mt. Moon B2F\'s var 1, warped next to the fossils');
  await pickRuns(t, states, P, {
    got: async (e, i) => (await bagCount(e, P.items[i])) === 1 && (await flag(e, P.own[i])) === 1,
    show: async (e) => `bag ${await bagCount(e, P.items[0])}/${await bagCount(e, P.items[1])} own flags ${await flag(e, P.own[0])}${await flag(e, P.own[1])}`,
  });
  // (3) one picks before the other has said anything, as two people who walk up one after the other: the fossil is not
  // delivered to the partner, who is still standing by the other one
  const d = await atThePlace(t, states, P, 0, 1, '(3)');
  try {
    await d.A.press(KEY.A, 4, 4);
    await awaitConfirm(d, [[d.A, 0]]);
    await d.step(30);
    await d.A.press(KEY.A, 4, 40); // YES in A only
    for (let k = 0; k < 4; k++) { await d.A.press(KEY.A, 4, 60); await d.step(240); }
    const a = await bagCount(d.A, P.items[0]), b = await bagCount(d.B, P.items[0]);
    t.check(`(3) A takes the ${P.names[0]} first: A has it, B is not given one`, a === 1 && b === 0, `A ${a}, B ${b}`);
  } finally { await d.close(); }
}
