// SPDX-License-Identifier: GPL-3.0-or-later

// gate-prep must not wait on tetherwalk-godot.lock when its own ancestor (pr-check.sh's gate) already holds it.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync, spawn } from 'node:child_process';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const step = join(here, 'gate-prep-lock-step.sh');
const have = spawnSync('sh', ['-c', 'command -v flock']).status === 0;

function lockFile() {
  const f = join(mkdtempSync(join(tmpdir(), 'gp-lock-')), 'tetherwalk-godot.lock');
  writeFileSync(f, '');
  return f;
}
const env = (f) => ({ ...process.env, GATE_PREP_LOCK_FILE: f, GATE_PREP_LOCK_WAIT: '3' });

test('an ancestor holding the lock: the step runs at once', { skip: !have, timeout: 30000 }, () => {
  const f = lockFile();
  const t0 = Date.now();
  const r = spawnSync('flock', [f, 'sh', step], { env: env(f), encoding: 'utf8' });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /STEP-RAN/);
  assert.ok(Date.now() - t0 < 2500, 'must not wait for the lock');
});

test('a non-ancestor holder still makes the step wait and time out', { skip: !have, timeout: 30000 }, async () => {
  const f = lockFile();
  const holder = spawn('flock', [f, 'sleep', '20'], { stdio: 'ignore' });
  await new Promise((r) => setTimeout(r, 500));
  try {
    const t0 = Date.now();
    const r = spawnSync('sh', [step], { env: env(f), encoding: 'utf8' });
    assert.notEqual(r.status, 0);
    assert.doesNotMatch(r.stdout, /STEP-RAN/);
    assert.match(r.stdout, /could not take/);
    assert.ok(Date.now() - t0 >= 2500, 'must have waited');
  } finally { holder.kill(); }
});
