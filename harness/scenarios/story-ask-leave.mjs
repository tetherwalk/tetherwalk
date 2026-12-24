// SPDX-License-Identifier: GPL-3.0-or-later

// story-ask-leave: "Ask first": the player who asked for a joint scene leaves the room before the partner answers. The question goes
// with it, a late "Go" starts nothing, nobody is held, both walk; after joining again it can ask again and the scene starts in both.
// Invented setup (it does not exist in the game): the scene's var written in both games (shared-story-scenes' start).
import { Duo } from '../lib/duo.mjs';
import { A, pos, posStr, setVar } from '../lib/game.mjs';
import { FAMILY } from '../lib/addr.mjs';
import { VAR_LITTLEROOT_TOWN_STATE } from '../lib/boot.mjs';
import { walks } from './duel-reset.mjs';

export const title = 'story_follow "ask": the asker leaves before the answer: nobody blocked, and it can ask again';

export const skip = () => (FAMILY === 'frlg' ? 'Littleroot Town\'s one-time trigger is Emerald\'s' : undefined);
const STEP = 'UP';
const BACK_DIR = 'DOWN';
const route = async (d, who, steps) => { for (const [dir, n] of steps) await d.walk(who, dir, n); };
const running = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) !== 2;
const held = async (e) => (await running(e)) || (await e.r8(A.sLockFieldControls)) !== 0;
const view = (e) => e.lua(`local i = (coop.client.view or {}).invite
  return i and ((i.out and "out" or "in") .. ":" .. tostring(i.text or i.zone)) or "-"`);
const asked = (v) => /^in:.*Go on\?/.test(v);

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(30);
    const { A: a, B: b } = d;
    await a.lua('coop.client:set_rule("story_follow", "ask")'); await d.step(30);
    // A under the town's trigger at (11,1), B 4 tiles from it (shared-story-scenes' start)
    await setVar(a, VAR_LITTLEROOT_TOWN_STATE, 1); await setVar(b, VAR_LITTLEROOT_TOWN_STATE, 1);
    await route(d, a, [['DOWN', 1], ['RIGHT', 7], ['UP', 8]]);
    await route(d, b, [['DOWN', 1], ['RIGHT', 7], ['UP', 5]]);
    await d.step(60);
    const code = await a.lua('return tostring(coop.client.room)');
    await d.walk(a, STEP, 1);
    const first = await d.until(async () => asked(await view(b)), { max: 600, step: 2 });
    t.check('A reaches the trigger and B is asked', first >= 0, `${first} frames; B ${await view(b)}`);

    await a.lua('coop.leave() return "ok"');
    await d.step(180);
    t.check('A leaves the room: B\'s question is gone', (await view(b)) === '-' && (await view(a)) === '-', `A ${await view(a)}; B ${await view(b)}`);
    await b.lua('coop.client:invite_answer(true) return "ok"'); // a Go that was already on its way
    await d.step(300);
    t.check('a late Go starts nothing and holds nobody', !(await held(a)) && !(await held(b)), `held A ${await held(a)}, B ${await held(b)}`);
    t.check('B walks', await walks(d, b), posStr(await pos(b)));

    await a.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(a)}) return "ok"`);
    const back = await d.until(async () => (await a.lua('return tostring(coop.client:_partner_ok())')) === 'true'
      && (await b.lua('return tostring(coop.client:_partner_ok())')) === 'true', { max: 1800 });
    await d.step(300);
    t.check('A joins again: together', back >= 0, `${back} frames`);
    // B stayed, so it hosts the room now and its own rules count
    await b.lua('coop.client:set_rule("story_follow", "ask") return "ok"'); await d.step(60);
    const at = posStr(await pos(a)); // where the dropped request left it
    await d.walk(a, BACK_DIR, 1); // off the trigger, and onto it again

    await d.walk(a, STEP, 1);
    const again = await d.until(async () => asked(await view(b)), { max: 600, step: 2 });
    t.check('A can ask again: B is asked', again >= 0, `${again} frames; A was left at ${at}, now ${posStr(await pos(a))} ${await view(a)}; B ${posStr(await pos(b))} ${await view(b)}`);
    await b.lua('coop.client:invite_answer(true) return "ok"');
    const ran = { a: false, b: false };
    await d.until(async () => { ran.a ||= await running(a); ran.b ||= await running(b); return ran.a && ran.b; }, { max: 900, step: 2 });
    t.check('B says Go: the scene starts in both games', ran.a && ran.b, `A ${ran.a}, B ${ran.b}`);
  } finally { await d.close(); }
}
