// SPDX-License-Identifier: GPL-3.0-or-later

// The portal build lock (portal/build-lock.sh): two portal/build.sh runs on one cache wait for each other, and a build.sh called from
// a build.sh does not deadlock. No Godot, no compiler: probe scripts source the real lock helper with a temporary lock file.
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, readFileSync, rmSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn, spawnSync } from 'node:child_process';

const lockSh = fileURLToPath(new URL('./build-lock.sh', import.meta.url));
const buildSh = readFileSync(fileURLToPath(new URL('./build.sh', import.meta.url)), 'utf8');
const linux = process.platform === 'linux' && spawnSync('flock', ['--version']).status === 0;
const opts = { skip: !linux && 'needs Linux and flock' };

const dir = mkdtempSync(join(tmpdir(), 'build-lock-test-'));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const env = (extra = {}) => ({ ...process.env, BUILD_LOCK_FILE: join(dir, 'build.lock'), BUILD_LOCK_WAIT: '30', ...extra });
// the promise of { code, out }; its said() is what the script has printed so far
const run = (script, args, extra) => {
  let out = '';
  const over = new Promise((resolve) => {
    const p = spawn('sh', [script, ...args], { env: env(extra) });
    p.stdout.on('data', (d) => { out += d; });
    p.stderr.on('data', (d) => { out += d; });
    p.on('close', (code) => resolve({ code, out }));
  });
  over.said = () => out;
  return over;
};
// waits for the fact, not for a time that a loaded machine does not keep
const until = async (what, seen) => {
  for (const t0 = Date.now(); !seen(); await sleep(50)) assert.ok(Date.now() - t0 < 25000, `not seen in 25 s: ${what}`);
};
const has = (file, text) => existsSync(file) && readFileSync(file, 'utf8').includes(text);

// a probe "build": takes the lock like build.sh does, logs start/end with a name, holds it until the file HOLD exists (30 s at most)
const probe = join(dir, 'probe.sh');
writeFileSync(probe, `#!/bin/sh
set -eu
. '${lockSh}'
build_lock_acquire "$0" "$@"
echo "start $1" >> "$PROBE_LOG"
if [ "\${2:-}" = nested ]; then sh "$0" "$1-inner" >> "$PROBE_LOG.inner" 2>&1; fi
n=0
while [ -n "\${HOLD:-}" ] && [ ! -e "$HOLD" ] && [ $n -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
echo "end $1" >> "$PROBE_LOG"
`);

test('build.sh takes the lock before any compile step and never the Godot lock', () => {
  assert.match(buildSh, /\. "\$P\/build-lock\.sh"\nbuild_lock_acquire "\$P\/build\.sh" "\$@"/);
  assert.ok(buildSh.indexOf('build_lock_acquire') < buildSh.indexOf('---- sources'), 'before the downloads and builds');
  assert.ok(buildSh.indexOf('build_lock_acquire') < buildSh.indexOf('rm -rf "$EXT_BUILD"'), 'before the cache is dropped');
  assert.doesNotMatch(buildSh.replace(/^#.*$/gm, ''), /tetherwalk-godot\.lock/, 'the gate holds that one around build.sh');
});

test('a second holder waits until the first releases', opts, async () => {
  const log = join(dir, 'serial.log');
  const go = join(dir, 'serial.go');
  const first = run(probe, ['A'], { PROBE_LOG: log, HOLD: go });
  await until('A holds the lock', () => has(log, 'start A'));
  const second = run(probe, ['B'], { PROBE_LOG: log });
  await until('B says it waits', () => /another portal build holds/.test(second.said()));
  writeFileSync(go, '');
  const [a, b] = await Promise.all([first, second]);
  assert.equal(a.code, 0);
  assert.equal(b.code, 0);
  assert.deepEqual(readFileSync(log, 'utf8').trim().split('\n'), ['start A', 'end A', 'start B', 'end B']);
  assert.match(b.out, /another portal build holds .*waiting up to 30 s/);
});

test('an ancestor-held lock does not deadlock', opts, async () => {
  const log = join(dir, 'nested.log');
  const t0 = Date.now();
  const r = await run(probe, ['A', 'nested'], { PROBE_LOG: log, BUILD_LOCK_WAIT: '20' });
  assert.equal(r.code, 0, r.out);
  assert.ok(Date.now() - t0 < 19000, 'the inner run did not sit out the wait');
  assert.deepEqual(readFileSync(log, 'utf8').trim().split('\n'), ['start A', 'start A-inner', 'end A-inner', 'end A']);
  assert.match(readFileSync(`${log}.inner`, 'utf8'), /already held by an ancestor/);
});

test('a lock that cannot be taken in time fails with a message and never runs the build', opts, async () => {
  const log = join(dir, 'timeout.log');
  const go = join(dir, 'timeout.go');
  const holder = run(probe, ['A'], { PROBE_LOG: log, HOLD: go });
  await until('A holds the lock', () => has(log, 'start A'));
  const waiter = await run(probe, ['B'], { PROBE_LOG: log, BUILD_LOCK_WAIT: '1' });
  assert.equal(waiter.code, 99);
  assert.match(waiter.out, /could not take .* within 1 s/);
  writeFileSync(go, '');
  await holder;
  assert.ok(!readFileSync(log, 'utf8').includes('start B'), 'B never ran');
});

test('the lock is released when the build dies', opts, async () => {
  const log = join(dir, 'die.log');
  const crash = join(dir, 'crash.sh');
  writeFileSync(crash, `#!/bin/sh
set -eu
. '${lockSh}'
build_lock_acquire "$0" "$@"
exit 3
`);
  const r = await run(crash, [], { PROBE_LOG: log });
  assert.equal(r.code, 3);
  const next = await run(probe, ['C'], { PROBE_LOG: log, BUILD_LOCK_WAIT: '2' });
  assert.equal(next.code, 0);
});

test.after(() => { if (existsSync(dir)) rmSync(dir, { recursive: true, force: true }); });
