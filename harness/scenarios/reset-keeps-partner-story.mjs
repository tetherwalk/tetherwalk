// SPDX-License-Identifier: GPL-3.0-or-later

// reset-keeps-partner-story: both save together; A then sets a badge and a story var, which B receives; A resets the console without
// saving and picks CONTINUE on the save that lacks them. The loaded save's older values are not writes of A's story: B's game
// keeps the badge and the var. The pair then ends as reset-without-saving does: B's game says it goes back to the last joint save,
// and after its CONTINUE both games hold that save's values (neither has the badge or the var: nobody saved them).
import { KEY } from '../lib/emu.mjs';
import { flag, setFlag, setVar, varGet, inOverworld } from '../lib/game.mjs';
import { bothAt, SCENE_GIFT } from './shared-hm-tm-key-items.mjs';
import { step, UI } from './pair-trade.mjs';
import { synced, joint, lua, tap, saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { flagId } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'a reset to a save without the partner\'s story: the partner keeps it until both go back to the joint save';
export const unlocked = true;

const SPOT = SCENE_GIFT;
export const skip = () => (SPOT ? undefined : 'this game has no story NPC gift spot (harness/lib/addr.mjs PLACE.gifts)');
const BADGE = flagId('FLAG_BADGE05_GET');
const VAR = 0x61; // a shared story var (story-flags-shared's)

export default async function (t, states) {
  const d = await bothAt(states, SPOT.group, SPOT.map, SPOT.a, SPOT.b);
  try {
    const has = async (e) => `badge ${await flag(e, BADGE)}, var ${await varGet(e, VAR)}`;
    await d.until(() => synced(d), { max: 600 });
    const saved = await saveFromMenu(d, d.B);
    const was = [await flag(d.A, BADGE), await varGet(d.A, VAR)];
    t.check('joint save 1 without the badge', saved.frames >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1 && !was[0] && was[1] !== 7,
      `${saved.frames} frames; A ${await has(d.A)}; B ${await has(d.B)}`);

    await setFlag(d.A, BADGE);
    await setVar(d.A, VAR, 7);
    await d.until(async () => (await flag(d.B, BADGE)) === 1 && (await varGet(d.B, VAR)) === 7, { max: 600 });
    t.check('after the save A wins a badge and a story var; B receives both', (await flag(d.B, BADGE)) === 1 && (await varGet(d.B, VAR)) === 7, `B ${await has(d.B)}`);

    const fromB = d.B.logs.length;
    await d.A.reset();
    const aBack = await continueGame(d, d.A);
    t.check('A resets and picks CONTINUE: its game is the save without them', aBack >= 0 && (await flag(d.A, BADGE)) === 0, `A back ${aBack}; A ${await has(d.A)}`);
    t.check('B keeps the badge and the var', (await flag(d.B, BADGE)) === 1 && (await varGet(d.B, VAR)) === 7, `B ${await has(d.B)}`);
    const told = await d.until(async () => (await lua(d.B, 'coop.client.must_reload')) === 'true', { max: 1200 });
    t.check('B\'s game says it goes back to the last joint save', told >= 0 && d.B.hasLog(msgRe('note.cp_peer_back'), fromB),
      `told ${told}; A ${await has(d.A)}; B ${await has(d.B)}`);

    for (let i = 0; i < 30 && (await inOverworld(d.B)); i++) {
      if ((await step(d.B))?.ui === UI.SAY) await tap(d, d.B, KEY.A);
      await d.step(20);
    }
    const bBack = await continueGame(d, d.B);
    await d.until(() => synced(d), { max: 1800 });
    await d.step(300); // nothing may come late
    const end = [await flag(d.A, BADGE), await varGet(d.A, VAR), await flag(d.B, BADGE), await varGet(d.B, VAR)];
    t.check('after B\'s CONTINUE both are together on joint save 1 with the same story', bBack >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1 &&
      end[0] === end[2] && end[1] === end[3] && !end[0] && end[1] === was[1],
      `B back ${bBack}; A ${await has(d.A)}; B ${await has(d.B)}`);
  } finally { await d.close(); }
}
