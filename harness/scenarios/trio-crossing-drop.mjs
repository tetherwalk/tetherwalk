// SPDX-License-Identifier: GPL-3.0-or-later

// trio-crossing-drop: the three cross a story door together (Emerald's house door, story_follow "auto": A walks in, B and C follow, and Mom's
// scene waits for the three) and somebody's network goes away for some 15 s in the middle: with A's word to follow ("sf") on its way to them, or out of A,
// so it is lost (1 C, 2 B, 3 A), the frame A is inside (4 C, 5 B, 6 A), the frame the three are inside (7 C, 8 B, 9 A).
// Pass = nobody plays Mom's scene without the one missing; once they are back, whoever is still outside walks in by the same door, the scene
// plays once in each game, and the three are together and free with the same story. Single sections: COOP_TCD=1,...,9
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, setVar, varGet, goTo, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { start, busy, DOOR_GAME, DOOR, INTRO_STATE } from './trio-seat-leaves-mid-invite.mjs';

export const unlocked = true;
export const title = 'trio: a connection dies while the three cross a story door together: they meet again inside and the scene plays once in each';
export function skip() { return DOOR_GAME ? null : 'the story door is run on Emerald only'; }

const inside = async (e) => (await pos(e))?.group === PLACE.house;
const all = async (es, f) => (await Promise.all(es.map(f))).every(Boolean);

async function run(t, states, n, who, when) {
  const d = await start(states.littleroot, ['story_follow', 'auto']);
  try {
    const { A, B, C } = d, lost = d[who], from = d.all.map((e) => e.logs.length);
    const state = async () => (await Promise.all(d.all.map(async (e) => `${e.name} ${posStr(await pos(e))} v${await varGet(e, INTRO_STATE)}`))).join('; ');
    for (const e of d.all) await setVar(e, INTRO_STATE, 3);
    await goTo(C, 7, 10, { maxSteps: 30 });
    await goTo(B, 6, 10, { maxSteps: 30 });
    await goTo(A, ...DOOR, { maxSteps: 30 });
    await d.step(30);
    const word = when === 0 ? d.net.trap(lost, lost === A ? 'up' : 'down', /"t":"sf"/) : null;
    const moment = [async () => word.hit, () => inside(A), () => all(d.all, inside)][when];
    let f = 0;
    for (; f < 900 && !(await moment()); f++) { await A.keys(f < 200 && !(await inside(A)) ? KEY.UP : 0); await d.step(1); }
    await A.keys(0);
    d.net.down(lost);
    t.check(`(${n}) ${who}'s network goes away ${['with the word to follow', 'as A is inside', 'as the three are inside'][when]} (precondition)`, f < 900, `${f} frames; ${await state()}`);
    // the two who stay press A and nothing else
    for (let i = 0; i < 45; i++) { for (const e of d.all) await e.press(KEY.A, 4, 0); await d.step(16); }
    const vars = await Promise.all(d.all.map((e) => varGet(e, INTRO_STATE)));
    t.check(`(${n}) ${who} away: nobody finishes the scene without it`, vars.every((v) => v === 3), await state());
    d.net.up(lost);
    const back = await d.until(() => all(d.all, async (e) => (await e.lua('return tostring(coop.client:_synced())')) === 'true'), { max: 2700 });
    let calm = 0, i = 0;
    for (; i < 400 && calm < 12; i++) {
      for (const e of d.all) {
        if ((await inOverworld(e)) && !(await busy([e])) && !(await inside(e))) { // left outside: in by the door
          const p = await pos(e);
          if (p.x === DOOR[0] && p.y === DOOR[1]) { await e.keys(KEY.UP); await d.step(24); await e.keys(0); } else if (i % 5 === 0) await goTo(e, ...DOOR, { maxSteps: 30 }).catch(() => {});
        } else await e.press(KEY.A, 4, 0);
      }
      await d.step(16);
      calm = (await all(d.all, inside)) && !(await busy(d.all)) && (await all(d.all, async (e) => (await varGet(e, INTRO_STATE)) !== 3)) ? calm + 1 : 0;
    }
    const end = await Promise.all(d.all.map((e) => varGet(e, INTRO_STATE)));
    t.check(`(${n}) ${who} is back: the three inside, free, and the scene played in each`, back >= 0 && calm >= 12 && new Set(end).size === 1, `back in ${back} frames, ${i} rounds; ${await state()}`);
    if (calm < 12) t.note(d.all.map((e, k) => `${e.name}: ${[...new Set(e.logs.slice(from[k]).filter((l) => !/^(@@|__EVAL)/.test(l)))].slice(-14).join(' | ')}`).join('\n').slice(0, 3000));
    const errs = d.all.flatMap((e, k) => luaErrors(e, from[k]));
    t.check(`(${n}) no Lua error`, errs.length === 0, errs[0] ?? '');
  } finally { await d.close(); }
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_TCD || process.env.COOP_TCD.split(',').includes(String(n));
  for (let n = 1; n <= 9; n++) if (want(n)) await run(t, states, n, ['C', 'B', 'A'][(n - 1) % 3], Math.floor((n - 1) / 3));
}
