// SPDX-License-Identifier: GPL-3.0-or-later

// trio-seat-leaves-mid-invite: three games in one trio room in the home town; C (seat 2) leaves while the others wait on it.
//   (1) Emerald: story_follow "ask", the house door with the intro state at 3. A is held at the door and invites B and C; B
//       says Go, C leaves before answering: the invitation no longer waits for C, but the story does (it goes on with all three),
//       so A is not told to go on, stays at the door and a press says why. C comes back, both say Go and the three go in.
//   (2) Emerald and FireRed/LeafGreen: the one-time scene (PLACE.scene) running in the three games in "both" dialogue mode. A
//       and B press, the box waits for C; C leaves and A and B can finish the scene. A guard: the rounds already counted only
//       the seats present, so this is not expected to fail without the fix.
// Self-contained as trio-world-gates: it builds its hosts from Duo and Emu.
export const unlocked = true;
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { A as SYM, pos, posStr, setVar, goTo, givePokemon } from '../lib/game.mjs';
import { PLACE, FAMILY } from '../lib/addr.mjs';
import { playerName, msgAny } from '../lib/msg.mjs';

export const title = 'Three hosts: a seat leaves while an invitation waits for its Go and while a shared scene runs';

// the story door of trio-world-gates (3): Emerald's Littleroot house with VAR_LITTLEROOT_INTRO_STATE = 3
export const DOOR_GAME = FAMILY === 'emerald' && !PLACE.sharedScene && !PLACE.opening;
export const DOOR = [5, 9], INTRO_STATE = 0x92;
const SC = PLACE.scene;

export function skip() {
  return DOOR_GAME || SC ? null : `neither the story door nor the one-time scene on this game: ${PLACE.sceneWhy}`;
}

const lua = (e, x) => e.lua(`return tostring(${x})`);
const running = async (e) => (await e.r8(SYM.sGlobalScriptContextStatus)) !== 2;
const locked = async (e) => (await e.r8(SYM.sLockFieldControls)) !== 0;
export const busy = async (es) => { for (const e of es) if ((await running(e)) || (await locked(e))) return true; return false; };
export const view = (e) => e.lua(`local i = (coop.client.view or {}).invite
  return i and ((i.out and "out" or "in") .. ":" .. tostring(i.who)) or "-"`);
export const invite = (e) => e.lua('local o = coop.client.invite_out; return o and (tostring(o.ask) .. ":" .. tostring(o.ok == true)) or "-"');
async function route(d, who, steps) { let p; for (const [dir, n] of steps) p = await d.walk(who, dir, n); return p; }

// A (host), B and C from the same state, one trio room, together; `rule` = [name, value], set by the host
export async function start(state, [name, value]) {
  const d = await Duo.start({ stateA: state, stateB: state });
  try {
    d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
    d.ports.set(d.C, await d.net.portFor(d.C));
    await d.C.load(state);
    await checkpointsOn(d.C);
    await d.C.lua('coop.client:set_rule("dialogue", "either")');
    await d.C.lua('require("lib.partner").APART = false; return "ok"');
    await d.C.lua('require("lib.coop").FOURTH_CARD = false; return "ok"'); // a bench state with no starter, not about the starter
    await d.step(30);
    const { A, B, C } = d;
    await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
    if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
    const code = await lua(A, 'coop.client.room');
    await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
    await d.step(60);
    await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
    const synced = async () => { for (const e of d.all) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
    if ((await d.until(synced, { max: 1200 })) < 0) throw new Error('the three are not together');
    if ((await lua(A, 'coop.client.trio')) !== 'true') throw new Error('not a trio room');
    if ((await d.until(async () => !(await busy(d.all)), { max: 600 })) < 0) throw new Error('the join\'s own pauses do not end');
    await A.lua(`coop.client:set_rule("${name}", "${value}")`);
    const has = async () => { for (const e of d.all) if ((await lua(e, `coop.client:_rules().${name}`)) !== value) return false; return true; };
    if ((await d.until(has, { max: 600 })) < 0) throw new Error(`${name} = ${value} does not reach the three`);
    return d;
  } catch (e) { await d.close(); throw e; }
}

export default async function trioSeatLeaves(t, states) {
  // ---- (1) C leaves while the invitation waits for its Go
  if (!DOOR_GAME) t.note('(1) the story door is run on Emerald only (no story warp of this game is set up by the bench for three)');
  else {
    const d = await start(states.littleroot, ['story_follow', 'ask']);
    try {
      const { A, B, C } = d;
      for (const e of d.all) await setVar(e, INTRO_STATE, 3);
      await goTo(C, 7, 10, { maxSteps: 30 });
      await goTo(B, 6, 10, { maxSteps: 30 });
      const p0 = await goTo(A, ...DOOR, { maxSteps: 30 });
      if (p0.x !== DOOR[0] || p0.y !== DOOR[1]) throw new Error(`A does not reach the house door: ${posStr(p0)}`);
      await d.step(30);
      await A.keys(KEY.UP); await d.step(60); await A.keys(0); await d.step(30);
      const pa = await pos(A), vb = await view(B), vc = await view(C);
      t.check('(1) precondition: A is held at the door and asks both B and C', pa.group === 0 && pa.y === DOOR[1] && (await invite(A)) === 'true:false'
        && vb.startsWith('in:') && vc.startsWith('in:'), `A ${posStr(pa)} ${await invite(A)}; B ${vb}; C ${vc}`);
      await B.lua('coop.client:invite_answer(true)');
      await d.step(90);
      const waiting = await invite(A);
      t.check('(1) B said Go: A still waits for C', waiting === 'true:false', `A's invitation ${waiting}; ${await view(A)}`);
      const fromA = A.logs.length;
      await C.lua('coop.leave(); return "ok"');
      const told = await d.until(async () => (await invite(A)) === 'true:true', { max: 600 });
      t.check(`(1) ${playerName(3)} left without answering: B's Go is enough (without the by-seat fix the invitation never gets its yes)`,
        told >= 0, `${told} frames; A's invitation ${await invite(A)}; ${await view(A)}`);
      await d.step(200); // the notices are spaced
      await A.keys(KEY.UP); await d.step(60); await A.keys(0); await d.step(30);
      t.check('(1) the story waits for the third: A stays at the door, is told so and never to go on', (await pos(A))?.group === 0
        && A.hasLog(msgAny(['note.together_on']), fromA) && !A.hasLog(msgAny(['note.partner_accepted']), fromA), `A ${posStr(await pos(A))}`);
      await C.lua(`coop.join("${await lua(A, 'coop.client.room')}", "127.0.0.1", ${d.ports.get(C)})`);
      const all = async () => { for (const e of d.all) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
      const back = await d.until(all, { max: 1200 });
      if (back < 0) throw new Error('C does not come back');
      await d.until(async () => !(await busy(d.all)), { max: 600 });
      await d.step(200);
      await A.keys(KEY.UP); await d.step(60); await A.keys(0); await d.step(30);
      for (const e of [B, C]) await e.lua('coop.client:invite_answer(true)');
      const yes = await d.until(async () => (await invite(A)) === 'true:true', { max: 600 });
      await d.step(20);
      await A.keys(KEY.UP);
      await d.until(async () => (await pos(A))?.group === PLACE.house, { max: 300 });
      await A.keys(0);
      const inside = await d.until(async () => (await Promise.all(d.all.map(pos))).every((p) => p?.group === PLACE.house), { max: 900 });
      t.check(`(1) ${playerName(3)} is back and both say Go: the three go in`, yes >= 0 && inside >= 0,
        `Go after ${yes}; A ${posStr(await pos(A))}, B ${posStr(await pos(B))}, C ${posStr(await pos(C))}; A's invitation ${await invite(A)}`);
    } finally { await d.close(); }
  }

  // ---- (2) C leaves while the shared scene runs
  if (!SC) t.note(`(2) the one-time scene is not run on this game: ${PLACE.sceneWhy}`);
  else {
    const d = await start(states.littleroot, ['dialogue', 'both']);
    try {
      const { A, B, C } = d;
      for (const e of d.all) await givePokemon(e);
      if (SC.var) for (const e of d.all) await setVar(e, ...SC.var);
      await route(d, A, SC.path);
      await route(d, B, SC.near);
      // C stops one tile short on the last leg (B's ghost stands on its end)
      await route(d, C, SC.near.map(([dir, n], k) => [dir, k === SC.near.length - 1 ? n - 1 : n]));
      await d.step(60);
      await d.walk(A, 'UP', 1);
      const all = await d.until(async () => (await running(A)) && (await running(B)) && (await running(C)), { max: 600 });
      t.check('(2) precondition: the scene runs in the three games', all >= 0, `${all} frames; A ${posStr(await pos(A))}`);
      const press = async () => {
        for (const e of [A, B]) await e.keys(KEY.A);
        await d.step(4);
        for (const e of [A, B]) await e.keys(0);
        await d.step(26);
      };
      await d.step(180);
      for (let i = 0; i < 6; i++) await press();
      t.check('(2) precondition: A and B pressed, the box waits for C', (await running(A)) && (await running(B)),
        `A script ${await running(A)}, B ${await running(B)}`);
      await C.lua('coop.leave(); return "ok"');
      await d.step(60);
      let n = 0;
      while (n < 80 && (await busy([A, B]))) { await press(); n++; }
      t.check(`(2) ${playerName(3)} left mid-scene: A and B finish it and are free (guard)`, !(await busy([A, B])),
        `after ${n} presses: A script ${await running(A)} locked ${await locked(A)}; B script ${await running(B)} locked ${await locked(B)}`);
    } finally { await d.close(); }
  }
}
