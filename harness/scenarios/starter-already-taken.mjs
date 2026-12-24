// SPDX-License-Identifier: GPL-3.0-or-later

// starter-already-taken: the second player presses on the starter the partner already has. The stub refuses the press with a
// sound only; the player is also told why, once per press. Emerald (bpee): Birch's bag, A on the ball and YES on its confirm.
// FireRed (bpre): Oak's table offers no yes/no on a taken ball (the shared starter); the Fighting Dojo does, and its YES is told.
// Invented memory setups (they do not exist in the game): those of starters-in-parallel (Emerald) and frlg-starters-pick (FireRed).
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { PLACE } from '../lib/addr.mjs';
import { A, pos, posStr, warpVia, setVar } from '../lib/game.mjs';
import { msgAny } from '../lib/msg.mjs';
import { atTheLab, toBall, openBall, sayNo, refusal, confirming, st, hostGives, awaitConfirm } from './frlg-starters-pick.mjs';
import { clearFlag, FLAG, VAR } from './starters-in-parallel.mjs';
import { atThePlace } from './frlg-dojo-pick.mjs';

export const unlocked = true;
export const title = 'the partner already has that starter: the second player is told why, once per press';

const told = (e, from) => e.logs.slice(from).filter((l) => msgAny(['note.pick_taken']).test(l)).length;

// A presses `key` and lets the game run
async function press(d, e, key, hold = 4, wait = 40) {
  await e.keys(key); await d.step(hold); await e.keys(0); await d.step(wait);
}

// The starter screen's selection, or -1 when it is not waiting on the balls
async function choosing(e) {
  const b = await e.rr(A.gTasks, 16 * 0x28);
  for (let i = 0; i < 16; i++) {
    if (b.readUInt32LE(i * 0x28) === (A.Task_HandleStarterChooseInput | 1) && b[i * 0x28 + 4]) return b.readInt16LE(i * 0x28 + 8);
  }
  return -1;
}

async function emerald(t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect();
  for (const e of [d.A, d.B]) {
    for (const f of [FLAG.BAG, FLAG.BIRCH_BATTLE, FLAG.ZIGZAGOON]) await clearFlag(e, f);
    await setVar(e, VAR.ROUTE101, 2);
  }
  await warpVia(d.B, 0, 16, 8, 14, { adv: (n) => d.step(n) });
  await warpVia(d.A, 0, 16, 7, 15, { adv: (n) => d.step(n) });
  await d.step(60);
  await d.A.press(KEY.UP, 2, 10); await d.step(10);
  await d.A.press(KEY.A, 4, 4);
  const open = await d.until(async () => (await choosing(d.A)) >= 0 && (await choosing(d.B)) >= 0, { max: 900 });
  t.check('the starter choice opens in both games', open >= 0, `${open} frames; ${posStr(await pos(d.A))} ${posStr(await pos(d.B))}`);
  await d.step(30);
  const from = d.B.logs.length, fromA = d.A.logs.length;
  // both A on Torchic on the same frame: the host's claim wins, the guest is left on the confirm
  await d.A.keys(KEY.A); await d.B.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(90);
  t.check('the guest is on the confirm of the taken ball, and nothing was said yet', (await refusal(d.B)) === 2 && told(d.B, from) === 0,
    `refusal ${await refusal(d.B)}, told ${told(d.B, from)}`);
  await press(d, d.B, KEY.A, 30);
  t.check('YES on the taken ball: told once, also with the button held', told(d.B, from) === 1, `told ${told(d.B, from)}`);
  await d.B.shot(join(LOCAL, 'shots', 'starter-taken-confirm.png'));
  await press(d, d.B, KEY.B);
  await d.step(60);
  t.check('NO: back on the balls, nothing more said', (await choosing(d.B)) === 1 && told(d.B, from) === 1,
    `selection ${await choosing(d.B)}, told ${told(d.B, from)}`);
  await press(d, d.B, KEY.A);
  await press(d, d.B, KEY.A);
  t.check('A on the taken ball: told once per press', told(d.B, from) === 3 && (await choosing(d.B)) === 1,
    `selection ${await choosing(d.B)}, told ${told(d.B, from)}`);
  await d.B.shot(join(LOCAL, 'shots', `starter-taken-${PLACE.lab ? 'lab' : 'bag'}.png`));
  await press(d, d.B, KEY.RIGHT, 4, 90);
  await press(d, d.B, KEY.A, 4, 90);
  t.check('a free ball opens its confirm and says nothing', (await choosing(d.B)) < 0 && told(d.B, from) === 3,
    `selection ${await choosing(d.B)}, told ${told(d.B, from)}`);
  t.check('the player who has the ball is told nothing', told(d.A, fromA) === 0, `told ${told(d.A, fromA)}`);
  await d.close();
}

// FireRed's lab: the shared starter. The guest's talk opens no yes/no until the host has its starter; what the guest meets then
async function firered(t, states) {
  const d = await atTheLab(t, states);
  await toBall(d, d.A, 1);
  await toBall(d, d.B, 1, 'above');
  await openBall(d, d.A, 1);
  await press(d, d.A, KEY.A, 4, 60);
  const given = await hostGives(d);
  await d.step(90);
  const from = d.B.logs.length, fromA = d.A.logs.length;
  await d.B.press(KEY.A, 4, 4); await d.step(90);
  const cb = await confirming(d.B), rb = await refusal(d.B);
  await d.B.shot(join(LOCAL, 'shots', 'starter-taken-lab.png'));
  t.note(`after the host's pick (${given}), the guest's talk to that ball: yes/no ${cb}, refusal ${rb}, ${await st(d.B)}`);
  if (cb === 'nil') {
    t.check('the taken ball offers no yes/no', true, '');
  } else {
    t.check('the guest is on the yes/no of the taken ball, and nothing was said yet', rb === 2 && told(d.B, from) === 0,
      `refusal ${rb}, told ${told(d.B, from)}`);
    await press(d, d.B, KEY.A, 30);
    t.check('YES on the taken ball: told once, also with the button held', told(d.B, from) === 1, `told ${told(d.B, from)}`);
    await press(d, d.B, KEY.A);
    t.check('the next press is told again', told(d.B, from) === 2, `told ${told(d.B, from)}`);
    await sayNo(d, d.B);
    t.check('NO leaves the ball with nothing more said; the other player heard nothing', told(d.B, from) === 2 && told(d.A, fromA) === 0,
      `told B ${told(d.B, from)}, A ${told(d.A, fromA)}`);
  }
  await d.close();
}

// FireRed's other talked-to picks (the Fighting Dojo): both yes/no are open, the host confirms, the guest's YES is refused
async function dojo(t, states) {
  const d = await atThePlace(t, states, PLACE.dojo, 0, 0, 'dojo');
  await d.A.press(KEY.A, 4, 4); await d.B.press(KEY.A, 4, 4);
  await awaitConfirm(d, [[d.A, 0], [d.B, 0]]);
  await d.step(60);
  const from = d.B.logs.length, fromA = d.A.logs.length;
  t.check('dojo: the guest is on the yes/no of the same ball, refused, and nothing was said yet',
    (await refusal(d.B)) === 2 && told(d.B, from) === 0, `refusal ${await refusal(d.B)}, told ${told(d.B, from)}`);
  await press(d, d.B, KEY.A, 30);
  t.check('dojo: YES on the taken ball: told once, also with the button held', told(d.B, from) === 1, `told ${told(d.B, from)}`);
  await press(d, d.B, KEY.A);
  t.check('dojo: the next press is told again', told(d.B, from) === 2, `told ${told(d.B, from)}`);
  await d.B.shot(join(LOCAL, 'shots', 'starter-taken-dojo.png'));
  await sayNo(d, d.B);
  t.check('dojo: NO leaves the ball with nothing more said; the other player heard nothing',
    told(d.B, from) === 2 && told(d.A, fromA) === 0, `told B ${told(d.B, from)}, A ${told(d.A, fromA)}`);
  await d.close();
}

export default async function (t, states) {
  if (!PLACE.lab) return emerald(t, states);
  await firered(t, states);
  if (PLACE.dojo) await dojo(t, states);
}
