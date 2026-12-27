// SPDX-License-Identifier: GPL-3.0-or-later

// vermilion-trash-cans (public issue 15): Lt. Surge's two switches. The cans are rolled by each game on its own when the gym
// loads (vars 0x4000 and 0x4001, the temp flag 1 = first switch found), while a press on a can is one shared scene that runs in
// both games: with different cans one game finds a switch and the other does not, and the two wait for each other on different
// boxes. The scene now runs on the asker's puzzle in both games.
// Cases: (1) different cans: the first switch, then the second; the gate opens in both; (2) a wrong second can resets both;
// (3) the partner leaves the gym and comes back in between; (4) the gate was opened where the partner's script did not run (the
// flag arrives with no map load); (5) both press different cans at the same moment; (6) a cut and the return in between;
// (7) a partner that keeps its own puzzle (an older version): the scene still ends; (8) what a save made in the middle by an
// older version brings back (one game past its first switch, the other not, different cans): the next press settles it.
// COOP_CASE=advice (only when named) is for a couple stuck on an older version (COOP_LUA_A and COOP_LUA_B): the host changes
// "Text boxes of a shared scene" to "Either player skips", each player presses A on the box in their own game, and the two go on to
// open the gate.
// Invented memory setup (it does not exist in the game): both warped into the gym from Pallet Town with the three gym trainers
// beaten, and each game's two cans written so that they differ.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, warpVia, flag, setFlag, setVar, varGet, inOverworld } from '../lib/game.mjs';
import { PLACE, FAMILY, K, REC, sym } from '../lib/addr.mjs';
import { free, stepTo } from './frlg-starters-pick.mjs';

export const title = 'Vermilion gym: the two switches in the trash cans are the same for both players of a shared scene';
export const skip = () => (FAMILY === 'frlg' ? undefined : 'not on this game: Lt. Surge\'s trash cans are FireRed\'s and LeafGreen\'s');

const GYM = [9, 6], TRAINERS = [220, 141, 423], // trainer ids: Baily, Dwayne, Tucker
  OPEN = 0x264, FIRST = 1; // FLAG_TEMP_1
const PATIENCE = 90; // presses a scene may take before it counts as stuck
// cans 1..15 in three rows of five: the tile to stand on (facing up). Only columns the gym's trainers do not block.
const tile = (n) => [1 + 2 * ((n - 1) % 5), 11 + 2 * Math.floor((n - 1) / 5)];

export const cans = async (e) => [await varGet(e, 0), await varGet(e, 1), await flag(e, FIRST)];
export async function setCans(e, a, b) { await setVar(e, 0, a); await setVar(e, 1, b); }
// the barrier: the middle floor tile of the beams (5,6) is a wall while closed
const SOLID = sym('gBackupMapLayout');
export async function closed(e) {
  const width = await e.r32(SOLID), map = await e.r32(SOLID + 8);
  return ((await e.r16(map + 2 * ((5 + 7) + width * (6 + 7)))) & 0x0c00) !== 0;
}
const lua = (e, x) => e.lua(`return tostring(${x})`);
export const state = async (e) => `${posStr(await pos(e))} cans ${(await cans(e)).join('/')} open ${await flag(e, OPEN)} `
  + `script ${await e.r8(A.sGlobalScriptContextStatus)} lock ${await e.r8(A.sLockFieldControls)} scene ${await lua(e, 'coop.client.scene and coop.client.scene.state')}`;

export async function warpGym(d, e, x, y) { await warpVia(e, GYM[0], GYM[1], x, y, { adv: (n) => d.step(n) }); }
export async function atGym(d, a = [3, 13], b = [6, 15]) {
  for (const e of [d.A, d.B]) for (const f of TRAINERS) await setFlag(e, K.TRAINER_FLAGS_START + f);
  await warpGym(d, d.B, ...b);
  await warpGym(d, d.A, ...a);
  await d.step(120);
}

// `e` walks below can n along the free rows (column 4 is clear top to bottom) and faces it
export async function atCan(d, e, n) {
  const [x, y] = tile(n);
  const p = await pos(e);
  if (p.y !== y) { await stepTo(e, 4, p.y); await stepTo(e, 4, y); }
  await stepTo(e, x, y);
  await d.step(20);
  await e.press(KEY.UP, 6, 10);
  await d.step(10);
  const q = await pos(e);
  if (q.x !== x || q.y !== y) throw new Error(`${e.name} does not reach can ${n}: ${posStr(q)}`);
}

// Plays the scene that a press on a can starts: A in each game only while it waits at a box (a press with no box open would be a
// new talk with the can), until both are free again. -1: stuck
export async function play(d, who = [d.A]) {
  for (const e of who) await e.keys(KEY.A);
  await d.step(4);
  for (const e of who) await e.keys(0);
  await d.step(90);
  let quiet = 0;
  for (let i = 0; i < PATIENCE; i++) {
    if ((await free(d.A)) && (await free(d.B))) { if (++quiet >= 4) return i; } else {
      quiet = 0;
      const at = [];
      for (const e of [d.A, d.B]) at.push(await lua(e, 'coop.client.screen.last and coop.client.screen.last.ready') === 'true');
      for (const [k, e] of [d.A, d.B].entries()) if (at[k]) await e.keys(KEY.A);
    }
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(26);
  }
  return -1;
}

async function run(t, states, label, body, at = []) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.A.lua('coop.client:set_rule("dialogue", "both")'); // the game's own default
    await d.step(60);
    await atGym(d, ...at);
    await body(d);
  } finally { await d.close(); }
}

const both = async (d) => `A ${await state(d.A)}; B ${await state(d.B)}`;
const same = async (d) => JSON.stringify(await cans(d.A)) === JSON.stringify(await cans(d.B));

// Radical Red's gym has a puzzle of its own: nothing is rolled, the first switch is always in the last can and the second in
// the first one, reached from the tile beside it (a trainer stands on the way to the tile below). Both are saved flags.
const HACK_FIRST = 0x10bd;
async function hack(t, states, one, two) {
  const [a, b] = [[7, 15], [4, 9]];
  await run(t, states, one, async (d) => {
    const first = async () => [await flag(d.A, HACK_FIRST), await flag(d.B, HACK_FIRST)].join();
    await atCan(d, d[one], 15);
    t.check(`(${one}) setup: no switch open yet`, (await first()) === '0,0' && (await closed(d.A)) && (await closed(d.B)), await both(d));
    let n = await play(d, [d[one]]);
    t.check(`(${one}) the first switch: the scene ends and it is open in both games`, n >= 0 && (await first()) === '1,1', `${n} presses; first ${await first()}; ${await both(d)}`);
    if (n < 0) return;
    // the scene left both beside the can; the partner stays within the "Together" radius of the other one
    for (const [x, y] of [[7, 15], [6, 13]]) await stepTo(d[one], x, y);
    for (const [x, y] of [[4, 15], [4, 9], [2, 9], [2, 10]]) await stepTo(d[two], x, y);
    await d.step(20); await d[two].press(KEY.LEFT, 6, 10); await d.step(10);
    n = await play(d, [d[two]]);
    t.check(`(${one}) the partner presses the second: the gate opens in both games and both are free`, n >= 0 && (await flag(d.A, OPEN)) === 1 && (await flag(d.B, OPEN)) === 1
      && !(await closed(d.A)) && !(await closed(d.B)), `${n} presses; beams closed A ${await closed(d.A)} B ${await closed(d.B)}; ${await both(d)}`);
  }, one === 'A' ? [a, b] : [b, a]);
}

export default async function (t, states) {
  if (REC.id === 'rr41') { await hack(t, states, 'A', 'B'); await hack(t, states, 'B', 'A'); return; }
  t.note('invented setup: warp into the gym, its trainers beaten, different cans written in each game');
  const only = process.env.COOP_CASE;
  const cases = {
    first: async (d) => {
      t.note(`cans as each game rolled them: ${await both(d)}`);
      await setCans(d.A, 7, 8); await setCans(d.B, 3, 4);
      await atCan(d, d.A, 7);
      let n = await play(d);
      t.check('(1) A presses its first switch: the scene ends in both and both have the first switch open', n >= 0 && (await flag(d.A, FIRST)) === 1 && (await flag(d.B, FIRST)) === 1,
        `${n} presses; ${await both(d)}`);
      if (n < 0) return;
      await atCan(d, d.A, 8);
      n = await play(d);
      t.check('(1) the second switch: the gate opens in both games and both are free', n >= 0 && (await flag(d.A, OPEN)) === 1 && (await flag(d.B, OPEN)) === 1
        && !(await closed(d.A)) && !(await closed(d.B)), `${n} presses; beams closed A ${await closed(d.A)} B ${await closed(d.B)}; ${await both(d)}`);
    },
    reset: async (d) => {
      await setCans(d.A, 7, 8); await setCans(d.B, 3, 4);
      await atCan(d, d.A, 7);
      let n = await play(d);
      t.check('(2) first switch found', n >= 0 && (await flag(d.B, FIRST)) === 1, `${n}; ${await both(d)}`);
      if (n < 0) return;
      await atCan(d, d.A, 3);
      n = await play(d);
      t.check('(2) a wrong second can: both are free, the first switch is closed again in both', n >= 0 && (await flag(d.A, FIRST)) === 0 && (await flag(d.B, FIRST)) === 0
        && (await flag(d.A, OPEN)) === 0, `${n}; ${await both(d)}`);
      // the game rolled new cans in each one: B asks now, on its own
      const [s1, s2] = await cans(d.B);
      const pick = [2, 3, 4, 7, 8, 9, 12, 13, 14];
      await setCans(d.B, 9, 14); await setCans(d.A, 2, 3);
      t.note(`after the reset the game had rolled B ${s1}/${s2}; rewritten so that the two differ: ${pick.length} reachable cans`);
      await atCan(d, d.B, 9);
      n = await play(d, [d.B]);
      t.check('(2) B presses its first switch: open in both', n >= 0 && (await flag(d.A, FIRST)) === 1 && (await flag(d.B, FIRST)) === 1, `${n}; ${await both(d)}`);
      await atCan(d, d.B, 14);
      n = await play(d, [d.B]);
      t.check('(2) B presses the second: the gate opens in both', n >= 0 && (await flag(d.A, OPEN)) === 1 && (await flag(d.B, OPEN)) === 1, `${n}; ${await both(d)}`);
    },
    leave: async (d) => {
      await setCans(d.A, 7, 8); await setCans(d.B, 3, 4);
      await atCan(d, d.A, 7);
      let n = await play(d);
      t.check('(3) first switch found', n >= 0, `${n}; ${await both(d)}`);
      if (n < 0) return;
      await warpOutAndIn(d, d.B);
      t.note(`B left the gym and came back: ${await both(d)}`);
      await atCan(d, d.A, 8);
      n = await play(d);
      t.check('(3) A, who stayed, presses the second switch: the gate opens in both', n >= 0 && (await flag(d.A, OPEN)) === 1 && (await flag(d.B, OPEN)) === 1, `${n}; ${await both(d)}`);
    },
    alone: async (d) => {
      // A opened it where B's script did not run: what reaches B is the shared flag, on a map already loaded
      await setFlag(d.A, OPEN);
      await d.until(async () => (await flag(d.B, OPEN)) === 1, { max: 300 });
      await d.step(120);
      t.note(`(4) the flag alone, gym still loaded: beams closed B ${await closed(d.B)} (the game redraws them on the next load)`);
      await warpOutAndIn(d, d.B);
      t.check('(4) the gate A opened alone is open in B after leaving and entering, and B is free', (await flag(d.B, OPEN)) === 1 && !(await closed(d.B))
        && (await free(d.B)), `beams closed B ${await closed(d.B)}; ${await both(d)}`);
    },
    cut: async (d) => {
      await setCans(d.A, 7, 8); await setCans(d.B, 3, 4);
      await atCan(d, d.A, 7);
      let n = await play(d);
      t.check('(6) first switch found', n >= 0, `${n}; ${await both(d)}`);
      if (n < 0) return;
      d.net.down(d.B);
      await d.until(async () => (await lua(d.A, 'coop.client.partner_present')) !== 'true', { max: 900 });
      await d.step(1200); // past the grace of a shared scene
      d.net.up(d.B);
      const back = await d.until(async () => (await lua(d.A, 'coop.client.partner_present and coop.client.synced')) === 'true'
        && (await lua(d.B, 'coop.client.partner_present and coop.client.synced')) === 'true', { max: 2700 });
      await d.step(400);
      t.check('(6) after a cut and the return both are free', back >= 0 && (await free(d.A)) && (await free(d.B)), `${back} frames; ${await both(d)}`);
      await atCan(d, d.B, 8);
      n = await play(d, [d.B]);
      t.check('(6) B presses the second switch after the return: the scene ends, one puzzle in both', n >= 0 && (await same(d)), `${n}; ${await both(d)}`);
    },
    together: async (d) => {
      await setCans(d.A, 7, 8); await setCans(d.B, 3, 4);
      await atCan(d, d.A, 7); await atCan(d, d.B, 3);
      const n = await play(d, [d.A, d.B]);
      t.check('(5) both press different cans at the same moment: the scenes end, both free, one puzzle in both',
        n >= 0 && (await same(d)), `${n}; ${await both(d)}`);
    },
    saved: async (d) => {
      // a save keeps the two cans and the temp flag, so this is how an older version's couple continues from one
      await setCans(d.A, 7, 8); await setCans(d.B, 3, 4); await setFlag(d.A, FIRST);
      await atCan(d, d.A, 8);
      const n = await play(d);
      t.check('(8) one game had its first switch and the other had not: the press on the second opens the gate in both',
        n >= 0 && (await flag(d.A, OPEN)) === 1 && (await flag(d.B, OPEN)) === 1, `${n}; ${await both(d)}`);
    },
    older: async (d) => {
      // a partner that does not take the asker's puzzle (an older version): the two games take different branches of the scene
      await d.B.lua('coop.client._temps_put = function() end');
      await setCans(d.A, 7, 8); await setCans(d.B, 3, 4);
      await atCan(d, d.A, 7);
      let n = await play(d);
      t.check('(7) different puzzles on different versions: the scene ends and both are free', n >= 0, `${n}; ${await both(d)}`);
      if (n < 0) return;
      await atCan(d, d.A, 8);
      n = await play(d);
      t.check('(7) the second switch of the one who asks: the gate flag reaches both and both are free', n >= 0 && (await flag(d.A, OPEN)) === 1
        && (await flag(d.B, OPEN)) === 1, `${n}; ${await both(d)}`);
    },
  };
  const advice = async (d) => {
    await setCans(d.A, 7, 8); await setCans(d.B, 3, 4);
    await atCan(d, d.A, 7);
    let n = await play(d);
    t.check('(advice) the two are stuck to begin with', n < 0, `${n}; ${await both(d)}`);
    await d.A.lua('coop.client:set_rule("dialogue", "either")');
    await d.step(60);
    n = await play(d, []); // A in each game while it waits at a box
    t.check('(advice) the host changes the rule, then each presses A on their own box: both are free', n >= 0, `${n}; ${await both(d)}`);
    if (n < 0) return;
    await atCan(d, d.A, 8);
    n = await play(d);
    const flags = [await flag(d.A, OPEN), await flag(d.B, OPEN)], walls = [await closed(d.A), await closed(d.B)];
    for (const [k, e] of [d.A, d.B].entries()) if (walls[k]) await warpOutAndIn(d, e);
    t.check('(advice) the second switch: the gate opens in both games (after leaving and entering where its beams are still drawn)',
      n >= 0 && flags.join() === '1,1' && !(await closed(d.A)) && !(await closed(d.B)) && (await free(d.A)) && (await free(d.B)),
      `${n} presses; flag A ${flags[0]} B ${flags[1]}; beams still drawn before leaving A ${walls[0]} B ${walls[1]}; ${await both(d)}`);
  };
  if (only === 'advice') { await run(t, states, 'advice', advice); return; }
  for (const [name, body] of Object.entries(cases)) if (!only || only === name) await run(t, states, name, body);
}

// out through the gym's door and back (the game rolls new cans and clears the temp flag, as it does for a player)
export async function warpOutAndIn(d, e) {
  await stepTo(e, 4, (await pos(e)).y);
  await stepTo(e, 4, 16); await stepTo(e, 5, 16); await stepTo(e, 5, 18); // the gym guide stands at (4,17)
  await e.keys(KEY.DOWN);
  const out = await d.until(async () => (await pos(e)).map !== GYM[1], { max: 300 });
  await e.keys(0); await d.step(120);
  for (let i = 0; i < 600 && !((await inOverworld(e)) && (await pos(e)).map === GYM[1]); i++) {
    if (i === 0) await e.keys(KEY.UP);
    await d.step(1);
  }
  await e.keys(0); await d.step(90);
  if (out < 0 || (await pos(e)).map !== GYM[1]) throw new Error(`${e.name} did not leave and come back: ${posStr(await pos(e))}`);
}
