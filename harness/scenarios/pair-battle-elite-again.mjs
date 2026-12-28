// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-elite-again: an Elite Four member beaten by both, who then lose to the next one, is battled again by the partner. His
// script never asks whether he is beaten (trainerbattle_no_intro), so his mark is still set at the second battle; the partner's game took
// that for the battle just won and ended the script: he said his words and nothing followed, for good.
// Invented memory setup: both warped into the room with the League's scene already seen, one strong Pokemon each, and the lost battle
// itself is not played: the Elite Four's own flags are cleared in both games, which is what the way back into the League leaves.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { flag, clearFlag, setVar, giveOwn, inOverworld } from '../lib/game.mjs';
import { K, PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { look } from '../lib/bot.mjs';
import { fightToEnd, last, pairState, strong } from './pair-battle-switches.mjs';

export const title = 'an Elite Four member beaten together is battled again after a loss, asked by the partner';
export const unlocked = true;
export const skip = () => (PLACE.elite ? null : 'the first Elite Four member is not set up for this game');

const SWIFT = 129; // hits both foes and never misses

export default async function (t, states) {
  const L = PLACE.elite, MARK = K.TRAINER_FLAGS_START + L.id;
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  const marks = async () => [await flag(d.A, MARK), await flag(d.B, MARK), await flag(d.A, L.flag), await flag(d.B, L.flag)].map(Number).join('');
  // each presses through its own lines until both are free
  const settle = async () => {
    for (let i = 0, calm = 0; i < 300 && calm < 3; i++) {
      calm = 0;
      const busy = [];
      for (const e of d.all) if (!(await look(e)).free) busy.push(e);
      if (!busy.length) calm = 3;
      for (const e of busy) await e.keys(KEY.A);
      await d.step(4); for (const e of busy) await e.keys(0); await d.step(14);
    }
  };
  const talk = async (e, other) => {
    await teleport(d, other, L.group, L.map, ...L.b);
    await teleport(d, e, L.group, L.map, ...L.a);
    await e.press(KEY.UP, 4, 4); await d.step(20);
    for (let i = 0; i < 100 && (await pairState(e)) === 'nil'; i++) { await e.press(KEY.A, 4, 4); await d.step(14); }
    return (await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1800 })) >= 0;
  };
  try {
    await d.connect();
    const S = PLACE.gym?.species ?? [277, 280, 283], mon = { level: 60, exp: 211060, hp: 700, stat: 600 };
    await giveOwn(d.A, strong(S[0], [[SWIFT, 60], [SWIFT, 60]], mon));
    await giveOwn(d.B, strong(S[2], [[SWIFT, 60], [SWIFT, 60]], mon));
    for (const e of d.all) await setVar(e, L.state, 1);
    await d.step(60);

    const first = await talk(d.A, d.B);
    await fightToEnd(d);
    await settle();
    const told = await d.until(async () => (await marks()) === '1111', { max: 1200 });
    t.check(`${L.name} asked by A: a pair battle, won, and beaten in both games`, first && (await last(d.A)) === '1' && (await last(d.B)) === '1' && told >= 0,
      `started ${first}, results ${await last(d.A)} ${await last(d.B)}, marks ${await marks()}; ${await d.diag()}`);

    // the wait for A's word is over long before two players come back to the League
    await d.until(async () => (await d.B.lua('local c = coop.client; return tostring(not c.won_wait or c.frame > c.won_wait.till + 60)')) === 'true', { max: 1200 });
    for (const e of d.all) await clearFlag(e, L.flag);
    await d.step(120);
    const before = await marks(), from = d.B.logs.length;
    const again = await talk(d.B, d.A);
    t.check(`${L.name} asked by B, his mark still set: battled again by both`, before === '1100' && again,
      `marks before ${before}, started ${again}; B in the world ${await inOverworld(d.B)}; ${d.B.logs.slice(from).filter((l) => /trainer battle/.test(l)).join(' | ')}; ${await d.diag()}`);
  } finally { await d.close(); }
}
