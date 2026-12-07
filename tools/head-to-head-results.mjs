// SPDX-License-Identifier: GPL-3.0-or-later

import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

export function wilson(k, n, z = 1.96) {
  if (!n) return [0, 1];
  const p = k / n, d = 1 + z * z / n, c = p + z * z / (2 * n), m = z * Math.sqrt(p * (1 - p) / n + z * z / (4 * n * n));
  return [Math.max(0, (c - m) / d), Math.min(1, (c + m) / d)];
}
export const UB_MODE = { 0: 'difficult', 1: 'vanilla', 2: 'expert', 3: 'insane' };
const pct = (x) => `${(100 * x).toFixed(1)} %`;
const cellOf = (s) => { const [mode, level = 'original'] = s.split('@'); return { mode, level }; };
const cellName = (c) => (c.level === 'original' ? c.mode : `${c.mode}@${c.level}`);

export function parseArm(file) {
  const f = /^(rr41)-(HD2?|M2?)-(.+?)-over-(.+?)(?:-m(\d))?-s(\d+)-n(\d+)\.json$/.exec(file);
  if (!f) return null;
  const [, rom, kind, hi, lo, m, seed, n] = f;
  const bmode = kind.endsWith('2') ? 'doubles' : 'singles';
  if (kind.startsWith('HD')) {
    const mode = 'normal';
    return { rom, bmode, hi: { mode, level: hi }, lo: { mode, level: lo }, seed: Number(seed), n: Number(n), via: 'P319' };
  }
  return { rom, bmode, hi: cellOf(hi), lo: cellOf(lo), seed: Number(seed), n: Number(n), via: 'P326' };
}
const LEVEL_ORDER = ['very_easy', 'easy', 'original', 'hard', 'extreme'];
const MODE_ORDER = ['easy', 'normal', 'hardcore', 'vanilla', 'difficult', 'expert', 'insane'];
const CROSS_HIGHER = new Set(['normal@easy', 'vanilla@hard']);
export function higher(x, y) {
  if (x.mode === y.mode) return LEVEL_ORDER.indexOf(x.level) > LEVEL_ORDER.indexOf(y.level);
  if (x.level === y.level) return MODE_ORDER.indexOf(x.mode) > MODE_ORDER.indexOf(y.mode);
  return CROSS_HIGHER.has(cellName(x));
}
const kindOf = (hi, lo) => (hi.mode === lo.mode ? 'level step' : hi.level === lo.level ? 'mode step' : 'cross');

export function load(dirs) {
  const arms = new Map();
  for (const d of dirs) {
    for (const f of readdirSync(d)) {
      const a = parseArm(f);
      if (!a) continue;
      const r = JSON.parse(readFileSync(join(d, f), 'utf8'));
      const key = f;
      if (arms.has(key)) continue;
      arms.set(key, { ...a, file: f, wins: r.wins, losses: r.losses, draws: r.draws, timeouts: r.timeouts ?? 0, stalls: r.stalls ?? 0, crashes: r.crashes ?? 0, others: r.others ?? 0, results: r.results, seconds: r.seconds });
    }
  }
  return [...arms.values()];
}

// the steps: the pairs of arms of one seed with the sides swapped
export function steps(arms) {
  const by = new Map();
  for (const a of arms) {
    // the higher side is the one the arm's name puts first; the partner arm swaps the two cells
    const [h, l] = higher(a.hi, a.lo) ? [a.hi, a.lo] : [a.lo, a.hi];
    const id = `${a.rom}|${a.bmode}|${a.via}|${cellName(h)}|${cellName(l)}`;
    if (!by.has(id)) by.set(id, { arms: [] });
    by.get(id).arms.push(a);
  }
  const out = [];
  for (const [id, { arms: list }] of by) {
    const [rom, bmode, via, hiName, loName] = id.split('|');
    const hi = cellOf(hiName), lo = cellOf(loName);
    const seeds = [...new Set(list.map((a) => a.seed))].sort();
    const per = [];
    for (const s of seeds) {
      // arm with the higher cell on the enemy side: the enemy's wins are the higher side's wins
      const e = list.find((a) => a.seed === s && cellName(a.hi) === hiName && cellName(a.lo) === loName);
      const p = list.find((a) => a.seed === s && cellName(a.hi) === loName && cellName(a.lo) === hiName);
      if (!e || !p) { per.push({ seed: s, partial: true }); continue; }
      const k = e.losses + p.wins, d = e.wins + e.losses + p.wins + p.losses;
      per.push({ seed: s, k, d, n: e.results.length + p.results.length, draws: e.draws + p.draws, timeouts: e.timeouts + p.timeouts, stalls: e.stalls + p.stalls,
        hiEnemy: { k: e.losses, d: e.wins + e.losses }, hiPlayer: { k: p.wins, d: p.wins + p.losses }, via: e.via });
    }
    const ok = per.filter((x) => !x.partial);
    const k = ok.reduce((t, x) => t + x.k, 0), d = ok.reduce((t, x) => t + x.d, 0);
    const [lowB, highB] = wilson(k, d);
    out.push({ rom, bmode, via, kind: kindOf(hi, lo), family: hi.mode === lo.mode ? hi.mode : '-', hi: hiName, lo: loName, seeds: ok.map((x) => x.seed), files: list.map((a) => a.file).sort(), per, k, d,
      n: ok.reduce((t, x) => t + x.n, 0), draws: ok.reduce((t, x) => t + x.draws, 0), timeouts: ok.reduce((t, x) => t + x.timeouts, 0), stalls: ok.reduce((t, x) => t + x.stalls, 0),
      rate: d ? k / d : 0, lo95: lowB, hi95: highB, verdict: d && k / d >= 0.6 && lowB > 0.5 ? 'distinct' : 'not distinct' });
  }
  const ORD = { 'level step': 0, 'mode step': 1, cross: 2 };
  return out.sort((a, b) => a.rom.localeCompare(b.rom) || a.bmode.localeCompare(b.bmode) || ORD[a.kind] - ORD[b.kind] || a.family.localeCompare(b.family) || a.lo.localeCompare(b.lo));
}

export function table(list) {
  const L = ['| game | battles | kind | mode | step (higher over lower) | seeds | per-seed rate (decided) | pooled N (decided) | pooled rate [95 % CI] | draws / timeouts / stalls | verdict |', '|---|---|---|---|---|---|---|---|---|---|---|'];
  for (const s of list) {
    const per = s.per.map((x) => (x.partial ? `${x.seed}: partial` : `${x.seed}: ${pct(x.k / x.d)} (${x.d})`)).join('; ');
    L.push(`| ${s.rom} | ${s.bmode} | ${s.kind} | ${s.family} | ${s.hi} over ${s.lo} | ${s.seeds.length} | ${per} | ${s.n} (${s.d}) | ${pct(s.rate)} [${pct(s.lo95)}, ${pct(s.hi95)}] | ${s.draws} / ${s.timeouts} / ${s.stalls} | ${s.verdict} |`);
  }
  return L.join('\n');
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args = process.argv.slice(2), opt = {};
  for (const o of ['--json', '--arms']) { const i = args.indexOf(o); if (i >= 0) { opt[o] = args[i + 1]; args.splice(i, 2); } }
  const arms = load(args), list = steps(arms);
  console.log(table(list));
  if (opt['--json']) writeFileSync(opt['--json'], JSON.stringify(list, null, 1));
  if (opt['--arms']) {
    const code = { won: 'w', lost: 'l', drew: 'd', stall: 's' };
    writeFileSync(opt['--arms'], JSON.stringify(arms.map((a) => ({ file: a.file, via: a.via, seed: a.seed, n: a.n, wins: a.wins, losses: a.losses, draws: a.draws, timeouts: a.timeouts, stalls: a.stalls,
      battles: a.results.map((x) => [x.trainer, code[x.res] ?? x.res, x.turns]) })).sort((a, b) => a.file.localeCompare(b.file))));
  }
}
