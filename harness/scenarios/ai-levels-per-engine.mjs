// SPDX-License-Identifier: GPL-3.0-or-later

// ai-levels-per-engine: the AI levels of lib/tweaks.lua measured per engine with the bench arena
// (harness/arena.mjs), on vanilla Emerald (bpee), vanilla FireRed (bpre) and Radical Red (rr41).
// Each level's flags are computed per trainer from its own, exactly as lib/tweaks.lua's LEVEL_AI does (very_easy 0, easy own & 1,
// original own, hard own | 7, extreme own | EXT; EXT = 0x107 on vanilla (HP_AWARE), 7 on CFRU; on Radical Red, whose GetAIFlags ignores
// the table, "own" is the 7 it had in force), and the level plays on the enemy side (where an AI level plays in the game) against the
// player side at Original. Singles, short trainer parties (at most 3 mons), the player's party the enemy's mirror, the same seed for
// every level (the same trainers and RNG seeds: a paired design). Levels whose flags are the same for every trainer of the ROM (Hard and
// Extreme on CFRU, all but the two lowest on Radical Red) are one run, said in the table. On vanilla, Extreme against Hard head to head
// (both orientations) answers whether HP_AWARE helps. On a CFRU game, the hack's own difficulty variable is swept for Very Easy and Original.
// Checks: every run plays its battles with none stuck, crashed or ending otherwise (but the game's own softlock, KNOWN_STALL); on CFRU
// the same seed twice gives the same battles.
// The tables are printed for the notes. Knobs: AI_LEVELS_PER_ENGINE_N (battles per level, default 100), AI_LEVELS_PER_ENGINE_JOBS (emulators at once, default 2),
// AI_LEVELS_PER_ENGINE_MODES=0 skips a game's difficulty sweep, AI_LEVELS_PER_ENGINE_ONLY=modes runs only that sweep, AI_LEVELS_PER_ENGINE_H2H=0 skips the head to head.
//   node harness/run.mjs ai-levels-per-engine
//   COOP_ROM=<FireRed English rev0> [COOP_PATCH=<Radical Red 4.1 .ups>] COOP_LOCAL=.local-<id> node harness/run.mjs ai-levels-per-engine
import { readFileSync } from 'node:fs';
import { arena, row, wilson, ENGINE, AI_TABLE_SITES, CFRU } from '../arena.mjs';
import { REC, A, K, PLACE, dataFile, FAMILY_BASE, ORACLE } from '../lib/addr.mjs';

export const title = 'AI levels per engine: Very Easy to Extreme against Original in seeded AI-vs-AI battles (bpee, bpre, rr41)';
const ROMS = ['bpee', 'bpre', 'rr41'];
export function skip() {
  if (!ORACLE) return `the battle-engine symbols are not pinned for ${REC.id} (lua/data/${REC.dir}/pinned.lua)`;
  if (!ROMS.includes(FAMILY_BASE)) return `measured on ${ROMS.join(', ')}; the active ROM is ${REC.id}`;
  return undefined;
}

const SEED = 313, MAX_PARTY = 3;
// lib/tweaks.lua: CFRU_AI = X.refuse (arena.mjs CFRU), TABLE_IGNORED = an ai_table site
const TABLE_IGNORED = AI_TABLE_SITES.length > 0;
const EXT = CFRU ? 0x7 : 0x107;
const base = (o) => (TABLE_IGNORED ? 7 : o);
export const LEVELS = {
  very_easy: () => 0,
  easy: (o) => base(o) & 1,
  original: (o) => base(o),
  hard: (o) => base(o) | 7,
  extreme: (o) => base(o) | EXT,
};
// A battle the game itself never ends, outside the arena's code: Radical Red 4.1's trysetspikes command (CFRU,
// battle script command 0xB0) returns without moving the script on when Toxic Debris adds Toxic Spikes to a side that has both layers,
// so the turn never ends. Trainer 193 (Hiker Oliver, Glimmet) meets it in the seeded run: the mirror's two Toxic Debris fill both
// sides by turn 3. Such a timeout is reported and is not a failure; any other timeout or crash is.
const KNOWN_STALL = { rr41: { trainers: [193], why: 'Radical Red: Toxic Debris onto two layers of Toxic Spikes' } };
const pct = (x) => `${(100 * x).toFixed(1)} %`;
const ci = (k, n) => { const [a, b] = wilson(k, n); return `${pct(a)}-${pct(b)}`; };

// at most `jobs` arena runs at once
async function pool(tasks, jobs) {
  const out = new Array(tasks.length);
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(jobs, tasks.length) }, async () => {
    while (next < tasks.length) { const i = next++; out[i] = await tasks[i](); }
  }));
  return out;
}

// A game's difficulty variable (the hack tool ownMode): a CFRU var of its own EWRAM array (PLACE.extVars)
const OWN_VAR = Number(/own_mode = \{.*?vars = \{ (0x[0-9A-Fa-f]+)/.exec(readFileSync(dataFile('symbols.lua'), 'utf8'))?.[1] ?? 0);
const varAt = async (e, id) => (PLACE?.extVars && id >= 0x5000 && id < 0x5200 ? PLACE.extVars + (id - 0x5000) * 2 : (await e.r32(A.gSaveBlock1Ptr)) + K.SB1_VARS + (id - 0x4000) * 2);

export default async function (t, states) {
  const N = Number(process.env.AI_LEVELS_PER_ENGINE_N ?? 100), jobs = Number(process.env.AI_LEVELS_PER_ENGINE_JOBS ?? 2);
  const common = { state: states.littleroot, engine: ENGINE, mode: 'singles', maxParty: MAX_PARTY, n: N, seed: SEED };
  let stateMode; // A game with its own difficulty variable: the difficulty the bench's saved state was made with
  // the ROM's own flags, to fold levels whose flags are the same for every trainer
  const own = await (async () => {
    const { Emu } = await import('../lib/emu.mjs');
    const { trainerTable } = await import('../arena.mjs');
    const e = await Emu.start({ name: 'ai-levels-per-engine-table' });
    try {
      if (OWN_VAR) { await e.load(states.littleroot); stateMode = await e.r16(await varAt(e, OWN_VAR)); }
      return (await trainerTable(e)).map((x) => x.ai);
    } finally { await e.close(); }
  })();
  const sigOf = (f) => own.map((o) => f(o) >>> 0).join(',');
  const runs = [];
  for (const [lv, f] of Object.entries(LEVELS)) {
    const same = runs.find((r) => r.sig === sigOf(f));
    if (same) { same.levels.push(lv); continue; }
    runs.push({ levels: [lv], sig: sigOf(f), f });
  }
  const ONLY_MODES = process.env.AI_LEVELS_PER_ENGINE_ONLY === 'modes';
  if (ONLY_MODES) runs.length = 0;
  const tasks = runs.map((r, k) => async () => {
    r.res = await arena({ ...common, name: `ai-levels-per-engine-${k}`, enemy: { flags: r.f }, player: { flags: LEVELS.original } });
    return r.res;
  });
  // the head to head (vanilla: HP_AWARE is the one bit between Hard and Extreme)
  const h2h = [];
  if (!CFRU && !ONLY_MODES && process.env.AI_LEVELS_PER_ENGINE_H2H !== '0') {
    h2h.push({ side: 'enemy', opts: { enemy: { flags: LEVELS.extreme }, player: { flags: LEVELS.hard } } });
    h2h.push({ side: 'player', opts: { enemy: { flags: LEVELS.hard }, player: { flags: LEVELS.extreme } } });
    h2h.forEach((h, k) => tasks.push(async () => { h.res = await arena({ ...common, name: `ai-levels-per-engine-h${k}`, seed: SEED + 1 + k, ...h.opts }); }));
  }
  // A game's own difficulty (0..3) under Very Easy and Original: does the hack's mode lift or override our level?
  const modes = [];
  if (OWN_VAR && process.env.AI_LEVELS_PER_ENGINE_MODES !== '0') {
    for (const m of [0, 1, 2, 3]) for (const lv of ['very_easy', 'original']) {
      const x = { m, lv };
      modes.push(x);
      const prep = async (e) => e.w16(await varAt(e, OWN_VAR), m);
      tasks.push(async () => { x.res = await arena({ ...common, n: Math.ceil(N / 2), name: `ai-levels-per-engine-m${m}${lv}`, prep, enemy: { flags: LEVELS[lv] }, player: { flags: LEVELS.original } }); });
    }
  }
  // CFRU determinism: the same seed twice, 8 battles (fewer if the run is shorter) (arena-self-test (3) shows it on vanilla)
  let again;
  const AGAIN = Math.min(8, N);
  if (CFRU && !ONLY_MODES) tasks.push(async () => { again = await arena({ ...common, n: AGAIN, name: 'ai-levels-per-engine-again', enemy: { flags: LEVELS.original }, player: { flags: LEVELS.original } }); });
  await pool(tasks, jobs);

  const known = (y) => y.res === 'timeout' && KNOWN_STALL[REC.id]?.trainers.includes(y.trainer);
  const bad = (x) => x.results.filter((y) => !['won', 'lost', 'drew', 'stall'].includes(y.res) && !known(y));
  const seen = [...new Set([...runs.map((r) => r.res), ...h2h.map((h) => h.res), ...modes.map((m) => m.res), again].filter(Boolean)
    .flatMap((x) => x.results.filter(known).map((y) => y.trainer)))];
  if (seen.length) console.log(`    the game's own softlock (${KNOWN_STALL[REC.id].why}): trainer${seen.length > 1 ? 's' : ''} ${seen.join(', ')}, a timeout and not counted as decided`);
  const lines = [`| ROM | level (enemy side) | same flags as | N | decided | level won | level rate | 95 % CI | drew | stall | turns mean |`, '|---|---|---|---|---|---|---|---|---|---|---|'];
  for (const r of runs) {
    const x = r.res, won = x.losses; // the player side's losses are the enemy side's wins
    console.log(`    ${r.levels.join('=')}: ${row(x)}`);
    lines.push(`| ${REC.id} | ${r.levels[0]} | ${r.levels.slice(1).join(', ') || '-'} | ${x.n} | ${x.decided} | ${won} | ${pct(x.decided ? won / x.decided : 0)} | ${ci(won, x.decided)} | ${x.draws} | ${x.stalls} | ${x.turns.mean.toFixed(1)} |`);
    t.check(`${REC.id} ${r.levels.join(' = ')} against Original: ${x.n} battles, none stuck, crashed or ending otherwise`, x.n === N && bad(x).length === 0,
      bad(x).length ? bad(x).map((y) => `#${y.i} trainer ${y.trainer}: ${y.res}`).join('; ') : row(x));
  }
  if (runs.length) console.log(`\n${lines.join('\n')}\n`);
  // paired view: the same battle (trainer and seed) at two levels, the enemy side's outcome
  const byLevel = Object.fromEntries(runs.flatMap((r) => r.levels.map((lv) => [lv, r.res])));
  const pairs = [['very_easy', 'easy'], ['easy', 'original'], ['original', 'hard'], ['hard', 'extreme'], ['original', 'extreme']];
  const pl = ['| ROM | lower | higher | same outcome | only the higher won | only the lower won |', '|---|---|---|---|---|---|'];
  for (const [lo, hi] of runs.length ? pairs : []) {
    const a = byLevel[lo].results, b = byLevel[hi].results;
    let same = 0, up = 0, down = 0;
    for (let i = 0; i < Math.min(a.length, b.length); i++) {
      const wa = a[i].res === 'lost', wb = b[i].res === 'lost';
      if (wa === wb) same++; else if (wb) up++; else down++;
    }
    pl.push(`| ${REC.id} | ${lo} | ${hi} | ${same} | ${up} | ${down} |`);
  }
  if (runs.length) console.log(`${pl.join('\n')}\n`);
  if (h2h.length) {
    const hl = ['| ROM | Extreme on | N | decided | Extreme won | Extreme rate | 95 % CI | stall |', '|---|---|---|---|---|---|---|---|'];
    let k = 0, d = 0, n = 0;
    for (const h of h2h) {
      const x = h.res, won = h.side === 'enemy' ? x.losses : x.wins;
      console.log(`    Extreme vs Hard, Extreme on the ${h.side} side: ${row(x)}`);
      hl.push(`| ${REC.id} | ${h.side} | ${x.n} | ${x.decided} | ${won} | ${pct(x.decided ? won / x.decided : 0)} | ${ci(won, x.decided)} | ${x.stalls} |`);
      k += won; d += x.decided; n += x.n;
      t.check(`${REC.id} Extreme against Hard, Extreme on the ${h.side} side: ${x.n} battles, none stuck, crashed or ending otherwise`, x.n === N && bad(x).length === 0,
        bad(x).length ? bad(x).map((y) => `#${y.i} trainer ${y.trainer}: ${y.res}`).join('; ') : row(x));
    }
    hl.push(`| ${REC.id} | pooled | ${n} | ${d} | ${k} | ${pct(d ? k / d : 0)} | ${ci(k, d)} | |`);
    console.log(`\n${hl.join('\n')}\n`);
  }
  if (modes.length) {
    const ml = [`| ROM | var 0x${OWN_VAR.toString(16).toUpperCase()} | level (enemy side) | N | decided | level won | level rate | 95 % CI |`, '|---|---|---|---|---|---|---|---|'];
    for (const x of modes) {
      const r = x.res, won = r.losses;
      console.log(`    mode ${x.m} ${x.lv}: ${row(r)}`);
      ml.push(`| ${REC.id} | ${x.m} | ${x.lv} | ${r.n} | ${r.decided} | ${won} | ${pct(r.decided ? won / r.decided : 0)} | ${ci(won, r.decided)} |`);
      t.check(`${REC.id} mode ${x.m}, ${x.lv}: ${r.n} battles, none stuck, crashed or ending otherwise`, r.n === Math.ceil(N / 2) && bad(r).length === 0,
        bad(r).length ? bad(r).map((y) => `#${y.i} trainer ${y.trainer}: ${y.res}`).join('; ') : row(r));
    }
    console.log(`\n    the bench state's own value of var 0x${OWN_VAR.toString(16).toUpperCase()}: ${stateMode}\n${ml.join('\n')}\n`);
  }
  if (again) {
    const o = byLevel.original, a = o.sig.split(',').slice(0, AGAIN).join(',');
    t.check(`${REC.id}: the same seed twice gives the same ${AGAIN} battles`, a === again.sig, a === again.sig ? a : `first ${a}\n      again ${again.sig}`);
  }
}
