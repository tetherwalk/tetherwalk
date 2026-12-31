// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, givePokemon, inOverworld, bagAll, bagCount, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';
import { chooseMove, waitTurn, tap, pairState, strong, inMain, ACTION_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, last, RUN_AT, CAUGHT, RAN } from './wild-pair-battle.mjs';
import { balls, useBall, menuOf, setHp, nickAndFinish } from './wild-pair-catch-one-rule.mjs';
import { throwAt } from './wild-pair-catch-free.mjs';
import { putItems, openBag } from './pair-battle-revive.mjs';

export const title = 'wild pair battle: a Ball or a Poke Doll chosen and never used goes back to its owner\'s bag, once';

const MASTER_BALL = 1, POKE_BALL = 4, X_ATTACK = 75, POKE_DOLL = 80;
const RUN = 'run', FIGHT = 'fight';
// what each player chooses, how many of it they have, whose encounter, what is left, the battle's result
const CASES = {
  both: { a: [MASTER_BALL, 2, 1], b: [MASTER_BALL, 2, 2], end: CAUGHT },
  last: { a: [MASTER_BALL, 1, 0], b: [MASTER_BALL, 1, 1], end: CAUGHT, by: 'B' },
  'run A': { a: [RUN], b: [MASTER_BALL, 1, 1], end: RAN },
  'run B': { a: [MASTER_BALL, 1, 1], b: [RUN], end: RAN, by: 'B' },
  doll: { a: [POKE_DOLL, 2, 1], b: [MASTER_BALL, 2, 2], end: RAN },
  "B's doll": { a: [FIGHT], b: [POKE_DOLL, 2, 1], end: RAN },
  'doll back': { a: [MASTER_BALL, 2, 1], b: [POKE_DOLL, 1, 1], end: CAUGHT },
  'x item': { a: [MASTER_BALL, 2, 1], b: [X_ATTACK, 2, 1], end: CAUGHT },
  miss: { a: [POKE_BALL, 2, 1], b: [POKE_BALL, 3, 2], end: RAN, miss: true },
  cut: { a: [MASTER_BALL, 2, 1], b: [MASTER_BALL, 1, 1], end: CAUGHT, cut: true },
  'cut turn': { a: [MASTER_BALL, 2, 1], b: [MASTER_BALL, 1, 1], turn: true },
};
const run = async (d, e, b) => { await d.until(() => menuOf(e, b), { max: 3 * 3600 }); await e.w8(ACTION_CURSOR + b, RUN_AT); await tap(d, e, KEY.A, 40); };

// an item of the first pocket (it is the first one there): BAG, the pocket, the item, USE, and its message
async function useItem(d, e, b) {
  if (!(await openBag(d, e, b))) return false;
  for (let n = 0; n < 6 && (await e.r8(PLACE.bag.ballsUiAt())) !== 0; n++) await tap(d, e, KEY.LEFT, 40);
  await tap(d, e, KEY.A, 40); await tap(d, e, KEY.A, 60);
  for (let i = 0; i < 40 && !(await inMain(e)); i++) await tap(d, e, KEY.A, 20);
  return inMain(e);
}
const choose = async (d, e, b, what, target) => (what === RUN ? (await run(d, e, b), true)
  : what === FIGHT ? (await chooseMove(d, e, b, 0), true)
  : what <= 12 ? (useBall(what), (await throwAt(d, e, b, target)).ok) : useItem(d, e, b));

async function play(t, states, name) {
  const c = CASES[name], d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const moves = [[GROWL, 40], [TACKLE, 35]], sides = [[d.A, 0, c.a, 1], [d.B, 2, c.b, 3]];
    await givePokemon(d.A, strong(SPECIES.TREECKO, moves)); await givePokemon(d.B, strong(SPECIES.MUDKIP, moves));
    for (const [e, , [item, n]] of sides) {
      if (typeof item === 'string') continue;
      if (item <= 12) { useBall(item); await balls(e, n); } else await putItems(e, item, n);
    }
    await bothToRoute101(d, c.by === 'B' ? d.B : d.A);
    const legs = await encounter(d, c.by === 'B' ? d.B : d.A), turn = await waitTurn(d, { max: 3 * 3600 });
    if (legs < 0 || !turn) { t.check(`(${name}) wild pair battle in both`, false, await d.diag()); return; }
    for (const b of [1, 3]) {
      await setHp(d.A, b, 999);
      if (c.miss) { await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 300); await d.A.w16(A.gBattleMons + b * BM.bytes + BM.maxHp, 200); }
    }
    const before = [await bagAll(d.A), await bagAll(d.B)], chosen = [], took = [];
    if (c.cut) d.net.trap(d.A, 'up', /"pm"/);
    for (const [e, b, [item], target] of sides) {
      chosen.push(await choose(d, e, b, item, target));
      took.push(typeof item === 'string' ? 0 : await bagCount(e, item));
    }
    if (c.miss) { // both Balls fail; the next turn, A runs
      await waitTurn(d, { fresh: true, max: 3 * 3600 });
      await run(d, d.A, 0); await chooseMove(d, d.B, 2, 0);
    }
    let fin = null;
    if (c.turn) d.net.cut(d.B);
    if (c.end === CAUGHT) fin = await nickAndFinish(d, d.A);
    if (c.cut) {
      d.net.cut(d.A);
      for (let i = 0; i < 100 && (await pairState(d.B)) !== 'nil'; i++) await d.step(20);
    }
    const free = await d.until(async () => {
      if ((await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil' && (await inOverworld(d.A)) && (await inOverworld(d.B))) return true;
      for (const e of [d.A, d.B]) if (!(await inOverworld(e))) await tap(d, e, KEY.B, 4);
      return false;
    }, { max: 3600 });
    await d.step(120);
    const after = [await bagAll(d.A), await bagAll(d.B)], r = [await last(d.A), await last(d.B)];
    t.check(`(${name}) both chose, the battle ended and both are free`, chosen.every(Boolean) && free >= 0 && (c.turn || r.every((x) => x === c.end)),
      `chosen ${chosen}; results ${r} (expected ${c.end ?? 'any'}); teams ${await d.A.r8(PLAYER_PARTY_COUNT)}, ${await d.B.r8(PLAYER_PARTY_COUNT)}; ${JSON.stringify(fin)}${free < 0 ? await d.diag() : ''}`);
    const caught = (await d.A.r8(PLAYER_PARTY_COUNT)) === 2;
    for (const [k, [e, , [item, n, normal]]] of sides.entries()) {
      const none = typeof item === 'string', left = c.turn && !k && !caught ? n : normal;
      const who = 'AB'[k];
      // the rest of the bag as it was, the item in the same pocket and one stack
      const want = none ? before[k] : before[k].map(([p, id, q]) => [p, id, id === item ? left : q]).filter(([, , q]) => q > 0);
      const same = JSON.stringify([...after[k]].sort()) === JSON.stringify([...want].sort());
      t.check(`(${name}) ${who}: ${none ? 'the bag as it was' : `item ${item}, ${n} before, ${left} left; the rest of the bag as it was`}`, same && (none || took[k] === n - 1),
        none ? (same ? '' : JSON.stringify([before[k], after[k]])) : `${took[k]} once chosen, ${await bagCount(e, item)} after the battle${same ? '' : '; ' + JSON.stringify([before[k], after[k]])}`);
    }
  } finally { useBall(); await d.close(); }
}

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; } // the wild pair
  for (const name of (process.env.COOP_CASE ?? Object.keys(CASES).join(',')).split(',')) await play(t, states, name);
}
