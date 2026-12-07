#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

import { readFileSync, writeFileSync, existsSync, mkdtempSync, rmSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { maintainerPathIn } from './maintainer-data.mjs';

export const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
export let TARGET = 0.70, BAND = [0.67, 0.73];
export function setTarget(t, half = 0.03) {
  if (!(t > 0.5 && t < 1)) throw new Error(`target ${t} is not a share between 0.5 and 1`);
  TARGET = t; BAND = [Math.max(0.5, t - half), Math.min(0.99, t + half)];
}
export const PROBE_SEED = 3401, CONFIRM_SEED = 3501;
export const MAX_CONFIRMATIONS = 3;
// the knob each step turns and its range (a mix or a search at 0 is not a reading: the floor is one hundredth)
export const STEPS = {
  easy: { level: 'easy', knob: 's', range: [0, 2] },
  very_easy: { level: 'very_easy', knob: 's', range: [0, 2] },
  hard: { level: 'hard', knob: 'h', range: [0.01, 1] },
  extreme: { level: 'extreme', knob: 'q', range: [0.01, 1] },
};
export const PRIOR_S = { bpee: [[0, 0.5], [1, 0.843], [2, 0.99]], bpre: [[0, 0.5], [1, 0.738], [2, 0.959]] };

export const logit = (p) => Math.log(p / (1 - p));
// the share that is half way (in logit) between a coin flip and `end`: Easy's target when Very Easy over Original reads `end`
export const halfLogitShare = (end) => 1 / (1 + Math.exp(-logit(end) / 2));
export const round2 = (x) => Math.round(x * 100) / 100;
const clamp = (x, [a, b]) => Math.min(b, Math.max(a, x));

// the seat text (harness/scenarios/difficulty-ladder-keys.mjs) of a calibrated level: a knob at its idle value is the plain level
export function seatOf(level, row) {
  const v = row?.s ?? row?.h ?? row?.q ?? 0;
  if (level === 'hard') return v > 0 && v < 1 ? `hard+h${round2(v)}` : 'hard';
  if (level === 'extreme') return `extreme+q${round2(row?.q ?? 1)}`;
  return v > 0 ? `${level}+s${round2(v)}` : level;
}

// the two seats of a step at the knob value x: { lo, hi } for DIFFICULTY_LADDER_TUNE; `rows` are the game's calibrated rows of this battle mode
export function stepSeats(step, x, rows = {}) {
  const v = round2(x);
  switch (step) {
    case 'easy': return { lo: seatOf('easy', { s: v }), hi: 'original' };
    case 'very_easy': return { lo: seatOf('very_easy', { s: v }), hi: seatOf('easy', rows.easy) };
    case 'hard': return { lo: 'original', hi: v >= 1 ? 'hard' : `hard+h${v}` };
    case 'extreme': return { lo: seatOf('hard', rows.hard), hi: `extreme+q${v}` };
    default: throw new Error(`unknown step ${step}`);
  }
}

export function prior(id, step, rows = {}) {
  const { knob, range } = STEPS[step];
  if (knob !== 's') return range[1];
  const pts = PRIOR_S[id];
  if (!pts) return 1;
  const curve = pts.map(([x, p]) => [x, logit(p)]);
  let want = logit(TARGET);
  if (step === 'very_easy' && rows.easy?.s > 0) want += at(curve, rows.easy.s);
  return round2(clamp(inverse(curve, want), range));
}
function at(curve, x) {
  for (let i = 0; i + 1 < curve.length; i++) {
    const [x0, y0] = curve[i], [x1, y1] = curve[i + 1];
    if (x <= x1 || i + 2 === curve.length) return y0 + (y1 - y0) * (x - x0) / (x1 - x0);
  }
  return 0;
}
function inverse(curve, y) {
  for (let i = 0; i + 1 < curve.length; i++) {
    const [x0, y0] = curve[i], [x1, y1] = curve[i + 1];
    if (y <= y1 || i + 2 === curve.length) return x0 + (x1 - x0) * (y - y0) / (y1 - y0);
  }
  return curve[curve.length - 1][0];
}

// logit(share) = a + b x, weighted by decided battles; null before two probes at two values
export function fit(points) {
  const P = points.filter((p) => p.d > 0 && p.share > 0 && p.share < 1);
  if (P.length < 2 || new Set(P.map((p) => p.x)).size < 2) return null;
  const W = P.reduce((s, p) => s + p.d, 0);
  const mx = P.reduce((s, p) => s + p.d * p.x, 0) / W, my = P.reduce((s, p) => s + p.d * logit(p.share), 0) / W;
  const sxx = P.reduce((s, p) => s + p.d * (p.x - mx) ** 2, 0), sxy = P.reduce((s, p) => s + p.d * (p.x - mx) * (logit(p.share) - my), 0);
  if (sxx === 0) return null;
  const b = sxy / sxx;
  return { a: my - b * mx, b };
}

// x* of the fit, or null when the slope has the wrong sign or x* is outside the bracket (then plain bisection)
export function solve(f, bracket) {
  if (!f || !(f.b > 0)) return null;
  const x = (logit(TARGET) - f.a) / f.b;
  return Number.isFinite(x) && x >= bracket[0] && x <= bracket[1] ? x : null;
}

export const inBand = (share) => share >= BAND[0] && share <= BAND[1];

export async function measureFixed({ x, read, log = () => {} }) {
  const seeds = [0, 1, 2].map((i) => CONFIRM_SEED + i);
  const r = await read(x, seeds);
  const c = { x, seeds, share: r.share, ci: r.ci, d: r.d };
  log(`fixed reading: x = ${x} share ${(100 * c.share).toFixed(1)} % over ${c.d}`);
  const pass = inBand(c.share);
  return { value: x, short: !pass, pass, probes: [], confirmations: [c], closest: c, fixed: true };
}

// One step, to the end. `read(x, seeds)` returns { share, ci, d } (the higher seat's share at knob value x over those seeds).
// Returns { value, short, pass, probes, confirmations, closest } with every reading it took.
export async function calibrate({ id, step, rows = {}, read, log = () => {}, maxProbes = 8 }) {
  const { range } = STEPS[step];
  const bracket = [range[0], range[1]];
  const probes = [], confirmations = [], points = [];
  let x = prior(id, step, rows), starPrev = null, probeNo = 0, confNo = 0, afterMiss = false;
  const probe = async (at) => {
    const seeds = [PROBE_SEED + probeNo++];
    const r = await read(at, seeds);
    const p = { x: at, seeds, share: r.share, ci: r.ci, d: r.d };
    probes.push(p); points.push(p);
    if (p.share < TARGET) bracket[0] = Math.max(bracket[0], at); else bracket[1] = Math.min(bracket[1], at);
    log(`probe ${probes.length}: x = ${at} share ${(100 * p.share).toFixed(1)} % over ${p.d}`);
    return p;
  };
  const star = () => {
    const f = fit(points), s = solve(f, bracket);
    return round2(clamp(s ?? (bracket[0] + bracket[1]) / 2, range));
  };
  const finish = (extra) => ({ probes, confirmations, ...extra });
  const closest = () => [...probes, ...confirmations].reduce((best, p) => (!best || Math.abs(p.share - TARGET) < Math.abs(best.share - TARGET) ? p : best), null);
  for (;;) {
    // probe until the last one is in the band and the fit has settled
    for (;;) {
      const p = await probe(x);
      // the end of the knob is still short of the band: it ships, marked short
      if (x >= range[1] && p.share < BAND[0]) return finish({ value: range[1], short: true, pass: false, closest: closest() });
      if (x <= range[0] && p.share > BAND[1]) return finish({ value: range[0], short: false, pass: false, closest: closest() });
      const next = probes.length === 1 && inBand(p.share) ? x : star();
      // after a missed confirmation one more probe is enough, then the next confirmation
      const settled = inBand(p.share) && (afterMiss || (starPrev === null ? probes.length === 1 : Math.abs(next - starPrev) < 0.1 * (range[1] - range[0])));
      afterMiss = false;
      starPrev = next;
      x = next;
      if (settled) break;
      if (probes.length >= maxProbes) return finish({ value: closest().x, short: false, pass: false, closest: closest(), limit: 'probes' });
    }
    // confirm at x*: three fresh seeds, pooled
    const seeds = [0, 1, 2].map((i) => CONFIRM_SEED + 3 * confNo + i);
    confNo++;
    const r = await read(x, seeds);
    const c = { x, seeds, share: r.share, ci: r.ci, d: r.d };
    confirmations.push(c); points.push(c);
    log(`confirmation ${confirmations.length}: x = ${x} share ${(100 * c.share).toFixed(1)} % over ${c.d}`);
    if (inBand(c.share)) return finish({ value: x, short: false, pass: true, closest: c });
    if (confNo >= MAX_CONFIRMATIONS) { const best = closest(); return finish({ value: best.x, short: false, pass: false, closest: best, limit: 'confirmations' }); }
    if (c.share < TARGET) bracket[0] = Math.max(bracket[0], x); else bracket[1] = Math.min(bracket[1], x);
    x = star();
    starPrev = null;
    afterMiss = true;
  }
}

// ---- the rows file
export const rowsFile = (id, root = ROOT) => maintainerPathIn(root, 'docs', 'tune', `${id}.json`);
// the spec with one step's result in it: the row the loader reads and the evidence the driver keeps
export function apply(spec, mode, step, result, at = new Date().toISOString()) {
  const { level, knob } = STEPS[step];
  const out = JSON.parse(JSON.stringify(spec));
  out.rows = out.rows ?? {};
  out.rows[mode] = out.rows[mode] ?? {};
  out.rows[mode][level] = { [knob]: round2(result.value), ...(result.short ? { short: true } : {}) };
  out.evidence = out.evidence ?? {};
  out.evidence[mode] = out.evidence[mode] ?? {};
  const slim = (p) => ({ x: p.x, seeds: p.seeds, share: round4(p.share), ci: p.ci.map(round4), d: p.d });
  const before = out.evidence[mode][level];
  // a fixed reading keeps what an earlier bisection of the same step found (notes only; the row is the fixed value)
  const earlier = (result.fixed || result.target) && before ? (before.earlier ?? { probes: before.probes ?? [], confirmations: before.confirmations ?? [] }) : null;
  out.evidence[mode][level] = { at, pass: result.pass, ...(result.fixed ? { fixed: true } : {}), ...(result.target ? { target: result.target } : {}), ...(result.limit ? { limit: result.limit } : {}), probes: result.probes.map(slim), confirmations: result.confirmations.map(slim), ...(earlier && (earlier.probes.length || earlier.confirmations.length) ? { earlier } : {}) };
  return out;
}
const round4 = (x) => Math.round(x * 1e4) / 1e4;

// ---- one reading: DIFFICULTY_LADDER_TUNE in a child process
export function readP319({ id, mode, step, rows }) {
  return async (x, seeds) => {
    const { lo, hi } = stepSeats(step, x, rows);
    return readSeats({ id, mode, lo, hi, seeds });
  };
}
export async function readSeats({ id, mode, lo, hi, seeds }) {
  {
    const dir = mkdtempSync(join(tmpdir(), 'tune-step-'));
    const out = join(dir, 'read.json');
    try {
      const env = { ...process.env, DIFFICULTY_LADDER_TUNE: `lo=${lo},hi=${hi}`, DIFFICULTY_LADDER_TUNE_SEEDS: seeds.join(','), DIFFICULTY_LADDER_TUNE_OUT: out, DIFFICULTY_LADDER_BMODE: mode, DIFFICULTY_LADDER_H2H_N: '100', DIFFICULTY_LADDER_JOBS: process.env.DIFFICULTY_LADDER_JOBS ?? '2' };
      const r = spawnSync(process.execPath, [join(ROOT, 'harness/run.mjs'), 'difficulty-ladder'], { env, cwd: ROOT, encoding: 'utf8', maxBuffer: 64 << 20, windowsHide: true });
      if (r.status !== 0 || !existsSync(out)) throw new Error(`P319 reading failed (${lo} / ${hi}, seeds ${seeds}): ${(r.stdout + r.stderr).split('\n').slice(-12).join('\n')}`);
      const j = JSON.parse(readFileSync(out, 'utf8'));
      if (j.rom && j.rom !== id) throw new Error(`the reading is for ${j.rom}, not ${id}`);
      return { share: j.share, ci: j.ci, d: j.d };
    } finally { rmSync(dir, { recursive: true, force: true }); }
  }
}

function args(argv) {
  const o = { 'max-probes': '8' };
  for (let i = 0; i < argv.length; i++) {
    if (!argv[i].startsWith('--')) throw new Error(`unexpected argument ${argv[i]}`);
    const k = argv[i].slice(2);
    if (k === 'dry-run') o[k] = true; else o[k] = argv[++i];
  }
  return o;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const o = args(process.argv.slice(2));
  if (!o.id || !o.mode || !o.step || !STEPS[o.step] || !['singles', 'doubles'].includes(o.mode)) {
    console.error('usage: node tools/tune-step.mjs --id <bpee|bpre> --mode <singles|doubles> --step <easy|very_easy|hard|extreme> [--dry-run] [--max-probes N] [--fixed X] [--target SHARE]');
    process.exit(2);
  }
  if (o.target !== undefined) setTarget(Number(o.target));
  const file = rowsFile(o.id);
  if (!existsSync(file)) { console.error(`tune-step: no calibration rows for ${o.id}; they are maintainer data, absent in the public repository`); process.exit(2); }
  const spec = JSON.parse(readFileSync(file, 'utf8'));
  const rows = spec.rows?.[o.mode] ?? {};
  if (o['dry-run']) {
    const x = prior(o.id, o.step, rows), { lo, hi } = stepSeats(o.step, x, rows);
    console.log(`${o.id} ${o.mode} ${o.step}: first probe at ${STEPS[o.step].knob} = ${x}, DIFFICULTY_LADDER_TUNE="lo=${lo},hi=${hi}" seed ${PROBE_SEED}, 100 battles each way`);
    process.exit(0);
  }
  const result = o.fixed !== undefined
    ? await measureFixed({ x: Number(o.fixed), read: readP319({ id: o.id, mode: o.mode, step: o.step, rows }), log: (m) => console.log(m) })
    : await calibrate({ id: o.id, step: o.step, rows, read: readP319({ id: o.id, mode: o.mode, step: o.step, rows }), log: (m) => console.log(m), maxProbes: Number(o['max-probes']) });
  if (o.target !== undefined) result.target = Number(o.target);
  writeFileSync(file, JSON.stringify(apply(JSON.parse(readFileSync(file, 'utf8')), o.mode, o.step, result), null, 2) + '\n');
  console.log(`${o.id} ${o.mode} ${o.step}: ${STEPS[o.step].knob} = ${round2(result.value)}${result.short ? ' (short)' : ''}, ${result.fixed ? (result.pass ? 'measured in the band' : 'measured outside the band') : result.pass ? 'confirmed' : 'NOT confirmed'} (${result.probes.length} probes, ${result.confirmations.length} confirmations)`);
  console.log('run node tools/tune-table.mjs to regenerate the loader files');
  process.exit(result.pass || result.short ? 0 : 1);
}
