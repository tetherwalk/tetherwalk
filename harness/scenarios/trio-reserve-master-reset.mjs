// SPDX-License-Identifier: GPL-3.0-or-later

// trio-reserve-master-reset: three players, a trio pair battle under way, and the master (A, who sends the reserve its part)
// resets its game. The reserve's lend ends at once (the master's `rb` with x), not after the grace for a master that says
// nothing. Setup: trio-reserve-replaces-fighter, fighters with Growl only so that the battle is still on when the reset comes.
import { PLACE, sym } from '../lib/addr.mjs';
import { lua, TANK, STRONG, start, toBattle } from './trio-reserve-replaces-fighter.mjs';

export const title = 'the master resets in the middle of a trio battle: the reserve gets its closing at once';
export const unlocked = true;

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const d = await start(states, { a: TANK, b: TANK, c: STRONG });
  try {
    const { A, C } = d;
    if ((await toBattle(t, d, 1)) < 0) return;
    const turn = sym('HandleTurnActionSelectionState'), main = sym('gBattleMainFunc');
    const at = await d.until(async () => ((await A.r32(main)) & ~1) === turn, { max: 9000 });
    await d.step(60);
    t.check('the battle is at its first turn', at >= 0, `${at} frames`);
    await A.reset();
    const freed = await d.until(async () => (await lua(C, 'coop.client.lend')) === 'nil', { max: 600 });
    t.check('the reserve C is let go within 10 s of the reset', freed >= 0, `${freed} frames; lend ${await lua(C, 'coop.client.lend and coop.client.lend.state')}`);
    t.check('C heard from the master that nothing comes back', C.logs.some((l) => l.includes('nothing comes back')), '');
  } finally { await d.close(); }
}
