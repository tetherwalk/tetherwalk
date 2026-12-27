// SPDX-License-Identifier: GPL-3.0-or-later

// reset-partner-waits: a partner who resets is not waited for. (step) B is parked at a per-player step of a shared scene (a scripted
// wild battle) and A resets inside its own battle. (away) The same with B's connection down while A resets. (box) Dialogue rule
// "both": B pressed A on a shared text box and waits for A, who resets. (question) A resets with a shared yes/no open in both
// games. In all of them B goes on alone, A picks CONTINUE (its title screen and menu take its A) and both can walk.
// Invented memory setup (it does not exist in the game): the scripts run from free RAM and are marked as shared scenes, the
// Pokémon are built by the bench, and A's save is made before joining so that no joint save sends B back to the title screen.
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { A, pos, posStr, cb2, inOverworld, giveOwn } from '../lib/game.mjs';
import { saveAlone } from '../lib/continue-bench.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { writeScene, startScene, where, SCENE_AT } from './screen-sync-shared-scene.mjs';

export const title = 'a partner who resets is no longer waited for: at a per-player step of a scene, on a shared text box';
export const unlocked = true;

const TAUROS = 128, L50 = 156250, RATTATA = 19;
export const STRONG = { species: TAUROS, level: 50, hp: 200, stat: 300, moves: [[33, 35]], exp: L50 };
// their own and low: another trainer's above the badge's level sleeps instead of fighting, and in Radical Red the player's own too
const FIGHTER = { ...STRONG, level: 12, exp: 5 * 12 ** 3 / 4 }; // the slow curve: below its level the bar never ends
// lockall, setwildbattle(species, level, no item), dowildbattle, releaseall, end
export const WILD = [0x69, 0xb6, RATTATA & 0xff, RATTATA >> 8, 2, 0, 0, 0xb7, 0x6b, 0x02];

export const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
export const press = async (d, e, key = 'A', after = 16) => { await e.keys(KEY[key]); await d.step(4); await e.keys(0); await d.step(after); };

// the pause box of a game whose partner is not in: the scene before it is over (it never opens on top of a script)
export const paused = async (e) => (await e.lua('local s = coop.client.trade.s; return tostring(s ~= nil and s.role == "W")')) === 'true';

async function canWalk(d, e) {
  const p = await pos(e);
  for (const dir of ['DOWN', 'LEFT', 'RIGHT', 'UP']) {
    const q = await d.walk(e, dir, 1);
    if (q && (q.x !== p.x || q.y !== p.y || q.group !== p.group || q.map !== p.map)) return true;
  }
  return false;
}
// both are free (no script, no lock) and each takes a step
export async function playOn(t, d, what) {
  const ok = await d.until(async () => (await free(d.A)) && (await free(d.B)), { max: 900 });
  const walked = ok >= 0 && (await canWalk(d, d.A)) && (await canWalk(d, d.B));
  t.check(`${what}: both play on (free, no text box or lock left, each takes a step)`, walked,
    `free after ${ok}; A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
}
// reset without saving: the title screen is up (the partner hears it from the hellos)
export async function softReset(d, e) { await e.reset(); await d.step(240); }
// CONTINUE, then until the mod runs the loaded game (FireRed and LeafGreen: after the Quest Log recap)
export async function reload(d, e) {
  if ((await continueGame(d, e)) < 0) return false;
  return (await d.until(async () => (await e.lua('return tostring(coop.client.ingame == true)')) === 'true' && (await free(e)), { max: 3600 })) >= 0;
}
// a new pair, A's save made before joining (`before` sets up what both games need first)
export async function savedPair(states, before) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    if (before) await before(d);
    if ((await saveAlone(d, d.A)) < 0) throw new Error('A cannot save before joining');
    await d.connect(); await d.step(60);
  } catch (x) { await d.close(); throw x; }
  return d;
}
// runs each case in its own pair; a case that cannot be set up fails by its name and the others still run
export async function cases(t, list) {
  for (const [name, run] of list) {
    let d;
    try { d = await run((x) => { d = x; return x; }); }
    catch (x) { t.check(`${name}: the case runs to its end`, false, x.message); }
    finally { if (d) await d.close(); }
  }
}

export default async function (t, states) {
  await cases(t, [['step', async (keep) => {
    const d = keep(await savedPair(states, async (x) => { for (const e of [x.A, x.B]) await giveOwn(e, FIGHTER); }));
    for (const e of [d.A, d.B]) {
      await writeScene(e);
      for (let i = 0; i < WILD.length; i++) await e.w8(SCENE_AT + i, WILD[i]);
    }
    await Promise.all([startScene(d.A), startScene(d.B)]);
    const inBattle = await d.until(async () => !(await inOverworld(d.A)) && !(await inOverworld(d.B)), { max: 600 });
    t.check('step: the wild battle starts in both games', inBattle >= 0, `cb2 A ${(await cb2(d.A)).toString(16)}, B ${(await cb2(d.B)).toString(16)}`);
    const from = d.B.logs.length;
    // the step opens with the battle: B fights it to the end and is back in the overworld, parked, before A resets
    for (let i = 0; i < 120 && !(await inOverworld(d.B)); i++) await press(d, d.B, 'A', 24);
    await d.step(300);
    t.check('step: B won its battle and waits for A, who is still in battle (precondition)',
      d.B.hasLog(/story step \d+ of scene 0: /, from) && !d.B.hasLog(/both done/, from) && (await inOverworld(d.B)) && !(await free(d.B)) && !(await inOverworld(d.A)),
      d.B.logs.slice(from).filter((l) => !l.startsWith('@@')).slice(-6).join(' / '));
    await softReset(d, d.A);
    // its scene is over; B then stands in the pause box until A's game is back
    const went = await d.until(async () => d.B.hasLog(/story step \d+ of scene 0: both done/, from) && (await paused(d.B)), { max: 600 });
    t.check('step: A reset: B stops waiting and its scene ends', went >= 0, `after ${went}`);
    t.check('step: A picks CONTINUE', await reload(d, d.A));
    await playOn(t, d, 'step');
    return d;
  }], ['away', async (keep) => {
    const d = keep(await savedPair(states, async (x) => { for (const e of [x.A, x.B]) await giveOwn(e, FIGHTER); }));
    for (const e of [d.A, d.B]) {
      await writeScene(e);
      for (let i = 0; i < WILD.length; i++) await e.w8(SCENE_AT + i, WILD[i]);
    }
    await Promise.all([startScene(d.A), startScene(d.B)]);
    const inBattle = await d.until(async () => !(await inOverworld(d.A)) && !(await inOverworld(d.B)), { max: 600 });
    t.check('away: the wild battle starts in both games', inBattle >= 0, `cb2 A ${(await cb2(d.A)).toString(16)}, B ${(await cb2(d.B)).toString(16)}`);
    const from = d.B.logs.length;
    const room = async (e, on) => (await e.lua('return tostring(coop.client.in_room and coop.client.partner_present)')) === String(on);
    await d.B.lua('coop.client._may_reconnect = function() return false end; return "ok"');
    d.net.cut(d.B);
    const away = await d.until(async () => (await room(d.A, false)) && (await room(d.B, false)), { max: 600 });
    await softReset(d, d.A);
    await d.B.lua('coop.client._may_reconnect = nil; return "ok"');
    const back = await d.until(async () => (await room(d.A, true)) && (await room(d.B, true)), { max: 2400 });
    t.check('away: B drops in its battle, A resets meanwhile and B comes back (precondition)', away >= 0 && back >= 0 && !(await inOverworld(d.B)), `away ${away}, back ${back}`);
    for (let i = 0; i < 120 && !(await inOverworld(d.B)); i++) await press(d, d.B, 'A', 24);
    const went = await d.until(async () => d.B.hasLog(/story step \d+ of scene 0: both done/, from) && (await paused(d.B)), { max: 2400 });
    t.check('away: B reaches the step after A left: it is not held there and its scene ends', went >= 0,
      `after ${went}; ${d.B.logs.slice(from).filter((l) => !l.startsWith('@@')).slice(-4).join(' / ')}`);
    t.check('away: A picks CONTINUE', await reload(d, d.A));
    await playOn(t, d, 'away');
    return d;
  }], ['box', async (keep) => {
    const d = keep(await savedPair(states));
    await d.A.lua('coop.client:set_rule("dialogue", "both")');
    if ((await d.until(async () => (await d.B.lua('return tostring(coop.client:_rules().dialogue)')) === 'both', { max: 300 })) < 0) throw new Error('rule dialogue=both does not reach B');
    await writeScene(d.A); await writeScene(d.B);
    await Promise.all([startScene(d.A), startScene(d.B)]);
    const up = await d.until(async () => (await where(d.A)) === 'page' && (await where(d.B)) === 'page', { max: 600 });
    await d.step(60);
    await press(d, d.B, 'A', 90);
    t.check('box: B pressed A and its box waits for A (precondition)', up >= 0 && (await where(d.B)) === 'page', `B ${await where(d.B)}`);
    await softReset(d, d.A);
    let over = false; // the scene's boxes closed, then the pause box until A's game is back
    for (let i = 0; i < 20 && !over; i++) { await press(d, d.B, 'A', 60); over = (await paused(d.B)) && !['page', 'button', 'yesno'].includes(await where(d.B)); }
    t.check('box: A reset: B closes every box of the scene alone', over, `B ${await where(d.B)}`);
    t.check('box: A picks CONTINUE', await reload(d, d.A));
    await playOn(t, d, 'box');
    return d;
  }], ['question', async (keep) => {
    // the default dialogue rule: a shared yes/no waits for both answers in any mode
    const d = keep(await savedPair(states));
    await writeScene(d.A); await writeScene(d.B);
    await Promise.all([startScene(d.A), startScene(d.B)]);
    let up = false;
    for (let i = 0; i < 20 && !up; i++) { up = (await where(d.A)) === 'yesno' && (await where(d.B)) === 'yesno'; if (!up) await press(d, d.A, 'A', 60); }
    t.check('question: the yes/no is open in both games (precondition)', up, `A ${await where(d.A)}, B ${await where(d.B)}`);
    await softReset(d, d.A);
    t.check('question: A picks CONTINUE', await reload(d, d.A), `cb2 ${(await cb2(d.A)).toString(16)}`);
    for (let i = 0; i < 20 && !(await free(d.B)); i++) await press(d, d.B, 'A', 60);
    await playOn(t, d, 'question');
    return d;
  }]]);
}
