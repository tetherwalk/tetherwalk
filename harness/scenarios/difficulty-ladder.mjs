// SPDX-License-Identifier: GPL-3.0-or-later

import { mkdirSync, readFileSync, writeFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { LOCAL } from '../lib/emu.mjs';
import { arena, wilson, CFRU, trainerTable } from '../arena.mjs';
import { REC, FAMILY_BASE, A, K, PLACE, dataFile, ORACLE } from '../lib/addr.mjs';
import { LEVELS } from './ai-levels-per-engine.mjs';
import { ladderKey, h2hKey, minPartyOf, parseTune, seatArena, seatText, tuneKey, mirrorKey, stepShare } from './difficulty-ladder-keys.mjs';

export const title = 'Difficulty ladder: which neighbouring AI levels are distinct at N >= 200, per engine (bpee, bpre, bpes, bpge, rr41)';
// bpes (Spanish Emerald) and bpge (LeafGreen rev 0) are the spot-check: the same AI code and tables as bpee / bpre
export const ROMS = ['bpee', 'bpre', 'bpes', 'bpge', 'rr41'];
export function skip() {
  if (!ORACLE) return `the battle-engine symbols are not pinned for ${REC.id} (lua/data/${REC.dir}/pinned.lua)`;
  if (!ROMS.includes(REC.id)) return `measured on ${ROMS.join(', ')}; the active ROM is ${REC.id}`;
  return undefined;
}

export const MAX_PARTY = 3;
export const ORDER = ['very_easy', 'easy', 'original', 'hard', 'extreme'];
export const pct = (x) => `${(100 * x).toFixed(1)} %`;
export const ci = (k, n) => { const [a, b] = wilson(k, n); return `${pct(a)}-${pct(b)}`; };
const CACHE = join(LOCAL, 'difs');

// A game's difficulty variable (own_mode; ai-levels-per-engine reads it the same way): a CFRU var of its own EWRAM array
export const OWN_VAR = Number(/own_mode = \{.*?vars = \{ (0x[0-9A-Fa-f]+)/.exec(readFileSync(dataFile('symbols.lua'), 'utf8'))?.[1] ?? 0);
export const varAt = async (e, id) => (PLACE?.extVars && id >= 0x5000 && id < 0x5200 ? PLACE.extVars + (id - 0x5000) * 2 : (await e.r32(A.gSaveBlock1Ptr)) + K.SB1_VARS + (id - 0x4000) * 2);
export const modePrep = (m) => async (e) => e.w16(await varAt(e, OWN_VAR), m);

// the ROM's trainer table (own flags), read once
let table;
export async function ownTable() {
  if (table) return table;
  const { Emu } = await import('../lib/emu.mjs');
  const e = await Emu.start({ name: 'difs-table' });
  try { table = await trainerTable(e); } finally { await e.close(); }
  // kept beside the arms, for the per-category reading of the notes (trainer id -> own flags)
  mkdirSync(CACHE, { recursive: true });
  writeFileSync(join(CACHE, `${REC.id}-table.json`), JSON.stringify(table.map((x) => ({ id: x.id, ai: x.ai, size: x.size, party: x.party }))));
  return table;
}
export const sigOf = (f) => table.map((x) => f(x.ai) >>> 0).join(',');
// the arena's default generator (a trainer with a party of 1..MAX_PARTY mons), limited to the trainers where two flag maps differ;
// `affected` is their share of the default generator's trainers
export function differPick(f, g, maxParty = MAX_PARTY, minParty = 1) {
  const ok = (t) => t.party && t.size >= minParty && t.size <= maxParty;
  const all = table.filter(ok), dif = all.filter((t) => (f(t.ai) >>> 0) !== (g(t.ai) >>> 0));
  const pick = (_, r) => dif[Math.floor(r() * dif.length)].id;
  pick.affected = `${dif.length} of ${all.length}`;
  return pick;
}

// a limit on emulators at once; waiting for another arm happens outside the slots
export function limiter(jobs) {
  let free = jobs;
  const q = [];
  return async (fn) => {
    if (free > 0) free--; else await new Promise((r) => q.push(r));
    try { return await fn(); } finally { const nx = q.shift(); if (nx) nx(); else free++; }
  };
}

// One arm: { key, n, seed, enemy, player, prep, mode }. Cached by ROM, key, seed and N.
async function play(states, arm, n, slot) {
  const f = join(CACHE, `${REC.id}-${arm.key}-s${arm.seed}-n${n}.json`);
  if (existsSync(f) && !process.env.DIFFICULTY_LADDER_FRESH) return JSON.parse(readFileSync(f, 'utf8'));
  mkdirSync(CACHE, { recursive: true });
  const res = await slot(() => arena({ state: states.littleroot, mode: arm.mode ?? 'singles', maxParty: arm.maxParty ?? MAX_PARTY, n, seed: arm.seed,
    name: `difs-${arm.key}`.slice(0, 40), enemy: arm.enemy, player: arm.player, prep: arm.prep, maxFrames: arm.maxFrames, pick: arm.pick, lua: arm.lua }));
  const keep = { ...res, key: arm.key, at: new Date().toISOString() };
  writeFileSync(f, JSON.stringify(keep));
  return keep;
}

// Runs the arms (at most `jobs` emulators). An arm with `probe: { ref, k }` first plays k battles; if they are the battles of arm `ref`
// (the same trainers, outcomes and turns) it stops there and is reported as `same: ref`.
export async function runArms(states, arms, jobs) {
  const slot = limiter(jobs);
  const done = new Map();
  // the arms a probe compares with start first, so their promise exists when the probe asks for it
  for (const a of [...arms.filter((x) => !x.probe), ...arms.filter((x) => x.probe)]) {
    done.set(a.key, (async () => {
      if (a.probe) {
        const ref = await done.get(a.probe.ref);
        const k = Math.min(a.probe.k, a.n);
        const p = await play(states, a, k, slot);
        const head = (r) => r.results.slice(0, k).map((x) => `${x.trainer}:${x.res}:${x.turns}`).join(',');
        if (ref.results.length >= k && head(p) === head(ref)) return { ...p, same: a.probe.ref, probeK: k };
      }
      return play(states, a, a.n, slot);
    })());
  }
  const out = {};
  for (const [k, p] of done) out[k] = await p;
  return out;
}

// the enemy side's wins over decided battles
export const enemyRate = (r) => ({ k: r.losses, d: r.wins + r.losses, n: r.results.length });
// head to head: `hiEnemy` has the higher level on the enemy side, `hiPlayer` on the player side
export function pooled(hiEnemy, hiPlayer) {
  const k = hiEnemy.losses + hiPlayer.wins, d = hiEnemy.wins + hiEnemy.losses + hiPlayer.wins + hiPlayer.losses;
  return { k, d, n: hiEnemy.results.length + hiPlayer.results.length };
}
// the same battle (index) in two arms, the enemy side's outcome: [same, only b won, only a won]
export function paired(a, b) {
  let same = 0, up = 0, down = 0;
  for (let i = 0; i < Math.min(a.results.length, b.results.length); i++) {
    const wa = a.results[i].res === 'lost', wb = b.results[i].res === 'lost';
    if (wa === wb) same++; else if (wb) up++; else down++;
  }
  return [same, up, down];
}
export const overlap = (x, y) => { const [a0, a1] = wilson(x.k, x.d), [b0, b1] = wilson(y.k, y.d); return !(a1 < b0 || b1 < a0); };
export const rateCell = (x) => `${pct(x.d ? x.k / x.d : 0)} [${ci(x.k, x.d)}]`;
export const bad = (r, known = []) => r.results.filter((y) => !['won', 'lost', 'drew', 'stall'].includes(y.res) && !known.includes(y.trainer));
// Battles that never end and are already traced (hang-replay-trace), reported as undecided rather than failing the run, on Radical Red 4.1:
//   193  the game's own softlock (ai-levels-per-engine KNOWN_STALL): Toxic Debris onto two layers of Toxic Spikes, `trysetspikes` (0xB0) never moves on
//   53   Giovanni (Silph Co.): the enemy's replacement switch-in never finishes (waitstate 0x3A with battler 1's busy bit set, its
//        controller cycling in the switch-in animation). Not attributed: the game's opponent controller, or the arena's handling of
//        the player's replacement two turns before (the TaskDummy it removes). One battle in 200 per seed; open.
// and on a CFRU game 2.1.1.1:
//   610  under the hack's own mode 3 only (Blissey mirror): the bench's own player side. The script loops printselectionstring (0x11)
//        / endselectionscript (0x44) on battler 0: the game refuses the move the arena's player side handed it at selection and the
//        arena hands the same one again. A player would pick another move; the game is not stuck (mode 2: the battle ends).
export const KNOWN = { rr41: [193, 53] }[REC.id] ?? [];

const sigOfArm = (r, k = r.results.length) => r.results.slice(0, k).map((x) => `${x.trainer}:${x.res}:${x.turns}`).join(',');

// One step of the retune: see the header. Returns the reading, which DIFFICULTY_LADDER_TUNE_OUT also receives.
async function tuneStep(t, states, jobs, BMODE) {
  const { lo, hi } = parseTune(process.env.DIFFICULTY_LADDER_TUNE);
  const HN = Number(process.env.DIFFICULTY_LADDER_H2H_N ?? 100);
  const seeds = (process.env.DIFFICULTY_LADDER_TUNE_SEEDS ?? process.env.DIFFICULTY_LADDER_H2H_SEED ?? '3191').split(',').map(Number);
  const L = seatArena(lo, LEVELS), H = seatArena(hi, LEVELS);
  if (L.q) throw new Error('DIFFICULTY_LADDER_TUNE: the search mix runs the enemy seat only: put it on hi');
  const search = H.q !== null;
  // DIFFICULTY_LADDER_TUNE_MIRROR=1 reads a step without a search seat the mirror way too (the proof of the correction on a cached head to head)
  const mirror = search || process.env.DIFFICULTY_LADDER_TUNE_MIRROR === '1';
  // DIFFICULTY_LADDER_TUNE_ARMS=a plays the arm with the higher seat on the enemy side only (the regression reading against the cached HD arms)
  const only = process.env.DIFFICULTY_LADDER_TUNE_ARMS === 'a';
  // the draw: a step that changes the flags of some trainers only (Hard's mix, a plain level step) is read on those trainers, as the HD arms
  const sw = (x) => x.tune && x.tune.s > 0;
  const pick = search || sw(L) || sw(H) ? undefined : differPick(L.flags, hi.h > 0 ? LEVELS.hard : H.flags, MAX_PARTY, minPartyOf(BMODE));
  if (pick) t.note(`${REC.id} ${seatText(hi)} over ${seatText(lo)}: ${pick.affected} trainers drawn`);
  const plainLua = search ? (await import('./extreme-plus-hook.mjs')).x3DoublesLua({ q: H.q, profile: process.env.DIFFICULTY_LADDER_PROFILE || undefined, single: BMODE !== 'doubles' }) : undefined;
  const reads = [];
  for (const seed of seeds) {
    const mk = (key, en, pl, lua) => ({ key, n: HN, seed, mode: BMODE, pick, lua, enemy: { flags: en.flags, ...(en.tune ? { tune: en.tune } : {}) }, player: { flags: pl.flags, ...(pl.tune ? { tune: pl.tune } : {}) } });
    const a = mk(tuneKey(hi, lo, BMODE), H, L, plainLua);
    const arms = [a];
    let b, m;
    if (only) { /* regression reading: the higher seat on the enemy side only */ } else if (mirror) { m = mk(mirrorKey(lo, BMODE, pick ? (hi.h > 0 ? 'hard' : hi.level) : null), L, L); arms.push(m); } else { b = mk(tuneKey(lo, hi, BMODE), L, H); arms.push(b); }
    const R = await runArms(states, arms, jobs);
    for (const x of arms) {
      const r = R[x.key];
      t.check(`${REC.id} ${x.key} seed ${seed}: ${HN} battles, none stuck, crashed or ending otherwise`, r.results.length === HN && bad(r, KNOWN).length === 0,
        bad(r, KNOWN).length ? bad(r, KNOWN).map((y) => `#${y.i} trainer ${y.trainer}: ${y.res}`).join('; ') : `${r.results.length} battles`);
    }
    // all-zero knobs: the arms are the HD arms, battle for battle
    if (!search && !L.tune && !H.tune && seatText(hi) === hi.level && seatText(lo) === lo.level) {
      for (const [x, top, bottom] of [[a, hi.level, lo.level], [b, lo.level, hi.level]]) {
        if (!x) continue;
        const hd = join(CACHE, `${REC.id}-${h2hKey(top, bottom, BMODE)}-s${seed}-n${HN}.json`);
        if (!existsSync(hd)) continue;
        const ref = JSON.parse(readFileSync(hd, 'utf8')), got = R[x.key];
        t.check(`${REC.id} ${x.key} seed ${seed}: the HD arm ${h2hKey(top, bottom, BMODE)}, battle for battle`, sigOfArm(ref) === sigOfArm(got), `${got.results.length} battles`);
      }
    }
    reads.push({ seed, a: R[a.key], b: b && R[b.key], m: m && R[m.key] });
  }
  if (only) { t.note(`${REC.id} ${BMODE}: regression reading, ${seeds.length} arm(s) of the higher seat on the enemy side`); return null; }
  const sh = stepShare({ a: reads.map((x) => x.a), b: reads.filter((x) => x.b).map((x) => x.b), m: reads.filter((x) => x.m).map((x) => x.m) });
  const out = { rom: REC.id, bmode: BMODE, lo: seatText(lo), hi: seatText(hi), search, mirror, seeds, n: HN, share: sh.share, ci: sh.ci, d: sh.d, at: new Date().toISOString() };
  t.note(`${REC.id} ${BMODE} ${out.hi} over ${out.lo}: share ${pct(sh.share)} [${pct(sh.ci[0])}-${pct(sh.ci[1])}] over ${sh.d} decided battles, seeds ${seeds.join(',')}${mirror ? ' (mirror arm)' : ''}`);
  if (process.env.DIFFICULTY_LADDER_TUNE_OUT) writeFileSync(process.env.DIFFICULTY_LADDER_TUNE_OUT, JSON.stringify(out));
  return out;
}

export default async function (t, states) {
  const N = Number(process.env.DIFFICULTY_LADDER_N ?? 200), HN = Number(process.env.DIFFICULTY_LADDER_H2H_N ?? 100), jobs = Number(process.env.DIFFICULTY_LADDER_JOBS ?? 2);
  const PROBE = Number(process.env.DIFFICULTY_LADDER_PROBE ?? 40), ONLY = process.env.DIFFICULTY_LADDER_ONLY ?? '', HSEED = Number(process.env.DIFFICULTY_LADDER_H2H_SEED ?? 3191);
  await ownTable();
  if (process.env.DIFFICULTY_LADDER_TUNE) return tuneStep(t, states, jobs, process.env.DIFFICULTY_LADDER_BMODE === 'doubles' ? 'doubles' : 'singles');
  const hist = {};
  for (const x of table.filter((y) => y.party && y.size >= 1)) hist[`0x${x.ai.toString(16)}`] = (hist[`0x${x.ai.toString(16)}`] ?? 0) + 1;
  t.note(`${REC.id}: trainers' own AI flags (trainers with a party): ${Object.entries(hist).sort((a, b) => b[1] - a[1]).map(([f, c]) => `${f} x${c}`).join(', ')}`);
  const BMODE = process.env.DIFFICULTY_LADDER_BMODE === 'doubles' ? 'doubles' : 'singles';
  const HAS_OWN_MODE = OWN_VAR; // only a data record with an own_mode row (none ships now)
  const modes = HAS_OWN_MODE ? (process.env.DIFFICULTY_LADDER_MODES ?? '0,1,2,3').split(',').map(Number) : [null];
  const levels = (process.env.DIFFICULTY_LADDER_LEVELS ?? ORDER.join(',')).split(',');
  const arms = [], ladder = [];
  if (ONLY !== 'h2h') {
    for (const m of modes) {
      const runs = [];
      for (const lv of levels) {
        const same = runs.find((r) => r.sig === sigOf(LEVELS[lv]));
        if (same) { same.levels.push(lv); continue; }
        runs.push({ levels: [lv], sig: sigOf(LEVELS[lv]), m });
      }
      for (const r of runs) {
        r.key = ladderKey(r.levels[0], BMODE, m);
        const a = { key: r.key, n: N, seed: 319, mode: BMODE, enemy: { flags: LEVELS[r.levels[0]] }, player: { flags: LEVELS.original }, prep: m === null ? undefined : modePrep(m) };
        // on a CFRU game the hack's mode may override a level: probe it against Original first
        const ref = runs.find((x) => x.levels.includes('original'));
        if (HAS_OWN_MODE && ref && r !== ref) a.probe = { ref: ladderKey('original', BMODE, m), k: PROBE };
        arms.push(a);
        ladder.push(r);
      }
    }
  }
  // head to head pairs: defaults per ROM (the pairs near the line), or DIFFICULTY_LADDER_PAIRS
  const DEF = { bpee: 'very_easy:easy,easy:original', bpre: 'easy:original,original:hard,hard:extreme', rr41: 'very_easy:easy,easy:original' }; // a translation or revision runs its family's pairs (bpes, bpef: bpee's; bpge, bprf: bpre's)
  const pairs = ONLY === 'ladder' ? [] : (process.env.DIFFICULTY_LADDER_PAIRS ?? DEF[REC.id] ?? DEF[FAMILY_BASE]).split(',').filter(Boolean).map((s) => s.split(':'));
  const h2h = [];
  for (const [lo, hi] of pairs) {
    if (sigOf(LEVELS[lo]) === sigOf(LEVELS[hi])) { t.note(`${lo} and ${hi} have the same flags for every trainer: no head to head`); continue; }
    const m = HAS_OWN_MODE ? Number(process.env.DIFFICULTY_LADDER_H2H_MODE ?? 1) : null, prep = m === null ? undefined : modePrep(m);
    // only the trainers whose flags differ between the two levels: at equal flags a head to head is a mirror and pools to about 50 %,
    // which would dilute the reading by the share of trainers the step leaves alone (reported as `affected`)
    const pick = differPick(LEVELS[lo], LEVELS[hi], MAX_PARTY, minPartyOf(BMODE));
    const h = { lo, hi, m, a: h2hKey(hi, lo, BMODE, m), b: h2hKey(lo, hi, BMODE, m), affected: pick.affected };
    arms.push({ key: h.a, n: HN, seed: HSEED, mode: BMODE, enemy: { flags: LEVELS[hi] }, player: { flags: LEVELS[lo] }, prep, pick });
    arms.push({ key: h.b, n: HN, seed: HSEED, mode: BMODE, enemy: { flags: LEVELS[lo] }, player: { flags: LEVELS[hi] }, prep, pick });
    h2h.push(h);
  }
  const t0 = Date.now();
  const R = await runArms(states, arms, jobs);
  t.note(`${arms.length} arms in ${((Date.now() - t0) / 1000).toFixed(0)} s (cached arms take none)`);

  for (const a of arms) {
    const r = R[a.key];
    const want = r.same ? r.probeK : a.n;
    t.check(`${REC.id} ${a.key}: ${want} battles, none stuck, crashed or ending otherwise`, r.results.length === want && bad(r, KNOWN).length === 0,
      bad(r, KNOWN).length ? bad(r, KNOWN).map((y) => `#${y.i} trainer ${y.trainer}: ${y.res}`).join('; ') : `${r.results.length} battles`);
  }
  if (ladder.length) {
    const L = ['| ROM | mode | level (enemy side) | same flags as | N | decided | level won | rate [95 % CI] | drew | stall | seed |', '|---|---|---|---|---|---|---|---|---|---|---|'];
    for (const r of ladder) {
      const x = R[r.key], e = enemyRate(x);
      const same = x.same ? `plays as ${x.same.replace(/^L-|-m\d$/g, '')} (${x.probeK} of ${x.probeK} battles identical)` : r.levels.slice(1).join(', ') || '-';
      L.push(`| ${REC.id} | ${r.m ?? '-'} | ${r.levels[0]} | ${same} | ${e.n} | ${e.d} | ${e.k} | ${rateCell(e)} | ${x.draws} | ${x.stalls} | 319 |`);
    }
    console.log(`\n${L.join('\n')}\n`);
    // neighbours against the common reference
    const P = ['| ROM | mode | lower | higher | lower rate | higher rate | intervals overlap | paired same / only higher won / only lower won |', '|---|---|---|---|---|---|---|---|'];
    for (const m of modes) {
      const inMode = ladder.filter((r) => r.m === m && !R[r.key].same);
      for (let i = 0; i + 1 < inMode.length; i++) {
        const a = R[inMode[i].key], b = R[inMode[i + 1].key], ea = enemyRate(a), eb = enemyRate(b);
        P.push(`| ${REC.id} | ${m ?? '-'} | ${inMode[i].levels.join('=')} | ${inMode[i + 1].levels.join('=')} | ${rateCell(ea)} | ${rateCell(eb)} | ${overlap(ea, eb) ? 'yes' : 'no'} | ${paired(a, b).join(' / ')} |`);
      }
    }
    console.log(`${P.join('\n')}\n`);
  }
  if (h2h.length) {
    const H = ['| ROM | mode | higher | lower | trainers affected | higher on enemy side | higher on player side | pooled higher rate [95 % CI] | N | verdict |', '|---|---|---|---|---|---|---|---|---|---|'];
    for (const h of h2h) {
      const A1 = R[h.a], B1 = R[h.b], p = pooled(A1, B1), [lo] = wilson(p.k, p.d);
      const e1 = enemyRate(A1), p1 = { k: B1.wins, d: B1.wins + B1.losses };
      const v = p.d && p.k / p.d >= 0.6 && lo > 0.5 ? 'distinct' : 'not distinct';
      H.push(`| ${REC.id} | ${h.m ?? '-'} | ${h.hi} | ${h.lo} | ${h.affected} | ${rateCell(e1)} | ${rateCell(p1)} | ${rateCell(p)} | ${p.n} | ${v} |`);
    }
    console.log(`${H.join('\n')}\n`);
  }
}
