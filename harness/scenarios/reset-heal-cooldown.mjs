// SPDX-License-Identifier: GPL-3.0-or-later

// reset-heal-cooldown: A heals its party from the menu, which starts the cooldown, resets without saving and picks CONTINUE:
// the loaded game has not healed, so it can heal at once.
// Invented memory setup (it does not exist in the game): A's Pokémon is built by the bench and saved before joining, and the
// cooldown is the longest one (900 s), so the reload cannot outlast it.
import { givePokemon } from '../lib/game.mjs';
import { cases, savedPair, softReset, reload, STRONG } from './reset-partner-waits.mjs';

export const title = 'the Heal cooldown of the lost game does not count in the loaded one';
export const unlocked = true;

const heal = (e) => e.lua('local ok, why = coop.client:heal_party(); return tostring(ok) .. " " .. tostring(why)');

export default async function (t, states) {
  await cases(t, [['cooldown', async (keep) => {
    const d = keep(await savedPair(states, (x) => givePokemon(x.A, STRONG)));
    await d.A.lua('coop.client:set_rule("conv_heal", true); coop.client:set_rule("conv_heal_cooldown", 900)');
    await d.step(60);
    const first = await heal(d.A);
    await d.step(120);
    const second = await heal(d.A);
    t.check('A heals, and a second heal is refused while it cools down (precondition)', first.startsWith('true') && second === 'false cooldown',
      `first ${first}, second ${second}`);
    await softReset(d, d.A);
    t.check('A picks CONTINUE (precondition)', await reload(d, d.A));
    await d.step(60);
    const after = await heal(d.A);
    t.check('the loaded game heals at once', after.startsWith('true'), after);
    return d;
  }]]);
}
