// SPDX-License-Identifier: GPL-3.0-or-later

// trio-invite-drop: a story invitation (story_follow "ask", the house door of trio-seat-leaves-mid-invite) waits for the Go of B and C
// and somebody's network goes away for a few seconds: (1) C's, who has not answered; (2) B's, who has said Go already; (3) A's, who
// asked; (4) C's, right after its own Go (the last one). While it is away nobody goes in, whatever A presses.
// Once it is back, C, who never answered in (1), is asked again and stays out until its Go; B in (2) and C in (4) are not.
// Pass = once it is back, players who press what they are shown (A the door, the others Go) go in together, once each and with no
// invitation left on anybody's screen. Emerald's door. Single sections: COOP_TID=1,2,3,4
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, setVar, goTo } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { start, busy, view, invite, DOOR_GAME, DOOR, INTRO_STATE } from './trio-seat-leaves-mid-invite.mjs';

export const unlocked = true;
export const title = 'trio: a connection dies while a story invitation waits for its Go: the three go in together once it is back';
export function skip() { return DOOR_GAME ? null : 'the story door is run on Emerald only'; }

const go = (e) => e.lua('return tostring(coop.client:invite_answer(true))');
const asked = async (e) => (await view(e)).startsWith('in:');
const inside = async (e) => (await pos(e))?.group === PLACE.house;
const all = async (es, f) => (await Promise.all(es.map(f))).every(Boolean);

async function run(t, states, label, who, before) {
  const d = await start(states.littleroot, ['story_follow', 'ask']);
  try {
    const { A, B, C } = d, lost = d[who], stay = d.all.filter((e) => e !== lost);
    const door = async (n = 60) => { await A.keys(KEY.UP); await d.step(n); await A.keys(0); await d.step(30); };
    const state = async () => (await Promise.all(d.all.map(async (e) => `${e.name} ${posStr(await pos(e))} ${await view(e)}`))).join('; ') + `; A's invitation ${await invite(A)}`;
    for (const e of d.all) await setVar(e, INTRO_STATE, 3);
    await goTo(C, 7, 10, { maxSteps: 30 });
    await goTo(B, 6, 10, { maxSteps: 30 });
    await goTo(A, ...DOOR, { maxSteps: 30 });
    await d.step(30);
    await door();
    t.check(`(${label}) A is held at the door and asks both (precondition)`, (await asked(B)) && (await asked(C)) && !(await inside(A)), await state());
    for (const e of before) { await go(d[e]); await d.step(e === who ? 1 : 60); }
    d.net.down(lost);
    const seat = d.all.indexOf(lost);
    const away = await d.until(() => all(stay, async (e) => (await e.lua(`return tostring(coop.client.peers[${seat}].present)`)) === 'false'), { max: 900 });
    await d.step(120);
    for (let i = 0; i < 2; i++) { await door(); for (const e of stay) if (await asked(e)) await go(e); await d.step(30); }
    const early = await state(), out = !(await all(d.all, inside)) && (await Promise.all(d.all.map(inside))).every((x) => !x);
    t.check(`(${label}) ${who} away: nobody goes in without it`, away >= 0 && out, `noticed in ${away} frames; ${early}`);
    d.net.up(lost);
    const back = await d.until(() => all(d.all, async (e) => (await e.lua('return tostring(coop.client:_synced())')) === 'true'), { max: 2700 });
    await d.until(async () => !(await busy(d.all)), { max: 600 });
    await d.step(60);
    if (who !== 'A') { // A at the door again: only who never said Go is asked
      await door();
      const again = who === 'C' && before.length === 1;
      t.check(`(${label}) ${who} is back: ${again ? 'it is asked, and nobody goes in before its Go' : 'its Go still counts, nobody is asked again'}`,
        again ? (await asked(C)) && !(await asked(B)) && !(await inside(A)) : !(await asked(B)) && !(await asked(C)) && (await inside(A)), await state());
    }
    const seen = [await state()];
    let n = 0;
    for (; n < 12 && !(await all(d.all, inside)); n++) {
      for (const e of [B, C]) if (await asked(e)) await go(e);
      await d.step(30);
      if (!(await inside(A))) await door(90); else await d.step(120);
      seen.push(await state());
    }
    t.check(`(${label}) ${who} is back: the three go in`, back >= 0 && (await all(d.all, inside)), `back in ${back} frames, ${n} rounds; ${n > 3 ? seen.join(' > ') : seen.at(-1)}`);
    await d.until(async () => !(await busy(d.all)), { max: 1800 });
    await d.step(120);
    t.check(`(${label}) no invitation is left on anybody's screen`, await all([B, C], async (e) => !(await asked(e))), await state());
    const errs = d.all.flatMap((e) => luaErrors(e, 0));
    t.check(`(${label}) no Lua error`, errs.length === 0, errs[0] ?? '');
  } finally { await d.close(); }
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_TID || process.env.COOP_TID.split(',').includes(String(n));
  if (want(1)) await run(t, states, '1', 'C', ['B']);
  if (want(2)) await run(t, states, '2', 'B', ['B']);
  if (want(3)) await run(t, states, '3', 'A', ['B']);
  if (want(4)) await run(t, states, '4', 'C', ['B', 'C']);
}
