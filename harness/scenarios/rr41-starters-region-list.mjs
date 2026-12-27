// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-starters-region-list: Radical Red, a pair game where both players answer the hack's start-of-game region question themselves
// (public discussion 9: "if you and your partner pick separate regions the game just locks up"). The list of regions is the game's
// script list menu (Task_ListMenuHandleInput), not a yes/no or a multiple choice: without a wait for both on it, each game took its
// own region, ran its own "Johto it is!" box, and in the "wait for both" dialogue mode (the game's default) waited for a press on a
// box the other game never reaches. The rule checked here: the list is a shared menu like the others (answer_conflict "agree").
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-starters-region-list
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, goTo, walk } from '../lib/game.mjs';
import { REC, PLACE, A, sym } from '../lib/addr.mjs';
import { state } from '../lib/boot.mjs';

export const title = 'Radical Red: two players who pick different start regions are asked again, nobody is left waiting';
export const unlocked = true;
export function skip() {
  if (process.env.COOP_LUA_A || process.env.COOP_LUA_B) return 'both games need this build';
  if (REC.id !== 'rr41') return `Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const DONE_VAR = 0x5100, REGION_VAR = 0x5123, JOHTO = 2; // 5100: 2 before the question, 1 after it
const ext = (e, id) => e.r16(PLACE.extVars + (id - 0x5000) * 2);
const listOpen = async (e) => {
  const task = sym('Task_ListMenuHandleInput') | 1;
  for (let i = 0; i < 16; i++) {
    const at = sym('gTasks') + i * 0x28;
    if (await e.r8(at + 4) && await e.r32(at) === task) return true;
  }
  return false;
};
const free = async (e) => await e.r8(A.sGlobalScriptContextStatus) === 2 && await e.r8(A.sLockFieldControls) === 0;
const differ = (e) => e.logs.filter((l) => l.includes('the same answer')).length;

export default async function (t) {
  const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
  const tap = async (es, key) => {
    for (const e of es) await e.keys(key);
    await d.step(6);
    for (const e of es) await e.keys(0);
    await d.step(54);
  };
  const both = async (f) => [await f(d.A), await f(d.B)];
  const look = async () => `list ${await both(listOpen)}, region var ${await both((e) => ext(e, REGION_VAR))}`;
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await e.lua('coop.client:set_rule("dialogue", "both")'); // the game's default
    // both go downstairs, where Mom asks (a shared scene); a short scene at the top of the stairs stops the first one for the other
    for (const e of [d.A, d.B]) {
      await goTo(e, 11, 6, { maxSteps: 12 }); await goTo(e, 11, 2, { maxSteps: 12 });
      for (let i = 0; i < 6 && (await pos(e)).map === 1; i++) await walk(e, 'LEFT', 1);
    }
    await d.step(300);
    for (const e of [d.A, d.B]) for (let i = 0; i < 6 && (await pos(e)).map === 1; i++) { await walk(e, 'LEFT', 1); await d.step(30); }
    await d.step(200);
    for (let i = 0; i < 10 && !(await both(listOpen)).every(Boolean); i++) await tap([d.A, d.B], KEY.A);
    t.check('both games show the region list', (await both(listOpen)).every(Boolean), await look());

    await tap([d.A], KEY.A); await d.step(60); // player 1 picks Johto while player 2 is still choosing
    t.check('player 1\'s pick waits for player 2: nothing applied, the list still open', await listOpen(d.A) && (await ext(d.A, REGION_VAR)) === 0, await look());

    await tap([d.B], KEY.DOWN); await tap([d.B], KEY.A); await d.step(60); // player 2 picks Hoenn
    t.check('two different regions: neither applies, both lists open, both told', (await both(listOpen)).every(Boolean)
      && (await both((e) => ext(e, REGION_VAR))).every((v) => v === 0) && differ(d.A) === 1 && differ(d.B) === 1,
      `${await look()}, told ${differ(d.A)}/${differ(d.B)}`);

    await tap([d.B], KEY.B); await tap([d.A], KEY.A); await d.step(60); // player 2 backs out, player 1 picks again
    t.check('a cancel against a pick: asked again, nothing applied', (await both(listOpen)).every(Boolean)
      && (await both((e) => ext(e, REGION_VAR))).every((v) => v === 0) && differ(d.A) === 2, `${await look()}, told ${differ(d.A)}/${differ(d.B)}`);

    await tap([d.B], KEY.UP); await tap([d.B], KEY.A); await tap([d.A], KEY.A); // both Johto
    for (let i = 0; i < 8 && !(await both(free)).every(Boolean); i++) await tap([d.A, d.B], KEY.A);
    const end = [await both(free), await both((e) => ext(e, DONE_VAR)), await both((e) => ext(e, REGION_VAR))];
    t.check('the same region: the scene ends in both games, both can move, both in Johto',
      end[0].every(Boolean) && end[1].every((v) => v === 1) && end[2].every((v) => v === JOHTO), `free ${end[0]}, done var ${end[1]}, region var ${end[2]}`);
  } finally { await d.close(); }
}
