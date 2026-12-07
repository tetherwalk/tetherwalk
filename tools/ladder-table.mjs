#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// The difficulty ladder's head-to-head table, printed from the cached arms of the head-to-head, default-draw and gate runs.
//   node tools/ladder-table.mjs <cache folder>... [--json]
// A folder is a COOP_LOCAL (.local-bpee-d): its difs/ holds <rom>-<HD|HD2>-<hi>-over-<lo>-s<seed>-n<N>.json (head to head, singles / doubles),
// <rom>-C-extreme-over-hard-s322-n100.json (the Hard -> Extreme singles unit) and its p325-<rom>-gate-s<seed>-n<N>.json files
// (the Extreme -> Extreme+ gate against the native-Extreme baseline). A unit is one seed with both orientations. The rule: head to head the higher
// level wins >= 60 % pooled with the 95 % Wilson lower bound above 50 %; on the ladder clause (X->X+) the two intervals do not overlap.
import { readdirSync, readFileSync, existsSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { execFileSync } from 'node:child_process';
import { join, basename } from 'node:path';
import { pathToFileURL } from 'node:url';
import { parseArm, steps as e2steps } from './head-to-head-results.mjs';
import { maintainerPath, requireMaintainerData } from './maintainer-data.mjs';

export const wilson = (k, n, z = 1.96) => {
  if (!n) return [0, 1];
  const p = k / n, d = 1 + z * z / n, c = p + z * z / (2 * n), m = z * Math.sqrt(p * (1 - p) / n + z * z / (4 * n * n));
  return [Math.max(0, (c - m) / d), Math.min(1, (c + m) / d)];
};
export const pct = (x) => `${(100 * x).toFixed(1)} %`;
const cell = (k, d) => { const [a, b] = wilson(k, d); return `${pct(d ? k / d : 0)} [${pct(a)}-${pct(b)}]`; };
// head to head verdict (rule clause b); "the same level" when the interval holds 50 %
export function verdict(k, d) {
  const [lo, hi] = wilson(k, d);
  if (d && k / d >= 0.6 && lo > 0.5) return 'distinct (h2h >= 60 %, lower bound > 50 %)';
  if (lo > 0.5) return 'not distinct (real, under the bar)';
  if (hi < 0.5) return 'inverted (the higher level loses)';
  return 'the same level (measured)';
}
const LV = { VE: 'very_easy', E: 'easy', O: 'original', H: 'hard', X: 'extreme' };
export const STEPS = [['VE', 'E'], ['E', 'O'], ['O', 'H'], ['H', 'X']];

export function load(dirs) {
  const arms = {}, gates = [];
  for (const dir of dirs) {
    const difs = join(dir, 'difs');
    if (existsSync(difs)) for (const f of readdirSync(difs)) {
      const m = /^(\w+?)-(HD2|HD|C)-(\w+)-over-(\w+)-s(\d+)-n(\d+)\.json$/.exec(f);
      if (!m) continue;
      const [, rom, kind, hi, lo, seed, n] = m;
      if (kind === 'C' && !(hi === 'extreme' && lo === 'hard') && !(hi === 'hard' && lo === 'extreme')) continue;
      arms[`${rom}|${kind === 'HD2' ? 'doubles' : 'singles'}|HD|${hi}|${lo}|${seed}`] = { ...JSON.parse(readFileSync(join(difs, f), 'utf8')), n: Number(n), file: join(dir, 'difs', f), kind };
    }
    for (const f of readdirSync(dir)) {
      const m = /^p325-(\w+)-gate-s(\d+)-n(\d+)\.json$/.exec(f);
      if (m) gates.push({ ...JSON.parse(readFileSync(join(dir, f), 'utf8')), file: join(dir, f) });
    }
  }
  return { arms, gates };
}

// one step of one game and battle mode: the units (seeds with both orientations), pooled
export function step(arms, rom, mode, lo, hi) {
  const seeds = new Set();
  for (const key of Object.keys(arms)) { const [r, md, , h, l, s] = key.split('|'); if (r === rom && md === mode && h === LV[hi] && l === LV[lo]) seeds.add(s); }
  const units = [];
  for (const s of [...seeds].sort()) {
    const a = arms[`${rom}|${mode}|HD|${LV[hi]}|${LV[lo]}|${s}`], b = arms[`${rom}|${mode}|HD|${LV[lo]}|${LV[hi]}|${s}`];
    if (!a || !b) continue;
    const k = a.losses + b.wins, d = a.wins + a.losses + b.wins + b.losses;
    const odd = [a, b].reduce((x, r) => ({ draws: x.draws + r.draws, stalls: x.stalls + r.stalls, timeouts: x.timeouts + r.timeouts, crashes: x.crashes + (r.crashes ?? 0), others: x.others + (r.others ?? 0) }), { draws: 0, stalls: 0, timeouts: 0, crashes: 0, others: 0 });
    units.push({ seed: s, kind: a.kind === 'C' ? 'P322 default draw' : 'P319 h2h', k, d, n: a.results.length + b.results.length, files: [basename(a.file), basename(b.file)], enemySide: cell(a.losses, a.wins + a.losses), playerSide: cell(b.wins, b.wins + b.losses), ...odd });
  }
  const k = units.reduce((x, u) => x + u.k, 0), d = units.reduce((x, u) => x + u.d, 0), n = units.reduce((x, u) => x + u.n, 0);
  const odd = units.reduce((x, u) => ({ draws: x.draws + u.draws, stalls: x.stalls + u.stalls, timeouts: x.timeouts + u.timeouts, crashes: x.crashes + u.crashes, others: x.others + u.others }), { draws: 0, stalls: 0, timeouts: 0, crashes: 0, others: 0 });
  return { rom, mode, lo, hi, units, k, d, n, odd, verdict: units.length ? verdict(k, d) : 'not run' };
}

// X -> X+: the gate's AI side against the native-Extreme baseline, pooled over the seeds (one orientation, the ladder clause)
export function xplus(gates, rom) {
  const g = gates.filter((x) => x.rom === rom).sort((a, b) => a.seed - b.seed);
  const sum = (f) => g.reduce((x, y) => x + f(y), 0);
  const pk = sum((y) => y.play.ai), pd = sum((y) => y.play.decided), nk = sum((y) => y.native.ai), nd = sum((y) => y.native.decided);
  const [p0, p1] = wilson(pk, pd), [n0, n1] = wilson(nk, nd);
  const v = !g.length ? 'not run' : p0 > n1 ? 'distinct (ladder clause: intervals do not overlap)' : p1 < n0 ? 'inverted' : 'the same level (measured)';
  return { rom, seeds: g.map((y) => y.seed), per: g.map((y) => ({ seed: y.seed, play: cell(y.play.ai, y.play.decided), native: cell(y.native.ai, y.native.decided), n: y.n, gain: y.gain, loss: y.loss,
    odd: { drew: y.play.drew + y.native.drew, timeout: y.play.timeout + y.native.timeout, stall: y.play.stall + y.native.stall, crash: y.play.crash + y.native.crash } })),
  play: cell(pk, pd), native: cell(nk, nd), pk, pd, nk, nd, n: sum((y) => y.n), files: g.map((y) => basename(y.file)), verdict: v };
}

// ---------------------------------------------------------------------------------------------------------------------------------
// The final labelled table. One row per game, battle mode, hack mode and
// step. The vanilla arms come out of the committed archives (`tar -xzf` into a temp folder, then `load`), the hack arms out of e2-arms.json, whose
// battles are re-pooled by head-to-head-results.mjs `steps`, so every number is a sum over stored arm files and each row names them (`files`).
//   node tools/ladder-table.mjs --e3 [--json out.json] [--e1 <tar.gz>]... [--e2 <e2-arms.json>]
// ---------------------------------------------------------------------------------------------------------------------------------
const GAMES = { bpee: 'bpee', bpre: 'bpre', bpes: 'bpes*', bpge: 'bpge*', rr41: 'rr41' };
const LV_NAME = { VE: 'VE', E: 'Easy', O: 'Original', H: 'Hard', X: 'Extreme', 'X+': 'Extreme+' };
const LV_LABEL = { VE: 'portal', E: 'portal', O: 'native', H: 'portal', X: 'portal', 'X+': 'portal' };
const BY_NAME = { very_easy: 'VE', easy: 'E', original: 'O', hard: 'H', extreme: 'X' };
// Units that were already in a cache before the later runs; everything else was played in the runs the table covers.
export const CACHED = {
  'bpee|singles|VE>E': ['3191', '3192'], 'bpee|singles|E>O': ['3191'], 'bpee|singles|H>X': ['322'],
  'bpre|singles|VE>E': ['3191', '3192', '3193'], 'bpre|singles|E>O': ['3191'], 'bpre|singles|O>H': ['3191'], 'bpre|singles|H>X': ['3191', '322'],
};
export const CACHED_GATES = { bpee: ['4315'], bpre: ['4315'] };
const MODE_NAME = { normal: 'Normal', easy: 'Easy', hardcore: 'Hardcore', vanilla: 'Vanilla', difficult: 'Difficult', expert: 'Expert', insane: 'Hardest' };
const cellName = (c) => { const [m, l = 'original'] = c.split('@'); return `${MODE_NAME[m]}@${LV_NAME[BY_NAME[l]]}`; };

function row(o) {
  const r = { game: o.game, battle: o.battle, hackMode: o.hackMode ?? '-', lower: o.lower, lowerLabel: o.lowerLabel, higher: o.higher, higherLabel: o.higherLabel,
    method: o.method, seeds: o.seeds ?? '-', n: o.n ?? '-', rate: o.rate ?? '-', verdict: o.verdict, retune: !!o.retune, files: o.files ?? [], k: o.k ?? null, d: o.d ?? null,
    steps: o.steps ?? null };
  return r;
}
const seedText = (seeds, cached, extra = {}) => seeds.map((s) => `${s}${cached.includes(String(s)) ? ' (cached' + (extra[s] ? ', ' + extra[s] : '') + ')' : ''}`).join(', ');
const nText = (n, d) => `${n} (${d})`;

// the lower / higher cells of a level step, e.g. "E>O" -> Easy, Original with their labels
const levelCells = (lo, hi) => ({ lower: LV_NAME[lo], lowerLabel: LV_LABEL[lo], higher: LV_NAME[hi], higherLabel: LV_LABEL[hi] });

// vanilla games (and the spot-check games)
function vanillaRows(arms, gates, rom) {
  const out = [], retune = rom === 'bpee' || rom === 'bpre';
  const spot = rom === 'bpes' || rom === 'bpge';
  for (const battle of ['singles', 'doubles']) {
    for (const [lo, hi] of STEPS) {
      const id = `${lo}>${hi}`;
      const base = { game: GAMES[rom], battle, ...levelCells(lo, hi), retune, steps: id };
      const s = step(arms, rom, battle, lo, hi);
      if (!s.units.length) {
        if (spot) continue; // folded into one "not measured" row below
        out.push(row({ ...base, method: '-', verdict: 'not measured', files: [] }));
        continue;
      }
      const cached = CACHED[`${rom}|${battle}|${lo}>${hi}`] ?? [];
      out.push(row({ ...base, method: 'h2h', seeds: seedText(s.units.map((u) => u.seed), cached, { 322: 'P322 draw' }), n: nText(s.n, s.d), rate: cell(s.k, s.d),
        verdict: s.verdict, files: s.units.flatMap((u) => u.files), k: s.k, d: s.d }));
    }
  }
  if (spot) {
    out.push(row({ game: GAMES[rom], battle: 'singles + doubles', lower: 'other steps', lowerLabel: '-', higher: 'VE>E, E>O, H>X, and O>H in doubles', higherLabel: '-',
      method: '-', verdict: `not measured (spot-check game: follows ${rom === 'bpes' ? 'bpee' : 'bpre'})`, steps: 'spot' }));
  }
  const x = xplus(gates, rom);
  if (retune || spot) {
    if (retune) {
      out.push(row({ game: GAMES[rom], battle: 'singles', ...levelCells('X', 'X+'), retune, method: '-', verdict: 'n/a (Extreme+ does not play in singles)', steps: 'X>X+' }));
      out.push(row({ game: GAMES[rom], battle: 'doubles', ...levelCells('X', 'X+'), retune, method: 'ladder vs baseline',
        seeds: seedText(x.seeds, CACHED_GATES[rom] ?? []), n: nText(x.n, x.pd), rate: `Extreme+ ${x.play} vs Extreme ${x.native}`, verdict: x.verdict, files: x.files, k: x.pk, d: x.pd, steps: 'X>X+' }));
    } else {
      out.push(row({ game: GAMES[rom], battle: 'singles + doubles', ...levelCells('X', 'X+'), method: '-', verdict: 'n/a (not offered on this game)', steps: 'X>X+' }));
    }
  }
  return out;
}

// the rr41 rows (re-pooled from the stored arms)
export function e2StepsFromStored(stored) {
  const arms = stored.map((a) => ({ ...parseArm(a.file), file: a.file, wins: a.wins, losses: a.losses, draws: a.draws, timeouts: a.timeouts, stalls: a.stalls, crashes: 0, others: 0, results: a.battles }));
  return e2steps(arms);
}
const lvOf = (cell) => BY_NAME[cell.split('@')[1] ?? 'original'];
const modeOf = (cell) => cell.split('@')[0];
const FAMILY_ORDER = { rr41: ['normal'] };

function hackRows(e2list, rom) {
  const out = [], game = GAMES[rom];
  const mine = e2list.filter((s) => s.rom === rom);
  const find = (battle, kind, f) => mine.find((s) => s.bmode === battle && s.kind === kind && f(s));
  const fromStep = (s, extra) => {
    const cached = CACHED[`${rom}|${s.bmode}|${s.family}|${lvOf(s.lo)}>${lvOf(s.hi)}`] ?? [];
    const v = verdict(s.k, s.d);
    return row({ game, battle: s.bmode, method: 'h2h', seeds: seedText(s.seeds, cached.map(String)), n: nText(s.n, s.d), rate: cell(s.k, s.d), verdict: v, files: s.files, k: s.k, d: s.d, ...extra });
  };
  for (const battle of ['singles', 'doubles']) {
    for (const fam of FAMILY_ORDER[rom]) {
      const hackMode = MODE_NAME[fam];
      for (const [lo, hi] of [...STEPS, ['X', 'X+']]) {
        const base = { game, battle, hackMode, ...levelCells(lo, hi), steps: `${lo}>${hi}` };
        const s = find(battle, 'level step', (x) => x.family === fam && lvOf(x.lo) === lo && lvOf(x.hi) === hi);
        if (s) { out.push(fromStep(s, base)); continue; }
        if (lo === 'H' && hi === 'X') out.push(row({ ...base, method: 'structural', verdict: 'the same level (structural)' }));
        else if (lo === 'O' && hi === 'H' && rom === 'rr41') out.push(row({ ...base, method: 'structural', verdict: 'the same level (structural)' }));
        else if (lo === 'X') out.push(row({ ...base, method: '-', verdict: 'n/a (not offered on this game)' }));
        else if (fam === 'vanilla' && lo === 'VE') {
          out.push(battle === 'singles'
            ? row({ ...base, method: 'identity (paired battles)', seeds: '319 (DIF-5 ladder, not in the E3 data)', n: '200 paired', rate: '200 of 200 identical', verdict: 'the same level (measured)' })
            : row({ ...base, method: '-', verdict: 'not measured (follows singles / mode 0)' }));
        } else out.push(row({ ...base, method: '-', verdict: 'not measured (follows singles / mode 0)' }));
      }
    }
    // the hack's own modes at Original
    for (const kind of ['mode step', 'cross']) {
      const MO = ['easy', 'normal', 'hardcore', 'vanilla', 'difficult', 'expert', 'insane'];
      const list = mine.filter((x) => x.bmode === battle && x.kind === kind).sort((a, b) => MO.indexOf(modeOf(a.lo)) - MO.indexOf(modeOf(b.lo)) || MO.indexOf(modeOf(a.hi)) - MO.indexOf(modeOf(b.hi)));
      if (kind === 'cross' && !list.length) {
        out.push(row({ game, battle, hackMode: 'cross', lower: '-', lowerLabel: '-', higher: '-', higherLabel: '-', method: '-', verdict: 'not measured (follows singles / mode 0)', steps: 'cross' }));
      }
      for (const s0 of list) {
        // a cross is shown with the cell that wins as the higher one (the pair names the one it expected to win)
        let s = s0, flipped = false;
        if (kind === 'cross' && s.k / s.d < 0.5) { s = { ...s, hi: s.lo, lo: s.hi, k: s.d - s.k }; flipped = true; }
        const hiCell = cellName(s.hi), loCell = cellName(s.lo);
        const lab = (c) => (c.split('@')[1] === 'Original' ? 'hack' : 'hack + portal');
        out.push(fromStep(s, { hackMode: kind === 'mode step' ? 'mode step' : 'cross', lower: loCell, lowerLabel: lab(loCell), higher: hiCell, higherLabel: lab(hiCell),
          steps: kind === 'cross' ? `cross:${hiCell}>${loCell}` : `mode:${s.lo}>${s.hi}`, flipped }));
      }
    }
  }
  if (rom === 'rr41') {
    for (const m of ['Restricted', 'Min Grinding']) out.push(row({ game, battle: 'singles + doubles', hackMode: m, lower: '-', lowerLabel: '-', higher: '-', higherLabel: '-', method: '-', verdict: 'n/a (player-side only)', steps: `mode:${m}` }));
  }
  return out;
}

// extract the committed archives into temp folders and load their arms (cache layout: difs/ and the gate files at the top)
export function loadArchives(tars) {
  const dirs = tars.map((t) => { const d = mkdtempSync(join(tmpdir(), 'e3-arms-')); execFileSync('tar', ['-xzf', t, '-C', d]); return d; });
  try { return load(dirs); } finally { for (const d of dirs) rmSync(d, { recursive: true, force: true }); }
}

export function buildE3({ e1Tars, e2ArmsFile }) {
  const { arms, gates } = loadArchives(e1Tars);
  const e2 = e2StepsFromStored(JSON.parse(readFileSync(e2ArmsFile, 'utf8')));
  const rows = [];
  for (const rom of ['bpee', 'bpre', 'bpes', 'bpge']) rows.push(...vanillaRows(arms, gates, rom));
  rows.push(...hackRows(e2, 'rr41'), ...hackRows(e2));
  return rows;
}

// the classes of levels the steps leave: levels joined by a "same level" step (=) or a step that is real but under the bar (~) are one class;
// a step where the higher level loses (>) names the weaker level. A step that was not played is skipped.
export function classes(rows) {
  const out = [];
  for (const r of rows) {
    if (!(r.k !== null || /structural|same level/.test(r.verdict))) continue;
    if (!out.length) out.push([r.lower]);
    if (r.verdict.startsWith('distinct')) out.push([r.higher]);
    else {
      const inv = r.verdict.startsWith('inverted');
      out[out.length - 1].push((r.verdict.startsWith('not distinct') ? ' ~ ' : inv ? ' > ' : ' = ') + r.higher + (inv ? ' (weaker)' : ''));
    }
  }
  return out;
}
const classText = (c) => c.map((x, i) => (i && !x.startsWith(' ') ? ' = ' + x : x)).join('').trim();

export const COLUMNS = ['game', 'battle', 'hack mode', 'lower', 'lower label', 'higher', 'higher label', 'method', 'seeds', 'N (decided)', 'rate [95 % CI]', 'verdict', 'before the retune'];
export function renderE3(rows) {
  const L = [`| ${COLUMNS.join(' | ')} |`, `|${COLUMNS.map(() => '---').join('|')}|`];
  for (const r of rows) L.push(`| ${[r.game, r.battle, r.hackMode, r.lower, r.lowerLabel, r.higher, r.higherLabel, r.method, r.seeds, r.n, r.rate, r.verdict, r.retune ? 'before the retune' : '-'].join(' | ')} |`);
  return L.join('\n');
}

// one line per game (and per battle mode, and per hack mode): the classes of levels the distinct steps leave
export function summaryLines(rows0) {
  const lines = [];
  // a doubles step that was not run follows its singles twin (the cheaper variant)
  const rows = rows0.map((r) => {
    if (!/^not measured \(follows singles/.test(r.verdict)) return r;
    const twin = rows0.find((x) => x.battle === 'singles' && x.game === r.game && x.hackMode === r.hackMode && x.steps === r.steps);
    return twin ? { ...r, verdict: twin.verdict, k: twin.k ?? 0 } : r;
  });
  const groups = new Map();
  for (const r of rows) {
    if (!r.steps || !/^(VE|E|O|H|X)>/.test(r.steps)) continue;
    const key = `${r.game}|${r.battle}|${r.hackMode}`;
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(r);
  }
  for (const [key, list] of groups) {
    const [game, battle, hackMode] = key.split('|');
    const c = classes(list);
    if (!c.length) continue;
    lines.push({ game, battle, hackMode, text: `${game} ${battle}${hackMode === '-' ? '' : ' ' + hackMode}: ${c.map(classText).join(' < ')}`,
      easiest: classText(c[0]), hardest: classText(c[c.length - 1]), classes: c });
  }
  return lines;
}

const GAME_OF = { bpee: 'Emerald (bpee)', bpre: 'FireRed (bpre)' };
const lastAt = (list, x) => [...(list ?? [])].reverse().find((c) => x === undefined || c.x === x) ?? null;
const knobText = (lv, row) => (lv === 'original' ? 'original AI' : row ? Object.entries(row).filter(([k]) => k !== 'short').map(([k, v]) => `${lv.replace('_', ' ')} ${k} = ${v}`).join(', ') + (row.short ? ' (short)' : '') : lv);
export function retuneRows(specs) {
  const out = [];
  for (const spec of specs) for (const mode of ['singles', 'doubles']) {
    const rows = spec.rows?.[mode] ?? {}, ev = spec.evidence?.[mode] ?? {};
    const mk = (step, lower, higher, c, source) => c && out.push({ id: spec.id, game: GAME_OF[spec.id] ?? spec.id, battle: mode, step, lower, higher, share: c.share, ci: c.ci, d: c.d, seeds: c.seeds.join(', '), source });
    const ve = [...(ev.t2b?.readings ?? [])].reverse().find((r) => r.tag === 'conf-s2');
    const easy = lastAt(ev.easy?.confirmations, rows.easy?.s), vsE = lastAt(ev.very_easy?.confirmations, rows.very_easy?.s);
    mk('VE>E', knobText('very_easy', rows.very_easy), knobText('easy', rows.easy), vsE, 'very_easy.confirmations');
    mk('E>O', knobText('easy', rows.easy), 'original AI', easy, 'easy.confirmations');
    mk('VE>O', knobText('very_easy', rows.very_easy), 'original AI', ve, 't2b.readings conf-s2');
    mk('O>H', 'original AI', knobText('hard', rows.hard), lastAt(ev.hard?.confirmations, rows.hard?.h), 'hard.confirmations');
    mk('H>X', knobText('hard', rows.hard), knobText('extreme', rows.extreme), lastAt(ev.extreme?.confirmations, rows.extreme?.q), 'extreme.confirmations');
  }
  const order = { 'VE>E': 0, 'E>O': 1, 'VE>O': 2, 'O>H': 3, 'H>X': 4 };
  return out.sort((a, b) => a.id.localeCompare(b.id) || (a.battle === b.battle ? 0 : a.battle === 'singles' ? -1 : 1) || order[a.step] - order[b.step]);
}
export const RETUNE_COLUMNS = ['game', 'battle', 'step', 'lower setting', 'higher setting', 'higher level share', '95 % CI (Wilson)', 'N (decided)', 'seeds'];
export function renderRetune(rows) {
  const L = [`| ${RETUNE_COLUMNS.join(' | ')} |`, `|${RETUNE_COLUMNS.map(() => '---').join('|')}|`];
  for (const r of rows) L.push(`| ${[r.game, r.battle, r.step, r.lower, r.higher, pct(r.share), `[${pct(r.ci[0])}-${pct(r.ci[1])}]`, r.d, r.seeds].join(' | ')} |`);
  return L.join('\n');
}
export function stepGaps(rows) {
  const lg = (p) => Math.log(p / (1 - p)), out = [];
  for (const id of [...new Set(rows.map((r) => r.id))]) for (const battle of ['singles', 'doubles']) {
    const g = (st) => rows.find((r) => r.id === id && r.battle === battle && r.step === st);
    const a = g('VE>E'), b = g('E>O');
    if (a && b) out.push({ game: GAME_OF[id] ?? id, battle, veToE: a.share, eToO: b.share, gap: lg(a.share) - lg(b.share) });
  }
  return out;
}

// ---- the final table after the retune. One row per game x battle mode x step, built from the stored readings only: the "after"
// side is the calibration rows' evidence (retuneRows), the "before" side is the earlier table's row for the same step. Extreme+ -> Extreme (doubles) is the
// gate reading against the native-Extreme baseline; Extreme did not change in the retune, so the earlier reading is the one used (a newer reading
// may be passed in `xplusAfter`, e.g. { bpee: { pk, pd, n, seeds } }).
const E4_STEPS = ['VE>E', 'E>O', 'O>H', 'H>X'];
const STEP_CELLS = { 'VE>E': ['VE', 'E'], 'E>O': ['E', 'O'], 'O>H': ['O', 'H'], 'H>X': ['H', 'X'], 'X>X+': ['X', 'X+'] };
// the same rule as verdict(), on the stored interval (the readings' own Wilson interval, which for some H>X readings is wider than k over d would give)
const verdictCI = (share, d, [lo, hi]) => (share >= 0.6 && lo > 0.5 ? 'distinct (h2h >= 60 %, lower bound > 50 %)' : lo > 0.5 ? 'not distinct (real, under the bar)' : hi < 0.5 ? 'inverted (the higher level loses)' : 'the same level (measured)');
const ciText = (a, b) => `[${pct(a)}-${pct(b)}]`;
export function buildE4({ e3rows, specs, xplusAfter = {} }) {
  const rets = retuneRows(specs), out = [];
  for (const spec of specs) for (const battle of ['singles', 'doubles']) {
    const game = spec.id;
    const before = (st) => e3rows.find((r) => r.game === game && r.battle === battle && r.hackMode === '-' && r.steps === st);
    for (const st of [...E4_STEPS, 'X>X+']) {
      const [lo, hi] = STEP_CELLS[st], b = before(st);
      const base = { game, battle, step: st, lower: LV_NAME[lo], higher: LV_NAME[hi] };
      if (st === 'X>X+') {
        if (battle === 'singles') { out.push({ ...base, setting: '-', share: null, n: '-', after: 'n/a (Extreme+ does not play in singles)', k: null, d: null, before: '-', beforeVerdict: b.verdict }); continue; }
        const a = xplusAfter[game] ?? { pk: b.k, pd: b.d, n: b.n };
        const [lo0, hi0] = wilson(a.pk, a.pd), nat = b.rate.replace(/^.* vs /, '');
        out.push({ ...base, setting: 'ai_plus (Extreme+) vs the native-Extreme baseline', share: a.pk / a.pd, ci: [lo0, hi0], n: a.n ?? '-', d: a.pd, k: a.pk,
          shareText: `Extreme+ ${cell(a.pk, a.pd)} vs ${nat}`, before: b.rate, beforeVerdict: b.verdict, after: xplusAfter[game] ? xplusAfter[game].verdict : b.verdict, seeds: xplusAfter[game]?.seeds ?? b.seeds });
        continue;
      }
      const r = rets.find((x) => x.id === game && x.battle === battle && x.step === st);
      const k = Math.round(r.share * r.d);
      out.push({ ...base, setting: `${r.lower} -> ${r.higher}`, share: r.share, ci: r.ci, n: r.d, d: r.d, k, shareText: `${pct(r.share)} ${ciText(...r.ci)}`, seeds: r.seeds,
        before: b.rate, beforeVerdict: b.verdict, after: verdictCI(r.share, r.d, r.ci) });
    }
  }
  return out;
}
export const E4_COLUMNS = ['game', 'battle', 'step', 'setting (lower -> higher)', 'share of the stronger side [95 % CI] after', 'N (decided)', 'seeds', 'before (E3) share [95 % CI]', 'before (E3) verdict', 'after: DIF-5 verdict'];
export function renderE4(rows) {
  const L = [`| ${E4_COLUMNS.join(' | ')} |`, `|${E4_COLUMNS.map(() => '---').join('|')}|`];
  for (const r of rows) L.push(`| ${[r.game, r.battle, r.step, r.setting, r.shareText ?? '-', r.n, r.seeds ?? '-', r.before, r.beforeVerdict, r.after].join(' | ')} |`);
  return L.join('\n');
}
// levels left by the steps, before and after, per game and battle mode: "n levels: VE < Easy < ..."
export function e4Headlines(rows, e3rows) {
  const asRows = (list) => list.map((r) => ({ lower: r.lower, higher: r.higher, verdict: r.verdict, k: r.k }));
  const lines = [];
  for (const game of [...new Set(rows.map((r) => r.game))]) for (const battle of ['singles', 'doubles']) {
    const b = e3rows.filter((r) => r.game === game && r.battle === battle && r.hackMode === '-' && STEP_CELLS[r.steps]).map((r) => ({ lower: r.lower, higher: r.higher, verdict: r.verdict, k: r.k }));
    const a = asRows(rows.filter((r) => r.game === game && r.battle === battle).map((r) => ({ ...r, verdict: r.after })));
    const cb = classes(b), ca = classes(a);
    lines.push({ game, battle, before: cb.length, after: ca.length, textBefore: cb.map(classText).join(' < '), textAfter: ca.map(classText).join(' < ') });
  }
  return lines;
}
export const renderE4Headlines = (h) => h.map((l) => `- ${l.game} ${l.battle}: ${l.after} distinct levels now (${l.textAfter}); before the retune ${l.before} (${l.textBefore})`).join('\n');

if (import.meta.url === pathToFileURL(process.argv[1]).href && process.argv.includes('--e4')) {
  requireMaintainerData('ladder-table --e4', 'docs');
  const e3rows = buildE3({ e1Tars: [maintainerPath('data', 'e1-ladder-arms.tar.gz'), maintainerPath('docs', 'data', 'e3-arms.tar.gz')], e2ArmsFile: maintainerPath('docs', 'data', 'e2-arms.json') });
  const specs = ['bpee', 'bpre'].map((id) => JSON.parse(readFileSync(maintainerPath('docs', 'tune', `${id}.json`), 'utf8')));
  const xa = process.argv.includes('--xplus-after') ? JSON.parse(readFileSync(maintainerPath('docs', 'data', 'e4-xplus.json'), 'utf8')) : {};
  const rows = buildE4({ e3rows, specs, xplusAfter: xa });
  console.log(renderE4(rows));
  console.log('\n' + renderE4Headlines(e4Headlines(rows, e3rows)));
} else if (import.meta.url === pathToFileURL(process.argv[1]).href && process.argv.includes('--e3')) {
  const args = process.argv.slice(2);
  const take = (o) => { const out = []; for (let i = args.indexOf(o); i >= 0; i = args.indexOf(o)) { out.push(args[i + 1]); args.splice(i, 2); } return out; };
  const e1 = take('--e1'), e2 = take('--e2'), json = take('--json');
  if (!e1.length || !e2.length) requireMaintainerData('ladder-table --e3 (without --e1 and --e2)', 'docs');
  const rows = buildE3({ e1Tars: e1.length ? e1 : [maintainerPath('data', 'e1-ladder-arms.tar.gz'), maintainerPath('docs', 'data', 'e3-arms.tar.gz')],
    e2ArmsFile: e2[0] ?? maintainerPath('docs', 'data', 'e2-arms.json') });
  if (json[0]) writeFileSync(json[0], JSON.stringify(rows, null, 1));
  console.log(renderE3(rows));
  console.log('\n' + summaryLines(rows).map((l) => `- ${l.text}`).join('\n'));
} else if (import.meta.url === pathToFileURL(process.argv[1]).href && process.argv.includes('--retune')) {
  requireMaintainerData('ladder-table --retune', 'docs');
  const rows = retuneRows(['bpee', 'bpre'].map((id) => JSON.parse(readFileSync(maintainerPath('docs', 'tune', `${id}.json`), 'utf8'))));
  console.log(renderRetune(rows));
  console.log('\n' + stepGaps(rows).map((g) => `- ${g.game} ${g.battle}: Very Easy -> Easy ${pct(g.veToE)}, Easy -> Original ${pct(g.eToO)} (logit gap ${g.gap.toFixed(2)})`).join('\n'));
} else if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const dirs = process.argv.slice(2).filter((x) => !x.startsWith('--'));
  const { arms, gates } = load(dirs);
  const roms = [...new Set(Object.keys(arms).map((k) => k.split('|')[0]).concat(gates.map((g) => g.rom)))].sort();
  const out = [];
  for (const rom of roms) for (const mode of ['singles', 'doubles']) for (const [lo, hi] of STEPS) {
    const s = step(arms, rom, mode, lo, hi);
    if (s.units.length) out.push(s);
  }
  if (process.argv.includes('--json')) { console.log(JSON.stringify({ steps: out, xplus: roms.map((r) => xplus(gates, r)).filter((x) => x.seeds.length) }, null, 1)); process.exit(0); }
  console.log('| game | battle | step | seeds (units) | per seed: higher level wins [95 % CI] | N played | decided | pooled [95 % CI] | draws / stalls / timeouts | verdict |\n|---|---|---|---|---|---|---|---|---|---|');
  for (const s of out) {
    console.log(`| ${s.rom} | ${s.mode} | ${s.lo}->${s.hi} | ${s.units.map((u) => u.seed + (u.kind === 'P322 default draw' ? ' (P322)' : '')).join(', ')} | ${s.units.map((u) => `${u.seed}: ${cell(u.k, u.d)}`).join('; ')} | ${s.n} | ${s.d} | ${cell(s.k, s.d)} | ${s.odd.draws} / ${s.odd.stalls} / ${s.odd.timeouts} | ${s.verdict} |`);
  }
  for (const rom of roms) {
    const x = xplus(gates, rom);
    if (x.seeds.length) console.log(`\nX->X+ ${rom} doubles, seeds ${x.seeds.join(', ')}: Extreme+ ${x.play} vs native Extreme baseline ${x.native}, N ${x.n} per arm (pooled) -> ${x.verdict}`);
  }
}
