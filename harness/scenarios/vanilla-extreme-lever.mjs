// SPDX-License-Identifier: GPL-3.0-or-later

// vanilla-extreme-lever: is there a native bit that makes vanilla Extreme measurably harder than Hard?
// Bench only (arena overrides, no lib/tweaks.lua change). Hard is each trainer's own flags | 7 (lib/tweaks.lua LEVEL_AI). Each
// candidate is Hard plus native AI script bits, played head to head against Hard in both orientations over the same seed (322),
// VANILLA_EXTREME_LEVER_N battles each (default 100; pooled 2 x N), singles, at most 3 mons, mirror parties (difficulty-ladder's design):
//   extreme    | 0x107: the shipped Extreme (HP_AWARE), here on FireRed too
//   setup      | 0x10F: + SETUP_FIRST_TURN (bit 3)
//   risky      | 0x117: + RISKY (bit 4)
//   strongest  | 0x127: + PREFER_STRONGEST_MOVE (bit 5)
//   all        | 0x37F: + bits 3-6 and 9 (every native script bit a trainer can take, both games). Bench only: no shipped
//                         level or trainer reaches it, so its stuck battles are a note, not a check
// The vanilla engines have no flag-gated switching or item AI (pret: ShouldSwitch and ShouldUseItem read no AI flag), so the
// "HP-aware switching" and "smarter items" candidates of the brief have no native bit to test: only script bits are candidates.
// Distinct pooled >= 60 % with the 95 % Wilson lower bound above 50 %. VANILLA_EXTREME_LEVER_ONLY=<comma list of candidates>.
//   COOP_ROM=<Emerald | FireRed> COOP_LOCAL=.local-<id> node harness/run.mjs vanilla-extreme-lever
import { REC, FAMILY_BASE, ORACLE, HACK } from '../lib/addr.mjs';
import { runArms, ownTable, pooled, enemyRate, rateCell, bad, pct } from './difficulty-ladder.mjs';
import { wilson } from '../arena.mjs';

export const title = 'Vanilla Extreme candidates: native AI bits on top of Hard, head to head against Hard (bpee, bpre)';
export function skip() {
  if (!ORACLE) return `the battle-engine symbols are not pinned for ${REC.id} (lua/data/${REC.dir}/pinned.lua)`;
  // NOTE: rr41 parses as the FireRed family (harness/lib/addr.mjs, the record pattern's trap), so FAMILY_BASE alone let it in
  if (HACK || !['bpee', 'bpre'].includes(FAMILY_BASE)) return `vanilla only (bpee, bpre); the active ROM is ${REC.id}`;
  return undefined;
}

export const CANDIDATES = { extreme: 0x107, setup: 0x10F, risky: 0x117, strongest: 0x127, all: 0x37F };
const hard = (o) => o | 7;

export default async function (t, states) {
  const N = Number(process.env.VANILLA_EXTREME_LEVER_N ?? 100), jobs = Number(process.env.DIFFICULTY_LADDER_JOBS ?? 2);
  const only = (process.env.VANILLA_EXTREME_LEVER_ONLY ?? Object.keys(CANDIDATES).join(',')).split(',');
  await ownTable();
  const arms = [];
  for (const c of only) {
    const f = (o) => o | CANDIDATES[c];
    arms.push({ key: `C-${c}-over-hard`, n: N, seed: 322, enemy: { flags: f }, player: { flags: hard } });
    arms.push({ key: `C-hard-over-${c}`, n: N, seed: 322, enemy: { flags: hard }, player: { flags: f } });
  }
  const R = await runArms(states, arms, jobs);
  for (const a of arms) {
    const r = R[a.key];
    const what = bad(r).length ? bad(r).map((y) => `#${y.i} trainer ${y.trainer}: ${y.res}`).join('; ') : `${r.results.length} battles`;
    // "all" is bench only: no player can reach 0x37F. Its bits 5, 6 and 9 (0x20, 0x40, 0x200) are set by no shipped level
    // (lib/tweaks.lua LEVEL_AI: own & 1, own, own | 7, own | 0x107) and carried by no trainer's own flags (bpee: 0, 1, 3, 7, 0xB,
    // 0xF, 0x17; bpre: 1, 7). Its Emerald timeouts (trainers 111, 407, 498, 823) stay a note, not a gate
    //. The four reachable candidates keep the check.
    if (a.key.includes('-all-') || a.key.endsWith('-all')) {
      if (r.results.length !== N) t.check(`${REC.id} ${a.key}: ${N} battles played`, false, what);
      else t.note(`${REC.id} ${a.key} (bench only, unreachable in play): ${bad(r).length ? 'stuck or otherwise: ' : ''}${what}`);
      continue;
    }
    t.check(`${REC.id} ${a.key}: ${N} battles, none stuck, crashed or ending otherwise`, r.results.length === N && bad(r).length === 0, what);
  }
  const H = ['| ROM | candidate | flags | on enemy side | on player side | pooled candidate rate [95 % CI] | N | verdict |', '|---|---|---|---|---|---|---|---|'];
  for (const c of only) {
    const A1 = R[`C-${c}-over-hard`], B1 = R[`C-hard-over-${c}`], p = pooled(A1, B1), [lo] = wilson(p.k, p.d);
    const v = p.d && p.k / p.d >= 0.6 && lo > 0.5 ? 'harder than Hard' : 'not distinct from Hard';
    H.push(`| ${REC.id} | ${c} | own \\| 0x${CANDIDATES[c].toString(16).toUpperCase()} | ${rateCell(enemyRate(A1))} | ${rateCell({ k: B1.wins, d: B1.wins + B1.losses })} | ${rateCell(p)} | ${p.n} | ${v} |`);
    t.note(`${c}: pooled ${pct(p.d ? p.k / p.d : 0)} over ${p.d} decided, ${v}`);
  }
  console.log(`\n${H.join('\n')}\n`);
}
