// SPDX-License-Identifier: GPL-3.0-or-later

// leash-story-door: a story door with the leash on stays a story door. story-follow's invented setup (VAR_LITTLEROOT_INTRO_STATE = 3 in both
// games: the house door leads to Mom's scene), the leash at N = 4 and B beside the door. (1) "auto": A's crossing is the story
// follow's (no leash crossing sent), B's game follows through the same warp, the "door" autosave is asked and the scene's
// continuation stands, as without the leash. (2) "ask": A is held at the door until B accepts, then the same story crossing.
// story-follow, story-lockstep-house and rejoin-after-crossing run whole with the leash on too.
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { pos, posStr, setVar } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';
import { atDoor, spyCheckpoints, cpSeen, trail } from './leash-doors.mjs';

export const title = 'L2: a story door with the leash on stays a story door (auto and ask)';
export function skip() {
  if (!REC.id.startsWith('bpe')) return 'the invented story door (VAR_LITTLEROOT_INTRO_STATE, as story-follow) is Emerald\'s';
  return undefined;
}

const INTRO_STATE = 0x92; // VAR_LITTLEROOT_INTRO_STATE - 0x4000 (as story-follow)
const inHouse = async (e) => (await pos(e))?.group === 1;

async function storyDoor(t, states, mode) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await atDoor(d);
    if (mode === 'ask') {
      await d.A.lua('coop.client:set_rule("story_follow", "ask")');
      await d.step(30);
    }
    for (const e of d.all) await setVar(e, INTRO_STATE, 3);
    await spyCheckpoints(d.A, d.B);
    await d.step(30);
    const la = d.A.logs.length, lb = d.B.logs.length;
    const tag = `(${mode})`;
    if (mode === 'ask') {
      await d.A.keys(KEY.UP); await d.step(60); await d.A.keys(0); await d.step(20);
      t.check(`${tag} A is held at the story door until B accepts`, !(await inHouse(d.A)), posStr(await pos(d.A)));
      await d.B.lua('coop.client:invite_answer(true)');
      await d.step(20);
    }
    await d.A.keys(KEY.UP);
    const inA = await d.until(() => inHouse(d.A), { max: 300 });
    await d.A.keys(0);
    const inB = await d.until(() => inHouse(d.B), { max: 600 });
    await d.step(60);
    t.check(`${tag} A's crossing is the story follow's, not a leash one`, inA >= 0 && d.A.hasLog(/story follow: crossing to 1:0/, la) && !d.A.hasLog(/leash: (crossing|map change)/, la), trail(d.A, la));
    t.check(`${tag} B's game follows through the same warp (the story follow)`, inB >= 0 && d.B.hasLog(/story follow: following the partner to 1:0/, lb),
      `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; B: ${trail(d.B, lb)}`);
    const cp = await cpSeen(d.A);
    t.check(`${tag} the "door" autosave is asked, as without the leash`, /\bdoor\b/.test(cp), `A [${cp}]`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  await storyDoor(t, states, 'auto');
  await storyDoor(t, states, 'ask');
}
