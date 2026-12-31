#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// The branching walk: from the states of a walked main line, every way of every point of harness/lib/branch-points.mjs is
// played by keys, checked by the walk's own checks and compared with the point's first way.
//
//   node harness/walk-branches.mjs --main <walk dir of the main line> [--only point,point/n] [--part i/n] [--list] [--plan]
//
// Plays what lib/branch-plan.mjs chooses from the coverage record (--only plays the named ways whatever the record says) and
// appends every result to the record.
//
// Writes .local/walk/<main>-br/results.jsonl, one line per way; the folder of a way that agrees is deleted, its size kept.
import { spawn } from 'node:child_process';
import { appendFileSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { freemem } from 'node:os';
import { execSync } from 'node:child_process';
import { POINTS } from './lib/branch-points.mjs';
import { plan } from './lib/branch-plan.mjs';
import { differ, verdict } from './lib/branch-compare.mjs';

const arg = (name, fallback) => { const i = process.argv.indexOf(`--${name}`); return i > 0 ? process.argv[i + 1] : fallback; };
const RECORD = join(dirname(fileURLToPath(import.meta.url)), '..', 'private', 'docs', 'data', 'walk-branches.jsonl');
const record = existsSync(RECORD) ? readFileSync(RECORD, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l)) : [];
const { chosen, covered } = plan(POINTS, record);
const main = arg('main', null), only = arg('only', null)?.split(',');
const all = POINTS.flatMap((p) => p.ways.map((w, n) => ({ p, w, n })));
if (process.argv.includes('--list')) { for (const x of all) console.log(`${x.p.id}/${x.n} ${x.w.name}`); console.log(`${POINTS.length} points, ${all.length} ways`); process.exit(0); }
if (process.argv.includes('--plan')) {
  for (const c of chosen) console.log(`${c.point}/${c.n} ${POINTS.find((p) => p.id === c.point).ways[c.n].name}`);
  for (const c of covered) console.log(`  not played ${c.point}/${c.n} ${c.way}: ${c.fault ? 'a fault of the mod' : 'covered'} at ${c.by}`);
  console.log(`${chosen.length} to play, ${covered.length} covered`);
  process.exit(0);
}
if (!main) throw new Error('--main <walk dir>');
const here = dirname(fileURLToPath(import.meta.url));
const walks = join(here, '..', '.local', 'walk'), out = join(walks, `${main}-br`);
mkdirSync(out, { recursive: true });
const size = (d) => readdirSync(d, { withFileTypes: true }).reduce((n, f) => n + (f.isDirectory() ? size(join(d, f.name)) : statSync(join(d, f.name)).size), 0);
const available = () => { try { return Number(readFileSync('/proc/meminfo', 'utf8').match(/MemAvailable:\s+(\d+)/)[1]) * 1024; } catch { return freemem(); } };
const refs = new Map();

const run = (spec, dir, from) => new Promise((done) => {
  const child = spawn(process.execPath, [join(here, 'walkthrough.mjs'), '--seed', String(arg('seed', 401)), '--dir', `${main}-br/${dir}`, '--start', main, '--from', from, '--until', from], { env: { ...process.env, WALK_BRANCH: spec } });
  let log = '';
  child.stdout.on('data', (d) => { log += d; });
  child.stderr.on('data', (d) => { log += d; });
  const limit = setTimeout(() => child.kill('SIGTERM'), 6 * 60 * 1000);
  child.on('close', (code) => { clearTimeout(limit); done({ code, log }); });
});

const [part, parts] = arg('part', '0/1').split('/').map(Number); // whole points to each runner, so references stay together
const wanted = all.filter(({ p, n }) => (only ? only.includes(p.id) || only.includes(`${p.id}/${n}`) : chosen.some((c) => c.point === p.id && c.n === n)));
const points = [...new Set(wanted.map((x) => x.p.id))];
const commit = execSync('git log -1 --format=%h', { cwd: here, encoding: 'utf8' }).trim();
for (const { p, w, n } of wanted.filter((x) => points.indexOf(x.p.id) % parts === part)) {
  const spec = `${p.id}/${n}`;
  if (available() < 2e9) { console.log(`${spec}: not run, less than 2 GB available`); process.exit(75); }
  const dir = `${p.id}-${n}`, full = join(out, dir);
  rmSync(full, { recursive: true, force: true });
  const t0 = Date.now();
  const { code, log } = await run(spec, dir, p.from);
  const seconds = Math.round((Date.now() - t0) / 100) / 10;
  mkdirSync(full, { recursive: true });
  writeFileSync(join(full, 'run.log'), log);
  const fingerAt = () => { const f = join(out, 'refs', `${p.id}.json`); return existsSync(f) ? JSON.parse(readFileSync(f, 'utf8')) : null; };
  const got = code === 0 && existsSync(join(full, 'finger.json')) ? JSON.parse(readFileSync(join(full, 'finger.json'), 'utf8')) : null;
  const first = !refs.has(p.id) && !existsSync(join(out, 'refs', `${p.id}.json`));
  if (got && (n === 0 || first)) { mkdirSync(join(out, 'refs'), { recursive: true }); writeFileSync(join(out, 'refs', `${p.id}.json`), JSON.stringify(got)); }
  const ref = refs.get(p.id) ?? fingerAt() ?? got;
  refs.set(p.id, ref);
  const diff = got && ref ? differ(ref, got, w.expect) : { legit: [], other: [] };
  const result = verdict(!!got, diff);
  const why = got ? '' : (log.split('\n').find((l) => l.includes('STOPPED:')) ?? log.trim().split('\n').at(-1) ?? '').slice(0, 300);
  const bytes = size(full);
  appendFileSync(join(out, 'results.jsonl'), `${JSON.stringify({ spec, way: w.name, result, seconds, bytes, why, diff })}\n`);
  mkdirSync(dirname(RECORD), { recursive: true });
  appendFileSync(RECORD, `${JSON.stringify({ point: p.id, kind: p.kind, way: w.name, game: 'bpre', commit, result, seconds })}\n`);
  console.log(`${spec} [${w.name}] ${result} ${seconds}s ${Math.round(bytes / 1024)}K ${why || diff.other.join('; ').slice(0, 200)}`);
  if (result === 'same point' || result === 'own line') rmSync(full, { recursive: true, force: true });
}
