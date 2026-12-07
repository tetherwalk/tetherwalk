// SPDX-License-Identifier: GPL-3.0-or-later

// Godot 4.7.2 can crash in a cold import (a data race of the engine): gate-prep imports on one CPU,
// retries a crash a bounded number of times, says so and keeps the log of each crashed try.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, copyFileSync, chmodSync, readFileSync, existsSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { stampBuilt } from './gate-prep-fixture.mjs';

const gatePrep = join(dirname(fileURLToPath(import.meta.url)), 'gate-prep.sh');
const linux = process.platform === 'linux';

// a fixture tree without an import cache, and a fake engine: `bad` runs end with `how`, the next ones pass
function run(t, { bad, how, env = {} }) {
  const root = mkdtempSync(join(tmpdir(), 'gp crash-')); // a space, like the real checkout
  t.after(() => rmSync(root, { recursive: true, force: true }));
  for (const d of ['portal/src', 'portal/project/bin', '.local/bin', 'tools']) mkdirSync(join(root, d), { recursive: true });
  writeFileSync(join(root, 'portal/build.sh'), '');
  writeFileSync(join(root, 'portal/project/bin/libmgba_godot.linux.template_release.x86_64.so'), '');
  writeFileSync(join(root, '.local/bin/coophost'), '');
  const engine = join(root, 'fake-godot');
  writeFileSync(engine, `#!/bin/sh
echo run >> "${root}/runs"
grep Cpus_allowed_list /proc/self/status >> "${root}/cpus"
n=$(wc -l < "${root}/runs")
echo "fake engine run $n"
[ "$n" -le ${bad} ] && { ${how}; }
exit 0
`);
  chmodSync(engine, 0o755);
  const copy = join(root, 'tools/gate-prep.sh');
  copyFileSync(gatePrep, copy);
  stampBuilt(copy, root);
  const r = spawnSync('sh', [copy], {
    env: { ...process.env, GODOT: engine, GATE_PREP_LOCK_FILE: join(root, 'lock'), GATE_PREP_LOCK_WAIT: '5', ...env },
    encoding: 'utf8',
  });
  const read = (f) => (existsSync(join(root, f)) ? readFileSync(join(root, f), 'utf8') : '');
  return { status: r.status, out: r.stdout + r.stderr, runs: read('runs').split('\n').length - 1, cpus: read('cpus'), read };
}
// no core file from the fake crash
const segv = 'ulimit -c 0; kill -SEGV $$';
const abort = 'ulimit -c 0; kill -ABRT $$';

test('two crashes in a row are survived, announced, and their logs are kept', { skip: !linux }, (t) => {
  const r = run(t, { bad: 2, how: segv });
  assert.equal(r.status, 0, r.out);
  assert.equal(r.runs, 3);
  assert.match(r.out, /Godot crashed while importing \(exit 139/);
  assert.match(r.out, /the import passed on try 3/);
  assert.match(r.read('.local/gate-prep-import.1.log'), /fake engine run 1/);
  assert.match(r.read('.local/gate-prep-import.2.log'), /fake engine run 2/);
});

test('an engine that always crashes fails after four tries', { skip: !linux }, (t) => {
  const r = run(t, { bad: 99, how: abort });
  assert.equal(r.status, 1, r.out);
  assert.equal(r.runs, 4);
  assert.match(r.out, /FAIL: gate-prep: Godot crashed in every import \(4 tries\)/);
});

test('an ordinary failure still gets two tries only', { skip: !linux }, (t) => {
  const r = run(t, { bad: 99, how: 'exit 1' });
  assert.equal(r.status, 1, r.out);
  assert.equal(r.runs, 2);
  assert.doesNotMatch(r.out, /Godot crashed/);
});

test('the import runs on one CPU', { skip: !linux || spawnSync('taskset', ['-V']).status !== 0 }, (t) => {
  const r = run(t, { bad: 0, how: 'true' });
  assert.equal(r.status, 0, r.out);
  assert.match(r.cpus, /^Cpus_allowed_list:\s*\d+\n$/);
  assert.doesNotMatch(r.out, /try/);
});
