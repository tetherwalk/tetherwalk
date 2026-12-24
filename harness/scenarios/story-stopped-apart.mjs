// SPDX-License-Identifier: GPL-3.0-or-later

// story-stopped-apart: Emerald, after Route 103's rival. A is at home (sent there alone by a lost battle), the others stand at
// Oldale's south exit, where the rival's scene waits for A. A's own way out leads to Littleroot, whose arrival moves that same story
// on, so it was held for the others: neither side could ever reach the other. The arrival must open once the others are stopped.
//   (1) two players, story_follow "ask": held until B is stopped, then A walks out, and B walks on south.
//   (2) three players, B and C at Oldale.
// Invented setup: the story variable as Route 103 leaves it, and the bench's own warps.
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { A as SYM, pos, posStr, setVar, varGet, warpVia, givePokemon } from '../lib/game.mjs';
import { PLACE, FAMILY } from '../lib/addr.mjs';

export const title = 'A player sent home alone and the others stopped at Oldale\'s exit: the way out opens, under "ask" and with three players';
export const unlocked = true;
export function skip() {
  return FAMILY === 'emerald' && !PLACE.sharedScene && !PLACE.opening ? undefined : 'Emerald only: Littleroot\'s arrival and Oldale\'s rival';
}

const RIVAL = 0xC7, INTRO = 0x92; // VAR_OLDALE_RIVAL_STATE, VAR_LITTLEROOT_INTRO_STATE (- 0x4000)
const lua = (e, x) => e.lua(`return tostring(${x})`);
const free = async (e) => (await e.r8(SYM.sLockFieldControls)) === 0 && (await e.r8(SYM.sGlobalScriptContextStatus)) === 2;
const all = async (es, f) => { for (const e of es) if (!(await f(e))) return false; return true; };
const where = async (d) => (await Promise.all(d.all.map(async (e) => `${e.name} ${posStr(await pos(e))} rival ${await varGet(e, RIVAL)} ${(await free(e)) ? 'free' : 'locked'}`))).join('; ');

async function start(state, three) {
  const d = await Duo.start({ stateA: state, stateB: state });
  if (three) {
    d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
    d.ports.set(d.C, await d.net.portFor(d.C));
    await d.C.load(state);
    await checkpointsOn(d.C);
    await d.C.lua('require("lib.partner").APART = false; require("lib.coop").FOURTH_CARD = false; return "ok"');
  }
  await d.step(30);
  await d.A.lua(`coop.host("127.0.0.1", ${d.ports.get(d.A)}${three ? ', 3' : ''})`);
  if ((await d.until(async () => (await lua(d.A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('no room code');
  const code = await lua(d.A, 'coop.client.room');
  for (const e of d.all.slice(1)) { await e.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(e)})`); await d.step(60); }
  if ((await d.until(() => all(d.all, async (e) => (await lua(e, 'coop.client:_synced()')) === 'true'), { max: 1200 })) < 0) throw new Error('not together');
  if ((await d.until(() => all(d.all, free), { max: 600 })) < 0) throw new Error('not free after the join');
  await d.step(30);
  return d;
}

export default async function (t, states) {
  for (const [name, three, rule] of [['(1) two players, "ask"', false, 'ask'], ['(2) three players', true, 'auto']]) {
    const d = await start(states.littleroot, three);
    try {
      const { A, B } = d, others = d.all.slice(1);
      for (const e of d.all) { await givePokemon(e); await setVar(e, INTRO, 7); }
      await A.lua(`coop.client:set_rule("story_follow", "${rule}")`);
      await d.step(60);
      for (const [k, e] of others.entries()) await warpVia(e, 0, 10, 9 + k, 18, { adv: (n) => d.step(n) });
      await warpVia(A, 1, 0, 8, 7, { adv: (n) => d.step(n) });
      for (const e of d.all) await setVar(e, RIVAL, 1);
      await d.step(60);
      t.check(`${name}: A at home, the others at Oldale's exit, the rule set`, (await pos(A)).group === 1 && (await pos(B)).map === 10
        && (await lua(A, 'coop.client:_rules().story_follow')) === rule, await where(d));
      await d.walk(A, 'DOWN', 1);
      await A.keys(KEY.DOWN); await d.step(120); await A.keys(0); await d.step(30);
      t.check(`${name}: nobody is stopped at Oldale: A's way out is held`, (await pos(A)).group === 1, await where(d));
      await d.walk(B, 'DOWN', 1); await d.step(90);
      t.check(`${name}: B is stopped at the exit and A is invited`, (await pos(B)).map === 10 && (await pos(B)).y <= 19
        && (await lua(A, 'coop.client.invite_in ~= nil')) === 'true', await where(d));
      await A.keys(KEY.DOWN);
      const out = await d.until(async () => { const p = await pos(A); return p && p.group === 0 && p.map === 9; }, { max: 600 });
      await A.keys(0);
      t.check(`${name}: A walks out to Littleroot`, out >= 0, `${out} frames; ${await where(d)}`);
      const done = await d.until(() => all(d.all, async (e) => (await free(e)) && (await varGet(e, RIVAL)) === 2), { max: 1800 });
      t.check(`${name}: the story moves on in every game and all are free`, done >= 0, `${done} frames; ${await where(d)}`);
      if (out < 0 || done < 0) continue;
      await d.step(60);
      for (const e of others) {
        const p0 = await pos(e);
        await d.walk(e, p0.map === 10 ? 'DOWN' : 'LEFT', 2); await d.step(30);
        const p = await pos(e);
        t.check(`${name}: ${e.name} walks on`, p.map !== p0.map || p.x !== p0.x || p.y !== p0.y, `${posStr(p0)} -> ${posStr(p)}`);
      }
    } finally { await d.close(); }
  }
}
