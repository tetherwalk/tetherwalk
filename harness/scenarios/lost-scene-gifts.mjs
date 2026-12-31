// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { A as SYM, bagCount, clearFlag, giveItem, giveOwn, inOverworld, pos, posStr, setVar } from '../lib/game.mjs';
import { REC, sym } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { teleport } from '../lib/story-case.mjs';
import { joint, saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';

export const title = 'a scene with a battle each: its gift reaches both, once, whoever loses';
export const unlocked = true;

const FOREST = [1, 109], TOWER = [1, 93], AWAY = [3, 0];
const SILPH_SCOPE = 359, TICK = 6, LIMIT = 4000, HELD = 900;
const WEAK = { level: 5, hp: 1, stat: 1, moves: [[10, 35]] };
// Low enough to obey with no badge (Radical Red's level cap), with numbers that win all the same against the level 100 Mew the
// hack puts in the forest, by Shadow Ball, to which neither foe is immune
const WINNER = { level: 14, exp: 2400, hp: 999, stat: 999, moves: [[247, 15]] };

const SCENES = {
  lostelle: {
    item: { rr41: 593, bpre: 147 }, map: FOREST, at: [[5, 8], [5, 9]],
    async setup(e) { await setVar(e, 0x79, 1); await clearFlag(e, 0x7A); await clearFlag(e, 0x2A3); },
    async begin(d) { await d.A.keys(KEY.LEFT); await d.step(4); await d.A.keys(0); await d.step(20); await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); },
  },
  ghost: {
    item: { rr41: 224 }, map: TOWER, at: [[11, 14], [11, 13]],
    async setup(e) { await setVar(e, 0x59, 0); await giveItem(e, SILPH_SCOPE, 1, 'key'); },
    async begin(d) { await d.A.keys(KEY.DOWN); await d.step(16); await d.A.keys(0); },
  },
};

// name, who loses (0, 1 or nobody), whose battle waits until the other has finished (or for HELD ticks)
const CASES = [
  ['A loses first', 0, 1], ['A loses after B has won', 0, 0], ['B loses after A has won', 1, 1],
  ['both win', null, null], ['both win, B long after A', null, 1],
];

const free = async (e) => (await inOverworld(e)) && (await e.r8(SYM.sGlobalScriptContextStatus)) === 2 && (await e.r8(SYM.sLockFieldControls)) === 0;

// A on every text and menu until both have fought and are free; `held` presses nothing in its battle until the other is free
async function play(d, held) {
  const jobs = d.all.map((e) => ({ e, fought: false, still: 0, waited: 0 }));
  for (let t = 1; t <= LIMIT; t++) {
    for (const [k, j] of jobs.entries()) {
      const ow = await inOverworld(j.e), idle = ow && (await free(j.e));
      if (!ow && !j.fought) { j.fought = true; j.began = t; }
      j.still = j.fought && idle ? j.still + 1 : 0;
      if (j.still === 40) j.ended ??= t;
      const hold = k === held && !ow && !jobs[1 - k].ended && j.waited++ < HELD;
      // a player who has not fought yet and is free is waiting for the scene: a press would talk to someone again
      await j.e.keys(!hold && !idle && t % 3 === 0 ? KEY.A : 0);
    }
    await d.step(TICK);
    if (jobs.every((j) => j.ended)) break;
  }
  for (const j of jobs) await j.e.keys(0);
  await d.step(900);
  return jobs;
}

async function one(t, states, name, scene, [label, loser, held]) {
  const item = scene.item[REC.id];
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const n = (s) => `${name}, ${label}: ${s}`;
  const counts = async () => [await bagCount(d.A, item), await bagCount(d.B, item)];
  const once = async (s, extra = '') => { const c = await counts(); t.check(n(`${s}: one each`), c[0] === 1 && c[1] === 1, `A ${c[0]}, B ${c[1]}${extra}`); };
  try {
    await d.connect();
    for (const [k, e] of d.all.entries()) {
      await giveOwn(e, k === loser ? WEAK : WINNER); // its own: a traded one that strong would disobey and could lose
      await scene.setup(e);
    }
    await d.step(120);
    // B first: whoever talks arrives last, beside the giver (seen here: the first to arrive ends a few tiles away)
    for (const k of [1, 0]) await teleport(d, d.all[k], ...scene.map, ...scene.at[k]);
    await d.step(200);
    const had = await counts();
    await scene.begin(d);
    const jobs = await play(d, held);
    const outcome = await Promise.all(d.all.map((e) => e.r8(sym('gBattleOutcome'))));
    const where = await Promise.all(d.all.map(async (e) => posStr(await pos(e))));
    const want = [0, 1].map((k) => (k === loser ? 2 : 1));
    const flow = jobs.map((j, k) => `${'AB'[k]} battle at ${j.began ?? 'never'}, free at ${j.ended ?? 'never'}, ${j.waited} held, at ${where[k]}`).join('; ');
    t.check(n('both fight and the outcomes are the ones meant'), had[0] === 0 && had[1] === 0 && jobs.every((j) => j.ended) && outcome.join() === want.join(), `outcomes ${outcome}; ${flow}`);
    const said = d.all.flatMap((e, i) => e.logs.filter((l) => /story item|delivery/.test(l)).map((l) => `${'AB'[i]}: ${l}`)).join(' | ');
    await once('after the scene', `; ${said}`);
    for (const e of d.all) await teleport(d, e, ...AWAY, 10, 10);
    await d.step(300);
    for (const [k, e] of d.all.entries()) await teleport(d, e, ...scene.map, ...scene.at[k]);
    await d.step(600);
    await once('after leaving the map and coming back');
    const saved = await saveFromMenu(d, d.A);
    t.check(n('joint save'), saved.frames >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1, `${saved.frames} frames`);
    // one at a time: a title screen left waiting goes off to its demo
    const back = [];
    for (const e of d.all) { await e.reset(); back.push(await continueGame(d, e)); }
    await d.step(900);
    t.check(n('both Continue'), back.every((x) => x >= 0), `${back}`);
    await once('after the save and Continue');
    const errs = d.all.flatMap((e) => luaErrors(e));
    t.check(n('no Lua error'), errs.length === 0, errs.slice(0, 2).join(' | '));
  } catch (x) {
    t.check(n('runs without error'), false, x.stack ?? x.message);
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (REC.id !== 'rr41' && REC.id !== 'bpre') { t.note('the scenes and their gifts are FireRed\'s and Radical Red\'s'); return; }
  for (const [name, scene] of Object.entries(SCENES)) {
    if (!scene.item[REC.id]) continue;
    for (const c of CASES) if (`${name}, ${c[0]}`.includes(process.env.LOST_CASE ?? '')) await one(t, states, name, scene, c);
  }
}
