// SPDX-License-Identifier: GPL-3.0-or-later

// warp-fade-no-scene: Radical Red, Together. Viridian City's Cerulean Cave scene ends right after its `warp`, without
// waiting for it: the controls came back while the city was still fading out, and a player who walked on onto the next
// trigger started a second shared scene that the cave then loaded under. The pair could stay locked in the cave for good.
// Invented memory setup: both teleported below the trigger with the flag the scene asks for. Each player in turn walks on.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, flag, setFlag, pos, posStr } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'a warp that ends its script: no story scene starts while the old map fades out';
export const unlocked = true;
export const skip = () => (/^rr41/.test(REC.id) ? undefined : `Radical Red only: the active ROM is ${REC.id}`);

const VIRIDIAN = [3, 1], CAVE = [1, 72];
const WANTED = 0x826; // the flag the scene asks for
const DONE = 0x980; // set by the cave's own scene, at its end

const idle = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const on = async (e, [g, m]) => { const p = await pos(e); return p.group === g && p.map === m; };
// the shared scenes a game has asked for or been asked for, one entry per script
const scenes = (e, n) => new Set(e.logs.slice(n).flatMap((l) => /^story lock-step: .*?(0x[0-9A-F]+)/.exec(l)?.[1] ?? [])).size;
const running = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) !== 2;

export default async function (t, states) {
  for (const first of ['A', 'B']) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      const F = d[first], S = first === 'A' ? d.B : d.A;
      for (const e of [d.A, d.B]) await setFlag(e, WANTED);
      await teleport(d, S, ...VIRIDIAN, 36, 11);
      await teleport(d, F, ...VIRIDIAN, 39, 11);
      await d.step(120);
      const from = [d.A.logs.length, d.B.logs.length];
      await F.press(KEY.UP, 20, 4); // onto the trigger (39,10)
      // both read the scene; once `first` has its controls back with the city still there, it walks on: down, then left
      let walked = -1, free = false, ran = false, calm = 0;
      const where = { A: [], B: [] }; // the map each shared scene was first heard of on
      for (let i = 0; i < 1500 && calm < 60; i++) {
        const busy = await running(F);
        ran ||= busy;
        if (walked < 0 && ran && !busy && (await on(F, VIRIDIAN))) walked = i;
        const step = walked >= 0 && i - walked < 36;
        // A only while a game is busy: a press by a free one would talk to whoever stands in front
        for (const e of [d.A, d.B]) {
          const press = i % 10 === 0 && !(await idle(e));
          await e.keys(step && e === F ? (i - walked < 10 ? KEY.DOWN : KEY.LEFT) : press ? KEY.A : 0);
        }
        await d.step(2);
        if (step && (await on(F, VIRIDIAN)) && (await idle(F))) free = true;
        for (const [n, k, e] of [[0, 'A', d.A], [1, 'B', d.B]]) {
          while (where[k].length < scenes(e, from[n])) where[k].push((await on(e, CAVE)) ? 'cave' : 'city');
        }
        calm = (await on(d.A, CAVE)) && (await on(d.B, CAVE)) && (await flag(d.A, DONE)) && (await flag(d.B, DONE))
          && (await idle(d.A)) && (await idle(d.B)) ? calm + 1 : 0;
      }
      const at = (await Promise.all([d.A, d.B].map(async (e) => `${posStr(await pos(e))} idle ${await idle(e)} done ${await flag(e, DONE)}`))).join(' | ');
      t.check(`${first} walks on: the scene's end was seen with the city still there`, walked >= 0, at);
      t.check(`${first} walks on: the controls stay held while the city fades out`, !free, at);
      t.check(`${first} walks on: one shared scene in the city, then the cave's own, in both games`,
        `${where.A} ${where.B}` === 'city,cave city,cave', `A ${where.A} B ${where.B}`);
      t.check(`${first} walks on: both end free in the cave`, calm >= 60, at);
    } finally {
      await d.close();
    }
  }
}
