// SPDX-License-Identifier: GPL-3.0-or-later

// pp-items-from-the-bag: the mod's hook on the item effect (trade_evo "also") leaves the other items as they were. An Ether and
// a PP Up used from the bag on the SECOND move act on that move only: the chosen move travels to the engine's function in a
// register the hook's jump could overwrite. With the rule at its default and at "also"; the partner idle.
// Invented memory setup (it does not exist in the game): the Pokemon and the items pocket holding one item.
import { Duo } from '../lib/duo.mjs';
import { givePokemon, PLAYER_PARTY } from '../lib/game.mjs';
import { rule } from './balance-exp-vs-solo.mjs';
import { useFirstItem } from './trade-evo-setting.mjs';
import { REC } from '../lib/addr.mjs';

export const unlocked = true;
export const title = 'an Ether and a PP Up from the bag act on the chosen move, with trade_evo "trade" and "also"';
export const skip = () => (REC.lacks.includes('trade_evo') ? `trade_evo is not offered on ${REC.id} (lua/data/roms.lua lacks)` : null);

const ETHER = 34, PP_UP = 69, POLIWHIRL = 61;
// a Pokemon with personality and trainer id 0: its data is in the clear, growth first and attacks second
const GROWTH = 32, ATTACKS = 44;

export default async function (t, states) {
  for (const value of ['trade', 'also']) {
    for (const [name, item, want] of [['Ether', ETHER, [5, 13, 0]], ['PP Up', PP_UP, [5, 11, 1 << 2]]]) {
      const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
      try {
        await givePokemon(d.A, { species: POLIWHIRL, level: 30, exp: 22000, hp: 90, stat: 60, moves: [[10, 5], [45, 3]] });
        await d.connect(); // the mod goes into a game when it joins a room
        await rule(d, 'trade_evo', `"${value}"`);
        await d.step(60);
        const r = await useFirstItem(d, d.A, item, null, 1);
        const pp = await d.A.rr(PLAYER_PARTY + ATTACKS + 8, 2);
        const got = [pp[0], pp[1], await d.A.r8(PLAYER_PARTY + GROWTH + 8)];
        t.check(`trade_evo "${value}": the ${name} acts on the second move only and is spent`, r.left === 0 && got.every((v, i) => v === want[i]),
          `PP ${got[0]}, ${got[1]} and PP bonus ${got[2]} (want ${want.join(', ')}), item left ${r.left}`);
      } finally { await d.close(); }
    }
  }
}
