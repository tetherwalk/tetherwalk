// SPDX-License-Identifier: GPL-3.0-or-later

// story-ask-held-b: "Ask first" on a story trigger, reached the way people play: with B held (the running button) and with B tapped (the button
// that skips text). B also stops the wait for the partner, so a B that was already down cancelled the request on its first frame: the
// partner's question vanished at once and the story did not start.
//   (1) A walks onto the trigger with B held and keeps holding it: B's question stays, and Go starts the scene in both games.
//   (2) A taps B again and again while waiting: the question stays. Then a B pressed anew and held stops the wait and both are free.
//   (3) One waits on a tile of a scene and the asked player walks onto another tile of it instead of answering (the running shoes: four
//       tiles, a script each): the scene starts in both games. The host asks first, then the guest.
// Invented setup (it does not exist in the game): the scene's var written in both games (shared-story-scenes' start).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, setVar } from '../lib/game.mjs';
import { VAR_LITTLEROOT_TOWN_STATE } from '../lib/boot.mjs';
import { PLACE } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';
import { route, sceneStart } from './shared-story-scenes.mjs';

export const title = 'story_follow "ask" with B held or tapped: the partner\'s question stays until it is answered';

const STEP = PLACE.sharedScene?.step ?? 'UP';
const running = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) !== 2;
const free = async (e) => !(await running(e)) && (await e.r8(A.sLockFieldControls)) === 0;
const view = (e) => e.lua(`local i = (coop.client.view or {}).invite
  return i and ((i.out and "out" or "in") .. ":" .. tostring(i.text or i.zone)) or "-"`);
const asked = (v) => /^in:.*Go on\?/.test(v);

async function start(states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect(); await d.step(30);
  await d.A.lua('coop.client:set_rule("story_follow", "ask")'); await d.step(30);
  await sceneStart(d, true); await d.step(60);
  return d;
}

// Both games run the scene's script within `max` frames
async function bothStart(d, max = 600) {
  const ran = { A: false, B: false };
  await d.until(async () => { ran.A ||= await running(d.A); ran.B ||= await running(d.B); return ran.A && ran.B; }, { max, step: 2 });
  return ran;
}

export default async function (t, states) {
  // ---- (1) B held from before the trigger
  let d = await start(states);
  try {
    await d.A.keys(KEY.B); await d.step(20);
    await d.A.keys(KEY.B | KEY[STEP]); await d.step(24); await d.A.keys(KEY.B); // still holding B
    const first = await d.until(async () => asked(await view(d.B)), { max: 240, step: 2 });
    let gone = 0;
    for (let i = 0; i < 60; i++) { await d.step(5); if (!asked(await view(d.B))) gone++; }
    t.check('(1) A reaches the trigger with B held and keeps it down: the partner is asked and the question stays for 300 frames',
      first >= 0 && gone === 0 && !(await running(d.A)) && !(await running(d.B)), `asked after ${first}; missing in ${gone} of 60 looks; A ${await view(d.A)}, B ${await view(d.B)}`);
    await d.B.lua('coop.client:invite_answer(true)');
    const ran = await bothStart(d);
    await d.A.keys(0);
    t.check('(1) the partner says Go: the scene starts in both games', ran.A && ran.B, `ran A ${ran.A} B ${ran.B}; A ${posStr(await pos(d.A))}`);
  } finally { await d.close(); }

  // ---- (2) B tapped, then pressed anew and held
  d = await start(states);
  try {
    await d.A.keys(KEY[STEP]); await d.step(24); await d.A.keys(0);
    const first = await d.until(async () => asked(await view(d.B)), { max: 240, step: 2 });
    let gone = 0;
    for (let i = 0; i < 25; i++) {
      await d.A.keys(KEY.B); await d.step(6); await d.A.keys(0); await d.step(6);
      if (!asked(await view(d.B))) gone++;
    }
    t.check('(2) A taps B 25 times while waiting: the question stays', first >= 0 && gone === 0, `asked after ${first}; missing in ${gone} of 25 looks`);
    const from = d.A.logs.length;
    await d.A.keys(KEY.B); await d.step(80); await d.A.keys(0); await d.step(30);
    t.check('(2) A holds B: the wait stops, the question goes and both are free', d.A.hasLog(msgRe('note.stopped_waiting'), from)
      && (await view(d.A)) === '-' && (await view(d.B)) === '-' && (await free(d.A)) && (await free(d.B)), `A ${await view(d.A)}, B ${await view(d.B)}; free ${await free(d.A)} ${await free(d.B)}`);
  } finally { await d.close(); }

  // ---- (3) the asked player walks onto the scene's next tile but one, whose script is another one. The host asks first, then the guest
  for (const [first, second] of [['A', 'B'], ['B', 'A']]) {
    d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect(); await d.step(30);
      await d.A.lua('coop.client:set_rule("story_follow", "ask")'); await d.step(30);
      await setVar(d.A, VAR_LITTLEROOT_TOWN_STATE, 3); await setVar(d.B, VAR_LITTLEROOT_TOWN_STATE, 3); // the running shoes: (8..11,9)
      await route(d, d[first], [['DOWN', 1], ['RIGHT', 7]]); await route(d, d[second], [['DOWN', 1], ['RIGHT', 5]]); // (11,10), (9,10)
      await d[first].keys(KEY.UP); await d.step(24); await d[first].keys(0);
      const at = await d.until(async () => asked(await view(d[second])), { max: 240, step: 2 });
      await d[second].keys(KEY.UP); await d.step(24); await d[second].keys(0);
      const ran = await bothStart(d, 400);
      t.check(`(3) ${first} waits on a tile of the scene and ${second} walks onto another: the scene starts in both games, no question left`,
        at >= 0 && ran.A && ran.B && !asked(await view(d.A)) && !asked(await view(d.B)),
        `asked after ${at}; ran A ${ran.A} B ${ran.B}; A ${posStr(await pos(d.A))} ${await view(d.A)}, B ${posStr(await pos(d.B))} ${await view(d.B)}`);
    } finally { await d.close(); }
  }
}
