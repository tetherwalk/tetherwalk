// SPDX-License-Identifier: GPL-3.0-or-later

// A locked run that starts the adb server must not leave the bench lock (tetherwalk-godot.lock) held when it ends (the adb
// server inherited the lock's fd and blocked every gate for 3600 s). The adb here is a fake whose `start-server` forks a daemon the way
// the real one does.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, chmodSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const dsDir = join(here, 'device-smoke');
const have = spawnSync('sh', ['-c', 'command -v flock']).status === 0;

function setup() {
  const d = mkdtempSync(join(tmpdir(), 'ds-lock-'));
  const lock = join(d, 'tetherwalk-godot.lock');
  writeFileSync(lock, '');
  mkdirSync(join(d, 'sdk/platform-tools'), { recursive: true });
  const adb = join(d, 'sdk/platform-tools/adb');
  // fake adb: `start-server` forks a long-lived daemon that keeps whatever fds it inherited, like `adb fork-server server`
  writeFileSync(adb, `#!/bin/sh\nif [ "$1" = start-server ]; then sleep 30 >/dev/null 2>&1 & echo $! > "${d}/daemon.pid"; fi\nexit 0\n`);
  chmodSync(adb, 0o755);
  const job = join(d, 'job.sh'); // the locked job: sources the shared helper, then starts adb
  writeFileSync(job, `. "${dsDir}/android-common.sh"\nadb start-server\n`);
  return { d, lock, job };
}
const env = (d, lock) => ({ ...process.env, ANDROID_SDK_ROOT: join(d, 'sdk'), SMOKE_SCRATCH: join(d, 'scratch'), DS_DIR: dsDir, GODOT_LOCK: lock });
const free = (lock) => spawnSync('flock', ['-n', lock, 'true']).status === 0;
const kill = (d) => { try { process.kill(Number(readFileSync(join(d, 'daemon.pid'), 'utf8'))); } catch { /* already gone */ } };

test('the lock is free after a locked run that started adb, while the adb daemon still runs', { skip: !have, timeout: 30000 }, () => {
  const { d, lock, job } = setup();
  try {
    const r = spawnSync('flock', [lock, 'sh', job], { env: env(d, lock), encoding: 'utf8' });
    assert.equal(r.status, 0, r.stdout + r.stderr);
    const pid = Number(readFileSync(join(d, 'daemon.pid'), 'utf8'));
    assert.doesNotThrow(() => process.kill(pid, 0), 'the fake adb daemon must still be alive');
    assert.ok(free(lock), 'the lock must be free once the locked job ended');
  } finally { kill(d); }
});

test('control: without nolock.sh the same daemon does keep the lock (the test can fail)', { skip: !have, timeout: 30000 }, () => {
  const { d, lock } = setup();
  try {
    const raw = join(d, 'raw.sh');
    writeFileSync(raw, `"${d}/sdk/platform-tools/adb" start-server\n`);
    spawnSync('flock', [lock, 'sh', raw], { env: env(d, lock) });
    assert.ok(!free(lock), 'a daemon started without nolock.sh inherits the lock');
  } finally { kill(d); }
});

test('the lock is held while the job runs: nolock.sh closes only the child copy', { skip: !have, timeout: 30000 }, () => {
  const { d, lock } = setup();
  const job = join(d, 'held.sh');
  writeFileSync(job, `sh "${dsDir}/nolock.sh" true\nflock -n "${lock}" true && echo FREE || echo HELD\n`);
  const r = spawnSync('flock', [lock, 'sh', job], { env: env(d, lock), encoding: 'utf8' });
  assert.match(r.stdout, /HELD/);
});
