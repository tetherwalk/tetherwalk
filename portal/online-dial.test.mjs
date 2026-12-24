// SPDX-License-Identifier: GPL-3.0-or-later

// Plain addresses dial as they always did; tls:// goes through the loopback bridge (portal/project/tests/check_online_dial.gd).
//   flock -w 3600 ~/.cache/tetherwalk-godot.lock node --test portal/online-dial.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const GODOT = findGodot();

test('where the game dials', { skip: existsSync(GODOT) ? false : 'no Godot', timeout: 120000 }, () => {
  const scratch = scratchEnv('online-dial');
  const r = spawnSync(GODOT, ['--headless', '--path', join(ROOT, 'portal', 'project'), '--script', 'res://tests/check_online_dial.gd'],
    { env: scratch.env, encoding: 'utf8', timeout: 100000 });
  scratch.cleanup();
  const out = `${r.stdout}${r.stderr}`;
  assert.equal(r.status, 0, out);
  assert.match(out, /OD tls_other_server=PASS/);
  assert.match(out, /OD plain D13 as before=PASS/);
  assert.match(out, /OD slow link hysteresis=PASS/);
  assert.match(out, /OD meet request=PASS/);
  assert.doesNotMatch(out, /=FAIL|SCRIPT ERROR|Parse Error/);
});
