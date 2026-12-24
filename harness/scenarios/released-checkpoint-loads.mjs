// SPDX-License-Identifier: GPL-3.0-or-later

// released-checkpoint-loads: the update a player of a released package goes through. A pair runs that package's Lua and takes a joint checkpoint,
// both reopen with this build's Lua over the same .sav and checkpoint folder, and both games load the old checkpoint. Runs only when
// COOP_OLD_LUA names the coop_main.lua of an unpacked release (<package>/lua/coop_main.lua).
import { pos, posStr, inOverworld } from '../lib/game.mjs';
import { synced } from './joint-save.mjs';
import { msgRe } from '../lib/msg.mjs';
import { pairOn, bothUpdated, newest, cps, quiet, same } from './old-checkpoint-loads.mjs';

export const title = 'update from a released package: its joint checkpoint loads in both games of this build';

export function skip() {
  return process.env.COOP_OLD_LUA ? undefined : 'no COOP_OLD_LUA: the coop_main.lua of an unpacked released package';
}

export default async (t, states) => {
  const d = await pairOn(states, [process.env.COOP_OLD_LUA]);
  try {
    await d.connect();
    await d.until(() => synced(d), { max: 600 });
    const first = await d.until(async () => (await newest(d.A)) !== '' && (await newest(d.A)) === (await newest(d.B)), { max: 1200 });
    const id = await newest(d.A);
    const sa = await cps(d.A), atA = await pos(d.A), atB = await pos(d.B);
    t.check('(1) the released build takes a joint checkpoint in both games', first >= 0 && id !== '', `${first} frames; ${id || '-'}; fp ${JSON.stringify(sa.auto[0]?.fp)}`);
    const { walkedA, walkedB, from } = await bothUpdated(d, states);
    const back = await d.until(async () => (await inOverworld(d.A)) && (await inOverworld(d.B)) && (await newest(d.A)) === id &&
      (await newest(d.B)) === id && (await quiet(d)), { max: 2400 });
    await d.step(60);
    const pA = await pos(d.A), pB = await pos(d.B);
    t.check('(2) both apps updated: both games load the old checkpoint', back >= 0 && !d.A.crashed && !d.B.crashed,
      `${back} frames; newest A ${await newest(d.A)}, B ${await newest(d.B)} (want ${id})`);
    t.check('(2) both are where the checkpoint was taken, not where they had walked',
      same(pA, atA) && same(pB, atB) && !same(pA, walkedA) && !same(pB, walkedB),
      `A ${posStr(walkedA)} -> ${posStr(pA)} (checkpoint ${posStr(atA)}); B ${posStr(walkedB)} -> ${posStr(pB)} (checkpoint ${posStr(atB)})`);
    const refused = msgRe('note.cp_old_refused'), fail = msgRe('note.cp_load_fail');
    t.check('(2) nobody is told of a refusal or a failed load',
      !d.A.hasLog(refused, from.A) && !d.B.hasLog(refused, from.B) && !d.A.hasLog(fail, from.A) && !d.B.hasLog(fail, from.B), 'refusal/failure notices absent');
    const wB = await d.walk(d.B, 'DOWN', 1), wA = await d.walk(d.A, 'LEFT', 1);
    t.check('(2) both walk on from there', wB.y > pB.y && wA.x < pA.x, `B ${posStr(pB)} -> ${posStr(wB)}; A ${posStr(pA)} -> ${posStr(wA)}`);
  } finally { await d.close(); }
};
