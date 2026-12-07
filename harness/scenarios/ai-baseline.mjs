// SPDX-License-Identifier: GPL-3.0-or-later

// ai-baseline: the baseline the harder AI levels are measured against, on the active vanilla
// ROM (Emerald bpee or FireRed bpre): the native AI with the Extreme flags (0x107: check bad move, try to faint, check viability) against
// the native AI with each trainer's own flags ("Original"), singles and doubles, full trainer parties, the player's party the enemy's
// mirror. Both orientations run (Extreme on the enemy side, then on the player side), so a side bias of the engine cancels in the
// pooled rate. Four emulators run at once until the time budget (AI_BASELINE_MINUTES, default 28) ends; N is what fits.
// The table (N, Extreme's win rate, Wilson 95 % CI) is printed and goes into the notes. Checks: no battle is stuck or crashes, and
// every run plays at least 20 battles.
//   node harness/run.mjs ai-baseline
//   COOP_ROM=<FireRed English rev0> COOP_LOCAL=.local-bpre node harness/run.mjs ai-baseline
import { arena, row, wilson, ENGINE } from '../arena.mjs';
import { REC, FAMILY_BASE, ORACLE, HACK } from '../lib/addr.mjs';

export const title = 'Bench arena baseline: native Extreme (0x107) against native Original flags, singles and doubles, both orientations';
export function skip() {
  if (!ORACLE) return `the battle-engine symbols are not pinned for ${REC.id} (lua/data/${REC.dir}/pinned.lua)`;
  // NOTE: rr41 parses as the FireRed family (harness/lib/addr.mjs, the record pattern's trap), so FAMILY_BASE alone let it in
  if (HACK || (FAMILY_BASE !== 'bpee' && FAMILY_BASE !== 'bpre')) return `vanilla Emerald and FireRed only; the active ROM is ${REC.id}`;
  return undefined;
}

const EXTREME = 0x107, SEED = 317;
const pct = (x) => `${(100 * x).toFixed(1)} %`;

export default async function (t, states) {
  const minutes = Number(process.env.AI_BASELINE_MINUTES ?? 28);
  const deadline = Date.now() + minutes * 60000;
  const runs = [];
  for (const mode of ['singles', 'doubles']) {
    runs.push({ mode, side: 'enemy', opts: { mode, enemy: { flags: EXTREME }, player: { flags: 'original' } } });
    runs.push({ mode, side: 'player', opts: { mode, enemy: { flags: 'original' }, player: { flags: EXTREME } } });
  }
  await Promise.all(runs.map(async (r, k) => {
    r.res = await arena({ state: states.littleroot, engine: ENGINE, seed: SEED + k, n: 100000, deadline, name: `ai-baseline-${k}`, ...r.opts });
  }));
  const lines = [`| ROM | mode | Extreme on | N | decided | Extreme won | Extreme rate | 95 % CI | stalls | turns mean |`, `|---|---|---|---|---|---|---|---|---|---|`];
  for (const mode of ['singles', 'doubles']) {
    let k = 0, n = 0, d = 0, st = 0;
    for (const r of runs.filter((x) => x.mode === mode)) {
      const x = r.res, won = r.side === 'enemy' ? x.losses : x.wins; // the player side's losses are the enemy side's wins
      const ci = wilson(won, x.decided);
      console.log(`    ${row(x)}`);
      lines.push(`| ${REC.id} | ${mode} | ${r.side} | ${x.n} | ${x.decided} | ${won} | ${pct(x.decided ? won / x.decided : 0)} | ${pct(ci[0])}-${pct(ci[1])} | ${x.stalls} | ${x.turns.mean.toFixed(1)} |`);
      k += won; n += x.n; d += x.decided; st += x.stalls;
      const bad = x.results.filter((y) => !['won', 'lost', 'drew', 'stall'].includes(y.res));
      t.check(`${REC.id} ${mode}, Extreme on the ${r.side} side: ${x.n} battles (at least 20), none stuck or crashed`, x.n >= 20 && bad.length === 0,
        bad.length ? bad.map((y) => `#${y.i} trainer ${y.trainer}: ${y.res}`).join('; ') : row(x));
    }
    const ci = wilson(k, d);
    lines.push(`| ${REC.id} | ${mode} | pooled | ${n} | ${d} | ${k} | ${pct(d ? k / d : 0)} | ${pct(ci[0])}-${pct(ci[1])} | ${st} | |`);
  }
  console.log(`\n${lines.join('\n')}\n`);
}
