// SPDX-License-Identifier: GPL-3.0-or-later

// portal/start-check.sh against made-up packages: a shell script stands where the program would be, so no Godot is needed.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const SCRIPT = join(dirname(fileURLToPath(import.meta.url)), 'start-check.sh');
const skip = process.platform !== 'linux' && 'start-check.sh runs on Linux';

// `lobby` is what a normal start prints, `self` what the start with COOP_PORTAL_SELFTEST prints
function check({ lobby = '[portal] lobby', self = 'SELFTEST extension=true lua=true path=/x/lua/coop_main.lua' }) {
  const dir = mkdtempSync(join(tmpdir(), 'start-check-test-'));
  try {
    const exe = join(dir, 'Tetherwalk.x86_64');
    writeFileSync(exe, `#!/bin/sh\nif [ -n "$COOP_PORTAL_SELFTEST" ]; then\n  echo '${self}'\nelse\n  echo '${lobby}'\nfi\n`);
    chmodSync(exe, 0o755);
    const r = spawnSync('sh', [SCRIPT, dir], { encoding: 'utf8' });
    return { status: r.status, out: r.stdout + r.stderr };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test('a package that reaches the lobby and loads its extension starts', { skip }, () => {
  const r = check({});
  assert.equal(r.status, 0, r.out);
});

test('a package whose emulator extension does not load is refused, lobby or not', { skip }, () => {
  const r = check({ self: 'SELFTEST extension=false lua=true path=/x/lua/coop_main.lua' });
  assert.equal(r.status, 1, r.out);
  assert.match(r.out, /extension or the lua client does not load/);
});

test('a package without its lua client is refused', { skip }, () => {
  const r = check({ self: 'SELFTEST extension=true lua=false path=' });
  assert.equal(r.status, 1, r.out);
});

test('script errors and a lobby never reached are refused', { skip }, () => {
  assert.equal(check({ lobby: 'SCRIPT ERROR: nope\n[portal] lobby' }).status, 1);
  assert.equal(check({ lobby: 'nothing' }).status, 1);
});
