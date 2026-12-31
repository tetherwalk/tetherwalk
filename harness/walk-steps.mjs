#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

import { spawn, execSync } from 'node:child_process';
import { appendFileSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { plan } from './lib/branch-plan.mjs';
import { differ, verdict } from './lib/branch-compare.mjs';
import { REC, FAMILY } from './lib/addr.mjs';

const arg = (name, fallback) => { const i = process.argv.indexOf(`--${name}`); return i > 0 ? process.argv[i + 1] : fallback; };
const here = dirname(fileURLToPath(import.meta.url));
const RECORD = join(here, '..', 'private', 'docs', 'data', 'walk-branches.jsonl');
const DOWN_RECORD = join(here, '..', 'private', 'docs', 'data', 'walk-branches-down.jsonl');
const record = () => (existsSync(RECORD) ? readFileSync(RECORD, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l)) : []);
const main = arg('main'), legs = arg('legs', '').split(',').filter(Boolean), only = arg('only')?.split(',');
const walks = join(here, '..', '.local', 'walk'), tag = `${main.replace(/-main$/, '')}-steps`, out = join(walks, tag);
const commit = execSync('git log -1 --format=%h', { cwd: here, encoding: 'utf8' }).trim();
// the walk of the ROM in $COOP_ROM (and $COOP_PATCH: Radical Red plays FireRed's walker and records as rr41)
const WALKER = FAMILY === 'emerald' ? 'walkthrough-emerald.mjs' : 'walkthrough.mjs', GAME = FAMILY === 'emerald' || REC.id === 'rr41' ? REC.id : 'bpre';

const marks = Object.fromEntries(readdirSync(join(walks, main)).filter((f) => f.endsWith('.keys')).map((f) => { const m = JSON.parse(readFileSync(join(walks, main, f), 'utf8')); return [m.leg, m]; }));
const before = (leg) => marks[leg]?.before;

const run = (spec, dir, start, leg, env, minutes, again = 0) => new Promise((done) => {
  const child = spawn(process.execPath, [join(here, WALKER), '--seed', String(Number(arg('seed', 500)) + again), '--dir', dir, '--start', start, '--from', leg, '--until', leg],
    { env: { ...process.env, WALK_BRANCH: spec, ...env } });
  let log = '';
  child.stdout.on('data', (d) => { log += d; });
  child.stderr.on('data', (d) => { log += d; });
  const limit = setTimeout(() => child.kill('SIGTERM'), minutes * 60 * 1000);
  child.on('close', (code) => { clearTimeout(limit); done({ code, log }); });
});
const available = () => Number(readFileSync('/proc/meminfo', 'utf8').match(/MemAvailable:\s+(\d+)/)[1]) * 1024;
const room = () => { if (available() < 2e9) { console.log('not run, less than 2 GB available'); process.exit(75); } };
const last = (log) => (log.split('\n').find((l) => l.includes('STOPPED:')) ?? log.trim().split('\n').at(-1) ?? '').slice(0, 300);

async function reference(leg) {
  // (a leg of no line, Radical Red's side legs, starts after the main line's leg $WALK_AFTER)
  const dir = join(out, leg), prev = marks[leg] ? before(leg) : process.env.WALK_AFTER;
  if (existsSync(join(dir, 'ref.ok'))) return true;
  room();
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const t0 = Date.now();
  // the rest of the chain of a step's states is the main line's own, by link
  const chain = (step) => {
    for (let at = before(prev); at && at !== 'new-game-start'; at = before(at)) {
      for (const n of ['-A.ss0', '-B.ss0', '.keys']) if (!existsSync(join(dir, step, `after-${at}${n}`))) symlinkSync(join(walks, main, `after-${at}${n}`), join(dir, step, `after-${at}${n}`));
    }
  };
  // a step lost in battle ($WALK_REF_TRIES: the League, whose leader is reached again only through the rooms before) is played again with
  // another seed from the states it began with; this is the study of its ways, never a run that counts as a whole game
  let code, log = '';
  for (let n = 0, from = 0; n < Number(process.env.WALK_REF_TRIES ?? 1); n++) {
    const got = await run(`steps:${leg}:${prev}`, `${tag}/${leg}/ref`, from ? `${tag}/${leg}/s${from}` : main, leg, { WALK_STEPS_DIR: out, WALK_STEPS_BEFORE: before(prev) ?? 'new-game-start', WALK_STEPS_FROM: from }, Number(process.env.WALK_REF_MINUTES ?? 25), n);
    code = got.code;
    const done = [...got.log.matchAll(/^STEP .*?\/s(\d+) .*\n/gm)].at(-1);
    if (code === 0 || n + 1 >= Number(process.env.WALK_REF_TRIES ?? 1)) { log += got.log; break; }
    if (done) { log += got.log.slice(0, done.index + done[0].length); from = Number(done[1]) + 1; }
    console.log(`REF ${leg} again from s${from}: ${last(got.log)}`);
    if (from) chain(`s${from}`);
  }
  writeFileSync(join(dir, 'ref.log'), log);
  for (const s of readdirSync(dir).filter((x) => /^s\d+$/.test(x))) chain(s);
  console.log(`REF ${leg} ${code === 0 ? 'ok' : 'FAIL'} ${Math.round((Date.now() - t0) / 1000)}s ${log.split('\n').filter((l) => l.startsWith('STEP ')).length} steps${code ? ` ${last(log)}` : ''}`);
  if (code === 0) writeFileSync(join(dir, 'ref.ok'), '');
  return code === 0;
}

const way = (name) => ({ name });
function points(leg) {
  const dir = join(out, leg), list = [];
  // whether the step's part of the reference's log fought a trainer (a wild battle after it hides it from the flags)
  const parts = readFileSync(join(dir, 'ref.log'), 'utf8').split(/^STEP .*$/m);
  for (let i = 0; existsSync(join(dir, `s${i}.json`)); i++) {
    const s = JSON.parse(readFileSync(join(dir, `s${i}.json`), 'utf8')), id = `${leg}/s${i}`;
    if (!s.story && !s.moved && !s.fought) continue; // a purchase, a move taught, a heal: nothing the other can be late for
    const kind = s.story ? 'step-story' : 'step-road';
    // a step that takes minutes gets one player late and no more: the same seconds buy many short steps
    const long = s.seconds > 60;
    list.push({ id, kind, full: s.story, ref: s, ways: long ? [way('late.B')] : [way('late.B'), way('late.A')] });
    if (long) continue;
    list.push({ id, kind: `${kind}-more`, ref: s, ways: [way('menu.B'), way('tick.B.1'), way('menu.A'), way('tick.B.4'), way('tick.A.1')] });
    if (s.story && /trainer battle (on |\d+:)/.test(parts[i] ?? '')) list.push({ id, kind: 'step-lost', ref: s, ways: [way('lost.B'), way('lost.A')] });
  }
  return list;
}

async function play(leg, p, name) {
  room();
  const i = Number(p.id.split('/s')[1].split('+')[0]), dir = `${tag}/${leg}/w${i}-${name}`, full = join(walks, dir);
  rmSync(full, { recursive: true, force: true });
  const lost = name.startsWith('lost'), down = name.startsWith('down'), t0 = Date.now();
  const cap = p.ref.frames * (lost ? 4 : 2) + 60 * 60 * 4;
  mkdirSync(full, { recursive: true });
  // (a leg of many minutes needs more than the usual limit)
  const minutes = Math.max(lost || down ? 15 : 8, Math.ceil(((p.ref.seconds ?? 0) * (lost ? 4 : 2.5)) / 60));
  const { code, log } = await run(`step:${leg}:${i}:${name}`, dir, `${tag}/${leg}/s${i}`, leg, { WALK_STEP_FRAMES: String(cap), WALK_DOWN_OUT: full }, minutes);
  const seconds = Math.round((Date.now() - t0) / 100) / 10;
  mkdirSync(full, { recursive: true });
  writeFileSync(join(full, 'run.log'), log);
  const got = code === 0 && existsSync(join(full, 'finger.json')) ? JSON.parse(readFileSync(join(full, 'finger.json'), 'utf8')) : null;
  // a player who wakes up elsewhere has paid, and the walk back may fight and pick up on the way
  const diff = got ? differ(p.ref, got, lost || down ? ['money', 'bag', 'party'] : []) : { legit: [], other: [] };
  const result = verdict(!!got, diff);
  // a says.* way whose step never showed the player a yes/no tried nothing
  const unasked = name.startsWith('says') && !log.includes('to the first question');
  appendFileSync(join(out, 'results.jsonl'), `${JSON.stringify({ spec: `${p.id}:${name}`, result, seconds, why: got ? '' : last(log), diff, lost: got?.lost })}\n`);
  const split = down && existsSync(join(full, 'down.json')) ? JSON.parse(readFileSync(join(full, 'down.json'), 'utf8')) : null;
  appendFileSync(down ? DOWN_RECORD : RECORD, `${JSON.stringify({ point: p.id, kind: p.kind, way: name, game: GAME, commit, result, seconds, ...(lost && got && !got.lost ? { note: 'no battle lost' } : {}), ...(unasked ? { note: 'not asked' } : {}),
    ...(down ? { seed: Number(arg('seed', 500)), ...split, ...(got ? { differs: diff.other, legit: diff.legit } : { why: last(log) }) } : {}) })}\n`);
  console.log(`WAY ${p.id}:${name} ${result}${lost && got && !got.lost ? ' (nothing lost)' : ''}${unasked ? ' (not asked)' : ''} ${seconds}s ${got ? diff.other.join('; ').slice(0, 200) : last(log)}`);
  if (!process.argv.includes('--keep') && (result === 'same point' || result === 'own line')) rmSync(full, { recursive: true, force: true });
}

for (const leg of legs) {
  if (!(await reference(leg))) continue;
  if (process.argv.includes('--refs')) continue;
  const list = points(leg);
  if (only) {
    for (const spec of only) {
      // <leg>/s<i>:<way>
      const [id, name] = spec.split(':');
      let p = list.find((x) => x.id === id && x.ways.some((w) => w.name === name));
      // any step at all can find one player in a Center, also one the other ways pass over
      const file = join(out, leg, `s${id.split('/s')[1]}.json`);
      if (!p && /^(down|says)\./.test(name) && id.startsWith(`${leg}/s`) && existsSync(file)) p = { id, kind: `step-${name.split('.')[0]}`, ref: JSON.parse(readFileSync(file, 'utf8')) };
      if (p) await play(leg, name.startsWith('down') ? { ...p, id, kind: 'step-down' } : p, name);
      else if (id.startsWith(`${leg}/s`)) { console.log(`NO SUCH WAY ${spec}`); process.exitCode = 1; }
    }
    continue;
  }
  const { chosen } = plan(list.map((p) => ({ ...p, id: p.kind.endsWith('more') || p.kind === 'step-lost' ? `${p.id}+${p.kind}` : p.id, at: p })), record(), GAME);
  const todo = chosen.map((c) => { const p = list.find((x) => c.point === (x.kind.endsWith('more') || x.kind === 'step-lost' ? `${x.id}+${x.kind}` : x.id)); return [p, p.ways[c.n].name]; })
    .sort((a, b) => Number(a[0].id.split('/s')[1]) - Number(b[0].id.split('/s')[1]));
  if (process.argv.includes('--plan')) { console.log(leg, todo.map(([p, n]) => `${p.id}:${n}`).join(' ')); continue; }
  console.log(`LEG-PLAN ${leg}: ${todo.length} ways`);
  for (const [p, name] of todo) {
    // the plan's ids of shared ways carry their kind, so one step's two groups count apart
    const at = p.kind.endsWith('more') || p.kind === 'step-lost' ? { ...p, id: `${p.id}+${p.kind}` } : p;
    await play(leg, { ...at, ref: p.ref, id: at.id }, name);
  }
}
