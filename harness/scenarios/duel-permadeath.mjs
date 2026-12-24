// SPDX-License-Identifier: GPL-3.0-or-later

// duel-permadeath: a friendly duel (final-duel-link-battle's single) with permadeath and lives on. A's Pokémon faints in it:
// no death, no life lost, nothing boxed, in either game. Invented memory setup: as final-duel-link-battle.
import { Duo } from '../lib/duo.mjs';
import { givePokemon } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { champions, duelRuns, snap, onlyFirst, STRONG, WEAK } from './final-duel-link-battle.mjs';
import { rule, state, fmt } from './soul-link-pair-catch.mjs';

export const title = 'a friendly duel kills nobody and costs no life';
export const unlocked = true;

const tally = (e) => e.lua('local c = coop.client.challenge return c:fallen_count() .. " fallen, lives " .. tostring(c.lives)');

export default async function (t, states) {
  if (!PLACE.duel) { t.note('not on this game yet: no duel place'); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await champions(d);
    await givePokemon(d.A, { ...WEAK, species: PLACE.duel.weakA, slot: 0 });
    await givePokemon(d.B, { ...STRONG, species: PLACE.duel.strongB, slot: 0 });
    await onlyFirst(d.A); await onlyFirst(d.B);
    await rule(d, 'permadeath', true);
    await rule(d, 'lives', 3);
    await d.step(300);
    // the most fallen each game ever counts, in the battle too
    for (const e of d.all) await e.lua('_maxf = 0; callbacks:add("frame", function() _maxf = math.max(_maxf, coop.client.challenge:fallen_count()) end) return "ok"');
    t.note('invented setup: both champions, one Pokémon each (A weak, B strong); permadeath and 3 lives');
    const before = { A: await snap(d.A), B: await snap(d.B) };
    await d.A.lua('coop.client:duel_allow(1)');
    const r = await d.B.lua('return tostring(coop.duel(1))');
    t.check('B asks for the duel, single', r === 'true', r);
    await duelRuns(t, d, { format: 1, a: 2, b: 1, label: 'duel' }, before);
    await d.step(600);
    for (const [n, e] of [['A', d.A], ['B', d.B]]) {
      const s = await state(e), c = await tally(e), worst = await e.lua('return tostring(_maxf)');
      t.check(`${n} after the duel: nothing marked or boxed, no life lost, no fallen counted at any frame`,
        s.length === 1 && !s[0].marked && s[0].hp > 0 && c === '0 fallen, lives 3' && worst === '0', `${fmt(s)}; ${c}; most fallen ${worst}`);
    }
  } finally { await d.close(); }
}
