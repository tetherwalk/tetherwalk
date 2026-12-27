// SPDX-License-Identifier: GPL-3.0-or-later

// Usage: node harness/run.mjs <scenario|all|smoke> [...] [--jobs N]   (scenarios in harness/scenarios/<name>.mjs; "all" = every scenario, alphabetical)
// Variables: COOP_ROM (ROM, read-only), COOP_HOST (coophost.exe on Windows, coophost elsewhere), COOP_LOCAL (artifacts folder), COOP_VERBOSE=1,
//            COOP_JOBS (default for --jobs), COOP_BENCH_SLOTS (slots of the bench lock, default 6),
//            COOP_PATCH (a ROM hack's patch, applied in memory), COOP_BENCH_UNLOCK (the bench-only unlock of a record still
//            playable = false, harness/lib/emu.mjs: only the scenarios that export `unlocked = true` run on it, the rest SKIP).
// A scenario may export `skip()`: a reason (string) to SKIP it on the active ROM, or nothing to run it.
// Prints PASS/FAIL per check and exits with code 1 if any fails. It opens no window.
// --boot-state <file> (or COOP_BOOT_STATE): a state of this ROM (a tester's stuck point written by tools/report-load.mjs --scenario) replaces
//   `littleroot`, the state most scenarios start from, and is also given as `report`; a scenario meant for it reads `states.report`.
// --jobs N (default 1): N scenarios at once, each in its own child process with its own emulators, ports and files (.local/job<k>/).
//   The scenarios are independent of one another, so the result of each is the same as in a serial run; the output of each one
//   is printed as it finishes, and the Summary keeps the scenario order. The run takes N slots of the bench lock
//   (harness/lib/benchlock.mjs); with --jobs 1 and no COOP_BENCH_HELD it does not touch the lock (as before: the caller does).
import { existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { spawn } from 'node:child_process';
import { Checks } from './lib/check.mjs';
import { ROM, HOST_EXE, LOCAL } from './lib/emu.mjs';
import { REC, PLACE } from './lib/addr.mjs';

const dir = join(dirname(fileURLToPath(import.meta.url)), 'scenarios');
// "all" skips what is not a scenario of its own: the loader check, the check.sh smoke test, the helper modules scenarios import
// (the *-keys files) and the Radical Red variants, which run only when named (COOP_ROM set to that hack)
const NOT_IN_ALL = new Set(['install', 'smoke', 'difficulty-ladder-keys', 'hack-modes-keys', 'extreme-plus-hook-rr41', 'damage-oracle-rr41', 'extreme-plus-pilot-rr41', 'connection-storm', 'trio-connection-storm', 'soak', 'room-cut-wild', 'room-cut-trainer', 'room-cut-trade']);
const all = readdirSync(dir).filter((f) => f.endsWith('.mjs')).map((f) => f.slice(0, -4)).filter((n) => !NOT_IN_ALL.has(n)).sort();
const args = process.argv.slice(2);
let jobs = Number(process.env.COOP_JOBS ?? 1);
const ji = args.indexOf('--jobs');
if (ji >= 0) { jobs = Number(args[ji + 1]); args.splice(ji, 2); }
const bi = args.indexOf('--boot-state');
if (bi >= 0) { process.env.COOP_BOOT_STATE = resolve(args[bi + 1] ?? ''); args.splice(bi, 2); }
if (process.env.COOP_BOOT_STATE && !existsSync(process.env.COOP_BOOT_STATE)) { console.error(`--boot-state: ${process.env.COOP_BOOT_STATE} does not exist`); process.exit(2); }
if (!(jobs >= 1)) { console.error('--jobs needs a number >= 1'); process.exit(2); }
let wanted = args;
if (wanted.length === 0 || wanted[0] === 'all') wanted = all;
if (!existsSync(ROM)) { console.error(`the ROM is missing (${ROM}); set COOP_ROM`); process.exit(2); }
if (!existsSync(HOST_EXE)) { console.error(`${HOST_EXE} is missing; run sh harness/build.sh`); process.exit(2); }
for (const name of wanted) if (!existsSync(join(dir, `${name}.mjs`))) { console.error(`unknown scenario: ${name}`); process.exit(2); }

const NOT_PORTED = JSON.parse(readFileSync(join(dirname(fileURLToPath(import.meta.url)), 'not-ported.json'), 'utf8'));
const { watchParent, trackChild } = await import('./lib/benchlock.mjs');
watchParent(); // started by a parallel run that was killed hard: stop too (the emulators die with this process)
// a record that is not playable yet (run only under the bench-only unlock) has a scripted new game only once lib/addr.mjs has its
// places (rebuilt games); without them its scenarios boot their own, and lib/boot.mjs is not imported (lib/game.mjs
// resolves names at import that such a record's data may lack)
const states = REC.playable || PLACE ? await (await import('./lib/boot.mjs')).ensureStates() : {};
if (process.env.COOP_BOOT_STATE) { states.report = process.env.COOP_BOOT_STATE; states.littleroot = process.env.COOP_BOOT_STATE; console.log(`  [boot-state] littleroot and report are ${process.env.COOP_BOOT_STATE}`); }

// ---- one scenario in this process (the serial run, and each child of a parallel one)
async function runOne(name) {
  const why = NOT_PORTED[REC.id]?.[name];
  if (why) { console.log(`
== ${name.toUpperCase()}: SKIP, not ported to ${REC.id}: ${why}`); return { name, title: `SKIP (not ported to ${REC.id}): ${why}`, n: 0, failed: 0, secs: '0' }; }
  // on a record that is not playable yet only a scenario that says `export const unlocked = true;` runs; the others are not even
  // imported (their imports resolve names that record's data lacks)
  const file = join(dir, `${name}.mjs`);
  const locked = !REC.playable && !/^export const unlocked = true;$/m.test(readFileSync(file, 'utf8'));
  // a scenario whose import fails because this record has no such place or pinned name (an Emerald-only story) is a SKIP with the
  // reason, never an abort of the whole run; outside the bench-only unlock the error stays loud
  let mod = null, importWhy = null;
  if (!locked) {
    try { mod = await import(pathToFileURL(file).href); }
    catch (x) { if (!process.env.COOP_BENCH_UNLOCK || !/PLACE|is not in lua\/data|Cannot (read|destructure)/.test(x.message)) throw x; importWhy = `${REC.id} lacks what this scenario imports (${x.message.split('\n')[0]})`; }
  }
  const skip = locked ? `${REC.id} is not playable yet (bench-only unlock): this scenario needs a playable ROM` : importWhy ?? mod.skip?.();
  if (skip) { console.log(`\n== ${name.toUpperCase()}: SKIP, ${skip}`); return { name, title: `SKIP: ${skip}`, n: 0, failed: 0, secs: '0' }; }
  console.log(`\n== ${name.toUpperCase()}: ${mod.title}`);
  const t = new Checks(name);
  const t0 = Date.now();
  try { await mod.default(t, states); } catch (x) { t.check('the scenario ends without error', false, x.stack ?? x.message); }
  const n = t.items.filter((i) => !i.note).length;
  return { name, title: mod.title, n, failed: t.failed, secs: ((Date.now() - t0) / 1000).toFixed(0) };
}
const line = (r) => `  ${r.failed === 0 ? 'PASS' : 'FAIL'}  ${r.name.toUpperCase()}  ${r.n - r.failed}/${r.n} checks  (${r.secs} s)  ${r.title}`;

let results = [];
if (jobs === 1 || wanted.length === 1) {
  for (const name of wanted) results.push(await runOne(name));
} else {
  const { acquireSlots } = await import('./lib/benchlock.mjs');
  const njobs = Math.min(jobs, wanted.length);
  const release = process.env.COOP_BENCH_HELD ? () => {} : await acquireSlots(njobs, { log: (m) => console.error(m) });
  const t0 = Date.now();
  // longest first (the wall time of a parallel run is its slowest lane): the seconds of the last runs are kept in .local/bench-times.json
  const timesFile = join(LOCAL, 'bench-times.json');
  let times = {};
  try { times = JSON.parse(readFileSync(timesFile, 'utf8')); } catch { /* the first run */ }
  // by position, not by name: a repeated name (`pair-battle-switches pair-battle-switches pair-battle-switches`, to measure a flake) is a separate run with its own result
  const queue = [...wanted.keys()].sort((a, b) => (times[wanted[b]] ?? 0) - (times[wanted[a]] ?? 0)), done = new Map();
  const worker = async (k) => {
    while (queue.length) {
      const idx = queue.shift(), name = wanted[idx];
      const out = await new Promise((res) => {
        const p = spawn(process.execPath, [fileURLToPath(import.meta.url), name, '--jobs', '1'], {
          windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'], env: { ...process.env, COOP_JOB: String(k), COOP_JOBS: '1', COOP_PARENT_PID: String(process.pid) },
        });
        trackChild(p);
        let buf = '';
        p.stdout.on('data', (d) => { buf += d; });
        p.stderr.on('data', (d) => { buf += d; });
        p.on('exit', (code) => res({ buf, code }));
      });
      // the child's own Summary line is the record; a child that died before it is a FAIL
      const m = out.buf.match(/^ {2}(PASS|FAIL) {2}(\S+) {2}(\d+)\/(\d+) checks {2}\((\d+) s\) {2}(.*)$/m);
      const title = (out.buf.match(/^== \S+: (.*)$/m) ?? [])[1] ?? '';
      done.set(idx, m ? { name, title: m[6], n: Number(m[4]), failed: Number(m[4]) - Number(m[3]), secs: m[5] }
        : { name, title, n: 1, failed: 1, secs: '?' });
      // the child's "== Summary" block is noise in a merged log
      process.stdout.write(out.buf.replace(/\n== Summary\n[\s\S]*$/, '\n'));
      if (!m) console.log(`  FAIL  ${name}: the process ended without a Summary (code ${out.code})`);
    }
  };
  try { await Promise.all(Array.from({ length: njobs }, (_, i) => worker(i + 1))); } finally { release(); }
  results = wanted.map((_, i) => done.get(i));
  for (const r of results) if (r.secs !== '?') times[r.name] = Number(r.secs);
  try { writeFileSync(timesFile, JSON.stringify(times)); } catch { /* the folder is read-only: the next run orders by name */ }
  console.log(`\n(${wanted.length} scenarios, ${njobs} jobs, ${((Date.now() - t0) / 1000).toFixed(0)} s wall)`);
}

console.log('\n== Summary');
for (const r of results) console.log(line(r));
process.exit(results.some((r) => r.failed > 0) ? 1 : 0);
