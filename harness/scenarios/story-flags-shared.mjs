// SPDX-License-Identifier: GPL-3.0-or-later

// story-flags-shared: the story is shared (flags and vars) live, in both directions, and merged on joining (union of flags;
// what the host says wins, as in A).
import { Duo } from '../lib/duo.mjs';
import { flag, setFlag, varGet, setVar } from '../lib/game.mjs';
import { flagId, PLACE } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'shared story (flags and vars live, and merge on joining)';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

// the active game's badge flags (lua/data/<dir>/flags.lua named) and a shared story milestone (PLACE.storyFlag)
const [BADGE1, BADGE2, FLAG_ONLY_A, FLAG_ONLY_B, BADGE5] = [1, 2, 3, 4, 5].map((n) => flagId(`FLAG_BADGE0${n}_GET`));
const STORY = PLACE.storyFlag;                            // BADGE03/04 (only A / only B): policy 1 (union)
const VAR_SHARED = 0x61;                                  // shared var (the host wins on joining)

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    // before connecting: each save has its own
    await setFlag(d.A, FLAG_ONLY_A); await setFlag(d.B, FLAG_ONLY_B);
    await setVar(d.A, VAR_SHARED, 9); await setVar(d.B, VAR_SHARED, 4);
    t.check('before joining each save only has its own', (await flag(d.A, FLAG_ONLY_B)) === 0 && (await flag(d.B, FLAG_ONLY_A)) === 0);
    await d.connect();
    await d.step(240);
    const fa = [await flag(d.A, FLAG_ONLY_A), await flag(d.A, FLAG_ONLY_B)], fb = [await flag(d.B, FLAG_ONLY_A), await flag(d.B, FLAG_ONLY_B)];
    t.check('on joining the flags are united (both saves end up with those of both)', fa[0] && fa[1] && fb[0] && fb[1], `A [${fa}] B [${fb}]`);
    const va = await varGet(d.A, VAR_SHARED), vb = await varGet(d.B, VAR_SHARED);
    t.check('on joining the shared var ends up as on the host (A=9)', va === 9 && vb === 9, `A=${va} B=${vb} (before A=9, B=4)`);
    t.check('the story-synced notice was shown', d.B.hasLog(msgRe('note.story_synced')), d.B.logs.find((l) => msgRe('note.story_synced').test(l)) ?? 'no notice in B');

    // live
    await setFlag(d.A, BADGE1);
    await d.until(async () => (await flag(d.B, BADGE1)) === 1, { max: 180 });
    t.check(`A sets badge 1 (${BADGE1}) and B receives it`, (await flag(d.B, BADGE1)) === 1, `flag ${BADGE1} in B = ${await flag(d.B, BADGE1)}`);
    const viaLua = await d.B.lua(`return coop.getflag(${BADGE1})`);
    t.check(`coop.getflag(${BADGE1}) in B returns 1`, viaLua === '1', viaLua);
    await d.B.lua(`coop.setflag(${BADGE2})`);
    await d.until(async () => (await flag(d.A, BADGE2)) === 1, { max: 180 });
    t.check(`B sets badge 2 (${BADGE2}) with coop.setflag and A receives it`, (await flag(d.A, BADGE2)) === 1, `flag ${BADGE2} in A = ${await flag(d.A, BADGE2)}`);
    await setFlag(d.A, STORY);
    await d.until(async () => (await flag(d.B, STORY)) === 1, { max: 180 });
    t.check(`a natural story milestone (flag ${STORY}) reaches B`, (await flag(d.B, STORY)) === 1);
    await setVar(d.A, (PLACE.sharedVar ?? 0x62), 3);
    await d.until(async () => (await varGet(d.B, (PLACE.sharedVar ?? 0x62))) === 3, { max: 180 });
    t.check('a shared var changed in A reaches B', (await varGet(d.B, (PLACE.sharedVar ?? 0x62))) === 3, `var 0x40${((PLACE.sharedVar ?? 0x62)).toString(16)} in B = ${await varGet(d.B, (PLACE.sharedVar ?? 0x62))}`);
    t.note('what the game does with a HIDE flag (an NPC that appears/disappears) after reloading the map is the game\'s own business: here we only check that the flag arrives');

    // disconnect B, progress in B, join again
    await d.B.lua('coop.leave()');
    await d.step(60);
    await setFlag(d.B, BADGE5);
    await d.B.lua(`coop.join("${await d.A.lua('return tostring(coop.client.room)')}", "127.0.0.1", ${d.port})`);
    await d.until(async () => (await flag(d.A, BADGE5)) === 1, { max: 600 });
    t.check('B disconnects, progresses and joins again: A receives the progress', (await flag(d.A, BADGE5)) === 1, `flag ${BADGE5} in A = ${await flag(d.A, BADGE5)}`);
  } finally { await d.close(); }
}
