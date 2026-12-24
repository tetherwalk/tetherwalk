// SPDX-License-Identifier: GPL-3.0-or-later

export const unlocked = true;
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { A as SYM, pos, posStr, setVar, goTo, warpVia, givePokemon } from '../lib/game.mjs';
import { sym, PLACE, FAMILY } from '../lib/addr.mjs';
import { playerName, msgAny } from '../lib/msg.mjs';

export const title = 'Three hosts, the story gate, a trigger and a door wait for the third player; split play pairs those together';

const T = PLACE.trainer, SC = PLACE.scene;
const OPP = { LEFT: 'RIGHT', RIGHT: 'LEFT', UP: 'DOWN', DOWN: 'UP' };
const AWAY = T.sight.map(([dir, n]) => [OPP[dir], n]).reverse();
const STATUS = SYM.sGlobalScriptContextStatus;
// the story-follow story door: Emerald's Littleroot house door with VAR_LITTLEROOT_INTRO_STATE = 3 (the house's ON_FRAME is Mom's scene)
const DOOR_GAME = FAMILY === 'emerald' && !PLACE.sharedScene && !PLACE.opening;
const DOOR = [5, 9], INTRO_STATE = 0x92;

const lua = (e, x) => e.lua(`return tostring(${x})`);
const boxb = async (e, n) => Number(await e.lua(`return coop.client.box:u8("${n}")`));
const box = async (e, n) => Number(await e.lua(`return coop.client.box:u32("${n}")`));
const running = async (e) => (await e.r8(STATUS)) !== 2;
const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
const view = (e) => e.lua(`local i = (coop.client.view or {}).invite
  return i and ((i.out and "out" or "in") .. ":" .. tostring(i.who)) or "-"`);
const snap = async (e) => `${posStr(await pos(e))} gate=${await boxb(e, 'GATE_CLOSED')} blocks=${await box(e, 'BLOCKED_COUNT')} kind=${await boxb(e, 'BLOCKED_KIND')} script=${(await running(e)) ? 'on' : 'off'}`;
const pairState = (e) => lua(e, 'coop.client.pair.state');
async function route(d, who, steps) { let p; for (const [dir, n] of steps) p = await d.walk(who, dir, n); return p; }
const lead = async (d) => { for (const e of d.all) await givePokemon(e); };

// A (host) and B in state sa / sb, C in sc; the three in one trio room, together
async function start(sa, sb, sc) {
  const d = await Duo.start({ stateA: sa, stateB: sb });
  d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
  d.ports.set(d.C, await d.net.portFor(d.C));
  await d.C.load(sc);
  await checkpointsOn(d.C);
  await d.C.lua('coop.client:set_rule("dialogue", "either")');
  await d.C.lua('require("lib.partner").APART = false; return "ok"');
  await d.C.lua('require("lib.coop").FOURTH_CARD = false; return "ok"'); // A bench state with no starter, not about the starter
  await d.step(30);
  const { A, B, C } = d;
  await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
  if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
  const code = await lua(A, 'coop.client.room');
  await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
  await d.step(60);
  await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
  if ((await d.until(() => synced(d.all), { max: 1200 })) < 0) throw new Error('the three are not together');
  if ((await lua(A, 'coop.client.trio')) !== 'true') throw new Error('not a trio room');
  // the join's own pauses (a short script in each game) end before any walk
  const idle = await d.until(async () => { for (const e of d.all) if ((await running(e)) || (await e.r8(SYM.sLockFieldControls)) !== 0) return false; return true; }, { max: 600 });
  if (idle < 0) throw new Error('the three games do not come free after the join');
  await d.step(30);
  return d;
}

export default async function (t, states) {
  // ---- (1) the trainer: C away shuts the gate, C's arrival opens it
  let d = await start(states.route102, states.route102, states.littleroot);
  try {
    const { A, B, C } = d;
    await lead(d); await d.step(60);
    const start0 = await pos(A);
    t.check('(1) C on another map: the story gate is shut in A and B', (await boxb(A, 'GATE_CLOSED')) === 1 && (await boxb(B, 'GATE_CLOSED')) === 1,
      `A ${await snap(A)}; B ${await snap(B)}`);
    const from = A.logs.length;
    await route(d, A, T.sight); await d.step(60);
    t.check(`(1) with C away ${T.name} does not see A (blocked, kind trainer) although B is next to A`, !(await running(A)) && (await boxb(A, 'BLOCKED_KIND')) === 1
      && (await box(A, 'BLOCKED_COUNT')) > 0 && A.hasLog(msgAny(['note.trainer_together', 'note.trainer_at']), from), await snap(A));
    await route(d, A, AWAY); await d.step(30);
    await warpVia(C, T.group, T.map, start0.x, start0.y, { adv: (n) => d.step(n) });
    const open = await d.until(async () => (await boxb(A, 'GATE_CLOSED')) === 0 && (await boxb(C, 'GATE_CLOSED')) === 0, { max: 600 });
    t.check('(1) C arrives on the route: the gate opens in all three', open >= 0 && (await boxb(B, 'GATE_CLOSED')) === 0,
      `${open} frames; A ${await snap(A)}; C ${await snap(C)}`);
    await route(d, A, T.sight);
    const seen = await d.until(() => running(A), { max: 300 });
    t.check(`(1) the three together: ${T.name} sees A, his script starts`, seen >= 0, await snap(A));
  } finally { await d.close(); }

  // ---- (2) the one-time scene: C far, B near
  if (!SC) t.note(`(2) the one-time scene is not run on this game: ${PLACE.sceneWhy}`);
  else {
    d = await start(states.littleroot, states.littleroot, states.littleroot);
    try {
      const { A, B, C } = d;
      await lead(d);
      if (SC.var) for (const e of d.all) await setVar(e, ...SC.var);
      await route(d, A, SC.path);
      await route(d, B, SC.near);
      await d.step(60);
      const [SX, SY] = SC.tile;
      const fromA = A.logs.length;
      await d.walk(A, 'UP', 1);
      await d.step(90);
      const pa = await pos(A);
      t.check(`(2) C far: the scene at (${SX},${SY}) is held (story kind) and A is stepped back, B next to A`, pa.x === SX && pa.y === SY + 1 && !(await running(A))
        && (await boxb(A, 'BLOCKED_KIND')) === 2 && A.hasLog(msgAny(['note.together_on', 'note.together_at']), fromA), `A ${await snap(A)}; B ${posStr(await pos(B))}; C ${posStr(await pos(C))}`);
      await d.until(async () => (await view(C)).startsWith('in:'), { max: 180 });
      const vb = await view(B), vc = await view(C), va = await view(A);
      t.check('(2) the invitation goes to C alone, and A waits for Player 3', vc.startsWith('in:') && vb === '-' && va === `out:${playerName(3)}`, `A ${va}; B ${vb}; C ${vc}`);
      // C walks near: the same walk as B's, one tile short on the last leg (B's ghost stands on its end)
      const near = SC.near.map(([dir, n], k) => [dir, k === SC.near.length - 1 ? n - 1 : n]);
      await route(d, C, near);
      await d.step(30);
      const fromB = B.logs.length, fromC = C.logs.length;
      await d.walk(A, 'UP', 1);
      const all = await d.until(async () => (await running(A)) && (await running(B)) && (await running(C)), { max: 600 });
      const ptr = async (e) => Number(await e.lua('return coop.client.box:u32("SCENE_PTR")'));
      const p3 = [await ptr(A), await ptr(B), await ptr(C)];
      t.check('(2) C near: A steps on it again and the scene starts in all three games, the same script', all >= 0 && p3[0] !== 0 && p3[1] === p3[0] && p3[2] === p3[0]
        && B.hasLog(/story lock-step: 0x[0-9A-F]+ starts in both games/, fromB) && C.hasLog(/story lock-step: 0x[0-9A-F]+ starts in both games/, fromC),
        `${all} frames; scene ${p3.map((p) => p.toString(16)).join('/')}; A ${await snap(A)}; B ${await snap(B)}; C ${await snap(C)}`);
    } finally { await d.close(); }
  }

  // ---- (3) the story door: C off the screen holds A at the door; C comes back and all three go in
  if (!DOOR_GAME) t.note('(3) the story door is run on Emerald only (the story-follow door: Littleroot\'s house with the intro state at 3)');
  else {
    const MOM = sym('LittlerootTown_BrendansHouse_1F_EventScript_EnterHouseMovingIn');
    d = await start(states.littleroot, states.littleroot, states.littleroot);
    try {
      const { A, B, C } = d;
      for (const e of d.all) await setVar(e, INTRO_STATE, 3);
      const far = await goTo(C, 14, 10, { maxSteps: 30 });
      const fromA = A.logs.length; // the walk to the door may already press into it (goTo's last step is UP)
      const p0 = await goTo(A, ...DOOR, { maxSteps: 30 });
      if (p0.x !== DOOR[0] || p0.y !== DOOR[1]) throw new Error(`A does not reach the house door: ${posStr(p0)}`);
      await d.step(30);
      await A.keys(KEY.UP); await d.step(60); await A.keys(0); await d.step(30);
      const pa = await pos(A), vc = await view(C);
      t.check('(3) C off the screen: A is held at the story door, with the notice; C is invited', pa.group === 0 && pa.y === 9
        && A.hasLog(msgAny(['note.together_on', 'note.together_at']), fromA) && vc.startsWith('in:'), `A ${posStr(pa)}; B ${posStr(await pos(B))}; C ${posStr(far)} ${vc}`);
      await goTo(C, 6, 10, { maxSteps: 30 });
      await d.step(30);
      await A.keys(KEY.UP);
      await d.until(async () => (await pos(A))?.group === PLACE.house, { max: 200 });
      await A.keys(0);
      const followed = await d.until(async () => (await pos(B))?.group === PLACE.house && (await pos(C))?.group === PLACE.house, { max: 600 });
      t.check('(3) C back on the screen: A goes in and both others follow through the same warp', followed >= 0,
        `A ${posStr(await pos(A))}, B ${posStr(await pos(B))}, C ${posStr(await pos(C))}`);
      const held = (e) => e.lua('local h = coop.client.held_start; return h and h.p or 0');
      const started = await d.until(async () => { for (const e of d.all) if (Number(await held(e)) !== MOM) return false; return true; }, { max: 900 });
      t.check('(3) Mom\'s scene starts in all three once the three loaded', started >= 0,
        `${started} frames; held ${(await Promise.all(d.all.map(held))).join('/')}; want ${MOM}`);
    } finally { await d.close(); }
  }

  // ---- (4) split play: A and B together fight the trainer as a pair; C plays alone elsewhere
  d = await start(states.route102, states.route102, states.littleroot);
  try {
    const { A, B, C } = d;
    await lead(d);
    const set = await A.lua('return tostring((coop.client:set_rule("free_mode", true)))');
    const on = await d.until(async () => { for (const e of d.all) if ((await lua(e, 'coop.client.free')) !== 'true') return false; return true; }, { max: 600 });
    t.check('(4) split play is on in all three (the host\'s rule)', set === 'true' && on >= 0, `set ${set}; ${on} frames`);
    await d.step(60);
    t.check('(4) the gates are open (split play): A and B together, C alone in its own story', (await boxb(A, 'GATE_CLOSED')) === 0
      && (await boxb(C, 'GATE_CLOSED')) === 0 && (await lua(A, 'coop.client.real_gate')) === '0' && (await lua(C, 'coop.client.real_gate')) === '1',
      `A ${await snap(A)} real ${await lua(A, 'coop.client.real_gate')}; C ${await snap(C)} real ${await lua(C, 'coop.client.real_gate')}`);
    const fromA = A.logs.length;
    await route(d, A, T.sight);
    for (let i = 0; i < 60 && !A.hasLog(/pair battle with/, fromA); i++) { await A.press(KEY.A, 4, 4); await d.step(14); }
    const both = await d.until(async () => (await pairState(A)) === 'battle' && (await pairState(B)) === 'battle', { max: 1500 });
    t.check(`(4) ${T.name} sees A and battles as a pair battle with B, the seat together (3 Pokémon each)`, both >= 0
      && A.hasLog(/pair battle with/, fromA) && (await lua(A, 'coop.client.ally')) === '1',
      `${both} frames; ${A.logs.slice(fromA).filter((l) => /trainer battle|pair battle/.test(l)).join(' | ')}; pair A ${await pairState(A)}, B ${await pairState(B)}`);
    const pc = await pos(C);
    t.check('(4) C is not in it: no pair battle and C walks on alone', (await pairState(C)) === 'nil' && pc.group === PLACE.home.group && pc.map === PLACE.home.map,
      `C ${posStr(pc)} pair ${await pairState(C)}`);
  } finally { await d.close(); }
}
