// SPDX-License-Identifier: GPL-3.0-or-later

// petalburg-gym-counter: story mode "together" and the fifth Leader of Emerald, who fights only while his gym's counter is exactly 6.
//   (1) Both players win against the first Leader, each on their own and at the same time: her script adds 1 in each game and the counter
//       ends at 3 in both, not at 4.
//   (2) A save that holds the fault (four badges, the counter past him, his battle never fought): it goes back to 6 in both games, with
//       the guide at the gym's door and the shop filled.
//   (3) Both talk to him: he fights, and once beaten the counter is never taken back, neither while his script still runs nor later.
// Invented setup: the counter and the badges, the players' Pokémon, the place of each player, and the first Leader's script started at the
// point where the battle has just been won. The scripts are found in the ROM's own data, so it runs on every Emerald.
import { readFileSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, giveOwn, setFlag, setVar, varGet, flag, pos, posStr } from '../lib/game.mjs';
import { teleport, FAR, STRONG } from '../lib/story-case.mjs';
import { K, REC, dataFile } from '../lib/addr.mjs';

export const title = 'together: two players who beat the same Leader apart count one badge, and the fifth Leader still fights';
export const skip = () => (K.GYM5_VAR ? undefined : `only Emerald has this gym; the active ROM is ${REC.id}`);

const GYM = [8, 1], VAR = K.GYM5_VAR - 0x4000, BADGE = K.BADGE1_FLAG;
const CTX = A.sGlobalScriptContext, STATUS = A.sGlobalScriptContextStatus;
const row = (name) => Number(readFileSync(dataFile('onetime.lua'), 'utf8').match(new RegExp(`\\{ (0x[0-9A-F]+), .*-- ${name}\\n`))[1]);
const quiet = async (e) => (await inOverworld(e)) && (await e.r8(STATUS)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const both = async (d, f) => [await f(d.A), await f(d.B)];
const counter = (e) => varGet(e, VAR);
const press = async (d, list) => { for (const e of list) await e.keys(KEY.A); await d.step(4); for (const e of list) await e.keys(0); await d.step(8); };

// where the script goes on once the battle is won: the pointer at the end of its trainerbattle
async function wonScript(e, script) {
  const b = await e.rr(script, 18);
  if (b[0] !== 0x5c || b[1] < 1 || b[1] > 2) throw new Error(`0x${script.toString(16)} does not start with that battle`);
  return b.readUInt32LE(14);
}
async function start(e, script) {
  await e.w8(CTX, 0); await e.w8(CTX + 1, 1); await e.w32(CTX + 4, 0); await e.w32(CTX + 8, script);
  await e.w8(A.sLockFieldControls, 1); await e.w8(STATUS, 0);
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A: a, B: b } = d;
  try {
    await d.connect();
    for (const e of d.all) { await giveOwn(e, STRONG); await setVar(e, VAR, 2); await setFlag(e, K.GYM5_HIDE_GUIDE); }
    await teleport(d, a, FAR[0].group, FAR[0].map, FAR[0].x, FAR[0].y);
    await d.step(200);

    // ---- (1)
    const won = await wonScript(a, row('RustboroCity_Gym_EventScript_Roxanne'));
    await start(a, won); await start(b, won);
    const added = async (e, was) => { for (let i = 0; i < 300 && (await counter(e)) === was; i++) await press(d, [e]); return (await counter(e)) - was; };
    // A's script adds while B reads the same words; B's adds on top of what arrived, as two winners a few seconds apart do
    const one = await added(a, 2);
    const arrived = await d.until(async () => (await counter(b)) === 3, { max: 300 });
    const two = await added(b, 3);
    t.check('both win against the first Leader apart, and the script of each adds 1', one === 1 && two === 1 && arrived >= 0,
      `A +${one}, in B after ${arrived} frames, B +${two}`);
    for (let i = 0; i < 200 && !((await quiet(a)) && (await quiet(b))); i++) await press(d, [a, b]);
    await d.step(600);
    const n1 = await both(d, counter), b1 = await both(d, (e) => flag(e, BADGE));
    t.check('one badge counts once: 3 in both games', n1.join() === '3,3' && b1.join() === '1,1', `counter ${n1}, badge ${b1}; script ${await both(d, (e) => e.r8(STATUS))}`);

    // ---- (2)
    for (const e of d.all) {
      for (let i = 0; i < 4; i++) await setFlag(e, BADGE + i);
      await setVar(e, VAR, 7); await setFlag(e, K.GYM5_HIDE_GUIDE);
    }
    await d.step(900);
    const n2 = await both(d, counter), guide = await both(d, (e) => flag(e, K.GYM5_HIDE_GUIDE)), mart = await both(d, (e) => flag(e, K.GYM5_MART));
    t.check('four badges and 7 with the fifth Leader not beaten goes back to 6 in both, the guide shown and the shop filled',
      n2.join() === '6,6' && guide.join() === '0,0' && mart.join() === '1,1', `counter ${n2}, guide hidden ${guide}, shop ${mart}`);

    // ---- (3)
    await teleport(d, a, ...GYM, 4, 3); await teleport(d, b, ...GYM, 5, 4);
    await d.step(120);
    await a.keys(KEY.UP); await d.step(4); await a.keys(0); await d.step(30);
    const at = `A ${posStr(await pos(a))}, B ${posStr(await pos(b))}`;
    let fought = false, seven = false, back = '';
    const look = async () => {
      if (!(await inOverworld(a)) && !(await inOverworld(b))) fought = true;
      for (const e of d.all) {
        if ((await flag(e, K.GYM5_BEATEN)) !== 1) continue;
        let v = await counter(e);
        // the engine moves the save about in memory between two maps or a battle and the field: for a frame the flags are copied and the
        // numbers behind them are not. A counter that really went back is still wrong two frames later
        if (v !== 7 && v !== 8) { await d.step(2); v = await counter(e); }
        seven = true;
        if (v !== 7 && v !== 8) back = `${e.name ?? (e === a ? 'A' : 'B')} at ${v}`;
      }
    };
    const done = async () => (await flag(a, K.GYM5_BEATEN)) === 1 && (await flag(b, K.GYM5_BEATEN)) === 1 && (await quiet(a)) && (await quiet(b));
    for (let i = 0; i < 2500 && !(await done()); i++) {
      const list = []; for (const e of d.all) if (e === a && !seven || !(await quiet(e))) list.push(e);
      await press(d, list); await look();
      if (i === 150 && !fought) break; // he only talks
    }
    t.check('the fifth Leader fights both', fought, `${at}; counter ${await both(d, counter)}, script ${await both(d, (e) => e.r8(STATUS))}`);
    for (let i = 0; i < 100; i++) { await d.step(12); await look(); }
    const n3 = await both(d, counter), b3 = await both(d, (e) => flag(e, BADGE + 4));
    t.check('beaten, he stays beaten: the counter is 7 from the moment of his flag on, in both', seven && back === '' && n3.join() === '7,7' && b3.join() === '1,1',
      `counter ${n3}, fifth badge ${b3}${back && `; went back: ${back}`}`);
  } finally {
    await d.close();
  }
}
