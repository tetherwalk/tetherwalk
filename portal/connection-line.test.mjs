// SPDX-License-Identifier: GPL-3.0-or-later

// The Menu's line about the partner's connection (portal/project/tests/check_connection_line.gd).
//   flock -w 3600 ~/.cache/tetherwalk-godot.lock node --test portal/connection-line.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const GODOT = findGodot();

test('the Menu says how the connection is', { skip: existsSync(GODOT) ? false : 'no Godot', timeout: 120000 }, () => {
  const scratch = scratchEnv('connection-line');
  const r = spawnSync(GODOT, ['--headless', '--path', join(ROOT, 'portal', 'project'), '--script', 'res://tests/check_connection_line.gd'],
    { env: scratch.env, encoding: 'utf8', timeout: 100000 });
  scratch.cleanup();
  const out = `${r.stdout}${r.stderr}`;
  assert.equal(r.status, 0, out);
  for (const row of ['good', 'same_line', 'slow', 'quiet', 'reconnecting', 'local_reconnecting', 'first_try', 'three', 'alone', 'band', 'local_way_back', 'covered', 'shown']) assert.match(out, new RegExp(`CL ${row}=PASS`));
  assert.doesNotMatch(out, /=FAIL|SCRIPT ERROR|Parse Error/);
});
