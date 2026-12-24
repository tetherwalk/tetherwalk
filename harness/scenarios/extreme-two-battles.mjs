// SPDX-License-Identifier: GPL-3.0-or-later

// extreme-two-battles: Extreme mode, the same route pair fought twice in a row (the trainer's flag is cleared in between and A talks
// to him again). The second battle starts, is won and pays as the first, and both are free after it. Invented memory setup: one
// strong Pokémon each.
import { Duo } from '../lib/duo.mjs';
import { givePokemon, inOverworld, flag, clearFlag, setRule, A as SYM } from '../lib/game.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';
import { fight, settle } from './trio-reserve-replaces-fighter.mjs';

export const title = 'Extreme: a second pair battle right after the first starts, ends and pays the same';
export const unlocked = true;

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const { A, B } = d;
    const strong = { level: 100, exp: 1059860, hp: 999, stat: 999, moves: [[33, 35]], ...PLACE.pair.strong };
    await givePokemon(A, { ...strong, species: SPECIES.TREECKO });
    await givePokemon(B, { ...strong, species: SPECIES.MUDKIP });
    await setRule(d, 'ai_level', 'extreme');
    const level = () => A.lua('return tostring(coop.client:_rules().ai_level)');
    await d.step(300);
    const money = async (e) => Number(await e.lua('return coop.client.save:money()'));
    const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
    const paid = [];
    for (const n of [1, 2]) {
      if (n === 1) for (const [dir, k] of PLACE.trainer.sight) await d.walk(A, dir, k);
      else {
        for (const e of d.all) { await clearFlag(e, PLACE.trainer.flag); await clearFlag(e, 0x500 + PLACE.pair.b); }
        await d.step(120);
      }
      const m = [await money(A), await money(B)];
      for (let i = 0; i < 60 && (await pairState(A)) !== 'battle'; i++) { await A.press(1, 4, 4); await d.step(14); }
      const went = (await pairState(A)) === 'battle' && (await d.until(async () => (await pairState(B)) === 'battle', { max: 900 })) >= 0;
      t.check(`(${n}) both are in the pair battle, on Extreme`, went && (await level()) === 'extreme', `A ${await pairState(A)}, B ${await pairState(B)}; level ${await level()}`);
      const over = went && (await fight(d, [A, B]));
      const settled = await settle(d, [A, B]);
      await d.step(300);
      paid.push([(await money(A)) - m[0], (await money(B)) - m[1]]);
      const free = [];
      for (const e of d.all) free.push((await inOverworld(e)) && (await e.r8(SYM.sLockFieldControls)) === 0 && (await pairState(e)) === 'nil');
      t.check(`(${n}) it is won and both are free`, over && settled >= 0 && (await flag(A, PLACE.trainer.flag)) === 1 && free.every(Boolean),
        `over ${over}, settled ${settled}, flag ${await flag(A, PLACE.trainer.flag)}, free ${free.join('/')}`);
    }
    t.check('the second pays each player what the first did', paid[0][0] > 0 && JSON.stringify(paid[0]) === JSON.stringify(paid[1]), JSON.stringify(paid));
  } finally { await d.close(); }
}
