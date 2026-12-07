// SPDX-License-Identifier: GPL-3.0-or-later

// starter-ball-sync: the ball a player took in Oak's lab disappears at once on the
// partner's screen. Both players stand in the lab on the same map; A (the host) takes a ball; while the two stay there, B's copy of
// that ball object must be removed (the hide flag arrives and the engine's own removeobject path hides the live object), and the
// other two balls stay. Without the fix the flag reaches B but the object stays on screen until the map reloads.
//   - the lab's ball: A takes ball 2 (Charmander on FireRed, the third ball on Radical Red); B's object of that tile is gone within
//     a bound, its hide flag is set, the other two balls are still there, and B is free (no script left stuck).
// Invented memory setup: frlg-starters-pick's (the lab's var 1, Oak shown, both warped to the lab's door).
//   COOP_ROM=<FireRed or Radical Red> [COOP_PATCH=<hack>] COOP_LOCAL=.local-<id> node harness/run.mjs starter-ball-sync
export const unlocked = true;
import { KEY } from '../lib/emu.mjs';
import { A, pos, flag } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { atTheLab, toBall, openBall, hostGives, free, st } from './frlg-starters-pick.mjs';
import { objects } from './npc-sync-walkers.mjs';

export const title = 'FireRed lab: the ball the host took disappears live on the guest\'s screen (no map reload)';

const LAB = PLACE.lab;
const BOUND = 600; // frames: the flags travel every 20 frames; ten seconds would be a map reload's worth

export default async function (t, states) {
  if (!LAB || !LAB.balls) { t.note('no lab on this game'); return; }
  const d = await atTheLab(t, states);
  try {
    // objects() reads the map tile (player tile minus the 7 border): the ball objects stand one row above LAB.balls, the tiles the player talks from
    const at = (objs, [x, y]) => Object.entries(objs).filter(([, o]) => o.x === x && o.y === y - 1).map(([l]) => Number(l));
    const ball = (objs, i) => at(objs, LAB.balls[i]);
    const before = await objects(d.B);
    t.check('before the pick the three balls are live objects in B\'s copy of the lab', [0, 1, 2].every((i) => ball(before, i).length === 1),
      [0, 1, 2].map((i) => ball(before, i).join('/') || 'none').join(', '));
    await toBall(d, d.A, 2);
    await openBall(d, d.A, 2);
    await d.A.press(KEY.A, 4, 10); await d.step(60);
    await hostGives(d);
    const fa = await flag(d.A, 0x28 + 2);
    t.check('the host\'s game set the ball\'s hide flag (the take went through)', fa === 1, `flag ${fa}`);
    const n = await d.until(async () => ball(await objects(d.B), 2).length === 0, { max: BOUND });
    const objsB = await objects(d.B);
    t.check('B: the taken ball\'s object disappears while both stay on the map', n >= 0,
      n >= 0 ? `${n} frames` : `still live after ${BOUND} frames: ${JSON.stringify(ball(objsB, 2))}; B flag ${await flag(d.B, 0x28 + 2)}; ${await st(d.B)}`);
    t.check('B: the hide flag is set too', (await flag(d.B, 0x28 + 2)) === 1);
    t.check('B: the other two balls are still there', ball(objsB, 0).length === 1 && ball(objsB, 1).length === 1,
      `ball 0 ${ball(objsB, 0)}, ball 1 ${ball(objsB, 1)}`);
    t.check('B is free (no script stuck by the removal)', await free(d.B), await st(d.B));

    // The guest takes a second ball while the host is still in its own pick script (the park: the host waits at the rival's walk).
    // The host's screen must show that ball vanish as soon as the guest's hide flag arrives, not when the host's script ends.
    await toBall(d, d.B, 0, 'above'); await openBall(d, d.B, 0);
    await d.B.press(KEY.A, 4, 10);
    const hostBusy = (await free(d.A)) ? 'free' : 'in a script';
    const m = await d.until(async () => (await flag(d.A, 0x28)) === 1 && ball(await objects(d.A), 0).length === 0, { max: BOUND });
    const objsA = await objects(d.A);
    t.check('A: the ball the guest took disappears on the host\'s screen while both stay on the map', m >= 0,
      m >= 0 ? `${m} frames (host ${hostBusy} at the guest's yes)` : `still live after ${BOUND} frames: ${JSON.stringify(ball(objsA, 0))}; A flag ${await flag(d.A, 0x28)}; host ${hostBusy}; ${await st(d.A)}`);
    t.check('A: the third ball is still there', ball(objsA, 1).length === 1, `ball 1 ${ball(objsA, 1)}`);
  } finally { await d.close(); }
}
