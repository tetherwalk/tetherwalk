// SPDX-License-Identifier: GPL-3.0-or-later

// arena-self-test: the bench arena (harness/arena.mjs) tests itself on the active vanilla ROM
// (Emerald bpee or FireRed bpre), singles and doubles at once (one emulator each):
// (1) no softlock: N = 40 short battles (trainers of at most 3 mons, the player's party the enemy's mirror), both sides the native AI with
//     the trainer's own flags; none is stuck (a timeout with no turn begun in its last minute), crashes or ends otherwise (a stall,
//     turns still beginning when time runs out, is a battle neither side's moves can end: reported, not a softlock);
// (2) equal flags land near 50 %: the player side's win rate of (1) is within 25-75 % (the seed is fixed, so the run is too);
// (3) the same seed twice gives the same result: the first 8 battles again, same trainers, outcomes and turn counts.
//   node harness/run.mjs arena-self-test
//   COOP_ROM=<FireRed English rev0> COOP_LOCAL=.local-bpre node harness/run.mjs arena-self-test
import { arena, row, ENGINE } from '../arena.mjs';
import { REC, FAMILY_BASE, ORACLE } from '../lib/addr.mjs';

export const title = 'Bench arena self-test: no softlock in 40 short battles, equal native AI flags near 50 %, the same seed gives the same result';
export function skip() {
  if (!ORACLE) return `the battle-engine symbols are not pinned for ${REC.id} (lua/data/${REC.dir}/pinned.lua)`;
  if (FAMILY_BASE !== 'bpee' && FAMILY_BASE !== 'bpre') return `vanilla Emerald and FireRed only; the active ROM is ${REC.id}`;
  return undefined;
}

const N = 40, AGAIN = 8, SEED = 316;

async function mode(states, m) {
  const base = { state: states.littleroot, engine: ENGINE, mode: m, seed: SEED, maxParty: 3, enemy: { flags: 'original' }, player: { flags: 'original' } };
  const first = await arena({ ...base, n: N, name: `arena-self-test-${m}` });
  const again = await arena({ ...base, n: AGAIN, name: `arena-self-test-${m}` });
  return { m, first, again };
}

export default async function (t, states) {
  const runs = await Promise.all(['singles', 'doubles'].map((m) => mode(states, m)));
  for (const { m, first, again } of runs) {
    console.log(`    ${row(first)}`);
    const bad = first.results.filter((x) => !['won', 'lost', 'drew', 'stall'].includes(x.res));
    t.check(`${REC.id} ${m}: ${N} short battles end, none is stuck, crashes or ends otherwise`, first.n === N && bad.length === 0,
      bad.length ? bad.map((x) => `#${x.i} trainer ${x.trainer}: ${x.res}`).join('; ') : `${first.wins} won, ${first.losses} lost, ${first.draws} drew, ${first.stalls} stalled; turns mean ${first.turns.mean.toFixed(1)} max ${first.turns.max}`);
    t.check(`${REC.id} ${m}: native vs native at equal flags lands near 50 % (25-75 %)`, first.decided >= 30 && first.rate >= 0.25 && first.rate <= 0.75,
      `${(100 * first.rate).toFixed(1)} % of ${first.decided} decided, 95 % CI [${(100 * first.ci[0]).toFixed(1)}, ${(100 * first.ci[1]).toFixed(1)}]`);
    const a = first.sig.split(',').slice(0, AGAIN).join(','), b = again.sig;
    t.check(`${REC.id} ${m}: the same seed twice gives the same ${AGAIN} battles`, a === b, a === b ? a : `first ${a}\n      again ${b}`);
  }
}
