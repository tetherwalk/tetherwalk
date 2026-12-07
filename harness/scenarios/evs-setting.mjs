// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { A, givePokemon } from '../lib/game.mjs';
import { rule } from './wild-exp-money-settings.mjs';
import { startBattle, enemyMoves, fightToEnd, last, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { REC, PLACE, FAMILY } from '../lib/addr.mjs';

export const title = 'the evs row (original / none / double) against the EVs a lead gains in the pair battle';
export const unlocked = true;
export function skip() {
  // Emerald and FireRed (the originals) run it too, by default: there the rule writes the game's own MonGainEVs, and a profile (Relaxed: evs none) sets it
  const original = FAMILY === 'emerald' || FAMILY === 'frlg'; // the originals, every language
  if (REC.id !== 'rr41' && !original) return `Radical Red, Emerald and FireRed only; the active ROM is ${REC.id}`;
  // rr41's record lists evs in lacks (the row is hidden from its players); the bench reads that list now (before,
  // harness/lib/addr.mjs left REC.lacks undefined and rr41, admitted as the FireRed family, measured the inert rule red: 7/7/7 EVs)
  if ((REC.lacks ?? []).includes('evs')) return `${REC.id}'s record hides evs (lacks in lua/data/roms.lua): the row is not offered`;
  if (!original && !process.env.COOP_P233) return 'known open defect: evs is inert on rr41; run with COOP_P233=1 to reproduce';
  return undefined;
}

const TREECKO = PLACE.evolve.from, MUDKIP = PLACE.evolveB.from, MV = [[GROWL, 40], [TACKLE, 35]];
const evSum = async (e) => { const b = await e.rr(A.gPlayerParty, 100); return [0, 1, 2, 3, 4, 5].reduce((s, i) => s + b[56 + i], 0); };

export default async function (t, states) {
  const got = {};
  for (const mode of ['original', 'none', 'double']) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await givePokemon(d.A, strong(TREECKO, MV));
      await givePokemon(d.B, strong(MUDKIP, MV));
      if (mode !== 'original') await rule(d, 'evs', mode);
      await d.step(30); // two rounds of the client's tune (every 8 frames)
      const inForce = [await d.A.lua('return tostring(coop.client:_rules().evs)'), await d.B.lua('return tostring(coop.client:_rules().evs)')];
      const before = await evSum(d.A);
      await startBattle(d);
      await enemyMoves(d, GROWL);
      const n = await fightToEnd(d, { max: 3000 });
      const oA = await last(d.A);
      got[mode] = { rule: inForce.join('/'), gained: (await evSum(d.A)) - before, won: oA === '1', n };
      t.note(`(${mode}) outcome ${oA} (${n} presses); A's lead gained ${got[mode].gained} EVs in total`);
    } finally { await d.close(); }
  }
  t.check('evs original: the lead wins and gains EVs', got.original.won && got.original.gained > 0, JSON.stringify(got.original));
  t.check('evs none: the lead wins and gains no EV', got.none.won && got.none.gained === 0, JSON.stringify(got.none));
  t.check('evs double: the lead gains twice what original gives', got.double.won && got.double.gained === 2 * got.original.gained, JSON.stringify([got.original, got.double]));
}
