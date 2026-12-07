// SPDX-License-Identifier: GPL-3.0-or-later

import { REC } from '../lib/addr.mjs';
import { runArms, ownTable, enemyRate, rateCell, bad, KNOWN, OWN_VAR, modePrep } from './difficulty-ladder.mjs';
import { LEVELS } from './ai-levels-per-engine.mjs';

export const title = 'CFRU levers above ai_table 7: AI bits 3-9 on the CFRU hacks, identical battles or not';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `CFRU hacks only (rr41); the active ROM is ${REC.id}`;
  return undefined;
}

export const BITS = { b3: 0x8, b4: 0x10, b5: 0x20, b6: 0x40, b7: 0x80, b8: 0x100, b9: 0x200, all: 0x3F8 };

export default async function (t, states) {
  const N = Number(process.env.CFRU_AI_LEVER_N ?? 200), K = Number(process.env.CFRU_AI_LEVER_PROBE ?? 40), jobs = Number(process.env.DIFFICULTY_LADDER_JOBS ?? 2);
  const m = OWN_VAR ? Number(process.env.CFRU_AI_LEVER_MODE ?? 3) : null;
  const prep = m === null ? undefined : modePrep(m), sfx = m === null ? '' : `-m${m}`;
  await ownTable();
  const ref = `B-ref7${sfx}`;
  const arms = [{ key: ref, n: N, seed: 323, enemy: { flags: () => 7 }, player: { flags: LEVELS.original }, prep }];
  for (const [b, v] of Object.entries(BITS)) arms.push({ key: `B-${b}${sfx}`, n: N, seed: 323, enemy: { flags: () => 7 | v }, player: { flags: LEVELS.original }, prep, probe: { ref, k: K } });
  const R = await runArms(states, arms, jobs);
  const L = ['| ROM | mode | enemy flags | battles | identical to 7 | rate [95 % CI] |', '|---|---|---|---|---|---|'];
  for (const a of arms) {
    const r = R[a.key], want = r.same ? r.probeK : N;
    t.check(`${REC.id} ${a.key}: ${want} battles, none stuck, crashed or ending otherwise`, r.results.length === want && bad(r, KNOWN).length === 0,
      bad(r, KNOWN).length ? bad(r, KNOWN).map((y) => `#${y.i} trainer ${y.trainer}: ${y.res}`).join('; ') : `${r.results.length} battles`);
    const fl = a.key === ref ? 7 : 7 | BITS[a.key.replace(/^B-|-m\d$/g, '')];
    L.push(`| ${REC.id} | ${m ?? '-'} | 0x${fl.toString(16).toUpperCase()} | ${r.results.length} | ${a.key === ref ? '(reference)' : r.same ? `yes, ${r.probeK} of ${r.probeK}` : 'no'} | ${rateCell(enemyRate(r))} |`);
  }
  console.log(`\n${L.join('\n')}\n`);
}
