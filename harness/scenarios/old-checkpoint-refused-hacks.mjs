// SPDX-License-Identifier: GPL-3.0-or-later

// old-checkpoint-refused-hacks: old-checkpoint-refused on Radical Red. A checkpoint of another build that would give a
// broken game (START menu, a script running, another mailbox layout) is refused in both games, cleanly and once, and both play on.
// The build that takes the first checkpoint is old-checkpoint-hacks's. The mid-script game is B talking to a nearby NPC (the hacks have no
// Littleroot trigger, shared-story-scenes); the rest is old-checkpoint-refused whole.
import { KEY } from '../lib/emu.mjs';
import { A, warpVia } from '../lib/game.mjs';
import { REC, PLACE } from '../lib/addr.mjs';
import { run } from './old-checkpoint-refused.mjs';
import { OLD } from './old-checkpoint-hacks.mjs';

export const title = 'checkpoints across builds on Radical Red: one that would give a broken game is refused in both, once';

export function skip() {
  if (!OLD[REC.id]) return `old-checkpoint-refused-hacks pins a past build for Radical Red only; the active ROM is ${REC.id}`;
  return undefined;
}

// B is put below PLACE.talk's NPC (the test teleport, invented setup, as npc-sync-talk) and talks to him: the first box is open, the script is running
export async function talkScene(d) {
  const { group, map, x, y } = PLACE.talk;
  await warpVia(d.B, group, map, x, y + 1, { adv: (n) => d.step(n) });
  await d.step(120);
  await d.B.keys(KEY.UP); await d.step(4); await d.B.keys(0); await d.step(20);
  for (let i = 0; i < 6 && (await d.B.r8(A.sGlobalScriptContextStatus)) === 2; i++) {
    await d.B.keys(KEY.A); await d.step(4); await d.B.keys(0); await d.step(14);
  }
  await d.step(30);
}

export default (t, states) => run(t, states, OLD[REC.id], talkScene);
