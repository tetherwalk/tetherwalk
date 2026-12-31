// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-fossil-behind-trainer: the way to a choice crosses a story scene, and the partner has already chosen.
// (1) A holds a fossil and waits for B's choice; B has not met the trainer who guards them, whose trigger is on the only way. The
// scene cannot be shared (A's game holds its own script), so B plays it alone: the battle is B's, the story moves on in both, B
// takes the other fossil and both go on. B loses to them once before: the whiteout is the game's own, and they come back.
// (2) How A can be there with the trainer unbeaten: a step onto the trigger that a pair battle interrupts. B's wild encounter
// reaches A on the first frame of that step and half way through it (the request is held in the bench until then, as a slow network does). The battle waits for
// the step to end; afterwards the scene is still due and A is not past it.
// Pass = (1) B crosses the trigger and wins within the bound, each has its own fossil and not the other's, the scene's var, the
// trainer and the done flag are the same in both, both free; (2) A never gets above the trigger with its scene unplayed.
// Invented memory setup (it does not exist in the game): two new games, each with a level 100 lead that obeys, the scene's var 0 and the
// trainer unbeaten, warped into Mt. Moon B2F. Only on a game with PLACE.fossils (FireRed, Radical Red).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, warpVia, flag, setFlag, setVar, varGet, bagCount, giveOwn, inOverworld, runFromBattle } from '../lib/game.mjs';
import { PLACE, K } from '../lib/addr.mjs';
import { face, pickAlone, playOut, unset } from './frlg-dojo-pick.mjs';
import { free, st, stepTo } from './frlg-starters-pick.mjs';

export const title = 'FireRed Mt. Moon: the trainer before the fossils never stands between the partner and the choice A waits for';

const TRIGGER = [14, 11], STRONG = { level: 100, exp: 1059860, hp: 999, stat: 999, moves: [[53, 35], [45, 40]] }; // Flamethrower: no Ghost is immune to it

// Two new games on the place's map with the trainer still to beat, A at tile a and B at tile b
async function atTheTrainer(states, P, a, b, repel) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect();
  for (const e of [d.A, d.B]) {
    await giveOwn(e, STRONG);
    for (const f of PLACE.obeyCap?.off ?? []) await setFlag(e, f); // Radical Red: the lead obeys at any level
    if (repel || e === d.A) await setVar(e, K.VAR_REPEL_STEP_COUNT - 0x4000, 250);
    await setVar(e, P.scene, 0);
    for (const f of [P.beaten, P.done, ...P.hide, ...P.own]) await unset(e, f);
  }
  await warpVia(d.A, P.group, P.map, a[0], a[1], { adv: (n) => d.step(n) });
  await warpVia(d.B, P.group, P.map, b[0], b[1], { adv: (n) => d.step(n) });
  await d.step(60);
  return d;
}

// B holds UP, and A through whatever opens on the way (B now and then: a yes/no); the frames until `done`, or -1
async function crossing(d, done, max = 12000) {
  for (let used = 0; used < max; used += 18) {
    const f = await free(d.B);
    await d.B.keys(f ? KEY.UP : used % 72 === 54 ? KEY.B : KEY.A); await d.step(4); if (!f) await d.B.keys(0); await d.step(14);
    if (await done()) { await d.B.keys(0); return used; }
  }
  await d.B.keys(0);
  return -1;
}

async function behindTheTrainer(t, states, P) {
  const d = await atTheTrainer(states, P, P.a[0], [14, 13], true);
  try {
    await face(d, d.A, P.a[0]);
    const chose = await pickAlone(d, d.A, 0);
    for (let k = 0; k < 6; k++) { await d.A.press(KEY.A, 4, 60); await d.step(60); }
    t.check('(1) A takes the first fossil and waits for B\'s choice', chose && d.A.hasLog(/field pick: parked/), await st(d.A));
    // B loses first: the whiteout is the game's own, and the way is still open when they come back
    await giveOwn(d.B, { ...STRONG, hp: 1, stat: 1 });
    const lost = await crossing(d, async () => (await free(d.B)) && (await pos(d.B)).map !== P.map);
    t.check('(1) B loses to the trainer: whited out and free, A still waits', lost >= 0 && !(await free(d.A)), `${lost} frames; B ${posStr(await pos(d.B))} ${await st(d.B)}`);
    await giveOwn(d.B, STRONG);
    if (lost >= 0) await warpVia(d.B, P.group, P.map, 14, 13, { door: [4, 8], key: 'DOWN', adv: (n) => d.step(n) }); // the mat of the home they woke up in
    await d.step(60);
    const used = await crossing(d, async () => (await free(d.B)) && (await pos(d.B)).y < TRIGGER[1]), crossed = used >= 0;
    const said = d.B.logs.filter((l) => /story lock-step|trainer battle/.test(l));
    t.check('(1) B beats the trainer alone and walks on past the trigger', crossed && (await flag(d.B, P.beaten)) === 1,
      `${used} frames; B ${posStr(await pos(d.B))} ${await st(d.B)}; ${said.length} lines: ${said.slice(-4).join(' | ')}`);
    if (!crossed) return;
    await face(d, d.B, P.a[1]);
    const other = await pickAlone(d, d.B, 1);
    const ends = [other && (await playOut(d, d.B, P)), await playOut(d, d.A, P)];
    t.check('(1) B takes the other fossil and both go on', ends[0] && ends[1], `A ${await st(d.A)}; B ${await st(d.B)}`);
    await d.step(600); // what travels between the games arrives a few seconds later
    const bag = async (e) => (await Promise.all(P.items.map((i) => bagCount(e, i)))).join('/');
    t.check('(1) a fossil each', (await bag(d.A)) === '1/0' && (await bag(d.B)) === '0/1', `A ${await bag(d.A)}, B ${await bag(d.B)}`);
    const story = async (e) => [await varGet(e, P.scene), await flag(e, P.beaten), await flag(e, P.done)].join(' ');
    t.check('(1) the story is in step', (await story(d.A)) === '1 1 1' && (await story(d.B)) === '1 1 1', `A ${await story(d.A)}, B ${await story(d.B)}`);
  } finally { await d.close(); }
}

// at: how many frames after the step began the request lands (0 = its first frame: on the new tile, the transition not started)
async function halfWayStep(t, states, P, at) {
  const d = await atTheTrainer(states, P, [14, 13], [14, 15], false);
  try {
    await stepTo(d.A, TRIGGER[0], TRIGGER[1] + 1);
    await d.A.lua('local c = coop.client; c._on_pair_request = function(s, m, from) s.bench_pb = { m, from } end');
    let n = 0;
    for (; n < 9000 && String(await d.A.lua('return coop.client.bench_pb ~= nil')) !== 'true'; n++) {
      await d.B.keys(n % 64 < 32 ? KEY.LEFT : KEY.RIGHT); await d.step(1);
    }
    await d.B.keys(0); await d.A.keys(KEY.UP);
    for (let k = 0; k < 40 && (await pos(d.A)).y !== TRIGGER[1]; k++) await d.step(1);
    await d.step(at);
    if (n >= 9000) throw new Error(`B finds no wild battle: ${await st(d.B)}`);
    await d.A.lua('local c = coop.client; local r = c.bench_pb; c._on_pair_request = nil; c:_on_pair_request(r[1], r[2])');
    t.note(`(2) B's encounter after ${n} frames; the request lands with A at ${posStr(await pos(d.A))}, ${at} frames into the step`);
    let low = 99, battle = false;
    for (let k = 0; k < 400; k++) { // A keeps UP held, through the battle's start and after it
      if (!(await inOverworld(d.A))) { battle = true; break; }
      await d.step(1); low = Math.min(low, (await pos(d.A)).y);
    }
    await d.A.keys(0);
    if (battle) {
      await d.step(200);
      for (let k = 0; k < 6 && !((await inOverworld(d.A)) && (await inOverworld(d.B))); k++) { await runFromBattle(d.A, { battler: 0, maxRounds: 6 }); await runFromBattle(d.B, { battler: 2, maxRounds: 6 }); }
      await d.step(60);
      await d.A.keys(KEY.UP);
      for (let k = 0; k < 90; k++) { await d.step(1); if (await inOverworld(d.A)) low = Math.min(low, (await pos(d.A)).y); }
      await d.A.keys(0);
    }
    t.check(`(2) A is not past the trigger with its scene unplayed (frame ${at} of the step)`, low >= TRIGGER[1] || (await varGet(d.A, P.scene)) === 1,
      `pulled in ${battle}; lowest row ${low}; A ${posStr(await pos(d.A))}, var ${await varGet(d.A, P.scene)}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  const P = PLACE.fossils;
  if (!P) { t.note('not on this game: no PLACE.fossils (Emerald has no Mt. Moon pick)'); return; }
  t.note('invented setup: two new games with a level 100 lead, the fossils\' trainer unbeaten and its scene due, warped into Mt. Moon B2F');
  await behindTheTrainer(t, states, P);
  for (const at of [0, 4]) await halfWayStep(t, states, P, at);
}
